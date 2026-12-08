import Foundation
import Intents
import PebbleOS

/// Quiet Time follows the watch's Focus: on while a Focus is on, off when it ends. watchOS
/// tells apps only whether a Focus is on, not which. Quiet Time turned on by hand on the Pebble
/// is left alone.
@MainActor
final class FocusBridge {
    static let shared = FocusBridge()
    static let enabledKey = "focusQuietTime"
    /// Whether Quiet Time is on because of a Focus.
    private static let setKey = "focusQuietTime.set"

    private var timer: Timer?

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    /// Turns following Focus on, asking for access to the Focus status. Returns whether it is on.
    func enable() async -> Bool {
        let status = await withCheckedContinuation { c in
            INFocusStatusCenter.default.requestAuthorization { c.resume(returning: $0) }
        }
        let on = status == .authorized
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { start() }
        return on
    }

    func disable() {
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        timer?.invalidate()
        timer = nil
        if UserDefaults.standard.bool(forKey: Self.setKey) {
            UserDefaults.standard.set(false, forKey: Self.setKey)
            pbl_embed_set_do_not_disturb(false)
        }
    }

    /// Checks now and each minute while StoneFruit runs: watchOS doesn't announce changes.
    func start() {
        guard isEnabled else { return }
        check()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { FocusBridge.shared.check() }
        }
    }

    func check() {
        guard isEnabled, INFocusStatusCenter.default.authorizationStatus == .authorized,
              let focused = INFocusStatusCenter.default.focusStatus.isFocused else { return }
        let set = UserDefaults.standard.bool(forKey: Self.setKey)
        if focused && !set {
            UserDefaults.standard.set(true, forKey: Self.setKey)
            pbl_embed_set_do_not_disturb(true)
        } else if !focused && set {
            UserDefaults.standard.set(false, forKey: Self.setKey)
            pbl_embed_set_do_not_disturb(false)
        }
    }
}
