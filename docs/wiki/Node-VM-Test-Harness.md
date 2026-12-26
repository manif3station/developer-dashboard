# Node VM Test Harness

The t/1191-issue612-play-after-typing.t test extracts the real editor script from the app response and runs it in Node's VM. Its driver supplies DOM stubs and a virtual clock; it does not run a browser. The focused issue #634 test, t/1224-issue634-harness-limits.t, is different: it extracts the driver from t/1191, supplies an empty page script, and probes the harness itself. It does not test the editor script.

Issue #634 adds scenario-scoped confirm() answers and target-local focus() and blur() events. The focus model records focus, focusin, blur, and focusout order, relatedTarget, and selected activeElement checkpoints. It keeps each scenario's confirmation answers isolated and defaults to yes when no staged answer remains.

The t/1224 child runner has a 60-second deadline and checks signal and timeout status before decoding stdout. Empty output from a failed child is therefore reported as a child failure, not as malformed JSON. It preserves the signal number and does not shift a signalled wait status into exit code zero. The t/1191 runner waits for its Node child to exit and captures the raw wait status, but has no timeout. The focused t/1224 test skips both POSIX signal-status checks on Win32, where wait statuses do not use POSIX signal encodings.

The harness has explicit limits:

- It dispatches events on the target; general bubbling, capture, and stopPropagation() are not modelled.
- It does not lay out, render, or paint a page, or implement browser default actions such as Tab navigation.
- It replays submitted forms; it does not bridge them to a live application.
- It does not prove real-browser focus rendering or timing, navigation, back-forward cache behavior, or live fetch and beacon delivery.
- The 64KiB item describes the cumulative keepalive request-body budget shared by keepalive fetches still in flight and queued beacons. It does not model browser storage or eviction; the virtual clock is a model, not a browser implementation.
- The t/03 and t/08 attribute-order and source-text checks are neighbouring tests, not claims made by this VM harness.

A green VM cell proves only the behavior driven by that cell under this model. It does not establish any of the browser behavior listed above. The focused issue #634 pin is prove -j 10 -b -lv t/1224-issue634-harness-limits.t; its POD checks each limit and the evidence boundary.
