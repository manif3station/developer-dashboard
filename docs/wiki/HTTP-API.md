<!-- verified-at: 413db3b919bfe2d4adf488d94d43397033caefbd -->
# HTTP and API Routes

The web service binds `127.0.0.1:7890` by default; a wider bind happens only
when a host is explicitly configured. Trust is decided from the request
origin and Host header, not the listen address - see [Access](Access) for
the local admin, helper and machine API tiers, and the cross-site checks
that run before all of them. This page is the route map; the guides linked
from each row carry the behaviour in full.

## Methods, in full

The shipped stack serves 66 HTTP method and path patterns, listed one by
one in `docs/coverage/routes-features.md` in the repository, plus four
other surfaces (skill `lib/Dashboard.pm` routes, the SSL plain-HTTP
redirect, the unauthenticated any-path 401, and the catch-all 404). Do not
read a GET row below as GET-only unless it says so: a POST that misses a
GET-only Dancer route falls into the catch-all and the largely
method-agnostic dispatcher serves it. `POST /apps`, `POST /system/status`,
the bundled assets, `POST /js|css|others/<asset>` (saved and skill),
`POST /app/<id>/source`, `POST /app/<id>` and all three
`/skill/<name>/...` shapes are live, cross-site checks first. The genuine
exceptions: `POST /logout` and `POST /favicon.ico` reach only a custom
route or the 404 in the served product; `GET /app/<id>/action/<a>` is
swallowed as the page id `<id>/action/<a>` (blank editor or 404), and
`GET /action` is 404. No 405 exists anywhere; PUT and DELETE have no
registered routes, and whether Dancer2 synthesises HEAD for a GET route is
not claimed here.

`POST /app/<id>` is neither Play nor a save: it renders the stored page,
merges body parameters into runtime state, and ignores an `instruction`
field, so posting an edited instruction there silently returns the old
page. On the generic routes body parameters are parsed only for
POST. The one exception is a skill Ajax route -
`/ajax/<skill>/<file>`, or a custom route resolving to one - whose
handler parses the request body whatever the method, so a GET body
of `colour=blue` reaches that handler as a parameter where the
generic `/ajax/<file>` route would drop it. Either way the body is
always read as urlencoded `key=value` pairs, with no Content-Type
check at all:
`colour=blue` sent as `text/plain` still becomes a parameter, and a
JSON body is never decoded as JSON - its text is split on `&` and `=`
like any other body, so it can land as a stray parameter name rather
than being cleanly ignored. Named parameters are `instruction`, `mode`, `token`, `atoken`,
`id`, `file`, `page`, `type`, `singleton`, `username`, `password` and
`redirect_to`, beside arbitrary parameters passed to pages, CODE, Ajax and
actions. `instruction` in the query string on `GET /` renders but does not
save (saving is body-only); `mode=source` stands on `/` and on
`POST /app/<id>/edit`, and any unrecognised mode falls through to edit.

## Pages and the editor

| Method | Route | What it does |
| --- | --- | --- |
| GET, POST | `/` | The free-form bookmark editor with no bookmark path. Posting a document with `BOOKMARK: some-id` saves it so `/app/some-id` resolves at once. Transient `?token=` execution is disabled by default (403) unless `DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS` is enabled. See [Pages](Pages), [Namespacing](Namespacing). |
| GET, POST | `/apps` | Redirects (302) to `/app/index`. |
| GET, POST | `/app/<id>` | Renders a saved bookmark document, a saved ajax/url bookmark file, or an installed skill index page when the smart route resolves to a skill (`/app/<skill>`, `/app/<skill>/<page>`, nested sub-skills included). A saved bookmark whose raw content is an HTTP(S) URL returns a 302 to that URL with the current query string appended; a local route is forwarded inside the dashboard. |
| GET | `/app/<id>/edit` | The editor workspace for a saved page, or the underlying skill bookmark on `/app/<skill>/edit` and nested forms. Denied with 403 in read-only mode (`d2 serve --no-editor`). |
| POST | `/app/<id>/edit` | Saves a saved page from the browser editor. A skill page does not save: the instruction is decorated and re-rendered with no write, so edits there are lost. Play sets `mode=render` and submits this same form, whose action is `/app/<id>/edit` - Play therefore saves a saved page before rendering and is not a no-save preview. Leaving the form entirely (`focusout`) also submits it in edit mode, saving a named saved page without Save being pressed. View Source links here, to `/edit`, not to `/source`; `/source` is reached by typing it. |
| GET, POST | `/app/<id>/source` | The raw bookmark text. `/app/<skill>/source` returns the raw skill bookmark. Denied in read-only mode. |
| POST | `/app/<id>/action/<action>` | Runs a named action on a saved page. Saved-file action routes keep working under the default transient-token deny policy. |
| POST | `/action` | Transient action route (`?atoken=`). Disabled by default, 403 unless transient URLs are enabled. |
| GET, POST | `/skill/<repo-name>/bookmarks` and `/skill/<repo-name>/bookmarks/<id>` | The older skill compatibility routes: list top-level skill bookmarks, and render one directly (nested files included when the path is known). Render surfaces, not edit surfaces. The bookmarks list returns JSON `{skill, bookmarks}`, and 404 where the skill has dashboards but no entries. Any other tail in `/skill/<name>/<route>` is a page id; the regex needs a tail, so `/skill/<name>` alone is 404 or a custom route. See [Skills](Skills). |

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
compared with the stored digest. Missing or wrong credentials for a
registered route return 403 with the JSON body `{"status":"forbidden"}`.
Helper-session auth still works on the same routes.

## Status, assets and login

| Method | Route | What it does |
| --- | --- | --- |
| GET, POST | `/system/status` | JSON status payload behind the page top chrome, shaped `{array: [{prog, alias, status}], hash, status}`, the same shape the `ws:collectors` stream snapshots. The page indicators now run on that stream rather than polling this endpoint. See [WebSocket](WebSocket). |
| GET, POST | `/js/jquery.js`, `/js/jquery-4.0.0.min.js` | The bundled jQuery 4.0.0; the versioned name is a compatibility alias for the same payload. |
| GET, POST | `/js/websocket.js` | The page bridge library pages load instead of hand-rolling sockets. See [WebSocket](WebSocket). |
| GET, POST | `/js/<...>`, `/css/<...>`, `/others/<...>` | Public assets: the effective runtime public tree first, then the saved bookmark root; skill trees at `/js/<skill>/...` and friends, with fallback to the nested saved-bookmark asset path. |
| GET | `/favicon.ico` | Served outside the authorisation gate on every trust tier, from the bundled icon; `dashboard/public/others/favicon.ico` in any runtime layer overrides it. |
| GET | `/login` | Unauthenticated, the 401 login form (fields `username`, `password`, `redirect_to`); authorised, a 302 to `/`. |
| POST | `/login` | The helper login submission, `redirect_to` included, cross-site checks first. The authorised home redirect is GET only: POST validates the submitted credentials whatever session already stands, so bad or empty credentials answer 401 (the login form, or an empty 401 where helper access is disabled) and a successful login sets the session cookie and 302s to the sanitised `redirect_to`, `/` where it is absent or unsafe. |
| GET | `/logout` | The Logout link the chrome shows a helper session. It asks storage to delete that one session and, for a helper account, the account record named by it - no other session is revoked, see [Access](Access) - expires the cookie, and redirects (302) to `/` for the loopback-admin tier or `/login` for a challenged tier. The deletion results are not checked: the cookie is expired and the same redirect returned even where storage refused a removal, so the redirect does not confirm that both records are gone. The cross-site checks run first: a GET is refused where `Sec-Fetch-Site` says `cross-site` or `same-site`, unless the `Origin` or `Referer` names this dashboard or a trusted local alias. There is no separate `Origin` check on a GET carrying no fetch metadata. The `SameSite=Strict` session cookie blocks cross-site cookie attachment in browsers that support it, but a same-site request from a browser that omits `Sec-Fetch-Site` stands outside that protection, so this is not an unqualified guarantee that no foreign-origin request can log a helper out. |
| GET, POST | `/marked.min.js` | A compatibility shim, not the marked library: it defines `window.marked` only where none stands, with a `parse` that returns its input unchanged. A page that needs real Markdown rendering must load a real library itself. |
| GET, POST | `/tiff.min.js` | A compatibility shim, not a TIFF decoder: it defines `window.Tiff` only where none stands, as a function that does nothing. |
| GET, POST | `/loading.webp` | A placeholder that answers 200 with content type `image/webp` and an empty body. It is not a spinner image; a page that wants one ships its own asset. |

Anything unmatched returns the normal plain-text 404, after the custom
paths below have been tried. The bundled jQuery and `websocket.js` win over
a runtime file of the exact same name; the favicon is the overridable
exception. Static serving applies a content-type map and path containment.

Traps and errors worth naming. The provider pages `/app/system-status` and
`/app/project-context` render and their actions run, but `/edit` opens a
blank missing-page editor and `/source` 404s, because the editable lookup
checks saved then skill only; saving that blank editor shadows the
built-in. A raw-entry bookmark can target a scheme-relative
`//host/path`; a non-HTTP(S) scheme is 400. An external HTTP(S) or
scheme-relative target redirects even with no path - `http://example.com`
is a 302 - control characters in that target or the appended query
being its 400; the empty-path 400 belongs to the internal forward
alone. A local-token exception forwards inside instead of
redirecting, empty-path rule included, only where every condition
stands on the target itself: the target is HTTP, or scheme-relative
(read as HTTP for this test, so HTTPS never qualifies); its host -
the target host, not the request source - is 127.0.0.1; its port
matches `_PORT` in the server environment; and its query carries a
`token=` parameter. With `_PORT` unset or empty there is no
exception at all, and even a 127.0.0.1 target on the serving port
redirects like any other external target. An
invalid page id is 400 before dispatch; a missing Ajax handler is 404, a
missing token 400, and a bad token 400 with the decoder error as the body.

On `/ajax`, `?file=` names the handler where no token stands (no token
and no file is 400 "missing token"), and a token beats a file.
`?page=` selects nothing: it is runtime page context only, the page id
the handler runs under, and `?page=` on its own is still that 400.
`type` accepts `html`, `text`, `json`, `js`, `xml`, `yml`, `yaml`, `xslt`
and a raw mime type.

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
That `type` takes effect only on a skill-owned route. A skill-owned Ajax
route declared this way defaults to `json` when no explicit `type` stands;
`type` may be `html`, `text`, or a raw mime type, and a request that carries
its own `type` parameter does not get the configured one. That
request-level override is Ajax only: a static asset never reads a request
`type`. This flat schema refuses `type` for app, js and css targets, so
beside Ajax only an `/others/` target may declare one, and a served skill
`others` asset uses that configured type even where the request carries
`?type=...` - an asset configured `text/html` stays `text/html` under
`?type=text` - or the kind and extension type where none stands. That configured type
belongs to a served skill asset only: where the skill asset is missing
and a runtime asset of the same name answers instead, the configured
type is dropped and the response type is inferred from the runtime
asset's kind and extension - a `report.txt` configured `json` in the
skill answers `text/plain` from the fallback. A runtime-level route is instead re-dispatched to its smart path, `/ajax/<file>` and so on,
without the configured type at all: the `type` in a runtime `routes.json`,
explicit or the `json` filled in for an Ajax entry, is dropped. So a runtime
Ajax alias to a normal saved handler answers `text/plain; charset=utf-8`
when the request carries no `type`, and only a `type` on the request can
change that - put `?type=json` on the request, not only in the file, where
JSON is wanted. The smart path still resolves as
itself, so a target that lands on a skill-local handler is served as that
skill route, under the skill's own metadata and never the runtime type. A
runtime static alias is no exception to the static rule either: its dropped
configured type cannot be replaced from the request, so the smart path's own
skill metadata, where it lands on a skill asset, or its kind and extension
decides. Full detail in [Namespacing](Namespacing).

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

Gating, frames, refusals and the idle rule are in [WebSocket](WebSocket),
including the wire layer: binary frames routed as text, ping answered with
pong, pong ignored, fragmentation, reserved opcodes closing the
connection, and the frame cap. The handshake accepts any path on the
WebSocket port; the cookie gate applies per subscription, not per
handshake.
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
