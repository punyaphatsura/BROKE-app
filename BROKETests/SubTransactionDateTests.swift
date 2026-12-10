//
//  SubTransactionDateTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

private func gregorianDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day))!
}

private func ymd(_ date: Date?) -> [Int]? {
    guard let date else { return nil }
    let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
    return [c.year!, c.month!, c.day!]
}

struct SubTransactionModelTests {

    @Test func decode_oldSubTransaction_hasNilCardFields() throws {
        let json = #"{"amount": 10, "categoryId": "1", "note": "x"}"#.data(using: .utf8)!
        let sub = try JSONDecoder().decode(SubTransaction.self, from: json)
        #expect(sub.cardId == nil)
        #expect(sub.spendCategory == nil)
    }

    @Test func encodeDecode_keepsCardFields() throws {
        let id = UUID()
        let original = SubTransaction(amount: 5, categoryId: .transport, cardId: id, spendCategory: .fuel)
        let decoded = try JSONDecoder().decode(SubTransaction.self, from: JSONEncoder().encode(original))
        #expect(decoded.cardId == id)
        #expect(decoded.spendCategory == .fuel)
    }

    @Test func decode_withoutDate_isNil() throws {
        let json = #"{"amount": 10, "categoryId": "1", "note": "x"}"#.data(using: .utf8)!
        let sub = try JSONDecoder().decode(SubTransaction.self, from: json)
        #expect(sub.date == nil)
        #expect(sub.amount == 10)
    }

    @Test func encodeDecode_keepsDate() throws {
        let original = SubTransaction(amount: 249, categoryId: .shopping, note: "spotify", date: gregorianDate(2026, 9, 30))
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SubTransaction.self, from: data)
        #expect(ymd(decoded.date) == [2026, 9, 30])
    }
}

struct SubTransactionLineParserTests {

    @Test func joinGeminiResults_passesSpendCategoryAndCardLabel() {
        let lines = SlipExtractionService.parseSubTransactionLines("One\t7/5/2026\tเดินทาง\tเติมแก๊ส\t387")
        let json: [[String: Any]] = [["index": 1, "category": "transport", "spend_category": "fuel", "note": "เติมแก๊ส"]]
        let results = SlipExtractionService.joinGeminiResults(json, lines: lines)
        #expect(results.count == 1)
        #expect(results[0].category == .transport)
        #expect(results[0].spendCategory == .fuel)
        #expect(results[0].cardLabel == "One")
    }

    @Test func joinGeminiResults_unknownSpendCategory_isNil() {
        let lines = SlipExtractionService.parseSubTransactionLines("One\t7/5/2026\tเดินทาง\tเติมแก๊ส\t387")
        let json: [[String: Any]] = [["index": 1, "category": "transport", "spend_category": "xyz", "note": "เติมแก๊ส"]]
        let results = SlipExtractionService.joinGeminiResults(json, lines: lines)
        #expect(results.count == 1)
        #expect(results[0].spendCategory == nil)
    }

    @Test func resolveCards_unknownLabel_keepsLineAndReports() {
        let id = UUID()
        let items = ["One", "Premier", nil, "Premier"].map {
            ParsedSubTransaction(category: .food, amount: 1, note: "", date: nil, cardLabel: $0, spendCategory: nil)
        }
        let r = SlipExtractionService.resolveCards(items) { $0 == "One" ? id : nil }
        #expect(r.cardIds == [id, nil, nil, nil])
        #expect(r.unknownLabels == ["Premier"])
    }

    @Test func datedExample_parsesAllFourLines() {
        let text = "30/9/2026\tฟุ่มเฟือย\tspotify\t249\n1/10/2026\tฟุ่มเฟือย\tjett fitness\t1300\n1/10/2026\tอาหารทั่วไป\tมัทฉะ\t55\n1/10/2026\tอาหารทั่วไป\tกะเพรา\t34"
        let lines = SlipExtractionService.parseSubTransactionLines(text)
        #expect(lines.count == 4)
        #expect(lines.map(\.index) == [1, 2, 3, 4])
        #expect(lines.map(\.amount) == [249, 1300, 55, 34])
        #expect(lines.map(\.place) == ["spotify", "jett fitness", "มัทฉะ", "กะเพรา"])
        #expect(lines.map(\.thaiCategory) == ["ฟุ่มเฟือย", "ฟุ่มเฟือย", "อาหารทั่วไป", "อาหารทั่วไป"])
        #expect(ymd(lines[0].date) == [2026, 9, 30])
        #expect(ymd(lines[1].date) == [2026, 10, 1])
        #expect(ymd(lines[3].date) == [2026, 10, 1])
    }

    @Test func sheetRow_withCardAndFlag_parses() {
        let lines = SlipExtractionService.parseSubTransactionLines("Preferred\t1/5/2026\tอาหารทั่วไป\tเซเว่น\t15\tTRUE")
        #expect(lines.count == 1)
        #expect(lines[0].cardLabel == "Preferred")
        #expect(ymd(lines[0].date) == [2026, 5, 1])
        #expect(lines[0].thaiCategory == "อาหารทั่วไป")
        #expect(lines[0].place == "เซเว่น")
        #expect(lines[0].amount == 15)
    }

    @Test func sheetRow_falseFlag_parses() {
        let lines = SlipExtractionService.parseSubTransactionLines("Preferred\t1/5/2026\tอาหารทั่วไป\tเซเว่น\t15\tFALSE")
        #expect(lines.count == 1)
        #expect(lines[0].amount == 15)
    }

    @Test func blankSheetRow_isSkipped() {
        let lines = SlipExtractionService.parseSubTransactionLines("\t\t\t\t\tFALSE\nOne\t7/5/2026\tเดินทาง\tBts\t47\tTRUE")
        #expect(lines.count == 1)
        #expect(lines[0].cardLabel == "One")
        #expect(lines[0].index == 2)
    }

    @Test func legacyRows_haveNilCardLabel() {
        let dated = SlipExtractionService.parseSubTransactionLines("30/9/2026\tฟุ่มเฟือย\tspotify\t249")
        let undated = SlipExtractionService.parseSubTransactionLines("อาหาร\tกะเพรา\t34")
        #expect(dated.count == 1 && dated[0].cardLabel == nil)
        #expect(undated.count == 1 && undated[0].cardLabel == nil)
    }

    @Test func cardRow_withThousandsComma() {
        let lines = SlipExtractionService.parseSubTransactionLines("One\t1/5/2026\tฟุ่มเฟือย\tfitness\t1,300\tTRUE")
        #expect(lines.count == 1)
        #expect(lines[0].amount == 1300)
    }

    @Test func legacyThreeColumnLine_hasNilDate() {
        let lines = SlipExtractionService.parseSubTransactionLines("อาหาร\tกะเพรา\t34")
        #expect(lines.count == 1)
        #expect(lines[0].date == nil)
        #expect(lines[0].thaiCategory == "อาหาร")
        #expect(lines[0].place == "กะเพรา")
        #expect(lines[0].amount == 34)
    }

    @Test func mixedDatedAndUndatedLines() {
        let lines = SlipExtractionService.parseSubTransactionLines("30/9/2026\tอาหาร\tกะเพรา\t34\nอาหาร\tมัทฉะ\t55")
        #expect(lines.count == 2)
        #expect(ymd(lines[0].date) == [2026, 9, 30])
        #expect(lines[1].date == nil)
        #expect(lines[1].place == "มัทฉะ")
    }

    @Test func invalidDate_skipsLine() {
        let lines = SlipExtractionService.parseSubTransactionLines("31/2/2026\tอาหาร\tกะเพรา\t34\n1/10/2026\tอาหาร\tมัทฉะ\t55")
        #expect(lines.count == 1)
        #expect(lines[0].place == "มัทฉะ")
    }

    @Test func buddhistYear_convertsToGregorian() {
        let lines = SlipExtractionService.parseSubTransactionLines("30/9/2569\tอาหาร\tกะเพรา\t34")
        #expect(ymd(lines.first?.date) == [2026, 9, 30])
    }

    @Test func amountWithThousandsSeparator_parses() {
        let lines = SlipExtractionService.parseSubTransactionLines("1/10/2026\tฟุ่มเฟือย\tjett fitness\t1,300")
        #expect(lines.first?.amount == 1300)
    }

    @Test func nonNumericAmountOrTooFewColumns_skipsLine() {
        let lines = SlipExtractionService.parseSubTransactionLines("อาหาร\tกะเพรา\tabc\n1/10/2026\tอาหาร\t34\nอาหาร\tมัทฉะ\t55")
        #expect(lines.count == 1)
        #expect(lines[0].place == "มัทฉะ")
    }

    @Test func joinGeminiResults_matchesByIndex() {
        let lines = SlipExtractionService.parseSubTransactionLines("30/9/2026\tฟุ่มเฟือย\tspotify\t249\n1/10/2026\tอาหาร\tกะเพรา\t34")
        // Out of order, and line 1 has an unknown category, so it is dropped
        let json: [[String: Any]] = [
            ["index": 2, "category": "food", "amount": 34, "note": "กะเพรา"],
            ["index": 1, "category": "nonsense", "amount": 249, "note": "spotify"],
        ]
        let results = SlipExtractionService.joinGeminiResults(json, lines: lines)
        #expect(results.count == 1)
        #expect(results[0].category == .food)
        #expect(results[0].note == "กะเพรา")
        #expect(ymd(results[0].date) == [2026, 10, 1])
    }

    @Test func joinGeminiResults_keepsLineOrder() {
        let lines = SlipExtractionService.parseSubTransactionLines("30/9/2026\tฟุ่มเฟือย\tspotify\t249\n1/10/2026\tอาหาร\tกะเพรา\t34")
        let json: [[String: Any]] = [
            ["index": 2, "category": "food", "amount": 34.0, "note": "กะเพรา"],
            ["index": 1, "category": "entertainment", "amount": 249, "note": "spotify"],
        ]
        let results = SlipExtractionService.joinGeminiResults(json, lines: lines)
        #expect(results.map { $0.note } == ["spotify", "กะเพรา"])
        #expect(ymd(results[0].date) == [2026, 9, 30])
    }

    @Test func joinGeminiResults_mapsSubscriptionKey() {
        let lines = SlipExtractionService.parseSubTransactionLines("30/9/2026\tรายเดือน\tchatgpt\t690")
        let json: [[String: Any]] = [["index": 1, "category": "subscription", "amount": 690, "note": "chatgpt"]]
        #expect(SlipExtractionService.joinGeminiResults(json, lines: lines).first?.category == .subscription)
    }

    @Test func joinGeminiResults_usesLocalAmountNotGemini() {
        let lines = SlipExtractionService.parseSubTransactionLines("1/10/2026\tอาหาร\tมัทฉะ\t34.50")
        let json: [[String: Any]] = [["index": 1, "category": "food", "amount": 34, "note": "มัทฉะ"]]
        let results = SlipExtractionService.joinGeminiResults(json, lines: lines)
        #expect(results.first?.amount == 34.5)
    }

    @Test func joinGeminiResults_acceptsStringIndex() {
        let lines = SlipExtractionService.parseSubTransactionLines("30/9/2026\tฟุ่มเฟือย\tspotify\t249")
        let json: [[String: Any]] = [["index": "1", "category": "entertainment", "amount": 249, "note": "spotify"]]
        let results = SlipExtractionService.joinGeminiResults(json, lines: lines)
        #expect(results.count == 1)
        #expect(ymd(results.first?.date) == [2026, 9, 30])
    }

    @Test func joinGeminiResults_missingIndex_fallsBackToPosition() {
        let lines = SlipExtractionService.parseSubTransactionLines("30/9/2026\tฟุ่มเฟือย\tspotify\t249\n1/10/2026\tอาหาร\tกะเพรา\t34")
        let json: [[String: Any]] = [
            ["category": "entertainment", "amount": 249, "note": "spotify"],
            ["category": "food", "amount": 34, "note": "กะเพรา"],
        ]
        let results = SlipExtractionService.joinGeminiResults(json, lines: lines)
        #expect(results.map { $0.category } == [.entertainment, .food])
        #expect(ymd(results[0].date) == [2026, 9, 30])
        #expect(ymd(results[1].date) == [2026, 10, 1])
    }

    @Test func joinGeminiResults_missingIndex_countMismatch_dropsAll() {
        let lines = SlipExtractionService.parseSubTransactionLines("30/9/2026\tฟุ่มเฟือย\tspotify\t249\n1/10/2026\tอาหาร\tกะเพรา\t34")
        let json: [[String: Any]] = [["category": "food", "amount": 34, "note": "กะเพรา"]]
        #expect(SlipExtractionService.joinGeminiResults(json, lines: lines).isEmpty)
    }
}

struct FlattenTransactionsTests {

    @Test func subWithOwnDate_landsInItsOwnMonth() {
        let parent = Transaction(
            amount: 304,
            description: "Card",
            date: gregorianDate(2026, 10, 1),
            type: .expense,
            source: .manual,
            categoryId: .shopping,
            subTransactions: [
                SubTransaction(amount: 249, categoryId: .shopping, note: "spotify", date: gregorianDate(2026, 9, 30)),
                SubTransaction(amount: 55, categoryId: .food, note: "matcha"),
            ]
        )
        let flat = flattenTransactions([parent])
        #expect(flat.count == 2)
        #expect(ymd(flat[0].date) == [2026, 9, 30])
        #expect(flat[0].amount == 249)
        #expect(ymd(flat[1].date) == [2026, 10, 1])
        #expect(flat[1].amount == 55)

        let calendar = Calendar.current
        let september = flat.filter { calendar.component(.month, from: $0.date) == 9 }
        #expect(september.map(\.amount) == [249])
    }
}
