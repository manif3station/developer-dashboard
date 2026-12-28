# Issue 736: State Root Cleanup

Housekeeper examines the full aged state root before removal, including collector
and supervisor PID files, loop records, persisted worker PID arrays, and worker
token-map keys. A live PID or one that cannot be ruled out keeps the root intact.
EPERM, incomplete directory listings, unreadable records, and read errors after
partial bytes also keep the root, with a visible retention reason.

When a loop record is torn, Housekeeper recovers scalar PID fields and any
complete `active_worker_pids` array or `active_worker_tokens` map whose key is
an object member. A `null` worker collection means there are no workers. If a
collection is incomplete or cannot be safely inspected, Housekeeper retains the
root. A complete collection containing only dead PIDs does not block age-based
cleanup. Torn records with no discoverable holders remain eligible for removal
after the configured minimum age.

The final removal check rereads every numeric token in unchanged collector and
supervisor PID files. This closes the race where a new live or unproven holder
appears after the first census. Cleanup never signals a PID it finds in a stale
state root.

Run the issue regression with:

```sh
d2 exec prove -lv t/1197-issue736-housekeeper-state-root-census.t
```
