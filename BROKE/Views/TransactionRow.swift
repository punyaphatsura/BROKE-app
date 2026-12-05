//
//  TransactionRow.swift
//  BROKE
//

import SwiftUI

struct TransactionRow: View {
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var feedback: FeedbackCenter
    let transaction: Transaction
    let namespace: Namespace.ID
    @State private var showingEditSheet = false

    private var title: String {
        if !transaction.description.isEmpty { return transaction.description }
        return categoryName
    }

    private var categoryName: String {
        switch transaction.type {
        case .expense: return transaction.categoryId?.displayName ?? ""
        case .income: return transaction.incomeCategoryId?.displayName ?? ""
        case .transfer: return "Transfer"
        }
    }

    private var detail: String {
        if let subs = transaction.subTransactions, !subs.isEmpty {
            return subs.map { $0.categoryId.displayName }.joined(separator: ", ")
        }
        return categoryName
    }

    private var signedAmount: Double {
        switch transaction.type {
        case .income: return transaction.amount
        case .expense: return -transaction.amount
        case .transfer: return 0
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            categoryControl

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.jakarta(15, .medium))
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let bank = transaction.bank, bank != .unknown {
                        Text(bank.rawValue)
                            .font(.jakarta(10, .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .foregroundStyle(theme.accentText)
                            .background(Capsule().fill(theme.pillBg))
                    }
                    Text(detail)
                        .font(.jakarta(12))
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Text(transaction.type == .transfer ? transaction.amount.baht : signedAmount.signedBaht)
                .font(.jakarta(15, .bold))
                .monospacedDigit()
                .foregroundStyle(transaction.type == .income ? theme.income : theme.ink)
                .rollingNumber(transaction.amount)
        }
        .padding(.vertical, 11)
        .background(theme.core)
        .contentShape(Rectangle())
        .matchedTransitionSource(id: transaction.id, in: namespace)
        .onTapGesture { showingEditSheet = true }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 23, style: .continuous))
        .contextMenu {
            Button { showingEditSheet = true } label: { Label("Edit", systemImage: "pencil") }
            Button(role: .destructive) {
                withMotion { transactionStore.deleteTransactionById(transaction.id) }
                feedback.react(.deleted, character: theme.character)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .smoothSheet(isPresented: $showingEditSheet, source: transaction.id, in: namespace) {
            AddTransactionView(transactionToEdit: transaction)
        }
    }

    @ViewBuilder private var categoryControl: some View {
        switch transaction.type {
        case .expense:
            if let category = transaction.categoryId {
                Menu {
                    ForEach(ExpenseCategory.allCases) { cat in
                        Button {
                            var updated = transaction
                            updated.categoryId = cat
                            withMotion(Motion.snappy) { transactionStore.updateTransaction(updated) }
                        } label: {
                            Label(cat.displayName, systemImage: cat.icon)
                        }
                    }
                } label: {
                    CategoryIcon(systemImage: category.icon, hex: category.hex)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Category: \(category.displayName). Change category")
            }
        case .income:
            if let category = transaction.incomeCategoryId {
                Menu {
                    ForEach(IncomeCategory.allCases) { cat in
                        Button {
                            var updated = transaction
                            updated.incomeCategoryId = cat
                            withMotion(Motion.snappy) { transactionStore.updateTransaction(updated) }
                        } label: {
                            Label(cat.displayName, systemImage: cat.icon)
                        }
                    }
                } label: {
                    CategoryIcon(systemImage: category.icon, hex: category.hex)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Category: \(category.displayName). Change category")
            }
        case .transfer:
            ZStack {
                Circle().fill(theme.pillBg)
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.accentText)
            }
            .frame(width: 38, height: 38)
            .frame(width: 44, height: 44)
        }
    }
}
