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
        for (event, route) in [(HeadphonePlayback.Event.cancel, tv), (.changed, .headphones(["B"])),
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

    #if os(tvOS)
    func testOnlyCurrentLoadReceivesDisconnectNotification() {
        let playback = HeadphonePlayback()
        func disconnect() {
            NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(),
                userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
        }
        playback.start(isPlaying: { true }, setPlaying: { _ in XCTFail("Replaced item received disconnect") })
        playback.start(isPlaying: { true }, setPlaying: { self.commands.append($0) })
        disconnect()
        playback.stop()
        disconnect()
        XCTAssertEqual(commands, [false])
    }
    #endif
}
