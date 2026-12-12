# Issue 325 Stage 1 - the native termination engine investigation

Robin, for Ryan's adjudication. Research only; no build commissioned.
Master as read: f3564e8ef (issue 313 D2 merged at the top).
All code references are to that master unless a commit is named.

## 1. The current machinery, mapped

Termination of a run command spans three layers today.

### 1.1 The Perl policy layer (WebSocket.pm)

- The serving loop's tick calls _refresh_census once per tick while
  any command producer is live; the census refresh itself is
  throttled to one shared process-table scan per second across all
  producers ($state->{census_at}).
- _process_table builds one scan: Linux reads /proc (every numeric
  entry through _proc_stat); macOS runs one `ps -axo pid=,ppid=,lstart=`
  listing; Windows returns an empty table by design.
- _proc_stat is the single production parser: [state, ppid, start
  token] from /proc/<pid>/stat, the field list anchored after the
  LAST closing parenthesis (the 8a32aa6d0 fix). _process_start_time
  is the per-pid validation read (Linux via _proc_stat; macOS via
  `ps -o lstart= -p <pid>`; elsewhere undef, and no census
  signalling happens there).
- _descendants_of walks the table's parent links breadth-first
  from the command pid. _refresh_census merges the fresh walk with
  recorded entries whose pid still stands in the table under the
  same start token - the orphan-keeping rule.
- Termination proper: _termination_term_step settles every
  producer's target set (recorded census union a fresh walk, from
  one shared scan) BEFORE the first signal, stores the sets on the
  records, then lands the group TERM (_terminate_command ->
  _signal_producer, negative pid, native fallback) and the census
  TERM (_signal_targets: every entry revalidated against its start
  token immediately before its kill(2); a failed validation is
  never signalled).
- _termination_completion_step runs after the one-second interval:
  collect-or-group-KILL per producer, then the stored set KILLed
  entry by entry with the same revalidation. The stored set is
  deleted, so the step runs once per termination.
- Two callers, two shapes (Q's adjudication on PR 323): the
  shutdown teardown (_serve_loop's exit block) runs
  _terminate_with_escalation whole - TERM step, a sliced wait of
  up to one second ending early when _termination_standing reads
  false, completion step. The idle reaper (_reap_idle) never
  blocks: the TERM step at the expiry sweep, the completion step
  from the terminating branch on a later sweep once the interval
  has passed, the record freed only when the collection has
  landed (or is moot) and no stored set remains.
- Collection is _collect_ended_producer (issue 291's never-waits
  three-state helper): POSIX waitpid WNOHANG under local $? (-1
  moot on ECHILD); Windows registry-based - is_spawn_child gates,
  process_exited reads, release_child drops the kept handle.
  _terminate_command collects through it when the pid has already
  exited; the natural-exit finalise in _tick_command also uses it.
- The command wrapper (the $^X -e program the spawn runs) prefixes
  a subreaper syscall on Linux: the command becomes subreaper for
  its own subtree, so orphans are adopted by the command rather
  than init and stay reachable by the walk while it lives.

### 1.2 The native layer (GoRoutineProcessNative.h / .xs, GoRoutine.pm)

What is already native, and why it must be:
- spawn itself (posix_spawnp on POSIX; CreateProcessA on
  Windows), including the named-pipe-born-overlapped stdin pipe
  (issue 272 part 1) and its registry.
- The Windows Job Object path (issue 313 D2): a job_object spawn
  is created suspended, the job is created with
  KILL_ON_JOB_CLOSE, the process is assigned before ResumeThread,
  and the job is registered by pid in a native registry.
  terminate_process consults the registry first (TerminateJobObject
  over the whole membership, the lock held across the call -
  58c6e5214) and falls back to the single process; wait_process
  closes the job after a successful wait; close_job is the
  Perl-side close used by _wait_process_wrapper, reap_child and
  release_child. dd_job_register reports allocation failure to
  the spawn, which runs its cleanup before propagating
  (4066ada8d).
- The registry seams in GoRoutine.pm: spawn bookkeeping
  ($_SPAWN_CHILDREN), reap_child, release_child, is_spawn_child,
  process_exited and wait_process (the native pair), and the two
  unexported helpers close_job and subreaper_syscall (the latter
  vouches the SYS_prctl number and the PR_SET_CHILD_SUBREAPER
  constant to the Perl wrapper).

### 1.3 Adjacent readers (named, out of the engine's scope)

The process table has other readers - CollectorRunner.pm and
RuntimeManager.pm read /proc and ps for collector supervision,
ProcessSupervision.pm and ActionRunner.pm for their own
lifecycle work. They are not part of command termination and the
engine question does not cover them; they are named here because
the ticket asks for every reader, and because any "one parser"
argument must be honest that it would cover the termination
parser and the test helper, not the whole product.

The test side carries its own parser: t/1112's helper reads /proc
after the last closing parenthesis by rindex - the shape the
product parser was corrected to match. The two parsers agreeing
is currently a discipline, not a construction.

## 2. What a native engine would own, and what stays in Perl

Candidates to move native, judged one by one:

- The process-table read and parse (one parser, in C): the
  strongest candidate. It is the site of the only shipped defect
  in this machinery (the parenthesis case), it is pure data
  extraction with no policy in it, and a single implementation
  ends the product/test-helper divergence class by construction
  for the product side.
- The descendants walk over that table: arithmetic over the
  parsed rows; moving it with the parser keeps the per-refresh
  cost in one place. No policy in it either.
- The validate-and-signal step: natively, this gains the one
  correctness improvement Perl cannot offer - pidfd. On Linux
  5.1+, pidfd_open on a census pid pins the process identity;
  pidfd_send_signal signals exactly that process or fails if it
  exited. The revalidate-then-kill pair in Perl is two syscalls
  with a live (if microscopic) recycling window between them;
  the pidfd form closes it atomically. This is the only place
  where "native" means "more correct", not just "faster".
- The escalation sequence (TERM, interval, KILL): NO policy-free
  content in it. Its timing contract (one second, sliced waits,
  the reaper's split across sweeps, the record bookkeeping
  around terminating_at/killed/termination_targets) is the
  ruled behaviour Michael's WebSocket rulings and Q's
  adjudication shaped. It stays in Perl (see section 4).
- What stays in Perl regardless: the subscription and producer
  bookkeeping, the grace and idle policy, the census merge rule
  (a policy about which entries survive a refresh - it reads
  naturally over a natively-supplied table), the collection
  helper's three-state contract with the serving loop, and every
  seam the pins drive directly (pin 6 and pin 8 call
  _terminate_with_escalation and _reap_idle as Perl functions;
  the contract the requirements name - "the existing termination
  suites pass unchanged" - is most safely kept by keeping those
  entry points Perl).

## 3. The edge-case census

Each case closes with a pin or a documented reason. "Pinned"
names the suite that proves the behaviour today.

1. A descendant's name carries spaces. Handled by construction:
   the field list starts after the last closing parenthesis, so
   spaces inside the name never reach the split. The mechanism
   is the same one pin 9 proves for parentheses (t/1112 test 39).
2. A descendant's name carries a ") " sequence. PINNED -
   t/1112 test 39 (the parenthesis case; red at the first-paren
   parser, green at 8a32aa6d0 and after).
3. A name truncated at the kernel limit (comm is 15 bytes plus
   NUL): the truncated name can end with any byte, including a
   parenthesis - but no field after comm in /proc/<pid>/stat
   contains a ')', so the last ')' on the line is always comm's
   own closing parenthesis, whatever the name holds.
   Documented reason it cannot break the anchor.
4. A zombie descendant at termination. PINNED - t/1110's pair
   counts zombies as gone; _pid_alive reads state Z as gone, so
   the escalation's wait never stalls on an uncollected child.
5. A process vanishing mid-walk (between the directory read and
   the stat open, or between the census and the signal).
   _proc_stat returns undef and the entry is skipped; at signal
   time the validation read fails and the entry is never
   signalled - the failure direction is always towards not
   signalling. Documented; the no-signal-on-failed-validation
   half is pinned by t/1112 pin 6 case A.
6. A descendant born after the run starts, while the tree is
   reachable. PINNED - t/1112 pin 2 (famlate).
7. A descendant orphaned by its intermediate's exit. PINNED -
   t/1112 pin 3 (famorphan), held by the census merge rule; on
   Linux the subreaper adoption also keeps it inside the walk
   (pin 5).
8. The final-interval residual: a descendant born AND orphaned
   entirely inside the last census interval, or born escaped
   from a TERM-surviving intermediate after the TERM step's
   final walk. Documented limit, named in t/1112's header: the
   mechanism's last census is the TERM-step walk, and a process
   that never stood in any table the machinery read cannot be
   validated, so it cannot be signalled. It cannot be closed by
   any census cadence; only the group signal (for in-group
   births) and the Windows job (membership from birth) cover
   parts of it.
9. Pid recycling at the validation boundary. PINNED for the
   recorded-token form - t/1112 pin 6: a census entry whose
   token no longer matches is never signalled; the matching
   entry is. The residual form - the pid recycled in the
   microseconds between the validation read and the kill - is a
   documented race no userspace re-read can close; the pidfd
   form (section 2) is the only atomic close, and is a native
   engine's strongest single argument.
10. An entry the reader cannot open (another user's process
    under hidepid, a process exiting under the read). The open
    fails, the entry is skipped - the safe direction.
    Documented.
11. The table under hidepid or a restricted mount: the census
    sees only what the serving user may see. The dashboard's
    commands run as the serving user and their descendants
    inherit that, so the census is complete for its purpose.
    Documented. If /proc is absent entirely, _process_table
    returns empty and termination degrades silently to the
    group signal (and the job on Windows) - named here as a
    degradation with no warning surface; a build should decide
    whether it deserves one.
12. A pid namespace (container): the serving process sees only
    its own namespace, and its descendants share it, so the
    census is complete within it. Documented.
13. The macOS token's resolution: lstart strings carry one-second
    granularity, so two different processes under one recycled
    pid within the same second validate as the same process on
    macOS. Documented weakness of the leg's table source; the
    Linux token (clock ticks since boot) does not have it. A
    native macOS census (libproc's proc_pidinfo gives the exact
    start time in timeval form) would close it - the only leg
    where native improves the token itself.
14. The macOS parenthesis case: cannot occur - the ps path never
    reads comm. Documented reason.
15. Windows job edges: membership is inherited at creation and
    no API lets a process leave its job; breakaway requires the
    job to allow it, and the engine's job does not set
    BREAKAWAY_OK, so a breakaway attempt fails. A job_object
    process is created suspended, so nothing it spawns predates
    assignment. The spawn failure paths (create, assign,
    register) each terminate the suspended process and close
    every handle before propagating - proven on the box (Peter's
    spawn scenarios at 4066ada8d) and by Owen's review; the
    register path is unpinnable from Perl, as the earlier native
    findings were. Documented with that evidence named.
16. A command that clears its own subreaper flag: named in
    t/1112's header as not covered by the adoption; the census
    merge is the net (case 7). Documented.
17. Table size: the refresh cost is linear in the process count
    (measured in section 4) and throttled to once a second, only
    while a command producer is live. Documented with the
    measurement.
18. The producer's own pid: never a census target - the walk
    excludes its root by construction, and the producer's
    collection runs through the registry seams, not the census.
    Documented from the code.
19. Start-token stability: the token is field 22 of the stat
    line (19 after comm), a stable kernel ABI, in clock ticks
    since boot - wall-clock changes cannot move it. Documented.
20. A descendant that is itself a subreaper for a deeper tree:
    the walk follows parent links regardless of which ancestor
    adopted a process, and the census merge holds entries the
    walk loses. PINNED in shape by t/1112 pins 1 and 3.

## 4. The costing

Measured on this VM (23 processes in the table): one full
_process_table + walk cycle costs about 0.7 ms, i.e. about
0.03 ms per process, linear in the table size; a validation
read costs about 0.02 ms. On a loaded developer machine with
roughly 1,000 processes the refresh would cost roughly 30 ms
once a second, only while a command runs - noticeable, not
painful. Performance is therefore NOT the case for the engine;
the case rests on the parser-divergence class (section 1.3),
the pidfd atomicity (case 9), and the macOS token (case 13).

Build and distribution (Peter's consult evidence, from runs he
executed or read live; estimates marked as his): testing-v1
builds from source on every leg, and build 672's console
carries the measured full source build times (Makefile.PL,
pm_to_blib and the XS compile together): Linux AMD64 3 s,
Linux ARM64 3 s, macOS 4 s, Windows x64 9 s, Windows ARM64
17 s. The native share is small - the distribution compiles
the Dashboard XS, the GoRoutineProcess XS in xlib, and on
macOS the system menu helper. What breaks most often is not
compilers but stale generated artefacts: proof 528 is the
standing example (a stale tracked generated C file produced a
.so with zero run_ps1 symbols; the build reported success and
only a symbol check caught it), and the Windows legs are the
slowest and most fragile (the item 101 arc took four rounds
over tree pollution and a link failure). On release: dzil
build compiles nothing - it assembles the source tarball
(6.58 shipped at 3,552,742 bytes, mostly tests), so native
growth adds source files, not binaries; the compile cost
lands where it lands today, on the leg builds and on user
installs; and the release's artefact gate installs the built
tarball with cpanm on the release node before any upload, so
a native build break fails the release in the gate, before
PAUSE. Growing the existing XS needs no dist.ini change
(xlib is already gathered); a second component needs
Makefile.PL wiring, and any file it generates at build time
must never be tracked or shipped stale (the 528 shape).
On the Windows box: Strawberry Perl 5.40.5's own toolchain,
staging by git archive in about a minute, the build inside a
few minutes; each of the four PR 323 heads went from fetch to
a full four-scenario verdict in roughly 20 minutes of wall
time, the box portion about 5. The sandbox and loop surfaces
carry the honest complications: the shared loop checkout
accumulates untracked build artefacts that can shadow a
fresh build in a local run (the trigger's cat-file check
validates the commit, not the artefacts); the Windows ARM64
leg cannot be hand-proved at all (SSH refused for both
accounts, a standing host-side block), so a native change
proves there only through Jenkins; the legs themselves are
safe, since testing-v1 re-unstashes clean source per leg per
round. Peter's summary: at this scale a second native
component is cheap in build seconds and tarball size; its
real cost is discipline - generated-file hygiene, Windows
staging cleanliness, and one more thing provable only on the
boxes, where a full proof cycle is minutes, not hours. That
evidence supports the bounded shape in section 5: growing
the existing XS (no dist.ini change, no new component) is
the cheapest native step available.

Portability: the engine's Linux form is /proc parsing in C -
direct. The macOS form is a different source entirely (libproc
or sysctl), so "one parser" is true per-platform, not across
platforms; the five legs carry two native census sources plus
the Windows job path. Testability: the week's record is the
warning - three of the four Q findings on this machinery were
native-side and unpinnable from Perl (the job-lock race, the
register croak, and the overlapped-pipe history before them).
Every function that moves native leaves the pin surface unless
the build ships its own seam for exercising it; the Perl layer
today is exercised by 39 t/1112 tests plus t/1110, t/1096 and
t/1103 driving real servers and the termination seams directly.

Risk of moving proven logic: the machinery at master is the
product of five adjudicated rounds in two days (the reaper
split, the never-waits collection, the last-paren parse, the
lock discipline, the register failure shape). Its behaviour is
pinned at 8,000+ tests per proof. A rewrite into C re-opens
every one of those adjudications to a new implementation's
reading of them.

## 5. Recommendation

Build a bounded native step, not a native engine:

1. Move the process-table read, the parse and the descendants
   walk into the existing XS as data-returning primitives (one
   parser per platform; the macOS source reads the exact start
   time, closing case 13). The Perl layer keeps the census
   merge, the target settling and both escalation steps exactly
   as they stand, consuming the native table.
2. Add the validate-and-signal primitive on Linux over pidfd
   where the kernel offers it (5.1+), falling back to the
   current revalidate-then-kill where it does not - closing
   case 9's residual, the one correctness gap Perl cannot
   close.
3. Require the build to ship an exercise seam for the native
   paths (a test-only entry point the suites can drive), so
   the moved surface stays pinnable; the week's unpinnable
   native findings are the evidence for making this a
   requirement, not a hope.
4. Do NOT move the escalation sequence, the collection
   contract, or any policy: no measured cost justifies it, the
   timing semantics are the ruled behaviour, and the pins
   drive those seams as Perl.

Expected effect: the divergence class ends (one product
parser), the validation race closes where pidfd exists, the
macOS token becomes exact, the per-second cost drops by an
order of magnitude - and the pinned behaviour, including every
suite named in the requirements, is untouched in shape.
