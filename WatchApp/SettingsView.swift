import SwiftUI

struct SettingsView: View {
    let engine: PebbleEngine
    @Binding var layout: ControlLayout
    @State private var receiver = CompanionReceiver.shared
    @State private var confirmReset = false
    @AppStorage("healthEnabled") private var healthEnabled = false
    @AppStorage("weatherEnabled") private var weatherEnabled = true
    @AppStorage("screenLook") private var screenLook = ScreenLook.sharp

    var body: some View {
        NavigationStack {
            List {
                Section("Display") {
                    Picker("Screen", selection: $screenLook) {
                        ForEach(ScreenLook.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Sunlight colors", isOn: Binding(get: { engine.sunlight }, set: { engine.sunlight = $0 }))
                    Picker("Controls", selection: $layout) {
                        ForEach(ControlLayout.allCases) { Text($0.title).tag($0) }
                    }
                }
                Section {
                    Toggle("Apple Health", isOn: $healthEnabled)
                        .onChange(of: healthEnabled) { _, on in
                            if on { engine.sensors.startHealth() }
                        }
                } header: {
                    Text("Pebble Health")
                } footer: {
                    Text("Shows today's steps, calories, distance and heart rate in Pebble Health.")
                }
                Section {
                    Toggle("Weather", isOn: $weatherEnabled)
                    Button("Update weather now") { WeatherService.shared.refresh(force: true) }
                } header: {
                    Text("Weather")
                } footer: {
                    Text("Your location goes to Open-Meteo for a forecast, every 30 minutes while StoneFruit is open.")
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
                    Text("PebbleOS \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") — open source from Core Devices, running natively on Apple Watch.")
                }
            }
            .navigationTitle("StoneFruit")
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
