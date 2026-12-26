<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
<!-- routes and features claims re-read at master cdf579729e1ebc447b4efce60ac4f194222feaa3, the base of the documentation branch carrying them; the page stamp above stands, because the rest of this page was not re-verified in that pass and a stamp names the tree actually checked. -->
<!-- partial pass at master 7ef67dbab30035a5a73d90f3f4f1f64bd7666dae: the legacy page name sentences of the Doctor entry only; the page stamp above stands, because the rest of this page was not re-verified in that pass. -->
# Dictionary

The documented domain terms the guides use, in alphabetical order. Each definition
follows the wording of the guide it links to; the guide is the full account.
Where the guides name a thing without defining it, the entry says so rather
than guessing.

## Action

A configured task attached to a page, run with its working directory,
environment and timeout settings, for example `d2 action run system-status
paths`. Saved bookmark routes such as `/app/index/action/...` work without
the transient URL flag. See [Pages](Pages) and [Namespacing](Namespacing).

## Ajax handler (saved)

Perl code stored under the saved dashboard ajax tree by the `Ajax` helper
in a page CODE block, usually with an explicit `file => 'name.json'`,
served at a stable endpoint such as `/ajax/name.json?type=text` for a saved page, or the skill-prefixed `/ajax/<skill>/name.json?type=text` for a skill page, unless, for a skill page only, a custom ajax route targets that handler file itself, when that route's path is used instead; a custom page route does not change the Ajax URL, and a saved page keeps its helper-generated URL even where a root custom route targets its handler, because the helper looks routes up only where a skill name stands. It runs
as a real process and streams stdout and stderr to the browser as they
happen. The runner is by extension and shebang, not extension alone:
`.pl` Perl and `.py` Python unconditionally; `.ps1`, `.cmd`, `.bat`,
`.sh` and `.bash` always to `command_argv_for_path`, shebang first there
and their own runner with none, so on Unix a saved `.sh` file with a Perl
shebang runs with Perl; every other name, `.js`, `.go` and `.java`
included, to the resolver only where a shebang stands and Perl with none,
so a shebang-less `.js` is Perl, never node. In that resolver, on Windows
a recognised Perl shebang, or a `sh` or `bash` shebang in the
`#!/usr/bin/env` or `#!/bin/` forms, is honoured, and any other shebang
falls back to the extension rules, node, Go or Java for `.js`, `.go` or
`.java`; on POSIX a non-Perl shebang executes the file itself and needs
its executable bit.
See [Namespacing](Namespacing).

## API group

One entry in the machine-auth registry: a key name, a stored SHA-256 hex
digest of the raw secret, and the exact saved Ajax routes it may call.
Managed with `d2 api`. See [Access](Access).

## API key

The machine credential for saved Ajax routes. A non-admin remote caller
sends `X-DD-API-Key` and `X-DD-API-Secret`; the dashboard hashes the raw
secret with SHA-256 and compares it with the stored digest. The guides
use "API key", not "access key". See [Access](Access) and
[Namespacing](Namespacing).

## Bookmark

The saved page document itself, in the original separator-line format
with directive headers such as `TITLE:`, `STASH:`, `HEAD:`, `HTML:` and
`CODE1:`. `BOOKMARK: some-id` names the id `/app/some-id` resolves. A
saved bookmark whose raw content is not a document is read as a target:
an HTTP(S) URL or a scheme-relative `//host/path` redirects, a local
token URL is resolved in place where its check passes, and an internal
path is dispatched inside the server as a GET with the request
parameters merged over the target's own. See [Pages](Pages) and
[Formats](Formats).

## Bootstrap (shell)

The generated shell integration from `d2 shell bash`, `zsh`, `sh` or
`ps`: the prompt adapter, `cdr`, `dd_cdr` and `which_dir` functions, and
live tab completion for `d2`. `d2` itself is a real installed command and
does not depend on it. See [Prompt](Prompt).

## cdr

The shell function that changes directory by saved alias, then, with
further arguments, by AND-matched regex search beneath the alias root or
the current directory. One match moves; several print the list.
`which_dir` is the same selection printed instead of taken. See
[Manual](Manual) and [Prompt](Prompt).

## Checker

The older word for a collector job, kept in
`DEVELOPER_DASHBOARD_CHECKERS`, which limits enabled collector or checker
jobs to a colon-separated list of names. See [EnvFiles](EnvFiles).

## Child skill

A skill folder inside another skill's own `skills` tree, with a config of
its own. Its collectors join the fleet under names qualified by both
skills, and its pages extend the parent's routes. Also called a nested
skill or sub-skill. See [Skills](Skills).

## CODE block

A numbered Perl section of a page, `CODE` followed by any digits,
`CODE9999:` included, with no cap at 1000 in either parser. `CODE0` to
`CODE1000` is a declared legacy key list, not the limit. Earlier CODE
blocks run before Template Toolkit rendering, so they can feed the stash
the page body reads; returned hashes and arrays are also dumped into the
runtime output area. See [Pages](Pages).

## Collector

A background or on-demand job that prepares state for the rest of the
dashboard: a shell `command` or Perl `code`, on an `interval` or a
five-field local-time `cron`, storing stdout, stderr, exit code and
timestamps as file-backed runtime data. Definitions come only from
dashboard configuration JSON. See [Collectors](Collectors).

## Collector loop

The managed process that runs one collector on its schedule, under a
watchdog supervisor. Its uptime, not its state file's, is what
`d2 collector list` shows. See [Collectors](Collectors) and
[Runtime](Runtime).

## Companion

The realtime companion: the WebSocket stream server, which runs as a
routine inside the web process, not as a child process, and ends when the
web process exits. See [WebSocket](WebSocket) and [Runtime](Runtime).

## Config

`config/config.json` in a runtime layer, the single source of truth for
path aliases, providers, collectors and Docker Compose overlays, merged
across layers. `d2 config init` creates it as `{}` if missing and leaves
an existing file untouched. See [EnvFiles](EnvFiles) and
[Collectors](Collectors).

## Custom CLI extension

An executable file under a layer's `cli/` that provides an unknown
top-level subcommand, in Perl, Python, JavaScript, Go, Java, shell or
PowerShell forms. Project layers are searched before home. See
[Namespacing](Namespacing).

## Custom route

A canonical public path declared in `config/routes.json`, pointing at a
saved app page, skill page, Ajax handler or public asset. A custom path
is reached only where no dispatcher pattern matches at all, which is
stricter than after a miss: a missing smart-route target returns its
handler result, 404 included, and never falls through, so a custom path
under a matching pattern is silently dead. See
[Namespacing](Namespacing).

## d2

The one public command: a thin switchboard that runs the main gate and
layered hooks, stages dashboard-managed helpers, resolves a canonical
built-in terminal at its exact path - managed, shipped through the
interpreter, or loud, never shadow or sibling - and only an unclaimed
name layered custom or skill, and execs it. See
[CLI-Reference](CLI-Reference).

## DD-OOP-LAYERS

The runtime contract for the whole local ecosystem. Starting at the home
directory and walking down to the current working directory, every
existing `.developer-dashboard/` and `.d2/` runtime directory
participates; at the same depth `.developer-dashboard/` has priority and
is the write target. The deepest root takes writes; pages, nav, config,
collectors, indicators, auth state, Docker folders, skills and hooks are
inherited across the full chain. Existing means judged: an
unjudgeable layer name is skipped by tolerant ordinary discovery,
never absent, and loud on the auth and session roads, strict except bulk revoke, which attempts the reachable roots beside the failure; a faulty config overlay is excluded, never followed, and named while the healthy base accounts are still cut, and an unjudgeable `.git` outside the home ends the tolerant climb at no project, the home layer alone and never an outer one, the dropped layer unnamed.
See [Namespacing](Namespacing).

## DDDC

The environment variable exported during Compose execution naming the
runtime `config/docker` directory, so compose YAML can use `${DDDC}`
paths. Participating skills also get `<skill-name>_DDDC`. See
[Docker](Docker).

## ddfile

A list of skill sources. The home root `~/.developer-dashboard/ddfile`
registers every explicitly installed skill, and nothing else - not
`--ddfile` manifest installs or dependent skills - so bare `d2 skills
install` reinstalls that list, into the home skills root only, and
reinstalling each skill runs its own dependency manifests again, so
declared dependencies come back with it; only sources a `--ddfile`
directory manifest installed are omitted by the home file alone. A
project-layer copy is updated by installing its source again from inside
that layer. One exception: uninstall removes the effective copy but
unregisters the source by name, so where the same skill was installed
in both layers the remaining copy stands with no registered source,
and a bare install cannot restore it until the source is installed
explicitly again. The registry's other limits - relative paths,
branches, and standing dependencies - are in [File Layout](File-Layout). A skill's own `ddfile` lists
dependent skills; `ddfile.local` installs them into that skill's private
tree instead. See [Skills](Skills).

## Development overlay

A service's optional `development.compose.yml`, layered after its base
`compose.yml` only while a `develop.yml` marker exists in a matching
service folder. Toggled with `d2 docker development enable` or `disable`.
See [Docker](Docker).

## Directive

The header on a page block's first line - `TITLE:`, `ICON:`, `HEAD:`,
`BOOKMARK:`, `NOTE:`, `STASH:`, `HTML:`, `CODE` followed by any digits, with no cap at 1000 in either parser - which
labels the block in the editor. See [Pages](Pages).

## Disabled marker

The file that takes a thing out of lookup without deleting it:
`disabled.yml` in a Docker service folder skips the service, and a
skill's local disabled marker removes it from dispatch, routes,
collectors, Docker, config and nav until re-enabled. See [Docker](Docker)
and [Skills](Skills).

## Doctor

`d2 doctor`, which audits runtime permissions and staged helper drift
under the home layer's `cli/dd/` (`~/.developer-dashboard/` where it
exists or nothing does yet, `~/.d2/` where only that name stands), and
with `--fix` repairs dashboard-managed helper content and
dashboard-managed shell bootstrap lines in `~/.bashrc`. There is no
operating system, distribution or shell check on that repair: any host
carrying the guard and those lines after it gets the finding,
Debian-family or not. Inside the product it is also the one explicit
rescue for a saved page whose file name is legacy Latin-1 or CP1252
rather than valid UTF-8 - renaming the file yourself outside the product
was always open to you, and listing or opening a page never renames one
silently. An audit names what it finds in the directories it can open
and renames nothing; `--fix` needs no audit before it and renames a
rescuable page to the UTF-8 spelling of its CP1252 reading in that same
run. No-clobber is not the whole gate: a collision after normalisation,
a legacy directory component, a backslash in the relative path, a byte
CP1252 does not define, a UTF-8 basename over 255 bytes, a target the
page id rules reject and a refused hard link are each refused named,
and a legacy spelling that will not unlink leaves both spellings
standing. That check returns nothing where Perl reports Windows or
macOS, a bare platform gate with no filesystem test. See
[Upgrading-and-Diagnostics](Upgrading-and-Diagnostics),
[Manual](Manual) and [Runtime](Runtime).

## Dotted command

The public route to a skill command, `d2 <skill>.<command>`, walking
nested skill roots for forms such as `d2 nest.level1.level2.here`. See
[Skills](Skills).

## Editor Workspace

The browser editor's layout for a page: in a wide window, a section list,
the page's blocks and a guidance panel side by side; at 900px or narrower,
one column, the page's blocks first, then the section list, with the
guidance last. Presentation only; the document model and save behaviour are
unchanged. See [Pages](Pages).

## Envelope

The JSON wrapper every stream frame travels in, naming the subscription
identity, the payload in its own nature, and a `kind` - `output`,
`refusal` or `closing`. The envelope is the whole wire contract. See
[WebSocket](WebSocket).

## Env audit

`Developer::Dashboard::EnvAudit`, which records where a dashboard-loaded
env key came from: its value and the env file. System-provided keys are
left untracked on purpose. See [EnvFiles](EnvFiles).

## Env file

A `.env` of explicit `KEY=VALUE` lines, or a `.env.pl` run directly,
which may set `%ENV` programmatically. Files layer from the home runtime
down to the folder you are standing in; the deeper layer wins, and a
value exported by the invoking shell beats every file. See
[EnvFiles](EnvFiles).

## File alias

A named file in config, added with `d2 file add`, resolved by
`d2 file resolve`, `d2 of` or `Developer::Dashboard::File`. With
`-c`/`--create` only the parent directory chain is created lazily; the
file itself is left absent. See [Manual](Manual).

## GoRoutine

`Developer::Dashboard::GoRoutine`, the distribution-owned XS API for
native worker callbacks, channels and explicit child-process
supervision: `go`, `wait_all`, `channel`, `spawn` and the process
functions. There is no shared state between routines; the earlier
`share` is retired and not exported. Workers execute in cloned Perl
interpreters; no separate GoRoutine distribution is installed. See
[Embedding](Embedding).

## HEAD

The page section holding trusted raw HTML inserted inside the rendered
document's `<head>` element. Tab never seeds it; it is added from the
section rail. Do not place untrusted text there. See [Pages](Pages).

## Helper (login)

An explicit browser account for everyone who is not local admin, created
with `d2 auth add-user`. Passwords are at least 8 characters and stored
with PBKDF2-HMAC-SHA256 at 210,000 iterations. Until one helper user
exists, outsider requests return `401` with no login page. See
[Access](Access) and [Features](Features).

## Helper (staged)

A dashboard-managed built-in command body staged under
`~/.developer-dashboard/cli/dd/` from `share/private-cli/`, refreshed by
`d2 init`. User commands stay in `cli/` and are never overwritten by it.
See [Runtime](Runtime).

## Home runtime

`~/.developer-dashboard/`, the base layer of the runtime chain and the
fallback when no project layer exists. See [Namespacing](Namespacing).

## Hook

An executable file run before a command. Per-command hooks live in
`cli/<command>` or `cli/<command>.d` at each layer, sorted within a
layer, home to deepest; output streams to the terminal and accumulates
as JSON in `RESULT`, with `LAST_RESULT` for the hook that just ran. Only
an explicit `[[STOP]]` marker in a hook's stderr stops the remaining
hooks. See [Namespacing](Namespacing).

## Housekeeper

The built-in collector that is always present, every 900 seconds in Perl
code: it removes stale hashed runtime state roots and leftover temp
files, rotates collector log transcripts where a collector defines
`rotation`, and sweeps expired sessions; what cannot be judged is
held and named, never stale. See [Collectors](Collectors).

## Identity

What a stream subscription names - a collector log, a command run, the
all-collectors status. Every subscriber on the same identity receives the
same stream, from one producer. See [WebSocket](WebSocket).

## Idle rule

When a stream identity has had no listener for 30 seconds, its producer
is terminated and the identity freed. A collector's tail stops; the
collector itself is never touched. See [WebSocket](WebSocket).

## Indicator

The short status record a collector's prepared state drives, read by the
shell prompt, the top-right browser strip and `d2 indicator list`. Exit
code `0` stores `ok`, any other stores `error`; before real output it
appears as missing. The indicator name is an identity key, never display
text. See [Features](Features) and [Collectors](Collectors).

## Init

`d2 init`, which creates the runtime and reports where it lives. Re-running
it keeps an existing `config.json` intact, refreshes dashboard-managed
helpers, and preserves user-owned saved pages. See [Manual](Manual) and
[Runtime](Runtime).

## Isolated service folder

`config/docker/<service>/` in a runtime or skill layer, holding a
service's `compose.yml`, optional `development.compose.yml` and markers,
without entries in dashboard JSON config. Only service names in the
resolved base Compose config are discovered. See [Docker](Docker).

## Layer

One participating runtime directory in the DD-OOP-LAYERS chain, or, for a
same-named skill, one checkout of it: the home checkout is the base
layer, deeper checkouts override file by file and key by key, and what a
child omits falls back to the base. See [Namespacing](Namespacing) and
[Skills](Skills).

## Lazy chain

In Perl, `d2->foo->bar->()`: any bareword method on the `d2()` handle
starts a chain mirroring the CLI's dotted dispatch, and nothing executes
until the chain is terminated with a call. See [Embedding](Embedding).

## Local admin

A request from loopback with a loopback host such as `127.0.0.1`, `::1`
or `localhost`, or a hostname listed under `web.ssl_subject_alt_names`.
No password, no Logout link. Under `d2 serve --ssl` the shortcut is
disabled and even loopback HTTPS requests require a helper login. See
[Access](Access) and [Features](Features).

## macmenu

The per-collector opt-in in the collector's own indicator hash,
`"indicator": { "macmenu": true, "icon": "T" }`, the sole route into the
macOS menu bar item. On macOS it is a move, not a copy: the collector
leaves the `d2 ps1` line. On any other platform it changes nothing. See
[Collectors](Collectors).

## Main gate

Every executable regular file directly under a runtime layer's `hooks/`
directory, run once per invocation before the command is even resolved,
deepest layer first. Its `[[STOP]]` refuses the command entirely, unlike
a per-command hook's. See [CLI-Reference](CLI-Reference).

## Manifest (skill)

There is no single skill manifest. A skill may ship dependency manifests
- `aptfile`, `apkfile`, `dnfile`, `wingetfile`, `brewfile`,
`package.json`, `requirements.txt`, `cpanfile`, `cpanfile.local`,
`Makefile`, `dockerfile`, `ddfile`, `ddfile.local` - installed in that
order, each only when the file exists and the host matches. See
[Skills](Skills).

## Namespace

`Developer::Dashboard::`, under which all project modules are scoped so
the distribution does not pollute the CPAN ecosystem with generic package
names. A skill's config merges under its own key, `_<repo-name>`. See
[Namespacing](Namespacing) and [Skills](Skills).

## Nav fragment

A `nav/*.tt` file under the saved bookmark root, rendered through the
normal page runtime and inserted between the top chrome and the body of
every non-nav page, in sorted filename order. Layers and installed
skills, nested ones included, all contribute; a deeper layer replaces the
same id. See [Features](Features).

## NOTE

One of the page sections, between BOOKMARK and STASH in emission order:
the page description, and visible. A non-empty NOTE is escaped and
rendered as a paragraph above the body, so it is not a private comment
and not editor-rail only. See [Pages](Pages) and [Formats](Formats).

## Page

A saved browser home for links, notes, forms and actions, written with
`d2 page new`, stored with `d2 page save`, rendered at `/app/<id>` or by
`d2 page render` through the same page-runtime path. A saved `index`
becomes the default browser entrypoint. See [Pages](Pages).

## Page bridge

`/js/websocket.js`, the small library pages load instead of hand-rolling
sockets. It defines one global, `D2WS`, with `connect`, `subscribe`,
`unsubscribe`, `resubscribe`, `send`, `onstate` and `runCommand`, plus
automatic reconnect. See [WebSocket](WebSocket).

## Path alias

A named directory in the effective config, added with `d2 path add`, so
`cdr foobar` and `which_dir foobar` keep working across sessions. Skills
can also provide aliases through `lib/Folder.pm`; a config alias wins a
collision. With `-c`/`--create` the target is created lazily on first
resolve. See [Manual](Manual).

## Play

Rendering a page from the editor: the Play button recomposes the visible
blocks, saves the hidden source payload and submits in render mode
against `/app/<id>`. See [Pages](Pages) and [Access](Access).

## Producer

The one thing behind a stream identity - one tail of a collector's log,
one run of a command, or a built-in producer such as `ws:collectors`.
The first subscription starts it; later subscribers join it. See
[WebSocket](WebSocket).

## Prompt (ps1)

`d2 ps1`, the prompt the shell integration draws: a timestamp prefix,
dashboard status and workspace info, a bracketed working directory, an
optional jobs suffix and a trailing branch marker read from on-disk git
metadata. It runs in the compiled native C engine, with no Perl fallback.
See [Prompt](Prompt).

## Registry

The path and file registries resolve the layered home, project and skill
locations used for configuration, pages, logs, collectors and other
runtime data. The API registry is the merged machine-auth list `d2 api`
shows. See [Namespacing](Namespacing) and [Access](Access).

## Rotation

A collector's log retention rule: `lines` keeps the trailing line count,
and `minute` through `months` keep only entries newer than the window.
Both cut on entry boundaries. See [Collectors](Collectors).

## Runtime

The file-backed state and settings the browser, prompt and CLI all share,
so prepared information is read cheaply instead of re-running expensive
checks inline. Also the services' lifecycle: serve, stop, restart, logs.
See [Runtime](Runtime) and [FAQ](FAQ).

## Runtime root

One `.developer-dashboard/` or `.d2/` directory in the chain. The hashed
`state_root`, `collectors_root`, `indicators_root` and `sessions_root`
live under the shared temp state tree instead, and are recreated on a
write resolution if a reboot or temp cleanup removes them; read-only
resolution names them and ensures nothing. See
[Manual](Manual).

## Sandpit

The one clean package per page run in which CODE blocks share state within
a bookmark render without leaking runtime globals into later requests.
See [FAQ](FAQ).

## Seed, seeded

No starter pages are seeded as files: `system-status` and
`project-context` are built-in provider pages generated when resolved.
Configured collector indicators are seeded immediately, so prompt and page strips show them before the
first collector run. See [Manual](Manual), [Runtime](Runtime) and
[Collectors](Collectors).

## Serve

`d2 serve`, which starts the web service in the background by default,
with the configured collector loops alongside it. A fresh runtime binds
`127.0.0.1:7890`, but every serve saves host, port, workers, SSL, editor
and indicators, so a one-off wide bind persists into later plain serves,
and `serve workers N` on a stopped dashboard starts it on `0.0.0.0:7890`
by default, saved host and port ignored and saved SSL reloaded by the background child - a defect; use it only
while running. `--foreground` alone is not saved. On Windows the worker
count is never passed to the server, but a background start still
compares it, so a differing count means the running service is not
reused. See
[Runtime](Runtime).

## Session

A helper session is file-backed, bound to the originating remote address,
expires automatically, and is judged against the account as it stands now
every time it is presented for access, so a successful rotation, removal, username reuse and `d2 auth revoke-sessions` cut it in the visible chain, a copy a loud failure names remains standing and uncut when storage refuses; after storage recovers, rerun revocation in that chain to rotate its epoch. Logging out ends that one session and keeps the account. A workspace session is the tmux session `d2 workspace`
starts, with indicators in a two-line bottom status block. See
[Access](Access), [Manual](Manual) and [Features](Features).

## Singleton and multiple

Collector concurrency. Singleton, the default, skips a due run while an
older run of the same collector is active; multiple starts due runs until
`multiple` are in flight, 2 when omitted. A saved Ajax handler can also
ask for `singleton => 'NAME'`, so a refreshed request replaces the older
matching worker. See [Collectors](Collectors) and
[Namespacing](Namespacing).

## Skill

An isolated package that extends the dashboard with its own `cli/`,
`dashboards/`, `config/`, state and logs, installed from a Git URL,
shorthand name or local checkout into its own skill root, never merged
into the normal runtime folders. Removing it removes only its directory.
See [Skills](Skills).

## Smart route

The longest-prefix dispatcher for `/app`, `/ajax`, `/js`, `/css` and
`/others`, which resolves skill and nested-skill pages, handlers and
assets without copying them into the shared roots. Custom paths stand
behind the patterns, not behind the results: only a path no dispatcher
pattern matches reaches one, a handler 404 never falling through. See [Namespacing](Namespacing) and [Skills](Skills).

## Stash

The page's shared data: a `STASH:` section, values CODE blocks return, read
in the body as `[% stash.foo %]`. Edit and source views keep the raw
placeholder instead of baking in the rendered value. See [Pages](Pages).

## Status strip

The top-right browser chrome: indicator icons, the local username, the
host or IP link and the live date-time line. The indicators run on the
`ws:collectors` stream. `d2 serve --no-indicators` clears the whole area
without changing `/system/status` or the prompt. See [Access](Access)
and [WebSocket](WebSocket).

## Stream

Live output over a WebSocket connection: a collector's log as it is
written, a command's output as it runs, every collector's status, or the
stream server's own status. The server is its own listener, port 7531
unless `web.websocket_port` says otherwise. See [WebSocket](WebSocket).

## Subscription

One text frame after the handshake naming what a page wants to watch, such
as `ws:collector:demo.clock`, `ws:cmd@<dotted.command>?<args>` or
`ws:collectors`. Refusals are named where the socket can carry them; delivery is best effort, so a backed-up or non-reading client may never see one. `unsubscribe
<identity>` leaves one. See [WebSocket](WebSocket).

## Switchboard

What `d2` is: dispatch, helper staging and hook execution, rather than
the subsystem logic, which lives in modules and private helpers. See
[CLI-Reference](CLI-Reference).

## System menu

The supported system menu is macOS only: one D2 menu bar item, never one
per collector, its title a face and the non-empty buckets - good, done,
collecting, not started. Clicking lists the opted-in collectors in
configuration order; clicking an entry runs that collector once where a
persisted job stands for it (a never-run manual collector does nothing
when clicked),
resting the pointer on a collector entry inside the menu shows the hint as a
tooltip, and Option-clicking that entry opens the full last captured detail
while running nothing; the menu bar item itself carries no hint or detail,
and clicking it only lists the collectors. If
no collector opts in, there is no item at all. See [Collectors](Collectors)
and [Features](Features).

## Tombstone

What removing an inherited API group from a deeper child layer writes, so
the parent definition is hidden without editing the parent file. See
[Access](Access).

## Top chrome

The shared bar on editor and rendered pages: share and source links on the
left, the status strip on the right. Read-only mode hides the Share, Play
and View Source links. See [Access](Access) and [Features](Features).

## Transient token

An encoded page or action payload in a URL, from `d2 page encode`.
Browser routes that execute one are disabled by default and return `403`
unless `DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS` is enabled; saved
bookmark routes work without it. See [Namespacing](Namespacing).

## Update

`d2 update`, your user-provided update command: the current project's
`cli/update` or `cli/update/run` first, otherwise the home fallback, after
any sorted hook files. It is not a built-in upgrade. See [Runtime](Runtime).

## Watchdog

The supervisor managed collector loops run under. If a loop dies
unexpectedly it restarts it and records the attempt. `attention_required`
is one of three things, not simply too many crashes: the job lookup
itself died, stopping a stalled loop failed, or the restart budget
inside the window ran out, a budget counting stalled-but-alive recycles
as well as deaths. Read `watchdog_last_error` for which. See [Runtime](Runtime).

## Which

`d2 which <target>`, which prints the resolved command file and each
participating hook in runtime execution order, before you run anything.
A custom or skill file is the file that runs; a canonical built-in's
staged path is judged no further, and where dispatch would run shipped
code or die loud `which` still names it, so it is not proof.
`--edit` opens the resolved file instead. See [Manual](Manual).

## Workspace

Two uses. The Editor Workspace is the browser editor's layout, above.
`d2 workspace <workspace-ref>` starts an interactive tmux workspace, with
`-d`/`--docker` running Compose from the registered alias directory and
starting the session inside its configured `workspace` service; its
indicators sit on the first row of a two-line bottom status block. The
guides give no fuller account of the tmux workspace than that. See
[CLI-Reference](CLI-Reference) and [Features](Features).
