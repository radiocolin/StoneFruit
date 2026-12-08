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
    var id: UUID { uuid }
    var isIncluded: Bool { included ?? false }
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
        let entry = PebbleApp(
            uuid: uuid,
            name: info["longName"] as? String ?? info["shortName"] as? String ?? "App",
            author: info["companyName"] as? String ?? "",
            isWatchface: watchapp?["watchface"] as? Bool ?? false,
            configurable: caps.contains("configurable"),
            hasJS: Self.javascriptEntry(in: zip) != nil,
            messageKeys: keys,
            storeID: storeID ?? existing?.storeID,
            storeSource: storeSource ?? existing?.storeSource,
            iconURL: iconURL ?? existing?.iconURL,
            version: info["versionLabel"] as? String)
        try pbw.write(to: pbwURL(for: uuid))
        apps.removeAll { $0.uuid == uuid }
        apps.append(entry)
        apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        save()
        return entry
    }

    /// The app's PebbleKit JS: pebble-js-app.js, or the one script at the top of the bundle
    /// that single-file builds package under its own name.
    private static func javascriptEntry(in zip: ZipReader) -> String? {
        if zip.entries["pebble-js-app.js"] != nil { return "pebble-js-app.js" }
        let scripts = zip.entries.keys.filter { $0.hasSuffix(".js") && !$0.contains("/") }
        return scripts.count == 1 ? scripts.first : nil
    }

    /// Adds the apps that come with StoneFruit, once.
    func addIncludedApps() {
        guard !UserDefaults.standard.bool(forKey: "library.includedAdded") else { return }
        UserDefaults.standard.set(true, forKey: "library.includedAdded")
        for url in Bundle.main.urls(forResourcesWithExtension: "pbw", subdirectory: nil) ?? [] {
            guard let data = try? Data(contentsOf: url), var app = try? add(pbw: data) else { continue }
            app.included = true
            if let i = apps.firstIndex(where: { $0.uuid == app.uuid }) { apps[i] = app }
        }
        save()
    }

    func remove(_ app: PebbleApp) {
        try? FileManager.default.removeItem(at: pbwURL(for: app.uuid))
        apps.removeAll { $0.uuid == app.uuid }
        save()
        PKJSStorage.clear(app.uuid)
        TimelineEmulator.removeAll(for: app)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(apps) { try? data.write(to: indexURL) }
    }
}
