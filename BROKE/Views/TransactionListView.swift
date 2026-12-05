//
//  TransactionListView.swift
//  BROKE
//

import SwiftUI

struct TransactionListView: View {
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var theme: ThemeManager
    @State private var showingAddTransaction = false
    @State private var filterType: TransactionType? = nil
    @Namespace private var ns
    var customTransactions: [Transaction]?

    var filteredTransactions: [Transaction] {
        let base = customTransactions ?? transactionStore.transactions
        guard let filterType else { return base }
        return base.filter { $0.type == filterType }
    }

    var groupedTransactions: [(key: Date, value: [Transaction])] {
        let grouped = Dictionary(grouping: filteredTransactions) { transaction in
            Calendar.current.startOfDay(for: transaction.date)
        }
        return grouped.sorted { $0.key > $1.key }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let txns = customTransactions {
                    summary(txns)
                }
                PillSegmented(selection: $filterType, options: [(nil, "All"), (.income, "Income"), (.expense, "Expense")])

                LazyVStack(spacing: 14) {
                    if groupedTransactions.isEmpty {
                        BezelCard(padding: 24, textured: true) {
                            VStack(spacing: 6) {
                                Text(Voice.emptyFilter(theme.character, filter: filterType).title)
                                    .font(.jakarta(15, .bold))
                                    .foregroundStyle(theme.ink)
                                Text(Voice.emptyFilter(theme.character, filter: filterType).body)
                                    .font(.jakarta(13))
                                    .foregroundStyle(theme.muted)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .liftTransition()
                    }
                    ForEach(groupedTransactions, id: \.key) { section in
                        DaySection(date: section.key, transactions: section.value, namespace: ns)
                            .liftTransition()
                    }
                }
                .motion(Motion.spring, value: filterType)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
        .background(theme.bg.ignoresSafeArea())
        .toolbar {
            if customTransactions == nil {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showingAddTransaction = true }) {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add transaction")
                    .matchedTransitionSource(id: "add", in: ns)
                }
            }
        }
        .smoothSheet(isPresented: $showingAddTransaction, source: "add", in: ns) {
            AddTransactionView()
        }
    }

    private func summary(_ txns: [Transaction]) -> some View {
        let totalExpense = txns.filter { $0.isOwnExpense }.reduce(0) { $0 + $1.amount }
        let totalIncome = txns.filter { $0.type == .income }.reduce(0) { $0 + $1.amount }
        return BezelShell {
            VStack(spacing: 5) {
                Eyebrow("\(txns.count) transactions")
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .bezelCore()
                HStack(spacing: 5) {
                    tile("Income", totalIncome, color: theme.income)
                    tile("Expense", totalExpense, color: theme.ink)
                }
            }
        }
    }

    private func tile(_ label: String, _ value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.jakarta(12)).foregroundStyle(theme.muted)
            Text(value.baht)
                .font(.jakarta(20, .bold))
                .monospacedDigit()
                .foregroundStyle(color)
                .rollingNumber(value)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bezelCore(fill: theme.core2)
    }
}
