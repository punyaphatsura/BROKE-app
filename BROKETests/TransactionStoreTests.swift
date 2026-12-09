import Combine
import Foundation
import Testing
@testable import BROKE

struct TransactionStoreTests {
    /// Home re-shows its month every time the tab appears. A write that changes nothing must not publish:
    /// each publish makes every screen watching the store re-render, and Insights rebuilds its charts.
    @Test func showingTheSameMonthAgainDoesNotPublish() {
        let store = TransactionStore()
        let now = Date()
        let month = Calendar.current.component(.month, from: now)
        let year = Calendar.current.component(.year, from: now)
        store.showMonth(month, year: year)

        var publishes = 0
        let subscription = store.$transactions.dropFirst().sink { _ in publishes += 1 }
        store.showMonth(month, year: year)
        subscription.cancel()

        #expect(publishes == 0)
    }
}
