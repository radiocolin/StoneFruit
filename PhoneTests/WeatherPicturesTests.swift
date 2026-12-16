import XCTest
@testable import StoneFruit

/// The condition pictures the weather plugin draws, and the complications list it's served with.
final class WeatherPicturesTests: XCTestCase {
    private let codes = ["sun", "partly_cloudy", "cloudy", "light_rain", "heavy_rain", "light_snow", "heavy_snow",
                         "rain_and_snow", "unknown"]

    func testBitmapsFitTheWatch() throws {
        for code in codes {
            for (size, color) in [(26, true), (25, false), (88, true)] {
                let b = try XCTUnwrap(WeatherPictures.bitmap(code, size: size, color: color), code)
                XCTAssertEqual(b.pixels.count, (size + 1) / 2 * size)
                XCTAssertLessThanOrEqual(b.palette.count, 16)
                XCTAssertTrue(b.pixels.allSatisfy { Int($0 >> 4) < b.palette.count && Int($0 & 15) < b.palette.count })
                // The corner is clear and something is drawn.
                XCTAssertEqual(b.palette[Int(b.pixels[0] >> 4)] >> 6, 0, code)
                XCTAssertTrue(b.palette.contains { $0 >> 6 == 3 }, code)
                // An icon is black alone.
                if !color { XCTAssertTrue(b.palette.allSatisfy { $0 & 0x3F == 0 }, code) }
            }
        }
    }

    func testDiscIsTheConditionsColor() throws {
        let b = try XCTUnwrap(WeatherPictures.bitmap("sun", size: 48, color: true))
        XCTAssertTrue(b.palette.contains(0b11_11_10_00), "orange")
        XCTAssertTrue(b.palette.contains(0xFF), "white")
    }

    func testSizeAsked() {
        XCTAssertNil(WeatherPictures.size(in: [:]))
        XCTAssertNil(WeatherPictures.size(in: ["iconPixelSize": ["w": 0, "h": 10]]))
        XCTAssertEqual(WeatherPictures.size(in: ["iconPixelSize": ["w": 48, "h": 40]]), 40)
        XCTAssertEqual(WeatherPictures.size(in: ["iconPixelSize": ["w": 4000, "h": 4000]]), 200)
    }

    @MainActor
    func testComplications() throws {
        let instances = try XCTUnwrap(Complications.answer(for: [nil] + Complications.standard)["instances"] as? [[String: Any]])
        // Empty slots are left out, and the others keep their place as their id.
        XCTAssertEqual(instances.map { $0["instanceId"] as? String }, ["1", "2", "3", "4"])
        // Everything to pick, and what's picked to begin with, is something a plugin serves.
        let offered = Complications.commonGroups.flatMap(\.choices).map(\.reading)
        for reading in offered {
            XCTAssertTrue(BuiltInPlugins.all.contains {
                ($0.declaration(reading.category, reading.item)?["properties"] as? [String: [String]])?[reading.property] != nil
            }, reading.property)
        }
        for reading in Complications.standard.compactMap({ $0 }) {
            XCTAssertTrue(offered.contains { $0.isSame(as: reading) }, reading.property)
        }
    }

    /// The next event is the first with a time, and a device is found wherever it's listed.
    @MainActor
    func testComplicationInstances() {
        func event(allDay: Bool) -> [String: Any] { ["properties": ["all_day": ["boolean": ["value": allDay]]]] }
        let next = Complications.Reading(category: "calendar", item: "event", property: "name")
        XCTAssertEqual(Complications.index(of: next, in: [event(allDay: true), event(allDay: false)]), 1)
        XCTAssertEqual(Complications.index(of: next, in: [event(allDay: true)]), 0)
        let door = Complications.Reading(category: "home", item: "device", property: "locked", instance: "b")
        XCTAssertEqual(Complications.index(of: door, in: [["instanceId": "a"], ["instanceId": "b"]]), 1)
        XCTAssertEqual(Complications.index(of: door, in: [["instanceId": "a"]]), Int.max)
    }
}
