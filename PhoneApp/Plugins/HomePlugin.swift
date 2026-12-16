import Foundation
import HomeKit

/// The Home plugin: the accessories and scenes of your homes in the Home app, to show and
/// control from Pebble apps. It is StoneFruit's own, not one of Pebble's.
@MainActor
final class HomePlugin: NSObject, HMHomeManagerDelegate {
    static let shared = HomePlugin()
    static let uuid = "00000000-0000-0000-0002-000000000001"
    /// The Home watchapp that comes with StoneFruit.
    static let watchappUUID = UUID(uuidString: "5F0E5D3C-7A1B-4E8E-9B0A-0000686F6D65")!
    static let enabledKey = "homeEnabled"
    /// What an app must declare to see or control the home.
    static let permission = "HomeControl"

    private var manager: HMHomeManager?
    private var loaded = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    static var info: PluginInfo {
        let text = ["shortText", "longText"]
        return PluginInfo(
            uuid: uuid, name: "Home", description: "The accessories and scenes in your Home app.",
            sources: [
                ["category": "home", "items": ["device"], "supportsMultiple": true, "suggestedRefreshIntervalSec": 60, "callerPermissions": [permission],
                 "properties": ["name": text, "room": ["shortText"], "home": ["shortText"], "type": ["shortText"],
                                "on": ["boolean", "shortText"], "brightness": ["numericValue", "shortText"],
                                "locked": ["boolean", "shortText"], "temperature": ["numericValue", "shortText"],
                                "reachable": ["boolean"]]],
                ["category": "home", "items": ["scene"], "supportsMultiple": true, "suggestedRefreshIntervalSec": 3600, "callerPermissions": [permission],
                 "properties": ["name": text, "home": ["shortText"]]],
            ],
            actions: [
                action("set_on", "Turn an accessory on or off.", ["id": "string", "on": "boolean"],
                       targets: ["home/device/on"]),
                action("set_brightness", "Set a light's brightness, 0 to 100.", ["id": "string", "brightness": "number"],
                       targets: ["home/device/brightness"]),
                action("set_locked", "Lock or unlock a lock.", ["id": "string", "locked": "boolean"],
                       targets: ["home/device/locked"]),
                action("run_scene", "Run a scene.", ["id": "string"], targets: ["home/scene"]),
            ],
            app: nil, script: nil)
    }

    private static func action(_ name: String, _ description: String, _ args: [String: String],
                               targets: [String]) -> [String: Any] {
        let properties = args.mapValues { ["type": $0] as [String: Any] }
        return ["name": name, "description": description, "targets": targets, "callerPermissions": [permission],
                "parameters": ["type": "object", "properties": properties, "required": Array(args.keys),
                               "additionalProperties": false]]
    }

    // MARK: Setting

    /// Turns the plugin on, asking for access to Home. Returns whether it is on.
    func enable() async -> Bool {
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
        await ready()
        let on = manager?.authorizationStatus.contains(.authorized) ?? false
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        return on
    }

    func disable() {
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        manager = nil
        loaded = false
    }

    /// Waits for the Home app's data, at most a few seconds.
    private func ready() async {
        if manager == nil {
            let m = HMHomeManager()
            m.delegate = self
            manager = m
        }
        guard !loaded else { return }
        await withCheckedContinuation { c in
            waiting.append(c)
            Task {
                try? await Task.sleep(for: .seconds(5))
                self.finishWaiting()
            }
        }
    }

    private func finishWaiting() {
        let w = waiting
        waiting.removeAll()
        w.forEach { $0.resume() }
    }

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        Task { @MainActor in
            self.loaded = true
            self.finishWaiting()
            PluginHost.shared.refresh(plugin: Self.uuid, keys: ["home/device", "home/scene"])
        }
    }

    nonisolated func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        Task { @MainActor in self.finishWaiting() }
    }

    // MARK: Requests

    func handle(kind: String, request: [String: Any]) async -> [String: Any] {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "homeDemo") { return DemoHome.shared.handle(kind: kind, request: request) }
        #endif
        guard isEnabled else {
            let message = "Turn on Home in StoneFruit's Watch tab"
            return kind == "action" ? ["ok": false, "code": "PERMISSION_DENIED", "message": message]
                : ["error": ["code": "PERMISSION_DENIED", "message": message]]
        }
        await ready()
        let homes = manager?.homes ?? []
        if kind == "action" { return await perform(request, homes: homes) }
        if request["item"] as? String == "scene" {
            let scenes = homes.flatMap { home in home.actionSets.map { (home, $0) } }
            return ["instances": scenes.map { home, scene in
                ["instanceId": scene.uniqueIdentifier.uuidString,
                 "properties": ["name": BuiltInPlugins.texts(scene.name), "home": BuiltInPlugins.short(home.name)]]
            }]
        }
        var instances: [[String: Any]] = []
        for home in homes {
            for accessory in home.accessories {
                instances.append(["instanceId": accessory.uniqueIdentifier.uuidString,
                                  "properties": await properties(of: accessory, in: home)])
            }
        }
        return ["instances": instances]
    }

    private func properties(of accessory: HMAccessory, in home: HMHome) async -> [String: Any] {
        var p: [String: Any] = ["name": BuiltInPlugins.texts(accessory.name),
                                "home": BuiltInPlugins.short(home.name),
                                "type": BuiltInPlugins.short(accessory.category.localizedDescription),
                                "reachable": ["boolean": ["value": accessory.isReachable]]]
        if let room = accessory.room?.name { p["room"] = BuiltInPlugins.short(room) }
        if let c = characteristic(accessory, HMCharacteristicTypePowerState), let on = await value(c) as? Bool {
            p["on"] = BuiltInPlugins.flag(on)
        }
        if let c = characteristic(accessory, HMCharacteristicTypeBrightness), let v = await value(c) as? NSNumber {
            p["brightness"] = BuiltInPlugins.number(v.doubleValue, "%", "\(v.intValue)%", min: 0, max: 100)
        }
        if let c = characteristic(accessory, HMCharacteristicTypeCurrentLockMechanismState),
           let v = await value(c) as? NSNumber, v.intValue <= 1 {
            p["locked"] = BuiltInPlugins.flag(v.intValue == 1, "Locked", "Unlocked")
        }
        if let c = characteristic(accessory, HMCharacteristicTypeCurrentTemperature), let v = await value(c) as? NSNumber {
            let measurement = Measurement(value: v.doubleValue, unit: UnitTemperature.celsius)
            let shown = measurement.formatted(.measurement(width: .narrow, numberFormatStyle: .number.precision(.fractionLength(0))))
            p["temperature"] = BuiltInPlugins.number(v.doubleValue, "°C", shown)
        }
        return p
    }

    private func characteristic(_ accessory: HMAccessory, _ type: String) -> HMCharacteristic? {
        accessory.services.lazy.flatMap(\.characteristics).first { $0.characteristicType == type }
    }

    /// A characteristic's value, read from the accessory when it answers soon, else as last known.
    private func value(_ c: HMCharacteristic) async -> Any? {
        guard c.service?.accessory?.isReachable == true, c.properties.contains(HMCharacteristicPropertyReadable) else {
            return c.value
        }
        try? await c.readValue()
        return c.value
    }

    private func perform(_ request: [String: Any], homes: [HMHome]) async -> [String: Any] {
        let args = request["args"] as? [String: Any] ?? [:]
        guard let id = (args["id"] ?? args["instanceId"]) as? String, let uuid = UUID(uuidString: id) else {
            return ["ok": false, "code": "INVALID_ARGS", "message": "Needs an id"]
        }
        let name = request["action"] as? String
        if name == "run_scene" {
            for home in homes {
                if let scene = home.actionSets.first(where: { $0.uniqueIdentifier == uuid }) {
                    do {
                        try await home.executeActionSet(scene)
                        return ["ok": true, "text": "Ran \(scene.name)", "refreshed": []]
                    } catch {
                        return ["ok": false, "code": "FAILED", "message": error.localizedDescription]
                    }
                }
            }
            return ["ok": false, "code": "NOT_FOUND", "message": "No such scene"]
        }
        guard let accessory = homes.lazy.flatMap(\.accessories).first(where: { $0.uniqueIdentifier == uuid }) else {
            return ["ok": false, "code": "NOT_FOUND", "message": "No such accessory"]
        }
        let type: String, value: Any, text: String
        switch name {
        case "set_on":
            let on = args["on"] as? Bool ?? true
            (type, value, text) = (HMCharacteristicTypePowerState, on, "\(accessory.name) \(on ? "on" : "off")")
        case "set_brightness":
            let b = Int(max(0, min(100, (args["brightness"] as? NSNumber)?.doubleValue ?? 100)))
            (type, value, text) = (HMCharacteristicTypeBrightness, b, "\(accessory.name) \(b)%")
        case "set_locked":
            let locked = args["locked"] as? Bool ?? true
            (type, value, text) = (HMCharacteristicTypeTargetLockMechanismState, locked ? 1 : 0,
                                   "\(accessory.name) \(locked ? "locked" : "unlocked")")
        default:
            return ["ok": false, "code": "INVALID_REQUEST", "message": "Unknown action"]
        }
        guard let c = characteristic(accessory, type) else {
            return ["ok": false, "code": "NOT_SUPPORTED", "message": "\(accessory.name) can't do that"]
        }
        do {
            try await c.writeValue(value)
        } catch {
            return ["ok": false, "code": "FAILED", "message": error.localizedDescription]
        }
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            PluginHost.shared.refresh(plugin: Self.uuid, keys: ["home/device"])
        }
        return ["ok": true, "text": text, "refreshed": []]
    }
}

#if DEBUG
/// A made-up home for the simulator, which has no accessories: launch with `-homeDemo YES`.
@MainActor
final class DemoHome {
    static let shared = DemoHome()

    struct Device {
        let id: String, name: String, room: String
        var on: Bool?, brightness: Double?, locked: Bool?, temperature: Double?, reachable = true
    }

    private var devices: [Device] = [
        Device(id: "d1", name: "Ceiling Light", room: "Living Room", on: true, brightness: 70),
        Device(id: "d2", name: "Floor Lamp", room: "Living Room", on: false, brightness: 40),
        Device(id: "d3", name: "TV", room: "Living Room", on: false),
        Device(id: "d4", name: "Front Door", room: "Entry", locked: true),
        Device(id: "d5", name: "Porch Light", room: "Entry", on: true),
        Device(id: "d6", name: "Thermostat", room: "Hallway", temperature: 21),
        Device(id: "d7", name: "Bedside Lamp", room: "Bedroom", on: false, brightness: 30),
        Device(id: "d8", name: "Fan", room: "Bedroom", on: false, reachable: false),
    ]
    private let scenes = [("s1", "Good Morning"), ("s2", "Movie Night"), ("s3", "Leave Home")]

    func handle(kind: String, request: [String: Any]) -> [String: Any] {
        if kind == "action" { return perform(request) }
        if request["item"] as? String == "scene" {
            return ["instances": scenes.map { ["instanceId": $0.0, "properties": ["name": BuiltInPlugins.texts($0.1), "home": BuiltInPlugins.short("Home")]] }]
        }
        return ["instances": devices.map { d -> [String: Any] in
            var p: [String: Any] = ["name": BuiltInPlugins.texts(d.name), "room": BuiltInPlugins.short(d.room),
                                    "home": BuiltInPlugins.short("Home"), "reachable": ["boolean": ["value": d.reachable]]]
            if let on = d.on { p["on"] = BuiltInPlugins.flag(on) }
            if let b = d.brightness { p["brightness"] = BuiltInPlugins.number(b, "%", "\(Int(b))%", min: 0, max: 100) }
            if let l = d.locked { p["locked"] = BuiltInPlugins.flag(l, "Locked", "Unlocked") }
            if let t = d.temperature { p["temperature"] = BuiltInPlugins.number(t, "°C", "\(Int(t))°") }
            return ["instanceId": d.id, "properties": p]
        }]
    }

    private func perform(_ request: [String: Any]) -> [String: Any] {
        let args = request["args"] as? [String: Any] ?? [:]
        let id = args["id"] as? String ?? ""
        if request["action"] as? String == "run_scene", let scene = scenes.first(where: { $0.0 == id }) {
            return ["ok": true, "text": "Ran \(scene.1)", "refreshed": []]
        }
        guard let i = devices.firstIndex(where: { $0.id == id }) else {
            return ["ok": false, "code": "NOT_FOUND", "message": "No such accessory"]
        }
        let text: String
        switch request["action"] as? String {
        case "set_on":
            let on = args["on"] as? Bool ?? true
            devices[i].on = on
            text = "\(devices[i].name) \(on ? "on" : "off")"
        case "set_brightness":
            let b = (args["brightness"] as? NSNumber)?.doubleValue ?? 100
            devices[i].brightness = b
            text = "\(devices[i].name) \(Int(b))%"
        case "set_locked":
            let locked = args["locked"] as? Bool ?? true
            devices[i].locked = locked
            text = "\(devices[i].name) \(locked ? "locked" : "unlocked")"
        default:
            return ["ok": false, "code": "INVALID_REQUEST", "message": "Unknown action"]
        }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            PluginHost.shared.refresh(plugin: HomePlugin.uuid, keys: ["home/device"])
        }
        return ["ok": true, "text": text, "refreshed": []]
    }
}
#endif

