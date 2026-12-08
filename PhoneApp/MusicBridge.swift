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
        guard isEnabled, isAuthorized else { return }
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

    func sendAll() {
        let item = player.nowPlayingItem
        var now = Data([0x10])
        for field in [item?.artist, item?.albumTitle, item?.title] {
            let bytes = Array((field ?? "").utf8.prefix(255))
            now.append(UInt8(bytes.count))
            now.append(contentsOf: bytes)
        }
        now.appendLE(UInt32(max(0, (item?.playbackDuration ?? 0) * 1000)))
        now.appendLE(UInt16(player.indexOfNowPlayingItem == NSNotFound ? 0 : 1))
        now.appendLE(UInt16(0))
        WatchLink.shared.sendPP(endpoint: Self.endpoint, now)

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
