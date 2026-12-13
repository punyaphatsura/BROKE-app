//
//  PromoRefresherTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

@MainActor
private final class Stub {
    var calls: [UUID: Int] = [:]
    var includeBaseSeen: [UUID: Bool] = [:]
    var everydaySeen: [UUID: Reward?] = [:]
    var cardPagesSeen: [UUID: [String]] = [:]
    var mode: Mode = .empty
    var gate: CheckedContinuation<Void, Never>?
    var gateFirst = false
    enum Mode { case empty, promo, fail, depleted }

    var total: Int { calls.values.reduce(0, +) }

    func fetch(_ card: CreditCard, _ includeBase: Bool, _ month: Date, everyday: Reward? = nil,
               cardPages: [String] = []) async throws -> PromoFetch {
        calls[card.id, default: 0] += 1
        includeBaseSeen[card.id] = includeBase
        everydaySeen[card.id] = everyday
        cardPagesSeen[card.id] = cardPages
        if gateFirst {
            gateFirst = false
            await withCheckedContinuation { gate = $0 }
        }
        let rules: [CardRule]
        switch mode {
        case .fail: throw NSError(domain: "CardPromo", code: 1, userInfo: [NSLocalizedDescriptionKey: "boom"])
        case .depleted:
            throw NSError(domain: "CardPromo", code: 2, userInfo: [NSLocalizedDescriptionKey: SlipExtractionService.creditsDepletedMessage])
        case .promo:
            rules = [CardRule(cardId: card.id, kind: .promo, spendCategory: .dining, reward: .cashbackPercent(5),
                              validTo: Date(timeIntervalSince1970: 4_000_000_000))]
        case .empty: rules = []
        }
        return emptyFetch(card.id, rules)
    }
}

private func emptyFetch(_ id: UUID, _ rules: [CardRule] = []) -> PromoFetch {
    PromoFetch(cardId: id, rules: rules, capGroups: [], statementDay: nil, pointValueTHB: nil, sources: [], searchSuggestionsHTML: nil)
}

private let gregorian = Calendar(identifier: .gregorian)
private let now = Date(timeIntervalSince1970: 1_800_000_000)

@MainActor
private func make(disabled: Bool = false) -> (PromoRefresher, CardStore, Stub) {
    let store = CardStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let stub = Stub()
    let refresher = PromoRefresher(cardStore: store, autoFetchDisabled: disabled, fetch: { try await stub.fetch($0.card, $0.includeBase, $0.month, everyday: $0.everyday, cardPages: $0.cardPages) })
    return (refresher, store, stub)
}

@MainActor
struct PromoRefresherTests {

    @Test func autoFetchDisabled_makesNoCalls() async {
        let (r, _, stub) = make(disabled: true)
        await r.runAutomatic(now: now)
        #expect(stub.total == 0)
    }

    @Test func autoRun_fetchesOnlyDueActiveCards() async throws {
        let (r, store, stub) = make()
        store.applyFetch(emptyFetch(store.cards[0].id), month: CardStore.monthKey(now), now: now)
        var off = store.cards[1]; off.isActive = false
        try store.updateCard(off)
        await r.runAutomatic(now: now)
        #expect(Set(stub.calls.keys) == Set(store.cards.dropFirst(2).map(\.id)))
    }

    @Test func autoRun_success_stampsMonth_andCountsPromos() async {
        let (r, store, stub) = make()
        stub.mode = .promo
        await r.runAutomatic(now: now)
        let id = store.cards[0].id
        #expect(r.states[id] == .done(count: 1))
        #expect(store.fetchInfo[id]?.month == CardStore.monthKey(now))
        #expect(!r.isRunning)
    }

    @Test func autoRun_emptyResult_stampsMonth() async {
        let (r, store, _) = make()
        await r.runAutomatic(now: now)
        let id = store.cards[0].id
        #expect(r.states[id] == .done(count: 0))
        #expect(store.fetchInfo[id]?.month == CardStore.monthKey(now))
    }

    @Test func autoRun_failure_keepsRules_stampsAttemptDay() async {
        let (r, store, stub) = make()
        stub.mode = .fail
        let rulesBefore = store.rules
        await r.runAutomatic(now: now)
        let id = store.cards[0].id
        #expect(store.rules == rulesBefore)
        #expect(store.attemptDays[id] == CardStore.dayKey(now))
        #expect(store.fetchInfo[id] == nil)
        #expect(r.states[id] == .failed("boom"))
    }

    @Test func autoRun_failedToday_notRetried_untilTomorrow() async {
        let (r, store, stub) = make()
        stub.mode = .fail
        await r.runAutomatic(now: now)
        let first = stub.total
        #expect(first == store.cards.count)
        await r.runAutomatic(now: now)
        #expect(stub.total == first)
        let tomorrow = gregorian.date(byAdding: .day, value: 1, to: now)!
        await r.runAutomatic(now: tomorrow)
        #expect(stub.total == first * 2)
        #expect(stub.calls.values.allSatisfy { $0 == 2 })
    }

    @Test func autoRun_monthRollover_refetches() async {
        let (r, _, stub) = make()
        await r.runAutomatic(now: now)
        await r.runAutomatic(now: now)
        #expect(stub.calls.values.allSatisfy { $0 == 1 })
        let next = gregorian.date(byAdding: .month, value: 1, to: now)!
        await r.runAutomatic(now: next)
        #expect(stub.calls.values.allSatisfy { $0 == 2 })
    }

    @Test func retry_ignoresAttemptStamp_andDoesNotChangeIt() async {
        let (r, store, stub) = make()
        stub.mode = .fail
        await r.runAutomatic(now: now)
        let id = store.cards[0].id
        let stamp = store.attemptDays[id]
        await r.retry(id, now: now)
        #expect(stub.calls[id] == 2)
        #expect(store.attemptDays[id] == stamp)
    }

    @Test func autoRun_stampsAttemptBeforeFetch() async {
        let store = CardStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let id = store.cards[0].id
        var stampedDuringFetch: String?
        let r = PromoRefresher(cardStore: store, autoFetchDisabled: false, fetch: { request in
            let card = request.card
            if card.id == id { stampedDuringFetch = store.attemptDays[id] }
            return emptyFetch(card.id)
        })
        await r.runAutomatic(now: now)
        #expect(stampedDuringFetch == CardStore.dayKey(now))
    }

    @Test func emptyRun_keepsDepletedFlag() async {
        let (r, store, stub) = make()
        stub.mode = .depleted
        await r.runAutomatic(now: now)
        #expect(r.depleted)
        #expect(r.cardsDue(now: now).isEmpty)
        await r.runAutomatic(now: now)
        #expect(r.depleted)
        _ = store
    }

    @Test func refreshAll_fetchesEveryActiveCard_evenIfFetchedThisMonth() async throws {
        let (r, store, stub) = make()
        store.applyFetch(emptyFetch(store.cards[0].id), month: CardStore.monthKey(now), now: now)
        var off = store.cards[1]; off.isActive = false
        try store.updateCard(off)
        await r.refreshAll(now: now)
        #expect(stub.total == store.cards.count - 1)
        #expect(stub.calls[off.id] == nil)
    }

    @Test func depleted_stopsRun_andStampsRemaining() async {
        let (r, store, stub) = make()
        stub.mode = .depleted
        let due = r.cardsDue(now: now)
        await r.runAutomatic(now: now)
        #expect(stub.total == 1)
        #expect(r.depleted)
        #expect(due.allSatisfy { store.attemptDays[$0.id] == CardStore.dayKey(now) })
        #expect(due.dropFirst().allSatisfy { r.states[$0.id] == nil })
        #expect(!r.isRunning)
    }

    @Test func triggerWhileRunning_isIgnored() async {
        let (r, store, stub) = make()
        stub.gateFirst = true
        let first = Task { await r.runAutomatic(now: now) }
        while stub.gate == nil { await Task.yield() }
        #expect(r.isRunning)
        await r.runAutomatic(now: now)
        #expect(stub.total == 1)
        stub.gate?.resume()
        await first.value
        #expect(stub.total == store.cards.count)
        #expect(stub.calls.values.allSatisfy { $0 == 1 })
    }

    @Test func includeBase_onlyWhenCardHasNoBase_andTheEverydayRateIsPassed() async {
        let (r, store, stub) = make()
        let a = store.cards[0].id
        store.rules = [CardRule(cardId: a, kind: .base, spendCategory: .dining, reward: .cashbackPercent(2)),
                       CardRule(cardId: a, kind: .base, spendCategory: .other, reward: .cashbackPercent(1))]
        await r.refreshAll(now: now)
        #expect(stub.includeBaseSeen[a] == false)
        #expect(stub.includeBaseSeen[store.cards[1].id] == true)
        #expect(stub.everydaySeen[a] == .some(.cashbackPercent(1)))
        #expect(stub.everydaySeen[store.cards[1].id] == .some(nil))
    }

    @Test func cardPages_areTheSourcesOfItsBaseRatesAndStandingBenefits() async {
        let (r, store, stub) = make()
        let a = store.cards[0].id
        func sourced(_ kind: RuleKind, _ url: String, validTo: Date? = nil) -> CardRule {
            var rule = CardRule(cardId: a, kind: kind, spendCategory: .other, reward: .cashbackPercent(1), validTo: validTo)
            rule.sourceURL = url
            return rule
        }
        store.rules = [sourced(.base, "https://www.uob.co.th/card"), sourced(.base, "https://www.uob.co.th/card"),
                       sourced(.promo, "https://www.uob.co.th/campaign", validTo: Date(timeIntervalSince1970: 4_000_000_000)),
                       sourced(.promo, "https://www.savcurv.com/card"),
                       sourced(.promo, "https://www.uob.co.th/benefits"), sourced(.promo, "https://www.uob.co.th/third")]
        await r.refreshAll(now: now)
        #expect(stub.cardPagesSeen[a] == ["https://www.uob.co.th/card", "https://www.uob.co.th/benefits", "https://www.uob.co.th/third"])
        #expect(stub.cardPagesSeen[store.cards[1].id] == [])
    }

    @Test func cardPages_startWithTheCardsOwnPage() {
        var card = CreditCard(name: "A", searchName: "A")
        card.pageURL = "https://www.cardx.co.th/card"
        var rule = CardRule(cardId: card.id, kind: .base, spendCategory: .other, reward: .cashbackPercent(1))
        rule.sourceURL = "https://www.cardx.co.th/benefits"
        var copy = rule
        copy.sourceURL = "https://www.cardx.co.th/card"
        let third = { var r = rule; r.sourceURL = "https://www.cardx.co.th/third"; return r }()
        #expect(PromoRefresher.cardPages(card, rules: [copy, rule, third]) == ["https://www.cardx.co.th/card", "https://www.cardx.co.th/benefits", "https://www.cardx.co.th/third"])
        card.promotionsPageURL = "https://www.cardx.co.th/promotions"
        #expect(PromoRefresher.cardPages(card, rules: [copy, rule, third]) == ["https://www.cardx.co.th/card", "https://www.cardx.co.th/promotions", "https://www.cardx.co.th/benefits"])
    }

    @Test func refreshCost_isActiveCardsTimesCost() {
        let (r, store, _) = make()
        let active = store.cards.filter(\.isActive).count
        #expect(r.refreshCostTHB(costPerFetch: 0.3) == Double(active) * 0.3)
    }
}
