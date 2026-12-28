import SwiftUI

/// A row of choices in one capsule, such as a sort order or a show's seasons. Moving along it selects.
/// Segments are equally wide: as wide as the longest title with `fixedSize()`, else sharing the width given.
public struct TVSegmentedPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    /// - Parameter title: What is being chosen, for VoiceOver.
    public init(_ title: String, selection: Binding<Value>, options: [(value: Value, title: String)]) {
        self.title = title
        _selection = selection
        self.options = options
    }

    public var body: some View {
        #if os(tvOS)
        Picker(title, selection: $selection) {
            ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
        }
        .pickerStyle(.segmented)
        #else
        EqualWidths {
            ForEach(options, id: \.value) { option in
                Button { selection = option.value } label: {
                    Text(option.title)
                }
                .tvButtonStyle(SegmentStyle(isSelected: option.value == selection) {
                    if TVFocusEngine.shared.hasUserInput { selection = option.value }
                })
                .tvSectionEntry(option.value == selection)
                .accessibilityAddTraits(option.value == selection ? .isSelected : [])
            }
        }
        .frame(height: 84)
        .tvGlass(in: Capsule())
        .tvFocusSection(ownsNestedEntries: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        #endif
    }
}

#if os(macOS)
/// A row of views as wide as the widest, or sharing the width given.
private struct EqualWidths: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout CGFloat?) -> CGSize {
        let width = proposal.width ?? widest(of: subviews, &cache) * CGFloat(subviews.count)
        return CGSize(width: width, height: proposal.height ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout CGFloat?) {
        let size = CGSize(width: bounds.width / CGFloat(max(1, subviews.count)), height: bounds.height)
        for (i, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + CGFloat(i) * size.width, y: bounds.minY), proposal: ProposedViewSize(size))
        }
    }

    func makeCache(subviews: Subviews) -> CGFloat? { nil }

    private func widest(of subviews: Subviews, _ cache: inout CGFloat?) -> CGFloat {
        let width = cache ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        cache = width
        return width
    }
}

private struct SegmentStyle: ButtonStyle {
    let isSelected: Bool
    let onFocus: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        Segment(label: configuration.label, isSelected: isSelected, onFocus: onFocus)
    }

    private struct Segment<Label: View>: View {
        let label: Label
        let isSelected: Bool
        let onFocus: () -> Void
        @TVControlFocus private var isFocused

        var body: some View {
            label
                .foregroundStyle(isFocused ? .black : .white)
                .font(.tv(.body, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 23.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scaleEffect(isFocused ? 1.04 : 1)
                .background {
                    Capsule().fill(isFocused ? Color(white: 0.91) : .white.opacity(isSelected ? 0.2 : 0))
                        .padding(.horizontal, isFocused ? 5 : 9)
                        .padding(.vertical, isFocused ? 5 : 9)
                        .shadow(color: .black.opacity(isFocused ? 0.3 : 0), radius: 16, y: 8)
                }
                .animation(TVStyle.focusSpring, value: isFocused)
                .animation(TVStyle.focusSpring, value: isSelected)
                .onChange(of: isFocused) { _, focused in if focused, !isSelected { onFocus() } }
        }
    }
}
#endif
