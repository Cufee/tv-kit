#if os(macOS)
import CoreGraphics
import SwiftUI

/// The geometry of a tvOS focus move. Frames are in window coordinates with y growing downward.
enum FocusGeometry {
    struct Item {
        let frame: CGRect
        /// The sections it is in, by index.
        var sections: [Int] = []
    }

    /// A frame turned so the arrow points along `near` to `far`.
    private struct Turned {
        let near, far, low, high: CGFloat

        init(_ frame: CGRect, _ direction: MoveCommandDirection) {
            (near, far) = switch direction {
            case .down: (frame.minY, frame.maxY)
            case .up: (-frame.maxY, -frame.minY)
            case .right: (frame.minX, frame.maxX)
            default: (-frame.maxX, -frame.minX)
            }
            (low, high) = direction == .up || direction == .down ? (frame.minX, frame.maxX) : (frame.minY, frame.maxY)
        }

        func overlaps(_ other: Turned) -> Bool { low < other.high - slack && high > other.low + slack }
        /// How far the centre of the part beside `other` is from its centre.
        func offset(besides other: Turned) -> CGFloat {
            abs(max(low, other.low) + min(high, other.high) - other.low - other.high) / 2
        }
        func offset(from other: Turned) -> CGFloat { abs(low + high - other.low - other.high) / 2 }
    }

    /// Views laid out edge to edge can differ by a rounding error.
    private static let slack: CGFloat = 0.5

    /// Where tvOS moves focus. It sweeps the focused control along the arrow and takes the first item it
    /// touches, however little. A section starting past the control catches the sweep where its own items are
    /// all off to the side, and gives focus to its nearest row, at the item closest to the control. Otherwise
    /// nothing moves: being near, or in the same section, counts for nothing.
    /// - Parameter origin: The focused control.
    static func landing(from origin: Item, _ direction: MoveCommandDirection, among items: [Item], sections: [CGRect]) -> Int? {
        let me = Turned(origin.frame, direction)
        let frames = items.map { Turned($0.frame, direction) }, areas = sections.map { Turned($0, direction) }
        let ahead = items.indices.filter { frames[$0].far > me.far + slack }
        let touched = ahead.filter { frames[$0].overlaps(me) }
        let hit = nearest(touched, in: frames) { $0.offset(besides: me) }

        let catching = areas.indices.filter { i in
            let area = areas[i]
            guard !origin.sections.contains(i), area.overlaps(me), area.near >= me.far - slack,
                  ahead.contains(where: { items[$0].sections.contains(i) }),
                  !touched.contains(where: { items[$0].sections.contains(i) }) else { return false }
            guard let hit else { return true }
            return area.far <= frames[hit].near + slack || area.near < frames[hit].near - slack && area.overlaps(frames[hit])
        }
        guard let caught = nearest(catching, in: areas, by: { $0.offset(besides: me) }) else { return hit }
        return nearest(ahead.filter { items[$0].sections.contains(caught) }, in: frames) { $0.offset(from: me) }
    }

    /// The first row of them along the arrow, then the one with the smallest `offset`.
    private static func nearest(_ indices: [Int], in frames: [Turned], by offset: (Turned) -> CGFloat) -> Int? {
        guard let near = indices.map({ frames[$0].near }).min() else { return nil }
        return indices.filter { frames[$0].near <= near + slack }.min { offset(frames[$0]) < offset(frames[$1]) }
    }

    /// The room between the two, along the arrow.
    static func gap(from origin: CGRect, to target: CGRect, _ direction: MoveCommandDirection) -> CGFloat {
        max(0, Turned(target, direction).near - Turned(origin, direction).far)
    }

    /// Where a scroll view rests on one axis so that `item` shows with `margin` around it, as tvOS does:
    /// unmoved when it already shows that way, all the way to the end when it comes from off screen and shows
    /// there too, else just far enough. An item too long for the margin is centred, or shows from its start.
    /// The first and last things to focus bring whatever is above or below them into view. `inset` is what
    /// covers the page's start.
    /// A page at its start stays there while a card and its lift fit, unlike tvOS, since any scroll hides the
    /// tab bar. A list row, shorter than the margin, moves the page as on tvOS, so the next rows show.
    /// A row (`snaps` false) only ever moves just far enough.
    static func offset(showing item: ClosedRange<CGFloat>, margin: CGFloat, from offset: CGFloat,
                       viewport: CGFloat, content: ClosedRange<CGFloat>, inset: CGFloat = 0, snaps: Bool = true,
                       isFirst: Bool = false, isLast: Bool = false) -> CGFloat {
        let first = content.lowerBound, last = max(first, content.upperBound - viewport)
        if isFirst, item.upperBound <= first + viewport { return first }
        if isLast, item.lowerBound >= last + inset { return last }
        let fitsAtStart = item.lowerBound >= first && item.upperBound + 40 <= first + viewport
        let isRow = item.upperBound - item.lowerBound < margin
        let start = isRow ? max(first, item.upperBound + margin - viewport) : first
        if snaps, fitsAtStart, offset < first + 1 { return min(start, last) }
        let room = viewport - (item.upperBound - item.lowerBound)
        guard room > 0 else { return min(max(item.lowerBound, first), last) }
        let margin = min(margin, room / 2)
        let snaps = snaps && !(item.lowerBound >= offset && item.upperBound <= offset + viewport)
        if item.lowerBound - margin < offset {
            let rest = snaps && fitsAtStart ? start : item.lowerBound - margin
            return min(max(rest, first), last)
        }
        if item.upperBound + margin > offset + viewport {
            let rest = snaps && item.lowerBound >= last + inset ? last : item.upperBound + margin - viewport
            return min(max(rest, first), last)
        }
        return offset
    }
}
#endif
