<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
# Architecture

> Authored in the repository under docs/wiki. Verified from the code
> at the verified commit named in the footer of this page: the NAME and
> DESCRIPTION POD in each module, the actual `use` and `require`
> statements, and the object wiring in the entry points. Where the POD
> does not state a design intention, this page does not claim one. The
> repository is the source of truth, and each module's own POD, indexed
> in [API Reference](API-Reference), is the reference for that module.

Developer Dashboard is one Perl distribution, `Developer::Dashboard`,
with its modules under `lib/`, a thin `d2` command, staged private CLI
helpers, and one compiled XS bundle. The browser interface, the command
line, the shell prompt and the scheduled checks all work over the same
runtime data. See [Manual](Manual) for the user view and
[Namespacing](Namespacing) for the shared runtime parts in brief.

## Two kinds of layer

The word "layer" means two different things here, and keeping them apart
makes the rest of this page easy to read.

**Runtime layers (`DD-OOP-LAYERS`)** are directories on disk. Starting
at the home directory and walking down through every parent directory
until the current working directory, every existing
`.developer-dashboard/` and `.d2/` runtime directory participates. When
both names exist at the same depth, both are searched independently;
`.developer-dashboard/` has priority over `.d2/` at that depth and
remains the write target. The deepest available runtime root is the
write target, but bookmarks, navigation fragments, config, collectors,
indicators, auth and session state lookups, the runtime
`local/lib/perl5`, Docker Compose service folders, skills and custom
CLI hooks are inherited across the full chain instead of only a single
project-or-home split. That contract is described in
[Namespacing](Namespacing); [EnvFiles](EnvFiles) covers the same chain
for environment files, [Skills](Skills) for skill lookup, and
[Collectors](Collectors) for collector state. Existing means
judged: a layer name storage cannot judge is skipped by tolerant
ordinary discovery, not absent; the auth and session roads are strict and loud over it, `revoke-sessions --all` alone attempting the reachable roots beside the collected failure.

**Code layers** are the groups of modules below: entry points, command
helpers, registries and configuration, stores, pages, collectors, the
web stack, skills, concurrency, native code and platform helpers. Code
layers call downwards in the main, with a few named exceptions called
out in the table.

## The shape at a glance

```
  You, in a shell          Your Perl program        A browser
        |                         |                      |
        v                         v                      v
    bin/d2              Developer::Dashboard     Web::Server (PSGI)
  (switchboard)           d2() -> Handle         -> Web::DancerApp
        |                         |                      |
        |  hooks, env,            |  paths in-process,   v
        |  command lookup         |  other commands    Web::App
        v                         v  through bin/d2      |
  private CLI helpers  <----------+                      |
  (share/private-cli,                                    |
   _dashboard-core)                                      |
        |                                                |
        +--> CLI::* command modules                      |
        |                                                |
        v                                                v
  +--------------------------------------------------------------+
  | Runtime services, wired by hand with named arguments         |
  |                                                              |
  |  PathRegistry -> FileRegistry -> Config                      |
  |  EnvLoader / EnvAudit / EnvInclude                           |
  |  PageStore, PageResolver, PageDocument, PageRuntime,         |
  |    ActionRunner, Auth, SessionStore                          |
  |  Collector, CollectorRunner, CronSchedule, IndicatorStore,   |
  |    Prompt, Housekeeper, Doctor, DockerCompose                |
  |  SkillManager, SkillDispatcher                               |
  |  RuntimeManager -> web service, collector loops,             |
  |                    WebSocket companion                       |
  |  SystemMenu -> SystemMenu::Runner -> System::Menu            |
  +--------------------------------------------------------------+
        |                    |                       |
        v                    v                       v
  DD-OOP-LAYERS        GoRoutine               Platform and
  on disk: home        routines, channels,     small helpers
  -> ... -> project    contexts, spawn
                             |
                             v
                     One XS bundle (xlib/)
                     GoRoutine engine and processes,
                     Ps1 prompt engine, HTML escaping,
                     PBKDF2, file watching, system menu
                             |
                             v
                     native/ menu helper (macOS)

  d2 ps1 -> Developer::Dashboard::Ps1 -> the C prompt engine
            (it does not load the Perl module graph above)
```

## How the objects are built

The object style is plain Perl. There is no Moose, Moo or similar object
system in `lib/`; constructors take named arguments and bless a hash
reference, and collaborators are passed in rather than built inside.
Inheritance is almost absent: `Developer::Dashboard` inherits from
`Exporter`, and `Web::StarmanHandler` and `Web::StarmanServer` subclass
their Plack and Starman parents. Everything else composes.

The composition root you can read is `share/private-cli/_dashboard-core`,
the private core behind most built-in commands, staged where managed and shipped through the interpreter where not. In order, it builds:

1. `PathRegistry`, then `FileRegistry` from it.
2. `IndicatorStore` and `Collector` from the paths, then
   `CollectorRunner` from the collectors, files, indicators and paths.
3. `Config` from the files and paths, after which the configured file
   aliases are registered back into the file registry.
4. `PageStore`, `PageRuntime` (files, paths, configured path aliases),
   `Auth`, `ActionRunner`, and `PageResolver` from the actions, config,
   pages and paths.
5. `DockerCompose`, `Doctor`, `Housekeeper`, `Prompt` (paths and
   indicators) and `SessionStore`.
6. `RuntimeManager` from the config, files, paths and collector runner,
   plus an `app_builder` code reference. The web stack is loaded inside
   that code reference, at the moment a server is actually built, and
   nowhere else, so a command that never serves does not carry the web
   and SSL load. The builder constructs `Web::App` from the actions,
   auth, config, pages, prompt, page runtime, resolver and sessions,
   then `Web::Server` around it.

`app.psgi` in the repository root wires only the web-facing subset, in
its own order: `PathRegistry`, `FileRegistry`, `Config`, `PageStore`,
`IndicatorStore`, `PageRuntime`, `Auth`, `ActionRunner`,
`PageResolver`, `Prompt`, `SessionStore`, `Web::App`, then
`Web::Server` for its PSGI application. It wires none of `Collector`,
`CollectorRunner`, `Doctor`, `Housekeeper`, `DockerCompose` or
`RuntimeManager`, so a PSGI host gets the pages and routes with no
collector loops, watchdog, WebSocket companion or lifecycle manager.
The listening host and port belong to the PSGI host tool; `psgi_app`
binds nothing. Most
constructors that need the paths registry refuse to build without it,
through the shared guard in `PathsRegistryArg`.

## The code layers

| Layer | Modules | Responsibility | Calls |
| --- | --- | --- | --- |
| Entry points | `bin/d2`; `Developer::Dashboard`, `Handle`; `app.psgi` | `d2` is a thin switchboard: bootstrap, the main hook gate, layered per-command hooks, staging built-in helpers, resolving a canonical built-in terminal at its exact path (managed, shipped through the interpreter, or loud; never shadow or sibling) and only an unclaimed name layered custom or skill, then exec. `use Developer::Dashboard` exports `d2()` and the GoRoutine functions, and makes `env->include(...)` available. | `bin/d2` loads `CLI::Help`, `InternalCLI`, `CLI::Suggest`, `Runtime::Result`, `Platform`, `EnvLoader`, `EnvAudit`, `PathRegistry`, `SkillManager` and friends, then execs a helper, a custom command or a skill command. `Handle` builds `PathRegistry`, `FileRegistry` and `Config` for in-process paths, and shells out to `d2` for everything else. |
| Command helpers | `share/private-cli/*` (including `_dashboard-core`), `InternalCLI`, `CLI::*` | The real built-in command implementations, staged under `~/.developer-dashboard/cli/dd/` instead of exposed as global commands. `CLI::Help` is the canonical help and action catalog that help and completion share; the rest cover paths and files, open-file, structured data queries, skills, which, completion, suggestions, progress, runtime control, upgrade, API keys, ask, source, ticket and table helpers. | Helpers load the runtime services and the `CLI::*` module for their command. `CLI::*` modules call `PathRegistry`, `FileRegistry`, `Config`, `JSON`, `Platform` and, where relevant, `SkillManager` and `SkillDispatcher`. `CLI::OpenFile` composes its chooser, grep, ripgrep, Java source and utility modules. |
| Registries, config, env | `PathRegistry`, `FileRegistry`, `Config`, `EnvLoader`, `EnvAudit`, `EnvInclude`, `PerlEnv`, `PathIdentity`, `PathsRegistryArg`, `Runtime::Result` | The central logical directory registry used across the runtime, shell helpers and background services, including the runtime layer chain; logical file names mapped to concrete files; global and repo-local configuration merged by logical identity, so deeper layers override fields without discarding inherited defaults; layered `.env` and `.env.pl` loading with provenance; hook `RESULT` and `LAST_RESULT` accessors. Discovery is tolerant everywhere except the auth seat: the users and sessions roots are strict, dying loud over a layer or project marker storage cannot judge, with one exception - bulk revoke collects that failure and attempts the reachable roots, still exiting non-zero, reusing no tolerant snapshot, and read-only resolution ensures nothing, so a session recheck stays a read and an unstageable home bricks no unrelated command. | `Config` calls `JSON` and `FileRegistry`. `EnvLoader` calls `EnvAudit`, `EnvInclude`, `PerlEnv` and `PathIdentity`. `PathRegistry` is near the bottom: `JSON`, `PathIdentity` and the older `Folder` wrapper. |
| Stores | `PageStore`, `Collector`, `IndicatorStore` and `IndicatorStore::Watch`, `SessionStore`, `Auth` | File-backed state, one owner per kind: saved page documents and transient encoded page transport; collector job definitions, status, latest outputs and log transcripts with retention; small status indicators for the prompt and dashboard views; helper login sessions on disk; the local-first trust model and helper user records, every account writer in a chain normally serialised by one home-end `.accounts.lock`, readers never, bulk revoke falling back per copy where that lock cannot be taken and an add, rotation or removal degrading to each standing layer's own lock where that lock open is refused, or the home auth directory never stood and cannot be made, with no copy in the refused layer, a layered account still loud whole. | Stores take the paths registry and call `JSON`, `Codec`, `TimeUtils`, `IsoTimestamp` and similar small helpers. `Auth` calls `Crypto::PBKDF2` for password stretching. `IndicatorStore` calls `CronSchedule`, its optional filesystem `Watch`, and `Collector`. |
| Pages and actions | `PageDocument`, `PageResolver`, `PageRuntime` and `PageRuntime::StreamHandle`, `ActionRunner`, `Codec` | The common page model for saved, transient encoded and provider-generated pages; resolving pages from saved files and generated sources into that model; Template Toolkit rendering and `CODE*` block execution with captured output; built-in and trusted command actions, including encoded action payloads. | `PageResolver` is handed the actions, config, pages and paths. `PageRuntime` calls `EnvLoader`, `Platform`, `DataHelper`, `Zipper`, `Folder`, `GoRoutine`, and also `RuntimeManager` and `CollectorRunner`, so this is not a strictly downward edge. `ActionRunner` calls `CommandRunner` and `GoRoutine`. |
| Collectors, indicators, prompt | `CollectorRunner`, `CronSchedule`, `CommandRunner`, `ProcessSupervision`, `Prompt`, `Ps1`, `Housekeeper`, `Doctor` | Collector jobs on demand and as managed background loops: scheduling, timeouts, process naming, persisted loop state, shell and Perl collectors, indicator icons from stdout JSON. `CronSchedule` is pure parsing and matching; it keeps no state and never decides whether a job should fire. `Prompt` renders the shell prompt from cached indicator state, directory context and git metadata. `Ps1` is the thin Perl face of the native `d2 ps1` engine. `Doctor` audits runtime permissions and staged helper drift; `Housekeeper` removes stale dashboard-owned temp state. | `CollectorRunner` calls `Config`, `CommandRunner`, `CronSchedule`, `ProcessSupervision`, `Platform`, `InternalCLI`, `CLI::Paths` and `GoRoutine`. `Prompt` calls `Collector`. `Ps1` calls no other dashboard module; it goes straight to the XS engine, and dies when the compiled extension cannot be loaded. |
| Runtime lifecycle | `RuntimeManager`, `UpdateManager`, `SeedSync`, `CLI::SeededPages` | The lifecycle of the web service and the managed collector loops, including stop and restart orchestration and the collector watchdog that restarts unexpectedly dead loops and records explicit attention-required state after repeated crashes. Managed updates sit beside it. `SeedSync` and `CLI::SeededPages` keep the non-destructive refresh policy for managed files that already exist; core seeds no starter page files. | `RuntimeManager` calls `Collector`, `CollectorRunner`, `Config`, `FileRegistry`, `IndicatorStore`, `PathRegistry`, `InternalCLI`, `ProcessSupervision`, `Platform` and `GoRoutine`; it requires `WebSocket` and `Web::StarmanServer` when it starts the companion, and builds the web server only through the `app_builder` it was handed. |
| Web | `Web::Server`, `Web::Server::Daemon`, `Web::DancerApp`, `Web::App`, `Web::StarmanHandler`, `Web::StarmanServer` | `Web::Server` reserves the local listen address, builds the Dancer2 PSGI app, passes the path registry so skill `lib/Dashboard.pm` extensions can load, and runs it through Plack::Runner: the dashboard's own Starman handler and server off Windows, Standalone on Windows, with an SSL front end when SSL is on. `Web::DancerApp` owns the HTTP route table under Dancer2, loads active skill extensions before constructing the shared app, normalises each request, enforces authorisation, and delegates page and action work to `Web::App`. `Web::App` handles the browser-facing routes, the helper login flow, page rendering modes, page and action execution endpoints and static files. | `Web::Server` -> `Web::DancerApp` -> the `Web::App` object it was handed. `Web::DancerApp` loads no dashboard module itself; the app arrives as an argument. `Web::App` calls `PageDocument`, `PageRuntime`, `Codec`, `Zipper`, `SkillDispatcher`, `SkillManager`, `Auth`, `IndicatorStore::Watch`, `HtmlEscape` and `Platform`, and uses the stores and services it was constructed with. |
| WebSocket companion | `WebSocket` | Its own listener, separate from the web server's pages: core sockets for transport, the RFC 6455 handshake and framing in the module, and the GoRoutine family for all concurrency. Three subscription kinds: a collector's log, a command's output, and the all-collectors status stream. It runs as a routine inside the web process, not as a child process, and its lifecycle follows the web's. See [WebSocket](WebSocket). | Started and stopped by `RuntimeManager`. It calls `Config`, `EnvLoader`, `EnvAudit`, `Collector`, `IndicatorStore`, `Prompt`, `SessionStore`, `Auth`, `FileRegistry`, `SkillDispatcher`, `Web::App`, `Platform` and `GoRoutine`. |
| Skills | `SkillManager`, `SkillDispatcher`, `SKILLS`, `CLI::Skills`, `DockerCompose` | Installed skills under the active runtime layers: install, uninstall, list and resolve; command and hook execution with isolation, configuration reading, skill path resolution and output capture; the shipped skill authoring reference. `DockerCompose` resolves layered Compose inputs, runtime and skill service folders included, into a final command line and can execute it. See [Skills](Skills) and [Docker](Docker). | `SkillManager` calls `PathRegistry`, `Platform`, `StreamDrain` and `GoRoutine`. `SkillDispatcher` calls `SkillManager`, `EnvLoader`, `Runtime::Result`, `PageDocument`, `IndicatorStore::Watch`, `CLI::Suggest` and `GoRoutine`. `DockerCompose` calls `EnvLoader` and `JSON`. |
| System menu | `SystemMenu`, `SystemMenu::Runner`, `System::Menu`, `native/` | The configuration and presentation boundary between the indicator store and an operating-system menu adapter; an opt-in runner that keeps the blocking native event loop in a plain separate process, explicitly out of the GoRoutine engine; and the low-level Perl-facing menu API over the XS bundle and its platform helper. The supported system menu is macOS only at this time. Selectors and native helpers for other platforms still ship in the code, but neither is a supported menu and no guide should tell a reader to configure one. | `SystemMenu` calls `Collector`, `CollectorRunner`, `CronSchedule`, `FileRegistry`, `IndicatorStore` and `PathRegistry`. The runner calls `SystemMenu`, `CollectorRunner`, `Platform` and `GoRoutine` process functions, and spawns the private menu helper; the worker loads `System::Menu`, which goes through the XS bundle to the native helper. |
| Concurrency and processes | `GoRoutine`, `CommandRunner`, `ProcessSupervision`, `StreamDrain` | Go-style routines that run genuinely in parallel, with named channels, waitgroups and contexts, plus a separate native process API: `spawn`, process inspection, waiting and termination. A plain `go` runs on the parallel C engine; a `go` with triggers (timer, IO readiness, process exit) is a service routine and keeps its main-thread dispatch. There is no shared state between routines; values move through named channels. | Almost everything that waits, watches or spawns calls `GoRoutine`: the collector runner, runtime manager, web server, WebSocket, skills, actions and process supervision. `GoRoutine` itself requires the XS bundle, loaded through `HtmlEscape`, and dies without it. |
| Native XS and C | `xlib/HtmlEscape.xs` including `Native.xs`, `GoRoutine012.xs`, `GoRoutineProcess.xs`, `SystemMenu.xs`, `Ps1.xs`; the `xlib/*.h` engines; `native/` | One XS bundle, one boot module, built as `Developer::Dashboard`. It carries HTML escaping, PBKDF2 and filesystem watching (`Native.xs`), the GoRoutine parallel engine and native processes, the system menu XSUBs, and the whole `d2 ps1` prompt flow in C. The menu helper in `native/` is a separate small program the menu adapter talks to. | Loaded once, by `HtmlEscape` through XSLoader. A missing extension is the only load condition that selects the documented Perl path for HTML escaping; other XS load errors remain visible. `GoRoutine` and `Ps1` have no Perl fallback and die when the extension is absent. `Crypto::PBKDF2` and `IndicatorStore::Watch` check whether it loaded and degrade as their POD describes. |
| Platform and small helpers | `Platform`, `Platform::TempSteward`, `JSON`, `Codec`, `HtmlEscape`, `TextUtils`, `TimeUtils`, `IsoTimestamp`, `FileSlurp`, `DirEntries`, `PathIdentity`, `Version`, `Crypto::PBKDF2` | `Platform` centralises the small amount of operating-system and shell awareness needed so prompt integration, command execution and extension loading work across Unix-style systems and Windows Strawberry Perl installs. The rest are single homes for shared work: one JSON backend and output style, payload encoding, escaping, text and time helpers, whole-file reads, directory listing, canonical path identity, version metadata. | These sit at the bottom and are called from every layer above. `Platform` calls only its own `TempSteward`. |
| Older compatibility wrappers | `File`, `Folder`, `DataHelper`, `Zipper` | File and folder helpers, JSON helpers and token and Ajax URL helpers kept for older bookmark code, under the `Developer::Dashboard::` namespace so the distribution does not pollute CPAN with generic package names. The bookmark CODE runtime imports the short JSON helper names from `DataHelper` automatically for every block. | Called by `PageRuntime`, `Web::App`, `PathRegistry` and saved page code. |

## A few flows, end to end

**A command.** `d2` loads the layered env files, runs the main hook
gate before any command is resolved, runs the per-command hooks across
the runtime layers, then resolves the command. A canonical built-in is
terminal and its exact path only: the managed helper staged if the home can
take one, a stripped managed bit repaired, the shipped asset through the
interpreter beside an unstageable home or a non-regular or unmarked staged
helper or core - a non-empty user-owned file at either name never answers as the
built-in and stands untouched, an empty unmarked file and a dangling or looped name restaged over - or a
loud refusal - never a project shadow, an extension sibling or an unknown
answer. The supervised seats judge the core the same way: the web
listener and the collector supervisor, loop and worker spawn the staged
core only where staging judges it managed, otherwise the shipped core
or a loud refusal naming the core - an absent staged name, or a managed
core not advertising itself, keeping the staged-path fallback where no
shipped core advertises either, a spawn failure never a judged refusal;
the SSL backend and system menu
worker builders judge the core beside whatever the inherited
running-helper variable names through one shared judge the same way,
the variable earning an unmarked standing core nothing. Only a name no built-in claims resolves as a custom or skill command
from the deepest child layer back to home, extension expansion included, and
the resolved command is execed. Hook output
streams to the terminal and is accumulated as JSON in `RESULT`, with
`LAST_RESULT` for the hook that just ran; `Runtime::Result` hides the
spill to `RESULT_FILE` when the payload grows too large for a safe exec
environment. In the main gate, a `[[STOP]]` marker on a hook's stderr
stops the invocation: the remaining hooks are skipped, the command does
not run, and `d2` exits 1. For per-command hooks, only that explicit
marker stops the remaining hook files; a non-zero exit code alone is
recorded but does not skip later hooks. See
[CLI Reference](CLI-Reference).

**A page.** `Web::Server` builds the Dancer2 app once at startup,
loading skill `lib/Dashboard.pm` extensions then, not once per request;
their hooks still execute for each matching request. `Web::DancerApp`
normalises and authorises the request and hands the namespaced `/app`,
`/ajax`, `/js`, `/css` and `/others` surfaces back to the backend
dispatcher in `Web::App`, so the installed PSGI server stays in lock-step
with the backend smart router. Pages resolve through `PageResolver` and
`PageStore` into `PageDocument`, render and execute through
`PageRuntime`, and actions run through `ActionRunner`. Trust tiers,
helper sessions and the cross-site checks are `Auth`, `SessionStore` and
`Web::App` itself; see [Access](Access), [Pages](Pages) and
[Security](Security).

**A collector.** `Config` merges the collector entries across the
layers. `CollectorRunner` decides when a job fires, using `CronSchedule`
for cron expressions and adding its own per-minute de-duplication, runs
shell or Perl collectors with timeouts through `CommandRunner` and
`GoRoutine`, and persists job, status, output and log state through
`Collector`. Indicators land in `IndicatorStore`, which the prompt, the
browser, the WebSocket status stream and the macOS menu all read.
`RuntimeManager` owns the managed loops and the watchdog. See
[Collectors](Collectors) and [Runtime](Runtime).

**The prompt.** `d2 ps1` does not render through `Prompt`. The whole
flow - option parsing, layered state reads, the collector sync decision
and write, core indicator refresh, tmux ticket priming and the render
itself - lives in the compiled C engine in `xlib/Ps1Engine.h`, reached
through `Developer::Dashboard::Ps1`, so the shell prompt loads without
compiling the Perl module graph. The engine renders the same prompt
format `Prompt` produces, byte for byte, and `Prompt` remains the
renderer for the prompt's other consumers. See [Prompt](Prompt).

**Live streams.** Starting the web service starts the WebSocket
companion on its own port; stopping the web releases the listener; there
is no separate start or stop for it. A page subscribes with one text
frame naming what it wants to watch, and refusals are named where the
socket can carry them - delivery is best effort, so a backed-up or
non-reading client may never see one. See [WebSocket](WebSocket).

**A skill command.** Skill lookup follows the runtime layers, and a
same-named deeper skill shadows by the deepest matching layer.
`SkillDispatcher` loads the skill environment in order - home runtime
defaults, skill and skill `cli/` files, then deeper project runtime
files, with values explicitly inherited from the invoking shell keeping
highest precedence - runs hooks in sorted order, and executes the command
in isolation. Skills can also contribute pages, navigation, config,
collectors, Docker Compose services and Dancer2 extensions. See
[Skills](Skills).

## What this page does not claim

Module POD does not mark a stability or support level for individual
modules, so this page does not invent one; [Perl Modules](Perl-Modules)
says what that means if you are writing Perl against them. Counts and
edges above are as read at the verified commit named in the footer of this page, and lazy
`require` calls inside subroutines mean a module can be reachable at run
time without appearing in another module's compile-time `use` list. The
table names the edges that matter for reading the code, not every edge
in the distribution.

## See also

[API Reference](API-Reference) for every module and its own POD,
[Perl Modules](Perl-Modules) and [Embedding](Embedding) for using the
modules from your own code, [Namespacing](Namespacing) for the runtime
layer contract, [Runtime](Runtime), [Collectors](Collectors),
[Pages](Pages), [WebSocket](WebSocket), [Skills](Skills),
[Prompt](Prompt), [EnvFiles](EnvFiles) and [Contributing](Contributing).
