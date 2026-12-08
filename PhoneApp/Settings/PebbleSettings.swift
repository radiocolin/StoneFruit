import Foundation
import Observation
import WatchConnectivity

/// PebbleOS's settings, as the watch app mirrors them (WatchSettings on the watch): the raw
/// value of each named preference. A setting the watch never changed is not stored on it and
/// reads as the firmware's default here. Changes go back to the watch, which applies them at once
/// or, while StoneFruit is closed there, when it next opens.
@MainActor
@Observable
final class PebbleSettings {
    static let shared = PebbleSettings()

    private(set) var values: [String: Data] = [:]
    /// Whether the watch has sent its settings at least once.
    private(set) var loaded = false

    init() {
        if let saved = UserDefaults.standard.dictionary(forKey: "pebbleSettings") as? [String: Data] {
            values = saved
            loaded = true
        }
    }

    /// The snapshot in the watch's application context.
    func update(from context: [String: Any]) {
        guard let settings = context[CompanionKeys.settings] as? [String: Data] else { return }
        values = settings
        loaded = true
        UserDefaults.standard.set(settings, forKey: "pebbleSettings")
    }

    // MARK: Typed access (little-endian, as the firmware stores them)

    func int(_ key: String, default value: Int) -> Int {
        guard let d = values[key], !d.isEmpty else { return value }
        var v = 0
        for (i, b) in d.prefix(4).enumerated() { v |= Int(b) << (8 * i) }
        return v
    }

    func bool(_ key: String, default value: Bool) -> Bool {
        int(key, default: value ? 1 : 0) != 0
    }

    /// Sets an integer, in as many bytes as the watch stores it (or @p width when it has not).
    func set(_ key: String, int v: Int, width: Int = 1) {
        let n = values[key]?.count ?? width
        write(key, Data((0 ..< n).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) }))
    }

    func set(_ key: String, bool v: Bool) {
        set(key, int: v ? 1 : 0)
    }

    func bytes(_ key: String, default value: [UInt8]) -> [UInt8] {
        guard let d = values[key], d.count == value.count else { return value }
        return [UInt8](d)
    }

    func write(_ key: String, _ value: Data) {
        values[key] = value
        UserDefaults.standard.set(values, forKey: "pebbleSettings")
        WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.settingsSet,
                                  CompanionKeys.key: key, CompanionKeys.value: value])
    }
}
