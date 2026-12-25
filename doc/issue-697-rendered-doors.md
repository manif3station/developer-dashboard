# Issue 697: Rendered page action links

Rendered saved pages expose three distinct actions: Share opens the canonical
render, View Source opens the plain text source route, and Edit opens the
editor. Skill pages use the same actions when their `/app` aliases resolve to
the skill document.

For saved bookmark IDs with at least one segment before a final `/source` or
`/edit`, the Share link adds `?dd_render=1` so it keeps opening the rendered
bookmark. Bare IDs `source` and `edit` use their ordinary Share URLs.

If a structured or raw URL saved bookmark shadows an explicitly opened `/skill`
route's `/app` alias, Share and View Source stay on the explicit skill route.
The route keeps all segments of a nested skill name, and dispatch resolves the
longest installed skill prefix. View Source uses `mode=source`, which reads the
skill document without executing it. Edit is omitted: a structured bookmark's
editor route opens that saved page, while a raw URL bookmark's editor route
answers 409 because the entry is not editable. The ordinary `/app` route keeps
saved-bookmark precedence, including its redirect when the entry is a raw URL.

The ticket-specific regression is `t/1245-issue697-rendered-doors.t`. It checks
the exact action links, follows them through route handling, and proves that
the shadowing saved bookmark remains reachable through `/app`.
