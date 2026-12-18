<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
# Platform Differences

One product on macOS, Linux and Windows, with a short list of places where
the platform genuinely changes what you get. Anything not in this table is
generally meant to behave the same everywhere - the prompt renderer, the page and
collector formats, the WebSocket streams and their input queue included.

| Area | macOS | Linux | Windows |
| --- | --- | --- | --- |
| Installer | `install.sh`, streamed or from a checkout | `install.sh` on Alpine, Debian, Ubuntu and Fedora | `install.ps1` in PowerShell, streamed with `irm ... \| iex` or from a checkout |
| System packages | `brewfile`, Homebrew | `aptfile` (Debian family), `apkfile` (Alpine), `dnfile` (Fedora) | `wingetfile` (exact winget package ids, one per line); the installer brings Git, Strawberry Perl and Node.js when needed |
| Perl floor | Distribution floor 5.40.0; the Unix bootstrap wants a host Perl from 5.40.5 and stops with an error naming the minimum below that - install a newer Perl first, there is no fallback | Same bootstrap minimum, but a host Perl below it triggers an isolated perlbrew install of perl-5.44.0 | Strawberry Perl is the supported baseline, with PowerShell. Git Bash and Scoop are optional setup helpers, not runtime requirements |
| Shell | Bash, Zsh or POSIX sh bootstrap; the zsh bootstrap loads `compinit` before any `compdef` | Bash, Zsh or POSIX sh | PowerShell; `d2 shell` auto-selects it, and the profile is configured to load the generated bootstrap. `d2 shell ps` refreshes those files |
| System menu | The one supported system menu: a single D2 menu bar item for collectors that opt in with `"macmenu": true`, live membership, click to run once, hover hint, detail window | No supported system menu. `macmenu` changes nothing; the collector stays on the `d2 ps1` line and in the page status strip | No supported system menu, same as Linux |
| Prompt | Same native `d2 ps1` engine; a `macmenu` collector leaves the prompt line for the menu | Same engine, nothing leaves the line | Same engine through a PowerShell `prompt` function, UTF-8 console encoding forced so glyphs and the second line survive |
| Collector `command` | `sh -lc` | `sh -lc` | PowerShell. Interpreter-backed entry points resolve `.ps1`, `.cmd`, `.bat` and `.pl` runners without assuming `sh` or `bash`, so Strawberry installs need no Unix shell |
| Paths | Canonical path identity, so `/var/...` and `/private/var/...` are the same location in layer discovery, shell checks and `d2 path project-root` | Canonical path identity | Drive roots and case tolerance handled; home and working directory separators normalised so the prompt still shortens home |
| Docker image | No macOS-kernel image platform exists; Apple Silicon runs the Linux arm64 image in Docker Desktop's Linux VM | `linux/amd64` and `linux/arm64` images, Ubuntu base pinned by digest | No Windows image target: the published targets are the two Linux ones |
| Service staging | POSIX: a background start refuses a port held by processes outside the spawned serve, naming the holders, where ancestry can be read; the abandoned child alone is killed, since there is no procfs to count its family from | Same POSIX refusal, and where procfs can be read the abandoned child's family is stopped, counted until closed or the count expires, killed, and checked dead inside loop bounds - an attempt, not a confirmation, and the blocking wait for the child between the loops can run past both - with a `staging cleanup incomplete` warning only where closure cannot be proved; without `/proc` the census is skipped, the spawned child alone is killed, and no cleanup warning is emitted; stop and restart also reject sibling runtime pids in a different Linux pid namespace, so a host restart never kills a container-owned listener | No such check: the Windows start accepts any listener on the port, and a stream-port bind failure leaves the web serving with no companion |
| Stopping spawned work | POSIX spawn records: recorded Ajax workers and stream producers are verified, then ended with the serve | Same | No spawn record is written and no recorded ending runs; a Windows stop signals the managed worker processes it finds |
| Signals | Numeric POSIX signals throughout | Numeric POSIX signals, so minimal Alpine and iSH Perl builds that reject `TERM` by name still stop cleanly | Process control through the Windows paths; saved-Ajax pipes are drained by one reader thread per pipe, because `IO::Select` cannot report anonymous pipe readiness there |

## Notes behind the table

**A recorded state root is judged by spelling on Windows.** The housekeeper
holds an aged root whose `runtime.json` records no absolute runtime root on
every platform; on Windows fully absolute is a drive with a separator, or a
UNC pair, and nothing else, so a root-relative or drive-relative name is
held whole, never judged against the collector drive or directory. The
executable-bit repair of a stripped managed helper is likewise off Windows
only, where a shebang needs the bit; read-only session resolution ensures
nothing on any platform, which on Windows also keeps the recheck out of an
icacls read.

**The menu is macOS only, and that is a product ruling, not a gap to work
around.** On Windows, Ubuntu and every other platform there is no supported
system menu for collectors, and the guides do not describe setting one up.
The opt-in is safe to leave in shared config: where no menu renders the
collector, it shows in the prompt and the page strip exactly as if it had not
opted in. Detail in [Collectors](Collectors).

**Streamed installers clone master.** Unless `DD_INSTALL_CPAN_TARGET` names
another target, both streamed forms clone the current GitHub `master` head
at install time, which is not guaranteed to be the same snapshot as the
installer copy that ran. Run from a checkout or tarball, `install.sh`
installs that checkout by default; to install a particular checkout on
Windows, name it in `DD_INSTALL_CPAN_TARGET`. Stream `install.sh` from a
directory carrying no `aptfile`, `apkfile`, `dnfile` or `brewfile`, because
a manifest standing beside it is used instead of the embedded one. Full
detail in [Installation](Installation).

**macOS fork safety.** The serve entries set the Objective-C fork-safety
guard (`OBJC_DISABLE_INITIALIZE_FORK_SAFETY=YES`, unless a value already
stands) at the core entry and re-execute once where they had to set it, so
the serving process is born with the protection in place. You should never
have to think about this; it is here so the environment variable in a process
listing is not a mystery. See [Runtime](Runtime).

**What is the same everywhere, deliberately.** Sending input to a WebSocket
command subscription works the same on Windows as on Linux and macOS: the
same per-command queue, the same 64 KiB bound, the same refusals, no platform
exception. The branch label is consistent across Bash, Zsh, sh and
PowerShell because every adapter calls the one `d2 ps1` renderer. Collector
cron uses the machine's local time and timezone on every platform, and
status timestamps carry an explicit numeric offset.

