# Issue 547 Native WSS Proof

The native proof for the WebSocket TLS bridge is defined in
`.github/workflows/issue-547-native-wss.yml`. It runs
`t/1174-issue547-wss-bridge.t` and `t/1179-issue547-steward-owner-watch.t` on
Linux AMD64, Linux ARM64 and macOS ARM64 with a harness concurrency limit of
ten jobs. Windows AMD64 runs the XS and native build checks only; it explicitly
skips both runtime tests. Therefore this workflow does not claim native Windows
runtime, WSS, certificate, port-selection or owner-watch proof. The second file
pins bounded harness-owner shutdown after the Windows wait hang on the Unix
runtime legs. The workflow stages Node and jsdom where needed so the page
bridge cells cannot silently skip.

The Windows workflow does not stage Socket 2.043 or run a Socket API probe.
Its evidence is limited to the declared dependency install and successful XS
and native target build. A successful Windows job must not be described as a
Windows runtime test pass.

The POSIX background certificate-failure proof checks each candidate port for
an existing listener and retries up to sixteen candidates. It checks both
ports immediately before the expired-certificate start and fails visibly if
it cannot find an unoccupied pair. This keeps an unrelated local listener
from invalidating the proof's initial-free premise.

The workflow assertions in `t/1174-issue547-wss-bridge.t` run in Git
checkouts and fail if the workflow file is missing. Distribution archives
omit Git metadata and `.github`, so the test names those repository-only
contract assertions as skips in an unpacked archive.
