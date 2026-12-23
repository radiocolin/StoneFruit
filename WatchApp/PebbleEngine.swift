import CoreGraphics
import ImageIO
import Foundation
import Observation
import SwiftUI
import PebbleOS

/// Runs PebbleOS (embedded as PebbleOS.framework) and bridges it to SwiftUI:
/// frames out, buttons/touch in, and the two serial channels to the phone
/// bridge and the sensor bridge.
@MainActor
@Observable
final class PebbleEngine {
    static let shared = PebbleEngine()

    enum Button: UInt32 {
        case back = 0, up = 1, select = 2, down = 3
    }

    enum State: Equatable {
        case idle, booting, running, rebootRequired, failed(String)
        /// PebbleOS stopped twice in a row while starting.
        case bootFailed
    }

    private(set) var state: State = .idle
    private(set) var frame: CGImage?
    private(set) var displaySize = CGSize(width: 200, height: 228)
    private(set) var isRound = false
    /// The buttons the window in front responds to, as bits by `Button`.
    private(set) var buttons: UInt8 = 0xF
    /// The colors filling the screen's top and bottom rows, if one color fills each, to extend
    /// into the bars around it.
    private(set) var edgeColors = EdgeColors()
    /// Kept across launches; the iPhone can set it too.
    var sunlight = UserDefaults.standard.bool(forKey: WatchAppKeys.sunlight) {
        didSet {
            pbl_embed_display_set_sunlight(sunlight)
            UserDefaults.standard.set(sunlight, forKey: WatchAppKeys.sunlight)
        }
    }

    /// Firmware console text (logs and shell), newest last; bounded.
    private(set) var consoleLines: [String] = []

    let phone = PhoneLink()
    let sensors = SensorBridge()

    private var framebuffer: UnsafeMutablePointer<UInt32>?
    private var framebufferCount = 0
    private var lastSeq: UInt64 = 0
    private let renderScheduled = AtomicFlag()
    private var consoleText = ConsoleTextAccumulator()

    private init() {}

    // MARK: Paths

    static var dataDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("PebbleOS", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var resourcesPath: String? {
        if let fw = Bundle.allFrameworks.first(where: { $0.bundlePath.hasSuffix("PebbleOS.framework") }),
           let path = fw.path(forResource: "system_resources", ofType: "pbpack") {
            return path
        }
        let fallback = Bundle.main.privateFrameworksPath.map { "\($0)/PebbleOS.framework/system_resources.pbpack" }
        if let fallback, FileManager.default.fileExists(atPath: fallback) { return fallback }
        return nil
    }

    /// Wipes the watch's flash: a factory reset that takes effect on the next launch.
    static func eraseFlash() {
        WatchState.markErased()
        try? FileManager.default.removeItem(at: dataDirectory.appendingPathComponent("flash.bin"))
        try? FileManager.default.removeItem(at: dataDirectory.appendingPathComponent("retained.bin"))
    }

    // MARK: Lifecycle

    /// Launches that started PebbleOS and ended before it was up, in a file: UserDefaults
    /// writes later, and a crash at launch would lose the count.
    static var bootAttempts: Int {
        get {
            (try? String(contentsOf: dataDirectory.appendingPathComponent("boot-attempts"), encoding: .utf8))
                .flatMap { Int($0) } ?? 0
        }
        set {
            try? String(newValue).write(to: dataDirectory.appendingPathComponent("boot-attempts"),
                                        atomically: true, encoding: .utf8)
        }
    }

    /// PebbleOS is up: this launch doesn't count against it.
    private func booted() {
        Self.bootAttempts = 0
        QuickViewRenderer.shared.refresh(after: 10)
    }

    /// After two launches that stopped while starting: start PebbleOS again as it is.
    func tryAgain() {
        Self.bootAttempts = 0
        start()
    }

    /// After two launches that stopped while starting: sets the flash aside, as flash-damaged.bin
    /// beside it, and starts a new Pebble, which the iPhone offers to restore.
    func startNewPebble() {
        let fm = FileManager.default
        let flash = Self.dataDirectory.appendingPathComponent("flash.bin")
        let aside = Self.dataDirectory.appendingPathComponent("flash-damaged.bin")
        try? fm.removeItem(at: aside)
        try? fm.moveItem(at: flash, to: aside)
        try? fm.removeItem(at: Self.dataDirectory.appendingPathComponent("retained.bin"))
        Self.bootAttempts = 0
        start()
    }

    func start() {
        guard state == .idle || state == .bootFailed else { return }
        // Two launches in a row that ended before PebbleOS was up: starting it again would only
        // stop again. Counted from here, so a restore that fails counts too.
        let attempts = Self.bootAttempts
        if attempts >= 2, state == .idle {
            state = .bootFailed
            return
        }
        Self.bootAttempts = attempts + 1
        loadSnapshot()
        // A backup to restore goes in before PebbleOS reads the flash.
        WatchState.shared.prepare()
        guard let resources = Self.resourcesPath else {
            state = .failed("system_resources.pbpack is missing from PebbleOS.framework")
            return
        }
        state = .booting
        pbl_embed_display_set_sunlight(sunlight)
        pbl_embed_set_sharp(true)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        pbl_embed_set_frame_callback({ ctx in
            let engine = Unmanaged<PebbleEngine>.fromOpaque(ctx!).takeUnretainedValue()
            engine.frameReady()
        }, ctx)
        pbl_embed_set_uart_callback({ channel, data, len, ctx in
            let engine = Unmanaged<PebbleEngine>.fromOpaque(ctx!).takeUnretainedValue()
            let bytes = UnsafeBufferPointer(start: data, count: len)
            engine.uartReceived(channel: channel, bytes: bytes)
        }, ctx)

        phone.attach { data in
            _ = data.withUnsafeBytes { pbl_embed_uart_write(Int32(PBL_EMBED_UART_CONSOLE.rawValue), $0.baseAddress, $0.count) }
        }
        sensors.attach { data in
            _ = data.withUnsafeBytes { pbl_embed_uart_write(Int32(PBL_EMBED_UART_QEMU.rawValue), $0.baseAddress, $0.count) }
        }

        let dir = Self.dataDirectory
        let args = [
            "pebbleos",
            "-f", dir.appendingPathComponent("flash.bin").path,
            "-r", resources,
            "-R", dir.appendingPathComponent("retained.bin").path,
            "-a", HostInfo.bluetoothAddress,
        ]
        pbl_embed_set_host_info("StoneFruit", HostInfo.version, HostInfo.device, "watchOS app",
                                "Watch Settings > General")
        // Before the firmware's thread: PebbleOS reports its alarms when its alarm service starts.
        Alarms.shared.start()
        let thread = Thread {
            var cargs = args.map { strdup($0) }
            cargs.append(nil)
            let result = cargs.withUnsafeMutableBufferPointer { buf in
                pbl_embed_run(Int32(args.count), buf.baseAddress)
            }
            Task { @MainActor in
                PebbleEngine.shared.firmwareExited(result)
            }
        }
        thread.name = "PebbleOS host"
        thread.stackSize = 1 << 20
        thread.qualityOfService = .userInteractive
        thread.start()

        sensors.start()
        WatchSettings.shared.start()
        WorkoutBridge.shared.start()
        FocusBridge.shared.start()
        TextInput.shared.start()
        BatterySaver.shared.start()
        phone.onSessionOpened = { [sensors] in
            Task { @MainActor in
                WeatherService.shared.refresh()
                WatchSettings.shared.refresh()
            }
            // After an erase, PebbleOS forgets that Pebble Health is on.
            if UserDefaults.standard.bool(forKey: "healthEnabled") { sensors.sendActivityPreferences() }
            // Whatever the iPhone sent before may not have reached PebbleOS: have it all again.
            CompanionReceiver.requestResync()
        }
        phone.start()
        WeatherService.shared.start()
        WatchState.shared.start()
    }

    private func firmwareExited(_ result: Int32) {
        if result == Int32(PBL_EMBED_EXIT_REBOOT.rawValue) {
            state = .rebootRequired
        } else {
            state = .failed("PebbleOS stopped")
        }
        sensors.stop()
    }

    // MARK: Input

    func button(_ button: Button, pressed: Bool) {
        #if DEBUG
        print("button: \(button) \(pressed ? "down" : "up")")
        #endif
        #if DEBUG && targetEnvironment(simulator)
        DebugCommands.record("button \(button) \(pressed ? "down" : "up")")
        #endif
        pbl_embed_button(Int32(button.rawValue), pressed)
    }

    func click(_ button: Button) {
        self.button(button, pressed: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.button(button, pressed: false)
        }
    }

    func touch(pressed: Bool, at point: CGPoint) {
        let x = Int32(max(0, min(displaySize.width - 1, point.x.rounded(.down))))
        let y = Int32(max(0, min(displaySize.height - 1, point.y.rounded(.down))))
        pbl_embed_touch(pressed, x, y)
    }

    /// A quiet install neither opens the app nor makes a watchface the default, as when the
    /// iPhone puts apps back.
    func install(pbw: Data, quiet: Bool = false) -> Bool {
        // Its JavaScript too, to run here when the iPhone isn't reachable.
        DispatchQueue.global(qos: .utility).async { WatchPKJS.remember(pbw: pbw) }
        return pbw.withUnsafeBytes {
            quiet ? pbl_embed_install_pbw_quietly($0.baseAddress, $0.count)
                  : pbl_embed_install_pbw($0.baseAddress, $0.count)
        }
    }

    // MARK: Frames

    /// On the firmware's display thread.
    nonisolated private func frameReady() {
        guard renderScheduled.setIfClear() else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.renderWhenAllowed() }
        }
    }

    // MARK: Relaunching

    private static var snapshotURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("last-frame.png")
    }

    /// The last frame of the previous run, shown while PebbleOS boots, so that opening
    /// StoneFruit again looks like waking the Pebble rather than starting it.
    func loadSnapshot() {
        guard frame == nil, let source = CGImageSourceCreateWithURL(Self.snapshotURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        frame = image
    }

    /// The size the Pebble's screen is shown at, in the watch's own pixels: PebbleOS draws it with
    /// exactly as many.
    func setScreenPixels(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        pbl_embed_set_sharp_size(Int32(width), Int32(height))
    }

    private func saveSnapshot() {
        guard let frame, let dest = CGImageDestinationCreateWithURL(Self.snapshotURL as CFURL,
                                                                     "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, frame, nil)
        CGImageDestinationFinalize(dest)
    }

    // MARK: watchOS app states

    /// How often frames reach the screen: every one while the watch shows StoneFruit, a few a
    /// minute while the screen is dimmed (Always On), none in the background.
    private enum Visibility { case active, dimmed, hidden }
    private var visibility = Visibility.active
    private var lastRender = Date.distantPast
    private static let dimmedInterval: TimeInterval = 5
    /// In battery saver, the most often frames are drawn while StoneFruit is in front.
    private static let saverInterval: TimeInterval = 0.25

    private func renderWhenAllowed() {
        switch visibility {
        case .active where BatterySaver.shared.isOn:
            let wait = Self.saverInterval - Date().timeIntervalSince(lastRender)
            if wait <= 0 {
                renderScheduled.clear()
                render()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.renderWhenAllowed() }
            }
        case .active:
            renderScheduled.clear()
            render()
        case .dimmed:
            let wait = Self.dimmedInterval - Date().timeIntervalSince(lastRender)
            if wait <= 0 {
                renderScheduled.clear()
                render()
            } else {
                // The flag stays set: frames until then coalesce into this one.
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.renderWhenAllowed() }
            }
        case .hidden:
            // Drawn when StoneFruit shows again; the flag stays set until then.
            break
        }
    }

    /// The app became active, inactive (wrist down, Always On) or went to the background.
    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            visibility = .active
            pbl_embed_set_screen_dimmed(false)
            BatterySaver.shared.dimmed = false
            CrashReports.setOpen(true)
            sensors.resumeMotion()
            sensors.refresh()
            FocusBridge.shared.check()
            phone.sendTime()
            CompanionReceiver.requestResyncIfStale()
            if renderScheduled.isSet { renderWhenAllowed() }
        case .inactive:
            visibility = .dimmed
            // The watchface runs in bursts, a frame's worth every five seconds, and ticks once a
            // minute: no second hand while the wrist is down, as on Apple's own faces.
            pbl_embed_set_screen_dimmed(true)
            BatterySaver.shared.dimmed = true
            sensors.pauseMotion()
        case .background:
            visibility = .hidden
            if QuickViewRenderer.shared.lastRender < Date() - 15 * 60 { QuickViewRenderer.shared.refresh(after: 0) }
            pbl_embed_set_screen_dimmed(true)
            sensors.pauseMotion()
            // watchOS may end the process from here: the flash file goes to storage now, and
            // the screen is kept to show at once on the next launch.
            pbl_embed_flush()
            saveSnapshot()
            WatchState.shared.backUp()
            CrashReports.setOpen(false)
            CrashReports.send(queue: true)
            // Suspended, not stopped while starting: an end from here isn't PebbleOS's.
            if state == .running { booted() }
        @unknown default:
            break
        }
    }

    private func render() {
        let width = Int(pbl_embed_display_width())
        let height = Int(pbl_embed_display_height())
        guard width > 0, height > 0 else { return }
        var sharpWidth: Int32 = 0, sharpHeight: Int32 = 0
        let isSharp = pbl_embed_sharp_size(&sharpWidth, &sharpHeight)
        let capacity = max(width * height, isSharp ? Int(sharpWidth) * Int(sharpHeight) : 0)
        if framebufferCount < capacity {
            framebuffer?.deallocate()
            framebuffer = .allocate(capacity: capacity)
            framebufferCount = capacity
        }
        let size = CGSize(width: width, height: height)
        if displaySize != size { displaySize = size }
        if isRound != pbl_embed_display_is_round() { isRound.toggle() }
        guard let fb = framebuffer else { return }
        let seq = pbl_embed_display_copy(fb, width * 4)
        guard seq != 0, seq != lastSeq else { return }
        lastSeq = seq
        lastRender = Date()
        if state == .booting {
            state = .running
            WatchState.shared.firmwareUp()
            // Up long enough to count as started.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                if self?.state == .running { self?.booted() }
            }
        }

        // The same frame in the watch's own pixels. (If its size changed just now, another follows.)
        if isSharp, pbl_embed_sharp_copy(fb, sharpWidth, sharpHeight, sunlight) {
            show(fb, width: Int(sharpWidth), height: Int(sharpHeight))
        } else {
            show(fb, width: width, height: height)
        }
    }

    private func show(_ fb: UnsafeMutablePointer<UInt32>, width: Int, height: Int) {
        let data = Data(bytes: fb, count: width * height * 4) as CFData
        guard let provider = CGDataProvider(data: data) else { return }
        frame = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        mirrorFrame()
        readFrame(fb, width: width, height: height)
    }

    /// What the frame says about the screen around it: its buttons and edges.
    private func readFrame(_ fb: UnsafeMutablePointer<UInt32>, width: Int, height: Int) {
        let b = pbl_embed_buttons()
        if b != buttons { buttons = b }
        let edges = EdgeColors(top: Self.rowColor(fb, row: 0, width: width),
                               bottom: Self.rowColor(fb, row: height - 1, width: width))
        if edges != edgeColors { edgeColors = edges }
    }

    /// The color filling most of a row (in BGRA words), or nil if none does.
    private static func rowColor(_ fb: UnsafeMutablePointer<UInt32>, row: Int, width: Int) -> UInt32? {
        var counts: [UInt32: Int] = [:]
        for x in 0 ..< width { counts[fb[row * width + x] & 0xFFFFFF, default: 0] += 1 }
        guard let (color, n) = counts.max(by: { $0.value < $1.value }), n * 10 >= width * 8 else { return nil }
        return color
    }

    // MARK: Live view on the iPhone

    /// Until when the iPhone is showing the screen; it asks again every few seconds.
    private var mirrorUntil = Date.distantPast
    private var mirrorInFlight = false
    private var mirrorPending = false
    private var lastMirrored = Date.distantPast
    private static let mirrorInterval: TimeInterval = 0.15

    /// The iPhone's live view is open: send it the screen now and as it changes.
    func mirror(for seconds: TimeInterval) {
        let starting = mirrorUntil < Date()
        mirrorUntil = Date().addingTimeInterval(seconds)
        if starting {
            lastMirrored = .distantPast
            mirrorFrame()
        }
    }

    /// Sends the current frame as a PNG, one at a time: a frame that comes while one is on its
    /// way is sent when it arrives, so the iPhone always ends on the latest screen.
    private func mirrorFrame() {
        guard mirrorUntil > Date(), let frame else { return }
        guard !mirrorInFlight else {
            mirrorPending = true
            return
        }
        let wait = Self.mirrorInterval - Date().timeIntervalSince(lastMirrored)
        if wait > 0 {
            mirrorPending = true
            mirrorInFlight = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                self.mirrorInFlight = false
                if self.mirrorPending { self.mirrorPending = false; self.mirrorFrame() }
            }
            return
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, frame, nil)
        guard CGImageDestinationFinalize(dest) else { return }
        mirrorInFlight = true
        lastMirrored = Date()
        let done: @Sendable () -> Void = {
            Task { @MainActor in
                self.mirrorInFlight = false
                if self.mirrorPending { self.mirrorPending = false; self.mirrorFrame() }
            }
        }
        CompanionReceiver.sendFrame(data as Data, done: done)
    }

    // MARK: Serial

    /// On a firmware thread.
    nonisolated private func uartReceived(channel: Int32, bytes: UnsafeBufferPointer<UInt8>) {
        if channel == Int32(PBL_EMBED_UART_CONSOLE.rawValue) {
            let text = phone.consume(bytes)
            if !text.isEmpty {
                text.withUnsafeBufferPointer { CrashReports.log($0) }
                Task { @MainActor in self.appendConsole(text) }
            }
        } else {
            sensors.consume(bytes)
        }
    }

    private func appendConsole(_ bytes: [UInt8]) {
        for line in consoleText.append(bytes) {
            consoleLines.append(line)
            #if DEBUG
            print("pebble: \(line)")
            #endif
        }
        if consoleLines.count > 400 {
            consoleLines.removeFirst(consoleLines.count - 400)
        }
    }
}

/// Splits console bytes into lines, dropping terminal escapes.
struct ConsoleTextAccumulator {
    private var current: [UInt8] = []
    private var escape = false

    mutating func append(_ bytes: [UInt8]) -> [String] {
        var lines: [String] = []
        for b in bytes {
            if escape {
                // CSI sequences end with a letter.
                if (b >= 0x40 && b <= 0x7e) && b != 0x5b { escape = false }
                continue
            }
            switch b {
            case 0x1b: escape = true
            case 0x0a:
                let line = String(decoding: current, as: UTF8.self)
                if !line.trimmingCharacters(in: .whitespaces).isEmpty, line != "pebble> " {
                    lines.append(line)
                }
                current.removeAll(keepingCapacity: true)
            case 0x0d: break
            default: current.append(b)
            }
        }
        return lines
    }
}

/// A lock-free once-flag for coalescing cross-thread notifications.
final class AtomicFlag: @unchecked Sendable {
    private var value = false
    private let lock = NSLock()

    func setIfClear() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if value { return false }
        value = true
        return true
    }

    func clear() {
        lock.lock(); value = false; lock.unlock()
    }

    var isSet: Bool {
        lock.lock(); defer { lock.unlock() }
        return value
    }
}

/// The colors of the screen's top and bottom rows, as 0xRRGGBB, where one color fills each.
struct EdgeColors: Equatable {
    var top: UInt32?
    var bottom: UInt32?
}
