import AVFoundation
import Foundation
import MediaPlayer

/// The phone side of PebbleOS's music endpoint (0x20), for its Music app: what the iPhone's
/// Music app plays, and play, pause and skip from the watch. iOS lets apps see and control
/// Apple's Music app only; other players' now playing is private to the system.
@MainActor
final class MusicBridge {
    static let shared = MusicBridge()
    static let endpoint: UInt16 = 0x20

    private let player = MPMusicPlayerController.systemMusicPlayer
    private var observing = false

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "musicControls") }
        set { UserDefaults.standard.set(newValue, forKey: "musicControls") }
    }

    var isAuthorized: Bool { MPMediaLibrary.authorizationStatus() == .authorized }

    var isOn: Bool {
        #if DEBUG
        if demo != nil { return true }
        #endif
        return isEnabled && isAuthorized
    }

    var nowPlayingItem: MPMediaItem? { isAuthorized ? player.nowPlayingItem : nil }

    #if DEBUG
    /// A made-up song for the simulator, which has no Music: launch with `-musicDemo "Title|Artist|Album"`.
    private var demo: [String]? {
        UserDefaults.standard.string(forKey: "musicDemo").map { $0.components(separatedBy: "|") }
    }
    #endif

    /// Turns music controls on, asking for access to Music. Returns whether they are on.
    func enable() async -> Bool {
        let status = await withCheckedContinuation { c in MPMediaLibrary.requestAuthorization { c.resume(returning: $0) } }
        isEnabled = status == .authorized
        if isEnabled { resume() }
        return isEnabled
    }

    /// Follows Music again, and tells the watch what plays: at launch and when it connects.
    func resume() {
        guard isEnabled, isAuthorized else { return }
        startObserving()
        sendAll()
    }

    func handle(_ data: Data) {
        guard let command = data.first else { return }
        guard isOn else { return sendHint() }
        startObserving()
        switch command {
        case 0x01: player.playbackState == .playing ? player.pause() : player.play()
        case 0x02: player.pause()
        case 0x03: player.play()
        case 0x04: player.skipToNextItem()
        case 0x05:
            // As players do: back to the start of the track first, then the previous one.
            if player.currentPlaybackTime > 3 { player.skipToBeginning() } else { player.skipToPreviousItem() }
        case 0x08: break
        default: return
        }
        // State settles a moment after a command.
        DispatchQueue.main.asyncAfter(deadline: .now() + (command == 0x08 ? 0 : 0.4)) { self.sendAll() }
    }

    private func startObserving() {
        guard !observing else { return }
        observing = true
        player.beginGeneratingPlaybackNotifications()
        let nc = NotificationCenter.default
        for name in [Notification.Name.MPMusicPlayerControllerNowPlayingItemDidChange,
                     .MPMusicPlayerControllerPlaybackStateDidChange] {
            nc.addObserver(forName: name, object: player, queue: .main) { _ in
                MainActor.assumeIsolated { self.sendAll() }
            }
        }
    }

    private func sendSong(title: String?, artist: String?, album: String?, duration: TimeInterval) {
        var now = Data([0x10])
        for field in [artist, album, title] {
            let bytes = Array((field ?? "").utf8.prefix(255))
            now.append(UInt8(bytes.count))
            now.append(contentsOf: bytes)
        }
        now.appendLE(UInt32(max(0, duration * 1000)))
        now.appendLE(UInt16(title == nil ? 0 : 1))
        now.appendLE(UInt16(0))
        WatchLink.shared.sendPP(endpoint: Self.endpoint, now)
    }

    /// Where a song would be, how to see one.
    private func sendHint() {
        sendSong(title: "Turn on Music controls", artist: "StoneFruit on iPhone", album: nil, duration: 0)
    }

    func sendAll() {
        #if DEBUG
        if let demo, demo.count == 3 {
            sendSong(title: demo[0], artist: demo[1], album: demo[2], duration: 252)
            var play = Data([0x11, 1])
            play.appendLE(Int32(61_000))
            play.appendLE(Int32(100))
            play.append(contentsOf: [1, 1])
            return WatchLink.shared.sendPP(endpoint: Self.endpoint, play)
        }
        #endif
        let item = player.nowPlayingItem
        sendSong(title: item?.title, artist: item?.artist, album: item?.albumTitle, duration: item?.playbackDuration ?? 0)

        let state: UInt8
        switch player.playbackState {
        case .playing: state = 1
        case .paused, .stopped, .interrupted: state = 0
        case .seekingForward: state = 3
        case .seekingBackward: state = 2
        @unknown default: state = 4
        }
        var play = Data([0x11, state])
        play.appendLE(Int32(max(0, player.currentPlaybackTime * 1000)))
        play.appendLE(Int32(state == 1 ? 100 : 0))
        play.append(player.shuffleMode == .off ? 1 : 2)
        play.append(player.repeatMode == .none ? 1 : 2)
        WatchLink.shared.sendPP(endpoint: Self.endpoint, play)

        let volume = UInt8(max(0, min(100, AVAudioSession.sharedInstance().outputVolume * 100)))
        WatchLink.shared.sendPP(endpoint: Self.endpoint, Data([0x12, volume]))
    }
}
