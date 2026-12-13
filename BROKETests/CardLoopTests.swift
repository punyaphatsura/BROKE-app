//
//  CardLoopTests.swift
//  BROKETests
//

import Testing
@testable import BROKE

struct CardLoopTests {
    @Test func slots_threeCopiesWhenThereIsMoreThanOneCard() {
        #expect(CardLoop.slots(count: 4) == 12)
        #expect(CardLoop.slots(count: 1) == 1)
        #expect(CardLoop.slots(count: 0) == 0)
    }

    @Test func start_isTheFirstCardOfTheMiddleCopy() {
        #expect(CardLoop.start(count: 4) == 4)
        #expect(CardLoop.start(count: 1) == 0)
    }

    @Test func card_wrapsEverySlotToItsCard() {
        #expect(CardLoop.card(at: 0, count: 4) == 0)
        #expect(CardLoop.card(at: 7, count: 4) == 3)
        #expect(CardLoop.card(at: 11, count: 4) == 3)
    }

    @Test func recentered_movesAnEdgeSlotToTheSameCardInTheMiddle() {
        #expect(CardLoop.recentered(3, count: 4) == 7)    // last card, first copy
        #expect(CardLoop.recentered(8, count: 4) == 4)    // first card, last copy
        #expect(CardLoop.recentered(5, count: 4) == nil)  // already in the middle
        #expect(CardLoop.recentered(0, count: 1) == nil)  // one card does not loop
        #expect(CardLoop.recentered(20, count: 4) == 4)   // a slot left over from more cards
    }
}
