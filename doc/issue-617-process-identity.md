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
- Web, supervisor and collector-loop spawn records include the start token and
  runtime scope. A live pid without a readable token is not published as
  proven identity.
- State-file publication checks write and close errors before replacing the
  prior record. If a later pid-file write fails after a complete state record
  was published, that complete record remains the authority for the process.
- If a writer cannot establish whether a pid is live, it fails visibly and
  does not publish a tokenless record. The stop-time naming census reports
  record, ajax-directory, file and liveness errors; it never reports a clean
  scan after one of those reads fails.
- A failed web spawn publication tears down only the spawned generation using
  its captured identity anchor. It never tears down a separately discovered
  listener.

## Stop behaviour

Family discovery identifies candidates; only the identity gate authorises a
signal. A refused descendant discovered before its parent is stopped remains
in the cleanup verdict even if teardown reparents it before the later census.
The claim is persisted with the token captured by that census when one exists.
When no token was available, the persisted claim is marked unproven and is
used only to name and retain the survivor. No saved claim can authorise TERM,
KILL or taskkill.

If a later census sees the same pid with a readable token, that census token
replaces the older saved token. A positive generation mismatch releases the
old claim; an unreadable identity remains unknown and therefore standing. A
failure to persist claims emits a warning and preserves the prior complete
state record.

## Focused verification

Run the ticket test from the `CODE` checkout:

```sh
prove -j 10 -Ilib -Iblib/lib -Iblib/arch t/1254-issue617-tokenless-records.t
```

The ticket test covers starter publication, web and collector writer failures,
tokenless legacy handling, unproven descendants, and token-bound persistence.
Native Windows and macOS legs remain owed until run on those platforms; a skip
does not count as a pass.
