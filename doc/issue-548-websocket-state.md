# Issue 548: WebSocket collector state and command outcomes

The WebSocket collector feed must preserve the broadcast baseline shared by
already-connected browser tabs. A new tab receives a snapshot when the status
builder returns a truthful projection. During an unavailable result, it waits
for the next truthful tick, which sends the complete projection to all tabs.
Unavailable results do not erase rows from connected pages. A successful empty
projection is truthful and clears its rows, including when all collectors are
removed or platform visibility rules hide the last row.
When collector ordering changes without changing any row content, the next tick
sends a full snapshot so connected tabs adopt the new order.

The HTTP status response and prompt summary also depend on the configured
collector projection. A projection change invalidates both cached values even
when indicator synchronisation reports that no records changed. This handles
removal and restoration of the same collector set without leaving either
surface on the filtered empty result.

Command streams keep their output and finish with a closing envelope containing
the known process exit code or signal. The browser bridge resolves for a
numeric exit code of zero. A closing with no status fields under the ordinary
finished line remains accepted for the older protocol. Non-zero exits and
signal deaths are failures, and unknown or malformed status remains an error
rather than being reported as success. Windows declares `Win32::Process` as a
runtime prerequisite so GoRoutine can retain each child handle before it runs.
SkillManager and SkillDispatcher also terminate newly created streaming
children and close their native process and thread handles when retention
fails; cleanup errors are reported with the original retention error.
