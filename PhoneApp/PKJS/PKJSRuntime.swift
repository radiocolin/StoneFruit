import CoreLocation
import Foundation
import JavaScriptCore
import WatchConnectivity

/// Persisted localStorage of each app, shared by its PebbleKit JS and its plugin, which may run
/// at the same time on different queues.
enum PKJSStorage {
    private static func key(_ uuid: UUID) -> String { "pkjs.storage.\(uuid.uuidString)" }
    nonisolated(unsafe) private static var cache: [UUID: [String: String]] = [:]
    private static let lock = NSLock()

    static func load(_ uuid: UUID) -> [String: String] {
        lock.withLock { values(uuid) }
    }

    /// Under the lock.
    private static func values(_ uuid: UUID) -> [String: String] {
        if let v = cache[uuid] { return v }
        let v = UserDefaults.standard.dictionary(forKey: key(uuid)) as? [String: String] ?? [:]
        cache[uuid] = v
        return v
    }

    static func get(_ uuid: UUID, _ k: String) -> String? { lock.withLock { values(uuid)[k] } }

    static func set(_ uuid: UUID, _ k: String, _ v: String?) {
        lock.withLock {
            var all = values(uuid)
            all[k] = v
            cache[uuid] = all
            UserDefaults.standard.set(all, forKey: key(uuid))
        }
        sendToWatch(uuid)
    }

    static func save(_ uuid: UUID, _ values: [String: String]) {
        lock.withLock {
            cache[uuid] = values
            UserDefaults.standard.set(values, forKey: key(uuid))
        }
        sendToWatch(uuid)
    }

    nonisolated(unsafe) private static var sending: Set<UUID> = []

    /// The watch runs apps' JavaScript while the iPhone is out of reach, with this copy of their
    /// localStorage (their settings, mostly). Changes within a second go together.
    private static func sendToWatch(_ uuid: UUID) {
        let first = lock.withLock { sending.insert(uuid).inserted }
        guard first else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let values = lock.withLock { () -> [String: String] in
                sending.remove(uuid)
                return Self.values(uuid)
            }
            let session = WCSession.default
            guard session.activationState == .activated, session.isWatchAppInstalled else { return }
            session.transferUserInfo([CompanionKeys.kind: CompanionKeys.pkjsStorage,
                                      CompanionKeys.identifier: uuid.uuidString, CompanionKeys.values: values])
        }
    }

    /// Every app's, e.g. to a watch whose Pebble is new.
    static func sendAllToWatch(_ uuids: [UUID]) {
        for uuid in uuids where !load(uuid).isEmpty { sendToWatch(uuid) }
    }

    static func clear(_ uuid: UUID) {
        lock.withLock {
            cache[uuid] = nil
            UserDefaults.standard.removeObject(forKey: key(uuid))
        }
    }
}

/// One app's PebbleKit JS, running in its own JavaScriptCore context on its own queue.
final class PKJSRuntime: @unchecked Sendable {
    let app: PebbleApp
    private let queue: DispatchQueue
    private var context: JSContext!
    private var timers: [Int: DispatchSourceTimer] = [:]
    private var sockets: [Int: URLSessionWebSocketTask] = [:]
    private lazy var socketSession = URLSession(configuration: .default)
    private var nextTransaction: UInt8 = 0
    private var ready = false
    private var queuedEvents: [(String, String?)] = []
    private let locator = PKJSLocator()
    private weak var manager: PKJSManager?
    /// The plugin this runtime runs, rather than the app's PebbleKit JS.
    let plugin: String?
    /// Requests waiting for the script's answer, by id. On `queue`.
    private var responders: [Int: (String) -> Void] = [:]
    private var nextResponder = 1

    init(app: PebbleApp, manager: PKJSManager, plugin: String? = nil) {
        self.app = app
        self.manager = manager
        self.plugin = plugin
        self.queue = DispatchQueue(label: "\(plugin == nil ? "pkjs" : "plugin").\(app.uuid.uuidString)")
    }

    var isPlugin: Bool { plugin != nil }

    func start(javascript: String) {
        queue.async { [self] in
            context = JSContext()!
            context.name = "\(isPlugin ? "Plugin" : "PKJS"): \(app.name)"
            if #available(iOS 16.4, *) { context.isInspectable = true }
            context.exceptionHandler = { [weak self] _, exception in
                let stack = exception?.objectForKeyedSubscript("stack")?.toString() ?? ""
                self?.log("error", "Uncaught \(exception?.toString() ?? "?")\n\(stack)")
            }
            installNative()
            context.evaluateScript(PKJSBootstrap.source, withSourceURL: URL(string: "pkjs://bootstrap.js"))
            if isPlugin {
                context.evaluateScript(PluginBootstrap.source, withSourceURL: URL(string: "pkjs://plugin-bootstrap.js"))
            }
            let file = isPlugin ? "plugin.js" : "pebble-js-app.js"
            context.evaluateScript(javascript, withSourceURL: URL(string: "pkjs://\(app.uuid.uuidString)/\(file)"))
            ready = true
            dispatchNow("ready", nil)
            for (type, json) in queuedEvents { dispatchNow(type, json) }
            queuedEvents.removeAll()
        }
    }

    func stop() {
        queue.async { [self] in
            timers.values.forEach { $0.cancel() }
            timers.removeAll()
            sockets.values.forEach { $0.cancel(with: .goingAway, reason: nil) }
            sockets.removeAll()
            context = nil
            ready = false
            let waiting = responders.values
            responders.removeAll()
            waiting.forEach { $0(#"{"error":{"code":"PLUGIN_UNAVAILABLE","message":"stopped"}}"#) }
        }
        Task { @MainActor in PluginHost.shared.consumerStopped(self) }
    }

    // MARK: Plugins

    /// Asks the script and waits for its answer: a plugin's source, action or config handler
    /// ("source", "action", "config"), or an app's configmessage listener ("configmessage").
    func ask(_ kind: String, json: String, timeout: TimeInterval = 30) async -> String {
        await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
            queue.async { [self] in
                let id = nextResponder
                nextResponder += 1
                responders[id] = { c.resume(returning: $0) }
                queue.asyncAfter(deadline: .now() + timeout) { [self] in
                    responders.removeValue(forKey: id)?(#"{"error":{"code":"TIMEOUT","message":"no answer"}}"#)
                }
                guard let context else {
                    responders.removeValue(forKey: id)?(#"{"error":{"code":"PLUGIN_UNAVAILABLE","message":"not running"}}"#)
                    return
                }
                let fn = kind == "configmessage" ? "_pkjsConfigMessage" : "_pluginRequest"
                context.objectForKeyedSubscript(fn)?.call(withArguments: [id, kind, json])
            }
        }
    }

    /// A subscription's data or error, for its onData or onError.
    func sourceEvent(_ subscription: Int, ok: Bool, json: String) {
        call("_pkjsSource", [subscription, ok, json])
    }

    func actionResult(_ request: Int, json: String) {
        call("_pkjsActionResult", [request, json])
    }

    /// Fires a Pebble event (appmessage, showConfiguration, webviewclosed) with a JSON event.
    func dispatch(_ type: String, json: String?) {
        queue.async { [self] in
            if ready { dispatchNow(type, json) } else { queuedEvents.append((type, json)) }
        }
    }

    func appMessageResult(transaction: UInt8, ok: Bool) {
        queue.async { [self] in
            context?.objectForKeyedSubscript("_pkjsAppMessageResult")?
                .call(withArguments: [Int(transaction), ok, ok ? NSNull() : "NACK"])
        }
    }

    private func dispatchNow(_ type: String, _ json: String?) {
        context?.objectForKeyedSubscript("_pkjsDispatch")?.call(withArguments: [type, json ?? NSNull()])
    }

    private func call(_ fn: String, _ args: [Any]) {
        queue.async { [self] in
            context?.objectForKeyedSubscript(fn)?.call(withArguments: args)
        }
    }

    private func log(_ level: String, _ message: String) {
        let line = "[\(app.name)] \(message)"
        print("pkjs \(level): \(line)")
        Task { @MainActor in self.manager?.appendLog(line) }
    }

    // MARK: Native bridge

    private func installNative() {
        let native = JSValue(newObjectIn: context)!
        let set: (String, Any) -> Void = { native.setObject($1, forKeyedSubscript: $0 as NSString) }

        set("log", { [weak self] (level: String, msg: String) in self?.log(level, msg) } as @convention(block) (String, String) -> Void)

        set("setTimer", { [weak self] (id: Int, ms: Double, repeating: Bool) in
            guard let self else { return }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            let interval = DispatchTimeInterval.milliseconds(Int(max(ms, 1)))
            if repeating { t.schedule(deadline: .now() + interval, repeating: interval) } else { t.schedule(deadline: .now() + interval) }
            t.setEventHandler { [weak self] in
                guard let self else { return }
                if !repeating { self.timers[id]?.cancel(); self.timers[id] = nil }
                self.context?.objectForKeyedSubscript("_pkjsFireTimer")?.call(withArguments: [id])
            }
            self.timers[id] = t
            t.resume()
        } as @convention(block) (Int, Double, Bool) -> Void)

        set("wsOpen", { [weak self] (id: Int, url: String, protocolsJSON: String) in
            self?.openSocket(id: id, url: url, protocolsJSON: protocolsJSON)
        } as @convention(block) (Int, String, String) -> Void)
        set("wsSend", { [weak self] (id: Int, text: JSValue, base64: JSValue) in
            guard let self, let task = self.sockets[id] else { return }
            let message: URLSessionWebSocketTask.Message
            if base64.isString, let data = Data(base64Encoded: base64.toString()) {
                message = .data(data)
            } else {
                message = .string(text.toString())
            }
            task.send(message) { [weak self] error in
                guard let self, let error else { return }
                self.queue.async { self.call("_pkjsWs", [id, "error", error.localizedDescription]) }
            }
        } as @convention(block) (Int, JSValue, JSValue) -> Void)
        set("wsClose", { [weak self] (id: Int, code: Int, reason: String) in
            guard let self, let task = self.sockets[id] else { return }
            let closeCode = URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure
            task.cancel(with: closeCode, reason: reason.isEmpty ? nil : Data(reason.utf8))
            self.finishSocket(id, clean: true, code: code, reason: reason)
        } as @convention(block) (Int, Int, String) -> Void)

        set("clearTimer", { [weak self] (id: Int) in
            self?.timers[id]?.cancel(); self?.timers[id] = nil
        } as @convention(block) (Int) -> Void)

        let uuid = app.uuid
        set("storageGet", { (k: String) -> Any in
            PKJSStorage.get(uuid, k) ?? NSNull()
        } as @convention(block) (String) -> Any)
        set("storageSet", { (k: String, v: String) in
            PKJSStorage.set(uuid, k, v)
        } as @convention(block) (String, String) -> Void)
        set("storageRemove", { (k: String) in
            PKJSStorage.set(uuid, k, nil)
        } as @convention(block) (String) -> Void)
        set("storageClear", {
            PKJSStorage.save(uuid, [:])
        } as @convention(block) () -> Void)
        set("storageKeys", { Array(PKJSStorage.load(uuid).keys) } as @convention(block) () -> [String])

        set("xhr", { [weak self] (id: Int, method: String, url: String, headers: String, body: JSValue, bodyB64: JSValue, timeout: Double) in
            self?.performXHR(id: id, method: method, url: url, headersJSON: headers,
                             body: body.isString ? body.toString() : nil,
                             bodyBase64: bodyB64.isString ? bodyB64.toString() : nil, timeout: timeout)
        } as @convention(block) (Int, String, String, String, JSValue, JSValue, Double) -> Void)

        set("sendAppMessage", { [weak self] (json: String) -> Int in
            self?.sendAppMessage(json: json) ?? -1
        } as @convention(block) (String) -> Int)

        set("openURL", { [weak self] (url: String) in
            guard let self, let u = URL(string: url), !AppNetwork.isClosed(self.app) else { return }
            Task { @MainActor in self.manager?.openConfiguration(u, for: self.app) }
        } as @convention(block) (String) -> Void)

        set("notify", { (title: String, body: String) in
            Task { @MainActor in WatchLink.shared.sendNotification(title: title, body: body, subtitle: nil) }
        } as @convention(block) (String, String) -> Void)

        set("geolocate", { [weak self] (id: Int, high: Bool, maxAge: Double) in
            guard let self else { return }
            self.locator.locate(highAccuracy: high, maxAge: maxAge / 1000) { [weak self] location, error in
                if let location {
                    self?.call("_pkjsGeo", [id, location.coordinate.latitude, location.coordinate.longitude,
                                            location.horizontalAccuracy, location.altitude, NSNull()])
                } else {
                    self?.call("_pkjsGeo", [id, 0, 0, 0, 0, error.map { $0 as Any } ?? NSNull()])
                }
            }
        } as @convention(block) (Int, Bool, Double) -> Void)

        set("timelineToken", { [weak self] () -> String in
            guard let self else { return "" }
            return TimelineEmulator.token(for: self.app.uuid)
        } as @convention(block) () -> String)
        set("timelineSubscribe", { [weak self] (topic: String, on: Bool) in
            guard let self else { return }
            TimelineEmulator.setSubscribed(topic, on, for: self.app.uuid)
        } as @convention(block) (String, Bool) -> Void)
        set("timelineSubscriptions", { [weak self] () -> [String] in
            guard let self else { return [] }
            return TimelineEmulator.subscriptions(for: self.app.uuid)
        } as @convention(block) () -> [String])

        set("timelinePin", { [weak self] (json: String, remove: Bool) in
            guard let self else { return }
            let app = self.app
            Task { @MainActor in
                if remove {
                    TimelineEmulator.deleteLocal(json, app: app)
                    self.log("info", "timeline delete pin \(json)")
                } else if let error = TimelineEmulator.insertLocal(json, app: app) {
                    self.log("error", "insertTimelinePin: \(error)")
                } else {
                    self.log("info", "timeline insert pin")
                }
            }
        } as @convention(block) (String, Bool) -> Void)

        installPluginNative(set)

        native.setObject(Locale.current.identifier.replacingOccurrences(of: "_", with: "-"), forKeyedSubscript: "language" as NSString)
        native.setObject(Self.infoJSON(), forKeyedSubscript: "info" as NSString)
        context.setObject(native, forKeyedSubscript: "_native" as NSString)
    }

    private func installPluginNative(_ set: (String, Any) -> Void) {
        set("respond", { [weak self] (id: Int, json: String) in
            self?.responders.removeValue(forKey: id)?(json)
        } as @convention(block) (Int, String) -> Void)

        // Using plugins: any app or plugin made for them (manifestVersion 2).
        let usesPlugins = (app.manifestVersion ?? 0) >= 2
        set("plugins", { usesPlugins ? PluginHost.summariesJSON() : "[]" } as @convention(block) () -> String)
        let declared = app.permissions ?? []
        let app = self.app
        // What guards a source may also be read undeclared, by an app that can't send it anywhere.
        let readable = Set(BuiltInPlugins.readPermissions)
        set("permission", {
            PluginPermissions.covers(declared, $0) || (usesPlugins && readable.contains($0) && !AppNetwork.canSend(app))
        } as @convention(block) (String) -> Bool)
        set("subscribe", { [weak self] (id: Int, json: String) in
            guard let self else { return }
            Task { @MainActor in PluginHost.shared.subscribe(from: self, id: id, json: json) }
        } as @convention(block) (Int, String) -> Void)
        set("unsubscribe", { [weak self] (id: Int) in
            guard let self else { return }
            Task { @MainActor in PluginHost.shared.unsubscribe(from: self, id: id) }
        } as @convention(block) (Int) -> Void)
        set("invokeAction", { [weak self] (id: Int, json: String) in
            guard let self else { return }
            Task { @MainActor in
                let result = await PluginHost.shared.invokeAction(json: json, from: self.app)
                self.actionResult(id, json: result)
            }
        } as @convention(block) (Int, String) -> Void)
        set("configMessage", { [weak self] (json: String) in
            guard let self else { return }
            Task { @MainActor in PluginHost.shared.pushToConfigPage(from: self, json: json) }
        } as @convention(block) (String) -> Void)

        guard let plugin else { return }
        set("refreshSources", { (json: String) in
            let keys = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String] ?? []
            Task { @MainActor in PluginHost.shared.refresh(plugin: plugin, keys: keys) }
        } as @convention(block) (String) -> Void)
        set("showNotification", { (json: String) in
            let n = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
            let layout = n["layout"] as? [String: Any] ?? n
            let title = layout["title"] as? String ?? ""
            let body = layout["body"] as? String ?? layout["subtitle"] as? String ?? ""
            Task { @MainActor in WatchLink.shared.sendNotification(title: title, body: body, subtitle: layout["subtitle"] as? String) }
        } as @convention(block) (String) -> Void)
        let uuid = app.uuid
        set("secureGet", { (k: String) -> Any in PluginSecureStorage.get(uuid, k) ?? NSNull() } as @convention(block) (String) -> Any)
        set("secureSet", { (k: String, v: String) in PluginSecureStorage.set(uuid, k, v) } as @convention(block) (String, String) -> Void)
        set("secureRemove", { (k: String) in PluginSecureStorage.set(uuid, k, nil) } as @convention(block) (String) -> Void)
    }

    private static func infoJSON() -> String {
        let defaults = UserDefaults.standard
        func token(_ key: String) -> String {
            if let t = defaults.string(forKey: key) { return t }
            let t = (0 ..< 16).map { _ in String(format: "%02x", UInt8.random(in: 0 ... 255)) }.joined()
            defaults.set(t, forKey: key)
            return t
        }
        let info: [String: Any] = [
            "accountToken": token("pkjs.accountToken"),
            "watchToken": token("pkjs.watchToken"),
            "watch": [
                "platform": "emery",
                "model": "pebble_time_2_black",
                "language": Locale.current.identifier,
                "firmware": ["major": 4, "minor": 9, "patch": 0, "suffix": ""],
            ],
        ]
        let data = try! JSONSerialization.data(withJSONObject: info)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: WebSocket

    /// On `queue`.
    private func openSocket(id: Int, url: String, protocolsJSON: String) {
        guard let u = URL(string: url), AppNetwork.open(for: app) else {
            call("_pkjsWs", [id, "error", "Can't connect"])
            finishSocket(id, clean: false, code: 1006, reason: "")
            return
        }
        let protocols = (try? JSONSerialization.jsonObject(with: Data(protocolsJSON.utf8))) as? [String] ?? []
        var req = URLRequest(url: u)
        if !protocols.isEmpty { req.setValue(protocols.joined(separator: ", "), forHTTPHeaderField: "Sec-WebSocket-Protocol") }
        let task = socketSession.webSocketTask(with: req)
        sockets[id] = task
        task.resume()
        // URLSession has no open event without a delegate: the first successful ping is one.
        task.sendPing { [weak self] error in
            guard let self else { return }
            self.queue.async {
                guard self.sockets[id] === task else { return }
                if let error {
                    self.call("_pkjsWs", [id, "error", error.localizedDescription])
                    self.finishSocket(id, clean: false, code: 1006, reason: "")
                    return
                }
                let accepted = (task.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Sec-WebSocket-Protocol") ?? ""
                self.call("_pkjsWs", [id, "open", accepted])
                self.receive(id, task)
            }
        }
    }

    private func receive(_ id: Int, _ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard self.sockets[id] === task else { return }
                switch result {
                case .success(.string(let text)):
                    self.call("_pkjsWs", [id, "text", text])
                    self.receive(id, task)
                case .success(.data(let data)):
                    self.call("_pkjsWs", [id, "binary", data.base64EncodedString()])
                    self.receive(id, task)
                case .success:
                    self.receive(id, task)
                case .failure(let error):
                    let code = task.closeCode.rawValue
                    let reason = task.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? ""
                    if code == URLSessionWebSocketTask.CloseCode.invalid.rawValue {
                        self.call("_pkjsWs", [id, "error", error.localizedDescription])
                        self.finishSocket(id, clean: false, code: 1006, reason: "")
                    } else {
                        self.finishSocket(id, clean: true, code: code, reason: reason)
                    }
                }
            }
        }
    }

    /// On `queue`: the close event, once.
    private func finishSocket(_ id: Int, clean: Bool, code: Int, reason: String) {
        sockets[id] = nil
        call("_pkjsWs", [id, "close", clean, code, reason])
    }

    // MARK: XMLHttpRequest

    private func performXHR(id: Int, method: String, url: String, headersJSON: String,
                            body: String?, bodyBase64: String?, timeout: Double) {
        guard let u = URL(string: url) ?? URL(string: url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "") else {
            call("_pkjsXhrDone", [id, 0, "", [:], "", "", "error"])
            return
        }
        // The timeline web API is served on the phone (TimelineEmulator).
        if TimelineEmulator.handles(u) {
            let payload = bodyBase64.flatMap { Data(base64Encoded: $0) } ?? body.map { Data($0.utf8) }
            let app = self.app
            Task { @MainActor in
                let (status, text) = TimelineEmulator.respond(method: method, url: u, body: payload, app: app)
                self.log("info", "timeline \(method.uppercased()) \(u.path) -> \(status)")
                self.call("_pkjsXhrDone", [id, status, HTTPURLResponse.localizedString(forStatusCode: status),
                                           ["Content-Type": "application/json"], text,
                                           Data(text.utf8).base64EncodedString(), NSNull()])
            }
            return
        }
        guard AppNetwork.open(for: app) else {
            log("warning", "Blocked \(u.host ?? ""): the app doesn't declare Internet, and read something it doesn't declare")
            call("_pkjsXhrDone", [id, 0, "", [:], "", "", "error"])
            return
        }
        var req = URLRequest(url: u)
        req.httpMethod = method.uppercased()
        if timeout > 0 { req.timeoutInterval = timeout / 1000 }
        if let data = headersJSON.data(using: .utf8),
           let headers = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        }
        if let bodyBase64 { req.httpBody = Data(base64Encoded: bodyBase64) } else if let body { req.httpBody = Data(body.utf8) }
        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self else { return }
            if let error {
                let kind = (error as NSError).code == NSURLErrorTimedOut ? "timeout" : "error"
                self.call("_pkjsXhrDone", [id, 0, "", [:], "", "", kind])
                return
            }
            let http = response as? HTTPURLResponse
            let headers = (http?.allHeaderFields ?? [:]).reduce(into: [String: String]()) { $0["\($1.key)"] = "\($1.value)" }
            let data = data ?? Data()
            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            let status = http?.statusCode ?? 200
            self.call("_pkjsXhrDone", [id, status, HTTPURLResponse.localizedString(forStatusCode: status),
                                       headers, text, data.base64EncodedString(), NSNull()])
        }.resume()
    }

    // MARK: AppMessage

    /// Encodes a JS dictionary as an AppMessage push and sends it. Returns its transaction id.
    private func sendAppMessage(json: String) -> Int {
        guard let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return -1 }
        var tuples: [(UInt32, AppMessageValue)] = []
        for (name, value) in dict {
            let key: UInt32
            if let n = UInt32(name) { key = n } else if let n = app.messageKeys[name] { key = UInt32(n) } else {
                log("warn", "sendAppMessage: unknown key \(name)")
                continue
            }
            guard let v = AppMessageValue(json: value) else { continue }
            tuples.append((key, v))
        }
        nextTransaction &+= 1
        let txid = nextTransaction
        let payload = AppMessage.push(transaction: txid, uuid: app.uuid, tuples: tuples)
        Task { @MainActor in self.manager?.sendToWatch(endpoint: AppMessage.endpoint, payload, awaiting: txid, from: self) }
        return Int(txid)
    }
}

/// Locations for PKJS geolocation, from the phone.
final class PKJSLocator: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    private let manager = CLLocationManager()
    private var waiting: [(CLLocation?, Int?) -> Void] = []

    func locate(highAccuracy: Bool, maxAge: Double, _ done: @escaping (CLLocation?, Int?) -> Void) {
        DispatchQueue.main.async { [self] in
            manager.delegate = self
            if let last = manager.location, maxAge > 0, -last.timestamp.timeIntervalSinceNow < maxAge {
                done(last, nil)
                return
            }
            manager.desiredAccuracy = highAccuracy ? kCLLocationAccuracyBest : kCLLocationAccuracyHundredMeters
            waiting.append(done)
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .denied, .restricted: finish(nil, 1)
            default: manager.requestLocation()
            }
        }
    }

    private func finish(_ location: CLLocation?, _ error: Int?) {
        let callbacks = waiting
        waiting.removeAll()
        callbacks.forEach { $0(location, error) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard !waiting.isEmpty else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        case .notDetermined: break
        default: finish(nil, 1)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(locations.last, nil)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(manager.location, manager.location == nil ? 2 : nil)
    }
}
