# Issue 548: WebSocket collector state and command outcomes

The WebSocket collector feed must preserve the broadcast baseline shared by
already-connected browser tabs. A new tab receives a snapshot, while later
collector ticks compare against the last valid shared state and send changes to
all subscribed tabs. A failed or unavailable status-builder result must not
erase rows from connected pages. A successful empty projection is truthful and
clears its rows, including when all collectors are removed or platform
visibility rules hide the last row.

The HTTP status response and prompt summary also depend on the configured
collector projection. A projection change invalidates both cached values even
when indicator synchronisation reports that no records changed. This handles
removal and restoration of the same collector set without leaving either
surface on the filtered empty result.

Command streams keep their output and finish with a closing envelope containing
the known process exit code or signal. The browser bridge resolves only for a
numeric exit code of zero; non-zero exits and signal deaths are failures, and
unknown or malformed status remains an error rather than being reported as
success.
