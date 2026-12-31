import SwiftUI
import TVUIKit

/// Settings (Audio, Subtitles, and Quality when the stream has a choice) or Playback Speed, in columns
/// of tvOS 27 menu rows. Each choice lives in exactly one of the two.
struct OptionsPanel: View {
    let model: PlayerUIModel
    let initialColumn: PlayerPanel.OptionsColumn
    @FocusState private var focus: String?

    static let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    private var engine: any PlayerEngine { model.engine }

    var body: some View {
        HStack(alignment: .top, spacing: 36) {
            if initialColumn == .speed { speedColumn } else { settingsColumns }
        }
        .padding(36)
        .frame(maxWidth: initialColumn == .speed ? 520 : .infinity, alignment: .leading)
        .tvGlass(in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, TVStyle.edge)
        .padding(.bottom, 58)
        .onAppear { focus = defaultFocusID }
        .onChange(of: focus) { _, id in if let id { model.focusedOption = id } }
        .tvDefaultFocus($focus, defaultFocusID)
    }

    /// The row that last had focus, while it exists: an update of the rows can leave focus empty, and a choice can
    /// rebuild the player with this panel.
    private var defaultFocusID: String {
        guard let id = focus ?? model.focusedOption, offers(id) else { return initialFocusID }
        return id
    }

    private func offers(_ id: String) -> Bool {
        if initialColumn == .speed { return Self.rates.contains { "rate-\($0)" == id } }
        return id == "sub-off" || engine.subtitleTracks.contains { "sub-\($0.id)" == id }
            || Self.offersAudioChoice(engine) && engine.audioTracks.contains { "audio-\($0.id)" == id }
            || id == "audio-voices" && model.session.levelsVoices != nil
            || model.session.quality.map { id == "quality-auto" || $0.choices.contains { "quality-\($0.id)" == id } } ?? false
    }

    @ViewBuilder
    private var settingsColumns: some View {
            // Only a real choice gets a column: one track (or none reported) has nothing to pick. Two
            // tracks in the same language, such as one with audio description, still show.
            if Self.offersAudioChoice(engine) || model.session.levelsVoices != nil {
                column("Audio") {
                    if Self.offersAudioChoice(engine) {
                        ForEach(engine.audioTracks) { track in
                            row(id: "audio-\(track.id)", title: Self.trackTitle(track), selected: track.isSelected) {
                                engine.selectAudioTrack(id: track.id)
                            }
                        }
                    }
                    if let levelsVoices = model.session.levelsVoices {
                        row(id: "audio-voices", title: "Level Voices", selected: levelsVoices) {
                            model.session.setLevelsVoices(!levelsVoices)
                        }
                        .padding(.top, Self.offersAudioChoice(engine) ? 24 : 0)
                    }
                }
            }
            column("Subtitles") {
                row(id: "sub-off", title: "Off", selected: engine.subtitleTracks.allSatisfy { !$0.isSelected }) {
                    engine.selectSubtitleTrack(id: nil)
                }
                ForEach(engine.subtitleTracks) { track in
                    row(id: "sub-\(track.id)", title: Self.trackTitle(track), selected: track.isSelected) {
                        engine.selectSubtitleTrack(id: track.id)
                    }
                }
            }
            if let quality = model.session.quality {
                column("Quality") {
                    row(id: "quality-auto", title: "Auto", detail: quality.selectedID == nil ? quality.autoDetail : nil,
                        selected: quality.selectedID == nil) {
                        model.session.selectQuality(id: nil)
                    }
                    ForEach(quality.choices) { choice in
                        row(id: "quality-\(choice.id)", title: choice.title, selected: quality.selectedID == choice.id) {
                            model.session.selectQuality(id: choice.id)
                        }
                    }
                }
            }
    }

    private var speedColumn: some View {
        column("Playback Speed") {
            ForEach(Self.rates, id: \.self) { rate in
                row(id: "rate-\(rate)", title: rate == 1 ? "Normal" : TVFormat.rate(rate), selected: model.session.playbackRate == rate) {
                    model.selectRate(rate)
                }
            }
        }
    }

    private var initialFocusID: String {
        switch initialColumn {
        case .audio where Self.offersAudioChoice(engine):
            return engine.audioTracks.first(where: \.isSelected).map { "audio-\($0.id)" } ?? "sub-off"
        case .audio:
            // No Audio column: land on the subtitle that's playing, as Subtitles does.
            return engine.subtitleTracks.first(where: \.isSelected).map { "sub-\($0.id)" } ?? "sub-off"
        case .subtitles:
            return engine.subtitleTracks.first(where: \.isSelected).map { "sub-\($0.id)" } ?? "sub-off"
        case .speed:
            return "rate-\(model.session.playbackRate)"
        }
    }

    static func offersAudioChoice(_ engine: any PlayerEngine) -> Bool {
        engine.audioTracks.count > 1
    }

    static func trackTitle(_ track: MediaTrack) -> String {
        track.title.isEmpty ? (track.languageCode ?? "Track") : track.title
    }

    private func column<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 25, weight: .semibold))
                .foregroundStyle(.white.opacity(0.66))
                .padding(.leading, 6)
                .padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.vertical) {
                VStack(spacing: 10) {
                    content()
                }
                // Room inside the clip for the focused row's lift (12 pt each side, 4 pt above and below).
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.never)
            // Clipped: a long list scrolls inside the panel instead of drawing past it over the video.
            // Five 66 pt rows with their gaps and lift room, so Playback Speed shows every rate.
            .frame(maxHeight: 390)
            .padding(.horizontal, -14)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .tvFocusSection()
        // The header Text names the column for VoiceOver; a container label as well read it twice.
        .accessibilityElement(children: .contain)
    }

    private func row(id: String, title: String, detail: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            // On the Mac, the focus state can miss that this row has focus.
            model.focusedOption = id
            action()
        } label: {
            HStack {
                HStack(spacing: 60) {
                    Text(title)
                        .lineLimit(1)
                    if let detail {
                        // "Auto · Playing 720p": what adaptive streaming picked right now.
                        Text(detail)
                            .font(.system(size: 23, weight: .medium))
                            .opacity(0.6)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 12)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 24, weight: .bold))
                }
            }
        }
        .tvButtonStyle(TVRowButtonStyle())
        .tvFocused($focus, equals: id)
        .accessibilityIdentifier("player.option.\(id)")
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The Episodes panel's row of cards. It opens on the playing episode at the leading edge, and Up
/// closes it back to the player, since nothing sits above the row.
public struct PlayerEpisodesRow<Item: Identifiable, Card: View>: View where Item.ID: Hashable {
    let model: PlayerUIModel
    let heading: String?
    let items: [Item]
    let currentID: Item.ID?
    let height: CGFloat
    let onSelect: (Item) -> Void
    let isSelectable: (Item) -> Bool
    let card: (Item) -> Card

    @FocusState private var focus: Item.ID?
    @State private var scrollTarget: Item.ID?
    @State private var verticalDrift: CGFloat = 0
    /// Lands focus and re-anchors the row after it opens; cancelled when the row goes away.
    @State private var settleTask: Task<Void, Never>?

    /// - Parameters:
    ///   - height: The row's height, with room above the cards for their focus lift and below for captions.
    ///   - isSelectable: False for a card Select must ignore, such as an episode that hasn't aired: the
    ///     row stays open and nothing else happens. The app dims such cards itself.
    ///   - card: A card label; the row draws it as a borderless button, which lifts it on focus.
    public init(
        model: PlayerUIModel,
        heading: String?,
        items: [Item],
        currentID: Item.ID?,
        height: CGFloat,
        isSelectable: @escaping (Item) -> Bool = { _ in true },
        onSelect: @escaping (Item) -> Void,
        @ViewBuilder card: @escaping (Item) -> Card
    ) {
        self.isSelectable = isSelectable
        self.model = model
        self.heading = heading
        self.items = items
        self.currentID = currentID
        self.height = height
        self.onSelect = onSelect
        self.card = card
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let heading {
                Text(heading)
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.66))
                    .lineLimit(1)
                    .padding(.horizontal, TVStyle.edge)
            }

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 32) {
                    ForEach(items) { item in
                        Button {
                            guard isSelectable(item) else { return }
                            model.finishPanelChoice()
                            onSelect(item)
                        } label: {
                            card(item)
                        }
                        .tvButtonStyle(.borderless)
                        .tvFocused($focus, equals: item.id)
                        .tvMoveCommand { direction in
                            guard direction == .up else { return false }
                            model.closePanel()
                            return true
                        }
                    }
                }
                .scrollTargetLayout()
                // tvOS's focus engine sometimes scrolls this horizontal row 14 pt vertically when focus
                // reaches a card, which moved every card and caption. Undo it, so the row only ever moves
                // sideways.
                .offset(y: verticalDrift)
                .padding(.top, 28)
                .frame(height: height, alignment: .top)
            }
            // Margins (not padding) so the leading-anchored episode lines up with the screen margin.
            .contentMargins(.horizontal, TVStyle.edge, for: .scrollContent)
            .scrollPosition(id: $scrollTarget, anchor: .leading)
            .scrollIndicators(.never)
            .scrollClipDisabled()
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) { verticalDrift = y }
            }
            .frame(height: height)
        }
        .padding(.bottom, 36)
        .tvFocusSection()
        .tvDefaultFocus($focus, currentID)
        .onAppear {
            // Bring the playing episode to the leading edge first; its card only exists once the lazy row
            // has scrolled there, so focus follows a beat later.
            scrollTarget = currentID
            focus = currentID
            settleTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                // Only when focus didn't land: a quick Right in the meantime stays where it went.
                if focus == nil { focus = currentID }
                // The lazy row first placed the card from estimated widths, and the focus engine then
                // nudged it, so it opened a few points further left each time. Once focus has settled,
                // put it back on the margin, unless the viewer has already moved on.
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, focus == currentID else { return }
                var instant = Transaction()
                instant.disablesAnimations = true
                // A changed position is what scrolls: clear it, then set it again a frame later.
                withTransaction(instant) { scrollTarget = nil }
                try? await Task.sleep(for: .milliseconds(16))
                // A Right during that frame moved on: leave the row where the viewer took it.
                guard !Task.isCancelled, focus == currentID else { return }
                withTransaction(instant) { scrollTarget = currentID }
            }
        }
        .onDisappear { settleTask?.cancel() }
    }
}
