<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
# File Layout

Where everything lives: the home runtime, project layers, saved pages,
skills, configuration, logs and state. Locations are taken from the guides
and from the path and file registries in the code, so a directory listed here
is one the program really resolves. Several roots are created on first use,
so a fresh install does not show the whole tree at once.

See also [Namespacing](Namespacing), [Runtime](Runtime), [Pages](Pages),
[Skills](Skills), [EnvFiles](EnvFiles), [Dictionary](Dictionary),
[Architecture](Architecture) and [Home](Home).

## The layers

A runtime layer is a `.developer-dashboard/` or `.d2/` directory. Where both
names exist at the same depth both participate, in configuration and env
loading alike: `.d2/` is read first and `.developer-dashboard/` after it, so
the long name wins where they set the same thing and is the write target at
that depth, while what stands only in `.d2/` remains active. Layers run
from the home directory down the ancestors of the current directory, and the
deepest participating layer is the active runtime root and the writable one.
An explicit chain can also arrive from a parent process. A name is
not always a layer: one storage cannot judge is skipped by tolerant
ordinary discovery, never absent, and loud on the auth and session roads, bulk revoke alone attempting the reachable roots, a faulty config overlay excluded, never followed, and named while the healthy base accounts are still cut, and an unjudgeable `.git` outside the home ending the tolerant climb at no project, never an outer one, the dropped layer unnamed; where the home name cannot be staged into, a canonical built-in runs shipped through the interpreter instead, or dies naming the helper where no shipped asset stands, an unmanaged staged file never its own asset.

| Place | What it is | Page |
| --- | --- | --- |
| `~/.developer-dashboard/` | The home runtime layer, always present in the chain. Home is `HOME`, then `USERPROFILE`, then `HOMEDRIVE` plus `HOMEPATH` | [First-Run](First-Run) |
| `~/.d2/` | A home layer in its own right, read before `~/.developer-dashboard/` where both exist, and the home write target where only that name exists. A newly enabled Docker marker is written under `~/.developer-dashboard` when it exists or neither name exists, otherwise `~/.d2` | [Docker](Docker) |
| `<project>/.developer-dashboard/` | A project layer. Its config, pages, custom commands, hooks and skills shadow the same names from higher layers; a canonical built-in is terminal and never shadowed | [Namespacing](Namespacing) |
| Plain ancestor directories | Their `.env` and `.env.pl` files load in the same interleaved pass, each directory's plain files before the runtime roots under it | [EnvFiles](EnvFiles) |
| `~/perl5/` | The user Perl tree the installer and shared skill `cpanfile` installs use, with `~/perl5/lib/perl5` on child library paths | [Installation](Installation) |
| `~/node_modules/` | Where a skill `package.json` install merges its packages, after staging in a private workspace | [Skills](Skills) |

Layer comparisons normalise canonical path identities, so symlinked aliases
such as macOS `/var/...` and `/private/var/...` are one location, not two.

## Inside a runtime layer

| Path | What lives there | Page |
| --- | --- | --- |
| `config/` | `config.json`, `api.json`, `routes.json`, `docker/` and `auth/`. `DEVELOPER_DASHBOARD_CONFIGS` or a config overlay can move the writable root | [Runtime](Runtime) |
| `config/config.json` | The main configuration. Created as `{}` only when missing, and left intact by a repeated `d2 init` | [Runtime](Runtime) |
| `config/api.json` | Saved Ajax machine-auth groups, digests and exact routes only | [Access](Access) |
| `config/routes.json` | Canonical custom paths, reached only where no dispatcher pattern matches at all | [Namespacing](Namespacing) |
| `config/docker/<service>/compose.yml` | An isolated service base file. A project copy wins over the home copy | [Docker](Docker) |
| `config/docker/<service>/development.compose.yml` | Layered after the base only while a `develop.yml` marker exists in any matching folder | [Docker](Docker) |
| `config/docker/<service>/develop.yml` | The development marker, toggled by `d2 docker development enable` and `disable` | [Docker](Docker) |
| `config/docker/<service>/disabled.yml` | The disabled marker. Any matching layer carrying it skips the service | [Docker](Docker) |
| `config/auth/users/<name>.json` | Helper user records in every layer, <name> the account identity, nearest governing, written by the program | [Access](Access) |
| `config/auth/.accounts.lock` | The one account lock, normally at the home-end visible root, serialising add, rotation, removal, named revoke and the login writes, readers never; stable, holding no record. Where the home-end lock cannot be taken, bulk revoke locks each reachable copy in its own layer, and where that lock open is refused, or the home auth directory never stood and cannot be made, with no copy in the refused layer an add, rotation or removal degrades to each standing layer's own lock, a layered account still failing loud whole, so the name can stand in a reachable layer too | [Access](Access) |
| `config/postman/` | The neutral default Postman collection directory, created when the folder accessor is asked for it | [Namespacing](Namespacing) |
| `dashboards/` | Saved pages, below. `DEVELOPER_DASHBOARD_BOOKMARKS` can move it | [Pages](Pages) |
| `cli/` | User commands and their hooks, below | [Namespacing](Namespacing) |
| `cli/dd/` | Dashboard-managed built-in helpers in the home layer, the only helpers `d2 init` may add or update. User commands beside them are never overwritten | [Runtime](Runtime) |
| `hooks/` | Main-gate hooks: every executable file directly under a layer's `hooks/`, in sorted order, deepest layer first, before every command. No `hooks/` directory anywhere changes nothing | [CLI-Reference](CLI-Reference) |
| `skills/<repo-name>/` | Installed skills, below | [Skills](Skills) |
| `certs/server.crt` and `certs/server.key` | The generated self-signed certificate and key, in the home runtime layer, reused while they match the expected profile and regenerated when they do not | [Security](Security) |
| `logs/` | The log files below | [Runtime](Runtime) |
| `cache/` | Runtime cache, including open-file Java and Maven source caches and, in the home layer, node package install staging | [Runtime](Runtime) |
| `tmp/` | The layer temporary directory | [Runtime](Runtime) |
| `local/` | Runtime-local Perl modules installed by `d2 cpan`, with `local/lib/perl5` inferred by saved Ajax workers | [Runtime](Runtime) |
| `cpanfile` | The `requires` lines `d2 cpan` appends for that local tree | [Runtime](Runtime) |
| `ddfile` | In the home root, the registry of explicit skill source installs only, each registered once, so bare `d2 skills install` can reinstall that list into the home skills root. It is not a complete inventory: dependent skills are not registered there, but a rebuild still restores them, because reinstalling each registered skill runs its own manifests again - its `ddfile` dependencies into the home skills root where no copy stands, its `ddfile.local` dependencies into that skill's private `skills/` tree. Sources installed by `d2 skills install --ddfile` from a directory's own manifest are the ones a rebuild from the home file alone omits, so keep those manifests and re-run `--ddfile` where they stand. Three limits: a local source is registered exactly as supplied, so a relative path resolves from wherever the rebuild runs and can mean a different directory there - install local skills by absolute path; a branch chosen with `-b` is not registered, so a clean rebuild clones `master`, then `main`, though reinstalling over a standing checkout keeps its branch; and a dependency already standing is skipped without reading its own manifest, so its missing dependencies stay missing until it is installed explicitly | [Skills](Skills) |
| `.env` and `.env.pl` | The layer environment files | [EnvFiles](EnvFiles) |
| `.gitignore` | In the home root, skill trees are registered here without duplicates so clones stay out of runtime Git status. An existing `.gitiignore` spelling is honoured for compatibility | [Skills](Skills) |

## Saved pages

| Path | What lives there | Page |
| --- | --- | --- |
| `dashboards/<id>` | One saved bookmark document, no extension needed, in the separator-line format. A file whose raw content is an HTTP or HTTPS URL redirects instead, and a local route is forwarded inside the dashboard | [Pages](Pages) |
| `dashboards/index` | The dashboard index page; `/apps` redirects to `/app/index` | [Pages](Pages) |
| `dashboards/ajax/<file>` | Saved Ajax handlers, run as real processes and streamed back. Perl by default, with shebang, Python and Windows script runners recognised | [Namespacing](Namespacing) |
| `dashboards/nav/` | Shared navigation fragments, including `*.tt`, loaded into the nav strip above saved pages. Fragments, not pages | [Skills](Skills) |
| `dashboards/public/js/`, `dashboards/public/css/`, `dashboards/public/others/` | Static assets served under `/js/`, `/css/` and `/others/` | [Namespacing](Namespacing) |
| `dashboard/public/<type>/` | The older singular public root the web layer also checks | [Namespacing](Namespacing) |
| Template fragments beside a page | Template Toolkit includes resolve from the layered dashboards roots, or by an explicit runtime skill path | [Pages](Pages) |

Writes go to the deepest layer's dashboards root; reads walk the layers, so a
child layer with only a placeholder still falls back to the nearest inherited
real page or collector state.

## Commands and hooks

| Path | What lives there | Page |
| --- | --- | --- |
| `cli/<command>` | A user command file | [Namespacing](Namespacing) |
| `cli/<command>/run` | A directory-backed custom command. That pattern belongs to dashboard-wide commands, not skill commands | [Skills](Skills) |
| `cli/<command>.d/` | Executable hook files for a command, in sorted order before it. Later hooks stop only when a hook writes `[[STOP]]` to stderr; a plain non-zero exit is not a stop | [Skills](Skills) |
| `cli/update` or `cli/update/run` | The user update command `d2 update` runs, project first, then the home fallback | [Runtime](Runtime) |
| `cli/update/` and `cli/update.d/` | Sorted update hook files, run before that command | [Runtime](Runtime) |
| `hooks/<name>` | A main-gate hook, run with the full command line as typed. A `[[STOP]]` marker ends the invocation before the command runs | [CLI-Reference](CLI-Reference) |
| `cli/dd/_dashboard-core` | The staged shared helper runtime the thin `d2` entrypoint execs, beside dedicated helpers for a few built-ins | [Runtime](Runtime) |

Executable `.go` hooks run through `go run`; executable `.java` hooks compile
with `javac` and run through `java`. On Windows, `.ps1`, `.cmd`, `.bat` and
`.pl` runners resolve without assuming a Unix shell.

## A skill tree

Installed skills live under the active layers' skills roots. Installing writes
into the deepest participating layer, and the deepest matching repo name is
the active skill.

| Path | What lives there | Page |
| --- | --- | --- |
| `skills/<repo-name>/cli/` | Executable skill commands, run as `d2 <repo-name>.<command>` and not installed into the system `PATH` | [Skills](Skills) |
| `skills/<repo-name>/cli/<command>.d/` | Command hooks, with `RESULT` and `LAST_RESULT` between them | [Skills](Skills) |
| `skills/<repo-name>/cli/.env` and `cli/.env.pl` | Skill command environment, applied after the skill root files | [EnvFiles](EnvFiles) |
| `skills/<repo-name>/config/config.json` | Skill-owned JSON, guaranteed to exist, merged under `_<repo-name>` | [Skills](Skills) |
| `skills/<repo-name>/config/api.json` | Skill Ajax machine-auth fragments. Updates never rewrite installed skill files | [Access](Access) |
| `skills/<repo-name>/config/routes.json` | Canonical custom paths for the skill's pages, Ajax handlers and assets | [Namespacing](Namespacing) |
| `skills/<repo-name>/config/docker/` | Skill-local Compose files, in service discovery after the home root and before deeper project overrides | [Docker](Docker) |
| `skills/<repo-name>/dashboards/` | Bookmark files, including `dashboards/index` for `/app/<repo-name>` | [Skills](Skills) |
| `skills/<repo-name>/dashboards/ajax/` | Skill Ajax handlers under `/ajax/<repo-name>/...` | [Skills](Skills) |
| `skills/<repo-name>/dashboards/nav/` | Nav fragments that also join the shared strip, so every installed skill can contribute top-level nav at once | [Skills](Skills) |
| `skills/<repo-name>/dashboards/public/js/`, `css/`, `others/` | Skill static assets under the matching prefixes | [Skills](Skills) |
| `skills/<repo-name>/lib/Dashboard.pm` | An optional Dancer2 extension registering routes, settings and request hooks on the shared app, loaded once at server startup | [Skills](Skills) |
| `skills/<repo-name>/lib/Folder.pm` and `lib/File.pm` | Skill directory and file aliases, resolved read-only with the same method rules as the path and file commands | [Collectors](Collectors) |
| `skills/<repo-name>/state/` | Persistent skill-owned state | [Skills](Skills) |
| `skills/<repo-name>/logs/` | Persistent skill-owned logs | [Skills](Skills) |
| `skills/<repo-name>/skills/<sub-skill>/` | Nested child skills, extending the same dotted commands and route prefixes across levels | [Skills](Skills) |
| `skills/<repo-name>/perl5/lib/perl5/` | Skill-local Perl dependencies from `cpanfile.local` | [Skills](Skills) |
| `skills/<repo-name>/.env` and `.env.pl` | Skill environment, loaded only when a skill command or hook is actually running. A local source needs `VERSION` in `.env` | [EnvFiles](EnvFiles) |
| `skills/<repo-name>/.disabled` | The disabled marker. Disabled skills drop out of skill routes and the shared nav until re-enabled | [Skills](Skills) |
| `skills/<repo-name>/ddfile`, `ddfile.local` | Dependent skill lists | [Skills](Skills) |
| `skills/<repo-name>/aptfile`, `apkfile`, `dnfile`, `wingetfile`, `brewfile` | System package declarations; `wingetfile` lines are exact winget package ids, Windows only | [Skills](Skills) |
| `skills/<repo-name>/package.json`, `requirements.txt`, `cpanfile`, `cpanfile.local`, `Makefile`, `dockerfile` | The remaining dependency steps, in install order | [Skills](Skills) |
| `skills/<repo-name>/.git/` | A cloned skill keeps its repository | [Skills](Skills) |

## Logs

Logs sit in the active layer's `logs/`, apart from collector transcripts,
which sit with collector state.

| Path | What lives there | Page |
| --- | --- | --- |
| `logs/dashboard.log` | The dashboard web log, printed by `d2 log web`. A spawned process also writes a `.stderr` sibling | [Runtime](Runtime) |
| `logs/collectors.log` | The combined collector log, with its own `.stderr` sibling for loop workers | [Collectors](Collectors) |
| `logs/prompt.log` | The prompt log file the registry names | [Prompt](Prompt) |
| `logs/auth.log` | The auth log file the registry names | [Access](Access) |
| `logs/web-lifetime-owner-watcher-<pid>.log` | The watcher log for a runtime whose starter opted into a lifetime owner | [Runtime](Runtime) |
| `<state>/collectors/<name>/log` | One collector transcript, the file rotation cuts on entry boundaries | [Collectors](Collectors) |

`d2 log` and `d2 logs` combine the web and collector logs, with `--tail`,
`-t` timestamps and `-f` following. Collector timestamps use machine local
time with an explicit numeric offset.

## State

State does not live in the layer. Each runtime gets a hashed state root in the
shared temp tree, `/tmp/<user>/developer-dashboard/state/<key>/` in the
documented Unix shape, where the key is a 32-hex identity of the runtime root.
`DEVELOPER_DASHBOARD_STATE_ROOT` can move the base. State directories are
created owner-only, and the housekeeper removes stale hashed roots and old
Ajax and result temporary files. Cannot-tell is never stale: an aged root nobody can attribute from its `runtime.json`, or whose recorded layer storage cannot judge, is held whole and named under `held` in the report, sessions standing.

| Path | What lives there | Page |
| --- | --- | --- |
| `<state>/runtime.json` | The runtime-root identity metadata, rewritten for the state root it names, so a live root, a stale one and one nobody can attribute can be told apart - and the last is held, never deleted | [Runtime](Runtime) |
| `<state>/web.json` | Persisted web service state. Shutdown and duplicate detection do not trust it alone; processes are validated by environment marker or title | [Runtime](Runtime) |
| `<state>/web.pid` | The web service pid file | [Runtime](Runtime) |
| `<state>/collector-supervisor.json` and `collector-supervisor.pid` | The watchdog supervisor record and pid | [Collectors](Collectors) |
| `<state>/collectors/<name>.pid` | One managed loop pid file | [Collectors](Collectors) |
| `<state>/collectors/<name>/job.json` | The persisted job definition the loop was started with | [Collectors](Collectors) |
| `<state>/collectors/<name>/status.json` | Collector status, including watchdog restart metadata | [Collectors](Collectors) |
| `<state>/collectors/<name>/loop.json` | The loop's own persisted state, including its pid, start time and tick counts | [Collectors](Collectors) |
| `<state>/collectors/<name>/stdout`, `stderr`, `combined`, `last_run` | The latest captured run | [Collectors](Collectors) |
| `<state>/collectors/<name>/last_run.seq` | The capture sidecar: one line, `<domain>:<number>`, binding the bare `last_run` timestamp marker to the write-sequence number that capture was issued | [Collectors](Collectors) |
| `<state>/write-sequence` | The standing write-sequence counter for this state root, one bare number. Never reset and never edited by hand: a counter that cannot be read, or does not hold a number, issues no number and is preserved - a collector capture then fails with that error, while an indicator record write still lands, carrying its previous sequence and domain where one stood and no new number where none did | [Collectors](Collectors) |
| `<state>/write-sequence.lock` | The stable lock file carrying the exclusive flock while a number is issued; itself never replaced. A per-writer `write-sequence.<pid>.<time>.<n>.pending` temporary stands only for the moment of the atomic rename over the counter | [Collectors](Collectors) |
| `<state>/indicators/<name>/status.json` | One indicator record, the shared state prompt, menu and browser chrome read | [Prompt](Prompt) |
| `<state>/sessions/<name>.json` | Helper sessions, file-backed, bound to the originating remote address, expiring, and judged against the account as it stands now | [Access](Access) |
| `<state>/ask/` | Per-workspace `d2 ask` transcripts, secured to owner-only permissions | [CLI-Reference](CLI-Reference) |
| Temporary Ajax and result files | Over-long Ajax parameters, query strings and hook payloads spill to temporary files, and the housekeeper removes the older ones left behind | [Collectors](Collectors) |

A child layer has its own state root, and reads fall back across layers where
the guide says so: a placeholder indicator in the child does not pin an
inherited collector at missing when a parent holds a real result.

One counter per state root orders the writes. Indicator record writes and
collector capture writes draw from the same `write-sequence`, starting at
1, to a maximum of 18446744073709551615. In ordinary running a number
is issued once inside its counter domain, and only there, the state root it was issued in: two new roots each
issue 1 first, and the domain carried beside the number is what tells
those matching numbers apart, so a number means something only inside its
own domain. The fields that carry it: an indicator record holds
`write_seq` and `write_domain` for its own write, a collector status holds
`capture_seq` and `capture_domain` beside its `last_run` marker, and the
terminal indicator write for a finished run holds `terminal_capture_seq`,
`terminal_capture_domain` and `terminal_capture_marker`, the exact
generation that run committed.

Capture ownership in the system menu is ordered by sequence number inside
one domain, and that ordering is a bridged-read rule: where the capture
filed under the entry's own name settles the read and carries a non-empty
`last_run`, the menu displays that output directly, with no status or
sidecar agreement check at all. Only a bridged ownership check - the
entry's capture filed under another name - judges the carriers. There,
three-way consistency between status, sidecar and marker is required only
where all three stand: a carrier that does not stand does not vote. A
numbered status whose marker value matches the `last_run` marker is
accepted where no readable sidecar stands, and a sidecar number is
accepted where the status carries no number. Where a numbered status and
a sidecar both stand they must agree on number and domain, beside the
marker, and a disagreement - or a numbered status whose marker does not
match - reads as unjudgeable rather than unnumbered. One exception stands
ahead of the sequence order: a terminal record whose
`terminal_capture_seq`, `terminal_capture_domain` and
`terminal_capture_marker` all match the capture confirms that exact
generation even where its own standing write number lies below the
capture's, as it can where the terminal write could allocate no new
number and kept its previous one. Otherwise file modification time is
the fallback where both writes are numbered but their domains differ, the
numbers saying nothing across domains, and where neither write is
numbered; a numbered write stands after an unnumbered capture, and an
unnumbered write before a numbered one. Choosing among several eligible
sibling writes is a further comparison, not that one: the first eligible
write in each counter domain is taken, and those winners are then ordered
by file modification time, so a numbered sibling and an unnumbered one
that both follow the capture are told apart by their stamps, the earlier
stamp first. The numbering exists because causally ordered writes can
share a quantised filesystem stamp.

The counter update is an atomic replacement, not a promise of power-loss
durability: under the lock the next value is written complete to a
per-writer temporary and atomically renamed over the counter, so a reader
sees the old value or the new one whole, never an empty or torn counter,
and an update that cannot complete leaves the previous value intact.
Neither the temporary nor its directory is synced to stable storage, so a
power loss can still roll the counter back to an earlier value. Its three
errors stand in the Errors guide.

## Shipped and installed files

| Path | What lives there | Page |
| --- | --- | --- |
| `bin/d2` | The real installed command, thin by design: a canonical built-in terminal at its exact path - managed staged, shipped through the interpreter, or loud, never shadow or sibling; only an unclaimed name layered custom or skill | [CLI-Reference](CLI-Reference) |
| `share/private-cli/` | The shipped helper scripts, dedicated bodies for a few built-ins and thin wrappers for the rest | [Runtime](Runtime) |
| `app.psgi` | The PSGI entrypoint that wires the web-facing services only, with no collector runner or runtime manager | [Embedding](Embedding) |
| `lib/Developer/Dashboard/` | The modules, guides and skill documentation | [Perl-Modules](Perl-Modules) |

Installed copies resolve the helper assets from the distribution share
directory, so `d2 init` works after a `cpanm` install and not just from
a source checkout. There is no shipped seeded-pages or examples
directory in `share/`; the built-in provider pages are generated in
code, and `share/public/` carries the bundled browser assets.

## Naming a place instead of typing it

The path registry exposes standard aliases, so commands and collector `cwd`
values can name a root: `home`, `home_runtime`, `project_runtime`, `runtime`,
`state`, `cache`, `logs`, `dashboards`, `bookmarks`, `cli`, `config`,
`collectors` and `indicators`, plus your configured `path_aliases`. The file
registry names `prompt_log`, `collector_log`, `dashboard_log`,
`global_config`, `dashboard_index`, `auth_log`, `web_pid` and `web_state`,
plus your `file_aliases`. See [CLI-Commands](CLI-Commands),
[API-Reference](API-Reference), [All-Functionality](All-Functionality),
[WebSocket](WebSocket), [Features](Features), [Manual](Manual), [FAQ](FAQ)
and [Contributing](Contributing).
