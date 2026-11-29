//
//  PendingReimbursementsCard.swift
//  BROKE
//

import SwiftUI

/// Home card listing reimbursable / lent expenses that haven't been paid back yet, across all months.
struct PendingReimbursementsCard: View {
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var theme: ThemeManager

    private var pending: [Transaction] {
        transactionStore.getAllTransactions().filter(\.isAwaitingRepayment).sorted { $0.date < $1.date }
    }

    var body: some View {
        let items = pending
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("รอเงินคืน \(items.count) รายการ", systemImage: "bell.badge.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(theme.textPrimary)
                    Spacer()
                    Text("฿" + items.reduce(0) { $0 + $1.amount }.formattedCurrency)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(theme.accent)
                }

                ForEach(items) { tx in
                    HStack(spacing: 12) {
                        Image(systemName: tx.reimbursement?.icon ?? "circle")
                            .foregroundColor(theme.textSecondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tx.description)
                                .font(.system(size: 14))
                                .foregroundColor(theme.textPrimary)
                                .lineLimit(1)
                            Text("\(tx.reimbursement?.label ?? "") · \(tx.date.formatted(date: .abbreviated, time: .omitted))")
                                .font(.system(size: 12))
                                .foregroundColor(theme.textSecondary)
                        }
                        Spacer()
                        Text("฿" + tx.amount.formattedCurrency)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundColor(theme.textPrimary)
                        Button {
                            var settled = tx
                            settled.isReimbursed = true
                            withAnimation { transactionStore.updateTransaction(settled) }
                        } label: {
                            Image(systemName: "circle")
                                .font(.system(size: 22))
                                .foregroundColor(theme.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("ได้เงินคืนแล้ว: \(tx.description)")
                    }
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 22)
                    .fill(theme.cardBackground)
                    .shadow(color: theme.textPrimary.opacity(0.05), radius: 8, x: 0, y: 2)
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
    }
}
