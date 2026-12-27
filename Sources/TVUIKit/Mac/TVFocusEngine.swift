#if os(macOS)
import AppKit
import os
import SwiftUI

public enum TVRemoteButton: String, Sendable {
    case up, down, left, right, select, back, playPause
    /// A long press on Select sent as one press, as a launcher does with the keyboard's Menu key.
    case longSelect

    var direction: MoveCommandDirection? {
        switch self {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        default: nil
        }
    }
}

public enum TVRemotePhase: Sendable {
    case down, repeated, up
}

/// One focusable control on screen. Its view keeps it current; the engine reads it.
@MainActor
@Observable
final class FocusControl {
    /// Only the control that gains or loses focus redraws.
    fileprivate(set) var isFocused = false
    /// Set while its menu is open.
    var inMenu: CardInMenu?
    /// Its value in SwiftUI's own focus state. A lazy row keeps the views it scrolls away, and SwiftUI ignores
    /// requests for the value such a view had, so it gets a new one each time it comes back.
    fileprivate(set) var systemID = UUID()
    @ObservationIgnored fileprivate var wasRemoved = false

    @ObservationIgnored var layer = 0
    @ObservationIgnored var isActive = true
    @ObservationIgnored var isEnabled = true
    @ObservationIgnored var section: FocusSection?
    @ObservationIgnored var activate: (() -> Void)?
    @ObservationIgnored var actions = ControlActions()
    @ObservationIgnored var scrollOffset: TVFocusScrollOffset?
    /// The engine told SwiftUI to focus it, until this time. SwiftUI may answer after focus has moved on.
    @ObservationIgnored fileprivate var echoDeadline: CFTimeInterval = 0
    @ObservationIgnored weak var anchor: NSView?
    /// The part of a card above its caption.
    @ObservationIgnored weak var artwork: NSView?
    @ObservationIgnored var artworkRadius: CGFloat = 0
    /// Where the control is in the window, or will be once scrolling settles. Read by `refreshFrames`.
    @ObservationIgnored fileprivate(set) var frame: CGRect = .null
    /// When it came on screen, counted in controls.
    @ObservationIgnored fileprivate var arrival = 0

    /// In a tab bar or sidebar, where a new page never starts.
    var isNavigation: Bool { actions.isNavigation || sections.contains { $0.entry != nil } }

    /// Sections this control sits in, innermost first.
    var sections: [FocusSection] {
        Array(sequence(first: section, next: { $0?.parent }).prefix { $0 != nil }.compactMap { $0 })
    }
}

/// What the modifiers around a control ask of it, handed down through the environment.
struct ControlActions {
    var playPause: (() -> Void)?
    var longPress: (() -> Void)?
    var menu: (() -> [TVMenuAction])?
    var menuShowsArtworkOnly = false
    var move: ((MoveCommandDirection) -> Bool)?
    var prefersDefaultFocus = false
    /// A tab bar: a new page never starts there.
    var isNavigation = false
    /// Over the top of the page and scrolling away with it, as the search keyboard is.
    var isPageHeader = false
    var isSectionEntry = false
}

@MainActor
final class FocusSection {
    /// The only direction focus may enter from, for a sidebar.
    var entry: MoveCommandDirection?
    weak var anchor: NSView?
    var parent: FocusSection?
    weak var lastFocused: FocusControl?
    fileprivate(set) var frame: CGRect = .null
}

/// Something that takes Back.
@MainActor
final class BackHandler {
    /// In the order they are asked.
    enum Kind: Int { case exitCommand, pop, dismiss, tabBar }
    let kind: Kind
    var layer = 0
    var isActive = true
    var handle: () -> Bool = { false }
    weak var anchor: NSView?
    init(kind: Kind) { self.kind = kind }
}

/// tvOS's focus system for the Mac: one focused control in the whole window, moved by direction across
/// sections and layers, and scrolled into view. macOS moves arrow focus only inside a group of controls.
/// Focus is mirrored into SwiftUI's own, so `@FocusState` bindings work in both directions.
@MainActor
public final class TVFocusEngine {
    public static let shared = TVFocusEngine()
    static let log = Logger(subsystem: "tv-kit", category: "focus")

    /// Told of every press before it is handled, for a remote tester.
    public var onPress: ((TVRemoteButton, TVRemotePhase) -> Void)?
    /// False until the first press. Focus placed at launch must not act like a viewer's move.
    public private(set) var hasUserInput = false

    private var controls: [ObjectIdentifier: FocusControl] = [:]
    private var arrivals = 0
    /// `arrivals` when focus last moved.
    private var arrivalsAtFocus = 0
    private var backHandlers: [ObjectIdentifier: BackHandler] = [:]
    private var interceptors: [Interceptor] = []
    private struct Interceptor {
        let id: UUID
        let layer: Int
        let handle: (TVRemoteButton, TVRemotePhase) -> Bool
    }
    /// Who took each button that is down, so its repeats and release go to the same place.
    private var pressOwners: [TVRemoteButton: UUID] = [:]
    /// The buttons that are down, including those whose press is still waiting.
    private var heldButtons: Set<TVRemoteButton> = []
    /// Presses still to be handled, one focus move at a time: a second move before SwiftUI has taken in the
    /// first makes it pass focus back and forth forever.
    private var waiting: [() -> Void] = []
    /// Counts the times SwiftUI was told to focus a control; nil once it has.
    private var settling: Int?
    private var settles = 0
    private var selectPress: (control: FocusControl, hold: Task<Void, Never>)?

    private(set) var focused: FocusControl?
    /// Asks SwiftUI to move its own focus, or to drop it.
    var setSystemFocus: (UUID?) -> Void = { _ in }
    /// The control SwiftUI has focused.
    private var systemFocused: UUID?
    /// The layer focus was on when a page there ran out of controls.
    private var lostLayer = 0
    /// Controls that had focus, newest last, for returning to the one that opened a page or a cover.
    private var history: [Weak<FocusControl>] = []
    private var isReturning = false
    private var returnTarget: Weak<FocusControl>?
    /// Focused by its page before it was laid out: takes focus once it can.
    private weak var unready: FocusControl?
    /// A page that just opened may still be loading: its default control takes focus when it appears,
    /// unless the viewer has moved first.
    private var awaitsDefault = true
    private var validateScheduled = false
    private var search: Search?
    /// Where a search last found nothing, so that pressing on doesn't nudge the page every time.
    private var deadEnd: (origin: Weak<FocusControl>, direction: MoveCommandDirection, content: CGSize)?
    let scroller = FocusScroller()

    private init() {}

    // MARK: Registration

    func register(_ control: FocusControl) {
        arrivals += 1
        control.arrival = arrivals
        if control.wasRemoved, systemFocused != control.systemID {
            control.systemID = UUID()
            if control === focused { after(0) { [self] in if focused === control { mirrorFocus() } } }
        }
        controls[ObjectIdentifier(control)] = control
        if systemFocused == control.systemID { adopt(control) }
        scheduleValidate()
    }

    func unregister(_ control: FocusControl) {
        control.wasRemoved = true
        controls[ObjectIdentifier(control)] = nil
        scheduleValidate()
    }

    func register(_ handler: BackHandler) { backHandlers[ObjectIdentifier(handler)] = handler }
    func unregister(_ handler: BackHandler) {
        backHandlers[ObjectIdentifier(handler)] = nil
        // Closing a page without controls uncovers the one below, whose focused control may be gone.
        scheduleValidate()
    }

    /// Offers presses to `handle` before focus gets them, while nothing on a higher layer is showing.
    /// A press it takes (returns true for) stays with it until the button comes up.
    public func addInterceptor(_ id: UUID, layer: Int, _ handle: @escaping (TVRemoteButton, TVRemotePhase) -> Bool) {
        removeInterceptor(id)
        interceptors.append(Interceptor(id: id, layer: layer, handle: handle))
    }

    public func removeInterceptor(_ id: UUID) { interceptors.removeAll { $0.id == id } }

    // MARK: Presses

    public func press(_ button: TVRemoteButton, _ phase: TVRemotePhase) {
        if phase == .up { heldButtons.remove(button) } else { heldButtons.insert(button) }
        if phase == .repeated, !waiting.isEmpty { return }
        waiting.append { [self] in handle(button, phase) }
        handleWaiting()
    }

    /// Whether `button` stays down long enough for a long press. After a stall the time can be up before a
    /// release that came long ago is handled, so those go first.
    public func isLongPress(_ button: TVRemoteButton) async -> Bool {
        try? await Task.sleep(for: .milliseconds(500))
        while !Task.isCancelled,
              !waiting.isEmpty || NSApp.nextEvent(matching: .keyUp, until: nil, inMode: .default, dequeue: false) != nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return !Task.isCancelled && heldButtons.contains(button)
    }

    private func handleWaiting() {
        while settling == nil, !waiting.isEmpty { waiting.removeFirst()() }
    }

    private func handle(_ button: TVRemoteButton, _ phase: TVRemotePhase) {
        hasUserInput = true
        onPress?(button, phase)
        if phase == .down {
            let top = topLayer
            pressOwners[button] = interceptors.last { $0.layer >= top && $0.handle(button, .down) }?.id
            if pressOwners[button] != nil {
                holdUntilUpdate()
                return
            }
        } else if let owner = pressOwners[button] {
            if phase == .up { pressOwners[button] = nil }
            _ = interceptors.first { $0.id == owner }?.handle(button, phase)
            holdUntilUpdate()
            return
        }
        perform(button, phase)
        // Most releases do nothing.
        if phase != .up || button == .select, !isSearching(button.direction) { holdUntilUpdate() }
    }

    private func perform(_ button: TVRemoteButton, _ phase: TVRemotePhase) {
        if focused.map(isCandidate) != true {
            let gone = focused
            validate()
            // Finding a new control was this turn's one move; the press acts from it.
            if focused !== gone {
                waiting.insert({ [self] in
                    perform(button, phase)
                    holdUntilUpdate()
                }, at: 0)
                return
            }
        }
        // Nothing to focus on the page showing: only Back does anything, not the control still focused under it.
        if let focused, focused.layer < topLayer, button != .back { return }

        switch (button, phase) {
        case (.select, .down):
            guard let control = focused else { return }
            selectPress = (control, Task { [weak self] in
                guard let self, await self.isLongPress(.select), self.longPress(control) else { return }
                self.selectPress = nil
            })
        case (.select, .up):
            guard let (control, hold) = selectPress else { return }
            hold.cancel()
            selectPress = nil
            if control === focused { control.activate?() }
        case (.longSelect, .down):
            guard let control = focused else { return }
            if !longPress(control) { control.activate?() }
        case (.playPause, .down):
            focused?.actions.playPause?()
        case (.back, .down):
            back()
        case (_, .down), (_, .repeated):
            guard let direction = button.direction else { return }
            move(direction, isRepeat: phase == .repeated)
        default:
            break
        }
    }

    private func longPress(_ control: FocusControl) -> Bool {
        if let action = control.actions.longPress {
            action()
        } else if let actions = control.actions.menu?(), !actions.isEmpty {
            TVPresenter.shared.openMenu(actions, beside: control)
        } else {
            return false
        }
        return true
    }

    private func back() {
        let top = topLayer
        let handlers = backHandlers.values.filter { handler in
            guard handler.isActive, handler.layer == top else { return false }
            guard handler.kind == .exitCommand, let anchor = handler.anchor else { return true }
            // Only while focus is inside the view the command is on.
            return focused?.anchor.map { Self.frame(of: anchor).insetBy(dx: -1, dy: -1).contains(Self.frame(of: $0)) } ?? false
        }
        func area(_ handler: BackHandler) -> CGFloat {
            handler.anchor.map { $0.bounds.width * $0.bounds.height } ?? .infinity
        }
        for handler in handlers.sorted(by: { ($0.kind.rawValue, area($0)) < ($1.kind.rawValue, area($1)) }) where handler.handle() {
            return
        }
        if top == 0 { TVAppWindow.leaveApp() }
    }

    // MARK: Candidates

    private var candidates: [FocusControl] {
        let top = topLayer
        return controls.values.filter { $0.layer == top && isCandidate($0) }
    }

    /// The layer presses go to: the highest with a control on it, or a page presented without any, such as a
    /// loading player.
    public var topLayer: Int {
        let presented = backHandlers.values.filter { $0.kind == .dismiss && $0.isActive }.map(\.layer)
        return (controls.values.filter(isCandidate).map(\.layer) + presented).max() ?? 0
    }

    private func isCandidate(_ control: FocusControl) -> Bool {
        guard control.isActive, control.isEnabled, let anchor = control.anchor else { return false }
        return anchor.window != nil && anchor.bounds.width > 1 && anchor.bounds.height > 1 && !anchor.isHiddenOrHasHiddenAncestor
    }

    /// A move is decided from where everything will be once scrolling settles, so quick presses work.
    private func refreshFrames(_ controls: [FocusControl]) {
        for control in controls {
            guard let anchor = control.anchor else { continue }
            control.frame = settledFrame(of: anchor)
            for section in control.sections {
                if let anchor = section.anchor, anchor.window != nil { section.frame = settledFrame(of: anchor) }
            }
        }
    }

    private func settledFrame(of view: NSView) -> CGRect {
        var frame = Self.frame(of: view)
        for scroll in Self.scrolls(around: view) {
            let pending = scroller.pendingOffset(of: scroll)
            frame = frame.offsetBy(dx: -pending.width, dy: -pending.height)
        }
        return frame
    }

    /// `view`'s frame in the window, y growing downward.
    static func frame(of view: NSView) -> CGRect {
        guard let root = view.window?.contentView else { return .null }
        var rect = view.convert(view.bounds, to: root)
        if !root.isFlipped { rect.origin.y = root.bounds.height - rect.maxY }
        return rect
    }

    /// The scroll views around `view`, innermost first.
    static func scrolls(around view: NSView) -> [NSScrollView] {
        Array(sequence(first: view.enclosingScrollView, next: { $0?.enclosingScrollView }).prefix { $0 != nil }.compactMap { $0 })
    }

    /// Where the controls in `scroll` sit in its content.
    func frames(in scroll: NSScrollView) -> [CGRect] {
        candidates.compactMap(\.anchor).filter { $0.isDescendant(of: scroll) }
            .map { scroll.contentView.convert($0.bounds, from: $0) }
    }

    // MARK: Moving

    /// Looking for a control that isn't built yet: lazy stacks build a row only as it scrolls into view, so
    /// quick presses can outrun it. One at a time; the same arrow again waits its turn and any other move ends it.
    private final class Search {
        let direction: MoveCommandDirection
        let origin: FocusControl
        let anchor: NSView
        let scroll: NSScrollView
        /// Where the scroll view rested. What is found scrolls just into view from there.
        let start: CGPoint
        let deadline = CACurrentMediaTime() + 2
        var idle = 0
        var queued = 0
        init(_ direction: MoveCommandDirection, _ origin: FocusControl, _ anchor: NSView, _ scroll: NSScrollView, from start: CGPoint) {
            (self.direction, self.origin, self.anchor, self.scroll, self.start) = (direction, origin, anchor, scroll, start)
        }
    }

    private func move(_ direction: MoveCommandDirection, isRepeat: Bool = false) {
        if let move = focused?.actions.move, move(direction) { return }
        awaitsDefault = false
        if let search {
            if search.direction == direction {
                if !isRepeat { search.queued += 1 }
                return
            }
            endSearch(restoring: true)
        }
        guard !step(direction), let current = focused, let anchor = current.anchor,
              let scroll = Self.scrolls(around: anchor).first(where: { scroller.canScroll($0, direction) }) else { return }
        scroller.showIfHidden(current)
        search = Search(direction, current, anchor, scroll, from: scroller.target(of: scroll))
        continueSearch()
    }

    private func continueSearch() {
        guard let search else { return }
        guard focused === search.origin, isCandidate(search.origin) else {
            endSearch(restoring: focused == nil)
            return
        }
        // Another press may have made the app move focus.
        guard settling == nil else {
            searchAgain(search)
            return
        }
        scroller.scroll(search.scroll, to: search.start)
        if step(search.direction, inside: search.scroll.documentView) {
            finish(search)
            return
        }
        let content = search.scroll.documentView?.frame.size ?? .zero
        if deadEnd?.origin.value !== search.origin || deadEnd?.direction != search.direction || deadEnd?.content != content {
            scroller.scroll(search.scroll, to: scroller.advance(search.start, in: search.scroll, search.direction, past: search.anchor))
        }
        search.idle = scroller.showsAhead(of: search.anchor, in: search.scroll, search.direction) ? search.idle + 1 : 0
        // Arrived: a row coming into view may still be laying out.
        if search.idle > 4 || CACurrentMediaTime() > search.deadline {
            if search.idle > 4 { deadEnd = (Weak(search.origin), search.direction, content) }
            endSearch(restoring: true)
            // Out of time, but what is ahead shows: go past it.
            if search.idle > 0, step(search.direction, leavingScroll: true) { finish(search) }
            return
        }
        searchAgain(search)
    }

    private func searchAgain(_ search: Search) {
        after(0.025) { [self] in if self.search === search { continueSearch() } }
    }

    /// Whether the last move that way only started a search or gave it one more step. A hold would delay it.
    private func isSearching(_ direction: MoveCommandDirection?) -> Bool {
        search.map { $0.direction == direction } ?? false
    }

    private func finish(_ search: Search) {
        let move = { [self] in
            move(search.direction)
            if !isSearching(search.direction) { holdUntilUpdate() }
        }
        waiting.insert(contentsOf: Array(repeating: move, count: search.queued), at: 0)
        handleWaiting()
    }

    private func endSearch(restoring: Bool) {
        guard let search else { return }
        self.search = nil
        if restoring { scroller.scroll(search.scroll, to: search.start) }
    }

    /// Moves focus to the best control that way among those built. False when there is none, or it is so far away
    /// that others may still have to be built before it.
    @discardableResult
    private func step(_ direction: MoveCommandDirection, inside container: NSView? = nil, leavingScroll: Bool = false) -> Bool {
        let all = candidates
        refreshFrames(all)
        guard let current = focused, all.contains(where: { $0 === current }) else {
            guard let first = entry(in: all) ?? all.first else { return false }
            focus(first)
            return true
        }
        let sections = current.sections
        if sections.contains(where: { $0.entry != nil && $0.entry != direction }),
           let opposite = sections.compactMap(\.entry).first?.opposite, opposite == direction,
           let back = history.last(where: { entry in all.contains { $0 === entry.value && !$0.sections.contains { $0.entry != nil } } })?.value {
            focus(back)
            return true
        }
        var others = all.filter { other in
            other !== current && other.sections.allSatisfy { section in
                section.entry == nil || section.entry == direction || sections.contains { $0 === section }
            }
        }
        // Artwork running behind the tab bar makes the page's section reach past it on every side.
        if current.actions.isNavigation, direction != .down {
            others = others.filter(\.actions.isNavigation)
        }
        if let container {
            others = others.filter { $0.anchor?.isDescendant(of: container) ?? false }
        }
        // Up and Down leave a page only once it is scrolled to that end: its unbuilt rows come first.
        if !leavingScroll, direction == .up || direction == .down, let anchor = current.anchor,
           let page = Self.scrolls(around: anchor).last(where: { scroller.canScroll($0, direction) }),
           let content = page.documentView {
            others = others.filter { $0.anchor?.isDescendant(of: content) ?? false }
        }
        // Innermost section outward: a move stays inside its section while it can.
        var searched: AnyObject = current
        for level in sections.map(Optional.some) + [nil] {
            // Each section directly under this level is one target, each loose control another.
            var groups: [(frame: CGRect, members: [FocusControl], section: FocusSection?)] = []
            for control in others where level == nil || control.sections.contains(where: { $0 === level }) {
                let chain = control.sections
                let child: FocusSection? = if let i = chain.firstIndex(where: { $0 === level }) {
                    i > 0 ? chain[i - 1] : nil
                } else {
                    chain.last
                }
                if let child {
                    if child === searched { continue }
                    if let i = groups.firstIndex(where: { $0.section === child }) {
                        groups[i].members.append(control)
                    } else {
                        let frame = child.frame.isNull ? control.frame : child.frame
                        groups.append((FocusGeometry.part(of: frame, past: current.frame, direction), [control], child))
                    }
                } else {
                    groups.append((control.frame, [control], nil))
                }
            }
            // Not into a section that starts that way but has its controls elsewhere.
            groups.removeAll { !$0.members.contains { FocusGeometry.reaches($0.frame, past: current.frame, direction) } }
            if let i = FocusGeometry.best(from: current.frame, direction, among: groups.map(\.frame)) {
                let next = member(of: groups[i].members, in: groups[i].section, from: current.frame, direction)
                if !leavingScroll, mayHideUnbuilt(between: current, and: next, direction) { return false }
                focus(next)
                return true
            }
            if let level { searched = level }
        }
        return false
    }

    /// Whether a lazy stack may still have to build something on the way to `next`, such as rows between a page's
    /// grid and the controls at its top: there is room for it, and `next` is off screen.
    private func mayHideUnbuilt(between current: FocusControl, and next: FocusControl, _ direction: MoveCommandDirection) -> Bool {
        guard FocusGeometry.gap(from: current.frame, to: next.frame, direction) > FocusScroller.ahead,
              let from = current.anchor, let to = next.anchor else { return false }
        return Self.scrolls(around: from).contains { scroll in
            scroller.canScroll(scroll, direction) && scroll.documentView.map(to.isDescendant(of:)) ?? false
                && !scroll.contentView.bounds.intersects(scroll.contentView.convert(to.bounds, from: to))
        }
    }

    /// Where focus lands on entering a section: its named entry, a sidebar's last focused control, else, as
    /// on tvOS, the one closest to where focus came from.
    private func member(of members: [FocusControl], in section: FocusSection?, from origin: CGRect,
                        _ direction: MoveCommandDirection) -> FocusControl {
        members.first(where: \.actions.isSectionEntry)
            // tvOS returns to the search keyboard at its first letter.
            ?? members.first { section?.lastFocused != nil && $0.actions.isPageHeader && $0.actions.prefersDefaultFocus }
            ?? members.first { section?.entry != nil && $0 === section?.lastFocused }
            ?? members[FocusGeometry.entry(from: origin, direction, among: members.map(\.frame)) ?? 0]
    }

    // MARK: Focusing

    func focus(_ control: FocusControl, mirror: Bool = true) {
        guard control !== focused else { return }
        let previous = focused
        if let previous {
            history.removeAll { $0.value == nil || $0.value === previous }
            history.append(Weak(previous))
            if history.count > 32 { history.removeFirst() }
        }
        search = nil
        isReturning = false
        returnTarget = nil
        unready = nil
        if let anchor = control.anchor { control.frame = settledFrame(of: anchor) }
        focused = control
        arrivalsAtFocus = arrivals
        control.isFocused = true
        previous?.isFocused = false
        for section in control.sections { section.lastFocused = control }
        Self.log.info("focus \(String(describing: control.frame), privacy: .public) layer \(control.layer)")
        if mirror { mirrorFocus() }
        scroller.reveal(control, from: previous)
    }

    /// Moves SwiftUI's focus to the engine's. Nothing else is set: it takes focus from the old control and updates
    /// the bindings around both itself. A second request in the same update makes it pass focus back and forth
    /// forever.
    private func mirrorFocus() {
        guard let control = focused else { return }
        if systemFocused != control.systemID {
            control.echoDeadline = CACurrentMediaTime() + 2
            settle()
        } else {
            holdUntilUpdate()
        }
        setSystemFocus(control.systemID)
    }

    private func settle() {
        settles += 1
        let settle = settles
        settling = settle
        // It answers, unless the control goes away first.
        after(0.3) { [self] in
            guard settling == settle else { return }
            // After a stall this can run before the update that focuses the control.
            afterUpdate { [self] in if settling == settle { didSettle() } }
        }
    }

    /// Keeps the next press waiting until SwiftUI has taken in what has changed so far. The app may have moved
    /// focus itself for the last one.
    private func holdUntilUpdate() {
        guard settling == nil else { return }
        settles += 1
        let settle = settles
        settling = settle
        afterUpdate { [self] in if settling == settle { didSettle() } }
    }

    /// Runs `action` once SwiftUI has taken in what has changed so far, which it does as the run loop goes idle.
    private func afterUpdate(_ action: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, .max) { _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { action() } }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func didSettle() {
        settling = nil
        handleWaiting()
    }

    private func after(_ delay: Double, _ action: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { action() } }
    }

    func systemFocusMoved(to id: UUID?) {
        systemFocused = id
        if let id, let control = controls.values.first(where: { $0.systemID == id }) { adopt(control) }
    }

    /// SwiftUI moved its focus, because a view set its `@FocusState`: follow it.
    private func adopt(_ control: FocusControl) {
        let isEcho = CACurrentMediaTime() < control.echoDeadline
        control.echoDeadline = 0
        guard control !== focused else {
            guard let settle = settling else { return }
            // After the update that focused it.
            after(0) { [self] in if settling == settle { didSettle() } }
            return
        }
        // Focus has moved on since, and SwiftUI has been told.
        if isEcho { return }
        guard isCandidate(control) else {
            unready = control
            return
        }
        // SwiftUI picks a control of its own under a sheet that opens.
        guard control.layer >= topLayer else { return }
        // SwiftUI picks a control of its own when a sheet or a page closes. Focus goes back to the one that
        // opened it.
        if isReturning || focused?.layer ?? 0 > control.layer {
            validate()
            return
        }
        guard let old = focused else {
            awaitsDefault = false
            focus(control, mirror: false)
            return
        }
        // SwiftUI also picks a control of its own when the focused one is about to go: a tab, or any card while
        // a page closes. What it is shows once the update is over.
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                guard focused === old else { return }
                let isSwiftUIsPick = isReturning || control.isNavigation && !old.isNavigation && !isCandidate(old)
                if isCandidate(control), !isSwiftUIsPick {
                    awaitsDefault = false
                    focus(control, mirror: false)
                } else {
                    validate()
                    mirrorFocus()
                }
            }
        }
    }

    /// Focuses the control last focused in `section`, or its entry. False when focus is already there.
    func focus(section: FocusSection) -> Bool {
        let members = candidates.filter { $0.sections.contains { $0 === section } }
        guard !members.isEmpty, !members.contains(where: { $0 === focused }) else { return false }
        focus(members.first(where: \.actions.isSectionEntry) ?? members.first { $0 === section.lastFocused } ?? members[0])
        return true
    }

    /// The control on `layer`'s page that has focus, or had it last: not a tab, a sidebar row or a menu's.
    func pageFocus(onLayer layer: Int) -> FocusControl? {
        ([focused] + history.reversed().map(\.value)).lazy.compactMap { $0 }.first { $0.layer == layer && !$0.isNavigation }
    }

    /// A page is closing: focus goes back to the control that opened it.
    func willReturn(to opener: FocusControl?) {
        isReturning = true
        returnTarget = Weak(opener)
    }

    /// After controls come, go or change: when the focused one can't have focus any more, find another.
    func scheduleValidate() {
        guard !validateScheduled else { return }
        validateScheduled = true
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                validateScheduled = false
                validate()
            }
        }
    }

    private func validate() {
        let all = candidates
        if let control = unready, all.contains(where: { $0 === control }) {
            awaitsDefault = false
            focus(control, mirror: false)
            return
        }
        // A closing page stays focusable while it fades out.
        let canReturn = isReturning && all.contains { $0 === returnTarget?.value }
        if !canReturn, let focused, all.contains(where: { $0 === focused }) {
            if awaitsDefault, !focused.actions.prefersDefaultFocus, let first = all.first(where: \.actions.prefersDefaultFocus) {
                refreshFrames(all)
                focus(first)
            }
            return
        }
        guard let layer = all.first?.layer else {
            // A page presented with nothing to focus leaves focus where Back returns to.
            if focused?.layer ?? topLayer >= topLayer { loseFocus() }
            return
        }
        refreshFrames(all)
        // Leaving a layer returns to what had focus under it, as Back from a page does.
        if isReturning || layer < focused?.layer ?? lostLayer,
           let back = (history + [returnTarget].compactMap { $0 }).last(where: { entry in all.contains { $0 === entry.value && !(isReturning && $0.isNavigation) } })?.value {
            awaitsDefault = false
            focus(back)
            return
        }
        // Gone from a page that is still showing: a new default control, as in a panel that replaced the
        // button, else what took its place, such as the first card of a row that replaced its loading
        // placeholder. Anything else is a new page.
        if !isReturning, let focused, controls[ObjectIdentifier(focused)] == nil, focused.layer == layer, !awaitsDefault {
            if let new = all.first(where: { $0.actions.prefersDefaultFocus && $0.arrival > arrivalsAtFocus }) {
                focus(new)
                return
            }
            let place = focused.frame.origin
            func distance(_ control: FocusControl) -> CGFloat { hypot(control.frame.minX - place.x, control.frame.minY - place.y) }
            if let next = all.filter({ $0.isNavigation == focused.isNavigation }).min(by: { distance($0) < distance($1) }) {
                focus(next)
                return
            }
        }
        awaitsDefault = true
        if let first = entry(in: all) { focus(first) } else { loseFocus() }
    }

    /// Where a new page starts: its default control, else the first one that isn't in a tab bar.
    private func entry(in all: [FocusControl]) -> FocusControl? {
        all.first(where: \.actions.prefersDefaultFocus)
            ?? all.filter { !$0.isNavigation }
                .min { ($0.frame.minY.rounded(), $0.frame.minX) < ($1.frame.minY.rounded(), $1.frame.minX) }
    }

    private func loseFocus() {
        guard let previous = focused else { return }
        history.append(Weak(previous))
        lostLayer = previous.layer
        focused = nil
        previous.isFocused = false
        setSystemFocus(nil)
        holdUntilUpdate()
    }
}

private extension MoveCommandDirection {
    var opposite: MoveCommandDirection {
        switch self {
        case .up: .down
        case .down: .up
        case .left: .right
        default: .left
        }
    }
}
#endif
