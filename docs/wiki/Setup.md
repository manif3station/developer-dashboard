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
  installs Git, Strawberry Perl and Node.js when needed.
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
- Perl: the distribution floor is 5.40.0, the Unix bootstrap accepts an
  existing host Perl from 5.40.5, Linux below that gets an isolated
  perlbrew Perl, and macOS below that stops with an error naming the
  minimum.
- Other routes: `cpanm --no-wget --notest Developer::Dashboard`, or
  `perl Makefile.PL`, `make`, `make test`, `make install` from a checkout.
  CPAN does not install the bootstrap helpers as global commands, and a
  CPAN install configures no shell integration - step 7 is yours to do.
- Windows: the current user's PowerShell profile is configured to load the
  generated environment and shell bootstrap files; `d2 shell ps` refreshes
  them later.

The uninstall position - there is no product uninstall command - is
covered in [Upgrading-and-Diagnostics](Upgrading-and-Diagnostics)
in this wiki. Gap: the guides do not say what the installer writes into each shell's startup files beyond the bootstrap
itself and the doctor's bashrc repair.

Full account: [Installation](Installation).

## 2. First run

What it configures: the runtime the browser, prompt and CLI share.

- `d2 init` creates the runtime and reports where it lives. A fresh install
  seeds no starter page files; `system-status` and `project-context`
  are built-in provider pages generated when resolved. Re-running it keeps an existing
  `config/config.json` intact, creates it as `{}` if missing, refreshes
  dashboard-managed helpers under `~/.developer-dashboard/cli/dd/` and
  preserves user-owned pages and commands.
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
- `d2 serve` starts the web interface on `127.0.0.1:7890` with the
  configured collector loops. With no saved `index`, `/` opens the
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

Gap: no guide says how a project layer is first created beyond the
directory existing, or what `d2 init` does inside a project as against
home.

Full account: [Namespacing](Namespacing), [CLI-Reference](CLI-Reference).

## 5. Access

What it configures: who reaches the browser and the saved Ajax routes.
Nothing here is needed for one developer on loopback; all of it is needed
before the dashboard is shared, forwarded or bound wider.

- The default bind is `127.0.0.1:7890`; a wider bind happens only when a
  host is explicitly configured, and trust is decided from the request
  origin and host header, not the listen address.
- Loopback with a loopback host is local admin. A custom alias hostname
  counts too when listed under `web.ssl_subject_alt_names` in
  `config/config.json` and still arriving from loopback.
- `d2 auth add-user <username> <password>` creates the first helper login,
  and until one exists outsiders get `401` with no login page at all.
  Passwords are at least 8 characters. `d2 auth remove-user` removes one;
  logging out removes the session and that helper account.
- `d2 serve --ssl` generates the self-signed certificate under
  `~/.developer-dashboard/certs/`, covering localhost, loopback, a concrete
  `--host` and the configured names, and redirects plain HTTP. In SSL mode
  the local-admin shortcut is disabled, so a helper login must exist first.
  Browsers warn until you trust the certificate locally.
- API keys: `d2 api add --key helper-bot --secret ... --route
  /ajax/health` registers a group for exact saved Ajax routes in the
  deepest writable `config/api.json`. The raw secret is stored only as a
  SHA-256 digest, so record it where the caller can read it.
- The stream server follows the same shape: the helper session gates
  every subscription from a non-loopback peer on every bind, a specific
  LAN or Tailscale address included, and any connection carrying a
  forwarded-for claim even from loopback; a loopback peer with no such
  claim is exempt - a loopback proxy must add Forwarded or
  X-Forwarded-For to every proxied upgrade before the gate can be
  relied on - and a session that ends ends the socket's power. See
  [WebSocket](WebSocket).

Gap: no guide covers putting the dashboard behind another proxy, trusting
the generated certificate on each platform, or rotating a helper password
in place.

Full account: [Access](Access), [Features](Features).

## 6. Runtime

What it configures: how the services run day to day, and which choices
persist.

- `d2 serve` starts web and collectors in the background;
  `--foreground` keeps it attached. `--host`, `--port` and `--workers`
  shape a run, and `d2 serve workers N` saves the default worker count and
  starts the service if it is stopped.
- Persisted modes: `--ssl`, `--no-editor` and `--no-indicators` survive
  later `d2 restart` runs until switched back with `--editor`,
  `--indicators` or an SSL override. Decide them here rather than
  rediscovering them.
- The stream port is `web.websocket_port` in `config.json`, 7531 unset,
  bound to the web's host. There is no separate start or stop for it.
- `d2 stop`, `d2 restart`, `stop web`, `collector stop <name>` and the
  log commands (`logs`, `log web`, `serve logs`, `-t`, `-f`, `--tail`)
  are the operating surface; interactive runs print a task board.
- `d2 cpan <Module...>` installs optional Perl modules into the
  runtime-local tree and records them; `d2 update` runs your own update
  command, project first, after sorted hooks.
- Managed collector loops run under a watchdog, so a loop that dies is
  restarted and recorded rather than silently gone.

Gap: the guides do not cover starting the dashboard at login or boot,
or log retention for the web log. `d2 upgrade` is covered in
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
  bottom status block through session-local options, never by editing your
  tmux config; ordinary sessions keep the inline prompt.
- The prompt is only as interesting as step 8 makes it: with no collectors
  configured there is no status to show.

The `ps1` modes and options are in [Prompt-Modes](Prompt-Modes) in
this wiki. Gap: no guide gives the exact line to add to each shell's
startup file.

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
  macOS only; elsewhere the opt-in changes nothing.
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
- Every explicit source is registered in `~/.developer-dashboard/ddfile`, so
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
wiki, and authoring depth in `Developer::Dashboard::SKILLS`. Gap: no
guide lists available skills.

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
- `d2 workspace <ref> -d` starts the tmux workspace inside a configured
  `workspace` service, which is where steps 7 and 10 meet.

Gap: the guides do not define what an addon or a mode file is, where
configured non-service project, addon and mode files are declared in
config, or any Docker prerequisite beyond Compose itself answering.

Full account: [Docker](Docker).
