//
//  PendingReimbursementsCard.swift
//  BROKE
//

import SwiftUI

/// Home card listing reimbursable / lent money (whole transactions or single sub-items) not yet paid back, across all months.
struct PendingReimbursementsCard: View {
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var feedback: FeedbackCenter
    /// Remembered across launches so a long list stays folded once the user folds it.
    @AppStorage("pendingRepaymentsExpanded") private var isExpanded = true

    private var pending: [Transaction.PendingRepayment] {
        transactionStore.getAllTransactions().flatMap(\.pendingRepayments).sorted { $0.date < $1.date }
    }

    var body: some View {
        let items = pending
        let total = items.reduce(0) { $0 + $1.amount }
        if !items.isEmpty {
            BezelShell {
                VStack(spacing: 0) {
                    Button {
                        withMotion { isExpanded.toggle() }
                    } label: {
                        HStack {
                            Eyebrow("รอเงินคืน \(items.count) รายการ", tone: .warn)
                            Spacer()
                            Text(total.baht)
                                .font(.jakarta(16, .bold))
                                .monospacedDigit()
                                .foregroundStyle(theme.ink)
                                .rollingNumber(total)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(theme.muted)
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                    .padding(.bottom, isExpanded ? 4 : 0)

                    if isExpanded {
                        ForEach(items) { item in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.jakarta(14, .medium))
                                        .foregroundStyle(theme.ink)
                                        .lineLimit(1)
                                    Text("\(item.kind.label), \(item.date.formatted(.dateTime.day().month(.abbreviated)))")
                                        .font(.jakarta(12))
                                        .foregroundStyle(theme.muted)
                                }
                                Spacer()
                                Text(item.amount.baht)
                                    .font(.jakarta(14, .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.ink)
                                Button {
                                    withMotion { transactionStore.updateTransaction(item.transaction.settling(item.id)) }
                                    feedback.react(.paidBack(item.amount), character: theme.character)
                                } label: {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(theme.accentText)
                                        .frame(width: 44, height: 44)
                                        .background(Circle().fill(theme.pillBg))
                                }
                                .buttonStyle(PressableStyle())
                                .accessibilityLabel("ได้เงินคืนแล้ว: \(item.title)")
                            }
                            .padding(.vertical, 6)
                            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                            .liftTransition()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, isExpanded ? 14 : 4)
                .padding(.bottom, isExpanded ? 6 : 4)
                .bezelCore()
            }
            .liftTransition()
        }
    }
}
