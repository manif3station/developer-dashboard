# Coverage units: pictures

Verified at master 413db3b919bfe2d4adf488d94d43397033caefbd (issue 555
AC2). The old denominator of 30 is withdrawn: no list stood in tree, and it
contained a picture of removed behaviour. By one standard - a distinct
visual state a guide describes - the denominator was 44 user-facing
pictures at that enumeration, and stands at 45 after the restart task
board below landed as a distinct visual state the 44 did not carry.
This file is the list. 100 percent is not claimed.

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

45 units. After PR 570 merged at master 143c6e3a (false hint
removal, already counted in this list, so no figure moves), this pass
and the Linux pictures finish (all eleven queued Linux captures taken
for real, and serve recaptured on the loopback default) stood at
38 current of 44. This list then recomposed onto master 4fa789cf4,
where PR 568 had redrawn the six diagrams (no count change) and
PR 565 had landed the workspace session, closing that missing unit,
and a restart task board that was not in the 44. Counting the task
board honestly makes 45, named here rather than quietly absorbed:
40 current, 0 stale, 5 missing, as at that master: a historical
figure, trued in "Stale and suspect" below and no longer standing.
Recomposed again onto cdf57972, the
issue 552 collector commit: no picture was taken, faked or recaptured in
that pass, no count moves, and the five hardware and service blocks below
stand exactly as named. Whether capped collector output is a distinct
visual state a guide describes is for the pictures section at the final
re-enumeration, not absorbed here.

## Diagrams (6, present; redrawn in PR 568, merged)

collector-flow, docker-compose, env-layers, namespacing-map,
runtime-lifecycle, skills-flow. No session notes: they are drawings,
not sessions, and their generator stands in tree as
`docs/images/diagrams.py`.

## Screenshots present (34; currency judged below, not here)

api, collector-list, csvq, docker, doctor, editor-phone,
editor-top-chrome, editor-workspace, embedding, helper-login, init,
mac-system-menu-failed, mac-system-menu-open, page (alt text corrected
in this pass: built-in provider pages, not starter pages), ps1,
ps1-extended (this pass, Linux, real indicators), rendered-page,
runtime-error, skills, source-view (this pass, Linux, raw route body).

Taken in the Linux pictures finish, each with its session note beside
it and each viewed before wiring: tmux-two-row (a live workspace
session attached inside an outer tmux pane, both status rows as tmux
drew them), skills-install-board (interactive install captured
mid-Makefile, blue detail window standing), collector-watchdog (the
loop killed with SIGKILL, the watchdog restart read back in status),
websocket-live (collector log and d2.ws.status frames on a served
page), provider-page (system-status from the really served home, the
served fixture the direct-App attempt lacked), no-editor (the saved
page under serve --no-editor), open-file-chooser (interactive, five
matches), shell-completion (interactive bash, Tab twice),
docker-dry-run (the whole document for a two-service stack with
service files, never an excerpt), doctor-fix (staged permission drift,
then --fix, the d2 jq picks on the command lines), housekeeper-dry-run
(a clean rig with TMPDIR inside it, so no unrelated machine state),
and serve recaptured (plain d2 serve, host 127.0.0.1).

Landed on master in PR 565, each with its session note beside it:
tmux-workspace (the workspace session, its status block cropped to
the first row; the two-row unit is closed separately by tmux-two-row
above) and task-board (a real interactive d2 restart, every step
named as it runs, then the final table - the unit the 44 did not
carry).

## Stale and suspect at master 7c1922b9941c (20 Dec 2026)

The 40 current, 0 stale figure above is historical, as at cdf57972,
and no longer stands. Merged work since has made at least three
pictures stale: editor-workspace and editor-phone (captured 18 Dec,
before the Play state labels, the TITLE input and CODE sequence,
the editor CSS, the "How saving works" guidance section and the
clickable missing ICON all merged) and editor-top-chrome (the same
chrome, older). Thirteen suspect, not credited current until re-viewed
against the real product: rendered-page, page, source-view and
provider-page (editor neighbours); doctor and doctor-fix (the
legacy page-name check now runs in every doctor report, so a clean
report may look unchanged but that is unverified, and the rescue
state is a candidate new unit); serve and task-board (proven
identity and staging wording); websocket-live (liveness and Unicode
merged; a normal live frame may be unchanged); collector-list and
collector-watchdog, light; the runtime-lifecycle diagram (proven
identity, staging and the steward touch what it draws) and
collector-flow, light. The two Mac menu pictures (mac-system-menu-failed
and mac-system-menu-open) are to be verified on the Mac rig with the
missing captures. So of the 40 present, at least 3 are stale and
15 more are not credited (13 suspect plus the 2 Mac pictures to
verify), leaving at most 22 unflagged, and none of those has been
re-viewed at the final master. Recapture is deliberately
once, after the unmerged tickets that change each surface again,
not piecemeal now; no picture was recaptured or faked in this pass.
The denominator will move at final re-enumeration: candidate new
units include the legacy rescue state and the saving states, and
further states only if the tickets carrying them merge.

Earlier record, superseded above:

serve was recaptured on a clean Linux home and is current above.
editor-workspace and editor-phone went stale when issue 592 changed
five editor sentences; both were recaptured on 18 Dec 2026 from
master f3d1fec1a, fresh empty home, each viewed before wiring, with
a new dated entry in each session note. They stand current above and
no count moves.

## Missing (5), each adjudicated

All five are hardware or service blocked:

1. Mac menu tooltip - the replacement for the false
   mac-system-menu-hint picture, which showed the submenu issue 550
   removed. PR 570 removed the reference, the file and its session
   note, merged at master 143c6e3a. Capture gated on a Mac rig running
   the current helper.
2. Mac Option-click detail window - same Mac rig gate.
3. Mac menu collecting and not-started buckets - same Mac rig gate,
   with collectors staged in those states.
4. Windows PowerShell prompt - ps1.png is a Unix terminal. Gated on a
   Windows rig with Strawberry Perl.
5. d2 ask session - needs a real backend, its credentials and its
   cost; `d2 ask --docs` contacts no backend and does not show a
   session, so it does not close this unit.

The eleven formerly queued Linux units are all captured above; none
proved unstageable.

## What closes this class

Recapturing the stale editor set once its surface settles,
re-viewing the 13 suspect pictures against the real product and
recapturing any that have moved, verifying the 2 Mac menu pictures,
the Mac and Windows captures on their rigs, an ask session with an
approved backend, and a re-enumeration at the final master. Until
then the honest figure is 40 present of 45 listed, at least
3 stale, 13 suspect plus 2 Mac pictures to verify (15 not credited,
at most 22 unflagged, none re-viewed at the final master), 5 missing,
denominator to be re-enumerated at the final master. 100 percent is
not claimed.
