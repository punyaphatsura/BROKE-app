//
//  CardAnswerTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

private func card(_ name: String) -> CreditCard {
    CreditCard(name: name, searchName: name)
}

private func option(_ card: CreditCard, reward: Reward = .cashbackPercent(5), rate: Double = 5,
                    merchants: [String] = [], validTo: Date? = nil, capGroupId: String? = nil,
                    capLeft: Double? = nil, registration: Bool = false) -> CardRewards.CardOption {
    let rule = CardRule(cardId: card.id, kind: .promo, spendCategory: .dining, merchants: merchants, reward: reward,
                        capGroupId: capGroupId, validTo: validTo, requiresRegistration: registration)
    return CardRewards.CardOption(card: card, rule: rule, ratePercent: rate, capLeftTHB: capLeft)
}

private func rec(_ options: [CardRewards.CardOption], lowerTier: CardRewards.CardOption? = nil,
                 minSpend: Double? = nil) -> CardRewards.CategoryRecommendation {
    CardRewards.CategoryRecommendation(id: "dining", spendCategory: .dining, merchants: [], options: options,
                                       lowerTier: lowerTier, minSpendForTop: minSpend)
}

struct CardAnswerTests {

    @Test func make_cashbackCapped() {
        var c = Calendar(identifier: .gregorian); c.timeZone = .current
        let to = c.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 12))
        let top = option(card("KTC Digital Platinum Mastercard"), merchants: ["Starbucks"], validTo: to,
                         capGroupId: "g", capLeft: 180)
        let a = CardAnswer.make(rec([top]), usage: .init(earned: ["g": 120], asOf: nil),
                                capGroups: [CapGroup(id: "g", cardId: top.card.id, rewardCapTHB: 300)])!
        #expect(a.cardName == "KTC Digital Platinum")
        #expect(a.rateText == "5%")
        #expect(a.rewardKind == "เงินคืน")
        #expect(a.detail == "Starbucks · ถึง 31/12")
        #expect(a.capText == "ได้คืนแล้ว 120฿ / เหลืออีก 180฿ ในรอบนี้")
        #expect(a.backupText == nil)
        #expect(a.capFraction == 0.4)
    }

    @Test func make_backupAndMinSpend() {
        let second = option(card("UOB One Credit Card"), rate: 2)
        let capped = option(card("KTC Digital Platinum Mastercard"), capGroupId: "g", capLeft: 180)
        let a = CardAnswer.make(rec([capped, second], lowerTier: second, minSpend: 500),
                                usage: .init(earned: [:], asOf: nil), capGroups: [])!
        #expect(a.backupText == "ถ้าเต็มแล้ว ใช้ UOB One 2%")
        let uncapped = CardAnswer.make(rec([option(card("KTC Digital Platinum Mastercard")), second]),
                                       usage: .init(earned: [:], asOf: nil), capGroups: [])!
        #expect(uncapped.backupText == nil)
        #expect(a.minSpendText == "ขั้นต่ำ 500฿ ต่อครั้ง · ต่ำกว่านั้นใช้ UOB One 2%")
    }

    @Test func make_pointsUncapped() {
        let top = option(card("X Card"), reward: .pointsPerTHB(1), rate: 1, registration: true)
        let a = CardAnswer.make(rec([top]), usage: .init(earned: [:], asOf: nil), capGroups: [])!
        #expect(a.rewardKind == "แต้ม")
        #expect(a.capText == nil)
        #expect(a.detail == nil)
        #expect(a.requiresRegistration)
    }

    @Test func make_emptyOptionsIsNil() {
        #expect(CardAnswer.make(rec([]), usage: .init(earned: [:], asOf: nil), capGroups: []) == nil)
    }

    @Test func pillOrder_matchesSpec() {
        #expect(CardAnswer.pillOrder.map(\.thaiName) == ["อาหาร", "เดินทาง", "น้ำมัน", "ออนไลน์", "ซูเปอร์มาร์เก็ต",
                                                       "ห้างสรรพสินค้า", "บันเทิง", "ท่องเที่ยว", "ต่างประเทศ", "อื่นๆ"])
    }

    @Test func make_carriesArtAsset() {
        let a = CardAnswer.make(rec([option(card("UOB One Credit Card"))]), usage: .init(earned: [:], asOf: nil),
                                capGroups: [])!
        #expect(a.artAsset == "card_uob_one")
    }

    @Test func make_noArtForUnknownCard() {
        let a = CardAnswer.make(rec([option(card("Foo"))]), usage: .init(earned: [:], asOf: nil), capGroups: [])!
        #expect(a.artAsset == nil)
    }
}
