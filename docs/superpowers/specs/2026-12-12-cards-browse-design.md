# Cards tab: browse promos card by card (1A)

Approved by the owner on 2026-12-12 ("เอา 1A ลุยเลย") from the design canvas
"BROKE แท็บบัตร แบบใหม่", board 1A.

## Why

The owner opens the Cards tab to see, at a glance, what each card gives this month.
Today the tab mixes category pills, an app-computed "best %" answer and a long list whose
rewards read "x0.12 แต้ม/บาท". The % is wrong whenever a card earns more than one kind of
point (Preferred's Tops promo pays The 1 points but is valued at UOB's point value), and the
raw rate is hard to read. Specific questions ("which card at Tops?") move to Gemini + Jev in a
later part; this part is only the browse view.

## Goals

- Swipe through the active cards as real card art; the selected card's promos show below.
- Each promo is one row of two lines: where (left, bold) and a short condition (left, muted);
  the reward in the bank's terms on the right: "15%" over "เงินคืน", "3 แต้ม" over "The 1 ทุก 25฿".
- Rows split into "โปรเดือนนี้" (promo and info rules) and "ได้ตลอด" (base rules).
- Tap a row for the full detail: all merchants, full note, source link, and hide/unhide.

## Non-goals

- No app-computed % anywhere in this view (rates stay as the bank states them).
- Asking by text or photo keeps today's behaviour until part 2 (Gemini + Jev, pin a card).
- Home cheat-sheet card is unchanged.

## Decisions

- Category pills and the pill-driven answer are removed. The answer card shows only after a
  text or photo ask. The category correction sheet stays.
- Points rate shown as "N แต้ม ทุก M฿": the first M in 1, 5, 10, 15, 20, 25, 30, 40, 50, 100, 200
  where rate × M is a whole number ≥ 1 (within 0.01). Otherwise "rate×100 แต้ม ทุก 100฿".
- New optional rule field `pointsProgram` (Gemini `points_program`, e.g. "The 1", "UOB", "PointX").
  Old data decodes it as nil and shows "ทุก 25฿" without a name until the next fetch.
- Where: up to two merchants joined by ", "; more adds "และอีก N ร้าน" to the condition. No
  merchants: base rule in "other" reads "ร้านอื่นทั้งหมด", else the category name; an info rule in
  "other" with no merchants uses its note as the where line.
- Condition pieces, in order: ต้องลงทะเบียน (warning colour), บวกจากปกติ (stacks on base),
  ขั้นต่ำ X฿/ครั้ง, สูงสุด X฿/รอบ, ถึง d/M (only when it ends before this month's last day). Empty
  pieces fall back to the note (one line).
- Card subline under the name: "เงินคืน" or "สะสมแต้ม [program]" from its everyday base rule, and
  "ตัดรอบวันที่ N" when known.
- Hide moves from each row into the detail sheet; hidden rows sit under "ซ่อนไว้ N รายการ".
- Tapping the big card opens the card edit form. Inactive cards and "+ เพิ่มบัตร" stay below.
- Source chips and Google search suggestions stay, at the bottom of the selected card's panel.
