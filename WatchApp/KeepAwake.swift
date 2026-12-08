import Foundation
import WatchKit

/// Keeps StoneFruit running while the screen dims, for work that must not be cut off, such as
/// an app arriving from the iPhone. watchOS cannot keep an app's screen lit, but an extended
/// runtime session (self-care, up to 10 minutes, `WKBackgroundModes` in the watch app's
/// Info.plist) keeps it running and connected when the wrist drops.
@MainActor
final class KeepAwake: NSObject, WKExtendedRuntimeSessionDelegate {
    static let shared = KeepAwake()

    private var session: WKExtendedRuntimeSession?
    private var expiry: Timer?

    /// Starts, or extends, a stretch of staying awake that ends after @p seconds unless renewed.
    func hold(for seconds: TimeInterval = 45) {
        if session == nil || session?.state == .invalid {
            let s = WKExtendedRuntimeSession()
            s.delegate = self
            s.start()
            session = s
        }
        expiry?.invalidate()
        expiry = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            MainActor.assumeIsolated { self.release() }
        }
    }

    func release() {
        expiry?.invalidate()
        expiry = nil
        if let s = session, s.state == .running || s.state == .scheduled {
            s.invalidate()
        }
        session = nil
    }

    nonisolated func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    nonisolated func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    nonisolated func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession,
                                            didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
                                            error: Error?) {
        Task { @MainActor in
            if self.session === extendedRuntimeSession { self.session = nil }
        }
    }
}
