import SwiftUI
import WatchKit

/// Where the Pebble's buttons are, and so how much of the watch its screen takes.
enum ControlLayout: String, CaseIterable, Identifiable {
    /// Visible buttons in strips at the sides, the screen between them.
    case bezel
    /// The screen as large as the watch's, the visible buttons over its edges.
    case over
    /// The screen as large as the watch's; its edges are the buttons, and nothing is drawn.
    case fullscreen

    var id: String { rawValue }
    var title: String {
        switch self {
        case .bezel: return "Beside the screen"
        case .over: return "Over the screen"
        case .fullscreen: return "Hidden"
        }
    }

    /// Before, Fill screen was a setting of its own, with any buttons: filled, buttons beside
    /// the screen are now over it.
    static func migrate() {
        let d = UserDefaults.standard
        guard d.object(forKey: "fillScreen") != nil else { return }
        if d.bool(forKey: "fillScreen") {
            d.set(ScreenSize.fill.rawValue, forKey: WatchAppKeys.screenSize)
            if d.string(forKey: WatchAppKeys.controlLayout) ?? "bezel" == "bezel" {
                d.set(ControlLayout.over.rawValue, forKey: WatchAppKeys.controlLayout)
            }
        }
        d.removeObject(forKey: "fillScreen")
    }
}

/// With the buttons over the screen or hidden: the Pebble's screen fits the watch's, with black
/// bars, or fills it, losing a few pixels at the sides.
enum ScreenSize: String, CaseIterable, Identifiable {
    case fit, fill
    var id: String { rawValue }
    var title: String { self == .fit ? "Fit" : "Fill" }
}

struct WatchRootView: View {
    @State private var engine = PebbleEngine.shared
    @State private var watchState = WatchState.shared
    @AppStorage("controlLayout") private var layout = ControlLayout.bezel
    @AppStorage("screenSize") private var size = ScreenSize.fit
    @State private var showSettings = false

    var body: some View {
        ZStack {
            Color.black
            switch engine.state {
            case _ where watchState.restartNeeded:
                RebootView(title: "Ready to restore", detail: "Open StoneFruit again to restore your Pebble.")
            case .rebootRequired:
                RebootView()
            case .bootFailed:
                BootFailedView(engine: engine)
            case .failed(let message):
                Text(message).font(.footnote).multilineTextAlignment(.center).padding()
            default:
                PebbleWatchView(engine: engine, layout: layout, fill: layout != .bezel && size == .fill,
                                showSettings: $showSettings)
                if engine.frame == nil {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Booting PebbleOS…").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .persistentSystemOverlays(.hidden)
        ._statusBarHidden(true)
        #if DEBUG && targetEnvironment(simulator)
        .onReceive(NotificationCenter.default.publisher(for: DebugCommands.showSettings)) { _ in
            showSettings = true
        }
        #endif
        .sheet(isPresented: $showSettings) {
            SettingsView(engine: engine, layout: $layout)
        }
        .sheet(isPresented: Binding(get: { watchState.offer != nil && !watchState.restartNeeded },
                                    set: { if !$0 && watchState.offer != nil { watchState.declineRestore() } })) {
            RestoreOfferView(state: watchState)
        }
        .alert("Can't restore this backup", isPresented: Binding(get: { watchState.tooNew != nil },
                                                                  set: { if !$0 { watchState.tooNew = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("It was made by StoneFruit \(watchState.tooNew ?? ""), which is newer than the StoneFruit on this watch. Update StoneFruit, then restore it from Diagnostics on your iPhone.")
        }
    }
}

/// The Pebble's screen and its four buttons.
struct PebbleWatchView: View {
    static let crownDetents = 100.0

    let engine: PebbleEngine
    let layout: ControlLayout
    /// Fill the watch's screen, cutting off the Pebble's sides, rather than fit it.
    var fill = false
    @Binding var showSettings: Bool

    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var crown = 0.0
    @State private var crownLast = 0.0
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let strip = (size.width * 0.075).rounded()
            let ds = engine.displaySize
            // The watchOS clock is hidden (_statusBarHidden), so the screen takes the full height.
            // Beside the buttons it fits between their strips; otherwise it fits the whole
            // display, or fills it.
            let room = layout == .bezel ? size.width - 2 * strip : size.width
            let scale = fill ? max(room / ds.width, size.height / ds.height)
                             : min(room / ds.width, size.height / ds.height)
            let screen = CGSize(width: ds.width * scale, height: ds.height * scale)
            let centerY = size.height / 2

            ZStack {
                // The bars above and below the screen take its top and bottom rows' colors, so
                // a screen that fits looks as if it fills.
                if !engine.isRound {
                    let bar = max(0, (size.height - screen.height) / 2)
                    EdgeBar(color: engine.edgeColors.top, dimmed: dimmed, inverted: dimmed && engine.isLight)
                        .frame(width: screen.width, height: bar + 1)
                        .position(x: size.width / 2, y: bar / 2)
                    EdgeBar(color: engine.edgeColors.bottom, dimmed: dimmed, inverted: dimmed && engine.isLight)
                        .frame(width: screen.width, height: bar + 1)
                        .position(x: size.width / 2, y: size.height - bar / 2)
                }
                PebbleScreen(engine: engine, scale: scale)
                    .frame(width: screen.width, height: screen.height)
                    .position(x: size.width / 2, y: centerY)

                if layout != .fullscreen {
                    BezelButtons(engine: engine, size: size, strip: strip, showSettings: $showSettings)
                } else {
                    FullscreenControls(engine: engine, size: size, showSettings: $showSettings)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .focusable()
        .focused($focused)
        // watchOS keeps an entry per detent of the range: a small range that wraps around, not a
        // huge one (two million detents took over 100 MB).
        .digitalCrownRotation($crown, from: 0, through: Self.crownDetents - 1, by: 1,
                              sensitivity: .low, isContinuous: true, isHapticFeedbackEnabled: true)
        .onChange(of: crown) { _, value in
            // Each detent is a press of Up or Down; the value wraps at the ends of the range.
            var steps = Int(value.rounded()) - Int(crownLast.rounded())
            let n = Int(Self.crownDetents)
            if steps > n / 2 { steps -= n } else if steps < -n / 2 { steps += n }
            crownLast = value
            guard steps != 0 else { return }
            // PebbleOS moves a selection, where watchOS moves the content: a turn that would
            // scroll a watchOS list down moves the Pebble's selection up, and the other way round.
            for _ in 0 ..< min(abs(steps), 4) {
                engine.click(steps > 0 ? .up : .down)
            }
        }
        .onAppear { focused = true }
    }
}

/// The framebuffer, and the touchscreen on top of it.
/// How the Pebble's pixels are drawn on the watch's screen: evenly with the shader, or raw.
/// (An earlier "lcd" look reads as sharp.)
enum ScreenLook: String {
    case sharp, pixels
}

struct PebbleScreen: View {
    let engine: PebbleEngine
    let scale: CGFloat
    @State private var touching = false
    @AppStorage("screenLook") private var look = ScreenLook.sharp
    @Environment(\.isLuminanceReduced) private var luminanceReduced

    var body: some View {
        Group {
            if let frame = engine.frame {
                let src = engine.displaySize
                let dst = CGSize(width: src.width * scale, height: src.height * scale)
                Group {
                    if look == .pixels && !luminanceReduced {
                        Image(decorative: frame, scale: 1)
                            .resizable()
                            .interpolation(.none)
                    } else {
                        ShadedScreen(frame: frame, size: dst,
                                     dim: luminanceReduced ? 0.45 : 0,
                                     invert: luminanceReduced && engine.isLight)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: dst.width, height: dst.height)
                .clipShape(engine.isRound ? AnyShape(Circle()) : AnyShape(Rectangle()))
            } else {
                Color.black
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { g in
                    touching = true
                    engine.touch(pressed: true, at: CGPoint(x: g.location.x / scale, y: g.location.y / scale))
                }
                .onEnded { g in
                    touching = false
                    engine.touch(pressed: false, at: CGPoint(x: g.location.x / scale, y: g.location.y / scale))
                }
        )
    }
}

/// A physical-looking button zone that reports press and release separately,
/// so that long presses reach the firmware as they would on a Pebble.
struct HoldZone: View {
    let engine: PebbleEngine
    let button: PebbleEngine.Button
    var showsNub = true
    var nubLength: CGFloat = 0.5
    /// Where the visible button sits in its touch area: at the watch's edge.
    var nubAlignment: Alignment = .center
    var nubWidth: CGFloat?
    @State private var pressed = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: nubAlignment) {
                Color.black.opacity(0.001)
                if showsNub {
                    Capsule()
                        .fill(pressed ? Color.white : Color(white: 0.32))
                        .frame(width: max(4, nubWidth ?? geo.size.width * 0.38), height: geo.size.height * nubLength)
                        .padding(.horizontal, (nubWidth ?? 0) * 0.8)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: nubAlignment)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !pressed {
                            pressed = true
                            engine.button(button, pressed: true)
                            WKInterfaceDevice.current().play(.click)
                        }
                    }
                    .onEnded { _ in
                        pressed = false
                        engine.button(button, pressed: false)
                    }
            )
        }
    }
}

struct BezelButtons: View {
    let engine: PebbleEngine
    let size: CGSize
    let strip: CGFloat
    @Binding var showSettings: Bool

    /// Each button's touch area reaches this far over the edge of the Pebble's screen: the
    /// strips alone are too narrow a target at the watch's edge.
    private let reach: CGFloat = 8

    /// A button's nub shows only while the window in front responds to it; its touch area stays.
    private func shows(_ button: PebbleEngine.Button) -> Bool {
        engine.buttons & (1 << button.rawValue) != 0
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                // Back runs from the very top, where a Pebble's is, down to the gear.
                HoldZone(engine: engine, button: .back, nubLength: 0.4, nubAlignment: .leading,
                         nubWidth: strip * 0.38)
                // Drawn above the watch's rounded bottom corner, which would crop it; its touch
                // area runs down into the corner, which is the Pebble's screen when filled. The
                // backing keeps it visible over the Pebble's screen.
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 10))
                        .foregroundStyle(Color(white: 0.7))
                        .padding(3)
                        .background(Circle().fill(Color.black.opacity(0.6)))
                        .frame(width: strip + reach, height: strip * 1.8)
                        .padding(.bottom, size.height * 0.16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
            }
            .frame(width: strip + reach)
            Spacer().allowsHitTesting(false)
            VStack(spacing: 0) {
                HoldZone(engine: engine, button: .up, showsNub: shows(.up), nubAlignment: .trailing, nubWidth: strip * 0.38)
                HoldZone(engine: engine, button: .select, showsNub: shows(.select), nubAlignment: .trailing, nubWidth: strip * 0.38)
                    .handGestureShortcutIfAvailable()
                HoldZone(engine: engine, button: .down, showsNub: shows(.down), nubAlignment: .trailing, nubWidth: strip * 0.38)
            }
            .padding(.vertical, size.height * 0.06)
            .frame(width: strip + reach)
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Full screen: the Crown scrolls, and invisible edges are the buttons. Nothing else is drawn:
/// holding the bottom-left corner for a moment opens the settings.
struct FullscreenControls: View {
    let engine: PebbleEngine
    let size: CGSize
    @Binding var showSettings: Bool

    private let corner: CGFloat = 36

    var body: some View {
        let edge = size.width * 0.12
        ZStack(alignment: .bottomLeading) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    HoldZone(engine: engine, button: .back, showsNub: false)
                    Color.clear.frame(height: corner).allowsHitTesting(false)
                }
                .frame(width: edge)
                Spacer().allowsHitTesting(false)
                VStack(spacing: 0) {
                    HoldZone(engine: engine, button: .up, showsNub: false)
                    HoldZone(engine: engine, button: .select, showsNub: false)
                        .handGestureShortcutIfAvailable()
                    HoldZone(engine: engine, button: .down, showsNub: false)
                }
                .frame(width: edge)
            }
            Color.black.opacity(0.001)
                .frame(width: corner, height: corner)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 0.8) {
                    WKInterfaceDevice.current().play(.click)
                    showSettings = true
                }
                .accessibilityLabel("Settings")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { showSettings = true }
        }
        .frame(width: size.width, height: size.height)
    }
}

extension View {
    /// Double tap (Apple Watch Series 9 and later) presses Select.
    @ViewBuilder
    func handGestureShortcutIfAvailable() -> some View {
        if #available(watchOS 11.0, *) {
            self.overlay {
                Button("") { PebbleEngine.shared.click(.select) }
                    .buttonStyle(.plain)
                    .opacity(0.001)
                    .allowsHitTesting(false)
                    .handGestureShortcut(.primaryAction)
            }
        } else {
            self
        }
    }
}

/// PebbleOS stopped twice in a row while starting.
struct BootFailedView: View {
    let engine: PebbleEngine

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.yellow)
                Text("PebbleOS didn't start").font(.headline)
                Text("It stopped twice while starting.")
                    .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("Try again") { engine.tryAgain() }
                Button("Start a new Pebble") { engine.startNewPebble() }
                    .buttonStyle(.borderedProminent)
                Text("Your iPhone can restore a backup.")
                    .font(.caption2).multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
            .padding()
        }
    }
}

/// A backup of this Pebble on the iPhone, for a watch whose Pebble is new.
struct RestoreOfferView: View {
    let state: WatchState

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "arrow.counterclockwise.circle").font(.largeTitle)
                Text("Restore your Pebble?").font(.headline)
                if let date = state.offer?.date {
                    Text("Backup from \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                Button("Restore") { state.acceptRestore() }
                    .buttonStyle(.borderedProminent)
                Button("Start fresh", role: .destructive) { state.declineRestore() }
            }
            .padding()
        }
    }
}

struct RebootView: View {
    var title = "PebbleOS restarted"
    var detail = "Open StoneFruit again to boot it."

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.clockwise.circle").font(.largeTitle)
            Text(title).font(.headline)
            Text(detail)
                .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Close") { exit(0) }
        }
        .padding()
    }
}

/// A bar beside the Pebble's screen in the color of the screen's edge, changed as the shader
/// changes the screen while the watch is dimmed.
struct EdgeBar: View {
    let color: UInt32?
    let dimmed: Bool
    let inverted: Bool

    var body: some View {
        guard let color else { return Color.black }
        var r = Double((color >> 16) & 0xFF) / 255, g = Double((color >> 8) & 0xFF) / 255
        var b = Double(color & 0xFF) / 255
        if inverted {
            let shift = 1 - max(r, g, b) - min(r, g, b)
            r += shift; g += shift; b += shift
        }
        if dimmed {
            let luma = 0.299 * r + 0.587 * g + 0.114 * b
            let k = (1 - 0.45) * (1 - 0.35 * luma * 0.45)
            r *= k; g *= k; b *= k
        }
        return Color(red: r, green: g, blue: b)
    }
}
