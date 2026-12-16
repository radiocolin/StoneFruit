import CoreLocation
import Foundation

/// The name of the place the weather is for. The last one is kept for as long as the device stays
/// around there, since looking one up can take minutes when an Apple Watch can't reach its iPhone.
enum PlaceName {
    private static let key = "weatherPlace"

    static func saved(near location: CLLocation) -> String? {
        guard let d = UserDefaults.standard.dictionary(forKey: key), let name = d["name"] as? String,
              let lat = d["lat"] as? Double, let lon = d["lon"] as? Double,
              location.distance(from: CLLocation(latitude: lat, longitude: lon)) < 1000 else { return nil }
        return name
    }

    @discardableResult
    static func look(up location: CLLocation) async -> String? {
        guard let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first,
              let name = mark.locality ?? mark.name else { return nil }
        UserDefaults.standard.set(["name": name, "lat": location.coordinate.latitude,
                                   "lon": location.coordinate.longitude], forKey: key)
        return name
    }

    /// The saved name, or a new one if it comes within a few seconds.
    static func soon(for location: CLLocation) async -> String? {
        if let name = saved(near: location) { return name }
        Task { await look(up: location) }
        for _ in 0 ..< 20 {
            try? await Task.sleep(for: .milliseconds(200))
            if let name = saved(near: location) { return name }
        }
        return nil
    }
}
