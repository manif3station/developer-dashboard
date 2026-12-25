# Issue 549: Reconnect Replay After Revival

The browser WebSocket client records whether a subscription stood on the socket
that closed. A shared attach can mark a sibling as rejoined even though that
sibling did not send its own declaration. If the page later unsubscribes and
revives that sibling, its old rejoin mark must not make the next socket attach
it to the previous run. A revived entry starts a fresh declaration under its
own spelling.

A stale-state resubscribe of a live named command also starts a fresh
declaration. It clears the old transmission, rejoin and close-snapshot marks
before retirement. This matters when the old socket is explicitly retired and
does not emit a terminal event: the successor must send the requested spelling
instead of replaying an attach based on an earlier connection.

The `t/1069-websocket-js-liveness.t` ticket test covers both cases with a fake
WebSocket and clock. Its shared-attach case revives a withdrawn sibling during
stale recovery and checks the successor sends that sibling's declaration. Its
stale-resubscribe case first reconnects a named command, then explicitly
retires the stale socket without a close event and checks that the next socket
sends the requested declaration rather than an attach.

An open-state callback can close the current connection and immediately start
another one. Once that happens, the old open handler must stop before replay;
otherwise it can send on the retired socket and mark the subscription as
transmitted before the successor opens. The successor then skips the required
declaration. The driver pins that the retired socket sends nothing and the
successor sends the declaration once.

Replacement transmission history is separate from the mark for the current
socket. Producer envelopes carry a server run identifier containing the server
generation and producer sequence. The bridge reads this identifier from the
envelope, not application payload data. It remembers the newest producer
sequence for each named command group, so a delayed frame from an earlier
spelling cannot confirm a later declaration after a newer spelling's run has
been observed, even when the earlier run was never seen before. An output frame
from a new run confirms that the replacement stood on the server; a refusal
rejects it. Repeated attach attempts carry a decimal correlation suffix echoed
on refusal, so a delayed refusal cannot inherit a later restoration attempt's
fallback authority. If the socket closes without either response and the page
withdraws it while offline, the previous live spelling is reattached on the
successor and declared only if the attach is refused because no run stands. An
open-socket withdrawal also attaches first and declares the previous spelling
only after refusal. If a newer spelling is sent while that attach is pending,
its later refusal cannot redeclare the older spelling over the newer request.
A send alone cannot retire a run the server may never have replaced. Withdrawing a
confirmed replacement still retires the earlier
declaration it displaced. When stale
recovery revives more than one named spelling, replay follows the page's latest
declaration order so the server's last-writer order matches the page's choice.

Repeated no-ack attach attempts keep only the latest refusal record for each
base command identity. Earlier refusal replies are ignored after a newer
attempt is sent. A literal hash in a command name is preserved through attach:
the bridge carries its attempt id as `?attach_attempt_id=<decimal-id>` instead
of using the legacy `#<attempt-id>` suffix. Attach fan-out still delivers each
source frame to every live page subscription, while a pending `runCommand`
collector processes that frame once.
When a command spelling is redeclared, the bridge sends a correlation token
and waits for the server to acknowledge the producer run id for that exact
request. Delayed output from an earlier run cannot confirm the new declaration
before the acknowledgement, and acknowledgements for withdrawn attempts are
ignored.
Attach correlation preserves command names with line breaks, and retiring a
withdrawn shared attach hold leaves any entry restored by a newer attach live.
Subscriptions declared by reconnected-state callbacks join that same ordered
replay, so a newer callback declaration cannot go out before an older pending
one. A named command explicitly resubscribed by a reconnected-state callback
is staged as a fresh declaration with its requested spelling. Its previous
close-time standing mark and recorded wire spelling are cleared before replay,
so the successor declares the requested run instead of attaching to the old
one. Unsubscribe and resubscribe send a leading leave only when the current
socket transmitted or rejoined the entry. This prevents a refusal for a
declaration the successor has not sent, while stale recovery preserves the
retiring socket's hold evidence long enough to send its own leave. A displaced
entry is the exception: resubscribe sends a leave on an open successor to
retire the server-side hold, and tracks any refusal separately.
When a reconnect has rejoined a command id with a shared attach, withdrawing a
deduplicated sibling uses its current-socket transmission mark to clear the
remaining sibling's local liveness. A later page subscription then sends a
fresh declaration instead of assuming the server still holds the detached run.

The bounded server close drain needs only pending output. Entering the drain
clears both the raw input buffer and any incomplete fragmented message payload,
releasing up to the 4 MiB inbound message cap while the close reply waits for
the peer to read.

The Phase A real-server check now observes a valid `ws:liveness` application
envelope as well as a protocol ping, using the server's default 45-second
liveness bound. This catches a server that still answers protocol pings but
stops sending browser-visible application heartbeats.

The native proof runs the two focused Issue 549 tests on Linux AMD64, Linux
ARM64, macOS ARM64, and Windows AMD64. The macOS leg uses GitHub's `macos-26`
Apple Silicon runner; its job label is not a platform simulation. Under
backpressure, the malformed-close proof verifies the exact 1002 frame on the
wire and accepts either a pending drain or a connection already dropped after
the frame was fully sent.
