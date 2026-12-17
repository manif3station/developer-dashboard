# Coverage units: routes and features

Verified at master 4fa789cf4dea08daf6d8e41728c5dfb502e1b958, the tree
re-read source first for issue 588 section 3, then recomposed onto
cdf579729e1ebc447b4efce60ac4f194222feaa3. That one commit is the
collector change in issue 552 and touches no route table: the two
tables were re-read at that tree (below) and the
collector claims here re-read against it, which is the only reason
the stamp moves. The earlier 413db3b9 stamp beside a recompose on a
later master
is withdrawn: a stamp names the tree actually checked, and carrying a
denominator forward is not re-verification. There is no single summed
feature denominator. CLI, config keys, env vars, Perl API and errors are
other classes and are not double-claimed here.

## Counting rules

- HTTP entry: one route-table entry as written in source. Three
  pre-dispatch routes in the Dancer layer, then each branch of
  `dispatch_request` in source order, the custom-route fallback and the
  plain 404 included. That reproduces by reading the two tables: 3 plus 22
  is 25. Methods are stated per entry, never multiplied into the count, and
  resolutions inside a branch (saved, skill, provider, raw, missing) are
  named in its row, never counted as extra patterns. The old 66 is
  withdrawn: its patterns overlapped (the exact jQuery and websocket names
  inside the static tail, skill shapes inside saved tails), saved and skill
  were split in some rows and merged in others, and it was neither disjoint
  patterns nor resolution units. Only its arithmetic added up.
- HEAD is stated per entry from a live probe of the pinned framework, not
  assumed. Dancer2 2.3.0 registers a HEAD twin only for a route declared
  with `get`; `any [qw(get post)]` gets none, and the Head middleware strips
  the body rather than converting HEAD to GET. Probed 17 Dec 2026 on a mirror
  of the exact route table: HEAD runs logout, apps, favicon, status, shims,
  static, source, edit and app; HEAD root, login, every ajax shape, skill,
  action and custom path is the framework 404. PUT is the framework 404, an
  unsupported method name 405.
- The 25 are read from the two tables as written in source, in source
  order, each row naming its handler. No enumerator script ships with
  this documentation: a mechanical route enumerator or coverage gate is
  functional code and is separate pair work, never part of this paper.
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
| 1 | POST | `/login` | Pre-dispatch; cross-site check in the handler; validates whatever session stands; empty 401 where helpers are disabled. Handler `login_response`. |
| 2 | GET, HEAD | `/logout` | Pre-dispatch; HEAD deletes session and helper account too, a current defect; deletions unchecked; Origin wins over Referer. Handler `logout_response`. |
| 3 | GET, HEAD | `/favicon.ico` | Pre-dispatch, outside auth and cross-site; runtime, dashboards and home overrides; unreadable falls back to bundled. Handler `favicon_response`. |
| 4 | GET, POST | `/` | Saved index 302; instruction (default edit, unnamed transient 403, no-editor 403); query-only token; mode rules; blank editor; no-editor 403. Handler `root_response`. |
| 5 | GET, POST | `/login` in dispatch | Authorised 302 to `/`; unauthenticated never reaches it (401 form, empty 401, or foreign 403). Handler `authorized_login_redirect_response`. |
| 6 | GET, POST, HEAD | `/apps` | 302 to `/app/index`. Handler `apps_redirect_response`. |
| 7 | GET, POST | `/ajax` | Token beats file; neither 400; page is context only; registrable for the machine API. Handler `legacy_ajax_response`. |
| 8 | GET, POST | `/ajax/singleton/stop` | Query-only name; unknown 204; controls 500; Perl-title kill, non-Perl not reliable; any authenticated tier, any name, flagged. Handler `ajax_singleton_stop_response`. |
| 9 | GET, POST | `/ajax/<tail>` | Longest skill prefix where the file exists, else saved; GET body kept for an existing skill handler, dropped on the saved fall; extension unconditional only for .pl/.py, delegated .ps1/.cmd/.bat/.sh/.bash and other names shebang first in the platform resolver, no shebang own runner or Perl; 200 once streaming, stdin closed, child REQUEST_METHOD defaults GET and the skill environment overlay can override it; singleton request kills the standing worker; configured skill type on the direct path too. Handler `prefixed_ajax_file_response`. |
| 10 | GET, POST, HEAD | `/system/status` | {array:[{prog,alias,status}],hash,status}. Handler `status_response`. |
| 11 | GET, POST, HEAD | `/js/jquery.js`, `/js/jquery-4.0.0.min.js` | One branch, two spellings; exact bundled path wins; double-encoded name can still arrive here after unescaping. Handler `jquery_js_response`. |
| 12 | GET, POST, HEAD | `/js/websocket.js` | As above, not a dead branch. Handler `websocket_js_response`. |
| 13 | GET, POST, HEAD | `/marked.min.js` | Shim; parse of a falsy input is an empty string. Handler `marked_js_response`. |
| 14 | GET, POST, HEAD | `/tiff.min.js` | Do-nothing shim. Handler `tiff_js_response`. |
| 15 | GET, POST, HEAD | `/loading.webp` | Empty body. Handler `loading_image_response`. |
| 16 | GET, POST, HEAD | `/(js\|css\|others)/<tail>` | Skill lookup only on a skill-prefixed path, where an existing skill asset beats runtime; a plain `/js/app.js` searches no skill; runtime, dashboards, home roots; any `..`, `a..b` included, 400; typed js and css types applied; missing skill asset drops the configured type. Handler `prefixed_static_file_response`. |
| 17 | GET, POST, HEAD | `/app/<id>/source` | Saved or skill; provider 404; read-only 403. Handler `page_source_response`. |
| 18 | POST | `/app/<id>/edit` | Saved saves, query instruction included; skill writes nothing and default edit returns editor HTML; no instruction ignores mode; different BOOKMARK id saves that other id, a current defect. Handler `page_edit_post_response`. |
| 19 | GET, HEAD | `/app/<id>/edit` | Saved, skill, or blank missing editor; provider blank only where no same-id skill; read-only 403. Handler `page_edit_response`. |
| 20 | POST | `/app/<id>/action/<action>` | Saved and provider; skill or missing 500; missing action 404; runner refusal 403; unconfigured 501. Handler `page_action_response`. |
| 21 | GET, POST, HEAD | `/app/<id>` | Saved document (empty runtime-context params, stripped state keys), configured or built-in provider, raw 302 or internal forward (raw query else query plus body), skill index, skill page, skill raw-URL 302, single-segment missing blank editor, nested missing 404, no-editor missing 404; POST is not a save; GET action-shaped tail is a nested page. Handler `legacy_app_response`. |
| 22 | GET, POST | `/skill/<name>/<tail>` | One-segment name, nested skills not addressable; explicit `index` tail (a slashes-only tail has no parts and renders it too); bare name and a single trailing slash match no pattern, so a custom route or the plain 404 answers; bookmarks JSON, 404 unknown, no dashboards or no entries; bookmarks id; any other tail a page; raw-URL 302. Handler `skill_route_response`. |
| 23 | POST | `/action` | Query-only atoken; encoded command always refused; non-empty token 403 while transient URLs are disabled; no atoken and empty token dies 500, a current defect. Handler `transient_action_response`. |
| 24 | GET, POST | custom `routes.json` | Only where no pattern matches at all, handler 404s never fall through; GET /action, POST logout and favicon, bare prefixes reachable; `/` unreachable; flat and typed schemas, aliases, no mixing, duplicate and invalid files die, as do an unknown typed top-level key and an unknown field in a flat object entry, while an extra field inside a typed entry is silently ignored, so a misspelt `tyep` leaves the type unset; runtime before skills, skill name, kind order; type rules per schema; runtime re-dispatch escapes kind; skill app bookmarks returns JSON. Handler `_custom_skill_route_response`. |
| 25 | GET, POST | plain 404 | The catch-all only; other methods get the framework 404 or 405 |

Around the 25, named and not summed in: skill `lib/Dashboard.pm` routes in
any supported method (PUT, DELETE, PATCH, OPTIONS, QUERY included; built-ins
first, before the GET and POST catch-all, HEAD reachable only where no
built-in HEAD pattern matches, and its authorisation hook able to force 401
or 403 onto a built-in favicon or login); the SSL plain-HTTP 307 on any
method and path, allowlisted authority, 16KB head cap, and PSGI trust of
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
bad root or action token 500. Trust is remote address, Host, the SSL-proxied
flag and SAN aliases, empty Host from loopback admin; Origin is cross-site
only. All in HTTP-API.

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
and never starts a second; every cmd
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
frame, status and reason not echoed, one flush attempt; reserved opcodes,
any RSV bit, an unmasked client frame and a non-zero 64-bit high word close
the connection; a 4,194,304 byte cap on both the declared frame payload and
the reassembled message, the connection dropped with no close frame.

Behaviour: many subscriptions per connection; the first collector subscriber
only gets up to 50 recent lines; collectors checked once a second, changed
row pushed, changed set a full snapshot; status at once then every 2 seconds,
the first tick able to land almost immediately; unsubscribe silent where
held and refused by name where not; send takes an empty payload, always
appends a newline, queues 64 KiB, and refuses an ended command or a full
queue. The cookie is handshake-captured and checked per subscription, never
re-checked for send or unsubscribe; collector kinds are gated only on an
exact `0.0.0.0` bind, a specific non-loopback bind leaving them ungated,
flagged for ruling; command kinds gated on every bind; a loopback peer needs
no session; handshake 403 for Host or Origin, 400 for a missing key or
upgrade.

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
Shells (4 implementations, exactly 8 accepted names): bash, zsh, sh,
powershell, pwsh, ps, powershell.exe, pwsh.exe. `ps.exe`, `bash.exe`,
`zsh.exe` and `sh.exe` die as unsupported. Functions cdr, dd_cdr, which_dir;
completion for d2 and those functions in bash, zsh and PowerShell
(Register-ArgumentCompleter), none in sh.

Menu (macOS only supported): one D2 item; per-collector entries; buckets
(4) good, done, collecting, not_started; faces (5 in code, the all-zero
face unreachable); interactions (4): click runs a collector once where a
persisted job stands for it, hint as its tooltip, Option-click detail window
running nothing, and the detail window's Close, which is not on an entry.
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
capture write order by sequence, one counter domain per state root, mtime
deciding across domains and as fallback inside one. The counter reader fails
only on an unreadable, non-number, empty or maximum counter, preserved and
never reset; it does not detect a torn number, so 123 torn to 12 is accepted
and numbers are reissued - the atomic rename is what prevents that tear, not
the reader. Status is rewritten by the release callback, so a previous
result is not entire in every failure. A failed sequence allocation
stops a collector capture, but an indicator write still lands, carrying
its previous sequence where one stands and taking no new number where
none does. Since issue 552 every POSIX collector command ending, a clean
exit included, tears down the command's own process group and session,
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
paused, insecure, reloading, missing, error, dirty, down - plus none, but
the set is not closed: the store validates nothing, any word is carried,
an unknown word gets its own icon, and matching is case-insensitive. Yes,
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
`/` as a custom path. Not dead, correcting the old list: the static jQuery
and websocket branches, reachable after unescaping a double-encoded name;
only the literal exact path is shadowed. Helper-only: macOS helper
click_stay, custom-view and submenu shapes. Unsupported: Linux and Windows
system-menu helpers and the windows and ubuntu selectors. Internal:
`__dashboardAjaxSingletons`.

## Overlaps and restamp rule

This list and HTTP-API were re-verified at 4fa789cf for issue 588 section 3
and stamped to cdf57972 for the reason at the top: that commit changed no
route source, the tables re-derived there, and its collector claims were
re-read. Integration check notes, owed by the owning sections and not
fought here: the errors guide and list say no 405 stands anywhere in the
product or in lib, which is true of the product's own literals and false
of what the served stack answers, because the framework 405 for a method
name outside its supported set stands above; and the collector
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
