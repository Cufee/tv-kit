import SwiftUI

/// Sizes and animation curves for tvOS 27 controls.
public enum TVStyle {
    /// Horizontal screen margin (tvOS title-safe area is 80 pt).
    public static let edge: CGFloat = 80
    /// The system focus curve: half the change in about 90 ms, settled by about 400 ms.
    public static let focusSpring = Animation.spring(response: 0.35, dampingFraction: 0.86)
    /// tvOS 27's focus lift for capsules: 66 pt tall at rest, 74 pt focused.
    public static let capsuleLift: CGFloat = 74.0 / 66.0
    /// The same lift for full-width rows, drawn by the platter alone so the text stays put.
    public static let rowLift = EdgeInsets(top: -4, leading: -12, bottom: -4, trailing: -12)

    #if os(macOS)
    /// tvOS keeps content this far from the screen's edges.
    static let safeArea = EdgeInsets(top: 60, leading: 80, bottom: 60, trailing: 80)

    /// tvOS sets a line of system text this much taller than its point size; macOS rounds each line down.
    static let lineHeight = AttributedString.LineHeight.multiple(factor: 1.1934)

    /// How much a focused card grows, as tvOS's highlight does: its longer side by 40 pt.
    static func cardLift(_ size: CGSize) -> CGFloat { 1 + 40 / max(size.width, size.height, 1) }
    #endif

    // Cards and shelves. With the 40 pt gap, 6 posters, 4 stills or 3 wide stills fill the 1760 pt between
    // the edges exactly.
    public static let cardGap: CGFloat = 40
    public static let posterSize = CGSize(width: 260, height: 390)
    public static let thumbSize = CGSize(width: 410, height: 231)
    public static let wideThumbSize = CGSize(width: 560, height: 315)
    public static let cardRadius: CGFloat = 12
    /// Between one shelf and the next.
    public static let shelfGap: CGFloat = 44

    public static let shelfTitle = Font.system(size: 33, weight: .semibold)
    public static let cardTitle = Font.system(size: 25, weight: .medium)
    public static let cardSubtitle = Font.system(size: 23, weight: .regular)
    // Fixed text heights, so every shelf and poster card measures the same whatever its titles say.
    /// A shelf's title line.
    public static let shelfTitleHeight: CGFloat = 40
    /// Above the cards: room for a focused card to grow without being clipped.
    public static let shelfLiftRoom: CGFloat = 26
    /// From the top of a shelf to the top of its cards.
    public static let shelfHeaderHeight: CGFloat = shelfTitleHeight + 4 + shelfLiftRoom
    /// Below the cards, before the next shelf.
    public static let shelfBottomInset: CGFloat = 34
    /// Two lines of `cardTitle`.
    public static let cardTitleHeight: CGFloat = 60

    public static let surface = Color.white.opacity(0.07)
    public static let textSecondary = Color.white.opacity(0.68)
    public static let textTertiary = Color.white.opacity(0.46)
}

public enum TVFormat {
    public static func timecode(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    public static func rate(_ rate: Float) -> String {
        rate == rate.rounded() ? "\(Int(rate))×" : "\(String(format: "%g", rate))×"
    }
}

/// An image to draw with the app's loader: a still, a poster, a backdrop.
public struct TVArtwork: Equatable, Sendable {
    public var url: String?
    /// The artwork's dominant colour as hex, for a placeholder while it loads.
    public var tintHex: String?
    /// True for a 16:9 still of this episode; false for wider or cropped art, which is blurred harder.
    public var isStill: Bool

    public init(url: String?, tintHex: String? = nil, isStill: Bool = true) {
        self.url = url
        self.tintHex = tintHex
        self.isStill = isStill
    }
}

/// What an app's image loader is asked to draw.
public struct TVArtworkRequest: Sendable {
    public let artwork: TVArtwork
    /// The largest side, in pixels, the image is drawn at.
    public let maxPixelSize: CGFloat
    /// SF Symbol for a placeholder when there is no image.
    public let placeholderSymbol: String?

    public init(artwork: TVArtwork, maxPixelSize: CGFloat, placeholderSymbol: String? = nil) {
        self.artwork = artwork
        self.maxPixelSize = maxPixelSize
        self.placeholderSymbol = placeholderSymbol
    }
}

/// Draws artwork with the app's own loader, so stills come out sharp and cached the app's way.
public struct TVArtworkProvider: Equatable, Sendable {
    let id: String
    let draw: @MainActor (TVArtworkRequest) -> AnyView

    /// - Parameter id: Names the loader; the player redraws artwork only when it changes.
    public init(id: String, draw: @escaping @MainActor (TVArtworkRequest) -> AnyView) {
        self.id = id
        self.draw = draw
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

public extension View {
    /// tvOS's Liquid Glass, or none while `isShown` is false.
    func tvGlass(in shape: some Shape, isShown: Bool = true) -> some View {
        #if os(tvOS)
        return glassEffect(isShown ? .regular : .identity, in: shape)
        #else
        // The Mac's own glass changes with the macOS version, the Liquid Glass setting and the window's focus, up to
        // solid black over video. This material doesn't, and with these shades looks like tvOS's glass, which
        // is darker in panels.
        return background(GlassShade(shape: shape, isPanel: true).fill(.black.opacity(isShown ? 0.2 : 0)))
            .background(GlassShade(shape: shape, isPanel: false).fill(.white.opacity(isShown ? 0.04 : 0)))
            .background(shape.fill(.ultraThinMaterial).opacity(isShown ? 1 : 0))
            .overlay {
                // Only the inner half of the line shows.
                shape.stroke(.linearGradient(colors: [.white.opacity(0.18), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 5)
                    .clipShape(shape)
                    .opacity(isShown ? 1 : 0)
                    .allowsHitTesting(false)
            }
        #endif
    }
}

#if os(macOS)
/// `shape` at the heights that take this shade, nothing at others. tvOS's glass turns darker between 80 and 96 pt.
private struct GlassShade<Base: Shape>: Shape {
    let shape: Base
    let isPanel: Bool

    func path(in rect: CGRect) -> Path {
        (rect.height > 88) == isPanel ? shape.path(in: rect) : Path()
    }
}
#endif

extension EnvironmentValues {
    @Entry public var tvArtwork: TVArtworkProvider? = nil
    /// The played part of the timeline.
    @Entry public var tvAccent: Color = .white
    /// Lets row content pick readable colours on the white focus platter.
    @Entry public var tvRowIsFocused = false
}

/// Artwork drawn by the app's loader, or by `AsyncImage` when the app gave none.
public struct TVArtworkView: View {
    let request: TVArtworkRequest
    @Environment(\.tvArtwork) private var provider

    public init(_ request: TVArtworkRequest) {
        self.request = request
    }

    public var body: some View {
        if let provider {
            provider.draw(request)
        } else {
            AsyncImage(url: request.artwork.url.flatMap(URL.init(string:))) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Color.white.opacity(0.08)
            }
        }
    }
}

/// Whether the control being drawn has focus. `\.isFocused` never reaches a button's label on the Mac.
@propertyWrapper
public struct TVControlFocus: DynamicProperty {
    #if os(tvOS)
    @Environment(\.isFocused) private var isFocused
    #else
    @Environment(\.controlIsFocused) private var isFocused
    #endif
    public init() {}
    public var wrappedValue: Bool { isFocused }
}

/// tvOS 27's capsule button: 66 pt of Liquid Glass at rest; focused, solid white with dark text, 74 pt.
public struct TVPillButtonStyle: ButtonStyle {
    public var isPrimary: Bool

    public init(isPrimary: Bool = false) {
        self.isPrimary = isPrimary
    }

    public func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, isPrimary: isPrimary)
    }

    private struct PillBody: View {
        let configuration: ButtonStyleConfiguration
        let isPrimary: Bool
        @TVControlFocus private var isFocused
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 29, weight: .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .padding(.horizontal, 30)
                .frame(height: 66)
                .background {
                    if isFocused {
                        Capsule().fill(Color.white)
                    } else {
                        Capsule().fill(isPrimary ? Color.white.opacity(0.16) : Color.clear)
                    }
                }
                .tvGlass(in: Capsule(), isShown: !isFocused)
                .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? TVStyle.capsuleLift : 1))
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 20, y: 12)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(TVStyle.focusSpring, value: isFocused)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

/// tvOS 27 menu rows, in player panels and settings lists: 66 pt capsules, the focused one solid white
/// and lifted into the gaps around it, so the text stays put. Multi-line rows keep rounded corners and
/// grow with their content.
public struct TVRowButtonStyle: ButtonStyle {
    public var multiline: Bool

    public init(multiline: Bool = false) {
        self.multiline = multiline
    }

    public func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, multiline: multiline)
    }

    private struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        let multiline: Bool
        @TVControlFocus private var isFocused

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: multiline ? 20 : 33, style: .continuous)
            configuration.label
                .font(.system(size: 29, weight: .medium))
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .padding(.horizontal, 26)
                .frame(minHeight: 66, maxHeight: multiline ? nil : 66)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(shape.fill(isFocused ? Color.white : Color.white.opacity(0.08)).padding(isFocused ? TVStyle.rowLift : EdgeInsets()))
                .environment(\.tvRowIsFocused, isFocused)
                .animation(TVStyle.focusSpring, value: isFocused)
        }
    }
}
