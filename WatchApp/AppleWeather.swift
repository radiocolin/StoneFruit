import CoreLocation
import Foundation
import WeatherKit

/// Apple Weather (WeatherKit) as a weather report for PebbleOS. Needs WeatherKit on the
/// watch app's App ID, under both Capabilities and App Services.
enum AppleWeather {
    static func report(for location: CLLocation) async throws -> WeatherReport {
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: Date())
        let (current, hourly, daily) = try await WeatherKit.WeatherService.shared.weather(
            for: location,
            including: .current,
            .hourly(startDate: midnight, endDate: midnight.addingTimeInterval(24 * 3600)),
            .daily(startDate: midnight, endDate: midnight.addingTimeInterval(7 * 86400)))

        let f = weatherInFahrenheit
        let tempUnit: UnitTemperature = f ? .fahrenheit : .celsius
        let speedUnit: UnitSpeed = f ? .milesPerHour : .kilometersPerHour
        func t(_ m: Measurement<UnitTemperature>) -> Double { m.converted(to: tempUnit).value }
        func s(_ m: Measurement<UnitSpeed>) -> Double { m.converted(to: speedUnit).value }

        let days = daily.forecast.prefix(7).map { day in
            WeatherReport.Day(high: t(day.highTemperature), low: t(day.lowTemperature),
                                      type: pebbleType(day.condition),
                                      precip: day.precipitationChance * 100, uv: Double(day.uvIndex.value),
                                      wind: s(day.wind.speed), sunrise: day.sun.sunrise, sunset: day.sun.sunset,
                                      day: phase(day.condition, day.precipitationChance, day.wind.speed),
                                      night: night(day))
        }
        let hours = hourly.forecast.prefix(24).map { (pebbleType($0.condition), t($0.temperature)) }
        return .init(temperature: t(current.temperature), feelsLike: t(current.apparentTemperature),
                     type: pebbleType(current.condition), phrase: current.condition.description,
                     windSpeed: s(current.wind.speed),
                     windDirection: current.wind.direction.converted(to: .degrees).value,
                     utcOffset: TimeZone.current.secondsFromGMT(), days: Array(days),
                     hours: hours.count == 24 ? Array(hours) : [])
    }

    private static func phase(_ c: WeatherCondition, _ rain: Double, _ wind: Measurement<UnitSpeed>) -> WeatherReport.Phase {
        let unit: UnitSpeed = Locale.current.measurementSystem == .metric ? .kilometersPerHour : .milesPerHour
        let speed = Int(wind.converted(to: unit).value.rounded())
        var lines = [c.description]
        let percent = Int((rain * 100).rounded())
        if percent > 0 { lines.append("Chance of precipitation \(percent)%") }
        lines.append("Wind \(speed) \(unit.symbol)")
        return .init(type: pebbleType(c), text: lines.joined(separator: "\n"))
    }

    private static func night(_ day: DayWeather) -> WeatherReport.Phase {
        if #available(watchOS 11, *) {
            let night = day.overnightForecast
            return phase(night.condition, night.precipitationChance, night.wind.speed)
        }
        return phase(day.condition, day.precipitationChance, day.wind.speed)
    }

    /// WeatherKit's conditions to PebbleOS's WeatherType (weather_type_tuples.def).
    static func pebbleType(_ c: WeatherCondition) -> UInt8 {
        switch WeatherPlugin.code(c) {
        case "sun": return 7
        case "partly_cloudy": return 0
        case "cloudy": return 1
        case "light_rain": return 3
        case "heavy_rain": return 4
        case "light_snow": return 2
        case "heavy_snow": return 5
        case "rain_and_snow": return 8
        default: return 6 // Generic
        }
    }
}
