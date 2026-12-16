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
        // A card reads "title, author, hearts".
        let cards = app.scrollViews.firstMatch.buttons.matching(NSPredicate(format: "label CONTAINS ', '"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10))
        let label = cards.firstMatch.label
        sleep(5)
        XCTAssertEqual(cards.firstMatch.label, label, "the list moved without being scrolled")
        cards.firstMatch.tap()
        let title = String(label.prefix(upTo: label.range(of: ", ")!.lowerBound))
        let page = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "\(title)'s page did not open")
        shot("2-app-page")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars[listTitle].waitForExistence(timeout: 5),
                      "Back did not return to the list: other apps were pushed too")
        shot("3-back-to-list")
        // More load as it's scrolled.
        let first = cards.firstMatch
        for _ in 0 ..< 8 { app.swipeUp(velocity: .fast) }
        XCTAssertNotEqual(first.label, label)
        XCTAssertGreaterThan(cards.count, 3, "no more apps loaded")
        shot("4-scrolled")
    }

    /// Every list opens with apps in it, also those StoneFruit has to fetch whole to sort.
    func testListOrders() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Store"].firstMatch.tap()
        let cards = app.scrollViews.firstMatch.buttons.matching(NSPredicate(format: "label CONTAINS ', '"))
        let seeAll = app.buttons.matching(identifier: "See all")
        XCTAssertTrue(seeAll.element(boundBy: 2).waitForExistence(timeout: 15))
        seeAll.element(boundBy: 2).tap()
        XCTAssertTrue(app.navigationBars["All Watchfaces"].waitForExistence(timeout: 5))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10))
        shot("8-all-newest")
        app.navigationBars.buttons.firstMatch.tap()
        let faces = app.buttons["Faces"].firstMatch
        for _ in 0 ..< 6 where !(faces.exists && faces.isHittable) { app.swipeUp() }
        faces.tap()
        XCTAssertTrue(app.navigationBars["Faces"].waitForExistence(timeout: 5))
        let start = Date()
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 60))
        print("STORETIME faces \(Date().timeIntervalSince(start))")
        shot("9-faces-newest")
        app.navigationBars.buttons.firstMatch.tap()
        for _ in 0 ..< 6 where !app.buttons["Apps"].firstMatch.isHittable { app.swipeDown() }
        app.buttons["Apps"].firstMatch.tap()
        let games = app.buttons["Games"].firstMatch
        for _ in 0 ..< 6 where !(games.exists && games.isHittable) { app.swipeUp() }
        games.tap()
        XCTAssertTrue(app.navigationBars["Games"].waitForExistence(timeout: 5))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 30))
        shot("10-games-newest")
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
