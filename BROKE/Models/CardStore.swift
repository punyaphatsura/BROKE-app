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

    /// Active cards only.
    func card(forLabel label: String) -> CreditCard? {
        cards.first { $0.isActive && $0.matches(label: label) }
    }

    /// Replaces the card with the same id. Throws if any of its aliases equals another card's name or alias.
    func updateCard(_ card: CreditCard) throws {
        for alias in card.sheetAliases {
            if cards.contains(where: { $0.id != card.id && $0.matches(label: alias) }) {
                throw CardStoreError.duplicateAlias(alias)
            }
        }
        guard let index = cards.firstIndex(where: { $0.id == card.id }) else { return }
        cards[index] = card
        save()
    }

    var approvedRules: [CardRule] { rules.filter { $0.status == .approved } }
}
