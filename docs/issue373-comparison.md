# Issue 373 eyeball comparison - first filing, an accounting

Captures: docs/images/issue373-built.png (the built editor at
997776d1) and docs/images/issue373-after-mock.png (Ada's after
mock, design/issue373/after.html), both 1280 wide. Built page
1280x810, mock render 1280x1069.

## 373's own ground: the top bar

The bar is the ticket's whole subject, and it matches the mock.
Read side by side, both bars carry the product name and
"- New page" at the left and, at the right, the Play button
then the Save page button then the user name - no Preview
button in either. Measured on rows 0 to 58 (the bar itself,
above the mock's note-strip edge):

- Background identical: #16212e sampled at the same points in
  both renders.
- Title and buttons region (x < 1020): 91 differing pixels of
  60,180 at exact equality - 99.85 percent identical, the
  differences being glyph-edge anti-aliasing on the title and
  button text. The buttons stand at the same positions in both.
- User name region (x >= 1020): 2,777 differing pixels - the
  session artefact. The capture seat is signed in as "tester";
  the mock carries its static "root", with the icon glyph
  beside each. Not a defect, as on every pass of this loop.

## Why no whole-page percentage is filed

The after mock artefact is stale by the whole design loop,
proven from design/issue373/after.html itself: the note strip
is present (editor-note, 4 occurrences, and its gold-edged
band is visible directly under the mock's bar, rows 59 to 60
of the capture, where the built page has its workspace edge);
the guidance alert reads "HEAD is hidden today"; the
editor-rail-state-alert rule stands (2 occurrences); the rail
purpose lines read "Not on this page yet" with "An icon for
the page" absent; the rail intro claims the needed sections
"are marked"; and the Tab paragraph carries the pre-393
"example or placeholder" claim. Every one of those states was
superseded by a merged ticket (368, 369, 370, 371, 393). A
whole-page percentage against this base would dress that
drift as differences on 373, whose ground is clean in the
artefact itself: the mock's bar carries no Preview button
element (the text ">Preview<" appears 0 times; the one
editor-preview-button occurrence is the script's guarded
lookup, which the design keeps).

## The discharge route

As on 370 and 371: Ada refreshes the mock onto the composed
base, Peter retakes the pair, and the clean measure is filed
as the second comparison. The interim record is this
accounting.
