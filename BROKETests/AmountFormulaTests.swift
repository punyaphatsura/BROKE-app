//
//  AmountFormulaTests.swift
//  BROKETests
//

import Testing
@testable import BROKE

struct AmountFormulaTests {

    // MARK: - evaluate

    @Test func plainNumbersPassThrough() {
        #expect(AmountFormula.evaluate("213") == 213)
        #expect(AmountFormula.evaluate("213.0") == 213)
        #expect(AmountFormula.evaluate("12.") == 12)
        #expect(AmountFormula.evaluate("") == nil)
    }

    @Test func multiplyAndDivideBindTighterThanPlusAndMinus() {
        #expect(AmountFormula.evaluate("100+50×2") == 200)
        #expect(AmountFormula.evaluate("300−100÷4") == 275)
    }

    @Test func percentAfterPlusOrMinusIsAShareOfTheRunningTotal() {
        #expect(AmountFormula.evaluate("200−10%") == 180)
        #expect(AmountFormula.evaluate("200+7%") == 214)
    }

    @Test func percentInAProductIsAFraction() {
        #expect(AmountFormula.evaluate("50%") == 0.5)
        #expect(AmountFormula.evaluate("400×25%") == 100)
    }

    @Test func trailingOperatorIsIgnored() {
        #expect(AmountFormula.evaluate("120+") == 120)
    }

    @Test func roundsToSatang() {
        #expect(AmountFormula.evaluate("100÷3") == 33.33)
        #expect(AmountFormula.evaluate("0.1+0.2") == 0.3)
    }

    @Test func rejectsWhatIsNotAnAmount() {
        #expect(AmountFormula.evaluate("5÷0") == nil)
        #expect(AmountFormula.evaluate("100−200") == nil)
        #expect(AmountFormula.evaluate("abc") == nil)
    }

    @Test func formatDropsNeedlessDecimals() {
        #expect(AmountFormula.format(200) == "200")
        #expect(AmountFormula.format(12.5) == "12.5")
        #expect(AmountFormula.format(33.33) == "33.33")
        #expect(AmountFormula.format(1200000) == "1200000")
    }

    // MARK: - applying keys

    private func type(_ keys: [AmountFormula.Key], into text: String = "") -> String {
        keys.reduce(text) { AmountFormula.applying($1, to: $0) }
    }

    @Test func operatorReplacesAPendingOperator() {
        #expect(type([.digit("5"), .op("+"), .op("×")]) == "5×")
    }

    @Test func operatorNeedsANumberFirst() {
        #expect(type([.op("+")]) == "")
    }

    @Test func leadingZeroIsReplaced() {
        #expect(type([.digit("0"), .digit("7")]) == "7")
        #expect(type([.digit("1"), .op("+"), .digit("0"), .digit("5")]) == "1+5")
    }

    @Test func dotStartsWithZeroAndAppearsOncePerNumber() {
        #expect(type([.dot]) == "0.")
        #expect(type([.digit("1"), .dot, .dot, .digit("5")]) == "1.5")
        #expect(type([.digit("1"), .dot, .digit("5"), .op("+"), .dot]) == "1.5+0.")
    }

    @Test func percentOnlyFollowsANumber() {
        #expect(type([.percent]) == "")
        #expect(type([.digit("5"), .op("+"), .percent]) == "5+")
        #expect(type([.digit("5"), .percent, .percent]) == "5%")
        #expect(type([.digit("5"), .percent, .digit("1")]) == "5%")
    }

    @Test func deleteClearAndEquals() {
        #expect(type([.delete], into: "12+3") == "12+")
        #expect(type([.clear], into: "12+3") == "")
        #expect(type([.equals], into: "100+50×2") == "200")
        #expect(type([.equals], into: "5÷0") == "5÷0")
    }
}
