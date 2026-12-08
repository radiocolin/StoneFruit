import Compression
import Foundation

/// Reads the entries of a ZIP archive (a .pbw), stored or deflated.
struct ZipReader {
    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let size: Int
        let localHeaderOffset: Int
    }

    let data: Data
    private(set) var entries: [String: Entry] = [:]

    init?(data: Data) {
        self.data = data
        guard let eocd = Self.findEndOfCentralDirectory(data) else { return nil }
        let count = Int(data.le16(eocd + 10))
        var p = Int(data.le32(eocd + 16))
        for _ in 0 ..< count {
            guard p + 46 <= data.count, data.le32(p) == 0x0201_4B50 else { return nil }
            let method = data.le16(p + 10)
            let csize = Int(data.le32(p + 20))
            let size = Int(data.le32(p + 24))
            let nameLen = Int(data.le16(p + 28))
            let extraLen = Int(data.le16(p + 30))
            let commentLen = Int(data.le16(p + 32))
            let offset = Int(data.le32(p + 42))
            guard p + 46 + nameLen <= data.count else { return nil }
            let name = String(decoding: data[data.startIndex + p + 46 ..< data.startIndex + p + 46 + nameLen], as: UTF8.self)
            entries[name] = Entry(name: name, method: method, compressedSize: csize, size: size, localHeaderOffset: offset)
            p += 46 + nameLen + extraLen + commentLen
        }
    }

    func contents(of name: String) -> Data? {
        guard let e = entries[name] else { return nil }
        let h = e.localHeaderOffset
        guard h + 30 <= data.count, data.le32(h) == 0x0403_4B50 else { return nil }
        let start = h + 30 + Int(data.le16(h + 26)) + Int(data.le16(h + 28))
        guard start + e.compressedSize <= data.count else { return nil }
        let raw = data.subdata(in: data.startIndex + start ..< data.startIndex + start + e.compressedSize)
        switch e.method {
        case 0:
            return raw
        case 8:
            if e.size == 0 { return Data() }
            var out = Data(count: e.size)
            let written = out.withUnsafeMutableBytes { dst in
                raw.withUnsafeBytes { src in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, e.size,
                                              src.bindMemory(to: UInt8.self).baseAddress!, raw.count,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            return written == e.size ? out : nil
        default:
            return nil
        }
    }

    private static func findEndOfCentralDirectory(_ data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        var p = data.count - 22
        let stop = max(0, data.count - 22 - 65_535)
        while p >= stop {
            if data.le32(p) == 0x0605_4B50 { return p }
            p -= 1
        }
        return nil
    }
}

extension Data {
    func le16(_ offset: Int) -> UInt16 {
        let i = startIndex + offset
        return UInt16(self[i]) | UInt16(self[i + 1]) << 8
    }

    func le32(_ offset: Int) -> UInt32 {
        let i = startIndex + offset
        return UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }

    mutating func appendLE<T: FixedWidthInteger>(_ v: T) {
        Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) }
    }
}
