import AppIntents
import Foundation

// StoneFruit's actions in Shortcuts, on the iPhone and on the watch. Each makes a message as the
// iPhone sends the watch (CompanionKeys): the iPhone sends it, and the watch handles it itself.
//
// They return whether PebbleOS has it now. It hasn't while StoneFruit is closed on the watch, as
// PebbleOS runs only while the app does: from the iPhone the message then waits for the app, and
// on the watch the action opens it.

struct SendPebbleNotification: AppIntent {
    static let title: LocalizedStringResource = "Send Pebble Notification"
    static let description = IntentDescription("Shows a notification on the Pebble.")
    #if os(watchOS)
    static let openAppWhenRun = true
    #endif

    @Parameter(title: "Title")
    var heading: String

    @Parameter(title: "Subtitle")
    var subtitle: String?

    @Parameter(title: "Message", inputOptions: .init(multiline: true))
    var message: String?

    @Parameter(title: "Icon", default: .generic)
    var icon: PebbleIcon

    @Parameter(title: "Color")
    var color: PebbleColor?

    @Parameter(title: "Vibration")
    var vibration: PebbleVibration?

    static var parameterSummary: some ParameterSummary {
        Summary("Send \(\.$heading) to the Pebble") {
            \.$message
            \.$subtitle
            \.$icon
            \.$color
            \.$vibration
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        var m: [String: Any] = [
            CompanionKeys.kind: CompanionKeys.notification, CompanionKeys.title: heading,
            CompanionKeys.subtitle: subtitle ?? "", CompanionKeys.body: message ?? "",
            CompanionKeys.icon: Int(icon.resource), CompanionKeys.date: Date(),
        ]
        if let color { m[CompanionKeys.color] = Int(color.argb) }
        if let vibration { m[CompanionKeys.vibration] = vibration.durations }
        return .result(value: try await PebbleActions.send(m))
    }
}

enum QuietTimeChange: String, AppEnum {
    case on, off, toggle

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Quiet Time Change"
    static let caseDisplayRepresentations: [QuietTimeChange: DisplayRepresentation] = [
        .on: "On", .off: "Off", .toggle: "Toggle",
    ]
}

struct SetPebbleQuietTime: AppIntent {
    static let title: LocalizedStringResource = "Set Pebble Quiet Time"
    static let description = IntentDescription("Turns Quiet Time on the Pebble on or off.")
    #if os(watchOS)
    static let openAppWhenRun = true
    #endif

    @Parameter(title: "Quiet Time", default: .on)
    var change: QuietTimeChange

    static var parameterSummary: some ParameterSummary { Summary("Set Pebble Quiet Time: \(\.$change)") }

    init() {}
    init(_ change: QuietTimeChange) { self.change = change }

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value: try await PebbleActions.send([CompanionKeys.kind: CompanionKeys.quietTime,
                                                     CompanionKeys.value: change.rawValue]))
    }
}

struct AddPebblePin: AppIntent {
    static let title: LocalizedStringResource = "Add Pebble Timeline Pin"
    static let description = IntentDescription("Puts an event on the Pebble's timeline.")
    #if os(watchOS)
    static let openAppWhenRun = true
    #endif

    @Parameter(title: "Title")
    var heading: String

    @Parameter(title: "Date", kind: .dateTime)
    var start: Date

    @Parameter(title: "Minutes Long", default: 0, inclusiveRange: (0, 1440))
    var minutes: Int

    @Parameter(title: "Location")
    var location: String?

    @Parameter(title: "Notes", inputOptions: .init(multiline: true))
    var notes: String?

    @Parameter(title: "Icon", default: .scheduled)
    var icon: PebbleIcon

    @Parameter(title: "Remind Minutes Before", inclusiveRange: (0, 10080))
    var reminder: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$heading) to the Pebble's timeline at \(\.$start)") {
            \.$minutes
            \.$location
            \.$notes
            \.$icon
            \.$reminder
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let m: [String: Any] = [
            CompanionKeys.kind: CompanionKeys.pin, CompanionKeys.identifier: UUID().uuidString,
            CompanionKeys.title: heading, CompanionKeys.start: start, CompanionKeys.minutes: minutes,
            CompanionKeys.location: location ?? "", CompanionKeys.body: notes ?? "",
            CompanionKeys.icon: Int(icon.resource), CompanionKeys.alerts: reminder.map { [$0] } ?? [],
        ]
        return .result(value: try await PebbleActions.send(m))
    }
}

struct OpenPebbleApp: AppIntent {
    static let title: LocalizedStringResource = "Open Pebble App"
    static let description = IntentDescription("Opens an app on the Pebble.")
    #if os(watchOS)
    static let openAppWhenRun = true
    #endif

    @Parameter(title: "App")
    var app: PebbleAppEntity

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$app) on the Pebble") }

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value: try await PebbleActions.open(app.id))
    }
}

struct SetPebbleWatchface: AppIntent {
    static let title: LocalizedStringResource = "Set Pebble Watchface"
    static let description = IntentDescription("Changes the Pebble's watchface.")
    #if os(watchOS)
    static let openAppWhenRun = true
    #endif

    @Parameter(title: "Watchface")
    var face: PebbleFaceEntity

    static var parameterSummary: some ParameterSummary { Summary("Set the Pebble's watchface to \(\.$face)") }

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value: try await PebbleActions.open(face.id))
    }
}

enum PebbleAlarmDays: String, AppEnum {
    case once, everyDay, weekdays, weekends

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Pebble Alarm Days"
    static let caseDisplayRepresentations: [PebbleAlarmDays: DisplayRepresentation] = [
        .once: "Once", .everyDay: "Every Day", .weekdays: "Weekdays", .weekends: "Weekends",
    ]

    /// Bit 0 is Sunday.
    var bits: Int {
        switch self {
        case .once: return 0
        case .everyDay: return 0x7F
        case .weekdays: return 0x3E
        case .weekends: return 0x41
        }
    }
}

struct SetPebbleAlarm: AppIntent {
    static let title: LocalizedStringResource = "Set Pebble Alarm"
    static let description = IntentDescription("Sets an alarm on the Pebble, or turns it on if it's there already.")
    #if os(watchOS)
    static let openAppWhenRun = true
    #endif

    @Parameter(title: "Time", kind: .time)
    var time: Date

    @Parameter(title: "Repeat", default: .once)
    var days: PebbleAlarmDays

    @Parameter(title: "Smart Alarm", default: false)
    var smart: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Set a Pebble alarm for \(\.$time)") {
            \.$days
            \.$smart
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let at = Calendar.current.dateComponents([.hour, .minute], from: time)
        return .result(value: try await PebbleActions.send([
            CompanionKeys.kind: CompanionKeys.alarm, CompanionKeys.hour: at.hour ?? 0,
            CompanionKeys.minutes: at.minute ?? 0, CompanionKeys.days: days.bits, CompanionKeys.smart: smart,
        ]))
    }
}

struct VibratePebble: AppIntent {
    static let title: LocalizedStringResource = "Vibrate Pebble"
    static let description = IntentDescription("Vibrates the Pebble, while StoneFruit is open on the watch.")
    #if os(watchOS)
    static let openAppWhenRun = true
    #endif

    @Parameter(title: "Vibration", default: .double)
    var vibration: PebbleVibration

    static var parameterSummary: some ParameterSummary { Summary("Vibrate the Pebble: \(\.$vibration)") }

    func perform() async throws -> some IntentResult {
        // Now or not at all: hours later it would mean nothing.
        _ = try await PebbleActions.send([CompanionKeys.kind: CompanionKeys.vibrate,
                                          CompanionKeys.vibration: vibration.durations], onlyNow: true)
        return .result()
    }
}

struct PebbleShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SendPebbleNotification(), phrases: ["Send a \(.applicationName) notification"],
                    shortTitle: "Send Notification", systemImageName: "bell")
        AppShortcut(intent: SetPebbleQuietTime(.toggle), phrases: ["Toggle \(.applicationName) Quiet Time"],
                    shortTitle: "Quiet Time", systemImageName: "moon")
        AppShortcut(intent: SetPebbleWatchface(), phrases: ["Change my \(.applicationName) watchface"],
                    shortTitle: "Set Watchface", systemImageName: "clock")
        AppShortcut(intent: OpenPebbleApp(), phrases: ["Open a \(.applicationName) app"],
                    shortTitle: "Open App", systemImageName: "square.grid.2x2")
        AppShortcut(intent: SetPebbleAlarm(), phrases: ["Set a \(.applicationName) alarm"],
                    shortTitle: "Set Alarm", systemImageName: "alarm")
        AppShortcut(intent: AddPebblePin(), phrases: ["Add a \(.applicationName) pin"],
                    shortTitle: "Add Pin", systemImageName: "pin")
    }
}
