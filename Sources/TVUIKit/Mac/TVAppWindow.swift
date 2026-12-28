#if os(macOS)
import AppKit
import notify
import Observation
import SwiftUI

/// The app's one window: borderless, square cornered and as large as the display it is on, with remote
/// input, tvOS's default text style, and the layer covers and menus draw on.
///
/// Open it from `applicationDidFinishLaunching`. A launcher can wait for the Darwin notification
/// `<bundle id>.ready`, posted once the window fills the display, and post `<bundle id>.quit` to end the app.
@MainActor
public final class TVAppWindow: NSObject {
    /// `.active` while the app is in front, `.background` once it isn't. Also in `\.scenePhase`.
    public static var onPhaseChange: ((ScenePhase) -> Void)?

    private static var shared: TVAppWindow?
    private let window: Window
    private let state = PhaseState()
    private var postedReady = false
    private static var bundleID: String { Bundle.main.bundleIdentifier ?? "" }

    @Observable
    final class PhaseState { var phase = ScenePhase.active }

    /// Borderless windows don't take keys by default, and a titled one gets round corners on macOS 26 even
    /// when it fills the screen.
    private final class Window: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
        // Always key: SwiftUI reports no focus in a window that isn't, though it still moves it.
        override var isKeyWindow: Bool { true }
        override func resignKey() {}
    }

    private struct Root<Content: View>: View {
        let state: PhaseState
        let content: Content

        var body: some View {
            SystemFocusHost(content: TVPresentationHost { content })
                .environment(\.scenePhase, state.phase)
                .font(.tv(.body))
                .lineHeight(TVStyle.lineHeight)
                .labelStyle(TVLabelStyle())
                .progressViewStyle(TVProgressStyle())
                .scrollIndicators(.never)
                .preferredColorScheme(.dark)
        }
    }

    /// - Parameter quitDeadline: Seconds a launcher's quit may take before the app is ended, even if its
    ///   main thread is stuck.
    public static func open<Content: View>(quitDeadline: TimeInterval = 5, @ViewBuilder content: () -> Content) {
        guard shared == nil else { return }
        // macOS thickens text; tvOS doesn't. Core Graphics doesn't see registered defaults.
        UserDefaults.standard.set(0, forKey: "AppleFontSmoothing")
        // After a crash, macOS would ask whether to reopen the windows, in an alert a remote can't answer.
        UserDefaults.standard.set(true, forKey: "ApplePersistenceIgnoreState")
        shared = TVAppWindow(content())
        registerQuit(bundleID + ".quit", deadline: quitDeadline)
        TVRemoteInput.start()
    }

    /// Closes every cover, sheet, dialog and menu. They draw over all pages, so call this before opening
    /// the page a launcher's link asks for.
    public static func dismissPresentations() { TVPresenter.shared.dismissAll() }

    /// Back at the app's root: quits, so the launcher underneath shows.
    public static func leaveApp() {
        // From the run loop, not the main queue: an app that finishes its work before quitting waits inside
        // `terminate`, and the main queue runs nothing until this returns.
        RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
    }

    private init<Content: View>(_ content: Content) {
        let frame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1920, height: 1080)
        window = Window(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        let root = NSHostingView(rootView: Root(state: state, content: content))
        root.sizingOptions = []
        root.autoresizingMask = [.width, .height]
        // The display sets the size: as the content view itself, a hosting view widens the window to its
        // pages' least size.
        window.contentView = NSView(frame: frame)
        root.frame = window.contentLayoutRect
        window.contentView?.addSubview(root)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.hasShadow = false
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenNone]

        observe([NSWindow.didChangeScreenNotification, NSWindow.didMoveNotification,
                 NSApplication.didChangeScreenParametersNotification]) { $0.fit() }
        observe([NSApplication.didBecomeActiveNotification]) {
            $0.becomeActive()
            $0.setPhase(.active)
        }
        observe([NSApplication.didResignActiveNotification, NSApplication.didHideNotification]) { $0.setPhase(.background) }
        becomeActive()
        fit()
        NSApp.activate()
    }

    private func observe(_ names: [Notification.Name], _ handle: @escaping @MainActor (TVAppWindow) -> Void) {
        for name in names {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { handle(self) } }
            }
        }
    }

    private func becomeActive() {
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableAppleMenu, .disableHideApplication]
        NSCursor.setHiddenUntilMouseMoves(true)
        window.makeKeyAndOrderFront(nil)
    }

    private func setPhase(_ phase: ScenePhase) {
        guard state.phase != phase else { return }
        state.phase = phase
        Self.onPhaseChange?(phase)
    }

    /// Fills whichever display the window is on: a launcher moves it to its own.
    private func fit() {
        guard let frame = (window.screen ?? NSScreen.main)?.frame else { return }
        if window.frame != frame { window.setFrame(frame, display: true) }
        if window.frame == frame, !postedReady {
            postedReady = true
            notify_post(Self.bundleID + ".ready")
        }
    }

    /// Off the main queue, so the launcher's Home works even while the main queue is stuck.
    nonisolated private static func registerQuit(_ name: String, deadline: TimeInterval) {
        var token: Int32 = 0
        notify_register_dispatch(name, &token, .global()) { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { leaveApp() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + deadline) { exit(0) }
        }
    }
}

/// tvOS's label: more room between the icon and the title.
private struct TVLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 20) {
            configuration.icon
            configuration.title
        }
    }
}

/// tvOS's spinner, 40 pt with its caption underneath, and its thin white bar.
private struct TVProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 14) {
            if let fraction = configuration.fractionCompleted {
                Capsule().fill(.black.opacity(0.5))
                    .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.85)).scaleEffect(x: fraction, anchor: .leading) }
                    .clipShape(Capsule())
                    .frame(height: 10)
            } else {
                Spinner()
            }
            configuration.label.foregroundStyle(.secondary)
        }
    }

    private struct Spinner: View {
        var body: some View {
            TimelineView(.periodic(from: .now, by: 0.125)) { time in
                let step = Int(time.date.timeIntervalSinceReferenceDate * 8) % 8
                ZStack {
                    ForEach(0..<8, id: \.self) { spoke in
                        Capsule()
                            .fill(.white.opacity(0.6 - 0.055 * Double((step - spoke + 8) % 8)))
                            .frame(width: 5, height: 13)
                            .offset(y: -13.5)
                            .rotationEffect(.degrees(Double(spoke) * 45))
                    }
                }
                .frame(width: 40, height: 40)
            }
        }
    }
}
#endif
