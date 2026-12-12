import CoreGraphics
import Foundation
import ImageIO
import PebbleOS
import UniformTypeIdentifiers
import WidgetKit

/// Has PebbleOS draw Timeline Quick View for the coming hours, for the timeline widget: the next
/// event's bar at every moment it changes. In the hour before an event that's each minute ("In 5
/// minutes"); otherwise each five minutes, and as events start and end. Drawn as the screen is:
/// smoothed unless Raw pixels is on, and in the sunlight colors if they're on.
final class QuickViewRenderer {
    static let shared = QuickViewRenderer()

    private let queue = DispatchQueue(label: "QuickViewRenderer", qos: .utility)
    private var pending = false
    private(set) var lastRender = Date.distantPast
    private static let horizon: TimeInterval = 12 * 3600
    /// Quick View's top border, which the widget leaves out: its card has an edge of its own.
    private static let borderRows = 2
    /// The display settings the frames follow, as of the last drawing.
    private var drawnSettings: [Bool]?

    private init() {
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                               queue: nil) { [weak self] _ in
            guard let self else { return }
            queue.async {
                if let drawn = self.drawnSettings, drawn != Self.settings() { self.refresh(after: 1) }
            }
        }
    }

    /// Raw pixels and Sunlight colors, the display settings the frames follow.
    private static func settings() -> [Bool] {
        [UserDefaults.standard.string(forKey: "screenLook") == ScreenLook.pixels.rawValue,
         UserDefaults.standard.bool(forKey: WatchAppKeys.sunlight)]
    }

    /// Draws them again a moment from now, once a batch of changes is in.
    func refresh(after delay: TimeInterval = 3) {
        queue.async { [self] in
            guard !pending else { return }
            pending = true
            queue.asyncAfter(deadline: .now() + delay) { [self] in
                pending = false
                render()
            }
        }
    }

    private func render() {
        guard let dir = QuickViews.directory else { return }
        var w: Int32 = 0, h: Int32 = 0
        pbl_embed_quick_view_size(&w, &h)
        let width = Int(w), height = Int(h)
        guard width > 0, height > Self.borderRows else { return }
        let settings = Self.settings()
        drawnSettings = settings
        let raw = settings[0]
        let scale = raw ? 1 : 2
        let outWidth = width * scale, outHeight = (height - Self.borderRows) * scale
        func finish(_ pixels: [UInt32]) -> [UInt32] {
            let cropped = Array(pixels[(Self.borderRows * width)...])
            return raw ? cropped : XBR.upscale(cropped, width: width, height: height - Self.borderRows, scale: scale)
        }

        let now = Date()
        let pins = TimelinePins.load(now: now).filter { !$0.allDay }
        var dates = Set<Date>([now])
        var t = now
        while t < now + Self.horizon { dates.insert(t); t += 300 }
        for pin in pins where pin.start < now + Self.horizon {
            for minute in 0 ... 60 { dates.insert(pin.start - TimeInterval(minute * 60)) }
            dates.insert(pin.end)
        }

        let started = Date()
        var frames: [QuickViews.Frame] = []
        var last: (id: String, pixels: [UInt32])?
        var color = [UInt32](repeating: 0, count: width * height)
        var shape = color
        var gone = Set<String>()
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for date in dates.filter({ $0 >= now && $0 < now + Self.horizon }).sorted() {
            // The event Quick View shows: the one on, or else the next, however far off; with none,
            // the timeline's "No events". One PebbleOS no longer has (deleted on the iPhone, say)
            // is dropped.
            var shown: TimelinePin?
            while let pin = pins.first(where: { $0.end > date && !gone.contains($0.id) }) {
                if draw(pin.id, at: date, &color, &shape) { shown = pin; break }
                gone.insert(pin.id)
            }
            if shown == nil, !draw("00000000-0000-0000-0000-000000000000", at: date, &color, &shape) { continue }
            let id = shown?.id ?? ""
            if let last, last.id == id, last.pixels == color { continue }
            let name = "\(frames.count)"
            guard Self.write(finish(color), outWidth, outHeight, to: dir.appendingPathComponent("\(name).png")),
                  Self.write(Self.mask(finish(shape)), outWidth, outHeight,
                             to: dir.appendingPathComponent("\(name)-shape.png"))
            else {
                #if DEBUG
                print("quickview: couldn't save a frame")
                #endif
                continue
            }
            frames.append(.init(date: date, color: "\(name).png", shape: "\(name)-shape.png", raw: raw))
            last = (id, color)
        }
        if let data = try? JSONEncoder().encode(frames) {
            try? data.write(to: dir.appendingPathComponent("frames.json"), options: .atomic)
        }
        lastRender = Date()
        #if DEBUG
        print("quickview: \(frames.count) frames of \(pins.count) events in \(Int(-started.timeIntervalSinceNow * 1000)) ms")
        #endif
        WidgetCenter.shared.reloadTimelines(ofKind: "StoneFruitTimeline")
    }

    private func draw(_ pin: String, at date: Date, _ color: inout [UInt32], _ shape: inout [UInt32]) -> Bool {
        guard let uuid = UUID(uuidString: pin) else { return false }
        let at = Int64(date.timeIntervalSince1970)
        return withUnsafeBytes(of: uuid.uuid) { raw in
            let id = raw.bindMemory(to: UInt8.self).baseAddress
            return pbl_embed_draw_quick_view(id, at, false, &color) && pbl_embed_draw_quick_view(id, at, true, &shape)
        }
    }

    /// The text and icon as white of their darkness's opacity (or lightness's, on a dark theme).
    private static func mask(_ pixels: [UInt32]) -> [UInt32] {
        func luma(_ p: UInt32) -> Int { Int((p >> 16) & 0xFF) * 3 + Int((p >> 8) & 0xFF) * 6 + Int(p & 0xFF) }
        let dark = luma(pixels.last ?? 0) < 1275
        return pixels.map { p in
            let l = luma(p) / 10
            let alpha = UInt32(dark ? l : 255 - l)
            return alpha << 24 | alpha << 16 | alpha << 8 | alpha  // premultiplied white
        }
    }

    private static func write(_ pixels: [UInt32], _ width: Int, _ height: Int, to url: URL) -> Bool {
        var pixels = pixels
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let ctx = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info.rawValue),
              let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }
}
