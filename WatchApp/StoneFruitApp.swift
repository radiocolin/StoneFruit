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
                    PebbleEngine.shared.scenePhaseChanged(phase)
                }
        }
    }
}

final class AppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        CrashReports.install()
        ControlLayout.migrate()
        Task { @MainActor in
            PebbleEngine.shared.start()
            CompanionReceiver.shared.activate()
            #if DEBUG
            setvbuf(stdout, nil, _IOLBF, 0)
            #endif
            #if DEBUG && targetEnvironment(simulator)
            DebugCommands.start()
            #endif
        }
    }
}
