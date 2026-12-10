# Cards Tab: automatic promos and "which card for this shop?" (Design)

Date: 2026-12-10
Status: Approved by owner 2026-12-10 (camera: option 1, commit BROKE/Info.plist with NSCameraUsageDescription)
Builds on: `2026-12-10-card-picker-design.md` (v1, merged) and `2026-12-10-gemini-credit-estimate-design.md` (merged)
Mockup: `docs/superpowers/specs/assets/2026-12-10-cards-tab-mockup.html` (layout **A** and the two phones next to it; B was not chosen)

## Why

v1 works, but the owner finds it too hard to use:

- Every fetched promo has to be approved one by one, and an 8-field edit form is available on each.
- Unapproved promos wait in a "รอตรวจ" list buried in Settings.
- Cards live in Settings, and the full table is behind a sheet on Home.

In the owner's words: the app shouldn't make you tap through anything. It should fetch the promos itself and show them with the source links. Cards should be their own tab, not part of Settings.

The owner also asked for the per-shop query that v1 deferred to v2: type a shop name or take a photo, and get the card to use.

## Goals

- **A new tab, "บัตร",** holding everything about cards: the answer at the top, this month's promos per card with sources, and adding or editing cards.
- **No approval step.** Fetched promos count as soon as they pass the existing validity checks. A wrong promo is removed with one tap: "ซ่อน" (hide).
- **Automatic monthly fetch.** On the first app open of a month, the app fetches promos for every active card that hasn't been fetched this month. The owner taps nothing.
- **Ask by shop.** A text field ("จ่ายที่ร้านไหน") plus a camera button. The answer is the same big card as the category answer.
- **Sources stay visible.** Each card's promos show the Google sources and Google's Search-suggestions widget from that card's last fetch.

## Non-goals

- Editing a promo's fields. Hide is the only correction. *Owner's direction: "simpler".* The card itself (name, bank, statement day, point value, active) stays editable.
- Fetching more often than once per card per month, except when the owner taps refresh.
- Background or scheduled fetching. A free Apple Developer account rules out background tasks and push, the same as v1.
- Per-promo source links. Gemini's `source_url` per rule is not shown, because it may be invented. Only the grounding sources Google returns per card are shown.
- Layout B from the mockup (table plus wallet).
- Changing ranking rules (`CardRewards`), cap tracking, or the sub-transaction card field. They stay as v1 built them.

## Anti-goals (failure even if it works)

- **Spending credit without the owner noticing.** Every automatic fetch is visible in the tab while it runs, and counted by `GeminiCreditStore`. A card that keeps failing must not be retried on every launch.
- **Losing promos the owner already has.** A fetch that fails or returns nothing leaves that card's current promos as they are.
- **Inventing a shop.** If the answer to a shop query is a guess, the screen says what it guessed ("น่าจะเป็น 7-Eleven (ร้านสะดวกซื้อ)") and the owner can correct it.
- Breaking Home, Insights, CSV, or the money totals. This change touches cards only.

## Decisions

### Owner's decisions (this conversation)

- **Approval is removed.** This reverses v1's anti-goal "Recommending a card from a promo the owner never approved".
- **Layout A** from the mockup.
- **Ask-by-shop ships together with the tab.**
- **Fetch automatically on the first app open of the month.** This was proposed as the default and the owner did not object. The alternative was to fetch when the tab is first opened.
- **Default promo cost 0.3฿,** already merged.

### Tab and navigation

- The tab bar has 4 tabs: Home, Insights, บัตร, Me. ContentView tags change from 0/1/2 to 0/1/2/3, with Settings (Me) moving to 3.
- *My call:* the new tab's label is **"Cards"** with the `creditcard` icon, matching the other English labels ("Home", "Insights", "Me"). The screen title inside is "บัตร".
- **Home's `CardCheatSheetCard` stays.**
  - Tapping it switches to the Cards tab. It no longer opens `CardTableView`.
  - Its "มีโปรเดือนใหม่ · อัปเดต" banner is removed, because fetching is automatic.

### Removed

- `PromoReviewView`, `PromoReviewViewModel`, `CardTableView`.
- The cards section in `SettingsView`.
- The pending list and the "อนุมัติ" and "แก้ไข" actions on rules in `CreditCardSettingsView`. The card add/edit form moves into the Cards tab. Its fields stay as they are.

### Rule status

- `RuleStatus` becomes `approved | hidden`.
  - Ranking keeps using `.approved` only, so a hidden rule is never ranked.
  - **Migration:** stored `pendingReview` rules decode as `.approved` if they pass `validationIssue`, and are dropped otherwise.
  - *My call:* those rules came from a real grounded fetch, and the owner's new direction is to trust fetches.
- **Hide and unhide.**
  - Hide sets `.hidden`. *My call:* hidden rules stay listed under the card as "ซ่อนไว้ N รายการ", which expands to show them with "แสดง" to unhide.
  - A later fetch must not bring a hidden promo back. A fetched rule that duplicates a hidden rule (same `approvedDuplicates` test, applied to hidden rules too) is skipped.
  - *My call:* only `.promo` and `.info` rules can be hidden, since they are the only rows the tab lists. Base rules never can.
  - *My call:* a hidden rule keeps its cap group. Hidden rules expire and are cleaned up like any other promo, so a promo re-announced with new dates after that can come back. That is intended.

### Applying a fetch (replaces `applyReview`)

Per card, when its fetch succeeds:

- Rules with a `validationIssue` (no rate, unknown kind, unknown category) are dropped.
- Every other rule is stored as `.approved`.
- Expired promo and info rules of the card are removed, as before.
- Duplicate handling is the same as v1:
  - an existing approved or hidden duplicate wins
  - base rules from the fetch replace the card's previous approved base rules only when the fetch included base rules
  - cap groups follow their rules
- **Base rules are requested only when the card has no base rules yet** (`includeBase`, as v1). The fetch's `statementDay` and `pointValueTHB` fill a card's empty fields only. They never overwrite a value the owner set.
  - *My call:* in v1 the owner protected these values by approving. With no approval step, an AI value can only fill a blank.
- The card's grounding `sources` and `searchSuggestionsHTML` are stored per card with the fetch month, replacing the previous ones. They are persisted in `CardStore` under a new key.
- If a fetch fails, nothing about that card changes.

### Automatic fetch

- **Trigger:** `ContentView` appears, or the scene becomes active.
- **Which cards:** active cards whose last successful fetch month is not the current month.
- **Retry limit:** a card that failed is retried automatically at most **once per calendar day**. *My call:* this keeps a broken card from spending on every launch.
- *My calls on run state:*
  - **Success:** the call returns grounded results, even with zero promos. The card's month is stamped, and an empty result shows "ไม่พบโปรเดือนนี้".
  - **Failure:** any thrown error, including the existing rejection when there is no grounding. The card keeps its current promos and is stamped "attempted today".
  - Manual refresh and "ลองใหม่" ignore the attempted-today stamp and don't change it.
  - A trigger while a run is in progress is ignored.
  - A credits-depleted error stops the run and stamps every remaining card in it as attempted today, so relaunching that day makes no further calls.
  - **Migration:** on the first launch of this version, if the old `lastPromoRefreshMonth` equals the current month, every existing card is stamped as fetched this month, so there is no surprise refetch. Otherwise the normal rule applies. A newly added card is fetched by the next trigger.
- Fetches run **one card at a time**, so a depleted balance stops the run early.
  - On a credits-depleted error, the run stops. The tab shows the existing depleted copy ("เครดิต Gemini หมดแล้ว · เติมเงินที่ AI Studio (ai.studio/projects)").
- Per-card state is published for the tab while the run is going: loading, done (with the promo count), or failed (with "ลองใหม่"). This is the "loading" phone in the mockup.
- Last month's promos stay visible and dimmed until the card's new fetch lands.
- **Manual refresh (↻ in the tab header)** refetches every active card. It first asks for confirmation, naming the cost: "หาโปรใหม่ทุกบัตร ประมาณ X฿", where X = active cards × `costPerPromoFetchTHB`. "ลองใหม่" on a failed card retries only that card, with no confirmation.
- The per-card "last successful fetch month" and "last automatic attempt day" are persisted. They replace the single `lastPromoRefreshMonth`.

### The answer (top of the tab)

- **Category pills.**
  - Order: อาหาร, เดินทาง, น้ำมัน, ออนไลน์, ซูเปอร์มาร์เก็ต, ห้างสรรพสินค้า, บันเทิง, ท่องเที่ยว, ต่างประเทศ, อื่นๆ (`SpendCategory` display names).
  - *My call:* the last selected pill is remembered (`@AppStorage`). The default is อาหาร.
- **Answer card.** The top `CardOption` for the selected category, or for the query, is drawn as a card face with:
  - card name
  - rate with reward kind
  - the rule's merchants and valid-to date
  - the cap bar with "ได้คืนแล้ว X฿ / เหลืออีก Y฿ ในรอบนี้" when capped
  - a backup line, "ถ้าเต็มแล้ว ใช้ <second option> <rate>%"
  - if the top option has a minimum spend, a line naming it, from v1's `lowerTier`/`minSpendForTop`
  - a "ต้องลงทะเบียน" note when the rule requires registration
- **Cap text.** The v1 rule still holds: spend data lags, so cap figures carry their as-of date wording from v1 (`asOfText`).
- **Empty state.** If no card earns anything in the category: "ไม่มีบัตรที่ได้เงินคืนหมวดนี้". If there are no cards yet: "เพิ่มบัตรเพื่อเริ่ม", with the add button.
- *Builder:* expose the existing per-category ranking in `CardRewards.rank` as a function that takes a `(category, merchant)` pair and returns its `CategoryRecommendation`, so the pills and shop queries share one code path.

### Ask by shop

- **Text query.**
  1. **Local match first, free.** Normalize the query with `CreditCard.normalize`. If it contains, or is contained in, a merchant name of an approved, valid promo, answer with that promo's category and merchant.
  2. **Then the shop memory.** A cache of earlier answers: normalized query → (merchant name, category). Free.
  3. **Otherwise Gemini.** Ask, as text only with no search tool, which shop this is and which `SpendCategory` it belongs to. Use JSON `{"merchant": string, "category": "<SpendCategory raw value>"}`. Run the local match again with the returned merchant name, then rank. The answer goes into the shop memory.
- **Photo query.**
  - The camera button opens a menu: ถ่ายรูป (camera) or เลือกรูป (photo library).
  - Gemini reads the image and returns the same JSON, then the text flow continues from the local match.
  - The photo is not stored.
- **Showing the guess.** The result line reads "น่าจะเป็น <merchant> (<category name>)", with "ไม่ใช่?" next to it. Tapping it opens a category picker. The chosen category replaces the guess, is saved in the shop memory, and re-ranks.
  - *My call:* the answer is always the category ranking for (category, merchant), with the merchant as the probe. Merchant promos and category rules from every card compete in one list, and the answer card names the winner.
  - A local merchant match shows "<merchant> (<category name>)" with no "ไม่ใช่?", because it came from a promo rather than a guess.
- **Cost.** Every successful Gemini call here is recorded in `GeminiCreditStore` as `.slipParse` (0.2฿).
  - *My call:* no new cost kind, so Settings keeps two cost fields. A text query is billed a little lower than this in reality.
  - Failures use the same `noteGeminiFailure` path as other Gemini calls.
- **Errors.** No network or Gemini failure shows "ถามไม่สำเร็จ ลองใหม่". Credits depleted shows the depleted copy. The category pills keep working.

### Promo list per card (below the answer)

The mockup's "โปรเดือนนี้". For each active card, in the card list order. *My call:* inactive cards sit in a collapsed "ปิดใช้งาน N ใบ" group at the end. Tapping one opens its edit form, where it can be turned back on.

- **Header:** card thumb, name, then a subline with the base rate and statement day, if known.
- **Rows:** approved `.promo` and `.info` rules valid today. Each row shows:
  - title: merchants or category, reward
  - detail: valid-to, cap text, and "ต้องลงทะเบียน" in the warning color when it applies
  - a "ซ่อน" button
- **Hidden rules:** "ซ่อนไว้ N รายการ" (expands; see Rule status).
- **Sources:** domain-name chips that open the URI in Safari, then Google's Search-suggestions widget (the existing `WKWebView` wrapper, moved out of `PromoReviewView`). Both are hidden when the card has no stored fetch.
- **Empty:** "ไม่พบโปรเดือนนี้" when the last fetch found none.
- **Card actions:** tapping the card header opens the card edit form, which includes "ปิดใช้งาน". "+ เพิ่มบัตร" sits at the end of the list.

### Credits

- Automatic and manual promo fetches record `.promoFetch`, as v1 already does.
- The Settings credit section stays in Settings.

## Constraints

- SwiftUI, MVVM, iOS 18.4, UserDefaults JSON stores, Swift Testing. Use the existing Direction C components (`BezelShell`, `BezelCard`, `PillButton`, `Eyebrow`, theme tokens) and `.jakarta` type. The mockup is a guide for layout and hierarchy, not pixel values.
- Gemini through FirebaseAILogic, as in `SlipExtractionService` and `CardPromoService`. Promo fetch keeps its two-step grounded-search-then-JSON flow. Shop queries use `gemini-2.5-flash` with no tools.
- **Google's grounding display terms:** wherever grounded promos are shown, that card's sources and the Search-suggestions widget are shown with them.
- **Camera.** `NSCameraUsageDescription` must be added to `BROKE/Info.plist` (the target uses that file, `GENERATE_INFOPLIST_FILE = NO`). The library picker uses `PhotosPicker` and needs no new permission.
- Free Apple Developer account: no background tasks or push.
- Existing tests must pass. Tests for the removed review flow (`PromoReviewViewModel` tests) are deleted along with the code. Tests of `CardStore` behaviour that stays, such as duplicates and cap groups, are adapted to the new apply function.

## Approaches considered

| | Approach | Trade-off | Verdict |
|---|---|---|---|
| A | Tab with ask bar, category pills, one big answer card, promo list per card | Fastest answer at the counter. The full table is a scroll away | **Chosen by owner** |
| B | Tab with a table of every category, plus cards stacked like a wallet | Everything visible at once, but you scan instead of glance | Not chosen |
| — | Fetch every time the tab opens | Simple, but bills on every open | Ruled out |
| — | Fetch on first tab open of the month | Saves the months the tab isn't used, but waits 10–20 s the first time | Not chosen; first app open instead |

## Left to the builder

- File layout for the new tab (e.g. `Views/Cards/CardsTabView.swift`, a `CardsTabViewModel`, a `PromoRefresher` for the automatic run, a `ShopQueryService`). Keep files focused.
- How `ContentView` passes "switch to the Cards tab" to Home's card (binding or environment).
- Exact prompt wording for the shop query, within the JSON shape above.
- Visual details within Direction C, matching the mockup's hierarchy: the answer card face is the one bold element on the screen.
