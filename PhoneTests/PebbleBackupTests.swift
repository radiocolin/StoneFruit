import XCTest
@testable import StoneFruit

final class PebbleBackupTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// A flash like a real one: mostly erased, some data.
    private func flash(size: Int = 4 * 1024 * 1024) -> Data {
        var data = Data(repeating: 0xFF, count: size)
        for i in stride(from: 0, to: size, by: 4099) { data[i] = UInt8(truncatingIfNeeded: i / 7) }
        return data
    }

    func testRoundTrip() throws {
        let scripts = dir.appendingPathComponent("scripts")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        try Data("console.log(1)".utf8).write(to: scripts.appendingPathComponent("app.json"))
        let original = flash()
        let info = PebbleBackup.Info(flashID: "abc", date: Date(timeIntervalSince1970: 1_800_000_000), made: "1.0 (7)")

        let archive = try original.withUnsafeBytes { try PebbleBackup.make(flash: $0, scripts: scripts, info: info) }
        XCTAssertLessThan(archive.count, original.count / 10, "an erased flash compresses well")
        XCTAssertEqual(PebbleBackup.info(of: archive), info)

        let flashOut = dir.appendingPathComponent("flash.bin")
        let scriptsOut = dir.appendingPathComponent("restored")
        try PebbleBackup.restore(archive, flash: flashOut, scripts: scriptsOut)
        XCTAssertEqual(try Data(contentsOf: flashOut), original)
        XCTAssertEqual(try String(contentsOf: scriptsOut.appendingPathComponent("app.json"), encoding: .utf8),
                       "console.log(1)")
    }

    func testRestoreReplacesAnExistingFlash() throws {
        let flashOut = dir.appendingPathComponent("flash.bin")
        try Data([1, 2, 3]).write(to: flashOut)
        let original = flash(size: 64 * 1024)
        let archive = try original.withUnsafeBytes {
            try PebbleBackup.make(flash: $0, scripts: dir.appendingPathComponent("none"),
                                  info: .init(flashID: "x", date: Date(), made: "1.0 (1)"))
        }
        try PebbleBackup.restore(archive, flash: flashOut, scripts: dir.appendingPathComponent("s"))
        XCTAssertEqual(try Data(contentsOf: flashOut), original)
    }

    func testCorruptArchivesAreRefusedAndLeaveTheFlash() throws {
        let flashOut = dir.appendingPathComponent("flash.bin")
        try Data([1, 2, 3]).write(to: flashOut)
        let archive = try flash(size: 64 * 1024).withUnsafeBytes {
            try PebbleBackup.make(flash: $0, scripts: dir.appendingPathComponent("none"),
                                  info: .init(flashID: "x", date: Date(), made: "1.0 (1)"))
        }
        XCTAssertThrowsError(try PebbleBackup.restore(Data("nonsense".utf8), flash: flashOut, scripts: dir))
        XCTAssertThrowsError(try PebbleBackup.restore(archive.prefix(archive.count / 2), flash: flashOut, scripts: dir))
        XCTAssertEqual(try Data(contentsOf: flashOut), Data([1, 2, 3]), "untouched until a whole flash is read")
        XCTAssertNil(PebbleBackup.info(of: Data("nonsense".utf8)))
    }

    func testVersions() {
        XCTAssertTrue(PebbleBackup.canRestore(made: "1.0 (5)", here: "1.0 (5)"))
        XCTAssertTrue(PebbleBackup.canRestore(made: "1.0 (4)", here: "1.0 (5)"))
        XCTAssertTrue(PebbleBackup.canRestore(made: "1.0 (9)", here: "1.1 (2)"))
        XCTAssertFalse(PebbleBackup.canRestore(made: "1.0 (6)", here: "1.0 (5)"))
        XCTAssertFalse(PebbleBackup.canRestore(made: "1.2 (1)", here: "1.1 (40)"))
        XCTAssertTrue(PebbleBackup.canRestore(made: "1.0", here: "1.0 (1)"))
    }
}
