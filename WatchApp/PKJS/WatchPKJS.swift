import CoreLocation
import Foundation
import WatchConnectivity

/// Runs Pebble apps' PebbleKit JS on the watch when the iPhone isn't reachable, so apps that
/// fetch weather, sports scores and the like keep working over the watch's own Wi-Fi or
/// cellular connection. With the iPhone reachable, the iPhone runs it as before.
@MainActor
final class WatchPKJS {
    static let shared = WatchPKJS()

    private var runtimes: [UUID: WatchPKJSRuntime] = [:]
    /// AppMessage pushes this side sent, by transaction id, awaiting the watchapp's answer.
    private var pending: [UInt8: (runtime: WatchPKJSRuntime, sent: Date)] = [:]

    private static let appRunState: UInt16 = 0x34
    private nonisolated static let dir: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pkjs", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    // MARK: Apps' scripts

    struct Script: Codable {
        let name: String
        let messageKeys: [String: Int]
        let javascript: String
        /// What the app declares in usesPermissions.
        var permissions: [String]?
    }

    /// Keeps an installed .pbw's PebbleKit JS and message keys, to run it here later.
    nonisolated static func remember(pbw: Data) {
        guard let zip = ZipReader(data: pbw), let infoData = zip.contents(of: "appinfo.json"),
              let info = try? JSONSerialization.jsonObject(with: infoData) as? [String: Any],
              let uuid = (info["uuid"] as? String).flatMap(UUID.init(uuidString:)) else { return }
        let url = dir.appendingPathComponent("\(uuid.uuidString).json")
        // Plugin-only bundles and apps without JS have nothing to run.
        guard info["plugin"] == nil || zip.entries.keys.contains(where: { $0.hasSuffix("pebble-app.bin") }),
              let entry = javascriptEntry(in: zip),
              let js = zip.contents(of: entry).map({ String(decoding: $0, as: UTF8.self) }) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        var keys: [String: Int] = [:]
        for field in ["appKeys", "messageKeys"] {
            for (k, v) in info[field] as? [String: Any] ?? [:] {
                if let n = (v as? NSNumber)?.intValue { keys[k] = n }
            }
        }
        let name = info["longName"] as? String ?? info["shortName"] as? String ?? "App"
        if let data = try? JSONEncoder().encode(Script(name: name, messageKeys: keys, javascript: js,
                                                        permissions: PluginPermissions.declared(in: info))) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// pebble-js-app.js, or the one script at the top of the bundle.
    private nonisolated static func javascriptEntry(in zip: ZipReader) -> String? {
        let names = zip.entries.keys
        if let main = names.first(where: { $0 == "pebble-js-app.js" || $0.hasSuffix("/pebble-js-app.js") }) {
            return main
        }
        let top = names.filter { $0.hasSuffix(".js") && !$0.contains("/") }
        return top.count == 1 ? top.first : nil
    }

    private func script(_ uuid: UUID) -> Script? {
        let url = Self.dir.appendingPathComponent("\(uuid.uuidString).json")
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Script.self, from: $0) }
    }

    // MARK: Routing

    /// Whether the iPhone can run the app's JavaScript now.
    private var phoneReachable: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "pkjsOnWatch") { return false }
        #endif
        let session = WCSession.default
        return session.activationState == .activated && session.isReachable
    }

    /// A message from PebbleOS on the AppMessage or AppRunState endpoint. Returns true if it was
    /// handled here, false if it should go to the iPhone.
    func handle(endpoint: UInt16, data: Data) -> Bool {
        guard let command = data.first else { return false }
        switch endpoint {
        case Self.appRunState where data.count >= 17:
            let uuid = Self.uuid(data, at: 1)
            if command == 0x01 {
                for (id, runtime) in runtimes where id != uuid { runtime.stop(); runtimes[id] = nil }
                if runtimes[uuid] != nil { return true }
                if !phoneReachable, start(uuid) != nil { return true }
            } else if command == 0x02 {
                runtimes.removeValue(forKey: uuid)?.stop()
            }
            return false
        case AppMessage.endpoint:
            switch command {
            case AppMessage.push:
                guard let push = AppMessage.parsePush(data) else { return false }
                let runtime = runtimes[push.uuid] ?? (phoneReachable ? nil : start(push.uuid))
                guard let runtime else { return false }
                deliver(push, to: runtime)
                return true
            case AppMessage.ack, AppMessage.nack:
                guard data.count >= 2, let p = pending.removeValue(forKey: data[data.startIndex + 1]) else { return false }
                p.runtime.appMessageResult(transaction: data[data.startIndex + 1], ok: command == AppMessage.ack)
                return true
            default:
                return false
            }
        default:
            return false
        }
    }

    /// A message the iPhone couldn't take: run it here if the app has JavaScript.
    func phoneUnavailable(endpoint: UInt16, data: Data) {
        guard endpoint == AppMessage.endpoint, data.first == AppMessage.push,
              let push = AppMessage.parsePush(data), let runtime = runtimes[push.uuid] ?? start(push.uuid) else { return }
        deliver(push, to: runtime)
    }

    private func start(_ uuid: UUID) -> WatchPKJSRuntime? {
        guard let script = script(uuid) else { return nil }
        let runtime = WatchPKJSRuntime(uuid: uuid, script: script, manager: self)
        runtimes[uuid] = runtime
        print("pkjs: running \(script.name)'s JavaScript on the watch")
        runtime.start()
        return runtime
    }

    private func deliver(_ push: AppMessage.Push, to runtime: WatchPKJSRuntime) {
        PebbleEngine.shared.phone.send(rawEndpoint: AppMessage.endpoint,
                                       AppMessage.reply(AppMessage.ack, transaction: push.transaction))
        var payload: [String: Any] = [:]
        let names = Dictionary(runtime.script.messageKeys.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        for (key, value) in push.tuples {
            payload["\(key)"] = value.jsonValue
            if let name = names[Int(key)] { payload[name] = value.jsonValue }
        }
        let event: [String: Any] = ["payload": payload, "data": ["transactionId": Int(push.transaction)]]
        if let json = try? JSONSerialization.data(withJSONObject: event) {
            runtime.dispatch("appmessage", json: String(decoding: json, as: UTF8.self))
        }
    }

    func send(_ data: Data, awaiting transaction: UInt8, from runtime: WatchPKJSRuntime) {
        pending[transaction] = (runtime, Date())
        PebbleEngine.shared.phone.send(rawEndpoint: AppMessage.endpoint, data)
        // No answer within 10 s: a NACK, as on a phone.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, let p = self.pending[transaction], Date().timeIntervalSince(p.sent) >= 9.9 else { return }
            self.pending[transaction] = nil
            p.runtime.appMessageResult(transaction: transaction, ok: false)
        }
    }

    private static func uuid(_ d: Data, at offset: Int) -> UUID {
        let b = [UInt8](d[d.startIndex + offset ..< d.startIndex + offset + 16])
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

/// localStorage of apps' JavaScript on the watch. The iPhone sends its copy when it changes.
enum WatchPKJSStorage {
    private static func key(_ uuid: UUID) -> String { "pkjs.storage.\(uuid.uuidString)" }
    private static let lock = NSLock()

    static func load(_ uuid: UUID) -> [String: String] {
        lock.withLock { UserDefaults.standard.dictionary(forKey: key(uuid)) as? [String: String] ?? [:] }
    }

    static func save(_ uuid: UUID, _ values: [String: String]) {
        lock.withLock { UserDefaults.standard.set(values, forKey: key(uuid)) }
    }

    static func set(_ uuid: UUID, _ k: String, _ v: String?) {
        lock.withLock {
            var values = UserDefaults.standard.dictionary(forKey: key(uuid)) as? [String: String] ?? [:]
            values[k] = v
            UserDefaults.standard.set(values, forKey: key(uuid))
        }
    }
}

/// One app's PebbleKit JS in QuickJS, on its own queue, with the iPhone runtime's bootstrap.
final class WatchPKJSRuntime: @unchecked Sendable {
    let uuid: UUID
    let script: WatchPKJS.Script
    private weak var manager: WatchPKJS?
    private let queue: DispatchQueue
    private var host: OpaquePointer?
    private var timers: [Int: DispatchSourceTimer] = [:]
    private var sockets: [Int: URLSessionWebSocketTask] = [:]
    private lazy var socketSession = URLSession(configuration: .default)
    private var nextTransaction: UInt8 = 0
    private var ready = false
    private var queued: [(String, String?)] = []
    private let locator = WatchPKJSLocator()
    /// On `queue`: the script's subscriptions to the weather.
    private var subscriptions: Set<Int> = []

    /// `_native`'s functions, in the order of their indexes in calls from QuickJS.
    private static let natives = [
        "log", "setTimer", "clearTimer", "wsOpen", "wsSend", "wsClose",
        "storageGet", "storageSet", "storageRemove", "storageClear", "storageKeys",
        "xhr", "sendAppMessage", "openURL", "notify", "geolocate",
        "timelineToken", "timelineSubscribe", "timelineSubscriptions", "timelinePin",
        "respond", "plugins", "subscribe", "unsubscribe", "invokeAction", "configMessage",
        "secureGet", "secureSet", "secureRemove", "refreshSources", "showNotification", "permission",
    ]
    private static let cNames: [UnsafePointer<CChar>?] = natives.map { UnsafePointer(strdup($0)) }

    init(uuid: UUID, script: WatchPKJS.Script, manager: WatchPKJS) {
        self.uuid = uuid
        self.script = script
        self.manager = manager
        queue = DispatchQueue(label: "pkjs.watch.\(uuid.uuidString)")
    }

    func start() {
        queue.async { [self] in
            let opaque = Unmanaged.passUnretained(self).toOpaque()
            host = Self.cNames.withUnsafeBufferPointer { names in
                qjs_create(names.baseAddress, Int32(names.count), { opaque, index, args in
                    let runtime = Unmanaged<WatchPKJSRuntime>.fromOpaque(opaque!).takeUnretainedValue()
                    let result = runtime.native(Int(index), String(cString: args!))
                    return result.map { strdup($0) } ?? nil
                }, { opaque, message in
                    let runtime = Unmanaged<WatchPKJSRuntime>.fromOpaque(opaque!).takeUnretainedValue()
                    runtime.log("error", "Uncaught \(String(cString: message!))")
                }, opaque)
            }
            guard let host else { return }
            qjs_set_string(host, "language", Locale.current.identifier.replacingOccurrences(of: "_", with: "-"))
            qjs_set_string(host, "info", Self.infoJSON())
            qjs_eval(host, PKJSBootstrap.source, "pkjs://bootstrap.js")
            qjs_eval(host, script.javascript, "pkjs://\(uuid.uuidString)/pebble-js-app.js")
            ready = true
            call("_pkjsDispatch", ["ready", NSNull()])
            for (type, json) in queued { call("_pkjsDispatch", [type, json ?? NSNull()]) }
            queued.removeAll()
        }
    }

    func stop() {
        queue.async { [self] in
            timers.values.forEach { $0.cancel() }
            timers.removeAll()
            sockets.values.forEach { $0.cancel(with: .goingAway, reason: nil) }
            sockets.removeAll()
            ready = false
            qjs_free(host)
            host = nil
        }
    }

    func dispatch(_ type: String, json: String?) {
        queue.async { [self] in
            if ready { call("_pkjsDispatch", [type, json ?? NSNull()]) } else { queued.append((type, json)) }
        }
    }

    func appMessageResult(transaction: UInt8, ok: Bool) {
        queue.async { [self] in call("_pkjsAppMessageResult", [Int(transaction), ok, ok ? NSNull() : "NACK"]) }
    }

    /// On `queue`: calls a global function of the script.
    private func call(_ fn: String, _ args: [Any]) {
        guard let host, let data = try? JSONSerialization.data(withJSONObject: args, options: .fragmentsAllowed) else { return }
        qjs_call(host, fn, String(decoding: data, as: UTF8.self))
    }

    /// From other queues.
    private func callLater(_ fn: String, _ args: [Any]) {
        queue.async { [self] in call(fn, args) }
    }

    private func log(_ level: String, _ message: String) {
        print("pkjs \(level): [\(script.name)] \(message)")
    }

    // MARK: Native bridge

    /// On `queue`: a call to `_native.<name>`. Returns the result as JSON, nil for undefined.
    private func native(_ index: Int, _ argsJSON: String) -> String? {
        let a = (try? JSONSerialization.jsonObject(with: Data(argsJSON.utf8))) as? [Any] ?? []
        func str(_ i: Int) -> String? { i < a.count ? a[i] as? String : nil }
        func num(_ i: Int) -> Double { i < a.count ? (a[i] as? NSNumber)?.doubleValue ?? 0 : 0 }
        func bool(_ i: Int) -> Bool { i < a.count ? (a[i] as? NSNumber)?.boolValue ?? false : false }
        func json(_ v: Any) -> String? {
            (try? JSONSerialization.data(withJSONObject: v, options: .fragmentsAllowed)).map { String(decoding: $0, as: UTF8.self) }
        }

        switch Self.natives[index] {
        case "log":
            log(str(0) ?? "log", str(1) ?? "")
        case "setTimer":
            let id = Int(num(0)), ms = num(1), repeating = bool(2)
            let t = DispatchSource.makeTimerSource(queue: queue)
            let interval = DispatchTimeInterval.milliseconds(Int(max(ms, 1)))
            if repeating { t.schedule(deadline: .now() + interval, repeating: interval) } else { t.schedule(deadline: .now() + interval) }
            t.setEventHandler { [weak self] in
                guard let self else { return }
                if !repeating { self.timers[id]?.cancel(); self.timers[id] = nil }
                self.call("_pkjsFireTimer", [id])
            }
            timers[id] = t
            t.resume()
        case "clearTimer":
            let id = Int(num(0))
            timers[id]?.cancel(); timers[id] = nil
        case "wsOpen":
            openSocket(id: Int(num(0)), url: str(1) ?? "", protocolsJSON: str(2) ?? "[]")
        case "wsSend":
            guard let task = sockets[Int(num(0))] else { break }
            let message: URLSessionWebSocketTask.Message = str(2).flatMap { Data(base64Encoded: $0) }.map { .data($0) } ?? .string(str(1) ?? "")
            let id = Int(num(0))
            task.send(message) { [weak self] error in
                if let error { self?.callLater("_pkjsWs", [id, "error", error.localizedDescription]) }
            }
        case "wsClose":
            let id = Int(num(0)), code = Int(num(1)), reason = str(2) ?? ""
            guard let task = sockets[id] else { break }
            task.cancel(with: URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure,
                        reason: reason.isEmpty ? nil : Data(reason.utf8))
            finishSocket(id, clean: true, code: code, reason: reason)
        case "storageGet":
            return json(WatchPKJSStorage.load(uuid)[str(0) ?? ""] as Any? ?? NSNull())
        case "storageSet":
            WatchPKJSStorage.set(uuid, str(0) ?? "", str(1) ?? "")
        case "storageRemove":
            WatchPKJSStorage.set(uuid, str(0) ?? "", nil)
        case "storageClear":
            WatchPKJSStorage.save(uuid, [:])
        case "storageKeys":
            return json(Array(WatchPKJSStorage.load(uuid).keys))
        case "xhr":
            performXHR(id: Int(num(0)), method: str(1) ?? "GET", url: str(2) ?? "", headersJSON: str(3) ?? "{}",
                       body: str(4), bodyBase64: str(5), timeout: num(6))
        case "sendAppMessage":
            return json(sendAppMessage(json: str(0) ?? "{}"))
        case "openURL":
            log("info", "Settings pages open from the iPhone")
        case "notify":
            let title = str(0) ?? "", body = str(1) ?? ""
            Task { @MainActor in Notifications.post(on: PebbleEngine.shared.phone, title: title, subtitle: nil, body: body) }
        case "geolocate":
            let id = Int(num(0))
            locator.locate(maxAge: num(2) / 1000) { [weak self] location, error in
                if let location {
                    self?.callLater("_pkjsGeo", [id, location.coordinate.latitude, location.coordinate.longitude,
                                                 location.horizontalAccuracy, location.altitude, NSNull()])
                } else {
                    self?.callLater("_pkjsGeo", [id, 0, 0, 0, 0, error ?? 2])
                }
            }
        case "timelineToken":
            return json(Self.token("pkjs.timelineToken.\(uuid.uuidString)"))
        case "timelineSubscriptions":
            return json(Native.emptyList)
        case "plugins":
            return json([["uuid": WeatherPlugin.uuid, "name": "Weather", "sources": [WeatherPlugin.source], "actions": []]])
        case "subscribe":
            let id = Int(num(0))
            let request = (try? JSONSerialization.jsonObject(with: Data((str(1) ?? "{}").utf8))) as? [String: Any] ?? [:]
            if request["category"] as? String == WeatherPlugin.category, request["item"] as? String == WeatherPlugin.item {
                if let missing = PluginPermissions.missing(for: WeatherPlugin.source, declared: script.permissions ?? []) {
                    callLater("_pkjsSource", [id, false, #"{"code":"PERMISSION_DENIED","message":"The app doesn't declare \#(missing)"}"#])
                } else {
                    subscriptions.insert(id)
                    sendWeather(id, request)
                }
                break
            }
            callLater("_pkjsSource", [id, false, #"{"code":"PLUGIN_UNAVAILABLE","message":"Plugins need the iPhone"}"#])
        case "unsubscribe":
            subscriptions.remove(Int(num(0)))
        case "permission":
            return json(PluginPermissions.covers(script.permissions ?? [], str(0) ?? ""))
        case "invokeAction":
            let id = Int(num(0))
            callLater("_pkjsActionResult", [id, #"{"ok":false,"code":"PLUGIN_UNAVAILABLE","message":"Plugins need the iPhone"}"#])
        case "secureGet":
            return "null"
        default:
            // Timeline pins, plugins' own calls and settings pages need the iPhone.
            break
        }
        return nil
    }

    /// The weather, the one source there is without the iPhone, now and each time it's due again.
    private func sendWeather(_ id: Int, _ request: [String: Any]) {
        locator.locate(maxAge: 1800) { [weak self] location, _ in
            Task {
                var answer = await WeatherPlugin.answer(at: location, to: request)
                let error = answer["error"]
                answer["pluginUuid"] = WeatherPlugin.uuid
                guard let data = try? JSONSerialization.data(withJSONObject: error ?? answer) else { return }
                guard let self else { return }
                self.callLater("_pkjsSource", [id, error == nil, String(decoding: data, as: UTF8.self)])
                self.queue.asyncAfter(deadline: .now() + WeatherPlugin.validFor) { [weak self] in
                    guard let self, self.host != nil, self.subscriptions.contains(id) else { return }
                    self.sendWeather(id, request)
                }
            }
        }
    }

    private enum Native { static let emptyList: [String] = [] }

    private static func token(_ key: String) -> String {
        if let t = UserDefaults.standard.string(forKey: key) { return t }
        let t = (0 ..< 16).map { _ in String(format: "%02x", UInt8.random(in: 0 ... 255)) }.joined()
        UserDefaults.standard.set(t, forKey: key)
        return t
    }

    private static func infoJSON() -> String {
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
        return String(decoding: try! JSONSerialization.data(withJSONObject: info), as: UTF8.self)
    }

    // MARK: WebSocket

    private func openSocket(id: Int, url: String, protocolsJSON: String) {
        guard let u = URL(string: url) else {
            call("_pkjsWs", [id, "error", "Invalid URL"])
            finishSocket(id, clean: false, code: 1006, reason: "")
            return
        }
        let protocols = (try? JSONSerialization.jsonObject(with: Data(protocolsJSON.utf8))) as? [String] ?? []
        var req = URLRequest(url: u)
        if !protocols.isEmpty { req.setValue(protocols.joined(separator: ", "), forHTTPHeaderField: "Sec-WebSocket-Protocol") }
        let task = socketSession.webSocketTask(with: req)
        sockets[id] = task
        task.resume()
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
                    if code == URLSessionWebSocketTask.CloseCode.invalid.rawValue {
                        self.call("_pkjsWs", [id, "error", error.localizedDescription])
                        self.finishSocket(id, clean: false, code: 1006, reason: "")
                    } else {
                        self.finishSocket(id, clean: true, code: code,
                                          reason: task.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? "")
                    }
                }
            }
        }
    }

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
        var req = URLRequest(url: u)
        req.httpMethod = method.uppercased()
        if timeout > 0 { req.timeoutInterval = timeout / 1000 }
        if let headers = (try? JSONSerialization.jsonObject(with: Data(headersJSON.utf8))) as? [String: String] {
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        }
        if let bodyBase64 { req.httpBody = Data(base64Encoded: bodyBase64) } else if let body { req.httpBody = Data(body.utf8) }
        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self else { return }
            if let error {
                let kind = (error as NSError).code == NSURLErrorTimedOut ? "timeout" : "error"
                self.callLater("_pkjsXhrDone", [id, 0, "", [String: String](), "", "", kind])
                return
            }
            let http = response as? HTTPURLResponse
            let headers = (http?.allHeaderFields ?? [:]).reduce(into: [String: String]()) { $0["\($1.key)"] = "\($1.value)" }
            let data = data ?? Data()
            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            let status = http?.statusCode ?? 200
            self.callLater("_pkjsXhrDone", [id, status, HTTPURLResponse.localizedString(forStatusCode: status),
                                            headers, text, data.base64EncodedString(), NSNull()])
        }.resume()
    }

    // MARK: AppMessage

    private func sendAppMessage(json: String) -> Int {
        guard let dict = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return -1 }
        var tuples: [(UInt32, AppMessageValue)] = []
        for (name, value) in dict {
            let key: UInt32
            if let n = UInt32(name) { key = n } else if let n = script.messageKeys[name] { key = UInt32(n) } else {
                log("warn", "sendAppMessage: unknown key \(name)")
                continue
            }
            guard let v = AppMessageValue(json: value) else { continue }
            tuples.append((key, v))
        }
        nextTransaction &+= 1
        let txid = nextTransaction
        let payload = AppMessage.push(transaction: txid, uuid: uuid, tuples: tuples)
        Task { @MainActor in self.manager?.send(payload, awaiting: txid, from: self) }
        return Int(txid)
    }
}

/// Locations for apps' JavaScript, from the watch.
final class WatchPKJSLocator: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    private var manager: CLLocationManager?
    private var waiting: [(CLLocation?, Int?) -> Void] = []

    func locate(maxAge: Double, _ done: @escaping (CLLocation?, Int?) -> Void) {
        DispatchQueue.main.async { [self] in
            let manager = self.manager ?? CLLocationManager()
            self.manager = manager
            manager.delegate = self
            if let last = manager.location, maxAge > 0, -last.timestamp.timeIntervalSinceNow <= maxAge {
                return done(last, nil)
            }
            waiting.append(done)
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .denied, .restricted: finish(nil, 1)
            default: manager.requestLocation()
            }
        }
    }

    private func finish(_ location: CLLocation?, _ error: Int?) {
        let done = waiting
        waiting.removeAll()
        done.forEach { $0(location, error) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard !waiting.isEmpty else { return }
        switch manager.authorizationStatus {
        case .notDetermined: break
        case .denied, .restricted: finish(nil, 1)
        default: manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(locations.last, nil)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // No fresh fix: where the watch last was is better than nothing.
        if let last = manager.location { return finish(last, nil) }
        finish(nil, 2)
    }
}
