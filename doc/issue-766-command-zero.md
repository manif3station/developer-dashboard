# Issue 766: Command Named `0`

Command names are strings. The literal name `0` is valid and must not be
confused with an absent or empty name.

## Supported command roads

- Skill command: `cli/0`, invoked with `d2 example-skill.0`.
- Top-level custom command: `cli/0`, invoked with `d2 0`.
- Hooks: `cli/0.d` runs before its matching command on CLI and WebSocket roads.
- WebSocket hooks run in an owned worker process, so a slow hook chain does
  not block the serving loop. The service polls completion without waiting,
  starts the command only after hook completion, and passes the service
  environment through the worker process environment rather than its argument
  vector. Result-channel variables are reset for each command so stale inline
  values cannot override a fresh file-backed result.
- A pending subscription keeps its command identity while hooks run. When its
  last subscriber leaves and the idle period expires, the worker and its
  subprocesses are stopped and reaped before that identity can be reused.
  Failed hook results refuse the subscription explicitly, and a replacement
  does not take subscribers from the existing command until the new command
  has started successfully. Same-command replacements are queued in arrival
  order, so only one replacement hook worker runs at a time. A failed
  replacement leaves the last running command and its subscribers intact. If
  cancellation stops a producer that owns queued replacements, each connected
  queued client receives an explicit refusal before that producer is released.
  Queue replay only starts for the same client record while it remains
  registered and is not draining. Duplicate declarations for one queued
  identity share a producer while each keeps its own declaration acknowledgement.
  Replay reuses a live matching producer and moves a terminating producer out
  of the identity slot before starting its replacement.
- Worker requests carry filesystem paths as JSON text and reconstruct their
  UTF-8 bytes before path lookup. Non-ASCII HOME, skill and named-path fixtures
  verify that hook discovery and execution survive the worker boundary.
- Lookup and discovery: `d2 which 0`, `d2 which example-skill.0`, skill usage,
  suggestions and shell completion include the command.

Ordinary command names continue to dispatch normally. Empty and missing
command names keep their existing refusal behaviour. Public top-level command
and hook lookup validates path segments so traversal cannot reach a sibling of
the CLI root.

The focused regression test is `t/1279-issue766-command-zero.t`. Run it with:

```sh
prove -b -j 10 -lv t/1279-issue766-command-zero.t
```
