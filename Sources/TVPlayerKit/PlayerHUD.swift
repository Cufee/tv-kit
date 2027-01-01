import SwiftUI
import TVUIKit

/// The bar: titles at the left, transport buttons at the right, the timeline under both.
struct PlayerHUD: View {
    let model: PlayerUIModel
    let titles: PlayerTitles
    @FocusState private var focus: Target?
    /// The circle whose name shows; it outlives focus by a moment so a move between circles doesn't blink.
    @State private var namedTarget: Target?
    @State private var lastNameCenterX: CGFloat = 0
    @State private var nameHideTask: Task<Void, Never>?
    @Environment(\.tvAccent) private var accent

    enum Target: Hashable { case scrubber, skip, leadingAction, sources, options, speed, episodes, custom(String) }

    private var session: any PlayerSession { model.session }

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.35), location: 0),
                    .init(color: .clear, location: 0.2),
                    .init(color: .clear, location: 0.5),
                    .init(color: .black.opacity(0.86), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .bottom, spacing: 40) {
                    // The scrub time bubble rides over the titles' bottom lines; they return when scrubbing ends.
                    PlayerTitleLines(titles: titles)
                        .opacity(model.isScrubbing ? 0 : 1)
                        .animation(.easeOut(duration: 0.15), value: model.isScrubbing)

                    Spacer(minLength: 0)

                    VStack(alignment: .trailing, spacing: 14) {
                        // Room for the focused circle's name, drawn over the row so that a name never
                        // moves or resizes anything.
                        Color.clear.frame(height: 30)
                        buttons
                    }
                    .overlayPreferenceValue(HUDButtonBounds.self) { bounds in
                        GeometryReader { proxy in
                            buttonName(bounds: bounds, in: proxy)
                        }
                    }
                    // The scrub time bubble needs this space; the buttons return when scrubbing ends. Faded as
                    // a drawing effect only: an opacity of 0 took them out of the accessibility tree, and they
                    // came back without reporting focus.
                    .visualEffect { [isScrubbing = model.isScrubbing] content, _ in
                        content.opacity(isScrubbing ? 0 : 1)
                    }
                    // Out of focus's reach while hidden, so Up during a preview can't land on them.
                    .disabled(model.isScrubbing)
                    .animation(.easeOut(duration: 0.15), value: model.isScrubbing)
                }

                Button {
                    model.scrubberSelected()
                } label: {
                    ScrubberBar(
                        time: model.displayTime,
                        duration: session.engine.displayDuration,
                        markers: session.timelineMarkers,
                        isScrubbing: model.isScrubbing,
                        scrubHint: model.scrubHint,
                        isPaused: session.engine.isPaused,
                        accent: accent,
                        preview: model.showsSeekPreview ? session.seekPreview(at: model.displayTime) : nil
                    )
                }
                .tvButtonStyle(ScrubberButtonStyle())
                .tvFocused($focus, equals: .scrubber)
                .accessibilityIdentifier("player.timeline")
                .accessibilityLabel("Timeline")
                .accessibilityValue(timelineValue)
                .tvMoveCommand { direction in
                    switch direction {
                    // The player's host tells a click from a hold at the press itself.
                    case .left, .right: return true
                    case .down:
                        guard let panel = session.downPanel else { return false }
                        model.openPanel(panel)
                    case .up:
                        // Straight to the buttons: the focus engine can miss them when they sit
                        // far to the right of the timeline's centre.
                        guard !model.isScrubbing else { return false }
                        focus = model.activeSkipInterval != nil ? .skip : .options
                    default: return false
                    }
                    return true
                }
            }
            .padding(.horizontal, TVStyle.edge)
            .padding(.bottom, PlayerLayout.bottomInset)
        }
        .tvDefaultFocus($focus, startTarget)
        .onAppear { focus = startTarget }
        .onChange(of: model.hudPresentation) { _, _ in focus = startTarget }
        .onChange(of: focus, initial: true) { _, target in
            model.timelineHasFocus = target == .scrubber
            nameHideTask?.cancel()
            if let target, buttonName(for: target) != nil {
                namedTarget = target
            } else {
                nameHideTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { return }
                    namedTarget = nil
                }
            }
        }
        .onDisappear {
            model.timelineHasFocus = false
            if model.activePanel == nil { model.forgetPanelOpener() }
        }
    }

    private var buttons: some View {
        HStack(spacing: 20) {
            if let skip = model.activeSkipInterval {
                Button {
                    model.triggerSkip()
                } label: {
                    Label(skip.title, systemImage: skip.symbol)
                        .labelStyle(.titleAndIcon)
                }
                .tvButtonStyle(TVPillButtonStyle(isPrimary: true))
                .tvFocused($focus, equals: .skip)
            }
            if let button = session.leadingAction {
                circle(button.title, symbol: button.symbol, artwork: button.artwork, target: .leadingAction, action: button.action)
                    .accessibilityLabel(button.title)
                    .accessibilityIdentifier("player.hud.leadingAction")
            }
            circle("Settings", symbol: "gearshape", target: .options) {
                model.openPanel(.options(focus: .subtitles), fromHUD: true)
            }
            circle("Playback Speed \(TVFormat.rate(session.playbackRate))", symbol: "gauge.with.needle", target: .speed) {
                model.openPanel(.options(focus: .speed), fromHUD: true)
            }
            if session.hasEpisodes {
                circle("Episodes", symbol: "rectangle.stack", target: .episodes) {
                    model.openPanel(.episodes, fromHUD: true)
                }
            }
            ForEach(session.extraPanels, id: \.id) { extra in
                circle(extra.title, symbol: extra.symbol, target: .custom(extra.id)) {
                    model.openPanel(.custom(extra.id), fromHUD: true)
                }
            }
            if session.canChangeSource {
                circle(session.changeSourceTitle, symbol: "arrow.triangle.2.circlepath", target: .sources) {
                    model.openPanel(.sources, fromHUD: true)
                }
                .accessibilityIdentifier("player.hud.changeSource")
            }
        }
        .tvFocusSection()
    }

    private func circle(_ title: String, symbol: String, artwork: TVArtwork? = nil, target: Target,
                        action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            if let artwork {
                TVArtworkView(TVArtworkRequest(artwork: artwork, maxPixelSize: 120, placeholderSymbol: symbol))
                    .frame(width: 52, height: 52)
                    .clipShape(Circle())
            } else {
                Label(title, systemImage: symbol)
                    .labelStyle(.iconOnly)
            }
        }
        .tvButtonStyle(TransportButtonStyle())
        .tvFocused($focus, equals: target)
        .anchorPreference(key: HUDButtonBounds.self, value: .bounds) { [target: $0] }
    }

    /// The focused circle's name, as the system player names its buttons: centred over the circle (kept
    /// inside the row at its ends), sliding with focus from one circle to the next. Focus passing
    /// through nothing between two circles keeps the name up.
    @ViewBuilder
    private func buttonName(bounds: [Target: Anchor<CGRect>], in proxy: GeometryProxy) -> some View {
        let anchor = namedTarget.flatMap { bounds[$0] }
        let centerX = anchor.map { proxy[$0].midX } ?? lastNameCenterX
        ButtonNameLayout(centerX: centerX) {
            if let name = namedTarget.flatMap(buttonName(for:)) {
                Text(name)
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
                    .lineLimit(1)
                    .fixedSize()
                    .transition(.opacity)
            }
        }
        .frame(height: 30)
        // The new name replaces the old at once and slides over from where it was: two names
        // crossfading on top of each other read as a flicker.
        .animation(TVStyle.focusSpring, value: centerX)
        .animation(.easeOut(duration: 0.15), value: namedTarget == nil)
        .onChange(of: centerX) { _, x in lastNameCenterX = x }
        .accessibilityHidden(true)
    }

    /// "5:17 of 24:00, Paused" or, while scrubbing, the target time.
    private var timelineValue: String {
        let duration = TVFormat.timecode(session.engine.displayDuration)
        let time = TVFormat.timecode(model.displayTime)
        if model.isScrubbing { return "Preview \(time) of \(duration)" }
        return "\(time) of \(duration)" + (session.engine.isPaused ? ", Paused" : "")
    }

    /// Where focus lands when the bar comes back: the button whose panel just closed, else the timeline.
    private var startTarget: Target {
        switch model.panelOpener {
        case .options(focus: .speed): .speed
        case .options: .options
        case .episodes: session.hasEpisodes ? .episodes : .scrubber
        case .sources: session.canChangeSource ? .sources : .scrubber
        case .custom(let id): session.extraPanels.contains { $0.id == id } ? .custom(id) : .scrubber
        case nil: .scrubber
        }
    }

    private func buttonName(for target: Target) -> String? {
        switch target {
        case .leadingAction: session.leadingAction?.title
        case .options: "Settings"
        case .speed: "Playback Speed · \(TVFormat.rate(session.playbackRate))"
        case .episodes: "Episodes"
        case .sources: session.changeSourceTitle
        case .custom(let id): session.extraPanels.first { $0.id == id }?.title
        default: nil
        }
    }
}

/// Show and episode, where the bar and the loading screen both put them.
struct PlayerTitleLines: View {
    let titles: PlayerTitles

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title = titles.title {
                Text(title)
                    .font(.system(size: 27, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            if let subtitle = titles.subtitle {
                Text(subtitle)
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            if let detail = titles.detail {
                Text(detail)
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .shadow(color: .black.opacity(0.5), radius: 12, y: 2)
    }
}

/// The system player's transport buttons: ≈ 60 pt Liquid Glass circles holding an SF Symbol, white with
/// a dark glyph on focus. The button's name shows above it while focused, so every icon still says what
/// it does (and keeps its accessibility label).
struct TransportButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { CircleBody(configuration: configuration) }

    private struct CircleBody: View {
        let configuration: ButtonStyleConfiguration
        @TVControlFocus private var isFocused

        var body: some View {
            configuration.label
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .frame(width: 60, height: 60)
                .background(Circle().fill(isFocused ? Color.white : Color.clear))
                .tvGlass(in: Circle(), isShown: !isFocused)
                .scaleEffect(configuration.isPressed ? 0.94 : (isFocused ? 1.12 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 16, y: 8)
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}

private struct ScrubberButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration)
    }

    private struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        @TVControlFocus private var isFocused

        var body: some View {
            configuration.label
                .environment(\.tvRowIsFocused, isFocused)
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}

/// Timeline with elapsed and remaining time. Focused, it grows and shows a knob; while scrubbing, a
/// bubble above the knob shows the target time.
struct ScrubberBar: View {
    let time: Double
    let duration: Double
    let markers: [PlayerTimelineMarker]
    let isScrubbing: Bool
    let scrubHint: String
    let isPaused: Bool
    let accent: Color
    var preview: AnyView? = nil
    @Environment(\.tvRowIsFocused) private var isFocused

    static let previewSize = CGSize(width: 400, height: 225)

    private var fraction: Double {
        duration > 0 ? min(1, max(0, time / duration)) : 0
    }

    var body: some View {
        let barHeight: CGFloat = isFocused ? 10 : 6
        VStack(spacing: 12) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.28))
                        .frame(height: barHeight)

                    if duration > 0 {
                        ForEach(Array(markers.enumerated()), id: \.offset) { _, marker in
                            let start = min(1, max(0, marker.start / duration))
                            let end = min(1, max(start, marker.end / duration))
                            Capsule()
                                .fill(Self.color(hex: marker.colorHex) ?? .white.opacity(0.30))
                                .frame(width: max(6, width * (end - start)), height: barHeight)
                                .offset(x: width * start)
                        }
                    }

                    Capsule()
                        .fill(accent)
                        .frame(width: max(barHeight, width * fraction), height: barHeight)

                    Circle()
                        .fill(.white)
                        .frame(width: 26, height: 26)
                        .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
                        .offset(x: min(width - 26, max(0, width * fraction - 13)))
                        .opacity(isFocused ? 1 : 0)

                    if isScrubbing {
                        Text(TVFormat.timecode(time))
                            .font(.system(size: 29, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.black)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(.white))
                            .fixedSize()
                            .frame(width: 160)
                            .offset(x: min(width - 160, max(0, width * fraction - 80)), y: -52)
                    }

                    // While a hold scans: the target's picture over the time bubble, following the knob.
                    if let preview {
                        let size = Self.previewSize
                        preview
                            .frame(width: size.width, height: size.height)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(.white.opacity(0.85), lineWidth: 3)
                            )
                            .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
                            .offset(x: min(width - size.width, max(0, width * fraction - size.width / 2)),
                                    y: -52 - 25 - 12 - size.height / 2)
                            .accessibilityIdentifier("player.seekPreview")
                            .transition(.opacity)
                    }
                }
                .frame(height: 26)
            }
            .frame(height: 26)

            HStack {
                Text(TVFormat.timecode(time))
                Spacer()
                if isScrubbing {
                    Text(scrubHint)
                        .foregroundStyle(.white.opacity(0.72))
                    Spacer()
                } else if isPaused {
                    Text("Paused")
                        .foregroundStyle(.white.opacity(0.72))
                    Spacer()
                }
                Text("−" + TVFormat.timecode(max(0, duration - time)))
            }
            .font(.system(size: 25, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.9))
        }
    }

    static func color(hex: String?) -> Color? {
        guard let hex else { return nil }
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let value = UInt64(clean, radix: 16) else { return nil }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255.0,
            green: Double((value >> 8) & 0xFF) / 255.0,
            blue: Double(value & 0xFF) / 255.0
        )
    }
}

/// Where each circle sits, for placing the focused one's name.
private struct HUDButtonBounds: PreferenceKey {
    static let defaultValue: [PlayerHUD.Target: Anchor<CGRect>] = [:]
    static func reduce(value: inout [PlayerHUD.Target: Anchor<CGRect>], nextValue: () -> [PlayerHUD.Target: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Centres its content on `centerX`, kept inside the bounds. Animatable, so the name glides.
private struct ButtonNameLayout: Layout {
    var centerX: CGFloat

    var animatableData: CGFloat {
        get { centerX }
        set { centerX = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let x = min(max(bounds.minX + centerX, bounds.minX + size.width / 2), bounds.maxX - size.width / 2)
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .center, proposal: .unspecified)
        }
    }
}
