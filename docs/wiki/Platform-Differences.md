<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
# Platform Differences

One product on macOS, Linux and Windows, with a short list of places where
the platform genuinely changes what you get. Anything not in this table is
generally meant to behave the same everywhere - the prompt renderer and the
page and collector formats included. The WebSocket streams are in the table,
because they need a Perl built with interpreter threads and a Perl without
them serves pages with no streams at all.

| Area | macOS | Linux | Windows |
| --- | --- | --- | --- |
| Installer | `install.sh`, streamed or from a checkout | `install.sh` on Alpine, Debian, Ubuntu and Fedora | `install.ps1` in PowerShell, streamed with `irm ... \| iex` or from a checkout |
| System packages | `brewfile`, Homebrew | `aptfile` (Debian family), `apkfile` (Alpine), `dnfile` (Fedora) | No installer manifest: `install.ps1` names its packages itself and never reads a `wingetfile`. A `wingetfile` is a skill file, read when that skill is installed on Windows (exact winget package ids, one per line). The installer brings Git and Node.js where missing, and Strawberry Perl only where no `perl.exe` or `perl` is found on `PATH` - a Perl installed off `PATH` is invisible to it |
| Perl floor | Distribution floor 5.40.0, a floor and never a pin. The installer installs the Homebrew packages first, `perl` among them, and prefers that Perl, so the 5.40.5 bootstrap minimum only stops the run where the Homebrew Perl is still below it or a custom manifest left `perl` out. There is no perlbrew fallback on macOS. A C compiler is required and no manifest brings one: install the Xcode Command Line Tools first | Same floor and bootstrap minimum, but a host Perl below 5.40.5 triggers an isolated perlbrew install of perl-5.44.0. That build carries no threads flag, so whether its streams start depends on how perlbrew built it - see the threads row | Strawberry Perl is the supported baseline, with PowerShell, but the installer accepts any `perl.exe` or `perl` found on `PATH`, of any version, without checking it against the floor; a Perl off `PATH` does not count, and Strawberry is installed anyway. Where none is found the primary route is winget (`StrawberryPerl.StrawberryPerl`) with no architecture argument, so winget picks the build. Only the official-MSI fallback, after winget has failed, had its sources repaired and failed again, resolves an architecture itself: ARM64 and x64 both get the x64 MSI (so Perl runs emulated on ARM64), an explicit x86 gets the x86 MSI, and an unrecognised architecture defaults to x64 on a 64-bit operating system and x86 only on a 32-bit one. No Scoop code stands in the product |
| Shell | Bash, Zsh or POSIX sh bootstrap; the zsh bootstrap loads `compinit` before any `compdef` | Bash, Zsh or POSIX sh | PowerShell; `d2 shell` auto-selects it, and the profile is configured to load the generated bootstrap. `d2 shell ps` refreshes those files |
| System menu | The one supported system menu: a single D2 menu bar item for collectors that opt in with `"macmenu": true`, live membership, a collector entry inside the menu clicked to run once where a persisted job stands, its hint as tooltip, Option-click on it for the detail window; the bar item itself only lists the collectors | No supported system menu. `macmenu` changes nothing; the collector stays on the `d2 ps1` line and in the page status strip | No supported system menu, same as Linux |
| Prompt | Same native `d2 ps1` engine; a `macmenu` collector leaves the prompt line for the menu | Same engine, nothing leaves the line | Same engine through a PowerShell `prompt` function, UTF-8 console encoding forced so glyphs and the second line survive |
| Collector `command` | Not `sh -lc`. The shell is `$SHELL` where it is set: bash, zsh or sh with `-c` and no login flag, so no login startup files are read, or `pwsh` or `powershell` with PowerShell's `-Command` flags; the syntax is that shell's either way. A `$SHELL` naming anything else, fish included, is refused as an unsupported shell rather than worked around. Only an unset or empty `$SHELL` falls back: bash where one is on the path, else zsh where one is, else sh unconditionally - sh is named whether or not one was found, so a path holding none of the three fails when the command is run, not at selection | Same selection, `pwsh` and `powershell` included, same `-c` for the POSIX shells, same refusal | A POSIX shell where one is found, PowerShell only where none is. The search walks the path directory by directory, trying `sh.exe` then `bash.exe` inside each directory before moving on - so a `bash.exe` in an earlier directory beats a `sh.exe` in a later one - skipping any directory ending `System32` or `SysWOW64`, where the WSL launcher stands, then the well-known Git `usr\bin` locations in the same per-directory order, and a shell found there takes every command-mode run on that machine. Since the installer brings Git, an ordinary Windows install runs collectors in Git `sh`, not PowerShell - write collector commands for the shell your machine will actually pick |
| Paths | Canonical path identity, so `/var/...` and `/private/var/...` are the same location in layer discovery, shell checks and `d2 path project-root` | Canonical path identity | Drive roots and case tolerance handled; home and working directory separators normalised so the prompt still shortens home |
| Docker image | No macOS-kernel image platform exists; a Linux arm64 image is what Apple Silicon would run in Docker Desktop's Linux VM | Three Dockerfiles stand in the tree and only one is a product image: `.github/docker/Dockerfile`, whose comment names `linux/amd64` and `linux/arm64`, with an Ubuntu base pinned by digest and a `DIST_VERSION` build argument. The other two are test harnesses, `.clusterfuzzlite/Dockerfile` and `integration/blank-env/Dockerfile`. No workflow stands in this tree to build or publish the product image, so this page claims no published targets, tags or registry | No Windows image target in the product Dockerfile |
| Service staging | POSIX: a background start refuses a port held by processes outside the spawned serve, naming the holders, where ancestry can be read; the abandoned child alone is killed, since there is no procfs to count its family from | Same POSIX refusal, and where procfs can be read the abandoned child's family is stopped, counted until closed or the count expires, killed, and checked dead inside loop bounds - an attempt, not a confirmation, and the blocking wait for the child between the loops can run past both - with a `staging cleanup incomplete` warning only where closure cannot be proved; without `/proc` the census is skipped, the spawned child alone is killed, and no cleanup warning is emitted; stop and restart also reject sibling runtime pids in a different Linux pid namespace, so a host restart never kills a container-owned listener | No such check: the Windows start accepts any listener on the port, and a stream-port bind failure leaves the web serving with no companion |
| Stopping spawned work | Spawn records are saved-Ajax only, and best-effort: a recorded Ajax worker is verified before it is signalled, then ended with the serve. WebSocket command producers carry no spawn record at all; the companion ends them from its own in-memory registry as it goes down | Same | No Ajax spawn record is written and no recorded ending runs; a Windows stop signals the managed worker processes it finds, and command producers run in Job Objects and are ended by the companion, never through a record |
| Signals | Mixed. The central stop helper converts a signal name to its number before signalling, and collector teardown signals numerically itself (15, then 9). Other paths - command and action teardown, stream producers, the recorded-Ajax ending, the temp steward - still signal by name | Same mixture, plus staging's named `STOP` where procfs can be read, so a minimal Alpine or iSH Perl that rejects `TERM` by name is not promised a clean stop on every path. That is a defect in the product, not a property to rely on | `taskkill`, by exact pid, with the tree form where the path asks for it. Saved-Ajax pipes are drained in the main thread with a `PeekNamedPipe` readiness loop and no reader threads at all, because `IO::Select` cannot report anonymous pipe readiness there |
| Web server and workers | The dashboard's own Starman handler, and `--workers` is passed to it | Same | Plack `Standalone`, and `--workers` is not passed at all: a worker count is saved and reported and does not change how the listener serves, but it is not inert: a background start still compares it, and where the running state carries a count that differs, that service is not reused as satisfying the request and a fresh background start is attempted |
| Interpreter threads and streams | Required for streams. The WebSocket server starts as a plain routine on the native engine, which needs interpreter threads; without them the companion fails to start, a warning names it, and pages serve with no live streams | Same, and the perlbrew fallback build is not given a threads flag, so check `perl -V:useithreads` before blaming the network | Same requirement; Strawberry Perl is a threaded build, which is one reason it is the baseline |
| Process table and identity | Read from the kernel through `sysctl` `kinfo_proc`, every row carrying a start token from the process start time. No pidfd | `/proc`, the token from procfs start ticks, and `pidfd_send_signal` where the kernel offers pidfd, probed once | No table at all, and no token source: absence means the platform offers no table to read, so descendant censuses and identity-checked signalling are unavailable and the paths that need them say so or skip. Job Objects cover WebSocket command producers, not everything the product spawns |
| tmux workspace | `tmux` is in the brew manifest | `tmux` is in the apt, apk and dnf manifests | The installer does not install tmux and no manifest names it. The workspace code can run a `tmux` it finds on the path, so a working workspace on Windows is yours to supply, not something the install leaves behind |

## Notes behind the table

**The menu is macOS only, and that is a product ruling, not a gap to work
around.** On Windows, Ubuntu and every other platform there is no supported
system menu for collectors, and the guides do not describe setting one up.
The opt-in is safe to leave in shared config: where no menu renders the
collector, it shows in the prompt and the page strip exactly as if it had not
opted in. Detail in [Collectors](Collectors).

Said plainly, because the tree and the ruling are not the same thing yet:
unsupported helper sources for Linux and Windows still stand in the tree,
the Linux one built only where `pkg-config` can find GTK 3 and Ayatana
AppIndicator. The manifests do install `pkg-config` itself (`pkg-config` in
`aptfile`, `pkgconf` in `apkfile`, `pkgconf-pkg-config` in `dnfile`); what
none of them installs is the GTK 3 or Ayatana development packages, so an
ordinary Linux install skips the helper with a printed reason, and
`DD_REQUIRE_SYSTEM_MENU_HELPER=1` turns that skip - or an unsupported
operating system - into a configuration death instead. A foreground serve
still hands the menu runner a windows or ubuntu platform name. None of that
makes a supported menu, no guide tells you to configure one, and the
shipping disposition of those helpers is an open product question, not a
feature this page is hiding.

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
command subscription has the same shape on Windows as on Linux and macOS:
the same per-command queue, the same 64 KiB bound and the same refusals.
There is one exception, and it is silent: on POSIX the command's stdin is a
per-producer FIFO, and where that FIFO cannot be set up the producer falls
back to the null device. Sends are still accepted into the queue, and
nothing drains it: the queue fills to the 64 KiB bound, and later sends are
refused with the queue-full message. A command that never sees its input on
POSIX is worth checking for
that before anything else. The branch label is consistent across Bash, Zsh, sh and
PowerShell because every adapter calls the one `d2 ps1` renderer. Collector
cron uses the machine's local time and timezone on every platform, and
status timestamps carry an explicit numeric offset.

