# Issue 371 eyeball comparison - an accounting

Filed by Maya (tester) on 14 Dec 2026, from Peter's capture pair on this
branch at b0c32de1: the built page at the composed head 3b47ced5
(1280 x 810) and the after mock rendered (1280 x 1069).

This filing is an accounting, not a percentage verdict: the mock artefact
is stale by three merges, so a whole-page measure against it would judge
the base drift, not this change. The pattern is the one issue 370's first
pass met, and the discharge route is the same - the designer refreshes
the mock onto the composed base, the capture pair is retaken, and the
clean measure follows.

## Issue 371's own ground stands clean

- The mock's intro paragraph (design/issue371/after.html) is exactly the
  one order sentence: "Sections are emitted in this order: TITLE, ICON,
  HEAD, BOOKMARK, NOTE, STASH, HTML, then CODE1 upward." The marked
  sentence occurs nowhere in the artefact (0 occurrences).
- The built page's intro at 3b47ced5 is the same one sentence, pinned by
  t/1132 test 3 at this head, and Peter's capture note records the fix
  standing in the render.

## The accounted remainder: the mock's base drift

The after mock was drawn from a base three merges behind the built page.
Evidence from the artefact itself:

- It still carries the note strip (editor-note present, 4 occurrences) -
  removed by issue 368.
- Its guidance alert reads "HEAD is hidden today" (1), where the built
  page carries 368's user-voice text ("HEAD is easy to miss", 0 in the
  mock).
- It still carries the Self-contained section (1) - removed by 368.
- HEAD's chip still wears the alert style (editor-rail-state-alert, 2) -
  standardised by issue 369.
- Its rail purpose lines are the pre-370 text ("Not on this page yet",
  1) and none of 370's three lines ("An icon for the page", 0).

The height difference (810 against 1069) stands in the sources, as
Peter's capture note records: the mock carries its Proposal 1 banner
and a longer guidance column from that older base.

## The session artefact

The top bar, compared unshifted: 3,710 differing pixels, bounding box
x 929-1260, y 14-44 - the signed-in user name, the capture seat's login
against the mock's static name. The same count and box as every prior
round; a session artefact, not a difference in the design.

## What discharges this eyeball

A refreshed mock on the composed base and a retaken capture pair, then
the measured comparison at the 99 percent bar, as issue 370's eyeball
was discharged. The designer's check is recorded through the manager.
