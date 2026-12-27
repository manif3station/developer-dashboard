# Issue 547 Native WSS Proof

The native proof for the WebSocket TLS bridge is defined in
`.github/workflows/issue-547-native-wss.yml`. It runs
`t/1174-issue547-wss-bridge.t` on Linux AMD64, Linux ARM64, macOS ARM64 and
Windows AMD64 with ten parallel test jobs. The workflow stages Node and jsdom
where needed so the page bridge cells cannot silently skip.

The Windows runner stages Socket 2.043 with its matching XS bootstrap in an
isolated local library. MakeMaker places both `Socket.pm` and the XS binary in
the architecture-specific directory. The workflow checks that location, sets
`PERL5LIB` in the active PowerShell process before the Socket probe, and
exports the same path for later workflow steps.

The workflow assertions in `t/1174-issue547-wss-bridge.t` run only when the
workflow file exists. Distribution archives omit `.github`, so the test names
those repository-only contract assertions as skips in an unpacked archive.
