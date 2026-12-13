//
//  PromoLineTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

struct PromoLineTests {
    let cardId = UUID()
    let now = PromoLineTests.bangkok(2026, 12, 12)

    static func bangkok(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        return c.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func rule(_ kind: RuleKind = .promo, _ cat: SpendCategory = .grocery, merchants: [String] = [],
                      reward: Reward? = .cashbackPercent(5)) -> CardRule {
        CardRule(cardId: cardId, kind: kind, spendCategory: cat, merchants: merchants, reward: reward)
    }

    @Test func amount_discount() {
        #expect(PromoLine.amount(rule(reward: .discountPercent(10))) == PromoLine.Amount(value: "10%", per: "ส่วนลด"))
    }

    @Test func days_oneDayByName_severalShortMondayFirst() {
        #expect(PromoLine.days([6]) == "เฉพาะวันศุกร์")
        #expect(PromoLine.days([1, 7]) == "เฉพาะวัน ส. อา.")
        var r = rule()
        r.weekdays = [6]
        #expect(PromoLine.make(r, capGroups: [], now: now).condition.contains("เฉพาะวันศุกร์"))
    }

    @Test func redemption_isSaidInTheCondition() {
        var r = rule()
        r.redeemsPoints = true
        #expect(PromoLine.make(r, capGroups: [], now: now).condition.contains("ต้องแลกคะแนน"))
    }

    @Test func points_findsSmallestWholeStep() {
        #expect(PromoLine.points(0.12) == PromoLine.Amount(value: "3 แต้ม", per: "ทุก 25฿"))
        #expect(PromoLine.points(1.0 / 15) == PromoLine.Amount(value: "1 แต้ม", per: "ทุก 15฿"))
        #expect(PromoLine.points(0.04) == PromoLine.Amount(value: "1 แต้ม", per: "ทุก 25฿"))
        #expect(PromoLine.points(2) == PromoLine.Amount(value: "2 แต้ม", per: "ทุก 1฿"))
    }

    @Test func points_fallsBackToPer100() {
        #expect(PromoLine.points(0.037) == PromoLine.Amount(value: "3.7 แต้ม", per: "ทุก 100฿"))
    }

    @Test func reward_cashbackAndPointsWithProgram() {
        #expect(PromoLine.make(rule(reward: .cashbackPercent(15)), capGroups: [], now: now).amount
                == PromoLine.Amount(value: "15%", per: "เงินคืน"))
        var r = rule(reward: .pointsPerTHB(0.12))
        r.pointsProgram = "The 1"
        #expect(PromoLine.make(r, capGroups: [], now: now).amount == PromoLine.Amount(value: "3 แต้ม", per: "The 1 ทุก 25฿"))
        #expect(PromoLine.make(rule(.info, reward: nil), capGroups: [], now: now).amount == nil)
    }

    @Test func place_namesMerchantsOrCategory() {
        #expect(PromoLine.make(rule(.base, .other), capGroups: [], now: now).place == "ร้านอื่นทั้งหมด")
        #expect(PromoLine.make(rule(.promo, .other), capGroups: [], now: now).place == "อื่นๆ")
        #expect(PromoLine.make(rule(.promo, .dining), capGroups: [], now: now).place == "อาหาร")
        let many = PromoLine.make(rule(merchants: ["Shopee", "Lazada", "TikTok"]), capGroups: [], now: now)
        #expect(many.place == "Shopee, Lazada")
        #expect(many.condition == "และอีก 1 ร้าน")
    }

    @Test func place_infoWithoutMerchantsUsesNote() {
        var r = rule(.info, .other, reward: nil)
        r.note = "ใช้จ่ายครบ 20,000 รับ 500"
        let line = PromoLine.make(r, capGroups: [], now: now)
        #expect(line.place == "ใช้จ่ายครบ 20,000 รับ 500")
        #expect(line.condition == "")
    }

    @Test func place_infoWithTitleUsesTitle_noteBecomesCondition() {
        var r = rule(.info, .other, reward: nil)
        r.title = "CardX JCB Super & Dining Surprise"
        r.note = "รับเงินคืน 200 บาท/เดือน\n• ต้องใช้จ่ายทั้งสองหมวด"
        let line = PromoLine.make(r, capGroups: [], now: now)
        #expect(line.place == "CardX JCB Super & Dining Surprise")
        #expect(line.condition == "รับเงินคืน 200 บาท/เดือน")
        var noRate = rule(.promo, .grocery, reward: nil)
        noRate.title = "CardX JCB Super & Dining Surprise"
        #expect(PromoLine.make(noRate, capGroups: [], now: now).place == "CardX JCB Super & Dining Surprise")
        noRate.reward = .cashbackPercent(5)
        #expect(PromoLine.make(noRate, capGroups: [], now: now).place == "ซูเปอร์มาร์เก็ต")
    }

    @Test func condition_ordersPieces() {
        var r = rule(merchants: ["Grab"])
        r.requiresRegistration = true
        r.stacksOnBase = true
        r.minSpendPerTxn = 500
        r.capGroupId = "g"
        r.validTo = Self.bangkok(2026, 12, 25)
        let line = PromoLine.make(r, capGroups: [CapGroup(id: "g", cardId: cardId, rewardCapTHB: 300)], now: now)
        #expect(line.needsRegistration)
        #expect(line.condition == "บวกจากปกติ · ขั้นต่ำ 500฿/ครั้ง · สูงสุด 300฿/รอบ · ถึง 25/12")
    }

    @Test func condition_hidesMonthEndAndFallsBackToNote() {
        var r = rule(merchants: ["Grab"])
        r.validTo = Self.bangkok(2026, 12, 31)
        r.note = "จ่ายผ่านแอป"
        #expect(PromoLine.make(r, capGroups: [], now: now).condition == "จ่ายผ่านแอป")
    }

    @Test func cardSubline_kindAndStatementDay() {
        var card = CreditCard(name: "X", searchName: "X")
        card.statementDay = 25
        var base = rule(.base, .other, reward: .pointsPerTHB(1.0 / 15))
        base.pointsProgram = "UOB"
        #expect(PromoLine.cardSubline(card: card, base: base) == "สะสมแต้ม UOB · ตัดรอบวันที่ 25")
        #expect(PromoLine.cardSubline(card: card, base: rule(.base, .other)) == "เงินคืน · ตัดรอบวันที่ 25")
        #expect(PromoLine.cardSubline(card: CreditCard(name: "X", searchName: "X"), base: nil) == nil)
    }

    @Test func cardRule_oldDataDecodesWithoutProgram() throws {
        let old = try JSONEncoder().encode(rule())
        var json = try JSONSerialization.jsonObject(with: old) as! [String: Any]
        json.removeValue(forKey: "pointsProgram")
        let decoded = try JSONDecoder().decode(CardRule.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.pointsProgram == nil)
    }

    @Test func parse_readsPointsProgram() throws {
        let json = """
        {"rules":[{"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"grocery","merchants":["Tops"],
          "points":0.12,"points_program":"The 1"}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: now)
        #expect(f.rules[0].pointsProgram == "The 1")
    }

    @Test func perk_namesTheGiftAndItsMinimumAgainstTheBill() {
        var r = rule(.info, .dining, merchants: ["ISSHIN"], reward: nil)
        r.title = "JCB Crown Dining"
        r.minSpendPerTxn = 1500
        #expect(PromoLine.perk(r, amount: nil) == "ของแถมที่ร้านนี้: JCB Crown Dining · ขั้นต่ำ 1,500฿")
        #expect(PromoLine.perk(r, amount: 1400) == "ของแถมที่ร้านนี้: JCB Crown Dining · ขาดอีก 100฿")
        #expect(PromoLine.perk(r, amount: 1600) == "ของแถมที่ร้านนี้: JCB Crown Dining · ยอดนี้ได้สิทธิ์")
        r.minSpendPerTxn = nil
        r.title = nil
        r.note = "• รับฟรีขนมหวาน 1 จาน\n• เฉพาะทานที่ร้าน"
        #expect(PromoLine.perk(r, amount: nil) == "ของแถมที่ร้านนี้: รับฟรีขนมหวาน 1 จาน")
    }
}
