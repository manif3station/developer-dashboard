# Issue 343 census - stop and restart behaviour, staged verdicts

Staged by Faye, 12 Dec 2026, against master 0c7d26c03 in a fixture home
(i343-check worktree, i343-home fixture), every verdict from a live staging
censused by pid and start time before and after the form. The ruled behaviour:
on every stop and restart form, everything the serve spawned terminates with
it; a restart starts clean.

Totals: 102 cases. GAP 78. HOLDS 24.

## Normal cases - 52 (13 sets x 4 forms: stop, restart, stop web, restart web)

Uniform verdicts across all four forms unless noted.

HOLDS (16):
- Serve set itself (master and workers): terminated on every form; the
  restart forms bring a clean new set answering 200.
- Collector loops (housekeeper, supervisor): stopped or restarted by the
  plain forms; left running by the web forms, which is their correct scope.
- Websocket status producer (internal, no process): streamed, spawned no
  process, ends with the serve.
- Websocket collectors producer (internal, no process): same.

GAP (36) - the spawned set survived every form whole, roots reparented to 1,
start times unchanged:
- Ajax tree, three levels, request in flight (4 forms).
- Ajax leaf, root alone (4).
- Ajax two-level tree (4).
- Ajax deep chain, six levels (4).
- Ajax wide tree, eight children (4).
- Singleton ajax tree (4) - see the singleton note below.
- Websocket producer family, one held subscription (4).
- Two subscriptions sharing one producer (4).
- Two producers under two subscriptions (4).

## Edge cases - 50

Batch shapes, each staged under all four forms (28 cases, all GAP - every
pid the shape leaves standing survived every form):
- Stubborn root: the ajax root ignores TERM.
- Stubborn child: a child ignores TERM, the root does not.
- Escapee: a descendant setpgids itself into its own process group, with its
  own child there.
- Daemon: the grandchild double-forks and stands under pid 1 before the form.
- Orphan: the ajax root exits before the form; its children stand.
- Detached: the request completes before the form; its child stands.
- Slowterm: the root delays its TERM exit by three seconds (the delay never
  engaged; nothing sent it a TERM).

Timing and scope singles (22):
- GAP: a tree whose child is born at +8s while a stop issued at +4s runs -
  both stand after the stop.
- GAP: an ajax tree one second old at a stop.
- GAP: an ajax tree one second old at a restart.
- GAP: a producer inside its no-listener grace at a stop - the stop did not
  cut the grace; the family stands.
- GAP: a producer orphaned by a restart - after the listener disconnects
  under the new serve, the family stands 40s on, past its grace, because the
  record died with the old serve and no reaper ever runs for it.
- GAP: a stop issued during a restart - the tree stands; the serve end state
  was a clean stop, no half state.
- GAP: a direct TERM to a foreground serve's master - serve dies, tree
  stands.
- GAP: a direct INT to a foreground serve's master - same.
- GAP: restart twice - the first generation's tree stands after the second
  restart.
- GAP: restart twice - the second generation's tree stands after the second
  restart.
- GAP: two concurrent trees from the same ajax file at a stop - both stand.
- GAP: a three-generation websocket family at a stop - all three stand.
- GAP: two users sharing one producer at a stop - the join held (one
  family); the family stands.
- GAP (singleton dispatch, found by the census): after a singleton worker
  was killed out of band, a fresh drive of the same singleton name produced
  nothing, while a new name engaged at once.
- HOLDS: a producer whose idle-path termination completed just before the
  stop - nothing stood for the stop; the idle path's own TERM-then-KILL
  escalation had taken the TERM-ignoring family inside its window. (The stop
  landed just after the one-second window closed, not inside it; the case
  proves the combined path leaves nothing standing.)
- HOLDS: a short-lived producer that ended naturally before the stop -
  nothing stood.
- HOLDS: a refused subscription (unknown command) - nothing spawned,
  nothing stranded at the stop.
- HOLDS: a stop issued twice - clean no-op, exit 0.
- HOLDS: a stop web issued twice - clean no-op, exit 0.
- HOLDS: a restart with nothing running - starts a clean serve, exit 0.
- HOLDS: another runtime's serve as bystander - its serve answers on and
  its tree stands untouched through this home's stop.
- HOLDS: a collector-scope stop (d2 collector stop) - collectors stopped,
  the web serve and its trees untouched, nothing stranded. (d2 stop
  collector is refused with a pointer to this form.)

## Staging notes

- Singleton: in a dedicated staging the singleton worker itself (titled
  d2 ajax: cs2, a worker's child, its tree carrying the title) survived a
  plain d2 stop whole, as did an ordinary ajax process beside it. The
  earlier code-read expectation that the managed-ajax finder takes the
  singleton set on the stop path is corrected by this staging: on this path
  it did not.
- Fan-out: every connected socket receives frames for every identity; the
  browser filters client-side. The census drivers filtered by identity from
  the second batch on.
- Every staged process was cleaned up by exact pid or group and verified
  gone; no serve processes remain.

## Annotation, 13 Dec 2026 (Faye, on Ryan's adjudication)

The history above stands as filed. This annotation rides beside one line
of it: the edge-case entry "GAP (singleton dispatch, found by the census):
after a singleton worker was killed out of band, a fresh drive of the same
singleton name produced nothing, while a new name engaged at once."

The re-engagement observation in that line is unreproduced. Four orderings
were staged against master after the pins were delivered: (1) the worker
killed before the first serve's stop, a second serve driving the name -
the ruled pin shape; (2) the worker killed after the second serve had
booted; (3) a second serve driving the name in its own generation, its
own worker killed out of band, the same serve driving the name again;
(4) the same-serve shape, the worker spawned, killed and re-driven under
one serve, staged twice. Every ordering respawns or replaces; none
stalls. A further staged fact from the same work: a new serve's first
drive of a singleton name terminates the previous generation's standing
set and spawns its own, rather than joining the standing worker.

The original staging did not record the two conditions a reconstruction
needs: which serve generation the stalled drive ran under, and the wait
it was given. Those conditions were never written down, so the
observation cannot be reconstructed exactly, and it is annotated as
unreproduced on that basis, not as withdrawn staging.

The closing shape: the cross-generation cell stands in
t/1123-serve-stop-spawned-trees.t as a green guard over the ruled shape
(branch test/issue343-stop-restart-spawned-trees at 34a2a9fec).

No census verdict or tally moves. The count stands at 102 cases, GAP 78,
HOLDS 24. The stop-survival finding for singleton trees stands untouched
- it staged repeatedly, in the census batches and again in every ordering
above. Only the re-engagement observation in the named line is annotated.
