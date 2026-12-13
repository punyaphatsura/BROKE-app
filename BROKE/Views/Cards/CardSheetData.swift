//
//  CardSheetData.swift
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

    static func describe(_ rule: CardRule, card: CreditCard, capGroups: [CapGroup] = []) -> String {
        if rule.kind == .info { return rule.note }
        var parts: [String] = []
        if rule.kind == .base { parts.append("ปกติ") } else if rule.kind == .promo { parts.append("โปร") }
        parts.append(rule.merchants.isEmpty ? rule.spendCategory.thaiName : rule.merchants.joined(separator: ", "))
        var reward: String?
        switch rule.reward {
        case .cashbackPercent(let v)?: reward = "เงินคืน \(num(v))%"
        case .pointsPerTHB(let v)?: reward = "x\(num(v)) แต้ม/บาท"
        case .discountPercent(let v)?: reward = "ส่วนลด \(num(v))%"
        case nil: break
        }
        if rule.stacksOnBase { reward = [reward, "เพิ่มจากปกติ"].compactMap { $0 }.joined(separator: " ") }
        if let reward { parts.append(reward) }
        if let id = rule.capGroupId, let cap = capGroups.first(where: { $0.id == id }) {
            parts.append("สูงสุด \(num(cap.rewardCapTHB))฿/รอบ")
        }
        if let min = rule.minSpendPerTxn { parts.append("ขั้นต่ำ \(num(min))฿") }
        if rule.requiresRegistration { parts.append("ต้องลงทะเบียน") }
        if let to = rule.validTo { parts.append("ถึง \(bangkokDayMonth(to))") }
        return parts.joined(separator: " · ")
    }

    static func num(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    private static func bangkokDayMonth(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "Asia/Bangkok")
        f.dateFormat = "d/M"
        return f.string(from: date)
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
