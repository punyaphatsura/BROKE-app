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
private let pickJcb: CreditCard = { var c = CreditCard(name: "CardX JCB", searchName: "jcb"); c.pointValueTHB = 0.1; return c }()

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
                      capGroups: [CapGroup] = [], usage: CardRewards.CapUsage? = nil, amount: Double? = nil) -> CardPicker.Pick {
        CardPicker.pick(shop: shop ?? tops, answers: answers, cards: [one, pref, jcb], rules: rules,
                        capGroups: capGroups, usage: usage ?? noUsage, pinnedCardId: pinned, amount: amount, date: now)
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
        var yume = ShopMatch(merchant: "Kappo Yume", category: .dining, isGuess: true, memoryKey: "kappo yume")
        yume.about = "Japanese omakase restaurant"
        #expect(CardPicker.state(yume) == .object(["shop": .object([
            "name": .string("Kappo Yume"), "kind": .string("อาหาร"), "about": .string("Japanese omakase restaurant")])]))
    }

    // MARK: - Perks: a gift at a named shop, ranked after promo cashback and before promo points

    private var crownDish: CardRule {
        var r = CardRule(cardId: pickJcb.id, kind: .info, spendCategory: .dining, merchants: ["ISSHIN", "KAPPO YUME"], reward: nil)
        r.title = "JCB Crown Dining"
        r.minSpendPerTxn = 1500
        return r
    }

    @Test func questions_askAboutAPerkThatNamesShops_only() {
        var categoryPerk = CardRule(cardId: pickJcb.id, kind: .info, spendCategory: .dining, reward: nil)
        categoryPerk.title = "Super & Dining"
        let perk = crownDish
        let qs = CardPicker.questions(shop: tops, cards: [one, pref, jcb], rules: topsRules + [perk, categoryPerk], date: now)
        #expect(qs[CardPicker.merchantId(perk)] != nil)
        #expect(qs[CardPicker.merchantId(categoryPerk)] == nil)
    }

    @Test func pick_ranksASureGiftBelowRatedPromos_aboveEverydayRates_andAttachesItToItsCard() {
        let perk = crownDish
        let answers = [CardPicker.merchantId(perk): 0.95, CardPicker.merchantId(topsRules[2]): 0.98]
        let p = pick(topsRules + [perk], answers: answers, amount: 1600)
        #expect(p.perks[jcb.id] == perk)
        #expect(p.perks.count == 1)
        #expect(p.top?.rule == topsRules[2])
        #expect(p.others.first?.rule == perk)
        // Without a bill the gift's minimum is unsure, so it waits below the sure options.
        let unsure = pick(topsRules + [perk], answers: answers)
        #expect(unsure.top?.rule == topsRules[2])
        #expect(unsure.others.last?.rule == perk)
    }

    @Test func pick_leavesOutUnsureHiddenAndExpiredPerks() {
        let perk = crownDish
        var hidden = perk
        hidden.status = .hidden
        var expired = perk
        expired.validTo = Calendar.current.date(byAdding: .day, value: -2, to: now)
        #expect(pick(topsRules + [perk], answers: [CardPicker.merchantId(perk): 0.5]).perks.isEmpty)
        #expect(pick(topsRules + [perk], answers: [CardPicker.merchantId(perk): 0.95]).perks[jcb.id] == perk)
        #expect(pick(topsRules + [hidden], answers: [CardPicker.merchantId(hidden): 0.95]).perks.isEmpty)
        #expect(pick(topsRules + [expired], answers: [CardPicker.merchantId(expired): 0.95]).perks.isEmpty)
    }

    @Test func detailRule_isThePerk_whenTheCardOnlyMatchesOnItsEverydayRate() throws {
        let perk = crownDish
        let p = pick(topsRules + [perk], answers: [CardPicker.merchantId(perk): 0.95, CardPicker.merchantId(topsRules[2]): 0.98],
                     amount: 300)
        let jcbOption = try #require(p.others.first { $0.card == jcb })
        #expect(jcbOption.tier == .everyday)
        #expect(p.detailRule(for: jcbOption) == perk)
        let top = try #require(p.top)
        #expect(p.detailRule(for: top) == topsRules[2])
    }

    @Test func tops_merchantPromoBeatsHigherEverydayRates() {
        let p = pick(topsRules, answers: [CardPicker.merchantId(topsRules[2]): 0.98])
        #expect(p.top?.card == pref)
        #expect(p.top?.rule == topsRules[2])
        #expect(p.top?.tier == .merchant)
        #expect(p.others.map(\.card.name) == ["UOB One", "CardX JCB"])
        #expect(p.others.allSatisfy { $0.tier == .everyday && $0.isSure })
    }

    @Test func maybeAnswerListedAfterSureOnes_neverOnTop() {
        let p = pick(topsRules, answers: [CardPicker.merchantId(topsRules[2]): 0.5])
        #expect(p.top?.card == one)
        #expect(p.others.last?.rule == topsRules[2])
        #expect(p.others.last?.isSure == false)
        #expect(!p.others.contains { $0.card == pref && $0.isSure && $0.tier == .merchant })
    }

    @Test func redemptionPromo_listedLast_belowUnsureOptions_neverOnTop() {
        var friday = rule(one, .promo, .entertainment, .cashbackPercent(50))
        friday.redeemsPoints = true
        let p = pick(topsRules + [friday], answers: [CardPicker.categoryId(.entertainment): 0.95,
                                                     CardPicker.merchantId(topsRules[2]): 0.5])
        #expect(p.top?.card == one)
        #expect(p.top?.rule.kind == .base)
        #expect(p.others.last?.rule == friday)
        #expect(p.others.dropLast().last?.rule == topsRules[2])
    }

    @Test func pick_ordersDiscount_promo_gift_everyday_pointsAndCashbackByBahtValue() {
        let cards: [CreditCard] = (1...6).map { var c = CreditCard(name: "C\($0)", searchName: "c\($0)"); c.pointValueTHB = 1; return c }
        let discount = CardRule(cardId: cards[5].id, kind: .promo, spendCategory: .grocery, merchants: ["Tops"], reward: .discountPercent(1))
        let promoPoints = CardRule(cardId: cards[2].id, kind: .promo, spendCategory: .grocery, merchants: ["Tops"], reward: .pointsPerTHB(0.1))
        var gift = CardRule(cardId: cards[3].id, kind: .info, spendCategory: .grocery, merchants: ["Tops"], reward: nil)
        gift.title = "ถุงผ้า"
        let rules = [
            CardRule(cardId: cards[0].id, kind: .base, spendCategory: .other, reward: .pointsPerTHB(0.05)),
            CardRule(cardId: cards[1].id, kind: .base, spendCategory: .other, reward: .cashbackPercent(1)),
            promoPoints, gift,
            CardRule(cardId: cards[4].id, kind: .promo, spendCategory: .grocery, reward: .cashbackPercent(2)),
            discount,
        ]
        let answers = [CardPicker.merchantId(discount): 0.9, CardPicker.merchantId(promoPoints): 0.9,
                       CardPicker.merchantId(gift): 0.9, CardPicker.categoryId(.grocery): 0.9]
        let p = CardPicker.pick(shop: tops, answers: answers, cards: cards, rules: rules, capGroups: [], usage: noUsage,
                                pinnedCardId: nil, date: now)
        // Points at 1฿ each: the 0.1 promo is 10%, above the 2% cashback promo; the 0.05 base is 5%, above the 1% base.
        #expect(([p.top].compactMap { $0 } + p.others).map(\.card.name) == ["C6", "C3", "C5", "C4", "C1", "C2"])
    }

    @Test func pick_aFixedAmountOff_ranksAsItsShareOfTheBill() {
        let cards: [CreditCard] = (1...3).map { CreditCard(name: "C\($0)", searchName: "c\($0)") }
        var hundredOff = CardRule(cardId: cards[0].id, kind: .info, spendCategory: .grocery, merchants: ["Tops"], reward: nil)
        hundredOff.fixedTHB = 100
        hundredOff.minSpendPerTxn = 1500
        let rules = [hundredOff,
                     CardRule(cardId: cards[1].id, kind: .promo, spendCategory: .grocery, merchants: ["Tops"], reward: .discountPercent(4)),
                     CardRule(cardId: cards[2].id, kind: .promo, spendCategory: .grocery, merchants: ["Tops"], reward: .discountPercent(6))]
        let answers = Dictionary(uniqueKeysWithValues: rules.map { (CardPicker.merchantId($0), 0.9) })
        func order(_ amount: Double?) -> [String] {
            let p = CardPicker.pick(shop: tops, answers: answers, cards: cards, rules: rules, capGroups: [], usage: noUsage,
                                    pinnedCardId: nil, amount: amount, date: now)
            return ([p.top].compactMap { $0 } + p.others).map(\.card.name)
        }
        // 100 off 2,000 is 5%: between the 6% and the 4% discounts.
        #expect(order(2000) == ["C3", "C1", "C2"])
        let top = CardPicker.pick(shop: tops, answers: answers, cards: cards, rules: rules, capGroups: [], usage: noUsage,
                                  pinnedCardId: nil, amount: 2000, date: now).others.first
        #expect(top?.group == .discount)
        #expect(abs((top?.value ?? 0) - 5) < 1e-9)
    }

    @Test func pick_withinAKind_higherRateFirst_thenTheLowerCapFirst() {
        let cards: [CreditCard] = (1...4).map { CreditCard(name: "C\($0)", searchName: "c\($0)") }
        func cashback(_ i: Int, _ percent: Double, cap: String? = nil) -> CardRule {
            var r = CardRule(cardId: cards[i].id, kind: .promo, spendCategory: .grocery, merchants: ["Tops"], reward: .cashbackPercent(percent))
            r.capGroupId = cap
            return r
        }
        let rules = [cashback(0, 5, cap: "a"), cashback(1, 5), cashback(2, 5, cap: "b"), cashback(3, 10)]
        let groups = [CapGroup(id: "a", cardId: cards[0].id, rewardCapTHB: 100), CapGroup(id: "b", cardId: cards[2].id, rewardCapTHB: 300)]
        let answers = Dictionary(uniqueKeysWithValues: rules.map { (CardPicker.merchantId($0), 0.9) })
        let p = CardPicker.pick(shop: tops, answers: answers, cards: cards, rules: rules, capGroups: groups, usage: noUsage,
                                pinnedCardId: nil, date: now)
        #expect(([p.top].compactMap { $0 } + p.others).map(\.card.name) == ["C4", "C1", "C3", "C2"])
    }

    @Test func pick_leavesOutAPromoForOtherDaysOfTheWeek() {
        // `now` is Saturday 12 Dec 2026.
        var friday = rule(one, .promo, .grocery, merchants: ["Tops"], .cashbackPercent(20))
        friday.weekdays = [6]
        var weekend = friday
        weekend.id = UUID()
        weekend.weekdays = [7, 1]
        let p = pick(topsRules + [friday, weekend], answers: [CardPicker.merchantId(friday): 0.95, CardPicker.merchantId(weekend): 0.95])
        #expect(p.top?.rule == weekend)
        #expect(!p.others.contains { $0.rule == friday })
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

    // MARK: Chosen-category and birthday promos (CardX Up2Me)

    private var up2me: CreditCard { var c = CreditCard(name: "CardX Up2Me", searchName: "up2me"); c.pointValueTHB = 0.1; return c }
    private var kbank: CreditCard { CreditCard(name: "KBank Titanium", searchName: "kbank") }
    private let mk = ShopMatch(merchant: "MK Restaurants", category: .dining, isGuess: false, memoryKey: "mk")

    /// Up2Me base 0.4%, 3x on the chosen category (1.2%), 5x on it in the birthday month (2%); KBank 1% dining, 0.25% else.
    private func diningRules(_ up: CreditCard, _ kb: CreditCard) -> (threeX: CardRule, fiveX: CardRule, all: [CardRule]) {
        let threeX = rule(up, .promo, .other, .pointsPerTHB(0.12))
        let fiveX = rule(up, .promo, .other, .pointsPerTHB(0.2))
        return (threeX, fiveX, [rule(up, .base, .other, .pointsPerTHB(0.04)), threeX, fiveX,
                                rule(kb, .base, .dining, .cashbackPercent(1)), rule(kb, .base, .other, .cashbackPercent(0.25))])
    }

    private func diningAnswers(_ r: (threeX: CardRule, fiveX: CardRule, all: [CardRule])) -> [String: Double] {
        [CardPicker.chosenId(r.threeX): 0.9, CardPicker.birthdayId(r.threeX): 0.05,
         CardPicker.chosenId(r.fiveX): 0.93, CardPicker.birthdayId(r.fiveX): 0.81,
         CardPicker.categoryId(.dining): 0.97]
    }

    @Test func questions_askChosenAndBirthdayPerConditionalPromo_andTheChosenCategory() {
        var up = up2me
        up.chosenCategory = .dining
        let r = diningRules(up, kbank)
        let qs = CardPicker.questions(shop: tops, cards: [up], rules: r.all.filter { $0.cardId == up.id }, date: now)
        #expect(Set(qs.keys) == [CardPicker.chosenId(r.threeX), CardPicker.birthdayId(r.threeX),
                                 CardPicker.chosenId(r.fiveX), CardPicker.birthdayId(r.fiveX),
                                 CardPicker.categoryId(.dining)])
    }

    @Test func chosenCategoryPromo_ranksAsThatCategory_andBeatsLowerCategoryRate() {
        var up = up2me
        up.chosenCategory = .dining
        let kb = kbank
        let r = diningRules(up, kb)
        let p = CardPicker.pick(shop: mk, answers: diningAnswers(r), cards: [kb, up], rules: r.all,
                                capGroups: [], usage: noUsage, pinnedCardId: nil, date: now)
        #expect(p.top?.rule == r.threeX)
        #expect(p.top?.tier == .category)
        #expect(p.top?.reason == "โปรหมวดที่เลือกไว้ (อาหาร)")
        #expect(p.others.first?.card.id == kb.id)
        // The birthday-month 5x is only "อาจใช้ได้".
        #expect(p.others.contains { $0.rule == r.fiveX && !$0.isSure })
    }

    @Test func chosenCategoryPromo_notOnTop_whenShopIsAnotherCategory_orNoCategorySet() {
        var up = up2me
        up.chosenCategory = .online
        let kb = kbank
        let r = diningRules(up, kb)
        let p = CardPicker.pick(shop: mk, answers: diningAnswers(r), cards: [kb, up], rules: r.all,
                                capGroups: [], usage: noUsage, pinnedCardId: nil, date: now)
        #expect(p.top?.card.id == kb.id)
        #expect(!p.others.contains { $0.rule == r.threeX })

        let bare = up2me
        let unset = diningRules(bare, kb)
        let q = CardPicker.pick(shop: mk, answers: diningAnswers(unset), cards: [kb, bare], rules: unset.all,
                                capGroups: [], usage: noUsage, pinnedCardId: nil, date: now)
        #expect(q.top?.card.id == kb.id)
        #expect(q.others.contains { $0.card.id == bare.id && $0.tier == .category && !$0.isSure })
    }

    @Test func conditionalPromoWithNoChoiceOrBirthday_staysEveryday() {
        let allSpend = rule(jcb, .promo, .other, .pointsPerTHB(0.08))
        let p = pick(topsRules + [allSpend], answers: [CardPicker.merchantId(topsRules[2]): 0.1,
                                                       CardPicker.chosenId(allSpend): 0.02, CardPicker.birthdayId(allSpend): 0.02])
        #expect(p.top?.rule == allSpend)
        #expect(p.top?.tier == .everyday)
        #expect(p.top?.isSure == true)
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

    private var minSpendTops: [CardRule] {
        var rules = topsRules
        rules[2].minSpendPerTxn = 1000
        return rules
    }

    @Test func minSpendPromo_withoutAmount_isMaybe_notOnTop() {
        let rules = minSpendTops
        let p = pick(rules, answers: [CardPicker.merchantId(rules[2]): 0.98])
        #expect(p.top?.card == one)
        #expect(p.others.last?.rule == rules[2])
        #expect(p.others.last?.isSure == false)
    }

    @Test func minSpendPromo_droppedBelowAmount_onTopAtAmount() {
        let rules = minSpendTops
        let answers = [CardPicker.merchantId(rules[2]): 0.98]
        let below = pick(rules, answers: answers, amount: 300)
        #expect(!([below.top].compactMap { $0 } + below.others).contains { $0.rule == rules[2] })
        let at = pick(rules, answers: answers, amount: 1000)
        #expect(at.top?.rule == rules[2])
        #expect(at.top?.isSure == true)
    }

    @Test func cardWithOnlyAMaybeOption_stillListed() {
        var promo = rule(one, .promo, .grocery, merchants: ["Tops"], .cashbackPercent(10))
        promo.minSpendPerTxn = 500
        let p = pick([topsRules[3], promo], answers: [CardPicker.merchantId(promo): 0.98])
        #expect(p.top?.card == jcb)
        #expect(p.others.map(\.rule) == [promo])
        #expect(p.others.first?.isSure == false)
    }

    @Test func waitingOnAmount_isTheUnsureMinSpendPromo() {
        let rules = minSpendTops
        let answers = [CardPicker.merchantId(rules[2]): 0.98]
        #expect(pick(rules, answers: answers).waitingOnAmount?.rule == rules[2])
        #expect(pick(rules, answers: answers, amount: 1000).waitingOnAmount == nil)
        #expect(pick(topsRules, answers: [CardPicker.merchantId(topsRules[2]): 0.98]).waitingOnAmount == nil)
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
