//
//  CardStore.swift
//  BROKE
//

import Foundation
import Combine

enum CardStoreError: Error, Equatable {
    case duplicateAlias(String)
}

final class CardStore: ObservableObject {
    @Published var cards: [CreditCard] = []
    @Published var rules: [CardRule] = []
    @Published var capGroups: [CapGroup] = []
    /// Month of the last promo refresh, "yyyy-MM".
    @Published var lastPromoRefreshMonth: String?

    private let defaults: UserDefaults
    private let cardsKey = "creditCards"
    private let rulesKey = "cardRules"
    private let capGroupsKey = "cardCapGroups"
    private let refreshKey = "cardPromoLastRefreshMonth"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: cardsKey),
           let decoded = try? JSONDecoder().decode([CreditCard].self, from: data) {
            cards = decoded
        } else if defaults.data(forKey: cardsKey) == nil {
            cards = Self.seedCards()
        }
        rules = Self.load([CardRule].self, defaults, rulesKey) ?? []
        capGroups = Self.load([CapGroup].self, defaults, capGroupsKey) ?? []
        lastPromoRefreshMonth = defaults.string(forKey: refreshKey)
        if defaults.data(forKey: cardsKey) == nil { save() }
    }

    private static func load<T: Decodable>(_ type: T.Type, _ defaults: UserDefaults, _ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func seedCards() -> [CreditCard] {
        [
            CreditCard(name: "UOB One Credit Card", bank: .uob, searchName: "UOB One credit card Thailand", sheetAliases: ["One"]),
            CreditCard(name: "UOB Preferred Platinum", bank: .uob, searchName: "UOB Preferred Platinum credit card Thailand", sheetAliases: ["Preferred"]),
            CreditCard(name: "CardX Up2Me", bank: nil, searchName: "CardX Up2Me"),
            CreditCard(name: "CardX JCB Platinum", bank: nil, searchName: "CardX JCB Platinum", sheetAliases: ["CardX JCB"]),
            CreditCard(name: "KBank Titanium Mastercard", bank: .kbank, searchName: "บัตรเครดิตกสิกรไทย ไทเทเนียม KBank Titanium", sheetAliases: ["Kbank Titanium"]),
            CreditCard(name: "KTC Digital Platinum Mastercard", bank: nil, searchName: "KTC DIGITAL PLATINUM MASTERCARD", sheetAliases: ["KTC"]),
        ]
    }

    func save() {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(cards) { defaults.set(data, forKey: cardsKey) }
        if let data = try? encoder.encode(rules) { defaults.set(data, forKey: rulesKey) }
        if let data = try? encoder.encode(capGroups) { defaults.set(data, forKey: capGroupsKey) }
        if let month = lastPromoRefreshMonth {
            defaults.set(month, forKey: refreshKey)
        } else {
            defaults.removeObject(forKey: refreshKey)
        }
    }

    /// Active cards only, unless `includeInactive` (CSV restore keeps a deactivated card's links).
    func card(forLabel label: String, includeInactive: Bool = false) -> CreditCard? {
        cards.first { (includeInactive || $0.isActive) && $0.matches(label: label) }
    }

    /// Throws if the card's name or any alias equals another card's name or alias (case-insensitive).
    private func checkDuplicateLabels(_ card: CreditCard) throws {
        for label in [card.name] + card.sheetAliases {
            if cards.contains(where: { $0.id != card.id && $0.matches(label: label) }) {
                throw CardStoreError.duplicateAlias(label)
            }
        }
    }

    func addCard(_ card: CreditCard) throws {
        try checkDuplicateLabels(card)
        cards.append(card)
        save()
    }

    /// Replaces the card with the same id. Throws if its name or an alias clashes with another card.
    func updateCard(_ card: CreditCard) throws {
        try checkDuplicateLabels(card)
        guard let index = cards.firstIndex(where: { $0.id == card.id }) else { return }
        cards[index] = card
        save()
    }

    var approvedRules: [CardRule] { rules.filter { $0.status == .approved } }

    /// Same card, kind, category, merchants (case-insensitive set) and validTo day as an approved rule.
    func isDuplicateOfApproved(_ rule: CardRule, calendar: Calendar = .current) -> Bool {
        !approvedDuplicates(of: rule, calendar: calendar).isEmpty
    }

    private func approvedDuplicates(of rule: CardRule, calendar: Calendar) -> [CardRule] {
        let merchants = Set(rule.merchants.map(CreditCard.normalize))
        return approvedRules.filter { old in
            old.cardId == rule.cardId && old.kind == rule.kind
                && old.spendCategory == rule.spendCategory
                && Set(old.merchants.map(CreditCard.normalize)) == merchants
                && Self.sameDay(old.validTo, rule.validTo, calendar)
        }
    }

    private static func sameDay(_ a: Date?, _ b: Date?, _ calendar: Calendar) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return calendar.isDate(a, inSameDayAs: b)
        default: return false
        }
    }

    /// Merges one card's reviewed fetch. Other cards are untouched.
    /// Statement day / point value from the fetch apply only when a base rule of it is approved.
    func applyReview(_ fetch: PromoFetch, approvedIds: Set<UUID>,
                     now: Date, calendar: Calendar = .current) {
        let cardId = fetch.cardId
        let today = calendar.startOfDay(for: now)
        // Drop expired promo/info rules and earlier pending rules for this card.
        rules.removeAll { rule in
            guard rule.cardId == cardId else { return false }
            if rule.status == .pendingReview { return true }
            if rule.kind != .base, let to = rule.validTo, calendar.startOfDay(for: to) < today { return true }
            return false
        }
        // Duplicates are judged against approved rules before this fetch's additions.
        var added: [CardRule] = []
        var pending: [CardRule] = []
        var keptBaseIds = Set<UUID>()
        var baseApproved = false
        for var rule in fetch.rules where rule.cardId == cardId {
            // Unknown-category rules can only be fixed and approved in the review screen, never stored pending.
            if fetch.unknownCategoryRuleIds.contains(rule.id) && !approvedIds.contains(rule.id) { continue }
            let dups = approvedDuplicates(of: rule, calendar: calendar)
            if !dups.isEmpty {
                if rule.kind == .base {
                    keptBaseIds.formUnion(dups.map(\.id))
                    if approvedIds.contains(rule.id) { baseApproved = true }
                }
                continue
            }
            if approvedIds.contains(rule.id) {
                rule.status = .approved
                if rule.kind == .base { baseApproved = true }
                added.append(rule)
            } else {
                rule.status = .pendingReview
                pending.append(rule)
            }
        }
        if added.contains(where: { $0.kind == .base }) {
            rules.removeAll { $0.cardId == cardId && $0.kind == .base && $0.status == .approved && !keptBaseIds.contains($0.id) }
        }
        rules.append(contentsOf: added + pending)
        // Group ids are unique per fetch. Approved rules own their group; pending ones only fill a gap.
        for group in fetch.capGroups where group.cardId == cardId {
            if added.contains(where: { $0.capGroupId == group.id }) {
                if let i = capGroups.firstIndex(where: { $0.id == group.id }) { capGroups[i] = group } else { capGroups.append(group) }
            } else if pending.contains(where: { $0.capGroupId == group.id }),
                      !capGroups.contains(where: { $0.id == group.id }) {
                capGroups.append(group)
            }
        }
        if baseApproved, let i = cards.firstIndex(where: { $0.id == cardId }) {
            if let day = fetch.statementDay { cards[i].statementDay = day }
            if let value = fetch.pointValueTHB { cards[i].pointValueTHB = value }
        }
        save()
    }

    func markRefreshed(month: String) {
        lastPromoRefreshMonth = month
        save()
    }
}
