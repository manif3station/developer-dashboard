<!-- verified-at: 413db3b919bfe2d4adf488d94d43397033caefbd -->
<!-- routes and features rows re-read at master cdf579729e1ebc447b4efce60ac4f194222feaa3, the base of the documentation branch carrying them; the page stamp above stands, because this index carries rows from several classes and the others were not re-verified in that pass. It moves when every class on it has been. -->
<!-- partial pass at master 7ef67dbab30035a5a73d90f3f4f1f64bd7666dae: the Doctor row and the temp steward clause of the cross-platform runtime row only; the page stamp above stands, because the rest of this index was not re-verified in that pass. -->
# All Functionality

The documented features from the feature reference, the manual and the
guides, grouped by area. This is an index, not a promise that nothing
else exists: each row is short on purpose, and the linked page is the
full account, with the commands, options and limits. The auditable unit
lists behind this index - every HTTP route-table entry, WebSocket form,
named view, picture and named exclusion - stand in `docs/coverage/` in the
repository; no single summed feature number is claimed.

## Install and first run

| Feature | What it does | Page |
| --- | --- | --- |
| Streamed Unix installer | Bootstraps a blank Alpine, Debian, Ubuntu, Fedora or macOS machine: system prerequisites, user-local Perl, the dashboard, shell integration, `d2 init` | [Installation](Installation) |
| Streamed Windows installer | Installs Git and Node.js where missing and Strawberry Perl only where no `perl.exe` or `perl` is found on `PATH` - `Get-Command` alone, any version on `PATH` accepted unchecked, off `PATH` absent, a Node without `npm` or `npx` thrown rather than completed; winget primary with no architecture argument, the vendor MSI only as fallback - then the dashboard, its runtime and the PowerShell profile block | [Installation](Installation) |
| Checkout and tarball install | Unix: `./install.sh` from a checkout or tarball installs that checkout by default. Windows: `install.ps1` clones current GitHub `master` by default even from a checkout; name a particular checkout in `DD_INSTALL_CPAN_TARGET` to install it | [Installation](Installation) |
| CPAN install | `cpanm --no-wget --notest Developer::Dashboard` | [Installation](Installation) |
| Perl floor handling | Distribution floor 5.40.0; Unix bootstrap accepts 5.40.5 and up, with an isolated perlbrew fallback on Linux only and a named error on macOS | [Installation](Installation) |
| `d2 init` | Creates the runtime and reports where it lives; re-running keeps config and user pages and refreshes managed helpers | [First-Run](First-Run) |
| Built-in provider pages | `system-status` and `project-context`, generated when resolved. No starter pages are seeded as files, and there is no shipped seeded-pages directory | [Pages](Pages) |
| Docker image definition | Three Dockerfiles in the tree, one of them a product image (`.github/docker/Dockerfile`), its comment naming `linux/amd64` and `linux/arm64`, with a `DIST_VERSION` build argument and port 7890; `.clusterfuzzlite/Dockerfile` and `integration/blank-env/Dockerfile` are test harnesses. No workflow in this tree builds or publishes the product image, so no registry, published target or tag is claimed here | [Docker](Docker) |
| `d2 upgrade [--dry-run]` | Explicit self-upgrade through the canonical installer; `--dry-run` prints what would run | [Upgrading-and-Diagnostics](Upgrading-and-Diagnostics) |
| `d2 version` | Prints the version; help through `d2 version --help` | [Namespacing](Namespacing) |

## Pages and the browser

| Feature | What it does | Page |
| --- | --- | --- |
| Browser interface | Pages, status, editing and helper access. A fresh runtime defaults to loopback `127.0.0.1:7890`, but the saved host and port then win, and every serve saves them, so a one-off wide bind persists; `serve workers N` on a stopped dashboard starts on `0.0.0.0:7890` by default, saved host and port ignored, saved SSL reloaded by the background child - see Runtime lifecycle. 25 route-table entries, methods and resolutions per entry, plus the named surfaces around them, listed in `docs/coverage/routes-features.md` | [Features](Features) |
| Saved pages | `page new`, `save`, `list`, `show`, `render`, `source`, `urls`; render uses the same runtime path as the browser | [Pages](Pages) |
| Separator-line documents | TITLE, ICON, HEAD, BOOKMARK, NOTE, STASH, HTML, CODE followed by any digits, CODE9999 included | [Pages](Pages) |
| Editor Workspace | Section rail with true states, blocks in the centre, guidance panel; stacks in one column at 900px and narrower | [Pages](Pages) |
| Block editing | One visible block per section, Tab seeds the next, `:---` expands, syntax-highlighted overlay stays aligned | [Pages](Pages) |
| Editor auto-save and Play | State machine, not a timer race: leaving the form schedules an autosave, Play/Save cancels that timer and takes the edit once; only a structured ack under `application/json` whole (`saved` 1, stored `id`, same-origin `/app/` `play_url`) counts as saved, explicit 4xx stored nothing, network/timeout (30s fetch abort) leaves disk unknown, failure alerted, expired session named, navigation bounded at 60s with a notice, Play buttons named "Open the rendered page"; with the editor on skill autosave plain 409 and skill edit 409 into the editor typed whole (editor-enabled only; edit-mode post under no-editor 403); edit and source execute nothing, a bad or contradicted mode beside an instruction is plain 400 `Invalid mode` before anything is saved or run. No server revision/sequence yet - concurrent tabs or a hung carrier can end last-to-land wins silently; with the editor on a refused direct form answers the editor standing (that plain mode 400 excepted; under no-editor an accepted instruction post is 403, no editor/no page) and a Play rename 303s to the stored page. No keyboard shortcut beyond Tab and `:---`, Ctrl-S included | [Pages](Pages) |
| Template Toolkit rendering | `[% title %]`, `[% stash.foo %]`, `env.current_page`; raw placeholders survive edit and source views | [Pages](Pages) |
| CODE blocks | Run before rendering, feed the stash, dump returned hashes and arrays, share one clean sandpit per run | [Pages](Pages) |
| `hide` helper | Suppresses a Perl return value without discarding printed STDOUT | [Pages](Pages) |
| HEAD section | Trusted raw HTML inside the document head, added from the rail, never seeded by Tab | [Pages](Pages) |
| Template includes | Skill-aware `INCLUDE`, beside the dashboard or by explicit runtime skill path | [Pages](Pages) |
| Shared nav fragments | `nav/*.tt` from every layer and skill, sorted, above every non-nav page; deeper layer replaces the same id | [Features](Features) |
| Index as home | A saved `index` makes `/` redirect to `/app/index`; without one, `/` opens the free-form editor | [Features](Features) |
| Unknown route editor | `/app/foobar` opens the editor with a prefilled blank bookmark, not a 404 | [Features](Features) |
| URL bookmarks | A bookmark that is an HTTP(S) URL redirects with the query string; a local route is forwarded inside the dashboard | [Pages](Pages) |
| Actions | Configured page actions with working directory, environment and timeout; `d2 action run` | [Pages](Pages) |
| Transient pages | `page encode` and `decode` for CLI workflows; browser execution off by default | [Namespacing](Namespacing) |
| Saved Ajax handlers | The `Ajax` helper stores code and emits a stable `/ajax/...` endpoint; real process, streamed output, autoflush | [Namespacing](Namespacing) |
| Ajax singletons | `singleton => 'NAME'`; a refresh replaces the older worker, tab close cleans up, stop and restart end them | [Namespacing](Namespacing) |
| Page data helpers | `fetch_value()`, `stream_value()`, `stream_data()` bind Ajax endpoints into DOM targets, text, JSON or HTML | [Namespacing](Namespacing) |
| Custom routes | `config/routes.json` publishes canonical paths for pages, Ajax, JavaScript, CSS and other assets | [Namespacing](Namespacing) |
| Smart routes | Longest-prefix `/app`, `/ajax`, `/js`, `/css`, `/others` for runtime, skill and nested-skill content | [Namespacing](Namespacing) |
| Static assets | Skill assets are considered only on a skill-prefixed path, where an existing one beats the runtime tree; a plain `/js/app.js` searches no skill. Otherwise runtime, dashboards and home roots; the bundled jQuery and `websocket.js` win over a runtime file of the exact same name, the favicon is overridable | [Namespacing](Namespacing) |
| Top chrome | Share and source links, status strip, username, host or IP link, live date-time | [Access](Access) |
| Read-only mode | `serve --no-editor` hides Share, Play and View Source, blocks editor, source and save routes, persists | [Features](Features) |
| No-indicators mode | `serve --no-indicators` clears the top-right chrome only, persists | [Features](Features) |
| Heading-section pages | A saved file may use `=== NAME ===` sections, `DESCRIPTION` for `NOTE` included; saving writes the canonical separator form back | [Namespacing](Namespacing) |
| Legacy JSON pages | A `.json` page file is migrated to the canonical file on init and the page commands, and `d2 page save` accepts JSON on standard input | [Namespacing](Namespacing) |
| CODE block helpers | `stash`, `hide`, `void`, `stop`, `params`, `zip`, `unzip` and `acmdx`, beside `Ajax` | [Namespacing](Namespacing) |
| Browser page helpers | 12 globals on every rendered page, `fetch_value`, `stream_value`, `stream_data`, `set_chain_value`, `ready` and `window.configs` among them; `ready_status` is a bare empty object nothing reads or writes, not a contract | [Namespacing](Namespacing) |
| Compatibility asset shims | `/marked.min.js` and `/tiff.min.js` define do-nothing stand-ins only where none stands, and `/loading.webp` answers an empty body; none is the real library or image | [HTTP-API](HTTP-API) |
| Visible render errors | A dying CODE block, block STDERR and any Template Toolkit failure - syntax, a missing include, a method or eval that died inside the template - each show a `runtime-error` block on a page that still renders, not raw source | [Features](Features) |

## Access and security

| Feature | What it does | Page |
| --- | --- | --- |
| Local admin | Loopback origin with a loopback host, or a listed alias, needs no password | [Access](Access) |
| Helper logins | Explicit accounts for shared or forwarded access; login keeps the requested path and query | [Access](Access) |
| Outsider default | On an authorised route, `401` with an empty body and no login form until a helper user exists; not every path - the favicon, logout, a login POST, cross-site, machine API, framework 404 and 405 and the SSL redirect can each answer otherwise, with the qualifications in HTTP-API | [Access](Access) |
| Helper sessions | File-backed, bound to the remote address, expiring, and judged against the account every request; logout ends that one session and keeps the account; rotation, removal and username reuse cut issued sessions, live WebSocket included | [Access](Access) |
| Session revocation | `d2 auth revoke-sessions <username>` or `--all` (revoke is an accepted alias); `-- <username>` targets a literal reserved name; password unchanged, unknown or invalid user an error; incomplete `list-sessions` inventory fails and output shows username, expiry and an 8-character id prefix only | [Access](Access) |
| Password storage | PBKDF2-HMAC-SHA256, 210,000 iterations, native OpenSSL where available, same format either way | [Features](Features) |
| Cross-site checks | Origin or Referer on state-changing requests, and `Sec-Fetch-Site` on every method the check reaches, before trust tiers; where a Host stands a trusted local alias counts only on its effective port, so another localhost port is foreign - not one choke point over everything: the SSL redirect, the framework 404 and 405 and the served GET favicon precede or bypass it | [Access](Access) |
| HTTPS | `serve --ssl` with a generated self-signed certificate, SAN profile from host and config, HTTP redirected, older certs rotated; POSIX backend teardown bounded - TERM, five seconds grace, KILL, five seconds confirming, verified group only, survivor warned by id | [Features](Features) |
| API keys | `d2 api` list, add and remove groups; raw secret hashed, exact routes, child-layer tombstones, `-o json` | [Access](Access) |
| Machine auth | `X-DD-API-Key` and `X-DD-API-Secret` on registered Ajax routes; wrong credentials get `403` JSON | [Namespacing](Namespacing) |
| Transient URL policy | Token and atoken browser execution `403` unless `DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS` is on | [Namespacing](Namespacing) |
| Logout | `/logout` deletes only the presented session and keeps the account, expires the cookie, and redirects by tier after checked deletion | [HTTP-API](HTTP-API) |
| Password rotation | `d2 auth add-user` again under the same username rewrites each standing layered copy in place with a fresh salt and revokes its issued sessions | [Access](Access) |
| Doctor | Audits runtime permissions, helper drift, shell bootstrap placement, certificate expiry, doctor hook results and, in the directories it can open, legacy Latin-1/CP1252 page names; `--fix` repairs managed content and bashrc bootstrap lines, and renames a rescuable legacy page to the UTF-8 spelling of its CP1252 reading in that same run, no audit required before it. No-clobber is not the whole gate: a collision after normalisation, a legacy directory component, a backslash in the relative path, a byte CP1252 does not define, a UTF-8 basename over 255 bytes, a target the page id rules reject and a refused hard link are each refused named, and a legacy spelling that will not unlink leaves both spellings standing. Listing never renames silently, and the check returns nothing where Perl reports Windows or macOS, a bare platform gate with no filesystem test | [Upgrading-and-Diagnostics](Upgrading-and-Diagnostics) |
| Security policy | Reporting, coordinated disclosure and supported releases | [Security](Security) |

## Collectors, indicators, prompt and menu

| Feature | What it does | Page |
| --- | --- | --- |
| Collector jobs | Shell `command` or Perl `code`, `cwd` by path, accessor, alias or skill alias, results file-backed | [Collectors](Collectors) |
| Interval scheduling | Ticks anchored to a fixed schedule on a monotonic clock; missed ticks skipped, not replayed | [Collectors](Collectors) |
| Cron scheduling | Five-field local time, lists, ranges, steps, month and weekday names, crontab day semantics | [Collectors](Collectors) |
| Schedule in words | The list shows `each 5 minutes` or a window where the cron is simple, the raw expression otherwise | [Collectors](Collectors) |
| Concurrency modes | Singleton by default, or multiple up to a limit; a 30 second floor for collectors that re-enter `d2` | [Collectors](Collectors) |
| Disable flag | A disabled collector is not started, named starts reject it, its loop and indicator are removed | [Collectors](Collectors) |
| Collector commands | `list`, `status`, `log`, `run`, `start`, `stop`, `restart`, by name or fleet | [Collectors](Collectors) |
| Collector `job`, `output`, `inspect`, `write-result` | Job definition, latest output, combined diagnostics, and storing a result read from standard input | [CLI-Reference](CLI-Reference) |
| Logs and rotation | Transcripts per collector, explicit no-log message, rotation by lines or retention window on entry boundaries | [Collectors](Collectors) |
| Housekeeper | Always-present collector clearing stale state roots and temp files and rotating logs; overridable | [Collectors](Collectors) |
| Watchdog | Restarts a loop that dies unexpectedly, records it, marks `attention_required` for one of three causes - the job lookup died, stopping a stalled loop failed, or the restart budget ran out, stalled-but-alive recycles included; read `watchdog_last_error` for which | [Runtime](Runtime) |
| Indicators | Short status records from exit codes, seeded before the first run, inherited across layers, stale ones removed | [Collectors](Collectors) |
| Indicator status words | 14 words have an exact icon mapping, `none` unmapped like any other unknown word, and the set is not closed: any word is carried, case-insensitively, an unknown one falling back to the icon supplied on the record or to nothing, and `yes`, `secure`, `wrong`, `insecure`, `reloading` and `down` are produced by nothing, settable only | [Collectors](Collectors) |
| Capture write order | Collector and indicator writes carry sequence numbers where allocation succeeds - a failed allocation stops a collector capture, but an indicator write still lands, a new record taking no number and an existing one keeping its previous sequence - the counter domain the state root's basename, so same-basename roots collide in one domain name; menu capture ownership follows the sequence inside a domain, mtime only across domains or where numbering is missing; an unreadable, non-number, empty or maximum counter is preserved and never reset, but a torn number is not detected - the atomic rename prevents the tear, not the reader | [Collectors](Collectors) |
| Templated icons | A Template Toolkit icon renders from the collector's JSON stdout; invalid JSON is an explicit error, the indicator stays red | [Features](Features) |
| Indicator commands | `indicator list`, `set` and `refresh-core`, as `d2 help indicator` describes them | [CLI-Reference](CLI-Reference) |
| `d2 ps1` | Timestamp, status, workspace info, directory, jobs, branch marker from git metadata, in the native C engine | [Prompt](Prompt) |
| Shell bootstraps | Bash, zsh, POSIX sh and PowerShell, 8 names after normalisation, a selector basename-stripped and lowercased first and an empty one the native shell (`ps.exe`, `bash.exe`, `zsh.exe` and `sh.exe` die); `cdr`, `dd_cdr`, `which_dir`, completion in bash, zsh and PowerShell and none in sh, job counts per shell | [Prompt](Prompt) |
| Live completion | Commands, actions, flags, dotted skill commands, collectors, aliases, from the live runtime | [Prompt](Prompt) |
| tmux status modes | `d2 ps1 --mode tmux-status`, `tmux-status-top` and `tmux-status-bottom`: the indicator strip alone, split by `--width`, runnable yourself | [Prompt-Modes](Prompt-Modes) |
| Core indicators | Built-in `project` and `git` records from `d2 indicator refresh-core`, never prompt-visible; no built-in Docker indicator | [Prompt-Modes](Prompt-Modes) |
| tmux status block | Workspace sessions put indicators on the first of two bottom rows, 15 second refresh. The options are set globally on that tmux server, not session-locally, so another session inheriting them picks up the same block - a defect, named as one | [Features](Features) |
| macOS menu bar item | One D2 item where at least one collector opts in and none where none does, face and bucket counts, opted in per collector with `macmenu` | [Collectors](Collectors) |
| Menu interaction | Clicking a collector entry inside the menu runs it once where a persisted job stands, its hint is its tooltip, Option-clicking it opens the full detail window and runs nothing; the menu bar item itself only lists the collectors, membership live | [Collectors](Collectors) |

## Command line and navigation

| Feature | What it does | Page |
| --- | --- | --- |
| Thin switchboard | `d2` runs the gate and hooks, stages helpers, resolves deepest to home, execs | [CLI-Reference](CLI-Reference) |
| Main gate | Layer `hooks/` before any command is resolved; `[[STOP]]` refuses the invocation | [CLI-Reference](CLI-Reference) |
| Per-command hooks | Sorted, layered, `RESULT` and `LAST_RESULT`, `RESULT_FILE` when large, `[[STOP]]` ends the chain only | [Namespacing](Namespacing) |
| Help catalogue | `--help`, `-h`, trailing `help`, `d2 help <command> [action]`; `d2 help` with no target prints the overview. Help forms are the documented ones; a command not named here may still have its own help | [Namespacing](Namespacing) |
| Typo suggestions | An unknown command names the closest public or dotted skill command | [Namespacing](Namespacing) |
| Output contract | Human table by default, `-o json` for the raw payload, direct values for shell plumbing | [Manual](Manual) |
| Path aliases | `paths`, `path list`, `resolve`, `add`, `del`, `rm`, `.` forms, `$HOME/...` storage, idempotent | [Manual](Manual) |
| Lazy-create aliases | `-c`/`--create` with an optional octal mode, created with parents on first resolve | [Manual](Manual) |
| Skill path aliases | `lib/Folder.pm` methods and `__list__`, merged read-only into paths and completion | [Manual](Manual) |
| File aliases | `files`, `file list`, `resolve`, `add`, `del`, parallel to paths | [Manual](Manual) |
| `path locate`, `file locate`, `path project-root` | As `d2 help path` and `d2 help file` describe them, with project-root named in the layer portability account | [CLI-Reference](CLI-Reference) |
| `cdr` and `which_dir` | Alias jump, then AND-matched regex narrowing; one match moves, several list | [Manual](Manual) |
| `d2 which` | The resolved command file and every hook in execution order; `--edit` opens it | [Manual](Manual) |
| Open file | `d2 of` and `open-file`: paths, `file:line`, aliases, Perl modules, Java classes, regex and content search, numbered chooser | [Namespacing](Namespacing) |
| Java source lookup | Live sources, then local archives and caches, then a fetched Maven source jar, cached | [Namespacing](Namespacing) |
| Data queries | `jq`, `yq`, `tomq`, `propq`, `iniq`, `csvq`, `xmlq`: dotted path or a Perl expression over `$d` | [Namespacing](Namespacing) |
| User CLI extensions | Executable `cli/` commands in Perl, Python, JavaScript, Go, Java, shell and PowerShell forms | [Namespacing](Namespacing) |
| Workspace | `d2 workspace <ref> [-c]`, an interactive tmux workspace where a `tmux` binary stands - the Unix manifests bring one, the Windows installer does not; `-c -d` (or `-C -d` to build a stopped service; a running one is reused without building) puts a registered alias inside a Compose service, `-d` alone refused | [CLI-Reference](CLI-Reference) |
| `d2 config init` and `show` | Init creates `{}` without seeding collectors; `show` prints the merged runtime configuration | [Collectors](Collectors) |
| `d2 encode` and `decode` | Encode input as a dashboard payload token, and decode one | [CLI-Reference](CLI-Reference) |
| `d2 cpan` | Optional Perl modules into the runtime-local tree, recorded in its cpanfile, `DBI` added for `DBD::*` | [Runtime](Runtime) |
| `d2 ask` | One turn against Claude, Codex, Copilot, Gemini or Nova, per-workspace transcript, file and image attachments, read-only project tools on the direct Claude path, `--docs` onboarding with no backend contacted | [Features](Features) |
| `d2 housekeeper [--dry-run]` | Stale state and temp files cleared, collector transcripts rotated, expired sessions swept; `--dry-run` reports and changes nothing | [Upgrading-and-Diagnostics](Upgrading-and-Diagnostics) |
| `d2 update` | Your own update command, project first, after sorted hooks | [Runtime](Runtime) |

## Configuration and layers

| Feature | What it does | Page |
| --- | --- | --- |
| DD-OOP-LAYERS | Every `.developer-dashboard/` and `.d2/` from home to the current directory; deepest writes, the chain inherits | [Namespacing](Namespacing) |
| Child deltas | A child layer keeps only its own new delta and inherits the rest at read time | [Manual](Manual) |
| Layered env files | One interleaved parent-to-child pass over plain and runtime `.env` and `.env.pl`; deeper wins | [EnvFiles](EnvFiles) |
| Env expansion | `~`, `$NAME`, `${NAME:-default}`, a static Perl function form; malformed input fails explicitly | [EnvFiles](EnvFiles) |
| Skill env chains | Home, then skill roots and `cli/` files, then nearer project layers; parent values kept under aliases | [EnvFiles](EnvFiles) |
| Shell precedence | An exported caller value is never replaced by a file | [EnvFiles](EnvFiles) |
| Env audit | Where a dashboard-loaded key came from, one key or the full inventory | [EnvFiles](EnvFiles) |
| Env includes | `# include <skill.path>` in `.env`, `env->include(...)` in `.env.pl`, namespaced variables | [Embedding](Embedding) |
| Customisation variables | Bookmark and config roots, checker filter, transient URL flag | [EnvFiles](EnvFiles) |
| Hashed state roots | State, collectors, indicators and sessions under the shared temp tree, recreated when removed | [Manual](Manual) |
| Config and nav caching | Merged config and nav inventories reused only while their signatures stand; edits stay visible | [Features](Features) |

## Runtime lifecycle

| Feature | What it does | Page |
| --- | --- | --- |
| `d2 serve` | Web service in the background with collector loops; readiness proven on its own listener | [Runtime](Runtime) |
| Foreground, host, port, workers | `--foreground`, `--host`, `--port`, `--workers`. Every serve saves the web settings - host, port, workers, SSL, editor and indicators - so a one-off wide bind persists, but `--foreground` is not saved: it holds for that run only, and a later plain `d2 serve` starts in the background again. On Windows the count is never passed to the server and does not change how the listener serves, but a background start still compares it, so a count differing from the running service's means that service is not reused and a fresh start is attempted. And `serve workers N` on a stopped dashboard starts it on `0.0.0.0:7890` by default, saved host and port ignored, saved SSL reloaded by the background child - a defect; use it only while running | [Runtime](Runtime) |
| `d2 stop` and `restart` | Web and collectors together, or `web` or one collector alone; task board, table or JSON summary | [Runtime](Runtime) |
| Clean endings | On POSIX spawn records are saved-Ajax only, and best-effort: a recorded Ajax worker is verified, then ended with the serve. WebSocket command producers carry no record; the companion ends them from its in-memory registry. On Windows no Ajax record is written and no recorded ending runs; a stop ends the managed processes it finds, and Job Objects cover WebSocket command producers only | [Runtime](Runtime) |
| Logs | `log`, `logs`, `log web`, `serve logs`, collector logs; `-t`, `-f`, `--tail`, `-n`, combinable | [Runtime](Runtime) |
| Duplicate detection | Proven identity only: own marker with the role's kind word, a validated record with start token, a just-spawned anchor, or bound descent. A title, port, pid file number or tokenless record is candidacy, never identity; unproven and neighbouring processes are named and left standing, never signalled | [Runtime](Runtime) |
| Cross-platform runtime | macOS, Linux and Windows; the central stop helper and collector teardown signal by number, command, action, producer, skill, serve-children and menu-teardown paths still by name (the temp steward signals nobody: a temp tree held by a descriptor the scan can see stands, and that holder scan is procfs alone - without procfs, or behind an unreadable descriptor directory, `hidepid` or another user the scan cannot read as (root, or a hidepid group member, can still read), held by working directory alone, or held by the asking process itself, whose own pid is excluded, no holder is seen and the validated removal goes ahead), PowerShell and Strawberry Perl baseline on Windows, collector commands in a POSIX shell there where one is found, usually Git `sh` | [Manual](Manual) |

## Live streams

| Feature | What it does | Page |
| --- | --- | --- |
| Stream server | Built-in WebSocket listener, port 7531 by default, lifecycle follows the web. Nothing extra to install, but the Perl must be built with interpreter threads: without them the companion does not start and pages serve with no streams | [WebSocket](WebSocket) |
| Collector log stream | `ws:collector:<name>`, up to 50 recent lines for the first subscriber only, then follow, resumes when the collector restarts | [WebSocket](WebSocket) |
| Command stream | Named and short forms, arguments forwarded, replacement under a name, whole output delivered | [WebSocket](WebSocket) |
| Command input | `send <identity> <payload>` to a held command's stdin, 64 KiB bounded queue, named refusals for not held, takes no input, ended and a full queue | [WebSocket](WebSocket) |
| All-collectors status | `ws:collectors` snapshot then pushes on change; the page indicators run on it | [WebSocket](WebSocket) |
| Server status | `ws:cmd@d2.ws.status`, a snapshot every 2 seconds, one row per live identity | [WebSocket](WebSocket) |
| Unsubscribe | Leaves one identity in silence; resubscribing re-primes the stream | [WebSocket](WebSocket) |
| Attach | `ws:attach:<name>:<dotted.command>` joins the standing run, claims no arguments, and never starts or replaces one | [WebSocket](WebSocket) |
| Page bridge | `D2WS` connect, subscribe, unsubscribe, resubscribe, `unsubscribeAll`, send, onstate, `runCommand`, close, automatic reconnect | [WebSocket](WebSocket) |
| Frames and routing | JSON envelopes, `kind` decides what a frame is, handlers hear only their own identity | [WebSocket](WebSocket) |
| WebSocket wire | Binary frames routed as text, ping and pong, fragmentation, a reserved opcode, any RSV bit, an unmasked frame and a non-zero 64-bit length high word each a silent drop with no close frame, as the frame cap is; six application outbound shapes, plus handshake 101, 400 and 403, pong and close; 4,194,304 byte cap on the declared frame and the reassembled message | [WebSocket](WebSocket) |
| Liveness | A frame at least every 15 seconds on a quiet connection; stale after 45 | [WebSocket](WebSocket) |
| Sharing and the idle rule | One producer per identity; no listener for 30 seconds terminates it and frees the identity | [WebSocket](WebSocket) |
| Stream access gate | The web's helper session, with the loopback-peer exemption; every kind gated for a non-loopback peer on every bind, collector streams on a specific LAN address included, the peer deciding and never the bind host | [WebSocket](WebSocket) |

## Skills

| Feature | What it does | Page |
| --- | --- | --- |
| Install sources | Bare name, `owner/repo`, full Git URL, local checkout, several at once, `-b` branch, `--notest` | [Skills](Skills) |
| Reinstall and update | The same command refreshes; bare install updates everything in the root ddfile | [Skills](Skills) |
| `--ddfile` installs | A directory's `ddfile` to the home skills root, `ddfile.local` to its nested tree | [Skills](Skills) |
| Isolated skill roots | Own `cli/`, `dashboards/`, `config/`, state and logs, never merged into the runtime folders | [Skills](Skills) |
| Dependency manifests | 13 manifests: `aptfile`, `apkfile`, `dnfile`, `wingetfile`, `brewfile`, `package.json`, `requirements.txt`, `cpanfile`, `cpanfile.local`, `Makefile`, `dockerfile`, `ddfile`, `ddfile.local`, in order | [Skills](Skills) |
| Install progress | Task board, live detail window, before and after version table, `-o json` | [Skills](Skills) |
| List and usage | Table or JSON inventory; one skill's commands, hooks, pages, Docker, config key and collectors | [Skills](Skills) |
| Enable and disable | Out of lookup without uninstalling, still listed and inspectable | [Skills](Skills) |
| Uninstall | Removes only the skill's directory and its ddfile source lines | [Skills](Skills) |
| Dotted dispatch | `d2 <skill>.<command>`, nested levels, `cli/__init__` defaults, explicit commands first | [Skills](Skills) |
| Layered skills | A deeper checkout overrides file by file; what it omits falls back to the base | [Skills](Skills) |
| Skill fleet | Skill and child-skill collectors in the managed fleet under qualified names | [Skills](Skills) |
| Skill browser content | Pages, nav, Ajax, static assets and custom routes under the smart routes | [Skills](Skills) |
| Skill config and API | `config.json` under `_<repo-name>`, `api.json` in the machine-auth allowlist, `config/docker/` in discovery | [Skills](Skills) |
| Skill libraries | The providing layer's `lib/` first in `@INC` for commands and page CODE blocks | [Skills](Skills) |
| Skill authoring | The layout to start from, plus the `Developer::Dashboard::SKILLS` reference | [Skills](Skills) |
| AI tool integrations | `d2 ask` over five backends, in the command line table above | [Features](Features) |

## Docker Compose

| Feature | What it does | Page |
| --- | --- | --- |
| Compose wrapper | `d2 docker compose`, wrapper flags consumed first, the rest passed through, streaming output | [Docker](Docker) |
| Dry run | The resolved stack previewed without invoking Docker | [Docker](Docker) |
| Addons, modes, services, projects | `--addon`, `--mode`, `--service`, `--project`; addons and modes are declared in the `docker` config hash with files and environment, layered base, project, service, addon, mode | [Docker](Docker) |
| Isolated service folders | Discovered from the resolved base config's services across home, project and skill roots | [Docker](Docker) |
| Enable and disable | `disabled.yml` markers toggled and listed, `--enabled` and `--disabled` filters; the negations `--no-enabled` and `--no-disabled` only switch that filter off, so alone they list everything, never the opposite view | [Docker](Docker) |
| Development overlays | `development.compose.yml` behind a `develop.yml` marker, toggled by command | [Docker](Docker) |
| Materialised stack | Layered files merged to a temporary Compose file, project directory preserved, UTF-8 normalised | [Docker](Docker) |
| Compose env | `DDDC` and per-skill roots exported; participating skills' `.env` loaded, `.env.pl` not executed | [Docker](Docker) |
| Local base stack | A compose file in the invocation directory is the base and the working directory | [Docker](Docker) |
| Exec dashboard rewrite | `d2 docker compose exec <service> dashboard ...` is rewritten to `d2` inside the container; service names are also inferred from compose arguments by value, not position, so a service named `up` is selected by a plain `up foo` too | [Docker](Docker) |

## Embedding in Perl

| Feature | What it does | Page |
| --- | --- | --- |
| `d2()` handle | A memoised runtime handle scoped to the current directory; `d2->paths` in-process | [Embedding](Embedding) |
| Lazy chains and `run()` | Dotted dispatch at arbitrary depth, inert until called, JSON decoded, failures raised | [Embedding](Embedding) |
| Folder and File helpers | The same aliases `d2 paths` and `d2 files` expose, whole payloads and direct reads and writes | [Manual](Manual) |
| GoRoutine workers | `go` and `wait_all` on native workers in cloned interpreters, routine handles, timeouts, cooperative cancellation | [Embedding](Embedding) |
| No shared state | Routines share nothing; the earlier `share` is retired and not exported, so results travel by return value and channels | [Embedding](Embedding) |
| Channels | Named channels, created on first use, hand to hand with no `slot` set; what a channel carries is decided by the value's kind | [Embedding](Embedding) |
| `choose` | Wait on several channel receives and sends at once and proceed with the first ready, a `default` case making it non-blocking | [Embedding](Embedding) |
| `waitgroup` | A named counter for one set of routines: add before each starts, done as each finishes, wait for zero | [Embedding](Embedding) |
| `context` | Named, chained cancellation, deadlines and request-scoped values; cancellation is cooperative | [Embedding](Embedding) |
| Child processes | `spawn` without a shell, plus `process_running`, `process_exited`, `wait_process`, `write_stdin`, `close_stdin` and `terminate_process` | [Embedding](Embedding) |
| Module reference | The `Developer::Dashboard::` modules indexed with their abstracts | [API-Reference](API-Reference) |
