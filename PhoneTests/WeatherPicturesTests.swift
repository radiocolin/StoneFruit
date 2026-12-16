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
        let choices = Complications.choices(in: BuiltInPlugins.all)
        XCTAssertNil(choices.first { $0.source.hasPrefix("preferences/") })
        let weather = try XCTUnwrap(choices.first { $0.source == "weather/location" })
        XCTAssertTrue(weather.readings.contains { $0.property == "temperature" })
        XCTAssertFalse(weather.readings.contains { $0.property.hasPrefix("hourly_") })
        // Every reading picked to begin with is one a plugin serves.
        for reading in Complications.standard.compactMap({ $0 }) {
            XCTAssertTrue(choices.contains { $0.readings.contains(reading) }, reading.property)
        }
    }
}
