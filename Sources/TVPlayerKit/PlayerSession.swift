import SwiftUI
import Foundation
import TVUIKit

/// Show and episode lines, as the controls and the loading screen show them:
/// "Horizons" over "E5 · First Light".
public struct PlayerTitles: Equatable, Sendable {
    public var title: String?
    public var subtitle: String?
    /// An optional third, smaller line under the subtitle, such as the playing source.
    public var detail: String?

    public init(title: String?, subtitle: String?, detail: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.detail = detail
    }
}

/// A marked intro, recap or outro the viewer can skip.
public struct PlayerSkipSegment: Equatable, Sendable {
    /// Stable for this segment of this video, so a dismissed prompt stays dismissed.
    public var key: String
    public var start: Double
    public var end: Double
    /// The button's title, such as "Skip Opening".
    public var title: String
    public var symbol: String
    /// False keeps the segment a button even in automatic mode, such as one too long to be an intro.
    public var autoSkips: Bool

    public init(key: String, start: Double, end: Double, title: String, symbol: String = "forward.end.fill", autoSkips: Bool = true) {
        self.key = key
        self.start = start
        self.end = end
        self.title = title
        self.symbol = symbol
        self.autoSkips = autoSkips
    }
}

/// A message the player flashes as a chip, such as "Switched source: …". A new `id` flashes it again,
/// even with the same text.
public struct PlayerNotice: Equatable, Sendable {
    public var id: String
    public var text: String
    public var symbol: String?

    public init(id: String, text: String, symbol: String? = "arrow.triangle.2.circlepath") {
        self.id = id
        self.text = text
        self.symbol = symbol
    }
}

/// A span drawn on the timeline, such as a chapter break, a sponsor segment or a skippable intro.
public struct PlayerTimelineMarker: Equatable, Sendable {
    public var start: Double
    public var end: Double
    /// Hex colour; nil draws it in translucent white.
    public var colorHex: String?

    public init(start: Double, end: Double, colorHex: String? = nil) {
        self.start = start
        self.end = end
        self.colorHex = colorHex
    }
}

/// A direct action beside Settings, with optional artwork in place of the symbol.
public struct PlayerActionButton {
    public let title: String
    public let symbol: String
    public let artwork: TVArtwork?
    public let action: @MainActor () -> Void

    public init(title: String, symbol: String, artwork: TVArtwork? = nil, action: @escaping @MainActor () -> Void) {
        self.title = title
        self.symbol = symbol
        self.artwork = artwork
        self.action = action
    }
}

/// A transport button the app adds to the bar, opening one of its own panels (`.custom(id)`).
public struct PlayerPanelButton: Equatable, Sendable {
    public var id: String
    /// Shown above the buttons while focused, and read by VoiceOver.
    public var title: String
    public var symbol: String

    public init(id: String, title: String, symbol: String) {
        self.id = id
        self.title = title
        self.symbol = symbol
    }
}

public enum PlayerSkipMode: Sendable {
    case off
    /// A Skip pill the viewer answers with Select.
    case button
    /// Skips by itself and says so with a chip.
    case auto
}

/// The next video, as Up Next and the channel-key confirmation name it.
public struct PlayerUpNext: Equatable, Sendable {
    /// "6. High Tide".
    public var title: String
    /// "E6", for "Press again for E6".
    public var shortLabel: String
    public var artwork: TVArtwork
    /// What Back does, beside the Play button: "Back to dismiss", "Back to watch credits".
    public var backHint: String

    public init(title: String, shortLabel: String, artwork: TVArtwork, backHint: String = "Back to dismiss") {
        self.title = title
        self.shortLabel = shortLabel
        self.artwork = artwork
        self.backHint = backHint
    }
}

/// Where the viewer asked for another source.
public enum PlayerChangeSourceOrigin: Sendable {
    /// Select during a slow start.
    case loading
    /// Select on the prompt during a long stall.
    case stall
    /// The error card's button.
    case error
}

/// Where the countdown to the next video is.
public enum PlayerAutoNextPhase: Equatable, Sendable {
    case idle
    case countdown(secondsRemaining: Int)
    case dismissed
    case advancing
}

/// Everything the shared player needs from the app that plays a video: what is playing, what comes
/// next, and the actions behind the controls. Engines, episode lists and sources stay in the app.
/// Implement it on an `@Observable` class (or read observable state), so the player redraws as it changes.
@MainActor
public protocol PlayerSession: AnyObject {
    var engine: any PlayerEngine { get }
    /// Changes when the video surface must be rebuilt, such as when an adapter `engine` switches the
    /// player behind it. The player rebuilds only its host; its state carries on. Defaults to the engine.
    var videoSurfaceID: ObjectIdentifier { get }

    // MARK: What is on screen

    /// Identifies the video playing; the player resets its skip prompts, panels and bar when it changes.
    /// Nil until one is active.
    var playingItemID: String? { get }
    /// Identifies the episode or video itself, for counting episodes played ("Still Watching?"). Return
    /// one that stays the same across a source change when `playingItemID` doesn't. Defaults to it.
    var playingEpisodeID: String? { get }
    /// The video playing, for the controls. Nil until one is active, which the player treats as loading.
    /// Its lines may change during playback (a chapter, a quality) without resetting anything.
    var playingTitles: PlayerTitles? { get }
    /// The video being started, for the loading screen. During a move to the next episode this is the
    /// new one while `playingTitles` may still name the old.
    var startingTitles: PlayerTitles { get }
    /// "Horizons  ·  E5", under the error title.
    var errorContext: String? { get }
    /// The art behind the loading screen and the error card while there is no picture.
    var backdrop: TVArtwork? { get }
    /// True while the app is still finding the stream, before the engine has anything to open.
    var isStartingStream: Bool { get }
    var loadingStatus: PlaybackWaitStatus { get }
    var bufferingStatus: PlaybackWaitStatus { get }
    /// A line for the playback stats overlay, or nil to hide it.
    var statsLine: String? { get }

    // MARK: Errors

    /// Non-nil puts the error card up. Include engine failures.
    var errorMessage: String? { get }
    /// The engine's own wording, shown small under the message.
    var errorDetail: String? { get }
    /// "Couldn't Play This Episode".
    var errorTitle: String { get }
    func retry()

    // MARK: Sources

    var canChangeSource: Bool { get }
    /// Automatic recovery gave up: offer Change Source at once.
    var sourceRecoveryExhausted: Bool { get }
    /// Shown as a chip when it changes, such as "Switched source: …". Implement `notice` instead to
    /// flash the same text twice.
    var recoveryNotice: String? { get }
    var notice: PlayerNotice? { get }
    /// The Change Source panel opened; load the choices.
    func sourcesPanelOpened()
    /// The name of the sources button, the stall prompt and the error card's button: "Change Source".
    var changeSourceTitle: String { get }
    /// The viewer asked for another source. Return true when the app handled it (such as switching
    /// straight to the next stream); false opens the Sources panel.
    func changeSourceRequested(from origin: PlayerChangeSourceOrigin) -> Bool
    /// How long a start waits before Select offers another source. Read when the player opens.
    var loadingChangeSourceDelay: Double { get }
    /// Whether that wait counts while the app is still finding the stream (`isStartingStream`). False
    /// counts only once the engine is opening it.
    var offersChangeSourceWhileFinding: Bool { get }
    /// How long a stall lasts before the Change Source prompt shows. Read when the player opens.
    var stallChangeSourceDelay: Double { get }

    // MARK: Episodes

    var hasEpisodes: Bool { get }
    /// What Down opens over the video and from the timeline: the Episodes panel by default, or one of
    /// the app's panels such as Chapters. Nil makes Down show the bar.
    var downPanel: PlayerPanel? { get }
    var upNext: PlayerUpNext? { get }
    /// "E4" for the channel-down confirmation, or nil when channel down restarts this one.
    var previousShortLabel: String? { get }
    func playNext()
    func playPreviousOrRestart()

    var autoNextPhase: PlayerAutoNextPhase { get }
    /// Whether to offer Up Next while no countdown runs, such as from the credits with auto-play off.
    /// Nil offers it at the end of the file.
    var upNextOffered: Bool? { get }
    /// The app's own "Still Watching?" wait. Prefer `stillWatchingAfter`, where the player counts.
    var isWaitingForStillWatching: Bool { get }
    /// Ask "Still Watching?" once this many episodes in a row have started by themselves with no remote
    /// press since: the player pauses where Up Next would count down, and Select plays the next one,
    /// Play/Pause carries on, Back stops. Nil or 0 never asks.
    var stillWatchingAfter: Int? { get }
    /// The viewer skipped back: stop the countdown.
    func autoNextRewound()
    /// A coalesced skip reached the engine.
    func autoNextSeekSent()
    /// A backward skip announced with `autoNextRewound()` was dropped before reaching the engine, and
    /// nothing moved: undo what the rewind set up.
    func autoNextRewindCancelled()
    func dismissAutoNext()
    /// True while a panel is open over the player: hold the countdown, so the next episode doesn't start
    /// while the viewer is choosing in the Episodes row. False resumes it.
    func autoNextHeldChanged(_ held: Bool)

    // MARK: Skipping

    var skipMode: PlayerSkipMode { get }
    var skipSegments: [PlayerSkipSegment] { get }
    /// After an automatic skip, how long a "Watch Intro" pill offers to undo it (Select goes back to the
    /// segment's start). Nil says "Skipped Intro" with a chip instead.
    var autoSkipUndoSeconds: Double? { get }
    /// Spans on the timeline. Defaults to the skip segments.
    var timelineMarkers: [PlayerTimelineMarker] { get }
    /// The picture at `seconds`, for the preview over the timeline while Left or Right is held. Nil when
    /// the video has no preview images. A 16:9 view that fills what it's given; the player frames it.
    /// Single clicks never show it. Called about 20 times a second during a hold, so keep it cheap.
    func seekPreview(at seconds: Double) -> AnyView?

    // MARK: Controls

    /// An optional button immediately to the left of Settings.
    var leadingAction: PlayerActionButton? { get }
    /// The app's own buttons on the bar, after Audio & Subtitles, Speed and Episodes.
    var extraPanels: [PlayerPanelButton] { get }
    /// When set while nothing on screen has focus, Select runs this instead of its usual action, for an
    /// app's own prompt such as an Undo toast. Back keeps its usual meaning.
    var selectOverride: (@MainActor () -> Void)? { get }

    // MARK: Preferences

    var channelChangesEpisode: Bool { get }
    var colorKeysEnabled: Bool { get }
    var playbackRate: Float { get }
    func setPlaybackRate(_ rate: Float)
    /// The stream's quality choices, shown as a Quality column in Audio & Subtitles; nil hides it.
    var quality: PlayerQuality? { get }
    /// Picks a quality by `PlayerQuality.Choice.id`, or Auto with nil.
    func selectQuality(id: String?)
    /// Whether everyone in the video is played equally loud. Nil hides the switch.
    var levelsVoices: Bool? { get }
    func setLevelsVoices(_ on: Bool)

    // MARK: Lifecycle and system

    func noteViewerActivity()
    func closePlayer()
    func sourcesPanelVisibilityChanged(_ isOpen: Bool)
    func scrubbingChanged(_ isScrubbing: Bool)
    /// Route transport commands from Now Playing, Control Center and the remote's media keys here.
    func activateRemoteCommands(_ handler: @escaping @MainActor (RemoteCommand) -> Void)
    func deactivateRemoteCommands()
    func updateNowPlaying(currentTime: Double, duration: Double, isPlaying: Bool)
    func setKeepAwake(_ awake: Bool)
    /// The engine reached `.playing`.
    func playbackDidStart()
    /// The app went to the background (`false`) or came back (`true`) with the player up, such as to
    /// close the stream and reopen it at the same second. The player shows the bar if it comes back paused.
    func appActiveChanged(_ isActive: Bool)
    /// After coming back from the background, let the screen sleep until playback starts, for an app
    /// that reopens its stream paused. Off by default.
    var sleepsUntilPlayAfterReturn: Bool { get }
    #if os(tvOS)
    /// Whether the TV may stay in the video's refresh rate and dynamic range. False hands it back
    /// (SDR, the menu's rate), such as while the stream is parked.
    var holdsDisplayMode: Bool { get }
    /// Hand the display mode back while the error card shows. Off by default: a retry or another source
    /// would switch the TV's mode straight back.
    var releasesDisplayModeOnError: Bool { get }
    #endif
}

public extension PlayerSession {
    var quality: PlayerQuality? { nil }
    func selectQuality(id: String?) {}
    var levelsVoices: Bool? { nil }
    func setLevelsVoices(_ on: Bool) {}
    var errorTitle: String { "Couldn't Play This Episode" }
    var timelineMarkers: [PlayerTimelineMarker] {
        skipSegments.map { PlayerTimelineMarker(start: $0.start, end: $0.end) }
    }
    var leadingAction: PlayerActionButton? { nil }
    var extraPanels: [PlayerPanelButton] { [] }
    var selectOverride: (@MainActor () -> Void)? { nil }
    var errorDetail: String? { nil }
    var statsLine: String? { nil }
    var recoveryNotice: String? { nil }
    var notice: PlayerNotice? { recoveryNotice.map { PlayerNotice(id: $0, text: $0) } }
    var upNextOffered: Bool? { nil }
    var sourceRecoveryExhausted: Bool { false }
    var isWaitingForStillWatching: Bool { false }
    var stillWatchingAfter: Int? { nil }
    var playingEpisodeID: String? { playingItemID }
    func seekPreview(at seconds: Double) -> AnyView? { nil }
    var videoSurfaceID: ObjectIdentifier { ObjectIdentifier(engine) }
    var channelChangesEpisode: Bool { true }
    var colorKeysEnabled: Bool { true }
    func sourcesPanelOpened() {}
    var changeSourceTitle: String { "Change Source" }
    var downPanel: PlayerPanel? { hasEpisodes ? .episodes : nil }
    func changeSourceRequested(from origin: PlayerChangeSourceOrigin) -> Bool { false }
    var loadingChangeSourceDelay: Double { 4 }
    var offersChangeSourceWhileFinding: Bool { true }
    var stallChangeSourceDelay: Double { 5 }
    var autoSkipUndoSeconds: Double? { nil }
    func appActiveChanged(_ isActive: Bool) {}
    func autoNextHeldChanged(_ held: Bool) {}
    func autoNextRewindCancelled() {}
    var sleepsUntilPlayAfterReturn: Bool { false }
    #if os(tvOS)
    var holdsDisplayMode: Bool { true }
    var releasesDisplayModeOnError: Bool { false }
    #endif
    func sourcesPanelVisibilityChanged(_ isOpen: Bool) {}
    func scrubbingChanged(_ isScrubbing: Bool) {}
    func playbackDidStart() {}
}

/// A stream's quality menu: Auto, then fixed choices.
public struct PlayerQuality: Equatable, Sendable {
    public struct Choice: Identifiable, Equatable, Sendable {
        public var id: String
        /// "1080p", "720p60".
        public var title: String

        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    public var choices: [Choice]
    /// The chosen fixed quality; nil is Auto.
    public var selectedID: String?
    /// What Auto is playing right now, such as "Playing 720p", shown under Auto while it's chosen.
    public var autoDetail: String?

    public init(choices: [Choice], selectedID: String?, autoDetail: String? = nil) {
        self.choices = choices
        self.selectedID = selectedID
        self.autoDetail = autoDetail
    }
}
