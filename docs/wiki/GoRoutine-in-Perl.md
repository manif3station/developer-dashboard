<!-- verified-at: cdf579729e1ebc447b4efce60ac4f194222feaa3 -->
# GoRoutine in Perl

> Authored in the repository under docs/wiki. Verified from the code
> at the verified commit named in the footer of this page: the
> `Developer::Dashboard::GoRoutine` POD and code, the C and XS engine
> under `xlib/`. Two passages were verified at a newer commit,
> `59830558c96dc94aa2c64328335ea51a3590b8e3`: the recognised-options
> snapshot passage below the ithreads table, on each recognised key
> being read from the caller's hash exactly once, and the source
> guard paragraph near the end, on the token judge that checks for a
> direct Perl `fork` in the library and its tests. The page as a
> whole was not re-verified there, so no whole-page move of the
> verified commit is claimed.
> Every
> program on this page was run live
> against that code, and the output shown is the output it printed;
> the two timing lines in it - an elapsed time and a beat count -
> vary with the machine and its load, and are marked where they
> stand.
> The repository is the source of truth, and the module's own POD,
> indexed in [API Reference](API-Reference), is the reference for
> arguments, return values and exceptions.

**Developer Dashboard carries its own port of the Go goroutine model,
written for Perl.** You start a routine with `go`. Routines talk
through named channels. You wait on several channels at once with
`choose`, wait for a crew with a `waitgroup`, and cancel work through
a `context`. Underneath is a concurrency engine written in C, inside
the distribution's one XS bundle. No separate distribution to install,
no Perl `threads` module in your code, no `fork()` that stops working
the moment the program reaches Windows. The `threads` point must not
be misread: **not loading `threads` is not threadless.** A plain `go`
callback needs a Perl built with interpreter threads (ithreads),
because the C engine clones the interpreter through Perl's own C API.
The split is set out before the first example, so no example on this
page claims more than the code keeps.

## Which part needs ithreads, and which does not

| Form | Needs ithreads Perl? | What actually runs |
| --- | --- | --- |
| Plain `go sub { ... }` and `go name(args)`, including the sleeping example below | **Yes** | The C engine clones the calling interpreter (`perl_clone`, compiled only under `USE_ITHREADS`) and runs the Perl callback on a native thread. Without ithreads `go()` dies synchronously, inside the module, saying it could not start an engine thread and that this Perl may have been built without interpreter threads; the same message covers other engine-thread start failures. There is no automatic threadless Perl-callback fallback |
| `context(after => ...)` | **Yes** | Its watcher is another parallel Perl callback on the engine, with its own die if the watcher cannot start. It may be started inside a plain routine too: the watcher is itself a plain routine standing on named channels, with no triggered routine and no cloned record, and a stop that succeeds - the stop function returning 1 - wins over a later cancel. It retries sending the stop for up to 15 seconds and returns 0 if the context is done first or the watcher has still not taken it by then, and a stop that returned 0 for the timeout prevents nothing: a later cancel can still run the code. Cancelling a context from a routine is likewise allowed and effective |
| Triggered `after`, `every`, `readable`, `writable` and `pid` forms, and `repeat => 1` alone (due at the next pump) | No, in source | C only waits on timers and IO readiness and samples pids; the Perl routine table, pump and dispatch are Perl. Nothing fires unless the main interpreter pumps. The complete list of pumping places is a direct `pump` call, `wait_all`, a blocking channel send or receive on the main interpreter, a blocking `choose` with no default on the main interpreter, `waitgroup(wait)` on the main interpreter, a database-proxy call on the main interpreter waiting for its owner, and the exit drain - so a main program asleep in ordinary `sleep` fires no timer. Callbacks run **synchronously on the main interpreter**, not in parallel: an ordinary sleep, blocking read or CPU stretch stalls the others, while the pumping waits just named pump re-entrantly (bounded at 100 nested pump calls). A pid is polled, never waited on directly, but it does bound the wait: while a pid trigger stands, the C wait runs in slices of at most 25 milliseconds and resamples the pids after each, so while that C wait is running an exit is seen within 50 milliseconds however far away the next timer stands, and a handled signal does not restart or extend the wait's own end. The 50 milliseconds is C wait time only: it excludes time on the Perl side, so a blocking callback, a `%SIG` handler when Perl runs it, or ordinary code between pumps delays the next sample by however long it takes - a main program asleep in ordinary `sleep` still samples nothing |
| `spawn(\@argv, \%options)` | No, in source | A separate operating system process natively (`posix_spawnp` on Unix, ANSI `CreateProcessA` on Windows). Genuinely parallel because it is another process, not a routine inside this one |

Two edges of that table. An unknown or misspelled option is never
checked or refused. On its own - when no recognised trigger and no
true `repeat` remains - the call is silently a plain `go`, and dies
without ithreads. Beside a recognised trigger or a true `repeat`,
the unknown option is simply ignored and the triggered form stands.
Recognised options are judged as first read: `repeat`, `after`,
`every`, `readable`, `writable` and `pid` are each read from the
caller's hash exactly once, at the top of the call, and
classification, the worker refusal below, IO validation and
registration all read that one snapshot; unknown keys are never
read at all. A hash that changes its answers between reads - a
tied hash, say - can therefore neither classify one way and
register another, strand a pending record with no trigger, nor
move a timer deadline after the verdict. And triggered callbacks belong to the main interpreter
alone. A triggered call inside a plain `go` worker is **refused**:
it dies catchably, naming the worker restriction, before any id,
record or C registration - and before IO validation, so even a bad
descriptor there dies naming the worker. The refusal covers exactly
the shapes that would take the triggered road: a true `repeat`, or
any defined `after`, `every`, `readable`, `writable` or `pid`,
combined forms included. An empty hash, a false `repeat` and
undefined trigger keys stay plain, so plain `go` inside a routine,
channels, waitgroups and context cancellation are unaffected. The
reason is the shape of the machinery: a worker's routine table and
id counter are clone-time copies, while the C trigger lists are
process-global and unlocked, so a worker registration could stand
under an id main mints again and fire main's different routine in
silence. Handle `kill` and `timeout` are main-interpreter controls
for the same reason: called inside a plain routine they throw,
naming the restriction, rather than cancelling main's trigger
through a cloned record or silently doing nothing. Handle reads
inside a routine are bounded by the clone: a handle whose record
stood when the routine started reads that record as it stood then,
never main's later state, while a handle main created after the
routine started, sent in over a channel, has no record in the
routine's table at all, so `status` and the other reads throw
`invalid go routine handle` there rather than returning a
snapshot. There is no built-in registration service
to ask over a channel - a main interpreter standing in `wait_all`
is pumping, not receiving requests - so arrange registration on the
main interpreter before the work starts, or design that receiving
loop yourself.
The threadless paths above are read from source; no threadless run
is shown on this page.
So the honest claim is narrower and still worth making: the engine
core, channel and context registries, event wait and process layer
are C cores under a Perl API - the codec, `choose`, pump, dispatch
and spawn wrappers are Perl - and your code manages no thread objects
and marks no variable `:shared`. But parallel **Perl** callbacks
stand on an ithreads Perl. Check yours with `perl -V:useithreads`:
`useithreads='define'` is yes, `undef` is no. The last program in
the Timers, sockets and processes section below, the triggered timer
plus `spawn`, is the threadless pair; that section opens with a
plain-`go` socket program, and the example immediately below is
ithreads work.

This is not a costume. On an ithreads Perl, a plain routine runs
genuinely in parallel,
on its own native operating system thread, carrying its own Perl
interpreter cloned and owned by the C engine. A routine can sleep,
block on a socket or chew through CPU work without stalling the
main interpreter or other routines, machine and shared registries
aside. Here is that ithreads claim in one small program: ten
routines, each sleeping for a second. On a Perl built without
interpreter threads this program does not run slowly - the first
plain `go` dies by name.

```perl
use strict;
use warnings;
use Developer::Dashboard::GoRoutine;
use Time::HiRes qw(time);

my $started = time;
for my $i (1 .. 10) {
    go sub { sleep 1; channel(send => 'done', $i) };
}
my @done = sort { $a <=> $b }
    map { channel(receive => 'done') } 1 .. 10;
wait_all();
printf "routines: %s\n", join ' ', @done;
printf "elapsed: about %.1f seconds, not ten\n", time - $started;
```

```text
routines: 1 2 3 4 5 6 7 8 9 10
elapsed: about 1.2 seconds, not ten
```

Ten seconds of sleeping, done in about one in that one run. Yours
can differ materially, not only in the decimal: the ten interpreter
clones are made serially under the engine registry, and clone cost
grows with everything the program has loaded. That is the point of the
whole page, and everything below is the machinery that makes it
ordinary.

## Why Perl needed this

Perl has never had a comfortable answer to "do these things at the
same time, on every platform".

- **`fork()`** is elegant on Unix and simply not a native idea on
  Windows, where Perl emulates it with threads and a long list of
  caveats. A product that runs on Linux, macOS and Windows cannot
  build its collectors, services and tools on it.
- **Perl's own `threads`** machinery is heavy and complicated to use
  directly: thread objects to manage, shared variables to mark, and
  shared state as the path of least resistance, which is exactly how
  concurrent code interferes with itself.
- **Event loops** make everything share one thread and one rule: never
  block. One slow callback, one blocking read, one library that sleeps,
  and the whole program stands still.

Go solved the shape of this problem beautifully: cheap-looking
routines, channels instead of shared memory, a select statement,
wait groups and contexts. Developer Dashboard took that shape
seriously and built it for Perl, in C, under a plain Perl API. The
Go proverb holds here in full: do not communicate by sharing memory;
share memory by communicating. Between plain routines there are no
shared Perl variables; a main-registered triggered callback is not
copied anywhere - the main interpreter's routine table retains its
code reference and it runs on that interpreter, seeing its variables
and closures as they stand when it fires. There is no other kind:
a triggered call inside a plain `go` worker is refused before any
registration, as above. Shared
things do stand, named: the C channel,
waitgroup and context registries (context values themselves cross by
value), a handle sent on a channel as the same open stream, and a
database proxy executing against the owner's live handle, all set
out below. An earlier form of this engine offered a `share`
function; the parallel engine retired it, because Go has no
equivalent and shared state is how routines interfere with each other.

## The Go shape, in Perl

| Go | Developer Dashboard |
| --- | --- |
| `go f(args)` | `go greet('Perl')` or `go sub { ... }` |
| `ch := make(chan T)` | Nothing to make: the name is the channel, and first use creates it |
| `ch <- v` | `channel(send => 'jobs', $value)` |
| `v := <-ch` | `my $value = channel(receive => 'jobs')` |
| `make(chan T, n)` | `channel(slot => 'jobs', $n)`, changeable at any time |
| `close(ch)` | `channel(close => 'jobs')` |
| `select` | `choose(...)`, with receive cases, send cases and a default |
| `sync.WaitGroup` | `waitgroup(add / done / wait => 'crew')` |
| `context.Context` | `context(...)`: cancel, cause, timeout, deadline, values, done channel |
| Waiting in `main` | `wait_all()`, plus a drain at normal process exit, its deadline checked only between pump calls |
| `os/exec` | `spawn(\@argv, \%options)` and the native process API |
| Timers and readiness | Triggered routines: `after`, `every`, `readable`, `writable`, `pid` |

Two deliberate differences are worth naming proudly, because they are
Perl-shaped rather than Go copied blindly. Channels, waitgroups and
contexts are **named**: no channel variable has to be captured in a
closure or threaded through every call, because the name is the
channel. And what a channel carries is decided by the value's kind,
so plain data, code references, open handles and database handles
each cross on sensible terms, set out below.

The functions are exported by `use Developer::Dashboard::GoRoutine`,
and importing `Developer::Dashboard` makes them available with no
import list at all. See [Perl Modules](Perl-Modules) and
[Embedding](Embedding) for the wider ways in.

## Routines

A plain `go`, on an ithreads Perl, starts a Perl callback in
parallel and returns nothing.
That is by design, and it is the Go shape: there is no handle, no
process id and no name to wait on. Waiting for one routine is
receiving on a channel it sends on when it finishes; waiting for a
set is a waitgroup; waiting for everything is `wait_all()`;
cancellation travels through a context. A plain routine that dies has
its error caught by the engine and simply ends, so work that can fail
in a way the caller must hear about should send its result, or its
failure, on a channel.

The named-call form reads the way Go reads. A small source filter
rewrites it while the importing file compiles, with the arguments
evaluated in the caller first:

```perl
use strict;
use warnings;
use Developer::Dashboard::GoRoutine;

sub greet {
    my ($name) = @_;
    channel(send => 'greetings', "hello, $name");
}

go greet('Perl');
print channel(receive => 'greetings'), "\n";
wait_all();
```

```text
hello, Perl
```

What a routine captures crosses with it as a copy, not as the variable
itself: what the routine changes stays inside the routine, and results
come back through a channel. Inside a routine, Perl `exit` is scoped
to that routine: it unwinds the routine instead of terminating the
whole process. `exit` in the main interpreter keeps its normal
meaning.

`wait_all()` waits until no finite routine is outstanding in the
calling interpreter: the ones started before the call, and any a
routine or callback starts there during the wait itself, since the
wait re-reads what is outstanding after every pass. Repeating
routines are services, not tasks, and are not waited for. Two
limits stand on that. A worker interpreter cannot register a
triggered routine at all - triggered `go` there is refused - so no
triggered routine stands outside the caller's table; but inside a worker interpreter
`wait_all()` returns at once and waits for nothing. And a plain
routine a timer callback starts during the wait can hang the wait
if it blocks on a later main-thread timer: the next pass joins the
routine before that timer can fire, so the main thread waits on a
thread that is waiting on the main thread. None of those cases is a full
wait, and none is named here as one. Call it - do not rely on
exit. At normal process exit an
`END` block on the main interpreter - a worker's returns at once,
since its cloned table must not cancel main's services through the
process-global triggers - cancels repeating routines and drains pending triggered
routines against a 30 second deadline - checked only between pump
calls, not between callbacks, so one pump call can dispatch every
ready and due callback, and any that become due while it runs, well
past the deadline even where every callback returns; a triggered
callback that blocks after dispatch holds exit until it returns,
however long that is - but a plain
`go` routine never
registers in the table that drain reads, so a plain routine started
and never waited for is abandoned at exit, its work unfinished.
That is a defect, named as one, and `wait_all()` is the way round it
today: it does wait for plain engine routines.

## Channels

A channel is a named queue. With no slot set it is Go's unbuffered
channel: a send waits until a receiver takes the value hand to hand.
`channel(slot => 'name', $n)` sets how many values the queue holds,
and the size is dynamic: it can be raised or lowered at any time, even
while sends and receives are under way. Closing a channel wakes every
waiter; receivers drain what is queued, in order, and then receive an
undefined value. A send on a closed channel, a second close and a
negative slot all die loudly at the call site.

```perl
use strict;
use warnings;
use Developer::Dashboard::GoRoutine;

channel(slot => 'jobs', 2);
go sub {
    channel(send => 'jobs', { id => $_, status => 'done' })
        for 1 .. 3;
    channel(close => 'jobs');
};
while (defined(my $job = channel(receive => 'jobs'))) {
    print "job $job->{id}: $job->{status}\n";
}
wait_all();
```

```text
job 1: done
job 2: done
job 3: done
```

Take care with spelling: no name is ever wrong, so a misspelt name is
simply a second, empty channel, and a receive on it waits for a send
that uses the same misspelling.

### What a channel carries

This is where a Perl port has to do work Go never faces, because each
routine has its own interpreter and no value can simply be pointed at
from both sides. Values cross between interpreters as bytes, through
the module's own transport codec, and the C registry only ever holds
bytes: it never touches a value owned by another interpreter.

- **Plain data crosses by value.** Scalars, nested structures and
  objects built from them are copied node by node, blessings kept,
  shared references and cycles keeping their identity. Byte strings,
  UTF-8 strings and numbers stay distinct. Later changes on either
  side do not cross, and damaged bytes are refused rather than guessed
  at.
- **A code reference crosses as a snapshot** taken at send time,
  rebuilt at the receiver with the values its closed-over variables
  held when it was sent. Work itself can be sent on a channel. A code
  reference with no Perl body, such as an XSUB, or one that cannot be
  deparsed, dies at the send.
- **A handle crosses as the same open stream**, never a copy of it:
  the descriptor is duplicated into the engine's registry, buffered
  data is flushed first, and the receiver shares the stream's position
  and connection, in the sender's class where there was one. A socket
  crosses as the same connection.
- **A database handle never crosses itself.** It stays in the
  interpreter that opened it and the receiver gets a proxy; method
  calls are marshalled back to the owner and executed against the live
  handle, so a `prepare` through the proxy returns a statement-handle
  proxy in its turn. A call chain that would wait on an interpreter
  already blocked in the same chain dies as a deadlock instead of
  hanging.

## Choose: select, in plain English

`choose` waits on several channel operations at once and proceeds with
the first one that becomes ready. It is Go's select statement under a
name that clashes with nothing in Perl. A receive case delivers its
value through an `into` reference as part of the choose itself; a send
case names its channel and value; a default case makes the whole thing
non-blocking. When several cases are ready at the same moment there is
no fixed bias between them: over repeated calls each ready case fires
its fair share, as in Go.

```perl
use strict;
use warnings;
use Developer::Dashboard::GoRoutine;

go sub { sleep 2; channel(send => 'slow', 'tock') };
go sub { channel(send => 'fast', 'tick') };

my ($fast, $slow);
my $fired = choose(
    { receive => 'fast', into => \$fast },
    { receive => 'slow', into => \$slow },
);
print $fired == 0 ? "fast won: $fast\n" : "slow won: $slow\n";
# The other channel, whichever one did not win.
print 'then: ', channel(receive => $fired == 0 ? 'slow' : 'fast'), "\n";
wait_all();
```

```text
fast won: tick
then: tock
```

## Wait groups

A waitgroup is a named counter for one set of routines. Add one per
routine before it starts, each routine marks itself done as it
finishes, and the wait returns when the counter reaches zero. A
counter driven below zero dies loudly at the call site, as a negative
WaitGroup counter does in Go.

```perl
use strict;
use warnings;
use Developer::Dashboard::GoRoutine;

channel(slot => 'reports', 3);
for my $name (qw(alpha beta gamma)) {
    waitgroup(add => 'crew');
    go sub {
        sleep 1;
        channel(send => 'reports', "$name finished");
        waitgroup(done => 'crew');
    };
}
waitgroup(wait => 'crew');
print "$_\n" for sort map { channel(receive => 'reports') } 1 .. 3;
print "the whole crew is done\n";
```

```text
alpha finished
beta finished
gamma finished
the whole crew is done
```

The reports are sorted before printing on purpose. One consequence of
genuine parallelism is worth knowing: output printed by routines
running at the same time interleaves, so routines that must present
output in order should pass it through a channel to one place that
prints it. That is not a defect to apologise for; it is what running
at the same time means.

## Contexts: cancellation, deadlines and values

A named context carries three things down a chain of routines:
cancellation, deadlines and request-scoped values. The family is
complete in Go's shape: `background` and `todo` roots, `with_cancel`,
`with_cancel_cause`, `with_timeout`, `with_deadline`, `without_cancel`,
`cancel`, `err`, `cause`, `deadline`, `after` (Go's `AfterFunc`, with a
stop function) and `set` / `get` values that a child reads up the
derivation chain. Cancelling a parent cancels everything derived from
it that is still attached; the cascade never runs up. A context made
with `without_cancel` is the deliberate exception: it is detached, so
its done channel does not wake just because its parent was cancelled.
Every context has a done channel, the
channel named with the reserved `:done` suffix, so a routine can watch
for cancellation with a plain receive or a `choose` case, using the
machinery it already has.

```perl
use strict;
use warnings;
use Developer::Dashboard::GoRoutine;

context(background => 'root');
context(with_timeout => 'job', parent => 'root', seconds => 1);
go sub {
    my $beats = 0;
    while (!defined context(err => 'job')) {
        $beats++;
        select undef, undef, undef, 0.2;
    }
    channel(send => 'result',
        "stopped after $beats beats: " . context(err => 'job'));
};
print channel(receive => 'result'), "\n";
wait_all();
```

```text
stopped after 5 beats: deadline
```

The beat count is that run's own: five 0.2 second sleeps inside a
one second deadline is the ordinary shape, and a loaded machine can
print one either side of it.

Cancellation is cooperative, exactly as in Go: a routine watches its
context and stops itself, and a routine that never looks is never
forced. Context deadlines are closed by the engine itself, from its
own sweeper thread, whether or not any Perl code is pumping an event
loop at the time. Contexts are not triggers, and the worker refusal
above does not touch them: `context(after => ...)` may be started
inside a plain routine, its watcher a plain routine on named
channels with no cloned record, a successful stop - the stop
function returning 1, within its 15 seconds of retries - winning
over a later cancel while a stop that returned 0 because the
watcher never took it prevents nothing, and cancelling a context from
a routine is allowed and effective, since context state lives by
name in the locked registry.

## Timers, sockets and processes

A `go` with triggers is a service routine. It keeps a main-thread
dispatch, driven by a Perl pump over a C wait that waits on timers and IO
readiness and samples pids, and it returns a handle with `status`, `is_running`,
`age`, `error`, `kill`, `cancel_requested`, `is_killed` and `timeout`.
Registration is main-interpreter only, refused inside a plain routine
as above, and so are `kill` and `timeout`: inside a routine they
throw naming the worker restriction. Reads there see only the
clone: a record that stood when the routine started, as it stood
then, and `invalid go routine handle` for a handle main created
afterwards and sent in.

| Trigger | Fires |
| --- | --- |
| `after => $seconds` | Once, that long after the call |
| `every => $seconds` | Each time the interval passes, until killed, failed or the process exits |
| `readable => $fh_or_fd` | When the handle or descriptor is ready to read; sockets on Windows |
| `writable => $fh_or_fd` | When it is ready to write |
| `repeat => 1` | With an IO trigger, keeps it registered after it fires; alone, due at the next pump |
| `pid => $pid` | When sampling finds the named process exited, not only gone: on POSIX the check is `waitid` with `WEXITED`, `WNOHANG` and `WNOWAIT`, so an exited but unreaped child - a zombie still in the process table - counts as exited without being reaped by the check, while a process that is not a child is judged by whether it still exists. A pid is polled, never waited on directly: while a pid trigger stands, the event wait runs in slices of at most 25 milliseconds and resamples the pids after each, so while that event wait is running an exit is seen within 50 milliseconds however far away the next timer stands, and a handled signal does not restart or extend the wait's own end. That bound is event-wait time only, not a whole pumping call: the slices end at the caller's own bound when that is nearer, nothing is sampled while the main interpreter is outside the wait, and a blocking callback, a `%SIG` handler when Perl runs it, or ordinary code between pumps delays the next sample by however long it takes |

Triggers can be combined: the callback runs when any of them fires.
The loop is Perl: the pump first dispatches routines made ready by a
channel send or close, then the C wait - `poll` on Unix, `select` on
Windows, on a monotonic clock - returns at most one due routine id
at a time, by design, because the wait consumes that trigger as it
returns it. Perl dispatches that one, then re-waits with a zero
bound for anything else already due, so no batch stands consumed but
undispatched while a callback blocks, and a callback that registers
or cancels other routines cannot corrupt a list it was dispatched
from. Routine timeouts are checked in Perl after the wait, and
pending database-proxy calls are serviced before the pump returns. The web frontend's SSL stepping runs
as repeating routines of exactly this kind, one per accepted client,
each stepping its own client's state machine every 0.05 seconds.

Blocking work, though, does not need a trigger at all. A plain routine
can simply block, because it has a thread and an interpreter of its
own. Here a routine blocks in a socket `accept` while the main program
carries on and connects to it:

```perl
use strict;
use warnings;
use Developer::Dashboard::GoRoutine;
use IO::Socket::INET;

my $server = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => 0,
    Listen => 1, Proto => 'tcp',
) or die $!;
my $port = $server->sockport;

go sub {
    my $client = $server->accept or die $!;
    my $line = <$client>;
    chomp $line;
    channel(send => 'heard', $line);
};

my $client = IO::Socket::INET->new(
    PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp',
) or die $!;
print $client "hello from the main program\n";
close $client;
print 'routine heard: ', channel(receive => 'heard'), "\n";
wait_all();
```

```text
routine heard: hello from the main program
```

And when the work must be a separate operating system process rather
than a routine inside this one, `spawn` starts it natively: literal
argument strings, `posix_spawnp` on Unix and ANSI `CreateProcessA`
on Windows, with no shell in between except one named case - a
working directory on a Unix that is neither glibc nor Apple goes
through a `/bin/sh -c` wrapper that changes directory and `exec`s
the literal arguments, with working directory, environment,
stream redirection, a stdin pipe and process-group options.
`process_running`, `process_exited`, `wait_process`, `write_stdin`,
`close_stdin` and `terminate_process` cover the life cycle, with the
Windows side keeping one handle per child until it is collected, so a
finished child's real exit code survives in the POSIX zombie shape
callers rely on.

```perl
use strict;
use warnings;
use Developer::Dashboard::GoRoutine qw(go wait_all spawn wait_process);
$| = 1;

my $alarm = go sub { print "timer fired\n" }, { after => 0.2 };
wait_all();
print 'timer routine: ', $alarm->status, "\n";

my $pid = spawn([ $^X, '-e', 'print "child process ready\n"' ], {});
print 'child exit status: ', wait_process($pid), "\n";
```

```text
timer fired
timer routine: done
child process ready
child exit status: 0
```

## How it works

```text
  Your Perl code
  go   channel   choose   waitgroup   context   spawn
    |        |        |          |          |        |
    v        v        v          v          v        v
  +------------------------------------------------------+
  | Developer::Dashboard::GoRoutine (Perl)              |
  | the API, the named-call source filter, the transport |
  | codec that turns values into bytes and back          |
  +------------------------------------------------------+
    |                        |                     |
    v                        v                     v
  C engine core            C event wait        C process layer
  (xlib/)                  (xlib/)             (xlib/)
  native threads,          timers, IO          posix_spawnp,
  cloned interpreters,     readiness,          CreateProcessA,
  channel, waitgroup       pid sampling,       pipes, signals,
  and context registries,  monotonic clock     process table
  deadline sweeper
```

- **The engine core is C.** Native operating system threads are created
  and joined inside the XS layer, `pthread_create` on Unix and
  `CreateThread` on Windows, each carrying a Perl interpreter the
  engine clones through the C API and owns. No Perl code ever sees a
  thread: this module loads no `threads` module, creates no thread
  object or
  marks a variable shared. Because each routine has its own interpreter,
  there is no single interpreter for routines to queue behind;
  CPU-bound routines run on separate threads and can use separate
  cores, subject to the machine and the operating system.
- **The registries are C too.** Named channels with their queues,
  dynamic slots and close state, waitgroup counters and context
  chains live behind native mutexes and condition variables
  (pthreads on Unix, critical sections and condition variables on
  Windows). A waiting routine sleeps in the kernel on a condition
  variable; it does not spin. A `choose` wakes on a change to any of
  the channels its cases name, not on one channel in turn.
- **Bytes are the only thing that crosses.** The Perl layer encodes a
  value on send and decodes it on receive, with a codec that keeps no
  state of its own, so a cloned routine encodes and decodes entirely
  inside its own interpreter. Engine allocations and their frees are
  made under the engine owner's recorded context, so an allocation and
  its free always meet in the same pool, whichever routine performs
  them.
- **Service routines wait in C and dispatch in Perl.** The C side
  only waits on timers and IO readiness and samples pids, reporting
  which ids are due; the registry, pump and dispatch are Perl on the
  main interpreter, and nothing fires while the main program is not
  pumping. A channel wait on the main thread services that dispatch
  while it waits, so a timer routine still fires, including the send
  or the close the wait is waiting for.
- **Routine-local `exit`** is done by intercepting the exit op in the
  op dispatcher for the duration of one callback, which catches every
  `exit` call whenever the code was compiled.

## What it replaces, in this product

This is not a demonstration piece kept in a drawer. It is how Developer
Dashboard itself runs. The runtime manager supervises collector and
web-service processes through the native process API; collector workers
are launched and managed through the same API; the web frontend steps
its SSL work from a repeating routine per accepted client. See [Architecture](Architecture)
for where GoRoutine sits in the whole, and [Runtime](Runtime) and
[Collectors](Collectors) for the services it carries.

The migration is enforced, not merely intended, inside the fence the
guard actually walks. A source guard test,
`t/246-no-direct-perl-fork.t`, scans every `.pm`, `.pl` and `.t` file
under `lib/` and `t/` except itself - not `share/`, `script/`, `bin/`
or the integration tree, which it does not open. It is a token judge,
not a line pattern: PPI parses the source where PPI already loads, and
a named sequential lexer is the fallback where it does not, both
feeding the same judge, so the guard is never absent and PPI is no new
dependency. Its output names the one engine that ran and the exact
number of files scanned, and source that PPI cannot complete fails loudly
rather than scanning clean. It fails on a direct `fork` in every
ordinary spelling - parenthesised or bareword, `my $pid = fork or die`
included, in a condition, arithmetic, a list or a hash value, the
`CORE::`, `::` and ampersand forms, and content Perl executes inside a
literal: a literal string eval, interpolation that runs code, a regex
`(?{...})` block and a substitution replacement under `/e`. Words that
are names are not calls: comments, POD, DATA sections and plain
literals, a method, single-subscript hash key, label or declaration
spelled `fork`, and a `defined`, `exists` or `undef` question about
the subroutine.
Separate assertions still reject stale fork-based descriptions in the
collector supervisor and its process-backed test fixture. A second
repository test, `t/1206-issue644-fork-scanner.t`, excluded from the
release tarball, judges the scanner shape by shape under both engines,
skipping its structure-only cells by name where PPI does not load. Nor
is every concurrent path in the product this API: the web server
pre-forks its workers through Starman off Windows, collector commands
run through the platform shell under a capture, and ordinary `system`
and open3 paths stand in several Perl modules. What the guard proves is
narrower and still worth having: no direct fork in an ordinary spelling
in the library or its tests. Its named limits are not claimed: string
eval through a variable or concatenation, a call spelled by
concatenation or reached through a symbol table at runtime,
`CORE::GLOBAL::fork` replacement (a test seam, not a call), PPI Unknown
tokens inside otherwise complete source, and, in the fallback only,
shapes that need real structure, such as a method arrow split across
lines. So it does not prove there are no direct forks at all - and the
supervised
concurrency - routines, services, stream producers - chosen between a
routine inside this process and an operating system process of its
own. That is
what lets one codebase run the same way on Linux, macOS and Windows,
plain routines on an ithreads Perl;
[Platform Differences](Platform-Differences) lists the few places the
platforms still genuinely differ.

## The honest limits

Proud and true means naming the edges.

- **A routine is not as cheap as a goroutine.** Go's runtime
  multiplexes many goroutines onto fewer threads. Here each plain
  routine is one native thread carrying one cloned Perl interpreter,
  so a routine costs a thread and an interpreter clone, and the clone
  costs more as the program has more loaded. This engine is built for
  real work in sensible numbers - collectors, connections, jobs - not
  for millions of tiny routines. Routine start-up is also serialised
  through the engine registry while the interpreter is cloned; the
  parallelism is in the running, not in the starting.
- **Plain routines need a Perl built with interpreter threads.** The
  engine owns the threading, but cloning an interpreter through the
  C API requires that support in the Perl itself, for plain `go` and
  the `context(after)` watcher alike. Triggered callbacks and
  `spawn` need no ithreads in source. On a Perl built without them,
  a plain `go` dies synchronously inside the module saying it could
  not start an engine thread, rather than pretending to run in
  parallel.
- **Triggered callbacks must be short.** The blocking guarantee belongs
  to plain routines. A triggered service callback is invoked
  synchronously on the main thread, so one that blocks in an ordinary
  read or sleep prevents the other triggered callbacks from running
  until it returns. Keep triggered callbacks short, and hand blocking
  work to a plain routine or to `spawn`. Register them on the main
  interpreter only: a triggered call inside a plain `go` worker dies
  catchably before any registration, for the unlocked process-global
  lists and colliding ids named above, handle `kill` and `timeout`
  throw there too, and no built-in channel service registers one
  for you. `context(after)` is the allowed in-routine watcher.
- **Cancellation is cooperative.** A routine that never looks at its
  context is never forced, a running routine cannot be interrupted
  safely from outside, and an opaque XS or C call that never returns
  cannot be torn down safely. The same is true in Go; it is still worth
  saying plainly.
- **Plain routines: no Perl variable is shared, and copies are
  copies.** Their captures and ordinary channel values cross by value - a sent handle is the same
  open stream and a database proxy reaches a live handle, as above - so large structures cost an encode and a
  decode, and a routine changing its copy changes nothing for anyone
  else. The transport carries a closed set of shapes and refuses the
  rest by name: XSUB code references, code that cannot be deparsed,
  handles with no descriptor and unsupported types die at the send.
  A code snapshot reads the closure pad through core `B`, whose layout
  is specific to the Perl version in use. Database handle proxies pass
  method calls only, not attribute access, and the owner services calls
  while it waits. The capture copying does not apply to a
  main-registered triggered callback: its code reference is retained
  in the main interpreter's routine table and dispatched there, so it
  closes over the main interpreter's variables live. Channel transport
  still does, whoever sends: an ordinary value a triggered callback
  sends is packed to bytes at the send and rebuilt at the receiver, so
  the receiver changing its copy changes nothing in the original -
  a sent handle and a database proxy keep the live exceptions above.
  No worker-registered triggered callback stands at all: the call
  is refused before registration, as above.
- **There is no whole-program deadlock detector.** Two routines each
  waiting on a channel only the other can feed will wait, as they would
  in most languages. The drain at exit is no rescue either: its
  30 second deadline is checked only between pump calls, so one
  pump call can dispatch every ready and due callback well past the
  deadline, and only work still pending at the next check is left
  behind; a triggered callback that blocks after dispatch never
  returns to that check and can hang
  process exit indefinitely - and a plain routine is not in that
  drain at all, as above. The database proxy chain detects
  its own deadlock, but channel discipline is the program's job. Named
  channels make that discipline readable; they do not do it for you.
- **Platform edges remain platform edges.** On Windows an IO trigger is
  for sockets, `terminate_process` supports `TERM` and `KILL` mapped to
  native termination because POSIX signal handlers are unavailable, and
  a spawned child reports as existing until it is collected. Waiting
  for a child already reaped returns 255, because no exit code survives
  to report.

None of that dims the centre of it. On an ithreads Perl, code in
Developer Dashboard starts parallel Perl work with one word, talks
through channels, selects, waits and cancels in Go's shape, and
blocks where blocking is the honest thing to do; triggered callbacks
and native processes stand without ithreads in source. The cores are
C, built for the purpose, under a Perl API. That was worth building, and it is worth
using.

## See also

[API Reference](API-Reference) for the module's own POD, the reference
for every function and handle method; [Perl Modules](Perl-Modules) and
[Embedding](Embedding) for using the modules from your own code;
[Architecture](Architecture) for where the engine sits;
[Runtime](Runtime), [Collectors](Collectors) and
[WebSocket](WebSocket) for the services it carries; and
[Platform Differences](Platform-Differences) for the platform edges.
