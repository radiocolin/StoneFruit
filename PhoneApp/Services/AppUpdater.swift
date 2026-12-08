import Foundation
import Observation

/// Checks the store for newer releases of the apps in the library, and installs them when
/// automatic updates are on.
@MainActor
@Observable
final class AppUpdater {
    static let shared = AppUpdater()

    /// Newer store releases, by app UUID.
    private(set) var available: [UUID: StoreApp] = [:]
    private(set) var checking = false

    private static let lastCheckKey = "updates.lastCheck"
    static let autoKey = "updates.automatic"

    var automatic: Bool {
        UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true
    }

    /// Checks at most every few hours unless forced.
    func check(force: Bool = false) async {
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        guard !checking, force || Date().timeIntervalSince1970 - last > 4 * 3600 else { return }
        checking = true
        defer { checking = false }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)

        var found: [UUID: StoreApp] = [:]
        for app in AppLibrary.shared.apps {
            guard let id = app.storeID else { continue }
            let source = StoreSource.all.first { $0.id == app.storeSource } ?? .pebble
            guard let latest = try? await StoreAPI.app(source, id: id),
                  let version = latest.latest_release?.version, latest.latest_release?.pbw_file != nil,
                  Self.isNewer(version, than: app.version) else { continue }
            found[app.uuid] = latest
        }
        available = found
        if automatic {
            for (uuid, latest) in found {
                await Installer.shared.install(latest, source: StoreSource.all.first { $0.id == AppLibrary.shared.app(uuid)?.storeSource } ?? .pebble)
                available[uuid] = nil
            }
        }
    }

    func update(_ app: PebbleApp) async {
        guard let latest = available[app.uuid] else { return }
        await Installer.shared.install(latest, source: StoreSource.all.first { $0.id == app.storeSource } ?? .pebble)
        available[app.uuid] = nil
    }

    func installed(_ app: PebbleApp) {
        available[app.uuid] = nil
    }

    static func isNewer(_ a: String, than b: String?) -> Bool {
        guard let b, !b.isEmpty else { return false }
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }, pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0 ..< max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
