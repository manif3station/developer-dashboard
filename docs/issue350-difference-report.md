# Issue 350 - Editor Workspace: built page against the Proposal 1 mock

Tester: Maya. Date: 13 Dec 2026.

The pair:

- Built: Peter's capture of the new blank Editor Workspace page on the staged
  instance (seat dd-i350b, master 1a610aaf6), 1920 x 959, filed on this branch
  at docs/images/issue350-built-editor-workspace.png.
- Mock: the chosen Proposal 1 mock, branch design/issue303-editor-workspace at
  7326657d, file design/issue303/proposal-1-editor-workspace.html; rendered
  capture filed on this branch at docs/images/issue350-mock-editor-workspace.pdf.

Judged region by region, left rail first. Wording in quotes is read from the
two pages themselves.

## What matches

- Three-column structure with a dark blue left rail, centre blocks and a right
  guidance panel.
- Rail entries stand in emit order in both: TITLE, ICON, HEAD, BOOKMARK, NOTE,
  STASH, HTML, CODE1.
- TITLE is the highlighted active entry in both; the HEAD tag is red in both.
- The welcome heading is identical, and its paragraph differs by one wording
  only ("so you can add them in order" in the mock, "so they can be added in
  order" in the built page).
- The Tab sequence is identical in both: TITLE, BOOKMARK, NOTE, STASH, HTML,
  CODE1, CODE2.
- Both right panels carry a green starting-point box and the HEAD alert box.

## Left rail

1. Heading shortened. Mock: "Page sections - in page order". Built:
   "PAGE SECTIONS" - the "- in page order" part is missing.
2. The mock's intro paragraph is missing from the built rail: "Sections are
   emitted in this order: TITLE, ICON, HEAD, BOOKMARK, NOTE, STASH, HTML, then
   CODE1 upward. The ones a new user needs are marked."
3. Tag vocabulary differs. Mock tags: Present, Optional, Hidden today,
   Needed. Built tags: present, missing, present and empty. In particular
   HEAD is "Hidden today" in the mock and "missing" in the built page, and
   HTML is "Needed" in the mock and "missing" in the built page.
4. Every entry's small description differs. The mock's are state lines; the
   built page's are purpose lines:
   - TITLE - mock: "Already on this page: Developer Dashboard". Built: "The
     page title, shown in the browser tab and at the top of the page."
   - ICON - mock: "Not on this page yet". Built: "A small image that stands
     for the page in lists and menus."
   - HEAD - mock: "Browser and search settings - add it here, Tab never
     creates it". Built: "Browser and search settings for the page. Tab never
     seeds it, so it is added from this rail."
   - BOOKMARK - mock: "Not on this page yet". Built: "A saved link the page
     offers to its readers."
   - NOTE - mock: "Not on this page yet". Built: "A short note that travels
     with the page."
   - STASH - mock: "Already on this page, empty". Built: "Data the page keeps
     for its own features."
   - HTML - mock: "Not on this page yet - the visible page content". Built:
     "The visible content that visitors read on the page."
   - CODE1 - mock: "First code block, then CODE2, CODE3, CODE4 upward".
     Built: "The first of the code blocks the page runs, in running order."
5. The built rail carries an "Add HEAD" button under the HEAD entry. The mock
   has no such button; its HEAD entry is the link itself.

## Topbar

6. Mock: "Developer Dashboard - New page", with Preview and Save page buttons
   at the right. Built: "Developer Dashboard - Page editor", and no Preview
   or Save page buttons in the bar.
7. The built page carries a furniture row under the topbar that the mock does
   not have: the copy/share/bookmark line, the user, address and date line,
   Play, and the H mark.

## Centre

8. The built page adds a hint line under the welcome panel that the mock does
   not carry: "Each bookmark section is edited as its own block. Press Tab
   inside a block to start the next section."
9. Block heads: every mock block head carries a right-hand state span -
   "Present - first line labels the block", "Missing - never seeded by Tab,
   add it from the list", "Present - empty", "Missing - needed for a first
   page", "Missing - optional, then CODE2 upward". The built TITLE head
   carries no state span.
10. TITLE block body: in the mock it is a single-line light input holding
    "Developer Dashboard". In the built page it is a tall dark editor area
    (near-black, about 500px tall in the capture) whose first line reads
    "TITLE: Developer Dashboard".
11. Missing blocks: the mock shows HEAD, HTML and CODE1 in the centre as
    dashed-border placeholder blocks in emit order - HEAD after TITLE, then
    STASH, HTML, CODE1 - each with its placeholder text. In the built capture
    the centre below TITLE shows only the STASH block head at the bottom
    edge; the missing-section placeholders do not appear within the captured
    page height, displaced by the tall TITLE editor. Judged on the filed
    capture; the page continues below the frame.

## Right panel

12. Heading: mock "Getting started"; built "How block editing works".
13. Starting-point box text differs. Mock: "Your starting point: 2 blocks
    present (TITLE and STASH), the rest are not created yet." Built: "Your
    starting point: this page carries 2 of the 8 sections; the rail on the
    left shows the state of each one."
14. The built panel adds a paragraph the mock does not carry: "Every block is
    labelled from the first line: the first line carries the section
    directive, and the lines below it are the content."
15. Order differs: the mock puts the HEAD alert before "How Tab works"; the
    built panel puts it after.
16. "How Tab works" is an ordered list in the mock and inline prose in the
    built panel; the sequence itself is the same.
17. Alert text differs. Mock: "HEAD is hidden today. The Tab key never creates
    a HEAD block and nothing in the editor mentions it. In this proposal HEAD
    is named in the section list, so a new user can discover and add it."
    Built: "HEAD is hidden today. The Tab key never creates a HEAD block, and
    without the rail nothing would mention it. Here HEAD is named in the
    section list, so it can be discovered and added."
18. Absent from the built panel: the mock's closing paragraph after the Tab
    list ("That replaces the single hint line that is the only guidance on
    the page today...") and its "Self-contained" section.

## Bottom

19. The mock's bottom note section ("Note - Proposal 1: Editor Workspace -
    what it changes, what it keeps, cost or risk") is a proposal annotation,
    not a product element; no built counterpart is expected. Carried here so
    the comparison is complete, with that reason.

Report filed by Maya, 13 Dec 2026. The merge on this item waits on the
product owner's word on this comparison.
