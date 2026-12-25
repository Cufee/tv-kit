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
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                Button { selection = option.value } label: {
                    Text(option.title)
                }
                .tvButtonStyle(SegmentStyle(titles: options.map(\.title), isSelected: option.value == selection) {
                    if TVFocusEngine.shared.hasUserInput { selection = option.value }
                })
                .tvSectionEntry(option.value == selection)
                .accessibilityAddTraits(option.value == selection ? .isSelected : [])
            }
        }
        .frame(height: 84)
        .tvGlass(in: Capsule())
        .tvFocusSection()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        #endif
    }
}

#if os(macOS)
private struct SegmentStyle: ButtonStyle {
    /// Every segment's title, to size this one by the longest.
    let titles: [String]
    let isSelected: Bool
    let onFocus: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        Segment(label: configuration.label, titles: titles, isSelected: isSelected, onFocus: onFocus)
    }

    private struct Segment<Label: View>: View {
        let label: Label
        let titles: [String]
        let isSelected: Bool
        let onFocus: () -> Void
        @TVControlFocus private var isFocused

        var body: some View {
            ZStack {
                ForEach(titles, id: \.self) { Text($0).hidden() }
                label.foregroundStyle(isFocused ? .black : .white)
            }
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
