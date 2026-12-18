# CLI coverage unit list (issue 555, AC2)

Source tree checked: cdf579729e1ebc447b4efce60ac4f194222feaa3, the
base this list stands on. It was re-read and probe-run for issue 588
on 5fe5bcda on 17 December 2026, then recomposed onto cdf57972 the
same day and re-checked against what had merged since: the CLI
parsers, dispatch and catalogue tables are unchanged in code (the
merged changes in between are documentation, the wiki sync page
list, and issue 552 collector run internals, whose output cap is
named below), so no count or parser claim moved. An earlier draft
said 413db3b9 while standing on a later base; that stamp was wrong
and is not repeated. This is
the published denominator, not a bare number: every unit is named,
and units outside the public `d2` frame are named-excluded with a
reason rather than silently dropped. It lives in the tree, not the
wiki. The wiki is user and technical documentation plus one
operator reference page for installer and continuous integration
material; test seams, core-only commands and the internal skill
re-entry are recorded here and never published there. Where the
product behaves badly this list says "known defect, not contract"
and states what happens today; no defect below is a promise.

## Method

Independent enumeration from code by a second person, checked
against the catalogue, then a hostile re-read (issue 588) and a
source-first correction pass with live probes. The command, alias,
action and option tables are generated from
`Developer::Dashboard::InternalCLI` (helper_names, helper_aliases)
and `Developer::Dashboard::CLI::Help` (%ACTION_ORDER, %OPTIONS) by
parsing those tables, then hand adjudicated against the parsers and
dispatch read directly: bin/d2, share/private-cli/_dashboard-core
and the helper assets, CLI/*.pm, DockerCompose.pm (where the
Compose globals parse), SkillDispatcher, the Platform
runnable-file rules, xlib/Ps1Engine.h, install.sh, install.ps1,
app.psgi, Makefile.PL, bin/, script/ (including the wiki sync
supplement, a third documentation source, below), integration/,
share/jenkins/, .github/, .clusterfuzzlite/, t/lib/Local, updates/,
docs/images and native/. Behaviour claims were probe-run where the
platform allows it: help routing, the Getopt::Long family and
POSIXLY_CORRECT, queries, the native grep parser, the Compose
argument splitter and exec rewrite, runners and hooks in an
isolated home, ps1, and the exit codes named below. Real Windows
and macOS behaviour, and Jenkins job definitions (none stand in
the tree), were source-traced only.

Reproducing the counts. Parse %ACTION_ORDER: 17 keys, 70 entries.
Parse %OPTIONS as source text: 48 lines carrying 191 spellings,
47 unique keys and 189 spellings once the duplicate is counted
once (serve workers stands twice with identical values, two
spellings each time, issue 583; the built hash has already lost
the first entry, so parsing the hash alone prints 47 keys and
189 spellings and hides the duplicate). Drop
exactly seven keys: api (bare api is api ls), restart web, stop
web and log web (scope spellings of the bare form), source (dead),
and the two empty lists cpan and docker development. That leaves
40 forms and 167 spellings. Restore one named form the table is
missing, collector list --output/-o, which the parser in
_dashboard-core accepts and TAB completion never offers (issue
583): 41 forms, 169 spellings. The restoration is part of the
rule, so a re-run that omits it and prints 167 has not followed
the rule, and a drift in 70, 167 or 169 means this list is stale.

Counting rules. A command is one canonical switchboard word; alias
words and the global help flags are counted beside it, not inside
it. An action is one dispatched form under a command, including
forms the catalogue table does not carry; a catalogue entry that
only prefixes further actions is not a dispatched action. Option
spellings are canonical spellings per catalogued form, not per
parser function: several forms share one parser (named below) and
several more share helper code, so a per-function count would
depend on where the sharing line is drawn and is not the
denominator. The dead source spelling is out, --help/-h help
routing is a special form, and the Getopt::Long abbreviation and
case family is one documented family, not hundreds of units. A
positional slot is one named slot in the catalogue frame; a
variadic tail is one, standard input is none, a scope word is one.
Special forms are grouped, each group named.

Documentation sources, all three. User text stands in the bin/d2
manual and the help catalogue, and script/sync-wiki hardcodes a
supplement (dispatched forms the catalogue does not spell out,
switchboard forms, area introductions) that it checks only for a
marker string in source. A claim can therefore be right in the
catalogue and wrong in the supplement; issue 588 found exactly
that for grep help and Compose, and the supplement is corrected
with the rest.

## Commands (41 canonical, 49 built-in switchboard tokens)

39 registered helpers plus version plus help, name for name:

jq, yq, tomq, propq, iniq, csvq, xmlq, of, open-file, workspace,
file, files, path, paths, ps1, encode, decode, indicator, collector,
config, auth, api, ask, init, cpan, page, action, docker, serve,
stop, restart, log, shell, doctor, housekeeper, skills, which,
upgrade, complete, version, help.

The switchboard also accepts the 6 alias words below and the
global --help and -h, so 49 built-in tokens resolve before any
custom or skill command. The help catalogue has 43 keys: those 40
with entries (help has none) plus docker development, docker
compose and the dead source entry.

## Aliases (6)

pjq to jq, pyq to yq, ptomq to tomq, pjp to propq, skill to skills,
logs to log.

## Switchboard shapes (3 families, 7 forms)

1. Custom command, which splits into a plain file and a
   directory-backed command (runners below): 2 forms.
2. Dotted skill command, which splits into plain, nested,
   __init__ fallback and the native version fallback: 4 forms.
3. Bare skill name, which needs a runnable cli/__init__: 1 form.

Built-in helpers, version and help are resolved before those
shapes, in the order built-in, custom, dotted, bare. A custom
directory with no runnable runner does not claim the token: the
switchboard falls through to the dotted and bare skill shapes, and
then to unknown command (probed).

## Actions and dispatched forms (79)

70 catalogue entries, generated from %ACTION_ORDER. One of them,
number 25, docker development, is a prefix and not a dispatched
action: bare `d2 docker development` dies with usage, and only
its enable and disable (26 and 27) run. So the catalogue carries
69 dispatched actions, and the 10 dispatched forms below it make
79.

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
    documented because it runs, not recommended. The stop and
    restart collector scopes have no such escape: options-first
    leaves the scope word as a leftover and the usage check dies.
78. `d2 shell powershell.exe` - exact word, normalised to powershell.
79. `d2 shell pwsh.exe` - exact word, normalised to pwsh. No other
    .exe shell word works: bash.exe, zsh.exe, sh.exe and ps.exe all
    die unsupported (probed).
80. `d2 skills _exec <skill> <command> [args...]` - internal, and
    reachable. This is the dotted skill dispatch re-entry and also
    the bare-skill re-entry (the switchboard passes __init__ as the
    command). Typed directly it does not bypass the checks: the
    dispatcher rechecks that the skill is installed and enabled
    and refuses otherwise. Help routing deliberately exempts it, so
    arguments from _exec onward belong to the skill. It is not in
    the public catalogue or the wiki on purpose: the supported
    spelling is `d2 <skill>.<command>`. Documented here as internal
    so the denominator is honest.

The numbering above is the enumeration, 80 lines; the dispatched
denominator is 79 because line 25 does not dispatch.

## Canonical option spellings (169, 41 forms)

Generated from %OPTIONS under the rule above, with collector list
--output/-o restored (the parser accepts it; issue 583) and the
duplicate serve workers key counted once. Negations are inside
these numbers, for example --no-ssl, --no-fix, --no-dry-run,
--no-enabled, --no-disabled, --no-print, --no-online, --no-edit,
--no-color and --no-no-indicators.

Shared parsers, named so the form count is not read as a parser
count: collector stop and restart share one lifecycle option
parser; stop and restart share the runtime lifecycle parser; log
and serve logs share the log parser (collector log has its own);
of and open-file are one helper; path del and rm are one action.
Beyond those five pairs the output-only path forms share a hand
fast parser with a Getopt::Long fallback, so no single
per-function total is claimed.

| Form | Count | Canonical spellings |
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


Inert spellings, stated plainly: collector stop and collector
restart parse --host, --port, --workers, --ssl and --no-ssl and
never use them, and `d2 stop` parses the same five and never uses
them either (only restart passes them on), so 15 of the 169 do
nothing; only --output/-o and the name or scope act there. Restart
uses its host, port, workers and SSL values for that restart only
and does not save them, so `d2 restart web --port N` leaves the
next plain serve on the saved port; serve is the command that
saves settings, every time it runs. Serve workers --host/--port
act only when the web service is not already running, and their
defaults are a hardcoded 0.0.0.0 and 7890, not the saved host and
port: known defect, not contract, flagged for a product ruling in
issue 588, because a one-off workers change on a stopped service
can bind every interface. Upgrade takes the exact sole token
--dry-run only. Cpan, docker enable, docker disable and docker
development parse no options; cpan then validates each word as a
module name and dies "Invalid module name" for dash-leading words,
hyphens and version pins (probed), so no dash-leading name is
taken verbatim. Of and open-file --print before grep or rg must be
the exact first token; --no-print, an abbreviation or --line there
falls into the ordinary parser and treats grep as a target.

Code defects flagged, not fixed here: Help.pm %OPTIONS is missing
collector list -o/--output, so TAB completion never offers it, and
the same table carries a duplicate serve workers key; that is
issue 583, filed with a completion test required, and no docs
change should quietly change completion behaviour. The built-in
native grep usage text names no long form at all (it says "and
their long forms"), not two omitted names. `d2 ask --docs` still
tells agents to run the dead source command (probed). The ps1
catalogue entry carries an empty options list and is right only
because the renderer falls back to %OPTIONS.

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

Two catalogue-slot caveats: path cdr takes one word list that the
resolver splits itself, and file locate reads its first word as a
root only when at least two words stand and that word is a file
alias or a directory; a path alias is not resolved there (probed:
the alias word stayed a search term). Page new title is one word;
further words are ignored, so quote a multi-word title.

Plus 4 outside that frame: the log collector name, and skills _exec
skill, command and arguments tail. Total 95. Standard input is not
a positional under the rule, and the full standard input list is:
encode, decode, collector write-result, ask (piped input supplies
or extends the question), page save, page encode with no id, page
decode with no token, page render with no source, the query
commands with no file, grep and rg arguments that name standard
input for the search tool (the built-in grep form is broken, below),
the open-file chooser when `d2 of` or `d2 open-file` finds more than
one match without `--print` and standard input is a terminal or is
ready to read (with neither, every match is kept and nothing is
read), and the core-only system menu items.

## Special forms and values (24 groups)

1. Bare d2: usage, exit 1. Bare `d2 docker 0` and `d2 docker ""`
   also print the docker usage and exit 0, because the subcommand
   is read with a truthiness test (probed).
2. Global --help and -h, and `d2 help --help` / `d2 help -h`.
   Tokens after a global flag are ignored: `d2 --help compose`
   prints the index.
3. Help path: `d2 help [command [action [sub]]]`, alias targets
   included. It is catalogue-only: `d2 help source` prints the dead
   entry, `d2 help help` dies, `d2 help docker compose up` dies
   unknown help target, and help for a real custom or skill command
   dies unknown command (all probed).
4. Command help, trailing help and --help/-h, with the limit that
   decides most of it: help routing takes the leading positional
   words before the help token as an action path, and the first of
   them must be a catalogue action. So `d2 collector log --help`
   works, but `d2 ask foo --help`, `d2 jq f.json --help`,
   `d2 cpan Foo --help`, `d2 workspace demo --help`,
   `d2 version foo --help`, `d2 version foo help` and
   `d2 collector bogus --help` all die non-zero "Unknown action"
   (probed). Options before the flag end the path, so a flag after
   options alone prints the command help. A collector or page
   literally named help cannot be named in final position, and
   `d2 ask help` can never ask that question; but help is not
   swallowed everywhere: `d2 collector log help -t` runs and names
   the collector help, because help is neither first, final nor a
   flag. Known defect, not contract: a help request whose first
   leading positional is not a catalogue action dies instead of
   printing help; a recognised action first still works with a
   later ordinary positional (`d2 collector run mycollector --help`
   prints the run help, while putting the flag before `run` prints
   the collector root help, so `d2 collector run --help` is the
   action-help form).
5. Delegated help exceptions. Only `d2 of grep` delegates, and only
   the exact token --help is special inside it: that execs the
   system grep, or prints the built-in usage where no system grep
   resolves. -h after of grep is grep's own no-filename flag, not a
   working search: with a system grep it suppresses the filename the
   result decoder needs, so the decoder cannot identify the file
   from an ordinary matching line and dies unable to identify the
   file in the grep output, and the built-in parser reports -h as
   unsupported. A literal help word is the search pattern (probed:
   no files found, not help). `d2 of rg --help`, `d2 open-file grep --help`,
   `d2 open-file grep help` and `d2 open-file rg help` all die
   "Unknown action", because rg and open-file grep are not in the
   passthrough table. Delegation triggers when the word grep stands
   anywhere before the help token, so `d2 of notes grep --help` is
   delegated and then dies in the ordinary parser as an unknown
   option. `d2 of help grep` is not help at all: it runs of with
   target help. `d2 docker help compose up` falls through to the
   core docker usage. Hooks run before all of this: the main gate
   and the per-command chain run before help is resolved, so a
   main-gate [[STOP]] makes even `d2 help` exit 1, and hook output
   can stand in front of help text.
   For docker compose the spelling decides before the position
   does. A literal help word after compose never claims dashboard
   help itself, trailing or not and selectors or not: the compose
   entry takes passthrough arguments, so the trailing-help guard
   refuses it even when the selectors-only check below passes, and
   a help word with anything after it is not even a trailing-help
   candidate: only a --help or -h in the same line can still claim
   the request, as below. So `d2 docker compose help`,
   `d2 docker compose --service web help` and `d2 docker compose
   --service web help up` all leave the word in the Compose
   arguments, never the wrapper text. (Seam: the generic footer of
   the printed compose help still offers `d2 docker compose help`
   beside `--help`; only the flag form works.) The flags are the
   other way round. The first exact --help or -h decides, and it
   prints dashboard help when everything between compose and that
   flag is dashboard selectors in their exact spellings and nothing
   else: --addon, --mode, --service and --project, each covering
   the token after it as its value or carrying it with =, plus
   --dry-run and --no-dry-run. Exact means exact: `--SERVICE web
   --help` is refused by help routing although the selector parser
   itself accepts the case. A value-taking selector covers the next
   token whatever it is, so even `d2 docker compose --service
   --help`, the flag standing in the value slot, prints dashboard
   help, and tokens after a claimed flag are ignored, so `d2 docker
   compose --service web --help up` prints it too, and `d2 docker
   compose --service help --help` prints it on the flag, the word
   standing as the selector value. Any token before the flag that no
   selector covers leaves it in the Compose arguments instead: the
   operation word, a Compose global such as -f, `--`, a literal help
   word, and an abbreviated or single-dash selector such as --serv
   alike, so `d2 docker compose up --help`, `d2 docker compose -f
   compose.yml --help` and `d2 docker compose help --help` show no
   dashboard help. Left in the Compose arguments is not always run
   by Compose either: the dashboard selectors are still consumed on
   that path, in a normal environment, wherever they stand before a
   `--` (below; POSIXLY_CORRECT stops that permutation), so in that
   environment, when the dashboard dry run is in effect the dry-run
   JSON prints and
   Compose does not run at all - `d2 docker compose --dry-run help`
   and `d2 docker compose up --dry-run --help` are neither dashboard
   help nor Compose help. The wrapper text itself is `d2 help docker
   compose`, `d2 docker help compose`, or `d2 docker compose
   --help` / `-h` with selectors only before the flag; `d2 docker
   --help compose` is the docker help, the flag standing before
   compose.
6. Version ignoring its arguments, unless help routing claims them
   (group 4). The switchboard has no --version and no -v of its own,
   and `d2 version --version` just prints the version because the
   word is ignored; but -v is native grep invert-match, compose
   carries --version through as a global argument, and rg, custom
   and skill commands own their own flags. "No -v anywhere" was
   wrong.
7. The `--` terminator, only where a Getopt::Long parser or the
   Compose splitter reads it. It is absent in upgrade (any extra
   token dies), workspace (it becomes the workspace name, probed),
   the query commands (it joins the query), cpan (invalid module
   name), shell (unsupported shell) and the non-Getopt core actions.
   Help routing runs before it, so `d2 ask -- help` is still help.
8. The Getopt::Long family (below).
9. The pass_through pair: housekeeper and docker compose selectors.
10. `d2 path add .`
11. `d2 path add <name> .`
12. Path del/rm `.` with the basename fallback, which can remove a
    same-named alias pointing elsewhere.
13. Query `.`, `$d`, dotted paths and Perl expressions. The first
    argument naming an existing file is the file and every other
    word joins the query, so a second filename is query text, not a
    second input (probed). `.` and `$d` alone mean the whole input;
    `$d.` alone dies as Perl syntax. A plain path needs no quoting
    trick for punctuation: my-key, a.b where a.b is itself a key,
    and a key with a space all resolve, because traversal tries the
    whole remaining dotted string as a key first. Only the $d. form
    is restricted to letters, digits and underscores per segment;
    an expression must mention $d or it is read as a path, and a
    null result prints a blank line (all probed).
14. Ps1 five modes (compact, extended, tmux-status, tmux-status-top,
    tmux-status-bottom) plus the unknown-mode fallback to the
    ordinary prompt.
15. Shell .exe, path and case forms (below).
16. -o json or table, and collector list csv as the one extra value.
    Table does not always mean a table: collector stop and restart
    non-JSON output is bare pid lines, or nothing at all (probed).
17. The collector logs spelling.
18. Bare api meaning api ls.
19. Docker compose --dry-run with no operation.
20. Of targets: file:line, Perl module and Java class targets. A
    direct file, file:line, alias or named source target returns
    before the patterns are read, so patterns beside one are
    ignored, not required to match (probed); patterns must all
    match only in a directory scope search, and a bare directory
    with no pattern prints every file under it. --print prints
    paths only and drops the line. file:line:column does not work:
    the greedy match takes file:line as the filename, no such file
    stands, and the search dies no files found (probed; an earlier
    hostile-read note said the column is dropped, which does not
    reproduce).
21. Workspace name from the environment (WORKSPACE_REF, TICKET_REF).
22. Skill __init__ and the native version fallback (below).
23. Custom directory runners and extensionless suffixes (below).
24. Hooks [[STOP]], and silent unknown actions and ignored leftovers
    (below).

## The Getopt::Long family, stated once

No Configure call stands anywhere except housekeeper and the
docker compose selectors, so Getopt::Long defaults apply to every
other Getopt::Long parser, probed live rather than assumed.
Accepted beyond the canonical spellings: unique abbreviations
(--hos; `d2 ask --hel` reaches Ask's own usage, because the
switchboard intercepts only exact --help/-h, and that usage text
differs from the catalogue), case-insensitive long names
(--HOST=x), case-insensitive short options where the letter is not
taken twice (-C reaches create), single-dash long names (-host,
-tail=3), a leading plus (+host=x), --o and --t, -o=json, --x=y,
negation with or without the dash (--no-dry-run and --nodry-run),
the `--` terminator, and permutation, so options may follow
positionals. Not accepted: bundling (-tf), underscores
(--dry_run, --no_dry-run) and, in Getopt::Long itself, a joined
short value (-ojson). Abbreviations are a convenience, not a
contract: adding an option can make a once-unique prefix ambiguous,
so scripts should spell options in full.

Negation, traced at its sharpest case. `--no-enabled` and
`--no-disabled` exist on exactly one form, `d2 docker list`
(share/private-cli/_dashboard-core: the `enabled!` and `disabled!`
specs, both variables initialised 0, no Configure call on that
path; every other negatable spec in the tree is ssl, dry-run,
editor, endit, indicator, indicators, foreground, fix, print,
online or edit, plus the native ps1 parser). The filters are
independent, so a negation switches its own filter off and never
selects the opposite view: `--no-enabled`, `--no-disabled` and
both together leave the filter at all, the bare command's list;
`--no-enabled` is not disabled-only and `--no-disabled` is not
enabled-only (DockerCompose list_services skips rows only for the
enabled and disabled filter values). Repeated, the last spelling
of each switch wins: `--enabled --no-enabled` is all,
`--no-enabled --enabled` is enabled, `--enabled --no-disabled`
is enabled, `--disabled --no-enabled` is disabled, and
`--enabled --disabled --no-enabled` is disabled, all probed at
the exact parser specs. The usage die is judged after parsing, so
it fires only where both variables are still true, or a positional
remains; `--enabled extra` dies, the conflicting pair with one
side later negated does not. The parser return is unchecked here
like most, below, so `--bogus` and `--enabled=1` warn to standard
error, are removed, and the unfiltered list still prints: known
defect, not contract. The family spellings apply as usual
(`--noenabled`, a unique abbreviation, any case). `d2 skills list`
is not a second case: its parser carries only `o|output=s` and the
manager lists with include_disabled, so enabled and disabled
skills always stand together and a typed `--no-enabled` there is
just an unknown option in an unchecked parser.

Two limits on permutation. POSIXLY_CORRECT=1 in the environment
turns Getopt::Long POSIX: options after the first positional stay
positional, +host is not an option, and `d2 docker compose up
--dry-run` no longer has its selector consumed (probed at the
parser). And a scope word read before the parser runs is not
rescued by permutation: `d2 stop --host x web` dies with usage
because web is a leftover, and `d2 serve --port N logs` serves,
because logs must stand first (both probed; the second started a
server in an isolated home).

Unknown options. Only four parsers check the Getopt::Long return
value: ask, of/open-file, the log parser and skills install. Every
other Getopt::Long parser lets the warning go to standard error,
the unknown option is removed, and the command proceeds and can
exit 0: `d2 doctor --dry_run`, `d2 api ls --bogus`,
`d2 collector log --bogus` and `d2 paths --bogus` all ran (probed),
and serve and the core-only foreground commands are built the same
way, so a misspelled serve option can start the server with saved
settings. Known defect, not contract: read standard error, and do
not treat exit 0 as proof the options were understood.

Exceptions, more than three. Housekeeper and docker compose
selectors set pass_through, no_getopt_compat and no_auto_abbrev:
no abbreviations and no leading plus there, and unknown options
pass through silently, but case is still ignored and a single dash
still works, so --DRY-RUN and -service web are consumed (probed).
Shapes the pass-through parser cannot take stay in the arguments
instead of dying: -service=web, --dry-run=1 and a valueless
trailing --service all pass through to Compose or are ignored by
housekeeper. The output-only path forms (paths, path locate, del,
rm and list) run a hand fast parser first, which accepts -ojson
and -o=json and falls back to Getopt::Long for anything else
dash-leading, so the joined short value works there and only there
(probed). Workspace recognises only the exact tokens -c, -C, -d and
--docker anywhere in the line, so --DOCKER does not enable Docker
mode and every other word is name text. Upgrade accepts the exact
sole token --dry-run and dies on anything else, --dry included.
The query commands, cpan, shell, complete, encode, decode and the
native grep parser have no Getopt::Long at all. The ps1 native C
parser is its own emulation with a hand fast path in front:
abbreviations, any case, a single dash, and no- and no_ negation
with a case-sensitive prefix, so --NO-COLOR is unknown while
--no-COLOR works and a full name such as --NO-INDICATORS still
matches. It does not permute (the first positional or `--` ends
option parsing), takes no +color and no --nocolor, and an unknown
or ambiguous option warns, stops the parse where it stands, drops
every later option, and the prompt still renders and exits 0 (all
probed). Known defect, not contract.

## Native Windows grep parser (16 long, 16 short)

System grep is attempted first on every platform. The built-in
parser runs only on real Windows where that attempt exits 1 and no
grep resolves in PATH, so its options are product units there and
a passthrough everywhere else. Long: --regexp, --directories,
--binary-files, --recursive, --ignore-case, --invert-match,
--word-regexp, --line-regexp, --fixed-strings, --extended-regexp,
--line-number, --with-filename, --no-messages, --quiet, --silent,
--text, with =value forms where a value is taken. Short: e d r R i
v w x F E n H s q a I, bundled, with -ePATTERN and -dMODE only when
the whole joined token is letters (the token test is -[A-Za-z]+):
-eerror42 is reported as an unsupported option, so a pattern
holding digits or punctuation takes -e error42 or --regexp=error42.
Plus `--`, pattern and path slots, --binary-files taking text,
binary or without-match, and -d taking read, skip or recurse. One
parser serves both grep forms, so 32 spellings is the parser total,
not a per-form total to add twice.

Limits and defects, probed at the parser. Options must stand before
the positional pattern: after it, --count and -i are read as paths
and die no such file, so "any other option is reported as
unsupported" holds only in option position. -s and --no-messages
suppress nothing (a missing file still dies), -I and -E change
nothing, -n and -H change nothing because file and line always
print, --binary-files=binary and without-match do nothing and do
not clear -a, and -q with a match returns no lines, which the
caller reports as no files found. Standard input is broken: `-` or
no path makes the parser emit "(standard input)" lines, and the
caller then requires an existing file and dies "Unable to identify
file in grep output" whenever it matches. Known defect, not
contract: do not document `-` as a working unit. With a system grep
present the arguments belong to that grep, and rg arguments belong
to rg, subject to the help routing deaths in group 5.

## Docker Compose wrapper globals

Before the operation word, the wrapper itself consumes and reorders
a named set, and the shapes differ per name (probed at the
splitter). -f and --file take the next token, --file=PATH works and
--file= with no path dies, but -f=x.yml and -fx.yml are not files:
they fall to the global arguments unchanged. --project-directory
takes a separate or = value, dies without one, and a repeat keeps
the last. -p, --project-name, --env-file, --profile, --ansi,
--progress and --parallel take a separate value (missing dies) or
an = value, -pNAME works, and an empty = value such as --profile=
is carried as written. Any other dash-leading word before the
operation is carried as one global argument with no value taken, so
an unknown value-taking global turns its value into the operation:
`--log-level debug up` runs operation debug. Known defect, not
contract. --version is carried the same way.

The 6 dashboard selectors (--addon, --mode, --service, --project,
--dry-run, --no-dry-run) are the canonical units above, and they
are parsed first, by GetOptionsFromArray over the whole argument
list, so they permute in a normal environment: each is consumed
wherever it stands before a `--`, after the operation word
included, and POSIXLY_CORRECT stops that. The escape is `--` before
the operation word: `d2 docker compose -- up --dry-run` stops
selector parsing, and the argument splitter then drops the `--`.
One exception: when the operation arguments ask for help, the
materialiser returns the original command unchanged, literal `--`
and all, so the drop is not universal. A `--` after the operation
word is passed to Compose literally.

The exec rewrite applies with or without the `--`, because resolve
runs it on the passthrough arguments first: in exec, an exact
dashboard command word immediately after the service name becomes
d2. The flags skipped with their values are a fixed list, -e,
--env, -u, --user, -w, --workdir and --index, plus their = forms;
any other dash token is skipped alone, so `exec --detach-keys
ctrl-p app dashboard` is not rewritten, because ctrl-p is read as
the service. `exec -- app dashboard` is rewritten. No other word
is rewritten, and run is not rewritten at all (all probed).

Apart from the selectors and that one exec rewrite, the operation
arguments are Compose's, but the command around them is not a plain
passthrough: a real run infers services from the arguments, runs
docker compose config, replaces the file stack with a materialised
merged file and injects --project-directory. A dry run never
materialises, so the command in its JSON is the unresolved file
list plus the passthrough arguments, not the command a real run
executes. Read dry-run JSON as resolution evidence, not as the
final command.

## Skill version fallback, runners, suffixes, shell

`d2 <skill>.version`: an explicit cli/version wins, then a runnable
cli/__init__ wins for any command name at all, version included, and
an unknown dotted command can therefore run the root __init__ instead
of dying. Only with neither does the dispatcher answer natively from
the layered skill .env files, leaf layer first, and otherwise prints
"no version number found" and exits 0. The .env read is one regular
expression, a whole line of optional space, VERSION, =, one
non-space token: quotes stay in the value, and a comment line, an
export prefix, a lowercase key or a trailing comment do not match.

Directory-backed custom command runners. The list in code starts
with the extensionless name run, and run expands every runnable
suffix, so the effective order is: run itself, then on Windows the
PATHEXT candidates, then run.pl, run.py, run.js, run.go, run.java,
run.ps1, run.cmd, run.bat, run.sh and run.bash. The later names in
the code list are unreachable, and run.py, run.js, run.go, run.java
and a Windows run.exe work although an earlier draft never listed
them. Probed: a directory holding run.py and run.sh runs run.py.
`d2 which` carries a differently ordered list in code, but it also
starts with run and the expansion is the same, so it names the same
file; probed on the same directory, which said run.py. An earlier
claim that which can name a different runner does not reproduce.

Suffix matching. No expansion happens when the name already has an
extension. On Unix every candidate needs the executable bit. On
Windows PATHEXT candidates stand before the dashboard suffixes, and
a candidate is runnable by extension with conditions: .pl and .ps1
always, .py only with a Python in PATH, .js only with node, .go and
.java always, .com, .exe, .bat and .cmd always, .sh and .bash only
with a POSIX shell, and anything with a shebang. Because hook
directories are read entry by entry and each entry is resolved, a
non-runnable foo beside a runnable foo.py can run foo.py twice, once
for each entry. Known defect, not contract.

Shell: the value accepts the 6 names, powershell.exe and pwsh.exe, a
path, and any case (/bin/BASH works: directories are stripped and
the name lower-cased). With no value the native shell is pwsh or
powershell on Windows, and elsewhere the basename of SHELL, with no
fallback when that name is unsupported: SHELL=fish dies unsupported
shell (probed). Dispatch stages the managed helpers first on a fresh
or stale runtime, so no shell form is purely read-only on first use;
the PowerShell forms also write both cache files. The sh bootstrap
defines cdr, dd_cdr and which_dir and has no completion; bash and
zsh add completion, and PowerShell adds Get-DashboardTarget,
completion and the prompt. Extra arguments after the shell word are
ignored.

## Catalogue descriptions, corrected facts

Issue 588 traced about 180 catalogue specifics; the corrected facts
that the catalogue and manual now carry, grouped so none is dropped:

- Auth: list-users prints full user records, salt, password_hash,
  scheme, iterations, role and updated_at included, not usernames;
  add-user prints the same record and silently replaces an existing
  user; the username is 1 to 64 letters, digits, dot, dash or
  underscore and the password at least 8 characters; removing an
  unknown user exits 0 and still claims removed. Known defect, not
  contract: credential material in list output needs a product
  ruling (the list-users half stands in issue 573), and no page
  should present it as a feature or show a real record.
- API: add needs a key plus a secret, a maybe-secret or a route, so
  the optional-looking bare forms die; --route /ajax exactly is
  accepted; routes for a new key need a secret first; list JSON
  includes the stored secret digest. Same defect class as auth.
- Ask: an API backend failure dies with the HTTP status line only;
  --no-memory also sends no history and skips the first-turn docs
  context; the model saved in the transcript is never read back.
- Skills: install -b alone, or a branch with no source or with
  --ddfile, is a usage error exiting 2; --ddfile reads ddfile and
  ddfile.local in the current directory only; usage for an unknown
  skill dies in table form and returns 1 with a JSON error in JSON
  form.
- Page: list, show and render include provider and skill pages, not
  only saved pages; new title is one word; urls are relative
  token URLs, not absolute addresses.
- File locate does not take path aliases (above). Housekeeper
  expired sessions are a count under scanned, never entries in the
  removed list, in dry and real runs alike. Serve background JSON is
  the whole serve result, collectors included where they started,
  and foreground prints no JSON. Upgrade returns 128 plus the signal
  when the installer is killed by one. The complete example is
  environment-dependent: custom and skill commands can add
  candidates beside the built-ins. Config show on a fresh runtime is
  not an empty object (path_aliases stands, and a project layer adds
  its own). Doctor on a hook failure reports ok 0 with issue_count 0
  and the failure under hook_failures. Which cannot resolve version
  (not found), help (help routing claims it) or a bare skill name,
  and resolving a built-in stages its helper. Workspace execs tmux
  only in local mode; Docker mode hands the terminal to the Compose
  exec instead.
- Ps1: the tmux modes ignore --no-indicators, --jobs and --cwd;
  --width counts Unicode codepoints of the plain text, not terminal
  cells; the first part is never moved for overflow and the bottom
  line is never fitted.
- Create: path add and file add with -c or --create create
  immediately, because add resolves the alias it just saved; parents
  are made, the mode is applied to the last directory only, and for
  a file alias the parent directory is made, not the file (probed).
- Examples: 42 of the 43 catalogue keys now carry a working example;
  the dead source entry deliberately has none. Defaults and exit
  notes stand where they differ from the shared contract; "every
  command carries its defaults" was too strong and is not claimed.

Exit 0 surprises, named: unknown collector status, job, output and
inspect (inspect of an unknown collector also prints a garbled
hash-key record, probed; known defect), collector run whatever the
collector itself exited with, because the run record is the result
(a run's kept standard output and error are each capped at
1,000,000 bytes, head and tail behind an elided marker carrying the
true count, issue 552; indicator templates still judge the complete
standard output),
unknown path and file del, auth remove of an unknown user, docker
enable and disable of a service that does not exist (markers are
written anyway, probed), a decode token that fails to inflate
(nothing prints, indistinguishable from empty input; non-gzip base64
passes through as bytes), path cdr with no match, project-root
outside a project (empty output), unknown or missing actions below,
and hook non-zero exits, which are recorded in RESULT and do not
stop the command unless [[STOP]] stands on standard error.

## Silent no-ops and ignored arguments, by mechanism

No list here is called complete; the mechanism is stated so a reader
can judge a form this list missed. Three shapes cover it.

Unknown or missing action after collector, indicator, config, auth,
page or action: silent no-op, exit 0. Bare docker, docker 0 and
docker "" print the core usage and exit 0. Serve dispatches logs and
workers only when they stand first; any other word is put back,
permuted past by the option parser and ignored, and it serves.

Leftovers ignored: every action that takes its named arguments and
never checks what remains. That is init, encode, decode, doctor,
housekeeper, version (unless help routing claims the words), shell
after the shell word, config init and show, every auth action,
indicator set, list and refresh-core, collector write-result,
status, job, output, inspect, run and start, every page action,
action run, path resolve, add, del, rm and project-root, file
resolve, add and del, skills list, uninstall, enable, disable and
usage, serve workers after its options, workspace after the name,
and ps1, where the first positional ends option parsing and the rest
is never read. The forms that do die on leftovers are the exception
worth naming: collector list, log, stop and restart, log, stop,
restart, docker list, paths, path list, files, file list, api,
which, upgrade and the core-only foreground commands except the
supervisor.

Unknown dash options in the unchecked parsers above warn and proceed.
`d2 path complete-cdr` with no index defaults to 0. There is no
skills update action and no d2 ticket command; complete and path
complete-cdr are the only completion commands.

## Environment-driven CLI inputs

Inputs that change an invocation, not the whole product environment:
WORKSPACE_REF and TICKET_REF (workspace name), VISUAL and EDITOR for
of, open-file and which --edit, SHELL (native shell choice),
POSIXLY_CORRECT (Getopt::Long, above), HOME and USERPROFILE (the
runtime root; USERPROFILE fills a missing HOME), PATH and PATHEXT
(helper, search tool and runnable-file resolution), TMUX,
TMUX_TMPDIR and DEVELOPER_DASHBOARD_TMUX_STATUS (prompt and workspace
sockets), TMPDIR (temp files), JAVA_HOME and JDK_HOME for of Java
source, ANTHROPIC_API_KEY and NOVA_API_KEY for ask backends,
DEVELOPER_DASHBOARD_MAIN_GATE (a nested switchboard skips the gate),
DEVELOPER_DASHBOARD_STATE_ROOT, DEVELOPER_DASHBOARD_RUNTIME_LAYERS,
DEVELOPER_DASHBOARD_CONFIG_OVERLAY and
DEVELOPER_DASHBOARD_SKIP_SKILL_REGISTRY (roots, layers and registry),
and the layered .env files the switchboard loads before resolution,
skill .env layers included for skill commands.
DEVELOPER_DASHBOARD_PROGRESS forces progress on; setting it to 0 does
not turn progress off on a terminal, because a terminal alone enables
it. DEVELOPER_DASHBOARD_COMMAND and DEVELOPER_DASHBOARD_ENTRYPOINT
are outputs, not inputs: the switchboard overwrites both. RESULT and
LAST_RESULT are hook channels the switchboard clears and rewrites,
read by later hooks, the command and doctor. The full environment
reference is the wiki Environment-Variables page.

## Hooks

Three chains. The main gate hooks/ runs deepest layer first, home
last, before the command is resolved, help and version included. The
per-command chain cli/<cmd>/ or cli/<cmd>.d/ runs the opposite way,
home first to deepest; the plain directory suppresses the .d
directory only within the same runtime layer, so a plain directory
in one layer and a .d directory in another both run. Skill hooks in
the skill cli/<command>.d/ are the third chain, and [[STOP]] is not
checked there at all.

Only a file named exactly run is skipped. A directory command whose
runner is run.pl therefore executes it as a per-command hook and then
again as the command, and a directory holding run.py and run.sh runs
both as hooks before the winner runs as the command (both probed).
Known defect, not contract; name the runner run, or keep hooks in a
.d directory beside a plain command file, until it is ruled on.

[[STOP]] is read from standard error only. At the main gate it stops
the invocation with exit 1; in a per-command chain it only ends the
chain and the command still runs; in a skill chain it does nothing.
RESULT and LAST_RESULT carry each hook's captured output and code
onward, and a hook non-zero exit alone stops nothing. Doctor's
per-command hook output is not streamed, but main-gate hooks always
stream, so doctor JSON can still be polluted by a main-gate hook.
Hook standard input is /dev/null. Per-command hooks get the arguments
without the command word; main-gate hooks get the full line, command
word first.

## Core-only commands (6, 12 option spellings, 2 positionals)

Not reachable through bin/d2: canonical_helper_name rejects them, so
any usage string of theirs saying `d2 web-foreground` is false. The
runtime runs them as the staged core under the home runtime cli/dd/
directory, but that is not the only copy: Makefile.PL also installs
the helper assets flat into the home cli/ directory, and the share
asset itself is runnable in a checkout. They are how the runtime
starts its own long-lived processes. Supported and reachable
truthfully means this: they exist, the runtime uses them, and a user
typing them by hand is outside the supported surface. Name-excluded
from the public denominator and the wiki for that reason, listed here
so the exclusion is explicit.

- web-foreground --host --port --workers --ssl --no-ssl
- system-menu-foreground [items-file service-pid], items JSON on
  standard input. The arguments pop from the end, so a lone argument
  is the service pid, never the items file; the items file is never
  read, only removed on the way out, and the items always come from
  standard input.
- web-ssl-backend-foreground --host --port --workers
- collector-loop-foreground --name --runtime (--runtime is accepted
  and ignored)
- collector-worker-foreground --name --loop-pid
- collector-supervisor-foreground, which reads no arguments and
  ignores any it is given

Also logs as a seventh core command word in effect (the core accepts
log and logs; bin/d2 maps the alias before the core sees it), and
complete's dead second branch in the core, behind the early complete
exit. Unknown options in the foreground parsers warn and proceed,
like the other unchecked parsers.

## Dead units, documented as dead

- `d2 source --files`: catalogue entry, helper asset and CLI/Source.pm
  exist, but source is not a registered helper and is never staged, so
  it answers Unknown d2 command and exits 1, unless a user custom
  command of that name exists or a bare skill named source carries a
  cli/__init__. `d2 help source` works; `d2 source --help` does not.
  `d2 ask --docs` still advertises it: defect flagged above.
- `d2 stop collector` and `d2 restart collector`: explicit die in the
  core when collector stands first, and a usage death options-first,
  so RuntimeControl's collector scope and target slot for those
  commands are dead code through d2. Plain `d2 log collector` dies the
  same explicit way, which is exactly why the options-first log
  collector form lives.
- Ask's own --help/-h spec, shadowed for the exact spellings only: an
  abbreviation, --HELP, -H, -help and +help all reach it (probed).
- The docker help/-h/--help branch, shadowed the same way; bare
  `d2 docker`, `d2 docker 0`, `d2 docker ""` and the fall-through
  `d2 docker help compose up` reach that usage text.
- Complete's second core branch, above. No switchboard --version or
  -v (group 6), no skills update, no d2 ticket command
  (run_ticket_command has no command word).

## Named-excluded: installers, scripts, CI and tooling

Excluded from the public denominator, each with its reason. An
operator-facing reference does exist by ruling: the wiki
Operator-Reference page carries the installer routes and repository
operation, and it states plainly that no Jenkinsfile, no GitHub
workflow and no leg roster stand in the tree, so no page here may
claim proof legs or a workflow the tree cannot prove. That page
stands in this tree at docs/wiki/Operator-Reference.md; the
installer facts below are this list's own record of the same routes.

Installers. install.sh takes no argument, or the exact sole
--jenkins; anything else exits 2, and there is no --help. Its
DD_INSTALL inputs are CPAN_TARGET, BOOTSTRAP_REPOSITORY_URL,
BOOTSTRAP_CHECKOUT_DIR, OS_OVERRIDE, PERLBREW_APP_DIST_URL,
PERLBREW_PERL, AUTO_SHELL, SHELL_COMMANDS, SHELL_BIN,
PREFERRED_SHELL, DEBIAN_VERSION_ID and UBUNTU_VERSION_ID, each with
the DD_INSTALL_ prefix; the Jenkins route there reads no
DD_INSTALL_JENKINS variable. install.ps1 takes -Jenkins
case-insensitively anywhere in the arguments, and that switch is
checked first, so DD_INSTALL_JENKINS is validated only when -Jenkins
is absent: then unset or blank means no Jenkins route, a trimmed 1
selects it, and any other value throws, while -Jenkins beside an
invalid variable still selects Jenkins setup without throwing.
Stray arguments beside neither still
install, because only the Jenkins word is looked for. Its DD_INSTALL
inputs are CPAN_TARGET, JENKINS, JENKINS_JAVA, JENKINS_LIST_DIR,
JENKINS_AGENT_ROOT, PREFERRED_SHELL, PROFILE_PATH, ROOT and
SHELL_COMMANDS. Reason: installer and test-node machinery, not the
d2 surface; the supported install routes are in the wiki Setup page.

App.psgi takes no arguments; DEVELOPER_DASHBOARD_WEB_HOST and _PORT are
documented in its POD and the wiki HTTP-API page. Makefile.PL
EXE_FILES is bin/d2 only, so bin/d2 is the one installed executable,
which is not the same as the one shipped file: the tarball also
carries install.sh, install.ps1, app.psgi, the share helpers and
native/, because dist.ini excludes docs, script, integration and
updates but not those. The native system-menu helper is product, not
maintainer tooling: Makefile.PL builds it from native/ per platform
where the toolchain stands and installs it beside the XS bundle, it
speaks a standard input protocol, and its arguments are ignored, not
refused (GTK may eat its own flags on Linux). The supported system
menu is macOS only; the other helpers shipping is a product
disposition question in issue 588, not a documentation claim.

Repo tooling, excluded from the distribution or from the d2 frame:
script/sync-wiki --src --out --allow-dirty --allow-unpublished
--canonical-origin, bin/sync-readme-from-pod --stdout (other
arguments ignored), script/cpan-audit-project <isolated-perl5-root>,
script/draw-*.py (six, one optional output path each),
docs/images/diagrams.py (no arguments read; it redraws the guide
diagrams in place, D2_FONT_DIR its one environment input),
docs/images/embed-demo.pl, updates/01 to 03, and Makefile.PL itself
as a command line (its DD_REQUIRE_SYSTEM_MENU_HELPER switch
included). .dd-perl5lib-runner.pl is a generated full Perl
passthrough, not a no-option tool: it forwards every argument to the
active Perl, and the tracked copy hardcodes one machine's local blib
paths until a build rewrites it (probed by building). Known defect,
not contract.

Test and CI machinery, named so the exclusion is explicit:
integration/ holds 8 scripts (blank-env host and in-container runs,
the browser bookmark smoke with 11 Getopt::Long options, and five
Windows smoke and timeout scripts) plus its Docker and Compose
files; share/jenkins/ holds four pinned module lists and no job
definition; .github/ holds one Dockerfile and .clusterfuzzlite/ one
Dockerfile, with no GitHub workflow anywhere; t/lib/Local holds the
coverage gate, its checker, the CI platform selector and the other
test mains and drivers. Reason: they test or build the product; no
reader of the CLI reference runs them, and the operator reference
carries what an operator needs.

## Totals

41 canonical commands and 49 built-in switchboard tokens, 6 aliases,
3 switchboard families in 7 forms, 79 dispatched actions and forms
from an 80-line enumeration whose one prefix does not dispatch, 169
canonical option spellings across 41 forms (167 in the table plus the
one named restoration), 95 positional slots, 24 special-form groups,
32 native grep spellings in one parser, the Compose wrapper globals,
one Getopt::Long family with the exceptions named above, 6 core-only
commands name-excluded, the dead units named, and the installer, test
and tooling units name-excluded with reasons. User-facing text for
everything supported stands in the bin/d2 manual, the help catalogue
and the sync-wiki supplement, which generate the wiki CLI pages; this
file is the denominator they are checked against. Defects named here
are not contract and wait on product rulings in issue 588 and its
split tickets; when a ruling changes behaviour, this list and the
three user sources change in the same pass.
