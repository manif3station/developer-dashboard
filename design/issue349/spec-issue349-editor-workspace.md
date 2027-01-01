# Issue 349 - design conformance specification - Ada

Designer's half of the design conformance harness: the checkable properties of the agreed design, specified from the mock so Faye can build the harness against them.

Design of record: Proposal 1, Editor Workspace (proposal-1-editor-workspace.html), as published on branch design/issue303-editor-workspace at commit 7326657d6e9beaab56c82eeee0cc2bd76c4f9afa, path design/issue303/proposal-1-editor-workspace.html. Every value below was read from that mock, with two recorded exceptions: the rail tag texts, corrected under the issue 303 state-word ruling as noted in Region 1, and the block field colour, updated for the dark editor overlay as noted in Region 3. The machine-readable form of the rail specification is spec-issue349-rail.json in this folder.

This document now covers the whole page, in page order: top bar, left rail, centre column, and right guidance panel. The machine-readable form of the whole-page specification is spec-issue349-editor-workspace.json in this folder (the earlier rail-only file, spec-issue349-rail.json, is the same rail section on its own). Both forms are published on branch design/issue349-conformance-spec, under design/issue349/, so Faye reads them from origin.

## Region 1: left rail

Role: the section navigation rail. It lists every section of the page in emit order, marks each section's state, and is where a new user discovers HEAD.

Identification for the harness: the leftmost region of the three-column layout, identified by its role (the section list), not by the mock's class name. Mock selector for reference: nav.rail, inside .layout.

### Place in the layout

- Parent layout is a grid with three columns: 240px, 1fr, 270px. The rail is column 1, the leftmost, and the first of the three regions in order.
- The layout's minimum height is 640px.
- Responsive rule in the mock: at a viewport of 900px wide or less, the layout becomes a single column (grid-template-columns: 1fr) and the regions stack.

### Box properties

- Background: #1f2f42
- Text colour: #d7e1ec
- Padding: 16px top and bottom, 12px left and right (16px 12px)
- Box sizing: border-box

### Elements it carries, in order

1. One heading (h2): the text "Page sections - in page order", rendered uppercase by text-transform. Font size 12px, letter spacing 1px, colour #8fa6bd, margin 4px 8px 10px.
2. One intro paragraph: the text "Sections are emitted in this order: TITLE, ICON, HEAD, BOOKMARK, NOTE, STASH, HTML, then CODE1 upward." Font size 12px, line height 1.5, colour #a9bccd, margin 0 8px 12px.
3. Eight section entries, in emit order, listed in the table below. Nothing else is in the rail.

### Entry properties (all entries)

- Element: a link, displayed as a block.
- Font: Consolas, monospace, 14px. Colour #d7e1ec, no underline.
- Padding 8px 10px, border radius 4px, margin below 3px.
- Each entry carries three parts: the section name; a state tag floated right; and a one-line description under the name.
- Tag: font Arial, Helvetica, sans-serif, 11px, background #31465c, padding 2px 6px, border radius 3px.
- Description: displayed as a block, font Arial, Helvetica, sans-serif, 12px, colour #a9bccd, margin above 2px.

### The eight entries

| Order | Name | Tag | Description |
| --- | --- | --- | --- |
| 1 | TITLE | present | Already on this page: Developer Dashboard |
| 1 | TITLE | missing | The title of the page. |
| 2 | ICON | missing | An icon for the page - click to add it, Tab never creates it |
| 3 | HEAD | missing | Browser and search settings - click to add it, Tab never creates it |
| 4 | BOOKMARK | missing | The name this page is saved under. |
| 5 | NOTE | missing | A note kept with the page. |
| 6 | STASH | present and empty | Already on this page, empty |
| 6 | STASH | missing | Data the page keeps for its code to read. |
| 7 | HTML | missing | The visible page content. |
| 8 | CODE1 | missing | First code block, then CODE2, CODE3, CODE4 upward |

Update, issue 403 (16 December 2026) - the entry table also carries the missing-state lines for TITLE and STASH, the two entries the mock scene shows present. A missing TITLE serves "The title of the page." and a missing STASH serves "Data the page keeps for its code to read.", so the spec's table matches the served rail for those states as it already did for the other six.

Correction, 13 December 2026 - the tag texts above are corrected, and this is the one place where the specification departs from the mock's literal text. As ruled on issue 303 and recorded in the header of t/1107-editor-workspace-restyle.t, a chip's word is the state word. The mock's rail tags mixed state with requirement - Optional, Needed, Hidden today - which was my specification transcribing the mock without carrying that standing ruling; it was not the design's intent, and the built page's state words are right. The corrected tags are the state words: present (TITLE), present and empty (STASH), and missing for the other six entries. Whether a section is optional or needed stays where the design already carries it, in each entry's description line. Every other value in this specification stands as read from the mock.

### Two entries with different styling

- TITLE is the active entry: background #2273c2, text colour #fff, and its description colour is #dbeafe instead of the standard #a9bccd.
- HEAD's tag wears the standard tag style like every other entry's (issue 369: the earlier hidden-section exception, which coloured HEAD's tag #c0392b, is removed - an absent optional section is a fact, not a fault).

### What is exact

Colours are exact hex values. Geometry (the 240px rail column, padding, font sizes, letter spacing, radii, margins) is exact pixel values. Entry count, order, names and tag texts are exact. Description texts are as written in the mock.

## Region 2: top bar

Role: the page header bar - product name, page state, and the save action. Mock selector: .topbar. It sits above the three-column layout, full width, first on the page.

- Display flex, space-between, centred vertically. Background #16212e, text colour #fff, padding 14px 20px.
- Elements in order: a strong text "Developer Dashboard" at 17px; a span "- New page" at 13px in #b9c7d6; and one button on the right.
- Buttons, in order: Save page. Button style: text #fff, no border, padding 8px 14px, margin left 8px, border radius 4px, font size 13px. Save page background #2273c2.

## Region 3: centre column

Role: the page blocks themselves. Mock selector: .main. It is column 2 of the layout grid, the flexible 1fr column between the 240px rail and the 270px panel.

- Box: padding 20px, background #f7f9fb.
- First element: the introduction card (.welcome). Background #fff, border 1px solid #d5dde5 with a 4px left border in #2273c2, padding 14px 16px, margin below 16px. Its heading (h1, 19px, margin 0 0 6px) reads "Start a new page - here is what you actually have". Its paragraph (14px, line height 1.55, colour #435468, no margin) reads: "This blank editor contains only two blocks: a TITLE block and an empty STASH block. There is no HEAD, HTML or CODE1 block yet. HEAD, HTML and CODE1 are shown below in place, so you can add them in order. ICON, BOOKMARK and NOTE are in the section list."
- Then five blocks, in this order, and no others: TITLE (present), HEAD (missing), STASH (present), HTML (missing), CODE1 (missing).
- Block style: background #fff, border 1px solid #d5dde5, margin below 12px. A missing block instead has a dashed border, 1px dashed #2273c2, background #f4f9ff, and its head background is #e3eefb.
- Block head: flex, space-between, padding 10px 14px, background #edf2f7, bottom border 1px solid #d5dde5, font size 13px. The section name is in Consolas, monospace; the state text is #5a6d82.
- Block field: full width, no border, padding 12px 14px, Consolas, monospace, 13px, colour #e6edf3, transparent background, line height 1.55. Exception: the TITLE input is Arial, Helvetica, sans-serif, 15px, colour #1c2733.
- The blocks in detail:
  - TITLE, head state text "Present - the title of the page". Field: an input with the value "Developer Dashboard".
  - HEAD, head state text "Missing - never seeded by Tab, add it from the list". Field: placeholder text "Add a HEAD block here for the browser title and meta information. Most pages can leave it empty."
  - STASH, head state text "Present - empty, first line labels the block". Field: a textarea of 2 rows with the placeholder "This block is already here and empty."
  - HTML, head state text "Missing - needed for a first page". Field: placeholder text "Add an HTML block here and write what visitors will see. Start with a heading and a short paragraph - this is the main content of the page."
  - CODE1, head state text "Missing - optional, then CODE2 upward". Field: placeholder text "Add code blocks only if this page needs them. Pressing Tab seeds the next block in sequence, as explained under How Tab works."

Update, 14 December 2026 - the block field colour above is updated, and this is the second place where the specification departs from the mock's literal values. The mock drew the field colour #66788d on the block's white background, where it reads properly; the real editor field renders on the dark overlay surface (#1f2328, the editor stack), where #66788d reads at about 3.5 to 1 - the STASH text is the named harm in the 349 gate. The design's block field colour is now #e6edf3, the dark editor surface's own text colour (the overlay text colour the built editor already uses on that stack), which reads at 13.37 to 1 on #1f2328 and sits in the same family as the rest of that surface. Every other specified value stands as read from the mock.

## Region 4: right guidance panel

Role: guidance - the starting-point summary, the HEAD warning, and the Tab sequence. Mock selector: .side (an aside element). It is column 3 of the layout grid, 270px wide.

- Box: background #fff, left border 1px solid #d5dde5, padding 18px 16px.
- Text style: paragraphs and list items 13px, line height 1.55, colour #435468. Second-level headings (h2) 15px, margin 0 0 10px. Third-level headings (h3) 13px, margin 16px 0 6px. Lists: padding left 18px, margin 6px 0.
- Elements in order, nine in all:
  1. h2: "Getting started". On an existing page the heading reads "This page".
  2. The summary box (.check): background #eef6ee, border 1px solid #bcd8bc, padding 10px 12px, 13px, line height 1.5, margin below 12px. Text: "Your starting point: 2 blocks present (TITLE and STASH). ICON, HEAD, BOOKMARK, NOTE, HTML and CODE1 are not created yet." On an existing page the text reads "On this page: 7 blocks present (TITLE, BOOKMARK, NOTE, STASH, HTML, CODE1 and CODE2). ICON and HEAD are not created yet.", with the count, the present list and the missing list computed from the page as it stands.
  3. The warning box (.alert): background #fdf0ef, border 1px solid #e0b4b0, padding 10px 12px, 13px, line height 1.5. Text: "HEAD is easy to miss. The Tab key never creates a HEAD block. If your page needs a browser title or meta tags, add HEAD from the section list."
  4. h3: "How Tab works".
  5. A paragraph: "Tab seeds the next block in this sequence:"
  6. An ordered list of seven items: TITLE, BOOKMARK, NOTE, STASH, HTML, CODE1 and "CODE2, then CODE3 upward".
  7. A paragraph: "Every section named in the section list that is not on this page yet carries a purpose line there."
  8. h3: "How saving works".
  9. A paragraph: "This page cannot save yet. Add a BOOKMARK first - it names the page and where it is saved. After that, edits save automatically when you move out of the editor, and Save page saves straight away." On a saved, named or BOOKMARK-carrying page it reads "Edits save automatically when you move out of the editor, and Save page saves straight away."; on a skill page, "This is a skill page. Skill pages are read only, so edits here are not saved." Exactly one of the three ever renders.

## Page-level properties

- Body: no margin, font Arial, Helvetica, sans-serif, background #eef1f4, text colour #1c2733.
- Region order on the page: top bar, then the three-column layout (left rail, centre column, right guidance panel).

## Status

Whole-page specification complete: all four regions, in both forms, checked against the mock (see the report to Ryan for the check). Published on branch design/issue349-conformance-spec under design/issue349/, for Faye to read from origin.

Update, issue 368 (13 Dec 2026): updated to the approved after mock of the design loop pass 1 (design/issue368/after.html, branch design/issue368-after-mock) and carried on branch test/issue368-proposal-commentary-removal under design/issue349/, where the harness reads it in-tree. The note strip region is removed, the Self-contained section is removed from the guidance panel, and the HEAD alert and the Tab paragraph carry the after design's user-voice texts.

Update, issue 369 (13 Dec 2026): updated to the approved after mock of the design loop pass 2 (design/issue369/after.html, branch design/issue369-after-mock). The hidden_section_entry exception is removed: HEAD's missing chip is judged by the standard entry_tag_style like every other missing section's chip, and HEAD's entry state reads normal.

Update, issue 370 (14 Dec 2026): updated to the approved after mock of the design loop pass 3 (design/issue370/after.html, branch design/issue370-after-mock). The rail purpose lines for ICON, BOOKMARK and NOTE read "An icon for the page.", "A saved link that appears on the page." and "A note kept with the page." in place of the bare state restatement.

Update, issue 371 (14 Dec 2026): updated to the approved after mock of the design loop pass 4 (design/issue371/after.html, branch design/issue371-after-mock). The rail intro paragraph is the one order sentence; the sentence claiming the needed sections are marked is removed, with nothing in its place.

Update, issue 393 (14 Dec 2026): updated to the approved after mock of the design autopilot pass 12 (design/issue393/after.html, branch design/issue393-after-mock). The guidance panel's Tab paragraph closing sentence reads "Every section in the list on the left carries its own purpose line, so you can see what each one is for before you add it." - the claim that every section also carries an example or placeholder is removed, as no rail entry carries either.

Update, issue 378 (15 Dec 2026): updated to the approved after mock of the design loop pass 10 (design/issue378/after.html, branch design/issue378-after-mock). The welcome card's middle sentence names the missing sections in emit order under their true names - HEAD, HTML and CODE1 - where it named them out of order and called CODE1 by the name CODE. Nothing else in the paragraph or the specification changes.

Update, issue 373 (14 Dec 2026): updated to the approved after mock of the design loop pass 6 (design/issue373/after.html, branch design/issue373-after-mock). The top bar carries one button, Save page: the Preview button is removed, Preview and Play having been the same render action under two names, and Play stands outside this specification as the product chrome control it always was. The page script keeps its null-guarded lookup of the removed button.

Update, issue 375 (14 Dec 2026): updated to the approved after mock of the design loop pass 7 (design/issue375/after.html, branch design/issue375-after-mock). The welcome card paragraph closes with "The missing sections are shown below in place, so you can add them in order." - the self-narrating claim that the view shows the starting point honestly is removed, and the fresh install facts ahead of it stand untouched.

Update, composition (14 Dec 2026): this specification is the composed form of the issue 349 harness specification over the issue 373 master. Under the composition arbitration the top bar, left rail and right guidance panel take the master form, while the region order, the note strip and the centre column keep the branch form. This specification therefore retains the note strip region (Region 5 above): the issue 368 update above records that design pass, but its removal of the note strip does not stand in this composed specification, and the page's note strip assembly stands with it.

Update, issue 380 (15 Dec 2026): updated to the approved after mock of the design loop pass 11 (design/issue380/after.html, branch design/issue380-after-mock). The guidance panel gains its existing-page form: the heading reads "This page" and the summary reads "On this page: 7 blocks present (TITLE, BOOKMARK, NOTE, STASH, HTML, CODE1 and CODE2). ICON and HEAD are not created yet.", with the count, the present list and the missing list computed from the page as it stands. The fresh-install form's heading and summary stand untouched.

Update, issue 473 (16 Dec 2026): the note strip region (Region 5) and the note_strip entry in the page-level region order are removed from both forms of this specification, restoring the issue 368 position the issue 374 correction established. Ada's autopilot pass 14 established that the strip's return to the shipped page was merge residue from the issue 349 harness merge, whose result carried the section neither parent had; Ryan ruled the return residue, not a retention, so the removal re-applies and the records align to it. This update supersedes the composition update above, which retained the strip in this specification. The conformance checker follows the specification as it stands (issue 374): with the region gone from the specification it reports nothing for the strip, and its note-strip machinery stands gated on a specification carrying the region.

Update, issue 510 (17 Dec 2026): updated to the approved after design of the design autopilot pass 15. The guidance panel's Tab paragraph closing sentence reads "Each section that is not on this page yet carries its own purpose line in the list on the left, so you can see what it is for before you add it." - the issue 393 sentence claimed a purpose line for every section, and present sections say only "Already on this page", so the claim now names only the sections not on the page yet. Both views carry the one sentence; nothing else in the panel or the specification changes.

Update, issue 526 (17 Dec 2026): updated to the approved after mock of design pass 16 (design/issue526/after.html, branch design/issue526-after-mock). The welcome card paragraph closes with "HEAD, HTML and CODE1 are shown below in place, so you can add them in order. ICON, BOOKMARK and NOTE are in the list on the left." - the issue 375 sentence claimed the missing sections are shown below in place, but the centre stages placeholders for HEAD, HTML and CODE1 only, and ICON, BOOKMARK and NOTE are missing too and stand in the rail only. The fresh install facts ahead of it stand untouched.

Update, issue 592 (17 Dec 2026): Ada passes 17 to 21, composed after mock design/issue592-after-mock. The HEAD card reads "Most pages can leave it empty." in both views; the CODE1 card points to How Tab works by heading, not a direction; no left or right direction stands in the editor, the section list being named instead, since under 900px the rail sits below the centre; the fresh summary names the computed missing sections ("ICON, HEAD, BOOKMARK, NOTE, HTML and CODE1 are not created yet.") with singular, plural and none forms correct; and the existing-page intro says the section list carries the state of every section, on the page or not. Earlier update notes above are history and keep the sentences they recorded.

Update, issues 598 and 611 (18 Dec 2026): the missing HEAD entry reads click to add it and carries the pointer and underline affordance; CODE gaps are listed, long runs collapsed, CODE9999 the named maximum; the guidance closing sentence reads that each section not on the page yet carries a purpose line in the section list and long runs of code blocks share one, and the existing-page intro bounds its every-section claim at CODE9999. Earlier notes are history.

Update, issue 624 (18 Dec 2026): updated to Ada passes 25 and 26 (branch design/issue624-after-mock). The How Tab works ordered list ends "CODE2, then CODE3 upward" in both views, Tab seeding CODE3 upward rather than stopping at a bare CODE2. The present single-line TITLE, an input with its prefix stripped, reads "Present - the title of the page", and empty "Present - empty, the title of the page"; multi-line TITLE and every other block keep the first-line wording unchanged. Earlier notes are history and keep the sentences they recorded.

Update, issue 672 (19 Dec 2026), Ada passes 30 and 32 with Ryan rulings of 19 Dec 2026: the guidance panel ends with a final section, h3 "How saving works" and one state paragraph in the same styling, element 9 above in its three forms. Exactly one ever renders; nothing else in the panel changes. Earlier notes are history and keep the sentences they recorded.

Update, issue 708 (20 Dec 2026): trued up to issue 687 - a missing ICON reads "An icon for the page - click to add it, Tab never creates it" and, like missing HEAD, the missing ICON entry is click to add with the pointer and underline affordance; Tab never creates it. Nothing visible changes under issue 708; earlier notes are history and keep the sentences they recorded.

Update, issue 671 (20 Dec 2026), Ada pass 31: the blank introduction card claims only that this editor is blank, heading "Start a new page - here is what you actually have" and paragraph opening "This blank editor contains only two blocks", in every blank state, fresh or established with saved pages and no index. Nothing else changes; earlier notes are history and keep the sentences they recorded.

Update, issue 827 (22 Dec 2026), Ada autopilot pass 44: the existing-page intro reads "the section list carries the state of every section it lists, on the page or not." - the section list ends at the highest code block present on the page, so the earlier claim of coverage up to CODE9999 does not stand. Earlier notes are history and keep the sentences they recorded.

Update, issue 836 (24 Dec 2026): the How Tab works paragraph closes with "Every section named in the section list that is not on this page yet carries a purpose line there." This supersedes "Each section that is not on this page yet carries a purpose line in the section list; long runs of code blocks share one." The section list and all other guidance remain unchanged. Earlier notes are history and keep the sentences they recorded.
