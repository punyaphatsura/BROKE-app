//
//  File.swift
//  BROKE
//
//  Created by Punyaphat Surakiatkamjorn on 20/4/2568 BE.
//

import Foundation
import Combine

class TransactionStore: ObservableObject {
    @Published var transactions: [Transaction] = []
    private var allTransactions: [Transaction] = []
    
    private let saveKey = "transactions"
    /// True when this install already had a saved ledger at startup (skips the welcome screen).
    let hadDataAtLaunch: Bool

    init() {
        self.hadDataAtLaunch = UserDefaults.standard.data(forKey: saveKey) != nil
        self.allTransactions = []
        self.allTransactions = loadTransactions()

        // One-time: Spotify was filed under other categories before .subscription existed.
        let spotifyMigrationKey = "didMoveSpotifyToSubscription"
        if !UserDefaults.standard.bool(forKey: spotifyMigrationKey) {
            UserDefaults.standard.set(true, forKey: spotifyMigrationKey)
            allTransactions = Self.movingSpotifyToSubscription(allTransactions)
            saveTransactions()
        }
        
        let now = Date()
        let calendar = Calendar.current
        let currentMonth = calendar.component(.month, from: now)
        let currentYear = calendar.component(.year, from: now)
        
        transactions = getTransactions(byMonth: currentMonth, year: currentYear)
    }
    
    /// Re-files expenses (and sub-transactions) mentioning Spotify under `.subscription`.
    static func movingSpotifyToSubscription(_ transactions: [Transaction]) -> [Transaction] {
        func isSpotify(_ text: String?) -> Bool { text?.lowercased().contains("spotify") ?? false }
        return transactions.map { original in
            guard original.type == .expense else { return original }
            var tx = original
            if isSpotify(tx.description) || isSpotify(tx.receiver) { tx.categoryId = .subscription }
            tx.subTransactions = tx.subTransactions?.map { sub in
                var sub = sub
                if isSpotify(sub.note) { sub.categoryId = .subscription }
                return sub
            }
            return tx
        }
    }

    /// Category of the newest expense to this receiver across all months (nil when none).
    func category(forReceiver receiver: String) -> ExpenseCategory? {
        Self.category(forReceiver: receiver, in: allTransactions)
    }

    /// Among past expenses to the same receiver (case/space-insensitive), the category holding at least
    /// half of them; an exact 50/50 tie goes to the newer one. `.others` when history exists but no
    /// category reaches half, nil when there is no history. Past `.others` entries are not counted:
    /// they are the unedited fallback, not a choice.
    static func category(forReceiver receiver: String, in transactions: [Transaction]) -> ExpenseCategory? {
        func key(_ name: String?) -> String? {
            let k = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return k.isEmpty || k == "-" ? nil : k
        }
        guard let target = key(receiver) else { return nil }
        let history = transactions
            .filter { $0.type == .expense && $0.categoryId != nil && $0.categoryId != .others && key($0.receiver) == target }
            .sorted { $0.date > $1.date }
        guard !history.isEmpty else { return nil }
        var counts: [ExpenseCategory: Int] = [:]
        for tx in history { counts[tx.categoryId!, default: 0] += 1 }
        // Newest first, so on a tie the first match is the newer category.
        return history.lazy.compactMap(\.categoryId).first { counts[$0]! * 2 >= history.count } ?? .others
    }

    func addTransaction(_ transaction: Transaction) {
        allTransactions.append(transaction)
        
        // Also add to current view (transactions) and sort
        transactions.append(transaction)
        transactions.sort { $0.date > $1.date }
        
        saveTransactions()
    }

    /// Same as calling addTransaction for each item, but persists once.
    func addTransactions(_ newTransactions: [Transaction]) {
        guard !newTransactions.isEmpty else { return }
        allTransactions.append(contentsOf: newTransactions)
        transactions.append(contentsOf: newTransactions)
        transactions.sort { $0.date > $1.date }
        saveTransactions()
    }

    func updateTransaction(_ transaction: Transaction) {
        if let index = allTransactions.firstIndex(where: { $0.id == transaction.id }) {
            allTransactions[index] = transaction
        }
        
        if let index = transactions.firstIndex(where: { $0.id == transaction.id }) {
            transactions[index] = transaction
            transactions.sort { $0.date > $1.date }
        }
        
        saveTransactions()
    }
    
    func deleteTransaction(at offsets: IndexSet) {
        let itemsToDelete = offsets.map { transactions[$0] }
        let idsToDelete = itemsToDelete.map { $0.id }
        
        transactions.remove(atOffsets: offsets)
        allTransactions.removeAll { idsToDelete.contains($0.id) }
        
        saveTransactions()
    }
    
    func deleteTransactionById(_ id: UUID) {
        transactions.removeAll { $0.id == id }
        allTransactions.removeAll { $0.id == id }
        saveTransactions()
    }
    
    func clearAllTransactions() {
        transactions.removeAll()
        allTransactions.removeAll()
        saveTransactions()
    }
    
    func loadTransactions() -> [Transaction] {
        guard let data = UserDefaults.standard.data(forKey: saveKey) else { return [] }
        
        do {
            let data = try JSONDecoder().decode([Transaction].self, from: data)
            return data
        } catch {
            return []
        }
    }
    
    func getTransactions(byMonth month: Int, year: Int) -> [Transaction] {
        let calendar = Calendar.current
        return allTransactions.filter { transaction in
            let components = calendar.dateComponents([.month, .year], from: transaction.date)
            return components.month == month && components.year == year
        }.sorted { $0.date > $1.date }
    }

    /// Puts one month's transactions in `transactions`. Skips the write when nothing changed: every write
    /// re-renders all screens watching the store, and Insights rebuilds its charts on each one.
    func showMonth(_ month: Int, year: Int) {
        let monthTransactions = getTransactions(byMonth: month, year: year)
        if monthTransactions != transactions { transactions = monthTransactions }
    }

    func getAllTransactions() -> [Transaction] {
        return allTransactions
    }
    
    func saveTransactions() {
        // Views reading getAllTransactions() (e.g. pending reimbursements) must refresh even when
        // the edited transaction is outside the current month's `transactions`.
        objectWillChange.send()
        ReimbursementReminder.sync(with: allTransactions)
        do {
            let data = try JSONEncoder().encode(allTransactions)
            UserDefaults.standard.set(data, forKey: saveKey)
        } catch {
        }
    }
    
    func totalIncome() -> Double {
        transactions.filter { $0.type == .income }.reduce(0) { $0 + $1.amount }
    }
    
    func totalExpense() -> Double {
        transactions.reduce(0) { $0 + $1.ownExpenseAmount }
    }
    
    func balance() -> Double {
        totalIncome() - totalExpense()
    }
}
