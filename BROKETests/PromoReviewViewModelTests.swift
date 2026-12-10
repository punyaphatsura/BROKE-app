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

    @Test func proposedCardFields_shownOnlyWithBaseRule() {
        let card = makeStore().cards[0]
        let vm = PromoReviewViewModel(cardStore: makeStore())
        var f = fetch(card, rules: [rule(card, kind: .base)])
        f.pointValueTHB = 0.2; f.statementDay = 25
        #expect(vm.proposedCardFields(f) == "มูลค่าแต้ม 0.2฿ · ตัดรอบวันที่ 25 — ใช้เมื่ออนุมัติกฎปกติ")
        f.rules = [rule(card)]
        #expect(vm.proposedCardFields(f) == nil)
    }

    @Test func finish_noBaseApproved_leavesOwnerPointValue() async {
        let store = makeStore()
        var card = store.cards[0]
        card.pointValueTHB = 0.1
        try? store.updateCard(card)
        let base = rule(card, kind: .base), promo = rule(card)
        var f = fetch(card, rules: [base, promo]); f.pointValueTHB = 0.2
        let vm = PromoReviewViewModel(cardStore: store) { c, _ in c.id == card.id ? f : fetch(c, rules: []) }
        await vm.load()
        vm.approved = [promo.id]
        vm.finish(now: Date())
        #expect(store.cards[0].pointValueTHB == 0.1)
    }

    @Test func finish_baseApproved_appliesPointValue() async {
        let store = makeStore()
        let card = store.cards[0]
        let base = rule(card, kind: .base)
        var f = fetch(card, rules: [base]); f.pointValueTHB = 0.2
        let vm = PromoReviewViewModel(cardStore: store) { c, _ in c.id == card.id ? f : fetch(c, rules: []) }
        await vm.load()
        vm.approved = [base.id]
        vm.finish(now: Date())
        #expect(store.cards[0].pointValueTHB == 0.2)
    }

    @Test func describe_appendsValidTo() {
        let card = makeStore().cards[0]
        var r = rule(card)
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        r.validTo = c.date(from: DateComponents(year: 2026, month: 12, day: 31))
        #expect(PromoReviewViewModel.describe(r, card: card) == "โปร · อาหาร · เงินคืน 5% · ถึง 31/12")
    }

    @Test func num_roundsToTwoDecimals_trimsZeros() {
        #expect(PromoReviewViewModel.num(0.07) == "0.07")
        #expect(PromoReviewViewModel.num(1) == "1")
        #expect(PromoReviewViewModel.num(0.1 + 0.2) == "0.3")
        #expect(PromoReviewViewModel.num(0.0666666) == "0.07")
        #expect(PromoReviewViewModel.num(1.5) == "1.5")
        let card = makeStore().cards[0]
        #expect(PromoReviewViewModel.describe(rule(card, reward: .pointsPerTHB(0.0700000001)), card: card) == "โปร · อาหาร · x0.07 แต้ม/บาท")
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
                == "โปร · อาหาร · เงินคืน 5% เพิ่มจากปกติ · สูงสุด 300฿/รอบ · ขั้นต่ำ 500฿ · ต้องลงทะเบียน")
        var p = rule(card, reward: .pointsPerTHB(2)); p.spendCategory = .online; p.merchants = ["Shopee", "Lazada"]
        #expect(PromoReviewViewModel.describe(p, card: card) == "โปร · Shopee, Lazada · x2 แต้ม/บาท")
        let base = rule(card, kind: .base)
        #expect(PromoReviewViewModel.describe(base, card: card) == "ปกติ · อาหาร · เงินคืน 5%")
        let i = rule(card, kind: .info, reward: nil)
        var info = i; info.note = "ใช้ครบ 3,000 รับ 300"
        #expect(PromoReviewViewModel.describe(info, card: card) == "ใช้ครบ 3,000 รับ 300")
    }

    @Test func finish_ruleEditedIntoIssue_isNotApproved() async {
        let store = makeStore()
        let card = store.cards[0]
        let r = rule(card)
        let vm = PromoReviewViewModel(cardStore: store) { c, _ in c.id == card.id ? fetch(card, rules: [r]) : fetch(c, rules: []) }
        await vm.load()
        vm.approved = [r.id]
        var edited = r; edited.reward = nil
        vm.update(edited)
        #expect(vm.approved.isEmpty)
        vm.approved = [r.id] // backstop: even if still present, finish filters it
        vm.finish(now: Date())
        #expect(!store.rules.contains { $0.id == r.id && $0.status == .approved })
    }

    @Test func update_capOnSharedGroup_splitsGroup() async {
        let store = makeStore()
        let card = store.cards[0]
        var a = rule(card), b = rule(card)
        a.capGroupId = "g"; b.capGroupId = "g"
        b.spendCategory = .online
        let g = CapGroup(id: "g", cardId: card.id, rewardCapTHB: 300)
        let vm = PromoReviewViewModel(cardStore: store) { c, _ in c.id == card.id ? fetch(card, rules: [a, b], caps: [g]) : fetch(c, rules: []) }
        await vm.load()
        vm.update(a, capTHB: 500)
        vm.approved = [a.id, b.id]
        vm.finish(now: Date())
        let sa = store.rules.first { $0.id == a.id }!, sb = store.rules.first { $0.id == b.id }!
        #expect(sa.capGroupId == "\(card.id.uuidString)-review-\(a.id.uuidString)")
        #expect(sb.capGroupId == "g")
        #expect(store.capGroups.first { $0.id == "g" }?.rewardCapTHB == 300)
        #expect(store.capGroups.first { $0.id == sa.capGroupId }?.rewardCapTHB == 500)
    }

    @Test func retryTwice_fetchesOnce_andStartIsNoOpWhenLoaded() async {
        let store = makeStore()
        let card = store.cards[0]
        var count = 0
        let vm = PromoReviewViewModel(cardStore: store) { c, _ in count += 1; return fetch(c, rules: []) }
        vm.states[card.id] = .failed("x")
        let t = vm.retry(card.id)
        #expect(vm.retry(card.id) == nil)
        await t?.value
        #expect(count == 1)
        vm.start()
        #expect(count == 1)
    }

    @Test func finish_withNoActiveCards_doesNotMarkRefreshed() {
        let store = makeStore()
        for i in store.cards.indices { store.cards[i].isActive = false }
        let vm = PromoReviewViewModel(cardStore: store) { c, _ in fetch(c, rules: []) }
        vm.finish(now: Date())
        #expect(store.lastPromoRefreshMonth == nil)
    }
}
