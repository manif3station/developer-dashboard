# Issue 302 - layout proposals - Ada

Final drafts, revised 12 Dec 2026 against Marco's investigation findings as routed by Ryan. These supersede the first drafts, which were built on the earlier seven-section summary and are corrected below where that summary was wrong.

## Files

- proposal-1-editor-workspace.html - Proposal 1: Editor Workspace. Permanent section rail in emit order, blocks in the centre showing the real starting point and the missing sections as addable, guidance panel on the right.
- proposal-2-guided-steps.html - Proposal 2: Guided Steps. One column, numbered steps starting from the real blank state, full section order shown at the top, required and optional marked.
- proposal-3-tabbed-files.html - Proposal 3: Tabbed Files. Sections as tabs in emit order, one section at a time, page overview underneath with the real state of every section.

## Alignment with Marco's findings, point by point

1. Fresh install, no saved page: the blank editor is exactly two blocks, a TITLE block (title Developer Dashboard) and an empty STASH block. No HTML, HEAD or CODE section exists in the blank page.
   - All three drafts now state this as the starting point, show TITLE as present and STASH as present and empty, and show HTML, HEAD and CODE1 as missing and addable, not as existing empty boxes. This corrects the first drafts, which wrongly showed all sections as present empty blocks.

2. Full section model, in emit order: TITLE, ICON, HEAD, BOOKMARK, NOTE, STASH, HTML, then CODE1 upward. Blocks are labelled from the first line's directive.
   - All three drafts now use this order as their primary list, rail, step order and tabs. ICON, BOOKMARK and NOTE are included, not only the original seven. Code is shown as CODE1 upward, with CODE2, CODE3 and CODE4 as the following examples.

3. Tab seeds the next block in the sequence TITLE, BOOKMARK, NOTE, STASH, HTML, CODE1, CODE2. HEAD is never seeded and never mentioned in the editor, so a new user cannot discover it exists.
   - All three drafts state the Tab sequence in full, name HEAD explicitly in the main list, and mark it as hidden today. Each proposal provides a named way to add HEAD (rail entry, explicit step, own tab).

4. The only guidance today is one hint line about blocks and Tab. Nothing names a section's purpose, shows an example, or offers a placeholder.
   - All three drafts give every needed section a purpose line, a placeholder or example wording, and state whether it is present, empty, missing, needed or optional.

5. The editor markup and styling live entirely inline in the page; there is no external editor stylesheet.
   - All three drafts are single self-contained HTML files with all styling inline in the page and no external stylesheet, matching that constraint. Each draft also says so on the page.

Marco's evidence, as routed: a real run on a fresh empty home, response 200 at 23,467 bytes, only a config file created. I have not re-run that myself; the drafts are aligned to his reported findings, which Ryan routed to me as the investigation of record.

## Difference in one line each

- Proposal 1 is the fullest editor layout and the widest build change.
- Proposal 2 is the most guided and the lowest build cost.
- Proposal 3 is the closest to a code editor in feel, at a medium build cost, and depends on users being comfortable with tabs.

## Status

Final drafts ready for Michael to choose from, through Ryan. No product code, no implementation branch, as instructed for this phase.

## Decision - 12 Dec 2026, via Ryan

Michael has chosen Proposal 1, Editor Workspace. It is the design of record on issue 302, and the workflow has started from it: the tester writes the failing tests first against the criteria Ryan has put on the ticket, then implementation follows the usual path.

Open point settled by Ryan and recorded on the ticket: ICON, BOOKMARK and NOTE are rail-only; HEAD, HTML and CODE1 are the centre-addable set. Checked against proposal-1-editor-workspace.html on receipt: ICON, BOOKMARK and NOTE appear only in the rail, and the centre addable blocks are HEAD, HTML and CODE1 (TITLE and STASH are centre blocks because they are already present on a fresh page, not because they are addable). The chosen draft already matches the settled point, so no change to the draft was needed.

Ada's part on issue 302 is complete. No further step until Ryan gives one.
