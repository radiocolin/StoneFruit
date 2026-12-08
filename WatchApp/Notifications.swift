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
        case locationName = 11
    }

    private enum DB: UInt8 { case pins = 1, notifs = 4 }
    private enum ItemType: UInt8 { case notification = 1, pin = 2 }
    private enum Layout: UInt8 { case generic = 1, calendar = 2, notification = 4 }

    private static var token: UInt16 = 1

    /// Shows a notification on the Pebble, as if it came from a phone.
    static func post(on phone: PhoneLink, title: String, subtitle: String?, body: String,
                     icon: Icon = .generic) {
        var attrs: [(Attr, Data)] = [(.title, Data(title.utf8.prefix(64)))]
        if let subtitle, !subtitle.isEmpty { attrs.append((.subtitle, Data(subtitle.utf8.prefix(64)))) }
        attrs.append((.body, Data(body.utf8.prefix(512))))
        attrs.append((.tinyIcon, le32(icon.rawValue)))
        let dismiss = action(id: 0, type: 0x04, title: "Dismiss")
        let item = serialize(id: UUID(), parent: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)),
                             time: Date(), duration: 0, type: .notification, flags: 0,
                             layout: .notification, attrs: attrs, actions: [dismiss])
        insert(on: phone, db: .notifs, key: item.key, value: item.value)
    }

    /// Adds a pin to the Pebble's timeline, e.g. a calendar event.
    static func pin(on phone: PhoneLink, id: UUID, title: String, location: String?, body: String?,
                    start: Date, minutes: Int, allDay: Bool) {
        var attrs: [(Attr, Data)] = [(.title, Data(title.utf8.prefix(64)))]
        if let location, !location.isEmpty { attrs.append((.locationName, Data(location.utf8.prefix(64)))) }
        if let body, !body.isEmpty { attrs.append((.body, Data(body.utf8.prefix(256)))) }
        attrs.append((.tinyIcon, le32(Icon.calendar.rawValue)))
        // Flags: visible, all day.
        let flags: UInt8 = 0x01 | (allDay ? 0x04 : 0)
        let item = serialize(id: id, parent: id, time: start, duration: UInt16(clamping: minutes),
                             type: .pin, flags: flags, layout: .calendar, attrs: attrs, actions: [])
        insert(on: phone, db: .pins, key: item.key, value: item.value)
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
