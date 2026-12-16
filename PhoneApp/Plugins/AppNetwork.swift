import Foundation

/// Which apps can send anything off the iPhone. As on Pebble, one that can't may read what
/// plugins serve without declaring it, since the data goes nowhere; here, once it has, it stays
/// off the network until it's removed or an update declares that it uses it.
enum AppNetwork {
    private static let lock = NSLock()
    private static let usedKey = "network.used", closedKey = "network.closed"

    private static func has(_ key: String, _ app: UUID) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(app.uuidString)
    }

    private static func set(_ key: String, _ app: UUID, _ on: Bool) {
        var all = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        if on ? all.insert(app.uuidString).inserted : all.remove(app.uuidString) != nil {
            UserDefaults.standard.set(all.sorted(), forKey: key)
        }
    }

    private static func declares(_ app: PebbleApp) -> Bool {
        ["Internet", "GlobalInternet", "LocalNetwork"].contains { PluginPermissions.covers(app.permissions ?? [], $0) }
    }

    /// Whether an app is on its way to the network, or a settings page of its own, which has the web.
    private static func reaches(_ app: PebbleApp) -> Bool {
        declares(app) || app.configPage != nil || app.configurable || has(usedKey, app.uuid)
    }

    static func canSend(_ app: PebbleApp) -> Bool { lock.withLock { reaches(app) } }

    /// An app asks for the network. False if it read something it doesn't declare.
    static func open(for app: PebbleApp) -> Bool {
        lock.withLock {
            if declares(app) { return true }
            if has(closedKey, app.uuid) { return false }
            set(usedKey, app.uuid, true)
            return true
        }
    }

    /// An app asks to read something it doesn't declare. True if it can't send it anywhere, and
    /// from now on it can't.
    static func close(for app: PebbleApp) -> Bool {
        lock.withLock {
            if reaches(app) { return false }
            set(closedKey, app.uuid, true)
            return true
        }
    }

    static func isClosed(_ app: PebbleApp) -> Bool { lock.withLock { !declares(app) && has(closedKey, app.uuid) } }

    static func forget(_ app: UUID) {
        lock.withLock {
            set(usedKey, app, false)
            set(closedKey, app, false)
        }
    }
}
