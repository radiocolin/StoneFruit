import CryptoKit
#if DEBUG && targetEnvironment(simulator)
import Foundation
import ImageIO
import UserNotifications
import SwiftUI

/// Debug builds in the simulator only: drives the watch from a shell. On a watch its polling
/// would cost battery for nothing. Commands are lines appended to `Documents/commands.txt` in the
/// app's data container (`xcrun simctl get_app_container <sim> <bundle> data`):
///
///     click back|up|select|down
///     hold select 1.2
///     tap 100 120
///     swipe 100 180 100 40
///     install /path/to/app.pbw
///     notify Title|Body
///     time
@MainActor
enum DebugCommands {
    /// `settings [row]`: the settings open, scrolled to the row (a Toggle or Picker's label).
    static let showSettings = Notification.Name("DebugCommands.showSettings")
    static var settingsRow: String?

    private static var offset: UInt64 = 0
    private static var timer: Timer?

    static func start() {
        let url = file
        try? Data().write(to: url)
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { poll() }
        }
    }

    /// Appends an input event to Documents/events.txt, for UI tests to check.
    static func record(_ event: String) {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("events.txt")
        let line = Data("\(Date().timeIntervalSince1970) \(event)\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line); try? h.close()
        } else {
            try? line.write(to: url)
        }
    }

    /// A UUID that's the same for the same text.
    private static func debugID(_ text: String) -> UUID {
        let d = Array(Insecure.MD5.hash(data: Data(text.utf8)))
        return UUID(uuid: (d[0], d[1], d[2], d[3], d[4], d[5], d[6], d[7], d[8], d[9], d[10], d[11], d[12], d[13], d[14], d[15]))
    }

    static var file: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("commands.txt")
    }

    private static func poll() {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd(), !data.isEmpty,
              let lastNewline = data.lastIndex(of: 0x0A) else { return }
        offset += UInt64(lastNewline - data.startIndex + 1)
        let text = String(decoding: data[data.startIndex ... lastNewline], as: UTF8.self)
        var delay = 0.0
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated { run(parts, line: String(line)) }
            }
            delay += parts.first == "wait" ? (Double(parts.last ?? "1") ?? 1) : 0.35
        }
    }

    private static func button(_ name: String) -> PebbleEngine.Button? {
        ["back": .back, "up": .up, "select": .select, "down": .down][name]
    }

    private static func run(_ parts: [String], line: String) {
        let engine = PebbleEngine.shared
        guard let cmd = parts.first else { return }
        switch cmd {
        case "click":
            if parts.count > 1, let b = button(parts[1]) { engine.click(b) }
        case "settings":
            settingsRow = parts.count > 1 ? parts.dropFirst().joined(separator: " ") : nil
            NotificationCenter.default.post(name: showSettings, object: nil)
        case "size":
            if parts.count > 1 { UserDefaults.standard.set(parts[1], forKey: "screenSize") }
        case "hold":
            if parts.count > 1, let b = button(parts[1]) {
                engine.button(b, pressed: true)
                let secs = parts.count > 2 ? Double(parts[2]) ?? 1 : 1
                DispatchQueue.main.asyncAfter(deadline: .now() + secs) { engine.button(b, pressed: false) }
            }
        case "tap":
            if parts.count > 2, let x = Double(parts[1]), let y = Double(parts[2]) {
                engine.touch(pressed: true, at: CGPoint(x: x, y: y))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    engine.touch(pressed: false, at: CGPoint(x: x, y: y))
                }
            }
        case "swipe":
            let v = parts.dropFirst().compactMap(Double.init)
            guard v.count == 4 else { return }
            let steps = 8
            for i in 0 ... steps {
                let t = Double(i) / Double(steps)
                let p = CGPoint(x: v[0] + (v[2] - v[0]) * t, y: v[1] + (v[3] - v[1]) * t)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03 * Double(i)) {
                    engine.touch(pressed: true, at: p)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03 * Double(steps + 1)) {
                engine.touch(pressed: false, at: CGPoint(x: v[2], y: v[3]))
            }
        case "install":
            let path = parts.dropFirst().joined(separator: " ")
            if let data = FileManager.default.contents(atPath: path) {
                print("debug: install \(path) -> \(engine.install(pbw: data))")
            }
        case "notify":
            // notify title|body, or title|subtitle|body
            let rest = line.dropFirst("notify ".count).split(separator: "|", maxSplits: 2).map(String.init)
            Notifications.post(on: engine.phone, title: rest.first ?? "Test",
                               subtitle: rest.count > 2 ? rest[1] : "Debug", body: rest.count > 1 ? rest[rest.count - 1] : "")
        case "message":
            // message {json}: as if from the iPhone. A `start` is in minutes from now.
            guard var m = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst("message ".count).utf8)))
                as? [String: Any] else { break }
            if let start = m[CompanionKeys.start] as? Double { m[CompanionKeys.start] = Date() + start * 60 }
            print("debug: message -> \(CompanionReceiver.shared.handle(message: m))")
        case "snapshot":
            // snapshot calendar Title A,Title B: a complete snapshot from the iPhone, the events an
            // hour apart from an hour from now, under ids made from their titles.
            let source = parts.count > 1 ? parts[1] : "calendar"
            let titles = parts.count > 2 ? parts[2...].joined(separator: " ").split(separator: ",").map(String.init) : []
            let pins: [[String: Any]] = titles.enumerated().map { i, title in
                [CompanionKeys.identifier: Self.debugID(title).uuidString, CompanionKeys.title: title,
                 CompanionKeys.start: Date().addingTimeInterval(Double(i + 1) * 3600), CompanionKeys.minutes: 30,
                 CompanionKeys.allDay: false]
            }
            let from = Calendar.current.startOfDay(for: Date())
            _ = CompanionReceiver.shared.handle(message: [
                CompanionKeys.kind: CompanionKeys.pins, CompanionKeys.pins: pins, CompanionKeys.source: source,
                CompanionKeys.from: from, CompanionKeys.until: from.addingTimeInterval(3 * 86400)])
        case "pin":
            // pin [title|location|body|minutes from now]
            let f = line.dropFirst("pin".count).trimmingCharacters(in: .whitespaces)
                .split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            func field(_ i: Int, _ fallback: String) -> String { f.count > i && !f[i].isEmpty ? f[i] : fallback }
            Notifications.pin(on: engine.phone, id: UUID(), title: field(0, "Debug pin"), location: field(1, "Here"),
                              body: field(2, "A pin from the debug channel"),
                              start: Date().addingTimeInterval(60 * (Double(field(3, "30")) ?? 30)),
                              minutes: 30, allDay: false)
        case "todo":
            // A to-do pin due in a minute, reminding when due.
            Notifications.pin(on: engine.phone, id: UUID(), title: "Buy milk", location: "Groceries",
                              body: nil, start: Date().addingTimeInterval(60), minutes: 0, allDay: false,
                              alerts: [0], todo: true)
        case "phase":
            let phases: [String: ScenePhase] = ["active": .active, "inactive": .inactive, "background": .background]
            if parts.count > 1, let phase = phases[parts[1]] { engine.scenePhaseChanged(phase) }
        case "hr":
            // hr <bpm>
            if parts.count > 1, let bpm = Double(parts[1]) { engine.sensors.sendHeartRate(bpm, at: Date()) }
        case "hrday":
            // hrday: a resting day with a 40-minute run at 7:00 and a walk at 12:30
            let start = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date()))!
            let count = min(Int(Date().timeIntervalSince(start) / 60) + 1, 2 * 1440 + 60)
            var steps = [UInt8](repeating: 0, count: count), bpm = [UInt8](repeating: 0, count: count)
            for i in 0..<count {
                let m = i % 1440
                if i % 5 == 0 { bpm[i] = UInt8(62 + (m / 60) % 6) }
                if (420..<460).contains(m) { bpm[i] = UInt8(135 + (m - 420) / 2); steps[i] = 160 }
                if (750..<780).contains(m) { bpm[i] = 98; steps[i] = 105 }
            }
            engine.sensors.sendMinutes(start: start, steps: steps, bpm: bpm)
        case "sleep":
            // sleep: a night from 23:10 to 6:40, deep sleep 0:30-1:40 and 3:00-3:45
            let cal = Calendar.current, today = cal.startOfDay(for: Date())
            func at(_ h: Double) -> Date { today.addingTimeInterval(h * 3600) }
            engine.sensors.sendSleep([(at(-0.83), at(0.5), false), (at(0.5), at(1.67), true),
                                      (at(1.67), at(3), false), (at(3), at(3.75), true),
                                      (at(3.75), at(6.67), false)])
        case "metric":
            // metric <id> <value>: 0 steps, 1 active s, 2 resting kcal, 3 active kcal, 4 m, 5 sleep s
            if parts.count > 2, let id = UInt8(parts[1]), let v = Double(parts[2]) {
                engine.sensors.injectHealth(id, v)
            }
        case "health":
            UserDefaults.standard.set(parts.count < 2 || parts[1] != "off", forKey: "healthEnabled")
            engine.sensors.sendActivityPreferences()
        case "weather":
            WeatherService.shared.refresh(force: true)
        case "layout":
            if parts.count > 1 { UserDefaults.standard.set(parts[1], forKey: "controlLayout") }
        case "launch":
            // As a phone does: AppRunState start with the app's UUID.
            if parts.count > 1, let uuid = UUID(uuidString: parts[1]) {
                var msg = Data([0x01])
                msg.append(withUnsafeBytes(of: uuid.uuid) { Data($0) })
                engine.phone.send(rawEndpoint: 0x34, msg)
            }
        case "order":
            // order <uuid> <uuid> …: the launcher's order, as the iPhone's Arrange sends it.
            let ids = parts.dropFirst().compactMap { UUID(uuidString: $0) }
            var msg = Data([0x01, UInt8(ids.count)])
            for id in ids { msg.append(withUnsafeBytes(of: id.uuid) { Data($0) }) }
            engine.phone.send(rawEndpoint: 0xABCD, msg)
        case "crash":
            // Tests CrashReports: the next launch sends the iPhone a report.
            fatalError("crash command")
        case "backup":
            WatchState.shared.backUp(force: true)
        case "restore":
            // restore yes|no: answers the offer of a backup from the iPhone.
            if parts.count > 1, parts[1] == "yes" { WatchState.shared.acceptRestore() } else { WatchState.shared.declineRestore() }
        case "frame":
            // frame <path>: the Pebble's screen as it is, as a PNG, for the iPhone app's previews.
            let path = parts.dropFirst().joined(separator: " ")
            if let image = engine.frame,
               let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, image, nil)
                print("debug: frame \(path) -> \(CGImageDestinationFinalize(dest))")
            }
        case "shake":
            engine.sensors.simulateTap()
        case "time":
            engine.phone.sendTime()
        case "sunlight":
            engine.sunlight.toggle()
        case "alarms":
            // The alarms scheduled as notifications.
            UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
                for r in requests {
                    print("ALARM \(r.identifier) \(r.content.title) \(r.content.body) \(String(describing: r.trigger))")
                }
                print("ALARMS \(requests.count)")
            }
        case "phone":
            if parts.count > 1 { engine.sensors.setPhoneConnected(parts[1] == "1") }
        case "saver":
            // saver on|off|auto
            if parts.count > 1 { BatterySaver.shared.forced = parts[1] == "auto" ? nil : parts[1] == "on" }
        case "focus":
            FocusBridge.shared.check()
        default:
            break
        }
    }
}
#endif
