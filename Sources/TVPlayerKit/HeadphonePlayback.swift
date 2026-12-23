import Foundation
#if os(tvOS)
import AVFAudio
import UIKit
#endif

/// One per engine. Each load gets its own observers, so a queued event from a previous
/// item cannot control the new one. macOS leaves audio routing to the system.
@MainActor
public final class HeadphonePlayback {
    private var item: Item?

    public init() {}

    /// Supply playback intent (including buffering), not the instantaneous output rate:
    /// AVPlayer may already have stopped its clock by the time a disconnect arrives.
    /// Return nil for an ended, failed or otherwise inactive item. Capture the engine weakly.
    public func start(isPlaying: @escaping @MainActor () -> Bool?, setPlaying: @escaping @MainActor (Bool) -> Void) {
        #if os(tvOS)
        stop()
        let session = AVAudioSession.sharedInstance()
        let current = Item(route: Route(session.currentRoute), isPlaying: isPlaying, setPlaying: setPlaying)
        item = current
        current.observe(session)
        // Have the system cut audio at disconnect, before a main-thread pause can run.
        try? session.setPrefersInterruptionOnRouteDisconnect(true)
        #endif
    }

    /// Replace the current observer while playback is temporarily paused or between loads.
    /// Report losses and interruptions without configuring, activating or resuming audio.
    public func startPauseOnly(onPause: @escaping @MainActor () -> Void) {
        #if os(tvOS)
        stop()
        let session = AVAudioSession.sharedInstance()
        let current = Item(route: Route(session.currentRoute), onPause: onPause)
        item = current
        current.observe(session)
        #endif
    }

    /// After activation, check for a route change whose notification may still be queued.
    /// Only a pause-only observer can call its handler here, before this method returns.
    public func recheckRoute() {
        #if os(tvOS)
        item?.recheckRoute(Route(AVAudioSession.sharedInstance().currentRoute))
        #endif
    }

    /// Explicit transport commands supersede our pause, even a second Pause.
    public func cancelResume() { item?.cancelResume() }

    public func stop() { item = nil }

    enum Route: Equatable, Sendable {
        case headphones(Set<String>)
        case other(Set<String>)
    }

    enum Event: Sendable {
        case lost(previous: Route?)
        case override(previous: Route?)
        case changed
        case unclassifiedDeactivation
        case interrupted
        case recommendation(resume: Bool)
        case cancel
    }

    @MainActor
    final class Item {
        private enum Pause {
            case headphones(Route)
            case interruption(Route)
            case unclassified(Route)
            case unidentifiedDisconnect
        }

        private var pending: Pause?
        private var route: Route
        private let isPlaying: () -> Bool?
        private let setPlaying: (Bool) -> Void
        private let allowsResume: Bool
        #if os(tvOS)
        private var observers: [NSObjectProtocol] = []
        isolated deinit {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
        }
        #endif

        init(route: Route, isPlaying: @escaping () -> Bool?, setPlaying: @escaping (Bool) -> Void) {
            self.route = route
            self.isPlaying = isPlaying
            self.setPlaying = setPlaying
            allowsResume = true
        }

        init(route: Route, onPause: @escaping () -> Void) {
            self.route = route
            // Observe the intent to play, even with no running engine. Never own its return.
            isPlaying = { true }
            setPlaying = { if !$0 { onPause() } }
            allowsResume = false
        }

        func cancelResume() { pending = nil }

        func recheckRoute(_ current: Route) {
            guard !allowsResume else { return }
            receive(.changed, current: current, active: false) { false }
        }

        func receive(_ event: Event, current: Route, active: Bool, activate: () -> Bool) {
            let last = route
            guard let playing = isPlaying() else { return cancelResume() }
            let canResume = active && allowsResume
            if !canResume { cancelResume() }

            switch event {
            case .cancel:
                // Deactivation may temporarily hide the outputs. Compare the last known
                // headphones with the actual route when the host activates again.
                cancelResume()
                if !allowsResume, case .headphones = last { return }
                route = current
            case .override(let previous):
                // An explicit output change can remove headphones, but never grants a return.
                route = current
                cancelResume()
                guard playing else { return }
                if case .headphones = last, last != current { setPlaying(false) }
                else if case .headphones = previous, previous != current { setPlaying(false) }
            case .lost(let previous):
                route = current
                let old = previous ?? last
                if playing { setPlaying(false) }
                guard canResume else { return }
                // The route and interruption notifications can arrive in either order.
                // Only the first pause owns resumption; a later previousRoute may identify it.
                if playing { pending = .unidentifiedDisconnect }
                switch pending {
                case .unidentifiedDisconnect, .unclassified:
                    if case .headphones = old { pending = .headphones(old) }
                    else { pending = .unidentifiedDisconnect }
                default: break
                }
            case .changed:
                guard last != current else { return }
                // An empty output mid-reconnect is not a new destination. Keep the
                // settled fallback so a different speaker still cancels the return.
                if case .headphones = pending, case .other = last, current == .other([]) { return }
                route = current
                if case .headphones = last, playing {
                    // A new output can also mean the viewer selected it. Pause for privacy,
                    // but require a disconnect signal before granting a return.
                    setPlaying(false)
                    if canResume { pending = .unidentifiedDisconnect }
                } else if case .unclassified = pending, case .headphones = last, case .other = current {
                    pending = .unidentifiedDisconnect
                } else if case .headphones(let expected) = pending {
                    if current == expected {
                        resume(ifPaused: !playing, activate: activate)
                    } else if case .other = current, last == expected || last == .other([]) {
                        // Disconnect may be reported before the fallback route settles.
                        return
                    } else {
                        cancelResume()
                    }
                } else {
                    cancelResume()
                }
            case .unclassifiedDeactivation:
                // System deactivation can arrive without an interruption context before
                // or after oldDeviceUnavailable. Never erase a pause we already own.
                if playing {
                    setPlaying(false)
                    if canResume { pending = .unclassified(last) }
                }
            case .interrupted:
                cancelResume()
                if playing {
                    setPlaying(false)
                    if canResume { pending = .interruption(last) }
                }
            case .recommendation(let resume):
                // A recommendation alone is never permission to play on the fallback output.
                guard resume else { return cancelResume() }
                switch pending {
                case .interruption(let original), .unclassified(let original):
                    guard original == current, current != .other([]) else { return cancelResume() }
                    self.resume(ifPaused: !playing, activate: activate)
                default: break
                }
            }
        }

        private func resume(ifPaused paused: Bool, activate: () -> Bool) {
            cancelResume()
            guard paused, activate(), isPlaying() == false else { return }
            setPlaying(true)
        }
    }
}

#if os(tvOS)
private extension HeadphonePlayback.Route {
    init(_ route: AVAudioSessionRouteDescription) {
        let outputs = route.outputs
        let ids = Set(outputs.map(\.uid))
        let personal: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
        self = !ids.isEmpty && !ids.contains("") && outputs.allSatisfy { personal.contains($0.portType) }
            ? .headphones(ids) : .other(ids)
    }
}

private extension HeadphonePlayback.Item {
    func observe(_ session: AVAudioSession) {
        func listen(_ name: Notification.Name, _ decode: @escaping @Sendable (Notification) -> HeadphonePlayback.Event?) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let event = decode(note) else { return }
                MainActor.assumeIsolated {
                    let current = HeadphonePlayback.Route(session.currentRoute)
                    self?.receive(event, current: current, active: UIApplication.shared.applicationState == .active) {
                        do { try session.setActive(true) } catch { return false }
                        return UIApplication.shared.applicationState == .active && HeadphonePlayback.Route(session.currentRoute) == current
                    }
                }
            })
        }

        listen(AVAudioSession.routeChangeNotification) { note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            switch raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:)) {
            case .oldDeviceUnavailable: return .lost(previous: previous.map(HeadphonePlayback.Route.init))
            case .override: return .override(previous: previous.map(HeadphonePlayback.Route.init))
            case .wakeFromSleep: return .cancel
            default: return .changed
            }
        }
        listen(AVAudioSession.didBecomeInactiveNotification) { note in
            guard let context = note.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext,
                  context.source == .system else { return .cancel }
            guard let reason = context.interruptionContext?.reason else { return .unclassifiedDeactivation }
            return reason == .routeDisconnected ? .lost(previous: nil) : .interrupted
        }
        listen(AVAudioSession.resumptionRecommendationNotification) { note in
            let context = note.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext
            return .recommendation(resume: context?.recommendation == .shouldResume)
        }
        listen(UIApplication.willResignActiveNotification) { _ in .cancel }
        listen(AVAudioSession.mediaServicesWereResetNotification) { _ in .cancel }
    }
}
#endif
