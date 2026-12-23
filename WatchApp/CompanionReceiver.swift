import Foundation
import Observation
import PebbleOS
import WatchConnectivity

/// Receives what the iPhone companion sends over WatchConnectivity: .pbw apps
/// to install, and notifications to show on the Pebble.
@MainActor
@Observable
final class CompanionReceiver: NSObject {
    static let shared = CompanionReceiver()

    /// Whether the iPhone is in reach; PebbleOS's apps see it as the phone's connection.
    private(set) var isReachable = false {
        didSet { PebbleEngine.shared.sensors.setPhoneConnected(isReachable) }
    }
    private(set) var lastEvent: String?
    /// The app arriving in chunks: its transfer, the bytes so far, and how many chunks came.
    private var chunks: (transfer: String, data: Data, received: Int)?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        PebbleEngine.shared.phone.relay([.appMessage, .appRunState, .musicControl, .imaging, .timelineAction]) { endpoint, data in
            Task { @MainActor in
                if endpoint == PhoneLink.Endpoint.appRunState.rawValue { CompanionReceiver.shared.followMusic(data) }
                // Apps' JavaScript runs here while the iPhone isn't reachable.
                if WatchPKJS.shared.handle(endpoint: endpoint, data: data) { return }
                CompanionReceiver.sendToPhone(endpoint: endpoint, data: data)
            }
        }
    }

    /// PebbleOS's Music app (music.c).
    private static let musicApp = UUID(uuidString: "1F03293D-47AF-4F28-B960-F2B02A6DD757")!
    private var musicTimer: Timer?

    /// While PebbleOS's Music app is open, asks the iPhone what plays every few seconds: iOS
    /// suspends its app, which then doesn't hear of songs changing, and being asked wakes it.
    private func followMusic(_ runState: Data) {
        let b = [UInt8](runState)
        guard b.count >= 17, b[0] == 0x01 || b[0] == 0x02 else { return }
        let id = b[1 ..< 17].withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        guard id == Self.musicApp else { return }
        musicTimer?.invalidate()
        musicTimer = nil
        guard b[0] == 0x01 else { return }
        let ask = { Self.sendToPhone(endpoint: PhoneLink.Endpoint.musicControl.rawValue, data: Data([0x08])) }
        ask()
        musicTimer = .scheduledTimer(withTimeInterval: 4, repeats: true) { _ in
            MainActor.assumeIsolated { if PebbleEngine.shared.visibility == .active { ask() } }
        }
    }

    /// Asks the iPhone to send the timeline again, all of it: queued, so it arrives whenever
    /// the iPhone app next runs.
    nonisolated static func requestResync() {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        if session.isReachable {
            session.sendMessage([CompanionKeys.kind: CompanionKeys.resync], replyHandler: nil, errorHandler: nil)
        } else if !session.outstandingUserInfoTransfers.contains(where: {
            $0.userInfo[CompanionKeys.kind] as? String == CompanionKeys.resync
        }) {
            session.transferUserInfo([CompanionKeys.kind: CompanionKeys.resync])
        }
    }

    /// Hands a Pebble Protocol message to the iPhone app, which runs PebbleKit JS and the music
    /// bridge. Messaging the iPhone wakes its app in the background.
    nonisolated static func sendToPhone(endpoint: UInt16, data: Data) {
        let session = WCSession.default
        guard session.activationState == .activated else {
            Task { @MainActor in WatchPKJS.shared.phoneUnavailable(endpoint: endpoint, data: data) }
            return
        }
        let message: [String: Any] = [CompanionKeys.kind: CompanionKeys.pp,
                                      CompanionKeys.endpoint: Int(endpoint), CompanionKeys.data: data]
        session.sendMessage(message, replyHandler: nil) { error in
            #if DEBUG
            print("relay to iPhone failed: \(error.localizedDescription)")
            #endif
            Task { @MainActor in WatchPKJS.shared.phoneUnavailable(endpoint: endpoint, data: data) }
        }
    }

    /// A frame for the iPhone's live view; @p done when it arrived or failed.
    nonisolated static func sendFrame(_ png: Data, done: @escaping @Sendable () -> Void) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return done() }
        session.sendMessage([CompanionKeys.kind: CompanionKeys.frame, CompanionKeys.data: png],
                            replyHandler: { _ in done() }, errorHandler: { _ in done() })
    }

    /// The developer connection: every message PebbleOS sends goes to the iPhone too.
    private func setDeveloperRelay(_ on: Bool) {
        PebbleEngine.shared.phone.tap = on ? { frame in
            let session = WCSession.default
            guard session.activationState == .activated, session.isReachable else { return }
            session.sendMessage([CompanionKeys.kind: CompanionKeys.devFrame, CompanionKeys.data: frame],
                                replyHandler: nil, errorHandler: nil)
        } : nil
    }

    /// A source's complete snapshot for a window: its pins there that the snapshot lacks come off
    /// PebbleOS's timeline. Pins before the window stay, for the timeline's past.
    private func reconcile(_ pins: [[String: Any]], source: String, from: Date, until: Date) {
        let key = "timelineSync.\(source)"
        let previous = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        var current: [String: Double] = [:]
        for pin in pins {
            if let id = pin[CompanionKeys.identifier] as? String, let start = pin[CompanionKeys.start] as? Date {
                current[id] = start.timeIntervalSince1970
            }
        }
        let window = from.timeIntervalSince1970 ..< until.timeIntervalSince1970
        for (id, start) in previous where current[id] == nil && window.contains(start) {
            if let uuid = UUID(uuidString: id) { Notifications.unpin(on: PebbleEngine.shared.phone, id: uuid) }
        }
        // Remembered before the window for two days, as long as the timeline's past shows them.
        let past = from.timeIntervalSince1970 - 2 * 86400
        var kept = previous.filter { $0.value < window.lowerBound && $0.value > past }
        kept.merge(current) { _, new in new }
        UserDefaults.standard.set(kept, forKey: key)
        UserDefaults.standard.set(Date(), forKey: Self.lastSnapshotKey)
    }

    private static let lastSnapshotKey = "timelineSync.last"

    /// Asks for the timeline when the last snapshot is over 15 minutes old.
    static func requestResyncIfStale() {
        let last = UserDefaults.standard.object(forKey: lastSnapshotKey) as? Date ?? .distantPast
        if last < Date() - 15 * 60 { requestResync() }
    }

    private func addPin(_ message: [String: Any]) {
        guard let title = message[CompanionKeys.title] as? String,
              let start = message[CompanionKeys.start] as? Date else { return }
        let id = (message[CompanionKeys.identifier] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
        Notifications.pin(on: PebbleEngine.shared.phone, id: id, title: title,
                          location: message[CompanionKeys.location] as? String,
                          body: message[CompanionKeys.body] as? String, start: start,
                          minutes: message[CompanionKeys.minutes] as? Int ?? 0,
                          allDay: message[CompanionKeys.allDay] as? Bool ?? false,
                          alerts: message[CompanionKeys.alerts] as? [Int] ?? [],
                          todo: message[CompanionKeys.todo] as? Bool ?? false,
                          icon: (message[CompanionKeys.icon] as? Int).map(UInt32.init(clamping:)))
    }

    fileprivate func installPBW(at url: URL, name: String) {
        guard let data = try? Data(contentsOf: url) else {
            lastEvent = "Could not read \(name)"
            return
        }
        lastEvent = PebbleEngine.shared.install(pbw: data) ? "Installing \(name)" : "Busy: \(name) not installed"
        #if DEBUG
        print("companion: \(lastEvent ?? "") (\(data.count) bytes)")
        #endif
    }

    private let fileChunks = FileChunks.Receiver()

    func handle(message: [String: Any]) -> [String: Any] {
        switch message[CompanionKeys.kind] as? String {
        case CompanionKeys.notification:
            let title = message[CompanionKeys.title] as? String ?? "iPhone"
            let body = message[CompanionKeys.body] as? String ?? ""
            let subtitle = message[CompanionKeys.subtitle] as? String
            Notifications.post(on: PebbleEngine.shared.phone, title: title, subtitle: subtitle, body: body,
                               icon: (message[CompanionKeys.icon] as? Int).map(UInt32.init(clamping:))
                                   ?? Notifications.Icon.generic.rawValue,
                               color: (message[CompanionKeys.color] as? Int).map(UInt8.init(clamping:)),
                               vibration: message[CompanionKeys.vibration] as? [Int] ?? [],
                               date: message[CompanionKeys.date] as? Date ?? Date())
            lastEvent = "Notification: \(title)"
            return ["ok": true]
        case CompanionKeys.quietTime:
            let change = message[CompanionKeys.value] as? String
            PebbleEngine.shared.phone.whenOpen {
                if change == "toggle" {
                    pbl_embed_toggle_do_not_disturb()
                } else {
                    pbl_embed_set_do_not_disturb(change == "on")
                }
            }
            return ["ok": true]
        case CompanionKeys.alarm:
            guard let hour = message[CompanionKeys.hour] as? Int,
                  let minute = message[CompanionKeys.minutes] as? Int else { return ["ok": false] }
            let days = UInt8(clamping: message[CompanionKeys.days] as? Int ?? 0)
            let smart = message[CompanionKeys.smart] as? Bool ?? false
            PebbleEngine.shared.phone.whenOpen { pbl_embed_add_alarm(Int32(hour), Int32(minute), days, smart) }
            return ["ok": true]
        case CompanionKeys.vibrate:
            let durations = (message[CompanionKeys.vibration] as? [Int] ?? []).map { UInt32(clamping: $0) }
            PebbleEngine.shared.phone.whenOpen { pbl_embed_vibrate(durations, durations.count) }
            return ["ok": true]
        case CompanionKeys.pin:
            addPin(message)
            return ["ok": true]
        case CompanionKeys.pins:
            let pins = message[CompanionKeys.pins] as? [[String: Any]] ?? []
            pins.forEach(addPin)
            if let source = message[CompanionKeys.source] as? String,
               let from = message[CompanionKeys.from] as? Date, let until = message[CompanionKeys.until] as? Date {
                reconcile(pins, source: source, from: from, until: until)
            }
            lastEvent = "Timeline: \(pins.count) events"
            return ["ok": true]
        case CompanionKeys.pinDelete:
            for id in (message[CompanionKeys.ids] as? [String] ?? []).compactMap(UUID.init(uuidString:)) {
                Notifications.blobDelete(on: PebbleEngine.shared.phone, db: 1, key: Notifications.uuidKey(id))
            }
            return ["ok": true]
        case CompanionKeys.pkjsStorage:
            guard let id = (message[CompanionKeys.identifier] as? String).flatMap(UUID.init(uuidString:)),
                  let values = message[CompanionKeys.values] as? [String: String] else { return ["ok": false] }
            WatchPKJSStorage.save(id, values)
            return ["ok": true]
        case CompanionKeys.appDelete:
            guard let id = (message[CompanionKeys.identifier] as? String).flatMap(UUID.init(uuidString:)) else { return ["ok": false] }
            Notifications.blobDelete(on: PebbleEngine.shared.phone, db: 2, key: Notifications.uuidKey(id))
            WatchState.shared.refreshApps()
            lastEvent = "Removed an app"
            return ["ok": true]
        case CompanionKeys.launch:
            guard let id = (message[CompanionKeys.identifier] as? String).flatMap(UUID.init(uuidString:)) else { return ["ok": false] }
            var msg = Data([0x01])
            msg.append(Notifications.uuidKey(id))
            PebbleEngine.shared.phone.send(rawEndpoint: 0x34, msg)
            return ["ok": true]
        case CompanionKeys.pbwChunk:
            guard let transfer = message[CompanionKeys.transfer] as? String,
                  let index = message[CompanionKeys.index] as? Int, let count = message[CompanionKeys.count] as? Int,
                  let part = message[CompanionKeys.data] as? Data else { return ["ok": false] }
            if index == 0 || chunks?.transfer != transfer {
                var buffer = Data()
                buffer.reserveCapacity(count * part.count)
                chunks = (transfer, buffer, 0)
            }
            // A chunk sent again, after its reply was lost when the screen dimmed: already here.
            if let received = chunks?.received, index < received, index > 0 { return ["ok": true] }
            guard chunks?.received == index else { return ["ok": false] }
            chunks?.data.append(part)
            chunks?.received += 1
            if index + 1 == count, let data = chunks?.data {
                chunks = nil
                let name = message[CompanionKeys.name] as? String ?? "app"
                let ok = PebbleEngine.shared.install(pbw: data, quiet: message[CompanionKeys.quiet] as? Bool ?? false)
                lastEvent = ok ? "Installing \(name)" : "Busy: \(name) not installed"
                #if DEBUG
                print("companion: \(lastEvent ?? "")")
                #endif
            }
            return ["ok": true]
        case CompanionKeys.pp:
            guard let endpoint = message[CompanionKeys.endpoint] as? Int,
                  let list = message[CompanionKeys.list] as? [Data]
                      ?? (message[CompanionKeys.data] as? Data).map({ [$0] }) else { return ["ok": false] }
            for data in list { PebbleEngine.shared.phone.send(rawEndpoint: UInt16(endpoint), data) }
            return ["ok": true]
        case CompanionKeys.settingsSet:
            guard let key = message[CompanionKeys.key] as? String,
                  let value = message[CompanionKeys.value] as? Data else { return ["ok": false] }
            WatchSettings.shared.set(key, value: value)
            return ["ok": true]
        case CompanionKeys.appPrefSet:
            guard let key = message[CompanionKeys.key] as? String, let value = message[CompanionKeys.value] else {
                return ["ok": false]
            }
            WatchAppPrefs.set(key, value)
            return ["ok": true]
        case FileChunks.kind:
            let (reply, file) = fileChunks.take(message)
            if let (data, metadata) = file, metadata[CompanionKeys.kind] as? String == CompanionKeys.restore {
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sfbak")
                if (try? data.write(to: copy)) != nil {
                    WatchState.shared.received(restore: copy, date: metadata[CompanionKeys.date] as? Date ?? Date(),
                                               force: metadata[CompanionKeys.force] as? Bool ?? false)
                }
            }
            return reply
        case CompanionKeys.report:
            WatchSettings.shared.publish()
            return ["ok": true]
        case CompanionKeys.backupNow:
            WatchState.shared.backUp(force: true)
            return ["ok": true]
        case CompanionKeys.noRestore:
            WatchState.shared.noBackup()
            return ["ok": true]
        case CompanionKeys.weatherRefresh:
            WeatherService.shared.refresh(force: true)
            return ["ok": true]
        case CompanionKeys.mirror:
            PebbleEngine.shared.mirror(for: 6)
            return ["ok": true]
        case CompanionKeys.button:
            guard let raw = message[CompanionKeys.button] as? Int,
                  let button = PebbleEngine.Button(rawValue: UInt32(raw)) else { return ["ok": false] }
            if let pressed = message[CompanionKeys.pressed] as? Bool {
                PebbleEngine.shared.button(button, pressed: pressed)
            } else {
                PebbleEngine.shared.click(button)
            }
            return ["ok": true]
        case CompanionKeys.touch:
            guard let x = message[CompanionKeys.x] as? Double, let y = message[CompanionKeys.y] as? Double,
                  let pressed = message[CompanionKeys.pressed] as? Bool else { return ["ok": false] }
            // From 0 to 1 across and down the screen.
            let size = PebbleEngine.shared.displaySize
            PebbleEngine.shared.touch(pressed: pressed, at: CGPoint(x: x * size.width, y: y * size.height))
            return ["ok": true]
        case CompanionKeys.devRelay:
            setDeveloperRelay(message[CompanionKeys.on] as? Bool ?? false)
            return ["ok": true]
        case CompanionKeys.status:
            return [
                "running": PebbleEngine.shared.state == .running,
                "phoneSession": PebbleEngine.shared.phone.isOpen,
            ]
        default:
            return ["ok": false]
        }
    }
}

extension CompanionReceiver: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let reachable = session.isReachable
        Task { @MainActor in self.isReachable = reachable }
        if reachable { CrashReports.send() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable { CrashReports.send() }
        let reachable = session.isReachable
        Task { @MainActor in self.isReachable = reachable }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The file goes away when this returns: keep a copy first.
        let metadata = file.metadata ?? [:]
        let restore = metadata[CompanionKeys.kind] as? String == CompanionKeys.restore
        let name = metadata[CompanionKeys.name] as? String ?? file.fileURL.lastPathComponent
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + (restore ? ".sfbak" : ".pbw"))
        do {
            try FileManager.default.copyItem(at: file.fileURL, to: copy)
        } catch {
            return
        }
        if restore {
            let date = metadata[CompanionKeys.date] as? Date ?? Date()
            let force = metadata[CompanionKeys.force] as? Bool ?? false
            Task { @MainActor in WatchState.shared.received(restore: copy, date: date, force: force) }
            return
        }
        Task { @MainActor in
            self.installPBW(at: copy, name: name)
            try? FileManager.default.removeItem(at: copy)
        }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        #if DEBUG
        print("state: file transfer finished\(error.map { ": \($0)" } ?? "")")
        #endif
        WatchState.transferFinished(fileTransfer.file.fileURL)
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        let box = UncheckedBox(message)
        let reply = UncheckedBox(replyHandler)
        Task { @MainActor in reply.value(self.handle(message: box.value)) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let box = UncheckedBox(message)
        Task { @MainActor in _ = self.handle(message: box.value) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let box = UncheckedBox(userInfo)
        Task { @MainActor in _ = self.handle(message: box.value) }
    }
}

struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
