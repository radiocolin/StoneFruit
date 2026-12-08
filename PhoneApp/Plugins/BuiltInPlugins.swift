import CoreLocation
import EventKit
import Foundation
import MediaPlayer
import UIKit

/// The plugins built into the phone app, under the UUIDs Pebble's own app gives them, so apps
/// that name them find them: the phone's battery, what Music plays, the calendar, the watch's
/// apps, the user's units and the weather.
@MainActor
enum BuiltInPlugins {
    static let phone = "00000000-0000-0000-0001-000000000001"
    static let weather = "00000000-0000-0000-0001-000000000002"
    static let music = "00000000-0000-0000-0001-000000000003"
    static let calendar = "00000000-0000-0000-0001-000000000004"
    static let watchState = "00000000-0000-0000-0001-000000000007"
    static let preferences = "00000000-0000-0000-0001-000000000009"

    private static let text = ["shortText", "longText"]

    static let all: [PluginInfo] = [
        PluginInfo(uuid: phone, name: "Phone", description: "Your iPhone's battery.",
                   sources: [source("phone", "phone_state", ["battery_level": ["numericValue", "shortText"],
                                                             "charging": ["boolean", "shortText"]], refresh: 60)],
                   actions: [], app: nil, script: nil),
        PluginInfo(uuid: weather, name: "Weather", description: "The weather where you are.",
                   sources: [source("weather", "location", [
                       "name": text, "temperature": ["numericValue", "shortText"], "feels_like": ["numericValue", "shortText"],
                       "high": ["numericValue", "shortText"], "low": ["numericValue", "shortText"],
                       "condition": text, "condition_code": ["longText"], "humidity": ["numericValue", "shortText"],
                       "wind_speed": ["numericValue", "shortText"], "wind_direction": ["numericValue"],
                       "uv_index": ["numericValue", "shortText"], "precipitation": ["numericValue", "shortText"],
                       "sunrise": ["timestamp", "shortText"], "sunset": ["timestamp", "shortText"],
                       "hourly_temperature": ["series.numericValue"],
                   ], refresh: 1800)],
                   actions: [], app: nil, script: nil),
        PluginInfo(uuid: music, name: "Music", description: "What the Music app plays.",
                   sources: [source("music", "track", ["title": text, "artist": text, "album": text,
                                                       "playing": ["boolean", "shortText"]], refresh: 5)],
                   actions: [
                       action("set_playing", "Play or pause music.", required: ["on"],
                              properties: ["on": ["type": "boolean", "description": "Play (true) or pause (false)."]],
                              targets: ["music/track/playing"]),
                       action("next_track", "Skip to the next track.", targets: ["music/track"]),
                       action("previous_track", "Go back to the previous track.", targets: ["music/track"]),
                   ], app: nil, script: nil),
        PluginInfo(uuid: calendar, name: "Calendar", description: "Your next calendar events.",
                   sources: [source("calendar", "event", ["name": text, "location": text, "description": ["longText"],
                                                          "starts_at": ["shortText", "longText", "timestamp"],
                                                          "ends_at": ["shortText", "timestamp"], "all_day": ["boolean"],
                                                          "calendar": ["shortText"]], refresh: 300, multiple: true)],
                   actions: [], app: nil, script: nil),
        PluginInfo(uuid: watchState, name: "Watch State", description: "The apps on your watch.",
                   sources: [source("watch", "app", ["name": ["shortText"], "type": ["shortText"]], refresh: 300, multiple: true)],
                   actions: [
                       action("launch_app", "Open an app on the watch.", required: ["uuid"],
                              properties: ["uuid": ["type": "string", "description": "The app's UUID."]],
                              targets: ["watch/app"]),
                       action("launch_previous_app", "Go back to the app open before this one.", targets: []),
                   ], app: nil, script: nil),
        PluginInfo(uuid: preferences, name: "Preferences", description: "Your units and complications.",
                   sources: [
                       source("preferences", "units", ["locale": ["shortText"], "temperature": ["shortText"],
                                                       "distance": ["shortText"], "wind_speed": ["shortText"],
                                                       "pressure": ["shortText"], "precipitation": ["shortText"],
                                                       "clock": ["shortText"]], refresh: 3600),
                       source("preferences", "complications", ["category": ["shortText"], "item": ["shortText"],
                                                               "property": ["shortText"], "index": ["numericValue"]],
                              refresh: 3600, multiple: true),
                   ],
                   actions: [], app: nil, script: nil),
        HomePlugin.info,
    ]

    private static func source(_ category: String, _ item: String, _ properties: [String: [String]],
                               refresh: Int, multiple: Bool = false) -> [String: Any] {
        ["category": category, "items": [item], "properties": properties,
         "supportsMultiple": multiple, "suggestedRefreshIntervalSec": refresh]
    }

    private static func action(_ name: String, _ description: String, required: [String] = [],
                               properties: [String: Any] = [:], targets: [String]) -> [String: Any] {
        ["name": name, "description": description, "targets": targets,
         "parameters": ["type": "object", "properties": properties, "required": required, "additionalProperties": false]]
    }

    // MARK: Requests

    static func handle(_ uuid: String, kind: String, request: [String: Any]) async -> [String: Any] {
        let key = "\(request["category"] as? String ?? "")/\(request["item"] as? String ?? "")"
        switch (uuid, kind) {
        case (phone, "source"): return phoneState()
        case (weather, "source"): return await weatherNow()
        case (music, "source"): return musicTrack()
        case (music, "action"): return musicAction(request)
        case (calendar, "source"): return calendarEvents(limit: request["limit"] as? Int ?? 10)
        case (watchState, "source"): return watchApps()
        case (watchState, "action"): return watchAction(request)
        case (HomePlugin.uuid, _):
            return await HomePlugin.shared.handle(kind: kind, request: request)
        case (preferences, "source"):
            if key == "preferences/units" { return units() }
            return ["instances": []]
        default:
            return PluginHost.failure(kind, "INVALID_REQUEST", "Not supported")
        }
    }

    // MARK: Shapes

    static func short(_ s: String) -> [String: Any] { ["shortText": ["text": s]] }
    static func texts(_ s: String) -> [String: Any] { ["shortText": ["text": s], "longText": ["text": s]] }
    static func number(_ v: Double, _ unit: String, _ shown: String, min: Double? = nil, max: Double? = nil) -> [String: Any] {
        var n: [String: Any] = ["value": v, "unit": unit]
        if let min { n["min"] = min }
        if let max { n["max"] = max }
        return ["numericValue": n, "shortText": ["text": shown]]
    }
    static func flag(_ b: Bool, _ on: String = "On", _ off: String = "Off") -> [String: Any] {
        ["boolean": ["value": b], "shortText": ["text": b ? on : off]]
    }
    static func time(_ d: Date, allDay: Bool = false) -> [String: Any] {
        let f = DateFormatter()
        f.dateStyle = Calendar.current.isDateInToday(d) ? .none : .short
        f.timeStyle = allDay ? .none : .short
        if allDay && Calendar.current.isDateInToday(d) { f.dateStyle = .short }
        let shown = f.string(from: d)
        return ["timestamp": ["value": Int(d.timeIntervalSince1970)], "shortText": ["text": shown], "longText": ["text": shown]]
    }

    private static func one(_ id: String, _ properties: [String: Any], validFor: TimeInterval? = nil) -> [String: Any] {
        var envelope: [String: Any] = ["instances": [["instanceId": id, "properties": properties]]]
        if let validFor { envelope["validUntilMs"] = Int64((Date().timeIntervalSince1970 + validFor) * 1000) }
        return envelope
    }

    // MARK: Phone

    private static func phoneState() -> [String: Any] {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        var properties: [String: Any] = [:]
        if device.batteryLevel >= 0 {
            let percent = (Double(device.batteryLevel) * 100).rounded()
            properties["battery_level"] = number(percent, "%", "\(Int(percent))%", min: 0, max: 100)
        }
        if device.batteryState != .unknown {
            properties["charging"] = flag(device.batteryState == .charging || device.batteryState == .full, "Charging", "Not charging")
        }
        return one("phone", properties)
    }

    // MARK: Music

    private static func musicTrack() -> [String: Any] {
        guard MusicBridge.shared.isAuthorized else {
            return ["error": ["code": "PERMISSION_DENIED", "message": "Turn on Music controls in StoneFruit's Watch tab"]]
        }
        let player = MPMusicPlayerController.systemMusicPlayer
        let item = player.nowPlayingItem
        var properties: [String: Any] = ["playing": flag(player.playbackState == .playing, "Playing", "Paused")]
        if let t = item?.title { properties["title"] = texts(t) }
        if let a = item?.artist { properties["artist"] = texts(a) }
        if let a = item?.albumTitle { properties["album"] = texts(a) }
        return one("track", properties)
    }

    private static func musicAction(_ request: [String: Any]) -> [String: Any] {
        guard MusicBridge.shared.isAuthorized else {
            return ["ok": false, "code": "PERMISSION_DENIED", "message": "Turn on Music controls in StoneFruit's Watch tab"]
        }
        let player = MPMusicPlayerController.systemMusicPlayer
        let args = request["args"] as? [String: Any] ?? [:]
        let text: String
        switch request["action"] as? String {
        case "set_playing":
            let on = args["on"] as? Bool ?? (player.playbackState != .playing)
            if on { player.play() } else { player.pause() }
            text = on ? "Playing" : "Paused"
        case "next_track":
            player.skipToNextItem()
            text = "Next track"
        case "previous_track":
            if player.currentPlaybackTime > 3 { player.skipToBeginning() } else { player.skipToPreviousItem() }
            text = "Previous track"
        default:
            return ["ok": false, "code": "INVALID_REQUEST", "message": "Unknown action"]
        }
        // The track's state settles a moment later; tell subscribers then.
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            PluginHost.shared.refresh(plugin: music, keys: ["music/track"])
            MusicBridge.shared.sendAll()
        }
        return ["ok": true, "text": text, "refreshed": []]
    }

    // MARK: Calendar

    private static let eventStore = EKEventStore()

    private static func calendarEvents(limit: Int) -> [String: Any] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return ["error": ["code": "PERMISSION_DENIED", "message": "Turn on Calendar in StoneFruit's Watch tab"]]
        }
        let now = Date()
        let end = now.addingTimeInterval(7 * 86400)
        let events = eventStore.events(matching: eventStore.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .prefix(max(1, min(limit, 10)))
        let instances: [[String: Any]] = events.map { e in
            var p: [String: Any] = ["name": texts(e.title ?? "Event"),
                                    "starts_at": time(e.startDate, allDay: e.isAllDay),
                                    "ends_at": time(e.endDate, allDay: e.isAllDay),
                                    "all_day": ["boolean": ["value": e.isAllDay]]]
            if let l = e.location, !l.isEmpty { p["location"] = texts(l) }
            if let n = e.notes, !n.isEmpty { p["description"] = ["longText": ["text": n]] }
            if let c = e.calendar?.title { p["calendar"] = short(c) }
            return ["instanceId": "\(e.calendarItemIdentifier)-\(Int(e.startDate.timeIntervalSince1970))", "properties": p]
        }
        // Fresh again when the next event starts or ends.
        let next = events.map { $0.startDate > now ? $0.startDate : $0.endDate }.min() ?? now.addingTimeInterval(300)
        return ["instances": instances, "validUntilMs": Int64(min(next, now.addingTimeInterval(300)).timeIntervalSince1970 * 1000)]
    }

    // MARK: Watch

    private static func watchApps() -> [String: Any] {
        let instances: [[String: Any]] = AppLibrary.shared.apps.filter { !$0.isPluginOnly }.map { app in
            ["instanceId": app.uuid.uuidString.lowercased(),
             "properties": ["name": short(app.name), "type": short(app.isWatchface ? "watchface" : "watchapp")]]
        }
        return ["instances": instances]
    }

    private static func watchAction(_ request: [String: Any]) -> [String: Any] {
        let args = request["args"] as? [String: Any] ?? [:]
        switch request["action"] as? String {
        case "launch_app":
            guard let id = (args["uuid"] ?? args["instanceId"]) as? String, let uuid = UUID(uuidString: id) else {
                return ["ok": false, "code": "INVALID_ARGS", "message": "launch_app needs an app's uuid"]
            }
            WatchLink.shared.launch(uuid: uuid)
            return ["ok": true, "text": "Opened \(AppLibrary.shared.app(uuid)?.name ?? "the app")", "refreshed": []]
        case "launch_previous_app":
            guard let previous = PKJSManager.shared.previousApp else {
                return ["ok": false, "code": "INVALID_REQUEST", "message": "No app was open before this one"]
            }
            WatchLink.shared.launch(uuid: previous)
            return ["ok": true, "text": "Went back", "refreshed": []]
        default:
            return ["ok": false, "code": "INVALID_REQUEST", "message": "Unknown action"]
        }
    }

    // MARK: Preferences

    private static func units() -> [String: Any] {
        let locale = Locale.current
        let metric = locale.measurementSystem == .metric
        let fahrenheit = weatherUsesFahrenheit
        let twelveHour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale)?.contains("a") ?? false
        let uk = locale.measurementSystem == .uk
        return one("units", [
            "locale": short(locale.identifier.replacingOccurrences(of: "_", with: "-")),
            "temperature": short(fahrenheit ? "fahrenheit" : "celsius"),
            "distance": short(metric ? "kilometers" : "miles"),
            "wind_speed": short(metric ? "kph" : "mph"),
            "pressure": short(metric || uk ? "hpa" : "inhg"),
            "precipitation": short(metric || uk ? "mm" : "in"),
            "clock": short(twelveHour ? "12h" : "24h"),
        ])
    }

    private static var weatherUsesFahrenheit: Bool {
        if #available(iOS 16, *) { return Locale.current.measurementSystem == .us }
        return !Locale.current.usesMetricSystem
    }

    // MARK: Weather

    private static let locator = PKJSLocator()

    /// Now and today, from Open-Meteo, where the phone is.
    private static func weatherNow() async -> [String: Any] {
        let location: CLLocation? = await withCheckedContinuation { c in
            locator.locate(highAccuracy: false, maxAge: 1800) { location, _ in c.resume(returning: location) }
        }
        guard let location else {
            return ["error": ["code": "PERMISSION_DENIED", "message": "StoneFruit can't get your location"]]
        }
        let f = weatherUsesFahrenheit
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: "\(location.coordinate.latitude)"),
            .init(name: "longitude", value: "\(location.coordinate.longitude)"),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m,wind_direction_10m,precipitation"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,uv_index_max,sunrise,sunset"),
            .init(name: "hourly", value: "temperature_2m"),
            .init(name: "forecast_days", value: "1"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime"),
            .init(name: "temperature_unit", value: f ? "fahrenheit" : "celsius"),
            .init(name: "wind_speed_unit", value: f ? "mph" : "kmh"),
        ]
        guard let (data, _) = try? await URLSession.shared.data(from: c.url!),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = json["current"] as? [String: Any] else {
            return ["error": ["code": "UNKNOWN", "message": "The weather service didn't answer"]]
        }
        let daily = json["daily"] as? [String: Any] ?? [:]
        func first(_ k: String) -> Double? { (daily[k] as? [NSNumber])?.first?.doubleValue }
        let unit = f ? "°F" : "°C"
        func temp(_ v: Double) -> [String: Any] { number(v, unit, "\(Int(v.rounded()))°") }
        let code = (current["weather_code"] as? NSNumber)?.intValue ?? -1
        let (condition, conditionCode) = describe(code)
        var p: [String: Any] = ["condition": texts(condition), "condition_code": ["longText": ["text": conditionCode]]]
        if let v = (current["temperature_2m"] as? NSNumber)?.doubleValue { p["temperature"] = temp(v) }
        if let v = (current["apparent_temperature"] as? NSNumber)?.doubleValue { p["feels_like"] = temp(v) }
        if let v = first("temperature_2m_max") { p["high"] = temp(v) }
        if let v = first("temperature_2m_min") { p["low"] = temp(v) }
        if let v = (current["relative_humidity_2m"] as? NSNumber)?.doubleValue { p["humidity"] = number(v, "%", "\(Int(v))%", min: 0, max: 100) }
        if let v = (current["wind_speed_10m"] as? NSNumber)?.doubleValue {
            let u = f ? "mph" : "km/h"
            p["wind_speed"] = number(v, u, "\(Int(v.rounded())) \(u)")
        }
        if let v = (current["wind_direction_10m"] as? NSNumber)?.doubleValue { p["wind_direction"] = ["numericValue": ["value": v, "unit": "°"]] }
        if let v = (current["precipitation"] as? NSNumber)?.doubleValue { p["precipitation"] = number(v, "mm", "\(v) mm", min: 0) }
        if let v = first("uv_index_max") { p["uv_index"] = number(v, "", "UV \(Int(v.rounded()))", min: 0) }
        if let v = first("sunrise") { p["sunrise"] = time(Date(timeIntervalSince1970: v)) }
        if let v = first("sunset") { p["sunset"] = time(Date(timeIntervalSince1970: v)) }
        if let hourly = json["hourly"] as? [String: Any], let temps = hourly["temperature_2m"] as? [NSNumber],
           let times = hourly["time"] as? [NSNumber], let start = times.first {
            p["hourly_temperature"] = ["series": ["start": start.intValue, "stepSec": 3600,
                                                  "numericValue": ["values": temps.map(\.doubleValue), "unit": unit]]]
        }
        if let place = try? await CLGeocoder().reverseGeocodeLocation(location).first,
           let name = place.locality ?? place.name {
            p["name"] = short(name)
        }
        return one("current", p, validFor: 1800)
    }

    /// WMO weather codes, as words and as the condition codes Pebble's weather sources use.
    private static func describe(_ code: Int) -> (String, String) {
        switch code {
        case 0, 1: return ("Clear", "sun")
        case 2: return ("Partly cloudy", "partly_cloudy")
        case 3, 45, 48: return (code == 3 ? "Cloudy" : "Fog", "cloudy")
        case 51, 53, 55, 56, 57, 61, 80: return ("Light rain", "light_rain")
        case 63, 65, 66, 67, 81, 82, 95, 96, 99: return (code >= 95 ? "Thunderstorm" : "Rain", "heavy_rain")
        case 71, 77, 85: return ("Light snow", "light_snow")
        case 73, 75, 86: return ("Snow", "heavy_snow")
        default: return ("Unknown", "unknown")
        }
    }
}
