# Coverage units: routes and features

Verified at master cdf579729e1ebc447b4efce60ac4f194222feaa3, the base
of this documentation branch. The section was first re-read source
first at 4fa789cf4dea08daf6d8e41728c5dfb502e1b958, then recomposed
onto cdf57972; that one intervening commit is the collector change in
issue 552 and touches no route table, and the route declarations, the
dispatcher and the collector claims here were re-read at cdf57972,
which is the only reason the stamp moves. Documentation-only commits
on this branch sit on top and change no source. The earlier 413db3b9 stamp beside a recompose on a
later master
is withdrawn: a stamp names the tree actually checked, and carrying a
denominator forward is not re-verification. There is no single summed
feature denominator. CLI, config keys, env vars, Perl API and errors are
other classes and are not double-claimed here.

## Counting rules

- HTTP entry: one deduplicated route-table entry, and the deduplication
  is a judgement declared here in words, because the source alone does
  not print 25. The Dancer layer declares 20 routes. Twelve of them call
  a handler directly, and nine of those twelve duplicate a
  `dispatch_request` branch (root, apps, ajax, singleton stop, status,
  the three shims and transient action); the other three are the
  pre-authentication handlers with no dispatcher branch of their own
  (`POST /login`, logout, favicon). The remaining declarations forward
  a pattern, or the GET and POST catch-all, into `dispatch_request`.
  The judgement: a direct declaration and the dispatcher branch it
  duplicates count once, under that branch; a forwarding pattern and
  the catch-all count not at all, since the branch they reach is already
  counted; the three pre-authentication handlers count once each; each
  of the 22 dispatcher branches counts once in source order, the
  custom-route fallback and the plain 404 included, the two jQuery
  spellings being one branch and the GET and POST edit branches two,
  because they are two branches with two handlers. The invalid app id
  400 guard at the head of `dispatch_request`, before every branch, is
  a guard on the app branches, not an entry, and is named below, not
  counted. Under that declared judgement, and only under it: 3 plus 22
  is 25. Methods are stated per entry, never multiplied into the count, and
  resolutions inside a branch (saved, skill, provider, raw, missing) are
  named in its row, never counted as extra patterns. The old 66 is
  withdrawn: its patterns overlapped (the exact jQuery and websocket names
  inside the static tail, skill shapes inside saved tails), saved and skill
  were split in some rows and merged in others, and it was neither disjoint
  patterns nor resolution units. Only its arithmetic added up.
- HEAD is stated per entry from a live probe of the framework as installed (the cpanfile asks for Dancer2 2.3.0 or later, a minimum, not a pin, so a later Dancer2 could register differently), not
  assumed. Dancer2 2.3.0 registers a HEAD twin only for a route declared
  with `get`; `any [qw(get post)]` gets none, and the Head middleware strips
  the body rather than converting HEAD to GET. Probed 17 Dec 2026 on a mirror
  of the exact route table: HEAD runs logout, apps, favicon, status, shims,
  static, source, edit and app; HEAD root, login, every ajax shape, skill,
  action and custom path is the framework 404. PUT is the framework 404, an
  unsupported method name 405.
- The 25 are read from the two tables as written in source, in source
  order, under the deduplication judgement above, each row naming its
  handler or saying there is none. No enumerator script ships with
  this documentation: a mechanical route enumerator or coverage gate is
  functional code and is separate pair work, never part of this paper.
  That gate is ticket 596, the documentation coverage gate; until it
  lands, this list is a hand read under a declared judgement, and no
  mechanical check stands behind the 25.
  Methods served are not read off the declarations alone, because they
  depend on Dancer2 registration, the Head middleware and pattern
  overlap. Those come from the probe above.
- Where a class is not closed by the code, this list says so and names the
  members, rather than printing a denominator the code does not close.
- A unit is covered only where the named page states it, limits included.
  Dead, unsupported and helper-only code is excluded by name below. A current
  defect is labelled a defect, never documented as a contract.

## HTTP: 25 route-table entries

| # | Methods served | Entry, in precedence order | Resolutions and limits, all in HTTP-API |
| --- | --- | --- | --- |
| 1 | POST | `/login` | Pre-authentication, direct Dancer route; cross-site check in the handler; validates whatever session stands; empty 401 where helpers are disabled. Handler `login_response`. |
| 2 | GET, HEAD | `/logout` | Pre-authentication, direct Dancer route; HEAD deletes session and helper account too, a current defect; deletions unchecked; Origin wins over Referer. Handler `logout_response`. |
| 3 | GET, HEAD | `/favicon.ico` | Pre-authentication, direct Dancer route, outside auth and cross-site; runtime, dashboards and home overrides; unreadable falls back to bundled. Handler `favicon_response`. |
| 4 | GET, POST | `/` | Saved index 302; instruction (default edit, unnamed transient 403, no-editor 403); query-only token; mode rules; blank editor; no-editor 403. Handler `root_response`. |
| 5 | GET | `/login` in dispatch | GET only as served: the direct `POST /login` declaration (row 1) takes every POST before the catch-all, so this branch never sees one. Authorised 302 to `/`; unauthenticated never reaches it (401 form, empty 401, or foreign 403). Handler `authorized_login_redirect_response`. |
| 6 | GET, POST, HEAD | `/apps` | 302 to `/app/index`. Handler `apps_redirect_response`. |
| 7 | GET, POST | `/ajax` | Token beats file; neither 400; page is context only; registrable for the machine API. Handler `legacy_ajax_response`. |
| 8 | GET, POST | `/ajax/singleton/stop` | Query-only name; unknown 204; controls 500; Perl-title kill, non-Perl not reliable; any authenticated tier, any name, flagged. Handler `ajax_singleton_stop_response`. |
| 9 | GET, POST | `/ajax/<tail>` | Longest skill prefix where the file exists, else saved; GET body kept for an existing skill handler, dropped on the saved fall; extension unconditional only for .pl/.py; .ps1/.cmd/.bat/.sh/.bash always go to the platform resolver, shebang first there and their own runner with none; every other name, .js/.go/.java included, goes to the resolver only where a shebang stands and is Perl with none, so a shebang-less .js is Perl, never node, while on Windows an unrecognised shebang on .js/.go/.java falls through to node, Go or Java, a Windows sh/bash shebang is honoured only in the `#!/usr/bin/env sh` or `#!/bin/sh` forms (bash likewise), and on POSIX a non-Perl shebang executes the file itself and so needs its executable bit; 200 once streaming, stdin closed, child REQUEST_METHOD is GET for a saved handler always, and for a skill handler only the skill environment overlay can override that default; singleton request kills the standing worker; configured skill type on the direct path too. Handler `prefixed_ajax_file_response`. |
| 10 | GET, POST, HEAD | `/system/status` | {array:[{prog,alias,status}],hash,status}. Handler `status_response`. |
| 11 | GET, POST, HEAD | `/js/jquery.js`, `/js/jquery-4.0.0.min.js` | One branch, two spellings; the literal exact path is this row and wins over a runtime file. A double-encoded name does not arrive here: the branch compares the path as it stands, so it lands on row 16, whose tail is unescaped before the bundled handler is chosen there. Handler `jquery_js_response`. |
| 12 | GET, POST, HEAD | `/js/websocket.js` | As above: literal here, double-encoded through row 16 to the same bundled handler. Handler `websocket_js_response`. |
| 13 | GET, POST, HEAD | `/marked.min.js` | Shim; parse of a falsy input is an empty string. Handler `marked_js_response`. |
| 14 | GET, POST, HEAD | `/tiff.min.js` | Do-nothing shim. Handler `tiff_js_response`. |
| 15 | GET, POST, HEAD | `/loading.webp` | Empty body. Handler `loading_image_response`. |
| 16 | GET, POST, HEAD | `/(js\|css\|others)/<tail>` | Skill lookup only on a skill-prefixed path, where an existing skill asset beats runtime; a plain `/js/app.js` searches no skill; runtime, dashboards, home roots; any `..`, `a..b` included, 400; typed js and css types applied; missing skill asset drops the configured type; a double-encoded jQuery or websocket name unescapes in this row's tail and is then served by the bundled handler, which is why those handlers are reachable twice and neither row is dead. Handler `prefixed_static_file_response`. |
| 17 | GET, POST, HEAD | `/app/<id>/source` | Saved or skill; provider 404; read-only 403. Handler `page_source_response`. |
| 18 | POST | `/app/<id>/edit` | Saved saves, query instruction included; skill writes nothing and default edit returns editor HTML; no instruction ignores mode; different BOOKMARK id saves that other id, a current defect. Handler `page_edit_post_response`. |
| 19 | GET, HEAD | `/app/<id>/edit` | Saved, skill, or blank missing editor; provider blank only where no same-id skill; read-only 403. Handler `page_edit_response`. |
| 20 | POST | `/app/<id>/action/<action>` | Saved and provider; skill or missing 500; missing action 404; runner refusal 403; unconfigured 501. Handler `page_action_response`. |
| 21 | GET, POST, HEAD | `/app/<id>` | Saved document (empty runtime-context params, stripped state keys), configured or built-in provider, raw 302 or internal forward (raw query else query plus body), skill index, skill page, skill raw-URL 302, single-segment missing blank editor, nested missing 404, no-editor missing 404; POST is not a save; GET action-shaped tail is a nested page. Handler `legacy_app_response`. |
| 22 | GET, POST | `/skill/<name>/<tail>` | One-segment name, nested skills not addressable; explicit `index` tail (a slashes-only tail has no parts and renders it too); bare name and a single trailing slash match no pattern, so a custom route or the plain 404 answers; bookmarks JSON, 404 unknown, no dashboards or no entries; bookmarks id; any other tail a page; raw-URL 302. Handler `skill_route_response`. |
| 23 | POST | `/action` | Query-only atoken; encoded command always refused; non-empty token 403 while transient URLs are disabled; no atoken and empty token dies 500, a current defect. Handler `transient_action_response`. |
| 24 | GET, POST | custom `routes.json` | Only where no pattern matches at all, handler 404s never fall through; GET /action, POST logout and favicon, bare prefixes reachable; `/` unreachable; flat and typed schemas, aliases, no mixing; an invalid or mixed file dies, as do an unknown typed top-level key, an unknown field in a flat object entry, a duplicate target within one flat file and a duplicate path or alias among the entries kept for one skill and kind, but duplicates do not die in general: two layers of one skill declaring one target keep the first in lookup order silently, and runtime layers have no target deduplication and no path claim at all, so both layers' entries stay available and a duplicate runtime path or target never dies, the first match in precedence order simply winning; an extra field inside a typed entry is silently ignored, so a misspelt `tyep` leaves the type unset; typed `version` is optional and must be 1 where it stands, while a flat file ignores `version` outright, 99 included; precedence runtime before skills, the runtime list reversed whole, so the deepest layer first but, inside one layer, others before app and targets in reverse sorted order, a runtime others entry beating a runtime app entry on the same path, the app, ajax, js, css, others kind order being the skills' order only, after skill name; type rules per schema; runtime re-dispatch escapes kind; skill app bookmarks returns JSON where entries stand, 404 for an unknown skill, no dashboards or no entries. Handler `_custom_skill_route_response`. |
| 25 | GET, POST | plain 404 | The catch-all only; other methods get the framework 404 or 405. No named handler: the 404 is returned inline at the end of `dispatch_request`. |

Around the 25, named and not summed in: skill `lib/Dashboard.pm` routes in
any supported method (PUT, DELETE, PATCH, OPTIONS, QUERY included; built-ins
first, before the GET and POST catch-all, HEAD reachable only where no
built-in HEAD pattern matches, and its authorisation hook able to force 401
or 403 onto a built-in favicon or login); the SSL plain-HTTP 307 on any
method and path, allowlisted authority, head reading stopped at about 16KB rather than the request rejected, the redirect built from what was read, and PSGI trust of
`X-Forwarded-Proto: https`; cross-site 403; login 401; machine API 403
(non-admin, no session, registered exact ajax path only); framework 404 and
405; handler 500. There is no unauthenticated any-path 401.

Direct `handle()` is a different table: PUT, DELETE and PATCH through almost
everything, method-agnostic logout and favicon, and a cross-site-checked
favicon. `app.psgi` is a third: no config service, so the machine API is
dead and no-editor, no-indicators and SAN aliases are ignored, status does
not sync collectors, no skill Dashboard.pm, no SSL redirect, hardcoded
workspace roots, and no runner, doctor, housekeeper, loops or companion.

Parameters (12 named): `instruction`, `mode`, `token`, `atoken`, `id`,
`file`, `page`, `type`, `singleton`, `username`, `password`, `redirect_to`.
Arbitrary parameters are not whole: token, atoken, id, mode and instruction
are stripped from page state and a saved render passes empty runtime-context
params. Duplicate keys last-wins. Bodies are urlencoded pairs whatever the
Content-Type, JSON never decoded. Ajax `type` is case-sensitive: html, text,
json, js, xml, yml, yaml, xslt, any slash string verbatim, else text/plain.
An invalid app id is 400 inside dispatch after cross-site and auth, on the
whole tail; invalid ajax file 400; bad ajax token 403 disabled, and
enabled no 400 at all: a token that fails to inflate decodes to nothing
and a 200 stream is built, any error riding in the body, a current defect;
a bad non-empty root or action token 403 while transient URLs are
disabled, the default, and 500 only where they are enabled and the
token then fails to load (the empty action token defect in row 23
apart). Trust is remote address, Host, the SSL-proxied
flag and SAN aliases; an empty Host from a loopback peer is admin only
on a direct `handle()` call, the served Dancer layer substituting
SERVER_NAME, and its port where one stands, for an empty Host before
trust is judged, so the served stack never sees the empty case where a
server name stands. Origin is cross-site only. All in HTTP-API.

## WebSocket

Inbound grammar (5 forms, plus 2 verbs): `ws:collectors`,
`ws:collector:<name>`, `ws:attach:<name>:<command>`,
`ws:cmd@<command>?<args>`, `ws:cmd:<name>:<command>?<args>`; `send` and
`unsubscribe`. `d2.ws.status` is a built-in producer behind the cmd forms,
not a sixth grammar form, and the old count of 8 double-counted it.
Arguments are optional; the identity string spells a trailing `?` where
one was supplied, and the short `@` form keeps empty and absent arguments
as separate runs, but the named lookup treats them as equal, so the
second spelling joins the standing named run under its original identity
and starts no second run while that run stands - a subscription landing
in a record's terminating window is the exception, displacing the dying
record and starting a fresh producer under the identity rather than
joining it; every cmd
spelling of the status command collapses, an attach to it is refused; an
empty attach name parses and can never match a colon run.

Outbound application shapes (6): `kind=output`; `kind=closing`;
`kind=refusal` subscription; `kind=refusal` send; the kind-less
`ws:liveness` envelope with `{seq}`; bare `Protocol error: ...` text.
Around them, not in the 6: handshake 101, 400 and 403, pong, and the close
answer.

Frame layer, enumerated and not claimed as a closed count: text; binary
routed exactly as text; fragmentation and continuation, a lone continuation
accepted and a new data frame discarding a partial message; ping answered
with pong; pong ignored; close answered best-effort with an empty close
frame, status and reason not echoed, one flush attempt; a reserved opcode,
any RSV bit, an unmasked client frame and a non-zero 64-bit length high
word are each a silent drop, no close frame sent, exactly as the
4,194,304 byte cap on both the declared frame payload and
the reassembled message is: the connection is dropped, never closed
with a frame naming the error.

Behaviour: many subscriptions per connection; the first collector subscriber
only gets up to 50 recent lines; collectors checked once a second, changed
row pushed, changed set a full snapshot; status at once then every 2 seconds,
the first tick able to land almost immediately; unsubscribe silent where
held and refused by name where not; send takes an empty payload, always
appends a newline, queues 64 KiB, and refuses by name a subscription
this connection does not hold, a stream that takes no input (collector,
collectors and internal producers), an ended command and a full queue. The cookie is handshake-captured and checked at every gated
subscription from a non-exempt peer, which binds the connection to that
login; a session-bound connection is rechecked about once a second by
the sweep and synchronously before every send, unsubscribe alone never
rechecked, and a loopback-exempt or ungated connection never swept;
collector kinds are gated only on an
exact `0.0.0.0` bind, a specific non-loopback bind leaving them ungated,
flagged for ruling; the command kind and, separately named in the gate,
the attach kind are gated on every bind; a loopback peer needs
no session; handshake 403 for an untrusted Host or a foreign browser
source, Origin winning over Referer where both stand, so a foreign
Referer beside a same-site Origin refuses nothing, 400 for a missing
key or upgrade.

Bridge D2WS (9): `connect`, `subscribe`, `unsubscribe`, `resubscribe`,
`send`, `runCommand`, `onstate`, `unsubscribeAll`, `close`. `send` answers a
boolean for the local socket only, true even where the server refuses.
`runCommand` success resolves the output string with no kind, and a nonzero
exit is not distinguished; invalid, cancelled, connection, refused, error
and timeout are rejection kinds only, timeout only where `timeoutMs` was
supplied; AbortSignal honoured.

## Pages, views, dialogs, keyboard

No exhaustive view denominator is claimed: the old 18 was a chosen list and
did not say so. Named surfaces: blank root editor with chrome; named Editor
Workspace; missing-page editor; skill editor; transient token edit and
render; rendered saved, skill, system-status, project-context and configured
provider pages; nav fragments; login form, with and without the
invalid-credentials message; source text; runtime-error page; no-editor 403
and no-editor rendered chrome; no-indicators chrome; helper Logout chrome;
phone stacked editor at 900px; top chrome; and the refusal bodies, plain
404, 400, 401, cross-site 403, transient 403, API 403, action 403 and 501,
and handler 500.

Dialogs: none in the browser - no dialog, modal, confirm, alert or prompt.
Outside the browser there are two, and the unqualified old claim was false:
the macOS collector detail window and the terminal open-file chooser.

Editor interactions, named and not a closed count: plain Tab seeding (shift,
ctrl, alt and meta excluded); `:---` separator expansion; rail add, HEAD
only; Play; Save page; syntax overlay; scroll sync; auto-resize and resize
resync; focusout auto-submit; Share, View Source and Logout. The addable
section placeholders are plain prose with no handler, not an interaction.
Play and Save stand outside the form and focusout submits in edit mode, so
the browser ordering of Play clicked from inside a block needs browser proof
and is not asserted; the POST itself saves before rendering. No other
keyboard shortcut exists, Ctrl-S included.

Section model: TITLE, ICON, BOOKMARK, STASH, NOTE, HEAD, HTML, and CODE
followed by any digits - the parser accepts CODE9999, and the CODE0 to
CODE1000 list is a legacy key list nothing else uses. DESCRIPTION is the
heading-form alias for NOTE. CODE helpers (9): Ajax, stash, hide, void, stop,
params, zip, unzip, acmdx. Browser globals (12): fetch_value, stream_value,
stream_data, set_chain_value, ready, window.configs, ready_status,
dashboard_ajax_singleton_cleanup, dashboard_target_nodes,
dashboard_render_value, dashboard_write_target, dashboard_stream_settings.
`ready_status` is a bare empty object nothing reads or writes, not a shared
status contract; `__dashboardAjaxSingletons` is internal.

## Prompt, shells, menu

Prompt modes (5): compact, extended, tmux-status, tmux-status-top,
tmux-status-bottom; an unrecognised mode renders the compact prompt.
Shells (4 implementations; 8 names after normalisation, not 8 accepted
spellings): bash, zsh, sh, powershell, pwsh, ps, powershell.exe,
pwsh.exe. A selector is basename-stripped and lowercased first, so a
full path and any casing of those names are accepted too, and an empty
or absent selector is the native shell, never an error. `ps.exe`,
`bash.exe`, `zsh.exe` and `sh.exe` die as unsupported. Functions cdr, dd_cdr, which_dir;
completion for d2 and those functions in bash, zsh and PowerShell
(Register-ArgumentCompleter), none in sh.

Menu (macOS only supported): one D2 item where at least one collector
opts in, and no menu item at all where none does; per-collector entries;
buckets (4) good, done, collecting, not_started; faces (5 in code, the
all-zero face unreachable, since no opted-in collector means no item);
interactions named, not a closed count of four: click runs a collector
once where a persisted job stands for it, hint as its tooltip,
Option-click detail window running nothing, and that window's own
controls, its Close button and the native window close, resize and
scrolling of its scrollable view, none of them on an entry.
Live membership stands too. At the helper level a tooltip falls back to the
detail's first line, hint and detail show only on a leaf inside a menu, and a
top-level leaf gets no tooltip and no detail window. The D2 item itself
carries no hint or detail and clicking it only lists the collectors.

## Collectors, indicators, providers, actions

Collectors: sources (2) command, code; schedules (3) interval, cron,
manual, an explicit bogus schedule taking the cron due check only, polling
still governed by the effective interval, startup validation skipped and a
missing or malformed expression simply never due; concurrency (2) singleton,
multiple; built-in housekeeper; disable; watchdog; templated icon; macmenu;
capture write order by sequence; the counter domain is the state root's
basename, its final path component, not the root itself, so two state
roots with the same basename collide in one domain name and their
numbers are not told apart by it; mtime decides only across domains or
where numbering is missing, never as a general fallback inside a
numbered domain. The counter reader fails
only on an unreadable, non-number, empty or maximum counter, preserved and
never reset; it does not detect a torn number, so 123 torn to 12 is accepted
and numbers are reissued - the atomic rename is what prevents that tear, not
the reader. Status is rewritten by the release callback, so a previous
result is not entire in every failure. A failed sequence allocation
stops a collector capture, but an indicator write still lands, carrying
its previous sequence where one stands and taking no new number where
none does. Since issue 552 a POSIX collector command ending normally, a clean or
nonzero exit included, and a timeout, tear down the command's own
process group and session - not every ending: a non-timeout error
thrown out of the run is rethrown before the teardown, so that path
leaves the group standing,
TERM then KILL, a descendant that deliberately setsid'd into a new
session being the named limit; kept output is capped at 1,000,000 bytes
per stream, head and tail behind an elided marker carrying the true byte
count, under the cap byte exact, while the indicator template still
judges the complete stdout; and the timeout is no longer rounded up to
whole seconds on POSIX, a Windows shell command being held to its
millisecond deadline by a 20 millisecond poll, while a Windows Perl
`code` collector keeps the whole-second alarm rounded up. The feature behaviour is in the
Collectors guide, with those limits.

Indicators: collector, core project, core git, user-set. Fourteen words have
an exact icon mapping - yes, running, secure, ok, clean, wrong, stopped,
paused, insecure, reloading, missing, error, dirty, down. `none` is not
a fifteenth mapping: it stands in neither icon family and is unmapped
like any other unknown word. The set is not closed: the store validates
nothing, any word is carried, and an unknown word falls back to the
icon supplied on the record, or to nothing where none was supplied -
it never gets an icon of its own. Matching is case-insensitive. Yes,
secure, wrong, insecure, reloading and down are produced by nothing in the
product; they are settable only.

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
enable, disable, uninstall, usage; dotted dispatch; skill cli commands and
`cli/<command>.d` hooks; skill `.env` and `.env.pl`; skill collectors;
`__init__`; lib/Dashboard.pm routes; lib/Folder.pm aliases; config, api,
routes, docker; nav, pages, ajax, static.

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
`/system/status`; ws status; menu heartbeat file; version; which. The env
audit is a Perl API only, with no CLI command, and is not credited as a
command-line diagnostic. `d2 source --files` is not credited either: the CLI
class found its advertised form dead.

Ask: backends (5) claude, codex, copilot, gemini, nova; --docs;
attachments; transcripts.

## Excluded by name

Dead or unreachable: `<name>.selected.pos`; editor Preview button handler;
addable section placeholders, plain prose with no handler; `ready_status` as
a contract; all-zero menu face; legacy Ajax direct entry points (backend
methods, not routes); a custom path under a matching dispatcher pattern, and
`/` as a custom path. Not dead, correcting the old list, and the
attribution matters: the literal exact jQuery and websocket paths are
rows 11 and 12, and a double-encoded name lands on row 16, where the
unescaped tail is served by the same bundled handler. Nothing there is
shadowed into deadness. Helper-only: macOS helper
click_stay, custom-view and submenu shapes. Unsupported: Linux and Windows
system-menu helpers and the windows and ubuntu selectors. Internal:
`__dashboardAjaxSingletons`.

## Overlaps and restamp rule

This list and HTTP-API were first re-verified at 4fa789cf for issue 588
section 3 and stamped to cdf57972, this branch's master base, for the
reason at the top: that commit changed no route source, the declarations
and the dispatcher were re-read there, and its collector claims were
re-read. No table was mechanically re-derived: there is no enumerator,
and the mechanical documentation coverage gate is ticket 596, separate
pair work. The errors guide's no-405 line is corrected in this pass
rather than left as a note: no 405 literal stands in the product's own
code, and the served stack still answers the framework 405 for a method
name outside its supported set. One integration check note remains, owed
by the owning section: the collector
`timeout_ms` rows in Configuration-Reference and Formats still described
the pre-552 whole-second POSIX alarm at this tree. All-Functionality
carries rows from several
classes, so its stamp is not moved by this section alone; it moves when every
class on it has been re-verified. Pictures are their own list and their own
section. Configuration-Reference carries a routes.json row this branch
touched earlier: the typed schema, aliases and type rules above still have to
be carried into that page by the config section or at integration, and this
section does not fight that file. Re-enumerate at the final master after
pending code branches land; a stamp moves only after a re-read at that tree.
