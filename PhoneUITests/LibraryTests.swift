import XCTest

/// My Apps. These remove apps that come with StoneFruit and add them back.
final class LibraryTests: XCTestCase {
    private let app = XCUIApplication()
    private var list: XCUIElement { app.collectionViews.firstMatch }

    /// An app's row: in My Apps, or with an Add button under Included with StoneFruit.
    private func row(_ name: String, removed: Bool) -> XCUIElement {
        let add = NSPredicate(format: "label == 'Add'")
        let rows = list.cells.containing(.staticText, identifier: name)
        return (removed ? rows.containing(add) : rows.matching(NSPredicate(format: "NOT (label CONTAINS 'Add')"))).firstMatch
    }

    /// Scrolls down to a row: a list has only those on the screen.
    private func find(_ row: XCUIElement) -> Bool {
        for _ in 0 ..< 8 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .slow) }
        return row.exists
    }

    private func open() {
        app.launch()
        app.buttons["My Apps"].firstMatch.tap()
        XCTAssertTrue(list.cells.firstMatch.waitForExistence(timeout: 10))
    }

    private func delete(_ name: String) {
        let row = row(name, removed: false)
        XCTAssertTrue(find(row), "\(name) is not in My Apps")
        row.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        delete.tap()
    }

    private func addBack(_ name: String) {
        let removed = row(name, removed: true)
        XCTAssertTrue(find(removed), "\(name) is not under Included with StoneFruit")
        removed.buttons["Add"].firstMatch.tap()
        XCTAssertTrue(removed.waitForNonExistence(timeout: 5), "\(name) was not added back")
    }

    /// Swiping to delete two apps one after the other removes both, without crashing.
    func testSwipeDeleteTwice() throws {
        open()
        let names = ["Almanac", "Chronometrics"]
        names.forEach(delete)
        sleep(3)
        XCTAssertEqual(app.state, .runningForeground, "the app crashed")
        names.forEach(addBack)
    }

    /// An app that comes with StoneFruit, once removed, is listed under Included with StoneFruit
    /// and can be added back.
    func testAddIncludedBack() throws {
        open()
        delete("Home")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "included-with-stonefruit"; shot.lifetime = .keepAlways; add(shot)
        addBack("Home")
        XCTAssertTrue(row("Home", removed: false).waitForExistence(timeout: 5))
    }
}
