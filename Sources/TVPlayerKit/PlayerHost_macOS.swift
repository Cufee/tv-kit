#if os(macOS)
import SwiftUI
import TVUIKit

/// The engine's video under the overlay, with every press offered to the player before focus gets it: the
/// Mac's `PlayerHostView`. Back and Play/Pause always go to the player. With nothing focusable on screen
/// arrows and Select do too, and on the timeline Left and Right tell a click from a hold.
struct PlayerHostView<Overlay: View>: View {
    let engine: any PlayerEngine
    /// Whether arrows and Select are the host's right now. Read at press time.
    let hostOwnsDirectionalPresses: () -> Bool
    let timelineOwnsArrows: () -> Bool
    let onTimelineStep: (Bool) -> Void
    let onCommand: (RemoteCommand) -> Void
    let onActivity: () -> Void
    let overlay: Overlay

    @Environment(\.tvFocusLayer) private var layer
    @State private var id = UUID()
    @State private var holds = (left: ArrowHold(), right: ArrowHold())

    /// An arrow that is down: a scan once it has been held, a skip or a step if it comes up before.
    @MainActor
    private final class ArrowHold {
        var timer: Task<Void, Never>?
        var isScanning = false
        var isOnTimeline = false
    }

    var body: some View {
        ZStack {
            PlayerSurface(engine: engine)
            overlay
        }
        .onAppear { TVFocusEngine.shared.addInterceptor(id, layer: layer, handle) }
        .onDisappear {
            holds.left.timer?.cancel()
            holds.right.timer?.cancel()
            TVFocusEngine.shared.removeInterceptor(id)
        }
    }

    private func handle(_ button: TVRemoteButton, _ phase: TVRemotePhase) -> Bool {
        if phase == .down { onActivity() }
        switch button {
        case .back:
            if phase == .down { onCommand(.menu) }
            return true
        case .playPause:
            if phase == .down { onCommand(.playPause) }
            return true
        case .left, .right:
            let forward = button == .right
            let hold = forward ? holds.right : holds.left
            switch phase {
            case .down:
                hold.isOnTimeline = timelineOwnsArrows()
                guard hold.isOnTimeline || hostOwnsDirectionalPresses() else { return false }
                hold.isScanning = false
                hold.timer?.cancel()
                hold.timer = Task { [hold] in
                    guard await TVFocusEngine.shared.isLongPress(button) else { return }
                    hold.isScanning = true
                    onCommand(.scanBegin(direction: forward ? 1 : -1))
                }
            case .repeated:
                break
            case .up:
                hold.timer?.cancel()
                if hold.isScanning {
                    onCommand(.scanEnd)
                } else if hold.isOnTimeline {
                    onTimelineStep(forward)
                } else {
                    onCommand(forward ? .skipForward(seconds: 10) : .skipBackward(seconds: 10))
                }
            }
            return true
        case .up, .down, .select, .longSelect:
            guard phase == .up || hostOwnsDirectionalPresses() else { return false }
            guard phase == .down else { return true }
            onCommand(button == .up ? .showHUD : button == .down ? .openEpisodes : .select)
            return true
        }
    }
}

/// The engine's video surface.
struct PlayerSurface: NSViewRepresentable {
    let engine: any PlayerEngine

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        let surface = engine.makeVideoSurface()
        surface.frame = container.bounds
        surface.autoresizingMask = [.width, .height]
        container.addSubview(surface)
        return container
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
#endif
