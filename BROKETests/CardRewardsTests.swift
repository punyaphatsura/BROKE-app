//
//  CardRewardsTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

private let bangkok: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Bangkok")!
    return c
}()

private func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
    bangkok.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

private func card(statementDay: Int? = nil, isActive: Bool = true) -> CreditCard {
    CreditCard(name: "Test Card", searchName: "Test Card", statementDay: statementDay, isActive: isActive)
}

private func rule(_ card: CreditCard, _ kind: RuleKind, _ category: SpendCategory, cashback: Double,
                  merchants: [String] = [], stacks: Bool = false, minSpend: Double? = nil,
                  group: String? = nil, validFrom: Date? = nil, validTo: Date? = nil,
                  status: RuleStatus = .approved) -> CardRule {
    CardRule(cardId: card.id, kind: kind, spendCategory: category, merchants: merchants,
             reward: .cashbackPercent(cashback), stacksOnBase: stacks, minSpendPerTxn: minSpend,
             capGroupId: group, validFrom: validFrom, validTo: validTo, status: status)
}

private func spend(_ card: CreditCard, _ amount: Double, _ date: Date,
                   _ category: SpendCategory = .dining, merchant: String = "") -> CardRewards.CardSpendItem {
    CardRewards.CardSpendItem(cardId: card.id, amount: amount, spendCategory: category, merchant: merchant, date: date)
}

private func rank(_ cards: [CreditCard], _ rules: [CardRule], caps: [CapGroup] = [],
                  earned: [String: Double] = [:]) -> [CardRewards.CategoryRecommendation] {
    CardRewards.rank(cards: cards, rules: rules, capGroups: caps, usage: CardRewards.CapUsage(earned: earned, asOf: nil),
                     date: day(2026, 12, 10), calendar: bangkok)
}

private func row(_ recs: [CardRewards.CategoryRecommendation], _ id: String) -> CardRewards.CategoryRecommendation? {
    recs.first { $0.id == id }
}

struct CardRewardsTests {

    // MARK: spends(from:)

    @Test func spends_subWithoutDate_usesParentDate() {
        let c = card()
        let t = Transaction(amount: 300, description: "x", date: day(2026, 12, 3), type: .expense, source: .manual,
                            categoryId: .food, subTransactions: [
                                SubTransaction(amount: 200, categoryId: .food, note: "noodles", cardId: c.id, spendCategory: .dining),
                                SubTransaction(amount: 100, categoryId: .food, note: "cash"),
                            ])
        let items = CardRewards.spends(from: [t])
        #expect(items.count == 1)
        #expect(items[0].date == day(2026, 12, 3))
        #expect(items[0].cardId == c.id)
        #expect(items[0].amount == 200)
        #expect(items[0].merchant == "noodles")
    }

    @Test func spends_subWithOwnDate_usesSubDate() {
        let c = card()
        let t = Transaction(amount: 200, description: "x", date: day(2026, 12, 3), type: .expense, source: .manual,
                            categoryId: .food, subTransactions: [
                                SubTransaction(amount: 200, categoryId: .food, date: day(2026, 11, 29), cardId: c.id),
                            ])
        #expect(CardRewards.spends(from: [t]).map(\.date) == [day(2026, 11, 29)])
    }

    @Test func spends_noSpendCategory_usesDefaultMap() {
        let c = card()
        let t = Transaction(amount: 200, description: "x", date: day(2026, 12, 3), type: .expense, source: .manual,
                            categoryId: .food, subTransactions: [
                                SubTransaction(amount: 200, categoryId: .food, cardId: c.id),
                            ])
        #expect(CardRewards.spends(from: [t]).map(\.spendCategory) == [.dining])
    }

    @Test func spends_transactionCard_countsTheUnsplitRest() {
        let c = card()
        var whole = Transaction(amount: 500, description: "Shopee", date: day(2026, 12, 3), type: .expense, source: .manual,
                                categoryId: .shopping)
        whole.payment = .card(c.id)
        var split = Transaction(amount: 300, description: "Dinner", date: day(2026, 12, 4), type: .expense, source: .manual,
                                categoryId: .food, subTransactions: [SubTransaction(amount: 200, categoryId: .food)])
        split.payment = .card(c.id)
        var fullySplit = split
        fullySplit.amount = 200
        var cash = whole
        cash.payment = .cash

        let items = CardRewards.spends(from: [whole, split, fullySplit, cash])
        #expect(items.map(\.amount) == [500, 100])
        #expect(items.map(\.spendCategory) == [.online, .dining])
        #expect(items.map(\.merchant) == ["Shopee", "Dinner"])
    }

    // MARK: capPeriod

    @Test func capPeriod_calendarMonth() {
        let p = CardRewards.capPeriod(for: card(), containing: day(2026, 12, 10), calendar: bangkok)
        #expect(p.start == day(2026, 12, 1, 0))
        #expect(p.end == day(2027, 1, 1, 0))
    }

    @Test func capPeriod_statementDay_boundaries() {
        let c = card(statementDay: 25)
        let before = CardRewards.capPeriod(for: c, containing: day(2026, 12, 24, 23), calendar: bangkok)
        #expect(before.start == day(2026, 11, 25, 0))
        #expect(before.end == day(2026, 12, 25, 0))
        let on = CardRewards.capPeriod(for: c, containing: day(2026, 12, 25, 0), calendar: bangkok)
        #expect(on.start == day(2026, 12, 25, 0))
        #expect(on.end == day(2027, 1, 25, 0))
    }

    @Test func capPeriod_statementDay31_clampsToEachMonthLength() {
        let c = card(statementDay: 31)
        let beforeFebEnd = CardRewards.capPeriod(for: c, containing: day(2027, 2, 27), calendar: bangkok)
        #expect(beforeFebEnd.start == day(2027, 1, 31, 0))
        #expect(beforeFebEnd.end == day(2027, 2, 28, 0))
        let onFebEnd = CardRewards.capPeriod(for: c, containing: day(2027, 2, 28, 0), calendar: bangkok)
        #expect(onFebEnd.start == day(2027, 2, 28, 0))
        #expect(onFebEnd.end == day(2027, 3, 31, 0))
        let lateMarch = CardRewards.capPeriod(for: c, containing: day(2027, 3, 30, 23), calendar: bangkok)
        #expect(lateMarch.start == day(2027, 2, 28, 0))
        #expect(lateMarch.end == day(2027, 3, 31, 0))
    }

    @Test func capPeriod_statementDay30_leapFebruary() {
        let p = CardRewards.capPeriod(for: card(statementDay: 30), containing: day(2028, 3, 1), calendar: bangkok)
        #expect(p.start == day(2028, 2, 29, 0))
        #expect(p.end == day(2028, 3, 30, 0))
    }

    // MARK: isValid / ratePercent

    @Test func isValid_inclusiveEndDay() {
        let c = card()
        let r = rule(c, .promo, .dining, cashback: 5, validFrom: day(2026, 12, 1, 0), validTo: day(2026, 12, 31, 0))
        #expect(CardRewards.isValid(r, on: day(2026, 12, 31, 23), calendar: bangkok))
        #expect(!CardRewards.isValid(r, on: day(2027, 1, 1, 0), calendar: bangkok))
        #expect(CardRewards.isValid(r, on: day(2026, 12, 1, 0), calendar: bangkok))
        #expect(!CardRewards.isValid(r, on: day(2026, 11, 30, 23), calendar: bangkok))
    }

    @Test func ratePercent_pointsUsePointValue_nilWithoutIt() {
        var c = card()
        var r = rule(c, .base, .other, cashback: 0)
        r.reward = .pointsPerTHB(0.04)
        #expect(CardRewards.ratePercent(r, card: c) == nil)
        c.pointValueTHB = 0.25
        #expect(abs(CardRewards.ratePercent(r, card: c)! - 1) < 1e-9)
        r.reward = nil
        #expect(CardRewards.ratePercent(r, card: c) == nil)
    }

    // MARK: applicableRules

    @Test func applicable_stackingPromo_returnsPromoAndBase() {
        let c = card()
        let base = rule(c, .base, .dining, cashback: 1)
        let promo = rule(c, .promo, .dining, cashback: 5, stacks: true)
        let other = rule(c, .base, .other, cashback: 0.5)
        let rules = CardRewards.applicableRules(for: spend(c, 100, day(2026, 12, 3)), card: c,
                                                rules: [other, base, promo], exhausted: [], calendar: bangkok)
        #expect(rules == [promo, base])
    }

    @Test func applicable_noCategoryBase_fallsBackToOtherBase() {
        let c = card()
        let other = rule(c, .base, .other, cashback: 0.5)
        let rules = CardRewards.applicableRules(for: spend(c, 100, day(2026, 12, 3), .fuel), card: c,
                                                rules: [other], exhausted: [], calendar: bangkok)
        #expect(rules == [other])
    }

    @Test func applicable_merchantPromo_onlyForThatMerchant() {
        let c = card()
        let base = rule(c, .base, .online, cashback: 1)
        let shopee = rule(c, .promo, .online, cashback: 10, merchants: ["Shopee"])
        let onShopee = CardRewards.applicableRules(for: spend(c, 100, day(2026, 12, 3), .online, merchant: "shopee 11.11"),
                                                   card: c, rules: [base, shopee], exhausted: [], calendar: bangkok)
        #expect(onShopee == [shopee])
        let onLazada = CardRewards.applicableRules(for: spend(c, 100, day(2026, 12, 3), .online, merchant: "lazada"),
                                                   card: c, rules: [base, shopee], exhausted: [], calendar: bangkok)
        #expect(onLazada == [base])
    }

    @Test func applicable_minSpend_excludesSmallSpend() {
        let c = card()
        let base = rule(c, .base, .dining, cashback: 1)
        let promo = rule(c, .promo, .dining, cashback: 5, minSpend: 500)
        #expect(CardRewards.applicableRules(for: spend(c, 499, day(2026, 12, 3)), card: c, rules: [base, promo],
                                            exhausted: [], calendar: bangkok) == [base])
        #expect(CardRewards.applicableRules(for: spend(c, 500, day(2026, 12, 3)), card: c, rules: [base, promo],
                                            exhausted: [], calendar: bangkok) == [promo])
    }

    @Test func applicable_aPromoForSomeDays_onlyOnThoseDays() {
        let c = card()
        let base = rule(c, .base, .dining, cashback: 1)
        var friday = rule(c, .promo, .dining, cashback: 5)
        friday.weekdays = [6]
        // 3 Dec 2026 is a Thursday, 4 Dec a Friday.
        #expect(CardRewards.applicableRules(for: spend(c, 100, day(2026, 12, 3)), card: c, rules: [base, friday],
                                            exhausted: [], calendar: bangkok) == [base])
        #expect(CardRewards.applicableRules(for: spend(c, 100, day(2026, 12, 4)), card: c, rules: [base, friday],
                                            exhausted: [], calendar: bangkok) == [friday])
        #expect(CardRewards.isValid(friday, on: day(2026, 12, 3), calendar: bangkok))
    }

    @Test func applicable_excludesPendingInfoOtherCardAndExhausted() {
        let c = card(), other = card()
        let pending = rule(c, .promo, .dining, cashback: 9, status: .hidden)
        let info = rule(c, .info, .dining, cashback: 8)
        let otherCard = rule(other, .promo, .dining, cashback: 7)
        let capped = rule(c, .promo, .dining, cashback: 6, group: "g")
        let base = rule(c, .base, .dining, cashback: 1)
        let rules = [pending, info, otherCard, capped, base]
        #expect(CardRewards.applicableRules(for: spend(c, 100, day(2026, 12, 3)), card: c, rules: rules,
                                            exhausted: [], calendar: bangkok) == [capped])
        #expect(CardRewards.applicableRules(for: spend(c, 100, day(2026, 12, 3)), card: c, rules: rules,
                                            exhausted: ["g"], calendar: bangkok) == [base])
    }

    // MARK: usage

    @Test func usage_sumsRewardInGroup() {
        let c = card()
        let promo = rule(c, .promo, .dining, cashback: 5, group: "g")
        let caps = [CapGroup(id: "g", cardId: c.id, rewardCapTHB: 300)]
        let u = CardRewards.usage(cards: [c], rules: [promo], capGroups: caps,
                                  spends: [spend(c, 100, day(2026, 12, 2)), spend(c, 100, day(2026, 12, 3))],
                                  now: day(2026, 12, 10), calendar: bangkok)
        #expect(u.earned["g"] == 10)
    }

    @Test func usage_spendOverrunsCap_clampsAtCap() {
        let c = card()
        let base = rule(c, .base, .dining, cashback: 1, group: "b")
        let promo = rule(c, .promo, .dining, cashback: 5, group: "g")
        let caps = [CapGroup(id: "g", cardId: c.id, rewardCapTHB: 10),
                    CapGroup(id: "b", cardId: c.id, rewardCapTHB: 1000)]
        // 300฿ × 5% = 15฿ overruns the 10฿ cap; the later 100฿ spend finds "g" exhausted and earns base.
        let u = CardRewards.usage(cards: [c], rules: [base, promo], capGroups: caps,
                                  spends: [spend(c, 100, day(2026, 12, 5)), spend(c, 300, day(2026, 12, 2))],
                                  now: day(2026, 12, 10), calendar: bangkok)
        #expect(u.earned["g"] == 10)
        #expect(u.earned["b"] == 1)
    }

    @Test func usage_stackingPromo_creditsBothGroups() {
        let c = card()
        let base = rule(c, .base, .dining, cashback: 1, group: "b")
        let promo = rule(c, .promo, .dining, cashback: 5, stacks: true, group: "g")
        let caps = [CapGroup(id: "g", cardId: c.id, rewardCapTHB: 3),
                    CapGroup(id: "b", cardId: c.id, rewardCapTHB: 1000)]
        let u = CardRewards.usage(cards: [c], rules: [base, promo], capGroups: caps,
                                  spends: [spend(c, 100, day(2026, 12, 2))],
                                  now: day(2026, 12, 10), calendar: bangkok)
        #expect(u.earned["g"] == 3)
        #expect(u.earned["b"] == 1)
    }

    @Test func usage_ignoresPendingRulesAndOtherPeriods() {
        let c = card(statementDay: 25)
        let promo = rule(c, .promo, .dining, cashback: 5, group: "g")
        let pending = rule(c, .promo, .fuel, cashback: 5, group: "p", status: .hidden)
        let caps = [CapGroup(id: "g", cardId: c.id, rewardCapTHB: 300),
                    CapGroup(id: "p", cardId: c.id, rewardCapTHB: 300)]
        let spends = [
            spend(c, 100, day(2026, 11, 24)),          // previous cycle
            spend(c, 100, day(2026, 11, 25, 0)),       // first instant of the current cycle
            spend(c, 100, day(2026, 12, 25, 0)),       // next cycle
            spend(c, 100, day(2026, 12, 1), .fuel),    // only a pending rule matches
        ]
        let u = CardRewards.usage(cards: [c], rules: [promo, pending], capGroups: caps, spends: spends,
                                  now: day(2026, 12, 10), calendar: bangkok)
        #expect(u.earned["g"] == 5)
        #expect(u.earned["p"] == nil)
    }

    @Test func usage_ignoresInactiveCardsAndUncappedGroups() {
        let active = card(), inactive = card(isActive: false)
        let a = rule(active, .promo, .dining, cashback: 5, group: "free")
        let i = rule(inactive, .promo, .dining, cashback: 5, group: "i")
        let caps = [CapGroup(id: "i", cardId: inactive.id, rewardCapTHB: 300)]
        let u = CardRewards.usage(cards: [active, inactive], rules: [a, i], capGroups: caps,
                                  spends: [spend(active, 100, day(2026, 12, 2)), spend(inactive, 100, day(2026, 12, 2))],
                                  now: day(2026, 12, 10), calendar: bangkok)
        #expect(u.earned.isEmpty)
    }

    @Test func usage_manySmallSpends_floatingSumStillExhaustsCap() {
        let c = card()
        let base = rule(c, .base, .dining, cashback: 1, group: "b")
        let promo = rule(c, .promo, .dining, cashback: 5, group: "g")
        let caps = [CapGroup(id: "g", cardId: c.id, rewardCapTHB: 10),
                    CapGroup(id: "b", cardId: c.id, rewardCapTHB: 1000)]
        // 100 × (2฿ × 5% = 0.1฿) sums to 9.99999999999998 in floating point, not 10.
        let spends = (0...100).map { spend(c, 2, day(2026, 12, 2).addingTimeInterval(Double($0) * 60)) }
        let u = CardRewards.usage(cards: [c], rules: [base, promo], capGroups: caps, spends: spends,
                                  now: day(2026, 12, 10), calendar: bangkok)
        #expect(CardRewards.isExhausted(earned: u.earned["g"] ?? 0, cap: 10))
        #expect(abs((u.earned["b"] ?? 0) - 0.02) < 1e-9)
    }

    @Test func usage_zeroCapGroup_isExhaustedFromStart() {
        let c = card()
        let base = rule(c, .base, .dining, cashback: 1, group: "b")
        let promo = rule(c, .promo, .dining, cashback: 5, group: "z")
        let caps = [CapGroup(id: "z", cardId: c.id, rewardCapTHB: 0),
                    CapGroup(id: "b", cardId: c.id, rewardCapTHB: 1000)]
        let u = CardRewards.usage(cards: [c], rules: [base, promo], capGroups: caps,
                                  spends: [spend(c, 100, day(2026, 12, 2))],
                                  now: day(2026, 12, 10), calendar: bangkok)
        #expect(u.earned["z"] == nil)
        #expect(u.earned["b"] == 1)
    }

    @Test func usage_asOf_isLatestCardSpendDate() {
        let active = card(), inactive = card(isActive: false)
        let spends = [spend(active, 100, day(2026, 12, 3)), spend(inactive, 100, day(2026, 12, 8)),
                      spend(active, 100, day(2026, 12, 5))]
        let u = CardRewards.usage(cards: [active, inactive], rules: [], capGroups: [], spends: spends,
                                  now: day(2026, 12, 10), calendar: bangkok)
        #expect(u.asOf == day(2026, 12, 8))
        let empty = CardRewards.usage(cards: [active], rules: [], capGroups: [], spends: [],
                                      now: day(2026, 12, 10), calendar: bangkok)
        #expect(empty.asOf == nil)
    }

    // MARK: rank

    @Test func rank_picksHighestRate() {
        let a = card(), b = card()
        let aDining = rule(a, .base, .dining, cashback: 1)
        let aFuel = rule(a, .base, .fuel, cashback: 2)
        let bDining = rule(b, .promo, .dining, cashback: 3)
        let recs = rank([a, b], [aDining, aFuel, bDining])
        #expect(recs.map(\.id) == ["dining", "fuel"])
        let dining = row(recs, "dining")
        #expect(dining?.options.map(\.card.id) == [b.id, a.id])
        #expect(dining?.options.map(\.rule) == [bDining, aDining])
        #expect(dining?.options.map(\.ratePercent) == [3, 1])
        #expect(dining?.lowerTier == nil)
        #expect(dining?.minSpendForTop == nil)
    }

    @Test func rank_pointsVsCashback() {
        var p = card()
        p.pointValueTHB = 0.02
        let c = card()
        var points = rule(p, .base, .dining, cashback: 0)
        points.reward = .pointsPerTHB(2)
        let cashback = rule(c, .base, .dining, cashback: 3)
        let options = row(rank([c, p], [cashback, points]), "dining")?.options ?? []
        #expect(options.map(\.card.id) == [p.id, c.id])
        #expect(abs((options.first?.ratePercent ?? 0) - 4) < 1e-9)
    }

    @Test func rank_pointsWithoutPointValue_isSkipped() {
        let p = card(), c = card()
        var points = rule(p, .base, .dining, cashback: 0)
        points.reward = .pointsPerTHB(5)
        let cashback = rule(c, .base, .dining, cashback: 1)
        let options = row(rank([p, c], [points, cashback]), "dining")?.options ?? []
        #expect(options.map(\.card.id) == [c.id])
    }

    @Test func rank_capExhausted_fallsBackToBase() {
        let c = card()
        let base = rule(c, .base, .dining, cashback: 1)
        let promo = rule(c, .promo, .dining, cashback: 5, group: "g")
        let caps = [CapGroup(id: "g", cardId: c.id, rewardCapTHB: 100)]
        // 99.998 is within half a satang of the cap, so `isExhausted` counts it as used up.
        let option = row(rank([c], [base, promo], caps: caps, earned: ["g": 99.998]), "dining")?.options.first
        #expect(option?.rule == base)
        #expect(option?.ratePercent == 1)
        #expect(option?.capLeftTHB == nil)
        let open = row(rank([c], [base, promo], caps: caps, earned: ["g": 40]), "dining")?.options.first
        #expect(open?.rule == promo)
        #expect(open?.capLeftTHB == 60)
    }

    @Test func rank_tieBrokenByCapLeft() {
        let a = card(), b = card(), u = card(), u2 = card()
        let rules = [rule(a, .promo, .dining, cashback: 5, group: "ga"), rule(b, .promo, .dining, cashback: 5, group: "gb"),
                     rule(u, .promo, .dining, cashback: 5), rule(u2, .promo, .dining, cashback: 5)]
        let caps = [CapGroup(id: "ga", cardId: a.id, rewardCapTHB: 100), CapGroup(id: "gb", cardId: b.id, rewardCapTHB: 100)]
        let options = row(rank([a, b, u, u2], rules, caps: caps, earned: ["ga": 80, "gb": 10]), "dining")?.options ?? []
        // Uncapped counts as unlimited; equal options keep the `cards` order.
        #expect(options.map(\.card.id) == [u.id, u2.id, b.id, a.id])
        #expect(options.map(\.capLeftTHB) == [nil, nil, 90, 20])
    }

    @Test func rank_minSpendTier() {
        let a = card(), b = card()
        let promo = rule(a, .promo, .dining, cashback: 5, minSpend: 1000)
        let base = rule(b, .base, .dining, cashback: 2)
        let dining = row(rank([a, b], [promo, base]), "dining")
        #expect(dining?.options.first?.rule == promo)
        #expect(dining?.options.first?.ratePercent == 5)
        #expect(dining?.lowerTier?.rule == base)
        #expect(dining?.lowerTier?.ratePercent == 2)
        #expect(dining?.minSpendForTop == 1000)
    }

    @Test func rank_expiredPromoIgnored() {
        let c = card()
        let base = rule(c, .base, .online, cashback: 1)
        let expired = rule(c, .promo, .online, cashback: 10, validTo: day(2026, 12, 9, 0))
        let expiredShopee = rule(c, .promo, .online, cashback: 15, merchants: ["Shopee"], validTo: day(2026, 12, 9, 0))
        let recs = rank([c], [base, expired, expiredShopee])
        #expect(recs.map(\.id) == ["online"])
        #expect(row(recs, "online")?.options.map(\.rule) == [base])
    }

    @Test func rank_merchantPromoGetsOwnRow() {
        let a = card(), b = card()
        let aBase = rule(a, .base, .online, cashback: 1)
        let shopee = rule(a, .promo, .online, cashback: 10, merchants: ["Shopee", "ช้อปปี้"])
        let bBase = rule(b, .base, .online, cashback: 2)
        let recs = rank([a, b], [aBase, shopee, bBase])
        let merchantId = "merchant:\(shopee.id.uuidString)"
        #expect(recs.map(\.id) == [merchantId, "online"])
        let merchantRow = row(recs, merchantId)
        #expect(merchantRow?.spendCategory == .online)
        #expect(merchantRow?.merchants == ["Shopee", "ช้อปปี้"])
        #expect(merchantRow?.options.map(\.rule) == [shopee, bBase])
        #expect(row(recs, "online")?.options.map(\.rule) == [bBase, aBase])
        #expect(row(recs, "online")?.merchants == [])
    }

    @Test func rank_capLeftNeverNegative() {
        let s = card(), t = card()
        let sBase = rule(s, .base, .dining, cashback: 1, group: "sb")
        let sPromo = rule(s, .promo, .dining, cashback: 4, stacks: true, group: "sg")
        let tBase = rule(t, .base, .dining, cashback: 2)
        let tPromo = rule(t, .promo, .dining, cashback: 8, group: "tg")
        let caps = [CapGroup(id: "sb", cardId: s.id, rewardCapTHB: 100), CapGroup(id: "sg", cardId: s.id, rewardCapTHB: 50),
                    CapGroup(id: "tg", cardId: t.id, rewardCapTHB: 10)]
        // "tg" is past its cap (e.g. the cap was lowered after spending).
        let recs = rank([s, t], [sBase, sPromo, tBase, tPromo], caps: caps, earned: ["sb": 30, "sg": 45, "tg": 12])
        let options = row(recs, "dining")?.options ?? []
        #expect(options.map(\.rule) == [sPromo, tBase])
        #expect(options.map(\.ratePercent) == [5, 2])
        #expect(options.map(\.capLeftTHB) == [5, nil])
        #expect(recs.flatMap(\.options).allSatisfy { ($0.capLeftTHB ?? 0) >= 0 })
    }

    @Test func infoRules_returnedSeparately_notRanked() {
        let c = card()
        let base = rule(c, .base, .dining, cashback: 1)
        let info = rule(c, .info, .dining, cashback: 20)
        let pendingInfo = rule(c, .info, .dining, cashback: 20, status: .hidden)
        let expiredInfo = rule(c, .info, .dining, cashback: 20, validTo: day(2026, 12, 9, 0))
        let rules = [base, info, pendingInfo, expiredInfo]
        #expect(CardRewards.infoRules(rules, date: day(2026, 12, 10), calendar: bangkok) == [info])
        let recs = rank([c], rules)
        #expect(recs.map(\.id) == ["dining"])
        #expect(recs.flatMap(\.options).map(\.rule) == [base])
    }

    // MARK: recommendation

    @Test func recommendation_merchantProbe_competesWithCategoryRules() {
        let a = card(), b = card()
        let rules = [rule(a, .promo, .dining, cashback: 10, merchants: ["Starbucks"]),
                     rule(b, .base, .dining, cashback: 3)]
        let rec = CardRewards.recommendation(id: "q", category: .dining, merchants: ["Starbucks"], cards: [a, b], rules: rules,
                                             capGroups: [], usage: .init(earned: [:], asOf: nil),
                                             date: day(2026, 12, 10), calendar: bangkok)
        #expect(rec?.options.map(\.card.id) == [a.id, b.id])
        #expect(rec?.options.first?.ratePercent == 10)
    }

    @Test func recommendation_categoryOnly_ignoresMerchantPromo() {
        let a = card(), b = card()
        let rules = [rule(a, .promo, .dining, cashback: 10, merchants: ["Starbucks"]),
                     rule(b, .base, .dining, cashback: 3)]
        let rec = CardRewards.recommendation(id: "dining", category: .dining, merchants: [], cards: [a, b], rules: rules,
                                             capGroups: [], usage: .init(earned: [:], asOf: nil),
                                             date: day(2026, 12, 10), calendar: bangkok)
        #expect(rec?.options.map(\.card.id) == [b.id])
    }

    @Test func recommendation_noPayingCard_isNil() {
        let a = card()
        #expect(CardRewards.recommendation(id: "fuel", category: .fuel, merchants: [], cards: [a], rules: [],
                                           capGroups: [], usage: .init(earned: [:], asOf: nil),
                                           date: day(2026, 12, 10), calendar: bangkok) == nil)
    }
}
