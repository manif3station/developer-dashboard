# Issue 574: Stop Confirmation

`d2 stop` must report success only after the managed web process family has
been confirmed gone. The stop path waits up to 10 elapsed seconds after TERM,
escalates only members whose recorded identity still matches, and confirms
for up to 5 further elapsed seconds after KILL. An already-gone process needs
no wait. If confirmation fails, the remaining process IDs are named and the
command exits non-zero.

The same ownership boundary protects other runtimes on the host. A PID or
title alone does not authorise a signal. Collector survivors returned by the
collector stop path retain a `left standing` result through all-scope stop and
the CLI exit status.
An empty collector list is a successful no-op; it is not missing confirmation
data because the structured collector result itself is present.
All-scope stop also fails closed if that structured collector list is absent.

On POSIX hosts without procfs, RuntimeManager reads a complete `ps` process
listing with parent pid, process group, state, and UTC start time. A command
failure or malformed ordinary process row leaves the census unavailable, so it
cannot be reported as an empty family. Pid-zero or pgid-zero kernel rows are
skipped even when they have no usable start token. This supplies macOS with the
process-family evidence needed for exact identity checks and bounded stop
confirmation.

The regression coverage is in `t/1181-issue574-stop-confirmation.t`. Run only
that ticket test during implementation:

```sh
d2 exec prove -j 10 -lv t/1181-issue574-stop-confirmation.t
```

The ticket test reproduces a live reparented orphan on POSIX hosts. On macOS it
drives the compiled helper through its JSON protocol and verifies a rendered
detail window. A test-owned foreground process starts another native helper as
its child, publishes the exact serve identity through FileRegistry, and opens
that helper's detail window before `bin/d2 stop web` exercises the public stop
path. The test checks that the registered foreground and its helper are both
absent from the native process census, then repeats the start and stop with a
fresh pair. It also checks that a separate bystander remains outside the
selected family and that failed or malformed POSIX process listings stay
unavailable. Linux skips the native helper cells and does not satisfy AC4;
the macOS workflow is the deciding proof.
`.github/workflows/issue-574-macos-proof.yml` runs this one ticket test on a
native macOS runner. A Linux run skips those native helper assertions and does
not satisfy the macOS acceptance gate.
