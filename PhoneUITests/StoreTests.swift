import XCTest

/// The store's lists, keeping a screenshot of each.
final class StoreTests: XCTestCase {
    private func shot(_ name: String) {
        sleep(3)
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// One tap on a card in a grid opens that one app, and Back returns to the grid.
    func testGridOpensOneApp() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Store"].firstMatch.tap()
        let seeAll = app.buttons.matching(identifier: "See all").element(boundBy: 1)
        XCTAssertTrue(seeAll.waitForExistence(timeout: 15))
        seeAll.tap()
        let listTitle = app.navigationBars.firstMatch.identifier
        shot("1-faces-see-all")
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'TimeStyle'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        XCTAssertTrue(app.navigationBars["TimeStyle"].waitForExistence(timeout: 10), "the app page did not open")
        shot("2-app-page")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars[listTitle].waitForExistence(timeout: 5),
                      "Back did not return to the list: other apps were pushed too")
        shot("3-back-to-list")
    }

    func testSearchAndApps() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Store"].firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        search.tap()
        search.typeText("weather")
        shot("4-faces-search")
        app.buttons["Apps"].firstMatch.tap()
        shot("5-apps-search")
    }

    /// The Plugins tab lists the store's plugins; an installed plugin is under Plugins in My
    /// Apps, with what it serves.
    func testPlugins() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Store"].firstMatch.tap()
        let plugins = app.buttons["Plugins"].firstMatch
        XCTAssertTrue(plugins.waitForExistence(timeout: 15))
        plugins.tap()
        let listed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'All Plugins'")).firstMatch
        let found = listed.waitForExistence(timeout: 15)
        shot("6-plugins")
        XCTAssertTrue(found, "no plugins listed")
        app.buttons["My Apps"].firstMatch.tap()
        let crypto = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Crypto Prices'")).firstMatch
        guard crypto.waitForExistence(timeout: 5) else { return }  // only if installed
        XCTAssertTrue(app.staticTexts["PLUGINS"].exists || app.staticTexts["Plugins"].exists)
        crypto.tap()
        XCTAssertTrue(app.staticTexts["finance/crypto"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Open on watch"].exists)
        shot("7-plugin-page")
    }
}
