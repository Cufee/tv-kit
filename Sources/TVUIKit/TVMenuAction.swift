import SwiftUI

/// One choice in a menu: what holding Select on a card offers, or a pull-down's rows.
public struct TVMenuAction: Identifiable {
    public let title: String
    public let systemImage: String?
    public let isChecked: Bool
    /// One of a set of which one is checked: its title lines up with the checked one's.
    public let isOption: Bool
    public let isDestructive: Bool
    public let accessibilityHint: String?
    /// A submenu's rows. Selecting this one opens them.
    public let children: [TVMenuAction]
    public let action: () -> Void

    public var id: String { title }

    public init(title: String, systemImage: String? = nil, isChecked: Bool = false, isOption: Bool = false, isDestructive: Bool = false,
                accessibilityHint: String? = nil, action: @escaping () -> Void) {
        (self.title, self.systemImage, self.isChecked, self.isDestructive) = (title, systemImage, isChecked, isDestructive)
        self.isOption = isOption
        self.accessibilityHint = accessibilityHint
        self.action = action
        children = []
    }

    public init(title: String, systemImage: String? = nil, children: [TVMenuAction]) {
        (self.title, self.systemImage, self.children) = (title, systemImage, children)
        (isChecked, isOption, isDestructive, accessibilityHint, action) = (false, false, false, nil, {})
    }
}

/// A button that opens a menu of choices under it. Style it with `tvButtonStyle`.
public struct TVMenu<Label: View>: View {
    let actions: [TVMenuAction]
    let label: Label

    public init(_ actions: [TVMenuAction], @ViewBuilder label: () -> Label) {
        self.actions = actions
        self.label = label()
    }

    public var body: some View {
        #if os(tvOS)
        Menu { TVMenuRows(actions: actions) } label: { label }
        #else
        // The button that has focus is the one that was pressed.
        Button { TVPresenter.shared.openMenu(actions, under: TVFocusEngine.shared.focused) } label: { label }
        #endif
    }
}

public extension View {
    /// What holding Select on this control offers. Asked for when the menu opens, so drawing the control
    /// doesn't depend on the state its menu reads. Without actions, holding Select does what a press does.
    func tvContextMenu(_ actions: @escaping () -> [TVMenuAction]) -> some View {
        #if os(tvOS)
        contextMenu { LazyMenuRows(actions: actions) }
        #else
        transformEnvironment(\.controlActions) { $0.menu = actions }
        #endif
    }

    /// A question with Cancel, such as signing out.
    func tvConfirm(_ title: String, isPresented: Binding<Bool>, message: String? = nil, actions: [TVMenuAction]) -> some View {
        #if os(tvOS)
        confirmationDialog(title, isPresented: isPresented, titleVisibility: .visible) {
            TVMenuRows(actions: actions)
            Button("Cancel", role: .cancel) {}
        } message: {
            if let message { Text(message) }
        }
        #else
        tvPresentation(isPresented: isPresented) {
            // Beside a single answer, Cancel comes first and has focus.
            let cancel = [TVMenuAction(title: "Cancel") {}]
            TVDialog(title: title, message: message, actions: actions.count == 1 ? cancel + actions : actions + cancel) { isPresented.wrappedValue = false }
        }
        #endif
    }

    /// A message with its answers side by side. Without `actions` it has one OK button.
    func tvAlert(_ title: String, isPresented: Binding<Bool>, message: String? = nil, actions: [TVMenuAction]? = nil) -> some View {
        let actions = actions ?? [TVMenuAction(title: "OK") {}]
        #if os(tvOS)
        return alert(title, isPresented: isPresented) { TVMenuRows(actions: actions) } message: {
            if let message { Text(message) }
        }
        #else
        return tvPresentation(isPresented: isPresented) {
            TVDialog(title: title, message: message, actions: actions, isAlert: true) { isPresented.wrappedValue = false }
        }
        #endif
    }

    /// A page over the whole screen. Back closes it.
    func tvCover<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(tvOS)
        fullScreenCover(isPresented: isPresented, onDismiss: onDismiss) {
            content().onExitCommand { isPresented.wrappedValue = false }
        }
        #else
        tvPresentation(isPresented: isPresented, onDismiss: onDismiss, content: content)
        #endif
    }

    /// A glass card over the dimmed page, as large as its content. Back closes it.
    func tvSheet<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(tvOS)
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            content().onExitCommand { isPresented.wrappedValue = false }
        }
        // A Back that reaches the page under the sheet must close it too, not go to the tab bar.
        .onExitCommand(perform: isPresented.wrappedValue ? { isPresented.wrappedValue = false } : nil)
        #else
        tvPresentation(isPresented: isPresented, onDismiss: onDismiss) {
            ZStack {
                Color.black.opacity(0.5).ignoresSafeArea()
                content().tvGlass(in: RoundedRectangle(cornerRadius: 60, style: .continuous))
            }
        }
        #endif
    }
}

#if os(tvOS)
/// SwiftUI builds a context menu's content with the control it is on, but this body only when the menu opens.
private struct LazyMenuRows: View {
    let actions: () -> [TVMenuAction]
    var body: some View { TVMenuRows(actions: actions()) }
}

private struct TVMenuRows: View {
    let actions: [TVMenuAction]

    var body: some View {
        ForEach(actions) { action in
            if action.children.isEmpty {
                Button(role: action.isDestructive ? .destructive : nil, action: action.action) { label(action) }
                    .accessibilityHint(action.accessibilityHint ?? "")
            } else {
                Menu { TVMenuRows(actions: action.children) } label: { label(action) }
            }
        }
    }

    @ViewBuilder
    private func label(_ action: TVMenuAction) -> some View {
        if let symbol = action.isChecked ? "checkmark" : action.systemImage {
            Label(action.title, systemImage: symbol)
        } else {
            Text(action.title)
        }
    }
}
#endif
