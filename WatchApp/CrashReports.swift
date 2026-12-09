import Foundation
import MachO
import WatchConnectivity
import WatchKit

/// Crash reports for the iPhone's Diagnostics: watchOS keeps none an app can read.
///
/// CrashRecorder writes one when StoneFruit crashes. A crash it can't see (watchOS stopping
/// StoneFruit for using too much memory, or for not responding) leaves the marker of an app
/// that was open, which makes a shorter report. Each goes to the iPhone the next launch.
enum CrashReports {
    private static var dir: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Crashes", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static var crashURL: URL { dir.appendingPathComponent("crash.txt") }
    private static var openURL: URL { dir.appendingPathComponent("open") }
    private static var outboxURL: URL {
        let url = dir.appendingPathComponent("outbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// At launch, before anything else: keeps last time's report and starts recording.
    static func install() {
        let fm = FileManager.default
        if let text = try? String(contentsOf: crashURL, encoding: .utf8) {
            keep(readable(text))
            try? fm.removeItem(at: crashURL)
            try? fm.removeItem(at: openURL)
        } else if fm.fileExists(atPath: openURL.path) {
            let when = (try? fm.attributesOfItem(atPath: openURL.path)[.modificationDate] as? Date) ?? Date()
            keep(header + "Opened: \(when.formatted(date: .abbreviated, time: .standard))\n\n"
                 + "StoneFruit ended while it was open, without crashing. watchOS stops an app that uses "
                 + "too much memory or stops responding, and an app being debugged from Xcode ends this way too.\n")
            try? fm.removeItem(at: openURL)
        }
        crash_recorder_install(crashURL.path, header)
        NSSetUncaughtExceptionHandler { exception in
            crash_recorder_note("\(exception.name.rawValue): \(exception.reason ?? "")")
        }
    }

    /// Whether StoneFruit is open: a launch that finds it was, without a crash, was stopped.
    static func setOpen(_ open: Bool) {
        if open {
            FileManager.default.createFile(atPath: openURL.path, contents: nil)
        } else {
            try? FileManager.default.removeItem(at: openURL)
        }
    }

    /// PebbleOS's console, the last of which goes in a report.
    static func log(_ bytes: UnsafeBufferPointer<UInt8>) {
        crash_recorder_log(bytes.baseAddress, bytes.count)
    }

    /// Sends the reports waiting to go while the iPhone is reachable, each deleted once it says
    /// it has it. Going to the background, `queue` hands the rest to watchOS to deliver later.
    static func send(queue: Bool = false) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isCompanionAppInstalled else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: outboxURL, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "txt" {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let date = (try? FileManager.default.attributesOfItem(atPath: file.path)[.creationDate] as? Date) ?? Date()
            let message: [String: Any] = [CompanionKeys.kind: CompanionKeys.crashReport, CompanionKeys.body: text,
                                          CompanionKeys.date: date]
            if session.isReachable {
                session.sendMessage(message, replyHandler: { _ in
                    try? FileManager.default.removeItem(at: file)
                }, errorHandler: nil)
            } else if queue {
                session.transferUserInfo(message)
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private static func keep(_ text: String) {
        let file = outboxURL.appendingPathComponent("\(Int(Date().timeIntervalSince1970)).txt")
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }

    /// The crash's time, which the handler can only write as seconds, as a date.
    private static func readable(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            guard line.hasPrefix("Time: "), let seconds = TimeInterval(line.dropFirst(6)) else { return String(line) }
            return "Time: " + Date(timeIntervalSince1970: seconds).formatted(date: .abbreviated, time: .standard)
        }.joined(separator: "\n")
    }

    /// What the report is of, for reading its backtrace: the build, the watch, and where the
    /// app and PebbleOS were loaded, with their UUIDs to find their symbols.
    private static let header: String = {
        let device = WKInterfaceDevice.current()
        var model = utsname()
        uname(&model)
        let machine = withUnsafeBytes(of: model.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        var text = "StoneFruit \(PebbleBackup.version) on \(machine), \(device.systemName) \(device.systemVersion)\n"
        text += "Images:\n"
        for i in 0 ..< _dyld_image_count() {
            guard let name = _dyld_get_image_name(i).map({ String(cString: $0) }),
                  name.contains("/StoneFruit") || name.contains("PebbleOS.framework"),
                  let header = _dyld_get_image_header(i) else { continue }
            text += "  \(URL(fileURLWithPath: name).lastPathComponent) at \(String(format: "0x%lx", Int(bitPattern: header)))"
            if let uuid = uuid(of: header) { text += " \(uuid)" }
            text += "\n"
        }
        return text
    }()

    private static func uuid(of header: UnsafePointer<mach_header>) -> String? {
        guard header.pointee.magic == MH_MAGIC_64 else { return nil }
        var command = UnsafeRawPointer(header).advanced(by: MemoryLayout<mach_header_64>.size)
        for _ in 0 ..< header.pointee.ncmds {
            let load = command.load(as: load_command.self)
            if load.cmd == LC_UUID {
                let u = command.load(as: uuid_command.self).uuid
                return UUID(uuid: u).uuidString
            }
            command = command.advanced(by: Int(load.cmdsize))
        }
        return nil
    }
}
