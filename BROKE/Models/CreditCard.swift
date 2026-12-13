//
//  CreditCard.swift
//  BROKE
//

import Foundation

/// Reward category for card rules. Separate from `ExpenseCategory`: card rewards follow merchant type.
enum SpendCategory: String, Codable, CaseIterable, Identifiable {
    case dining, grocery, online, fuel, travel, transport, entertainment, departmentStore, overseas, other

    var id: String { rawValue }

    var thaiName: String {
        switch self {
        case .dining: return "อาหาร"
        case .grocery: return "ซูเปอร์มาร์เก็ต"
        case .online: return "ออนไลน์"
        case .fuel: return "น้ำมัน"
        case .travel: return "ท่องเที่ยว"
        case .transport: return "เดินทาง"
        case .entertainment: return "บันเทิง"
        case .departmentStore: return "ห้างสรรพสินค้า"
        case .overseas: return "ต่างประเทศ"
        case .other: return "อื่นๆ"
        }
    }

    var icon: String {
        switch self {
        case .dining: return "fork.knife"
        case .grocery: return "cart"
        case .online: return "bag"
        case .fuel: return "fuelpump"
        case .travel: return "airplane"
        case .transport: return "car"
        case .entertainment: return "film"
        case .departmentStore: return "building.2"
        case .overseas: return "globe"
        case .other: return "ellipsis.circle"
        }
    }

    /// Order of the "หมวดของร้านนี้" correction list.
    static let pickerOrder: [SpendCategory] = [
        .dining, .transport, .fuel, .online, .grocery, .departmentStore, .entertainment, .travel, .overseas, .other,
    ]

    static func defaultFor(_ c: ExpenseCategory) -> SpendCategory {
        switch c {
        case .food: return .dining
        case .transport: return .transport
        case .travel, .accommodation: return .travel
        case .shopping, .subscription: return .online
        case .entertainment: return .entertainment
        default: return .other
        }
    }
}

struct CreditCard: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var bank: Bank?
    var searchName: String
    var sheetAliases: [String] = []
    var statementDay: Int?
    var pointValueTHB: Double?
    var isActive: Bool = true
    /// `CatalogCard.id` when the card was added from the bundled catalog; its art is downloaded on add.
    var catalogId: Int?
    /// The category the cardholder picked with the bank for a "หมวดที่เลือกไว้" reward (CardX Up2Me); nil when none.
    var chosenCategory: SpendCategory?
    /// The card's own page on the bank's site, as a promo fetch found it; read again on every fetch.
    var pageURL: String?
    /// The bank's page listing its current card promotions, as a promo fetch found it; read again on every fetch.
    var promotionsPageURL: String?

    /// Trim, lowercase, collapse whitespace runs. Used for every label comparison.
    static func normalize(_ label: String) -> String {
        label.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    func matches(label: String) -> Bool {
        let target = Self.normalize(label)
        guard !target.isEmpty else { return false }
        return ([name] + sheetAliases).contains { Self.normalize($0) == target }
    }

    /// Name without a trailing " Mastercard" / " Credit Card"; keeps the product part.
    var shortName: String {
        for suffix in [" Mastercard", " Credit Card"] where name.hasSuffix(suffix) {
            return String(name.dropLast(suffix.count))
        }
        return name
    }

    /// Bundled card art, keyed by normalised card name. Bank material: personal builds only.
    static let artAssets: [String: String] = [
        normalize("UOB One Credit Card"): "card_uob_one",
        normalize("UOB Preferred Platinum"): "card_uob_preferred",
        normalize("CardX Up2Me"): "card_cardx_up2me",
        normalize("CardX JCB Platinum"): "card_cardx_jcb",
        normalize("KBank Titanium Mastercard"): "card_kbank_titanium",
        normalize("KTC Digital Platinum Mastercard"): "card_ktc_digital",
    ]

    /// Asset name of this card's art, or nil when none is bundled.
    var artAssetName: String? { Self.artAssets[Self.normalize(name)] }
}

enum Reward: Codable, Equatable {
    case cashbackPercent(Double)
    case pointsPerTHB(Double)
    /// Percent off the bill at the till.
    case discountPercent(Double)
}

enum RuleKind: String, Codable { case base, promo, info }

enum RuleStatus: String, Codable {
    case approved, hidden

    /// Only "hidden" decodes to `.hidden`; anything else (including v1 pending rules) is `.approved`.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = raw == "hidden" ? .hidden : .approved
    }
}

struct CardRule: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var cardId: UUID
    var kind: RuleKind
    var spendCategory: SpendCategory
    var merchants: [String] = []
    var reward: Reward?
    /// Name of the points a points reward pays ("The 1", "UOB"); nil for cashback or when unknown.
    var pointsProgram: String?
    var stacksOnBase: Bool = false
    /// A fixed amount off or back per bill (100 baht off from 1,500), for a rule with no rate: ranked as its share
    /// of the bill when the amount is known.
    var fixedTHB: Double?
    var minSpendPerTxn: Double?
    var capGroupId: String?
    var validFrom: Date?
    var validTo: Date?
    /// Calendar weekdays the rule applies on (1 Sunday … 7 Saturday); nil on every day.
    var weekdays: [Int]?
    var requiresRegistration: Bool = false
    /// true: the reward is had by redeeming points (points for cashback credit), not earned by the spend.
    /// nil on rules fetched before this was asked.
    var redeemsPoints: Bool?
    var note: String = ""
    /// The promo's own name, as the bank titles it.
    var title: String?
    /// How to register, as the bank states it (SMS keyword and number, app, website).
    var registrationHow: String?
    /// The full terms as Markdown: bold section lines, "• " items, and "[n]" links to the pages they came from.
    var details: String?
    var sourceURL: String?
    var status: RuleStatus = .approved
}

/// What the last promo fetch for one card found out about its sources.
struct CardFetchInfo: Codable, Equatable {
    var month: String
    var sources: [PromoSource]
    var searchSuggestionsHTML: String?
}

struct CapGroup: Identifiable, Codable, Equatable {
    var id: String
    var cardId: UUID
    var rewardCapTHB: Double
}

struct PromoSource: Equatable, Codable {
    let title: String
    let uri: String
}

/// One card's fetched promo data, awaiting review.
struct PromoFetch: Equatable {
    let cardId: UUID
    var rules: [CardRule]
    var capGroups: [CapGroup]
    var statementDay: Int?
    var pointValueTHB: Double?
    var sources: [PromoSource]
    var searchSuggestionsHTML: String?
    /// The card's own page on the bank's site, when the model named one among the pages read in full.
    var cardPage: String?
    /// The bank's page listing its current card promotions, when the model named one among the pages read in full.
    var promotionsPage: String?
    /// Rules whose `spend_category` was unknown and mapped to `.other`; the review screen flags them.
    var unknownCategoryRuleIds: Set<UUID> = []
    /// Rules whose `kind` was unknown and mapped to `.info`.
    var unknownKindRuleIds: Set<UUID> = []
}
