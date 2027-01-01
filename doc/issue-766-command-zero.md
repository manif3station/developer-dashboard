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
  values cannot override a fresh file-backed result. Failure to allocate
  either command tempfile returns an explicit subscription refusal. If the
  hook-result tempfile allocation fails after the output tempfile was created,
  the output tempfile is removed.
- A pending subscription keeps its command identity while hooks run. When its
  last subscriber leaves and the idle period expires, the worker and its
  subprocesses are stopped and reaped before that identity can be reused.
  Failed hook results refuse the subscription explicitly, and a replacement
  does not take subscribers from the existing command until the new command
  has started successfully. Same-command replacements are queued in arrival
  order, so only one replacement hook worker runs at a time. A failed
  replacement leaves the last running command and its subscribers intact. If
  cancellation stops a producer that owns queued replacements, each connected
  queued client receives an explicit refusal before that producer is released,
  including when TERM collects the worker immediately. A repeat of a pending
  replacement joins it directly only when no later replacement is queued;
  otherwise it stays at its arrival position. A terminating exact-identity run
  also queues behind the active replacement instead of starting a competing
  producer.
  Queue replay only starts for the same client record while it remains
  registered and is not draining. Only adjacent live requests for the same
  identity coalesce, so intervening replacements retain their position.
  Duplicate adjacent declarations share a producer while each keeps its own
  declaration acknowledgement. Replay reuses a live matching producer and
  moves a terminating producer out of the identity slot before starting its
  replacement. Cleanup removes an identity slot only if it still holds that
  exact producer record.
- Worker requests carry valid UTF-8 filesystem paths as JSON text. Paths with
  bytes that are not valid UTF-8 use a validated hexadecimal byte envelope, and
  the worker reconstructs the exact bytes before path lookup. Non-ASCII and
  non-UTF-8 HOME fixtures verify hook discovery and execution across the worker
  boundary. The request is limited to 8 MiB, stored in a private temp file
  rather than passed as one process argument, and read in bounded chunks. It
  uses mode 0600 on POSIX. The worker and producer cleanup paths remove it.
  Oversized requests are refused after removing their temporary output and
  result files. File-backed hook result channels retain their owned tempfile
  path separately from the child-readable descriptor path; clearing a channel
  drops registry ownership before close and unlink, tolerates a file already
  removed, and reports other cleanup errors without wedging later channel
  updates. A running command producer owns its file-backed RESULT and
  LAST_RESULT channels until teardown, so another command preflight cannot
  remove files the running command still needs. A channel release failure
  remains visible as a warning and does not prevent queued input cleanup. The
  ended producer leaves its active identity slot and stays retained for a
  later cleanup retry through idle termination and replacement; shutdown
  reports a cleanup failure and keeps its producer ownership state. A result
  handle whose close fails is not closed a second time, while remaining
  tempfile cleanup can still be retried. A replaced producer whose hooks are
  still pending is marked cancelled. Its completed worker result is drained
  and its files are cleaned up without starting the retired command; the
  successful replacement starts normally. The cancelled command identity
  remains reserved until worker descendants finish terminating, so another
  subscription cannot start a competing worker during teardown. Queued replay
  applies the same reservation before starting another worker, and a listener
  may still join the already-running replacement while old descendants stop.
  Invalid WebSocket frame text remains rejected by the frame decoder.
- Unsubscribing a queued replacement removes only that queued request. Any
  standing command subscription the client already holds remains attached and
  keeps its idle clock unchanged. The producer PID remains owned until a
  non-blocking collection lands; a pending collection cannot release the
  producer identity.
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
