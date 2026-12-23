import Foundation
import PebbleOS
import UserNotifications

/// PebbleOS's alarms, kept as scheduled watchOS notifications so that they ring when
/// StoneFruit isn't running: PebbleOS only runs while the app does. While it's in front,
/// PebbleOS rings its own alarm and the notification stays quiet.
final class Alarms: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = Alarms()

    private static let prefix = "pebble.alarm."
    private static let category = "pebble.alarm"
    private static let snooze = "snooze"
    private static let vibration = "pebble.vibration."
    private let center = UNUserNotificationCenter.current()
    /// On the main thread.
    private var asked = false
    private var lastVibration = Date.distantPast

    struct Alarm {
        let id: Int
        let hour: Int
        let minute: Int
        /// Bit 0 Sunday; 0 for once.
        let days: UInt8
        let smart: Bool
    }

    func start() {
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category,
                                   actions: [UNNotificationAction(identifier: Self.snooze, title: "Snooze")],
                                   intentIdentifiers: []),
        ])
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        pbl_embed_set_alarms_callback({ list, count, ctx in
            let alarms = (0 ..< Int(count)).compactMap { i -> Alarm? in
                let a = list![i]
                guard a.enabled else { return nil }
                return Alarm(id: Int(a.id), hour: Int(a.hour), minute: Int(a.minute), days: a.days, smart: a.smart)
            }
            Unmanaged<Alarms>.fromOpaque(ctx!).takeUnretainedValue().schedule(alarms)
        }, ctx)
    }

    private func schedule(_ alarms: [Alarm]) {
        center.getPendingNotificationRequests { [self] pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix(Self.prefix) && !$0.hasSuffix(".snoozed") }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard !alarms.isEmpty else { return }
            center.requestAuthorization(options: [.alert, .sound]) { [self] granted, error in
                #if DEBUG
                print("alarms: \(alarms.count) to schedule, notifications \(granted ? "allowed" : "not allowed") \(error.map { "\($0)" } ?? "")")
                #endif
                guard granted else { return }
                for alarm in alarms { add(alarm) }
            }
        }
    }

    /// Asks to send notifications, which vibrations need while the wrist is down.
    func askOnce() {
        guard !asked else { return }
        asked = true
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Alerts through watchOS, with a notification that has a sound and nothing to show: the
    /// app's own haptics do nothing while the wrist is down. A pattern that repeats, such as
    /// an alarm's, alerts every other second.
    func vibrate() {
        guard Date().timeIntervalSince(lastVibration) >= 2 else { return }
        lastVibration = Date()
        let content = UNMutableNotificationContent()
        content.sound = .default
        center.add(UNNotificationRequest(identifier: Self.vibration + UUID().uuidString, content: content, trigger: nil)) { error in
            #if DEBUG
            print("vibration: notification \(error.map { "failed: \($0)" } ?? "sent")")
            #endif
        }
    }

    private func add(_ alarm: Alarm) {
        let content = content(smart: alarm.smart, hour: alarm.hour, minute: alarm.minute)
        if alarm.days == 0 {
            // Once: the next time it comes round.
            var when = DateComponents(hour: alarm.hour, minute: alarm.minute)
            let next = Calendar.current.nextDate(after: Date(), matching: when, matchingPolicy: .nextTime) ?? Date()
            when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: next)
            request("\(Self.prefix)\(alarm.id)", content, UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
            return
        }
        for day in 0 ..< 7 where alarm.days & (1 << day) != 0 {
            // Calendar weekdays run 1 (Sunday) to 7.
            let when = DateComponents(hour: alarm.hour, minute: alarm.minute, weekday: day + 1)
            request("\(Self.prefix)\(alarm.id).\(day)", content, UNCalendarNotificationTrigger(dateMatching: when, repeats: true))
        }
    }

    private func content(smart: Bool, hour: Int, minute: Int) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = smart ? "Smart Alarm" : "Alarm"
        var time = DateComponents()
        time.hour = hour
        time.minute = minute
        if let date = Calendar.current.date(from: time) {
            content.body = date.formatted(date: .omitted, time: .shortened)
        }
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.categoryIdentifier = Self.category
        return content
    }

    private func request(_ id: String, _ content: UNNotificationContent, _ trigger: UNNotificationTrigger) {
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: UNUserNotificationCenterDelegate

    /// In front, PebbleOS rings the alarm itself.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        let id = notification.request.identifier
        #if DEBUG
        print("notification in front: \(id)")
        #endif
        done(id.hasPrefix(Self.prefix) ? [] : id.hasPrefix(Self.vibration) ? [.sound] : [.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let rang = response.notification.request
        if response.actionIdentifier == Self.snooze, rang.identifier.hasPrefix(Self.prefix) {
            // As PebbleOS's alarm snoozes: ten minutes.
            request("\(Self.prefix)\(UUID().uuidString).snoozed", rang.content,
                    UNTimeIntervalNotificationTrigger(timeInterval: 600, repeats: false))
        }
        done()
    }
}
