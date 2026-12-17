<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
# Configuration Reference

Documented configuration keys, in tables. Keys with no documented
user meaning are not listed. Secret values are never shown here, only
key names.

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
| `config/routes.json` | Every runtime layer and every skill root | Canonical custom paths for app, Ajax, JavaScript, CSS and other public routes. Custom paths are fallback only, after the smart routes miss | [Namespacing](Namespacing) |
| `config/docker/<service>/` | Runtime layers and skill roots | `compose.yml`, optional `development.compose.yml`, and the `develop.yml` and `disabled.yml` markers | [Docker](Docker) |
| `config/auth/users/<name>.json` | The writable runtime layer's `config/` | Helper user records written by the program. Not a hand-edited schema, and no key of it is listed here | [Access](Access) |
| `.env` and `.env.pl` | Plain directories, runtime layers, skill roots and skill `cli/` | Layered environment values. Keys are your own, apart from the skill `VERSION` below | [EnvFiles](EnvFiles) |
| `cpanfile` | A runtime layer root, or a skill root | Perl dependencies. `d2 cpan` appends `requires` lines to the active runtime layer's `cpanfile` and installs into its `local/` tree | [Runtime](Runtime) |
| `ddfile` | The home runtime root, a skill root, or the directory `d2 skills install --ddfile` runs in | One skill source per line, installed into the home-layer skills root | [Skills](Skills) |
| `ddfile.local` | A skill root, or the current directory | Dependent skills installed into a private nested `skills/` tree | [Skills](Skills) |
| `aptfile`, `apkfile`, `dnfile`, `wingetfile`, `brewfile` | A skill root | System package lists for Debian-family, Alpine, Fedora, Windows and macOS hosts. `wingetfile` lines are exact winget package ids, installed one by one on Windows only; see [Formats](Formats) | [Skills](Skills) |
| `package.json`, `requirements.txt`, `cpanfile.local`, `Makefile`, `dockerfile` | A skill root | Node, Python, skill-local Perl, make and Docker dependency steps, in that install order | [Skills](Skills) |
| `compose.yml`, `compose.yaml`, `docker-compose.yml`, `docker-compose.yaml` | The invocation directory | The local Compose base stack, when present | [Docker](Docker) |
| `.disabled` | A skill root | Marker file. Its presence disables the skill | [Skills](Skills) |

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
| `watchdog` | `config.json` | Collector watchdog tunables. Each key returns nothing when unset or invalid, so the environment variable, which is checked first, and then the built-in default decide | [Collectors](Collectors) |
| `_<repo-name>` | The merged view only, never written by hand | Where a skill's whole `config/config.json` is merged into the effective config | [Skills](Skills) |

## web

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `web.host` | `config.json` | Bind host. The default web bind is `127.0.0.1`; a wider bind happens only when a host is explicitly configured. The WebSocket server binds the same host | [Access](Access) |
| `web.port` | `config.json` | Web port, `7890` by default | [Runtime](Runtime) |
| `web.websocket_port` | `config.json` | The stream server port, read through the same web settings as the web port. Unset, it defaults to `7531` | [WebSocket](WebSocket) |
| `web.workers` | `config.json` | Worker count, `1` when unset or unusable | [Runtime](Runtime) |
| `web.ssl` | `config.json` | The persisted SSL flag. With SSL on, the loopback-admin shortcut is disabled and every browser client needs a helper login | [Features](Features) |
| `web.no_editor` | `config.json` | The persisted read-only browser flag set by `d2 serve --no-editor` and cleared by `--editor` | [Features](Features) |
| `web.ssl_subject_alt_names` | `config.json` | Extra names or IPs in the generated self-signed certificate, beyond `localhost`, `127.0.0.1`, `::1` and a concrete bind host. A loopback request with one of these hostnames is also local admin | [Features](Features) |
| `web.ssl_validity_days` | `config.json` | How long a generated self-signed certificate is valid, defaulting to 365 when unset or unusable, and deliberately not capped | [Security](Security) |
| `web.ssl_warn_days` | `config.json` | The window, default 30 days, inside which `d2 doctor` warns that the active certificate is near expiry; past expiry it reports a failure instead | [Security](Security) |

## watchdog

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `watchdog.restart_limit` | `config.json` | Collector watchdog restart limit. The matching environment variable takes precedence; the built-in default is 3 | [Collectors](Collectors) |
| `watchdog.restart_window_seconds` | `config.json` | The restart-tracking window in seconds. Environment first, then this key, then 300 | [Collectors](Collectors) |
| `watchdog.stall_grace_seconds` | `config.json` | The stall grace period in seconds. Environment first, then this key, then 10 | [Collectors](Collectors) |

## Aliases

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `path_aliases.<name>` | `config.json`, skills included | A directory path string, or the metadata object below. Collector `cwd` and the path commands resolve these names, and config aliases beat skill `Folder.pm` aliases | [Collectors](Collectors) |
| `file_aliases.<name>` | `config.json`, skills included | A file path string, or the metadata object below | [Namespacing](Namespacing) |
| `<alias>.path` | A metadata alias entry | The path itself, when the alias was saved with lazy creation | [Namespacing](Namespacing) |
| `<alias>.create` | A metadata alias entry | Create the missing target on first resolution: a directory for a path alias, only the parent directory for a file alias. An alias saved without it reads back exactly as a bare string | [Namespacing](Namespacing) |
| `<alias>.mode` | A metadata alias entry | The mode stored beside `create`; the code applies it as an octal mode to a directory it has just created | [Namespacing](Namespacing) |

## collectors entries

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `collectors[].name` | `config.json`, skills included | The identity entries merge by, and the indicator name when `indicator.name` is omitted. Defining `housekeeper` overrides the built-in while inheriting its `code` and `cwd` | [Collectors](Collectors) |
| `collectors[].command` | `config.json` | A shell command string run through the native platform shell: `sh -lc` on Unix-like systems, PowerShell on Windows | [Collectors](Collectors) |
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

Collector indicators follow the exit code automatically: `0` stores `ok`,
any non-zero code stores `error`, and a collector that has produced no real
output appears as missing. Those are state, not configuration.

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

The schema is flat: public custom paths as keys.

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `/<custom-path>` | `config/routes.json`, skills included | A canonical custom path. Its value is either one smart local route string such as `/app/learn.ai`, or the object below. Targets must be `/ajax/`, `/app/`, `/js/`, `/css/` or `/others/` | [Namespacing](Namespacing) |
| `<path>.to` | `config/routes.json` | The smart local route the custom path points at | [Namespacing](Namespacing) |
| `<path>.type` | `config/routes.json` | Optional response type. Ajax custom routes default to `json`; `html`, `text` or a raw mime type also work. The code refuses `type` for app, js and css targets | [Namespacing](Namespacing) |

## Environment files and skill metadata

`.env` keys are your own: explicit `KEY=VALUE` lines, with leading `~`,
`$NAME`, `${NAME:-default}` and static Perl function expansion. `.env.pl` is
run directly and may set the environment programmatically. Values exported by
the invoking shell have the highest precedence and no file can replace them.
See [EnvFiles](EnvFiles).

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `VERSION` | A skill root `.env` | The skill version metadata. A local skill source needs a `.env` declaring `VERSION=...` or the install is rejected, and installs report the version before and after | [Skills](Skills) |
| `<skill>_VERSION` and other cumulative aliases | Nested skill `.env` files | When a deeper nested skill overrides a key, the parent value is preserved under its cumulative alias, such as `foo_VERSION` and `foo_bar_VERSION`, before the leaf value becomes the plain key | [EnvFiles](EnvFiles) |

## Saved page directives

Bookmark documents use the separator-line format. These are the fixed
directives, in the order the editor rail emits them.

| Key | Where | Meaning documented | Page |
| --- | --- | --- | --- |
| `TITLE:` | A saved page in `dashboards/` | Populates the HTML title element only; put `[% title %]` in `HTML:` to show it in the body | [Pages](Pages) |
| `ICON:` | A saved page | The page icon, listed in the editor rail | [Pages](Pages) |
| `HEAD:` | A saved page | Trusted raw HTML inside the rendered head element. Do not place untrusted or user-supplied text there. Tab never seeds it | [Pages](Pages) |
| `BOOKMARK:` | A saved page | The page id. Posting a document with `BOOKMARK: some-id` through the root editor saves it so `/app/some-id` resolves at once | [Pages](Pages) |
| `NOTE:` | A saved page | The page description | [Pages](Pages) |
| `STASH:` | A saved page | The page state, readable in templates as `stash` | [Pages](Pages) |
| `HTML:` | A saved page | The body, with Template Toolkit placeholders preserved in source and edit views | [Pages](Pages) |
| `CODE0:` to `CODE1000:` | A saved page | Code blocks, ordered numerically and run before template rendering against one shared stash. A standalone `---` line is a section break | [Pages](Pages) |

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
