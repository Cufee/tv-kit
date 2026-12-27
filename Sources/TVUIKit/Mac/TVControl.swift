#if os(macOS)
import AppKit
import SwiftUI

public extension EnvironmentValues {
    /// Focus stays among the controls on the highest layer: a cover raises its content's by one.
    @Entry var tvFocusLayer = 0
    /// False for content that is built but not showing, such as another tab's page.
    @Entry var tvFocusActive = true
}

private enum SystemFocus {
    // SwiftUI reads a default anew each time, and logs a fault for every focus state made outside a view's body.
    nonisolated(unsafe) static let none = FocusState<UUID?>().projectedValue
}

extension EnvironmentValues {
    @Entry var focusSection: FocusSection? = nil
    @Entry var systemFocus = SystemFocus.none
    @Entry var controlActions = ControlActions()
    @Entry var focusScrollOffset: TVFocusScrollOffset? = nil
    @Entry var focusControl: FocusControl? = nil
    /// Whether the control being drawn has focus.
    @Entry var controlIsFocused = false
    /// The card is drawn beside its open menu.
    @Entry var cardInMenu: CardInMenu? = nil
    @Entry var defaultFocusValue: AnyHashable? = nil
}

/// How a card shows beside its open menu.
struct CardInMenu: Equatable {
    static let scale: CGFloat = 1.12
    /// The artwork keeps this much of its own lift when the whole card grows.
    static let artworkLift: CGFloat = 1.04

    let artworkOnly: Bool
    /// From where it rests, to stay inside the safe area.
    let offset: CGSize
}

/// Puts `label` in the focus engine. `action` runs on Select.
struct TVControl<Label: View>: View {
    var action: (() -> Void)?
    @ViewBuilder let label: Label

    @Environment(\.tvFocusLayer) private var layer
    @Environment(\.tvFocusActive) private var isActive
    @Environment(\.focusSection) private var section
    @Environment(\.controlActions) private var actions
    @Environment(\.focusScrollOffset) private var scrollOffset
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.systemFocus) private var systemFocus
    @State private var control = FocusControl()

    var body: some View {
        let _ = update()
        label
            .environment(\.controlIsFocused, control.isFocused || control.inMenu != nil)
            .environment(\.cardInMenu, control.inMenu)
            .environment(\.focusControl, control)
            .environment(\.controlActions, ControlActions())
            .scaleEffect(wholeCard == nil ? 1 : CardInMenu.scale)
            .offset(wholeCard?.offset ?? .zero)
            .zIndex(control.inMenu == nil ? 0 : 1)
            .focusable()
            .focusEffectDisabled()
            .focused(systemFocus, equals: control.systemID)
            .background(ViewAnchor { control.anchor = $0 })
            .onAppear { TVFocusEngine.shared.register(control) }
            .onDisappear { TVFocusEngine.shared.unregister(control) }
    }

    private var wholeCard: CardInMenu? { control.inMenu.flatMap { $0.artworkOnly ? nil : $0 } }

    private func update() {
        if control.layer != layer || control.isActive != isActive || control.isEnabled != isEnabled
            || control.actions.prefersDefaultFocus != actions.prefersDefaultFocus {
            TVFocusEngine.shared.scheduleValidate()
        }
        control.layer = layer
        control.isActive = isActive
        control.isEnabled = isEnabled
        control.section = section
        control.actions = actions
        control.activate = action
        control.scrollOffset = scrollOffset
    }
}

/// Holds SwiftUI's own focus for the whole window. SwiftUI ignores a `@FocusState` inside a lazy row once the row
/// has been scrolled away and built again.
struct SystemFocusHost<Content: View>: View {
    let content: Content
    @FocusState private var focused: UUID?

    var body: some View {
        content
            .environment(\.systemFocus, $focused)
            .background { Observer(focused: $focused) }
    }

    /// Apart, so that a focus move doesn't draw the whole page again.
    private struct Observer: View {
        @FocusState.Binding var focused: UUID?

        var body: some View {
            Color.clear
                .onAppear { TVFocusEngine.shared.setSystemFocus = { focused = $0 } }
                .onChange(of: focused) { _, id in TVFocusEngine.shared.systemFocusMoved(to: id) }
        }
    }
}

/// Gives the engine the AppKit view behind a SwiftUI one, for its place in the window and its scroll views.
struct ViewAnchor: NSViewRepresentable {
    let attach: (NSView) -> Void

    final class AnchorView: NSView {
        override func viewDidMoveToWindow() { if window != nil { TVFocusEngine.shared.scheduleValidate() } }
        override func setFrameSize(_ size: NSSize) {
            // A control can't take focus until it has been laid out.
            let wasEmpty = frame.width <= 1 || frame.height <= 1
            super.setFrameSize(size)
            if wasEmpty { TVFocusEngine.shared.scheduleValidate() }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> NSView {
        let view = AnchorView()
        attach(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { attach(view) }
}

struct FocusSectionModifier: ViewModifier {
    let entry: MoveCommandDirection?
    var ownsNestedEntries = false
    @Environment(\.focusSection) private var parent
    @State private var section = FocusSection()

    func body(content: Content) -> some View {
        let _ = (section.parent, section.entry, section.ownsNestedEntries) = (parent, entry, ownsNestedEntries)
        content
            .environment(\.focusSection, section)
            .background(ViewAnchor { section.anchor = $0 })
    }
}

struct BackHandlerModifier: ViewModifier {
    let handle: () -> Bool
    @Environment(\.tvFocusLayer) private var layer
    @Environment(\.tvFocusActive) private var isActive
    @State private var handler: BackHandler

    init(_ kind: BackHandler.Kind, handle: @escaping () -> Bool) {
        self.handle = handle
        _handler = State(initialValue: BackHandler(kind: kind))
    }

    func body(content: Content) -> some View {
        let _ = (handler.layer, handler.isActive, handler.handle) = (layer, isActive, handle)
        content
            .background(ViewAnchor { handler.anchor = $0 })
            .onAppear { TVFocusEngine.shared.register(handler) }
            .onDisappear { TVFocusEngine.shared.unregister(handler) }
    }
}
#endif
