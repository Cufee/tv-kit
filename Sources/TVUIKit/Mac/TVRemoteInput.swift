#if os(macOS)
import AppKit
import GameController

/// Turns keys and game controller buttons into remote presses. Arrows, Return (Select), Escape (Back),
/// Space (Play/Pause) and Menu (a held Select) are what a launcher sends for a Siri Remote, which macOS
/// itself delivers to no app.
@MainActor
public enum TVRemoteInput {
    private static var monitor: Any?
    /// Characters and Delete typed on a real keyboard, while an on-screen one is up.
    static var onText: ((String) -> Void)?

    private static let keys: [UInt16: TVRemoteButton] = [
        126: .up, 125: .down, 123: .left, 124: .right, 36: .select, 76: .select, 53: .back, 49: .playPause, 110: .longSelect,
    ]

    public static func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            nonisolated(unsafe) let event = event
            return MainActor.assumeIsolated { handle(event) } ? nil : event
        }
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { note in
            nonisolated(unsafe) let controller = note.object as? GCController
            MainActor.assumeIsolated { controller.map(bind) }
        }
        GCController.controllers().forEach(bind)
    }

    private static func handle(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        if let button = keys[event.keyCode] {
            TVFocusEngine.shared.press(button, event.type == .keyUp ? .up : event.isARepeat ? .repeated : .down)
            return true
        }
        guard let onText, event.type == .keyDown, let text = event.characters, !text.isEmpty else { return false }
        onText(text)
        return true
    }

    private static func bind(_ controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        for (input, button) in [
            (pad.dpad.up, TVRemoteButton.up), (pad.dpad.down, .down), (pad.dpad.left, .left), (pad.dpad.right, .right),
            (pad.leftThumbstick.up, .up), (pad.leftThumbstick.down, .down),
            (pad.leftThumbstick.left, .left), (pad.leftThumbstick.right, .right),
            (pad.buttonA, .select), (pad.buttonB, .back), (pad.buttonMenu, .playPause),
        ] {
            input.pressedChangedHandler = { _, _, pressed in
                MainActor.assumeIsolated { TVFocusEngine.shared.press(button, pressed ? .down : .up) }
            }
        }
    }
}
#endif
