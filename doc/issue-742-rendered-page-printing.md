# Issue 742: Rendered Page Printing

Printing a rendered dashboard page uses a zero-margin Letter sheet. Its print-only rules set the product background to white and body text to 16 CSS pixels, hide `.dd-top-chrome`, hide product navigation and the product live-update disconnection notice only through `data-dd-print-owned` markers on direct children of `body > main`, and set `body > main` to a 69px top margin, 684px maximum width, and 28px padding with no shadow. The ownership markers preserve authored navigation emitted by page body or direct CODE output, and authored elements reusing the notice ID. These rules live in the shared rendered-page stylesheet.

The print rules do not target generic `header`, `nav`, or `*` selectors. User-authored headings, navigation, tables, links, and styled elements remain outside the product print rules. The editor route receives no rendered-page print block, and the rules are inactive on screen.

## Acceptance evidence

| Requirement | Evidence |
| --- | --- |
| Rendered-page route receives scoped print rules; editor route does not | `t/1269-issue742-rendered-print.t` requests both routes and checks the served CSS boundary. |
| User-authored headings, navigation from page body and direct CODE output, nested content, and shadows remain available | The focused test checks class/ID collisions in both content paths and rejects generic `header`, `nav`, universal, and broad shadow rules. |
| Screen styling is unchanged | All new declarations are in `@page` or `@media print`; `issue742-screen-after-source.png` records the final source route at 1280x1100 in screen media. |
| Approved print geometry and typography | The focused test pins Letter/zero margins, 16px body text, and the 69px/684px/28px card geometry. `issue742-print-letter-110dpi-final.pdf` and `issue742-print-letter-110dpi-final-page1.png` are generated from the actual source CSS at 110 DPI, matching the 935x1210 reference dimensions. Full-page RMSE is 0.00718638 (similarity 99.2814%). |
| Long content is not clipped | The 20-paragraph fixture renders across two Letter pages: the first page contains the 19 paragraphs visible in the reference, and paragraph 20 flows to page two. |

Run the focused regression from the source checkout with `prove -j 10 -lv t/1269-issue742-rendered-print.t`. The screen image records one current screen rendering; unchanged screen behavior is established by the print-only CSS scope. The PDF comparison is browser-rendered proof; it does not replace the route and selector assertions in the test.
