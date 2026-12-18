<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
# Upgrading and Diagnostics

## Upgrading

```sh
d2 upgrade --dry-run
d2 upgrade
```

`d2 upgrade` is the explicit self-upgrade path, and it reuses the established
bootstrap rather than carrying installer logic of its own. It downloads the
canonical HTTPS installer for your platform - `install.sh` on Linux and
macOS, `install.ps1` on Windows - validates that the response has the
expected Developer Dashboard installer shape, writes it to a private
temporary file, and executes it as an argument list, never by interpolating
remote content through a command string. The installer's own exit code is
the command's exit code.

`--dry-run` prints the platform, the installer URL and the command that
would run, without downloading or executing anything. Run that first if you
want to see exactly what an upgrade will fetch.

The download is HTTPS only, bounded in size, and refused if it is empty,
oversized, or not the expected installer for the platform. On Windows it
needs `pwsh` or `powershell` on PATH and says so plainly if neither is there.

What an upgrade installs follows the installer rules in
[Installation](Installation): unless `DD_INSTALL_CPAN_TARGET` names another
target, the streamed form clones the current GitHub `master` head at install
time, which is not pinned to the installer copy that ran. To land on a
particular checkout or tarball, name it in `DD_INSTALL_CPAN_TARGET`
(on Windows that is required even when `install.ps1` is run from the
checkout itself, because the default is a fresh `master` clone; on
Unix `install.sh` from a checkout installs that checkout), or
install from CPAN:

```sh
cpanm --no-wget --notest Developer::Dashboard
```

Your runtime survives it. Re-running `d2 init` keeps an existing
`~/.developer-dashboard/config/config.json` intact, preserves user-owned
saved pages, and refreshes only dashboard-managed helpers under
`~/.developer-dashboard/cli/dd/` - comparing content first, skipping files
that already match, and restoring the executable bit where a managed helper
has been stripped of it. User commands and hook directories in
`~/.developer-dashboard/cli/` and child layers are never overwritten or
deleted by init. When helper staging reruns during an upgrade, dashboard-owned
older flat helper files are removed so the command and shell bootstrap
converge on the current helper generation instead of silently reusing stale
wrappers.

Skills upgrade separately: bare `d2 skills install` reinstalls every source
in the home root `ddfile` as an update batch with a before and after version
table, and says `No update.` when nothing changed version. That batch
writes the home skills root only and lists explicit installs only, so a
project-layer copy stays stale, and can shadow the updated home copy
because lookup checks the deepest layer first, until `d2 skills install
<source>` is run again from inside that layer; `--ddfile` manifest
installs are updated by re-running `--ddfile` where the manifest stands.
See [Skills](Skills).

`d2 update` is a different command: it runs your own user-provided update
command, `./.developer-dashboard/cli/update` in the current project first,
otherwise the home runtime fallback, after any sorted hook files. It does not
upgrade the product. See [Runtime](Runtime).

## Uninstalling

There is no product uninstall command, and no uninstall procedure is
documented in the repository. What does exist:

- `d2 skills uninstall <repo-name>` removes one skill, and drops any exact
  source lines for it from the home root `ddfile` while leaving comments and
  unrelated entries untouched. `d2 skills disable <repo-name>` toggles a
  skill off without deleting its isolated runtime tree.
- `d2 stop` stops the web service and the managed collector loops, which is
  the clean way to leave nothing running.

Anything beyond that - removing the installed distribution, the
`~/.developer-dashboard/` runtime, or the shell bootstrap lines the installer
configured - is not a supported, documented path today, so this page does not
invent one. Your saved pages, config and skills live in that runtime tree;
treat deleting it as deleting your data, because it is.

## Diagnostics: d2 doctor

```sh
d2 doctor
d2 doctor --fix
```

`d2 doctor` audits the current home runtime and any older dashboard roots
still in your home directory, and reports every root it checked as a
structured document - a clean run reads ok true with an issue count of zero.
It checks that directories are owner-only, that files are readable only by
the owner unless they are meant to stay owner-executable, and that staged
dashboard-managed helpers under `~/.developer-dashboard/cli/dd/` still match
the currently shipped helper assets. The audit is tolerant and two-way only where a shipped asset stands, no shipped asset at all dying naming the helper, an unmanaged staged file never compared against itself: a root or helper storage cannot judge reads as not
existing or helpers missing, never evidence it is absent; the
auth and session roads judge strict for themselves.

`--fix` repairs what the audit found: it applies the expected 0700 and 0600
policy where needed, restages drifted helpers through the managed helper path
when the installed assets are current, and on Debian-family bash hosts also
repairs dashboard-managed shell bootstrap lines previously appended after the
non-interactive `return` guard in `~/.bashrc`. It repairs managed
content only: a non-empty unmarked file at a helper name is reported stale and a fifo or directory missing, each preserved unfixed - clearing the name is yours - while an empty unmarked file and a dangling or looped name are restaged over. Where no shipped asset stands, the run dies whole naming the helper, root repairs already applied standing applied and unreported.

Two more checks ride in the same report. Where an SSL certificate stands,
the doctor reports it expired as a failure, near expiry inside
`web.ssl_warn_days` (30 days by default) as a warning, and unparseable as
its own unknown - never as clean; no certificate at all raises nothing, and
`--fix` does not regenerate one, since generation belongs to a web start.
And hooks on the doctor command itself are read back: a hook result carrying
a non-zero exit code is counted in `hook_failures` and makes the run not ok,
which is how a site-specific check joins the audit without the doctor knowing
about your site.

Run the plain audit first, read it, then `--fix`.

## The housekeeper on demand

```sh
d2 housekeeper --dry-run
d2 housekeeper
```

The built-in collector can be run by hand. One run clears stale hashed state
roots and dashboard temp files past their minimum age, rotates collector log
transcripts by their configured lines or window, and sweeps expired helper
sessions, and it reports what it scanned and what it removed. `--dry-run`
reports what a real run would scan, hold, remove and rotate, and removes
and rotates nothing itself, though it still ensures the state base and
roots and `runtime.json`, the sessions root and the log lock; refusals
are only met on a real run, so the preview is a judgement, not a
promise - read that first where the state tree holds something you are unsure
about. An aged state root nobody can attribute - no runtime metadata, a
corrupt or unreadable record, one recording no runtime root, or one recording
no absolute runtime root - a bare name, blank space, a number or a relative
path, never judged against the collector directory - is never
deleted unconditionally: it is held whole and named in the report under
`held`, path and reason, as is a root whose recorded layer storage cannot
judge. On Windows a root-relative or drive-relative recorded root is held
too, never judged against the collector drive. No stage loses the report:
a fault in any one leaves the removals done named, the fault named in
`faults` under its stage - `config`, `state-roots`, `temp-files`,
`collector-logs` or `expired-sessions` - `ok` false, and the later stages
still run. A merged config nobody can load, one unparseable `config.json` or
an unsupported collector mode, is that `config` fault: no collector log is
rotated, and the cleanup that needs no config is done and named as usual,
at the real `d2 housekeeper` command included - the shared core defers its
startup config loads for that command and the exact bulk revoke alone,
and every other shared-core
command still dies loud at startup over such a config, the collector run
of the housekeeper included, while help, version, a dedicated helper
such as `d2 jq` and a custom command never load it; a rotation nobody can honour
loses no whole run, whatever its shape - an unsupported key, an invalid
value for a supported key, or no hash at all: that job's log alone is
not rotated, the fault named at `ok` false, the cleanup that needs no
rotation done and named.
A fifo or other non-regular session name hangs no sweep: judged
before any open, left standing and named in the report only where no
copy stands or cannot be judged in any deeper root either, so a fifo
shadowing a live deeper session prints the whole bearer token nowhere,
the expired sessions beside it collected, `ok`
false. A refused expired-session unlink is a fault in words at `ok`
false too, the record standing, its whole id nowhere, and a corrupt or
unreadable regular session record is the same unnamed fault, standing,
the expired sessions beside it collected. A sweep
that cannot judge a layer touches no session at all. An expired session with
another copy standing in a deeper root, or one storage cannot judge, is left
governing and uncounted, so cleanup resurrects nothing. Stale is a layer
confirmed absent, or a standing name judged perfectly well as no directory,
and nothing else, so judging an orphan the report names is yours. The web log is not rotated by it, or by anything else in the product:
collector transcripts have a retention policy, the web log simply grows, and
trimming it is yours.

## The rest of the diagnostic surface

| Command or surface | What it tells you |
| --- | --- |
| `d2 version` | What is installed. |
| `d2 serve logs`, `d2 log web` | The web-service log. `-t` prefixes UTC timestamps, `--tail N` or `-n N` limits the start, `-f` follows. |
| `d2 log`, `d2 logs` | Web log plus collector logs combined, same flags: `d2 logs -f -t --tail 50`. `--tail=0` prints no lines; negative or non-integer counts are rejected with usage. |
| `d2 collector list` | Every collector, its schedule as the runner resolves it, and the running loop's uptime. A collector with no running loop shows no uptime figure. |
| `d2 collector status <name>` | One collector, including watchdog metadata: `watchdog_restart_count`, `watchdog_last_unexpected_stop_at`, `watchdog_last_restart_at` and `watchdog_attention_required`, so repeated crashes are visible instead of looking like silent disappearance. |
| `d2 collector log [name]` | Known log streams, or one transcript. A configured collector that has not run yet prints an explicit no-log message, not blank output. |
| `d2 collector output <name>`, `d2 collector inspect <name>`, `d2 collector job <name>` | The latest output record, combined collector diagnostics, and the job definition. |
| `d2 indicator list` | Indicator state as the prompt and page strip read it. |
| `d2 config show` | The effective configuration. |
| `d2 housekeeper --dry-run` | What a cleanup would scan, hold, remove and rotate, removing and rotating nothing. |
| `d2 skills list`, `d2 skills usage <repo-name>` | Installed skills, enabled or disabled, with command, page, docker, collector and indicator counts; `-o json` for the structured form. |
| `GET /system/status` | The status payload behind the page chrome, as JSON. See [HTTP and API Routes](HTTP-API). |
| `ws:cmd@d2.ws.status` | The stream server on itself: uptime, live subscriptions and receivers, and one row per identity with owner, activity, producer state, pid, CPU and memory, refreshed every 2 seconds. See [WebSocket](WebSocket). |
| `system-menu-poll-heartbeat-<pid>.json` | macOS only: the menu worker's diagnostic record in the runtime state root, overwritten each refresh cycle with the outcome, cycle count, stamp and pid. A menu that stops moving names itself here - with the honest limit that `advanced` proves the refresh computation returned, not that the cycle reached the menu. |

Reading the failures:

- **A collector marked `attention_required`** crashed too many times inside
  the watchdog window. The watchdog restarts a loop that dies unexpectedly
  and records each attempt; the mark is the point where it stops churning
  silently and asks you to look.
- **A start refused, naming port holders** (POSIX) means the port is held by
  processes outside the serve just spawned - usually a previous serve's
  survivors. It will not report success on their answers. See [Runtime](Runtime).
- **`d2 ps1` dying on load** means the compiled extension cannot be loaded:
  a broken install, not a degraded one. There is no Perl fallback by design.
  See [Prompt and ps1 Modes](Prompt-Modes).
- **A 401 with no login page** means no helper user exists yet; a 403 with an
  empty body on a state-changing request, or a refused cross-site GET, is
  the cross-site defence working. See [Access](Access) and [FAQ](FAQ).
- **A `runtime-error` block on a page** is a CODE block that died, what a
  block wrote to STDERR, or a Template Toolkit syntax error in `HTML:` or a
  shared nav fragment, shown instead of leaking raw source, on a request
  that still answers 200. A dying block stops the blocks after it; a failed
  template leaves that body empty.

There is no standalone troubleshooting document in the repository; [FAQ](FAQ),
this page and each guide's own error presentations are what exists.
