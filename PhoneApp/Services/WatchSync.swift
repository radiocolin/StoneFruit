import Foundation
import Observation
import WatchConnectivity

/// Keeps the watch's Pebble in step with the iPhone, which outlives it: StoneFruit can be
/// deleted from the watch and installed again, or the Pebble erased, while the iPhone keeps
/// everything.
///
/// The watch says which Pebble it runs (an id that changes whenever its flash is new or
/// restored) and which apps PebbleOS has installed, and sends backups of its flash. When the
/// Pebble is new, the iPhone sends its latest backup to restore, unless the Pebble was erased on
/// purpose; then, for any Pebble it hasn't seen, it puts back what it knows that the Pebble
/// lacks: the apps that should be there, the timeline, the apps' stored settings, and the
/// watch's settings, the watchface last.
@MainActor
@Observable
final class WatchSync {
    static let shared = WatchSync()

    /// The apps PebbleOS says it has, once the watch has said.
    private(set) var watchApps: Set<UUID>?
    /// What the watch says of each of them.
    private(set) var watchInfo: [UUID: WatchApp] = [:]

    struct WatchApp: Codable, Identifiable, Hashable {
        let id: UUID
        let name: String
        let isWatchface: Bool
        let version: String?
    }

    /// Apps on the watch that My Apps doesn't have, and couldn't get from the store: they can
    /// only be removed.
    var watchOnly: [WatchApp] {
        guard let watchApps else { return [] }
        return watchApps.filter { AppLibrary.shared.app($0) == nil && !adopting.contains($0) }
            .map { watchInfo[$0] ?? WatchApp(id: $0, name: "Unknown app", isWatchface: false, version: nil) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Apps on the watch being fetched from the store, and those the store didn't have.
    private var adopting: Set<UUID> = []
    private var notInStore: Set<UUID> {
        get { Set((defaults.stringArray(forKey: Self.notInStoreKey) ?? []).compactMap(UUID.init(uuidString:))) }
        set { defaults.set(newValue.map(\.uuidString), forKey: Self.notInStoreKey) }
    }
    private(set) var backup: Backup?

    struct Backup: Codable {
        let date: Date
        let size: Int
    }

    private let defaults = UserDefaults.standard
    private static let flashIDKey = "watch.flashID"
    private static let wantedKey = "watch.wantedApps"
    private static let offeredKey = "watch.restoreOffered"
    private static let backupInfoKey = "watch.backup"
    private static let notInStoreKey = "watch.notInStore"
    private static let deletedKey = "watch.deleted"
    private static let offeredAppsKey = "watch.offeredApps"

    /// Apps new to My Apps, to send the watch if it doesn't have them when it next reports.
    private var offered: Set<UUID> {
        get { Set((defaults.stringArray(forKey: Self.offeredAppsKey) ?? []).compactMap(UUID.init(uuidString:))) }
        set { defaults.set(newValue.map(\.uuidString), forKey: Self.offeredAppsKey) }
    }

    func offer(_ uuids: [UUID]) {
        offered.formUnion(uuids)
    }

    private func sendOffered(_ apps: Set<UUID>) {
        let send = offered.subtracting(apps).compactMap { AppLibrary.shared.app($0) }
        offered = []
        for app in send {
            wanted.insert(app.uuid)
            WatchLink.shared.send(app, quiet: true)
        }
    }

    /// Apps taken off the watch that it may still list, until it says they're gone: a report
    /// from before mustn't bring them back.
    private var deleted: Set<UUID> {
        get { Set((defaults.stringArray(forKey: Self.deletedKey) ?? []).compactMap(UUID.init(uuidString:))) }
        set { defaults.set(newValue.map(\.uuidString), forKey: Self.deletedKey) }
    }
    private static let infoKey = "watch.appInfo"

    /// The Pebble the iPhone last knew.
    private var flashID: String? {
        get { defaults.string(forKey: Self.flashIDKey) }
        set { defaults.set(newValue, forKey: Self.flashIDKey) }
    }

    /// The apps that should be on the watch: put there through StoneFruit, or found there.
    private var wanted: Set<UUID> {
        get { Set((defaults.stringArray(forKey: Self.wantedKey) ?? []).compactMap(UUID.init(uuidString:))) }
        set { defaults.set(newValue.map(\.uuidString).sorted(), forKey: Self.wantedKey) }
    }

    /// The Pebble a backup went to, so it's offered once.
    private var restoreOffered: String? {
        get { defaults.string(forKey: Self.offeredKey) }
        set { defaults.set(newValue, forKey: Self.offeredKey) }
    }

    /// What to put on a new Pebble once it says which apps it has.
    private var catchUp: (settings: [String: Data], appPrefs: [String: Any])?
    /// The watchface to set once the apps are back.
    private var watchface: Data?

    private static var backupDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WatchBackup", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var backupURL: URL { backupDir.appendingPathComponent("pebble.sfbak") }
    private static var previousURL: URL { backupDir.appendingPathComponent("pebble-previous.sfbak") }

    private init() {
        if let data = defaults.data(forKey: Self.infoKey),
           let saved = try? JSONDecoder().decode([WatchApp].self, from: data) {
            watchInfo = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
        if let data = defaults.data(forKey: Self.backupInfoKey),
           FileManager.default.fileExists(atPath: Self.backupURL.path) {
            backup = try? JSONDecoder().decode(Backup.self, from: data)
        }
    }

    // MARK: What's on the watch

    /// Whether an app is on the watch; nil until the watch has said.
    func isOnWatch(_ uuid: UUID) -> Bool? {
        watchApps.map { $0.contains(uuid) }
    }

    /// Sent to the watch: it should stay there.
    func sent(_ uuid: UUID) {
        wanted.insert(uuid)
        watchApps?.insert(uuid)
    }

    /// Taken off the watch.
    func removed(_ uuid: UUID) {
        deleted.insert(uuid)
        wanted.remove(uuid)
        watchApps?.remove(uuid)
        watchInfo[uuid] = nil
    }

    // MARK: The watch's report

    /// The watch's application context, before PebbleSettings takes the settings in it: those
    /// it held are what a new Pebble gets back. False while a new Pebble waits to be restored
    /// or not: its settings mustn't replace those it may get back.
    @discardableResult
    func update(from context: [String: Any]) -> Bool {
        // A watch app from before StoneFruit kept track says nothing of this.
        guard let id = context[CompanionKeys.flashID] as? String else { return true }
        let watchSettings = context[CompanionKeys.settings] as? [String: Data] ?? [:]
        let fresh = context[CompanionKeys.fresh] as? Bool ?? false
        let reset = context[CompanionKeys.reset] as? Bool ?? false
        let reported = (context[CompanionKeys.apps] as? [String]).map { Set($0.compactMap(UUID.init(uuidString:))) }
        if let reported { deleted = deleted.intersection(reported) }
        let apps = reported?.subtracting(deleted)
        if let apps {
            watchApps = apps
            remember(context[CompanionKeys.appInfo] as? [[String: Any]] ?? [])
        }

        if id != flashID {
            guard let known = flashID else {
                // The first report, once it says which apps it has: My Apps and the watch get
                // each other's, so both have them all.
                guard let apps else { return true }
                flashID = id
                let library = Set(AppLibrary.shared.apps.filter { !$0.isPluginOnly }.map(\.uuid))
                wanted = apps.union(library)
                let missing = library.subtracting(apps).compactMap { AppLibrary.shared.app($0) }
                log("first report from the watch: \(missing.count) apps to send it")
                for app in missing { WatchLink.shared.send(app, quiet: true) }
                offered = []
                adopt(apps)
                return true
            }
            if fresh {
                if !reset, backup != nil {
                    if restoreOffered != id {
                        restoreOffered = id
                        sendRestore(force: false)
                    }
                    // The watch restores it, or starts fresh; either way its id changes.
                    return false
                }
                WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.noRestore])
            }
            log("a new Pebble (was \(known.prefix(8)), now \(id.prefix(8)))")
            flashID = id
            catchUp = (PebbleSettings.shared.values, PebbleSettings.shared.app)
        }
        if let pending = catchUp, let apps {
            catchUp = nil
            putBack(apps: apps, settings: pending.settings, appPrefs: pending.appPrefs, watchSettings: watchSettings)
        } else if let apps, catchUp == nil {
            // The same Pebble: what it has is the truth, with what's still on its way.
            wanted = apps.union(WatchLink.shared.pendingInstalls)
        }
        if let apps {
            adopt(apps)
            sendOffered(apps)
        }
        return true
    }

    private func remember(_ info: [[String: Any]]) {
        for app in info {
            guard let id = (app[CompanionKeys.identifier] as? String).flatMap(UUID.init(uuidString:)) else { continue }
            watchInfo[id] = WatchApp(id: id, name: app[CompanionKeys.name] as? String ?? "App",
                                     isWatchface: app[CompanionKeys.watchface] as? Bool ?? false,
                                     version: app[CompanionKeys.version] as? String)
        }
        if let watchApps { watchInfo = watchInfo.filter { watchApps.contains($0.key) } }
        if let data = try? JSONEncoder().encode(Array(watchInfo.values)) { defaults.set(data, forKey: Self.infoKey) }
    }

    /// Puts the watch's apps that My Apps lacks into it: those included with StoneFruit from
    /// the app, others from the store, by UUID. What neither has stays listed as on the watch.
    private func adopt(_ apps: Set<UUID>) {
        let library = AppLibrary.shared
        for uuid in apps where library.app(uuid) == nil && !adopting.contains(uuid) {
            if let bundled = AppLibrary.bundled.first(where: { $0.uuid == uuid }) {
                _ = library.addBundled(bundled)
                continue
            }
            guard !notInStore.contains(uuid) else { continue }
            adopting.insert(uuid)
            Task {
                defer { adopting.remove(uuid) }
                guard let (source, app) = await StoreAPI.find(uuid: uuid),
                      let pbw = try? await StoreAPI.downloadPBW(app),
                      let entry = try? AppLibrary.shared.add(pbw: pbw, storeID: app.id, storeSource: source.id,
                                                             iconURL: app.iconURL) else {
                    notInStore.insert(uuid)
                    return log("\(watchInfo[uuid]?.name ?? uuid.uuidString) isn't in the store")
                }
                AppUpdater.shared.installed(entry)
                log("added \(entry.name) from the store, as it's on the watch")
            }
        }
    }

    /// Takes an app off the watch that My Apps doesn't have.
    func removeFromWatch(_ app: WatchApp) {
        WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.appDelete, CompanionKeys.identifier: app.id.uuidString])
        removed(app.id)
    }

    /// Fills in a Pebble the iPhone hasn't seen: restored from an older backup, or new.
    private func putBack(apps: Set<UUID>, settings: [String: Data], appPrefs: [String: Any],
                         watchSettings: [String: Data]) {
        let library = AppLibrary.shared
        let missing = wanted.subtracting(apps).compactMap { library.app($0) }.filter { !$0.isPluginOnly }
        log("putting back \(missing.count) apps, the timeline and settings")
        for app in missing { WatchLink.shared.send(app, quiet: true) }

        // The watch's settings as they were, but the watchface: that waits for its app.
        for (key, value) in settings where watchSettings[key] != value {
            if key == "watchface" {
                watchface = value
                continue
            }
            WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.settingsSet,
                                      CompanionKeys.key: key, CompanionKeys.value: value])
        }
        for (key, value) in appPrefs {
            WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.appPrefSet,
                                      CompanionKeys.key: key, CompanionKeys.value: value])
        }
        PKJSStorage.sendAllToWatch(library.apps.map(\.uuid))
        Task {
            await CalendarSync.shared.resync()
            await RemindersSync.shared.resync()
        }
        if missing.isEmpty { installsFinished() }
    }

    /// No app is waiting for the watch.
    func installsFinished() {
        guard let face = watchface else { return }
        watchface = nil
        WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.settingsSet,
                                  CompanionKeys.key: "watchface", CompanionKeys.value: face])
        if face.count == 16 {
            let b = [UInt8](face)
            let uuid = UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                                   b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
            if watchApps?.contains(uuid) ?? false || AppLibrary.shared.app(uuid) != nil {
                WatchLink.shared.launch(uuid: uuid)
            }
        }
    }

    // MARK: Backups

    /// A backup from the watch, of the Pebble the iPhone knows.
    nonisolated static func received(backup file: URL, metadata: [String: Any]) {
        // The file goes away when this returns.
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sfbak")
        guard (try? FileManager.default.copyItem(at: file, to: staging)) != nil else { return }
        let id = metadata[CompanionKeys.flashID] as? String
        let date = metadata[CompanionKeys.date] as? Date ?? Date()
        Task { @MainActor in WatchSync.shared.keep(staging, from: id, date: date) }
    }

    /// A backup that came as messages.
    func received(backup data: Data, metadata: [String: Any]) {
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sfbak")
        guard (try? data.write(to: staging)) != nil else { return }
        keep(staging, from: metadata[CompanionKeys.flashID] as? String, date: metadata[CompanionKeys.date] as? Date ?? Date())
    }

    private func keep(_ file: URL, from id: String?, date: Date) {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: file) }
        // Only the Pebble the iPhone knows: a new one must not replace the backup it may be
        // restored from.
        guard let id, id == flashID else { return log("backup from another Pebble ignored") }
        if let backup, date < backup.date { return }
        try? fm.removeItem(at: Self.previousURL)
        if fm.fileExists(atPath: Self.backupURL.path) { try? fm.moveItem(at: Self.backupURL, to: Self.previousURL) }
        do {
            try fm.copyItem(at: file, to: Self.backupURL)
        } catch {
            return log("could not keep the backup: \(error)")
        }
        let size = (try? fm.attributesOfItem(atPath: Self.backupURL.path)[.size] as? Int) ?? 0
        backup = Backup(date: date, size: size)
        if let data = try? JSONEncoder().encode(backup) { defaults.set(data, forKey: Self.backupInfoKey) }
        log("backup of \(size / 1024) KB from \(date)")
    }

    /// Asks the watch for a backup now.
    func backUpNow() {
        WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.backupNow])
    }

    /// Sends the backup to the watch, which offers to restore it.
    func sendRestore(force: Bool) {
        guard let backup, WCSession.default.activationState == .activated else { return }
        let metadata: [String: Any] = [CompanionKeys.kind: CompanionKeys.restore, CompanionKeys.date: backup.date,
                                       CompanionKeys.force: force]
        log("sending the backup from \(backup.date) to restore")
        guard WCSession.default.isReachable, let data = try? Data(contentsOf: Self.backupURL) else {
            WCSession.default.transferFile(Self.backupURL, metadata: metadata)
            return
        }
        FileChunks.send(data, metadata: metadata) { ok in
            self.log(ok ? "backup sent" : "couldn't send the backup now: it goes as a file")
            if !ok { WCSession.default.transferFile(Self.backupURL, metadata: metadata) }
        }
    }

    private func log(_ text: String) {
        #if DEBUG
        print("watch sync: \(text)")
        #endif
    }
}
