import SwiftUI
import WeatherKit

/// PebbleOS's own settings, edited on the iPhone. Each control reads the value the watch reported,
/// or the firmware's default, and writes the firmware's encoding of the new one.
struct PebbleSettingsView: View {
    @State private var settings = PebbleSettings.shared
    @State private var library = AppLibrary.shared
    @State private var link = WatchLink.shared
    @State private var weather: WeatherAttribution?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            if !settings.loaded {
                Section {
                    Label("Open StoneFruit on your watch to load its settings.", systemImage: "applewatch")
                        .foregroundStyle(.secondary)
                }
            } else if link.connection != .connected {
                Section {
                    Label("Changes apply when StoneFruit is next open on your watch.", systemImage: "clock")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section("Time & units") {
                Toggle("24-hour time", isOn: bool("clock24h", false))
                Picker("Distance", selection: int("unitsDistance", 1)) {
                    Text("Kilometers").tag(0)
                    Text("Miles").tag(1)
                }
                Picker("Temperature", selection: int("unitsTemperature", 0)) {
                    Text("Same as distance").tag(0)
                    Text("Celsius").tag(1)
                    Text("Fahrenheit").tag(2)
                }
                Picker("Wind speed", selection: int("unitsWind", 0)) {
                    Text("Same as distance").tag(0)
                    Text("km/h").tag(1)
                    Text("mph").tag(2)
                    Text("m/s").tag(3)
                    Text("Knots").tag(4)
                }
            }

            Section("Display") {
                Picker("Text size", selection: int("systemTextSize", 2)) {
                    Text("Medium").tag(1)
                    Text("Large").tag(2)
                    Text("Extra large").tag(3)
                }
                Picker("Dark mode", selection: int("darkMode", 0)) {
                    Text("Off").tag(0)
                    Text("On").tag(1)
                    Text("Scheduled").tag(2)
                }
                if settings.int("darkMode", default: 0) == 2 {
                    ScheduleRows(key: "darkModeSchedule", defaultValue: [19, 0, 7, 0], settings: settings)
                }
                ColorRow(title: "Accent color", key: "themeHighlightColor", defaultValue: 0b1100_1011, settings: settings)
                Toggle("Menus wrap around", isOn: bool("menuScrollWrapAround", false))
                Picker("Vibrate when scrolling", selection: int("menuScrollVibeBehavior", 0)) {
                    Text("Never").tag(0)
                    Text("When wrapping around").tag(1)
                    Text("At the ends").tag(2)
                }
                Picker("Older apps", selection: int("legacyAppRenderMode", 1)) {
                    Text("Original size").tag(0)
                    Text("Fill the screen").tag(1)
                    Text("Fill the screen, smoothed").tag(2)
                }
            }

            Section {
                Toggle("Touch", isOn: bool("touchEnabled", true))
                Toggle("Touch in menus", isOn: bool("touchNavMenuEnabled", true))
                    .disabled(!settings.bool("touchEnabled", default: true))
            } header: {
                Text("Touch")
            }

            Section("Notifications") {
                Picker("Alerts", selection: int("mask", 15)) {
                    Text("All").tag(15)
                    Text("Phone calls only").tag(2)
                    Text("Off").tag(0)
                }
                Picker("Show for", selection: int("notifWindowTimeout", 180_000, width: 4)) {
                    Text("15 seconds").tag(15_000)
                    Text("30 seconds").tag(30_000)
                    Text("1 minute").tag(60_000)
                    Text("3 minutes").tag(180_000)
                    Text("10 minutes").tag(600_000)
                    Text("Until dismissed").tag(Int(UInt32.max))
                }
                Picker("Text size", selection: int("notifTextSize", 2)) {
                    Text("Medium").tag(1)
                    Text("Large").tag(2)
                    Text("Extra large").tag(3)
                }
                Picker("Design", selection: int("notifDesignStyle", 0)) {
                    Text("Classic").tag(0)
                    Text("Flat black").tag(1)
                }
                Picker("Status bar", selection: int("notifStatusBarStyle", 0)) {
                    Text("Standard").tag(0)
                    Text("Bold").tag(1)
                    Text("Large").tag(2)
                    Text("Extra large").tag(3)
                    Text("Huge").tag(4)
                }
                Picker("Group by app", selection: int("notifGroupingRange", 0)) {
                    Text("Never").tag(0)
                    Text("Within a day").tag(1)
                    Text("Within a week").tag(2)
                    Text("Always").tag(3)
                }
                Toggle("Vibrate after the animation", isOn: bool("notifVibeDelay", true))
            }

            Section("Vibrations") {
                Picker("Strength", selection: int("vibeIntensity", 2)) {
                    Text("Low").tag(0)
                    Text("Medium").tag(1)
                    Text("High").tag(2)
                }
                VibePicker(title: "Notifications", key: "vibeScoreNotifications", defaultValue: 9,
                           options: VibePicker.notifications, settings: settings)
                VibePicker(title: "Phone calls", key: "vibeScoreIncomingCalls", defaultValue: 8,
                           options: VibePicker.calls, settings: settings)
                VibePicker(title: "Alarms", key: "vibeScoreAlarms", defaultValue: 11,
                           options: VibePicker.alarms, settings: settings)
                VibePicker(title: "Hourly", key: "vibeScoreHourly", defaultValue: 1,
                           options: VibePicker.notifications, settings: settings)
                VibePicker(title: "Phone disconnected", key: "vibeScoreOnDisconnect", defaultValue: 1,
                           options: VibePicker.disconnect, settings: settings)
            }

            Section {
                Toggle("Quiet Time now", isOn: bool("dndManuallyEnabled", false))
                Toggle("During calendar events", isOn: bool("dndSmartEnabled", false))
                Toggle("Weekdays", isOn: bool("dndWeekdayScheduleEnabled", false))
                if settings.bool("dndWeekdayScheduleEnabled", default: false) {
                    ScheduleRows(key: "dndWeekdaySchedule", defaultValue: [0, 0, 6, 0], settings: settings)
                }
                Toggle("Weekends", isOn: bool("dndWeekendScheduleEnabled", false))
                if settings.bool("dndWeekendScheduleEnabled", default: false) {
                    ScheduleRows(key: "dndWeekendSchedule", defaultValue: [0, 0, 6, 0], settings: settings)
                }
                Picker("Notifications", selection: dndNotifications) {
                    Text("Show silently").tag(1)
                    Text("Show, then dismiss").tag(2)
                    Text("Hide").tag(0)
                }
                Picker("Let through", selection: int("dndInterruptionsMask", 0)) {
                    Text("Nothing").tag(0)
                    Text("Phone calls").tag(2)
                }
            } header: {
                Text("Quiet Time")
            }

            Section("Timeline") {
                Toggle("Timeline peek", isOn: bool("timelineQuickViewEnabled", true))
                Picker("Show events", selection: int("timelineQuickViewBeforeTimeMin", 10, width: 2)) {
                    Text("5 minutes before").tag(5)
                    Text("10 minutes before").tag(10)
                    Text("15 minutes before").tag(15)
                    Text("30 minutes before").tag(30)
                }
                .disabled(!settings.bool("timelineQuickViewEnabled", default: true))
            }

            Section {
                Toggle("Activity insights", isOn: activityByte(5)).disabled(!healthTracking)
                Toggle("Sleep insights", isOn: activityByte(6)).disabled(!healthTracking)
                Picker("Insight style", selection: int("activityInsightsStyle", 0)) {
                    Text("Standard").tag(0)
                    Text("Playful").tag(1)
                }
                DatePicker("Daily summary", selection: minuteOfDay("activitySummaryMinute", 20 * 60 + 30),
                           displayedComponents: .hourAndMinute)
            } header: {
                Text("Pebble Health")
            } footer: {
                if !healthTracking { Text("Turn on Pebble Health under Apple Watch.") }
            }

            Section("Music") {
                Toggle("Volume controls", isOn: bool("musicShowVolumeControls", true))
                Toggle("Progress bar", isOn: bool("musicShowProgressBar", true))
                Toggle("Album art", isOn: bool("musicShowAlbumArt", false))
            }

            Section {
                QuickLaunchPicker(title: "Press Up", key: "qlSingleClickUp", settings: settings, library: library,
                                  defaultApp: QuickLaunchPicker.health)
                QuickLaunchPicker(title: "Press Down", key: "qlSingleClickDown", settings: settings, library: library,
                                  defaultApp: QuickLaunchPicker.timeline)
            } header: {
                Text("Watchface Buttons")
            }

            Section {
                QuickLaunchPicker(title: "Hold Up", key: "qlUp", settings: settings, library: library)
                QuickLaunchPicker(title: "Hold Select", key: "qlSelect", settings: settings, library: library)
                QuickLaunchPicker(title: "Hold Down", key: "qlDown", settings: settings, library: library)
                QuickLaunchPicker(title: "Hold Back", key: "qlBack", settings: settings, library: library,
                                  defaultApp: QuickLaunchPicker.quietTime)
            } header: {
                Text("Quick Launch")
            }

            Section {
                QuickLaunchPicker(title: "Back + Up", key: "qlComboBackUp", settings: settings, library: library)
                QuickLaunchPicker(title: "Up + Down", key: "qlComboUpDown", settings: settings, library: library)
            } header: {
                Text("Button Combos")
            }

            // Apple Weather's mark and its legal page, as WeatherKit requires.
            if let weather {
                Section {
                    Link(destination: weather.legalPageURL) {
                        AsyncImage(url: colorScheme == .dark ? weather.combinedMarkDarkURL : weather.combinedMarkLightURL) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            Text(" Weather")
                        }
                        .frame(height: 16)
                    }
                    .accessibilityLabel("Apple Weather data sources")
                }
            }
        }
        .task { weather = await WeatherPlugin.attribution() }
        .navigationTitle("Pebble Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Quiet Time notifications: hidden (0), shown (1), or shown and dismissed by themselves (2).
    private var dndNotifications: Binding<Int> {
        Binding(get: {
            if settings.int("dndShowNotifications", default: 1) == 0 { return 0 }
            return settings.bool("dndAutoDismiss", default: false) ? 2 : 1
        }, set: { v in
            settings.set("dndShowNotifications", int: v == 0 ? 0 : 1)
            settings.set("dndAutoDismiss", bool: v == 2)
        })
    }

    private var healthTracking: Bool {
        let b = settings.values["activityPreferences"].map { [UInt8]($0) } ?? []
        return b.count == 9 && b[4] != 0
    }

    /// A flag in ActivitySettings: height, weight (int16 each), tracking, activity insights,
    /// sleep insights, age, gender.
    private func activityByte(_ at: Int) -> Binding<Bool> {
        let fallback: [UInt8] = [0x54, 0x06, 0x73, 0x02, 0, 0, 0, 30, 0]
        return Binding(get: {
            let b = settings.bytes("activityPreferences", default: fallback)
            return b.count > at && b[at] != 0
        }, set: { on in
            var b = settings.bytes("activityPreferences", default: fallback)
            guard b.count > at else { return }
            b[at] = on ? 1 : 0
            settings.write("activityPreferences", Data(b))
        })
    }

    /// A minute of the day, little-endian uint16.
    private func minuteOfDay(_ key: String, _ fallback: Int) -> Binding<Date> {
        Binding(get: {
            let m = settings.int(key, default: fallback)
            return Calendar.current.date(from: DateComponents(hour: m / 60, minute: m % 60)) ?? Date()
        }, set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            settings.set(key, int: (c.hour ?? 0) * 60 + (c.minute ?? 0), width: 2)
        })
    }

    private func bool(_ key: String, _ value: Bool) -> Binding<Bool> {
        Binding(get: { settings.bool(key, default: value) }, set: { settings.set(key, bool: $0) })
    }

    private func int(_ key: String, _ value: Int, width: Int = 1) -> Binding<Int> {
        Binding(get: { settings.int(key, default: value) }, set: { settings.set(key, int: $0, width: width) })
    }
}

/// A from–to time range stored as four bytes: from hour, from minute, to hour, to minute.
private struct ScheduleRows: View {
    let key: String
    let defaultValue: [UInt8]
    let settings: PebbleSettings

    var body: some View {
        DatePicker("From", selection: binding(0), displayedComponents: .hourAndMinute)
        DatePicker("To", selection: binding(2), displayedComponents: .hourAndMinute)
    }

    private func binding(_ at: Int) -> Binding<Date> {
        Binding(get: {
            let b = settings.bytes(key, default: defaultValue)
            return Calendar.current.date(from: DateComponents(hour: Int(b[at]), minute: Int(b[at + 1]))) ?? Date()
        }, set: { date in
            var b = settings.bytes(key, default: defaultValue)
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            b[at] = UInt8(c.hour ?? 0)
            b[at + 1] = UInt8(c.minute ?? 0)
            settings.write(key, Data(b))
        })
    }
}

/// A Pebble colour (GColor8: 0b11RRGGBB) from a palette of the ones that read well as accents.
private struct ColorRow: View {
    let title: String
    let key: String
    let defaultValue: Int
    let settings: PebbleSettings

    private static let palette = ["vividcerulean", "blue", "blueMoon", "pictonblue", "cyan", "jaegergreen",
                                  "islamicgreen", "green", "brightgreen", "chromeyellow", "yellow",
                                  "orange", "red", "folly", "magenta", "purple", "vividviolet", "lightgray"]
        .compactMap { name in TimelineTables.colors[name.lowercased()].map { (name, Int($0)) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 9), spacing: 8) {
                ForEach(Self.palette, id: \.1) { _, value in
                    let selected = settings.int(key, default: defaultValue) == value
                    Circle()
                        .fill(Self.color(value))
                        .frame(height: 28)
                        .overlay(Circle().strokeBorder(.primary, lineWidth: selected ? 2.5 : 0).padding(-3))
                        .onTapGesture { settings.set(key, int: value) }
                        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
        .padding(.vertical, 4)
    }

    static func color(_ v: Int) -> Color {
        func c(_ shift: Int) -> Double { Double((v >> shift) & 3) / 3 }
        return Color(red: c(4), green: c(2), blue: c(0))
    }
}

/// A vibration pattern (VibeScoreId, vibes.def) for one kind of alert.
private struct VibePicker: View {
    let title: String
    let key: String
    let defaultValue: Int
    let options: [(Int, String)]
    let settings: PebbleSettings

    static let common: [(Int, String)] = [(8, "Pulse"), (9, "Nudge Nudge"), (10, "Jackhammer"), (12, "Mario"),
                                          (15, "Double Pulse"), (16, "Pebble Morse"), (17, "Heartbeat"),
                                          (18, "Double Tap"), (19, "Wave"), (20, "Imperial")]
    static let notifications = [(1, "Off"), (2, "Standard – Low"), (4, "Standard – High")] + common
    static let disconnect = [(1, "Off"), (2, "Standard – Low"), (4, "Standard – High")]
    static let calls = [(1, "Off"), (3, "Standard – Low"), (5, "Standard – High")] + common
    static let alarms = [(3, "Standard – Low"), (5, "Standard – High"), (11, "Reveille"), (14, "Gentle")] + common

    var body: some View {
        Picker(title, selection: Binding(get: { settings.int(key, default: defaultValue) },
                                         set: { settings.set(key, int: $0) })) {
            ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
        }
    }
}

/// The app a long press opens: QuickLaunchPreference, an enabled flag then the app's UUID.
private struct QuickLaunchPicker: View {
    let title: String
    let key: String
    let settings: PebbleSettings
    let library: AppLibrary
    var defaultApp: UUID?

    static let quietTime = UUID(uuidString: "2220D805-CF9A-4E12-92B9-5CA778AFF6BB")!
    static let health = UUID(uuidString: "36D8C6ED-4C83-4FA1-A9E2-8F12DC941F8C")!
    static let timeline = UUID(uuidString: "79C76B48-6111-4E80-8DEB-3119EEBEF33E")!
    static let systemApps: [(String, UUID)] = [
        ("Quiet Time toggle", quietTime),
        ("Health", UUID(uuidString: "36D8C6ED-4C83-4FA1-A9E2-8F12DC941F8C")!),
        ("Timeline", UUID(uuidString: "79C76B48-6111-4E80-8DEB-3119EEBEF33E")!),
        ("Music", UUID(uuidString: "1F03293D-47AF-4F28-B960-F2B02A6DD757")!),
        ("Notifications", UUID(uuidString: "B2CAE818-10F8-46DF-AD2B-98AD2254A3C1")!),
        ("Weather", UUID(uuidString: "61B22BC8-1E29-460D-A236-3FE409A439FF")!),
        ("Alarms", UUID(uuidString: "67A32D95-EF69-46D4-A0B9-854CC62F97F9")!),
        ("Workout", UUID(uuidString: "FEF82C82-7176-4E22-88DE-35A3FC18D43F")!),
        ("Watchfaces", UUID(uuidString: "18E443CE-38FD-47C8-84D5-6D0C775FBE55")!),
    ]

    var body: some View {
        Picker(title, selection: Binding(get: { current }, set: { save($0) })) {
            Text("Nothing").tag(UUID?.none)
            Section("PebbleOS") {
                ForEach(Self.systemApps, id: \.1) { Text($0.0).tag(UUID?.some($0.1)) }
            }
            let apps = library.apps.filter { !$0.isWatchface }
            if !apps.isEmpty {
                Section("Your apps") {
                    ForEach(apps) { Text($0.name).tag(UUID?.some($0.uuid)) }
                }
            }
        }
    }

    private var current: UUID? {
        guard let d = settings.values[key], d.count == 17 else { return defaultApp }
        let b = [UInt8](d)
        guard b[0] != 0 else { return nil }
        return UUID(uuid: (b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15], b[16]))
    }

    private func save(_ uuid: UUID?) {
        var d = Data([uuid == nil ? 0 : 1])
        d.append(withUnsafeBytes(of: (uuid ?? UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))).uuid) { Data($0) })
        settings.write(key, d)
    }
}
