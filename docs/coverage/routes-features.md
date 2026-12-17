# Coverage units: routes and features

Verified at master 413db3b919bfe2d4adf488d94d43397033caefbd (issue 555
AC2, hostile enumeration adjudicated against code). This is the published
unit list. There is no single summed feature denominator: summing routes,
shells, manifests and buckets into one number (the old 234) is withdrawn.
Each class below carries its own denominator. CLI, config keys, env vars,
Perl API and errors are other AC2 classes and are not double-claimed here.

## Counting rules

- HTTP unit: one method plus path pattern reachable in the shipped stack
  (explicit Dancer routes, then the catch-all, then App dispatch). Saved
  and skill resolution of one regex count separately where behaviour, roots
  and failure differ. Arbitrary ids, files and skills are one pattern.
  HEAD, PUT and DELETE are not counted: no registration exists, no 405
  exists, and Dancer2 HEAD synthesis for GET was not verified live and is
  not claimed.
- WebSocket unit: inbound grammar form, built-in producer, outbound frame
  shape, bridge method; frame opcodes listed as their own class.
- Page or view: a distinct browser surface or state a user can land on.
- A unit is covered only where the named page states it, limits included.
  Dead, unsupported and helper-only code is excluded by name below, never
  silently dropped and never counted as covered.

## HTTP: 66 method and pattern units

| # | Method | Pattern | Documented | Note |
| --- | --- | --- | --- | --- |
| 1 | GET | `/` | HTTP-API |  |
| 2 | POST | `/` | HTTP-API |  |
| 3 | GET | `/apps` | HTTP-API |  |
| 4 | POST | `/apps` | HTTP-API |  |
| 5 | GET | `/ajax` | HTTP-API |  |
| 6 | POST | `/ajax` | HTTP-API |  |
| 7 | GET | `/ajax/singleton/stop` | HTTP-API |  |
| 8 | POST | `/ajax/singleton/stop` | HTTP-API |  |
| 9 | GET | `/ajax/<saved-file>` | HTTP-API |  |
| 10 | POST | `/ajax/<saved-file>` | HTTP-API |  |
| 11 | GET | `/ajax/<skill>/<file>` | HTTP-API |  |
| 12 | POST | `/ajax/<skill>/<file>` | HTTP-API |  |
| 13 | GET | `/system/status` | HTTP-API | {array:[{prog,alias,status}],hash,status} |
| 14 | POST | `/system/status` | HTTP-API | {array:[{prog,alias,status}],hash,status} |
| 15 | GET | `/js/jquery.js` | HTTP-API |  |
| 16 | POST | `/js/jquery.js` | HTTP-API |  |
| 17 | GET | `/js/jquery-4.0.0.min.js` | HTTP-API |  |
| 18 | POST | `/js/jquery-4.0.0.min.js` | HTTP-API |  |
| 19 | GET | `/js/websocket.js` | HTTP-API |  |
| 20 | POST | `/js/websocket.js` | HTTP-API |  |
| 21 | GET | `/marked.min.js` | HTTP-API |  |
| 22 | POST | `/marked.min.js` | HTTP-API |  |
| 23 | GET | `/tiff.min.js` | HTTP-API |  |
| 24 | POST | `/tiff.min.js` | HTTP-API |  |
| 25 | GET | `/loading.webp` | HTTP-API |  |
| 26 | POST | `/loading.webp` | HTTP-API |  |
| 27 | GET | `/js/<asset>` | HTTP-API |  |
| 28 | POST | `/js/<asset>` | HTTP-API |  |
| 29 | GET | `/css/<asset>` | HTTP-API |  |
| 30 | POST | `/css/<asset>` | HTTP-API |  |
| 31 | GET | `/others/<asset>` | HTTP-API |  |
| 32 | POST | `/others/<asset>` | HTTP-API |  |
| 33 | GET | `/js/<skill>/<asset>` | HTTP-API |  |
| 34 | POST | `/js/<skill>/<asset>` | HTTP-API |  |
| 35 | GET | `/css/<skill>/<asset>` | HTTP-API |  |
| 36 | POST | `/css/<skill>/<asset>` | HTTP-API |  |
| 37 | GET | `/others/<skill>/<asset>` | HTTP-API |  |
| 38 | POST | `/others/<skill>/<asset>` | HTTP-API |  |
| 39 | GET | `/app/<id>/source` | HTTP-API |  |
| 40 | POST | `/app/<id>/source` | HTTP-API |  |
| 41 | GET | `/app/<id>` | HTTP-API | POST renders stored page, ignores instruction, not a save |
| 42 | POST | `/app/<id>` | HTTP-API | POST renders stored page, ignores instruction, not a save |
| 43 | GET | `/skill/<name>/bookmarks` | HTTP-API |  |
| 44 | POST | `/skill/<name>/bookmarks` | HTTP-API |  |
| 45 | GET | `/skill/<name>/bookmarks/<id>` | HTTP-API |  |
| 46 | POST | `/skill/<name>/bookmarks/<id>` | HTTP-API |  |
| 47 | GET | `/skill/<name>/<route>` | HTTP-API | any tail is a page id; no tail is 404/custom |
| 48 | POST | `/skill/<name>/<route>` | HTTP-API | any tail is a page id; no tail is 404/custom |
| 49 | POST | `/login` | HTTP-API | GET 401 form or 302; POST submission |
| 50 | GET | `/login` | HTTP-API | GET 401 form or 302; POST submission |
| 51 | GET | `/logout` | HTTP-API | POST is custom-route or 404 in served product |
| 52 | GET | `/favicon.ico` | HTTP-API | POST is custom-route or 404 in served product |
| 53 | GET | `/app/<id>/edit` | HTTP-API | skill edit writes nothing; Play and focusout save a saved page |
| 54 | POST | `/app/<id>/edit` | HTTP-API | skill edit writes nothing; Play and focusout save a saved page |
| 55 | POST | `/app/<id>/action/<action>` | HTTP-API |  |
| 56 | POST | `/action` | HTTP-API |  |
| 57 | GET | `custom routes.json -> app` | HTTP-API |  |
| 58 | POST | `custom routes.json -> app` | HTTP-API |  |
| 59 | GET | `custom routes.json -> ajax` | HTTP-API | skill type defaults json; runtime type dropped, text/plain unless the request sets type |
| 60 | POST | `custom routes.json -> ajax` | HTTP-API | skill type defaults json; runtime type dropped, text/plain unless the request sets type |
| 61 | GET | `custom routes.json -> js` | HTTP-API |  |
| 62 | POST | `custom routes.json -> js` | HTTP-API |  |
| 63 | GET | `custom routes.json -> css` | HTTP-API |  |
| 64 | POST | `custom routes.json -> css` | HTTP-API |  |
| 65 | GET | `custom routes.json -> others` | HTTP-API | request type ignored; configured skill type only for a served skill asset, else extension; a missing skill asset falling back to a runtime asset drops the configured type and infers it from the extension; runtime type dropped |
| 66 | POST | `custom routes.json -> others` | HTTP-API | request type ignored; configured skill type only for a served skill asset, else extension; a missing skill asset falling back to a runtime asset drops the configured type and infers it from the extension; runtime type dropped |

Other HTTP surfaces (4, not in the 66): skill `lib/Dashboard.pm` arbitrary
Dancer routes and hooks inserted before the catch-all; SSL plain-HTTP
redirect on any path; unauthenticated any-path 401 login form or empty 401;
catch-all plain 404.

Parameters (12 named plus arbitrary): `instruction`, `mode`, `token`,
`atoken`, `id`, `file`, `page`, `type`, `singleton`, `username`,
`password`, `redirect_to`; arbitrary parameters pass to pages, CODE, Ajax
and actions, plus routes.json `type` (effective on skill-owned routes
only; a runtime route is re-dispatched without it; a request `type`
overrides Ajax only and is never read for a js, css or others asset). Body parameters are POST only on the generic routes; a skill Ajax route parses the body whatever
the method, GET included. Both read it as urlencoded pairs whatever
the Content-Type says, with no check
on it; a JSON body is never decoded as JSON, only split on `&`
and `=` like any other. Ajax `type`: html, text, json, js,
xml, yml, yaml, xslt, raw mime. All in HTTP-API.

Method traps, all in HTTP-API: POST live on formerly GET-documented routes;
`POST /app/<id>` not Play or a save; no 405; `GET /app/<id>/action/<a>`
swallowed as a page id; `GET /action` 404; provider edit/source trap and
shadowing; raw-entry scheme-relative, 400 cases and local-token exception;
invalid id 400, missing ajax 404, missing or bad token 400; bundled jQuery
and websocket.js beat a same-named runtime file, favicon overridable;
direct `handle()` callers (tests, embedding) see method-agnostic `/logout`
and `/favicon.ico` where the served product does not - two route tables,
named here rather than merged.

## WebSocket

Inbound (8): `ws:collectors`, `ws:collector:<name>`,
`ws:attach:<name>:<command>`, `ws:cmd@<command>?<args>`,
`ws:cmd:<name>:<command>?<args>`, `send <identity> <payload>`,
`unsubscribe <identity>`, built-in `ws:cmd@d2.ws.status`.

Outbound (6): `kind=output`; `kind=closing`; `kind=refusal` with
`refusal_kind=subscription`; `kind=refusal` with `refusal_kind=send`;
`ws:liveness` envelope with no kind and `{seq}`; bare non-JSON
`Protocol error: ...` text.

Frame layer (8): text; binary routed exactly as text; fragmentation and
continuation; ping answered with pong; pong ignored; close answered
best-effort with an empty close frame, its status and reason not
echoed - one flush attempt, then the socket drops, so a blocked or
partial write can leave that answer unsent;
reserved opcodes close the connection; frame cap.

Bridge D2WS (9): `connect`, `subscribe`, `unsubscribe`, `resubscribe`,
`send` (boolean), `runCommand` (outcome kinds invalid, cancelled,
connection, refused, error, timeout; AbortSignal honoured), `onstate`,
`unsubscribeAll`, `close`.

Edges documented in the WebSocket guide: status identity collapse with
arguments discarded, empty attach name, colons in a collector name,
`ws:collectors<anything>` refused, any-path handshake, cookie gate per
subscription, loopback exemption, wide-bind collector gating.

## Pages, views, dialogs, keyboard

Views and states (18): blank root editor with chrome; named Editor
Workspace without root chrome; missing-page editor; rendered saved page;
rendered skill page; system-status; project-context; configured provider
page; nav fragments above pages; login form; login form with
invalid-credentials message; source text; runtime-error page; no-editor
403; no-indicators chrome; phone stacked editor at 900px; top chrome;
404/400/401 plain bodies.

Dialogs (0): no dialog, modal, confirm, alert or prompt exists. That
negative is stated in the Pages guide.

Editor interactions (9): plain Tab seeding (shift, ctrl, alt and meta
excluded); `:---` separator expansion; rail add; addable sections in place;
Play (saves a saved page first); Save page; syntax overlay; resize resync;
focusout auto-submit (saves a named saved page unasked, and a blank
root editor page under its typed `BOOKMARK` id, replacing an existing
page of that id). No other keyboard
shortcut exists, Ctrl-S included.

Section model: TITLE, ICON, BOOKMARK, STASH, NOTE, HEAD, HTML,
CODE0 to CODE1000; DESCRIPTION is the heading-form alias for NOTE.
CODE helpers (9): Ajax, stash, hide, void, stop, params, zip, unzip, acmdx.
Browser helpers (7): fetch_value, stream_value, stream_data,
set_chain_value, ready, window.configs, ready_status (the shared status
object `ready` callers may use; `__dashboardAjaxSingletons` is internal and
excluded).

## Prompt, shells, menu

Prompt modes (5): compact, extended, tmux-status, tmux-status-top,
tmux-status-bottom; an unrecognised mode renders the compact prompt.
Shells (4 implementations, 6 or more names): bash; zsh; sh; powershell,
pwsh, ps (`.exe` forms included). Functions cdr, dd_cdr, which_dir;
completion for d2 and those functions in bash and zsh, none in sh.

Menu (macOS only supported): one D2 item; per-collector entries; buckets
(4) good, done, collecting, not_started; faces (5 in code, the all-zero
face unreachable because no entries means no item - excluded as a live
state below); interactions (3), all on a collector entry inside the
menu: click runs it once where a persisted job stands for it (a
never-run manual collector does nothing when clicked), hint as its
tooltip, Option-click detail window running nothing, plus detail Close
and live membership. The D2 menu bar item itself carries no hint or
detail and clicking it only lists the collectors. At the helper level
the same line holds: hint and detail show only on a leaf inside a menu,
while a top-level leaf gets no tooltip, its hint shows nowhere and
Option is never checked on its button, so Option-clicking it runs the
click only where a click stands and opens no detail window. The 550
text fixes and false hint picture removal merged in PR 570 at master
143c6e3a; this list was recomposed on that master, the menu wording
taken from the merged text entire, and stands recomposed again on
master 4fa789cf4 (see Overlaps below).

## Collectors, indicators, providers, actions

Collectors: sources (2) command, code; schedules (3) interval, cron,
manual, an explicit bogus schedule taking the cron due check only, not
the full cron path: polling stays governed by the effective interval
(cron `* * * * *` with interval 120 polls every 120 seconds, where
`schedule: cron` polls every second), startup validation of the cron
expression is skipped, and a missing or malformed expression is simply
never due; concurrency
(2) singleton, multiple; built-in housekeeper; disable; watchdog;
templated icon; macmenu; capture write order by sequence in one counter
domain (472: status, sidecar and marker consistency, mtime fallback only,
torn counter fails and is preserved, never reset). The 472 module, state
files and fields belong to the modules and config AC2 classes; the feature
behaviour is in the Collectors guide.

Indicators: collector, core project, core git, user-set. Status words (14
plus none): yes, running, secure, ok, clean, wrong, stopped, paused,
insecure, reloading, missing, error, dirty, down; legacy words settable.

Providers: two built-in, configured page-hash and configured body forms; a
configured entry reusing a built-in id is unreachable.
Actions: kinds (2) builtin, command; built-ins (3) page.source, page.state,
paths.list; background command actions with supervisor, timeout_ms,
safe, allow_untrusted_actions, trusted_actions; encoded-token command
actions refused outright.

## Skills, Docker, diagnostics, ask

Dependency manifests (13): aptfile, apkfile, dnfile, wingetfile, brewfile,
package.json, requirements.txt, cpanfile, cpanfile.local, Makefile,
dockerfile, ddfile, ddfile.local; plus fetch and prepare tasks. Sources
bare, owner/repo, git URL, local; nested skills; layered override;
enable, disable, uninstall, usage; dotted dispatch; `__init__`;
lib/Dashboard.pm routes; lib/Folder.pm aliases; config, api, routes,
docker; nav, pages, ajax, static.

Docker: compose wrapper; dry-run; addon, mode, service, project; isolated
folders; disabled.yml; develop.yml and development.compose.yml;
materialised stack; DDDC and per-skill roots; local base stack (four
candidate filenames); service inference from compose arguments;
`exec <service> dashboard ...` rewritten to d2 in the container. The Hub
image is an install unit.

Diagnostics: doctor families (5) root permissions, helper drift, shell
bootstrap placement, SSL certificate (unknown, failure, warning), doctor
hooks; housekeeper dry-run; logs; collector list, status, log, output,
inspect, job; indicator list; config show; skills list and usage;
`/system/status`; ws status; menu heartbeat file; version; env audit;
which. `d2 source --files` is not credited as a diagnostic here: the CLI
AC2 surface found its advertised form dead, and it must be closed there,
not papered over in this list.

Ask: backends (5) claude, codex, copilot, gemini, nova; --docs;
attachments; transcripts.

## Excluded by name

Dead or unreachable: `<name>.selected.pos` (needs an array parameter the
parser never produces; docs now say so); editor Preview button handler (no
element is emitted); shadowed static jquery and websocket branches for the
exact names; all-zero menu face; legacy Ajax direct entry points (backend
methods, not routes). Helper-only: macOS helper click_stay, custom-view and
submenu shapes the summary projection never emits. Unsupported: Linux and
Windows system-menu helpers and the windows and ubuntu selectors.
Internal: `__dashboardAjaxSingletons`.

## Overlaps and restamp rule

PR 570 carried the 550 menu text and picture removal and merged first,
at master 143c6e3a; the All-Functionality menu row here is that merged
row entire, not a blend of the two wordings. The merges between the
413db3b9 enumeration and that master - CLI examples and exit notes, the
error catalogue, and the menu docs - changed documentation and help
text, no route or feature behaviour, so the denominators stand.
This list then recomposed onto master 4fa789cf4. The merges since
143c6e3a - the diagram redraw (PR 568), the showcase pages, the
module and underscore references (PR 561 among them), the lifecycle
and pictures pass (PR 565) and the maintainer and operator reference
(PR 578) - changed documentation, pictures, the wiki sync script and
its test, no route or feature behaviour, so the denominators here
stand again; the pictures list carries its own moved figure. The one
textual conflict was the Runtime guide, where the merged task board
and this branch's doctor-fix and housekeeper pictures had landed in
the same spot: all three stand, doctor-fix beside doctor. This branch
does not redraw diagrams. Re-enumerate at the final master
after pending code branches land; verified-at lines on HTTP-API and
All-Functionality are restamped to 413db3b9 in this pass, other authored
pages keep their own stamps until re-verified.
