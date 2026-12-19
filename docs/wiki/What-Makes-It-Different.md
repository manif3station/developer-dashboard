<!-- verified-at: 6609f4149659ece044556828bbef156e329c1d8c -->
# What Makes It Different

Most developer dashboards are a web page with some links on it.
This one is a Perl distribution that grew its own concurrency engine,
its own WebSocket server and its own native shell prompt, and still
installs with one CPAN command.

We know of no other Perl distribution that puts all of that in one
place. Here is what is genuinely unusual, and what each claim rests on.
Where a superlative would not hold up, this page does not make it.

## The short list

| Standout | In one line |
| --- | --- |
| Go-style concurrency in Perl | Routines that run genuinely in parallel, with named channels, waitgroups and contexts, in a C engine shipped in the distribution |
| No direct Perl `fork()` | Not in the library, not in the tests, and a test keeps it that way |
| A WebSocket server of its own | RFC 6455 handshake and framing, core sockets, GoRoutine concurrency, nothing extra to install |
| The prompt is C | The whole `d2 ps1` flow, about 13 milliseconds where the Perl module graph took a median of 129 |
| Pages are documents | Plain text with `TITLE:`, `HTML:` and `CODE1:` blocks, edited in the browser they render in |
| Cron in your prompt | Scheduled checks whose results stand in the shell prompt, tmux, the browser and, on macOS, the menu bar |
| One install, three platforms | CPAN, or a streamed bootstrap for a blank machine, on macOS, Linux and Windows |
| Yours, locally | File-backed runtime, no database server to set up, no vendor account, no cloud service behind it |
| A 100 percent coverage gate | Statement, branch, condition and subroutine, all four, for the library |

## Concurrency Perl was not supposed to have

[GoRoutine in Perl](GoRoutine-in-Perl) is the headline, and it has its
own page. In brief: `go` routines that run genuinely in parallel,
named channels, waitgroups and contexts, from a distribution-owned XS
and C engine. There is no separate distribution to install and no Perl
fallback pretending to be the real thing: without the compiled bundle
it dies, honestly.

The supervised child processes come through native spawning -
`posix_spawn` on Unix-like systems, `CreateProcess` on Windows - though
not all through one layer: the menu helper's XS bridge carries its own
spawn, separate from the process layer's. Not every child is native at
all: saved Ajax workers are `IPC::Open3` children,
collector commands run through the platform shell, and Perl paths outside
the native process table still run `ps`. The native table itself reads the
kernel and shells out to nothing.

That bought a rule most Perl projects could not keep:

- No direct Perl `fork()` call stands in the library or the test suite.
- A test scans the Perl sources and fails by file and line if one returns.
- A narrower stale-phrase guard in the same test rejects removed-fork phrases in three files only, each file with its own different fixed list, not one list shared by the three - `lib/Developer/Dashboard/CollectorRunner.pm`, `t/153-collector-loop-accumulation.t` and `t/lib/Local/CollectorFixture.pm`. It does not scan comments and POD across the sources, so a stale fork description elsewhere is not caught by it.

Read that claim exactly as written. Dependencies may do as they please
inside their own code; this project's own Perl does not fork, which is
why the same concurrency story can stand on Windows as well as Unix.

[WebSocket on GoRoutine](WebSocket-on-GoRoutine) builds on it: a stream
server built into the product, core sockets for transport, the RFC 6455
handshake and framing in the distribution, and the GoRoutine family for
all concurrency. It streams collector logs, collector status and a
command's live output - and you can send input back to that command,
through the same bounded per-command queue on Windows, Linux and macOS.
One silent exception stands: where the POSIX stdin FIFO cannot be set up
the producer falls back to the null device, sends are accepted into a
queue nothing drains, and later sends are refused once it fills, and
streams of any kind need a Perl built with interpreter threads.

[Native C and XS](Native-C-and-XS) covers the bundle underneath: one XS
bundle, one boot, carrying the concurrency engine, native processes,
the prompt, HTML escaping, PBKDF2, filesystem watching and the system
menu work.

## A shell prompt written in C, because Perl was too slow for it

Your prompt runs on every shell draw, so its cost is paid constantly.
The prompt flow once loaded its configuration, indicator store, path
registry and renderer at compile time, and that module graph was the
load: a median of 129 milliseconds end to end for an ordinary
five-collector state.

So the whole flow moved into C.

- Option parsing, layered state reads, collector sync, indicator refresh, tmux priming and the render itself: one compiled engine.
- That cut the same flow to about 13 milliseconds.
- One engine for every indicator count, and no Perl reimplementation to fall back to.
- Bash, Zsh, POSIX sh and PowerShell all call the one renderer, so the branch label is the same in every shell.

Those figures are the measurement recorded beside the engine, for that
state, not a promise for every machine. The point stands either way:
a Perl project that cared enough about prompt latency to rewrite its
hottest path in C, and said so in the POD. See [Prompt](Prompt) and
[Prompt Modes](Prompt-Modes).

## Cron, checks and status, where you already look

A collector is a scheduled check: a shell command, or Perl code run
directly in the collector runtime.

- Interval polling, or a standard five-field cron expression in local time, with lists, ranges, steps and month and weekday names.
- Crontab semantics where both day fields are restricted; malformed expressions rejected at start, not run once per poll.
- Interval ticks anchored to a fixed schedule on a monotonic clock, so an NTP step does not stretch the cadence and a stall is not replayed as a catch-up burst.
- Watchdog metadata, so a collector that keeps crashing is visible instead of silently gone.
- Output, errors, exit code and timestamps kept as file-backed state, so nothing expensive re-runs just to draw a prompt.

Then the result comes to you, four ways, from the one state: the shell
prompt, the browser status strip, a two-line tmux status block, and on
macOS a single menu bar item for collectors that opt in, with live
membership, click to run once, a hover hint and a detail window.

The shell prompt hook sets its tmux status options on the session it
is running in, apart from the saved default status it records globally,
and Developer Dashboard never edits your tmux configuration file. One path
is wider, and it is worth naming:
`d2 workspace` sets the status options globally on that tmux server,
so another session that inherits those options can pick up the same
two-line status. The menu is macOS only, by ruling rather than by accident:
elsewhere an opted-in collector simply stays in the prompt and the page
strip, so shared configuration is safe to carry between machines.
See [Collectors](Collectors) and
[Platform Differences](Platform-Differences).

## Pages you can read, diff and edit in place

A page is not a row in somebody's database. It is a document in a
separator-line format, with directive headers: `TITLE:`, `ICON:`,
`HEAD:`, `BOOKMARK:`, `NOTE:`, `STASH:`, `HTML:`, then `CODE1:` and
upward.

- `CODE` blocks run before Template Toolkit rendering, so Perl in the page feeds the stash the HTML renders from.
- The same preparation path serves the browser route and `d2 page render`, so the command line is not a second, lesser renderer.
- Edit and source views preserve raw Template Toolkit placeholders, instead of baking rendered values back into your source.
- A page whose content is a URL redirects; a local route is forwarded inside the dashboard.
- Includes are skill-aware, so a fragment can sit beside the skill that owns it.

And the dashboard edits its own pages. The browser editor opens a page
as blocks, with a section rail stating each section's purpose and its
true state on that page - present, present and empty, or missing - and
Tab seeding the next section in sequence. Nothing about the workspace
is written into the saved page: a page saved there reopens with the
same blocks it had. That is the rare part. Plenty of tools render
dashboards; few let the dashboard be its own authoring tool, over a
format you can still read in a terminal and keep in Git.
See [Pages](Pages).

## Layers, not one global configuration

Starting at your home directory and walking down to where you are
standing, every `.developer-dashboard/` and `.d2/` runtime directory on
the way participates. The deepest is the write target; pages,
navigation, configuration, collectors, indicators, authentication,
Docker Compose service folders, skills and custom CLI hooks are
inherited across the full chain.

So one installation serves several codebases without forcing them to
share pages or commands, and a project can override one thing without
copying everything. It is object orientation applied to directories:
inherit, then override where you stand. See
[Namespacing](Namespacing) and [EnvFiles](EnvFiles).

Skills extend the same idea outwards. A skill is an isolated package,
installed from a Git URL, an `owner/repo` shorthand, a bare name or a
local checkout, registered so a bare `d2 skills install` can rebuild
the set on a new machine. Skills contribute commands, pages,
configuration, collectors, Docker Compose services and web extensions,
run in isolation with their own library first in `@INC`, and answer to
a dotted name: `d2 <skill>.<command>`. See [Skills](Skills).

## Small things done properly

**Seven data formats, one Perl expression.** `d2 jq`, `yq`, `tomq`,
`propq`, `iniq`, `csvq` and `xmlq` share one contract: a dotted path,
or a Perl expression against the decoded document through `$d`. No new
query language per format - the language you already know, over JSON,
YAML, TOML, Java properties, INI, CSV and XML alike.

**The CLI, from inside Perl.** `use Developer::Dashboard` exports
`d2()`. Paths resolve in-process, with no subprocess. Any other method
name starts a lazy chain mirroring the command line at arbitrary depth,
and nothing executes until the chain is terminated with a call: an
unterminated chain is inert in boolean, numeric and string context, so
a stray debug print cannot run a command. JSON output comes back as a
real Perl structure, and a failing subcommand raises an exception with
its error output attached. See [Embedding](Embedding).

**Docker Compose, resolved by Compose.** Isolated per-service folders
are discovered from the service names a real `docker compose config`
call emits, not from a raw YAML parse and not from names guessed out of
your arguments. Disabled and development markers layer across the
runtime chain, and `--dry-run config` shows the resolved stack without
running anything. See [Docker](Docker).

**An AI in the terminal, on your terms.** `d2 ask` keeps a per-workspace
conversation transcript, so follow-up questions have context, and speaks
to five backends - Claude, Codex, Copilot, Gemini and Nova - through an
API key or a local command line tool, with file and image attachments
where the backend supports them. It is an option, not a dependency:
nothing else in the product needs it, and it only runs when you run
`d2 ask` yourself. No API key is not by itself a guarantee of no
call, because the Claude backend can use an installed `claude`
command line tool and that tool's own sign-in; not invoking it is
the guarantee.

**Standalone, or plain PSGI.** `d2 serve` runs the managed service,
lifecycle and streams included. `app.psgi` assembles the same web stack
for `plackup` and friends, binding nothing itself, because a Perl web
application should be hostable the Perl way.

## Local first, and it means it

- The runtime is file-backed. There is no database server to install, migrate or back up separately; your runtime is files you can read and keep in Git.
- Loopback requests are local admin. Until at least one helper user exists, browser-helper access from outside is disabled entirely - not a login page waiting to be guessed at, disabled. Configured machine API access is separate: valid API credentials can still reach the exact registered `/ajax/...` routes they are scoped to, so removing helper users does not switch that off.
- Helper sessions are file-backed, bound to the originating address, and expire.
- API secrets for saved Ajax routes are stored as SHA-256 digests, scoped to exact routes.
- `d2 serve --ssl` generates a self-signed certificate, per user, regenerated on demand.
- No vendor account, no subscription check, no cloud service in the loop.

Network features exist where you ask for them - installing a skill from
Git, asking an AI backend, fetching what a command fetches. The
dashboard itself does not phone home to work. See [Access](Access).

## One codebase, three platforms, a blank machine

```sh
cpanm --no-wget --notest Developer::Dashboard
```

That is the whole dashboard: command line, browser, prompt, collectors,
streams and the native bundle, built for your machine. It is not a
dependency-free distribution and this page will not pretend otherwise -
Dancer2, Plack, Template Toolkit and friends are doing honest work in
there, and CPAN brings them with it. One command is the claim, and it
holds.

For a blank machine there is a streamed bootstrap: Alpine, Debian,
Ubuntu, Fedora and macOS through `install.sh`, Windows PowerShell
through `install.ps1`, installing system prerequisites from a manifest
per host, preparing a user-local Perl, configuring the shell and running
`d2 init`. The streamed Unix form needs `curl` present first, and the
platform table is frank about the rest - Strawberry Perl on Windows, a
perlbrew fallback on Linux only, the menu on macOS only, Linux-only
Docker images. One codebase, with the differences named rather than
hidden. See [Installation](Installation) and
[Platform Differences](Platform-Differences).

Perl 5.40 is the floor. A floor, not a pin: modern Perl, used as modern
Perl, without apologising for it.

## Held to a standard most projects only talk about

- The coverage gate requires 100.0 percent statement, branch, condition and subroutine coverage for the library. All four metrics, not the flattering one.
- Native XS behaviour is checked by functional tests; the tests that cannot be instrumented safely still run, uninstrumented, and a failure in either suite prevents a verdict.
- 488 test files stood in the suite at the commit this page was verified against.
- The coverage checker itself lives in the tree, where it can be read and tested like everything else. No GitHub Actions workflow stands in this tree, and a test pins that absence so one cannot creep back in unnoticed - so this page claims no release workflow, and no release assets, that the tree does not contain.

Even this wiki is held to it. Nobody edits the wiki by hand: pages are
generated from the POD and the authored templates in the repository,
the sync dies on a dirty tree, an unpublished head, POD errors or a
broken link, a failed run puts the previous pages back where it can and,
where it cannot, dies naming the stranded files - its message overstates
the staging folder, whose `old/` holds only old copies, so a brand-new
page or marker that could not be unlinked stands named in the output with
no `old/` copy at all; recovery is putting the `old/` copies back and
removing any named file that has none - and the
same source commit always produces the same pages. Each authored page
carries the commit it was last verified against, this one included, so
a stale page says so in its own footer instead of sounding current.

## What this page does not claim

Not dependency-free. Not fork-free inside other people's code. Not the
same on every platform down to the last detail, and not measured at 13
milliseconds on your machine. No claim that any single feature here has
never existed anywhere: cron is old, templates are old, channels came
from Go and said so.

The claim is the combination, in Perl, in one distribution, with the
hard parts built rather than borrowed and the standards enforced by
gates rather than intentions. We know of no other Perl dashboard that
does that. If you find one, we would genuinely like to read its POD.

## See also

[GoRoutine in Perl](GoRoutine-in-Perl),
[WebSocket on GoRoutine](WebSocket-on-GoRoutine),
[Native C and XS](Native-C-and-XS), [Architecture](Architecture),
[All Functionality](All-Functionality), [Features](Features),
[Collectors](Collectors), [Pages](Pages), [Skills](Skills),
[Embedding](Embedding) and [Installation](Installation).
