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

    /// The last sort picked on any store page; newest until one is.
    static var saved: StoreSort {
        get { UserDefaults.standard.string(forKey: "storeSort").flatMap(StoreSort.init) ?? .newest }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "storeSort") }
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
    var sort = StoreSort.saved
    var emeryOnly = true

    func apply(_ apps: [StoreApp], query: String = "") -> [StoreApp] { sort.apply(matching(apps, query: query)) }

    /// The apps that pass the filters, in the order given.
    func matching(_ apps: [StoreApp], query: String = "") -> [StoreApp] {
        var list = apps
        if let category { list = list.filter { $0.category == nil || $0.category == category.name || $0.category!.hasPrefix(category.name + ", ") } }
        if emeryOnly { list = list.filter(\.supportsEmery) }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(q) || ($0.author ?? "").localizedCaseInsensitiveContains(q) }
        }
        return list
    }

    /// Sort is a remembered preference rather than a filter, so it doesn't count here and
    /// Reset keeps it.
    var isActive: Bool { category != nil || !emeryOnly }
}

struct StoreFilterMenu: View {
    @Binding var filter: StoreFilter
    var categories: [StoreCategory]

    var body: some View {
        Menu {
            Picker("Sort", selection: Binding(get: { filter.sort },
                                              set: { filter.sort = $0; StoreSort.saved = $0 })) {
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
                .onChange(of: sourceID) { _, _ in
                    filter.category = nil
                    path = []
                    if !StoreKind.cases(for: source).contains(kind) { kind = .watchfaces }
                }
        }
        // On the stack, so that pushed pages (See all, categories) get it too.
        .environment(\.storeNavigate, StoreNavigator { path.append($0) })
    }

    @ViewBuilder
    private var content: some View {
        List {
            Section {
                Picker("Kind", selection: $kind) {
                    ForEach(StoreKind.cases(for: source)) { Text($0.title).tag($0) }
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
                    StoreResults(apps: shown)
                } header: {
                    Text(filter.category.map { "Results in \($0.name)" } ?? "Results")
                }
            } else if let category = filter.category {
                CategoryPage(source: source, kind: kind, category: category, filter: filter)
                    .id("\(sourceID)-\(kind.rawValue)-\(category.slug)")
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
/// A collection's or category's apps. In the store's own order they come a page at a time, ahead of
/// the scrolling. The store can't sort, so any other order needs the whole list first: that's
/// fetched at once, several pages at a time.
@MainActor
@Observable
final class StorePager {
    typealias Fetch = @Sendable (_ offset: Int) async throws -> [StoreApp]

    private(set) var apps: [StoreApp] = []
    private(set) var done = false
    private(set) var failed = false
    /// Where the next page starts.
    private(set) var offset = 0
    /// What has come, in the store's order.
    @ObservationIgnored private var loaded: [StoreApp] = []
    @ObservationIgnored private var known: Set<String> = []
    @ObservationIgnored private var fetch: Fetch?
    /// The order to show, or nil for the store's.
    @ObservationIgnored private var sort: StoreSort?
    @ObservationIgnored private var task: Task<Void, Never>?

    private static let parallel = 6

    /// Shows the list in an order; nil for the store's.
    func show(in sort: StoreSort?, fetch: @escaping Fetch) {
        guard self.fetch == nil || sort != self.sort else { return }
        self.fetch = fetch
        self.sort = sort
        task?.cancel()
        task = nil
        failed = false
        apps = sort == nil ? loaded : done ? sort!.apply(loaded) : []
        if sort != nil || loaded.isEmpty { more() }
    }

    /// Loads the next page, or all the rest when they have to be sorted.
    func more() {
        guard task == nil, !done, let fetch else { return }
        failed = false
        let all = sort != nil
        task = Task { [weak self] in
            while let start = self?.offset {
                let pages = try? await Self.pages(from: start, count: all ? Self.parallel : 1, fetch)
                guard !Task.isCancelled, let self else { return }
                guard let pages else { failed = true; break }
                for page in pages where !done {
                    if page.isEmpty { done = true }
                    loaded += page.filter { self.known.insert($0.id).inserted }
                    offset += StoreAPI.pageSize
                }
                if done || !all { break }
            }
            guard !Task.isCancelled, let self else { return }
            if let sort { if done { apps = sort.apply(loaded) } } else { apps = loaded }
            task = nil
        }
    }

    private nonisolated static func pages(from start: Int, count: Int, _ fetch: @escaping Fetch) async throws -> [[StoreApp]] {
        try await withThrowingTaskGroup(of: (Int, [StoreApp]).self) { group in
            for i in 0 ..< count {
                group.addTask {
                    let offset = start + i * StoreAPI.pageSize
                    // Once more if it fails: one page of many would lose them all.
                    if let page = try? await fetch(offset) { return (i, page) }
                    return (i, try await fetch(offset))
                }
            }
            var pages = [[StoreApp]](repeating: [], count: count)
            for try await (i, page) in group { pages[i] = page }
            return pages
        }
    }
}

/// The end of a list that's still loading.
private struct StorePagerFooter: View {
    let pager: StorePager

    var body: some View {
        if pager.failed {
            Button("Try Again") { pager.more() }.frame(maxWidth: .infinity)
        } else if !pager.done {
            ProgressView().frame(maxWidth: .infinity).task(id: pager.offset) { pager.more() }
        }
    }
}

private struct CategoryPage: View {
    let source: StoreSource
    let kind: StoreKind
    let category: StoreCategory
    let filter: StoreFilter
    @State private var pager = StorePager()

    var body: some View {
        Section {
            // A List's row makes all its cards at once: the rest are on the category's own page.
            StoreResults(apps: Array(filter.matching(pager.apps).prefix(60)))
            if pager.apps.isEmpty { StorePagerFooter(pager: pager) }
        } header: {
            HStack {
                Text(category.name)
                Spacer()
                NavigationLink("See all", value: StoreRoute.category(category)).font(.footnote)
            }
        }
        .task(id: filter.sort) {
            let (source, kind, slug) = (source, kind, category.slug)
            pager.show(in: filter.sort == .featured ? nil : filter.sort) {
                try await StoreAPI.list(source, kind: kind, category: slug, offset: $0)
            }
        }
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

/// Results inside a List: a grid of screenshot cards in one row, as on the front page.
struct StoreResults: View {
    let apps: [StoreApp]

    var body: some View {
        if !apps.isEmpty {
            StoreGrid(apps: apps)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
        }
    }
}

/// Apps and watchfaces several to a row, by their screenshots. The grid sits in a single List row, where
/// NavigationLinks would all fire together on a tap: each card is its own borderless button that
/// pushes just its app.
struct StoreGrid: View {
    let apps: [StoreApp]
    /// Called as the last several rows come up, to have more ready by the end.
    var nearEnd: () -> Void = {}
    @Environment(\.storeNavigate) private var navigate

    var body: some View {
        let last = Set(apps.suffix(60).map(\.id))
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 160), spacing: 14, alignment: .top)],
                  spacing: 18) {
            ForEach(apps) { app in
                Button { navigate(.app(app)) } label: { StoreTile(app: app, width: nil) }
                    .buttonStyle(.borderless)
                    .tint(.primary)
                    .onAppear { if last.contains(app.id) { nearEnd() } }
            }
        }
    }
}

extension EnvironmentValues {
    /// Pushes a store page, from views that cannot use NavigationLink.
    @Entry var storeNavigate = StoreNavigator { _ in }
}

/// Pushes a store page. A struct rather than a bare closure, so the environment can compare it:
/// it is set once, so every value counts as the same.
struct StoreNavigator: Equatable {
    let push: (StoreRoute) -> Void
    func callAsFunction(_ route: StoreRoute) { push(route) }
    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

/// A whole collection or category, a page at a time, with its own search and filters, as a
/// scrolling grid of screenshots.
struct StoreListView: View {
    let title: String
    let source: StoreSource
    let kind: StoreKind
    var collection: String?
    var category: String?
    var categories: [StoreCategory]
    @State private var pager = StorePager()
    @State private var query = ""
    @State private var filter: StoreFilter

    init(title: String, source: StoreSource, kind: StoreKind, collection: String? = nil, category: String? = nil,
         categories: [StoreCategory]) {
        self.title = title
        self.source = source
        self.kind = kind
        self.collection = collection
        self.category = category
        self.categories = categories
        // Lists that are an order of their own, such as Most Loved, open in it.
        let ordered = collection != nil && collection != "all"
        _filter = State(initialValue: StoreFilter(sort: ordered ? .featured : .saved))
    }

    /// Whether the store's order is the one picked: both stores have all apps by newest release,
    /// and Pebble its most loved by hearts.
    private var inStoreOrder: Bool {
        switch filter.sort {
        case .featured: return true
        case .newest: return collection == "all"
        case .loved: return collection == "most-loved" && source.id == StoreSource.pebble.id
        case .name: return false
        }
    }

    var body: some View {
        ScrollView {
            // Lazy, so that the footer loads more only once it's scrolled to.
            LazyVStack(spacing: 0) {
                StoreGrid(apps: filter.matching(pager.apps, query: query)) { pager.more() }
                    .padding(.horizontal)
                    .padding(.top, 8)
                StorePagerFooter(pager: pager)
                    .padding(.vertical, 24)
            }
        }
        .task(id: filter.sort) {
            let (source, kind, collection, category) = (source, kind, collection, category)
            pager.show(in: inStoreOrder ? nil : filter.sort) {
                try await StoreAPI.list(source, kind: kind, collection: collection, category: category, offset: $0)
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
                if let installed, PKJSManager.hasSettings(installed) {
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
