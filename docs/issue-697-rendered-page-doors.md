# Issue 697: Rendered page doors

Saved rendered pages expose three separate actions:

- Share or Bookmark This Page opens the canonical rendered route, `/app/<id>`.
- View Source opens the plain-text route, `/app/<id>/source`.
- Edit this page opens the editor route, `/app/<id>/edit`.

Disk-backed smart-routed skill pages use the same routes. Nested ids retain
their path segments, and encoded characters are escaped once. The root editor's
Share link is unchanged. A skill Play POST renders the user's typed content in
memory; its existing View Source door stays on the editor route because the
plain-text source route reads the stored skill file. With `--no-editor`, the
rendered Share, View Source, and Edit links are hidden and the direct routes
remain guarded.

The focused ticket proof is `t/1245-issue697-rendered-doors.t`. It checks exact
hrefs and counts, follows each saved and skill door, verifies that source and
edit do not execute page content, and checks encoded, nested, transient, editor,
read-only, helper, and admin cases. Non-ASCII route composition remains part of
the separate #661 work.
