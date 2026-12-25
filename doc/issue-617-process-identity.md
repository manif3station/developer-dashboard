# Issue 617: Process identity publication and stop claims

Issue 617 requires live records to carry a usable process identity and
tokenless legacy processes to be named without signalling them. Ryan's 19 Dec
2026 ruling says that if the workers starter cannot read its own token, it
warns and proceeds to helper launch without publishing a record or pidfile.

## Publication rules

- When the starter token is readable, its complete record is written before
  helper launch and stays in place until a complete helper record replaces it.
  If the starter token is unreadable, it warns and proceeds without a record
  or pidfile under the recorded ruling.
- A detached loop child waits on the per-collector publication lock before its
  first tick. It verifies that its own committed identity record exists before
  it can launch a worker. If starter publication fails, the child exits without
  starting work, including when rollback cannot stop it immediately. The
  deliberate unreadable-token path is carried by a unique one-start marker;
  a missing record by itself never authorises the child to continue.
- A refused web starting-state write aborts serve-worker startup before the
  starter pidfile is published. Collector loop-state writes use `CORE::close`
  to detect final flush failures; print or close failures attempt to remove the
  incomplete staging path and leave the prior committed record in place. If
  unlink fails, the writer warns and leaves the staging file for later cleanup.
- Stale collector recovery warns and keeps files when loop state is unreadable.
  Stop aborts before signalling or marking the collector stopped if its cleanup
  snapshot cannot be read; the shutdown handler warns and exits without file
  cleanup if its final record is unreadable. Windows web teardown does not
  report confirmed cleanup when kill confirmation failed.
- Web, supervisor and collector-loop spawn records include the start token and
  runtime scope. A live pid without a readable token is not published as
  proven identity.
- State-file publication checks write and close errors before replacing the
  prior record. If a later pid-file write fails after a complete state record
  was published, that complete record remains discoverable and authoritative;
  the failure is reported without terminating the recorded listener.
- If the state record itself cannot be published, teardown is limited to the
  spawned generation identified by its captured anchor. If the complete state
  record already committed, cleanup does not signal that listener.
- A source-file unlink failure after a complete in-place state write is a
  cleanup warning, not a failed publication. The new target remains committed
  and the pending source remains visible for later cleanup.
- If a writer cannot establish whether a pid is live, it fails visibly and
  does not publish a tokenless record. The stop-time naming census reports
  record, ajax-directory, file and liveness errors; it never reports a clean
  scan after one of those reads fails.
- A start-time identity census that cannot read its records fails visibly
  before web startup; an incomplete scan is never treated as an empty one.
  Existing malformed or empty web and supervisor state files, and collector
  loop state that decodes to a non-object, also fail that strict census visibly
  instead of being mistaken for absent records.
- A live `starting` record is not presented as a running service to a
  concurrent start. Unresolved process-family claims survive web discovery and
  state cleanup until the recorded generation is positively gone.
- When a stop persists a surviving family claim, it uses the latest web-state
  generation as its base while holding the exclusive publication lock and
  merges unresolved claims, preserving any successor identity and endpoint
  published after the stop snapshot.
- Claim pruning also reads and updates the latest state under that lock, so a
  concurrent stop cannot erase a newly merged claim. Cleanup checks the
  captured generation against the latest state before removing files and
  refuses stale or tokenless snapshots. A cleanup without a snapshot preserves
  a live recorded process.
- Collector-loop cleanup uses the same per-name publication lock as startup and
  refuses to unlink a successor generation published after a stale discovery
  snapshot. It compares both start ticks and epoch tokens, so a same-PID
  successor with only an epoch token is retained. A reaped loop's state remains
  in place whenever active worker PIDs have not been proven stopped. A web stop
  returns an unconfirmed result when state-file cleanup fails, emits the
  cleanup error as a warning, and reports failed progress. A restart keeps that
  cleanup-uncertain status distinct from a process confirmed to be standing.
- If web discovery cannot acquire the state-publication lock to prune claims,
  it reports the failure and continues read-only listener discovery from the
  last state it read. It never retries the failed lock through cleanup. On a
  stale `starting` snapshot it excludes that same pid from listener discovery,
  while still allowing a separate proven listener to be returned. Signal
  shutdown reuses a publication lock already held by the interrupted
  operation.
- When a tokened family claim arrives for a pid with an older tokenless claim,
  the tokened claim replaces the tokenless one. Empty expected-state cleanup
  succeeds when no state file currently exists and does not report a stale
  generation.
- An incomplete process-family census stays incomplete after a later complete
  census. Collector-loop discovery also considers a regular committed
  `loop.json` when pidfile publication failed or a stale pidfile names a
  reaped predecessor. Stop also prefers a distinct live PID from committed
  state when the stale predecessor's number has been reused by an unrelated
  process, so the reused PID is neither signalled nor used to delete the
  successor's records. Discovery returns the loop only after the live process
  matches its identity and runtime scope, and does not remove the committed
  state before that fallback check. A state record naming a reaped child and no
  active workers can be removed with its stale pidfile; unreadable or
  unproven state remains for diagnosis. Collector startup also retries process
  and state discovery after rejecting a pidfile PID, then adopts a proven
  successor and repairs the pidfile when its start token is readable. If the
  token is unreadable, startup warns and returns the PID without publishing or
  repairing a record.
- The late-generation watch compares the normalized process token captured
  during admission with the normalized poll token, while still excluding
  zombies. This avoids dropping a same-generation process when procfs exposes
  a differently shaped raw tick value.

## Stop behaviour

Family discovery identifies candidates; only the identity gate authorises a
signal. A proven descendant discovered before its parent is stopped remains
in the final cleanup verdict even if teardown reparents it before the later
census. A refused descendant discovered before its parent is stopped also
remains in the cleanup verdict.
The claim is persisted with the token captured by that census when one exists.
When no token was available, the persisted claim is marked unproven and is
used only to name and retain the survivor. No saved claim can authorise TERM,
KILL or taskkill.

The pre-TERM recheck compares packed identity snapshots by start ticks first.
An epoch refinement with unchanged start ticks remains the same generation; a
real start-tick mismatch still refuses the signal.
The focused pre-TERM regression asserts that the refined identity snapshot was
read, so removing the second generation check cannot pass through its TERM
assertions alone.

If a later census sees the same pid with a readable token, that census token
replaces the older saved token. A positive generation mismatch releases the
old claim; an unreadable identity remains unknown and therefore standing. A
failure to persist claims emits a warning and preserves the prior complete
state record.

The all-scope stop names legacy records before stopping collectors. If that
census fails, it still attempts collector and web teardown, then reports the
census error instead of returning a clean result. A collector-only stop does
not depend on the web or ajax identity census.

## Focused verification

Run the ticket-specific tests from the `CODE` checkout:

```sh
prove -j 10 -Ilib -Iblib/lib -Iblib/arch t/1254-issue617-tokenless-records.t t/1302-issue617-successor-state.t t/1303-issue617-stop-census-deferral.t
```

These tests cover starter publication and pre-tick gating, web and collector
writer failures, tokenless legacy handling, stale cleanup races, stop verdicts,
unproven descendants, and token-bound persistence.
Native Windows and macOS legs remain owed until run on those platforms; a skip
does not count as a pass.
