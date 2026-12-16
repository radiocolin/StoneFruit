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
        /// Of several instances, such as the home's devices: the one picked, wherever it's now listed,
        /// and its name.
        var instance: String?
        var label: String?

        var source: String { "\(category)/\(item)" }

        func isSame(as other: Reading?) -> Bool {
            source == other?.source && property == other?.property && instance == other?.instance
        }
    }

    /// Something to pick, with what it says now.
    struct Choice: Identifiable {
        var reading: Reading
        var title: String
        var detail: String?
        var value: String?
        var id: String { "\(reading.source)/\(reading.property)/\(reading.instance ?? "")" }
    }

    struct Group: Identifiable {
        var title: String
        var choices: [Choice]
        var id: String { title }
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

    /// The installed apps that follow the list. Few do, and it does nothing for the others.
    private(set) var users: [PebbleApp] = []
    /// Whether each app does, by its UUID and version.
    @ObservationIgnored private var follows: [String: Bool] = [:]

    func libraryChanged() {
        users = AppLibrary.shared.apps.filter { app in
            guard (app.manifestVersion ?? 0) >= 2, !app.isPluginOnly else { return false }
            let key = "\(app.uuid) \(app.version ?? "")"
            if let known = follows[key] { return known }
            let script = AppLibrary.shared.javascript(for: app.uuid) ?? ""
            let found = script.contains(/["'`]preferences["'`]/) && script.contains(/["'`]complications["'`]/)
            follows[key] = found
            return found
        }
        #if DEBUG
        // For testing the settings without such an app.
        if users.isEmpty, ProcessInfo.processInfo.arguments.contains("-StoneFruitComplications") {
            users = Array(AppLibrary.shared.apps.prefix(1))
        }
        #endif
    }

    /// What a reading says now, as a watchface would have it; nil if there's nothing to say.
    static func value(of r: Reading) async -> String? {
        let instances = await instances(of: r.source)
        let i = index(of: r, in: instances)
        return instances.indices.contains(i) ? shown(instances[i], r.property) : nil
    }

    private typealias Instance = [String: Any]

    private static func instances(of source: String) async -> [Instance] {
        let parts = source.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2, let plugin = PluginHost.shared.provider(of: parts[0], parts[1]) else { return [] }
        let answer = await PluginHost.shared.ask(plugin, kind: "source", request: ["category": parts[0], "item": parts[1]])
        return answer["instances"] as? [Instance] ?? []
    }

    private static func property(_ instance: Instance, _ name: String) -> [String: Any]? {
        (instance["properties"] as? [String: Any])?[name] as? [String: Any]
    }

    private static func shown(_ instance: Instance, _ name: String) -> String? {
        guard let value = property(instance, name) else { return nil }
        func text(_ shape: String) -> String? { (value[shape] as? [String: Any])?["text"] as? String }
        if let text = text("shortText") ?? text("longText") { return text }
        if let number = value["numericValue"] as? [String: Any], let n = (number["value"] as? NSNumber)?.doubleValue {
            return n.formatted(.number.precision(.fractionLength(0 ... 1))) + (number["unit"] as? String ?? "")
        }
        return ((value["boolean"] as? [String: Any])?["value"] as? Bool).map { $0 ? "Yes" : "No" }
    }

    /// Where a reading's instance is now. The next event is the first with a time, or else one that
    /// lasts all day.
    static func index(of r: Reading, in instances: [[String: Any]]) -> Int {
        if r.source == "calendar/event" {
            return instances.firstIndex { (property($0, "all_day")?["boolean"] as? [String: Any])?["value"] as? Bool != true } ?? 0
        }
        guard let id = r.instance else { return r.index }
        return instances.firstIndex { $0["instanceId"] as? String == id } ?? Int.max
    }

    private init() {
        let saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Reading?].self, from: $0) }
        slots = (0 ..< Self.count).map { i in
            guard let saved else { return Self.standard[i] }
            return i < saved.count ? saved[i] : nil
        }
    }

    /// The source's answer, with each reading's instance where it's listed now.
    func answer() async -> [String: Any] {
        var found: [Reading?] = []
        var known: [String: [Instance]] = [:]
        for var reading in slots {
            if let r = reading, r.instance != nil || r.source == "calendar/event" {
                let instances: [Instance]
                if let k = known[r.source] { instances = k } else { instances = await Self.instances(of: r.source) }
                known[r.source] = instances
                let i = Self.index(of: r, in: instances)
                // Gone, such as a device taken out of the home: an empty slot.
                if i == Int.max { reading = nil } else { reading?.index = i }
            }
            found.append(reading)
        }
        var answer = Self.answer(for: found)
        // The next event is another once one ends.
        let ends = (known["calendar/event"] ?? []).compactMap {
            ((Self.property($0, "ends_at")?["timestamp"] as? [String: Any])?["value"] as? NSNumber)?.doubleValue
        }
        if let next = ends.min() { answer["validUntilMs"] = Int64(min(next, Date().timeIntervalSince1970 + 3600) * 1000) }
        return answer
    }

    static func answer(for slots: [Reading?]) -> [String: Any] {
        ["instances": slots.enumerated().compactMap { i, reading -> [String: Any]? in
            guard let r = reading else { return nil }
            return ["instanceId": "\(i)", "properties": [
                "category": BuiltInPlugins.short(r.category), "item": BuiltInPlugins.short(r.item),
                "property": BuiltInPlugins.short(r.property), "index": ["numericValue": ["value": r.index]],
            ]]
        }]
    }

    // MARK: Choices

    /// What's worth a place on a watchface from the iPhone's own plugins, under the names people use.
    private static let common: [(title: String, source: String, properties: [(String, String)])] = [
        ("Weather", "weather/location", [
            ("temperature", "Temperature"), ("feels_like", "Feels like"), ("condition", "Conditions"), ("high", "High"),
            ("low", "Low"), ("precipitation", "Chance of rain"), ("humidity", "Humidity"), ("wind_speed", "Wind"),
            ("uv_index", "UV index"), ("sunrise", "Sunrise"), ("sunset", "Sunset"),
        ]),
        ("Calendar", "calendar/event", [
            ("name", "Next event"), ("starts_at", "Next event time"), ("location", "Next event place"),
        ]),
        ("iPhone", "phone/phone_state", [("battery_level", "iPhone battery")]),
        ("Music", "music/track", [("title", "Song"), ("artist", "Artist"), ("album", "Album")]),
    ]

    /// The iPhone's own, before any values are known.
    static var commonGroups: [Group] { common.map { group($0, nil) } }

    private static func group(_ c: (title: String, source: String, properties: [(String, String)]), _ instances: [Instance]?) -> Group {
        let parts = c.source.split(separator: "/").map(String.init)
        return Group(title: c.title, choices: c.properties.map { name, title in
            let reading = Reading(category: parts[0], item: parts[1], property: name)
            var value: String?
            if let instances {
                let i = index(of: reading, in: instances)
                value = (instances.indices.contains(i) ? shown(instances[i], name) : nil) ?? "–"
            }
            return Choice(reading: reading, title: title, value: value)
        })
    }

    /// Everything to pick, as it comes: the iPhone's own, the home's devices, and installed plugins.
    static func load(_ found: (Group) -> Void) async {
        for c in common { found(group(c, await instances(of: c.source))) }
        let devices = await instances(of: "home/device").compactMap { device -> Choice? in
            // What matters most about it.
            guard let id = device["instanceId"] as? String, let name = shown(device, "name"),
                  let state = ["locked", "temperature", "on"].first(where: { property(device, $0) != nil }) else { return nil }
            return Choice(reading: Reading(category: "home", item: "device", property: state, instance: id, label: name),
                          title: name, detail: shown(device, "room"), value: shown(device, state))
        }
        if !devices.isEmpty { found(Group(title: "Home", choices: devices)) }
        for plugin in PluginHost.shared.plugins where plugin.app != nil {
            let choices = await choices(of: plugin)
            if !choices.isEmpty { found(Group(title: plugin.name, choices: choices)) }
        }
    }

    /// Whatever an installed plugin has a value for now.
    private static func choices(of plugin: PluginInfo) async -> [Choice] {
        var choices: [Choice] = []
        for declaration in plugin.sources {
            guard let category = declaration["category"] as? String, category != "preferences" else { continue }
            let multiple = declaration["supportsMultiple"] as? Bool == true
            for item in declaration["items"] as? [String] ?? [] {
                // Faces ask whoever serves the source, which may be another plugin.
                guard PluginHost.shared.provider(of: category, item)?.uuid == plugin.uuid else { continue }
                for instance in await instances(of: "\(category)/\(item)").prefix(multiple ? 20 : 1) {
                    let name = multiple ? shown(instance, "name") : nil
                    for property in (instance["properties"] as? [String: Any] ?? [:]).keys.sorted() where !(multiple && property == "name") {
                        guard let value = shown(instance, property) else { continue }
                        let label = title(property)
                        choices.append(Choice(
                            reading: Reading(category: category, item: item, property: property,
                                             instance: multiple ? instance["instanceId"] as? String : nil,
                                             label: name.map { "\($0) \(label.lowercased())" } ?? label),
                            title: name ?? label, detail: name == nil ? nil : label, value: value))
                    }
                }
            }
        }
        return choices
    }

    /// "battery_level" as "Battery level".
    private static func title(_ name: String) -> String {
        let words = name.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    static func title(of r: Reading) -> String {
        r.label ?? common.first { $0.source == r.source }?.properties.first { $0.0 == r.property }?.1 ?? title(r.property)
    }

    static func sourceTitle(of r: Reading) -> String {
        common.first { $0.source == r.source }?.title ?? PluginHost.shared.provider(of: r.category, r.item)?.name ?? title(r.category)
    }
}
