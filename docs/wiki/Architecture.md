<!-- verified-at: cdf579729e1ebc447b4efce60ac4f194222feaa3 -->
# Architecture

> Authored in the repository under docs/wiki. Verified from the code
> at the commit in the verified-at line at the top of the template,
> which the wiki sync carries into the generated page footer. The
> module lists, constructor counts, cycles and reference edges on
> this page are a dated textual scan of the source at that commit.
> The source has moved since; that block is true at that commit only,
> and the prose may describe later behaviour.
> No enumerator stands in the tree: the snapshot at the end of this
> page is hand-maintained text between markers now, with the method
> and its limits stated in words beside it.
> Where current behaviour is a defect, this page says so; it does not
> present a defect as a design. Each module's own POD, indexed in
> [API Reference](API-Reference), is the reference for that module.

Developer Dashboard is one Perl distribution with its modules under
`lib/`, a `d2` switchboard, staged private CLI helpers and one
compiled XS bundle. See [Manual](Manual) and
[Namespacing](Namespacing).

## Two kinds of layer

**Runtime layers (`DD-OOP-LAYERS`)** are directories on disk, and the
chain is not simply home down to the current directory over every
existing root. Environment-named layers come first and are not
filtered for existence; the home runtime root is created if missing;
and ancestor directories participate only under the home or a project
root. Where both `.developer-dashboard/` and `.d2/` exist at one
depth, both are searched and `.developer-dashboard/` has priority.

Nor is the deepest root simply the write target. Configuration has
its own overlay rules, bookmark and config env handling collapses
layers in places, staged helpers always live in the home runtime, and
some state lives in hashed roots. Read the lookup you care about in
`PathRegistry`; [Namespacing](Namespacing), [EnvFiles](EnvFiles),
[Skills](Skills) and [Collectors](Collectors) cover their own chains.
Existence is judged, not assumed: a layer name storage cannot
judge is skipped by tolerant ordinary discovery, not absent; the
auth and session roads are strict and loud over it,
`revoke-sessions --all` alone attempting the reachable roots
beside the collected failure.

**Code layers** below are a reading aid, not a partition and not a
dependency order. They do not call cleanly downwards. The enumerated
snapshot at the end of this page names the two-module mutual references
the scan finds - among them `Config` with `FileRegistry`,
`EnvInclude` with `EnvLoader`, and `Folder` with `PathRegistry` -
and longer cycles a two-module scan does not claim do stand: the
collector runner reaching `CLI::Paths` is on one, and `WebSocket`
reaching `Web::App` is on another, each with a return path in the
table below. Three often-named edges are cross edges, not cycles,
and an earlier form of this page called them cycles wrongly: the
skill dispatcher reaching `CLI::Suggest`, `Zipper` building a
`SkillDispatcher`, and `Web::Server` reaching `RuntimeManager` for
its watcher have no return path in that table. An earlier form of this page
claimed a few named exceptions and hand-written Calls lists; both
were untrustworthy, and the enumerated edges replace them.

## The shape at a glance

```
    bin/d2 (switchboard: env, hooks, staging, command lookup)
        |
        +--> staged private helpers: some load a CLI::* module
        |    directly, the rest exec _dashboard-core, which
        |    delegates several of its own commands to CLI::* too
        +--> custom commands and skill commands
    Your Perl program -> Developer::Dashboard -> Handle
        (paths in-process; SkillManager in-process for the skill
         test; other commands through the d2 found on PATH)
    A browser -> Web::Server -> Web::DancerApp -> Web::App

  Runtime services, wired by hand with named arguments, and also
  routinely building their own collaborators inside:
    PathRegistry, FileRegistry, Config, env loading and audit
    PageStore, PageResolver, PageDocument, PageRuntime, ActionRunner
    Collector, CollectorRunner, IndicatorStore, WriteSequence
    Auth, SessionStore, Doctor, Housekeeper, DockerCompose
    SkillManager, SkillDispatcher
    RuntimeManager supervising web and collector loops; the
      WebSocket companion starts and stops with the web; its own
      supervisor restarts the serving loop, with no outside
      watchdog if that supervisor gives up
    SystemMenu::Runner, which calls SystemMenu; the core worker
      is what loads System::Menu

  GoRoutine (plain routines on the C engine; triggered callbacks
    synchronous on the main interpreter) and Platform helpers
  One XS bundle (xlib/): GoRoutine engine and processes, Ps1,
    HTML escaping, PBKDF2, file watching, system menu
  native/ menu helpers for macOS, Linux and Windows in the tree;
    the supported system menu is macOS only

  d2 ps1: bin/d2 still does env loading, hooks and staging first,
    then Developer::Dashboard::Ps1 reaches the C prompt engine
```

Note the directions an earlier diagram had backwards, and one it
overstated. Inline is a minority, not most: of the 39 staged helper
names, 16 stubs load a `CLI::*` module directly, `ps1` loads `Ps1`,
and 22 exec `_dashboard-core` - and even there `complete`, `api`,
`ask` and `skills` delegate to a `CLI::*` module and `stop`,
`restart` and `log` to `CLI::RuntimeControl`, with `serve` mixed.
So there is neither a `CLI::*` module per command nor a mostly
inline core. And the menu runner calls `SystemMenu`, while the core
worker loads `System::Menu`. Three native menu helpers ship in the
tree, not a macOS one alone, but only the macOS menu is supported.
Its interaction carries conditions: a plain click runs an entry
that carries a click - a collector entry, once, where a persisted
job stands for it - the hint is a tooltip, and Option-click opens
detail and runs nothing only where a detail was recorded for that
entry; collector entries always carry one, an entry handed to the
menu API without hint or detail does not, and Option-click there
falls through to the click.

## How the objects are built

Plain Perl: no Moose or Moo in `lib/`. Constructors take named
arguments and mostly bless a hash reference - `IndicatorStore::Watch`
can return undef, and the Starman classes inherit. Collaborators are
routinely built inside, not only passed in: the runtime manager,
skill manager and dispatcher, file registry, WebSocket, web app and
system menu all construct collaborators of their own, some lazily.
Inheritance is almost absent: `Developer::Dashboard` from `Exporter`,
and the two Starman classes from their parents.

There is no central constructor contract. Enumerated at the verified
commit: 30 column-0 `sub new`, exactly 7 users of the shared `PathsRegistryArg`
guard, exactly 10 hand-rolled paths refusals in constructors - 9 of
them the identical `Missing path registry`, `WebSocket` the one
different wording -
`PageRuntime` requiring nothing, and `SkillManager` inventing a
registry it was not given. The enumerated snapshot names them.

The composition root is `share/private-cli/_dashboard-core`, the
private core, staged where managed and shipped through the
interpreter where not, and it does not always reach the wiring: help and `complete` are answered
and exit first. Then, in order: paths, files, indicators, collectors
and their runner, config with file aliases registered back, pages,
page runtime, auth, actions, resolver, Docker, doctor, housekeeper,
prompt, sessions, and the runtime manager with an `app_builder`. The
builder loads the web stack only when a server is built, and it
constructs a fresh second page store for the web app while the
resolver keeps the original page store, so the web app and the
resolver do not share that object. The builder also gives the web
app a fresh auth and a fresh session store; the resolver holds
neither, its constructor taking only actions, config, pages and
paths, so there is no resolver copy of those two to compare.

`app.psgi` is not the same table minus loops. It passes no config to
`Web::App` and no paths to `Web::Server`, so skill `lib/Dashboard.pm`
extensions cannot load through it, and it wires none of the collector
runner, doctor, housekeeper, Docker or runtime manager, and no
WebSocket. Treat it as a partial PSGI entry, not an equivalent one.

## The code layers, with what is dead said plainly

Entry points. `bin/d2` bootstraps, loads layered env, runs hooks,
stages helpers, resolves the command and execs or, on Windows, runs
it without exec. `Handle` does not shell out for everything but
paths: its skill test builds a `SkillManager` in-process, and what it
shells to is the bare `d2` found on `PATH`. Helpers are staged under
the home runtime's `cli/dd/` - `~/.d2` where only that exists - and
core stubs exec `_dashboard-core`; many commands have no `CLI::*`
module at all. A canonical built-in is terminal at its
exact path (managed, shipped through the interpreter, or loud;
never shadow or sibling), and only an unclaimed name resolves
layered custom or skill.

Registries, config, env. `Config` merges global, skill fragments and
repo configuration: hashes recursively, collectors, providers and
indicators by identity, other arrays and scalars replaced wholesale.
`PathRegistry` lazily reaches `Platform`; `Folder` compile-loads
`Config`, `FileRegistry` and `PathRegistry`, which is one of the
cycles; `EnvLoader` uses the JSON helper. Discovery is tolerant
everywhere except the auth seat: the users and sessions roots are
strict, dying loud over a layer or project marker storage cannot
judge, with one exception - bulk revoke collects that failure and
attempts the reachable roots, still exiting non-zero, reusing no
tolerant snapshot, and read-only resolution ensures nothing, so a
session recheck stays a read and an unstageable home bricks no
unrelated command.

Stores. Not every store simply takes paths: `IndicatorStore::Watch`
takes an optional backend and may return undef, and `Auth` needs the
file registry too. `WriteSequence`, the standing write counter the
collector and indicator stores share, belongs here; an earlier table
omitted it from every layer and put several other modules in two.
The enumerated list at the end of this page is a dated snapshot,
not a live exhaustive inventory: it is true at its verified commit
only, and the source has moved since, as the caveat beside that block
states. Every account
writer in a chain is normally serialised by one home-end
`.accounts.lock`, readers never, bulk revoke falling back per copy
where that lock cannot be taken and an add, rotation or removal
degrading to each standing layer's own lock where that lock open is
refused, or the home auth directory never stood and cannot be made,
with no copy in the refused layer, a layered account still loud
whole.

Pages and actions. `PageResolver` requires an actions object, stores
it and never uses it: a dead dependency, not wiring. `ActionRunner`
reaches `CommandRunner` only for Windows background termination; its
foreground path is its own system call with an alarm.

Collectors and lifecycle. `Doctor` covers permissions, helper drift,
shell bootstrap, SSL and hook results, and `Housekeeper` more than
stale temp state; read their POD for scope. `CollectorRunner` loads
`InternalCLI` and never calls it, and so does `RuntimeManager` - the
scanned edges at the end of this page mark both load-only. The server
itself always comes from the runtime manager's `app_builder` -
foreground, background child and SSL backend alike; the object it
constructs directly is a `Web::Server::Daemon` descriptor handed to
that server, not a second server. Its watchdog also restarts stalled
collector loops, not only dead ones; the WebSocket companion has no
outside watchdog, only its own serving-loop supervisor.
`UpdateManager` is dead - no production caller; the real
upgrade is `CLI::Upgrade`. `SeedSync` is an MD5 comparison only, and
`CLI::SeededPages` has no live caller and a `page_for_id` that always
dies.

Web. `Web::Server`'s paths are optional; with SSL on it is a proxy
front end plus an isolated backend, not in-process PSGI; and what an
earlier page called reserving an address is a bind that is then
closed. `Web::DancerApp` receives the app already constructed, loads
skill extensions itself - dynamically loading each skill's
`lib/Dashboard.pm`, with hard-coded class checks and direct hash
reaches, so "loads no dashboard module" was false - and authorisation
is `Web::App`'s, with login, logout and the favicon bypassing it.

WebSocket. Four subscription kinds - all-collectors status, one
collector, attach, and command - plus the built-in status identity,
not three. The listener runs in the web process, but command
producers are child processes.

Skills. The dispatcher's references run well past an earlier short
list - path registry, platform, Perl env, stream draining and
directory entries among them; see the enumerated edges.
`DockerCompose` is a general runtime service, not a skills module,
and `SKILLS` is a POD-only reference, not runtime code.

System menu. Two processes stand beyond the runner, not one: the
runner loads GoRoutine and spawns a Perl worker through it, and that
worker, through the XS bridge, posix-spawns the native helper that
holds the event loop. The runner also signals the worker and its
family directly in teardown, so spawns-and-waits through GoRoutine
is true but incomplete. Supported on macOS only, as above.

Concurrency, native code, helpers. Plain routines share no Perl
state; triggered callbacks run synchronously on the main interpreter
and share its lexicals, and `repeat` alone makes a service routine.
The XS bundle is not loaded once by `HtmlEscape` alone: `Ps1` calls
XSLoader directly. The helpers are not all at the bottom -
`Platform::TempSteward` reaches GoRoutine and so the XS bundle - and
there is not one JSON backend: the JSON helper uses JSON::XS with a
JSON::PP salvage path, and several modules use JSON::XS directly,
bypassing it. Of the older wrappers, `File` has no production caller,
and `Zipper` builds a `SkillDispatcher`.

## A few flows, end to end

**A command.** Built-ins are resolved before custom commands, so a
deeper custom command never shadows a built-in of the same name. A canonical built-in is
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
from the deepest child layer back to home, extension expansion included. On
Windows the resolved command is run, not exec'd. Hook output is not
uniformly streamed: per-command doctor hooks are not streamed, so
doctor JSON stays clean from those, but main-gate hooks always
stream, doctor included, and can still pollute it. The main hook
gate is skipped only when `DEVELOPER_DASHBOARD_MAIN_GATE` stands
true in the environment - an empty or `0` value does not skip it,
and inherited environment in general skips nothing. The gate sets
that flag locally for its own main-gate hook loop alone, and the
previous state is restored when the loop returns, so it stands
true inside a main-gate hook but is not passed on by the gate to
the per-command hooks that run afterwards. A per-command hook sees
it true only if it already stood true before the gate, in which
case the gate was skipped; otherwise a nested `d2` started by a
per-command hook can run the main gate again. A `[[STOP]]`
marker on a main-gate hook's stderr stops the invocation and `d2`
exits 1; for per-command hooks only that marker stops the remaining
hooks. See [CLI Reference](CLI-Reference).

**A page.** Skill extensions load at server startup where paths were
passed - not through `app.psgi` - and SSL means a second process.
Named routes bypass the smart dispatcher, skill pages go through
`SkillDispatcher`, and transient pages bypass the resolver. Saved
pages resolve through `PageResolver` and `PageStore` into
`PageDocument` and render through `PageRuntime`. See [Access](Access),
[Pages](Pages) and [Security](Security).

**A collector.** Shell collectors run as child processes with
timeouts; Perl code collectors are evaluated inside the runner itself
under an alarm, not through `CommandRunner` or a routine. State
persists through `Collector`, indicators land in `IndicatorStore`,
and `RuntimeManager` supervises the loops the runner owns. See
[Collectors](Collectors) and [Runtime](Runtime).

**The prompt.** `bin/d2` does env loading, hooks and staging before
`d2 ps1` reaches the C engine, so it does not avoid the Perl graph
entirely; the render flow itself is in `xlib/Ps1Engine.h`. `Prompt`
remains in the tree with no production caller of its renderer. See
[Prompt](Prompt).

**Live streams.** Starting the web service tries to start the
WebSocket companion. In a managed background start a recorded bind
failure on a realtime port of its own, or that port held by
processes outside the serve, fails staging: the spawned web child is
terminated and the start dies. Warning-and-continue is the
foreground form and companion failures other than that bind. A
serving loop that exits later is restarted by the companion's own
supervisor after a short pause while its context is live, with setup
on a restart tried three times running; if that setup keeps failing
the supervisor stops, and no outside watchdog restarts it. Public
start and stop exist on the server
object. Binary and fragmented frames are accepted, and some protocol
errors close silently, so refusals are not always named.
Session-bound connections are rejudged about once a second, before
the producer tick: one whose helper login no longer stands -
rotation, removal, logout of that session, an explicit revoke,
expiry or a corrupt record - is dropped, with one best-effort
`session_revoked` refusal envelope where an identity stands and
the socket can carry it behind any backlog, so a backed-up or
non-reading client may see only the close; no command output is
queued behind it. Every subscription kind is session-gated for a
non-loopback peer on every bind, the peer deciding and never the
bind host; a loopback-exempt connection, and one no subscription
has admitted yet, is never swept. See [WebSocket](WebSocket).

**A skill command.** Lookup merges per command across layers, so a
shallower layer's command can be the one that runs; deepest-skill
shadowing is not the whole story. Skill layers run in order and
hooks are sorted by name within each layer, not globally, so a hook
in an earlier layer can run before an earlier-named hook in a later
layer. Each hook is given the skill environment before it runs -
the skill
variables and the skill runtime layers are loaded for the hook, not
only for the command after it. On POSIX the CLI form then
exec-replaces the helper process with the command; on Windows it
runs the command and exits with its status. Neither is a sandbox,
and the POSIX form is not a child kept apart from the helper - it is
the helper, replaced. See [Skills](Skills).

## What this page does not claim

No stability level, because the POD marks none; [Perl Modules](Perl-Modules)
says what that means for your code. The scan behind the lists below is textual: a
module name in a string counts as a reference, short names and
objects handed in by a caller are invisible, and cycles listed are
two-module only. Those limits are stated here rather than smoothed
over.

## Module lists and reference edges

A dated snapshot from a textual scan at the verified commit,
cdf579729e1ebc447b4efce60ac4f194222feaa3 (17 December 2026), not a
live inventory. The source has moved since that commit - modules have
gained references, and at least one two-module mutual reference stands
that this block does not list - so read every count, list, cycle and
edge below as true at that commit only, never as the current graph. The
prose above is maintained with the code and may describe behaviour later
than this scan.
No enumerator stands in the tree and there is no script to run: the
block between the markers is hand-maintained text now, and the
method is stated here in words so it can be re-derived rather than
trusted. A module is a `lib/**/*.pm` file named by its path under
`lib/`. Code means a file minus POD, its `__END__` or `__DATA__`
tail and full-line comments, with heredoc bodies and strings kept,
so edges are references, not calls; a name in a string counts,
deliberately, because dynamic require targets are strings. An edge
exists when a module's code spells another's full package name as a
whole name - a longer package built on it, such as a generated
sandpit package under the main module's name, is not an edge to that
module; it
is load-only only when every spelling is a bare use, an empty use
or a bare require, while a nonempty import list - a qw list, a
quoted name, a parenthesised list, or one spread over several
lines - counts as a reference, as does any spelling outside the use
or require statement itself. Every load-only mark below is a bare
or empty `use` in the source at that commit. Short names, aliases
and objects handed in by a caller are invisible and are not
claimed. Constructors are column-0 `sub new`; guard users spell
`require_paths_arg` outside `PathsRegistryArg` itself; production
means `lib/`, `bin/d2`, `app.psgi` and `share/private-cli/` code
other than the module itself; and cycles listed are two-module
only. When the source moves, re-derive the whole block by this
method at a named commit and edit the text between the markers to
match, naming that commit, rather than patching single lists.

<!-- module-snapshot: start -->
- Modules: 91
- Column-0 sub new: 30 (ActionRunner, Auth, CLI::Progress, CLI::Suggest, Collector, CollectorRunner, Config, DockerCompose, Doctor, FileRegistry, Handle, Housekeeper, IndicatorStore, IndicatorStore::Watch, PageDocument, PageResolver, PageRuntime, PageStore, PathRegistry, Prompt, RuntimeManager, SessionStore, SkillDispatcher, SkillManager, SystemMenu::Runner, UpdateManager, Web::App, Web::Server, Web::Server::Daemon, WebSocket)
- require_paths_arg users: 7 (Collector, Doctor, FileRegistry, Housekeeper, IndicatorStore, PageStore, Prompt)
- No production reference at all: File, SKILLS, UpdateManager
- Two-module mutual references (textual, by the method above: the
  first pair's return edge is a die string in GoRoutine naming the
  XS bundle, not a load or a call, and System::Menu's edge to the
  main module is a die string too, while HtmlEscape and Ps1 name it
  to XSLoader):
  - Developer::Dashboard <-> GoRoutine
  - Config <-> FileRegistry
  - Config <-> Housekeeper
  - EnvInclude <-> EnvLoader
  - Folder <-> PathRegistry

| Module | References (load-only marked) |
| --- | --- |
| Developer::Dashboard | EnvInclude, GoRoutine, Handle, PathIdentity, Version |
| ActionRunner | Codec, CommandRunner, GoRoutine, JSON, PageDocument, PathIdentity, Platform, TimeUtils |
| Auth | Crypto::PBKDF2, JSON, TimeUtils |
| CLI::API | Config, FileRegistry, JSON, PathRegistry |
| CLI::Ask | Config, FileRegistry, FileSlurp, JSON, PathRegistry, Platform |
| CLI::Complete | CLI::Help, CLI::Paths, CLI::Suggest, CLI::TableHelpers, CLI::Ticket, Collector, Config, FileRegistry, PathRegistry |
| CLI::Files | CLI::TableHelpers, Config, FileRegistry, JSON, PathIdentity, PathRegistry (load-only) |
| CLI::Help | InternalCLI |
| CLI::OpenFile | CLI::OpenFileChooser, CLI::OpenFileGrep, CLI::OpenFileJavaSource, CLI::OpenFileRg, CLI::OpenFileUtil, Config, FileRegistry, PathIdentity, PathRegistry, Platform |
| CLI::OpenFileChooser | CLI::OpenFileUtil, StreamDrain |
| CLI::OpenFileGrep | Platform |
| CLI::OpenFileJavaSource | CLI::OpenFileUtil |
| CLI::OpenFileRg | Platform |
| CLI::OpenFileUtil | none |
| CLI::Paths | CLI::TableHelpers, Config, JSON, PathIdentity, PathRegistry |
| CLI::Progress | none |
| CLI::Query | JSON |
| CLI::RuntimeControl | CLI::Progress, JSON, TimeUtils |
| CLI::SeededPages | JSON, PageDocument, SeedSync |
| CLI::Skills | CLI::Progress, CLI::TableHelpers, JSON, PathIdentity, PathRegistry, SkillDispatcher, SkillManager |
| CLI::Source | none |
| CLI::Suggest | InternalCLI, PathRegistry, Platform, SkillManager |
| CLI::TableHelpers | PathIdentity, PathRegistry |
| CLI::Ticket | CLI::Paths, Config, EnvAudit, EnvLoader, FileRegistry, PathIdentity, PathRegistry, Platform |
| CLI::Upgrade | Platform |
| CLI::Which | CLI::TableHelpers, DirEntries, InternalCLI, PathRegistry (load-only), Platform, SkillDispatcher, SkillManager |
| Codec | none |
| Collector | FileSlurp, IsoTimestamp, JSON, PathRegistry, PathsRegistryArg, TimeUtils, WriteSequence |
| CollectorRunner | CLI::Paths, CommandRunner, Config, CronSchedule, FileSlurp, GoRoutine, InternalCLI (load-only), JSON, PathIdentity, PerlEnv (load-only), Platform, ProcessSupervision, TimeUtils |
| CommandRunner | GoRoutine, PathIdentity, PerlEnv, Platform |
| Config | FileRegistry, Housekeeper, JSON, PathRegistry |
| CronSchedule | none |
| Crypto::PBKDF2 | HtmlEscape |
| DataHelper | JSON |
| DirEntries | none |
| DockerCompose | DirEntries, EnvLoader, JSON, PathIdentity |
| Doctor | Config, InternalCLI, JSON, PathsRegistryArg, Platform |
| EnvAudit | JSON |
| EnvInclude | DirEntries, EnvAudit, EnvLoader, PathRegistry |
| EnvLoader | EnvAudit, EnvInclude, JSON, PathIdentity, PerlEnv |
| File | Config, FileRegistry, PathRegistry |
| FileRegistry | Config, PathsRegistryArg |
| FileSlurp | none |
| Folder | Config, FileRegistry, PathIdentity, PathRegistry |
| GoRoutine | Developer::Dashboard, HtmlEscape |
| Handle | Config, FileRegistry, JSON, PathIdentity, PathRegistry, SkillManager |
| Housekeeper | Collector, CollectorRunner, Config, FileRegistry, JSON, PathsRegistryArg, SessionStore, TimeUtils |
| HtmlEscape | Developer::Dashboard |
| IndicatorStore | Collector, CronSchedule, IndicatorStore::Watch, JSON, PathIdentity, PathsRegistryArg, WriteSequence |
| IndicatorStore::Watch | HtmlEscape |
| InternalCLI | CLI::SeededPages, Platform, SeedSync |
| IsoTimestamp | none |
| JSON | none |
| PageDocument | HtmlEscape, JSON, TextUtils |
| PageResolver | PageDocument |
| PageRuntime | CollectorRunner, DataHelper, EnvLoader, FileRegistry, Folder, GoRoutine, JSON, PageDocument, PageRuntime::StreamHandle, PerlEnv, Platform, RuntimeManager, Zipper |
| PageRuntime::StreamHandle | none |
| PageStore | Codec, PageDocument, PathIdentity, PathsRegistryArg, Platform |
| PathIdentity | none |
| PathRegistry | Folder, JSON, PathIdentity, Platform |
| PathsRegistryArg | none |
| PerlEnv | Platform |
| Platform | Platform::TempSteward |
| Platform::TempSteward | GoRoutine |
| ProcessSupervision | GoRoutine, InternalCLI, Platform |
| Prompt | Collector, PathIdentity, PathsRegistryArg |
| Ps1 | Developer::Dashboard |
| Runtime::Result | Platform |
| RuntimeManager | Collector, CollectorRunner, Config, DirEntries, FileRegistry, GoRoutine, IndicatorStore, InternalCLI (load-only), JSON, PathRegistry, Platform, ProcessSupervision, TimeUtils, Web::Server::Daemon, Web::StarmanServer, WebSocket |
| SKILLS | none |
| SeedSync | none |
| SessionStore | IsoTimestamp, JSON, TimeUtils |
| SkillDispatcher | CLI::Suggest, DirEntries, EnvLoader, GoRoutine, IndicatorStore::Watch, PageDocument, PathRegistry, PerlEnv, Platform, Runtime::Result, SkillManager, StreamDrain |
| SkillManager | GoRoutine, PathIdentity, PathRegistry, Platform, StreamDrain |
| StreamDrain | none |
| System::Menu | Developer::Dashboard, HtmlEscape, Version (load-only) |
| SystemMenu | Collector, CollectorRunner, CronSchedule, FileRegistry, IndicatorStore, PathRegistry |
| SystemMenu::Runner | CollectorRunner, GoRoutine, Platform, SystemMenu |
| TextUtils | none |
| TimeUtils | none |
| UpdateManager | PathIdentity, Platform |
| Version | none |
| Web::App | Auth, Codec, HtmlEscape, IndicatorStore::Watch, JSON, PageDocument, PageResolver, PageRuntime, PageStore, PathIdentity, PathRegistry, Platform, SkillDispatcher, SkillManager, TextUtils, Zipper |
| Web::DancerApp | PageStore, PathRegistry |
| Web::Server | GoRoutine, PathRegistry, Platform, ProcessSupervision, RuntimeManager, Web::DancerApp, Web::Server::Daemon, Web::StarmanHandler |
| Web::Server::Daemon | none |
| Web::StarmanHandler | Web::StarmanServer |
| Web::StarmanServer | none |
| WebSocket | Auth, Collector, Config, EnvAudit, EnvLoader, FileRegistry, GoRoutine, IndicatorStore, JSON, Platform, Prompt, SessionStore, SkillDispatcher, Web::App |
| WriteSequence | none |
| Zipper | Codec, HtmlEscape, PathRegistry, SkillDispatcher |
<!-- module-snapshot: end -->

## See also

[API Reference](API-Reference), [Perl Modules](Perl-Modules),
[Embedding](Embedding), [Namespacing](Namespacing),
[Runtime](Runtime), [Collectors](Collectors), [Pages](Pages),
[WebSocket](WebSocket), [Skills](Skills), [Prompt](Prompt) and
[Contributing](Contributing).
