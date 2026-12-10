//
//  CardFormatTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

private func makeStore() -> CardStore {
    CardStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
}

private func rule(_ card: CreditCard, kind: RuleKind = .promo, reward: Reward? = .cashbackPercent(5)) -> CardRule {
    CardRule(cardId: card.id, kind: kind, spendCategory: .dining, reward: reward)
}

@MainActor
struct CardFormatTests {

    @Test func describe_appendsValidTo() {
        let card = makeStore().cards[0]
        var r = rule(card)
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        r.validTo = c.date(from: DateComponents(year: 2026, month: 12, day: 31))
        #expect(CardFormat.describe(r, card: card) == "โปร · อาหาร · เงินคืน 5% · ถึง 31/12")
    }

    @Test func num_roundsToTwoDecimals_trimsZeros() {
        #expect(CardFormat.num(0.07) == "0.07")
        #expect(CardFormat.num(1) == "1")
        #expect(CardFormat.num(0.1 + 0.2) == "0.3")
        #expect(CardFormat.num(0.0666666) == "0.07")
        #expect(CardFormat.num(1.5) == "1.5")
        let card = makeStore().cards[0]
        #expect(CardFormat.describe(rule(card, reward: .pointsPerTHB(0.0700000001)), card: card) == "โปร · อาหาร · x0.07 แต้ม/บาท")
    }

    @Test func describe_formatsThaiLine() {
        let card = makeStore().cards[0]
        var r = rule(card)
        r.stacksOnBase = true
        r.minSpendPerTxn = 500
        r.requiresRegistration = true
        r.capGroupId = "g"
        let caps = [CapGroup(id: "g", cardId: card.id, rewardCapTHB: 300)]
        #expect(CardFormat.describe(r, card: card, capGroups: caps)
                == "โปร · อาหาร · เงินคืน 5% เพิ่มจากปกติ · สูงสุด 300฿/รอบ · ขั้นต่ำ 500฿ · ต้องลงทะเบียน")
        var p = rule(card, reward: .pointsPerTHB(2)); p.spendCategory = .online; p.merchants = ["Shopee", "Lazada"]
        #expect(CardFormat.describe(p, card: card) == "โปร · Shopee, Lazada · x2 แต้ม/บาท")
        let base = rule(card, kind: .base)
        #expect(CardFormat.describe(base, card: card) == "ปกติ · อาหาร · เงินคืน 5%")
        let i = rule(card, kind: .info, reward: nil)
        var info = i; info.note = "ใช้ครบ 3,000 รับ 300"
        #expect(CardFormat.describe(info, card: card) == "ใช้ครบ 3,000 รับ 300")
    }
}
