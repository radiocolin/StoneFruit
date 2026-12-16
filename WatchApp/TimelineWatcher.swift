import Foundation
import WidgetKit

/// Keeps the timeline widget's pins: every pin that goes into PebbleOS's pin database, from the
/// iPhone's calendar and reminders, from Pebble apps or from the watch, passes through here.
final class TimelineWatcher {
    static let shared = TimelineWatcher()

    private static let blobDB: UInt16 = 0xB1DB
    private static let pinDB: UInt8 = 1
    private let queue = DispatchQueue(label: "TimelineWatcher")
    private lazy var pins: [String: TimelinePin] = Dictionary(
        TimelinePins.load().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    private var saveScheduled = false
    private var saved: [String: TimelinePin]?

    /// A message on its way to PebbleOS: insert (1), delete (4) or clear (5) in the pin database.
    func observe(endpoint: UInt16, _ payload: Data) {
        guard endpoint == Self.blobDB, payload.count >= 4, payload[payload.startIndex + 3] == Self.pinDB else { return }
        let bytes = [UInt8](payload)
        queue.async { [self] in
            switch bytes[0] {
            case 0x01:
                guard bytes.count >= 5 else { return }
                let keyLen = Int(bytes[4])
                let valueAt = 5 + keyLen + 2
                guard bytes.count >= valueAt, keyLen == 16 else { return }
                let key = UUID(bytes: bytes[5 ..< 21]).uuidString
                if let pin = Self.parse(Array(bytes[valueAt...]), id: key) { pins[key] = pin } else { pins[key] = nil }
            case 0x04:
                guard bytes.count >= 21, bytes[4] == 16 else { return }
                pins[UUID(bytes: bytes[5 ..< 21]).uuidString] = nil
            case 0x05:
                pins.removeAll()
            default:
                return
            }
            scheduleSave()
        }
    }

    /// Writes and reloads the widget a moment later, once a batch of pins is in.
    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        queue.asyncAfter(deadline: .now() + 2) { [self] in
            saveScheduled = false
            let now = Date()
            pins = pins.filter { $0.value.end > now.addingTimeInterval(-3600) }
            // Calendars and the weather are sent whole each time, mostly unchanged: nothing to redraw.
            guard pins != saved else { return }
            saved = pins
            TimelinePins.save(Array(pins.values))
            WidgetCenter.shared.reloadTimelines(ofKind: "StoneFruitTimeline")
            QuickViewRenderer.shared.refresh()
        }
    }

    /// A serialized TimelineItem: a pin's time, duration, title and icon, or nil if it isn't a pin.
    static func parse(_ b: [UInt8], id: String) -> TimelinePin? {
        guard b.count >= 46, b[38] == 2 else { return nil }  // type 2: a pin
        func le32(_ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24 }
        let time = Date(timeIntervalSince1970: TimeInterval(Int32(bitPattern: le32(32))))
        let minutes = Int(UInt16(b[36]) | UInt16(b[37]) << 8)
        let flags = b[39]
        let attrCount = Int(b[44])
        var attrs: [UInt8: String] = [:]
        var icon: Int?
        var i = 46
        for _ in 0 ..< attrCount {
            guard i + 3 <= b.count else { break }
            let attr = b[i], len = Int(UInt16(b[i + 1]) | UInt16(b[i + 2]) << 8)
            guard i + 3 + len <= b.count else { break }
            if attr == 4, len == 4 { icon = Int(le32(i + 3) & 0xFFFF) }
            if [1, 2, 11].contains(attr) { attrs[attr] = String(decoding: b[i + 3 ..< i + 3 + len], as: UTF8.self) }
            i += 3 + len
        }
        guard let title = attrs[1], !title.isEmpty else { return nil }
        // Attribute 2 is the subtitle, 11 the location's name. A weather pin's (layout 6) subtitle
        // is its temperatures.
        let detail = (b[41] == 6 ? [attrs[2], attrs[11]] : [attrs[11], attrs[2]]).compactMap { $0 }.first { !$0.isEmpty }
        return TimelinePin(id: id, title: title, detail: detail, start: time, minutes: minutes,
                           allDay: flags & 0x04 != 0, icon: icon)
    }
}

private extension UUID {
    init(bytes: ArraySlice<UInt8>) {
        var t: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        withUnsafeMutableBytes(of: &t) { $0.copyBytes(from: bytes) }
        self.init(uuid: t)
    }
}
