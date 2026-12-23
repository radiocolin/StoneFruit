import Foundation
import Observation

/// Runs the PebbleKit JS of the app running on the watch, as the Pebble mobile app does. The
/// watch relays the app's AppMessage and AppRunState traffic here over WatchConnectivity.
@MainActor
@Observable
final class PKJSManager {
    static let shared = PKJSManager()

    struct ConfigRequest: Identifiable {
        let id = UUID()
        let url: URL
        let app: PebbleApp
        /// For a page bundled in the .pbw: the unpacked .pbw, which the page may read.
        var bundle: URL? = nil
    }

    private(set) var runningApp: UUID?
    /// The app open on the watch before this one, for the Watch State plugin.
    private(set) var previousApp: UUID?
    private var lastStarted: UUID?
    private(set) var logs: [String] = []
    var configRequest: ConfigRequest?

    private var runtimes: [UUID: PKJSRuntime] = [:]
    private var pending: [UInt8: (runtime: PKJSRuntime, sent: Date)] = [:]

    private static let appRunState: UInt16 = 0x34

    func appendLog(_ line: String) {
        logs.append(line)
        DeveloperConnection.shared.phoneLog(line)
        if logs.count > 300 { logs.removeFirst(logs.count - 300) }
    }

    /// A Pebble Protocol message the watch relayed.
    func handle(endpoint: UInt16, data: Data) {
        switch endpoint {
        case Self.appRunState:
            guard data.count >= 17 else { return }
            let uuid = Self.uuid(data, at: 1)
            if data[data.startIndex] == 0x01 {
                if let last = lastStarted, last != uuid { previousApp = last }
                lastStarted = uuid
                runningApp = uuid
                // One app runs at a time: its JS starts, the others stop.
                for (id, runtime) in runtimes where id != uuid && configRequest?.app.uuid != id {
                    runtime.stop()
                    runtimes[id] = nil
                }
                _ = runtime(for: uuid)
            } else if data[data.startIndex] == 0x02 {
                if runningApp == uuid { runningApp = nil }
            }
        case AppMessage.endpoint:
            handleAppMessage(data)
        case MusicBridge.endpoint:
            MusicBridge.shared.handle(data)
        case AlbumArt.endpoint:
            AlbumArt.handle(data)
        case RemindersSync.endpoint:
            RemindersSync.shared.handleAction(data)
        default:
            break
        }
    }

    private func handleAppMessage(_ data: Data) {
        guard let command = data.first else { return }
        switch command {
        case AppMessage.push:
            guard let push = AppMessage.parsePush(data) else { return }
            guard let runtime = runtime(for: push.uuid) else {
                WatchLink.shared.sendPP(endpoint: AppMessage.endpoint, AppMessage.reply(AppMessage.nack, transaction: push.transaction))
                return
            }
            WatchLink.shared.sendPP(endpoint: AppMessage.endpoint, AppMessage.reply(AppMessage.ack, transaction: push.transaction))
            // The payload has each key by number, and by name when it has one.
            var payload: [String: Any] = [:]
            let names = Dictionary(runtime.app.messageKeys.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
            for (key, value) in push.tuples {
                payload["\(key)"] = value.jsonValue
                if let name = names[Int(key)] { payload[name] = value.jsonValue }
            }
            let event: [String: Any] = ["payload": payload, "data": ["transactionId": Int(push.transaction)]]
            if let json = try? JSONSerialization.data(withJSONObject: event) {
                runtime.dispatch("appmessage", json: String(decoding: json, as: UTF8.self))
            }
        case AppMessage.ack, AppMessage.nack:
            guard data.count >= 2, let p = pending.removeValue(forKey: data[data.startIndex + 1]) else { return }
            p.runtime.appMessageResult(transaction: data[data.startIndex + 1], ok: command == AppMessage.ack)
        default:
            break
        }
    }

    /// The runtime of an app with PebbleKit JS, started if needed.
    @discardableResult
    func runtime(for uuid: UUID) -> PKJSRuntime? {
        if let r = runtimes[uuid] { return r }
        guard let app = AppLibrary.shared.app(uuid), app.hasJS,
              let js = AppLibrary.shared.javascript(for: uuid) else { return nil }
        let r = PKJSRuntime(app: app, manager: self)
        runtimes[uuid] = r
        appendLog("[\(app.name)] PebbleKit JS started")
        r.start(javascript: js)
        return r
    }

    func sendToWatch(endpoint: UInt16, _ data: Data, awaiting transaction: UInt8, from runtime: PKJSRuntime) {
        pending[transaction] = (runtime, Date())
        WatchLink.shared.sendPP(endpoint: endpoint, data) { [weak self] in
            // Not delivered to the watch: fail it now.
            Task { @MainActor in
                guard let self, let p = self.pending.removeValue(forKey: transaction) else { return }
                p.runtime.appMessageResult(transaction: transaction, ok: false)
            }
        }
        // No answer within 10 s: a NACK, as on a watch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, let p = self.pending[transaction], Date().timeIntervalSince(p.sent) >= 9.9 else { return }
            self.pending[transaction] = nil
            p.runtime.appMessageResult(transaction: transaction, ok: false)
        }
    }

    // MARK: Configuration

    /// Whether an app has settings: its own page, or a page its JS opens.
    static func hasSettings(_ app: PebbleApp) -> Bool { app.configPage != nil || app.configurable }

    /// The app's settings: its bundled page if it has one, else launches it on the watch and
    /// asks its JS for the page.
    func showConfiguration(for app: PebbleApp) {
        if let page = app.configPage {
            if page.lowercased().hasPrefix("http"), let url = URL(string: page) {
                configRequest = ConfigRequest(url: url, app: app, bundle: AppLibrary.shared.unpacked(app.uuid))
            } else if let dir = AppLibrary.shared.unpacked(app.uuid) {
                configRequest = ConfigRequest(url: dir.appendingPathComponent(page), app: app, bundle: dir)
            }
            return
        }
        var start = Data([0x01])
        start.append(withUnsafeBytes(of: app.uuid.uuid) { Data($0) })
        WatchLink.shared.sendPP(endpoint: Self.appRunState, start)
        guard let runtime = runtime(for: app.uuid) else { return }
        runtime.dispatch("showConfiguration", json: "{}")
    }

    func openConfiguration(_ url: URL, for app: PebbleApp) {
        configRequest = ConfigRequest(url: url, app: app)
    }

    /// The settings page closed, with what it returned through pebblejs://close.
    func configurationClosed(_ request: ConfigRequest, response: String?) {
        configRequest = nil
        // A bundled page talks to the scripts while open; there's nothing to hand back.
        if request.bundle != nil { return }
        let event: [String: Any] = ["response": response ?? ""]
        if let json = try? JSONSerialization.data(withJSONObject: event) {
            runtime(for: request.app.uuid)?.dispatch("webviewclosed", json: String(decoding: json, as: UTF8.self))
        }
    }

    /// Asks the watch which app runs, e.g. when the phone app starts.
    func requestRunState() {
        WatchLink.shared.sendPP(endpoint: Self.appRunState, Data([0x03]))
    }

    private static func uuid(_ d: Data, at offset: Int) -> UUID {
        let b = [UInt8](d[d.startIndex + offset ..< d.startIndex + offset + 16])
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
