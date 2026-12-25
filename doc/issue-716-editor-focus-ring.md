# Issue 716: Editor focus indicators

## Purpose

This note records the visible focus behavior added to the bookmark editor and
the automated checks that protect it. It is for maintainers changing the
editor's embedded styles or focus behavior.

## Behavior

Each focused editor control activates `.editor-block:focus-within`, which paints
a 2px `#2273c2` box-shadow around the whole block, including its label and
editor surface. The shared rule covers instruction blocks, multiline title
areas and the single-line title input. The shadow is painted outside the
existing dimensions, so focus does not move surrounding content or alter the
editor's scroll geometry. The title input clears its native outline to avoid a
second indicator. In forced-colours mode, the whole block receives a 2px
`CanvasText` outline with a 2px offset so the indicator remains visible when
the platform suppresses box shadows.

## Verification

Run the Issue 716 test from the repository root:

```sh
prove -b -j 10 -lv t/1228-issue716-editor-focus-ring.t
```

The test checks the generated editor CSS and its selectors, verifies the
whole-block focus-ring colour and thickness, confirms that the title input
clears its native outline, and protects against changes that would make the
editor layout grow when focus changes or add a second inner indicator in
forced-colours mode. Its parser splits selector lists
only at top-level commas and rejects malformed selectors. The layout census
checks all focus selectors that can affect editor controls, including the
enclosing instruction form and page elements. A selector list proves a ring
only when every member is one of the supported editor selectors. The
declaration parser handles escaped delimiters and rejects a trailing escape.
The outline census recognises case-insensitive suppression shorthand regardless
of token order, including `hidden` and decimal zero widths with or without a
leading zero. It splits shorthand tokens outside CSS functions so RGB colour
channels cannot masquerade as zero widths, and it does not exempt focus rules
outside the exact replacement rings. Nested media conditions stay attached to
their rules. Forced-colours fallback checks inspect media queries separately
from supports and layer conditions, preserve width equality, and accept an
unrestricted media-list alternative only when it guarantees coverage across
forced-colour screen widths. Print-only alternatives and negated active
queries do not prove coverage. A compound query is not exempted just because
one condition mentions forced-colours none, and a possible match limited to a
colour scheme does not count as guaranteed coverage. Screen-capable negated
media types remain eligible when their other conditions can match, so they
cannot hide a narrow-width override. The checks compare supported selector
specificity and declaration order so earlier higher-specificity suppressions,
later winning suppressions, and suppressing longhands inside the fallback are
rejected. Existing findings do not stop the cascade scan before later
overrides are checked. The system colour check is case-insensitive.

## Acceptance evidence

The served editor route was rendered with a seven-block page fixture. At
1280x1100, the NOTE card measured x=260, y=652.734, width=730 and height=132.797
before and after focus, with scrollY=0. Its shadow changed from `none` to
`rgb(34, 115, 194) 0px 0px 0px 2px`. At 393x873, after bringing NOTE into view,
the card measured x=20, y=370.141, width=353 and height=132.797 before and after
focus, with scrollY=468 and document scrollWidth=393. The phone capture is
therefore clear of horizontal overflow. Ada's 99% visual signoff against the
attached after mock remains outstanding on the final PR head.
