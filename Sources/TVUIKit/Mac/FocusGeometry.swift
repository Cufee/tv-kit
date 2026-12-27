#if os(macOS)
import CoreGraphics
import SwiftUI

/// The geometry of a tvOS focus move. Frames are in window coordinates with y growing downward.
enum FocusGeometry {
    /// How far `target` is from `origin` in `direction`, or nil when it isn't that way: it must start
    /// past the origin's centre and reach past its far edge, and a sideways target must share some
    /// height with the origin. A target outside the origin's column pays for the gap and a fixed step,
    /// so the control right below wins over a nearer one off to the side.
    static func score(from origin: CGRect, to target: CGRect, _ direction: MoveCommandDirection) -> CGFloat? {
        let isThatWay = switch direction {
        case .right: target.minX >= origin.midX
        case .left: target.maxX <= origin.midX
        case .down: target.minY >= origin.midY
        case .up: target.maxY <= origin.midY
        @unknown default: false
        }
        guard isThatWay, reaches(target, past: origin, direction) else { return nil }
        let along = gap(from: origin, to: target, direction)
        switch direction {
        case .left, .right:
            // Right at the end of a row does nothing, as on tvOS, rather than climbing to another row.
            guard target.minY < origin.maxY, target.maxY > origin.minY else { return nil }
            return along + abs(target.midY - origin.midY) * 0.05
        default:
            let gap = max(0, max(target.minX - origin.maxX, origin.minX - target.maxX))
            return along + gap * 3 + (gap > 0 ? 300 : 0) + abs(target.midX - origin.midX) * 0.05
        }
    }

    /// The room between the two, along the arrow.
    static func gap(from origin: CGRect, to target: CGRect, _ direction: MoveCommandDirection) -> CGFloat {
        switch direction {
        case .right: max(0, target.minX - origin.maxX)
        case .left: max(0, origin.minX - target.maxX)
        case .down: max(0, target.minY - origin.maxY)
        case .up: max(0, origin.minY - target.maxY)
        @unknown default: 0
        }
    }

    static func reaches(_ target: CGRect, past origin: CGRect, _ direction: MoveCommandDirection) -> Bool {
        switch direction {
        case .right: target.maxX > origin.maxX + 1
        case .left: target.minX < origin.minX - 1
        case .down: target.maxY > origin.maxY + 1
        case .up: target.minY < origin.minY - 1
        @unknown default: false
        }
    }

    /// A section that runs behind `origin`, such as artwork under the tab bar, counts from past it.
    static func part(of section: CGRect, past origin: CGRect, _ direction: MoveCommandDirection) -> CGRect {
        guard section.contains(CGPoint(x: origin.midX, y: origin.midY)) else { return section }
        return switch direction {
        case .down where section.maxY > origin.maxY: section.divided(atDistance: origin.maxY - section.minY, from: .minYEdge).remainder
        case .up where section.minY < origin.minY: section.divided(atDistance: origin.minY - section.minY, from: .minYEdge).slice
        case .right where section.maxX > origin.maxX: section.divided(atDistance: origin.maxX - section.minX, from: .minXEdge).remainder
        case .left where section.minX < origin.minX: section.divided(atDistance: origin.minX - section.minX, from: .minXEdge).slice
        default: section
        }
    }

    /// The index of the best target in `direction`, if any is that way.
    static func best(from origin: CGRect, _ direction: MoveCommandDirection, among targets: [CGRect]) -> Int? {
        targets.indices
            .compactMap { i in score(from: origin, to: targets[i], direction).map { (i, $0) } }
            .min { $0.1 < $1.1 }?.0
    }

    /// Entering a section: the item closest to where focus came from, measured across the arrow, so Down
    /// from the third poster of one row lands under it in the next.
    static func entry(from origin: CGRect, _ direction: MoveCommandDirection, among targets: [CGRect]) -> Int? {
        func distance(_ target: CGRect) -> CGFloat {
            let dx = abs(target.midX - origin.midX), dy = abs(target.midY - origin.midY)
            return direction == .left || direction == .right ? dy + dx * 0.3 : dx + dy * 0.3
        }
        return targets.indices.min { distance(targets[$0]) < distance(targets[$1]) }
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
