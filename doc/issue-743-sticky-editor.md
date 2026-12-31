# Issue 743: Sticky editor controls

## Scope

Keep the existing Play and Save page bar visible while the editor scrolls. On
desktop widths above 900px, keep the page-sections rail under the bar and let
the rail scroll within its own column. The phone layout keeps its existing bar
and rail structure. This change does not reorder or resize controls.

## Behaviour

The top bar is sticky at the top of the viewport. The page synchronously
measures its rendered height and uses that value for the desktop rail offset,
available height, and the 8px focus scroll gap. A ResizeObserver refreshes
the shared offset when the bar changes size, including when its title or
account controls wrap. If ResizeObserver is unavailable, a window resize
listener remeasures the bar. The phone rail remains in its existing normal
flow, and print returns both the bar and rail to normal document flow.

## Verification

Run the ticket test from the project root:

```sh
prove -b -lv t/1291-issue743-sticky-editor.t
```

The test checks the served editor HTML and script, synchronous height
measurement, ResizeObserver setup and availability guards, the window-resize
fallback, desktop and phone rail rules, focus offsets, and print flow. The
59px desktop and 90px phone values remain CSS fallbacks; runtime offsets use
the rendered toolbar height. A local Chromium probe against the served editor
response measured a 59px desktop bar at 1280x720 and a 90px phone bar at
393x852. At 1280x720 the desktop rail had
661px of viewport height and 722px of content; at 393x852 the rail stayed in
normal flow and the page had no horizontal overflow. Focusing a field at the
bottom of each layout left it below the sticky bar (67px desktop and 98px
phone scroll margin). A separate probe with twelve additional sections
reached both ends of the rail with keyboard focus. These local measurements
check layout behaviour; they do not record Ada's 99% design comparison or
replace the required issue-hosted visual sign-off.
