# Real card art in the Cards tab (short design)

Status: approved by owner 2026-12-11 (layout A).

## Why

The owner wants to recognise the right card quickly at the till, and wants the tab to look better. Today every card is drawn as the same navy gradient, in both the answer card and the promo list.

## What

- The six existing cards show their real card art.
- The art comes from the owner's file `~/Downloads/checkdi_creditcards.csv` (column `image_path`, images hosted on app.bot.or.th):

  | Card in app | CSV card id |
  |---|---|
  | UOB One Credit Card | 144 (the MC and VS images are the same file) |
  | UOB Preferred Platinum | 159 |
  | CardX Up2Me | 19 |
  | CardX JCB Platinum | 18 |
  | KBank Titanium Mastercard | 141 |
  | KTC Digital Platinum Mastercard | 62 |

- **Layout A (owner's pick, 2026-12-11):**
  - The answer card face becomes the real art, full width at 1.586:1, with nothing drawn over it.
  - The card name, rate, detail and cap bar sit under the art, as in mockup A.
- **Promo list:** the card header and the inactive-card rows use the same art as the thumbnail, in place of the navy one.
- **Cards with no art** (any card added later): keep today's navy gradient face and thumbnail, unchanged.

## Approaches considered

- **A: full-width art.** Chosen by the owner.
- **C: upright art beside the rate.** Rejected by the owner.
- **B: rate over the art.** Dropped because portrait cards leave no room for text over the art.
- **The owner picks a photo per card in the app.** Not wanted: the owner supplied the images instead.

## Decisions (builder's calls, owner can overrule)

- **Images are prepared once and committed as asset catalog image sets**, named `card_<slug>`:
  - Portrait art (the 4 UOB and CardX cards) is rotated 90° to landscape, so the code shows one orientation. This means the logos read sideways, which the owner accepted with A.
  - KTC's art has transparent areas, so it is flattened onto white.
  - Every image is resized to at most 1000 px wide.
  - KBank's source is only 303×205 px, so it will look soft at full width. It stays as is unless the owner finds a larger image.
- **Card-to-art mapping** is a fixed lookup from the card's normalised name to the asset name, in one place next to `CreditCard`. A card whose name is not in the map has no art and falls back to the navy face.
- **Answer model:** `CardAnswer` gains an optional asset name, so `CardAnswerView` knows which art to draw.
- **Not in scope:** the Home cheat-sheet card, letting the owner pick art in the app, and downloading art at runtime.
- **Copyright:** the art is bank material. It is fine in a personal build but must come out before any App Store release.

## Tests

- Unit test: each of the six seed card names resolves to an asset name, and `UIImage(named:)` finds that asset in the app bundle.
- Unit test: an unknown card name resolves to no art.
- Unit test: `CardAnswer.make` carries the top card's art name.
- Visual check on the simulator, launched with `-promoAutoFetchDisabled YES`.
