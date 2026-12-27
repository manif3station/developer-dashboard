# Issue 618: Stop Bounds and Restart Results

Stop and process-scan work uses the shared 180-second wall-clock deadline.
External commands reserve up to 2.5 seconds within that ceiling for their
bounded termination and reap path. A command is not started when there is not
enough time to preserve that cleanup window.
Saved Ajax record locks are acquired without blocking while the stop deadline
is active. Empty process-tree results are unknown on both the initial census
and the admission of records published during escalation. Before cleanup
consumes a saved record, it holds the publisher's stable sibling lock and
reloads the current generation, sticky unjudged mark, and retained child pairs
before deciding the record is clear. Lock contention or uncertain state keeps
the record and cannot extend the stop. Newly merged retained pairs are
published while the lock remains held. Escape cleanup follows the same lock
and recheck rule.
When a bounded POSIX command times out, the command's process-group leader is
kept unreaped through the final group signal. This keeps the original group id
reserved while surviving descendants are stopped and avoids signalling an
unrelated group if the numeric id is reused.

An all-scope restart includes every collector from its stop result. Collectors
that stopped and restarted are reported as restarted; collectors that remain
live are returned with `status => 'left standing'` and their stop details.
Callers can therefore distinguish a complete restart from one where a
collector remains running.
Manual collectors are excluded from the automatic restart list even if a
structured stop result reports them as stopped. Windows listener discovery
accepts only its specific no-match response as an empty result; other query
errors and unavailable per-process title tools remain explicit failures.

The focused regression test is `t/1203-issue618-stop-bounds.t`:

```sh
prove -b -l -j 10 t/1203-issue618-stop-bounds.t
```
