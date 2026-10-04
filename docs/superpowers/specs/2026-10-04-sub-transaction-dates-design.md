# Sub-Transaction Dates — Design

## Goal

A sub-transaction can carry its own date. Analytics counts each sub-transaction in the month of its own date, and the Gemini paste parser reads a leading date column.

Motivating input (tab-separated, `d/M/yyyy` Gregorian):

```
30/9/2026	ฟุ่มเฟือย	spotify	249
1/10/2026	ฟุ่มเฟือย	jett fitness	1300
1/10/2026	อาหารทั่วไป	มัทฉะ	55
1/10/2026	อาหารทั่วไป	กะเพรา	34
```

If the parent transaction is dated Oct 1, the Spotify 249 counts in **September** in Analytics.

## Decisions

- `SubTransaction.date` is optional. `nil` means "same as parent". Existing saved data and old CSVs keep working unchanged.
- Dates are parsed locally, not by Gemini. Gemini only maps Thai category → `ExpenseCategory`.
- Pasting sub-transactions does not change the parent's date.
- The Home list is unchanged: the parent shows once, on its own date.
- The annual-expenses section (`annualTransactionsForYear`) is unchanged and keeps using parent transactions.

## Changes

### 1. Model — `BROKE/Models/Transaction.swift`

- Add `var date: Date? = nil` to `SubTransaction`.
- Add `date: Date? = nil` to its `init`, add `date` to `CodingKeys`, and decode it with `decodeIfPresent`.

### 2. Analytics — `BROKE/Views/AnalyticsView.swift`

- `flattenTransactions`: set `newT.date = sub.date ?? t.date`.
- `getTransactions(for:)`: flatten **all** transactions first, then filter to the month. Today it filters first, which would keep a Sep 30 sub-transaction inside an October parent.
- `ExpenseTrendChart` gets `flattenTransactions(transactionStore.getAllTransactions())` instead of the raw list.
- `CategoryPerformanceList.rows`: flatten `allExpense` before computing the month keys, then bucket. The per-bucket `flattenTransactions` call goes away.

### 3. Gemini paste — `BROKE/Services/SlipExtractionService.swift`

- Pull the line pre-parse out of `parseSubTransactionsText` into a pure function, testable without Gemini:

  ```swift
  struct SubTransactionLine { let index: Int; let date: Date?; let thaiCategory: String; let place: String; let amount: Double }
  static func parseSubTransactionLines(_ text: String) -> [SubTransactionLine]
  ```

  - Split each line on `\t`. If `parts[0]` parses as `d/M/yyyy`, it is the date and the remaining parts are `category, place…, amount`. Otherwise the line is the legacy `category, place…, amount` with `date = nil`.
  - Use a `d/M/yyyy` formatter with a Gregorian calendar and `en_US_POSIX` locale. If the year is above 2400, re-parse with the Buddhist calendar (same rule as `CSVImportService.parseBrokeDate`).
  - Skip lines with fewer than 3 non-date columns or a non-numeric amount, as the current code does.
- Prompt: each element returns `{"index": <n>, "category": "<key>", "amount": <number>, "note": "<place>"}`. Results are joined back to lines **by `index`**, so a dropped element cannot shift dates onto the wrong item.
- Return type gains the date: `[(category: ExpenseCategory, amount: Double, note: String, date: Date?)]`.

### 4. Add/Edit screen — `BROKE/Views/AddTransactionView.swift`

- `DraftSubTransaction` gains `var date: Date? = nil`.
- Each sub row shows a compact date-only `DatePicker` under the note field. While `draft.date == nil` it displays the parent `date` in `theme.textSecondary`. Picking a date sets `draft.date`.
- `parseSubText()` copies the parsed date into each draft.
- Editing an existing transaction loads `sub.date` into the draft. Saving writes `draft.date` into `SubTransaction`.

### 5. CSV — `CSVExportService.swift` / `CSVImportService.swift`

- Export each sub as `Category|Amount|Note|yyyy-MM-dd` when it has a date, and `Category|Amount|Note` when it doesn't. Write the date with the same Gregorian / `en_US_POSIX` settings as the main Date column.
- Import: split with `maxSplits: 3`. A 4th part is parsed as `yyyy-MM-dd`, using the Buddhist re-parse rule for years above 2400. The 3-part form still imports, with `date = nil`.

## Testing (`BROKETests`)

- `parseSubTransactionLines` on the 4-line example: 4 lines, first date 2026-09-30, the rest 2026-10-01, amounts 249/1300/55/34, places as written.
- `parseSubTransactionLines` on a legacy 3-column line: `date == nil`.
- CSV export of a sub with a date gives `Food|150.00|Noodles|2026-09-30`, and a sub without one keeps the 3-part form.
- CSV round trip keeps the sub date; old 3-part cells still import.
- Model decode: JSON without `date` decodes with `date == nil`.

`flattenTransactions` is `fileprivate` in a view file, so the Analytics month change is verified manually: an Oct 1 parent with a Sep 30 sub shows the sub's amount in September and not in October.

## Out of scope

- Changing the parent's date from the sub dates.
- Showing sub dates in `TransactionRow` or the Home list.
- Annual-expense spreading per sub-transaction.
