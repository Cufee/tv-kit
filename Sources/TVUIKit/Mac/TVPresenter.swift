#if os(macOS)
import AppKit
import SwiftUI

/// Covers, sheets, dialogs and menus, drawn by `TVPresentationHost` over the whole window, wherever the
/// view that asked for them sits.
@MainActor
@Observable
final class TVPresenter {
    static let shared = TVPresenter()

    struct Presentation: Identifiable {
        let id: UUID
        var layer: Int
        var content: AnyView
        var dismiss: () -> Void
    }

    fileprivate(set) var presentations: [Presentation] = []
    fileprivate(set) var menu: OpenMenu?

    struct OpenMenu: Identifiable {
        let id = UUID()
        let actions: [TVMenuAction]
        /// The button, or the resting card or its artwork, it opens at.
        let source: CGRect
        var cardSize = CGSize.zero
        /// The card the menu belongs to, drawn over the dimmed page; nil for a pull-down.
        let card: FocusControl?
    }

    func show(_ presentation: Presentation) {
        if let i = presentations.firstIndex(where: { $0.id == presentation.id }) {
            presentations[i] = presentation
        } else {
            withAnimation(.easeInOut(duration: 0.3)) { presentations.append(presentation) }
        }
    }

    func hide(_ id: UUID) {
        guard presentations.contains(where: { $0.id == id }) else { return }
        withAnimation(.easeInOut(duration: 0.3)) { presentations.removeAll { $0.id == id } }
    }

    func openMenu(_ actions: [TVMenuAction], under control: FocusControl?) {
        guard let anchor = control?.anchor, !actions.isEmpty else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            menu = OpenMenu(actions: actions, source: TVFocusEngine.frame(of: anchor), card: nil)
        }
    }

    func openMenu(_ actions: [TVMenuAction], beside control: FocusControl) {
        guard let anchor = control.anchor else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            let shown = control.actions.menuShowsArtworkOnly ? control.artwork ?? anchor : anchor
            menu = OpenMenu(actions: actions, source: TVFocusEngine.frame(of: shown), cardSize: anchor.bounds.size, card: control)
        }
        control.isInMenu = true
    }

    func closeMenu() {
        menu?.card?.isInMenu = false
        withAnimation(.easeOut(duration: 0.2)) { menu = nil }
    }
}

extension View {
    func tvPresentation<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                       @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(PresentationModifier(isPresented: isPresented, onDismiss: onDismiss, content: content))
    }
}

private struct PresentationModifier<Presented: View>: ViewModifier {
    @Binding var isPresented: Bool
    let onDismiss: (() -> Void)?
    @ViewBuilder let content: () -> Presented
    @State private var id = UUID()

    func body(content page: Content) -> some View {
        page
            .background {
                if isPresented { Relay(id: id, content: content) { isPresented = false } }
            }
            .onChange(of: isPresented) { _, shown in if !shown { onDismiss?() } }
    }

    /// Hands the content and the page's environment to the presenter while it exists.
    private struct Relay: NSViewRepresentable {
        let id: UUID
        @ViewBuilder let content: () -> Presented
        let dismiss: () -> Void

        func makeCoordinator() -> UUID { id }
        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ view: NSView, context: Context) {
            TVPresenter.shared.show(.init(
                id: id, layer: context.environment.tvFocusLayer + 1,
                content: AnyView(content().environment(\.self, context.environment)), dismiss: dismiss
            ))
        }
        static func dismantleNSView(_ view: NSView, coordinator: UUID) { TVPresenter.shared.hide(coordinator) }
    }
}

/// Goes around the whole app: `TVAppWindow` adds it.
struct TVPresentationHost<Content: View>: View {
    @ViewBuilder let content: Content
    private let presenter = TVPresenter.shared
    static var menuLayer: Int { 1000 }

    var body: some View {
        ZStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaPadding(TVStyle.safeArea)
            ForEach(presenter.presentations) { shown in
                shown.content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .safeAreaPadding(TVStyle.safeArea)
                    .modifier(BackHandlerModifier(.dismiss) { shown.dismiss(); return true })
                    .environment(\.tvFocusLayer, shown.layer)
                    .environment(\.tvFocusActive, true)
                    .environment(\.focusSection, nil)
                    .environment(\.controlActions, ControlActions())
                    .transition(.opacity)
            }
            if let menu = presenter.menu {
                TVOpenMenu(menu: menu)
                    .id(menu.id)
                    .environment(\.tvFocusLayer, Self.menuLayer)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
    }
}

/// An open context menu or pull-down: glass with a white capsule on the focused row.
private struct TVOpenMenu: View {
    let menu: TVPresenter.OpenMenu
    /// Submenus opened, by their row's title.
    @State private var path: [TVMenuAction] = []

    /// The card has grown to sit beside its menu.
    @State private var isGrown = false

    private static let width: CGFloat = 448
    private static let cardScale: CGFloat = 1.12
    private static let rowHeight: CGFloat = 66
    private var actions: [TVMenuAction] { path.last?.children ?? menu.actions }
    private var height: CGFloat { min(960, CGFloat(actions.count) * Self.rowHeight + 32) }

    var body: some View {
        GeometryReader { screen in
            let origin = origin(in: screen.size)
            if let card = menu.card, let preview = card.preview {
                Color.black.opacity(0.31)
                let shown = isGrown ? cardFrame(in: screen.size) : menu.source
                preview(isGrown)
                    .frame(width: menu.cardSize.width, height: menu.cardSize.height)
                    .frame(width: menu.source.width, height: menu.source.height, alignment: .top)
                    .scaleEffect(isGrown ? Self.cardScale : 1)
                    .position(x: shown.midX, y: shown.midY)
                    .onAppear { withAnimation(TVStyle.focusSpring) { isGrown = true } }
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(actions) { action in
                        Button { choose(action) } label: { TVMenuRowLabel(action: action) }
                            .accessibilityHint(action.accessibilityHint ?? "")
                            .tvButtonStyle(TVMenuRowStyle())
                            .tvDefaultFocus(action.isChecked)
                    }
                }
                .padding(16)
                .id(path.count)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: Self.width, height: height)
            .tvGlass(in: RoundedRectangle(cornerRadius: 50, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 40, y: 20)
            .offset(x: origin.x, y: origin.y)
        }
        .modifier(BackHandlerModifier(.dismiss) {
            if path.isEmpty { TVPresenter.shared.closeMenu() } else { path.removeLast() }
            return true
        })
    }

    private func choose(_ action: TVMenuAction) {
        guard action.children.isEmpty else { path.append(action); return }
        TVPresenter.shared.closeMenu()
        action.action()
    }

    /// The grown card, moved to stay inside the safe area.
    private func cardFrame(in screen: CGSize) -> CGRect {
        let size = CGSize(width: menu.source.width * Self.cardScale, height: menu.source.height * Self.cardScale)
        let safe = TVStyle.safeArea
        return CGRect(x: min(max(menu.source.midX - size.width / 2, safe.leading), screen.width - safe.trailing - size.width),
                      y: min(max(menu.source.midY - size.height / 2, safe.top), max(safe.top, screen.height - safe.bottom - size.height)),
                      width: size.width, height: size.height)
    }

    private func origin(in screen: CGSize) -> CGPoint {
        let source = menu.source
        var x: CGFloat, y: CGFloat
        if menu.card != nil {
            let card = cardFrame(in: screen)
            x = card.maxX + 10
            if x + Self.width > screen.width - 40 { x = card.minX - 10 - Self.width }
            y = card.minY + 9
        } else {
            x = source.midX > screen.width / 2 ? source.maxX - Self.width : source.minX
            y = source.midY
        }
        x = min(max(x, 40), screen.width - 40 - Self.width)
        y = min(max(y, 60), screen.height - 60 - height)
        return CGPoint(x: x, y: y)
    }
}

private struct TVMenuRowLabel: View {
    let action: TVMenuAction
    @TVControlFocus private var isFocused

    var body: some View {
        HStack(spacing: 12) {
            if let symbol = action.isChecked ? "checkmark" : action.systemImage {
                Image(systemName: symbol).frame(width: 44)
            }
            Text(action.title).lineLimit(1)
            Spacer(minLength: 0)
            if !action.children.isEmpty { Image(systemName: "chevron.right").font(.system(size: 22, weight: .semibold)) }
        }
        .foregroundStyle(action.isDestructive ? Color.red : isFocused ? .black : .white)
    }
}

private struct TVMenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(label: configuration.label) }

    private struct Row<Label: View>: View {
        let label: Label
        @TVControlFocus private var isFocused

        var body: some View {
            label
                .font(.tv(.caption1))
                .padding(.horizontal, 20)
                .frame(height: 66)
                .background {
                    Capsule().fill(.white).opacity(isFocused ? 1 : 0)
                        .padding(.vertical, isFocused ? -4 : 0)
                        .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 12, y: 8)
                }
                .zIndex(isFocused ? 1 : 0)
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}

/// tvOS's confirmation dialog, under a centred title, or its alert, under a leading one. Two buttons sit side
/// by side.
struct TVDialog: View {
    let title: String
    let message: String?
    let actions: [TVMenuAction]
    var isAlert = false
    let dismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()
            VStack(alignment: isAlert ? .leading : .center, spacing: 14) {
                VStack(alignment: isAlert ? .leading : .center, spacing: 14) {
                    // Without a message the title is one.
                    Text(title).font(message == nil ? .tv(.body) : .tv(.callout, weight: .bold)).foregroundStyle(.white)
                    if let message {
                        Text(message).font(.tv(.caption1)).foregroundStyle(TVStyle.textSecondary)
                    }
                }
                .multilineTextAlignment(isAlert ? .leading : .center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 17)
                .padding(.bottom, 24)
                .padding(.horizontal, 16)
                let layout = actions.count == 2 ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 16))
                layout {
                    ForEach(actions) { action in
                        Button { dismiss(); action.action() } label: { TVDialogButtonLabel(action: action) }
                            .tvButtonStyle(TVDialogButtonStyle(isDestructive: action.isDestructive))
                    }
                }
            }
            .padding(31)
            .frame(width: actions.count == 2 || isAlert && message != nil ? 586 : 500)
            .tvGlass(in: RoundedRectangle(cornerRadius: 60, style: .continuous))
        }
    }
}

private struct TVDialogButtonLabel: View {
    let action: TVMenuAction
    @TVControlFocus private var isFocused
    var body: some View {
        Text(action.title).foregroundStyle(action.isDestructive ? Color.red : isFocused ? .black : .white)
    }
}

private struct TVDialogButtonStyle: ButtonStyle {
    let isDestructive: Bool
    func makeBody(configuration: Configuration) -> some View { StyledBody(label: configuration.label, isDestructive: isDestructive) }

    private struct StyledBody<Label: View>: View {
        let label: Label
        let isDestructive: Bool
        @TVControlFocus private var isFocused

        var body: some View {
            label
                .font(.tv(.body))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 66)
                .background(Capsule().fill(isFocused ? .white : isDestructive ? .red.opacity(0.2) : .white.opacity(0.1)).padding(isFocused ? -4 : 0))
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 16, y: 10)
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}
#endif
