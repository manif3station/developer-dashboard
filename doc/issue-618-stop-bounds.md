# Issue 618: Stop Bounds and Restart Results

Stop and process-scan work uses the shared 180-second wall-clock deadline.
External commands reserve up to 2.5 seconds within that ceiling for their
bounded termination and reap path. A command is not started when there is not
enough time to preserve that cleanup window.
When a bounded POSIX command times out, the command's process-group leader is
kept unreaped through the final group signal. This keeps the original group id
reserved while surviving descendants are stopped and avoids signalling an
unrelated group if the numeric id is reused.

An all-scope restart includes every collector from its stop result. Collectors
that stopped and restarted are reported as restarted; collectors that remain
live are returned with `status => 'left standing'` and their stop details.
Callers can therefore distinguish a complete restart from one where a
collector remains running.

The focused regression test is `t/1203-issue618-stop-bounds.t`:

```sh
d2 exec prove -j 10 -I lib -I Developer-Dashboard-6.59/blib/lib -I Developer-Dashboard-6.59/blib/arch -lv t/1203-issue618-stop-bounds.t
```
