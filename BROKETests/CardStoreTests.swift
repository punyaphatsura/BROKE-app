//
//  CardStoreTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

private func makeStore() -> (CardStore, UserDefaults, String) {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    return (CardStore(defaults: defaults), defaults, suite)
}

struct CardStoreTests {

    @Test func seed_createsSixCardsWithAliases() {
        let (store, _, _) = makeStore()
        #expect(store.cards.map(\.name) == [
            "UOB One Credit Card", "UOB Preferred Platinum", "CardX Up2Me",
            "CardX JCB Platinum", "KBank Titanium Mastercard", "KTC Digital Platinum Mastercard"
        ])
        let ktc = store.cards.first { $0.name == "KTC Digital Platinum Mastercard" }!
        #expect(ktc.sheetAliases == ["KTC"])
        #expect(ktc.bank == nil)
        #expect(!store.cards.contains { $0.name.contains("Premier") })
    }

    @Test func cardForLabel_matchesNameOrAlias_caseAndSpaceInsensitive() {
        let (store, _, _) = makeStore()
        #expect(store.card(forLabel: "kbank  titanium")?.name == "KBank Titanium Mastercard")
        #expect(store.card(forLabel: "KTC Digital Platinum Mastercard")?.name == "KTC Digital Platinum Mastercard")
        #expect(store.card(forLabel: "Premier") == nil)
    }

    @Test func updateCard_duplicateAlias_throws() {
        let (store, _, _) = makeStore()
        var card = store.cards.first { $0.name == "UOB One Credit Card" }!
        card.sheetAliases.append("KTC")
        #expect(throws: CardStoreError.duplicateAlias("KTC")) {
            try store.updateCard(card)
        }
    }

    @Test func persistence_roundTrip() {
        let (store, defaults, _) = makeStore()
        var card = store.cards[0]
        card.statementDay = 25
        try? store.updateCard(card)
        store.save()
        let reloaded = CardStore(defaults: defaults)
        #expect(reloaded.cards == store.cards)
        #expect(reloaded.rules == store.rules)
        #expect(reloaded.capGroups == store.capGroups)
        #expect(reloaded.fetchInfo == store.fetchInfo)
    }

    @Test func shortName_keepsProduct() {
        let (store, _, _) = makeStore()
        #expect(store.card(forLabel: "KTC")?.shortName == "KTC Digital Platinum")
        #expect(store.card(forLabel: "Kbank Titanium")?.shortName == "KBank Titanium")
    }

    // MARK: applyFetch

    private func rule(_ card: UUID, _ kind: RuleKind = .promo, _ cat: SpendCategory = .dining,
                      merchants: [String] = [], validTo: Date? = nil, cap: String? = nil,
                      status: RuleStatus = .approved) -> CardRule {
        CardRule(cardId: card, kind: kind, spendCategory: cat, merchants: merchants,
                 reward: .cashbackPercent(5), capGroupId: cap, validTo: validTo, status: status)
    }

    private func fetch(_ card: UUID, _ rules: [CardRule] = [], groups: [CapGroup] = [],
                       statementDay: Int? = nil, pointValue: Double? = nil) -> PromoFetch {
        PromoFetch(cardId: card, rules: rules, capGroups: groups, statementDay: statementDay, pointValueTHB: pointValue, sources: [], searchSuggestionsHTML: nil)
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var yesterday: Date { Calendar.current.date(byAdding: .day, value: -1, to: now)! }
    private var tomorrow: Date { Calendar.current.date(byAdding: .day, value: 1, to: now)! }

    @Test func applyFetch_onlyTouchesThatCard() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id, b = store.cards[1].id
        let other = rule(b, validTo: yesterday)
        store.rules = [other]
        let r = rule(a)
        store.applyFetch(fetch(a, [r]), month: "2026-12", now: now)
        #expect(store.rules.contains(other))
        #expect(store.rules.filter { $0.cardId == a }.count == 1)
    }

    @Test func applyFetch_dropsExpiredPromos_keepsValidOnes() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let expired = rule(a, .promo, .fuel, validTo: yesterday)
        let expiredInfo = rule(a, .info, .other, validTo: yesterday)
        let expiredHidden = rule(a, .promo, .dining, validTo: yesterday, status: .hidden)
        let valid = rule(a, .promo, .grocery, validTo: tomorrow)
        let forever = rule(a, .promo, .travel, validTo: nil)
        let sameDay = rule(a, .promo, .online, validTo: now)
        let base = rule(a, .base, .other, validTo: yesterday)
        store.rules = [expired, expiredInfo, expiredHidden, valid, forever, sameDay, base]
        store.applyFetch(fetch(a), month: "2026-12", now: now)
        #expect(store.rules.map(\.id) == [valid.id, forever.id, sameDay.id, base.id])
    }

    @Test func applyFetch_duplicateOfApproved_notAddedTwice() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let existing = rule(a, .promo, .dining, merchants: ["Grab", "Foodpanda"], validTo: tomorrow)
        store.rules = [existing]
        let dup = rule(a, .promo, .dining, merchants: ["foodpanda", "GRAB"], validTo: tomorrow)
        let fresh = rule(a, .promo, .dining, merchants: ["Lineman"], validTo: tomorrow)
        store.applyFetch(fetch(a, [dup, fresh]), month: "2026-12", now: now)
        #expect(store.rules.count == 2)
        #expect(!store.rules.contains { $0.id == dup.id })
        #expect(store.rules.contains { $0.id == fresh.id && $0.status == .approved })
    }

    @Test func applyFetch_newBaseReplacesOldBase() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let oldBase = rule(a, .base, .other)
        let newBase = rule(a, .base, .other, merchants: ["x"])
        store.rules = [oldBase]
        store.applyFetch(fetch(a, [newBase]), month: "2026-12", now: now)
        #expect(!store.rules.contains { $0.id == oldBase.id })
        #expect(store.rules.contains { $0.id == newBase.id && $0.status == .approved })
    }

    @Test func applyFetch_aBaseRateReadAgain_replacesAMisreadOne() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        var misread = rule(a, .base, .other)
        misread.reward = .pointsPerTHB(3)
        store.rules = [misread]
        var read = rule(a, .base, .other)
        read.reward = .pointsPerTHB(0.04)
        store.applyFetch(fetch(a, [read]), month: "2026-12", now: now)
        #expect(store.rules.map(\.reward) == [.pointsPerTHB(0.04)])
    }

    @Test func applyFetch_storesCapGroupsOfAddedRules_andCardFields() {
        let (store, defaults, _) = makeStore()
        let a = store.cards[0].id
        let r = rule(a, .base, .other, cap: "g1"), p = rule(a, .promo, .fuel, cap: "g2")
        store.applyFetch(fetch(a, [r, p],
                               groups: [CapGroup(id: "g1", cardId: a, rewardCapTHB: 500),
                                        CapGroup(id: "g2", cardId: a, rewardCapTHB: 200),
                                        CapGroup(id: "g3", cardId: a, rewardCapTHB: 9)],
                               statementDay: 25, pointValue: 0.25), month: "2026-12", now: now)
        #expect(Set(store.capGroups.map(\.id)) == ["g1", "g2"])
        #expect(store.capGroups.first { $0.id == "g1" }?.rewardCapTHB == 500)
        #expect(store.cards[0].statementDay == 25)
        #expect(store.cards[0].pointValueTHB == 0.25)
        #expect(CardStore(defaults: defaults).rules.count == 2)
    }

    @Test func applyFetch_keepsTheCardsOwnPage_untilAFetchFindsAnother() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        var found = fetch(a)
        found.cardPage = "https://bank/card"
        store.applyFetch(found, month: "2026-12", now: now)
        store.applyFetch(fetch(a), month: "2026-12", now: now)
        #expect(store.cards[0].pageURL == "https://bank/card")
        found.cardPage = "https://bank/card-new"
        found.promotionsPage = "https://bank/promotions"
        store.applyFetch(found, month: "2026-12", now: now)
        store.applyFetch(fetch(a), month: "2026-12", now: now)
        #expect(store.cards[0].pageURL == "https://bank/card-new")
        #expect(store.cards[0].promotionsPageURL == "https://bank/promotions")
    }

    @Test func applyFetch_replacesExistingGroupWithSameId() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        store.capGroups = [CapGroup(id: "dec-online", cardId: a, rewardCapTHB: 300)]
        let jan = rule(a, .promo, .grocery, cap: "dec-online")
        store.applyFetch(fetch(a, [jan], groups: [CapGroup(id: "dec-online", cardId: a, rewardCapTHB: 1000)]), month: "2026-12", now: now)
        #expect(store.capGroups.map(\.rewardCapTHB) == [1000])
    }

    @Test func applyFetch_storesValidRulesApproved_dropsIssues() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let ok = rule(a, .promo, .dining)
        var noRate = rule(a, .promo, .fuel)
        noRate.reward = nil
        let unknownCat = rule(a, .promo, .other)
        var f = fetch(a, [ok, noRate, unknownCat])
        f.unknownCategoryRuleIds = [unknownCat.id]
        let unknownKind = rule(a, .promo, .grocery)
        f.rules.append(unknownKind)
        f.unknownKindRuleIds = [unknownKind.id]
        store.applyFetch(f, month: "2026-12", now: now)
        #expect(store.rules.map(\.id) == [ok.id])
        #expect(store.rules[0].status == .approved)
    }

    @Test func applyFetch_duplicatesWithinFetch_storedOnce() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let first = rule(a, .promo, .dining, merchants: ["Grab"], validTo: tomorrow)
        let twin = rule(a, .promo, .dining, merchants: ["grab"], validTo: tomorrow)
        store.applyFetch(fetch(a, [first, twin]), month: "2026-12", now: now)
        #expect(store.rules.map(\.id) == [first.id])
    }

    @Test func applyFetch_differentRatesWithTheirOwnNames_areTwoBenefits() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        var chosen = rule(a, .promo, .other)
        chosen.title = "เลือกหมวดรับคะแนน X3"
        chosen.reward = .pointsPerTHB(0.12)
        var birthday = rule(a, .promo, .other)
        birthday.title = "โบนัสเดือนเกิด X5"
        birthday.reward = .pointsPerTHB(0.2)
        store.applyFetch(fetch(a, [chosen, birthday]), month: "2026-12", now: now)
        #expect(store.rules.map(\.id) == [chosen.id, birthday.id])
        var again = birthday
        again.id = UUID()
        store.applyFetch(fetch(a, [again]), month: "2026-12", now: now)
        #expect(store.rules.map(\.id) == [chosen.id, birthday.id])
    }

    @Test func applyFetch_twoNamedBenefitsWithNoRate_areTwo() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        func info(_ title: String) -> CardRule {
            var r = rule(a, .info, .other, validTo: tomorrow)
            r.title = title
            r.reward = nil
            return r
        }
        let coupon = info("Mega Wonder รับ Starbucks e-Coupon"), installments = info("ผ่อน 0% นาน 4 เดือน")
        store.applyFetch(fetch(a, [coupon, installments]), month: "2026-12", now: now)
        #expect(store.rules.map(\.id) == [coupon.id, installments.id])
    }

    @Test func applyFetch_theSameBenefitTwiceInOneFetch_isOneRuleWithBothDetails() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        func tier(_ details: String) -> CardRule {
            var r = rule(a, .info, .travel, merchants: ["การบินไทย"], validTo: tomorrow)
            r.title = "ผ่อน 0% การบินไทย"
            r.reward = nil
            r.details = details
            return r
        }
        let first = tier("• ยอด 20,000 บาท ผ่อน 4 เดือน")
        store.applyFetch(fetch(a, [first, tier("• ยอด 50,000 บาท ผ่อน 6 เดือน"), tier("• ยอด 20,000 บาท ผ่อน 4 เดือน")]),
                         month: "2026-12", now: now)
        #expect(store.rules.map(\.id) == [first.id])
        #expect(store.rules[0].details == "• ยอด 20,000 บาท ผ่อน 4 เดือน\n\n• ยอด 50,000 บาท ผ่อน 6 เดือน")
    }

    @Test func applyFetch_duplicateOfApproved_takesTheNewTerms() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        var existing = rule(a, .promo, .dining, merchants: ["MK"], validTo: tomorrow)
        existing.note = "old"
        store.rules = [existing]
        var dup = rule(a, .promo, .dining, merchants: ["mk"], validTo: tomorrow)
        dup.title = "MK Super Deal"
        dup.details = "**ได้อะไร**\n• new"
        dup.reward = .cashbackPercent(23)
        store.applyFetch(fetch(a, [dup]), month: "2026-12", now: now)
        #expect(store.rules.count == 1)
        #expect(store.rules[0].id == existing.id)
        #expect(store.rules[0].title == "MK Super Deal")
        #expect(store.rules[0].details == "**ได้อะไร**\n• new")
        #expect(store.rules[0].reward == .cashbackPercent(23))
        #expect(store.rules[0].status == .approved)
    }

    @Test func applyFetch_duplicateOfHidden_takesNewTermsButStaysHidden() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let h = rule(a, .promo, .dining, merchants: ["Grab"], validTo: tomorrow, status: .hidden)
        store.rules = [h]
        var dup = rule(a, .promo, .dining, merchants: ["grab"], validTo: tomorrow)
        dup.title = "Grab Deal"
        store.applyFetch(fetch(a, [dup]), month: "2026-12", now: now)
        #expect(store.rules.count == 1)
        #expect(store.rules[0].id == h.id)
        #expect(store.rules[0].title == "Grab Deal")
        #expect(store.rules[0].status == .hidden)
    }

    @Test func applyFetch_replacedRuleKeepsItsNewCapGroup() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        store.rules = [rule(a, .promo, .dining, merchants: ["MK"], validTo: tomorrow)]
        let dup = rule(a, .promo, .dining, merchants: ["MK"], validTo: tomorrow, cap: "g1")
        let group = CapGroup(id: "g1", cardId: a, rewardCapTHB: 300)
        store.applyFetch(fetch(a, [dup], groups: [group]), month: "2026-12", now: now)
        #expect(store.rules[0].capGroupId == "g1")
        #expect(store.capGroups.contains { $0.id == "g1" })
    }

    @Test func applyFetch_duplicateOfHidden_staysHidden() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let h = rule(a, .promo, .dining, merchants: ["Grab"], validTo: tomorrow, status: .hidden)
        store.rules = [h]
        let dup = rule(a, .promo, .dining, merchants: ["grab"], validTo: tomorrow)
        store.applyFetch(fetch(a, [dup]), month: "2026-12", now: now)
        #expect(store.rules.count == 1)
        #expect(store.rules[0].id == h.id)
        #expect(store.rules[0].status == .hidden)
    }

    @Test func applyFetch_cardFields_fillBlanksOnly() {
        let (store, _, _) = makeStore()
        var card = store.cards[0]
        card.statementDay = nil
        card.pointValueTHB = 0.5
        try? store.updateCard(card)
        store.applyFetch(fetch(card.id, statementDay: 25, pointValue: 1.0), month: "2026-12", now: now)
        #expect(store.cards[0].statementDay == 25)
        #expect(store.cards[0].pointValueTHB == 0.5)
    }

    @Test func applyFetch_storesFetchInfo_andPersists() {
        let (store, defaults, _) = makeStore()
        let a = store.cards[0].id
        let sources = [PromoSource(title: "KTC", uri: "https://ktc.co.th/x")]
        var f = fetch(a)
        f.sources = sources
        f.searchSuggestionsHTML = "<div/>"
        store.applyFetch(f, month: "2026-12", now: now)
        #expect(CardStore(defaults: defaults).fetchInfo[a] == CardFetchInfo(month: "2026-12", sources: sources, searchSuggestionsHTML: "<div/>"))
    }

    @Test func applyFetch_replacesTheCardsCampaigns_keepsStandingBenefitsAndHiddenOnes() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id, b = store.cards[1].id
        let oldCampaign = rule(a, .promo, .dining, merchants: ["MK"], validTo: tomorrow)
        let oldInfo = rule(a, .info, .travel, validTo: tomorrow)
        let standing = rule(a, .promo, .other, validTo: nil)
        let hidden = rule(a, .promo, .fuel, validTo: tomorrow, status: .hidden)
        let base = rule(a, .base, .other)
        let otherCard = rule(b, .promo, .dining, validTo: tomorrow)
        var refetched = rule(a, .promo, .online, merchants: ["Grab"], validTo: tomorrow)
        store.rules = [oldCampaign, oldInfo, standing, hidden, base, otherCard, refetched]
        refetched.id = UUID()
        let fresh = rule(a, .promo, .grocery, validTo: tomorrow)
        store.applyFetch(fetch(a, [refetched, fresh]), month: "2026-12", now: now)
        #expect(Set(store.rules.map(\.id)) == [standing.id, hidden.id, base.id, otherCard.id, store.rules.first { $0.merchants == ["Grab"] }!.id, fresh.id])
        #expect(!store.rules.contains { $0.id == oldCampaign.id || $0.id == oldInfo.id })
    }

    @Test func applyFetch_withNoCampaignAtAll_keepsTheOldOnes() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let campaign = rule(a, .promo, .dining, validTo: tomorrow)
        store.rules = [campaign]
        store.applyFetch(fetch(a, [rule(a, .promo, .other, validTo: nil)]), month: "2026-12", now: now)
        #expect(store.rules.contains { $0.id == campaign.id })
    }

    @Test func applyFetch_emptyFetch_stampsMonth_keepsValidRules() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let stillValid = rule(a, .promo, .grocery, validTo: tomorrow)
        store.rules = [stillValid]
        store.applyFetch(fetch(a), month: "2026-12", now: now)
        #expect(store.fetchInfo[a]?.month == "2026-12")
        #expect(store.rules.contains { $0.id == stillValid.id })
    }

    // MARK: load / migration

    @Test func load_v1PendingRules_validBecomeApproved_invalidDropped() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let seeded = CardStore(defaults: defaults)
        let a = seeded.cards[0].id
        let promo = rule(a, .promo, .dining)
        var base = rule(a, .base, .other)
        base.reward = nil
        let json = String(data: try JSONEncoder().encode([promo, base]), encoding: .utf8)!
            .replacingOccurrences(of: "\"approved\"", with: "\"pendingReview\"")
        #expect(json.contains("pendingReview"))
        defaults.set(Data(json.utf8), forKey: "cardRules")
        let reloaded = CardStore(defaults: defaults)
        #expect(reloaded.rules.map(\.id) == [promo.id])
        #expect(reloaded.rules[0].status == .approved)
    }

    @Test func migration_oldRefreshMonth_stampsEveryCard() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set("2026-12", forKey: "cardPromoLastRefreshMonth")
        let store = CardStore(defaults: defaults)
        #expect(store.cards.allSatisfy { store.fetchInfo[$0.id]?.month == "2026-12" })
        #expect(defaults.string(forKey: "cardPromoLastRefreshMonth") == nil)
        #expect(CardStore(defaults: defaults).fetchInfo == store.fetchInfo)
    }

    // MARK: hide / list

    @Test func hideRule_hidesPromo_ignoresBase() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let promo = rule(a, .promo, .fuel), base = rule(a, .base, .other)
        store.rules = [promo, base]
        store.hideRule(id: promo.id)
        store.hideRule(id: base.id)
        #expect(store.rules.first { $0.id == promo.id }?.status == .hidden)
        #expect(store.rules.first { $0.id == base.id }?.status == .approved)
        store.unhideRule(id: promo.id)
        #expect(store.rules.first { $0.id == promo.id }?.status == .approved)
    }

    @Test func listedAndHiddenRules_excludeBaseAndExpired() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let ruleA = rule(a, .promo, .fuel, validTo: tomorrow)
        let ruleB = rule(a, .promo, .dining, validTo: tomorrow, status: .hidden)
        let ruleC = rule(a, .promo, .grocery, validTo: yesterday)
        let ruleD = rule(a, .base, .other)
        store.rules = [ruleA, ruleB, ruleC, ruleD]
        #expect(store.listedRules(for: a, on: now).map(\.id) == [ruleA.id])
        #expect(store.hiddenRules(for: a, on: now).map(\.id) == [ruleB.id])
    }

    @Test func markAttempted_persists() {
        let (store, defaults, _) = makeStore()
        let a = store.cards[0].id
        store.markAttempted([a], day: "2026-12-10")
        #expect(CardStore(defaults: defaults).attemptDays[a] == "2026-12-10")
    }

    @Test func monthAndDayKeys() {
        let d = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
        #expect(CardStore.monthKey(d) == "2026-12")
        #expect(CardStore.dayKey(d) == "2026-12-10")
    }

    // MARK: label lookup (Minor 4)

    @Test func cardForLabel_includeInactive_findsDeactivatedCard() throws {
        let (store, _, _) = makeStore()
        var c = store.cards[0]
        c.isActive = false
        try store.updateCard(c)
        #expect(store.card(forLabel: c.name) == nil)
        #expect(store.card(forLabel: c.name, includeInactive: true)?.id == c.id)
    }

    @Test func applyFetch_duplicateBasePlusNewBase_keepsDuplicate() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let dining = rule(a, .base, .dining)
        let other = rule(a, .base, .other)
        store.rules = [dining, other]
        let dupBase = rule(a, .base, .dining), online = rule(a, .base, .online)
        store.applyFetch(fetch(a, [dupBase, online]), month: "2026-12", now: now)
        #expect(Set(store.rules.map(\.id)) == [dining.id, online.id])
    }

    @Test func applyFetch_ignoresOtherCardRulesAndCapGroups() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id, b = store.cards[1].id
        let mine = rule(a, cap: "g1"), foreign = rule(b, .promo, .fuel, cap: "g2")
        store.applyFetch(fetch(a, [mine, foreign],
                               groups: [CapGroup(id: "g1", cardId: a, rewardCapTHB: 1), CapGroup(id: "g2", cardId: b, rewardCapTHB: 2)]),
                         month: "2026-12", now: now)
        #expect(store.rules.map(\.id) == [mine.id])
        #expect(store.capGroups.map(\.id) == ["g1"])
    }

    @Test func applyFetch_nilCardFields_doNotOverwrite() {
        let (store, _, _) = makeStore()
        var card = store.cards[0]
        card.statementDay = 10
        card.pointValueTHB = 0.5
        try? store.updateCard(card)
        store.applyFetch(fetch(card.id), month: "2026-12", now: now)
        #expect(store.cards[0].statementDay == 10)
        #expect(store.cards[0].pointValueTHB == 0.5)
    }

    // MARK: - Settings editing (Task 12)

    @Test func addCard_appendsAndPersists() throws {
        let (store, defaults, _) = makeStore()
        let card = CreditCard(name: "New Card", searchName: "New", sheetAliases: ["NC"])
        try store.addCard(card)
        #expect(store.cards.last?.id == card.id)
        #expect(CardStore(defaults: defaults).cards.contains { $0.id == card.id })
    }

    @Test func addCard_duplicateAliasThrowsAndDoesNotAdd() {
        let (store, _, _) = makeStore()
        let count = store.cards.count
        let card = CreditCard(name: "Other", searchName: "x", sheetAliases: ["ktc"])
        #expect(throws: CardStoreError.duplicateAlias("ktc")) { try store.addCard(card) }
        #expect(store.cards.count == count)
    }

    @Test func updateCard_renameToOtherCardsNameThrows() {
        let (store, _, _) = makeStore()
        var c = store.cards[0]
        c.name = "cardx up2me"
        #expect(throws: CardStoreError.duplicateAlias("cardx up2me")) { try store.updateCard(c) }
        #expect(store.cards[0].name == "UOB One Credit Card")
    }

    @Test func updateCard_aliasEqualToOtherCardsNameThrows() {
        let (store, _, _) = makeStore()
        var c = store.cards[0]
        c.sheetAliases = ["One", "CardX Up2Me"]
        #expect(throws: CardStoreError.duplicateAlias("CardX Up2Me")) { try store.updateCard(c) }
    }

    @Test func updateCard_keepingOwnNameAndAliasesSaves() throws {
        let (store, _, _) = makeStore()
        var c = store.cards[0]
        c.statementDay = 5
        try store.updateCard(c)
        #expect(store.cards[0].statementDay == 5)
    }

    @Test func addCard_nameDuplicatingExistingCardThrows() {
        let (store, _, _) = makeStore()
        let count = store.cards.count
        let card = CreditCard(name: "ktc digital platinum mastercard", searchName: "x")
        #expect(throws: CardStoreError.duplicateAlias("ktc digital platinum mastercard")) { try store.addCard(card) }
        #expect(store.cards.count == count)
    }
}
