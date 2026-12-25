import SwiftUI

/// The tvOS text styles. macOS's own styles of the same names are less than half as large (Body is 13 pt),
/// so on the Mac each is drawn at its tvOS size.
public enum TVTextStyle: CaseIterable, Sendable {
    case title1, title2, title3, headline, subtitle, callout, body, caption1, caption2

    /// tvOS's default point size.
    public var size: CGFloat {
        switch self {
        case .title1: 76
        case .title2: 57
        case .title3: 48
        case .headline: 38
        case .callout: 31
        case .body, .subtitle: 29
        case .caption1: 25
        case .caption2: 23
        }
    }

    #if os(macOS)
    /// From one line to the next, as Apple's tvOS type table gives it.
    fileprivate var leading: CGFloat {
        switch self {
        case .title1: 96
        case .title2: 66
        case .title3: 56
        case .headline: 46
        case .callout: 38
        case .body, .subtitle: 36
        case .caption1: 32
        case .caption2: 30
        }
    }
    #endif

    #if os(tvOS)
    fileprivate var system: Font.TextStyle {
        switch self {
        case .title1: .title
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subtitle: .subheadline
        case .callout: .callout
        case .body: .body
        case .caption1: .caption
        case .caption2: .caption2
        }
    }
    #endif
}

public extension Font {
    /// A tvOS text style: the system's on tvOS, the same size and weight on the Mac.
    static func tv(_ style: TVTextStyle, weight: Font.Weight? = nil) -> Font {
        #if os(tvOS)
        if let weight { return .system(style.system, weight: weight) }
        return .system(style.system)
        #else
        // Medium is tvOS's regular weight.
        return .system(size: style.size, weight: weight ?? .medium)
        #endif
    }
}

public extension View {
    /// The room tvOS adds between lines of a text style. Text on the Mac needs it asked for.
    func tvLineSpacing(_ style: TVTextStyle) -> some View {
        #if os(tvOS)
        self
        #else
        lineSpacing(max(0, style.leading - style.size * 1.1934))
        #endif
    }
}
