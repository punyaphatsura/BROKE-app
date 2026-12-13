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

    /// Every card spend: each sub-item paid with a card, plus the part of a card-paid expense not split off.
    /// Sub-item: date `sub.date ?? parent.date`, category `sub.spendCategory ?? .defaultFor(sub.categoryId)`,
    /// merchant `sub.note`. Remainder: the parent's date, category and description.
    static func spends(from transactions: [Transaction]) -> [CardSpendItem] {
        transactions.flatMap { t in
            let subs = t.subTransactions ?? []
            var items = subs.compactMap { sub -> CardSpendItem? in
                guard let cardId = sub.cardId else { return nil }
                return CardSpendItem(cardId: cardId, amount: sub.amount,
                                     spendCategory: sub.spendCategory ?? .defaultFor(sub.categoryId),
                                     merchant: sub.note, date: sub.date ?? t.date)
            }
            let rest = t.amount - subs.reduce(0) { $0 + $1.amount }
            if t.type == .expense, let cardId = t.cardId, rest > 0.005 {
                items.append(CardSpendItem(cardId: cardId, amount: rest,
                                           spendCategory: t.spendCategory ?? .defaultFor(t.categoryId ?? .others),
                                           merchant: t.description, date: t.date))
            }
            return items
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

    /// Valid on `date` and, for a rule limited to some days of the week, on one of them.
    static func appliesOn(_ rule: CardRule, on date: Date, calendar: Calendar = .current) -> Bool {
        isValid(rule, on: date, calendar: calendar)
            && (rule.weekdays.map { $0.contains(calendar.component(.weekday, from: date)) } ?? true)
    }

    /// Reward rate in percent: cashback or discount %, or `pointsPerTHB × pointValueTHB × 100`.
    /// `nil` when the rule has no reward, or pays points and the card has no point value.
    static func ratePercent(_ rule: CardRule, card: CreditCard) -> Double? {
        switch rule.reward {
        case .cashbackPercent(let percent), .discountPercent(let percent): return percent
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
                  appliesOn(rule, on: spend.date, calendar: calendar),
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

    // MARK: Ranking

    struct CardOption: Equatable {
        let card: CreditCard
        /// The rule that wins; when it stacks, the base rule also pays.
        let rule: CardRule
        /// Includes the stacked base rate.
        let ratePercent: Double
        /// Smallest reward left over the rule's group (and the stacked base's group), never below 0; `nil` when uncapped.
        let capLeftTHB: Double?
    }

    struct CategoryRecommendation: Identifiable, Equatable {
        /// `spendCategory.rawValue`, or `"merchant:<rule id>"` for a merchant-promo row.
        let id: String
        let spendCategory: SpendCategory
        /// The promo's merchants for a merchant-promo row; `[]` for a category row.
        let merchants: [String]
        let options: [CardOption]
        let lowerTier: CardOption?
        let minSpendForTop: Double?
    }

    /// The ranked options for one category, or one merchant (`merchants.first` is the probe merchant; `[]` probes
    /// `""`, so only category rules match). `nil` when no active card pays. Used by `rank` for every row and by shop queries.
    static func recommendation(id: String, category: SpendCategory, merchants: [String], cards: [CreditCard],
                               rules: [CardRule], capGroups: [CapGroup], usage: CapUsage, date: Date,
                               calendar: Calendar = .current) -> CategoryRecommendation? {
        let caps = Dictionary(capGroups.map { ($0.id, $0.rewardCapTHB) }, uniquingKeysWith: { first, _ in first })
        let exhausted = Set(caps.filter { isExhausted(earned: usage.earned[$0.key] ?? 0, cap: $0.value) }.keys)
        let active = cards.filter(\.isActive)

        func options(amount: Double) -> [CardOption] {
            let found = active.compactMap { card -> CardOption? in
                let probe = CardSpendItem(cardId: card.id, amount: amount, spendCategory: category,
                                          merchant: merchants.first ?? "", date: date)
                let paying = applicableRules(for: probe, card: card, rules: rules, exhausted: exhausted, calendar: calendar)
                guard let top = paying.first else { return nil }
                let left = paying.compactMap { rule -> Double? in
                    guard let group = rule.capGroupId, let cap = caps[group] else { return nil }
                    let earned = usage.earned[group] ?? 0
                    return isExhausted(earned: earned, cap: cap) ? 0 : max(0, cap - earned)
                }.min()
                let rate = paying.compactMap { ratePercent($0, card: card) }.reduce(0, +)
                return CardOption(card: card, rule: top, ratePercent: rate, capLeftTHB: left)
            }
            return stableSorted(found) { a, b in
                a.ratePercent != b.ratePercent
                    ? a.ratePercent > b.ratePercent
                    : (a.capLeftTHB ?? .infinity) > (b.capLeftTHB ?? .infinity)
            }
        }

        let ranked = options(amount: .greatestFiniteMagnitude)
        guard let top = ranked.first else { return nil }
        let minSpend = top.rule.minSpendPerTxn
        return CategoryRecommendation(
            id: id, spendCategory: category, merchants: merchants, options: ranked,
            lowerTier: minSpend == nil ? nil : options(amount: 0).first,
            minSpendForTop: minSpend)
    }

    /// One row per `SpendCategory` with at least one option, plus one per merchant promo that can pay today
    /// (approved, active card, valid on `date`, has a rate, cap not used up), sorted by best rate descending.
    /// Each active card contributes its best option from `applicableRules` on a probe spend of unlimited amount
    /// (merchant `""`, or the promo's first merchant). Options: rate desc, then cap left desc (`nil` = ∞), then
    /// `cards` order. When the top option's rule has `minSpendPerTxn`, `lowerTier` is the best option for a
    /// 0฿ probe and `minSpendForTop` is that minimum.
    static func rank(cards: [CreditCard], rules: [CardRule], capGroups: [CapGroup], usage: CapUsage, date: Date,
                     calendar: Calendar = .current) -> [CategoryRecommendation] {
        let caps = Dictionary(capGroups.map { ($0.id, $0.rewardCapTHB) }, uniquingKeysWith: { first, _ in first })
        let exhausted = Set(caps.filter { isExhausted(earned: usage.earned[$0.key] ?? 0, cap: $0.value) }.keys)
        let active = cards.filter(\.isActive)

        func recommendation(id: String, category: SpendCategory, merchants: [String]) -> CategoryRecommendation? {
            Self.recommendation(id: id, category: category, merchants: merchants, cards: cards, rules: rules,
                                capGroups: capGroups, usage: usage, date: date, calendar: calendar)
        }

        let merchantPromos = rules.filter { rule in
            guard rule.kind == .promo, !rule.merchants.isEmpty, rule.status == .approved,
                  let card = active.first(where: { $0.id == rule.cardId }),
                  ratePercent(rule, card: card) != nil,
                  appliesOn(rule, on: date, calendar: calendar) else { return false }
            return !(rule.capGroupId.map(exhausted.contains) ?? false)
        }
        let rows = SpendCategory.allCases.compactMap {
            recommendation(id: $0.rawValue, category: $0, merchants: [])
        } + merchantPromos.compactMap {
            recommendation(id: "merchant:\($0.id.uuidString)", category: $0.spendCategory, merchants: $0.merchants)
        }
        return stableSorted(rows) { ($0.options.first?.ratePercent ?? 0) > ($1.options.first?.ratePercent ?? 0) }
    }

    /// Approved `.info` rules valid on `date`: shown as notes, never ranked.
    static func infoRules(_ rules: [CardRule], date: Date, calendar: Calendar = .current) -> [CardRule] {
        rules.filter { $0.status == .approved && $0.kind == .info && isValid($0, on: date, calendar: calendar) }
    }

    /// Sorts by `isBefore`, keeping the input order for items it treats as equal.
    private static func stableSorted<T>(_ items: [T], by isBefore: (T, T) -> Bool) -> [T] {
        items.enumerated().sorted { a, b in
            isBefore(a.element, b.element) || (!isBefore(b.element, a.element) && a.offset < b.offset)
        }.map(\.element)
    }
}
