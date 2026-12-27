# Issue 547 Native WSS Proof

The native proof for the WebSocket TLS bridge is defined in
`.github/workflows/issue-547-native-wss.yml`. It runs
`t/1174-issue547-wss-bridge.t` and `t/1179-issue547-steward-owner-watch.t` on
Linux AMD64, Linux ARM64, macOS ARM64 and Windows AMD64 with a harness
concurrency limit of ten jobs. The second file pins bounded harness-owner
shutdown after the Windows wait hang. The workflow stages Node and jsdom where
needed so the page bridge cells cannot silently skip.

The Windows runner stages Socket 2.043 with its matching XS bootstrap in an
isolated local library. MakeMaker places both `Socket.pm` and the XS binary in
the architecture-specific directory. The workflow checks that location, sets
`PERL5LIB` in the active PowerShell process before the Socket probe, and
exports the same path for later workflow steps. The test passes the staged
architecture-specific directory through `DEVELOPER_DASHBOARD_PERL5LIB_PREPEND`
so each fixture child keeps the module and native bootstrap together ahead of
older core XS copies after normalisation.

The POSIX background certificate-failure proof checks each candidate port for
an existing listener and retries up to sixteen candidates. It checks both
ports immediately before the expired-certificate start and fails visibly if
it cannot find an unoccupied pair. This keeps an unrelated local listener
from invalidating the proof's initial-free premise.

The workflow assertions in `t/1174-issue547-wss-bridge.t` run in Git
checkouts and fail if the workflow file is missing. Distribution archives
omit Git metadata and `.github`, so the test names those repository-only
contract assertions as skips in an unpacked archive.
