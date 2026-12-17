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

44 units. After PR 570 merged at master 143c6e3a (false hint
removal, already counted in this list, so no figure moves), this pass
and the Linux
pictures finish (all eleven queued Linux captures taken for real, and
serve recaptured on the loopback default): 38 current, 0 stale,
6 missing. PR 565 pending would close the workspace session
(39 current, 5 missing) and adds a restart task board that was not in
the 44; counting it honestly would make 45, which is a decision for the
final re-enumeration, not a quiet edit here. PR 568 redraws the six
diagrams and changes no count.

## Diagrams (6, present; redraw pending in PR 568)

collector-flow, docker-compose, env-layers, namespacing-map,
runtime-lifecycle, skills-flow. No session notes: they are drawings,
not sessions, and PR 568 carries their generator.

## Screenshots present and current (32)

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

## Stale (0)

serve was recaptured on a clean Linux home and is current above.

## Missing (6), each adjudicated

Hardware or service blocked (5):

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

Pending in PR 565 (1):

6. Workspace session - tmux-workspace.png there. Its status block is
   cropped to the first row; the two-row unit is closed separately
   by tmux-two-row above.

The eleven formerly queued Linux units are all captured above; none
proved unstageable.

## What closes this class

The Mac and Windows captures on their rigs, an ask session with an
approved backend, PR 565 landing, and a re-enumeration at the final
master. Until then the honest figure stands at 38 current of 44,
0 stale, 6 missing.
