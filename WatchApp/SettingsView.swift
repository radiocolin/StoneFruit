import SwiftUI
import WeatherKit

struct SettingsView: View {
    let engine: PebbleEngine
    @Binding var layout: ControlLayout
    @State private var receiver = CompanionReceiver.shared
    @State private var confirmReset = false
    @AppStorage("healthEnabled") private var healthEnabled = false
    @AppStorage(WatchAppKeys.weather) private var weatherEnabled = true
    @AppStorage(WatchAppKeys.weatherPins) private var weatherPins = true
    @AppStorage("screenLook") private var screenLook = ScreenLook.sharp
    @AppStorage("screenSize") private var screenSize = ScreenSize.fit
    @State private var focusQuietTime = FocusBridge.shared.isEnabled
    @State private var attribution: WeatherAttribution?

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        Picker("Buttons", selection: $layout) {
                            ForEach(ControlLayout.allCases) { Text($0.title).tag($0) }
                        }
                        if layout != .bezel {
                            Picker("Size", selection: $screenSize) {
                                ForEach(ScreenSize.allCases) { Text($0.title).tag($0) }
                            }
                        }
                    } header: {
                        Text("Display")
                    } footer: {
                        if layout == .fullscreen {
                            Text("Hold the bottom-left corner for settings.")
                        }
                    }
                    Section {
                        Toggle("Raw pixels", isOn: Binding(get: { screenLook == .pixels },
                                                           set: { screenLook = $0 ? .pixels : .sharp }))
                        Toggle("Sunlight colors", isOn: Binding(get: { engine.sunlight }, set: { engine.sunlight = $0 }))
                    }
                    Section {
                        Toggle("Pebble Health", isOn: $healthEnabled)
                            .id("Pebble Health")
                            .onChange(of: healthEnabled) { _, on in
                                if on { engine.sensors.startHealth() } else { engine.sensors.stopHealth() }
                            }
                    } header: {
                        Text("Health")
                    }
                    Section {
                        Toggle("Quiet Time follows Focus", isOn: $focusQuietTime)
                            .onChange(of: focusQuietTime) { _, on in
                                guard on != FocusBridge.shared.isEnabled else { return }
                                if on {
                                    Task { focusQuietTime = await FocusBridge.shared.enable() }
                                } else {
                                    FocusBridge.shared.disable()
                                }
                            }
                    }
                    Section {
                        Toggle("Weather", isOn: $weatherEnabled)
                            .onChange(of: weatherEnabled) { WeatherService.shared.settingsChanged() }
                        if weatherEnabled {
                            Toggle("Weather on timeline", isOn: $weatherPins)
                                .onChange(of: weatherPins) { WeatherService.shared.settingsChanged() }
                        }
                    } footer: {
                        // Apple Weather's mark and its legal page, as WeatherKit requires.
                        if let attribution {
                            Link(destination: attribution.legalPageURL) {
                                AsyncImage(url: attribution.combinedMarkDarkURL) { image in
                                    image.resizable().scaledToFit()
                                } placeholder: {
                                    Text(" Weather")
                                }
                                .frame(height: 11)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Apple Weather data sources")
                        }
                    }
                    Section("iPhone") {
                        LabeledContent("Companion", value: receiver.isReachable ? "Connected" : "Not reachable")
                        if let last = receiver.lastEvent {
                            Text(last).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Section("Diagnostics") {
                        NavigationLink("PebbleOS console") { ConsoleView(engine: engine) }
                    }
                    Section {
                        Button("Factory reset", role: .destructive) { confirmReset = true }
                    } footer: {
                        Text("PebbleOS \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                    }
                }
                #if DEBUG && targetEnvironment(simulator)
                .task {
                    if let row = DebugCommands.settingsRow {
                        try? await Task.sleep(for: .milliseconds(600))
                        withAnimation { proxy.scrollTo(row, anchor: .top) }
                    }
                }
                #endif
            }
            .navigationTitle("StoneFruit")
            .task { attribution = await WeatherPlugin.attribution() }
            .confirmationDialog("Erase the Pebble's flash? Apps and settings are lost; StoneFruit closes.",
                                isPresented: $confirmReset) {
                Button("Erase", role: .destructive) {
                    PebbleEngine.eraseFlash()
                    exit(0)
                }
            }
        }
    }
}

struct ConsoleView: View {
    let engine: PebbleEngine

    var body: some View {
        ScrollViewReader { proxy in
            List(Array(engine.consoleLines.enumerated()), id: \.offset) { item in
                Text(item.element)
                    .font(.system(size: 9, design: .monospaced))
                    .id(item.offset)
            }
            .onAppear { proxy.scrollTo(engine.consoleLines.count - 1, anchor: .bottom) }
        }
        .navigationTitle("Console")
    }
}
