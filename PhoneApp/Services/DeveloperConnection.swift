import Foundation
import Network
import Observation

/// The Pebble app's developer connection: a WebSocket server on port 9000 that the Pebble SDK
/// (`pebble install --phone <ip>`, `pebble logs`) and libpebble2 connect to. Messages are
/// binary, the first byte saying what they are (libpebble2's websocket transport):
///
/// - 0x01 to the watch / 0x00 from it: a Pebble Protocol message, framed (length, endpoint,
///   payload). The watch copies everything PebbleOS sends while a client is connected.
/// - 0x04: a .pbw to install; answered with 0x05 and a status (0 installed, 1 failed).
/// - 0x02: a line of the phone's PebbleKit JS log.
///
/// It runs while StoneFruit is open on the iPhone.
@MainActor
@Observable
final class DeveloperConnection {
    static let shared = DeveloperConnection()
    static let port: UInt16 = 9000

    var isEnabled = UserDefaults.standard.bool(forKey: "developerConnection") {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "developerConnection")
            isEnabled ? start() : stop()
        }
    }

    private(set) var clients = 0
    private(set) var error: String?
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    private enum Op: UInt8 {
        case fromWatch = 0x00, toWatch = 0x01, phoneLog = 0x02, installBundle = 0x04, installStatus = 0x05
        case connectionStatus = 0x07, timelinePin = 0x0C
    }

    func resume() {
        if isEnabled, listener == nil { start() }
    }

    private func start() {
        guard listener == nil else { return }
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 4 * 1024 * 1024
        let params = NWParameters.tcp
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        params.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!)
            listener.newConnectionHandler = { connection in
                Task { @MainActor in DeveloperConnection.shared.accept(connection) }
            }
            listener.stateUpdateHandler = { state in
                Task { @MainActor in
                    switch state {
                    case .failed(let e):
                        DeveloperConnection.shared.error = e.localizedDescription
                        DeveloperConnection.shared.stop()
                    case .ready:
                        DeveloperConnection.shared.error = nil
                    default:
                        break
                    }
                }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func stop() {
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
        updateClients()
    }

    // MARK: Clients

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled:
                Task { @MainActor in DeveloperConnection.shared.drop(id) }
            default:
                break
            }
        }
        connection.start(queue: .main)
        receive(on: connection)
        updateClients()
        send(Op.connectionStatus, Data([WatchLink.shared.connection == .connected ? 0xFF : 0x00]), to: connection)
    }

    private func drop(_ id: ObjectIdentifier) {
        connections[id] = nil
        updateClients()
    }

    private func updateClients() {
        let was = clients
        clients = connections.count
        if (was == 0) != (clients == 0) { relay(clients > 0) }
    }

    /// Asks the watch to copy PebbleOS's messages here, or to stop.
    private func relay(_ on: Bool) {
        WatchLink.shared.deliverLive([CompanionKeys.kind: CompanionKeys.devRelay, CompanionKeys.on: on])
    }

    /// The watch app opened (again): it forgets the relay when it restarts.
    func watchConnected() {
        if clients > 0 { relay(true) }
        broadcast(.connectionStatus, Data([0xFF]))
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { content, context, _, error in
            let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            let data = content ?? Data()
            Task { @MainActor in
                if metadata?.opcode == .binary, !data.isEmpty {
                    DeveloperConnection.shared.handle(data, from: connection)
                }
                if error == nil, metadata?.opcode != .close {
                    DeveloperConnection.shared.receive(on: connection)
                } else {
                    connection.cancel()
                }
            }
        }
    }

    private func handle(_ message: Data, from connection: NWConnection) {
        let body = message.dropFirst()
        switch Op(rawValue: message[message.startIndex]) {
        case .toWatch:
            // A framed Pebble Protocol message: big-endian length and endpoint, then the payload.
            guard body.count >= 4 else { return }
            let b = [UInt8](body)
            let endpoint = UInt16(b[2]) << 8 | UInt16(b[3])
            WatchLink.shared.sendPP(endpoint: endpoint, Data(b[4...]))
        case .installBundle:
            install(Data(body), reply: connection)
        case .timelinePin:
            send(.timelinePin, Data([0x01]), to: connection) // not supported: failed
        default:
            break
        }
    }

    private func install(_ pbw: Data, reply connection: NWConnection) {
        let failed = Data([0, 0, 0, 1]), ok = Data([0, 0, 0, 0])
        do {
            let app = try AppLibrary.shared.add(pbw: pbw)
            phoneLog("Installing \(app.name) from the developer connection")
            WatchLink.shared.send(app) { success in
                self.send(.installStatus, success ? ok : failed, to: connection)
            }
        } catch {
            phoneLog("Install failed: \(error.localizedDescription)")
            send(.installStatus, failed, to: connection)
        }
    }

    // MARK: To clients

    func fromWatch(_ frame: Data) {
        broadcast(.fromWatch, frame)
    }

    func phoneLog(_ line: String) {
        guard clients > 0 else { return }
        broadcast(.phoneLog, Data(line.utf8))
    }

    private func broadcast(_ op: Op, _ body: Data) {
        connections.values.forEach { send(op, body, to: $0) }
    }

    private func send(_ op: Op, _ body: Data, to connection: NWConnection) {
        var message = Data([op.rawValue])
        message.append(body)
        let metadata = NWProtocolWebSocket.Metadata(opcode: .binary)
        let context = NWConnection.ContentContext(identifier: "pebble", metadata: [metadata])
        connection.send(content: message, contentContext: context, isComplete: true, completion: .idempotent)
    }

    // MARK: Address

    /// The iPhone's Wi-Fi address, to type into `pebble --phone`.
    static var address: String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var found: String?
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name == "en0" || (found == nil && name.hasPrefix("en")) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                found = String(cString: host)
                if name == "en0" { break }
            }
        }
        return found
    }
}
