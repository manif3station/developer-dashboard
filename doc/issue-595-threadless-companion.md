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
The parent and child share one allowlist of runtime path and user variables,
including `DEVELOPER_DASHBOARD_CHECKERS`, so the child applies the same
collector filter without inheriting arbitrary caller variables. The startup
frame also carries a separate full environment snapshot for command launches;
each command receives the parent values plus skill and runtime-layer overrides,
including parent values that no layer changed.
Both environments are encoded as base64 key/value byte pairs in the bounded
private frame. On POSIX, the companion starts in its own process group so a
terminal SIGINT aimed at the web parent does not directly interrupt the child;
the control pipe remains the orderly shutdown path.
On Windows, ACL verification retries a non-owner identity mismatch with the
canonical account returned by bounded `whoami`, while keeping account names
out of failure categories and diagnostics.
The owner-only challenge ACL uses Windows PowerShell ACL APIs in one bounded
invocation. It removes inherited and explicit entries, then grants the current
user full control. The path and identity are encoded as data rather than
interpolated into PowerShell source. Unflagged native path and identity bytes
are decoded separately with the active Windows ANSI code page before UTF-8
encoding; redirected `icacls` and `whoami` output is decoded with the active
OEM code page only when Encode supports that page. Already-decoded Unicode is
preserved. The bounded Windows PowerShell 5.1 child gets its system module
directory and safe optional program-wide and user module directories, excluding
inherited PowerShell 7 paths and unsafe optional roots. Cross-platform ACL
fixtures stub both code-page lookups. A challenge ACL
update failure stops companion startup; the challenge path is not re-read to
permit continuation.
Runtime files and directories use a separate rule: after an ACL
setter failure, `PathRegistry` continues only when a fresh read proves that the
path is already owner-only. Broad or unreadable runtime ACLs remain fatal. The
code reports either ACL operation failure to the caller. The parent keeps the last complete
producer snapshot if a Windows registry replacement removes the old file
between its existence check and open. If child shutdown reaps the process but
readiness-file cleanup fails, the controller saves the exit result and retries
only cleanup, without waiting on the same PID a second time.
The control-caller pin polls refusal children to a monotonic deadline before
reaping; a child that needs forced cleanup is reported as a failed refusal.
If a serving-loop callback throws, the supervisor explicitly tears down that
generation's producers, client sockets, listener, and empty registry before
starting another generation. Cleanup failures remain visible and stop the
supervisor. During shutdown, the owner waits no longer than two seconds for
EOF-driven exit, and uses an earlier inherited stop deadline when one is
active. If the child remains alive, it reports the failure and retains the pid
so the caller can retry. It does not kill a companion that may still own
producers.
If cleanup fails after the companion has exited, another start remains blocked
until stop retries readiness cleanup with the saved child exit result.

## Preserved service contracts

The companion applies the existing bind, authentication, session-revocation,
and WebSocket protocol rules at the listener. TLS mode validates and uses the
configured dashboard certificate before binding. Control frames are bounded,
malformed frames fail explicitly, and producer state is reported to the web
parent through the registry snapshot file. A companion startup failure that
permits degraded serving leaves plain HTTP pages available without live
streams. A WebSocket bind failure aborts background HTTP startup, stops the
web child, and raises an error.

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
