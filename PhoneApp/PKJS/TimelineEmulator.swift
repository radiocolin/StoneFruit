import CryptoKit
import Foundation

/// The Pebble timeline web API, served on the phone. Apps push "user pins" from their
/// PebbleKit JS to timeline-api.getpebble.com (or Rebble's) with the user's timeline token,
/// and the phone app syncs them to the watch. With no account there is no server to sync
/// from, so requests to those hosts are answered here and each pin goes straight to the
/// watch's BlobDB: the pin, its reminders, and its create/update notification.
///
/// Shared pins (topics pushed by an app's own server with its API key) need the real
/// service; subscriptions are recorded so apps that check them carry on.
@MainActor
enum TimelineEmulator {
    nonisolated static let hosts: Set<String> = ["timeline-api.getpebble.com", "timeline-api.rebble.io",
                                     "timeline-api.repebble.com"]

    // MARK: Tokens and subscriptions

    /// A stable timeline token for an app on this phone.
    nonisolated static func token(for app: UUID) -> String {
        let account = UserDefaults.standard.string(forKey: "pkjs.accountToken") ?? "stonefruit"
        let digest = SHA256.hash(data: Data("\(account):\(app.uuidString)".utf8))
        return "SF" + digest.prefix(15).map { String(format: "%02X", $0) }.joined()
    }

    nonisolated static func subscriptions(for app: UUID) -> [String] {
        UserDefaults.standard.stringArray(forKey: "timeline.topics.\(app.uuidString)") ?? []
    }

    nonisolated static func setSubscribed(_ topic: String, _ on: Bool, for app: UUID) {
        var topics = Set(subscriptions(for: app))
        if on { topics.insert(topic) } else { topics.remove(topic) }
        UserDefaults.standard.set(Array(topics).sorted(), forKey: "timeline.topics.\(app.uuidString)")
    }

    // MARK: The web API

    nonisolated static func handles(_ url: URL) -> Bool {
        hosts.contains(url.host?.lowercased() ?? "") && url.path.lowercased().hasPrefix("/v1/user/")
    }

    /// Answers a request to the timeline API: (status, body).
    static func respond(method: String, url: URL, body: Data?, app: PebbleApp) -> (Int, String) {
        let path = url.path
        let method = method.uppercased()
        if path.hasPrefix("/v1/user/pins/") {
            let id = String(path.dropFirst("/v1/user/pins/".count)).removingPercentEncoding ?? ""
            guard !id.isEmpty else { return (400, "{\"errorCode\":\"INVALID_PIN_ID\"}") }
            switch method {
            case "PUT", "POST":
                guard let body, let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                    return (400, "{\"errorCode\":\"INVALID_JSON\"}")
                }
                guard put(pin: json, id: id, app: app) else { return (400, "{\"errorCode\":\"INVALID_PIN\"}") }
                return (200, "OK")
            case "DELETE":
                delete(id: id, app: app)
                return (200, "OK")
            default:
                return (405, "")
            }
        }
        if path == "/v1/user/subscriptions" {
            let topics = subscriptions(for: app.uuid)
            let data = try? JSONSerialization.data(withJSONObject: ["topics": topics])
            return (200, data.map { String(decoding: $0, as: UTF8.self) } ?? "{\"topics\":[]}")
        }
        if path.hasPrefix("/v1/user/subscriptions/") {
            let topic = String(path.dropFirst("/v1/user/subscriptions/".count)).removingPercentEncoding ?? ""
            setSubscribed(topic, method != "DELETE", for: app.uuid)
            return (200, "OK")
        }
        return (404, "")
    }

    // MARK: Local pins (Pebble.insertTimelinePin / deleteTimelinePin)

    /// A pin an app's JS inserts directly, as the current Pebble app takes them: the same
    /// pin JSON as the web API, with the `id` inside it. Inserting an id again updates it.
    static func insertLocal(_ json: String, app: PebbleApp) -> String? {
        guard let pin = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            return "invalid JSON"
        }
        guard let id = (pin["id"] as? String) ?? (pin["id"] as? NSNumber)?.stringValue, !id.isEmpty else {
            return "pin has no id"
        }
        return put(pin: pin, id: id, app: app) ? nil : "invalid pin (needs time and a known layout type)"
    }

    static func deleteLocal(_ id: String, app: PebbleApp) {
        delete(id: id, app: app)
    }

    // MARK: Pins

    private static let blobDB: UInt16 = 0xB1DB
    private enum DB: UInt8 { case pins = 1, reminders = 3, notifications = 4 }
    private enum ItemType: UInt8 { case notification = 1, pin = 2, reminder = 3 }

    /// Pins of each app known to the watch, and a hash of each one's JSON, to tell an update
    /// from an app re-sending an unchanged pin.
    private static func known(_ app: UUID) -> [String: String] {
        UserDefaults.standard.dictionary(forKey: "timeline.pins.\(app.uuidString)") as? [String: String] ?? [:]
    }

    private static func setKnown(_ pins: [String: String], _ app: UUID) {
        UserDefaults.standard.set(pins, forKey: "timeline.pins.\(app.uuidString)")
    }

    /// The pin's UUID on the watch: stable for an app's pin id, so a PUT replaces it.
    static func pinUUID(_ id: String, app: UUID) -> UUID {
        let digest = Array(SHA256.hash(data: Data("\(app.uuidString)/\(id)".utf8)))
        var b = Array(digest.prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50
        b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    private static func put(pin: [String: Any], id: String, app: PebbleApp) -> Bool {
        put(pin: pin, id: id, app: app.uuid)
    }

    private static func put(pin: [String: Any], id: String, app appUUID: UUID) -> Bool {
        guard let time = date(pin["time"]), let layout = pin["layout"] as? [String: Any],
              let layoutID = layoutID(layout["type"] as? String) else { return false }
        let uuid = pinUUID(id, app: appUUID)
        let minutes = (pin["duration"] as? NSNumber)?.intValue ?? 0

        var actions: [Data] = []
        var actionID: UInt8 = 0
        for a in pin["actions"] as? [[String: Any]] ?? [] where a["type"] as? String == "openWatchApp" {
            var attrs = [attr(1, string: a["title"] as? String ?? "Open")]
            if let code = (a["launchCode"] as? NSNumber)?.uint32Value { attrs.append(attr(13, uint32: code)) }
            actions.append(action(id: actionID, type: 0x07, attrs))
            actionID += 1
        }
        actions.append(action(id: actionID, type: 0x09, [attr(1, string: "Remove")]))

        let item = serialize(id: uuid, parent: appUUID, time: time, minutes: minutes, type: .pin,
                             flags: 0x01 | ((pin["allDay"] as? Bool ?? false) ? 0x04 : 0),
                             layout: layoutID, attrs: attributes(layout), actions: actions)
        insert(.pins, key: uuidBytes(uuid), value: item)

        for (i, reminder) in (pin["reminders"] as? [[String: Any]] ?? []).enumerated() {
            // One whose time has passed is left alone: inserted again, PebbleOS would show it again.
            guard let rtime = date(reminder["time"]), rtime > Date(),
                  let rlayout = reminder["layout"] as? [String: Any] else { continue }
            let rid = pinUUID("\(id)#reminder\(i)", app: appUUID)
            var attrs = attributes(rlayout)
            if !attrs.contains(where: { $0.first == 4 }) { attrs.append(attr(4, uint32: 0x8000_0003)) }
            let item = serialize(id: rid, parent: uuid, time: rtime, minutes: 0, type: .reminder, flags: 0x01,
                                 layout: 3, attrs: attrs,
                                 actions: [action(id: 0, type: 0x04, [attr(1, string: "Dismiss")])])
            insert(.reminders, key: uuidBytes(rid), value: item)
        }

        // A new pin brings its createNotification, a changed one its updateNotification.
        var pins = known(appUUID)
        let hash = SHA256.hash(data: (try? JSONSerialization.data(withJSONObject: pin, options: .sortedKeys)) ?? Data())
            .map { String(format: "%02x", $0) }.joined()
        let previous = pins[id]
        pins[id] = hash
        setKnown(pins, appUUID)
        var stored = storedPins(appUUID)
        stored[id] = try? JSONSerialization.data(withJSONObject: pin)
        setStoredPins(stored, appUUID)
        let notification: [String: Any]?
        if previous == nil {
            notification = pin["createNotification"] as? [String: Any]
        } else if previous != hash {
            let update = pin["updateNotification"] as? [String: Any]
            notification = (update?["time"]).flatMap(date).map { $0 > Date().addingTimeInterval(-86400) } == false ? nil : update
        } else {
            notification = nil
        }
        if let n = notification, let nlayout = n["layout"] as? [String: Any] {
            var attrs = attributes(nlayout)
            if !attrs.contains(where: { $0.first == 4 }) { attrs.append(attr(4, uint32: 0x8000_0001)) }
            let nid = UUID()
            let item = serialize(id: nid, parent: appUUID, time: Date(), minutes: 0, type: .notification, flags: 0,
                                 layout: 4, attrs: attrs, actions: [action(id: 0, type: 0x04, [attr(1, string: "Dismiss")])])
            insert(.notifications, key: uuidBytes(nid), value: item)
        }
        return true
    }

    private static func delete(id: String, app: PebbleApp) {
        let uuid = pinUUID(id, app: app.uuid)
        remove(.pins, key: uuidBytes(uuid))
        for i in 0 ..< 3 { remove(.reminders, key: uuidBytes(pinUUID("\(id)#reminder\(i)", app: app.uuid))) }
        var pins = known(app.uuid)
        pins[id] = nil
        setKnown(pins, app.uuid)
        var stored = storedPins(app.uuid)
        stored[id] = nil
        setStoredPins(stored, app.uuid)
    }

    /// Every app's pins inserted again, from what they last sent: PebbleOS may not have them.
    /// Unchanged, they bring no notification; pins over two days ago are forgotten.
    static func resendAll() {
        let prefix = "timeline.stored."
        let cutoff = Date().addingTimeInterval(-2 * 86400)
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            guard let app = UUID(uuidString: String(key.dropFirst(prefix.count))) else { continue }
            var stored = storedPins(app)
            for (id, data) in stored {
                guard let pin = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
                let minutes = (pin["duration"] as? NSNumber)?.doubleValue ?? 0
                if let end = date(pin["time"])?.addingTimeInterval(minutes * 60), end < cutoff {
                    stored[id] = nil
                    var pins = known(app)
                    pins[id] = nil
                    setKnown(pins, app)
                } else {
                    _ = put(pin: pin, id: id, app: app)
                }
            }
            setStoredPins(stored, app)
        }
    }

    /// Each app's pins as it last sent them, to send again.
    private static func storedPins(_ app: UUID) -> [String: Data] {
        UserDefaults.standard.dictionary(forKey: "timeline.stored.\(app.uuidString)") as? [String: Data] ?? [:]
    }

    private static func setStoredPins(_ pins: [String: Data], _ app: UUID) {
        UserDefaults.standard.set(pins, forKey: "timeline.stored.\(app.uuidString)")
    }

    /// Takes an app's pins off the watch, when the app is removed.
    static func removeAll(for app: PebbleApp) {
        for id in known(app.uuid).keys { delete(id: id, app: app) }
        UserDefaults.standard.removeObject(forKey: "timeline.topics.\(app.uuid.uuidString)")
        UserDefaults.standard.removeObject(forKey: "timeline.stored.\(app.uuid.uuidString)")
    }

    // MARK: Encoding (firmware's SerializedTimelineItemHeader, little-endian)

    private static func layoutID(_ type: String?) -> UInt8? {
        switch type {
        case "genericPin": return 1
        case "calendarPin": return 2
        case "genericReminder": return 3
        case "genericNotification": return 4
        case "commNotification": return 5
        case "weatherPin": return 6
        case "sportsPin": return 7
        default: return nil
        }
    }

    private static func attributes(_ layout: [String: Any]) -> [Data] {
        var out: [Data] = []
        let strings: [(String, UInt8)] = [
            ("title", 1), ("subtitle", 2), ("body", 3), ("shortTitle", 9), ("locationName", 11), ("sender", 12),
            ("rankAway", 15), ("rankHome", 16), ("nameAway", 17), ("nameHome", 18), ("recordAway", 19),
            ("recordHome", 20), ("scoreAway", 21), ("scoreHome", 22), ("broadcaster", 24),
            ("shortSubtitle", 36), ("subtitleTemplateString", 47),
        ]
        for (key, id) in strings {
            if let v = layout[key] { out.append(attr(id, string: "\(v)")) }
        }
        for (key, id) in [("tinyIcon", UInt8(4)), ("smallIcon", 5), ("largeIcon", 6)] {
            if let uri = layout[key] as? String, let res = icon(uri) { out.append(attr(id, uint32: res)) }
        }
        for (key, id) in [("primaryColor", UInt8(27)), ("backgroundColor", 28), ("secondaryColor", 29)] {
            if let c = layout[key] as? String, let v = color(c) { out.append(attr(id, uint8: v)) }
        }
        for (key, id) in [("headings", UInt8(25)), ("paragraphs", 26)] {
            if let list = layout[key] as? [Any] {
                let joined = list.map { "\($0)" }.joined(separator: "\0")
                out.append(attr(id, string: joined))
            }
        }
        if let t = date(layout["lastUpdated"]) { out.append(attr(14, uint32: UInt32(t.timeIntervalSince1970))) }
        if let s = layout["sportsGameState"] as? String { out.append(attr(23, uint8: s == "in-game" ? 1 : 0)) }
        if let s = layout["displayTime"] as? String { out.append(attr(38, uint8: s == "none" ? 0 : 1)) }
        if let s = layout["displayRecurring"] as? String { out.append(attr(31, uint8: s == "recurring" ? 1 : 0)) }
        return out
    }

    /// system://images/NAME, as the firmware names its timeline resources.
    private static func icon(_ uri: String) -> UInt32? {
        let name = uri.replacingOccurrences(of: "system://images/", with: "").uppercased()
        return TimelineTables.icons[name]
    }

    /// #RRGGBB, #AARRGGBB, or a Pebble colour name.
    private static func color(_ s: String) -> UInt8? {
        if let named = TimelineTables.colors[s.lowercased().replacingOccurrences(of: " ", with: "")] { return named }
        let hex = s.hasPrefix("#") ? String(s.dropFirst()) : s
        guard hex.count == 6 || hex.count == 8, let v = UInt32(hex, radix: 16) else { return nil }
        let r = (v >> 16) & 0xFF, g = (v >> 8) & 0xFF, b = v & 0xFF
        return UInt8(0xC0 | (r >> 6) << 4 | (g >> 6) << 2 | (b >> 6))
    }

    private static func date(_ v: Any?) -> Date? {
        guard let s = v as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    private static func attr(_ id: UInt8, string: String) -> Data {
        let bytes = Data(string.utf8.prefix(512))
        var d = Data([id]); d.appendLE(UInt16(bytes.count)); d.append(bytes); return d
    }

    private static func attr(_ id: UInt8, uint32: UInt32) -> Data {
        var d = Data([id]); d.appendLE(UInt16(4)); d.appendLE(uint32); return d
    }

    private static func attr(_ id: UInt8, uint8: UInt8) -> Data {
        var d = Data([id]); d.appendLE(UInt16(1)); d.append(uint8); return d
    }

    private static func action(id: UInt8, type: UInt8, _ attrs: [Data]) -> Data {
        var d = Data([id, type, UInt8(attrs.count)])
        attrs.forEach { d.append($0) }
        return d
    }

    private static func uuidBytes(_ u: UUID) -> Data { withUnsafeBytes(of: u.uuid) { Data($0) } }

    private static func serialize(id: UUID, parent: UUID, time: Date, minutes: Int, type: ItemType, flags: UInt8,
                                  layout: UInt8, attrs: [Data], actions: [Data]) -> Data {
        var payload = Data()
        attrs.forEach { payload.append($0) }
        actions.forEach { payload.append($0) }
        var d = uuidBytes(id)
        d.append(uuidBytes(parent))
        d.appendLE(Int32(time.timeIntervalSince1970))
        d.appendLE(UInt16(clamping: minutes))
        d.append(type.rawValue)
        d.append(flags)
        d.append(0)                       // status
        d.append(layout)
        d.appendLE(UInt16(payload.count))
        d.append(UInt8(attrs.count))
        d.append(UInt8(actions.count))
        d.append(payload)
        return d
    }

    private static var token: UInt16 = 0x8000

    private static func insert(_ db: DB, key: Data, value: Data) {
        token &+= 1
        var msg = Data([0x01])
        msg.appendLE(token)
        msg.append(db.rawValue)
        msg.append(UInt8(key.count))
        msg.append(key)
        msg.appendLE(UInt16(value.count))
        msg.append(value)
        WatchLink.shared.sendPP(endpoint: blobDB, msg)
    }

    private static func remove(_ db: DB, key: Data) {
        token &+= 1
        var msg = Data([0x04])
        msg.appendLE(token)
        msg.append(db.rawValue)
        msg.append(UInt8(key.count))
        msg.append(key)
        WatchLink.shared.sendPP(endpoint: blobDB, msg)
    }
}
