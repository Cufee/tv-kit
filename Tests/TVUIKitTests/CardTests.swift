import Testing
import TVUIKit

#if os(macOS)
import SwiftUI

@MainActor @Test func focusLeavesCaptionInPlaceAndClearOfTheArtwork() throws {
    let bridge = TVFocusBridge(id: "test", control: { view, _ in view }, section: { $0 },
                               move: { view, _ in view }, focusObserver: { view, _ in view })
    func render(_ focused: Bool) throws -> CGImage {
        let card = TVCardLabel(size: CGSize(width: 240, height: 360), cornerRadius: 12,
                               captionHeight: 90, alignment: .center, captionWidth: 260) {
            Color.blue
        } caption: {
            Text("Channel").font(.system(size: 22)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).background(.red)
        }
        .padding(24)
        .environment(\.tvFocusBridge, bridge)
        .environment(\.tvControlIsFocused, focused)
        return try #require(ImageRenderer(content: card).cgImage)
    }

    // Compare everything from just under the focused artwork's edge through the caption, including
    // the edges of the caption's coloured frame.
    func pixels(_ image: CGImage, y: Int, height: Int = 60) throws -> Data {
        #expect(image.height == 524)
        #expect(image.width == 308)
        let crop = try #require(image.cropping(to: CGRect(x: 0, y: y, width: 308, height: height)))
        let bitmap = NSBitmapImageRep(cgImage: crop)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
    let rest = try render(false)
    let lifted = try render(true)
    // The artwork ends at 384 at rest and at 402 focused; the caption starts at 410.
    #expect(try pixels(lifted, y: 404, height: 100) == pixels(rest, y: 404, height: 100))
    #expect(try pixels(lifted, y: 380, height: 20) != pixels(rest, y: 380, height: 20), "The artwork grew")
}
#endif

@Test func navigationOrderIsHomeBrowsePersonalSettingsSearch() {
    let sections: [(String, TVNavRole)] = [
        ("Search", .search), ("Library", .personal), ("Settings", .settings),
        ("Home", .home), ("Discover", .browse), ("History", .personal), ("Schedule", .browse),
    ]
    let ordered = sections.tvNavOrdered(by: \.1).map(\.0)
    #expect(ordered == ["Home", "Discover", "Schedule", "Library", "History", "Settings", "Search"])
}
