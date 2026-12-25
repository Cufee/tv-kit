import Testing
@testable import TVUIKit

#if os(macOS)
import SwiftUI

@MainActor @Test func focusLeavesCaptionInPlaceAndClearOfTheArtwork() throws {
    func render(_ focused: Bool) throws -> CGImage {
        let card = TVCardLabel(size: CGSize(width: 240, height: 360), cornerRadius: 12,
                               captionHeight: 90, alignment: .center, captionWidth: 260) {
            Color.blue
        } caption: {
            Text("Channel").font(.system(size: 22)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).background(.red)
        }
        .padding(24)
        .environment(\.controlIsFocused, focused)
        return try #require(ImageRenderer(content: card).cgImage)
    }

    func pixels(_ image: CGImage, y: Int, height: Int) throws -> Data {
        #expect(image.height == 524)
        #expect(image.width == 308)
        let crop = try #require(image.cropping(to: CGRect(x: 24, y: y, width: 260, height: height)))
        let bitmap = NSBitmapImageRep(cgImage: crop)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
    let rest = try render(false)
    let lifted = try render(true)
    // The artwork ends at 384 at rest and at 404 focused; the caption's coloured frame starts at 410, and
    // the artwork's shadow must not darken it.
    #expect(try pixels(lifted, y: 410, height: 26) == pixels(rest, y: 410, height: 26))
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
