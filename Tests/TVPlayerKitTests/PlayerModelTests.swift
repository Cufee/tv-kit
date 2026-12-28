import Observation
import XCTest
@testable import TVPlayerKit

@MainActor
@Observable
final class FakeEngine: PlayerEngine {
    var status: PlaybackStatus = .playing
    var currentTime: Double = 100
    var displayDuration: Double = 1440
    var isPaused = false
    var eofReached = false
    var isAwaitingFirstFrame = false
    var audioTracks: [MediaTrack] = []
    var subtitleTracks: [MediaTrack] = []
    var seeks: [Double] = []
    var pauseCount = 0

    func makeVideoSurface() -> PlayerSurfaceView { PlayerSurfaceView() }
    func play() { isPaused = false }
    func pause() { pauseCount += 1; isPaused = true }
    func togglePlayPause() { isPaused.toggle() }
    func seek(to seconds: Double) { seeks.append(seconds); currentTime = seconds }
    func seekRelative(by deltaSeconds: Double) { seek(to: currentTime + deltaSeconds) }
    func selectAudioTrack(id: String) {}
    func selectSubtitleTrack(id: String?) {}
}

@MainActor
@Observable
final class FakeSession: PlayerSession {
    let fake = FakeEngine()
    var engine: any PlayerEngine { fake }
    var playingItemID: String? = "1"
    var episodeIDOverride: String?
    var playingEpisodeID: String? { episodeIDOverride ?? playingItemID }
    var playingTitles: PlayerTitles? = PlayerTitles(title: "Show", subtitle: "E1")
    var startingTitles = PlayerTitles(title: "Show", subtitle: "E1")
    var errorContext: String? { nil }
    var backdrop: TVArtwork? { nil }
    var isStartingStream = false
    var loadingStatus = PlaybackWaitStatus(title: "Loading", detail: nil)
    var bufferingStatus = PlaybackWaitStatus(title: "Buffering", detail: nil)
    var errorMessage: String?
    func retry() {}
    var canChangeSource = true
    var hasEpisodes = true
    var downPanelOverride: PlayerPanel??
    var downPanel: PlayerPanel? { downPanelOverride ?? (hasEpisodes ? .episodes : nil) }
    var upNext: PlayerUpNext?
    var previousShortLabel: String?
    var previousCount = 0
    var nextCount = 0
    func playNext() { nextCount += 1 }
    func playPreviousOrRestart() { previousCount += 1 }
    var autoNextPhase: PlayerAutoNextPhase = .idle
    var autoNextEvents: [String] = []
    func autoNextRewindCancelled() { autoNextEvents.append("rewindCancelled") }
    var upNextOffered: Bool?
    var stillWatchingAfter: Int?
    var sleepsUntilPlayAfterReturn = false
    func autoNextRewound() { autoNextEvents.append("rewound") }
    func autoNextSeekSent() { autoNextEvents.append("seekSent") }
    func dismissAutoNext() {}
    var stillWatching = false
    var isWaitingForStillWatching: Bool { stillWatching }
    var heldChanges: [Bool] = []
    func autoNextHeldChanged(_ held: Bool) { heldChanges.append(held) }
    var skipMode: PlayerSkipMode = .button
    var skipSegments: [PlayerSkipSegment] = []
    var autoSkipUndoSeconds: Double?
    var selectOverride: (@MainActor () -> Void)?
    var handlesChangeSource = false
    var changeSourceOrigins: [PlayerChangeSourceOrigin] = []
    func changeSourceRequested(from origin: PlayerChangeSourceOrigin) -> Bool {
        changeSourceOrigins.append(origin)
        return handlesChangeSource
    }
    var playbackRate: Float = 1
    func setPlaybackRate(_ rate: Float) { playbackRate = rate }
    func noteViewerActivity() {}
    var closed = false
    func closePlayer() { closed = true }
    func activateRemoteCommands(_ handler: @escaping @MainActor (RemoteCommand) -> Void) {}
    func deactivateRemoteCommands() {}
    func updateNowPlaying(currentTime: Double, duration: Double, isPlaying: Bool) {}
    func setKeepAwake(_ awake: Bool) {}
}

@MainActor
final class PlayerModelTests: XCTestCase {
    func testExplicitPauseReachesAlreadyPausedEngineDuringOpening() {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        session.fake.isPaused = true
        session.fake.isAwaitingFirstFrame = true
        session.fake.status = .idle
        model.handle(.pause, now: Date().addingTimeInterval(-1))
        XCTAssertEqual(session.fake.pauseCount, 0)
        session.fake.status = .paused
        model.handle(.pause)
        XCTAssertEqual(session.fake.pauseCount, 1)
    }

    func testBackUnwindsOneLayerAtATime() {
        XCTAssertEqual(RemoteInputRouter.route(command: .menu, mode: .panelOpen), .closePanel)
        XCTAssertEqual(RemoteInputRouter.route(command: .menu, mode: .hudVisible), .hideHUD)
        XCTAssertEqual(RemoteInputRouter.route(command: .menu, mode: .scrubbing), .cancelScrub)
        XCTAssertEqual(RemoteInputRouter.route(command: .menu, mode: .immersive), .exitPlayer)
        XCTAssertEqual(RemoteInputRouter.route(command: .scanEnd, mode: .error), .stopScan)
    }

    /// An automatic skip with an undo window offers "Watch Opening"; Select goes back to the segment's
    /// start and the segment doesn't skip itself again.
    func testAutoSkipUndoSeeksBackToSegmentStart() {
        let session = FakeSession()
        session.skipMode = .auto
        session.autoSkipUndoSeconds = 8
        session.skipSegments = [PlayerSkipSegment(key: "op", start: 90, end: 180, title: "Skip Opening")]
        let model = PlayerUIModel(session: session)

        model.skipIntervalChanged()
        XCTAssertEqual(session.fake.seeks, [180])
        XCTAssertEqual(model.undoSkipTitle, "Watch Opening")
        XCTAssertEqual(model.mode, .skipPillVisible)

        model.handle(.select)
        XCTAssertEqual(session.fake.seeks, [180, 90])
        XCTAssertNil(model.undoSkipTitle)
        // Back inside the opening: no prompt and no second automatic skip.
        XCTAssertNil(model.activeSkipInterval)
        model.skipIntervalChanged()
        XCTAssertEqual(session.fake.seeks, [180, 90])
    }

    func testBackAfterAutoSkipClosesOnlyTheOpenLayer() {
        let session = autoSkipSession()
        session.autoSkipUndoSeconds = 8
        let model = PlayerUIModel(session: session)
        model.skipIntervalChanged()
        model.handle(.openEpisodes)
        XCTAssertEqual(model.mode, .panelOpen)
        XCTAssertNotNil(model.undoSkipTitle)

        model.handle(.menu)
        XCTAssertEqual(model.mode, .immersive)
        XCTAssertNil(model.undoSkipTitle)
        XCTAssertFalse(session.closed)
        XCTAssertEqual(session.fake.seeks, [180])
    }

    func testBackAfterAutoSkipExitsImmediately() {
        let session = autoSkipSession()
        session.autoSkipUndoSeconds = 8
        let model = PlayerUIModel(session: session)
        model.skipIntervalChanged()
        model.handle(.menu)
        XCTAssertTrue(session.closed)
        XCTAssertEqual(session.fake.seeks, [180])
    }

    func testAppSkipUndoRunsOnSelectAndBackNavigates() {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        var undone = 0
        model.offerSkipUndo(title: "Undo Sponsor Skip", for: 8) { undone += 1 }
        XCTAssertEqual(model.mode, .skipPillVisible)
        XCTAssertEqual(model.undoSkipTitle, "Undo Sponsor Skip")
        model.handle(.select)
        XCTAssertEqual(undone, 1)
        XCTAssertNil(model.undoSkipTitle)
        XCTAssertFalse(session.fake.isPaused, "Select undid the skip and did not also pause")

        model.offerSkipUndo(title: "Undo Sponsor Skip", for: 8) { undone += 1 }
        model.handle(.showHUD)
        model.handle(.menu)
        XCTAssertEqual(model.mode, .immersive)
        XCTAssertNil(model.undoSkipTitle)
        XCTAssertEqual(undone, 1)
        XCTAssertFalse(session.closed)

        model.offerSkipUndo(title: "Undo Sponsor Skip", for: 8) { undone += 1 }
        model.handle(.menu)
        XCTAssertTrue(session.closed)
        XCTAssertEqual(undone, 1)
        XCTAssertNil(model.undoSkipTitle)
    }

    func testAutoSkipWithoutUndoFlashesChip() {
        let session = FakeSession()
        session.skipMode = .auto
        session.skipSegments = [PlayerSkipSegment(key: "op", start: 90, end: 180, title: "Skip Opening")]
        let model = PlayerUIModel(session: session)
        model.skipIntervalChanged()
        XCTAssertEqual(model.chip?.text, "Skipped Opening")
        XCTAssertEqual(model.mode, .immersive)
    }

    /// A hold with the bar up while playing, cancelled with Back, leaves the video where it was: no seek
    /// at all, not even the 10 s step a click would make.
    func testCancelledHoldWithTheBarUpSeeksNothing() async throws {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.showHUD)
        model.handle(.scanBegin(direction: 1))
        XCTAssertTrue(model.isScrubbing)
        XCTAssertEqual(model.scrubHint, "Release to play from here  ·  Back to cancel", "A hold on its own commits on release")
        try await Task.sleep(for: .milliseconds(400))
        model.handle(.menu)
        model.handle(.scanEnd)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(session.fake.seeks, [])
        XCTAssertFalse(model.isScrubbing)
        XCTAssertFalse(session.fake.isPaused, "Back from a scan begun while playing plays on")
    }

    /// Left held and then Right too, on a keyboard or controller: the preview is still the hold's own.
    func testASecondHoldKeepsTheFirstOnesPreview() async throws {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.showHUD)
        model.handle(.scanBegin(direction: -1))
        model.handle(.scanBegin(direction: 1))
        model.handle(.scanEnd)
        model.handle(.scanEnd)
        XCTAssertFalse(model.isScrubbing)
        XCTAssertFalse(session.fake.isPaused)
        XCTAssertEqual(session.fake.seeks.count, 1)
    }

    /// The preview picture shows only while Left or Right is held: never for a click, a paused click
    /// preview, or after the hold is let go.
    func testSeekPreviewShowsOnlyWhileHolding() async throws {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.skipForward(seconds: 10))
        XCTAssertFalse(model.showsSeekPreview, "A click never shows it")
        session.fake.isPaused = true
        model.handle(.showHUD)
        model.scrubberMoved(forward: true)
        XCTAssertTrue(model.isScrubbing)
        XCTAssertFalse(model.showsSeekPreview, "Nor a click on the paused timeline")
        model.handle(.scanBegin(direction: 1))
        XCTAssertTrue(model.showsSeekPreview, "A hold does")
        XCTAssertTrue(model.scrubHint.hasPrefix("Select"), "A hold inside a click preview still waits for Select")
        model.handle(.scanEnd)
        XCTAssertFalse(model.showsSeekPreview, "Gone when the hold ends")
    }

    /// A hold inside a paused click preview only moves that preview: releasing keeps it open, Back
    /// returns to where the viewer paused and Select commits it.
    func testHoldInsideAClickPreviewKeepsPreviewing() async throws {
        let session = FakeSession()
        session.fake.isPaused = true
        let model = PlayerUIModel(session: session)
        model.handle(.showHUD)
        model.scrubberMoved(forward: true)
        model.handle(.scanBegin(direction: 1))
        try await Task.sleep(for: .milliseconds(300))
        model.handle(.scanEnd)
        XCTAssertTrue(model.isScrubbing, "Still previewing after the hold")
        XCTAssertEqual(session.fake.seeks, [])
        let preview = model.scrubPreviewTime
        XCTAssertGreaterThan(preview, 110)
        model.handle(.menu)
        XCTAssertFalse(model.isScrubbing)
        XCTAssertEqual(session.fake.seeks, [], "Back returns without seeking")
        XCTAssertTrue(session.fake.isPaused)

        model.scrubberMoved(forward: true)
        model.handle(.scanBegin(direction: 1))
        try await Task.sleep(for: .milliseconds(300))
        model.handle(.scanEnd)
        model.handle(.select)
        XCTAssertEqual(session.fake.seeks.count, 1, "Select commits the moved preview once")
    }

    /// Without a known length, a hold after a paused click drops that click's preview for its jump, so
    /// Select can't seek back to the stale preview.
    func testFallbackJumpDropsAnEarlierPreview() async throws {
        let session = FakeSession()
        session.fake.displayDuration = 0
        session.fake.isPaused = true
        let model = PlayerUIModel(session: session)
        model.handle(.showHUD)
        model.scrubberMoved(forward: true)
        XCTAssertTrue(model.isScrubbing)
        model.handle(.scanBegin(direction: 1))
        XCTAssertFalse(model.isScrubbing)
        model.handle(.scanEnd)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(session.fake.seeks, [130], "Only the 30 s jump, from where the video was")
        model.handle(.select)
        XCTAssertEqual(session.fake.seeks, [130])
    }

    /// Holding again right after a scan, the same way, keeps its speed; the other way starts over.
    func testScanResumesItsSpeedOnlyTheSameWay() async throws {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.scanBegin(direction: 1))
        XCTAssertEqual(model.chip?.text, "1×")
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(model.chip?.text, "2×", "Doubled after a second held")
        model.handle(.scanEnd)
        model.handle(.scanBegin(direction: 1))
        XCTAssertEqual(model.chip?.text, "2×", "Picks up where it ended")
        model.handle(.scanEnd)
        model.handle(.scanBegin(direction: -1))
        XCTAssertEqual(model.chip?.text, "1×", "Backing up starts slow, to land precisely")
        model.handle(.scanEnd)
    }

    /// The confirming press plays what the first one promised: if the target changed in between (the
    /// previous video became a restart), it asks again instead.
    func testChannelConfirmationAsksAgainWhenTheTargetChanges() {
        let session = FakeSession()
        session.previousShortLabel = "E4"
        let model = PlayerUIModel(session: session)
        model.handle(.channelDown)
        XCTAssertEqual(model.chip?.text, "Press again for E4")
        session.previousShortLabel = nil
        model.handle(.channelDown)
        XCTAssertEqual(session.previousCount, 0, "A restart was never offered")
        XCTAssertEqual(model.chip?.text, "Press again to restart")
        model.handle(.channelDown)
        XCTAssertEqual(session.previousCount, 1)
    }

    func testSelectOverrideTakesSelectButNotBack() {
        let session = FakeSession()
        var undone = 0
        session.selectOverride = { undone += 1 }
        let model = PlayerUIModel(session: session)
        model.handle(.select)
        XCTAssertEqual(undone, 1)
        XCTAssertFalse(session.fake.isPaused, "Select did not also toggle playback")
        model.handle(.menu)
        XCTAssertTrue(session.closed)
    }

    func testDownWithoutEpisodesShowsTheBar() {
        let session = FakeSession()
        session.hasEpisodes = false
        let model = PlayerUIModel(session: session)
        model.handle(.openEpisodes)
        XCTAssertNil(model.activePanel)
        XCTAssertEqual(model.mode, .hudVisible)
    }

    func testChangeSourceGoesToTheAppFirst() {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.requestChangeSource(from: .error)
        XCTAssertEqual(model.activePanel, .sources, "Unhandled requests open the panel")
        model.closePanel()

        session.handlesChangeSource = true
        model.requestChangeSource(from: .stall)
        XCTAssertNil(model.activePanel)
        XCTAssertEqual(session.changeSourceOrigins, [.error, .stall])
    }

    // MARK: Paused preview

    private func pausedWithBar() -> (FakeSession, PlayerUIModel) {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.playPause, now: Date().addingTimeInterval(-1))
        XCTAssertTrue(session.fake.isPaused)
        XCTAssertEqual(model.mode, .hudVisible, "Pausing shows the bar")
        return (session, model)
    }

    func testPausedTimelinePreviewsWithoutSeeking() {
        let (session, model) = pausedWithBar()
        model.scrubberMoved(forward: true)
        model.scrubberMoved(forward: true)
        XCTAssertEqual(model.mode, .scrubbing)
        XCTAssertEqual(model.displayTime, 120)
        XCTAssertEqual(session.fake.seeks, [], "The picture holds while previewing")
        XCTAssertEqual(session.fake.currentTime, 100)
    }

    func testBackCancelsPreviewAndStaysPaused() {
        let (session, model) = pausedWithBar()
        model.scrubberMoved(forward: true)
        model.handle(.menu)
        XCTAssertEqual(model.mode, .hudVisible)
        XCTAssertTrue(session.fake.isPaused)
        XCTAssertEqual(session.fake.seeks, [])
        XCTAssertEqual(model.displayTime, 100)
    }

    func testSelectAndPlayPauseCommitAndResume() {
        for command in [RemoteCommand.select, .playPause] {
            let (session, model) = pausedWithBar()
            model.scrubberMoved(forward: false)
            if command == .select { model.scrubberSelected() } else { model.handle(command) }
            XCTAssertEqual(session.fake.seeks, [90], "\(command)")
            XCTAssertFalse(session.fake.isPaused, "\(command)")
            XCTAssertNotEqual(model.mode, .scrubbing)
        }
    }

    func testBarHidesShortlyAfterResuming() async throws {
        XCTAssertEqual(PlayerUIModel.hudResumeHideSeconds, 0.75)
        let (_, model) = pausedWithBar()
        model.handle(.playPause)
        XCTAssertEqual(model.mode, .hudVisible, "The viewer sees playback resume under the bar")
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(model.mode, .immersive)
    }

    func testShortSkipWhilePlayingIsAChipNotAPreview() {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.showHUD)
        model.scrubberMoved(forward: true)
        XCTAssertNotEqual(model.mode, .scrubbing)
        XCTAssertEqual(model.chip?.text, "+10 s")
    }

    /// A phone or Now Playing moving or resuming playback drops a preview nobody committed.
    func testExternalTransportInvalidatesPreview() {
        let (session, model) = pausedWithBar()
        model.scrubberMoved(forward: true)
        model.handle(.seekAbsolute(seconds: 500))
        XCTAssertEqual(session.fake.seeks, [500])
        XCTAssertNotEqual(model.mode, .scrubbing)

        let (other, model2) = pausedWithBar()
        model2.scrubberMoved(forward: true)
        model2.handle(.play)
        XCTAssertEqual(other.fake.seeks, [], "Play resumes from where the video is")
        XCTAssertFalse(other.fake.isPaused)
        XCTAssertNotEqual(model2.mode, .scrubbing)
    }

    func testDownOpensTheAppsChosenPanel() {
        let session = FakeSession()
        session.hasEpisodes = false
        session.downPanelOverride = .some(.custom("chapters"))
        let model = PlayerUIModel(session: session)
        model.handle(.openEpisodes)
        XCTAssertEqual(model.activePanel, .custom("chapters"))
    }

    func testDuplicatePlayPauseWithin150msIsOnePress() {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        let t0 = Date()
        model.handle(.playPause, now: t0)
        model.handle(.playPause, now: t0.addingTimeInterval(0.1))
        XCTAssertTrue(session.fake.isPaused, "The echo from the other channel is dropped")
        model.handle(.playPause, now: t0.addingTimeInterval(0.4))
        XCTAssertFalse(session.fake.isPaused, "A real second press still counts")
    }

    func testStillWatchingShowsTheCardBeforeTheEnd() {
        let session = FakeSession()
        session.upNext = PlayerUpNext(title: "2. Next", shortLabel: "E2", artwork: TVArtwork(url: nil))
        session.autoNextPhase = .dismissed
        let model = PlayerUIModel(session: session)
        XCTAssertFalse(model.isUpNextVisible)
        session.stillWatching = true
        XCTAssertTrue(model.isUpNextVisible)
    }

    func testOpenPanelHoldsTheCountdown() {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.openPanel(.episodes)
        model.handle(.menu)
        XCTAssertEqual(session.heldChanges, [true, false])
    }

    // MARK: Scan and coalesced skips

    func testHeldScanPreviewsThenCommitsOnceOnRelease() async throws {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.scanBegin(direction: 1))
        XCTAssertEqual(model.mode, .scrubbing)
        XCTAssertTrue(session.fake.isPaused)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(session.fake.seeks, [], "No intermediate positions reach the engine")
        XCTAssertGreaterThan(model.displayTime, 100)
        let target = model.displayTime
        model.handle(.scanEnd)
        XCTAssertEqual(session.fake.seeks, [target])
        XCTAssertFalse(session.fake.isPaused)
        XCTAssertNotEqual(model.mode, .scrubbing)
    }

    func testBackCancelsAScanAndPlaysOnFromWhereItStarted() async throws {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.scanBegin(direction: 1))
        try await Task.sleep(for: .milliseconds(300))
        model.handle(.menu)
        model.handle(.scanEnd)
        XCTAssertEqual(session.fake.seeks, [])
        XCTAssertEqual(session.fake.currentTime, 100)
        XCTAssertFalse(session.fake.isPaused, "A scan begun while playing goes back to playing")
        XCTAssertFalse(session.closed, "Back cancelled the scan; it did not leave the player")
    }

    func testPendingSkipIsDroppedByAbsoluteSeekAndItemChange() async throws {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.skipForward(seconds: 10))
        model.handle(.seekAbsolute(seconds: 500))
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(session.fake.seeks, [500], "The coalesced +10 s never lands after the phone's seek")

        model.handle(.skipForward(seconds: 10))
        session.playingItemID = "2"
        model.activeItemChanged()
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(session.fake.seeks, [500], "Nor on the next video")
    }

    func testScanWithoutAKnownLengthJumpsInsteadOfRestarting() async throws {
        let session = FakeSession()
        session.fake.displayDuration = 0
        let model = PlayerUIModel(session: session)
        model.handle(.scanBegin(direction: 1))
        model.handle(.scanEnd)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(session.fake.seeks, [130])
        XCTAssertNotEqual(model.mode, .scrubbing)
    }

    func testScanBegunPausedStaysPausedOnRelease() async throws {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.playPause, now: Date().addingTimeInterval(-1))
        model.handle(.menu)   // hide the bar, still paused
        model.handle(.scanBegin(direction: 1))
        try await Task.sleep(for: .milliseconds(300))
        let target = model.displayTime
        model.handle(.scanEnd)
        XCTAssertEqual(session.fake.seeks, [target])
        XCTAssertTrue(session.fake.isPaused)
    }

    func testCancelledHoldEndsTheScanWithoutSeeking() async throws {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.scanBegin(direction: 1))
        try await Task.sleep(for: .milliseconds(300))
        model.handle(.scanCancel)
        XCTAssertEqual(session.fake.seeks, [])
        XCTAssertFalse(session.fake.isPaused)
        XCTAssertNotEqual(model.mode, .scrubbing)
    }

    func testExplicitOppositePlayAndPauseAreBothHonoured() {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        let t0 = Date()
        model.handle(.pause, now: t0)
        model.handle(.play, now: t0.addingTimeInterval(0.05))
        XCTAssertFalse(session.fake.isPaused)
        model.handle(.play, now: t0.addingTimeInterval(0.1))
        XCTAssertFalse(session.fake.isPaused)
    }

    func testDroppedBackwardSkipReleasesTheCountdown() {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.skipBackward(seconds: 10))
        model.handle(.seekAbsolute(seconds: 500))
        XCTAssertEqual(session.autoNextEvents, ["rewound", "seekSent"])
    }

    func testUnknownLengthJumpWaitsForReleaseAndCancelDropsIt() async throws {
        let session = FakeSession()
        session.fake.displayDuration = 0
        let model = PlayerUIModel(session: session)
        model.handle(.scanBegin(direction: 1))
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(session.fake.seeks, [], "Nothing moves while the arrow is down")
        model.handle(.scanCancel)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(session.fake.seeks, [])
    }

    func testRewindDroppedWithoutReplacementIsReportedAsCancelled() {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.skipBackward(seconds: 10))
        model.cancelScrub()
        XCTAssertEqual(session.autoNextEvents, ["rewound", "rewindCancelled"])
    }

    func testPauseFromAPhoneLetsAPendingSkipLand() async throws {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.skipForward(seconds: 10))
        model.handle(.pause)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(session.fake.seeks, [110])
    }

    func testAnOlderSkipCannotEraseANewerChip() async throws {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.skipForward(seconds: 10))
        try await Task.sleep(for: .milliseconds(500))   // first seek landed, its chip hides at ~1.0 s
        model.handle(.skipForward(seconds: 10))
        try await Task.sleep(for: .milliseconds(600))   // past the first chip's hide time
        XCTAssertEqual(model.chip?.text, "+10 s", "The second skip's chip is still up")
    }

    // MARK: Automatic skip

    private func autoSkipSession() -> FakeSession {
        let session = FakeSession()
        session.skipMode = .auto
        session.skipSegments = [PlayerSkipSegment(key: "op", start: 90, end: 180, title: "Skip Opening")]
        return session
    }

    func testAutoSkipHappensOncePerVideo() {
        let session = autoSkipSession()
        let model = PlayerUIModel(session: session)
        model.skipIntervalChanged()
        XCTAssertEqual(session.fake.seeks, [180])
        session.fake.currentTime = 100   // rewound into the opening
        model.skipIntervalChanged()
        XCTAssertEqual(session.fake.seeks, [180], "No second automatic skip")
        XCTAssertEqual(model.mode, .skipPillVisible, "The Skip button offers it instead")
    }

    func testAutoSkipReplacesAPendingForwardJump() async throws {
        let session = autoSkipSession()
        session.fake.currentTime = 89.9
        let model = PlayerUIModel(session: session)
        model.handle(.skipForward(seconds: 10))
        session.fake.currentTime = 90
        model.skipIntervalChanged()
        XCTAssertEqual(session.fake.seeks, [180])

        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(session.fake.seeks, [180], "The earlier +10 s must not land after the opening")
    }

    func testAutoSkipWaitsForAnOpenPanel() {
        let session = autoSkipSession()
        let model = PlayerUIModel(session: session)
        model.openPanel(.episodes)
        model.skipIntervalChanged()
        XCTAssertEqual(session.fake.seeks, [])
        model.handle(.menu)
        XCTAssertEqual(session.fake.seeks, [180], "Closing the panel skips")
    }

    func testSegmentThatDoesNotAutoSkipStaysAButton() {
        let session = autoSkipSession()
        session.skipSegments[0].autoSkips = false
        let model = PlayerUIModel(session: session)
        model.skipIntervalChanged()
        XCTAssertEqual(session.fake.seeks, [])
        XCTAssertEqual(model.mode, .skipPillVisible)
    }

    func testSourceChangeDropsTheUndo() {
        let session = autoSkipSession()
        session.autoSkipUndoSeconds = 8
        let model = PlayerUIModel(session: session)
        model.skipIntervalChanged()
        XCTAssertNotNil(model.undoSkipTitle)
        model.sourceChanged()
        XCTAssertNil(model.undoSkipTitle)
    }

    func testUpNextOfferedBeforeTheEnd() {
        let session = FakeSession()
        session.upNext = PlayerUpNext(title: "2. Next", shortLabel: "E2", artwork: TVArtwork(url: nil))
        let model = PlayerUIModel(session: session)
        XCTAssertFalse(model.isUpNextVisible)
        session.upNextOffered = true
        XCTAssertTrue(model.isUpNextVisible)
    }

    func testScreenMaySleepAfterReturnUntilPlaybackStarts() {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        XCTAssertTrue(model.keepsScreenAwake)
        model.appDidReturn()
        XCTAssertTrue(model.keepsScreenAwake, "Off unless the app opts in")
        session.sleepsUntilPlayAfterReturn = true
        model.appDidReturn()
        XCTAssertFalse(model.keepsScreenAwake)
        model.playbackStarted()
        XCTAssertTrue(model.keepsScreenAwake)
    }

    /// The bar returns to the panel's button only straight after that panel; hiding the bar or starting
    /// a scrub forgets it at once, without waiting for the bar's view to leave the screen.
    func testPanelButtonIsForgottenWhenTheBarHidesOrAScrubStarts() {
        let session = FakeSession()
        let model = PlayerUIModel(session: session)
        model.handle(.showHUD)
        model.openPanel(.custom("chapters"), fromHUD: true)
        model.handle(.menu)
        XCTAssertEqual(model.panelOpener, .custom("chapters"), "Back from the panel returns to its button")
        let shown = model.hudPresentation
        model.handle(.menu)   // hide the bar
        XCTAssertNil(model.panelOpener)
        model.handle(.showHUD)
        XCTAssertEqual(model.hudPresentation, shown + 1, "The bar re-targets focus when it comes back")

        model.openPanel(.custom("chapters"), fromHUD: true)
        model.handle(.menu)
        model.scrubberMoved(forward: true)   // playing: a skip, not a scrub
        model.handle(.playPause, now: Date().addingTimeInterval(5))
        model.scrubberMoved(forward: true)   // paused: starts a scrub
        XCTAssertNil(model.panelOpener)
    }

    func testOutsideTransportDisarmsAnUnknownLengthJump() async throws {
        let session = FakeSession()
        session.fake.displayDuration = 0
        let model = PlayerUIModel(session: session)
        model.handle(.scanBegin(direction: 1))
        model.handle(.seekAbsolute(seconds: 500))
        XCTAssertNil(model.chip)
        model.handle(.scanEnd)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(session.fake.seeks, [500], "Release doesn't add 30 s after the phone's seek")
    }

    func testAutoSkipDeclinedWhileLoadingHappensAtTheFirstFrame() {
        let session = autoSkipSession()
        session.fake.isAwaitingFirstFrame = true
        let model = PlayerUIModel(session: session)
        model.skipIntervalChanged()
        XCTAssertEqual(session.fake.seeks, [], "Not while loading")
        session.fake.isAwaitingFirstFrame = false
        model.skipIntervalChanged()   // PlayerScreen calls this on every mode change
        XCTAssertEqual(session.fake.seeks, [180])
    }

    func testBackDropsAnUnknownLengthHoldWithoutLeaving() async throws {
        let session = FakeSession()
        session.fake.displayDuration = 0
        let model = PlayerUIModel(session: session)
        model.handle(.scanBegin(direction: -1))
        model.handle(.menu)
        XCTAssertFalse(session.closed)
        XCTAssertNil(model.chip)
        model.handle(.scanEnd)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(session.fake.seeks, [])
    }

    /// The app's own reopen of its parked stream on return keeps the screen free to sleep; a start after
    /// that (a retry, another source) is the viewer's and keeps it awake.
    func testOnlyAStartAfterTheReturnReopenKeepsTheScreenAwake() {
        let session = FakeSession()
        session.sleepsUntilPlayAfterReturn = true
        let model = PlayerUIModel(session: session)
        model.appDidReturn()
        XCTAssertFalse(model.keepsScreenAwake)
        session.isStartingStream = true
        model.startingStreamChanged(true)
        XCTAssertFalse(model.keepsScreenAwake, "The return's own reopen doesn't wake the screen")
        session.isStartingStream = false
        model.startingStreamChanged(false)
        XCTAssertFalse(model.keepsScreenAwake, "Still parked and paused")
        session.isStartingStream = true
        model.startingStreamChanged(true)
        XCTAssertTrue(model.keepsScreenAwake, "A retry keeps it awake")
    }
}

final class SeekSpeedTests: XCTestCase {
    func testBaseScalesWithLengthAboveTenSecondsPerSecond() {
        XCTAssertEqual(SeekSpeed.base(forLength: 1440), 14.4, accuracy: 0.001)
        XCTAssertEqual(SeekSpeed.base(forLength: 300), 10)
        XCTAssertEqual(SeekSpeed.base(forLength: 0), 10, "Unknown length starts at the floor")
    }

    func testSpeedDoublesEachSecondUpToTheCeiling() {
        XCTAssertEqual(SeekSpeed.speed(base: 10, start: 10, heldFor: 0), 10)
        XCTAssertEqual(SeekSpeed.speed(base: 10, start: 10, heldFor: 2), 40, accuracy: 0.001)
        XCTAssertEqual(SeekSpeed.speed(base: 10, start: 10, heldFor: 30), 160, "Capped at 16× the base")
        // A resumed scan starts where the last one ended, still under the same ceiling.
        XCTAssertEqual(SeekSpeed.speed(base: 10, start: 80, heldFor: 1), 160)
    }

    /// The point of the design: hours of video cross in seconds. Integrates the speed over time.
    func testAFourHourVideoCrossesInAboutTenSeconds() {
        let length = 16_012.0
        let base = SeekSpeed.base(forLength: length)
        var covered = 0.0, t = 0.0
        while covered < length { covered += SeekSpeed.speed(base: base, start: base, heldFor: t) * 0.05; t += 0.05 }
        XCTAssertLessThan(t, 11)
        XCTAssertGreaterThan(t, 7, "Not so fast that a 24-minute episode can't be aimed")
    }

    func testChipShowsPowerOfTwoMultiples() {
        XCTAssertEqual(SeekSpeed.multiple(speed: 10, base: 10), 1)
        XCTAssertEqual(SeekSpeed.multiple(speed: 39, base: 10), 2)
        XCTAssertEqual(SeekSpeed.multiple(speed: 40, base: 10), 4)
        XCTAssertEqual(SeekSpeed.multiple(speed: 160, base: 10), 16)
    }

    func testClickStepsGrowWithStreakAndLength() {
        XCTAssertEqual(SeekSpeed.clickStep(streak: 0, length: 16_012), 10)
        XCTAssertEqual(SeekSpeed.clickStep(streak: 5, length: 16_012), 30)
        XCTAssertEqual(SeekSpeed.clickStep(streak: 12, length: 1440), 60)
        XCTAssertEqual(SeekSpeed.clickStep(streak: 12, length: 16_012), 320.24, accuracy: 0.01)
    }

    /// Audio is a column only when there is something to choose, including two tracks in one language
    /// (one with audio description).
    @MainActor func testAudioColumnOnlyWithAChoice() {
        let engine = FakeEngine()
        func track(_ id: String, _ title: String, selected: Bool = false) -> MediaTrack {
            MediaTrack(id: id, title: title, languageCode: "en", isSelected: selected, isSubtitle: false)
        }
        XCTAssertFalse(OptionsPanel.offersAudioChoice(engine), "No tracks reported")
        engine.audioTracks = [track("1", "English", selected: true)]
        XCTAssertFalse(OptionsPanel.offersAudioChoice(engine), "One track")
        engine.audioTracks.append(track("2", "English · Audio Description"))
        XCTAssertTrue(OptionsPanel.offersAudioChoice(engine), "Same language, still a choice")
    }


    /// With "ask after 2", the second episode in a row that started by itself pauses where Up Next would
    /// count down, and holds the countdown. Play/Pause carries on, Select plays next, Back stops, and
    /// any press along the way starts the count again.
    @MainActor func testStillWatchingAsksAfterTheSetNumberOfUntouchedEpisodes() {
        let session = FakeSession()
        session.upNext = PlayerUpNext(title: "2. Next", shortLabel: "E2", artwork: TVArtwork(url: nil))
        session.stillWatchingAfter = 2
        // Open on the loading screen, before the first episode has an ID.
        session.playingItemID = nil
        let model = PlayerUIModel(session: session)
        var episode = 1
        func episodeEndsAndNextStarts() {
            episode += 1
            session.playingItemID = "\(episode)"
            model.activeItemChanged()
        }
        func countdown() { model.autoNextPhaseChanged(.countdown(secondsRemaining: 10)) }

        // The first episode appearing, a gap while loading, and a retry of the same one aren't new episodes.
        session.playingItemID = "1"
        model.activeItemChanged()
        session.playingItemID = nil
        model.activeItemChanged()
        session.playingItemID = "1"
        model.activeItemChanged()
        // A source change of the same episode gets a new item ID but keeps its episode ID.
        session.episodeIDOverride = "1"
        session.playingItemID = "1-other-source"
        model.activeItemChanged()
        session.playingItemID = "1"
        session.episodeIDOverride = nil

        // "After 2 episodes": the chosen one, then the next, both untouched.
        countdown()
        XCTAssertFalse(model.stillWatchingAsked, "One untouched episode isn't two")
        episodeEndsAndNextStarts()
        countdown()
        XCTAssertTrue(model.stillWatchingAsked)
        XCTAssertTrue(session.fake.isPaused)
        // Asked at the very end, with the countdown phase still reported: the screen may still sleep.
        session.fake.status = .ended
        session.autoNextPhase = .countdown(secondsRemaining: 10)
        XCTAssertFalse(model.keepsScreenAwake, "Nobody may be watching the question")
        session.fake.status = .playing
        session.autoNextPhase = .idle
        XCTAssertEqual(session.heldChanges.last, true, "The countdown waits for the answer")
        XCTAssertTrue(model.isUpNextVisible)

        let pressed = Date()
        model.handle(.playPause, now: pressed)
        XCTAssertFalse(model.stillWatchingAsked)
        XCTAssertFalse(session.fake.isPaused, "Play/Pause carries on with the credits")
        XCTAssertEqual(session.heldChanges.last, false)
        model.handle(.playPause, now: pressed.addingTimeInterval(0.05))
        XCTAssertFalse(session.fake.isPaused, "The same press echoed as a media command doesn't pause again")

        // The answered episode was touched: two more untouched ones before it asks again.
        episodeEndsAndNextStarts()
        countdown()
        XCTAssertFalse(model.stillWatchingAsked)
        model.handle(.skipForward(seconds: 10))
        countdown()
        XCTAssertFalse(model.stillWatchingAsked, "A press during the episode starts the count again")
        episodeEndsAndNextStarts()
        countdown()
        XCTAssertFalse(model.stillWatchingAsked)
        episodeEndsAndNextStarts()
        countdown()
        XCTAssertTrue(model.stillWatchingAsked)
        model.handle(.menu)
        XCTAssertTrue(session.closed, "Back stops")
        XCTAssertFalse(model.stillWatchingAsked)

        // Asked at the end of the file: Play/Pause lets the countdown carry on and doesn't replay.
        session.closed = false
        episodeEndsAndNextStarts(); episodeEndsAndNextStarts()
        session.fake.eofReached = true
        countdown()
        XCTAssertTrue(model.stillWatchingAsked)
        model.handle(.playPause, now: pressed.addingTimeInterval(10))
        XCTAssertFalse(model.stillWatchingAsked)
        XCTAssertTrue(session.fake.isPaused, "No play() at the end of the file")
        XCTAssertEqual(session.heldChanges.last, false)
        // Right at the very end answers it the same way, without a seek past the end.
        episodeEndsAndNextStarts(); episodeEndsAndNextStarts()
        countdown()
        XCTAssertTrue(model.stillWatchingAsked)
        let seeks = session.fake.seeks.count
        model.handle(.skipForward(seconds: 10))
        XCTAssertFalse(model.stillWatchingAsked)
        XCTAssertEqual(session.heldChanges.last, false, "The countdown carries on")
        XCTAssertEqual(session.fake.seeks.count, seeks)
        session.fake.eofReached = false
        session.fake.isPaused = false

        // A rewind takes the countdown away under the question: the card and hold go, and the
        // credits play on.
        episodeEndsAndNextStarts(); episodeEndsAndNextStarts()
        countdown()
        XCTAssertTrue(model.stillWatchingAsked)
        XCTAssertTrue(session.fake.isPaused)
        model.autoNextPhaseChanged(.idle)
        XCTAssertTrue(model.stillWatchingAsked, "The app cancelling on the question's own pause isn't an answer")
        XCTAssertTrue(session.fake.isPaused)
        model.handle(.skipBackward(seconds: 10))
        model.autoNextPhaseChanged(.idle)
        XCTAssertFalse(model.stillWatchingAsked)
        XCTAssertFalse(model.isUpNextVisible)
        XCTAssertEqual(session.heldChanges.last, false)
        XCTAssertFalse(session.fake.isPaused, "The question's pause goes with it")

        // Asked at the end of the file, then rewound: the countdown clears while the seek is still on
        // its way, so playback resumes once the file leaves its end.
        episodeEndsAndNextStarts(); episodeEndsAndNextStarts()
        session.fake.eofReached = true
        countdown()
        XCTAssertTrue(model.stillWatchingAsked)
        model.handle(.skipBackward(seconds: 10))
        model.autoNextPhaseChanged(.idle)
        XCTAssertFalse(model.stillWatchingAsked)
        XCTAssertTrue(session.fake.isPaused, "Not while still at the end")
        session.fake.eofReached = false
        model.endOfFileChanged(false)
        XCTAssertFalse(session.fake.isPaused, "Plays once the rewind leaves the end")

        session.stillWatchingAfter = nil
        episodeEndsAndNextStarts(); episodeEndsAndNextStarts(); episodeEndsAndNextStarts()
        model.autoNextPhaseChanged(.countdown(secondsRemaining: 10))
        XCTAssertFalse(model.stillWatchingAsked, "Off never asks")
    }

}
