import EventKit
import Foundation

/// Keeps the next few days of calendar events on the PebbleOS timeline, as the Pebble app
/// does: on launch, when the watch connects, when the calendar changes and in background
/// refreshes. Each time, every event is sent (inserting one again replaces it), deleted ones
/// taken off. Events' alerts become
/// the pins' reminders.
@MainActor
final class CalendarSync {
    static let shared = CalendarSync()

    private let store = EKEventStore()
    private var observing = false
    private static let enabledKey = "calendarSync"
    private static let syncedKey = "calendarSync.synced"

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
    }

    var isAuthorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// Turns syncing on, asking for calendar access. Returns whether it is on.
    func enable() async -> Bool {
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        isEnabled = granted
        if granted { await sync() }
        return granted
    }

    func disable() {
        isEnabled = false
        let synced = Self.synced()
        if !synced.isEmpty {
            WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.pinDelete, CompanionKeys.ids: Array(synced.keys)])
        }
        UserDefaults.standard.removeObject(forKey: Self.syncedKey)
    }

    func start() {
        guard !observing else { return }
        observing = true
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
            Task { @MainActor in await CalendarSync.shared.sync() }
        }
    }

    /// Pins already on the watch: pin id to a hash of what was sent.
    private static func synced() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: syncedKey) as? [String: String] ?? [:]
    }

    func sync() async {
        guard isEnabled, isAuthorized else { return }
        start()
        let start = Calendar.current.startOfDay(for: Date())
        guard let end = Calendar.current.date(byAdding: .day, value: 3, to: start) else { return }
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))

        let previous = Self.synced()
        var current: [String: String] = [:]
        var all: [[String: Any]] = []
        for e in events {
            let id = UUID(namespaced: e.calendarItemIdentifier + "\(e.startDate.timeIntervalSince1970)").uuidString
            let pin: [String: Any] = [
                CompanionKeys.identifier: id,
                CompanionKeys.title: e.title ?? "Event",
                CompanionKeys.location: e.location ?? "",
                CompanionKeys.body: e.notes.map { String($0.prefix(200)) } ?? "",
                CompanionKeys.start: e.startDate as Date,
                CompanionKeys.minutes: Int(e.endDate.timeIntervalSince(e.startDate) / 60),
                CompanionKeys.allDay: e.isAllDay,
                CompanionKeys.alerts: Self.alerts(of: e, due: e.startDate),
            ]
            let hash = "\(e.title ?? "")|\(e.location ?? "")|\(e.startDate.timeIntervalSince1970)|\(e.endDate.timeIntervalSince1970)|\(e.notes?.count ?? 0)|\(Self.alerts(of: e, due: e.startDate))"
            current[id] = hash
            all.append(pin)
        }
        let removed = previous.keys.filter { current[$0] == nil }
        // A complete snapshot, even an empty one: the watch adds what it lacks and removes what's
        // gone, whatever reached it before.
        WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.pins, CompanionKeys.pins: all,
                                  CompanionKeys.source: "calendar", CompanionKeys.from: start, CompanionKeys.until: end])
        if !removed.isEmpty {
            WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.pinDelete, CompanionKeys.ids: Array(removed)])
        }
        UserDefaults.standard.set(current, forKey: Self.syncedKey)
    }

    /// An item's alerts, as minutes before `due`.
    static func alerts(of item: EKCalendarItem, due: Date) -> [Int] {
        (item.alarms ?? []).compactMap { alarm in
            if let date = alarm.absoluteDate { return Int(due.timeIntervalSince(date) / 60) }
            return Int(-alarm.relativeOffset / 60)
        }.sorted()
    }

    /// Sends everything again, e.g. after the watch's flash was erased.
    func resync() async {
        UserDefaults.standard.removeObject(forKey: Self.syncedKey)
        await sync()
    }
}
