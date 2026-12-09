import XCTest
@testable import StoneFruit

/// What the iPhone does when the watch reports which Pebble it runs and which apps it has.
final class SyncRulesTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    private func decide(_ state: SyncRules.State, _ report: SyncRules.Report,
                        _ context: SyncRules.Context = .init()) -> SyncRules.Decision {
        SyncRules.decide(state, report, context)
    }

    // MARK: First report

    func testFirstReportWaitsForApps() {
        let d = decide(.init(), .init(flashID: "one", apps: nil))
        XCTAssertNil(d.state.flashID, "the Pebble isn't known until it lists its apps")
        XCTAssertEqual(d.actions, [])
        XCTAssertTrue(d.takeSettings)
    }

    func testFirstReportSendsLibraryAppsAndAdoptsTheWatchs() {
        let d = decide(.init(), .init(flashID: "one", apps: [a, b]), .init(library: [b, c]))
        XCTAssertEqual(d.state.flashID, "one")
        XCTAssertEqual(d.state.wanted, [a, b, c])
        XCTAssertEqual(d.actions, [.send([c]), .adopt([a, b])])
    }

    func testFirstReportForgetsOfferedApps() {
        let d = decide(.init(offered: [c]), .init(flashID: "one", apps: [a]), .init(library: [a, c]))
        XCTAssertEqual(d.state.offered, [])
        XCTAssertEqual(d.actions, [.send([c]), .adopt([a])], "sent once, as a library app")
    }

    // MARK: The same Pebble

    func testSamePebbleTakesItsAppsAsTheTruth() {
        let d = decide(.init(flashID: "one", wanted: [a, b]), .init(flashID: "one", apps: [a, c]),
                       .init(pending: [d]))
        XCTAssertEqual(d.state.wanted, [a, c, self.d], "what it has, and what's on its way")
        XCTAssertEqual(d.actions, [.adopt([a, c])])
    }

    func testOfferedAppsGoOnlyIfMissing() {
        let d = decide(.init(flashID: "one", offered: [a, b]), .init(flashID: "one", apps: [a]))
        XCTAssertEqual(d.actions, [.adopt([a]), .send([b])])
        XCTAssertEqual(d.state.offered, [])
        XCTAssertTrue(d.state.wanted.contains(b))
    }

    func testDeletedAppsAreIgnoredUntilGone() {
        let stale = decide(.init(flashID: "one", deleted: [b]), .init(flashID: "one", apps: [a, b]))
        XCTAssertEqual(stale.apps, [a], "an old report mustn't bring it back")
        XCTAssertEqual(stale.state.deleted, [b])
        XCTAssertEqual(stale.actions, [.adopt([a])])

        let gone = decide(stale.state, .init(flashID: "one", apps: [a]))
        XCTAssertEqual(gone.state.deleted, [], "forgotten once the watch says it's gone")
    }

    // MARK: A new Pebble

    func testNewPebbleIsOfferedTheBackupOnce() {
        let state = SyncRules.State(flashID: "old", wanted: [a])
        let report = SyncRules.Report(flashID: "new", fresh: true, apps: [])
        let first = decide(state, report, .init(hasBackup: true))
        XCTAssertEqual(first.actions, [.offerRestore])
        XCTAssertFalse(first.takeSettings, "its settings mustn't replace those it may get back")
        XCTAssertEqual(first.state.flashID, "old")

        let again = decide(first.state, report, .init(hasBackup: true))
        XCTAssertEqual(again.actions, [], "offered once")
        XCTAssertFalse(again.takeSettings)
    }

    func testRestoredPebbleGetsWhatsNewer() {
        // Restored from an older backup: a Pebble the iPhone hasn't seen, not fresh.
        let state = SyncRules.State(flashID: "old", wanted: [a, b, c])
        let d = decide(state, .init(flashID: "restored", apps: [a]))
        XCTAssertEqual(d.state.flashID, "restored")
        XCTAssertEqual(d.actions, [.newPebble, .putBack([b, c]), .adopt([a])])
        XCTAssertFalse(d.state.catchingUp)
    }

    func testNewPebbleWithoutBackupIsToldAndFilledIn() {
        let state = SyncRules.State(flashID: "old", wanted: [a, b])
        let d = decide(state, .init(flashID: "new", fresh: true, apps: [a]))
        XCTAssertEqual(d.actions, [.noRestore, .newPebble, .putBack([b]), .adopt([a])])
        XCTAssertTrue(d.takeSettings)
    }

    func testResetPebbleIsNotOfferedTheBackup() {
        let state = SyncRules.State(flashID: "old", wanted: [a])
        let d = decide(state, .init(flashID: "new", fresh: true, reset: true, apps: []), .init(hasBackup: true))
        XCTAssertEqual(d.actions, [.noRestore, .newPebble, .putBack([a]), .adopt([])])
    }

    func testNewPebbleWaitsForItsAppsBeforePuttingBack() {
        let state = SyncRules.State(flashID: "old", wanted: [a, b])
        let first = decide(state, .init(flashID: "new", apps: nil))
        XCTAssertEqual(first.actions, [.newPebble])
        XCTAssertTrue(first.state.catchingUp)

        let then = decide(first.state, .init(flashID: "new", apps: [a]))
        XCTAssertEqual(then.actions, [.putBack([b]), .adopt([a])])
        XCTAssertFalse(then.state.catchingUp)
        XCTAssertEqual(then.state.wanted, [a, b], "kept: the missing ones are on their way")
    }
}
