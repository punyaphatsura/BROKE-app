//
//  PendingReimbursementsCard.swift
//  BROKE
//

import SwiftUI

/// Home card listing reimbursable / lent expenses that haven't been paid back yet, across all months.
struct PendingReimbursementsCard: View {
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var feedback: FeedbackCenter

    private var pending: [Transaction] {
        transactionStore.getAllTransactions().filter(\.isAwaitingRepayment).sorted { $0.date < $1.date }
    }

    var body: some View {
        let items = pending
        let total = items.reduce(0) { $0 + $1.amount }
        if !items.isEmpty {
            BezelShell {
                VStack(spacing: 0) {
                    HStack {
                        Eyebrow("รอเงินคืน \(items.count) รายการ", tone: .warn)
                        Spacer()
                        Text(total.baht)
                            .font(.jakarta(16, .bold))
                            .monospacedDigit()
                            .foregroundStyle(theme.ink)
                            .rollingNumber(total)
                    }
                    .padding(.bottom, 4)

                    ForEach(items) { tx in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tx.description)
                                    .font(.jakarta(14, .medium))
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(1)
                                Text("\(tx.reimbursement?.label ?? ""), \(tx.date.formatted(.dateTime.day().month(.abbreviated)))")
                                    .font(.jakarta(12))
                                    .foregroundStyle(theme.muted)
                            }
                            Spacer()
                            Text(tx.amount.baht)
                                .font(.jakarta(14, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(theme.ink)
                            Button {
                                var settled = tx
                                settled.isReimbursed = true
                                withMotion { transactionStore.updateTransaction(settled) }
                                feedback.react(.paidBack(tx.amount), character: theme.character)
                            } label: {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(theme.accentText)
                                    .frame(width: 44, height: 44)
                                    .background(Circle().fill(theme.pillBg))
                            }
                            .buttonStyle(PressableStyle())
                            .accessibilityLabel("ได้เงินคืนแล้ว: \(tx.description)")
                        }
                        .padding(.vertical, 6)
                        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                        .liftTransition()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 6)
                .bezelCore()
            }
            .liftTransition()
        }
    }
}
