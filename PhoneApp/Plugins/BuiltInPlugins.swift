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
    static let weather = WeatherPlugin.uuid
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
                   sources: [WeatherPlugin.source],
                   actions: [], app: nil, script: nil),
        PluginInfo(uuid: music, name: "Music", description: "What the Music app plays.",
                   sources: [source("music", "track", ["title": text, "artist": text, "album": text,
                                                       "playing": ["boolean", "shortText"]], refresh: 5, needs: "ReadMusic")],
                   actions: [
                       action("set_playing", "Play or pause music.", needs: "ControlMusic", required: ["on"],
                              properties: ["on": ["type": "boolean", "description": "Play (true) or pause (false)."]],
                              targets: ["music/track/playing"]),
                       action("next_track", "Skip to the next track.", needs: "ControlMusic", targets: ["music/track"]),
                       action("previous_track", "Go back to the previous track.", needs: "ControlMusic", targets: ["music/track"]),
                   ], app: nil, script: nil),
        PluginInfo(uuid: calendar, name: "Calendar", description: "Your next calendar events.",
                   sources: [source("calendar", "event", ["name": text, "location": text, "description": ["longText"],
                                                          "starts_at": ["shortText", "longText", "timestamp"],
                                                          "ends_at": ["shortText", "timestamp"], "all_day": ["boolean"], "free": ["boolean"],
                                                          "calendar": ["shortText"]], refresh: 300, multiple: true, needs: "Calendar")],
                   actions: [], app: nil, script: nil),
        PluginInfo(uuid: watchState, name: "Watch State", description: "The apps on your watch.",
                   sources: [source("watch", "app", ["name": ["shortText"], "type": ["shortText"]], refresh: 300, multiple: true, needs: "ReadApps")],
                   actions: [
                       action("launch_app", "Open an app on the watch.", needs: "LaunchApps", required: ["uuid"],
                              properties: ["uuid": ["type": "string", "description": "The app's UUID."]],
                              targets: ["watch/app"]),
                       action("launch_previous_app", "Go back to the app open before this one.", needs: "LaunchApps", targets: []),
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
                       source("preferences", "weather_location", ["name": text, "current": ["boolean"]],
                              refresh: 3600, multiple: true, needs: "Location"),
                   ],
                   actions: [], app: nil, script: nil),
        HomePlugin.info,
    ]

    /// The permissions the built-in sources ask of their readers.
    nonisolated static let readPermissions = ["Location", "Calendar", "ReadMusic", "ReadApps", "HomeControl"]

    private static func source(_ category: String, _ item: String, _ properties: [String: [String]],
                               refresh: Int, multiple: Bool = false, needs: String? = nil) -> [String: Any] {
        ["category": category, "items": [item], "properties": properties, "callerPermissions": needs.map { [$0] } ?? [],
         "supportsMultiple": multiple, "suggestedRefreshIntervalSec": refresh]
    }

    private static func action(_ name: String, _ description: String, needs: String, required: [String] = [],
                               properties: [String: Any] = [:], targets: [String]) -> [String: Any] {
        ["name": name, "description": description, "targets": targets, "callerPermissions": [needs],
         "parameters": ["type": "object", "properties": properties, "required": required, "additionalProperties": false]]
    }

    // MARK: Requests

    static func handle(_ uuid: String, kind: String, request: [String: Any]) async -> [String: Any] {
        let key = "\(request["category"] as? String ?? "")/\(request["item"] as? String ?? "")"
        switch (uuid, kind) {
        case (phone, "source"): return phoneState()
        case (weather, "source"): return await weatherNow(request)
        case (music, "source"): return musicTrack()
        case (music, "action"): return musicAction(request)
        case (calendar, "source"): return calendarEvents(limit: request["limit"] as? Int ?? 10)
        case (watchState, "source"): return watchApps()
        case (watchState, "action"): return watchAction(request)
        case (HomePlugin.uuid, _):
            return await HomePlugin.shared.handle(kind: kind, request: request)
        case (preferences, "source"):
            if key == "preferences/units" { return units() }
            // The one place the weather is for: where the iPhone is.
            if key == "preferences/weather_location" {
                return one("current", ["name": texts("Current Location"), "current": ["boolean": ["value": true]]])
            }
            return await Complications.shared.answer()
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

    /// Whether an event leaves you free: it's marked so, called off, or you declined it.
    private static func isFree(_ e: EKEvent) -> Bool {
        e.availability == .free || e.status == .canceled
            || e.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } == true
    }

    private static func calendarEvents(limit: Int) -> [String: Any] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return ["error": ["code": "PERMISSION_DENIED", "message": "Turn on Calendar in StoneFruit's Watch tab"]]
        }
        let now = Date()
        let end = now.addingTimeInterval(7 * 86400)
        let events = eventStore.events(matching: eventStore.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .prefix(max(1, min(limit, 25)))
        let instances: [[String: Any]] = events.map { e in
            var p: [String: Any] = ["name": texts(e.title ?? "Event"),
                                    "starts_at": time(e.startDate, allDay: e.isAllDay),
                                    "ends_at": time(e.endDate, allDay: e.isAllDay),
                                    "all_day": ["boolean": ["value": e.isAllDay]],
                                    "free": ["boolean": ["value": isFree(e)]]]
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
        let twelveHour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale)?.contains("a") ?? false
        let uk = locale.measurementSystem == .uk
        return one("units", [
            "locale": short(locale.identifier.replacingOccurrences(of: "_", with: "-")),
            "temperature": short(locale.measurementSystem == .us ? "°F" : "°C"),
            "distance": short(metric ? "km" : "mi"),
            "wind_speed": short(metric ? "km/h" : "mph"),
            "pressure": short(metric || uk ? "hPa" : "inHg"),
            "precipitation": short(metric || uk ? "mm" : "in"),
            "clock": short(twelveHour ? "12h" : "24h"),
        ])
    }

    // MARK: Weather

    private static let locator = PKJSLocator()

    private static func weatherNow(_ request: [String: Any]) async -> [String: Any] {
        let location: CLLocation? = await withCheckedContinuation { c in
            locator.locate(highAccuracy: false, maxAge: 1800) { location, _ in c.resume(returning: location) }
        }
        return await WeatherPlugin.answer(at: location, to: request)
    }
}
