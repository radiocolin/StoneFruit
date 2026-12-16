import Foundation

/// The Pebble app stores: Core Devices' (apps.repebble.com) and Rebble's (apps.rebble.io).
/// Both serve the same API the Pebble mobile apps browse, search through Algolia, and link each
/// release's .pbw.
struct StoreSource: Identifiable, Hashable {
    let id: String
    let name: String
    let api: URL
    let searchHost: String
    let algoliaApp: String
    let algoliaKey: String
    let algoliaIndex: String

    // Public, search-only keys, as the open source Pebble app ships them.
    static let pebble = StoreSource(
        id: "pebble", name: "Pebble", api: URL(string: "https://appstore-api.repebble.com/api")!,
        searchHost: "appsearch.cluster.repebble.com", algoliaApp: "GM3S9TRYO4",
        algoliaKey: "0b83b4f8e4e8e9793d2f1f93c21894aa", algoliaIndex: "apps")
    static let rebble = StoreSource(
        id: "rebble", name: "Rebble", api: URL(string: "https://appstore-api.rebble.io/api")!,
        searchHost: "7683OW76EQ-dsn.algolia.net", algoliaApp: "7683OW76EQ",
        algoliaKey: "252f4938082b8693a8a9fc0157d1d24f", algoliaIndex: "rebble-appstore-production")
    static let all = [pebble, rebble]
}

enum StoreKind: String, CaseIterable, Identifiable {
    case watchfaces, apps, plugins
    var id: String { rawValue }
    var title: String {
        switch self {
        case .watchfaces: return "Watchfaces"
        case .apps: return "Apps"
        case .plugins: return "Plugins"
        }
    }
    /// The search index's tag for the kind.
    var searchTag: String {
        switch self {
        case .watchfaces: return "watchface"
        case .apps: return "watchapp"
        case .plugins: return "plugin"
        }
    }
    /// Plugins (phone-side extensions) are only in the Pebble store.
    static func cases(for source: StoreSource) -> [StoreKind] {
        source.id == StoreSource.pebble.id ? allCases : [.watchfaces, .apps]
    }
}

struct StoreApp: Decodable, Identifiable, Hashable {
    struct Release: Decodable, Hashable {
        let pbw_file: String?
        let version: String?
        let release_notes: String?
        var published_date: String? = nil
    }
    struct Compatibility: Decodable, Hashable {
        let supported: Bool?
    }

    let id: String
    let title: String
    let author: String?
    let type: String?
    let uuid: String?
    let description: String?
    let hearts: Int?
    let category: String?
    let capabilities: [String]?
    let list_image: [String: String]?
    let icon_image: [String: String]?
    let screenshot_images: [[String: String]]?
    let latest_release: Release?
    let compatibility: [String: Compatibility]?
    let source: String?
    let website: String?
    var created_at: String? = nil
    var published_date: String? = nil

    /// When it was last released, for sorting by newest: Rebble has it on the app, Pebble on its release.
    var date: String { published_date ?? latest_release?.published_date ?? created_at ?? "" }

    var iconURL: URL? {
        let candidates = [list_image?["144x144"], list_image?["80x80"], icon_image?["48x48"], icon_image?["28x28"]]
        return candidates.compactMap { $0 }.first { !$0.isEmpty }.flatMap(URL.init(string:))
    }

    var screenshots: [URL] {
        (screenshot_images ?? []).compactMap { $0.values.first }.compactMap(URL.init(string:))
    }

    var isWatchface: Bool { type == "watchface" }
    var configurable: Bool { capabilities?.contains("configurable") ?? false }

    /// Runs on Emery, the platform StoneFruit's PebbleOS is.
    var supportsEmery: Bool { compatibility?["emery"]?.supported ?? true }

    static func == (a: StoreApp, b: StoreApp) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct StoreCollection: Identifiable {
    let name: String
    let slug: String
    let apps: [StoreApp]
    var id: String { slug }
}

struct StoreCategory: Decodable, Identifiable, Hashable {
    let name: String
    let slug: String
    let color: String?
    var id: String { slug }
}

enum StoreAPI {
    private struct Home: Decodable {
        struct Collection: Decodable {
            let name: String
            let slug: String
            let application_ids: [String]
        }
        let applications: [StoreApp]
        let collections: [Collection]
        let categories: [StoreCategory]
    }

    private struct Page: Decodable {
        struct Links: Decodable { let nextPage: String? }
        let data: [StoreApp]
        let links: Links?
    }

    private static func get<T: Decodable>(_ url: URL, as: T.Type) async throws -> T {
        var req = URLRequest(url: url)
        req.setValue("StoneFruit", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func url(_ source: StoreSource, _ path: String, _ extra: [URLQueryItem] = []) -> URL {
        var c = URLComponents(url: source.api.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        c.queryItems = [.init(name: "platform", value: "ios"), .init(name: "hardware", value: "emery")] + extra
        return c.url!
    }

    static func home(_ source: StoreSource, kind: StoreKind) async throws -> (collections: [StoreCollection], categories: [StoreCategory]) {
        let home = try await get(url(source, "v1/home/\(kind.rawValue)", [.init(name: "filter_hardware", value: "true")]), as: Home.self)
        let byID = Dictionary(home.applications.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let collections = home.collections.map { c in
            StoreCollection(name: c.name, slug: c.slug, apps: c.application_ids.compactMap { byID[$0] })
        }.filter { !$0.apps.isEmpty }
        return (collections, home.categories)
    }

    /// A collection (most-loved, all...) or a category, a page at a time.
    /// The apps in a page of a list, the most the stores send. Some come with fewer: they leave out
    /// apps that don't fit the watch. One past the end is empty.
    static let pageSize = 100

    static func list(_ source: StoreSource, kind: StoreKind, collection: String? = nil, category: String? = nil,
                     offset: Int = 0) async throws -> [StoreApp] {
        let path = category.map { "v1/apps/category/\($0)" } ?? "v1/apps/collection/\(collection ?? "all")/\(kind.rawValue)"
        let page = try await get(url(source, path, [.init(name: "limit", value: "\(pageSize)"), .init(name: "offset", value: "\(offset)"),
                                                    .init(name: "filter_hardware", value: "true")]), as: Page.self)
        return page.data
    }

    static func app(_ source: StoreSource, id: String) async throws -> StoreApp? {
        try await get(url(source, "v1/apps/id/\(id)"), as: Page.self).data.first
    }

    /// The store app with a UUID, from either store, with its release.
    static func find(uuid: UUID) async -> (StoreSource, StoreApp)? {
        let key = uuid.uuidString.lowercased()
        for source in StoreSource.all {
            for kind in [StoreKind.watchfaces, .apps] {
                guard let hit = try? await search(source, query: key, kind: kind)
                    .first(where: { $0.uuid?.lowercased() == key }) else { continue }
                if let full = try? await app(source, id: hit.id), full.latest_release?.pbw_file != nil {
                    return (source, full)
                }
            }
        }
        return nil
    }

    static func search(_ source: StoreSource, query: String, kind: StoreKind) async throws -> [StoreApp] {
        var req = URLRequest(url: URL(string: "https://\(source.searchHost)/1/indexes/\(source.algoliaIndex)/query")!)
        req.httpMethod = "POST"
        req.setValue(source.algoliaApp, forHTTPHeaderField: "X-Algolia-Application-Id")
        req.setValue(source.algoliaKey, forHTTPHeaderField: "X-Algolia-API-Key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var params = URLComponents()
        params.queryItems = [.init(name: "query", value: query), .init(name: "hitsPerPage", value: "40"),
                             .init(name: "tagFilters", value: "\(kind.searchTag),emery")]
        req.httpBody = try JSONSerialization.data(withJSONObject: ["params": params.percentEncodedQuery ?? ""])
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hits = json["hits"] as? [[String: Any]] else { return [] }
        // Hits are flattened records: keep what a row shows, the rest comes with the app's page.
        return hits.compactMap { h in
            guard let id = h["id"] as? String ?? h["objectID"] as? String, let title = h["title"] as? String else { return nil }
            let icon = (h["list_image"] as? String) ?? (h["icon_image"] as? String)
            // Screenshots of the Pebble Time 2 if the hit has them, else of another colour Pebble.
            var shots = h["screenshot_images"] as? [String] ?? []
            let collections = h["asset_collections"] as? [[String: Any]] ?? []
            for platform in ["emery", "basalt", "chalk"] {
                if let c = collections.first(where: { $0["hardware_platform"] as? String == platform }),
                   let urls = c["screenshots"] as? [String], !urls.isEmpty {
                    shots = urls
                    break
                }
            }
            return StoreApp(id: id, title: title, author: h["author"] as? String, type: h["type"] as? String,
                            uuid: h["uuid"] as? String, description: h["description"] as? String,
                            hearts: Int("\(h["hearts"] ?? "")"), category: h["category"] as? String,
                            capabilities: nil, list_image: icon.map { ["144x144": $0] }, icon_image: nil,
                            screenshot_images: shots.map { ["144x168": $0] }, latest_release: nil, compatibility: nil, source: nil, website: nil,
                            created_at: h["created_at"] as? String, published_date: h["published_date"] as? String)
        }
    }

    static func downloadPBW(_ app: StoreApp) async throws -> Data {
        guard let s = app.latest_release?.pbw_file, let url = URL(string: s) else {
            throw NSError(domain: "StoneFruit", code: 2, userInfo: [NSLocalizedDescriptionKey: "This app has no download"])
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "StoneFruit", code: 3, userInfo: [NSLocalizedDescriptionKey: "Download failed (\(http.statusCode))"])
        }
        return data
    }

    /// The store app id in a store link: pebble://appstore/<id>, apps.repebble.com/<slug>_<id>,
    /// apps.rebble.io/application/<id>.
    static func appID(from url: URL) -> (StoreSource, String)? {
        let host = url.host?.lowercased() ?? ""
        let last = url.pathComponents.last ?? ""
        let id = String(last.split(separator: "_").last ?? Substring(last))
        guard id.count == 24, id.allSatisfy(\.isHexDigit) else { return nil }
        if url.scheme == "pebble" || url.scheme == "stonefruit" || host.contains("repebble") { return (.pebble, id) }
        if host.contains("rebble") { return (.rebble, id) }
        return nil
    }
}
