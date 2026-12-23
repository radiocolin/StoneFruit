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
    /// In a notification or a pin: its `icon`, a TimelineResourceId. In a notification: its
    /// `color`, a GColor8, and `vibration`, milliseconds on and off by turns.
    static let icon = "icon"
    static let color = "color"
    static let vibration = "vibration"
    /// Quiet Time, from Shortcuts: `value` is `on`, `off` or `toggle`.
    static let quietTime = "quietTime"
    /// An alarm to set, from Shortcuts: `hour`, `minutes`, `days` (bit 0 Sunday, 0 for once), `smart`.
    static let alarm = "alarm"
    static let hour = "hour"
    static let days = "days"
    static let smart = "smart"
    /// Vibrates the Pebble with a `vibration`.
    static let vibrate = "vibrate"
    static let pin = "pin"
    /// Several pins at once: `pins`, an array of pin dictionaries.
    static let pins = "pins"
    /// In a pin: when to remind, minutes before its start (an array of Int).
    static let alerts = "alerts"
    /// In a pin: a to-do with a Complete action (Bool), e.g. from Reminders.
    static let todo = "todo"
    /// Pins to take off the timeline: `ids`.
    static let pinDelete = "pinDelete"
    /// With `pins`: a complete snapshot of a `source` (`calendar` or `reminders`) for the window
    /// `from` to `until`. The watch removes that source's pins in the window the snapshot lacks.
    static let source = "source"
    static let from = "from"
    static let until = "until"
    /// watch → iPhone: send every pin again (calendar, reminders and apps'), as PebbleOS may
    /// not have them.
    static let resync = "resync"
    static let ids = "ids"
    /// An app to uninstall from the watch: `id` (UUID).
    static let appDelete = "appDelete"
    /// iPhone → watch: an app's localStorage, for its JavaScript running on the watch.
    static let pkjsStorage = "pkjsStorage"
    static let values = "values"
    /// An app to open on the watch: `id` (UUID).
    static let launch = "launch"
    static let pbw = "pbw"
    static let status = "status"
    /// A raw Pebble Protocol message, either way: endpoint and data, or to the watch a list of data.
    static let pp = "pp"
    static let list = "list"
    static let weatherRefresh = "weatherRefresh"
    /// PebbleOS's settings: `settings` in the application context (name to raw value), and
    /// `settingsSet` with `key` and `value` to change one.
    static let settings = "settings"
    static let settingsSet = "settingsSet"
    /// StoneFruit's own settings on the watch (screen, controls, Health, Focus, weather), in the
    /// application context: a dictionary of `WatchAppKeys` to values.
    static let appPrefs = "appPrefs"
    /// One of them changed on the iPhone: `key`, `value`.
    static let appPrefSet = "appPrefSet"
    static let key = "key"
    static let value = "value"
    /// Which Pebble the watch runs, in its application context, so that the iPhone can put back
    /// what a new one lacks: `flashID` changes whenever the flash is new or restored; `apps`,
    /// the UUIDs PebbleOS has installed (absent until it says); `fresh`, the flash started
    /// empty and the iPhone hasn't said whether to restore it; `reset`, it was erased on purpose.
    static let flashID = "flashID"
    static let apps = "apps"
    /// With `apps`: each app's `identifier`, `name`, `watchface` and `version`.
    static let appInfo = "appInfo"
    static let watchface = "watchface"
    static let version = "version"
    static let fresh = "fresh"
    static let reset = "reset"
    /// Files between them, by their metadata's `kind`: `backup`, watch → iPhone, the Pebble's
    /// flash and the apps' scripts, with `flashID` and `date`; `restore`, iPhone → watch, one of
    /// those to put back, with `date` and `force` to offer it to a watch that isn't fresh.
    static let backup = "backup"
    static let restore = "restore"
    static let date = "date"
    static let force = "force"
    /// iPhone → watch: back up now.
    static let backupNow = "backupNow"
    /// iPhone → watch: send the application context again, as the iPhone has none.
    static let report = "report"
    /// Watch → iPhone: a crash report, its text in `body`, with `date`.
    static let crashReport = "crashReport"
    /// iPhone → watch: there is no backup to restore a fresh watch from.
    static let noRestore = "noRestore"
    /// In a pbwChunk: install without launching it or changing the watchface, as when restoring.
    static let quiet = "quiet"
    /// Part of a .pbw sent live: transfer id, index, count, data.
    static let pbwChunk = "pbwChunk"
    static let transfer = "transfer"
    static let index = "index"
    static let count = "count"

    /// The iPhone wants the watch's screen for a few seconds more (the live view): the watch
    /// sends `frame` messages (PNG `data`) until the requests stop.
    static let mirror = "mirror"
    static let frame = "frame"
    /// A button pressed from the iPhone: `button` (0 back, 1 up, 2 select, 3 down), `pressed`.
    static let button = "button"
    static let pressed = "pressed"
    /// A touch from the iPhone's live view: `x`, `y` from 0 to 1 across and down the screen, `pressed`.
    static let touch = "touch"
    static let x = "x"
    static let y = "y"
    /// The developer connection: `devRelay` asks the watch (`on`) to copy every Pebble Protocol
    /// message PebbleOS sends to the iPhone as `devFrame` (`data`, a whole framed message).
    static let devRelay = "devRelay"
    static let devFrame = "devFrame"
    static let on = "on"
}

/// StoneFruit's own settings on the watch, under their UserDefaults keys there.
enum WatchAppKeys {
    static let sunlight = "sunlight"
    static let controlLayout = "controlLayout"  // "bezel", "over", "fullscreen"
    static let screenSize = "screenSize"        // "fit", "fill": unless the buttons are beside it
    static let health = "healthEnabled"
    static let focusQuietTime = "focusQuietTime"
    static let weather = "weatherEnabled"
    static let weatherPins = "weatherPins"      // sunrise and sunset on the timeline

    /// Each one's value when never set.
    static let defaults: [String: Any] = [
        sunlight: false, controlLayout: "bezel", screenSize: "fit",
        health: false, focusQuietTime: false, weather: true, weatherPins: true,
    ]
}

