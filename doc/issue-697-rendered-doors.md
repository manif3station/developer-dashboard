# Issue 697: Rendered page action links

Rendered saved pages expose three distinct actions: Share opens the canonical
render, View Source opens the plain text source route, and Edit opens the
editor. Skill pages use the same actions when their `/app` aliases resolve to
the skill document.

For saved bookmark IDs whose final segment after a `/` is `source` or `edit`,
the Share link adds `?dd_render=1` so it keeps opening the rendered bookmark.
Bare IDs `source` and `edit` use their ordinary Share URLs.

If a saved bookmark shadows an explicitly opened `/skill` route's `/app` alias,
the explicit skill render keeps Share on its `/skill` route. View Source uses
that route with `mode=source`, which reads the skill document without executing
it. Edit is omitted because the `/app` editor route resolves to the saved
bookmark. The ordinary `/app` route continues to prefer saved bookmarks.

The ticket-specific regression is `t/1245-issue697-rendered-doors.t`. It checks
the exact action links, follows them through route handling, and proves that
the shadowing saved bookmark remains reachable through `/app`.
