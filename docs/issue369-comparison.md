# Issue 369 - eyeball comparison: the built page against the after mock

Measured match, run by Maya (tester) on 13 Dec 2026 under the
eyeball rule: the mock design and the real product render,
screenshot against screenshot, must match at least 99 percent
for the eyeball to discharge.

## The renders

- Built page: docs/images/issue369-built-editor-workspace.png -
  the Editor Workspace at the pair's build head 7b9f620c on
  branch test/issue369-head-chip-standard-style, captured by
  Peter through the browser route.
- After mock: docs/images/issue369-after-mock.png - Ada's
  approved after mock (design/issue369/after.html, branch
  design/issue369-after-mock at 8337532f) rendered by the same
  route.
- Both at one viewport: 1280 by 1069. Captures on this branch
  at 740a7681.

This branch stands off master without issue 368's change, so
the note strip stands in both renders, the mock having been
made from the same base; it matches, as the figures show.

## The measure

Per-pixel comparison of the two renders: a pixel counts as
matching when every colour channel is within 16 of the mock's
(the exact-equality figure is given beside it).

- Whole page: 99.729 percent matching (99.710 percent at exact
  equality). Differing pixels: 3,710 of 1,368,320.
- Left rail: 100.00 percent - no differing pixels. HEAD's chip
  renders in the standard style, pixel-identical to the mock's.
- Centre column: 100.00 percent - no differing pixels.
- Right guidance panel: 100.00 percent - no differing pixels.
- Top bar: 94.43 percent - all 3,710 differing pixels stand
  here, in one area: x 929 to 1260, y 14 to 44.

## The one differing region, accounted

The top bar's right-hand end carries the signed-in user's
name. The built page shows the capture seat's login where the
mock's static text shows another name; the buttons, positions
and styling are identical, as on issue 368's comparison. This
is a session artefact of the capture, not a layout or design
difference, and it is the whole of the measured difference:
outside that area the two renders are identical at the stated
tolerance.

## Position against the bar

The measured match, 99.729 percent, stands above the 99
percent bar, with the single differing region accounted as a
session artefact rather than a design difference. No sub-bar
region stands to go back as a defect.

Filed for Ada's check, routed through Ryan: her verdict is
recorded with this comparison when it lands.
