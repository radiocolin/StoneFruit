import BackgroundTasks
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WatchConnectivity

extension UTType {
    static let pbw = UTType(importedAs: "com.getpebble.bundle.watchapp", conformingTo: .zip)
}

@main
struct CompanionApp: App {
    @State private var link = WatchLink.shared
    @State private var pkjs = PKJSManager.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        WatchLink.registerBackgroundRefresh()
        // Here, not when a window appears: iOS also launches the app in the background, for its
        // refresh and for messages from the watch, and then no window appears.
        WatchLink.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            RootView(link: link)
                .onOpenURL { url in link.open(url) }
                .task { link.activate() }
                .sheet(item: $pkjs.configRequest) { request in ConfigPageView(request: request) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { link.becameActive() }
                    if phase == .background { WatchLink.scheduleBackgroundRefresh() }
                }
        }
    }
}

/// The iPhone side of StoneFruit and its link to the watch: installs apps, runs their
/// PebbleKit JS, and keeps the timeline, music and app updates going on its own.
@MainActor
@Observable
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()
    #if DEBUG
    static var testRuntime: PKJSRuntime?
    #endif

    enum Connection: Equatable {
        case unsupported, notPaired, appNotInstalled, notReachable, connected
    }

    private(set) var connection = Connection.notPaired
    /// Apps waiting for StoneFruit to be open on the watch, by UUID.
    private(set) var pendingInstalls: [UUID] = []
    /// Of those, the ones put back rather than chosen: installed without opening them.
    private var quietInstalls: Set<UUID> = []
    /// An app being sent: its name and progress, 0 to 1.
    private(set) var sending: (uuid: UUID, name: String, progress: Double)?
    /// Transfers cut off part way, by app: picked up from the next chunk when the watch is back,
    /// if it still holds the rest.
    private var partial: [UUID: (transfer: String, next: Int)] = [:]
    private(set) var toast: Toast?

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let symbol: String
    }

    func show(_ text: String, symbol: String = "checkmark.circle.fill") {
        #if DEBUG
        print("toast: \(text)")
        #endif
        let t = Toast(text: text, symbol: symbol)
        toast = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if self.toast == t { self.toast = nil } }
    }

    // MARK: Lifecycle

    private var activated = false

    func activate() {
        guard !activated else { return }
        activated = true
        #if DEBUG
        setvbuf(stdout, nil, _IOLBF, 0)
        #endif
        pendingInstalls = (UserDefaults.standard.stringArray(forKey: "pendingInstalls") ?? []).compactMap(UUID.init(uuidString:))
        quietInstalls = Set((UserDefaults.standard.stringArray(forKey: "quietInstalls") ?? []).compactMap(UUID.init(uuidString:)))
        // New and updated apps that come with StoneFruit: quietly, so none opens or becomes the
        // watchface.
        let included = AppLibrary.shared.addIncludedApps()
        // New ones only if the watch lacks them: it says when it next reports. A new Pebble
        // has them already.
        WatchSync.shared.offer(included.added.map(\.uuid))
        _ = PluginHost.shared
        startTimelineSync()
        MusicBridge.shared.resume()
        DeveloperConnection.shared.resume()
        guard WCSession.isSupported() else {
            connection = .unsupported
            return
        }
        WCSession.default.delegate = self
        WCSession.default.activate()
        Self.scheduleBackgroundRefresh()
        // Queued until the watch app is open.
        included.updated.forEach { send($0, quiet: true) }
        Task {
            await resyncTimeline()
            await AppUpdater.shared.check()
        }
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        func arg(_ name: String) -> String? {
            args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        if let url = arg("-StoneFruitInstallStore").flatMap(URL.init(string:)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.open(url) }
        }
        // Runs a file as an app's PebbleKit JS, for testing the runtime.
        if let path = arg("-StoneFruitRunJS"), let js = try? String(contentsOfFile: path, encoding: .utf8) {
            var app = PebbleApp(uuid: UUID(), name: "JSTest", author: "", isWatchface: false, configurable: false,
                                hasJS: true, messageKeys: [:])
            app.manifestVersion = 2
            app.permissions = ["Location", "ReadApps", "Internet: example.com"]
            let runtime = PKJSRuntime(app: app, manager: PKJSManager.shared)
            runtime.start(javascript: js)
            Self.testRuntime = runtime
        }
        // Adds a reminder due in `minutes`, for testing Reminders on the timeline.
        if let minutes = arg("-StoneFruitAddReminder").flatMap(Double.init) {
            RemindersSync.shared.addTestReminder(dueIn: minutes)
        }
        if let uuid = arg("-StoneFruitShowConfig").flatMap(UUID.init(uuidString:)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if let app = AppLibrary.shared.app(uuid) { PKJSManager.shared.showConfiguration(for: app) }
            }
        }
        #endif
    }

    func becameActive() {
        DeveloperConnection.shared.resume()
        Task {
            await resyncTimeline()
            await AppUpdater.shared.check()
        }
    }

    // MARK: Background refresh: the timeline and app updates while the app is closed.

    nonisolated private static let refreshTask = "com.colinsentme.stonefruit.refresh"

    nonisolated static func registerBackgroundRefresh() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshTask, using: nil) { task in
            let done = BackgroundTaskOnce(task)
            let work = Task { @MainActor in
                scheduleBackgroundRefresh()
                await WatchLink.shared.resyncTimeline()
                await AppUpdater.shared.check()
                done.complete(success: !Task.isCancelled)
            }
            // Out of time: stop, and say so, or iOS ends the app and runs its refresh less often.
            task.expirationHandler = {
                work.cancel()
                done.complete(success: false)
            }
        }
    }

    nonisolated static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTask)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    // MARK: Apps

    /// A .pbw opened in StoneFruit, or a store link.
    func open(_ url: URL) {
        if url.isFileURL {
            importPBW(from: url)
        } else {
            Task {
                if !(await Installer.shared.install(from: url)) { show("Not a Pebble app link", symbol: "xmark.circle.fill") }
            }
        }
    }

    func importPBW(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let app = try AppLibrary.shared.add(pbw: Data(contentsOf: url))
            send(app)
        } catch {
            show("\(url.lastPathComponent): \(error.localizedDescription)", symbol: "xmark.circle.fill")
        }
    }

    /// Installs an app on the watch now, or as soon as StoneFruit is open there. A quiet one,
    /// put back on a new Pebble, neither opens nor becomes the watchface.
    func send(_ app: PebbleApp, quiet: Bool = false, completion: ((Bool) -> Void)? = nil) {
        // A plugin runs on the phone: there's nothing for the watch.
        if app.isPluginOnly {
            show("\(app.name) added to your iPhone", symbol: "puzzlepiece.extension.fill")
            completion?(true)
            return
        }
        if quiet { quietInstalls.insert(app.uuid) } else { quietInstalls.remove(app.uuid) }
        // One at a time: the rest wait their turn.
        guard connection == .connected, sending == nil || sending?.uuid == app.uuid,
              let data = try? Data(contentsOf: AppLibrary.shared.pbwURL(for: app.uuid)) else {
            queue(app, quietly: quiet || connection == .connected)
            completion?(false)
            return
        }
        // Live messages, in chunks: fast, and what the simulators deliver.
        let chunk = 48 * 1024
        let count = (data.count + chunk - 1) / chunk
        let resume = partial.removeValue(forKey: app.uuid).flatMap { $0.next < count ? $0 : nil }
        let start = resume?.next ?? 0
        sending = (app.uuid, app.name, Double(start) / Double(count))
        sendChunk(start, of: count, data: data, chunk: chunk, transfer: resume?.transfer ?? UUID().uuidString,
                  app: app, completion: completion)
    }

    private func queue(_ app: PebbleApp, quietly: Bool = false) {
        if !pendingInstalls.contains(app.uuid) { pendingInstalls.append(app.uuid) }
        savePending()
        if !quietly { show("\(app.name) will install when StoneFruit is open on your watch", symbol: "clock.fill") }
    }

    private func sendChunk(_ i: Int, of count: Int, data: Data, chunk: Int, transfer: String, app: PebbleApp,
                           completion: ((Bool) -> Void)?) {
        let part = data.subdata(in: i * chunk ..< min(data.count, (i + 1) * chunk))
        let message: [String: Any] = [CompanionKeys.kind: CompanionKeys.pbwChunk, CompanionKeys.transfer: transfer,
                                      CompanionKeys.index: i, CompanionKeys.count: count,
                                      CompanionKeys.name: app.name, CompanionKeys.data: part,
                                      CompanionKeys.quiet: quietInstalls.contains(app.uuid)]
        WCSession.default.sendMessage(message, replyHandler: { reply in
            let ok = reply["ok"] as? Bool ?? true
            Task { @MainActor in
                if !ok && i > 0 {
                    // The watch no longer holds the start (StoneFruit restarted): begin again.
                    self.sending = (app.uuid, app.name, 0)
                    self.sendChunk(0, of: count, data: data, chunk: chunk, transfer: UUID().uuidString, app: app,
                                   completion: completion)
                } else if !ok {
                    self.sending = nil
                    self.queue(app, quietly: self.quietInstalls.contains(app.uuid))
                    completion?(false)
                } else if i + 1 < count {
                    self.sending = (app.uuid, app.name, Double(i + 1) / Double(count))
                    self.sendChunk(i + 1, of: count, data: data, chunk: chunk, transfer: transfer, app: app,
                                   completion: completion)
                } else {
                    self.sending = nil
                    self.pendingInstalls.removeAll { $0 == app.uuid }
                    self.savePending()
                    let quiet = self.quietInstalls.remove(app.uuid) != nil
                    WatchSync.shared.sent(app.uuid)
                    if !quiet { self.show("\(app.name) installed on your watch") }
                    completion?(true)
                    self.flushPending()
                    if self.pendingInstalls.isEmpty { WatchSync.shared.installsFinished() }
                }
            }
        }, errorHandler: { _ in
            Task { @MainActor in
                self.sending = nil
                self.partial[app.uuid] = (transfer, i)
                self.queue(app, quietly: self.quietInstalls.contains(app.uuid))
                completion?(false)
            }
        })
    }

    private func savePending() {
        UserDefaults.standard.set(pendingInstalls.map(\.uuidString), forKey: "pendingInstalls")
        UserDefaults.standard.set(quietInstalls.map(\.uuidString), forKey: "quietInstalls")
    }

    /// Sends the next app waiting for the watch; each one sends the next when it is through.
    private func flushPending() {
        pendingInstalls.removeAll { AppLibrary.shared.app($0) == nil }
        savePending()
        guard sending == nil, connection == .connected, let next = pendingInstalls.first,
              let app = AppLibrary.shared.app(next) else { return }
        send(app, quiet: quietInstalls.contains(next))
    }

    /// Takes an app off the watch and out of the library.
    func remove(_ app: PebbleApp) {
        if !app.isPluginOnly {
            deliver([CompanionKeys.kind: CompanionKeys.appDelete, CompanionKeys.identifier: app.uuid.uuidString])
        }
        pendingInstalls.removeAll { $0 == app.uuid }
        savePending()
        WatchSync.shared.removed(app.uuid)
        AppLibrary.shared.remove(app)
        show("\(app.name) removed")
    }

    /// Opens an app on the watch, installing it first if it isn't there: installing opens it.
    func launch(_ app: PebbleApp) {
        if WatchSync.shared.isOnWatch(app.uuid) == false {
            send(app)
        } else {
            launch(uuid: app.uuid)
        }
    }

    /// Opens an app on the watch; a watchface opened this way becomes the default.
    func launch(uuid: UUID) {
        deliver([CompanionKeys.kind: CompanionKeys.launch, CompanionKeys.identifier: uuid.uuidString])
    }

    // MARK: Messages

    func sendNotification(title: String, body: String, subtitle: String? = nil) {
        deliver([CompanionKeys.kind: CompanionKeys.notification, CompanionKeys.title: title,
                 CompanionKeys.subtitle: subtitle ?? "", CompanionKeys.body: body])
    }

    /// A Pebble Protocol message to PebbleOS on the watch.
    func sendPP(endpoint: UInt16, _ data: Data, onFailure: (() -> Void)? = nil) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            onFailure?()
            return
        }
        let message: [String: Any] = [CompanionKeys.kind: CompanionKeys.pp,
                                      CompanionKeys.endpoint: Int(endpoint), CompanionKeys.data: data]
        session.sendMessage(message, replyHandler: nil) { _ in onFailure?() }
    }

    /// Several messages for one endpoint, in order.
    func sendPP(endpoint: UInt16, _ list: [Data]) {
        deliverLive([CompanionKeys.kind: CompanionKeys.pp, CompanionKeys.endpoint: Int(endpoint),
                     CompanionKeys.list: list])
    }

    /// Only if the watch app is open now; dropped otherwise.
    func deliverLive(_ message: [String: Any]) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(message, replyHandler: nil, errorHandler: nil)
    }

    private var timelineTimer: Timer?
    private var resyncing = false
    private var resyncAgain = false
    private var activationWaiters: [CheckedContinuation<Void, Never>] = []

    /// Returns once the watch session is activated, or after 10 s.
    func waitUntilActivated() async {
        guard WCSession.isSupported(), WCSession.default.activationState != .activated else { return }
        await withCheckedContinuation { c in
            activationWaiters.append(c)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.resumeActivationWaiters() }
        }
    }

    private func resumeActivationWaiters() {
        let waiters = activationWaiters
        activationWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    /// The timeline is a sync job: every 15 minutes while the app runs (and hourly in the
    /// background), the watch gets all of it again.
    private func startTimelineSync() {
        guard timelineTimer == nil else { return }
        timelineTimer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { _ in
            Task { @MainActor in await WatchLink.shared.resyncTimeline() }
        }
    }

    /// Every pin the watch should have, sent again: on connecting and when the watch asks, as
    /// it does once PebbleOS is up. Inserting a pin again replaces it, so this is harmless.
    /// In the background (the watch asked, or the calendar changed) it asks iOS for the time to
    /// finish. One at a time: a request during a sync runs it once more after.
    func resyncTimeline() async {
        if resyncing {
            resyncAgain = true
            return
        }
        resyncing = true
        var background = UIBackgroundTaskIdentifier.invalid
        background = UIApplication.shared.beginBackgroundTask(withName: "Timeline sync") {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        repeat {
            resyncAgain = false
            await waitUntilActivated()
            await CalendarSync.shared.sync()
            await RemindersSync.shared.sync()
            TimelineEmulator.resendAll()
            ShortcutPins.resend()
        } while resyncAgain
        resyncing = false
        if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
    }

    /// Live when the watch app is open, queued for it otherwise.
    func deliver(_ message: [String: Any]) {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil) { _ in session.transferUserInfo(message) }
        } else {
            session.transferUserInfo(message)
        }
    }

    func updateState(_ session: WCSession) {
        let state: Connection
        if !session.isPaired { state = .notPaired }
        else if !session.isWatchAppInstalled { state = .appNotInstalled }
        else if !session.isReachable { state = .notReachable }
        else { state = .connected }
        let connected = state == .connected && connection != .connected
        connection = state
        if connected {
            PKJSManager.shared.requestRunState()
            DeveloperConnection.shared.watchConnected()
            MusicBridge.shared.resume()
            flushPending()
            Task { await resyncTimeline() }
        }
    }

    // MARK: WCSessionDelegate

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let context = UncheckedSendable(session.receivedApplicationContext)
        Task { @MainActor in
            self.resumeActivationWaiters()
            self.updateState(session)
            if WatchSync.shared.update(from: context.value) { PebbleSettings.shared.update(from: context.value) }
            // Nothing from the watch yet, as when this app is new: ask it.
            if context.value[CompanionKeys.flashID] == nil, session.isWatchAppInstalled {
                self.deliver([CompanionKeys.kind: CompanionKeys.report])
            }
        }
    }

    /// The watch's latest PebbleOS settings.
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let context = UncheckedSendable(applicationContext)
        Task { @MainActor in
            if WatchSync.shared.update(from: context.value) { PebbleSettings.shared.update(from: context.value) }
        }
    }

    private let fileChunks = FileChunks.Receiver()

    /// Backups of the watch's Pebble.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        #if DEBUG
        print("watch sync: file from the watch, \(file.metadata ?? [:])")
        #endif
        guard file.metadata?[CompanionKeys.kind] as? String == CompanionKeys.backup else { return }
        WatchSync.received(backup: file.fileURL, metadata: file.metadata ?? [:])
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.updateState(session) }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.updateState(session) }
    }

    /// The watch relays the Pebble Protocol messages the phone handles: PebbleKit JS and music.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Self.receive(message)
    }

    /// Frames for the live view come with a reply handler: the reply tells the watch to send the next.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        if message[CompanionKeys.kind] as? String == FileChunks.kind {
            let box = UncheckedSendable(message)
            let reply = UncheckedSendable(replyHandler)
            Task { @MainActor in
                let (answer, file) = self.fileChunks.take(box.value)
                reply.value(answer)
                if let (data, metadata) = file, metadata[CompanionKeys.kind] as? String == CompanionKeys.backup {
                    WatchSync.shared.received(backup: data, metadata: metadata)
                }
            }
            return
        }
        Self.receive(message)
        replyHandler([:])
    }

    /// Crash reports, queued while the iPhone wasn't reachable.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Self.receive(userInfo)
    }

    nonisolated private static func receive(_ message: [String: Any]) {
        if message[CompanionKeys.kind] as? String == CompanionKeys.crashReport {
            let text = message[CompanionKeys.body] as? String ?? ""
            let date = message[CompanionKeys.date] as? Date ?? Date()
            Task { @MainActor in WatchCrashes.shared.add(text, date: date) }
            return
        }
        if message[CompanionKeys.kind] as? String == CompanionKeys.resync {
            Task { @MainActor in await WatchLink.shared.resyncTimeline() }
            return
        }
        guard let data = message[CompanionKeys.data] as? Data else { return }
        switch message[CompanionKeys.kind] as? String {
        case CompanionKeys.pp:
            guard let endpoint = message[CompanionKeys.endpoint] as? Int else { return }
            Task { @MainActor in PKJSManager.shared.handle(endpoint: UInt16(endpoint), data: data) }
        case CompanionKeys.frame:
            Task { @MainActor in LiveScreen.shared.received(png: data) }
        case CompanionKeys.devFrame:
            Task { @MainActor in DeveloperConnection.shared.fromWatch(data) }
        default:
            break
        }
    }
}

/// Completes a background task once, whether its work finishes or its time runs out first.
final class BackgroundTaskOnce: @unchecked Sendable {
    private let task: BGTask
    private let lock = NSLock()
    private var completed = false

    init(_ task: BGTask) { self.task = task }

    func complete(success: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard !completed else { return }
        completed = true
        task.setTaskCompleted(success: success)
    }
}

struct UncheckedSendable<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

extension UUID {
    /// A stable UUID derived from a string, so that re-syncing updates pins in place.
    init(namespaced string: String) {
        var bytes = [UInt8](repeating: 0, count: 16)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        var hash2: UInt64 = 0x8422_2325_cbf2_9ce4
        for b in string.utf8 {
            hash = (hash ^ UInt64(b)) &* 0x100_0000_01b3
            hash2 = (hash2 ^ UInt64(b)) &* 0x100_0000_01b3 &+ 1
        }
        for i in 0 ..< 8 { bytes[i] = UInt8(truncatingIfNeeded: hash >> (8 * i)) }
        for i in 0 ..< 8 { bytes[8 + i] = UInt8(truncatingIfNeeded: hash2 >> (8 * i)) }
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        self.init(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                         bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
