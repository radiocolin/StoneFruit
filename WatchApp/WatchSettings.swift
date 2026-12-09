import Foundation
import WatchConnectivity

/// PebbleOS's settings, mirrored for the iPhone app, which edits them, as the Pebble app does.
///
/// The firmware keeps the settings a phone may change in its Settings BlobDB (database 0x0C):
/// a whitelist of named preferences (pebble/services/blob_db/settings_blob_db.c), each a few raw
/// bytes. Reading uses BlobDB v2 sync (endpoint 0xB2DB): DIRTY_ALL then START_SYNC make the watch
/// send every setting as a WRITE, then SYNC_DONE. Since the phone app says it supports settings
/// sync, changes made on the watch arrive the same way. Writing is a BlobDB INSERT.
///
/// The settings go to the iPhone as the session's application context: the latest snapshot,
/// delivered whenever the iPhone app runs.
@MainActor
final class WatchSettings {
    static let shared = WatchSettings()

    private static let settingsDB: UInt8 = 0x0C
    private static let blobDB2: UInt16 = 0xB2DB

    private enum Command: UInt8 {
        case startSync = 0x07, write = 0x08, writeback = 0x09, syncDone = 0x0A, dirtyAll = 0x0C
    }

    private(set) var values: [String: Data] = [:]
    private var token: UInt16 = 0x4000
    private var publishScheduled = false

    private var phone: PhoneLink { PebbleEngine.shared.phone }

    func start() {
        phone.register(rawEndpoint: Self.blobDB2) { payload in
            Task { @MainActor in WatchSettings.shared.handle(payload) }
        }
        // StoneFruit's own settings, changed on the watch.
        lastAppPrefs = WatchAppPrefs.snapshot() as NSDictionary
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                               queue: .main) { _ in
            MainActor.assumeIsolated { WatchSettings.shared.appPrefsChanged() }
        }
        publish()
    }

    private var lastAppPrefs: NSDictionary?

    private func appPrefsChanged() {
        let now = WatchAppPrefs.snapshot() as NSDictionary
        guard now != lastAppPrefs else { return }
        lastAppPrefs = now
        publish()
    }

    /// Asks the watch for all its settings, e.g. when the session opens.
    func refresh() {
        send(.dirtyAll, Data([Self.settingsDB]))
        send(.startSync, Data([Self.settingsDB]))
    }

    /// A setting the iPhone changed.
    func set(_ key: String, value: Data) {
        values[key] = value
        Notifications.blobInsert(on: phone, db: Self.settingsDB, key: Data(key.utf8), value: value)
        publish()
    }

    private func send(_ command: Command, _ body: Data) {
        token &+= 1
        var msg = Data([command.rawValue])
        msg.appendLE(token)
        msg.append(body)
        phone.send(rawEndpoint: Self.blobDB2, msg)
    }

    private func respond(_ command: UInt8, token: Data) {
        var msg = Data([command | 0x80])
        msg.append(token)
        msg.append(0x01) // success
        phone.send(rawEndpoint: Self.blobDB2, msg)
    }

    private func handle(_ payload: Data) {
        let b = [UInt8](payload)
        guard b.count >= 3 else { return }
        let token = Data(b[1 ..< 3])
        switch b[0] {
        case Command.write.rawValue, Command.writeback.rawValue:
            // [cmd][token][db][last_updated u32][key_len][key][val_len u16][val]
            guard b.count >= 9, b[3] == Self.settingsDB else {
                respond(b[0], token: token)
                return
            }
            let keyLen = Int(b[8])
            guard b.count >= 9 + keyLen + 2 else { return }
            var keyBytes = Array(b[9 ..< 9 + keyLen])
            if keyBytes.last == 0 { keyBytes.removeLast() }
            let valLen = Int(b[9 + keyLen]) | Int(b[10 + keyLen]) << 8
            let start = 11 + keyLen
            guard b.count >= start + valLen else { return }
            values[String(decoding: keyBytes, as: UTF8.self)] = Data(b[start ..< start + valLen])
            respond(b[0], token: token)
            publish()
        case Command.syncDone.rawValue:
            respond(b[0], token: token)
            #if DEBUG
            print("settings: \(values.count) from the watch: \(values.keys.sorted().joined(separator: ", "))")
            #endif
            publish()
        default:
            break // responses to our own commands
        }
    }

    /// Sends the snapshot to the iPhone, a moment after the last change of a burst: PebbleOS's
    /// settings, StoneFruit's own, and which Pebble this is with its apps.
    func publish() {
        guard !publishScheduled else { return }
        publishScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.publishScheduled = false
            let session = WCSession.default
            guard session.activationState == .activated else { return }
            var context: [String: Any] = [CompanionKeys.settings: self.values,
                                          CompanionKeys.appPrefs: WatchAppPrefs.snapshot()]
            context.merge(WatchState.shared.context) { _, new in new }
            // Always new, so it's delivered even if nothing else changed: an iPhone app installed
            // again has none of what was sent before.
            context[CompanionKeys.date] = Date()
            try? session.updateApplicationContext(context)
        }
    }
}
