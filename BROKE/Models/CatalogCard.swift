//
//  CatalogCard.swift
//  BROKE
//

import Foundation

/// One Thai credit card from the bundled catalog (`card_catalog.json`, from the owner's checkdi CSV).
/// Picking one prefills a new card; nothing is fetched until the card is added.
struct CatalogCard: Decodable, Identifiable, Equatable {
    let id: Int
    let bank: String
    let name: String
    let nameTH: String?
    let network: String
    let reward: String
    let image: URL

    static let bundled: [CatalogCard] = {
        guard let url = Bundle.main.url(forResource: "card_catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([CatalogCard].self, from: data)) ?? []
    }()

    /// Cards whose name, Thai name or bank contains `query` (case-insensitive); all of them for a blank query.
    static func search(_ cards: [CatalogCard], _ query: String) -> [CatalogCard] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return cards }
        return cards.filter { card in
            [card.name, card.nameTH ?? "", card.bank].contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }

    /// The app's `Bank` for the catalog's Thai bank name; nil when the app has no matching bank.
    var bankValue: Bank? {
        switch bank {
        case "กสิกรไทย": return .kbank
        case "ยูโอบี": return .uob
        case "กรุงเทพ": return .bbl
        case "บัตรกรุงศรีอยุธยา": return .bay
        case "ทหารไทยธนชาต": return .ttb
        case "ออมสิน": return .gsb
        default: return nil
        }
    }

    /// A new card prefilled from this entry.
    func newCard() -> CreditCard {
        var card = CreditCard(name: name, bank: bankValue, searchName: "\(name) \(network) credit card Thailand")
        card.catalogId = id
        return card
    }
}
