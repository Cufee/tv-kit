import Foundation
import Observation
import TVUIKit

public enum PlayerPanel: Equatable, Sendable {
    case episodes
    case options(focus: OptionsColumn)
    case sources
    /// One of the app's own panels, opened by its `PlayerPanelButton`.
    case custom(String)

    /// Audio or Subtitles opens Settings (Audio, Subtitles, and Quality when the stream offers it) on
    /// that column; Speed opens Playback Speed, the rates alone. No choice appears in both.
    public enum OptionsColumn: Equatable, Sendable { case audio, subtitles, speed }
}

/// All transient player UI state and the single place remote commands are executed.
/// The host controller and the SwiftUI overlay both read and drive this model, so a press means the
/// same thing whichever channel delivered it.
@MainActor
@Observable
public final class PlayerUIModel {
    public let session: any PlayerSession

    public private(set) var hudVisible = false {
        didSet {
            guard hudVisible != oldValue else { return }
            if hudVisible {
                hudPresentation += 1
            } else if activePanel == nil {
                // The bar went away without a panel opening: next time it starts on the timeline. Done
                // here, not when the bar's view disappears, which a reversed fade never does.
                panelOpener = nil
            }
        }
    }
    /// Counts the times the bar has come up, so it can put focus back where it starts even when its
    /// view never left the screen (a fade reversed mid-way).
    public private(set) var hudPresentation = 0
    public private(set) var activePanel: PlayerPanel? {
        didSet {
            if (oldValue == .sources) != (activePanel == .sources) {
                session.sourcesPanelVisibilityChanged(activePanel == .sources)
            }
            // The viewer is choosing: the countdown to the next episode waits until the panel closes.
            if (oldValue != nil) != (activePanel != nil) { updateAutoNextHold() }
        }
    }
    public private(set) var isScrubbing = false {
        didSet { if oldValue != isScrubbing { session.scrubbingChanged(isScrubbing) } }
    }
    public private(set) var scrubPreviewTime: Double = 0
    public private(set) var chip: Chip?
    public private(set) var scanMultiplier = 0
    public private(set) var scanDirection = 0
    /// Whether the preview picture shows over the timeline: only while Left or Right is held, so a
    /// click never flashes one.
    public var showsSeekPreview: Bool { scanDirection != 0 && isScrubbing }
    /// The line under the timeline while previewing. A hold on its own commits when let go; a hold
    /// inside a paused click preview, like the clicks, waits for Select.
    public var scrubHint: String {
        guard scanDirection != 0, scanBeganPreview else { return "Select to play from here  ·  Back to cancel" }
        return implicitResume == .scan ? "Release to play from here  ·  Back to cancel" : "Release to go here  ·  Back to cancel"
    }

    public struct Chip: Equatable, Sendable {
        public let text: String
        public let symbol: String?
    }

    private var scrubOriginTime: Double = 0
    private var dismissedSkipKeys: Set<String> = []
    /// Segments already skipped automatically in this video: rewinding into one shows the Skip button
    /// instead of skipping again.
    private var autoSkippedKeys: Set<String> = []
    private var accumulatedSkipSeconds: Double = 0
    private var hudHideTask: Task<Void, Never>?
    private var skipCoalesceTask: Task<Void, Never>?
    private var chipTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    /// Preview seconds per second while scanning.
    private var scanSpeed: Double = 0
    /// How the last scan ended, so holding again right away keeps its speed.
    private var lastScan: (direction: Int, speed: Double, endedAt: Date) = (0, 0, .distantPast)
    /// During a UI pause the engine sees no playback to interrupt. Watch only while the UI
    /// can restart it, including the gap from dismissing Still Watching to leaving EOF.
    private enum ImplicitResume { case scan, stillWatching, afterEnd }
    private let resumeObserver = HeadphonePlayback()
    private var implicitResume: ImplicitResume? {
        didSet {
            if implicitResume == nil {
                resumeObserver.stop()
            } else if oldValue == nil {
                resumeObserver.startPauseOnly { [weak self] in self?.implicitResume = nil }
            }
        }
    }
    private var scanBeganPreview = true
    /// The pending skip went backwards and told the session so.
    private var pendingSkipRewound = false
    /// A hold without a known length: the 30 s jump made when the arrow comes up.
    private var fallbackJump: Double?
    private var channelConfirmTask: Task<Void, Never>?
    /// The Channel key press waiting for its confirming second press, and what it promised to play.
    /// A changed target (the previous video turning into a restart after 5 s) asks again.
    private var pendingChannel: PendingChannel?
    private struct PendingChannel: Equatable { let delta: Int; let target: String? }
    private var endOfSeriesTask: Task<Void, Never>?
    private var lastScrubDirection = 0
    private var scrubStreak = 0
    private var lastScrubAt = Date.distantPast

    /// The system player's bar fades after about 5 s without input.
    public static let hudIdleSeconds: Double = 5
    public static let hudResumeHideSeconds: Double = 0.75
    /// A start or a stall shorter than this shows no indicator at all.
    public static let waitRevealSeconds: Double = 0.6

    /// Reveals the loading status once a start has taken a noticeable time.
    public let loadingReveal = DelayedReveal(delay: PlayerUIModel.waitRevealSeconds)
    /// Reveals the buffering pill once a stall has; then keeps it long enough to be read.
    public let bufferingReveal = DelayedReveal(delay: PlayerUIModel.waitRevealSeconds, minimumVisible: 0.6)
    /// Reveals the Change Source hint during a slow start (after `session.loadingChangeSourceDelay`).
    public let loadingChangeSourceReveal: DelayedReveal
    /// Reveals the Change Source prompt during a sustained stall (after `session.stallChangeSourceDelay`).
    public let stallChangeSourceReveal: DelayedReveal
    /// The automatic skip a "Watch Intro" pill can still undo.
    public private(set) var undoableSkip: PlayerSkipSegment?
    /// An undo the app offered for a skip it made itself (`offerSkipUndo`).
    private var appUndo: (title: String, undo: @MainActor () -> Void)?
    private var undoTask: Task<Void, Never>?
    /// True once a frame of any episode has been on screen in this presentation of the player.
    public private(set) var videoHasPlayed = false

    public init(session: any PlayerSession) {
        self.session = session
        loadingChangeSourceReveal = DelayedReveal(delay: session.loadingChangeSourceDelay)
        stallChangeSourceReveal = DelayedReveal(delay: session.stallChangeSourceDelay, minimumVisible: 0.6)
        lastItemID = session.playingEpisodeID
    }

    /// "Watch Intro" for an automatic "Skip Intro".
    public var undoSkipTitle: String? {
        if let appUndo { return appUndo.title }
        guard let skip = undoableSkip else { return nil }
        return skip.title.hasPrefix("Skip ") ? "Watch " + skip.title.dropFirst(5) : "Undo Skip"
    }

    public var engine: any PlayerEngine { session.engine }

    // MARK: Derived state

    public var activeSkipInterval: PlayerSkipSegment? {
        guard session.skipMode != .off else { return nil }
        let t = engine.currentTime
        guard let hit = session.skipSegments.first(where: { t >= $0.start && t < $0.end - 1 }) else {
            return nil
        }
        if dismissedSkipKeys.contains(hit.key) { return nil }
        return hit
    }

    public var errorMessage: String? { session.errorMessage }

    public var countdownSeconds: Int? {
        if case .countdown(let seconds) = session.autoNextPhase { return seconds }
        return nil
    }

    /// The Up Next card shows during the auto-play countdown, and at the end of an episode when
    /// auto-play is off or is waiting for a "still watching?" confirmation.
    public var isUpNextVisible: Bool {
        guard session.upNext != nil, session.playingTitles != nil else { return false }
        // "Still watching?" waits on the card wherever it is asked, also mid-credits before the end.
        if isAskingStillWatching { return true }
        switch session.autoNextPhase {
        case .dismissed, .advancing: return false
        case .countdown: return true
        case .idle: return session.upNextOffered ?? engine.eofReached
        }
    }

    /// Whether the screen must stay on: while an episode starts, plays or buffers, and through the
    /// countdown to the next one. Not while paused, on "Still Watching?", or on an end or an error
    /// nobody is watching.
    public var keepsScreenAwake: Bool {
        if isHeldAfterReturn { return false }
        // The question is there for a viewer who may have left; the screen may sleep under it.
        if isAskingStillWatching { return false }
        // A new start wins over the failed one it replaces.
        if session.isStartingStream { return true }
        // An error nobody may be watching, also a next episode that failed while the last one reads as advancing.
        if errorMessage != nil { return false }
        if session.playingTitles == nil { return true }
        switch engine.status {
        case .loading, .playing, .buffering: return true
        case .ended:
            switch session.autoNextPhase {
            case .countdown, .advancing: return true
            case .idle, .dismissed: return false
            }
        case .idle, .paused, .failed: return false
        }
    }

    public var mode: PlayerUIMode {
        if activePanel != nil { return .panelOpen }
        if errorMessage != nil { return .error }
        // Loading lasts until the first frame, not just until the stream address is known.
        if session.isStartingStream || session.playingTitles == nil || engine.isAwaitingFirstFrame { return .loading }
        if isScrubbing { return .scrubbing }
        if isUpNextVisible { return .upNextVisible }
        if hudVisible { return .hudVisible }
        if activeSkipInterval != nil || undoableSkip != nil || appUndo != nil { return .skipPillVisible }
        return .immersive
    }

    public var focusDomain: PlayerFocusDomain {
        switch mode {
        case .hudVisible, .scrubbing, .panelOpen, .error: return .overlay
        case .immersive, .skipPillVisible, .upNextVisible, .loading: return .host
        }
    }

    public var showsHUD: Bool {
        (mode == .hudVisible || mode == .scrubbing) && session.playingTitles != nil
    }

    // MARK: Waiting

    /// The loading screen. When the player has just opened there is nothing else to show, so it is up
    /// at once; between episodes the last frame stays until the wait has become noticeable.
    public var showsLoadingScreen: Bool {
        mode == .loading && (!videoHasPlayed || loadingReveal.isVisible)
    }

    /// What the loading screen says is happening, from the server's events and the engine's state.
    public var loadingStatus: PlaybackWaitStatus { session.loadingStatus }

    /// A stall after playback began: the engine is waiting for data and the viewer didn't pause.
    public var isStalled: Bool {
        mode != .loading && mode != .error && engine.status == .buffering && scanDirection == 0
    }

    public var bufferingStatus: PlaybackWaitStatus { session.bufferingStatus }

    /// True when the viewer can press Select during a slow start to pick another source.
    public var showsLoadingChangeSourcePrompt: Bool {
        mode == .loading && session.canChangeSource && (loadingChangeSourceReveal.isVisible || session.sourceRecoveryExhausted)
    }

    /// True when a mid-playback stall has lasted long enough (or auto-recovery exhausted) to offer Change Source.
    public var showsStallChangeSourcePrompt: Bool {
        mode == .immersive && session.canChangeSource && isStalled && (stallChangeSourceReveal.isVisible || session.sourceRecoveryExhausted)
    }

    /// True when pressing Select should open the Change Source picker right now.
    public var isChangeSourcePromptActive: Bool {
        showsLoadingChangeSourcePrompt || showsStallChangeSourcePrompt
    }

    /// Called whenever `mode == .loading` or `isStalled` changes.
    public func waitingChanged() {
        let loading = mode == .loading
        if mode == .error {
            // After a failure the picture is gone or stale: the episode's still takes its place, and
            // another attempt starts from the loading screen.
            videoHasPlayed = false
        } else if !loading, mode != .panelOpen, session.playingTitles != nil {
            videoHasPlayed = true
        }
        loadingReveal.update(waiting: loading)
        bufferingReveal.update(waiting: isStalled)
        loadingChangeSourceReveal.update(waiting: loading && session.canChangeSource
            && (session.offersChangeSourceWhileFinding || !session.isStartingStream))
        stallChangeSourceReveal.update(waiting: isStalled && session.canChangeSource)
    }

    public var displayTime: Double {
        isScrubbing ? scrubPreviewTime : engine.currentTime
    }

    // MARK: Lifecycle

    public func playerDidAppear() {
        session.activateRemoteCommands { [weak self] command in
            self?.handle(command)
        }
        syncNowPlaying()
        waitingChanged()
    }

    public func playerDidDisappear() {
        implicitResume = nil
        loadingReveal.reset()
        bufferingReveal.reset()
        loadingChangeSourceReveal.reset()
        stallChangeSourceReveal.reset()
        if isScrubbing { session.scrubbingChanged(false) }
        if activePanel == .sources { session.sourcesPanelVisibilityChanged(false) }
        if autoNextHeld { session.autoNextHeldChanged(false) }
        for task in [hudHideTask, skipCoalesceTask, chipTask, scanTask, channelConfirmTask, endOfSeriesTask, undoTask] {
            task?.cancel()
        }
        session.deactivateRemoteCommands()
    }

    public func noticeChanged(_ notice: PlayerNotice?) {
        guard let notice, !notice.text.isEmpty else { return }
        flashChip(notice.text, symbol: notice.symbol)
    }

    /// The app switched to another source of the same video: an undo or a skip still coalescing
    /// belongs to the old file and is dropped.
    public func sourceChanged() {
        implicitResume = nil
        clearUndo()
        cancelPendingSkip(replaced: false)
    }

    /// True after the app came back from the background until playback starts again: the screen may
    /// sleep while the stream reopens paused.
    public private(set) var isHeldAfterReturn = false

    /// The app reopens its parked stream on return: that first start belongs to the return and keeps
    /// the hold; a later one (a retry, another source) is the viewer's and keeps the screen awake.
    private var returnStartPending = false

    func appDidReturn() {
        isHeldAfterReturn = session.sleepsUntilPlayAfterReturn
        returnStartPending = isHeldAfterReturn
    }

    func playbackStarted() {
        isHeldAfterReturn = false
        returnStartPending = false
    }

    /// The app began starting a stream (a retry, another source): keep the screen awake for it.
    func startingStreamChanged(_ starting: Bool) {
        if starting {
            if !returnStartPending { isHeldAfterReturn = false }
        } else {
            returnStartPending = false
        }
        waitingChanged()
    }

    public func pausedStateChanged(_ paused: Bool) {
        if paused {
            hudHideTask?.cancel()
            if mode == .immersive || mode == .skipPillVisible { hudVisible = true }
        } else {
            if hudVisible {
                scheduleHUDHide(after: Self.hudResumeHideSeconds)
            }
            skipIntervalChanged()
        }
        syncNowPlaying()
    }

    public func activeItemChanged() {
        // Only a move from one episode to another ends one: the first episode appearing after the
        // player opened on its loading screen, a gap while the next one loads, and a retry or source
        // change of the same episode don't.
        if let id = session.playingEpisodeID {
            if let last = lastItemID, last != id {
                untouchedInARow = pressedThisEpisode ? 0 : untouchedInARow + 1
                pressedThisEpisode = false
            }
            lastItemID = id
        }
        stillWatchingAsked = false
        implicitResume = nil
        updateAutoNextHold()
        clearUndo()
        cancelPendingSkip(replaced: false)
        clearFallbackJump()
        dismissedSkipKeys.removeAll()
        autoSkippedKeys.removeAll()
        activePanel = nil
        isScrubbing = false
        hudVisible = false
        stopScanning()
        endOfSeriesTask?.cancel()
        syncNowPlaying()
    }

    public func skipIntervalChanged() {
        guard let skip = activeSkipInterval, skip.autoSkips else { return }
        guard session.skipMode == .auto, !engine.isPaused, !isScrubbing else { return }
        // Never under a panel, Up Next or an error; closing the panel checks again.
        guard [.immersive, .hudVisible, .skipPillVisible].contains(mode) else { return }
        guard !autoSkippedKeys.contains(skip.key) else { return }
        autoSkippedKeys.insert(skip.key)
        performSkip(skip)
        if let seconds = session.autoSkipUndoSeconds {
            offerUndo(skip, for: seconds)
        } else {
            flashChip(skip.title.replacingOccurrences(of: "Skip ", with: "Skipped "), symbol: "forward.end.fill")
        }
    }

    public func upNextVisibilityChanged(_ visible: Bool) {
        if visible {
            hudHideTask?.cancel()
            hudVisible = false
            isScrubbing = false
        }
    }

    /// When an episode ends with nothing left to offer (the last one, or the viewer dismissed Up Next),
    /// the player closes itself instead of sitting on the final frame.
    // MARK: Still watching?

    /// "Still Watching?" is up: playback paused where the countdown would run, and the countdown held.
    public private(set) var stillWatchingAsked = false
    /// The app's own wait (`isWaitingForStillWatching`) or the player's.
    public var isAskingStillWatching: Bool { stillWatchingAsked || session.isWaitingForStillWatching }
    /// Whether a remote press came during the episode playing. "After N episodes" asks at the end of
    /// the Nth episode in a row played with no press, the one the viewer chose included.
    private var pressedThisEpisode = false
    /// Episodes in a row, before the one playing, that played to their end with no press.
    private var untouchedInARow = 0
    private var autoNextHeld = false
    /// The last episode that played, so a nil gap or the same episode again isn't counted as a new one.
    private var lastItemID: String?
    /// A press came after the question went up, so a countdown going away is the viewer's doing.
    private var pressedSinceAsked = false

    private func notePress() {
        pressedThisEpisode = true
        pressedSinceAsked = true
        untouchedInARow = 0
    }

    private func updateAutoNextHold() {
        let held = activePanel != nil || stillWatchingAsked
        guard held != autoNextHeld else { return }
        autoNextHeld = held
        session.autoNextHeldChanged(held)
    }

    /// Up Next began counting down: on the episode that makes the count, ask first.
    public func autoNextPhaseChanged(_ phase: PlayerAutoNextPhase) {
        // The countdown went away under the question (a rewind, a restart): nothing is coming to ask
        // about, so the card and the hold go with it.
        // An app that reads the question's own pause as a cancel reports idle with nobody pressing
        // anything: the question stays.
        if stillWatchingAsked, phase == .idle || phase == .dismissed, pressedSinceAsked {
            stillWatchingAsked = false
            updateAutoNextHold()
            // A rewind can clear the countdown before its seek leaves the end.
            resumeObserver.recheckRoute()
            if implicitResume == .stillWatching {
                if engine.eofReached {
                    implicitResume = .afterEnd
                } else {
                    implicitResume = nil
                    engine.play()
                }
            }
            syncNowPlaying()
            return
        }
        guard case .countdown = phase, !stillWatchingAsked, !pressedThisEpisode,
              let limit = session.stillWatchingAfter, limit > 0, untouchedInARow + 1 >= limit else { return }
        // Loss may have paused the engine before the countdown reached the UI. Even at EOF,
        // the question can only undo a pause it made itself.
        implicitResume = engine.isPaused ? nil : .stillWatching
        stillWatchingAsked = true
        pressedSinceAsked = false
        updateAutoNextHold()
        if implicitResume == .stillWatching { engine.pause() }
        syncNowPlaying()
    }

    public func endOfFileChanged(_ reachedEnd: Bool) {
        endOfSeriesTask?.cancel()
        if !reachedEnd { resumeObserver.recheckRoute() }
        if !reachedEnd, implicitResume == .afterEnd {
            implicitResume = nil
            engine.play()
            syncNowPlaying()
        }
        guard reachedEnd, session.upNext == nil || session.autoNextPhase == .dismissed else { return }
        endOfSeriesTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled, self.engine.eofReached else { return }
            self.session.closePlayer()
        }
    }

    /// The app is going to the background: nothing half-done waits for the viewer's return. A scrub is
    /// dropped, a scan stops, and the chip and any panel close.
    public func appWillLeave() {
        implicitResume = nil
        cancelScrub()
        stopScanning()
        chipTask?.cancel()
        chip = nil
        activePanel = nil
        panelOpener = nil
    }

    public func noteActivity() {
        notePress()
        session.noteViewerActivity()
        if hudVisible && !engine.isPaused {
            scheduleHUDHide()
        }
    }

    // MARK: Commands

    /// One press of Play/Pause can arrive twice: as a remote press and as a system media command.
    public static let playPauseDuplicateWindow: Double = 0.15
    private var lastPlayPauseAt = Date.distantPast
    private var lastPlayPauseCommand: RemoteCommand?

    public func handle(_ command: RemoteCommand, now: Date = Date()) {
        notePress()
        session.noteViewerActivity()
        switch command {
        case .playPause, .play, .pause:
            // An echo is the same command, or a toggle beside anything; an explicit Play right after an
            // explicit Pause (or the reverse) is a real request and is honoured.
            if now.timeIntervalSince(lastPlayPauseAt) < Self.playPauseDuplicateWindow,
               command == lastPlayPauseCommand || command == .playPause || lastPlayPauseCommand == .playPause {
                return
            }
            lastPlayPauseAt = now
            lastPlayPauseCommand = command
            implicitResume = nil
        default:
            break
        }
        // A second Pause during opening withdraws permission to resume on headphone
        // return. Before the engine has a load, there is no transport to control.
        if command == .pause, mode == .loading, engine.isAwaitingFirstFrame, engine.status != .idle {
            engine.pause()
            return
        }
        // Skipping forward from the very end has nowhere to go: like Play/Pause, it answers the question.
        let skipsPastEnd: Bool
        if case .skipForward = command { skipsPastEnd = engine.eofReached } else { skipsPastEnd = false }
        if stillWatchingAsked, command == .playPause || command == .play || skipsPastEnd {
            // Still here: the credits play on and the countdown carries on from where it stopped.
            implicitResume = nil
            stillWatchingAsked = false
            updateAutoNextHold()
            // At the end of the file there is nothing left to play (and some engines replay from the
            // start): the countdown carries on by itself.
            if !engine.eofReached { engine.play() }
            syncNowPlaying()
            return
        }
        if command == .menu {
            // Undo is a Select shortcut, not a layer. Route Back using the mode underneath it.
            clearUndo()
            // Back during a held arrow with no known length drops the pending jump, as it cancels a scan.
            if fallbackJump != nil {
                clearFallbackJump()
                return
            }
        }
        if command == .select, focusDomain == .host, mode != .loading, let override = session.selectOverride {
            override()
            return
        }
        // Down opens the app's chosen panel; without one (a film) it shows the controls instead.
        if command == .openEpisodes, session.downPanel != .episodes {
            if let panel = session.downPanel, mode != .loading, mode != .error, mode != .panelOpen {
                openPanel(panel)
            } else if session.downPanel == nil, mode == .immersive || mode == .skipPillVisible {
                perform(.showHUD)
            }
            return
        }
        let action = RemoteInputRouter.route(
            command: command,
            mode: mode,
            channelChangesEpisode: session.channelChangesEpisode,
            colorKeysEnabled: session.colorKeysEnabled,
            changeSourcePromptActive: isChangeSourcePromptActive
        )
        perform(action)
    }

    /// Select on the focused scrubber.
    public func scrubberSelected() {
        noteActivity()
        if isScrubbing {
            perform(.commitScrub)
        } else {
            perform(.togglePlayPause)
        }
    }

    /// Left/right on the focused scrubber: skip while playing, preview-scrub while paused.
    public func scrubberMoved(forward: Bool) {
        noteActivity()
        let direction = forward ? 1 : -1
        if engine.isPaused || isScrubbing {
            let now = Date()
            if direction == lastScrubDirection, now.timeIntervalSince(lastScrubAt) < 0.6 {
                scrubStreak += 1
            } else {
                scrubStreak = 0
            }
            lastScrubDirection = direction
            lastScrubAt = now
            let step = SeekSpeed.clickStep(streak: scrubStreak, length: engine.displayDuration)
            perform(.previewScrubDelta(seconds: step * Double(direction)))
        } else {
            perform(.seekRelative(seconds: 10 * Double(direction), showChip: true))
        }
    }

    public func triggerSkip() {
        guard let skip = activeSkipInterval else { return }
        dismissedSkipKeys.insert(skip.key)
        performSkip(skip)
    }

    private func performSkip(_ skip: PlayerSkipSegment) {
        let effectiveDuration = engine.displayDuration
        let target = effectiveDuration > 0 ? min(skip.end, effectiveDuration) : skip.end
        if effectiveDuration > 0 && target >= effectiveDuration - 1.5 {
            hudHideTask?.cancel()
            hudVisible = false
        }
        cancelPendingSkip(replaced: true)
        engine.seekForSkip(to: target)
        syncNowPlaying()
    }

    private func offerUndo(_ skip: PlayerSkipSegment, for seconds: Double) {
        clearUndo()
        undoableSkip = skip
        undoTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            self.undoableSkip = nil
        }
    }

    private func clearUndo() {
        undoTask?.cancel()
        undoTask = nil
        undoableSkip = nil
        appUndo = nil
    }

    /// Offers to undo a skip the app made itself, such as a sponsor segment it jumped over: a white pill
    /// titled `title` for `seconds`. Only Select runs `undo`; Back navigates as usual.
    public func offerSkipUndo(title: String, for seconds: Double, undo: @escaping @MainActor () -> Void) {
        clearUndo()
        appUndo = (title, undo)
        undoTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            self.appUndo = nil
        }
    }

    public func playNextNow() {
        session.playNext()
    }

    /// Declines the next episode, as Back does on the Up Next card.
    public func dismissUpNext() { perform(.dismissUpNext) }

    /// Set by the bar while its timeline has focus: Left and Right then come to the model through the
    /// host, so holding them scans as it does with the bar hidden.
    public var timelineHasFocus = false

    /// The HUD button that opened the open panel, or nil when it came from elsewhere (Down, a colour
    /// key, an error screen). Closing the panel puts focus back on that button, not the scrubber.
    public private(set) var panelOpener: PlayerPanel?

    /// The options row that last had focus since the panel opened.
    var focusedOption: String?

    /// The bar went away without a panel opening: the next time it shows, it starts on the scrubber.
    public func forgetPanelOpener() { panelOpener = nil }

    public func openPanel(_ panel: PlayerPanel, fromHUD: Bool = false) {
        panelOpener = fromHUD ? panel : nil
        focusedOption = nil
        hudHideTask?.cancel()
        isScrubbing = false
        activePanel = panel
        if panel == .sources { session.sourcesPanelOpened() }
    }

    /// A choice made in an app's panel (a source, an episode) ends it: the panel closes and the next
    /// time the bar shows it starts on the timeline, not on the panel's button. Call it before acting.
    public func finishPanelChoice() {
        activePanel = nil
        panelOpener = nil
        hudVisible = false
    }

    /// Closes the open panel back to the player, as Back does.
    public func closePanel() {
        perform(.closePanel)
    }

    /// Drops a scrub preview without seeking, such as when playback was moved or resumed from outside
    /// (a phone, Now Playing). The video stays where it is.
    public func cancelScrub() {
        cancelPendingSkip(replaced: false)
        dropPreview()
    }

    /// Ends a preview or a scan without seeking.
    private func dropPreview() {
        clearFallbackJump()
        stopScanning()
        isScrubbing = false
    }

    /// Drops a 10 s skip that hasn't reached the engine yet (they coalesce for 0.3 s), so it can't land
    /// on a position, or a video, that has changed since.
    /// - Parameter replaced: True when another seek takes the skip's place.
    private func cancelPendingSkip(replaced: Bool) {
        guard skipCoalesceTask != nil else { return }
        skipCoalesceTask?.cancel()
        skipCoalesceTask = nil
        // A backward skip already stopped Up Next's countdown and waits for its seek. The seek that
        // replaces it stands in for it; with no replacement nothing moved, and the countdown is told so.
        if pendingSkipRewound {
            if replaced { session.autoNextSeekSent() } else { session.autoNextRewindCancelled() }
        }
        pendingSkipRewound = false
        accumulatedSkipSeconds = 0
        chip = nil
    }

    /// Starts a preview from where the video is, paused, with the bar up.
    private func beginScrub() {
        panelOpener = nil
        scrubOriginTime = engine.currentTime
        scrubPreviewTime = scrubOriginTime
        engine.pause()
        hudHideTask?.cancel()
        hudVisible = true
        isScrubbing = true
    }

    /// Another source, the app's way: it may switch straight away, else the Sources panel opens.
    public func requestChangeSource(from origin: PlayerChangeSourceOrigin) {
        if !session.changeSourceRequested(from: origin) { openPanel(.sources) }
    }

    public func selectRate(_ rate: Float) {
        session.setPlaybackRate(rate)
        syncNowPlaying()
    }

    private func perform(_ action: RemoteAction) {
        switch action {
        case .none:
            break
        case .togglePlayPause:
            stopScanning()
            let wasPaused = engine.isPaused
            engine.togglePlayPause()
            if wasPaused {
                if hudVisible { scheduleHUDHide(after: Self.hudResumeHideSeconds) }
            } else {
                showHUD()
            }
        case .setPlaying(let shouldPlay):
            // Play or Pause from Now Playing or a phone drops an uncommitted preview; a skip still
            // coalescing lands as the viewer asked.
            dropPreview()
            let wasPaused = engine.isPaused
            if shouldPlay { engine.play() } else { engine.pause() }
            if shouldPlay && wasPaused {
                if hudVisible { scheduleHUDHide(after: Self.hudResumeHideSeconds) }
            } else {
                showHUD()
            }
        case .seekRelative(let seconds, let showChip):
            stopScanning()
            // Skipping back stops Up Next's countdown now, not after the coalesced seek lands.
            if seconds < 0 {
                session.autoNextRewound()
                pendingSkipRewound = true
            }
            accumulatedSkipSeconds += seconds
            if showChip {
                let total = Int(accumulatedSkipSeconds)
                // Hidden by the seek below, 0.7 s after it lands.
                showChip_(total >= 0 ? "+\(total) s" : "−\(abs(total)) s", symbol: total >= 0 ? "goforward" : "gobackward", autoHide: false)
            }
            skipCoalesceTask?.cancel()
            skipCoalesceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, !Task.isCancelled else { return }
                let delta = self.accumulatedSkipSeconds
                self.accumulatedSkipSeconds = 0
                self.pendingSkipRewound = false
                self.skipCoalesceTask = nil
                self.engine.seekRelative(by: delta)
                self.session.autoNextSeekSent()
                self.syncNowPlaying()
                // The chip timer owns dismissal, so a newer skip's chip can't be erased by this one.
                if showChip { self.hideChip(after: 0.7) }
            }
        case .seekAbsolute(let seconds):
            // A seek from Now Playing or a phone wins over a preview the viewer hasn't committed, and
            // over a skip still coalescing (this seek replaces it).
            cancelPendingSkip(replaced: true)
            cancelScrub()
            engine.seek(to: seconds)
            syncNowPlaying()
        case .previewScrubDelta(let delta):
            if !isScrubbing { beginScrub() }
            scrubPreviewTime = clampedPreview(scrubPreviewTime + delta)
        case .commitScrub:
            let target = scrubPreviewTime
            stopScanning()
            isScrubbing = false
            engine.seek(to: target)
            engine.play()
            scheduleHUDHide(after: Self.hudResumeHideSeconds)
            syncNowPlaying()
        case .cancelScrub:
            // Back while scrubbing returns to where the viewer paused, still paused; a scan begun while
            // playing goes back to playing from where it started.
            resumeObserver.recheckRoute()
            let resume = implicitResume == .scan
            cancelScrub()
            if resume {
                engine.play()
                scheduleHUDHide(after: Self.hudResumeHideSeconds)
            }
        case .cycleScan(let direction):
            // Without a known length (a live stream, a video still opening) there is no timeline to scan
            // along: the hold jumps 30 s instead of guessing.
            guard engine.displayDuration > 0 else {
                // A preview from an earlier click is dropped: the jump replaces it, and Select can't
                // later seek back to it.
                if isScrubbing { perform(.cancelScrub) }
                // Jumps on release, like the click it replaces; a cancelled hold or Back drops it.
                fallbackJump = 30 * Double(direction)
                showChip_(direction > 0 ? "+30 s" : "−30 s", symbol: direction > 0 ? "goforward" : "gobackward", autoHide: false)
                return
            }
            // Holding Left or Right previews like paused scrubbing: the picture holds, the knob runs,
            // and releasing commits once. Back cancels.
            // A hold inside a preview the viewer opened with clicks only moves that preview: Select
            // still commits it and Back still returns to where they paused.
            if scanDirection == 0 { scanBeganPreview = !isScrubbing }
            if !isScrubbing {
                if !engine.isPaused { implicitResume = .scan }
                beginScrub()
            }
            // The speed scales with the length and doubles each second held, up to a ceiling; a hold
            // again soon after one ends, the same way, picks up at the speed it ended at.
            let base = SeekSpeed.base(forLength: engine.displayDuration)
            let resumes = direction == lastScan.direction && Date().timeIntervalSince(lastScan.endedAt) < SeekSpeed.resumeWindow
            let startSpeed = resumes ? lastScan.speed : base
            scanDirection = direction
            scanSpeed = startSpeed
            updateScanChip(base: base)
            scanTask?.cancel()
            scanTask = Task { @MainActor [weak self] in
                let began = Date()
                var last = began
                while let self, !Task.isCancelled, self.scanDirection != 0 {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard !Task.isCancelled, self.scanDirection != 0 else { return }
                    let now = Date()
                    self.scanSpeed = SeekSpeed.speed(base: base, start: startSpeed, heldFor: now.timeIntervalSince(began))
                    let step = Double(self.scanDirection) * self.scanSpeed * now.timeIntervalSince(last)
                    last = now
                    self.scrubPreviewTime = self.clampedPreview(self.scrubPreviewTime + step)
                    self.updateScanChip(base: base)
                }
            }
        case .stopScan where fallbackJump != nil:
            let jump = fallbackJump ?? 0
            fallbackJump = nil
            perform(.seekRelative(seconds: jump, showChip: true))
        case .cancelScan where fallbackJump != nil:
            clearFallbackJump()
        case .stopScan:
            // Releasing the held arrow commits the scan's preview, once. A scan begun paused stays
            // paused there; one begun while playing plays on.
            if scanDirection != 0, isScrubbing, !scanBeganPreview {
                stopScanning()
            } else if scanDirection != 0, isScrubbing {
                resumeObserver.recheckRoute()
                if implicitResume == .scan {
                    perform(.commitScrub)
                } else {
                    let target = scrubPreviewTime
                    stopScanning()
                    isScrubbing = false
                    engine.seek(to: target)
                    syncNowPlaying()
                }
            } else {
                stopScanning()
            }
        case .cancelScan:
            if scanDirection != 0, isScrubbing {
                perform(.cancelScrub)
            } else {
                stopScanning()
            }
        case .showHUD:
            showHUD()
        case .hideHUD:
            hudHideTask?.cancel()
            hudVisible = false
        case .openEpisodesDrawer, .openEpisodeNumberPad:
            if session.hasEpisodes { openPanel(.episodes) }
        case .openSourcesPanel:
            requestChangeSource(from: mode == .loading ? .loading : .stall)
        case .openColorQuickSheet:
            openPanel(.options(focus: .subtitles))
        case .closePanel:
            activePanel = nil
            skipIntervalChanged()
            if !engine.isPaused { scheduleHUDHide() }
        case .triggerSkipInterval:
            if let appUndo, activeSkipInterval == nil {
                clearUndo()
                appUndo.undo()
                syncNowPlaying()
            } else if let undo = undoableSkip, activeSkipInterval == nil {
                // Back to the start of what was skipped; the segment won't skip itself again this time.
                clearUndo()
                dismissedSkipKeys.insert(undo.key)
                engine.seek(to: undo.start)
                syncNowPlaying()
            } else {
                triggerSkip()
            }
        case .dismissSkipInterval:
            if let key = activeSkipInterval?.key {
                dismissedSkipKeys.insert(key)
            }
        case .playNextEpisode(let confirmFirst):
            implicitResume = nil
            stillWatchingAsked = false
            updateAutoNextHold()
            changeEpisode(delta: 1, confirmFirst: confirmFirst)
        case .playPreviousOrRestart(let confirmFirst):
            changeEpisode(delta: -1, confirmFirst: confirmFirst)
        case .dismissUpNext where stillWatchingAsked:
            // Back on "Still Watching?" stops for the night.
            implicitResume = nil
            stillWatchingAsked = false
            updateAutoNextHold()
            session.dismissAutoNext()
            session.closePlayer()
        case .dismissUpNext:
            session.dismissAutoNext()
            // Declining the next episode after this one already ended leaves nothing to watch here.
            if engine.eofReached { session.closePlayer() }
        case .setRate(let rate):
            selectRate(rate)
            flashChip("Speed \(TVFormat.rate(rate))", symbol: "gauge.with.needle")
        case .cycleSubtitles:
            cycleSubtitles()
        case .cycleAudio:
            cycleAudio()
        case .cancelLoading, .exitPlayer:
            session.closePlayer()
        }
    }

    /// Channel ± asks once ("Press again for E6") so a stray press can't throw the viewer out of an episode.
    private func changeEpisode(delta: Int, confirmFirst: Bool) {
        let target = delta > 0 ? session.upNext?.shortLabel : session.previousShortLabel
        if delta > 0 && target == nil {
            flashChip("No next episode", symbol: nil)
            return
        }
        let request = PendingChannel(delta: delta, target: target)
        if confirmFirst && pendingChannel != request {
            pendingChannel = request
            let label = target.map { "Press again for \($0)" } ?? "Press again to restart"
            showChip_(label, symbol: delta > 0 ? "forward.end.fill" : "backward.end.fill", autoHide: false)
            channelConfirmTask?.cancel()
            channelConfirmTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(2500))
                guard let self, !Task.isCancelled else { return }
                self.pendingChannel = nil
                self.chip = nil
            }
            return
        }
        channelConfirmTask?.cancel()
        pendingChannel = nil
        chip = nil
        if delta > 0 {
            session.playNext()
        } else {
            session.playPreviousOrRestart()
        }
    }

    /// Inside the video when its length is known; otherwise only kept from going below zero.
    private func clampedPreview(_ time: Double) -> Double {
        let duration = engine.displayDuration
        return duration > 0 ? min(duration, max(0, time)) : max(0, time)
    }

    /// Disarms an unknown-length hold's jump, with the chip that announced it.
    private func clearFallbackJump() {
        guard fallbackJump != nil else { return }
        fallbackJump = nil
        chipTask?.cancel()
        chip = nil
    }

    private func hideChip(after seconds: Double) {
        chipTask?.cancel()
        chipTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            self.chip = nil
        }
    }

    private func stopScanning() {
        if implicitResume == .scan { implicitResume = nil }
        guard scanDirection != 0 || scanTask != nil else { return }
        lastScan = (scanDirection, scanSpeed, Date())
        scanTask?.cancel()
        scanTask = nil
        scanDirection = 0
        scanMultiplier = 0
        scanSpeed = 0
        chip = nil
    }

    /// "4×": the scan's speed as a power-of-two multiple of where it starts.
    private func updateScanChip(base: Double) {
        let multiple = SeekSpeed.multiple(speed: scanSpeed, base: base)
        guard multiple != scanMultiplier || chip == nil else { return }
        scanMultiplier = multiple
        showChip_("\(multiple)×", symbol: scanDirection > 0 ? "forward.fill" : "backward.fill", autoHide: false)
    }

    private func showHUD() {
        guard session.playingTitles != nil else { return }
        hudVisible = true
        if engine.isPaused {
            hudHideTask?.cancel()
        } else {
            scheduleHUDHide()
        }
    }

    private func scheduleHUDHide(after seconds: Double = PlayerUIModel.hudIdleSeconds) {
        hudHideTask?.cancel()
        hudHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            if !self.engine.isPaused && !self.isScrubbing && self.activePanel == nil {
                self.hudVisible = false
            }
        }
    }

    private func showChip_(_ text: String, symbol: String?, autoHide: Bool = true) {
        chipTask?.cancel()
        chip = Chip(text: text, symbol: symbol)
        guard autoHide else { return }
        chipTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1400))
            guard let self, !Task.isCancelled else { return }
            self.chip = nil
        }
    }

    public func flashChip(_ text: String, symbol: String?) {
        showChip_(text, symbol: symbol)
    }

    private func cycleSubtitles() {
        let tracks = engine.subtitleTracks
        guard !tracks.isEmpty else {
            flashChip("No subtitles in this video", symbol: "captions.bubble")
            return
        }
        if let index = tracks.firstIndex(where: \.isSelected) {
            if index + 1 < tracks.count {
                engine.selectSubtitleTrack(id: tracks[index + 1].id)
                flashChip("Subtitles: \(tracks[index + 1].title)", symbol: "captions.bubble")
            } else {
                engine.selectSubtitleTrack(id: nil)
                flashChip("Subtitles off", symbol: "captions.bubble")
            }
        } else {
            engine.selectSubtitleTrack(id: tracks[0].id)
            flashChip("Subtitles: \(tracks[0].title)", symbol: "captions.bubble")
        }
    }

    private func cycleAudio() {
        let tracks = engine.audioTracks
        guard tracks.count > 1 else { return }
        let index = tracks.firstIndex(where: \.isSelected) ?? -1
        let next = tracks[(index + 1) % tracks.count]
        engine.selectAudioTrack(id: next.id)
        flashChip("Audio: \(next.title)", symbol: "speaker.wave.2")
    }

    public func syncNowPlaying() {
        guard session.playingTitles != nil else { return }
        session.updateNowPlaying(
            currentTime: engine.currentTime,
            duration: engine.displayDuration,
            isPlaying: !engine.isPaused
        )
    }
}

/// How fast seeking goes: scaled to the video's length, so a 24-minute episode and a 4-hour video
/// (or a live stream's DVR window) both cross end to end in seconds and still land precisely.
public enum SeekSpeed {
    /// Holding again within this long after a scan ends, the same way, keeps its speed.
    public static let resumeWindow: TimeInterval = 1.5
    /// The fastest a scan gets, as a multiple of where it starts.
    public static let ceiling: Double = 16
    /// Seconds held for the speed to double.
    public static let doubling: TimeInterval = 1

    /// Where a scan starts: 10 s per second, or 1% of the length per second for anything over 1000 s.
    public static func base(forLength length: Double) -> Double {
        max(10, (length.isFinite ? length : 0) / 100)
    }

    /// The speed after `heldFor` seconds of a scan that started at `start`.
    public static func speed(base: Double, start: Double, heldFor: TimeInterval) -> Double {
        min(base * ceiling, start * pow(2, max(0, heldFor) / doubling))
    }

    /// 1, 2, 4, 8 or 16.
    public static func multiple(speed: Double, base: Double) -> Int {
        guard base > 0, speed > 0 else { return 1 }
        let level = Int(floor(log2(max(1, speed / base) + 1e-9)))
        return 1 << min(4, max(0, level))
    }

    /// A click on the paused timeline: 10 s, then 30 s after 4 quick clicks the same way, then the
    /// larger of 60 s and 1/50 of the length after 10.
    public static func clickStep(streak: Int, length: Double) -> Double {
        if streak < 4 { return 10 }
        if streak < 10 { return 30 }
        return max(60, (length.isFinite ? length : 0) / 50)
    }
}
