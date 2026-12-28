import SwiftUI

// The kit's focus vocabulary. On tvOS each is the system focus engine's own modifier; on the Mac each
// goes through `TVFocusEngine`.
public extension View {
    func tvButtonStyle<S: ButtonStyle>(_ style: S) -> some View {
        #if os(tvOS)
        buttonStyle(style)
        #else
        buttonStyle(MacButtonStyle(style: style))
        #endif
    }

    /// On the Mac the label is drawn as is, whatever the style: it draws its own focus, as `TVCardLabel` does.
    func tvButtonStyle<S: PrimitiveButtonStyle>(_ style: S) -> some View {
        #if os(tvOS)
        buttonStyle(style)
        #else
        buttonStyle(MacLabelStyle())
        #endif
    }

    /// A row that Up and Down reach from any column, however short it is. Put one around every row of a page.
    func tvFocusRow() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).tvFocusSection()
    }

    /// Catches a move that crosses this area but none of its controls, and gives focus to the closest of them.
    /// For groups side by side; a row of a page is a `tvFocusRow()`.
    /// - Parameter ownsNestedEntries: On the Mac, a `tvSectionEntry(_:)` in a section inside this one is this
    ///   one's entry instead, as tvOS's `defaultFocus` on the outer view would have it: moves within this section
    ///   ignore it.
    func tvFocusSection(ownsNestedEntries: Bool = false) -> some View {
        #if os(tvOS)
        focusSection()
        #else
        modifier(FocusSectionModifier(entry: nil, ownsNestedEntries: ownsNestedEntries))
        #endif
    }

    #if os(macOS)
    /// Beside its open menu, a card shows its artwork without the caption. On tvOS that is a
    /// `contentShape(.contextMenuPreview, …)` of the artwork's size.
    func tvMenuShowsArtworkOnly() -> some View {
        transformEnvironment(\.controlActions) { $0.menuShowsArtworkOnly = true }
    }

    /// A section only `entry` moves focus into, such as Left for a sidebar. The opposite direction returns
    /// to the control focus came from, and a new page never starts here.
    func tvFocusSection(entry: MoveCommandDirection) -> some View {
        modifier(FocusSectionModifier(entry: entry))
    }

    /// Decides where the page inside rests vertically as focus moves.
    func tvFocusScroll(_ offset: @escaping TVFocusScrollOffset) -> some View {
        environment(\.focusScrollOffset, offset)
    }
    #endif

    /// On the Mac, focus entering the innermost section around this lands here when `isEntry` is true. tvOS uses
    /// `defaultFocus` for the same, so this does nothing there.
    func tvSectionEntry(_ isEntry: Bool) -> some View {
        #if os(tvOS)
        self
        #else
        transformEnvironment(\.controlActions) { $0.isSectionEntry = isEntry }
        #endif
    }

    /// The value a page starts on among its `tvFocused(_:equals:)` controls. SwiftUI's own `defaultFocus` with
    /// `.userInitiated` takes focus back from every move on the Mac.
    func tvDefaultFocus<Value: Hashable>(_ binding: FocusState<Value>.Binding, _ value: Value) -> some View {
        #if os(tvOS)
        defaultFocus(binding, value, priority: .userInitiated)
        #else
        environment(\.defaultFocusValue, AnyHashable(value))
        #endif
    }

    /// The control a new page starts on. tvOS takes it from the page's `defaultFocus`.
    func tvDefaultFocus(_ isDefault: Bool = true) -> some View {
        #if os(tvOS)
        self
        #else
        transformEnvironment(\.controlActions) { $0.prefersDefaultFocus = isDefault }
        #endif
    }

    /// Up, Down, Left or Right on this control; return true to keep focus where it is. On tvOS the focus
    /// engine still moves focus where it can.
    func tvMoveCommand(_ action: @escaping @MainActor (MoveCommandDirection) -> Bool) -> some View {
        #if os(tvOS)
        onMoveCommand { _ = action($0) }
        #else
        transformEnvironment(\.controlActions) { $0.move = action }
        #endif
    }

    /// Play/Pause while focus is inside this view.
    func tvPlayPauseCommand(_ action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        onPlayPauseCommand(perform: action)
        #else
        transformEnvironment(\.controlActions) { $0.playPause = action }
        #endif
    }

    /// Back while focus is inside this view. Nil leaves it to whatever is around; at the root, Back leaves the app.
    func tvExitCommand(_ action: (() -> Void)?) -> some View {
        #if os(tvOS)
        onExitCommand(perform: action)
        #else
        modifier(BackHandlerModifier(.exitCommand) { action?(); return action != nil })
        #endif
    }

    /// Holding Select on this control, instead of pressing it.
    func tvLongPress(_ action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        highPriorityGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in action() })
        #else
        transformEnvironment(\.controlActions) { $0.longPress = action }
        #endif
    }

    /// Lets focus rest on a view that isn't a button, such as a message.
    func tvFocusable() -> some View {
        #if os(tvOS)
        focusable()
        #else
        TVControl { self }
        #endif
    }

    func tvFocused<Value: Hashable>(_ binding: FocusState<Value?>.Binding, equals value: Value) -> some View {
        #if os(tvOS)
        focused(binding, equals: value)
        #else
        focused(binding, equals: value)
            .modifier(DefaultFocus(value: value))
        #endif
    }

    /// To start a page here on the Mac, add `tvDefaultFocus()`: `tvDefaultFocus(_:_:)` only finds controls by value.
    func tvFocused(_ binding: FocusState<Bool>.Binding) -> some View {
        focused(binding)
    }
}

#if os(macOS)
private struct MacButtonStyle<Style: ButtonStyle>: PrimitiveButtonStyle {
    let style: Style
    func makeBody(configuration: Configuration) -> some View {
        TVControl(action: configuration.trigger) { Button(configuration).buttonStyle(style) }
    }
}

private struct MacLabelStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TVControl(action: configuration.trigger) { configuration.label }
    }
}

private struct DefaultFocus<Value: Hashable>: ViewModifier {
    let value: Value
    @Environment(\.defaultFocusValue) private var defaultValue

    func body(content: Content) -> some View {
        content.transformEnvironment(\.controlActions) {
            if defaultValue == AnyHashable(Optional(value)) { $0.prefersDefaultFocus = true }
        }
    }
}
#endif
