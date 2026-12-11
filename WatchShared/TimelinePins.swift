import Foundation

/// A timeline pin, as the timeline widget shows it.
struct TimelinePin: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var detail: String?
    var start: Date
    var minutes: Int
    var allDay: Bool
    /// The pin's Pebble timeline icon (its tiny icon's resource id), if it has one.
    var icon: Int?

    var end: Date { start.addingTimeInterval(TimeInterval(max(minutes, 0) * 60)) }
}

/// The Pebble's upcoming pins, in the app group's container: the watch app writes them as they
/// go into PebbleOS, and the widget reads them.
enum TimelinePins {
    static let group = "group.com.colinsentme.stonefruit"

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("timeline.json")
    }

    /// Pins not yet over, soonest first.
    static func load(now: Date = Date()) -> [TimelinePin] {
        guard let url, let data = try? Data(contentsOf: url),
              let pins = try? JSONDecoder().decode([TimelinePin].self, from: data) else { return [] }
        return pins.filter { $0.end > now }.sorted { $0.start < $1.start }
    }

    static func save(_ pins: [TimelinePin]) {
        guard let url, let data = try? JSONEncoder().encode(pins) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// Pictures of PebbleOS's Timeline Quick View, as the watch app has PebbleOS draw them: one per
/// moment the bar changes, in the app group's container, for the widget to show in turn.
enum QuickViews {
    struct Frame: Codable, Hashable {
        /// From when this frame shows.
        var date: Date
        /// In color, as on the Pebble.
        var color: String
        /// The text and icon alone, white on clear, for watch faces that tint widgets.
        var shape: String
        /// Pebble pixels as they are, to be scaled up sharp: the Raw pixels setting.
        var raw: Bool? = nil
    }

    static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TimelinePins.group)?
            .appendingPathComponent("QuickView", isDirectory: true)
    }

    /// Frames still to come, and the one showing now, in order.
    static func load(now: Date = Date()) -> [Frame] {
        guard let url = directory?.appendingPathComponent("frames.json"), let data = try? Data(contentsOf: url),
              let frames = try? JSONDecoder().decode([Frame].self, from: data) else { return [] }
        let sorted = frames.sorted { $0.date < $1.date }
        let current = sorted.lastIndex { $0.date <= now } ?? 0
        return Array(sorted[current...])
    }
}
