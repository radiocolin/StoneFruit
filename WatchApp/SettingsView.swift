import SwiftUI

struct SettingsView: View {
    let engine: PebbleEngine
    @Binding var layout: ControlLayout
    @State private var receiver = CompanionReceiver.shared
    @State private var confirmReset = false
    @AppStorage("healthEnabled") private var healthEnabled = false
    @AppStorage("weatherEnabled") private var weatherEnabled = true
    @AppStorage("screenLook") private var screenLook = ScreenLook.sharp
    @AppStorage("fillScreen") private var fillScreen = false
    @State private var focusQuietTime = FocusBridge.shared.isEnabled
    @State private var attribution: (mark: URL, legal: URL)?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Screen", selection: $screenLook) {
                        ForEach(ScreenLook.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Fill screen", isOn: $fillScreen)
                    Toggle("Sunlight colors", isOn: Binding(get: { engine.sunlight }, set: { engine.sunlight = $0 }))
                    Picker("Controls", selection: $layout) {
                        ForEach(ControlLayout.allCases) { Text($0.title).tag($0) }
                    }
                } header: {
                    Text("Display")
                } footer: {
                    if fillScreen {
                        Text("The Pebble's screen fills the watch's, losing a few pixels at its sides.")
                    }
                }
                Section {
                    Toggle("Pebble Health", isOn: $healthEnabled)
                        .onChange(of: healthEnabled) { _, on in
                            if on { engine.sensors.startHealth() } else { engine.sensors.stopHealth() }
                        }
                } header: {
                    Text("Health")
                } footer: {
                    Text("Tracks activity and sleep on the Pebble, with today's steps, calories, distance and heart rate from Apple Health.")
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
                } footer: {
                    Text("Quiet Time turns on while a Focus is on, and off when it ends.")
                }
                Section {
                    Toggle("Weather", isOn: $weatherEnabled)
                    Button("Update weather now") { WeatherService.shared.refresh(force: true) }
                    if let attribution {
                        AsyncImage(url: attribution.mark) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            Text(" Weather")
                        }
                        .frame(height: 14)
                        .accessibilityLabel("Apple Weather")
                        Link("Weather data sources", destination: attribution.legal)
                            .font(.footnote)
                    }
                } header: {
                    Text("Weather")
                } footer: {
                    Text("A forecast for your location from Apple Weather, every 30 minutes while StoneFruit is open.")
                }
                Section("iPhone") {
                    LabeledContent("Companion", value: receiver.isReachable ? "Connected" : "Not reachable")
                    Text("Staying awake: \(KeepAwake.shared.status)").font(.footnote).foregroundStyle(.secondary)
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
                    Text("PebbleOS \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") — open source from Core Devices, running natively on Apple Watch.")
                }
            }
            .navigationTitle("StoneFruit")
            .task { attribution = await AppleWeather.attribution() }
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
