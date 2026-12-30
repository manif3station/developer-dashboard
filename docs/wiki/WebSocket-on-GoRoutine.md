<!-- verified-at: 666a4106cdb4e55277795d80fa06969b1f790adf -->
# WebSocket on GoRoutine

> Authored in the repository under docs/wiki. Verified from the code
> at the verified commit named in the footer of this page: the
> WebSocket server module, the GoRoutine module and the WebSocket
> guide. The transcript below was captured from a real server run
> when the page was authored, at an earlier commit; its frame shapes
> were rechecked against the code at the verified commit, and its
> port, pid and memory figures are that run's own.
> This page is the design story and the honest comparison. The
> behaviour contract in full is [Live Streams over
> WebSocket](WebSocket), and the foundation under it is [GoRoutine in
> Perl](GoRoutine-in-Perl).

Here is the claim, stated exactly as far as the code supports it:

**Developer Dashboard adds live, bidirectional WebSocket streaming
of commands and logs to its synchronous Perl web application -
Starman pre-forking its workers off Windows when asked, Standalone
on Windows - by starting the WebSocket service in a dedicated
companion process. The parent and companion use a bounded framed
control pipe; the companion owns its listener, clients, producers
and service loop. The product stream works on Perl built without
interpreter threads. The general GoRoutine `go` callback API still
requires ithreads. This adds no separate service to deploy and
keeps process-tree supervision, identity and reconnect semantics
inside the product.**

Other Perl stacks do WebSockets very well, and a later section says
so plainly. What none of them hands you off the shelf is that
combination, in that host. Mojolicious asks you to be a Mojolicious
application. AnyEvent and IO::Async ask you to adopt their loop and
then build the subscription, supervision and lifecycle layer
yourself. Threads give you parallelism and nothing else. GoRoutine
lets the dashboard keep its own shape - Dancer2 pages, one worker by
default and pre-forked Starman workers off Windows when asked,
ordinary synchronous Perl - and still stream a command's
output to a browser, accept input back into that command's stdin,
survive a dropped socket, and stop the command's whole process
family when nobody is listening.

## The shape at a glance

```
  Browser page                    Web process          Companion process
  ------------                    ------------          -----------------
  D2WS bridge  -- WebSocket -------------------------> listener and clients
  (/js/websocket.js)                                      service loop
                                                           |
  web lifecycle  -- framed control pipe ------------> startup / shutdown
  registry reads <--------- registry file ----------- producer snapshots
                                                           |
                                                          spawn
                                                           v
                                                     command trees
```

The transport is Perl core only: `IO::Socket::INET`, `IO::Select`,
and an RFC 6455 handshake and framing implemented in the module
itself - the subset a browser bridge needs, not the whole RFC. There
is no UTF-8 validation of text payloads, no close code is sent or
read, the control-frame rules beyond ping, pong and close are not
enforced, no extension is negotiated, and a binary frame is routed
as text. A general-purpose WebSocket library does those; this
companion speaks to its own bridge and to raw clients that stay
inside that shape, and the page should not imply more. The companion
is started with GoRoutine's native process API, then runs the
serving loop directly in its own Perl process. Its pipe carries the
initial framed configuration and signals shutdown with EOF; readiness
reports the bound port only after the listener is live. The registry
snapshot file carries producer state to the web parent. The companion
does not call plain `go`, does not load Perl `threads`, and does not
need an ithreads Perl. The general plain `go` API remains ithreads-only.
The companion makes no direct `fork` and loads no CPAN WebSocket or
event-loop module; what a dependency tree loads is not claimed here.

## One companion process, on purpose

The server runs as **one** dedicated companion process, not as a
plain `go` callback in the web process. That process owns every
client, producer and identity, so stream state remains a single
sequential state machine.

A process boundary keeps the web application responsive while the
companion serves its sockets. Inside the child, serving is a
straight-line loop in short select slices:
accept, read, flush, tick producers, reap idle identities, reap
stalled handshakes, send liveness beats, publish the registry if it
changed. Each step is guarded on its own, so an error thrown while
accepting, reading, writing or ticking a producer is logged with the
step that failed and serving carries on with the next step. If the
loop ever exits for any reason other than the web stopping, a
supervisor in the companion process starts it again after a short pause,
with bounded retries on a throwing setup. The full lifecycle,
including its named limits, is in [Live Streams over
WebSocket](WebSocket).

Because one process owns every client, every producer and every
identity, there are no locks over stream state and no cross-process
mutable Perl data. Replacement, attach, idle reaping and fan-out are
ordinary sequential Perl over ordinary hashes. The native process
boundary separates the web parent from the loop; commands remain
separate processes supervised by the companion. The state machine
does not need concurrent Perl callbacks. (The browser side still uses
handlers, naturally: a page registers one handler per identity.)

The startup configuration crosses the pipe as one bounded frame.
The companion publishes a framed readiness result only after setup
and listener bind succeed; the parent records that exact port. The
registry file reports producer snapshots to the parent. Shutdown
closes the control pipe, and the child observes EOF, tears down its
listener and producer families, then exits. Restart creates a new
child and fresh runtime state.

Lifecycle follows the web, including on a Perl without ithreads.
Starting the web service starts the stream server on its companion
port (7531 by default, the web's host setting, loopback by default);
stopping the web closes the control pipe and waits for the companion
to release the listener. A companion startup failure that permits degraded
serving leaves plain HTTP pages available without live streams. A WebSocket
bind failure aborts background HTTP startup, stops the web child, and raises
an error. The stream service still has no separate daemon, unit file, or
independent release version to manage.

## Identity is the product

A WebSocket library gives you messages. A dashboard needs to know
what a stream *is*: who else is watching it, whether a reconnect
should rejoin it or restart it, and when the work behind it may be
stopped. That is why every subscription here has an identity, and
one producer stands behind each identity however many pages watch.

| Form | Identity means | Behaviour |
| --- | --- | --- |
| `ws:collector:<name>` | That collector's log | Up to 50 recent lines for the first subscriber only - a joiner to a standing producer gets none - then a tail with follow; a stopped collector ends the run with a named frame and a restart resumes on the same subscription |
| `ws:collectors` | Every collector's status | One snapshot, then a push only when a status row actually changes |
| `ws:cmd:<id>:<command>?<args>` | The id is the unique name of a run of that command | Same arguments join the run; different arguments replace it at once and move every subscriber to the new run without breaking their streams |
| `ws:cmd@<command>?<args>` | The command and its arguments together | Identical subscriptions share one run; different arguments run side by side; named replacement never reaches it |
| `ws:attach:<id>:<command>` | Whatever run stands under that id now | Joins the standing run, claims no arguments, creates nothing and can never replace anything |
| `ws:cmd@d2.ws.status` | The stream server itself | A snapshot on subscribing and every 2 seconds: uptime, subscriptions, receivers, and a row per live identity with owner, producer pid, state, CPU and memory |

Read the named form slowly, because it is the part people usually
reinvent badly. Two pages watching the same command under the same
id see one run between them, not a run each. A page that changes the
arguments - a different filter, a different target - does not leave
the other page staring at a dead socket: the old run is terminated
immediately, the new run starts under the same id, and every
subscriber is moved to it and receives its output from its startup
line onward. Last writer wins, and a failed creation leaves the old
run standing untouched. A different command under the same id is a
separate stream, outside the replacement.

Attach is the reconnect half of the same idea. When a socket drops,
the page bridge reconnects on its own and resumes a named command
subscription by attaching: it names the id and the command, claims
no arguments, and rejoins the run standing at that moment - even a
run someone else replaced the original with while the connection was
down. A reconnect can therefore never restart work, never replace a
colleague's run, and never resurrect a finished one. Where no run
stands, the attach is refused by name and nothing is created. A
subscription declared while the connection was down is different on
purpose: it replays as its own explicit subscription, because the
page actually asked for it.

Replay is honest about what it is. Subscription replay on reconnect
is automatic; status streams re-prime with a fresh snapshot; a new
collector producer sends its recent lines (up to 50) before following
live, to its first subscriber only: a second page joining a standing
producer, and a reconnect that rejoins one, receives no recent block
at all. Command output already delivered is not replayed to a late or
reattached listener - you join the run as it stands, which is the
right semantics for a live command and worth knowing before you
design a page around it.

## The 30-second grace, and supervision that means it

A stream exists for its listeners. When an identity has had no
listener for 30 seconds, its producer is terminated and the identity
freed. Thirty seconds is long enough for a page reload, a socket
drop and a reconnect to rejoin the same run, and short enough that
abandoned commands do not accumulate on a developer's machine.

What termination means is the difference between a demo and a tool:

- A collector tail simply stops. The collector itself is never
  touched and keeps its own schedule.
- A command is stopped with its whole process family. Commands spawn
  as process-group leaders (a job object on Windows), and while a
  command runs the server follows its descendants - including any
  that leave its process group, as a daemonised child does. At
  termination the followed set is rechecked immediately before
  signalling and receives the same TERM-then-KILL escalation as the
  group. On Linux an orphaned descendant is adopted inside the
  command's own subtree, so losing its parent does not lose it.
- A fresh subscription does not queue behind a teardown. An identity
  still in its terminating window is displaced, its teardown runs on
  beside the slot, and a fresh producer starts at once. The dying
  record can never evict the fresh one that took its place.
- A command whose real work escapes supervision - output still
  arriving after the recorded process exited - is not presented as
  finished. The output keeps streaming, a warning names the producer,
  and the record is freed only once the process has exited and the
  output has been quiet for the idle window.

The guide names the one limit of the descendant mechanism too: a
descendant born and orphaned inside the final interval before
termination, its parent already gone, can escape the set. Pages that
tell you their limits are pages whose other claims you can trust.

None of this is bolted on with shelling out to `ps` and `kill` from
application code. `spawn`, process groups, stdin pipes, the process
table, descendants and validate-then-signal are the same GoRoutine
native process API the rest of the product supervises with, on Linux,
macOS and Windows. Input to a command works the same on all three:
the same per-command queue, bound and refusals, with no platform
exception.

## Typed frames: output can never impersonate the protocol

Every subscription frame travels in one JSON envelope: `identity`,
`payload`, and a structural `kind` -
`output`, `refusal` (with `refusal_kind` of `subscription` or
`send`), or `closing`. The payload keeps its nature: a log line stays
a string, a status snapshot stays a JSON value, never re-encoded as
text. What a raw client gets back is decided by the operation, and
the cases are worth naming one by one. An accepted `unsubscribe` of
an identity the connection holds, and an accepted `send`, draw no
response at all; an unsubscribe of an identity it does not hold
draws an enveloped refusal. A frame opening with `ws:` that fails
the subscription grammar - `ws:bogus` say - also draws an enveloped
refusal, under the identity it attempted, minus any arguments part.
The bare plain-text protocol error, with no identity to name, is
for the rest: a text frame that is neither a `ws:` frame nor a
`send` or `unsubscribe` verb, and a `send` frame naming no identity
at all. Ping, pong and close are the raw control frames they are in
any WebSocket. The liveness beat is enveloped but carries no `kind`.

So a command that prints `Subscription refused: ...`, or prints the
closing line word for word, has printed ordinary output. It refuses
nothing, ends nothing and settles nothing. What a frame from this
server is, is decided by `kind`. The bridge still carries text tests
for a frame whose envelope has no `kind` at all - the pre-kind shape,
which this server no longer sends for a subscription - so "never by
sniffing its text" is true of the current wire, not of every line of
the client. Anyone who has
debugged a log stream that "finished" because a test fixture printed
the magic words will feel the value of that sentence.

Refusals are named, never silent, and the connection stays open: a
malformed subscription, an unknown collector, arguments where none
are taken, an unknown command, a security refusal, an attach that
found no standing run. Sending input has its own named refusals -
not held, no input, ended, queue full - and a connection may send
only to an identity it itself holds, so there is no path to feed a
command you did not subscribe to. A well-formed text frame outside
those operations - no `ws:` scheme, no `send` or `unsubscribe` verb -
draws one stable bare protocol error and the connection remains
fully usable; a `ws:` frame the grammar refuses is answered in the
envelope, as above, not with that bare error. A frame-layer error is a
different thing and drops the connection whole: a reserved opcode,
any RSV bit, an unmasked client frame, or a payload - declared or
reassembled from fragments - past the cap. Liveness is a floor, not chatter: a connection with no
queued text of its own gets a beat queued when 15 whole seconds have
passed since the last queued text frame. Only a queued text frame stamps
that clock: pong and close frames go unstamped and inbound frames never
stamp it, so an inbound-only or pinging connection still gets beats. A
beat queued is not a beat arrived - the flush may not move it at once -
and the bridge reports a connection stale after 45 seconds of silence.

## Backpressure and edges, with numbers

Bounds are in the code, not in a roadmap:

- **Slow reader:** each client has a 1 MiB out-buffer bound. Under
  it, a would-block write is transient and a live but slow client is
  untouched. Past it, the overflow latches and the connection is
  dropped whole, rather than buffering without limit or silently
  delivering a stream with a hole in it. One stuck tab cannot grow
  the server or stall the other subscribers. This is a drop policy,
  not flow control back into the producer - the right trade for a
  local dashboard, and stated as what it is.
- **Stuck command stdin:** input is buffered per producer at 64 KiB
  of payload bytes and writes never block the serving loop. A command
  that stops reading fills its own queue; further sends draw the
  queue-full refusal while other subscriptions keep flowing. A single
  payload over the bound is refused whole, never part-accepted.
- **Stalled handshake:** a connection that has not completed its
  handshake within 30 seconds is dropped; the handshake itself is
  capped at 16 KiB and a frame payload at 4 MiB.
- **Connection count:** 64 open clients, with a Windows qualification
  this page will not hide: the server's own `IO::Select` holds the
  listener plus every client, unchunked, so 64 clients is already 65
  sockets in the read set and the 64th is not promised service on
  Windows, where Winsock drops an `fd_set` past 64. Accepts are uncapped
  before upgrade, too. That is an open defect at this commit, to be
  rewritten from the landed fix, not before it. The cap itself is a deliberate local
  scale, not an internet fan-out tier, and it is the honest boundary
  of the design: one companion process, select slices and file-tailed producers
  are built for a developer's machine and team, not for a hundred
  thousand sockets.
- **Whole output:** a final piece of output with no newline is still
  delivered before the closing line, and output that becomes
  unreadable mid-run closes as a named error, never as a clean end.

## Security shape, briefly

The security shape is the web's shape, not a new one. The companion
binds the web's host setting, loopback by default. A command
subscription runs a real command, so the web's helper-login session
gates commands on either bind and every subscription under a wide
bind - except that a loopback peer needs no session at all, commands
included, on either bind. The exemption follows the peer, decided at
accept time, and the guide sets it out in full; anything that can
reach the companion from loopback can run a command through it, which
is the fact to weigh before putting a proxy in front of it.
The web port itself accepts no WebSocket handshake at all. Skill
command environments are merged for the command alone, no environment
value appears in an identity or the status stream, and an environment
that cannot be loaded means the command is not started. Read
[Live Streams over WebSocket](WebSocket) before widening a bind; this
paragraph is a summary, not the contract.

TLS follows the web setting. Under `d2 serve --ssl`, the companion
validates and uses the dashboard certificate pair before binding its
listener, then accepts the secure WebSocket connection requested by
the page bridge. The native threadless HTTPS pin covers that service
path as well as the ordinary web endpoint.

Browser source checks judge the actual public web serving port. A
trusted local Origin, or Referer when Origin is absent, must use that port;
RuntimeManager passes it explicitly, including an overridden `--port` and
the SSL front-proxy. The shared authority parser applies the HTTP/WebSocket
default ports 80 and the HTTPS/WebSocket Secure default 443. An explicit
Host port must equal the bound WebSocket listener port. Optional HTTP
whitespace at the outer edges of a Host field is trimmed; whitespace inside
the authority remains invalid, and explicit port spellings must use ASCII
decimal digits. An absent or empty Host skips only that Host check; it does
not make a cross-port browser source trusted. Duplicate Host, Origin or
Referer headers are refused rather than letting a later value hide an earlier
authority.

## Using it

Pages do not hand-roll sockets. The web serves a small bridge at
`/js/websocket.js` defining one global, `D2WS`: one shared socket per
page, routing by identity, automatic reconnect and resumption, state
hooks, input, and a one-shot `runCommand` that settles on the closing
frame's `kind`, never on output text.

```html
<script src="/js/websocket.js"></script>
<script>
D2WS.connect();
// The handler gets one frame object per frame; frame.raw is its text.
D2WS.subscribe('ws:collector:demo.clock', function (frame) {
    document.getElementById('log').textContent += frame.raw + '\n';
});
</script>
```

```js
D2WS.connect();
D2WS.runCommand('skill.command', { timeoutMs: 5000 }).then(
    function (output) { show(output); },
    function (err) { show(err.kind + ': ' + err.output); });
```

`skill.command` there is one of your own setup's skill commands; the
one built-in command, `d2.ws.status`, is subscribe-only. A handler
that throws is reported on the browser console with its identity and
contained: the other handlers still receive the frame and the
connection is unaffected.

### A real run

The envelope is the subscription wire contract - the bare protocol
error and the raw control frames above stand beside it - so a raw
client can read it directly. This transcript is from a real server
started in a throwaway dashboard home when this page was authored,
spoken to over a plain socket with real WebSocket frames - no
browser, no mock. Port, pid and memory figures are that run's own.

```
listening 127.0.0.1:47847 (in this process, pid 71047)
handshake: HTTP/1.1 101 Switching Protocols
>> ws:collector:no-such-collector
<< {
   "identity" : "ws:collector:no-such-collector",
   "kind" : "refusal",
   "payload" : "Subscription refused: unknown collector 'no-such-collector'",
   "refusal_kind" : "subscription"
}
>> ws:attach:panel:demo.clock
<< {
   "identity" : "ws:attach:panel:demo.clock",
   "kind" : "refusal",
   "payload" : "Subscription refused: the attach for 'panel' found no standing run",
   "refusal_kind" : "subscription"
}
>> ws:cmd@d2.ws.status
<< {
   "identity" : "ws:cmd@d2.ws.status",
   "kind" : "output",
   "payload" : {
      "live_subscriptions" : 1,
      "server_cpu_percent" : 0,
      "server_memory_percent" : 0.7,
      "server_uptime_seconds" : 0,
      "total_receivers" : 1
   }
}
```

Three things to notice. The listener belongs to the companion child,
not the web parent. A refusal is typed data naming the identity it
answers, and the connection carries on to the next subscription. The
server can describe itself over its own protocol because the status
producer lives beside the other stream state.

## The fair comparison

| Approach | What it does well | What it asks of you here |
| --- | --- | --- |
| Mojolicious | A full, mature framework with excellent built-in WebSocket, TLS, non-blocking user agent, pre-forking servers and real scale to thousands of clients. If you are starting a real-time web application, it is a fine first choice | Your application becomes a Mojolicious application on `Mojo::IOLoop`, and its own guides note that real-time features need the built-in servers to reach their full potential, with blocking code wrapped in subprocesses. Identity, replacement, attach, idle grace and process-tree supervision are still yours to build |
| AnyEvent, with a WebSocket module | A long-lived, fast event-loop abstraction with a large ecosystem, condition variables, and RFC 6455 server and client modules | You adopt the loop and write in callbacks, keep connection objects alive yourself, and build everything above the message: subscriptions, sharing, reconnect semantics, supervision, lifecycle |
| IO::Async, with Net::Async::WebSocket | A principled design - notifiers, futures, streams, child processes, timers and signals in one coherent model, with adapters to other loops | The same adoption cost in a different idiom: the loop owns the program's shape, and the dashboard layer above the socket is still yours |
| Perl threads | Core, genuinely parallel, no extra distribution | Interpreter cloning and shared-variable discipline, plus every other layer from framing to supervision. Parallelism alone is the smallest part of this problem |
| GoRoutine companion | Live streaming embedded in a synchronous Perl application, a dedicated process with one state owner, a bounded control pipe, and supervision integrated with the product's process API; no extra CPAN event loop or WebSocket module | Local scale by design (64 clients, one process, select slices), the companion port follows the web bind and session rules, no command-output replay, and the GoRoutine XS engine ships with the product rather than being core Perl; the product service runs without ithreads |

So the proud claim is also the narrow one. This is not a faster
Mojolicious and does not try to be; at internet scale, or for a
green-field real-time service, choose the framework built for that.
The win is embedding. An existing synchronous Perl application - the
kind most teams actually have, with blocking code, a worker model it
already chose and no appetite for a rewrite around an event loop -
gains a live streaming companion process, including on Perl built without
ithreads, and the parts that are usually
the long tail of the project (who owns a run, what a reconnect means,
when work may be killed, how a daemonised grandchild is found, why a
log line cannot end a stream) arrive already decided, bounded and
tested.

That is what a foundation is for. The companion uses GoRoutine's
native process API, not a plain `go` callback, so product WebSocket
service does not depend on Perl interpreter threads. A bounded pipe
frame carries startup configuration, EOF requests shutdown, and the
readiness frame reports the listener only after it is serving. `spawn`
and the process API supervise command children on the supported
platforms. The WebSocket server is the proof that those pieces compose
into a real subsystem, not a concurrency demo. See
[GoRoutine in Perl](GoRoutine-in-Perl) for the foundation itself.

## See also

[Live Streams over WebSocket](WebSocket) for the full contract -
configuration, every subscription form, input, the bridge, frames,
liveness and the idle rule - [GoRoutine in Perl](GoRoutine-in-Perl)
for routines, channels, contexts and native processes,
[Architecture](Architecture) for where the companion sits,
[Collectors](Collectors) for the logs it tails and
[Runtime](Runtime) for the web lifecycle it follows.
