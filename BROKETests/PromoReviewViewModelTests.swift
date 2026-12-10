//
//  PromoReviewViewModelTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

private struct StubError: Error {}

private func makeStore() -> CardStore {
    CardStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
}

private func rule(_ card: CreditCard, kind: RuleKind = .promo, reward: Reward? = .cashbackPercent(5)) -> CardRule {
    CardRule(cardId: card.id, kind: kind, spendCategory: .dining, reward: reward)
}

private func fetch(_ card: CreditCard, rules: [CardRule], caps: [CapGroup] = []) -> PromoFetch {
    PromoFetch(cardId: card.id, rules: rules, capGroups: caps, statementDay: nil, pointValueTHB: nil,
               sources: [], searchSuggestionsHTML: nil)
}

@MainActor
struct PromoReviewViewModelTests {

    @Test func finish_withAFailedCard_doesNotMarkRefreshed_butAppliesOthers() async {
        let store = makeStore()
        let good = store.cards[0], bad = store.cards[1]
        let r = rule(good)
        let vm = PromoReviewViewModel(cardStore: store) { card, _ in
            if card.id == bad.id { throw StubError() }
            return card.id == good.id ? fetch(good, rules: [r]) : fetch(card, rules: [])
        }
        await vm.load()
        vm.approved = [r.id]
        vm.finish(now: Date())
        #expect(store.lastPromoRefreshMonth == nil)
        #expect(store.rules.contains { $0.id == r.id && $0.status == .approved })
    }

    @Test func finish_allLoaded_marksCurrentMonth() async {
        let store = makeStore()
        let vm = PromoReviewViewModel(cardStore: store) { card, _ in fetch(card, rules: []) }
        await vm.load()
        var comps = DateComponents(); comps.year = 2026; comps.month = 12; comps.day = 10
        vm.finish(now: Calendar(identifier: .gregorian).date(from: comps)!)
        #expect(store.lastPromoRefreshMonth == "2026-12")
    }

    @Test func approveAll_skipsRulesWithValidationIssue() async {
        let store = makeStore()
        let card = store.cards[0]
        let ok = rule(card), noReward = rule(card, reward: nil), unknownKind = rule(card, kind: .info)
        var f = fetch(card, rules: [ok, noReward, unknownKind])
        f.unknownKindRuleIds = [unknownKind.id]
        let vm = PromoReviewViewModel(cardStore: store) { c, _ in c.id == card.id ? f : fetch(c, rules: []) }
        await vm.load()
        vm.approveAll(card.id)
        #expect(vm.approved == [ok.id])
    }

    @Test func includeBase_onlyWhenNoApprovedBase() async {
        let store = makeStore()
        let card = store.cards[0]
        var base = rule(card, kind: .base); base.status = .approved
        store.rules = [base]
        var seen: [UUID: Bool] = [:]
        let vm = PromoReviewViewModel(cardStore: store) { c, inc in seen[c.id] = inc; return fetch(c, rules: []) }
        await vm.load()
        #expect(seen[card.id] == false)
        #expect(seen[store.cards[1].id] == true)
    }

    @Test func finish_appliesCardFieldsOnlyOnFirstSeeding() async {
        let store = makeStore()
        let card = store.cards[0]
        var f = fetch(card, rules: [])
        f.statementDay = 12
        let vm = PromoReviewViewModel(cardStore: store) { c, _ in c.id == card.id ? f : fetch(c, rules: []) }
        await vm.load()
        vm.finish(now: Date())
        #expect(store.cards[0].statementDay == 12)

        var base = rule(card, kind: .base); base.status = .approved
        store.rules = [base]
        store.cards[0].statementDay = 5
        let vm2 = PromoReviewViewModel(cardStore: store) { c, _ in c.id == card.id ? f : fetch(c, rules: []) }
        await vm2.load()
        vm2.finish(now: Date())
        #expect(store.cards[0].statementDay == 5)
    }

    @Test func updateAndDelete_mutateFetchAndClearFlags() async {
        let store = makeStore()
        let card = store.cards[0]
        let r = rule(card, kind: .info, reward: nil)
        var f = fetch(card, rules: [r])
        f.unknownKindRuleIds = [r.id]
        let vm = PromoReviewViewModel(cardStore: store) { c, _ in c.id == card.id ? f : fetch(c, rules: []) }
        await vm.load()
        var edited = r; edited.kind = .promo; edited.reward = .cashbackPercent(3)
        vm.update(edited, capTHB: 200)
        guard case .loaded(let g) = vm.states[card.id] else { Issue.record("not loaded"); return }
        #expect(g.rules[0].kind == .promo)
        #expect(g.unknownKindRuleIds.isEmpty)
        #expect(g.capGroups.first?.rewardCapTHB == 200)
        #expect(g.rules[0].capGroupId == g.capGroups.first?.id)
        vm.approved = [r.id]
        vm.delete(r.id)
        guard case .loaded(let h) = vm.states[card.id] else { Issue.record("not loaded"); return }
        #expect(h.rules.isEmpty)
        #expect(vm.approved.isEmpty)
    }

    @Test func describe_formatsThaiLine() {
        let card = makeStore().cards[0]
        var r = rule(card)
        r.stacksOnBase = true
        r.minSpendPerTxn = 500
        r.requiresRegistration = true
        r.capGroupId = "g"
        let caps = [CapGroup(id: "g", cardId: card.id, rewardCapTHB: 300)]
        #expect(PromoReviewViewModel.describe(r, card: card, capGroups: caps)
                == "อาหาร · เงินคืน 5% เพิ่มจากปกติ · สูงสุด 300฿/รอบ · ขั้นต่ำ 500฿ · ต้องลงทะเบียน")
        var p = rule(card, reward: .pointsPerTHB(2)); p.spendCategory = .online; p.merchants = ["Shopee", "Lazada"]
        #expect(PromoReviewViewModel.describe(p, card: card) == "Shopee, Lazada · x2 แต้ม/บาท")
        let i = rule(card, kind: .info, reward: nil)
        var info = i; info.note = "ใช้ครบ 3,000 รับ 300"
        #expect(PromoReviewViewModel.describe(info, card: card) == "ใช้ครบ 3,000 รับ 300")
    }
}
