#if os(macOS)
import CoreGraphics
import Testing
@testable import TVUIKit

private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 100, _ h: CGFloat = 100) -> CGRect {
    CGRect(x: x, y: y, width: w, height: h)
}

@Test func rightPrefersTheSameRowOverANearerItemAbove() {
    #expect(FocusGeometry.best(from: rect(0, 500), .right, among: [rect(120, 360), rect(260, 500)]) == 1)
}

@Test func rightAtTheEndOfARowStaysPut() {
    // The last poster of a short row, with a tab up and to the right.
    #expect(FocusGeometry.best(from: rect(360, 1180, 240, 465), .right, among: [rect(597, 54, 130, 52)]) == nil)
}

@Test func downFromAWideButtonPicksTheItemUnderItsCentre() {
    let row = (0..<6).map { rect(CGFloat($0) * 300, 400, 200, 300) }
    #expect(FocusGeometry.best(from: rect(600, 100, 400, 80), .down, among: row) == 2)
}

@Test func nothingBehindTheArrowIsATarget() {
    let left = rect(300, 500), levelButNotRight = rect(480, 300, 100, 500)
    #expect(FocusGeometry.best(from: rect(500, 500), .right, among: [left, levelButNotRight]) == nil)
    #expect(FocusGeometry.best(from: rect(500, 500), .left, among: [left, levelButNotRight]) == 0)
}

@Test func enteringARowLandsUnderWhereFocusCameFrom() {
    let row = [rect(0, 400), rect(300, 400), rect(620, 400), rect(940, 400)]
    #expect(FocusGeometry.entry(from: rect(640, 100), .down, among: row) == 2)
}

/// Rests measured in the tvOS simulator: eight rows, 311 and 470 pt high by turns, in a 1080 pt page.
@Test(arguments: [
    // (item, offset before, offset after)
    (1015.0...1326.0, 11.0, 426.0),
    (1430.0...1900.0, 426.0, 1000.0),   // down: its end stops 180 pt from the bottom
    (1015.0...1326.0, 1000.0, 835.0),   // up: its start stops 180 pt from the top
    (441.0...911.0, 835.0, 0.0),        // it also shows at the very top, so the page goes there
    (2004.0...2315.0, 1000.0, 1415.0),
    (3582.0...4052.0, 2900.0, 3006.0),  // and at the very end
    (805.0...871.0, 700.0, 625.0),      // already fully on screen: only as far as the margin
    (805.0...871.0, 821.0, 0.0),        // partly cut off: to the very top
] as [(ClosedRange<Double>, Double, Double)])
func pagesRestWhereTVOSRestsThem(item: ClosedRange<Double>, before: Double, after: Double) {
    let rest = FocusGeometry.offset(showing: CGFloat(item.lowerBound)...CGFloat(item.upperBound), margin: 180,
                                    from: CGFloat(before), viewport: 1080, content: 0...4086)
    #expect(rest == CGFloat(after))
}

/// Not as on tvOS, which scrolls a little and hides the tab bar.
@Test func aPageAtItsStartStaysThereWhileTheCardFits() {
    func rest(_ item: ClosedRange<CGFloat>, from offset: CGFloat) -> CGFloat {
        FocusGeometry.offset(showing: item, margin: 180, from: offset, viewport: 1080, content: 0...4086)
    }
    #expect(rest(722...1034.5, from: 0) == 0)
    // Coming up from the next shelf, and asked again once the page is there.
    #expect(rest(722...1034.5, from: rest(722...1034.5, from: 1002.5)) == 0)
    // A list row leaves room for the ones after it, from either side.
    #expect(rest(934...1000, from: 0) == 100)
    #expect(rest(934...1000, from: 1500) == 100)
    // Too low for its lift, so not from the start, and asked again it stays.
    #expect(rest(722...1060, from: 0) == 160)
    #expect(rest(722...1060, from: rest(722...1060, from: 1002.5)) == rest(722...1060, from: 1002.5))
}

/// Also measured there: nothing to focus above a button leaves the page at its start, nothing below at its end.
@Test func theFirstAndLastControlsShowTheEndsOfThePage() {
    func rest(_ item: ClosedRange<CGFloat>, from offset: CGFloat, height: CGFloat, first: Bool = false, last: Bool = false) -> CGFloat {
        FocusGeometry.offset(showing: item, margin: 180, from: offset, viewport: 1080, content: 0...height, isFirst: first, isLast: last)
    }
    #expect(rest(449...518, from: 153, height: 1750, first: true) == 0)
    #expect(rest(449...518, from: 153, height: 1750) == 153)
    #expect(rest(544...610, from: 0, height: 1113, last: true) == 33)
    #expect(rest(1300...1366, from: 200, height: 2400, last: true) == 466)
}

/// Measured there too: twelve posters, 260 pt wide and 300 pt apart, in a 1920 pt row.
@Test(arguments: [
    // (poster, offset before, offset after)
    (6, 0.0, 300.0), (8, 600.0, 900.0), (11, 1500.0, 1800.0),
    (4, 900.0, 900.0), (2, 900.0, 600.0), (0, 300.0, 0.0),
] as [(Int, Double, Double)])
func rowsScrollJustFarEnough(poster: Int, before: Double, after: Double) {
    let start = 80 + 300 * CGFloat(poster)
    let rest = FocusGeometry.offset(showing: start...(start + 260), margin: 80, from: CGFloat(before), viewport: 1920,
                                    content: 0...3720, snaps: false)
    #expect(rest == CGFloat(after))
}

@Test func anItemTooTallForThePageShowsFromItsStart() {
    #expect(FocusGeometry.offset(showing: 2000...3500, margin: 180, from: 0, viewport: 1080, content: 0...9000) == 2000)
}
#endif
