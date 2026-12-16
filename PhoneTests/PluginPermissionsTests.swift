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

    /// An app reads what it doesn't declare only if it can't send it anywhere, then or later.
    func testUndeclaredReadsStayOnThePhone() {
        func app(_ permissions: [String]?, configurable: Bool = false) -> PebbleApp {
            var a = PebbleApp(uuid: UUID(), name: "Test", author: "", isWatchface: true, configurable: configurable,
                              hasJS: true, messageKeys: [:])
            a.permissions = permissions
            return a
        }
        var offline = app(nil)
        XCTAssertTrue(AppNetwork.close(for: offline))
        XCTAssertFalse(AppNetwork.open(for: offline))
        XCTAssertTrue(AppNetwork.close(for: offline), "reads again")
        offline.permissions = ["Internet: example.com"]
        XCTAssertTrue(AppNetwork.open(for: offline), "an update declares it")
        XCTAssertFalse(AppNetwork.close(for: offline))

        let online = app(["Location"])
        XCTAssertTrue(AppNetwork.open(for: online))
        XCTAssertFalse(AppNetwork.close(for: online), "it has used the network")
        XCTAssertFalse(AppNetwork.close(for: app(["Internet"])))
        XCTAssertFalse(AppNetwork.close(for: app(nil, configurable: true)), "settings pages have the web")
        [offline, online].forEach { AppNetwork.forget($0.uuid) }
        XCTAssertFalse(AppNetwork.canSend(app(nil)))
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
