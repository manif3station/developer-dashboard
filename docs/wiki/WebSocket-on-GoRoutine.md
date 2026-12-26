<!-- verified-at: cdf579729e1ebc447b4efce60ac4f194222feaa3 -->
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

**On a Perl built with interpreter threads (ithreads), Developer
Dashboard adds live, bidirectional WebSocket streaming of real
commands and logs to a synchronous Perl web application -
Starman pre-forking its workers off Windows where more than the
default one worker is asked for, Standalone on Windows - with the
stream companion in the web's master process, not in a worker, its
own code loading no extra CPAN event loop and no
CPAN WebSocket module (what a dependency tree loads is not
claimed), no second service to deploy, and with the
process-tree supervision, identity and reconnect semantics built in
rather than left to you. Without ithreads the companion, a plain
`go` Perl callback, fails to start and pages serve with no live
streams.**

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
  Browser page                 The web process
  ------------                 -------------------------------------
  D2WS bridge  -- one socket-> companion routine (one go routine)
  (/js/websocket.js)            RFC 6455 handshake and framing
                                 core sockets, IO::Select slices
  handlers per identity          one owner of all stream state
                                       |              |
                              channels |              | spawn
                                       v              v
                                 web application   command processes
                                 (registry         (process groups,
                                  snapshots)        followed trees)
                                 context + waitgroup for shutdown
```

The transport is Perl core only: `IO::Socket::INET`, `IO::Select`,
and an RFC 6455 handshake and framing implemented in the module
itself - the subset a browser bridge needs, not the whole RFC. There
is no UTF-8 validation of text payloads, no close code is sent or
read, the control-frame rules beyond ping, pong and close are not
enforced, no extension is negotiated, and a binary frame is routed
as text. A general-purpose WebSocket library does those; this
companion speaks to its own bridge and to raw clients that stay
inside that shape, and the page should not imply more. The
companion's own concurrency comes from the GoRoutine family - the
web server around it still pre-forks Starman workers off Windows
where asked:
`go` for the companion, named channels for state crossing between
interpreters, a context for cancellation, a waitgroup for shutdown,
and `spawn` plus the native process API for commands. The
companion's own code makes no direct `fork` and loads no Perl
`threads` module and no CPAN WebSocket or event-loop module; what a
dependency tree loads is not claimed here. Not loading `threads` is not
threadless: the companion is a plain `go` Perl callback, so it needs
a Perl built with interpreter threads (ithreads), and without them
it fails to start while pages serve with no live streams.

## One companion routine, on purpose

It would be easy to write the fashionable version of this page -
"a routine per connection" - and it would not be true. The server
runs as **one** plain `go` routine inside the web process, and that
choice is where much of the correctness comes from.

A plain GoRoutine runs genuinely in parallel on the C engine, on its
own interpreter, so the companion blocks nothing in the web
application and the web application blocks nothing in it. Inside the
routine, serving is a straight-line loop in short select slices:
accept, read, flush, tick producers, reap idle identities, reap
stalled handshakes, send liveness beats, publish the registry if it
changed. Each step is guarded on its own, so an error thrown while
accepting, reading, writing or ticking a producer is logged with the
step that failed and serving carries on with the next step. If the
loop ever exits for any reason other than the web stopping, a
supervisor in the same routine starts it again after a short pause,
with bounded retries on a throwing setup. The full lifecycle,
including its named limits, is in [Live Streams over
WebSocket](WebSocket).

Because one routine owns every client, every producer and every
identity, there are no locks over stream state (the C registries
underneath keep their own), no shared variables and no cross-thread
races over that state. Replacement, attach, idle reaping and
fan-out are ordinary sequential Perl over ordinary hashes. That is
the quiet superpower of the foundation: GoRoutine supplies the
parallelism at the boundary - companion beside web process, commands
as real parallel processes - so the hard state machine in the middle
never has to be concurrent at all. Callback soup is avoided the same
way. There is no web of closures registered per socket, per timer
and per child; there is a loop you can read top to bottom, and the
state it touches is all in one place. (The browser side still uses
handlers, naturally: a page registers one handler per identity.)

State that must cross between the companion's interpreter and the
caller's does so over named channels, by value: a setup-outcome
channel per start generation, so `start` knows whether serving
really came up before it returns, and a buffered registry channel
carrying producer snapshots. A snapshot the channel cannot accept is
not lost; the dirty flag stays set and the next pass publishes the
current state. Shutdown is a context cancellation drained by a
waitgroup, with a fresh context per generation so a restarted server
never inherits the previous run's cancellation.

Lifecycle follows the web, on an ithreads Perl. Starting the web
service starts the stream server on its companion port (7531 by
default, the web's host setting, loopback by default); stopping the
web releases the listener. Without ithreads there is no companion
to start: the failure is a warning, pages serve, streams do not. There is no separate daemon, unit file, port to babysit in
another tool, or version skew between the page server and the stream
server.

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
  of the design: one routine, select slices and file-tailed producers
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

Browser source checks also judge the actual public web serving port. A
trusted local Origin, or Referer when Origin is absent, must use that port;
RuntimeManager passes it explicitly, including an overridden `--port` and
the SSL front-proxy. The shared authority parser applies the HTTP/WebSocket
defaults 80 and the HTTPS/WebSocket Secure defaults 443. An explicit Host
port must equal the bound WebSocket listener port. Optional HTTP whitespace
at the outer edges of a Host field is trimmed; whitespace inside the authority
remains invalid, and explicit port spellings must use ASCII decimal digits.
An absent or empty Host skips only that Host check; it does not make a
cross-port browser source trusted. Duplicate Host, Origin or Referer headers are refused rather than
letting a later value hide an earlier authority.

One gap belongs here plainly. The companion is plain sockets, with no
TLS and no proxy in front of it, while the page bridge picks `wss:`
whenever the page itself was served over HTTPS. So under
`d2 serve --ssl` the bridge asks for a secure socket the companion
does not speak, and live streams do not work there as far as the code
shows. That is a defect, named as one, not a configuration you have
missed.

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

Three things to notice. The server is in the host process, not beside
it. A refusal is typed data naming the identity it answers, and the
connection carries on to the next subscription. And the server can
describe itself over its own protocol, because the status producer
lives where the state lives.

## The fair comparison

| Approach | What it does well | What it asks of you here |
| --- | --- | --- |
| Mojolicious | A full, mature framework with excellent built-in WebSocket, TLS, non-blocking user agent, pre-forking servers and real scale to thousands of clients. If you are starting a real-time web application, it is a fine first choice | Your application becomes a Mojolicious application on `Mojo::IOLoop`, and its own guides note that real-time features need the built-in servers to reach their full potential, with blocking code wrapped in subprocesses. Identity, replacement, attach, idle grace and process-tree supervision are still yours to build |
| AnyEvent, with a WebSocket module | A long-lived, fast event-loop abstraction with a large ecosystem, condition variables, and RFC 6455 server and client modules | You adopt the loop and write in callbacks, keep connection objects alive yourself, and build everything above the message: subscriptions, sharing, reconnect semantics, supervision, lifecycle |
| IO::Async, with Net::Async::WebSocket | A principled design - notifiers, futures, streams, child processes, timers and signals in one coherent model, with adapters to other loops | The same adoption cost in a different idiom: the loop owns the program's shape, and the dashboard layer above the socket is still yours |
| Perl threads | Core, genuinely parallel, no extra distribution | Interpreter cloning and shared-variable discipline, plus every other layer from framing to supervision. Parallelism alone is the smallest part of this problem |
| GoRoutine companion | Live streaming embedded in a synchronous Perl application without taking over the process, its own code loading no extra CPAN event loop or WebSocket module, one state owner, channels and contexts at the boundaries, and supervision integrated with the product's own process API | Local scale by design (64 clients, one routine, select slices), plain sockets on the companion port with the web's bind and session shape, no command-output replay, and an ithreads Perl is required for the companion, and the GoRoutine XS engine ships with the product rather than being core Perl |

So the proud claim is also the narrow one. This is not a faster
Mojolicious and does not try to be; at internet scale, or for a
green-field real-time service, choose the framework built for that.
The win is embedding. An existing synchronous Perl application - the
kind most teams actually have, with blocking code, a worker model it
already chose and no appetite for a rewrite around an event loop -
gains, on an ithreads Perl, a live streaming companion in its master process, and the parts that are usually
the long tail of the project (who owns a run, what a reconnect means,
when work may be killed, how a daemonised grandchild is found, why a
log line cannot end a stream) arrive already decided, bounded and
tested.

That is what a foundation is for. On an ithreads Perl, `go` put the
companion beside the web application with no fork and no thread
object in application code - a native thread and a cloned
interpreter underneath, owned by the C engine. Channels moved state
between interpreters by value, with no shared Perl variables. A context and
a waitgroup made shutdown a protocol instead of a hope. `spawn` and
the process API made commands first-class, supervisable citizens on
three operating systems. The WebSocket server is the proof that those
pieces compose into a real subsystem, not a concurrency demo. See
[GoRoutine in Perl](GoRoutine-in-Perl) for the foundation itself.

## See also

[Live Streams over WebSocket](WebSocket) for the full contract -
configuration, every subscription form, input, the bridge, frames,
liveness and the idle rule - [GoRoutine in Perl](GoRoutine-in-Perl)
for routines, channels, contexts and native processes,
[Architecture](Architecture) for where the companion sits,
[Collectors](Collectors) for the logs it tails and
[Runtime](Runtime) for the web lifecycle it follows.
