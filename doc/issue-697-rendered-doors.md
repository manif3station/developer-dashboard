# Issue 697: Rendered page action links

Rendered saved pages expose three distinct actions: Share opens the canonical
render, View Source opens the plain text source route, and Edit opens the
editor. Skill pages use the same actions when their `/app` aliases resolve to
the skill document.

For saved bookmark IDs with at least one segment before a final `/source` or
`/edit`, the Share link adds `?dd_render=1` so it keeps opening the rendered
bookmark. Bare IDs `source` and `edit` use their ordinary Share URLs.

When the saved-page store rejects a skill ID, or a saved bookmark or provider
occupies the skill page's `/app` alias, Share and View Source stay on the explicit skill
route. A malformed provider inventory warns and keeps that explicit route.
When only a provider owns the alias and no saved bookmark does, Edit remains
available because its editor route still resolves to the same skill document.
The same applies when a child skill owns the longer `/app` prefix of an
explicit parent dashboard route. Nested skill names retain every segment, and
dispatch resolves the longest installed skill prefix. View Source uses
`mode=source`, which reads the selected skill document without executing it.
When a `/skill` URL ends at a nested child skill, it opens that child's index
instead of treating the child name as a route on its parent. A bare top-level
`/skill/<name>` route remains unavailable.
When a saved bookmark or provider shadows the `/app` alias, action links for a
nested skill whose route tail is empty keep the bare nested skill URL, so a
deeper installed skill named `index` cannot take over Share or View Source.
If legacy `/app` `bookmarks` handling would select another dashboard, the
explicit skill route remains the Share and View Source target and Edit is
omitted.
Custom routes remain the Share and View Source destination when their /app
alias selects a child skill. Their decoded path segments are percent-encoded
once. Invalid aliases and other saved-entry read
failures remain visible as warnings while the explicit skill page stays usable.
Edit is omitted when its alias is invalid or resolves to another document. A
structured saved bookmark keeps its editor route; a raw URL bookmark's editor
route answers 409 because the entry is not editable. The ordinary `/app` route
keeps saved-bookmark precedence, including redirects for raw URL entries.

The ticket-specific regression is `t/1245-issue697-rendered-doors.t`. It checks
the exact action links, follows them through route handling, and proves that
the shadowing saved bookmark remains reachable through `/app`.
