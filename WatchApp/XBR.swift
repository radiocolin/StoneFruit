import Foundation

/// The screen shader's smoothing (ScreenRenderer.swift, xBR level 1 at strength 1 with four
/// samples a pixel) on the CPU, for pictures drawn ahead of time where there's no GPU to hand,
/// such as the timeline widget's. Keep it in step with scripts/gen-xbr-shader.py's output.
enum XBR {
    private struct C {
        var r: Float, g: Float, b: Float
        static func + (a: C, b: C) -> C { C(r: a.r + b.r, g: a.g + b.g, b: a.b + b.b) }
        static func * (a: C, k: Float) -> C { C(r: a.r * k, g: a.g * k, b: a.b * k) }
    }

    private static func df(_ a: C, _ b: C) -> Float {
        abs(a.r - b.r) * 0.299 + abs(a.g - b.g) * 0.587 + abs(a.b - b.b) * 0.114
    }

    private static func eq(_ a: C, _ b: C) -> Bool {
        abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) < 0.15
    }

    private static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = min(max((x - e0) / (e1 - e0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    // One corner of E, the bottom-right one in this naming.
    private static func corner(_ E: C, _ F: C, _ H: C, _ I: C, _ B: C, _ D: C, _ Cc: C, _ G: C,
                               _ F4: C, _ I4: C, _ H5: C, _ I5: C, _ fp: SIMD2<Float>, _ w: Float, _ res: C) -> C {
        if eq(E, F) || eq(E, H) { return res }
        if !((!eq(F, B) && !eq(H, D)) || (eq(E, I) && !eq(F, I4) && !eq(H, I5)) || eq(E, G) || eq(E, Cc)) { return res }
        let wd1 = df(E, Cc) + df(E, G) + df(I, F4) + df(I, H5) + 4 * df(H, F)
        let wd2 = df(H, D) + df(H, I5) + df(F, I4) + df(F, B) + 4 * df(E, I)
        if wd1 >= wd2 { return res }
        let m = smoothstep(-w, w, fp.x + fp.y - 1.5)
        let to = df(E, F) <= df(E, H) ? F : H
        return res * (1 - m) + to * m
    }

    /// `pixels` (ARGB8888, opaque) smoothed to `scale` times the size.
    static func upscale(_ pixels: [UInt32], width: Int, height: Int, scale: Int) -> [UInt32] {
        let src = pixels.map { p in
            C(r: Float((p >> 16) & 0xFF) / 255, g: Float((p >> 8) & 0xFF) / 255, b: Float(p & 0xFF) / 255)
        }
        func P(_ x: Int, _ y: Int) -> C { src[min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)] }
        let dev = 1 / Float(scale)
        let w = 0.75 * dev
        let offsets: [SIMD2<Float>] = [[0.125, 0.375], [0.375, -0.125], [-0.125, -0.375], [-0.375, 0.125]]
        let ow = width * scale, oh = height * scale
        var out = [UInt32](repeating: 0, count: ow * oh)
        for oy in 0 ..< oh {
            for ox in 0 ..< ow {
                let s0 = SIMD2<Float>((Float(ox) + 0.5) * dev, (Float(oy) + 0.5) * dev)
                var color = C(r: 0, g: 0, b: 0)
                for o in offsets {
                    let s = s0 + o * dev
                    let bx = Int(s.x.rounded(.down)), by = Int(s.y.rounded(.down))
                    let fp = s - SIMD2(Float(bx), Float(by))
                    let c = fp - 0.5
                    func p(_ dx: Int, _ dy: Int) -> C { P(bx + dx, by + dy) }
                    let p00 = p(0, 0)
                    var r = p00
                    r = corner(p00, p(1, 0), p(0, 1), p(1, 1), p(0, -1), p(-1, 0), p(1, -1), p(-1, 1),
                               p(2, 0), p(2, 1), p(0, 2), p(1, 2), fp, w, r)
                    r = corner(p00, p(0, 1), p(-1, 0), p(-1, 1), p(1, 0), p(0, -1), p(1, 1), p(-1, -1),
                               p(0, 2), p(-1, 2), p(-2, 0), p(-2, 1), SIMD2(c.y, -c.x) + 0.5, w, r)
                    r = corner(p00, p(-1, 0), p(0, -1), p(-1, -1), p(0, 1), p(1, 0), p(-1, 1), p(1, -1),
                               p(-2, 0), p(-2, -1), p(0, -2), p(-1, -2), -c + 0.5, w, r)
                    r = corner(p00, p(0, -1), p(1, 0), p(1, -1), p(-1, 0), p(0, 1), p(-1, -1), p(1, 1),
                               p(0, -2), p(1, -2), p(2, 0), p(2, -1), SIMD2(-c.y, c.x) + 0.5, w, r)
                    color = color + r
                }
                color = color * 0.25
                func byte(_ v: Float) -> UInt32 { UInt32(min(max(v * 255 + 0.5, 0), 255)) }
                out[oy * ow + ox] = 0xFF00_0000 | byte(color.r) << 16 | byte(color.g) << 8 | byte(color.b)
            }
        }
        return out
    }
}
