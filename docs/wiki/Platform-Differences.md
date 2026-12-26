<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
<!-- partial pass at master 7ef67dbab30035a5a73d90f3f4f1f64bd7666dae: the service staging and signals cells and the temp steward passage only; the page stamp above stands, because the rest of this page was not re-verified in that pass. -->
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
| Perl floor | Distribution floor 5.40.0, a floor and never a pin. The installer installs the Homebrew packages first, `perl` among them, and prefers that Perl, so the 5.40.5 bootstrap minimum only stops the run where the Homebrew Perl is still below it or a custom manifest left `perl` out. There is no perlbrew fallback on macOS. A C compiler is required and no manifest brings one: install the Xcode Command Line Tools first | Same floor and bootstrap minimum, but a host Perl below 5.40.5 triggers an isolated perlbrew install of perl-5.44.0. That build carries no threads flag, so whether its streams start depends on how perlbrew built it - see the threads row | Strawberry Perl is the supported baseline, with PowerShell, but the installer accepts any `perl.exe` or `perl` found on `PATH`, of any version, without checking it against the floor; a Perl off `PATH` does not count, and Strawberry is installed anyway. Where none is found the primary route is winget (`StrawberryPerl.StrawberryPerl`) with no architecture argument, so winget picks the build. Only the official-MSI fallback, after winget has failed, had its sources repaired and failed again, resolves an architecture itself: ARM64 and x64 both get the x64 MSI (so Perl runs emulated on ARM64), an explicit x86 gets the x86 MSI, and an unrecognised architecture defaults to x64 on a 64-bit operating system and x86 only on a 32-bit one. Two edges: `PROCESSOR_ARCHITEW6432` is read first, so an x86 PowerShell on x64 resolves x64; and where repairing the winget sources itself throws, there is no MSI fallback at all, which a broken winget does not promise. No Scoop code stands in the product |
| Shell | Bash, Zsh or POSIX sh bootstrap; the zsh bootstrap loads `compinit` before any `compdef` | Bash, Zsh or POSIX sh | PowerShell; `d2 shell` auto-selects it, and the profile is configured to load the generated bootstrap. `d2 shell ps` refreshes those files |
| System menu | The one supported system menu: a single D2 menu bar item for collectors that opt in with `"macmenu": true`, live membership, a collector entry inside the menu clicked to run once where a persisted job stands, its hint as tooltip, Option-click on it for the detail window; the bar item itself only lists the collectors | No supported system menu. `macmenu` changes nothing; the collector stays on the `d2 ps1` line and in the page status strip | No supported system menu, same as Linux |
| Prompt | Same native `d2 ps1` engine; a `macmenu` collector leaves the prompt line for the menu | Same engine, nothing leaves the line | Same engine through a PowerShell `prompt` function, UTF-8 console encoding forced so glyphs and the second line survive |
| Collector `command` | Not `sh -lc`. The shell is `$SHELL` where it is set: bash, zsh or sh with `-c` and no login flag, so no login startup files are read, or `pwsh`, `powershell`, `ps` or the `pwsh.exe` and `powershell.exe` spellings, in any case, with PowerShell's `-Command` flags; the syntax is that shell's either way. A `$SHELL` naming anything else, fish included, is refused as an unsupported shell rather than worked around. Only an unset or empty `$SHELL` falls back: bash where one is on the path, else zsh where one is, else sh unconditionally - sh is named whether or not one was found, so a path holding none of the three fails when the command is run, not at selection. On the path is a regular-file test, the execute bit never tested, so a non-executable bash wins | Same selection, `pwsh` and `powershell` included, same `-c` for the POSIX shells, same refusal | A POSIX shell where one is found, PowerShell only where none is. The search walks the path directory by directory, trying `sh.exe` then `bash.exe` inside each directory before moving on - so a `bash.exe` in an earlier directory beats a `sh.exe` in a later one - skipping any directory ending `System32` or `SysWOW64`, where the WSL launcher stands, then the well-known Git `usr\bin` locations in the same per-directory order, and a shell found there takes every command-mode run on that machine. Since the installer brings Git, an ordinary Windows install runs collectors in Git `sh`, not PowerShell - write collector commands for the shell your machine will actually pick |
| Paths | Canonical path identity, so `/var/...` and `/private/var/...` are the same location in layer discovery, shell checks and `d2 path project-root` | Canonical path identity | Drive roots and case tolerance handled; home and working directory separators normalised so the prompt still shortens home |
| Docker image | No macOS-kernel image platform exists; a Linux arm64 image is what Apple Silicon would run in Docker Desktop's Linux VM | Three Dockerfiles stand in the tree and only one is a product image: `.github/docker/Dockerfile`, whose comment names `linux/amd64` and `linux/arm64`, with an Ubuntu base pinned by digest and a `DIST_VERSION` build argument. The other two are test harnesses, `.clusterfuzzlite/Dockerfile` and `integration/blank-env/Dockerfile`. No workflow stands in this tree to build or publish the product image, so this page claims no published targets, tags or registry | No Windows image target in the product Dockerfile |
| Service staging | POSIX: a background start refuses a contending port positively held by processes outside the spawned serve, naming the holders, and where that check can judge nothing the record still waits on a listener the identity gate proves on the judged host; an abandoned start ends the proven child alone, since there is no procfs to count its family from, and warns `staging cleanup incomplete` rather than reading complete. A stop with roots to count from likewise warns that no listing could count the family, with no standing verdict for that alone | Same POSIX refusal and gate, and where procfs can be read the abandoned child's bound family is stopped, counted until closed or the count expires, killed token-exact, and checked dead inside loop bounds, the blocking wait for the child between the loops able to run past both; no ending is silent - an unproven child, an unclosed count, a tokenless live member, a survivor after KILL and a failed verify listing each warn `staging cleanup incomplete`; without `/proc` the census is skipped, the proven spawned child alone is ended, and that limit warns in the same shape; stop and restart also reject sibling runtime pids in a different Linux pid namespace, so a host restart never kills a container-owned listener | The same identity gate anchored on the spawn, the listener set judged on the host asked for first: a stranger accepting there mints nothing and nobody proven on the judged host fails the start loudly, its proven child ended alone with the no-procfs cleanup warning. The start applies no companion bind check, so a stream-port bind failure leaves the web serving with no companion. A stop counts the family by descent through the CIM listing, which carries no group |
| Stopping spawned work | Spawn records are saved-Ajax only, and best-effort: a recorded Ajax worker is verified before it is signalled, then ended with the serve. WebSocket command producers carry no spawn record at all; the companion ends them from its own in-memory registry as it goes down | Same | No Ajax spawn record is written and no recorded ending runs; a Windows stop ends the managed worker processes it finds, and the watcher stop censuses the tree through CIM and refuses a child older than its parent, so a reused pid is not killed on ancestry alone, and command producers run in Job Objects and are ended by the companion, never through a record |
| Signals | Mixed. The central stop helper converts a signal name to its number before signalling, and collector teardown signals numerically itself (15, then 9). Other paths - command and action teardown, stream producers, the recorded-Ajax ending, skill teardown, the serve-children ending, and menu teardown's named `STOP` while it censuses a wedged helper's family - still signal by name. The temp steward is not in this cell: it signals nobody, and its holder scan is procfs alone, so on macOS no holder can be named at all | Same mixture, plus staging's named `STOP`, so a minimal Alpine or iSH Perl that rejects `TERM` by name is not promised a clean stop on every path. That is a defect in the product, not a property to rely on. The temp steward signals nobody here either: a holder found through procfs is named and the tree stands | `taskkill`, by exact pid, with the tree form where the path asks for it. Saved-Ajax pipes are drained in the main thread with a `PeekNamedPipe` readiness loop and no reader threads at all, because `IO::Select` cannot report anonymous pipe readiness there |
| Web server and workers | The dashboard's own Starman handler, and `--workers` is passed to it | Same | Plack `Standalone`, and `--workers` is not passed at all: a worker count is saved and reported and does not change how the listener serves, but it is not inert: a background start still compares it, and where the running state carries a count that differs, that service is not reused as satisfying the request and a fresh background start is attempted |
| Interpreter threads and streams | Required for streams. The WebSocket server starts as a plain routine on the native engine, which needs interpreter threads; without them the companion fails to start, a warning names it, and pages serve with no live streams | Same, and the perlbrew fallback build is not given a threads flag, so check `perl -V:useithreads` before blaming the network | Same requirement; Strawberry Perl is a threaded build, which is one reason it is the baseline |
| Process table and identity | Read from the kernel through `sysctl` `kinfo_proc`, every row carrying a start token from the process start time. No pidfd | `/proc`, the token from procfs start ticks, and `pidfd_send_signal` where the kernel offers pidfd, probed once. Without `/proc` there is no native table at all: the collector of rows returns none, and the paths needing a census skip or say so | No NATIVE table and no native token source - only that. The product still censuses Windows in Perl: `Get-CimInstance Win32_Process` lists every process with its parent and creation ticks, the descendant walk refuses a child older than its parent (pid reuse), and the watcher stop kills exact pids from that census; a second CIM enumeration stands beside it. What is unavailable is the compiled layer's table and the paths built on it alone. Job Objects cover WebSocket command producers, not everything the product spawns |
| tmux workspace | `tmux` is in the brew manifest | `tmux` is in the apt, apk and dnf manifests | The installer does not install tmux and no manifest names it. The workspace code can run a `tmux` it finds on the path, so a working workspace on Windows is yours to supply, not something the install leaves behind |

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

**Menu teardown is bounded, and a stop can die unconfirmed.** On POSIX a
menu worker that does not end inside its TERM grace is not killed alone: it
and the processes standing under it are stopped and censused to quiet
first, each census member - the descendants, not the worker itself - judged by its start token before any signal, and the
confirmation judges that whole family. One interval stands outside that: a worker ending after its TERM grace but before the census stops it can leave a reparented child the census misses, and shutdown can confirm beside it still running. A family that cannot be seen or
closed is never confirmed gone and stays unconfirmed on retry; a closed family whose member had not exited before the first timeout stands recorded and can confirm on a later retry. At the helper itself the reap waits after the stop write are bounded twice - a direct stop writing to a full command pipe has no such deadline - and a
collection that still cannot be confirmed dies with `system menu helper
stop unconfirmed; its collection stands pending`, the helper remembered
for a later stop rather than reported gone. On Windows the compiled layer
has no table, so no such census stands there and the worker reap confirms.

**The temp steward, and what each platform lets it know.** On a normal
Perl exit, END blocks run last-in first-out, so the steward's registry
entry is dropped before `File::Temp` removes the directory in the same
exit sequence. The steward is not only an abnormal-end road: a Java or
Maven launch registers its temp directories and then, on POSIX, execs,
so no Perl END cleanup runs at all - the steward reclaiming the tree
after the Java process ends normally is the designed road there. On
either road a registered tree is reclaimed only once its owner is judged
dead. The judgement is
not the same everywhere, and one bound stands before all of it: a pid
that is not digits, is below 1 or is over 2147483647 is returned dead at
once, on every platform and whether or not the native layer can see -
so a standing entry carrying an oversized pid is not covered by any
no-verdict promise below, and a validated tree under one can be released
by a sweep that could judge nothing else.

On Windows `kill(0)` is never the authority for an in-range pid, because
it answers yes for an exited process whose object lingers while a handle
to it is held. The mechanism is two questions, and neither is guaranteed
to reach the object: an open can be denied, or the pid invalid. First, the running check: a pid standing in the
asking process's own spawn registry answers running at once, without the
process object being opened at all - the POSIX zombie shape, exited or
not, until that child is waited on or released from the registry. Any other pid is opened natively:
access denied reads alive, an invalid parameter reads dead, and every
other `OpenProcess` failure also reads dead, silently - no warning, no
refusal, a limit of the code as it stands, not a verdict to trust. An
object that opens is judged by its signalled state, and a wait failure
there croaks out of the liveness check. Second, where the first answer
was running, the exited check is asked of that pid whatever it is, inside
an `eval`: only a plain exited answer - the object signalled, or the pid
now invalid - ends the life, which is what catches the registered,
unwaited child the first question waved through. A croak from that second
question is swallowed, access denied and wait failure alike, so a denied
owner stays alive and no failure there is ever reported. Where the native
layer is unavailable, or the running check answers nothing, the liveness
check dies loudly -
`TempSteward native watch unavailable, no liveness verdict guessed`,
or `answered nothing for pid` with the pid named - rather than falling
back to a guess; the first question's wait-failure croak propagates the
same way, and the second question's never does.

A missing verdict still does not break registration's caller. A sweep
catches the refusal per entry and warns
`TempSteward native watch gave no verdict, nothing released on a guess`
once per process, not once per sweep - later registrations in that same
process get no second line, however long the layer stays blind. It leaves
each unjudged in-range directory and its record standing and prunes what
needs no verdict (a directory already gone, a rejected entry over a
minute old), the oversized-pid road above excepted. Recording the new
directory is best-effort, not a promise: a registry root that cannot be
made ends the registration before sweep or record, an entry file that
will not open is skipped in silence, and the writes and the close are
unchecked. Where the layer itself is unavailable on Windows no steward is started,
since none could judge an in-range owner there, and a Windows steward
process that finds itself without the layer dies on that loud refusal for
an in-range owner, releasing nothing. POSIX is different: it judges by
`kill(0)` and the start time, and never reaches that refusal.

On POSIX the standing evidence still starts the judgement: `kill(0)`
failing for a reason other than a permission refusal reads dead, and a
permission refusal is existence, never a death - that owner falls
through to the start-time comparison with no exited question asked, so a
denied pid recycled since registration is still refused where `/proc`
can be read, and reads alive where it cannot or where no start time was
recorded. Where `kill(0)` succeeds and the native layer stands, its
non-reaping exited answer is asked too, a croak there swallowed as on
Windows - but in the ordinary case that answer ends a zombie child of
the asking process itself (a race exists where the child check meets no
child and existence then finds no process either, and that also reads
exited). A zombie is waitable by its current parent alone - the spawner,
or a subreaper or init it was reparented to: asked by anyone else, the
native check meets no child, falls back to existence, and the zombie
still exists, so it reads not exited. That is the central case, not an
edge: an owner that dies a zombie under a non-reaping parent reads alive
to its steward - the steward is the owner's child, not its parent - and
to other processes' sweeps, until that parent reaps it; a sweep running
in the current parent can see the exited answer. Where the layer does not stand on POSIX,
`kill(0)` and the start time are the whole answer, even that child zombie
can read alive, and registration starts no steward, with the same warning
once per process. A recorded start time that no longer matches `/proc` is
a recycled pid and reads dead on any road that reaches the comparison; a
`/proc` that cannot be read leaves the watch as the evidence.

Holders are still read from procfs alone, and only the visible part of
it. Where `/proc` stands, the scan reads descriptor links under
`/proc/*/fd/`: a link that will not read is skipped in silence, so a
holder behind an unreadable descriptor directory - `hidepid`, another
user's process in the ordinary case - is never seen, the asking process's
own pid is excluded even where it holds the tree, and a process standing
in the tree by working directory alone, holding no descriptor inside it,
is unseen, since no `cwd` link is read. A holder the scan does see is
named, the held directory and its entry stand for a later sweep, and
nobody is ever signalled - a visible compiler the owner left, an editor
and a stranger read identically there, and an invisible one does not hold
the tree at all. On macOS and Windows, and on Linux without `/proc`, no
holder can be named, so the validated tree removal is the whole release.
That is a real difference in what a reclaim can promise, not a detail:
a held tree stands only where procfs stands and the holder is visible in
it, and everywhere else nothing checks who still has the tree open.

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
nothing drains it, and a send that would take the queue past the 64 KiB
bound is refused whole with the queue-full message - the queue need not
fill exactly to the bound first. A command that never sees its input on
POSIX is worth checking for
that before anything else. The branch label is consistent across Bash, Zsh, sh and
PowerShell because every adapter calls the one `d2 ps1` renderer. Collector
cron uses the machine's local time and timezone on every platform, and
status timestamps carry an explicit numeric offset.

