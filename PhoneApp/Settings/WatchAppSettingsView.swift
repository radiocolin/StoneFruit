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
                if settings.app[WatchAppKeys.controlLayout] as? String ?? "bezel" != "bezel" {
                    Picker("Size", selection: text(WatchAppKeys.screenSize)) {
                        Text("Fit").tag("fit")
                        Text("Fill").tag("fill")
                    }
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
                Text("Allow access on the watch the first time.")
            }
            Section {
                Toggle("Quiet Time follows Focus", isOn: bool(WatchAppKeys.focusQuietTime))
            } footer: {
                Text("Allow access on the watch the first time.")
            }
            Section {
                Toggle("Weather", isOn: bool(WatchAppKeys.weather))
                if settings.app[WatchAppKeys.weather] as? Bool ?? true {
                    Toggle("Weather on timeline", isOn: bool(WatchAppKeys.weatherPins))
                }
            }
        }
        .navigationTitle("Apple Watch")
    }
}
