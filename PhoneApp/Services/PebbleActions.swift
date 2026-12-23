import Foundation
import WatchConnectivity

/// How Shortcuts' actions (PebbleIntents) reach the Pebble from the iPhone.
@MainActor
enum PebbleActions {
    /// Sends the watch a message, now if StoneFruit is open there, or else for when it next is,
    /// unless it's `onlyNow`. Returns whether the watch has it now.
    static func send(_ message: [String: Any], onlyNow: Bool = false) async throws -> Bool {
        if message[CompanionKeys.kind] as? String == CompanionKeys.pin { ShortcutPins.add(message) }
        let session = try await connect()
        if session.isReachable, let ok = await ask(session, message) {
            guard ok else { throw PebbleActionError.refused }
            return true
        }
        guard !onlyNow else { throw PebbleActionError.notOpen }
        session.transferUserInfo(message)
        return false
    }

    /// The session with the watch, once it's in reach or has had time to be: iOS may have started
    /// the app just for this.
    private static func connect() async throws -> WCSession {
        WatchLink.shared.activate()
        await WatchLink.shared.waitUntilActivated()
        guard WCSession.isSupported() else { throw PebbleActionError.noWatch }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
            throw PebbleActionError.noWatch
        }
        for _ in 0 ..< 20 where !session.isReachable { try await Task.sleep(for: .milliseconds(100)) }
        return session
    }

    /// The watch's answer, or nil if it gave none.
    private static func ask(_ session: WCSession, _ message: [String: Any]) async -> Bool? {
        await withCheckedContinuation { c in
            session.sendMessage(message, replyHandler: { c.resume(returning: $0["ok"] as? Bool ?? true) },
                                errorHandler: { _ in c.resume(returning: nil) })
        }
    }

    /// Opens an app, installing it first if the watch lacks it; a watchface becomes the default.
    static func open(_ id: UUID) async throws -> Bool {
        if let app = AppLibrary.shared.app(id), WatchSync.shared.isOnWatch(id) == false {
            WatchLink.shared.updateState(try await connect())
            return await withCheckedContinuation { c in
                WatchLink.shared.send(app) { c.resume(returning: $0) }
            }
        }
        return try await send([CompanionKeys.kind: CompanionKeys.launch, CompanionKeys.identifier: id.uuidString])
    }

    static func apps(faces: Bool) -> [PebbleActionApp] {
        let own = AppLibrary.shared.apps.filter { $0.isWatchface == faces && !$0.isPluginOnly }
            .map { PebbleActionApp(id: $0.uuid, name: $0.name) }
            + WatchSync.shared.watchOnly.filter { $0.isWatchface == faces }
            .map { PebbleActionApp(id: $0.id, name: $0.name) }
        return own.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            + (faces ? [] : PebbleActionApp.system)
    }
}

/// Pins added from Shortcuts, kept until two days after they end: like the calendar's, they go to
/// the watch again with every timeline sync, as a new or restored Pebble lacks them.
@MainActor
enum ShortcutPins {
    private static let key = "shortcuts.pins"

    private static var pins: [[String: Any]] {
        get {
            (UserDefaults.standard.array(forKey: key) as? [[String: Any]] ?? []).filter {
                let start = $0[CompanionKeys.start] as? Date ?? .distantPast
                let minutes = $0[CompanionKeys.minutes] as? Int ?? 0
                return start.addingTimeInterval(Double(minutes) * 60) > Date() - 2 * 86400
            }
        }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static func add(_ pin: [String: Any]) { pins += [pin] }

    static func resend() {
        let all = pins
        guard !all.isEmpty else { return }
        WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.pins, CompanionKeys.pins: all])
    }
}
