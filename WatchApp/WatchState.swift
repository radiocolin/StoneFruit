import CryptoKit
import Foundation
import Observation
import os
import PebbleOS
import WatchConnectivity

/// Keeps this watch's Pebble in step with the iPhone, which is where it comes back from when
/// StoneFruit is installed again or the Pebble erased.
///
/// The watch tells the iPhone which Pebble this is (an id that changes whenever the flash is new
/// or restored) and the apps PebbleOS has installed, and backs the Pebble up to it now and then.
/// For a new flash, the iPhone sends its latest backup, which the watch offers to restore: that
/// takes a restart, as PebbleOS reads its flash when it boots. Then the iPhone puts back what's
/// newer than the backup: apps, the timeline, settings.
@MainActor
@Observable
final class WatchState {
    static let shared = WatchState()

    private struct Identity: Codable {
        var id: String
        /// Started empty, and the iPhone hasn't said whether there's a backup for it.
        var fresh: Bool
        /// Erased on the watch: the iPhone doesn't restore it, only puts back its apps.
        var reset: Bool
    }

    private var identity = Identity(id: UUID().uuidString, fresh: false, reset: false)
    /// The apps PebbleOS has installed, once it has said, by UUID.
    private(set) var apps: [String]?
    /// Their names, whether each is a watchface, and their versions, for the iPhone to list
    /// those it doesn't have.
    private(set) var appInfo: [[String: Any]] = []
    /// The apps that come with StoneFruit, still to go on a new Pebble; the StoneFruit face
    /// last, which opens it.
    private var defaults: [URL] = []
    /// A backup from the iPhone, waiting for the person to restore it or not.
    private(set) var offer: (file: URL, date: Date)?
    /// Restoring is chosen: StoneFruit has to be opened again.
    private(set) var restartNeeded = false
    /// The version of StoneFruit that made a backup this one couldn't restore.
    var tooNew: String?

    private static var dir: URL { PebbleEngine.dataDirectory }
    private static var identityURL: URL { dir.appendingPathComponent("identity.json") }
    private static var erasedURL: URL { dir.appendingPathComponent("erased") }
    private static var restoreURL: URL { dir.appendingPathComponent("restore.sfbak") }
    private static var flashURL: URL { dir.appendingPathComponent("flash.bin") }
    nonisolated private static var scriptsURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pkjs", isDirectory: true)
    }

    private init() {}

    // MARK: Before PebbleOS boots

    /// Restores a backup the person chose last time, then works out which Pebble this is.
    func prepare() {
        let fm = FileManager.default
        if fm.fileExists(atPath: Self.restoreURL.path) {
            defer { try? fm.removeItem(at: Self.restoreURL) }
            do {
                try PebbleBackup.restore(try Data(contentsOf: Self.restoreURL), flash: Self.flashURL,
                                         scripts: Self.scriptsURL)
                try? fm.removeItem(at: Self.dir.appendingPathComponent("retained.bin"))
                PebbleEngine.bootAttempts = 0
                identity = Identity(id: UUID().uuidString, fresh: false, reset: false)
                save()
                try? fm.removeItem(at: Self.erasedURL)
                log("restored from the iPhone's backup")
                return
            } catch {
                log("could not restore: \(error)")
            }
        }
        if fm.fileExists(atPath: Self.flashURL.path), let data = try? Data(contentsOf: Self.identityURL),
           let saved = try? JSONDecoder().decode(Identity.self, from: data) {
            identity = saved
            return
        }
        // A new flash; or one from before StoneFruit kept track, which isn't empty.
        let empty = !fm.fileExists(atPath: Self.flashURL.path)
        identity = Identity(id: UUID().uuidString, fresh: empty, reset: empty && fm.fileExists(atPath: Self.erasedURL.path))
        try? fm.removeItem(at: Self.erasedURL)
        save()
        if empty { defaults = Self.bundledApps() }
        log(empty ? "new Pebble\(identity.reset ? ", erased on purpose" : "")" : "Pebble from before")
    }

    /// The person erases the Pebble: the iPhone shouldn't put the old one back.
    static func markErased() {
        FileManager.default.createFile(atPath: erasedURL.path, contents: nil)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(identity) { try? data.write(to: Self.identityURL) }
    }

    // MARK: While running

    func start() {
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        pbl_embed_set_apps_callback({ records, count, _ in
            var list: [[String: Any]] = []
            let size = Int(PBL_EMBED_APP_RECORD_SIZE)
            for i in 0 ..< Int(count) {
                let r = UnsafeBufferPointer(start: records! + size * i, count: size)
                let uuid = UUID(uuid: (r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7],
                                       r[8], r[9], r[10], r[11], r[12], r[13], r[14], r[15]))
                let flags = (0 ..< 4).reduce(UInt32(0)) { $0 | UInt32(r[16 + $1]) << (8 * $1) }
                let name = String(decoding: r[24...].prefix { $0 != 0 }, as: UTF8.self)
                list.append([CompanionKeys.identifier: uuid.uuidString, CompanionKeys.name: name,
                             CompanionKeys.watchface: flags & 1 != 0, CompanionKeys.version: "\(r[20]).\(r[21])"])
            }
            Task { @MainActor in WatchState.shared.appsListed(list) }
        }, ctx)
        pbl_embed_set_snapshot_callback({ data, len, _ in
            // On a firmware thread, with the flash held still: compress it and let go.
            let request = WatchState.snapshotRequest.withLock { $0 }
            let flash = UnsafeRawBufferPointer(start: data, count: len)
            // The flash alone says whether anything changed: the archive has its date in it.
            let hash = SHA256.hash(data: flash).map { String(format: "%02x", $0) }.joined()
            guard let request,
                  request.force || hash != UserDefaults.standard.string(forKey: WatchState.lastHashKey) else {
                Task { @MainActor in WatchState.shared.snapshotTaken(nil, hash: hash) }
                return
            }
            let archive = try? PebbleBackup.make(flash: flash, scripts: WatchState.scriptsURL, info: request.info)
            Task { @MainActor in WatchState.shared.snapshotTaken(archive, hash: hash) }
        }, ctx)
        // Now and then while it runs too: a crash before it goes to the background would lose
        // everything since the last backup. Only if something changed.
        Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { _ in
            Task { @MainActor in WatchState.shared.backUp() }
        }
    }

    /// PebbleOS has drawn its first frame: it can take requests. Before, they could reach it
    /// while it was still starting.
    func firmwareUp() {
        guard !up else { return }
        up = true
        pbl_embed_list_apps()
        installNextDefault()
    }

    private var up = false

    /// The .pbw files the watch app carries: the same as the iPhone's included apps.
    private static func bundledApps() -> [URL] {
        let urls = Bundle.main.urls(forResourcesWithExtension: "pbw", subdirectory: nil) ?? []
        let face = urls.filter { $0.lastPathComponent == "StoneFruit Face.pbw" }
        return urls.filter { $0.lastPathComponent != "StoneFruit Face.pbw" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } + face
    }

    /// Installs the next of the included apps: one at a time, as PebbleOS takes only a few at
    /// once. Each install ends with PebbleOS listing its apps, which brings the next.
    private func installNextDefault() {
        guard up, let next = defaults.first else { return }
        guard let pbw = try? Data(contentsOf: next) else {
            defaults.removeFirst()
            return installNextDefault()
        }
        let last = defaults.count == 1
        if PebbleEngine.shared.install(pbw: pbw, quiet: !last) {
            defaults.removeFirst()
            log("installing \(next.deletingPathExtension().lastPathComponent)")
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.installNextDefault() }
        }
    }

    /// Asks PebbleOS again, e.g. after an app was removed. It says by itself after installs.
    func refreshApps() {
        guard up else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { pbl_embed_list_apps() }
    }

    private func appsListed(_ list: [[String: Any]]) {
        installNextDefault()
        let sorted = list.compactMap { $0[CompanionKeys.identifier] as? String }.sorted()
        let names = list.map { "\($0[CompanionKeys.name] ?? "")\($0[CompanionKeys.version] ?? "")" }.sorted()
        guard sorted != apps || names != appInfo.map({ "\($0[CompanionKeys.name] ?? "")\($0[CompanionKeys.version] ?? "")" }).sorted()
        else { return }
        apps = sorted
        appInfo = list
        log("\(sorted.count) apps installed")
        WatchSettings.shared.publish()
    }

    /// For the application context.
    var context: [String: Any] {
        var c: [String: Any] = [CompanionKeys.flashID: identity.id, CompanionKeys.fresh: identity.fresh,
                                CompanionKeys.reset: identity.reset]
        if let apps {
            c[CompanionKeys.apps] = apps
            c[CompanionKeys.appInfo] = appInfo
        }
        return c
    }

    // MARK: Backups

    private var backingUp = false
    /// What the next backup is, for the firmware thread that takes it.
    private nonisolated static let snapshotRequest =
        OSAllocatedUnfairLock<(info: PebbleBackup.Info, force: Bool)?>(initialState: nil)
    private static let lastBackupKey = "backup.last"
    nonisolated static let lastHashKey = "backup.hash"

    /// Backs the Pebble up to the iPhone if it changed, at most every quarter of an hour unless
    /// asked. Not while it's fresh: an empty Pebble mustn't replace the backup it may be
    /// restored from.
    func backUp(force: Bool = false) {
        let session = WCSession.default
        guard up, !identity.fresh, !backingUp, PebbleEngine.shared.state == .running,
              session.activationState == .activated, session.isCompanionAppInstalled else { return }
        let last = UserDefaults.standard.object(forKey: Self.lastBackupKey) as? Date ?? .distantPast
        guard force || Date().timeIntervalSince(last) > 15 * 60 else { return }
        backingUp = true
        let request = (info: PebbleBackup.Info(flashID: identity.id, date: Date(), made: PebbleBackup.version), force: force)
        Self.snapshotRequest.withLock { $0 = request }
        pbl_embed_snapshot_flash()
    }

    /// A backup taken, or nil if the flash is as it was last time.
    private func snapshotTaken(_ archive: Data?, hash: String) {
        backingUp = false
        UserDefaults.standard.set(Date(), forKey: Self.lastBackupKey)
        guard let archive else { return }
        let metadata: [String: Any] = [CompanionKeys.kind: CompanionKeys.backup, CompanionKeys.flashID: identity.id,
                                       CompanionKeys.date: Date()]
        if WCSession.default.isReachable {
            FileChunks.send(archive, metadata: metadata) { ok in
                if ok {
                    UserDefaults.standard.set(hash, forKey: Self.lastHashKey)
                    self.log("backup of \(archive.count / 1024) KB sent")
                } else {
                    self.sendFile(archive, hash: hash, metadata: metadata)
                }
            }
        } else {
            sendFile(archive, hash: hash, metadata: metadata)
        }
    }

    /// For when the iPhone isn't reachable: it arrives some time later.
    private func sendFile(_ archive: Data, hash: String, metadata: [String: Any]) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pebble-\(hash.prefix(12)).sfbak")
        do {
            try archive.write(to: file)
        } catch {
            return log("could not write the backup: \(error)")
        }
        UserDefaults.standard.set(hash, forKey: Self.lastHashKey)
        // Older backups still on their way are out of date.
        for transfer in WCSession.default.outstandingFileTransfers
        where transfer.file.metadata?[CompanionKeys.kind] as? String == CompanionKeys.backup {
            transfer.cancel()
        }
        WCSession.default.transferFile(file, metadata: metadata)
        log("backup of \(archive.count / 1024) KB queued")
    }

    /// A backup sent: its copy can go.
    nonisolated static func transferFinished(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
    }

    // MARK: Restoring

    /// The iPhone has a backup for this Pebble.
    func received(restore file: URL, date: Date, force: Bool) {
        log("backup from \(date) offered\(identity.fresh || force ? "" : ", but this Pebble isn't new")")
        guard identity.fresh || force else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        // One from a newer StoneFruit may have a flash this PebbleOS can't read.
        if let info = (try? Data(contentsOf: file)).flatMap(PebbleBackup.info(of:)),
           !PebbleBackup.canRestore(made: info.made) {
            log("backup made by StoneFruit \(info.made), newer than this one")
            try? FileManager.default.removeItem(at: file)
            tooNew = info.made
            if identity.fresh { settle() }
            return
        }
        if let old = offer?.file { try? FileManager.default.removeItem(at: old) }
        offer = (file, date)
    }

    /// The iPhone has none.
    func noBackup() {
        guard identity.fresh else { return }
        settle()
    }

    func acceptRestore() {
        guard let offer else { return }
        do {
            try? FileManager.default.removeItem(at: Self.restoreURL)
            try FileManager.default.moveItem(at: offer.file, to: Self.restoreURL)
            self.offer = nil
            restartNeeded = true
        } catch {
            log("could not keep the backup: \(error)")
        }
    }

    func declineRestore() {
        if let file = offer?.file { try? FileManager.default.removeItem(at: file) }
        offer = nil
        settle()
    }

    /// Keeps this Pebble as it is: from now on it's backed up, and the iPhone fills it in.
    private func settle() {
        identity.fresh = false
        save()
        WatchSettings.shared.publish()
    }

    private func log(_ text: String) {
        #if DEBUG
        print("state: \(text)")
        #endif
    }
}
