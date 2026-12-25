import SwiftUI

/// A settings list made of SwiftUI's own controls. On the Mac, buttons, toggles and `LabeledContent`
/// inside become tvOS's rows, and a row that isn't a control is one focus skips.
public struct TVList<Content: View>: View {
    let title: String?
    let style: TVListStyle
    let content: Content
    #if os(macOS)
    @State private var isScrolled = false
    #endif

    /// - Parameter title: Shown above the list, for a page opened from another. Rows fade out under it.
    public init(_ title: String? = nil, style: TVListStyle = .grouped, @ViewBuilder content: () -> Content) {
        (self.title, self.style) = (title, style)
        self.content = content()
    }

    public var body: some View {
        #if os(tvOS)
        Group {
            switch style {
            case .grouped: List { content }.listStyle(.grouped)
            case .plain: List { content }
            }
        }
        .modifier(PageTitle(title: title))
        #else
        if let title {
            VStack(spacing: 23) {
                Text(title)
                    .font(.tv(.title2, weight: .bold))
                    .foregroundStyle(.white.opacity(0.25))
                    .lineLimit(1)
                    .fixedSize()
                    .frame(height: 67)
                    .accessibilityAddTraits(.isHeader)
                list
                    .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { isScrolled = $1 }
                    .mask {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.black.opacity(isScrolled ? 0 : 1), .black], startPoint: .top, endPoint: .bottom)
                                .frame(height: 83)
                                // The first row grows past the top when focused.
                                .padding(.top, isScrolled ? 0 : -40)
                            Rectangle()
                        }
                        .padding(.horizontal, -80)
                        .padding(.bottom, -80)
                        .animation(.easeOut(duration: 0.2), value: isScrolled)
                    }
            }
            .padding(.top, 55)
        } else {
            list
        }
        #endif
    }

    #if os(macOS)
    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Group(sections: content) { sections in
                    ForEach(sections) { section in
                        SectionRows(section: section, isFirst: section.id == sections.first?.id)
                    }
                }
            }
            .padding(.bottom, style == .plain ? 14 : 37)
        }
        .environment(\.listStyle, style)
        .scrollIndicators(.never)
        // Focused rows grow past the edges.
        .scrollClipDisabled()
        .tvButtonStyle(RowStyle())
        .toggleStyle(SwitchStyle())
        .labeledContentStyle(ValueStyle())
    }
    #endif
}

/// tvOS's two looks for a list.
public enum TVListStyle: Sendable {
    /// Rows on platters, with small headers.
    case grouped
    /// The look a `List` has by default: rows without platters, with larger headers.
    case plain
}

#if os(tvOS)
private struct PageTitle: ViewModifier {
    let title: String?
    func body(content: Content) -> some View {
        if let title { content.navigationTitle(title) } else { content }
    }
}
#endif

public struct TVListSection<Content: View>: View {
    let title: String?
    let footer: String?
    let content: Content

    public init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        (self.title, self.footer) = (title, footer)
        self.content = content()
    }

    public var body: some View {
        Section { content } header: {
            if let title { Text(title) }
        } footer: {
            if let footer { Text(footer) }
        }
    }
}

public extension View {
    /// Marks a row that opens a page. `NavigationLink` draws its own mark on tvOS.
    func tvListChevron() -> some View {
        #if os(tvOS)
        self
        #else
        environment(\.rowHasChevron, true)
        #endif
    }

    /// Makes a toggle's row as high as the others; tvOS's own are 13 pt higher.
    func tvListCompactToggle() -> some View {
        #if os(tvOS)
        listRowInsets(EdgeInsets(top: -0.5, leading: 17, bottom: -0.5, trailing: 20))
        #else
        environment(\.toggleHeight, RowMetrics.height)
        #endif
    }
}

#if os(macOS)
private enum RowMetrics {
    static let height: CGFloat = 66
    static let toggleHeight: CGFloat = 79
    static let gap: CGFloat = 14
    static let inset: CGFloat = 20
    static let verticalInset: CGFloat = 6
}

private extension EnvironmentValues {
    @Entry var listStyle = TVListStyle.grouped
    @Entry var rowHasChevron = false
    @Entry var toggleHeight = RowMetrics.toggleHeight
    /// The least height of the row a control fills.
    @Entry var rowHeight = RowMetrics.height
}

private struct SectionRows: View {
    let section: SectionConfiguration
    let isFirst: Bool
    @Environment(\.listStyle) private var style

    var body: some View {
        switch style {
        case .grouped:
            if section.header.isEmpty {
                Color.clear.frame(height: isFirst ? 35 : 28)
            } else {
                section.header
                    .textCase(.uppercase)
                    .modifier(CaptionText())
                    .padding(.top, isFirst ? 6 : 27)
                    .padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            rows
            section.footer
                .modifier(CaptionText())
                .padding(.top, 20)
        case .plain:
            VStack(alignment: .leading, spacing: 0) {
                section.header
                    .font(.tv(.headline, weight: .medium))
                    .foregroundStyle(.white.opacity(0.3))
                    .padding(.horizontal, RowMetrics.inset)
                    .accessibilityAddTraits(.isHeader)
                rows
                section.footer
                    .font(.tv(.body))
                    .tvLineSpacing(.body)
                    .foregroundStyle(.white)
                    .padding(.horizontal, RowMetrics.inset)
                    .padding(.vertical, 7)
                    .padding(.top, RowMetrics.gap)
            }
            .padding(.top, isFirst ? -2.5 : RowMetrics.gap)
        }
    }

    private var rows: some View {
        VStack(spacing: RowMetrics.gap) {
            ForEach(section.content) { row in
                row
                    .font(.tv(.body))
                    .foregroundStyle(.white)
                    .padding(.horizontal, RowMetrics.inset)
                    .padding(.vertical, RowMetrics.verticalInset)
                    .frame(maxWidth: .infinity, minHeight: RowMetrics.height, alignment: .leading)
                    .background(.white.opacity(style == .grouped ? 0.097 : 0),
                                in: RoundedRectangle(cornerRadius: RowMetrics.height / 2, style: .continuous))
            }
        }
    }
}

private struct CaptionText: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.tv(.body, weight: .regular))
            .foregroundStyle(.white.opacity(0.36))
            .padding(.horizontal, RowMetrics.inset)
    }
}

private struct RowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        @TVControlFocus private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.rowHasChevron) private var hasChevron
        @Environment(\.rowHeight) private var height

        var body: some View {
            HStack(spacing: 0) {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                if hasChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 23, weight: .semibold))
                        .opacity(0.35)
                        .padding(.leading, 60)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(configuration.role == .destructive ? .red : isFocused ? .black : .white)
            .opacity(isEnabled ? 1 : 0.4)
            .frame(minHeight: height - 2 * RowMetrics.verticalInset)
            .scaleEffect(isFocused ? 1.01 : 1)
            .background {
                RoundedRectangle(cornerRadius: RowMetrics.height / 2 + 4, style: .continuous)
                    .fill(.white)
                    .shadow(color: .black.opacity(0.4), radius: 20, y: 12)
                    .padding(.horizontal, -RowMetrics.inset - 4)
                    .padding(.vertical, -RowMetrics.verticalInset - 4)
                    .opacity(isFocused ? 1 : 0)
            }
            .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}

private struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Switch(configuration: configuration) }

    private struct Switch: View {
        let configuration: ToggleStyleConfiguration
        @Environment(\.toggleHeight) private var height

        var body: some View {
            Button { configuration.isOn.toggle() } label: {
                LabeledContent { Text(configuration.isOn ? "On" : "Off") } label: { configuration.label }
            }
            .environment(\.rowHeight, height)
            .accessibilityAddTraits(.isToggle)
        }
    }
}

private struct ValueStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 20) {
            configuration.label
            Spacer(minLength: 0)
            configuration.content.opacity(0.6)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}
#endif
