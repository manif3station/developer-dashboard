# Issue 697: Rendered page doors

Saved rendered pages expose three separate actions:

- Share or Bookmark This Page opens the canonical rendered route, `/app/<id>`. If the final id segment is `source` or `edit`, the link adds `?dd_render=1` so the dispatcher opens the render instead of the colliding source or editor route; ordinary ids keep their bare URL.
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
read-only, helper, and admin cases. It also follows saved and disk-backed skill
ids ending in `/source` and `/edit`, and keeps ordinary Share URLs unchanged.
The proof also saves a non-ASCII id, checks one-time UTF-8 escaping, and follows
its Share, View Source, and Edit links back through the corresponding routes.
