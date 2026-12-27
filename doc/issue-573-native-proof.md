# Issue 573 Native Proof

The focused session-revocation proof is `t/1180-issue573-session-revocation.t`.
Run it with `d2 exec prove -b -j 10 t/1180-issue573-session-revocation.t` while
working on issue 573. The GitHub workflow runs the same file on Linux AMD64,
Linux ARM64, macOS ARM64 and Windows AMD64, requiring the live WebSocket cells
instead of accepting their local-environment skips.

The runtime-layer classifier pin injects an `EACCES` result into the Perl
`stat` builtin in a child process. The probe is written to a temporary Perl
file before the child starts; passing its multi-line source through `-e`
produced an empty successful child result on native Windows, so the injected
failure was never exercised there. Before installing the override, the probe
resolves the target's parent and the project parent, then compares their
normalised layer paths without recursively calling `stat`. This also covers
temporary roots whose logical and physical paths differ, as on macOS. The test
requires the child status, stderr marker and strict/tolerant discovery results
to match the injected refusal.
