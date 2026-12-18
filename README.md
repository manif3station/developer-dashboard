<!-- Generated from lib/Developer/Dashboard.pm POD by bin/sync-readme-from-pod. Do not edit manually. -->

# Developer Dashboard

<p align="center">
  <img src="docs/assets/banner.png" alt="Developer Dashboard — a home for day-to-day development" width="100%">
</p>

<p align="center">
  <a href="https://metacpan.org/pod/Developer::Dashboard"><img src="https://img.shields.io/cpan/v/Developer-Dashboard.svg" alt="CPAN version"></a>
  <img src="https://img.shields.io/badge/Perl-5.40.0%2B-2e6ea6?logo=perl&amp;logoColor=white" alt="Perl 5.40.0 and later">
  <img src="https://img.shields.io/badge/platform-macOS%20%7C%20Linux%20%7C%20Windows-1f2933" alt="macOS, Linux and Windows">
  <a href="LICENSE"><img src="https://img.shields.io/badge/Licence-MIT-green.svg" alt="MIT licence"></a>
</p>

Developer Dashboard brings the everyday tools of local development into one place. Its browser interface, shell commands, prompt status, and scheduled checks share the same saved pages, settings, and runtime data.

## Choose a starting point

| Goal | Start here |
| --- | --- |
| Install it | [Installation](#installation) |
| Open it for the first time | [First Run](#first-run) |
| Save pages, links and actions | [Working With Pages](https://metacpan.org/pod/Developer::Dashboard::Guide::Pages) |
| Run scheduled checks in the prompt and browser | [Working With Collectors](https://metacpan.org/pod/Developer::Dashboard::Guide::Collectors) |
| Manage containers | [Docker Compose](https://metacpan.org/pod/Developer::Dashboard::Guide::Docker) |
| Add reusable commands and integrations | [Skills System](https://metacpan.org/pod/Developer::Dashboard::Guide::Skills) |
| Contribute | [Maintainer Guide](lib/Developer/Dashboard/Guide/Maintainer.pod) |

## Quick start

Bootstrap a blank Alpine, Debian, Ubuntu, Fedora or macOS machine with the streamed installer. The streamed form is the primary route; running `./install.sh` from a checkout or an extracted tarball also works, and by default the installer then uses that checkout. The streamed form needs `curl` already present; where it is not, install it first with the system package manager (on Alpine, `apk add curl` as root, or `sudo apk add curl` where `sudo` is already available):

```sh
curl https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.sh | sh
```

On Windows PowerShell the streamed form is the primary route. Running the script from a checkout also works, but by default it does not install that checkout: unless `DD_INSTALL_CPAN_TARGET` names another target, `install.ps1` clones the current GitHub `master` head into a temporary checkout and installs that, streamed or from a checkout alike. Set `DD_INSTALL_CPAN_TARGET` to a tree first to install that tree.

```powershell
irm https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.ps1 | iex
powershell -ExecutionPolicy Bypass -File .\install.ps1   # from a checkout; still clones master by default
```

```sh
cpanm --no-wget --notest Developer::Dashboard   # from CPAN
```

```sh
d2 init
d2 serve      # starts the web interface
```

## What's inside

- **Browser pages** for links, notes, forms, and reusable actions.
- **Command line tools** for opening files, navigating to project paths, querying structured data, managing pages, and running repeatable tasks.
- **Collectors and prompt status** for scheduled checks whose latest results can appear in the browser and shell prompt.
- **Project configuration** for path aliases, command extensions, API settings, and Docker Compose overlays, with project settings layered over shared settings.
- **Skills and integrations** for reusable commands, pages, and runtime extensions, including workspace-aware conversations through supported AI command line tools.
- **Cross-platform use** with installers and runtime support for macOS, Linux, and Windows.

## Repository map

```
bin/         the d2 command line entry point and the README sync script
lib/         Developer::Dashboard modules, including the guides under Guide/
script/      maintainer helpers, such as the diagram and audit scripts
share/       private CLI helpers and browser assets
xlib/        the XS and C sources for the native bundle
native/      native system menu helpers
t/           test suite, with a coverage gate
docs/        the README header, images and assets
app.psgi     PSGI entry point for the web stack
install.sh   Unix and macOS bootstrap
install.ps1  Windows bootstrap
```

## Contributing

See the [Maintainer Guide](lib/Developer/Dashboard/Guide/Maintainer.pod) for local development, testing and coverage. Open a pull request as a draft while work is in progress, and mark it ready only when it is done and verified.

## Licence

[MIT](LICENSE)

# INTRODUCTION

Developer Dashboard brings the everyday tools of local development into one
place. Its browser interface, shell commands, prompt status, and scheduled
checks share the same saved pages, settings, and runtime data.

Use it to keep project links and notes close at hand, run repeatable checks,
open files quickly, inspect structured data, and manage recurring container
workflows. Project-specific settings can sit alongside shared home settings,
so one installation can support several codebases without forcing them to use
the same pages or commands.

<div>
    <p><img src="https://raw.githubusercontent.com/manif3station/developer-dashboard/master/docs/images/init.png" alt="A terminal session: d2 init reports the runtime it created in the home directory, and d2 page list shows the two built-in provider pages, project-context and system-status." /></p>
</div>

First run: `d2 init` creates the runtime and reports where it lives. It seeds no saved pages; `system-status` and `project-context` are built-in provider pages generated when they are asked for.

## Start Here

New users can follow the guide in this order:

- Install the command line tool using ["Installation"](#installation).
- Create the initial runtime and open the browser using ["First Run"](#first-run).
- Add saved pages and actions using [Working With Pages](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3APages).
- Connect checks to prompt and browser status using [Working With Collectors](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3ACollectors)
and [Prompt Integration](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3APrompt).

Experienced users can go directly to the reference topics for
[Environment Customisation](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3AEnvFiles), [Browser Access Model](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3AAccess), [Docker Compose](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3ADocker),
and [Skills System](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3ASkills).

## Main Capabilities

- **Browser pages** for links, notes, forms, and reusable actions.
- **Command line tools** for opening files, navigating to project paths, querying
structured data, managing pages, and running repeatable tasks.
- **Collectors and prompt status** for scheduled checks whose latest results can
appear in the browser and shell prompt.
- **Project configuration** for path aliases, command extensions, API settings,
and Docker Compose overlays, with project settings layered over shared settings.
- **Skills and integrations** for reusable commands, pages, and runtime extensions,
including workspace-aware conversations through supported AI command line tools.
- **Cross-platform use** with installers and runtime support for macOS, Linux, and
Windows.

# USER GUIDE

## Installation

Bootstrap a blank Alpine, Debian, Ubuntu, Fedora, or macOS machine with the
streamed installer. The streamed form is the primary route; running
`./install.sh` from a checkout or an extracted tarball also works, and the
installer then uses that checkout by default. The streamed form needs `curl` already
present; where it is not, install it first with the system package manager
(on Alpine, `apk add curl` as root, or `sudo apk add curl` where `sudo` is
already available):

    curl https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.sh | sh

Bootstrap a blank Windows PowerShell host with the streamed installer, the
primary route, or by running the script from a checkout:

    irm https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.ps1 | iex
    powershell -ExecutionPolicy Bypass -File .\install.ps1

The two Windows forms do not install different code by default. Unless
`DD_INSTALL_CPAN_TARGET` names another target, `install.ps1` clones the
current GitHub `master` head into a temporary checkout and installs that,
streamed or run from a checkout alike: running it from a checkout does not
install that checkout. To install a particular tree on Windows, set
`DD_INSTALL_CPAN_TARGET` to it first. That is the opposite of
`install.sh`, which installs the checkout it is run from by default.

`install.sh` and `install.ps1` are bootstrap helpers whose primary route is
the streamed form above. They ship in the source tree and release tarball.
CPAN and `cpanm` do not install them as global commands.

When the Unix-like installer is streamed through `sh` without a checkout,
such as `curl ... | sh`, it uses embedded package manifests, with one
exception: the installer looks beside itself first, and streamed through
`sh` that is the working directory, so a `aptfile`, `apkfile`,
`dnfile` or `brewfile` standing there is used instead of the embedded
manifest for that host, whatever it lists and whatever it omits. Stream
the installer from a directory carrying none of those files unless that
manifest is the one meant. Unless
`DD_INSTALL_CPAN_TARGET` names another target, clones the current GitHub
`master` head at install time into a temporary checkout before installing.
That clone is not pinned to the copy of the installer that was streamed, so
it is not guaranteed to be the same source snapshot; it does avoid relying
on an older published release. Run from a checkout or extracted tarball,
`install.sh` instead installs that checkout by default.

On Unix-like systems, the installer uses the package manifest for the host
(Debian-family, Alpine, Fedora, or macOS) to install system prerequisites. It
then prepares a user-local Perl environment, installs Developer Dashboard,
configures shell integration, and runs `d2 init`.

The installer displays progress and may ask for the operating-system password
when a system package manager requires elevated access. It prepares the
runtime and shell configuration for future sessions; a terminal-backed
installation also activates the new shell setup when possible.

Security and release validation use a hardened Perl baseline: `5.44`. The
Unix bootstrap accepts an existing host Perl from `5.40.5`
(`5.040005` in `install.sh`), a bootstrap minimum stricter than the
distribution's own `5.40.0` floor. The isolated perlbrew fallback is
Linux only: on Alpine, Debian, Ubuntu, or Fedora, a host Perl below that
minimum makes it install `perlbrew --notest install perl-5.44.0`. On macOS
there is no such fallback; a Perl below `5.40.5` stops the installer with
an error naming the required minimum, so install a newer Perl first.
The dependency set also pins `HTTP::Tiny` to `0.096` so the transitive
minimum inherited through Plack cannot resolve to versions with known TLS,
request-validation, or cross-origin redirect credential vulnerabilities. It
requires `YAML` `1.30` or newer because lower releases are affected by
CPANSA-YAML-2017-20285.

The Unix-like installer prepares its user-local Perl dependencies before
installing the checkout and initialising the runtime.

On Windows, `install.ps1` installs Git, Strawberry Perl, and Node.js when
needed, then installs the dashboard and initialises its runtime. It configures
the current user's PowerShell profile to load the generated environment and
shell bootstrap files. Use `d2 shell ps` to refresh those generated
PowerShell files later.

Future PowerShell sessions do not rely on installer-only helper functions
while loading the generated profile block.

The generated bash, zsh, POSIX sh, and PowerShell bootstraps share the same
tmux prompt behaviour. In a `d2 workspace` session with
`DEVELOPER_DASHBOARD_TMUX_STATUS=1`, indicators appear on the first row of the
two-line bottom status block. The second row keeps tmux's session and window
list.

The inline
prompt suppresses indicator fragments with `d2 ps1 --no-indicators`.

Ordinary tmux sessions keep the normal inline prompt. Developer Dashboard
does not edit the user's tmux config file to provide that behaviour, and it
uses session-local tmux options
instead of changing the whole tmux server. Those dashboard-managed tmux
sessions also refresh the status block at a 15-second cadence instead of a
hot 2-second loop.

When helper staging reruns during upgrades, the managed home runtime also
removes dashboard-owned older flat helper files from
`~/.developer-dashboard/cli/` so the public command and shell bootstrap
always converge on the current `~/.developer-dashboard/cli/dd/` helper
generation instead of silently reusing stale wrappers from older releases.

The Windows bootstrap does not try to self-install `App::cpanminus` while the downloaded
`cpanm` bootstrap script is still running, which avoids the Windows file
replacement failure that can break streamed `irm .../install.ps1 | iex`
installs.

The shipped distribution metadata also keeps `Plack::Test` and
`Test::Pod` out of the end-user install prerequisite path so blank Windows
hosts do not have to pull the `Test::SharedFork` dependency chain during the
bootstrap. The Windows bootstrap target stays literal: when
`DD_INSTALL_CPAN_TARGET` is set, `install.ps1` passes that exact value
through to `cpanm --notest` instead of trying to reinterpret it.

When that
override is unset, including in the streamed `irm .../install.ps1 | iex`
path, `install.ps1` clones the current GitHub `master` head at install
time into a temporary local tree and installs that clone instead of an older
CPAN release. That clone is not pinned to the copy of the installer that
ran, so it is not guaranteed to be the same snapshot that shipped the
installer; to install a particular checkout or tarball, name it in
`DD_INSTALL_CPAN_TARGET`.

The Windows smoke gate also checks that a new profile-loaded PowerShell
session can resolve `d2`, print `d2 version`, run
`d2 logs`, run `d2 restart`, and install at least one real
skill after that streamed bootstrap completes.

The generated PowerShell shell
bootstrap now forces UTF-8 console input and output encoding before it returns
the multi-line prompt from `d2 ps1`, so the prompt keeps the trailing
command marker on the next line and preserves indicator plus branch glyphs
such as heartbeat status and the trailing `🌿branch` fragment in normal
Windows terminals.

Useful bootstrap examples:

    ./install.sh
    SHELL=/bin/zsh ./install.sh
    DD_INSTALL_CPAN_TARGET=./Developer-Dashboard-X.XX.tar.gz ./install.sh
    curl https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.sh | sh
    powershell -ExecutionPolicy Bypass -File .\install.ps1
    $env:DD_INSTALL_CPAN_TARGET = '.\Developer-Dashboard-X.XX.tar.gz'; irm https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.ps1 | iex

Install from CPAN with:

    cpanm --no-wget --notest Developer::Dashboard

The CLI renders its usage and help output through `Pod::Usage` and
`Pod::Text`. The distribution requires `Pod::Text` 6.1.1 or later because
older `podlators` releases are vulnerable to CPU and memory exhaustion when
formatting deeply nested POD (CVE-2026-82560). The minimum is declared in
`cpanfile`, `Makefile.PL`, and `dist.ini`, and regression tests keep the
three dependency sources aligned.

The cross-platform test workflow also declares `Test::Harness` 3.48 as a
test-only prerequisite. Its `TAP::Harness::Env` module is needed by nested
Windows test runs and is not guaranteed to be present in Strawberry Perl, so
the Windows job installs and verifies it in the local test environment. This
does not add `Test::Harness` to end-user runtime installation. The workflow
uses separate full-suite steps: Unix-like runners retain `prove` in Bash,
while Windows uses PowerShell and invokes `App::Prove` through the
workflow-selected Perl. This avoids Git Bash selecting or rewriting paths for
a different Perl installation. `Makefile.PL` always declares
`Test::Harness` for test runs and declares `Devel::Cover` only outside
Windows, so an ordinary Windows configure does not require coverage tools;
the comments beside that declaration and its `cpanfile` twin say Windows
CI installs `Devel::Cover` explicitly and fails if coverage
instrumentation is unavailable. `dist.ini` lists it with no platform
condition. The Maintainer guide reads the sources separately.

Or install from a checkout with:

    perl Makefile.PL
    make
    make test
    make install

`Makefile.PL` uses a project-local `.perl5` library when it contains
installed modules. Otherwise it checks the user's `perl5` library under
`HOME` on Unix or `USERPROFILE` on Windows. If neither home variable is set,
it safely uses only the project-local candidate and emits no
undefined-variable warning.

## First Run

Initialise the runtime:

    d2 init

Inspect resolved paths:

    d2 paths
    d2 paths -o json
    d2 path resolve bookmarks_root
    d2 path add foobar /tmp/foobar
    d2 path add foobar /tmp/foobar -o json
    d2 path add .
    d2 path add scratch /tmp/scratch --create
    d2 path add scratch /tmp/scratch --create 0777
    d2 path del foobar
    d2 path rm foobar
    d2 files
    d2 files -o json
    d2 file add notes ~/notes.txt
    d2 file add notes ~/notes.txt -o json
    d2 file add scratch /tmp/scratch/notes.txt --create
    d2 file resolve notes
    d2 file del notes
    d2 which jq
    d2 which layered-tool
    d2 which nest.level1.level2.here
    d2 which --edit jq

Custom path aliases are stored in the effective d2 config root so shell
helpers such as `cdr foobar` and `which_dir foobar` keep working across
sessions. Installed skills can also provide `lib/Folder.pm` with path methods:
`cdr demo.workspace` checks the effective skill `config/config.json` alias
first, then loads `Folder.pm` and calls `Folder->workspace` only when no
configured alias exists.

If the module implements `Folder->__list__`, its
list-context alias names are merged into `d2 paths`, `d2 path
list`, `cdr` completion, and `d2 demo.` shell completion.

Typing a skill name
followed by a dot offers that skill's config aliases and listed module aliases;
only the named skill's module is loaded for this completion. That runtime merge
is read-only; `d2 path add` continues to write to config, and a config alias overrides a collision
with a module method. When a project-local `./.developer-dashboard` tree exists, alias
writes go there first; otherwise they go to the home runtime.

Under
`DD-OOP-LAYERS`, that write stays local to the deepest participating layer:
adding one child-layer alias does not copy inherited parent `config.json`
domains into the child file.

The child layer keeps only its own new delta and
still inherits the rest from home and parent layers at read time. When an
alias points inside the current home directory, the stored config uses
`$HOME/...` instead of a hard-coded absolute home path so a shared fallback
runtime remains portable across different developer accounts. Re-adding an
existing alias updates it without error, and deleting a missing alias is also
safe.

For `d2 paths`, the global alias view and skill-qualified aliases
share one installed-skill configuration inventory. Each participating skill's
layered `config/config.json` data is read once for that operation, preserving
home-to-project precedence while avoiding a second filesystem scan.

The machine-readable `d2 paths -o json` route does not load terminal
table-rendering helpers. Human-readable output still loads those helpers on
demand, so `d2 paths` and `d2 path list` retain their table
format without paying that import cost when only JSON is requested.

Runtime-layer ownership checks also canonicalise a candidate only once when
testing it against multiple layers. Each root remains freshly canonicalised
and compared at a path-component boundary, preserving symlink-aware security
checks while avoiding repeated candidate resolution.

The aggregate `d2 paths` inventory shares its runtime-layer candidate
list only for the duration of that one inventory call. This avoids repeating
the same ancestor scan across its permission checks without retaining a stale
layer list for later operations; a subsequent lookup discovers newly created
or removed runtime layers.

`PathRegistry::runtime_layers` follows the same freshness rule for a retained
registry object: unscoped calls refresh filesystem discovery, while the path
CLI shares a result only within one command. This keeps repeated reads within
one operation bounded while later operations discover newly created or removed
runtime layers.

When resolving path aliases, one grouped inventory is used and only each
skill's layered `path_aliases` domain is recursively merged. Unrelated config
fields and underscored skill namespaces do not affect the alias result, so
they are omitted without changing skill alias precedence or output.

Developer Dashboard now uses one CLI output contract for operator-facing
built-ins. By default, inventory and mutation commands print a human-readable
summary table. When a script or LLM needs the full raw payload, pass
`-o json`. Shell-plumbing commands that need one stable direct value such as
`d2 path resolve`, `d2 path project-root`, `cdr`, and
`which_dir` keep their direct output contracts instead of forcing a summary
table.

`cdr` now follows a two-stage path flow instead of only jumping to one alias
or one top-level project name. If the first argument resolves as a saved alias
and there are no later arguments, `cdr alias` still goes straight there.

If
the first argument resolves as a saved alias and more arguments remain,
`cdr` enters the alias root, then searches every directory under that root
with AND-matched regex keywords taken from the remaining arguments. One match
means `cd` into that directory; multiple matches mean print the full list and
stay at the alias root.

If the first argument is not a saved alias, `cdr`
treats every argument as an AND-matched regex search beneath the current
directory. One match means `cd` there; multiple matches mean print the list
and leave the current directory unchanged.

`which_dir` follows the same
selection logic but only prints the chosen target or match list instead of
changing directory. Unreadable subdirectories are skipped explicitly during
that search so one protected tree does not abort the whole lookup.

For `cdr` completion, the first argument lists aliases and direct child
directories only. Each following argument narrows one directory level and
lists that level's direct children; completion never recursively walks
unrelated descendants. An unregistered first argument remains a search term
just like later arguments, narrowing both directory lookup and completion.
This keeps TAB responsive in repositories with large dependency folders.

Both `cdr` and `which_dir` therefore use regex narrowing arguments, not
quoted substring tokens.

Examples:

    cdr foobar
    cdr foobar alpha foo bar
    cdr foobar 'alpha-foo$'
    cdr alpha red
    which_dir foobar alpha

Use `Developer::Dashboard::Folder` for runtime path helpers. It resolves the
same runtime, bookmark, config, and configured alias names exposed by
`d2 paths`, and therefore backs the same folder-oriented flow that
`cdr` and `which_dir` use, including names such as `docker`, without relying on
unscoped CPAN-global module names.

`d2 path add .` saves the current working directory under its basename.
`d2 path add <name> .` uses the current working directory as the
target for an explicit alias. `d2 path del .` and `d2 path rm .`
remove the alias that points at the current working directory instead of
treating `.` as a literal error token.

`d2 path add <name> <path> -c|--create[=MODE]` (DD-1005)
marks the alias as lazily creatable: the first time `cdr`, a workspace
route, or any direct Perl caller resolves it and the target directory does
not yet exist, it is created (with parents) before being returned - chmod'd
to the given octal mode (bare, `--create 0777`, `--create=0777`, or
`-c 0777` all work) when one is provided, or left at the implicit
umask-governed default otherwise.

An alias saved without `-c`/`--create`
behaves exactly as before this feature existed.

`d2 file add`
accepts the identical flag, but since a file alias points at a file rather
than a directory, "lazy create" there means only the file's PARENT
directory chain is created - the file itself is left absent for the
caller to write.

Use `Developer::Dashboard::File` for runtime file helpers. It resolves the
same built-in and config-backed file aliases exposed by `d2 files` and
`d2 file list`, supports direct reads and writes through one public
wrapper, and keeps file alias behaviour parallel with the folder/path contract.

It is the file-side twin of the existing Folder contract in the same way that
`d2 of` and `d2 open-file` are the file-side twins of
`cdr` and `which_dir`.

If you need the whole `d2 paths` payload in Perl, call
`Developer::Dashboard::Folder->all` or
`Developer::Dashboard::PathRegistry->all_paths` instead of rebuilding the
hash by hand. If you need a fresh path registry object from that public Folder
inventory, call `Developer::Dashboard::PathRegistry->new_from_all_folders`.

Runtime-layer ancestry stops at the configured home or project boundary. Exact
path spellings stop without canonicalisation; symlink-equivalent boundaries
resolve their canonical identity once per walk.

During one `all_paths` inventory or path CLI operation, ancestor runtime
layers are discovered once and reused by path resolution and permission checks;
the result is discarded at the operation boundary so later operations see
runtime-layer creation and removal. If you need a collector store from the same Folder-derived runtime roots, call
`Developer::Dashboard::Collector->new_from_all_folders`.

If you need the whole `d2 files` payload in Perl, call
`Developer::Dashboard::File->all` or
`Developer::Dashboard::FileRegistry->all_files` instead of rebuilding the
hash by hand.

File aliases follow the same effective-config write rules as path aliases. `d2 file add <name> <path>` writes to the deepest
participating config layer, keeps `$HOME/...` storage portable when the
target lives under the current home directory, updates existing aliases
idempotently, and lets `d2 file resolve <name>`,
`d2 of <name>`, or
`Developer::Dashboard::File->resolve($name)` read that alias back later.

When the alias name is a valid Perl method token,
`Developer::Dashboard::File->$name()` also works directly.

When the alias
is numeric such as `123`, use a scalar method name like
`my $name = 123; Developer::Dashboard::File->$name()` because bare
`->123` is not valid Perl syntax. `d2 files` prints the full
built-in plus configured file inventory as a table by default, while
`d2 file list` prints only the named configured file aliases.

Use
`-o json` with either command when you need the full raw payload.

`d2 of` and `d2 open-file` now treat configured file aliases
as direct file targets before they fall back to Perl-module, Java-class, or
regex search behaviour. If the first token resolves as a saved path alias and
the remaining tokens join into one existing relative file path inside that
aliased directory, `d2 of <path-alias> <relative-file>`
opens that exact file instead of treating the remaining tokens as regex
patterns.

That means flows such as
`d2 file add 123 /tmp/123.txt` followed by `d2 of 123`, or
`d2 path add foobar .` followed by `d2 of foobar 456.txt`, now
resolve the exact configured or scoped file target directly.

The hashed `state_root`, `collectors_root`, `indicators_root`, and
`sessions_root` paths live under the shared temp state tree, not inside the
layered runtime config tree. If a reboot or temp cleanup removes one of those
hashed state roots, the path registry recreates them on a write
resolution; a read-only resolution names them and ensures nothing.

Its `runtime.json` metadata is rewritten
only when missing, stale, or not owner-only; an unchanged owner-owned regular
file is left untouched, and a metadata symlink is refused.

For each path-registry instance, the account name used in the state-root path
is reused while the relevant environment values stay unchanged; changes to
those values are detected and resolved again.

Use `d2 which <target>` to inspect the file `d2` resolves before you run it, the built-in caveat below standing. The command prints one
`COMMAND /full/path` line for the resolved file and then one
`HOOK /full/path` line for each participating hook in runtime execution
order. For a custom or skill command that file runs; for a
canonical built-in `which` names the staged helper path judged no
further, so beside an unmarked or non-regular name or an unstageable
home, where dispatch runs shipped code or dies loud, it is not proof
that file runs.

That works for built-in helpers such as `jq`, layered custom commands
such as `layered-tool`, single-level skill commands such as
`example-skill.somecmd`, and multi-level nested skill commands such as
`nest.level1.level2.here`.

If you add `--edit`, `d2 which` skips the
inspection output and re-enters `d2 open-file` with the resolved
command file path so the normal editor-selection behaviour is reused.

Render shell bootstrap for bash, zsh, POSIX sh, or PowerShell:

    d2 shell bash
    d2 shell zsh
    d2 shell sh
    d2 shell ps

The generated zsh bootstrap now loads `compinit` before any `compdef`
registration, so a fresh macOS zsh shell can evaluate it without raising
`command not found: compdef`.

Audit runtime permissions:

    d2 doctor
    d2 doctor --fix

The doctor command also checks staged helper drift under
`~/.developer-dashboard/cli/dd/` and repairs dashboard-managed helper content
with `--fix` when the installed helper assets are current; a non-empty unmarked
file at a helper name is reported stale and a fifo or directory missing,
each preserved unfixed, clearing the name yours, while an empty
unmarked file and a dangling or looped name are restaged over. Where
no shipped asset stands for a helper, the doctor dies whole naming
it - no report for that helper or any later one, and root repairs
`--fix` already applied stand applied and unreported. On Debian-family
bash hosts it also repairs dashboard-managed shell bootstrap lines that were
previously appended after the non-interactive `return` guard in
`~/.bashrc`.

Resolve or open files from the CLI:

    d2 of --print My::Module
    d2 open-file --print com.example.App
    d2 open-file --print javax.jws.WebService
    d2 of --print notes
    d2 of --print . 'Ok\.js$'
    d2 of --print foobar 456.txt
    d2 open-file --print path/to/file.txt
    d2 open-file --print bookmarks index

Query structured files from the CLI:

    printf '{"alpha":{"beta":2}}' | d2 jq alpha.beta
    printf 'alpha:\n  beta: 3\n' | d2 yq alpha.beta
    printf '[alpha]\nbeta = 4\n' | d2 tomq alpha.beta
    printf 'alpha.beta=5\n' | d2 propq alpha.beta
    d2 jq file.json '$d'

Start the local app:

    d2 serve

Open the root path with no bookmark path to get the free-form bookmark editor directly. The browser now splits bookmark sections into separate editor blocks instead of making you manage one long source textarea by hand, but it still saves the same on-disk bookmark file format behind the scenes.

If you start the web service with `d2 serve --no-editor` or `d2 serve --no-endit`, the browser stays read-only instead and direct editor/source routes are blocked.

If you start it with `d2 serve --no-indicators` or `d2 serve --no-indicator`, the right-top browser chrome is cleared while normal page rendering still works.

Stop the local app and collector loops:

    d2 stop

Interactive terminal runs now print a task board on `stderr` first, then
mark each stop step as it finishes so the command does not appear hung while
the runtime waits for managed shutdown.

Restart the local app and configured collector loops:

    d2 restart

Interactive restarts print a task board on `stderr`. The active step is
highlighted, and completed or failed steps receive a status marker. The final
JSON result remains on `stdout`.

Stop and restart use numeric POSIX signals. This supports minimal Alpine and
iSH Perl builds that do not accept signal names such as `TERM`.

Create a helper login user:

    d2 auth add-user <username> <password>

Remove a helper login user:

    d2 auth remove-user helper

List the standing helper sessions, or revoke them with the password unchanged:

    d2 auth list-sessions
    d2 auth revoke-sessions <username>
    d2 auth revoke-sessions --all

Helper sessions show a Logout link in the page chrome. Logging out ends only
the session presented and keeps the account; rotation, removal, username reuse and a successful explicit revoke cut issued sessions on their next request, a
a live WebSocket connection the session gate admitted included - loopback-exempt and never-gated connections are not swept, and the refusal envelope is best effort where the socket can carry it. Account output carries username and role
only, no salt, hash or session epoch ever printed. Auth output carries a
session id only as its first 8 characters; the housekeeper names a
non-regular or dangling session name whole only where no deeper copy
stands or cannot be judged, so no live id is printed. An unknown user, an extra argument and a
listing that would be incomplete are all loud non-zero errors. A
layer or copy storage cannot judge is loud on the auth and session roads, with `--all` the one auth exception: --all alone is best effort, discovery included: a faulty config overlay is excluded, never followed, and named in the loud non-zero failure while the healthy base accounts are still cut, and an unjudgeable `.git` outside the home ends the tolerant climb - no project, the home layer alone, never an outer project, the dropped accounts unnamed: reachable copies are then attempted, an untakeable home-end account lock a collected loud failure beside which each reachable copy is attempted under its own layer lock, a skipped copy named, never a false cut, nothing in the failures certified cut, accounts behind an unjudgeable layer uncut until storage recovers and it runs again; a named revoke, login and the session check stay strict, and no revoke is ever certified over a copy storage could not judge. One .accounts.lock at the home-end visible root normally serialises add, rotation, removal, named revoke and the login writes in the same chain, readers never taking it, so a mid-rotation check can see the effective copy new and a deeper one old transiently; where that lock open is refused, or the home auth directory never stood and cannot be made - a read-only home - and every copy can be judged with none standing in the refused layer, add, rotation and removal degrade to each standing layer's own lock held together, a layered or unjudgeable account still failing loud whole and a named revoke and the login writes strict as always, degraded writers serialised against each other and the bulk fallback but not against a holder of the home lock itself; chains whose last root differs are not serialised, and the bulk per-copy fallback is not serialised against a standing home lock elsewhere. while an unrelated command such as `d2 encode`
still answers. Revocation, password rotation and removal act over every copy in the
visible chain only - the layers this process discovered; another chain,
under a different home, layer set or installation this process cannot
see, keeps its old password and its old sessions standing until the
command is run in that chain itself. And
`d2 auth revoke` is accepted at the command seat alone, no help action or completion candidate. Helper page views also show the
helper username in the top-right chrome instead of the local system account.
Exact-loopback admin requests do not show a Logout link.

# SECURITY

Security-sensitive changes require the OWASP ASVS 5.0 review and a cross-check against the OWASP Top 10, alongside repository security checks.

# SEE ALSO

The deep topics live in their own guides:

- [Developer::Dashboard::Guide::Pages](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3APages) - creating and working with saved pages
- [Developer::Dashboard::Guide::Collectors](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3ACollectors) - working with collectors
- [Developer::Dashboard::Guide::WebSocket](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3AWebSocket) - live streams over WebSocket
- [Developer::Dashboard::Guide::Docker](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3ADocker) - Docker Compose workflows
- [Developer::Dashboard::Guide::Prompt](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3APrompt) - prompt integration
- [Developer::Dashboard::Guide::Access](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3AAccess) - browser access model and API keys
- [Developer::Dashboard::Guide::Runtime](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3ARuntime) - runtime lifecycle and state updates
- [Developer::Dashboard::Guide::Skills](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3ASkills) - the skills system
- [Developer::Dashboard::Guide::Features](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3AFeatures) - feature reference
- [Developer::Dashboard::Guide::EnvFiles](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3AEnvFiles) - layered environment files and variables
- [Developer::Dashboard::Guide::Namespacing](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3ANamespacing) - module namespacing and built-in command help
- [Developer::Dashboard::Guide::FAQ](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3AFAQ) - frequently asked questions
- [Developer::Dashboard::Guide::Embedding](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3AEmbedding) - embedding in Perl code
- [Developer::Dashboard::Guide::Maintainer](https://metacpan.org/pod/Developer%3A%3ADashboard%3A%3AGuide%3A%3AMaintainer) - maintainer guide

# AUTHOR

Developer Dashboard Contributors

# LICENCE

This library is free software; you can redistribute it and/or modify it under
the terms of the MIT licence. The repository root `LICENSE` file carries the
canonical MIT text used for repository metadata, GitHub licence detection, and
distribution packaging.

Like most widely used open-source licences, those licence texts include strong
disclaimers. In practical terms the software is provided `"as is"`, no
warranty is given, and the authors are not accepting liability for damages
caused by somebody using the free software wrongly or suffering a problem on
their own side. That licence disclaimer is the main baseline protection for
normal open-source distribution, although it is not unlimited and local law
can still matter.
