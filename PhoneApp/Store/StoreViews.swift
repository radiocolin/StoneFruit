import SwiftUI

/// Where a tap in the store goes. Every push is a value of this, with one destination table
/// at the root of the stack: mixing destination links with value links is what made SwiftUI
/// stack pages in the wrong order.
enum StoreRoute: Hashable {
    case app(StoreApp)
    case collection(name: String, slug: String)
    case category(StoreCategory)
}

enum StoreSort: String, CaseIterable, Identifiable {
    case featured, loved, newest, name
    var id: String { rawValue }
    var title: String {
        switch self {
        case .featured: return "Featured"
        case .loved: return "Most loved"
        case .newest: return "Newest"
        case .name: return "Name"
        }
    }

    func apply(_ apps: [StoreApp]) -> [StoreApp] {
        switch self {
        case .featured: return apps
        case .loved: return apps.sorted { ($0.hearts ?? 0) > ($1.hearts ?? 0) }
        case .newest: return apps.sorted { $0.date > $1.date }
        case .name: return apps.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }
}

/// Search text and filters, shared by the store's pages.
struct StoreFilter: Equatable {
    var category: StoreCategory?
    var sort = StoreSort.featured
    var emeryOnly = true

    func apply(_ apps: [StoreApp], query: String = "") -> [StoreApp] {
        var list = apps
        if let category { list = list.filter { $0.category == nil || $0.category == category.name } }
        if emeryOnly { list = list.filter(\.supportsEmery) }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(q) || ($0.author ?? "").localizedCaseInsensitiveContains(q) }
        }
        return sort.apply(list)
    }

    var isActive: Bool { category != nil || sort != .featured || !emeryOnly }
}

struct StoreFilterMenu: View {
    @Binding var filter: StoreFilter
    var categories: [StoreCategory]

    var body: some View {
        Menu {
            Picker("Sort", selection: $filter.sort) {
                ForEach(StoreSort.allCases) { Text($0.title).tag($0) }
            }
            if !categories.isEmpty {
                Picker("Category", selection: $filter.category) {
                    Text("All categories").tag(StoreCategory?.none)
                    ForEach(categories) { Text($0.name).tag(StoreCategory?.some($0)) }
                }
            }
            Toggle("Only apps for Pebble Time 2", isOn: $filter.emeryOnly)
            if filter.isActive {
                Button("Reset filters", role: .destructive) { filter = StoreFilter() }
            }
        } label: {
            Image(systemName: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
    }
}

struct StoreView: View {
    @AppStorage("storeSource") private var sourceID = StoreSource.pebble.id
    @State private var path: [StoreRoute] = []
    @State private var kind = StoreKind.watchfaces
    @State private var collections: [StoreCollection] = []
    @State private var categories: [StoreCategory] = []
    @State private var query = ""
    @State private var filter = StoreFilter()
    @State private var results: [StoreApp] = []
    @State private var searching = false
    @State private var error: String?
    @State private var loading = false

    private var source: StoreSource { StoreSource.all.first { $0.id == sourceID } ?? .pebble }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("\(source.name) Store")
                .navigationDestination(for: StoreRoute.self) { route in
                    switch route {
                    case .app(let app):
                        StoreAppView(app: app, source: source)
                    case .collection(let name, let slug):
                        StoreListView(title: name, source: source, kind: kind, collection: slug, categories: categories)
                    case .category(let category):
                        StoreListView(title: category.name, source: source, kind: kind, category: category.slug, categories: [])
                    }
                }
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: "Search \(source.name) \(kind.title.lowercased())")
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        StoreFilterMenu(filter: $filter, categories: categories)
                        Menu {
                            Picker("Store", selection: $sourceID) {
                                ForEach(StoreSource.all) { Text("\($0.name) App Store").tag($0.id) }
                            }
                        } label: {
                            Image(systemName: "storefront")
                        }
                    }
                }
                .task(id: "\(sourceID)-\(kind.rawValue)") { await load() }
                .task(id: "\(query)-\(kind.rawValue)-\(sourceID)") { await search() }
                .refreshable { await load() }
                .onChange(of: kind) { _, _ in filter.category = nil }
                .onChange(of: sourceID) { _, _ in filter.category = nil; path = [] }
        }
        // On the stack, so that pushed pages (See all, categories) get it too.
        .environment(\.storeNavigate) { path.append($0) }
    }

    @ViewBuilder
    private var content: some View {
        List {
            Section {
                Picker("Kind", selection: $kind) {
                    ForEach(StoreKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if !query.isEmpty {
                let shown = filter.apply(results)
                Section {
                    if searching && results.isEmpty {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if shown.isEmpty {
                        Text("No results").foregroundStyle(.secondary)
                    }
                    StoreResults(apps: shown, kind: kind)
                } header: {
                    Text(filter.category.map { "Results in \($0.name)" } ?? "Results")
                }
            } else if let category = filter.category {
                CategoryPage(source: source, kind: kind, category: category, filter: filter)
            } else {
                if let error { Text(error).foregroundStyle(.secondary) }
                ForEach(collections) { c in
                    let apps = filter.apply(c.apps)
                    if !apps.isEmpty {
                        Section {
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
                                    ForEach(apps) { app in
                                        NavigationLink(value: StoreRoute.app(app)) { StoreTile(app: app) }
                                            .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal)
                            }
                            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                        } header: {
                            HStack {
                                Text(c.name)
                                Spacer()
                                NavigationLink("See all", value: StoreRoute.collection(name: c.name, slug: c.slug))
                                    .font(.footnote)
                            }
                        }
                    }
                }
                if !categories.isEmpty {
                    Section("Categories") {
                        ForEach(categories) { cat in
                            NavigationLink(cat.name, value: StoreRoute.category(cat))
                        }
                    }
                }
            }
        }
        .overlay { if loading && collections.isEmpty && query.isEmpty { ProgressView() } }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            (collections, categories) = try await StoreAPI.home(source, kind: kind)
            error = nil
            #if DEBUG
            // Testing navigation: -StoneFruitStorePath most-loved,<app id>
            let args = ProcessInfo.processInfo.arguments
            print("store: loaded \(collections.map(\.slug)), path \(path.count)")
            if path.isEmpty, let i = args.firstIndex(of: "-StoneFruitStorePath"), i + 1 < args.count {
                let parts = args[i + 1].split(separator: ",").map(String.init)
                if let c = collections.first(where: { $0.slug == parts[0] }) {
                    path.append(.collection(name: c.name, slug: c.slug))
                    print("store: pushed \(c.slug)")
                    if parts.count > 1, let app = try? await StoreAPI.app(source, id: parts[1]) {
                        try? await Task.sleep(for: .seconds(2))
                        path.append(.app(app))
                    }
                }
            }
            #endif
        } catch {
            self.error = "Could not load the store: \(error.localizedDescription)"
        }
    }

    private func search() async {
        guard !query.isEmpty else { results = []; return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        searching = true
        defer { searching = false }
        results = (try? await StoreAPI.search(source, query: query, kind: kind)) ?? []
    }
}

/// A category's apps, inline on the store's page while the filter picks it.
private struct CategoryPage: View {
    let source: StoreSource
    let kind: StoreKind
    let category: StoreCategory
    let filter: StoreFilter
    @State private var apps: [StoreApp] = []
    @State private var done = false

    var body: some View {
        Section(category.name) {
            StoreResults(apps: filter.apply(apps), kind: kind)
            if !done {
                ProgressView().frame(maxWidth: .infinity).task(id: apps.count) { await more() }
            }
        }
        .task(id: category.slug) { apps = []; done = false }
    }

    private func more() async {
        let page = (try? await StoreAPI.list(source, kind: kind, category: category.slug, offset: apps.count)) ?? []
        let known = Set(apps.map(\.id))
        let new = page.filter { !known.contains($0.id) }
        apps += new
        if new.isEmpty { done = true }
    }
}

struct AppIcon: View {
    let url: URL?
    var size: CGFloat = 44

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().interpolation(.none).scaledToFit()
        } placeholder: {
            Color.secondary.opacity(0.15)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
    }
}

/// A store app as a card: its screenshot, as a watch shows it, then its name and author.
struct StoreTile: View {
    let app: StoreApp
    /// Fixed width in carousels; nil fills a grid column.
    var width: CGFloat? = 110

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StoreScreenshot(app: app)
                .frame(width: width)
                .frame(maxWidth: width == nil ? .infinity : nil)
            Text(app.title).font(.footnote.weight(.semibold)).lineLimit(1)
            HStack(spacing: 4) {
                Text(app.author ?? "").lineLimit(1)
                Spacer(minLength: 0)
                if let hearts = app.hearts, hearts > 0 {
                    Image(systemName: "heart.fill").foregroundStyle(.pink).imageScale(.small)
                    Text(hearts.formatted(.number.notation(.compactName)))
                }
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .frame(width: width)
        .contentShape(Rectangle())
    }
}

/// An app's first screenshot in a watch-shaped frame (Pebble screens are 144×168 or 200×228,
/// both about 6:7), or its icon when it has none.
struct StoreScreenshot: View {
    let app: StoreApp

    var body: some View {
        Color.black
            .aspectRatio(144.0 / 168.0, contentMode: .fit)
            .overlay {
                if let shot = app.screenshots.first {
                    AsyncImage(url: shot) { $0.resizable().interpolation(.none).scaledToFit() } placeholder: {
                        Color.secondary.opacity(0.12)
                    }
                } else {
                    AppIcon(url: app.iconURL, size: 56)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topTrailing) {
                if app.uuid.flatMap(UUID.init(uuidString:)).flatMap({ AppLibrary.shared.app($0) }) != nil {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .green)
                        .padding(5)
                        .accessibilityLabel("Installed")
                }
            }
    }
}

/// List rows of results: watchfaces as a grid of screenshots, apps as rows.
struct StoreResults: View {
    let apps: [StoreApp]
    let kind: StoreKind

    var body: some View {
        if kind == .watchfaces {
            if !apps.isEmpty {
                StoreGrid(apps: apps)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
        } else {
            ForEach(apps) { app in StoreRow(app: app) }
        }
    }
}

/// Watchfaces several to a row, by their screenshots. The grid sits in a single List row, where
/// NavigationLinks would all fire together on a tap: each card is its own borderless button that
/// pushes just its app.
struct StoreGrid: View {
    let apps: [StoreApp]
    @Environment(\.storeNavigate) private var navigate

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 160), spacing: 14, alignment: .top)],
                  spacing: 18) {
            ForEach(apps) { app in
                Button { navigate(.app(app)) } label: { StoreTile(app: app, width: nil) }
                    .buttonStyle(.borderless)
                    .tint(.primary)
            }
        }
    }
}

extension EnvironmentValues {
    /// Pushes a store page, from views that cannot use NavigationLink.
    @Entry var storeNavigate: (StoreRoute) -> Void = { _ in }
}

/// An app as a row: its icon, name, author and category, hearts, and a small screenshot.
struct StoreRow: View {
    let app: StoreApp

    var body: some View {
        NavigationLink(value: StoreRoute.app(app)) {
            HStack(spacing: 12) {
                AppIcon(url: app.iconURL, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.title).font(.body.weight(.medium)).lineLimit(1)
                    Text([app.author, app.category].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let hearts = app.hearts, hearts > 0 {
                        Label(hearts.formatted(), systemImage: "heart.fill")
                            .font(.caption2).foregroundStyle(.pink)
                    }
                }
                Spacer(minLength: 8)
                if !app.screenshots.isEmpty {
                    StoreScreenshot(app: app).frame(width: 48)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

/// A whole collection or category, a page at a time, with its own search and filters:
/// watchfaces as a scrolling grid of screenshots, apps as a list.
struct StoreListView: View {
    let title: String
    let source: StoreSource
    let kind: StoreKind
    var collection: String?
    var category: String?
    var categories: [StoreCategory]
    @State private var apps: [StoreApp] = []
    @State private var done = false
    @State private var query = ""
    @State private var filter = StoreFilter()

    private var shown: [StoreApp] { filter.apply(apps, query: query) }

    var body: some View {
        Group {
            if kind == .watchfaces {
                ScrollView {
                    StoreGrid(apps: shown)
                        .padding(.horizontal)
                        .padding(.top, 8)
                    loader.padding(.vertical, 24)
                }
            } else {
                List {
                    ForEach(shown) { app in StoreRow(app: app) }
                    loader
                }
            }
        }
        .navigationTitle(title)
        .searchable(text: $query, prompt: "Filter \(title)")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                StoreFilterMenu(filter: $filter, categories: categories)
            }
        }
    }

    @ViewBuilder
    private var loader: some View {
        if !done {
            ProgressView().frame(maxWidth: .infinity).task(id: apps.count) { await more() }
        }
    }

    private func more() async {
        let page = (try? await StoreAPI.list(source, kind: kind, collection: collection, category: category,
                                             offset: apps.count)) ?? []
        let known = Set(apps.map(\.id))
        let new = page.filter { !known.contains($0.id) }
        apps += new
        if new.isEmpty { done = true }
    }
}

struct StoreAppView: View {
    let source: StoreSource
    @State private var app: StoreApp
    @State private var library = AppLibrary.shared
    @State private var installer = Installer.shared

    init(app: StoreApp, source: StoreSource) {
        self.source = source
        _app = State(initialValue: app)
    }

    private var installed: PebbleApp? {
        app.uuid.flatMap(UUID.init(uuidString:)).flatMap { library.app($0) }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    AppIcon(url: app.iconURL, size: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.title).font(.title3.bold())
                        Text(app.author ?? "").foregroundStyle(.secondary)
                        HStack {
                            if let hearts = app.hearts { Label("\(hearts)", systemImage: "heart.fill").foregroundStyle(.pink) }
                            if let v = app.latest_release?.version { Text("v\(v)") }
                            if app.configurable { Image(systemName: "gearshape") }
                        }
                        .font(.caption)
                    }
                }
                installButton
                if let installed, installed.configurable {
                    Button {
                        PKJSManager.shared.showConfiguration(for: installed)
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
                if !app.supportsEmery {
                    Label("Not built for Pebble Time 2 (Emery); it may not run.", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            if !app.screenshots.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(app.screenshots, id: \.self) { url in
                                AsyncImage(url: url) { $0.resizable().interpolation(.none).scaledToFit() } placeholder: {
                                    Color.secondary.opacity(0.12)
                                }
                                .frame(height: 200)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        .padding(.horizontal)
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 0))
                }
            }
            if let d = app.description, !d.isEmpty {
                Section("About") { Text(d).font(.callout) }
            }
            if let notes = app.latest_release?.release_notes, !notes.isEmpty {
                Section("What's new") { Text(notes).font(.callout) }
            }
            if let s = app.source, let url = URL(string: s) {
                Section { Link("Source code", destination: url) }
            }
        }
        .navigationTitle(app.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Search hits are partial: the page loads the full record.
            if let full = try? await StoreAPI.app(source, id: app.id) { app = full }
        }
    }

    @ViewBuilder
    private var installButton: some View {
        let state = installer.state[app.id]
        let update = installed.flatMap { AppUpdater.shared.available[$0.uuid] }
        if let installed, update == nil, state != .downloading {
            HStack {
                Button {
                    WatchLink.shared.launch(installed)
                } label: {
                    Label(installed.isWatchface ? "Use on watch" : "Open on watch", systemImage: "applewatch")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    Task { await installer.install(app, source: source) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Reinstall")
            }
        } else {
            Button {
                Task { await installer.install(app, source: source) }
            } label: {
                HStack {
                    switch state {
                    case .downloading: ProgressView(); Text("Downloading…")
                    case .failed(let m): Image(systemName: "xmark.octagon"); Text(m).lineLimit(2)
                    default:
                        Image(systemName: update == nil ? "applewatch.radiowaves.left.and.right" : "arrow.down.circle")
                        Text(update == nil ? "Install on watch" : "Update")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(state == .downloading || app.latest_release?.pbw_file == nil)
        }
    }
}

/// Downloads store apps into the library and sends them to the watch.
@MainActor
@Observable
final class Installer {
    static let shared = Installer()
    enum State: Equatable { case downloading, sent, failed(String) }
    private(set) var state: [String: State] = [:]

    func install(_ app: StoreApp, source: StoreSource = .pebble) async {
        state[app.id] = .downloading
        do {
            var full = app
            if full.latest_release?.pbw_file == nil, let fetched = try await StoreAPI.app(source, id: app.id) { full = fetched }
            let pbw = try await StoreAPI.downloadPBW(full)
            let entry = try AppLibrary.shared.add(pbw: pbw, storeID: full.id, storeSource: source.id, iconURL: full.iconURL)
            AppUpdater.shared.installed(entry)
            WatchLink.shared.send(entry)
            state[app.id] = .sent
        } catch {
            state[app.id] = .failed(error.localizedDescription)
            WatchLink.shared.show("\(app.title): \(error.localizedDescription)", symbol: "xmark.circle.fill")
        }
    }

    /// From a store link (pebble://appstore/<id>, or an app's page on either store's website).
    func install(from url: URL) async -> Bool {
        guard let (source, id) = StoreAPI.appID(from: url),
              let app = try? await StoreAPI.app(source, id: id) else { return false }
        await install(app, source: source)
        return true
    }
}
