//
//  CardCheatSheetCard.swift
//  BROKE
//

import SwiftUI

/// Home card: which credit card to use per spend category this month.
struct CardCheatSheetCard: View {
    let isCurrentMonth: Bool
    let onOpen: () -> Void
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        let now = Date()
        let activeIds = Set(cardStore.cards.filter(\.isActive).map(\.id))
        let hasApproved = cardStore.approvedRules.contains { activeIds.contains($0.cardId) }
        if isCurrentMonth && hasApproved {
            let sheet = CardSheetData(cardStore: cardStore, transactions: transactionStore.getAllTransactions(), now: now)
            Button(action: onOpen) {
                BezelShell {
                    VStack(spacing: 0) {
                        ForEach(Array(sheet.rows.prefix(3))) { row in recommendationRow(row) }
                        footer(sheet)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .bezelCore()
                }
            }
            .buttonStyle(PressableStyle())
        }
    }

    private func recommendationRow(_ row: CardSheetData.Row) -> some View {
        HStack(spacing: 10) {
            Image(systemName: row.rec.spendCategory.icon)
                .frame(width: 24)
                .foregroundStyle(theme.accentText)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.jakarta(14, .medium)).foregroundStyle(theme.ink).lineLimit(1)
                Text(row.top.card.shortName).font(.jakarta(12)).foregroundStyle(theme.muted).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(CardFormat.rate(row.top.ratePercent))
                    .font(.jakarta(16, .bold)).monospacedDigit().foregroundStyle(theme.ink)
                if let left = row.top.capLeftTHB {
                    Text("เหลือไม่เกิน \(CardFormat.baht(left))")
                        .font(.jakarta(11)).foregroundStyle(theme.muted)
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func footer(_ sheet: CardSheetData) -> some View {
        HStack {
            Text(sheet.asOfText).font(.jakarta(11)).foregroundStyle(theme.muted)
        }
        .padding(.top, 6)
    }
}
