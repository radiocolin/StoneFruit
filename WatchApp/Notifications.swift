import Foundation

/// Timeline items (notifications and pins) written into the firmware's
/// BlobDB over the Pebble Protocol, as the Pebble mobile app does.
enum Notifications {
    enum Icon: UInt32 {
        case generic = 0x8000_0001
        case reminder = 0x8000_0003
        case calendar = 0x8000_0015
        case sms = 0x8000_002D
        case email = 0x8000_0013
        case music = 0x8000_0023
    }

    private enum Attr: UInt8 {
        case title = 1, subtitle = 2, body = 3, tinyIcon = 4, smallIcon = 5, largeIcon = 6
        case locationName = 11, lastUpdated = 14, bgColor = 28, vibration = 49, weatherPinKind = 53
    }

    private enum DB: UInt8 { case pins = 1, reminders = 3, notifs = 4 }
    private enum ItemType: UInt8 { case notification = 1, pin = 2, reminder = 3 }
    private enum Layout: UInt8 { case generic = 1, calendar = 2, reminder = 3, notification = 4, weather = 6 }

    /// Reminders kept per pin.
    static let maxAlerts = 4

    private static var token: UInt16 = 1

    /// Shows a notification on the Pebble, as if it came from a phone. Its `icon` is a
    /// TimelineResourceId, its `color` a GColor8, and its `vibration`, instead of the one in
    /// Settings, milliseconds on and off by turns.
    static func post(on phone: PhoneLink, title: String, subtitle: String?, body: String,
                     icon: UInt32 = Icon.generic.rawValue, color: UInt8? = nil, vibration: [Int] = [],
                     date: Date = Date()) {
        var attrs: [(Attr, Data)] = [(.title, Data(title.utf8.prefix(64)))]
        if let subtitle, !subtitle.isEmpty { attrs.append((.subtitle, Data(subtitle.utf8.prefix(64)))) }
        attrs.append((.body, Data(body.utf8.prefix(512))))
        attrs.append((.tinyIcon, le32(icon)))
        if let color { attrs.append((.bgColor, Data([color]))) }
        if !vibration.isEmpty {
            // A Uint32List: a count in 16 bits, padding to 32, then the values.
            var list = le32(UInt32(vibration.count))
            vibration.forEach { list.append(le32(UInt32(clamping: $0))) }
            attrs.append((.vibration, list))
        }
        let dismiss = action(id: 0, type: 0x04, title: "Dismiss")
        let item = serialize(id: UUID(), parent: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)),
                             time: date, duration: 0, type: .notification, flags: 0,
                             layout: .notification, attrs: attrs, actions: [dismiss])
        insert(on: phone, db: .notifs, key: item.key, value: item.value)
    }

    /// Adds a pin to the Pebble's timeline, e.g. a calendar event, with reminders `alerts`
    /// minutes before it starts. A to-do (from Reminders) has a Complete action, which the
    /// Pebble sends to the phone.
    static func pin(on phone: PhoneLink, id: UUID, title: String, location: String?, body: String?,
                    start: Date, minutes: Int, allDay: Bool, alerts: [Int] = [], todo: Bool = false,
                    icon: UInt32? = nil) {
        let icon = icon ?? (todo ? Icon.reminder : Icon.calendar).rawValue
        var attrs: [(Attr, Data)] = [(.title, Data(title.utf8.prefix(64)))]
        if let location, !location.isEmpty { attrs.append((.locationName, Data(location.utf8.prefix(64)))) }
        if let body, !body.isEmpty { attrs.append((.body, Data(body.utf8.prefix(256)))) }
        attrs.append((.tinyIcon, le32(icon)))
        // Flags: visible, all day.
        let flags: UInt8 = 0x01 | (allDay ? 0x04 : 0)
        let actions = todo ? [action(id: 1, type: 0x10, title: "Complete")] : []
        let item = serialize(id: id, parent: id, time: start, duration: UInt16(clamping: minutes),
                             type: .pin, flags: flags, layout: todo ? .generic : .calendar, attrs: attrs,
                             actions: actions)
        insert(on: phone, db: .pins, key: item.key, value: item.value)

        // Reminders, under ids derived from the pin's; ones no longer wanted are deleted.
        let alerts = Array(alerts.prefix(maxAlerts))
        for i in 0 ..< maxAlerts {
            let rid = reminderID(of: id, i)
            guard i < alerts.count else {
                blobDelete(on: phone, db: DB.reminders.rawValue, key: uuidKey(rid))
                continue
            }
            // One whose time has passed is left as it is: inserted again, PebbleOS would show it
            // again, and the iPhone sends every pin each time it syncs.
            let at = start.addingTimeInterval(-Double(alerts[i]) * 60)
            guard at > Date() else { continue }
            var rattrs: [(Attr, Data)] = [(.title, Data(title.utf8.prefix(64)))]
            if let location, !location.isEmpty { rattrs.append((.locationName, Data(location.utf8.prefix(64)))) }
            rattrs.append((.tinyIcon, le32(icon)))
            let reminder = serialize(id: rid, parent: id, time: at,
                                     duration: 0, type: .reminder, flags: 0, layout: .reminder, attrs: rattrs,
                                     actions: [action(id: 0, type: 0x04, title: "Dismiss")] + actions)
            insert(on: phone, db: .reminders, key: reminder.key, value: reminder.value)
        }
    }

    /// PebbleOS's Weather app, which a weather pin's More opens.
    private static let weatherApp = UUID(uuidString: "61B22BC8-1E29-460D-A236-3FE409A439FF")!

    /// Adds a sunrise or sunset pin with the weather, whose `type` is PebbleOS's WeatherType.
    static func weatherPin(on phone: PhoneLink, id: UUID, sunset: Bool, time: Date, location: String,
                           temperatures: String, body: String, type: UInt8) {
        // PARTLY_CLOUDY, CLOUDY_DAY, LIGHT_SNOW, LIGHT_RAIN, HEAVY_RAIN, HEAVY_SNOW,
        // TIMELINE_WEATHER, TIMELINE_SUN, RAINING_AND_SNOWING
        let icons: [UInt32] = [0x25, 0x19, 0x21, 0x20, 0x34, 0x35, 0x0E, 0x10, 0x41]
        let icon = le32(0x8000_0000 | (Int(type) < icons.count ? icons[Int(type)] : 0x0E))
        let attrs: [(Attr, Data)] = [
            (.title, Data((sunset ? "Sunset" : "Sunrise").utf8)), (.subtitle, Data(temperatures.utf8)),
            (.body, Data(body.utf8.prefix(256))), (.tinyIcon, icon), (.largeIcon, icon),
            (.locationName, Data(location.utf8.prefix(64))), (.lastUpdated, le32(UInt32(Date().timeIntervalSince1970))),
            (.weatherPinKind, Data([sunset ? 2 : 1])),
        ]
        let item = serialize(id: id, parent: weatherApp, time: time, duration: 0, type: .pin, flags: 0x01,
                             layout: .weather, attrs: attrs, actions: [action(id: 0, type: 0x07, title: "More")])
        insert(on: phone, db: .pins, key: item.key, value: item.value)
    }

    /// Takes a pin and its reminders off the timeline.
    static func unpin(on phone: PhoneLink, id: UUID) {
        blobDelete(on: phone, db: DB.pins.rawValue, key: uuidKey(id))
        for i in 0 ..< maxAlerts { blobDelete(on: phone, db: DB.reminders.rawValue, key: uuidKey(reminderID(of: id, i))) }
    }

    private static func reminderID(of pin: UUID, _ index: Int) -> UUID {
        var u = pin.uuid
        u.14 ^= 0xA5
        u.15 ^= UInt8(index + 1)
        return UUID(uuid: u)
    }

    // MARK: Encoding (all little-endian)

    private static func le32(_ v: UInt32) -> Data {
        var d = Data(); d.appendLE(v); return d
    }

    private static func encode(_ attrs: [(Attr, Data)]) -> Data {
        var d = Data()
        for (id, value) in attrs {
            d.append(id.rawValue)
            d.appendLE(UInt16(value.count))
            d.append(value)
        }
        return d
    }

    private static func action(id: UInt8, type: UInt8, title: String) -> Data {
        var d = Data([id, type, 1])
        d.append(encode([(.title, Data(title.utf8))]))
        return d
    }

    private static func uuidBytes(_ u: UUID) -> Data {
        withUnsafeBytes(of: u.uuid) { Data($0) }
    }

    private static func serialize(id: UUID, parent: UUID, time: Date, duration: UInt16, type: ItemType,
                                  flags: UInt8, layout: Layout, attrs: [(Attr, Data)],
                                  actions: [Data]) -> (key: Data, value: Data) {
        var payload = encode(attrs)
        for a in actions { payload.append(a) }
        var d = Data()
        d.append(uuidBytes(id))
        d.append(uuidBytes(parent))
        d.appendLE(Int32(time.timeIntervalSince1970))
        d.appendLE(duration)
        d.append(type.rawValue)
        d.append(flags)
        d.append(0) // status
        d.append(layout.rawValue)
        d.appendLE(UInt16(payload.count))
        d.append(UInt8(attrs.count))
        d.append(UInt8(actions.count))
        d.append(payload)
        return (uuidBytes(id), d)
    }

    private static func insert(on phone: PhoneLink, db: DB, key: Data, value: Data) {
        blobInsert(on: phone, db: db.rawValue, key: key, value: value)
    }

    /// Deletes a record from one of the firmware's BlobDB databases. Deleting an app's record
    /// (database 2) uninstalls it.
    static func blobDelete(on phone: PhoneLink, db: UInt8, key: Data) {
        token &+= 1
        var msg = Data([0x04])
        msg.appendLE(token)
        msg.append(db)
        msg.append(UInt8(key.count))
        msg.append(key)
        phone.send(.blobDB, msg)
    }

    static func uuidKey(_ u: UUID) -> Data { withUnsafeBytes(of: u.uuid) { Data($0) } }

    /// Inserts a record in one of the firmware's BlobDB databases (BlobDBId).
    static func blobInsert(on phone: PhoneLink, db: UInt8, key: Data, value: Data) {
        token &+= 1
        var msg = Data([0x01])
        msg.appendLE(token)
        msg.append(db)
        msg.append(UInt8(key.count))
        msg.append(key)
        msg.appendLE(UInt16(value.count))
        msg.append(value)
        phone.send(.blobDB, msg)
    }
}
