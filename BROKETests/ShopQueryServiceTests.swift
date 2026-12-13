//
//  ShopQueryServiceTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

@MainActor
struct ShopQueryServiceTests {
    private let cal = Calendar(identifier: .gregorian)
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))! }

    private func promo(_ merchants: [String], _ cat: SpendCategory = .dining,
                       status: RuleStatus = .approved, kind: RuleKind = .promo, validTo: Date? = nil) -> CardRule {
        var r = CardRule(cardId: UUID(), kind: kind, spendCategory: cat)
        r.merchants = merchants
        r.status = status
        r.validTo = validTo
        return r
    }

    private final class Counter { var calls = 0 }

    private func makeService(reply: String? = nil, error: Error? = nil)
        -> (ShopQueryService, GeminiCreditStore, Counter) {
        let credit = GeminiCreditStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        try! credit.recordTopUp(amountTHB: 10, date: now)
        let counter = Counter()
        let svc = ShopQueryService(
            defaults: UserDefaults(suiteName: UUID().uuidString)!,
            creditStore: credit,
            generate: { _, _ in
                counter.calls += 1
                if let error { throw error }
                return reply ?? ""
            })
        return (svc, credit, counter)
    }

    private var starbucksPromo: CardRule { promo(["Starbucks"]) }

    @Test func localMatch_queryContainsMerchant() {
        #expect(ShopQueryService.localMatch("starbucks สยาม", rules: [starbucksPromo], on: now, calendar: cal)
                == ShopMatch(merchant: "Starbucks", category: .dining, isGuess: false, memoryKey: "starbucks สยาม"))
    }

    @Test func localMatch_merchantContainsQuery() {
        let m = ShopQueryService.localMatch("7-11", rules: [promo(["7-11 ทุกสาขา"], .grocery)], on: now, calendar: cal)
        #expect(m?.merchant == "7-11 ทุกสาขา")
        #expect(m?.category == .grocery)
    }

    @Test func localMatch_shortQuery_noMatch() {
        #expect(ShopQueryService.localMatch("s", rules: [starbucksPromo], on: now, calendar: cal) == nil)
    }

    @Test func localMatch_ignoresHiddenExpiredAndCategoryRules() {
        let past = cal.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let rules = [
            promo(["Starbucks"], status: .hidden),
            promo(["Starbucks"], validTo: past),
            promo([]),
            promo(["Starbucks"], kind: .base),
        ]
        #expect(ShopQueryService.localMatch("starbucks", rules: rules, on: now, calendar: cal) == nil)
    }

    @Test func ask_blankQuery_returnsNil_noCall() async throws {
        let (svc, _, c) = makeService()
        #expect(try await svc.ask(text: "  ", rules: [], now: now) == nil)
        #expect(c.calls == 0)
    }

    @Test func ask_localMatch_noCall() async throws {
        let (svc, _, c) = makeService()
        let m = try await svc.ask(text: "starbucks", rules: [starbucksPromo], now: now)
        #expect(m?.merchant == "Starbucks")
        #expect(m?.isGuess == false)
        #expect(c.calls == 0)
    }

    @Test func ask_gemini_parsesRecordsAndRemembers() async throws {
        let (svc, credit, c) = makeService(reply: #"{"merchant":"7-Eleven","category":"grocery"}"#)
        let m = try await svc.ask(text: "เซเว่น", rules: [], now: now)
        #expect(m?.label == "น่าจะเป็น 7-Eleven (ซูเปอร์มาร์เก็ต)")
        #expect(abs((credit.remainingTHB ?? 0) - 9.8) < 1e-9)
        _ = try await svc.ask(text: "เซเว่น", rules: [], now: now)
        #expect(c.calls == 1)
    }

    @Test func ask_geminiMerchantMatchesPromo_usesPromoMerchantAndCategory() async throws {
        let (svc, _, _) = makeService(reply: #"{"merchant":"Starbucks Reserve","category":"other"}"#)
        let m = try await svc.ask(text: "สตาร์บัค", rules: [starbucksPromo], now: now)
        #expect(m?.merchant == "Starbucks")
        #expect(m?.category == .dining)
        #expect(m?.isGuess == true)
    }

    @Test func ask_generateThrows_wrapsMessage_noRecord() async {
        let (svc, credit, _) = makeService(error: NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "boom"]))
        do {
            _ = try await svc.ask(text: "เซเว่น", rules: [], now: now)
            Issue.record("expected throw")
        } catch let e as NSError {
            #expect(e.domain == "ShopQuery")
            #expect(e.code == 2)
        } catch {
            Issue.record("wrong error")
        }
        #expect(credit.remainingTHB == 10)
    }

    @Test func ask_parseFailure_throwsButStillRecords() async {
        let (svc, credit, _) = makeService(reply: "nonsense")
        do {
            _ = try await svc.ask(text: "เซเว่น", rules: [], now: now)
            Issue.record("expected throw")
        } catch let e as NSError {
            #expect(e.domain == "ShopQuery")
            #expect(e.code == 1)
        } catch {
            Issue.record("wrong error")
        }
        #expect(abs((credit.remainingTHB ?? 0) - 9.8) < 1e-9)
    }

    @Test func parse_unknownCategory_mapsToOther() throws {
        #expect(try ShopQueryService.parse(#"{"merchant":"X","category":"pets"}"#).category == .other)
    }

    @Test func parse_stripsFences() throws {
        let r = try ShopQueryService.parse("```json\n{\"merchant\":\"X\",\"category\":\"fuel\"}\n```")
        #expect(r.merchant == "X")
        #expect(r.category == .fuel)
    }

    @Test func parse_readsWhatTheShopIs_blankIsNil() throws {
        #expect(try ShopQueryService.parse(#"{"merchant":"Kappo Yume","category":"dining","about":" Japanese omakase restaurant "}"#).about
                == "Japanese omakase restaurant")
        #expect(try ShopQueryService.parse(#"{"merchant":"X","category":"dining","about":" "}"#).about == nil)
        #expect(try ShopQueryService.parse(#"{"merchant":"X","category":"dining","about":null}"#).about == nil)
    }

    @Test func ask_gemini_keepsWhatTheShopIs_throughThePromoNameAndACorrection() async throws {
        let (svc, _, _) = makeService(reply: #"{"merchant":"Starbucks Reserve","category":"other","about":"coffee shop chain"}"#)
        let m = try #require(try await svc.ask(text: "สตาร์บัค", rules: [promo(["Starbucks"])], now: now))
        #expect(m.merchant == "Starbucks")
        #expect(m.about == "coffee shop chain")
        #expect(svc.correct(m, to: .grocery).about == "coffee shop chain")
    }

    @Test func memory_fromBeforeTheShopWasDescribed_stillLoads() throws {
        let old = #"{"merchant":"MK","category":"dining","isGuess":true,"memoryKey":"mk"}"#
        let m = try JSONDecoder().decode(ShopMatch.self, from: Data(old.utf8))
        #expect(m.about == nil)
    }

    @Test func prompt_asksWhatTheShopIs_notWhereItIs() {
        #expect(ShopQueryService.textPrompt("x").contains("\"about\""))
        #expect(ShopQueryService.imagePrompt.contains("not where it is"))
    }

    @Test func parse_emptyMerchant_throws() {
        #expect(throws: (any Error).self) { try ShopQueryService.parse(#"{"merchant":" ","category":"dining"}"#) }
    }

    @Test func correct_savesCategory_notGuess() async throws {
        let (svc, _, c) = makeService(reply: #"{"merchant":"7-Eleven","category":"grocery"}"#)
        let m = try await svc.ask(text: "เซเว่น", rules: [], now: now)
        let fixed = svc.correct(m!, to: .dining)
        #expect(fixed.isGuess == false)
        #expect(fixed.category == .dining)
        #expect(try await svc.ask(text: "เซเว่น", rules: [], now: now) == fixed)
        #expect(c.calls == 1)
    }

    @Test func forget_dropsRememberedAnswer_soNextAskGoesToGemini() async throws {
        let (svc, _, c) = makeService(reply: #"{"merchant":"7-Eleven","category":"grocery"}"#)
        let m = try #require(try await svc.ask(text: "เซเว่น", rules: [], now: now))
        svc.forget(m)
        _ = try await svc.ask(text: "เซเว่น", rules: [], now: now)
        #expect(c.calls == 2)
    }

    // MARK: - Amount in the query

    @Test func splitAmount_readsTheBillFromTheQuery() {
        #expect(ShopQueryService.splitAmount("MK 1300") == ("MK", 1300))
        #expect(ShopQueryService.splitAmount("MK 1,300 บาท") == ("MK", 1300))
        #expect(ShopQueryService.splitAmount("MK 1300บาท") == ("MK", 1300))
        #expect(ShopQueryService.splitAmount("1300฿ MK") == ("MK", 1300))
        #expect(ShopQueryService.splitAmount("Tops ฿250") == ("Tops", 250))
        #expect(ShopQueryService.splitAmount("ร้าน MK สยาม 1299.50") == ("ร้าน MK สยาม", 1299.5))
    }

    @Test func splitAmount_leavesShopNumbersAlone() {
        #expect(ShopQueryService.splitAmount("7-Eleven") == ("7-Eleven", nil))
        #expect(ShopQueryService.splitAmount("7 11") == ("7 11", nil))
        #expect(ShopQueryService.splitAmount("Café 99") == ("Café 99", nil))
        #expect(ShopQueryService.splitAmount("1300") == ("1300", nil))
    }
}
