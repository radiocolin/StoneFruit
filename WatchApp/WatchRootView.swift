import SwiftUI
import WatchKit

enum ControlLayout: String, CaseIterable, Identifiable {
    case bezel, fullscreen
    var id: String { rawValue }
    var title: String { self == .bezel ? "Pebble buttons" : "Full screen" }
}

struct WatchRootView: View {
    @State private var engine = PebbleEngine.shared
    @AppStorage("controlLayout") private var layout = ControlLayout.bezel
    @State private var showSettings = false

    var body: some View {
        ZStack {
            Color.black
            switch engine.state {
            case .rebootRequired:
                RebootView()
            case .failed(let message):
                Text(message).font(.footnote).multilineTextAlignment(.center).padding()
            default:
                PebbleWatchView(engine: engine, layout: layout, showSettings: $showSettings)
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
        .sheet(isPresented: $showSettings) {
            SettingsView(engine: engine, layout: $layout)
        }
    }
}

/// The Pebble's screen and its four buttons.
struct PebbleWatchView: View {
    let engine: PebbleEngine
    let layout: ControlLayout
    @Binding var showSettings: Bool

    @State private var crown = 0.0
    @State private var crownLast = 0.0
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let strip = layout == .bezel ? (size.width * 0.075).rounded() : 0
            let ds = engine.displaySize
            // The watchOS clock is hidden (_statusBarHidden), so the screen takes the full height.
            let scale = min((size.width - 2 * strip) / ds.width, size.height / ds.height)
            let screen = CGSize(width: ds.width * scale, height: ds.height * scale)
            let centerY = size.height / 2

            ZStack {
                PebbleScreen(engine: engine, scale: scale)
                    .frame(width: screen.width, height: screen.height)
                    .position(x: size.width / 2, y: centerY)

                if layout == .bezel {
                    BezelButtons(engine: engine, size: size, strip: strip, showSettings: $showSettings)
                } else {
                    FullscreenControls(engine: engine, size: size, showSettings: $showSettings)
                }
            }
        }
        .focusable()
        .focused($focused)
        .digitalCrownRotation($crown, from: -1_000_000, through: 1_000_000, by: 1,
                              sensitivity: .low, isContinuous: true, isHapticFeedbackEnabled: true)
        .onChange(of: crown) { _, value in
            // Each detent is a press of Up or Down.
            let steps = Int(value.rounded()) - Int(crownLast.rounded())
            guard steps != 0 else { return }
            crownLast = value
            for _ in 0 ..< min(abs(steps), 4) {
                engine.click(steps > 0 ? .down : .up)
            }
        }
        .onAppear { focused = true }
    }
}

/// The framebuffer, and the touchscreen on top of it.
/// How the Pebble's pixels are drawn on the watch's screen.
enum ScreenLook: String, CaseIterable, Identifiable {
    case sharp, lcd, pixels
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sharp: return "Sharp"
        case .lcd: return "Pebble LCD"
        case .pixels: return "Raw pixels"
        }
    }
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
                        ShadedScreen(frame: frame, size: dst, lcd: look == .lcd,
                                     dim: luminanceReduced ? 0.45 : 0)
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

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                // Back runs from the very top, where a Pebble's is, down to the gear.
                HoldZone(engine: engine, button: .back, nubLength: 0.4, nubAlignment: .leading,
                         nubWidth: strip * 0.38)
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 10))
                        .foregroundStyle(Color(white: 0.45))
                        .frame(width: strip, height: strip * 1.8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, size.height * 0.05)
            }
            .frame(width: strip + reach)
            Spacer().allowsHitTesting(false)
            VStack(spacing: 0) {
                HoldZone(engine: engine, button: .up, nubAlignment: .trailing, nubWidth: strip * 0.38)
                HoldZone(engine: engine, button: .select, nubAlignment: .trailing, nubWidth: strip * 0.38)
                    .handGestureShortcutIfAvailable()
                HoldZone(engine: engine, button: .down, nubAlignment: .trailing, nubWidth: strip * 0.38)
            }
            .padding(.vertical, size.height * 0.06)
            .frame(width: strip + reach)
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Full screen: the Crown scrolls, and invisible edges are the buttons. The settings gear
/// sits in the bottom-left corner, which the watch's rounded screen mostly hides anyway.
struct FullscreenControls: View {
    let engine: PebbleEngine
    let size: CGSize
    @Binding var showSettings: Bool

    private let gear: CGFloat = 32

    var body: some View {
        let edge = size.width * 0.12
        ZStack(alignment: .bottomLeading) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    HoldZone(engine: engine, button: .back, showsNub: false)
                    Color.clear.frame(height: gear + 4).allowsHitTesting(false)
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
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 22, height: 22)
                    .background(.black.opacity(0.55), in: Circle())
                    .frame(width: gear, height: gear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 2)
            .padding(.bottom, 2)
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

struct RebootView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.clockwise.circle").font(.largeTitle)
            Text("PebbleOS restarted").font(.headline)
            Text("Open StoneFruit again to boot it.")
                .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Close") { exit(0) }
        }
        .padding()
    }
}
