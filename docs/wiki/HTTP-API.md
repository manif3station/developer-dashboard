<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
# HTTP and API Routes

The web service binds `127.0.0.1:7890` by default; a wider bind happens only
when a host is explicitly configured. Trust is decided from the request
origin and Host header, not the listen address - see [Access](Access) for
the local admin, helper and machine API tiers, and the cross-site checks
that run before all of them. This page is the route map; the guides linked
from each row carry the behaviour in full.

## Pages and the editor

| Method | Route | What it does |
| --- | --- | --- |
| GET, POST | `/` | The free-form bookmark editor with no bookmark path. Posting a document with `BOOKMARK: some-id` saves it so `/app/some-id` resolves at once. Transient `?token=` execution is disabled by default (403) unless `DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS` is enabled. See [Pages](Pages), [Namespacing](Namespacing). |
| GET | `/apps` | Redirects (302) to `/app/index`. |
| GET | `/app/<id>` | Renders a saved bookmark document, a saved ajax/url bookmark file, or an installed skill index page when the smart route resolves to a skill (`/app/<skill>`, `/app/<skill>/<page>`, nested sub-skills included). A saved bookmark whose raw content is an HTTP(S) URL returns a 302 to that URL with the current query string appended; a local route is forwarded inside the dashboard. |
| GET | `/app/<id>/edit` | The editor workspace for a saved page, or the underlying skill bookmark on `/app/<skill>/edit` and nested forms. Denied with 403 in read-only mode (`d2 serve --no-editor`). |
| POST | `/app/<id>/edit` | Saves the page from the browser editor. Play submits the same form in render mode against `/app/<id>`, so editing never falls back to transient token URLs. |
| GET | `/app/<id>/source` | The raw bookmark text. `/app/<skill>/source` returns the raw skill bookmark. Denied in read-only mode. |
| POST | `/app/<id>/action/<action>` | Runs a named action on a saved page. Saved-file action routes keep working under the default transient-token deny policy. |
| POST | `/action` | Transient action route (`?atoken=`). Disabled by default, 403 unless transient URLs are enabled. |
| GET | `/skill/<repo-name>/bookmarks` and `/skill/<repo-name>/bookmarks/<id>` | The older skill compatibility routes: list top-level skill bookmarks, and render one directly (nested files included when the path is known). Render surfaces, not edit surfaces. The dispatcher accepts `/skill/<name>/<route>` generally and hands the tail to the skill dispatcher. See [Skills](Skills). |

## Ajax handlers and the machine API

| Method | Route | What it does |
| --- | --- | --- |
| GET, POST | `/ajax` | The compatibility Ajax route driven by query and body parameters. Transient `?token=` forms are disabled by default. |
| GET, POST | `/ajax/<file>` | A saved Ajax handler, for example `/ajax/name.json?type=text` from `Ajax( file => 'name.json', ... )` in a saved page. Handlers run as a real process, Perl by default unless the file starts with a shebang, streaming stdout and stderr as they happen. Default content type is `text/plain` without an explicit `type`. Note a plain GET here executes the saved handler, which is why the cross-site checks cover GET - see [Access](Access). |
| GET, POST | `/ajax/<skill>/<file>` | A skill-local handler under the longest matching skill prefix, nested sub-skills included; falls back to the normal saved Ajax path when the skill file does not exist. |
| GET, POST | `/ajax/singleton/stop?singleton=NAME` | Stops a singleton Ajax worker (`singleton => 'NAME'` in the `Ajax` helper). Closing a browser tab sends this as a `pagehide` cleanup request; `d2 stop` and `d2 restart` also stop singleton workers. |

Machine callers: a registered exact `/ajax/...` path (see `d2 api` in
[Access](Access), and `config/api.json` in [Namespacing](Namespacing)) can
be called without a helper login by sending `X-DD-API-Key: NAME` and
`X-DD-API-Secret: RAW-SECRET`. The raw secret is hashed with SHA-256 and
compared with the stored digest. A standing helper session is judged
first and the key headers are then not read; a refused session falls
through to this check. Missing or wrong credentials for a
registered route return 403 with the JSON body `{"status":"forbidden"}`.
Helper-session auth still works on the same routes, judged against the account as it stands now: a session cut by rotation, removal, `d2 auth revoke-sessions` or expiry, or whose record, account or layer storage cannot judge, is no session here and no deeper copy is served in its place, and the request falls through to the API key check unchanged - see [Access](Access).

## Status, assets and login

| Method | Route | What it does |
| --- | --- | --- |
| GET | `/system/status` | JSON status payload behind the page top chrome: collector and indicator status keyed by name, the same shape the `ws:collectors` stream snapshots. The page indicators now run on that stream rather than polling this endpoint. See [WebSocket](WebSocket). |
| GET | `/js/jquery.js`, `/js/jquery-4.0.0.min.js` | The bundled jQuery 4.0.0; the versioned name is a compatibility alias for the same payload. |
| GET | `/js/websocket.js` | The page bridge library pages load instead of hand-rolling sockets. See [WebSocket](WebSocket). |
| GET | `/js/<...>`, `/css/<...>`, `/others/<...>` | Public assets: the effective runtime public tree first, then the saved bookmark root; skill trees at `/js/<skill>/...` and friends, with fallback to the nested saved-bookmark asset path. |
| GET | `/favicon.ico` | Served outside the authorisation gate on every trust tier, from the bundled icon; `dashboard/public/others/favicon.ico` in any runtime layer overrides it. |
| POST | `/login` | The helper login submission, strict: an unjudgeable layer or governing record fails closed, never a fall-through to a deeper old password, a legacy account whose epoch write fails is a named 500, and any login whose governing record changed, vanished or can no longer be judged during the derivation - a modern record taking no login write included, judged whole, apart from the username written inside it - the name the record was read from is its identity, so a hand-edited inner name mints no session for another helper and none born dead - against the effective record at the end - is refused, never a redirect carrying a session bound to the old epoch; an incident landing after that final judgement cuts the new session on its first request. An authorised request to `/login` is redirected to the dashboard home route instead. |
| GET | `/logout` | The Logout link the chrome shows a helper session. It deletes only the one session presented and keeps the account - the user's other sessions stand until expiry, `d2 auth revoke-sessions` or the account moving (rotation, removal or username reuse), see [Access](Access) - expires the cookie, and redirects (302) to `/` for the loopback-admin tier or `/login` for a challenged tier. A deletion storage refuses is a named 500 failure, never the clean redirect beside a live session. The cross-site checks run first: a GET is refused where `Sec-Fetch-Site` says `cross-site` or `same-site`, unless the `Origin` or `Referer` names this dashboard or a trusted local alias. There is no separate `Origin` check on a GET carrying no fetch metadata. The `SameSite=Strict` session cookie blocks cross-site cookie attachment in browsers that support it, but a same-site request from a browser that omits `Sec-Fetch-Site` stands outside that protection, so this is not an unqualified guarantee that no foreign-origin request can log a helper out. |
| GET | `/marked.min.js` | A compatibility shim, not the marked library: it defines `window.marked` only where none stands, with a `parse` that returns its input unchanged. A page that needs real Markdown rendering must load a real library itself. |
| GET | `/tiff.min.js` | A compatibility shim, not a TIFF decoder: it defines `window.Tiff` only where none stands, as a function that does nothing. |
| GET | `/loading.webp` | A placeholder that answers 200 with content type `image/webp` and an empty body. It is not a spinner image; a page that wants one ships its own asset. |

Anything unmatched returns the normal plain-text 404, after the custom
paths below have been tried.

## Custom paths: config/routes.json

The runtime config tree and installed skills can ship `config/routes.json`:
a JSON object whose keys are public custom paths and whose values are either
one smart local route string or an object with `to` plus an optional `type`.

```json
{
   "/java" : "/app/learn.ai",
   "/v1/status" : { "to" : "/ajax/status", "type" : "json" },
   "/main.css" : "/css/hello/world.css"
}
```

Custom paths are fallback-only: the smart longest-prefix `/app`, `/ajax`,
`/js`, `/css` and `/others` routes are checked first, a declared custom path
only after the normal route misses, and a total miss is the normal 404.
Ajax custom routes default to `json`; `type` may be `html`, `text`, or a raw
mime type. Full detail in [Namespacing](Namespacing).

Skills may also register routes, settings and request hooks of their own
through `lib/Dashboard.pm` on the shared Dancer2 app - see [Skills](Skills)
and [Formats](Formats).

## Live streams are not HTTP routes

The WebSocket stream server is its own listener, separate from the web
pages: port `web.websocket_port` in `config.json`, 7531 by default, bound
to the web host setting. That companion port is the stream endpoint, and
the only one: the web port, 7890 by default, serves pages and HTTP routes
and accepts no WebSocket handshake, so a stream client pointed at the web
port cannot connect. After the handshake a page sends one text frame
naming what it wants:

| Subscription | Stream |
| --- | --- |
| `ws:collector:<name>` | That collector's log, recent lines then new lines as written. No arguments. |
| `ws:cmd:<name>:<dotted.command>?<args>` | A command run once, output streamed; the named form replaces the run when arguments change. |
| `ws:cmd@<dotted.command>?<args>` | The short form; identity is command plus arguments, different arguments run side by side. |
| `ws:collectors` | Every collector's status: a snapshot in the `/system/status` shape, then a push when a row changes. |
| `ws:cmd@d2.ws.status` | The stream server's own status, a snapshot then a fresh one every 2 seconds. |
| `send <identity> <payload>` | Input bytes to a running command you hold. Command subscriptions only. |
| `ws:attach:<name>:<dotted.command>` | Join the run already standing under that name and command, claiming no arguments. It never starts or replaces a run; an attach carrying arguments, or finding no standing run, is refused by name. This is the spelling the page bridge resumes a named command with. |
| `unsubscribe <identity>` | Leave one stream; accepted in silence. |

Gating, frames, refusals and the idle rule are in [WebSocket](WebSocket).
Load `/js/websocket.js` rather than hand-rolling a socket.

## Running it under PSGI

`app.psgi` in the repository wires the web-facing services for a PSGI
host. It is not `d2 serve`: it builds no collector runner, doctor,
housekeeper or runtime manager, and starts no collector loops or
WebSocket companion.

```sh
plackup -s Starman --host 127.0.0.1 --port 7890 app.psgi
plackup -s Starman --host 127.0.0.1 --port 7891 app.psgi
```

The listening host and port are the PSGI host tool's, given above.
`app.psgi` reads `DEVELOPER_DASHBOARD_WEB_HOST` and
`DEVELOPER_DASHBOARD_WEB_PORT` into the server object, but `psgi_app`
binds nothing, so those variables do not choose the listener. Route
behaviour belongs
to the web app either way, so the table above is the same. See also
[Embedding](Embedding) and [API Reference](API-Reference).
