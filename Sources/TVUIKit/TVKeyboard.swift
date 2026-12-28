import SwiftUI

public extension View {
    /// A search field over this content. On the Mac it is tvOS's: a line of text above a one-row keyboard.
    /// It scrolls away with the content when applied inside a scroll view.
    /// - Parameter suggestions: Queries offered in a row under the keyboard. Choosing one makes it the text.
    func tvSearchable(text: Binding<String>, prompt: String, suggestions: [String] = []) -> some View {
        #if os(tvOS)
        searchable(text: text, prompt: Text(prompt))
            .searchSuggestions { ForEach(suggestions, id: \.self) { Text($0).searchCompletion($0) } }
        #else
        modifier(SearchField(text: text, prompt: prompt, suggestions: suggestions))
        #endif
    }
}

/// A line of text the viewer types. On the Mac, as on tvOS, Select opens a full-screen keyboard, whose
/// "next" goes on to the text field below this one.
public struct TVTextField: View {
    let title: String
    @Binding var text: String
    let isSecure: Bool

    public init(_ title: String, text: Binding<String>, isSecure: Bool = false) {
        self.title = title
        _text = text
        self.isSecure = isSecure
    }

    #if os(tvOS)
    public var body: some View {
        if isSecure { SecureField(title, text: $text) } else { TextField(title, text: $text) }
    }
    #else
    @State private var field = EntryField()
    @State private var isTyping = false
    @Environment(\.tvFocusActive) private var isActive
    @Environment(\.tvFocusLayer) private var layer

    public var body: some View {
        let _ = (field.title, field.text, field.isSecure) = (title, $text, isSecure)
        let _ = (field.isActive, field.layer) = (isActive, layer)
        Button { isTyping = true } label: {
            Text(text.isEmpty ? title : isSecure ? EntryField.dots(text) : text).lineLimit(1)
        }
        .tvButtonStyle(FieldStyle(isEmpty: text.isEmpty))
        .background(ViewAnchor { field.anchor = $0 })
        .onAppear { EntryField.all.append(field) }
        .onDisappear { EntryField.all.removeAll { $0 === field } }
        .accessibilityLabel(title)
        .accessibilityValue(isSecure ? "" : text)
        .tvPresentation(isPresented: $isTyping) { TextEntry(field: field) { isTyping = false } }
    }
    #endif
}

#if os(macOS)
/// A text field on screen, for "next" to find the one after it.
@MainActor
private final class EntryField {
    static var all: [EntryField] = []

    var title = ""
    var text = Binding.constant("")
    var isSecure = false
    /// False on a page that another one hides.
    var isActive = true
    var layer = 0
    weak var anchor: NSView?

    /// `field` and those under it, in order.
    static func from(_ field: EntryField) -> [EntryField] {
        func top(_ field: EntryField) -> CGFloat { field.anchor.map { TVFocusEngine.frame(of: $0).minY } ?? .infinity }
        let sorted = all.filter { $0.anchor?.window != nil && $0.isActive && $0.layer == field.layer }.sorted { top($0) < top($1) }
        return Array(sorted.drop { $0 !== field })
    }

    static func dots(_ text: String) -> String { String(repeating: "●", count: text.count) }
}

private struct FieldStyle: ButtonStyle {
    let isEmpty: Bool

    func makeBody(configuration: Configuration) -> some View { Field(label: configuration.label, isEmpty: isEmpty) }

    private struct Field<Label: View>: View {
        let label: Label
        let isEmpty: Bool
        @TVControlFocus private var isFocused

        var body: some View {
            label
                .font(.tv(.body))
                .foregroundStyle((isFocused ? Color.black : .white).opacity(isEmpty ? (isFocused ? 0.25 : 0.4) : 1))
                .padding(.horizontal, 30)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 71)
                .background {
                    Capsule().fill(isFocused ? Color(white: 0.91) : .black.opacity(0.35))
                        .padding(isFocused ? -4 : 0)
                        .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 20, y: 12)
                }
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}

// MARK: - Full-screen entry

private struct TextEntry: View {
    let close: () -> Void
    @State private var fields: [EntryField]
    @State private var index = 0

    init(field: EntryField, close: @escaping () -> Void) {
        self.close = close
        _fields = State(initialValue: EntryField.from(field))
    }

    var body: some View {
        if fields.indices.contains(index) {
            let field = fields[index]
            Page(title: field.title, text: field.text, isSecure: field.isSecure, isLast: index == fields.count - 1) {
                if index == fields.count - 1 { close() } else { index += 1 }
            }
            .id(index)
        }
    }

    private struct Page: View {
        let title: String
        @Binding var text: String
        let isSecure: Bool
        let isLast: Bool
        let finish: () -> Void
        @State private var layout = KeyLayout.lower
        @FocusState private var firstKeyHasFocus: Bool

        var body: some View {
            VStack(spacing: 0) {
                Text(title)
                    .font(.tv(.title2))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(height: 69)
                    .padding(.top, 221)
                Text(isSecure ? EntryField.dots(text) : text)
                    .font(.system(size: 48, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .padding(.horizontal, 30)
                    .frame(width: 600, height: 70, alignment: .leading)
                    .background(.white.opacity(0.03), in: Capsule())
                    .padding(.top, 70)
                KeyRow(keys: layout.keys, showsLayoutKey: false, pitch: 54, text: $text, layout: $layout, firstKey: $firstKeyHasFocus)
                    .modifier(EntryRow())
                    .padding(.top, 32)
                HStack(spacing: 0) {
                    ForEach(Array("1234567890.-_!@#$%^&*"), id: \.self) { key in
                        CharacterKey(key: key, width: 54) { text.append(key) }
                    }
                }
                // The system's row is as wide as if it had a key more.
                .padding(.trailing, 22)
                .modifier(EntryRow())
                .padding(.top, 14)
                HStack(spacing: 0) {
                    ForEach([KeyLayout.upper, .lower, .symbols], id: \.self) { choice in
                        Button(choice.title) { layout = choice }.tvButtonStyle(LayoutStyle(isSelected: choice == layout))
                    }
                }
                .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .modifier(EntryRow())
                .padding(.top, 24)
                Button(isLast ? "done" : "next", action: finish)
                    .tvButtonStyle(FinishStyle())
                    .modifier(EntryRow())
                    .padding(.top, 112)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            .background { Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.85)).ignoresSafeArea() }
            .tvPlayPauseCommand { layout = layout == .lower ? .upper : .lower }
            // "next" leaves focus on a button of the page before.
            .onAppear { firstKeyHasFocus = true }
            .modifier(TypedText(text: $text))
        }
    }
}

/// Reached from every key above and below, though the rows are centered and differ in width.
private struct EntryRow: ViewModifier {
    func body(content: Content) -> some View { content.frame(maxWidth: .infinity).tvFocusSection() }
}

private struct LayoutStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View { Segment(label: configuration.label, isSelected: isSelected) }

    private struct Segment<Label: View>: View {
        let label: Label
        let isSelected: Bool
        @TVControlFocus private var isFocused

        var body: some View {
            label
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(isFocused ? .black : .white.opacity(isSelected ? 1 : 0.5))
                .frame(width: 98.5, height: 60)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(white: 0.91))
                        .padding(-8)
                        .shadow(color: .black.opacity(0.4), radius: 12, y: 8)
                        .opacity(isFocused ? 1 : 0)
                }
                .zIndex(isFocused ? 1 : 0)
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}

private struct FinishStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Pill(label: configuration.label) }

    private struct Pill<Label: View>: View {
        let label: Label
        @TVControlFocus private var isFocused

        var body: some View {
            label
                .font(.tv(.body))
                .foregroundStyle(isFocused ? .black : .white)
                .padding(.horizontal, 30)
                .frame(height: 58)
                .background(Capsule().fill(isFocused ? Color(white: 0.91) : .white.opacity(0.1)))
                .scaleEffect(isFocused ? 1.08 : 1)
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}

// MARK: - Search

private struct SearchField: ViewModifier {
    @Binding var text: String
    let prompt: String
    let suggestions: [String]
    @State private var layout = KeyLayout.lower
    @State private var height: CGFloat = 256
    @State private var scrolled: CGFloat = 0
    @FocusState private var firstKeyHasFocus: Bool
    @FocusState private var focusedSuggestion: String?

    /// What the focused suggestion would add to the text.
    private var completion: Substring {
        guard let focusedSuggestion, let typed = focusedSuggestion.range(of: text, options: [.anchored, .caseInsensitive]) else { return "" }
        return focusedSuggestion[typed.upperBound...]
    }

    func body(content: Content) -> some View {
        ZStack(alignment: .top) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaPadding(.top, height)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { scrolled = $1 }
            // Laid out from the screen's edges, wherever it is applied, and scrolls away with the results.
            field
                .transformEnvironment(\.controlActions) { $0.isPageHeader = true }
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
                .ignoresSafeArea(edges: .horizontal)
                .offset(y: -scrolled)
        }
        .tvPlayPauseCommand { layout = layout.next }
        .modifier(TypedText(text: $text))
    }

    private var field: some View {
        VStack(spacing: 0) {
            HStack(spacing: 40) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 57, weight: .bold))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(width: 56)
                Text("\(Text(text).foregroundStyle(.white.opacity(0.5)))\(text.isEmpty ? prompt[...] : completion)")
                    .font(.tv(.title2, weight: .bold))
                    .foregroundStyle(.white.opacity(0.3))
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, TVStyle.edge + 24)
            .frame(height: 70)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(prompt)
            .accessibilityValue(text)

            KeyRow(keys: layout.keys, showsLayoutKey: true, pitch: layout == .symbols ? 46 : 54, text: $text, layout: $layout, firstKey: $firstKeyHasFocus)
                .frame(maxWidth: .infinity)
                .tvFocusSection()
                .padding(.top, 34.5)
            if suggestions.isEmpty {
                Rectangle().fill(.white.opacity(0.3))
                    .frame(height: 1)
                    .padding(.horizontal, TVStyle.edge)
                    .padding(.top, 46)
                    .padding(.bottom, 28)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 22) {
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button(suggestion) { text = suggestion }
                                .tvButtonStyle(SuggestionStyle(suggestion: suggestion, typed: text))
                                .tvFocused($focusedSuggestion, equals: suggestion)
                        }
                    }
                    .padding(.horizontal, TVStyle.edge)
                }
                .scrollIndicators(.never)
                .scrollClipDisabled()
                .tvFocusSection()
                .padding(.top, 42)
                .padding(.bottom, 41)
            }
        }
    }
}

private struct SuggestionStyle: ButtonStyle {
    let suggestion: String
    let typed: String

    func makeBody(configuration: Configuration) -> some View { Chip(suggestion: suggestion, typed: typed) }

    private struct Chip: View {
        let suggestion: String
        let typed: String
        @TVControlFocus private var isFocused

        /// The part that matches what the viewer typed stands out.
        private var label: AttributedString {
            var label = AttributedString(suggestion)
            label.foregroundColor = isFocused ? .black : .white.opacity(0.55)
            if !isFocused, let match = label.range(of: typed, options: .caseInsensitive) { label[match].foregroundColor = .white }
            return label
        }

        var body: some View {
            Text(label)
                .font(.tv(.headline))
                .lineLimit(1)
                .padding(.horizontal, 25)
                .frame(height: 66)
                .background(Capsule().fill(isFocused ? Color(white: 0.91) : .white.opacity(0.16)))
                .scaleEffect(isFocused ? TVStyle.capsuleLift : 1)
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 20, y: 12)
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}

// MARK: - Keys

private enum KeyLayout: Hashable {
    case lower, upper, numbers, symbols

    var keys: [Character] {
        switch self {
        case .lower: Array("abcdefghijklmnopqrstuvwxyz")
        case .upper: Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        case .numbers: Array("1234567890")
        case .symbols: Array("`'\";:~=*+-_,.?!@#$%^&|/\\()[]{}<>")
        }
    }

    var title: String {
        switch self {
        case .lower: "abc"
        case .upper: "ABC"
        case .numbers: "123"
        case .symbols: "#+="
        }
    }

    /// The one-row keyboard goes round letters, numbers and symbols.
    var next: KeyLayout {
        switch self {
        case .lower, .upper: .numbers
        case .numbers: .symbols
        case .symbols: .lower
        }
    }
}

/// tvOS's row of keys: a layout key, Space, the characters, Delete.
private struct KeyRow: View {
    let keys: [Character]
    let showsLayoutKey: Bool
    let pitch: CGFloat
    @Binding var text: String
    @Binding var layout: KeyLayout
    let firstKey: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 0) {
            if showsLayoutKey {
                Button(layout.next.title) { layout = layout.next }
                    .tvButtonStyle(WordStyle(width: 59, size: 20))
                    .frame(width: 89, alignment: .leading)
            }
            Button("SPACE") { text.append(" ") }
                .tvButtonStyle(WordStyle(width: 89, size: 18))
                .padding(.trailing, showsLayoutKey ? 30 : 14.5)
                .padding(.leading, showsLayoutKey ? 0 : -14.5)
            ForEach(keys, id: \.self) { key in
                if key == keys.first {
                    CharacterKey(key: key, width: pitch) { text.append(key) }.tvFocused(firstKey).tvDefaultFocus()
                } else {
                    CharacterKey(key: key, width: pitch) { text.append(key) }
                }
            }
            Button { if !text.isEmpty { text.removeLast() } } label: {
                Image(systemName: "delete.left.fill").accessibilityLabel("Delete")
            }
            .tvButtonStyle(CharacterStyle(width: 74, size: 36, inset: 20))
        }
        .frame(height: 64)
    }
}

private struct CharacterKey: View {
    let key: Character
    let width: CGFloat
    let type: () -> Void

    var body: some View {
        Button(String(key), action: type).tvButtonStyle(CharacterStyle(width: width, size: 48))
    }
}

private struct CharacterStyle: ButtonStyle {
    let width: CGFloat
    let size: CGFloat
    /// Moves the glyph and its platter toward the trailing edge.
    var inset: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
        Key(label: configuration.label, width: width, size: size, inset: inset, isPressed: configuration.isPressed)
    }

    private struct Key<Label: View>: View {
        let label: Label
        let width: CGFloat
        let size: CGFloat
        let inset: CGFloat
        let isPressed: Bool
        @TVControlFocus private var isFocused

        var body: some View {
            label
                .font(.system(size: size))
                .foregroundStyle(isFocused ? .black : .white.opacity(0.5))
                .scaleEffect(isFocused ? 1.1 : 1)
                .background {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color(white: 0.91))
                        .frame(width: 66, height: 76)
                        .shadow(color: .black.opacity(0.5), radius: 12, y: 8)
                        .opacity(isFocused ? 1 : 0)
                }
                .padding(.leading, inset)
                .frame(width: width, height: 64)
                .zIndex(isFocused ? 1 : 0)
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}

/// Space and the layout key: a grey cap with a word on it, outlined when focused.
private struct WordStyle: ButtonStyle {
    let width: CGFloat
    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View { Cap(label: configuration.label, width: width, size: size) }

    private struct Cap<Label: View>: View {
        let label: Label
        let width: CGFloat
        let size: CGFloat
        @TVControlFocus private var isFocused

        var body: some View {
            label
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(isFocused ? .white : .black)
                .frame(width: width, height: 38)
                .background {
                    if isFocused {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(.black)
                            .strokeBorder(.white, lineWidth: 5)
                            .padding(.horizontal, -10)
                            .padding(.vertical, -8.5)
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.5))
                    }
                }
                .frame(height: 64)
                .zIndex(isFocused ? 1 : 0)
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}

/// A real keyboard types into `text` while this shows and nothing covers it.
private struct TypedText: ViewModifier {
    @Binding var text: String
    @Environment(\.tvFocusActive) private var isActive
    @Environment(\.tvFocusLayer) private var layer
    @State private var id = UUID()

    private struct Listener { let id: UUID, layer: Int, type: (String) -> Void }
    /// The newest last: a page that opens starts listening before the one it hides stops.
    @MainActor private static var listeners: [Listener] = []

    func body(content: Content) -> some View {
        content
            .onChange(of: isActive, initial: true) { _, isActive in if isActive { listen() } else { stop() } }
            .onDisappear { stop() }
    }

    private func listen() {
        stop()
        Self.listeners.append(Listener(id: id, layer: layer) { typed in
            if typed == "\u{7f}" {
                if !text.isEmpty { text.removeLast() }
            } else if !typed.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
                text += typed
            }
        })
        TVRemoteInput.onText = { typed in
            Self.listeners.last { $0.layer == TVFocusEngine.shared.topLayer }?.type(typed)
        }
    }

    private func stop() {
        Self.listeners.removeAll { $0.id == id }
        if Self.listeners.isEmpty { TVRemoteInput.onText = nil }
    }
}
#endif
