import Foundation
import MediaPlayer
import UIKit

/// The phone side of PebbleOS's imaging endpoint (0x35), for album art in its Music app: the
/// watch names a song and a size, and the cover goes back as GColor8 pixels in chunks. The cover
/// comes from Music, or by the song's title and artist from the iTunes Store.
@MainActor
enum AlbumArt {
    static let endpoint: UInt16 = 0x35

    private static let first: UInt8 = 1, last: UInt8 = 2, noImage: UInt8 = 4, unsupported: UInt8 = 8
    /// PebbleOS takes messages of up to 2044 bytes, and images of up to 40 KB.
    private static let chunk = 1900
    private static let maxPixels = 40 * 1024
    /// The last cover found, as the watch may ask for it again.
    private static var recent: (song: String, image: UIImage)?

    static func handle(_ data: Data) {
        let b = [UInt8](data)
        guard b.count >= 8, b[0] == 0x01 else { return }
        let token = b[1], type = b[2]
        guard type == 0 else { return reply(token, flags: unsupported | type << 4) }
        let width = Int(b[4]) | Int(b[5]) << 8, height = Int(b[6]) | Int(b[7]) << 8
        var at = 8
        func string() -> String {
            guard at < b.count else { return "" }
            let end = min(b.count, at + 1 + Int(b[at]))
            defer { at = end }
            return String(decoding: b[(at + 1) ..< end], as: UTF8.self)
        }
        let title = string(), artist = string()
        guard width > 0, height > 0, width * height <= maxPixels, MusicBridge.shared.isOn else {
            return reply(token, flags: noImage)
        }
        // The watch's message woke the app: stay up for the lookup.
        let background = UIApplication.shared.beginBackgroundTask()
        Task {
            if let image = await cover(title: title, artist: artist, side: max(width, height)),
               let pixels = pixels(image, width: width, height: height) {
                send(pixels, token: token, width: width, height: height)
            } else {
                reply(token, flags: noImage)
            }
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
    }

    // MARK: Finding it

    private static func cover(title: String, artist: String, side: Int) async -> UIImage? {
        let song = title + "\n" + artist
        if let recent, recent.song == song { return recent.image }
        var image: UIImage?
        // The watch cuts long titles short.
        if let item = MusicBridge.shared.nowPlayingItem, let playing = item.title, playing.hasPrefix(title) {
            image = item.artwork?.image(at: CGSize(width: side * 2, height: side * 2))
        }
        if image == nil { image = await search(title: title, artist: artist) }
        if let image { recent = (song, image) }
        return image
    }

    private struct Results: Decodable {
        struct Song: Decodable {
            let artistName: String?
            let artworkUrl100: String?
        }
        let results: [Song]
    }

    /// The iTunes Search API, as the Pebble app does on iPhone.
    private static func search(title: String, artist: String) async -> UIImage? {
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        var url = URLComponents(string: "https://itunes.apple.com/search")!
        url.queryItems = [URLQueryItem(name: "term", value: "\(artist) \(title)"),
                          URLQueryItem(name: "media", value: "music"), URLQueryItem(name: "entity", value: "song"),
                          URLQueryItem(name: "limit", value: "5"),
                          URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US")]
        guard let url = url.url, let (data, _) = try? await URLSession.shared.data(from: url),
              let songs = try? JSONDecoder().decode(Results.self, from: data).results else { return nil }
        let match = songs.first { song in
            let name = song.artistName ?? ""
            return name.localizedStandardContains(artist) || artist.localizedStandardContains(name)
        }
        guard let small = match?.artworkUrl100,
              let art = URL(string: small.replacingOccurrences(of: "100x100", with: "600x600")),
              let (image, _) = try? await URLSession.shared.data(from: art) else { return nil }
        return UIImage(data: image)
    }

    // MARK: Drawing it

    /// A 4×4 ordered dither, which the watch draws as the shades it stands for.
    private static let bayer: [Int] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]

    /// The picture filling the size, in the Pebble's 64 colors.
    private static func pixels(_ image: UIImage, width: Int, height: Int) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                 space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let source = image.cgImage, let memory = cg.data else { return nil }
        cg.interpolationQuality = .high
        let scale = max(CGFloat(width) / CGFloat(source.width), CGFloat(height) / CGFloat(source.height))
        let w = CGFloat(source.width) * scale, h = CGFloat(source.height) * scale
        cg.draw(source, in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h))
        let rgb = memory.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var out = Data(capacity: width * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                // Each channel has steps of 85; the pattern picks between the two around it.
                let threshold = (bayer[(y & 3) * 4 + (x & 3)] * 2 + 1) * 85 / 32
                var color: UInt8 = 0b11
                for channel in 0 ..< 3 {
                    let value = Int(rgb[(y * width + x) * 4 + channel])
                    color = color << 2 | UInt8(min(3, value / 85 + (value % 85 > threshold ? 1 : 0)))
                }
                out.append(color)
            }
        }
        return out
    }

    // MARK: Sending it

    private static func reply(_ token: UInt8, flags: UInt8) {
        WatchLink.shared.sendPP(endpoint: endpoint, header(token, flags: flags, offset: 0, count: 0))
    }

    private static func header(_ token: UInt8, flags: UInt8, offset: Int, count: Int) -> Data {
        var d = Data([0x02, token, flags])
        d.appendLE(UInt32(offset))
        d.appendLE(UInt16(count))
        return d
    }

    private static func send(_ pixels: Data, token: UInt8, width: Int, height: Int) {
        var messages: [Data] = []
        for offset in stride(from: 0, to: pixels.count, by: chunk) {
            let part = pixels[offset ..< min(offset + chunk, pixels.count)]
            let flags = (offset == 0 ? first : 0) | (part.endIndex == pixels.count ? last : 0)
            var message = header(token, flags: flags, offset: offset, count: part.count)
            if offset == 0 {
                message.appendLE(UInt16(width))
                message.appendLE(UInt16(height))
                message.append(contentsOf: [1, 0]) // 8-bit color, no palette
            }
            message.append(part)
            messages.append(message)
        }
        WatchLink.shared.sendPP(endpoint: endpoint, messages)
    }
}
