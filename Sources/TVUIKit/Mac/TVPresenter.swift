#if os(macOS)
import AppKit
import SwiftUI

/// Covers, sheets, dialogs and menus, drawn by `TVPresentationHost` over the whole window, wherever the
/// view that asked for them sits.
@MainActor
@Observable
final class TVPresenter {
    static let shared = TVPresenter()
    /// Above every cover.
    static let menuLayer = 1000

    /// Observed on its own: updating the content while drawing the page must not draw the page again.
    @MainActor
    @Observable
    final class Presentation: Identifiable {
        let id: UUID
        var layer = 0
        var content = AnyView(EmptyView())
        @ObservationIgnored var dismiss: () -> Void = {}

        init(id: UUID) { self.id = id }
    }

    fileprivate(set) var presentations: [Presentation] = []
    fileprivate(set) var menu: OpenMenu?

    struct OpenMenu: Identifiable {
        let id = UUID()
        let actions: [TVMenuAction]
        /// The button, or the card grown beside its menu.
        let source: CGRect
        /// The card the menu belongs to, which stays lit; nil for a pull-down.
        var card: FocusControl?
        /// The card's artwork and its caption, resting and grown.
        var artwork = Growth()
        var caption: Growth?

        struct Growth { var from = CGRect.zero, to = CGRect.zero }
    }

    func show(_ id: UUID, layer: Int, content: AnyView, dismiss: @escaping () -> Void) {
        let shown = presentations.first { $0.id == id }
        let presentation = shown ?? Presentation(id: id)
        if presentation.layer != layer { presentation.layer = layer }
        presentation.content = content
        presentation.dismiss = dismiss
        if shown == nil { withAnimation(.easeInOut(duration: 0.3)) { presentations.append(presentation) } }
    }

    func hide(_ id: UUID) {
        guard presentations.contains(where: { $0.id == id }) else { return }
        withAnimation(.easeInOut(duration: 0.3)) { presentations.removeAll { $0.id == id } }
    }

    func openMenu(_ actions: [TVMenuAction], under control: FocusControl?) {
        guard let anchor = control?.anchor, !actions.isEmpty else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            menu = OpenMenu(actions: actions, source: TVFocusEngine.frame(of: anchor))
        }
    }

    func openMenu(_ actions: [TVMenuAction], beside control: FocusControl) {
        guard let anchor = control.anchor, let screen = anchor.window?.contentView?.bounds.size else { return }
        let label = TVFocusEngine.frame(of: anchor)
        // The artwork's own lift is in its frame, but not in its bounds.
        let art = control.artwork.map { artwork in
            let lifted = TVFocusEngine.frame(of: artwork), size = artwork.bounds.size
            return CGRect(x: lifted.midX - size.width / 2, y: lifted.midY - size.height / 2, width: size.width, height: size.height)
        } ?? label
        let artworkOnly = control.actions.menuShowsArtworkOnly
        let rest = artworkOnly ? art : label
        let size = CGSize(width: rest.width * CardInMenu.scale, height: rest.height * CardInMenu.scale)
        let safe = TVStyle.safeArea
        let grown = CGRect(
            x: min(max(rest.midX - size.width / 2, safe.leading), screen.width - safe.trailing - size.width),
            y: min(max(rest.midY - size.height / 2, safe.top), max(safe.top, screen.height - safe.bottom - size.height)),
            width: size.width, height: size.height)
        /// Where part of the resting card goes as the whole grows.
        func grow(_ part: CGRect) -> CGRect {
            CGRect(x: grown.minX + (part.minX - rest.minX) * CardInMenu.scale, y: grown.minY + (part.minY - rest.minY) * CardInMenu.scale,
                   width: part.width * CardInMenu.scale, height: part.height * CardInMenu.scale)
        }
        func lift(_ frame: CGRect, by scale: CGFloat) -> CGRect {
            frame.insetBy(dx: frame.width * (1 - scale) / 2, dy: frame.height * (1 - scale) / 2)
        }
        let caption = CGRect(x: label.minX, y: art.maxY, width: label.width, height: label.maxY - art.maxY)
        withAnimation(.easeOut(duration: 0.2)) {
            menu = OpenMenu(
                actions: actions, source: grown, card: control,
                artwork: .init(from: lift(art, by: TVStyle.cardLift(art.size)), to: lift(grow(art), by: artworkOnly ? 1 : CardInMenu.artworkLift)),
                caption: artworkOnly ? nil : .init(from: caption, to: grow(caption)))
        }
        withAnimation(TVStyle.focusSpring) {
            control.inMenu = CardInMenu(artworkOnly: artworkOnly,
                                        offset: CGSize(width: grown.midX - rest.midX, height: grown.midY - rest.midY))
        }
    }

    func closeMenu() {
        withAnimation(TVStyle.focusSpring) { menu?.card?.inMenu = nil }
        withAnimation(.easeOut(duration: 0.2)) { menu = nil }
    }

    /// The top one first, as Back would.
    func dismissAll() {
        if menu != nil { closeMenu() }
        for presentation in presentations.sorted(by: { $0.layer > $1.layer }) { presentation.dismiss() }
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
            let layer = context.environment.tvFocusLayer + 1
            // Inside the page's environment, which wins over anything set around the content: a default
            // focus on the button that opened this would make every control here the default.
            let shown = content()
                .environment(\.tvFocusLayer, layer)
                .environment(\.tvFocusActive, true)
                .environment(\.focusSection, nil)
                .environment(\.controlActions, ControlActions())
                .environment(\.defaultFocusValue, nil)
                .environment(\.focusScrollOffset, nil)
                .environment(\.self, context.environment)
            TVPresenter.shared.show(id, layer: layer, content: AnyView(shown), dismiss: dismiss)
        }
        static func dismantleNSView(_ view: NSView, coordinator: UUID) { TVPresenter.shared.hide(coordinator) }
    }
}

/// Goes around the whole app: `TVAppWindow` adds it.
struct TVPresentationHost<Content: View>: View {
    @ViewBuilder let content: Content
    private let presenter = TVPresenter.shared

    var body: some View {
        ZStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaPadding(TVStyle.safeArea)
            ForEach(presenter.presentations) { shown in
                TVPresentedContent(presentation: shown).transition(.opacity)
            }
            if let menu = presenter.menu {
                TVOpenMenu(menu: menu)
                    .id(menu.id)
                    .environment(\.tvFocusLayer, TVPresenter.menuLayer)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
    }
}

private struct TVPresentedContent: View {
    let presentation: TVPresenter.Presentation

    var body: some View {
        presentation.content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaPadding(TVStyle.safeArea)
            .modifier(BackHandlerModifier(.dismiss) { presentation.dismiss(); return true })
            .environment(\.tvFocusLayer, presentation.layer)
    }
}

/// An open context menu or pull-down, with any submenus overlapping it.
private struct TVOpenMenu: View {
    let menu: TVPresenter.OpenMenu
    @State private var submenus: [Submenu] = []
    /// The card has grown to sit beside its menu.
    @State private var isGrown = false

    private struct Submenu {
        let opener: TVMenuAction
        let row: CGRect
    }

    var body: some View {
        ZStack {
            if menu.card != nil { dimming }
            TVMenuPanel(actions: menu.actions, opened: submenus.first?.opener.id, staysBelow: menu.card == nil, position: position) { choose($0, at: 0) }
            ForEach(Array(submenus.enumerated()), id: \.element.opener.id) { i, submenu in
                TVMenuPanel(actions: submenu.opener.children, opened: submenus.dropFirst(i + 1).first?.opener.id, position: { size, screen in
                    CGPoint(x: min(submenu.row.maxX - 36, screen.width - 40 - size.width),
                            y: min(submenu.row.minY - 18, screen.height - 60 - size.height))
                }) { choose($0, at: i + 1) }
                .modifier(BackHandlerModifier(.dismiss) { close(to: i); return true })
                .environment(\.tvFocusLayer, TVPresenter.menuLayer + i + 1)
                .transition(.opacity)
            }
        }
        .modifier(BackHandlerModifier(.dismiss) { TVPresenter.shared.closeMenu(); return true })
    }

    private func close(to depth: Int) {
        withAnimation(.easeOut(duration: 0.2)) { submenus.removeSubrange(depth...) }
    }

    private func choose(_ action: TVMenuAction, at depth: Int) {
        if action.children.isEmpty {
            TVPresenter.shared.closeMenu()
            action.action()
        } else if let anchor = TVFocusEngine.shared.focused?.anchor {
            let submenu = Submenu(opener: action, row: TVFocusEngine.frame(of: anchor))
            withAnimation(.easeOut(duration: 0.2)) { submenus = submenus.prefix(depth) + [submenu] }
        }
    }

    /// The page behind the menu, except the card it belongs to.
    private var dimming: some View {
        ZStack {
            Color.black
            Group {
                let artwork = isGrown ? menu.artwork.to : menu.artwork.from
                RoundedRectangle(cornerRadius: (menu.card?.artworkRadius ?? 0) * artwork.width / max(menu.artwork.from.width, 1), style: .continuous)
                    .frame(width: artwork.width, height: artwork.height)
                    .position(x: artwork.midX, y: artwork.midY)
                if let caption = menu.caption.map({ isGrown ? $0.to : $0.from }) {
                    // Its soft edge hides that the page behind the caption is lit too.
                    Rectangle().frame(width: caption.width, height: caption.height).blur(radius: 6)
                        .position(x: caption.midX, y: caption.midY)
                }
            }
            .blendMode(.destinationOut)
        }
        .compositingGroup()
        .opacity(0.31)
        .onAppear { withAnimation(TVStyle.focusSpring) { isGrown = true } }
    }

    private func position(_ size: CGSize, in screen: CGSize) -> CGPoint {
        let source = menu.source
        if menu.card != nil {
            let right = source.maxX + 19
            return CGPoint(x: right + size.width > screen.width - 40 ? source.minX - 19 - size.width : right, y: source.minY)
        }
        return CGPoint(x: source.midX > screen.width / 2 ? source.maxX - size.width : source.minX, y: source.maxY + 10)
    }
}

/// One menu's glass, with a white capsule on the focused row.
private struct TVMenuPanel: View {
    let actions: [TVMenuAction]
    /// The row whose submenu is showing.
    let opened: TVMenuAction.ID?
    /// A pull-down scrolls rather than cover its button.
    var staysBelow = false
    let position: (_ size: CGSize, _ screen: CGSize) -> CGPoint
    let choose: (TVMenuAction) -> Void
    @State private var contentHeight: CGFloat = 0

    private static let padding: CGFloat = 21
    private static let safeArea = EdgeInsets(top: 60, leading: 40, bottom: 60, trailing: 40)

    var body: some View {
        GeometryReader { screen in
            // tvOS leaves room for the arrow of a row that opens another menu.
            let width = (actions.contains { !$0.children.isEmpty } ? 430 : 408) + 2 * Self.padding
            let top = position(CGSize(width: width, height: 0), screen.size).y
            let room = screen.size.height - Self.safeArea.bottom - (staysBelow && top < screen.size.height / 2 ? top : Self.safeArea.top)
            let size = CGSize(width: width, height: min(contentHeight, room))
            let origin = position(size, screen.size)
            ViewThatFits(in: .vertical) {
                rows
                ScrollView { rows }
            }
            .frame(width: size.width)
            .frame(maxHeight: room, alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            .tvGlass(in: RoundedRectangle(cornerRadius: 50, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 40, y: 20)
            .offset(x: min(max(origin.x, Self.safeArea.leading), screen.size.width - Self.safeArea.trailing - size.width),
                    y: min(max(origin.y, Self.safeArea.top), screen.size.height - Self.safeArea.bottom - size.height))
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(actions) { action in
                Button { choose(action) } label: { TVMenuRowLabel(action: action) }
                    .accessibilityHint(action.accessibilityHint ?? "")
                    .tvButtonStyle(TVMenuRowStyle(isOpen: action.id == opened, isDestructive: action.isDestructive))
                    .tvDefaultFocus(action.isChecked)
            }
        }
        .padding(Self.padding)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
    }
}

private struct TVMenuRowLabel: View {
    let action: TVMenuAction
    @TVControlFocus private var isFocused

    var body: some View {
        HStack(spacing: 12) {
            if let symbol = action.isChecked ? "checkmark" : action.systemImage {
                Image(systemName: symbol).font(.tv(.body)).frame(width: 43).padding(.leading, -9)
            }
            Text(action.title).padding(.leading, action.isOption && !action.isChecked ? 46 : 0).lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if !action.children.isEmpty { Image(systemName: "chevron.right").font(.system(size: 22, weight: .semibold)) }
        }
        .foregroundStyle(isFocused ? action.isDestructive ? .white : .black : action.isDestructive ? .tvDestructive : .white)
    }
}

private struct TVMenuRowStyle: ButtonStyle {
    let isOpen: Bool
    let isDestructive: Bool

    func makeBody(configuration: Configuration) -> some View {
        Row(label: configuration.label, isOpen: isOpen, isDestructive: isDestructive)
    }

    private struct Row<Label: View>: View {
        let label: Label
        let isOpen: Bool
        let isDestructive: Bool
        @TVControlFocus private var isFocused

        var body: some View {
            label
                .font(.tv(.caption1))
                .padding(.horizontal, 21)
                .padding(.vertical, 15.5)
                .frame(minHeight: 66)
                .background {
                    RoundedRectangle(cornerRadius: 37, style: .continuous).fill(isDestructive ? .tvDestructive : .white).opacity(isFocused ? 1 : isOpen ? 0.12 : 0)
                        .padding(isFocused ? -4 : 0)
                        .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 12, y: 8)
                }
                .zIndex(isFocused ? 1 : 0)
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}

private extension Color {
    static let tvDestructive = Color(red: 1, green: 0.26, blue: 0.275)
}

/// tvOS's confirmation dialog or alert. The title is centred only when it is all a dialog says. Two buttons sit
/// side by side.
struct TVDialog: View {
    let title: String
    let message: String?
    let actions: [TVMenuAction]
    var isAlert = false
    let dismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()
            let isLeading = isAlert || message != nil
            VStack(alignment: isLeading ? .leading : .center, spacing: 14) {
                VStack(alignment: isLeading ? .leading : .center, spacing: 14) {
                    // Without a message the title is one.
                    Text(title).font(message == nil ? .tv(.body) : .tv(.callout, weight: .bold)).foregroundStyle(.white)
                    if let message {
                        Text(message).font(.tv(.caption1)).foregroundStyle(TVStyle.textSecondary)
                    }
                }
                .multilineTextAlignment(isLeading ? .leading : .center)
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
        Text(action.title).foregroundStyle(isFocused ? action.isDestructive ? .white : .black : action.isDestructive ? .tvDestructive : .white)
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
                .background(Capsule().fill(isDestructive ? .tvDestructive.opacity(isFocused ? 1 : 0.15) : .white.opacity(isFocused ? 1 : 0.06)).padding(isFocused ? -4 : 0))
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 16, y: 10)
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}
#endif
