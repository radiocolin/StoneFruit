import XCTest

/// My Apps.
final class LibraryTests: XCTestCase {
    /// Swiping to delete two apps one after the other removes both, without crashing.
    func testSwipeDeleteTwice() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["My Apps"].firstMatch.tap()
        let cells = app.collectionViews.firstMatch.cells
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(cells.count, 3, "needs at least two apps in the library")
        var removed: [String] = []
        for _ in 0 ..< 2 {
            let row = cells.element(boundBy: cells.count - 1)
            removed.append(row.staticTexts.firstMatch.label)
            row.swipeLeft()
            let delete = app.buttons["Delete"].firstMatch
            XCTAssertTrue(delete.waitForExistence(timeout: 3))
            delete.tap()
        }
        sleep(3)
        XCTAssertEqual(app.state, .runningForeground, "the app crashed")
        for label in removed {
            XCTAssertFalse(app.collectionViews.firstMatch.staticTexts[label].exists, "\(label) is still listed")
        }
    }

    /// An app that comes with StoneFruit, once removed, is listed under Included with StoneFruit
    /// and can be added back.
    func testAddIncludedBack() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["My Apps"].firstMatch.tap()
        let list = app.collectionViews.firstMatch
        let home = list.staticTexts["Home"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 10), "Home is not in My Apps")
        list.cells.containing(.staticText, identifier: "Home").firstMatch.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        delete.tap()
        let addButton = list.buttons["Add"].firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout: 5), "no Add under Included with StoneFruit")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "included-with-stonefruit"; shot.lifetime = .keepAlways; add(shot)
        let adds = list.buttons.matching(identifier: "Add").count
        addButton.tap()
        XCTAssertTrue(list.staticTexts["Home"].firstMatch.waitForExistence(timeout: 5), "Home was not added back")
        // Other removed ones may still be listed.
        XCTAssertEqual(list.buttons.matching(identifier: "Add").count, adds - 1)
    }
}
