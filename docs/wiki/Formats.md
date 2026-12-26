<!-- verified-at: cdf579729e1ebc447b4efce60ac4f194222feaa3 -->
# Format Reference: Pages, Collectors and Skills

The three file formats you write by hand, in one place. The guides carry the
behaviour around them: [Pages](Pages), [Collectors](Collectors) and
[Skills](Skills).

## Page documents

A bookmark is one plain-text file per page inside the dashboards folder:
`dashboards/<id>` under a runtime layer, the file name normally the page
id itself with no suffix added, so `dashboards/hello` is the page `hello`
at `/app/hello`. Keep the file name, the `BOOKMARK:` section and the route
id the same, because the program does not force them to agree: a differing
`BOOKMARK:` in a saved file wins when the page loads, posting an editor
document for one id whose `BOOKMARK:` names another saves that other id,
a skill page has its `BOOKMARK:` discarded in favour of the skill or
skill/route id, and `d2 page save` forces the id on the command line.
Ids may be nested and dotted, and pages are found recursively; an id is
stripped of whitespace, a leading `/app/` and slashes, and an empty, dot,
parent or drive component is refused. A symlinked page file is refused
and never listed. A skill carries its own bookmarks at
`<skill>/dashboards/<id>`. `DEVELOPER_DASHBOARD_BOOKMARKS` overrides the
dashboards roots alone: the layered saved dashboards collapse to that one
directory, created where missing, an empty value ignored and a leading
`$HOME` or `~` expanded - it moves no runtime root, skill roots remain,
and saved Ajax handlers still stand under the runtime root, not there.
Layered roots are searched deepest first, and saving always writes the
deepest active root, so editing an inherited page shadows it rather than
changing the layer it came from; a skill page posted through the editor
is not saved at all. Beside the pages, `dashboards/nav/<name>.tt` holds
navigation fragments and `dashboards/ajax/` saved Ajax handlers. Those
are roles, not exclusions: listing tries every regular contained
non-symlink file recursively, a raw nav fragment is wrapped as a page
document, and a direct saved id beginning `nav/`, `ajax/` or `public/` is
not rejected, so such a file can also list or load as a page.

The document is plain text in the original separator-line format:
directive headers such as `TITLE:`, sections separated by the long
separator line. A single section needs no separator at all. Names are
case insensitive, with whitespace allowed before the colon; the exact
separator splits wherever it stands, a standalone `---` line (whitespace
allowed) also breaks a section, unknown, malformed and prose chunks are
silently dropped, a repeated section is last-wins, and a section body's
leading whitespace is removed. The sharp edge follows: a separator or a
standalone `---` inside an HTML, HEAD, STASH or CODE body splits that
body, and what follows is read as further chunks, most of them dropped.

The file, the editor and the document can diverge, because three parsers
stand. The product parser is the one above, heading form included. The
editor JavaScript splits only on a whole-line separator or `---`, keeps
unknown and duplicate chunks, and reads a heading document as one chunk,
then composes the trimmed raw blocks. The editor rail reads only the
colon-dashes-colon whole line - no `---`, no headings - so a `---` or
heading page can show rail states the product parser would not give it.
On save the server canonicalises a saved page and drops unknown sections
and earlier duplicates, so what the editor showed is not always what
lands. Write the canonical form, with ordinary unpadded CODE suffixes from `CODE1` to `CODE9999`, and all three agree - that agreement ends at `CODE9999`, so an unpadded `CODE10000` stands outside it. Cases stand outside that agreement: the product parser accepts and preserves `CODE0` and suffixes above `CODE9999`, but the section list and the guide summary list and count neither zero nor anything above `CODE9999`, however spelled; and a zero-padded spelling is one entry per number under its canonical label there, so `CODE01` shows as `CODE1` with its real state, while adding `CODE1` beside it still creates two blocks of unspecified relative order (the CODE row below). Tab seeding is
narrower than a sequence: after TITLE it seeds BOOKMARK, or HTML where
BOOKMARK stands; after BOOKMARK, NOTE, then STASH, then HTML, whichever
is missing; after NOTE or STASH, HTML only, never STASH from NOTE; after
HTML or any CODE block, the highest CODE number on the page plus one.
After ICON, HEAD or an unknown block it seeds nothing - Tab never creates
a HEAD block. It also seeds nothing where the sequence is already
satisfied: after TITLE with BOOKMARK and HTML present, after BOOKMARK
with NOTE, STASH and HTML present, and after NOTE or STASH with HTML
present. The rail always lists TITLE, ICON, HEAD, BOOKMARK, NOTE,
STASH, HTML, CODE1, then the CODE2-upward sections to the highest listed
number on the page, gaps included and nothing invented above that
highest: ten or fewer missing `CODE2`-upward numbers in total each carry
their own entry, and beyond ten each contiguous run collapses to one range
entry, a singleton staying single. That ten excludes `CODE1`: it stands in
the fixed list, always its own entry present or missing, and the gap census
starts at `CODE2`, so a page holding `CODE12` alone lists the ten gaps
`CODE2` to `CODE11` one by one beside the missing `CODE1`, eleven missing
code sections and no collapse. The guide summary matches: ten or fewer such
gaps are named one by one there, with no CODE gap total and no range, and
only beyond ten does it give the gap total with the runs - that total
excludes `CODE1` too, which is named separately where it is missing. A missing ICON and a missing HEAD are the list's clickable
entries - each name underlined, the pointer shown, their lines reading "An
icon for the page - click to add it, Tab never creates it" and "Browser and
search settings - click to add it, Tab never creates it" - and clicking one
adds that block. Tab never creates either. DESCRIPTION is never in it, and a section already present reads
"Already on this page" - "Already on this page, empty" where it
stands empty - TITLE with its first line beside it.

One whole file, `dashboards/hello`, in the order saving emits it - TITLE,
ICON, HEAD, BOOKMARK, NOTE, STASH, HTML, then the CODE blocks, any section
but the ones you need left out:

```text
TITLE: Hello
:--------------------------------------------------------------------------------:
ICON: code
:--------------------------------------------------------------------------------:
HEAD: <style>p { color: red }</style>
:--------------------------------------------------------------------------------:
BOOKMARK: hello
:--------------------------------------------------------------------------------:
NOTE: A first page
:--------------------------------------------------------------------------------:
STASH: project => 'demo'
:--------------------------------------------------------------------------------:
HTML: <h1>[% title %]</h1><p>[% stash.project %]</p>
:--------------------------------------------------------------------------------:
CODE1: print 'ran at ' . time;
```

Parsing that file gives the one page document everything else works on:
`ICON:` its icon, `HEAD:` its head fragment, each `CODE<n>:` one code block
carrying its name and Perl body, `STASH:` its state, `HTML:` its body.
Saving writes the canonical sections back, lossily: TITLE and STASH are
always emitted, STASH even where empty; an empty ICON, HEAD, BOOKMARK,
NOTE or HTML is dropped, an empty valid CODE block is kept, DESCRIPTION
becomes NOTE, and case, heading form, `---`, unknown sections, earlier
duplicates, prose and spacing are lost, with tags, inputs, actions,
permissions, mode, source_version and other meta never written at all. A
body carrying the separator, a standalone `---` or a heading-detection
line does not round-trip. A provider `page` object in `config.json` is
that same document given as an object instead of a file, which is why its
icon, head and code blocks stand in `meta` there - the same container,
not the same grammar: a bookmark's CODE sections are sorted numerically
as they parse, while a provider object is validated, sorted and
normalised in no way, its blocks run in array order with the block id
never read, and a canonical save of it silently drops non-object entries
and ids that are not `CODE` plus digits. Its id is not forced to the
provider id either. The bookmark file stays the hand-written home of a
page you mean to keep and edit. See
[Configuration Reference](Configuration-Reference).

Sections are emitted in this order:

| Section | Purpose |
| --- | --- |
| `TITLE:` | The page title. It is the HTML `<title>` element, the editor top bar and the rail line, and Template Toolkit exposes it as `title`, so `[% title %]` in `HTML:` shows it in the body if you want it there. A page with no title is `Untitled`. |
| `ICON:` | The page icon name, trimmed, stored and written back on save. Template Toolkit exposes it as `icon`, read from the page document's `meta.icon`, so `[% icon \| html %]` in `HTML:` shows this value escaped where you place it. A request parameter named `icon` can shadow the value on disk for that request - query and body parameters merge into state, `icon` is not stripped, and state stands after `meta.icon` - and Template Toolkit output is unescaped by default, so never put the bare value in HTML, an attribute or a URL; use the escaped form shown, and do not treat html escaping as validating a URL. Nothing shows it unasked, and there is no icon font or icon-name vocabulary behind it: it is a plain name your own template uses as it pleases. The rail always lists the section, present or not; where it is missing its entry is clickable, its name underlined and its line reading "An icon for the page - click to add it, Tab never creates it"; click it to add the block. Tab never seeds it. |
| `HEAD:` | Arbitrary trusted raw HTML inserted inside the rendered document's `<head>`, after the `<title>` TITLE emits - it is not the title field, and it is not Template Toolkit rendered, so placeholders in it stand as written. Never place untrusted or user-supplied text there. Most pages can leave it out. Where it is missing its section-list entry is clickable, as a missing ICON entry is, its name underlined and its line reading "Browser and search settings - click to add it, Tab never creates it"; click it to add the block. Tab never seeds it. |
| `BOOKMARK:` | The saved id, normally the file name; where the two differ, this one wins on load, above. Posting a document with `BOOKMARK: some-id` in the body through the root editor saves it so `/app/some-id` resolves immediately, where the editor is enabled, the id is valid and the write succeeds; an instruction in the query string is run, not saved. |
| `NOTE:` | The page description, and visible: a non-empty NOTE is escaped and rendered as a paragraph above the body, so it is not a private comment. |
| `STASH:` | Page state as data. Template Toolkit reads it as `[% stash.foo %]`. Either a JSON object or the older Perl-like `key => value` literal form, with a sharp boundary: any body beginning `{` or `[` is forced through JSON, so `{ a => 1 }` and a JSON array both read as an empty stash. The older form is read as data only - nested hashes, arrays, strings, numbers and undef, with no variables, operators or subroutine calls, so nothing in a STASH can execute. A STASH that does not decode to a hash is an empty stash. Saving always writes the older form with sorted, unquoted keys, so a JSON key carrying a space or a dash can save into a file that reparses as an empty stash: keep stash keys plain identifiers. On the web, query and body parameters other than `token`, `atoken`, `id`, `mode` and `instruction` merge over the state before CODE and the template run, so a request parameter overwrites a stash key of the same name for that request; state keys also stand at the template top level and can shadow other names there. |
| `HTML:` | The main content visitors see, rendered as Template Toolkit. Raw placeholders such as `[% title %]` are preserved in edit and source views, not baked into rendered values. |
| `CODE0:`, `CODE1:`, ... `CODE<n>:` | Perl blocks, `CODE` followed by any digits with no cap at 1000 in either parser, `CODE9999:` included, `CODE0` to `CODE1000` being a declared legacy key list and not the limit, run in numeric order (so `CODE2` runs before `CODE10`), against one shared stash. That guarantee covers every suffix Perl can represent exactly as a number: the comparison is Perl numeric, so two enormous suffixes past that exact range can compare equal and run in unspecified relative order. Equal suffixes tie at ordinary sizes too: `CODE1` and `CODE01` are both accepted, both compare as 1, and there is no tie-breaker, so their relative order is unspecified - use one spelling per number. The editor section list is narrower than the parsers, and what follows about huge and padded suffixes in the editor holds for a canonical colon-separator document, the only shape the rail reads: its fixed list ends at `CODE1`, and it then lists the `CODE2`-upward sections to the highest listed number on the page, `CODE1001` included, gaps below that highest included and nothing invented above it. Ten or fewer missing `CODE2`-upward numbers in total each carry their own entry; beyond ten each contiguous run collapses to one range entry such as `CODE2-CODE98`, a singleton staying single, and only beyond ten does the guide summary give the gap total with the runs - ten or fewer such gaps are named one by one there, with no CODE gap total and no range. The ten and that total both exclude `CODE1`, which stands in the fixed list as its own entry present or missing and is named separately in the summary where missing, the census starting at `CODE2`: `CODE12` alone lists `CODE2` to `CODE11` one by one beside the missing `CODE1`, with no collapse. A page holding `CODE1` and `CODE3` shows `CODE2` missing in order, and `CODE99` alone shows the missing `CODE1` and one bounded range, never every name. `CODE9999` is the named maximum the list and summary carry: `CODE0` and anything above `CODE9999` are unlisted and uncounted there, however spelled, even though the parsers accept them. Zero-padded spellings are one entry per number under the canonical label, a present spelling beating an empty or missing one, so a page whose only code section is `CODE01:` shows `CODE1` with its real state - still rename the padded section to its unpadded spelling rather than hand-adding an unpadded block for the same number, which would create that tie. The gaps are worked out by arithmetic over the numbers present, never by scanning up to the highest suffix, so a huge suffix no longer holds the rail or the summary. Keep suffixes ordinary, distinct in value, and the order is exact. Every non-empty block is attempted before Template Toolkit rendering, in order, so a block returning a hash can feed `[% stash.a %]` in the body; the first error or `stop` ends the later blocks, and a dying block's captured STDOUT and STDERR are not returned at all. Returned hashes merge into stash, returned hash and array values are also dumped into the runtime output area, successful printed STDOUT is raw HTML in the runtime output, and STDERR and errors are escaped. `hide` stashes an optional hash and returns a sentinel in place of that one value; it suppresses no other returned value and discards nothing already printed. The blocks share one throwaway package carrying `Ajax`, `acmdx`, `zip`, `unzip`, `j`, `je`, `$stash`, `stash`, `hide`, `void`, `stop` and `params`; ordinary lexicals do not persist from one block to the next, and CODE is unrestricted Perl in the server process, so a page you would not run as a program is a page not to save. |

Only those fixed names and numbered `CODE` sections - any digits, `CODE1001:` included - are recognised in the separator-line format; anything
else in a section position is not a section. That is also why a standalone
`---` after a code block matters: it stops pasted prose being compiled into
the saved CODE body.

### The heading form, and older JSON pages

The separator-line document above is the canonical format and the one
the editor writes, but a saved file may also use heading sections:

```text
=== TITLE ===
Reading list
=== HTML ===
<h1>[% title %]</h1>
```

One line beginning `=== NAME ===` anywhere in the document puts the
whole document in this form, so a separator-line page carrying such a
line in its body is read as headings, not as sections. Detection does
not require the end of the line: `=== TITLE === junk` selects the heading
form and then matches no heading, so such a document can die with no
sections at all, while `===TITLE===` is accepted. An unknown heading
counts as a section for that refusal, so a file holding only
`=== FOO.BAR1 ===` is not refused - it loads as an Untitled empty page. Names are upper
case, and the same names mean the same things: TITLE, ICON, BOOKMARK,
NOTE, STASH, HEAD, HTML and the numbered CODE sections, run in numeric
order. This form alone also accepts `DESCRIPTION` where the separator
form says `NOTE`; where both stand, NOTE wins, even where NOTE is
empty. Text before the first heading is dropped, a repeated heading
replaces the earlier section of that name rather than adding to it, a
name the page model does not know is carried nowhere, and a document
with no headings at all is refused. Saving through the editor or
`d2 page save` writes the canonical separator form back, so the
heading form is a way in, not a second format to maintain. One loss rides on that conversion: a heading-form body may hold a standalone `---` line, which the heading parser keeps, but saving writes separator form, where that line is a section break - on reload the text after it is read as further chunks and can be discarded. Keep standalone `---` lines out of bodies in either form.

Older JSON page files are migrated, not read in place, and the
migration is wider and more destructive than that sounds. Any
case-sensitive `.json` file at the top of the active dashboards root alone - no other layer, no subdirectory - whose top level is a
JSON object is taken as a page, page fields or not: a `weather.json`
holding only `{"temperature":25}` becomes an Untitled page, the
unknown field carried nowhere, and the original is deleted. The
page is rewritten as the canonical instruction file under its `id`,
or the file's base name where it carries none, secured, and the JSON
original removed. An existing page of the same id is overwritten in
place, its content lost, with no prompt and no backup. A file that
does not decode as an object, or whose id is not a valid page id, is
left where it stands, and a symlinked file is not followed. That
migration runs on `d2 init`, before the page, action and serve
commands, and on the web foreground, SSL backend and collector
supervisor starts, so an old runtime converges on one format without a
conversion step of your own - and so, before running any of those
on a dashboards root you have not checked, move or back up unrelated
JSON objects there and resolve any name collision with a page you
mean to keep.

`d2 page save <id>` also accepts a JSON page document on standard
input directly: input opening with a brace, after any whitespace, is
read as JSON, anything else as instruction text, and the id on the
command line wins over any `id` inside it. Either way the canonical
form is what is written, and that is lossy by design: only what the
canonical document carries survives - title, icon, head, bookmark,
note, stash, HTML body and CODE blocks. Actions, permissions, tags,
inputs, mode and the rest of a JSON page object are not written into a
saved page, in the migration or in the save. Actions belong on a
provider in `config.json`; see [Pages](Pages).

Rules that bite:

- Template Toolkit includes are skill-aware: `[% INCLUDE "fragment.tt" %]`
  beside a skill dashboard, or an explicit
  `[% INCLUDE "skills/foobar/dashboards/fragment.tt" %]`; normal bookmarks
  resolve includes from their layered dashboards roots.
- Any Template Toolkit failure in `HTML:` or a shared `nav/*.tt` fragment -
  syntax, a missing include, a method or eval that died inside it - shows a visible `runtime-error` block instead of leaking raw `[% ... %]`
  source.
- The `Ajax` helper in a CODE block requires `jvar`, and should name its
  file: `Ajax( jvar => 'window.x', file => 'name.json', ... )` stores a
  stable saved handler (see
  [HTTP and API Routes](HTTP-API)), where the page source is saved or
  skill and the page carries an id. The URL depends on the source: a
  saved page gets `/ajax/name.json?type=text`, while a skill page
  is prefixed with the skill name - a skill named `foo` gets
  `/ajax/foo/name.json?type=text`, not `/ajax/name.json`. The one
  exception, for a skill page only, is a custom ajax route that
  targets that handler file itself: then the helper uses that
  route's path instead, with no `type` query added. A custom page
  route does not change the Ajax URL, and a saved page is never
  rerouted at all: the helper looks routes up only where a skill
  name stands, so a saved page keeps `/ajax/name.json?type=text`
  even where a root custom route targets its handler. With `data => { ... }` the supplied
  `code` is rendered as a template first. Omitting `code` only builds the
  URL for `dashboards/ajax/name`; nothing checks a handler exists there,
  so a missing one fails when the browser calls it, not when the page
  renders.
- Browser helpers on the page: `fetch_value(url, target, options, formatter)`,
  `stream_value(...)` and `stream_data(...)`, plus the bundled
  `/js/jquery.js` and `/js/websocket.js`. jQuery is bundled, not
  auto-loaded: a page that wants it includes it itself.
  `websocket.js` is auto-loaded in the top chrome whenever indicators
  are not disabled, so a page need not include it in that case; with
  indicators disabled the chrome emits no such script.
- A saved bookmark whose raw content is not a document is read as a
  target, not only a redirect: an HTTP(S) URL or a scheme-relative
  `//host/path` redirects, a local token URL is resolved in place where
  its check passes, and an internal path is dispatched inside the server
  as a GET with the request parameters merged over the target's own. See
  [HTTP and API Routes](HTTP-API).

Commands, as the Pages guide gives them. `page save` reads the
document from standard input, and `page show` needs an id:

```sh
d2 page new sample "Sample Page"
d2 page new sample "Sample Page" | d2 page save sample
d2 page list
d2 page show sample
d2 page render sample
d2 page urls sample
d2 page source sample
d2 page show sample | d2 page encode | d2 page decode
d2 action run system-status paths
```

`d2 page render` runs the same code blocks and Template Toolkit as the
browser, but it is not the same preparation: the browser merges request
parameters and a request context in first and passes a provider page as
saved, while the command line passes empty parameters and the page's own
source kind, or transient for a file or standard input, and prints no
chrome and no navigation. A page that reads a request parameter or the
request context renders differently in the two places.

## Collectors

Collectors are declared in `config/config.json` under `collectors`.
`d2 config init` creates that file as `{}` if missing and seeds nothing.
The smallest useful config is one collector printing a line every minute:

```json
{
  "collectors": [
    {
      "command": "printf 'example collector output\\n'",
      "cwd": "home",
      "interval": 60,
      "name": "example.collector"
    }
  ]
}
```

| Field | Meaning |
| --- | --- |
| `name` | The collector name. Skill collectors are qualified with the repo name, so `status` in a skill becomes `example-skill.status`. |
| `command` | A shell command string: on POSIX `$SHELL` where it is set - bash, zsh or sh with `-c` and no login flag, `pwsh` or `powershell` with PowerShell's `-Command` flags, and anything else, fish included, refused as an unsupported shell rather than worked around. Only an unset or empty `$SHELL` falls back, to the first of bash and zsh on the path, else sh; on Windows a POSIX shell where one is found, Git `sh` on an ordinary install, before PowerShell. |
| `code` | Perl code run directly inside the collector runtime, instead of a shell command. |
| `cwd` | An absolute or relative directory, a built-in accessor such as `home`, a configured `path_aliases` name, or a skill-qualified `Folder.pm` alias such as `collectorpaths.workspace`. Config aliases win over skill aliases. |
| `interval` | Polling interval in seconds. Ticks are anchored to the loop start plus whole intervals on a monotonic clock; missed due times are skipped, never replayed as a catch-up burst. |
| `cron` | A standard five-field local-time expression: minute, hour, day-of-month, month, day-of-week. Numbers, lists, ranges, range steps, `*/step` and case-insensitive month and weekday names. When both day fields are restricted, either match makes the date due. Hourly is `0 */1 * * *`; `* */1 * * *` runs every minute. Malformed expressions are rejected when the loop starts. |
| `schedule` | An explicit mode, for example `"schedule": "cron"`. It takes precedence over inferred scheduling; the list column resolves explicit `schedule` first, then `cron`, then `interval`. |
| `mode` | `singleton` (the default: a due run is skipped while an older run is active) or `multiple`. |
| `multiple` | In multiple mode, how many runs may be in flight. Omitted, the runtime uses 2. |
| `disable` | Read by truth value: `true` or any other non-empty value disables; `false`, `0`, `"false"`, `"no"` and `"off"` keep it enabled. A disabled collector is not started, named starts reject it, a running loop is stopped at the next lifecycle action, and its indicator state is removed. |
| `rotation` / `rotations` | Log transcript retention, applied by the housekeeper. `lines` keeps a trailing line count; `minute(s)`, `hour(s)`, `day(s)`, `week(s)` and `month(s)` keep entries newer than the window. Both cut on entry boundaries. |
| `allow_fast_poll` / `allow_fast_dashboard_poll` | Lifts the 30 second safety floor on collectors whose `command` re-enters `d2` through a shell path. `DEVELOPER_DASHBOARD_MIN_DASHBOARD_COMMAND_INTERVAL_SECONDS` does the same globally. |
| `env` / `environment` | Objects of environment values for the run. The two merge, `environment` winning a clash, and apply to the command or code only. |
| `timeout` / `timeout_ms` | The run timeout in seconds, or in milliseconds. A non-zero `timeout_ms` is preferred when both stand; `timeout_ms: 0` does not override a non-zero `timeout`, it falls through to it, and with neither usable the timeout is 30 seconds. On POSIX the limit is a true millisecond alarm, so `1500` allows a second and a half. On Windows a shell command is held to the millisecond deadline itself, while Perl `code`, where the millisecond alarm is unimplemented, gets a whole-second alarm rounded up, so `1500` allows two seconds there. A timed-out run records exit code 124. |
| `output_format` | A free label copied into the job and status records and read back by nothing. It changes no parsing or display. |
| `indicator` | Display metadata, below. No indicator hash at all means the collector is displayed nowhere: not in the menu, not on the dashboard, not in the prompt. |

The indicator hash:

| Key | Meaning |
| --- | --- |
| `name` | An identity key, never display text. Omitted, the collector name is reused. |
| `label` | Display text. A label equal to the indicator name counts as no label at all. See [Prompt and ps1 Modes](Prompt-Modes) for where a real label shows in full, as one character, or not at all. |
| `icon` | The icon, or a Template Toolkit template such as `[% a %]`: a collector printing `{"a":123}` on stdout renders the live icon `123`, and the rendered icon is kept between runs. |
| `alias` | The configured alias the page status strip prefers, before the icon and then a real label. |
| `page_status_icon` | An explicit page-header status icon. Non-empty, it wins over the run-state circle in every state. |
| `prompt_visible` | `false` keeps the indicator out of the prompt and the page status list. A new indicator with the key unset is visible, but removing the key later keeps a stored `false`, so the indicator stays hidden in both views until the key is set `true`. |
| `priority` | Sort number, lower first, `999` for a new indicator with the key unset; removing the key later keeps the stored priority, so set `999` explicitly to reset it. Ties fall to collector order, then name. |
| `macmenu` | `true` opts the collector into the macOS menu bar item. macOS only; on every other platform it changes nothing. See [Platform Differences](Platform-Differences). |

Status follows the exit code automatically: 0 stores `ok`, any non-zero code
stores `error`. Configured indicators are seeded immediately, so they show
before the first run; before real output a collector appears as missing.

One collector is always present: the built-in `housekeeper`, every 900
seconds, Perl `code` rather than a shell command, clearing stale runtime
state and temp files, rotating transcripts and sweeping expired helper
sessions, and reporting what it scanned and removed, with `held` naming
every aged root it could not attribute or judge and `faults` naming any
stage that faulted, `ok` false. Defining your own
`housekeeper` overrides it and inherits the built-in `code` and `cwd`, so
changing only `interval` or adding `indicator` metadata is enough. Run it on
demand with `d2 housekeeper`.

## Skills

A skill is a Git repository. Use the parts you need; the prepared layout is:

| Path | What it is |
| --- | --- |
| `cli/` | Executable file-based commands (a nested skill may also ship `cli/__init__` as its default command), run as `d2 <repo-name>.<command>`, never installed into PATH. Nested skills extend the dotted form: `skills/foo/skills/bar/cli/baz` is `d2 <repo-name>.foo.bar.baz`. |
| `cli/<command>.d/` | Hook files for a command, run in sorted order before it. Results serialise into `RESULT`, the previous hook into `LAST_RESULT`, oversized payloads spill to `RESULT_FILE` or `LAST_RESULT_FILE`. Later hooks stop only when a hook writes `[[STOP]]` to stderr. Executable `.go` hooks run through `go run`; `.java` hooks compile with `javac` and run through `java`. |
| `lib/` | Perl modules. The layer providing a command or page stands first in `@INC`, so `use DB;` works without a manual library path. `lib/Dashboard.pm` may register Dancer2 routes, settings and hooks on the shared app, loaded once at server startup. `lib/Folder.pm` can provide path aliases. |
| `config/config.json` | Skill-owned JSON, guaranteed to exist, no rich schema imposed, merged into the effective config under `_<repo-name>`. Collectors declared here join the managed fleet under repo-qualified names. |
| `config/api.json` | Optional machine-auth entries for exact saved `/ajax/...` routes owned by the skill. |
| `config/routes.json` | Optional canonical custom paths - see [HTTP and API Routes](HTTP-API). |
| `config/docker/` | Skill-local Docker and Compose files, exposed as `DEVELOPER_DASHBOARD_SKILL_DOCKER_ROOT`. |
| `dashboards/` | Bookmark files in the page format above, `dashboards/index` for `/app/<repo-name>`; `dashboards/ajax/*` handlers and `dashboards/public/js`, `css` and `others` assets. |
| `dashboards/nav/` | Nav fragments, loaded into the skill routes and into the shared strip above normal saved pages. |
| `state/`, `logs/` | Persistent skill-owned state and logs. |
| `skills/` | Nested dependent skills, each its own skill root, reached through longer dotted commands and routes. |
| `.disabled` | Marker file. Its presence disables the skill without deleting it. |
| `.env`, `.env.pl` | Skill environment, including `VERSION=...`. A direct local directory install is accepted only as a checked-out Git repository with `.git/` plus a `.env` declaring `VERSION`. Skill CODE blocks and saved skill Ajax handlers load the skill's root-to-leaf `.env` and `.env.pl`; values are request-local or child-process only and never leak into the web worker. |

Dependency manifests, all optional, each run only when the file really exists
and, for the operating-system ones, only on a matching host family:

| File | Installs |
| --- | --- |
| `aptfile` | Debian-family system packages, missing ones only, through `sudo apt-get install -y`. |
| `apkfile` | Alpine packages, missing ones only, through `apk add --no-cache` (`sudo` for a non-root user). |
| `dnfile` | Fedora packages, missing ones only, through `dnf install -y` (`sudo` for a non-root user). |
| `wingetfile` | Windows only. Each line is an exact winget package id, not a display name or a search term; each id is installed separately through `winget install --id <id> --exact --accept-package-agreements --accept-source-agreements --disable-interactivity`. Unlike `aptfile`, `apkfile` and `dnfile`, there is no missing-only check first, and a failed id fails the step. Skipped where the file is empty or the host is not Windows. |
| `brewfile` | macOS Homebrew packages, one name per line, through `brew install`. |
| `package.json` | Node dependencies, installed in a private staging workspace and then merged into `$HOME/node_modules`. Only four sections are read, all of them installed: `dependencies`, `devDependencies`, `optionalDependencies` and `peerDependencies`, each name at its stated version, or bare where the version is empty. A dependency name starting with `-` is refused by name, and every other key of the file is ignored. |
| `requirements.txt` | Python dependencies through `python -m pip install --user --requirement requirements.txt`. |
| `cpanfile` | Shared Perl dependencies into `~/perl5`. |
| `cpanfile.local` | Skill-local Perl dependencies into the skill root's own `perl5`. |
| `Makefile` | `make`, then one test step unless `--notest` (`make test` where that target exists, otherwise `make tests` where only that exists, none where neither does), then `make install`, and `make clean` where a `clean` target exists. |
| `dockerfile` | Lower case exactly. Built through `docker build` with the skill root as context, tagged with the lower-cased skill root directory name. A failed build fails the install. |
| `ddfile` | Dependent skills, installed after the package managers. |
| `ddfile.local` | Skill-private dependent skills, into the owning skill's own `skills/<repo-name>/` tree, separate from the runtime-wide inventory. |

The line manifests, `ddfile`, `ddfile.local`, `aptfile`, `apkfile`,
`dnfile`, `wingetfile` and `brewfile`, share one line rule: one entry
per line, surrounding whitespace trimmed, blank lines and lines
starting with `#` skipped, order kept. There is no inline comment
and no quoting, so a `#` inside an entry is part of the entry. A
ddfile entry is a skill source exactly as `d2 skills install` takes
one, a repository or a local checkout; no branch or version suffix
is read from the line.

The automatic order in the Skills guide is aptfile, apkfile, dnfile,
wingetfile, brewfile, package.json, requirements.txt, cpanfile,
cpanfile.local, Makefile, dockerfile, ddfile, ddfile.local. The explicit
`d2 skills install --ddfile` handles the deferred ddfile then ddfile.local
pass from the current directory separately.

Installed skills live isolated under the active layers, for example
`~/.developer-dashboard/skills/<repo-name>/`; nothing is merged into the
normal runtime folders. A same-named deeper skill layers over the home base
rather than flattening it, and the deepest layer wins each file or config
key. The long-form authoring reference ships as the
`Developer::Dashboard::SKILLS` POD, indexed in [API Reference](API-Reference).
