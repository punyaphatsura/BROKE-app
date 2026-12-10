//
//  GeminiCreditStoreTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

/// Pins costs at promo 1.0 / slip 0.2 so the arithmetic below doesn't follow the shipped default.
private func makeDefaults() -> UserDefaults {
    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    defaults.set(Data(#"{"promoFetch":1.0,"slipParse":0.2}"#.utf8), forKey: "geminiCreditCosts")
    return defaults
}

private let day0 = Date(timeIntervalSince1970: 1_700_000_000)
private func day(_ n: Double) -> Date { day0.addingTimeInterval(n * 86_400) }

@MainActor
struct GeminiCreditStoreTests {

    @Test func defaultCosts_promo03_slip02() {
        let store = GeminiCreditStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        #expect(store.costPerPromoFetchTHB == 0.3)
        #expect(store.costPerSlipParseTHB == 0.2)
    }

    @Test func noTopUp_recordCallIsNoOp() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        store.recordCall(.slipParse)
        #expect(store.remainingTHB == nil)
        #expect(store.lowWarningPending == false)
        #expect(GeminiCreditStore.remainingText(nil) == "ยังไม่ได้บันทึกการเติมเงิน")
    }

    @Test func topUpThenCalls_subtractCosts() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try! store.recordTopUp(amountTHB: 150, date: day(0))
        store.recordCall(.promoFetch, at: day(1))
        store.recordCall(.slipParse, at: day(1))
        #expect(abs(store.remainingTHB! - 148.8) < 0.0001)
    }

    @Test func topUpAdds_doesNotReset() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try! store.recordTopUp(amountTHB: 150, date: day(0))
        for _ in 0..<10 { store.recordCall(.promoFetch, at: day(1)) }
        try! store.recordTopUp(amountTHB: 50, date: day(2))
        #expect(abs(store.remainingTHB! - 190) < 0.0001)
    }

    @Test func crossingBelow20_setsWarningOnce() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try! store.recordTopUp(amountTHB: 20.5, date: day(0))
        store.recordCall(.promoFetch, at: day(1))
        #expect(store.lowWarningPending == true)
        store.acknowledgeLowWarning()
        store.recordCall(.slipParse, at: day(1))
        #expect(store.lowWarningPending == false)
    }

    @Test func topUpRearmsWarning() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try! store.recordTopUp(amountTHB: 20.5, date: day(0))
        store.recordCall(.promoFetch, at: day(1))
        store.acknowledgeLowWarning()
        try! store.recordTopUp(amountTHB: 100, date: day(2))
        #expect(store.lowWarningPending == false)
        for _ in 0..<100 { store.recordCall(.promoFetch, at: day(3)) }
        #expect(store.remainingTHB! < 20)
        #expect(store.lowWarningPending == true)
    }

    @Test func overspend_clampsDisplayAtZero() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try! store.recordTopUp(amountTHB: 1, date: day(0))
        store.recordCall(.promoFetch, at: day(1))
        store.recordCall(.promoFetch, at: day(1))
        #expect(GeminiCreditStore.remainingText(store.remainingTHB) == "เหลือ ~0฿")
        #expect(store.lowWarningPending == true)
    }

    @Test func markDepleted_setsZero() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try! store.recordTopUp(amountTHB: 150, date: day(0))
        store.markDepleted()
        #expect(store.remainingTHB == 0)
    }

    @Test func markDepleted_withoutTopUp_setsZeroNoWarning() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        store.markDepleted()
        #expect(store.remainingTHB == 0)
        #expect(store.lowWarningPending == false)
    }

    @Test func remainingText_roundsToWholeBaht() {
        #expect(GeminiCreditStore.remainingText(138.4) == "เหลือ ~138฿")
    }

    @Test func runOut_nilUnder7Days() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try! store.recordTopUp(amountTHB: 100, date: day(0))
        store.recordCall(.promoFetch, at: day(1))
        #expect(store.projectedRunOutDate(now: day(6)) == nil)
    }

    @Test func runOut_nilWithNoSpend() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try! store.recordTopUp(amountTHB: 100, date: day(0))
        #expect(store.projectedRunOutDate(now: day(20)) == nil)
    }

    @Test func runOut_projectsFromDailyAverage() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try! store.recordTopUp(amountTHB: 100, date: day(0))
        for _ in 0..<10 { store.recordCall(.promoFetch, at: day(5)) }
        let date = store.projectedRunOutDate(now: day(10))
        #expect(date != nil)
        #expect(abs(date!.timeIntervalSince(day(100))) < 1)
    }

    @Test func runOutText_buddhistYearThai() {
        var comps = DateComponents()
        comps.year = 2027; comps.month = 3; comps.day = 15; comps.hour = 12
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let date = cal.date(from: comps)!
        #expect(GeminiCreditStore.runOutText(date) == "หมดราว มี.ค. 2570")
        #expect(GeminiCreditStore.runOutText(date, timeZone: TimeZone(identifier: "Asia/Bangkok")!) == "หมดราว มี.ค. 2570")
        #expect(GeminiCreditStore.runOutText(nil) == "ยังประเมินวันหมดไม่ได้")
    }

    @Test func setCost_rejectsNonPositive() throws {
        let defaults = makeDefaults()
        let store = GeminiCreditStore(defaults: defaults)
        #expect(throws: (any Error).self) { try store.setCost(.promoFetch, thb: 0) }
        #expect(throws: (any Error).self) { try store.setCost(.slipParse, thb: -1) }
        try store.setCost(.slipParse, thb: 0.5)
        #expect(store.costPerSlipParseTHB == 0.5)
        let again = GeminiCreditStore(defaults: defaults)
        #expect(again.costPerSlipParseTHB == 0.5)
        #expect(again.costPerPromoFetchTHB == 1.0)
    }

    @Test func persistsAcrossInstances() {
        let defaults = makeDefaults()
        let store = GeminiCreditStore(defaults: defaults)
        try! store.recordTopUp(amountTHB: 100, date: day(0))
        store.recordCall(.promoFetch, at: day(1))
        let again = GeminiCreditStore(defaults: defaults)
        #expect(again.remainingTHB == store.remainingTHB)
    }

    @Test func startingBelow20_warnsOnFirstCallThenOnce() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try! store.recordTopUp(amountTHB: 15, date: day(0))
        store.recordCall(.slipParse, at: day(1))
        #expect(store.lowWarningPending == true)
        store.acknowledgeLowWarning()
        store.recordCall(.slipParse, at: day(1))
        #expect(store.lowWarningPending == false)
    }

    @Test func topUpWhileStillLow_rearms() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try! store.recordTopUp(amountTHB: 15, date: day(0))
        store.recordCall(.slipParse, at: day(1))
        store.acknowledgeLowWarning()
        try! store.recordTopUp(amountTHB: 5, date: day(2))
        #expect(store.remainingTHB! < 20)
        store.recordCall(.slipParse, at: day(3))
        #expect(store.lowWarningPending == true)
    }

    @Test func recordTopUp_rejectsNonPositive() throws {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try store.recordTopUp(amountTHB: 50, date: day(0))
        #expect(throws: (any Error).self) { try store.recordTopUp(amountTHB: 0, date: day(1)) }
        #expect(throws: (any Error).self) { try store.recordTopUp(amountTHB: -5, date: day(1)) }
        #expect(store.remainingTHB == 50)
    }

    @Test func pendingWarning_persistsUntilAcknowledged() {
        let defaults = makeDefaults()
        let store = GeminiCreditStore(defaults: defaults)
        try! store.recordTopUp(amountTHB: 15, date: day(0))
        store.recordCall(.slipParse, at: day(1))
        #expect(GeminiCreditStore(defaults: defaults).lowWarningPending == true)
        store.acknowledgeLowWarning()
        #expect(GeminiCreditStore(defaults: defaults).lowWarningPending == false)
    }

    @Test func topUpAfterOvershootStartsFromZero() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        try! store.recordTopUp(amountTHB: 1, date: day(0))
        store.recordCall(.promoFetch, at: day(1))
        store.recordCall(.promoFetch, at: day(1))
        try! store.recordTopUp(amountTHB: 150, date: day(2))
        #expect(store.remainingTHB == 150)
    }

    @Test func noWarningAfterDepletedWithoutTopUp() {
        let store = GeminiCreditStore(defaults: makeDefaults())
        store.markDepleted()
        store.recordCall(.slipParse, at: day(1))
        #expect(store.lowWarningPending == false)
    }

    @Test func topUpClearsPendingWarning() {
        let defaults = makeDefaults()
        let store = GeminiCreditStore(defaults: defaults)
        try! store.recordTopUp(amountTHB: 25, date: day(0))
        for _ in 0..<6 { store.recordCall(.promoFetch, at: day(1)) }
        #expect(store.lowWarningPending == true)
        try! store.recordTopUp(amountTHB: 100, date: day(2))
        #expect(store.lowWarningPending == false)
        #expect(GeminiCreditStore(defaults: defaults).lowWarningPending == false)
    }
}
