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
    /// Last promo fetch per card (month "yyyy-MM", sources, search suggestions).
    @Published private(set) var fetchInfo: [UUID: CardFetchInfo] = [:]
    /// Day ("yyyy-MM-dd") a promo fetch was last attempted per card.
    @Published private(set) var attemptDays: [UUID: String] = [:]
    /// Card the owner chose for a shop ("ใช้ใบอื่น แล้วจำไว้"), keyed by normalized merchant name.
    @Published private(set) var pins: [String: UUID] = [:]

    private let defaults: UserDefaults
    private let cardsKey = "creditCards"
    private let rulesKey = "cardRules"
    private let capGroupsKey = "cardCapGroups"
    private let fetchInfoKey = "cardFetchInfo"
    private let attemptDaysKey = "cardPromoAttemptDays"
    private let legacyRefreshKey = "cardPromoLastRefreshMonth"
    private let pinsKey = "cardPins"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: cardsKey),
           let decoded = try? JSONDecoder().decode([CreditCard].self, from: data) {
            cards = decoded
        } else if defaults.data(forKey: cardsKey) == nil {
            cards = Self.seedCards()
        }
        // v1 pending rules decode as approved; the invalid ones are dropped here.
        rules = (Self.load([CardRule].self, defaults, rulesKey) ?? []).filter { CardPromoService.validationIssue($0) == nil }
        capGroups = Self.load([CapGroup].self, defaults, capGroupsKey) ?? []
        attemptDays = Self.load([UUID: String].self, defaults, attemptDaysKey) ?? [:]
        pins = Self.load([String: UUID].self, defaults, pinsKey) ?? [:]
        var needsSave = defaults.data(forKey: cardsKey) == nil
        if let info = Self.load([UUID: CardFetchInfo].self, defaults, fetchInfoKey) {
            fetchInfo = info
        } else if let old = defaults.string(forKey: legacyRefreshKey) {
            for card in cards { fetchInfo[card.id] = CardFetchInfo(month: old, sources: [], searchSuggestionsHTML: nil) }
            defaults.removeObject(forKey: legacyRefreshKey)
            needsSave = true
        }
        if needsSave { save() }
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
        if let data = try? encoder.encode(fetchInfo) { defaults.set(data, forKey: fetchInfoKey) }
        if let data = try? encoder.encode(attemptDays) { defaults.set(data, forKey: attemptDaysKey) }
        if let data = try? encoder.encode(pins) { defaults.set(data, forKey: pinsKey) }
    }

    func pin(_ cardId: UUID, merchant: String) {
        pins[CreditCard.normalize(merchant)] = cardId
        save()
    }

    func pinnedCard(for merchant: String) -> UUID? { pins[CreditCard.normalize(merchant)] }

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

    /// Same card, kind, category, merchants (case-insensitive set) and validTo day as an approved or hidden rule.
    /// The same benefit: same kind, category, shops and end date, and the same rate or the same name.
    /// Two named benefits with different rates (a chosen-category bonus and a birthday bonus) are two.
    private func duplicates(of rule: CardRule, among pool: [CardRule], calendar: Calendar) -> [CardRule] {
        let merchants = Set(rule.merchants.map(CreditCard.normalize))
        return pool.filter { old in
            old.cardId == rule.cardId && old.kind == rule.kind
                && old.spendCategory == rule.spendCategory
                && Set(old.merchants.map(CreditCard.normalize)) == merchants
                && Self.sameDay(old.validTo, rule.validTo, calendar)
                && ((old.reward != nil && old.reward == rule.reward) || old.title == nil || rule.title == nil
                    || CreditCard.normalize(old.title ?? "") == CreditCard.normalize(rule.title ?? ""))
        }
    }

    private static func sameDay(_ a: Date?, _ b: Date?, _ calendar: Calendar) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return calendar.isDate(a, inSameDayAs: b)
        default: return false
        }
    }

    /// Merges one card's fetch straight into the store. Other cards are untouched.
    func applyFetch(_ fetch: PromoFetch, month: String, now: Date, calendar: Calendar = .current) {
        let cardId = fetch.cardId
        let today = calendar.startOfDay(for: now)
        // Drop the card's expired promo/info rules, whatever their status.
        rules.removeAll { rule in
            guard rule.cardId == cardId, rule.kind != .base, let to = rule.validTo else { return false }
            return calendar.startOfDay(for: to) < today
        }
        // Duplicates are judged against stored rules plus what this fetch already added, keeping the first.
        // A stored promo fetched again takes the new terms but keeps its id and the owner's hide choice.
        var added: [CardRule] = []
        var replaced: [CardRule] = []
        var keptBaseIds = Set<UUID>()
        for var rule in fetch.rules where rule.cardId == cardId {
            if CardPromoService.validationIssue(rule,
                                                unknownCategory: fetch.unknownCategoryRuleIds.contains(rule.id),
                                                unknownKind: fetch.unknownKindRuleIds.contains(rule.id)) != nil { continue }
            if let kept = duplicates(of: rule, among: added + replaced, calendar: calendar).first {
                // The same benefit twice in one fetch (one per spend tier, say): one rule, its details joined.
                if let extra = rule.details, kept.details?.contains(extra) != true {
                    let details = [kept.details, extra].compactMap { $0 }.joined(separator: "\n\n")
                    if let i = added.firstIndex(where: { $0.id == kept.id }) { added[i].details = details }
                    if let i = replaced.firstIndex(where: { $0.id == kept.id }) { replaced[i].details = details }
                    if let i = rules.firstIndex(where: { $0.id == kept.id }) { rules[i].details = details }
                }
                continue
            }
            let dups = duplicates(of: rule, among: rules, calendar: calendar)
            if rule.kind == .base, !dups.isEmpty {
                // A stored base rate read again at the same rate stays; at another rate the new reading replaces it.
                keptBaseIds.formUnion(dups.map(\.id))
                if dups.contains(where: { $0.reward == rule.reward }) { continue }
            }
            if let old = dups.first, let i = rules.firstIndex(where: { $0.id == old.id }) {
                rule.id = old.id
                rule.status = old.status
                rules[i] = rule
                replaced.append(rule)
                continue
            }
            rule.status = .approved
            added.append(rule)
        }
        if added.contains(where: { $0.kind == .base }) {
            rules.removeAll { $0.cardId == cardId && $0.kind == .base && $0.status == .approved && !keptBaseIds.contains($0.id) }
        }
        // A refresh replaces the card's campaigns: one not fetched again is gone. Standing benefits (no end date) stay,
        // since a fetch often misses them, and so do hidden ones, keeping the owner's choice. A fetch with no campaign
        // at all keeps them: it found nothing to replace them with.
        if fetch.rules.contains(where: { $0.cardId == cardId && $0.kind != .base && $0.validTo != nil }) {
            let fetched = Set((added + replaced).map(\.id))
            rules.removeAll {
                $0.cardId == cardId && $0.kind != .base && $0.validTo != nil && $0.status == .approved && !fetched.contains($0.id)
            }
        }
        rules.append(contentsOf: added)
        for group in fetch.capGroups where group.cardId == cardId && (added + replaced).contains(where: { $0.capGroupId == group.id }) {
            if let i = capGroups.firstIndex(where: { $0.id == group.id }) { capGroups[i] = group } else { capGroups.append(group) }
        }
        if let i = cards.firstIndex(where: { $0.id == cardId }) {
            if cards[i].statementDay == nil, let day = fetch.statementDay { cards[i].statementDay = day }
            if cards[i].pointValueTHB == nil, let value = fetch.pointValueTHB { cards[i].pointValueTHB = value }
            if let page = fetch.cardPage { cards[i].pageURL = page }
            if let page = fetch.promotionsPage { cards[i].promotionsPageURL = page }
        }
        fetchInfo[cardId] = CardFetchInfo(month: month, sources: fetch.sources, searchSuggestionsHTML: fetch.searchSuggestionsHTML)
        save()
    }

    func markAttempted(_ cardIds: [UUID], day: String) {
        for id in cardIds { attemptDays[id] = day }
        save()
    }

    /// Hides a promo/info rule from ranking. Base rules cannot be hidden.
    func hideRule(id: UUID) { setStatus(.hidden, id: id) }

    func unhideRule(id: UUID) { setStatus(.approved, id: id) }

    private func setStatus(_ status: RuleStatus, id: UUID) {
        guard let i = rules.firstIndex(where: { $0.id == id }), rules[i].kind != .base else { return }
        rules[i].status = status
        save()
    }

    func listedRules(for cardId: UUID, on date: Date, calendar: Calendar = .current) -> [CardRule] {
        nonBaseRules(for: cardId, status: .approved, on: date, calendar: calendar)
    }

    func hiddenRules(for cardId: UUID, on date: Date, calendar: Calendar = .current) -> [CardRule] {
        nonBaseRules(for: cardId, status: .hidden, on: date, calendar: calendar)
    }

    private func nonBaseRules(for cardId: UUID, status: RuleStatus, on date: Date, calendar: Calendar) -> [CardRule] {
        rules.filter {
            $0.cardId == cardId && $0.kind != .base && $0.status == status
                && CardRewards.isValid($0, on: date, calendar: calendar)
        }
    }

    static func monthKey(_ date: Date) -> String { format(date, "yyyy-MM") }

    static func dayKey(_ date: Date) -> String { format(date, "yyyy-MM-dd") }

    private static func format(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = pattern
        return f.string(from: date)
    }
}
