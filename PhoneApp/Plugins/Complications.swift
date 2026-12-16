import Foundation
import Observation

/// The readings the user wants on watchfaces, best first: what plugins serve as
/// preferences/complications. Faces that follow the list fill their slots from it, in order.
@MainActor
@Observable
final class Complications {
    static let shared = Complications()

    /// One property of one of a source's instances, e.g. the temperature at the first location.
    struct Reading: Codable, Hashable {
        var category: String
        var item: String
        var property: String
        var index = 0

        var source: String { "\(category)/\(item)" }
    }

    static let count = 5
    static let standard: [Reading?] = [
        Reading(category: "weather", item: "location", property: "temperature"),
        Reading(category: "phone", item: "phone_state", property: "battery_level"),
        Reading(category: "calendar", item: "event", property: "starts_at"),
        Reading(category: "weather", item: "location", property: "condition"),
        nil,
    ]
    private static let key = "complications"

    /// Always `count` long; nil is an empty slot.
    var slots: [Reading?] {
        didSet {
            guard slots != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(slots), forKey: Self.key)
            PluginHost.shared.refresh(plugin: BuiltInPlugins.preferences, keys: ["preferences/complications"])
        }
    }

    private init() {
        let saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Reading?].self, from: $0) }
        slots = (0 ..< Self.count).map { i in
            guard let saved else { return Self.standard[i] }
            return i < saved.count ? saved[i] : nil
        }
    }

    /// The source's answer.
    var answer: [String: Any] { Self.answer(for: slots) }

    static func answer(for slots: [Reading?]) -> [String: Any] {
        ["instances": slots.enumerated().compactMap { i, reading -> [String: Any]? in
            guard let r = reading else { return nil }
            return ["instanceId": "\(i)", "properties": [
                "category": BuiltInPlugins.short(r.category), "item": BuiltInPlugins.short(r.item),
                "property": BuiltInPlugins.short(r.property), "index": ["numericValue": ["value": r.index]],
            ]]
        }]
    }

    /// Every reading there is to pick, by source: properties with a value of their own, not series.
    static func choices(in plugins: [PluginInfo]) -> [(source: String, multiple: Bool, readings: [Reading])] {
        var found: [String: (multiple: Bool, readings: Set<Reading>)] = [:]
        for declaration in plugins.flatMap(\.sources) {
            guard let category = declaration["category"] as? String, category != "preferences",
                  let properties = declaration["properties"] as? [String: [String]] else { continue }
            for item in declaration["items"] as? [String] ?? [] {
                let readings = properties.filter { $0.value.contains { !$0.hasPrefix("series.") } }.keys
                    .map { Reading(category: category, item: item, property: $0) }
                guard !readings.isEmpty else { continue }
                let key = "\(category)/\(item)"
                found[key, default: (false, [])].readings.formUnion(readings)
                if declaration["supportsMultiple"] as? Bool == true { found[key]?.multiple = true }
            }
        }
        return found.map { ($0.key, $0.value.multiple, $0.value.readings.sorted { $0.property < $1.property }) }
            .sorted { $0.0 < $1.0 }
    }

    /// "battery_level" as "Battery level".
    static func title(_ name: String) -> String {
        let words = name.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// "weather/location" as "Weather", or "Home: room lights" where the item says more.
    static func sourceTitle(_ source: String) -> String {
        let parts = source.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return title(source) }
        return ["weather/location", "phone/phone_state", "calendar/event", "music/track"].contains(source)
            ? title(parts[0]) : "\(title(parts[0])): \(parts[1].replacingOccurrences(of: "_", with: " "))"
    }
}
