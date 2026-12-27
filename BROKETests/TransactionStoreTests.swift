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

    private func many(_ n: Int, _ receiver: String, _ category: ExpenseCategory) -> [Transaction] {
        (0..<n).map { expense(receiver, category, daysAgo: $0 + 1) }
    }

    @Test func aClearFavouriteWinsEvenUnderHalf() {
        let shop = "Somchai Shop"
        let rest = ExpenseCategory.allCases.filter { ![.food, .transport, .shopping, .bills, .others].contains($0) }
        let history = many(40, shop, .food) + many(5, "  somchai shop ", .transport) + many(3, shop, .shopping)
            + many(2, shop, .bills) + rest.flatMap { many(5, shop, $0) } + many(9, "Other Person", .travel)
        // Food is under half of this receiver's history, yet 8x the runner-up.
        #expect(40 * 2 < 50 + rest.count * 5)
        #expect(TransactionStore.category(forReceiver: "SOMCHAI SHOP", in: history) == .food)
    }

    @Test func aCloseSplitFallsBackToOthers() {
        let history = many(6, "Cafe", .food) + many(4, "Cafe", .shopping)
        #expect(TransactionStore.category(forReceiver: "Cafe", in: history) == .others)
    }

    @Test func aTieFallsBackToOthers() {
        let history = many(1, "Cafe", .food) + many(1, "Cafe", .shopping)
        #expect(TransactionStore.category(forReceiver: "Cafe", in: history) == .others)
    }

    @Test func exactlyTwiceTheRunnerUpWins() {
        let history = many(4, "Cafe", .food) + many(2, "Cafe", .shopping)
        #expect(TransactionStore.category(forReceiver: "Cafe", in: history) == .food)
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
