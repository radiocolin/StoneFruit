import Foundation
import Observation

/// The order of the watch's launcher and watchface list, as the Pebble app's locker arranges
/// it. PebbleOS keeps one list of app UUIDs (the App Order endpoint, 0xABCD: `01`, a count, the
/// UUIDs); apps it doesn't list come after, in install order. Built-in apps are listed too, so
/// they can move among the installed ones.
@MainActor
@Observable
final class LauncherOrder {
    static let shared = LauncherOrder()

    struct Entry: Identifiable, Hashable {
        let id: UUID
        let name: String
        /// A built-in app's SF Symbol; installed apps show their icon.
        let symbol: String?
    }

    /// PebbleOS's own apps that show in the launcher, in its default order.
    static let systemApps: [Entry] = [
        .init(id: UUID(uuidString: "07E0D9CB-8957-4BF7-9D42-35BF47CAADFE")!, name: "Settings", symbol: "gearshape"),
        .init(id: UUID(uuidString: "1F03293D-47AF-4F28-B960-F2B02A6DD757")!, name: "Music", symbol: "music.note"),
        .init(id: UUID(uuidString: "B2CAE818-10F8-46DF-AD2B-98AD2254A3C1")!, name: "Notifications", symbol: "bell"),
        .init(id: UUID(uuidString: "67A32D95-EF69-46D4-A0B9-854CC62F97F9")!, name: "Alarms", symbol: "alarm"),
        .init(id: UUID(uuidString: "18E443CE-38FD-47C8-84D5-6D0C775FBE55")!, name: "Watchfaces", symbol: "clock"),
        .init(id: UUID(uuidString: "61B22BC8-1E29-460D-A236-3FE409A439FF")!, name: "Weather", symbol: "cloud.sun"),
        .init(id: UUID(uuidString: "FEF82C82-7176-4E22-88DE-35A3FC18D43F")!, name: "Workout", symbol: "figure.run"),
        .init(id: UUID(uuidString: "36D8C6ED-4C83-4FA1-A9E2-8F12DC941F8C")!, name: "Health", symbol: "heart"),
        .init(id: UUID(uuidString: "426CCD53-B380-4D83-8D06-9893DE3477CE")!, name: "Timeline", symbol: "calendar.day.timeline.left"),
    ]

    static let systemFaces: [Entry] = [
        .init(id: UUID(uuidString: "8F3C8686-31A1-4F5F-91F5-01600C9BDC59")!, name: "TicToc", symbol: "clock"),
        .init(id: UUID(uuidString: "3AF858C3-16CB-4561-91E7-F1AD2DF8725F")!, name: "Kickstart", symbol: "figure.walk"),
    ]

    private var saved: [UUID] {
        get { (UserDefaults.standard.stringArray(forKey: "launcherOrder") ?? []).compactMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue.map(\.uuidString), forKey: "launcherOrder") }
    }

    /// The launcher's apps, in the order last arranged; apps added since come last.
    var apps: [Entry] { arranged(Self.systemApps + installed(faces: false)) }
    var faces: [Entry] { arranged(Self.systemFaces + installed(faces: true)) }

    private func installed(faces: Bool) -> [Entry] {
        AppLibrary.shared.apps
            .filter { $0.isWatchface == faces && !$0.isPluginOnly && WatchSync.shared.isOnWatch($0.uuid) != false }
            .map { Entry(id: $0.uuid, name: $0.name, symbol: nil) }
            + WatchSync.shared.watchOnly.filter { $0.isWatchface == faces }
            .map { Entry(id: $0.id, name: $0.name, symbol: faces ? "clock" : "app") }
    }

    private func arranged(_ entries: [Entry]) -> [Entry] {
        let order = saved
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return entries.enumerated().sorted { a, b in
            switch (rank[a.element.id], rank[b.element.id]) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element)
    }

    /// Saves a new order and sends it to the watch.
    func set(apps: [Entry], faces: [Entry]) {
        let ids = (apps + faces).map(\.id)
        saved = ids
        var msg = Data([0x01, UInt8(min(ids.count, 255))])
        for id in ids.prefix(255) { withUnsafeBytes(of: id.uuid) { msg.append(contentsOf: $0) } }
        WatchLink.shared.sendPP(endpoint: 0xABCD, msg) {
            Task { @MainActor in WatchLink.shared.show("Open StoneFruit on your watch to arrange it", symbol: "applewatch") }
        }
    }

    /// The watchface the watch opens to, as its settings say.
    var defaultFace: UUID? {
        guard let d = PebbleSettings.shared.values["watchface"], d.count == 16 else { return nil }
        let b = [UInt8](d)
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
