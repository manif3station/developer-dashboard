# Issue 618: Stop Bounds and Restart Results

Stop and process-scan work uses the shared 180-second wall-clock deadline.
External commands reserve up to 2.5 seconds within that ceiling for their
bounded termination and reap path. A command is not started when there is not
enough time to preserve that cleanup window.
Windows shutdown polling uses the same deadline-charged wait and passes the
runtime sleep callback so its polling seam remains observable.
The asynchronous Windows taskkill helper gets its own short bounded chance to
finish the process tree before fallback cleanup; its wait remains inside the
2.5-second command cleanup reservation.
Saved Ajax record locks are acquired without blocking while the stop deadline
is active. Empty process-tree results are unknown on both the initial census
and the admission of records published during escalation. Before cleanup
consumes a saved record, it holds the publisher's stable sibling lock and
reloads the current generation, sticky unjudged mark, and retained child pairs
before deciding the record is clear. A fresh process listing judges those
reloaded pairs. Lock contention or uncertain state keeps the record and cannot
extend the stop. Newly merged retained pairs are published while the lock
remains held. A signal escape re-entering interrupted cleanup keeps the record
without reacquiring its active lock. Escape cleanup follows the same lock and
recheck rule.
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
Per-pid `ps` title and creation-time queries accept the silent missing-pid
result as an absent process and continue to refuse timeouts and real errors. A
creation-time query also refuses when `ps` cannot start.
Web-state and collector publication locks use nonblocking waits capped by the
shared stop deadline and retain state when the deadline expires. Post-KILL
confirmation uses that deadline too. Collector cleanup failures remain in the
unclean stop result. Internal restart returns detailed stop results without
recording idle collectors as user-stopped while still selecting configured
automatic idle collectors for restart. It explicitly reports surviving
supervisors and automatic restarts withheld by them.
Collector status and log locks use the same deadline while stopping and keep
their blocking behavior during normal operation. User-stop status writes stay
inside the collector publication lock and before loop-file removal, so a lock
failure retains the loop evidence and a successor cannot be cleared after it
starts. Internal cleanup clears stale running counters without writing a
user-stop timestamp. If a collector handles TERM and removes both loop files,
the waiting stop still reconciles status under the publication lock. Internal
rollback, watchdog, and update stops explicitly avoid user-stop records.

The focused regression test is `t/1203-issue618-stop-bounds.t`:

Its POSIX KILL fixture keeps the process group alive through TERM before
testing the KILL and `waitpid` result. Its Windows fake command uses the native
System32 process-tree terminator and verifies the fixture child is gone.

```sh
prove -b -l -j 10 t/1203-issue618-stop-bounds.t
```

The native focused platform workflow runs this test on Linux AMD64, Linux
ARM64, macOS ARM64, and Windows AMD64. The Windows job is required to exercise
the native `taskkill.exe` cleanup path and Windows CIM identity checks. POSIX
`ps` and process-group fixtures run on the Unix legs; they are explicitly
skipped on Windows because those fixtures do not represent the Windows stop
path. On an `issue618` branch, the workflow runs only this ticket's focused
test steps; Issue 549 tests remain scoped to `issue549` branches.

Saved-Ajax record cleanup follows the same ownership rules. The next-spawn
sweep takes each record's stable sibling lock and retains any record whose
`census_unjudged` latch is set. When process listings are unavailable,
cash-out can consume a dead worker record with retained pairs only after it
rechecks every pair and process group while holding the record lock. On
Windows, bounded cleanup keeps the command child unreaped until the asynchronous
`taskkill.exe` helper exits, preventing its PID from being reused during tree
termination. Test cleanup reaps owned children before signalling and only
signals reparented children when their captured start token still matches.
For ordinary branch names, the native workflow runs both focused suites so a
path-triggered workflow cannot complete a build without executing ticket
tests.
