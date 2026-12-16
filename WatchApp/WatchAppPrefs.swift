import Foundation

/// StoneFruit's own settings on the watch, which the iPhone app shows and changes too. They
/// go to the iPhone with PebbleOS's settings in the application context.
@MainActor
enum WatchAppPrefs {
    static func snapshot() -> [String: Any] {
        var d = WatchAppKeys.defaults
        for key in d.keys {
            if let v = UserDefaults.standard.object(forKey: key) { d[key] = v }
        }
        return d
    }

    /// A setting the iPhone changed.
    static func set(_ key: String, _ value: Any) {
        let engine = PebbleEngine.shared
        switch key {
        case WatchAppKeys.sunlight:
            engine.sunlight = value as? Bool ?? false
        case WatchAppKeys.health:
            let on = value as? Bool ?? false
            UserDefaults.standard.set(on, forKey: key)
            if on { engine.sensors.startHealth() } else { engine.sensors.stopHealth() }
        case WatchAppKeys.focusQuietTime:
            if value as? Bool ?? false {
                Task {
                    _ = await FocusBridge.shared.enable()
                    WatchSettings.shared.publish()
                }
            } else {
                FocusBridge.shared.disable()
            }
        case WatchAppKeys.screenLook, WatchAppKeys.controlLayout, WatchAppKeys.screenSize:
            UserDefaults.standard.set(value, forKey: key)
        case WatchAppKeys.weather, WatchAppKeys.weatherPins:
            UserDefaults.standard.set(value, forKey: key)
            WeatherService.shared.settingsChanged()
        default:
            return
        }
        WatchSettings.shared.publish()
    }
}
