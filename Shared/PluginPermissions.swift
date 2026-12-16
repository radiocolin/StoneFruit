import Foundation

/// The permissions an app declares in its manifest (usesPermissions), which it needs to read
/// plugins' sources and take their actions. StoneFruit allows what an app declares, showing it
/// in My Apps, and refuses what it doesn't.
enum PluginPermissions {
    /// usesPermissions as kept and shown: "Location", "Internet: api.example.com, example.org".
    static func declared(in info: [String: Any]) -> [String] {
        (info["usesPermissions"] as? [Any] ?? []).compactMap { p -> String? in
            if let name = p as? String { return name }
            guard let d = p as? [String: Any], let name = d["name"] as? String else { return nil }
            let domains = (d["parameters"] as? [String: Any])?["domains"] as? [String] ?? []
            return domains.isEmpty ? name : "\(name): \(domains.joined(separator: ", "))"
        }
    }

    /// Whether `declared` covers a permission: "Location", or "Internet/api.example.com".
    static func covers(_ declared: [String], _ permission: String) -> Bool {
        let parts = permission.split(separator: "/", maxSplits: 1).map(String.init)
        guard let name = parts.first else { return false }
        return declared.contains { entry in
            if entry == name { return true }
            guard entry.hasPrefix(name + ": ") else { return false }
            guard parts.count > 1 else { return true }
            // A domain covers its subdomains.
            return entry.dropFirst(name.count + 2).components(separatedBy: ", ")
                .contains { parts[1] == $0 || parts[1].hasSuffix("." + $0) }
        }
    }

    /// The first permission a source or action asks of its callers (callerPermissions) that the
    /// app lacks, or nil if it may go ahead.
    static func missing(for declaration: [String: Any], declared: [String]) -> String? {
        (declaration["callerPermissions"] as? [Any] ?? [])
            .compactMap { $0 as? String ?? ($0 as? [String: Any])?["name"] as? String }
            .first { !covers(declared, $0) }
    }
}
