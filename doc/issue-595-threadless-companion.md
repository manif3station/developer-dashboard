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
The channel is private process control and adds no network command endpoint.

## Preserved service contracts

The companion applies the existing bind, authentication, session-revocation,
and WebSocket protocol rules at the listener. TLS mode validates and uses the
configured dashboard certificate before binding. Control frames are bounded,
malformed frames fail explicitly, and producer state is reported to the web
parent through the registry snapshot file. A missing or failed setup is
reported as a start error; the product does not serve a degraded web-only
state while claiming the stream started.

## Ticket-specific verification

The lifecycle and security pins are in `t/1242-issue595-websocket-launcher.t`
through `t/1257-issue595-proc-disappearance.t`. The native platform workflow is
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
  t/1257-issue595-proc-disappearance.t
```

The threadless HTTPS pin skips only when the local Perl has interpreter
threads; the macOS native workflow uses a threadless Perl so the product
service is exercised there.
