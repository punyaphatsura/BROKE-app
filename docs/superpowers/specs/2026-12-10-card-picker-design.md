# Card Picker: "Which credit card should I use?" (Design)

Date: 2026-12-10
Status: Draft, awaiting owner review

## Why

The owner uses 6 credit cards: UOB One, UOB Preferred, CardX Up2Me, CardX JCB Platinum, KBank Titanium and KTC Digital Platinum Mastercard. They also hold a UOB Premier, which they barely use and plan to cancel. Two problems:

1. **The promos change every month, and the owner can't keep up.**
2. **At the counter, the owner forgets which card fits which kind of spend.**

So BROKE should do both jobs: find each month's promos, and say which card to use, with no memorising involved.

### How card spending reaches BROKE today

The owner logs every card purchase in a Google Sheet (columns: `บัตร | วันที่ | ประเภท | รายละเอียด | ราคา | โอนยัง`). 2–3 times a month they copy it out of each card's app line by line. They then paste those rows into BROKE's "paste sub-transactions" box under the card's bill-payment transaction. `SlipExtractionService.parseSubTransactionLines` splits each line locally, and Gemini maps the Thai category. Card names in the sheet are short: `One`, `Preferred`, `Kbank Titanium`, `KTC`, `CardX JCB`, `CardX Up2Me`. Sheet categories in use: อาหารทั่วไป, เดินทาง, ฟุ่มเฟือย.

This means **BROKE always learns about card spending 1–2 weeks late**. The design must say so in its numbers rather than hide it.

## Goals

- **Monthly cheat sheet (v1):** a Home card that shows the best card per spend category plus the cap left for the current month. Tapping it opens the full table.
- **Monthly promo refresh:** on the first app open of a new month, BROKE offers to fetch the promos. Gemini searches Google once per card. Results land on a **review screen**, where the owner approves, edits or deletes each rule before it counts.
- **Deterministic ranking:** plain Swift code picks the card from the approved rules and the cap left. The AI never does arithmetic and never picks the card.
- **Card on sub-transactions:** pasted sheet rows carry the card into each sub-transaction. Cap usage is computed from these sub-transactions, and the "cap left" figure says up to which date it is counted.
- Everything runs on the phone with the Firebase/Gemini setup already in the app. No server, no cron.

## Non-goals (v1)

- **A "Log Spend" button.** An earlier draft had one, to log each purchase at the counter. It is dropped (*my call; the owner did not object*). The owner already records everything in the sheet, so logging at the counter would mean writing every purchase down twice.
- **Reading the Google Sheet directly.** The sheet is filled just as late as the pastes, so reading it directly gains nothing.
- **Per-shop query** (type a shop name or snap a photo and get one answer). Planned as v2 on top of the same rule table. The table must be able to answer "which card for merchant X?" later, but no UI or AI call for it ships in v1.
- **Jev** (TypeSafe AI): early access, text only, no Swift SDK. It may replace Gemini for v2 classification.
- Google Places lookup for unknown merchants.
- A backend, Cloud Functions, push notifications, or Firestore sync of card *rules*. Sub-transactions, card field included, ride along with whatever the cloud-backup spec (2026-12-09) does with transactions.
- Payment due dates or credit limits.
- Registering for promos on the owner's behalf.
- **Ranking promos that aren't a per-transaction rate** (monthly spend thresholds like UOB One's, fixed-amount rewards like "ใช้ครบ 3,000 รับ 300", tiers based on monthly spend, caps in points). *Owner's decision:* v1 stores these as `kind = .info` rules and lists them under "โปรอื่นๆ" in the full table for the owner to read, outside the ranking.
- Making the copy-out-of-the-card-app chore easier. It is a real pain, but a separate feature.

## Anti-goals (failure even if it "works")

- **The card field changing any money totals.** Sub-transactions already count inside their bill-payment transaction. Adding a card is metadata only, and Home, Insights and the CSV totals must not move.
- Recommending a card from a promo the owner never approved.
- **Showing a confident wrong number.** Because pasted spend lags, "cap left" is shown as an upper bound ("เหลือไม่เกิน …") with its as-of date. It is never shown as exact.
- Breaking the existing paste format (`[date\t]category\tplace…\tamount`) or CSV round-trip. The existing tests in `SubTransactionDateTests` and `CSVServiceTests` must still pass.
- Blocking the UI while promos are fetched, or failing silently.

## Constraints

- SwiftUI, MVVM, iOS 18.4. Local persistence is JSON in `UserDefaults`, the same pattern as `TransactionStore`.
- Gemini runs through `FirebaseAILogic` with the Gemini Developer API backend (`FirebaseAI.firebaseAI(backend: .googleAI())`), as in `SlipExtractionService`. App Check uses the debug provider, and device tokens must be registered (see the memory on App Check 401s).
- **Grounding with Google Search** is in the Swift SDK: `ai.generativeModel(modelName:…, tools: [.googleSearch()])`. Google's terms **require** two things whenever a response carries `groundingMetadata`: displaying the sources (`groundingChunks[].web.title/uri`) and displaying the Search suggestions (`searchEntryPoint.renderedContent`, HTML/CSS for a web view). These go on the review screen.
- The docs don't confirm that `.googleSearch()` can be combined with a `responseSchema`. **Builder: check this.** If it can't, use the existing pattern instead: ask for JSON only in the prompt, strip the fences, then decode. A second, ungrounded call that structures the grounded text also works.
- **Billing:** Firebase docs say grounding on most Gemini 3.x models needs the paid tier (Blaze). For `gemini-2.5-flash` on the free tier, the docs don't say. **The first implementation step is one grounded test call.** If it fails for billing reasons, stop and confirm with the owner. They agreed in principle to enable Blaze, but they enable it themselves in the console.
- Free Apple Developer account: no push notifications or background tasks.

## Approaches considered

| | Approach | Trade-off | Verdict |
|---|---|---|---|
| A | Everything in the app: Gemini + Google Search on the first open of the month, review screen, Swift ranking, local storage | Reuses what the app has, no server, free. Refresh happens only when the app is opened, which is daily anyway | **Chosen by owner** |
| B | Firebase Cloud Functions on a schedule + Firestore + push to review | Promos ready before opening the app. Needs Blaze, a separate TypeScript codebase, and push is hard on a free dev account | Not chosen; the fetch step can move here later without touching the rest |
| C | No AI, owner types promos in by hand | Simplest, but doesn't solve "can't keep up with promos" | Ruled out |

UI order, picked by the owner: both modes, starting with the cheat sheet.

Spend source: sub-transactions from the existing paste (*owner's direction*). Considered and dropped: a Log Spend button (double entry) and reading the sheet directly (no fresher than the pastes).

## Design

### Data model

New types are `Codable`, stored by a new `CardStore: ObservableObject` (same shape as `TransactionStore`: `@Published` arrays, JSON in `UserDefaults` under keys separate from `"transactions"`).

**`CreditCard`**
- `id: UUID`, `name: String`, `bank: Bank?` (existing enum; used only for the icon)
- `searchName: String`: what the monthly fetch searches for
- `name` is the **full, specific product name** (e.g. "KTC Digital Platinum Mastercard", never just "KTC"). The owner may add more cards from the same issuer later, so no name may stand for a whole issuer.
- `sheetAliases: [String]`: other labels that mean this card in the sheet's `บัตร` column. A pasted label matches a card if it equals its `name` or any alias (case-insensitive, trimmed, repeated spaces collapsed). The seed keeps the owner's current short labels as aliases, so old rows still parse without editing the sheet. From now on the owner can write the full name in the sheet. **An alias may belong to only one card.** Settings refuses a duplicate. When a second card from the same issuer is added, the owner removes the old short alias (e.g. `KTC`) and uses full names.
- `statementDay: Int?` (*my call*): many cards cap rewards per statement cycle, not per calendar month. Set it (1–28) and the cap period runs from that day. Leave it `nil` and the period is the calendar month. The AI fetch proposes it and the owner confirms it on the review screen.
- `pointValueTHB: Double?`: THB per reward point, so points cards compare with cashback cards. The AI proposes it and the owner can edit it.
- `isActive: Bool`

Seeded on first use. UOB Premier is **not** seeded because the owner plans to cancel it, and it can be added in Settings:

| `name` (full, specific) | Issuer | `bank` | `sheetAliases` (current sheet labels) | `searchName` |
|---|---|---|---|---|
| UOB One Credit Card | UOB | `.uob` | One | "UOB One credit card Thailand" |
| UOB Preferred Platinum | UOB | `.uob` | Preferred | "UOB Preferred Platinum credit card Thailand" |
| CardX Up2Me | CardX | `nil` | — (already the full name) | "CardX Up2Me" |
| CardX JCB Platinum | CardX | `nil` | CardX JCB | "CardX JCB Platinum" |
| KBank Titanium Mastercard | Kasikornbank ("บัตรเครดิตกสิกรไทย ไทเทเนียม") | `.kbank` | Kbank Titanium | "บัตรเครดิตกสิกรไทย ไทเทเนียม KBank Titanium" |
| KTC Digital Platinum Mastercard | KTC (Krungthai Card, **not** Krungthai Bank) | `nil` | KTC | "KTC DIGITAL PLATINUM MASTERCARD" |

UI shows `name`. Where space is tight (the Home card), it may shorten the name but must keep the product part, e.g. "KTC Digital Platinum", never "KTC" (*my call*).

The UOB search names are best guesses (*my call*). The builder confirms them during the first test fetch. CardX and KTC have no `Bank` case or icon and use a generic card glyph. `.ktb` must not be used for KTC.

**`CardRule`**: one way a card earns rewards.
- `id`, `cardId`
- `kind: .base | .promo | .info`. Base rules are standing earn rates. Promo rules are this month's offers. Info rules are offers the ranker can't express; they are shown but not ranked.
- `spendCategory: SpendCategory`, plus optional `merchants: [String]` for merchant-only promos (e.g. "Shopee"), each shown as its own row in v1
- `reward: .cashbackPercent(Double) | .pointsPerTHB(Double)`
- `stacksOnBase: Bool` (*my call*): `true` for "รับเพิ่ม" promos paid **on top of** the base rate, `false` when the promo rate is the whole rate. The review screen shows this in words ("เพิ่มจากปกติ" / "รวมแล้ว").
- `minSpendPerTxn: Double?`: drives tiers like "under 1,000 → X, 1,000+ → Y"
- `capGroupId: String?` → `CapGroup(id, cardId, rewardCapTHB)`: a cap on **reward earned per cap period** (see `statementDay`), which several rules on one card can share. `nil` means no cap.
- `validFrom: Date?`, `validTo: Date?`
- `requiresRegistration: Bool`: shown as a "ต้องลงทะเบียน" badge
- `note: String` (fine print, one line), `sourceURL: String?`
- `status: .pendingReview | .approved`. Only approved rules are used.

**`SpendCategory`** (*my call*): a list for card rewards, separate from `ExpenseCategory`. Card rewards follow merchant type (online, supermarket, fuel…), which BROKE's budgeting categories don't have. Starting list: dining, grocery/supermarket, online shopping, fuel, travel (airline/hotel), transport, entertainment, department store, overseas, everything else. Each has a Thai label and an SF Symbol. The builder may adjust it to what the fetched promos use.

**`SubTransaction` gains two optional fields:**
- `cardId: UUID?`: which card paid
- `spendCategory: SpendCategory?`: which reward category the spend falls in, so cap usage can be computed. This is separate from `categoryId`, which stays the budgeting category. Example: "เติมแก๊ส" is budget `.transport` but reward `fuel`.

Both decode as `nil` for existing data (the custom `init(from:)` must use `decodeIfPresent`). Neither affects any total.

### Pasting sheet rows (extends the existing parser)

`parseSubTransactionLines` accepts, in addition to today's format, the owner's full sheet row:

```
Preferred	1/5/2026	อาหารทั่วไป	เซเว่น	15	TRUE
```

- **Leading card column:** if the first column is not date-shaped and the **second** column is date-shaped, the first column is the card label. It is resolved against active cards' `name` and `sheetAliases` (see `CreditCard`). If the label is unknown, the line is still kept with `cardId = nil`, and the paste result says "ไม่รู้จักบัตร: X" so the owner can set the alias. A line is never dropped for an unknown card.
- **Trailing `TRUE`/`FALSE` column** (the sheet's `โอนยัง`) is dropped before the amount is read. Rows with no amount (`,,,,,FALSE`) are skipped, as today.
- Today's formats (`[date\t]category\tplace…\tamount`) parse exactly as before.
- `SubTransactionLine` gains `cardLabel: String?`.
- The Gemini prompt in `parseSubTransactionsText` additionally asks for `spend_category` (one key from `SpendCategory`) per line, from the place name. It is used only when the line has a card. `joinGeminiResults` passes it through, and it is matched by `index` as today.

**Manual entry:** each sub-transaction row in `AddTransactionView` gets an optional card picker. It defaults to none, or to the last card used in this transaction (*my call*). When a card is set, a reward-category picker also appears. It is pre-filled from the budgeting category with a simple map and can be changed.

**CSV:** `encodeSubTransactions` / `parseSubTransactions` append the card (by its full `name`) and `spendCategory` as extra trailing `|` fields. Old files without these fields still import. On import, an unknown card label imports as `nil`.

### Cap usage and the as-of date

For each card, the **cap period** is the current statement cycle (from `statementDay`) or the calendar month.

- **Spend in period:** every sub-transaction with that `cardId` whose effective date (its own `date`, else its parent transaction's date) falls in the period. Gathered from `TransactionStore.getAllTransactions()`.
- **Reward earned in a cap group:** for each such sub-transaction, find the rule(s) that applied on its date for its `spendCategory`. That is the best eligible rule, plus the base rule if a stacking promo applied. Add `amount × rate` to each rule's cap group. This is computed live from the current rules. If the owner edits a rule, past usage is recomputed (*my call*; this is more correct than freezing it).
- **As-of date:** the latest effective date among sub-transactions **with any card**. Shown as "นับถึง 27/11". If there are none in the period, the cap shows as full, with the note "ยังไม่มีข้อมูลรอบนี้".
- **Displayed value:** `cap − earned`, labelled **"เหลือไม่เกิน X฿"**. Spending after the as-of date can only make the real number smaller.

### Ranking engine (pure Swift, unit-tested)

`CardRanker(cards, approvedRules, capGroups, usage, date)` returns, for each `SpendCategory` and each merchant-only rule, an ordered list of options:

1. **Eligible rules:** approved, active card, valid on `date`, same category, with the card's "everything else" base rule as fallback.
2. **Effective rate:** cashback %, or `pointsPerTHB × pointValueTHB`. A stacking promo adds to the base rate, and each part counts against its own cap group.
3. **Cap:** a rule whose cap group has nothing left drops out, and the card falls back to its next-best rule.
4. **Rank** by effective rate. Ties go to the rule with more cap left (*my call*).
5. **Tiers:** if the top rule has `minSpendPerTxn`, also return the best option without it.

Tests in `BROKETests`: cap exhausted → fallback; points vs cashback; min-spend tiers; expired promo ignored; shared cap group; stacking; statement-cycle period boundaries; sub-transaction date falling back to the parent date.

### Monthly promo refresh

**Trigger:** when BROKE becomes active and `lastPromoRefreshMonth != current month`, Home shows "มีโปรเดือนใหม่ · อัปเดต". The fetch never starts on its own (*my call*). It costs one grounded request per active card, the owner may be offline, and the review needs them anyway. An "อัปเดตโปร" button in the full table and in Settings starts it at any time.

**Fetch** (`CardPromoService`, modelled on `SlipExtractionService`):
- One grounded request per active card, run concurrently, using `gemini-2.5-flash` (already in the app). A different model only if the builder confirms it works on the project's plan.
- The prompt asks for **this month's** promos for the card's `searchName` in Thailand: category or merchant, reward, stacks on base or not, min spend, cap, validity, registration, one-line fine print, source URL. If the card has no approved base rules yet, it also asks for the base earn rates, the point value and whether caps run per statement cycle. Notes come back in Thai.
- Results are parsed into `CardRule`s with `status = .pendingReview`. Failures are recorded per card with retry, and other cards are unaffected.

**Review screen:**
- Grouped by card. Each rule appears in plain words ("อาหาร · เงินคืน 5% เพิ่มจากปกติ · สูงสุด 300฿/รอบ · ขั้นต่ำ 500฿ · ต้องลงทะเบียน") with its source link.
- Each rule can be approved, edited (a form for every field) or deleted. "อนุมัติทั้งหมด" per card.
- **Required by Google:** for each card's response, the sources list and the Search suggestions widget (`renderedContent` in a small `WKWebView`).
- On finish, **per card and only for cards whose fetch succeeded** (*my call*): expired promo rules are removed and newly approved ones added. A still-valid earlier promo that comes back is shown as "ยังใช้ได้ (อนุมัติแล้ว)" and is not duplicated (match on card + category/merchants + validTo). Failed cards keep everything. Base rules change only when the owner approves new ones.
- `lastPromoRefreshMonth` is set once every card's fetch has succeeded, even with rules still pending. Pending rules show a count badge on the full table.

### UI

**Home card "บัตรเดือนนี้"**: under `heroBalanceCard`, before `PendingReimbursementsCard`. Shown only when Home is on the current month and at least one rule is approved (*my call*).

```
┌ บัตรเดือนนี้ · ธ.ค. ─────────────────────┐
│ 🍜 อาหาร    CardX Up2Me 5%  เหลือไม่เกิน 320฿ │
│ 🛍 ออนไลน์   UOB Preferred x10              │
│ ⛽ น้ำมัน    KBank Titanium 3%              │
│ นับยอดถึง 27/11              ดูทั้งหมด ›    │
└───────────────────────────────────────┘
```

Top 3 categories by best rate (*my call*). Uses the existing `BezelShell`/`BezelCard`, `Eyebrow` and `jakarta` fonts.

**Full table** (sheet from the card):
- One row per category, plus merchant-only promo rows, plus a "โปรอื่นๆ" section for info rules.
- Each row: best card, rate, "เหลือไม่เกิน", runner-up, tiers, registration badge.
- Tapping a row shows the cap math: the card's period, spend counted, as-of date, and the sub-transactions that counted.
- Pending-rules badge and "อัปเดตโปร" button.

**Settings ("Me" tab) → "บัตรเครดิต":** card list (add, rename, deactivate, edit `name`, `sheetAliases`, `searchName`, `statementDay`, point value), approved rules (view and edit), "อัปเดตโปร".

### Error handling

- Offline or Gemini error: per-card failure with retry. Existing approved rules keep driving the table.
- A malformed AI rule (missing reward or unknown category) is marked "ต้องแก้ไข" on review and can't be approved until valid.
- No approved rules: the Home card is hidden, and Settings shows "ยังไม่มีข้อมูลบัตร · อัปเดตโปร".
- Unknown card label in a paste: the line is kept with no card, and the label is listed in the paste result.

## Left to the builder

- File layout, and whether `CardStore` is injected as an `EnvironmentObject` like `TransactionStore`.
- Exact prompt wording and JSON shapes.
- Whether `responseSchema` works with `.googleSearch()`.
- The final `SpendCategory` list, icons, and the budget-category → reward-category default map.
- Visual details within the existing design system.

## Calls I made (owner to check)

- Log Spend is dropped, and caps are computed from pasted sub-transactions, shown as "เหลือไม่เกิน … (นับถึง …)".
- UOB Premier is not seeded.
- Cards use full product names. The current short sheet labels are kept as aliases, so the sheet doesn't need editing now. Aliases are unique per card.
- `SpendCategory` is separate from `ExpenseCategory`, and each sub-transaction with a card stores both.
- Cards can have a statement day so caps follow the billing cycle.
- The refresh needs a tap and never runs on its own.
- Points are compared through an editable THB-per-point value.
- "รับเพิ่ม" promos stack on the base rate.
- Past usage is recomputed from current rules, not frozen.
- The Home card shows only on the current month, with the top 3 categories.
