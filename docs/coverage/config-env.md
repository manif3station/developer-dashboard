# Configuration and environment: the unit list (issue 555, AC2)

The named denominator for the configuration and environment surface,
enumerated from code at master
413db3b919bfe2d4adf488d94d43397033caefbd (17 Dec 2026), second-person
enumeration by June, closed by Tim. This file is the list, not the
reference: what each supported unit means stands in
docs/wiki/Configuration-Reference.md and
docs/wiki/Environment-Variables.md. Maintainer names - CI, test seams,
internal program-to-itself names - are named here and excluded from
the wiki by ruling; t/1166 pins that no CI or test-seam name stands on
a wiki page, so this list lives outside docs/wiki/ on purpose.

## Counting rules

- A supported config unit is one named key or directive at one
  position that user or operator authored input can set and code reads
  or validates. Containers count. A pattern counts once
  (`path_aliases.<name>`, `CODE<n>`, `DEVELOPER_DASHBOARD_PATH_<NAME>`).
  Synonyms count separately (`env` and `environment`, `rotation` and
  `rotations`, `disabled` and `_disabled`, singular and plural
  rotation windows). Typed route kinds count as five named sections,
  not one pattern; on the pattern rule the total would be 155, not 159.
- Files and marker files are listed, not counted as keys. Counting
  files as units would add the manifest files named below; the two
  are never mixed silently.
- Program-written state, auth records, HTTP parameters, Perl and JS
  API arguments and accessor values are boundary: named, not counted.
  One stated exception, kept so the table and the list agree: core
  includes `_<repo-name>`, the merged-view container no one writes by
  hand. Hand-writable core alone is 26; the class as tabled is 27.
  `page.meta` counts as a container; `meta.source_kind`, overwritten
  by the resolver, does not.
- Effective but unsupported injection is counted separately, never
  folded into the supported total. Inert names read by nothing are
  named, not counted.
- Environment: product is user, operator, hook, skill, install or
  build facing; standard is OS or third-party names; internal is the
  program talking to itself; a test seam is read in product code but
  shown to exist for tests; CI is Jenkins, integration and repository
  tooling. Third-party implicit environment (Dancer2, Plack, Compose,
  cpanm, git, tmux) is excluded unless own code names it. User keys in
  .env, STASH, state, docker env objects and skill config are
  patterns, not names.

## Totals

| Class | Units |
| --- | --- |
| Core config | 27 |
| Docker and Compose | 13 |
| Collectors and indicators | 44 |
| Providers, page object, actions, permissions | 32 |
| Aliases, api.json, routes.json flat and typed | 23 |
| Manifests, env files, saved page directives | 20 |
| Supported config total | 159 |
| Bookmark document fields in `page.meta` | 5 names, already counted as `ICON`, `HEAD`, `CODE<n>` |
| Injection, provider runtime meta (unsupported) | 10 |
| Injection, indicator spread (unsupported) | 6 |
| Product environment, supported | 74, plus dead `_PORT` |
| Standard and third-party environment read | 41 |
| Third-party environment set | 14 |
| Internal environment (named-excluded) | 18 |
| Test seams in product code (named-excluded) | 10 |
| CI, integration and tooling (named-excluded) | 53 |

Corrections to the first denominator, on June's evidence: core 28 was
not reproducible (10 + 10 + 3 + 4 = 27); docker gains Compose
`services`; the whole typed routes.json schema (+10, aliases exist
only there) was in no denominator and no doc; manifests 21 mixed files
with keys and is 20 keys; product env was 71 doc rows, not 70, plus 3
undocumented = 74.

## Core config, 27

Top level 10, web 10, watchdog 3, claude 4.

1. `collectors`
2. `providers`
3. `path_aliases`
4. `file_aliases`
5. `web`
6. `indicators`
7. `docker`
8. `claude`
9. `watchdog`
10. `_<repo-name>`
11. `web.host`
12. `web.port`
13. `web.websocket_port`
14. `web.workers`
15. `web.ssl`
16. `web.no_editor`
17. `web.ssl_subject_alt_names`
18. `web.ssl_validity_days`
19. `web.ssl_warn_days`
20. `web.no_indicators`
21. `watchdog.restart_limit`
22. `watchdog.restart_window_seconds`
23. `watchdog.stall_grace_seconds`
24. `claude.api_key`
25. `claude.default_model`
26. `claude.base_url`
27. `claude.max_tokens`

## Docker and Compose, 13

12 config.json keys plus `services`, the one Compose YAML key own code
parses (DockerCompose.pm). Markers, not keys: compose.yml,
development.compose.yml, disabled.yml, develop.yml, and the base
candidates compose.yml, compose.yaml, docker-compose.yml,
docker-compose.yaml.

1. `docker.files`
2. `docker.project_overlays`
3. `docker.env`
4. `docker.services`
5. `docker.services.<name>.files`
6. `docker.addons`
7. `docker.addons.<name>.files`
8. `docker.addons.<name>.modes`
9. `docker.addons.<name>.env`
10. `docker.modes`
11. `docker.modes.<name>.files`
12. `docker.modes.<name>.env`
13. `compose:services`

## Collectors and indicators, 44

collectors[] 20, rotation 11, indicator 8, indicators[] 5.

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
21. `rotation.lines`
22. `rotation.minute`
23. `rotation.minutes`
24. `rotation.hour`
25. `rotation.hours`
26. `rotation.day`
27. `rotation.days`
28. `rotation.week`
29. `rotation.weeks`
30. `rotation.month`
31. `rotation.months`
32. `indicator.name`
33. `indicator.label`
34. `indicator.icon`
35. `indicator.macmenu`
36. `indicator.alias`
37. `indicator.page_status_icon`
38. `indicator.prompt_visible`
39. `indicator.priority`
40. `indicators[].name`
41. `indicators[].indicator`
42. `indicators[].indicator.macos`
43. `indicators[].indicator.windows`
44. `indicators[].indicator.ubuntu`

## Providers, page object, actions, permissions, 32

providers[] 8, page object 13, actions[] 9, permissions 2.
`actions[].label` is named in the reference and not counted here: the
two built-ins write one, a configured one is carried, and nothing
reads it back, so it fails the reads-or-validates rule above.
`collectors[].output_format`, page `tags`, `inputs` and
`source_version` do count: code copies or serialises them, and the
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
22. `actions[].id`
23. `actions[].kind`
24. `actions[].builtin`
25. `actions[].command`
26. `actions[].cwd`
27. `actions[].env`
28. `actions[].timeout_ms`
29. `actions[].background`
30. `actions[].safe`
31. `permissions.allow_untrusted_actions`
32. `permissions.trusted_actions`

## Aliases, api.json and routes.json, 23

Aliases 5, api.json 5, flat routes 3, typed routes 10. Typed:
SkillDispatcher.pm, refusing to mix with flat in one file; `version`
must be 1 typed and is accepted and ignored flat; aliases exist only
typed; typed refuses `type` only for app, flat for app, js and css.

1. `path_aliases.<name>`
2. `file_aliases.<name>`
3. `<alias>.path`
4. `<alias>.create`
5. `<alias>.mode`
6. `api:<client-name>`
7. `<client>.secret`
8. `<client>.ajax`
9. `<client>.disabled`
10. `<client>._disabled`
11. `routes-flat:/<custom-path>`
12. `<path>.to`
13. `<path>.type`
14. `routes-typed:version`
15. `routes-typed:app`
16. `routes-typed:ajax`
17. `routes-typed:js`
18. `routes-typed:css`
19. `routes-typed:others`
20. `<kind>.<target>`
21. `<kind>.<target>.path`
22. `<kind>.<target>.aliases`
23. `<kind>.<target>.type`

## Manifests, env files and saved page directives, 20

VERSION, cumulative alias and the include directive 3, package.json
4, Makefile named targets 4 (default target also run, unnamed),
saved page 9 including DESCRIPTION (heading form only) and CODE<n>
with no 1000 cap in either parser.

1. `VERSION`
2. `<skill>_VERSION`
3. `#include<skill.path[.*]>`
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

Manifest and marker files, listed not counted: aptfile, apkfile,
dnfile, wingetfile, brewfile, package.json, requirements.txt,
cpanfile, cpanfile.local, Makefile, dockerfile (lower case), ddfile,
ddfile.local, go.mod, config/pom.xml, .disabled, .env, .env.pl,
.gitiignore compatibility spelling (that spelling is the code's
own, not a typo in this list: the skill manager honours an existing
.gitiignore where no .gitignore stands, and .gitignore wins where
both do). Env file forms closed in the
reference: `# include <skill.path>` and `<skill.path.*>` landing as
`<NS>__<KEY>`, `env->include` in .env.pl, whole-line `#` and `//` and
block comments, leading `~`, `$NAME`, `${NAME:-default}`,
`${Func():-default}`, no `export` prefix, PERL5LIB special merge.

## Bookmark document fields in page.meta, 5 names, not injection

These are the bookmark files inside the dashboards folder, and they
are not to be changed. A bookmark is one plain-text file per page at
`dashboards/<id>` under a runtime layer (a skill carries its own at
`<skill>/dashboards/<id>`; `DEVELOPER_DASHBOARD_BOOKMARKS` moves the
runtime root), the file name being the page id itself with no suffix
added. Its canonical form is `NAME: body` sections separated by the
long separator line (`---` alone also breaks a section; a heading
form, `=== NAME ===`, is read too), the sections being TITLE, ICON,
HEAD, BOOKMARK, NOTE (DESCRIPTION in the heading form only), STASH,
HTML and CODE<n>. PageDocument from_instruction parses that file into
the one page document: ICON lands as `meta.icon`, HEAD as
`meta.head`, and each CODE<n> as one `meta.codes` entry carrying its
`id` and Perl `body`, in numeric order. Saving writes exactly those
fields back out as the same sections, so the file, the editor and the
document are one format, not three. The three directives are already
counted in the supported 159 above; the five hash names below are the
same units in document shape and are not counted again.

`providers[].page` in config.json is that same page document given as
an object instead of a file - from_hash builds it, the resolver
overwrites only `meta.source_kind` - so the document's own icon, head
and code blocks stand there and behave as they do in a bookmark.
That is the document being the document, not a separate configuration
setting and not injection; the hand-written home of a page you mean
to keep and edit is still its bookmark file in dashboards/.

1. `meta.codes`
2. `meta.codes[].body`
3. `meta.codes[].id`
4. `meta.head`
5. `meta.icon`

## Injection: provider runtime meta, 10, unsupported

The rest of `page.meta` is the runtime's own space, passed through
whole because from_hash takes the whole hash. Documented in the
reference as they behave, unsupported, none validated as
configuration; they should be refused or stay recorded unsupported.
Not effective from a provider: source_format, raw_url,
runtime_outputs, runtime_errors.

1. `meta.raw_instruction`
2. `meta.render_route`
3. `meta.edit_route`
4. `meta.source_route`
5. `meta.form_action`
6. `meta.skill_path`
7. `meta.skill_layers`
8. `meta.skill_name`
9. `meta.skill_route_id`
10. `meta.request_context`

## Injection: indicator spread, 6, unsupported

IndicatorStore spreads the whole indicator object into the stored
record; these six are downstream-read. Not overwritten is too strong:
on a collector sync, where a live record already carries stale,
updated_at or a terminal_capture_* field, that existing value
replaces the configured one under the store lock (status likewise),
unless the record was healed from an inherited one; stopped_at is
not in that preserved set. A configured value can still land where
no existing field stands, and a run carries a configured updated_at
into its payload, so it can persist past a successful run. That
qualifies the effect, not the class: all six stay unsupported
injection. write_seq and write_domain are normally overwritten;
_preserve_existing_fields is deleted or replaced.

1. `indicator.stale`
2. `indicator.updated_at`
3. `indicator.stopped_at`
4. `indicator.terminal_capture_seq`
5. `indicator.terminal_capture_domain`
6. `indicator.terminal_capture_marker`

## Product environment, 74 supported plus 1 dead

71 previously tabled plus DEVELOPER_DASHBOARD_LIFETIME_PID (a starter
opts in by exporting it), DD_STATE_ROOT_USER (first in the state root
user chain) and DEVELOPER_DASHBOARD_SKIP_SKILL_REGISTRY (skips ddfile
registration on install). Dead, flagged not supported: `_PORT`, read
in the legacy local-token check in Web/App.pm, set nowhere in lib,
bin, share, script, updates or Makefile.PL - a probable bug for a
ticket, not a setting.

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
44. `DEVELOPER_DASHBOARD_ENTRYPOINT`
45. `DEVELOPER_DASHBOARD_ENV_AUDIT`
46. `DEVELOPER_DASHBOARD_AJAX_FILE`
47. `DEVELOPER_DASHBOARD_AJAX_PAGE`
48. `DEVELOPER_DASHBOARD_AJAX_TYPE`
49. `DEVELOPER_DASHBOARD_AJAX_SINGLETON`
50. `DEVELOPER_DASHBOARD_AJAX_PARAMS`
51. `DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE`
52. `DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE`
53. `QUERY_STRING`
54. `REQUEST_METHOD`
55. `DEVELOPER_DASHBOARD_RUNTIME_ROOT`
56. `DEVELOPER_DASHBOARD_RUNTIME_LAYERS`
57. `WORKSPACE_REF`
58. `TICKET_REF`
59. `DEVELOPER_DASHBOARD_TMUX_STATUS`
60. `DEVELOPER_DASHBOARD_WEB_HOST`
61. `DEVELOPER_DASHBOARD_WEB_PORT`
62. `DEVELOPER_DASHBOARD_SSL_WATCHDOG_LOG`
63. `DD_INSTALL_CPAN_TARGET`
64. `DD_INSTALL_BOOTSTRAP_REPOSITORY_URL`
65. `DD_INSTALL_BOOTSTRAP_CHECKOUT_DIR`
66. `DD_INSTALL_PERLBREW_APP_DIST_URL`
67. `DD_INSTALL_PERLBREW_PERL`
68. `DD_INSTALL_AUTO_SHELL`
69. `DD_INSTALL_SHELL_COMMANDS`
70. `DD_INSTALL_SHELL_BIN`
71. `DD_INSTALL_PREFERRED_SHELL`
72. `DD_INSTALL_ROOT`
73. `DD_INSTALL_PROFILE_PATH`
74. `DD_REQUIRE_SYSTEM_MENU_HELPER`

## Standard and third-party environment read, 41

36 previously tabled plus HARNESS_ACTIVE and HARNESS_PERL_SWITCHES,
plus the three inherited overrides below, which an earlier draft of
this list named in this paragraph but left out of the list and the
total. PERLBREW_ROOT and PERLBREW_HOME are read as inherited
overrides in install.sh, not only set; OPENSSL_PREFIX is also getenv
in the native code; TMPDIR is also read by the native prompt engine.
Those three stand in the set list too, so the read and set totals
overlap by three names and do not add up to unique names.
CDPATH= and IFS= are shell idioms, not counted.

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
19. `TZ`
20. `TMPDIR`
21. `EDITOR`
22. `VISUAL`
23. `JAVA_HOME`
24. `JDK_HOME`
25. `PERL5LIB`
26. `PERL5OPT`
27. `OBJC_DISABLE_INITIALIZE_FORK_SAFETY`
28. `GOCACHE`
29. `GOMODCACHE`
30. `SERVER_STARTER_PORT`
31. `TMUX`
32. `TMUX_TMPDIR`
33. `PS1`
34. `PROMPT_COMMAND`
35. `NO_COLOR`
36. `ENV`
37. `HARNESS_PERL_SWITCHES`
38. `HARNESS_ACTIVE`
39. `PERLBREW_ROOT`
40. `PERLBREW_HOME`
41. `OPENSSL_PREFIX`

## Third-party environment set, 14

12 previously tabled plus LC_ALL (C, for installer sorts) and
NONINTERACTIVE (1, the Homebrew bootstrap).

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

## Internal environment, 18, named-excluded from the wiki

LOOP_STATUS, WEB_SSL, WEB_WORKERS and DEPENDENCY_MANIFEST (full
DEVELOPER_DASHBOARD_ names below) are dead markers: written to the
environment, read by nothing.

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

## CI, integration and tooling, 53, named-excluded from the wiki

Jenkins in install.ps1 4 (install.sh --jenkins has no
DD_INSTALL_JENKINS_*), Docker CI 2, blank-env 3, dockur timeout 9,
qemu 22 plus 5 container -e names (no default values reproduced),
strawberry 3, script/ 5. Beside them, 3 .coderabbit.yaml keys:
reviews, reviews.auto_review, reviews.auto_review.drafts.

1. `DD_INSTALL_JENKINS`
2. `DD_INSTALL_JENKINS_JAVA`
3. `DD_INSTALL_JENKINS_LIST_DIR`
4. `DD_INSTALL_JENKINS_AGENT_ROOT`
5. `PERL_LOCAL_LIB_ROOT`
6. `DIST_VERSION`
7. `TARBALL`
8. `DASHBOARD_TARBALL`
9. `DASHBOARD_TARBALL_IN_CONTAINER`
10. `DOCKUR_CONTAINER`
11. `DOCKUR_SHARE`
12. `GUEST_SHARE`
13. `GUEST_PERL_PATH`
14. `GUEST_TEMP`
15. `TIMEOUT_SECONDS`
16. `AGENT_ALIVE_WAIT`
17. `JOB_TIMEOUT`
18. `JOB_ID`
19. `WINDOWS_QEMU_MODE`
20. `WINDOWS_QEMU_ENV_FILE`
21. `WINDOWS_IMAGE`
22. `WINDOWS_SSH_USER`
23. `WINDOWS_SSH_KEY`
24. `WINDOWS_SSH_PORT`
25. `WINDOWS_RAM_MB`
26. `WINDOWS_CPU_COUNT`
27. `WINDOWS_DOCKUR_IMAGE`
28. `WINDOWS_DOCKUR_VERSION`
29. `WINDOWS_DOCKUR_NAME`
30. `WINDOWS_DOCKUR_WORKDIR`
31. `WINDOWS_DOCKUR_TIMEOUT_SECS`
32. `WINDOWS_DOCKUR_WEB_PORT`
33. `WINDOWS_DOCKUR_RDP_PORT`
34. `WINDOWS_DOCKUR_USERNAME`
35. `WINDOWS_DOCKUR_PASSWORD`
36. `WINDOWS_DOCKUR_KEEP_RUNNING`
37. `WINDOWS_SKIP_CPANM_TESTS`
38. `WINDOWS_USE_INSTALL_BOOTSTRAP`
39. `WINDOWS_STRAWBERRY_URL`
40. `DD_WINDOWS_KVM_REEXEC`
41. `VERSION(container)`
42. `RAM_SIZE`
43. `CPU_CORES`
44. `USERNAME(container)`
45. `PASSWORD(container)`
46. `DD_INSTALL_BOOTSTRAP_SCRIPT`
47. `DD_FRESH_SESSION_LOG`
48. `DD_SMOKE_SKILL_SOURCE`
49. `GIT_INDEX_FILE`
50. `BASH_VERSION`
51. `CPAN_AUDIT_FRESH_DAYS`
52. `DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT`
53. `D2_FONT_DIR`

## Boundary, named so no surface double counts or drops them

- Internal persisted: config/seeded-pages.json `<id>.asset` and
  `<id>.md5` (a stub; no seeded pages); auth user records username,
  role, salt, password_scheme, iterations, password_hash, updated_at,
  excluded by name, no values; product test-seam files ws-setup-fail,
  ws-setup-block, ws-force-exit; /etc/os-release ID, ID_LIKE,
  VERSION_ID; state of every kind.
- One cookie, dashboard_session; no localStorage, sessionStorage,
  IndexedDB or other browser storage. Query and body parameters and
  the X-DD-API-Key and X-DD-API-Secret headers are the HTTP surface.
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
indicators[].indicator.macos, windows and ubuntu as selectors with no
Windows or Ubuntu menu and macmenu governing macOS; _<repo-name> as
merged view only; DD_INSTALL_PREFERRED_SHELL on Windows;
DEVELOPER_DASHBOARD_WEB_HOST and WEB_PORT under PSGI; version in a
flat routes.json. No documented key is wholly absent from the code.

## Limits

Injection lists are the downstream-read keys found by receiver sweep;
a key read only through a generic hash walk would not show, and none
was found in the render paths read. Re-enumerate at the final master:
tickets landing after 413db3b91 will move this denominator again.
