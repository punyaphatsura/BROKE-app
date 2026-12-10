# Gemini Credit Estimate Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show an estimate of the remaining Gemini prepaid credit and the date it will run out, and warn once when the estimate drops below 20฿.

**Architecture:** A UserDefaults-backed `GeminiCreditStore` holds the owner's top-ups and the app's own counted Gemini calls. It works like the other stores, and it has a `shared` instance because the services that make Gemini calls are not views. The services record successful calls and depleted errors. Settings shows the estimate, and a root-level alert shows the low-credit warning.

**Tech Stack:** SwiftUI, iOS 18.4, Swift Testing, UserDefaults JSON, FirebaseAILogic (call sites only).

**Spec:** `docs/superpowers/specs/2026-12-10-gemini-credit-estimate-design.md`

## Global Constraints

- The app cannot read the real balance: no network or API calls for it, and no per-token prices. Every figure is an estimate built from the owner's top-ups and the app's own successful calls.
- The UI always says "ประมาณ". The section title is `เครดิต Gemini (ประมาณ)`.
- Warning threshold: `< 20฿`. Alert text: `เครดิต Gemini เหลือประมาณ X฿ · เติมที่ AI Studio (ai.studio/projects)`. The alert is one-time and re-arms after the next top-up. No push notifications.
- Only successful calls are counted: 401 and 429 failures are not billed. A depleted-credits error sets the estimate to 0฿.
- A top-up adds to the current estimate. It does not reset it.
- Run-out date: average daily spend since the latest top-up. With less than 7 days of data, or no spend, show `ยังประเมินวันหมดไม่ได้`. The date is formatted in Thai with the Buddhist year (`หมดราว มี.ค. 2570`).
- Default cost per call kind: promo fetch (one card, 2 Gemini calls) **1.0฿**, slip or text parse **0.2฿**. Both are editable in Settings and must be > 0. The 1.0฿ is a placeholder: the controller replaces it with the owner's measured AI Studio value when known.
- Never commit `BROKE/Info.plist` (it has the owner's uncommitted change). `git add` named files only. End commit messages with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Test command: `xcodebuild test -scheme BROKE -destination 'id=0DF88BAC-1BA8-4101-9249-78C12E8DF9BF' -only-testing:BROKETests`.

## Review Focus

1. Calls made before any top-up is recorded produce no estimate, no warning and no crash. The UI shows `ยังไม่ได้บันทึกการเติมเงิน`. Test in Task 1.
2. Spending past the estimate: remaining is clamped at 0 for display, and the warning fires once. Test in Task 1.
3. A top-up while low re-arms the warning and adds to the remaining balance, and the warning does not fire again until the balance crosses below 20฿ again. Test in Task 1.
4. A device set to the Buddhist calendar or another time zone: the day count uses Gregorian days, and the year label is Buddhist. Test in Task 1 (formatter).
5. Batch scans count 2 calls concurrently. Counting must not lose updates, so the store is `@MainActor` and call sites hop to main. Reviewed in Task 2.

---

### Task 1: `GeminiCreditStore`

**Files:**
- Create: `BROKE/Models/GeminiCreditStore.swift`
- Test: `BROKETests/GeminiCreditStoreTests.swift`

**Interfaces:**
- Produces:
  - `enum GeminiCallKind: String, Codable { case promoFetch, slipParse }`
  - `@MainActor final class GeminiCreditStore: ObservableObject`, with:
    - `static let shared`
    - `init(defaults: UserDefaults = .standard)`
  - Published state:
    - `remainingTHB: Double?` (nil until the first top-up)
    - `costPerPromoFetchTHB: Double` (default 1.0)
    - `costPerSlipParseTHB: Double` (default 0.2)
    - `lowWarningPending: Bool`
  - Methods:
    - `recordTopUp(amountTHB: Double, date: Date)`
    - `recordCall(_ kind: GeminiCallKind, at date: Date = .now)`
    - `markDepleted()`
    - `acknowledgeLowWarning()`
    - `setCost(_ kind: GeminiCallKind, thb: Double) throws` (throws for ≤ 0)
    - `projectedRunOutDate(now: Date = .now) -> Date?`
  - Static formatters:
    - `static func remainingText(_ remaining: Double?) -> String`, producing `"เหลือ ~138฿"` (rounded to a whole baht, clamped at 0) or `"ยังไม่ได้บันทึกการเติมเงิน"`
    - `static func runOutText(_ date: Date?) -> String`, producing `"หมดราว มี.ค. 2570"` or `"ยังประเมินวันหมดไม่ได้"`
  - Constant: `static let lowThresholdTHB = 20.0`.
- Persistence: one JSON-encoded value per key, in the same style as `CardStore`. Keys:
  - `geminiCreditRemaining`
  - `geminiCreditLastTopUp` (date)
  - `geminiCreditSpends` (`[date, amount]` since the latest top-up, pruned on each top-up)
  - `geminiCreditCosts`
  - `geminiCreditWarnArmed`

- [ ] **Step 1: Write the failing tests** in `GeminiCreditStoreTests`. Use a fresh `UserDefaults(suiteName:)` per test.
  - `noTopUp_recordCallIsNoOp`: `recordCall(.slipParse)` → `remainingTHB == nil`, `lowWarningPending == false`, and `remainingText(nil) == "ยังไม่ได้บันทึกการเติมเงิน"`.
  - `topUpThenCalls_subtractCosts`: top up 150, call `.promoFetch` once and `.slipParse` once → `remainingTHB == 148.8`.
  - `topUpAdds_doesNotReset`: top up 150, spend 10, top up 50 → `190`.
  - `crossingBelow20_setsWarningOnce`: top up 20.5, then call `.promoFetch` → pending is true. After `acknowledgeLowWarning()`, call `.slipParse` → pending stays false.
  - `topUpRearmsWarning`: after the warning has fired and been acknowledged, top up 100 (→ about 119), then spend down below 20 → pending is true again.
  - `overspend_clampsDisplayAtZero`: top up 1, call `.promoFetch` twice → `remainingText(store.remainingTHB) == "เหลือ ~0฿"`.
  - `markDepleted_setsZero`: top up 150, `markDepleted()` → `remainingTHB == 0`.
  - `runOut_nilUnder7Days` and `runOut_nilWithNoSpend`.
  - `runOut_projectsFromDailyAverage`: top up 100 on day 0, spends of 10 in total by day 10 (1฿/day) → run-out date = top-up date + 100 days. Pass `now` explicitly.
  - `runOutText_buddhistYearThai`: a date in March 2027 → `"หมดราว มี.ค. 2570"`. Also run the test with `TimeZone(identifier: "Asia/Bangkok")` and assert the output is the same.
  - `setCost_rejectsNonPositive`: `0` throws and `-1` throws. `0.5` sets the cost and persists it across a new store on the same defaults.
  - `persistsAcrossInstances`: top up, call, recreate the store → same `remainingTHB`.
- [ ] **Step 2: Run and confirm RED.** Run the test command with `-only-testing:BROKETests/GeminiCreditStoreTests`. Expected: compile failure, because `GeminiCreditStore` is not defined.
- [ ] **Step 3: Implement** `GeminiCreditStore`.
  - Warning logic: when `recordCall` moves `remainingTHB` from ≥ 20 to < 20 while armed, set `lowWarningPending = true` and disarm. `recordTopUp` re-arms.
  - Run-out date: `lastTopUp + remainingAtNow / dailyAverage` days, where `dailyAverage = spendSinceTopUp / daysSinceTopUp`. Return nil when `daysSinceTopUp < 7` or `spendSinceTopUp == 0`.
  - Formatter: locale `th_TH`, calendar `.buddhist`, format `"MMM yyyy"`, prefixed with `"หมดราว "`.
- [ ] **Step 4: Run and confirm GREEN**, then run the full suite. Expected: all tests pass.
- [ ] **Step 5: Commit.** `git commit -m "feat(credit): Gemini credit estimate store"`

### Task 2: Count calls and depleted errors

**Files:**
- Modify: `BROKE/Services/SlipExtractionService.swift`:
  - the single-slip Gemini success path after `model.generateContent(prompt, resizedImage)` (~line 133)
  - its catch (~line 150)
  - the `parseSubTransactionsText` success and catch paths (~lines 542-560)
- Modify: `BROKE/Services/CardPromoService.swift`, in `fetch`:
  - after the search call returns successfully: record one `.promoFetch` per card, even if the grounding guard or the conversion then fails, because the search call was billed
  - in the catch
- Modify: `BROKE/BROKEApp.swift`: add `@StateObject var geminiCredit = GeminiCreditStore.shared` plus `.environmentObject(geminiCredit)`.
- Test: `BROKETests/GeminiErrorMessageTests.swift` (extend)

**Interfaces:**
- Consumes (from Task 1):
  - `GeminiCreditStore.shared.recordCall(_:)`
  - `GeminiCreditStore.shared.markDepleted()`
- Consumes (existing):
  - `SlipExtractionService.isCreditsDepleted(_:)`
  - `rawGeminiMessage(_:)`
- Produces: `static func noteGeminiFailure(_ error: Error)` on `SlipExtractionService`. If the raw message is depleted, it calls `markDepleted()` on the main actor. Every Gemini catch path calls it.

- [ ] **Step 1: Write the failing test.** `noteGeminiFailure_depletedMarksZero` and `noteGeminiFailure_otherErrorLeavesEstimate`.
  - Use a store injected through a test seam: `noteGeminiFailure(_:store:)` with a default of `.shared`.
  - Await a main-actor hop, then assert.
- [ ] **Step 2: Run and confirm RED.** Expected: compile failure.
- [ ] **Step 3: Implement the seam and the hooks.**
  - Each success hook is one line: `Task { @MainActor in GeminiCreditStore.shared.recordCall(.slipParse) }`. Use `.promoFetch` in `CardPromoService`.
  - QR-only slips (no Gemini call) must not count. Check which branch at ~line 81 is QR versus Gemini and hook only the Gemini branch.
- [ ] **Step 4: Run the tests and confirm GREEN**, then run the full suite.
- [ ] **Step 5: Commit.** `git commit -m "feat(credit): count Gemini calls, zero estimate on depleted credits"`

### Task 3: Settings section and low-credit alert

**Files:**
- Create: `BROKE/Views/GeminiCreditSettingsView.swift`. It holds the top-up sheet (amount, date picker, save) and the cost editors (two decimal fields, with an inline error when ≤ 0).
- Modify: `BROKE/Views/SettingsView.swift`. Add a new `creditSection` after `cardsSection`, using the existing row helper:
  - title `เครดิต Gemini (ประมาณ)`
  - the line `remainingText · runOutText`, in the theme's warning color while the remaining balance is below 20
  - a row `บันทึกการเติมเงิน` that opens the sheet
  - a row `ค่าใช้จ่ายต่อครั้ง` that opens the cost editors
- Modify: `BROKE/ContentView.swift`. Add a root `.alert` bound to `geminiCredit.lowWarningPending`:
  - title `เครดิต Gemini ใกล้หมด`
  - message `เครดิต Gemini เหลือประมาณ X฿ · เติมที่ AI Studio (ai.studio/projects)`, where X is the remaining balance rounded and clamped at 0
  - OK calls `acknowledgeLowWarning()`

**Interfaces:**
- Consumes (from Task 1):
  - `GeminiCreditStore`, via `@EnvironmentObject`
  - the formatters `remainingText` and `runOutText`
  - `recordTopUp`, `setCost`, `acknowledgeLowWarning`
  - `lowThresholdTHB`

- [ ] **Step 1: Implement** the view, the section and the alert. Match the existing Settings styling and match the sheet pattern of `cardsSection` (Settings has no NavigationStack).
- [ ] **Step 2: Build and run the tests.** Expected: `BUILD SUCCEEDED` and all tests pass.
- [ ] **Step 3: Commit.** `git commit -m "feat(credit): Settings estimate, top-up entry, low-credit alert"`
- [ ] **Step 4: Visual check.** The controller runs this with the throwaway XCUITest pattern: launch with `-parallel-testing-enabled NO`, dismiss the Photos alert through the springboard, and take screenshots. Screenshot Settings with no top-up, then with a top-up recorded.
