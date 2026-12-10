import Foundation
import Testing
@testable import BROKE

struct StickyHeaderTests {
    private let nov1 = UUID(), nov2 = UUID(), octStale = UUID()

    /// Rows from a month you left keep their old positions; the header must never pick one (it has no totals: ฿0).
    @Test func ignoresRowsFromAnotherMonth() {
        let positions: [UUID: CGFloat] = [nov1: 300, nov2: 600, octStale: 120]
        let row = HomeView.stickyRow(positions: positions, barBottom: 50, inMonth: [nov1, nov2])
        #expect(row == nov1)
    }

    @Test func picksFirstRowBelowTheHeader() {
        let positions: [UUID: CGFloat] = [nov1: 100, nov2: 400]
        #expect(HomeView.stickyRow(positions: positions, barBottom: 200, inMonth: [nov1, nov2]) == nov2)
    }

    /// A row just below the bar still counts: the totals change only once its top edge reaches the bar.
    @Test func keepsARowUntilItReachesTheBar() {
        let positions: [UUID: CGFloat] = [nov1: 230, nov2: 500]
        #expect(HomeView.stickyRow(positions: positions, barBottom: 200, inMonth: [nov1, nov2]) == nov1)
        #expect(HomeView.stickyRow(positions: positions, barBottom: 231, inMonth: [nov1, nov2]) == nov2)
    }

    @Test func pastTheLastRowKeepsTheLastRow() {
        let positions: [UUID: CGFloat] = [nov1: 100, nov2: 400]
        #expect(HomeView.stickyRow(positions: positions, barBottom: 900, inMonth: [nov1, nov2]) == nov2)
    }

    @Test func onlyStaleRowsPicksNothing() {
        #expect(HomeView.stickyRow(positions: [octStale: 120], barBottom: 50, inMonth: [nov1]) == nil)
    }
}
