//
//  CSVServiceTests.swift
//  BROKETests
//

import Testing
import Foundation
@testable import BROKE

private func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    return Calendar(identifier: .gregorian).date(from: components)!
}

private func gregorianComponents(_ date: Date) -> DateComponents {
    Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: date)
}

struct CSVExportServiceTests {

    @Test func header_includesAnnualAndSubTransactionsColumns() {
        let csv = CSVExportService().generateCSV(transactions: [])
        #expect(csv == "Date,Time,Type,Category,Amount,Note,Sender,Receiver,Bank,RefID,Annual,SubTransactions,OneOff,Reimbursement,Reimbursed,Payment,SpendCategory,Repayment\n")
    }

    @Test func row_writesSubTransactionsInlineAndAnnualFlag() {
        let t = Transaction(
            amount: 250,
            description: "Lunch",
            date: makeDate(2026, 1, 5, 12, 30),
            type: .expense,
            source: .manual,
            categoryId: .food,
            subTransactions: [
                SubTransaction(amount: 150, categoryId: .food, note: "Noodles"),
                SubTransaction(amount: 100, categoryId: .shopping),
            ],
            isAnnual: true
        )
        let rows = CSVExportService().generateCSV(transactions: [t]).components(separatedBy: "\n")
        #expect(rows[1] == "2026-01-05,12:30,Expense,Food,250.00,Lunch,-,-,-,-,Yes,Food|150.00|Noodles;Shopping|100.00|,No,-,No,Transfer,-,-")
    }

    @Test func row_withoutSubTransactions_leavesColumnEmpty() {
        let t = Transaction(amount: 10, description: "x", date: makeDate(2026, 1, 5, 8, 0), type: .expense, source: .manual, categoryId: .others)
        let rows = CSVExportService().generateCSV(transactions: [t]).components(separatedBy: "\n")
        #expect(rows[1].hasSuffix(",No,,No,-,No,Transfer,-,-"))
    }

    @Test func subNote_stripsDelimiterCharacters() {
        let t = Transaction(
            amount: 10,
            description: "x",
            date: makeDate(2026, 1, 5, 8, 0),
            type: .expense,
            source: .manual,
            categoryId: .food,
            subTransactions: [SubTransaction(amount: 10, categoryId: .food, note: "a|b;c")]
        )
        let rows = CSVExportService().generateCSV(transactions: [t]).components(separatedBy: "\n")
        #expect(rows[1].hasSuffix(",Food|10.00|a b c,No,-,No,Transfer,-,-"))
    }

    @Test func subWithDate_writesFourthPart() {
        let t = Transaction(
            amount: 249,
            description: "Card",
            date: makeDate(2026, 10, 1, 9, 0),
            type: .expense,
            source: .manual,
            categoryId: .shopping,
            subTransactions: [
                SubTransaction(amount: 249, categoryId: .shopping, note: "spotify", date: makeDate(2026, 9, 30, 0, 0)),
                SubTransaction(amount: 55, categoryId: .food, note: "matcha"),
            ]
        )
        let rows = CSVExportService().generateCSV(transactions: [t]).components(separatedBy: "\n")
        #expect(rows[1].hasSuffix(",Shopping|249.00|spotify|2026-09-30;Food|55.00|matcha,No,-,No,Transfer,-,-"))
    }
}

struct CSVImportServiceTests {

    private let service = CSVImportService()

    // MARK: - Format detection

    @Test func detectFormat_recognizesBrokeExport() {
        let csv = "Date,Time,Type,Category,Amount,Note,Sender,Receiver,Bank,RefID\n"
        #expect(service.detectFormat(content: csv) == .broke)
    }

    @Test func detectFormat_recognizesMeowJod() {
        let csv = "วันที่,เวลา,ประเภท,หมวดหมู่,แท็ก,จำนวน,โน๊ต,ช่องทางจ่าย,จ่ายจาก,ธนาคารผู้รับ,ผู้รับ\n"
        #expect(service.detectFormat(content: csv) == .meowJod)
    }

    @Test func detectFormat_unknownHeader_returnsNil() {
        #expect(service.detectFormat(content: "foo,bar\n1,2\n") == nil)
    }

    // MARK: - BROKE format (legacy 10-column export)

    @Test func parseBroke_legacyRows_mapAllFields() {
        let csv = """
        Date,Time,Type,Category,Amount,Note,Sender,Receiver,Bank,RefID
        2025-11-03,09:15,Expense,Transport,45.00,"Taxi, airport",Me,Grab,KBank,ABC123
        2025-11-04,18:00,Income,Salary,30000.00,Payday,-,-,-,-
        """
        let txs = service.parseBrokeCSV(content: csv)
        #expect(txs.count == 2)

        let expense = txs[0]
        #expect(expense.type == .expense)
        #expect(expense.categoryId == .transport)
        #expect(expense.incomeCategoryId == nil)
        #expect(expense.amount == 45)
        #expect(expense.description == "Taxi, airport")
        #expect(expense.sender == "Me")
        #expect(expense.receiver == "Grab")
        #expect(expense.bank == .kbank)
        #expect(expense.refId == "ABC123")
        #expect(expense.isAnnual == false)
        #expect(expense.subTransactions == nil)
        let c = gregorianComponents(expense.date)
        #expect(c.year == 2025 && c.month == 11 && c.day == 3 && c.hour == 9 && c.minute == 15)

        let income = txs[1]
        #expect(income.type == .income)
        #expect(income.incomeCategoryId == .salary)
        #expect(income.categoryId == nil)
        #expect(income.sender == nil)
        #expect(income.receiver == nil)
        #expect(income.bank == nil)
        #expect(income.refId == nil)
    }

    @Test func parseBroke_buddhistYear_convertsToGregorian() {
        let csv = "Date,Time,Type,Category,Amount,Note,Sender,Receiver,Bank,RefID\n2568-11-03,09:15,Expense,Food,10.00,x,-,-,-,-\n"
        let txs = service.parseBrokeCSV(content: csv)
        #expect(txs.count == 1)
        #expect(gregorianComponents(txs[0].date).year == 2025)
    }

    @Test func parseBroke_unknownCategory_fallsBackToOthers() {
        let csv = "Date,Time,Type,Category,Amount,Note,Sender,Receiver,Bank,RefID\n2025-11-03,09:15,Expense,Mystery,10.00,x,-,-,-,-\n"
        let txs = service.parseBrokeCSV(content: csv)
        #expect(txs[0].categoryId == .others)
    }

    @Test func parseBroke_skipsRowsWithInvalidAmountOrDate() {
        let csv = """
        Date,Time,Type,Category,Amount,Note,Sender,Receiver,Bank,RefID
        2025-11-03,09:15,Expense,Food,abc,x,-,-,-,-
        not-a-date,09:15,Expense,Food,10.00,x,-,-,-,-
        2025-11-03,09:15,Expense,Food,10.00,ok,-,-,-,-
        """
        let txs = service.parseBrokeCSV(content: csv)
        #expect(txs.count == 1)
        #expect(txs[0].description == "ok")
    }

    @Test func parseBroke_unescapesDoubledQuotes() {
        let csv = "Date,Time,Type,Category,Amount,Note,Sender,Receiver,Bank,RefID\n2025-11-03,09:15,Expense,Food,10.00,\"He said \"\"hi\"\"\",-,-,-,-\n"
        let txs = service.parseBrokeCSV(content: csv)
        #expect(txs[0].description == "He said \"hi\"")
    }

    // MARK: - Round trip through the new 12-column export

    @Test func roundTrip_preservesSubTransactionsAndAnnual() {
        let original = Transaction(
            refId: "REF-1",
            amount: 250,
            description: "Lunch, with \"friends\"",
            date: makeDate(2026, 1, 5, 12, 30),
            sender: "Me",
            receiver: "Cafe",
            type: .expense,
            source: .manual,
            categoryId: .food,
            bank: .scb,
            subTransactions: [
                SubTransaction(amount: 150, categoryId: .food, note: "Noodles"),
                SubTransaction(amount: 100, categoryId: .shopping),
            ],
            isAnnual: true,
            isOneOff: true,
            reimbursement: .loan,
            isReimbursed: true
        )
        let csv = CSVExportService().generateCSV(transactions: [original])
        #expect(csv.hasSuffix(",ให้ยืม: คืนแล้ว\n"))
        let txs = service.parseBrokeCSV(content: csv)
        #expect(txs.count == 1)

        let t = txs[0]
        #expect(t.refId == "REF-1")
        #expect(t.amount == 250)
        #expect(t.description == "Lunch, with \"friends\"")
        #expect(t.sender == "Me")
        #expect(t.receiver == "Cafe")
        #expect(t.type == .expense)
        #expect(t.categoryId == .food)
        #expect(t.bank == .scb)
        #expect(t.isAnnual == true)
        #expect(t.isOneOff == true)
        #expect(t.reimbursement == .loan)
        #expect(t.isReimbursed == true)
        #expect(gregorianComponents(t.date) == gregorianComponents(original.date))

        let subs = t.subTransactions ?? []
        #expect(subs.count == 2)
        #expect(subs[0].amount == 150 && subs[0].categoryId == .food && subs[0].note == "Noodles")
        #expect(subs[1].amount == 100 && subs[1].categoryId == .shopping && subs[1].note == "")
    }

    @Test func roundTrip_preservesSubTransactionDate() {
        let original = Transaction(
            amount: 304,
            description: "Card",
            date: makeDate(2026, 10, 1, 9, 0),
            type: .expense,
            source: .manual,
            categoryId: .shopping,
            subTransactions: [
                SubTransaction(amount: 249, categoryId: .shopping, note: "spotify", date: makeDate(2026, 9, 30, 0, 0)),
                SubTransaction(amount: 55, categoryId: .food, note: "matcha"),
            ]
        )
        let csv = CSVExportService().generateCSV(transactions: [original])
        let subs = service.parseBrokeCSV(content: csv).first?.subTransactions ?? []
        #expect(subs.count == 2)
        let c = gregorianComponents(subs[0].date!)
        #expect(c.year == 2026 && c.month == 9 && c.day == 30)
        #expect(subs[1].date == nil)
        #expect(subs[1].note == "matcha")
    }

    @Test func roundTrip_preservesSubTransactionReimbursement() {
        let original = Transaction(
            amount: 1000,
            description: "Dinner",
            date: makeDate(2026, 12, 1, 19, 0),
            type: .expense,
            source: .manual,
            categoryId: .food,
            subTransactions: [
                SubTransaction(amount: 400, categoryId: .food, note: "mine"),
                SubTransaction(amount: 350, categoryId: .food, note: "Ton", reimbursement: .loan),
                SubTransaction(amount: 250, categoryId: .transport, note: "taxi", date: makeDate(2026, 12, 2, 0, 0), reimbursement: .claim, isReimbursed: true),
            ]
        )
        let csv = CSVExportService().generateCSV(transactions: [original])
        #expect(csv.contains("Food|400.00|mine;Food|350.00|Ton||loan|No;Transport|250.00|taxi|2026-12-02|claim|Yes"))
        #expect(csv.hasSuffix(",Ton 350.00 ให้ยืม: รอคืน; taxi 250.00 เบิกได้: เบิกแล้ว\n"))
        let subs = service.parseBrokeCSV(content: csv).first?.subTransactions ?? []
        #expect(subs.map(\.reimbursement) == [nil, .loan, .claim])
        #expect(subs.map(\.isReimbursed) == [false, false, true])
        #expect(subs[1].date == nil)
        #expect(subs[2].date != nil)
    }

    @Test func roundTrip_preservesPayment() {
        let cardId = UUID()
        var cash = SubTransaction(amount: 40, categoryId: .food, note: "street")
        cash.payment = .cash
        let onCard = SubTransaction(amount: 60, categoryId: .food, note: "mall", cardId: cardId, spendCategory: .dining)
        var byCard = Transaction(amount: 300, description: "Dinner", date: makeDate(2026, 12, 1, 19, 0), type: .expense,
                                 source: .manual, categoryId: .food, subTransactions: [cash, onCard])
        byCard.payment = .card(cardId)
        byCard.spendCategory = .dining
        var byCash = Transaction(amount: 20, description: "Coffee", date: makeDate(2026, 12, 2, 8, 0), type: .expense,
                                 source: .manual, categoryId: .food)
        byCash.payment = .cash
        let byTransfer = Transaction(amount: 10, description: "Tip", date: makeDate(2026, 12, 3, 8, 0), type: .expense,
                                     source: .manual, categoryId: .food)

        let csv = CSVExportService().generateCSV(transactions: [byCard, byCash, byTransfer], cardName: { $0 == cardId ? "One" : nil })
        #expect(csv.contains("Food|40.00|street||||Cash|;Food|60.00|mall||||One|dining"))
        let parsed = service.parseBrokeCSV(content: csv, cardLookup: { $0 == "One" ? cardId : nil })
        #expect(parsed.map(\.payment) == [.card(cardId), .cash, .transfer])
        #expect(parsed[0].spendCategory == .dining)
        #expect(parsed[0].subTransactions?.map(\.payment) == [.cash, .card(cardId)])
    }

    @Test func parseBroke_subDateBuddhistYear_convertsToGregorian() {
        let csv = "Date,Time,Type,Category,Amount,Note,Sender,Receiver,Bank,RefID,Annual,SubTransactions\n2026-10-01,09:00,Expense,Food,10.00,x,-,-,-,-,No,Food|10.00|a|2569-09-30\n"
        let subs = service.parseBrokeCSV(content: csv).first?.subTransactions ?? []
        #expect(gregorianComponents(subs[0].date!).year == 2026)
    }

    // MARK: - Meow Jod format still parses

    @Test func parseCSV_meowJodRow_stillProducesSlipData() async throws {
        let csv = """
        วันที่,เวลา,ประเภท,หมวดหมู่,แท็ก,จำนวน,โน๊ต,ช่องทางจ่าย,จ่ายจาก,ธนาคารผู้รับ,ผู้รับ
        3/11/2025,09:15,รายจ่าย,อาหาร,,-120,ข้าว,,KBank,SCB,ร้านข้าว
        """
        let slips = try await service.parseCSV(content: csv)
        #expect(slips.count == 1)
        #expect(slips[0].parsedAmount == 120)
        #expect(slips[0].typeHint == "expense")
        #expect(slips[0].categoryHint == "อาหาร")
    }
}

// MARK: - Sub-transaction card fields

struct CSVCardFieldTests {
    private let cardId = UUID()
    private let service = CSVImportService()

    private func tx(_ subs: [SubTransaction]) -> Transaction {
        Transaction(amount: 100, description: "x", date: makeDate(2026, 1, 5, 12, 0),
                    type: .expense, source: .manual, categoryId: .food, subTransactions: subs)
    }

    private func csv(_ cell: String) -> String {
        "Date,Time,Type,Category,Amount,Note,Sender,Receiver,Bank,RefID,Annual,SubTransactions,OneOff,Reimbursement,Reimbursed\n"
            + "2026-01-05,12:00,Expense,Food,100.00,x,-,-,-,-,No,\(cell),No,-,No\n"
    }

    @Test func subTransactionCard_roundTrips() {
        let sub = SubTransaction(amount: 50, categoryId: .food, note: "gas", cardId: cardId, spendCategory: .fuel)
        let out = CSVExportService().generateCSV(transactions: [tx([sub])], cardName: { $0 == cardId ? "KTC Digital Platinum Mastercard" : nil })
        #expect(out.contains("Food|50.00|gas||||KTC Digital Platinum Mastercard|fuel"))
        let subs = service.parseBrokeCSV(content: out, cardLookup: { $0 == "KTC Digital Platinum Mastercard" ? cardId : nil }).first?.subTransactions ?? []
        #expect(subs.count == 1)
        #expect(subs[0].cardId == cardId && subs[0].spendCategory == .fuel)
        #expect(subs[0].date == nil && subs[0].reimbursement == nil && subs[0].isReimbursed == false)
    }

    @Test func subTransactionCard_withDateAndReimbursement_roundTrips() {
        let sub = SubTransaction(amount: 50, categoryId: .food, date: makeDate(2026, 1, 3, 0, 0),
                                 reimbursement: .claim, isReimbursed: true, cardId: cardId, spendCategory: .dining)
        let out = CSVExportService().generateCSV(transactions: [tx([sub])], cardName: { _ in "Card A" })
        let subs = service.parseBrokeCSV(content: out, cardLookup: { _ in cardId }).first?.subTransactions ?? []
        #expect(subs[0].cardId == cardId && subs[0].spendCategory == .dining)
        #expect(subs[0].reimbursement == .claim && subs[0].isReimbursed == true && subs[0].date != nil)
    }

    @Test func cardName_stripsDelimiters() {
        let sub = SubTransaction(amount: 50, categoryId: .food, cardId: cardId, spendCategory: .other)
        let out = CSVExportService().generateCSV(transactions: [tx([sub])], cardName: { _ in "A|B;C" })
        #expect(out.contains("|A B C|other"))
    }

    @Test func subWithoutCard_isByteIdenticalToLegacy() {
        let subs = [SubTransaction(amount: 150, categoryId: .food, note: "Noodles"),
                    SubTransaction(amount: 20, categoryId: .food, note: "n", date: makeDate(2026, 1, 3, 0, 0)),
                    SubTransaction(amount: 30, categoryId: .food, note: "r", reimbursement: .loan, isReimbursed: false)]
        let out = CSVExportService().generateCSV(transactions: [tx(subs)], cardName: { _ in "Card A" })
        #expect(out.contains("Food|150.00|Noodles;Food|20.00|n|2026-01-03;Food|30.00|r||loan|No,"))
    }

    @Test func oldSubTransactionCell_importsWithNilCard() {
        let out = csv("\"Food|34.00|กะเพรา;Food|34.00|x|2026-10-01|claim|Yes\"")
        let subs = service.parseBrokeCSV(content: out, cardLookup: { _ in cardId }).first?.subTransactions ?? []
        #expect(subs.count == 2)
        #expect(subs.allSatisfy { $0.cardId == nil && $0.spendCategory == nil })
        #expect(subs[1].reimbursement == .claim && subs[1].isReimbursed == true)
    }

    @Test func unknownCardName_importsNil() {
        let out = csv("Food|34.00|x|||Premier|fuel")
        let subs = service.parseBrokeCSV(content: out, cardLookup: { _ in nil }).first?.subTransactions ?? []
        #expect(subs.count == 1)
        #expect(subs[0].cardId == nil)
        #expect(subs[0].spendCategory == nil)
    }
}
