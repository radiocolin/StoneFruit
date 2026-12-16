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

    static let source: [String: Any] = [
        "category": category, "items": [item], "supportsMultiple": false,
        "callerPermissions": ["Location"],
        "suggestedRefreshIntervalSec": Int(validFor),
        "properties": [
            "name": ["shortText", "longText"], "temperature": reading, "feels_like": reading, "high": reading, "low": reading,
            "condition": ["shortText", "longText"], "condition_code": ["shortText", "longText"],
            "uv_index": ["numericValue", "shortText"], "precipitation": ["numericValue", "shortText"],
            "humidity": ["numericValue", "shortText"],
            "wind_speed": ["numericValue", "shortText"], "wind_direction": ["numericValue"], "utc_offset": ["numericValue"],
            "sunrise": ["timestamp", "shortText"], "sunset": ["timestamp", "shortText"],
            "hourly_temperature": ["series.numericValue"], "hourly_condition": ["series.shortText"],
            "hourly_condition_code": ["series.shortText"], "hourly_precipitation": ["series.numericValue"],
            "daily_high": ["series.numericValue"], "daily_low": ["series.numericValue"],
            "daily_condition": ["series.shortText"], "daily_condition_code": ["series.shortText"],
            "daily_precipitation": ["series.numericValue"],
            "daily_sunrise": ["series.timestamp"], "daily_sunset": ["series.timestamp"],
        ] as [String: [String]],
    ]

    /// The source's answer: an envelope with one instance, or an error.
    static func answer(at location: CLLocation?) async -> [String: Any] {
        guard let location else {
            return ["error": ["code": "PERMISSION_DENIED", "message": "StoneFruit can't get your location"]]
        }
        do {
            let properties = try await properties(at: location)
            return ["instances": [["instanceId": "current", "properties": properties]],
                    "validUntilMs": Int64((Date().timeIntervalSince1970 + validFor) * 1000)]
        } catch {
            return ["error": ["code": "UNKNOWN", "message": "Apple Weather: \(error.localizedDescription)"]]
        }
    }

    private static func properties(at location: CLLocation) async throws -> [String: Any] {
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
            let shown = ["text": "\(Int(t(m).rounded()))\(degrees)"]
            return ["numericValue": ["value": t(m), "unit": degrees], "shortText": shown, "longText": shown]
        }
        func percent(_ fraction: Double) -> [String: Any] {
            let v = (fraction * 100).rounded()
            return ["numericValue": ["value": v, "unit": "%", "min": 0, "max": 100], "shortText": ["text": "\(Int(v))%"]]
        }
        func text(_ s: String) -> [String: Any] { ["shortText": ["text": s], "longText": ["text": s]] }
        func time(_ d: Date) -> [String: Any] {
            ["timestamp": ["value": Int(d.timeIntervalSince1970)],
             "shortText": ["text": d.formatted(date: .omitted, time: .shortened)]]
        }

        let wind = current.wind.speed.converted(to: speed == "mph" ? .milesPerHour : .kilometersPerHour).value
        var p: [String: Any] = [
            "temperature": temperature(current.temperature), "feels_like": temperature(current.apparentTemperature),
            "condition": text(current.condition.description), "condition_code": text(code(current.condition)),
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

        let hours = hourly.forecast
        if let hour = hours.last(where: { $0.date <= Date() }) { p["precipitation"] = percent(hour.precipitationChance) }
        if let start = hours.first?.date {
            func series(_ shape: String, _ values: [Any], _ unit: String? = nil) -> [String: Any] {
                Self.series(shape, values, unit, start: start, step: 3600)
            }
            p["hourly_temperature"] = series("numericValue", hours.map { t($0.temperature) }, degrees)
            p["hourly_condition"] = series("shortText", hours.map(\.condition.description))
            p["hourly_condition_code"] = series("shortText", hours.map { code($0.condition) })
            p["hourly_precipitation"] = series("numericValue", hours.map { ($0.precipitationChance * 100).rounded() }, "%")
        }
        let days = daily.forecast
        if let start = days.first?.date {
            func series(_ shape: String, _ values: [Any], _ unit: String? = nil) -> [String: Any] {
                Self.series(shape, values, unit, start: start, step: 86400)
            }
            func times(_ dates: [Date?]) -> [Any] { dates.map { $0.map { Int($0.timeIntervalSince1970) } ?? NSNull() } }
            p["daily_high"] = series("numericValue", days.map { t($0.highTemperature) }, degrees)
            p["daily_low"] = series("numericValue", days.map { t($0.lowTemperature) }, degrees)
            p["daily_condition"] = series("shortText", days.map(\.condition.description))
            p["daily_condition_code"] = series("shortText", days.map { code($0.condition) })
            p["daily_precipitation"] = series("numericValue", days.map { ($0.precipitationChance * 100).rounded() }, "%")
            p["daily_sunrise"] = series("timestamp", times(days.map(\.sun.sunrise)))
            p["daily_sunset"] = series("timestamp", times(days.map(\.sun.sunset)))
        }
        if let place = try? await CLGeocoder().reverseGeocodeLocation(location).first, let name = place.locality ?? place.name {
            p["name"] = text(name)
        }
        return p
    }

    private static func series(_ shape: String, _ values: [Any], _ unit: String?, start: Date, step: Int) -> [String: Any] {
        var readings: [String: Any] = ["values": values]
        if let unit { readings["unit"] = unit }
        return ["series": ["start": Int(start.timeIntervalSince1970), "stepSec": step, shape: readings]]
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
