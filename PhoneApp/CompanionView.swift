import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    let link: WatchLink
    @State private var updater = AppUpdater.shared
    // A -StoneFruitTab store|apps|watch launch argument opens on that tab, for screenshots.
    @State private var tab = UserDefaults.standard.string(forKey: "StoneFruitTab") ?? "store"

    var body: some View {
        TabView(selection: $tab) {
            StoreView().tabItem { Label("Store", systemImage: "storefront") }.tag("store")
            MyAppsView(link: link)
                .tabItem { Label("My Apps", systemImage: "square.grid.2x2") }
                .badge(updater.available.count)
                .tag("apps")
            WatchView(link: link).tabItem { Label("Watch", systemImage: "applewatch") }.tag("watch")
        }
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                if let sending = link.sending {
                    Banner(symbol: "applewatch.radiowaves.left.and.right", text: "Installing \(sending.name)…",
                           progress: sending.progress)
                }
                if let toast = link.toast {
                    Banner(symbol: toast.symbol, text: toast.text)
                }
            }
            .padding(.top, 4)
            .animation(.spring(duration: 0.3), value: link.toast)
            .animation(.spring(duration: 0.3), value: link.sending?.name)
        }
    }
}

struct Banner: View {
    let symbol: String
    let text: String
    var progress: Double?

    var body: some View {
        VStack(spacing: 6) {
            Label(text, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
            if let progress {
                ProgressView(value: progress).frame(width: 160)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .capsule)
        .shadow(radius: 6, y: 2)
        .padding(.horizontal)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - My Apps

struct MyAppsView: View {
    let link: WatchLink
    @State private var library = AppLibrary.shared
    @State private var updater = AppUpdater.shared
    @State private var sync = WatchSync.shared
    @State private var importing = false
    @State private var arranging = false

    var body: some View {
        NavigationStack {
            List {
                if !updater.available.isEmpty {
                    Section("Updates") {
                        // Their own ids: these apps are listed again below, and a list's rows must
                        // all differ.
                        ForEach(library.apps.filter { updater.available[$0.uuid] != nil },
                                id: \.updateRowID) { app in
                            HStack {
                                LibraryRow(app: app)
                                Spacer()
                                Button("Update") { Task { await updater.update(app) } }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            }
                        }
                    }
                }
                ForEach(LibraryKind.allCases, id: \.self) { kind in
                    let apps = library.apps.filter { kind.contains($0) }
                    if !apps.isEmpty {
                        Section(kind.rawValue) {
                            ForEach(apps) { app in
                                NavigationLink(value: app) { LibraryRow(app: app) }
                                    // By the app, not its row: rows move while a delete animates.
                                    .swipeActions {
                                        Button("Delete", systemImage: "trash", role: .destructive) {
                                            link.remove(app)
                                        }
                                    }
                            }
                        }
                    }
                }
                let watchOnly = sync.watchOnly
                if !watchOnly.isEmpty {
                    Section {
                        ForEach(watchOnly) { app in
                            HStack(spacing: 12) {
                                Image(systemName: app.isWatchface ? "clock" : "app")
                                    .font(.system(size: 15))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, height: 40)
                                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name).lineLimit(1)
                                    Text([app.isWatchface ? "Watchface" : "App", app.version.map { "v\($0)" }]
                                        .compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    sync.removeFromWatch(app)
                                }
                            }
                        }
                    } header: {
                        Text("Only on your watch")
                    } footer: {
                        Text("These aren't in the store, so your iPhone has no copy. Swipe to remove one from your watch.")
                    }
                }
                let missing = library.missingBundled
                if !missing.isEmpty {
                    Section {
                        ForEach(missing) { bundled in
                            HStack {
                                IncludedIcon(uuid: bundled.uuid, isWatchface: bundled.isWatchface, size: 32)
                                Text(bundled.name)
                                Spacer()
                                Button("Add") {
                                    if let app = library.addBundled(bundled) { link.send(app) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    } header: {
                        Text("Included with StoneFruit")
                    } footer: {
                        Text("Removed from My Apps. Add puts them back on your watch.")
                    }
                }
                if library.apps.isEmpty {
                    ContentUnavailableView("No apps yet", systemImage: "applewatch",
                                           description: Text("Find watchfaces and apps in the Store, or open a .pbw file with StoneFruit."))
                }
            }
            .navigationTitle("My Apps")
            .navigationDestination(for: PebbleApp.self) { app in LibraryAppView(app: app, link: link) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Arrange") { arranging = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        importing = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Import a .pbw file")
                }
            }
            .refreshable { await updater.check(force: true) }
            .sheet(isPresented: $arranging) { ArrangeView() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pbw, .zip, .data],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { urls.forEach(link.importPBW) }
            }
        }
    }
}

enum LibraryKind: String, CaseIterable {
    case watchfaces = "Watchfaces", apps = "Apps", plugins = "Plugins"

    func contains(_ app: PebbleApp) -> Bool {
        switch self {
        case .watchfaces: return app.isWatchface && !app.isPluginOnly
        case .apps: return !app.isWatchface && !app.isPluginOnly
        case .plugins: return app.isPluginOnly
        }
    }
}

struct LibraryRow: View {
    let app: PebbleApp
    @State private var link = WatchLink.shared

    var body: some View {
        HStack(spacing: 12) {
            LibraryIcon(app: app, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private var subtitle: String {
        if link.pendingInstalls.contains(app.uuid) { return "Waiting for your watch" }
        if !app.isPluginOnly && WatchSync.shared.isOnWatch(app.uuid) == false { return "Not on your watch" }
        if app.isWatchface && LauncherOrder.shared.defaultFace == app.uuid { return "Current watchface" }
        return [app.author, app.version.map { "v\($0)" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct LibraryIcon: View {
    let app: PebbleApp
    var size: CGFloat = 40

    var body: some View {
        if let url = app.iconURL {
            AppIcon(url: url, size: size)
        } else if app.isIncluded {
            IncludedIcon(uuid: app.uuid, isWatchface: app.isWatchface, size: size)
        } else {
            Image(systemName: app.isPluginOnly ? "puzzlepiece.extension" : app.isWatchface ? "clock" : "app")
                .font(.system(size: size * 0.45))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: size * 0.22))
        }
    }
}

/// The tile of an app that comes with StoneFruit, which has no store icon.
struct IncludedIcon: View {
    let uuid: UUID
    let isWatchface: Bool
    var size: CGFloat = 40

    var body: some View {
        if let preview = Self.preview(uuid) {
            // A watchface's screen, as the store shows its faces.
            Image(uiImage: preview)
                .resizable()
                .interpolation(.medium)
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        } else {
            symbol
        }
    }

    /// PhoneApp/Previews: each included watchface's screen, by its UUID.
    @MainActor private static func preview(_ uuid: UUID) -> UIImage? {
        if let cached = previews[uuid] { return cached }
        guard let url = Bundle.main.url(forResource: uuid.uuidString.lowercased(), withExtension: "png"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        previews[uuid] = image
        return image
    }

    @MainActor private static var previews: [UUID: UIImage] = [:]

    private var symbol: some View {
        let home = uuid == HomePlugin.watchappUUID
        return Image(systemName: home ? "house.fill" : isWatchface ? "clock.fill" : "app.fill")
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(home ? Color.orange.gradient : Color.pink.gradient,
                        in: RoundedRectangle(cornerRadius: size * 0.22))
    }
}

struct LibraryAppView: View {
    let app: PebbleApp
    let link: WatchLink
    @State private var updater = AppUpdater.shared
    @State private var confirmRemove = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    LibraryIcon(app: app, size: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name).font(.title3.bold())
                        if !app.author.isEmpty { Text(app.author).foregroundStyle(.secondary) }
                        Text([app.isPluginOnly ? "Plugin" : app.isWatchface ? "Watchface" : "App", app.version.map { "v\($0)" }]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let latest = updater.available[app.uuid] {
                    Button {
                        Task { await updater.update(app) }
                    } label: {
                        Label("Update to v\(latest.latest_release?.version ?? "")", systemImage: "arrow.down.circle")
                    }
                }
            }
            Section {
                if !app.isPluginOnly {
                    Button {
                        link.launch(app)
                    } label: {
                        Label(app.isWatchface ? "Use on watch" : "Open on watch", systemImage: "applewatch")
                    }
                }
                if PKJSManager.hasSettings(app) {
                    Button {
                        PKJSManager.shared.showConfiguration(for: app)
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
                if !app.isPluginOnly {
                    let missing = WatchSync.shared.isOnWatch(app.uuid) == false
                    Button {
                        link.send(app)
                    } label: {
                        Label(missing ? "Install on watch" : "Reinstall on watch",
                              systemImage: missing ? "applewatch.radiowaves.left.and.right" : "arrow.clockwise")
                    }
                }
            } footer: {
                if app.isPluginOnly {
                    Text("A plugin runs on your iPhone, serving data and actions to the watchapps that use them.")
                } else if app.hasJS {
                    Text("This app gets its data through your iPhone.")
                }
            }
            ForEach(PluginHost.shared.plugins(of: app.uuid), id: \.uuid) { plugin in
                PluginDetails(plugin: plugin, permissions: app.permissions ?? [])
            }
            Section {
                Button(app.isPluginOnly ? "Remove plugin" : "Remove from watch", role: .destructive) { confirmRemove = true }
            }
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(app.isPluginOnly ? "Remove \(app.name)?" : "Remove \(app.name) from your watch?",
                            isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                link.remove(app)
                dismiss()
            }
        }
    }
}

// MARK: - Watch

struct WatchView: View {
    let link: WatchLink
    @State private var calendar = CalendarSync.shared.isEnabled
    @State private var reminders = RemindersSync.shared.isEnabled
    @State private var home = HomePlugin.shared.isEnabled
    @State private var music = MusicBridge.shared.isEnabled
    @AppStorage(AppUpdater.autoKey) private var autoUpdate = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    StatusCard(connection: link.connection, pending: link.pendingInstalls.count)
                }
                Section {
                    NavigationLink {
                        LiveScreenView()
                    } label: {
                        Label("Live Screen", systemImage: "applewatch.radiowaves.left.and.right")
                    }
                    NavigationLink {
                        PebbleSettingsView()
                    } label: {
                        Label("Pebble Settings", systemImage: "gearshape.2")
                    }
                    NavigationLink {
                        WatchAppSettingsView()
                    } label: {
                        Label("Apple Watch", systemImage: "applewatch")
                    }
                } footer: {
                    Text("Pebble Settings: time, display, notifications, vibrations, Quiet Time, timeline, music and Quick Launch. Apple Watch: the screen, controls, Health, Focus and weather.")
                }
                Section {
                    Toggle(isOn: Binding(get: { calendar }, set: { on in
                        calendar = on
                        Task {
                            if on { calendar = await CalendarSync.shared.enable() } else { CalendarSync.shared.disable() }
                            if on && !calendar { link.show("Allow calendar access in Settings", symbol: "calendar.badge.exclamationmark") }
                        }
                    })) {
                        Label("Calendar on timeline", systemImage: "calendar")
                    }
                    Toggle(isOn: Binding(get: { reminders }, set: { on in
                        reminders = on
                        Task {
                            if on { reminders = await RemindersSync.shared.enable() } else { RemindersSync.shared.disable() }
                            if on && !reminders { link.show("Allow access to Reminders in Settings", symbol: "checklist") }
                        }
                    })) {
                        Label("Reminders on timeline", systemImage: "checklist")
                    }
                    Toggle(isOn: Binding(get: { home }, set: { on in
                        home = on
                        Task {
                            if on { home = await HomePlugin.shared.enable() } else { HomePlugin.shared.disable() }
                            if on && !home { link.show("Allow access to Home in Settings", symbol: "house") }
                        }
                    })) {
                        Label("Home", systemImage: "house")
                    }
                    Toggle(isOn: Binding(get: { music }, set: { on in
                        music = on
                        Task {
                            if on { music = await MusicBridge.shared.enable() } else { MusicBridge.shared.isEnabled = false }
                            if on && !music { link.show("Allow access to Music in Settings", symbol: "music.note") }
                        }
                    })) {
                        Label("Music controls", systemImage: "music.note")
                    }
                    Toggle(isOn: $autoUpdate) {
                        Label("Update apps automatically", systemImage: "arrow.down.circle")
                    }
                } header: {
                    Text("On your Pebble")
                } footer: {
                    Text("Your next three days of events and reminders appear in the Pebble's timeline, with their alerts. Complete a reminder from its pin. Pebble apps that use the Home plugin show and control your Home accessories and scenes. The Pebble's Music app shows and controls the iPhone's Music app. Weather (from [ Weather](https://weatherkit.apple.com/legal-attribution.html)) and time come from your Apple Watch.")
                }
                Section {
                    NavigationLink("Developer Connection") { DeveloperConnectionView() }
                    NavigationLink("Diagnostics") { DiagnosticsView() }
                    Link(destination: URL(string: "https://github.com/coredevices/PebbleOS")!) {
                        Label("PebbleOS on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                } footer: {
                    Text("StoneFruit runs the open source PebbleOS on your Apple Watch. Apps come from the Pebble and Rebble app stores.")
                }
            }
            .navigationTitle("Watch")
        }
    }
}

struct StatusCard: View {
    let connection: WatchLink.Connection
    let pending: Int

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 30))
                .foregroundStyle(color)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }

    private var symbol: String {
        switch connection {
        case .connected: return "applewatch.radiowaves.left.and.right"
        case .notReachable: return "applewatch"
        default: return "applewatch.slash"
        }
    }

    private var color: Color {
        switch connection {
        case .connected: return .green
        case .notReachable: return .orange
        default: return .secondary
        }
    }

    private var title: String {
        switch connection {
        case .connected: return "Connected"
        case .notReachable: return "Open StoneFruit on your watch"
        case .appNotInstalled: return "StoneFruit isn't on your watch"
        case .notPaired: return "No Apple Watch paired"
        case .unsupported: return "Apple Watch isn't supported here"
        }
    }

    private var detail: String {
        let waiting = pending > 0 ? " \(pending) app\(pending == 1 ? "" : "s") waiting to install." : ""
        switch connection {
        case .connected: return "PebbleOS is running." + waiting
        case .notReachable: return "Apps, settings and music need it open." + waiting
        case .appNotInstalled: return "Install it from the Watch app on this iPhone."
        case .notPaired: return "Pair an Apple Watch to run PebbleOS."
        case .unsupported: return ""
        }
    }
}

struct CrashReportView: View {
    let report: WatchCrashes.Report

    var body: some View {
        ScrollView {
            Text(report.text)
                .font(.system(.caption2, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle(report.summary)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: WatchCrashes.shared.file(for: report))
        }
    }
}

struct DiagnosticsView: View {
    @State private var pkjs = PKJSManager.shared
    @State private var sync = WatchSync.shared
    @State private var crashes = WatchCrashes.shared
    @State private var resyncing = false
    @State private var confirmRestore = false

    var body: some View {
        List {
            Section {
                if let backup = sync.backup {
                    LabeledContent("Last backup", value: backup.date.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: Int64(backup.size), countStyle: .file))
                    if let made = backup.made { LabeledContent("Made by", value: "StoneFruit \(made)") }
                    LabeledContent("In iCloud", value: backup.inICloud == true ? "Yes" : "No")
                } else {
                    Text("No backup yet").foregroundStyle(.secondary)
                }
                Button {
                    sync.backUpNow()
                    WatchLink.shared.show("Asked your watch for a backup")
                } label: {
                    Label("Back up now", systemImage: "arrow.up.doc")
                }
                Button {
                    confirmRestore = true
                } label: {
                    Label("Restore watch from backup", systemImage: "arrow.counterclockwise")
                }
                .disabled(sync.backup == nil)
            } header: {
                Text("Backup")
            } footer: {
                Text("Your watch backs up its Pebble here, and to iCloud: apps, their data, settings and Health. If StoneFruit is installed on the watch again, it offers to restore the backup, and the iPhone puts back anything newer.")
            }
            Section {
                if crashes.reports.isEmpty {
                    Text("No crashes").foregroundStyle(.secondary)
                }
                ForEach(crashes.reports) { report in
                    NavigationLink {
                        CrashReportView(report: report)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(report.summary).lineLimit(1)
                            Text(report.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !crashes.reports.isEmpty {
                    Button("Clear crash reports", role: .destructive) { crashes.clear() }
                }
            } header: {
                Text("Watch crash reports")
            } footer: {
                Text("When StoneFruit crashes on your watch, or watchOS stops it, the watch sends a report here the next time it opens.")
            }
            .confirmationDialog("Send the backup to your watch? It asks before restoring, and what changed on the watch since the backup is lost.",
                                isPresented: $confirmRestore, titleVisibility: .visible) {
                Button("Send backup") { sync.sendRestore(force: true) }
            }
            Section {
                Button {
                    resyncing = true
                    Task {
                        await CalendarSync.shared.resync()
                        await RemindersSync.shared.resync()
                        WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.weatherRefresh])
                        resyncing = false
                        WatchLink.shared.show("Sent the timeline and weather again")
                    }
                } label: {
                    Label("Resend timeline and weather", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(resyncing)
            } footer: {
                Text("After erasing the Pebble on the watch.")
            }
            Section("PebbleKit JS log") {
                if pkjs.logs.isEmpty { Text("Nothing yet").foregroundStyle(.secondary) }
                ForEach(Array(pkjs.logs.suffix(100).enumerated().reversed()), id: \.offset) { item in
                    Text(item.element).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Diagnostics")
    }
}

struct DeveloperConnectionView: View {
    @State private var dev = DeveloperConnection.shared

    var body: some View {
        List {
            Section {
                Toggle("Developer Connection", isOn: $dev.isEnabled)
            } footer: {
                Text("Lets the Pebble SDK on a computer on the same Wi-Fi install apps on your watch and read their logs, as the Pebble app's developer connection does. Works while StoneFruit is open on this iPhone and on your watch.")
            }
            if dev.isEnabled {
                Section("Connect with") {
                    let address = DeveloperConnection.address ?? "this iPhone's IP address"
                    LabeledContent("Address", value: DeveloperConnection.address ?? "Not on Wi-Fi")
                    Text("pebble install --phone \(address)")
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                    Text("pebble logs --phone \(address)")
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                }
                Section {
                    LabeledContent("Connected computers", value: "\(dev.clients)")
                    if let error = dev.error {
                        Text(error).foregroundStyle(.red)
                    }
                }
            }
        }
        .navigationTitle("Developer Connection")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What a plugin serves and does, and what it asked to use.
struct PluginDetails: View {
    let plugin: PluginInfo
    let permissions: [String]

    var body: some View {
        Section {
            if !plugin.description.isEmpty { Text(plugin.description).font(.callout) }
            ForEach(sources, id: \.self) { source in
                Label(source, systemImage: "antenna.radiowaves.left.and.right")
            }
            ForEach(actions, id: \.self) { action in
                Label(action, systemImage: "bolt")
            }
            ForEach(permissions, id: \.self) { permission in
                Label(permission, systemImage: "lock.open")
            }
        } header: {
            Text("Plugin")
        } footer: {
            if !permissions.isEmpty { Text("StoneFruit allows what a plugin asks for.") }
        }
    }

    private var sources: [String] {
        plugin.sources.flatMap { s in
            (s["items"] as? [String] ?? []).map { "\(s["category"] as? String ?? "")/\($0)" }
        }
    }

    private var actions: [String] {
        plugin.actions.compactMap { $0["name"] as? String }.map { $0.replacingOccurrences(of: "_", with: " ") }
    }
}

private extension PebbleApp {
    var updateRowID: String { "update-\(uuid.uuidString)" }
}
