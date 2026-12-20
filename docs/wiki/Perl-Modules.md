<!-- verified-at: cdf579729e1ebc447b4efce60ac4f194222feaa3 -->
<!-- partial pass at master 7ef67dbab30035a5a73d90f3f4f1f64bd7666dae: the Doctor legacy page name passage only; the page stamp above, and the verified-at claim in the note below it, stand for the rest of this page, which was not re-verified in that pass. -->
# Perl Modules

> Authored in the repository under docs/wiki. Verified from the code
> itself at the commit in the verified-at line at the top of the
> template, which the wiki sync carries into the generated page
> footer: the parsers, constructors and runtimes as written, not a
> catalogue of them. Where current behaviour is a defect, this page
> says so plainly and tells you how to guard against it; it does not
> present a defect as a contract. The repository is the source of
> truth; [API Reference](API-Reference) indexes the modules' own POD,
> which is the reference for arguments and return values.

There are three ways in, in the order most Perl code should try them:

1. `use Developer::Dashboard` and the `d2()` handle.
2. The GoRoutine functions, exported by the same import, for parallel
   work and native processes.
3. The individual modules, wired by hand, when you need a store, the
   merged configuration or another service directly.

## First choice: the d2() handle

`use Developer::Dashboard` exports `d2()`, a handle memoised per
working directory at the moment `d2()` is called. From the
[Embedding](Embedding) guide:

```perl
use Developer::Dashboard;

my $foo = d2->paths->{foo};        # in-process, no subprocess
my $out = d2->doctor->();          # shells to `d2 doctor`
my $lst = d2->collector->list->(); # shells to `d2 collector list`
```

Limits of that scoping, from `Handle.pm`: only the in-process paths
registry is scoped to the handle's directory. `run()` never changes
directory, so a shelled command executes in the process's current
directory. A program that changes directory after taking a handle
therefore reads paths for the old directory and executes commands in
the new one. Take a fresh handle after changing directory.

`d2->paths` is not the table `d2 paths` prints. The handle returns
`PathRegistry->all_path_aliases`; the command prints `all_paths` plus
skill `Folder` aliases the handle never loads. The handle table is
closer to `d2 path list`, minus those Folder aliases. An alias nobody
added is absent, not an error.

A bareword method name the handle does not already have starts a lazy
chain. Names that resolve first never chain: `new`, `paths`, `run`,
the private `_registry` and `AUTOLOAD` itself, and the universal
`can`, `isa`, `DOES`, `VERSION` and `DESTROY`. The proxy a chain
returns has resolved names of its own too - its private helpers and
`AUTOLOAD` - so those words cannot be later segments either; use
`run()` for a command spelled with one of them. Nothing
executes until the chain is terminated with a call, the trailing
`->()`.

- An un-terminated chain is inert in boolean, numeric and string
  context, and stringifies to something obviously non-executing such
  as `d2 proxy: collector.list`.
- The dotted-versus-spaced test is only this: is the first segment an
  installed skill, disabled skills included? There is no built-in
  precedence in the handle, so an installed skill named, say,
  `collector` makes `d2->collector->list->()` dispatch the dotted
  skill form instead of the built-in. That is current behaviour to
  guard against, not a promise. Use `run()` where the distinction
  matters.
- Underscores become hyphens in every segment. A command genuinely
  spelled with an underscore cannot be named through the chain; use
  `run()`, which is verbatim.
- In a chain, an even-length argument list is treated as complete
  `key => value` pairs and translated to CLI flags; an odd-length
  list passes through as positional arguments. Perl cannot tell
  `('a' => 'b')` from `('a', 'b')` at run time, so two positional
  arguments through a chain read as one flag pair. `run()` is the
  escape hatch.
- Output is decoded from JSON when stdout parses as a JSON structure,
  and returned as plain trimmed text otherwise. A non-zero exit code
  raises an exception with the error output attached. Defect: the
  status is only shifted right by eight bits, so a `d2` killed by a
  signal shifts to zero and its stdout is returned as success. Do
  not treat a returned value alone as proof the command completed.
- Everything except `paths` shells out to the real `d2` on `PATH` -
  with one in-process step first: a chain of two or more segments
  builds a `SkillManager` in the embedding program to test whether
  its first segment is an installed skill. It is not exactly as in a
  shell either: output is captured through pipes, so the command
  sees no terminal; it inherits the embedding program's environment;
  and it runs in the process directory, not the handle's. Layered
  env files and hooks do run, because the real switchboard runs
  them - except the main hook gate, which is skipped when
  `DEVELOPER_DASHBOARD_MAIN_GATE` stands true in the inherited
  environment. It stands true inside a main-gate hook, where the
  gate sets it locally for its own hook loop alone; the previous
  state is restored when that loop returns, so per-command hooks,
  which run afterwards, do not inherit it from the gate and see it
  true only if it already stood true before the gate. Otherwise a
  nested `d2` started by a per-command hook can run the main gate
  again. An empty or `0` value does not skip the gate.
- The paths table is cached on the handle. A long-running program
  that adds a path alias through the CLI should not expect
  `d2->paths` in the same process to pick it up.

Nothing in the shipped CLI uses `Handle`; it is a convenience entry
point for external Perl code. See [Embedding](Embedding) and
[CLI Reference](CLI-Reference).

## Env includes from Perl

`use Developer::Dashboard` also makes `env->include(...)` available,
the `.env.pl` counterpart to the `# include <skill.path>` directive.

```perl
use Developer::Dashboard;

env->include('foo.bar');      # every layer copy of foo's nested bar
env->include('foo.bar.*');    # plus nested skill directories, recursively
```

What it actually does, from `EnvInclude.pm` and `EnvLoader.pm`:

- It is not one skill. Every runtime layer copy is loaded, disabled
  skills included, and the recursive form walks the children of each
  skill's `skills/` directory and then their own `skills/` children,
  not only registered sub-skills and not every directory beneath a
  skill: an unrelated `docs/` inside a nested skill is not traversed.
- Not every variable arrives namespaced. Only keys the files added or
  changed are merged, so if a bare `BOB=1` is already set to the same
  value, no `FOO__BOB` is created at all. Deletions are dropped, and
  an empty namespace prefix merges keys bare. Treat a missing
  namespaced key as possible, and check for it.
- The return is an array reference of files loaded when it returns,
  but it does not always return: an empty specification, an
  unreadable directory or an unreadable file dies. Files pulled in by
  a nested include directive are omitted from the list. A name no
  layer has installed loads nothing and returns an empty array
  reference, which is true, so dereference it to see whether
  anything loaded.
- Lookup uses a fresh default `PathRegistry`, not a registry your
  program built, so `foo/skills/bar` is sought under the default
  skills roots. `SkillManager`'s `get_skill_path` and `list`
  inventory top-level skills only.

`env` is a real second package declared inside `Developer::Dashboard`,
because Perl resolves a bareword before `->` as a literal package
name at parse time. See [EnvFiles](EnvFiles).

`Developer::Dashboard::EnvAudit` records provenance, with two
caveats: an include records its source as `include:<name>`, not a
file path; and caller-exported variables are protected from being
overwritten or attributed only when `bin/d2` set the inherited-keys
variable - and `PERL5LIB` is not protected whole even then: the
inherited entries are merged with whatever the files set, so a file
can add path entries a caller never had. In embedding Perl that
never went through the switchboard, a caller variable can be
overwritten and then attributed to a file.

```perl
use Developer::Dashboard::EnvAudit;

my $entry = Developer::Dashboard::EnvAudit->key('FOO');
my $all   = Developer::Dashboard::EnvAudit->keys;
```

## Parallel work and native processes: GoRoutine

`use Developer::Dashboard` exports `d2` and GoRoutine's exported
functions: `go`, `wait_all`, `channel`, `choose`, `waitgroup`,
`context`, `spawn`, `process_running`, `process_exited`,
`wait_process`, `write_stdin`, `close_stdin` and
`terminate_process`, and installs the `go sub { ... }` syntax. The
original `use Developer::Dashboard::GoRoutine` remains available.

Requirements: the compiled XS bundle, with no Perl fallback, and -
for a plain `go`, and for the watcher `context(after)` starts on
the same engine entry point - a Perl built with ithreads. Because the main
module loads GoRoutine, a missing XS bundle also breaks `d2()` and
`env->include`, not only routines.

Plain routines run in parallel on a C engine and share no Perl state.
Triggered and service routines do not: their callbacks run
synchronously on the main interpreter and share its lexicals, so
"no shared state between routines" is true only of the plain form.
The exports are not the whole surface either: pump, child-reaping and
process-table functions and native entry points sit outside them, and
channels are not named-only. The module POD marks `share` as retired;
do not write new code around shared variables.

```perl
use Developer::Dashboard::GoRoutine;

go sub {
    channel(send => 'jobs', { id => 1, status => 'done' });
};

my $job = channel(receive => 'jobs');
print $job->{status};
wait_all();
```

Points that decide real code:

- A plain `go` returns nothing. Waiting for one routine is receiving
  on a channel it sends on; waiting for a set is a `waitgroup`. A
  plain routine that dies has its error caught and simply ends.
- `go(sub { ... }, \%opts)` with `after`, `every`, `readable`,
  `writable` or `pid` is a service routine - and so is `repeat => 1`
  on its own. Unknown options are silently ignored, so a misspelled
  trigger name quietly becomes a plain routine; spell options
  carefully. The service form returns a handle with `status`,
  `is_running`, `age`, `error`, `timeout`, `kill`,
  `cancel_requested` and `is_killed`, as the module POD describes.
  Service routines belong to the main interpreter alone: a triggered
  call inside a plain routine dies catchably, naming the worker
  restriction, before any registration, and handle `kill` and
  `timeout` throw there too. Plain `go`, channels, waitgroups and
  contexts stay available in a routine, `context(after)` included -
  its watcher is a plain routine on named channels, not a trigger.
- A triggered callback that blocks in an ordinary read or sleep
  prevents the other triggered callbacks from running until it
  returns. The library's own blocking calls are the exception: a
  channel send or receive, or a waitgroup wait, on the main
  interpreter pumps the dispatcher while it waits, so other
  triggered callbacks can run nested inside that wait. That is
  re-entrancy, not parallelism - shared lexicals can change under a
  callback that thought it was merely waiting. Keep callbacks short.
- Cancellation is cooperative for a routine that is running, but not
  never forced: a pending service routine that is killed or times
  out does not run again, and the exit drain cancels repeating
  routines. Pending is an overloaded word, so do not read it as
  never ran: a repeating routine goes back to pending between runs,
  while a callback waiting in a channel receive on an empty channel
  stays running and pumps on its existing call stack: when a value
  arrives the receive returns on that stack, and the callback is not
  left pending or re-dispatched. An opaque XS or C call that never
  returns cannot be
  torn down safely.
- Perl `exit` inside a routine is turned into an exception by the
  engine, so `eval { exit }` catches it and the routine continues.
  `POSIX::_exit` is not scoped that way.
- A channel name creates the channel on first use, except that
  `slot`, `send` and `close` on a name ending in `:done` die: that
  suffix belongs to a context's done channel. Receiving from one
  stays valid, and is how a routine waits for cancellation:
  `channel(receive => 'job:done')` returns `undef` once the
  context is done and its done channel is closed. With no `slot`, a sender returns
  once its value is queued for a waiting receiver, which is not the
  same as the receiver having taken it hand to hand; and calling
  `wait_all()` first may itself pump the receiver. Receive results
  explicitly, or set a `slot`, rather than relying on either
  ordering story.
- `wait_all()` in the main program waits for the engine and pending
  non-repeating routines, not for a triggered callback already
  running, and not for repeating routines. Inside a worker routine
  it returns at once.

`spawn` is a separate API for operating-system child processes. It
takes an argument vector and an options hash reference - the hash is
not omittable - with working directory, standard-stream paths, and
also `env`, `stdin_pipe`, `process_group` and `job_object`.
`process_group` is ignored on Windows, and `job_object` is silently
ignored on POSIX - each option means something on one side only, and
neither side says so at run time. The vector is never parsed by
a shell, though some Unix builds enter a named working directory
through a small `/bin/sh` wrapper that then execs the vector.

```perl
use Developer::Dashboard::GoRoutine ();

my $workspace = '.';   # any directory that exists; see below

my $pid = Developer::Dashboard::GoRoutine::spawn(
    [ $^X, '-e', 'sleep 1' ],
    { cwd => $workspace, process_group => 1 },
);
while (!Developer::Dashboard::GoRoutine::process_exited($pid)) {
    select undef, undef, undef, 0.02;
}
my $exit = Developer::Dashboard::GoRoutine::wait_process($pid);
```

A missing working directory is decided at compile time, not by a
glibc-versus-musl guess at run time. Builds with `__GLIBC__` or
`__APPLE__` carry the chdir in the spawn file actions and `spawn`
dies, so there is no process id to collect. Every other Unix gets
the wrapper shell, which fails to change directory and exits without
running the command, so a process id comes back for a command that
never ran. Windows croaks. The glibc and Apple form checks both the
addchdir call and the spawn itself and croaks when either reports an
error; that a missing directory surfaces in one of those two on
macOS is read from the code here, not proved on a Mac in this pass.
An empty `cwd` splits by platform: POSIX ignores it, while Windows
passes the empty string to `CreateProcessA`, the create fails and
`spawn` croaks. Where a
process id does come back, collect it with `wait_process` and judge
the exit status.

The module POD's FUNCTIONS section is not every public function:
`close_job` and `subreaper_syscall`, for example, are documented in
a later section. On Windows the spawn registry may store a plain
marker rather than a handle, and reaping can release a child before
`wait_process` is called, so do not rely on one handle being held
open per child until collection.

## Wiring the modules yourself

### The constructor pattern

Counted by the dated textual scan at
cdf579729e1ebc447b4efce60ac4f194222feaa3, whose method is stated
in words in [Architecture](Architecture) beside the snapshot kept
there as hand-maintained text between markers: 91 modules, 30 with
a column-0 `sub new`, and exactly
7 users of the shared `PathsRegistryArg` guard - `Collector`,
`Doctor`, `FileRegistry`, `Housekeeper`, `IndicatorStore`,
`PageStore` and `Prompt`. So there is no central constructor
contract. Other constructors that take `paths` die with their own
wording (`Config`, `Auth`, `WebSocket`), or do not require it at all
(`PageRuntime` takes everything optionally; `Web::Server`'s paths
are optional). Most constructors bless a hash reference, but
`IndicatorStore::Watch->new` can return undef when no native backend
is available, and the Starman classes inherit their construction.
Read the constructor you are calling.

Collaborators are often built inside rather than passed in:
`SkillManager` builds a paths registry when none is given,
`SkillDispatcher` builds its manager, `CLI::Suggest` and
`RuntimeManager` build collaborators, `Web::App` builds a page
runtime it was not given, and several more build lazily on first use.

Some modules are not classes: `JSON`, `Codec`, `HtmlEscape`,
`CronSchedule`, `Platform`, `Runtime::Result`, `WriteSequence` and
the small helpers are plain functions. `WriteSequence` is live - the
collector and indicator stores take their standing write counter
from it - and its own POD documents the counter, the torn-counter
failure and the maximum.

### The standard wiring

A trimmed shape from the shipped entry points. The staged CLI core
builds more; `app.psgi` builds a web-facing subset and, as written,
passes no config to `Web::App` and no paths to `Web::Server`, so
skill extensions cannot load through it. Do not copy `app.psgi` as a
complete wiring.

```perl
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::Config;
use Developer::Dashboard::PageStore;

my $paths  = Developer::Dashboard::PathRegistry->new(home => $ENV{HOME});
my $files  = Developer::Dashboard::FileRegistry->new(paths => $paths);
my $config = Developer::Dashboard::Config->new(files => $files, paths => $paths);
my $merged = $config->merged;

my $pages = Developer::Dashboard::PageStore->new(paths => $paths);
my $page  = eval { $pages->load_saved_page('welcome') };
if ( !$page ) {
    die $@ if $@ !~ /not found/;   # never overwrite a corrupt page
    $pages->save_page( { id => 'welcome', title => 'Welcome' } );
    $page = $pages->load_saved_page('welcome');
}
```

That guard matters: an earlier form of this example swallowed every
failure in `eval` and then saved, so a corrupt, unreadable or
unparseable existing page was silently overwritten in the real home
directory. Only a not-found error may lead to a save.

Notes:

- `Config->merged` merges the global configuration - skill config
  fragments included, each namespaced under its own underscored
  skill key rather than merged into the top level - with the
  repo-local configuration. Collectors, providers and indicators
  merge by logical identity; hashes merge recursively; other arrays
  and scalars are replaced wholesale by the right-hand side of each
  merge. Right wins, not depth as such: in `merged` the repo
  configuration is the right side, and any other caller of the
  merge decides its own winner by argument order.
- Alias registration is not something every entry point does.
  `app.psgi` registers neither file nor path aliases; the CLI core
  registers file aliases eagerly as it wires, and path aliases
  lazily, on first need; `Handle` registering
  `$config->path_aliases` is the handle's mechanism, not the core's.
  Register what your own program resolves.
- `Prompt` is not what `d2 ps1` runs (that is the native engine in
  `Ps1`), and it is not a live renderer for other consumers either:
  no production code calls its `render` or `render_tmux_status`.
  Objects are constructed and handed about, and `Web::App` reads the
  indicator store out of one. Do not build on it as a renderer.
- Building services directly does not load the layered env files.
  Call `Developer::Dashboard::EnvLoader->load_runtime_layers(paths => $paths)`
  if you want them, and read [EnvFiles](EnvFiles) first.

### Small examples, checked against the code

Collectors. `readfile`'s fourth value is the `Collector` object
itself, not a record; it builds its own store from all folders,
ignoring any registry you built; and a job that has never run gives
undefined values.

```perl
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Collector qw(readfile);

my $paths = Developer::Dashboard::PathRegistry->new(home => $ENV{HOME});
my $collector = Developer::Dashboard::Collector->new(paths => $paths);
$collector->write_job('sample', { name => 'sample', command => 'true' });

my ( $stdout, $stderr, $last_run, $store ) = readfile('sample');
```

Running jobs is `CollectorRunner`, and four production places
construct one: the CLI core, `Housekeeper`, `RuntimeManager` and
`SystemMenu`. There is no single shared runner to assume. Its
indicators argument is optional; a runner owns the managed loops it
started and `RuntimeManager` supervises them. Prefer the `d2`
handle or the command line unless you are building runtime machinery.
See [Collectors](Collectors).

Doctor audits runtime permissions and staged-helper drift, and also
shell bootstrap, SSL certificates, doctor hook results and saved pages
whose file names are legacy Latin-1 or CP1252 rather than valid UTF-8.
The SSL audit is called without the fix flag, so `fix => 1` does not
repair everything it reports. The legacy-name check does take the flag:
an audit names the `legacy-page-name` issues it finds in the directories
it can open - one it cannot open is passed over in silence - and renames
nothing, and `fix => 1`, with no audit required before it, renames a page
that can be rescued to the UTF-8 spelling of its CP1252 reading, NFC
normalised, by hard link plus unlink, refusing named - file untouched -
a collision after normalisation, an undefined CP1252 byte, a UTF-8
basename over 255 bytes (the basename alone, not the whole target path),
a target rejected by the page id rules, a legacy directory component, a
backslash in the relative path and a hard link the filesystem refuses.
One ending is not untouched: where the new name links but the legacy
spelling will not unlink, both spellings hold the one file and the report
says so. It returns nothing where Perl reports Windows or macOS, a bare
platform gate with no filesystem test, and a rescued page still stands in
that run's report with `fixed` 1. The whole contract is in
[Upgrading-and-Diagnostics](Upgrading-and-Diagnostics).

```perl
my $doctor = Developer::Dashboard::Doctor->new(paths => $paths);
my $report = $doctor->run;            # audit only
my $fixed  = $doctor->run(fix => 1);  # repairs what fix reaches
```

Pages as data. Run before it was printed here: without a `BOOKMARK`
section the id is undefined, and `canonical_instruction` serialises
to the older colon-and-separator form, not the `===` headers it
parsed.

```perl
use Developer::Dashboard::PageDocument;

my $text = "===TITLE===\nDemo\n===BOOKMARK===\ndemo\n===HTML===\n<p>Hello</p>\n";
my $page = Developer::Dashboard::PageDocument->from_instruction($text);
my $id = $page->id;                    # 'demo'; undef without BOOKMARK
print $page->canonical_instruction;    # colon-and-separator form
```

A `TITLE:` line takes the whole remainder as a single section only
when the text carries no section separator; with a separator it is
one section among several. Parts that are not a recognised section
name and a colon are dropped silently, in both forms - a misspelled
section name loses its text without an error, so check what parsed
before saving over the original. `PageRuntime`'s files, paths and aliases
are all optional. `PageResolver`, by contrast, dies without each of
config, pages, paths and actions - and then never uses the actions
object it required. See [Pages](Pages).

Cron expressions, without any state:

```perl
use Developer::Dashboard::CronSchedule ();

my ($fields, $error) = Developer::Dashboard::CronSchedule::parse_cron_expression('0 9 * * MON');
my $inside = Developer::Dashboard::CronSchedule::cron_expression_matches_now('0 9 * * MON');
```

Hooks read earlier hooks through `Runtime::Result`, which hides
whether the payload stayed inline or spilled to a file:

```perl
use Developer::Dashboard::Runtime::Result;

my $all    = Developer::Dashboard::Runtime::Result::current();
my $stdout = Developer::Dashboard::Runtime::Result::stdout('00-first.pl');
my $prev   = Developer::Dashboard::Runtime::Result::last_result();
my $stop   = Developer::Dashboard::Runtime::Result::stop_requested($prev);
```

Skills. Both SYNOPSIS sections show `->new()` with no arguments;
neither shows a paths form, whatever the constructors accept. Those
calls clone, pull, delete and execute, so [Skills](Skills) is the
safer first read.

Platform and small helpers:

```perl
use Developer::Dashboard::Platform qw(native_shell_name shell_command_argv);
my $shell = native_shell_name();
my @cmd   = shell_command_argv('git status');

use Developer::Dashboard::Codec qw(encode_payload decode_payload);
my $token = encode_payload('a page instruction, or any other string');
my $back  = decode_payload($token);
```

Browser routes that execute a transient payload are disabled by
default; see [Namespacing](Namespacing) and [Access](Access).

The WebSocket server directly. Its POD narrows direct use to tests
and tools running against a fixture home. `app.psgi` starts no
WebSocket at all. A companion failure is not one story: in a managed
background start, a recorded bind failure on a realtime port of its
own - or that port found held by processes outside the serve - makes
staging terminate the spawned web child and die, so the serve does
not continue without its companion. Warning-and-continue is the
foreground form, and companion failures other than that bind. So a
foreground service may hold no realtime port at all, and a bind
failure's wording is the operating system's, not a guaranteed
"address in use".

```perl
use Developer::Dashboard::WebSocket;

my $server = Developer::Dashboard::WebSocket->new(
    paths             => $paths,
    idle_seconds      => 30,
    handshake_seconds => 30,
    setup_seconds     => 5,
);
$server->start;
my $port = $server->port;
$server->stop;
```

### Code inside pages and skills

Each saved page `CODE*` block imports `j` and `je` from `DataHelper`
automatically. `Folder`, `DataHelper` and `Zipper` are compatibility
helpers for bookmark code; `File` has no production caller at all and
survives for older bookmark code that names it directly. A skill
`lib/Dashboard.pm` can register Dancer2 hooks for the shared app; see
the `Web::DancerApp` POD, [Skills](Skills) and [Pages](Pages).

## What is public, and what the POD does not say

The module POD marks no stability level, support promise or
deprecation policy. This page will not invent one.

| Signal | Modules |
| --- | --- |
| Written for external Perl code | `Developer::Dashboard`, `Handle`, `env->include(...)`, GoRoutine's exported functions. |
| Author-facing surfaces inside the product | `Runtime::Result` for hook and custom command code; `File`, `Folder`, `DataHelper` and `Zipper` for bookmark code; a skill `lib/Dashboard.pm` and its Dancer2 hooks. These are real surfaces, and an earlier form of this table wrongly excluded them. |
| Ordinary SYNOPSIS, no stability mark | Most services and stores, `WriteSequence` included. |
| Direct use narrowed by its own POD | `WebSocket` (tests and tools, fixture home), `SystemMenu::Runner`, `System::Menu`, `Ps1`. |
| Private or internal | `InternalCLI`; `ProcessSupervision`, whose POD says no public API; `StreamDrain`; the helpers whose source is `share/private-cli/`, staged under the runtime `cli/dd/` - 40 of its 41 files, `source` never staged and not a working command; `CLI::*`, which are command implementations and also helpers and catalogues, not command modules only; `Web::DancerApp`, which is not mere transport wiring - it owns the route table, skill extension loading and the auth bypass list - with `Web::StarmanHandler` and `Web::StarmanServer`. |
| Dead, documented here as dead | `UpdateManager` (no production caller; the real upgrade is `CLI::Upgrade`), `CLI::SeededPages` (no live caller, and its `page_for_id` always dies), the `Prompt` renderer, `File` in production, and `PageResolver`'s required-but-unused actions dependency. |

Practical reading: the `d2()` handle, `env->include`, GoRoutine and
the author-facing surfaces are what your code should use. Services
below them are readable and wiring them is reasonable, but no POD
promises a constructor argument or return shape will stay. Pin what
you depend on with your own tests.

Two cautions. Several objects write to the runtime, and direct calls
bypass the switchboard's hooks and env loading. And the native pieces
differ without the compiled extension: HTML escaping has a documented
Perl path; file watching returns no watcher; `Crypto::PBKDF2` does
not degrade - it returns undef and the caller must run its own Perl
implementation; `GoRoutine` and `Ps1` die.

## See also

[Embedding](Embedding), [API Reference](API-Reference),
[Architecture](Architecture), [Collectors](Collectors),
[Pages](Pages), [WebSocket](WebSocket), [Skills](Skills),
[EnvFiles](EnvFiles), [Prompt](Prompt), [Access](Access) and
[CLI Reference](CLI-Reference).
