import SwiftUI
import UIKit
import WatchConnectivity

/// The watch's screen on the iPhone. While a live view is open the iPhone asks the watch for
/// frames every few seconds; the watch sends each new screen as a PNG until the asking stops.
@MainActor
@Observable
final class LiveScreen {
    static let shared = LiveScreen()

    private(set) var frame: UIImage?
    private(set) var lastFrame: Date?
    private var viewers = 0
    private var keepAlive: Timer?

    func start() {
        viewers += 1
        guard viewers == 1 else { return }
        request()
        keepAlive = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            Task { @MainActor in LiveScreen.shared.request() }
        }
    }

    func stop() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        keepAlive?.invalidate()
        keepAlive = nil
    }

    private func request() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage([CompanionKeys.kind: CompanionKeys.mirror], replyHandler: nil, errorHandler: nil)
    }

    func received(png: Data) {
        guard let image = UIImage(data: png) else { return }
        frame = image
        lastFrame = Date()
    }

    // MARK: Input

    enum Button: Int { case back = 0, up, select, down }

    func button(_ button: Button, pressed: Bool) {
        send([CompanionKeys.kind: CompanionKeys.button, CompanionKeys.button: button.rawValue,
              CompanionKeys.pressed: pressed])
    }

    func touch(_ point: CGPoint, pressed: Bool) {
        send([CompanionKeys.kind: CompanionKeys.touch, CompanionKeys.x: Double(point.x),
              CompanionKeys.y: Double(point.y), CompanionKeys.pressed: pressed])
    }

    private func send(_ message: [String: Any]) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(message, replyHandler: nil, errorHandler: nil)
    }

    /// The frame scaled up by whole pixels, sharp, for sharing.
    func screenshot(scale: CGFloat = 4) -> UIImage? {
        guard let frame, let cg = frame.cgImage else { return nil }
        let size = CGSize(width: CGFloat(cg.width) * scale, height: CGFloat(cg.height) * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            ctx.cgContext.interpolationQuality = .none
            ctx.cgContext.translateBy(x: 0, y: size.height)
            ctx.cgContext.scaleBy(x: 1, y: -1)
            ctx.cgContext.draw(cg, in: CGRect(origin: .zero, size: size))
        }
    }
}

struct LiveScreenView: View {
    @State private var screen = LiveScreen.shared
    @State private var link = WatchLink.shared
    @State private var touching = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                VStack {
                    Spacer()
                    PebbleButton(symbol: "chevron.left", label: "Back") { screen.button(.back, pressed: $0) }
                    Spacer().frame(height: 120)
                }
                display
                VStack(spacing: 28) {
                    PebbleButton(symbol: "chevron.up", label: "Up") { screen.button(.up, pressed: $0) }
                    PebbleButton(symbol: "circle.fill", label: "Select") { screen.button(.select, pressed: $0) }
                    PebbleButton(symbol: "chevron.down", label: "Down") { screen.button(.down, pressed: $0) }
                }
            }
            Text(caption)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Spacer(minLength: 0)
        }
        .navigationTitle("Live Screen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let shot = screen.screenshot() {
                ShareLink(item: Image(uiImage: shot), preview: SharePreview("Pebble screenshot", image: Image(uiImage: shot))) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share screenshot")
            }
        }
        .onAppear { screen.start() }
        .onDisappear { screen.stop() }
    }

    private var display: some View {
        let size = screen.frame?.size ?? CGSize(width: 200, height: 228)
        return ZStack {
            Color.black
            if let frame = screen.frame {
                Image(uiImage: frame)
                    .interpolation(.none)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                ProgressView().tint(.white)
            }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .frame(maxWidth: 240)
        .padding(10)
        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            // Touches on the screen go to the Pebble's touchscreen, in its pixels.
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let p = pebblePoint(value.location, in: geo.size, frame: size)
                            screen.touch(p, pressed: true)
                            touching = true
                        }
                        .onEnded { value in
                            screen.touch(pebblePoint(value.location, in: geo.size, frame: size), pressed: false)
                            touching = false
                        })
            }
            .padding(10)
        }
        .accessibilityElement()
        .accessibilityLabel("Watch screen")
        .accessibilityAddTraits(.isImage)
    }

    private func pebblePoint(_ p: CGPoint, in view: CGSize, frame: CGSize) -> CGPoint {
        CGPoint(x: max(0, min(frame.width - 1, p.x / view.width * frame.width)),
                y: max(0, min(frame.height - 1, p.y / view.height * frame.height)))
    }

    private var caption: String {
        if link.connection != .connected { return "Open StoneFruit on your watch to see its screen." }
        if screen.frame == nil { return "Waiting for the watch…" }
        return "Live while StoneFruit is open on your watch. Press the buttons or touch the screen to use it from here."
    }
}

/// A Pebble button: pressed while held, so long presses work too.
private struct PebbleButton: View {
    let symbol: String
    let label: String
    let action: (Bool) -> Void
    @State private var down = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 48, height: 48)
            .background(Color.secondary.opacity(down ? 0.4 : 0.18), in: Circle())
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !down { down = true; action(true) }
                }
                .onEnded { _ in
                    down = false
                    action(false)
                })
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action(true); DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { action(false) } }
    }
}
