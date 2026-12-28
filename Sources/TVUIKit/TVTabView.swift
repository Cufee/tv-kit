import SwiftUI

/// One tab of a `TVTabView`.
public struct TVTab<ID: Hashable>: Identifiable {
    public let id: ID
    let title: String
    let systemImage: String
    let isSearch: Bool

    /// - Parameter isSearch: Whether this is the system's search tab. Put it last.
    public init(_ title: String, systemImage: String, id: ID, isSearch: Bool = false) {
        (self.title, self.systemImage, self.id, self.isSearch) = (title, systemImage, id, isSearch)
    }
}

/// tvOS's tab bar: a glass capsule over the page. Moving along it switches pages, scrolling a page down
/// hides it, and Back in a page returns to it.
public struct TVTabView<ID: Hashable, Page: View>: View {
    @Binding var selection: ID
    let tabs: [TVTab<ID>]
    let page: (ID) -> Page

    public init(selection: Binding<ID>, tabs: [TVTab<ID>], @ViewBuilder page: @escaping (ID) -> Page) {
        _selection = selection
        self.tabs = tabs
        self.page = page
    }

    #if os(tvOS)
    public var body: some View {
        TabView(selection: $selection) {
            ForEach(tabs) { tab in
                Tab(tab.title, systemImage: tab.systemImage, value: tab.id, role: tab.isSearch ? .search : nil) { page(tab.id) }
            }
        }
    }
    #else
    @State private var opened: Set<ID> = []
    @State private var bar = FocusSection()
    @State private var pages = FocusSection()

    @State private var isPageCovering = false

    private var isHidden: Bool { isPageCovering || TVFocusEngine.shared.scroller.isPageScrolled }

    public var body: some View {
        ZStack(alignment: .top) {
            // From just under the bar, so that Down reaches a page with nothing right below the tab.
            ViewAnchor { pages.anchor = $0 }
                .padding(.top, TVTabBarMetrics.top + TVTabBarMetrics.height - TVStyle.safeArea.top)
            // In a stack of their own, so that one answer comes back from all pages, not one from each.
            ZStack {
                ForEach(tabs.filter { opened.contains($0.id) || $0.id == selection }) { tab in
                    ActivePage(isShowing: tab.id == selection, content: page(tab.id))
                }
            }
            .safeAreaPadding(.top, TVTabBarMetrics.pageTop - TVStyle.safeArea.top)
            .environment(\.focusSection, pages)
            .onPreferenceChange(TabBarHiddenKey.self) { isPageCovering = $0 }

            HStack(spacing: 6) {
                ForEach(tabs) { tab in
                    Button { selection = tab.id } label: {
                        Label(tab.title, systemImage: tab.systemImage)
                    }
                    .tvButtonStyle(TabStyle(isSelected: tab.id == selection) {
                        // Not for focus placed at launch, which must leave the app's own choice alone.
                        if TVFocusEngine.shared.hasUserInput { selection = tab.id }
                    })
                    .tvSectionEntry(tab.id == selection)
                }
            }
            .padding(8)
            .tvGlass(in: Capsule())
            .transformEnvironment(\.controlActions) { $0.isNavigation = true }
            .environment(\.focusSection, bar)
            .environment(\.tvFocusActive, !isPageCovering)
            .frame(maxWidth: .infinity)
            .background(ViewAnchor { bar.anchor = $0 })
            .padding(.top, TVTabBarMetrics.top - TVStyle.safeArea.top)
            .offset(y: isHidden ? -(TVTabBarMetrics.top + TVTabBarMetrics.height + 20) : 0)
            .animation(.easeInOut(duration: 0.3), value: isHidden)
        }
        .modifier(BackHandlerModifier(.tabBar) {
            guard TVFocusEngine.shared.focus(section: bar) else { return false }
            TVFocusEngine.shared.scroller.scrollPageToTop()
            return true
        })
        .onChange(of: selection, initial: true) { _, tab in opened.insert(tab) }
    }
    #endif
}

extension View {
    /// Takes the tab bar away while this page shows, such as one pushed over a tab.
    public func tvHidesTabBar() -> some View {
        #if os(tvOS)
        toolbar(.hidden, for: .tabBar)
        #else
        preference(key: TabBarHiddenKey.self, value: true)
        #endif
    }
}

#if os(macOS)
struct TabBarHiddenKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

enum TVTabBarMetrics {
    static let top: CGFloat = 46
    static let height: CGFloat = 68
    /// Where a page's content starts under the bar.
    static let pageTop: CGFloat = 157
}

private struct TabLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7.5) {
            configuration.icon.font(.system(size: 28, weight: .bold))
            configuration.title
        }
    }
}

private struct TabStyle: ButtonStyle {
    let isSelected: Bool
    let onFocus: () -> Void
    func makeBody(configuration: Configuration) -> some View {
        StyledBody(label: configuration.label, isSelected: isSelected, onFocus: onFocus)
    }

    private struct StyledBody<Label: View>: View {
        let label: Label
        let isSelected: Bool
        let onFocus: () -> Void
        @TVControlFocus private var isFocused

        var body: some View {
            label
                .labelStyle(TabLabelStyle())
                .font(.tv(.caption1, weight: .bold))
                .foregroundStyle(isFocused ? .black : .white)
                .padding(.horizontal, 32)
                .frame(height: 52)
                .background(Capsule().fill(isFocused ? Color(white: 0.91) : .white.opacity(isSelected ? 0.1 : 0)).padding(isFocused ? -4 : 0))
                .animation(TVStyle.focusSpring, value: isFocused)
                .onChange(of: isFocused) { _, focused in if focused, !isSelected { onFocus() } }
        }
    }
}
#endif
