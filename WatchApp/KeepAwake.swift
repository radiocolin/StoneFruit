import Foundation
import Observation
import WatchKit

/// Keeps StoneFruit running, and the iPhone connected, after the screen dims while there's work
/// with the iPhone: StoneFruit open there, or an app arriving. watchOS cannot keep an app's screen
/// lit, but an extended runtime session (self-care, up to 10 minutes, `WKBackgroundModes` in the
/// watch app's Info.plist) keeps it running when the wrist drops.
///
/// A session can only start while StoneFruit is on screen, so one is started every time it
/// becomes active, ready for the screen dimming. Once dimmed, it's let go at once unless
/// something has asked to `hold`, and then when the hold runs out.
@MainActor @Observable
final class KeepAwake: NSObject, WKExtendedRuntimeSessionDelegate {
    static let shared = KeepAwake()

    /// What the session is doing, for Settings.
    private(set) var status = "Not started"

    @ObservationIgnored private var session: WKExtendedRuntimeSession?
    @ObservationIgnored private var until = Date.distantPast
    @ObservationIgnored private var expiry: Timer?
    @ObservationIgnored private var active = false

    /// StoneFruit is on screen: start a session, so that dimming doesn't stop it.
    func becameActive() {
        active = true
        expiry?.invalidate()
        expiry = nil
        start()
    }

    /// The screen dimmed, or StoneFruit went behind something else.
    func resignedActive() {
        active = false
        hold(for: 0)
    }

    /// Nothing more to wait for: if the screen is dimmed, StoneFruit suspends now.
    func letGo() {
        until = .distantPast
        if !active {
            expiry?.invalidate()
            expired()
        }
    }

    /// Stays running at least @p seconds more, as long as the session lasts.
    func hold(for seconds: TimeInterval = 45) {
        until = max(until, Date().addingTimeInterval(seconds))
        if session == nil, active { start() }
        guard !active else { return }
        expiry?.invalidate()
        expiry = Timer.scheduledTimer(withTimeInterval: max(1, until.timeIntervalSinceNow), repeats: false) { _ in
            MainActor.assumeIsolated { self.expired() }
        }
    }

    private func start() {
        if let s = session, s.state == .running || s.state == .notStarted { return }
        let s = WKExtendedRuntimeSession()
        s.delegate = self
        session = s
        s.start()
    }

    private func expired() {
        guard !active, Date() >= until else { return }
        expiry = nil
        if let s = session, s.state == .running { s.invalidate() }
        session = nil
        status = "Let go \(Self.time(Date()))"
    }

    private static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    nonisolated func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        let end = extendedRuntimeSession.expirationDate
        Task { @MainActor in
            self.status = end.map { "Running until \(Self.time($0))" } ?? "Running"
            #if DEBUG
            print("keepawake: \(self.status)")
            #endif
        }
    }

    nonisolated func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    nonisolated func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession,
                                            didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
                                            error: Error?) {
        let why: String
        switch reason {
        case .none: why = "ended"
        case .expired: why = "used its 10 minutes"
        case .resignedFrontmost: why = "StoneFruit left the screen"
        case .suppressedBySystem: why = "watchOS didn't allow it"
        case .sessionInProgress: why = "another session was running"
        case .error: why = error.map { "error: \($0.localizedDescription)" } ?? "error"
        @unknown default: why = "reason \(reason.rawValue)"
        }
        let expiredWhileUp = reason == .expired
        Task { @MainActor in
            guard self.session === extendedRuntimeSession else { return }
            self.session = nil
            self.status = "Stopped \(Self.time(Date())): \(why)"
            #if DEBUG
            print("keepawake: \(self.status)")
            #endif
            // A long look at the screen uses up a session: start the next one for the dimming.
            if expiredWhileUp && self.active { self.start() }
        }
    }
}
