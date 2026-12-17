import SwiftUI
import TVPlayerKit

/// A clock in place of a decoder. The session and engine can also be separate objects.
@MainActor @Observable
final class DemoSession: Identifiable, PlayerSession, PlayerEngine {
    let title: String
    let hue: Double
    let dismiss: () -> Void

    init(title: String, hue: Double, dismiss: @escaping () -> Void) {
        self.title = title
        self.hue = hue
        self.dismiss = dismiss
    }

    var engine: any PlayerEngine { self }
    var playingItemID: String? { title }
    var playingTitles: PlayerTitles? { startingTitles }
    var startingTitles: PlayerTitles { PlayerTitles(title: "Horizons", subtitle: title) }
    var errorContext: String? { nil }
    var backdrop: TVArtwork? { nil }
    let isStartingStream = false
    let loadingStatus = PlaybackWaitStatus(title: "Loading", detail: nil)
    let bufferingStatus = PlaybackWaitStatus(title: "Buffering", detail: nil)
    var errorMessage: String? { nil }
    let canChangeSource = false
    let hasEpisodes = false
    var upNext: PlayerUpNext? { nil }
    var previousShortLabel: String? { nil }
    let autoNextPhase = PlayerAutoNextPhase.idle
    let skipMode = PlayerSkipMode.off
    let skipSegments: [PlayerSkipSegment] = []
    var playbackRate: Float = 1
    func setPlaybackRate(_ rate: Float) { playbackRate = rate }
    func closePlayer() { dismiss() }
    func playPreviousOrRestart() { seek(to: 0) }
    func playNext() {}
    func retry() {}
    func autoNextRewound() {}
    func autoNextSeekSent() {}
    func dismissAutoNext() {}
    func noteViewerActivity() {}
    func activateRemoteCommands(_ handler: @escaping @MainActor (RemoteCommand) -> Void) {}
    func deactivateRemoteCommands() {}
    func updateNowPlaying(currentTime: Double, duration: Double, isPlaying: Bool) {}
    func setKeepAwake(_ awake: Bool) {}

    var currentTime = 180.0
    let displayDuration = 600.0
    var isPaused = false
    var status: PlaybackStatus { isPaused ? .paused : .playing }
    var eofReached: Bool { currentTime >= displayDuration }
    let isAwaitingFirstFrame = false
    let audioTracks: [MediaTrack] = []
    let subtitleTracks: [MediaTrack] = []
    func selectAudioTrack(id: String) {}
    func selectSubtitleTrack(id: String?) {}
    func makeVideoSurface() -> PlayerSurfaceView { PlayerSurfaceView() }
    func play() { isPaused = eofReached }
    func pause() { isPaused = true }
    func togglePlayPause() { isPaused ? play() : pause() }
    func seek(to seconds: Double) {
        currentTime = min(displayDuration, max(0, seconds))
        if eofReached { pause() }
    }
    func seekRelative(by deltaSeconds: Double) { seek(to: currentTime + deltaSeconds) }

    func runClock() async {
        while !Task.isCancelled {
            if !isPaused { seekRelative(by: Double(playbackRate) / 4) }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }
}
