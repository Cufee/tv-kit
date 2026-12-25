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
                .opacity(cardInMenu == .artwork ? 0 : 1)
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

    private static let sheen = LinearGradient(stops: [
        .init(color: .white.opacity(0.1), location: 0), .init(color: .white.opacity(0.05), location: 0.18),
        .init(color: .white.opacity(0.02), location: 0.33), .init(color: .clear, location: 0.55),
    ], startPoint: .top, endPoint: .bottom)

    private static let rim = LinearGradient(stops: [
        .init(color: .white.opacity(0.6), location: 0), .init(color: .white.opacity(0.3), location: 0.1),
    ], startPoint: .top, endPoint: .bottom)

    private var lift: CGFloat {
        switch cardInMenu {
        case .whole: 1.04
        case .artwork: 1
        case nil: isFocused ? TVStyle.cardLift(size) : 1
        }
    }

    func body(content: Content) -> some View {
        // The system rounds a highlighted image at least this much.
        let radius = max(cornerRadius, 20)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .overlay {
                ZStack {
                    Self.sheen
                    shape.strokeBorder(.white.opacity(0.25), lineWidth: 4).blur(radius: 5)
                }
                .opacity(isFocused ? 1 : 0)
            }
            .clipShape(shape)
            .overlay {
                ZStack {
                    shape.strokeBorder(.white.opacity(0.12), lineWidth: 1).opacity(isFocused ? 0 : 1)
                    shape.strokeBorder(Self.rim, lineWidth: 1.5).opacity(isFocused ? 1 : 0)
                }
            }
            .background(shape.fill(.black).shadow(color: .black.opacity(0.54), radius: 24, y: 22).opacity(isFocused ? 1 : 0))
            .background(ViewAnchor { control?.artwork = $0 })
            .scaleEffect(lift)
            .animation(TVStyle.focusSpring, value: isFocused)
    }
}
#endif
