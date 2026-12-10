//
//  CardRewards.swift
//  BROKE
//

import Foundation

/// Reward math for the card picker: cap periods, card spends, which rules pay out, and cap usage.
enum CardRewards {

    struct CardSpendItem: Equatable {
        let cardId: UUID
        let amount: Double
        let spendCategory: SpendCategory
        let merchant: String
        let date: Date
    }

    struct CapUsage: Equatable {
        /// Reward earned so far this period, per capped group. Groups without a `CapGroup` are not tracked.
        var earned: [String: Double]
        /// Latest date of any card spend; the UI shows usage as "นับถึง" this date.
        var asOf: Date?
    }

    /// A group is used up once it is within half a satang of its cap, so floating sums
    /// (e.g. 100 × 0.1 = 9.99999999999998) still count. A cap ≤ 0.005 is exhausted from the start.
    static func isExhausted(earned: Double, cap: Double) -> Bool { earned >= cap - 0.005 }

    /// Every sub-transaction paid with a card. Date: `sub.date ?? parent.date`.
    /// Category: `sub.spendCategory ?? .defaultFor(sub.categoryId)`. Merchant: `sub.note`.
    static func spends(from transactions: [Transaction]) -> [CardSpendItem] {
        transactions.flatMap { t in
            (t.subTransactions ?? []).compactMap { sub in
                guard let cardId = sub.cardId else { return nil }
                return CardSpendItem(cardId: cardId, amount: sub.amount,
                                     spendCategory: sub.spendCategory ?? .defaultFor(sub.categoryId),
                                     merchant: sub.note, date: sub.date ?? t.date)
            }
        }
    }

    /// The cap period containing `date`, as start..<end.
    /// No `statementDay`: the calendar month. With `statementDay = d`: from the cycle day of the month on or
    /// before `date` to the cycle day of the following month. The cycle day of a month is `d` clamped to
    /// 1...(that month's length), so d = 31 gives Feb 28/29 and Mar 31.
    static func capPeriod(for card: CreditCard, containing date: Date, calendar: Calendar = .current) -> DateInterval {
        guard let statementDay = card.statementDay else {
            return calendar.dateInterval(of: .month, for: date)!
        }
        let thisMonth = calendar.dateInterval(of: .month, for: date)!.start
        func cycleDay(monthsFromThis offset: Int) -> Date {
            let month = calendar.date(byAdding: .month, value: offset, to: thisMonth)!
            let length = calendar.range(of: .day, in: .month, for: month)!.count
            return calendar.date(byAdding: .day, value: min(max(statementDay, 1), length) - 1, to: month)!
        }
        let current = cycleDay(monthsFromThis: 0)
        return date >= current
            ? DateInterval(start: current, end: cycleDay(monthsFromThis: 1))
            : DateInterval(start: cycleDay(monthsFromThis: -1), end: current)
    }

    /// True when `date` falls between the rule's `validFrom` and `validTo` days, both days inclusive.
    static func isValid(_ rule: CardRule, on date: Date, calendar: Calendar = .current) -> Bool {
        if let from = rule.validFrom, date < calendar.startOfDay(for: from) { return false }
        if let to = rule.validTo,
           date >= calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: to))! { return false }
        return true
    }

    /// Reward rate in percent: cashback %, or `pointsPerTHB × pointValueTHB × 100`.
    /// `nil` when the rule has no reward, or pays points and the card has no point value.
    static func ratePercent(_ rule: CardRule, card: CreditCard) -> Double? {
        switch rule.reward {
        case .cashbackPercent(let percent): return percent
        case .pointsPerTHB(let points): return card.pointValueTHB.map { points * $0 * 100 }
        case nil: return nil
        }
    }

    /// The rules that pay out on `spend`: the best rule, plus the base rule when the best one stacks; or `[]`.
    ///
    /// 1. Eligible: `.approved`, not `.info`, has a rate, this card, valid on `spend.date`,
    ///    `minSpendPerTxn ?? 0 <= spend.amount`, cap group not in `exhausted`.
    ///    Candidates are eligible rules that match the spend: when `merchants` is non-empty, `spend.merchant`
    ///    contains one of them (case-insensitive); otherwise the `spendCategory` is the spend's.
    /// 2. `base` = the best-rate `.base` candidate, else the best-rate eligible `.base` rule for `.other`
    ///    (the card's "everything else" rate).
    /// 3. Value of a non-base candidate = its rate + (`stacksOnBase` ? base rate : 0). Value of `base` = its rate.
    /// 4. The highest value wins: `[pick, base]` when the pick stacks, else `[pick]`.
    static func applicableRules(for spend: CardSpendItem, card: CreditCard, rules: [CardRule],
                                exhausted: Set<String>, calendar: Calendar = .current) -> [CardRule] {
        let eligible: [(rule: CardRule, rate: Double)] = rules.compactMap { rule in
            guard rule.status == .approved, rule.kind != .info, rule.cardId == card.id,
                  let rate = ratePercent(rule, card: card),
                  isValid(rule, on: spend.date, calendar: calendar),
                  (rule.minSpendPerTxn ?? 0) <= spend.amount,
                  !(rule.capGroupId.map(exhausted.contains) ?? false) else { return nil }
            return (rule, rate)
        }
        let candidates = eligible.filter { matches($0.rule, spend) }
        func bestBase(_ pool: [(rule: CardRule, rate: Double)]) -> (rule: CardRule, rate: Double)? {
            pool.filter { $0.rule.kind == .base }.max { $0.rate < $1.rate }
        }
        let base = bestBase(candidates)
            ?? bestBase(eligible.filter { $0.rule.merchants.isEmpty && $0.rule.spendCategory == .other })

        var options = candidates.filter { $0.rule.kind != .base }.map { candidate in
            (rule: candidate.rule, value: candidate.rate + (candidate.rule.stacksOnBase ? base?.rate ?? 0 : 0))
        }
        if let base { options.append((rule: base.rule, value: base.rate)) }
        guard let pick = options.max(by: { $0.value < $1.value })?.rule else { return [] }
        if pick.kind != .base, pick.stacksOnBase, let base { return [pick, base.rule] }
        return [pick]
    }

    private static func matches(_ rule: CardRule, _ spend: CardSpendItem) -> Bool {
        if rule.merchants.isEmpty { return rule.spendCategory == spend.spendCategory }
        return rule.merchants.contains { spend.merchant.range(of: $0, options: .caseInsensitive) != nil }
    }

    /// Reward earned per capped group in each active card's current period (the one containing `now`).
    /// Spends are taken in ascending date order. Each one adds `min(amount × rate / 100, cap − earned)` to the
    /// group of every rule from `applicableRules`; a group that reaches its cap is exhausted, so later spends
    /// fall to the next-best rule. A group with a cap ≤ 0.005 is exhausted from the start (`isExhausted`).
    /// Groups without a `CapGroup` are uncapped: not tracked, never exhausted.
    /// `asOf` is the latest date over all `spends`, in period or not.
    static func usage(cards: [CreditCard], rules: [CardRule], capGroups: [CapGroup], spends: [CardSpendItem],
                      now: Date, calendar: Calendar = .current) -> CapUsage {
        let caps = Dictionary(capGroups.map { ($0.id, $0.rewardCapTHB) }, uniquingKeysWith: { first, _ in first })
        var earned: [String: Double] = [:]
        var exhausted = Set(caps.filter { isExhausted(earned: 0, cap: $0.value) }.keys)
        for card in cards where card.isActive {
            let period = capPeriod(for: card, containing: now, calendar: calendar)
            let inPeriod = spends
                .filter { $0.cardId == card.id && $0.date >= period.start && $0.date < period.end }
                .sorted { $0.date < $1.date }
            for spend in inPeriod {
                for rule in applicableRules(for: spend, card: card, rules: rules, exhausted: exhausted, calendar: calendar) {
                    guard let group = rule.capGroupId, let cap = caps[group],
                          let rate = ratePercent(rule, card: card) else { continue }
                    let total = (earned[group] ?? 0) + min(spend.amount * rate / 100, cap - (earned[group] ?? 0))
                    earned[group] = total
                    if isExhausted(earned: total, cap: cap) { exhausted.insert(group) }
                }
            }
        }
        return CapUsage(earned: earned, asOf: spends.map(\.date).max())
    }
}
