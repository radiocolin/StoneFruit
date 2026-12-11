import SwiftUI

/// StoneFruit's own settings on the Apple Watch, as under the gear there.
struct WatchAppSettingsView: View {
    @State private var settings = PebbleSettings.shared

    private func bool(_ key: String) -> Binding<Bool> {
        Binding(get: { settings.app[key] as? Bool ?? false }, set: { settings.setApp(key, $0) })
    }

    private func text(_ key: String) -> Binding<String> {
        Binding(get: { settings.app[key] as? String ?? "" }, set: { settings.setApp(key, $0) })
    }

    var body: some View {
        Form {
            Section {
                Picker("Buttons", selection: text(WatchAppKeys.controlLayout)) {
                    Text("Beside the screen").tag("bezel")
                    Text("Over the screen").tag("over")
                    Text("Hidden").tag("fullscreen")
                }
            } header: {
                Text("Display")
            } footer: {
                if settings.app[WatchAppKeys.controlLayout] as? String == "fullscreen" {
                    Text("Hold the bottom-left corner for settings.")
                }
            }
            Section {
                Toggle("Raw pixels", isOn: Binding(get: { settings.app[WatchAppKeys.screenLook] as? String == "pixels" },
                                                   set: { settings.setApp(WatchAppKeys.screenLook, $0 ? "pixels" : "sharp") }))
                Toggle("Sunlight colors", isOn: bool(WatchAppKeys.sunlight))
            }
            Section {
                Toggle("Pebble Health", isOn: bool(WatchAppKeys.health))
            } header: {
                Text("Health")
            } footer: {
                Text("Tracks activity and sleep on the Pebble, with today's steps, calories, distance and heart rate from Apple Health. The first time, allow access on the watch.")
            }
            Section {
                Toggle("Quiet Time follows Focus", isOn: bool(WatchAppKeys.focusQuietTime))
            } footer: {
                Text("Quiet Time turns on while a Focus is on, and off when it ends. The first time, allow access on the watch.")
            }
            Section {
                Toggle("Weather", isOn: bool(WatchAppKeys.weather))
                Button("Update weather now") {
                    WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.weatherRefresh])
                }
            } header: {
                Text("Weather")
            } footer: {
                Text("A forecast for your location from Apple Weather, every 30 minutes while StoneFruit is open.")
            }
        }
        .navigationTitle("Apple Watch")
    }
}
