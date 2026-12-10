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
        store.lastPromoRefreshMonth = "2026-12"
        store.save()
        let reloaded = CardStore(defaults: defaults)
        #expect(reloaded.cards == store.cards)
        #expect(reloaded.rules == store.rules)
        #expect(reloaded.capGroups == store.capGroups)
        #expect(reloaded.lastPromoRefreshMonth == "2026-12")
    }

    @Test func shortName_keepsProduct() {
        let (store, _, _) = makeStore()
        #expect(store.card(forLabel: "KTC")?.shortName == "KTC Digital Platinum")
        #expect(store.card(forLabel: "Kbank Titanium")?.shortName == "KBank Titanium")
    }

    // MARK: applyReview

    private func rule(_ card: UUID, _ kind: RuleKind = .promo, _ cat: SpendCategory = .dining,
                      merchants: [String] = [], validTo: Date? = nil, cap: String? = nil,
                      status: RuleStatus = .pendingReview) -> CardRule {
        CardRule(cardId: card, kind: kind, spendCategory: cat, merchants: merchants,
                 reward: .cashbackPercent(5), capGroupId: cap, validTo: validTo, status: status)
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var yesterday: Date { Calendar.current.date(byAdding: .day, value: -1, to: now)! }
    private var tomorrow: Date { Calendar.current.date(byAdding: .day, value: 1, to: now)! }

    @Test func applyReview_onlyTouchesThatCard() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id, b = store.cards[1].id
        let other = rule(b, validTo: yesterday, status: .approved)
        store.rules = [other]
        let r = rule(a)
        store.applyReview(PromoFetch(cardId: a, rules: [r], capGroups: [], statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil),
                          approvedIds: [r.id], now: now)
        #expect(store.rules.contains(other))
        #expect(store.rules.filter { $0.cardId == a }.count == 1)
    }

    @Test func applyReview_dropsExpiredPromos_keepsValidOnes() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let expired = rule(a, .promo, .fuel, validTo: yesterday, status: .approved)
        let expiredInfo = rule(a, .info, .other, validTo: yesterday, status: .approved)
        let valid = rule(a, .promo, .grocery, validTo: tomorrow, status: .approved)
        let forever = rule(a, .promo, .travel, validTo: nil, status: .approved)
        let sameDay = rule(a, .promo, .online, validTo: now, status: .approved)
        let base = rule(a, .base, .other, validTo: yesterday, status: .approved)
        store.rules = [expired, expiredInfo, valid, forever, sameDay, base]
        store.applyReview(PromoFetch(cardId: a, rules: [], capGroups: [], statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil),
                          approvedIds: [], now: now)
        #expect(store.rules.map(\.id) == [valid.id, forever.id, sameDay.id, base.id])
    }

    @Test func applyReview_duplicateOfApproved_notAddedTwice() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let existing = rule(a, .promo, .dining, merchants: ["Grab", "Foodpanda"], validTo: tomorrow, status: .approved)
        store.rules = [existing]
        let dup = rule(a, .promo, .dining, merchants: ["foodpanda", "GRAB"], validTo: tomorrow)
        let fresh = rule(a, .promo, .dining, merchants: ["Lineman"], validTo: tomorrow)
        #expect(store.isDuplicateOfApproved(dup))
        #expect(!store.isDuplicateOfApproved(fresh))
        store.applyReview(PromoFetch(cardId: a, rules: [dup, fresh], capGroups: [], statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil),
                          approvedIds: [dup.id, fresh.id], now: now)
        #expect(store.rules.count == 2)
        #expect(!store.rules.contains { $0.id == dup.id })
        #expect(store.rules.contains { $0.id == fresh.id && $0.status == .approved })
    }

    @Test func applyReview_newBaseReplacesOldBase_onlyWhenBaseApproved() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let oldBase = rule(a, .base, .other, status: .approved)
        let newBase = rule(a, .base, .other, merchants: ["x"])
        store.rules = [oldBase]
        let fetch = PromoFetch(cardId: a, rules: [newBase], capGroups: [], statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil)
        store.applyReview(fetch, approvedIds: [], now: now)
        #expect(store.rules.contains { $0.id == oldBase.id })
        #expect(store.rules.contains { $0.id == newBase.id && $0.status == .pendingReview })
        store.applyReview(fetch, approvedIds: [newBase.id], now: now)
        #expect(!store.rules.contains { $0.id == oldBase.id })
        #expect(store.rules.contains { $0.id == newBase.id && $0.status == .approved })
    }

    @Test func applyReview_unapprovedStayPending_andAreNotRanked() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let old = rule(a, .promo, .fuel, status: .pendingReview)
        store.rules = [old]
        let ok = rule(a, .promo, .dining), no = rule(a, .promo, .grocery)
        store.applyReview(PromoFetch(cardId: a, rules: [ok, no], capGroups: [], statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil),
                          approvedIds: [ok.id], now: now)
        #expect(!store.rules.contains { $0.id == old.id })
        #expect(store.rules.first { $0.id == no.id }?.status == .pendingReview)
        #expect(store.approvedRules.map(\.id) == [ok.id])
    }

    @Test func applyReview_storesCapGroupsOfKeptRules_andCardFieldsWithApprovedBase() {
        let (store, defaults, _) = makeStore()
        let a = store.cards[0].id
        let r = rule(a, .base, .other, cap: "g1"), p = rule(a, .promo, .fuel, cap: "g2")
        let fetch = PromoFetch(cardId: a, rules: [r, p],
                               capGroups: [CapGroup(id: "g1", cardId: a, rewardCapTHB: 500),
                                           CapGroup(id: "g2", cardId: a, rewardCapTHB: 200),
                                           CapGroup(id: "g3", cardId: a, rewardCapTHB: 9)],
                               statementDay: 25, pointValueTHB: 0.25, sources: [], searchSuggestionsHTML: nil)
        store.applyReview(fetch, approvedIds: [r.id], now: now)
        #expect(Set(store.capGroups.map(\.id)) == ["g1", "g2"])
        #expect(store.capGroups.first { $0.id == "g1" }?.rewardCapTHB == 500)
        #expect(store.cards[0].statementDay == 25)
        #expect(store.cards[0].pointValueTHB == 0.25)
        #expect(CardStore(defaults: defaults).rules.count == 2)
    }

    @Test func applyReview_pendingRuleNeverOverwritesExistingGroup() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let dec = rule(a, .promo, .online, cap: "dec-online", status: .approved)
        store.rules = [dec]
        store.capGroups = [CapGroup(id: "dec-online", cardId: a, rewardCapTHB: 300)]
        // Collision on purpose: even an equal id from a pending rule must not change the stored cap.
        let jan = rule(a, .promo, .grocery, cap: "dec-online")
        store.applyReview(PromoFetch(cardId: a, rules: [jan], capGroups: [CapGroup(id: "dec-online", cardId: a, rewardCapTHB: 1000)],
                                     statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil),
                          approvedIds: [], now: now)
        #expect(store.capGroups.first { $0.id == "dec-online" }?.rewardCapTHB == 300)
        #expect(store.rules.first { $0.id == dec.id }?.status == .approved)
    }

    @Test func applyReview_cardFields_notAppliedWithoutApprovedBase() {
        let (store, _, _) = makeStore()
        var card = store.cards[0]
        card.pointValueTHB = 0.1
        card.statementDay = 5
        try? store.updateCard(card)
        let base = rule(card.id, .base, .other), promo = rule(card.id, .promo, .fuel)
        let fetch = PromoFetch(cardId: card.id, rules: [base, promo], capGroups: [], statementDay: 25, pointValueTHB: 0.2,
                               sources: [], searchSuggestionsHTML: nil)
        store.applyReview(fetch, approvedIds: [promo.id], now: now)
        #expect(store.cards[0].pointValueTHB == 0.1)
        #expect(store.cards[0].statementDay == 5)
        store.applyReview(fetch, approvedIds: [base.id], now: now)
        #expect(store.cards[0].pointValueTHB == 0.2)
        #expect(store.cards[0].statementDay == 25)
    }

    // MARK: pending approval (I4)

    @Test func approveRule_approvesValidPending_andPersists() throws {
        let (store, defaults, _) = makeStore()
        let a = store.cards[0].id
        let r = rule(a, .promo, .fuel)
        store.rules = [r]
        try store.approveRule(id: r.id)
        #expect(store.rules[0].status == .approved)
        #expect(CardStore(defaults: defaults).rules[0].status == .approved)
    }

    @Test func approveRule_withIssue_throws_andStaysPending() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        var r = rule(a, .promo, .fuel)
        r.reward = .cashbackPercent(0)
        store.rules = [r]
        #expect(throws: CardStoreError.self) { try store.approveRule(id: r.id) }
        #expect(store.rules[0].status == .pendingReview)
    }

    @Test func approveRule_base_keepsApprovedBasesOfOtherCategories() throws {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let other = rule(a, .base, .other, status: .approved)
        let dining = rule(a, .base, .dining)
        store.rules = [other, dining]
        try store.approveRule(id: dining.id)
        #expect(Set(store.rules.map(\.id)) == [other.id, dining.id])
        #expect(store.rules.allSatisfy { $0.status == .approved })
    }

    @Test func approveRule_twoPendingBases_bothSurvive() throws {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let dining = rule(a, .base, .dining), other = rule(a, .base, .other)
        store.rules = [dining, other]
        try store.approveRule(id: dining.id)
        try store.approveRule(id: other.id)
        #expect(Set(store.approvedRules.map(\.id)) == [dining.id, other.id])
    }

    @Test func approveRule_base_replacesSameCategoryBase() throws {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        var old = rule(a, .base, .dining, status: .approved); old.reward = .cashbackPercent(1)
        var new = rule(a, .base, .dining); new.reward = .cashbackPercent(2)
        store.rules = [old, new]
        try store.approveRule(id: new.id)
        #expect(store.rules.map(\.id) == [new.id])
    }

    @Test func applyReview_unknownCategoryRule_notStoredAsPending() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let bad = rule(a, .promo, .other), ok = rule(a, .promo, .dining)
        var fetch = PromoFetch(cardId: a, rules: [bad, ok], capGroups: [], statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil)
        fetch.unknownCategoryRuleIds = [bad.id]
        store.applyReview(fetch, approvedIds: [], now: now)
        #expect(!store.rules.contains { $0.id == bad.id })
        #expect(store.rules.contains { $0.id == ok.id && $0.status == .pendingReview })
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

    @Test func markRefreshed_setsAndPersists() {
        let (store, defaults, _) = makeStore()
        store.markRefreshed(month: "2026-12")
        #expect(CardStore(defaults: defaults).lastPromoRefreshMonth == "2026-12")
    }

    @Test func applyReview_duplicateBasePlusNewBase_keepsDuplicate() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let dining = rule(a, .base, .dining, status: .approved)
        let other = rule(a, .base, .other, status: .approved)
        store.rules = [dining, other]
        let dupBase = rule(a, .base, .dining), online = rule(a, .base, .online)
        store.applyReview(PromoFetch(cardId: a, rules: [dupBase, online], capGroups: [], statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil),
                          approvedIds: [dupBase.id, online.id], now: now)
        #expect(Set(store.rules.map(\.id)) == [dining.id, online.id])
    }

    @Test func applyReview_ignoresOtherCardRulesAndCapGroups() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id, b = store.cards[1].id
        let mine = rule(a, cap: "g1"), foreign = rule(b, .promo, .fuel, cap: "g2")
        store.applyReview(PromoFetch(cardId: a, rules: [mine, foreign],
                                     capGroups: [CapGroup(id: "g1", cardId: a, rewardCapTHB: 1), CapGroup(id: "g2", cardId: b, rewardCapTHB: 2)],
                                     statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil),
                          approvedIds: [mine.id, foreign.id], now: now)
        #expect(store.rules.map(\.id) == [mine.id])
        #expect(store.capGroups.map(\.id) == ["g1"])
    }

    @Test func applyReview_nilCardFields_doNotOverwrite() {
        let (store, _, _) = makeStore()
        var card = store.cards[0]
        card.statementDay = 10
        card.pointValueTHB = 0.5
        try? store.updateCard(card)
        store.applyReview(PromoFetch(cardId: card.id, rules: [], capGroups: [], statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil),
                          approvedIds: [], now: now)
        #expect(store.cards[0].statementDay == 10)
        #expect(store.cards[0].pointValueTHB == 0.5)
    }

    @Test func applyReview_duplicateBaseNotApproved_stillKeptWhenNewBaseApproved() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let dining = rule(a, .base, .dining, status: .approved)
        let other = rule(a, .base, .other, status: .approved)
        store.rules = [dining, other]
        let dupBase = rule(a, .base, .dining), online = rule(a, .base, .online)
        store.applyReview(PromoFetch(cardId: a, rules: [dupBase, online], capGroups: [], statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil),
                          approvedIds: [online.id], now: now)
        #expect(Set(store.rules.map(\.id)) == [dining.id, online.id])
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

    @Test func updateRule_replacesRuleAndSetsCap() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        var r = rule(a, status: .approved)
        store.rules = [r]
        r.note = "edited"
        store.updateRule(r, capTHB: 300)
        #expect(store.rules[0].note == "edited")
        let gid = store.rules[0].capGroupId
        #expect(gid != nil)
        #expect(store.capGroups.first { $0.id == gid }?.rewardCapTHB == 300)
    }

    @Test func updateRule_unsharedGroupEditedInPlace() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let r = rule(a, cap: "g1", status: .approved)
        store.rules = [r]
        store.capGroups = [CapGroup(id: "g1", cardId: a, rewardCapTHB: 100)]
        store.updateRule(r, capTHB: 500)
        #expect(store.rules[0].capGroupId == "g1")
        #expect(store.capGroups.map(\.rewardCapTHB) == [500])
    }

    @Test func updateRule_sharedGroupSplitsForEditedRuleOnly() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let r1 = rule(a, cap: "g1", status: .approved)
        let r2 = rule(a, .promo, .grocery, cap: "g1", status: .approved)
        store.rules = [r1, r2]
        store.capGroups = [CapGroup(id: "g1", cardId: a, rewardCapTHB: 100)]
        store.updateRule(r1, capTHB: 500)
        let newId = "\(a.uuidString)-review-\(r1.id.uuidString)"
        #expect(store.rules[0].capGroupId == newId)
        #expect(store.rules[1].capGroupId == "g1")
        #expect(store.capGroups.first { $0.id == "g1" }?.rewardCapTHB == 100)
        let g = store.capGroups.first { $0.id == newId }
        #expect(g?.rewardCapTHB == 500 && g?.cardId == a)
    }

    @Test func updateRule_sharedGroupSameCapKeepsGroup() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let r1 = rule(a, cap: "g1", status: .approved)
        let r2 = rule(a, .promo, .grocery, cap: "g1", status: .approved)
        store.rules = [r1, r2]
        store.capGroups = [CapGroup(id: "g1", cardId: a, rewardCapTHB: 100)]
        store.updateRule(r1, capTHB: 100)
        #expect(store.rules[0].capGroupId == "g1")
        #expect(store.capGroups.count == 1)
    }

    @Test func updateRule_nilCapClearsGroupId() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let r = rule(a, cap: "g1", status: .approved)
        store.rules = [r]
        store.capGroups = [CapGroup(id: "g1", cardId: a, rewardCapTHB: 100)]
        store.updateRule(r, capTHB: nil)
        #expect(store.rules[0].capGroupId == nil)
    }

    @Test func deleteRule_removesOnlyThatRule() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id
        let r1 = rule(a, status: .approved), r2 = rule(a, .promo, .fuel, status: .approved)
        store.rules = [r1, r2]
        store.deleteRule(id: r1.id)
        #expect(store.rules.map(\.id) == [r2.id])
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
