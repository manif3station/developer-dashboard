# CLI coverage unit list (issue 555, AC2)

Verified at origin/master 413db3b919bfe2d4adf488d94d43397033caefbd,
stacked on the CLI examples draft. This is the published denominator,
not a bare number: every unit is named, and units outside the public
`d2` frame are named-excluded with a reason rather than silently
dropped. It lives in the tree, not the wiki: the wiki is user and
technical documentation only, so CI, Jenkins, test seams and
maintainer tooling are recorded here and never published there.

## Method

Independent enumeration from code by a second person, checked against
the catalogue. The command, alias, action and option tables
below are generated from `Developer::Dashboard::InternalCLI`
(helper_names, helper_aliases) and `Developer::Dashboard::CLI::Help`
(%ACTION_ORDER, %OPTIONS) by parsing those tables, then hand
adjudicated against every parser read directly: bin/d2,
share/private-cli/_dashboard-core and the helper assets, CLI/*.pm,
xlib/Ps1Engine.h, SkillDispatcher, the Platform runnable-file rules,
install.sh, install.ps1, app.psgi, bin/, script/, updates/ and
native/. Getopt::Long behaviour was probed by running it. Re-running
the table parse must reproduce 70 catalogue actions and, under the
counting rule below, 169 canonical option spellings; a drift in
either number means this list is stale.

Counting rules. A command is one switchboard word. An action is one
dispatched form under a command, including forms the catalogue table
does not carry. Option spellings are canonical spellings per distinct
parser: scope variants of one parser count once (bare api is api ls;
stop, restart and log with web are the same parser as the bare
command), the dead source spelling is out, --help/-h help routing is
a special form, and the Getopt::Long abbreviation and case family is
one documented family, not hundreds of units. A positional slot is
one named slot; a variadic tail is one, standard input is none, a
scope word is one. Special forms are grouped, each group named.

## Commands (41)

39 registered helpers plus version plus help, name for name:

jq, yq, tomq, propq, iniq, csvq, xmlq, of, open-file, workspace,
file, files, path, paths, ps1, encode, decode, indicator, collector,
config, auth, api, ask, init, cpan, page, action, docker, serve,
stop, restart, log, shell, doctor, housekeeper, skills, which,
upgrade, complete, version, help.

The help catalogue has 43 keys: those 40 with entries (help has none)
plus docker development, docker compose and the dead source entry.

## Aliases (6)

pjq to jq, pyq to yq, ptomq to tomq, pjp to propq, skill to skills,
logs to log.

## Switchboard shapes (3 named, 5 shapes)

1. Custom command, which splits into a plain file and a
   directory-backed command (runners below).
2. Dotted skill command, which splits into plain, nested,
   __init__ and the native version fallback.
3. Bare skill name.

Built-in helpers, version and help are resolved before those shapes.

## Actions and dispatched forms (78)

70 catalogue actions, generated from %ACTION_ORDER:

1. `d2 action run`
2. `d2 api ls`
3. `d2 api add`
4. `d2 api rm`
5. `d2 auth add-user`
6. `d2 auth list-users`
7. `d2 auth remove-user`
8. `d2 collector write-result`
9. `d2 collector status`
10. `d2 collector list`
11. `d2 collector job`
12. `d2 collector output`
13. `d2 collector inspect`
14. `d2 collector log`
15. `d2 collector run`
16. `d2 collector start`
17. `d2 collector stop`
18. `d2 collector restart`
19. `d2 config init`
20. `d2 config show`
21. `d2 docker compose`
22. `d2 docker list`
23. `d2 docker enable`
24. `d2 docker disable`
25. `d2 docker development`
26. `d2 docker development enable`
27. `d2 docker development disable`
28. `d2 file resolve`
29. `d2 file locate`
30. `d2 file add`
31. `d2 file del`
32. `d2 file list`
33. `d2 indicator set`
34. `d2 indicator list`
35. `d2 indicator refresh-core`
36. `d2 page new`
37. `d2 page save`
38. `d2 page list`
39. `d2 page show`
40. `d2 page encode`
41. `d2 page decode`
42. `d2 page urls`
43. `d2 page render`
44. `d2 page source`
45. `d2 path resolve`
46. `d2 path locate`
47. `d2 path cdr`
48. `d2 path complete-cdr`
49. `d2 path add`
50. `d2 path del`
51. `d2 path rm`
52. `d2 path project-root`
53. `d2 path list`
54. `d2 restart web`
55. `d2 stop web`
56. `d2 log web`
57. `d2 serve logs`
58. `d2 serve workers`
59. `d2 shell bash`
60. `d2 shell zsh`
61. `d2 shell sh`
62. `d2 shell ps`
63. `d2 shell powershell`
64. `d2 shell pwsh`
65. `d2 skills install`
66. `d2 skills uninstall`
67. `d2 skills enable`
68. `d2 skills disable`
69. `d2 skills list`
70. `d2 skills usage`

71. `d2 of grep` - content search, search tool arguments follow.
72. `d2 of rg`
73. `d2 open-file grep`
74. `d2 open-file rg`
75. `d2 collector logs` - accepted spelling of collector log.
76. `d2 log all` - the default scope, spelled out.
77. `d2 log -t collector [name]` - the collector log scope, reachable
    only options-first or after `--`: the core blocks collector only
    as the first argument, so plain `d2 log collector` dies "no
    longer supported" while `d2 log -t collector demo`,
    `d2 log -n 5 collector` and `d2 log -- collector [name]` run the
    scope parser, with an optional collector name. -t is timestamps,
    not tail. Prefer `d2 collector log [name]`; this form is
    documented because it runs, not recommended.
78. `d2 skills _exec <skill> <command> [args...]` - internal, and
    reachable. This is the dotted skill dispatch re-entry; typed
    directly it dispatches any skill command, bypassing the
    switchboard installed-skill check shape. Help routing deliberately
    exempts it, so arguments from _exec onward belong to the skill.
    It is not in the public catalogue or the wiki on purpose: the
    supported spelling is `d2 <skill>.<command>`. Documented here as
    internal so the denominator is honest.

## Canonical option spellings (169, 41 parsers)

Generated from %OPTIONS under the rule above, with collector list
--output/-o restored (the parser accepts it; see the defect flag
below) and the duplicate serve workers key counted once. Negations
are inside these numbers, for example --no-ssl, --no-fix,
--no-dry-run, --no-enabled, --no-disabled, --no-print, --no-online,
--no-edit, --no-color and --no-no-indicators.

| Parser | Count | Canonical spellings |
|---|---:|---|
| `d2 api add` | 6 | `--key` `--secret` `--maybe-secret` `--route` `--output` `-o` |
| `d2 api ls` | 3 | `--output` `-o` `--key` |
| `d2 api rm` | 4 | `--key` `--route` `--output` `-o` |
| `d2 ask` | 13 | `--claude` `--codex` `--copilot` `--gemini` `--nova` `--model` `-m` `--file` `-f` `--new` `--reset` `--no-memory` `--docs` |
| `d2 collector list` | 2 | `--output` `-o` |
| `d2 collector log` | 4 | `-t` `-f` `-n` `--tail` |
| `d2 collector restart` | 7 | `--output` `-o` `--host` `--port` `--workers` `--ssl` `--no-ssl` |
| `d2 collector stop` | 7 | `--output` `-o` `--host` `--port` `--workers` `--ssl` `--no-ssl` |
| `d2 docker compose` | 6 | `--addon` `--mode` `--service` `--project` `--dry-run` `--no-dry-run` |
| `d2 docker list` | 4 | `--enabled` `--no-enabled` `--disabled` `--no-disabled` |
| `d2 doctor` | 2 | `--fix` `--no-fix` |
| `d2 file add` | 4 | `--create` `-c` `--output` `-o` |
| `d2 file del` | 2 | `--output` `-o` |
| `d2 file list` | 2 | `--output` `-o` |
| `d2 file locate` | 2 | `--output` `-o` |
| `d2 files` | 2 | `--output` `-o` |
| `d2 housekeeper` | 2 | `--dry-run` `--no-dry-run` |
| `d2 log` | 4 | `-t` `-f` `-n` `--tail` |
| `d2 of` | 6 | `--print` `--no-print` `--line` `--editor` `--online` `--no-online` |
| `d2 open-file` | 6 | `--print` `--no-print` `--line` `--editor` `--online` `--no-online` |
| `d2 path add` | 4 | `--create` `-c` `--output` `-o` |
| `d2 path del` | 2 | `--output` `-o` |
| `d2 path list` | 2 | `--output` `-o` |
| `d2 path locate` | 2 | `--output` `-o` |
| `d2 path rm` | 2 | `--output` `-o` |
| `d2 paths` | 2 | `--output` `-o` |
| `d2 ps1` | 9 | `--jobs` `--cwd` `--mode` `--color` `--no-color` `--max-age` `--width` `--no-indicators` `--no-no-indicators` |
| `d2 restart` | 7 | `--output` `-o` `--host` `--port` `--workers` `--ssl` `--no-ssl` |
| `d2 serve` | 15 | `--host` `--port` `--workers` `--ssl` `--no-ssl` `--editor` `--no-editor` `--endit` `--no-endit` `--indicator` `--no-indicator` `--indicators` `--no-indicators` `--foreground` `--no-foreground` |
| `d2 serve logs` | 4 | `-t` `-f` `-n` `--tail` |
| `d2 serve workers` | 2 | `--host` `--port` |
| `d2 skills disable` | 2 | `--output` `-o` |
| `d2 skills enable` | 2 | `--output` `-o` |
| `d2 skills install` | 6 | `--ddfile` `--notest` `--branch` `-b` `--output` `-o` |
| `d2 skills list` | 2 | `--output` `-o` |
| `d2 skills uninstall` | 2 | `--output` `-o` |
| `d2 skills usage` | 2 | `--output` `-o` |
| `d2 stop` | 7 | `--output` `-o` `--host` `--port` `--workers` `--ssl` `--no-ssl` |
| `d2 upgrade` | 1 | `--dry-run` |
| `d2 which` | 2 | `--edit` `--no-edit` |
| `d2 workspace` | 4 | `-c` `-C` `-d` `--docker` |

Inert spellings, stated plainly: collector stop and collector restart
parse --host, --port, --workers, --ssl and --no-ssl and never use
them, so 10 of the 169 do nothing; only --output/-o and the name act.
Serve workers --host/--port act only when the web service is not
already running. Upgrade takes --dry-run only. Cpan and docker
development parse no options, so cpan takes dash-leading module names
verbatim. Of and open-file --print before grep or rg must be the
exact first token; --no-print, an abbreviation or --line there falls
into the ordinary parser and treats grep as a target.

Code defect flagged, not fixed here: Help.pm %OPTIONS is missing
collector list -o/--output (the usage text has it, the parser in
_dashboard-core accepts it), so TAB completion never offers it; the
same table carries a duplicate serve workers key. This is catalogue
data, but a docs change should not quietly change completion
behaviour: it needs its own ticket with a completion test. Also
flagged: the built-in native grep usage text omits --binary-files and
--silent by name; `d2 ask --docs` still tells agents to run the dead
source command; the ps1 catalogue entry carries an empty options
list and is right only because the renderer falls back to %OPTIONS.

## Positional slots (95)

91 in the catalogue frame, by group: help 2 (command, action tail),
action run 2 (page-id, action-id), ask 1 (question tail), auth 3
(username and password for add-user, username for remove-user),
collector 11 (write-result name and exit-code; name for status, job,
output, inspect, log, run, start, stop and restart), complete 2
(index, words tail), cpan 1 (module tail), the 7 query commands 14
(file and query each), docker 5 (compose arguments tail, enable and
disable service tails, development enable and disable service
tails), file 6 (resolve name, locate root-or-alias and term tail,
add name and path, del name), indicator 5 (set name, label, icon and
status; refresh-core cwd), log scope 1, of 4 (target, patterns tail,
grep arguments tail, rg arguments tail), open-file 4 (the same),
page 9 (new id and title, save id, show id, encode id, decode token,
urls id, render id-or-file, source id-or-token), path 10 (resolve
name, locate term tail, cdr name and term tail, complete-cdr index
and words tail, add name and path, del name, rm name), restart scope
1, serve workers 1 (count), shell 1 (shell value), skills 5 (install
source tail; repo-name for uninstall, enable, disable and usage),
stop scope 1, which 1 (command), workspace 1 (name).

Plus 4 outside that frame: the log collector name, and skills _exec
skill, command and arguments tail. Total 95. Standard input slots
(encode, decode, collector write-result, page save, queries with no
file) are not positionals under the rule.

## Special forms and values (24 groups)

1. Bare d2: usage, exit 1.
2. Global --help and -h, and `d2 help --help` / `d2 help -h`.
3. Help path: `d2 help [command [action [sub]]]`, alias targets
   included.
4. Command help and trailing help, and --help/-h at any position in
   the command arguments. Consequence, stated: help swallows a
   legitimate positional, so a collector or page literally named
   help cannot be named that way, and `d2 ask help` can never ask
   that question.
5. Delegated help exceptions: of grep forwards help to the search
   tool. For docker compose the spelling decides before the
   position does. A literal help word after compose never claims
   dashboard help itself, trailing or not and selectors or not: the
   compose entry takes passthrough arguments, so the trailing-help
   guard refuses it even when the selectors-only check below passes,
   and a help word with anything after it is not even a
   trailing-help candidate: only a --help or -h in the same line can
   still claim the request, as below.
   So `d2 docker compose help`, `d2 docker compose --service web
   help` and `d2 docker compose --service web help up` all leave the
   word in the Compose arguments, never the wrapper text. (Seam: the
   generic footer of the printed compose help still offers `d2
   docker compose help` beside `--help`; only the flag form works.)
   The flags are the other way round. The first exact --help or -h
   decides, and it prints dashboard help when everything between
   compose and that flag is dashboard selectors in their exact
   spellings and nothing else: --addon, --mode, --service and
   --project, each covering the token after it as its value or
   carrying it with =, plus --dry-run and --no-dry-run. A
   value-taking selector covers the next token whatever it is, so
   even `d2 docker compose --service --help`, the flag standing in
   the value slot, prints dashboard help, and tokens after a claimed
   flag are ignored, so `d2 docker compose --service web --help up`
   prints it too, and `d2 docker compose --service help --help`
   prints it on the flag, the word standing as the selector value.
   Any token before the flag that no selector covers leaves it in
   the Compose arguments instead: the operation word, a Compose
   global such as -f, `--`, a literal help word, and an abbreviated
   or single-dash selector such as --serv alike, so `d2 docker
   compose up --help`, `d2 docker compose -f compose.yml --help` and
   `d2 docker compose help --help` show no dashboard help. Left in
   the Compose arguments is not always run by Compose either: the
   dashboard selectors are still consumed on that path wherever they
   stand before a `--` (below), so when the dashboard dry run is in
   effect the dry-run JSON prints and Compose does not run at all -
   `d2 docker compose --dry-run help` and `d2 docker compose up
   --dry-run --help` are neither dashboard help nor Compose help.
   The wrapper text itself is `d2 help docker compose`, `d2 docker
   help compose`, or `d2 docker compose --help` / `-h` with
   selectors only before the flag; `d2 docker --help compose` is the
   docker help, the flag standing before compose.
6. Version ignoring its arguments, unless they ask for help. There
   is no --version and no -v anywhere.
7. The `--` terminator.
8. The Getopt::Long family (below).
9. The pass_through pair: housekeeper and docker compose.
10. `d2 path add .`
11. `d2 path add <name> .`
12. Path del/rm `.` with the basename fallback, which can remove a
    same-named alias pointing elsewhere.
13. Query `.`, `$d`, `$d.` paths and Perl expressions; the query
    commands join all non-file words into one query, and `.` and `$d`
    alone mean the whole input.
14. Ps1 five modes (compact, extended, tmux-status, tmux-status-top,
    tmux-status-bottom) plus the unknown-mode fallback to the
    ordinary prompt.
15. Shell .exe, path and case forms (below).
16. -o json or table, and collector list csv as the one extra value.
17. The collector logs spelling.
18. Bare api meaning api ls.
19. Docker compose --dry-run with no operation.
20. Of targets: file:line, Perl module and Java class targets.
21. Workspace name from the environment (WORKSPACE_REF, TICKET_REF).
22. Skill __init__ and the native version fallback (below).
23. Custom directory runners and extensionless suffixes (below).
24. Hooks [[STOP]], and silent unknown actions and ignored leftovers
    (below).

## The Getopt::Long family, stated once

No Configure call stands anywhere except housekeeper and docker
compose, so Getopt::Long defaults apply to every other parser, probed
live rather than assumed. Accepted beyond the canonical spellings:
unique abbreviations (--hos; `d2 ask --hel` reaches Ask's own usage,
because the switchboard intercepts only exact --help/-h, and that
usage text differs from the catalogue), case-insensitive long names
(--HOST=x), single-dash long names (-host, -tail=3), --o and --t,
-o=json, --x=y, the `--` terminator, and permutation, so options may
follow positionals. Not accepted: bundling (-tf), underscores
(--dry_run), and -ojson. Abbreviations are a convenience, not a
contract: adding an option can make a once-unique prefix ambiguous,
so scripts should spell options in full.

Exceptions. Housekeeper and docker compose set pass_through,
no_getopt_compat and no_auto_abbrev, so no abbreviations there and
unknown options pass through silently; housekeeper ignores them
entirely. Workspace has no Getopt::Long parser at all
(split_workspace_change_dir_args in CLI/Ticket.pm): only the exact
tokens -c, -C, -d and --docker are recognised, so --DOCKER does not
enable Docker mode and `d2 workspace demo -C --DOCKER` dies saying
-C requires -d/--docker. The ps1 native C parser emulates the same
family: abbreviations, case-insensitive, single dash, and no- and
no_ negation, with one seam: the negation prefix is matched
case-sensitively (starts_with is strncmp), so --NO-COLOR is rejected
as an unknown option rather than turning colour off, --no-COLOR
works, and a full name such as --NO-INDICATORS still matches in any
case because the full name is tried first.

## Native Windows grep parser (16 long, 16 short)

On Windows with no system grep, `d2 of grep` and `d2 open-file grep`
run the product's own parser, not a passthrough, so its options are
product units. Long: --regexp, --directories, --binary-files,
--recursive, --ignore-case, --invert-match, --word-regexp,
--line-regexp, --fixed-strings, --extended-regexp, --line-number,
--with-filename, --no-messages, --quiet, --silent, --text, with
=value forms where a value is taken. Short: e d r R i v w x F E n H s
q a I, bundled, with -ePATTERN and -dMODE only when the whole joined
token is letters (the token test is -[A-Za-z]+): -eerror42 is
reported as an unsupported option, so a pattern holding digits or
punctuation takes -e error42 or --regexp=error42. Plus `--`, `-` for
standard input, pattern and path slots, --binary-files taking text,
binary or without-match, and -d taking read, skip or recurse. Any
other option is reported as unsupported rather than searched with
the wrong meaning. With a system grep present the arguments belong to
that grep, and rg arguments always belong to rg, subject to the help
routing exception.

## Docker Compose wrapper globals

Before the operation word, the wrapper itself consumes and reorders
-f/--file/--file=, --project-directory with or without =, -p and
--project-name (including -pNAME), --env-file, --profile, --ansi,
--progress and --parallel, all value-taking with = forms. Other
dash-leading words before the operation are carried as global
arguments. The 6 dashboard selectors (--addon, --mode, --service,
--project, --dry-run, --no-dry-run) are the canonical units above,
and they are parsed first, by GetOptionsFromArray over the whole
argument list, so they permute: each is consumed wherever it stands
before a `--`, after the operation word included. Probed with the
same Configure settings: up --dry-run leaves only up and takes the
dashboard dry-run branch, and up --service web -d leaves up -d. The
escape is `--` before the operation word: `d2 docker compose -- up
--dry-run` stops selector parsing, and _compose_argument_parts then
drops the `--` and passes the rest through, with one rewrite that
applies with or without the `--`, because resolve() runs it on the
passthrough arguments first: in exec, an exact dashboard command
word immediately after the service name (exec flags and their values
skipped first) becomes d2, so `d2 docker compose -- exec app
dashboard version` runs d2 version in the container. No other word
is rewritten, and run is not rewritten at all. A `--` after the
operation word is not dropped; it is passed to Compose literally.
Apart from the selectors and that one exec rewrite, everything
after the operation word belongs to Compose.

## Skill version fallback, runners, suffixes, shell

`d2 <skill>.version`: when the skill ships no cli/version, the
dispatcher answers natively from a raw VERSION= line in the skill
.env, and otherwise prints "no version number found" and exits 0.

Directory-backed custom command runners, in order: run, run.pl,
run.ps1, run.cmd, run.bat, run.sh, run.bash. Extensionless command
and hook suffixes: .pl, .py, .js, .go, .java, .ps1, .cmd, .bat, .sh,
.bash, plus PATHEXT on Windows.

Shell: the value accepts the 6 names, powershell.exe and pwsh.exe, a
path, and any case (/bin/BASH works: directories are stripped and the
name lower-cased). The PowerShell bootstrap defines cdr, dd_cdr,
which_dir and Get-DashboardTarget; the last is the target-selection
function the other helpers call, defined in your session all the
same.

## Silent no-ops and ignored arguments, complete list

Unknown or missing action after collector, indicator, config, auth,
page or action: silent no-op, exit 0. Bare `d2 docker` prints usage
and exits 0 (its own usage text, which differs from catalogue help;
the docker help branch behind it is shadowed by help routing).
`d2 serve` dispatches logs to the web logs and workers N to the
worker setting (both catalogued above); any other, unrecognised word
is ignored and it serves. `d2 version
<anything>` ignores it unless it asks for help. Init, encode, decode,
doctor and housekeeper ignore extra arguments. `d2 path complete-cdr`
with no index defaults to 0. There is no skills update action and no
d2 ticket command; complete and path complete-cdr are the only
completion commands.

## Environment-driven CLI inputs

WORKSPACE_REF and TICKET_REF (workspace name), VISUAL and EDITOR for
of, open-file and which --edit, DEVELOPER_DASHBOARD_PROGRESS,
ANTHROPIC_API_KEY and NOVA_API_KEY for ask backends,
DEVELOPER_DASHBOARD_MAIN_GATE, DEVELOPER_DASHBOARD_COMMAND and
DEVELOPER_DASHBOARD_ENTRYPOINT for the switchboard and hooks, and
JAVA_HOME and JDK_HOME for of Java source. The full environment
reference is the wiki Environment-Variables page; this list is only
the inputs that change a CLI invocation.

## Hooks

Main gate hooks/ and per-command cli/<cmd>/ or cli/<cmd>.d/; the
plain directory suppresses the .d directory only within the same
runtime layer (_command_hook_roots decides per layer), so a plain
directory in one layer and a .d directory in another both run. A file
named run is skipped. [[STOP]] semantics differ per gate: at the main
gate it stops the invocation with exit 1, in a per-command chain it
only ends the chain and the command still runs. RESULT and
LAST_RESULT carry each hook's captured output and code onward. Doctor
is the one command whose per-command hook output is not streamed, so
its JSON stays clean. Hook standard input is /dev/null. Per-command
hooks get the arguments without the command word; main-gate hooks get
the full line, command word first.

## Core-only commands (6, 12 option spellings, 2 positionals)

Not reachable through bin/d2: canonical_helper_name rejects them, so
any usage string of theirs saying `d2 web-foreground` is false. They
run only as the staged core, ~/.developer-dashboard/cli/dd/
_dashboard-core <name>, and they are how the runtime starts its own
long-lived processes. Supported and reachable truthfully means this:
they exist, the runtime uses them, and a user typing them by hand is
outside the supported surface. Name-excluded from the public
denominator and the wiki for that reason, listed here so the
exclusion is explicit.

- web-foreground --host --port --workers --ssl --no-ssl
- system-menu-foreground [items-file service-pid], items JSON on
  standard input
- web-ssl-backend-foreground --host --port --workers
- collector-loop-foreground --name --runtime (--runtime is accepted
  and ignored)
- collector-worker-foreground --name --loop-pid
- collector-supervisor-foreground, no arguments

Also logs as a core command word, and complete's dead second branch.

## Dead units, documented as dead

- `d2 source --files`: catalogue entry, helper asset and CLI/Source.pm
  exist, but source is not a registered helper and is never staged, so
  it answers Unknown d2 command and exits 1, unless a user custom
  command of that name exists. `d2 help source` works; `d2 source
  --help` does not. `d2 ask --docs` still advertises it: defect
  flagged above.
- `d2 stop collector` and `d2 restart collector`: explicit die in the
  core. RuntimeControl's collector scope and target slot for those
  commands are dead code through d2, which is exactly why the
  options-first log collector form lives.
- Ask's own --help/-h spec, shadowed for the exact spellings; only an
  abbreviation reaches it.
- The docker help/-h/--help branch, shadowed the same way; only bare
  `d2 docker` reaches that usage text.
- No --version, no -v, no skills update, no d2 ticket command
  (run_ticket_command has no command word).

## Named-excluded: installers, scripts, CI and tooling

Excluded from the public denominator, each with its reason; the
installer and CI material is carried by the operator reference
instead (below). Installer CI routes: install.sh --jenkins (anything else
exits 2, no --help) and install.ps1 -Jenkins, case-insensitive,
anywhere in the arguments, other arguments silently ignored, or
DD_INSTALL_JENKINS=1; with DD_INSTALL_OS_OVERRIDE,
DD_INSTALL_DEBIAN_VERSION_ID, DD_INSTALL_UBUNTU_VERSION_ID,
DD_INSTALL_JENKINS, DD_INSTALL_JENKINS_JAVA,
DD_INSTALL_JENKINS_LIST_DIR and DD_INSTALL_JENKINS_AGENT_ROOT. Reason:
CI machinery, not user or technical product documentation; the
supported install routes are in the wiki Setup page. The team lead
has since ruled that an operator-facing reference does exist: the wiki
Operator-Reference page (PR 578) carries the installer CI routes,
the proof legs, the coverage gate and the repository scripts, so
these units are excluded from the public CLI denominator only, not
left undocumented.

App.psgi takes no arguments; DEVELOPER_DASHBOARD_WEB_HOST and _PORT are
documented in its POD and the wiki HTTP-API page. Makefile.PL
EXE_FILES is bin/d2 only, so bin/d2 is the one shipped executable.

Repo tooling, excluded from the distribution: script/sync-wiki --src
--out --allow-dirty --allow-unpublished --canonical-origin,
bin/sync-readme-from-pod --stdout (other arguments ignored),
script/cpan-audit-project <isolated-perl5-root>, script/draw-*.py
(six, one optional output path each), updates/01 to 03 and
.dd-perl5lib-runner.pl (no own options), and the native system-menu
helpers (standard input protocol, no arguments; GTK may eat its own
flags on Linux). Reason: maintainer tooling, not shipped, not wiki.

## Totals

41 commands, 6 aliases, 3 switchboard shapes in 5 forms, 78 actions
and dispatched forms, 169 canonical option spellings across 41
parsers, 95 positional slots, 24 special-form groups, 32 native grep
spellings per grep form, the Compose wrapper globals, one
Getopt::Long family with three exceptions, 6 core-only commands
name-excluded, the dead units named, and the installer and tooling
units name-excluded with reasons. User-facing text for everything
supported stands in the bin/d2 manual and the help catalogue, which
generate the wiki CLI pages; this file is the denominator they are
checked against.
