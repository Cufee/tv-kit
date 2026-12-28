#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import TVUIKit

/// One at a time: there is one focus engine.
@MainActor
@Suite(.serialized)
struct FocusMoveTests {
    /// Up from every episode stops at the seasons before it reaches the buttons, in a real window.
    @Test(.timeLimit(.minutes(1))) func upVisitsEveryRowOfAShowPage() async throws {
        let page = await FocusPage {
            VStack(alignment: .leading, spacing: 40) {
                HStack(spacing: 24) { Stop("play", 260, 66); Stop("more", 160, 66) }.tvFocusRow()
                HStack(spacing: 0) { ForEach(1..<5) { Stop("season\($0)", 130, 66) } }.tvFocusRow()
                TVShelf("") { ForEach(1..<9) { Stop("episode\($0)", 410, 300) } }
            }
        }
        #expect(page.focus == "play")
        await page.press(.down)
        #expect(page.focus.hasPrefix("season"))
        await page.press(.down)
        #expect(page.focus == "episode1")
        for column in [2, 5, 8] {
            for _ in 0..<8 where page.focus != "episode\(column)" { await page.press(.right) }
            await page.press(.up)
            #expect(page.focus.hasPrefix("season"), "Up from episode \(column) went to \(page.focus)")
            await page.press(.up)
            #expect(["play", "more"].contains(page.focus))
            await page.press(.down)
            await page.press(.down)
            #expect(page.focus.hasPrefix("episode"))
        }
        await page.close()
    }

    /// Up returns to the entry of the whole header, though it sits in a smaller section inside.
    @Test(.timeLimit(.minutes(1))) func aSectionCanOwnTheEntriesInsideIt() async throws {
        let page = await FocusPage {
            VStack(alignment: .leading, spacing: 40) {
                HStack(spacing: 24) {
                    Stop("play", 260, 66)
                    HStack(spacing: 24) { Stop("like", 160, 66); Stop("dislike", 160, 66).tvSectionEntry(true) }.tvFocusSection()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .tvFocusSection(ownsNestedEntries: true)
                // Its picker names an entry only for itself.
                HStack(spacing: 24) {
                    Stop("previous", 260, 66)
                    HStack(spacing: 24) { Stop("today", 160, 66).tvSectionEntry(true) }.tvFocusSection()
                }
                .tvFocusRow()
                Stop("below", 260, 66).tvFocusRow()
            }
        }
        #expect(page.focus == "play")
        await page.press(.down)
        #expect(page.focus == "previous")
        await page.press(.down)
        #expect(page.focus == "below")
        await page.press(.up)
        #expect(page.focus == "previous")
        await page.press(.up)
        #expect(page.focus == "dislike")
        // Only from outside the header.
        await page.press(.left)
        await page.press(.left)
        #expect(page.focus == "play")
        await page.press(.right)
        #expect(page.focus == "like")
        await page.close()
    }

    /// Its own entry counts for the header, and the picker's only for the picker.
    @Test(.timeLimit(.minutes(1))) func anOwnerInsideAnOwnerKeepsItsOwnEntries() async throws {
        let choice = Choice()
        choice.value = 3
        let page = await FocusPage { Header(choice: choice) }
        #expect(page.focus == "play")
        for _ in 0..<4 {
            await page.send(.down)
            #expect(choice.value == 3)
            await page.press(.down)
            #expect(page.focus == "below")
            await page.press(.up)
            #expect(page.focus == "play")
        }
        await page.close()
    }

    /// The rows are centered and the first key is far left of the buttons under it.
    @Test(.timeLimit(.minutes(1))) func downReachesTheEndOfTextEntry() async throws {
        let choice = Choice()
        let page = await FocusPage {
            VStack(spacing: 40) { Stop("first", 260, 66); TVTextField("Name", text: Bindable(choice).text) }
        }
        #expect(page.focus == "first")
        await page.send(.down)
        await page.send(.select)
        #expect(TVPresenter.shared.presentations.count == 1)
        await page.send(.select)
        for _ in 0..<3 { await page.send(.down) }
        await page.send(.select)
        for _ in 0..<100 where !TVPresenter.shared.presentations.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(TVPresenter.shared.presentations.isEmpty)
        #expect(choice.text == "a")
        await page.close()
    }

    /// The page may start behind the bar.
    @Test(.timeLimit(.minutes(1))) func onlyDownLeavesTheTabBar() async throws {
        let choice = Choice()
        let page = await FocusPage {
            TVTabView(selection: Bindable(choice).value, tabs: (0..<3).map { TVTab("Tab \($0)", systemImage: "house", id: $0) }) { tab in
                Stop("hero\(tab)", 1920, 700).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).ignoresSafeArea()
            }
        }
        #expect(page.focus == "hero0")
        await page.send(.back)
        for tab in [1, 2] {
            await page.send(.right)
            #expect(choice.value == tab)
        }
        await page.send(.left)
        #expect(choice.value == 1)
        await page.press(.down)
        #expect(page.focus == "hero1")
        await page.close()
    }

    @Test(.timeLimit(.minutes(1))) func aMessagesButtonIsReachedFromTheSide() async throws {
        let page = await FocusPage {
            VStack(alignment: .leading, spacing: 40) {
                Stop("first", 160, 66)
                TVStateMessage(symbol: "tv", title: "Nothing here", actionTitle: "Try Again") { FocusPage.showing?.focus = "tried" }
            }
        }
        #expect(page.focus == "first")
        await page.send(.down)
        await page.press(.select)
        #expect(page.focus == "tried")
        await page.close()
    }

    @Observable final class Choice {
        var value = 0
        var text = ""
    }

    private struct Header: View {
        @Bindable var choice: Choice
        var body: some View {
            VStack(alignment: .leading, spacing: 40) {
                VStack(alignment: .leading, spacing: 40) {
                    Stop("play", 260, 66).tvSectionEntry(true)
                    TVSegmentedPicker("Season", selection: $choice.value, options: (1...5).map { ($0, "Season \($0)") }).fixedSize()
                }
                .tvFocusSection(ownsNestedEntries: true)
                Stop("below", 260, 66).tvFocusRow()
            }
        }
    }

    /// A grid that starts at its first card does so only for a move from outside it.
    @Test(.timeLimit(.minutes(1))) func movesInsideAGridKeepTheirColumn() async throws {
        struct Card: Identifiable { let id: Int }
        let page = await FocusPage {
            VStack(alignment: .leading, spacing: 40) {
                HStack(spacing: 24) { Spacer(); Stop("sort", 160, 66) }.tvFocusRow()
                TVFocusGrid((1...8).map(Card.init), columns: 4, entersAtFirst: true) { Stop("card\($0.id)", 260, 300) }
            }
        }
        #expect(page.focus == "sort")
        await page.press(.down)
        #expect(page.focus == "card1")
        await page.press(.right)
        await page.press(.right)
        await page.press(.down)
        #expect(page.focus == "card7")
        await page.press(.up)
        #expect(page.focus == "card3")
        await page.close()
    }

    /// What a link does before it opens its page: nothing may stay above the page.
    @Test(.timeLimit(.minutes(1))) func dismissingClosesNestedSheetsAndMenus() async throws {
        let shown = Shown()
        let page = await FocusPage { Sheets(shown: shown) }
        await page.press(.down)
        #expect(page.focus == "opener")
        shown.sheet = true
        await page.wait(for: "inSheet")
        shown.nested = true
        await page.wait(for: "inNested")
        TVPresenter.shared.openMenu([TVMenuAction(title: "Remove") {}], under: TVFocusEngine.shared.focused)
        #expect(TVPresenter.shared.menu != nil)

        TVAppWindow.dismissPresentations()
        #expect(TVPresenter.shared.menu == nil)
        #expect(!shown.sheet && !shown.nested)
        await page.wait(for: "opener")
        #expect(page.focus == "opener")
        #expect(TVPresenter.shared.presentations.isEmpty)
        await page.close()
    }

    /// A link that arrives while a sheet is open on another tab: focusing the old tab would select it again.
    @Test(.timeLimit(.minutes(1)), arguments: [0, 100]) func aLinkKeepsTheTabItOpens(pushDelay: Int) async throws {
        let app = Linked()
        let page = await FocusPage { LinkedApp(app: app) }
        #expect(page.focus == "page0")
        await page.send(.back)
        await page.send(.right)
        await page.send(.right)
        #expect(app.tab == 2)
        await page.press(.down)
        #expect(page.focus == "page2")
        app.sheet = 2
        await page.wait(for: "inSheet")

        TVAppWindow.dismissPresentations()
        app.tab = 0
        if pushDelay > 0 { try await Task.sleep(for: .milliseconds(pushDelay)) }
        app.path = [7]
        await page.wait(for: "linked")
        try await Task.sleep(for: .milliseconds(700))
        #expect(app.tab == 0)
        #expect(page.focus == "linked")
        await page.close()
    }

    @Observable final class Linked {
        var tab = 0
        var path: [Int] = []
        /// The tab with a sheet open.
        var sheet: Int?
    }

    private struct LinkedApp: View {
        @Bindable var app: Linked
        var body: some View {
            TVTabView(selection: $app.tab, tabs: (0..<3).map { TVTab("Tab \($0)", systemImage: "house", id: $0) }) { tab in
                if tab == 0 {
                    TVNavigationStack(path: $app.path) { Stop("page0", 260, 66) } destination: { _ in Stop("linked", 260, 66) }
                } else {
                    Stop("page\(tab)", 260, 66)
                        .tvSheet(isPresented: Binding(get: { app.sheet == tab }, set: { if !$0 { app.sheet = nil } })) { Stop("inSheet", 260, 66) }
                }
            }
        }
    }

    @Observable final class Shown {
        var sheet = false
        var nested = false
    }

    private struct Sheets: View {
        @Bindable var shown: Shown
        var body: some View {
            VStack(spacing: 40) { Stop("first", 260, 66); Stop("opener", 260, 66) }
                .tvSheet(isPresented: $shown.sheet) {
                    Stop("inSheet", 260, 66).tvSheet(isPresented: $shown.nested) { Stop("inNested", 260, 66) }
                }
        }
    }
}

private struct Stop: View {
    let name: String, size: CGSize
    init(_ name: String, _ width: CGFloat, _ height: CGFloat) { (self.name, size) = (name, CGSize(width: width, height: height)) }

    var body: some View {
        Button {} label: { Label(name: name).frame(width: size.width, height: size.height) }.tvButtonStyle(.plain)
    }

    private struct Label: View {
        let name: String
        @TVControlFocus private var isFocused
        var body: some View {
            Color.gray.onChange(of: isFocused, initial: true) { _, focused in if focused { FocusPage.showing?.focus = name } }
        }
    }
}

/// A page in a window that never shows.
@MainActor
private final class FocusPage {
    static weak var showing: FocusPage?
    var focus = ""
    private let window: NSWindow

    init<Page: View>(@ViewBuilder _ page: @escaping () -> Page) async {
        NSApplication.shared.setActivationPolicy(.prohibited)
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1920, height: 1080), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        Self.showing = self
        let host = NSHostingView(rootView: SystemFocusHost(content: TVPresentationHost(content: page)))
        host.sizingOptions = []
        window.contentView = host
        for _ in 0..<100 where focus.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func press(_ button: TVRemoteButton) async {
        let before = focus
        TVFocusEngine.shared.press(button, .down)
        TVFocusEngine.shared.press(button, .up)
        for _ in 0..<100 where focus == before { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// For controls that don't report their focus.
    func send(_ button: TVRemoteButton) async {
        TVFocusEngine.shared.press(button, .down)
        TVFocusEngine.shared.press(button, .up)
        try? await Task.sleep(for: .milliseconds(700))
    }

    func wait(for name: String) async {
        for _ in 0..<100 where focus != name { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func close() async {
        window.contentView = nil
        try? await Task.sleep(for: .milliseconds(200))
    }
}
#endif
