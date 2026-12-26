<!-- verified-at: cdf579729e1ebc447b4efce60ac4f194222feaa3 -->
# Configuration Reference

Documented configuration keys, in tables. Supported keys are listed
by class; keys that hand-written config can reach today but that are
not a supported interface are named separately at the end, as they
behave, so nobody has to discover them by accident. Secret values are
never shown here, only key names.

See also [EnvFiles](EnvFiles), [Namespacing](Namespacing), [Runtime](Runtime),
[Collectors](Collectors), [Access](Access), [Skills](Skills),
[Dictionary](Dictionary), [Setup](Setup) and [Home](Home).

## Where configuration lives

Runtime layers are `.developer-dashboard/` and `.d2/` directories, from
the home directory down to the current directory. Both names participate
where both exist at the same depth: `.d2/` is read first and
`.developer-dashboard/` after it, so the long name wins where the two
set the same key and is the write target at that depth, while a setting
that stands only in `.d2/config/config.json` remains active even beside
an empty `.developer-dashboard/config/config.json`. Deeper layers win
over shallower ones. See [Namespacing](Namespacing).

| File or directory | Where | What it holds | Page |
| --- | --- | --- | --- |
| `config/config.json` | Every participating runtime layer | The main JSON configuration. Layers merge recursively; `collectors` and `indicators` merge by `name`, `providers` by `id`. `d2 config init` and `d2 init` create it as `{}` only when missing | [Runtime](Runtime) |
| `config/config.json` in a skill | `<skill-root>/config/` | Skill-owned JSON, merged into the effective config under `_<repo-name>`; its `collectors`, `path_aliases` and `file_aliases` also join the shared sets, qualified by skill name | [Skills](Skills) |
| `config/api.json` | Every runtime layer and every skill root | The saved Ajax machine-auth registry, merged home to deepest layer plus skill fragments. `d2 api` writes only the deepest writable runtime layer | [Access](Access) |
| `config/routes.json` | Every runtime layer and every skill root | Canonical custom paths for app, Ajax, JavaScript, CSS and other public routes, in one of two schemas that must not be mixed in one file: flat custom paths, or the typed sections that alone can express route aliases; see the routes section below. A custom path is reached only where no dispatcher pattern matches at all, a handler 404 never falling through | [Namespacing](Namespacing) |
| `config/docker/<service>/` | Runtime layers and skill roots | `compose.yml`, optional `development.compose.yml`, and the `develop.yml` and `disabled.yml` markers | [Docker](Docker) |
| `config/auth/users/<name>.json` | Every runtime layer's `config/` | Helper user records written by the program, <name> the account identity; the nearest copy governs, a new account is written at the write root, rotation and a named revoke rewrite every standing copy in the visible chain in place on success, bulk revoke the reachable copies alone, a failed copy named loud and standing (another chain keeps its old password and sessions), no shadow copy created, removal unlinks deepest first; One .accounts.lock at the home-end visible root normally serialises add, rotation, removal, named revoke and the login writes in the same chain, readers never taking it, so a mid-rotation check can see the effective copy new and a deeper one old transiently; where that lock open is refused, or the home auth directory never stood and cannot be made - a read-only home - and every copy can be judged with none standing in the refused layer, add, rotation and removal degrade to each standing layer's own lock held together, a layered or unjudgeable account still failing loud whole and a named revoke and the login writes strict as always, degraded writers serialised against each other and the bulk fallback but not against a holder of the home lock itself; chains whose last root differs are not serialised, and the bulk per-copy fallback is not serialised against a standing home lock elsewhere. Not a hand-edited schema, and no key of it is listed here | [Access](Access) |
| `.env` and `.env.pl` | Plain directories, runtime layers, skill roots and skill `cli/` | Layered environment values. Keys are your own, apart from the skill `VERSION` below | [EnvFiles](EnvFiles) |
| `cpanfile` | A runtime layer root, or a skill root | Perl dependencies. `d2 cpan` appends `requires` lines to the active runtime layer's `cpanfile` and installs into its `local/` tree | [Runtime](Runtime) |
| `ddfile` | The home runtime root, a skill root, or the directory `d2 skills install --ddfile` runs in | One skill source per line, installed into the home-layer skills root | [Skills](Skills) |
| `ddfile.local` | A skill root, or the current directory | Dependent skills installed into a private nested `skills/` tree | [Skills](Skills) |
| `aptfile`, `apkfile`, `dnfile`, `wingetfile`, `brewfile` | A skill root | System package lists for Debian-family, Alpine, Fedora, Windows and macOS hosts. `wingetfile` lines are exact winget package ids, installed one by one on Windows only; see [Formats](Formats) | [Skills](Skills) |
| `package.json`, `requirements.txt`, `cpanfile.local`, `Makefile`, `dockerfile` | A skill root | Node, Python, skill-local Perl, make and Docker dependency steps, in that install order | [Skills](Skills) |
| `compose.yml`, `compose.yaml`, `docker-compose.yml`, `docker-compose.yaml` | The invocation directory | The local Compose base stack, when present | [Docker](Docker) |
| `.disabled` | A skill root | Marker file. Its presence disables the skill | [Skills](Skills) |
| `go.mod` | Beside a Go source tree, or any directory above the Go source file | Go's own module marker, found by walking up from the source file. Where one stands, a Go hook or command runs with `GOCACHE` and `GOMODCACHE` pointed at `local/go-cache/build` and `local/go-cache/mod` beside that `go.mod`, so two skills never share one global cache. With no `go.mod` above the file, neither variable is set and the file runs as before. Its contents are Go's, not a schema of this program | [Skills](Skills) |
| `config/pom.xml` | A skill layer's `config/` | A Maven module for that layer, found by walking up from a Java source file. Where one stands, the Java source is built through it (`mvn compile`, then `dependency:build-classpath`) and the resolved main class runs with the declared dependencies; with none, the file compiles standalone with `javac` as before. Its contents are Maven's, not a schema of this program | [Skills](Skills) |
| `.developer-dashboard.json` | The current project root | Repo-local JSON merged over the whole layered and skill view, so in that merged view it wins where it sets a key. How the project root is found, and the alias exception to that precedence, are in the notes below the table. The same keys as `config.json`; hashes merge recursively and `collectors`, `providers` and `indicators` merge by identity. Missing, or containing `{}`, it changes nothing. A zero-byte file is not an empty configuration: it is invalid JSON, and configuration loading fails on it, as it does on any other invalid JSON here | [Runtime](Runtime) |

The project root is detected by walking up from the current directory
and stopping at the first directory holding a `.git` **directory**. A
`.git` file does not count, and that is what a Git worktree or a
submodule checkout has, so neither is recognised as a project root:
the walk carries on past it, and a `.developer-dashboard.json` sitting
in the worktree is not loaded. If some directory above the worktree
does hold a `.git` directory, that ancestor is taken as the root
instead, overlay and all. There is no command-line switch to name the
root; only a Perl caller can, by passing `repo_root` to
`Developer::Dashboard::Config->new`. An ignored overlay in a worktree
is this rule, not a broken file.

Aliases are an exception to the repo file winning. `path_aliases` and
`file_aliases` are read from the merged view first and the skills' own
aliases are then laid over the top, qualified by skill name. So if
skill `foo` defines the path alias `docs`, a `foo.docs` set in
`.developer-dashboard.json` - or in any layered `config.json` - does
not take effect: the skill's own value stands. An alias no skill
defines keeps the precedence described above.

Two environment variables move these locations:
`DEVELOPER_DASHBOARD_CONFIGS` overrides the config directory and
`DEVELOPER_DASHBOARD_BOOKMARKS` overrides the saved page directory. See
[EnvFiles](EnvFiles).

## Top level of config.json

The same keys are read from a layer `config/config.json` and, where
the row says so, from a skill `config/config.json`. Unknown top-level keys are carried through the
merge and ignored by the readers below; a skill's own keys are how a skill
keeps private settings, because the file has no imposed rich schema.

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `collectors` | `config.json`, skills included | Array of collector jobs, merged by `name` so a deeper layer can override one field and inherit the rest. Skill collectors join the fleet as `<skill>.<name>` | [Collectors](Collectors) |
| `providers` | `config.json` | Array of generated page providers, merged by `id`. The two built-in provider pages are `system-status` and `project-context`; they are generated when resolved, not seeded files | [Pages](Pages) |
| `path_aliases` | `config.json`, skills included | Object of directory alias name to path. Skill aliases are qualified `<skill>.<alias>` unless already qualified | [Namespacing](Namespacing) |
| `file_aliases` | `config.json`, skills included | Object of file alias name to path, qualified the same way as path aliases | [Namespacing](Namespacing) |
| `web` | `config.json` | Web service settings, persisted across restart so `d2 restart` inherits the previous serve session | [Runtime](Runtime) |
| `indicators` | `config.json` | Array of system-menu indicator declarations, merged by `name`; see the top-level indicators table below. On macOS the menu is governed by `indicator.macmenu` instead | [Collectors](Collectors) |
| `docker` | `config.json` | Compose overlays, services, addons, modes and environment; see the docker table below | [Docker](Docker) |
| `claude` | `config.json` | Settings for the Claude backend of `d2 ask`; see the claude table below | [Features](Features) |
| `watchdog` | `config.json` | Collector watchdog tunables. Each key returns nothing when unset or invalid, so the environment variable, which is checked first, and then the built-in default decide | [Collectors](Collectors) |
| `_<repo-name>` | The merged view; hand-writable, unsupported | Where a skill's whole `config/config.json` is merged into the effective config. A hand-written `_<anything>` is read the same way and can inject menu collectors or override a skill; see "Effective but unsupported" below | [Skills](Skills) |

## web

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `web.host` | `config.json` | Bind host, default `127.0.0.1`, saved by every `d2 serve` so a wide bind persists. `d2 serve workers N` on a stopped dashboard ignores it for HTTP and binds `0.0.0.0:7890` by default ignoring the saved port as well, saved SSL reloaded by the background child - `--host` and `--port` each override independently, `--host` alone leaving port 7890 and `--port` alone leaving `0.0.0.0` - a defect named in Setup, and it saves no host; serve normally instead of starting with it. The WebSocket server always binds this saved host, read from the web settings at its start, never the host a start was handed: after that workers start, HTTP can stand on `0.0.0.0` while the stream listener still stands on the saved `127.0.0.1`, so a remote browser loads the page and cannot connect to its streams | [Access](Access) |
| `web.port` | `config.json` | Web port, `7890` by default | [Runtime](Runtime) |
| `web.websocket_port` | `config.json` | The stream server port, read through the same web settings as the web port. Unset, it defaults to `7531` | [WebSocket](WebSocket) |
| `web.workers` | `config.json` | Worker count, `1` when unset or unusable | [Runtime](Runtime) |
| `web.ssl` | `config.json` | The persisted SSL flag. With SSL on, the loopback-admin shortcut is disabled and every browser client needs a helper login | [Features](Features) |
| `web.no_editor` | `config.json` | The persisted read-only browser flag set by `d2 serve --no-editor` and cleared by `--editor` | [Features](Features) |
| `web.ssl_subject_alt_names` | `config.json` | Extra names or IPs in the generated self-signed certificate, beyond `localhost`, `127.0.0.1`, `::1` and a concrete bind host. A loopback request with one of these hostnames is also local admin | [Features](Features) |
| `web.ssl_validity_days` | `config.json` | How long a generated self-signed certificate is valid, defaulting to 365 when unset or unusable, and deliberately not capped | [Security](Security) |
| `web.ssl_warn_days` | `config.json` | The window, default 30 days, inside which `d2 doctor` warns that the active certificate is near expiry; past expiry it reports a failure instead | [Security](Security) |
| `web.no_indicators` | `config.json` | True hides the top-right browser indicators and context area while normal page rendering still works. Persisted by `d2 serve --no-indicators` (or `--no-indicator`) and cleared by `--indicators`; false when unset. It does not change the terminal prompt | [Access](Access) |

## watchdog

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `watchdog.restart_limit` | `config.json` | Collector watchdog restart limit. The matching environment variable takes precedence; the built-in default is 3 | [Collectors](Collectors) |
| `watchdog.restart_window_seconds` | `config.json` | The restart-tracking window in seconds. Environment first, then this key, then 300 | [Collectors](Collectors) |
| `watchdog.stall_grace_seconds` | `config.json` | The stall grace period in seconds. Environment first, then this key, then 10 | [Collectors](Collectors) |

## claude

Read only by `d2 ask` for its Claude backend. A non-hash `claude`
value is ignored. There is no matching config domain for the other
backends: Nova reads its key from the environment and its model
from `--model`, and the command-line backends take `--model` only.

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `claude.api_key` | `config.json` | The Anthropic key, used only when `ANTHROPIC_API_KEY` is unset or empty. With neither, the local `claude` command is the fallback and image attachments are refused. Prefer the environment or an env file: a key in a project config can be committed by accident | [Features](Features) |
| `claude.default_model` | `config.json` | The Claude model when `--model` is not given, `claude-opus-4-8` when unset. It also names the model handed to the local `claude` command on the fallback path | [Features](Features) |
| `claude.base_url` | `config.json` | The API base the direct path posts to, `https://api.anthropic.com` when unset; `/v1/messages` is appended | [Features](Features) |
| `claude.max_tokens` | `config.json` | The reply token limit sent on the direct API path, `4096` when unset or zero | [Features](Features) |

## docker

Compose configuration in `config.json`, beside the service folders
under `config/docker/`. File lists are expanded for `$NAME` and
`${NAME}` environment references, made absolute against the project
root when relative, deduplicated, and dropped when the file does not
exist. Layers stack base, project, service, addon, then mode.

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `docker.files` | `config.json` | Array of project overlay Compose files, read before `docker.project_overlays` | [Docker](Docker) |
| `docker.project_overlays` | `config.json` | Array of project overlay Compose files, appended after `docker.files` in the same project layer | [Docker](Docker) |
| `docker.env` | `config.json` | Object of environment values for the Compose invocation, over the skill service environment and under addon and mode values. `DDDC` is set by the resolver after it, so it cannot be replaced here | [Docker](Docker) |
| `docker.services` | `config.json` | Object of service name to definition. A name here is a known service even with no service folder, so it appears in `d2 docker list` | [Docker](Docker) |
| `docker.services.<name>.files` | `config.json` | Array of Compose files that service contributes, before any files discovered in its service folder | [Docker](Docker) |
| `docker.addons` | `config.json` | Object of addon name to definition, for addons named on the command line | [Docker](Docker) |
| `docker.addons.<name>.files` | `config.json` | Array of Compose files the addon contributes, in the addon layer | [Docker](Docker) |
| `docker.addons.<name>.modes` | `config.json` | Array of extra modes the addon switches on, added to the modes named on the command line | [Docker](Docker) |
| `docker.addons.<name>.env` | `config.json` | Object of environment values applied when the addon is named, over `docker.env` and under mode values | [Docker](Docker) |
| `docker.modes` | `config.json` | Object of mode name to definition, for modes named on the command line or injected by an addon | [Docker](Docker) |
| `docker.modes.<name>.files` | `config.json` | Array of Compose files the mode contributes, in the last layer | [Docker](Docker) |
| `docker.modes.<name>.env` | `config.json` | Object of environment values applied last, so a mode wins an environment clash with the project and any addon | [Docker](Docker) |

A definition that is not an object, and a `files`, `modes` or `env`
value of the wrong type, contribute nothing rather than failing the
resolve.

One key of a Compose YAML file itself is read by this program:
top-level `services`, in the local base stack and in the resolved base
document. It must be a mapping where it stands, and its keys are the
service names, each checked for a usable name. Everything else in a
Compose file - `depends_on`, images, ports and the rest - is Compose's
own schema, passed through and never interpreted here.

## Aliases

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `path_aliases.<name>` | `config.json`, skills included | A directory path string, or the metadata object below. Collector `cwd` and the path commands resolve these names, and config aliases beat skill `Folder.pm` aliases | [Collectors](Collectors) |
| `file_aliases.<name>` | `config.json`, skills included | A file path string, or the metadata object below | [Namespacing](Namespacing) |
| `<alias>.path` | A metadata alias entry | The path itself, when the alias was saved with lazy creation | [Namespacing](Namespacing) |
| `<alias>.create` | A metadata alias entry | Create the missing target on first resolution: a directory for a path alias, only the parent directory for a file alias. An alias saved without it reads back exactly as a bare string | [Namespacing](Namespacing) |
| `<alias>.mode` | A metadata alias entry | The mode stored beside `create`; the code applies it as an octal mode to a directory it has just created | [Namespacing](Namespacing) |

Beside configured aliases, 26 built-in accessor names resolve where a
directory name is accepted - a collector `cwd`, a command action `cwd`
and the path commands. They are values, not keys, and the set is
closed: `home`, `runtime_root`, `home_runtime_root`,
`home_runtime_path`, `project_runtime_root`, `state_root`,
`state_base_root`, `cache_root`, `home_cache_root`, `logs_root`,
`dashboards_root`, `bookmarks`, `bookmarks_root`, `cli_root`,
`skills_root`, `collectors_root`, `indicators_root`, `sessions_root`,
`temp_root`, `config_root`, `auth_root`, `repo_dashboard_root`,
`users_root`, `current_project_root`, `current_working_directory` and
`cwd`. Two are easy to miss. `home_runtime_path` is the selected home
runtime directory as a path, without creating it; `home_runtime_root`
is the same directory, created where missing. `repo_dashboard_root`
is the active project's own runtime root, the same value as
`project_runtime_root`, and nothing at all where the project carries
no runtime layer - so a `cwd` naming it outside such a project does
not resolve to a directory.

## collectors entries

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `collectors[].name` | `config.json`, skills included | The identity entries merge by, and the indicator name when `indicator.name` is omitted. Defining `housekeeper` overrides the built-in while inheriting its `code` and `cwd` | [Collectors](Collectors) |
| `collectors[].command` | `config.json` | A shell command string: on POSIX `$SHELL` where it is set - bash, zsh or sh with `-c` and no login flag, `pwsh` or `powershell` with PowerShell's `-Command` flags, and anything else, fish included, refused as an unsupported shell rather than worked around. Only an unset or empty `$SHELL` falls back, to the first of bash and zsh on the path, else sh; on Windows a POSIX shell where one is found, Git `sh` on an ordinary install, before PowerShell | [Collectors](Collectors) |
| `collectors[].code` | `config.json` | Perl code run directly inside the collector runtime | [Collectors](Collectors) |
| `collectors[].cwd` | `config.json` | An absolute or relative directory, a built-in accessor such as `home`, a `path_aliases` name, or a skill-qualified `Folder.pm` alias | [Collectors](Collectors) |
| `collectors[].interval` | `config.json` | Polling interval in seconds, anchored to the loop start on a monotonic clock; missed due times are skipped, not replayed | [Collectors](Collectors) |
| `collectors[].cron` | `config.json` | A standard five-field local-time expression: minute, hour, day-of-month, month, day-of-week, with lists, ranges, steps and month and weekday names. Malformed expressions are rejected when the loop starts | [Collectors](Collectors) |
| `collectors[].schedule` | `config.json` | An explicit schedule mode, which takes precedence over the inferred one; `"schedule": "cron"` states cron explicitly. Inferred order in code is cron, then interval, then manual | [Collectors](Collectors) |
| `collectors[].mode` | `config.json` | `singleton` when omitted, which skips a due run while an older run is active, or `multiple` | [Collectors](Collectors) |
| `collectors[].multiple` | `config.json` | In `multiple` mode, how many active runs may be in flight; `2` when omitted | [Collectors](Collectors) |
| `collectors[].disable` | `config.json` | True disables the collector: it is not started, named starts reject it, a running loop is stopped, and its indicator state is removed. JSON `false`, `0`, `"false"`, `"no"` and `"off"` keep it enabled | [Collectors](Collectors) |
| `collectors[].allow_fast_poll` | `config.json` | Lifts the 30 second safety floor on a collector whose command re-enters `d2`, when the faster cadence is intentional and understood | [Collectors](Collectors) |
| `collectors[].allow_fast_dashboard_poll` | `config.json` | The same lift, under its longer name | [Collectors](Collectors) |
| `collectors[].rotation` | `config.json` | Log transcript retention, applied by the housekeeper; see the rotation keys below | [Collectors](Collectors) |
| `collectors[].rotations` | `config.json` | The same retention object under its plural name; the two merge, `rotations` winning a clash | [Collectors](Collectors) |
| `collectors[].indicator` | `config.json` | The indicator hash. A collector with no indicator hash at all is displayed nowhere: not in the menu, not on the dashboard, not in the prompt | [Collectors](Collectors) |
| `collectors[].env` | `config.json` | Object of environment values for the run, the older spelling. Merged with `environment`, which wins a clash. The values apply to the command or code only, never to the runner itself | [Collectors](Collectors) |
| `collectors[].environment` | `config.json` | The same environment object under its full name, the entry's own declaration, so it wins a clash with `env` | [Collectors](Collectors) |
| `collectors[].timeout` | `config.json` | Run timeout in seconds. Unset, a run times out after 30 seconds; a timed-out run records exit code 124 and a timed-out flag | [Collectors](Collectors) |
| `collectors[].timeout_ms` | `config.json` | The timeout in milliseconds. A non-zero value is preferred over `timeout` when both stand; `0` falls through to a non-zero `timeout` instead of overriding it. On POSIX the limit is a true millisecond alarm, a sub-second bound included, so `1500` allows a second and a half. On Windows a shell command is held to the millisecond deadline itself, while Perl `code`, where the millisecond alarm is unimplemented, gets a whole-second alarm rounded up, so `1500` allows two seconds there. The watchdog stale window is built from the interval, this timeout (30 seconds when neither key is usable) and the stall grace | [Collectors](Collectors) |
| `collectors[].output_format` | `config.json` | A free label copied into the collector job and status records. Nothing reads it back: it changes no parsing, display or scheduling, so set it only as your own note | [Collectors](Collectors) |

Omitted `interval` reads as 30 seconds where an interval is needed,
and omitted `cwd` is the directory the run starts from.

## Rotation keys

Both rules cut on entry boundaries, so a rotated transcript always starts at
a complete entry header.

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `rotation.lines` | A collector entry | Keeps the trailing line count, dropping whole entries; a budget smaller than the newest entry empties the transcript | [Collectors](Collectors) |
| `rotation.minute`, `rotation.minutes` | A collector entry | Keeps only log entries newer than that many minutes | [Collectors](Collectors) |
| `rotation.hour`, `rotation.hours` | A collector entry | The same retention window in hours | [Collectors](Collectors) |
| `rotation.day`, `rotation.days` | A collector entry | The same retention window in days | [Collectors](Collectors) |
| `rotation.week`, `rotation.weeks` | A collector entry | The same retention window in weeks | [Collectors](Collectors) |
| `rotation.month`, `rotation.months` | A collector entry | The same retention window in months | [Collectors](Collectors) |

## Indicator keys

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `indicator.name` | A collector entry | An identity key, never display text. Omitted, the collector name is reused | [Collectors](Collectors) |
| `indicator.label` | A collector entry | Display text. An omitted label, and a label equal to the indicator name, count as no label at all | [Collectors](Collectors) |
| `indicator.icon` | A collector entry | The icon shown beside the status glyph. Template Toolkit text such as `[% a %]` is rendered from JSON the collector prints, and the rendered icon is kept between runs | [Collectors](Collectors) |
| `indicator.macmenu` | A collector entry | The per-collector macOS menu bar opt-in. On macOS it is a move, not a copy: the collector leaves the `d2 ps1` line and the page status strip. On every other platform it changes nothing | [Collectors](Collectors) |
| `indicator.alias` | A collector entry | The configured alias the page status strip prefers, before the icon and then a real label | [Collectors](Collectors) |
| `indicator.page_status_icon` | A collector entry | An explicit page-header status icon. A non-empty value always wins over the run-state circle, in every state, so it hides the difference between running, ok and error | [Collectors](Collectors) |
| `indicator.prompt_visible` | A collector entry | False keeps the indicator out of the prompt and the page status list while its record still stands. A new indicator with the key unset is visible, but removing the key later does not restore one already saved hidden: the stored false stands until the key is set `true` | [Prompt](Prompt) |
| `indicator.priority` | A collector entry | Sort number for indicator lists, lower first, `999` for a new indicator with the key unset. Removing the key later keeps the stored priority rather than restoring `999`; set `999` explicitly to reset it. Ties fall to collector order, then name. | [Prompt](Prompt) |

Collector indicators follow the exit code automatically: `0` stores `ok`,
any non-zero code stores `error`, and a collector that has produced no real
output appears as missing. Those are state, not configuration.

## Top-level indicators entries

The `indicators` array declares which stored indicators a system
menu may show on a platform other than macOS. On macOS, the one
supported system menu, this array governs nothing: the per-collector
`indicator.macmenu` opt-in is the sole route in, and the array is not
even validated there. It is not inert elsewhere. A web start builds
the menu runner for Windows and Ubuntu as well, the runner starts or
not on the items these selectors project, and every selector is
validated: a non-boolean value, a duplicate name reaching the
projection or a non-object entry dies by name, so a malformed entry
can kill a web start on those platforms rather than being skipped.
Windows and Linux system-menu helper source ships in `native/` and
builds where its dependencies stand; it is unsupported, and macOS is
the one supported system menu - a plain click runs an entry that
carries a click, a collector entry once where a persisted job stands
for it, the hint is the tooltip, and Option-click opens the detail
running nothing where a detail was recorded, as collector entries
always carry one.

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `indicators[].name` | `config.json` | The stored indicator name, a non-empty string. Duplicates in configuration are not refused: the loader merges entries by `name` before any menu reads them, recursively, with the later entry's fields winning, so two `x` entries setting `windows` to `1` and then `0` leave one entry with Windows off. The duplicate error in the system-menu projection is reached only by duplicate entries handed to that API directly, never through `config.json` | [Collectors](Collectors) |
| `indicators[].indicator` | `config.json` | The platform selector object. It must stand, and must be an object | [Collectors](Collectors) |
| `indicators[].indicator.macos` | `config.json` | Boolean selector, JSON true or false or `1` or `0`. Validated only on non-macOS, where the array is read; the macOS menu itself reads `indicator.macmenu` on the collector instead | [Collectors](Collectors) |
| `indicators[].indicator.windows` | `config.json` | The same boolean selector for Windows. A Windows helper ships and builds, unsupported, so true selects the entry in the projection and gates whether the runner spawns it; no supported Windows menu stands behind it | [Collectors](Collectors) |
| `indicators[].indicator.ubuntu` | `config.json` | The same boolean selector for Ubuntu, with the same standing as Windows: helper source ships, unsupported, the selector still gates the spawn and a malformed value still dies | [Collectors](Collectors) |

An entry is projected only when its selector for the platform is
true and a stored indicator of that name exists. Any other platform
name, and any other selector key, selects nothing.

## providers entries and page actions

`providers` declares generated pages beside the two built-ins,
`system-status` and `project-context`. Those two ids are reserved
in configuration: the resolver puts the built-ins first and takes
the first match, so a configured provider reusing either id is
never reached, whatever its `kind` and even carrying a whole
`page` object. A saved page is found before providers, so a saved
page of that id is the way to replace a built-in page. Entries
merge by `id`, so a deeper layer can override one field of an
inherited provider.

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `providers[].id` | `config.json` | The page id, listed by `d2 page list` and resolved after saved pages. An entry with no id is never matched | [Pages](Pages) |
| `providers[].kind` | `config.json` | Only `builtin` is special, and only on the two built-in entries the resolver supplies itself. A configured entry takes the ordinary path below, and one reusing a built-in id is never reached at all | [Pages](Pages) |
| `providers[].title` | `config.json` | The page title, the id when unset | [Pages](Pages) |
| `providers[].description` | `config.json` | The page description, `Generated provider page.` when unset | [Pages](Pages) |
| `providers[].body` | `config.json` | The page body text, empty when unset. It is not a saved-page document - no directives and no CODE sections are read from it - but it is not inert text either: it renders as Template Toolkit with EVAL_PERL on and an eval helper beside it, so template code written in a provider body executes in the server process. Treat a provider body as code you trust | [Pages](Pages) |
| `providers[].state` | `config.json` | Object of page state, empty when unset, returned by the `page.state` built-in action | [Pages](Pages) |
| `providers[].actions` | `config.json` | Array of action objects, below | [Pages](Pages) |
| `providers[].page` | `config.json` | A whole page object instead of the fields above, for any id other than the reserved `system-status` and `project-context`. When it stands as an object it wins outright and `title`, `description`, `body`, `state` and `actions` beside it are not read | [Pages](Pages) |

The `page` object carries `id`, `title` (`Untitled` when unset),
`description`, `source_version` (`1` when unset), `mode` (`edit`
when unset, replaced by the route's mode when rendered), `tags` and
`inputs` (arrays carried in the page hash, read by no renderer
today), `state`, `layout` (whose `layout.body` is the rendered
body), `actions`, `permissions` (below) and `meta`. This object is
the same page document a bookmark file in `dashboards/` parses into,
given as an object instead of a file, so `meta` carries the
document's own fields beside the runtime's: `meta.icon` is the
`ICON:` section, `meta.head` the `HEAD:` section, and `meta.codes`
the `CODE<n>:` sections, one entry per block with its `id` and Perl
`body`. The same container, not the same grammar: a bookmark's
sections are sorted numerically as they parse, while this object is
validated, sorted and normalised in no way - blocks run in array
order, the runtime never reads a block `id`, so out-of-order,
duplicate, unnumbered or any-id blocks all run, and a canonical save
silently drops non-object entries and ids that are not `CODE` plus
digits. The `id` here is not forced to the matched provider id: a
missing or different one stands and affects routes, actions and
Ajax, so write the same id in both places. Defaults are split: only
`id`, `title`, `description`, `source_version` and `mode` keep an
empty string or a zero; `tags`, `inputs`, `state`, `layout`,
`actions`, `permissions` and `meta` replace an empty string or a
zero with an empty array or object, as built. A truthy value of the
wrong type is retained, unknown top-level keys are dropped while
unknown `meta`, `layout` and `state` keys can remain, and a truthy
non-object `meta` can break the resolver outright. They are not
separate configuration settings; the hand-written home of a page you
mean to keep and edit is its bookmark file, below. The resolver
overwrites `meta.source_kind`; beyond it the web path overwrites
`meta.request_context`, the runtime overwrites its outputs and
errors, and rendering appends errors. The remaining runtime keys
written in `meta` stand today only because the whole object is
passed through, and only some of them have a consumer; they are
named, unsupported, under "Effective but unsupported" below.

An action is run by `d2 action run <page> <action>` or the saved
page action route. The full account, with an example, is in the
Pages guide.

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `actions[].id` | A provider or page object | The name the action is run by. An action with no id gets no route | [Pages](Pages) |
| `actions[].kind` | A provider or page object | `builtin` when unset, or `command`. Any other value is refused by name | [Pages](Pages) |
| `actions[].builtin` | A builtin action | Which built-in runs: `page.source`, `page.state` or `paths.list`. Unset, the action `id` is read as the built-in name. Any other name is refused | [Pages](Pages) |
| `actions[].command` | A command action | The shell command string, required. Run through the native platform shell | [Pages](Pages) |
| `actions[].cwd` | A command action | The working directory: an absolute path, or a built-in accessor name such as `home` or `runtime_root`. Unset, the current directory. A directory that does not exist is refused, and configured path aliases are not resolved here | [Pages](Pages) |
| `actions[].env` | A command action | Object of environment values for the command. A value that is not an object is ignored | [Pages](Pages) |
| `actions[].timeout_ms` | A command action | Timeout in milliseconds, `30000` when unset or zero. A foreground run that times out records exit code 124 and a timed-out flag; a background supervisor ends its child tree at the deadline | [Pages](Pages) |
| `actions[].background` | A command action | True starts the command under a supervisor and returns at once with the supervisor pid and start time, output going to the dashboard log. False or unset waits and returns stdout, stderr and the exit code | [Pages](Pages) |
| `actions[].safe` | A command action | True marks the action trusted on a page that is neither saved nor provider. It buys nothing on those two, which are already trusted, and nothing at all through an encoded action token, which never runs a command | [Pages](Pages) |
| `actions[].label` | A provider or page object | Inert. The two built-in provider actions carry one as a note (`Show paths`, `Show state`), a configured one is carried in the page hash, and nothing reads it back or renders it anywhere today. Set it only as your own note | [Pages](Pages) |
| `permissions.allow_untrusted_actions` | A page object | With `trusted_actions`, the other route to running a command action on a page that is neither saved nor provider. Alone it allows nothing | [Pages](Pages) |
| `permissions.trusted_actions` | A page object | Array of action ids allowed under `allow_untrusted_actions`. An id not listed is refused | [Pages](Pages) |

Command actions are trusted only where the server loaded the
page itself, a saved page or a provider, apart from the two
explicit routes above.

The three built-in actions take no arguments of their own - the
command keys beside one are not read - and no trust check stands in
front of one, so a built-in also runs through an encoded action token
where transient URLs are enabled. Over HTTP the body below is the
response; `d2 action run` prints the whole result as one JSON object
of `kind`, `content_type` and `body`, so a JSON body arrives there as
a string inside it.

| Built-in | Result |
| --- | --- |
| `paths.list` | `application/json`, five directories only: `home`, `runtime` (the deepest layer in force), `dashboards`, `config` and `cli`, environment overrides and a private config overlay honoured. No layers, aliases or files; reading the last three roots creates them where missing. Already on `system-status` as `paths` |
| `page.state` | `application/json`, the page state object, `{}` where none stands: a provider `state`, or a document `STASH`. `d2 action run` answers as loaded, no CODE run first; the named HTTP route prepares the page and merges request parameters in first, so it is not the stored state alone there. Already on `project-context` as `state` |
| `page.source` | `text/plain`, the page as canonical separator-line instruction text |

## config/api.json

A JSON object keyed by API client name. `d2 api` is the supported way to
inspect and update the writable layer; see [Access](Access) and
[Security](Security).

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `<client-name>` | `config/api.json`, skills included | One API group. A deeper layer entry replaces the inherited one, and a tombstone hides it without editing the parent file | [Access](Access) |
| `<client>.secret` | `config/api.json` | The stored SHA-256 hex digest, never the raw secret. `d2 api add --secret` hashes before storing | [Access](Access) |
| `<client>.ajax` | `config/api.json` | The exact saved Ajax routes that group may call. Blank, duplicate and non-`/ajax` routes are dropped on read | [Access](Access) |
| `<client>.disabled` | `config/api.json` | True drops the entry from the registry; JSON `false`, `0` or `"no"` keeps the key visible | [Namespacing](Namespacing) |
| `<client>._disabled` | `config/api.json` | The same flag under its underscored name | [Namespacing](Namespacing) |

## config/routes.json

Two schemas stand, and one file must not mix them: a file carrying
both flat custom-path keys and typed sections is refused by name.
In either schema a custom path is reached only where no dispatcher
pattern matches at all, a handler 404 never falling through.

### The flat schema

Public custom paths as keys. A non-`version` key that does not start
with `/` is refused, an entry object may carry only `to` and `type`,
and two paths claiming the same target in one file are refused as a
duplicate.

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `/<custom-path>` | `config/routes.json`, skills included | A canonical custom path. Its value is either one smart local route string such as `/app/learn.ai`, or the object below. Targets must be `/ajax/`, `/app/`, `/js/`, `/css/` or `/others/`, with a non-empty target after the kind | [Namespacing](Namespacing) |
| `<path>.to` | `config/routes.json` | The smart local route the custom path points at, a non-empty string | [Namespacing](Namespacing) |
| `<path>.type` | `config/routes.json` | Optional response type, a non-empty scalar, effective only on a skill-owned route: a skill Ajax route defaults to `json`, and `html`, `text` or a raw mime type also work, unless the request carries its own `type` - that request-level override is Ajax only. A static asset never reads a request `type`: this flat schema refuses `type` for app, js and css targets, so beside Ajax only an `/others/` target may declare one, and a served skill `others` asset uses that configured type even where the request carries `?type=...`, or the kind and extension type where none stands; the configured type belongs to a served skill asset only, so where the skill asset is missing and a runtime asset of the same name answers instead it is dropped and the type is inferred from the runtime asset's kind and extension. A runtime-level route is re-dispatched to its smart path without the configured type, so a runtime Ajax alias to a normal saved handler answers `text/plain` unless the request sets `type`, while a runtime static alias still ignores a request `type` and the smart path's own skill metadata, where it lands on a skill asset, or its kind and extension decides | [Namespacing](Namespacing) |

A flat file may also carry `version`. It is accepted, ignored and not
validated there - any value stands - which is not true of the typed
schema below. A flat file cannot express route aliases at all.

### The typed schema

The same routes, grouped by kind, and the only schema that can give a
route aliases. Any top-level key other than `version`, `app`, `ajax`,
`js`, `css` and `others` is refused by name, each kind present must be
an object, and a kind left out reads as empty.

```json
{
  "version": 1,
  "app": {
    "learn.ai": { "path": "/learn", "aliases": ["/study", "/ai"] }
  },
  "ajax": {
    "weather": { "path": "/weather.json", "type": "json" }
  }
}
```

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `version` | A typed `config/routes.json` | Optional; where it stands it must be `1`, and any other value is refused. Contrast the flat schema, where it is accepted and ignored | [Namespacing](Namespacing) |
| `app` | A typed `config/routes.json` | Object of app route id to entry, below | [Namespacing](Namespacing) |
| `ajax` | A typed `config/routes.json` | Object of saved Ajax file to entry | [Namespacing](Namespacing) |
| `js` | A typed `config/routes.json` | Object of JavaScript file to entry | [Namespacing](Namespacing) |
| `css` | A typed `config/routes.json` | Object of CSS file to entry | [Namespacing](Namespacing) |
| `others` | A typed `config/routes.json` | Object of other public file to entry | [Namespacing](Namespacing) |
| `<kind>.<target>` | A typed `config/routes.json` | One route entry, keyed by its target: a route id for `app`, an Ajax file for `ajax`, a file for the rest. The entry must be an object | [Namespacing](Namespacing) |
| `<kind>.<target>.path` | A typed entry | Required. The canonical custom path, and it must start with `/` | [Namespacing](Namespacing) |
| `<kind>.<target>.aliases` | A typed entry | Optional array of further custom paths for the same target, each starting with `/`; blank entries are dropped. Aliases exist only here - no flat file can express them | [Namespacing](Namespacing) |
| `<kind>.<target>.type` | A typed entry | Optional response type, a non-empty scalar where it stands. Note the asymmetry with the flat schema: a typed entry refuses `type` only for `app`, where a flat file refuses it for app, js and css targets alike. | [Namespacing](Namespacing) |

## Environment files and skill metadata

`.env` keys are your own: explicit `KEY=VALUE` lines, one per line.
There is no `export` prefix - a line starting `export KEY=...` is not
a `KEY=VALUE` line and the file is refused by file and line - and a
key is letters, digits and underscores, not starting with a digit.
Comment forms are a whole line starting `#`, a whole line starting
`//`, and a `/*` to `*/` block where `/*` starts the trimmed line, which may run over several lines; an
unterminated block refuses the file. A comment is whole-line or block
only, so a `#` inside a value is part of the value. One exception
cuts through the block form: an include directive is recognised
before comment state is checked, so a `# include <foo>` line between
`/*` and `*/` still executes. A block comment cannot disable an
include; remove the line, or break the directive's shape, to turn
one off. Values expand a
leading `~` (only before `/` or alone, and only where `HOME` stands),
`$NAME`, `${NAME}`, `${NAME:-default}` where the name is unset or
empty, plain `${Func()}`, and `${Func():-default}`, a static Perl function call with the
same default rule. Quotes are not stripped: `KEY="x"` sets the value
with its quotes standing. `.env.pl` is run directly and may set the
environment programmatically. Values exported by the invoking shell
have the highest precedence and no file can replace them, with one
exception in kind: `PERL5LIB` is a path list, so an inherited value
is merged with what the files set rather than replacing the file
value outright. When precedence is settled depends on the load.
In an ordinary file-list load - the runtime layers, and the skill `cli/` layers -
shell values are restored only after every file in that load has
run, so expansion inside the files sees the file values. With the
shell exporting `TOKEN` as `shell`, an earlier file setting it to
`file` and a later file setting `Y=${TOKEN}`, the result is `TOKEN`
as `shell` and `Y` as `file` - a dependent value can carry a file
value the plain key itself never keeps. The skill root chain is
different: shell values are restored after each file there, not at
the end of the chain, so a parent skill setting `TOKEN` to `file`
and a nested skill setting `Y=${TOKEN}` gives `Y` as `shell` where
the shell exports `TOKEN`. Do not carry the file-list result into
the skill chain, or the other way round. See [EnvFiles](EnvFiles).

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `VERSION` | A skill root `.env` | The skill version metadata. A local skill source needs a `.env` declaring `VERSION=...` or the install is rejected, and installs report the version before and after | [Skills](Skills) |
| `<prefix>_<KEY>` cumulative aliases | Nested skill `.env` files | Generated, never authored: when a deeper prefixed skill layer overwrites ANY key an earlier prefixed layer set, the parent value is preserved under its cumulative alias, such as `foo_VERSION` and `foo_bar_VERSION`, before the leaf value becomes the plain key. VERSION is only the usual example, and a key first set by the root, unprefixed layer gets no alias at all - a skill layer replaces it silently | [EnvFiles](EnvFiles) |
| `# include <skill.path>` | A `.env` file | A directive, not a comment, recognised before comments are stripped: it pulls that skill's own `.env` and `.env.pl` in by dotted name rather than by layer position. The values land namespaced as `<NS>__<KEY>`, the dotted path upper-cased with single underscores, so `foo.bar` setting `TOKEN` arrives as `FOO_BAR__TOKEN` and replaces nothing plain. Only added or changed keys are namespaced, though: where the shell already exports `TOKEN`, the nested load restores the shell value before its overlay is computed, the key reads as unchanged and no `FOO_BAR__TOKEN` is created at all; an included value identical to the one already standing is omitted the same way. The namespace is created where the key is absent from the inherited environment, or the include genuinely changes it | [EnvFiles](EnvFiles) |
| `# include <skill.path.*>` | A `.env` file | The same, for that skill plus every sub-skill nested under it. The `.env.pl` counterpart is `env->include('foo.bar')` and `env->include('foo.bar.*')` | [Embedding](Embedding) |

## Saved page directives

A bookmark is one plain-text file per page inside the dashboards
folder: `dashboards/<id>` under a runtime layer, the file name
normally the page id itself with no suffix added (`dashboards/hello`
is the page `hello`, served at `/app/hello`; a skill carries its own
bookmarks at `<skill>/dashboards/<id>`). The file name, the
`BOOKMARK:` section and the route id are not forced to agree - a
differing `BOOKMARK:` wins on load, a named editor POST saves that
other id, skill loading forces the skill id, `d2 page save` forces
the command-line id - and ids may be nested and dotted, found
recursively, symlinked pages refused and unlisted.
`DEVELOPER_DASHBOARD_BOOKMARKS` overrides the dashboards roots alone,
collapsing the layered saved dashboards to one created directory; it
moves no runtime root. Layered roots are searched deepest first and
saving always writes the deepest active root, so editing an
inherited page shadows it, and a skill editor POST is not saved. The
canonical form is `NAME: body` sections separated by the long
separator line, a single section needing no separator, names case
insensitive, a standalone `---` also breaking a section, unknown and
prose chunks dropped and repeats last-wins, and a heading form
(`=== NAME ===`) is read too; saving always writes the separator
form back, lossily. Parsing the file gives the one page document
everything else works on - `ICON:` as its icon, `HEAD:` as its head
fragment, each `CODE<n>:` as one code block - but file, editor and
document can diverge: three parsers stand, the product parser, the
editor JavaScript and the rail. The canonical form with ordinary
unpadded CODE suffixes from `CODE1` to `CODE9999` reads the same in all
three; a canonical page carrying `CODE0`, a suffix above `CODE9999`
or `CODE01` does not - the product parser accepts them all, while the
section list and guide summary list and count neither zero nor
anything above `CODE9999`, and carry a padded spelling as one entry
per number under its canonical label. The full format, with an example file, the
lossy save, Tab seeding and the rail, stands in [Formats](Formats).
These are the fixed directives, in canonical emit order, DESCRIPTION
beside NOTE; the rail always lists TITLE, ICON, HEAD, BOOKMARK, NOTE,
STASH, HTML, CODE1 and never DESCRIPTION.

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `TITLE:` | A saved page in `dashboards/` | The HTML title element, the editor top bar and the rail line; put `[% title %]` in `HTML:` to show it in the body too | [Pages](Pages) |
| `ICON:` | A saved page | The page icon name, stored and written back, exposed to Template Toolkit from `meta.icon` - show it escaped as `[% icon \| html %]`, because a request parameter named `icon` can shadow the value on disk for that request and Template Toolkit output is unescaped by default; never put the bare value in HTML, an attribute or a URL, and html escaping does not validate a URL. Backed by no icon vocabulary; nothing shows it unasked. The rail always lists the section; a missing entry is clickable to add it, Tab never creates it | [Pages](Pages) |
| `HEAD:` | A saved page | Arbitrary trusted raw HTML inside the rendered head element, after the title TITLE emits, never Template Toolkit rendered. Do not place untrusted or user-supplied text there. Where missing, its section-list entry is clickable, as a missing ICON entry is, name underlined: click to add it. Tab never seeds it | [Pages](Pages) |
| `BOOKMARK:` | A saved page | The page id, winning over a differing file name on load. Posting a document with `BOOKMARK: some-id` in the body through the root editor saves it so `/app/some-id` resolves at once, editor enabled and id valid; a query-string instruction is run, not saved | [Pages](Pages) |
| `NOTE:` | A saved page | The page description, escaped and rendered above the body where non-empty - visible, not a private comment | [Pages](Pages) |
| `DESCRIPTION` | A saved page in the heading form (`=== DESCRIPTION ===`) only | The page description under its other name. The separator-line form does not recognise it - there, `NOTE:` is the only spelling - and where a heading-form page carries both, `NOTE` wins, even where `NOTE` is empty | [Pages](Pages) |
| `STASH:` | A saved page | The page state, readable in templates as `stash`. A body beginning `{` or `[` is forced through JSON, saving always writes sorted unquoted keys so a spaced or dashed JSON key can reparse empty, and web request parameters merge over it for that request; see [Formats](Formats) | [Pages](Pages) |
| `HTML:` | A saved page | The body, with Template Toolkit placeholders preserved in source and edit views | [Pages](Pages) |
| `CODE<n>:` | A saved page | Code blocks, ordered numerically and run before template rendering against one shared stash. A standalone `---` line is a section break. There is no cap at 1000 in either parser: any `CODE` followed by digits is accepted, `CODE9999:` included, in the separator form and the heading form alike, so `CODE1001:` and beyond run in numeric order like the rest, for every suffix Perl can represent exactly as a number. The order is a Perl numeric comparison, so two enormous suffixes past that exact range can compare equal and their relative order is then unspecified; no real page needs suffixes anywhere near that size. Equal suffixes tie at ordinary sizes too: `CODE1` and `CODE01` are both accepted, both compare as 1, and there is no tie-breaker, so their relative order is unspecified - use one spelling per number and never depend on the order of a tie. The editor list is narrower than the parsers, and 1000 is not its boundary either: the fixed section list ends at `CODE1`, and the rail and the guide summary then list the `CODE2`-upward sections to the highest listed number on the page, `CODE1001` included, gaps below that highest included and nothing invented above it; 1000 is only the end of the declared legacy key list (`CODE0` to `CODE1000`), which neither parser nor the editor uses as a gate. Ten or fewer missing `CODE2`-upward numbers in total each carry their own entry; beyond ten each contiguous run collapses to one range entry, a singleton staying single, and only beyond ten does the summary give the gap total with the runs; ten or fewer such gaps are named one by one there, with no CODE gap total and no range. The ten and that total both exclude `CODE1`, always its own fixed-list entry present or missing and named separately in the summary where missing, the census starting at `CODE2`, so `CODE12` alone lists `CODE2` to `CODE11` one by one beside the missing `CODE1`. `CODE9999` is the named maximum there: `CODE0` and anything above `CODE9999` are unlisted and uncounted, however spelled. Zero-padded spellings are one entry per number under the canonical label, so a page whose only code section is `CODE01:` shows `CODE1` with its real state. Do not hand-add an unpadded block for a number a padded section already uses - that creates the tie above, with no defined order. Rename the padded section to its unpadded spelling instead. The gaps are arithmetic over the numbers present, never a scan up to the highest suffix, so a huge suffix no longer holds the rail or the summary | [Pages](Pages) |

The prompt has no configuration keys. `d2 ps1` is shaped by its own
options and by the environment variables in the environment
reference, and no `prompt` domain is read from `config.json`.

## Effective but unsupported

Two places pass a hand-written object through whole, so keys the
runtime owns can be written in configuration and are read today. They
are named here because a key that works by accident is worse than one
refused by name: none of them is a supported interface, none is
validated as configuration, and any of them may be refused or ignored
in a later release without a migration. Do not build on them.

A provider `page.meta` object is passed through whole. Its `icon`,
`head` and `codes` are not in this section at all: they are the
bookmark document's own `ICON:`, `HEAD:` and `CODE<n>:` sections in
document shape, above, and a provider `page` is that same document
given as an object. Of the runtime keys beside them, six have a
consumer on some provider path, each narrow: `edit_route` and
`source_route` can appear in the page chrome, and any one truthy
route key replaces all the route defaults, the missing ones becoming
empty; `skill_path` and `skill_layers` are genuinely read for include
roots, code library roots and the skill environment;
`skill_route_id` only suppresses navigation where it begins `nav/`;
`request_context` is overwritten on the web paths and can supply the
current page on the command line. The rest have no consumer on a
normal provider path, whatever an earlier draft of this page claimed:
`raw_instruction`, `render_route` (provider rendering forces render
mode and suppresses the Play link), `form_action` (editor only,
unreachable for a provider-only page), `skill_name` (read only where
the source is exactly skill), `source_format` and `raw_url`;
`runtime_outputs` and `runtime_errors` are overwritten. The whole
page hash stands in Template Toolkit, so a template can print any of
them - template-visible is not a control.

A top-level `_<name>` object is the same kind of accident: skill
fragments merge in under that shape and the menu projection reads
every `_<anything>` object's collectors as skill collectors, so a
hand-written `_foo` injects menu collectors and can override a real
skill's fragment. Unsupported.

A collector `indicator` object is likewise spread whole into the
stored indicator record. Beyond the supported indicator keys above,
the state keys a configured value can reach are `stale`,
`updated_at`, `terminal_capture_seq`, `terminal_capture_domain`,
`terminal_capture_marker`, `_preserve_existing_fields`, `write_seq`
and `write_domain` - freshness, times, terminal capture identity,
the store's own preserve list and its write number. Writing them in
configuration forges that state, and whether the forgery takes
depends on the path. A sync writes only where its fixed comparison
list says a write is needed, and that list holds none of these keys,
so injection alone never lands on a sync and a `macmenu` or `stale`
change alone does not re-sync; where a write does happen, an existing
live value replaces the configured one for the preserved fields. A
run passes the candidate whole: a configured `updated_at` of 1 can
survive a successful run and the indicator still reads as stale, a
configured `_preserve_existing_fields` array controls which live
fields the run write preserves, configured `write_seq` and
`write_domain` persist where no number could be allocated and none
stood, and the post-run write deletes all three terminal capture
keys and replaces them only from the committed capture.
`stopped_at` is not among them: every read of it is the collector
status record, never the indicator record, so a configured value is
spread in and read by nothing. Unsupported, all of it.

## System menu settings, in Perl

The system menu a Perl program builds through
`Developer::Dashboard::System::Menu` is an API, not a configuration
file, and its module page is the reference; the settings are named
here so the two surfaces are not confused. An item allows exactly
`name` and `icon` (both required, name non-empty and unique in the
tree), `click` or `menu` (never both), `click_stay`, `hint` and
`detail`; any other key is refused by name. `click_stay` must be `0`
or `1` and keeps the menu open after a click; a menu given as an
object rather than a plain list may carry `click_stay` beside its
`items`, as the default its items inherit. `hint` is the hover text
and `detail` the full text behind it, both plain scalars where they
stand. This is the programmatic menu; which collectors appear in the
macOS menu bar is `indicator.macmenu` above, and no configuration key
sets a hint, a detail or `click_stay`.

## What is not configuration

State the program writes is not listed as keys here: collector job, status
and loop records, indicator records, web state, sessions, helper users, ask
transcripts. Their locations are in the file
layout. Command line options are in [CLI-Reference](CLI-Reference) and
[CLI-Commands](CLI-Commands); the module view is in
[API-Reference](API-Reference) and [Perl-Modules](Perl-Modules); the shape
behind the layers is in [Architecture](Architecture) and
[All-Functionality](All-Functionality). Common questions are in [FAQ](FAQ),
first steps in [Installation](Installation), [First-Run](First-Run) and the
[Manual](Manual), embedding in [Embedding](Embedding), and contributing in
[Contributing](Contributing).
