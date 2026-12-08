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
                Picker("Screen", selection: text(WatchAppKeys.screenLook)) {
                    Text("Sharp").tag("sharp")
                    Text("Pebble LCD").tag("lcd")
                    Text("Raw pixels").tag("pixels")
                }
                Toggle("Fill screen", isOn: bool(WatchAppKeys.fillScreen))
                Toggle("Sunlight colors", isOn: bool(WatchAppKeys.sunlight))
                Picker("Controls", selection: text(WatchAppKeys.controlLayout)) {
                    Text("Pebble buttons").tag("bezel")
                    Text("Full screen").tag("fullscreen")
                }
            } header: {
                Text("Display")
            } footer: {
                Text("Fill screen fills the watch's screen with the Pebble's, losing a few pixels at its sides.")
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
