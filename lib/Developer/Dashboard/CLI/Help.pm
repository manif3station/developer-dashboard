package Developer::Dashboard::CLI::Help;

use strict;
use warnings;

our $VERSION = '6.59';

use Developer::Dashboard::InternalCLI ();

my %COMMANDS = (
    action => {
        usage => 'd2 action <run> <page-id> <action-id>',
        description => 'Run one saved-page action. Example: d2 action run demo refresh, where the saved page demo declares an action whose id is refresh; the action result prints as JSON. An unknown action word after action is a silent no-op exiting 0, but run with a missing page or action id dies non-zero.',
        actions => {
            run => [ 'd2 action run <page-id> <action-id>', 'Execute an action declared by a saved page.' ],
        },
    },
    api => {
        usage => 'd2 api [ls|add|rm] [options]',
        description => 'Manage the layered machine-to-machine API registry. Example: d2 api ls. Output is a table by default, json with -o json; no action means ls, and no output shape ever prints the stored secret. Add needs a key plus a secret, a maybe-secret or a route, a route may be /ajax exactly, and routes for a new key need a secret first. Removing a key that does not exist reports no-change and still exits 0.',
        actions => {
            ls  => [ 'd2 api ls [--key <name>] [-o|--output json|table]', 'List registered keys and routes (the default action).' ],
            add => [ 'd2 api add --key <name> [--secret <raw>|--maybe-secret <raw>] [--route /ajax/... ]... [-o json|table]', 'Create a key or add routes to a key.' ],
            rm  => [ 'd2 api rm --key <name> [--route /ajax/...] [-o json|table]', 'Remove a key, or the one route named.' ],
        },
    },
    ask => {
        data_arguments => 1,
        usage => 'd2 ask [--claude|--codex|--copilot|--gemini|--nova] [options] [question ...]',
        description => 'Ask a configured coding assistant with optional file and workspace context. Question words are joined with spaces; piped standard input supplies the question, or is appended to it. Example: d2 ask --docs, which prints the onboarding summary and contacts no backend; d2 ask --claude explain this project sends the question to claude. With no backend flag the backend saved for the workspace is reused, and claude is only the fallback when none is saved, a successful flagged ask without --no-memory saves that backend for next time, so an unflagged ask after such a --codex one goes to codex. An API backend failure dies non-zero with the HTTP status line only. --no-memory also sends no history and skips the first-turn docs context, and the model saved in the transcript is never read back.',
        options => [
            '--claude|--codex|--copilot|--gemini|--nova  Select the assistant backend (default: the workspace saved backend, else claude)',
            '--model, -m <name>                              Select a backend model',
            '--file, -f <path>                               Include a file; may be repeated',
            '--new, --reset                                  Start a fresh conversation',
            '--no-memory                                     Send no history and do not append to the workspace transcript',
            '--docs                                          Print onboarding context without contacting a backend',
        ],
    },
    auth => {
        usage => 'd2 auth <add-user|list-users|list-sessions|remove-user|revoke-sessions> [arguments]',
        description => 'Manage browser dashboard helper accounts and sessions. Example: d2 auth list-sessions, which prints standing sessions with an eight-character id prefix only. Account output omits salts and password hashes. revoke-sessions <username> cuts that account sessions while retaining the account; revoke-sessions --all attempts every reachable account and exits non-zero if a copy could not be judged or updated. A username literally named help is written as revoke-sessions -- help. Usernames use 1 to 64 letters, digits, dot, dash or underscore; passwords need at least 8 characters.',
        actions => {
            'add-user'       => [ 'd2 auth add-user <username> [--password-stdin]', 'Add a helper login. The password is never taken on the command line: answer the no-echo terminal prompt, or pipe it in with --password-stdin.' ],
            'list-users'     => [ 'd2 auth list-users', 'List helper usernames and roles without password material.' ],
            'list-sessions'  => [ 'd2 auth list-sessions', 'List standing sessions with an eight-character id prefix.' ],
            'remove-user'    => [ 'd2 auth remove-user <username>', 'Remove a helper login and its account copies.' ],
            'revoke-sessions' => [ 'd2 auth revoke-sessions [--] <username>|--all', 'Revoke one account session set or every reachable session without removing helper accounts.' ],
        },
    },
    collector => {
        usage => 'd2 collector <action> [arguments]',
        description => 'Inspect, run, and control configured collectors. Example: d2 collector list. List is a table by default and also takes -o json or -o csv; status, job, output and inspect for an unknown collector print an empty or blank record and exit 0, and run exits 0 whatever the collector itself exited with, so check the output, not only the exit code.',
        actions => {
            'write-result' => [ 'd2 collector write-result <name> <exit-code>', 'Read collector stdout from standard input and store a result.' ],
            status         => [ 'd2 collector status <name>', 'Print the collector status record.' ],
            list           => [ 'd2 collector list [-o|--output json|table|csv]', 'List known collectors, as a table by default.' ],
            job            => [ 'd2 collector job <name>', 'Print the collector job definition.' ],
            output         => [ 'd2 collector output <name>', 'Print the latest collector output record.' ],
            inspect        => [ 'd2 collector inspect <name>', 'Print combined collector diagnostics.' ],
            log            => [ 'd2 collector log [name] [-t] [-f] [--tail <lines>|--tail=<lines>] [-n <lines>]', 'Print one or all collector logs; logs is accepted as a spelling of this action. -t adds timestamps, -f follows, and --tail or -n limits the lines.' ],
            run            => [ 'd2 collector run <name>', 'Run a configured collector once.' ],
            start          => [ 'd2 collector start <name>', 'Start one collector.' ],
            stop           => [ 'd2 collector stop [name] [-o json|table] [--host <host>] [--port <port>] [--workers <count>] [--ssl|--no-ssl]', 'Stop one or all collectors. --host, --port, --workers, --ssl and --no-ssl are parsed and never used; only the name and -o act. Non-JSON output is bare pid lines, or nothing.' ],
            restart        => [ 'd2 collector restart [name] [-o json|table] [--host <host>] [--port <port>] [--workers <count>] [--ssl|--no-ssl]', 'Restart one or all collectors. --host, --port, --workers, --ssl and --no-ssl are parsed and never used; only the name and -o act. Non-JSON output is bare pid lines, or nothing.' ],
        },
    },
    complete => {
        usage => 'd2 complete <index> <word0> <word1> ...',
        description => 'Print shell-completion candidates, one per line. The shell integration calls this with the active word index and every word on the line. Example: d2 complete 1 d2 pa, which prints path, paths and page on a plain runtime; custom and skill commands can add candidates. No candidates is empty output with exit 0, because the shell calls this on every TAB.',
    },
    config => {
        usage => 'd2 config <init|show>',
        description => 'Initialize or inspect the effective configuration. Example: d2 config show, which prints the merged configuration as JSON; a fresh runtime is not an empty object, and a project layer adds its own keys. An unknown action is a silent no-op exiting 0.',
        actions => {
            init => [ 'd2 config init', 'Create the base configuration if it does not exist.' ],
            show => [ 'd2 config show', 'Print the merged runtime configuration.' ],
        },
    },
    cpan => {
        usage => 'd2 cpan <module> [module ...]',
        description => 'Install Perl modules into the active dashboard runtime and record them in its cpanfile; a DBD:: module also installs DBI. Example: d2 cpan Text::CSV, which installs that module with cpanm into the active runtime, records it in the runtime cpanfile and prints the result as JSON. No options are parsed and each word is validated, so dash-leading names, hyphens and version pins die invalid module name. No module, or a failed cpanm run, dies non-zero and records nothing.',
    },
    csvq => { data_arguments => 1, usage => 'd2 csvq [file] [query]', description => 'Query CSV input. File and query may come in either order, and with no file standard input is read; the query is a dotted path, or a Perl expression over $d, and no query prints the whole input, structures as JSON and scalars plain. The first argument naming an existing file is taken as the input file, so a plain query that also names a file is read as that file instead of querying standard input; write it quoted for the shell as \'$d.foo\' to keep it a query, provided no file of that literal name exists either. Every other word joins the query, so a second filename is query text. A plain path needs no quoting trick for punctuation: my-key, a.b where a.b is itself a key, and a key with a space all resolve; only the $d. form is restricted to letters, digits and underscores per segment, an expression must mention $d or it is read as a path, $d. alone dies as Perl syntax, and a null result prints a blank line. Example: d2 csvq app.csv, which prints the rows as a JSON array of arrays; a header row is data, not keys.' },
    decode => { usage => 'd2 decode < token.txt', description => 'Decode a dashboard payload token read from standard input. Example: d2 decode < token.txt, which prints the text d2 encode was given. Empty standard input, and a token that fails to inflate, both print nothing and exit 0, so the two cannot be told apart by exit code.' },
    docker => {
        usage => 'd2 docker <compose|list|enable|disable|development> [arguments]',
        description => 'Resolve Docker Compose configuration and manage service enablement. Example: d2 docker list, which prints a JSON list, empty when no service is detected; d2 docker compose --dry-run prints the resolved Compose configuration as JSON without running Docker.',
        actions => {
            compose     => [ 'd2 docker compose [selectors] <compose-arguments...>', 'Resolve layered Compose files and execute Docker Compose; supports --addon, --mode, --service, --project, and --dry-run, and --dry-run needs no Compose arguments.' ],
            list        => [ 'd2 docker list [--enabled|--disabled]', 'List detected Docker services as JSON, every service by default. --enabled keeps only enabled services and --disabled only disabled ones; the two are independent negatable switches, both off by default, so --no-enabled and --no-disabled merely switch that filter off again. Alone, or together, the negations list everything, exactly as the bare command does: --no-enabled is not the disabled-only filter and --no-disabled is not the enabled-only one. Where a switch stands more than once its last spelling wins, so --enabled --no-enabled lists everything and --enabled --disabled --no-enabled lists the disabled services; usage dies only where both filters are still on after parsing, or a positional argument remains. There is no such filter on d2 skills list, which takes only -o/--output.' ],
            enable      => [ 'd2 docker enable <service> [service ...]', 'Enable one or more services; no options are parsed, and a service that does not exist still gets a marker.' ],
            disable     => [ 'd2 docker disable <service> [service ...]', 'Disable one or more services; no options are parsed, and a service that does not exist still gets a marker.' ],
            development => [ 'd2 docker development <enable|disable> <service> [service ...]', 'Enable or disable a service development overlay.' ],
        },
    },
    'docker development' => {
        usage => 'd2 docker development <enable|disable> <service> [service ...]',
        description => 'Manage opt-in development Compose overlays. Development is a prefix, not an action: bare d2 docker development dies with usage. Example: d2 docker development enable web, which creates the development marker for web; no options are parsed, and a service that does not exist still gets a marker.',
        actions => {
            enable  => [ 'd2 docker development enable <service> [service ...]', 'Create development markers for services.' ],
            disable => [ 'd2 docker development disable <service> [service ...]', 'Remove development markers for services.' ],
        },
    },
    'docker compose' => {
        usage => 'd2 docker compose [--addon <name>]... [--mode <name>]... [--service <name>]... [--project <dir>] [--dry-run] <compose-arguments...> | d2 docker compose [selectors] --dry-run',
        description => 'Resolve layered Compose configuration and run Docker Compose with the operation arguments. Example: d2 docker compose --dry-run, which prints the resolved configuration as JSON and runs no Compose. Addon, mode and service selectors may be repeated, and --dry-run needs no Compose arguments at all; a dry run never materialises, so the command in its JSON is resolution evidence, not the command a real run executes, which infers services, runs docker compose config, replaces the file stack with a merged file and injects --project-directory. Before the operation word the wrapper also consumes and reorders a named set, and the shapes differ per name: -f and --file take the next token and --file=PATH works, but -f=x.yml and -fx.yml are carried as global arguments, not files; --project-directory takes a separate or = value and a repeat keeps the last; -p, --project-name, --env-file, --profile, --ansi, --progress and --parallel take a separate or = value and -pNAME works; any other dash-leading word is carried with no value taken, so --log-level debug up runs operation debug; the dashboard selectors --addon, --mode, --service, --project, --dry-run and --no-dry-run permute in a normal environment (POSIXLY_CORRECT stops that) and are consumed wherever they stand before a --, after the operation word included, so up --dry-run is the dashboard dry run; put -- before the operation word (d2 docker compose -- up --dry-run) to stop selector parsing, the -- itself dropped except on a help request, where the original command returns unchanged. One rewrite applies with or without the --: in exec, an exact dashboard command word immediately after the service name becomes d2, so d2 docker compose -- exec app dashboard version runs d2 version in the container. The exec flags skipped with their values are only -e, --env, -u, --user, -w, --workdir and --index, so exec --detach-keys ctrl-p app dashboard is not rewritten, while exec -- app dashboard is; no other word, run included, is rewritten. Help splits on the spelling: a literal help word after compose never claims dashboard help itself, trailing or not and selectors or not, so d2 docker compose help and d2 docker compose --service web help both leave the word in the Compose arguments; the first exact --help or -h prints dashboard help only when everything between compose and that flag is dashboard selectors in their exact spellings (--addon, --mode, --service and --project, each covering the next token as its value or carrying it with =, plus --dry-run and --no-dry-run), tokens after a claimed flag ignored, and any token before the flag that no selector covers (the operation word, a Compose global such as -f, --, a literal help word, or an abbreviated selector) leaves the flag in the Compose arguments instead, where a dashboard dry run in effect prints its JSON and Compose does not run at all. Use d2 help docker compose, d2 docker help compose, or d2 docker compose --help / -h with selectors only before the flag for the wrapper text.',
        passthrough_arguments => 1,
    },
    doctor => { usage => 'd2 doctor [--fix]', description => 'Check the installation and optionally repair supported drift. Example: d2 doctor, which prints a JSON report and repairs nothing without --fix. The process exit follows the report - non-zero when ok is 0, zero when ok is 1 - so read ok and issue_count for the detail; a hook failure is ok 0 with issue_count 0 and the failure under hook_failures, and a main-gate hook can print in front of the JSON.' },
    encode => { usage => 'd2 encode < input.txt', description => 'Encode input as a dashboard payload token. Example: printf hello | d2 encode, which prints one payload token line that d2 decode turns back into the input.' },
    file => {
        usage => 'd2 file <resolve|locate|add|del|list> [arguments]',
        description => 'Manage named file aliases and locate files. Example: d2 file add notes notes.txt, then d2 file resolve notes. Alias tables are the default output, -o json for JSON.',
        actions => {
            resolve => [ 'd2 file resolve <name>', 'Print the resolved alias path.' ],
            locate  => [ 'd2 file locate [root-or-alias] <term...> [-o json|table]', 'Search beneath a directory for file names. The first of two or more words is a root only when it is a file alias or a directory; path aliases are not resolved here.' ],
            add     => [ 'd2 file add <name> <path> [-c|--create[=MODE]] [-o json|table]', 'Register a named file alias; -c or --create creates the missing parent directory immediately, because add resolves the alias it just saved, with its own parents; the named file itself is not created, and an optional octal MODE such as 0755 is applied to the last directory only, so it must allow traversal.' ],
            del     => [ 'd2 file del <name> [-o json|table]', 'Remove a named file alias.' ],
            list    => [ 'd2 file list [-o json|table]', 'List named file aliases.' ],
        },
    },
    files => { usage => 'd2 files [-o json|table]', description => 'List effective named file aliases. Example: d2 files. A table by default, -o json for JSON; built-in file aliases are listed as well as your own.' },
    housekeeper => { usage => 'd2 housekeeper [--dry-run]', description => 'Clean dashboard-managed stale runtime state. Example: d2 housekeeper --dry-run, which prints as JSON what would be removed and removes nothing; without --dry-run the same stale state is removed. Expired sessions are a count under scanned, never entries in the removed list. Unknown options pass through and are ignored, and the dry-run flag works in any case. Both exit 0 when the run completes.' },
    indicator => {
        usage => 'd2 indicator <set|list|refresh-core> [arguments]',
        description => 'Manage prompt and dashboard indicators. Example: d2 indicator set build Build OK ok, then d2 indicator list. A set indicator defaults to priority 100 and prompt-visible. An unknown action is a silent no-op exiting 0.',
        actions => {
            set          => [ 'd2 indicator set <name> <label> <icon> <status>', 'Set an indicator.' ],
            list         => [ 'd2 indicator list', 'List indicators.' ],
            'refresh-core' => [ 'd2 indicator refresh-core [cwd]', 'Refresh local project and Git indicators; Docker remains collector-configured.' ],
        },
    },
    iniq => { data_arguments => 1, usage => 'd2 iniq [file] [query]', description => 'Query INI input. File and query may come in either order, and with no file standard input is read; the query is a dotted path, or a Perl expression over $d, and no query prints the whole input, structures as JSON and scalars plain. The first argument naming an existing file is taken as the input file, so a plain query that also names a file is read as that file instead of querying standard input; write it quoted for the shell as \'$d.foo\' to keep it a query, provided no file of that literal name exists either. Every other word joins the query, so a second filename is query text. A plain path needs no quoting trick for punctuation: my-key, a.b where a.b is itself a key, and a key with a space all resolve; only the $d. form is restricted to letters, digits and underscores per segment, an expression must mention $d or it is read as a path, $d. alone dies as Perl syntax, and a null result prints a blank line. Example: d2 iniq app.ini app.name, which prints the name value from the app section.' },
    init => { usage => 'd2 init', description => 'Initialize the user runtime and stage managed helper assets. Example: d2 init, which creates the user runtime, stages the managed helpers and prints what it staged as JSON. Safe to run again; extra arguments are ignored.' },
    jq => { data_arguments => 1, usage => 'd2 jq [file] [query]', description => 'Query JSON input. File and query may come in either order, and with no file standard input is read; the query is a dotted path, or a Perl expression over $d, and no query prints the whole input, structures as JSON and scalars plain. The first argument naming an existing file is taken as the input file, so a plain query that also names a file is read as that file instead of querying standard input; write it quoted for the shell as \'$d.foo\' to keep it a query, provided no file of that literal name exists either. Every other word joins the query, so a second filename is query text. A plain path needs no quoting trick for punctuation: my-key, a.b where a.b is itself a key, and a key with a space all resolve; only the $d. form is restricted to letters, digits and underscores per segment, an expression must mention $d or it is read as a path, $d. alone dies as Perl syntax, and a null result prints a blank line. Example: d2 jq app.json name, which prints the name value plain. Malformed input dies non-zero with the parser error.' },
    log => {
        usage => 'd2 log [-t] [-f] [web|all] [--tail <lines>|--tail=<lines>] [-n <lines>]',
        description => 'Print, timestamp, follow, and tail dashboard logs. No scope, or all, combines the web and collector logs; web reads the web service only, and logs is an alias for this command. Collector logs on their own are d2 collector log [name], which is the spelling to use: plain d2 log collector dies saying it is no longer supported, although an options-first form such as d2 log -t collector [name] or d2 log -- collector [name] still reaches the scope parser and runs, -t meaning timestamps. Example: d2 log web -n 5, which prints the last five web log lines. Without -n or --tail the whole log prints, and an empty web log is empty output, while a known collector with no entries prints a no-entries line naming it, both still exit 0, so empty output does not detect an empty collector log.',
        actions => {
            web       => [ 'd2 log web [-t] [-f] [--tail <lines>|--tail=<lines>] [-n <lines>]', 'Read, timestamp, follow, or tail the web service log.' ],
        },
    },
    of => {
        data_arguments => 1,
        usage => 'd2 of [--print] [--line <n>] [--editor <cmd>] [--online] <file-or-scope> [pattern ...] | [--print] grep <grep-args...> | [--print] rg <rg-args...>',
        description => 'Open, print, or content-search matching files. A target may be a path, a file or path alias, file:line, a Perl module or a Java class; patterns are case-insensitive regexes that must all match in a directory scope search only: a direct file, file:line, alias or named source target returns before patterns are read, a bare directory prints every file under it, --print drops the line, and file:line:column does not work. --online allows a Maven Central source download. A leading --print before grep or rg prints the matching files instead of opening them, and arguments after grep or rg belong to that search tool, except on Windows with no system grep, where the built-in grep parser described in the d2 manual runs instead; --print must be the exact first token there. Help is narrower: only the exact --help after of grep is delegated to the search tool, -h there is grep no-filename and not a working search (with a system grep it suppresses the filename the result decoder needs, so the decoder cannot identify the file from an ordinary matching line and dies unable to identify the file in the grep output; the built-in parser reports -h as unsupported), a literal help word is the pattern, and of rg --help dies unknown action, so ask rg directly for its help. Example: d2 of --print notes.txt, which prints the matching file path instead of opening an editor. No match dies non-zero saying no files were found.',
        passthrough_actions => { grep => 1 },
    },
    'open-file' => { data_arguments => 1, usage => 'd2 open-file [--print] [--line <n>] [--editor <cmd>] [--online] <file-or-scope> [pattern ...] | [--print] grep <grep-args...> | [--print] rg <rg-args...>', description => 'The same file-opening helper as d2 of, with the same targets, options and grep and rg content search forms, except that no help form delegates here: open-file grep --help, open-file grep help and open-file rg help all die unknown action. Example: d2 open-file --print notes.txt, which prints the matching file path. No match dies non-zero.' },
    page => {
        usage => 'd2 page <new|save|list|show|encode|decode|urls|render|source> [arguments]',
        description => 'Create, edit, inspect, encode, and render dashboard pages. Example: d2 page new demo Demo, which prints a starter page document, and d2 page list, which prints saved, provider and skill page ids as JSON; show and render read provider and skill pages too. New defaults the title to Untitled and takes one title word, so quote a multi-word title, and urls are relative token URLs. An unknown action is a silent no-op exiting 0.',
        actions => {
            new    => [ 'd2 page new [id] [title]', 'Print a starter page document.' ],
            save   => [ 'd2 page save <id> < page-document', 'Save page JSON or instruction text from standard input.' ],
            list   => [ 'd2 page list', 'List saved, provider and skill pages.' ],
            show   => [ 'd2 page show <id>', 'Print a saved page document.' ],
            encode => [ 'd2 page encode [id] (or read a page from standard input)', 'Encode a page as a transient URL token.' ],
            decode => [ 'd2 page decode [token] (or read from standard input)', 'Decode a transient page token.' ],
            urls   => [ 'd2 page urls <id>', 'Print edit, render, and source URLs.' ],
            render => [ 'd2 page render [id-or-file] (or read from standard input)', 'Render a page as HTML.' ],
            source => [ 'd2 page source <id-or-token>', 'Print canonical page source.' ],
        },
    },
    path => {
        usage => 'd2 path <resolve|locate|cdr|complete-cdr|add|del|rm|project-root|list> [arguments]',
        description => 'Manage and resolve project path aliases. Example: d2 path add demo ., then d2 path resolve demo, which prints the directory. Resolving an unknown alias dies non-zero. Tables by default, -o json for JSON.',
        actions => {
            resolve      => [ 'd2 path resolve <name>', 'Print the resolved alias path.' ],
            locate       => [ 'd2 path locate <term...> [-o json|table]', 'Search for project paths.' ],
            cdr          => [ 'd2 path cdr [name] [term...]', 'Resolve a path alias or find a matching project directory.' ],
            'complete-cdr' => [ 'd2 path complete-cdr <index> <word...>', 'Print path candidates for the shell cdr helper.' ],
            add          => [ 'd2 path add <name> <path> [-c|--create[=MODE]] [-o json|table] | d2 path add .', 'Register a path alias. A lone . registers the current directory under its basename, and . as the path means the current directory; -c or --create creates the missing directory immediately, because add resolves the alias it just saved, parents included, with an optional octal MODE such as 0777 applied to the last directory only.' ],
            del          => [ 'd2 path del <name> [-o json|table]', 'Remove a path alias; . removes the alias pointing at the current directory, but when no alias points there it falls back to the directory basename, so an alias of that name pointing elsewhere is removed instead - check d2 paths first.' ],
            rm           => [ 'd2 path rm <name> [-o json|table]', 'Compatibility alias for path del, including the . form and its basename fallback, which can remove a same-named alias pointing elsewhere when no alias points at the current directory.' ],
            'project-root' => [ 'd2 path project-root', 'Print the resolved project root.' ],
            list         => [ 'd2 path list [-o json|table]', 'List effective path aliases.' ],
        },
    },
    paths => { usage => 'd2 paths [-o json|table]', description => 'List effective path aliases. Example: d2 paths. A table by default, -o json for JSON; built-in runtime paths are listed as well as your aliases.' },
    ps1 => { usage => 'd2 ps1 [--jobs <n>] [--cwd <dir>] [--mode compact|extended|tmux-status|tmux-status-top|tmux-status-bottom] [--color|--no-color] [--max-age <seconds>] [--width <cells>] [--no-indicators]', description => 'Render the shell prompt status line. The tmux-status modes render a tmux status line instead and ignore --no-indicators, --jobs and --cwd; --width counts Unicode codepoints, not terminal cells, the first part is never moved for overflow and the bottom line is never fitted. --max-age is the indicator staleness limit in seconds, and --no-indicators leaves indicators out of the prompt modes. An unknown option warns, drops every later option, and the prompt still exits 0. Example: d2 ps1 --no-indicators, which prints the prompt line for the current directory. Defaults: compact mode, current directory, and a 300 second indicator staleness limit; an unrecognised mode falls back to the ordinary prompt rather than failing.', options => [] },
    propq => { usage => 'd2 propq [file] [query]', description => 'Query Java properties input. File and query may come in either order, and with no file standard input is read; the query is a dotted path, or a Perl expression over $d, and no query prints the whole input, structures as JSON and scalars plain. The first argument naming an existing file is taken as the input file, so a plain query that also names a file is read as that file instead of querying standard input; write it quoted for the shell as \'$d.foo\' to keep it a query, provided no file of that literal name exists either. Every other word joins the query, so a second filename is query text. A plain path needs no quoting trick for punctuation: my-key, a.b where a.b is itself a key, and a key with a space all resolve; only the $d. form is restricted to letters, digits and underscores per segment, an expression must mention $d or it is read as a path, $d. alone dies as Perl syntax, and a null result prints a blank line. Example: d2 propq app.properties name, which prints the name value.' },
    restart => {
        usage => 'd2 restart [web] [-o json|table] [--host <host>] [--port <port>] [--workers <count>] [--ssl|--no-ssl]',
        description => 'Restart the web service and the collectors, or the web service only; one collector is d2 collector restart. Example: d2 restart web --port 17890, which restarts the web service on that port for that restart only and prints a status table; restart saves nothing, so the next plain serve is back on the saved port. Saved host, port, worker and SSL settings apply when the options are absent, and the scope word must stand first; -o json for JSON.',
        actions => {
            web       => [ 'd2 restart web [-o json|table] [--host <host>] [--port <port>] [--workers <count>] [--ssl|--no-ssl]', 'Restart the web service.' ],
        },
    },
    serve => {
        usage => 'd2 serve [--host <host>] [--port <port>] [--workers <count>] [--ssl|--no-ssl] [--foreground] | logs [log-options] | workers <count>',
        description => 'Start the web service and collectors, or manage web logs and worker count; logs and workers must come first, and any other word is ignored and it serves. Every serve saves the host, port, workers and SSL it ran with, so a one-off wide bind becomes the saved setting; an unknown option refuses with the serve usage and the server does not start. --no-editor, also spelled --no-endit, keeps the browser read-only, --no-indicators, also spelled --no-indicator, hides the indicators, and the settings are saved. Example: d2 serve --port 17890, which starts the web service and collectors in the background and prints the whole serve result as JSON, collectors included where they started; foreground prints no JSON. Defaults on a fresh runtime: host 127.0.0.1, port 7890, websocket port 7531, one worker, SSL off, background unless --foreground; saved settings then win over those defaults.',
        actions => {
            logs    => [ 'd2 serve logs [-t] [-f] [--tail <lines>|--tail=<lines>] [-n <lines>]', 'Read, timestamp, follow, or tail web-service logs.' ],
            workers => [ 'd2 serve workers <count> [--host <host>] [--port <port>]', 'Set the web worker count. --host and --port act only when the service is not running, and their defaults are 0.0.0.0 and 7890, not your saved settings, so name them on a stopped service.' ],
        },
    },
    shell => {
        usage => 'd2 shell [bash|zsh|sh|ps|powershell|pwsh]',
        description => 'Print shell bootstrap code; with no shell named the native shell is used, and powershell.exe and pwsh.exe are also accepted, as is a path in any case such as /bin/BASH, since directories are stripped and the name lower-cased. The bootstrap defines cdr, dd_cdr and which_dir, and in PowerShell also Get-DashboardTarget, tab completion and the prompt. Example: d2 shell bash, which prints the Bash bootstrap to evaluate from a shell startup file. With no shell named on Unix the basename of SHELL is used with no fallback, so SHELL=fish dies unsupported, and bash.exe, zsh.exe, sh.exe and ps.exe die too. Dispatch stages managed helpers on a fresh or stale runtime, so no form is purely read-only on first use; after that bash, zsh and sh only print, sh has no completion, and extra arguments are ignored. The PowerShell forms are not read-only: ps, powershell and pwsh, and plain d2 shell on Windows, where the native shell is pwsh when present and powershell otherwise, first write powershell-bootstrap.ps1 and powershell-env.ps1 into the home-layer cache, then print the bootstrap.',
        actions => {
            bash       => [ 'd2 shell bash', 'Print Bash bootstrap code.' ],
            zsh        => [ 'd2 shell zsh', 'Print Zsh bootstrap code.' ],
            sh         => [ 'd2 shell sh', 'Print POSIX shell bootstrap code.' ],
            ps         => [ 'd2 shell ps', 'Print PowerShell bootstrap code.' ],
            powershell => [ 'd2 shell powershell', 'Print PowerShell bootstrap code.' ],
            pwsh       => [ 'd2 shell pwsh', 'Print PowerShell bootstrap code.' ],
        },
    },
    skills => {
        usage => 'd2 skills <install|uninstall|enable|disable|list|usage> [arguments]',
        description => 'Install, inspect, and manage installed skills. Example: d2 skills list, which prints a table, empty when no skill is installed. Tables by default, -o json for JSON; usage for an unknown skill dies in table form and returns 1 with a JSON error in JSON form. There is no skills update action.',
        actions => {
            install   => [ 'd2 skills install [--ddfile] [--notest] [-b|--branch <branch>] [-o json|table] [<git-url-or-local-dir> ...]', 'Install skills. With no source the registered skills are installed; --ddfile installs from ddfile and ddfile.local in the current directory only and takes no source or branch, and -b alone or a branch with no source is a usage error exiting 2; branch selection applies to Git sources, and --notest skips the skill tests.' ],
            uninstall => [ 'd2 skills uninstall <repo-name> [-o json|table]', 'Uninstall an installed skill.' ],
            enable    => [ 'd2 skills enable <repo-name> [-o json|table]', 'Enable an installed skill.' ],
            disable   => [ 'd2 skills disable <repo-name> [-o json|table]', 'Disable an installed skill.' ],
            list      => [ 'd2 skills list [-o json|table]', 'List installed skills.' ],
            usage     => [ 'd2 skills usage <repo-name> [-o json|table]', 'Show usage information for an installed skill.' ],
        },
    },
    source => { usage => 'd2 source --files', description => 'List installed d2 source files. Not a working command: this catalogue entry and a helper asset exist, but the switchboard does not register source, so d2 source --files answers Unknown d2 command and exits 1. No example is given because none runs.' },
    stop => {
        usage => 'd2 stop [web] [-o json|table] [--host <host>] [--port <port>] [--workers <count>] [--ssl|--no-ssl]',
        description => 'Stop the web service and the collectors, or the web service only; one collector is d2 collector stop. Example: d2 stop web, which prints a status table. Stopping something that is not running still exits 0 and reports stopped with no pid, so stop is safe to run twice. --host, --port, --workers, --ssl and --no-ssl are parsed and never used, and the scope word must stand first: d2 stop --host x web dies with usage.',
        actions => {
            web       => [ 'd2 stop web [-o json|table] [--host <host>] [--port <port>] [--workers <count>] [--ssl|--no-ssl]', 'Stop the web service.' ],
        },
    },
    tomq => { data_arguments => 1, usage => 'd2 tomq [file] [query]', description => 'Query TOML input. File and query may come in either order, and with no file standard input is read; the query is a dotted path, or a Perl expression over $d, and no query prints the whole input, structures as JSON and scalars plain. The first argument naming an existing file is taken as the input file, so a plain query that also names a file is read as that file instead of querying standard input; write it quoted for the shell as \'$d.foo\' to keep it a query, provided no file of that literal name exists either. Every other word joins the query, so a second filename is query text. A plain path needs no quoting trick for punctuation: my-key, a.b where a.b is itself a key, and a key with a space all resolve; only the $d. form is restricted to letters, digits and underscores per segment, an expression must mention $d or it is read as a path, $d. alone dies as Perl syntax, and a null result prints a blank line. Example: d2 tomq app.toml name, which prints the name value.' },
    upgrade => { usage => 'd2 upgrade [--dry-run]', description => 'Download and run the canonical dashboard installer. Example: d2 upgrade --dry-run, which prints the platform, the installer address and the command it would run, and downloads nothing. Without --dry-run the canonical installer is downloaded and run, and the exit code is the installer code, or 128 plus the signal when the installer is killed by one; --dry-run must be the exact sole token, and any other argument dies with the usage line.' },
    version => { usage => 'd2 version', description => 'Print the installed Developer Dashboard version. Example: d2 version, which prints the version number alone, for example 6.59. Plain extra words are ignored, but an option token refuses with the usage line, and help routing claims the help forms: d2 version foo --help prints the version help, names foo as an unknown action and exits 1.' },
    which => { usage => 'd2 which [--edit] <cmd>|<skill>.<cmd>|<skill>.<sub-skill>.<cmd>', description => 'Resolve a built-in, layered or nested skill command and show the file behind it and its hook chain; --edit opens that file instead. Example: d2 which path, which prints COMMAND and the staged helper file behind it. An unknown command dies non-zero saying it was not found. Version, help and a bare skill name cannot be resolved here, and resolving a built-in stages its helper.' },
    workspace => {
        usage => 'd2 workspace <name> [-c|-C] [-d|--docker]',
        description => 'Create or attach to a tmux workspace session. Docker mode uses the Compose service named workspace, which must mount the alias at /workspace. A stopped service starts without building by default; uppercase -C requests a cached build with live progress. Running containers are reused. The name may instead come from WORKSPACE_REF or TICKET_REF, and the options may stand before or after it. -C is rejected without -d or --docker, and Docker is rejected without -c or -C and a registered path alias, so the valid forms are plain, -c alone, and -c or -C with Docker. Example: d2 workspace demo, where demo is a registered path alias, which creates or attaches to that tmux session and hands the terminal to tmux in local mode, so there is no printed result to capture; Docker mode hands the terminal to the Compose exec instead. Only the exact tokens -c, -C, -d and --docker are options, so -- becomes a workspace name. A missing name, with neither WORKSPACE_REF nor TICKET_REF set, dies non-zero.',
    },
    xmlq => { data_arguments => 1, usage => 'd2 xmlq [file] [query]', description => 'Query XML input. File and query may come in either order, and with no file standard input is read; the query is a dotted path, or a Perl expression over $d, and no query prints the whole input, structures as JSON and scalars plain. The first argument naming an existing file is taken as the input file, so a plain query that also names a file is read as that file instead of querying standard input; write it quoted for the shell as \'$d.foo\' to keep it a query, provided no file of that literal name exists either. Every other word joins the query, so a second filename is query text. A plain path needs no quoting trick for punctuation: my-key, a.b where a.b is itself a key, and a key with a space all resolve; only the $d. form is restricted to letters, digits and underscores per segment, an expression must mention $d or it is read as a path, $d. alone dies as Perl syntax, and a null result prints a blank line. Example: d2 xmlq app.xml, which prints the document as JSON with the root element as the top key.' },
    yq => { data_arguments => 1, usage => 'd2 yq [file] [query]', description => 'Query YAML input. File and query may come in either order, and with no file standard input is read; the query is a dotted path, or a Perl expression over $d, and no query prints the whole input, structures as JSON and scalars plain. The first argument naming an existing file is taken as the input file, so a plain query that also names a file is read as that file instead of querying standard input; write it quoted for the shell as \'$d.foo\' to keep it a query, provided no file of that literal name exists either. Every other word joins the query, so a second filename is query text. A plain path needs no quoting trick for punctuation: my-key, a.b where a.b is itself a key, and a key with a space all resolve; only the $d. form is restricted to letters, digits and underscores per segment, an expression must mention $d or it is read as a path, $d. alone dies as Perl syntax, and a null result prints a blank line. Example: d2 yq app.yaml name, which prints the name value plain.' },
);

my %ACTION_ORDER = (
    action              => [qw(run)],
    api                 => [qw(ls add rm)],
    auth                => [qw(add-user list-users list-sessions remove-user revoke-sessions)],
    collector           => [qw(write-result status list job output inspect log run start stop restart)],
    config              => [qw(init show)],
    docker              => [qw(compose list enable disable development)],
    'docker development' => [qw(enable disable)],
    file                => [qw(resolve locate add del list)],
    indicator           => [qw(set list refresh-core)],
    page                => [qw(new save list show encode decode urls render source)],
    path                => [qw(resolve locate cdr complete-cdr add del rm project-root list)],
    restart             => [qw(web)],
    stop                => [qw(web)],
    log                 => [qw(web)],
    serve               => [qw(logs workers)],
    shell               => [qw(bash zsh sh ps powershell pwsh)],
    skills              => [qw(install uninstall enable disable list usage)],
);

my %OPTIONS = (
    ask                       => [qw(--claude --codex --copilot --gemini --nova --model -m --file -f --new --reset --no-memory --docs)],
    api                       => [qw(--key --output -o)],
    'api ls'                  => [qw(--output -o --key)],
    'api add'                 => [qw(--key --secret --maybe-secret --route --output -o)],
    'api rm'                  => [qw(--key --route --output -o)],
    'docker compose'          => [qw(--addon --mode --service --project --dry-run --no-dry-run)],
    'docker list'             => [qw(--enabled --no-enabled --disabled --no-disabled)],
    doctor                    => [qw(--fix --no-fix)],
    'file locate'             => [qw(--output -o)],
    'file add'                => [qw(--create -c --output -o)],
    'file del'                => [qw(--output -o)],
    'file list'               => [qw(--output -o)],
    files                     => [qw(--output -o)],
    housekeeper               => [qw(--dry-run --no-dry-run)],
    'path locate'             => [qw(--output -o)],
    'path add'                => [qw(--create -c --output -o)],
    'path del'                => [qw(--output -o)],
    'path rm'                 => [qw(--output -o)],
    'path list'               => [qw(--output -o)],
    paths                     => [qw(--output -o)],
    ps1                       => [qw(--jobs --cwd --mode --color --no-color --max-age --width --no-indicators --no-no-indicators)],
    'restart web'             => [qw(--output -o --host --port --workers --ssl --no-ssl)],
    restart                   => [qw(--output -o --host --port --workers --ssl --no-ssl)],
    'stop web'                => [qw(--output -o --host --port --workers --ssl --no-ssl)],
    stop                      => [qw(--output -o --host --port --workers --ssl --no-ssl)],
    'log web'                 => [qw(-t -f -n --tail)],
    log                       => [qw(-t -f -n --tail)],
    'collector list'          => [qw(--output -o)],
    'collector log'           => [qw(-t -f -n --tail)],
    'collector stop'          => [qw(--output -o --host --port --workers --ssl --no-ssl)],
    'collector restart'       => [qw(--output -o --host --port --workers --ssl --no-ssl)],
    'serve logs'              => [qw(-t -f -n --tail)],
    'serve workers'           => [qw(--host --port)],
    serve                     => [qw(--host --port --workers --ssl --no-ssl --editor --no-editor --endit --no-endit --indicator --no-indicator --indicators --no-indicators --foreground --no-foreground)],
    'skills install'          => [qw(--ddfile --notest --branch -b --output -o)],
    'skills uninstall'        => [qw(--output -o)],
    'skills enable'           => [qw(--output -o)],
    'skills disable'          => [qw(--output -o)],
    'skills list'             => [qw(--output -o)],
    'skills usage'            => [qw(--output -o)],
    source                    => [qw(--files)],
    upgrade                   => [qw(--dry-run)],
    which                     => [qw(--edit --no-edit)],
    workspace                 => [qw(-c -C -d --docker)],
    of                        => [qw(--print --no-print --line --editor --online --no-online)],
    'open-file'               => [qw(--print --no-print --line --editor --online --no-online)],
    cpan                      => [],
    'docker development'      => [],
);

# Value-taking spellings per command, keyed exactly as %OPTIONS and
# holding only the spellings whose real parser spec takes a value:
# the Getopt::Long '=s'/'=i' forms in the command parsers ('o|output=s'
# for the files family, 'host=s'/'port=i'/'workers=i' for the lifecycle,
# collector and serve roads, 'tail|n=i' for the log roads, and so on).
# Boolean specs ('fix!' for doctor, 'dry-run!' for housekeeper, the
# serve 'ssl!'/'editor!'/'foreground!' family) take no value and stay
# out, as do optional-value specs (':s', such as the add roads'
# 'c|create:s'), which never consume the following token. The trailing
# help recovery consults this table, through _option_takes_value(), when
# it decides whether the token after an option is that option's value.
my %VALUE_OPTIONS = (
    ask                   => [qw(--model -m --file -f)],
    api                   => [qw(--key --output -o)],
    'api ls'              => [qw(--key --output -o)],
    'api add'             => [qw(--key --secret --maybe-secret --route --output -o)],
    'api rm'              => [qw(--key --route --output -o)],
    'docker compose'      => [qw(--addon --mode --service --project)],
    'file locate'         => [qw(--output -o)],
    'file add'            => [qw(--output -o)],
    'file del'            => [qw(--output -o)],
    'file list'           => [qw(--output -o)],
    files                 => [qw(--output -o)],
    'path locate'         => [qw(--output -o)],
    'path add'            => [qw(--output -o)],
    'path del'            => [qw(--output -o)],
    'path rm'             => [qw(--output -o)],
    'path list'           => [qw(--output -o)],
    paths                 => [qw(--output -o)],
    ps1                   => [qw(--jobs --cwd --mode --max-age --width)],
    'restart web'         => [qw(--output -o --host --port --workers)],
    restart               => [qw(--output -o --host --port --workers)],
    'stop web'            => [qw(--output -o --host --port --workers)],
    stop                  => [qw(--output -o --host --port --workers)],
    'log web'             => [qw(-n --tail)],
    log                   => [qw(-n --tail)],
    'collector list'      => [qw(--output -o)],
    'collector log'       => [qw(-n --tail)],
    'collector stop'      => [qw(--output -o --host --port --workers)],
    'collector restart'   => [qw(--output -o --host --port --workers)],
    'serve logs'          => [qw(-n --tail)],
    'serve workers'       => [qw(--host --port)],
    serve                 => [qw(--host --port --workers)],
    'skills install'      => [qw(--branch -b --output -o)],
    'skills uninstall'    => [qw(--output -o)],
    'skills enable'       => [qw(--output -o)],
    'skills disable'      => [qw(--output -o)],
    'skills list'         => [qw(--output -o)],
    'skills usage'        => [qw(--output -o)],
    of                    => [qw(--line --editor)],
    'open-file'           => [qw(--line --editor)],
);

# command_names()
# Returns the public names backed by managed internal CLI helpers.
# Input: none.
# Output: ordered list of canonical private helper names.
sub command_names {
    return ( Developer::Dashboard::InternalCLI::helper_names(), 'version' );
}

# overview_text()
# Renders the concise index shown for global help requests.
# Input: none.
# Output: newline-terminated overview containing every public command and its purpose.
sub overview_text {
    my $text = "Usage: d2 <command> [arguments]\n\nAvailable built-in commands:\n";
    my @commands = command_names();
    for my $command ( sort @commands ) {
        my $spec = $COMMANDS{$command};
        $text .= "  $spec->{usage}\n    $spec->{description}\n";
    }
    $text .= "\nUse 'd2 <command> --help' for command details and actions.\n";
    return $text;
}

# aliases()
# Returns the same compatibility aliases used by helper dispatch.
# Input: none.
# Output: hash reference mapping alias strings to canonical helper names.
sub aliases { return Developer::Dashboard::InternalCLI::helper_aliases() }

# actions_for($command)
# Returns supported public second-level actions for one command or nested path.
# Input: command name or space-separated parent/action path.
# Output: ordered list of action names.
sub actions_for {
    my ($command) = @_;
    return () if !defined $command || $command eq '';
    $command = _canonical_command($command);
    my $spec = $COMMANDS{$command} || return ();
    return () if ref($spec->{actions}) ne 'HASH';
    return @{ $ACTION_ORDER{$command} };
}

# options_for($command, $action)
# Returns option spellings accepted by a command or action.
# Input: command name and optional nested action name.
# Output: list of option tokens, including supported aliases and negated forms.
sub options_for {
    my ( $command, $action ) = @_;
    return () if !defined $command || $command eq '';
    my $name = _canonical_command($command);
    $name .= " $action" if defined $action && $action ne '';
    my @options = @{ $OPTIONS{$name} || [] };
    return ( @options, '-h', '--help' );
}

# help_text($command, $action)
# Renders concise, actionable help for one command or public subcommand.
# Input: command name and optional second-level action name.
# Output: UTF-8 help text ending in a newline, or dies for an unknown command/action.
sub help_text {
    my ( $command, $action ) = @_;
    die "Missing command name\n" if !defined $command || $command eq '';
    my $canonical = _canonical_command($command);
    if ( defined $action && $action ne '' ) {
        my $parent = "$canonical $action";
        my $nested = $COMMANDS{$parent};
        if ($nested) {
            return _render_root_help( $parent, $nested );
        }
        my $spec = $COMMANDS{$canonical} || die "Unknown d2 command '$command'\n";
        my $entry = ref($spec->{actions}) eq 'HASH' ? $spec->{actions}{$action} : undef;
        die "Unknown action '$action' for d2 command '$command'\n" if !$entry;
        return _render_action_help( $entry, $canonical, $action );
    }
    my $spec = $COMMANDS{$canonical} || die "Unknown d2 command '$command'\n";
    return _render_root_help( $canonical, $spec );
}

# help_request_text($command, $action)
# Renders one help request with the issue 867 D3 fallback: an unknown
# action for a known command renders the command's root help instead
# of dying, and the returned error text names the unknown action so
# the caller can report it and exit 1, matching the softened top-level
# road. Any other help error dies as before. The action half of the
# die text is matched greedily: the action is arbitrary user input
# and may itself carry an apostrophe (files don't help), which a
# [^']+ parse would defeat, leaving the fallback unfired and the die
# standing; the command half is a catalogue name and carries none.
# Input: command name and optional second-level action name.
# Output: list of help text and error text (undef when the request
# rendered exactly as asked).
sub help_request_text {
    my ( $command, $action ) = @_;
    my $text = eval { help_text( $command, $action ) };
    return ( $text, undef ) if defined $text;
    my $error = $@;
    if ( $error =~ /\AUnknown action '.+' for d2 command '[^']*'\n?\z/s ) {
        my $root = eval { help_text($command) };
        return ( $root, $error ) if defined $root;
    }
    die $error;
}

# _option_spelling($command, $option)
# Resolves one option token, already stripped of any "=value", to the
# full spelling the command's parser would accept for it, mirroring
# the spelling rules of the real parsers: Getopt::Long with its
# default configuration, under which a long name may be written with
# one dash or two, letter case is ignored, and an unambiguous
# abbreviation is accepted (auto_abbrev). The token itself when it is
# an exact known spelling; otherwise the one known long spelling it
# names exactly under case-insensitive comparison, or the one it
# abbreviates. An unknown token, an ambiguous abbreviation and a
# name matching two spellings that differ only in case resolve to
# nothing.
# Input: command name or path, option token without any "=value".
# Output: the resolved full spelling, or undef when none resolves.
sub _option_spelling {
    my ( $command, $option ) = @_;
    return if !defined $command || !defined $option || $option !~ /\A-/;
    my @all = options_for( _canonical_command($command) );
    return $option if grep { $_ eq $option } @all;
    my ($name) = $option =~ /\A--?(.+)\z/s;
    return if !defined $name;
    my @long = map { substr( $_, 2 ) } grep { /\A--/ } @all;
    my @exact = grep { lc($_) eq lc($name) } @long;
    return '--' . $exact[0] if @exact == 1;
    return if @exact;
    my @matches = grep { index( lc($_), lc($name) ) == 0 } @long;
    return @matches == 1 ? '--' . $matches[0] : undef;
}

# _option_takes_value($command, $option)
# Judges whether one option token, already stripped of any "=value",
# takes a separate value token for the command, following the real
# parsers: its resolved spelling stands in the command's value-taking
# spec (%VALUE_OPTIONS). A boolean option, an ambiguous abbreviation
# and an unknown option never take the following token as a value.
# Input: command name or path, option token without any "=value".
# Output: true when the option takes a separate value token.
sub _option_takes_value {
    my ( $command, $option ) = @_;
    my $spelling = _option_spelling( $command, $option );
    return 0 if !defined $spelling;
    my @values = @{ $VALUE_OPTIONS{ _canonical_command($command) } || [] };
    return ( grep { $_ eq $spelling } @values ) ? 1 : 0;
}

# _command_takes_data_arguments($command)
# Judges whether a command's first positional is data rather than an
# action: ask's question words, of's file target, and the query
# commands' file and query words, marked data_arguments in the
# catalogue. The distinction is the catalogue's own: an action-table
# command reads its first positional as an action and dies on an
# unknown one, while a data command consumes the word itself, so a
# help recovery that treats the word as an unknown action steals an
# invocation the command was written to serve. No other catalogue
# mechanism separates the two shapes.
# Input: command name.
# Output: true when the command's first positional is data.
sub _command_takes_data_arguments {
    my ($command) = @_;
    return 0 if !defined $command || $command eq '';
    my $spec = $COMMANDS{ _canonical_command($command) } || return 0;
    return $spec->{data_arguments} ? 1 : 0;
}

# help_request(%args)
# Detects explicit help syntax before the requested command can run.
# Input: command name and argument array reference.
# Output: list of canonical command and optional action, or empty list when no help was requested.
sub help_request {
    my (%args) = @_;
    my $command = $args{command};
    my $argv = $args{args} || [];
    die "Help arguments must be an array reference\n" if ref($argv) ne 'ARRAY';
    return () if !defined $command || $command eq '';

    my @args = @{$argv};
    # Dotted skill commands re-enter this helper as "skills _exec <skill>
    # <command> ...". From _exec onward, arguments belong to the skill CLI,
    # including its own native help flags.
    return () if _canonical_command($command) eq 'skills'
      && @args
      && ( $args[0] // '' ) eq '_exec';

    # A separator makes every following token literal command input. This
    # lets commands reserve words such as "help" as data targets without
    # the switchboard stealing the request first.
    my $separator_index;
    for my $index ( 0 .. $#args ) {
        if ( defined $args[$index] && $args[$index] eq '--' ) {
            $separator_index = $index;
            last;
        }
    }
    my $help_index;
    my $help_limit = defined $separator_index ? $separator_index - 1 : $#args;
    for my $index ( 0 .. $help_limit ) {
        if ( defined $args[$index] && ( $args[$index] eq '--help' || $args[$index] eq '-h' ) ) {
            $help_index = $index;
            last;
        }
    }
    if ( defined $help_index ) {
        return () if _delegated_cli_owns_help( _canonical_command($command), \@args, $help_index );
        my @before = $help_index > 0 ? @args[ 0 .. $help_index - 1 ] : ();
        my @path = _leading_action_path(\@before);
        return _help_path( _canonical_command($command), \@path );
    }
    return () if !@args;
    if ( $args[0] eq 'help' ) {
        my @after_help = @args[ 1 .. $#args ];
        my @path = _leading_action_path(\@after_help);
        return _help_path( _canonical_command($command), \@path );
    }
    # Issue 867 D3, CodeRabbit round: a command whose first positional
    # is data (ask, of, the query commands) is never claimed by the
    # middle or trailing help recovery below - the words before a
    # help token are that command's own input, and the invocation
    # belongs to the command's road, not to the fallback. The explicit
    # forms above (the --help flag and a leading help word) still
    # render help for these commands; only the recovery claims, which
    # presume an action table, are withheld.
    return () if _command_takes_data_arguments($command);
    # Issue 867 D3: a literal help token in the middle of the argument
    # list, with further tokens after it, is a help request for the
    # single unknown action named before it (d2 files zzz867 help
    # extra867). Before this claim the form left the help road
    # entirely and the command died on its own usage with the unknown
    # action named nowhere. A known action, a nested namespace or a
    # delegated CLI before the help token keeps the invocation with
    # the command, exactly as before, and a separator before the help
    # token makes it literal data.
    if ( !defined $separator_index || $separator_index > 1 ) {
        my $mid_index;
        for my $index ( 1 .. $#args - 1 ) {
            last if defined $separator_index && $index >= $separator_index;
            next if !defined $args[$index] || $args[$index] ne 'help';
            $mid_index = $index;
            last;
        }
        if ( defined $mid_index
            && !_delegated_cli_owns_help( _canonical_command($command), \@args, $mid_index ) )
        {
            my @before = @args[ 0 .. $mid_index - 1 ];
            my @path = _leading_action_path(\@before);
            if ( @path == 1 ) {
                my $canonical = _canonical_command($command);
                my $known = ( grep { $_ eq $path[0] } actions_for($canonical) )
                  || exists $COMMANDS{ "$canonical $path[0]" };
                return _help_path( $canonical, \@path, 'trailing-help' ) if !$known;
            }
        }
    }
    return () if defined $separator_index;
    return () if $args[-1] ne 'help';
    return () if _delegated_cli_owns_help( _canonical_command($command), \@args, $#args );
    my @before = @args[ 0 .. $#args - 1 ];
    my @path = _leading_action_path(\@before);
    if ( !@path ) {
        # Issue 867 D3: an option token the command does not know stops
        # the leading action path at the option, so the path comes back
        # empty and the invocation used to print the root help with the
        # action named nowhere and exit 0 (d2 files --bogus867 zzz867
        # help). Recover the first positional after such an option as
        # the action, so the fallback names it. A known option is
        # never the unknown one the scan starts from, in its exact
        # spelling or as an unambiguous abbreviation of it. An option
        # the scan meets on its way keeps its value only when its own
        # spec takes one: the token after a value-taking option, in
        # either spelling, is a value, never an action - while a
        # boolean option leaves the token after it readable as the
        # positional action.
        for my $index ( 0 .. $#before ) {
            my $token = $before[$index];
            next if !defined $token || $token !~ /^-/;
            ( my $option = $token ) =~ s/=.*\z//s;
            next if defined _option_spelling( $command, $option );
            my $later = $index + 1;
            while ( $later <= $#before ) {
                my $candidate = $before[$later];
                $later++;
                next if !defined $candidate;
                if ( $candidate =~ /^-/ ) {
                    ( my $met_option = $candidate ) =~ s/=.*\z//s;
                    $later++
                      if $candidate !~ /=/
                      && _option_takes_value( $command, $met_option );
                    next;
                }
                @path = ($candidate);
                last;
            }
            last if @path;
        }
    }
    return _help_path( _canonical_command($command), \@path, 'trailing-help' );
}

# _delegated_cli_owns_help($command, $args, $help_index)
# Detects help tokens that occur after argument parsing has crossed into a
# delegated external CLI, even when Dashboard wrapper options precede it.
# Input: canonical Dashboard command, argument array reference, and the index
# of an explicit --help/-h or trailing literal help token.
# Output: true when the external CLI must receive the help request.
sub _delegated_cli_owns_help {
    my ( $command, $args, $help_index ) = @_;
    return 0 if ref($args) ne 'ARRAY' || !defined $help_index || $help_index < 0;

    my $spec = $COMMANDS{$command} || {};
    if ( ref( $spec->{passthrough_actions} ) eq 'HASH' ) {
        for my $index ( 0 .. $help_index - 1 ) {
            return 1 if $spec->{passthrough_actions}{ $args->[$index] || '' };
        }
    }

    my $compose = $COMMANDS{"$command compose"};
    # The catalog only has one <command> compose entry: Docker Compose. Its
    # passthrough contract is defined directly in that catalog entry.
    return 0 if !$compose;
    return 0 if !@{$args} || $args->[0] ne 'compose';

    my $index = 1;
    while ( $index < $help_index ) {
        my $argument = $args->[$index] // '';
        if ( $argument =~ /\A--(?:addon|mode|service|project)\z/ ) {
            # Dashboard's Compose wrapper consumes these selectors and their
            # separate values. A help token before any Docker command remains
            # Dashboard help even when selectors were supplied.
            $index += 2;
            next;
        }
        if ( $argument =~ /\A--(?:addon|mode|service|project)=/ || $argument eq '--dry-run' || $argument eq '--no-dry-run' ) {
            $index++;
            next;
        }
        # Any remaining token is part of Docker Compose's own argv. Forward
        # later help markers unchanged rather than substituting wrapper help.
        return 1;
    }
    return 0;
}

# _leading_action_path($args)
# Extracts leading positional action names without mistaking option values for actions.
# Input: array reference of arguments preceding an explicit help marker.
# Output: ordered leading positional tokens before the first option.
sub _leading_action_path {
    my ($args) = @_;
    return () if ref($args) ne 'ARRAY';
    my @path;
    for my $argument ( @{$args} ) {
        last if !defined $argument || $argument =~ /^-/;
        push @path, $argument if $argument ne '';
    }
    return @path;
}

# _help_path($command, $path, $marker)
# Resolves the public action path preceding a help token into a catalog key.
# Input: canonical command string, array reference of positional names, and
# optional marker kind identifying a literal trailing "help" token.
# Output: canonical command plus optional action, the containing command for
# an empty path, or an empty list when a delegated CLI owns the help request.
sub _help_path {
    my ( $command, $path, $marker ) = @_;
    return ( $command, undef ) if !$path || !@{$path};
    my $spec = $COMMANDS{$command} || {};
    return () if ref($spec->{passthrough_actions}) eq 'HASH'
      && $spec->{passthrough_actions}{ $path->[0] };
    if ( @{$path} > 1 ) {
        my $nested = "$command $path->[0]";
        if ( exists $COMMANDS{$nested} ) {
            return () if $COMMANDS{$nested}{passthrough_arguments};
            return ( $nested, $path->[1] ) if exists $COMMANDS{$nested}{actions}{ $path->[1] };
            return ( $command, $path->[0] );
        }
    }
    if ( $marker && $marker eq 'trailing-help' && @{$path} == 1 ) {
        my $nested = "$command $path->[0]";
        return () if $COMMANDS{$nested} && $COMMANDS{$nested}{passthrough_arguments};
    }
    return ( $command, $path->[0] );
}

# _canonical_command($command)
# Resolves helper aliases and nested help namespaces to their canonical metadata key.
# Input: public command or namespace string.
# Output: canonical metadata key.
sub _canonical_command {
    my ($command) = @_;
    return '' if !defined $command || $command !~ /\S/;
    my $helper = Developer::Dashboard::InternalCLI::canonical_helper_name($command);
    return $helper if $helper ne '';
    return $command if exists $COMMANDS{$command};
    my @parts = split /\s+/, $command;
    my $base = Developer::Dashboard::InternalCLI::canonical_helper_name( $parts[0] );
    $base = $parts[0] if $base eq '';
    return join ' ', $base, @parts[ 1 .. $#parts ] if @parts > 1;
    return $base;
}

# _render_root_help($name, $spec)
# Renders command synopsis, description, options, and known actions.
# Input: canonical help name and command specification hash reference.
# Output: formatted help text string.
sub _render_root_help {
    my ( $name, $spec ) = @_;
    my $text = "Usage: $spec->{usage}\n\n$spec->{description}\n";
    if ( $spec->{options} && @{ $spec->{options} } ) {
        $text .= "\nOptions:\n";
        $text .= "  $_\n" for @{ $spec->{options} };
    }
    else {
        my @options = options_for($name);
        my %seen;
        @options = grep { $_ ne '-h' && $_ ne '--help' && !$seen{$_}++ } @options;
        if (@options) {
            $text .= "\nOptions:\n";
            $text .= "  $_\n" for @options;
        }
    }
    my @actions = actions_for($name);
    if (@actions) {
        $text .= "\nActions:\n";
        for my $action (@actions) {
            my $entry = $spec->{actions}{$action};
            $text .= "  $entry->[0]\n    $entry->[1]\n";
            my $nested_name = "$name $action";
            my $nested = $COMMANDS{$nested_name};
            if ($nested) {
                for my $nested_action ( actions_for($nested_name) ) {
                    my $nested_entry = $nested->{actions}{$nested_action};
                    $text .= "    $nested_entry->[0]\n      $nested_entry->[1]\n";
                }
            }
        }
    }
    $text .= "\nHelp: d2 $name --help | d2 $name help\n";
    return $text;
}

# _render_action_help($entry, $command, $action)
# Renders one subcommand synopsis, purpose, and accepted options.
# Input: two-element usage/description array reference, command, and action name.
# Output: formatted help text string.
sub _render_action_help {
    my ( $entry, $command, $action ) = @_;
    my $name = "$command $action";
    my $text = "Usage: $entry->[0]\n\n$entry->[1]\n";
    my @options = options_for( $command, $action );
    my %seen;
    @options = grep { $_ ne '-h' && $_ ne '--help' && !$seen{$_}++ } @options;
    if (@options) {
        $text .= "\nOptions:\n";
        $text .= "  $_\n" for @options;
    }
    return $text . "\nHelp: d2 $name --help | d2 $name help\n";
}

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::CLI::Help - canonical command help and action metadata

=head1 SYNOPSIS

  my @commands = Developer::Dashboard::CLI::Help::command_names();
  my $overview = Developer::Dashboard::CLI::Help::overview_text();
  my $help     = Developer::Dashboard::CLI::Help::help_text('docker', 'compose');
  my @actions  = Developer::Dashboard::CLI::Help::actions_for('path');
  my @options  = Developer::Dashboard::CLI::Help::options_for('api', 'add');

=head1 DESCRIPTION

Plain functions over one command catalogue, no object and no exports. The
catalogue is the one place a built-in command's usage, purpose, actions and
catalogued options are written down for help and completion, so those two
cannot describe two different command lines. The parsers themselves still
own what is accepted, and they can drift from the catalogue, so a parser
option missing from the options table is one completion never offers.
Nothing here runs a command or touches the filesystem.

=head1 FUNCTIONS

=head2 command_names

Takes no argument and returns the ordered list of canonical names backed by a
managed internal CLI helper, with C<version> last, that one being answered
without a helper of its own.

=head2 aliases

Takes no argument and returns a hash reference mapping each compatibility alias
to the canonical helper name it dispatches to - the same mapping helper dispatch
uses, not a second copy of it, so help can never offer an alias dispatch would
refuse.

=head2 overview_text

  my $text = overview_text();

Takes no argument. Returns the top-level help string: the d2 usage line, then
every built-in command in sorted order with its usage and description from
the catalogue, and a closing line pointing at per-command --help.

=head2 actions_for

  my @actions = actions_for($command);

Takes a command name, alias spellings included, and returns its action names
in catalogue order. An undefined, empty or unknown command, or one with no
actions, returns an empty list rather than dying.

=head2 options_for

  my @options = options_for( $command, $action );

Takes a command name and an optional action name, and returns the option
tokens the catalogue carries for that form, always ending with -h and
--help; that is not a promise the parser accepts no others. An undefined or
empty command returns an empty list; an unknown form still returns just the
two help tokens, since the catalogue lookup simply finds nothing.

=head2 help_text

  my $text = help_text( $command, $action );

Renders help for one command, or for one of its actions when the optional
second argument is given, a nested catalogue entry taking precedence over a
plain action entry. Returns the help string. A missing command name, an
unknown command and an unknown action each die naming what was asked for.

=head2 help_request_text

  my ( $text, $error ) = help_request_text( $command, $action );

Renders one help request through help_text with the issue 867 fallback:
an unknown action for a known command renders the command's root help
instead of dying, and the error text naming the unknown action is
returned alongside so the caller can report it and exit 1. The error is
undef when the request rendered exactly as asked; any other help error
dies as help_text does.

=head2 help_request

  my ( $command, $action ) = help_request( command => $name, args => \@argv );

Decides whether an invocation is asking for help before the command runs.
Takes a command name and an args array reference, dying if args is not one.
Recognises -h, --help, a leading help word and a trailing help word, and
a literal help word in the middle of the arguments when the single
positional before it names no known action (the issue 867 form, where
tokens follow the help word), and
returns the canonical command with the leading positionals before the help
token taken as the action path, whether or not they name a real action, so
a help flag whose first leading positional is not a catalogue action is
handed on as that path and help_text then dies unknown action; a recognised
action first still resolves to that action with a later ordinary positional
behind it. Returns an empty list when no help was
requested, when the command is missing, and at the narrow delegated seams
named below - the exact C<d2 of grep --help>, Compose arguments no dashboard
selector covers, and skill commands - not for every external-looking form:
C<d2 of rg --help> and C<d2 open-file grep --help> are claimed here and die
unknown action downstream.

=head1 PURPOSE

Provides the shared command catalog used to render explicit help and to keep
shell-completion subcommands aligned with private CLI dispatch.

=head1 WHY IT EXISTS

Help and completion had been maintained in unrelated places, leaving commands
without actionable help and valid actions out of TAB suggestions. This module
holds one tested inventory for built-in helpers, the switchboard's direct
C<version> command, compatibility aliases, nested actions, and concise synopsis
text.
The workspace catalog documents C<-c>, Docker flags C<-d> and C<--docker>,
and uppercase C<-C> for an explicit build with streamed progress. Docker mode
requires a registered path alias and runs through a Compose service named
C<workspace>.

=head1 WHEN TO USE

Use this module when adding a managed internal command, an actionable
subcommand, a compatibility alias, or changing the public CLI syntax.

=head1 HOW TO USE

  my $help = Developer::Dashboard::CLI::Help::help_text('docker', 'compose');
  my @actions = Developer::Dashboard::CLI::Help::actions_for('path');
  my @options = Developer::Dashboard::CLI::Help::options_for('api', 'add');
  my @workspace_options = Developer::Dashboard::CLI::Help::options_for('workspace');
  my @request = Developer::Dashboard::CLI::Help::help_request(
      command => 'api', args => ['--help'],
  );
  my $overview = Developer::Dashboard::CLI::Help::overview_text();

The help request result is empty when the arguments do not explicitly ask for
help or when a delegated command owns the request, even if Dashboard wrapper
options precede the delegated command; otherwise it contains the
canonical command and an optional action name. In particular,
C<d2 of grep --help> and C<d2 docker compose config --help>
leave their trailing help options with grep or Docker Compose. That ownership
is preserved when C<of --print> or Docker Compose selectors occur before the
delegated command. Dotted skill invocations enter the private C<skills _exec>
dispatch; help detection stops there so a skill CLI receives its own C<-h> or
C<--help> unchanged. The built-in Compose synopsis remains available as
C<d2 docker compose --help> or C<d2 help docker compose>. The spelling
matters there: a literal C<help> word after compose never claims
dashboard help itself, trailing or not and selectors or not, because
the compose entry takes passthrough arguments, so C<d2 docker compose
help> and C<d2 docker compose --service web help> leave the word in the
Compose arguments; the first exact C<--help> or C<-h> prints dashboard
help only when everything between compose and that flag is dashboard
selectors in their exact spellings, each value-taking selector covering
the next token, and any token before the flag that no selector covers
leaves the flag with Compose instead.

=head1 WHAT USES IT

The public switchboard and private helper dispatcher call this module before
running built-in operations. C<Developer::Dashboard::CLI::Complete> uses the
action and option catalogs to generate TAB candidates for commands, nested
actions, flags, and targets following global help.

=head1 EXAMPLES

  d2 api --help
  d2 path cdr --help
  d2 of --print grep --help
  d2 docker compose config --help
  d2 docker compose --service dev exec dev docker --help
  d2 workspace --help
  d2 of grep --help
  d2 help docker development
  d2 complete 3 d2 api add -
  prove -lv t/265-cli-help-completion-contract.t

=cut
