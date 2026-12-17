import SwiftUI
import TVUIKit

/// What an app's own player host needs to show the player (the Mac, where each app has its own
/// remote handling). tvOS uses the package's `PlayerHostView` unless an app sets `\.playerHost`.
public struct PlayerHostConfiguration {
    public let engine: any PlayerEngine
    public let focusDomain: PlayerFocusDomain
    /// Whether the host owns arrows and Select right now. Read at press time.
    public let hostOwnsDirectionalPresses: @MainActor () -> Bool
    public let onCommand: @MainActor (RemoteCommand) -> Void
    public let onActivity: @MainActor () -> Void
    public let overlay: AnyView
}

/// An app's own player host, for the Mac.
public struct PlayerHostProvider: Equatable, Sendable {
    let id: String
    let make: @MainActor (PlayerHostConfiguration) -> AnyView

    public init(id: String, make: @escaping @MainActor (PlayerHostConfiguration) -> AnyView) {
        self.id = id
        self.make = make
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

extension EnvironmentValues {
    @Entry public var playerHost: PlayerHostProvider? = nil
    /// What the app's panels and overlay need from its environment (its observable state, its own keys)
    /// on tvOS, where the controls live in a separate hosting controller. The kit forwards only its own
    /// keys there by itself.
    @Entry public var playerOverlayEnvironment: PlayerOverlayEnvironment? = nil
}

/// Applies the app's environment to the player's controls, such as `{ $0.environment(appState) }`.
public struct PlayerOverlayEnvironment {
    let apply: @MainActor (AnyView) -> AnyView

    public init<V: View>(_ apply: @escaping @MainActor (AnyView) -> V) {
        self.apply = { AnyView(apply($0)) }
    }
}

/// The full-screen player: the engine's video under the shared controls, with every remote press going
/// through `PlayerUIModel`. The app supplies its panels (episodes, sources, its own) and, optionally,
/// an overlay of its own above the video and below the controls, such as captions it draws itself.
public struct PlayerScreen<Panel: View, Overlay: View>: View {
    let session: any PlayerSession
    let panel: (PlayerPanel, PlayerUIModel) -> Panel
    let appOverlay: (PlayerUIModel) -> Overlay

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.playerHost) private var customHost
    @State private var model: PlayerUIModel?

    public init(
        session: any PlayerSession,
        @ViewBuilder panel: @escaping (PlayerPanel, PlayerUIModel) -> Panel,
        @ViewBuilder overlay: @escaping (PlayerUIModel) -> Overlay
    ) {
        self.session = session
        self.panel = panel
        self.appOverlay = overlay
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model {
                // A new video surface gets a new host bound to it; the model (and with it the focus,
                // panels and the Still Watching count) carries on, so an app swapping engines
                // mid-session needs no .id of its own around PlayerScreen.
                host(model)
                    .id(session.videoSurfaceID)
                    .ignoresSafeArea()
                    .modifier(PlayerEvents(model: model, session: session, scenePhase: scenePhase))
            }
        }
        .onAppear {
            let created = PlayerUIModel(session: session)
            model = created
            created.playerDidAppear()
        }
        .onDisappear {
            model?.playerDidDisappear()
        }
    }

    @ViewBuilder
    private func host(_ model: PlayerUIModel) -> some View {
        let overlay = PlayerOverlay(model: model, panel: panel, appOverlay: appOverlay)
        if let customHost {
            customHost.make(PlayerHostConfiguration(
                engine: session.engine,
                focusDomain: model.focusDomain,
                hostOwnsDirectionalPresses: { model.focusDomain == .host },
                onCommand: { model.handle($0) },
                onActivity: { model.noteActivity() },
                overlay: AnyView(overlay)
            ))
        } else {
            #if os(tvOS)
            PlayerHostView(
                engine: session.engine,
                focusDomain: model.focusDomain,
                displayCriteria: session.engine.preferredDisplayCriteria,
                holdsDisplayMode: session.holdsDisplayMode && !(session.releasesDisplayModeOnError && model.mode == .error),
                hostOwnsDirectionalPresses: { model.focusDomain == .host },
                timelineOwnsArrows: { model.timelineHasFocus && model.focusDomain == .overlay && model.activePanel == nil },
                onTimelineStep: { model.scrubberMoved(forward: $0) },
                onCommand: { model.handle($0) },
                onActivity: { model.noteActivity() },
                overlay: overlay
            )
            #else
            ZStack {
                PlayerSurface(engine: session.engine)
                overlay
            }
            #endif
        }
    }
}

public extension PlayerScreen where Overlay == EmptyView {
    init(session: any PlayerSession, @ViewBuilder panel: @escaping (PlayerPanel, PlayerUIModel) -> Panel) {
        self.init(session: session, panel: panel, overlay: { _ in EmptyView() })
    }
}

/// Keeps the model told of everything that changes what is on screen.
private struct PlayerEvents: ViewModifier {
    let model: PlayerUIModel
    let session: any PlayerSession
    let scenePhase: ScenePhase
    @State private var leftApp = false

    func body(content: Content) -> some View {
        let engine = session.engine
        content
            .onChange(of: engine.isPaused) { _, paused in
                model.pausedStateChanged(paused)
            }
            // Back from the background the player waits paused, also when its stream finished loading
            // meanwhile and so never changed from playing: say so, not a still frame.
            .onChange(of: scenePhase) { _, phase in
                if phase == .background, !leftApp {
                    leftApp = true
                    model.appWillLeave()
                    session.appActiveChanged(false)
                } else if phase == .active, leftApp {
                    leftApp = false
                    model.appDidReturn()
                    session.appActiveChanged(true)
                }
                guard phase == .active else { return }
                if engine.isPaused {
                    model.pausedStateChanged(true)
                    // Subtitles moved for the controls while away weren't drawn there yet.
                    engine.redrawSubtitles()
                }
            }
            .onChange(of: session.playingItemID) { _, _ in
                model.activeItemChanged()
            }
            .onChange(of: session.autoNextPhase) { _, phase in
                model.autoNextPhaseChanged(phase)
            }
            .onChange(of: model.activeSkipInterval, initial: true) { _, _ in
                model.skipIntervalChanged()
            }
            .onChange(of: session.skipMode) { _, _ in
                model.skipIntervalChanged()
            }
            .onChange(of: model.isUpNextVisible) { _, visible in
                model.upNextVisibilityChanged(visible)
            }
            .onChange(of: engine.eofReached) { _, reachedEnd in
                model.endOfFileChanged(reachedEnd)
            }
            .onChange(of: model.keepsScreenAwake, initial: true) { _, awake in
                session.setKeepAwake(awake)
            }
            .onChange(of: model.mode) { old, new in
                model.waitingChanged()
                // A segment that arrived while loading or under a panel is skipped once the player can.
                model.skipIntervalChanged()
                // A stream held paused while away can show its first frame after the return without its
                // pause changing: leaving loading paused says so.
                if old == .loading, new != .loading, scenePhase == .active, engine.isPaused {
                    model.pausedStateChanged(true)
                }
            }
            // Subtitles move up out of the way of the controls and the Up Next card.
            .onChange(of: model.showsHUD || model.mode == .upNextVisible, initial: true) { _, raised in
                engine.setSubtitlesRaised(raised)
            }
            .onChange(of: session.isStartingStream) { _, starting in
                model.startingStreamChanged(starting)
            }
            .onChange(of: model.isStalled) { _, _ in
                model.waitingChanged()
            }
            // If other sources arrive after loading starts, start the Change Source timer then.
            .onChange(of: session.canChangeSource) { _, _ in
                model.waitingChanged()
            }
            .onChange(of: engine.status) { _, status in
                if status == .playing {
                    model.playbackStarted()
                    session.playbackDidStart()
                    model.syncNowPlaying()
                }
            }
            .onChange(of: engine.displayDuration > 0) { _, hasDuration in
                if hasDuration { model.syncNowPlaying() }
            }
            .onChange(of: session.notice) { _, notice in
                model.noticeChanged(notice)
            }
    }
}

#if os(macOS)
/// The engine's video surface, for a Mac without an app-supplied host.
public struct PlayerSurface: NSViewRepresentable {
    let engine: any PlayerEngine

    public init(engine: any PlayerEngine) {
        self.engine = engine
    }

    public func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        let surface = engine.makeVideoSurface()
        surface.frame = container.bounds
        surface.autoresizingMask = [.width, .height]
        container.addSubview(surface)
        return container
    }

    public func updateNSView(_ view: NSView, context: Context) {}
}
#endif
