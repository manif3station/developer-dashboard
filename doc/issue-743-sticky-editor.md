# Issue 743: Sticky editor controls

## Scope

Keep the existing Play and Save page bar visible while the editor scrolls. On
desktop widths above 900px, keep the page-sections rail under the bar and let
the rail scroll within its own column. The phone layout keeps its existing bar
and rail structure. This change does not reorder or resize controls.

## Behaviour

The top bar is sticky at the top of the viewport. The desktop rail uses the
measured 59px desktop bar height for its sticky offset and available height,
with its own vertical overflow. Focused instruction and title fields use the
measured bar height plus an 8px gap for scroll positioning: 59px on desktop
and 90px at the existing phone breakpoint. In print, both the bar and rail
return to normal document flow.

## Verification

Run the ticket test from the project root:

```sh
prove -b -lv t/1291-issue743-sticky-editor.t
```

The test checks the served editor HTML, desktop rail rules, phone rail rules,
focus offsets, and print flow. The offsets are CSS-only because the measured
bar heights are fixed at the existing desktop and phone breakpoints. A local
Chromium probe against the served editor response measured a 59px desktop bar
at 1280x720 and a 90px phone bar at 393x852. At 1280x720 the desktop rail had
661px of viewport height and 722px of content; at 393x852 the rail stayed in
normal flow and the page had no horizontal overflow. Focusing a field at the
bottom of each layout left it below the sticky bar (67px desktop and 98px
phone scroll margin). A separate probe with twelve additional sections
reached both ends of the rail with keyboard focus. These local measurements
check layout behaviour; they do not record Ada's 99% design comparison or
replace the required issue-hosted visual sign-off.

These local measurements check layout behaviour; they do not record Ada's
99% design comparison or replace the required issue-hosted visual sign-off.
