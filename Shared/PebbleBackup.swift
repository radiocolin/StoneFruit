import Compression
import Foundation

/// A backup of the watch's Pebble: its flash and the apps' scripts StoneFruit keeps beside it,
/// in one LZFSE-compressed archive. A fresh flash is 32 MB but mostly erased, so a backup is
/// a few hundred kilobytes to a few megabytes.
///
/// The archive: "SFBK", a version byte, then entries of a name (UInt16 length, UTF-8), and data
/// (UInt32 length), ending with an empty name. All integers little-endian.
enum PebbleBackup {
    static let flashName = "flash.bin"
    static let scriptsPrefix = "pkjs/"
    private static let magic = Data("SFBK".utf8) + [1]

    enum Failure: Error { case corrupt, truncated }

    /// Writes an archive, compressed, with the flash (which `flash` hands over while it may not
    /// change) and every file of `scripts`.
    static func make(flash: UnsafeRawBufferPointer, scripts: URL) throws -> Data {
        var out = Data()
        let filter = try OutputFilter(.compress, using: .lzfse) { if let d = $0 { out.append(d) } }
        try filter.write(magic)
        try write(entry: flashName, length: flash.count, to: filter)
        // In pieces: the whole flash at once would be a second copy of it in memory.
        let piece = 256 * 1024
        var offset = 0
        while offset < flash.count {
            let end = min(offset + piece, flash.count)
            try filter.write(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: flash.baseAddress! + offset),
                                  count: end - offset, deallocator: .none))
            offset = end
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: scripts, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            guard let data = try? Data(contentsOf: file) else { continue }
            try write(entry: scriptsPrefix + file.lastPathComponent, length: data.count, to: filter)
            try filter.write(data)
        }
        try filter.write(Data([0, 0]))
        try filter.finalize()
        return out
    }

    private static func write(entry name: String, length: Int, to filter: OutputFilter) throws {
        let n = Data(name.utf8)
        var header = Data()
        header.append(contentsOf: [UInt8(n.count & 0xff), UInt8(n.count >> 8)])
        header.append(n)
        header.append(contentsOf: (0 ..< 4).map { UInt8(truncatingIfNeeded: length >> (8 * $0)) })
        try filter.write(header)
    }

    /// Unpacks an archive: the flash to `flash`, through a file beside it that replaces it only
    /// once whole, and the scripts into `scripts`.
    static func restore(_ archive: Data, flash: URL, scripts: URL) throws {
        var position = 0
        let filter = try InputFilter(.decompress, using: .lzfse) { (length: Int) -> Data? in
            guard position < archive.count else { return nil }
            let end = min(position + length, archive.count)
            defer { position = end }
            return archive.subdata(in: position ..< end)
        }
        func read(_ count: Int) throws -> Data {
            var data = Data()
            while data.count < count {
                guard let more = try filter.readData(ofLength: count - data.count), !more.isEmpty else {
                    throw Failure.truncated
                }
                data.append(more)
            }
            return data
        }
        func uint(_ bytes: Int) throws -> Int {
            try read(bytes).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        }
        guard try read(magic.count) == magic else { throw Failure.corrupt }

        let staging = flash.appendingPathExtension("restoring")
        var scriptFiles: [(String, Data)] = []
        var gotFlash = false
        while true {
            let nameLength = try uint(2)
            if nameLength == 0 { break }
            let name = String(decoding: try read(nameLength), as: UTF8.self)
            let length = try uint(4)
            if name == flashName {
                FileManager.default.createFile(atPath: staging.path, contents: nil)
                let handle = try FileHandle(forWritingTo: staging)
                defer { try? handle.close() }
                var left = length
                while left > 0 {
                    let piece = try read(min(left, 256 * 1024))
                    try handle.write(contentsOf: piece)
                    left -= piece.count
                }
                gotFlash = true
            } else if name.hasPrefix(scriptsPrefix), !name.contains("..") {
                scriptFiles.append((String(name.dropFirst(scriptsPrefix.count)), try read(length)))
            } else {
                _ = try read(length)
            }
        }
        guard gotFlash else { throw Failure.corrupt }
        if FileManager.default.fileExists(atPath: flash.path) {
            _ = try FileManager.default.replaceItemAt(flash, withItemAt: staging)
        } else {
            try FileManager.default.moveItem(at: staging, to: flash)
        }
        try? FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        for (name, data) in scriptFiles {
            try? data.write(to: scripts.appendingPathComponent(name))
        }
    }
}
