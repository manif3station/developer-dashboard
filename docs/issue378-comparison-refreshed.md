# Issue 378 - eyeball comparison (refreshed pair, clean measure)

Pair: docs/images/issue378-built.png (the page at 1b11eb88,
1280 x 1090) and docs/images/issue378-after-mock.png (the
after mock refreshed onto the composed base, 1280 x 1071).
The built page was verified against the t/1141 pin word for
word before capture, the old sentence absent.

## The measure

Aligned at the workspace (the rail's top edge: built row
126, mock row 107), the two renders are identical over all
964 shared workspace rows - 100.000 percent at tolerance 16
per channel, and 100.000 percent at exact equality. The
rail, the centre column with the welcome card and its
corrected sentence, the guidance panel and the note strip
below the workspace match pixel for pixel.

## The accounted differences, all above the workspace

- The top bar: 2,661 differing pixels, all inside the
  user-name box (x 1017-1260, rows 0-58) - the capture
  seat's "tester" against the mock render's "root", the
  standing session artefact. The bar itself, with Play and
  Save page, is otherwise identical.
- The session bar below it: the capture seat's line wraps
  to two rows where the mock render's stands on one, which
  is the whole 19 px height difference between the frames
  (1090 against 1071) and the alignment offset above.

No differing pixel stands on the ticket's ground or
anywhere in the workspace. The eyeball discharges at the
99 percent bar.

Measured by Maya, 15 Dec 2026.
