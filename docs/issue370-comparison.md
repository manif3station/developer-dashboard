# Issue 370 - eyeball comparison: the built page against the after mock

Measured by Maya (tester) on 14 Dec 2026 under the eyeball
rule. This comparison does not return a clean percentage, and
this document says why, with every difference accounted: the
mock does not stand on the current base. The discharge
decision rests with Ryan and Ada on this accounting; a
refreshed mock would give the clean measure the rule
intends, and the accounting stands either way.

## The renders

- Built page: docs/images/issue370-built-editor-workspace.png -
  the Editor Workspace at the pair's build head 09d562e3 on
  branch test/issue370-rail-purpose-lines, captured by Peter
  through the browser route. 1280 by 843.
- After mock: docs/images/issue370-after-mock.png - Ada's
  after mock (design/issue370/after.html, branch
  design/issue370-after-mock) rendered by the same route.
  1280 by 1069.
- Captures on this branch at f00fe7ad.

## Why the heights differ: the mock's base is two merges old

The mock file itself carries the proof. Its text still
contains the note strip (removed from the product under
issue 368), the guidance panel's Self-contained section
(removed under 368), the panel's old alert wording ("HEAD is
hidden today", rewritten under 368), and HEAD's chip in the
alert red (removed under issue 369). The mock was drawn from
the built page as it stood before those two merges and was
not refreshed onto the new base. The strip alone stands 195
rows tall in the mock's render, which is the height
difference and the vertical offset of everything below it.

## The aligned measure

Aligning the two layouts at the strip's height (the mock's
layout begins 195 rows lower), the layout regions compare:

- Left rail: 98.66 percent matching. Its differing pixels
  stand in two bands only: a seven-row seam at the layout's
  top edge (the strip's lower border against the built
  page's layout edge), and HEAD's chip - standard in the
  built page, red in the mock, which is issue 369's settled
  change standing in the product's favour.
- Centre column: 98.43 percent. Its differing pixels are two
  thin bands in the HTML block's text rows; cropped and read
  side by side, the visible content is word-for-word the
  same - rendering drift in the static mock, not a content
  difference.
- Right guidance panel: 74.23 percent. The bulk of all
  differing pixels stands here, and it is issue 368's settled
  change set: the mock's panel carries the old alert wording,
  the Self-contained section and the old Tab paragraph, all
  removed or rewritten in the product under 368.
- Top bar: as on 368 and 369, the whole difference is the
  signed-in user name, the capture seat's login against the
  mock's static name - a session artefact.

## Issue 370's own ground

The three purpose lines this ticket changes stand identical
in both renders: the mock carries each verbatim ("An icon
for the page.", "A saved link that appears on the page.",
"A note kept with the page."), the built rail shows each in
its entry, and no differing pixel band stands on any of the
three entries. No difference between the renders is caused
by this ticket's change.

## Position against the bar

Every difference between the renders is accounted by a
named, already-merged change (368's panel and strip, 369's
chip), the strip's seam, rendering drift, or the session
artefact - none by issue 370. But the mock does not stand on
the current base, so a single match percentage against it
would not mean what the rule intends it to mean. Filed for
Ada's check, routed through Ryan: either the mock is
refreshed onto the current base and the measure re-runs
clean, or this accounting is accepted as the comparison of
record.
