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
                                      wind: s(day.wind.speed))
        }
        let hours = hourly.forecast.prefix(24).map { (pebbleType($0.condition), t($0.temperature)) }
        return .init(temperature: t(current.temperature), feelsLike: t(current.apparentTemperature),
                     type: pebbleType(current.condition), phrase: current.condition.description,
                     windSpeed: s(current.wind.speed),
                     windDirection: current.wind.direction.converted(to: .degrees).value,
                     utcOffset: TimeZone.current.secondsFromGMT(), days: Array(days),
                     hours: hours.count == 24 ? Array(hours) : [])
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
