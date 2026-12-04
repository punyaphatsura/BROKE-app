# C redesign: motion audit

Plan: `2026-12-05-c-machined-redesign.md`. Simulator: iPhone 17 Pro, iOS 26.2. Date: 2026-12-05.

## How each row was checked

- **Code:** the motion is wired with a `Motion` token, and the grep checks below pass.
- **UI test:** a scratch XCUITest drove the flow and captured the screen it ended on.
  - simctl cannot tap.
  - A screenshot shows the result of a change, not how smoothly it moved.
- **Needs eyes:** smoothness can only be judged by a person watching the motion. Walk these on a device, once with Reduce Motion off and once with it on.

## Grep checks (all empty)

```
withAnimation( outside BROKE/Design/            -> none
.sheet( / .fullScreenCover( outside Design/     -> none
.animation(.default|.easeInOut|.spring())       -> none
.alert( in Views                                -> none
withMotion in Services (bulk import)            -> none
bare .easeInOut/.spring/.linear outside Motion  -> none
.animation( not using a Motion token            -> none
```

## Rows

| ID | Change | Code | UI test | Needs eyes |
|---|---|---|---|---|
| M1 | Welcome → app | ✓ | – | yes |
| M2 | Tab change, pill morph | ✓ | ✓ (Me, Insights reached) | yes |
| M3 | Month previous/next | ✓ | – | yes |
| M4 | Add sheet zooms from + | ✓ | ✓ opened | yes |
| M5 | Edit sheet zooms from row | ✓ | ✓ opened, fields filled | yes |
| M6 | Save → row inserts, totals roll, toast | ✓ (dismiss, then insert) | – | yes |
| M7 | Delete → row lifts out, toast | ✓ | – | yes |
| M8 | Context menu preview shape | ✓ | ✓ rounded preview | – |
| M9 | Change category, symbol replace | ✓ | – | yes |
| M10 | Slip banner in/out | ✓ | – | yes |
| M11 | Scan progress card | ✓ | – | yes |
| M12 | Sticky totals pill | ✓ | – | yes |
| M13 | Pull to refresh | system | – | – |
| M14 | Quota dialog | ✓ | – | yes |
| M15 | Mark paid back | ✓ | – | yes |
| M16 | Expense/Income/Transfer sections | ✓ | ✓ income state | yes |
| M17 | Category grid expand, staggered | ✓ | ✓ expanded | yes |
| M18 | Chips, switches | ✓ | – | yes |
| M19 | Split items add/remove | ✓ | – | yes |
| M20 | Paste sheet, Gemini busy, error | ✓ | – | yes |
| M21 | Date sheet zoom | ✓ | – | yes |
| M22 | More details expand | ✓ | – | yes |
| M23 | Slip full screen | ✓ | – | yes |
| M24 | Insights data changes | ✓ | ✓ donut in category colours | yes |
| M25 | Insights → detail zoom push | ✓ | – | yes |
| M26 | Category detail filter | ✓ | – | yes |
| M27 | Theme / appearance change | ✓ | ✓ Normal, Penguin, Dragon | yes |
| M28 | Import/export/photo access | ✓ | – | yes |
| M29 | Mascot mood, tap hop | ✓ (hop wired after review fix) | ✓ tap reaction line | yes |
| M30 | Speech line push | ✓ | ✓ | yes |
| M31 | Toast | ✓ | – | yes |
| M32 | Button press scale | ✓ | – | yes |

## Found and fixed during the walk

- **The mascot swallowed taps.** `MascotView`'s tap gesture took taps meant for the button around it, so the Penguin and Dragon theme cards did nothing and the Home mascot never reacted. It is fixed with `.allowsHitTesting(onTap != nil)`.
- **The mascot hop never ran.** The final review found it was dead code, because Home wrapped the mascot in a Button instead of passing `onTap`. Fixed.
- **Saving inserted the row too early.** It was inserted in the same update as the dismissal. Fixed: `afterSheetDismiss` waits 150 ms (test `runsAfterTheDismissUpdateNotImmediately`).
- **The category stagger ignored Reduce Motion.** It used `.animation(...)` and now uses `.motion(...)`.
