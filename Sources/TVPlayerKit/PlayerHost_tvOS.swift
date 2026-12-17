#if os(tvOS)
import AVFoundation
import AVKit
import SwiftUI
import TVUIKit
import UIKit

/// Hosts the engine's video surface and the SwiftUI overlay in one UIKit controller that sees every
/// remote press. Presses from focused SwiftUI controls bubble up the responder chain to this controller,
/// so Back and Play/Pause behave the same in every state, and Back can never fall through to the
/// full-screen cover and close the player by accident.
public struct PlayerHostView<Overlay: View>: UIViewControllerRepresentable {
    let engine: any PlayerEngine
    let focusDomain: PlayerFocusDomain
    /// The playing video's frame rate and dynamic range, applied when tvOS "Match Content" is on.
    let displayCriteria: AVDisplayCriteria?
    /// False hands the TV's display mode back while it stays false.
    let holdsDisplayMode: Bool
    /// Reports whether the host owns the press, given the current mode. Read at press time.
    let hostOwnsDirectionalPresses: () -> Bool
    /// True while the bar's timeline has focus: Left and Right there are told apart as a click
    /// (`onTimelineStep`) or a hold (a scan) at the press itself, as they are with the bar hidden.
    let timelineOwnsArrows: () -> Bool
    let onTimelineStep: (Bool) -> Void
    let onCommand: (RemoteCommand) -> Void
    let onActivity: () -> Void
    let overlay: Overlay

    public init(
        engine: any PlayerEngine,
        focusDomain: PlayerFocusDomain,
        displayCriteria: AVDisplayCriteria?,
        holdsDisplayMode: Bool = true,
        hostOwnsDirectionalPresses: @escaping () -> Bool,
        timelineOwnsArrows: @escaping () -> Bool = { false },
        onTimelineStep: @escaping (Bool) -> Void = { _ in },
        onCommand: @escaping (RemoteCommand) -> Void,
        onActivity: @escaping () -> Void,
        overlay: Overlay
    ) {
        self.timelineOwnsArrows = timelineOwnsArrows
        self.onTimelineStep = onTimelineStep
        self.engine = engine
        self.focusDomain = focusDomain
        self.displayCriteria = displayCriteria
        self.holdsDisplayMode = holdsDisplayMode
        self.hostOwnsDirectionalPresses = hostOwnsDirectionalPresses
        self.onCommand = onCommand
        self.onActivity = onActivity
        self.overlay = overlay
    }

    public func makeUIViewController(context: Context) -> PlayerHostViewController {
        // The overlay is the root of its own hosting controller, which inherits nothing: hand it the
        // kit's own keys and whatever the app forwards through `\.playerOverlayEnvironment`, once. Never
        // a frozen copy of the whole environment: it carries focus-system values tied to the graph that
        // made it, and a root built from one has nothing focusable. The root is never replaced
        // afterwards: the overlay follows the model by observation, and swapping the root on every
        // update (each playback tick) re-ran default focus and pulled focus off the buttons.
        let env = context.environment
        let root = overlay
            .environment(\.tvArtwork, env.tvArtwork)
            .environment(\.tvAccent, env.tvAccent)
            .environment(\.colorScheme, env.colorScheme)
            .environment(\.locale, env.locale)
        let forwarded = env.playerOverlayEnvironment?.apply(AnyView(root)) ?? AnyView(root)
        let vc = PlayerHostViewController(surface: engine.makeVideoSurface(), overlay: forwarded)
        vc.hostOwnsDirectionalPresses = hostOwnsDirectionalPresses
        vc.timelineOwnsArrows = timelineOwnsArrows
        vc.onTimelineStep = onTimelineStep
        vc.onCommand = onCommand
        vc.onActivity = onActivity
        vc.setFocusDomain(focusDomain)
        vc.setDisplayCriteria(displayCriteria)
        vc.setHoldsDisplayMode(holdsDisplayMode)
        return vc
    }

    public func updateUIViewController(_ vc: PlayerHostViewController, context: Context) {
        vc.hostOwnsDirectionalPresses = hostOwnsDirectionalPresses
        vc.timelineOwnsArrows = timelineOwnsArrows
        vc.onTimelineStep = onTimelineStep
        vc.onCommand = onCommand
        vc.onActivity = onActivity
        vc.setFocusDomain(focusDomain)
        vc.setDisplayCriteria(displayCriteria)
        vc.setHoldsDisplayMode(holdsDisplayMode)
    }
}

@MainActor
public final class PlayerHostViewController: UIViewController {
    var hostOwnsDirectionalPresses: () -> Bool = { true }
    var timelineOwnsArrows: () -> Bool = { false }
    var onTimelineStep: (Bool) -> Void = { _ in }
    /// Left and Right on the focused timeline. The focus engine ends those presses for the host at once,
    /// so recognizers tell a click from a hold: the click fires on a short release, only once the hold
    /// has failed, so a hold never starts with a seek it can't take back.
    private var timelineRecognizers: [UIGestureRecognizer] = []
    var onCommand: ((RemoteCommand) -> Void)?
    var onActivity: (() -> Void)?

    private let surface: UIView
    private let hosting: UIHostingController<AnyView>
    private let catcher = FocusCatcherView()
    private var focusDomain: PlayerFocusDomain = .host
    private var displayCriteria: AVDisplayCriteria?
    private var holdsDisplayMode = true

    private var holdTasks: [UIPress.PressType: Task<Void, Never>] = [:]
    private var didFireHold: Set<UIPress.PressType> = []
    private var trackedPresses: Set<UIPress.PressType> = []

    init(surface: UIView, overlay: AnyView) {
        self.surface = surface
        self.hosting = UIHostingController(rootView: overlay)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        // Lets UI tests (and accessibility tools) tell that the player is on screen even when no control is.
        catcher.accessibilityIdentifier = "player.video"

        for child in [surface, catcher] {
            child.frame = view.bounds
            child.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(child)
        }

        addChild(hosting)
        hosting.view.backgroundColor = .clear
        hosting.view.frame = view.bounds
        hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hosting.view)
        hosting.didMove(toParent: self)

        // A gesture recognizer on this view wins over the presentation's own Menu handling, so Back is
        // always routed through the player first (hide HUD, close panel, cancel scrub, then exit).
        let menu = UITapGestureRecognizer(target: self, action: #selector(handleMenuTap))
        menu.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
        view.addGestureRecognizer(menu)

        for type in [UIPress.PressType.leftArrow, .rightArrow] {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleTimelineHold(_:)))
            hold.allowedPressTypes = [NSNumber(value: type.rawValue)]
            hold.minimumPressDuration = 0.5
            hold.cancelsTouchesInView = false
            hold.delegate = self
            view.addGestureRecognizer(hold)
            let click = UITapGestureRecognizer(target: self, action: #selector(handleTimelineClick(_:)))
            click.allowedPressTypes = [NSNumber(value: type.rawValue)]
            click.cancelsTouchesInView = false
            click.require(toFail: hold)
            click.delegate = self
            view.addGestureRecognizer(click)
            // Arrow presses only: a touchpad tap or rest arrives as a touch with no direction, and may
            // be over another control.
            hold.allowedTouchTypes = []
            click.allowedTouchTypes = []
            timelineRecognizers += [hold, click]
        }
    }

    @objc private func handleTimelineClick(_ click: UITapGestureRecognizer) {
        guard click.state == .ended else { return }
        onActivity?()
        onTimelineStep(click.allowedPressTypes.contains(NSNumber(value: UIPress.PressType.rightArrow.rawValue)))
    }

    @objc private func handleTimelineHold(_ hold: UILongPressGestureRecognizer) {
        let right = hold.allowedPressTypes.contains(NSNumber(value: UIPress.PressType.rightArrow.rawValue))
        switch hold.state {
        case .began:
            onActivity?()
            onCommand?(.scanBegin(direction: right ? 1 : -1))
        case .ended:
            onCommand?(.scanEnd)
        case .cancelled, .failed:
            onCommand?(.scanCancel)
        default:
            break
        }
    }

    public override var preferredFocusEnvironments: [UIFocusEnvironment] {
        focusDomain == .overlay ? [hosting.view, catcher] : [catcher]
    }

    func setFocusDomain(_ domain: PlayerFocusDomain) {
        let changed = domain != focusDomain
        focusDomain = domain
        catcher.isFocusable = domain == .host
        guard changed || !isFocusInExpectedDomain else { return }
        requestFocusUpdate()
        // SwiftUI may add the newly visible controls a frame later; ask again once they exist.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, !self.isFocusInExpectedDomain else { return }
            self.requestFocusUpdate()
        }
    }

    private var isFocusInExpectedDomain: Bool {
        guard isViewLoaded, let window = view.window,
              let focused = UIFocusSystem.focusSystem(for: window)?.focusedItem as? UIView else {
            return false
        }
        switch focusDomain {
        case .host: return focused === catcher
        case .overlay: return focused !== catcher && focused.isDescendant(of: hosting.view)
        }
    }

    private func requestFocusUpdate() {
        guard isViewLoaded, view.window != nil else { return }
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        requestFocusUpdate()
        applyDisplayCriteria()
    }

    /// Ask the TV to switch to the video's refresh rate and dynamic range. tvOS only honours this when
    /// the viewer enabled Match Content in Settings. The criteria stay in place between episodes (a nil
    /// value while the next one loads is ignored) so the screen doesn't blank twice per transition.
    func setDisplayCriteria(_ criteria: AVDisplayCriteria?) {
        guard let criteria, criteria !== displayCriteria else { return }
        displayCriteria = criteria
        applyDisplayCriteria()
    }

    /// False hands the display mode back (SDR, the menu's refresh rate) until it is true again.
    func setHoldsDisplayMode(_ holds: Bool) {
        guard holds != holdsDisplayMode else { return }
        holdsDisplayMode = holds
        if holds {
            applyDisplayCriteria()
        } else {
            resetDisplayCriteria()
            // Forget the released video's mode: the next start (a retry, another source) asks again
            // instead of switching the TV back to what failed.
            displayCriteria = nil
        }
    }

    private func applyDisplayCriteria() {
        guard holdsDisplayMode, isViewLoaded, let manager = Self.displayManager(for: view.window), let displayCriteria,
              manager.isDisplayCriteriaMatchingEnabled else { return }
        manager.preferredDisplayCriteria = displayCriteria
    }

    private func resetDisplayCriteria() {
        guard isViewLoaded, let manager = Self.displayManager(for: view.window), displayCriteria != nil else { return }
        manager.preferredDisplayCriteria = nil
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        resetDisplayCriteria()
        for (_, task) in holdTasks { task.cancel() }
        holdTasks.removeAll()
    }

    @objc private func handleMenuTap() {
        onActivity?()
        onCommand?(.menu)
    }

    private func hostOwns(_ type: UIPress.PressType) -> Bool {
        switch type {
        case .pageUp, .pageDown, .tvRemoteOneTwoThree, .tvRemoteFourColors, .playPause:
            return true
        case .leftArrow, .rightArrow, .upArrow, .downArrow, .select:
            return focusDomain == .host && hostOwnsDirectionalPresses()
        default:
            return false
        }
    }

    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        onActivity?()
        var unhandled: Set<UIPress> = []

        for press in presses {
            if let key = press.key, handleKeyboard(key) { continue }

            guard hostOwns(press.type) else {
                unhandled.insert(press)
                continue
            }
            trackedPresses.insert(press.type)
            didFireHold.remove(press.type)

            switch press.type {
            case .leftArrow, .rightArrow:
                let type = press.type
                let direction = type == .rightArrow ? 1 : -1
                holdTasks[type]?.cancel()
                holdTasks[type] = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(500))
                    guard let self, !Task.isCancelled else { return }
                    self.didFireHold.insert(type)
                    self.onCommand?(.scanBegin(direction: direction))
                }
            case .pageUp:
                onCommand?(.channelUp)
            case .pageDown:
                onCommand?(.channelDown)
            case .tvRemoteOneTwoThree:
                onCommand?(.openEpisodeNumberPad)
            case .tvRemoteFourColors:
                onCommand?(.openColorQuickSheet)
            case .playPause:
                onCommand?(.playPause)
            case .select:
                onCommand?(.select)
            case .upArrow:
                onCommand?(.showHUD)
            case .downArrow:
                onCommand?(.openEpisodes)
            default:
                unhandled.insert(press)
            }
        }

        if !unhandled.isEmpty {
            super.pressesBegan(unhandled, with: event)
        }
    }

    public override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled: Set<UIPress> = []

        for press in presses {
            holdTasks[press.type]?.cancel()
            holdTasks.removeValue(forKey: press.type)

            // Only finish presses this controller started handling, even if the mode changed mid-press.
            guard trackedPresses.remove(press.type) != nil else {
                unhandled.insert(press)
                continue
            }

            switch press.type {
            case .leftArrow, .rightArrow:
                if didFireHold.remove(press.type) != nil {
                    onCommand?(.scanEnd)
                } else if press.type == .leftArrow {
                    onCommand?(.skipBackward(seconds: 10))
                } else {
                    onCommand?(.skipForward(seconds: 10))
                }
            default:
                break
            }
        }

        if !unhandled.isEmpty {
            super.pressesEnded(unhandled, with: event)
        }
    }

    public override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled: Set<UIPress> = []
        for press in presses {
            holdTasks[press.type]?.cancel()
            holdTasks.removeValue(forKey: press.type)
            if trackedPresses.remove(press.type) != nil {
                if didFireHold.remove(press.type) != nil {
                    onCommand?(.scanCancel)
                }
            } else {
                unhandled.insert(press)
            }
        }
        if !unhandled.isEmpty {
            super.pressesCancelled(unhandled, with: event)
        }
    }

    /// Bluetooth keyboard shortcuts (Space is required by the HIG for video apps).
    private func handleKeyboard(_ key: UIKey) -> Bool {
        switch key.keyCode {
        case .keyboardSpacebar:
            onCommand?(.playPause); return true
        case .keyboardN:
            onCommand?(.nextEpisode); return true
        case .keyboardS:
            onCommand?(.cycleSubtitles); return true
        case .keyboardA:
            onCommand?(.cycleAudio); return true
        default:
            return false
        }
    }

    /// `avDisplayManager` comes from an AVKit category on `UIWindow`. If AVKit were ever missing from the
    /// binary the property would raise "unrecognized selector", so it is only touched when the window
    /// answers to it. Apps must link AVKit as needed (`-Wl,-needed_framework,AVKit`).
    private static func displayManager(for window: UIWindow?) -> AVDisplayManager? {
        guard let window, window.responds(to: NSSelectorFromString("avDisplayManager")) else { return nil }
        return window.avDisplayManager
    }

    /// The button's name, for remote input testers and logs.
    public static func describe(_ type: UIPress.PressType) -> String {
        switch type {
        case .upArrow: return "Up"
        case .downArrow: return "Down"
        case .leftArrow: return "Left"
        case .rightArrow: return "Right"
        case .select: return "Select"
        case .menu: return "Back"
        case .playPause: return "Play/Pause"
        case .pageUp: return "Channel Up"
        case .pageDown: return "Channel Down"
        case .tvRemoteOneTwoThree: return "123"
        case .tvRemoteFourColors: return "Colour Keys"
        @unknown default: return "Unknown (\(type.rawValue))"
        }
    }
}

/// Invisible full-screen focus target. While it holds focus, swipes cannot wander into hidden controls
/// and every press reaches `PlayerHostViewController` through the responder chain.
public final class FocusCatcherView: UIView {
    public var isFocusable = true {
        didSet {
            if oldValue != isFocusable { setNeedsFocusUpdate() }
        }
    }

    public override var canBecomeFocused: Bool { isFocusable }
}

extension PlayerHostViewController: UIGestureRecognizerDelegate {
    /// The timeline's recognizers take a press only if the timeline has focus when it goes down, and
    /// the host's own hold timer only presses that go down with the bar hidden: each press has one owner
    /// for its whole length, whatever focus does meanwhile.
    public func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
        guard timelineRecognizers.contains(recognizer) else { return true }
        return focusDomain == .overlay && timelineOwnsArrows()
    }

    public func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !timelineRecognizers.contains(recognizer)
    }

    public func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
#endif
