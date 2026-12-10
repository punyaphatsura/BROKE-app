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
                          approvedIds: [r.id], applyCardFields: true, now: now)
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
                          approvedIds: [], applyCardFields: false, now: now)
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
                          approvedIds: [dup.id, fresh.id], applyCardFields: false, now: now)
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
        store.applyReview(fetch, approvedIds: [], applyCardFields: false, now: now)
        #expect(store.rules.contains { $0.id == oldBase.id })
        #expect(store.rules.contains { $0.id == newBase.id && $0.status == .pendingReview })
        store.applyReview(fetch, approvedIds: [newBase.id], applyCardFields: false, now: now)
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
                          approvedIds: [ok.id], applyCardFields: false, now: now)
        #expect(!store.rules.contains { $0.id == old.id })
        #expect(store.rules.first { $0.id == no.id }?.status == .pendingReview)
        #expect(store.approvedRules.map(\.id) == [ok.id])
    }

    @Test func applyReview_upsertsCapGroups_andCardFields() {
        let (store, defaults, _) = makeStore()
        let a = store.cards[0].id
        store.capGroups = [CapGroup(id: "g1", cardId: a, rewardCapTHB: 100)]
        let r = rule(a, cap: "g1"), p = rule(a, .promo, .fuel, cap: "g2")
        let fetch = PromoFetch(cardId: a, rules: [r, p],
                               capGroups: [CapGroup(id: "g1", cardId: a, rewardCapTHB: 500),
                                           CapGroup(id: "g2", cardId: a, rewardCapTHB: 200),
                                           CapGroup(id: "g3", cardId: a, rewardCapTHB: 9)],
                               statementDay: 25, pointValueTHB: 0.25, sources: [], searchSuggestionsHTML: nil)
        store.applyReview(fetch, approvedIds: [r.id], applyCardFields: true, now: now)
        #expect(store.capGroups.count == 2)
        #expect(store.capGroups.first { $0.id == "g1" }?.rewardCapTHB == 500)
        #expect(store.capGroups.contains { $0.id == "g2" })
        #expect(store.cards[0].statementDay == 25)
        #expect(store.cards[0].pointValueTHB == 0.25)
        #expect(CardStore(defaults: defaults).rules.count == 2)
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
                          approvedIds: [dupBase.id, online.id], applyCardFields: false, now: now)
        #expect(Set(store.rules.map(\.id)) == [dining.id, online.id])
    }

    @Test func applyReview_ignoresOtherCardRulesAndCapGroups() {
        let (store, _, _) = makeStore()
        let a = store.cards[0].id, b = store.cards[1].id
        let mine = rule(a, cap: "g1"), foreign = rule(b, .promo, .fuel, cap: "g2")
        store.applyReview(PromoFetch(cardId: a, rules: [mine, foreign],
                                     capGroups: [CapGroup(id: "g1", cardId: a, rewardCapTHB: 1), CapGroup(id: "g2", cardId: b, rewardCapTHB: 2)],
                                     statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil),
                          approvedIds: [mine.id, foreign.id], applyCardFields: false, now: now)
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
                          approvedIds: [], applyCardFields: true, now: now)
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
                          approvedIds: [online.id], applyCardFields: false, now: now)
        #expect(Set(store.rules.map(\.id)) == [dining.id, online.id])
    }
}
