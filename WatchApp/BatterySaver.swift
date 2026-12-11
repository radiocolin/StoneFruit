import Foundation
import PebbleOS

/// Battery saver follows watchOS Low Power Mode: watchfaces tick once a minute instead of once
/// a second, and the screen is redrawn at most a few times a second. Watchfaces also tick once a
/// minute while the screen is dimmed.
@MainActor
final class BatterySaver {
    static let shared = BatterySaver()
    private(set) var isOn = false

    func start() {
        apply()
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil,
                                               queue: .main) { _ in
            Task { @MainActor in BatterySaver.shared.apply() }
        }
    }

    /// Debug builds can force it on or off; nil follows Low Power Mode.
    var forced: Bool? { didSet { apply() } }

    /// The screen is dimmed (wrist down, Always On).
    var dimmed = false { didSet { if dimmed != oldValue { apply() } } }

    private func apply() {
        isOn = forced ?? ProcessInfo.processInfo.isLowPowerModeEnabled
        pbl_embed_set_battery_saver(isOn || dimmed)
    }
}
