import CoreLocation
import Foundation
import WeatherKit

/// Pebble's built-in weather plugin: Apple Weather (WeatherKit), where the device is, as the
/// weather/location source watchfaces read through Pebble.subscribeToSource. The iPhone serves it
/// from PluginHost, and the watch from WatchPKJS when it runs an app's JavaScript itself.
enum WeatherPlugin {
    static let uuid = "00000000-0000-0000-0001-000000000002"
    static let category = "weather", item = "location"
    static let validFor: TimeInterval = 1800

    private static let reading = ["shortText", "longText", "numericValue"]
    private static let numbers = ["series.numericValue", "series.shortText"]
    private static let conditions = ["series.shortText", "series.icon", "series.image"]

    static let source: [String: Any] = [
        "category": category, "items": [item], "supportsMultiple": false,
        "callerPermissions": ["Location"],
        "suggestedRefreshIntervalSec": Int(validFor),
        "properties": [
            "name": ["shortText", "longText"], "temperature": reading, "feels_like": reading, "high": reading, "low": reading,
            "condition": ["shortText", "longText", "icon", "image"],
            "condition_code": ["shortText", "longText", "icon", "image"],
            "uv_index": ["numericValue", "shortText"], "precipitation": ["numericValue", "shortText"],
            "humidity": ["numericValue", "shortText"],
            "wind_speed": ["numericValue", "shortText"], "wind_direction": ["numericValue"], "utc_offset": ["numericValue"],
            "sunrise": ["timestamp", "shortText"], "sunset": ["timestamp", "shortText"],
            "hourly_temperature": numbers, "hourly_condition": conditions, "hourly_condition_code": conditions,
            "hourly_precipitation": numbers, "daily_high": numbers, "daily_low": numbers,
            "daily_condition": conditions, "daily_condition_code": conditions, "daily_precipitation": numbers,
            "daily_sunrise": ["series.timestamp"], "daily_sunset": ["series.timestamp"],
        ] as [String: [String]],
    ]

    /// The source's answer to a subscriber's request: an envelope with one instance, or an error.
    /// With `iconPixelSize` in the request, conditions come with pictures.
    static func answer(at location: CLLocation?, to request: [String: Any]) async -> [String: Any] {
        guard let location else {
            return ["error": ["code": "PERMISSION_DENIED", "message": "StoneFruit can't get your location"]]
        }
        do {
            var properties = try await properties(at: location, pictures: WeatherPictures.size(in: request))
            if let wanted = request["properties"] as? [String], !wanted.isEmpty {
                properties = properties.filter { wanted.contains($0.key) }
            }
            return ["instances": [["instanceId": "current", "properties": properties]],
                    "validUntilMs": Int64((Date().timeIntervalSince1970 + validFor) * 1000)]
        } catch {
            return ["error": ["code": "UNKNOWN", "message": "Apple Weather: \(error.localizedDescription)"]]
        }
    }

    private static func properties(at location: CLLocation, pictures: Int?) async throws -> [String: Any] {
        // Series start at midnight, and reach the next day's end so that tonight has hours ahead.
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: Date())
        let (current, hourly, daily) = try await WeatherKit.WeatherService.shared.weather(
            for: location,
            including: .current,
            .hourly(startDate: midnight, endDate: midnight.addingTimeInterval(48 * 3600)),
            .daily(startDate: midnight, endDate: midnight.addingTimeInterval(7 * 86400)))

        let us = Locale.current.measurementSystem == .us
        let degrees = us ? "°F" : "°C", speed = Locale.current.measurementSystem == .metric ? "km/h" : "mph"
        func t(_ m: Measurement<UnitTemperature>) -> Double { m.converted(to: us ? .fahrenheit : .celsius).value }
        func temperature(_ m: Measurement<UnitTemperature>) -> [String: Any] {
            let text = ["text": shown(m)]
            return ["numericValue": ["value": t(m), "unit": degrees], "shortText": text, "longText": text]
        }
        func shown(_ m: Measurement<UnitTemperature>) -> String { "\(Int(t(m).rounded()))\(degrees)" }
        func percent(_ fraction: Double) -> [String: Any] {
            let v = (fraction * 100).rounded()
            return ["numericValue": ["value": v, "unit": "%", "min": 0, "max": 100], "shortText": ["text": "\(Int(v))%"]]
        }
        func text(_ s: String) -> [String: Any] { ["shortText": ["text": s], "longText": ["text": s]] }
        // A condition's pictures, if the subscriber asked for any.
        func picture(_ c: WeatherCondition, color: Bool) -> Any {
            pictures.flatMap { WeatherPictures.bitmap(code(c), size: $0, color: color)?.shape } ?? NSNull()
        }
        func condition(_ c: WeatherCondition, _ s: String) -> [String: Any] {
            var p = text(s)
            if pictures != nil {
                p["icon"] = picture(c, color: false)
                p["image"] = picture(c, color: true)
            }
            return p
        }
        func time(_ d: Date) -> [String: Any] {
            ["timestamp": ["value": Int(d.timeIntervalSince1970)],
             "shortText": ["text": d.formatted(date: .omitted, time: .shortened)]]
        }

        let wind = current.wind.speed.converted(to: speed == "mph" ? .milesPerHour : .kilometersPerHour).value
        var p: [String: Any] = [
            "temperature": temperature(current.temperature), "feels_like": temperature(current.apparentTemperature),
            "condition": condition(current.condition, current.condition.description),
            "condition_code": condition(current.condition, code(current.condition)),
            "humidity": percent(current.humidity),
            "uv_index": ["numericValue": ["value": current.uvIndex.value, "min": 0, "max": 11],
                         "shortText": ["text": "\(current.uvIndex.value)"]],
            "wind_speed": ["numericValue": ["value": wind, "unit": speed], "shortText": ["text": "\(Int(wind.rounded())) \(speed)"]],
            "wind_direction": ["numericValue": ["value": current.wind.direction.converted(to: .degrees).value, "unit": "°"]],
            "utc_offset": ["numericValue": ["value": TimeZone.current.secondsFromGMT() / 60]],
        ]
        if let today = daily.forecast.first {
            p["high"] = temperature(today.highTemperature)
            p["low"] = temperature(today.lowTemperature)
            if let d = today.sun.sunrise { p["sunrise"] = time(d) }
            if let d = today.sun.sunset { p["sunset"] = time(d) }
        }

        // The readings of a series, by shape, all as long as each other.
        func series(_ start: Date, _ step: Int, _ shapes: [String: [String: Any]]) -> [String: Any] {
            var series: [String: Any] = shapes
            series["start"] = Int(start.timeIntervalSince1970)
            series["stepSec"] = step
            return ["series": series]
        }
        func temperatures(_ start: Date, _ step: Int, _ all: [Measurement<UnitTemperature>]) -> [String: Any] {
            series(start, step, ["numericValue": ["values": all.map(t), "unit": degrees], "shortText": ["values": all.map(shown)]])
        }
        func percents(_ start: Date, _ step: Int, _ all: [Double]) -> [String: Any] {
            let values = all.map { ($0 * 100).rounded() }
            return series(start, step, ["numericValue": ["values": values, "unit": "%", "min": 0, "max": 100],
                                        "shortText": ["values": values.map { "\(Int($0))%" }]])
        }
        func conditions(_ start: Date, _ step: Int, _ all: [WeatherCondition], _ text: (WeatherCondition) -> String) -> [String: Any] {
            var shapes: [String: [String: Any]] = ["shortText": ["values": all.map(text)]]
            if pictures != nil {
                shapes["icon"] = ["values": all.map { picture($0, color: false) }]
                shapes["image"] = ["values": all.map { picture($0, color: true) }]
            }
            return series(start, step, shapes)
        }
        func times(_ start: Date, _ step: Int, _ all: [Date?]) -> [String: Any] {
            series(start, step, ["timestamp": ["values": all.map { $0.map { Int($0.timeIntervalSince1970) as Any } ?? NSNull() }]])
        }

        let hours = hourly.forecast
        if let hour = hours.last(where: { $0.date <= Date() }) { p["precipitation"] = percent(hour.precipitationChance) }
        if let start = hours.first?.date {
            p["hourly_temperature"] = temperatures(start, 3600, hours.map(\.temperature))
            p["hourly_condition"] = conditions(start, 3600, hours.map(\.condition)) { $0.description }
            p["hourly_condition_code"] = conditions(start, 3600, hours.map(\.condition), code)
            p["hourly_precipitation"] = percents(start, 3600, hours.map(\.precipitationChance))
        }
        let days = daily.forecast
        if let start = days.first?.date {
            p["daily_high"] = temperatures(start, 86400, days.map(\.highTemperature))
            p["daily_low"] = temperatures(start, 86400, days.map(\.lowTemperature))
            p["daily_condition"] = conditions(start, 86400, days.map(\.condition)) { $0.description }
            p["daily_condition_code"] = conditions(start, 86400, days.map(\.condition), code)
            p["daily_precipitation"] = percents(start, 86400, days.map(\.precipitationChance))
            p["daily_sunrise"] = times(start, 86400, days.map(\.sun.sunrise))
            p["daily_sunset"] = times(start, 86400, days.map(\.sun.sunset))
        }
        if let name = await PlaceName.soon(for: location) { p["name"] = text(name) }
        return p
    }

    /// WeatherKit's conditions as the codes Pebble's weather sources use.
    static func code(_ c: WeatherCondition) -> String {
        switch c {
        case .clear, .mostlyClear, .hot: return "sun"
        case .partlyCloudy: return "partly_cloudy"
        case .mostlyCloudy, .cloudy, .foggy, .haze, .smoky, .blowingDust, .breezy, .windy: return "cloudy"
        case .drizzle, .rain, .sunShowers: return "light_rain"
        case .heavyRain, .isolatedThunderstorms, .scatteredThunderstorms, .thunderstorms, .strongStorms,
             .tropicalStorm, .hurricane: return "heavy_rain"
        case .flurries, .sunFlurries, .snow: return "light_snow"
        case .heavySnow, .blizzard, .blowingSnow: return "heavy_snow"
        case .sleet, .wintryMix, .freezingRain, .freezingDrizzle, .hail: return "rain_and_snow"
        default: return "unknown"
        }
    }

    /// Apple's mark and legal page, which WeatherKit requires shown with its data.
    static func attribution() async -> WeatherAttribution? {
        try? await WeatherKit.WeatherService.shared.attribution
    }
}
