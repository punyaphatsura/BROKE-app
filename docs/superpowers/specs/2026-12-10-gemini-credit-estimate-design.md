# Gemini credit estimate: short design

Date: 2026-12-10 · Branch: feat/card-picker · Size: small change

## Intent
Gemini API billing is prepaid. When the credit runs out, every Gemini call fails: slip scans and the card-promo fetch. The owner wants to know ahead of time roughly how much is left and when it will run out, so they can top up before anything breaks. They also want a warning when less than 20฿ remains.

## Constraint
The app cannot read the AI Studio prepay balance, because no API exposes it. Everything shown is an estimate built from:
- the owner's own top-up entries
- the app's own successful Gemini calls

Usage outside this app (AI Studio playground, other apps on the same key) is invisible. The UI must always say "ประมาณ".

## Approaches
- **A. Count calls × average cost per call (chosen by owner).**
  - The average comes from real measurement: AI Studio spend ÷ calls made.
  - Simple, and needs no Google per-token prices, which could not be confirmed.
  - Downside: every call of one kind costs the same in the estimate.
- B. Tokens from `usageMetadata` × per-token price. More precise, but hard-coded prices go silently wrong when Google changes them. Rejected.

## Design
- **Top-ups.** In Settings → "เครดิต Gemini", the owner logs each top-up as amount ฿ plus date ("บันทึกการเติมเงิน").
  - The estimate starts from the latest top-up.
  - Remaining = the latest top-up amount + any leftover estimate carried at that moment − the cost of calls since then.
  - *My call:* a top-up adds to the current estimate. It does not reset it.
- **Counted calls.** Only successful calls are counted. Failed calls (401/429) are not billed, so they are not counted.
  Two kinds, each with its own editable average cost:
  - **Promo fetch:** one grounded call per card. Default 0.3฿, measured 2026-12-10 from AI Studio (about 4.58฿ spent on about 15 card fetches).
  - **Slip / text parse:** each successful Gemini slip scan or sub-transaction text parse. Default 0.2฿ until measured.
  - *My call:* both averages are editable in the same Settings screen, so the owner can recalibrate after checking AI Studio.
- **Display (Settings).**
  ```
  เครดิต Gemini (ประมาณ)
  เหลือ ~138฿ · หมดราว มี.ค. 2570
  [ บันทึกการเติมเงิน ]
  ```
  - The run-out date comes from the average daily spend since the latest top-up.
  - *My call:* with less than 7 days of data, show only the remaining amount and "ยังประเมินวันหมดไม่ได้".
  - Format the date in Thai with the Buddhist year.
- **Warning at < 20฿.**
  - When a counted call drops the estimate below 20฿, show a one-time in-app alert: "เครดิต Gemini เหลือประมาณ X฿ · เติมที่ AI Studio (ai.studio/projects)". The estimate only changes when the app makes a call, so the alert appears at that moment.
  - The Settings line turns to warning color while the estimate is below 20฿.
  - The warning re-arms after the next top-up.
  - *My call:* no scheduled push notification.
- **Self-correct.** When a real "credits depleted" error arrives (Task 14 detection), set the estimate to 0฿.

## Non-goals
- Reading the real balance.
- Per-token pricing.
- Tracking usage outside this app.
- Push notifications.

## Left to the builder
- The storage keys: UserDefaults, matching the other stores.
- Where exactly to hook call counting. It belongs next to the existing success paths in SlipExtractionService and CardPromoService.
- The alert placement.
