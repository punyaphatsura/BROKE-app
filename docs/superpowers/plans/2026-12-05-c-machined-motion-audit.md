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

## Follow-up: review minors, keyboard and other states (2026-12-05)

**Review minors, all fixed:**

- **Month slide direction.** The direction is committed one frame before the month swap.
- **Reduce Motion:**
  - The mascot and Welcome swaps cross-fade.
  - The slip viewer fades instead of flying out of the thumbnail.
  - Sheets and pushes use the system presentation, which honours "Prefer Cross-Fade Transitions".
- **Category grid stagger.** Each tile's transition carries its own delayed spring.
- **Sheet state under Reduce Motion.** It is read once per sheet or push, so toggling the setting no longer resets a half-filled form.
- **44 pt hit targets** on:
  - the date and bank pills
  - chips and category menus
  - the segmented controls and pill buttons
  - the month chevrons
  - the quota refresh button
  - the Insights mode switch
- **Dynamic Type:**
  - The tab bar is capped at xxLarge and no longer uses `fixedSize`.
  - The amount shrinks for long values (`amountFontSize`), and its row is capped at xxLarge.
- **Quota dialog.** The whole overlay is modal for VoiceOver, has an escape action, and the dim layer is hidden from VoiceOver.
- **Theme and appearance switch.** It is a whole-window cross-dissolve (`withWindowCrossfade`), so the glass and colour scheme fade with the colours.

**Keyboard:**

- **Add/Edit form.** While a field is focused, the floating Save button slides away and the keyboard bar shows Done and Save.
- **Paste sheet:**
  - It opens full height, scrolls, and focuses the field once the zoom lands. It is now its own view, because `@FocusState` doesn't cross into a sheet.
  - The keyboard bar shows Done and "Read with Gemini".

**Other states:**

- **Empty month:**
  - Home shows the mascot or a tray, with "Add transaction" for the current month.
  - The Insights donut shows "No spending in <month>".
- **Empty filter results** in the category detail and drill-down lists.
- **Photo access denied or restricted.** The sheet explains it and offers Open Settings.
- **Failed CSV import.** The progress message is cleared, so it no longer shows as a green success (test `failedImportClearsProgressMessage`).
- **Zero totals** show as `฿0`, with no `+` or `−`.

## Follow-up 2: running totals and mascot themes

**Running-totals header (Home).** `withMotion` has no effect when state is set from `onScrollGeometryChange` or `onPreferenceChange`. The totals jumped instead of rolling, and the header popped in. Fixed by animating on the views: `.motion(value:)` on each total and on the date, and an always-present overlay that animates its opacity and offset. Checked with a simulator recording compared frame by frame against `main`.

**Mascot themes:**

- **Dark palettes.** Penguin is ice-tinted (`050A12` surfaces, `5CE1FF` accent, mint income). Dragon is ember-tinted (`0C0805` surfaces, gold accent). Before this, both reused Normal's surfaces (test `mascotDarkPalettesAreTintedNotNormal`).
- **Mood reaction.** When the mood changes, the mascot reacts with its whole body (`MascotReaction`):
  - hop and stretch for happy, alert and celebrate
  - spin for celebrate
  - a sideways shake for worried
  - a sink for sleepy

  There is no reaction under Reduce Motion.
- **Hero perch.** In mascot themes the mascot sits on the top edge of the "Net this month" card and handles the tap. The header shows the initial in every theme.
- **Texture.** `ThemeTexture` draws a static Canvas: ice crystals for Penguin, scales and embers for Dragon. It appears on the hero card and on the empty month, empty donut and empty filter cards.
- **Celebration.** `CelebrationLayer` plays a 1.8 s full-screen burst that touches pass through: snow for Penguin, embers for Dragon. It runs on save, paid back and under-average, driven by `FeedbackCenter.celebration`. It is skipped under Reduce Motion.
- **Voice.** `Voice` holds the empty-state copy for each character, and FeedbackCenter lines differ between Penguin and Dragon. Switching theme makes the new character greet you, so the previous character's line doesn't linger.
