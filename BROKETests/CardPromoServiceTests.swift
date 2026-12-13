//
//  CardPromoServiceTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

struct CardPromoServiceTests {
    let cardId = UUID()
    var month: Date { bangkokDate(2026, 12, 10) }

    private func bangkokDate(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        return c.date(from: DateComponents(year: y, month: m, day: d))!
    }

    @Test func parse_cashbackPromoWithCap() throws {
        let json = """
        {"statement_day": null, "point_value_thb": null, "rules": [
          {"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"dining","merchants":["  Grab ", "", "   "],
           "cashback_percent":10,"stacks_on_base":true,
           "min_spend_per_txn":null,"cap_group":"dining-cap","cap_reward_thb":300,
           "valid_from":null,"valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","requires_registration":true,
           "note_th":"ทดสอบ","source_url":"https://example.com"}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.cardId == cardId)
        #expect(f.rules.count == 1)
        let r = f.rules[0]
        #expect(r.status == .approved)
        #expect(r.cardId == cardId)
        #expect(r.kind == .promo)
        #expect(r.spendCategory == .dining)
        #expect(r.merchants == ["Grab"])
        #expect(r.reward == .cashbackPercent(10))
        #expect(r.stacksOnBase)
        #expect(r.requiresRegistration)
        #expect(r.sourceURL == "https://example.com")
        #expect(r.capGroupId?.hasPrefix("\(cardId.uuidString):") == true)
        #expect(r.capGroupId?.hasSuffix(":dining-cap") == true)
        #expect(f.capGroups == [CapGroup(id: r.capGroupId!, cardId: cardId, rewardCapTHB: 300)])
        #expect(f.sources.isEmpty)
        #expect(f.searchSuggestionsHTML == nil)
    }

    @Test func parse_capWithoutGroup_getsOwnGroup() throws {
        let json = """
        {"rules":[{"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"fuel","merchants":[],"points":2,"per_thb":1,"cap_reward_thb":500}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        let r = f.rules[0]
        #expect(r.capGroupId?.hasSuffix(":\(r.id.uuidString)") == true)
        #expect(f.capGroups.first?.id == r.capGroupId)
        #expect(f.capGroups.first?.rewardCapTHB == 500)
        #expect(r.reward == .pointsPerTHB(2))
    }

    @Test func parse_stripsMarkdownFences() throws {
        let json = "```json\n{\"rules\":[{\"kind\":\"base\",\"spend_category\":\"other\",\"cashback_percent\":1}]}\n```"
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.rules.count == 1)
        #expect(f.rules[0].kind == .base)
    }

    @Test func parse_infoRule_hasNilReward_noIssue() throws {
        let json = """
        {"rules":[{"kind":"info","spend_category":"other","cashback_percent":null,"note_th":"ใช้จ่ายครบ 20,000 รับ 500"}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.rules[0].reward == nil)
        #expect(CardPromoService.validationIssue(f.rules[0]) == nil)
    }

    @Test func parse_promoWithoutReward_isKeptAsInfo() throws {
        let json = """
        {"rules":[{"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"dining","merchants":["Sushiro"],"cashback_percent":null}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.rules[0].kind == .info)
        #expect(f.rules[0].validTo == bangkokDate(2026, 12, 31))
        #expect(CardPromoService.validationIssue(f.rules[0]) == nil)
    }

    @Test func parse_unknownCategory_mapsToOther_withIssue() throws {
        let json = """
        {"rules":[{"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"spaceship","cashback_percent":5}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        let r = f.rules[0]
        #expect(r.spendCategory == .other)
        #expect(f.unknownCategoryRuleIds == [r.id])
        #expect(CardPromoService.validationIssue(r, unknownCategory: f.unknownCategoryRuleIds.contains(r.id)) == "ต้องแก้ไข: หมวดไม่รู้จัก")
        #expect(CardPromoService.validationIssue(r) == nil)
    }

    @Test func parse_datesAndStatementDay() throws {
        let json = """
        {"statement_day": 25, "point_value_thb": 0.25, "rules":[{"kind":"promo","spend_category":"online","cashback_percent":3,"valid_from":"2026-12-01","valid_to":"2026-12-31","valid_to_th":"31 ธันวาคม 2569"}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.statementDay == 25)
        #expect(f.pointValueTHB == 0.25)
        #expect(f.rules[0].validFrom == bangkokDate(2026, 12, 1))
        #expect(f.rules[0].validTo == bangkokDate(2026, 12, 31))
    }

    @Test func parse_invalidJSON_throws() {
        #expect(throws: (any Error).self) { try CardPromoService.parse("not json", cardId: cardId, month: month) }
    }

    /// A dining promo to 31 Dec with `fields` added, such as `"cashback_percent":5`.
    private func promo(_ fields: String, everyday: Reward? = nil) throws -> CardRule {
        let json = """
        {"rules":[{"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"dining",\(fields)}]}
        """
        return try CardPromoService.parse(json, cardId: cardId, month: month, everyday: everyday).rules[0]
    }

    @Test func parse_zeroOrNegativeReward_isNoReward() throws {
        for fields in [#""cashback_percent":0"#, #""cashback_percent":-5"#, #""points":0"#, #""points":3,"per_thb":0"#, #""times_base":0"#] {
            let r = try promo(fields)
            #expect(r.reward == nil)
            #expect(CardPromoService.validationIssue(r) == "ต้องแก้ไข: ไม่มีอัตรารางวัล")
        }
    }

    @Test func parse_cashbackOver100Percent_isAnAmount_keptAsInfo() throws {
        let r = try promo(#""cashback_percent":2000"#)
        #expect(r.reward == nil)
        #expect(r.kind == .info)
        #expect(CardPromoService.validationIssue(r) == nil)
        #expect(try promo(#""cashback_percent":100"#).reward == .cashbackPercent(100))
    }

    @Test func parse_pointsAreDividedByTheAmountTheyAreEarnedFor() throws {
        #expect(try promo(#""points":3,"per_thb":25"#).reward == .pointsPerTHB(0.12))
        #expect(try promo(#""points":2,"per_thb":1"#).reward == .pointsPerTHB(2))
        #expect(try promo(#""discount_percent":10"#).reward == .discountPercent(10))
        #expect(try promo(#""discount_percent":150"#).kind == .info)
    }

    @Test func parse_pointsWithNoAmountSpent_areAMultipleOfTheEverydayRate() throws {
        // "สูงสุด X5" read as points 5: five times 1 point per 25 baht, not 5 points a baht.
        let birthday = try promo(#""points":5"#, everyday: .pointsPerTHB(1.0 / 25))
        guard case .pointsPerTHB(let v)? = birthday.reward else { Issue.record("no points rate"); return }
        #expect(abs(v - 0.2) < 1e-9)
        #expect(try promo(#""points":5"#).kind == .info)
    }

    @Test func parse_aPromoRestatingTheEverydayRate_isTheEverydayRate() throws {
        // "รับคะแนน POINTX หมวดทั่วไป 1 คะแนนทุก 25 บาท" returned as a promo on top of the base rate it is.
        let json = """
        {"rules":[{"kind":"promo","spend_category":"other","merchants":[],"points":1,"per_thb":25,"stacks_on_base":true,"source":1}]}
        """
        let r = try CardPromoService.parse(json, cardId: cardId, month: month, sourceURIs: ["https://www.cardx.co.th/card"], readPages: [1],
                                           everyday: .pointsPerTHB(1.0 / 25)).rules[0]
        #expect(r.kind == .base)
        #expect(!r.stacksOnBase)
        let bonus = try CardPromoService.parse(json.replacingOccurrences(of: #""points":1"#, with: #""points":3"#), cardId: cardId, month: month,
                                               sourceURIs: ["https://www.cardx.co.th/card"], readPages: [1], everyday: .pointsPerTHB(1.0 / 25)).rules[0]
        #expect(bonus.kind == .promo)
    }

    @Test func parse_keepsAFixedAmount() throws {
        let r = try promo(#""merchants":["Sushiro"],"fixed_thb":100,"min_spend_per_txn":1500"#)
        #expect(r.kind == .info)
        #expect(r.fixedTHB == 100)
        #expect(try promo(#""merchants":["Sushiro"],"cashback_percent":5,"fixed_thb":100"#).fixedTHB == nil)
    }

    @Test func parse_barePointsAreNoMultiple_ofACashbackRate_orForARedemption() throws {
        // "แลก 1,000 คะแนน" read as points 1000 on a 1% cashback card: never 1000% cashback.
        let cashbackCard = try promo(#""points":1000,"redeems_points":true"#, everyday: .cashbackPercent(1))
        #expect(cashbackCard.reward == nil)
        #expect(cashbackCard.kind == .info)
        #expect(try promo(#""points":5"#, everyday: .cashbackPercent(1)).kind == .info)
        #expect(try promo(#""points":1000,"redeems_points":true"#, everyday: .pointsPerTHB(0.04)).kind == .info)
        #expect(try promo(#""times_base":200"#, everyday: .cashbackPercent(1)).kind == .info)
    }

    @Test func parse_aMultipleScalesTheEverydayRateInThisFetch_elseTheStoredOne() throws {
        func rate(_ r: CardRule?) -> Double? {
            if case .pointsPerTHB(let v)? = r?.reward { return v } else { return nil }
        }
        let stored = try promo(#""times_base":3,"stacks_on_base":true"#, everyday: .pointsPerTHB(1.0 / 25))
        #expect(abs((rate(stored) ?? 0) - 0.12) < 1e-9)
        #expect(!stored.stacksOnBase)
        let json = """
        {"rules":[{"kind":"base","spend_category":"other","points":1,"per_thb":5},
        {"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"dining","times_base":3}]}
        """
        let fetched = try CardPromoService.parse(json, cardId: cardId, month: month).rules
        #expect(abs((rate(fetched.last) ?? 0) - 0.6) < 1e-9)
        // The rate read in this fetch wins over the stored one: a stored rate can be a past misreading.
        let fetchedWins = try CardPromoService.parse(json, cardId: cardId, month: month, everyday: .pointsPerTHB(3)).rules
        #expect(abs((rate(fetchedWins.last) ?? 0) - 0.6) < 1e-9)
        let unknown = try promo(#""times_base":3"#)
        #expect(unknown.reward == nil)
        #expect(unknown.kind == .info)
    }

    @Test func parse_aSpendCapIsTheCashbackOnThatSpend_neverAPointsCap() throws {
        let f = try CardPromoService.parse("""
        {"rules":[{"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"dining","cashback_percent":15,"cap_spend_thb":200},
        {"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"online","cashback_percent":5,"cap_spend_thb":200,"cap_reward_thb":8},
        {"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"travel","points":3,"per_thb":25,"cap_spend_thb":10000}]}
        """, cardId: cardId, month: month)
        #expect(f.capGroups.map(\.rewardCapTHB) == [30, 8])
        #expect(f.rules[2].capGroupId == nil)
    }

    @Test func parse_readsTheDaysOfTheWeek_mondayToSundayAsCalendarWeekdays() throws {
        #expect(try promo(#""cashback_percent":5,"days":["fri"]"#).weekdays == [6])
        #expect(try promo(#""cashback_percent":5,"days":["sat","SUN"]"#).weekdays == [1, 7])
        #expect(try promo(#""cashback_percent":5,"days":["someday"]"#).weekdays == nil)
        #expect(try promo(#""cashback_percent":5,"days":null"#).weekdays == nil)
    }

    @Test func parse_aPromoAtUnnamedParticipatingShops_isShownNotRanked() throws {
        #expect(try promo(#""discount_percent":12,"whole_category":false"#).kind == .info)
        #expect(try promo(#""discount_percent":12,"whole_category":true"#).kind == .promo)
        #expect(try promo(#""discount_percent":12,"whole_category":false,"merchants":["Agoda"]"#).kind == .promo)
        // A promo with no category of its own (a category the cardholder picks, a birthday bonus) is never one.
        let chosen = """
        {"rules":[{"kind":"promo","spend_category":"other","points":3,"per_thb":25,"whole_category":false,"source":1}]}
        """
        #expect(try CardPromoService.parse(chosen, cardId: cardId, month: month, sourceURIs: ["https://a"], readPages: [1]).rules[0].kind == .promo)
    }

    @Test func prompts_askForTheBaseRatesOnEveryFetch() {
        #expect(CardPromoService.searchPrompt(searchName: "X", month: month).contains("อัตราเงินคืน/คะแนนสะสมปกติของบัตร"))
        #expect(CardPromoService.prompt(searchName: "X", month: month).contains("Also return the card's standing base earn rates"))
    }

    @Test func parse_anOfferForNewCardholders_isLeftOut() throws {
        let f = try CardPromoService.parse("""
        {"rules":[{"kind":"info","spend_category":"other","fixed_thb":2000,"new_cardholder_offer":true,"note_th":"สมัครใหม่รับ 2,000"},
        {"kind":"base","spend_category":"other","cashback_percent":1,"new_cardholder_offer":false}]}
        """, cardId: cardId, month: month)
        #expect(f.rules.map(\.kind) == [.base])
    }

    @Test func parse_readsWhetherTheRewardRedeemsPoints() throws {
        let json = """
        {"rules":[{"kind":"promo","valid_to":"2026-12-25","valid_to_th":"25 ธ.ค. 2569","spend_category":"other","cashback_percent":50,"redeems_points":true},
        {"kind":"base","spend_category":"other","cashback_percent":1}]}
        """
        let rules = try CardPromoService.parse(json, cardId: cardId, month: month).rules
        #expect(rules.map(\.redeemsPoints) == [true, nil])
    }

    @Test func parse_unknownKind_becomesInfo_withIssue() throws {
        let json = """
        {"rules":[{"kind":"bonus","spend_category":"dining","cashback_percent":null}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        let r = f.rules[0]
        #expect(r.kind == .info)
        #expect(f.unknownKindRuleIds == [r.id])
        #expect(CardPromoService.validationIssue(r, unknownKind: f.unknownKindRuleIds.contains(r.id)) == "ต้องแก้ไข: ประเภทไม่รู้จัก")
        #expect(CardPromoService.validationIssue(r) == nil)
    }

    @Test func prompt_statesRewardUnits() {
        let p = CardPromoService.prompt(searchName: "X", month: Date())
        #expect(p.contains("\"สูงสุด X5\" is times_base 5, never points"))
        #expect(p.contains("merchants holds shop or brand names only"))
        #expect(p.contains("\"card_page\": int|null"))
        #expect(p.contains("\"promotions_page\": int|null"))
        #expect(p.contains("15 for 15%"))
        #expect(p.contains("is points 3, per_thb 25"))
    }

    @Test func parse_invalidUnicodeEscape_isStripped() throws {
        let json = "{\"rules\":[{\"kind\":\"info\",\"spend_category\":\"other\",\"note_th\":\"\\u0บัตรเครดิต\"}]}"
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.rules[0].note == "บัตรเครดิต")
    }

    @Test func parse_validUnicodeEscape_kept() throws {
        let json = "{\"rules\":[{\"kind\":\"info\",\"spend_category\":\"other\",\"note_th\":\"\\u0e01\"}]}"
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.rules[0].note == "ก")
    }

    @Test func parse_failureMessage_isThai() {
        do {
            _ = try CardPromoService.parse("not json", cardId: cardId, month: month)
            Issue.record("expected throw")
        } catch {
            #expect((error as NSError).localizedDescription == "อ่านผลโปรไม่สำเร็จ · ลองอีกครั้ง")
        }
    }

    @Test func searchPrompt_hasCardName_noJSON() {
        let p = CardPromoService.searchPrompt(searchName: "KBank Titanium", month: Date())
        #expect(p.contains("KBank Titanium"))
        #expect(!p.lowercased().contains("json"))
    }

    @Test func conversionPrompt_hasFindingsAndShape() {
        let p = CardPromoService.conversionPrompt(searchName: "X", month: Date(), findings: "FINDINGS-123")
        #expect(p.contains("FINDINGS-123"))
        #expect(p.contains("\"rules\""))
        #expect(p.contains("never \\u escapes"))
    }

    @Test func requireGrounding_zeroThrowsThai_nonZeroPasses() {
        do {
            try CardPromoService.requireGrounding(chunkCount: 0)
            Issue.record("expected throw")
        } catch {
            #expect((error as NSError).localizedDescription == "ค้นหาโปรไม่สำเร็จ · ลองอีกครั้ง")
            #expect((error as NSError).domain == "CardPromo")
            #expect((error as NSError).code == 3)
        }
        #expect(throws: Never.self) { try CardPromoService.requireGrounding(chunkCount: 3) }
    }

    @Test func conversionPrompt_definesPromo_noSearchWording() {
        let p = CardPromoService.conversionPrompt(searchName: "X", month: Date(), findings: "F")
        #expect(p.contains("\"promo\": a time-limited per-transaction"))
        #expect(!p.contains("Search the web"))
        #expect(p.contains("subtract 543"))
    }

    @Test func parse_buddhistEraDate_convertedToCE() throws {
        let json = "{\"rules\":[{\"kind\":\"promo\",\"spend_category\":\"dining\",\"cashback_percent\":5,\"valid_from\":\"2569-12-01\",\"valid_to\":\"2569-12-31\",\"valid_to_th\":\"31 ธ.ค. 69\"}]}"
        let r = try CardPromoService.parse(json, cardId: cardId, month: month).rules[0]
        #expect(r.validFrom == bangkokDate(2026, 12, 1))
        #expect(r.validTo == bangkokDate(2026, 12, 31))
    }

    @Test func parse_escapedBackslashBeforeU_untouched() throws {
        let json = "{\"rules\":[{\"kind\":\"info\",\"spend_category\":\"other\",\"note_th\":\"a\\\\users\"}]}"
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.rules[0].note == "a\\users")
    }

    // MARK: - Final-review fixes

    @Test func parse_capGroupIds_uniquePerFetch() throws {
        let json = "{\"rules\":[{\"kind\":\"promo\",\"valid_to\":\"2026-12-31\",\"valid_to_th\":\"31 ธ.ค. 2569\",\"spend_category\":\"online\",\"cashback_percent\":5,\"cap_group\":\"online_cap\",\"cap_reward_thb\":300}]}"
        let a = try CardPromoService.parse(json, cardId: cardId, month: month)
        let b = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(a.capGroups[0].id != b.capGroups[0].id)
    }

    @Test func parse_sharedGroupName_oneGroup_andNameOnlyRuleJoinsIt() throws {
        let json = """
        {"rules":[
         {"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"online","cashback_percent":5,"cap_group":"g","cap_reward_thb":300},
         {"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"dining","cashback_percent":5,"cap_group":"g"}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.capGroups.count == 1)
        #expect(f.rules[1].capGroupId == f.rules[0].capGroupId)
    }

    @Test func parse_groupNameWithoutCap_isUncapped() throws {
        let json = "{\"rules\":[{\"kind\":\"promo\",\"valid_to\":\"2026-12-31\",\"valid_to_th\":\"31 ธ.ค. 2569\",\"spend_category\":\"online\",\"cashback_percent\":5,\"cap_group\":\"online_cap\"}]}"
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.rules[0].capGroupId == nil)
        #expect(f.capGroups.isEmpty)
    }

    @Test func parse_promoWithoutValidTo_isDropped_baseKept() throws {
        let json = "{\"rules\":[{\"kind\":\"promo\",\"spend_category\":\"dining\",\"cashback_percent\":5},{\"kind\":\"base\",\"spend_category\":\"other\",\"cashback_percent\":1}]}"
        let f = try CardPromoService.parse(json, cardId: cardId, month: bangkokDate(2026, 2, 10))
        #expect(f.rules.map(\.kind) == [.base])
        #expect(f.rules[0].validTo == nil)
    }

    @Test func parse_nonPositiveNumbers_areNil() throws {
        let json = """
        {"statement_day": 40, "point_value_thb": 0, "rules":[{"kind":"promo","valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","spend_category":"dining","cashback_percent":5,"min_spend_per_txn":0,"cap_group":"g","cap_reward_thb":-5}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.statementDay == nil)
        #expect(f.pointValueTHB == nil)
        #expect(f.rules[0].minSpendPerTxn == nil)
        #expect(f.rules[0].capGroupId == nil)
        #expect(f.capGroups.isEmpty)
        let zero = try CardPromoService.parse("{\"statement_day\": 0, \"rules\":[]}", cardId: cardId, month: month)
        #expect(zero.statementDay == nil)
    }

    @Test func validationIssue_zeroReward_isMissingReward() {
        var r = CardRule(cardId: cardId, kind: .promo, spendCategory: .dining, reward: .cashbackPercent(0))
        #expect(CardPromoService.validationIssue(r) == "ต้องแก้ไข: ไม่มีอัตรารางวัล")
        r.reward = .pointsPerTHB(0)
        #expect(CardPromoService.validationIssue(r) == "ต้องแก้ไข: ไม่มีอัตรารางวัล")
        r.reward = .pointsPerTHB(1)
        #expect(CardPromoService.validationIssue(r) == nil)
    }
    // MARK: - Promo details and per-promo sources

    @Test func parse_readsTitleRegistrationAndSourceNumber() throws {
        let json = """
        {"rules":[
         {"kind":"info","spend_category":"other","title_th":"  CardX JCB Super & Dining Surprise ",
          "registration_th":"ส่ง SMS พิมพ์ SD เว้นวรรค เลขบัตร 12 หลักท้าย ไปที่ 4545777","source":2,
          "note_th":"รับเงินคืน 200 บาท/เดือน"},
         {"kind":"info","spend_category":"other","title_th":"","registration_th":" ","source":9,"source_url":"https://bank.example/p"}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: month, sourceURIs: ["https://a", "https://b"])
        #expect(f.rules[0].title == "CardX JCB Super & Dining Surprise")
        #expect(f.rules[0].registrationHow == "ส่ง SMS พิมพ์ SD เว้นวรรค เลขบัตร 12 หลักท้าย ไปที่ 4545777")
        #expect(f.rules[0].sourceURL == "https://b")
        #expect(f.rules[1].title == nil)
        #expect(f.rules[1].registrationHow == nil)
        #expect(f.rules[1].sourceURL == "https://bank.example/p")
    }

    @Test func cite_marksEachSupportedSentenceWithItsSources() {
        let text = "โปร ก ใช้ได้ถึงสิ้นเดือน โปร B ต้องลงทะเบียน"
        let firstEnd = "โปร ก ใช้ได้ถึงสิ้นเดือน".utf8.count
        let cited = CardPromoService.cite(text, supports: [(end: firstEnd, chunks: [0]), (end: text.utf8.count, chunks: [1, 2])])
        #expect(cited == "โปร ก ใช้ได้ถึงสิ้นเดือน [1] โปร B ต้องลงทะเบียน [2][3]")
    }

    @Test func cite_skipsOffsetsOutsideTheText() {
        #expect(CardPromoService.cite("abc", supports: [(end: 99, chunks: [0])]) == "abc")
    }

    @Test func prompts_askForEveryPromoWithDetails() {
        let search = CardPromoService.searchPrompt(searchName: "CardX JCB", month: month)
        #expect(search.contains("ทุกโปร"))
        #expect(search.contains("วิธีลงทะเบียน"))
        let conv = CardPromoService.conversionPrompt(searchName: "X", month: month, findings: "F")
        #expect(conv.contains("\"title_th\""))
        #expect(conv.contains("\"registration_th\""))
        #expect(conv.contains("\"source\""))
    }

    // MARK: - Stated end dates and the detail summary

    private func promoEnding(_ validTo: String?, stated: String?) throws -> [CardRule] {
        let to = validTo.map { "\"\($0)\"" } ?? "null"
        let th = stated.map { "\"\($0)\"" } ?? "null"
        let json = """
        {"rules":[{"kind":"promo","spend_category":"dining","merchants":["MK"],"cashback_percent":31,
          "valid_to":\(to),"valid_to_th":\(th)}]}
        """
        return try CardPromoService.parse(json, cardId: cardId, month: month).rules
    }

    @Test func parse_promoKept_onlyWhenItsEndDateIsStatedAsWritten() throws {
        #expect(try promoEnding("2026-12-31", stated: "31 ธ.ค. 2569").count == 1)
        #expect(try promoEnding("2026-12-31", stated: "ถึงวันที่ 31 ธันวาคม 2026").count == 1)
        #expect(try promoEnding("2026-12-31", stated: "31 ธ.ค. 69").count == 1)
        #expect(try promoEnding("2026-12-31", stated: "31/12/2569").count == 1)
        // The old December campaign: the model moved it to this month, the text says January.
        #expect(try promoEnding("2026-12-31", stated: "ตั้งแต่วันนี้ถึงวันที่ 31 มกราคม 2569").isEmpty)
        #expect(try promoEnding("2026-12-31", stated: "31 ธ.ค.").isEmpty)
        #expect(try promoEnding("2026-12-31", stated: "26 ธันวาคม").isEmpty)
        #expect(try promoEnding("2026-12-31", stated: nil).isEmpty)
        #expect(try promoEnding(nil, stated: "31 ธ.ค. 2569").isEmpty)
    }

    @Test func parse_infoWithoutDates_isKept() throws {
        let json = #"{"rules":[{"kind":"info","spend_category":"other","note_th":"ฟรีค่าธรรมเนียมรายปี"}]}"#
        #expect(try CardPromoService.parse(json, cardId: cardId, month: month).rules.count == 1)
    }

    @Test func parse_detailsLinkTheirSourceNumbers() throws {
        let json = #"{"rules":[{"kind":"info","spend_category":"other","details_md":"**ได้อะไร**\n• เงินคืน **200 บาท** ต่อเดือน [1][2]\n• ร้านในโรงแรมไม่ร่วม [7]"}]}"#
        let r = try CardPromoService.parse(json, cardId: cardId, month: month, sourceURIs: ["https://a.example/p", "https://b.example/q"]).rules[0]
        #expect(r.details == "**ได้อะไร**\n• เงินคืน **200 บาท** ต่อเดือน [\\[1\\]](https://a.example/p)[\\[2\\]](https://b.example/q)\n• ร้านในโรงแรมไม่ร่วม")
    }

    @Test func linkSources_splitsAGroupedMarker() {
        let md = CardPromoService.linkSources("ลงทะเบียนครั้งเดียว [2, 1]", ["https://a", "https://b"])
        #expect(md == "ลงทะเบียนครั้งเดียว [\\[2\\]](https://b)[\\[1\\]](https://a)")
    }

    @Test func prompts_forbidGuessedDates_andAskForDetails() {
        let conv = CardPromoService.conversionPrompt(searchName: "X", month: month, findings: "F")
        #expect(conv.contains("\"valid_to_th\""))
        #expect(conv.contains("\"details_md\""))
        #expect(conv.contains("never assume a year"))
    }

    // MARK: - Source pages, shop lists and caps

    @Test func pageText_keepsTheContent_dropsScriptsAndChrome() {
        let html = """
        <html><head><title>T</title><style>p{color:red}</style></head><body>
        <header><nav>เมนู หน้าแรก</nav></header>
        <script>var x = "KAPPO";</script>
        <h1>JCB Crown Dining</h1><ul><li>1. ISSHIN &amp; SASAYA</li><li>2. KAPPO&nbsp;YUME &#8211; &#x0E01;</li></ul>
        <footer>ติดต่อเรา</footer></body></html>
        """
        let text = CardPromoService.pageText(html: html)
        #expect(text == "JCB Crown Dining\n1. ISSHIN & SASAYA\n2. KAPPO YUME – ก")
    }

    @Test func pageText_isCutAtTheLimit_andNilWhenEmpty() {
        let long = "<p>" + String(repeating: "ก", count: 50) + "</p>"
        #expect(CardPromoService.pageText(html: long, limit: 10)?.count == 10)
        #expect(CardPromoService.pageText(html: "<script>x</script> ") == nil)
    }

    @Test func pagesSection_numbersPagesLikeTheMarkers_withinBudget() {
        let pages: [(uri: String, text: String?)] = [("https://a", "AAAA"), ("https://b", nil), ("https://c", "CCCC"), ("https://d", "DDDD")]
        let section = CardPromoService.pagesSection(pages, budget: 9)
        #expect(section.text == "[1] https://a\nAAAA\n\n[3] https://c\nCCCC")
        #expect(section.numbers == [1, 3])
        #expect(CardPromoService.pagesSection([("https://b", nil)]).text == "")
    }

    @Test func pagesSection_putsTheCardsOwnPagesFirst_keepingTheirNumbers() {
        let pages: [(uri: String, text: String?)] = [("https://a", "AAAA"), ("https://b", "BBBB"), ("https://bank", "CARD")]
        let section = CardPromoService.pagesSection(pages, budget: 9, first: [3])
        #expect(section.text == "[3] https://bank\nCARD\n\n[1] https://a\nAAAA")
        #expect(section.numbers == [1, 3])
    }

    @Test func parse_theCardsOwnPage_isTakenOnlyFromAPageReadThisFetch() throws {
        let uris = ["https://www.savcurv.com/credit-card/cardx-up2me/", "https://www.cardx.co.th/credit-card/up2me"]
        func page(_ json: String, read: Set<Int>) throws -> String? {
            try CardPromoService.parse(json, cardId: cardId, month: month, sourceURIs: uris, readPages: read).cardPage
        }
        #expect(try page(#"{"card_page":2,"rules":[]}"#, read: [2]) == "https://www.cardx.co.th/credit-card/up2me")
        #expect(try page(#"{"card_page":1,"rules":[]}"#, read: [1]) == nil)
        #expect(try page(#"{"card_page":2,"rules":[]}"#, read: [1]) == nil)
        #expect(try page(#"{"card_page":3,"rules":[]}"#, read: [3]) == nil)
        #expect(try page(#"{"rules":[]}"#, read: [2]) == nil)
        let promotions = try CardPromoService.parse(#"{"card_page":1,"promotions_page":2,"rules":[]}"#, cardId: cardId, month: month,
                                                    sourceURIs: uris, readPages: [1, 2]).promotionsPage
        #expect(promotions == "https://www.cardx.co.th/credit-card/up2me")
        #expect(try CardPromoService.parse(#"{"promotions_page":1,"rules":[]}"#, cardId: cardId, month: month,
                                           sourceURIs: uris, readPages: [1]).promotionsPage == nil)
    }

    @Test func issuerPage_isOnACardIssuersOwnSite() {
        #expect(CardPromoService.isIssuerPage("https://www.uob.co.th/personal/cards/one.page"))
        #expect(CardPromoService.isIssuerPage("https://cardx.co.th/credit-card/up2me"))
        #expect(CardPromoService.isIssuerPage("https://www.ktc.co.th/promotion"))
        #expect(!CardPromoService.isIssuerPage("https://www.savcurv.com/credit-card/cardx-up2me/"))
        #expect(!CardPromoService.isIssuerPage("https://notuob.co.th/card"))
        #expect(!CardPromoService.isIssuerPage("not a url"))
    }

    @Test func parse_everyDayOfTheWeek_isNoDayLimit() throws {
        #expect(try promo(#""cashback_percent":5,"days":["mon","tue","wed","thu","fri","sat","sun"]"#).weekdays == nil)
    }

    @Test func conversionPrompt_namesTheCardsOwnPages_onlyWhenRead() {
        let with = CardPromoService.conversionPrompt(searchName: "X", month: month, findings: "F",
                                                     pages: "[4] https://bank\nCARD", cardPages: [4])
        #expect(with.contains("The bank's own pages for this card, read on every fetch: [4]."))
        #expect(with.contains("the current promotions this card can use that they list"))
        let none = CardPromoService.conversionPrompt(searchName: "X", month: month, findings: "F", pages: "[1] x")
        #expect(!none.contains("read on every fetch"))
    }

    @Test func conversionPrompt_includesPages_onlyWhenGiven() {
        let with = CardPromoService.conversionPrompt(searchName: "X", month: month, findings: "F", pages: "[1] https://a\nPAGE-TEXT")
        #expect(with.contains("PAGE-TEXT"))
        #expect(with.contains("may come only from the bank's own page"))
        let without = CardPromoService.conversionPrompt(searchName: "X", month: month, findings: "F")
        #expect(!without.contains("Pages:"))
    }

    @Test func prompts_explainShopsAndCaps() {
        let conv = CardPromoService.conversionPrompt(searchName: "X", month: month, findings: "F")
        #expect(conv.contains("ทุกร้านในหมวด"))
        #expect(conv.contains("cap_per_shop"))
        #expect(conv.contains("cap_spend_thb"))
        #expect(conv.contains("leave the arithmetic to the app"))
        #expect(conv.contains("\"times_base\":number|null"))
        #expect(conv.contains("redeems_points"))
        #expect(conv.contains("new_cardholder_offer"))
        #expect(conv.contains("\"discount_percent\":number|null"))
        #expect(conv.contains("\"days\":[string]|null"))
        #expect(conv.contains("whole_category"))
        #expect(conv.contains("One benefit is one rule"))
        let search = CardPromoService.searchPrompt(searchName: "X", month: month)
        #expect(search.contains("แยกต่อร้าน"))
        #expect(search.contains("ต้องแลกคะแนนก่อนไหม"))
        #expect(search.contains("เฉพาะบางวัน"))
        #expect(search.contains("3 เท่าของปกติ"))
        #expect(search.contains("ไม่เอาโปรสำหรับคนสมัครบัตรใหม่"))
    }

    @Test func parse_promoWithoutEndDate_keptOnlyFromAPageReadThisFetch() throws {
        func rules(source: String, read: Set<Int>) throws -> [CardRule] {
            let json = """
            {"rules":[{"kind":"promo","spend_category":"online","merchants":["Shopee"],"cashback_percent":15,
              "valid_to":null,"valid_to_th":null,"cap_reward_thb":30,"source":\(source)}]}
            """
            return try CardPromoService.parse(json, cardId: cardId, month: month, sourceURIs: ["https://a", "https://b"], readPages: read).rules
        }
        let kept = try rules(source: "2", read: [2])
        #expect(kept.count == 1)
        #expect(kept.first?.validTo == nil)
        #expect(kept.first?.sourceURL == "https://b")
        #expect(try rules(source: "2", read: [1]).isEmpty)
        #expect(try rules(source: "null", read: [1, 2]).isEmpty)
    }

    @Test func parse_promoWithAGuessedDate_isDropped_evenFromAReadPage() throws {
        let json = """
        {"rules":[{"kind":"promo","spend_category":"dining","merchants":["MK"],"cashback_percent":31,
          "valid_to":"2026-12-31","valid_to_th":"31 ม.ค. 2569","source":1}]}
        """
        #expect(try CardPromoService.parse(json, cardId: cardId, month: month, sourceURIs: ["https://a"], readPages: [1]).rules.isEmpty)
    }

    @Test func parse_capPerShop_splitsIntoOneRulePerShop_eachWithItsOwnCap() throws {
        let json = """
        {"rules":[{"kind":"promo","spend_category":"online","merchants":["Shopee","Lazada","Grab"],"cashback_percent":15,
          "valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","title_th":"15%","cap_group":"g","cap_reward_thb":30,"cap_per_shop":true}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.rules.map(\.merchants) == [["Shopee"], ["Lazada"], ["Grab"]])
        #expect(Set(f.rules.map(\.id)).count == 3)
        #expect(Set(f.rules.compactMap(\.capGroupId)).count == 3)
        #expect(f.capGroups.map(\.rewardCapTHB) == [30, 30, 30])
        #expect(f.rules.allSatisfy { $0.title == "15%" && $0.reward == .cashbackPercent(15) })
    }

    @Test func parse_sharedCap_staysOneRule() throws {
        let json = """
        {"rules":[{"kind":"promo","spend_category":"online","merchants":["Shopee","Lazada"],"cashback_percent":15,
          "valid_to":"2026-12-31","valid_to_th":"31 ธ.ค. 2569","cap_reward_thb":30,"cap_per_shop":false}]}
        """
        let f = try CardPromoService.parse(json, cardId: cardId, month: month)
        #expect(f.rules.count == 1)
        #expect(f.capGroups.count == 1)
    }
}
