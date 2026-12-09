import Foundation
import WatchConnectivity

/// A file sent as a run of messages while the other side is reachable: sooner than
/// `transferFile`, which can wait for hours, and it works between simulators, where files don't
/// arrive. Each message waits for the last one's reply.
enum FileChunks {
    static let kind = "fileChunk"
    private static let size = 48 * 1024

    /// Sends `data`; `metadata` arrives with it, as with `transferFile`.
    @MainActor
    static func send(_ data: Data, metadata: [String: Any], done: @escaping @MainActor (Bool) -> Void) {
        let count = max(1, (data.count + size - 1) / size)
        let transfer = UUID().uuidString
        func next(_ i: Int) {
            guard WCSession.default.isReachable else { return done(false) }
            var message: [String: Any] = [CompanionKeys.kind: kind, CompanionKeys.transfer: transfer,
                                          CompanionKeys.index: i, CompanionKeys.count: count,
                                          CompanionKeys.data: data.subdata(in: i * size ..< min((i + 1) * size, data.count))]
            if i == 0 { message["metadata"] = metadata }
            WCSession.default.sendMessage(message, replyHandler: { reply in
                let ok = reply["ok"] as? Bool ?? false
                Task { @MainActor in
                    if !ok { return done(false) }
                    if i + 1 < count { next(i + 1) } else { done(true) }
                }
            }, errorHandler: { _ in
                Task { @MainActor in done(false) }
            })
        }
        next(0)
    }

    /// Puts a file back together, a message at a time.
    @MainActor
    final class Receiver {
        private var transfer: String?
        private var data = Data()
        private var received = 0
        private var metadata: [String: Any] = [:]

        /// The reply for the message, and the file with its metadata once it's whole.
        func take(_ message: [String: Any]) -> (reply: [String: Any], file: (Data, [String: Any])?) {
            guard let id = message[CompanionKeys.transfer] as? String,
                  let index = message[CompanionKeys.index] as? Int, let count = message[CompanionKeys.count] as? Int,
                  let part = message[CompanionKeys.data] as? Data else { return (["ok": false], nil) }
            if index == 0 {
                transfer = id
                data = Data()
                received = 0
                metadata = message["metadata"] as? [String: Any] ?? [:]
            }
            guard transfer == id, received == index else { return (["ok": false], nil) }
            data.append(part)
            received += 1
            guard received == count else { return (["ok": true], nil) }
            defer { transfer = nil; data = Data() }
            return (["ok": true], (data, metadata))
        }
    }
}
