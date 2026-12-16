import XCTest
@testable import StoneFruit

/// What an app may ask of plugins, from what its manifest declares.
final class PluginPermissionsTests: XCTestCase {
    private let declared = PluginPermissions.declared(in: ["usesPermissions": [
        "Health",
        ["name": "Location", "reason": "To show the weather"],
        ["name": "Internet", "parameters": ["domains": ["example.com", "api.test.org"]]],
    ] as [Any]])

    func testDeclared() {
        XCTAssertEqual(declared, ["Health", "Location", "Internet: example.com, api.test.org"])
        XCTAssertEqual(PluginPermissions.declared(in: [:]), [])
    }

    func testCovers() {
        XCTAssertTrue(PluginPermissions.covers(declared, "Location"))
        XCTAssertTrue(PluginPermissions.covers(declared, "Internet/example.com"))
        XCTAssertTrue(PluginPermissions.covers(declared, "Internet/www.example.com"))
        XCTAssertFalse(PluginPermissions.covers(declared, "Internet/badexample.com"))
        XCTAssertFalse(PluginPermissions.covers(declared, "Calendar"))
        XCTAssertFalse(PluginPermissions.covers(declared, ""))
    }

    @MainActor
    func testBuiltInPluginsGuardPersonalData() {
        func missing(_ category: String, _ item: String) -> String? {
            let source = BuiltInPlugins.all.compactMap { $0.declaration(category, item) }.first
            XCTAssertNotNil(source, "\(category)/\(item)")
            return PluginPermissions.missing(for: source ?? [:], declared: [])
        }
        XCTAssertEqual(missing("weather", "location"), "Location")
        XCTAssertEqual(missing("preferences", "weather_location"), "Location")
        XCTAssertEqual(missing("calendar", "event"), "Calendar")
        XCTAssertEqual(missing("music", "track"), "ReadMusic")
        XCTAssertEqual(missing("watch", "app"), "ReadApps")
        XCTAssertEqual(missing("home", "device"), "HomeControl")
        XCTAssertNil(missing("preferences", "units"))
        XCTAssertNil(missing("phone", "phone_state"))
        for action in BuiltInPlugins.all.flatMap(\.actions) {
            XCTAssertNotNil(PluginPermissions.missing(for: action, declared: []), "\(action["name"] ?? "")")
        }
    }
}
