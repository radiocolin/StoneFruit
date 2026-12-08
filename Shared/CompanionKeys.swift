import Foundation

/// Keys of the messages the iPhone companion and the watch app exchange
/// over WatchConnectivity.
enum CompanionKeys {
    static let kind = "kind"
    static let name = "name"
    static let title = "title"
    static let subtitle = "subtitle"
    static let body = "body"
    static let location = "location"
    static let start = "start"
    static let minutes = "minutes"
    static let allDay = "allDay"
    static let identifier = "id"
    static let endpoint = "endpoint"
    static let data = "data"

    // Kinds
    static let notification = "notification"
    static let pin = "pin"
    /// Several pins at once: `pins`, an array of pin dictionaries.
    static let pins = "pins"
    /// Pins to take off the timeline: `ids`.
    static let pinDelete = "pinDelete"
    static let ids = "ids"
    /// An app to uninstall from the watch: `id` (UUID).
    static let appDelete = "appDelete"
    /// An app to open on the watch: `id` (UUID).
    static let launch = "launch"
    static let pbw = "pbw"
    static let status = "status"
    /// A raw Pebble Protocol message, either way: endpoint and data.
    static let pp = "pp"
    static let weatherRefresh = "weatherRefresh"
    /// PebbleOS's settings: `settings` in the application context (name to raw value), and
    /// `settingsSet` with `key` and `value` to change one.
    static let settings = "settings"
    static let settingsSet = "settingsSet"
    static let key = "key"
    static let value = "value"
    /// Part of a .pbw sent live: transfer id, index, count, data.
    static let pbwChunk = "pbwChunk"
    static let transfer = "transfer"
    static let index = "index"
    static let count = "count"
}
