# Issue 697: Rendered page doors

Saved rendered pages expose three separate actions:

- Share or Bookmark This Page opens the canonical rendered route, `/app/<id>`. If the final id segment is `source` or `edit` and a preceding path segment exists, the link adds `?dd_render=1` so the dispatcher opens the render instead of the colliding source or editor route. Bare ids `source` and `edit` keep their ordinary URLs.
- View Source opens the plain-text route, `/app/<id>/source`.
- Edit this page opens the editor route, `/app/<id>/edit`.

Disk-backed smart-routed skill pages use the same routes. Nested ids retain
their path segments, and encoded characters are escaped once. Nested skill
names keep all name segments and explicit routes dispatch to the longest
installed skill prefix. A `/skill` URL ending at a nested child skill serves
that child's index instead of a same-named parent route; a bare top-level
`/skill/<name>` route remains unavailable. When a saved bookmark or provider
shadows the `/app` alias, action links for a nested skill whose route tail is
empty keep the bare nested skill URL, so a deeper installed skill named
`index` cannot take over Share or View Source. If a saved bookmark or page provider
shadows an explicit skill route's
`/app` alias, or a child skill owns a parent dashboard's longer alias, Share
and View Source stay on the explicit skill route. Edit is omitted when a
saved bookmark or another skill makes its editor alias resolve elsewhere. If
only a provider owns the rendered alias, Edit remains because the editor route
still resolves to the skill document. Malformed provider inventories warn and
keep the explicit skill route. A custom route remains the Share and View Source
destination when its `/app` alias selects a child skill. Decoded custom path
segments are percent-encoded once in these links. Saved-alias validator
failures and other saved-entry read errors remain visible as warnings while
the explicit skill render and source remain available. When legacy `/app` `bookmarks` handling would
select a different dashboard, Share and View Source also stay on the explicit
skill route. Edit remains available when only the render alias consumes the
prefix and `/app/<id>/edit` still resolves to the requested dashboard; it is
omitted when the editor alias resolves elsewhere. A raw URL bookmark keeps its `/app` redirect and
its editor route returns 409 because it is not editable. The root editor's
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
It checks bare `source` and `edit` IDs, a reserved saved-page component, raw URL
aliases, nested child skill routes, and a parent dashboard route that would
otherwise resolve to a child skill. It also checks that a provider-only
render-alias collision keeps the matching Edit route, and that Share and View
Source for a nested skill index with a child named `index` keep the bare route.
The proof also covers a dashboard under the legacy `bookmarks` prefix when
the ordinary `/app` alias would select a different dashboard. It also checks
that custom route segments containing `#` or a literal percent escape are
encoded once and still resolve to the parent dashboard. Seven assertions
for the real `AUX` file fixture are skipped on Windows because `AUX` is a
reserved device name there.
