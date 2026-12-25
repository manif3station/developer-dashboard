# Node VM Test Harness

The editor-script tests extract the real page script from t/1191-issue612-play-after-typing.t and run it in Node's VM. The driver supplies DOM stubs and a virtual clock; it does not run a browser.

Issue #634 adds scenario-scoped confirm() answers and target-local focus() and blur() events. The focus model records focus, focusin, blur, and focusout order, relatedTarget, and selected activeElement checkpoints. It keeps each scenario's confirmation answers isolated and defaults to yes when no staged answer remains.

The child runner treats a process signal or timeout as failure. It preserves the signal number and does not shift a signalled wait status into exit code zero. The focused test skips its synthetic POSIX signal-status cell on Win32, where wait statuses do not use POSIX signal encodings.

The harness has explicit limits:

- It dispatches events on the target; general bubbling, capture, and stopPropagation() are not modelled.
- It does not lay out, render, or paint a page, or implement browser default actions such as Tab navigation.
- It replays submitted forms; it does not bridge them to a live application.
- It does not prove real-browser focus rendering or timing, navigation, back-forward cache behavior, or live fetch and beacon delivery.
- Its storage quota and virtual clock are models, not browser implementations.
- The t/03 and t/08 attribute-order and source-text checks are neighbouring tests, not claims made by this VM harness.

A green VM cell proves only the behavior driven by that cell under this model. It does not establish any of the browser behavior listed above. The focused issue #634 pin is prove -j 10 -b -lv t/1224-issue634-harness-limits.t; its POD checks each limit and the evidence boundary.
