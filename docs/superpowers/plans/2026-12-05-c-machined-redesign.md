# C "Machined" Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rebuild every BROKE screen in redesign direction C (double-bezel cards, pill controls, floating glass tab bar, Plus Jakarta Sans, Normal/Penguin/Dragon themes, animated mascot) so that every state change animates. Nothing should cut or jump.

**Architecture:**
- **Design foundation (`BROKE/Design/`):** one folder holds the palette, the motion tokens and a small kit of components. Every screen uses only these.
- **Motion:** all motion comes from `Motion`, and all sheets go through one `smoothSheet` modifier, so motion can be audited with a single grep.
- **Feedback:** a single `FeedbackCenter` turns user actions into mascot moods, speech lines, toasts and haptics.
- **Data layer:** models, services and view models do not change, except for category colours.

**Tech Stack:** Swift 5, SwiftUI (iOS 18.4 floor), Swift Charts, Swift Testing (`import Testing`, `@Test`, `#expect`), `xcodebuild`.

**Spec:**
- Design canvas https://claude.ai/artifact/3jPURhbEYNJvXgY9TzKAnZ (boards C-Machined, E-Flows, F-Reactions, Mascot, Main)
- Decisions memo `~/Documents/Primary Vault/claude/memo/2026-12-04_broke-redesign-mockup-directions.md`

## Global Constraints

- **Deployment target:** stays at iOS 18.4. Only these iOS 17/18 motion APIs are used:
  - `navigationTransition(.zoom)` and `matchedTransitionSource`
  - `contentTransition(.numericText)`
  - `phaseAnimator` and `keyframeAnimator`
  - `sensoryFeedback`
  - `symbolEffect`
- **No new Swift packages.** Font files are the only new assets.
- **Folders sync automatically.** `BROKE/` is a synchronized Xcode folder, so new `.swift` and `.ttf` files under it are picked up without editing `project.pbxproj`.
- **Do not touch `BROKE/Info.plist`.** It has the user's uncommitted edits. Fonts are registered at runtime instead (Task 2).
- **Font:** Plus Jakarta Sans for all text. Thai falls back to the system font.
- **Motion rules:**
  - Every visible state change uses a `Motion` token. A bare `withAnimation(`, `.animation(.default`, `.easeInOut(` or `.spring()` is not allowed outside `BROKE/Design/Motion.swift`.
  - Every sheet goes through `smoothSheet`. A bare `.sheet(` is not allowed outside `BROKE/Design/`.
  - Every amount that can change uses `.contentTransition(.numericText(value:))`.
- **Reduce Motion:**
  - Springs and zooms become a 0.2 s cross-fade (`Motion.fade`).
  - The mascot stops moving but still changes mood.
  - Nothing becomes an instant cut.
- **Normal theme:**
  - Normal is the default for new installs and is always dark, whatever the Light/Dark/System setting says.
  - It has no mascot. The same moments give a haptic and a short line instead.
- **Penguin and Dragon:** use their light palettes, and in dark mode they use Normal's surfaces with their own accent (table below). The mockups don't define these dark variants, so this choice should be confirmed by the user.
- **Category colours:** one hex per category, used for the icon, the circle behind it (20% alpha), the chart slice, the legend dot and the selected state.
- **Test command:**

  ```
  xcodebuild test -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:BROKETests 2>&1 | tail -40
  ```

- **Build command:**

  ```
  xcodebuild build -scheme BROKE -destination 'platform=iOS Simulator,name=iPhone 17 Pro' 2>&1 | tail -20
  ```

### Palette

`Color(hex:)` reads 6 digits as RRGGBB and 8 digits as AARRGGBB.

| Token | Normal (always dark) | Penguin light | Dragon light |
|---|---|---|---|
| bg | 07080A | EEF1F5 | F4F0E6 |
| shell | 0AFFFFFF | 0A0F2346 | 0A3C2D0A |
| ring | 14FFFFFF | 140F2346 | 143C2D0A |
| core | 111317 | FFFFFF | FFFFFF |
| core2 | 171A1F | F6F8FB | FBF8F0 |
| highlight (inner 1 px top edge) | 14FFFFFF | E6FFFFFF | E6FFFFFF |
| ink | F2F3F5 | 0F1A2A | 241C0C |
| muted | 8E949D | 5A687B | 6C6047 |
| accent | 6E8BFF | 1F5BFF | FFB800 |
| onAccent | 050822 | FFFFFF | 241C0C |
| accentText | 8FA5FF | 1A4FE0 | 9A6500 |
| income | 3DD9FF | 0A66E8 | 0A66E8 |
| line | 12FFFFFF | 140F2346 | 143C2D0A |
| glass | B814161B | BFFFFFFF | C7FFFFFF |
| pillBg | 0FFFFFFF | 0D0F2346 | 0D3C2D0A |
| bar | 23272E | DCE3EC | ECE4D0 |
| okBg / okFg | 243DD9FF / 3DD9FF | DCEBFF / 0B4FC4 | DCEBFF / 0B4FC4 |
| warnBg / warnFg | 29FF8A4C / FF9A62 | FFE6D6 / B23F00 | FFE1CC / A83C00 |
| danger | FF6B6B | D92D20 | C2261B |
| chartOther | 4A505A | B3BCC8 | C2B9A6 |

Penguin dark and Dragon dark use the Normal column, with only these overrides:

| Theme | accent | onAccent | accentText |
|---|---|---|---|
| Penguin dark | 6E8BFF | 050822 | 8FA5FF |
| Dragon dark | FFB800 | 241C0C | FFC940 |

### Category colours

**Expense categories:**

| Category | Hex |
|---|---|
| food | FF7A1A |
| transport | 1F7BFF |
| accommodation | 0FA37F |
| entertainment | A855F7 |
| shopping | E8459C |
| health | F03E4F |
| necessary | 84CC16 |
| gift | 5468FF |
| investment | 0EA5E9 |
| tax | B45309 |
| education | CA8A04 |
| travel | 00A9C7 |
| insurance | 0E7490 |
| bills | F5B700 |
| family | 2FB24A |
| merit | D4A017 |
| subscription | 7A5CFF |
| others | 6B7A99 |

**Income categories:**

| Category | Hex |
|---|---|
| salary | 10B26C |
| investment | 0EA5E9 |
| gift | 5468FF |
| other | 6B7A99 |

### Motion tokens (`BROKE/Design/Motion.swift`)

| Token | Value | Use |
|---|---|---|
| `Motion.spring` | `.spring(response: 0.42, dampingFraction: 0.86)` | default: layout, insert/remove, expand |
| `Motion.snappy` | `.spring(response: 0.28, dampingFraction: 0.9)` | toggles, segmented thumbs, chips, tab pill |
| `Motion.gentle` | `.spring(response: 0.6, dampingFraction: 0.9)` | theme change, welcome to app, month swap |
| `Motion.press` | `.timingCurve(0.32, 0.72, 0, 1, duration: 0.3)` | button press scale 0.98 |
| `Motion.fade` | `.easeInOut(duration: 0.2)` | every token above when Reduce Motion is on |

**Transitions:**

| Transition | Definition |
|---|---|
| `.lift` | opacity + scale 0.96 (anchor top) + offset y 8 |
| `.monthSlide(forward:)` | insertion moves in from x +24 (forward) or −24 (back) and fades in; removal goes the opposite way |
| Reduce Motion | both become `.opacity` |

## Motion Map

Every state change in the app and the motion it gets. Tasks refer to rows by ID, and Task 10 walks the whole table on the simulator.

| ID | State change | Motion |
|---|---|---|
| M1 | Welcome → app (onboarding done) | cross-fade + scale 0.98 → 1, `Motion.gentle` |
| M2 | Tab change (tap on glass bar) | page slides with `Motion.spring`. The selected pill morphs between tabs (`matchedGeometryEffect`) with `Motion.snappy`. Light haptic. |
| M3 | Month previous/next (Home, Insights) | content `.monthSlide`. Totals roll (`numericText`). |
| M4 | Open Add transaction | sheet zooms out of the + button (`smoothSheet` zoom source `"add"`). Dismiss zooms back. |
| M5 | Open Edit transaction (tap a row) | sheet zooms out of that row (source = transaction id) |
| M6 | Save new or edited transaction | sheet zooms back. Row inserts or moves with `.lift`. Hero numbers roll. Toast "Transaction saved". Success haptic. Mascot happy. |
| M7 | Delete (context menu) | row leaves with `.lift`. Totals roll. Toast "Transaction deleted". Warning haptic. Mascot worried. |
| M8 | Long-press context menu | system lift, with the preview clipped to the row's 23 pt rounded shape (`contentShape(.contextMenuPreview, …)`) |
| M9 | Change category (menu) | icon symbol `.contentTransition(.symbolEffect(.replace))`, colour interpolates with `Motion.snappy` |
| M10 | New-slips banner appears or clears | `.lift`, `Motion.spring`. Mascot alert. |
| M11 | Scan progress card appears / advances / finishes | card `.lift`. Bar width animates with `Motion.spring`. Count rolls. |
| M12 | Sticky running-totals pill shows or hides on scroll | move from top + opacity, `Motion.snappy`. Totals roll. |
| M13 | Pull to refresh | system spinner. Then M10/M11. |
| M14 | Gemini quota alert | dim fades in. Bezel dialog scales 0.94 → 1 + opacity, `Motion.spring`. Mascot sleepy. |
| M15 | Mark paid back | row `.lift` out. Section total rolls. Toast "Marked as paid back". Success haptic. Mascot celebrate. |
| M16 | Add form: Expense / Income / Transfer | segmented thumb slides. Sections that appear or disappear (whose money, yearly, one-off, split) use `.lift`. |
| M17 | Category grid expand/collapse | grid height animates. New tiles `.lift`, staggered by 0.02 s per index. |
| M18 | Whose-money chips, all switches | chip fill morphs (`matchedGeometryEffect`). Switch knob slides with `Motion.snappy`. Paid-back row `.lift`s in when Lent or Company is selected. |
| M19 | Split items: add, remove, Add remaining | rows `.lift`. Remaining amount rolls. |
| M20 | Paste-list sheet / reading / error | sheet zooms from the "Paste a list" button (detents medium/large). The circle in the main button cross-fades between its icon and a spinner. The error pill `.lift`s. |
| M21 | Date-and-time sheet | zooms from the date pill. `.presentationDetents([.height(520)])`. |
| M22 | More details expand | content `.lift`. Chevron rotates 90°. `Motion.spring`. |
| M23 | Slip thumbnail → full screen and back | the existing `matchedGeometryEffect`, retimed to `Motion.spring`. Background dims with opacity. |
| M24 | Insights Spending ↔ Income, include one-off, month | Charts data animates (`.animation(Motion.spring, value:)`). Donut slices re-angle. Legend rows `.lift`. Numbers roll. |
| M25 | Insights → Category detail, Biggest spend → list | push with `.navigationTransition(.zoom)` from the tapped legend/perf/top row |
| M26 | Category detail All / Income / Expense | segmented thumb. List `.lift` per row. |
| M27 | Theme change (Normal / Penguin / Dragon), Light / Dark / System | all colours interpolate (`Motion.gentle`). The mascot swaps with scale + opacity. The appearance control dims and disables for Normal. |
| M28 | Import / export / photo-access request | island button label cross-fades to "Importing…" and a progress bar. Result toast. Photo-access sheet zooms from its row. |
| M29 | Mascot mood change, tap | the mood cross-fades. The idle loop changes speed (`phaseAnimator`). Tap gives a hop (`keyframeAnimator`) plus the "tap" reaction. |
| M30 | Mascot speech line / Normal line changes | text `.transition(.push(from: .bottom))` with `Motion.snappy` |
| M31 | Toast show/hide | from bottom + opacity, `Motion.spring`. Auto-hides after 2 s. |
| M32 | Press on any button | scale 0.98, `Motion.press` (shared `PressableStyle`) |

## Review Focus

1. **Reduce Motion is on.** Every M-row must still change smoothly, as a cross-fade, never as a cut. Task 2 tests `Motion.resolve` with `reduceMotion: true`. Task 10 walks the map with the setting on.
2. **Saving while a sheet is dismissing.** The new row must insert after the zoom-back starts, not pop in under the sheet. Task 6 pins the order: dismiss first, then `withMotion { store.addTransaction }` in the `onDismiss` path.
3. **Bulk import of about 1,300 rows must not animate row by row.** CSV import keeps calling the store without `withMotion`, and the list appears through the M1 cross-fade. Task 6 adds a test that `addTransactions` is never wrapped. The grep in Task 10 checks `CSVImportService` has no `withMotion`.
4. **Theme switch with Normal and "Light" selected.** Normal must stay dark, and switching to Penguin then shows light. Task 1 test `normalIgnoresLightAppearance`.
5. **Back-to-back reactions** (save, then delete within 2 s). The toast must replace the current one, not stack, and the timer must restart. Task 4 test `newToastReplacesOldAndRestartsTimer`.

---

### Task 1: Palette, Normal theme, category colours

**Files:**
- Create: `BROKE/Design/Palette.swift`
- Modify: `BROKE/Utils/AppTheme.swift` (whole file)
- Modify: `BROKE/Models/Transaction.swift:94-115` (`ExpenseCategory.color`) and `IncomeCategory.color` (around line 145)
- Test: `BROKETests/PaletteTests.swift`

**Interfaces:**
- Produces:

  ```swift
  enum ThemeCharacter: String, CaseIterable { case normal, penguin, dragon }   // order = picker order
  struct Palette: Equatable {
      let bg, shell, ring, core, core2, highlight, ink, muted, accent, onAccent, accentText,
          income, line, glass, pillBg, bar, okBg, okFg, warnBg, warnFg, danger, chartOther: String
      static func resolve(_ character: ThemeCharacter, dark: Bool) -> Palette
  }
  final class ThemeManager: ObservableObject {
      @Published var character: ThemeCharacter     // default .normal for new installs; stored "penguin"/"dragon" still load
      @Published var appearance: AppearanceMode
      var preferredColorScheme: ColorScheme?        // .dark whenever character == .normal
      var hasMascot: Bool                           // character != .normal
      // One Color per Palette field, same names: bg, shell, ring, core, core2, highlight, ink, muted, accent,
      // onAccent, accentText, income, line, glass, pillBg, bar, okBg, okFg, warnBg, warnFg, danger, chartOther
  }
  extension ExpenseCategory { var hex: String }    // table above; `color` becomes Color(hex: hex)
  extension IncomeCategory  { var hex: String }
  ```

- Keep the old token names as `@available(*, deprecated)` aliases so untouched views still compile. Task 10 deletes them.

  | Old token | Maps to |
  |---|---|
  | background | bg |
  | cardBackground | core |
  | primary | accent |
  | accent | accent |
  | textPrimary | ink |
  | textSecondary | muted |
  | income | income |
  | expense | ink |
  | separator | line |

- [ ] **Step 1: Write failing tests** in `BROKETests/PaletteTests.swift`

```swift
@Test func normalIsDarkPalette() { #expect(Palette.resolve(.normal, dark: false) == Palette.resolve(.normal, dark: true)); #expect(Palette.resolve(.normal, dark: false).bg == "07080A") }
@Test func penguinLight() { let p = Palette.resolve(.penguin, dark: false); #expect(p.accent == "1F5BFF"); #expect(p.bg == "EEF1F5") }
@Test func dragonDarkUsesNormalSurfaces() { let d = Palette.resolve(.dragon, dark: true); #expect(d.bg == "07080A"); #expect(d.accent == "FFB800"); #expect(d.accentText == "FFC940") }
@Test func normalIgnoresLightAppearance() { let m = ThemeManager(); m.character = .normal; m.appearance = .light; #expect(m.preferredColorScheme == .dark); m.character = .penguin; #expect(m.preferredColorScheme == .light) }
@Test func expenseCategoryHexesAreUniqueAndExact() { #expect(Set(ExpenseCategory.allCases.map(\.hex)).count == 18); #expect(ExpenseCategory.food.hex == "FF7A1A"); #expect(ExpenseCategory.accommodation.hex == "0FA37F"); #expect(ExpenseCategory.bills.hex == "F5B700") }
@Test func incomeCategoryHexes() { #expect(IncomeCategory.salary.hex == "10B26C"); #expect(IncomeCategory.investment.hex == "0EA5E9") }
```

`ThemeManager()` reads `UserDefaults.standard`. In the test, save and restore the `themeCharacter` and `appearanceMode` keys.

- [ ] **Step 2: Run the tests.** Expect a FAIL to compile, because `Palette` and `hex` don't exist yet.
- [ ] **Step 3: Implement.**
  - Fill in `Palette.resolve` with exactly the values from the Palette table.
  - Remove `ThemeManager.resolve`, `lightColor` and `darkColor`. For `.system`, each token becomes `Color(uiColor: UIColor { traits in … })`, choosing `Palette.resolve(character, dark: traits.userInterfaceStyle == .dark)`.
- [ ] **Step 4: Run the tests and the build.** Expect a PASS, and a build with only deprecation warnings.
- [ ] **Step 5: Commit** `feat: C palette, Normal theme, saturated category colours`

---

### Task 2: Fonts, motion tokens, component kit

**Files:**
- Create:
  - `BROKE/Resources/Fonts/PlusJakartaSans[wght].ttf` and `PlusJakartaSans-Italic[wght].ttf`, from `https://github.com/google/fonts/tree/main/ofl/plusjakartasans` (OFL; add `OFL.txt` next to them)
  - `BROKE/Design/Typography.swift`
  - `BROKE/Design/Motion.swift`
  - `BROKE/Design/Components.swift`
  - `BROKE/Design/SmoothSheet.swift`
- Modify: `BROKE/BROKEApp.swift`. Call `FontRegistrar.registerAll()` in `AppDelegate.didFinishLaunching` before `FirebaseApp.configure()`.
- Test: `BROKETests/DesignKitTests.swift`

**Interfaces:**
- Produces:

  ```swift
  enum FontRegistrar { static func registerAll() }                 // CTFontManagerRegisterFontURLs for Bundle.main .ttf in Fonts/
  extension Font { static func jakarta(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font }  // Font.custom("Plus Jakarta Sans", size:).weight(weight)
  enum Motion {
      static let spring, snappy, gentle, press, fade: Animation
      static func resolve(_ a: Animation, reduceMotion: Bool) -> Animation   // reduceMotion ? fade : a
  }
  @discardableResult func withMotion<R>(_ a: Animation = Motion.spring, _ body: () throws -> R) rethrows -> R
      // reads UIAccessibility.isReduceMotionEnabled, calls withAnimation(Motion.resolve(a, …))
  extension AnyTransition { static var lift: AnyTransition; static func monthSlide(forward: Bool) -> AnyTransition }
  extension View {
      func liftTransition() -> some View          // .transition(reduceMotion ? .opacity : .lift)
      func motion<V: Equatable>(_ a: Animation, value: V) -> some View   // .animation(Motion.resolve(a, reduceMotion:), value:)
      func rollingNumber(_ value: Double) -> some View                    // .contentTransition(.numericText(value:))
  }
  struct PressableStyle: ButtonStyle                                // scale 0.98 on press, Motion.press
  struct BezelCard<Content: View>: View { init(title: String? = nil, padding: CGFloat = 16, @ViewBuilder content: () -> Content) }
      // shell: RoundedRectangle(28) fill shell + 1pt ring stroke, padding 5; core: RoundedRectangle(23) fill core + top highlight
  struct Eyebrow: View { enum Tone { case neutral, ok, warn }; init(_ text: String, tone: Tone = .neutral) }  // 10pt semibold, tracking 1.6, uppercase, capsule
  struct IslandButton: View { init(_ title: String, systemImage: String, isBusy: Bool = false, action: @escaping () -> Void) }
      // 60pt capsule, ink fill, bg text; trailing 48pt accent circle with icon (ProgressView when isBusy, cross-fade)
  struct PillButton: View { init(_ title: String, systemImage: String? = nil, action: @escaping () -> Void) }  // pillBg capsule
  struct PillSegmented<T: Hashable>: View { init(selection: Binding<T>, options: [(T, String)]) }
      // capsule track (shell + ring), selected thumb = core capsule moved with matchedGeometryEffect, Motion.snappy, light haptic
  struct PillSwitchStyle: ToggleStyle                               // 52×32 capsule, accent when on, swOff = bar when off, knob slides with Motion.snappy
  struct CategoryIcon: View { init(systemImage: String, hex: String, size: CGFloat = 38, selected: Bool = false) }
      // circle fill hex @ 20%, glyph hex; selected: solid hex fill, white glyph, 3pt core ring + 2pt hex ring
  extension View {
      func smoothSheet<Content: View>(isPresented: Binding<Bool>, source: some Hashable, in ns: Namespace.ID,
          detents: Set<PresentationDetent> = [.large], onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) -> some View
      func smoothSheet<Item: Identifiable, Content: View>(item: Binding<Item?>, source: @escaping (Item) -> AnyHashable, in ns: Namespace.ID,
          detents: Set<PresentationDetent> = [.large], onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Content) -> some View
      // applies .navigationTransition(.zoom(sourceID:in:)) unless reduceMotion, .presentationBackground(theme.bg),
      // .presentationCornerRadius(40), .presentationDragIndicator(.visible), .presentationDetents(detents)
  }
  ```

- [ ] **Step 1: Write failing tests**

```swift
@Test func reduceMotionFallsBackToFade() { #expect(Motion.resolve(Motion.spring, reduceMotion: true) == Motion.fade); #expect(Motion.resolve(Motion.spring, reduceMotion: false) == Motion.spring) }
@Test func jakartaRegisters() { FontRegistrar.registerAll(); #expect(UIFont.familyNames.contains("Plus Jakarta Sans")) }
```

- [ ] **Step 2: Run.** Expect a FAIL to compile.
- [ ] **Step 3: Implement** the files above. Every component reads colours from `@EnvironmentObject var theme: ThemeManager` and fonts from `Font.jakarta`. Put one `#Preview` with all components in `Components.swift`.
- [ ] **Step 4: Run the tests and the build.** Expect a PASS.
- [ ] **Step 5: Commit** `feat: design kit, motion tokens, Plus Jakarta Sans`

---

### Task 3: Animated mascot

**Files:**
- Modify: `BROKE/Views/MascotView.swift` (rewrite the drawing so it matches board "Mascot": colours, wings, horns, belly, blush)
- Test: `BROKETests/MascotMotionTests.swift`

**Interfaces:**
- Produces:

  ```swift
  enum MascotMood: CaseIterable { case happy, sleepy, alert, worried, celebrate }
  struct MascotMotion: Equatable { let bobX, bobY, bobPeriod, flapDegrees, flapPeriod: Double
      static func params(_ mood: MascotMood, reduceMotion: Bool) -> MascotMotion }
  struct MascotView: View { init(size: CGFloat = 36, mood: MascotMood = .happy, onTap: (() -> Void)? = nil) }
      // EmptyView when !theme.hasMascot
  ```

- **Motion values** per mood, from board "Mascot":

  | Mood | bobX | bobY | bobPeriod (s) | flapDegrees | flapPeriod (s) |
  |---|---|---|---|---|---|
  | happy | 0 | −2.5 | 2.6 | 10 | 1.4 |
  | alert | 0 | −5 | 0.9 | 16 | 0.6 |
  | sleepy | 0 | 1.5 | 4 | 3 | 4 |
  | worried | −1.6 | 0 | 0.22 | 4 | 0.5 |
  | celebrate | 0 | −9 | 0.6 | 28 | 0.35 |

  With `reduceMotion`, all five values are 0.
- **Drawing colours:**
  - Penguin: body 4E78A6, flippers 3F6590, beak and feet F2A65A, blush F5A7B8, ink 1E2630
  - Dragon: body F6CF4A, belly FFF1C4, horns EE9E36, wings and feet ECB630, ink 3A2A12, blush F7A98E
- **Per-mood extras:**
  - sleepy: floating "z"s
  - celebrate: sparkles
  - worried: sweat drop and raised brows
  - alert: eye blink

- [ ] **Step 1: Write failing tests**

```swift
@Test func celebrateParams() { #expect(MascotMotion.params(.celebrate, reduceMotion: false) == MascotMotion(bobX: 0, bobY: -9, bobPeriod: 0.6, flapDegrees: 28, flapPeriod: 0.35)) }
@Test func reduceMotionIsStill() { for m in MascotMood.allCases { let p = MascotMotion.params(m, reduceMotion: true); #expect(p.bobY == 0 && p.bobX == 0 && p.flapDegrees == 0) } }
```

- [ ] **Step 2: Run.** Expect a FAIL.
- [ ] **Step 3: Implement.**
  - The idle bob and flap use `phaseAnimator([false, true])` driven by `params`.
  - A tap runs a `keyframeAnimator` hop: y 0 → −14 → 0 over 0.45 s, triggered by a tap counter, then calls `onTap`.
  - A mood change cross-fades the face layer with `.contentTransition(.opacity)` and `.motion(Motion.snappy, value: mood)` (M29).
  - Wrap the drawing in `.id(theme.character)` with `.transition(.scale(0.8).combined(with: .opacity))` for M27.
- [ ] **Step 4: Run the tests and the build.** Expect a PASS. Then check both characters × 5 moods in the `#Preview`.
- [ ] **Step 5: Commit** `feat: animated C mascot with five moods`

---

### Task 4: FeedbackCenter (mascot reactions, toast, haptics)

**Files:**
- Create: `BROKE/Design/FeedbackCenter.swift`
- Modify: `BROKE/BROKEApp.swift` (add `@StateObject var feedback = FeedbackCenter()` and `.environmentObject(feedback)`)
- Test: `BROKETests/FeedbackCenterTests.swift`

**Interfaces:**
- Produces:

  ```swift
  enum MascotEvent: Equatable { case open(Date), slipsFound(Int), scanning(done: Int, total: Int), saved(amount: Double, note: String),
      bigSpend(Double), paidBack(Double), underAverage(percent: Int), deleted, quota, tap(todayNet: Double) }
  enum HapticKind: Equatable { case success, warning, light }
  struct Haptic: Equatable { let kind: HapticKind; let tick: Int }   // Equatable so it can drive .sensoryFeedback(trigger:)
  @MainActor final class FeedbackCenter: ObservableObject {
      @Published private(set) var mood: MascotMood        // starts .happy
      @Published private(set) var line: String
      @Published private(set) var toast: String?
      @Published private(set) var haptic: Haptic?
      init(toastDuration: Duration = .seconds(2))
      func react(_ event: MascotEvent, character: ThemeCharacter)
      static func savedEvent(for t: Transaction, monthExpenses: [Transaction]) -> MascotEvent
          // .bigSpend(amount) when t is an own expense, monthExpenses has >= 5 own expenses, and t.amount is the strict max; else .saved
  }
  ```

- Call sites always pass `character: theme.character`. Later tasks shorten this to `feedback.react(.event)`.
- **Copy** is taken word for word from board F (`R` and `normalLine` in `F-Reactions.dc.html`). The amounts are formatted with `formattedCurrency` and a "฿" prefix.

  | Event | Mood | Penguin line | Dragon line | Normal line | Toast |
  |---|---|---|---|---|---|
  | `.open` before 22:00 | happy | "Hi, \(name). All caught up." | "Hi, \(name). Your baht is safe with me." | "All caught up." | – |
  | `.open` 22:00–04:59 | sleepy | "Still up? I will keep watch." | (same) | "All caught up." | – |
  | `.saved` | happy | "Saved. ฿X for N." | "Saved. Guarding ฿X for N." | "Saved." | "Transaction saved" |
  | `.deleted` | worried | "Deleted. Add it again any time from +." | (same) | "Deleted." | "Transaction deleted" |

  `name` comes from `@AppStorage("userName")`. When it is empty, drop ", \(name)".
- **Haptics** (the tick goes up on every haptic event):

  | Haptic | Events |
  |---|---|
  | success | saved, bigSpend, paidBack, underAverage |
  | warning | deleted, quota |
  | light | tap |

- [ ] **Step 1: Write failing tests**

```swift
@Test func savedPenguin() { let f = FeedbackCenter(); f.react(.saved(amount: 1140, note: "MK Suki"), character: .penguin); #expect(f.mood == .happy); #expect(f.line == "Saved. ฿1,140 for MK Suki."); #expect(f.toast == "Transaction saved") }
@Test func normalUsesShortLine() { let f = FeedbackCenter(); f.react(.deleted, character: .normal); #expect(f.line == "Deleted."); #expect(f.haptic?.kind == .warning) }
@Test func nightOpenIsSleepy() { let f = FeedbackCenter(); f.react(.open(date(hour: 23)), character: .dragon); #expect(f.mood == .sleepy) }
@Test func bigSpendNeedsFiveExpensesAndStrictMax() { /* 4 expenses + 8,500 → .bigSpend(8500); 3 expenses + 8,500 → .saved; tie for max → .saved */ }
@Test func toastAutoHides() async { let f = FeedbackCenter(toastDuration: .milliseconds(50)); f.react(.deleted, character: .penguin); try? await Task.sleep(for: .milliseconds(120)); #expect(f.toast == nil) }
@Test func newToastReplacesOldAndRestartsTimer() async { let f = FeedbackCenter(toastDuration: .milliseconds(80)); f.react(.deleted, character: .penguin); try? await Task.sleep(for: .milliseconds(50)); f.react(.paidBack(855), character: .penguin); #expect(f.toast == "Marked as paid back"); try? await Task.sleep(for: .milliseconds(50)); #expect(f.toast == "Marked as paid back") }
```

- [ ] **Step 2: Run.** Expect a FAIL.
- [ ] **Step 3: Implement.**
  - Every `@Published` change happens inside `withMotion(Motion.spring)`, so M30 and M31 animate wherever they are observed.
  - The toast timer is a stored `Task` that is cancelled and replaced on each new toast.
- [ ] **Step 4: Run.** Expect a PASS.
- [ ] **Step 5: Commit** `feat: FeedbackCenter for mascot reactions, toast and haptics`

---

### Task 5: App shell (welcome → app, glass tab bar, toast host)

**Files:**
- Modify:
  - `BROKE/BROKEApp.swift` (M1)
  - `BROKE/ContentView.swift`
  - `BROKE/Views/BottomTabBar.swift` (becomes `GlassTabBar`; keep the file and rename the type)
- Create: `BROKE/Design/ToastHost.swift`

**Interfaces:**
- Consumes: Task 2 kit, Task 4 `FeedbackCenter`.
- Produces:
  - `struct GlassTabBar: View { @Binding var selectedTab: Int }`
  - `extension View { func toastHost() -> some View }`. This overlays the toast capsule (ink fill, accent check circle) 108 pt above the bottom, and attaches `.sensoryFeedback` to `feedback.haptic`.

- [ ] **Step 1: Implement.**
  - **M1:** Wrap the `Group` switch in `BROKEApp` with `.transition(.opacity.combined(with: .scale(0.98)))` on each branch and `.motion(Motion.gentle, value: hasCompletedOnboarding || transactionStore.hadDataAtLaunch)`.
  - **M2:** The tab bar button calls `withMotion { selectedTab = tag }`.
    - The selected pill is an ink capsule with an icon and label, shared through `matchedGeometryEffect(id: "tabPill")`.
    - The other tabs are 48 pt icon circles.
    - Its background is `theme.glass` + `.ultraThinMaterial`, with a 1 pt ring and centred 24 pt from the bottom.
  - **M31:** `ContentView` applies `.toastHost()`.
  - Use `.preferredColorScheme(theme.preferredColorScheme)` and `.background(theme.bg)`.
- [ ] **Step 2: Build, then run on the simulator.** Check M1, M2 and M31: trigger M31 with a temporary preview button and remove it afterwards.
- [ ] **Step 3: Commit** `feat: C app shell with glass tab bar and toast host`

---

### Task 6: Home, rows and list mutations

**Files:**
- Modify:
  - `BROKE/Views/HomeView.swift`
  - `BROKE/Views/TransactionRow.swift`
  - `BROKE/Views/PendingReimbursementsCard.swift`
  - `BROKE/Views/TransactionListView.swift`
  - `BROKE/ViewModels/HomeViewModel.swift:90`
- Test: `BROKETests/MutationAnimationTests.swift`

**Interfaces:**
- Consumes: Tasks 2–5.
- Produces: `TransactionRow(transaction:, namespace: Namespace.ID)`. The row is the `matchedTransitionSource(id: transaction.id, in: namespace)` for M5.

- [ ] **Step 1: Write the failing guard test**

```swift
@Test func bulkImportStaysUnanimated() throws {
    let src = try String(contentsOfFile: #filePath.replacingOccurrences(of: "BROKETests/MutationAnimationTests.swift", with: "BROKE/Services/CSVImportService.swift"), encoding: .utf8)
    #expect(!src.contains("withMotion"))
}
```

- [ ] **Step 2: Restyle Home to board C "Home" and board E4.**
  - **Header:** a 46 pt mascot circle (or the "P" monogram for Normal) with `feedback.line` under the greeting (M30). The + button is the island accent circle and the `matchedTransitionSource(id: "add")`.
  - **Month switcher:** the pill month switcher drives `.monthSlide` on the hero and list via `.id(month)` (M3).
  - **Hero:** a `BezelCard` bento. Net is 50 pt, weight 800, tracking −0.045em, and uses `rollingNumber`. It sits on In and Out tiles.
  - **Banners and cards:**
    - Slip banner: an island button with the alert mascot (M10).
    - Reimbursement card: from Task 6 Step 3.
    - Scan progress: card with an 8 pt capsule bar (M11).
  - **Day sections:** shell + header + core with rows. Each row has `.liftTransition()`.
  - **Sticky header:** a glass pill (M12).
  - **Quota alert:** replaces `.alert` with a `BezelAlert` overlay defined inside `HomeView.swift` (M14).
  - **Sheets:** both become `smoothSheet` (M4, M5).
  - **Events:**
    - On appear, call `feedback.react(.open(Date()))`.
    - When the scan finds slips, call `.slipsFound(n)` and `.scanning`.
    - On a quota error, call `.quota`.
- [ ] **Step 3: Wrap the mutation sites (M6, M7, M15)**
  - `HomeViewModel.swift:90`: `withMotion { store.addTransaction(transaction) }`
  - `TransactionRow.swift:24,44`: `withMotion(Motion.snappy) { … updateTransaction … }`. These are the category changes (M9). The icon uses `CategoryIcon` with `.contentTransition(.symbolEffect(.replace))`.
  - `TransactionRow.swift:126`: `withMotion { deleteTransactionById }`, then `feedback.react(.deleted, …)`. The context menu gets `.contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 23))` (M8).
  - `PendingReimbursementsCard.swift:52`: replace `withAnimation` with `withMotion`, then `feedback.react(.paidBack(amount), …)`.
- [ ] **Step 4: Run the tests and the build.** Then check M3–M15 on the simulator. M13 is the system's, so only check that it hands off to M10/M11.
- [ ] **Step 5: Commit** `feat: C Home with animated list mutations and reactions`

---

### Task 7: Add / Edit transaction

**Files:**
- Modify: `BROKE/Views/AddTransactionView.swift` (1,065 lines; keep its state and save logic, replace the view tree)

**Interfaces:**
- Consumes: Tasks 2–4.
- Produces: `AddTransactionView` keeps its current initialisers. It reads `@EnvironmentObject var feedback: FeedbackCenter`.

- [ ] **Step 1: Restyle to board C "Add transaction", plus E7 (edit/review), E8 (paste), E9 (item dates) and E13 (income, transfer).**
  - Type uses `PillSegmented` (M16). Sections that depend on type are wrapped in `.liftTransition()`, with `.motion(Motion.spring, value: type)`.
  - Category grid: `CategoryIcon` tiles, 4 columns, expanding (M17). The stagger is `.animation(Motion.spring.delay(Double(i) * 0.02), value: isCategoryExpanded)`.
  - Whose money: capsule chips with a shared `matchedGeometryEffect` fill (M18). All `Toggle`s use `.toggleStyle(PillSwitchStyle())`.
  - Split items:
    - Add/remove rows use `.liftTransition()`.
    - The "X of Y" text uses `rollingNumber` (M19).
    - Show an "Add remaining (฿N)" dashed capsule when the sub-items sum is below the amount.
  - Paste sheet: `smoothSheet` from the "Paste a list" pill, with detents `[.medium, .large]` (M20). Gemini runs through `IslandButton(isBusy: isParsingSubText)`.
  - The date sheet uses `smoothSheet` from the date pill, `[.height(520)]` (M21).
  - "More details": a custom expand with a chevron rotation (M22), replacing `DisclosureGroup`.
  - Slip zoom: keep the `matchedGeometryEffect` and replace its `withAnimation(.spring(…))` calls with `withMotion` (M23).
  - Saving uses "Save transaction" `IslandButton` docked 28 pt from the bottom.
- [ ] **Step 2: Order the save (M6, Review Focus 2).**
  - `save()` calls `dismiss()` first. Then, on the next main-actor turn (`Task { @MainActor in … }`), it runs `withMotion { transactionStore.addTransaction(t) }` and `feedback.react(FeedbackCenter.savedEvent(for: t, monthExpenses: …), …)`.
  - `monthExpenses` = `transactionStore.getTransactions(byMonth:year:)` for t's month.
  - Edit does the same with `updateTransaction`.
- [ ] **Step 3: Build, then check M16–M23 and M6 on the simulator.**
- [ ] **Step 4: Commit** `feat: C add/edit transaction with animated form states`

---

### Task 8: Insights and category detail

**Files:**
- Modify: `BROKE/Views/AnalyticsView.swift` (restyle each existing struct in place; keep the helper functions from line 1037 on unchanged)

- [ ] **Step 1: Restyle to board C "Insights", plus E11 (category detail) and E12 (income, timing modes, sparklines).**
  - **Navigation:**
    - `MonthYearNavigator` becomes the pill switcher (M3).
    - `TypeFilterTabs` becomes `PillSegmented`.
  - **Summary:** `SummaryStatsBoard` becomes the bento with `rollingNumber`.
  - **Category breakdown chart:**
    - Its `SectorMark` uses `.foregroundStyle(item.category.color)`, with an inner radius of 0.72 and 1.5 pt angular inset.
    - The legend becomes 2-column pills with category-colour dots.
    - The chart gets `.motion(Motion.spring, value: chartDataSignature)`, so a type, one-off or month change re-angles the slices (M24).
  - **Bars:** trend and weekday bars are capsules, `bar` colour, with the current/peak bar in `accent`.
  - **Timing card:** "This month / Avg by day" becomes `PillSegmented`.
  - **Comparisons and annual:** perf and top lists use `CategoryIcon`. The yearly bills card is an accent core.
  - **Navigation pushes (M25):** each `NavigationLink` destination gets `.navigationTransition(.zoom(sourceID: id, in: ns))`, and its label gets `.matchedTransitionSource(id:in:)`.
  - **Category detail (M26):** the filter uses `PillSegmented` and rows use `.liftTransition()`.
  - **Under-average reaction:**
    - Condition: when the shown month is the current month and its total is below the mean of the previous 6 months from `expenseTotals(from:months:referenceDate:)`, call `feedback.react(.underAverage(percent:))` once per appear.
    - percent = round((1 − current/mean) × 100).
- [ ] **Step 2: Build, then check M24–M26 on the simulator.**
- [ ] **Step 3: Commit** `feat: C Insights with category-coloured animated charts`

---

### Task 9: Me, Welcome, photo access

**Files:**
- Modify:
  - `BROKE/Views/SettingsView.swift`
  - `BROKE/Views/WelcomeView.swift`
  - `BROKE/Views/RequestPhotoAccessView.swift`

- [ ] **Step 1: Restyle to board C "Me", plus E1/E2 (welcome, import error) and E3 (photo access).**
  - **Theme and appearance (M27):**
    - Theme is three bezel cards (Normal / Penguin / Dragon) with the mascot preview. Selecting one runs `withMotion(Motion.gentle) { theme.character = x }`.
    - Appearance uses `PillSegmented`, `.disabled(theme.character == .normal)` + `.opacity(0.4)`, with the caption "Normal is always dark".
  - **Import and export (M28):** both are island buttons. Import uses `isBusy`, and a result toast goes through `feedback`.
  - **Photo access:** its sheet becomes `smoothSheet` from the "Photo access" row (M28).
  - **Welcome:** the mascot sits in a 156 pt bezel circle. A CSV error shows as a warn `Eyebrow` card. M1 then hands off to the app.
- [ ] **Step 2: Build, then check M27 and M28 on the simulator in all 3 themes × Light/Dark.**
- [ ] **Step 3: Commit** `feat: C Me, Welcome and photo access`

---

### Task 10: Cleanup, motion audit, walkthrough

**Files:**
- Modify: `BROKE/Utils/AppTheme.swift` (delete the deprecated aliases from Task 1)
- Create: `docs/superpowers/plans/2026-12-05-c-machined-motion-audit.md` (the checklist result)

- [ ] **Step 1: Delete the aliases and build.** Expect it to compile with zero deprecation warnings. Fix any view that still uses an old token.
- [ ] **Step 2: Run the grep invariants.** Each must print nothing.

```bash
grep -rn "withAnimation(" BROKE --include=*.swift | grep -v "BROKE/Design/"
grep -rn "\.sheet(\|\.fullScreenCover(" BROKE --include=*.swift | grep -v "BROKE/Design/"
grep -rnE "\.animation\(\.(default|easeInOut|spring\(\))" BROKE --include=*.swift | grep -v "BROKE/Design/Motion.swift"
grep -rn "\.alert(" BROKE/Views --include=*.swift
grep -rn "withMotion" BROKE/Services
```

- [ ] **Step 3: Run the full test suite.** Expect all to PASS.
- [ ] **Step 4: Walk the simulator** (`iPhone 17 Pro`) through M1–M32 twice: once normally and once with Settings › Accessibility › Motion › Reduce Motion on.
  - Record pass/fail per row in the audit file.
  - Any visible cut, jump or flash counts as a fail. Fix it and re-check that row.
- [ ] **Step 5: Commit** `chore: remove legacy theme tokens, motion audit`
- [ ] **Step 6: Save a memo.** Write a short memo of what transferred from the HTML canvas to SwiftUI and what didn't (for example SMIL → `phaseAnimator`) to `~/Documents/Primary Vault/claude/memo/` as `YYYY-MM-DD_swiftui-smooth-motion-system.md`.
