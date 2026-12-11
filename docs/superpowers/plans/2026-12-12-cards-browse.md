# Cards browse (1A) Implementation Plan

**Goal:** Replace the pills + promo list with a swipeable card pager and a per-card promo panel.
**Spec:** docs/superpowers/specs/2026-12-12-cards-browse-design.md

### Task 1: PromoLine (pure formatting) + pointsProgram field
- Add `pointsProgram: String?` to `CardRule`; parse `points_program` in `CardPromoService`, add it to the prompt schema.
- Create `BROKE/Views/Cards/PromoLine.swift`: `PromoLine.make(_ rule:, capGroups:, now:) -> PromoLine`,
  `PromoLine.points(_ rate:) -> (amount: String, per: String)`, `PromoLine.cardSubline(card:, base:) -> String?`.
- Tests `BROKETests/PromoLineTests.swift`: 0.12→("3 แต้ม","ทุก 25฿"), 1/15→("1 แต้ม","ทุก 15฿"),
  0.037→("3.7 แต้ม","ทุก 100฿"), program in unit, cashback "15%"/"เงินคืน", base other place,
  3 merchants → "และอีก 1 ร้าน", condition order, info-other place = note, old JSON decodes nil program.
- Verify: `xcodebuild test -only-testing:BROKETests` green.

### Task 2: Browse view
- Rewrite `CardPromoListView` as the pager + panel + detail sheet; remove pills and the pill answer from `CardsTabView`.
- Verify: build, full test suite, run on simulator with `-promoAutoFetchDisabled YES`, screenshot.
