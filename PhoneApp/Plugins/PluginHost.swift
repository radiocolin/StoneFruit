import Foundation
import Observation
import Security

/// A plugin as apps see it through Pebble.enumeratePlugins: what it serves and what it does.
struct PluginInfo {
    /// Lowercased.
    let uuid: String
    let name: String
    let description: String
    /// Declarations: category, items, properties (name to shapes), supportsMultiple,
    /// suggestedRefreshIntervalSec.
    let sources: [[String: Any]]
    /// Declarations: name, description, parameters (a JSON schema), targets.
    let actions: [[String: Any]]
    /// The library app carrying it; nil for the plugins built into StoneFruit.
    let app: UUID?
    /// Its script, in the .pbw.
    let script: String?

    var summary: [String: Any] { ["uuid": uuid, "name": name, "sources": sources, "actions": actions] }

    func declaration(_ category: String, _ item: String) -> [String: Any]? {
        sources.first { $0["category"] as? String == category && ($0["items"] as? [String] ?? []).contains(item) }
    }
}

/// Runs plugins: phone-side extensions that serve data ("sources") and do things ("actions")
/// for watchapps' PebbleKit JS, and for each other. A plugin's script runs in its own
/// JavaScriptCore context, started when something asks it and stopped when idle. The phone's
/// own plugins (music, calendar, battery, ...) are BuiltInPlugins.
@MainActor
@Observable
final class PluginHost {
    static let shared = PluginHost()

    private(set) var plugins: [PluginInfo] = []
    /// The settings page open now, if it talks to its app's scripts.
    private(set) var openPage: ConfigPageBridge?

    @ObservationIgnored private var runtimes: [String: PKJSRuntime] = [:]
    @ObservationIgnored private var lastUsed: [String: Date] = [:]
    @ObservationIgnored private var busy: [String: Int] = [:]
    @ObservationIgnored private var subscriptions: [ObjectIdentifier: [Int: Subscription]] = [:]
    @ObservationIgnored private var cache: [String: (envelope: [String: Any], fetched: Date, validUntil: Date)] = [:]
    @ObservationIgnored private var idleTimer: Timer?

    nonisolated(unsafe) private static var summaries = "[]"
    nonisolated private static let lock = NSLock()

    /// For Pebble.enumeratePlugins, which answers at once, from any queue.
    nonisolated static func summariesJSON() -> String { lock.withLock { summaries } }

    private init() {
        libraryChanged()
    }

    func libraryChanged() {
        var list = BuiltInPlugins.all
        for app in AppLibrary.shared.apps {
            guard let json = app.plugin, let block = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { continue }
            list.append(PluginInfo(
                uuid: (block["uuid"] as? String ?? app.uuid.uuidString).lowercased(),
                name: block["name"] as? String ?? app.name,
                description: block["description"] as? String ?? "",
                sources: block["sources"] as? [[String: Any]] ?? [],
                actions: block["actions"] as? [[String: Any]] ?? [],
                app: app.uuid,
                script: block["script"] as? String))
        }
        plugins = list
        Complications.shared.libraryChanged()
        let data = (try? JSONSerialization.data(withJSONObject: list.map(\.summary))) ?? Data("[]".utf8)
        Self.lock.withLock { Self.summaries = String(decoding: data, as: UTF8.self) }
        // A plugin updated or removed: start it afresh next time.
        for (uuid, runtime) in runtimes where !list.contains(where: { $0.uuid == uuid && $0.app != nil }) {
            runtime.stop()
            runtimes[uuid] = nil
        }
    }

    func plugin(_ uuid: String) -> PluginInfo? {
        let id = uuid.lowercased()
        return plugins.first { $0.uuid == id }
    }

    /// The plugins installed with an app.
    func plugins(of app: UUID) -> [PluginInfo] { plugins.filter { $0.app == app } }

    // MARK: Requests

    /// Asks a plugin: a source's data ("source") or an action ("action"). Returns its answer.
    func ask(_ plugin: PluginInfo, kind: String, request: [String: Any], timeout: TimeInterval = 30) async -> [String: Any] {
        if plugin.app == nil {
            return await BuiltInPlugins.handle(plugin.uuid, kind: kind, request: request)
        }
        guard let runtime = runtime(for: plugin) else {
            return Self.failure(kind, "PLUGIN_UNAVAILABLE", "\(plugin.name) can't start")
        }
        busy[plugin.uuid, default: 0] += 1
        defer {
            busy[plugin.uuid, default: 1] -= 1
            lastUsed[plugin.uuid] = Date()
        }
        let json = (try? JSONSerialization.data(withJSONObject: request)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let answer = await runtime.ask(kind, json: json, timeout: timeout)
        guard let object = (try? JSONSerialization.jsonObject(with: Data(answer.utf8), options: .fragmentsAllowed)) as? [String: Any] else {
            return Self.failure(kind, "UNKNOWN", "The plugin's answer isn't an object")
        }
        // Errors come back alike: an action's as its result.
        if kind == "action", let error = object["error"] as? [String: Any] {
            return ["ok": false, "code": error["code"] ?? "UNKNOWN", "message": error["message"] ?? ""]
        }
        return object
    }

    static func failure(_ kind: String, _ code: String, _ message: String) -> [String: Any] {
        kind == "action" ? ["ok": false, "code": code, "message": message] : ["error": ["code": code, "message": message]]
    }

    /// A plugin's script, started if needed.
    func runtime(for plugin: PluginInfo) -> PKJSRuntime? {
        if let r = runtimes[plugin.uuid] { return r }
        guard let appID = plugin.app, let app = AppLibrary.shared.app(appID), let file = plugin.script,
              let script = AppLibrary.shared.text(of: file, in: appID) else { return nil }
        let r = PKJSRuntime(app: app, manager: PKJSManager.shared, plugin: plugin.uuid)
        runtimes[plugin.uuid] = r
        lastUsed[plugin.uuid] = Date()
        PKJSManager.shared.appendLog("[\(plugin.name)] plugin started")
        r.start(javascript: script)
        startIdleTimer()
        return r
    }

    /// Plugins start when asked and stop after a minute of nothing to do, as on Pebble's app.
    private func startIdleTimer() {
        guard idleTimer == nil else { return }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in
            MainActor.assumeIsolated { PluginHost.shared.stopIdle() }
        }
    }

    private func stopIdle() {
        for (uuid, runtime) in runtimes {
            let idle = Date().timeIntervalSince(lastUsed[uuid] ?? .distantPast) > 60
            let pageOpen = openPage?.app.uuid == runtime.app.uuid
            guard idle, (busy[uuid] ?? 0) == 0, !pageOpen else { continue }
            runtime.stop()
            runtimes[uuid] = nil
            PKJSManager.shared.appendLog("[\(runtime.app.name)] plugin stopped")
        }
        if runtimes.isEmpty {
            idleTimer?.invalidate()
            idleTimer = nil
        }
    }

    // MARK: Sources

    @MainActor final class Subscription {
        weak var consumer: PKJSRuntime?
        let id: Int
        let plugin: PluginInfo
        let category: String
        let item: String
        let request: [String: Any]
        let maxStaleness: TimeInterval?
        var timer: Timer?
        var fetching = false

        init(consumer: PKJSRuntime, id: Int, plugin: PluginInfo, category: String, item: String,
             request: [String: Any], maxStaleness: TimeInterval?) {
            self.consumer = consumer
            self.id = id
            self.plugin = plugin
            self.category = category
            self.item = item
            self.request = request
            self.maxStaleness = maxStaleness
        }

        var key: String { "\(category)/\(item)" }
        var cacheKey: String {
            let data = (try? JSONSerialization.data(withJSONObject: request, options: .sortedKeys)) ?? Data()
            return "\(plugin.uuid)|\(String(decoding: data, as: UTF8.self))"
        }
        var refreshInterval: TimeInterval {
            let declared = (plugin.declaration(category, item)?["suggestedRefreshIntervalSec"] as? NSNumber)?.doubleValue
            return max(5, declared ?? 300)
        }
    }

    /// Who serves a source: the plugin asked for by name; without one, or if it doesn't serve this,
    /// the phone's own, then the first by name.
    func provider(of category: String, _ item: String, named uuid: String? = nil) -> PluginInfo? {
        let serving = plugins.filter { $0.declaration(category, item) != nil }
        return serving.first { $0.uuid == uuid?.lowercased() } ?? serving.first { $0.app == nil }
            ?? serving.min { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Pebble.subscribeToSource from an app's or plugin's script.
    func subscribe(from consumer: PKJSRuntime, id: Int, json: String) {
        let options = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        let category = options["category"] as? String ?? ""
        let item = options["item"] as? String ?? ""
        guard !category.isEmpty, !item.isEmpty else {
            return sourceError(to: consumer, id, "INVALID_REQUEST", "subscribeToSource needs a category and an item")
        }
        let provider = provider(of: category, item, named: options["plugin"] as? String)
        guard let provider, let declaration = provider.declaration(category, item) else {
            return sourceError(to: consumer, id, "PLUGIN_UNAVAILABLE", "Nothing provides \(category)/\(item)")
        }
        if let refusal = refusal(of: consumer.app, by: provider, declaration), !readsUnasked(consumer.app) {
            return sourceError(to: consumer, id, "PERMISSION_DENIED", refusal)
        }
        // What the plugin gets: the subscription's parameters, but not the consumer's own.
        var request: [String: Any] = ["category": category, "item": item]
        for k in ["properties", "iconPixelSize", "limit"] { if let v = options[k] { request[k] = v } }
        let staleness = (options["maxStalenessMs"] as? NSNumber).map { $0.doubleValue / 1000 }
        let sub = Subscription(consumer: consumer, id: id, plugin: provider, category: category, item: item,
                               request: request, maxStaleness: staleness)
        subscriptions[ObjectIdentifier(consumer), default: [:]][id]?.timer?.invalidate()
        subscriptions[ObjectIdentifier(consumer), default: [:]][id] = sub
        poll(sub, force: false)
    }

    /// Why an app may not use a plugin's source or action, or nil if it may: it must be made for
    /// plugins, and declare what the source or action asks of its callers. Its own it may always use.
    private func refusal(of app: PebbleApp, by plugin: PluginInfo, _ declaration: [String: Any]) -> String? {
        guard (app.manifestVersion ?? 0) >= 2 else { return "\(app.name) isn't made for plugins" }
        guard plugin.app != app.uuid else { return nil }
        return PluginPermissions.missing(for: declaration, declared: app.permissions ?? [])
            .map { "\(app.name) doesn't declare the \($0) permission" }
    }

    /// Whether an app may read what it doesn't declare: it can't send it anywhere (AppNetwork).
    private func readsUnasked(_ app: PebbleApp) -> Bool {
        (app.manifestVersion ?? 0) >= 2 && AppNetwork.close(for: app)
    }

    func unsubscribe(from consumer: PKJSRuntime, id: Int) {
        subscriptions[ObjectIdentifier(consumer)]?.removeValue(forKey: id)?.timer?.invalidate()
    }

    func consumerStopped(_ consumer: PKJSRuntime) {
        subscriptions.removeValue(forKey: ObjectIdentifier(consumer))?.values.forEach { $0.timer?.invalidate() }
    }

    private func sourceError(to consumer: PKJSRuntime, _ id: Int, _ code: String, _ message: String) {
        consumer.sourceEvent(id, ok: false, json: Self.json(["code": code, "message": message]))
    }

    private func isLive(_ sub: Subscription) -> Bool {
        guard let consumer = sub.consumer else { return false }
        return subscriptions[ObjectIdentifier(consumer)]?[sub.id] === sub
    }

    /// Delivers a subscription's data, from the cache if fresh enough, and schedules the next.
    private func poll(_ sub: Subscription, force: Bool) {
        guard isLive(sub), !sub.fetching else { return }
        sub.timer?.invalidate()
        let now = Date()
        if !force, let cached = cache[sub.cacheKey] {
            let fresh = sub.maxStaleness.map { now.timeIntervalSince(cached.fetched) <= $0 } ?? (cached.validUntil > now)
            if fresh {
                deliver(cached.envelope, to: sub)
                schedule(sub, at: cached.validUntil)
                return
            }
        }
        sub.fetching = true
        Task {
            let answer = await ask(sub.plugin, kind: "source", request: sub.request)
            sub.fetching = false
            guard isLive(sub), let consumer = sub.consumer else { return }
            if let error = answer["error"] {
                let e = error as? [String: Any] ?? ["code": "UNKNOWN", "message": "\(error)"]
                consumer.sourceEvent(sub.id, ok: false, json: Self.json(e))
                schedule(sub, at: Date().addingTimeInterval(sub.refreshInterval))
                return
            }
            var envelope = answer
            envelope["pluginUuid"] = sub.plugin.uuid
            if envelope["instances"] == nil { envelope["instances"] = [] }
            let validUntil = (answer["validUntilMs"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
                ?? Date().addingTimeInterval(sub.refreshInterval)
            envelope["validUntilMs"] = Int64(validUntil.timeIntervalSince1970 * 1000)
            cache[sub.cacheKey] = (envelope, Date(), validUntil)
            deliver(envelope, to: sub)
            schedule(sub, at: validUntil)
        }
    }

    private func deliver(_ envelope: [String: Any], to sub: Subscription) {
        sub.consumer?.sourceEvent(sub.id, ok: true, json: Self.json(envelope))
    }

    private func schedule(_ sub: Subscription, at date: Date) {
        let delay = max(5, min(date.timeIntervalSinceNow, sub.refreshInterval))
        sub.timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak sub] _ in
            MainActor.assumeIsolated {
                guard let sub else { return }
                PluginHost.shared.poll(sub, force: true)
            }
        }
    }

    /// Pebble.refreshSources: a plugin's data changed, so whatever watches it reads it again.
    func refresh(plugin uuid: String, keys: [String]) {
        let id = uuid.lowercased()
        cache = cache.filter { !$0.key.hasPrefix(id + "|") }
        for sub in subscriptions.values.flatMap(\.values) where sub.plugin.uuid == id && (keys.isEmpty || keys.contains(sub.key)) {
            poll(sub, force: true)
        }
    }

    // MARK: Actions

    /// Pebble.invokeAction. Always an answer: `{ok: true, text, refreshed}` or
    /// `{ok: false, code, message}`.
    func invokeAction(json: String, from app: PebbleApp) async -> String {
        let options = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        guard let uuid = options["plugin"] as? String, let name = options["action"] as? String else {
            return Self.json(Self.failure("action", "INVALID_REQUEST", "invokeAction needs a plugin and an action"))
        }
        guard let plugin = plugin(uuid) else {
            return Self.json(Self.failure("action", "PLUGIN_UNAVAILABLE", "No plugin \(uuid)"))
        }
        guard let declaration = plugin.actions.first(where: { $0["name"] as? String == name }) else {
            return Self.json(Self.failure("action", "INVALID_REQUEST", "\(plugin.name) has no action \(name)"))
        }
        if let refusal = refusal(of: app, by: plugin, declaration) {
            return Self.json(Self.failure("action", "PERMISSION_DENIED", refusal))
        }
        // Another app's plugin may send the arguments anywhere.
        if let other = plugin.app, other != app.uuid, AppNetwork.isClosed(app) {
            return Self.json(Self.failure("action", "PERMISSION_DENIED", "\(app.name) doesn't declare what it read"))
        }
        let timeout = (options["timeoutMs"] as? NSNumber).map { max(1, $0.doubleValue / 1000) } ?? 30
        let request: [String: Any] = ["action": name, "args": options["args"] as? [String: Any] ?? [:]]
        var result = await ask(plugin, kind: "action", request: request, timeout: timeout)
        if result["ok"] as? Bool == true {
            let refreshed = result["refreshed"] as? [String] ?? []
            if !refreshed.isEmpty { refresh(plugin: plugin.uuid, keys: refreshed) }
            result["refreshed"] = refreshed
            if result["text"] == nil { result["text"] = NSNull() }
        } else {
            result["ok"] = false
            if result["code"] == nil { result["code"] = "UNKNOWN" }
            PKJSManager.shared.appendLog("[\(app.name)] \(plugin.name) \(name): \(result["code"] ?? "")")
        }
        return Self.json(result)
    }

    // MARK: Settings pages

    func pageOpened(_ page: ConfigPageBridge) { openPage = page }

    func pageClosed(_ page: ConfigPageBridge) {
        if openPage === page { openPage = nil }
    }

    /// Pebble.sendConfigMessage from an app's PebbleKit JS or plugin: to its open settings page.
    func pushToConfigPage(from runtime: PKJSRuntime, json: String) {
        guard let page = openPage, page.app.uuid == runtime.app.uuid else { return }
        page.push(target: runtime.isPlugin ? "plugin" : "pkjs", json: json)
    }

    static func json(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object), let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Pebble.secureStorage: a plugin's secrets (API keys, tokens), in the keychain.
enum PluginSecureStorage {
    private static func service(_ uuid: UUID) -> String { "plugin.\(uuid.uuidString)" }

    static func get(_ uuid: UUID, _ key: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service(uuid),
                                    kSecAttrAccount as String: key, kSecReturnData as String: true]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func set(_ uuid: UUID, _ key: String, _ value: String?) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service(uuid),
                                    kSecAttrAccount as String: key]
        SecItemDelete(query as CFDictionary)
        guard let value else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func clear(_ uuid: UUID) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service(uuid)]
        SecItemDelete(query as CFDictionary)
    }
}
