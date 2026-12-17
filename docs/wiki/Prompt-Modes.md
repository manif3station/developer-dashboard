<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
# Prompt and ps1 Modes

`d2 ps1` prints the prompt the shell integration draws. This page is the
mode and option reference; [Prompt](Prompt) covers the shell bootstrap,
`cdr`, completion and the branch marker in full.

```sh
d2 ps1 [--jobs N] [--cwd PATH] [--mode MODE] [--color]
```

The shape is fixed: a `(YYYY-MM-DD HH:MM:SS)` timestamp prefix, dashboard
status and workspace info, a bracketed working directory, an optional jobs
suffix such as `(2 jobs)`, a trailing branch marker when git metadata is
available, and the prompt character on the next line. The branch is read
directly from on-disk git metadata, never by shelling out to `git branch`,
so repeated renders stay lightweight; packed and loose refs are recognised,
symlinked refs are not followed, and a detached HEAD shows the matching
`origin` ref or the short commit id.

## Modes

| Mode | Indicator fragments |
| --- | --- |
| `compact` (the default) | Status glyph, then the icon where one stands, and only the label's first character where none does. The full label never stands on the compact line. |
| `extended` | Status glyph, icon, and a real label in full. |
| `tmux-status` | Not a prompt at all: the indicator strip alone, in compact form, with a clock timestamp last. With `--width N` the parts that do not fit the first line overflow to a second; without a width, or where everything fits, one line. No working directory, jobs suffix or branch marker. |
| `tmux-status-top` | The first of those two lines only. |
| `tmux-status-bottom` | The overflow line only, empty where nothing overflowed. |

In every mode the indicator name is an identity key, never display text: an
omitted label, and a label equal to the indicator name, count as no label at
all. A successful check carries the ok glyph, a failing or not-yet-run check
the alarm, and a paused collector - a timer-controlled collector outside its
window - the pause glyph; the alarm belongs to error states only, on every
surface. A collector with no indicator hash shows nowhere. On macOS a
`macmenu` collector leaves the prompt line for the menu bar; on every other
platform it stays exactly as if it had not opted in. See
[Collectors](Collectors) and [Platform Differences](Platform-Differences).

![A terminal session: d2 ps1 --mode extended shows the timestamp, the alarm glyph with D Backups in full, green checks with B Builds and T Test suite in full, and the home directory; plain d2 ps1 below shows the same indicators compact, glyph and icon only.](https://raw.githubusercontent.com/manif3station/developer-dashboard/master/docs/images/ps1-extended.png)

## Options

The options that take a value are `--jobs`, `--cwd`, `--mode`, `--max-age`
and `--width`, each as `--name value` or `--name=value`. `--color` and
`--no-indicators`, and their negations such as `--no-color`, are bare
boolean flags and take no value: write `--no-indicators`, never
`--no-indicators=1`, which prints an argument error and does not suppress
the indicators. `--color=1` is refused the same way.

| Option | Effect |
| --- | --- |
| `--jobs N` | The shell's job count, shown as a suffix when non-zero. The generated adapters supply it per shell: Bash uses its jobs escape, Zsh refreshes `PS1` through a `precmd` hook, POSIX `sh` uses a prompt command without bash escapes, PowerShell uses a `prompt` function. |
| `--cwd PATH` | Render for that working directory instead of the current one. The ordinary lookup uses the operating system's own `getcwd`; a distinct logical `$PWD` is preserved only after both paths are confirmed to identify the same directory. |
| `--mode` | One of the five modes above: `compact`, `extended`, `tmux-status`, `tmux-status-top`, `tmux-status-bottom`. |
| `--color` / `--no-color` | Colour the indicator fragments by status: green for ok, red for missing, error and down states, yellow when stale, cyan otherwise. |
| `--max-age N` | The staleness threshold, in seconds, for indicator state. |
| `--width N` | Terminal width in cells, used by the tmux status strip to split over one or two lines. |
| `--no-indicators` | Suppress the inline indicator fragments. The generated bootstrap uses this inside a dashboard tmux session, where indicators move to the status block instead. |

Workspace context: if `WORKSPACE_REF`, or the older `TICKET_REF`, was seeded
into the current tmux session, `d2 ps1` reads it from tmux when the shell
environment does not already export it, and skips that probe entirely outside
tmux. In a `d2 workspace` session with `DEVELOPER_DASHBOARD_TMUX_STATUS=1`,
indicators appear on the first row of the two-line bottom status block and
the second row keeps tmux's session and window list; ordinary tmux sessions
keep the normal inline prompt, your tmux config file is not edited, and the
managed sessions refresh the block every 15 seconds.

The three tmux modes are what a dashboard workspace session puts in its
status block, and they are ordinary modes you can run yourself - to see
exactly what the strip will say, or to feed a status line of your own.
An unrecognised mode name is not an error: it renders the ordinary prompt
with compact indicator fragments, since only `extended` widens them and
only the three tmux names leave the prompt shape.

![A tmux workspace session named demo: the d2 prompt with timestamp, the demo workspace marker, the project directory and the main branch, d2 version answering 6.59 and git status showing main, and below, cropped to it, the status block's first row with the clock and disk indicators healthy and the time.](https://raw.githubusercontent.com/manif3station/developer-dashboard/master/docs/images/tmux-workspace.png)

A `d2 workspace demo` session: the prompt carries the workspace, the
directory and the branch, and the indicators stand on the status block's
first row instead of the prompt line. Source: a real workspace session on
Linux against a fresh demo home with two demo collectors serving, the
shell wired with the installer's own `d2 shell bash` bootstrap, captured
from the tmux pane 17 December 2026 and cropped to the prompt and the
indicator row; the pane text stands beside the picture as
`tmux-workspace-session.txt`. The demo home's tmux config set only a
status-right clock, so no machine name stands in the picture; the
dashboard itself edits no tmux config.

## The core project and Git indicators

Beside collector indicators there are two built-in ones, `project` and
`git`, refreshed by `d2 indicator refresh-core [cwd]` and read back by
`d2 indicator list` and `/system/status`. Neither is prompt-visible, so
neither ever stands on the `d2 ps1` line. `project` carries the resolved
project root as its label and status `ok`, or `(no-project)` and `none`.
`git` is `clean` or `dirty` (label `Git` or `Git*`) inside a work tree,
`error` where the git probe itself fails, and `none` outside one. There is
no built-in Docker indicator: a Docker status is a collector you configure,
and the retired core record is removed where an older install left it,
without touching a collector-owned indicator named `docker`.

## The engine, and what a failure means

`d2 ps1` runs in the compiled native C engine, with no Perl fallback: an
install whose compiled extension cannot be loaded is broken, not degraded,
and the command fails rather than rendering another way. That is deliberate
- the prompt runs on every shell draw, so the whole flow, option parsing,
layered state reads, collector sync and the render itself, lives in the
compiled engine. If `d2 ps1` dies on load, fix the install; see
[Upgrading and Diagnostics](Upgrading-and-Diagnostics).

All generated shell adapters call this same renderer, so the prompt is
consistent in Bash, Zsh, sh and PowerShell:

```sh
d2 shell bash
d2 shell zsh
d2 shell sh
d2 shell ps
```

On Windows `d2 shell` auto-selects PowerShell, and the generated PowerShell
bootstrap forces UTF-8 console encoding so the multi-line prompt and its
glyphs survive normal Windows terminals.
