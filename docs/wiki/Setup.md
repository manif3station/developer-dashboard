<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
# Setup

Setup in depth, in the order it actually happens. Each step says what it
configures, what it leaves for later, and where the full account stands.
Steps 1 and 2 are the whole of a working dashboard; everything after them
is configuration you add when you need it, in an order where each step can
rely on the ones before it.

| Step | Configures | Page |
| --- | --- | --- |
| 1. Installation | System prerequisites, Perl, the `d2` command, shell integration | [Installation](Installation) |
| 2. First run | The runtime, built-in provider pages, path and file aliases, the web service | [First-Run](First-Run) |
| 3. Env files | Variables every later command, collector and skill sees | [EnvFiles](EnvFiles) |
| 4. Namespacing and layers | Which runtime directories participate, hooks, your own commands | [Namespacing](Namespacing) |
| 5. Access | Helper logins, API keys, HTTPS, who may reach what | [Access](Access) |
| 6. Runtime | Serve modes, workers, logs, updates, optional Perl modules | [Runtime](Runtime) |
| 7. Prompt | The shell bootstrap and what the prompt draws | [Prompt](Prompt) |
| 8. Collectors | Scheduled checks, indicators, the macOS menu item | [Collectors](Collectors) |
| 9. Skills | Isolated packages: commands, pages, collectors, Docker | [Skills](Skills) |
| 10. Docker | Compose services, overlays and markers | [Docker](Docker) |

## 1. Installation

What it configures: the machine, before the dashboard has any state of its
own.

- The streamed installer is the primary route on Alpine, Debian, Ubuntu,
  Fedora and macOS, and needs `curl` already present. Running
  `./install.sh` from a checkout or an extracted tarball installs that
  checkout by default. Windows is different: `install.ps1`, streamed or
  run from a checkout, clones the current GitHub `master` head by
  default and installs that, not the checkout it was run from, unless
  `DD_INSTALL_CPAN_TARGET` names the checkout or another target. It
  installs Git and Node.js where missing, and Strawberry Perl only where
  no `perl.exe` or `perl` is found on `PATH` - `Get-Command` is the whole lookup, so a `perl.bat` or `perl.cmd` on `PATH` is accepted too, and a
  Perl standing off `PATH` counts as absent: a Perl on `PATH` of any version is accepted
  unchecked, and a Node without `npm` or without `npx` - either missing - is a thrown error, not a
  repair.
- On Unix-like systems the installer uses the host's package manifest for
  system prerequisites, prepares a user-local Perl environment, installs
  Developer Dashboard, configures shell integration and runs `d2 init`.
  It may ask for the operating-system password where the package manager
  needs elevated access.
- Streamed without a checkout, it clones the current GitHub `master` head
  at install time unless `DD_INSTALL_CPAN_TARGET` names another target,
  and that clone is not pinned to the copy of the installer that ran. A
  manifest file standing in the working directory - `aptfile`, `apkfile`,
  `dnfile` or `brewfile` - is used instead of the embedded one, so stream
  it from a directory carrying none of those unless that manifest is the
  one meant.
- Perl: the distribution floor is 5.40.0, a floor and never a pin, and
  the Unix bootstrap accepts a host Perl from 5.40.5. Linux below that
  gets an isolated perlbrew Perl. On macOS the Homebrew packages, `perl`
  among them, are installed first and that Perl is preferred, so the
  minimum only stops the run where the Homebrew Perl is still below it or
  a custom manifest left `perl` out; there is no perlbrew fallback there.
  Interpreter threads are a prerequisite the version does not imply: the
  WebSocket companion runs on the native engine, and a Perl built without
  them serves pages with no live streams and a warning naming the
  companion. The Linux perlbrew fallback is built with no threads flag,
  so check `perl -V:useithreads` rather than assuming.
- Other routes: `cpanm --no-wget --notest Developer::Dashboard`, or from
  a checkout the dependency step first, because `Makefile.PL` needs
  `File::ShareDir::Install` before it can configure and the test suite
  needs more than `TEST_REQUIRES` names (`DBI`, `DBD::SQLite`,
  `TAP::Harness::Env` and `CPAN::Audit` stand in the `cpanfile` test
  phase, and a test uses `DBI` unconditionally):
  `cpanm --installdeps --with-configure .` - `File::ShareDir::Install`
  stands in the configure phase alone, cpanm already includes the test
  phase for a root `--installdeps`, and it has no `--with-test` option -
  then `perl Makefile.PL`, `make`,
  `make test`, `make install`. Without that first step the checkout route
  does not configure, let alone pass.
  CPAN does not install the bootstrap helpers as global commands, and a
  CPAN install configures no shell integration - step 7 is yours to do.
- Windows: the current user's PowerShell profile is configured to load the
  generated environment and shell bootstrap files; `d2 shell ps` refreshes
  them later.

Prerequisites, per platform. The streamed and CPAN routes need network
access to the package sources, CPAN and, for the default streamed target,
GitHub. `install.sh` is never an offline route, whatever the target: every
run bootstraps its user-local library with `cpanm --notest
--local-lib-contained` for `local::lib`, `App::cpanminus` and
`File::ShareDir::Install` before the distribution is touched, and no flag
skips that step, so `DD_INSTALL_CPAN_TARGET` naming a local tree spares the
GitHub clone and the CPAN distribution, not CPAN itself. An earlier version
of this page promised that route needed no CPAN; it does. A checkout
`make install` whose dependencies already stand is the route that can run
with no network. A system package step with anything missing still needs its
own sources either way. Every route needs
a C compiler able to build the XS bundle: the prompt and GoRoutine have no
Perl fallback, so an install that cannot compile is broken, not degraded.
Two more things no manifest names outright. `IO::Socket::SSL` is loaded by
the web server unconditionally, at compile time, so a Perl without it serves
nothing at all - plain HTTP fails exactly as HTTPS does - and no prerequisite
list declares it: it arrives transitively today, which is a packaging gap,
not a promise. The `openssl` binary is needed only for HTTPS, to generate,
inspect and verify the self-signed certificate, and it is called by bare
name, so whatever `PATH` provides is what runs. No manifest names the command
package - the Linux ones carry the libraries and headers, which may or may
not drag the command in behind them - and macOS is its own case: Homebrew
`openssl@3` does carry a binary, but it is keg-only and the installer points
only the compiler, linker and pkg-config at it, never `PATH`, so the command
that runs is ordinarily the system `openssl`, not the Homebrew one. Check
`openssl version` before blaming a certificate.
The distribution floor is Perl 5.40.0; the Unix bootstrap accepts an
existing host Perl only from 5.40.5.

| Platform | Must already stand | The installer installs, where missing |
| --- | --- | --- |
| Debian, Ubuntu | `curl` for the streamed form; `sudo` where you are not root, because the package step needs elevated access | The apt manifest: `build-essential`, `ca-certificates`, `cpanminus`, `curl`, `git`, `libcrypt-dev`, `libexpat1-dev`, `libssl-dev`, `npm`, `nodejs`, `perl`, `perlbrew`, `pkg-config`, `tmux`, `zlib1g-dev`. A host Perl below 5.40.5 gets an isolated perlbrew Perl under `~/perl5/perlbrew` |
| Alpine | `curl` (`apk add curl` first where absent); root or `sudo` | The apk manifest: `alpine-sdk`, `ca-certificates`, `curl`, `expat-dev`, `git`, `nodejs`, `npm`, `openssl-dev`, `perl`, `perl-app-cpanminus`, `perl-dev`, `pkgconf`, `tmux`, `zlib-dev`; the same perlbrew fallback |
| Fedora | `curl`; root or `sudo` | The dnf manifest: `ca-certificates`, `curl`, `expat-devel`, `gcc`, `gcc-c++`, `git`, `make`, `nodejs`, `openssl-devel`, `perl`, `perl-App-cpanminus`, `perl-devel`, `pkgconf-pkg-config`, `tmux`, `zlib-devel`; the same perlbrew fallback |
| macOS | `curl`, and the Xcode Command Line Tools: a C and Objective-C compiler is required for the XS bundle and the menu helper, and the brew manifest carries no compiler. No Perl need stand first, because the manifest brings one | Homebrew itself where `brew` is missing, then the brew manifest: `cpanminus`, `curl`, `expat`, `git`, `node`, `openssl@3`, `perl`, `pkgconf`, `tmux`. The Homebrew Perl is preferred; only where it is still below 5.40.5, or a custom manifest omitted it, does the installer stop naming the minimum, and there is no perlbrew fallback |
| Windows | PowerShell; `winget` where Git, Perl or Node.js is missing (the installer stops naming winget where it is absent, and falls back to the official vendor installers only where winget itself is broken); an execution policy that lets the profile run, below. A `perl.exe` or `perl` on `PATH` of any version is accepted with no version check, and one off `PATH` is never found at all, so a Perl below the 5.40.0 floor is yours to notice, and a Node present without `npm` or `npx` throws instead of being completed | Git where missing, Strawberry Perl only where no `perl.exe` or `perl` is found on `PATH` (winget, the primary route, chooses the build itself; only the official vendor MSI fallback makes the installer's own choice, the x64 build on x64 and on ARM64 too, so Perl runs emulated there, an unrecognised 64-bit architecture defaulting to x64, and x86 only for x86 or a 32-bit machine), Node.js LTS where missing, a downloaded `cpanm` under `~/perl5/bin`, a `make.cmd` shim to the first of `gmake`, `mingw32-make` or `make` found on `PATH`, whoever provides it, throwing where none stands, and a portable Node under `~/perl5/nodejs` where the ZIP fallback is used. No tmux |
| CPAN or checkout `make install` | Everything: Perl 5.40.0 or newer, built with interpreter threads if you want streams, a C compiler, the CPAN dependencies including the configure phase, `IO::Socket::SSL`, which the server loads at compile time and no prerequisite list declares, the `openssl` binary on `PATH` for HTTPS, and git, Node.js and tmux for the features that call them. No shell integration is configured | Nothing system-level. `make install` also copies a named list of private helpers into `~/.developer-dashboard/cli/` - that long name literally, created where absent even on a `.d2/`-only machine, the flat generation, and `source` is not in that list. The managed generation under the home layer's `cli/dd/` is staged by the product itself, and that is the only place a helper lookup resolves to: it never falls back to the flat `cli/`. The one ordered pair in the code is narrower - finding shipped helper assets to stage from, where the last candidates are the long name's `cli/dd/` then its `cli/`, hard-coded, so a `.d2/`-only home is not a candidate there at all |

One registry consequence of that long name is worth knowing before a
checkout install. `make install` creates `~/.developer-dashboard/` even on
a machine whose home runtime has only ever been `~/.d2/`, and it does not
carry `~/.d2/ddfile` registrations across. Once the long home exists it is
the home runtime root, so `d2 skills install` reads only
`~/.developer-dashboard/ddfile` and, where only `~/.d2/ddfile` stood,
reports that no root ddfile exists. Preserve the registrations yourself:
copy `~/.d2/ddfile` to `~/.developer-dashboard/ddfile` before running
`d2 skills install` where the long home has no ddfile of its own, and where
both stand, reconcile the two lists by hand rather than overwriting either.

A manifest file standing in the working directory replaces the embedded
one for that host, as above, so the table is the default, not a promise
about a directory carrying its own `aptfile`. Docker and the Compose
plugin are prerequisites only for the Docker features, and nothing here
installs either. The macOS system menu needs no extra package beyond the
compiler above; its helper is Objective-C, built with the distribution
against AppKit and Foundation, so a Mac with no Command Line Tools cannot
build the distribution at all, menu or no menu.

PowerShell execution policy, in full, because it decides whether an
install that reported success does anything in the next session. The
streamed form (`irm ... | iex`) runs in the current session whatever the
policy, and the checkout form is run as
`powershell -ExecutionPolicy Bypass -File .\install.ps1`, which bypasses
the policy for that one process only. The profile block is another
matter: under `Restricted` no profile script runs, and under `AllSigned`
an unsigned profile is refused. So the installer reads the current
user's policy and, unless it already stands at `RemoteSigned`,
`Unrestricted` or `Bypass`, sets the current user to `RemoteSigned` -
a change that outlives the product, as the removal account says. Where
the current session already overrides the policy it keeps the saved
policy and says so. Precedence decides the rest, in this order:
`MachinePolicy` and `UserPolicy` (Group Policy), then `Process`, then
`CurrentUser`, then `LocalMachine` - so the current user's policy
outranks the machine's own, and a `LocalMachine` `Restricted` does not
block a user the installer set to `RemoteSigned`. If
`Get-ExecutionPolicy` still reads `Restricted` or `AllSigned` after the
install, run `Get-ExecutionPolicy -List` and see which scope set it
before assuming the machine is managed: a `Process` policy is this
session's own, yours to change with
`Set-ExecutionPolicy -Scope Process` or simply gone in a new session,
and `CurrentUser` is yours too. Only a `MachinePolicy` or `UserPolicy`
value is Group Policy, and only whoever manages the machine can lift
that; until they do, the prompt and completion integration will not
load. The `d2` command itself still runs where it is on `PATH`.

There is no product uninstall command. The manual removal procedure,
per platform, and exactly what is left behind are in
[Upgrading-and-Diagnostics](Upgrading-and-Diagnostics) in this wiki.

What the Unix installer writes into your shell startup files, in full. It
picks one file from your preferred shell - `~/.bashrc` for bash, `~/.zshrc`
for zsh, otherwise an existing `~/.profile`, `~/.bashrc` or `~/.zshrc` in
that order, or a new `~/.profile` - and adds lines to that file only, each
once, never duplicated on a re-run: the `local::lib` line for `~/perl5`, and
the dashboard bootstrap line, which is `eval "$("<d2>" shell <shell>)"` with
the resolved `d2` path quoted inside it - `~/perl5/bin/d2` on an ordinary
install, and whatever `command -v d2` found where that file is not
executable. Two
more stand only where they apply: a perlbrew install adds its `PERLBREW_HOME`
and `PATH` lines, and macOS with Homebrew `openssl@3` adds `CPPFLAGS`,
`LDFLAGS`, `OPENSSL_PREFIX` and `PKG_CONFIG_PATH` for native builds. For bash
it also adds one marked bridge block to `~/.profile` that sources `~/.bashrc`,
and a line going into `~/.bashrc` is placed before the non-interactive return
guard rather than after it, which is the same placement `d2 doctor --fix`
repairs. Nothing else of yours is edited. On an interactive terminal the
installer then hands you an activated shell - exit once to return to the
previous one - unless that handoff is switched off or post-install commands
were given instead. Windows writes the current user's PowerShell profile to
load the generated environment and bootstrap files, and nothing else.

Full account: [Installation](Installation).

## 2. First run

What it configures: the runtime the browser, prompt and CLI share.

- `d2 init` creates the runtime and reports where it lives. A fresh install
  seeds no starter page files; `system-status` and `project-context`
  are built-in provider pages generated when resolved. Re-running it keeps an existing
  `config/config.json` intact, creates it as `{}` if missing, refreshes
  dashboard-managed helpers under the home layer's `cli/dd/` and
  preserves user-owned pages and commands. Home layer, here and below,
  means `~/.developer-dashboard/` where it exists or nothing does yet,
  and `~/.d2/` where only that name stands; a path written with the long
  name is wrong on a machine carrying only the short one.
- `d2 paths` and `d2 files` show what resolved where, `-o json` for the raw
  payload. The hashed state, collectors, indicators and sessions roots
  live under the shared temp tree and are recreated automatically if a
  reboot or cleanup removes them, so there is nothing to set up there.
- Path aliases (`d2 path add`, including `d2 path add .`) and file aliases
  (`d2 file add`) go by default into `config/config.json` under the
  deepest participating layer, home where no project layer exists. That
  layer may be `.d2/`: where `.d2/` is the deepest layer, the write goes
  to `.d2/config/config.json`, not home. Where both names exist at the
  same depth, `.developer-dashboard/` is the write target. Add
  `-c`/`--create` now for lazy creation on resolve, which differs by
  kind: a path alias creates the target directory, with its parents; a
  file alias creates only the target's parent directories, never the
  file itself, so the file is safe to open for writing but a missing
  file is still missing for reading.
- `d2 doctor` audits runtime permissions and staged helper drift;
  `--fix` repairs managed content. Worth one run here, before anything is
  shared.
- `d2 serve` starts the web interface with the configured collector loops:
  `127.0.0.1:7890` on a fresh runtime, and the saved host, port, workers and
  SSL wherever an earlier serve saved them, because every serve saves the
  settings it ran with. Saved is not the last word, though: each `web` value
  in the project's `.developer-dashboard.json` overrides the saved value for
  that key, so a plain `d2 serve` in that project runs with the project
  values - and then saves back the settings a serve saves: host, port,
  workers, SSL and the editor and indicator switches. It does not save
  every project `web` value; `websocket_port`, for one, is not in the save,
  so a later run outside the project uses the previous saved port, not the
  project one. Mind the save-back with a wide bind: a project setting
  `web.host` to `0.0.0.0` makes a plain `d2 serve` there listen on all
  interfaces, even after an earlier serve saved `127.0.0.1`, and the wide
  host is what gets saved. One limit on the override itself: a project is
  found by walking up for a `.git` directory, so a worktree or submodule,
  whose `.git` is a file, does not supply its own
  `.developer-dashboard.json` - the walk continues upward, and an enclosing
  checkout supplies the configuration where one stands, otherwise the saved
  settings stand alone. A loopback `web.host` in a worktree therefore does
  not narrow a saved wide host.
  With no saved `index`, `/` opens the
  free-form bookmark editor; save an `index` and it becomes the default
  entrypoint. Pages themselves are [Pages](Pages).

The page format, with worked commands, is in [Formats](Formats); the
built-in provider pages are named above and in [Pages](Pages).

Full account: [First-Run](First-Run), [Manual](Manual).

## 3. Env files

What it configures: the variables in force before hooks, custom commands
or built-in helpers execute. Do this before collectors and skills, because
both read what is set here.

- Plain `.env` holds explicit `KEY=VALUE` lines, with comments, `~`,
  `$NAME`, `${NAME:-default}` and a static Perl function form; `.env.pl`
  is run directly and may set `%ENV` programmatically. Malformed lines,
  keys and unterminated block comments fail explicitly.
- One interleaved pass loads parent to child: each directory's plain files,
  then the runtime roots under it, `.env` before `.env.pl`. Deeper files
  win. A value exported by the invoking shell beats every file.
- The customisation variables belong here too:
  `DEVELOPER_DASHBOARD_BOOKMARKS`, `DEVELOPER_DASHBOARD_CONFIGS`,
  `DEVELOPER_DASHBOARD_CHECKERS` and
  `DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS`, off by default.
- `Developer::Dashboard::EnvAudit` answers where a dashboard-loaded key
  came from when a layer surprises you.
- Skill env files are not loaded for ordinary commands; step 9 covers
  their chain, and `# include <skill.path>` pulls another skill's files in
  by name.

The documented variables stand together in
[Environment-Variables](Environment-Variables), beside
[Configuration-Reference](Configuration-Reference) and
[File-Layout](File-Layout) in this wiki.

Full account: [EnvFiles](EnvFiles).

## 4. Namespacing and layers

What it configures: which directories are your dashboard, and what runs
around every command.

- Creating a `./.developer-dashboard/` in a project is the whole act: from
  home down to the current directory every existing `.developer-dashboard/`
  and `.d2/` participates, the deepest takes writes, and pages, nav,
  config, collectors, indicators, auth state, Docker folders, skills and
  hooks inherit across the chain. A child keeps only its own delta.
  A layer name storage cannot judge is skipped by ordinary discovery,
  never absent, and loud on the auth and session roads, strict everywhere except `revoke-sessions --all`, which attempts the reachable roots beside the failure in words - fix the name
  rather than reading its silence as absence.
- Hooks: `hooks/` in a layer is the main gate, run before any command is
  resolved, deepest first, and its `[[STOP]]` refuses the invocation.
  `cli/<command>.d/` hooks run sorted, home to deepest, with `RESULT` and
  `LAST_RESULT`; their `[[STOP]]` ends the chain and still runs the
  command.
- Your own commands are executable files in a layer's `cli/`, plain or with
  a Perl, Python, JavaScript, Go, Java, shell or PowerShell extension.
  Project-specific behaviour belongs here, in configuration and in saved
  pages; the core stays generic.
- `config/routes.json` publishes canonical custom paths for pages, Ajax
  and assets. Set it up once pages exist to point at.
- Modules you write against stay under `Developer::Dashboard::`; the
  helpers named for embedding are File, Folder, DataHelper, Zipper and
  Runtime::Result.

Creating a project layer is creating the directory: `mkdir
.developer-dashboard` in the project, or `.d2` where you prefer the short
name, and from that moment it participates. There is no scaffolding command
and nothing needs to be in it - `config/`, `cli/`, `dashboards/` and the rest
appear as writes need them, and a child keeps only its own delta. `d2 init`
is not how a layer is made and does the same thing wherever you run it: it
migrates older JSON pages, ensures the writable `config/config.json` exists
as `{}` where missing, stages the dashboard-managed helpers, and reports the
config file, the runtime root it resolved and the saved pages. Run inside a
project that already has a layer, that runtime root is the deepest layer, so
the config it ensures is that layer's; run where no project layer exists, it
is home, and no project layer appears behind your back.

Full account: [Namespacing](Namespacing), [CLI-Reference](CLI-Reference).

## 5. Access

What it configures: who reaches the browser and the saved Ajax routes.
Nothing here is needed for one developer on loopback; all of it is needed
before the dashboard is shared, forwarded or bound wider.

- The default bind is `127.0.0.1:7890`, and trust is decided from the
  request origin and host header, not the listen address. One command
  breaks that default, and it is a defect, not a feature to use:
  `d2 serve workers N` on a stopped dashboard starts it on `0.0.0.0:7890`,
  ignoring the saved host and the saved port. `--host` and
  `--port` change only the address and the port of that start; the command
  passes no SSL flag, so the background child reloads saved SSL: HTTPS where saved SSL stands on, plain HTTP otherwise. By
  default that is the dashboard on every interface, from a
  command that reads like a worker setting, while the stream listener
  still binds the saved host. Do not use it to start anything: start with
  `d2 serve`, which reads the saved settings, and use `d2 serve workers N`
  only while the dashboard is already running, where it saves the count
  and starts nothing - the running service keeps its current count until
  a later start. Every
  `d2 serve` also saves the host, port, workers, SSL, editor and
  indicator settings it ran with, so a one-off wide bind is not one-off:
  later restarts keep it until you serve again with the narrow one.
- Loopback with a loopback host is local admin. A custom alias hostname
  counts too when listed under `web.ssl_subject_alt_names` in
  `config/config.json` and still arriving from loopback.
- `d2 auth add-user <username> <password>` creates the first helper login,
  and until one exists outsiders get `401` with no login page at all.
  Passwords are at least 8 characters. `d2 auth remove-user` removes the
  account and cuts its issued sessions on their next request, as rotation
  and username reuse do; `d2 auth revoke-sessions <username>` or `--all`
  cuts sessions with the password unchanged, and `d2 auth list-sessions`
  lists them by an 8-character id prefix only. Logging out ends that one
  session and keeps the account. See session revocation in
  [Access](Access) before sharing a dashboard.
- `d2 serve --ssl` generates the self-signed certificate under the home
  layer's `certs/` (the long or short home name, as above), by running the
  `openssl` binary found on `PATH` - no manifest names the command package,
  and on macOS that is ordinarily the system one, not keg-only Homebrew
  `openssl@3`, above - covering
  localhost, loopback, a concrete
  `--host` and the configured names, and redirects plain HTTP. In SSL mode
  the local-admin shortcut is disabled, so a helper login must exist first.
  Browsers warn until you trust the certificate locally.
- API keys: `d2 api add --key helper-bot --secret ... --route
  /ajax/health` registers a group for exact saved Ajax routes in the
  deepest writable `config/api.json`. The raw secret is stored only as a
  SHA-256 digest, so record it where the caller can read it.
- The stream server follows the same shape: the helper session gates
  every subscription from a non-loopback peer on every bind, collector
  streams on a specific LAN address included, with the loopback-peer
  exemption - the peer decides, never the bind host. See
  [WebSocket](WebSocket).

Rotating a helper password is `d2 auth add-user` again under the same
username, which rewrites every layered copy that stands in place with a
fresh salt, creating no shadow copy where none stood, and revokes its
issued sessions; removing the user cuts them too, lowest-precedence copy
first and stopping at the first refusal, so a failed removal may leave
the governing copy standing untouched, and
`d2 auth revoke-sessions --all` alone is best effort, discovery included: a faulty config overlay is excluded, never followed, and named in the loud non-zero failure while the healthy base accounts are still cut, and an unjudgeable `.git` outside the home ends the tolerant climb - no project, the home layer alone, never an outer project, the dropped accounts unnamed: reachable copies are then attempted, an untakeable home-end account lock a collected loud failure beside which each reachable copy is attempted under its own layer lock, a skipped copy named, never a false cut, nothing in the failures certified cut, accounts behind an unjudgeable layer uncut until storage recovers and it runs again; a named revoke, login and the session check stay strict, and still exits non-zero naming the discovery failure and any account or copy it reached and could not cut, standing users root it could not open, or failed enumeration - accounts in a dropped project layer are not named, because nothing enumerated them. One .accounts.lock at the home-end visible root normally serialises add, rotation, removal, named revoke and the login writes in the same chain, readers never taking it, so a mid-rotation check can see the effective copy new and a deeper one old transiently; where that lock open is refused, or the home auth directory never stood and cannot be made - a read-only home - and every copy can be judged with none standing in the refused layer, add, rotation and removal degrade to each standing layer's own lock held together, a layered or unjudgeable account still failing loud whole and a named revoke and the login writes strict as always, degraded writers serialised against each other and the bulk fallback but not against a holder of the home lock itself; chains whose last root differs are not serialised, and the bulk per-copy fallback is not serialised against a standing home lock elsewhere; only successful rotations fully under the home lock do not interleave, and a partial failure or crash between renames can still split a layered account. Add, removal and login beside an unjudgeable home fail closed whole - accounts behind
an unjudgeable layer stay uncut until storage recovers and it runs again.
Revocation, password rotation and removal act over every copy in the
visible chain only - the layers this process discovered; another chain,
under a different home, layer set or installation this process cannot
see, keeps its old password and its old sessions standing until the
command is run in that chain itself. An unknown
user is an error, never silent success. Putting the dashboard behind another proxy, and trusting the
generated self-signed certificate in an operating system trust store, are not
supported paths the product configures: trust is decided from the request
origin and Host header, so a proxy in front changes what the dashboard sees,
and nothing here installs a certificate anywhere. Both are yours to judge,
not features to switch on.

Full account: [Access](Access), [Features](Features).

## 6. Runtime

What it configures: how the services run day to day, and which choices
persist.

- `d2 serve` starts web and collectors in the background;
  `--foreground` keeps it attached. `--host`, `--port` and `--workers`
  shape a run off Windows. On Windows the server is Plack `Standalone`
  rather than the dashboard's Starman handler and the worker count is not
  passed to it at all, so the count does not change how the listener
  serves - but it is not inert: a background start still compares it,
  with no platform exception, so a count differing from the running
  service's means that service is not reused and a fresh start is
  attempted. And `d2 serve workers N` on a stopped
  dashboard is the unsafe start named in step 5 - `0.0.0.0:7890` by
  default, saved host and port ignored, saved SSL reloaded by the background child. Use it only while running.
- The web settings persist, not only the modes - `--foreground` alone
  does not, and a later plain serve is in the background again. Every
  `d2 serve` saves host,
  port, workers, SSL, editor and indicators, so `--host 0.0.0.0` once
  rebinds every later restart, and `--ssl`, `--no-editor` and
  `--no-indicators` survive until switched back with `--editor`,
  `--indicators` or an SSL override. Decide them here rather than
  rediscovering them, and read the saved settings before assuming a
  restart came back narrow.
- The stream port is `web.websocket_port` in `config.json`, 7531 unset,
  bound to the saved `web.host`, never to a host a start was handed, so
  the workers start above can leave HTTP wide and the streams loopback.
  There is no separate start or stop for it.
- `d2 stop`, `d2 restart`, `stop web`, `collector stop <name>` and the
  log commands (`logs`, `log web`, `serve logs`, `-t`, `-f`, `--tail`)
  are the operating surface; interactive runs print a task board.
- `d2 cpan <Module...>` installs optional Perl modules into the
  runtime-local tree and records them; `d2 update` runs your own update
  command, project first, after sorted hooks.
- Managed collector loops run under a watchdog, so a loop that dies is
  restarted and recorded rather than silently gone.

There is no start-at-login or start-at-boot feature: no launch agent, service
unit or scheduled task is written by the installer or by any command, so a
dashboard that must be up after a reboot is started by whatever your machine
already uses for that, calling `d2 serve`. Collector transcripts have a
retention policy and the web log has none - it grows until you trim it.
`d2 upgrade` is covered in
[Upgrading-and-Diagnostics](Upgrading-and-Diagnostics) in this wiki;
platform differences are in
[Platform-Differences](Platform-Differences), routes in
[HTTP-API](HTTP-API), terms in [Dictionary](Dictionary), and the whole
index in [All-Functionality](All-Functionality) and
[Architecture](Architecture).

Full account: [Runtime](Runtime).

## 7. Prompt

What it configures: the shell you actually sit in. The installer does this
for its own route; a CPAN install, a new shell or a new machine needs it by
hand.

- `d2 shell bash`, `zsh`, `sh` or `ps` renders the bootstrap; on Windows
  `d2 shell` auto-selects PowerShell. It carries the prompt adapter,
  `cdr`, `dd_cdr`, `which_dir` and live tab completion for commands,
  actions, flags, dotted skill commands, collectors and aliases.
- `d2 ps1` draws the timestamp, dashboard status and workspace info, the
  working directory, an optional jobs suffix and the branch marker read
  from git metadata. It runs in the native C engine with no Perl fallback,
  so an install whose compiled extension cannot be loaded is broken, not
  degraded - that is the first thing to check if the prompt fails.
- tmux: workspace sessions put indicators on the first row of a two-line
  bottom status block, never by editing your tmux config - but the options
  `d2 workspace` sets are global on that tmux server (`set-option -gq`),
  status position, two rows, interval and both formats included, so another
  session on the same server that inherits them picks up the same block.
  Even the shell hook's saved default status is written globally. That is a
  defect against the session-local behaviour the guides used to promise;
  ordinary sessions on a different server keep the inline prompt. The
  Windows installer brings no tmux at all, so a workspace there needs a
  `tmux` you supplied yourself.
- The prompt is only as interesting as step 8 makes it: with no collectors
  configured there is no status to show.

The `ps1` modes and options are in [Prompt-Modes](Prompt-Modes) in
this wiki. The exact line, where you are wiring a shell by hand, is the one
the installer writes - in `~/.bashrc`, `~/.zshrc` or `~/.profile` as the shell
wants, with the path to your installed `d2`:

```sh
eval "$($HOME/perl5/bin/d2 shell bash)"
eval "$($HOME/perl5/bin/d2 shell zsh)"
eval "$($HOME/perl5/bin/d2 shell sh)"
```

One line, for the shell that file belongs to. In a `.bashrc` put it before any
non-interactive return guard.

PowerShell needs a profile step of its own. `d2 shell ps` writes the cached
environment and bootstrap files under the home layer's `cache/` - the long
or short home name as it stands, though the loader below is spelled with
the long one, so a machine carrying only `~/.d2/` must spell it that way -
and
prints the bootstrap; it does not edit any profile. The Windows installer
adds a loader for those files to the current user's profile, so installer
users already have it. For a CPAN install, or a new profile, check the
effective execution policy first, with `Get-ExecutionPolicy`: where it is
`Restricted` no profile script runs at all, and where it is `AllSigned` an
unsigned profile is refused, so the loader below would never take effect.
Where you are permitted to change it, set the current user's policy the way
the installer does, with
`Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned`. If
the effective policy still reads `Restricted` or `AllSigned` afterwards,
run `Get-ExecutionPolicy -List` before concluding anything: a `Process`
policy outranks `CurrentUser` and is this session's own, yours to change or
simply gone in a new session, and only a `MachinePolicy` or `UserPolicy`
value is Group Policy that only whoever manages the machine can lift. The
installer itself sets `CurrentUser` and nothing wider. Then run `d2 shell ps` once, and add this loader to `$PROFILE`
(creating that file first where none exists):

```powershell
if ([string]::IsNullOrWhiteSpace($env:HOME)) { $env:HOME = $HOME }
$ddCacheRoot = Join-Path $env:HOME '.developer-dashboard\cache'
$ddEnvironmentCache = Join-Path $ddCacheRoot 'powershell-env.ps1'
$ddBootstrapCache = Join-Path $ddCacheRoot 'powershell-bootstrap.ps1'
if ((Test-Path -LiteralPath $ddEnvironmentCache) -and
    (Test-Path -LiteralPath $ddBootstrapCache)) {
    . $ddEnvironmentCache
    . $ddBootstrapCache
}
```

Without that loader, later PowerShell sessions have no prompt or completion
integration, however often the cache files are refreshed. The `d2` command
itself must also be on `PATH`, which a manual install arranges separately.

Full account: [Prompt](Prompt).

## 8. Collectors

What it configures: the scheduled checks whose prepared state the prompt,
the browser strip and the menu all read.

- `d2 config init` ensures `config/config.json` exists without seeding
  collectors. The built-in `housekeeper` is present even in an empty
  config.
- Each collector in the `collectors` array takes a name, a shell `command`
  or Perl `code`, a `cwd` (path, accessor such as `home`, path alias or
  skill alias), and an `interval` or a five-field local-time `cron`.
  `0 */1 * * *` is hourly; `* */1 * * *` is every minute.
- Concurrency: singleton by default, `mode` multiple with a limit, a 30
  second floor for collectors that re-enter `d2`, and `disable` to take one
  out without deleting it. `rotation` sets log retention by lines or
  window.
- The `indicator` hash decides display: icon, label, name, alias. No indicator
  hash means displayed nowhere. A Template Toolkit icon renders from the
  collector's JSON stdout, and invalid JSON leaves the indicator red with
  the problem in stderr.
- On macOS, `"macmenu": true` in that hash moves the collector into the D2
  menu bar item and off the prompt line. The supported system menu is
  macOS only; elsewhere the opt-in changes nothing you should rely on.
  Unsupported Linux and Windows helper sources still stand in the tree and
  a foreground serve still names a windows or ubuntu platform to the menu
  runner, with no manifest installing the GTK packages the Linux helper
  needs: an open shipping question, never a setup step. See
  [Platform-Differences](Platform-Differences).
- Which shell a `command` runs in is a platform fact, not a constant. On
  POSIX a set `$SHELL` decides outright, by basename alone and with no check
  that it stands: bash, zsh or sh runs with `-c` (`powershell`, `pwsh`,
  `ps` and the `powershell.exe` and `pwsh.exe` spellings are accepted too,
  in any case, and run as PowerShell), and anything else - fish, say -
  dies as an unsupported shell rather than falling back, so the command
  does not run at all. That is a defect, not a contract. Only with
  `$SHELL` unset or empty does it look: bash where `PATH` carries it, else
  zsh where it does, else `sh` unconditionally, present or not. Carries is
  a regular-file test, the execute bit never tested, so a non-executable
  bash wins the selection and fails when run. On Windows
  a POSIX shell where one is found - Git `sh` on an ordinary install -
  before PowerShell. The table is in
  [Platform-Differences](Platform-Differences).
- `d2 serve` and `d2 restart` start the fleet; `d2 collector list`,
  `status`, `log` and `run` inspect and drive it. Config edits land on the
  running menu with no restart.

The documented config keys stand in
[Configuration-Reference](Configuration-Reference) and the collector
format in [Formats](Formats), both in this wiki.

Full account: [Collectors](Collectors), [Features](Features).

## 9. Skills

What it configures: everything reusable that is not yours to maintain in
the runtime itself, and the natural home for project behaviour that
outgrows `cli/`.

- `d2 skills install` takes a bare name, `owner/repo`, a full Git URL or a
  local checkout, several at once, `-b` for a branch, `--notest` to skip a
  Makefile test step. A local directory must be a Git checkout with a
  `.env` declaring `VERSION=...`.
- The skill lands in its own root under the deepest participating layer,
  so installing inside a project layer and installing at home are different
  decisions. Its `cli/`, `dashboards/`, `config/` and manifests are never
  merged into the normal runtime folders.
- Dependency manifests run in order - system packages for the host family,
  Node, Python, Perl shared then local, Makefile, dockerfile, then
  dependent skills - each only where the file exists. A failed dockerfile
  build fails the install.
- Every explicit source is registered in the home layer's `ddfile` (the long
  or short home name, as above), so
  bare `d2 skills install` reinstalls that list, and `d2 skills install
  --ddfile` reads a directory's own lists. The home file is the registry
  of explicit installs, not a complete inventory: sources a `--ddfile`
  manifest installed are not registered there, so keep those manifests
  too if the runtime is rebuilt, and re-run `--ddfile` where they stand.
- What arrives with a skill: dotted commands and hooks, pages and nav,
  collectors in the managed fleet under qualified names, Docker roots,
  config under `_<repo-name>`, API entries and custom routes. Skill env
  files load when a skill command or hook runs, and a rendered skill
  page also receives its skill environment in its CODE blocks, as a
  local overlay that does not change the web worker's own environment,
  without any skill command or hook running first.
- `d2 skills list` and `usage` inspect, `disable` and `enable` toggle
  without deleting, `uninstall` removes the directory and its ddfile lines.

Updating the home copies is bare `d2 skills install`: it reinstalls only
the sources listed in the home root `ddfile`, and only into the home
skills root. It does not refresh a copy an explicit install placed in a
project layer, and lookup checks the deepest layer first, so that stale
project copy can shadow the updated home copy with no error shown. To
update a project-layer skill, run `d2 skills install <source>` again from
inside that layer; to update manifest installs, re-run `d2 skills install
--ddfile` in the directory whose lists installed them. The skill format
is in [Formats](Formats) in this
wiki, and authoring depth in `Developer::Dashboard::SKILLS`. There is no
skill catalogue or registry in the product: a skill is a Git repository you
name - a bare name, `owner/repo`, a URL or a local checkout - and nothing
lists skills you have not installed.

Full account: [Skills](Skills).

## 10. Docker

What it configures: recurring container workflows behind the same `d2`
entrypoint, last because skills and layers both contribute services.

- A compose file in the invocation directory is the base stack. The
  resolver runs a real `docker compose config` first, and only the service
  names in that resolved config are used to discover isolated folders, so a
  folder alone does not introduce a service into an existing stack. With no
  local base, enabled isolated files seed the first pass.
- `config/docker/<service>/compose.yml` in a project, home or skill layer
  is the service base; `development.compose.yml` layers after it only
  while `develop.yml` stands. Toggle with `d2 docker development enable`
  and `disable`, and whole services with `d2 docker disable` and `enable`.
- `d2 docker list` shows effective marker state, `d2 docker compose
  --dry-run config` previews without invoking Docker, and `config`
  inspects the real resolved stack without starting containers.
- `--addon`, `--mode`, `--service` and `--project` are consumed by the
  wrapper; everything else passes to `docker compose`. `DDDC` and per-skill
  roots are exported for the YAML, participating skills' `.env` is loaded,
  and `.env.pl` is not executed on this path.
- `d2 workspace <ref> -c -d` starts the tmux workspace inside a configured
  `workspace` service, which is where steps 7 and 10 meet. The reference
  must be a registered directory alias, and `-d` on its own is refused:
  `-c` is the directory change Docker mode requires, and `-C -d` asks for a
  cached build first only where the service is stopped. A service already
  running is reused without building, so a changed image source is not
  picked up until the service has been stopped.

An addon and a mode are declarations in the `docker` hash of
`config/config.json`, not discovered files: each name carries its Compose
`files` and optionally `env`, an addon may name `modes` it brings with it, and
the same hash carries project overlays, configured services and environment.
The layer order, path expansion and the silent nothing an undeclared name
contributes are in [Docker](Docker). Docker with the Compose plugin answering
is the only prerequisite, and nothing here installs either.

Full account: [Docker](Docker).
