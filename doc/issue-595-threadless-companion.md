# Issue 595: Threadless WebSocket Companion

## Runtime boundary

`d2 serve` starts the WebSocket loop in a dedicated Perl companion process.
The child binds the configured WebSocket address and owns its listener,
connections, producers, and stream state. It does not run as a plain
GoRoutine `go` callback, so the product WebSocket service works when Perl was
built without interpreter threads. The general `go` callback API remains
ithreads-only.

## Startup and shutdown

The parent sends one bounded, framed startup configuration over an inherited
stdin pipe. The child publishes readiness only after setup succeeds and the
listener is bound; the readiness record carries the actual listener port.
The parent uses the companion process identity to supervise that exact child.
After decoding the frame, the child converts Unicode path fields back to
UTF-8 filesystem bytes before building its path registry or opening readiness
and registry files. Parent and child therefore address the same files when
the dashboard home contains non-ASCII characters.
Closing the pipe requests shutdown. The child observes EOF, stops producers,
closes the listener, and exits; restart creates a new process generation.
Both WebSocket modules call GoRoutine's stdin-EOF helper by its fully
qualified name, keeping module loading independent of whether that helper is
listed as an export.
The channel is private process control and adds no network command endpoint.
The startup frame carries the small allowlisted set of runtime path and user
environment values needed to rebuild layered paths in the companion, plus a
separate full environment snapshot for command launches. Both are encoded as
base64 key/value byte pairs in the bounded private frame. This preserves the
parent's command environment without applying unrelated values to companion
bootstrap state.
On Windows, ACL verification retries a non-owner identity mismatch with the
canonical account returned by bounded `whoami`, while keeping account names
out of failure categories and diagnostics.
If a serving-loop callback throws, the supervisor explicitly tears down that
generation's producers, client sockets, listener, and empty registry before
starting another generation. Cleanup failures remain visible and stop the
supervisor. During shutdown, the owner waits two seconds for EOF-driven exit;
if the child remains alive, it reports the timeout and retains the pid so the
caller can retry. It does not kill a companion that may still own producers.
If the companion has exited but registry cleanup fails, start remains blocked;
a later stop retries registry cleanup without stopping the child again.

## Preserved service contracts

The companion applies the existing bind, authentication, session-revocation,
and WebSocket protocol rules at the listener. TLS mode validates and uses the
configured dashboard certificate before binding. Control frames are bounded,
malformed frames fail explicitly, and producer state is reported to the web
parent through the registry snapshot file. A missing or failed setup is
reported as a start error; the product does not serve a degraded web-only
state while claiming the stream started.

## Ticket-specific verification

The lifecycle and security pins include `t/1242-issue595-websocket-launcher.t`
through `t/1259-issue595-control-caller.t`, plus the source-port pin
`t/1262-issue595-websocket-source-port.t` and Unicode and export compatibility
pins `t/1270-issue595-companion-unicode-collector.t` and
`t/1271-issue595-goroutine-export-compat.t`, and production delta backpressure
pin `t/1272-issue595-companion-delta-backpressure.t`. The native platform workflow is
`.github/workflows/issue-595-native-pins.yml`. Run the ticket-owned pins with:

```sh
prove -j 10 -blv t/1242-issue595-websocket-launcher.t \
  t/1243-issue595-companion-identity-linux.t \
  t/1244-issue595-companion-parent-crash.t \
  t/1245-issue595-control-pipe.t \
  t/1246-issue595-websocket-plain-go.t \
  t/1247-issue595-threadless-realtime-roundtrip.t \
  t/1248-issue595-held-port-foreign-owner.t \
  t/1249-issue595-websocket-restart.t \
  t/1250-issue595-restart-identity-linux.t \
  t/1251-issue595-public-serve-identity.t \
  t/1252-issue595-public-session-revocation.t \
  t/1253-issue595-threadless-https-serve.t \
  t/1254-issue595-control-protocol.t \
  t/1255-issue595-parent-crash-native.t \
  t/1256-issue595-windows-socket-bootstrap.t \
  t/1257-issue595-proc-disappearance.t \
  t/1258-issue595-companion-crash-interrupt.t \
  t/1259-issue595-control-caller.t \
  t/1262-issue595-websocket-source-port.t \
  t/1270-issue595-companion-unicode-collector.t \
  t/1271-issue595-goroutine-export-compat.t \
  t/1272-issue595-companion-delta-backpressure.t
```

The threadless realtime and HTTPS pins (`t/1247` and `t/1253`) skip only when the local Perl has interpreter threads; the macOS native workflow uses a checked threadless Perl so the product service is exercised there. The public serve pin now also performs a TLS
WebSocket upgrade, subscribes its local echo collector, checks the ready and
echo deltas, and disconnects through the public `d2 serve --ssl` path.
