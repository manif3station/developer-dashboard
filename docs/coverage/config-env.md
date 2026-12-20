# Configuration and environment: the unit list (issue 555, AC2)

The named denominator for the configuration and environment surface,
enumerated from code at master
413db3b919bfe2d4adf488d94d43397033caefbd and re-derived and rechecked
against master cdf579729e1ebc447b4efce60ac4f194222feaa3 (17 Dec 2026;
the commits between add no configuration key or environment name in
this surface, and the one behaviour change they carry here, the
millisecond collector timeout, is stated in the reference). This
file is the list, not the reference: what each supported unit means
stands in docs/wiki/Configuration-Reference.md and
docs/wiki/Environment-Variables.md. Maintainer names - CI, test
seams, internal program-to-itself names - are named here and
excluded from the wiki by ruling; t/1166 pins that no CI or
test-seam name stands on a wiki page, so this list lives outside
docs/wiki/ on purpose.

## Counting rules

Recorded rulings, applied to every class alike (issue 588). An
earlier draft of this file stated the first rule and then broke it
for aliases, rotation, actions, typed routes and the bookmark
document fields, so its 159 did not reproduce. The total below is
re-derived under these rules, not patched.

- A supported config unit is one named key or directive at one
  position that user or operator authored input can set and code
  reads, validates or copies by that explicit name from that input.
  Per position, with no shared-schema exception: a schema reused at
  two positions counts at both (`rotation` and `rotations` children,
  `providers[].actions[]` and `page.actions[]`, path and file alias
  metadata, the five typed route kinds and their children, and the
  bookmark fields both as file sections and as `page.meta` keys).
  Containers count. A named-map or other pattern counts once per
  position, in every class (`path_aliases.<name>`,
  `docker.services.<name>`, `compose:services.<name>`, `CODE<n>`).
  Synonyms count separately (`env` and `environment`, `rotation`
  and `rotations`, `disabled` and `_disabled`, singular and plural
  rotation windows). Whole-hash carry is not a read: a key no code
  names when reading the authored input (`actions[].label`, carried
  only because the whole action hash is serialised) is named inert,
  not counted, while a key copied by name and acted on by nothing
  (`collectors[].output_format`, page `tags`, `inputs`,
  `source_version`) counts and is stated inert in the reference.
  Program-generated names are not authored units: the cumulative
  `<prefix>_<KEY>` alias and the include landing pattern
  `<NS>__<KEY>` are named below, not counted.
- Files, marker files and file forms are listed, not counted as
  keys. The two are never mixed silently.
- Program-written state, auth records, HTTP parameters and headers,
  PSGI keys, Perl and JS API arguments and accessor values are
  boundary: named, not counted. `page.meta` counts as a container;
  `meta.source_kind`, overwritten by the resolver, does not.
  `_<name>` at the top level is not supported core: skill fragments
  merge in under that shape, but a hand-written `_<anything>` is
  read the same way, so it stands under injection below.
- Effective but unsupported injection is counted separately, never
  folded into the supported total, and a name with no consumer on
  the path in question is not called effective. Inert injection
  names are named, not counted in the injection lists; that scope is
  injection only, and does not remove the supported keys above that
  code copies by name and acts on by nothing, which count.
- Environment: product is user, operator, hook, skill, install or
  build facing, and a name the program only provides to its own
  children or overwrites before use is not a supported setting;
  standard is OS or third-party names, split into read (own code
  reads or tests the value) and set (own code assigns it in the
  process environment, a child environment, a generated bootstrap
  or installer, or a command prefix); the empty-clearing shell
  idioms `CDPATH=` and `IFS=` are shell syntax, named and excluded;
  shell variables that are never environment (`BASH_VERSION`,
  `BASH_SOURCE`) and Docker build arguments (`DIST_VERSION`) are
  likewise named and excluded. Internal is the program talking to
  itself; a test seam is read in product code but shown to exist
  for tests; CI is Jenkins, integration and repository tooling.
  The set boundary follows the class of the code assigning the name,
  not assignment alone: a name assigned only by repository tooling or
  integration (for example `GIT_INDEX_FILE` in the wiki sync script,
  and the container `-e` names) stands in CI only, while a name the
  installer itself sets, such as `LC_ALL` for its sorts, stands in
  third-party set.
  Third-party implicit environment (Dancer2, Plack, Compose, cpanm,
  git, tmux) is excluded unless own code names it. User keys in
  .env, STASH, state, docker env objects and skill config are
  patterns, not names. Class totals are not unique names: read and
  set overlap, and `USERNAME` stands both as a standard read and as
  a container `-e` name in CI.
- No total in this file rests on an earlier draft. Where an earlier
  count is mentioned it is history, not evidence; every list below
  stands in full so the count can be re-run from this file and the
  source.

## Totals

| Class | Units |
| --- | --- |
| Core config | 26 |
| Docker and Compose | 17 |
| Collectors and indicators | 55 |
| Providers, page object, actions, permissions | 46 |
| Aliases, api.json, routes.json flat and typed | 43 |
| Manifests, env files, saved page directives | 20 |
| Supported config total | 207 |
| Injection, top-level `_<name>` (unsupported) | 1 pattern |
| Injection, provider runtime meta (unsupported) | 6 with a consumer, 6 more named with none on a provider path |
| Injection, indicator spread (unsupported) | 8 named, effects stated per key, plus `stopped_at` inert |
| Product environment, supported | 72, plus `_PORT` effective if exported, unsupported |
| Standard and third-party environment read | 39 |
| Third-party environment set | 28 (12 of them also read) |
| Internal environment (named-excluded) | 22 |
| Test seams in product code (named-excluded) | 10 |
| CI, integration and tooling (named-excluded) | 50 |

26 + 17 + 55 + 46 + 43 + 20 = 207. The movement from the earlier
159 is the rules applied, not new surface found in the main: per
position for rotation children (+11), page actions (+9), alias
metadata (+3), typed route children (+16) and the bookmark
`page.meta` fields (+5); Docker named-map patterns (+4); flat
routes `version` (+1); `env->include` in place of the generated
`<skill>_VERSION` (no net change); and `_<name>` out of supported
core into injection (-1).

207 is the count of the lists below, not yet a rule-proven total, and
must not be quoted as one. Two pattern questions stand unruled: the
four `package.json` dependency name patterns, whose names own code
reads and validates at four positions (+4, a strict 211), and the
`.env` key pattern, parsed and validated for every key (+1 more,
212, if it is ruled a config unit). User-keyed whole-hash maps
(collector, docker and action env objects, state, STASH) are treated
here as whole-hash carry, not pattern units, and that application
also wants the same ruling in terms. One recount follows the ruling.

## Core config, 26

Top level 9, web 10, watchdog 3, claude 4. The merged view also
carries `_<name>` skill fragments; hand-written, that pattern is
injection, below, not core.

1. `collectors`
2. `providers`
3. `path_aliases`
4. `file_aliases`
5. `web`
6. `indicators`
7. `docker`
8. `claude`
9. `watchdog`
10. `web.host`
11. `web.port`
12. `web.websocket_port`
13. `web.workers`
14. `web.ssl`
15. `web.no_editor`
16. `web.ssl_subject_alt_names`
17. `web.ssl_validity_days`
18. `web.ssl_warn_days`
19. `web.no_indicators`
20. `watchdog.restart_limit`
21. `watchdog.restart_window_seconds`
22. `watchdog.stall_grace_seconds`
23. `claude.api_key`
24. `claude.default_model`
25. `claude.base_url`
26. `claude.max_tokens`

## Docker and Compose, 17

15 config.json units (the named-map patterns included, as in every
class: names are read and, for Compose services, validated in
DockerCompose.pm) plus `services` and its `<name>` pattern, the one
Compose YAML key own code parses. Markers, not keys: compose.yml,
development.compose.yml, disabled.yml, develop.yml, and the base
candidates compose.yml, compose.yaml, docker-compose.yml,
docker-compose.yaml.

1. `docker.files`
2. `docker.project_overlays`
3. `docker.env`
4. `docker.services`
5. `docker.services.<name>`
6. `docker.services.<name>.files`
7. `docker.addons`
8. `docker.addons.<name>`
9. `docker.addons.<name>.files`
10. `docker.addons.<name>.modes`
11. `docker.addons.<name>.env`
12. `docker.modes`
13. `docker.modes.<name>`
14. `docker.modes.<name>.files`
15. `docker.modes.<name>.env`
16. `compose:services`
17. `compose:services.<name>`

## Collectors and indicators, 55

collectors[] 20, rotation children 11 at each of `rotation` and
`rotations` (Housekeeper.pm merges the two objects, `rotations`
winning a clash; per position, both count), indicator 8,
indicators[] 5.

1. `collectors[].name`
2. `collectors[].command`
3. `collectors[].code`
4. `collectors[].cwd`
5. `collectors[].interval`
6. `collectors[].cron`
7. `collectors[].schedule`
8. `collectors[].mode`
9. `collectors[].multiple`
10. `collectors[].disable`
11. `collectors[].allow_fast_poll`
12. `collectors[].allow_fast_dashboard_poll`
13. `collectors[].rotation`
14. `collectors[].rotations`
15. `collectors[].indicator`
16. `collectors[].env`
17. `collectors[].environment`
18. `collectors[].timeout`
19. `collectors[].timeout_ms`
20. `collectors[].output_format`
21. `collectors[].rotation.lines`
22. `collectors[].rotation.minute`
23. `collectors[].rotation.minutes`
24. `collectors[].rotation.hour`
25. `collectors[].rotation.hours`
26. `collectors[].rotation.day`
27. `collectors[].rotation.days`
28. `collectors[].rotation.week`
29. `collectors[].rotation.weeks`
30. `collectors[].rotation.month`
31. `collectors[].rotation.months`
32. `collectors[].rotations.lines`
33. `collectors[].rotations.minute`
34. `collectors[].rotations.minutes`
35. `collectors[].rotations.hour`
36. `collectors[].rotations.hours`
37. `collectors[].rotations.day`
38. `collectors[].rotations.days`
39. `collectors[].rotations.week`
40. `collectors[].rotations.weeks`
41. `collectors[].rotations.month`
42. `collectors[].rotations.months`
43. `indicator.name`
44. `indicator.label`
45. `indicator.icon`
46. `indicator.macmenu`
47. `indicator.alias`
48. `indicator.page_status_icon`
49. `indicator.prompt_visible`
50. `indicator.priority`
51. `indicators[].name`
52. `indicators[].indicator`
53. `indicators[].indicator.macos`
54. `indicators[].indicator.windows`
55. `indicators[].indicator.ubuntu`

## Providers, page object, actions, permissions, 46

providers[] 8, page object 13, the bookmark document fields in
`page.meta` 5, actions[] 9 at each of `providers[].actions` and
`page.actions` (per position, both count), permissions 2.
`actions[].label` is named in the reference and not counted here,
on the explicit-name rule above: the two built-ins write one, and a
configured one is serialised only because the whole action hash is
carried into the payload and the page hash; no code reads it by
name from the authored input, and nothing reads it back.
`collectors[].output_format`, page `tags`, `inputs` and
`source_version` do count: code copies each by name, and the
reference says plainly that nothing acts on them.

1. `providers[].id`
2. `providers[].kind`
3. `providers[].title`
4. `providers[].description`
5. `providers[].body`
6. `providers[].state`
7. `providers[].actions`
8. `providers[].page`
9. `page.id`
10. `page.title`
11. `page.description`
12. `page.source_version`
13. `page.mode`
14. `page.tags`
15. `page.inputs`
16. `page.state`
17. `page.layout`
18. `page.layout.body`
19. `page.actions`
20. `page.permissions`
21. `page.meta`
22. `page.meta.icon`
23. `page.meta.head`
24. `page.meta.codes`
25. `page.meta.codes[].id`
26. `page.meta.codes[].body`
27. `providers[].actions[].id`
28. `providers[].actions[].kind`
29. `providers[].actions[].builtin`
30. `providers[].actions[].command`
31. `providers[].actions[].cwd`
32. `providers[].actions[].env`
33. `providers[].actions[].timeout_ms`
34. `providers[].actions[].background`
35. `providers[].actions[].safe`
36. `page.actions[].id`
37. `page.actions[].kind`
38. `page.actions[].builtin`
39. `page.actions[].command`
40. `page.actions[].cwd`
41. `page.actions[].env`
42. `page.actions[].timeout_ms`
43. `page.actions[].background`
44. `page.actions[].safe`
45. `permissions.allow_untrusted_actions`
46. `permissions.trusted_actions`

## Aliases, api.json and routes.json, 43

Aliases 8 (path and file aliases are separate registries, each
reading its own `path`, `create` and `mode` metadata, so per
position both kinds count in full), api.json 5, flat routes 4,
typed routes 26. Typed: SkillDispatcher.pm, refusing to mix with
flat in one file; `version` is optional typed - no version, and an
empty object, both load - and where it stands it must be 1; flat
`version` is a real accepted key, accepted and ignored at any
value, and counts. Aliases exist only typed; typed refuses `type`
only for app (the key is read and validated there, so it counts at
that position too), flat for app, js and css. The five kinds are
five named sections, so their children are five positions each,
never one `<kind>` pattern beside five sections.

1. `path_aliases.<name>`
2. `path_aliases.<name>.path`
3. `path_aliases.<name>.create`
4. `path_aliases.<name>.mode`
5. `file_aliases.<name>`
6. `file_aliases.<name>.path`
7. `file_aliases.<name>.create`
8. `file_aliases.<name>.mode`
9. `api:<client-name>`
10. `<client>.secret`
11. `<client>.ajax`
12. `<client>.disabled`
13. `<client>._disabled`
14. `routes-flat:version`
15. `routes-flat:/<custom-path>`
16. `<path>.to`
17. `<path>.type`
18. `routes-typed:version`
19. `routes-typed:app`
20. `routes-typed:ajax`
21. `routes-typed:js`
22. `routes-typed:css`
23. `routes-typed:others`
24. `app.<target>`
25. `app.<target>.path`
26. `app.<target>.aliases`
27. `app.<target>.type`
28. `ajax.<target>`
29. `ajax.<target>.path`
30. `ajax.<target>.aliases`
31. `ajax.<target>.type`
32. `js.<target>`
33. `js.<target>.path`
34. `js.<target>.aliases`
35. `js.<target>.type`
36. `css.<target>`
37. `css.<target>.path`
38. `css.<target>.aliases`
39. `css.<target>.type`
40. `others.<target>`
41. `others.<target>.path`
42. `others.<target>.aliases`
43. `others.<target>.type`

## Manifests, env files and saved page directives, 20

VERSION and the include directive at its two positions 3,
package.json 4, Makefile named targets 4 (default target also run,
unnamed), saved page 9 including DESCRIPTION (heading form only)
and CODE<n> with no 1000 cap in either parser. Not authored units,
named here so nothing is dropped: `<prefix>_<KEY>`, the cumulative
alias EnvLoader.pm generates for ANY key a deeper prefixed skill
layer overwrites (VERSION is only the usual example; a key first
set by the root, unprefixed layer gets no alias and is silently
replaced), and `<NS>__<KEY>`, where an include's values land.

1. `VERSION`
2. `#include<skill.path[.*]>`
3. `env->include` in .env.pl
4. `package.json:dependencies`
5. `package.json:devDependencies`
6. `package.json:optionalDependencies`
7. `package.json:peerDependencies`
8. `Makefile:test`
9. `Makefile:tests`
10. `Makefile:install`
11. `Makefile:clean`
12. `page:TITLE`
13. `page:ICON`
14. `page:HEAD`
15. `page:BOOKMARK`
16. `page:NOTE`
17. `page:DESCRIPTION`
18. `page:STASH`
19. `page:HTML`
20. `page:CODE<n>`

Configuration, manifest and marker files, listed not counted:
config/config.json, config/api.json, config/routes.json,
.developer-dashboard.json (the repo-local file at the project root,
merged over the global view, so it wins), aptfile, apkfile, dnfile,
wingetfile, brewfile, package.json, requirements.txt, cpanfile,
cpanfile.local, Makefile, dockerfile (lower case), ddfile,
ddfile.local, go.mod, config/pom.xml, .disabled, .env, .env.pl,
.gitignore (the first candidate), and the .gitiignore compatibility
spelling (that spelling is the code's own, not a typo in this list:
the skill manager honours an existing .gitiignore where no
.gitignore stands, and .gitignore wins where both do). Env file
forms, as EnvLoader.pm reads them: `# include <skill.path>` and
`<skill.path.*>` landing as `<NS>__<KEY>`, `env->include` in
.env.pl; whole-line `#` and `//` comments, and a block comment only
where `/*` starts the trimmed line; a leading `~` only alone or
before `/` and only where HOME stands; `$NAME`, plain `${NAME}` and
`${Func()}`, and `${NAME:-default}` and `${Func():-default}`; no
`export` prefix (such a line dies by file and line); quotes are not
stripped, so a quoted value keeps its quotes; PERL5LIB special
merge.

## Bookmark document fields in page.meta, counted above, not injection

These are the bookmark files inside the dashboards folder, and they
are not to be changed. A bookmark is one plain-text file per page at
`dashboards/<id>` under a runtime layer (a skill carries its own at
`<skill>/dashboards/<id>`; `DEVELOPER_DASHBOARD_BOOKMARKS` overrides
the dashboards roots alone, collapsing the layered saved dashboards
to one created directory - it moves no runtime root, skill roots
remain, and saved Ajax still stands under the runtime root). The
file name is normally the page id, with no suffix added, but the
three are not forced to agree: a differing `BOOKMARK:` in a saved
file wins on load, a named editor POST saves that other id, skill
loading discards `BOOKMARK:` and forces the skill or skill/route
id, and `d2 page save` forces the command-line id. Ids may be nested
and dotted and are found recursively; validation strips whitespace,
a leading `/app/` and slashes and rejects empty, dot, parent and
drive components; symlinked pages are refused and unlisted.
`dashboards/nav/`, `dashboards/ajax/` and `public/` are roles, not
storage exclusions: listing tries every regular contained
non-symlink file recursively, a raw nav fragment is wrapped as a
page document, and a direct saved id under any of them is not
rejected. Layered roots are searched deepest first; saving always
writes the deepest active root, so editing an inherited page
shadows it, and a skill editor POST is not saved at all.

The canonical form is `NAME: body` sections separated by the long
separator line; a single section needs no separator, names are case
insensitive with whitespace allowed before the colon, the exact
separator splits anywhere, a standalone `---` (whitespace allowed)
also breaks, and unknown, malformed and prose chunks are silently
dropped with repeats last-wins - so a separator inside HTML, HEAD,
STASH or CODE splits that body. A heading form, `=== NAME ===`, is
read too: detection does not require end of line, so
`=== TITLE === junk` selects the heading form and can then die with
no sections, `===TITLE===` is accepted, and an unknown heading
counts as a section, so a file holding only `=== FOO.BAR1 ===`
loads as an Untitled empty page. The sections are TITLE, ICON,
HEAD, BOOKMARK, NOTE (DESCRIPTION in the heading form only), STASH,
HTML and CODE<n>. PageDocument from_instruction parses that file
into the one page document: ICON lands as `meta.icon`, HEAD as
`meta.head`, and each CODE<n> as one `meta.codes` entry carrying
its `id` and Perl `body`, in numeric order. Per position, the five
hash names count in the supported total above beside the file
sections, exactly as `page.id` and the rest already did.

Saving is not a round trip, and file, editor and document can
diverge. Canonical saving always emits TITLE and STASH (STASH even
empty), drops empty ICON, HEAD, BOOKMARK, NOTE and HTML, keeps an
empty valid CODE, turns DESCRIPTION into NOTE, and loses case,
heading form, `---`, unknown sections, earlier duplicates, prose,
spacing, tags, inputs, actions, permissions, mode, source_version
and other meta; a body carrying the separator, a standalone `---`
or a heading-detection line does not survive. Three parsers stand:
the product parser above; the editor JavaScript, which splits on
whole-line separators or `---`, keeps unknown and duplicate chunks
and reads a heading document as one chunk, then composes trimmed
raw blocks; and the rail, which reads only the colon-dashes-colon
whole line, no `---` and no headings. The server canonicalises a
saved page, so what the editor showed and what lands can differ.
The full account, Tab and rail order included, stands in
docs/wiki/Formats.md.

File forms beside the nine directives, listed not counted: raw URL
files (HTTP(S), scheme-relative, a local token, or an internal path
dispatched), raw nav fragments, heading unknown-section acceptance,
case-insensitive names, single-section files, nested ids, skill id
replacement, and the program-written `meta.source_format` values
modern, legacy, raw-nav-tt and raw-url.

`providers[].page` in config.json is that same page document given
as an object instead of a file - from_hash builds it - but the same
container is not the same grammar. Nothing validates, sorts or
normalises it: code blocks run in array order, the runtime never
reads a block `id`, so out-of-order, duplicate, unnumbered or any-id
blocks run, and a canonical save silently drops non-object entries
and ids not matching `CODE` plus digits. The page id is not forced
to the matched provider id either: a missing or different `page.id`
stands and affects routes, actions and Ajax. The resolver
overwrites `meta.source_kind`; beyond it, the web path overwrites
`meta.request_context`, prepare_page overwrites the runtime outputs
and errors, and rendering appends errors. Defaults are split: only
`id`, `title`, `description`, `source_version` and `mode` keep an
empty string or a zero; `tags`, `inputs`, `state`, `layout`,
`actions`, `permissions` and `meta` replace an empty string or a
zero with an empty array or object, as built. A truthy wrong type is
retained, unknown top-level keys are dropped while unknown meta,
layout and state keys can remain, and a truthy non-object `meta`
can break the resolver. A provider `body` carries no directives,
but it is Template Toolkit with EVAL_PERL on and an eval helper, so
template code in it executes. The hand-written home of a page you
mean to keep and edit is still its bookmark file in dashboards/.

1. `page.meta.codes`
2. `page.meta.codes[].body`
3. `page.meta.codes[].id`
4. `page.meta.head`
5. `page.meta.icon`

## Injection: top-level `_<name>`, unsupported

Skill fragments merge into the merged view as `_<skill-name>`, and
the menu projection reads every `_<anything>` object's collectors
as skill collectors (SystemMenu.pm). A global file's own `_<name>`
merges first and the repo-local file merges on top, so a
hand-written `_foo` in config injects menu collectors and can
override a real skill's fragment. Effective, unsupported, and no
longer called a container no one writes by hand.

## Injection: provider runtime meta, unsupported

The rest of `page.meta` is the runtime's own space, passed through
whole because from_hash takes the whole hash. Six names have a
consumer on some provider path, each narrower than an earlier draft
of this file claimed; none is validated as configuration.

1. `meta.edit_route` - can appear in the page chrome
2. `meta.source_route` - the same; any one truthy route key replaces
   all the route defaults, the missing ones becoming empty
3. `meta.skill_path` - genuinely read: include roots, code library
   roots, skill environment
4. `meta.skill_layers` - genuinely read, the same paths
5. `meta.skill_route_id` - only suppresses navigation where it
   begins `nav/`
6. `meta.request_context` - overwritten on the web paths; on the
   command-line path it can supply the current page

No consumer on a normal provider path, named so none is claimed
effective: `meta.raw_instruction` (no provider route reads it),
`meta.render_route` (provider rendering forces render mode, the
Play link is suppressed there, and render_html ignores the page
URL), `meta.form_action` (editor only, unreachable for a
provider-only page), `meta.skill_name` (read only where the source
is exactly skill; a provider passes saved on the web and provider
on the command line), and `meta.source_format` and `meta.raw_url`.
The whole page hash stands in Template Toolkit, so a template can
print `page.meta.<anything>`; template-visible is not a control,
and it is why no name here is called wholly inert either.
`runtime_outputs` and `runtime_errors` are overwritten by
prepare_page.

## Injection: indicator spread, 8 named, unsupported

IndicatorStore spreads the whole indicator object into the stored
record. The effects, per key, as the store and runner actually
behave. A sync writes only where its fixed comparison list says a
write is needed, and that list holds none of these keys, so
injection alone never lands on a sync, and a `macmenu` or `stale`
change alone does not re-sync either. Where a write does happen, an
existing live value replaces the configured one for the preserved
fields under the store lock. A run is the other route: run writes
pass the candidate whole, a configured `updated_at` can persist
past a successful run because the store stamps it only where
absent, and the post-run write deletes all three terminal capture
keys and replaces them only from the committed capture.
`_preserve_existing_fields` is effective injection, not a deleted
name: the store deletes it from the record and then uses it as the
preserve list, so a configured array controls which live fields a
run write preserves (a sync replaces it with its own list).
`write_seq` and `write_domain` are overwritten only where a number
is allocated or an existing one stands; on allocation failure with
no existing number, configured values persist and are read.
`indicator.stopped_at` is not in the list: every `stopped_at` read
is the collector status record, never the indicator record, so a
configured value is spread in and read by nothing. All of it is
state the program writes; unsupported, every key.

1. `indicator.stale`
2. `indicator.updated_at`
3. `indicator.terminal_capture_seq`
4. `indicator.terminal_capture_domain`
5. `indicator.terminal_capture_marker`
6. `indicator._preserve_existing_fields`
7. `indicator.write_seq`
8. `indicator.write_domain`

## Product environment, 72 supported, plus `_PORT` unsupported

The list stands in full below; no earlier table is evidence for it.
It includes `B` and `OB`, set beside WORKSPACE_REF and TICKET_REF in
the same tmux workspace environment hash (CLI/Ticket.pm) and passed
to tmux `-e`: the workspace name and its `origin/` form. Out of
supported, into internal below: DEVELOPER_DASHBOARD_ENV_AUDIT (a
provenance blob the program serialises for its own children and
rehydrates itself, excluded from loaded and child environments),
DEVELOPER_DASHBOARD_WEB_HOST and DEVELOPER_DASHBOARD_WEB_PORT (read
only by app.psgi, where psgi_app binds nothing; elsewhere only
written for children, so provided, never a setting that moves a
listener), and DEVELOPER_DASHBOARD_ENTRYPOINT (overwritten
unconditionally by bin/d2 before dispatch). `_PORT` is not simply
dead: nothing sets it, but Web/App.pm reads it and an exported
`_PORT` changes the legacy local-token redirect today - an
undocumented effective input with no producer, a probable defect,
unsupported, not a setting.

1. `DEVELOPER_DASHBOARD_BOOKMARKS`
2. `DEVELOPER_DASHBOARD_CONFIGS`
3. `DEVELOPER_DASHBOARD_CHECKERS`
4. `DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS`
5. `DEVELOPER_DASHBOARD_CONFIG_OVERLAY`
6. `DEVELOPER_DASHBOARD_PATH_<NAME>`
7. `DEVELOPER_DASHBOARD_FILE_<NAME>`
8. `DEVELOPER_DASHBOARD_PROGRESS`
9. `DEVELOPER_DASHBOARD_MIN_DASHBOARD_COMMAND_INTERVAL_SECONDS`
10. `DEVELOPER_DASHBOARD_RESULT_INLINE_MAX`
11. `DEVELOPER_DASHBOARD_SKILL_INSTALL_TIMEOUT_MS`
12. `DEVELOPER_DASHBOARD_STATE_ROOT`
13. `ANTHROPIC_API_KEY`
14. `NOVA_API_KEY`
15. `DEVELOPER_DASHBOARD_LIFETIME_PID`
16. `DD_STATE_ROOT_USER`
17. `DEVELOPER_DASHBOARD_SKIP_SKILL_REGISTRY`
18. `DEVELOPER_DASHBOARD_COLLECTOR_RESTART_LIMIT`
19. `DEVELOPER_DASHBOARD_COLLECTOR_RESTART_WINDOW_SECONDS`
20. `DEVELOPER_DASHBOARD_COLLECTOR_STALL_GRACE_SECONDS`
21. `DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR_POLL_INTERVAL`
22. `DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR_PARENT_GRACE_SECONDS`
23. `DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR_QUIESCE_SECONDS`
24. `DEVELOPER_DASHBOARD_RESTART_TIME_BUDGET`
25. `DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS`
26. `DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS`
27. `DEVELOPER_DASHBOARD_COMMAND`
28. `DEVELOPER_DASHBOARD_MAIN_GATE`
29. `RESULT`
30. `RESULT_FILE`
31. `LAST_RESULT`
32. `LAST_RESULT_FILE`
33. `DEVELOPER_DASHBOARD_SKILL_NAME`
34. `DEVELOPER_DASHBOARD_SKILL_ROOT`
35. `DEVELOPER_DASHBOARD_SKILL_COMMAND`
36. `DEVELOPER_DASHBOARD_SKILL_CLI_ROOT`
37. `DEVELOPER_DASHBOARD_SKILL_CONFIG_ROOT`
38. `DEVELOPER_DASHBOARD_SKILL_DOCKER_ROOT`
39. `DEVELOPER_DASHBOARD_SKILL_STATE_ROOT`
40. `DEVELOPER_DASHBOARD_SKILL_LOGS_ROOT`
41. `DEVELOPER_DASHBOARD_SKILL_LOCAL_ROOT`
42. `DDDC`
43. `<skill-name>_DDDC`
44. `DEVELOPER_DASHBOARD_AJAX_FILE`
45. `DEVELOPER_DASHBOARD_AJAX_PAGE`
46. `DEVELOPER_DASHBOARD_AJAX_TYPE`
47. `DEVELOPER_DASHBOARD_AJAX_SINGLETON`
48. `DEVELOPER_DASHBOARD_AJAX_PARAMS`
49. `DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE`
50. `DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE`
51. `QUERY_STRING`
52. `REQUEST_METHOD`
53. `DEVELOPER_DASHBOARD_RUNTIME_ROOT`
54. `DEVELOPER_DASHBOARD_RUNTIME_LAYERS`
55. `WORKSPACE_REF`
56. `TICKET_REF`
57. `DEVELOPER_DASHBOARD_TMUX_STATUS`
58. `B`
59. `OB`
60. `DEVELOPER_DASHBOARD_SSL_WATCHDOG_LOG`
61. `DD_INSTALL_CPAN_TARGET`
62. `DD_INSTALL_BOOTSTRAP_REPOSITORY_URL`
63. `DD_INSTALL_BOOTSTRAP_CHECKOUT_DIR`
64. `DD_INSTALL_PERLBREW_APP_DIST_URL`
65. `DD_INSTALL_PERLBREW_PERL`
66. `DD_INSTALL_AUTO_SHELL`
67. `DD_INSTALL_SHELL_COMMANDS`
68. `DD_INSTALL_SHELL_BIN`
69. `DD_INSTALL_PREFERRED_SHELL`
70. `DD_INSTALL_ROOT`
71. `DD_INSTALL_PROFILE_PATH`
72. `DD_REQUIRE_SYSTEM_MENU_HELPER`

## Standard and third-party environment read, 39

Read means own code reads or tests the value. TZ, GOCACHE,
GOMODCACHE, PS1 and ENV are not here: own code only sets them (TZ
locally for one conversion, the Go caches for a Go hook, PS1 in the
generated bootstrap, ENV as a command prefix), so they stand in the
set list alone. PERL_LOCAL_LIB_ROOT, PERL_MB_OPT and PERL_MM_OPT are
here: the PowerShell bootstrap reads all five of PATH, PERL5LIB and
those three and renders assignments for them, and install.ps1
refreshes the same five; a Docker use of PERL_LOCAL_LIB_ROOT is one
use, not its class. PERLBREW_ROOT and PERLBREW_HOME are read as
inherited overrides in install.sh, not only set; OPENSSL_PREFIX is
also getenv in the native code; TMPDIR is also read by the native
prompt engine. Twelve names stand in both lists - HOME, PATH,
PERL5LIB, PERL_LOCAL_LIB_ROOT, PERL_MB_OPT, PERL_MM_OPT,
OBJC_DISABLE_INITIALIZE_FORK_SAFETY, TMUX_TMPDIR, PROMPT_COMMAND,
PERLBREW_ROOT, PERLBREW_HOME, OPENSSL_PREFIX - so the read and set
totals do not add up to unique names. The empty-clearing `CDPATH=`
and `IFS=` command prefixes are shell syntax, named and excluded by
the ruling above.

1. `HOME`
2. `USERPROFILE`
3. `HOMEDRIVE`
4. `HOMEPATH`
5. `USER`
6. `LOGNAME`
7. `USERNAME`
8. `USERDOMAIN`
9. `PATH`
10. `PATHEXT`
11. `SHELL`
12. `ComSpec`
13. `SystemRoot`
14. `ProgramFiles`
15. `ProgramFiles(x86)`
16. `PROCESSOR_ARCHITECTURE`
17. `PROCESSOR_ARCHITEW6432`
18. `PWD`
19. `TMPDIR`
20. `EDITOR`
21. `VISUAL`
22. `JAVA_HOME`
23. `JDK_HOME`
24. `PERL5LIB`
25. `PERL5OPT`
26. `OBJC_DISABLE_INITIALIZE_FORK_SAFETY`
27. `SERVER_STARTER_PORT`
28. `TMUX`
29. `TMUX_TMPDIR`
30. `PROMPT_COMMAND`
31. `NO_COLOR`
32. `HARNESS_PERL_SWITCHES`
33. `HARNESS_ACTIVE`
34. `PERLBREW_ROOT`
35. `PERLBREW_HOME`
36. `OPENSSL_PREFIX`
37. `PERL_LOCAL_LIB_ROOT`
38. `PERL_MB_OPT`
39. `PERL_MM_OPT`

## Third-party environment set, 28

Set, on the rule above: the process environment, a child
environment, a generated bootstrap or installer, or a command
prefix. That takes in the five only-set names, PROMPT_COMMAND and
TMUX_TMPDIR, OBJC_DISABLE_INITIALIZE_FORK_SAFETY, PATH and PERL5LIB
in child environments and the installer, HOME where a Windows home
spelling supplies it, and the three local::lib names the PowerShell
bootstrap renders, beside the installer and build names an earlier
draft listed alone. LC_ALL is C for installer sorts,
NONINTERACTIVE 1 for the Homebrew bootstrap.

1. `PERLBREW_ROOT`
2. `PERLBREW_HOME`
3. `CPPFLAGS`
4. `LDFLAGS`
5. `OPENSSL_PREFIX`
6. `PKG_CONFIG_PATH`
7. `HOMEBREW_NO_AUTO_UPDATE`
8. `HOMEBREW_NO_INSTALL_CLEANUP`
9. `PERL_MM_USE_DEFAULT`
10. `NONINTERACTIVE_TESTING`
11. `PERL_CANARY_STABILITY_NOPROMPT`
12. `LC_CTYPE`
13. `LC_ALL`
14. `NONINTERACTIVE`
15. `TZ`
16. `GOCACHE`
17. `GOMODCACHE`
18. `PS1`
19. `ENV`
20. `PROMPT_COMMAND`
21. `TMUX_TMPDIR`
22. `OBJC_DISABLE_INITIALIZE_FORK_SAFETY`
23. `PATH`
24. `PERL5LIB`
25. `HOME`
26. `PERL_LOCAL_LIB_ROOT`
27. `PERL_MB_OPT`
28. `PERL_MM_OPT`

## Internal environment, 22, named-excluded from the wiki

LOOP_STATUS, WEB_SSL, WEB_WORKERS and DEPENDENCY_MANIFEST (full
DEVELOPER_DASHBOARD_ names below) are dead markers: written to the
environment, read by nothing of this program's own, though children
inherit them. The last four are the names moved out of supported
product above: the env audit blob, the web host and port provided
to children, and the entrypoint the program overwrites.

1. `DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR`
2. `DEVELOPER_DASHBOARD_LOOP_NAME`
3. `DEVELOPER_DASHBOARD_LOOP_RUNTIME`
4. `DEVELOPER_DASHBOARD_LOOP_STATUS`
5. `DEVELOPER_DASHBOARD_RUNNING_HELPER`
6. `DEVELOPER_DASHBOARD_SYSTEM_MENU_SERVICE_TOKEN`
7. `DEVELOPER_DASHBOARD_WEB_SERVICE`
8. `DEVELOPER_DASHBOARD_WEB_SSL`
9. `DEVELOPER_DASHBOARD_WEB_WORKERS`
10. `DEVELOPER_DASHBOARD_SSL_PROXIED`
11. `DEVELOPER_DASHBOARD_REPO_LIB`
12. `DEVELOPER_DASHBOARD_INSTALL_STACK`
13. `DEVELOPER_DASHBOARD_DEPENDENCY_MANIFEST`
14. `DEVELOPER_DASHBOARD_WORKSPACE_ENV_KEYS`
15. `DD_PRODUCT_STEWARD_CHILD`
16. `DD_PRODUCT_STEWARD_OWNER_PID`
17. `DD_PRODUCT_STEWARD_OWNER_STARTTIME`
18. `_DEVELOPER_DASHBOARD_INHERITED_ENV_KEYS`
19. `DEVELOPER_DASHBOARD_ENV_AUDIT`
20. `DEVELOPER_DASHBOARD_WEB_HOST`
21. `DEVELOPER_DASHBOARD_WEB_PORT`
22. `DEVELOPER_DASHBOARD_ENTRYPOINT`

## Test seams in product code, 10, named-excluded from the wiki

DD_INSTALL_OS_OVERRIDE is arguable - no seam comment, an operator
could use it - but only t/40 does, so it classes here.

1. `DD_TEST_MODE`
2. `DD_TEST_WINDOWS_ACL`
3. `DD_TEST_OS`
4. `DD_TEST_DEBIAN_LIKE`
5. `DD_TEST_ALPINE`
6. `DD_TEST_FEDORA`
7. `DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK`
8. `DD_INSTALL_OS_OVERRIDE`
9. `DD_INSTALL_DEBIAN_VERSION_ID`
10. `DD_INSTALL_UBUNTU_VERSION_ID`

## CI, integration and tooling, 50, named-excluded from the wiki

Jenkins in install.ps1 4 (install.sh --jenkins has no
DD_INSTALL_JENKINS_*), blank-env and tarball names, dockur timeout,
qemu plus 5 container -e names (no default values reproduced;
`USERNAME(container)` is the standard USERNAME again, so class
totals are not unique names here either), strawberry, script/.
Beside them, 3 .coderabbit.yaml keys: reviews, reviews.auto_review,
reviews.auto_review.drafts. Named and excluded on the ruling above,
not environment at all: `BASH_VERSION` and `BASH_SOURCE` (bash shell
variables, the second in four integration scripts - by one test
both or neither, and the ruling is neither) and `DIST_VERSION` (a
Docker build argument in .github/docker/Dockerfile, not an image
environment name). PERL_LOCAL_LIB_ROOT stands in the standard lists,
not here.

1. `DD_INSTALL_JENKINS`
2. `DD_INSTALL_JENKINS_JAVA`
3. `DD_INSTALL_JENKINS_LIST_DIR`
4. `DD_INSTALL_JENKINS_AGENT_ROOT`
5. `TARBALL`
6. `DASHBOARD_TARBALL`
7. `DASHBOARD_TARBALL_IN_CONTAINER`
8. `DOCKUR_CONTAINER`
9. `DOCKUR_SHARE`
10. `GUEST_SHARE`
11. `GUEST_PERL_PATH`
12. `GUEST_TEMP`
13. `TIMEOUT_SECONDS`
14. `AGENT_ALIVE_WAIT`
15. `JOB_TIMEOUT`
16. `JOB_ID`
17. `WINDOWS_QEMU_MODE`
18. `WINDOWS_QEMU_ENV_FILE`
19. `WINDOWS_IMAGE`
20. `WINDOWS_SSH_USER`
21. `WINDOWS_SSH_KEY`
22. `WINDOWS_SSH_PORT`
23. `WINDOWS_RAM_MB`
24. `WINDOWS_CPU_COUNT`
25. `WINDOWS_DOCKUR_IMAGE`
26. `WINDOWS_DOCKUR_VERSION`
27. `WINDOWS_DOCKUR_NAME`
28. `WINDOWS_DOCKUR_WORKDIR`
29. `WINDOWS_DOCKUR_TIMEOUT_SECS`
30. `WINDOWS_DOCKUR_WEB_PORT`
31. `WINDOWS_DOCKUR_RDP_PORT`
32. `WINDOWS_DOCKUR_USERNAME`
33. `WINDOWS_DOCKUR_PASSWORD`
34. `WINDOWS_DOCKUR_KEEP_RUNNING`
35. `WINDOWS_SKIP_CPANM_TESTS`
36. `WINDOWS_USE_INSTALL_BOOTSTRAP`
37. `WINDOWS_STRAWBERRY_URL`
38. `DD_WINDOWS_KVM_REEXEC`
39. `VERSION(container)`
40. `RAM_SIZE`
41. `CPU_CORES`
42. `USERNAME(container)`
43. `PASSWORD(container)`
44. `DD_INSTALL_BOOTSTRAP_SCRIPT`
45. `DD_FRESH_SESSION_LOG`
46. `DD_SMOKE_SKILL_SOURCE`
47. `GIT_INDEX_FILE`
48. `CPAN_AUDIT_FRESH_DAYS`
49. `DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT`
50. `D2_FONT_DIR`

## Boundary, named so no surface double counts or drops them

- Internal persisted: config/seeded-pages.json `<id>.asset` and
  `<id>.md5` (a stub; no seeded pages); auth user records username,
  role, salt, password_scheme, iterations, password_hash, updated_at,
  excluded by name, no values; product test-seam files ws-setup-fail,
  ws-setup-block, ws-force-exit; /etc/os-release ID, ID_LIKE,
  VERSION_ID; state of every kind.
- One cookie, dashboard_session; no localStorage, sessionStorage,
  IndexedDB or other browser storage. The HTTP surface, in full:
  query and body parameters; the headers own code reads - Host,
  Cookie, Origin, Referer, Sec-Fetch-Site, X-DD-API-Key and
  X-DD-API-Secret (Web/DancerApp.pm), X-Forwarded-Proto
  (Web/Server.pm), and on the WebSocket handshake origin, cookie,
  referer, sec-websocket-key, upgrade and host (WebSocket.pm; Origin
  is read first as the browser source, Referer only where no Origin
  stands, and a cross-site source is refused unless it is a trusted local alias, so a localhost Origin can be accepted for a dashboard at 127.0.0.1); and the PSGI
  keys own code reads - HTTP_HOST, HTTP_COOKIE, HTTP_ORIGIN,
  HTTP_REFERER, HTTP_SEC_FETCH_SITE, HTTP_X_DD_API_KEY,
  HTTP_X_DD_API_SECRET, HTTP_X_FORWARDED_PROTO, SERVER_NAME,
  SERVER_PORT, SERVER_ADDR, REMOTE_ADDR, SCRIPT_NAME, PATH_INFO,
  QUERY_STRING, REQUEST_METHOD and psgi.url_scheme. None of it is
  process environment; all of it is named so the boundary drops
  nothing.
- System::Menu spec (Perl API; mentioned in the configuration
  reference so the surfaces are not confused, module page owns it):
  item name, icon, click, menu, click_stay, hint, detail; menu
  click_stay, items. Constructor-only: WebSocket idle_seconds,
  handshake_seconds, setup_seconds; Config repo_root. JS options and
  Ajax arguments are API. No process.env anywhere.
- Accessor values, 26 path names closed in the reference including
  repo_dashboard_root and home_runtime_path, which stood in no doc;
  8 file accessors (prompt_log, collector_log, dashboard_log,
  global_config, dashboard_index, auth_log, web_pid, web_state);
  6 Folder names plus 3 legacy aliases.
- Skill layout and hooks are file layout. No Dancer2 config.yml, no
  DANCER_, PLACK_ or STARMAN env read in code.
- t/ only: fixture-invented env keys and shim controls are read by no
  product code; the only DD_TEST_* product reads are the six above.
  Dead names only tests mention: DEVELOPER_DASHBOARD_CONFIG_DIRS,
  DEVELOPER_DASHBOARD_HOME, a singular top-level indicator fixture.

## Documented but inert, stated as such in the reference

collectors[].output_format; page tags, inputs, source_version;
actions[].label; providers[].kind on a configured entry;
indicator.stopped_at;
DD_INSTALL_PREFERRED_SHELL on Windows; version in a flat
routes.json. The ICON section and meta.icon are not inert either:
a non-empty ICON is trimmed, stored and written back, where an
empty or whitespace-only ICON is not written back at all, so it
does not survive a save as an empty section; and meta.icon is
exposed to Template Toolkit as icon when the page body is
rendered, raw. Escaping is no property of that exposure: the
template processor carries no automatic filter, so a bare
`[% icon %]` puts the text into the page exactly as it stands,
markup included. The author who shows it must escape it
themselves, `[% icon | html %]`, and never write it bare.
Nothing shows it unasked, and a request parameter named icon
can shadow the value on disk for that request, request
parameters merging into the page state that is laid over the
template values last - so the bare form can put requester-supplied
markup in the page, not only the author's own. (Partial pass:
this ICON passage was checked against merged master
7ef67dbab30035a5a73d90f3f4f1f64bd7666dae, after the stamp at
the head of this file. The list as a whole was not re-enumerated
or re-verified there, so that stamp stands where it stood and
no whole-file move of it is claimed.) Not inert, whatever
an earlier draft said:
indicators[].indicator.macos, windows and ubuntu - the web start
builds the menu runner for windows and ubuntu as well as macos, the
runner starts or not on those items, and all three selectors are
validated and die on a non-boolean or a non-object entry, so they
gate a spawn and a malformed value can kill a web start. A duplicate
cannot, through configuration: the loader collapses indicators by
name before any menu reads them, later fields winning, so the
duplicate error in the system-menu projection is reached only by
duplicate entries handed to that API directly (macos is
validated only on non-macOS, the macOS menu itself reading
indicator.macmenu; macOS is the one supported system menu, and
Windows and Linux helper source ships and builds unsupported).
DEVELOPER_DASHBOARD_WEB_HOST and WEB_PORT move no listener anywhere,
not only under PSGI. In the lists in this file, no environment name
and no config name is wholly absent from the code; that claim covers
this file, and is not made for the whole reference.

## Limits

Injection lists are the downstream-read keys found by receiver sweep;
a key read only through a generic hash walk would not show, and none
was found in the render paths read. Re-enumerate at the final master:
tickets landing after cdf57972 will move this denominator again,
and the lists above are what a re-enumeration re-runs.

## What stays hand-adjudicated

No checker or enumerator ships with this list. This file is
non-functional documentation; any mechanical gate over it is
separate pair work (issue 562) and does not hold these words, and
until such a gate exists and judges it, a new configuration key or
environment name can land without this file changing. The list is
kept true by re-enumeration by a person, not by a script in this
change.

Position and class are hand-adjudicated: a hash access does not
name its receiver, so {body} is a page, a layout, a code block and
an HTTP response alike, and no scanner tells authored config from
state, API arguments or PSGI. Environment class and read versus set
are likewise by hand, since a child-environment hash entry is a set
no $ENV pattern sees. Patterns have no literal spelling, and
spelling evidence for a common word (id, body, test) catches a
vanished or invented name without proving its position. The
denominator is therefore a hand-read list, not a generated list,
and it should not be quoted as one.
