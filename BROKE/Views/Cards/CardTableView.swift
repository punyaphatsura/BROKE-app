//
//  CardTableView.swift
//  BROKE
//

import SwiftUI

enum CardFormat {
    static func baht(_ v: Double) -> String { "\(v.formatted(.number.precision(.fractionLength(0...2))))฿" }
    static func rate(_ v: Double) -> String { "\(v.formatted(.number.precision(.fractionLength(0...2))))%" }
    static func dayMonth(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.day, .month], from: d)
        return "\(c.day ?? 0)/\(c.month ?? 0)"
    }
}

/// Reward math for one body evaluation. Active cards only.
struct CardSheetData {
    struct Row: Identifiable {
        let rec: CardRewards.CategoryRecommendation
        let top: CardRewards.CardOption
        var id: String { rec.id }
        var title: String {
            rec.merchants.isEmpty ? rec.spendCategory.thaiName : rec.merchants.joined(separator: ", ")
        }
    }

    let cards: [CreditCard]
    let rows: [Row]
    let info: [CardRule]
    let spends: [CardRewards.CardSpendItem]
    let usage: CardRewards.CapUsage
    let now: Date

    init(cardStore: CardStore, transactions: [Transaction], now: Date) {
        self.now = now
        cards = cardStore.cards.filter(\.isActive)
        let activeIds = Set(cards.map(\.id))
        let rules = cardStore.rules.filter { activeIds.contains($0.cardId) }
        spends = CardRewards.spends(from: transactions)
        usage = CardRewards.usage(cards: cards, rules: rules, capGroups: cardStore.capGroups, spends: spends, now: now)
        rows = CardRewards.rank(cards: cards, rules: rules, capGroups: cardStore.capGroups, usage: usage, date: now)
            .compactMap { rec in rec.options.first.map { Row(rec: rec, top: $0) } }
        info = CardRewards.infoRules(rules, date: now)
    }

    var asOfText: String {
        usage.asOf.map { "นับยอดถึง \(CardFormat.dayMonth($0))" } ?? "ยังไม่มีข้อมูลรอบนี้"
    }
}

/// Full table of every category / merchant promo, with cap math per row.
struct CardTableView: View {
    @EnvironmentObject var cardStore: CardStore
    @EnvironmentObject var transactionStore: TransactionStore
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @State private var expanded: String?
    @State private var showReview = false

    var body: some View {
        let sheet = CardSheetData(cardStore: cardStore, transactions: transactionStore.getAllTransactions(), now: Date())
        let pending = cardStore.rules.filter { rule in
            rule.status == .pendingReview && sheet.cards.contains { $0.id == rule.cardId }
        }.count
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        Text(sheet.asOfText).font(.jakarta(12)).foregroundStyle(theme.muted)
                        Spacer()
                        if pending > 0 { Eyebrow("รอตรวจ \(pending)", tone: .warn) }
                        Button("อัปเดตโปร") { showReview = true }
                            .font(.jakarta(13, .semibold))
                    }
                    BezelShell {
                        VStack(spacing: 0) {
                            ForEach(sheet.rows) { row in tableRow(row, sheet) }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .bezelCore()
                    }
                    if !sheet.info.isEmpty { infoSection(sheet) }
                }
                .padding(16)
            }
            .background(theme.bg.ignoresSafeArea())
            .navigationTitle("เลือกบัตร")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("เสร็จ") { dismiss() } } }
        }
        .sheet(isPresented: $showReview) { PromoReviewView() }
    }

    private func tableRow(_ row: CardSheetData.Row, _ sheet: CardSheetData) -> some View {
        let rec = row.rec
        let isOpen = expanded == row.id
        return VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation { expanded = isOpen ? nil : row.id } } label: {
                HStack(spacing: 10) {
                    Image(systemName: rec.spendCategory.icon).frame(width: 24).foregroundStyle(theme.accentText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(.jakarta(14, .medium)).foregroundStyle(theme.ink)
                        Text(row.top.card.shortName).font(.jakarta(12)).foregroundStyle(theme.muted)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(CardFormat.rate(row.top.ratePercent))
                            .font(.jakarta(16, .bold)).monospacedDigit().foregroundStyle(theme.ink)
                        if let left = row.top.capLeftTHB {
                            Text("เหลือไม่เกิน \(CardFormat.baht(left))").font(.jakarta(11)).foregroundStyle(theme.muted)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            if row.top.rule.requiresRegistration { Eyebrow("ต้องลงทะเบียน", tone: .warn) }
            if rec.options.count > 1 {
                let next = rec.options[1]
                Text("รองลงมา: \(next.card.shortName) \(CardFormat.rate(next.ratePercent))")
                    .font(.jakarta(12)).foregroundStyle(theme.muted)
            }
            if let lower = rec.lowerTier, let min = rec.minSpendForTop {
                Text("ต่ำกว่า \(CardFormat.baht(min)) → \(lower.card.shortName) · \(CardFormat.baht(min)) ขึ้นไป → \(row.top.card.shortName)")
                    .font(.jakarta(12)).foregroundStyle(theme.muted)
            }
            if isOpen { capMath(row, sheet) }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private func capMath(_ row: CardSheetData.Row, _ sheet: CardSheetData) -> some View {
        let card = row.top.card
        let period = CardRewards.capPeriod(for: card, containing: sheet.now)
        let counted = sheet.spends.filter { $0.cardId == card.id && $0.date >= period.start && $0.date < period.end }
            .sorted { $0.date < $1.date }
        let total = counted.reduce(0) { $0 + $1.amount }
        let lastDay = Calendar.current.date(byAdding: .day, value: -1, to: period.end) ?? period.end
        return VStack(alignment: .leading, spacing: 3) {
            Text("รอบ \(CardFormat.dayMonth(period.start)) - \(CardFormat.dayMonth(lastDay))")
            Text("ยอดที่นับในรอบ \(CardFormat.baht(total))")
            Text(sheet.asOfText)
            ForEach(Array(counted.enumerated()), id: \.offset) { _, item in
                Text("\(item.merchant.isEmpty ? "-" : item.merchant) · \(CardFormat.baht(item.amount)) · \(CardFormat.dayMonth(item.date))")
            }
        }
        .font(.jakarta(11))
        .foregroundStyle(theme.muted)
        .padding(.top, 4)
    }

    private func infoSection(_ sheet: CardSheetData) -> some View {
        BezelShell {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow("โปรอื่นๆ")
                ForEach(sheet.info) { rule in
                    let name = sheet.cards.first { $0.id == rule.cardId }?.shortName ?? ""
                    Text("\(name): \(rule.note)").font(.jakarta(13)).foregroundStyle(theme.ink)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bezelCore()
        }
    }
}
