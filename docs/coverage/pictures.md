# Coverage units: pictures

Verified at master 413db3b919bfe2d4adf488d94d43397033caefbd (issue 555
AC2). The old denominator of 30 is withdrawn: no list stood in tree, and it
contained a picture of removed behaviour. By one standard - a distinct
visual state a guide describes - the denominator is 44 user-facing
pictures. This file is the list. 100 percent is not claimed.

## Counting rules

- Diagrams count as pictures, and are named as diagrams.
- Excluded by name: `tests.png` (maintainer only), `docs/assets/banner.png`
  (README and Home banner, not a product state), `docs/assets/logo.svg`
  (no references).
- A picture of behaviour that no longer exists is not present; it is a
  missing unit with the false file removed.
- A stale picture is named stale, not credited as current.
- Pending pull request pictures are named pending, never credited to
  master. A picture of a different surface does not close a unit.
- Every screenshot keeps a session note beside it saying what was run,
  where, and what is volatile. No picture is faked, composited from a
  different state, or taken from a fixture that did not show the state.

## The count

44 units. After PR 570 (false hint removal) and this pass: 26 current,
1 stale, 17 missing. PR 565 pending would close the workspace session
(27 current, 16 missing) and adds a restart task board that was not in
the 44; counting it honestly would make 45, which is a decision for the
final re-enumeration, not a quiet edit here. PR 568 redraws the six
diagrams and changes no count.

## Diagrams (6, present; redraw pending in PR 568)

collector-flow, docker-compose, env-layers, namespacing-map,
runtime-lifecycle, skills-flow. No session notes: they are drawings,
not sessions, and PR 568 carries their generator.

## Screenshots present and current (20)

api, collector-list, csvq, docker, doctor, editor-phone,
editor-top-chrome, editor-workspace, embedding, helper-login, init,
mac-system-menu-failed, mac-system-menu-open, page (alt text corrected
in this pass: built-in provider pages, not starter pages), ps1,
ps1-extended (this pass, Linux, real indicators), rendered-page,
runtime-error, skills, source-view (this pass, Linux, raw route body).

## Stale (1)

- serve: the session shows host 0.0.0.0 where the current default is
  loopback. Recapture queued on a clean Linux home; until then it is
  not credited as current, whatever its caption says.

## Missing (17), each adjudicated

Hardware or service blocked (5):

1. Mac menu tooltip - the replacement for the false
   mac-system-menu-hint picture, which showed the submenu issue 550
   removed. PR 570 removes the reference, the file and its session
   note. Capture gated on a Mac rig running the current helper.
2. Mac Option-click detail window - same Mac rig gate.
3. Mac menu collecting and not-started buckets - same Mac rig gate,
   with collectors staged in those states.
4. Windows PowerShell prompt - ps1.png is a Unix terminal. Gated on a
   Windows rig with Strawberry Perl.
5. d2 ask session - needs a real backend, its credentials and its
   cost; `d2 ask --docs` contacts no backend and does not show a
   session, so it does not close this unit.

Pending in PR 565 (1):

6. Workspace session - tmux-workspace.png there. Its status block is
   cropped to the first row, so it does not also close the next unit.

Queued on Linux, not blocked (11):

7. tmux two-row status block, both rows in a live session.
8. Skills install task board and detail window. PR 565's task-board is
   a restart board, a different surface.
9. Collector log or status with watchdog metadata standing.
10. Live WebSocket page or ws status.
11. system-status or provider page in the browser. Attempted in this
    pass through a direct App handle: the fixture returned the blank
    missing-page editor, not the provider page, so the capture was
    discarded rather than labelled as what it was not. Needs a served
    fixture, and the fixture gap is worth a look in its own right.
12. No-editor read-only page.
13. Open-file numbered chooser (interactive).
14. Shell completion (interactive bash or zsh).
15. Docker compose --dry-run with a representative stack; the real
    output on a one-service file is a long JSON document, and a
    truncated excerpt was not dressed up as the whole.
16. Doctor with issues standing, and --fix.
17. Housekeeper --dry-run or upgrade --dry-run on a clean rig; on this
    machine housekeeper lists unrelated state roots, which is machine
    state, not a product picture.

## What closes this class

The Mac and Windows captures on their rigs, an ask session with an
approved backend, the eleven Linux captures above, the serve recapture,
and a re-enumeration at the final master. Until then the honest figure
stands at 26 current of 44, 1 stale, 17 missing.
