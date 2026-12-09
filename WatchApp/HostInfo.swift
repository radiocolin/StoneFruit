import Foundation

/// What PebbleOS's Settings › System › Information and Certification say of StoneFruit and the
/// watch it runs on, and the watch's Bluetooth address.
@MainActor
enum HostInfo {
    /// "1.0 (38)": the app's version and build.
    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    /// "Apple Watch Series 7, 41mm", or the model identifier for a model not listed here.
    static var device: String {
        let id = modelIdentifier
        return models[id].map { "Apple Watch \($0)" } ?? "Apple Watch (\(id))"
    }

    /// "Watch6,8": the simulator's model when simulated.
    static var modelIdentifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var machine = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.machine", &machine, &size, nil, 0)
        return String(cString: machine)
    }

    /// From Xcode's simulator device profiles, which give each model's identifiers.
    private static let models: [String: String] = {
        var m: [String: String] = [:]
        func add(_ name: String, _ ids: String...) { for id in ids { m[id] = name } }
        add("Series 2, 38mm", "Watch2,3")
        add("Series 2, 42mm", "Watch2,4")
        add("Series 3, 38mm", "Watch3,1", "Watch3,3")
        add("Series 3, 42mm", "Watch3,2", "Watch3,4")
        add("Series 4, 40mm", "Watch4,1", "Watch4,3")
        add("Series 4, 44mm", "Watch4,2", "Watch4,4")
        add("Series 5, 40mm", "Watch5,1", "Watch5,3")
        add("Series 5, 44mm", "Watch5,2", "Watch5,4")
        add("SE, 40mm", "Watch5,9", "Watch5,11")
        add("SE, 44mm", "Watch5,10", "Watch5,12")
        add("Series 6, 40mm", "Watch6,1", "Watch6,3")
        add("Series 6, 44mm", "Watch6,2", "Watch6,4")
        add("Series 7, 41mm", "Watch6,6", "Watch6,8")
        add("Series 7, 45mm", "Watch6,7", "Watch6,9")
        add("SE (2nd generation), 40mm", "Watch6,10", "Watch6,12")
        add("SE (2nd generation), 44mm", "Watch6,11", "Watch6,13")
        add("Series 8, 41mm", "Watch6,14", "Watch6,16")
        add("Series 8, 45mm", "Watch6,15", "Watch6,17")
        add("Ultra", "Watch6,18")
        add("Series 9, 41mm", "Watch7,1", "Watch7,3")
        add("Series 9, 45mm", "Watch7,2", "Watch7,4")
        add("Ultra 2", "Watch7,5")
        add("Series 10, 42mm", "Watch7,8", "Watch7,10")
        add("Series 10, 46mm", "Watch7,9", "Watch7,11")
        add("Ultra 3", "Watch7,12")
        add("SE 3, 40mm", "Watch7,13", "Watch7,15")
        add("SE 3, 44mm", "Watch7,14", "Watch7,16")
        add("Series 11, 42mm", "Watch7,17", "Watch7,19")
        add("Series 11, 46mm", "Watch7,18", "Watch7,20")
        add("Ultra 4", "Watch8,1")
        add("Series 12, 42mm", "Watch8,2", "Watch8,4")
        add("Series 12, 46mm", "Watch8,3", "Watch8,5")
        return m
    }()

    /// A random static Bluetooth address, made once and kept: watchOS doesn't give apps the
    /// watch's own. PebbleOS shows it in Settings › System › Information.
    static var bluetoothAddress: String {
        let file = PebbleEngine.dataDirectory.appendingPathComponent("bluetooth-address")
        if let saved = try? String(contentsOf: file, encoding: .utf8), saved.count == 17 { return saved }
        var octets = (0..<6).map { _ in UInt8.random(in: 0...255) }
        octets[0] |= 0xC0  // A random static address has its top two bits set.
        let address = octets.map { String(format: "%02X", $0) }.joined(separator: ":")
        try? address.write(to: file, atomically: true, encoding: .utf8)
        return address
    }
}
