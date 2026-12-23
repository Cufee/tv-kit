import XCTest
@testable import TVPlayerKit
#if os(tvOS)
import AVFAudio
#endif

@MainActor
final class HeadphonePlaybackTests: XCTestCase {
    private typealias Route = HeadphonePlayback.Route
    private let phones = Route.headphones(["A"])
    private let tv = Route.other(["HDMI"])
    private var playing: Bool? = true
    private var commands: [Bool] = []
    private lazy var item: HeadphonePlayback.Item = .init(route: phones, isPlaying: { [unowned self] in playing }) { [unowned self] in
        apply($0)
    }

    private func apply(_ play: Bool) {
        item.cancelResume() // Engines use the same play/pause methods as the remote.
        commands.append(play)
        playing = play
    }

    private func send(_ event: HeadphonePlayback.Event, _ route: Route, active: Bool = true, activates: Bool = true) {
        item.receive(event, current: route, active: active) { activates }
    }

    func testDisconnectBeforeRouteSettlesAndDuplicateSignals() {
        send(.lost(previous: nil), phones)
        send(.changed, phones)
        send(.changed, .other([]))
        send(.lost(previous: phones), tv)
        send(.recommendation(resume: true), tv)
        XCTAssertEqual(commands, [false])
        send(.changed, phones)
        send(.changed, phones)
        send(.recommendation(resume: true), phones)
        XCTAssertEqual(commands, [false, true])
    }

    func testEmptyRouteDuringReturnDoesNotHideAnOutputSwitch() {
        send(.lost(previous: phones), tv)
        send(.changed, .other([]))
        send(.changed, phones)
        XCTAssertEqual(commands, [false, true])
        send(.lost(previous: phones), tv)
        send(.changed, .other([]))
        send(.changed, .other(["AirPlay"]))
        send(.changed, phones)
        XCTAssertEqual(commands, [false, true, false])
    }

    func testUnclassifiedDeactivationAndLossInEitherOrder() {
        send(.lost(previous: phones), tv)
        send(.unclassifiedDeactivation, tv)
        send(.changed, phones)
        send(.unclassifiedDeactivation, phones)
        send(.lost(previous: phones), tv)
        send(.changed, phones)
        XCTAssertEqual(commands, [false, true, false, true])
        send(.unclassifiedDeactivation, tv)
        item.cancelResume()
        send(.lost(previous: phones), tv)
        send(.changed, phones)
        XCTAssertEqual(commands.last, false)
    }

    func testOutputChangeAloneNeverGrantsResume() {
        send(.changed, .other(["AirPlay"]))
        send(.changed, phones)
        XCTAssertEqual(commands, [false])
        playing = true
        send(.lost(previous: phones), tv)
        send(.changed, phones, active: false)
        XCTAssertEqual(commands, [false, false])
    }

    func testOverrideAwayFromHeadphonesPausesBothObserversWithoutGrantingReturn() {
        var pauses = 0
        let observer = HeadphonePlayback.Item(route: phones, onPause: { pauses += 1 })
        func deliver(_ event: HeadphonePlayback.Event, _ route: Route) {
            send(event, route)
            observer.receive(event, current: route, active: true) { XCTFail("Unexpected activation"); return false }
        }
        deliver(.cancel, tv) // App-requested deactivation is not a route override.
        deliver(.changed, phones)
        deliver(.override(previous: phones), phones)
        XCTAssertEqual(pauses, 0)
        XCTAssertTrue(commands.isEmpty)
        deliver(.override(previous: nil), tv)
        deliver(.changed, phones)
        XCTAssertEqual(pauses, 1)
        XCTAssertEqual(commands, [false])
        playing = true
        deliver(.changed, .headphones(["B"]))
        XCTAssertEqual(pauses, 2)
        XCTAssertEqual(commands, [false, false])
    }

    func testStillWatchingDoesNotResumeAPreexistingPauseEvenAtEOF() {
        for atEnd in [false, true] {
            let session = FakeSession()
            session.stillWatchingAfter = 1
            session.fake.eofReached = atEnd
            let model = PlayerUIModel(session: session)
            session.fake.pause() // The engine processed route loss before the countdown change.
            model.autoNextPhaseChanged(.countdown(secondsRemaining: 10))
            XCTAssertTrue(model.stillWatchingAsked)
            XCTAssertEqual(session.fake.pauseCount, 1)
            model.handle(.skipBackward(seconds: 10))
            model.autoNextPhaseChanged(.idle)
            session.fake.eofReached = false
            model.endOfFileChanged(false)
            XCTAssertTrue(session.fake.isPaused, "atEnd: \(atEnd)")
            model.handle(.play)
            XCTAssertFalse(session.fake.isPaused)
            model.playerDidDisappear()
        }
    }

    func testManualPauseBeforeAndAfterRemoval() {
        playing = false
        send(.lost(previous: phones), tv)
        send(.changed, phones)
        XCTAssertTrue(commands.isEmpty)
        playing = true
        send(.lost(previous: phones), tv)
        item.cancelResume()
        send(.lost(previous: phones), tv)
        send(.changed, phones)
        XCTAssertEqual(commands, [false])
    }

    func testNoPlayAfterOverrideAnotherRouteOrAppSwitch() {
        for (event, route) in [(HeadphonePlayback.Event.cancel, tv), (.override(previous: tv), tv), (.changed, .headphones(["B"])),
                               (.changed, .other(["AirPlay"])), (.interrupted, tv), (.recommendation(resume: false), tv)] {
            playing = true
            commands = []
            send(.lost(previous: phones), tv)
            send(event, route)
            send(.changed, phones)
            XCTAssertEqual(commands, [false], "\(event) on \(route)")
        }
    }

    func testSystemAlreadyResumedOrItemEndedOrActivationFailed() {
        for state: Bool? in [true, nil, false] {
            playing = true
            commands = []
            send(.lost(previous: phones), tv)
            playing = state
            send(.changed, phones, activates: state != false)
            XCTAssertEqual(commands, [false])
        }
    }

    func testInterruptionRecommendationRequiresItsOwnPauseAndSameOutput() {
        send(.recommendation(resume: true), phones)
        send(.interrupted, phones)
        send(.recommendation(resume: true), phones)
        send(.interrupted, phones)
        send(.recommendation(resume: true), tv)
        XCTAssertEqual(commands, [false, true, false])
    }

    func testPauseOnlyReportsLossAndInterruptionWithoutActivatingOnReturn() {
        var pauses = 0
        let observer = HeadphonePlayback.Item(route: phones, onPause: { pauses += 1 })
        func deliver(_ event: HeadphonePlayback.Event, _ route: Route) {
            observer.receive(event, current: route, active: true) {
                XCTFail("Pause-only observer activated the audio session")
                return true
            }
        }
        deliver(.lost(previous: phones), tv)
        deliver(.changed, phones)
        deliver(.interrupted, phones)
        deliver(.recommendation(resume: true), phones)
        deliver(.unclassifiedDeactivation, phones)
        deliver(.recommendation(resume: true), phones)
        deliver(.changed, tv)
        deliver(.changed, phones)
        XCTAssertEqual(pauses, 4)
    }

    func testRecheckPausesBeforeStartWithoutWaitingForRouteNotification() {
        for replacement in [tv, .other([]), .headphones(["B"])] {
            var pauses = 0
            let observer = HeadphonePlayback.Item(route: phones, onPause: { pauses += 1 })
            observer.receive(.cancel, current: .other([]), active: false) { false }
            observer.recheckRoute(phones)
            XCTAssertEqual(pauses, 0)
            observer.receive(.cancel, current: .other([]), active: false) { false }
            observer.recheckRoute(replacement)
            XCTAssertEqual(pauses, 1)
            observer.receive(.changed, current: replacement, active: true) { false }
            XCTAssertEqual(pauses, 1)
        }
        var pauses = 0
        let observer = HeadphonePlayback.Item(route: tv, onPause: { pauses += 1 })
        observer.receive(.cancel, current: phones, active: false) { false }
        observer.recheckRoute(tv)
        XCTAssertEqual(pauses, 1)

        send(.lost(previous: phones), tv)
        item.recheckRoute(phones)
        XCTAssertEqual(commands, [false])
        send(.changed, phones)
        XCTAssertEqual(commands, [false, true])
    }

    #if os(tvOS)
    private func disconnect() {
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
    }

    func testPauseOnlyExpiresOnReplacementAndStop() {
        let playback = HeadphonePlayback()
        var pauses = 0
        playback.startPauseOnly { XCTFail("Replaced observer received disconnect") }
        playback.startPauseOnly { pauses += 1 }
        disconnect()
        playback.stop()
        disconnect()
        XCTAssertEqual(pauses, 1)
    }

    func testDisconnectDuringScanRevokesResumeOnReleaseAndBack() {
        for back in [false, true] {
            let session = FakeSession()
            let model = PlayerUIModel(session: session)
            model.handle(.scanBegin(direction: 1))
            model.handle(.scrubDelta(seconds: 15))
            XCTAssertTrue(session.fake.isPaused)
            disconnect()
            if back { model.handle(.menu) }
            model.handle(.scanEnd)
            XCTAssertEqual(session.fake.seeks, back ? [] : [115])
            XCTAssertTrue(session.fake.isPaused, back ? "Back resumed on speakers" : "Release resumed on speakers")
            XCTAssertFalse(model.isScrubbing)
            model.handle(.play)
            XCTAssertFalse(session.fake.isPaused)
        }
    }

    func testDisconnectDuringStillWatchingRewindRevokesImmediateAndDeferredResume() async throws {
        for (atEnd, disconnectBeforeIdle) in [(false, true), (true, true), (true, false)] {
            let session = FakeSession()
            session.upNext = PlayerUpNext(title: "Next", shortLabel: "E2", artwork: TVArtwork(url: nil))
            session.stillWatchingAfter = 1
            session.fake.eofReached = atEnd
            let model = PlayerUIModel(session: session)
            model.autoNextPhaseChanged(.countdown(secondsRemaining: 10))
            XCTAssertTrue(model.stillWatchingAsked)
            model.handle(.skipBackward(seconds: 10))
            if disconnectBeforeIdle { disconnect() }
            model.autoNextPhaseChanged(.idle)
            XCTAssertFalse(model.stillWatchingAsked)
            if !disconnectBeforeIdle { disconnect() }
            try await Task.sleep(for: .milliseconds(450))
            XCTAssertEqual(session.fake.seeks, [90])
            if atEnd {
                session.fake.eofReached = false
                model.endOfFileChanged(false)
            }
            XCTAssertTrue(session.fake.isPaused, "atEnd: \(atEnd), disconnectBeforeIdle: \(disconnectBeforeIdle)")
            model.handle(.play)
            XCTAssertFalse(session.fake.isPaused)
        }
    }

    func testOnlyCurrentLoadReceivesDisconnectNotification() {
        let playback = HeadphonePlayback()
        playback.start(isPlaying: { true }, setPlaying: { _ in XCTFail("Replaced item received disconnect") })
        playback.start(isPlaying: { true }, setPlaying: { self.commands.append($0) })
        disconnect()
        playback.stop()
        disconnect()
        XCTAssertEqual(commands, [false])
    }
    #endif
}
