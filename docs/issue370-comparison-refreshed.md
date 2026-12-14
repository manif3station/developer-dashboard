# Issue 370 - eyeball comparison, clean measure on the refreshed mock

Measured match, run by Maya (tester) on 14 Dec 2026 under
the eyeball rule: the mock design and the real product
render, screenshot against screenshot, must match at least
99 percent for the eyeball to discharge. This is the clean
measure that follows the interim accounting filed at
docs/issue370-comparison.md, whose record stands: the first
mock stood on a base two merges old, and every difference
there was accounted. Ada refreshed the mock onto the current
base (0997ed19), and this measure runs against that mock.

## The renders

- Built page: docs/images/issue370-built-editor-workspace.png -
  the Editor Workspace at the pair's branch head (the build
  09d562e3 with its comment correction at 1b971acb, which
  moves no rendering), captured by Peter through the browser
  route.
- Refreshed mock: docs/images/issue370-after-mock.png - Ada's
  refreshed after mock on the composed base, rendered by the
  same route.
- Both at one viewport: 1280 by 843. Captures on this branch
  at e0dff60b.

## The measure

Per-pixel comparison of the two renders: a pixel counts as
matching when every colour channel is within 16 of the mock's
(the exact-equality figure is given beside it).

- Whole page: 99.656 percent matching (99.632 percent at
  exact equality). Differing pixels: 3,710 of 1,079,040.
- Left rail: 100.00 percent - no differing pixels. The three
  purpose lines this ticket sets stand in the built rail
  exactly as the design carries them.
- Centre column: 100.00 percent - no differing pixels.
- Right guidance panel: 100.00 percent - no differing pixels.
- Top bar: 94.43 percent - all 3,710 differing pixels stand
  here, in one area: x 929 to 1260, y 14 to 44.

## The one differing region, accounted

The top bar's right-hand end carries the signed-in user's
name: the capture seat's login where the mock's static text
shows another name, as on issues 368 and 369. Buttons,
positions and styling are identical; it is a session artefact
of the capture, not a design difference, and it is the whole
of the measured difference.

## Position against the bar

The measured match, 99.656 percent, stands above the 99
percent bar, with the single differing region accounted as a
session artefact. No sub-bar region stands to go back as a
defect. Filed for Ada's check, routed through Ryan: her
verdict is recorded with this comparison when it lands, and
the eyeball discharges on it.
