# Issue 551: System Menu Service Isolation

The macOS System Menu is optional. `SystemMenu::Runner->run_with` runs the
foreground service callback even when menu startup fails and reports menu
failures visibly. A dedicated watcher process owns the worker and restarts it
with growing backoff capped at 30 seconds. Shutdown stops and joins the menu
processes; if shutdown cannot be confirmed, the failure remains visible and
ownership state is retained for retry.

If a replacement watcher starts but its identity note cannot be published,
the monitor confirms cleanup of that child, reports the failure, and retries
with growing backoff capped at 30 seconds while the foreground service remains
available.

On POSIX, watcher notes require a readable process start token. If identity
capture fails, the monitor ends and reaps the child it just spawned before it
retries; an older bare pid note for an exited child does not block recovery.
Live processes with unproven identity remain untouched, and the monitor does
not start a duplicate watcher while their status is uncertain.
When an exited child is named by an older bare pid note, the monitor collects
it before publishing a replacement. If cleanup of an unreadable replacement
does not confirm on its first attempt, cleanup is retried while the monitor
keeps the next watcher deferred. A successful reap is distinguished from a
timeout so no signal is sent to a released pid.

The menu caps hints at 500 bytes and detail text at 64 KB, including an
elision marker with the original byte count. UTF-8 sequences are kept whole.
The menu root is displayed as `D2` unless a collector uses that name. In that
case, the root gets a unique internal identity that remains consistent across
menu projection, wire updates, and refreshes; the collector keeps its name and
icon. The worker lifecycle uses processes and does not depend on Perl
interpreter threads.

## Focused proof

Run the ticket-created lifecycle test from `CODE`:

```sh
d2 exec prove -j 10 -lv t/1176-issue551-menu-isolation.t
```

The test covers serving during menu failures, worker and watcher recovery,
bounded restart behavior, payload limits, root-name collisions, shutdown
cleanup, and the accepted native process behavior documented in Issue 551.
The `Issue 551 native platform proof` workflow runs this pin on native Linux
AMD64, Linux ARM64, macOS ARM64, and Windows AMD64 runners. Windows cells that
stage POSIX-only menu shapes are reported as named skips by the test.
