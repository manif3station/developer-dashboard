# Issue 716: Editor focus indicators

## Purpose

This note records the visible focus behavior added to the bookmark editor and
the automated checks that protect it. It is for maintainers changing the
editor's embedded styles or focus behavior.

## Behavior

The instruction editor and multiline title editor sit inside `.editor-stack`.
When either field has focus, `.editor-stack:focus-within` paints a 2px
`#2273c2` ring with a box shadow. The single-line title editor receives the
same ring through `.editor-title-input:focus`. The rings are painted outside
the existing dimensions, so focus does not move surrounding content or alter
the editor's scroll geometry. The rules remove the native outline only while
replacing it with the visible ring.

## Verification

Run the Issue 716 test from the repository root:

```sh
prove -b -lv t/1228-issue716-editor-focus-ring.t
```

The test checks the generated editor CSS and its selectors, verifies the
focus-ring color and thickness, and protects against changes that would make
the editor layout grow when focus changes. Its parser splits selector lists
only at top-level commas and rejects malformed selectors. The layout census
checks all focus selectors that can affect editor controls, and the outline
census does not exempt focus rules outside the exact replacement rings.

## Acceptance evidence

The automated test establishes the style and layout invariants. Rendered
browser screenshots and measured desktop and phone layouts remain visual
acceptance evidence to collect in the project's supported browser workflow.
