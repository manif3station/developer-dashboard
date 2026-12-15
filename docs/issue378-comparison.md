# Issue 378 - eyeball comparison (accounting)

Pair: docs/images/issue378-built.png (the page at 1b11eb88,
1280 x 1090) and docs/images/issue378-after-mock.png (Ada's
after mock at 7812b457, 1280 x 1069). The heights differ by
21 px following each page's own content; neither frame was
adjusted. The built page was verified against the t/1141 pin
word for word before capture.

## The ticket's ground

The welcome card's heading and the paragraph through the
corrected sentence measure 100.0 percent identical between
the two renders (per-pixel, tolerance 16 per channel, the
two frames aligned within 2 rows). The sentence "There is
no HEAD, HTML or CODE1 block yet." stands verbatim in both.

## Why no whole-frame percentage discharges this pair

The mock artefact predates the intervening design passes,
proven from the artefact itself:

- Its top bar carries the Preview button, removed by issue
  373; the built bar carries Play and Save page alone.
- Its welcome paragraph closes with the pre-375 text "This
  view shows that starting point honestly, then shows the
  missing sections in place so you can add them in order.",
  where the built page carries issue 375's closing sentence.
  The 21 px height difference follows this text.
- Its note strip stands at the head of the page, where the
  composed built page carries the strip below the workspace.
- Its user name reads "root" against the capture seat's
  "tester", and the built frame carries the seat's session
  bar, which the mock lacks.

The two frames are structurally offset by those items, so
they share no single alignment. The discharge route is the
standing one: the mock refreshed onto the composed base,
the pair retaken, and the clean measure filed in the same
pass.

Measured by Maya, 15 Dec 2026.
