#if os(macOS)
import CoreGraphics
import SwiftUI
import Testing
@testable import TVUIKit

private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 100, _ h: CGFloat = 100) -> CGRect {
    CGRect(x: x, y: y, width: w, height: h)
}

/// One press recorded in the tvOS simulator, from a control at (800, 100), 300 × 150.
struct Landing: CustomTestStringConvertible {
    let testDescription: String
    var direction = MoveCommandDirection.down
    /// The sections the control itself is in.
    var home: [Int] = []
    var sections: [CGRect] = []
    let items: [(frame: CGRect, sections: [Int])]
    let lands: Int?
}

@Test(arguments: [
    Landing(testDescription: "a 10 pt overlap beats an aligned item 2 pt lower",
            items: [(rect(1090, 300, 300, 150), []), (rect(800, 302, 285, 150), [])], lands: 0),
    Landing(testDescription: "an item touching the path's edge is not in it",
            items: [(rect(1100, 300, 300, 150), [])], lands: nil),
    Landing(testDescription: "in one row, the closest overlap wins, not the closest item",
            items: [(rect(400, 300, 600, 150), []), (rect(1040, 300, 180, 150), [])], lands: 0),
    Landing(testDescription: "an item starting above us but ending below is reachable",
            items: [(rect(950, 40, 400, 400), [])], lands: 0),
    Landing(testDescription: "a row catches a move past its own items",
            sections: [rect(0, 260, 1920, 20)],
            items: [(rect(100, 260, 200, 20), [0]), (rect(800, 290, 300, 150), [])], lands: 0),
    Landing(testDescription: "a section only as wide as its items doesn't",
            sections: [rect(100, 300, 500, 150)],
            items: [(rect(100, 300, 200, 150), [0]), (rect(800, 600, 300, 150), [])], lands: 1),
    Landing(testDescription: "a section ending where the next item starts still catches",
            sections: [rect(0, 300, 900, 150)],
            items: [(rect(100, 300, 200, 150), [0]), (rect(950, 450, 300, 150), [])], lands: 0),
    Landing(testDescription: "a section reaching past an item beside it doesn't",
            sections: [rect(0, 300, 900, 150)],
            items: [(rect(100, 300, 200, 150), [0]), (rect(950, 449, 300, 150), [])], lands: 1),
    Landing(testDescription: "inside a section, the nearest row wins, however far aside",
            sections: [rect(0, 300, 1920, 500)],
            items: [(rect(50, 300, 200, 150), [0]), (rect(500, 302, 250, 150), [0])], lands: 0),
    Landing(testDescription: "a section starting beside us doesn't catch",
            sections: [rect(950, 240, 900, 300)],
            items: [(rect(1500, 400, 300, 100), [0])], lands: nil),
    Landing(testDescription: "our own section has no say",
            home: [0], sections: [rect(0, 260, 1920, 700)],
            items: [(rect(100, 400, 300, 150), [0])], lands: nil),
    Landing(testDescription: "nor does it hold us",
            home: [0], sections: [rect(0, 100, 1920, 900)],
            items: [(rect(800, 600, 300, 150), [0]), (rect(800, 350, 300, 150), [])], lands: 1),
    Landing(testDescription: "Right: 10 pt of shared height is enough", direction: .right,
            items: [(rect(1200, 240, 200, 150), []), (rect(1500, 100, 300, 150), [])], lands: 0),
    Landing(testDescription: "Right: a full-height section gives its first column, closest by height", direction: .right,
            sections: [rect(1300, 0, 500, 1080)],
            items: [(rect(1350, 900, 200, 100), [0]), (rect(1350, 500, 200, 100), [0]), (rect(1580, 300, 200, 100), [0])], lands: 1),
])
func focusLandsWhereTVOSPutsIt(_ landing: Landing) {
    let origin = FocusGeometry.Item(frame: rect(800, 100, 300, 150), sections: landing.home)
    let items = landing.items.map { FocusGeometry.Item(frame: $0.frame, sections: $0.sections) }
    #expect(FocusGeometry.landing(from: origin, landing.direction, among: items, sections: landing.sections) == landing.lands)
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
