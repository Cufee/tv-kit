import Foundation

/// The order of sections in a tab bar or rail, from Home to Search.
public enum TVNavRole: Int, Comparable, Sendable {
    /// The app's start page. Always first.
    case home
    /// Catalogues and feeds to browse: Movies, Shows, Discover, Schedule, Recommended, Subscriptions.
    case browse
    /// The viewer's own collection: Library, History, Watchlist.
    case personal
    case settings
    /// Always last.
    case search

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public extension Sequence {
    /// The sections in navigation order: by role, keeping the app's own order within a role.
    func tvNavOrdered(by role: (Element) -> TVNavRole) -> [Element] {
        enumerated()
            .sorted { (role($0.element), $0.offset) < (role($1.element), $1.offset) }
            .map(\.element)
    }
}
