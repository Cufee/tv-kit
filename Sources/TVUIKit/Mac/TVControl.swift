#if os(macOS)
import AppKit
import SwiftUI

public extension EnvironmentValues {
    /// Focus stays among the controls on the highest layer: a cover raises its content's by one.
    @Entry var tvFocusLayer = 0
    /// False for content that is built but not showing, such as another tab's page.
    @Entry var tvFocusActive = true
}

extension EnvironmentValues {
    @Entry var focusSection: FocusSection? = nil
    @Entry var controlActions = ControlActions()
    @Entry var focusScrollOffset: TVFocusScrollOffset? = nil
    @Entry var focusControl: FocusControl? = nil
    /// Whether the control being drawn has focus.
    @Entry var controlIsFocused = false
    /// The card is drawn beside its open menu.
    @Entry var cardInMenu: CardInMenu? = nil
    @Entry var defaultFocusValue: AnyHashable? = nil
}

/// How much of a card its open menu shows.
enum CardInMenu { case whole, artwork }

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
    @State private var control = FocusControl()
    @FocusState private var hasSystemFocus: Bool

    var body: some View {
        let _ = update()
        label
            .environment(\.controlIsFocused, control.isFocused)
            .environment(\.focusControl, control)
            .environment(\.controlActions, ControlActions())
            .opacity(control.isInMenu ? 0 : 1)
            .focusable()
            .focusEffectDisabled()
            .focused($hasSystemFocus)
            .background(ViewAnchor { view, environment in
                control.anchor = view
                control.preview = { isInMenu in
                    let card: CardInMenu? = isInMenu ? control.actions.menuShowsArtworkOnly ? .artwork : .whole : nil
                    return AnyView(label.environment(\.cardInMenu, card).environment(\.controlIsFocused, true)
                        .environment(\.self, environment))
                }
            })
            .onAppear {
                let focus = $hasSystemFocus
                control.setSystemFocus = { focus.wrappedValue = $0 }
                TVFocusEngine.shared.register(control)
            }
            .onDisappear { TVFocusEngine.shared.unregister(control) }
            .onChange(of: hasSystemFocus) { _, focused in
                if focused { TVFocusEngine.shared.adopt(control) }
            }
    }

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

/// Gives the engine the AppKit view behind a SwiftUI one, for its place in the window and its scroll views.
struct ViewAnchor: NSViewRepresentable {
    let attach: (NSView, EnvironmentValues) -> Void

    init(_ attach: @escaping (NSView) -> Void) { self.attach = { view, _ in attach(view) } }
    init(_ attach: @escaping (NSView, EnvironmentValues) -> Void) { self.attach = attach }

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
        attach(view, context.environment)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { attach(view, context.environment) }
}

struct FocusSectionModifier: ViewModifier {
    let entry: MoveCommandDirection?
    @Environment(\.focusSection) private var parent
    @State private var section = FocusSection()

    func body(content: Content) -> some View {
        let _ = (section.parent, section.entry) = (parent, entry)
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
