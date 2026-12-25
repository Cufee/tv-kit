import SwiftUI

/// Pages pushed over a root, cross-fading as tvOS does. Back pops the top one and returns focus to the
/// control that opened it. Pages underneath stay alive, so they keep their scroll and focus.
public struct TVNavigationStack<Page: Hashable, Root: View, Destination: View>: View {
    @Binding var path: [Page]
    let root: Root
    let destination: (Page) -> Destination
    #if os(macOS)
    @Environment(\.tvFocusLayer) private var layer
    /// What had focus when each page opened.
    @State private var openers: [Weak<FocusControl>] = []
    #endif

    public init(path: Binding<[Page]>, @ViewBuilder root: () -> Root, @ViewBuilder destination: @escaping (Page) -> Destination) {
        _path = path
        self.root = root()
        self.destination = destination
    }

    public var body: some View {
        #if os(tvOS)
        NavigationStack(path: $path) {
            root.navigationDestination(for: Page.self, destination: destination)
        }
        #else
        ZStack {
            page(root, isTop: path.isEmpty)
            ForEach(Array(path.enumerated()), id: \.offset) { depth, item in
                page(destination(item), isTop: depth == path.count - 1).id(item)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.4), value: path)
        .modifier(BackHandlerModifier(.pop) {
            guard !path.isEmpty else { return false }
            path.removeLast()
            return true
        })
        .onChange(of: path.count) { before, now in
            if now > before {
                openers += Array(repeating: Weak(TVFocusEngine.shared.pageFocus(onLayer: layer)), count: now - before)
            } else if now < openers.count {
                TVFocusEngine.shared.willReturn(to: openers[now].value)
                openers.removeSubrange(now...)
            }
        }
        #endif
    }

    #if os(macOS)
    private func page(_ content: some View, isTop: Bool) -> some View {
        ActivePage(isShowing: isTop, content: content)
    }
    #endif
}

#if os(macOS)
struct Weak<Value: AnyObject> {
    weak var value: Value?
    init(_ value: Value?) { self.value = value }
}

/// A page that stays built, unseen and out of focus's reach, while another shows.
struct ActivePage<Content: View>: View {
    let isShowing: Bool
    let content: Content
    @Environment(\.tvFocusActive) private var isActive

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(isShowing ? 1 : 0)
            .environment(\.tvFocusActive, isActive && isShowing)
            .transformPreference(TabBarHiddenKey.self) { if !isShowing { $0 = false } }
            .accessibilityHidden(!isShowing)
    }
}
#endif
