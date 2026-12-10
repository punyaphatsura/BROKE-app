# Card Picker Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** BROKE shows, each month, which credit card to use per spend category, with promos fetched by Gemini + Google Search and approved by the owner, and caps tracked from pasted card sub-transactions.

**Architecture:** A new `CardStore` (UserDefaults JSON, like `TransactionStore`) holds cards, reward rules and cap groups. Pure static functions in `CardRewards` compute cap usage from sub-transactions and rank cards. The AI never does arithmetic. `CardPromoService` makes one grounded Gemini call per card, producing pending rules that the owner approves on a review screen. Sub-transactions gain an optional `cardId` and `spendCategory`, filled by the existing paste flow.

**Tech Stack:** Swift 5.9, SwiftUI, Swift Testing (`import Testing`, `@Test`, `#expect`), FirebaseAILogic (Gemini, `.googleSearch()` tool), WebKit (`WKWebView` for Search suggestions), `xcodebuild`.

**Spec:** `docs/superpowers/specs/2026-12-10-card-picker-design.md`

## Global Constraints

- iOS 18.4, SwiftUI, MVVM. New persisted state is JSON in `UserDefaults` under keys `creditCards`, `cardRules`, `cardCapGroups`, `cardPromoLastRefreshMonth`. Never touch the `"transactions"` key except through `TransactionStore`.
- The card fields on a sub-transaction are metadata only. No total (Home, Insights, CSV amounts) may change.
- `cardId` and `spendCategory` on `SubTransaction` are optional and decode with `decodeIfPresent`. Old data and old CSVs must still load.
- The existing paste format `[d/M/yyyy\t]category\tplace…\tamount` and all existing tests in `SubTransactionDateTests` and `CSVServiceTests` keep passing.
- Only `status == .approved` rules affect ranking or usage. `.info` rules are never ranked.
- Cap left is always shown as "เหลือไม่เกิน X฿" with "นับถึง d/M", never as an exact figure.
- Card `name` is the full product name. Shortened display keeps the product part ("KTC Digital Platinum", never "KTC"). An alias belongs to at most one card.
- `.ktb` (Krungthai Bank) must never be used for KTC cards.
- Grounded results must show sources (`groundingChunks[].web.title/uri`) and Search suggestions (`searchEntryPoint.renderedContent` in a `WKWebView`).
- Model: `gemini-2.5-flash` via `FirebaseAI.firebaseAI(backend: .googleAI())`.
- Promo fetch starts only from a user tap, never automatically.
- Work on branch `feat/card-picker`. `AddTransactionView.swift`, `Components.swift` and `Info.plist` have uncommitted owner changes at plan time. Ask the owner how to handle them before branching.
- Test command (all unit tests): `xcodebuild test -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:BROKETests 2>&1 | tail -40`
- Build command: `xcodebuild build -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17' 2>&1 | tail -20`
- The Xcode project uses synchronized folders. A new `.swift` file under `BROKE/` or `BROKETests/` is picked up without editing `project.pbxproj`.

## Review Focus

1. **Raw sheet rows with the `โอนยัง` column, including blank rows** (`\t\t\t\t\tFALSE`): real rows parse with the card label, and blank rows are skipped without error. → Task 3 tests `sheetRow_withCardAndFlag_parses` and `blankSheetRow_isSkipped`.
2. **A card label no card knows** (e.g. `Premier`): the line is kept with `cardId == nil`, and the label is reported to the owner. → Task 4 test `resolveCards_unknownLabel_keepsLineAndReports`.
3. **Sub-transaction without its own date**: it counts in the cap period of its parent transaction's date. → Task 6 test `spends_subWithoutDate_usesParentDate`.
4. **Statement-cycle boundaries**: with `statementDay = 25`, a spend on the 24th belongs to the previous cycle and one on the 25th to the current. → Task 6 test `capPeriod_statementDay_boundaries`.
5. **One spend that overruns the remaining cap**: earned is clamped at the cap, and the card falls back to its base rate. It never shows a negative "เหลือไม่เกิน". → Task 6 test `usage_spendOverrunsCap_clampsAtCap` and Task 7 test `rank_capExhausted_fallsBackToBase`.

---

### Task 1: Grounding smoke check (gate)

Spec: the first step is one grounded call on the free tier. This is throwaway work, and nothing from it is committed.

**Files:**
- Create (temporary): `BROKETests/GroundingSmokeTests.swift`

- [ ] **Step 1: Write a temporary test.** `@Test func groundedCall_returnsMetadata() async throws` builds `FirebaseAI.firebaseAI(backend: .googleAI()).generativeModel(modelName: "gemini-2.5-flash", tools: [.googleSearch()])`, asks "โปรบัตรเครดิต UOB One เดือนนี้", and prints `response.text`, `groundingMetadata?.groundingChunks.count` and whether `searchEntryPoint?.renderedContent` is non-nil. It also tries the same call with a `generationConfig` carrying `responseMIMEType: "application/json"` + a `responseSchema`, and prints whether that errors.
- [ ] **Step 2: Run it.** `xcodebuild test … -only-testing:BROKETests/GroundingSmokeTests 2>&1 | grep -E "groundingChunks|renderedContent|error|Test" | tail -30`
  - Pass: text plus a chunk count > 0.
  - **If the error mentions billing, quota on the paid tier, or a 429 "requires billing": stop the plan and ask the owner to enable Blaze.**
  - A 401 means App Check: register the simulator debug token (see memory `firebase-ai-app-check`).
- [ ] **Step 3: Record the result.** Note whether `responseSchema` works together with `.googleSearch()`. Task 9 uses JSON-in-prompt if it doesn't. Add a one-line finding to Task 9's notes in this plan file.
- [ ] **Step 4: Delete `GroundingSmokeTests.swift`.** Save a memo per the owner's CLAUDE.md with the result.

### Task 2: Card domain types + `CardStore`

**Files:**
- Create: `BROKE/Models/CreditCard.swift` (`SpendCategory`, `CreditCard`, `CardRule`, `Reward`, `RuleKind`, `RuleStatus`, `CapGroup`)
- Create: `BROKE/Models/CardStore.swift`
- Modify: `BROKE/BROKEApp.swift` (add `@StateObject var cardStore = CardStore()` + `.environmentObject(cardStore)`)
- Test: `BROKETests/CardStoreTests.swift`

**Interfaces:**
- Produces:
  - `enum SpendCategory: String, Codable, CaseIterable, Identifiable { case dining, grocery, online, fuel, travel, transport, entertainment, departmentStore, overseas, other }` with `var thaiName: String`, `var icon: String` (SF Symbol), and `static func defaultFor(_ c: ExpenseCategory) -> SpendCategory`. The map: food→dining, transport→transport, travel→travel, accommodation→travel, shopping→online, entertainment→entertainment, subscription→online, everything else→other.
  - `struct CreditCard: Identifiable, Codable, Equatable { var id: UUID; var name: String; var bank: Bank?; var searchName: String; var sheetAliases: [String]; var statementDay: Int?; var pointValueTHB: Double?; var isActive: Bool }` with `func matches(label: String) -> Bool` and `var shortName: String`.
  - `enum Reward: Codable, Equatable { case cashbackPercent(Double), pointsPerTHB(Double) }`
  - `enum RuleKind: String, Codable { case base, promo, info }`, `enum RuleStatus: String, Codable { case pendingReview, approved }`
  - `struct CardRule: Identifiable, Codable, Equatable { var id: UUID; var cardId: UUID; var kind: RuleKind; var spendCategory: SpendCategory; var merchants: [String]; var reward: Reward?; var stacksOnBase: Bool; var minSpendPerTxn: Double?; var capGroupId: String?; var validFrom: Date?; var validTo: Date?; var requiresRegistration: Bool; var note: String; var sourceURL: String?; var status: RuleStatus }`
  - `struct CapGroup: Identifiable, Codable, Equatable { var id: String; var cardId: UUID; var rewardCapTHB: Double }`
  - `final class CardStore: ObservableObject` with `@Published var cards: [CreditCard]`, `rules: [CardRule]`, `capGroups: [CapGroup]`, `lastPromoRefreshMonth: String?` (format `"yyyy-MM"`). Also `init(defaults: UserDefaults = .standard)`, `func save()`, `func card(forLabel: String) -> CreditCard?` (active cards only), `func updateCard(_: CreditCard) throws` (throws `CardStoreError.duplicateAlias(String)`), `var approvedRules: [CardRule]`.

- [ ] **Step 1: Write failing tests** in `CardStoreTests.swift`, using `UserDefaults(suiteName: UUID().uuidString)!`:
  - `seed_createsSixCardsWithAliases`: the names are exactly `["UOB One Credit Card","UOB Preferred Platinum","CardX Up2Me","CardX JCB Platinum","KBank Titanium Mastercard","KTC Digital Platinum Mastercard"]`. The aliases of KTC are `["KTC"]`. KTC's `bank == nil`. There is no card containing "Premier".
  - `cardForLabel_matchesNameOrAlias_caseAndSpaceInsensitive`: `"kbank  titanium"` → KBank Titanium Mastercard, `"KTC Digital Platinum Mastercard"` → the KTC card, `"Premier"` → nil.
  - `updateCard_duplicateAlias_throws`: giving `"KTC"` to another card throws `.duplicateAlias("KTC")`.
  - `persistence_roundTrip`: save, then a new `CardStore(defaults:)` on the same suite has equal cards, rules and capGroups.
  - `shortName_keepsProduct`: KTC → `"KTC Digital Platinum"`, KBank → `"KBank Titanium"`.
- [ ] **Step 2: Run them.** Run the test command. Expected: compile failure (types missing).
- [ ] **Step 3: Implement the types and `CardStore`.** Seed the cards when `creditCards` is absent, using the spec's table (name, bank, aliases, searchName). Normalise labels by trimming, lowercasing, and collapsing whitespace runs to a single space. `shortName` drops a trailing `" Mastercard"`/`" Credit Card"`.
- [ ] **Step 4: Run tests.** Expected: all pass, including the existing ones.
- [ ] **Step 5: Commit.** `git commit -m "feat(cards): card, rule and cap-group models with CardStore"`

### Task 3: Paste parser reads the card column and drops `โอนยัง`

**Files:**
- Modify: `BROKE/Services/SlipExtractionService.swift` (`SubTransactionLine`, `parseSubTransactionLines`)
- Test: `BROKETests/SubTransactionDateTests.swift` (extend `SubTransactionLineParserTests`)

**Interfaces:**
- Produces: `SubTransactionLine` gains `let cardLabel: String?` (it is the last stored property, so existing memberwise calls must be updated).

- [ ] **Step 1: Write failing tests:**
  - `sheetRow_withCardAndFlag_parses`: `"Preferred\t1/5/2026\tอาหารทั่วไป\tเซเว่น\t15\tTRUE"` → 1 line. `cardLabel == "Preferred"`, date 2026-05-01, `thaiCategory == "อาหารทั่วไป"`, `place == "เซเว่น"`, `amount == 15`.
  - `sheetRow_falseFlag_parses`: same row ending `\tFALSE` → amount 15.
  - `blankSheetRow_isSkipped`: `"\t\t\t\t\tFALSE\nOne\t7/5/2026\tเดินทาง\tBts\t47\tTRUE"` → 1 line with `cardLabel == "One"` and `index == 2`.
  - `legacyRows_haveNilCardLabel`: the existing dated and undated examples give `cardLabel == nil`.
  - `cardRow_withThousandsComma`: `"One\t1/5/2026\tฟุ่มเฟือย\tfitness\t1,300\tTRUE"` → 1300.
- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement.** Before the date check, if the last part (case-insensitive) is `"true"` or `"false"`, remove it. Then, if `parts.count >= 2`, `parts[0]` is non-empty and not date-shaped, and `parts[1]` is date-shaped, pop `parts[0]` as `cardLabel`. Then run the existing logic unchanged.
- [ ] **Step 4: Run tests.** Expected: all pass, the old parser tests included.
- [ ] **Step 5: Commit.** `git commit -m "feat(paste): read card column and ignore sheet flag column"`

### Task 4: Card + reward category on sub-transactions, through paste and manual entry

**Files:**
- Modify: `BROKE/Models/Transaction.swift` (`SubTransaction`: properties, init, `CodingKeys`, `init(from:)`)
- Modify: `BROKE/Services/SlipExtractionService.swift` (`ParsedSubTransaction`, `joinGeminiResults`, `parseSubTransactionsText` prompt, `resolveCards`)
- Modify: `BROKE/Views/AddTransactionView.swift` (`DraftSubTransaction`, `parseSubText`, sub-row UI, save mapping)
- Test: `BROKETests/SubTransactionDateTests.swift`

**Interfaces:**
- Consumes: `CardStore.card(forLabel:)`, `SpendCategory`, `SubTransactionLine.cardLabel` (Tasks 2–3).
- Produces:
  - `SubTransaction` gains `var cardId: UUID? = nil`, `var spendCategory: SpendCategory? = nil` (init params with defaults, appended last).
  - `struct ParsedSubTransaction: Equatable { let category: ExpenseCategory; let amount: Double; let note: String; let date: Date?; let cardLabel: String?; let spendCategory: SpendCategory? }`. This replaces the tuple returned by `joinGeminiResults` and `parseSubTransactionsText`. Property names are unchanged, so the existing `.category` tests compile.
  - `static func resolveCards(_ items: [ParsedSubTransaction], using lookup: (String) -> UUID?) -> (cardIds: [UUID?], unknownLabels: [String])`. `unknownLabels` is de-duplicated, in first-seen order.

- [ ] **Step 1: Write failing tests:**
  - `decode_oldSubTransaction_hasNilCardFields`: the existing JSON without the new keys decodes with `cardId == nil` and `spendCategory == nil`.
  - `encodeDecode_keepsCardFields`: a round trip keeps `cardId` and `.fuel`.
  - `joinGeminiResults_passesSpendCategoryAndCardLabel`: line `"One\t7/5/2026\tเดินทาง\tเติมแก๊ส\t387"` + JSON `[{"index":1,"category":"transport","spend_category":"fuel","note":"เติมแก๊ส"}]` → `.transport`, `.fuel`, `cardLabel == "One"`.
  - `joinGeminiResults_unknownSpendCategory_isNil`: `"spend_category":"xyz"` → `spendCategory == nil`, and the item is still returned.
  - `resolveCards_unknownLabel_keepsLineAndReports`: labels `["One","Premier",nil,"Premier"]` with a lookup that knows only "One" → `cardIds == [id, nil, nil, nil]`, `unknownLabels == ["Premier"]`.
- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement the model, join and resolve functions.** In the prompt, add a line per item: `card="<label>"` when present. Add the instruction: `For items with a card, also give "spend_category": one of dining, grocery, online, fuel, travel, transport, entertainment, departmentStore, overseas, other (by place name: bts/mrt/taxi/grab→transport, เติมแก๊ส/น้ำมัน/ปตท→fuel, shopee/lazada/amz→online, เซเว่น/lotus/big c/makro/ข้าวสาร→grocery, restaurants and drinks→dining)`. Add `"spend_category"` to the element shape.
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Wire `AddTransactionView`:**
  - Add `@EnvironmentObject var cardStore: CardStore`.
  - `DraftSubTransaction` gains `cardId: UUID?` and `spendCategory: SpendCategory?`.
  - `parseSubText` calls `resolveCards(results) { cardStore.card(forLabel: $0)?.id }`, fills the drafts, and when `unknownLabels` is non-empty sets `subTextParseError = "ไม่รู้จักบัตร: " + labels.joined(", ")` as a warning (drafts are still applied).
  - Each sub row gets a compact card `Menu` ("ไม่ระบุบัตร" + active cards by `shortName`). When a card is set, show a `SpendCategory` menu pre-filled with `spendCategory ?? .defaultFor(category)`.
  - A new row added after a row with a card defaults to that card.
  - Save and populate both map the two fields.
- [ ] **Step 6: Build.** Run the build command, then the test command. Expected: `BUILD SUCCEEDED`, tests pass. Previews: add `.environmentObject(CardStore())` where `AddTransactionView` previews exist.
- [ ] **Step 7: Commit.** `git commit -m "feat(cards): card and reward category on sub-transactions via paste and manual entry"`

### Task 5: CSV round-trip of the card fields

**Files:**
- Modify: `BROKE/Services/CSVExportService.swift` (`encodeSubTransactions`, `exportCSV`/`generateCSV` signature)
- Modify: `BROKE/Services/CSVImportService.swift` (`parseSubTransactions`, `parseBrokeCSV`)
- Modify: `BROKE/ViewModels/SettingsViewModel.swift` (pass card name / lookup through)
- Test: `BROKETests/CSVServiceTests.swift`

**Interfaces:**
- Consumes: `CardStore.cards`, `CardStore.card(forLabel:)`.
- Produces: the sub-transaction cell format `Category|Amount|Note|date|reimb|reimbFlag|cardName|spendCategoryRaw`. The positional fields before the card are written empty when needed. Export takes `cardName: (UUID) -> String?`, and import takes `cardLookup: (String) -> UUID?`. Both default to `{ _ in nil }` so existing call sites and tests compile.

- [ ] **Step 1: Write failing tests:**
  - `subTransactionCard_roundTrips`: export a transaction with one sub carrying a card + `.fuel`, re-import with the matching lookup, and get the same `cardId` + `.fuel`.
  - `oldSubTransactionCell_importsWithNilCard`: `"Food|34.00|กะเพรา"` and `"Food|34.00|x|2026-10-01|claim|Yes"` import with `cardId == nil`, and the claim is still parsed.
  - `unknownCardName_importsNil`.
- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement.** Increase `maxSplits` to 7. Write the card and spend fields only when `cardId != nil`, padding the earlier fields with empty strings.
- [ ] **Step 4: Run tests.** Expected: PASS, including all old CSV tests.
- [ ] **Step 5: Commit.** `git commit -m "feat(csv): export and import sub-transaction card fields"`

### Task 6: Cap period, spend extraction and cap usage

**Files:**
- Create: `BROKE/Services/CardRewards.swift`
- Test: `BROKETests/CardRewardsTests.swift`

**Interfaces:**
- Consumes: Task 2 types, `Transaction`, `SubTransaction`.
- Produces (all `static` on `enum CardRewards`):
  - `struct CardSpendItem: Equatable { let cardId: UUID; let amount: Double; let spendCategory: SpendCategory; let merchant: String; let date: Date }`
  - `func spends(from transactions: [Transaction]) -> [CardSpendItem]`: sub-transactions with a `cardId`. The date is `sub.date ?? parent.date`, the category is `sub.spendCategory ?? .defaultFor(sub.categoryId)`, and the merchant is `sub.note`.
  - `func capPeriod(for card: CreditCard, containing date: Date, calendar: Calendar = .current) -> DateInterval`
  - `func isValid(_ rule: CardRule, on date: Date) -> Bool` (inclusive of the `validTo` day)
  - `func ratePercent(_ rule: CardRule, card: CreditCard) -> Double?`: cashback % or `pointsPerTHB × pointValueTHB × 100`. `nil` if the reward is nil, or the reward is points with no point value.
  - `func applicableRules(for spend: CardSpendItem, card: CreditCard, rules: [CardRule], exhausted: Set<String>) -> [CardRule]`: the rules that pay out on this spend (best rule + base if it stacks), or `[]`.
  - `struct CapUsage: Equatable { var earned: [String: Double]; var asOf: Date? }`
  - `func usage(cards: [CreditCard], rules: [CardRule], capGroups: [CapGroup], spends: [CardSpendItem], now: Date, calendar: Calendar = .current) -> CapUsage`

Rule selection (`applicableRules`), the algorithm the tests pin:
1. Candidates are rules with `status == .approved`, `kind != .info`, `reward != nil`, a matching `cardId`, `isValid` on `spend.date`, `minSpendPerTxn ?? 0 <= spend.amount`, and `capGroupId` not in `exhausted`. A rule must also match the spend: if `merchants` is non-empty, `spend.merchant` must contain one of them (case-insensitive); otherwise `spendCategory == spend.spendCategory`.
2. `base` = the best-rate `.base` candidate for the category, or else the best-rate `.base` candidate with `spendCategory == .other`.
3. The value of a non-base candidate is its rate + (`stacksOnBase` ? base rate : 0). The value of `base` is its rate.
4. Pick the highest value. Return `[pick, base]` if the pick stacks, else `[pick]`.

Usage: for each active card, take spends inside `capPeriod(card, containing: now)` in ascending date order. For each one, take `applicableRules` with the current exhausted set, and add `min(amount × rate/100, cap − earned)` to each rule's group. When a group reaches its cap, mark it exhausted. `asOf` is the max date over **all** spend items with any card (not only in-period ones).

- [ ] **Step 1: Write failing tests** (Gregorian calendar, `TimeZone(identifier: "Asia/Bangkok")`):
  - `spends_subWithoutDate_usesParentDate`: parent 2026-12-03, sub with nil date → item date 2026-12-03. Subs without a card are excluded.
  - `spends_noSpendCategory_usesDefaultMap`: `.food` → `.dining`.
  - `capPeriod_calendarMonth`: `statementDay == nil`, date 2026-12-10 → Dec 1 to Jan 1.
  - `capPeriod_statementDay_boundaries`: day 25. 2026-12-24 → Nov 25 to Dec 25. 2026-12-25 → Dec 25 to Jan 25.
  - `isValid_inclusiveEndDay`.
  - `applicable_stackingPromo_returnsPromoAndBase`: dining base 1% + dining promo 5% stacking → `[promo, base]`.
  - `applicable_merchantPromo_onlyForThatMerchant`: a Shopee 10% rule applies to merchant "shopee 11.11" and not to "lazada".
  - `applicable_minSpend_excludesSmallSpend`.
  - `usage_sumsRewardInGroup`: 2 spends of 100฿ at 5% in group "g" with cap 300 → earned["g"] == 10.
  - `usage_spendOverrunsCap_clampsAtCap`: cap 10, spends 100฿ and 300฿ at 5% → earned 10, and the second spend falls to the base rule (its group, if any, gets the base reward).
  - `usage_ignoresPendingRulesAndOtherPeriods`.
  - `usage_asOf_isLatestCardSpendDate`.
- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement** `CardRewards` as specified.
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Commit.** `git commit -m "feat(cards): cap periods, spend extraction and cap usage"`

### Task 7: Ranking

**Files:**
- Modify: `BROKE/Services/CardRewards.swift`
- Test: `BROKETests/CardRewardsTests.swift`

**Interfaces:**
- Consumes: Task 6.
- Produces:
  - `struct CardOption: Equatable { let card: CreditCard; let rule: CardRule; let ratePercent: Double; let capLeftTHB: Double? }`: `ratePercent` already includes the stacked base. `capLeftTHB` is the smallest remaining amount over the rule's group (and the base's group when stacked), never below 0, and `nil` when uncapped.
  - `struct CategoryRecommendation: Identifiable, Equatable { let id: String; let spendCategory: SpendCategory; let merchants: [String]; let options: [CardOption]; let lowerTier: CardOption?; let minSpendForTop: Double? }`
  - `func rank(cards: [CreditCard], rules: [CardRule], capGroups: [CapGroup], usage: CapUsage, date: Date) -> [CategoryRecommendation]`: one entry per `SpendCategory` that has at least one option, plus one per distinct merchant-promo rule, sorted by best `ratePercent` descending.
  - `func infoRules(_ rules: [CardRule], date: Date) -> [CardRule]`: approved, `.info`, valid.

Per category, each active card contributes its best option, chosen with `applicableRules` on a probe spend (`amount: .greatestFiniteMagnitude`, today, the category, `exhausted` = groups with `earned >= cap`). Options are sorted by `ratePercent` desc, with `capLeftTHB` desc (`nil` = ∞) breaking ties. If the top option's rule has `minSpendPerTxn`, `lowerTier` is the best option from a probe with `amount: 0`, and `minSpendForTop` is that minimum.

- [ ] **Step 1: Write failing tests:**
  - `rank_picksHighestRate`
  - `rank_pointsVsCashback`: 2 pts/THB at 0.02฿/pt = 4% beats 3% cashback.
  - `rank_pointsWithoutPointValue_isSkipped`
  - `rank_capExhausted_fallsBackToBase`: the promo group is used up, so the option uses the base rule and its rate.
  - `rank_tieBrokenByCapLeft`
  - `rank_minSpendTier`: a 1,000฿ min promo at 5% vs a 2% base on another card → top 5%, `lowerTier` 2%, `minSpendForTop == 1000`.
  - `rank_expiredPromoIgnored`
  - `rank_merchantPromoGetsOwnRow`
  - `rank_capLeftNeverNegative`
  - `infoRules_returnedSeparately_notRanked`
- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Commit.** `git commit -m "feat(cards): deterministic card ranking"`

### Task 8: Merging a review into the store

**Files:**
- Modify: `BROKE/Models/CardStore.swift`
- Test: `BROKETests/CardStoreTests.swift`

**Interfaces:**
- Produces:
  - `struct PromoFetch: Equatable { let cardId: UUID; var rules: [CardRule]; var capGroups: [CapGroup]; var statementDay: Int?; var pointValueTHB: Double?; var sources: [PromoSource]; var searchSuggestionsHTML: String? }`, `struct PromoSource: Equatable, Codable { let title: String; let uri: String }`
  - `func isDuplicateOfApproved(_ rule: CardRule) -> Bool`: same card, same kind, same category, same merchants set (case-insensitive), same `validTo` day.
  - `func applyReview(_ fetch: PromoFetch, approvedIds: Set<UUID>, applyCardFields: Bool, now: Date)`
  - `func markRefreshed(month: String)`

`applyReview`, for that card only:
- Remove the card's promo/info rules whose `validTo` is before `now`'s day.
- Add the fetched rules in `approvedIds` (status → `.approved`) that aren't duplicates. Keep the rest of the fetched rules as `.pendingReview`.
- If any approved fetched rule is `.base`, remove the card's previous approved `.base` rules first.
- Upsert the `capGroups` referenced by the added rules.
- If `applyCardFields`, set `statementDay` / `pointValueTHB` on the card from the fetch.
- Save.

- [ ] **Step 1: Write failing tests:**
  - `applyReview_onlyTouchesThatCard`
  - `applyReview_dropsExpiredPromos_keepsValidOnes`
  - `applyReview_duplicateOfApproved_notAddedTwice`
  - `applyReview_newBaseReplacesOldBase_onlyWhenBaseApproved`
  - `applyReview_unapprovedStayPending_andAreNotRanked`: `approvedRules` excludes them.
  - `applyReview_upsertsCapGroups`
- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Commit.** `git commit -m "feat(cards): apply reviewed promo fetch per card"`

### Task 9: `CardPromoService`, the grounded fetch and parse

**Task 1 finding (2026-12-10):** a grounded gemini-2.5-flash call on the paid tier (AI Studio Prepay) returns 3 sources plus `searchEntryPoint.renderedContent`. `responseSchema` + `.googleSearch()` does not error, but it returns no grounding metadata, so use JSON-in-prompt (as implemented). The free tier returns 429 for grounding.

**Files:**
- Create: `BROKE/Services/CardPromoService.swift`
- Test: `BROKETests/CardPromoServiceTests.swift`

**Interfaces:**
- Consumes: Task 2 types, `PromoFetch`, `PromoSource` (Task 8), `SlipExtractionService.geminiErrorMessage`.
- Produces:
  - `final class CardPromoService { func fetch(card: CreditCard, includeBase: Bool, month: Date) async throws -> PromoFetch }`
  - `static func parse(_ text: String, cardId: UUID) throws -> PromoFetch`. This builds rules with fresh UUIDs and `status = .pendingReview`, and leaves `sources` and the HTML empty, because `fetch` fills them from `groundingMetadata`.
  - `static func validationIssue(_ rule: CardRule) -> String?`: returns `"ต้องแก้ไข: …"` when a non-info rule has no reward. Unknown categories are mapped to `.other` with the issue "หมวดไม่รู้จัก".

JSON contract asked of Gemini (in the prompt if `responseSchema` failed in Task 1, or as the schema if it worked):
`{"statement_day": int|null, "point_value_thb": number|null, "rules": [{"kind":"base|promo|info","spend_category":"<SpendCategory raw>","merchants":[string],"reward_type":"cashback_percent|points_per_thb|null","reward_value":number|null,"stacks_on_base":bool,"min_spend_per_txn":number|null,"cap_group":string|null,"cap_thb":number|null,"valid_from":"yyyy-MM-dd"|null,"valid_to":"yyyy-MM-dd"|null,"requires_registration":bool,"note_th":string,"source_url":string|null}]}`.
`cap_group` strings are prefixed with the card's UUID when parsed, so groups never collide across cards. `cap_thb` creates or updates the `CapGroup`.

The prompt is in Thai/English and covers:
- the card's `searchName`
- the target month (`MMMM yyyy`)
- "promos valid during this month in Thailand"
- "if a promo is not a per-transaction % or points rate (monthly spend thresholds, fixed-amount rewards, tiers on monthly total, caps in points), return it as kind info with a clear note_th"
- `includeBase` → "also return the card's standing base earn rates as kind base, its point value in THB, and statement_day if rewards are capped per statement cycle"
- "return ONLY the JSON"

- [ ] **Step 1: Write failing tests** with fixture strings:
  - `parse_cashbackPromoWithCap`: creates the rule + a `CapGroup` with the card-prefixed id, `rewardCapTHB` 300, `.pendingReview`.
  - `parse_stripsMarkdownFences`
  - `parse_infoRule_hasNilReward_noIssue`
  - `parse_promoWithoutReward_flagsIssue`
  - `parse_unknownCategory_mapsToOther_withIssue`
  - `parse_datesAndStatementDay`
  - `parse_invalidJSON_throws`
- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement `parse` and `validationIssue`.** Then implement `fetch`: build the model with `tools: [.googleSearch()]`, call `generateContent`, `parse(response.text)`, then fill `sources` from `candidates.first?.groundingMetadata?.groundingChunks` (`web.title`, `web.uri`) and `searchSuggestionsHTML` from `searchEntryPoint?.renderedContent`. Wrap errors with `geminiErrorMessage`.
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Commit.** `git commit -m "feat(cards): grounded promo fetch and parser"`

### Task 10: Promo review screen

**Files:**
- Create: `BROKE/ViewModels/PromoReviewViewModel.swift`
- Create: `BROKE/Views/Cards/PromoReviewView.swift` (also contains `SearchSuggestionsView: UIViewRepresentable` wrapping `WKWebView`, and `CardRuleEditor`)
- Test: `BROKETests/CardStoreTests.swift` (view-model logic only)

**Interfaces:**
- Consumes: `CardStore`, `CardPromoService`, `PromoFetch`, `applyReview`, `markRefreshed`, `validationIssue`.
- Produces:
  - `@MainActor final class PromoReviewViewModel: ObservableObject` with `enum CardState { case loading, failed(String), loaded(PromoFetch) }`, `@Published var states: [UUID: CardState]`, `@Published var approved: Set<UUID>`.
  - `func start()`: concurrent fetch for all active cards, with `includeBase` = the card has no approved base rule.
  - `func retry(_ cardId: UUID)`, `func approveAll(_ cardId: UUID)`, `func update(_ rule: CardRule)`, `func delete(_ ruleId: UUID)`
  - `func finish()`: `applyReview` for each `.loaded` card. Then `markRefreshed(month:)` only if no card is `.failed`.
  - `static func describe(_ rule: CardRule, card: CreditCard) -> String`

- [ ] **Step 1: Write failing tests** for the view-model with an injected fetch closure `(CreditCard, Bool) async throws -> PromoFetch`:
  - `finish_withAFailedCard_doesNotMarkRefreshed_butAppliesOthers`
  - `finish_allLoaded_marksCurrentMonth`
  - `approveAll_skipsRulesWithValidationIssue`
  - `describe_formatsThaiLine`: cashback 5% stacking, cap 300, min 500, registration → `"อาหาร · เงินคืน 5% เพิ่มจากปกติ · สูงสุด 300฿/รอบ · ขั้นต่ำ 500฿ · ต้องลงทะเบียน"`.
- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement the view-model.** It takes the fetch closure in its init, defaulting to `CardPromoService().fetch`.
- [ ] **Step 4: Run tests.** Expected: PASS.
- [ ] **Step 5: Build `PromoReviewView`:**
  - Sections per card show loading, failed (message + "ลองอีกครั้ง") or loaded.
  - A loaded section has rule rows (`describe`, source link, approve toggle, edit → `CardRuleEditor` sheet, delete) and "อนุมัติทั้งหมด".
  - Below the rows: the "แหล่งที่มา" list of `sources` as `Link`s, and `SearchSuggestionsView(html:)` with a fixed height of about 60pt when HTML is present.
  - Issue rows show the issue text, and their approve toggle is disabled.
  - The toolbar has "เสร็จ" → `finish()` and dismiss.
  - Use `BezelShell`, `Eyebrow` and `.jakarta` fonts like `PendingReimbursementsCard`.
- [ ] **Step 6: Build.** Run the build command. Expected: `BUILD SUCCEEDED`.
- [ ] **Step 7: Commit.** `git commit -m "feat(cards): promo review screen"`

### Task 11: Home card, full table, refresh prompt

**Files:**
- Create: `BROKE/Views/Cards/CardCheatSheetCard.swift`
- Create: `BROKE/Views/Cards/CardTableView.swift`
- Modify: `BROKE/Views/HomeView.swift` (insert between `heroBalanceCard` and `PendingReimbursementsCard()`)

**Interfaces:**
- Consumes: `CardStore`, `TransactionStore.getAllTransactions()`, `CardRewards.spends/usage/rank/infoRules`, `PromoReviewView`.
- Produces: `CardCheatSheetCard(isCurrentMonth: Bool)` and `CardTableView()`.

Behaviour:
- The card renders only if `isCurrentMonth` and the store has an approved rule. If `lastPromoRefreshMonth != current "yyyy-MM"`, it shows a "มีโปรเดือนใหม่ · อัปเดต" row that opens `PromoReviewView`. That row also renders when there are no approved rules but cards exist.
- The top 3 recommendations each show the icon, `thaiName`, the top card's `shortName`, the rate (`"5%"`), and `"เหลือไม่เกิน 320฿"` when `capLeftTHB != nil`. The footer reads `"นับยอดถึง 27/11"` (from `usage.asOf`, d/M), or `"ยังไม่มีข้อมูลรอบนี้"` when nil, plus "ดูทั้งหมด ›" → `CardTableView` sheet.
- `CardTableView` lists all recommendations:
  - runner-up line
  - tier line `"ต่ำกว่า 1,000฿ → X · 1,000฿ ขึ้นไป → Y"`
  - "ต้องลงทะเบียน" badge
  - a "โปรอื่นๆ" section with `infoRules` notes
  - a pending-count badge
  - an "อัปเดตโปร" button
- Tapping a row expands its cap math: the period dates, spend counted in period, the as-of date, and the counted items (merchant, amount, date).
- Compute `usage`/`rank` once per body evaluation from `getAllTransactions()`. The store already sends `objectWillChange` on save.

- [ ] **Step 1: Implement both views and the Home insertion.** Pass `isCurrentMonth` from `viewModel.currentMonth/currentYear` vs today.
- [ ] **Step 2: Build.** Run the build command. Expected: `BUILD SUCCEEDED`. Run the test command. Expected: all pass.
- [ ] **Step 3: Visual check in the simulator.**
  - Inject rules with `xcrun simctl spawn booted defaults write com.meow-jot-2 cardRules -data <hex>`, or use a throwaway XCUITest per memory `broke-simulator-verification`.
  - Screenshot Home with the card visible.
  - Confirm that "เหลือไม่เกิน" and "นับยอดถึง" appear and that Home totals are unchanged against a screenshot taken before the change.
  - Delete any throwaway test.
- [ ] **Step 4: Commit.** `git commit -m "feat(cards): monthly cheat-sheet card and full table on Home"`

### Task 12: Settings "บัตรเครดิต"

**Files:**
- Create: `BROKE/Views/Cards/CreditCardSettingsView.swift`
- Modify: `BROKE/Views/SettingsView.swift` (new `cardsSection` between `scanningSection` and `dataSection`, using the existing `row(_:trailing:)`)

**Interfaces:**
- Consumes: `CardStore.updateCard` (throws `duplicateAlias`), `CardStore.rules`, `PromoReviewView`, `CardRuleEditor` (Task 10).

Behaviour:
- The section shows a "บัตรเครดิต" row → `CreditCardSettingsView`, and an "อัปเดตโปร" row → `PromoReviewView`. With no approved rules, it shows the caption "ยังไม่มีข้อมูลบัตร · อัปเดตโปร".
- `CreditCardSettingsView` lists the cards, with add, deactivate and edit for each.
- The edit form covers `name`, `sheetAliases` (comma-separated field), `searchName`, `statementDay` (none / 1–28), `pointValueTHB`, and `bank` (picker over `Bank.allCases` + none, excluding `.ktb` when the name contains "KTC"). A save that throws `duplicateAlias` shows "ชื่อ \"X\" ใช้กับบัตรอื่นแล้ว".
- Per card there is an approved-rules list with edit via `CardRuleEditor` and delete.

- [ ] **Step 1: Implement.**
- [ ] **Step 2: Build + tests.** Expected: `BUILD SUCCEEDED`, all tests pass.
- [ ] **Step 3: Commit.** `git commit -m "feat(cards): credit card settings"`

### Task 13: End-to-end check

- [ ] **Step 1: Run the full suite.** Run the test command. Expected: all tests pass, with 0 failures.
- [ ] **Step 2: Manual flow in the simulator with the owner's real data:**
  1. Settings → อัปเดตโปร.
  2. All 6 cards load or show a retry. Sources and the Search suggestions widget are visible.
  3. Approve some rules → เสร็จ.
  4. Home card shows.
  5. Paste 3 real sheet rows (incl. one `Premier` row) into a bill-payment transaction → the warning "ไม่รู้จักบัตร: Premier" appears, and the rows save.
  6. "นับยอดถึง" updates to the pasted dates.
  7. Home income/expense totals are identical before and after.
- [ ] **Step 3: Request code review** (superpowers:requesting-code-review) before merging.
