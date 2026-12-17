import SwiftUI

/// A titled horizontal row of cards. Each shelf is its own focus section, so moving up or down returns
/// to the card last focused in that row. An empty title draws the cards alone.
public struct TVShelf<Content: View>: View {
    let title: String
    let note: String?
    let spacing: CGFloat
    let bottomInset: CGFloat
    let lazy: Bool
    let content: Content

    /// - Parameters:
    ///   - note: A few quiet words beside the title: what the row is, when its name alone doesn't say.
    ///   - bottomInset: Space under the cards, before the next shelf.
    ///   - lazy: False lays out every card at once, so focus can land on one far along the row (a
    ///     season's next episode) without it first being scrolled into view.
    public init(
        _ title: String, note: String? = nil, spacing: CGFloat = TVStyle.cardGap,
        bottomInset: CGFloat = TVStyle.shelfBottomInset, lazy: Bool = true, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.note = note
        self.spacing = spacing
        self.bottomInset = bottomInset
        self.lazy = lazy
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !title.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 20) {
                    Text(title)
                        .font(TVStyle.shelfTitle)
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                    if let note {
                        Text(note)
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(TVStyle.textTertiary)
                    }
                }
                .lineLimit(1)
                .frame(height: TVStyle.shelfTitleHeight)
                .padding(.horizontal, TVStyle.edge)
            }

            ScrollView(.horizontal) {
                Group {
                    if lazy {
                        LazyHStack(alignment: .top, spacing: spacing) { content }
                    } else {
                        HStack(alignment: .top, spacing: spacing) { content }
                    }
                }
                .padding(.horizontal, TVStyle.edge)
                .padding(.top, TVStyle.shelfLiftRoom)
                .padding(.bottom, bottomInset)
            }
            .scrollIndicators(.never)
            .scrollClipDisabled()
            .tvFocusSection()
        }
    }
}

/// A grid built from explicit rows. On tvOS each row is a full-width focus section: in a plain grid,
/// Down from a column with nothing beneath it (the last row is usually short) finds no target and focus
/// is stuck, while a full-width section always catches the move and hands focus to its nearest item.
public struct TVFocusGrid<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    let columns: Int
    let columnSpacing: CGFloat
    let rowSpacing: CGFloat
    let entersAtFirst: Bool
    let cell: (Item) -> Cell
    @FocusState private var focused: Item.ID?

    /// - Parameter entersAtFirst: Focus entering the grid starts at its first item, not at whichever
    ///   item sits under a wide control above. Only for a grid with nothing below it, since it also
    ///   applies coming up from below.
    public init(
        _ items: [Item], columns: Int, columnSpacing: CGFloat = TVStyle.cardGap, rowSpacing: CGFloat = 60,
        entersAtFirst: Bool = false, @ViewBuilder cell: @escaping (Item) -> Cell
    ) {
        self.items = items
        self.columns = columns
        self.columnSpacing = columnSpacing
        self.rowSpacing = rowSpacing
        self.entersAtFirst = entersAtFirst
        self.cell = cell
    }

    struct Row: Identifiable {
        let id: Item.ID
        let items: [Item]
    }

    static func rows(_ items: [Item], columns: Int) -> [Row] {
        let width = max(1, columns)
        return stride(from: 0, to: items.count, by: width).map { start in
            Row(id: items[start].id, items: Array(items[start..<min(start + width, items.count)]))
        }
    }

    public var body: some View {
        #if os(tvOS)
        grid
            .defaultFocus($focused, entersAtFirst ? items.first?.id : nil, priority: .userInitiated)
        #else
        if entersAtFirst {
            grid.tvFocusSection()
        } else {
            grid
        }
        #endif
    }

    private var grid: some View {
        LazyVStack(alignment: .leading, spacing: rowSpacing) {
            ForEach(Self.rows(items, columns: columns)) { row in
                HStack(alignment: .top, spacing: columnSpacing) {
                    ForEach(row.items) { item in
                        cell(item)
                            .focused($focused, equals: item.id)
                            .tvSectionEntry(entersAtFirst && item.id == items.first?.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Only on tvOS: a Mac engine finds a short row's neighbour geometrically, and a section
                // there would return to its last-focused item, so Up from one row's first column landed
                // on another column of the row above.
                #if os(tvOS)
                .focusSection()
                #endif
            }
        }
        .padding(.horizontal, TVStyle.edge)
    }
}

/// Grey blocks at the exact card sizes, shown while a shelf loads.
public struct TVShelfSkeleton: View {
    let size: CGSize
    let count: Int
    let captionHeight: CGFloat

    /// - Parameter captionHeight: Everything a loaded shelf draws under its artwork: the caption gap
    ///   (see `TVCardLabel`), the caption and the shelf's bottom inset. The skeleton is then exactly as
    ///   tall as the shelf, with its blocks where the artwork will be.
    public init(size: CGSize, count: Int = 6, captionHeight: CGFloat = 0) {
        self.size = size
        self.count = count
        self.captionHeight = captionHeight
    }

    public var body: some View {
        // Only the height is claimed. The blocks are drawn over a strip as wide as the page and clipped
        // to it, so a row of placeholders wider than the screen can't widen the page it sits in.
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: TVStyle.shelfHeaderHeight + size.height + captionHeight)
            .overlay(alignment: .topLeading) {
                // The blocks sit exactly where a `TVShelf`'s title and cards will: the title block is
                // centred in the title's line, and the cards start `shelfHeaderHeight` down.
                VStack(alignment: .leading, spacing: TVStyle.shelfHeaderHeight - TVStyle.shelfTitleHeight) {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(TVStyle.surface)
                        .frame(width: 280, height: 30)
                        .frame(height: TVStyle.shelfTitleHeight)
                    HStack(spacing: TVStyle.cardGap) {
                        ForEach(0..<count, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: TVStyle.cardRadius, style: .continuous)
                                .fill(TVStyle.surface)
                                .frame(width: size.width, height: size.height)
                        }
                    }
                }
                .padding(.leading, TVStyle.edge)
                .fixedSize()
            }
            .clipped()
    }
}

/// A centred message for empty, failed and unavailable states, always with something to focus when it
/// offers an action, such as Try Again or Check Again.
public struct TVStateMessage: View {
    let symbol: String
    let title: String
    let message: String?
    let actionTitle: String?
    let action: (() -> Void)?

    public init(symbol: String, title: String, message: String? = nil,
                actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: 18) {
            Image(systemName: symbol)
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(TVStyle.textTertiary)
                .padding(.bottom, 6)
            Text(title)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.white)
            if let message {
                Text(message)
                    .font(.system(size: 27))
                    .foregroundStyle(TVStyle.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 820)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .tvButtonStyle(TVPillButtonStyle(isPrimary: true))
                    .padding(.top, 18)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
