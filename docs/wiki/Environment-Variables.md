<!-- verified-at: cdf579729e1ebc447b4efce60ac4f194222feaa3 -->
# Environment Variables

Documented environment variables for users, hooks, commands, skill code
and saved Ajax handlers. Variables the program uses only to talk to
itself are not settings; the internal markers named in their own
section below are documented as internal, never as settings. No value
of any secret is shown, only names.

Layered `.env` and `.env.pl` files, their order and their expansion forms are
in [EnvFiles](EnvFiles). Values exported by the invoking shell have the
highest precedence and no env file can replace them. See also
[Namespacing](Namespacing), [Runtime](Runtime), [Collectors](Collectors),
[Skills](Skills), [Dictionary](Dictionary), [Setup](Setup) and [Home](Home).

## Customisation variables you may set

| Variable | Read where | Meaning |
| --- | --- | --- |
| `DEVELOPER_DASHBOARD_BOOKMARKS` | The path registry | Overrides the dashboards roots alone. A leading `$HOME` or `~` is expanded - `$HOME` only alone or before a forward slash, so on Windows write `$HOME/bookmarks`, never the backslash form, which does not expand and is treated as a relative path - an empty value is ignored, the directory is created where missing, and the layered saved dashboards collapse to this one directory. It moves no runtime root: skill bookmarks stay with their skills, and saved Ajax handlers still stand under the runtime root, not here |
| `DEVELOPER_DASHBOARD_CONFIGS` | The path registry | Overrides the config directory |
| `DEVELOPER_DASHBOARD_CHECKERS` | The config loader | Limits enabled collector or checker jobs to a colon-separated list of names |
| `DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS` | The web app | Allows browser execution of transient token, action and older Ajax payloads. Only the exact values `1`, `true`, `yes` or `on`, case insensitive and untrimmed, turn it on; anything else, a trailing space included, leaves it off. Read what off does and does not mean. It gates the token and some transient paths; it does not mean only saved bookmark files execute. Provider and skill CODE runs by default, a provider body is Template Toolkit with EVAL_PERL on, and a root-editor instruction carrying `BOOKMARK:` is prepared and its CODE runs even where a query-string instruction is not saved. The trust boundary is who may reach the editor and write configuration, not this variable alone. See [Security](Security) |
| `DEVELOPER_DASHBOARD_CONFIG_OVERLAY` | The path registry; set by the workspace container route | The optional extra config root used for container-local overrides without replacing the normal home and project config lookup chain. When set it is the writable config root |
| `DEVELOPER_DASHBOARD_PATH_<NAME>` | The folder resolver | An environment override for a named folder alias, tried after built-in accessors and configured aliases. The name is upper-cased |
| `DEVELOPER_DASHBOARD_FILE_<NAME>` | The file resolver | The same override for a named file alias |
| `DEVELOPER_DASHBOARD_PROGRESS` | The lifecycle and skills commands | Forces the task board even when output is captured instead of attached to an interactive terminal |
| `DEVELOPER_DASHBOARD_MIN_DASHBOARD_COMMAND_INTERVAL_SECONDS` | The collector runner | The safety floor for collectors whose command re-enters `d2`, 30 seconds by default. Set it, or the collector keys in [Collectors](Collectors), when a faster cadence is intentional |
| `DEVELOPER_DASHBOARD_RESULT_INLINE_MAX` | The hook result channel | The byte limit, 65536 by default, above which a hook payload spills from `RESULT` into its file-backed channel |
| `DEVELOPER_DASHBOARD_SKILL_INSTALL_TIMEOUT_MS` | The skill manager | The skill install timeout in milliseconds, generous by default at 300000 because an install runs far longer than a typical action command |
| `DEVELOPER_DASHBOARD_STATE_ROOT` | The path registry | Moves the base directory runtime state roots are created under, instead of a per-user directory under the system temporary area. A leading home reference is expanded. Set it the same way for every command of one runtime, or the commands will not find each other's state |
| `ANTHROPIC_API_KEY` | `d2 ask` | The Anthropic key for the Claude backend, preferred over the `claude` config domain. With no key, the local `claude` command is the fallback, and image attachments need the key |
| `NOVA_API_KEY` | `d2 ask` | The plain bearer key the Amazon Nova backend requires. It is not an AWS credential |
| `DEVELOPER_DASHBOARD_LIFETIME_PID` | Process supervision, the runtime manager and collector loops | Ties a runtime's lifetime to the process that started it. A starter opts in by exporting its own pid before starting the runtime; every process the runtime starts inherits it, and the supervisor and the loops end themselves once that pid is seen dead, and the web is ended by a separate watcher process started for it, which is what a starter that can be killed without ever running a stop needs. That watcher is best effort, not a guarantee: where it fails to spawn, the failure is logged and the web still starts, so with no collector supervisor running either, the web process can remain after its owner dies. An ordinary user never sets it, so a runtime started from a shell outlives that shell exactly as before. A value that is not a positive whole number, or that names the reading process itself, reads as no owner at all |
| `DD_STATE_ROOT_USER` | The path registry and the native prompt engine | The username state roots are namespaced by, read first in the chain before `USER`, `LOGNAME`, `USERNAME` and the account record, with characters outside letters, digits, dot, underscore and hyphen replaced by underscores. Set it only to keep one runtime's state apart under a name of your choosing, and set it the same way for every command of that runtime, or the commands will not find each other's state. Never use `0` as the name: Perl reads `0` as false and falls through to `USER`, while the native prompt engine reads it as a name standing, so with `DD_STATE_ROOT_USER=0` the prompt looks under `0` and the runtime writes under your username, and the prompt misses the runtime's indicators however consistently the value is set |
| `DEVELOPER_DASHBOARD_SKIP_SKILL_REGISTRY` | The skill manager | Any true value skips registering an installed skill's source in the root `ddfile`. The installer sets it itself for dependent and nested installs, which must not register; setting it yourself installs a skill without recording where it came from, so a later reinstall from the `ddfile` will not bring it back |

## Collector and runtime tunables

The first three outrank the `watchdog` config keys; see [Collectors](Collectors).
Invalid or non-positive values fall through to the next source.

| Variable | Read where | Meaning |
| --- | --- | --- |
| `DEVELOPER_DASHBOARD_COLLECTOR_RESTART_LIMIT` | The runtime manager | Collector watchdog restart limit, checked before `watchdog.restart_limit`, then the default of 3 |
| `DEVELOPER_DASHBOARD_COLLECTOR_RESTART_WINDOW_SECONDS` | The runtime manager | The restart-tracking window, before `watchdog.restart_window_seconds`, then 300 |
| `DEVELOPER_DASHBOARD_COLLECTOR_STALL_GRACE_SECONDS` | The runtime manager | The stall grace period, before `watchdog.stall_grace_seconds`, then 10 |
| `DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR_POLL_INTERVAL` | The runtime manager | How often the watchdog supervisor scans the collector fleet, in fractional seconds, 5 by default |
| `DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR_PARENT_GRACE_SECONDS` | The runtime manager | How long a supervisor waits after its parent goes, covering the restart handover where the old web is dead and the new one is not up yet. Default 30 |
| `DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR_QUIESCE_SECONDS` | The runtime manager | How long a sustained dead state lasts before the supervisor quiesces instead of watching dead loops for ever. A healthy supervisor resets the timer on every pass. Default 600 |
| `DEVELOPER_DASHBOARD_RESTART_TIME_BUDGET` | The runtime manager | The total wall-clock seconds one restart may spend bringing its listener up, including every retry, before it fails fast |
| `DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS` | The runtime manager | The readiness polls used to prove a replacement runtime had enough time to become visible before it is declared dead on arrival |
| `DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS` | The runtime manager | The consecutive ready polls required after startup first becomes visible before the runtime is declared stable. Default 3 |

## Set for hooks, commands and skill code

Provided to children, in the main, rather than settings of your own:
`DEVELOPER_DASHBOARD_ENTRYPOINT` below is overwritten
unconditionally before dispatch, and the program's internal
provenance blob for its own children is not listed at all.

| Variable | Read where | Meaning |
| --- | --- | --- |
| `DEVELOPER_DASHBOARD_COMMAND` | Set by the `d2` entrypoint before the main gate; read by the result channel | The top-level command name. A hook's own arguments already carry it; this is the secondary signal, and the fallback command name for result reports |
| `DEVELOPER_DASHBOARD_MAIN_GATE` | Set for main-gate hooks; read by the entrypoint | A dashboard started by a hook inherits it and skips the gate, so a hook may call `d2` without re-firing itself |
| `RESULT` | Hooks and commands | The structured hook state so far, as JSON, when it fits inline. Read it through the helpers rather than by hand |
| `RESULT_FILE` | Hooks and commands | The file-backed channel an oversized `RESULT` payload spills into before a later exec would hit the kernel argument and environment limit |
| `LAST_RESULT` | Hooks and commands | The immediate previous hook payload |
| `LAST_RESULT_FILE` | Hooks and commands | Its file-backed overflow channel |
| `DEVELOPER_DASHBOARD_SKILL_NAME` | Set by the skill dispatcher | One of the variables skill hooks and commands receive: the skill name |
| `DEVELOPER_DASHBOARD_SKILL_ROOT` | Set by the skill dispatcher | The skill root directory |
| `DEVELOPER_DASHBOARD_SKILL_COMMAND` | Set by the skill dispatcher | The command being run |
| `DEVELOPER_DASHBOARD_SKILL_CLI_ROOT` | Set by the skill dispatcher | The skill `cli/` directory |
| `DEVELOPER_DASHBOARD_SKILL_CONFIG_ROOT` | Set by the skill dispatcher | The skill `config/` directory |
| `DEVELOPER_DASHBOARD_SKILL_DOCKER_ROOT` | Set by the skill dispatcher | The skill `config/docker/` directory, the reserved root for skill-local Compose files |
| `DEVELOPER_DASHBOARD_SKILL_STATE_ROOT` | Set by the skill dispatcher | The skill `state/` directory, persistent skill-owned state |
| `DEVELOPER_DASHBOARD_SKILL_LOGS_ROOT` | Set by the skill dispatcher | The skill `logs/` directory, persistent skill-owned logs |
| `DEVELOPER_DASHBOARD_SKILL_LOCAL_ROOT` | Set by the skill dispatcher | The skill local root the dispatcher resolved for this run |
| `DDDC` | Set by the Compose resolver | The runtime `config/docker` directory for the current runtime, so Compose YAML can use `${DDDC}` paths inside itself. See [Docker](Docker) |
| `<skill-name>_DDDC` | Set by the Compose resolver | One per participating skill, the leaf name with non-identifier characters normalised to underscores, pointing at the owning `config/docker/` root. Nested services also export the cumulative alias, such as `foo_bar_zzz_DDDC`, while the leaf alias stays available |
| `DEVELOPER_DASHBOARD_ENTRYPOINT` | Set by the `d2` entrypoint to its own absolute path; read by the workspace and which commands | The `d2` program that is running, so a dispatched command or a generated shell line can call the same installation back instead of whatever `d2` the path finds. `d2` sets it only at the moment it dispatches a command, overwriting whatever was there, so setting it yourself beforehand does not redirect the command: `d2 which --edit` and the workspace commands always re-enter the `d2` that was run. The main-gate hooks and the per-command hooks run earlier than that, before `d2` has set anything, so a hook must not rely on it: it sees the variable unset, or holding whatever value the caller or the loaded env files left there, which may point at another installation |

Skill hooks and commands also receive `PERL5LIB`, prefixed with the shared
`~/perl5/lib/perl5` tree and then any participating skill-local trees. See
[Skills](Skills).

## Set for saved Ajax processes

The saved Ajax environment is built from the file path, page id, type,
optional singleton name and request parameters, plus the skill env overlay.

| Variable | Read where | Meaning |
| --- | --- | --- |
| `DEVELOPER_DASHBOARD_AJAX_FILE` | Set by the page runtime | The saved Ajax file path being run |
| `DEVELOPER_DASHBOARD_AJAX_PAGE` | Set by the page runtime | The page id |
| `DEVELOPER_DASHBOARD_AJAX_TYPE` | Set by the page runtime | The requested response type |
| `DEVELOPER_DASHBOARD_AJAX_SINGLETON` | Set by the page runtime | The normalised singleton name, empty when none was asked for |
| `DEVELOPER_DASHBOARD_AJAX_PARAMS` | Set by the page runtime; read by the Perl Ajax runner | The request parameters as JSON, or an empty object when they spilled to the file below |
| `DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE` | Set by the page runtime; read by the Perl Ajax runner | A temporary JSON file holding parameters too long for the inline environment |
| `DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE` | Set by the page runtime; read by the Perl Ajax runner | A temporary file holding an over-long query string, restored into `QUERY_STRING` |
| `QUERY_STRING` | Set by the page runtime | The request query string, empty when it spilled to its file |
| `REQUEST_METHOD` | Set by the page runtime | `GET` for a saved Ajax run |
| `DEVELOPER_DASHBOARD_RUNTIME_ROOT` | Set by the page runtime | The state root of the runtime serving the handler, so handler code can find that runtime's state without resolving it again |
| `DEVELOPER_DASHBOARD_RUNTIME_LAYERS` | Set by the page runtime; read by the path registry | Runtime layer directories, one per line. These are only the first layers, not a pin: the path registry puts them first and then still appends the home layers and the ancestor layers it discovers from the child's own working directory, duplicates removed. A handler therefore starts from the serving runtime's layers, but a child standing under home or a project root can still pick up that directory's own runtime layers after them, and setting the variable yourself does not keep a child in one runtime alone |

## Workspace and prompt

| Variable | Read where | Meaning |
| --- | --- | --- |
| `WORKSPACE_REF` | Set by the workspace workflow; read by the prompt and `d2 ask` | The workspace reference seeded into the tmux session. `d2 ps1` also reads it from tmux when the shell does not export it, and ask transcripts are keyed by it |
| `TICKET_REF` | Set by the workspace workflow; read by the prompt | The older session reference, still treated as a fallback signal so older workspace sessions do not duplicate indicators |
| `B` | Set by the workspace workflow | The workspace name again, seeded into the tmux session beside `WORKSPACE_REF`, so a shell line can name the branch briefly |
| `OB` | Set by the workspace workflow | The same name in its `origin/` form, seeded in the same hash |
| `DEVELOPER_DASHBOARD_TMUX_STATUS` | Set by the workspace workflow; read by the prompt and shell bootstraps | With `1` in a `d2 workspace` session, indicators appear on the first row of the two-line tmux status block, and the second row keeps the session and window list. See [Prompt](Prompt) |

## Web server variables

The first two are provided, not settings: no value of either moves
a listener anywhere, PSGI or not.

| Variable | Read where | Meaning |
| --- | --- | --- |
| `DEVELOPER_DASHBOARD_WEB_HOST` | `app.psgi` | Read only by `app.psgi` (default `127.0.0.1`) and handed to the web server object, where `psgi_app` binds nothing; elsewhere the runtime only writes it for its children. It chooses no listener on any path: the host tool's own host option, or `web.host` in configuration, decides |
| `DEVELOPER_DASHBOARD_WEB_PORT` | `app.psgi` | Read only by `app.psgi` (default `7890`) the same way, and otherwise only written for children. It sets no listening port anywhere; give the port to the host tool, for example `plackup -s Starman --port 7891 app.psgi`, or set `web.port` |
| `DEVELOPER_DASHBOARD_SSL_WATCHDOG_LOG` | The SSL backend watchdog in the web server | A diagnostic file path, unset by default. An HTTPS serve runs a public SSL frontend, an internal SSL backend and a small watchdog that ends the backend if the frontend disappears without a chance to stop it, for example after a hard kill. Unset or empty, the watchdog is silent. Set it to a file before starting the server and the watchdog appends one timestamped line per decision there: watcher started with both process ids, frontend gone and the backend being ended, and watcher exiting with whether the backend was still alive. It is read once when the watchdog starts, so changing it on a running server does nothing until the next start, and a file that cannot be opened for appending is skipped without an error. Nothing is rotated or trimmed, and a plain HTTP serve starts no such watchdog, so no file appears |

## Install scripts

`install.sh` is the Unix installer and `install.ps1` the Windows one. See
[Installation](Installation) and [Setup](Setup).

| Variable | Read where | Meaning |
| --- | --- | --- |
| `DD_INSTALL_CPAN_TARGET` | Both installers | The archive, checkout or other target to install instead of the default. On Windows this is how a particular checkout is installed: without it `install.ps1` clones current GitHub `master`, even when run from a checkout |
| `DD_INSTALL_BOOTSTRAP_REPOSITORY_URL` | `install.sh` | The repository cloned, depth 1 from `master`, when the installer is run outside a checkout and no install target is named. Default the project repository on GitHub |
| `DD_INSTALL_BOOTSTRAP_CHECKOUT_DIR` | `install.sh` | Where that clone lands, instead of a fresh temporary directory. The directory is removed first, so name only a directory the installer may replace |
| `DD_INSTALL_PERLBREW_APP_DIST_URL` | `install.sh` | The App::perlbrew archive the bootstrap installs, for a mirror or an offline copy. Default the pinned CPAN archive |
| `DD_INSTALL_PERLBREW_PERL` | `install.sh` | The perlbrew Perl to build when no usable Perl stands, `perl-5.44.0` by default. The product floor still applies |
| `DD_INSTALL_AUTO_SHELL` | `install.sh` | `0`, `false` or `no` stops the installer handing an interactive terminal over to an activated shell at the end. Default `auto`; a non-interactive run never hands over, and neither does a run with post-install commands |
| `DD_INSTALL_SHELL_COMMANDS` | Both installers | Commands run once after installation inside the activated shell, with the profile or activation file sourced first. Only the exit status the shell returns is checked, so the sequence must end non-zero to fail the install: on Unix `false; true` succeeds, because the earlier failure is not the final status. On Unix this also replaces the interactive shell handover |
| `DD_INSTALL_SHELL_BIN` | `install.sh` | The shell program that runs the post-install commands and the handover, instead of `SHELL` or the account's preferred shell |
| `DD_INSTALL_PREFERRED_SHELL` | Both installers | On Unix, the preferred shell path the bootstrap is written for, before `SHELL` and the account record. The Windows installer reads it with a `powershell` default and makes no further use of it today |
| `DD_INSTALL_ROOT` | `install.ps1` | The install root, the `perl5` directory under the home directory when unset |
| `DD_INSTALL_PROFILE_PATH` | `install.ps1` | The PowerShell profile the bootstrap block is written into, the current user current host profile when unset |

## Building from a checkout

| Variable | Read where | Meaning |
| --- | --- | --- |
| `DD_REQUIRE_SYSTEM_MENU_HELPER` | `Makefile.PL` | `1` makes an unbuildable Linux system menu helper - missing helper dependencies, such as pkg-config or the GTK and appindicator development files - a configuration failure instead of a build without the helper, and likewise fails configuration on an unsupported platform. The macOS and Windows branches do not check it. |

## Standard and third-party variables read

Read means this program reads or tests the value. Names it only
sets - `TZ`, `GOCACHE`, `GOMODCACHE`, `PS1`, `ENV` - stand in the
set list below alone, and twelve names stand in both lists.

| Variable | Read where | Meaning |
| --- | --- | --- |
| `HOME` | Everywhere | The home directory, tried first. The runtime anchors `~/.developer-dashboard` under it, which can differ from PowerShell's own home on hosts that export `HOME` |
| `USERPROFILE` | The path registry, the ticket command workspace env walk, and installers | The Windows home, tried after `HOME` |
| `HOMEDRIVE` | The path registry, and the ticket command's workspace env walk | With `HOMEPATH`, the last home spelling tried. The pair is reached only where `HOME` and `USERPROFILE` are both missing or empty, and it counts only where both halves stand non-empty; the two are then joined as one directory. This is the general home resolution, not a rule for one feature: the registry home layer is built from the result, and the HTTPS certificate directory is one consumer of that layer, and with no home spelling at all the registry refuses with a missing home directory. The ticket command repeats the same order to find where its upward `.env` walk stops |
| `HOMEPATH` | The path registry, and the ticket command's workspace env walk | The path half of that pair; on its own, or empty, it resolves nothing |
| `USER` | The path registry and web app | The interactive Unix username, for state namespacing and the displayed local username |
| `LOGNAME` | The path registry | The next username tried |
| `USERNAME` | The path registry and platform | The Windows username a non-interactive session still carries |
| `USERDOMAIN` | The platform | Qualifies the Windows account name when present |
| `PATH` | Command lookup, installers, child environments | Where commands are found. Child Perl environments put the current Perl in front |
| `PATHEXT` | The platform | The Windows executable extensions tried in command lookup |
| `SHELL` | The platform and installer | The user's shell |
| `ComSpec` | The platform | The Windows command interpreter |
| `SystemRoot` | The Perl environment and supervision | The Windows system directory |
| `ProgramFiles` | The platform and Windows installer | The Windows program files directory |
| `ProgramFiles(x86)` | The platform | The 32-bit program files directory, searched after `ProgramFiles` when a Windows tool is looked for |
| `PROCESSOR_ARCHITECTURE` | The Windows installer | The process architecture |
| `PROCESSOR_ARCHITEW6432` | The Windows installer | The native architecture seen from a 32-bit process, under the spelling Windows itself uses |
| `PWD` | Path identity | An absolute logical working directory is preserved only when its device and inode match the process directory, so valid symlink paths survive and stale ones do not |
| `TMPDIR` | The Unix installer and the native prompt engine | The temporary directory the installer works under, and the temporary area the native engine falls back to; not the Unix installer alone |
| `EDITOR` | The open-file chooser | The editor, after an explicit choice and `VISUAL`, before `vim` |
| `VISUAL` | The open-file chooser | The preferred editor |
| `JAVA_HOME` | The Java source opener | A JDK root to look for sources under |
| `JDK_HOME` | The Java source opener | The same, tried second |
| `PERL5LIB` | The env loader, child environments, installers | Perl library paths. Layered files merge it rather than replacing an exported value, and children get the current tree in front |
| `PERL5OPT` | The command runner and runtime manager | Perl switches a child would inherit; readiness polling allows for a slower start under them |
| `PERL_LOCAL_LIB_ROOT` | The PowerShell bootstrap and `install.ps1` | One of the five local::lib names read and rendered back as assignments, beside `PATH` and `PERL5LIB`; a container use is one use, not its class |
| `PERL_MB_OPT` | The PowerShell bootstrap and `install.ps1` | The Module::Build local::lib options, read beside them but scalar: refreshed by direct assignment, not list-merged |
| `PERL_MM_OPT` | The PowerShell bootstrap and `install.ps1` | The MakeMaker local::lib options, likewise scalar and replaced outright |
| `OBJC_DISABLE_INITIALIZE_FORK_SAFETY` | The platform | The macOS fork-safety guard for serving processes. A serve entry that had to set it re-execs so it is born under the protection; other commands set nothing |
| `SERVER_STARTER_PORT` | The Starman handler | Its presence swaps in the Server::Starter pre-fork class, exactly as the stock handler does |
| `TMUX` | The prompt and shell bootstraps | Whether the shell is inside tmux. The tmux probe is skipped entirely when it is not |
| `TMUX_TMPDIR` | The workspace command | The tmux socket directory, honoured and set for workspace sessions |
| `PROMPT_COMMAND` | The generated bash bootstrap | The hook that refreshes the prompt |
| `NO_COLOR` | The Unix installer | Any value turns installer colour off |
| `HARNESS_PERL_SWITCHES` | The collector runner, command runner and runtime manager | Perl switches a test harness would pass to every child Perl. Read beside `PERL5OPT` - a start under either is allowed to be slower. Command children always have it and `PERL5OPT` deleted from their environment, so no harness switch reaches a command being run. The collector loop itself is narrower: it scrubs both variables only where either one names Devel::Cover, so with `HARNESS_PERL_SWITCHES=-w` and no coverage anywhere, both variables stay standing in the loop process itself, even though the commands it runs never see them |
| `HARNESS_ACTIVE` | Process supervision | An internal test-harness marker, set by a Perl test harness and never by this program; it is not a user setting. In the product its one reader is process supervision: where a caller asks to preserve the harness and this stands, inherited file descriptors are left open instead of being closed, so in-process test output keeps its pipe. Maintainer test tooling recognises the marker too, but that is not a user interface and no use of it is documented here. Do not set it yourself |

## Third-party variables the program sets

In the process environment, a child environment, a generated
bootstrap or installer, or a command prefix. The empty-clearing
`CDPATH=` and `IFS=` prefixes are shell syntax and are not listed;
`BASH_VERSION` and `BASH_SOURCE` are shell variables, never
environment, and a Docker build argument is not an image
environment name.

| Variable | Set where | Meaning |
| --- | --- | --- |
| `PERLBREW_ROOT` | `install.sh`, read first and then set | The perlbrew root. On the default installer path an inherited value is honoured as an override - the installer finds or installs perlbrew there - and only where none stands does it default to a directory under the install root. It is exported for the install itself, but no `PERLBREW_ROOT` export is written into the shell file: the shell file gets `PERLBREW_HOME` and a `PATH` line naming the root, so a new shell does not get this variable back. The installer's maintainer test-node route - the second route in the `install.sh` usage, not a user install - is the exception to the override: it replaces both inherited values with `$HOME/perl5/perlbrew`, so neither variable can select the perlbrew location there |
| `PERLBREW_HOME` | `install.sh`, read first and then set | The perlbrew home, likewise an inherited override where one stands on the default path, defaulting to that root only where none does, and the one of the pair written into the shell file. The maintainer test-node route replaces it with `$HOME/perl5/perlbrew` along with the root |
| `CPPFLAGS` | `install.sh` on macOS | OpenSSL include flags, exported and written into the shell file |
| `LDFLAGS` | `install.sh` on macOS | OpenSSL library flags |
| `OPENSSL_PREFIX` | `install.sh` on macOS; also read by the native code | The Homebrew OpenSSL prefix, written for the build. The native engine reads it too, but only narrowly, so a value left standing does not necessarily select the native crypto library: on macOS the native loader uses a libcrypto already loaded in the process, or reports the native path unavailable, and never reaches the prefix; on other Unix systems it first reuses an already loaded library, and only where none stands does it try the prefix's library before the bare library names. On Windows the prefix plays no part |
| `PKG_CONFIG_PATH` | `install.sh` on macOS | The OpenSSL pkg-config directory |
| `HOMEBREW_NO_AUTO_UPDATE` | `install.sh` | Stops Homebrew updating itself mid-install |
| `HOMEBREW_NO_INSTALL_CLEANUP` | `install.sh` | Stops Homebrew cleaning up mid-install |
| `PERL_MM_USE_DEFAULT` | Skill dependency installs | Answers MakeMaker prompts with their defaults |
| `NONINTERACTIVE_TESTING` | Skill dependency installs | Tells dependency builds nobody is watching |
| `PERL_CANARY_STABILITY_NOPROMPT` | Skill dependency installs | Suppresses the Perl canary prompt |
| `LC_CTYPE` | The workspace container route | Set to `C.UTF-8` for the container workspace session |
| `LC_ALL` | `install.sh` | Set to `C` for individual `sort` runs inside the installer, so list order does not depend on the host locale. Never exported to your shell |
| `NONINTERACTIVE` | `install.sh` on macOS | Set to `1` for the Homebrew bootstrap script alone, where Homebrew is missing and the installer bootstraps it, so that script asks no questions |
| `TZ` | The collector runner | Set to `UTC` locally for one conversion; collector timestamps and cron otherwise use machine local time |
| `GOCACHE` | The platform | Set locally to a dashboard cache directory when a Go hook runs |
| `GOMODCACHE` | The platform | The Go module cache, set the same way |
| `PS1` | The generated shell bootstraps | The prompt the bootstrap exports |
| `ENV` | The Unix installer | Pointed at the activation file for a POSIX shell run |
| `PROMPT_COMMAND` | The generated bash bootstrap | Read first, then the prompt hook is put in front of whatever stood |
| `TMUX_TMPDIR` | The workspace command | Honoured where it stands, set for workspace sessions and the container route |
| `OBJC_DISABLE_INITIALIZE_FORK_SAFETY` | The platform | Set to `YES` on macOS where no value stands, before the re-exec |
| `PATH` | Child environments and the installer | Children get the current Perl in front; the installer puts its own bin first |
| `PERL5LIB` | Child environments, wrappers and the installer | The safe library ordering, written back for children |
| `HOME` | The entrypoints | Supplied where no `HOME` stands, and the two entrypoints differ: `bin/d2` supplies it from `USERPROFILE` alone, while the private core helper also falls back to `HOMEDRIVE` plus `HOMEPATH`. That is only who sets the variable: home resolution in the path registry tries the drive and path pair itself either way, so a command can find its home layer with `HOME` still unset in its environment |
| `PERL_LOCAL_LIB_ROOT` | The PowerShell bootstrap | Rendered back as an assignment, list entries merged |
| `PERL_MB_OPT` | The PowerShell bootstrap | A scalar option string, not a list: rendered as a direct assignment that replaces the live value, with no list merge |
| `PERL_MM_OPT` | The PowerShell bootstrap | Likewise scalar: a direct assignment replacing the live value, never list-merged |

## Internal markers, not settings

The program talking to itself. Neither is a setting, neither takes a
value from you, and no value of either is shown here.

| Variable | Set where | Meaning |
| --- | --- | --- |
| `DD_COMMAND_SESSION_PROOF` | The command runner, for one command launch on POSIX | A one-run proof the runner hands its own launcher, so the session that command starts in can still be proven this runtime's after the leader is reaped. The launcher deletes it from its environment before the exec, so on that POSIX launcher road the command itself never sees it (an inherited value on Windows is not deleted there), and the runner overwrites any value standing there for that launch. Setting it yourself proves nothing and is unsupported |
| `DEVELOPER_DASHBOARD_WORKER_RUNTIME` | The collector runner, in a collector worker's initial environment | Names the one runtime that worker belongs to, so a worker whose title cannot be observed still names its runtime, and beside the runtime root it is the collector worker's own role word in the identity gate, never the collector loop's. The worker deletes it before its job runs, so no command child carries it, and a serve that starts the web service deletes an inherited one rather than proving the wrong kind. A readable marker naming another runtime refuses that process; setting it yourself is unsupported - a marker equal to a runtime's key is positive scope proof in the gate, so it is never a harmless knob |

## Read, set nowhere, effective if exported: `_PORT`

One name is read and set nowhere. `_PORT` is consulted in a legacy
local-token check in the web app, and nothing in the program, the
installers or the build ever sets it, so that check can only pass
where an operator exports `_PORT` by hand. It reads as a truncated or
leftover name and is flagged here as a probable defect, not a
setting: do not set it, do not rely on the check it gates, and expect
the name to be fixed or removed rather than supported. It is not
dead, all the same: an exported `_PORT` changes that redirect today,
which is exactly why it is named here. The supported port setting is
`web.port` in the configuration reference; `DEVELOPER_DASHBOARD_WEB_PORT`
above moves no listener.

## Not environment variables

PSGI request keys are request data, not process environment. The ones
own code reads are `HTTP_HOST`, `HTTP_COOKIE`, `HTTP_ORIGIN`,
`HTTP_REFERER`, `HTTP_SEC_FETCH_SITE`, `HTTP_X_DD_API_KEY`,
`HTTP_X_DD_API_SECRET`, `HTTP_X_FORWARDED_PROTO`, `SERVER_NAME`,
`SERVER_PORT`, `SERVER_ADDR`, `REMOTE_ADDR`, `SCRIPT_NAME`, `PATH_INFO`,
`QUERY_STRING`, `REQUEST_METHOD` and `psgi.url_scheme`, beside the
WebSocket handshake headers cookie, referer, sec-websocket-key, upgrade
and host. Named so the boundary drops nothing; none is a setting.
Shell variables local to an install script and C macros in the native
helpers are not environment a reader can set either, so they are not
listed.

Configuration keys are in the configuration reference; locations are in the
file layout. Commands are in [CLI-Reference](CLI-Reference) and
[CLI-Commands](CLI-Commands), access in [Access](Access), streams in
[WebSocket](WebSocket), pages in [Pages](Pages), the manual in
[Manual](Manual), first steps in [First-Run](First-Run), and the module view
in [API-Reference](API-Reference), [Perl-Modules](Perl-Modules),
[Architecture](Architecture) and [All-Functionality](All-Functionality). See
also [Features](Features), [Embedding](Embedding), [FAQ](FAQ) and
[Contributing](Contributing).
