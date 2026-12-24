<!-- verified-at: cdf579729e1ebc447b4efce60ac4f194222feaa3 -->
# Native C and XS: the engine room

> Authored in the repository under docs/wiki. Verified from the code
> at the verified commit named in the footer of this page: every
> `.xs`, `.c`, `.h` and `.m` file in the tree, the build rules in
> `Makefile.PL`, and the Perl modules that load the result. The
> measurements below were taken against the extension built from
> that commit, by the method stated beside them. Where a number was
> not measured, this page does not print one.

Developer Dashboard is a Perl product with a C engine room, and the
engine room is not a garnish. **12,914 lines of native source in 15
files** - 10,089 lines under `xlib/` compiled into one XS extension,
2,825 lines of desktop helper under `native/` - carrying **67
XSUBs** across six `.xs` files and six C headers. The whole shell
prompt is C. The concurrency engine is C. Process spawning, process
identity, file watching, password derivation and HTML escaping all
drop to C where C is the right tool, and the macOS menu bar item is
real Objective-C talking to AppKit.

That is a deliberate split, and it is the old Perl wisdom done
properly: Perl for the shape of the product, where text, hashes and
fast change win; C underneath for the things Perl should never be
asked to do - start in milliseconds on every shell draw, run
interpreters in true parallel on operating system threads, prove a
pid is still the process a start token was captured for, and
speak to the kernel in its own language. The native process table shells
out to no `ps` - a narrower claim than this page used to make, because
Perl paths outside that table still run `ps` for a pid's arguments, state
or start time, for a pid list where procfs does not stand, and in one
place unconditionally: a full-table `ps -eo pid=,uid=,args=` on POSIX,
procfs or not, with further `ps` calls in the runtime, command, collector,
action and menu paths. No
`git branch` in the prompt. No thread module loaded by your code.
One compiled extension, loaded once, about 200 KB on x86_64 Linux
(204,848 bytes as built at the verified commit).

## The whole engine room on one table

Line counts are source lines as they stand, comments included -
the comments carry the reasoning, and there are a lot of them.

| Component | Files | Lines | XSUBs | What it is |
| --- | --- | --- | --- | --- |
| Prompt engine | `xlib/Ps1Engine.h`, `xlib/Ps1.xs` | 4,197 | 1 | The entire `d2 ps1` flow in C: options, layered config, collector sync, git metadata, render |
| GoRoutine engine and event loop | `xlib/GoRoutineEngine.h`, `xlib/GoRoutineEvent.h`, `xlib/GoRoutine012.xs` | 2,968 | 34 | Operating system threads, cloned interpreters, channels, wait groups, contexts, timers, IO readiness |
| Process layer | `xlib/GoRoutineProcessNative.h`, `xlib/GoRoutineProcess.xs` | 1,790 | 15 | Spawn, stdin pipes, job objects, process tables, identity-checked signalling |
| Crypto and file watching | `xlib/Native.h`, `xlib/Native.xs` | 444 | 9 | OpenSSL PBKDF2-HMAC-SHA256, Linux inotify, Windows change notifications |
| System menu bridge | `xlib/SystemMenu.xs`, `xlib/SystemMenuNative.h` | 468 | 5 | Starts the desktop helper beside the extension, speaks JSON to it over pipes |
| HTML escaping | `xlib/HtmlEscape.xs` | 222 | 3 | One-pass and chunked escapers; also the root of the single translation unit |
| macOS menu helper | `native/system_menu_helper_mac.m` | 867 | - | Objective-C, AppKit status item: the one supported system menu |
| Linux menu helper source | `native/system_menu_helper_linux.c` | 863 | - | GTK 3 and Ayatana AppIndicator; ships, built only where its packages stand, not a supported menu |
| Windows menu helper source | `native/system_menu_helper_win.c` | 1,095 | - | Win32 tray icon and owner-drawn popups; ships and builds, not a supported menu |
| **Total** | **15 files** | **12,914** | **67** | |

That table is exhaustive for this distribution's own native code:
there is no other `.xs`, `.c`, `.h`, `.m`, C++ or assembly in the
tree, and no C embedded in the Perl. What is deliberately not C is
named further down, because a proud page that hides the boundaries
is just an advert.

## 1. The prompt engine: a whole program in C

Your shell prompt runs on every draw, so it is the one place where
Perl's module graph is the wrong price to pay. The answer here was
not a cache, not a daemon and not a smaller Perl program. The whole
flow was ported to C: one XSUB takes the argument list, and
`xlib/Ps1Engine.h` does everything else, writing the rendered
prompt to stdout itself, byte for byte, so no encoding layer can
alter it.

Inside the header's 4,157 lines - the 4,197 in the table adds the
40-line `xlib/Ps1.xs` shim that calls it - stands, in effect, a
small self-contained runtime:

- **Its own value model** - the JSON-shaped data the flow carries,
  with Perl truthiness, Perl `eq`, and string and numeric views, so
  the C behaves as the Perl behaved, not approximately.
- **Its own JSON decoder and encoder** - surrogate pairs, depth
  limits, last-key-wins, and the house canonical pretty output with
  a trailing newline, matching what the rest of the product writes.
- **Its own MD5** (RFC 1321), used for one thing only: the
  state-root key. It is a name, not a security control, and nothing
  here pretends otherwise.
- **Its own five-field cron matcher** - lists, ranges, steps, month
  and weekday names - so a timer-controlled collector knows whether
  it is inside its window without loading a scheduler.
- **Its own UTF-8 helpers**, because the prompt is glyphs: first
  code point, character counts, case folding on the ASCII status
  vocabulary.
- **Path and layer resolution** - the full runtime layer chain,
  canonical path identity, state roots, permission securing
  (`0600` files, `0700` executables), `flock` around the sync
  writes. On Windows, the prompt engine resolves junctions
  component by component, matching the Perl path registry before it
  derives a hashed state-root key. An unresolved Perl walk remains
  unresolved: passing its undefined result to `abs_path` could return
  the current directory and key an unrelated state root on Windows.
  Answerable drive-relative homes are resolved before the runtime-layer
  name is appended, keeping `C:` at that drive's current directory rather
  than the drive root. Reparse targets that cannot round-trip through the
  active Windows code page are rejected as unresolved; best-fit substitution
  must not redirect identity to a similarly named path. UTF-8 ACP uses the
  required strict conversion flags and a null default-character pointer.
  Each Windows state-root operation resolves its identity once and uses that
  value for both the state key and `runtime.json`. A recognised reparse point
  whose target cannot be read or converted produces a named error before a
  second state tree can be created from its lexical spelling. Perl reads the
  substitute name directly, so an empty junction print name does not split its
  identity from C. A missing runtime-layer suffix beneath an existing link
  target remains supported.
- **A git metadata reader** - `HEAD`, loose refs and `packed-refs`
  read straight off disk, detached HEAD resolved to the matching
  origin ref or short id. The prompt never forks `git`.
- **Two option parsers** - a fast parser for the exact spellings
  the generated shell bootstrap emits, and a `Getopt::Long`
  emulation behind it, so every spelling the helper has ever
  accepted still works.
- **The collector sync decision and write, the core indicator
  refresh, tmux ticket priming** (the one place it may run an
  external command: `tmux show-environment`, on Unix, only inside
  tmux and only when the reference is not already in the
  environment), and the render itself, compact, extended and the
  tmux status strip.

One engine serves every indicator count and every platform, with a
narrow Win32 directory finder and home-directory fixup inside the
same header. There is no Perl fallback and no second path: an
install whose compiled extension cannot load is a broken install,
and it says so rather than rendering another way. See
[Prompt](Prompt) and [Prompt Modes](Prompt-Modes) for what it
draws.

## 2. The GoRoutine engine: threads Perl never sees

[GoRoutine in Perl](GoRoutine-in-Perl) tells this story from the
Perl side. From the C side it is the boldest thing in the tree: a
concurrency engine written against the Perl C API, not against any
threading module.

- **True parallel routines.** A plain finite routine gets a real
  operating system thread - `pthread_create` on Unix,
  `CreateThread` on Windows - carrying a Perl interpreter the
  engine cloned with `perl_clone` and owns. Your code loads no
  threads module, creates no thread and shares no variable. There
  is no global interpreter lock to fight, because each thread has
  its own interpreter.
- **Channels as C registries.** Named queues with capacity (zero
  means rendezvous), close state, waiting sender and receiver
  counts, and a generation counter bumped on every state change,
  each channel under its own mutex and condition variable -
  `pthread_mutex_t` and `pthread_cond_t` on Unix,
  `CRITICAL_SECTION` and `CONDITION_VARIABLE` on Windows, behind
  one set of macros. A registry-wide change counter lets a
  multi-channel wait sleep in the kernel instead of polling.
- **Bytes cross, never SVs.** Values are frozen to byte strings on
  send and thawed on receive, so the registry only ever holds C
  blobs and never touches a value owned by another interpreter.
  That single discipline is what makes cloned interpreters safe
  here.
- **Wait groups and contexts in C too.** Contexts carry parent
  links, cancellation causes, deadlines, detached flags and
  request-scoped values as frozen bytes; done-ness is computed by
  walking the chain, and a sweeper thread - raw C state only, no
  interpreter - wakes every 50 milliseconds to close the done
  channel of anything that has turned done, so cancels, parent
  cascades and deadlines all fire the same way.
- **Open handles cross channels.** A process-wide handle registry
  holds duplicated descriptors, so a stream sent down a channel
  arrives in another interpreter as the same stream - shared
  position, shared connection - named by a token that is never
  reused inside the process.
- **The allocator discipline.** Cloned interpreters, a Windows
  per-clone memory pool and an interpreter-less sweeper thread are
  exactly where native Perl extensions usually die. The engine
  carries an owner pool for registry storage and a shield for the
  sweeper, with the reasoning written beside the code. This is the
  unglamorous part, and it is why the glamorous part works.

Beside the engine sits the event loop, `xlib/GoRoutineEvent.h`,
single-threaded on purpose: it only waits, and Perl dispatches.
Timers (one-shot and repeating, deadline ordered), IO readiness
and process exit, on a monotonic clock - `clock_gettime` with
`CLOCK_MONOTONIC` on Unix, `GetTickCount64` on Windows, so a clock
change cannot fire your timers early. Readiness is `poll` on Unix
and `select` through Perl's own Windows redirection, which is what
lets a socket trigger work there at all. Past `FD_SETSIZE` entries on
Windows - 64, where Winsock silently drops the extras from an `fd_set` -
the loop stops building one set and checks each socket on its own with a
zero-timeout select, sampling readiness once and reusing it in the
cancellation pass. That is the event loop. The WebSocket server has its
own `IO::Select`, the listener plus every client, with 64 open clients
allowed and accepts uncapped before upgrade, so its read set can pass 64
sockets on Windows and nothing in that path chunks it. Parity past 64
stream sockets on Windows is therefore not claimed here: it is an open
defect at this commit, and this paragraph should be rewritten from the
landed fix, not before it. Due routines are collected
before any callback runs, so a callback that registers or cancels
other routines cannot corrupt the lists. Even `exit` inside a
routine is caught where it actually lives: the engine intercepts
`OP_EXIT` in the op dispatcher for the duration of one callback,
because a compile-time override cannot scope code that was compiled
long before it was dispatched.

## 3. The process layer: spawn like you mean it

The spawns this layer owns - native child processes and stream
producers - go through it without a shell unless the work itself is a
shell command. The menu helper does not: its XS bridge carries its own
spawn, `CreateProcessW` on Windows and `posix_spawn` on POSIX, separate
from this layer's. Not everything does, and this page used to say it did:
saved Ajax workers and some streaming children are `IPC::Open3` children,
collector commands run through the platform shell by design, and ordinary
`system` calls stand in several Perl paths. The native layer is the
supervised path, not the only one.

- **POSIX: `posix_spawnp`**, with file actions for stdin, stdout
  and stderr redirection (output files created `0600`), an explicit
  child environment, working directory, and an optional new process
  group. This path forks no large interpreter and has no shell
  quoting to get wrong. One C `fork()` does stand elsewhere in the
  engine room: the prompt engine forks to ask tmux for `TICKET_REF`
  where the environment does not already carry it, off Windows.
- **Windows: `CreateProcess`**, with a command line built by the
  real quoting rules - backslash runs before quotes handled, not
  hoped about - inheritable redirect handles, and optional **Job
  Objects**, so a whole tree can be ended through
  `TerminateJobObject` instead of hunting pids.
- **Stdin you can write to after spawn.** The parent keeps the
  pipe's write end in a reference-counted registry under a lock, so
  a close can never close the descriptor - or let its number be
  reused - underneath an in-flight write. On Windows the pipe is a
  named pipe whose name carries randomness from the platform
  cryptographic generator, `BCryptGenRandom`, not a guessable
  counter.
- **Process tables read from the kernel, not from `ps`.** Linux
  parses `/proc`, macOS reads `kinfo_proc` through `sysctl`, and
  every row carries a start token - procfs start ticks, or the
  macOS start time at microsecond granularity. Descendant walks run
  over those rows in C. Windows reads no table at all, and the table
  there is reported absent, as on any platform with no table reader.
  A Job Object is not the Windows answer for every producer either:
  it is an option on the native spawn, off unless asked for, and in
  this product only the WebSocket command producers ask for one, so
  those terminate over their job. A Windows skill command runs
  through a `CreateProcessA` pipe spawn with no Job Object at all,
  and the other native spawns take none unless their caller names
  the option.
- **Identity-checked signalling, where a token is held.**
  `validate_and_signal` is that path: before it signals, the process
  now holding the pid must prove it is the very process the token
  was captured for. The plainer `terminate_process` signals by pid
  with no token check, so the check is a property of the validated
  call, not of every signal this layer can send. On Linux with
  pidfd (probed once, on the calling process itself) the signal
  goes through
  `pidfd_send_signal` on the descriptor the kernel pinned at open,
  so nothing that reuses the pid after that open can receive it.
  Said plainly, the token check runs before the pidfd is opened, so
  a pid recycled in the narrow gap between the two could still be
  the process pinned; the fallback's separate check and `kill` has
  the same gap. The check removes the ordinary stale-pid mistake,
  not every race the kernel leaves open. A token mismatch is a
  refusal, not an error, and nothing is signalled. That is the
  difference between stopping your service
  and stopping a stranger's process that inherited the number.
- **The small, correct things**: non-reaping exit checks, waits
  that report real status, termination by signal name or number,
  and the Linux child-subreaper numbers handed to the one process
  that can make that call for itself, because `posix_spawn` offers
  no pre-exec hook.

Where the platform offers no table reader, the layer says the table
is absent and reports its capabilities honestly, rather than
inventing rows. [Platform Differences](Platform-Differences) names
what that means per platform.

## 4. Crypto and file watching: the kernel, directly

**Password derivation** is one native call, not 210,000 trips
across the Perl boundary. The XS loads the platform OpenSSL lazily,
resolves exactly two stable entry points (`EVP_sha256` and
`PKCS5_PBKDF2_HMAC`), and derives the 32-byte PBKDF2-HMAC-SHA256
key at the full iteration count the product sets. Nothing is linked
at build time, so the extension builds where OpenSSL headers do not
exist, and the loader decides against the copy already in the
process before loading anything: on macOS it enumerates the loaded
images, because a system `libcrypto` can arrive under its own
versioned name, and a second copy in one process is the dual-load
clash macOS aborts on. A copy found loaded is the only copy used;
no copy, or an unusable one, means the portable Perl implementation
over `Digest::SHA` serves, at the same iteration count. Speed never
buys a weaker derivation, and a failure inside an available native
call dies visibly instead of hiding as a fallback.

**File watching** is the operating system's own notification where a
backend stands, and portable validation where none does. Linux gets
`inotify_init1` with `IN_NONBLOCK` and
`IN_CLOEXEC` and real watches; Windows gets wide-character
`FindFirstChangeNotificationW`, with paths converted from UTF-8
under `MB_ERR_INVALID_CHARS` so a path that cannot be represented
fails instead of being mangled. An event-free watch set can safely
skip re-reading directory inventories; any event at all invalidates
conservatively. macOS uses `Mac::FSEvents` when installed - a
borrowed XS module, named as such below, and one no dependency list
declares, so an ordinary macOS install has no FSEvents backend at all and
the caller validates metadata and content instead. Every backend falls
back to that same validation. The watcher is an optimisation hint around
a validated snapshot, never a source of truth, and on macOS by default it
is an absent hint.

## 5. HTML escaping: small, hot, native

Three escapers, because one shape does not fit all text. A one-pass
body escaper for dense markup; a chunked escaper that finds the next
sensitive byte with `memchr` and copies the intervening spans whole,
for the sparse text pages are mostly made of; and an attribute
escaper covering all five sensitive bytes, quotes included, because
a quote is exactly what closes an attribute early. Overflow is
checked before the buffer is grown, UTF-8 and taint flags are
preserved, and the Perl dispatcher picks the shape by looking at the
text - and returns clean text untouched. Overloaded references and
a missing extension take the Perl implementation, which is kept
byte-identical in result.

## 6. The desktop helpers: real native UI

The supported system menu is macOS only, and it is not a web view in
a trench coat. `native/system_menu_helper_mac.m` is Objective-C
with ARC against AppKit and Foundation: an `NSStatusBar` item,
tooltips for the hover hint, Option-click opening a real detail
window and running nothing, a plain click running the collector,
and `NSJSONSerialization` on the wire. A collector entry takes the
standard target and action path, so the menu closes on the click:
collector wire entries set no `click_stay`. The custom menu item
views with tracking areas exist only for `click_stay` entries
handed to the menu API directly, which is a different caller. The XS bridge finds the helper beside the extension
itself - by the loaded module's own path, not by searching `PATH` -
spawns it with pipes both ways, and speaks line-delimited JSON under
a lock.

The Linux and Windows helper sources still stand in the tree. The Windows
one builds; the Linux one is skipped, with the reason printed, where
`pkg-config` or the GTK and AppIndicator development packages are absent.
The installer manifests do bring `pkg-config` itself; what none brings is
the GTK 3 or Ayatana development packages, as the longer account below
says. They are a
GTK 3 and Ayatana AppIndicator program and a Win32 tray program with
owner-drawn popups and `TaskbarCreated` handling, each carrying its
own small JSON parser - and this page counts their lines because
they are in the tree. Neither is a supported menu, no guide tells
you to configure one, and the opt-in is safe to leave in shared
config where no menu renders it. That is a product ruling stated
plainly in [Platform Differences](Platform-Differences), not a gap
dressed up as a feature.

## What is deliberately not C

Pride with the boundaries left in:

- **No sockets in this code.** There is no `socket`, `AF_INET` or
  `AF_UNIX` anywhere in `xlib/` or `native/`. The web service,
  WebSocket companion and HTTP clients are Perl over the usual
  stack; the native layer's part in networking is readiness -
  `poll` and `select` telling a routine its socket can move.
- **The transport codec is pure Perl.** The encoding that freezes a
  value for a channel and thaws it in another interpreter is
  written in Perl on purpose, holding no state outside its own
  interpreter, with a closed set of types that fails closed. The C
  registry moves the bytes; it never interprets them.
- **The payload codec is Perl** over core compression and base64.
- **Pages, config, collectors' logic, skills, the command line** -
  Perl, where they belong. The prompt engine is the exception that
  proves the rule: it is C because it runs on every shell draw, not
  because C is a personality.

And the borrowed strength, credited: the runtime dependencies
include XS modules this product did not write - `Cpanel::JSON::XS`
and `JSON::XS`, `YAML::XS`, `HTML::Parser`, `HTTP::Parser::XS`,
`XML::Parser` over expat, `Digest::SHA` and `Digest::MD5`,
`Compress::Raw::Zlib`, `Storable`, `Socket`, `POSIX`,
`Time::HiRes`, `Crypt::URandom`, `String::Compare::ConstantTime`,
and `Mac::FSEvents` where installed. The 12,914 lines above count
none of them. A Perl product standing on CPAN's C as well as its
own is not a weakness in the story; it is the story of the whole
language.

## Measured, not asserted

Method, so you can judge the numbers, and their limits first: no
benchmark script stands in the tree, so these are one run's numbers,
re-measured for this page at the verified commit, not a gate anyone
can re-run from a checkout. The extension built from that commit,
Perl 5.40.5 with interpreter threads, x86_64 Linux, a shared virtual
machine of 4 cores carrying a load average around 5.5 throughout.
Best of seven batches, and every native result checked identical to
the Perl path before it was timed. Absolute times on a quiet machine
will differ; the ratios are the evidence, and only for these inputs.

**The prompt.** No fresh whole-process number is printed here, because
the setup behind the old one - five collectors, colour, a git tree -
is not in the tree to re-run. What stands in the source is the module's
own record of the port: the Perl flow, loading the config, indicator,
path and prompt module graph, measured a median of 129 milliseconds
end to end for an ordinary five-collector state, and the C engine cut
that to about 13. That record is in `Developer::Dashboard::Ps1`'s own
POD, with no machine named beside it, so read it as the reason the port
was done, not as a promise about your prompt.

**HTML escaping**, best of seven batches of 200 calls, through the
product's own dispatcher against its Perl three-pass fallback. Sparse
is 103,000 bytes of ordinary text carrying a short tag every 515
bytes; dense is 108,000 bytes of repeated markup:

| Text | XS | Perl three-pass | Ratio |
| --- | --- | --- | --- |
| Sparse, page-like | 0.023 ms | 0.079 ms | 3.4x |
| Dense markup | 0.280 ms | 1.255 ms | 4.5x |

**Password derivation**, PBKDF2-HMAC-SHA256 at the product's 210,000
iterations, one 32-byte block, best batch: **82 milliseconds native
against 662 milliseconds for a Perl loop over `Digest::SHA` - about
8x**, same digest, same work factor. The win is not a cheaper
derivation; it is 210,000 rounds that never cross the Perl boundary.
Note what this number is not: PBKDF2 is meant to be slow, and the
native path spends the saving on your login not feeling broken, not
on fewer iterations.

**Parallelism** is not given a multiplier here, because the honest
multiplier depends on your cores and your work. What the code
guarantees is the shape: real threads, one interpreter each, no
shared lock around your Perl. [GoRoutine in Perl](GoRoutine-in-Perl)
shows the programs that shape makes possible.

## Build and portability

- **One translation unit.** `xlib/HtmlEscape.xs` includes the six
  headers and pulls in the other five `.xs` files, so MakeMaker and
  `xsubpp` produce one generated C file and one object. The headers
  define static state and say so at the top, with the fix shape
  written down for the day a second unit ever appears. The
  generated C is regenerated on every build, so a checkout's
  timestamps can never ship a stale extension missing an XSUB.
- **Perl's own compiler and flags.** The build uses the compiler
  and `ccflags` of the Perl it is built for, adds `-pthread` off
  Windows and `-ldl` on Linux, and links no OpenSSL, no GTK and no
  AppKit into the extension itself. The Perl floor is 5.40.0.
- **Three platforms, one source.** Linux, macOS and Windows from
  the same `xlib/` - Strawberry Perl is what the Windows installer
  brings and what is tested there, not a constraint the source
  states - with the platform
  differences held behind macros and narrow adapters: pthreads
  against Win32 synchronisation, `poll` against `select`,
  `posix_spawn` against `CreateProcess`, `/proc` against `sysctl`,
  inotify against change notifications. The desktop helper is the
  only per-platform program, built beside the extension - AppKit
  and Foundation on macOS, GTK 3 and AppIndicator through
  `pkg-config` on Linux, shell32, user32 and gdi32 on Windows.
- **A Linux helper toolchain the probe finds missing is not a
  failed install.** No `pkg-config`, no GTK development packages, or an operating system
  with no helper at all: the build prints the reason, skips the
  optional helper, and installs the rest. Set
  `DD_REQUIRE_SYSTEM_MENU_HELPER=1` and the same condition is a hard
  error, for builds that must not silently lose it. That skip covers
  only what the probe detects, plus unsupported operating systems:
  if `pkg-config` finds both packages but the helper compilation
  then fails, the helper stands as a prerequisite of the ordinary
  build and the build fails with it. Absence is skipped; a broken
  toolchain is not. On macOS and Windows the helper is likewise a
  prerequisite of the ordinary
  build, so a missing helper SDK or compiler capability there can
  fail the build whether or not that variable is set.

| Piece | If the native path is unavailable |
| --- | --- |
| Prompt engine | No fallback. A broken install, reported as one |
| GoRoutine engine | No Perl reimplementation. A plain routine also needs a Perl built with interpreter threads, and says so when it cannot start one |
| PBKDF2 | Portable Perl over `Digest::SHA`, same iterations |
| File watching | Portable metadata and content validation |
| HTML escaping | Perl implementation, identical output |
| System menu helper | No menu - and on macOS a `macmenu` collector that is not user-stopped stays out of the prompt and the page strip too, because neither filter checks a helper is running, so it is invisible everywhere. A user-stopped one, unless its prompt visibility is off, still stands in the page strip, though it stays out of the prompt. A defect, named as one |
| Process table | Reported absent, with capabilities named; nothing invented |

## The honest limits

- **A compiler is part of the price.** This is not a pure-Perl
  distribution you can copy anywhere. Installing needs the toolchain
  your Perl was built with, and the extension is tied to that Perl's
  version and architecture - upgrade Perl, rebuild the extension.
- **Parallel routines need interpreter threads.** The engine's
  threads clone interpreters, so a Perl built without them cannot
  start a plain finite routine, and the error names that as the
  likely cause. A routine also costs a thread and an interpreter
  clone, which is far heavier than a goroutine in Go: this buys true
  parallelism in Perl, not a million routines.
- **C is where the sharp edges live.** Allocator pools, descriptor
  reuse, dual-loaded `libcrypto`, recycled pids - the code is full
  of defences because the failures are real, and every defence is
  one more thing a maintainer must understand before changing it.
  The comments carry the reasoning for exactly that reader.
- **The prompt engine is a second implementation of a slice of the
  product.** Config, layers, cron and indicator rules exist in Perl
  for the product and in C for the prompt, restricted to what the
  prompt reaches. The speed is worth it; the obligation to keep the
  two in step is the cost, and it is paid in tests, not in hope.
- **Measured on one busy machine.** The numbers above are evidence
  with a method, not a promise for your hardware, your Perl or your
  collector count.
- **Two of the three menu helpers are unsupported**, as stated
  above. Their lines are counted; their menus are not sold.

## Why bother

Because this is what Perl is for, at full stretch. A language that
lets one product hold a templated web dashboard, a command line, a
skills system and a scheduler in readable Perl - and then, exactly
where it counts, drop through XS into cloned interpreters on real
threads, a prompt that starts like a C program because it is one,
pidfd-pinned process control and an AppKit menu bar - is not a
legacy language being kept warm. It is a language with an engine
room. Developer Dashboard just went down there and built.

## See also

[GoRoutine in Perl](GoRoutine-in-Perl) for the concurrency engine
from the Perl side, [Architecture](Architecture) for where the
native layer sits in the whole, [Prompt](Prompt) and
[Prompt Modes](Prompt-Modes) for the prompt it renders,
[Collectors](Collectors) for the work it spawns and watches,
[Platform Differences](Platform-Differences) for what each platform
gets, [Setup](Setup) for building it, and
[API Reference](API-Reference) for every module's own POD.
