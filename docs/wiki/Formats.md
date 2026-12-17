<!-- verified-at: 413db3b919bfe2d4adf488d94d43397033caefbd -->
# Format Reference: Pages, Collectors and Skills

The three file formats you write by hand, in one place. The guides carry the
behaviour around them: [Pages](Pages), [Collectors](Collectors) and
[Skills](Skills).

## Page documents

A bookmark is one plain-text file per page inside the dashboards folder:
`dashboards/<id>` under a runtime layer, the file name being the page id
itself with no suffix added, so `dashboards/hello` is the page `hello` at
`/app/hello`. A skill carries its own bookmarks at
`<skill>/dashboards/<id>`, `DEVELOPER_DASHBOARD_BOOKMARKS` moves the
runtime root, layered roots are searched in order with the first file of
an id winning, and saving writes the active root. Beside the pages,
`dashboards/nav/<name>.tt` holds navigation fragments and
`dashboards/ajax/` saved Ajax handlers; those are not pages.

The document is plain text in the original separator-line format:
directive headers such as `TITLE:`, each section separated by the long
separator line. A standalone `---` line also works as a section break. The
browser editor shows one block per section and recomposes the same canonical
source on save, so the file format and the editor never diverge; pressing
Tab in a block seeds the next section in the sequence TITLE, BOOKMARK, NOTE,
STASH, HTML, CODE1, CODE2 - Tab never creates a HEAD block.

One whole file, `dashboards/hello`, in the order saving emits it - TITLE,
ICON, HEAD, BOOKMARK, NOTE, STASH, HTML, then the CODE blocks, any section
but the ones you need left out:

```text
TITLE: Hello
:--------------------------------------------------------------------------------:
ICON: fa-code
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
Saving writes those same fields back as the same sections. A provider
`page` object in `config.json` is that same document given as an object
instead of a file, which is why its icon, head and code blocks stand in
`meta` there; the bookmark file stays the hand-written home of a page you
mean to keep and edit. See [Configuration Reference](Configuration-Reference).

Sections are emitted in this order:

| Section | Purpose |
| --- | --- |
| `TITLE:` | The page title. It populates only the HTML `<title>` element, and Template Toolkit exposes it as `title`, so `[% title %]` in `HTML:` shows it in the body if you want it there. A page with no title is `Untitled`. |
| `ICON:` | The page icon. Shown in the editor rail; ICON, BOOKMARK and NOTE appear in the rail only on a first run. |
| `HEAD:` | Trusted raw HTML inserted inside the rendered document's `<head>` - browser title and meta information. Never place untrusted or user-supplied text there. Most first pages can leave it out, and it is added from the section list, never seeded by Tab. |
| `BOOKMARK:` | The saved id. Posting a document with `BOOKMARK: some-id` through the root editor saves it so `/app/some-id` resolves immediately. |
| `NOTE:` | The page description. |
| `STASH:` | Page state as data. Template Toolkit reads it as `[% stash.foo %]`. Either a JSON object or the older Perl-like `key => value` literal form; the older form is read as data only - nested hashes, arrays, strings, numbers and undef, with no variables, operators or subroutine calls, so nothing in a STASH can execute. A STASH that does not decode to a hash is an empty stash. |
| `HTML:` | The main content visitors see, rendered as Template Toolkit. Raw placeholders such as `[% title %]` are preserved in edit and source views, not baked into rendered values. |
| `CODE0:`, `CODE1:`, ... `CODE<n>:` | Perl blocks, `CODE` followed by any digits with no cap at 1000 in either parser, run in numeric order (so `CODE2` runs before `CODE10`), against one shared stash. That guarantee covers every suffix Perl can represent exactly as a number: the comparison is Perl numeric, so two enormous suffixes past that exact range can compare equal and run in unspecified relative order. Equal suffixes tie at ordinary sizes too: `CODE1` and `CODE01` are both accepted, both compare as 1, and there is no tie-breaker, so their relative order is unspecified - use one spelling per number. The editor rail is narrower than the parsers: its fixed list ends at `CODE1` and it then adds only the unpadded `CODE2`-upward sections already on the page, `CODE1001` included, so `CODE0` and zero-padded spellings never appear there, and a page whose only code section is `CODE01:` still shows `CODE1` as missing - rename the padded section to its unpadded spelling rather than hand-adding an unpadded block for the same number, which would create that tie. A huge suffix has an editor cost as well: the parsers accept `CODE1000000000`, but as built the editor scans section numbers up to the highest suffix on the page in two loops, so opening such a page in the editor can make it unusable. Keep suffixes ordinary, distinct in value, and the order is exact. Earlier CODE blocks run before Template Toolkit rendering, so a block returning a hash can feed `[% stash.a %]` in the body; returned hashes merge into stash, returned hash and array values are also dumped into the runtime output area, printed STDOUT becomes visible runtime output and STDERR visible error output. The `hide` helper suppresses a block's return value without discarding what it already printed. |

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

One line of the form `=== NAME ===` anywhere in the document puts the
whole document in this form, so a separator-line page carrying such a
line in its body is read as headings, not as sections. Names are upper
case, and the same names mean the same things: TITLE, ICON, BOOKMARK,
NOTE, STASH, HEAD, HTML and the numbered CODE sections, run in numeric
order. This form alone also accepts `DESCRIPTION` where the separator
form says `NOTE`; where both stand, NOTE wins, even where NOTE is
empty. Text before the first heading is dropped, a repeated heading
replaces the earlier section of that name rather than adding to it, a
name the page model does not know is carried nowhere, and a document
with no sections at all is refused. Saving through the editor or
`d2 page save` writes the canonical separator form back, so the
heading form is a way in, not a second format to maintain.

Older JSON page files are migrated, not read in place, and the
migration is wider and more destructive than that sounds. Any
`.json` file at the top of the dashboards root whose top level is a
JSON object is taken as a page, page fields or not: a `weather.json`
holding only `{"temperature":25}` becomes an Untitled page, the
unknown field carried nowhere, and the original is deleted. The
page is rewritten as the canonical instruction file under its `id`,
or the file's base name where it carries none, secured, and the JSON
original removed. An existing page of the same id is overwritten in
place, its content lost, with no prompt and no backup. A file that
does not decode as an object, or whose id is not a valid page id, is
left where it stands, and a symlinked file is not followed. That
migration runs on `d2 init` and before the page, action and serve
commands, so an old runtime converges on one format without a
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
- A Template Toolkit syntax error in `HTML:` or a shared `nav/*.tt` fragment
  shows a visible `runtime-error` block instead of leaking raw `[% ... %]`
  source.
- The `Ajax` helper in a CODE block should name its file:
  `Ajax( file => 'name.json', ... )` stores a stable saved handler at
  `/ajax/name.json` (see [HTTP and API Routes](HTTP-API)). With
  `data => { ... }` the supplied `code` is rendered as a template first.
  Omitting `code` targets the existing executable at `dashboards/ajax/name`.
- Browser helpers on the page: `fetch_value(url, target, options, formatter)`,
  `stream_value(...)` and `stream_data(...)`, plus the bundled
  `/js/jquery.js` and `/js/websocket.js`.
- A saved bookmark whose raw content is just an HTTP(S) URL is a redirect
  bookmark, not a document - see [HTTP and API Routes](HTTP-API).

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

`d2 page render` uses the same runtime preparation as the browser
route, Template Toolkit included.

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
| `command` | A shell command string through the native platform shell: `sh -lc` on Unix-like systems, PowerShell on Windows. |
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
| `timeout` / `timeout_ms` | The run timeout in seconds, or in milliseconds. A non-zero `timeout_ms` is preferred when both stand; `timeout_ms: 0` does not override a non-zero `timeout`, it falls through to it, and with neither usable the timeout is 30 seconds. On POSIX the limit is a whole-second alarm rounded up, so `timeout_ms: 1500` allows two seconds; a Windows shell command is held to the millisecond deadline itself. A timed-out run records exit code 124. |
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
state and temp files and rotating transcripts. Defining your own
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
