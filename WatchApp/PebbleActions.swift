import Foundation

/// How Shortcuts' actions (PebbleIntents) reach the Pebble when they run on the watch.
@MainActor
enum PebbleActions {
    /// Does what the message says, once PebbleOS is up: the action opens the app, so it soon is.
    static func send(_ message: [String: Any], onlyNow: Bool = false) async throws -> Bool {
        guard CompanionReceiver.shared.handle(message: message)["ok"] as? Bool ?? true else {
            throw PebbleActionError.refused
        }
        return true
    }

    /// Opens an app; a watchface becomes the default.
    static func open(_ id: UUID) async throws -> Bool {
        try await send([CompanionKeys.kind: CompanionKeys.launch, CompanionKeys.identifier: id.uuidString])
    }

    static func apps(faces: Bool) -> [PebbleActionApp] {
        let own = WatchState.shared.appInfo.compactMap { info -> PebbleActionApp? in
            guard info[CompanionKeys.watchface] as? Bool ?? false == faces,
                  let id = (info[CompanionKeys.identifier] as? String).flatMap(UUID.init(uuidString:)),
                  let name = info[CompanionKeys.name] as? String else { return nil }
            return PebbleActionApp(id: id, name: name)
        }
        return own.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            + (faces ? [] : PebbleActionApp.system)
    }
}
