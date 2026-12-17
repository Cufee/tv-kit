import SwiftUI

/// Connects the kit's controls to an app's own directional focus engine on the Mac, where the
/// system focus engine doesn't follow a remote. tvOS ignores it: the system focus engine drives the
/// controls there. Without a bridge the Mac uses system focus (keyboard focus).
///
/// Set it with `.environment(\.tvFocusBridge, …)` at the root of the app.
public struct TVFocusBridge: Equatable, Sendable {
    /// Names the bridge; the player re-reads it only when this changes.
    public var id: String
    /// Wraps a button's styled body so the engine can focus and press it. The wrapper must set
    /// `\.tvControlIsFocused` for the content while the engine has the control focused.
    public var control: @MainActor (_ content: AnyView, _ trigger: @escaping @MainActor () -> Void) -> AnyView
    /// Groups the controls inside, as tvOS's `focusSection()` does.
    public var section: @MainActor (_ content: AnyView) -> AnyView
    /// Up, Down, Left or Right on this control; return true to keep focus where it is.
    public var move: @MainActor (_ content: AnyView, _ action: @escaping @MainActor (MoveCommandDirection) -> Bool) -> AnyView
    /// Tells a `@FocusState` binding when the engine moves focus onto or off this control.
    public var focusObserver: @MainActor (_ content: AnyView, _ onChange: @escaping @MainActor (Bool) -> Void) -> AnyView
    /// Marks the control where focus lands on entering its section, whatever is geometrically closest.
    /// Nil leaves entry to the engine.
    public var sectionEntry: (@MainActor (_ content: AnyView) -> AnyView)?

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    public init(
        id: String,
        control: @escaping @MainActor (AnyView, @escaping @MainActor () -> Void) -> AnyView,
        section: @escaping @MainActor (AnyView) -> AnyView,
        move: @escaping @MainActor (AnyView, @escaping @MainActor (MoveCommandDirection) -> Bool) -> AnyView,
        focusObserver: @escaping @MainActor (AnyView, @escaping @MainActor (Bool) -> Void) -> AnyView,
        sectionEntry: (@MainActor (AnyView) -> AnyView)? = nil
    ) {
        self.id = id
        self.control = control
        self.section = section
        self.move = move
        self.focusObserver = focusObserver
        self.sectionEntry = sectionEntry
    }
}

// The kit's focus vocabulary. On tvOS each is the system focus engine's own modifier; on the Mac each
// goes through the app's `TVFocusBridge` when it set one.
public extension View {
    func tvButtonStyle<S: ButtonStyle>(_ style: S) -> some View {
        #if os(tvOS)
        buttonStyle(style)
        #else
        buttonStyle(BridgedButtonStyle(style: style))
        #endif
    }

    func tvButtonStyle<S: PrimitiveButtonStyle>(_ style: S) -> some View {
        #if os(tvOS)
        buttonStyle(style)
        #else
        buttonStyle(BridgedPrimitiveStyle(style: style))
        #endif
    }

    func tvFocusSection() -> some View {
        #if os(tvOS)
        focusSection()
        #else
        modifier(BridgedSection())
        #endif
    }

    /// On the Mac, focus entering the enclosing section lands here when `isEntry` is true. tvOS uses
    /// `defaultFocus` for the same, so this does nothing there.
    func tvSectionEntry(_ isEntry: Bool) -> some View {
        #if os(tvOS)
        self
        #else
        modifier(BridgedSectionEntry(isEntry: isEntry))
        #endif
    }

    /// Up, Down, Left or Right on this control. On tvOS the focus engine still moves focus where it can.
    func tvMoveCommand(_ action: @escaping @MainActor (MoveCommandDirection) -> Bool) -> some View {
        #if os(tvOS)
        onMoveCommand { _ = action($0) }
        #else
        modifier(BridgedMove(action: action))
        #endif
    }

    func tvFocused<Value: Hashable>(_ binding: FocusState<Value?>.Binding, equals value: Value) -> some View {
        #if os(tvOS)
        focused(binding, equals: value)
        #else
        focused(binding, equals: value)
            .modifier(BridgedFocusObserver { isFocused in
                if isFocused {
                    if binding.wrappedValue != value { binding.wrappedValue = value }
                } else if binding.wrappedValue == value {
                    binding.wrappedValue = nil
                }
            })
        #endif
    }
}

#if !os(tvOS)
private struct BridgedButtonStyle<Style: ButtonStyle>: PrimitiveButtonStyle {
    let style: Style
    func makeBody(configuration: Configuration) -> some View {
        BridgedBody(configuration: configuration, style: style)
    }

    private struct BridgedBody: View {
        let configuration: PrimitiveButtonStyleConfiguration
        let style: Style
        @Environment(\.tvFocusBridge) private var bridge

        var body: some View {
            if let bridge {
                let trigger = configuration.trigger
                bridge.control(AnyView(Button(configuration).buttonStyle(style)), { trigger() })
            } else {
                Button(configuration).buttonStyle(style)
            }
        }
    }
}

private struct BridgedPrimitiveStyle<Style: PrimitiveButtonStyle>: PrimitiveButtonStyle {
    let style: Style
    func makeBody(configuration: Configuration) -> some View {
        BridgedBody(configuration: configuration, style: style)
    }

    private struct BridgedBody: View {
        let configuration: PrimitiveButtonStyleConfiguration
        let style: Style
        @Environment(\.tvFocusBridge) private var bridge

        var body: some View {
            if let bridge {
                let trigger = configuration.trigger
                bridge.control(AnyView(Button(configuration).buttonStyle(style)), { trigger() })
            } else {
                Button(configuration).buttonStyle(style)
            }
        }
    }
}

private struct BridgedSection: ViewModifier {
    @Environment(\.tvFocusBridge) private var bridge
    func body(content: Content) -> some View {
        if let bridge { bridge.section(AnyView(content)) } else { content }
    }
}

private struct BridgedSectionEntry: ViewModifier {
    let isEntry: Bool
    @Environment(\.tvFocusBridge) private var bridge
    func body(content: Content) -> some View {
        if isEntry, let entry = bridge?.sectionEntry { entry(AnyView(content)) } else { content }
    }
}

private struct BridgedMove: ViewModifier {
    let action: @MainActor (MoveCommandDirection) -> Bool
    @Environment(\.tvFocusBridge) private var bridge
    func body(content: Content) -> some View {
        if let bridge { bridge.move(AnyView(content), action) } else { content.onMoveCommand { _ = action($0) } }
    }
}

private struct BridgedFocusObserver: ViewModifier {
    let onChange: @MainActor (Bool) -> Void
    @Environment(\.tvFocusBridge) private var bridge
    func body(content: Content) -> some View {
        if let bridge { bridge.focusObserver(AnyView(content), onChange) } else { content }
    }
}
#endif
