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
        #expect(sub.payment == .transfer)
    }

    @Test func payment_isExclusive_andSurvivesCoding() throws {
        let id = UUID()
        var t = Transaction(amount: 10, description: "x", date: Date(), type: .expense, source: .manual)
        #expect(t.payment == .transfer)
        t.payment = .cash
        t.payment = .card(id)
        #expect(t.paidInCash == false)
        #expect(t.cardId == id)
        t.payment = .cash
        #expect(t.cardId == nil)
        let decoded = try JSONDecoder().decode(Transaction.self, from: JSONEncoder().encode(t))
        #expect(decoded.payment == .cash)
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



    @Test func classify_mapsThePastedSheetWithoutGemini() {
        let text = """
        Preferred\t2/12/2026\tอาหารทั่วไป\tเซเว่น\t77
        One\t30/11/2026\tฟุ่มเฟือย\tSpotify\t249
        One\t1/12/2026\tเดินทาง\tมอไซ\t44
        One\t6/12/2026\tทำงาน เบิกได้\tgrab ไปดอนเมือง\t371
        Preferred\t6/10/2026\tทำงาน เบิกได้\tสาย hdmi\t220
        Preferred\t12/12/2026\tฟุ่มเฟือย\tshoppee\t2552
        Preferred\t12/12/2026\tอาหารทั่วไป\tstarbuck\t140
        """
        let r = SlipExtractionService.classify(SlipExtractionService.parseSubTransactionLines(text))
        #expect(r.map(\.category) == [.food, .subscription, .transport, .work, .work, .shopping, .food])
        #expect(r.map(\.reimbursement) == [nil, nil, nil, .claim, .claim, nil, nil])
        #expect(r.map(\.spendCategory) == [.grocery, nil, nil, .transport, nil, .online, nil])
        #expect(r.map(\.cardLabel) == ["Preferred", "One", "One", "One", "Preferred", "Preferred", "Preferred"])
        #expect(r[3].note == "grab ไปดอนเมือง")
        #expect(r[3].amount == 371)
        #expect(ymd(r[3].date) == [2026, 12, 6])
    }

    @Test func classify_noCard_noSpendCategory_andLoanWord() {
        let r = SlipExtractionService.classify(SlipExtractionService.parseSubTransactionLines("เพื่อนยืม\tเซเว่น\t50"))
        #expect(r.first?.spendCategory == nil)
        #expect(r.first?.reimbursement == .loan)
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

struct SpreadOverMonthsTests {

    @Test func evenAmount_splitsIntoEqualMonthlyItems() {
        let items = SubTransaction.spread(800, over: 8, from: gregorianDate(2026, 12, 27), category: .bills)
        #expect(items.map(\.amount) == Array(repeating: 100, count: 8))
        #expect(items.map { ymd($0.date) } == [
            [2026, 12, 27], [2027, 1, 27], [2027, 2, 27], [2027, 3, 27],
            [2027, 4, 27], [2027, 5, 27], [2027, 6, 27], [2027, 7, 27],
        ])
        #expect(items.map(\.note) == ["1/8", "2/8", "3/8", "4/8", "5/8", "6/8", "7/8", "8/8"])
        #expect(items.allSatisfy { $0.categoryId == .bills })
    }

    @Test func unevenAmount_keepsTheTotalToTheSatang() {
        let items = SubTransaction.spread(100, over: 3, from: gregorianDate(2026, 1, 1), category: .others)
        #expect(items.map(\.amount) == [33.34, 33.33, 33.33])
    }

    @Test func monthEnd_landsOnTheLastDayOfShorterMonths() {
        let items = SubTransaction.spread(300, over: 3, from: gregorianDate(2027, 1, 31), category: .bills)
        #expect(items.map { ymd($0.date) } == [[2027, 1, 31], [2027, 2, 28], [2027, 3, 31]])
    }
}
