# Issue 350 - Editor Workspace: the comparison at the corrected head

Tester: Maya. Refreshed 13 Dec 2026. This comparison supersedes the
first one filed on this branch; the built half is a new capture.

The pair:

- Built: Peter's capture of the new blank Editor Workspace page at the
  corrected head 3eadb1e9 (fix/issue350-editor-workspace), shot through
  the browser skill and filed on this branch at
  docs/images/issue350-built-editor-workspace.png (1920 x 1177).
- Mock: the chosen Proposal 1 mock, branch design/issue303-editor-workspace
  at 7326657d, file design/issue303/proposal-1-editor-workspace.html;
  rendered capture filed on this branch at
  docs/images/issue350-mock-editor-workspace.pdf.

Verification behind this comparison: the corrected head is PROVEN on
the gate the ticket states - the 349 conformance harness (t/1124)
stands at 26 differences against 56 at master, of which 25 are the
pre-existing remainder recorded on issue 349 and one is the Play
restoration below; t/1107 and t/08 pass whole; t/03's Play tests pass.

## What now matches, region by region

Left rail: the full heading "Page sections - in page order"; the
emit-order intro paragraph; the eight entries in emit order carrying
the state-word tags (present, missing, present and empty for STASH,
HEAD's tag in red) and the mock's state-line descriptions, word for
word; TITLE active; no Add HEAD button - a missing HEAD's own entry
is the link that adds it.

Topbar: "Developer Dashboard - New page" with Preview and Save page
buttons. The furniture row that stood under the old bar (the
share/bookmark line, the address and date line, the H mark) is gone
from the editor page.

Centre: the welcome card in the mock's words; no hint line under it;
the blocks in emit order - TITLE (head carrying "Present - first
line labels the block"; body the mock's single-line light input),
HEAD missing (dashed block, "Missing - never seeded by Tab, add it
from the list", the mock's placeholder text), STASH, HTML missing
("Missing - needed for a first page", the mock's text), CODE1 missing
("Missing - optional, then CODE2 upward", the mock's text). Every
block head carries its state span.

Right panel: "Getting started"; the starting-point box in the mock's
words; the HEAD alert before "How Tab works", in the mock's words;
the Tab sequence as an ordered list; the closing paragraph; the
Self-contained section. The extra labelling paragraph is gone.

Note strip: built, carrying the mock's heading and its three
paragraphs (what it changes, what it keeps, cost or risk) word for
word.

## The remaining differences

1. Play stands in the topbar between Preview and Save page, and the
   bar also carries the user name and the logout link. The mock
   draws two buttons and neither. Play and the logout link are
   function, restored inside the new topbar by Ryan's ruling on this
   verification (13 Dec 2026); the difference is that ruling made
   visible, recorded here rather than counted as a defect.
2. The note strip stands directly under the topbar; the mock draws
   it at the foot of the page, below the three-column layout. Its
   content is the mock's, complete.
3. The STASH block's body remains the product's dark block editor
   (first line "STASH:"), where the mock draws a light two-row
   textarea. The TITLE block, whose tall dark editor was the
   first comparison's centre finding, now matches the mock's light
   input; the present STASH block keeps the product's editor
   treatment.
4. The rail tags read in the lower-case state words (present,
   missing, present and empty) where the mock's chips are
   capitalised. The words themselves are the vocabulary ruled on
   issue 303 and corrected in the issue 349 specification; only the
   case differs from the mock's literal text.

Refreshed by Maya, 13 Dec 2026. The merge on this item waits on the
product owner's word on this comparison.
