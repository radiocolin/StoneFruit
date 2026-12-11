import EventKit
import Foundation

/// Keeps reminders due in the next few days on the PebbleOS timeline, at their due time,
/// with a Complete action: completing one on the Pebble completes it in Reminders.
@MainActor
final class RemindersSync {
    static let shared = RemindersSync()

    private let store = EKEventStore()
    private var observing = false
    private static let enabledKey = "remindersSync"
    /// Pins on the watch: pin id to a hash of what was sent.
    private static let syncedKey = "remindersSync.synced"
    /// Pins on the watch: pin id to the reminder's calendarItemIdentifier.
    private static let itemsKey = "remindersSync.items"

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
    }

    var isAuthorized: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    /// Turns syncing on, asking for access to Reminders. Returns whether it is on.
    func enable() async -> Bool {
        let granted = (try? await store.requestFullAccessToReminders()) ?? false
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
        UserDefaults.standard.removeObject(forKey: Self.itemsKey)
    }

    private func start() {
        guard !observing else { return }
        observing = true
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
            Task { @MainActor in await RemindersSync.shared.sync() }
        }
    }

    private static func synced() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: syncedKey) as? [String: String] ?? [:]
    }

    private static func items() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: itemsKey) as? [String: String] ?? [:]
    }

    func sync() async {
        guard isEnabled, isAuthorized else { return }
        start()
        let from = Calendar.current.startOfDay(for: Date())
        guard let to = Calendar.current.date(byAdding: .day, value: 3, to: from) else { return }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: from, ending: to, calendars: nil)
        let reminders: [EKReminder] = await withCheckedContinuation { c in
            store.fetchReminders(matching: predicate) { c.resume(returning: UncheckedSendable($0 ?? []).value) }
        }

        let previous = Self.synced()
        var current: [String: String] = [:]
        var items: [String: String] = [:]
        var all: [[String: Any]] = []
        for r in reminders {
            guard let components = r.dueDateComponents, let due = Calendar.current.date(from: components) else { continue }
            let allDay = components.hour == nil
            let id = UUID(namespaced: "reminder:" + r.calendarItemIdentifier).uuidString
            // A reminder with a time alerts then, as Reminders does, unless it has its own alerts.
            var alerts = CalendarSync.alerts(of: r, due: due)
            if alerts.isEmpty && !allDay { alerts = [0] }
            let pin: [String: Any] = [
                CompanionKeys.identifier: id,
                CompanionKeys.title: r.title ?? "Reminder",
                CompanionKeys.location: r.calendar?.title ?? "",
                CompanionKeys.body: r.notes.map { String($0.prefix(200)) } ?? "",
                CompanionKeys.start: due,
                CompanionKeys.minutes: 0,
                CompanionKeys.allDay: allDay,
                CompanionKeys.alerts: alerts,
                CompanionKeys.todo: true,
            ]
            let hash = "\(r.title ?? "")|\(r.calendar?.title ?? "")|\(due.timeIntervalSince1970)|\(allDay)|\(r.notes?.count ?? 0)|\(alerts)"
            current[id] = hash
            items[id] = r.calendarItemIdentifier
            all.append(pin)
        }
        let removed = previous.keys.filter { current[$0] == nil }
        // A complete snapshot, even an empty one: the watch adds what it lacks and removes what's
        // gone, whatever reached it before.
        WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.pins, CompanionKeys.pins: all,
                                  CompanionKeys.source: "reminders", CompanionKeys.from: from, CompanionKeys.until: to])
        if !removed.isEmpty {
            WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.pinDelete, CompanionKeys.ids: Array(removed)])
        }
        UserDefaults.standard.set(current, forKey: Self.syncedKey)
        UserDefaults.standard.set(items, forKey: Self.itemsKey)
    }

    func resync() async {
        UserDefaults.standard.removeObject(forKey: Self.syncedKey)
        await sync()
    }

    #if DEBUG
    func addTestReminder(dueIn minutes: Double) {
        let r = EKReminder(eventStore: store)
        r.title = "Test reminder"
        r.calendar = store.defaultCalendarForNewReminders()
        r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute],
                                                              from: Date().addingTimeInterval(minutes * 60))
        do {
            try store.save(r, commit: true)
            print("reminders: added \(r.calendarItemIdentifier)")
        } catch {
            print("reminders: \(error)")
        }
    }
    #endif

    // MARK: Timeline actions (endpoint 0x2CB0)

    static let endpoint: UInt16 = 0x2CB0

    /// An action chosen on a pin or reminder on the Pebble: Complete on a reminder's pin
    /// completes it. Every action is answered, or the Pebble waits for its result.
    func handleAction(_ data: Data) {
        let b = [UInt8](data)
        // InvokeAction: command 0x02, item id, action id, attributes.
        guard b.count >= 18, b[0] == 0x02 else { return }
        let itemID = Data(b[1 ..< 17])
        let done = complete(itemID)
        #if DEBUG
        print("reminders: action on \(itemID.map { String(format: "%02x", $0) }.joined()), completed: \(done)")
        #endif
        reply(itemID, ok: done, subtitle: done ? "Completed" : "Not available")
    }

    private func complete(_ itemID: Data) -> Bool {
        guard isEnabled, isAuthorized else { return false }
        let items = Self.items()
        // The action may come from the pin or from one of its reminders, whose ids are the
        // pin's with its last two bytes changed (Notifications.reminderID on the watch).
        var candidates = [itemID]
        for i in 0 ..< 4 {
            var c = itemID
            c[c.startIndex + 14] ^= 0xA5
            c[c.startIndex + 15] ^= UInt8(i + 1)
            candidates.append(c)
        }
        for c in candidates {
            let pin = c.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }.uuidString
            guard let identifier = items[pin],
                  let reminder = store.calendarItem(withIdentifier: identifier) as? EKReminder else { continue }
            reminder.isCompleted = true
            do {
                try store.save(reminder, commit: true)
            } catch {
                return false
            }
            // Off the timeline once the Pebble has shown the result.
            Task {
                try? await Task.sleep(for: .seconds(3))
                WatchLink.shared.deliver([CompanionKeys.kind: CompanionKeys.pinDelete, CompanionKeys.ids: [pin]])
            }
            var synced = Self.synced()
            synced[pin] = nil
            UserDefaults.standard.set(synced, forKey: Self.syncedKey)
            return true
        }
        return false
    }

    private func reply(_ itemID: Data, ok: Bool, subtitle: String) {
        // PhoneResponse: command 0x11, item id, ACK or NACK, then attributes (subtitle).
        var msg = Data([0x11])
        msg.append(itemID)
        msg.append(ok ? 0x00 : 0x01)
        msg.append(1)
        let text = Data(subtitle.utf8)
        msg.append(2)
        msg.append(UInt8(text.count & 0xFF))
        msg.append(UInt8(text.count >> 8))
        msg.append(text)
        WatchLink.shared.sendPP(endpoint: Self.endpoint, msg)
    }
}
