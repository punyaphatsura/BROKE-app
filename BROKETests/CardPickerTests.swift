//
//  CardPickerTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

struct JevClientTests {
    private func client(status: Int = 200, body: String, captured: Box? = nil, key: String = "k") -> JevClient {
        JevClient(apiKey: key) { request in
            captured?.request = request
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    final class Box { var request: URLRequest? }

    @Test func nouls_sendsRequestAndReadsAnswers() async throws {
        let box = Box()
        let reply = #"{"model":"jev-1.14.0","answers":{"a":{"type":"noul","noul":0.91}},"usage":{"input_tokens":10,"output_tokens":1}}"#
        let answers = try await client(body: reply, captured: box).nouls(
            state: .object(["shop": .object(["name": .string("Tops")])]),
            questions: ["a": JevNoul(instructions: .string("Is it?"))])
        #expect(answers == ["a": 0.91])
        let request = try #require(box.request)
        #expect(request.url?.absoluteString == "https://api.typesafe.ai/v1/systemone")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer k")
        let sent = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        #expect(sent["model"] as? String == "jev-latest")
        let q = (sent["questions"] as! [String: Any])["a"] as! [String: Any]
        #expect(q["type"] as? String == "noul")
        #expect(q["instructions"] as? String == "Is it?")
    }

    @Test func nouls_httpErrorThrows() async {
        await #expect(throws: JevClient.Failure.self) {
            try await client(status: 401, body: "{}").nouls(state: .string("x"), questions: ["a": JevNoul(instructions: .string("?"))])
        }
    }

    @Test func nouls_missingKeyThrowsWithoutSending() async {
        let box = Box()
        await #expect(throws: JevClient.Failure.self) {
            try await client(body: "{}", captured: box, key: "").nouls(state: .string("x"), questions: ["a": JevNoul(instructions: .string("?"))])
        }
        #expect(box.request == nil)
    }
}

private let pickOne = CreditCard(name: "UOB One", searchName: "one")
private let pickPref: CreditCard = { var c = CreditCard(name: "UOB Preferred", searchName: "pref"); c.pointValueTHB = 0.075; return c }()
private let pickJcb: CreditCard = { var c = CreditCard(name: "CardX JCB", searchName: "jcb"); c.pointValueTHB = 1; return c }()

struct CardPickerTests {
    let now: Date = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        return c.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 12))!
    }()
    var one: CreditCard { pickOne }
    var pref: CreditCard { pickPref }
    var jcb: CreditCard { pickJcb }
    let tops = ShopMatch(merchant: "Tops", category: .grocery, isGuess: false, memoryKey: "tops")
    let noUsage = CardRewards.CapUsage(earned: [:], asOf: nil)

    private func rule(_ card: CreditCard, _ kind: RuleKind, _ cat: SpendCategory = .other, merchants: [String] = [],
                      _ reward: Reward? = .cashbackPercent(1)) -> CardRule {
        CardRule(cardId: card.id, kind: kind, spendCategory: cat, merchants: merchants, reward: reward)
    }

    let topsRules: [CardRule]

    init() {
        var topsPromo = CardRule(cardId: pickPref.id, kind: .promo, spendCategory: .grocery, merchants: ["Tops", "Tops daily"],
                                 reward: .pointsPerTHB(0.08))
        topsPromo.stacksOnBase = true
        topsRules = [
            CardRule(cardId: pickOne.id, kind: .base, spendCategory: .other, reward: .cashbackPercent(1)),
            CardRule(cardId: pickPref.id, kind: .base, spendCategory: .other, reward: .pointsPerTHB(1.0 / 15)),
            topsPromo,
            CardRule(cardId: pickJcb.id, kind: .base, spendCategory: .other, reward: .pointsPerTHB(0.04)),
        ]
    }

    private func pick(_ rules: [CardRule], answers: [String: Double], shop: ShopMatch? = nil, pinned: UUID? = nil,
                      capGroups: [CapGroup] = [], usage: CardRewards.CapUsage? = nil) -> CardPicker.Pick {
        CardPicker.pick(shop: shop ?? tops, answers: answers, cards: [one, pref, jcb], rules: rules,
                        capGroups: capGroups, usage: usage ?? noUsage, pinnedCardId: pinned, date: now)
    }

    @Test func questions_oneNoulPerMerchantRuleAndPerCategory() {
        let kbankGrocery = rule(one, .base, .grocery)
        let overseas = rule(jcb, .promo, .overseas, .cashbackPercent(3))
        var hidden = rule(one, .promo, merchants: ["Grab"])
        hidden.status = .hidden
        let rules = topsRules + [kbankGrocery, rule(jcb, .base, .grocery), overseas, hidden]
        let qs = CardPicker.questions(shop: tops, cards: [one, pref, jcb], rules: rules, date: now)
        #expect(Set(qs.keys) == [CardPicker.merchantId(topsRules[2]), CardPicker.categoryId(.grocery)])
        #expect(CardPicker.state(tops) == .object(["shop": .object(["name": .string("Tops"), "kind": .string("ซูเปอร์มาร์เก็ต")])]))
    }

    @Test func tops_merchantPromoBeatsHigherEverydayRates() {
        let p = pick(topsRules, answers: [CardPicker.merchantId(topsRules[2]): 0.98])
        #expect(p.top?.card == pref)
        #expect(p.top?.rule == topsRules[2])
        #expect(p.top?.tier == .merchant)
        #expect(p.others.map(\.card.name) == ["CardX JCB", "UOB One"])
        #expect(p.others.allSatisfy { $0.tier == .everyday && $0.isSure })
    }

    @Test func maybeAnswerListedAfterSureOnes_neverOnTop() {
        let p = pick(topsRules, answers: [CardPicker.merchantId(topsRules[2]): 0.5])
        #expect(p.top?.card == jcb)
        #expect(p.others.last?.rule == topsRules[2])
        #expect(p.others.last?.isSure == false)
        #expect(!p.others.contains { $0.card == pref && $0.isSure && $0.tier == .merchant })
    }

    @Test func noAnswer_promoDropped() {
        let p = pick(topsRules, answers: [CardPicker.merchantId(topsRules[2]): 0.1])
        #expect(!([p.top].compactMap { $0 } + p.others).contains { $0.rule == topsRules[2] })
    }

    @Test func categoryRuleUsesCategoryAnswer_overseasUsesShopCategory() {
        let grocery = rule(one, .base, .grocery, .cashbackPercent(3))
        let abroad = rule(jcb, .promo, .overseas, .cashbackPercent(5))
        let rules = topsRules + [grocery, abroad]
        let p = pick(rules, answers: [CardPicker.categoryId(.grocery): 0.9])
        #expect(p.top?.rule == grocery)
        #expect(p.top?.tier == .category)
        #expect(!p.others.contains { $0.rule == abroad })
        let away = ShopMatch(merchant: "Don Quijote", category: .overseas, isGuess: true, memoryKey: "d")
        #expect(pick(rules, answers: [:], shop: away).top?.rule == abroad)
    }

    @Test func pinnedCardOnTop() {
        let p = pick(topsRules, answers: [CardPicker.merchantId(topsRules[2]): 0.98], pinned: one.id)
        #expect(p.isPinned)
        #expect(p.top?.card == one)
        #expect(p.others.first?.card == pref)
    }

    @Test func unknownPointValueSortsLastInTier() {
        var noValue = jcb
        noValue.pointValueTHB = nil
        let p = CardPicker.pick(shop: tops, answers: [:], cards: [noValue, one], rules: topsRules,
                                capGroups: [], usage: noUsage, pinnedCardId: nil, date: now)
        #expect(p.top?.card == one)
        #expect(p.others.first?.card.id == noValue.id)
    }

    @Test func pickerOrder_matchesSpec() {
        #expect(SpendCategory.pickerOrder.map(\.thaiName) == ["อาหาร", "เดินทาง", "น้ำมัน", "ออนไลน์", "ซูเปอร์มาร์เก็ต",
                                                             "ห้างสรรพสินค้า", "บันเทิง", "ท่องเที่ยว", "ต่างประเทศ", "อื่นๆ"])
    }

    @Test func exhaustedCapExcluded() {
        var capped = topsRules[2]
        capped.capGroupId = "g"
        let rules = [topsRules[0], topsRules[1], capped]
        let usage = CardRewards.CapUsage(earned: ["g": 100], asOf: nil)
        let p = pick(rules, answers: [CardPicker.merchantId(capped): 0.98],
                     capGroups: [CapGroup(id: "g", cardId: pref.id, rewardCapTHB: 100)], usage: usage)
        #expect(p.top?.card == one)
    }
}

@MainActor
struct CardPinTests {
    @Test func pin_savedPerNormalizedMerchant_andPersists() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = CardStore(defaults: defaults)
        let id = store.cards[0].id
        store.pin(id, merchant: "  Tops ")
        #expect(store.pinnedCard(for: "tops") == id)
        #expect(CardStore(defaults: defaults).pinnedCard(for: "TOPS") == id)
        #expect(store.pinnedCard(for: "Lotus's") == nil)
    }
}
