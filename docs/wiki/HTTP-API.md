<!-- verified-at: cdf579729e1ebc447b4efce60ac4f194222feaa3 -->
# HTTP and API Routes

A fresh runtime binds `127.0.0.1:7890`; that is not a standing promise.
Every plain serve saves its host and port - `serve workers` saves only the count, so a later plain serve uses the previously saved host and port - so a wider bind given once, configured
or on the command line, persists into later plain serves, and `serve
workers N` on a stopped dashboard starts it on `0.0.0.0:7890`
by default, saved host and port ignored, saved SSL reloaded by the background child - a defect, and neither a
configured nor a commanded bind. Use that form only while running. Trust is decided from the remote
address and Host header, with `DEVELOPER_DASHBOARD_SSL_PROXIED` removing
the loopback-admin shortcut and configured SSL subject alternative names
counting as local aliases. An empty Host from a loopback peer is admin
only on a direct `handle()` call: the served layer substitutes
SERVER_NAME, and its port where one stands, for an empty Host before
trust is judged, so as served the empty case never stands where a server
name does.
Origin and Referer are cross-site (CSRF) inputs only, not the trust tier.
See [Access](Access). This page is the route map, limits included.

## Methods, in full

The count is 25 route-table entries, not a sum of overlapping method and
resolution shapes, and it stands only under a deduplication judgement
declared in full in the coverage list, because the source does not print
25 on its own. The Dancer layer declares 20 routes: 12 call a handler
directly, nine of those duplicating a dispatcher branch, and the rest
forward a pattern or the catch-all into the dispatcher. Counting a
direct declaration and the branch it duplicates once, forwarding patterns
and the catch-all not at all, and the invalid app id 400 guard at the head
of the dispatcher as a guard rather than an entry leaves three
pre-authentication handlers (`POST /login`, `GET /logout`,
`GET /favicon.ico`) plus the 22 branches of the dispatcher in source
order, the last two being the custom-route fallback and the plain 404,
which has no named handler and is returned inline.
`docs/coverage/routes-features.md` lists them one by one with that
judgement in words and every resolution. It is a hand read: the
mechanical documentation coverage gate is ticket 596, separate pair
work, and until it lands no enumerator stands behind the 25. Around them stand skill
`lib/Dashboard.pm` routes, the SSL plain-HTTP redirect, cross-site 403,
login 401, machine API 403, framework 404 and 405, and handler 500s. There
is no unauthenticated any-path 401. In the ordinary case the favicon
answers 200 and logout 302, but neither is unqualified: a skill
authorisation hook matching `GET /favicon.ico` or `POST /login` can force
a 401 or 403 onto the built-in (below), and logout refuses a cross-site or
same-site fetch label whose browser source does not name this dashboard.
Login accepts a POST, and cross-site, API, framework and SSL refusals can
answer first.

GET and POST reach the dispatcher, POST through the catch-all where no
POST route is registered, so do not read a GET row as GET-only unless it
says so. HEAD is narrower than either. Dancer2 as installed registers a HEAD
twin only for a route declared with `get` - the cpanfile asks for 2.3.0 or
later, a minimum and not a pin, so this is the probed behaviour of that
floor, not a guarantee about every later Dancer2 - and its Head middleware strips
the body; it does not convert every HEAD to GET. HEAD therefore runs the
handler for `/logout`, `/apps`, `/favicon.ico`, `/system/status`, the three
shims, `/(js|css|others)/<tail>`, `/app/<id>/source`, `/app/<id>/edit` and
`/app/<id>` (an action-shaped tail included, as a page), and gets the
framework 404 for `/`, `/login`, every `/ajax` shape, `/skill/...`,
`/action` and custom paths. Current defect, not a contract: `HEAD /logout`
deletes the session and helper account exactly as GET does, and a HEAD page
render runs its CODE; do not use HEAD as a safe probe here.

PUT, DELETE, PATCH, OPTIONS and QUERY have no built-in routes and get the
framework 404, unless a skill `lib/Dashboard.pm` registers that method; a
method name outside the framework's supported set gets 405. The plain-text
404 is the GET and POST catch-all only. The SSL redirect answers any method
before any of this (below). A handler that dies before its response is
built is a 500, and that is not every death: a page CODE block that dies
renders inside a 200 page as a runtime-error block, and an Ajax handler
that dies once streaming has started rides in a 200 stream, its error in
the body. The status alone never proves the code ran clean.

Genuine exceptions: `POST /logout` and `POST /favicon.ico` are authorised
first (401 unauthenticated, 403 foreign), then reach only a custom route or
the plain 404. `GET /action`, and bare `/app`, `/js`, `/css`, `/others` and
`/skill`, match no dispatcher pattern, so a custom route can claim them.
`GET /app/<id>/action/<a>` is the nested page id `<id>/action/<a>`: a nested
saved or skill page renders, a nested missing page is 404, never the blank
editor, which is single-segment missing only.

Direct `handle()` callers (tests, embedding) see a different table: it
dispatches PUT, DELETE and PATCH through almost everything, treats
`/logout` and `/favicon.ico` as method-agnostic, and cross-site-checks the
favicon, where the served GET favicon has no such check. Cross-site checks
do not run before everything in the served stack: the SSL redirect, framework
404 and 405, and GET favicon precede or bypass them.

## Parameters

`POST /app/<id>` without the editor's own Play marker, on the plain
page shape, is neither Play nor a save for a stored page: it renders it
and ignores an `instruction` field. The `/source`, `/edit` and
`/action` POST roads stand before that legacy road and answer as
themselves. The marked form is the editor save for a saved page, under
the markers below. The
other shapes stand: a missing
single segment is the blank editor, a nested missing page 404, a raw entry
a 302 or internal forward, and provider and skill pages render. An external
redirect appends the raw query string where one stands, otherwise the merged
query and body parameters; a skill raw-URL bookmark also 302s.

Body parameters are parsed only for POST on the generic routes. A skill Ajax
handler that exists parses the body on GET or POST (HEAD never reaches it),
and a custom route to one keeps that; a direct missing skill file falls to
the saved path first, so its GET body is dropped. Duplicate keys are
last-wins, except `mode`, whose duplicates stand whole for a mode
judgement that reads them (issue 658); a handler outside that judgement,
Ajax and an action runner included, still reads the last `mode` value as
one string, the body winning whole over the query first, so an Ajax
`QUERY_STRING` carries the pair exactly once and its params JSON and
`params()` hold a string, never an array. The body is always read as
urlencoded `key=value` pairs with no
Content-Type check: a JSON body is never decoded as JSON, only split on `&`
and `=`. Named parameters are `instruction`, `mode`, `token`, `atoken`,
`id`, `file`, `page`, `type`, `singleton`, `username`, `password` and
`redirect_to`. Arbitrary parameters are not passed through whole:
`token`, `atoken`, `id`, `mode` and `instruction` are stripped from page
state, and a saved `/app` render passes an empty runtime-context parameter
hash, though merged page state still stands.

The editor's own request markers are internal, not a page interface, and
a page never sees them: they are deleted from page state and from the
parameters CODE and templates receive, and stripped from bookmark and
skill forwards and from bookmark redirects, a marker joined by
semicolon included, so an ordinary pair beside one stands whole. That
stripping is not every redirect's: the login redirect carries its
query whole. `dd_play` at `1`, carried in the
query of the address Play posts to, with an `instruction` in the body,
names that `POST /app/<id>` the editor save for the full id, judged
before the source, edit and action shapes, so a nested id ending in one
of those words still saves, for a saved page; an instruction field
alone names nothing. A skill page is read only there: in render mode it
is decorated and rendered with nothing stored, and in edit mode it is
refused 409 into the editor standing, typed whole.
`dd_render` at `1` on a GET names the full id to render, judged before
those shapes; where the tail itself spells edit, source or an action,
only a page standing under that full id takes the render. With none
standing, the edit and source tails (the slash is required; a bare edit
or source word stays on the render road) answer the editor or source
they spell, while a GET action tail falls to the legacy page road,
the action matcher itself being POST only.
`dd_autosave` at `1` in the body, on the root and editor POST roads
that judge it, asks for the structured autosave acknowledgement rather
than a page - stored, no BOOKMARK to save, or an instruction missing -
while a skill page is refused plainly, read only, never acknowledged as
stored. It is not universal: an unmarked `POST /app/<id>` on the legacy
road ignores it, and an editor-disabled or invalid-instruction answer
is not that structured acknowledgement. The acknowledgement is answered
as `application/json`, and the editor believes it only under that media
type whole, parameters such as a charset allowed; a 2xx under another
name is an invalid acknowledgement, not a refusal, and nothing is marked
saved. `dd_autosave_token` and
`dd_ack_nonces` are reserved marker names stripped the same way; nothing
in the program sets either or reads a value from either today, so no
meaning is claimed for them beyond the reservation.
`dd_ordering` is the hidden editor ordering field. An editor form
carries it so the server can judge the save it rides on: the
revision of the base the editor started from, an editor token and
a sequence, under a per-page lock. A save outside the accepted set
is refused with 409 in plain words, never a silent win over work
it did not start from. It is transient machinery, not page input:
page code never sees it in its parameters, and it is stripped
from the external bookmark redirect roads, the login redirect
above apart. Setting any of the six yourself is unsupported,
and none reaches a page.

On `/`, `instruction` in the query does not simply render: the default mode
is edit, an unnamed transient document is 403 while transient URLs are
disabled, and no-editor is 403. Edit and source execute nothing (issue 658):
on a face that reads the mode, render, Play included, is the mode that
prepares a page, so its CODE blocks and templates never run on the way to
an editor or a source view, and a page whose CODE hangs still opens for
the edit that fixes it; the page action route, which reads no mode,
prepares its page too, its prepared state being load-bearing, and Ajax
executes its handler as designed. The modes are `edit`, `source` and
`render` spelled exactly, and the 400 faces carry their qualifiers: beside
an instruction, on `/` and on an editor POST alike, a blur autosave and a
marked `dd_play` save included, an unknown mode, a query and body mode
that disagree or differing duplicate `mode` keys in one string is 400
`Invalid mode` before anything is saved, refused read-only or executed
and before no-editor, while an accepted mode there under no-editor is 403
and the read-only skill 409s are editor-enabled only; a `/` token, where
transient URLs are allowed at all, judges the same bad modes 400 before
the page is loaded, and under no-editor its source is 403 while its edit
is forced to render and its render answers 200; a skill page route that
resolves to a page, a raw-URL bookmark 302ing before any judgement,
answers the same bad modes and `mode=edit` 400 before preparation, its
source 403 under no-editor and its render, no mode included, 200 there.
Every invalid-mode 400 above carries none of the page, as does a skill
autosave's plain 409, and identical duplicates are the one mode they
name. The judged mode governs the save faces too (issue 651 with 658):
a direct Play that saves under a different id than the address - a
rename on the editor POST, or a blank-editor page named by its
BOOKMARK at the root - answers 303 to the stored page with
`dd_render=1` before any preparation, so CODE runs once on the landing
GET, identical duplicates and query and body agreement landing exactly
as a single render; an explicit skill edit, the no-mode default
included, is refused 409 into the editor standing with the typed page
whole, never a plain line over the only copy, while a skill render
still renders in memory with no write. The named `/edit` and `/source` routes govern
whatever mode or marker rides beside them, a POST edit with no instruction
included, and are 403 under no-editor; a saved render, an action and Ajax
judge no mode at all.
A skill page route reads the mode: `mode=source` shows the source inert and
403 under no-editor, `mode=edit` is no mode a render route accepts and is
400 `Invalid mode` before preparation, no editor and no Play path handed
out, the named skill editor and its designed Play, the marked `dd_play`
POST included, standing untouched; no mode renders, and a raw-URL skill
bookmark still 302s. An internal bookmark forward carries every mode value
from the bookmark, the query and the body whole for the destination to
judge, so a contradicted or unknown mode to a skill page is 400 in either
order and agreement stands. A saved `/app/<id>` render does not read a mode
and renders as it always has, direct, marked or forwarded, under no-editor
too; action and Ajax execute as designed. A read-only token source is 403 and a read-only token
edit renders. A saved index makes `/` a 302 to `/app/index`; with no index
and no editor it is 403, not a blank editor. `token` on `/` is query-only.

## Pages and the editor

| Method | Route | What it does |
| --- | --- | --- |
| GET, POST | `/` | The free-form bookmark editor, a 302 to a saved index, or the instruction and token shapes above. Posting a document with `BOOKMARK: some-id` saves it. Transient `?token=` execution is disabled by default (403) unless `DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS` is enabled. See [Pages](Pages), [Namespacing](Namespacing). |
| GET, POST, HEAD | `/apps` | Redirects (302) to `/app/index`. |
| GET, POST, HEAD | `/app/<id>` | A saved document, a provider page, a raw ajax or URL entry, or a skill index or page (`/app/<skill>`, `/app/<skill>/<page>`, nested sub-skills included); missing single segment blank editor, nested missing 404, missing under no-editor 404. |
| GET, HEAD | `/app/<id>/edit` | The editor workspace for a saved page, or the underlying skill bookmark. Denied with 403 in read-only mode (`d2 serve --no-editor`). |
| POST | `/app/<id>/edit` | Saves a saved page, the instruction taken from the body first and the query only where the body carries none. For a saved page with a valid id, the editor's autosave on this road (`dd_autosave` at `1` in the body, the markers above) is answered with the structured JSON acknowledgement - stored, or an instruction missing - never a page, and only that acknowledgement counts as saved in the browser. Outside that scope none of the answers is that acknowledgement: a skill autosave plain 409 with the editor on, an invalid page id or path 400 where the save fails (a form save refused into the editor standing, typed whole, the autosave plain), and editor-disabled or invalid-instruction answers as above. A skill page does not save: its autosave is refused plain 409 and its edit-mode post, the no-mode default included, 409 into the editor standing with the typed page whole, with the editor on, never acknowledged as stored - beside an instruction an invalid mode is 400 first and an accepted mode there under no-editor is 403, the mode ordering above - while a render-mode post with the editor on renders the typed instruction decorated with no write. Play is not this form submitting itself unconditionally: where the standing text is already acknowledged, or an in-flight autosave is then acknowledged, Play only navigates, a GET carrying `dd_render=1` with no instruction posted; the marked `POST /app/<id>` above, saved before it renders for a saved page, is the unsaved, refused or ordinary submit road. And leaving the editor form entirely schedules an autosave a Play or Save press in that window cancels and takes over, so one edit is not posted twice as a blur save and then a render. The state machine, the acknowledgement's shape and its failure words are in [Pages](Pages). View Source links to `/edit`, not `/source`. Known limit, not a contract: for a saved page, an instruction whose `BOOKMARK` id differs from the address saves that other id, a direct Play there answering 303 to that stored page with `dd_render=1` before any preparation and a Save answering in place; a skill page's id is forced to the address and nothing is written. |
| GET, POST, HEAD | `/app/<id>/source` | The raw bookmark text, saved or skill. Denied in read-only mode. |
| POST | `/app/<id>/action/<action>` | Runs a named action on a saved or provider page. A skill or missing page dies as a 500, a missing action is 404, a runner refusal 403, and no configured runner 501. |
| POST | `/action` | Transient action route. `atoken` is query-only and an encoded command action is always refused. A non-empty token is 403 while transient URLs are disabled; current defect: no `atoken` and an empty token skips that deny and dies as a 500. |
| GET, POST | `/skill/<name>/<tail>` | The older skill compatibility routes. The name is one segment, so nested skills are not addressable here. `/skill/<name>/index` renders the index, as does a slashes-only tail, which reaches the resolver with no parts; a single trailing slash matches no pattern, because the tail must be non-empty, so a custom route or the plain 404 answers it; `bookmarks` lists JSON `{skill, bookmarks}`, 404 for an unknown skill, no dashboards, or no entries; `bookmarks/<id>` and any other tail render a page, a raw-URL bookmark 302ing. Bare `/skill/<name>` matches no pattern and can be claimed by a custom route. See [Skills](Skills). |

Provider pages are the two built-ins, `system-status` and
`project-context`, plus configured providers. They render and their actions
run, but `/edit` opens a blank missing-page editor only where no same-id
skill page stands, `/source` 404s, and read-only edit and source are 403,
because the editable lookup checks saved then skill only; saving that blank
editor shadows the provider.

## Ajax handlers and the machine API

| Method | Route | What it does |
| --- | --- | --- |
| GET, POST | `/ajax` | The compatibility Ajax route driven by parameters. Transient `?token=` forms are disabled by default. |
| GET, POST | `/ajax/<tail>` | One dispatcher branch: the longest matching skill prefix where that skill file exists, otherwise the saved handler. Extension precedence is unconditional only for `.pl` (Perl) and `.py` (Python); `.ps1`, `.cmd`, `.bat`, `.sh` and `.bash` go to the platform resolver, which checks a shebang before the extension (on POSIX a Perl shebang runs under Perl, any other shebang as the file itself; on Windows Perl and `sh`/`bash` shebangs are honoured and any other falls through to the extension runner), and with no shebang take their own runners. Every other name, `.js`, `.go` and `.java` included, reaches the resolver only where a shebang stands and is Perl with none, so a shebang-less `.js` handler is Perl, never node; on Windows an unrecognised shebang on `.js`, `.go` or `.java` does fall through to node, Go or Java, a Windows `sh` or `bash` shebang is honoured only in the `#!/usr/bin/env sh` and `#!/bin/sh` forms, bash likewise, and on POSIX a non-Perl shebang executes the file itself, so it needs the executable bit. Output streams, the status is always 200 once streaming starts, and standard input is closed. `REQUEST_METHOD` is `GET` for a saved handler always, whatever method the request used, because a saved handler is given no skill layers and so no skill environment. For a skill handler only, the skill environment overlay is applied after that default and can override it, for example a skill `.env` `REQUEST_METHOD=POST` where the worker inherited no such value. On the file or skill road a `singleton` request first runs the same proven-identity stop as the stop route below for that name; where a survivor cannot be proven down it warns and the replacement starts over it, rather than refusing to run. An enabled transient token takes precedence over file and saved path, so a token request carrying `singleton` runs the transient code with no stop at all. Default type `text/plain`, subject to the configured skill type below. A plain GET executes the handler, which is why the cross-site checks cover GET. |
| GET, POST | `/ajax/singleton/stop?singleton=NAME` | Stops a singleton worker. The name is query-only, an unknown or empty name is still 204, and control characters die as a 500. A process-title or pattern match is candidacy only, and a recorded singleton worker can be a candidate even where its command line carries no title; only a worker proven this runtime's own - its own marker, a validated record, or bound descent from either, the ajax kind judged where it is known - is signalled, its identity rechecked at the TERM and again before any KILL. A cross-runtime or unproven match is named in a warning and left standing, never killed on the title alone, and an unproven match alone does not falsify the stop. The answer carries the verdict: 204 only on a clean stop, and 500 in plain text, `Singleton worker did not stop`, while a proven survivor stands, one withheld or spared at a recheck included - never a clean 204 over a worker that did not stop. Deliberate trust choice, not an oversight: any caller who passes the normal auth gate, helper, admin or API tier alike, can stop any name, singleton names being page-defined identifiers rather than per-user secrets. |

Machine callers: a registered exact `/ajax`, `/ajax/...` or
`/ajax/singleton/stop` path can be called without a helper login by sending
`X-DD-API-Key: NAME` and `X-DD-API-Secret: RAW-SECRET`; a custom alias is
never registrable, because only `/ajax` paths are checked. The API check runs
only where the tier is not admin and no valid session stands, so loopback
admin and a helper session never see its 403; an empty-body cross-site 403
can answer first. Missing or wrong credentials on a registered route, for a
non-admin caller with no session, return 403 with a JSON forbidden body,
pretty-printed, not a byte-exact string to match on. See [Access](Access).

On `/ajax`, `?file=` names the handler where no token stands (neither is 400
"missing token"), and a token beats a file. `?page=` is runtime page context
only. `type` is case-sensitive: `html`, `text`, `json`, `js`, `xml`, `yml`,
`yaml` and `xslt` map to content types, any string containing a slash is used
verbatim as the mime type, and anything else is `text/plain`. Errors: an
invalid `/app` id is 400 inside dispatch, after cross-site and auth, judged
on the whole tail; a missing Ajax handler 404; an invalid Ajax file 400; a
bad Ajax token 403 while transient URLs are disabled, and where they are
enabled no 400 at all: the decoder returns nothing for a token that fails
to inflate rather than throwing, the caller checks only for a thrown
error, and a 200 stream is built with any error riding in the body, so the
status does not tell you the token was malformed - a current defect, not a
contract; a bad non-empty root or action token is 403 while transient
URLs are disabled, the default, and dies as a 500 only where they are
enabled and the token then fails to load, the empty action token defect
above apart.

## Status, assets and login

| Method | Route | What it does |
| --- | --- | --- |
| GET, POST, HEAD | `/system/status` | JSON `{array: [{prog, alias, status}], hash, status}`, the shape `ws:collectors` snapshots. See [WebSocket](WebSocket). |
| GET, POST, HEAD | `/js/jquery.js`, `/js/jquery-4.0.0.min.js`, `/js/websocket.js` | The bundled jQuery 4.0.0 (the versioned name an alias) and the page bridge. The literal exact path is this branch and wins over a runtime file of the same name; a double-encoded name is not this branch, below. |
| GET, POST, HEAD | `/js/<tail>`, `/css/<tail>`, `/others/<tail>` | One branch. An existing skill asset under the longest skill prefix beats the runtime tree; otherwise runtime public roots, then dashboards public roots, then the home root. Any `..` in the name, `a..b` included, is 400. A double-encoded jQuery or websocket name lands here, not on the exact branch above, which compares the path as it stands; this branch unescapes the tail and the bundled handler is then chosen for it, so the bundled handlers are reachable by both spellings and neither branch is dead. |
| GET, HEAD | `/favicon.ico` | Outside the authorisation and cross-site gates. A `others/favicon.ico` in the runtime, dashboards or home roots overrides the bundled icon; an unreadable override falls back to the bundled one. |
| GET | `/login` | The dispatcher branch, GET only as served, the direct declaration below taking every POST. Authorised, a 302 to `/`. Unauthenticated, the 401 login form, an empty 401 where helper access is disabled, or 403 for a foreign browser context. |
| POST | `/login` | The helper login submission, cross-site checks first. POST validates credentials against the effective account record and fails closed if the governing layer or record cannot be judged; a wrong password remains a generic 401 and never reaches epoch backfill. The account file name is the identity: an inner username cannot mint a session for another helper. A refused backfill write is a named 500 only while that exact account record still stands; if it changed or vanished during derivation, the result is a generic 401 with no session. Otherwise success sets the session cookie and 302s to the sanitised `redirect_to`. The server-built login form target treats its decoded-once path as data: each segment is percent-encoded on the way out, separators literal, so a hash or question mark inside an id is no fragment or query. A submitted `redirect_to` goes straight to the sanitiser, where a raw `?` or `#` begins the query or fragment. The sanitiser judges path, query and fragment apart; encoded authority separators, path controls, and encoded `/login` spellings fall home. Encoded data deeper in the path stays as spelled. Query and fragment bytes outside printable ASCII are percent-encoded so the result is valid header ASCII. Residuals: the HTTPS redirect rebuilds its target its own way, and an external bookmark redirect can still carry a non-ASCII saved target. An incident landing after final judgement cuts the new session on its first request. |
| GET, HEAD | `/logout` | Deletes only the presented session and keeps the account; other sessions stand until expiry, explicit `d2 auth revoke-sessions`, or account rotation, removal or username reuse. It expires the cookie and redirects to `/` for loopback admin or `/login` otherwise. A deletion refusal is a named 500, never a clean redirect beside a live session. Cross-site checks run first: a cross-site or same-site fetch label is refused unless the browser source names this dashboard or a trusted alias on the Host header's effective port where a Host stands (no Host keeps the alias name alone); Origin wins over Referer where both stand. There is no separate Origin check without fetch metadata. The `SameSite=Strict` cookie blocks cross-site attachment in supporting browsers, but a same-site request without `Sec-Fetch-Site` is outside that protection. HEAD also ends the presented session; a current defect is noted above. |
| GET, POST, HEAD | `/marked.min.js` | A shim, not marked: `window.marked` only where none stands, `parse` returning its input, or an empty string for a falsy input. |
| GET, POST, HEAD | `/tiff.min.js` | A shim: `window.Tiff` only where none stands, a function that does nothing. |
| GET, POST, HEAD | `/loading.webp` | 200, `image/webp`, empty body. Not a spinner image. |

A raw-entry bookmark can target a scheme-relative `//host/path`; a
non-HTTP(S) scheme is 400. An external target redirects even with no path,
control characters in the target or appended query being its 400; the
empty-path 400 belongs to the internal forward alone. A local-token exception
forwards inside only where every condition stands on the target itself: HTTP
or scheme-relative (HTTPS never qualifies), target host 127.0.0.1, port
matching `_PORT` in the server environment, and a `token=` in its query.
With `_PORT` unset or empty there is no exception.

## Custom paths: config/routes.json

Custom paths are reached only when no dispatcher pattern matches at all.
That is stricter than fallback after a miss: a missing `/ajax/x`, `/js/x`,
`/skill/x/y` or `/app/x/y`, an exact route, and `POST /action` return their
handler result, 404 included, and never fall through. Reachable shapes are
otherwise unmatched paths, plus `GET /action`, `POST /logout`,
`POST /favicon.ico` and the bare prefixes. A declared custom path under a
matching pattern is silently dead; `/` is unreachable as a custom path.

Two schemas stand, and one file must not mix them. Flat: public paths as
keys, one smart route string or `{to, type}` as the value. Typed:
`{version: 1, app|ajax|js|css|others: {target: {path, aliases, type}}}`,
with aliases. The typed `version` is optional, and must be 1 where it
stands; a flat file ignores `version` outright, 99 included, so a version
number there proves nothing. An invalid file, a mixed file, an unknown typed top-level
key, an unknown field in a flat object entry, a duplicate target in a flat
file, or a duplicate path or alias among the entries kept for one skill
and kind dies rather than being skipped. Duplicate-target rejection
stops at that one flat manifest: where two layers of the same skill
declare the same target for one kind, the first layer in lookup order
wins and the later entry is silently skipped before its paths are
checked, so only the winning definition is available. Runtime layers are
looser still: they have no target deduplication and no path claim at all,
so every runtime layer's entries stay available, a duplicate runtime
path, alias or target never dies, and the first match in precedence order
simply wins. Do not rely on a duplicate there being reported. An extra field inside a typed entry is not checked at
all: it is silently ignored, so a misspelt `tyep` does not fail and simply
leaves the configured type unset. Do not rely on rejection to catch a
typo there. Precedence is runtime before skills, and the two halves order
differently. The runtime list is built home to deepest layer, kind by kind,
and then reversed whole: the deepest layer comes first, but inside one
layer others stands before app and targets stand in reverse sorted order,
so a runtime others entry beats a runtime app entry declaring the same
path. The kind order app, ajax, js, css, others is the skills' order only,
after skill name order; across skills the first match wins.

```json
{
   "/java" : "/app/learn.ai",
   "/v1/status" : { "to" : "/ajax/status", "type" : "json" },
   "/main.css" : "/css/hello/world.css"
}
```

Type rules. A flat skill Ajax entry defaults to `json`; a typed one has no
such default. Flat refuses `type` for app, js and css; typed refuses it for
app only, and a typed js or css type is applied to a served skill asset.
Skill Ajax type is any scalar, mapped as the request `type` above is, not
html, text or raw only. A configured skill type also applies to the direct
smart path, not only the custom alias, so a flat entry makes direct
`/ajax/<skill>/<file>` json by default. A request `type` beats the configured
one for Ajax only; a static asset never reads it. Where a skill Ajax file is
missing under a custom route, the saved fallback keeps the configured type;
where a skill static asset is missing, the runtime fallback drops it and the
kind and extension decide, js and css included. A runtime route is
re-dispatched to its smart path without its configured type, so a runtime
Ajax alias to a saved handler answers `text/plain` unless the request sets
`type`, and a runtime static alias is decided by the smart path's own skill
metadata or its extension.

That re-dispatch escapes the declared kind, and this is as-built behaviour
to know, not a design to build on: a runtime app target ending `/edit` or
`/source`, a POST app target shaped `x/action/y`, an ajax target
`singleton/stop`, and a js target `jquery.js` dispatch as those routes. A
skill custom app route whose target is `bookmarks` returns the JSON bookmark
list where entries stand, and 404 for an unknown skill, no dashboards or
no entries, exactly as the direct bookmarks route does. Full detail in [Namespacing](Namespacing).

Skills may also register routes, settings and hooks through
`lib/Dashboard.pm`, any supported method included. Built-in routes keep
precedence, skill routes stand before the GET and POST catch-all, and a skill
HEAD route is reachable only where no built-in HEAD pattern matches, there
being no HEAD catch-all. The authorisation hook matches a skill route
regardless of precedence, so a skill `GET /favicon.ico` or `POST /login` can
force a 401 or 403 onto the built-in. See [Skills](Skills).

## SSL

With SSL on, the plain-HTTP frontend answers 307 to HTTPS for any method and
path, before routing, auth or cross-site checks. The redirect authority is
allowlisted, falling back to the bound listener. Reading the request head
stops at about 16KB; a longer head is not rejected, the redirect is built
from what was read, so a Host header beyond that point is simply never
seen. Under PSGI with SSL configured on the server object, a
request not read as HTTPS is redirected the same way, and
`X-Forwarded-Proto: https` is trusted for that test, so only a proxy you
control should be able to set it.

## Live streams are not HTTP routes

The WebSocket server is its own listener: `web.websocket_port`, 7531 by
default, bound to the web host. The web port accepts no handshake. One
connection can hold many subscriptions; text, binary and fragmented messages
route identically.

| Subscription | Stream |
| --- | --- |
| `ws:collector:<name>` | That collector's log. The first subscriber only gets up to 50 recent lines; a joiner gets none, only new lines. |
| `ws:cmd:<name>:<dotted.command>?<args>` | A command run once, output streamed; the named form replaces the run when arguments change. Arguments are optional. The identity spells a trailing `?` where one was supplied, but the named lookup treats empty and absent arguments as equal: subscribing with the other spelling joins the standing run under its original identity, output included, and starts no second named run while that run stands; a subscription landing in a record's terminating window displaces the dying record and starts a fresh producer under the identity instead of joining it. Only the short `@` form keeps the two as separate runs. |
| `ws:cmd@<dotted.command>?<args>` | The short form; different arguments run side by side, except `d2.ws.status`, which collapses. |
| `ws:collectors` | A snapshot in the `/system/status` shape, checked once a second: a changed row is pushed, a changed collector set pushes a full snapshot. |
| `ws:cmd@d2.ws.status` | The stream server's own status: a snapshot at once, then every 2 seconds, the first tick able to land almost immediately after the initial snapshot. Every cmd spelling, named or with arguments, collapses to this one producer; an attach to it is refused, no standing run. |
| `send <identity> <payload>` | One line to a running command you hold: the payload may be empty, a newline is always appended, the queue is 64 KiB, and a subscription this connection does not hold, a stream that takes no input, an ended command and a full queue are each refused by name. |
| `ws:attach:<name>:<dotted.command>` | Join the standing run, claiming no arguments; it never starts or replaces one. An empty name parses but can never match a colon run, so it is always refused, no standing run. |
| `unsubscribe <identity>` | Leave one stream, silent where held; an identity this connection does not hold is refused by name. |

The handshake accepts any path, answers 101, 400 for a missing key or
upgrade, and 403 for an untrusted Host that stands or a foreign browser
source. Its alias checks are name-only, unlike the web layer's port rule
in [Access](Access): no effective-port comparison is made, so a trusted
local name on another port passes here, and an absent or empty Host
passes the Host check.
Origin wins over Referer where both stand, so a foreign Referer beside a
same-site Origin refuses nothing; Referer is read only where no Origin
stands. The cookie is captured at the handshake. It is checked at
every gated subscription from a non-exempt peer, which binds the
connection to that login; a session-bound connection is then rechecked
about once a second by the sweep and again synchronously before every
send, so input after a revocation never reaches the command and the
connection ends when the login no longer stands. Unsubscribe alone is
never rechecked: leaving creates nothing and stays possible on an
expired session, though the sweep may close a session-bound connection
first. A loopback-exempt connection, and one no subscription has
admitted yet, is never swept. Every kind is session-gated for a
non-loopback peer on every bind, collector and all-collectors on a
specific LAN address included, and a loopback peer needs no session:
the peer decides, never the bind host - 127.0.0.0/8, `::1`, and an
IPv4-mapped address as the IPv4 address it is, an address that could
not be obtained not loopback. Frames, refusals
and the idle rule are in [WebSocket](WebSocket). Load `/js/websocket.js`
rather than hand-rolling a socket; its `send` boolean says only that the
socket was open locally, and is true even where the server then refuses.

## Running it under PSGI

`app.psgi` is not `d2 serve`, and its table is not the same. It builds no
collector runner, doctor, housekeeper, runtime manager, collector loops or
WebSocket companion. It also builds the web app without the config service
and the server without paths, SSL or subject alternative names, and with
no worker count given, so the server object takes its own default of one
worker - a value `psgi_app` never binds a listener with, the listener and
its workers being the PSGI server's own:
the machine API is dead, no-editor, no-indicators and SAN aliases are
ignored, status does not sync collectors, skill `lib/Dashboard.pm` routes
are never loaded, there is no SSL redirect, and the workspace roots are the
hardcoded `projects`, `src` and `work` under the home directory. Treat it as
a bootstrap and debugging entrypoint, not the served product.

```sh
plackup -s Starman --host 127.0.0.1 --port 7890 app.psgi
```

`app.psgi` reads `DEVELOPER_DASHBOARD_WEB_HOST` and
`DEVELOPER_DASHBOARD_WEB_PORT` into the server object, but `psgi_app` binds
nothing, so those variables do not choose the listener. See also
[Embedding](Embedding) and [API Reference](API-Reference).
