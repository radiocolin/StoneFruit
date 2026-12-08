import CoreLocation
import Foundation

/// For AppleWeather.swift, where WeatherKit's own WeatherService hides this one.
typealias WeatherReport = WeatherService.Report
var weatherInFahrenheit: Bool { Locale.current.measurementSystem == .us }

/// Fills PebbleOS's weather database for its Weather app and weather-aware watchfaces, as the
/// Pebble mobile app does: the watch's location, a forecast from Apple Weather (WeatherKit), or
/// from Open-Meteo (free, no key) when WeatherKit isn't available to this build,
/// written as a v4 `WeatherDBEntry` (`pebble/include/pebble/services/blob_db/weather_db.h`).
@MainActor
final class WeatherService: NSObject, CLLocationManagerDelegate {
    static let shared = WeatherService()

    /// The one location this writes: "current location".
    private static let locationKey = UUID(uuidString: "5f0e5d3c-0000-4000-8000-57046e3a7e00")!
    private let manager = CLLocationManager()
    private var lastUpdate = Date.distantPast
    private var timer: Timer?
    private var pending = false

    private(set) var lastSummary: String?

    var enabled: Bool {
        UserDefaults.standard.object(forKey: "weatherEnabled") as? Bool ?? true
    }

    func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        timer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { _ in
            MainActor.assumeIsolated { self.refresh() }
        }
    }

    /// Fetches the weather if it is older than 30 minutes, or anyway when forced.
    func refresh(force: Bool = false) {
        guard enabled, !pending else { return }
        guard force || Date().timeIntervalSince(lastUpdate) > 30 * 60 else { return }
        pending = true
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            pending = false
            lastSummary = "Location access is off"
        default:
            manager.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.pending else { return }
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
            case .notDetermined: break
            default: self.pending = false
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in await self.fetch(for: location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.pending = false
            self.lastSummary = "Location: \(error.localizedDescription)"
        }
    }

    // MARK: Forecast

    /// What the record needs, from either source, in the user's units (°F and mph in the US,
    /// else °C and km/h).
    struct Report {
        struct Day { var high, low: Double?; var type: UInt8; var precip, uv, wind: Double? }
        var temperature: Double
        var feelsLike: Double?
        var type: UInt8
        var phrase: String
        var windSpeed: Double?
        var windDirection: Double?
        var utcOffset: Int
        /// From today on, up to 7.
        var days: [Day]
        /// Today's 24 hours from midnight, or none.
        var hours: [(type: UInt8, temperature: Double)]
        var source: String
    }

    private func fetch(for location: CLLocation) async {
        defer { pending = false }
        // Two decimals (about a kilometer) are all a forecast needs.
        let lat = (location.coordinate.latitude * 100).rounded() / 100
        let lon = (location.coordinate.longitude * 100).rounded() / 100
        let report: Report
        do {
            report = try await AppleWeather.report(for: location)
        } catch {
            // No WeatherKit (the capability isn't on this build's App ID, or it's down).
            #if DEBUG
            print("weather: WeatherKit failed: \(error)")
            #endif
            do {
                report = try await openMeteo(lat: lat, lon: lon)
            } catch {
                lastSummary = "Weather: \(error.localizedDescription)"
                return
            }
        }
        let name = await placeName(for: location)
        write(report, name: name, lat: lat, lon: lon)
        lastUpdate = Date()
        lastSummary = "\(name): \(Int(report.temperature.rounded()))°, \(report.phrase) (\(report.source))"
        #if DEBUG
        print("weather: \(lastSummary ?? "")")
        #endif
    }

    private func placeName(for location: CLLocation) async -> String {
        let marks = try? await CLGeocoder().reverseGeocodeLocation(location)
        return marks?.first?.locality ?? marks?.first?.name ?? "Here"
    }

    static var fahrenheit: Bool { weatherInFahrenheit }

    // MARK: Open-Meteo (fallback)

    private struct OpenMeteo: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let apparent_temperature: Double?
            let weather_code: Int
            let wind_speed_10m: Double?
            let wind_direction_10m: Double?
        }
        struct Hourly: Decodable {
            let temperature_2m: [Double?]
            let weather_code: [Int?]
        }
        struct Daily: Decodable {
            let weather_code: [Int?]
            let temperature_2m_max: [Double?]
            let temperature_2m_min: [Double?]
            let precipitation_probability_max: [Double?]?
            let uv_index_max: [Double?]?
            let wind_speed_10m_max: [Double?]?
        }
        let utc_offset_seconds: Int
        let current: Current
        let hourly: Hourly
        let daily: Daily
    }

    private func openMeteo(lat: Double, lon: Double) async throws -> Report {
        let fahrenheit = Self.fahrenheit
        var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        url.queryItems = [
            .init(name: "latitude", value: "\(lat)"),
            .init(name: "longitude", value: "\(lon)"),
            .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,wind_speed_10m,wind_direction_10m"),
            .init(name: "hourly", value: "temperature_2m,weather_code"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,uv_index_max,wind_speed_10m_max"),
            .init(name: "timezone", value: "auto"),
            .init(name: "forecast_days", value: "7"),
            .init(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius"),
            .init(name: "wind_speed_unit", value: fahrenheit ? "mph" : "kmh"),
        ]
        let (data, _) = try await URLSession.shared.data(from: url.url!)
        let f = try JSONDecoder().decode(OpenMeteo.self, from: data)
        func at(_ a: [Double?]?, _ i: Int) -> Double? { (a != nil && i < a!.count) ? a![i] : nil }
        let days = (0 ..< min(7, f.daily.weather_code.count)).map { i in
            Report.Day(high: at(f.daily.temperature_2m_max, i), low: at(f.daily.temperature_2m_min, i),
                       type: Self.weatherType(f.daily.weather_code[i]),
                       precip: at(f.daily.precipitation_probability_max, i), uv: at(f.daily.uv_index_max, i),
                       wind: at(f.daily.wind_speed_10m_max, i))
        }
        let hours = f.hourly.weather_code.count >= 24
            ? (0 ..< 24).map { (Self.weatherType(f.hourly.weather_code[$0]), f.hourly.temperature_2m[$0] ?? 0) } : []
        return Report(temperature: f.current.temperature_2m, feelsLike: f.current.apparent_temperature,
                      type: Self.weatherType(f.current.weather_code), phrase: Self.phrase(f.current.weather_code),
                      windSpeed: f.current.wind_speed_10m, windDirection: f.current.wind_direction_10m,
                      utcOffset: f.utc_offset_seconds, days: days, hours: hours, source: "Open-Meteo")
    }

    /// Open-Meteo's WMO codes to PebbleOS's WeatherType (weather_type_tuples.def).
    static func weatherType(_ wmo: Int?) -> UInt8 {
        switch wmo ?? -1 {
        case 0, 1: return 7                         // Sun
        case 2: return 0                            // PartlyCloudy
        case 3, 45, 48: return 1                    // CloudyDay
        case 51, 53, 55, 56, 57, 61, 63, 80, 81: return 3 // LightRain
        case 65, 82, 95, 96, 99: return 4           // HeavyRain
        case 71, 73, 77, 85: return 2               // LightSnow
        case 75, 86: return 5                       // HeavySnow
        case 66, 67: return 8                       // RainAndSnow
        case -1: return 255
        default: return 6                           // Generic
        }
    }

    static func phrase(_ wmo: Int) -> String {
        switch wmo {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51, 53, 55: return "Drizzle"
        case 56, 57, 66, 67: return "Freezing rain"
        case 61, 80: return "Light rain"
        case 63, 81: return "Rain"
        case 65, 82: return "Heavy rain"
        case 71, 85: return "Light snow"
        case 73: return "Snow"
        case 75, 86: return "Heavy snow"
        case 77: return "Snow grains"
        case 95: return "Thunderstorm"
        case 96, 99: return "Hailstorm"
        default: return "Weather"
        }
    }

    // MARK: Record (all little-endian)

    private func write(_ r: Report, name: String, lat: Double, lon: Double) {
        func t16(_ v: Double?) -> Int16 { v.map { Int16(clamping: Int($0.rounded())) } ?? Int16.max }
        let today = r.days.first, tomorrow = r.days.count > 1 ? r.days[1] : nil
        var d = Data()
        d.append(4)                                             // version
        d.appendLE(t16(r.temperature))                          // current_temp
        d.append(r.type)                                        // current_weather_type
        d.appendLE(t16(today?.high))
        d.appendLE(t16(today?.low))
        d.append(tomorrow?.type ?? 255)
        d.appendLE(t16(tomorrow?.high))
        d.appendLE(t16(tomorrow?.low))
        d.appendLE(Int32(Date().timeIntervalSince1970))         // last_update_time_utc
        d.append(1)                                             // is_current_location
        d.append(1)                                             // minor_version
        d.appendLE(t16(r.feelsLike))                            // today_feels_like_temp
        d.appendLE(today?.uv.map { Int16(clamping: Int(($0 * 10).rounded())) } ?? -1)
        d.appendLE(today?.precip.map { Int16(clamping: Int($0.rounded())) } ?? -1)
        d.appendLE(UInt16(clamping: Int((r.windSpeed ?? 0).rounded())))
        d.appendLE(r.windDirection.map { UInt16(Int($0.rounded()) % 360) } ?? 0xFFFF)
        d.appendLE(Int16(clamping: Int((lat * 100).rounded())))
        d.appendLE(Int16(clamping: Int((lon * 100).rounded())))
        let days = min(7, r.days.count)
        d.append(UInt8(days))                                   // num_daily
        for i in 0 ..< 7 {
            if i < days {
                d.appendLE(t16(r.days[i].high))
                d.appendLE(t16(r.days[i].low))
                d.append(r.days[i].type)
            } else {
                d.appendLE(Int16.max); d.appendLE(Int16.max); d.append(255)
            }
        }
        let hours = r.hours.count >= 24 ? 24 : 0
        d.append(UInt8(hours))                                  // today_hourly_count
        for i in 0 ..< 24 { d.append(i < hours ? r.hours[i].type : 255) }
        for i in 0 ..< 24 {
            let v = i < hours ? r.hours[i].temperature : 0
            d.append(UInt8(bitPattern: Int8(clamping: Int(v.rounded()))))
        }
        // Minor 1: the location's UTC offset and each day's rain chance, wind and UV.
        d.appendLE(Int16(clamping: r.utcOffset / 60))
        for i in 0 ..< 7 {
            let day = i < days ? r.days[i] : nil
            d.append(day?.precip.map { UInt8(clamping: Int($0.rounded())) } ?? 255)
            d.append(day?.wind.map { UInt8(clamping: Int($0.rounded())) } ?? 255)
            d.append(day?.uv.map { UInt8(clamping: Int(($0 * 10).rounded())) } ?? 255)
        }
        // Trailing strings: location name, short phrase.
        var strings = Data()
        for s in [name, r.phrase] {
            let bytes = Data(s.utf8.prefix(40))
            strings.appendLE(UInt16(bytes.count))
            strings.append(bytes)
        }
        d.appendLE(UInt16(strings.count))
        d.append(strings)

        let phone = PebbleEngine.shared.phone
        let key = withUnsafeBytes(of: Self.locationKey.uuid) { Data($0) }
        Notifications.blobInsert(on: phone, db: 5, key: key, value: d)
        // The Weather app lists the locations in its preferences: just this one.
        var prefs = Data([1])
        prefs.append(key)
        Notifications.blobInsert(on: phone, db: 9, key: Data("weatherApp".utf8), value: prefs)
    }
}
