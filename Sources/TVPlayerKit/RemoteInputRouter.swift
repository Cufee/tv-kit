import Foundation

/// Normalized TV remote & hardware button command from any tvOS input channel:
/// `UIPress` (Siri Remote / CEC / IR), `MPRemoteCommandCenter` (transport keys / Control Center / iPhone),
/// `GCMicroGamepad` (touchpad scrub / ring jog), and Bluetooth keyboard.
public enum RemoteCommand: Equatable, Sendable {
    case select
    case menu
    case playPause
    case play
    case pause
    case stop
    case skipBackward(seconds: Double)
    case skipForward(seconds: Double)
    case scanBegin(direction: Int) // -1 rewind, +1 fast-forward
    case scanEnd
    /// The held arrow was taken away (the system cancelled the press): end the scan without seeking.
    case scanCancel
    case showHUD
    case openEpisodes
    case nextEpisode
    case previousEpisode
    case channelUp
    case channelDown
    case openEpisodeNumberPad // 123 button
    case openColorQuickSheet  // 4-color button
    case scrubDelta(seconds: Double)
    case setPlaybackRate(Float)
    case seekAbsolute(seconds: Double)
    case cycleSubtitles
    case cycleAudio
}

public enum PlayerUIMode: Equatable, Sendable {
    case immersive
    case hudVisible
    case scrubbing
    case panelOpen
    case skipPillVisible
    case upNextVisible
    case loading
    case error
}

public enum RemoteAction: Equatable, Sendable {
    case none
    case togglePlayPause
    case setPlaying(Bool)
    case seekRelative(seconds: Double, showChip: Bool)
    case seekAbsolute(seconds: Double)
    case previewScrubDelta(seconds: Double)
    case commitScrub
    case cancelScrub
    case cycleScan(direction: Int)
    case stopScan
    case cancelScan
    case showHUD
    case hideHUD
    case openEpisodesDrawer
    case openSourcesPanel
    case closePanel
    case triggerSkipInterval
    case dismissSkipInterval
    case playNextEpisode(confirmToastFirst: Bool)
    case playPreviousOrRestart(confirmToastFirst: Bool)
    case dismissUpNext
    case openEpisodeNumberPad
    case openColorQuickSheet
    case setRate(Float)
    case cycleSubtitles
    case cycleAudio
    case cancelLoading
    case exitPlayer
}

/// Pure, unit-tested command router enforcing consistent tvOS Siri Remote + CEC/IR ergonomics.
public enum RemoteInputRouter {
    public static func route(
        command: RemoteCommand,
        mode: PlayerUIMode,
        channelChangesEpisode: Bool = true,
        colorKeysEnabled: Bool = true,
        changeSourcePromptActive: Bool = false
    ) -> RemoteAction {
        // Releasing a held arrow always ends a scan, whatever is on screen now: a scan can cross into
        // Up Next, or the stream can fail, before the button comes up.
        if case .scanEnd = command { return .stopScan }
        if case .scanCancel = command { return .cancelScan }

        // Loading / error states: Menu or Stop always cleanly exits/cancels.
        switch mode {
        case .loading:
            switch command {
            case .menu, .stop: return .cancelLoading
            case .select: return changeSourcePromptActive ? .openSourcesPanel : .none
            default: return .none
            }
        case .error:
            switch command {
            case .menu, .stop: return .exitPlayer
            default: return .none
            }
        default:
            break
        }

        // Global transport commands that work across active playback modes
        switch command {
        case .stop:
            return .exitPlayer
        case .play:
            // Play comes from Now Playing or a phone, not the remote (whose button is Play/Pause): it
            // means play from where the video is, so a scrub in progress is dropped, not committed.
            return .setPlaying(true)
        case .pause:
            return .setPlaying(false)
        case .playPause:
            return mode == .scrubbing ? .commitScrub : .togglePlayPause
        case .nextEpisode:
            return .playNextEpisode(confirmToastFirst: false)
        case .previousEpisode:
            return .playPreviousOrRestart(confirmToastFirst: false)
        case .channelUp:
            return channelChangesEpisode ? .playNextEpisode(confirmToastFirst: true) : .none
        case .channelDown:
            return channelChangesEpisode ? .playPreviousOrRestart(confirmToastFirst: true) : .none
        case .openEpisodeNumberPad:
            return .openEpisodeNumberPad
        case .openColorQuickSheet:
            return colorKeysEnabled ? .openColorQuickSheet : .none
        case .setPlaybackRate(let rate):
            return .setRate(rate)
        case .seekAbsolute(let sec):
            return .seekAbsolute(seconds: sec)
        case .cycleSubtitles:
            return .cycleSubtitles
        case .cycleAudio:
            return .cycleAudio
        default:
            break
        }

        // Mode-specific routing (Back always unwinds exactly one layer!)
        switch mode {
        case .scrubbing:
            switch command {
            case .scrubDelta(let delta): return .previewScrubDelta(seconds: delta)
            case .skipForward(let s): return .previewScrubDelta(seconds: s)
            case .skipBackward(let s): return .previewScrubDelta(seconds: -s)
            case .select: return .commitScrub
            case .menu: return .cancelScrub
            // Holding an arrow while a preview is up keeps previewing, faster.
            case .scanBegin(let dir): return .cycleScan(direction: dir)
            case .scanEnd: return .stopScan
            default: return .none
            }

        case .panelOpen:
            switch command {
            case .menu: return .closePanel
            default: return .none // Let tvOS focus engine drive the open panel
            }

        case .upNextVisible:
            switch command {
            case .select: return .playNextEpisode(confirmToastFirst: false)
            case .menu: return .dismissUpNext
            case .openEpisodes: return .openEpisodesDrawer
            // Left and Right skip here too; skipping back also stops the countdown.
            case .skipForward(let s): return .seekRelative(seconds: s, showChip: true)
            case .skipBackward(let s): return .seekRelative(seconds: -s, showChip: true)
            default: return .none
            }

        case .skipPillVisible:
            switch command {
            case .select: return .triggerSkipInterval
            case .menu: return .dismissSkipInterval
            case .skipForward(let s): return .seekRelative(seconds: s, showChip: true)
            case .skipBackward(let s): return .seekRelative(seconds: -s, showChip: true)
            case .showHUD: return .showHUD
            case .openEpisodes: return .openEpisodesDrawer
            case .scanBegin(let dir): return .cycleScan(direction: dir)
            case .scanEnd: return .stopScan
            default: return .none
            }

        case .hudVisible:
            switch command {
            case .menu: return .hideHUD
            case .skipForward(let s): return .seekRelative(seconds: s, showChip: true)
            case .skipBackward(let s): return .seekRelative(seconds: -s, showChip: true)
            case .scanBegin(let dir): return .cycleScan(direction: dir)
            case .scanEnd: return .stopScan
            case .scrubDelta(let delta): return .previewScrubDelta(seconds: delta)
            case .openEpisodes: return .openEpisodesDrawer
            default: return .none // Focus engine handles Select/arrows inside HUD controls
            }

        case .immersive:
            switch command {
            case .select: return changeSourcePromptActive ? .openSourcesPanel : .togglePlayPause
            case .menu: return .exitPlayer
            case .showHUD: return .showHUD
            case .openEpisodes: return .openEpisodesDrawer
            case .skipForward(let s): return .seekRelative(seconds: s, showChip: true)
            case .skipBackward(let s): return .seekRelative(seconds: -s, showChip: true)
            case .scanBegin(let dir): return .cycleScan(direction: dir)
            case .scanEnd: return .stopScan
            case .scrubDelta(let delta): return .previewScrubDelta(seconds: delta)
            default: return .none
            }

        case .loading, .error:
            return .none
        }
    }
}

/// A remote input event for apps that display input diagnostics.
public struct RecordedRemoteEvent: Identifiable, Sendable {
    public let id = UUID()
    public let timestamp: Date
    public let channel: String   // "UIPress", "MPRemoteCommand", "GCMicroGamepad"
    public let name: String
    public let detail: String

    public init(timestamp: Date, channel: String, name: String, detail: String) {
        self.timestamp = timestamp
        self.channel = channel
        self.name = name
        self.detail = detail
    }
}
