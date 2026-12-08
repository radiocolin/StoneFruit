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
}
