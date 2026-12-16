import CoreLocation
import Foundation

/// For AppleWeather.swift, where WeatherKit's own WeatherService hides this one.
typealias WeatherReport = WeatherService.Report
var weatherInFahrenheit: Bool { Locale.current.measurementSystem == .us }

/// Fills PebbleOS's weather database for its Weather app and weather-aware watchfaces, as the
/// Pebble mobile app does: the watch's location and a forecast from Apple Weather (WeatherKit),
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

    private(set) var lastSummary: String? {
        didSet {
            #if DEBUG
            print("weather: \(lastSummary ?? "")")
            #endif
        }
    }

    var enabled: Bool {
        UserDefaults.standard.object(forKey: "weatherEnabled") as? Bool ?? true
    }

    var pinsEnabled: Bool {
        UserDefaults.standard.object(forKey: WatchAppKeys.weatherPins) as? Bool ?? true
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

    /// What the record needs, in the user's units (°F and mph in the US,
    /// else °C and km/h).
    struct Report {
        struct Day {
            var high, low: Double?; var type: UInt8; var precip, uv, wind: Double?
            var sunrise, sunset: Date?
            var day, night: Phase
        }
        /// A day's or a night's weather, for its timeline pin.
        struct Phase { var type: UInt8; var text: String }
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
            lastSummary = "Weather: \(error.localizedDescription)"
            return
        }
        lastUpdate = Date()
        let known = PlaceName.saved(near: location)
        show(report, name: known ?? "Here", lat: lat, lon: lon)
        guard known == nil else { return }
        // Looking up the name can take minutes when the iPhone is out of reach: don't wait for it.
        Task {
            let updated = lastUpdate
            guard let name = await PlaceName.look(up: location), updated == lastUpdate else { return }
            show(report, name: name, lat: lat, lon: lon)
        }
    }

    private func show(_ report: Report, name: String, lat: Double, lon: Double) {
        // Turned off in the meantime.
        guard enabled else { return }
        write(report, name: name, lat: lat, lon: lon)
        pin(report, name: name)
        lastSummary = "\(name): \(Int(report.temperature.rounded()))°, \(report.phrase)"
    }

    /// Weather or Weather on timeline was turned on or off.
    func settingsChanged() {
        if !enabled || !pinsEnabled { unpin() }
        if !enabled {
            Notifications.blobDelete(on: PebbleEngine.shared.phone, db: 5, key: Notifications.uuidKey(Self.locationKey))
        }
        lastUpdate = .distantPast
        refresh()
    }

    // MARK: Timeline

    /// Each day's sunrise and sunset pins: today's, tomorrow's and the next day's, replaced as the
    /// days go by.
    private static let pinDays = 3

    private static func pinID(_ day: Int, sunset: Bool) -> UUID {
        UUID(uuidString: "5f0e5d3c-0000-4000-8000-57046e3a7f\(day)\(sunset ? 1 : 0)")!
    }

    /// Sunrise and sunset on the timeline, with the weather of the day or night they begin, as the
    /// Pebble app has them.
    private func pin(_ r: Report, name: String) {
        let phone = PebbleEngine.shared.phone
        guard pinsEnabled else { return unpin() }
        func degrees(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))°" } ?? "-" }
        for i in 0 ..< Self.pinDays {
            let day = i < r.days.count ? r.days[i] : nil
            for sunset in [false, true] {
                let id = Self.pinID(i, sunset: sunset)
                // Near the poles the sun may not rise or set.
                guard let day, let time = sunset ? day.sunset : day.sunrise else {
                    Notifications.unpin(on: phone, id: id)
                    continue
                }
                let phase = sunset ? day.night : day.day
                Notifications.weatherPin(on: phone, id: id, sunset: sunset, time: time, location: name,
                                         temperatures: "\(degrees(day.high))/\(degrees(day.low))",
                                         body: phase.text, type: phase.type)
            }
        }
    }

    private func unpin() {
        for i in 0 ..< Self.pinDays {
            for sunset in [false, true] {
                Notifications.unpin(on: PebbleEngine.shared.phone, id: Self.pinID(i, sunset: sunset))
            }
        }
    }

    static var fahrenheit: Bool { weatherInFahrenheit }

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
