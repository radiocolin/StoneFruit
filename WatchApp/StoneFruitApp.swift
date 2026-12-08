import SwiftUI
import WatchKit

@main
struct StoneFruitApp: App {
    @WKApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        PebbleEngine.shared.sensors.refresh()
                        PebbleEngine.shared.phone.sendTime()
                    }
                }
        }
    }
}

final class AppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        Task { @MainActor in
            PebbleEngine.shared.start()
            CompanionReceiver.shared.activate()
            #if DEBUG
            setvbuf(stdout, nil, _IOLBF, 0)
            DebugCommands.start()
            #endif
        }
    }
}
