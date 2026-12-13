//
//  PromoLine.swift
//  BROKE
//

import Foundation

/// One promo row as the Cards tab shows it: where, a short condition, and the reward in the bank's terms.
struct PromoLine: Equatable {
    /// "15%" over "เงินคืน", or "3 แต้ม" over "The 1 ทุก 25฿".
    struct Amount: Equatable {
        let value: String
        let per: String
    }

    let place: String
    let condition: String
    let needsRegistration: Bool
    let amount: Amount?

    private static let bangkok: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        return c
    }()

    /// A gift promo on its card's row: what it is, and its minimum against the bill when there is one.
    static func perk(_ rule: CardRule, amount: Double?) -> String {
        let firstNote = rule.note.split(separator: "\n").first
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "^•\\s*", with: "", options: .regularExpression) }
        var text = (rule.fixedTHB == nil ? "ของแถมที่ร้านนี้: " : "ส่วนลดที่ร้านนี้: ") + (rule.title ?? firstNote ?? "")
        if let minimum = rule.minSpendPerTxn, minimum > 0 {
            switch amount {
            case nil: text += " · ขั้นต่ำ \(CardFormat.baht(minimum))"
            case let paid? where paid < minimum: text += " · ขาดอีก \(CardFormat.baht(minimum - paid))"
            default: text += " · ยอดนี้ได้สิทธิ์"
            }
        }
        return text
    }

    static func make(_ rule: CardRule, capGroups: [CapGroup], now: Date) -> PromoLine {
        var pieces: [String] = []
        var noteIsPlace = false
        let place: String
        if !rule.merchants.isEmpty {
            place = rule.merchants.prefix(2).joined(separator: ", ")
            if rule.merchants.count > 2 { pieces.append("และอีก \(rule.merchants.count - 2) ร้าน") }
        } else if rule.spendCategory == .other && rule.kind == .base {
            place = "ร้านอื่นทั้งหมด"
        } else if rule.kind == .info || rule.reward == nil, let title = rule.title {
            place = title
        } else if rule.spendCategory == .other && rule.kind == .info && !rule.note.isEmpty {
            place = rule.note
            noteIsPlace = true
        } else {
            place = rule.spendCategory.thaiName
        }
        if rule.redeemsPoints == true { pieces.append("ต้องแลกคะแนน") }
        if let weekdays = rule.weekdays { pieces.append(days(weekdays)) }
        if rule.stacksOnBase { pieces.append("บวกจากปกติ") }
        if let min = rule.minSpendPerTxn { pieces.append("ขั้นต่ำ \(CardFormat.baht(min))/ครั้ง") }
        if let id = rule.capGroupId, let cap = capGroups.first(where: { $0.id == id }) {
            pieces.append("สูงสุด \(CardFormat.baht(cap.rewardCapTHB))/รอบ")
        }
        if let to = rule.validTo, endsBeforeMonthEnd(to, now: now) {
            let c = bangkok.dateComponents([.day, .month], from: to)
            pieces.append("ถึง \(c.day ?? 0)/\(c.month ?? 0)")
        }
        let condition = pieces.isEmpty && !noteIsPlace
            ? String(rule.note.split(separator: "\n").first ?? "")
            : pieces.joined(separator: " · ")
        return PromoLine(place: place, condition: condition, needsRegistration: rule.requiresRegistration,
                         amount: amount(rule))
    }

    /// "เฉพาะวันศุกร์" for one day; "เฉพาะวัน ส. อา." for several, Monday first.
    static func days(_ weekdays: [Int]) -> String {
        let names = ["อาทิตย์", "จันทร์", "อังคาร", "พุธ", "พฤหัสบดี", "ศุกร์", "เสาร์"]
        let short = ["อา.", "จ.", "อ.", "พ.", "พฤ.", "ศ.", "ส."]
        let valid = weekdays.filter { (1...7).contains($0) }
        if valid.count == 1 { return "เฉพาะวัน" + names[valid[0] - 1] }
        return "เฉพาะวัน " + valid.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { short[$0 - 1] }.joined(separator: " ")
    }

    /// The reward as the bank states it; nil for an info rule with no rate.
    static func amount(_ rule: CardRule) -> Amount? {
        switch rule.reward {
        case .cashbackPercent(let v)?:
            return Amount(value: "\(CardFormat.num(v))%", per: "เงินคืน")
        case .pointsPerTHB(let v)?:
            let p = points(v)
            return Amount(value: p.value, per: [rule.pointsProgram, p.per].compactMap { $0 }.joined(separator: " "))
        case .discountPercent(let v)?:
            return Amount(value: "\(CardFormat.num(v))%", per: "ส่วนลด")
        case nil:
            return rule.fixedTHB.map { Amount(value: CardFormat.baht($0), per: "ส่วนลด") }
        }
    }

    /// A points-per-baht rate as "N แต้ม" "ทุก M฿", using the first common step that gives whole points.
    static func points(_ rate: Double) -> Amount {
        for step in [1.0, 5, 10, 15, 20, 25, 30, 40, 50, 100, 200] {
            let n = rate * step
            if n >= 0.99, abs(n - n.rounded()) <= 0.01 {
                return Amount(value: "\(CardFormat.num(n.rounded())) แต้ม", per: "ทุก \(CardFormat.num(step))฿")
            }
        }
        return Amount(value: "\(CardFormat.num(rate * 100)) แต้ม", per: "ทุก 100฿")
    }

    /// "สะสมแต้ม UOB · ตัดรอบวันที่ 25" from the card's everyday base rule and statement day.
    static func cardSubline(card: CreditCard, base: CardRule?) -> String? {
        var parts: [String] = []
        switch base?.reward {
        case .cashbackPercent?: parts.append("เงินคืน")
        case .discountPercent?: parts.append("ส่วนลด")
        case .pointsPerTHB?: parts.append(["สะสมแต้ม", base?.pointsProgram].compactMap { $0 }.joined(separator: " "))
        case nil: break
        }
        if let day = card.statementDay { parts.append("ตัดรอบวันที่ \(day)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func endsBeforeMonthEnd(_ date: Date, now: Date) -> Bool {
        guard let month = bangkok.dateInterval(of: .month, for: now),
              let lastDay = bangkok.date(byAdding: .day, value: -1, to: month.end) else { return false }
        return bangkok.startOfDay(for: date) < bangkok.startOfDay(for: lastDay)
    }
}
