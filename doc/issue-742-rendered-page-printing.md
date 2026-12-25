# Issue 742: Rendered Page Printing

Printing a rendered dashboard page now hides only the product-owned `.dd-top-chrome` element, changes the product page background to white, and removes the product `main` card shadow. The rules live in the shared rendered-page stylesheet under `@media print`.

The print rules do not target generic `header`, `nav`, or `*` selectors. User-authored headings, navigation, tables, links, and styled elements remain outside the product print rules. The editor uses a separate stylesheet and receives no print rule from this change. Screen styling is unchanged.

The regression pin is `t/1269-issue742-rendered-print.t`. It requests a saved page through the web handler and checks the served CSS, user-content controls, and editor route boundary. It does not claim a browser PDF comparison or the required Ada visual review.
