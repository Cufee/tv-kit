import SwiftUI
import Testing
@testable import TVUIKit

private struct Cell: Identifiable { let id: Int }

@MainActor @Test func gridRowsKeepOrderAndEndWithTheShortRow() {
    let rows = TVFocusGrid<Cell, EmptyView>.rows((0..<13).map(Cell.init), columns: 6)
    #expect(rows.map { $0.items.map(\.id) } == [Array(0..<6), Array(6..<12), [12]])
    #expect(rows.map(\.id) == [0, 6, 12])
    #expect(TVFocusGrid<Cell, EmptyView>.rows([], columns: 6).isEmpty)
}
