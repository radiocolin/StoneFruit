import Foundation
import Observation

/// A watchapp or watchface: its .pbw and what its appinfo.json says.
struct PebbleApp: Codable, Identifiable, Hashable {
    var uuid: UUID
    var name: String
    var author: String
    var isWatchface: Bool
    var configurable: Bool
    var hasJS: Bool
    /// Message key names to numbers (appinfo.json appKeys / messageKeys).
    var messageKeys: [String: Int]
    var storeID: String?
    /// Which store it came from (StoreSource.id).
    var storeSource: String?
    var iconURL: URL?
    var version: String?
    /// Comes with StoneFruit.
    var included: Bool?
    /// The appinfo.json `plugin` block, as JSON: the phone-side plugin this .pbw carries.
    var plugin: String?
    /// A settings page bundled in the .pbw (or a URL), used instead of showConfiguration.
    var configPage: String?
    /// A plugin with nothing to install on the watch.
    var pluginOnly: Bool?
    /// The permissions it asks for, for showing: "Internet: api.example.com", "Location".
    var permissions: [String]?
    /// appinfo.json's manifestVersion: 2 and up may use plugins.
    var manifestVersion: Int?
    var id: UUID { uuid }
    var isIncluded: Bool { included ?? false }
    var hasPlugin: Bool { plugin != nil }
    var isPluginOnly: Bool { pluginOnly ?? false }
}

/// The apps StoneFruit installs on the watch. The phone keeps each .pbw: the watch runs the
/// binary, the phone runs its PebbleKit JS.
@MainActor
@Observable
final class AppLibrary {
    static let shared = AppLibrary()

    private(set) var apps: [PebbleApp] = []

    private let dir: URL = {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Library", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private var indexURL: URL { dir.appendingPathComponent("index.json") }

    init() {
        if let data = try? Data(contentsOf: indexURL),
           let list = try? JSONDecoder().decode([PebbleApp].self, from: data) {
            apps = list
        }
        // Libraries from before plugins: read their appinfo.json again.
        if !UserDefaults.standard.bool(forKey: "library.pluginInfo") {
            UserDefaults.standard.set(true, forKey: "library.pluginInfo")
            for app in apps {
                guard let data = try? Data(contentsOf: pbwURL(for: app.uuid)) else { continue }
                var entry = (try? add(pbw: data))
                entry?.included = app.included
                if let entry, let i = apps.firstIndex(where: { $0.uuid == entry.uuid }) { apps[i] = entry }
            }
            save()
        }
    }

    /// The .pbw's files unpacked, for its bundled settings page and plugin script.
    func unpacked(_ uuid: UUID) -> URL? {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pbw/\(uuid.uuidString)", isDirectory: true)
        let pbw = pbwURL(for: uuid)
        let stamp = dir.appendingPathComponent(".unpacked")
        let modified = (try? pbw.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let unpackedAt = (try? stamp.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let modified, let unpackedAt, unpackedAt >= modified { return dir }
        guard let data = try? Data(contentsOf: pbw), let zip = ZipReader(data: data) else { return nil }
        try? FileManager.default.removeItem(at: dir)
        for name in zip.entries.keys where !name.hasSuffix("/") && !name.contains("..") {
            guard let contents = zip.contents(of: name) else { continue }
            let url = dir.appendingPathComponent(name)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? contents.write(to: url)
        }
        try? Data().write(to: stamp)
        return dir
    }

    /// A file of the .pbw as text, e.g. its plugin script.
    func text(of file: String, in uuid: UUID) -> String? {
        guard let data = try? Data(contentsOf: pbwURL(for: uuid)), let zip = ZipReader(data: data),
              let contents = zip.contents(of: file) else { return nil }
        return String(decoding: contents, as: UTF8.self)
    }

    func pbwURL(for uuid: UUID) -> URL { dir.appendingPathComponent("\(uuid.uuidString).pbw") }

    func app(_ uuid: UUID) -> PebbleApp? { apps.first { $0.uuid == uuid } }

    /// The app's PebbleKit JS, if it has any.
    func javascript(for uuid: UUID) -> String? {
        guard let data = try? Data(contentsOf: pbwURL(for: uuid)), let zip = ZipReader(data: data) else { return nil }
        return Self.javascriptEntry(in: zip).flatMap { zip.contents(of: $0) }.map { String(decoding: $0, as: UTF8.self) }
    }

    /// Adds a .pbw to the library, replacing an older version. Returns the app.
    @discardableResult
    func add(pbw: Data, storeID: String? = nil, storeSource: String? = nil, iconURL: URL? = nil) throws -> PebbleApp {
        guard let zip = ZipReader(data: pbw), let infoData = zip.contents(of: "appinfo.json"),
              let info = try JSONSerialization.jsonObject(with: infoData) as? [String: Any],
              let uuidString = info["uuid"] as? String, let uuid = UUID(uuidString: uuidString) else {
            throw NSError(domain: "StoneFruit", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Not a Pebble app (.pbw)"])
        }
        var keys: [String: Int] = [:]
        for field in ["appKeys", "messageKeys"] {
            if let dict = info[field] as? [String: Any] {
                for (k, v) in dict { if let n = (v as? NSNumber)?.intValue { keys[k] = n } }
            }
        }
        let watchapp = info["watchapp"] as? [String: Any]
        let caps = info["capabilities"] as? [String] ?? []
        let existing = app(uuid)
        var plugin: String?
        if var block = info["plugin"] as? [String: Any] {
            if block["uuid"] == nil { block["uuid"] = uuid.uuidString.lowercased() }
            if block["name"] == nil { block["name"] = info["shortName"] ?? info["displayName"] ?? "Plugin" }
            plugin = (try? JSONSerialization.data(withJSONObject: block)).map { String(decoding: $0, as: UTF8.self) }
        }
        let hasBinary = zip.entries.keys.contains { $0.hasSuffix("pebble-app.bin") }
        let pluginScript = (info["plugin"] as? [String: Any])?["script"] as? String
        let pluginOnly = plugin != nil && (info["projectType"] as? String == "plugin" || !hasBinary)
        let permissions = (info["usesPermissions"] as? [Any] ?? []).compactMap { p -> String? in
            if let name = p as? String { return name }
            guard let d = p as? [String: Any], let name = d["name"] as? String else { return nil }
            let domains = (d["parameters"] as? [String: Any])?["domains"] as? [String] ?? []
            return domains.isEmpty ? name : "\(name): \(domains.joined(separator: ", "))"
        }
        let entry = PebbleApp(
            uuid: uuid,
            name: info["longName"] as? String ?? info["shortName"] as? String ?? "App",
            author: info["companyName"] as? String ?? "",
            isWatchface: watchapp?["watchface"] as? Bool ?? false,
            configurable: caps.contains("configurable"),
            hasJS: !pluginOnly && Self.javascriptEntry(in: zip, excluding: pluginScript) != nil,
            messageKeys: keys,
            storeID: storeID ?? existing?.storeID,
            storeSource: storeSource ?? existing?.storeSource,
            iconURL: iconURL ?? existing?.iconURL,
            version: info["versionLabel"] as? String,
            plugin: plugin,
            configPage: info["configPage"] as? String,
            pluginOnly: pluginOnly,
            permissions: permissions.isEmpty ? nil : permissions,
            manifestVersion: (info["manifestVersion"] as? NSNumber)?.intValue)
        try pbw.write(to: pbwURL(for: uuid))
        apps.removeAll { $0.uuid == uuid }
        apps.append(entry)
        apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        save()
        // Later: the host reads the library, which may be starting up now.
        Task { @MainActor in PluginHost.shared.libraryChanged() }
        return entry
    }

    /// The app's PebbleKit JS: pebble-js-app.js, or the one script at the top of the bundle
    /// that single-file builds package under its own name.
    private static func javascriptEntry(in zip: ZipReader, excluding plugin: String? = nil) -> String? {
        if zip.entries["pebble-js-app.js"] != nil { return "pebble-js-app.js" }
        let scripts = zip.entries.keys.filter { $0.hasSuffix(".js") && !$0.contains("/") && $0 != plugin }
        return scripts.count == 1 ? scripts.first : nil
    }

    /// An app that comes with StoneFruit, in the app's bundle.
    struct BundledApp: Identifiable {
        let url: URL
        let uuid: UUID
        let name: String
        let isWatchface: Bool
        var id: UUID { uuid }
    }

    /// The apps that come with StoneFruit.
    static let bundled: [BundledApp] = (Bundle.main.urls(forResourcesWithExtension: "pbw", subdirectory: nil) ?? [])
        .compactMap { url in
            guard let data = try? Data(contentsOf: url), let zip = ZipReader(data: data),
                  let infoData = zip.contents(of: "appinfo.json"),
                  let info = try? JSONSerialization.jsonObject(with: infoData) as? [String: Any],
                  let uuid = (info["uuid"] as? String).flatMap(UUID.init(uuidString:)) else { return nil }
            return BundledApp(url: url, uuid: uuid,
                              name: info["longName"] as? String ?? info["shortName"] as? String ?? "App",
                              isWatchface: (info["watchapp"] as? [String: Any])?["watchface"] as? Bool ?? false)
        }
        .sorted { $0.name < $1.name }

    /// The apps that come with StoneFruit and aren't in the library: removed, so they can be
    /// added again.
    var missingBundled: [BundledApp] { Self.bundled.filter { app($0.uuid) == nil } }

    private static let addedKey = "library.includedUUIDs"

    /// Adds each app that comes with StoneFruit once, the first time this version has it; one
    /// removed later stays removed until it's added again from My Apps. An included app still in
    /// the library takes this version's build, so reinstalling it sends the current one. Returns
    /// the apps added, and those updated.
    @discardableResult
    func addIncludedApps() -> (added: [PebbleApp], updated: [PebbleApp]) {
        let defaults = UserDefaults.standard
        var added = Set(defaults.stringArray(forKey: Self.addedKey) ?? [])
        if defaults.bool(forKey: "library.includedAdded") && added.isEmpty {
            // Before each was tracked, StoneFruit Face was the only one.
            added.insert("5F0E5D3C-7A1B-4E8E-9B0A-570E5F7A11FE")
        }
        var new: [PebbleApp] = []
        var updated: [PebbleApp] = []
        for bundled in Self.bundled where !added.contains(bundled.uuid.uuidString) {
            added.insert(bundled.uuid.uuidString)
            if let app = addBundled(bundled) { new.append(app) }
        }
        for bundled in Self.bundled {
            guard app(bundled.uuid)?.isIncluded == true, !new.contains(where: { $0.uuid == bundled.uuid }),
                  let current = try? Data(contentsOf: bundled.url),
                  current != (try? Data(contentsOf: pbwURL(for: bundled.uuid))),
                  let app = addBundled(bundled) else { continue }
            updated.append(app)
        }
        defaults.set(Array(added).sorted(), forKey: Self.addedKey)
        defaults.set(true, forKey: "library.includedAdded")
        return (new, updated)
    }

    /// Adds an app that comes with StoneFruit to the library.
    @discardableResult
    func addBundled(_ bundled: BundledApp) -> PebbleApp? {
        guard let data = try? Data(contentsOf: bundled.url), var app = try? add(pbw: data) else { return nil }
        app.included = true
        if let i = apps.firstIndex(where: { $0.uuid == app.uuid }) { apps[i] = app }
        save()
        return app
    }

    func remove(_ app: PebbleApp) {
        try? FileManager.default.removeItem(at: pbwURL(for: app.uuid))
        apps.removeAll { $0.uuid == app.uuid }
        save()
        PKJSStorage.clear(app.uuid)
        PluginSecureStorage.clear(app.uuid)
        TimelineEmulator.removeAll(for: app)
        // Later: the host reads the library, which may be starting up now.
        Task { @MainActor in PluginHost.shared.libraryChanged() }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(apps) { try? data.write(to: indexURL) }
    }
}
