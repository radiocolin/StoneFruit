import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    let link: WatchLink
    @State private var updater = AppUpdater.shared

    var body: some View {
        TabView {
            StoreView().tabItem { Label("Store", systemImage: "storefront") }
            MyAppsView(link: link)
                .tabItem { Label("My Apps", systemImage: "square.grid.2x2") }
                .badge(updater.available.count)
            WatchView(link: link).tabItem { Label("Watch", systemImage: "applewatch") }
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
    @State private var importing = false
    @State private var arranging = false

    var body: some View {
        NavigationStack {
            List {
                if !updater.available.isEmpty {
                    Section("Updates") {
                        ForEach(library.apps.filter { updater.available[$0.uuid] != nil }) { app in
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
                ForEach([true, false], id: \.self) { faces in
                    let apps = library.apps.filter { $0.isWatchface == faces }
                    if !apps.isEmpty {
                        Section(faces ? "Watchfaces" : "Apps") {
                            ForEach(apps) { app in
                                NavigationLink(value: app) { LibraryRow(app: app) }
                            }
                            .onDelete { idx in idx.map { apps[$0] }.forEach(link.remove) }
                        }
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
        } else {
            Image(systemName: app.isWatchface ? "clock" : "app")
                .font(.system(size: size * 0.45))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: size * 0.22))
        }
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
                        Text([app.isWatchface ? "Watchface" : "App", app.version.map { "v\($0)" }]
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
                Button {
                    link.launch(app)
                } label: {
                    Label(app.isWatchface ? "Use on watch" : "Open on watch", systemImage: "applewatch")
                }
                if app.configurable {
                    Button {
                        PKJSManager.shared.showConfiguration(for: app)
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
                Button {
                    link.send(app)
                } label: {
                    Label("Reinstall on watch", systemImage: "arrow.clockwise")
                }
            } footer: {
                if app.hasJS { Text("This app gets its data through your iPhone.") }
            }
            Section {
                Button("Remove from watch", role: .destructive) { confirmRemove = true }
            }
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove \(app.name) from your watch?", isPresented: $confirmRemove, titleVisibility: .visible) {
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
                } footer: {
                    Text("Time, display, notifications, vibrations, Quiet Time, timeline, music and Quick Launch.")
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
                    Text("Your next three days of events appear in the Pebble's timeline. The Pebble's Music app shows and controls the iPhone's Music app. Weather (from [ Weather](https://weatherkit.apple.com/legal-attribution.html)) and time come from your Apple Watch.")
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

struct DiagnosticsView: View {
    @State private var pkjs = PKJSManager.shared
    @State private var resyncing = false

    var body: some View {
        List {
            Section {
                Button {
                    resyncing = true
                    Task {
                        await CalendarSync.shared.resync()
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
