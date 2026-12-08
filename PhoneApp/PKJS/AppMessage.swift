import Foundation

/// A value in an AppMessage dictionary.
enum AppMessageValue {
    case bytes([UInt8])
    case string(String)
    case uint(UInt32, width: Int)
    case int(Int32, width: Int)

    /// From a value a PKJS app put in its dictionary: numbers become int32, booleans 1 or 0,
    /// strings C strings and arrays bytes, as in the Pebble mobile apps.
    init?(json: Any) {
        switch json {
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID():
            self = .int(n.boolValue ? 1 : 0, width: 4)
        case let n as NSNumber:
            self = .int(Int32(truncatingIfNeeded: n.int64Value), width: 4)
        case let s as String:
            self = .string(s)
        case let a as [Any]:
            self = .bytes(a.map { UInt8(truncatingIfNeeded: ($0 as? NSNumber)?.intValue ?? 0) })
        default:
            return nil
        }
    }

    var jsonValue: Any {
        switch self {
        case .bytes(let b): return b.map(Int.init)
        case .string(let s): return s
        case .uint(let v, _): return Int(v)
        case .int(let v, _): return Int(v)
        }
    }
}

/// The AppMessage endpoint (0x30): pushes of key-value tuples to and from a watchapp, each
/// acknowledged by its transaction id.
enum AppMessage {
    static let endpoint: UInt16 = 0x30
    static let push: UInt8 = 0x01
    static let ack: UInt8 = 0xFF
    static let nack: UInt8 = 0x7F

    static func push(transaction: UInt8, uuid: UUID, tuples: [(UInt32, AppMessageValue)]) -> Data {
        var d = Data([push, transaction])
        d.append(withUnsafeBytes(of: uuid.uuid) { Data($0) })
        d.append(UInt8(tuples.count))
        for (key, value) in tuples {
            d.appendLE(key)
            switch value {
            case .bytes(let b):
                d.append(0); d.appendLE(UInt16(b.count)); d.append(contentsOf: b)
            case .string(let s):
                let bytes = Array(s.utf8) + [0]
                d.append(1); d.appendLE(UInt16(bytes.count)); d.append(contentsOf: bytes)
            case .uint(let v, let w):
                d.append(2); d.appendLE(UInt16(w)); d.append(le(Int64(v), width: w))
            case .int(let v, let w):
                d.append(3); d.appendLE(UInt16(w)); d.append(le(Int64(v), width: w))
            }
        }
        return d
    }

    private static func le(_ v: Int64, width: Int) -> Data {
        var d = Data()
        for i in 0 ..< width { d.append(UInt8(truncatingIfNeeded: v >> (8 * i))) }
        return d
    }

    static func reply(_ command: UInt8, transaction: UInt8) -> Data { Data([command, transaction]) }

    struct Push {
        let transaction: UInt8
        let uuid: UUID
        let tuples: [(UInt32, AppMessageValue)]
    }

    static func parsePush(_ d: Data) -> Push? {
        let b = [UInt8](d)
        guard b.count >= 19, b[0] == push else { return nil }
        let uuid = UUID(uuid: (b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15], b[16], b[17]))
        var tuples: [(UInt32, AppMessageValue)] = []
        var p = 19
        for _ in 0 ..< Int(b[18]) {
            guard p + 7 <= b.count else { return nil }
            let key = UInt32(b[p]) | UInt32(b[p + 1]) << 8 | UInt32(b[p + 2]) << 16 | UInt32(b[p + 3]) << 24
            let type = b[p + 4]
            let len = Int(b[p + 5]) | Int(b[p + 6]) << 8
            p += 7
            guard p + len <= b.count else { return nil }
            let bytes = Array(b[p ..< p + len])
            p += len
            func int(_ signed: Bool) -> Int64 {
                var v: UInt64 = 0
                for (i, x) in bytes.enumerated() { v |= UInt64(x) << (8 * UInt64(i)) }
                if signed, let last = bytes.last, last & 0x80 != 0, bytes.count < 8 {
                    v |= ~UInt64(0) << (8 * UInt64(bytes.count))
                }
                return Int64(bitPattern: v)
            }
            switch type {
            case 1: tuples.append((key, .string(String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))))
            case 2: tuples.append((key, .uint(UInt32(truncatingIfNeeded: int(false)), width: len)))
            case 3: tuples.append((key, .int(Int32(truncatingIfNeeded: int(true)), width: len)))
            default: tuples.append((key, .bytes(bytes)))
            }
        }
        return Push(transaction: b[1], uuid: uuid, tuples: tuples)
    }
}
