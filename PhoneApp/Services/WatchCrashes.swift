import Foundation
import Observation

/// Crash reports from the watch, for Diagnostics: watchOS keeps none an app can read, so the
/// watch writes its own and sends them here.
@MainActor
@Observable
final class WatchCrashes {
    static let shared = WatchCrashes()

    struct Report: Identifiable, Hashable {
        let id: String
        let date: Date
        let text: String

        /// What happened, in a line: the crash, or that watchOS stopped it.
        var summary: String {
            if let crash = text.split(separator: "\n").first(where: { $0.hasPrefix("Crash: ") }) {
                return String(crash.dropFirst(7))
            }
            return "Ended while open"
        }
    }

    private(set) var reports: [Report] = []
    private static let keep = 20

    private static var dir: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WatchCrashes", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private init() { load() }

    func add(_ text: String, date: Date) {
        let name = "\(Int(date.timeIntervalSince1970))-\(abs(text.hashValue) % 100_000).txt"
        try? text.write(to: Self.dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        load()
        // The oldest go.
        for old in reports.dropFirst(Self.keep) {
            try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(old.id))
        }
        load()
    }

    func clear() {
        for report in reports { try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(report.id)) }
        load()
    }

    private func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.dir, includingPropertiesForKeys: nil)) ?? []
        reports = files.compactMap { file in
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                  let seconds = TimeInterval(file.lastPathComponent.split(separator: "-").first ?? "") else { return nil }
            return Report(id: file.lastPathComponent, date: Date(timeIntervalSince1970: seconds), text: text)
        }
        .sorted { $0.date > $1.date }
    }

    /// For sharing: a file named for the crash.
    func file(for report: Report) -> URL {
        Self.dir.appendingPathComponent(report.id)
    }
}
