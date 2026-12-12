# Cards tab: pick a card with Gemini + Jev (part 2)

Approved by the owner on 2026-12-12 ("อนุมัติ ... ลุยเลย"). Boards 2 and 3 of the design canvas
"BROKE แท็บบัตร แบบใหม่". Part 1 is `2026-12-12-cards-browse-design.md`.

## Why

Asking "Tops" recommended UOB One (1%) or CardX JCB (4% from a wrong point value) instead of UOB
Preferred, whose promo names Tops. Ranking by an app-computed % fails whenever point values are
wrong or unknown. The owner wants Gemini + Jev to choose the card for specific questions.

## How it works

1. Gemini resolves the typed text or photo to (merchant, category). Unchanged.
2. One Jev request (model `jev-latest`, Noul questions only). State: `{"shop": {"name", "kind"}}`.
   - One Noul per approved, valid merchant rule of an active card: "Is `shop` one of these merchants,
     or a branch of one of them?" with the list in the instructions.
   - One Noul per distinct category among category rules: "Is `shop` a <category description>?"
   - No question for the everyday base rate (always applies) or for `overseas` (code: applies only
     when Gemini's category is `overseas`).
3. Code decides. Noul ≥ 0.7 applies; 0.3–0.7 is "อาจใช้ได้"; below 0.3 does not apply. A missing
   answer counts as does-not-apply. A failed call is an error ("ถามไม่สำเร็จ ลองใหม่"), never a guess.
4. Ranking: tier first (merchant promo > category rule > everyday rate), then the existing rate
   (cashback %, or points × the card's point value; unknown values sort last in their tier, stacked
   promos add the everyday rate). Exhausted cap groups and info rules are excluded.
5. A card pinned for this merchant ("ใช้ใบอื่น แล้วจำไว้") is always the top pick.

## Screen

"จ่ายที่ Tops ซูเปอร์มาร์เก็ต" (with "ไม่ใช่?" to fix the category), then the answer: small card art,
"ใช้ใบนี้" + card name, the reward in the bank's terms (PromoLine), its condition, and the reason
("โปรระบุชื่อร้านนี้", "โปรหมวด…", "อัตราปกติ ไม่มีโปรเฉพาะร้านนี้", or "คุณเลือกใบนี้ไว้สำหรับร้านนี้").
Then "ใบอื่นที่ใช้ได้" (one row per other card; "อาจใช้ได้" rows after them), and two buttons:
"ใช้ใบอื่น แล้วจำไว้" (pick a card, saved per merchant) and "ไม่ใช่ร้านนี้" (forget the remembered
shop answer and clear the field).

## Key

`Secrets.typesafeAPIKey` in the git-ignored `BROKE/Utils/Secrets.swift` (owner's choice: in the app,
personal build only).

## Removed

The %-based answer card (`CardAnswer`, `CardAnswerView`'s card face) and the shop-ask use of
`CardRewards.recommendation`. The Home cheat sheet keeps using `CardRewards.rank`.
