# Sub-Transaction Dates Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give each `SubTransaction` an optional date, count it in its own month in Analytics, read a leading `d/M/yyyy` column in the Gemini paste, and carry the date through CSV export/import.

**Architecture:** `SubTransaction.date: Date?` (`nil` = parent's date). Analytics flattens sub-transactions *before* filtering by month, using the sub's date. Paste-line parsing and the Gemini result join become static pure functions on `SlipExtractionService`, so tests don't need Firebase. The CSV sub cell gains an optional 4th `|` part (`yyyy-MM-dd`).

**Tech Stack:** Swift 5.9, SwiftUI, Swift Testing (`import Testing`, `@Test`, `#expect`), FirebaseAILogic (Gemini), Xcode `xcodebuild`.

**Spec:** `docs/superpowers/specs/2026-10-04-sub-transaction-dates-design.md`

## Global Constraints

- `SubTransaction.date` is optional; `nil` means "same as parent". JSON saved without `date` must still decode.
- Dates are parsed locally, never by Gemini. Gemini only maps Thai category → `ExpenseCategory`.
- Paste date format: `d/M/yyyy`, Gregorian, `en_US_POSIX`; a year above 2400 is re-parsed with the Buddhist calendar.
- CSV sub cell: `Category|Amount|Note|yyyy-MM-dd` when dated, `Category|Amount|Note` when not. Old 3-part cells must still import.
- Pasting does not change the parent's date. The Home list and the annual-expenses section are unchanged.
- Test command (all unit tests): `xcodebuild test -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:BROKETests 2>&1 | tail -40`

## Review Focus

1. A first column that *looks* like a date but isn't valid (`31/2/2026`): skip the line. Don't treat the date text as a Thai category. → Task 2 test `invalidDate_skipsLine`.
2. Amounts copied from a spreadsheet with thousands separators (`1,300`) should parse as 1300, not drop the line. → Task 2 test `amountWithThousandsSeparator_parses`.
3. A Buddhist-year paste (`30/9/2569`) should land in 2026. → Task 2 test `buddhistYear_convertsToGregorian`.
4. Gemini returns fewer elements, or out of order: the dates that are returned must stay attached to the correct items, never shifted. → Task 2 test `joinGeminiResults_matchesByIndex`.
5. A paste mixing dated and undated lines: dated lines get their date, undated lines get `nil`. → Task 2 test `mixedDatedAndUndatedLines`.

---

### Task 1: Add `date` to `SubTransaction`

**Files:**
- Modify: `BROKE/Models/Transaction.swift:149-170`
- Create: `BROKETests/SubTransactionDateTests.swift`

**Interfaces:**
- Produces: `SubTransaction.date: Date?` and `SubTransaction.init(amount: Double, categoryId: ExpenseCategory, note: String = "", date: Date? = nil)`

- [ ] **Step 1: Write the failing test**

Create `BROKETests/SubTransactionDateTests.swift`:

```swift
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
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:BROKETests 2>&1 | tail -40`
Expected: build FAILS with `extra argument 'date' in call` (or `value of type 'SubTransaction' has no member 'date'`).

- [ ] **Step 3: Implement**

In `BROKE/Models/Transaction.swift`, replace the `SubTransaction` struct with:

```swift
struct SubTransaction: Identifiable, Codable {
    var id = UUID()
    var amount: Double
    var categoryId: ExpenseCategory
    var note: String = ""
    /// nil means the sub-transaction shares the parent transaction's date.
    var date: Date? = nil

    init(amount: Double, categoryId: ExpenseCategory, note: String = "", date: Date? = nil) {
        self.amount = amount
        self.categoryId = categoryId
        self.note = note
        self.date = date
    }

    private enum CodingKeys: String, CodingKey {
        case id, amount, categoryId, note, date
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        amount = try container.decode(Double.self, forKey: .amount)
        categoryId = try container.decode(ExpenseCategory.self, forKey: .categoryId)
        note = (try? container.decode(String.self, forKey: .note)) ?? ""
        date = try container.decodeIfPresent(Date.self, forKey: .date)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:BROKETests 2>&1 | tail -40`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add BROKE/Models/Transaction.swift BROKETests/SubTransactionDateTests.swift
git commit -m "feat: add optional date to SubTransaction"
```

---

### Task 2: Parse dated paste lines and join Gemini results by index

**Files:**
- Modify: `BROKE/Services/SlipExtractionService.swift:320-405` (`parseSubTransactionsText`)
- Test: `BROKETests/SubTransactionDateTests.swift`

**Interfaces:**
- Consumes: `SubTransaction.date` (Task 1), only through callers.
- Produces:
  - `struct SubTransactionLine: Equatable { let index: Int; let date: Date?; let thaiCategory: String; let place: String; let amount: Double }` (top level in `SlipExtractionService.swift`)
  - `static func SlipExtractionService.parseSubTransactionLines(_ text: String) -> [SubTransactionLine]`
  - `static func SlipExtractionService.joinGeminiResults(_ json: [[String: Any]], lines: [SubTransactionLine]) -> [(category: ExpenseCategory, amount: Double, note: String, date: Date?)]`
  - `func parseSubTransactionsText(_ text: String) async throws -> [(category: ExpenseCategory, amount: Double, note: String, date: Date?)]`

- [ ] **Step 1: Write the failing tests**

Append to `BROKETests/SubTransactionDateTests.swift`:

```swift
struct SubTransactionLineParserTests {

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
        #expect(results.map(\.note) == ["spotify", "กะเพรา"])
        #expect(ymd(results[0].date) == [2026, 9, 30])
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:BROKETests 2>&1 | tail -40`
Expected: build FAILS with `type 'SlipExtractionService' has no member 'parseSubTransactionLines'`.

- [ ] **Step 3: Implement**

In `BROKE/Services/SlipExtractionService.swift`, add this at top level, just above `class SlipExtractionService`:

```swift
/// One pasted sub-transaction line before Gemini maps its category. `index` is 1-based and is echoed back by Gemini.
struct SubTransactionLine: Equatable {
    let index: Int
    let date: Date?
    let thaiCategory: String
    let place: String
    let amount: Double
}
```

Replace the whole `parseSubTransactionsText` function (from `func parseSubTransactionsText` to its closing brace) with:

```swift
    private static let pasteDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d/M/yyyy"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.isLenient = false
        return f
    }()

    /// Pasted dates written on a Thai Buddhist calendar carry years like 2569.
    private static let pasteBuddhistDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d/M/yyyy"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .buddhist)
        f.isLenient = false
        return f
    }()

    /// Splits pasted text into lines of `[d/M/yyyy\t]category\tplace…\tamount`.
    /// A first column shaped like a date that fails to parse skips the line rather than becoming the category.
    static func parseSubTransactionLines(_ text: String) -> [SubTransactionLine] {
        let rawLines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var result: [SubTransactionLine] = []
        for (i, line) in rawLines.enumerated() {
            var parts = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            var date: Date? = nil
            if let first = parts.first, first.range(of: #"^\d{1,2}/\d{1,2}/\d{4}$"#, options: .regularExpression) != nil {
                guard var parsed = pasteDateFormatter.date(from: first) else { continue }
                if Calendar(identifier: .gregorian).component(.year, from: parsed) > 2400 {
                    guard let buddhist = pasteBuddhistDateFormatter.date(from: first) else { continue }
                    parsed = buddhist
                }
                date = parsed
                parts.removeFirst()
            }
            guard parts.count >= 3,
                  let amount = Double(parts.last!.replacingOccurrences(of: ",", with: "")) else { continue }
            result.append(SubTransactionLine(
                index: i + 1,
                date: date,
                thaiCategory: parts[0],
                place: parts.dropFirst().dropLast().joined(separator: " "),
                amount: amount
            ))
        }
        return result
    }

    /// Matches Gemini's JSON elements back to the pasted lines by their echoed `index`, so a dropped
    /// or reordered element can never move a date onto the wrong item. Output follows line order.
    static func joinGeminiResults(_ json: [[String: Any]], lines: [SubTransactionLine]) -> [(category: ExpenseCategory, amount: Double, note: String, date: Date?)] {
        let categoryMap: [String: ExpenseCategory] = [
            "food": .food, "transport": .transport, "accommodation": .accommodation,
            "entertainment": .entertainment, "shopping": .shopping, "health": .health,
            "necessary": .necessary, "gift": .gift, "investment": .investment,
            "tax": .tax, "education": .education, "travel": .travel,
            "insurance": .insurance, "bills": .bills, "family": .family, "others": .others,
        ]

        var byIndex: [Int: [String: Any]] = [:]
        for item in json {
            if let index = (item["index"] as? Int) ?? (item["index"] as? Double).map(Int.init) {
                byIndex[index] = item
            }
        }

        return lines.compactMap { line in
            guard let item = byIndex[line.index],
                  let key = item["category"] as? String,
                  let category = categoryMap[key] else { return nil }
            let amount: Double
            if let d = item["amount"] as? Double { amount = d }
            else if let i = item["amount"] as? Int { amount = Double(i) }
            else { amount = line.amount }
            let note = item["note"] as? String ?? line.place
            return (category: category, amount: amount, note: note, date: line.date)
        }
    }

    func parseSubTransactionsText(_ text: String) async throws -> [(category: ExpenseCategory, amount: Double, note: String, date: Date?)] {
        // Pre-format: parse each line locally (dates included) before sending to Gemini
        let lines = Self.parseSubTransactionLines(text)

        guard !lines.isEmpty else {
            throw NSError(domain: "GeminiParse", code: 3, userInfo: [NSLocalizedDescriptionKey: "No lines matched expected format (tab-separated: [date\\t]category\\tplace\\tamount)"])
        }

        let structuredLines = lines.map {
            "[\($0.index)] thai_category=\"\($0.thaiCategory)\" place=\"\($0.place)\" amount=\(Int($0.amount))"
        }

        let prompt = """
        You are given a structured expense list. Each line has a Thai category, a place name, and an amount.
        Map each thai_category to exactly one of these English keys:
        food, transport, accommodation, entertainment, shopping, health, necessary, gift, investment, tax, education, travel, insurance, bills, family, others

        Thai category mapping hints:
        - อาหาร/กิน/กาแฟ/เครื่องดื่ม → food
        - เดินทาง/รถ/มอไซ/bts/mrt → transport
        - ที่พัก/บ้าน/โรงแรม → accommodation
        - บันเทิง/ดูหนัง/เกม/สตรีม/spotify/fitness → entertainment
        - ฟุ่มเฟือย/ช้อปปิ้ง/shopee/lazada → shopping
        - สุขภาพ/ยา/หมอ → health
        - จำเป็น/ของใช้ → necessary
        - ของขวัญ → gift
        - ลงทุน → investment
        - ภาษี → tax
        - เรียน/การศึกษา → education
        - ท่องเที่ยว → travel
        - ประกัน → insurance
        - บิล/ค่าน้ำ/ค่าไฟ/อินเทอร์เน็ต → bills
        - ครอบครัว/สัตว์เลี้ยง → family

        Expense list (\(structuredLines.count) items):
        \(structuredLines.joined(separator: "\n"))

        Return ONLY a valid JSON array with exactly \(structuredLines.count) elements, no markdown.
        Each element: {"index": <the number in brackets>, "category": "<key>", "amount": <number>, "note": "<place>"}
        """

        let response = try await model.generateContent(prompt)
        guard let responseText = response.text else {
            throw NSError(domain: "GeminiParse", code: 0, userInfo: [NSLocalizedDescriptionKey: "No response from Gemini"])
        }

        let cleanText = responseText
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = cleanText.data(using: .utf8),
              let jsonArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NSError(domain: "GeminiParse", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to parse Gemini response"])
        }

        return Self.joinGeminiResults(jsonArray, lines: lines)
    }
```

Note: the old code threw error code 2 ("No valid lines found") for blank input. Blank input now yields zero lines and hits the code-3 error. `AddTransactionView` only shows `localizedDescription`, so nothing else depends on the code.

`AddTransactionView.parseSubText()` still compiles, because it only reads `.category`, `.amount` and `.note` from each tuple. Task 5 wires in the date.

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:BROKETests 2>&1 | tail -40`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add BROKE/Services/SlipExtractionService.swift BROKETests/SubTransactionDateTests.swift
git commit -m "feat: parse dated sub-transaction paste lines and join Gemini results by index"
```

---

### Task 3: Carry sub-transaction dates through CSV export/import

**Files:**
- Modify: `BROKE/Services/CSVExportService.swift` (`generateCSV`, `encodeSubTransactions`)
- Modify: `BROKE/Services/CSVImportService.swift` (`parseSubTransactions`)
- Test: `BROKETests/CSVServiceTests.swift`

**Interfaces:**
- Consumes: `SubTransaction.date`, `SubTransaction.init(amount:categoryId:note:date:)` (Task 1)
- Produces: CSV sub cell format `Category|Amount|Note|yyyy-MM-dd` (date part only when set)

- [ ] **Step 1: Write the failing tests**

In `BROKETests/CSVServiceTests.swift`, add inside `struct CSVExportServiceTests` (after `subNote_stripsDelimiterCharacters`):

```swift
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
        #expect(rows[1].hasSuffix(",Shopping|249.00|spotify|2026-09-30;Food|55.00|matcha"))
    }
```

Add inside `struct CSVImportServiceTests` (after `roundTrip_preservesSubTransactionsAndAnnual`):

```swift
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

    @Test func parseBroke_subDateBuddhistYear_convertsToGregorian() {
        let csv = "Date,Time,Type,Category,Amount,Note,Sender,Receiver,Bank,RefID,Annual,SubTransactions\n2026-10-01,09:00,Expense,Food,10.00,x,-,-,-,-,No,Food|10.00|a|2569-09-30\n"
        let subs = service.parseBrokeCSV(content: csv).first?.subTransactions ?? []
        #expect(gregorianComponents(subs[0].date!).year == 2026)
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:BROKETests 2>&1 | tail -40`
Expected: `subWithDate_writesFourthPart` fails (no `|2026-09-30`). `roundTrip_preservesSubTransactionDate` fails or crashes on `subs[0].date!`, because the date is nil. Both are FAIL.

- [ ] **Step 3: Implement export**

In `BROKE/Services/CSVExportService.swift`, change the call in `generateCSV` from:

```swift
            let subs = cleanString(encodeSubTransactions(transaction.subTransactions))
```

to:

```swift
            let subs = cleanString(encodeSubTransactions(transaction.subTransactions, dateFormatter: dateFormatter))
```

Replace `encodeSubTransactions` with:

```swift
    /// Encodes sub-transactions as `Category|Amount|Note[|yyyy-MM-dd];...` so a transaction stays on one row.
    /// The date part is only written when the sub-transaction has its own date.
    /// `|` and `;` inside a note are replaced with spaces since they act as delimiters.
    private func encodeSubTransactions(_ subs: [SubTransaction]?, dateFormatter: DateFormatter) -> String {
        guard let subs = subs, !subs.isEmpty else { return "" }
        return subs.map { sub in
            let note = sub.note
                .replacingOccurrences(of: "|", with: " ")
                .replacingOccurrences(of: ";", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
            let base = "\(sub.categoryId.displayName)|\(String(format: "%.2f", sub.amount))|\(note)"
            guard let date = sub.date else { return base }
            return "\(base)|\(dateFormatter.string(from: date))"
        }.joined(separator: ";")
    }
```

(`dateFormatter` in `generateCSV` is already `yyyy-MM-dd`, Gregorian, `en_US_POSIX`.)

- [ ] **Step 4: Implement import**

In `BROKE/Services/CSVImportService.swift`, replace `parseSubTransactions` with:

```swift
    /// Inverse of `CSVExportService.encodeSubTransactions`: `Category|Amount|Note[|yyyy-MM-dd];...`
    private func parseSubTransactions(_ cell: String) -> [SubTransaction]? {
        let subs = cell.split(separator: ";").compactMap { entry -> SubTransaction? in
            let parts = entry.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, let amount = Double(parts[1]) else { return nil }
            return SubTransaction(
                amount: amount,
                categoryId: matchExpenseCategory(named: parts[0]),
                note: parts.count > 2 ? parts[2] : "",
                date: parts.count > 3 ? parseBrokeDate(parts[3], time: "") : nil
            )
        }
        return subs.isEmpty ? nil : subs
    }
```

(`parseBrokeDate` already treats an empty time as `00:00` and re-parses years above 2400 with the Buddhist calendar.)

- [ ] **Step 5: Run tests to verify they pass**

Run: `xcodebuild test -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:BROKETests 2>&1 | tail -40`
Expected: `** TEST SUCCEEDED **`. The existing `row_writesSubTransactionsInlineAndAnnualFlag` and `roundTrip_preservesSubTransactionsAndAnnual` tests still pass, which shows the 3-part form is unchanged.

- [ ] **Step 6: Commit**

```bash
git add BROKE/Services/CSVExportService.swift BROKE/Services/CSVImportService.swift BROKETests/CSVServiceTests.swift
git commit -m "feat: export and import sub-transaction dates in CSV"
```

---

### Task 4: Count sub-transactions in their own month in Analytics

**Files:**
- Modify: `BROKE/Views/AnalyticsView.swift` (`getTransactions(for:)` ~line 21, `ExpenseTrendChart(...)` call ~line 84, `CategoryPerformanceList.rows` ~line 652, `flattenTransactions` ~line 1017)

**Interfaces:**
- Consumes: `SubTransaction.date` (Task 1)
- Produces: nothing new; `flattenTransactions` keeps its signature.

`flattenTransactions` is `fileprivate` in a view file, so there's no unit test here. Verification is a build plus the manual check in Step 6.

- [ ] **Step 1: Use the sub's date when flattening**

In `flattenTransactions`, add `newT.date = sub.date ?? t.date` so the loop body reads:

```swift
            for sub in subs {
                var newT = t
                newT.id = UUID() // Unique ID for analytics list
                newT.amount = sub.amount
                newT.categoryId = sub.categoryId
                newT.date = sub.date ?? t.date
                newT.subTransactions = nil // Avoid recursion
                result.append(newT)
            }
```

- [ ] **Step 2: Flatten before filtering the month**

Replace `getTransactions(for:)` with:

```swift
    private func getTransactions(for date: Date) -> [Transaction] {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        // Flatten first so a sub-transaction counts in the month of its own date
        return flattenTransactions(transactionStore.getAllTransactions()).filter {
            let tYear = calendar.component(.year, from: $0.date)
            let tMonth = calendar.component(.month, from: $0.date)
            return tYear == year && tMonth == month
        }
    }
```

- [ ] **Step 3: Feed the trend chart flattened data**

In `body`, change:

```swift
                ExpenseTrendChart(
                    transactions: transactionStore.getAllTransactions(),
                    currentDate: currentDate
                )
```

to:

```swift
                ExpenseTrendChart(
                    transactions: flattenTransactions(transactionStore.getAllTransactions()),
                    currentDate: currentDate
                )
```

- [ ] **Step 4: Flatten before bucketing in `CategoryPerformanceList.rows`**

Change:

```swift
        let allExpense = transactionStore.getAllTransactions().filter { $0.type == .expense }
```

to:

```swift
        let allExpense = flattenTransactions(transactionStore.getAllTransactions().filter { $0.type == .expense })
```

and change:

```swift
            monthBuckets[key] = flattenTransactions(keyedExpense.filter { $0.key == key }.map(\.tx))
```

to:

```swift
            monthBuckets[key] = keyedExpense.filter { $0.key == key }.map(\.tx)
```

- [ ] **Step 5: Build and run all tests**

Run: `xcodebuild test -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:BROKETests 2>&1 | tail -40`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 6: Manual check**

In the simulator, add an expense dated Oct 1 2026 for 304, with sub-transactions Shopping 249 dated Sep 30 2026 and Food 55 with no date. (Once Task 5 is done this goes through the UI. Before that, inject a `transactions` JSON with `xcrun simctl spawn booted defaults write com.meow-jot-2 ...`; see the project memory note.) In Analytics:
- September expense total includes 249, and the Shopping category shows 249.
- October expense total includes 55 and not 249.

- [ ] **Step 7: Commit**

```bash
git add BROKE/Views/AnalyticsView.swift
git commit -m "feat: count sub-transactions in their own month in Analytics"
```

---

### Task 5: Date picker on each sub-transaction row

**Files:**
- Modify: `BROKE/Views/AddTransactionView.swift` (`DraftSubTransaction` ~line 42, sub row in `subTransactionsSection` ~line 129, `parseSubText()` ~line 256, edit-load ~line 291, `saveTransaction()` ~line 312)

**Interfaces:**
- Consumes: `SubTransaction.date` and `init(...date:)` (Task 1); `parseSubTransactionsText` returning `date: Date?` (Task 2)

- [ ] **Step 1: Add `date` to the draft**

```swift
    struct DraftSubTransaction: Identifiable {
        let id = UUID()
        var amount: String = ""
        var category: ExpenseCategory = .others
        var note: String = ""
        /// nil shows and saves as the parent's date.
        var date: Date? = nil
    }
```

- [ ] **Step 2: Put a date picker under the note field**

In `subTransactionsSection`, replace the note field:

```swift
                        // Note Field — flexible middle
                        TextField("Note...", text: $draft.note)
                            .textFieldStyle(.plain)
                            .foregroundColor(theme.textPrimary)
```

with:

```swift
                        // Note + date — flexible middle
                        VStack(alignment: .leading, spacing: 2) {
                            TextField("Note...", text: $draft.note)
                                .textFieldStyle(.plain)
                                .foregroundColor(theme.textPrimary)

                            DatePicker(
                                "",
                                selection: Binding(
                                    get: { draft.date ?? date },
                                    set: { draft.date = $0 }
                                ),
                                displayedComponents: .date
                            )
                            .labelsHidden()
                            .datePickerStyle(.compact)
                            .scaleEffect(0.85, anchor: .leading)
                            .opacity(draft.date == nil ? 0.5 : 1)
                        }
```

(`date` here is the view's parent `@State private var date`. When the draft has no date, the picker is drawn at half opacity to show it's inheriting the parent's date.)

- [ ] **Step 3: Copy pasted dates into drafts**

In `parseSubText()`, change:

```swift
                        return DraftSubTransaction(amount: amtStr, category: $0.category, note: $0.note)
```

to:

```swift
                        return DraftSubTransaction(amount: amtStr, category: $0.category, note: $0.note, date: $0.date)
```

- [ ] **Step 4: Load and save the date**

In the edit-load code, change:

```swift
            draftSubTransactions = subs.map { DraftSubTransaction(amount: String($0.amount), category: $0.categoryId, note: $0.note) }
```

to:

```swift
            draftSubTransactions = subs.map { DraftSubTransaction(amount: String($0.amount), category: $0.categoryId, note: $0.note, date: $0.date) }
```

In `saveTransaction()`, change:

```swift
                 return SubTransaction(amount: val, categoryId: draft.category, note: draft.note)
```

to:

```swift
                 return SubTransaction(amount: val, categoryId: draft.category, note: draft.note, date: draft.date)
```

- [ ] **Step 5: Build and run all tests**

Run: `xcodebuild test -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:BROKETests 2>&1 | tail -40`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 6: Manual check**

In the simulator: open Add Transaction, tap the text-import button, paste the 4-line example from the spec, and parse.
- There are 4 rows, and their pickers show Sep 30 / Oct 1 / Oct 1 / Oct 1 at full opacity.
- A row added by hand shows the parent's date at half opacity.
- Save, reopen to edit: the dates are still there.
- Run the Task 4 Analytics check through this transaction.

- [ ] **Step 7: Commit**

```bash
git add BROKE/Views/AddTransactionView.swift
git commit -m "feat: per-sub-transaction date picker and paste date wiring"
```
