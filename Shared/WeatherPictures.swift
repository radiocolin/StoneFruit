import CoreGraphics
import Foundation
import UIKit

/// Pictures of the weather plugin's conditions, in the watch's own format: 4-bit palettized
/// bitmaps. An `image` is a colored disc with the condition on it in white; an `icon` is the
/// condition alone, black on clear.
enum WeatherPictures {
    struct Bitmap {
        let width: Int, height: Int
        /// Up to 16 GColor8 bytes.
        let palette: [UInt8]
        /// Two pixels to a byte, the left one in the high bits; rows end on a whole byte.
        let pixels: [UInt8]

        var shape: [String: Any] {
            ["pixels": Data(pixels).base64EncodedString(), "palette": Data(palette).base64EncodedString(),
             "width": width, "height": height]
        }
    }

    private nonisolated(unsafe) static var cache: [String: Bitmap] = [:]
    private static let lock = NSLock()

    /// The size a subscriber asks for with iconPixelSize, or nil if it wants no pictures.
    static func size(in request: [String: Any]) -> Int? {
        guard let s = request["iconPixelSize"] as? [String: Any],
              let w = (s["w"] as? NSNumber)?.intValue, let h = (s["h"] as? NSNumber)?.intValue, min(w, h) > 0 else { return nil }
        return min(max(min(w, h), 8), 200)
    }

    static func bitmap(_ code: String, size: Int, color: Bool) -> Bitmap? {
        let key = "\(code)|\(size)|\(color)"
        if let hit = lock.withLock({ cache[key] }) { return hit }
        guard let drawn = draw(code, size: size, color: color) else { return nil }
        lock.withLock { cache[key] = drawn }
        return drawn
    }

    private static func symbol(_ code: String) -> String {
        switch code {
        case "sun": return "sun.max.fill"
        case "partly_cloudy": return "cloud.sun.fill"
        case "light_rain": return "cloud.rain.fill"
        case "heavy_rain": return "cloud.heavyrain.fill"
        case "light_snow": return "cloud.snow.fill"
        case "heavy_snow": return "snowflake"
        case "rain_and_snow": return "cloud.sleet.fill"
        default: return "cloud.fill"
        }
    }

    /// The disc's color, one of the watch's 64.
    private static func disc(_ code: String) -> (CGFloat, CGFloat, CGFloat) {
        switch code {
        case "sun", "partly_cloudy": return (1, 2.0 / 3, 0)
        case "light_rain", "heavy_rain", "rain_and_snow": return (0, 1.0 / 3, 1)
        case "light_snow", "heavy_snow": return (0, 2.0 / 3, 1)
        default: return (1.0 / 3, 1.0 / 3, 1.0 / 3)
        }
    }

    private static func draw(_ code: String, size: Int, color: Bool) -> Bitmap? {
        let side = CGFloat(size)
        let configuration = UIImage.SymbolConfiguration(pointSize: side, weight: .semibold)
        guard let glyph = UIImage(systemName: symbol(code), withConfiguration: configuration)?.cgImage,
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        let all = CGRect(x: 0, y: 0, width: side, height: side)
        if color {
            let (r, g, b) = disc(code)
            context.setFillColor(red: r, green: g, blue: b, alpha: 1)
            context.fillEllipse(in: all)
        }
        // The glyph as large as its box lets it be: the whole square, or inside the disc.
        let box = side * (color ? 0.64 : 1)
        let scale = min(box / CGFloat(glyph.width), box / CGFloat(glyph.height))
        let w = CGFloat(glyph.width) * scale, h = CGFloat(glyph.height) * scale
        let frame = CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.draw(glyph, in: frame)
        context.setBlendMode(.sourceIn)
        context.setFillColor(gray: color ? 1 : 0, alpha: 1)
        context.fill(all)
        context.endTransparencyLayer()
        guard let data = context.data else { return nil }
        return encode(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: size * size * 4), size: size)
    }

    /// Premultiplied RGBA to the nearest of the watch's colors, and to the 16 most used of them.
    static func encode(_ rgba: UnsafeBufferPointer<UInt8>, size: Int) -> Bitmap {
        func level(_ v: Int) -> Int { min(3, (v * 3 + 127) / 255) }
        var colors = [UInt8](repeating: 0, count: size * size)
        var uses: [UInt8: Int] = [:]
        for i in 0 ..< size * size {
            let a = Int(rgba[i * 4 + 3]), alpha = level(a)
            var c: UInt8 = 0
            if alpha > 0 {
                let p = (0 ..< 3).map { level(Int(rgba[i * 4 + $0]) * 255 / a) }
                c = UInt8(alpha << 6 | p[0] << 4 | p[1] << 2 | p[2])
            }
            colors[i] = c
            uses[c, default: 0] += 1
        }
        let palette = uses.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(16).map(\.key)
        func distance(_ x: UInt8, _ y: UInt8) -> Int {
            [0, 2, 4, 6].reduce(0) { let d = Int(x >> $1 & 3) - Int(y >> $1 & 3); return $0 + d * d }
        }
        let index = Dictionary(uniqueKeysWithValues: uses.keys.map { c in
            (c, palette.firstIndex(of: c) ?? palette.indices.min { distance(palette[$0], c) < distance(palette[$1], c) }!)
        })
        let stride = (size + 1) / 2
        var pixels = [UInt8](repeating: 0, count: stride * size)
        for y in 0 ..< size {
            for x in 0 ..< size {
                pixels[y * stride + x / 2] |= UInt8(index[colors[y * size + x]]!) << (x % 2 == 0 ? 4 : 0)
            }
        }
        return Bitmap(width: size, height: size, palette: palette, pixels: pixels)
    }
}
