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

struct ReceiverCategoryTests {
    private func expense(_ receiver: String?, _ category: ExpenseCategory, daysAgo: Int) -> Transaction {
        Transaction(amount: 100, description: "x", date: Date().addingTimeInterval(Double(-daysAgo) * 86_400),
                    receiver: receiver, type: .expense, source: .scan, categoryId: category)
    }

    @Test func usesTheCategoryHoldingAtLeastHalfOfTheReceiversHistory() {
        let history = [
            expense("Somchai Shop", .food, daysAgo: 10),
            expense("  somchai shop ", .food, daysAgo: 5),
            expense("Somchai Shop", .shopping, daysAgo: 2),
            expense("Other Person", .travel, daysAgo: 1),
        ]
        #expect(TransactionStore.category(forReceiver: "SOMCHAI SHOP", in: history) == .food)
    }

    @Test func fallsBackToOthersWhenNoCategoryReachesHalf() {
        let history = [
            expense("Cafe", .food, daysAgo: 3),
            expense("Cafe", .shopping, daysAgo: 2),
            expense("Cafe", .health, daysAgo: 1),
        ]
        #expect(TransactionStore.category(forReceiver: "Cafe", in: history) == .others)
    }

    @Test func anExactHalfTieGoesToTheNewer() {
        let history = [
            expense("Cafe", .food, daysAgo: 3),
            expense("Cafe", .shopping, daysAgo: 1),
        ]
        #expect(TransactionStore.category(forReceiver: "Cafe", in: history) == .shopping)
    }

    @Test func ignoresOthersUnknownAndPlaceholderReceivers() {
        let history = [
            expense("Cafe", .food, daysAgo: 5),
            expense("Cafe", .others, daysAgo: 1),
            expense("-", .health, daysAgo: 1),
        ]
        #expect(TransactionStore.category(forReceiver: "Cafe", in: history) == .food)
        #expect(TransactionStore.category(forReceiver: "Nobody", in: history) == nil)
        #expect(TransactionStore.category(forReceiver: "-", in: history) == nil)
        #expect(TransactionStore.category(forReceiver: "", in: history) == nil)
    }
}
