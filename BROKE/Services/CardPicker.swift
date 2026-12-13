//
//  CardPicker.swift
//  BROKE
//

import Foundation

/// Which card to pay with at one shop. Jev judges which rules cover the shop; this code ranks the cards:
/// by the kind of reward (`Group`), then rate, then the lower cap first (use up the limited ones), then how specific.
enum CardPicker {
    /// Noul at or above `yes` applies; between `no` and `yes` is "อาจใช้ได้"; below `no` does not apply.
    static let yes = 0.7
    static let no = 0.3

    /// How specific the matching rule is: the shop by name, its category, or the everyday rate. Breaks the last ties.
    enum Tier: Int, Comparable {
        case merchant, category, everyday
        static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }
    }

    /// The kind of reward, in the owner's order: a discount, then promo cashback, a gift, promo points,
    /// then the everyday cashback and points rates.
    enum Group: Int, Comparable {
        case discount, promoCashback, gift, promoPoints, everydayCashback, everydayPoints
        static func < (a: Group, b: Group) -> Bool { a.rawValue < b.rawValue }

        init(_ rule: CardRule) {
            switch rule.reward {
            case .discountPercent?: self = .discount
            case .cashbackPercent?: self = rule.kind == .base ? .everydayCashback : .promoCashback
            case .pointsPerTHB?: self = rule.kind == .base ? .everydayPoints : .promoPoints
            case nil: self = .gift
            }
        }
    }

    struct Option: Equatable {
        let card: CreditCard
        let rule: CardRule
        let tier: Tier
        /// false: Jev was unsure (between `no` and `yes`).
        let isSure: Bool
        /// Rate in percent including a stacked everyday rate, or a fixed amount's share of the bill;
        /// nil for a gift, a fixed amount with no bill typed, or points with no value set.
        let value: Double?
        /// The rule's cap in baht; nil when uncapped.
        var cap: Double? = nil

        /// A fixed amount off with the bill known ranks as a discount; with no bill it is a gift.
        var group: Group { rule.reward == nil && value != nil ? .discount : Group(rule) }
    }

    struct Pick: Equatable {
        let top: Option?
        /// One sure option per other card, best first, then the unsure options that would beat their card's sure one,
        /// then the promos paid by redeeming points that would: the owner would rather not redeem.
        let others: [Option]
        let isPinned: Bool
        /// Per card, a gift promo (no rate to rank) that Jev is sure covers the shop, such as a free dish.
        var perks: [UUID: CardRule] = [:]

        /// The promo to open for an option: its card's gift at this shop when the option is only the everyday rate.
        func detailRule(for option: Option) -> CardRule {
            option.tier == .everyday ? perks[option.card.id] ?? option.rule : option.rule
        }

        /// The best option left unsure by a minimum spend: the one a bill amount would settle.
        var waitingOnAmount: Option? {
            others.first { !$0.isSure && ($0.rule.minSpendPerTxn ?? 0) > 0 }
        }
    }

    // MARK: - Questions

    /// What `shop` is, as Jev reads it: its name, category and, when Gemini knew it, what kind of business it is.
    static func state(_ shop: ShopMatch) -> JSONValue {
        var fields: [String: JSONValue] = ["name": .string(shop.merchant), "kind": .string(shop.category.thaiName)]
        if let about = shop.about { fields["about"] = .string(about) }
        return .object(["shop": .object(fields)])
    }

    static func merchantId(_ rule: CardRule) -> String { "m-\(rule.id.uuidString)" }
    static func categoryId(_ category: SpendCategory) -> String { "c-\(category.rawValue)" }
    static func chosenId(_ rule: CardRule) -> String { "k-\(rule.id.uuidString)" }
    static func birthdayId(_ rule: CardRule) -> String { "b-\(rule.id.uuidString)" }

    /// One Noul per merchant rule and one per category that a category rule covers. The everyday rate and
    /// `overseas` need no question: the first always applies, the second follows the shop's own category.
    /// A promo with no merchants and no category gets two Nouls on its wording (chosen category, birthday),
    /// plus the category its card has chosen.
    static func questions(shop: ShopMatch, cards: [CreditCard], rules: [CardRule], date: Date) -> [String: JevNoul] {
        var questions: [String: JevNoul] = [:]
        for rule in eligible(cards: cards, rules: rules, capGroups: [], usage: .init(earned: [:], asOf: nil), date: date) {
            if isConditional(rule) {
                questions[chosenId(rule)] = JevNoul(
                    instructions: .object([
                        "question": .string("Does this card reward apply only to spending in a category that the cardholder picks for themselves?"),
                        "reward": .string(rule.note),
                    ]),
                    criteria: .init(
                        true: "The reward is for a category the cardholder selects or registers, such as 'the lifestyle category you chose'.",
                        false: "The reward is for named merchants, a category the bank fixed, or all spending."))
                questions[birthdayId(rule)] = JevNoul(
                    instructions: .object([
                        "question": .string("Does this card reward apply only around the cardholder's birthday, such as on the birthday or in the birthday month?"),
                        "reward": .string(rule.note),
                    ]),
                    criteria: .init(
                        true: "The reward needs the purchase to fall on or near the cardholder's birthday.",
                        false: "The reward has no birthday condition, even if it has other conditions such as a month, a category or a minimum spend."))
                if let chosen = cards.first(where: { $0.id == rule.cardId })?.chosenCategory,
                   let description = categoryDescriptions[chosen] {
                    questions[categoryId(chosen)] = JevNoul(instructions: .string("Is `shop` \(description)?"))
                }
            } else if !rule.merchants.isEmpty {
                questions[merchantId(rule)] = merchantNoul(rule)
            } else if let description = categoryDescriptions[rule.spendCategory] {
                questions[categoryId(rule.spendCategory)] = JevNoul(instructions: .string("Is `shop` \(description)?"))
            }
        }
        for rule in perkRules(cards: cards, rules: rules, date: date) { questions[merchantId(rule)] = merchantNoul(rule) }
        return questions
    }

    private static func merchantNoul(_ rule: CardRule) -> JevNoul {
        JevNoul(
            instructions: .object([
                "question": .string("Is `shop` one of these merchants, or a branch of one of them?"),
                "merchants": .array(rule.merchants.map(JSONValue.string)),
            ]),
            criteria: .init(
                true: "The shop is the same business as one of the listed merchants, or one of its branches or store formats.",
                false: "The shop is a different business, even if it sells similar things, such as a different restaurant when the list names restaurant chains."))
    }

    /// Approved promos with no rate that name their shops, valid today, on an active card: shown, never ranked.
    private static func perkRules(cards: [CreditCard], rules: [CardRule], date: Date) -> [CardRule] {
        let active = Set(cards.filter(\.isActive).map(\.id))
        return rules.filter {
            $0.status == .approved && ($0.kind == .info || $0.reward == nil) && $0.kind != .base && !$0.merchants.isEmpty
                && active.contains($0.cardId) && CardRewards.appliesOn($0, on: date)
        }
    }

    /// Categories Jev is asked about; `other` and `overseas` are decided in code.
    private static let categoryDescriptions: [SpendCategory: String] = [
        .dining: "a restaurant, café or food shop",
        .grocery: "a supermarket or grocery store",
        .online: "an online shop or an in-app purchase",
        .fuel: "a fuel station",
        .travel: "an airline, hotel or travel booking",
        .transport: "transport such as a taxi, ride-hailing, train, bus or toll",
        .entertainment: "a cinema, entertainment venue or streaming service",
        .departmentStore: "a department store",
    ]

    // MARK: - Pick

    /// `amount` is what the user will pay, when they typed it. A rule's minimum spend drops it below that
    /// amount; with no amount the rule is unsure, since the app cannot tell whether the bill reaches it.
    static func pick(shop: ShopMatch, answers: [String: Double], cards: [CreditCard], rules: [CardRule],
                     capGroups: [CapGroup], usage: CardRewards.CapUsage, pinnedCardId: UUID?,
                     amount: Double? = nil, date: Date) -> Pick {
        let gifts = perkRules(cards: cards, rules: rules, date: date)
        let pool = eligible(cards: cards, rules: rules, capGroups: capGroups, usage: usage, date: date) + gifts
        let caps = Dictionary(capGroups.map { ($0.id, $0.rewardCapTHB) }, uniquingKeysWith: { a, _ in a })
        var sure: [Option] = []
        var unsure: [Option] = []
        var redeeming: [Option] = []
        for card in cards where card.isActive {
            let own = pool.filter { $0.cardId == card.id }
            let everydayRate = own.filter { $0.kind == .base && isEveryday($0) }
                .compactMap { CardRewards.ratePercent($0, card: card) }.max()
            let options = own.compactMap { rule -> Option? in
                let (tier, p) = judge(rule, card: card, shop: shop, answers: answers)
                let cap = rule.capGroupId.flatMap { caps[$0] }
                if let minimum = rule.minSpendPerTxn, minimum > 0 {
                    guard let amount else { return option(card, rule, tier, min(p, maybe), everydayRate, cap, amount: nil) }
                    guard amount >= minimum else { return nil }
                }
                return option(card, rule, tier, p, everydayRate, cap, amount: amount)
            }
            let earned = options.filter { $0.rule.redeemsPoints != true }
            let best = sorted(earned.filter(\.isSure)).first
            if let best { sure.append(best) }
            // An unsure or redeeming option is listed when it would beat its card's sure one, or the card has no sure one.
            func beatsBest(_ option: Option) -> Bool { best.map { sorted([$0, option]).first == option } ?? true }
            if let maybe = sorted(earned.filter { !$0.isSure }).first, beatsBest(maybe) { unsure.append(maybe) }
            if let redeem = sorted(options.filter { $0.rule.redeemsPoints == true }).first, beatsBest(redeem) {
                redeeming.append(redeem)
            }
        }
        var perks: [UUID: CardRule] = [:]
        for rule in gifts
        where perks[rule.cardId] == nil && (answers[merchantId(rule)] ?? 0) >= yes {
            perks[rule.cardId] = rule
        }
        let ranked = sorted(sure)
        let pinned = ranked.first { $0.card.id == pinnedCardId }
        guard let top = pinned ?? ranked.first else {
            return Pick(top: nil, others: sorted(unsure) + sorted(redeeming), isPinned: false, perks: perks)
        }
        return Pick(top: top, others: ranked.filter { $0 != top } + sorted(unsure) + sorted(redeeming),
                    isPinned: pinned != nil, perks: perks)
    }

    /// The option for `rule` at probability `p`; nil below `no`.
    private static func option(_ card: CreditCard, _ rule: CardRule, _ tier: Tier, _ p: Double, _ everydayRate: Double?,
                               _ cap: Double?, amount: Double?) -> Option? {
        guard p >= no else { return nil }
        let rate = CardRewards.ratePercent(rule, card: card).map {
            $0 + (rule.kind != .base && rule.stacksOnBase ? everydayRate ?? 0 : 0)
        }
        let share = rule.fixedTHB.flatMap { fixed in amount.flatMap { $0 > 0 ? fixed / $0 * 100 : nil } }
        let value = rate ?? share
        return Option(card: card, rule: rule, tier: tier, isSure: p >= yes, value: value, cap: cap)
    }

    private static func isEveryday(_ rule: CardRule) -> Bool { rule.spendCategory == .other && rule.merchants.isEmpty }

    /// A promo that names neither merchants nor a category: its condition is only in its wording.
    private static func isConditional(_ rule: CardRule) -> Bool { rule.kind != .base && isEveryday(rule) }

    /// Below `no` the rule does not apply, between `no` and `yes` it may: an unsure option.
    private static let maybe = 0.5

    /// The rule's tier and the probability that it covers `shop`.
    ///
    /// A conditional promo: chosen-category yes reads as a category rule for the card's chosen category
    /// (unsure when none is set); chosen-category unsure is an unsure everyday rate; no is the everyday rate.
    /// A birthday condition, yes or unsure, makes it unsure: the app does not know the birthday.
    private static func judge(_ rule: CardRule, card: CreditCard, shop: ShopMatch, answers: [String: Double]) -> (Tier, Double) {
        if !rule.merchants.isEmpty { return (.merchant, answers[merchantId(rule)] ?? 0) }
        guard isConditional(rule) else { return judge(rule.spendCategory, shop: shop, answers: answers) }
        let chosen = answers[chosenId(rule)] ?? 0
        var result: (Tier, Double)
        if chosen >= yes {
            result = card.chosenCategory.map { judge($0, shop: shop, answers: answers) } ?? (.category, maybe)
        } else {
            result = (.everyday, chosen > no ? maybe : 1)
        }
        if (answers[birthdayId(rule)] ?? 0) > no { result.1 = min(result.1, maybe) }
        return result
    }

    private static func judge(_ category: SpendCategory, shop: ShopMatch, answers: [String: Double]) -> (Tier, Double) {
        switch category {
        case .other: return (.everyday, 1)
        case .overseas: return (.category, shop.category == .overseas ? 1 : 0)
        default: return (.category, answers[categoryId(category)] ?? 0)
        }
    }

    /// Approved, rated, valid today (and on today's day of the week), on an active card, cap not used up.
    private static func eligible(cards: [CreditCard], rules: [CardRule], capGroups: [CapGroup],
                                 usage: CardRewards.CapUsage, date: Date) -> [CardRule] {
        let active = Set(cards.filter(\.isActive).map(\.id))
        let exhausted = Set(capGroups.filter {
            CardRewards.isExhausted(earned: usage.earned[$0.id] ?? 0, cap: $0.rewardCapTHB)
        }.map(\.id))
        return rules.filter {
            $0.status == .approved && $0.kind != .info && $0.reward != nil && active.contains($0.cardId)
                && CardRewards.appliesOn($0, on: date) && !($0.capGroupId.map(exhausted.contains) ?? false)
        }
    }

    /// Group, then value (unknown last), then the lower cap (uncapped last), then tier, keeping input order for ties.
    private static func sorted(_ options: [Option]) -> [Option] {
        options.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if x.group != y.group { return x.group < y.group }
            if x.value != y.value { return (x.value ?? -.infinity) > (y.value ?? -.infinity) }
            if x.cap != y.cap { return (x.cap ?? .infinity) < (y.cap ?? .infinity) }
            if x.tier != y.tier { return x.tier < y.tier }
            return a.offset < b.offset
        }.map(\.element)
    }
}
