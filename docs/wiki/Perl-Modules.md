<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
# Perl Modules

> Authored in the repository under docs/wiki. Verified from the code
> at the verified commit named in the footer of this page: the
> [Embedding](Embedding) guide, each module's own SYNOPSIS and
> description POD, and the constructors as written. Code examples below
> come from that POD, or from the wiring in the shipped entry points,
> and are marked as such. The repository is the source of truth;
> [API Reference](API-Reference) indexes the modules' own POD, which
> is the reference for arguments and return values.

There are three ways in, in the order most Perl code should try them:

1. `use Developer::Dashboard` and the `d2()` handle, for the same
   runtime the command line resolves.
2. The GoRoutine functions, exported by the same import, for parallel
   work and native processes.
3. The individual modules, wired by hand, when you need a store, the
   merged configuration or another service directly.

## First choice: the d2() handle

Perl code that wants a configured path alias, or the output of any other
subcommand, does not need to build a path registry, file registry and
config loader by hand. `use Developer::Dashboard` exports `d2()`, a
memoised runtime handle scoped to the current working directory. From
the [Embedding](Embedding) guide:

```perl
use Developer::Dashboard;

my $foo = d2->paths->{foo};        # in-process, no subprocess
my $out = d2->doctor->();          # shells to `d2 doctor`
my $lst = d2->collector->list->(); # shells to `d2 collector list`
```

`d2->paths` resolves in-process, the same table `d2 paths` prints:
built-in runtime roots plus any custom alias added with `d2 path add`
(`foo` above is such an alias; an alias nobody added is simply absent
from the table, not an error).
Any other bareword method name starts a lazy chain that mirrors the
CLI's own dispatch at arbitrary depth, and nothing executes until the
chain is terminated with a call, the trailing `->()`.

The rules, from `Developer::Dashboard::Handle` and its POD:

- An un-terminated chain is inert in boolean, numeric and string
  context, and stringifies to something obviously non-executing such as
  `d2 proxy: collector.list`, so a stray debug print cannot run a
  command.
- A chain onto an installed skill keeps the dotted form the switchboard
  accepts for skill commands, such as `d2 example-skill.hello`. Any
  other chain dispatches its segments as separate words, the spaced form
  multi-word built-ins accept, such as `d2 collector list`.
- Underscores become hyphens in every segment, because a Perl method
  name cannot contain a hyphen. The cost: a command genuinely spelled
  with an underscore cannot be named through the chain. Use `run()` for
  those; it is verbatim.
- In a chain, an even-length argument list is treated as complete
  `key => value` pairs and translated to CLI flags, so
  `d2->somecmd( arg1 => 1 )->()` runs `d2 somecmd --arg1 1`. An
  odd-length list can never be complete pairs, so it passes through
  unchanged as positional arguments, as in
  `d2->path->del('myalias')->()`. Perl cannot tell `('a' => 'b')` apart
  from `('a', 'b')` at run time, so two positional arguments through a
  chain would be read as one flag pair. `run()` is the escape hatch.
- `d2->run(...)` takes its words as separate arguments and changes
  nothing: `d2->run('an_underscored_command')`, or a dotted skill
  command followed by its flags as separate words.
- Output is decoded from JSON into a real Perl structure automatically
  when the command's stdout parses as a JSON structure, and returned as
  plain trimmed text otherwise. A failing subcommand raises an
  exception with its error output attached, rather than returning
  silently as if it had succeeded.
- Everything except `paths` shells out to the real `d2` command, found
  on `PATH`, so layered env files and hooks run exactly as they do in a
  shell. That also means `d2` must be installed and on `PATH` for those
  calls, even though the modules are loaded.
- One handle is memoised per working directory, and the paths table is
  cached on the handle. A long-running program that adds a path alias
  through the CLI should not expect `d2->paths` in the same process to
  pick it up.

`Handle`'s own POD is plain about who this is for: nothing in the
shipped CLI uses it; it is a convenience entry point for external Perl
code that embeds this distribution. See [Embedding](Embedding) for the
guide, and [CLI Reference](CLI-Reference) for the commands a chain can
reach.

## Env includes from Perl

`use Developer::Dashboard` also makes `env->include(...)` available, the
`.env.pl` counterpart to the `# include <skill.path>` comment directive
a plain `.env` file can use. It pulls one named skill's own `.env` and
`.env.pl` in by its dotted path, namespacing every resulting variable
under the skill's path in UPPERCASE with double underscores: `foo`'s
nested `bar` sub-skill's own `BOB=1` arrives as `$ENV{FOO_BAR__BOB}`,
never a bare `$ENV{BOB}`. From the [Embedding](Embedding) guide:

```perl
use Developer::Dashboard;

env->include('foo.bar');      # foo's nested bar sub-skill only
env->include('foo.bar.*');    # foo.bar, plus every sub-skill nested under it
```

`env` is a real second package declared inside `Developer::Dashboard`,
not an exported sub, because Perl resolves a bareword immediately before
`->` as a literal package name at parse time. Loading the module is what
makes it available. That example assumes a skill `foo` with a nested
`bar` is installed. The return is always an array reference, the env
files loaded in order: a name no layer has installed is not an error,
it loads nothing and returns an empty array reference - which is true,
so a plain truth check on it detects nothing - and an installed skill
with no env files returns the same empty reference. Dereference it to
see whether any file loaded, and where installation itself must be
checked, look for the nested directory itself - `foo/skills/bar`
under one of the skills roots `PathRegistry`'s `skills_roots`
returns, which is exactly where the include looks - rather than
reading anything into this return. `SkillManager`'s `get_skill_path`
and `list` inventory top-level skills only, so they can confirm
`foo` but never `foo.bar`. See [EnvFiles](EnvFiles) for the
file-native directive and the layer order.

To inspect where a value came from after layered loading,
`Developer::Dashboard::EnvAudit` records which dashboard-managed env
file supplied each effective variable. Its SYNOPSIS:

```perl
use Developer::Dashboard::EnvAudit;

my $entry = Developer::Dashboard::EnvAudit->key('FOO');
my $all   = Developer::Dashboard::EnvAudit->keys;
```

Caller-exported variables are not attributed to env files.

## Parallel work and native processes: GoRoutine

`Developer::Dashboard::GoRoutine` is part of this distribution; callers
do not need to install or load a separate GoRoutine distribution. For a
single-import interface, `use Developer::Dashboard` exports `d2` and
GoRoutine's exported functions. At the verified commit named in the footer of this page those
are `go`, `wait_all`, `channel`, `choose`, `waitgroup`, `context`,
`spawn`, `process_running`, `process_exited`, `wait_process`,
`write_stdin`, `close_stdin` and `terminate_process`, and the source
syntax for `go sub { ... }` is installed by that import as well. The
original `use Developer::Dashboard::GoRoutine` import remains available.
The module requires the compiled XS bundle and dies without it; there is
no Perl fallback.

Routines run genuinely in parallel on a C engine reached through the XS
bundle. No Perl code ever sees a thread: there is no `fork()` and no Perl
`threads` module, and the exported functions are the whole surface.
There is no shared state between routines. The module POD marks `share`
as retired, so do not write new code around shared variables, whatever
an older example shows: routines exchange values through named channels,
a set of routines is waited on with a `waitgroup`, and cancellation and
deadlines travel through a `context`.

The module's own SYNOPSIS:

```perl
use Developer::Dashboard::GoRoutine;

go sub {
    channel(send => 'jobs', { id => 1, status => 'done' });
};

my $job = channel(receive => 'jobs');
print $job->{status};
wait_all();

go sub {
    my $value = channel(receive => 'numbers');
    print $value;
};

channel(send => 'numbers', 123);
wait_all();
```

Points that decide real code, all from the module POD:

- A plain `go` returns nothing. There is no handle, no process id and no
  name to wait on: waiting for one routine is receiving on a channel it
  sends on when it finishes, waiting for a set is a `waitgroup`, and
  waiting for everything is `wait_all`. A plain routine that dies has
  its error caught by the engine and simply ends.
- `go(sub { ... }, \%opts)` with triggers - `after`, `every`,
  `readable`, `writable`, `pid` - is a service routine. It keeps its
  main-thread dispatch and returns a routine handle, with eight methods:
  `status`, `is_running`, `age`, `error`, `timeout`, `kill`,
  `cancel_requested` and `is_killed`. `status` is the routine's state and
  `is_running` is true only while that state is running; `age` is the
  seconds from when `go` scheduled it to its finish, or to now while it is
  unfinished; `error` is what a failed routine died with, undefined
  otherwise. `timeout` sets a deadline in seconds, zero clearing it, and
  returns the handle, and `kill` asks the routine to stop.
  `cancel_requested` is true once a kill or a timeout has asked a running
  routine to stop, so a callback that yields should check it and wind down,
  and `is_killed` is true when the routine ended killed or timed out. Those
  methods are the triggered form's alone.
- A plain engine routine may block; a blocked plain routine stalls only
  itself. A triggered service routine is not covered: its callback runs
  synchronously on the main-thread dispatcher, so a callback that blocks
  in an ordinary read, sleep or other call that does not return to the
  dispatcher prevents the other triggered callbacks from running until
  it returns. Keep triggered callbacks short, and hand blocking work to
  a plain routine or `spawn`. Output printed by routines running at the
  same time interleaves, so routines
  that must present output in order should pass it through a channel to
  one place that prints it.
- Cancellation is cooperative and travels through a `context`. A routine
  that never looks is never forced, and an opaque XS or C call that never
  returns cannot be forcibly torn down safely.
- Inside a routine, Perl `exit` unwinds that routine instead of
  terminating the whole process.
- A channel name is the channel, and the first use of a name creates it.
  With no `slot` set, a send waits until a receiver takes the value hand
  to hand, so receive the results before calling `wait_all()` on an
  unbuffered channel - waiting first waits for a sender that is itself
  waiting for the receive - or set a `slot` first. What a channel
  carries is decided by the value's kind, and
  each kind has its limits, set out in full in the module POD.
- `wait_all()` waits until no finite routine is still running. Repeating
  routines are services, not tasks, and are not waited for.

`spawn` and its companions are a separate API for operating-system child
processes. `spawn` takes an executable argument vector and optional
working-directory and standard-stream paths; the vector is never
parsed by a shell, though on a Unix without the spawn chdir file
action (Alpine and other musl systems) a named working directory is
entered by a small `/bin/sh` wrapper that then execs the vector as
given.
Use it where a distinct process id, process isolation, or child-process
lifecycle is required. Worker routines are not substitutes for those
process semantics. From the module POD, with the working directory named:

```perl
use Developer::Dashboard::GoRoutine ();

my $workspace = '.';   # any directory that exists; see below for a missing one

my $pid = Developer::Dashboard::GoRoutine::spawn(
    [ $^X, '-e', 'sleep 1' ],
    { cwd => $workspace, process_group => 1 },
);
while (!Developer::Dashboard::GoRoutine::process_exited($pid)) {
    select undef, undef, undef, 0.02;
}
my $exit = Developer::Dashboard::GoRoutine::wait_process($pid);
```

A missing working directory is platform-dependent, so do not rely on
`spawn` refusing it. Where the spawn file actions carry the chdir
(glibc Linux and macOS) `spawn` dies there and no child starts. On
Alpine and other musl systems `spawn` succeeds and returns a process
id: the wrapper shell fails to change to the missing directory and
exits without ever running the requested command. Either way the
child's own result is the check that holds everywhere - collect it
with `wait_process` and judge the exit status, rather than taking a
returned process id as proof the command ran.

The module POD's FUNCTIONS section is the reference for every public
function in the package, exported and fully qualified alike. Read it
before using channels for code references, handles or database handles,
and before relying on process behaviour on Windows, where the spawn
wrapper keeps one handle open per child until `wait_process` collects it.

## Wiring the modules yourself

### The constructor pattern

Constructors take named arguments and bless a hash reference. There is no
object framework to learn. Collaborators are passed in, and the paths
registry is the one almost everything needs: most constructors that take
`paths` die with `Missing paths registry` without it, through the shared
guard in `Developer::Dashboard::PathsRegistryArg`. `Config` also dies
without its file registry. A few modules build what they were not given:
`SkillManager` builds a paths registry from the home directory when
`paths` is omitted, `SkillDispatcher` builds its manager, and
`PathRegistry` itself needs only a home directory, which it resolves
from the environment when `home` is not passed.

Some modules are not classes at all. `JSON`, `Codec`, `HtmlEscape`,
`CronSchedule`, `Platform`, `Runtime::Result` and the small helpers are
plain functions, exported on request or called by their fully qualified
names.

### The standard wiring

This is a trimmed shape from the shipped entry points. The staged CLI
core builds more (collectors, doctor, housekeeper, Docker and the
runtime manager); `app.psgi` builds only the web-facing subset and
none of those. Trimmed here to the services most programs want. Each
constructor call is the one in that module's SYNOPSIS or in the entry
points:

```perl
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::Config;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::Prompt;

my $paths = Developer::Dashboard::PathRegistry->new(home => $ENV{HOME});
my $root  = $paths->current_project_root;

my $files  = Developer::Dashboard::FileRegistry->new(paths => $paths);
my $config = Developer::Dashboard::Config->new(files => $files, paths => $paths);
my $merged = $config->merged;

my $pages = Developer::Dashboard::PageStore->new(paths => $paths);
# A fresh d2 init seeds no saved pages and load_saved_page dies on a
# missing id, so create welcome first where it does not already exist.
my $page = eval { $pages->load_saved_page('welcome') };
if ( !$page ) {
    $pages->save_page( { id => 'welcome', title => 'Welcome' } );
    $page = $pages->load_saved_page('welcome');
}

my $indicators = Developer::Dashboard::IndicatorStore->new(paths => $paths);
my $prompt = Developer::Dashboard::Prompt->new(
    paths      => $paths,
    indicators => $indicators,
);
binmode STDOUT, ':encoding(UTF-8)';   # the prompt carries wide characters
print $prompt->render(jobs => 1);
```

Notes on that example:

- `Config->merged` is the merged global and repo-local configuration.
  Matching collector and provider entries merge by logical identity, so
  deeper layers can override fields such as `interval` or nested
  `indicator` metadata without discarding inherited defaults. The entry
  points also register the configured aliases back into the registries -
  `$files->register_named_files( $config->file_aliases )`, and
  `Handle` registers `$config->path_aliases` into the paths - so do the
  same if your program resolves configured aliases.
- `FileRegistry` maps logical file names to concrete runtime files:
  `my $json = $files->read('global_config');` is its SYNOPSIS line.
- `Prompt` renders from cached indicator state, current directory
  context and git metadata. It is not what `d2 ps1` runs: that command
  runs the native engine in `Developer::Dashboard::Ps1`, which renders
  the same format byte for byte. `Prompt` remains the renderer for the
  prompt's other consumers. See [Prompt](Prompt).
- Building services directly does not load the layered env files for
  you. The switchboard does that before a command runs; a program that
  wires modules itself and wants the same environment calls
  `Developer::Dashboard::EnvLoader->load_runtime_layers(paths => $paths)`,
  from that module's SYNOPSIS, and should read [EnvFiles](EnvFiles) for
  the order and for caller-value precedence first.

### Small examples from module SYNOPSIS sections

Collectors. `Collector` owns the on-disk storage model for job
definitions, status records, latest outputs and log transcripts. Its
SYNOPSIS writes a job definition, so treat the first half as a write to
the runtime, not a read:

```perl
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Collector;

my $paths = Developer::Dashboard::PathRegistry->new(home => $ENV{HOME});
my $collector = Developer::Dashboard::Collector->new(paths => $paths);
$collector->write_job('sample', { name => 'sample', command => 'true' });

use Developer::Dashboard::Collector qw(readfile);
my ( $stdout, $stderr, $last_run, $record ) = readfile('sample');
```

Running jobs is `CollectorRunner`, constructed in the entry points from
the collectors, files, indicators and paths, with
`$runner->run_once($job)` in its SYNOPSIS. Prefer the `d2` handle or the
command line unless you are building runtime machinery: scheduling,
timeouts, process naming and persisted loop state are the runner's, and
the managed loops and watchdog belong to `RuntimeManager`. See
[Collectors](Collectors).

Indicators. `IndicatorStore` stores the small status indicators the
prompt and dashboard views consume. Its SYNOPSIS line,
`$store->set_indicator('docker', status => 'ok');`, writes state that
those surfaces will then show.

Doctor. `Doctor` audits the current home runtime and any older dashboard
roots in the home directory: owner-only directories and files, and staged
helpers against the shipped assets.

```perl
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Doctor;

my $paths = Developer::Dashboard::PathRegistry->new(home => $ENV{HOME});
my $doctor = Developer::Dashboard::Doctor->new(paths => $paths);
my $report = $doctor->run;              # audit only
my $fixed  = $doctor->run(fix => 1);   # the SYNOPSIS form: repairs as it goes
```

Pages as data. `PageDocument` is the common page model for saved,
transient encoded and provider-generated pages:

```perl
use Developer::Dashboard::PageDocument;

my $text = "===TITLE===\nDemo\n===HTML===\n<p>Hello</p>\n";
my $page = Developer::Dashboard::PageDocument->from_instruction($text);
my $id = $page->id;
print $page->canonical_instruction;
```

The section headers stand on their own lines, `===TITLE===` and
`===HTML===` above; a `TITLE:` line with the rest trailing after it is
the legacy single-section form, which takes the whole remainder as the
title and leaves the body empty. Rendering and `CODE*` execution are
`PageRuntime`, constructed with the
files, paths and configured aliases; resolution from saved files and
generated sources is `PageResolver`. See [Pages](Pages).

Cron expressions, without any state:

```perl
use Developer::Dashboard::CronSchedule ();

my ($fields, $error) = Developer::Dashboard::CronSchedule::parse_cron_expression('0 9 * * MON');
my $inside = Developer::Dashboard::CronSchedule::cron_expression_matches_now('0 9 * * MON');
```

The module is pure: it never decides whether a job should fire.

Hooks. Perl hook and custom command code reads what earlier hooks did
through `Developer::Dashboard::Runtime::Result`, which hides whether the
payload stayed inline in `RESULT` or spilled into `RESULT_FILE`:

```perl
use Developer::Dashboard::Runtime::Result;

my $all    = Developer::Dashboard::Runtime::Result::current();
my $stdout = Developer::Dashboard::Runtime::Result::stdout('00-first.pl');
my $prev   = Developer::Dashboard::Runtime::Result::last_result();
my $stop   = Developer::Dashboard::Runtime::Result::stop_requested($prev);
```

Skills. `SkillManager` manages the lifecycle of installed skills and
`SkillDispatcher` executes their commands. Their SYNOPSIS sections show
`install`, `list`, `get_skill_path`, `update` and `uninstall` on the
manager, and `dispatch`, `execute_hooks`, `get_skill_config` and
`get_skill_path` on the dispatcher, both constructed with no arguments
or with your paths registry. Those calls clone, pull, delete and execute,
so the command line and [Skills](Skills) are the safer first read.

Platform and small helpers:

```perl
use Developer::Dashboard::Platform qw(
    native_shell_name
    shell_command_argv
    command_argv_for_path
);

my $shell = native_shell_name();
my @cmd = shell_command_argv('git status');

use Developer::Dashboard::JSON qw(json_encode json_decode);
use Developer::Dashboard::Codec qw(encode_payload decode_payload);
my $text = 'a page instruction, or any other string';
my $token = encode_payload($text);
my $back  = decode_payload($token);
```

`Codec` is the compact payload transport for transient page and action
tokens. Browser routes that execute a transient payload are disabled by
default; see [Namespacing](Namespacing) and [Access](Access) before
building token URLs.

The WebSocket server directly. Its POD says the web control layer starts
and stops it with the web service, and direct use is for tools
that need a server bound to a chosen home's web settings:

```perl
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::WebSocket;

my $paths = Developer::Dashboard::PathRegistry->new(home => $ENV{HOME});
my $server = Developer::Dashboard::WebSocket->new(
    paths             => $paths,
    idle_seconds      => 30,    # optional; 30 is the production default
    handshake_seconds => 30,    # optional; 30 is the production default
    setup_seconds     => 5,     # optional; 5 is the production default
);
$server->start;            # binds the web settings' websocket_port
my $port  = $server->port;
my $total = $server->producer_count;
$server->stop;             # releases the listener
```

Construction dies without the paths registry, a bind failure dies in
`start`, and a setup that fails or does not complete within
`setup_seconds` is a failed start with the listener closed. Run it where
no dashboard is already serving, or point `web.websocket_port` in that
home's config at a free port first: the running service holds 7531 by
default, and the second bind dies naming the address in use. To consume
streams rather than run a server, see [WebSocket](WebSocket).

### Code inside pages and skills

Saved page `CODE*` blocks are Perl too, with help already in place. Each
CODE block imports `j` and `je` from `Developer::Dashboard::DataHelper`
automatically. `File`, `Folder`, `DataHelper` and `Zipper` are the older
compatibility helpers kept under the `Developer::Dashboard::` namespace
for bookmark code: file input and output with alias support, folder path
resolution, JSON helpers, and token encoding and Ajax command building.
Skill pages get the ordered skill env files in a request-local overlay
and the skill `lib/` directories scoped into `@INC`, with the
page-providing skill first. A skill `lib/Dashboard.pm` can register
Dancer2 hooks for the shared app; the worked hook example is in the
`Web::DancerApp` POD, indexed from [API Reference](API-Reference), and
the authoring rules are in [Skills](Skills) and [Pages](Pages).

## What is public, and what the POD does not say

The module POD does not mark a stability level, a support promise or a
deprecation policy for individual modules. This page will not invent
one. What the POD does say, module by module:

| Signal in the POD | Modules |
| --- | --- |
| Written for external Perl code | `Developer::Dashboard` and `Handle`: a convenience entry point for scripts and other distributions that embed this one. `env->include(...)` for `.env.pl` files. |
| A public function reference | `GoRoutine`: its FUNCTIONS section is the reference for every public function in the package, and says which are exported and which are called by their fully qualified names. |
| Ordinary SYNOPSIS and description, no stability mark | Most services and stores: `PathRegistry`, `FileRegistry`, `Config`, `PageStore`, `PageDocument`, `Collector`, `IndicatorStore`, `SessionStore`, `Auth`, `Prompt`, `Doctor`, `Housekeeper`, `EnvLoader`, `EnvAudit`, `CronSchedule`, `JSON`, `Codec`, `Platform`, `Runtime::Result`, `SkillManager`, `SkillDispatcher`, `DockerCompose` and the rest. |
| Direct use narrowed by its own POD | `WebSocket`: direct use is narrowed to tools that run their own server. `SystemMenu::Runner`: use it from the private foreground runtime, and do not instantiate it from lightweight CLI commands. `System::Menu`: higher-level code should normally use `SystemMenu` and its runner rather than constructing the low-level menu directly. `Ps1`: the thin face of `d2 ps1`, with no Perl reimplementation to fall back to. |
| Private or internal by name and description | `InternalCLI`, the private runtime helper executables; the staged helpers under `share/private-cli/`; `CLI::*` command modules, which implement commands rather than offer a library; `Web::DancerApp`, `Web::StarmanHandler` and `Web::StarmanServer`, which are transport wiring. |

Practical reading of that table: the `d2()` handle, `env->include` and
GoRoutine are the surfaces documented for your code. The services below
them are documented and readable, and wiring them as the entry points do
is reasonable, but no POD promises that a constructor argument or a
return shape will stay as it is. Pin what you depend on with your own
tests, and re-read the module POD when you upgrade.

Two more cautions. Several of these objects write to the runtime -
stores, the doctor with `fix`, the skill manager, the housekeeper - and
direct calls bypass the switchboard's hooks and env loading. And the
native pieces differ in what happens without the compiled extension:
HTML escaping has a documented Perl path, PBKDF2 and file watching
degrade as their POD describes, and `GoRoutine` and `Ps1` die.

## See also

[Embedding](Embedding) for the guide this page builds on,
[API Reference](API-Reference) for the modules' own POD,
[Architecture](Architecture) for how the layers fit together,
[Collectors](Collectors), [Pages](Pages), [WebSocket](WebSocket),
[Skills](Skills), [EnvFiles](EnvFiles), [Prompt](Prompt),
[Access](Access) and [CLI Reference](CLI-Reference).
