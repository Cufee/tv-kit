#if os(macOS)
import AppKit
import SwiftUI

/// A page's own rule for where it rests vertically when focus moves: given the focused control's frame and
/// the part of the page showing, both in the page's coordinates, the new top of the page. Nil scrolls just
/// far enough to show the control.
public typealias TVFocusScrollOffset = @MainActor (_ control: CGRect, _ visible: CGRect) -> CGFloat?

/// Scrolls focused controls into view the way tvOS does: on a spring that a new target bends rather than
/// restarts, so a held arrow scrolls evenly.
@MainActor
@Observable
final class FocusScroller: NSObject {
    /// The page with focus rests away from its top, or is heading there.
    private(set) var isPageScrolled = false
    @ObservationIgnored private weak var page: NSScrollView?
    @ObservationIgnored private var revealed: (control: FocusControl, previous: FocusControl?, time: CFTimeInterval)?

    private final class Motion {
        weak var scroll: NSScrollView?
        var target: CGPoint
        var velocity = CGVector.zero
        var position: CGPoint
        init(_ scroll: NSScrollView, to target: CGPoint) {
            (self.scroll, self.target, position) = (scroll, target, scroll.contentView.bounds.origin)
        }
    }

    @ObservationIgnored private var motions: [ObjectIdentifier: Motion] = [:]
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastFrame: CFTimeInterval = 0

    /// How much of the scroll toward the target is still to come.
    func pendingOffset(of scroll: NSScrollView) -> CGSize {
        guard let motion = motions[ObjectIdentifier(scroll)] else { return .zero }
        let now = scroll.contentView.bounds.origin
        return CGSize(width: motion.target.x - now.x, height: motion.target.y - now.y)
    }

    private func target(of scroll: NSScrollView) -> CGPoint {
        motions[ObjectIdentifier(scroll)]?.target ?? scroll.contentView.bounds.origin
    }

    /// The offsets `scroll` can rest at.
    private func range(of scroll: NSScrollView) -> CGRect {
        let clip = scroll.contentView, insets = clip.contentInsets
        let content = scroll.documentView?.frame ?? clip.bounds
        let x = content.minX - insets.left, y = content.minY - insets.top
        return CGRect(x: x, y: y,
                      width: max(0, content.maxX + insets.right - clip.bounds.width - x),
                      height: max(0, content.maxY + insets.bottom - clip.bounds.height - y))
    }

    /// Whether there is more content that way. Room past the content, from an inset, holds nothing to find.
    func canScroll(_ scroll: NSScrollView, _ direction: MoveCommandDirection) -> Bool {
        let shown = CGRect(origin: target(of: scroll), size: scroll.contentView.bounds.size)
        let content = scroll.documentView?.frame ?? shown
        return switch direction {
        case .up: shown.minY > content.minY + 1
        case .down: shown.maxY < content.maxY - 1
        case .left: shown.minX > content.minX + 1
        case .right: shown.maxX < content.maxX - 1
        @unknown default: false
        }
    }

    /// Heads half a page further that way. False when already heading for that end.
    func scrollHalfPage(_ scroll: NSScrollView, _ direction: MoveCommandDirection) -> Bool {
        guard canScroll(scroll, direction) else { return false }
        // Wait for the last half page to arrive, so rows on the way are built and found.
        let pending = pendingOffset(of: scroll), page = scroll.contentView.bounds.size
        guard abs(pending.width) < page.width / 4, abs(pending.height) < page.height / 4 else { return true }
        var to = target(of: scroll)
        switch direction {
        case .up: to.y -= page.height / 2
        case .down: to.y += page.height / 2
        case .left: to.x -= page.width / 2
        default: to.x += page.width / 2
        }
        self.scroll(scroll, to: to)
        return true
    }

    func scroll(_ scroll: NSScrollView, to point: CGPoint, animated: Bool = true) {
        let range = range(of: scroll)
        let to = CGPoint(x: min(max(point.x, range.minX), range.maxX), y: min(max(point.y, range.minY), range.maxY))
        let id = ObjectIdentifier(scroll)
        guard animated else {
            motions[id] = nil
            Self.set(to, scroll)
            return
        }
        if let motion = motions[id] {
            motion.target = to
        } else if to != scroll.contentView.bounds.origin {
            motions[id] = Motion(scroll, to: to)
            start(for: scroll)
        }
    }

    /// Scrolls every scroll view around `control` so it shows with room for its lift.
    func reveal(_ control: FocusControl, from previous: FocusControl?) {
        revealed = (control, previous, CACurrentMediaTime())
        show(control, from: previous)
    }

    /// Lazy stacks only estimate their size until rows are built, so where the page ends can still move.
    @objc private func contentResized() {
        guard let (control, previous, time) = revealed, control.isFocused, CACurrentMediaTime() - time < 1 else { return }
        show(control, from: previous)
    }

    private func show(_ control: FocusControl, from previous: FocusControl?) {
        guard let anchor = control.anchor else { return }
        for scroll in TVFocusEngine.scrolls(around: anchor) {
            if let content = scroll.documentView {
                NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: content)
                NotificationCenter.default.addObserver(self, selector: #selector(contentResized),
                                                       name: NSView.frameDidChangeNotification, object: content)
            }
            let clip = scroll.contentView
            let item = clip.convert(anchor.bounds, from: anchor)
            let range = range(of: scroll)
            var to = target(of: scroll)
            to.x = FocusGeometry.offset(showing: item.minX...item.maxX, margin: 80, from: to.x, viewport: clip.bounds.width,
                                        content: range.minX...(range.maxX + clip.bounds.width))
            if range.height > 0, let y = control.scrollOffset?(item, CGRect(origin: to, size: clip.bounds.size)) {
                to.y = y
            } else {
                let others = TVFocusEngine.shared.frames(in: scroll)
                // Only a move up or down the page goes on to its start or end: on a page that just opened, the
                // rest may still be loading.
                let origin = previous?.anchor.flatMap { $0.isDescendant(of: scroll) ? clip.convert($0.bounds, from: $0) : nil } ?? item
                to.y = FocusGeometry.offset(showing: item.minY...item.maxY, margin: 180, from: to.y, viewport: clip.bounds.height,
                                            content: range.minY...(range.maxY + clip.bounds.height), inset: clip.contentInsets.top,
                                            isFirst: origin.minY >= item.maxY && !others.contains { $0.maxY <= item.minY },
                                            isLast: origin.maxY <= item.minY && !others.contains { $0.minY >= item.maxY })
            }
            self.scroll(scroll, to: to)
        }
        // The page's own scroll view decides whether the tab bar shows.
        guard control.layer == 0 else { return }
        if control.actions.isPageHeader {
            scrollPageToTop()
            isPageScrolled = false
        } else if control.isNavigation {
            isPageScrolled = false
        } else {
            // tvOS follows only a scroll view that fills the top of the screen, not a list beside or under
            // something else.
            page = TVFocusEngine.scrolls(around: anchor).last {
                let frame = TVFocusEngine.frame(of: $0)
                return range(of: $0).height > 0 && frame.minY < 2 && frame.width > 0.9 * ($0.window?.frame.width ?? 0)
            }
            isPageScrolled = page.map { target(of: $0).y > range(of: $0).minY + 1 } ?? false
        }
    }

    /// Back to the tab bar shows the page from its start.
    func scrollPageToTop() {
        guard let page else { return }
        scroll(page, to: CGPoint(x: target(of: page).x, y: range(of: page).minY))
    }

    private func start(for scroll: NSScrollView) {
        guard link == nil else { return }
        lastFrame = 0
        link = scroll.displayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func step(_ link: CADisplayLink) {
        // Long gaps happen: the launcher suspends hidden apps.
        let dt = lastFrame == 0 ? link.duration : min(link.timestamp - lastFrame, 0.05)
        lastFrame = link.timestamp
        for (id, motion) in motions {
            guard let scroll = motion.scroll else { motions[id] = nil; continue }
            let now = scroll.contentView.bounds.origin
            // Something else scrolled it, such as the page itself: that wins.
            guard abs(now.x - motion.position.x) < 2, abs(now.y - motion.position.y) < 2 else {
                motions[id] = nil
                revealed = nil
                continue
            }
            motion.position.x = Self.spring(motion.position.x, to: motion.target.x, &motion.velocity.dx, dt)
            motion.position.y = Self.spring(motion.position.y, to: motion.target.y, &motion.velocity.dy, dt)
            if abs(motion.position.x - motion.target.x) < 0.5, abs(motion.position.y - motion.target.y) < 0.5 {
                motion.position = motion.target
                motions[id] = nil
            }
            Self.set(motion.position, scroll)
        }
        if motions.isEmpty {
            link.invalidate()
            self.link = nil
        }
    }

    /// One frame of a critically damped spring.
    private static func spring(_ x: CGFloat, to target: CGFloat, _ velocity: inout CGFloat, _ dt: Double) -> CGFloat {
        let omega = 2 * Double.pi / 0.5
        let offset = x - target, decay = exp(-omega * dt)
        let carry = velocity + omega * offset
        velocity = (velocity - omega * carry * dt) * decay
        return target + (offset + carry * dt) * decay
    }

    private static func set(_ origin: CGPoint, _ scroll: NSScrollView) {
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}
#endif
