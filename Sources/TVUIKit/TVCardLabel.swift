import SwiftUI

/// Label for a Button or NavigationLink with `.tvButtonStyle(.borderless)`.
/// Put badges, progress and dimming inside `artwork` so they lift with the image.
public struct TVCardLabel<Artwork: View, Caption: View>: View {
    private let size: CGSize
    private let cornerRadius: CGFloat
    private let captionHeight: CGFloat?
    private let alignment: HorizontalAlignment
    private let captionWidth: CGFloat
    private let spacing: CGFloat
    private let artwork: Artwork
    private let caption: Caption
    #if os(macOS)
    @Environment(\.cardInMenu) private var cardInMenu
    #endif

    public init(
        size: CGSize, cornerRadius: CGFloat, captionHeight: CGFloat? = nil,
        alignment: HorizontalAlignment = .leading, captionWidth: CGFloat? = nil, spacing: CGFloat = 14,
        @ViewBuilder artwork: () -> Artwork, @ViewBuilder caption: () -> Caption
    ) {
        self.size = size
        self.cornerRadius = cornerRadius
        self.captionHeight = captionHeight
        self.alignment = alignment
        self.captionWidth = captionWidth ?? size.width
        self.spacing = spacing
        self.artwork = artwork()
        self.caption = caption()
    }

    public var body: some View {
        // The caption never moves or resizes on focus: the gap under the artwork always leaves room for
        // the focused artwork's lower edge (it grows about 10 %, 5 % of its height downwards), so the two
        // never touch.
        VStack(alignment: alignment, spacing: max(spacing, (size.height * 0.05).rounded(.up) + 8)) {
            artwork
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                #if os(tvOS)
                .hoverEffect(.highlight)
                #else
                .modifier(CardLift(size: size, cornerRadius: cornerRadius))
                #endif

            caption
                .frame(width: captionWidth, height: captionHeight,
                       alignment: Alignment(horizontal: alignment, vertical: .top))
                #if os(macOS)
                // Above the focused artwork's shadow.
                .zIndex(1)
                .opacity(cardInMenu?.artworkOnly == true ? 0 : 1)
                #endif
        }
    }
}

#if os(macOS)
/// tvOS's highlight: the artwork grows over its neighbours above a soft shadow, lit from the top and
/// along its rim.
private struct CardLift: ViewModifier {
    let size: CGSize
    let cornerRadius: CGFloat
    @TVControlFocus private var isFocused
    @Environment(\.focusControl) private var control
    @Environment(\.cardInMenu) private var cardInMenu

    /// Light from above, left of the middle, as wide and deep as the card is high.
    private var sheen: some View {
        let height = size.height, glow = Color.white.opacity(0.19 * min(1, height / size.width))
        // A bell curve out to three deviations.
        let stops = [1, 0.88, 0.61, 0.33, 0.14, 0.04, 0].enumerated().map { i, share in
            Gradient.Stop(color: glow.opacity(share), location: Double(i) / 6)
        }
        return EllipticalGradient(stops: stops, center: .center, endRadiusFraction: 0.5)
            .frame(width: height * 0.33 * 6, height: height * 0.23 * 6)
            .position(x: size.width * 0.35, y: 0)
    }

    private static let rim = LinearGradient(stops: [
        .init(color: .white.opacity(0.6), location: 0), .init(color: .white.opacity(0.3), location: 0.1),
    ], startPoint: .top, endPoint: .bottom)

    private var lift: CGFloat {
        if let cardInMenu { return cardInMenu.artworkOnly ? CardInMenu.scale : CardInMenu.artworkLift }
        return isFocused ? TVStyle.cardLift(size) : 1
    }

    func body(content: Content) -> some View {
        // The system rounds a highlighted image at least this much.
        let radius = max(cornerRadius, 20)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .overlay {
                if isFocused {
                    ZStack {
                        sheen
                        shape.strokeBorder(.white.opacity(0.22), lineWidth: 4).blur(radius: 5)
                    }
                    .transition(.opacity)
                }
            }
            .clipShape(shape)
            .overlay {
                ZStack {
                    shape.strokeBorder(.white.opacity(0.12), lineWidth: 1).opacity(isFocused ? 0 : 1)
                    if isFocused { shape.strokeBorder(Self.rim, lineWidth: 1.5).transition(.opacity) }
                }
            }
            .background {
                if isFocused {
                    shape.fill(.black).shadow(color: .black.opacity(0.54), radius: 24, y: 22).transition(.opacity)
                }
            }
            .background(ViewAnchor { control?.artwork = $0; control?.artworkRadius = radius })
            .scaleEffect(lift)
            .offset(cardInMenu.map { $0.artworkOnly ? $0.offset : .zero } ?? .zero)
            .animation(TVStyle.focusSpring, value: isFocused)
    }
}
#endif
