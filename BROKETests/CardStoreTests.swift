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
}
