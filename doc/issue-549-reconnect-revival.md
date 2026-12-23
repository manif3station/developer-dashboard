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
