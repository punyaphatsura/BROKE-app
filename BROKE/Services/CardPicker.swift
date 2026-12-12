//
//  CardPicker.swift
//  BROKE
//

import Foundation

/// Which card to pay with at one shop. Jev judges which rules cover the shop; this code ranks the cards.
enum CardPicker {
    /// Noul at or above `yes` applies; between `no` and `yes` is "อาจใช้ได้"; below `no` does not apply.
    static let yes = 0.7
    static let no = 0.3

    /// How specific the matching rule is. A rule that names the shop beats a category rule, which beats the everyday rate.
    enum Tier: Int, Comparable {
        case merchant, category, everyday
        static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }
    }

    struct Option: Equatable {
        let card: CreditCard
        let rule: CardRule
        let tier: Tier
        /// false: Jev was unsure (between `no` and `yes`).
        let isSure: Bool
        /// Rate in percent including a stacked everyday rate; nil when points have no value set.
        let value: Double?
    }

    struct Pick: Equatable {
        let top: Option?
        /// One sure option per other card, best first, then the unsure options.
        let others: [Option]
        let isPinned: Bool
    }

    // MARK: - Questions

    /// What `shop` is, as Jev reads it.
    static func state(_ shop: ShopMatch) -> JSONValue {
        .object(["shop": .object(["name": .string(shop.merchant), "kind": .string(shop.category.thaiName)])])
    }

    static func merchantId(_ rule: CardRule) -> String { "m-\(rule.id.uuidString)" }
    static func categoryId(_ category: SpendCategory) -> String { "c-\(category.rawValue)" }

    /// One Noul per merchant rule and one per category that a category rule covers. The everyday rate and
    /// `overseas` need no question: the first always applies, the second follows the shop's own category.
    static func questions(shop: ShopMatch, cards: [CreditCard], rules: [CardRule], date: Date) -> [String: JevNoul] {
        var questions: [String: JevNoul] = [:]
        for rule in eligible(cards: cards, rules: rules, capGroups: [], usage: .init(earned: [:], asOf: nil), date: date) {
            if !rule.merchants.isEmpty {
                questions[merchantId(rule)] = JevNoul(
                    instructions: .object([
                        "question": .string("Is `shop` one of these merchants, or a branch of one of them?"),
                        "merchants": .array(rule.merchants.map(JSONValue.string)),
                    ]),
                    criteria: .init(
                        true: "The shop is the same business as one of the listed merchants, or one of its branches or store formats.",
                        false: "The shop is a different business, even if it sells similar things, such as a different restaurant when the list names restaurant chains."))
            } else if let description = categoryDescriptions[rule.spendCategory] {
                questions[categoryId(rule.spendCategory)] = JevNoul(instructions: .string("Is `shop` \(description)?"))
            }
        }
        return questions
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

    static func pick(shop: ShopMatch, answers: [String: Double], cards: [CreditCard], rules: [CardRule],
                     capGroups: [CapGroup], usage: CardRewards.CapUsage, pinnedCardId: UUID?, date: Date) -> Pick {
        let pool = eligible(cards: cards, rules: rules, capGroups: capGroups, usage: usage, date: date)
        var sure: [Option] = []
        var unsure: [Option] = []
        for card in cards where card.isActive {
            let own = pool.filter { $0.cardId == card.id }
            let everydayRate = own.filter { $0.kind == .base && isEveryday($0) }
                .compactMap { CardRewards.ratePercent($0, card: card) }.max()
            let options = own.compactMap { rule -> Option? in
                let (tier, p) = judge(rule, shop: shop, answers: answers)
                guard p >= no else { return nil }
                let value = CardRewards.ratePercent(rule, card: card).map {
                    $0 + (rule.kind != .base && rule.stacksOnBase ? everydayRate ?? 0 : 0)
                }
                return Option(card: card, rule: rule, tier: tier, isSure: p >= yes, value: value)
            }
            guard let best = sorted(options.filter(\.isSure)).first else { continue }
            sure.append(best)
            if let maybe = sorted(options.filter { !$0.isSure && $0.tier < best.tier }).first { unsure.append(maybe) }
        }
        let ranked = sorted(sure)
        let pinned = ranked.first { $0.card.id == pinnedCardId }
        guard let top = pinned ?? ranked.first else { return Pick(top: nil, others: sorted(unsure), isPinned: false) }
        return Pick(top: top, others: ranked.filter { $0 != top } + sorted(unsure), isPinned: pinned != nil)
    }

    private static func isEveryday(_ rule: CardRule) -> Bool { rule.spendCategory == .other && rule.merchants.isEmpty }

    /// The rule's tier and the probability that it covers `shop`.
    private static func judge(_ rule: CardRule, shop: ShopMatch, answers: [String: Double]) -> (Tier, Double) {
        if !rule.merchants.isEmpty { return (.merchant, answers[merchantId(rule)] ?? 0) }
        switch rule.spendCategory {
        case .other: return (.everyday, 1)
        case .overseas: return (.category, shop.category == .overseas ? 1 : 0)
        default: return (.category, answers[categoryId(rule.spendCategory)] ?? 0)
        }
    }

    /// Approved, rated, valid today, on an active card, cap not used up.
    private static func eligible(cards: [CreditCard], rules: [CardRule], capGroups: [CapGroup],
                                 usage: CardRewards.CapUsage, date: Date) -> [CardRule] {
        let active = Set(cards.filter(\.isActive).map(\.id))
        let exhausted = Set(capGroups.filter {
            CardRewards.isExhausted(earned: usage.earned[$0.id] ?? 0, cap: $0.rewardCapTHB)
        }.map(\.id))
        return rules.filter {
            $0.status == .approved && $0.kind != .info && $0.reward != nil && active.contains($0.cardId)
                && CardRewards.isValid($0, on: date) && !($0.capGroupId.map(exhausted.contains) ?? false)
        }
    }

    /// Tier first, then value (unknown last), keeping input order for ties.
    private static func sorted(_ options: [Option]) -> [Option] {
        options.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if x.tier != y.tier { return x.tier < y.tier }
            if x.value != y.value { return (x.value ?? -.infinity) > (y.value ?? -.infinity) }
            return a.offset < b.offset
        }.map(\.element)
    }
}
