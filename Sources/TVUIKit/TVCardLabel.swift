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
    @TVControlFocus private var focused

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
                // tvOS's highlight drawn by hand: the artwork grows, outlined, above its neighbours. No shadow,
                // which would darken the caption under it.
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(focused ? 0.9 : 0), lineWidth: 3)
                }
                .scaleEffect(focused ? 1.1 : 1)
                .zIndex(focused ? 1 : 0)
                .animation(TVStyle.focusSpring, value: focused)
                #endif

            caption
                .frame(width: captionWidth, height: captionHeight,
                       alignment: Alignment(horizontal: alignment, vertical: .top))
        }
    }
}
