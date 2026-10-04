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
