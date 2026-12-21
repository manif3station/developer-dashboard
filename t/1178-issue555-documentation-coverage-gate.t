use strict;
use warnings;

# Issue 596, for issue 555 AC22: documentation coverage is held by
# a test, not by memory. Adopted by the Priya/Lucas pair from the
# closed PR 562 record after verification against master, with
# routes and underscore exported names ruled in by Ryan (18 Dec
# 2026). Floors stand at the count of each face when they are set,
# not a percentage of it, and a floor passes on growth and fails
# only on shrink below it, by Ryan's ruling: growth is no red of
# itself, and a count standing above its floor is diagnosed stale
# so the floor is raised to that count in that change. Every
# sub-floor, a parser, a route file, the ps1 table and the
# inventories included, is named in its own test the same way, and
# no floor anywhere in this file is an exact count. The decay in
# that ruling is conscious and named, not papered over (Maya): the
# stale line is a diagnostic alone, so growth nobody raises the
# floor for, and a later shrink back to the floor, pass silently,
# and one unit lost while another lands in the same face offsets
# inside the floor the same way. A floor holds the count it was set
# at, never the count the tree grew to; raising it is review's and
# the pair's job in the change that grows it.
#
# The 17 Dec 2026 counted audit found documentation partial and in
# places false, with no test holding any of the numbers, so 100
# percent would have been a day, not a gate. This file enumerates
# the public surface FROM THE CODE, never from the documentation,
# and fails by name when a unit lands undocumented:
#
#   1. Public subs. Every lib/**/*.pm, named sub declarations owned
#      by the package standing at that point, indented declarations
#      and declarations sharing a line with a package statement or
#      another statement, or split across lines, included (a named
#      sub is a package sub however it is laid out), comment text
#      and heredoc bodies skipped
#      (PageRuntime generates Perl programs whose subs are not its
#      own), documented by name in that module's own POD (a heading
#      or item, C<...>, a method, fully qualified or plain call, or
#      leading a verbatim line). Every module must also carry NAME,
#      SYNOPSIS and DESCRIPTION. Underscore subs are private by the
#      product's own convention and DESTROY is not a caller face;
#      both are named below, and import and AUTOLOAD ARE in, an
#      AUTOLOAD here being public dispatch (File, Folder, both
#      Handle packages, the GoRoutine DBI proxy), not boilerplate.
#   2. CLI commands and aliases. InternalCLI helper_names and
#      helper_aliases plus the bin/d2 switchboard words help and
#      version, each command named as "d2 <command>" in the Help
#      catalogue and in the bin/d2 POD. The catalogue carries the
#      aliases by delegating to helper_aliases, so no literal stands
#      there to check; each alias is named in the bin/d2 POD.
#   3. CLI actions. Dispatch literals: $action/$sub comparisons,
#      a quoted default around the variable included, under each
#      $cmd section of share/private-cli/_dashboard-core, the lib
#      dispatchers for api, file, path and skills, the OpenFile
#      leading words under of and open-file alike, and the
#      RuntimeControl scope words (log and logs all, web and
#      collector, and the restart and stop scopes), each named in
#      command context in the Help catalogue or the bin/d2 POD:
#      d2-led, a usage-led Help field, or leading a code segment,
#      never the phrase in prose or a heading, where log all errors
#      discharged log all. Internal foreground commands, skills
#      _exec, the docker help words and the unreachable restart and
#      stop collector scopes are excluded by name below.
#   4. CLI options. Every GetOptionsFromArray specification, and
#      every specification passed through the CLI::Paths wrapper
#      _get_options_from_array, in lib
#      and in the public _dashboard-core sections (a "!" boolean
#      also owes its --no- spelling), bin/d2 and the core preamble
#      included, the manual option literals in bin/d2, CLI::Ticket,
#      CLI::Upgrade, CLI::OpenFile, CLI::Paths, CLI::Skills, CLI::Help
#      and DockerCompose, and the ps1 option
#      table in xlib/Ps1Engine.h. Delegated argument sets (grep, rg,
#      Docker Compose) belong to those tools and are not enumerated.
#   5. Configuration keys. Every literal hash key in a subscript
#      chain read off the configuration carrying variables named
#      below, quoted or bare at any depth, in lib and
#      _dashboard-core.
#      This is the one face Perl cannot enumerate exactly: a key
#      read through a differently named variable is outside it, and
#      the header says so rather than pretending. Hash literals and
#      defaults on the configuration variables proper, and the two
#      save calls, are in at the tied expression's own level, an
#      inner, seeded, nested or plus fallback, either ternary branch,
#      a defined-or or or-assign chain and a fallback in call or
#      return position included, a literal inside the call before the
#      fallback being that call's and no setting: a key first standing
#      in a defaults table
#      is a setting before anything reads it back.
#      Computed and state fields that share those variables are
#      excluded per file and key, with reasons.
#   6. Environment variables. $ENV{...} and its slices and hashes,
#      $env:..., Python os.environ, shell reads in any case with
#      locals tracked as named below, the export forms named where
#      they stand (a value, several to a statement, two-step, declare,
#      typeset or local with an x flag, an append, quoted and dash-dash, an
#      indirect expansion being a named residual below), the env
#      command and sudo, over lib, all of bin, share/private-cli,
#      script, docs/images/diagrams.py, app.psgi, Makefile.PL and the
#      installers. A shell-supplied name is no setting where a shell
#      expansion reads it, and a unit through $ENV{...}, an export,
#      env, sudo or a hash. Internal markers, test seams
#      and CI variables are excluded by name with reasons, never
#      silently.
#
# Documented, for faces 4 to 7, means named in the documentation
# corpus: docs/wiki templates, guide POD, module POD (Help.pm by
# its POD alone, never its code), bin/d2 POD and README. That is named, not a quality
# grade; truth is the hostile read's job. What this gate promises
# is narrower and mechanical: nothing new lands unnamed.
#
# Every exclusion must still be enumerated. A stale exclusion fails
# here too, so the lists below cannot rot into a silent allowlist.
# Denominators have floors, so an enumeration that quietly breaks
# and finds nothing fails instead of passing empty.
#
#   7. Routes. Literal $path, $request_path, $route_path and $uri
#      eq or ne comparisons, a quoted default around the variable
#      included, and the literal Dancer route table (get/post/any
#      and friends) in every module, a floor per route file, the
#      path sub-delims ;,!()$[] and a typed :id[Int] token in the
#      alphabet, either quote style, a q literal or side of eq, each
#      named as a whole token in code context in the documentation
#      corpus with route context next to the token itself: a capital
#      method directly before it, a methods-alone table cell before
#      its cell, or route, endpoint or redirect directly after it
#      and one of those, WebSocket, URL or HTTP directly before it,
#      never context anywhere on its line and never a bare token in
#      prose, where a filesystem path in another route's description
#      or an aside already standing in the corpus would discharge a
#      new route unfalsifiably (the coverage lists under
#      docs/coverage are deliberately NOT corpus: a route added only
#      to a coverage list is not documented). The root route stands
#      backticked or in C<...>, or bare only where a method names it
#      directly or in the cell before it, a separator slash in
#      HTTP / HTTPS or GET / POST being no route. A Dancer string route is a literal table
#      entry however it captures, so a :token segment, a splat and a
#      megasplat are in, any with no method list included; Dancer2
#      offers no head verb (get answers get and head), so none is
#      scanned. Regex routes ($path =~ shapes such as
#      /app/<name>), HTTP methods as units of their own, a method
#      here being credit context alone, query and body parameters,
#      headers, status codes and the WebSocket subscription grammar
#      are a named limit: their unit lists stand in the coverage
#      record and no mechanical gate claims them.
#   8. Exported names. Export literals, public and underscore,
#      single or
#      double, in @EXPORT and @EXPORT_OK assignments, pushes, mixed
#      lists, %EXPORT_TAGS whole, by key and by a push into a tag,
#      and indexed or sliced writes in lib, each
#      documented by name in
#      that module's own POD, because 555 documented them
#      deliberately and face 1 excludes underscore subs wholesale.
#      A re-export by array reference (Dashboard.pm re-exporting
#      GoRoutine's @EXPORT) carries no literal and is judged where
#      the literal stands, in the owning module.
#   9. Documentation images. Every image in docs/images referenced
#      in the published set the face names where it stands, the wiki
#      templates, guide and module text, bin/d2, README, SECURITY.md
#      and the README header source, png, svg, jpg, jpeg, gif, webp,
#      bmp, avif and ico, apng, tif and tiff, a relative, img src,
#      subfolder, dotted, retina, %20-spaced, queried or
#      uppercase-extension reference included whole, and every such
#      reference on disk. Its limits, named: a literal-space
#      reference, an image outside docs/images or named without an
#      images path, a picture in a POD comment block or a root .pod
#      page, and a raw module code comment, the module text standing
#      whole for its POD pictures, which can reference one. Whether
#      a screenshot still shows the product is the hostile read's.
#      docs/assets stands outside it, the banner and the
#      unreferenced logo excluded by name in the pictures record.
#
# Relationship to t/15-release-metadata.t: complementary, not a
# duplicate. t/15 gates the Help catalogue against the manual, so a
# dispatch action never added to Help is invisible to it; this gate
# enumerates the dispatch and the code surface itself.
#
# Named limits, in code and in no denominator here: positional
# slots and special forms; regex routes and their parameters;
# pictures and prose truth; XS subs, use constant, exported
# variables, generated accessors and the JavaScript public surface;
# subs in bin, share, app.psgi and script; a new bin/d2 switchboard
# word (help and version are named, not enumerated); second-level
# and positional CLI vocabularies and any new lib dispatcher file;
# option names are a global set, not command plus option, and a new
# manual parser outside the seven named lib files and bin/d2 escapes; dispatch
# shapes in existing files beyond eq literals (hash-table and regex
# dispatch, q() literals, grep over qw, other variable names,
# option specs held in a variable or qw list, the <> handler); configuration
# keys read through an unlisted variable or an unlisted literal
# shape, hyphenated
# or dotted, and a common-word key can pass on an unrelated corpus
# word; C getenv in xlib, computed environment names; error
# messages. The errors enumerator from the 588 round is dropped
# under the sense test, named here: counting die and warn sites
# only counts names, its denominator was proved wrong once (heredoc
# generated dies omitted, fields and ps1 counts off), and the
# biting version would make every reworded message a documentation
# edit at a keeping cost above the hostile reads it replaces.
# Errors stay hostile-read territory. A sub documented by an
# incidental call-shaped mention counts, and NAME, SYNOPSIS and
# DESCRIPTION are presence only. Help catalogue extraction is
# field-shaped, not a structural parse (third reviewer round,
# judged diminishing returns): a usage or description nested in an
# unrendered sub-hash of a command spec, and a %OPTIONS value under
# a key no command renders, can still credit text users never see.
# No such field or detached entry stands today, options values are
# option spellings in practice, and a brace-depth catalogue parser
# costs more to keep than the hypothetical leak; review sees any
# new unrendered field. Everything else that round named is fixed
# below with probes. The code and POD split is line-shaped, not a
# Perl parse (fourth reviewer round, judged the same way): a
# column-zero __END__, __DATA__ or =word line standing inside a
# multiline quoted string, a q{ ... } body above all, is read as
# the host's own marker, so code after that string can leave the
# inventory, environment reads included. No such marker stands in
# a string today: every column-zero end marker in the tree stands
# at a file tail, and the generated programs this codebase
# writes are heredocs, which the split tracks in both modes, a
# marker inside a body included. Tracking multiline quoted
# tokens across lines would make the scanner a Perl parser and
# break the rule the comment stripper is built on, that a shape
# this scanner misreads costs one line and never the file: one
# misread quote would then swallow genuine POD and end tails
# whole. Review sees a marker planted in a string; an author who
# needs one has the heredoc the rest of the tree uses.
# Ruth hostile round (18 Dec 2026), judged: environment hashes,
# the OpenFile grep and rg words, a comment phantom, per-parser
# action floors, and the plausible spec, callback, GetOptions,
# ps1, configuration, Dancer and NO_COLOR shapes are fixed below
# with probes, and documentation credit no longer comes from a
# POD or HTML comment or from a URL. Named limits that round
# leaves: a Dancer prefix block (its inner literal is seen without
# the prefix), maintainer script options outside lib and the core
# (script/sync-wiki), a shell variable read unbraced with no product
# prefix,
# PSGI $env->{...} fields (not environment variables), and a
# negated or incidental visible mention, which is named, not a
# quality grade, as above.
# Ruth re-attack minimums (18 Dec 2026), judged: a defined-or or
# or-assign configuration or environment literal, a parenthesised
# export push or unshift, the RuntimeControl scope words above, a
# quoted punctuation command or alias such as '?', Python
# os.environ and os.getenv reads, Dancer token and splat string
# routes, and AUTOLOAD are fixed below with probes. Nested wiki
# credit was real and is closed by the publisher's own rule:
# script/sync-wiki reads docs/wiki by readdir, top level only, so
# a nested page is published nowhere and the corpus now takes the
# top-level templates alone, INVENTORY excepted as before, which
# also puts any nested coverage or archive record outside it.
# Cache was judged no escaped unit, not invented into one:
# GOCACHE and GOMODCACHE are $ENV reads already held and named in
# the wiki, cache_root, home_cache_root and alias_cache_key are
# public subs, the $cache variables are in-memory records, the
# PowerShell bootstrap cache is a private core sub whose behaviour
# Help names, and no cache command, action, option, configuration
# key or route stands in the tree (Cache-Control is a header, a
# limit named above). Limits this round leaves, the typed token
# closed in the 8703db2c5 round below: a regex quantifier leaked
# into a string
# route, a scope word validated in a shape other than the anchored
# alternation or a $scope eq literal in its own sub, and a sub
# documented by name in its module POD where two packages share
# the name (Handle AUTOLOAD is one heading covering both, read and
# true today; the check is by name per module, not per package).
# Ruth round after that (18 Dec 2026), judged: a route or an option
# named only as a bare prose token, or an option standing only in
# prior text about another tool (cpanm --notest, python -m pip, a
# shell -f), credits nothing - both faces now take code context
# alone, and an option there must be led by d2 or by options alone,
# so a foreign command line discharges no d2 spelling. Every route
# and option today survives that on its own documentation, checked
# occurrence by occurrence, the single letters included. Residual,
# named: a new route spelling a short path already standing in
# code context on its own, a backticked /tmp above all, and a
# backticked option in a page about another tool, can still pass;
# no mechanical scan tells those from the product's own rows, and
# the hostile read sees the addition. A shell self-default,
# PERLBREW_ROOT="${PERLBREW_ROOT:-...}", is an inherited environment
# read, not a local, and is held. Text after __END__ or __DATA__
# credits only where it is a real POD block, plain and data text
# never. The scanners are memoised, the same sources having been
# slurped, split and comment-stripped once per face before.
# Ruth re-attack after that (18 Dec 2026), mutation-audited: the
# union was real. Documents are judged one at a time, a route needs
# method or route context on its own line (every route today has a
# method table row, so none is excused), every shell operator ends
# d2's command and a listed foreign tool between d2 and an option,
# on an option-alone line or in CSS text discharges nothing
# (--line had passed on the CSS theme variable; its own open-file
# Usage row holds it now), an environment name needs code context
# or a table row, and a filename, italic aside, other-module link,
# index entry or raw POD format block credits no sub. False reds
# closed with them: bare table rows, tilde fences, Usage rows,
# bullets, bold spans, combined and attached shorts and fence
# continuations. Proved false and left: segment joining and a
# longer route or environment name crediting a shorter one (whole
# tokens already), a URL or host and port route, =comment (an
# unknown directive, its paragraph renders), POD after __DATA__
# (it renders) and a =head in a heredoc (tracked). Residual, named
# and not claimed closed: an option alone in ticks on a line naming
# no tool, a root --installdeps above all, an unlisted foreign
# tool, a route spelling a path that already stands in a method or
# route line of its own, an incidental verbatim call, and a
# negated mention. No scan tells those from the product's own rows
# without false-redding the options held by option-alone rows
# today; the hostile read sees the addition.
# Ruth round after that (18 Dec 2026), mutation-audited item by
# item: routes are scanned in every module with a named floor per
# route file (App alone was the union, so DancerApp could die
# silently), a route after a closing brace, a comma method list and
# an optional :id? token count; a scope alternation must be tied to
# $scope or the leading argv word and the core collector guards the
# restart and stop exclusions rest on are asserted; PowerShell
# $Env: and ${env:} in any case, a spaced $ENV { }, a bare export of
# a name the source never assigns, local %ENV literals, plain keys
# returned by an env sub, a plain braced shell read and a UTF-16
# source count; a |? alias, GetOptions in bin/d2 and the core
# preamble, the Help, OpenFile, Paths and DockerCompose manual
# parsers (eq, anchored regex and option tables, the Help catalogue
# tables excepted as documentation), a --name= regex, q~ specs,
# EXPORT_TAGS, qw(&name), an assigned fallback literal, a deep q
# subscript and a comma slice, and a ps1 boolean whose return 3
# stands on another line count; sub declarations are read with
# string tokens blanked, C comments leave the ps1 header, and the
# DESTROY exclusion is held to a real declaration, not comment or
# string text. Limits, named and not claimed closed: string
# blanking holds the sub face, where a literal is never the unit,
# and a shape spelled inside a string on a literal face (a route or
# option example in q{...}) can still be taken for the real one,
# failing loudly for documentation rather than passing silently; a
# manual parser in a file outside the named manual set, a computed
# export or tag, and an env sub not named for the environment
# escape, as the dispatch limits above already say in kind.
# Priya self-attack, as Ruth (18 Dec 2026), mutation planted first
# across every face: a glob installed sub (GoRoutine spawn,
# process_running, wait_process and import stood in no denominator,
# import undocumented by name and red below until Tim names it), a
# class method, an async sub, a ne guard, a shared, brace led or
# line split core section, a parenthesised leading word, a capturing
# scope alternation, q command and alias literals, a concatenated
# Help field, a parenthesis free or parser object GetOptions, a short
# boolean negation, a manual -? and capturing regex, a reversed,
# strncmp or ternary ps1 boolean, a plain deep, section slice,
# accessor or plus configuration key, a shell expansion past its
# operator, a product name a shell sets, SetEnvironmentVariable, a
# Python membership test, an env arrow write, a container setting
# (LC_CTYPE, documented; COMP_WORDS, bash supplied and excluded by
# name), a request_path, uri, plus or ne route, and a q or spliced
# export are fixed below with probes; an English get or delete, a
# css fence and a prose parenthetical credit nothing; the module and
# wiki inventories and every parser floor name decay. Limits this
# round leaves, named and not claimed closed: a combined manual
# short group accepted whole, an env sub implicit return, a Usage
# row for an unlisted tool (the unlisted tool residual above), a
# configuration key named in prose alone (the common word limit
# above), and a qualified glob into another package.
# Ruth round at 1384ca8ad (18 Dec 2026), mutation-audited item by
# item, every item fixed with a probe or named here: code-shaped
# strings are blanked on every literal face, not the sub face alone,
# an interpolated read kept; q: and the other punctuation delimiters
# are tokens, and a q or qw token is respelled plain so each scanner
# reads it; a PowerShell block comment enumerates nothing; shell
# names are read in any case, an operator expansion everywhere and a
# plain lowercase or mixed read in a shell source, with assigned
# tracking whole (separator, keyword, for, read, select, getopts,
# printf -v, mapfile, append, array, indexed, declared and several
# to a statement) and the export forms named where they stand,
# declare and typeset with an
# x flag included, beside an indexed or sliced Perl export; the
# maintainer exclusions are stale-checked in a test of their
# own, no run visibility claimed, prove hiding a passing name;
# docs/images is face 9, an image referenced and gone or on disk and
# orphaned failing by name; logs carries its scopes as log does,
# which reds log all with logs all, logs web and logs collector
# honestly below until the words land, the log all red named here
# as the logs ones are, no change to that face standing unnamed; a qw table carrying a bare -- or - and a ne
# manual guard count, CLI::Skills standing in the manual set; an
# inner, subscript and ternary configuration fallback and a
# write-only save_global_web_settings key count; a percent, ampersand
# and equals route counts whole; the collector guard is code context,
# no string and no constant false; and a line-start if guard ends no
# core preamble, the regression that round named, a split $cmd
# condition still ending it. Residuals, conscious and not claimed
# closed: a unit assembled by concatenation, eval or a computed name,
# and a string spelling code in a shape the code-shape list does not
# name; a plain lowercase shell read generated inside a Perl heredoc,
# where it cannot be told from a Perl scalar, and an unbraced shell
# read of a name with no product prefix; a generic command prefix
# assignment, IFS= above all, which is a local spelling in practice;
# dead code wider than a constant-false condition; a label spelled q:
# with no whitespace after it; and whether a screenshot still shows
# the product, which is the hostile read's. words, jobstates and
# update_terminal_cwd came out of the lowercase scan and are excluded
# by name where they stand: zsh's and macOS Terminal's, set by nobody
# here.
# Ruth round at 8703db2c5 (18 Dec 2026), probed item by item against
# the scanners first, every true item fixed with a probe: the core is
# code, not raw text, so a q~ example or a generated heredoc opens no
# section and a comment inside a split condition ends no preamble, a
# plain comment line proved false, the openers standing at a line
# start; blanking is as wide as the scanners it guards (a subscript
# comparison, a dispatch pattern, a parenthesis-free or method
# GetOptions, the Python, C, slice and hash environment reads, a
# configuration slice or accessor, a parenthesised or method-list
# route, an alias pair, a quoted list) and a percent, at or dollar
# hard after a slash is path text, so /x/%name=1 stands; an inner,
# seeded, nested or plus fallback, either ternary branch and a
# fallback in call or return position count on the configuration and
# environment faces alike; the collector guard holds nothing in a qq
# or double-quoted string, under if(0), unless(1), while(0) or an
# empty string, or behind an and-constant-false, and an or-zero,
# modifier, unless-ne, else and warn-then-die guard counts; a shell
# local set in a subshell or a case arm, by let, arithmetic, mapfile
# arguments, coproc, integer, a quoted printf -v or time is no
# environment, and a local -x, an append, quoted or dash-dash export,
# the env command and sudo are units, export -p proved naming
# nothing; D2_FONT_DIR and CPAN_AUDIT_FRESH_DAYS stand in a test name
# of their own and stale-checked, no more claimed than that, prove
# hiding a passing name as it hides a diag, the ruling on publishing
# maintainer inputs still owed; a route takes
# ;,!()$[] whole, a typed token included, a sentence semicolon still
# naming the route before it; an image reference counts relative, in
# an img src, a subfolder, dotted, uppercase of extension or with a
# query, the root security page and the README header source in the
# published set, an HTML comment on no page; and this header and the
# POD below are trued to the faces as they stand, counts unmoved at
# subs 658, commands 47, actions 73, options 90, configuration 110,
# environment 114, routes 15, exports 140 and images 41, so every
# floor then stood at its count. Residuals, named and not claimed closed: a
# generated-script read spelled in a Perl string, $env:NAME above
# all, which no scan tells from the script the product really writes;
# a fallback assigned to some other variable, held out by the probe
# above; a dead wrapper wider than a constant, and a guard behind a
# condition no constant decides; a bare command prefix assignment,
# IFS= above all; a route apostrophe, hash, caret, bar or braces; an
# image named only in a module code comment, the raw module text
# being what carries its POD pictures; and a string spelling code in
# a shape the list still does not name.
# Ruth round at 6a62ad7bb (18 Dec 2026), her bounded minimum fixed
# with probes and the rest named here, no further spelling round
# past it: the env flag walk terminates on env -i, --help, --version
# and an attached -u, the hang that wedged a proof on one diagnostic
# line; blanking eats no bare word in the shapes probed then, a
# qw=s or qw! specification still vanishing until the round
# below, environ and helper_names being units where they stand; a tied configuration or environment
# expression yields its own level's literals alone, so an inner
# literal steals nothing, defined-or and or-assign chains, save,
# return and field ternaries, a hash value and an array fallback
# count, and a caller above save_global_web_settings is read; the
# collector guard dies nowhere behind die if 0, die unless 1, a
# negation, a zero test, and 0, the else of if(1) or if(00), and a
# reversed eq is no false red; paren text in a core condition loses
# no GetOptions; a plain local in helper_names, an escaped
# interpolation, a single-quoted shell expansion and a hash comment
# hard after a semicolon are no unit in the cells probed then, the
# single-quote span, statement truncation, seen-tracking and
# bash-supplied claims of that round proved too wide at 68180fd
# and corrected below; a two-step export, sudo -u and
# preserve-env, env after if, a timeout, its path or nohup and an
# at-Q expansion are units; a ps1
# return (3) and a braced block, an EXPORT_TAGS key and push, and
# every floor then asserted equal to its count, now at least its
# count by Ryan's ruling above; docs/images/diagrams.py
# is an environment source, D2_FONT_DIR stale-checked with its
# ruling still owed and no visibility overclaimed; an image counts
# whole, retina, dotted folder, %20-spaced, bmp, avif and ico
# included, a.png-old, a.png~ and a.png@2x still crediting a.png
# until the round below,
# a.pngx and a.png.bak crediting nothing. The environment count
# genuinely moved, 114 to 121, and its floor with it: eight two-step
# exports already documented came in (CPPFLAGS, LDFLAGS,
# OPENSSL_PREFIX, PKG_CONFIG_PATH, HOMEBREW_NO_AUTO_UPDATE,
# HOMEBREW_NO_INSTALL_CLEANUP, PROMPT_COMMAND and PS1) and
# BASH_VERSION went out as bash-supplied, the delta read unit by unit
# against the 6a62ad7bb scanners. Every other count stands: subs
# 658, commands 47, actions 73, options 90, configuration 110,
# routes 15, exports 140 and images 41. Conscious residuals, named
# and not claimed closed: an indirect shell expansion, ${!name} and
# a prefix ${!DD_*}, whose name is a value no scan holds; a command
# chosen into a scalar in helper_names and returned by name; a guard
# behind a dead elsif chain, a constant wider than the spellings
# named where it stands, or a die behind a short-circuit; q- q= q$
# and q, delimiters, a multiline q:, __END__ in POD, a qq literal
# assignment; a route lookbehind tilde, colon, semicolon or plus and
# an /x:1 credit; a =begin comment image, SECURITY.pod and
# CONTRIBUTING.pod pictures; nested PowerShell blocks, an env sub
# bare, plus-brace or implicit return past the shapes held, qw=, and
# Set-Item Env:; and a literal tied through a variable this
# file does not name.
# Ruth round at 68180fd (19 Dec 2026), her bounded minimum fixed
# with probes and the rest named here, no further spelling round
# past it: a quote-aware shell walk, so echo 'x' ${GATE:-} 'y' and
# printf '%s\n' "${GATE:-}" 'done' are reads, a single-quoted
# expansion, $DD_ unbraced included, is text, a perl -e, shell or
# python -c or env -S program keeps its own reads where a comment
# naming one does not, a hash in quotes kills no hash form or name
# after it, and an export, env or sudo statement ends at no
# semicolon in a command substitution or in quotes, at no escaped
# space and at no backslash continuation; shell-supplied names
# scoped to shell reads and completed, BASHPID, the epoch names
# and the zsh names included, $ENV{HOSTNAME}, $ENV{PWD} and export
# HOSTNAME standing as units; a self-default judged on real
# assignments alone, so a Usage line, a printf or grep argument, a
# case pattern, a command prefix and a local in a command
# substitution or subshell hide no inherited read, and ${GATE:?}
# is a unit; sudo env, a negation, if and while export, builtin,
# time, nice, xargs, setsid, stdbuf and a timeout flag with its
# own argument stand as anchors, env -a, a bare -, a cluster, a
# split string in either spelling and the BSD -P and -L, and sudo
# -r, -t, -a, -c and -U with their kin, in the flag walks, and a
# declare -g -x with them; a parenthesised whole branch,
# $cfg = load() // ({ k => 1 }), on the configuration, save and
# environment faces alike, an inner call literal still that
# call's; a qw=s or qw! specification, blanking asking for a qw
# token whole; an image lookahead, a.png-old, a.png~ and a.png@2x
# crediting no a.png, apng and tiff in the one extension list;
# and this header trued, the export, exclusion, floor, face 6 and
# face 9 claims above included. Counts unmoved at subs 658,
# commands 47, actions 73, options 90, configuration 110,
# environment 121, routes 15, exports 140 and images 41, the two
# honest reds standing: GoRoutine::import and log all with logs
# all, logs collector and logs web. D2_FONT_DIR stays excluded
# and stale-checked, Ryan's ruling on publishing maintainer
# inputs still owed, named here and where it stands. Conscious
# residuals, named and not claimed closed: a real read behind an
# escaped backslash, a double backslash dollar in a quoted string
# or an s/// replacement, blanking judging the backslash alone; a
# helper command held in a local list in helper_names and returned
# from it; a flagged local in a command substitution, local -r
# above all, in the assigned tracking for braced reads, the
# self-default walk keeping its scope; a collector die behind
# die if '0' or a constant wider than the spellings named; a hash
# value literal counted whole, an overcount that fails loudly for
# documentation and never passes silently; a literal-space image
# reference, %20 being the spelling held; a read, mapfile or
# function-local name in the self-default seen set past the
# assignments, for, select and arithmetic held; a quote or
# substitution nested inside a braced expansion's own default
# past the spans walked; an option specification list in a qw, as
# the named limits above already say; and a wrapper, flag or
# anchor spelling past the ones named where they stand.
# Maya cross-pair re-check (19 Dec 2026), her bounded minimum fixed
# with probes and the scanner rounds stopped there, everything else
# she named a conscious residual below and not scanned: an action
# needs command context, never its phrase in prose, which reds
# collector logs honestly beside the reds already standing, its
# Help description saying logs is accepted and its usage row naming
# log alone, every other action checked occurrence by occurrence
# and standing on a d2-led row, the wrapped C<d2 open-file rg>
# included; a parenthesis-free final GetOptions specification, a
# defaulted dispatch or path variable, and an incremental alias
# with a punctuation target count, a wrapper definition and a die
# string specifying nothing; an option alone is judged by the
# anchor its own clause attributes it to, cpanm accepts --x, d2
# does not, crediting nothing, an attached placeholder or value
# names its first short letter alone, and route context stands
# next to the token, never anywhere on its line, a bare separator
# slash being no root, all ninety options and all fifteen routes
# standing on their own documentation after it, checked before
# this landed; the ps1 table takes a floor like every other face,
# the cell count is held in a cell of its own, and a comment inside
# %COMMANDS, between its real fields, is probe-held where the old
# probe stood after the catalogue. The paper is trued with them:
# the diagnostic-only floor decay at the top, no exact floor
# anywhere, faces 3, 7 and 9 as they stand, and the q limit in
# plain words, a q family token counting only in the delimiters
# the token scanner names where it stands, q- q= q$ and q, a
# multiline q: and a qq literal assignment outside it, as the
# rounds above name in kind. Counts unmoved on this base at subs
# 658, commands 47, actions 73, options 90, configuration 110,
# environment 121, routes 15, exports 140 and images 41; the honest
# reds are GoRoutine::import, collector logs, log all, whose row
# lands in another change and clears on composition with it, and
# logs all, logs collector and logs web. D2_FONT_DIR stays excluded
# and stale-checked, Ryan's ruling on publishing maintainer inputs
# still owed. Conscious residuals, named and not claimed closed, no
# further spelling round past them: a configuration or environment
# hash literal in comma pairs or a qw list, and a bless literal; a
# bare docker -e NAME with no value, judged not cheap safely, a
# perl -e and an exec list standing in the same sources; putenv and
# unsetenv; a coderef glob install and a quoted &_name export; a
# parenthesised route literal; cmp and accessor dispatch,
# punctuation actions, and a core section opener not at a line
# start; credit judged per document but format-blind inside it, a
# markdown shape in POD and a POD shape in markdown alike; an
# environment or configuration common word in code context; an
# unclosed fence or comment turning the rest of its own document;
# offsetting within a floor and the diagnostic-only decay above;
# help and version hardcoded, the plus two in the command count,
# never enumerated from the switchboard; environment exclusions
# global by name, never per file; a non-Git tree with no docs/wiki
# skipping whole, export damage included; and this file shipping
# in t/ as a CPAN skip_all where xt/ may be its cleaner home,
# Ryan's ruling owed. Recomposition against current master, fresh
# proofs and reviewers at head, and Hugo last are the gates after
# this, never another scanner round by themselves.
# dist.ini excludes docs/ from the distribution, so a tarball run
# skips cleanly, as t/1166 does. Absence alone does not say tarball,
# though: a Git checkout whose docs/wiki was deleted is damage, not
# distribution, so a .git at the root makes a missing docs/wiki fail
# by name. A checkout that carries docs/wiki is a source checkout
# too: a required input moved or deleted there fails by path, never
# a passing skip with no coverage check at all.

use FindBin qw($Bin);
use File::Find qw(find);
use File::Spec;
use Test::More;

my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

# The inputs the faces below cannot run without, beyond docs/wiki
# itself. docs/wiki present means a source checkout, because
# dist.ini excludes docs/ from the distribution. Its absence may
# skip only where no .git stands at the root: in a Git checkout a
# deleted docs/wiki is the damage this gate exists to catch, and
# skipping there would pass a tree with no coverage check at all.
# A missing input in a source checkout is damage or a move this
# gate must be updated for, so it fails naming the path.
my @required_inputs = qw(share/private-cli/_dashboard-core xlib/Ps1Engine.h);

sub _missing_gate_inputs {
    my ( $root, $inputs ) = @_;
    return grep { !-f File::Spec->catfile( $root, split m{/}, $_ ) } @$inputs;
}

# A .git at the root, directory in a clone and file in a linked
# worktree, is the source-checkout marker a tarball never carries.
sub _is_git_checkout {
    my ($root) = @_;
    return -e File::Spec->catfile( $root, '.git' ) ? 1 : 0;
}

sub _gate_input_verdict {
    my ( $has_wiki, $missing, $is_git ) = @_;
    return $is_git ? 'fail' : 'skip' if !$has_wiki;
    return @$missing ? 'fail' : 'run';
}

{
    my @missing  = _missing_gate_inputs( $repo, \@required_inputs );
    my $has_wiki = -d File::Spec->catdir( $repo, 'docs', 'wiki' ) ? 1 : 0;
    my $is_git   = _is_git_checkout($repo);
    unshift @missing, 'docs/wiki' if !$has_wiki && $is_git;
    my $verdict = _gate_input_verdict( $has_wiki, \@missing, $is_git );
    plan skip_all => 'docs/wiki does not ship in the distribution' if $verdict eq 'skip';
    if ( $verdict eq 'fail' ) {
        fail("source checkout is missing a required gate input: $_") for @missing;
        done_testing();
        exit 0;
    }
    is_deeply(
        [   _gate_input_verdict( 0, ['xlib/Ps1Engine.h'], 0 ),
            _gate_input_verdict( 0, ['docs/wiki'],        1 ),
            _gate_input_verdict( 1, ['xlib/Ps1Engine.h'], 1 ),
            _gate_input_verdict( 1, [],                   1 ),
            _missing_gate_inputs( $repo,
                [ 'xlib/Ps1Engine.h', 'xlib/NoSuchGateInput.h' ] ),
        ],
        [ 'skip', 'fail', 'fail', 'run', 'xlib/NoSuchGateInput.h' ],
        'gate probe: only a tree without docs/wiki and without .git '
          . 'skips, and a Git checkout missing docs/wiki or a required '
          . 'input fails naming it'
    );
    require File::Temp;
    my @trees;
    for my $shape (qw(tarball clone worktree)) {
        my $dir = File::Temp::tempdir( CLEANUP => 1 );
        if ( $shape eq 'clone' ) {
            mkdir File::Spec->catdir( $dir, '.git' ) or die "mkdir .git: $!";
        }
        elsif ( $shape eq 'worktree' ) {
            open my $fh, '>', File::Spec->catfile( $dir, '.git' )
              or die "write .git: $!";
            print {$fh} "gitdir: elsewhere\n";
            close $fh;
        }
        push @trees,
          _gate_input_verdict(
            -d File::Spec->catdir( $dir, 'docs', 'wiki' ) ? 1 : 0,
            [], _is_git_checkout($dir) );
    }
    is_deeply( \@trees, [qw(skip fail fail)],
        'gate probe: a fake tarball without docs/wiki skips cleanly and '
          . 'a fake clone or linked worktree without it fails' );
}

sub _path { return File::Spec->catfile( $repo, split m{/}, $_[0] ) }

# Memoised scanners (Ruth, uncached): the same module was slurped,
# split and comment-stripped once per face that reads it, the core
# and the big modules several times over, at seconds a pass. Each
# text cache is keyed by the whole input, so a hit is the same text,
# a file is read once a run, and Perl hands the caller its own string, so
# a caller editing what it got cannot poison the cache. A probe
# below holds that last point.
my %_slurp_cache;

sub _slurp {
    my ($path) = @_;
    return $_slurp_cache{$path} if exists $_slurp_cache{$path};
    open my $fh, '<:raw', $path or die "read $path: $!";
    my $bytes = do { local $/; <$fh> };
    close $fh;
    $bytes //= '';
    # A UTF-16 source, a PowerShell file saved by a Windows editor
    # above all, decoded as UTF-8 is garbage no scanner sees a unit
    # in (Ruth UTF-16): the byte order mark decides, and a UTF-8
    # mark is no text either.
    require Encode;
    my $text =
        $bytes =~ /\A\xFF\xFE/ ? Encode::decode( 'UTF-16LE', substr $bytes, 2 )
      : $bytes =~ /\A\xFE\xFF/ ? Encode::decode( 'UTF-16BE', substr $bytes, 2 )
      : Encode::decode( 'UTF-8', $bytes =~ s/\A\xEF\xBB\xBF//r );
    return $_slurp_cache{$path} = $text;
}

# File::Find joins descendant names with a forward slash even on
# Windows, where the top directory it was handed carries backslashes,
# so a discovered name can read C:\repo\lib/Developer/Dashboard.pm.
# _path builds native names only, so an unnormalised discovered name
# never matches a _path lookup in %module_parts and that module drops
# out of the inventory. canonpath puts every separator in the native
# form; the spec class is an argument so the Windows shape can be
# probed below on any platform.
sub _canonical_path {
    my ( $path, $spec ) = @_;
    return ( $spec // 'File::Spec' )->canonpath($path);
}

sub _files_under {
    my ( $dir, $pattern ) = @_;
    my @files;
    find(
        {   no_chdir => 1,
            wanted   => sub {
                push @files, _canonical_path($File::Find::name)
                  if -f $_ && $_ =~ $pattern;
            },
        },
        File::Spec->catdir( $repo, split m{/}, $dir ),
    );
    return sort @files;
}

sub _relative {
    my ($path) = @_;
    $path =~ s{\A\Q$repo\E[\\/]}{};
    $path =~ s{\\}{/}g;
    return $path;
}

# One delimited span starting at $index, which stands on the opening
# delimiter: the index just past its close, or the end of the text if
# it does not close there. Paired delimiters nest; a backslash steps
# over the next character. With $code, the span holds Perl code, so a
# quoted or pattern token inside it is stepped over whole and a
# brace in a quoted value, { format => '}', new_setting => 1 },
# neither closes the literal early nor hides the keys after it.
# A comment in the code is stepped over too, its apostrophes and
# braces alike. Without it the span is text, a q{...} body above
# all, where an apostrophe opens nothing and must not be stepped
# over.
sub _span_end {
    my ( $text, $index, $code ) = @_;
    my %paired = ( '{' => '}', '(' => ')', '[' => ']', '<' => '>' );
    my $open   = substr $text, $index, 1;
    my $close  = $paired{$open} // $open;
    my $depth  = 1;
    $index++;
    while ( $index < length $text ) {
        if ($code) {
            my $token = _token_end( $text, $index );
            if ( defined $token ) { $index = $token; next }
            if ( substr( $text, $index, 1 ) eq '#'
                && ( $index == 0 || substr( $text, $index - 1, 1 ) ne '$' ) )
            {
                my $newline = index $text, "\n", $index;
                $index = $newline < 0 ? length $text : $newline;
                next;
            }
        }
        my $char = substr $text, $index, 1;
        $index++;
        if ( $char eq '\\' ) { $index++; next }
        if ( $close ne $open && $char eq $open ) { $depth++; next }
        if ( $char eq $close ) {
            $depth--;
            return $index if $depth <= 0;
        }
    }
    return $index;
}

# The index just past the token starting at $index, or undef where no
# token starts there. The tokens are the ones that can carry a hash,
# a heredoc opener or a brace as plain text: quoted strings, the q
# family, m, s, tr and y with the delimiters this codebase uses, and
# a bare slash pattern where a term can stand (after =~, an opening
# bracket, an operator or a keyword such as split, never after a
# term, where a slash is division).
sub _token_end {
    my ( $line, $index ) = @_;
    # Only the operator ahead and the tail behind are judged, and a
    # configuration literal is scanned in a whole file, so neither
    # side is copied whole at every character. The tail grows only
    # while it is all whitespace, which is the one case where what
    # stands before it still decides the slash below.
    my $rest  = substr $line, $index, 64;
    my $char  = substr $line, $index, 1;
    my $start = $index > 256 ? $index - 256 : 0;
    my $before = substr $line, $start, $index - $start;
    while ( $start > 0 && $before =~ /\A\s*\z/ ) {
        $start  = $start > 256 ? $start - 256 : 0;
        $before = substr $line, $start, $index - $start;
    }
    if ( $char eq q{'} || $char eq q{"} || $char eq q{`} ) {
        return _span_end( $line, $index );
    }
    if (   $before !~ /[\w\$\@%*]\z/
        && $before !~ /(?:->|::)\z/
        && $rest =~ /\A(qq|qw|qr|qx|q|m|s|tr|y)(\s*)([\{\(\[<\/!#|~:;^&*+?@%.])/ )
    {
        # Whitespace may stand before the delimiter in Perl, so
        # q {<<'MISSING'} is one string token, not a bareword and a
        # heredoc opener that swallows the rest of the module.
        # Any punctuation delimiter Perl takes stands here bar the
        # ones a bareword key or a fat comma owns (Ruth q: q:/path:,
        # qw:alpha beta: and s:...:...: were no token at all, so a
        # colon quoted phantom read as code and a colon quoted unit
        # read as nothing). A colon with whitespace after it is a
        # label, q: while, not a string opening.
        my ( $operator, $gap, $delimiter ) = ( $1, $2, $3 );
        return undef
          if $delimiter eq ':'
          && substr( $line, $index + length($operator) + length($gap) + 1, 1 ) =~ /\s|\A\z/;
        my $end = _span_end( $line, $index + length($operator) + length($gap) );
        if ( $operator =~ /\A(?:s|tr|y)\z/ && $end < length $line ) {
            if ( $delimiter =~ /[\{\(\[<]/ ) {
                $end++ while $end < length $line && substr( $line, $end, 1 ) =~ /\s/;
                $end = _span_end( $line, $end ) if $end < length $line;
            }
            else {
                while ( $end < length $line ) {
                    my $inside = substr $line, $end, 1;
                    $end++;
                    last if $inside eq $delimiter;
                    $end++ if $inside eq '\\';
                }
            }
        }
        return $end;
    }
    if ( $char eq '/' ) {
        my $significant = $before;
        $significant =~ s/\s+\z//;
        if (   $significant eq ''
            || $significant =~ /[=~\(\,\[\{;!&|?:+\-*%<>^]\z/
            || $significant =~ /\b(?:return|if|unless|while|until|split|grep|and|or|not|print|say|die|warn)\z/ )
        {
            return _span_end( $line, $index );
        }
    }
    return undef;
}

# Perl code with its comments removed, line by line so a shape this
# scanner misreads can cost one line and never the file. A hash
# outside a token is a comment in Perl, the $# last-index sigil
# aside, so the tokens _token_end names, the ones that can carry a
# hash as plain text, are stepped over whole. Their text stays in
# the output; only the comment goes. Without
# this, "# example; sub phantom { 1 }" enumerated a public sub Perl
# never defines, and a trailing comment did the same. A hash inside
# a token shape not named here truncates its own line, which is the
# stated limit of a scanner that is not a Perl parser.
my %_without_comments_cache;

sub _code_without_comments {
    my ($text) = @_;
    return $_without_comments_cache{$text}
      if exists $_without_comments_cache{$text};
    my $input = $text;
    my @lines;
    for my $line ( split /\n/, $text, -1 ) {
        my ( $out, $index ) = ( '', 0 );
        while ( $index < length $line ) {
            my $char = substr $line, $index, 1;
            last if $char eq '#' && substr( $line, 0, $index ) !~ /\$\z/;
            my $end = _token_end( $line, $index );
            if ( defined $end ) {
                $out .= substr $line, $index, $end - $index;
                $index = $end;
                next;
            }
            $out .= $char;
            $index++;
        }
        push @lines, $out;
    }
    return $_without_comments_cache{$input} = join "\n", @lines;
}

# The heredoc tags one code line opens, each as [ tag, indented ],
# because the squiggly modifier decides what may terminate it. A
# quoted tag may be spaced
# from the arrows; an unquoted tag stands against them in Perl and
# may be any case, <<eof as much as <<PERL. Case alone cannot be
# widened, though: $value<<shift_count is a shift, and reading it
# as a heredoc would swallow every declaration until a line that
# never comes. So an unquoted tag counts only where a term can
# stand, never straight after a term (a variable, a number, a
# closing bracket or quote, a ++ or --). A bareword before the
# arrows is a keyword or a call taking the heredoc, as in
# "return <<eof" and "sprintf <<eof". Comment text is already out
# of the line, so a C<< ... >> in a comment opens nothing, and a
# token is stepped over whole before its inside is ever looked at,
# so q{syntax: <<'MISSING'} opens nothing either: queueing that tag
# would discard the rest of the module for want of a terminator
# that never comes, undocumented subs and all. The arrows are
# judged before the token at the same place, so a quoted tag still
# counts.
sub _heredoc_tags {
    my ($line) = @_;
    my @tags;
    my $index = 0;
    while ( $index < length $line ) {
        if ( substr( $line, $index ) =~ /\A<<(~?)/ ) {
            my $start    = $index;
            my $indented = $1 eq '~' ? 1 : 0;
            $index += $+[0];
            my $rest = substr $line, $index;
            # Quoted tags in any quote Perl takes there, backticks
            # for a command heredoc included, and the backslashed
            # tag, which stands against the arrows. Leaving either
            # unqueued inventoried the generated subs in its body
            # as the host module's own.
            if ( $rest =~ /\A\s*(?:'([A-Za-z_][\w.-]*)'|"([A-Za-z_][\w.-]*)"|`([A-Za-z_][\w.-]*)`)/
                || $rest =~ /\A\\([A-Za-z_]\w*)/ )
            {
                push @tags, [ $1 // $2 // $3, $indented ];
                $index += $+[0];
                next;
            }
            next if $rest !~ /\A([A-Za-z_]\w*)/;
            my $tag = $1;
            $index += length $tag;
            my $before = substr $line, 0, $start;
            $before =~ s/\s+\z//;
            next
              if $before =~ /(?:\$\#?[\w:]+|[\@%][\w:]*|\d|[\)\]\}'"`]|\+\+|--)\z/;
            push @tags, [ $tag, $indented ];
            next;
        }
        my $end = _token_end( $line, $index );
        $index = defined $end ? $end : $index + 1;
    }
    return @tags;
}

# Text no reader sees, and URLs: an HTML comment, a POD comment
# paragraph or block, or a word that stands only inside a link or
# image address documents nothing (Ruth credit leaks).
sub _without_doc_comments {
    my ($text) = @_;
    $text =~ s/<!--.*?-->//gs;
    # A raw format block is not a documentation row (Ruth POD): every
    # =begin in this tree is html holding an image and its alt text,
    # and =begin comment, man or tex and a =for paragraph render in
    # no text a user reads here, so none of them discharges a unit.
    # =comment is not stripped: it is an unknown directive and
    # pod2text renders the paragraph after it, proved 18 Dec 2026.
    # X<...> is an index entry and Z<> a zero-width mark, neither
    # visible, so X<gatefoo()> names no sub.
    $text =~ s/^=begin[ \t]+\w+\b.*?^=end[ \t]+\w+\b[^\n]*//gms;
    $text =~ s/^=for[ \t]+\w+\b.*?(?=\n\s*\n|\z)//gms;
    $text =~ s/[XZ]<[^>\n]*>//g;
    $text =~ s{https?://[^\s<>\]\)"']+}{}g;
    return $text;
}

# Split one Perl source into code and POD. Heredocs are tracked in
# both modes; with skip_heredocs their bodies leave the code too,
# generated-script text not being the module's own declarations. The
# environment face keeps them, because a generated runner really
# does read those variables.
my %_split_pod_cache;

sub _split_pod {
    my ( $text, $skip_heredocs ) = @_;
    my $cache_key = ( $skip_heredocs ? 1 : 0 ) . "\0" . $text;
    return @{ $_split_pod_cache{$cache_key} }
      if exists $_split_pod_cache{$cache_key};
    my ( @code, @pod, @heredoc );
    my ( $in_pod, $ended ) = ( 0, 0 );
    for my $line ( split /\n/, $text ) {
        if ( @heredoc && !$ended ) {
            # The terminator is judged as Perl judges it. An ordinary
            # heredoc ends only on the tag alone, no leading spaces
            # and no trailing whitespace; the squiggly form allows
            # leading indentation and nothing else. A carriage return
            # is the line ending, not trailing whitespace. Stripping
            # both ends, as this replaces, closed a heredoc on a body
            # line and inventoried the generated subs after it.
            my ( $tag, $indented ) = @{ $heredoc[0] };
            my $candidate = $line;
            $candidate =~ s/\r\z//;
            my $terminates =
              $indented ? $candidate =~ /\A[ \t]*\Q$tag\E\z/ : $candidate eq $tag;
            shift @heredoc if $terminates;
            # Keep-body mode emits the body and its terminator, but
            # the heredoc is tracked either way: __END__ or a POD
            # heading inside a body is generated text, and reading it
            # as the host's own ended the file there, hiding every
            # environment read after it. The mode decides only
            # whether the body is emitted.
            push @code, $line if !$skip_heredocs;
            next;
        }
        if ( !$ended && $line =~ /\A__(?:END|DATA)__\s*\z/ ) {
            ( $ended, $in_pod ) = ( 1, 0 );
            next;
        }
        if ($ended) {
            # Only a real POD block after the marker is documentation
            # (Ruth __END__ credit). Every line of the tail went to
            # POD before this, so plain notes, a data section and the
            # text after a =cut - none of it rendered anywhere -
            # discharged a sub, an export or a corpus word exactly as
            # a published heading did.
            $in_pod = $line =~ /\A=cut\b/ ? 0 : 1 if $line =~ /\A=[a-zA-Z]/;
            push @pod, $line if $in_pod;
            next;
        }
        # A line opening =word is POD in Perl itself, not a guess;
        # =cut closes the block and is itself code, so the state is
        # settled before the line is filed, in one step.
        $in_pod = $line =~ /\A=cut\b/ ? 0 : 1 if $line =~ /\A=[a-zA-Z]/;
        push @{ $in_pod ? \@pod : \@code }, $line;
        if ( !$in_pod && $line =~ /<</ ) {
            push @heredoc, _heredoc_tags( _code_without_comments($line) );
        }
    }
    $_split_pod_cache{$cache_key} =
      [ join( "\n", @code ), _without_doc_comments( join( "\n", @pod ) ) ];
    return @{ $_split_pod_cache{$cache_key} };
}

my @modules = _files_under( 'lib', qr/\.pm\z/ );
my %module_parts;
for my $path (@modules) {
    my ( $code, $pod ) = _split_pod( _slurp($path), 1 );
    $module_parts{$path} = { code => $code, pod => $pod };
}
my $bin_text = _slurp( _path('bin/d2') );
my ( $bin_code, $bin_pod ) = _split_pod( $bin_text, 1 );
# The same file with its generated script text kept, for the
# environment face: a generated runner really does read those
# variables, where its POD examples read nothing.
my ($bin_code_with_scripts) = _split_pod( $bin_text, 0 );
# The rendered Help catalogue, text only. Faces 2 and 3 judged the
# whole comment-stripped Help.pm before this, so any string in the
# file could credit a command or an action: a die message, a
# passthrough field the renderer never prints, a %OPTIONS key, or
# the module POD. The catalogue is a definable data structure, so
# only the fields the renderer prints are taken. _render_root_help
# and overview_text print usage, description, a spec options list
# and each action entry's usage and description; _render_action_help
# prints the entry again; options_for prints the %OPTIONS values,
# never its keys. Command and action keys are not taken either: a
# key with no rendered text naming it is exactly the gap to catch.
# Code comments come out first (Nora attack), and tokens are stepped
# over whole, so a field-shaped word inside a description string is
# description text, never a field.
sub _token_text {
    my ($token) = @_;
    return $1 if $token =~ /\A'(.*)'\z/s || $token =~ /\A"(.*)"\z/s;
    return $1 if $token =~ /\Aqq?\s*.(.*).\z/s;
    return undef;
}

sub _quoted_texts_in {
    my ($text) = @_;
    my @texts;
    my $index = 0;
    while ( $index < length $text ) {
        my $end = _token_end( $text, $index );
        if ( defined $end ) {
            my $inside = _token_text( substr $text, $index, $end - $index );
            push @texts, $inside if defined $inside;
            $index = $end;
            next;
        }
        $index++;
    }
    return @texts;
}

# Bracketed spans standing in code, a bracket inside a string token
# never opening one.
sub _bracket_spans {
    my ($text) = @_;
    my @spans;
    my $index = 0;
    while ( $index < length $text ) {
        my $token = _token_end( $text, $index );
        if ( defined $token ) { $index = $token; next }
        if ( substr( $text, $index, 1 ) eq '[' ) {
            my $end = _span_end( $text, $index, 1 );
            push @spans, substr $text, $index, $end - $index;
            $index = $end;
            next;
        }
        $index++;
    }
    return @spans;
}

sub _catalogue_span {
    my ( $code, $name ) = @_;
    return '' if $code !~ /my %\Q$name\E\s*=\s*(?=\()/g;
    my $start = pos($code);
    return substr $code, $start, _span_end( $code, $start, 1 ) - $start;
}

sub _help_catalogue_text {
    my ($code) = @_;
    $code = _code_without_comments($code);
    my @texts;
    my $commands = _catalogue_span( $code, 'COMMANDS' );
    my $index    = 0;
    while ( $index < length $commands ) {
        my $token = _token_end( $commands, $index );
        if ( defined $token ) { $index = $token; next }
        my $rest = substr $commands, $index;
        my $before = $index ? substr( $commands, $index - 1, 1 ) : '';
        if ( $before !~ /[\w\$\@%]/ && $rest =~ /\A(?:usage|description)\s*=>\s*/ ) {
            my $start = $index + $+[0];
            my $end   = _token_end( $commands, $start );
            if ( defined $end ) {
                my $inside = _token_text( substr $commands, $start, $end - $start );
                push @texts, $inside if defined $inside;
                # A concatenated field is one rendered text (self-attack:
                # usage => 'd2 alpha' . ' d2 beta' printed both and only
                # the first token was taken, false-redding the second).
                while ( substr( $commands, $end ) =~ /\A\s*\.\s*/ ) {
                    my $next_start = $end + $+[0];
                    my $next_end   = _token_end( $commands, $next_start );
                    last if !defined $next_end;
                    my $more =
                      _token_text( substr $commands, $next_start, $next_end - $next_start );
                    push @texts, $more if defined $more;
                    $end = $next_end;
                }
                $index = $end;
                next;
            }
            $index = $start;
            next;
        }
        if ( $before !~ /[\w\$\@%]/ && $rest =~ /\A(options|actions)\s*=>\s*/ ) {
            my ( $field, $start ) = ( $1, $index + $+[0] );
            my $end  = _span_end( $commands, $start, 1 );
            my $span = substr $commands, $start, $end - $start;
            # An options list is printed whole. An actions hash is
            # printed by its entry arrays alone, so its keys and any
            # other field standing in it credit nothing.
            push @texts,
              $field eq 'options'
              ? _quoted_texts_in($span)
              : map { _quoted_texts_in($_) } _bracket_spans($span);
            $index = $end;
            next;
        }
        $index++;
    }
    # %OPTIONS values, the bracketed token lists options_for returns;
    # its keys, 'api ls' and friends, stand outside the brackets and
    # credit no action.
    push @texts, _bracket_spans( _catalogue_span( $code, 'OPTIONS' ) );
    return join "\n", @texts;
}

my $help = _help_catalogue_text(
    ( _split_pod( _slurp( _path('lib/Developer/Dashboard/CLI/Help.pm') ), 1 ) )[0] );
my $core = _slurp( _path('share/private-cli/_dashboard-core') );

# The wiki templates the publisher actually publishes, by relative
# path. script/sync-wiki discovers them with readdir on docs/wiki,
# top level only, INVENTORY.md excepted, so a nested page reaches no
# reader: the recursive walk this replaces credited a unit named
# only in docs/wiki/archive or a nested coverage record, text no
# user ever sees (Ruth nested wiki credit). The gate takes the
# publisher's own set, no wider.
sub _is_wiki_template {
    my ($relative) = @_;
    return $relative =~ m{\Adocs/wiki/[^/]+\.md\z}
      && $relative ne 'docs/wiki/INVENTORY.md' ? 1 : 0;
}

# One document at a time, never a union (Ruth, routes union): the
# joined corpus this replaces let an unclosed fence or comment in
# one page pair with a marker in the next, turning the prose
# between files into code context, and a segment scan could not
# tell which page a line stood on. Segments, options and routes
# are judged per document below; $corpus stays only as a word set
# for configuration keys, where no boundary can be crossed.
my @corpus_documents = map { _without_doc_comments($_) } (
  (   map { _slurp($_) }
      grep { _is_wiki_template( _relative($_) ) } _files_under( 'docs/wiki', qr/\.md\z/ ) ),
  ( map { _slurp($_) } _files_under( 'lib', qr/\.pod\z/ ) ),
  ( map { $module_parts{$_}{pod} } @modules ),
  $bin_pod, _slurp( _path('README.md') ) );
my $corpus = join "\n", @corpus_documents;
# Help.pm stands in the corpus by its POD alone, through
# %module_parts above: its whole code carried every catalogue key,
# variable and dispatch word, so a config key or option could pass
# on an identifier in code that no user ever reads. Faces 2 and 3
# judge the rendered catalogue fields alone, extracted above.

# INVENTORY.md is the coverage record, not a wiki page, and an HTML
# comment is text no user reads: neither discharges a unit.
my %corpus_words   = map { $_ => 1 } $corpus =~ /([A-Za-z_][A-Za-z0-9_]*)/g;
# Option spellings are literal. Getopt::Long does not treat
# underscore and dash alike: the specification under_score=s takes
# --under_score and rejects --under-score as unknown (proved
# against Getopt::Long itself, 18 Dec 2026), so documentation
# naming only the rejected spelling must not discharge the option.
# A further spelling counts only where the specification declares
# it as an alias, which face 4 enumerates as its own name. A long
# option may be uppercase, so the corpus alphabet matches the
# specification one.
# The code context of one documentation text, as segments: a fenced
# block line by line, a backticked span, a C<...> or C<< ... >>
# span, a verbatim line (four spaces or a tab, POD and markdown
# alike, a two-space list continuation being prose), and a heading
# or item line. Prose stands in none of them. A route and an option
# are credited from here alone (Ruth): a bare token in prose is
# unfalsifiable, a filesystem path or an aside already in the corpus
# discharging a unit added tomorrow, and the segment shape is what
# lets the option face judge whose command line an option stands in.
# Memoised on the whole text, the corpus being asked once per route.
my %_code_rows_cache;

# Rows of [ segment, line, kind, offset ], the offset where the
# segment stands in its line, parsed line by line so a segment
# keeps the line it stood on: a route needs route context on its
# own line and an option alone is judged against the tool its line
# names, neither of which a bare segment union can say. Fences in
# either mark, backslash continuations joined, a bare table row, a
# Usage line, a bullet led by an option and a bold span are in,
# each a legitimate shape the old scan false-redded (the open-file
# Usage row above all, --line having passed only on a CSS variable
# of the same spelling).
sub _code_rows_in {
    my ($text) = @_;
    return $_code_rows_cache{$text} if exists $_code_rows_cache{$text};
    my ( @rows, $fence, $continued, $style_fence );
    for my $line ( split /\n/, $text ) {
        if ( $line =~ /\A\s*(```|~~~)\s*([A-Za-z]*)/ ) {
            if ( $fence && $fence eq $1 ) { ( $fence, $style_fence ) = ( undef, undef ) }
            elsif ( !$fence ) {
                $fence = $1;
                # A style fence is CSS, not a command line (self-attack:
                # --gate-cssvar at a css fence line start discharged an
                # option, no CSS word or var( standing on its line).
                $style_fence = $2 =~ /\A(?:css|scss|sass|less)\z/i ? 1 : undef;
            }
            $continued = undef;
            next;
        }
        if ($fence) {
            next if $style_fence;
            my $joined = defined $continued ? "$continued $line" : $line;
            if ( $joined =~ s/\\\s*\z// ) { $continued = $joined; next }
            $continued = undef;
            push @rows, [ $joined, $joined, 'fence', 0 ];
            next;
        }
        push @rows, [ $1, $line, 'item', $-[1] ]
          if $line =~ /\A=item\b[ \t]*(.*)\z/;
        push @rows, [ $1, $line, 'heading', $-[1] ]
          if $line =~ /\A=head[1-4]\b[ \t]*(.*)\z/
          || $line =~ /\A#{1,6} (.*)\z/;
        push @rows, [ $1, $line, 'verbatim', $-[1] ]
          if $line =~ /\A(?: {4,}|\t+)(\S.*)\z/;
        push @rows, [ $line, $line, 'table', 0 ] if $line =~ /\A\s*\|.*\|/;
        push @rows, [ $1, $line, 'usage', $-[1] ]
          if $line =~ /\A\s*(?:[-*][ \t]+)?Usage:[ \t]*(.*)\z/;
        push @rows, [ $1, $line, 'bullet', $-[1] ]
          if $line =~ /\A\s*[-*][ \t]+(--?[A-Za-z].*)\z/;
        # The offset is this span's own, never the first text like it
        # on the line: attribution below judges where a token really
        # stands against d2, a foreign tool and a route method.
        for my $span ( qr/`([^`\n]+)`/, qr/\*\*([^*]+)\*\*/,
            qr/C<([^>\n]*)>/ )
        {
            while ( $line =~ /$span/g ) {
                push @rows, [ $1, $line, 'inline', $-[1] ];
            }
        }
    }
    # A C<< span ends at its paragraph at the latest, so an unclosed
    # one cannot swallow the prose after it into code context. Its
    # own text is its context, it standing across lines.
    push @rows, [ $_, $_, 'inline', 0 ]
      for $text =~ /C<<\s*((?:(?!\n[ \t]*\n).)*?)\s*>>/gs;
    return $_code_rows_cache{$text} = \@rows;
}

sub _code_segments_in {
    return [ map { $_->[0] } @{ _code_rows_in( $_[0] ) } ];
}

# Tools whose options stand in this corpus beside d2's own. A word
# list, named as such: an unlisted tool is the header residual. A
# tool name inside an option is no tool, --docker above all.
my $foreign_tool =
  qr/(?<![-\w])(?:cpanm|cpan|pip3?|python3?|npm|yarn|pnpm|brew|apt(?:-get)?|curl|wget|rm|ssh|scp|rsync|tar|perl|prove|make|git|grep|rg|docker|systemctl)\b/;

# An option is named only in code context, and only where the text
# before it in its segment is d2's own command line or options
# alone (Ruth, options in prior text). The corpus-wide token scan
# this replaces discharged --notest on cpanm --notest, -m on python
# -m pip and -f on a shell line, text that stood before the d2
# spelling ever landed and would have held a new one green with no
# documentation at all. A backticked or C<...> spelling, an option
# list line, -c, --create and d2 log -t --tail N all still count; a
# foreign command after a semicolon or an and-list on a d2 line is
# a foreign command again.
# Every shell operator ends d2's command, not the semicolon and
# and-list alone (Ruth re-attack, mutation-proved: d2 log piped to
# grep -f, d2 log or rm --x, a subshell cpanm and d2 wraps cpanm
# --notest all credited before this), and a foreign tool standing
# between d2 and the option makes it that tool's option, d2 docker
# being d2's own command and no foreign tool there. An option alone
# is judged by the anchor its own clause attributes it to, never by
# a d2 standing anywhere on the line (Maya: cpanm accepts --x, d2
# does not, credited --x on the d2 after it), or in CSS text, where
# it is that tool's or a CSS variable: --line passed on C<--line>
# the theme variable before this. A combined short group is at most
# three letters of one case, -vf being how a user writes it; a
# longer or mixed-case run is an attached value and names its first
# letter alone, -oFILE, -ojson, -Ilib and -t50 included, where
# exploding it credited -F, -I, -L and -E out of a placeholder.

# Whether the clause an option token stands in attributes it to a
# foreign tool: the nearest anchor before it in that clause decides,
# and with none before it the first anchor after it in the clause
# does, a table pipe ending the after side so an option row whose
# description names docker stays d2's row. d2 docker and d2 cpan
# are d2's own commands, never a foreign anchor.
sub _foreign_attributed {
    my ( $line, $start, $end ) = @_;
    my $anchors = sub {
        my ($text) = @_;
        my @found;
        while ( $text =~ /(\bd2\b)|$foreign_tool/g ) {
            my ( $own, $at ) = ( $1, $-[0] );
            my $word = substr $text, $at, $+[0] - $at;
            next
              if !$own
              && $word =~ /\A(?:docker|cpan)\z/
              && substr( $text, 0, $at ) =~ /\bd2[ \t]+\z/;
            push @found, $own ? 0 : 1;
        }
        return @found;
    };
    my $before = substr $line, 0, $start;
    $before =~ s/.*[.;](?=\s)//s;
    my @before = $anchors->($before);
    return $before[-1] if @before;
    my $after = substr $line, $end;
    $after =~ s/[|.;].*//s;
    my @after = $anchors->($after);
    return @after ? $after[0] : 0;
}

sub _options_named_in {
    my ($text) = @_;
    my %named;
    for my $row ( @{ _code_rows_in($text) } ) {
        my ( $segment, $line, $kind, $offset ) = @$row;
        while ( $segment =~ /(?<![A-Za-z0-9_-])(--[A-Za-z][A-Za-z0-9_-]*|-[A-Za-z]\d[\w.]*|-[A-Za-z]+|-\?)(?![A-Za-z0-9_-])/g ) {
            my ( $token, $at ) = ( $1, $-[1] );
            my $before = substr $segment, 0, $at;
            my @options =
                $token =~ /\A(?:--|\-\?\z)/ ? ($token)
              : $token =~ /\A-(?:[a-z]{1,3}|[A-Z]{1,3})\z/
              ? map { "-$_" } split //, substr $token, 1
              : ( substr $token, 0, 2 );
            my $operators = $kind eq 'table' ? qr/[^;]/ : qr/[^;|]/;
            my $d2_led = 0;
            if ( $before =~ /\bd2\b((?:(?!&&|\|\||\$\()$operators)*)\z/ ) {
                my $between = $1;
                $between =~ s/\A[ \t]+docker\b//;
                $d2_led = $between !~ $foreign_tool;
            }
            my $alone = $before =~ /\A[\s\[\(\|<]*
                    (?: --?[A-Za-z][A-Za-z0-9_-]* (?:=[^\s,\|\]]*)?
                        (?:[ \t]+(?!--?[A-Za-z])[^\s,\|\]]+)?
                        [\s,\|\/\[\(\]]* )*\z/x
              && $line !~ /\bCSS\b|var\(--/
              && !_foreign_attributed( $line, $offset + $at,
                $offset + $at + length $token );
            $named{$_} = 1
              for grep {1} ( $d2_led || $alone
                || ( $kind eq 'usage' && $segment !~ $foreign_tool ) )
              ? @options : ();
        }
    }
    return \%named;
}
my %corpus_options;
$corpus_options{$_} = 1
  for map { keys %{ _options_named_in($_) } } @corpus_documents;
# Environment credit is code context, not any word (Ruth): HOME in
# prose and a name in an aside discharged a variable before this.
# Every variable held today stands in a segment or a table row,
# checked before this landed.
sub _code_words_in {
    my %words;
    $words{$_} = 1
      for map { $_->[0] =~ /([A-Za-z_][A-Za-z0-9_]*)/g } @{ _code_rows_in( $_[0] ) };
    return \%words;
}
my %corpus_code_words;
$corpus_code_words{$_} = 1
  for map { keys %{ _code_words_in($_) } } @corpus_documents;

sub _floor {
    my ( $face, $count, $floor ) = @_;
    # Ryan: growth passes, shrink fails.
    cmp_ok( $count, '>=', $floor,
        "$face: enumeration finds at least its surface ($count, floor $floor)" );
    diag "$face: floor stale, count $count above floor $floor, raise it"
      if $count > $floor;
    return;
}

sub _judge {
    my ( $face, $units, $missing, $floor ) = @_;
    _floor( $face, $units, $floor );
    is_deeply( $missing, [], "$face: every enumerated unit is documented" )
      or diag "$face undocumented (" . scalar(@$missing) . " of $units):\n  "
      . join( "\n  ", @$missing );
    return;
}

ok( _is_wiki_template('docs/wiki/HTTP-API.md')
      && !_is_wiki_template('docs/wiki/INVENTORY.md')
      && !_is_wiki_template('docs/wiki/archive/Old-Page.md')
      && !_is_wiki_template('docs/wiki/coverage/INVENTORY.md')
      && !_is_wiki_template('docs/coverage/cli.md'),
    'gate probe: wiki credit comes from the top-level templates '
      . 'sync-wiki publishes alone, never a nested, archive, '
      . 'coverage or inventory record' );

# The inventories themselves have floors (self-attack, floors
# decay): a walk that quietly loses modules or published pages
# shrinks every face below it, and the face floors alone would name
# the loss only where a unit went with it.
{
    my $wiki = grep { _is_wiki_template( _relative($_) ) }
      _files_under( 'docs/wiki', qr/\.md\z/ );
    _floor( 'inventory modules', scalar @modules, 91 );
    _floor( 'inventory wiki', $wiki, 18 );
}

# ---- 1. Public subs and module POD shape ---------------------------

# Only the lifecycle name this tree actually declares. The
# thirteen-name convention list this replaces held eleven names no
# module declares, a stale exclusion list of exactly the kind this
# gate fails elsewhere; a new lifecycle sub owes POD or a named
# entry here in the same change, and the stale check below holds it.
# AUTOLOAD stood here and is out (Ruth): every AUTOLOAD in this tree
# is public dispatch a caller reaches by calling what is not
# defined, File, Folder, both Handle packages and the GoRoutine
# DBI proxy, each carrying its own =head2 AUTOLOAD today, so the
# gate holds the heading instead of excusing the face. DESTROY
# stays: destruction is not a caller face.
my %boilerplate = map { $_ => 1 } qw(DESTROY);

sub _sub_documented {
    my ( $name, $pod ) = @_;
    my $n = quotemeta $name;
    return 1 if $pod =~ /^=(?:head[1-4]|item)\b[^\n]*\b$n\b/m;
    # C<...> and an internal link alone (Ruth POD): F<gatefoo> is a
    # filename, I<gatefoo> an italic aside and L<Other/gatefoo>
    # another module's sub, and all three credited before this.
    # B<gatefoo()> still counts by the call shape below, and a
    # nested C<B<gatefoo>> by this line, the name standing before
    # the first closing mark.
    return 1 if $pod =~ /C<[^>\n]*\b$n\b[^>\n]*>/;
    return 1 if $pod =~ m{L</?"?$n\b};
    return 1 if $pod =~ /(?:->|::)$n\b/;
    # No space before the bracket, or an empty pair (self-attack:
    # "the gatefoo (internal helper)" in prose is a parenthetical,
    # not a call, and credited before this).
    return 1 if $pod =~ /\b$n\(/ || $pod =~ /\b$n\s+\(\s*\)/;
    return 1 if $pod =~ /^\s+$n\b/m;
    return 0;
}

# Public named subs in one module's code, each as [ package, name ],
# in declaration order. Layout does not make a named sub private, so
# a declaration is taken wherever a statement can start: at the start
# of a line, indented or not, or after a semicolon or a brace on the
# same line, and the whitespace between the keyword and the name may
# carry newlines and a comment, because Perl allows both and a
# line-by-line scan let "sub" on one line and its name on the next
# past the denominator and the missing list alike. Comment text is
# removed first (see _code_without_comments), so a declaration
# shaped example in a comment defines no unit. A scan that stopped at the
# package statement would let "package Probe; sub new_probe { ... }"
# past the floor and the missing list alike, and the same went for a
# second sub after a closing brace. A fully qualified declaration
# belongs to the package it names, not the one standing. POD and
# heredoc bodies are already out of $code (see _split_pod); a
# declaration-shaped fragment inside some other string would still be
# counted, which fails loudly here rather than passing silently.
# Package block scope is not tracked: after "package Probe { ... }"
# closes, a later declaration with no package statement of its own is
# filed under Probe, so it still owes documentation in this module,
# under the wrong owner rather than not at all.
# Code with every string, q family and pattern token blanked to
# spaces, newlines kept (Ruth string blanking): q{ sub phantom }
# stood after a brace and enumerated a sub Perl never defines, and
# a declaration is never a literal, so this face can blank what the
# literal faces must keep.
my %_without_strings_cache;

sub _without_string_tokens {
    my ($text) = @_;
    return $_without_strings_cache{$text} if exists $_without_strings_cache{$text};
    my $input = $text;
    my ( $out, $index ) = ( '', 0 );
    while ( $index < length $text ) {
        my $char = substr $text, $index, 1;
        my $end  = $char =~ /['"`qmsy\/]|t/ ? _token_end( $text, $index ) : undef;
        if ( defined $end && $end > $index ) {
            my $token = substr $text, $index, $end - $index;
            $token =~ s/[^\n]/ /g;
            $out .= $token;
            $index = $end;
            next;
        }
        $out .= $char;
        $index++;
    }
    return $_without_strings_cache{$input} = $out;
}

# Code with code-shaped string tokens blanked, for the literal
# faces (Ruth, string blanking subs only). A literal face must keep
# the literal that IS the unit, $action eq 'run', a route, a spec, a
# key, so it cannot blank every string the sub face can; what it can
# blank is a string whose inside spells code, q{ $action eq
# 'phantom' }, '$ENV{PHANTOM}', q{ GetOptions('gate=s') }, q{ get
# '/phantom' }, q{ @EXPORT_OK = qw(_phantom) }, each of which
# enumerated a unit Perl never runs, failing for documentation of a
# phantom and, worse, able to hold an exclusion or a floor alive
# after the real code went. A non-interpolating string is blanked
# where its inside carries a variable access, a comparison, a call
# or a table shape; an interpolating one only where it spells a
# comparison, call or table, because $cfg->{key} and $ENV{NAME}
# inside double quotes are real reads, and those fragments are kept
# even where the rest of the token goes. A pattern is judged as an
# interpolating string. A q or qq token that stays is respelled in
# plain quotes and a qw in plain parentheses, so q:/path: and
# qw:alpha beta: reach every scanner in the spelling it already
# reads, and a qw word carrying a dollar is text, not a unit.
# Residual, named: a string spelling a unit with no code shape
# around it was no unit to any scanner here in the first place, and
# a unit assembled by concatenation or eval is the computed limit
# the header already names.
my %_without_code_shaped_cache;

sub _without_code_shaped_strings {
    my ($text) = @_;
    return $_without_code_shaped_cache{$text}
      if exists $_without_code_shaped_cache{$text};
    my $input = $text;
    # The shape list is as wide as the scanners it guards (Ruth,
    # blanking narrower than scanners): a subscript comparison
    # ($ARGV[0] eq, $argv[$i] ne), an anchored dispatch pattern
    # ($scope =~, a manual --name= regex), a parenthesis-free or
    # method GetOptions, a parenthesised or method-list Dancer verb,
    # the Python, C and slice environment reads, an env hash and a
    # product fat-comma key, a configuration slice, an alias pair,
    # and a q string holding nothing but a quoted list each
    # enumerated a phantom in qq or q before this, the plain
    # variable shapes alone standing here. A variable or hash mark
    # hard after a slash, question mark or ampersand is path text,
    # not code: /x/%name=1, /a/@user=1 and /x/$id=1 were blanked
    # whole as hash assignments, so the route stood in no
    # denominator (Ruth, blanking eats routes).
    # A bare word is no call (Ruth, blanking eats environ): the
    # route /environ, an environ=s specification, a $cfg->{environ}
    # key and a $cmd eq 'environ' section each vanished whole where
    # a bare environ stood in this list, and /qw/ and a plain
    # helper_names word went the same way. Only the call and
    # subscript shapes stand here now.
    my $subscript = qr/(?:\s*(?:->\s*)?(?:\{[^{}]*\}|\[[^\]]*\]))*/;
    my $call_shape = qr{
          \b(?:GetOptions\w*|_get_options_from_array)\b\s*(?:\(|['"\\\@]|qq?\b)
        | ->\s*getoptions\w*\s*\(
        | ->\s*(?:config|cfg)\b
        | [\@%]EXPORT(?:_OK|_TAGS)?\b
        | (?:\A|[\s;{}])(?:get|post|put|patch|del|options|query|any)
          \s*(?:\(\s*)?(?:\[[^\]]*\]\s*(?:=>|,)\s*)?(?:['"]|qq?\s*[^\w\s])
        | (?<![\w\/])qw\s*(?:\{[^{}]*\}|\([^()]*\)|\[[^\[\]]*\]|<[^<>]*>|\/[^\/]*\/|![^!]*!|\#[^\#]*\#|\|[^|]*\||~[^~]*~|:[^:]*:)
        | \bsub\s+\w+\s*\{
        | \bhelper_(?:names|aliases)\s*(?:\(|\{|=>)
        | \bsave_global\w*\s*\(
        | (?<![\w\/\?&.-])\$\w+$subscript\s+(?:eq|ne)\s
        | ['"]\s*(?:eq|ne)\s*\$
        | (?<![\w\/\?&.-])\$\w+$subscript\s*[=!]~\s*(?:m|qr)?\s*[\/\{]
        | \bos\.environ\b | \benviron\s*(?:\[|\.(?:get|setdefault|pop)\s*\()
        | \bgetenv\s*\(
        | \b(?:Get|Set)EnvironmentVariable\s*\(
        | [\@%]ENV\b | \benv\s*=>\s*\{
        | (?:DD|DEVELOPER_DASHBOARD)_[A-Z0-9_]+['"]?\s*=>
        | \@(?:\{\s*\$\w+\s*\}|\$\w+|[A-Za-z_]\w*)\s*\{
        | \b[\w-]+\s*=>\s*['"][\w-]+['"]
    }x;
    my $code_shape = qr{
          $call_shape
        | (?<![\w\/\?&.-])\$\w+\s*(?:->|\{|\[|=(?![=>]))
        | (?<![\w\/\?&.-])[%\@][A-Za-z_]\w*\s*=
        | \bexport\s+[A-Za-z_]\w*\s*=
    }x;
    my ( $out, $index ) = ( '', 0 );
    while ( $index < length $text ) {
        my $char = substr $text, $index, 1;
        my $end  = $char =~ /['"`qmsy\/]|t/ ? _token_end( $text, $index ) : undef;
        if ( !defined $end || $end <= $index ) { $out .= $char; $index++; next }
        my $token = substr $text, $index, $end - $index;
        $index = $end;
        # An escaped interpolation reads nothing (Ruth): a
        # backslash dollar cfg or ENV subscript in a double-quoted,
        # qq or pattern token is text Perl prints, not a read, and
        # counting it owed documentation for a phantom. A heredoc
        # body is no token here, so a real read there stays.
        $token =~ s/\\\$(\w+(?:\s*->\s*)?\s*\{)/ $1/g
          if $token =~ /\A(?:"|qq\b|\/|m\b|qr\b)/;
        if ( $token =~ /\Aqw\s*.(.*).\z/s ) {
            my $inside = $1;
            $inside =~ s/(?<![\w\$])\S*\$\S*/ /g;
            $out .= $inside =~ /[()]/ ? $token : "qw($inside)";
            next;
        }
        # A command string really runs, environment and all.
        if ( $token =~ /\A(?:` | qx\b)/x ) { $out .= $token; next }
        my ( $inside, $interpolates, $operator );
        if ( $token =~ /\A(qq|q)\s*.(.*).\z/s ) {
            ( $operator, $inside ) = ( $1, $2 );
            $interpolates = $operator eq 'qq';
        }
        elsif ( $token =~ /\A(['"])(.*)\1\z/s ) {
            ( $operator, $inside ) = ( $1, $2 );
            $interpolates = $operator eq '"';
        }
        else {
            # A pattern: interpolating, and blanked only where it
            # spells a comparison, call or table.
            ( $operator, $inside, $interpolates ) = ( '/', $token, 1 );
        }
        # A q string holding nothing but a quoted list is a list
        # spelled as text, q{ 'phantomcmd' } in helper_names above
        # all; a wider quoted-word rule would blank generated script
        # text a literal face really holds, so that stays a limit.
        my $quoted_list = $operator =~ /\Aqq?\z/
          && $inside =~ /\A\s*(?:'[^']*'|"[^"]*")(?:\s*,\s*(?:'[^']*'|"[^"]*"))*\s*\z/s;
        if ( $quoted_list || $inside =~ ( $interpolates ? $call_shape : $code_shape ) ) {
            my @reads = $interpolates
              ? $inside =~ /(\$\w+(?:\s*->\s*\{[^{}]*\}|\{[^{}]*\})+)/g
              : ();
            $out .= join( ' ', @reads ) . ( "\n" x ( () = $token =~ /\n/g ) ) . ' ';
            next;
        }
        if ( $operator eq 'q' && $inside !~ /['\n]/ ) { $out .= "'$inside'"; next }
        if ( $operator eq 'qq' && $inside !~ /["\n]/ ) { $out .= "\"$inside\""; next }
        $out .= $token;
    }
    $_without_code_shaped_cache{$out} = $out;
    return $_without_code_shaped_cache{$input} = $out;
}

# A real declaration of one name, comments and strings out: the
# DESTROY exclusion was held alive by a comment or a string after
# the last declaration went (Ruth DESTROY stripped).
sub _declares_sub {
    my ( $code, $name ) = @_;
    return _without_string_tokens( _code_without_comments($code) )
      =~ /(?:\A|^|[;{}])\s*(?:our\s+)?sub\s+(?:[A-Za-z_]\w*::)*\Q$name\E\b/m ? 1 : 0;
}

sub _public_subs {
    my ($code) = @_;
    $code = _without_string_tokens( _code_without_comments($code) );
    my ( @subs, %seen );
    my $package = '?';
    while (
        $code =~ /(?:\A|^|[;{}])\s*
                  (?:package\s+([A-Za-z_]\w*(?:::[A-Za-z_]\w*)*)
                    |(?:our\s+|async\s+|[A-Za-z_]\w*:\s*)?sub\s+([A-Za-z_]\w*(?:::[A-Za-z_]\w*)*)
                    |method\s+([A-Za-z_]\w*)\s*(?=[{(:;])
                    |\*([A-Za-z_]\w*)\s*=\s*(?:sub\b|\\&))/gxm
      )
    {
        if ( defined $1 ) { $package = $1; next }
        # A class method, an async sub and a glob installed sub are
        # public faces too (self-attack: GoRoutine installs spawn,
        # process_running, wait_process and import by glob alone, and
        # none stood in the denominator; a lexical my sub stays out,
        # being private, and a qualified glob into another package
        # is that package's face, not this module's).
        my ( $owner, $name ) =
          ( $2 // $3 // $4 ) =~ /\A(?:(.+)::)?([A-Za-z_]\w*)\z/;
        $owner //= $package;
        next if $name =~ /\A_/ || $boilerplate{$name} || $seen{"$owner\0$name"}++;
        push @subs, [ $owner, $name ];
    }
    return @subs;
}

# Probes of the gate itself, so a selector that quietly stops seeing
# a shape fails here instead of passing a smaller surface.
{
    require File::Spec::Win32;
    is( _canonical_path( q{C:\repo\lib/Developer/Dashboard.pm}, 'File::Spec::Win32' ),
        File::Spec::Win32->catfile( q{C:\repo}, qw(lib Developer Dashboard.pm) ),
        'gate probe: a Windows mixed-separator discovered path matches the _path shape' );

    my $fixture = join "\n",
      'package Probe::Outer;',
      'sub plain { return 1 }',
      '    sub indented { return 1 }',
      '  package Probe::Inner;',
      '      sub inner_indented { return 1 }',
      '    sub _private { return 1 }',
      '    sub DESTROY { return 1 }',
      '    sub AUTOLOAD { return 1 }',
      q{my $generated = <<'PERL';},
      '    sub in_heredoc { return 1 }',
      'PERL',
      '=head1 NAME',
      '    sub in_pod { return 1 }',
      '=cut',
      '    sub after_cut { return 1 }',
      'package Probe::SameLine; sub same_line { return 1 } sub after_close { return 1 }',
      'use strict; sub after_statement { return 1 }',
      'sub Probe::Elsewhere::qualified { return 1 }',
      'my $anonymous = sub { return 1 };',
      '# sub in_comment { return 1 }',
      'package Probe::Versioned 1.2; sub versioned { return 1 }',
      '# example; sub phantom_comment { return 1 }',
      'my $trailing = 1; # note; sub phantom_trailing { return 1 }',
      q{my $hash = "# not a comment"; sub after_quoted_hash { return 1 }},
      q{my $single = '#'; sub after_single_hash { return 1 }},
      'my $last = $#items; sub after_last_index { return 1 }',
      q{my $matched = $line =~ /\A[;#]/; sub after_regex_hash { return 1 }},
      'sub',
      '    split_line { return 1 }',
      'sub # the name follows on the next line',
      '    after_comment_name { return 1 }',
      'package',
      '    Probe::SplitPackage;',
      'sub split_package_sub { return 1 }',
      'my $lower = <<eof;',
      '    sub in_lowercase_heredoc { return 1 }',
      'eof',
      'my $squiggly = <<~sql;',
      '      sub in_indented_heredoc { return 1 }',
      '    sql',
      'my $mask = $value<<shift_probe;',
      'sub after_shift { return 1 }',
      'our sub oursub_probe { return 1 }',
      'LABEL596: sub labelled_probe { return 1 }',
      q{my $note = q{syntax: <<'MISSING'};},
      q~my $single_quoted = '<<MISSING_TWO';~,
      q{my $double_quoted = "<<MISSING_THREE";},
      q{my $pattern = qr{<<'MISSING_FOUR'};},
      q{my $real = <<'REAL596';},
      '    sub in_real_heredoc { return 1 }',
      'REAL596',
      'sub after_quoted_opener { return 1 }',
      '';
    my ($code) = _split_pod( $fixture, 1 );
    is_deeply(
        [ map { join '::', @$_ } _public_subs($code) ],
        [   'Probe::Outer::plain',           'Probe::Outer::indented',
            'Probe::Inner::inner_indented',  'Probe::Inner::AUTOLOAD',
            'Probe::Inner::after_cut',
            'Probe::SameLine::same_line',    'Probe::SameLine::after_close',
            'Probe::SameLine::after_statement',
            'Probe::Elsewhere::qualified',   'Probe::Versioned::versioned',
            'Probe::Versioned::after_quoted_hash',
            'Probe::Versioned::after_single_hash',
            'Probe::Versioned::after_last_index',
            'Probe::Versioned::after_regex_hash',
            'Probe::Versioned::split_line',
            'Probe::Versioned::after_comment_name',
            'Probe::SplitPackage::split_package_sub',
            'Probe::SplitPackage::after_shift',
            'Probe::SplitPackage::oursub_probe',
            'Probe::SplitPackage::labelled_probe',
            'Probe::SplitPackage::after_quoted_opener',
        ],
        'gate probe: indented, same-line and line-split declarations are '
          . 'caught, a quoted, regex or last-index hash hides none of them, '
          . 'and POD, heredoc in any case, private, boilerplate, anonymous '
          . 'and comment ones are not units, nor is a shift a heredoc, nor '
          . 'does a heredoc opener inside quoted or pattern text swallow '
          . 'the module after it'
    );
}

{
    my $fixture = join "\n",
      'package Probe::Heredoc;',
      q{my $spaced = q {<<'MISSING'};},
      'sub after_spaced_string { return 1 }',
      q{my $real = <<'REAL596';},
      '    sub in_real_heredoc { return 1 }',
      'REAL596',
      'sub after_real_heredoc { return 1 }',
      q{my $ordinary = <<'TAG596';},
      '  TAG596',
      '    sub after_indented_body_line { return 1 }',
      'TAG596 ',
      '    sub after_trailing_body_line { return 1 }',
      'TAG596',
      'sub after_ordinary { return 1 }',
      q{my $squiggly = <<~'SQL596';},
      '  SQL596 ',
      '    sub after_squiggly_trailing { return 1 }',
      '  SQL596',
      'sub after_squiggly { return 1 }',
      q{my $backslashed = <<\PERL596;},
      '    sub in_backslashed_heredoc { return 1 }',
      'PERL596',
      'sub after_backslashed { return 1 }',
      q{my $backticked = <<`CMD596`;},
      '    sub in_backtick_heredoc { return 1 }',
      'CMD596',
      'sub after_backtick { return 1 }',
      q{my $punctuated = <<'END-SCRIPT596';},
      '    sub in_punctuated_heredoc { return 1 }',
      'END-SCRIPT596',
      'sub after_punctuated { return 1 }',
      '';
    my ($code) = _split_pod( $fixture, 1 );
    is_deeply(
        [ map { $_->[1] } _public_subs($code) ],
        [   qw(after_spaced_string after_real_heredoc after_ordinary
              after_squiggly after_backslashed after_backtick after_punctuated)
        ],
        'gate probe: a spaced q string opens no heredoc and a real one '
          . 'still does, an ordinary heredoc ends only on its exact tag '
          . 'and the squiggly form on leading indentation alone, and '
          . 'backslashed and backtick bodies inventory no generated sub '
          . 'while the next host declaration is still seen'
    );
}

{
    my $fixture = join "\n",
      'package Probe::Tail;',
      'sub tail_plain { return 1 }',
      'sub tail_pod { return 1 }',
      'sub tail_after_cut { return 1 }',
      '__END__',
      'Plain notes: tail_plain() and GATE_TAIL_WORD, rendered nowhere.',
      '',
      '=head1 NAME',
      '',
      '=head2 tail_pod',
      '',
      '=cut',
      '',
      'tail_after_cut() in plain text again.',
      '';
    my ( $code, $pod ) = _split_pod( $fixture, 1 );
    my ($data_pod) = ( _split_pod(
            join( "\n", 'sub data_probe { 1 }', '__DATA__',
                'data_probe() GATE_DATA_WORD', '=head2 data_pod_probe', '' ),
            1 ) )[1];
    ok( !_sub_documented( 'tail_plain', $pod )
          && _sub_documented( 'tail_pod', $pod )
          && !_sub_documented( 'tail_after_cut', $pod )
          && $pod !~ /GATE_TAIL_WORD/
          && $data_pod !~ /GATE_DATA_WORD|data_probe\(\)/
          && $data_pod =~ /data_pod_probe/,
        'gate probe: only a real POD block after __END__ or __DATA__ '
          . 'credits a unit, plain, data and after-cut text never' );
    my $stripped = _code_without_comments('gate_cache_x # note');
    $stripped =~ s/gate_cache_x/poisoned/;
    my ( $again_code, $again_pod ) = _split_pod( $fixture, 1 );
    ok( _code_without_comments('gate_cache_x # note') eq 'gate_cache_x '
          && $again_code eq $code && $again_pod eq $pod
          && _slurp( _path('xlib/Ps1Engine.h') ) eq _slurp( _path('xlib/Ps1Engine.h') ),
        'gate probe: the memoised scanners answer the same text '
          . 'twice, and a caller editing its copy poisons no cache' );
}

{
    my ( @missing, @shape );
    my $units = 0;
    for my $path (@modules) {
        my ( $code, $pod ) = @{ $module_parts{$path} }{qw(code pod)};
        my $relative = _relative($path);
        for my $head (qw(NAME SYNOPSIS DESCRIPTION)) {
            push @shape, "$relative has no =head1 $head" if $pod !~ /^=head1 \Q$head\E\s*$/m;
        }
        for my $sub ( _public_subs($code) ) {
            my ( $package, $name ) = @$sub;
            $units++;
            push @missing, "${package}::$name ($relative)"
              if !_sub_documented( $name, $pod );
        }
    }
    my @stale_boilerplate = grep {
        my $name = $_;
        !grep { _declares_sub( $module_parts{$_}{code}, $name ) } @modules
    } sort keys %boilerplate;
    is_deeply( \@stale_boilerplate, [], 'public subs: no stale boilerplate exclusion' )
      or diag "@stale_boilerplate";
    ok( _without_doc_comments(
            "=for comment gate_probe_word\n\nkept_word\n"
              . "<!-- gate_html_word --> https://example.invalid/gate_url_word\n"
              . "=begin comment\n\ngate_block_word\n\n=end comment\n" )
          !~ /gate_(?:probe|html|url|block)_word/
          && _without_doc_comments("=for comment x\n\nkept_word\n") =~ /kept_word/,
        'gate probe: a POD or HTML comment and a URL credit nothing, '
          . 'and the visible text after them stays' );
    ok( !_sub_documented( 'gatefoo', 'see F<gatefoo> and I<gatefoo> and L<Other::Mod/gatefoo>' )
          && !_sub_documented( 'gatefoo', _without_doc_comments('X<gatefoo()>') )
          && !_sub_documented( 'gatefoo',
            _without_doc_comments("=begin html\n\n<p>gatefoo()</p>\n\n=end html\n") )
          && !_sub_documented( 'gatefoo',
            _without_doc_comments("=begin man\n\ngatefoo()\n\n=end man\n") )
          && !_sub_documented( 'gatefoo',
            _without_doc_comments("=for html <p>gatefoo()</p>\n\n") )
          && _sub_documented( 'gatefoo', 'C<< gatefoo >>' )
          && _sub_documented( 'gatefoo', 'C<B<gatefoo>>' )
          && _sub_documented( 'gatefoo', 'L</gatefoo>' )
          && _sub_documented( 'gatefoo', "=item * gatefoo\n" )
          && _sub_documented( 'gatefoo',
            _without_doc_comments("=comment\n\ngatefoo()\n") ),
        'gate probe: a filename, an italic aside, another module '
          . 'link, an index entry and a raw format block credit no '
          . 'sub, and C<< >>, a nested C, an internal link, an item '
          . 'and the visible paragraph after an unknown =comment do' );
    is_deeply( \@shape, [], 'modules: every module carries NAME, SYNOPSIS and DESCRIPTION' )
      or diag join "\n  ", '', @shape;
    _judge( 'public subs', $units, [ sort @missing ], 681 );
}

# Literals compared with one of the named variables, eq or ne (a
# die unless ne guard names the one action or path it accepts,
# self-attack), either quote
# style and either side of eq: $action eq "run" and 'run' eq $action
# are the same dispatch, and a single-quoted forward-only scan let
# both past (Maya attack, 18 Dec 2026).
sub _eq_literals {
    my ( $text, $variables, $value ) = @_;
    $text = _without_code_shaped_strings($text);
    my $var = join '|', @$variables;
    my %found;
    # A double-quoted literal carrying an unescaped $ or @ word is
    # interpolation, not the text it spells: "/releases@current"
    # with an empty @current is /releases. Single quotes keep the
    # at sign as path text.
    my $take = sub {
        my ( $single, $double ) = @_;
        return if defined $double && $double =~ /(?<!\\)[\$\@][\w{]/;
        $found{ $single // $double } = 1;
    };
    # A defaulted variable is the same dispatch (Maya: (($action
    # // '') eq "new") enumerated nothing, the ordinary undef guard
    # a dispatcher writes, and a $path guard is the same route).
    # Parentheses and a quoted defined-or or or default stand
    # around the variable in either operand order, nothing wider: a
    # computed or accessor expression stays a named residual.
    my $operand =
      qr/\(?\s*\$(?:$var)\b(?:\s*(?:\/\/|\|\|)\s*(?:'[^']*'|"[^"]*"|q\{\}))?\s*\)?/;
    $take->( $1, $2 )
      while $text =~ /$operand\s*\b(?:eq|ne)\b\s*(?:'($value)'|"($value)")/g;
    $take->( $1, $2 )
      while $text =~ /(?:'($value)'|"($value)")\s*\b(?:eq|ne)\b\s*$operand/g;
    $found{$1} = 1
      while $text =~ /$operand\s*\b(?:eq|ne)\b\s*qq?\s*[\{\(\[<~]($value)[\}\)\]>~]/g;
    $found{$1} = 1
      while $text =~ /qq?\s*[\{\(\[<~]($value)[\}\)\]>~]\s*\b(?:eq|ne)\b\s*$operand/g;
    return sort keys %found;
}

# ---- 2. CLI commands and aliases -----------------------------------

my $internal_cli = $module_parts{ _path('lib/Developer/Dashboard/InternalCLI.pm') }{code};

# Helper names from helper_names, qw in any delimiter, spaced from
# it or not, or a quoted list, and aliases from helper_aliases, bare
# or quoted keys and either quote style for the target. Comments out
# first in both: a commented qw(gate_probe) registers no command and
# a commented alias resolves nothing, and leaving them in owed
# documentation for names no user can type.
sub _helper_names_in {
    my ($text) = @_;
    $text = _without_code_shaped_strings( _code_without_comments($text) );
    my ($body) = $text =~ /sub helper_names \{(.*?)\n\}/s;
    $body //= '';
    my @names;
    my $rest = $body;
    # Every list, not the first: qw(alpha), qw(probe_new) returns
    # both names to a caller, so both owe documentation.
    while ( $rest =~ s/\bqw\s*[\(\{\[\<\/!|#~](.*?)[\)\}\]\>\/!|#~]//s ) {
        push @names, split ' ', $1;
    }
    # A conditional platform command after the qw list is still a
    # command; the comparison word itself is not.
    # A plain local is no command (Ruth): my $platform = 'darwin'
    # above the return owed documentation for darwin. A scalar
    # assignment statement goes whole; a qw list was read above
    # wherever it stood, and a command chosen into a scalar and
    # returned by name is a named residual in the header.
    $rest =~ s/(?:\b(?:my|our|local|state)\s+)?\$[A-Za-z_]\w*\s*=(?![=>~])[^;]*;//g;
    $rest =~ s/\b(?:eq|ne)\s*(?:'[^']*'|"[^"]*")//g;
    $rest =~ s/(?:'[^']*'|"[^"]*")\s*\b(?:eq|ne)\b//g;
    # A quoted name may be punctuation, '?' above all: the word
    # alphabet this replaces left a quoted non-word command or alias
    # out of every denominator (Ruth). Whitespace still ends it, so
    # a quoted sentence in the body is no command.
    push @names, $1 // $2 while $rest =~ /'([^\s']+)'|"([^\s"]+)"/g;
    push @names, $1 while $rest =~ /\bqq?\s*[\{\(\[<~]([^\s\}\)\]>~]+)[\}\)\]>~]/g;
    my %seen;
    return grep { !$seen{$_}++ } @names;
}

sub _helper_aliases_in {
    my ($text) = @_;
    $text = _without_code_shaped_strings( _code_without_comments($text) );
    my ($body) = $text =~ /sub helper_aliases \{(.*?)\n\}/s;
    $body //= '';
    my %aliases;
    # A target may be punctuation exactly as a key may (Maya: an
    # alias onto '?' stood in no denominator, the key alphabet
    # having been widened and the target left word-shaped).
    while ( $body =~ /(?:'([^\s']+)'|"([^\s"]+)"|([\w-]+))\s*=>\s*(?:'([^\s']+)'|"([^\s"]+)"|qq?\s*[\{\(\[<~]([^\s\}\)\]>~]+)[\}\)\]>~])/g ) {
        $aliases{ $1 // $2 // $3 } = $4 // $5 // $6;
    }
    # An alias added after the table is the same alias (Maya:
    # $a{new} = 'alpha' in helper_aliases resolved a word no
    # denominator held). A hash or hash-reference write of a quoted
    # word in this body alone counts, bare or quoted key; a numeric
    # or computed write is no alias spelling here.
    while ( $body =~ /\$[A-Za-z_]\w*\s*(?:->\s*)?\{\s*(?:'([^\s']+)'|"([^\s"]+)"|([\w-]+))\s*\}\s*=(?![=>~])\s*(?:'([^\s']+)'|"([^\s"]+)")/g ) {
        $aliases{ $1 // $2 // $3 } = $4 // $5;
    }
    return \%aliases;
}

# One name standing whole in text. A hyphen is part of a command,
# alias or action name, not a boundary: the trailing \b this
# replaces matched before the hyphen, so text naming only
# d2 api-debug-extra discharged d2 api-debug. Underscore and the
# other word characters are part of a name too.
sub _whole_name_in {
    my ( $name, $text ) = @_;
    # A name ending in punctuation, the '?' alias above all, is not
    # named by a longer run of the same mark: d2 ?? is not d2 ?.
    my ($tail) = $name =~ /([^\w\s])\z/;
    my $guard = defined $tail ? '(?!' . quotemeta($tail) . ')' : '';
    return $text =~ /(?<![\w-])\Q$name\E(?![\w-])$guard/ ? 1 : 0;
}

sub _command_documented {
    my ( $command, $text ) = @_;
    return _whole_name_in( "d2 $command", $text );
}

# An alias is documented only in command context: C<skill>, a
# backticked name, or d2 skill. The bare common words skill and
# logs stand in any English page, so a bare-word check was vacuous.
sub _alias_documented {
    my ( $alias, $text ) = @_;
    my $a = quotemeta $alias;
    return ( $text =~ /(?:C<$a>|`$a`)/ || _command_documented( $alias, $text ) ) ? 1 : 0;
}

# An action is documented in command context alone (Maya, action
# prose vacuity: the whole phrase anywhere in the Help catalogue or
# the bin POD discharged it, so a description saying log all errors
# held log all green with no usage row at all, the alias vacuity
# reopened for actions). d2-led in either text, whitespace flattened
# so a POD wrap between d2 and the command still names it; a Help
# field led by the action in usage shape, never by the action and a
# plain prose word; or the action leading a code segment in the POD,
# ticks, C<...>, a fence, verbatim, a Usage row, an item or a table
# cell, a heading being prose with a larger font. A prose-only
# mention stays red by design: collector logs, whose Help description
# says logs is accepted and whose usage row names log alone, is that
# red today, routed for a usage word and never allowlisted here.
sub _action_documented {
    my ( $action, $catalogue, $pod ) = @_;
    for my $text ( $catalogue, $pod ) {
        my $flat = $text;
        $flat =~ s/\s+/ /g;
        return 1 if _whole_name_in( "d2 $action", $flat );
    }
    my $flat_pod = $pod;
    $flat_pod =~ s/\s+/ /g;
    return 1 if $flat_pod =~ /(?:C<|`)\Q$action\E(?![\w-])/;
    for my $line ( split /\n/, $catalogue ) {
        return 1
          if $line =~ /\A\Q$action\E(?![\w-])(?:\z|\s+(?:\[|<|-|\||\())/;
    }
    for my $row ( @{ _code_rows_in($pod) } ) {
        my ( $segment, $line, $kind ) = @$row;
        next if $kind eq 'heading';
        my @parts = $kind eq 'table' ? split( /\|/, $segment ) : ($segment);
        for my $part (@parts) {
            $part =~ s/\A\s+//;
            $part =~ s/\A(?:C<|`|\*\*)//;
            return 1 if $part =~ /\A\Q$action\E(?![\w-])/;
        }
    }
    return 0;
}

{
    my $fixture = join "\n",
      q~sub helper_names {~,
      q{    return qw(alpha beta);},
      q~}~,
      q~sub helper_aliases { return {~,
      q~    plain => 'alpha', "double-key" => "beta", 'single' => 'alpha' };~,
      q~}~,
      '';
    is_deeply( [ _helper_names_in($fixture) ], [qw(alpha beta)],
        'gate probe: commands, the helper qw list parses' );
    is_deeply(
        _helper_aliases_in($fixture),
        { plain => 'alpha', 'double-key' => 'beta', single => 'alpha' },
        'gate probe: commands, bare and quoted alias keys and targets parse'
    );
    is_deeply(
        [ _helper_names_in("sub helper_names {\n return ( 'one', \"two\" );\n}\n") ],
        [qw(one two)],
        'gate probe: commands, a quoted helper list parses'
    );
    is_deeply(
        [ _helper_names_in("sub helper_names {\n return qw(alpha), (\$^O eq 'linux' ? 'platcmd' : ());\n}\n") ],
        [qw(alpha platcmd)],
        'gate probe: commands, a conditional platform helper is enumerated'
    );
    is_deeply(
        [ _helper_names_in("sub helper_names {\n return qw(alpha beta), qw(probe_new), 'tail';\n}\n") ],
        [qw(alpha beta probe_new tail)],
        'gate probe: commands, every qw list helper_names returns is enumerated'
    );
    ok( !_alias_documented( 'skill', 'a skill and some logs in prose' )
          && _alias_documented( 'skill', 'C<skill> remains an alias' )
          && _alias_documented( 'logs', 'run d2 logs today' ),
        'gate probe: an alias needs command context, not a bare common word' );
    my $commented = join "\n",
      'sub helper_names {',
      '    # qw(gate_probe)',
      '    return qw (spaced_probe), qw(alpha);',
      '}',
      'sub helper_aliases { return {',
      q{    # commented => 'alpha',},
      q~    real => 'alpha' };~,
      '}',
      '';
    is_deeply( [ _helper_names_in($commented) ], [qw(spaced_probe alpha)],
        'gate probe: commands, a commented qw registers nothing and a '
          . 'qw spaced from its delimiter is enumerated' );
    is_deeply( [ _helper_names_in("sub helper_names {\n return qw (alpha), qw~gate_probe~;\n}\n") ],
        [qw(alpha gate_probe)], 'gate probe: a qw tilde delimiter is enumerated' );
    ok( _whole_name_in( 'd2 qprobe',
            _help_catalogue_text(q~my %COMMANDS = ( qprobe => { usage => q{d2 qprobe} } );~) ),
        'gate probe: a q-quoted Help usage is rendered text, not discarded' );
    is_deeply( _helper_aliases_in($commented), { real => 'alpha' },
        'gate probe: commands, a commented alias resolves nothing' );
    is_deeply(
        [   _helper_aliases_in(
                "sub helper_aliases { return {\n"
                  . q~    '?' => 'help', "--help" => 'help', real => 'alpha' };~
                  . "\n}\n" ),
            [ _helper_names_in("sub helper_names {\n return ( '?', 'alpha' );\n}\n") ],
        ],
        [ { '?' => 'help', '--help' => 'help', real => 'alpha' }, [ '?', 'alpha' ] ],
        'gate probe: a quoted punctuation alias key and command are '
          . 'enumerated, the question mark included'
    );
    ok( _alias_documented( '?', 'C<?> remains an alias' )
          && _alias_documented( '?', 'run d2 ? today' )
          && !_alias_documented( '?', 'run d2 ?? today' )
          && !_alias_documented( '?', 'what? some logs in prose' ),
        'gate probe: a punctuation alias needs its own command '
          . 'context, and a longer run of the mark names it not' );
    my $catalogue = _help_catalogue_text(
        join "\n",
        q~my %COMMANDS = ( alpha => { usage => 'd2 alpha',~,
        q~    description => 'Alpha. A usage => word in prose is prose.',~,
        q~    passthrough_note => 'd2 phantom',~,
        q~    actions => { run => [ 'd2 alpha run', 'Run it.' ] },~,
        q~    options => [ '--loud  Loud' ] } );~,
        q~my %OPTIONS = ( 'alpha ghost' => [qw(--quiet)] );~,
        q~sub other { die 'd2 outsider' }~,
        q~# my %COMMANDS = ( beta => { usage => 'd2 beta' } );~,
    );
    ok( _command_documented( 'alpha', $catalogue )
          && _whole_name_in( 'alpha run', $catalogue )
          && _whole_name_in( '--loud', $catalogue )
          && _whole_name_in( '--quiet', $catalogue )
          && !_command_documented( 'phantom', $catalogue )
          && !_command_documented( 'outsider', $catalogue )
          && !_command_documented( 'beta', $catalogue )
          && !_whole_name_in( 'alpha ghost', $catalogue ),
        'gate probe: the Help catalogue is its rendered fields alone, '
          . 'so an unrendered field, a %OPTIONS key, a string in a sub '
          . 'and a comment credit no command or action' );
}

ok( !_command_documented( 'api-debug', 'run d2 api-debug-extra today' )
      && _command_documented( 'api-debug', 'run d2 api-debug today' )
      && !_command_documented( 'api', 'run my-d2 api today' )
      && !_alias_documented( 'skill', 'run d2 skill-extra today' )
      && _alias_documented( 'skill', 'run d2 skill today' )
      && !_whole_name_in( 'api debug', 'run d2 api debug-extra today' )
      && _whole_name_in( 'api debug', 'run d2 api debug today' )
      && !_whole_name_in( 'api debug', 'run d2 x-api debug today' ),
    'gate probe: a hyphen is part of a command, alias and action '
      . 'name, so a longer name discharges no shorter one' );

my @helpers = _helper_names_in($internal_cli);
my %aliases = %{ _helper_aliases_in($internal_cli) };

{
    my @missing;
    for my $command ( @helpers, qw(help version) ) {
        push @missing, "d2 $command is not in the Help catalogue"
          if !_command_documented( $command, $help );
        push @missing, "d2 $command is not in the bin/d2 POD"
          if !_command_documented( $command, $bin_pod );
    }
    for my $alias ( sort keys %aliases ) {
        push @missing, "alias $alias is not in command context in the bin/d2 POD"
          if !_alias_documented( $alias, $bin_pod );
    }
    _judge( 'CLI commands and aliases',
        scalar(@helpers) + 2 + scalar( keys %aliases ), \@missing, 47 );
}

# Internal dispatch names, excluded from the action and option faces:
# foreground service entries the switchboard never offers a user.
my %internal_commands = map { $_ => 1 } qw(
  web-foreground system-menu-foreground web-ssl-backend-foreground
  collector-loop-foreground collector-worker-foreground
  collector-supervisor-foreground
);

# The core as code, never raw (Ruth, core raw): POD and heredoc
# bodies out, comments out, code-shaped strings blanked. Read raw,
# a q~ example or a generated heredoc spelling if ( $cmd eq 'fake' )
# opened a section and stole every real line after it into a command
# no user can type, and a comment inside a split condition,
# if ( # $cmd eq 'fake', ended the preamble and hid every preamble
# option after it. A plain comment line never did either, the
# openers standing at a line start; that half was proved false.
sub _core_code_from {
    my ($text) = @_;
    my ($code) = _split_pod( $text, 1 );
    return _without_code_shaped_strings( _code_without_comments($code) );
}

# Split _dashboard-core into its $cmd sections, in order. Either
# quote style and either side of eq opens a section.
# Parentheses still open in a condition, strings and patterns out
# (Ruth, core condition paren text): if ( $x eq '(' ) and a /\(/
# pattern in a preamble counted as an opener never closed, so the
# lines after them, a GetOptions and the next section among them,
# were swallowed into one condition.
sub _paren_open {
    my ($text) = @_;
    my $bare = _without_string_tokens($text);
    return ( () = $bare =~ /\(/g ) > ( () = $bare =~ /\)/g );
}

sub _core_sections_from {
    my ($text) = @_;
    $text = _core_code_from($text);
    my @sections;
    my @current;
    my %by_command;
    my @lines = split /\n/, $text;
    while (@lines) {
        my $line = shift @lines;
        # A condition split across lines is one opener, and a closing
        # brace before elsif opens the next section exactly as a
        # brace on its own line does (self-attack: both shapes left a
        # whole command section in the previous one).
        my $condition = $line;
        while ( $condition =~ /\A\s*\}?\s*(?:elsif|if)\s*\(/
            && _paren_open($condition)
            && @lines )
        {
            my $more = shift @lines;
            $condition .= "\n$more";
            $line      .= "\n$more";
        }
        if ( $condition =~ /\A\s*\}?\s*(?:elsif|if)\s*\(/ ) {
            # Every command the condition names, not the first: the
            # core itself shares one section between log and logs, so
            # a shared section's actions and options owe their names
            # under each command that reaches them.
            my @named;
            push @named, $1 // $2
              while $condition =~ /\$cmd\s+eq\s+(?:'([\w-]+)'|"([\w-]+)")/g;
            push @named, $1 // $2
              while $condition =~ /(?:'([\w-]+)'|"([\w-]+)")\s+eq\s+\$cmd\b/g;
            if (@named) {
                @current = @named;
                for my $command (@current) {
                    push @sections,
                      $by_command{$command} //= { command => $command, lines => [] }
                      if !grep { $_->{command} eq $command } @sections;
                }
            }
        }
        push @{ $by_command{$_}{lines} }, $line for @current;
    }
    $_->{text} = join "\n", @{ $_->{lines} } for @sections;
    return @sections;
}
# The core text before its first $cmd section: a GetOptions helper
# standing there belongs to no section and left the option face
# whole (Ruth bin/d2 and preamble).
sub _core_preamble_from {
    my ($text) = @_;
    $text = _core_code_from($text);
    my @all = split /\n/, $text;
    my @lines;
    while (@all) {
        my $line = shift @all;
        # A line-start if with its condition on the next lines ends
        # the preamble only where that condition names $cmd (Ruth
        # regression: any line-start "if (" alone ended it, so an
        # ordinary preamble guard hid every option after it). The
        # condition is read ahead to its closing parenthesis, as
        # the section splitter reads it, and judged whole.
        my $condition = $line;
        my $look      = 0;
        while ( $condition =~ /\A\s*\}?\s*(?:elsif|if)\s*\(/
            && _paren_open($condition)
            && $look < @all )
        {
            $condition .= "\n" . $all[ $look++ ];
        }
        last
          if $condition =~ /\A\s*\}?\s*(?:elsif|if)\s*\(/
          && ( $condition =~ /\$cmd\s+eq\s+['"][\w-]+['"]/
            || $condition =~ /['"][\w-]+['"]\s+eq\s+\$cmd\b/ );
        push @lines, $line;
    }
    return join "\n", @lines;
}

# The guard a collector exclusion rests on, in one section: the core
# dies on collector as the first argument, comments out, so a
# commented guard holds no exclusion (Ruth core guards asserted).
# Code context, not text (Ruth, guard text-only): code-shaped
# strings are blanked first, so a guard spelled in q{...} holds
# nothing, and a qq or double-quoted guard nothing either, the
# subscript comparison standing in the code-shape list now (Ruth,
# guard text-only qq/if(0): qq{ if ( $ARGV[0] eq ... ) { die } }
# held the exclusion, $ARGV[0] being no plain variable). A dead
# wrapper is removed whole, if (0), unless (1), while (0), an empty
# string or !1, its else kept; a constant false kills a condition
# only as an and operand, so a guard behind || 0 is the real guard
# it always was, where the old scan false-redded it. The die must
# stand at the block's own level, strings out, so warn then die
# counts and a die spelled in a string or under a further condition
# does not; the modifier and unless-ne spellings count alike. Dead
# code wider than a constant, an unreachable caller above all, is
# the hostile read's, named in the header.
sub _collector_guard_in {
    my ($text) = @_;
    $text = _without_code_shaped_strings( _code_without_comments($text) );
    # 00 and 0.0 are the same constant false as 0, and and is the
    # same and as && (Ruth, guard die if 0 and friends: if(00) and a
    # collector condition with and 0 behind it both held an
    # exclusion no run can reach).
    my $false = qr/0+(?:\.0+)?|'0'|"0"|undef|''|""|!\s*[1-9]\d*|not\s+[1-9]\d*
      |0+\s*==\s*[1-9]\d*|[1-9]\d*\s*==\s*0+/x;
    my $true = qr/[1-9]\d*|!\s*0+|not\s+0+/;
    my $is_false = sub {
        my ($condition) = @_;
        return grep { /\A\s*\(?\s*(?:$false)\s*\)?\s*\z/ }
          split /(?:&&|\band\b)/, $condition;
    };
    my $whole = sub {
        my ( $condition, $shape ) = @_;
        return $condition =~ /\A\s*\(?\s*(?:$shape)\s*\)?\s*\z/;
    };
    # The comparison itself, either operand order and not negated
    # (Ruth): 'collector' eq $ARGV[0] is the real guard the old scan
    # false-redded, and a bang or not over the comparison, or the
    # comparison tested == 0, dies on everything except collector.
    my $names_collector = sub {
        my ( $condition, $operator ) = @_;
        return 0
          if $condition !~
          /(\$ARGV\[\s*0\s*\]\s+$operator\s+['"]collector['"]|['"]collector['"]\s+$operator\s+\$ARGV\[\s*0\s*\])/;
        my ( $before, $after ) =
          ( substr( $condition, 0, $-[1] ), substr( $condition, $+[1] ) );
        return 0 if $before =~ /(?:!|\bnot\b)\s*\(?\s*\z/;
        return 0 if $before =~ /\b0+\s*==\s*\(?\s*\z/;
        return 0 if $after =~ /\A\s*\)?\s*(?:==\s*0+\b|!=\s*[1-9])/;
        return 1;
    };
    my $blocks = sub {
        my ( $source, $keywords ) = @_;
        my @found;
        while ( $source =~ /\b($keywords)\s*(?=\()/g ) {
            my ( $keyword, $open, $from ) = ( $1, pos($source), $-[1] );
            my $close = _span_end( $source, $open, 1 );
            my $condition = substr $source, $open + 1, $close - $open - 2;
            my $rest = substr $source, $close;
            next if $rest !~ /\A\s*(?=\{)/;
            my $brace = $close + $+[0];
            push @found,
              [ $keyword, $condition, $brace, _span_end( $source, $brace, 1 ), $from ];
            pos($source) = $close;
        }
        return @found;
    };
    # Dead wrappers out, innermost rounds alike, the else after a
    # constant false standing where it stood. The else after a
    # constant true is the dead half instead (Ruth, if(1) else).
    my $changed = 1;
    while ($changed) {
        $changed = 0;
        for my $block ( $blocks->( $text, 'if|elsif|unless|while|until' ) ) {
            my ( $keyword, $condition, $start, $end, $from ) = @$block;
            my $negating = $keyword =~ /\A(?:unless|until)\z/;
            my $dead =
              $negating
              ? $whole->( $condition, $true )
              : $is_false->($condition) && $condition !~ /\|\|/;
            if ($dead) {
                substr( $text, $from, $end - $from ) = '1';
                $changed = 1;
                last;
            }
            my $certain =
              $keyword =~ /\A(?:if|elsif|unless)\z/
              && $whole->( $condition, $negating ? $false : $true );
            next if !$certain;
            next if substr( $text, $end ) !~ /\A\s*else\s*(?=\{)/;
            my $brace = $end + $+[0];
            substr( $text, $end, _span_end( $text, $brace, 1 ) - $end ) = '';
            $changed = 1;
            last;
        }
    }
    for my $block ( $blocks->( $text, 'if|elsif|unless' ) ) {
        my ( $keyword, $condition, $start, $end ) = @$block;
        my $operator = $keyword eq 'unless' ? 'ne' : 'eq';
        next if !$names_collector->( $condition, $operator );
        next if $is_false->($condition) && $condition !~ /\|\|/;
        my $inside = _without_string_tokens(
            substr $text, $start + 1, $end - $start - 2 );
        my $depth = 0;
        for my $at ( 0 .. length($inside) - 1 ) {
            my $char = substr $inside, $at, 1;
            $depth++ if $char eq '{';
            $depth-- if $char eq '}';
            next
              if $depth
              || ( $at && substr( $inside, $at - 1, 1 ) !~ /[;\s]/ )
              || substr( $inside, $at ) !~ /\Adie\b/;
            # A die behind its own dead modifier dies nowhere (Ruth:
            # die if 0 in the real core block still held the
            # exclusion, die unless 1 the same).
            my ($statement) = substr( $inside, $at ) =~ /\A([^;]*)/s;
            next
              if $statement =~ /\b(if|unless)\b(.+)\z/s
              && ( $1 eq 'if'
                ? $is_false->($2) && $2 !~ /\|\|/
                : $whole->( $2, $true ) );
            return 1;
        }
    }
    while ( $text =~ /\bdie\b[^;{}]*\b(if|unless)\b([^;]*)/g ) {
        my ( $keyword, $condition ) = ( $1, $2 );
        my $operator = $keyword eq 'unless' ? 'ne' : 'eq';
        return 1
          if $names_collector->( $condition, $operator )
          && !( $is_false->($condition) && $condition !~ /\|\|/ );
    }
    return 0;
}

my @core_sections = _core_sections_from($core);

{
    my @probe = _core_sections_from(
        join "\n",
        q{if ( $cmd eq 'alpha' ) { $action eq 'one' }},
        q{elsif ( $cmd eq "beta" ) { $action eq "two" }},
        q{elsif ( 'gamma' eq $cmd ) { 'three' eq $sub }},
    );
    is_deeply( [ map { $_->{command} } @probe ], [qw(alpha beta gamma)],
        'gate probe: actions, core sections open in either quote style or side' );
    is_deeply(
        [ _eq_literals( join( "\n", map { $_->{text} } @probe ), [qw(action sub)], qr/[\w-]+/ ) ],
        [qw(one three two)],
        'gate probe: actions, dispatch literals in either quote style or side'
    );
}

# The internal list filters the action and option faces, so it is an
# exclusion list like every other one here: each name must still be
# a dispatch section, or a removed internal command would leave a
# stale exclusion standing and the list would rot into an allowlist.
{
    my %sections = map { $_->{command} => 1 } @core_sections;
    my @stale = grep { !$sections{$_} } sort keys %internal_commands;
    is_deeply( \@stale, [], 'internal commands: no stale exclusion' ) or diag "@stale";
}

# ---- 3. CLI actions -------------------------------------------------

# Dispatch literals in one action source, comments out first: a
# commented out dispatch line dispatches nothing, and leaving the
# comment in let the skills _exec exclusion pass its stale check
# with the branch itself gone.
sub _actions_in {
    my ( $text, $variables ) = @_;
    return _eq_literals( _code_without_comments($text), $variables, qr/[\w-]+/ );
}

is_deeply(
    [   _actions_in(
            join( "\n",
                q{if ( $action eq 'list' ) { return 1 }},
                q{# if ( $action eq '_exec' ) { return 1 }},
                q{my $x = 1; # elsif ( $sub eq 'trailing' ) { }},
                q{if ( $sub eq 'show' ) { return 1 }},
            ),
            [qw(action sub)]
        )
    ],
    [qw(list show)],
    'gate probe: actions, a commented out dispatch line is no action '
      . 'and keeps no exclusion alive'
);

# Leading-word dispatch, OpenFile's shape: $argv[0] eq 'grep' and
# 'rg' (lines 69 and 106) are user actions no $action scan saw.
# An option spelling in that place is an option, not an action.
sub _argv_actions_in {
    my ($text) = @_;
    $text = _without_code_shaped_strings( _code_without_comments($text) );
    my %found;
    # Spaced, parenthesised behind a defined-or default, and @ARGV
    # are the same leading word (self-attack).
    my $leading =
      qr/\(?\s*\$(?:argv|ARGV)\[\s*0\s*\](?:\s*(?:\/\/|\|\|)\s*(?:''|""|q\{\}))?\s*\)?/;
    $found{ $1 // $2 } = 1
      while $text =~ /$leading\s*(?:eq|ne)\s+(?:'([\w-]+)'|"([\w-]+)")/g;
    $found{ $1 // $2 } = 1
      while $text =~ /(?:'([\w-]+)'|"([\w-]+)")\s+(?:eq|ne)\s*$leading/g;
    return grep { !/\A-/ } sort keys %found;
}

is_deeply(
    [ _argv_actions_in( q{if ($argv[0] eq 'grep') {} if ('rg' eq $argv[0]) {} }
          . q{if ($argv[0] eq '--print') {} # $argv[0] eq 'ghost'} ) ],
    [qw(grep rg)],
    'gate probe: a leading argv word is an action in either operand '
      . 'order, and an option or a comment there is not' );

# The scope words one RuntimeControl sub accepts (Ruth d2 log): the
# core log, restart and stop sections only delegate, so all, web and
# collector stood in no denominator at all. The words are read from
# the sub that parses them, its anchored alternation (the validation
# in _run_log_command, the leading-word test in
# _run_lifecycle_command) and its $scope eq literals, comments out
# first and no other sub read, so a scope added to one parser is
# never filed under the other parser's commands.
sub _runtime_scopes_in {
    my ( $text, $sub ) = @_;
    $text = _without_code_shaped_strings( _code_without_comments($text) );
    my ($body) = $text =~ /sub \Q$sub\E \{(.*?)\n\}/s;
    return () if !defined $body;
    my %scopes = map { $_ => 1 } _eq_literals( $body, ['scope'], qr/[\w-]+/ );
    # Tied to $scope or the leading word it is taken from (Ruth): an
    # anchored $mode alternation in the same sub is no scope.
    while ( $body =~ /(?:\$scope|\$(?:argv|ARGV)\[\s*0\s*\])\s*[=!]~\s*(?:m|qr)?\s*[\/{]\\A(?:\(\?:|\()([\w-]+(?:\|[\w-]+)*)\)\\z[\/}]/g ) {
        $scopes{$_} = 1 for split /\|/, $1;
    }
    return sort keys %scopes;
}

is_deeply(
    [   [   _runtime_scopes_in(
                join( "\n",
                    'sub _run_log_command {',
                    q{    if ( $scope eq 'collector' ) { }},
                    q{    die _log_usage() if $scope !~ /\A(?:all|web|collector)\z/;},
                    q{    # die if $scope !~ /\A(?:ghost)\z/;},
                    '}',
                    'sub _run_lifecycle_command {',
                    q{    $scope = shift @argv if $argv[0] =~ /\A(?:web|collector)\z/;},
                    '}',
                ),
                '_run_log_command'
            )
        ],
        [   _runtime_scopes_in(
                "sub _run_lifecycle_command {\n"
                  . q{    $scope = shift @argv if $argv[0] =~ /\A(?:web|collector)\z/;}
                  . "\n}\n",
                '_run_lifecycle_command'
            )
        ],
    ],
    [ [qw(all collector web)], [qw(collector web)] ],
    'gate probe: a runtime scope alternation and its eq literals are '
      . 'read from their own sub alone, and a commented scope is none' );

{
    my %actions;
    # A floor per parser, at its count when set, not one floor for the
    # face: renaming $action in the api dispatcher dropped the face
    # from 61 to 58 and the old floor of 57 still passed (Ruth). A
    # genuine removal lowers its own parser floor in the same change.
    my %parser_counts;
    for my $section (@core_sections) {
        next if $internal_commands{ $section->{command} };
        for my $action ( _actions_in( $section->{text}, [qw(action sub)] ) ) {
            $actions{"$section->{command} $action"} = 1;
            $parser_counts{core}++;
        }
    }
    my %dispatchers = (
        'lib/Developer/Dashboard/CLI/API.pm'    => 'api',
        'lib/Developer/Dashboard/CLI/Files.pm'  => 'file',
        'lib/Developer/Dashboard/CLI/Paths.pm'  => 'path',
        'lib/Developer/Dashboard/CLI/Skills.pm' => 'skills',
    );
    for my $file ( sort keys %dispatchers ) {
        my @found = _actions_in( $module_parts{ _path($file) }{code}, ['action'] );
        $parser_counts{ $dispatchers{$file} } = scalar @found;
        $actions{"$dispatchers{$file} $_"} = 1 for @found;
    }
    # of and open-file are the two command names the one OpenFile
    # dispatcher serves, so each word owes its name under both.
    my @open_file = _argv_actions_in(
        $module_parts{ _path('lib/Developer/Dashboard/CLI/OpenFile.pm') }{code} );
    $parser_counts{'open-file'} = scalar @open_file;
    for my $command (qw(of open-file)) {
        $actions{"$command $_"} = 1 for @open_file;
    }
    # RuntimeControl scopes: d2 log all, web and collector, and the
    # restart and stop scopes the same file parses. Collector under
    # log really runs in its options-first form and Help says so;
    # collector under restart and stop is excluded below, with the
    # evidence, not silently unenumerated.
    my $runtime_control =
      $module_parts{ _path('lib/Developer/Dashboard/CLI/RuntimeControl.pm') }{code};
    my @log_scopes = _runtime_scopes_in( $runtime_control, '_run_log_command' );
    $parser_counts{log} = scalar @log_scopes;
    # logs as much as log (Ruth, logs scopes unheld): the core shares
    # one section between the two words and both reach this parser,
    # so each scope owes its name under each word a user can type,
    # exactly as of and open-file do above. The alias alone naming
    # no scope was the gap.
    for my $command (qw(log logs)) {
        $actions{"$command $_"} = 1 for @log_scopes;
    }
    my @lifecycle_scopes =
      _runtime_scopes_in( $runtime_control, '_run_lifecycle_command' );
    $parser_counts{lifecycle} = scalar @lifecycle_scopes;
    for my $command (qw(restart stop)) {
        $actions{"$command $_"} = 1 for @lifecycle_scopes;
    }
    my %parser_floors = ( core => 40, api => 3, file => 5, path => 9,
        skills => 7, 'open-file' => 2, log => 3, lifecycle => 2 );
    for my $parser ( sort keys %parser_floors ) {
        _floor( "CLI actions $parser parser", $parser_counts{$parser} // 0, $parser_floors{$parser} );
    }
    # skills _exec is the skill command runner seam, never typed by a
    # user; docker help and -h are the universal help words. Restart
    # and stop collector are unreachable, not undocumented: the core
    # dies on collector as the first argument and the lifecycle
    # parser takes a scope only from the first argument, so no form
    # reaches that branch, where log collector runs options-first
    # and stays a unit. The stale check below holds both exclusions
    # to a scope the parser still names.
    my %excluded = map { $_ => 1 }
      ( 'skills _exec', 'docker help', 'docker -h', 'restart collector',
        'stop collector' );
    my %section_text = map { $_->{command} => $_->{text} } @core_sections;
    ok( _collector_guard_in( $section_text{restart} // '' )
          && _collector_guard_in( $section_text{stop} // '' )
          && !_collector_guard_in( "# if ( \$ARGV[0] eq 'collector' ) { die 1 }" ),
        'CLI actions: the core collector guards the restart and stop '
          . 'exclusions rest on still stand, and a comment is no guard' );
    my @stale = grep { !$actions{$_} } sort keys %excluded;
    is_deeply( \@stale, [], 'CLI actions: no stale exclusion' ) or diag "@stale";
    my @units = grep { !$excluded{$_} } sort keys %actions;
    my @missing = grep { !_action_documented( $_, $help, $bin_pod ) } @units;
    _judge( 'CLI actions', scalar @units, \@missing, 73 );
}

# ---- 4. CLI options -------------------------------------------------

# Every option specification block in one source, parentheses
# balanced with quoted strings stepped over. CLI::Paths does not
# call GetOptionsFromArray at its call sites: it passes its
# specifications to _get_options_from_array, which forwards them,
# so a scan for the direct name alone saw only the forwarding call
# and a Paths-only option would have left the inventory unchanged.
# Both names are taken, and comment text is removed first so a
# call shaped example in a comment specifies nothing.
sub _getopt_blocks {
    my ($text) = @_;
    $text = _without_code_shaped_strings( _code_without_comments($text) );
    my @blocks;
    # Plain GetOptions too, not only the FromArray spelling, and the
    # span is the code span scanner's: a callback holding q{)} or a
    # pattern with a closing parenthesis truncated the hand-rolled
    # quote-only balance this replaces, hiding every specification
    # after the callback (Ruth callback truncation).
    # The parser object and a call with no parentheses are the same
    # specification list (self-attack: $p->getoptions(...) and
    # GetOptions 'x=s' => $x or die stood in no block at all). A
    # parenthesis-free call runs to its semicolon or to the operator
    # or modifier after its list, at its own level alone, tokens
    # stepped over so a semicolon in a default string or a callback
    # ends nothing and the die string after an or is no specification.
    while ( $text =~ /(?:\b(?:GetOptionsFromArray|_get_options_from_array|GetOptions)|->\s*getoptions(?:fromarray)?)\s*/g ) {
        my ( $named, $start ) = ( $-[0], pos($text) );
        # A definition is no call: sub _get_options_from_array and
        # its body, every string in the subs after it at its own
        # level included, specified eight phantom options on the
        # real tree where the depth walk first read past its first
        # semicolon, probed below.
        next if substr( $text, 0, $named ) =~ /\bsub\s+\z/;
        my $end;
        if ( substr( $text, $start, 1 ) eq '(' ) {
            $end = _span_end( $text, $start, 1 );
        }
        else {
            $end = $start;
            my $depth = 0;
            while ( $end < length $text ) {
                my $token = _token_end( $text, $end );
                if ( defined $token ) { $end = $token; next }
                my $char = substr $text, $end, 1;
                if ( !$depth ) {
                    last if $char eq ';';
                    last if substr( $text, $end ) =~ /\A(?:\|\||&&)/;
                    last
                      if $end > $start
                      && substr( $text, $end - 1, 1 ) =~ /\s/
                      && substr( $text, $end ) =~ /\A(?:or|and|if|unless)\b/;
                }
                $depth++ if $char =~ /[\(\{\[]/;
                $depth-- if $depth && $char =~ /[\)\}\]]/;
                $end++;
            }
        }
        push @blocks, substr $text, $start, $end - $start;
        pos($text) = $end;
    }
    return @blocks;
}

# The option names one source specifies, a "!" boolean owing its
# --no- spelling too. A specification is a specification where the
# list ends as well as where a comma, a fat comma or a closing
# parenthesis follows it (Maya: a parenthesis-free final spec,
# GetOptions \%o, "new=s{1,3}" or die, and the same list ending at
# its semicolon, enumerated nothing after the last comma). The block
# above ends before the operator, so list end is the whole widening:
# an or or if lookahead inside the block took callback strings,
# return 'ARRAY' if and friends, for specifications, phantoms on
# the real tree, probed and removed before this landed.
sub _option_names_in {
    my ($source) = @_;
    my %options;
    for my $block ( _getopt_blocks($source) ) {
        $block =~ s/\bqq?\s*[\{\(\[<~\/!#|]([A-Za-z?][\w|!:+=@%_?-]*)[\}\)\]>~\/!#|]/'$1'/g;
        while ( $block =~ /(?:'((?:[A-Za-z][A-Za-z0-9_-]*|\?)(?:\|(?:[A-Za-z][A-Za-z0-9_-]*|\?))*)(!|\+|=[siof][\@\%]?(?:\{\d*,?\d*\})?|:(?:\+|[siof][\@\%]?(?:\{\d*,?\d*\})?|-?\d+))?'|"((?:[A-Za-z][A-Za-z0-9_-]*|\?)(?:\|(?:[A-Za-z][A-Za-z0-9_-]*|\?))*)(!|\+|=[siof][\@\%]?(?:\{\d*,?\d*\})?|:(?:\+|[siof][\@\%]?(?:\{\d*,?\d*\})?|-?\d+))?")(?=\s*(?:=>|,|\))|\s*\z)/g ) {
            my ( $names, $kind ) = ( $1 // $3, $2 // $4 // '' );
            for my $name ( split /\|/, $names ) {
                $options{ length($name) == 1 ? "-$name" : "--$name" } = 1;
                # A short boolean owes --nov exactly as a long one
                # owes --no-wide, proved against Getopt::Long itself.
                $options{ length($name) == 1 ? "--no$name" : "--no-$name" } = 1
                  if $kind eq '!';
            }
        }
    }
    return \%options;
}

# A manual parser compares the spelling it accepts, underscore and
# all, so --gate_probe is enumerated literally in either operand
# order, never read as a hyphenated name or dropped for its shape.
sub _manual_options_in {
    my ( $text, $tables ) = @_;
    # A commented comparison accepts nothing, and an uppercase
    # long option is the spelling the parser accepts, as the
    # corpus alphabet already allows.
    $text = _without_code_shaped_strings( _code_without_comments($text) );
    my %found;
    # ne as much as eq (Ruth ne/Skills): next if $argv[$idx] ne '-b'
    # && $argv[$idx] ne '--branch' in CLI::Skills accepts exactly
    # those two spellings, and an eq-only scan saw neither.
    $found{ $1 // $2 } = 1
      while $text =~ /\b(?:eq|ne)\s+(?:'(--[A-Za-z][A-Za-z0-9_-]*|-[A-Za-z]|-\?)'|"(--[A-Za-z][A-Za-z0-9_-]*|-[A-Za-z]|-\?)")/g;
    $found{ $1 // $2 } = 1
      while $text =~ /(?:'(--[A-Za-z][A-Za-z0-9_-]*|-[A-Za-z]|-\?)'|"(--[A-Za-z][A-Za-z0-9_-]*|-[A-Za-z]|-\?)")\s+(?:eq|ne)\b/g;
    # An anchored regex parser is the same manual face (Ruth Ticket
    # --name=, Paths --output=, Help and DockerCompose
    # alternations): a --name= value form, an alternation of long
    # names and an attached short, never a generic --([A-Za-z]...)
    # capture, which names no spelling.
    while ( $text =~ /[=!]~\s*(?:m|qr)?\s*[\/{](?:\\A|\^)--(?:\(\?:|\()([A-Za-z][A-Za-z0-9_-]*(?:\|[A-Za-z][A-Za-z0-9_-]*)*)\)/g ) {
        $found{"--$_"} = 1 for split /\|/, $1;
    }
    $found{$1} = 1
      while $text =~ /[=!]~\s*(?:m|qr)?\s*[\/{](?:\\A|\^)(--[A-Za-z][A-Za-z0-9_-]*|-[A-Za-z]|-\?)(?:=|\\z|\$|\.|\\b|\(\?:=|\(\?:\\z)/g;
    # An option table, qw(-f --file -p ...) entire, where the caller
    # says tables count: the Help catalogue tables are documentation
    # and are never passed here.
    if ($tables) {
        while ( $text =~ /\bqw\s*[\(\{\[<~]([^\)\}\]>~]*)[\)\}\]>~]/g ) {
            my @words = split ' ', $1;
            # A bare -- or - in the table is the terminator or the
            # stdin word, not a reason to drop the table whole (Ruth
            # qw(--) table: qw(-- --file -f) enumerated nothing, one
            # separator failing the every-word test), and a --name=
            # entry names --name.
            @words = grep { $_ ne '--' && $_ ne '-' } @words;
            @words = map { /\A(--[A-Za-z][A-Za-z0-9_-]*)=/ ? $1 : $_ } @words;
            next if !@words || grep { !/\A(?:--[A-Za-z][A-Za-z0-9_-]*|-[A-Za-z]|-\?)\z/ } @words;
            $found{$_} = 1 for @words;
        }
    }
    return sort keys %found;
}

# The wrapper call site carries the specifications, the forwarding
# call carries none, and a comment example specifies nothing. The
# literal backslash string in the direct call is there on purpose:
# the quote scanner steps over the character a backslash escapes,
# so in '\\' the first backslash steps over the second and the
# closing quote is the close, in either quote style. A scanner
# that missed that close would swallow the specifications after it.
is_deeply(
    [   sort keys %{
            _option_names_in(
                join "\n",
                q{_get_options_from_array( \@argv, 'paths-only=s' => \$paths_only, 'c|create:s' => \$create );},
                q{return Getopt::Long::GetOptionsFromArray(@_);},
                q{# _get_options_from_array( \@argv, 'phantom=s' => \$phantom );},
                q{GetOptionsFromArray( \@argv, 'first=s' => '\\\\', 'after-backslash=s' => \$after, 'dry-run!' => \$dry );},
                q{GetOptionsFromArray( \@argv, 'quoted=s' => "\\\\", 'after-double=s' => \$double );},
                q{GetOptionsFromArray( \@argv, "double-spec=s" => \$ds, "loud!" => \$loud );},
                q{GetOptionsFromArray( \@argv, \%o, 'hash-form=s', 'repeat-form=s{1,3}', 'defaulted:5', 'under_score=s' );},
            )
        }
    ],
    [   qw(--after-backslash --after-double --create --defaulted --double-spec --dry-run
          --first --hash-form --loud --no-dry-run --no-loud --paths-only --quoted
          --repeat-form --under_score -c)
    ],
    'gate probe: wrapper, direct and double-quoted specifications are enumerated, a '
      . 'literal backslash string hides none of them, and a comment '
      . 'example specifies nothing'
);

is_deeply(
    [ _manual_options_in( q{$a eq '--one' || $a eq "--two" || '--three' eq $a || "-x" eq $a} ) ],
    [qw(--one --three --two -x)],
    'gate probe: manual options in either quote style or side of eq'
);

is_deeply(
    [   _manual_options_in(
            q{$a eq '--gate_probe' || "--gate_other" eq $a || $a eq '--gate-probe'} )
    ],
    [qw(--gate-probe --gate_other --gate_probe)],
    'gate probe: a manual underscore option is enumerated literally '
      . 'in both operand orders, distinct from its hyphenated spelling'
);

is_deeply(
    [ _manual_options_in( join "\n", q{$a eq '--Gate_Probe'}, q{# $a eq '--commented_option'} ) ],
    ['--Gate_Probe'],
    'gate probe: an uppercase manual option counts and a commented one does not' );

is_deeply(
    [   sort keys %{
            _option_names_in(
                join "\n",
                q{GetOptions( 'plain-getoptions=s' => \$a, 'octal=o' => \$b, 'counted:+' => \$c, q{q-spec=s} => \$d );},
                q{GetOptionsFromArray( \@argv, 'cb=s' => sub { my $x = q{)}; my $y = $v =~ /)/; }, 'after-callback=s' => \$e );},
            )
        }
    ],
    [qw(--after-callback --cb --counted --octal --plain-getoptions --q-spec)],
    'gate probe: plain GetOptions, an octal and a counted and a q '
      . 'specification are enumerated, and a callback holding a '
      . 'closing parenthesis in a string or a pattern truncates nothing'
);

ok( !_options_named_in('only `--under-score` here')->{'--under_score'}
      && _options_named_in('the `--under_score` spelling')->{'--under_score'}
      && !_options_named_in('only `--under_score` here')->{'--under-score'}
      && _options_named_in('the `--under-score` spelling')->{'--under-score'},
    'gate probe: an underscore and a hyphen are distinct option '
      . 'spellings, as Getopt::Long itself judges them' );

{
    my $foreign = _options_named_in(
        join "\n",
        '```',
        'cpanm --no-wget --notest Developer::Dashboard',
        'python -m pip install --user x',
        'd2 stop; cpanm --gate-after-semicolon x',
        'd2 stop && rm -f gate',
        '```',
        'Prose naming --gate-prose and -t here, and C<serve --gate-bareword>.',
    );
    my $own = _options_named_in(
        join "\n",
        'The `--gate-ticked` spelling and C<-g> and C<--gate-pod>.',
        '```',
        'd2 log -t --tail 50 --gate-d2',
        '    --gate-led N --gate-second',
        '```',
        '=item --gate-item',
        '',
        '    d2 workspace demo [-c] --gate-verbatim',
        'A `-c, --gate-paired` pair.',
    );
    is_deeply(
        [ [ sort keys %$foreign ], [ sort keys %$own ] ],
        [   [],
            [   qw(--gate-d2 --gate-item --gate-led --gate-paired --gate-pod
                  --gate-second --gate-ticked --gate-verbatim --tail -c -g -t)
            ]
        ],
        'gate probe: an option in prior text about another tool, in '
          . 'prose, or after a semicolon or an and-list on a d2 line '
          . 'credits nothing, and a backticked, C<...>, d2-led, '
          . 'option-led, item and verbatim spelling counts'
    );
}

{
    my $leaks = _options_named_in(
        join "\n",
        '```',
        'd2 wraps cpanm --gate-wraps',
        'd2 log | grep -f x',
        'd2 log || rm --gate-or',
        'd2 log $(cpanm --gate-subshell)',
        '```',
        '# d2 and cpanm --gate-heading',
        'cpanm accepts `--gate-attributed` too.',
        'theme through CSS variables such as C<--gate-css>, and',
        '  - Usage: cpanm --gate-usage-foreign',
    );
    my $shapes = _options_named_in(
        join "\n",
        '| --gate-table | does a thing |',
        '| d2 log | --gate-cell |',
        '```',
        'd2 -vf -t50',
        'sudo d2 --gate-sudo',
        'DD_X=1 d2 --gate-envled',
        './bin/d2 --gate-path',
        'd2 log \\',
        '  100 --gate-continued',
        '```',
        '- --gate-bullet: does a thing',
        '**--gate-bold** does a thing',
        '  - Usage: open-file [--gate-usage N] [--gate-eq=5]',
    );
    is_deeply(
        [ [ sort keys %$leaks ], [ sort keys %$shapes ] ],
        [   [],
            [   qw(--gate-bold --gate-bullet --gate-cell --gate-continued
                  --gate-envled --gate-eq --gate-path --gate-sudo --gate-table
                  --gate-usage -f -t -v)
            ]
        ],
        'gate probe: a pipe, an or-list, a subshell, a foreign tool '
          . 'between d2 and its option, a foreign line, a CSS variable '
          . 'and a foreign Usage credit nothing, and a bare table row '
          . 'and cell, combined and attached shorts, sudo, an '
          . 'environment led and path d2, a continuation, a bullet, a '
          . 'bold span and an own Usage row count'
    );
}

# The ps1 engine's options, from its name table and its kind
# function alike: an unsized or const table, an uppercase or
# underscore name, and a boolean named only in opt_name_kind all
# count, and a boolean's --no- spelling is derived from the
# return 3 line, never hardcoded here, so a new boolean owes its
# negation and a removed one leaves no phantom (Ruth ps1 shape).
# C comments out, strings kept (Ruth C comments): a commented table
# entry or strcmp in the header enumerated an option no code takes.
sub _without_c_comments {
    my ($text) = @_;
    my ( $out, $index ) = ( '', 0 );
    while ( $index < length $text ) {
        my $rest = substr $text, $index;
        if ( $rest =~ /\A\/\*/ ) {
            my $end = index $text, '*/', $index + 2;
            $index = $end < 0 ? length $text : $end + 2;
            next;
        }
        if ( $rest =~ /\A\/\// ) {
            my $end = index $text, "\n", $index;
            $index = $end < 0 ? length $text : $end;
            next;
        }
        if ( substr( $text, $index, 1 ) eq '"' ) {
            my $end = _span_end( $text, $index );
            $out .= substr $text, $index, $end - $index;
            $index = $end;
            next;
        }
        $out .= substr $text, $index, 1;
        $index++;
    }
    return $out;
}

sub _ps1_options_in {
    my ($text) = @_;
    $text = _without_c_comments($text);
    my %options;
    if ( $text =~ /\bnames\s*\[(?:\d+)?\]\s*=\s*\{([^}]*)\}/ ) {
        $options{"--$_"} = 1 for $1 =~ /"([A-Za-z][A-Za-z0-9_-]*)"/g;
    }
    my ($kind) = $text =~ /opt_name_kind\s*\([^)]*\)\s*\{(.*?)\n\}/s;
    # One statement at a time, not one line (Ruth ps1 return 3): a
    # boolean whose return 3 stands on the next line or in a braced
    # block owes its negation exactly as a same-line one does.
    # return (3) is the same kind, and a braced block with a call
    # before its return is one block, not two statements (Ruth:
    # { note(); return 3; } lost the negation where the semicolon
    # split stood alone).
    my $names_in = sub {
        my ($text) = @_;
        return ( $text =~ /strn?cmp\(\s*name\s*,\s*"([A-Za-z][A-Za-z0-9_-]*)"/g,
            $text =~ /strn?cmp\(\s*"([A-Za-z][A-Za-z0-9_-]*)"\s*,\s*name\b/g );
    };
    my $boolean = qr/(?:return\s*\(?\s*3|\?\s*\(?\s*3)\b/;
    for my $statement ( split /;/, $kind // '' ) {
        my @names = $names_in->($statement);
        $options{"--$_"} = 1 for @names;
        $options{"--no-$_"} = 1 for $statement =~ /$boolean/ ? @names : ();
    }
    my $source = $kind // '';
    while ( $source =~ /\bif\s*(?=\()/g ) {
        my $open  = pos($source);
        my $close = _span_end( $source, $open, 1 );
        my @names = $names_in->( substr $source, $open, $close - $open );
        my $rest  = substr $source, $close;
        my $body  = '';
        if ( $rest =~ /\A\s*(?=\{)/ ) {
            my $brace = $close + $+[0];
            $body = substr $source, $brace, _span_end( $source, $brace, 1 ) - $brace;
        }
        elsif ( $rest =~ /\A([^;]*);/s ) { $body = $1 }
        $options{"--no-$_"} = 1 for $body =~ /$boolean/ ? @names : ();
        pos($source) = $close;
    }
    return \%options;
}

is_deeply(
    [   sort keys %{
            _ps1_options_in(
                join "\n",
                q{static const char *const names[] = { "jobs", "Gate_Probe", "loud" };},
                'static int opt_name_kind(const char *name) {',
                q{    if (strcmp(name, "loud") == 0 || strcmp(name, "kind-only") == 0) return 3;},
                q{    return 0;},
                '}',
            )
        }
    ],
    [qw(--Gate_Probe --jobs --kind-only --loud --no-kind-only --no-loud)],
    'gate probe: an unsized const ps1 table, an uppercase underscore '
      . 'name and a kind-only boolean are enumerated, negations derived'
);

{
    my %options;
    my @sources = ( map { $module_parts{$_}{code} } @modules );
    push @sources, map { $_->{text} }
      grep { !$internal_commands{ $_->{command} } } @core_sections;
    # bin/d2 and the core preamble too (Ruth): a GetOptions call in
    # either stood in no lib file and no section.
    push @sources, $bin_code, _core_preamble_from($core);
    for my $source (@sources) {
        $options{$_} = 1 for keys %{ _option_names_in($source) };
    }
    # Manual parsers: option literals compared against an argument,
    # either quote style and either side of eq.
    # Every manual parser in the tree (Ruth): Help by eq and regex
    # alone, its catalogue tables being documentation, the rest
    # with their option tables, DockerCompose included, whose
    # intercepted Compose spellings the manual already names.
    $options{$_} = 1
      for _manual_options_in(
        $module_parts{ _path('lib/Developer/Dashboard/CLI/Help.pm') }{code} );
    my @manual = (
        $bin_code,
        map { $module_parts{ _path($_) }{code} } qw(
          lib/Developer/Dashboard/CLI/Ticket.pm
          lib/Developer/Dashboard/CLI/Upgrade.pm
          lib/Developer/Dashboard/CLI/OpenFile.pm
          lib/Developer/Dashboard/CLI/Paths.pm
          lib/Developer/Dashboard/CLI/Skills.pm
          lib/Developer/Dashboard/DockerCompose.pm ),
    );
    for my $source (@manual) {
        $options{$_} = 1 for _manual_options_in( $source, 1 );
    }
    my %ps1_options = %{ _ps1_options_in( _slurp( _path('xlib/Ps1Engine.h') ) ) };
    # A floor, never an exact count (Maya): Ryan's ruling is growth
    # passes and shrink fails on every face, and an is(9) here red
    # the first ps1 option anyone added, documented or not.
    _floor( 'CLI options ps1', scalar keys %ps1_options, 9 );
    $options{$_} = 1 for keys %ps1_options;

    my @units   = sort keys %options;
    my @missing = grep { !$corpus_options{$_} } @units;
    _judge( 'CLI options', scalar @units, \@missing, 90 );
}

# ---- 5. Configuration keys ------------------------------------------

# Every literal hash key in every subscript chain read off a
# configuration carrying variable. The whole chain is walked, not
# the first two levels: a key is a setting however it is spelled,
# so quoted and bare keys count alike at any depth, whitespace
# around an arrow or inside the braces changes nothing, and an array
# step or a computed subscript in the middle does not hide the
# literal keys after it. A scan that took an unquoted parent only
# enumerated $cfg->{web}{new_probe} and missed the equivalent
# $cfg->{'web'}{new_probe} altogether. A subscript holding nested
# braces ends the chain there; the keys before it still count.
# The keys of one hash literal, walked in code rather than matched
# over its text. A token is stepped over whole wherever it stands,
# so key-shaped text inside a value, { note => q!} , gate_phantom
# => 1!, actual_key => 1 }, reports no gate_phantom and still finds
# actual_key after it. A name is a key only where a key can stand,
# at the start or after an opening bracket or a comma, and only
# where a fat comma follows it, so a bareword value is no key and a
# quoted or nested key still counts.
sub _literal_keys_in {
    my ($literal) = @_;
    my %keys;
    my $index    = 0;
    my $previous = '';
    while ( $index < length $literal ) {
        my $char = substr $literal, $index, 1;
        if ( $char =~ /\s/ ) { $index++; next }
        my $key_place = $previous eq '' || $previous =~ /[\{\(\[,]/;
        my $token     = _token_end( $literal, $index );
        if ( defined $token ) {
            my $inside = _token_text( substr $literal, $index, $token - $index );
            $keys{$inside} = 1
              if $key_place
              && defined $inside
              && $inside =~ /\A[A-Za-z_]\w*\z/
              && substr( $literal, $token ) =~ /\A\s*=>/;
            $previous = 'x';
            $index    = $token;
            next;
        }
        if ( substr( $literal, $index ) =~ /\A([A-Za-z_]\w*)/ ) {
            my $name = $1;
            $index += length $name;
            $keys{$name} = 1
              if $key_place && substr( $literal, $index ) =~ /\A\s*=>/;
            $previous = 'x';
            next;
        }
        $previous = $char;
        $index++;
    }
    return keys %keys;
}

# The end of one tied expression: its semicolon, a comma at its own
# level where the caller says a comma ends it, or a bracket closing
# something opened before it. Tokens are stepped over whole and a
# defined-or is an operator, never the start of a pattern.
sub _tied_end {
    my ( $text, $index, $comma_ends ) = @_;
    my $depth = 0;
    while ( $index < length $text ) {
        my $rest = substr $text, $index, 3;
        if ( $rest =~ /\A(?:\/\/=?|\|\|=?|::|=>|->)/ ) { $index += length $&; next }
        my $char = substr $text, $index, 1;
        my $token = $char =~ /['"`qmsy\/t]/ ? _token_end( $text, $index ) : undef;
        if ( defined $token && $token > $index ) { $index = $token; next }
        if ( $char =~ /[({[]/ ) { $depth++; $index++; next }
        if ( $char =~ /[)}\]]/ ) {
            return $index if !$depth;
            $depth--; $index++; next;
        }
        return $index if !$depth && ( $char eq ';' || ( $comma_ends && $char eq ',' ) );
        $index++;
    }
    return $index;
}

# Hash and array literals at the top level of one tied expression
# (Ruth, inner-steal): $cfg = load($x // {}) // { k => 1 } seeded
# the inner empty literal and lost k whole where a first-defined-or
# pattern stood, and a seeded inner literal was taken for the real
# one. Only a literal the expression itself can yield counts: at
# its start, after a comma of its own level, or behind a defined-or,
# or, ternary question or colon, plus or assign of its own level,
# a parenthesised whole branch counting as its own level. A literal
# inside a call, a map or grep block, or a subscript is that call's,
# never the tied variable's, and a chain keeps every branch:
# //=, ||=, // {} // { k } and either ternary branch alike.
sub _tied_literal_starts {
    my ( $text, $index, $end ) = @_;
    my @starts;
    my @stack;    # 1 a real bracket, 0 a transparent parenthesis
    my $previous = '';
    my $level = sub { grep { $_ } @stack };
    while ( $index < $end ) {
        my $char = substr $text, $index, 1;
        if ( $char =~ /\s/ ) { $index++; next }
        my $rest = substr $text, $index, 3;
        if ( $rest =~ /\A(\/\/=?|\|\|=?|::|=>|->)/ ) {
            my $operator = $1;
            $previous = $operator =~ /\A(?:\/\/|\|\|)/ ? '/' : 'x';
            $index += length $operator;
            next;
        }
        if ( ( $char eq '{' || $char eq '[' )
            && !$level->()
            && $previous =~ /\A(?:|[\/,?:+=&(])\z/ )
        {
            push @starts, $index;
            $index = _span_end( $text, $index, 1 );
            $previous = 'x';
            next;
        }
        my $token = $char =~ /['"`qmsy\/t]/ ? _token_end( $text, $index ) : undef;
        if ( defined $token && $token > $index ) {
            $index = $token; $previous = 'x'; next;
        }
        if ( $char eq '(' ) {
            push @stack,
              ( !$level->() && $previous =~ /\A(?:|[\/,?:+=&])\z/ ) ? 0 : 1;
            $previous = '(';
        }
        elsif ( $char =~ /[{[]/ ) { push @stack, 1; $previous = '(' }
        elsif ( $char =~ /[)}\]]/ ) { pop @stack; $previous = 'x' }
        else { $previous = $char =~ /[\w\$\@%]/ ? 'w' : $char }
        $index++;
    }
    return @starts;
}

sub _configuration_keys_in {
    my ($text) = @_;
    # Comments out before every scan below, reads and literals
    # alike: a commented access reads no setting, and leaving it in
    # both owed documentation for a phantom key and kept a stale
    # exclusion alive on comment text alone after the code went.
    $text = _without_code_shaped_strings( _code_without_comments($text) );
    my @variables = qw(cfg config merged global repo web watchdog claude docker
      job entry provider action indicator collector permissions manifest
      settings overlay service addon mode defaults claude_conf docker_cfg
      web_settings rotation);
    my $variable = join '|', @variables;
    my $segment  = qr/\{[^{}]*\}|\[[^\[\]]*\]/;
    my %keys;
    while ( $text =~ /\$(?:$variable)\b\s*->\s*($segment(?:\s*(?:->\s*)?$segment)*)/g ) {
        my $chain = $1;
        while ( $chain =~ /\{([^{}]*)\}/g ) {
            my $inside = $1;
            if ( $inside =~ /\A\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"|([A-Za-z_]\w*))\s*\z/ ) {
                $keys{ $1 // $2 // $3 } = 1;
            }
        }
    }
    # A config object held on $self or in %args, and a plain hash
    # subscript, are the same settings through other spellings.
    while ( $text =~ /\$(?:self|args)\s*->\s*\{(?:config|cfg)\}\s*(?:->\s*)?($segment(?:\s*(?:->\s*)?$segment)*)/g ) {
        my $chain = $1;
        while ( $chain =~ /\{([^{}]*)\}/g ) {
            $keys{ $1 // $2 // $3 } = 1
              if $1 =~ /\A\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"|([A-Za-z_]\w*))\s*\z/;
        }
    }
    while ( $text =~ /\$args\{(?:config|cfg)\}\s*(?:->\s*)?($segment(?:\s*(?:->\s*)?$segment)*)/g ) {
        my $chain = $1;
        while ( $chain =~ /\{([^{}]*)\}/g ) {
            my $in = $1;
            $keys{ $1 // $2 // $3 } = 1
              if $in =~ /\A\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"|([A-Za-z_]\w*))\s*\z/;
        }
    }
    while ( $text =~ /\$(?:self|args)\s*->\s*\{(?:config|cfg)\}\s*->\s*[A-Za-z_]\w*\s*(?:\([^()]*\))?\s*->\s*($segment(?:\s*(?:->\s*)?$segment)*)/g ) {
        my $chain = $1;
        while ( $chain =~ /\{([^{}]*)\}/g ) {
            my $in = $1;
            $keys{ $1 // $2 // $3 } = 1
              if $in =~ /\A\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"|([A-Za-z_]\w*))\s*\z/;
        }
    }
    # A plain hash chain at any depth and a config accessor are the
    # same settings (self-attack: $cfg{web}{plain_deep} and
    # $self->config->{accessor_key} stood in no denominator, the
    # plain scan taking its first key alone).
    for my $chain_text (
        $text =~ /\$(?:$variable)\b\s*(\{[^{}]*\}(?:\s*(?:->\s*)?$segment)*)/g,
        $text =~ /\$self\s*->\s*(?:config|cfg)\s*(?:\([^()]*\))?\s*->\s*($segment(?:\s*(?:->\s*)?$segment)*)/g )
    {
        while ( $chain_text =~ /\{([^{}]*)\}/g ) {
            my $in = $1;
            $keys{ $1 // $2 // $3 } = 1
              if $in =~ /\A\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"|([A-Za-z_]\w*))\s*\z/;
        }
    }
    # A slice of a section, not the whole configuration alone.
    while ( $text =~ /@\{\s*\$(?:$variable)\b(?:\s*(?:->\s*)?$segment)+\s*\}\s*\{([^{}]*)\}/g ) {
        my $inside = $1;
        if ( $inside =~ /\bqw\s*[\(\{\[<]([^\)\}\]>]*)[\)\}\]>]/ ) {
            $keys{$_} = 1 for grep { /\A[A-Za-z_]\w*\z/ } split ' ', $1;
        }
        $keys{ $1 // $2 } = 1 while $inside =~ /'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"/g;
    }

    # A q subscript and a qw slice are the same keys through other
    # spellings (Ruth configuration shape): $cfg->{q{new_key}} and
    # @{$cfg}{qw(one two)} read settings a brace-shaped chain scan
    # and a scalar scan both missed.
    $keys{$1} = 1
      while $text =~ /\$(?:$variable)\b\s*->\s*\{\s*qq?\s*[\{\(\[<]([A-Za-z_]\w*)[\}\)\]>]\s*\}/g;
    while ( $text =~ /@(?:\{\s*\$(?:$variable)\b\s*\}|\$(?:$variable)\b|(?:$variable)\b)\s*\{\s*qw\s*[\(\{\[<]([^\)\}\]>]*)[\)\}\]>]\s*\}/g ) {
        $keys{$_} = 1 for grep { /\A[A-Za-z_]\w*\z/ } split ' ', $1;
    }

    # A q subscript at any depth and a comma slice of quoted keys
    # (Ruth deep-q and comma): $cfg->{web}{q{deep}} and
    # @{$cfg}{'one', 'two'} read the same settings the first-level
    # and qw scans missed.
    $keys{$1} = 1
      while $text =~ /\$(?:$variable)\b(?:\s*(?:->\s*)?$segment)*\s*(?:->\s*)?\{\s*qq?\s*[\{\(\[<~]([A-Za-z_]\w*)[\)\}\]>~]\s*\}/g;
    while ( $text =~ /@(?:\{\s*\$(?:$variable)\b\s*\}|\$(?:$variable)\b|(?:$variable)\b)\s*\{([^{}]*)\}/g ) {
        my $inside = $1;
        $keys{ $1 // $2 } = 1 while $inside =~ /'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"/g;
    }

    # Hash literals and defaults (Maya attack): a key first standing
    # in a defaults table, a whole-section assignment or a
    # save_global_defaults call is a setting before anything reads
    # it back, so reads alone let it land unnamed. Bounded to the
    # configuration variables proper and the two save calls, so an
    # in-memory record built in an entry variable is not a setting.
    my $config_var = 'cfg|config|defaults|settings|web_settings|docker_cfg'
      . '|claude_conf|global|merged|overlay';
    my @literal_starts;
    # Defined-or as much as or-assign (Ruth): $cfg //= { ... } and
    # $cfg->{section} //= { ... } seed the same settings a plain
    # assignment does, and the operator list this replaces saw
    # neither.
    while ( $text =~ /\$(?:$config_var)\b(?:\s*->\s*$segment(?:\s*(?:->\s*)?$segment)*)?\s*(?:\|\|=|\/\/=|=(?![=>~]))\s*\+?\s*(?=\{)/g ) {
        push @literal_starts, pos($text);
    }
    # Every literal a tied expression can yield, at its own level
    # (Ruth, inner-steal assigned, save and field, //= and ||= chains,
    # save, return and field ternaries, a comma and braces in the
    # call before the fallback, a hash value and an array fallback):
    # an assignment to a configuration variable proper in any of its
    # assign spellings, a save call's own arguments, and a
    # configuration variable in call or return position. A fallback
    # assigned to some other variable stays out, as probed, because
    # no tie stands there. A hash value needs no scan of its own: the
    # direct literal is walked whole, its nested keys included.
    while ( $text =~ /\$(?:$config_var)\b(?:\s*->\s*$segment(?:\s*(?:->\s*)?$segment)*)?\s*(?:\|\|=|\/\/=|=(?![=>~]))/g ) {
        my $start = pos($text);
        push @literal_starts,
          _tied_literal_starts( $text, $start, _tied_end( $text, $start, 1 ) );
        pos($text) = $start;
    }
    while ( $text =~ /\bsave_global(?:_defaults)?\s*(?=\()/g ) {
        my $open = pos($text);
        my $close = _span_end( $text, $open, 1 );
        push @literal_starts, _tied_literal_starts( $text, $open + 1, $close - 1 );
        pos($text) = $open + 1;
    }
    while ( $text =~ /(?:\(|,|\breturn\b)\s*\$(?:$variable)\b(?:\s*(?:->\s*)?$segment)*/g ) {
        my $start = pos($text);
        push @literal_starts,
          _tied_literal_starts( $text, $start, _tied_end( $text, $start, 1 ) );
        pos($text) = $start;
    }
    # An inner fallback (Ruth): a key read through a parenthesised
    # fallback, ( $cfg->{web} // {} )->{inner}, a subscript chosen by
    # one, $cfg->{ $k // 'web' }, and a literal chosen by a ternary
    # rather than a defined-or, $cfg = $x ? $y : { ... }, are the
    # same settings the plain chain and the assigned fallback above
    # read, and each stood in no denominator.
    # The literal itself is walked by span, not matched as brace-free
    # text (Ruth, inner // {} / +{}): a plus literal, a seeded one
    # and a nested one each hid the chain after the closing
    # parenthesis, and the seed keys are settings in their own right.
    while ( $text =~ /\(\s*\$(?:$variable)\b(?:\s*(?:->\s*)?$segment)*\s*(?:\/\/=|\|\|=|\/\/|\|\|)\s*\+?\s*(?=\{)/g ) {
        my $start = pos($text);
        push @literal_starts, $start;
        my $after = substr $text, _span_end( $text, $start, 1 );
        next
          if $after !~ /\A\s*\)\s*(?:->\s*)?($segment(?:\s*(?:->\s*)?$segment)*)/;
        my $chain_text = $1;
        while ( $chain_text =~ /\{([^{}]*)\}/g ) {
            my $in = $1;
            $keys{ $1 // $2 // $3 } = 1
              if $in =~ /\A\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"|([A-Za-z_]\w*))\s*\z/;
        }
        pos($text) = $start;
    }
    while ( $text =~ /\$(?:$variable)\b(?:\s*(?:->\s*)?$segment)*\s*(?:->\s*)?\{([^{}]*?(?:\/\/|\|\|)[^{}]*)\}/g ) {
        my $inside = $1;
        $keys{ $1 // $2 } = 1 while $inside =~ /'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"/g;
    }
    # Write-only web settings (Ruth save_global_web_settings): the
    # sub copies $result into $cfg->{web} by computed key, so a
    # setting written there and read nowhere yet, $result->{new_key}
    # from $args{new_key}, stood in no chain, literal or read. Its
    # own result and argument keys count, in its own body alone, and
    # the named arguments of a call to it count where they stand.
    if ( $text =~ /\bsub\s+save_global_web_settings\s*(?=\{)/g ) {
        my $body_start = pos($text);
        my $body = substr $text, $body_start,
          _span_end( $text, $body_start, 1 ) - $body_start;
        $keys{$1} = 1
          while $body =~ /\$result\s*->\s*\{\s*['"]?([A-Za-z_]\w*)['"]?\s*\}/g;
        $keys{$1} = 1 while $body =~ /\$args\{\s*['"]?([A-Za-z_]\w*)['"]?\s*\}/g;
        # Back to the start (Ruth, call before sub): the match above
        # left the position in the sub body, so a caller standing
        # above its own sub, the real source shape, was never read.
        pos($text) = 0;
    }
    while ( $text =~ /\bsave_global_web_settings\s*(?=\()/g ) {
        my $start = pos($text);
        my $call = substr $text, $start, _span_end( $text, $start, 1 ) - $start;
        $keys{$_} = 1 for _literal_keys_in($call);
        pos($text) = $start + length $call;
    }
    while ( $text =~ /%(?:$config_var)\b\s*=\s*(?=\()/g ) {
        push @literal_starts, pos($text);
    }
    for my $start (@literal_starts) {
        # Comments out of the literal before its keys are read, or a
        # comment between two entries would stand between the comma
        # and the next key and hide it.
        my $literal = _code_without_comments(
            substr $text, $start, _span_end( $text, $start, 1 ) - $start );
        $keys{$_} = 1 for _literal_keys_in($literal);
    }
    return sort keys %keys;
}

is_deeply(
    [   _configuration_keys_in(
            join "\n",
            q{my $a = $cfg->{web}{bare_parent};},
            q{my $b = $cfg->{'web'}{quoted_parent};},
            q{my $c = $cfg -> { "web" } -> { spaced }{ deeper_still };},
            q{my $d = $cfg->{servers}[0]{after_array_step};},
            q{my $e = $cfg->{$computed}{after_computed};},
            q{my $f = $cfg2->{not_a_configuration_variable};},
            q{my $g = $claude_conf->{longer_variable_name};},
            q{my $h = $self->{config}{held_on_self};},
            q{my $i = $cfg{direct_hash};},
            q{my $defaults = { web => { default_port => 1, 'quoted_default' => 2 }, "double_default" => 3 };},
            q~my $settings2 = {}; $cfg = { q{gate_q_key} => 1 };~,
            q{$cfg->{section} = { whole_section_key => 1 };},
            q{$self->save_global_defaults( { seeded_key => 1 } );},
            q{my %settings = ( hash_table_key => 1 );},
            q{my $entry = { not_a_setting => 1 };},
            q{my $j = $args{config}{args_held_key};},
            q{my $k = $self->{config}->docker_config->{method_key};},
            q~my $settings = { format_probe => '}', after_quoted_brace => 1,~,
            q~    # a comment that doesn't close } anything~,
            q~    nested_probe => { inner_probe => "}" }, after_nested => 3 };~,
        )
    ],
    [   qw(after_array_step after_computed after_nested after_quoted_brace
          args_held_key bare_parent deeper_still default_port direct_hash
          double_default format_probe gate_q_key hash_table_key held_on_self inner_probe
          longer_variable_name method_key nested_probe quoted_default quoted_parent
          section seeded_key servers spaced web whole_section_key)
    ],
    'gate probe: quoted, bare, spaced, deep, held, direct and hash literal '
      . 'enumerated, a quoted closing brace hides no key after it and '
      . 'nested literals still count, and a lookalike variable is not'
);

{
    my @keys = _configuration_keys_in(
        join "\n",
        q{# $cfg->{commented_key};},
        q{my $x = $cfg->{real_key}; # $cfg->{trailing_key}},
        q{# $cfg = { commented_literal => 1 };},
    );
    my %found = map { $_ => 1 } @keys;
    is_deeply(
        [ \@keys, [ grep { !$found{$_} } qw(commented_key) ] ],
        [ ['real_key'], ['commented_key'] ],
        'gate probe: a commented configuration access counts for '
          . 'nothing, so an exclusion standing on comment text alone '
          . 'is stale'
    );
}

is_deeply(
    [   _configuration_keys_in(
            q~my $cfg = { note => q!} , gate_phantom => 1!, actual_key => 1, 'quoted_key' => 2, nested => { inner_key => 3 }, mode => fast };~
        )
    ],
    [qw(actual_key inner_key mode nested note quoted_key)],
    'gate probe: key-shaped text inside a configuration value is no '
      . 'key, and the real, quoted and nested keys after it still count'
);

is_deeply(
    [   _configuration_keys_in(
            join "\n",
            q{my $a = $cfg->{q{q_key}}; my $b = $cfg->{qq(qq_key)};},
            q{my @c = @{$cfg}{qw(slice_one slice_two)};},
            q{my @d = @$settings{qw(slice_three)}; my @e = @cfg{qw(slice_four)};},
        )
    ],
    [qw(q_key qq_key slice_four slice_one slice_three slice_two)],
    'gate probe: a q or qq configuration subscript and qw slices '
      . 'in each spelling are enumerated'
);

is_deeply(
    [   _configuration_keys_in(
            join "\n",
            q{$cfg //= { defined_or_key => 1 };},
            q{$cfg->{section} //= { section_defined_or => 1 };},
            q{$settings ||= { or_assign_key => 1 };},
            q{my $other = $cfg // { not_assigned_key => 1 };},
        )
    ],
    [qw(defined_or_key or_assign_key section section_defined_or)],
    'gate probe: a defined-or configuration literal, whole or by '
      . 'section, is enumerated as a plain assignment is, and a '
      . 'defined-or fallback assigned elsewhere is not'
);

# One verdict per key name, however many files read it: the
# denominator counts keys, so the missing list must count keys too,
# with every reading file named on the one entry. A per-file entry
# would report more undocumented keys than there are.
sub _config_key_verdict {
    my ( $keys, $excluded, $words ) = @_;
    my %files;
    for my $unit ( sort keys %$keys ) {
        next if $excluded->{$unit};
        my ( $file, $key ) = split /\0/, $unit;
        $files{$key}{$file} = 1;
    }
    my @missing = map { "$_ (read in " . join( ', ', sort keys %{ $files{$_} } ) . ')' }
      grep { !$words->{$_} } sort keys %files;
    return ( scalar keys %files, \@missing );
}

is_deeply(
    [ _config_key_verdict(
        {   "a.pm\0shared" => 1, "b.pm\0shared" => 1,
            "a.pm\0named"  => 1, "a.pm\0state"  => 1,
        },
        { "a.pm\0state" => 1 },
        { named => 1 },
    ) ],
    [ 2, ['shared (read in a.pm, b.pm)'] ],
    'gate probe: a configuration key read in two files is one unit and one missing entry'
);

{
    my %keys;
    my @sources = ( map { [ _relative($_), $module_parts{$_}{code} ] } @modules );
    push @sources, [ 'share/private-cli/_dashboard-core', $core ];
    for my $source (@sources) {
        my ( $file, $text ) = @$source;
        $keys{"$file\0$_"} = 1 for _configuration_keys_in($text);
    }
    # Computed, state and in-memory fields sharing a configuration
    # variable, per file and key so a public key of the same name
    # elsewhere still owes documentation:
    #   WebSocket $cfg is the in-memory server state, not a file.
    #   IndicatorStore collector_name and managed_by_collector are
    #     fields the collector sync writes into indicator state.
    #   Config config_write_location is an annotation PathRegistry
    #     adds to a resolved entry. SkillManager has_indicator is
    #     counted for a listing. PathRegistry masked marks a shadowed
    #     layer entry in memory. TempSteward starttime is its own
    #     registry record. Collector _pinned_paths is a private
    #     in-memory pin deleted before the entry is used, and the
    #     PathRegistry config_write_location is the same annotation
    #     as in Config, seen now through the plain hash spelling.
    my %excluded = map { $_ => 1 } (
        ( map { "lib/Developer/Dashboard/WebSocket.pm\0$_" }
              qw(chan_registry chan_setup ctx_run listener_fd wg wide_open) ),
        "lib/Developer/Dashboard/IndicatorStore.pm\0collector_name",
        "lib/Developer/Dashboard/IndicatorStore.pm\0managed_by_collector",
        "lib/Developer/Dashboard/Config.pm\0config_write_location",
        "lib/Developer/Dashboard/SkillManager.pm\0has_indicator",
        "lib/Developer/Dashboard/PathRegistry.pm\0masked",
        "lib/Developer/Dashboard/Platform/TempSteward.pm\0starttime",
        "lib/Developer/Dashboard/Collector.pm\0_pinned_paths",
        "lib/Developer/Dashboard/PathRegistry.pm\0config_write_location",
    );
    my @stale = grep { !$keys{$_} } sort keys %excluded;
    is_deeply( \@stale, [], 'configuration keys: no stale exclusion' )
      or diag join "\n  ", '', map { s/\0/ /r } @stale;
    my ( $units, $missing ) = _config_key_verdict( \%keys, \%excluded, \%corpus_words );
    _judge( 'configuration keys', $units, $missing, 118 );
}

# ---- 6. Environment variables ---------------------------------------

# Environment names in one source: $ENV in bare, either quoted or
# q/qq form, @ENV slices in qw or quoted form (delete @ENV{qw(...)}
# really does name variables this product depends on), PowerShell
# $env:, shell DD_/DEVELOPER_DASHBOARD_ reads, and a getenv or
# GetEnvironmentVariable literal.
# A quote-aware shell walk (Ruth, the single-quote span regression
# and statement truncation). The pattern this replaces blanked from
# the closing quote of 'x' to the opening quote of 'y', so
# echo 'x' ${GATE:-} 'y' and printf '%s\n' "${GATE:-}" 'done',
# ordinary installer style, were silent whole, a hash in quotes
# killed the hash forms after it, and a statement cut at the first
# semicolon or newline lost every name past a command substitution,
# a quoted semicolon or a backslash continuation. Quotes, command
# substitutions and braced expansions are stepped over as the
# spans they are, in every scan below that needs a boundary.
sub _shell_sq_end {
    my ( $text, $index ) = @_;
    my $end = index $text, q{'}, $index + 1;
    return $end < 0 ? length $text : $end + 1;
}

sub _shell_backtick_end {
    my ( $text, $index ) = @_;
    $index++;
    while ( $index < length $text ) {
        my $char = substr $text, $index, 1;
        $index += $char eq '\\' ? 2 : 1;
        return $index if $char eq '`';
    }
    return $index;
}

sub _shell_dq_end {
    my ( $text, $index ) = @_;
    $index++;
    while ( $index < length $text ) {
        my $char = substr $text, $index, 1;
        return $index + 1 if $char eq '"';
        if ( $char eq '\\' ) { $index += 2; next }
        if ( $char eq '`' )  { $index = _shell_backtick_end( $text, $index ); next }
        if ( substr( $text, $index, 2 ) eq '$(' ) {
            $index = _shell_bracket_end( $text, $index + 1, 1 );
            next;
        }
        if ( substr( $text, $index, 2 ) eq '${' ) {
            $index = _shell_bracket_end( $text, $index + 1, 0 );
            next;
        }
        $index++;
    }
    return $index;
}

# The end of a parenthesised or braced shell span, quotes, escapes,
# nested substitutions and, in a parenthesis, comments stepped over
# whole. A hash in a braced expansion is its operator, never a
# comment, which is why the caller says whether comments stand.
sub _shell_bracket_end {
    my ( $text, $index, $comments ) = @_;
    my %paired = ( '(' => ')', '{' => '}', '[' => ']' );
    my $open   = substr $text, $index, 1;
    my $close  = $paired{$open} // ')';
    my $depth  = 1;
    $index++;
    while ( $index < length $text ) {
        my $char = substr $text, $index, 1;
        if ( $char eq '\\' ) { $index += 2; next }
        if ( $char eq q{'} ) { $index = _shell_sq_end( $text, $index ); next }
        if ( $char eq '"' )  { $index = _shell_dq_end( $text, $index ); next }
        if ( $char eq '`' )  { $index = _shell_backtick_end( $text, $index ); next }
        if (   $comments
            && $char eq '#'
            && ( $index == 0 || substr( $text, $index - 1, 1 ) =~ /[\s;&|()]/ ) )
        {
            my $newline = index $text, "\n", $index;
            $index = $newline < 0 ? length $text : $newline;
            next;
        }
        my $pair = substr $text, $index, 2;
        if ( $pair eq '$(' && $open ne '(' ) {
            $index = _shell_bracket_end( $text, $index + 1, 1 );
            next;
        }
        if ( $pair eq '${' && $open ne '{' ) {
            $index = _shell_bracket_end( $text, $index + 1, 0 );
            next;
        }
        $index++;
        if ( $char eq $open ) { $depth++; next }
        if ( $char eq $close ) {
            $depth--;
            return $index if $depth <= 0;
        }
    }
    return $index;
}

# Single-quoted shell text blanked span by span, and no span but
# its own: a braced or unbraced expansion in single quotes is text
# the shell prints, $DD_ included, where the same expansion beside
# the quotes is a read. A single-quoted program is code, not text:
# perl -e, a shell or python -c and an env -S string are unwrapped
# so their own reads stand, a comment naming the same program
# staying a comment, the walk skipping comments whole. Command
# substitutions are walked as code wherever they stand, inside
# double quotes included, so a quoted span in one blanks nothing
# beside it either.
sub _shell_blank_single_quotes {
    my ($text) = @_;
    my ( $out, $index ) = ( '', 0 );
    while ( $index < length $text ) {
        my $char = substr $text, $index, 1;
        my $pair = substr $text, $index, 2;
        if ( $char eq '\\' ) { $out .= substr $text, $index, 2; $index += 2; next }
        if (   $char eq '#'
            && ( $index == 0 || substr( $text, $index - 1, 1 ) =~ /[\s;&|()]/ ) )
        {
            my $newline = index $text, "\n", $index;
            my $end = $newline < 0 ? length $text : $newline;
            $out .= substr $text, $index, $end - $index;
            $index = $end;
            next;
        }
        if ( $pair eq '$(' || $char eq '`' ) {
            my $end = $char eq '`'
              ? _shell_backtick_end( $text, $index )
              : _shell_bracket_end( $text, $index + 1, 1 );
            my $head = $char eq '`' ? 1 : 2;
            $out .= substr $text, $index, $head;
            $out .= _shell_blank_single_quotes(
                substr $text, $index + $head, $end - $index - $head - 1 )
              if $end - $index - $head - 1 > 0;
            $out .= substr $text, $end - 1, 1 if $end > $index + $head;
            $index = $end;
            next;
        }
        if ( $char eq '"' ) {
            my $end = _shell_dq_end( $text, $index );
            my $span = substr $text, $index, $end - $index;
            # A command substitution in double quotes is code again.
            my ( $kept, $at ) = ( '', 0 );
            while ( $at < length $span ) {
                if ( substr( $span, $at, 2 ) eq '$(' ) {
                    my $close = _shell_bracket_end( $span, $at + 1, 1 );
                    $kept .= '$('
                      . _shell_blank_single_quotes(
                        substr $span, $at + 2, $close - $at - 3 )
                      . ')';
                    $at = $close;
                    next;
                }
                my $step = substr( $span, $at, 1 ) eq '\\' ? 2 : 1;
                $kept .= substr $span, $at, $step;
                $at += $step;
            }
            $out .= $kept;
            $index = $end;
            next;
        }
        if ( $pair eq '${' ) {
            my $end = _shell_bracket_end( $text, $index + 1, 0 );
            $out .= substr $text, $index, $end - $index;
            $index = $end;
            next;
        }
        if ( $char eq q{'} ) {
            my $end  = _shell_sq_end( $text, $index );
            my $span = substr $text, $index, $end - $index;
            my $before = substr $text, $index > 512 ? $index - 512 : 0,
              $index > 512 ? 512 : $index;
            $before =~ s/.*[;\n]//s;
            if (   $before =~ /(?:perl|PERL)\w*[\"}]?[^;]*\s-[A-Za-z]*e[A-Za-z]*\s*\z/
                || $before =~ /\b(?:sh|bash|zsh|python3?)\b[^;]*\s-[A-Za-z]*c[A-Za-z]*\s*\z/
                || $before =~ /\benv\b[^;]*(?:\s-[A-Za-z]*S|\s--split-string=?)\s*\z/ )
            {
                $span =~ s/\A'//;
                $span =~ s/'\z//;
                $out .= " $span ";
            }
            else {
                # The quotes stay, the inside goes: an empty string
                # is a token a flag can take, readarray -d '' above
                # all, and a later token walk keeps its parity.
                my $closed = $span =~ /'\z/ && length $span > 1;
                $span =~ s/[^\n]/ /g;
                substr( $span, 0, 1 ) = q{'};
                substr( $span, -1, 1 ) = q{'} if $closed;
                $out .= $span;
            }
            $index = $end;
            next;
        }
        $out .= $char;
        $index++;
    }
    return $out;
}

# One shell statement from a position, quote-aware: it ends at an
# unquoted semicolon or newline at its own level, and at nothing
# inside quotes, a command substitution or a braced expansion. A
# backslash continuation joins the next line, as the shell joins it.
sub _shell_statement_rest {
    my ( $text, $index ) = @_;
    my $out = '';
    while ( $index < length $text ) {
        my $char = substr $text, $index, 1;
        my $pair = substr $text, $index, 2;
        last if $char eq ';' || $char eq "\n";
        if ( $pair eq "\\\n" ) { $out .= ' '; $index += 2; next }
        if ( $char eq '\\' ) { $out .= substr $text, $index, 2; $index += 2; next }
        my $end;
        $end = _shell_sq_end( $text, $index )       if $char eq q{'};
        $end = _shell_dq_end( $text, $index )       if $char eq '"';
        $end = _shell_backtick_end( $text, $index ) if $char eq '`';
        $end = _shell_bracket_end( $text, $index + 1, 1 ) if $pair eq '$(';
        $end = _shell_bracket_end( $text, $index + 1, 0 ) if $pair eq '${';
        $end = _shell_bracket_end( $text, $index, 1 )
          if !defined $end && $char eq '(';
        if ( defined $end ) {
            my $span = substr $text, $index, $end - $index;
            $span =~ s/\\\n/ /g;
            $out .= $span;
            $index = $end;
            next;
        }
        $out .= $char;
        $index++;
    }
    return $out;
}

# Braced shell reads on one raw line, quote-aware (Ruth, a hash in
# quotes): the comment stripper ends a line at a hash expansion's
# own operator, so these reads are taken first, and the walk that
# takes them must know a hash in quotes is no comment, a single
# quoted expansion is no read, and a comment after a separator is
# a comment still. A command substitution is walked as code, a
# plain name after a hash form on the same line stands with it, in
# any case in a shell source and uppercase elsewhere, as the later
# scans judge it, and a product name there is a product name.
sub _shell_braced_reads {
    my ( $line, $shell, $reads, $product ) = @_;
    my ( $index, $in_dq, $depth ) = ( 0, 0, 0 );
    while ( $index < length $line ) {
        my $char = substr $line, $index, 1;
        my $pair = substr $line, $index, 2;
        if ( $char eq '\\' ) { $index += 2; next }
        if ( $char eq q{'} && !$in_dq ) { $index = _shell_sq_end( $line, $index ); next }
        if ( $pair eq '$(' || $char eq '`' ) {
            my $end = $char eq '`'
              ? _shell_backtick_end( $line, $index )
              : _shell_bracket_end( $line, $index + 1, 1 );
            my $head = $char eq '`' ? 1 : 2;
            _shell_braced_reads(
                substr( $line, $index + $head, $end - $index - $head - 1 ),
                $shell, $reads, $product )
              if $end - $index - $head - 1 > 0;
            $index = $end;
            next;
        }
        if ( $char eq '"' ) { $in_dq = !$in_dq; $index++; next }
        if ( $pair eq '${' ) {
            my $rest = substr $line, $index;
            $reads->{$1} = 1
              if $rest =~ /\A\$\{(?:#)?([A-Za-z_][A-Za-z0-9_]*)(?:\[[^\]]*\]|:[^:\s]|[-+?=#%\/^,@])/;
            $reads->{$1} = 1 if $rest =~ /\A\$\{#([A-Za-z_][A-Za-z0-9_]*)\}/;
            $reads->{$1} = 1 if $rest =~ /\A\$\{([A-Z_][A-Z0-9_]*)\}/;
            $reads->{$1} = 1
              if $shell && $rest =~ /\A\$\{([A-Za-z_][A-Za-z0-9_]*)\}/;
            $depth++;
            $index += 2;
            next;
        }
        if ( $char eq '$'
            && substr( $line, $index ) =~ /\A\$\{?(DD_[A-Za-z0-9_]+|DEVELOPER_DASHBOARD_[A-Za-z0-9_]+)/ )
        {
            $product->{$1} = 1;
        }
        $depth-- if $depth && $char eq '}';
        last
          if !$in_dq
          && !$depth
          && $char eq '#'
          && ( $index == 0 || substr( $line, $index - 1, 1 ) =~ /[\s;&|()]/ );
        $index++;
    }
    return;
}

# Command substitutions and quoted programs inside one span, each
# walked in a scope of its own, a copy of what stood assigned where
# it stands: a local set in a substitution assigns nothing outside
# it, and a self-default inside one reads the inherited value
# unless the substitution itself set it first.
sub _shell_recurse_substitutions {
    my ( $text, $seen, $found ) = @_;
    my $index = 0;
    while ( $index < length $text ) {
        my $char = substr $text, $index, 1;
        if ( $char eq '\\' ) { $index += 2; next }
        if ( substr( $text, $index, 2 ) eq '$(' || $char eq '`' ) {
            my $end = $char eq '`'
              ? _shell_backtick_end( $text, $index )
              : _shell_bracket_end( $text, $index + 1, 1 );
            my $head = $char eq '`' ? 1 : 2;
            _shell_self_defaults_in(
                substr( $text, $index + $head, $end - $index - $head - 1 ),
                { %$seen }, $found )
              if $end - $index - $head - 1 > 0;
            $index = $end;
            next;
        }
        if ( $char eq q{'} ) {
            my $end = _shell_sq_end( $text, $index );
            my $inside = substr $text, $index + 1, $end - $index - 2;
            _shell_self_defaults_in( $inside, { %$seen }, $found )
              if $inside =~ /=\S*\$\{/;
            $index = $end;
            next;
        }
        $index++;
    }
    return;
}

# A shell self-default, judged on real assignments alone (Ruth,
# seen-tracking polluted). Every name=value in the text stood in
# the seen set before this, so echo "Usage: GATE=1", a printf or
# grep argument, a case pattern and a local in a command
# substitution each hid the inherited read below them, and a
# ${GATE:?} requirement was no unit at all. An assignment is real
# only at a command position: at a statement start, after a
# separator, a keyword, a case arm or a brace, beside another
# assignment, or behind export, local, declare and their kin. A
# command prefix persists nowhere, so it is judged and not
# remembered, a subshell or substitution keeps its own scope, and
# a for or select name and an arithmetic assignment are assigned
# as plainly as a plain one.
sub _shell_self_defaults_in {
    my ( $text, $seen, $found ) = @_;
    my ( $index, $command, $case, $case_subject ) = ( 0, 1, 0, 0 );
    my $judge = sub {
        my ( $name, $rhs ) = @_;
        $found->{$name} = 1
          if !$seen->{$name} && $rhs =~ /\$\{\Q$name\E(?::[-=?]|[-=?])/;
    };
    while ( $index < length $text ) {
        $index++ while $index < length $text && substr( $text, $index, 1 ) =~ /[ \t\r]/;
        last if $index >= length $text;
        my $rest = substr $text, $index;
        my $char = substr $rest, 0, 1;
        if ( substr( $rest, 0, 2 ) eq "\\\n" ) { $index += 2; next }
        if ( $char eq '#' ) {
            my $newline = index $text, "\n", $index;
            $index = $newline < 0 ? length $text : $newline;
            next;
        }
        if ( $char eq "\n" ) { $index++; $command = 1; next }
        if ( $rest =~ /\A(;;&|;;|;|&&|\|\||\|&|\||&)/ && substr( $rest, 0, 2 ) ne '&>' ) {
            my $separator = $1;
            $index += length $separator;
            $case = 2 if $case && $separator =~ /\A;;/;
            $command = 1;
            next;
        }
        if ( $case == 2 ) {
            if ( $rest =~ /\Aesac\b/ ) { $case = 0; $index += 4; $command = 0; next }
            # A case pattern is a pattern, however it is spelled:
            # GATE=1) assigns nothing.
            $index++ if $char eq '(';
            while ( $index < length $text ) {
                my $at = substr $text, $index, 1;
                last if $at eq ')';
                if ( $at eq '\\' ) { $index += 2; next }
                if ( $at eq q{'} ) { $index = _shell_sq_end( $text, $index ); next }
                if ( $at eq '"' )  { $index = _shell_dq_end( $text, $index ); next }
                $index++;
            }
            $index++ if $index < length $text;
            ( $case, $command ) = ( 1, 1 );
            next;
        }
        if ( substr( $rest, 0, 2 ) eq '((' && $command ) {
            my $end = _shell_bracket_end( $text, $index, 1 );
            my $inside = substr $text, $index, $end - $index;
            $seen->{$1} = 1
              while $inside =~ /([A-Za-z_]\w*)\s*(?:\+\+|--|[-+\*\/%&|^]?=(?!=))/g;
            $index = $end;
            $command = 0;
            next;
        }
        if ( $char eq '(' ) {
            my $end = _shell_bracket_end( $text, $index, 1 );
            _shell_self_defaults_in( substr( $text, $index + 1, $end - $index - 2 ),
                { %$seen }, $found )
              if $end - $index - 2 > 0;
            $index = $end;
            $command = 0;
            next;
        }
        if ( $char eq '{' && $rest =~ /\A\{[\s;]/ ) { $index++; $command = 1; next }
        if ( $char eq '}' || $char eq ')' ) { $index++; $command = $char eq ')' ? 1 : 0; next }
        if ( $command && $rest =~ /\A(then|do|else|elif|if|while|until|time|!)(?=[\s;({]|\z)/ ) {
            $index += length $1;
            next;
        }
        if ( $command && $rest =~ /\Acase\b/ ) {
            $index += 4;
            ( $case_subject, $command ) = ( 1, 0 );
            next;
        }
        if ( $case_subject && $rest =~ /\Ain\b/ ) {
            $index += 2;
            ( $case_subject, $case, $command ) = ( 0, 2, 1 );
            next;
        }
        if ( $rest =~ /\Aesac\b/ && $case ) { $case = 0; $index += 4; $command = 0; next }
        if ( $command && $rest =~ /\A(?:for|select)\s+([A-Za-z_]\w*)\b/ ) {
            $seen->{$1} = 1;
            $index += $+[0];
            $command = 0;
            next;
        }
        if ( $command
            && $rest =~ /\A(export|local|declare|typeset|readonly|integer|float|private|let)\b/ )
        {
            my $verb = $1;
            $index += length $verb;
            while ( $index < length $text ) {
                $index++ while $index < length $text
                  && substr( $text, $index, 1 ) =~ /[ \t]/;
                $index += 2, next if substr( $text, $index, 2 ) eq "\\\n";
                my $at = substr $text, $index;
                last if $at =~ /\A(?:[;\n&|)#]|\d*[<>]|&>)/ || $at eq '';
                if ( $at =~ /\A[-+][A-Za-z]+\b/ ) { $index += $+[0]; next }
                if ( $at =~ /\A"([A-Za-z_]\w*)\+?=([^"]*)"/ ) {
                    $judge->( $1, $2 );
                    $seen->{$1} = 1;
                    $index += $+[0];
                    next;
                }
                if ( $at =~ /\A([A-Za-z_]\w*)(?:\[[^\]]*\])?\+?=(?![=>])/ ) {
                    my $name = $1;
                    $index = length($text) - length($at) + $+[0];
                    my $rhs = substr $text, $index,
                      _shell_value_end( substr $text, $index );
                    _shell_recurse_substitutions( $rhs, $seen, $found );
                    $judge->( $name, $rhs );
                    $seen->{$name} = 1;
                    $index += length $rhs;
                    next;
                }
                if ( $at =~ /\A([A-Za-z_]\w*)\b/ ) {
                    $seen->{$1} = 1 if $verb ne 'export' && $verb ne 'let';
                    $index = length($text) - length($at) + $+[0];
                    next;
                }
                last;
            }
            $command = 0;
            next;
        }
        if ( $command && $rest =~ /\A[A-Za-z_]\w*(?:\[[^\]]*\])?\+?=(?![=>])/ ) {
            my @sequence;
            while ( substr( $text, $index ) =~ /\A([A-Za-z_]\w*)(?:\[[^\]]*\])?\+?=(?![=>])/ ) {
                my $name = $1;
                $index += $+[0];
                my $rhs = substr $text, $index,
                  _shell_value_end( substr $text, $index );
                _shell_recurse_substitutions( $rhs, $seen, $found );
                push @sequence, [ $name, $rhs ];
                $index += length $rhs;
                my $gap = $index;
                $gap++ while $gap < length $text && substr( $text, $gap, 1 ) =~ /[ \t]/;
                $gap += 2 if substr( $text, $gap, 2 ) eq "\\\n";
                last
                  if substr( $text, $gap ) !~
                  /\A[A-Za-z_]\w*(?:\[[^\]]*\])?\+?=(?![=>])/;
                $index = $gap;
            }
            $judge->(@$_) for @sequence;
            my $peek = substr $text, $index;
            $peek =~ s/\A[ \t]+//;
            # A prefix before a command persists nowhere; a
            # standalone assignment, a redirection beside it
            # included, is the shell's own.
            if ( $peek eq '' || $peek =~ /\A(?:[;\n&|)}#]|\d*[<>]|&>|<<)/ ) {
                $seen->{ $_->[0] } = 1 for @sequence;
            }
            $command = 0;
            next;
        }
        # One word, quotes and substitutions stepped over whole, a
        # redirection ampersand being no separator.
        my $start = $index;
        while ( $index < length $text ) {
            my $at   = substr $text, $index, 1;
            my $pair = substr $text, $index, 2;
            last if $at =~ /[\s;|]/;
            last if $at eq '&' && $pair ne '&>'
              && !( $index > $start && substr( $text, $index - 1, 1 ) =~ /[<>]/ );
            if ( $at eq '\\' ) { $index += 2; next }
            if ( $at eq q{'} ) { $index = _shell_sq_end( $text, $index ); next }
            if ( $at eq '"' )  { $index = _shell_dq_end( $text, $index ); next }
            if ( $at eq '`' )  { $index = _shell_backtick_end( $text, $index ); next }
            if ( $pair eq '$(' ) { $index = _shell_bracket_end( $text, $index + 1, 1 ); next }
            if ( $pair eq '${' ) { $index = _shell_bracket_end( $text, $index + 1, 0 ); next }
            last if $at eq '(' && $index > $start;
            $index++;
        }
        $index++ if $index == $start;
        _shell_recurse_substitutions( substr( $text, $start, $index - $start ),
            $seen, $found );
        $command = 0;
    }
    return;
}

sub _shell_self_defaults {
    my ($text) = @_;
    my %found;
    _shell_self_defaults_in( $text, {}, \%found );
    return keys %found;
}

# The end of one shell value: quotes, a command substitution and a
# braced expansion stepped over whole, so export GATE_D1=$(date +%s)
# GATE_D2 keeps GATE_D2, the space inside the substitution ending
# no value (Ruth).
sub _shell_value_end {
    my ($text) = @_;
    my $index = 0;
    while ( $index < length $text ) {
        my $char = substr $text, $index, 1;
        my $pair = substr $text, $index, 2;
        last if $char =~ /[\s;&|)]/;
        if ( $char eq '\\' ) { $index += 2; next }
        if ( $char eq q{'} ) { $index = _shell_sq_end( $text, $index ); next }
        if ( $char eq '"' )  { $index = _shell_dq_end( $text, $index ); next }
        if ( $char eq '`' )  { $index = _shell_backtick_end( $text, $index ); next }
        if ( $pair eq '$(' || $pair eq '<(' || $pair eq '>(' ) {
            $index = _shell_bracket_end( $text, $index + 1, 1 );
            next;
        }
        if ( $pair eq '${' ) { $index = _shell_bracket_end( $text, $index + 1, 0 ); next }
        if ( $char eq '(' )  { $index = _shell_bracket_end( $text, $index, 1 ); next }
        $index++;
    }
    return $index > length $text ? length $text : $index;
}

# The next shell token, quotes and substitutions whole, taken off
# the rest of a statement: a flag argument in quotes is one token,
# however many spaces it holds.
sub _shell_take_token {
    my ($rest) = @_;
    $$rest =~ s/\A\s+//;
    return undef if $$rest eq '';
    my $end = _shell_value_end($$rest);
    $end = 1 if !$end;
    my $token = substr $$rest, 0, $end;
    $$rest = substr $$rest, $end;
    return $token;
}

sub _env_names_in {
    my ( $text, $shell ) = @_;
    # A PowerShell block comment is a comment (Ruth ps1 block
    # comments): <# ... #> over any number of lines, its inside
    # reading as code line by line before this, so a $env: phantom
    # in one enumerated a variable and could hold an exclusion
    # alive. Statement standing only, so a Perl comparison or a
    # quoted mark is no block opener.
    $text =~ s/(?:\A|^|(?<=[;{]))[ \t]*<#.*?#>/ /gms;
    # Single-quoted shell text, blanked span by span by the walk
    # above (Ruth, the single-quote span regression): only in a
    # shell source, a Perl string being the blanking below's own.
    $text = _shell_blank_single_quotes($text) if $shell;
    # Comments out first: EnvLoader's comment about a file that
    # assigns $ENV{KEY} enumerated a phantom KEY no code reads, and
    # a comment could keep a stale exclusion alive (Ruth).
    # A hash inside a shell expansion is no comment, but the comment
    # stripper cannot know that: ${#NAME} and ${NAME#prefix} are read
    # from the raw lines that are not comments themselves, first.
    my %names;
    my %shell_reads;
    my %hash_expansions;
    my %hash_product;
    _shell_braced_reads( $_, $shell, \%hash_expansions, \%hash_product )
      for split /\n/, $text;
    $names{$_} = 1 for keys %hash_product;
    $text = _without_code_shaped_strings( _code_without_comments($text) );
    # A spaced subscript is the same read (Ruth): Perl takes
    # $ENV {NAME} exactly as $ENV{NAME}, and local $ENV{NAME} was
    # already held by this scan, probed below.
    $names{$_} = 1 for $text =~ /\$ENV\s*\{\s*['"]?([A-Za-z_][A-Za-z0-9_]*)['"]?\s*\}/g;
    $names{$_} = 1 for $text =~ /\$ENV\s*\{\s*qq?[\(\{\[<~]([A-Za-z_][A-Za-z0-9_]*)[\)\}\]>~]\s*\}/g;
    while ( $text =~ /\@ENV\{\s*qw[\(\{\[\<\/!|#~](.*?)[\)\}\]\>\/!|#~]\s*\}/gs ) {
        $names{$_} = 1 for grep { /\A[A-Za-z_]\w*\z/ } split ' ', $1;
    }
    while ( $text =~ /\@ENV\{([^{}]*)\}/g ) {
        my $inside = $1;
        $names{ $1 // $2 } = 1 while $inside =~ /'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"/g;
    }
    # PowerShell names are case-blind and may be braced (Ruth):
    # $Env:NAME, $ENV:NAME and ${env:NAME} are one read.
    $names{$_} = 1 for $text =~ /\$\{?[Ee][Nn][Vv]:([A-Za-z_][A-Za-z0-9_]*)\}?/g;
    # The whole name, mixed case and all: an uppercase-only alphabet
    # recorded DD_P for ${DD_Probe:-}, a variable nothing reads,
    # and left the real one out of the denominator.
    $names{$_} = 1
      for $text =~ /\$\{?(DD_[A-Za-z0-9_]+|DEVELOPER_DASHBOARD_[A-Za-z0-9_]+)/g;
    $names{ $1 // $2 } = 1
      while $text =~ /(?:getenv|GetEnvironmentVariable)\s*\(\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)")/g;
    # Python (Ruth os.environ): script/draw-*.py read
    # os.environ.get("D2_FONT_DIR") and no Perl or shell shape saw
    # it, although script already stood in the sources. The get,
    # setdefault and pop calls and the subscript, os. prefixed or
    # imported bare; os.getenv already lands in the getenv scan
    # above, which the probe holds.
    $names{ $1 // $2 } = 1
      while $text =~ /\b(?:os\.)?environ\s*(?:\.\s*(?:get|setdefault|pop)\s*\(|\[)\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)")/g;
    # Environment hashes (Ruth): the skill environment returned as
    # a list in SkillDispatcher and the saved Ajax %env in
    # PageRuntime set thirteen names no $ENV scan saw, and the tmux,
    # docker and service hashes are the same shape. A product name
    # as a fat-comma key, the uppercase keys of a literal assigned
    # to an env variable or an env field, and a plain $env{NAME}
    # write all count. $env->{...} does not: that is the PSGI
    # request hash in this tree, not the environment.
    $names{$1} = 1
      while $text =~ /(?<![\w\$])['"]?((?:DD|DEVELOPER_DASHBOARD)_[A-Z0-9_]+)['"]?\s*=>/g;
    my @env_starts;
    my $env_var = qr/(?:[A-Za-z_]\w*_env|env)/;
    while ( $text =~ /[\$%]$env_var\b\s*(?:\|\|=|\/\/=|=)\s*\+?\s*(?=[\(\{])/g ) {
        push @env_starts, pos($text);
    }
    # Every literal a tied environment expression can yield, at its
    # own level, the configuration walker above (Ruth, inner-steal
    # env, env return and field ternaries, env => load($a, $b) //
    # { k }, //= and ||= chains): an env field, an assignment to an
    # env variable, an env variable in call or return position, and
    # a return in an env sub's own body. A literal inside the call
    # before the fallback is that call's, never the environment's.
    while ( $text =~ /(?<![\w\$])env\s*=>/g ) {
        my $start = pos($text);
        push @env_starts,
          _tied_literal_starts( $text, $start, _tied_end( $text, $start, 1 ) );
        pos($text) = $start;
    }
    # local %ENV = ( %ENV, NAME => 1 )
    while ( $text =~ /%ENV\b\s*=\s*(?:%\{\s*)?\+?\s*(?=[\(\{])/g ) { push @env_starts, pos($text) }
    while ( $text =~ /[\$%]$env_var\b\s*(?:\|\|=|\/\/=|=(?![=>~]))/g ) {
        my $start = pos($text);
        push @env_starts,
          _tied_literal_starts( $text, $start, _tied_end( $text, $start, 1 ) );
        pos($text) = $start;
    }
    while ( $text =~ /(?:\(|,|\breturn\b)\s*\$$env_var\b(?:\s*(?:->\s*)?(?:\{[^{}]*\}|\[[^\]]*\]))*/g ) {
        my $start = pos($text);
        my $end = _tied_end( $text, $start, 1 );
        push @env_starts, _tied_literal_starts( $text, $start, $end );
        # A read through the parenthesised fallback itself:
        # ( $child_env //= {} )->{GATE_INNER}.
        $names{$1} = 1
          if substr( $text, $end ) =~
          /\A\s*\)\s*(?:->\s*)?\{\s*['"]?([A-Z][A-Z0-9_]*)['"]?\s*\}/;
        pos($text) = $start;
    }
    while ( $text =~ /\bsub\s+[A-Za-z_]\w*(?:_env|_environment)\s*(?=\{)/g ) {
        my $body_start = pos($text);
        my $body_end = _span_end( $text, $body_start, 1 );
        my $body = substr $text, $body_start, $body_end - $body_start;
        while ( $body =~ /\breturn\b/g ) {
            my $start = $body_start + pos($body);
            my $end = _tied_end( $text, $start, 0 );
            $end = $body_end if $end > $body_end;
            push @env_starts, _tied_literal_starts( $text, $start, $end );
            # A plain return list is the same table in parentheses.
            push @env_starts, $start + $+[0]
              if substr( $text, $start ) =~ /\A\s*(?=\()/;
        }
        pos($text) = $body_start;
    }
    for my $start (@env_starts) {
        my $literal = substr $text, $start, _span_end( $text, $start, 1 ) - $start;
        $names{$_} = 1
          for grep { /\A[A-Z][A-Z0-9_]*\z/ } _literal_keys_in($literal);
    }
    $names{$1} = 1
      while $text =~ /\$(?:[A-Za-z_]\w*_env|env)\{\s*['"]?([A-Z][A-Z0-9_]*)['"]?\s*\}/g;
    # A shell braced default read of a name the same source never
    # assigns is an environment read whatever its prefix: NO_COLOR
    # in install.sh stood outside the DD_ alphabet (Ruth). A name
    # assigned in the source is its own local, and an unbraced read
    # cannot be told from one, which the header names.
    # Assigned tracking, whole (Ruth, shell lowercase/mixed and
    # assigned tracking): a name is this source's own local however
    # it is set, at a statement start or after a separator or a
    # keyword, several assignments to one statement, an append, an
    # array or an indexed write, a for, select, read, getopts,
    # printf -v or mapfile target, and a bare local, declare,
    # typeset or readonly declaration, in any case. The line-start
    # uppercase scan this replaces left a lowercase local looking
    # inherited and an uppercase one set after a semicolon the same,
    # which is why lowercase could not be read at all before it.
    my %assigned;
    for my $statement ( split /(?:\n|;|&&|\|\||\||\{)/, $text ) {
        my $rest = $statement;
        $rest =~ s/\A\s*(?:then|do|else|elif|if|while|until|time|!|\{|\()\s+// while $rest =~ /\A\s*(?:then|do|else|elif|if|while|until|time|!|\{|\()\s+/;
        # A subshell hard against its assignment and a case arm
        # (Ruth, shell locals): (x=1; ...) and a) x=1;; left the
        # local looking inherited, the keyword strip asking for
        # whitespace and no arm being stripped at all.
        $rest =~ s/\A\s*\(\s*//;
        $rest =~ s/\A\s*case\b.*?\)\s*//s;
        $rest =~ s/\A\s*[\w.*|?\/-]+\s*\)\s+//;
        $rest =~ s/\A\s+//;
        if ( $rest =~ /\A(export|local|declare|typeset|readonly|integer|float|private)((?:\s+-[A-Za-z]+)*)\s+(.*)\z/s ) {
            my ( $verb, $flags, $declared ) = ( $1, $2, $3 );
            # An export or an x flag with no value assigns nothing:
            # the name is inherited until a value stands there.
            if ( $verb eq 'export' || $flags =~ /x/ ) {
                $assigned{$1} = 1 while $declared =~ /(?:\A|\s)([A-Za-z_]\w*)(?:\[[^\]]*\])?\+?=/g;
            }
            else {
                $assigned{$1} = 1
                  while $declared =~ /(?:\A|\s)([A-Za-z_]\w*)(?=\s|\z|\+?=|\[)/g;
            }
            $rest = $declared;
        }
        while ( $rest =~ s/\A([A-Za-z_]\w*)(?:\[[^\]]*\])?\+?=(?![=>])(?:'[^']*'|"[^"]*"|\$\((?:[^()]|\([^()]*\))*\)|\([^)]*\)|[^\s]*)\s*// ) {
            $assigned{$1} = 1;
            last if $rest !~ /\A[A-Za-z_]\w*(?:\[[^\]]*\])?\+?=/;
        }
        $assigned{$1} = 1
          if $statement =~ /\b(?:for|select)\s+([A-Za-z_]\w*)\b/;
        $assigned{$1} = 1 if $statement =~ /\bfor\s*\(\(\s*([A-Za-z_]\w*)\s*=/;
        if ( $statement =~ /\bread\b([^\n<]*)/ ) {
            # Tokens, because -r takes no argument and -p does: a
            # flag-and-maybe-argument pattern ate the first target.
            my @tokens = split ' ', $1;
            while (@tokens) {
                my $token = shift @tokens;
                if ( $token =~ /\A-([A-Za-z]+)\z/ ) {
                    my $flags = $1;
                    $assigned{ shift @tokens } = 1 if $flags =~ /a/ && @tokens;
                    shift @tokens if $flags =~ /[pnNtudi]/ && @tokens;
                    next;
                }
                $assigned{$token} = 1 if $token =~ /\A[A-Za-z_]\w*\z/;
            }
        }
        $assigned{$1} = 1
          if $statement =~ /\bgetopts\s+\S+\s+([A-Za-z_]\w*)/;
        $assigned{$1} = 1
          if $statement =~ /\bprintf\s+-v\s+['"]?([A-Za-z_]\w*)/;
        if ( $statement =~ /\b(?:mapfile|readarray)\b(.*)\z/s ) {
            # Tokens again (Ruth, shell locals): -n 5, -d '' and -u 3
            # take an argument, so a flags-then-name scan read the
            # count as the target and the target as inherited.
            my @tokens = split ' ', $1;
            while (@tokens) {
                my $token = shift @tokens;
                if ( $token =~ /\A-([A-Za-z]+)\z/ ) {
                    shift @tokens if $1 =~ /[dnOsucC]/ && @tokens;
                    next;
                }
                $assigned{$token} = 1 if $token =~ /\A[A-Za-z_]\w*\z/;
                last;
            }
        }
        # let, an arithmetic command, and a coproc name set a local
        # as plainly as an assignment does (Ruth, shell locals).
        if ( $statement =~ /\blet\b(.*)\z/s ) {
            my $inside = $1;
            $assigned{$1} = 1
              while $inside =~ /([A-Za-z_]\w*)\s*(?:\+\+|--|[-+*\/%&|^]?=)/g;
        }
        while ( $statement =~ /\(\((.*?)\)\)/gs ) {
            my $inside = $1;
            $assigned{$1} = 1
              while $inside =~ /([A-Za-z_]\w*)\s*(?:\+\+|--|[-+*\/%&|^]?=(?!=))/g;
            $assigned{$1} = 1 while $inside =~ /(?:\+\+|--)([A-Za-z_]\w*)/g;
        }
        $assigned{$1} = 1 if $statement =~ /\bcoproc\s+([A-Za-z_]\w*)\b/;
    }
    # A local set inside a command substitution is a local (Ruth):
    # out=$(gate_cmd=1; echo ${gate_cmd:-}) false-redded gate_cmd,
    # the statement split leaving the substitution on the assignment.
    $assigned{$1} = 1
      while $text =~ /(?:\$\(|`|[;{(&|]\s*)\s*(?:local\s+)?([A-Za-z_]\w*)\+?=(?![=>])/g;
    $shell_reads{$_} = 1
      for grep { !$assigned{$_} && $_ !~ /\A(?:env|script|global|local|private|function)\z/i }
      keys %hash_expansions;
    # A self-default is not a local (Ruth PERLBREW): the first
    # assignment of PERLBREW_ROOT="${PERLBREW_ROOT:-...}" reads the
    # inherited value and honours it as an override, and excusing
    # every assigned name left both perlbrew variables in no
    # denominator although the wiki documents them. First assignment
    # only, in source order: a name set plainly above and defaulted
    # from itself below is its own local, and a PATH-style prepend
    # or a :+ test is not a default and stays as it was. Any case,
    # and after a separator or a declaration as at a line start.
    # Wherever the assignment stands (Ruth): after &&, ||, else, a
    # pipe, a semicolon-second or beside another assignment, each of
    # which a line-start scan with a greedy rest of line ate. Every
    # name=value in source order, its value stepped over whole, the
    # first assignment alone judged.
    $shell_reads{$_} = 1 for _shell_self_defaults($text);
    # A braced shell expansion in any case (Ruth): an operator form,
    # ${gate_home:-}, ${Gate_Home#x}, ${#gate_home}, is shell and
    # nothing else, so it counts in every source, generated scripts
    # included. A plain ${name} in lowercase or mixed case counts
    # in a shell source alone: in Perl it is an ordinary scalar, in
    # PowerShell a variable, and in a dpkg format a field, and no
    # scan tells those from a shell read without knowing the source,
    # which the caller now says. A PowerShell scope, ${env:NAME} and
    # friends, is no variable of its own.
    my $scope_word = qr/\A(?:env|script|global|local|private|function)\z/i;
    while ( $text =~ /\$\{(?:#)?([A-Za-z_][A-Za-z0-9_]*)(?:\[[^\]]*\]|:[^:\s]|[-+?=#%\/^,@])/g ) {
        $shell_reads{$1} = 1 if !$assigned{$1} && $1 !~ $scope_word;
    }
    while ( $text =~ /\$\{([A-Z_][A-Z0-9_]*)\}/g ) {
        $shell_reads{$1} = 1 if !$assigned{$1};
    }
    if ($shell) {
        while ( $text =~ /\$\{([A-Za-z_][A-Za-z0-9_]*)\}/g ) {
            $shell_reads{$1} = 1 if !$assigned{$1} && $1 !~ $scope_word;
        }
    }
    # The export forms named here, and no more claimed than that
    # (Ruth, header true): export with a value, several names to
    # one statement, a statement after a separator, a keyword, a
    # case arm, if, while, until, a negation, builtin or command,
    # and declare, typeset or local with an x flag among its flags,
    # beside the bare export of a name however the value arrived.
    # An exported value is an environment setting however the name
    # stood before it, a bare export of a name assigned above is
    # the same setting, and export -f is a function and export -n
    # an unexport. A local with an x flag, an append, a quoted
    # assignment and export -- are the same setting (Ruth, shell
    # exports); export -p names nothing and was proved so. The
    # statement is the quote-aware walk's, so a command
    # substitution holding a semicolon, a quoted semicolon, an
    # escaped space or a backslash continuation loses no name
    # after it (Ruth, statement truncation).
    while ( $text =~ /(?:\A|^|[;{(&|)]|\b(?:then|do|else|elif|if|while|until|builtin|command|time)\b|!(?=\s))\s*(?:export|(?:declare|typeset|local)(?=(?:\s+-[A-Za-z]+)*\s+-[A-Za-z]*x[A-Za-z]*(?=\s|\z))(?:\s+-[A-Za-z]+)*)\b/gm ) {
        my $rest = _shell_statement_rest( $text, pos($text) );
        next if $rest =~ /\A\s+-[A-Za-z]*[fnp]\b/;
        $rest =~ s/\A\s+--(?=\s)//;
        while (1) {
            $rest =~ s/\A\s+//;
            last if $rest eq '' || $rest =~ /\A(?:[&|)}#]|\d*[<>]|&>)/;
            if ( $rest =~ /\A-[A-Za-z]+(?=\s|\z)/ ) { $rest = substr $rest, $+[0]; next }
            if ( $rest =~ /\A["']([A-Za-z_]\w*)(?:\+?=[^"']*)?["']/ ) {
                $names{$1} = 1;
                $rest = substr $rest, $+[0];
                next;
            }
            last if $rest !~ /\A([A-Za-z_]\w*)/;
            my $name = $1;
            $rest = substr $rest, $+[0];
            if ( $rest =~ /\A(?:\[[^\]]*\])?\+?=/ ) {
                $rest = substr $rest, $+[0];
                $rest = substr $rest, _shell_value_end($rest);
            }
            $names{$name} = 1;
        }
    }
    # The env command and sudo name their variables out loud (Ruth,
    # shell exports): env -i NAME=1, env -u NAME and sudo NAME=1 set
    # or unset an environment a child really sees, where a bare
    # command prefix stays the named IFS= residual, a local spelling
    # in practice. A quoted env -S string is read the same way.
    # The flag walk terminates on every spelling (Ruth, the hang):
    # env -i, env --help and env --version standing alone, and an
    # attached env -uFOO1, each looped for ever where a flag strip
    # asked for whitespace after the flag, so one diagnostic line in
    # install.sh wedged every proof. Each round below eats a token
    # or ends. env after if, while, a negation, sudo, nice, xargs,
    # setsid, stdbuf, nohup, time or a timeout, and by its path, is
    # the same command (Ruth, anchors), a wrapper's own flags,
    # flag arguments and assignments stepped over. The flags that
    # take an argument stand in the walk: -u, -C, -a and the BSD
    # -P and -L, in a cluster or attached, a bare - for -i, and a
    # split string in either spelling.
    while ( $text =~ /(?:\A|^|[;{(&|)]|\b(?:then|do|else|elif|exec|command|if|while|until|nohup|time)\b|!(?=\s))\s*(?:(?:sudo|nice|xargs|setsid|nohup|time|exec|command|stdbuf)(?:\s+--?[\w-]+(?:=[^\s;]*)?(?:\s+[^- \t\n;][^\s;]*)?|\s+-\d+|\s+[A-Za-z_]\w*=[^\s;]*)*\s+|timeout(?:\s+--?[\w-]+(?:=[^\s;]*)?(?:\s+[^- \t\n;][^\s;]*)?)*\s+[^\s;]+\s+)*(?:[\w.\/-]*\/)?env(?=[ \t\n;]|\z)/gm ) {
        my $rest = _shell_statement_rest( $text, pos($text) );
        my $split = 0;
        while ( $rest =~ /\A\s+-/ && !$split ) {
            my $flag = _shell_take_token( \$rest );
            last if !defined $flag || $flag eq '--';
            next if $flag eq '-';
            if ( $flag =~ /\A--/ ) {
                if ( $flag =~ /\A--unset=([A-Za-z_]\w*)\z/ ) { $names{$1} = 1 }
                elsif ( $flag eq '--unset' ) {
                    my $name = _shell_take_token( \$rest );
                    $names{$name} = 1 if defined $name && $name =~ /\A[A-Za-z_]\w*\z/;
                }
                elsif ( $flag =~ /\A--split-string=(.+)\z/s ) { $rest = " $1$rest"; $split = 1 }
                elsif ( $flag eq '--split-string' ) { $split = 1 }
                elsif ( $flag =~ /\A--(?:chdir|argv0|user|group|block-signal|default-signal|ignore-signal)\z/ ) {
                    _shell_take_token( \$rest );
                }
                next;
            }
            my $cluster = substr $flag, 1;
            while ( length $cluster ) {
                my $letter = substr $cluster, 0, 1;
                $cluster = substr $cluster, 1;
                if ( $letter eq 'u' ) {
                    if ( $cluster =~ /\A([A-Za-z_]\w*)\z/ ) { $names{$1} = 1 }
                    elsif ( $cluster eq '' ) {
                        my $name = _shell_take_token( \$rest );
                        $names{$name} = 1
                          if defined $name && $name =~ /\A[A-Za-z_]\w*\z/;
                    }
                    $cluster = '';
                }
                elsif ( $letter =~ /[CaPL]/ ) {
                    _shell_take_token( \$rest ) if $cluster eq '';
                    $cluster = '';
                }
                elsif ( $letter eq 'S' ) {
                    $rest = ( $cluster ne '' ? " $cluster" : '' ) . $rest;
                    ( $split, $cluster ) = ( 1, '' );
                }
            }
        }
        $rest =~ s/\A\s*['"]//;
        while ( $rest =~ /\A\s*(?:["']([A-Za-z_]\w*)\+?=[^"']*["']|([A-Za-z_]\w*)\+?=)/ ) {
            my ( $quoted, $plain ) = ( $1, $2 );
            $names{ $quoted // $plain } = 1;
            $rest = substr $rest, $+[0];
            $rest = substr $rest, _shell_value_end($rest) if defined $plain;
        }
    }
    # sudo in its real spellings (Ruth): every flag that takes an
    # argument, -r, -t, -a, -c and -U with -u and their kin, in a
    # cluster or attached, --preserve-env naming its variables,
    # then the assignments, then the command, which names nothing.
    while ( $text =~ /\bsudo(?=[ \t])/g ) {
        my $rest = _shell_statement_rest( $text, pos($text) );
        while ( $rest =~ /\A\s+-/ ) {
            my $flag = _shell_take_token( \$rest );
            last if !defined $flag || $flag eq '--';
            if ( $flag =~ /\A--preserve-env=(.+)\z/ ) {
                $names{$_} = 1 for grep { /\A[A-Za-z_]\w*\z/ } split /,/, $1;
                next;
            }
            if ( $flag =~ /\A--/ ) {
                _shell_take_token( \$rest )
                  if $flag =~ /\A--(?:user|group|host|prompt|close-from|command-timeout|chdir|chroot|role|type|auth-type|class|other-user|login-class)\z/;
                next;
            }
            my $cluster = substr $flag, 1;
            while ( length $cluster ) {
                my $letter = substr $cluster, 0, 1;
                $cluster = substr $cluster, 1;
                if ( $letter =~ /[ughpCTDRrtacU]/ ) {
                    _shell_take_token( \$rest ) if $cluster eq '';
                    $cluster = '';
                }
            }
        }
        while ( $rest =~ /\A\s*(?:["']([A-Za-z_]\w*)\+?=[^"']*["']|([A-Za-z_]\w*)\+?=)/ ) {
            my ( $quoted, $plain ) = ( $1, $2 );
            $names{ $quoted // $plain } = 1;
            $rest = substr $rest, $+[0];
            $rest = substr $rest, _shell_value_end($rest) if defined $plain;
        }
    }
    # Self-attack shapes, each mutation-proved past the scans above:
    # a braced shell expansion past its operator (substring, trim,
    # length, case), a product name a shell source sets or prefixes
    # a command with (the $ scans see reads alone), PowerShell
    # SetEnvironmentVariable, a Python membership test, an arrow
    # write into a named env hash ($env->{...} staying PSGI), a
    # container -e or --env setting, and a qw spaced from its
    # delimiter in an @ENV slice.
    $names{$1} = 1
      while $text =~ /(?:\A|^|[;\s'\"])(?:export\s+|local\s+)?((?:DD|DEVELOPER_DASHBOARD)_[A-Z0-9_]+)=/gm;
    $names{ $1 // $2 } = 1
      while $text =~ /SetEnvironmentVariable\s*\(\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)")/g;
    $names{ $1 // $2 } = 1
      while $text =~ /(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)")\s+(?:not\s+)?in\s+(?:os\.)?environ\b/g;
    $names{$1} = 1
      while $text =~ /\$[A-Za-z_]\w*_env\s*->\s*\{\s*['"]?([A-Z][A-Z0-9_]*)['"]?\s*\}/g;
    $names{$1} = 1
      while $text =~ /(?:'-e'|"-e"|'--env'|"--env")\s*,\s*['"]([A-Z_][A-Z0-9_]*)=/g;
    $names{$1} = 1
      while $text =~ /(?:\A|[\s'\"])(?:-e|--env)[= ]([A-Z_][A-Z0-9_]*)=/g;
    while ( $text =~ /\@ENV\{\s*qw\s*[\(\{\[\<\/!|#~](.*?)[\)\}\]\>\/!|#~]\s*\}/gs ) {
        $names{$_} = 1 for grep { /\A[A-Za-z_]\w*\z/ } split ' ', $1;
    }
    # Supplied by the shell itself, and scoped to shell reads alone
    # (Ruth, bash-supplied unconditional and incomplete): a name the
    # shell supplies is no setting where a shell expansion reads it,
    # and the same name through $ENV{...}, an export, the env
    # command, sudo or a hash is a unit, $ENV{PWD} in this tree
    # above all, where the unconditional delete this replaces left
    # $ENV{HOSTNAME} and export HOSTNAME silent. The list is the
    # bash and zsh supplied names whole, BASHPID, the epoch names,
    # the completion, function and job tables and the zsh names
    # included, a user setting such as BASH_ENV, PS1 or
    # PROMPT_COMMAND standing in no part of it. COMP_WORDS, words
    # and jobstates stay enumerated: their named exclusions below
    # are stale-checked.
    my %shell_supplied = map { $_ => 1 } qw(
      _ BASH BASHOPTS BASHPID BASH_ALIASES BASH_ARGC BASH_ARGV
      BASH_ARGV0 BASH_CMDS BASH_COMMAND BASH_COMPAT
      BASH_EXECUTION_STRING BASH_LINENO BASH_OPTS BASH_REMATCH
      BASH_SOURCE BASH_SUBSHELL BASH_VERSINFO BASH_VERSION CHILD_MAX
      COLUMNS COMP_CWORD COMP_KEY COMP_LINE COMP_POINT COMP_TYPE
      COMP_WORDBREAKS COMPREPLY COPROC CPUTYPE DIRSTACK EGID EPOCHREALTIME
      EPOCHSECONDS ERRNO EUID FUNCNAME GID GROUPS HISTCMD HOST HOSTNAME
      HOSTTYPE IFS LINENO LINES MACHTYPE MAPFILE MATCH MBEGIN MEND
      OLDPWD OPTARG OPTIND OSTYPE PIPESTATUS PPID PWD RANDOM
      READLINE_ARGUMENT READLINE_LINE READLINE_MARK READLINE_POINT
      REPLY SECONDS SHELLOPTS SHLVL SIGNAL SRANDOM TRY_BLOCK_ERROR
      TRY_BLOCK_INTERRUPT TTY TTYIDLE UID VENDOR ZSH_DEBUG_CMD
      ZSH_EVAL_CONTEXT ZSH_EXECUTION_STRING ZSH_NAME ZSH_PATCHLEVEL
      ZSH_SUBSHELL ZSH_VERSION aliases argv builtins commands
      compstate curcontext dis_aliases dirstack funcfiletrace
      functions funcsourcetrace funcstack functrace galiases history
      historywords jobdirs jobtexts keymaps lastprompt match mbegin
      mend modules nameddirs options parameters pipestatus reply
      reswords saliases signals termcap terminfo userdirs widgets
      zsh_eval_context zsh_scheduled_events
    );
    $names{$_} = 1 for grep { !$shell_supplied{$_} } keys %shell_reads;
    return sort keys %names;
}

is_deeply(
    [   _env_names_in(
            join "\n",
            q{my $a = $ENV{BARE_ONE}; my $b = $ENV{'SINGLE_ONE'};},
            q{my $c = $ENV{"DOUBLE_ONE"}; my $d = $ENV{ q(Q_ONE) };},
            q{delete @ENV{qw(SLICE_ONE SLICE_TWO)};},
            q{my @e = @ENV{ 'SLICE_SINGLE', "SLICE_DOUBLE" };},
            q{$env:PS_ONE; echo ${DD_SHELL_ONE} $DEVELOPER_DASHBOARD_TWO},
            q{getenv("C_ONE"); GetEnvironmentVariable('PS_TWO');},
            q{my $f = $ENV{$computed};},
        )
    ],
    [   qw(BARE_ONE C_ONE DD_SHELL_ONE DEVELOPER_DASHBOARD_TWO DOUBLE_ONE
          PS_ONE PS_TWO Q_ONE SINGLE_ONE SLICE_DOUBLE SLICE_ONE SLICE_SINGLE
          SLICE_TWO)
    ],
    'gate probe: environment names in bare, quoted, slice, shell, '
      . 'PowerShell and getenv shapes, and a computed name is not a unit'
);

is_deeply(
    [   _env_names_in(
            q{echo ${DD_Probe:-} $DD_Unbraced ${DEVELOPER_DASHBOARD_Mixed:-x} $DD_PLAIN} )
    ],
    [qw(DD_PLAIN DD_Probe DD_Unbraced DEVELOPER_DASHBOARD_Mixed)],
    'gate probe: a shell variable is its complete mixed-case name, '
      . 'braced with a default or unbraced, never its uppercase head'
);

is_deeply(
    [   _env_names_in(
            join "\n",
            q{# a file that assigns $ENV{KEY} to the value it had},
            q{return ( DEVELOPER_DASHBOARD_SKILL_PROBE => 1, 'DD_QUOTED_PROBE' => 2 );},
            q{my %env = ( QUERY_STRING => '', lower_field => 1 );},
            q{$env{DD_WRITTEN_PROBE} = 1; my $p = $env->{PATH_INFO};},
            q{spawn( { env => { DD_FIELD_PROBE => 1 } } );},
            q{LOCAL_PROBE=1; echo "${NO_COLOR:-} ${LOCAL_PROBE:-} ${DD_BRACED:-x}"},
        )
    ],
    [   qw(DD_BRACED DD_FIELD_PROBE DD_QUOTED_PROBE DD_WRITTEN_PROBE
          DEVELOPER_DASHBOARD_SKILL_PROBE NO_COLOR QUERY_STRING)
    ],
    'gate probe: environment hash keys, an env field, a plain env '
      . 'write and an unassigned shell default such as NO_COLOR are '
      . 'units, and a comment phantom, a PSGI field, a lowercase '
      . 'field and a shell local are not'
);

is_deeply(
    [   _env_names_in(
            join "\n",
            q{override = os.environ.get("D2_FONT_PROBE")},
            q{direct = os.environ['D2_SUBSCRIPT_PROBE']},
            q{seeded = os.environ.setdefault("D2_SETDEFAULT_PROBE", "x")},
            q{bare = environ.get('D2_BARE_PROBE')},
            q{via = os.getenv("D2_GETENV_PROBE")},
            q{# ghost = os.environ.get("D2_GHOST_PROBE")},
            q{$env //= { QUERY_PROBE => '' }; $child_env ||= { CHILD_PROBE => 1 };},
        )
    ],
    [   qw(CHILD_PROBE D2_BARE_PROBE D2_FONT_PROBE D2_GETENV_PROBE
          D2_SETDEFAULT_PROBE D2_SUBSCRIPT_PROBE QUERY_PROBE)
    ],
    'gate probe: Python os.environ get, subscript, setdefault, bare '
      . 'environ and os.getenv reads and a defined-or or or-assign '
      . 'environment literal are units, and a Python comment is not'
);

is_deeply(
    [   _env_names_in(
            join "\n",
            q{PERLBREW_PROBE="${PERLBREW_PROBE:-$HOME/perlbrew}"},
            q{export SEEDED_PROBE="${SEEDED_PROBE:=x}"},
            q{LOCAL_PROBE=1},
            q{LOCAL_PROBE="${LOCAL_PROBE:-2}"},
            q{PATH_PROBE="/opt/bin:$PATH_PROBE"},
            q{echo "${LOCAL_PROBE:-}"},
        )
    ],
    [qw(PERLBREW_PROBE SEEDED_PROBE)],
    'gate probe: a shell self-default on a first assignment is an '
      . 'inherited environment read, and a local defaulted from '
      . 'itself below its own assignment and a PATH prepend are not'
);

ok( !_code_words_in('HOME and DD_GATE_PROSE in prose')->{HOME}
      && !_code_words_in('HOME and DD_GATE_PROSE in prose')->{DD_GATE_PROSE}
      && !_code_words_in('`DD_GATE_FOO_BAR`')->{DD_GATE_FOO}
      && _code_words_in('`DD_GATE_BAZ`')->{DD_GATE_BAZ}
      && _code_words_in('| DD_GATE_TABLE | a setting |')->{DD_GATE_TABLE}
      && _code_words_in("=item C<DD_GATE_ITEM>\n")->{DD_GATE_ITEM},
    'gate probe: an environment name in prose and a shorter name '
      . 'inside a longer one credit nothing, and a backticked, bare '
      . 'table and item name count whole' );

# The environment sources. bin/d2 stands here once, POD out and
# generated script text kept, and the bin walk leaves it alone:
# the raw second pass this replaces recorded $DD_TICKET from a POD
# example as a read, so a POD example left behind would have kept
# an exclusion alive after the last code read went.
# One bin script as the environment face reads it. A Perl script
# loses its POD and its __END__ tail, generated script text kept, as
# bin/d2 and the modules do: bin/sync-readme-from-pod was read raw
# before this, so a $ENV example in its POD would have stood as a
# read and kept an exclusion alive. A non-Perl script stays raw,
# because a =head1 line in shell is shell text, not POD.
sub _script_environment_text {
    my ( $relative, $text ) = @_;
    return $text
      if $text !~ /\A#![^\n]*\bperl\b/ && $relative !~ /\.(?:pl|pm|psgi)\z/i;
    my ($code) = _split_pod( $text, 0 );
    return $code;
}

sub _environment_sources {
    my @sources;
    for my $path (@modules) {
        my ($code) = _split_pod( _slurp($path), 0 );
        push @sources, [ _relative($path), $code ];
    }
    push @sources, [ 'bin/d2', $bin_code_with_scripts ];
    for my $path ( grep { _relative($_) ne 'bin/d2' } _files_under( 'bin', qr/./ ) ) {
        push @sources,
          [ _relative($path), _script_environment_text( _relative($path), _slurp($path) ) ]
          if -f $path;
    }
    for my $path (
        _files_under( 'share/private-cli', qr/./ ),
        _files_under( 'script',            qr/./ ),
        # The diagram generator beside its pictures (Ruth):
        # docs/images/diagrams.py read D2_FONT_DIR outside every
        # source, so a variable planted there was silent.
        _files_under( 'docs/images',       qr/\.py\z/ ),
        map { _path($_) } qw(app.psgi install.sh install.ps1 Makefile.PL),
      )
    {
        # Perl sources here too (app.psgi, Makefile.PL, Perl in
        # share and script) lose POD and __END__; shell and
        # PowerShell stay raw inside the same helper.
        push @sources,
          [ _relative($path), _script_environment_text( _relative($path), _slurp($path) ) ]
          if -f $path;
    }
    return @sources;
}

my @environment_sources = _environment_sources();
is( scalar( grep { $_->[0] eq 'bin/d2' } @environment_sources ), 1,
    'gate probe: bin/d2 is read once for the environment face' );
is_deeply(
    [   _env_names_in(
            (   _split_pod(
                    join( "\n",
                        q{my $a = $ENV{CODE_ONE};},
                        q{my $runner = <<'SH';},
                        q{echo "$DD_GENERATED_PROBE"},
                        'SH',
                        '=head1 EXAMPLE',
                        q{  echo "$DD_POD_ONLY"},
                        '=cut',
                    ),
                    0
                )
            )[0]
        )
    ],
    [qw(CODE_ONE DD_GENERATED_PROBE)],
    'gate probe: generated script text keeps its environment reads '
      . 'and a POD example is no read at all'
);

is_deeply(
    [   _env_names_in(
            (   _split_pod(
                    join( "\n",
                        q{my $runner = <<'SH596';},
                        '__END__',
                        '=head1 GENERATED',
                        q{echo "$DD_InBody"},
                        'SH596',
                        q{my $later = $ENV{DD_LATER_HOST};},
                    ),
                    0
                )
            )[0]
        )
    ],
    [qw(DD_InBody DD_LATER_HOST)],
    'gate probe: __END__ inside a kept heredoc body ends no host file, '
      . 'and the host environment read after it reaches the scanner'
);

is_deeply(
    [   [   _env_names_in(
                _script_environment_text(
                    'bin/sync-readme-from-pod',
                    join( "\n",
                        '#!/usr/bin/env perl',
                        q{my $a = $ENV{CODE_ONE};},
                        '__END__',
                        '=head1 EXAMPLE',
                        q{  my $b = $ENV{POD_ONLY};},
                        '=cut',
                    )
                )
            )
        ],
        [   _env_names_in(
                _script_environment_text(
                    'bin/tool.sh',
                    join( "\n", '#!/bin/sh', '=head1 NOTPOD', 'echo $DD_ShellRaw' )
                )
            )
        ],
    ],
    [ ['CODE_ONE'], ['DD_ShellRaw'] ],
    'gate probe: another Perl script in bin loses its POD, so its '
      . '$ENV example is no unit, and a non-Perl script stays raw'
);
is_deeply(
    [ map { [ _env_names_in( _script_environment_text( $_,
        join "\n", q{my $a = $ENV{CODE_ONE};}, '__END__', q{my $b = $ENV{POD_ONLY};} ) ) ] }
        qw(app.psgi Makefile.PL) ],
    [ ['CODE_ONE'], ['CODE_ONE'] ],
    'gate probe: app.psgi and Makefile.PL lose their __END__ tail too' );

{
    my %variables;
    my @sources = @environment_sources;
    for my $source (@sources) {
        my ( $file, $text ) = @$source;
        my $shell = $file =~ /\.(?:sh|bash|zsh)\z/
          || $text =~ /\A#![^\n]*\b(?:sh|bash|zsh)\b/ ? 1 : 0;
        $variables{$_}{$file} = 1 for _env_names_in( $text, $shell );
    }
    # Internal markers and seams (set by the product for its own
    # children, never a setting), test-only overrides, and CI or
    # maintainer-script variables. Counted here, never published as
    # product settings, and never folded into the headline.
    my %excluded = map { $_ => 1 } qw(
      DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR
      DEVELOPER_DASHBOARD_DEPENDENCY_MANIFEST
      DEVELOPER_DASHBOARD_INSTALL_STACK
      DEVELOPER_DASHBOARD_LOOP_NAME
      DEVELOPER_DASHBOARD_LOOP_RUNTIME
      DEVELOPER_DASHBOARD_LOOP_STATUS
      DEVELOPER_DASHBOARD_REPO_LIB
      DEVELOPER_DASHBOARD_SKIP_SKILL_REGISTRY
      DEVELOPER_DASHBOARD_SYSTEM_MENU_SERVICE_TOKEN
      DEVELOPER_DASHBOARD_WEB_SERVICE
      DEVELOPER_DASHBOARD_WEB_SSL
      DEVELOPER_DASHBOARD_WEB_WORKERS
      DD_PRODUCT_STEWARD_CHILD
      DD_PRODUCT_STEWARD_OWNER_PID
      DD_PRODUCT_STEWARD_OWNER_STARTTIME
      DD_STATE_ROOT_USER
      DD_INSTALL_OS_OVERRIDE
      DD_INSTALL_DEBIAN_VERSION_ID
      DD_INSTALL_UBUNTU_VERSION_ID
      DD_TEST_ALPINE DD_TEST_DEBIAN_LIKE DD_TEST_FEDORA DD_TEST_OS
      HARNESS_ACTIVE COMP_WORDS words jobstates update_terminal_cwd
      DD_INSTALL_JENKINS DD_INSTALL_JENKINS_AGENT_ROOT
      DD_INSTALL_JENKINS_JAVA DD_INSTALL_JENKINS_LIST_DIR
      DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT CPAN_AUDIT_FRESH_DAYS GIT_INDEX_FILE
      D2_FONT_DIR
    );
    # COMP_WORDS is supplied by bash completion itself, never a
    # setting a user makes (self-attack, its braced array read), and
    # words is the same in zsh completion, seen once lowercase
    # braced expansions were read (Ruth round), jobstates is zsh's
    # own job table and update_terminal_cwd is macOS Terminal's,
    # tested for presence and set by nobody here.
    # D2_FONT_DIR, flagged for Ryan rather than silently dropped: the
    # maintainer diagram scripts, docs/images/diagrams.py and
    # script/draw-*.py alike, read it to find a
    # font directory, the same class as CPAN_AUDIT_FRESH_DAYS above,
    # and no wiki page or README names it. If maintainer script
    # inputs are to be published, this row comes out and Tim names it
    # in the operator reference; the stale check holds it meanwhile.
    # _PORT stood in that list under protest in the PR 562 record;
    # it is documented on master now (the local bookmark token
    # check in Web::App, set by nothing in the product), so the
    # exclusion is dropped and the gate holds the row. The code
    # question, whether it should exist at all, stays separate.
    my @stale = grep { !$variables{$_} } sort keys %excluded;
    is_deeply( \@stale, [], 'environment variables: no stale exclusion' ) or diag "@stale";
    # Named in a test of their own, no more claimed than that
    # (Ruth, D2_FONT_DIR): prove hides a passing test name exactly
    # as it hides a diag, so this does not make the exclusion loud
    # every run and the header no longer says it does. What holds
    # is mechanical: each name must still be read, the stale check
    # above fails where one goes, and the ruling on publishing
    # maintainer inputs is still owed by Ryan, named here and in
    # the header until it lands.
    ok( $variables{D2_FONT_DIR} && $variables{CPAN_AUDIT_FRESH_DAYS},
        'environment variables: maintainer exclusions standing, not '
          . 'product settings, ruling owed on publishing them: '
          . 'D2_FONT_DIR, CPAN_AUDIT_FRESH_DAYS' );
    my @units = grep { !$excluded{$_} } sort keys %variables;
    my @missing = map { "$_ (read in " . join( ', ', sort keys %{ $variables{$_} } ) . ')' }
      grep { !$corpus_code_words{$_} } @units;
    _judge( 'environment variables', scalar @units, \@missing, 123 );
}

# ---- 7. Routes -------------------------------------------------------

# Literal route comparisons in one source: $path eq '/...' in either
# quote style, comment text removed first. An empty path is a guard,
# not a route, and a literal not starting with a slash is not a
# request path. Regex routes are the named limit in the header.
sub _routes_in {
    my ($text) = @_;
    $text = _without_code_shaped_strings( _code_without_comments($text) );
    # A colon and a star are path text (Ruth Dancer): a string route
    # captures with a :token segment, a splat or a megasplat and is
    # still one literal table entry, where the alphabet this replaces
    # stopped at the colon and the closing quote never matched, so
    # get '/app/:id' stood in no denominator. The sub-delims a path
    # really takes stand here too (Ruth, route ;,!()$[]): /x;y, /x,y,
    # /x!y, /x(y), /x$y and /x[y] each stopped the alphabet, and a
    # typed token, :id[Int], counts with the brackets. An apostrophe,
    # a hash, a caret, a bar and braces stay out: the quote is the
    # literal's own delimiter and the rest are no path this product
    # or Dancer spells, named in the header. The at sign stands
    # escaped:
    # unescaped before a colon Perl reads the pair as an empty array
    # and the alphabet loses both marks without a word.
    my %routes = map { $_ => 1 } _eq_literals( $text, [qw(path request_path route_path uri)], qr/\/[\w\/.~\@:*?+%&=;,!()\$\[\]-]*/ );
    # The DancerApp literal table: a route verb at statement start
    # and its quoted slash literal, joined across whitespace, so a
    # path standing on the line after its verb, or after the method
    # list of an any route, is the same declaration a line by line
    # scan saw as a verb with no path and a path with no verb. The
    # literal must stand where the path stands, straight after the
    # verb or the method list, so a regex route stays the named
    # limit and no quoted slash in a handler is taken for a route.
    # Every verb Dancer offers stands here, options and query
    # included, and a named route, get 'review_probe' =>
    # '/review-probe' => sub, carries its name where the path would
    # otherwise stand: the name is stepped over and the literal
    # after it taken, while a named regex route still yields nothing.
    # An at sign is path text, /releases@current being its own route.
    # Percent, ampersand and equals are path text too (Ruth route
    # %&=): /files/%20name, /feed&live and /x?a=1&b=2 stopped the
    # alphabet at the mark, the closing quote never matched, and the
    # route stood in no denominator; the documented token boundary
    # carries the same marks, so a longer route credits no shorter.
    # A route name may itself start with a slash and either
    # separator may join the arguments; the optional name backtracks
    # where no literal path follows it, so an unnamed route and a
    # named regex route judge as before.
    # Statement start, not line start: a route after a semicolon or
    # a brace either way round on the same line, } get included
    # (Ruth), a comma after a method list, and an optional :id?
    # token are the same declaration, and
    # a q literal path is the same path (Ruth Dancer shape).
    # any with no method list is the same declaration, the list
    # being optional here as Dancer2 has it, and no head verb stands
    # in the list because Dancer2 offers none: its get answers get
    # and head, so a head scan would inventory a call Perl would not
    # resolve to a route.
    while ( $text =~ /(?:\A|^|[;{}])\s*(?:get|post|put|patch|del|options|query|any)\b(?:\s*\(\s*|\s+)(?:\[[^\]]*\]\s*(?:=>|,)\s*)?(?:(?:'[^']*'|"[^"]*")\s*(?:=>|,)\s*)?(?:'(\/[\w\/.~\@:*?+%&=;,!()\$\[\]-]*)'|"(\/[\w\/.~\@:*?+%&=;,!()\$\[\]-]*)"|qq?\s*[\{\(\[<~](\/[\w\/.~\@:*?+%&=;,!()\$\[\]-]*)[\}\)\]>~])/gm )
    {
        next if defined $2 && $2 =~ /(?<!\\)[\$\@][\w{]/;
        $routes{ $1 // $2 // $3 } = 1;
    }
    return sort keys %routes;
}

# A route is documented as a whole token: /ajax inside /ajax/<tail>
# alone does not name the legacy /ajax route, and /loginx names
# nothing. The boundary is the extractor's own path alphabet, tilde
# and all, so /status~legacy alone does not name /status either,
# and a slash goes on being part of the token on both sides, an at
# sign likewise, so /releases@current alone does not name /releases.
# The root route stands backticked or in C<...>, or bare only where a
# method names it directly or in the method cell before it.
sub _route_documented {
    my ( $route, $text ) = @_;
    # Route context next to the token itself, never anywhere on its
    # line (Ruth, union unfalsifiable, then Maya: context anywhere
    # on the line credited a filesystem path in a route row's
    # description cell, cache in /tmp beside a GET for another route,
    # a /tmp with routes named later in the line, and a bare slash
    # in HTTP / HTTPS or files / directories as the root). A token
    # counts where a capital method stands directly before it, where
    # the table cell before its cell is methods alone, a route cell
    # listing several routes included, or where route, endpoint or
    # redirect stands directly after it and one of those, WebSocket,
    # URL or HTTP directly before it. Every route held today has a
    # method table row in HTTP-API, the root included, checked
    # occurrence by occurrence before this landed, so no real route
    # is excused or false-redded by it. A URL or a host and port path
    # credits nothing: URLs are stripped per document and the digit
    # before the slash breaks the token, both probe-held.
    # Methods in capitals alone (self-attack: the case-blind scan
    # this replaces read "get `/tmp` cleaned", "delete `/etc` now"
    # and "options for `/x`" as route rows, English verbs all).
    my $method = qr/(?:GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS|QUERY)/;
    for my $row ( @{ _code_rows_in($text) } ) {
        my ( $segment, $line, $kind, $offset ) = @$row;
        my @tokens;
        if ( $route eq '/' ) {
            push @tokens, [ $-[0], $+[0] ]
              while $segment =~ m{(?<![\w\/.~@*+%&=-])/(?![\w\/.~@*+%&=-])}g;
        }
        else {
            push @tokens, [ $-[0], $+[0] ]
              while $segment =~ /(?<![\w\/.~@*+%&=-])(?<![\w\/][;,!()\$\[\]])\Q$route\E(?![\w\/.~@*+%&=-]|\?(?![A-Za-z_]\w*=)|:[A-Za-z_]|[;,!()\$\[\]][\w\/])/g;
        }
        for my $token (@tokens) {
            my ( $start, $end ) = ( $offset + $token->[0], $offset + $token->[1] );
            my $before = substr $line, 0, $start;
            my $after  = substr $line, $end;
            my $ticked = $before =~ /(?:`|C<)\z/ && $after =~ /\A(?:`|>)/;
            # A slash between methods is a separator, not the root.
            next if $route eq '/' && $after =~ /\A[ \t]+$method\b/;
            return 1 if $before =~ /\b$method[ \t]+(?:`|<)?\z/;
            if ( $line =~ /\A\s*\|/ ) {
                my @cells = split /\|/, $line, -1;
                my $cell  = () = $before =~ /\|/g;
                my $prior = $cell ? $cells[ $cell - 1 ] // '' : '';
                $prior =~ s/\A\s+|\s+\z//g;
                return 1
                  if $prior =~ /\A$method(?:\s*,\s*$method)*\z/
                  && ( $route ne '/' || $ticked
                    || ( $cells[$cell] // '' ) =~ /\A\s*\/\s*\z/ );
            }
            next if $route eq '/' && !$ticked;
            return 1
              if $after =~ /\A[`>)\]]*[ \t]+(?:routes?|endpoints?|redirect\w*)\b/i;
            return 1
              if $before =~
              /\b(?:routes?|endpoints?|redirect\w*|WebSocket|URLs?|HTTP)[ \t]*:?[ \t]+(?:C<|`)?\z/i;
        }
    }
    return 0;
}

is_deeply(
    [   _routes_in(
            join "\n",
            q{if ( $path eq '/probe' ) { }},
            q{if ( $path eq "/double" ) { }},
            q{if ( '/reversed' eq $path ) { }},
            q{if ( "/reversed-double" eq $path ) { }},
            q{if ( $path eq '' ) { }},
            q{# if ( $path eq '/phantom' ) { }},
            q{get '/dancer-probe' => sub { };},
            q{any [qw(get post)] => "/dancer-any" => sub { };},
            q{get qr{^/regex-dancer/(.+)$} => sub { };},
            q{if ( $path eq '/tilde~route' ) { }},
            q{if ( $path =~ m{^/regex/(.+)$} ) { }},
            'get',
            q{  '/next-line' => sub { };},
            q{any [qw(get post)] =>},
            q{  "/next-line-any" => sub { };},
            'get',
            q{  qr{^/regex-next-line/(.+)$} => sub { return '/handler-slash' };},
        )
    ],
    [   qw(/dancer-any /dancer-probe /double /next-line /next-line-any /probe
          /reversed /reversed-double /tilde~route)
    ],
    'gate probe: literal routes in either quote style or side of eq, '
      . 'a Dancer path on the line after its verb or method list '
      . 'included, and a guard, a comment, a regex route and a quoted '
      . 'slash in a handler are not units'
);
ok( !_route_documented( '/ajax', 'see `/ajax/<tail>` only' )
      && _route_documented( '/ajax', 'the `/ajax` route' )
      && !_route_documented( '/status', 'only `/status~legacy` here' )
      && _route_documented( '/status~legacy', 'the `/status~legacy` route' )
      && !_route_documented( '/status', 'only `/old~/status` here' )
      && !_route_documented( '/', 'a/b and -c/--create' )
      && _route_documented( '/', 'a saved index makes `/` redirect' ),
    'gate probe: a route needs its whole token, tilde and all, and '
      . 'the root its ticks' );

is_deeply(
    [   _routes_in(
            join "\n",
            q{get '/releases@current' => sub { };},
            q{if ( $path eq '/eq@route' ) { }},
            q{options '/options-probe' => sub { };},
            q{query '/query-probe' => sub { };},
            q{options qr{^/regex-options/(.+)$} => sub { };},
            q{query qr{^/regex-query/(.+)$} => sub { };},
            q{get 'review_probe' => '/review-probe' => sub { };},
            q{get 'named_regex' => qr{^/named-regex/(.+)$} => sub { };},
            q{get '/display-name' => '/named-path' => sub { };},
            q{get 'comma_probe', '/comma-path', sub { };},
            q{if ( $path eq "/eq@interpolated" ) { }},
            q{get "/dancer@interpolated" => sub { };},
        )
    ],
    [qw(/comma-path /eq@route /named-path /options-probe /query-probe /releases@current /review-probe)],
    'gate probe: an at sign is path text, the options and query verbs '
      . 'and a named literal route are enumerated, and a regex route '
      . 'in any of those shapes is no unit'
);
ok( !_route_documented( '/releases', 'only `/releases@current` here' )
      && _route_documented( '/releases@current', 'the `/releases@current` route' ),
    'gate probe: an at sign is part of the route token, so a longer '
      . 'route discharges no shorter one' );

is_deeply(
    [   _routes_in(
            q{setup(); get '/same-line' => sub { }; if ($x) { post q{/q-route} => sub { }; } }
              . q{if ( $path eq q{/q-eq} ) { }} )
    ],
    [qw(/q-eq /q-route /same-line)],
    'gate probe: a Dancer route after a semicolon or a brace and a '
      . 'q literal route in either shape are enumerated'
);

is_deeply(
    [   _routes_in(
            join "\n",
            q{get '/app/:id' => sub { };},
            q{post '/app/:id/action/:verb' => sub { };},
            q{get '/files/*' => sub { };},
            q{get '/deep/**' => sub { };},
            q{any '/any-no-list' => sub { };},
            q{any '/any-token/:id' => sub { };},
            q{if ( $path eq '/literal:colon' ) { }},
            q{get '/typed/:id[Int]' => sub { };},
        )
    ],
    [   '/any-no-list', '/any-token/:id', '/app/:id', '/app/:id/action/:verb',
        '/deep/**', '/files/*', '/literal:colon', '/typed/:id[Int]'
    ],
    'gate probe: a Dancer token, splat and megasplat string route and '
      . 'any with no method list and a typed token are enumerated'
);
ok( _route_documented( '/app/:id', 'the `/app/:id` route' )
      && !_route_documented( '/app/:id', 'only `/app/:identity` here' )
      && !_route_documented( '/files/*', 'only `/files/**` here' )
      && _route_documented( '/files/*', 'the `/files/*` route' )
      && _route_documented( '/login', '    GET /login: does the sign in' ),
    'gate probe: a token or splat route needs its whole token, and a '
      . 'sentence colon after a route still names it' );

ok( !_route_documented( '/gate-bare', 'the /gate-bare path in prose, and /tmp/gate' )
      && !_route_documented( '/tmp', 'under /tmp in prose' )
      && _route_documented( '/gate-bare', 'the `/gate-bare` route' )
      && _route_documented( '/gate-pod', 'the C</gate-pod> route answers' )
      && _route_documented( '/gate-fenced', "```\nGET /gate-fenced\n```" )
      && _route_documented( '/gate-item', '=item GET /gate-item' ),
    'gate probe: a bare prose path credits no route, and a '
      . 'backticked, C<...>, fenced and item route counts' );

ok( !_route_documented( '/tmp', 'cache lives in `/tmp` on Linux' )
      && !_route_documented( '/tmp', "# Cleaning /tmp\n" )
      && !_route_documented( '/etc', "```\nls /etc\n```" )
      && !_route_documented( '/', 'the root `/` of the disk' )
      && !_route_documented( '/login',
            _without_doc_comments('the `https://x.invalid/login` route') )
      && !_route_documented( '/login', 'the `localhost:1234/login` route' )
      && !_route_documented( '/api', 'the `/api/x` route' )
      && !_route_documented( '/api/x', 'the `/api` and `/x` routes' )
      && !( grep { _route_documented( '/gate-next', $_ ) }
            ( "```\nunclosed fence\n", "/gate-next route in the next page prose\n```\n" ) )
      && _route_documented( '/gate-table', '| GET | /gate-table | answers |' )
      && _route_documented( '/gate-tilde', "~~~\nGET /gate-tilde\n~~~" )
      && _route_documented( '/gate-query', '`GET /gate-query?next=1`' )
      && _route_documented( '/', '| GET, POST | `/` | the editor |' ),
    'gate probe: a filesystem path in ticks, a heading or a shell '
      . 'fence, the disk root, a URL, a host and port, a longer '
      . 'route, joined segments and an unclosed fence in another '
      . 'document credit no route, and a bare method table row, a '
      . 'tilde fence, a query string and the root method row count' );

{
    # Every module, not the two route files alone (Ruth two-file
    # scope), with a named floor per route file: App alone was the
    # whole union and DancerApp a subset, so its scanner could die
    # and the union floor still pass.
    my %route_floors = (
        'lib/Developer/Dashboard/Web/App.pm'       => 15,
        'lib/Developer/Dashboard/Web/DancerApp.pm' => 12,
    );
    for my $file ( sort keys %route_floors ) {
        my $count = () = _routes_in( $module_parts{ _path($file) }{code} );
        _floor( "routes $file", $count, $route_floors{$file} );
    }
    my %seen;
    my @routes = grep { !$seen{$_}++ }
      map { _routes_in( $module_parts{$_}{code} ) } @modules;
    my @missing = grep { my $r = $_; !grep { _route_documented( $r, $_ ) } @corpus_documents } @routes;
    _judge( 'routes', scalar @routes, \@missing, 15 );
}

# ---- 8. Underscore exported names ------------------------------------

# Underscore literals in @EXPORT and @EXPORT_OK assignments in one
# source: qw lists in any paired delimiter, and quoted names in a
# parenthesised list. Comment text is removed first. An array
# reference re-export carries no literal and yields nothing here.
sub _underscore_exports_in {
    my ($text) = @_;
    $text = _without_code_shaped_strings( _code_without_comments($text) );
    my %names;
    my $take = sub {
        my ($name) = @_;
        $name =~ s/\A&//;    # qw(&run) exports run (Ruth)
        $names{$name} = 1 if $name =~ /\A[A-Za-z_]\w*\z/;
    };
    # One export statement at a time: an assignment or a push or
    # unshift, up to its semicolon, so a mixed list (quoted names,
    # a qw inside the parentheses, another module's array) and a
    # later push are judged alike, and __cmdx counts, a double
    # underscore being as exported as a single one.
    # Parenthesised as much as bare (Ruth): push(@EXPORT_OK, ...) and
    # unshift( @EXPORT, ... ) export the same names push @EXPORT_OK
    # does, and the whitespace the scan required after the verb let
    # both past.
    # A tag by its key and a push into a tag are exports too (Ruth):
    # $EXPORT_TAGS{all} = [qw(_x)] and push @{$EXPORT_TAGS{all}},
    # '_y' stood in no denominator where the whole-hash assignment
    # alone was read.
    while ( $text =~ /(?:[\@%]EXPORT(?:_OK|_TAGS)?\s*=(?![=>~])|[\$\@]EXPORT(?:_OK)?\s*\[[^\]]*\]\s*=(?![=>~])|\$EXPORT_TAGS\s*\{[^{}]*\}\s*(?:\|\|=|\/\/=|=(?![=>~]))|(?:push|unshift|splice)\s*\(?\s*(?:\@EXPORT(?:_OK)?\b|\@\{\s*\$EXPORT_TAGS\s*\{[^{}]*\}\s*\})\s*,?)/g ) {
        my $rest = substr $text, pos($text);
        my ($statement) = $rest =~ /\A([^;]*);/s;
        $statement //= $rest;
        while ( $statement =~ /\bqw\s*[\(\{\[\<\/!|#~](.*?)[\)\}\]\>\/!|#~]/gs ) {
            $take->($_) for split ' ', $1;
        }
        $statement =~ s/\bqw\s*[\(\{\[\<\/!|#~].*?[\)\}\]\>\/!|#~]//gs;
        # A quoted EXPORT_TAGS key is a tag, not an exported name.
        $statement =~ s/['"][A-Za-z_]\w*['"]\s*=>//g;
        $take->( $1 // $2 ) while $statement =~ /'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"/g;
        $take->($1) while $statement =~ /\bqq?\s*[\{\(\[<~]([A-Za-z_]\w*)[\}\)\]>~]/g;
    }
    return sort keys %names;
}

is_deeply(
    [   _underscore_exports_in(
            join "\n",
            q{our @EXPORT_OK = qw(run _probe_one _probe_two);},
            q{our @EXPORT = ( 'd2', '_quoted', @Other::EXPORT );},
            q{our @EXPORT_OK = @EXPORT;},
            q{# our @EXPORT_OK = qw(_phantom);},
            q{use Other qw(_imported_not_exported);},
            q{our @EXPORT = qw(zip __double_underscore);},
            q{push @EXPORT_OK, qw(_pushed), '_pushed_quoted';},
            q{push(@EXPORT_OK, qw(_paren_pushed));},
            q{unshift( @EXPORT, '_paren_unshifted' );},
            q{push ( @EXPORT_OK, qw(_spaced_paren) );},
            q{our @EXPORT_OK = ( qw(_mixed_qw), "_mixed_double", @Other::EXPORT );},
        )
    ],
    [   qw(__double_underscore _mixed_double _mixed_qw _paren_pushed _paren_unshifted
          _probe_one _probe_two _pushed _pushed_quoted _quoted _spaced_paren d2 run zip)
    ],
    'gate probe: underscore qw and quoted export literals are '
      . 'enumerated, and a re-export, a comment and an import are not'
);

{
    my ( @missing, $units );
    $units = 0;
    for my $path (@modules) {
        my ( $code, $pod ) = @{ $module_parts{$path} }{qw(code pod)};
        for my $name ( _underscore_exports_in($code) ) {
            $units++;
            push @missing, "$name (" . _relative($path) . ')'
              if !_sub_documented( $name, $pod );
        }
    }
    _judge( 'exported names', $units, [ sort @missing ], 150 );
}

# ---- 9. Documentation images -----------------------------------------

# docs/images, held (Ruth, docs/images unseen): no face read the
# directory at all, so an image could be deleted under its page, or
# landed and referenced nowhere, and the gate passed a page with a
# hole in it. The references are read raw, because the corpus strips
# the URLs they stand in, from the same published set the corpus
# takes, INVENTORY excepted: an image named only in the coverage
# record is on no page a user reads. Pictures themselves, whether a
# screenshot still shows the product, stay the hostile read's.
sub _image_verdict {
    my ( $on_disk, $texts ) = @_;
    my %disk = map { $_ => 1 } @$on_disk;
    my %referenced;
    for my $text (@$texts) {
        # A comment is on no page, and a reference is a reference in
        # any spelling a page really uses (Ruth, images corpus): a
        # raw docs/images URL, a relative ../images or images path
        # in markdown or an img src, a subfolder, a dotted name and
        # an uppercase extension each left a published image looking
        # orphaned, or a gone one unseen, the literal docs/images
        # and one flat lowercase name standing here alone.
        $text =~ s/<!--.*?-->//gs;
        # The whole filename and nothing past it (Ruth, image
        # boundary): a retina a@2x.png, a dotted folder v1.2/d.png
        # and a %20 space were orphaned, a.pngx and a.png.bak
        # credited a.png, and bmp, avif and ico stood unseen and
        # unnamed. The extensions here and on disk below are one
        # list in two places, kept alike.
        while ( $text =~ m{(?<![\w-])(?:docs/)?images/([A-Za-z0-9_@%-]+(?:[.\/][A-Za-z0-9_@%-]+)*\.(?:png|svg|jpe?g|gif|webp|bmp|avif|ico|apng|tiff?))(?![\w@%~-]|\.[A-Za-z0-9])}gi ) {
            my $name = $1;
            $name =~ s/%20/ /gi;
            $referenced{$name} = 1;
        }
    }
    my @missing = (
        ( map { "$_ is referenced and not on disk" } grep { !$disk{$_} } sort keys %referenced ),
        ( map { "$_ is on disk and referenced on no published page" }
              grep { !$referenced{$_} } sort keys %disk ),
    );
    return \@missing;
}

{
    my @images = map { my $r = _relative($_); $r =~ s{\Adocs/images/}{}; $r }
      _files_under( 'docs/images', qr/\.(?:png|svg|jpe?g|gif|webp|bmp|avif|ico|apng|tiff?)\z/i );
    my @published = (
        (   map { _slurp($_) }
              grep { _is_wiki_template( _relative($_) ) }
              _files_under( 'docs/wiki', qr/\.md\z/ ) ),
        ( map { _slurp($_) } _files_under( 'lib', qr/\.pod\z/ ) ),
        ( map { _slurp($_) } @modules ),
        _slurp( _path('bin/d2') ), _slurp( _path('README.md') ),
        # The root security page and the README header source are
        # published text too (Ruth, images corpus); the coverage
        # records and INVENTORY stay out, as above. docs/assets is
        # no part of this face: the banner and the unreferenced logo
        # are excluded by name in the pictures record, and folding
        # them in would red a ruling already made there.
        ( map { -f _path($_) ? _slurp( _path($_) ) : () }
              qw(SECURITY.md docs/readme-header.md) ),
    );
    _judge( 'documentation images', scalar @images,
        _image_verdict( \@images, \@published ), 41 );
}

# ---- Ruth round probes (18 Dec 2026) --------------------------------

{
    my $fixture = join "\n",
      'package Probe::Strings;',
      q{my $a = q{; sub string_phantom { 1 }};},
      q~my $b = '; sub quoted_phantom { 1 }';~,
      q{my $c = $x =~ /; sub pattern_phantom/;},
      'sub real_after_strings { return 1 }',
      '';
    is_deeply(
        [ [ map { $_->[1] } _public_subs($fixture) ],
          _declares_sub( "# sub DESTROY { }\nmy \$x = q{; sub DESTROY { }};\n", 'DESTROY' ),
          _declares_sub( "sub DESTROY { return 1 }\n", 'DESTROY' ) ],
        [ ['real_after_strings'], 0, 1 ],
        'gate probe: a sub spelled in a string or a pattern is no '
          . 'unit, the real declaration after them is, and DESTROY is '
          . 'held to a declaration, never comment or string text' );

    is_deeply(
        [ _runtime_scopes_in(
            join( "\n",
                'sub _run_log_command {',
                q{    die if $scope !~ /\A(?:all|web)\z/;},
                q{    die if $mode !~ /\A(?:fast|slow)\z/;},
                q{    $scope = shift @argv if $argv[0] =~ /\A(?:collector)\z/;},
                '}' ),
            '_run_log_command' ) ],
        [qw(all collector web)],
        'gate probe: a scope alternation is tied to $scope or the '
          . 'leading argv word, and a $mode alternation is no scope' );

    is_deeply(
        [ sort keys %{
            _option_names_in(
                _core_preamble_from(
                    join "\n",
                    q{GetOptionsFromArray( \@argv, 'preamble-only=s' => \$a );},
                    q{if ( $cmd eq 'alpha' ) { GetOptionsFromArray( \@argv, 'section-only=s' => \$b ); }},
                ) )
          },
          sort keys %{
            _option_names_in(
                q{GetOptions( 'help|h|?' => \$h, '?|gate-q' => \$g, q~tilde-spec=s~ => \$t, 'bin-only=s' => \$b );} )
          },
        ],
        [qw(--bin-only --gate-q --help --preamble-only --tilde-spec -? -h)],
        'gate probe: a core preamble GetOptions stands in no section '
          . 'and is taken alone, and a |? alias either way round and '
          . 'a q~ specification are enumerated' );
    ok( _options_named_in('the `-?` spelling')->{'-?'}
          && !_options_named_in('what -? in prose')->{'-?'},
        'gate probe: -? counts in code context and not in prose' );

    is_deeply(
        [ [ _manual_options_in(
                join( "\n",
                    q{if ( $arg =~ /\A--name=(.*)\z/s ) { }},
                    q{if ( $a =~ /\A--(?:addon|mode)=/ ) { }},
                    q{if ( $a =~ /^-p./ ) { }},
                    q{if ( $a =~ /\A--([A-Za-z][A-Za-z0-9_-]*)\z/ ) { }},
                    q{my %t = map { $_ => 1 } qw(-f --file --index);},
                    q{my @c = qw(compose.yml -f);},
                ),
                1 ) ],
          [ _manual_options_in(q{my %OPTIONS = ( ask => [qw(--catalogue-only)] );}) ],
        ],
        [ [qw(--addon --file --index --mode --name -f -p)], [] ],
        'gate probe: a --name= regex, an anchored alternation, an '
          . 'attached short and an option table are enumerated, a '
          . 'generic capture and a mixed qw are not, and catalogue '
          . 'tables are never units' );

    is_deeply(
        [ sort keys %{
            _ps1_options_in(
                join "\n",
                q{static const char *const names[] = { "jobs", /* "gate-commented", */ "loud" };},
                'static int opt_name_kind(const char *name) {',
                q{    if (strcmp(name, "loud") == 0) {},
                q{        return 3;},
                q{    }},
                q{    if (strcmp(name, "next-line") == 0)},
                q{        return 3;},
                q{    // if (strcmp(name, "gate-ghost") == 0) return 3;},
                q{    if (strcmp(name, "plain") == 0) return 1;},
                '}',
            )
          } ],
        [qw(--jobs --loud --next-line --no-loud --no-next-line --plain)],
        'gate probe: a ps1 boolean whose return 3 stands braced or '
          . 'on the next line owes its negation, and C comments '
          . 'enumerate no option' );

    is_deeply(
        [ _configuration_keys_in(
            join "\n",
            q{my $a = $cfg->{web}{q{deep_q_key}};},
            q{my @b = @{$cfg}{'comma_one', "comma_two"};},
            q{$cfg = load_it() // { fallback_key => 1 };},
            q{$settings = $other || { or_fallback_key => 1 };},
        ) ],
        [qw(comma_one comma_two deep_q_key fallback_key or_fallback_key web)],
        'gate probe: a deep q subscript, a comma slice and an '
          . 'assigned defined-or or or fallback literal are enumerated' );

    is_deeply(
        [ _env_names_in(
            join "\n",
            q{$Env:GATE_CASE_ONE; ${env:GATE_BRACED_PS}; $ENV:GATE_UPPER_PS},
            q{my $a = $ENV {GATE_SPACED}; local $ENV{GATE_LOCAL_SCALAR} = 1;},
            q{local %ENV = ( %ENV, GATE_LOCAL_HASH => 1 );},
            q{sub _skill_env { return ( SKILL_TOKEN_PROBE => 1, lower => 2 ); }},
            q{echo ${GATE_BRACED_PLAIN} ${GATE_LOCAL_SHELL}},
            q{GATE_LOCAL_SHELL=1},
            q{export GATE_EXPORTED GATE_LOCAL_SHELL},
            q{$env = $other // { GATE_ENV_FALLBACK => 1 };},
        ) ],
        [   qw(GATE_BRACED_PLAIN GATE_BRACED_PS GATE_CASE_ONE GATE_ENV_FALLBACK
              GATE_EXPORTED GATE_LOCAL_HASH GATE_LOCAL_SCALAR GATE_LOCAL_SHELL
              GATE_SPACED GATE_UPPER_PS SKILL_TOKEN_PROBE)
        ],
        'gate probe: PowerShell in any case and braced, a spaced '
          . '$ENV, local $ENV and %ENV, a plain skill env key, a '
          . 'plain braced read, a bare export and an env fallback are '
          . 'units, a two-step export of a shell local included' );

    require File::Temp;
    require Encode;
    my ( $fh, $path ) = File::Temp::tempfile( UNLINK => 1 );
    binmode $fh, ':raw';
    print {$fh} "\xFF\xFE" . Encode::encode( 'UTF-16LE', '$env:GATE_UTF16' . "\n" );
    close $fh;
    is_deeply( [ _env_names_in( _slurp($path) ) ], ['GATE_UTF16'],
        'gate probe: a UTF-16 PowerShell source is decoded by its '
          . 'mark, not scanned as garbage' );

    is_deeply(
        [ _routes_in(
            join "\n",
            q{sub setup { return 1 } get '/after-close' => sub { };},
            q{any [qw(get post)], '/comma-list', sub { };},
            q{get '/app/:id?' => sub { };},
            q{get '/app/:id?/edit' => sub { };},
        ) ],
        [ '/after-close', '/app/:id?', '/app/:id?/edit', '/comma-list' ],
        'gate probe: a route after a closing brace, a comma method '
          . 'list and an optional token are enumerated' );
    ok( _route_documented( '/app/:id?', 'the `/app/:id?` route' )
          && !_route_documented( '/app/:id', 'the `/app/:id?` route' ),
        'gate probe: an optional token route needs its whole token' );

    is_deeply(
        [ _underscore_exports_in(
            join "\n",
            q{our @EXPORT_OK = qw(&ampersand_probe &_amp_underscore plain_probe);},
            q{our %EXPORT_TAGS = ( all => [qw(tagged_probe _tagged_under)], 'quoted' => ['quoted_tagged'] );},
        ) ],
        [qw(_amp_underscore _tagged_under ampersand_probe plain_probe quoted_tagged tagged_probe)],
        'gate probe: qw(&name) and EXPORT_TAGS names are enumerated, '
          . 'and a tag key is no exported name' );
}

# ---- Self-attack probes (18 Dec 2026, Priya seat as Ruth) -----------
# Every shape below was planted as a mutation first and escaped or
# credited before its fix; the cells hold the fixes. Named limits
# this round leaves, in the header: a combined manual short group,
# an env sub implicit return, a Usage row for an unlisted tool, and
# a configuration key named in prose alone.
{
    is_deeply(
        [ [ map { $_->[1] } _public_subs(
                "package P;\n*glob_probe = sub {1};\n*alias_probe = \\&_x;\n"
                  . "my sub lexical_probe {1}\n*Other::Pkg::foreign = sub {1};\n"
                  . "class C { method meth_probe {} }\nasync sub async_probe {}\n" ) ],
          _sub_documented( 'gatefoo', "The gatefoo (internal helper) runs.\n" ),
          _sub_documented( 'gatefoo', "gatefoo() and gatefoo () run.\n" ) ],
        [ [qw(glob_probe alias_probe meth_probe async_probe)], 0, 1 ],
        'gate probe: a glob installed sub, a class method and an async '
          . 'sub are units, a lexical sub and a qualified glob are not, '
          . 'and a prose parenthetical credits no sub' );

    is_deeply(
        [ [ _actions_in( q{die if $action ne 'only_probe';}, ['action'] ) ],
          [ map { $_->{command} } _core_sections_from( join "\n",
                q{if ( $cmd eq 'alpha' || $cmd eq 'beta' ) { $action eq 'one' }},
                q~} elsif ( $cmd eq 'gamma' ) { }~,
                "elsif (\n \$cmd eq 'delta'\n) { }" ) ],
          [ _argv_actions_in( q{if ( ($argv[0] // '') eq 'paren_probe' ) {} if ($argv[ 0 ] eq 'spaced_probe') {} if ($ARGV[0] eq 'upper_probe') {}} ) ],
          [ _runtime_scopes_in( "sub _run_log_command {\n die if \$scope !~ /\\A(all|cap_probe)\\z/;\n die if \$scope !~ m{\\A(?:all|m_probe)\\z};\n}\n", '_run_log_command' ) ],
          [ _helper_names_in("sub helper_names {\n return (q{qcmd_probe}, 'plaincmd');\n}\n") ],
          [ sort keys %{ _helper_aliases_in("sub helper_aliases { return {\n qalias => q{alpha}, real => 'alpha' };\n}\n") } ],
          _command_documented( 'beta',
              _help_catalogue_text(q~my %COMMANDS = ( a => { usage => 'd2 alpha' . ' d2 beta' } );~) ) ],
        [ ['only_probe'], [qw(alpha beta gamma delta)],
          [qw(paren_probe spaced_probe upper_probe)], [qw(all cap_probe m_probe)],
          [qw(qcmd_probe plaincmd)], [qw(qalias real)], 1 ],
        'gate probe: a ne guard, a shared, brace led and line split '
          . 'core section, a parenthesised, spaced and @ARGV leading '
          . 'word, a capturing and an m scope alternation, q command '
          . 'and alias literals and a concatenated Help field count' );

    is_deeply(
        [ [ sort keys %{ _option_names_in(
                q{GetOptions 'noparen=s' => \$x or die; $p->getoptions( 'objectopt=s' => \$y ); }
                  . q{$p->getoptionsfromarray( \@a, 'objectarr=s' => \$z ); GetOptions( 'v!' => \$v, 'w|wide!' => \$w );} ) } ],
          [ _manual_options_in( join( "\n",
                q{$a eq '-?'}, q{$a =~ /\A--(capone|captwo)\z/},
                q{$a =~ /\A--wordbound\b/}, q{$a =~ /\A--paren(?:=|\z)/},
                q{my %t = map {$_=>1} qw(-h -? --tablehelp);} ), 1 ) ],
          [ sort keys %{ _ps1_options_in( join "\n",
                q{static const char *const names[] = { "jobs" };},
                'static int opt_name_kind(const char *name) {',
                q{ if (strcmp("rev_probe", name)==0) return 3;},
                q{ if (strncmp(name, "strn_probe", 4)==0) return 3;},
                q{ return strcmp(name,"tern_probe")==0 ? 3 : 0;}, '}' ) } ],
          [ sort keys %{ _options_named_in("```css\n:root {\n--gate-cssvar: red;\n}\n```\n") } ] ],
        [ [qw(--no-wide --noparen --nov --now --objectarr --objectopt --wide -v -w)],
          [qw(--capone --captwo --paren --tablehelp --wordbound -? -h)],
          [qw(--jobs --no-rev_probe --no-strn_probe --no-tern_probe --rev_probe --strn_probe --tern_probe)],
          [] ],
        'gate probe: a parenthesis free and a parser object GetOptions, '
          . 'a short boolean negation, a manual -?, a capturing, word '
          . 'bound and parenthesised regex option, a reversed, strncmp '
          . 'and ternary ps1 boolean count, and a css fence credits none' );

    is_deeply(
        [ [ _configuration_keys_in( join "\n",
                q{$cfg{web}{plain_deep};}, q{my @a = @{$cfg->{web}}{qw(deep_slice)};},
                q{$self->config->{accessor_key};}, q{$cfg = +{ plus_key => 1 };} ) ],
          [ _env_names_in( join "\n",
                q{echo ${GATE_SUB:0:1} ${GATE_UP^^}}, q{echo ${#GATE_LEN}},
                q{echo ${GATE_HASH#x}}, q{export DD_SHELL_SET=1},
                q{DD_PREFIX_SET=1 d2 log},
                q{[Environment]::SetEnvironmentVariable("DD_PS_SET","1")},
                q{x = "DD_PY_IN" in os.environ}, q{$child_env->{DD_ARROW_ENV}=1;},
                q{my @c=('exec','-e','GATE_DOCKER=1','--env','GATE_DOCKER_TWO=2');},
                q{delete @ENV{ qw (GATE_SPACED_QW) };} ) ] ],
        [ [qw(accessor_key deep_slice plain_deep plus_key web)],
          [qw(DD_ARROW_ENV DD_PREFIX_SET DD_PS_SET DD_PY_IN DD_SHELL_SET
              GATE_DOCKER GATE_DOCKER_TWO GATE_HASH GATE_LEN GATE_SPACED_QW
              GATE_SUB GATE_UP)] ],
        'gate probe: a plain deep, section slice, accessor and plus '
          . 'configuration key, and a shell expansion past its operator, '
          . 'a product name set or prefixed, SetEnvironmentVariable, a '
          . 'Python membership test, an env arrow write, a container '
          . 'setting and a spaced qw slice are units' );

    is_deeply(
        [ [ _routes_in( join "\n",
                q{if ($request_path eq '/req-probe'){}}, q{if ($uri eq '/uri-probe'){}},
                q{if ($path eq '/plus+v2'){}}, q{if ($path ne '/ne-probe'){}},
                q{get '/dancer+probe' => sub {};} ) ],
          _route_documented( '/tmp', 'get `/tmp` cleaned up' ),
          _route_documented( '/etc', 'delete `/etc` now' ),
          _route_documented( '/real', '| GET | /real | x |' ),
          [ _underscore_exports_in(
                q{our @EXPORT_OK = (q{_q_export}, '_plain_export'); splice @EXPORT_OK, @EXPORT_OK, 0, '_splice_export';} ) ] ],
        [ [ '/dancer+probe', '/ne-probe', '/plus+v2', '/req-probe', '/uri-probe' ],
          0, 0, 1, [qw(_plain_export _q_export _splice_export)] ],
        'gate probe: a request_path, uri, plus and ne route and a q and '
          . 'spliced export are units, and an English get or delete '
          . 'credits no route where a capital method row does' );
}

# ---- Ruth round after that probes (18 Dec 2026, head 1384ca8ad) -----
# Every shape below escaped, credited or false-redded at that head;
# the cells hold the fixes item by item.
{
    is_deeply(
        [ [ _actions_in(
                join( "\n",
                    q{my $a = q{ $action eq 'string_phantom' };},
                    q~my $b = '$action eq "quoted_phantom"';~,
                    q{if ( $action eq 'real_probe' ) { }},
                    q{if ( $action eq q:colon_probe: ) { }},
                ),
                ['action'] ) ],
          [ sort keys %{
                _option_names_in(
                    q{my $x = q{ GetOptions('phantom-opt=s' => $p) }; }
                      . q{GetOptions( q:colon-spec=s:, 'real-opt=s' => $r );} ) } ],
          [ _configuration_keys_in(
                q{my $a = q{ $cfg->{string_key} }; my $b = '$cfg->{quoted_key}';}
                  . q{ my $c = $cfg->{real_key}; my $d = "$cfg->{interp_key} here";} ) ],
          [ _routes_in(
                join "\n",
                q{my $a = q{ get '/string-route' => sub { } };},
                q{get '/real-route' => sub { };},
                q{get q:/colon-route: => sub { };},
            ) ],
          [ _underscore_exports_in(
                q{my $a = q{ our @EXPORT_OK = qw(_string_export) }; }
                  . q{our @EXPORT_OK = qw:_colon_export _real_export:;} ) ],
          [ _env_names_in( q{my $a = '$ENV{GATE_STRING_PHANTOM}'; my $b = $ENV{GATE_REAL_ENV};} ) ],
          [ _helper_names_in("sub helper_names {\n return qw:coloncmd othercmd:, q:qcolon:;\n}\n") ],
          [ map { $_->[1] } _public_subs(
                "package P;\nmy \$a = q:; sub colon_phantom {1}:;\nsub colon_real {1}\n") ] ],
        [ [qw(colon_probe real_probe)], [qw(--colon-spec --real-opt)],
          [qw(interp_key real_key)], [qw(/colon-route /real-route)],
          [qw(_colon_export _real_export)], ['GATE_REAL_ENV'],
          [qw(coloncmd othercmd qcolon)], ['colon_real'] ],
        'gate probe: a unit spelled in a code-shaped string is no unit '
          . 'on the action, option, configuration, route, export or '
          . 'environment face, an interpolated read is real, and a q: '
          . 'or qw: unit counts in each spelling while a q: phantom '
          . 'defines no sub' );

    is_deeply(
        [ [ _env_names_in(
                join "\n",
                '<#',
                '  $env:GATE_PS_BLOCK_PHANTOM',
                '  $ENV{GATE_PS_BLOCK_TWO}',
                '#>',
                'echo $env:GATE_PS_REAL',
                '<# $env:GATE_PS_INLINE_PHANTOM #> echo $env:GATE_PS_AFTER',
            ) ],
          [ _env_names_in(
                join "\n",
                'echo ${gate_lower:-} ${Gate_Mixed#x} ${#gate_len} ${gate_sub:0:1}',
                'local_lower=1; echo ${local_lower:-}',
                'echo ${env:GATE_SCOPE_PS} # ${gate_comment_phantom:-}',
            ) ],
          [ _env_names_in( 'echo ${gate_plain_lower} ${Gate_Plain_Mixed}', 1 ) ],
          [ _env_names_in('my $x = ${gate_plain_lower}; system "--showformat=${Status}";') ] ],
        [ [qw(GATE_PS_AFTER GATE_PS_REAL)],
          [qw(GATE_SCOPE_PS Gate_Mixed gate_len gate_lower gate_sub)],
          [qw(Gate_Plain_Mixed gate_plain_lower)], [] ],
        'gate probe: a PowerShell block comment enumerates nothing '
          . 'over lines or inline, a lowercase or mixed shell expansion '
          . 'counts whole and its local does not, a plain lowercase '
          . 'read counts in a shell source, and a Perl scalar and a '
          . 'dpkg field are no environment' );

    is_deeply(
        [ _env_names_in(
            join "\n",
            'setup() { local gate_local; gate_after_brace=1; }',
            'x=1; gate_after_semi=2 && gate_after_and=3',
            'if gate_in_if=$(cmd); then gate_in_then=1; fi',
            'for gate_for in a b; do :; done',
            'while IFS= read -r gate_read gate_read_two; do :; done',
            'select gate_select in a; do :; done',
            'getopts "ab" gate_opt; printf -v gate_printf x; mapfile -t gate_map',
            'gate_append+=1; gate_array=(1 2); gate_indexed[0]=1',
            'gate_one=1 gate_two=2 cmd; declare -a gate_declared; readonly gate_ro=1',
            'echo ${gate_local:-} ${gate_after_brace:-} ${gate_after_semi:-}',
            'echo ${gate_after_and:-} ${gate_in_if:-} ${gate_in_then:-} ${gate_for:-}',
            'echo ${gate_read:-} ${gate_read_two:-} ${gate_select:-} ${gate_opt:-}',
            'echo ${gate_printf:-} ${gate_map:-} ${gate_append:-} ${gate_array:-}',
            'echo ${gate_indexed:-} ${gate_one:-} ${gate_two:-} ${gate_declared:-}',
            'echo ${gate_ro:-} ${gate_inherited:-}',
        ) ],
        ['gate_inherited'],
        'gate probe: a shell local is a local however it is set, after '
          . 'a brace, separator or keyword, by for, read, select, '
          . 'getopts, printf -v or mapfile, appended, arrayed, indexed, '
          . 'declared or set beside another assignment, and the '
          . 'inherited name beside them still counts' );

    is_deeply(
        [ [ _env_names_in(
                join "\n",
                'export GATE_WITH_VALUE=1',
                'export GATE_BARE_ONE GATE_SECOND=2 GATE_BARE_TWO',
                'x=1; export GATE_AFTER_SEMI=3',
                'declare -x GATE_DECLARE_X=4',
                'typeset -x GATE_TYPESET_X',
                'declare -rx GATE_DECLARE_RX=5',
                'export -f gate_function',
                'export -n GATE_UNEXPORTED',
                'gate_own=1; export gate_own',
            ) ],
          [ _underscore_exports_in(
                q{$EXPORT_OK[0] = '_indexed_export'; @EXPORT_OK[1,2] = qw(_slice_export);} ) ] ],
        [ [ qw(GATE_AFTER_SEMI GATE_BARE_ONE GATE_BARE_TWO GATE_DECLARE_RX
              GATE_DECLARE_X GATE_SECOND GATE_TYPESET_X GATE_WITH_VALUE gate_own) ],
          [qw(_indexed_export _slice_export)] ],
        'gate probe: an export with a value, several to a statement, '
          . 'after a separator, declare or typeset with an x flag and '
          . 'a two-step export of an own local are units, a function '
          . 'and an unexport are not, and an indexed or sliced Perl '
          . 'export counts' );

    is_deeply(
        [ [ _manual_options_in(
                join( "\n",
                    q{next if $argv[$idx] ne '-b' && $argv[$idx] ne '--branch';},
                    q{my %t = map { $_ => 1 } qw(-- --file -f --out=);},
                    q{my %u = map { $_ => 1 } qw(- --stdin-probe);},
                    q{my @c = qw(compose.yml --not-a-table);},
                ),
                1 ) ],
          [ _configuration_keys_in(
                join "\n",
                    q{my $a = ( $cfg->{web} // {} )->{inner_fallback_key};},
                    q{my $b = $cfg->{ $k // 'subscript_fallback' };},
                    q{$cfg = $x ? $y : { ternary_key => 1 };},
                    'sub save_global_web_settings {',
                    q{    $result->{write_only_key} = $args{write_only_key};},
                    q{    $cfg->{web}{$key} = $result->{$key};},
                    '}',
                    q{$c->save_global_web_settings( call_site_key => 1 );},
            ) ],
          [ _routes_in(
                join "\n",
                q{if ( $path eq '/files/%20name' ) { }},
                q{get '/feed&live' => sub { };},
                q{if ( $path eq '/x?a=1&b=2' ) { }},
            ) ] ],
        [ [qw(--branch --file --out --stdin-probe -b -f)],
          [ qw(call_site_key inner_fallback_key subscript_fallback
              ternary_key web write_only_key) ],
          [qw(/feed&live /files/%20name /x?a=1&b=2)] ],
        'gate probe: a ne manual guard and a qw table carrying a bare '
          . '-- or - and a --name= entry, an inner, subscript and '
          . 'ternary configuration fallback and a write-only web '
          . 'setting in its sub or at its call, and a percent, '
          . 'ampersand and equals route are units, and a mixed qw is '
          . 'still no table' );
    ok( _route_documented( '/x?a=1&b=2', 'the `/x?a=1&b=2` route' )
          && !_route_documented( '/feed', 'the `/feed&live` route' )
          && !_route_documented( '/files/', 'the `/files/%20name` route' ),
        'gate probe: a percent, ampersand and equals route needs its '
          . 'whole token, so a longer route credits no shorter' );

    is_deeply(
        [ [ sort keys %{
                _option_names_in(
                    _core_preamble_from(
                        join "\n",
                        'if (',
                        '    $ready',
                        ') { _prepare() }',
                        q{GetOptionsFromArray( \@argv, 'after-guard=s' => $a );},
                        'if (',
                        q{    $cmd eq 'alpha'},
                        q{) { GetOptionsFromArray( \@argv, 'section-only=s' => $b ); }},
                    ) )
              } ],
          _collector_guard_in(q{my $x = q{ if ( $ARGV[0] eq 'collector' ) { die 1 } };}),
          _collector_guard_in(q{if ( 0 && $ARGV[0] eq 'collector' ) { die 1 }}),
          _collector_guard_in(
              q{if ( defined $ARGV[0] && $ARGV[0] eq 'collector' ) { die "no\n" }}),
          _image_verdict(
              [qw(kept.png orphan.png)],
              ['see docs/images/kept.png and docs/images/gone.png'] ) ],
        [ ['--after-guard'], 0, 0, 1,
          [ 'gone.png is referenced and not on disk',
            'orphan.png is on disk and referenced on no published page' ] ],
        'gate probe: a line-start if guard ends no core preamble and '
          . 'a split $cmd condition does, a collector guard in a '
          . 'string or behind a constant false holds no exclusion '
          . 'where the real one does, and an image referenced and '
          . 'gone or on disk and orphaned fails by name' );
}

# ---- Ruth round at 8703db2c5 probes (18 Dec 2026) -------------------
# Every shape below escaped, credited or false-redded at that head,
# probed against the scanners first; the cells hold the fixes.
{
    my $core_probe = join "\n",
      q{if ( # $cmd eq 'comment_fake'},
      q{    $ready ) { _prepare() }},
      q{GetOptionsFromArray( \@argv, 'after-comment=s' => $a );},
      q{my $example = q~},
      q{if ( $cmd eq 'string_fake' ) { $action eq 'stolen' }},
      q{~;},
      q{my $generated = <<'EXAMPLE';},
      q{if ( $cmd eq 'heredoc_fake' ) { $action eq 'stolen' }},
      'EXAMPLE',
      q{if ( $cmd eq 'real' ) { $action eq 'run' }},
      '';
    is_deeply(
        [ [ map { $_->{command} } _core_sections_from($core_probe) ],
          [ sort keys %{ _option_names_in( _core_preamble_from($core_probe) ) } ],
          [ _actions_in( ( _core_sections_from($core_probe) )[0]{text}, ['action'] ) ] ],
        [ ['real'], ['--after-comment'], ['run'] ],
        'gate probe: the core is code, not raw text, so a q~ example, '
          . 'a generated heredoc and a comment inside a split condition '
          . 'open no section, steal no line and end no preamble' );

    is_deeply(
        [ [ _argv_actions_in(q{my $a = qq{ if ($ARGV[0] eq 'qqphantom') {} };}) ],
          [ _runtime_scopes_in(
                "sub _run_log_command {\n my \$a = qq{ \$scope =~ /\\A(?:qqscope)\\z/ };\n}\n",
                '_run_log_command' ) ],
          [ sort keys %{ _option_names_in(
                q{my $a = q{ GetOptions 'phantom-np=s' => $p }; }
                  . q{my $b = qq{ $p->getoptions('phantom-m=s' => $p) };} ) } ],
          [ _manual_options_in(
                q{my $a = qq{ $x =~ /\A--phantom-re=/ }; }
                  . q{my $b = qq{ $argv[$i] eq '--phantom-sub' };}, 1 ) ],
          [ _env_names_in(
                q{my $a = q{ os.environ.get("GATE_PHANTOM_PY") }; }
                  . q{my $b = q{ getenv("GATE_PHANTOM_C") }; }
                  . q~my $c = q{ @ENV{'GATE_PHANTOM_SLICE'} }; ~
                  . q{my $d = q{ spawn({ env => { GATE_PHANTOM_HASH => 1 } }) }; }
                  . q{my $e = q{ DD_PHANTOM_KEY => 1 };} ) ],
          [ _configuration_keys_in(
                q~my $a = q{ @{$cfg}{'phantom_slice'} }; ~
                  . q{my $b = qq{ $self->config->{phantom_acc} };} ) ],
          [ _routes_in( join "\n",
                q{my $a = q{ get('/phantom-paren') };},
                q~my $b = q{ any ['get'] => '/phantom-any' };~ ) ],
          [ sort keys %{ _helper_aliases_in(
                "sub helper_aliases { return {\n real => 'alpha', }; "
                  . "my \$a = q{ phantom => 'alpha' };\n}\n" ) } ],
          [ _helper_names_in(
                "sub helper_names {\n my \$a = q{ 'phantomcmd' }; return qw(realcmd);\n}\n") ],
          [ _routes_in( join "\n",
                q{if ( $path eq '/x/%name=1' ) { }},
                q{get '/a/@user=1' => sub { };},
                q{if ( $path eq '/x/$id' ) { }},
                q{get '/x?%61=1' => sub { };},
            ) ] ],
        [ [], [], [], [], [], [], [], ['real'], ['realcmd'],
          [qw(/a/@user=1 /x/$id /x/%name=1 /x?%61=1)] ],
        'gate probe: blanking is as wide as the scanners, a subscript '
          . 'comparison, a dispatch pattern, a parenthesis-free or '
          . 'method GetOptions, the Python, C, slice and hash '
          . 'environment reads, a configuration slice or accessor, a '
          . 'parenthesised or method-list route, an alias pair and a '
          . 'quoted list in a string being no unit, and a percent, at '
          . 'or dollar route is path text blanking no longer eats' );

    is_deeply(
        [ [ _configuration_keys_in( join "\n",
                q{my $a = ( $cfg->{web} // { seed_key => 1 } )->{inner_key};},
                q{my $b = ( $cfg->{web} // +{ plus_seed => 1 } )->{plus_inner};},
                q{my $c = ( $cfg->{web} // { n => { deep_seed => 1 } } )->{nested_inner};},
                q{$cfg = load() // +{ assign_plus => 1 };},
                q{$settings = $x ? { ternary_first => 1 } : $y;},
                q{$defaults = $x ? $y : +{ ternary_plus => 1 };},
                q{save_global_defaults( $x // { call_fallback => 1 } );},
                q{save_global_defaults( +{ call_plus => 1 } );},
                q{apply( $self, $cfg->{web} // +{ arg_second => 1 } );},
                q{return $cfg // { return_fallback => 1 };},
            ) ],
          [ _env_names_in( join "\n",
                q{$env = load() // +{ GATE_ENV_PLUS => 1 };},
                q{$child_env = $x ? $y : +{ GATE_ENV_TPLUS => 1 };},
                q{spawn({ env => $x // { GATE_ENV_FIELD_FB => 1 } });},
                q{spawn({ env => +{ GATE_ENV_FIELD_PLUS => 1 } });},
                q{spawn( $child_env // { GATE_ENV_ARG => 1 } );},
                q{my $a = ( $child_env // +{ GATE_ENV_SEED => 1 } )->{GATE_ENV_INNER};},
                q{local %ENV = %{ +{ GATE_ENV_LOCAL => 1 } };},
                'sub _child_env {',
                q{    return $x // { GATE_ENV_RET_FB => 1 };},
                '}',
            ) ] ],
        [ [ qw(arg_second assign_plus call_fallback call_plus deep_seed
              inner_key n nested_inner plus_inner plus_seed return_fallback
              seed_key ternary_first ternary_plus web) ],
          [ qw(GATE_ENV_ARG GATE_ENV_FIELD_FB GATE_ENV_FIELD_PLUS
              GATE_ENV_INNER GATE_ENV_LOCAL GATE_ENV_PLUS GATE_ENV_RET_FB
              GATE_ENV_SEED GATE_ENV_TPLUS) ] ],
        'gate probe: an inner, seeded, nested or plus fallback, either '
          . 'ternary branch and a fallback in call or return position '
          . 'are units on the configuration and environment faces alike' );

    my $guard = q{if ( $ARGV[0] eq 'collector' ) { die 1 }};
    is_deeply(
        [ map { _collector_guard_in($_) } (
            q{my $x = qq{ if ( $ARGV[0] eq 'collector' ) { die 1 } };},
            q~my $x = "if ( \$ARGV[0] eq 'collector' ) { die 1 }";~,
            "if (0) { $guard }",
            "unless (1) { $guard }",
            "while (0) { $guard }",
            "if ('') { $guard }",
            q{if ( $ARGV[0] eq 'collector' && !1 ) { die 1 }},
            q{if ( $ARGV[0] eq 'collector' && 0 == 1 ) { die 1 }},
            q{if ( $ARGV[0] eq 'collector' ) { my $x = qq{die}; }},
            q{if ( $ARGV[0] eq 'collector' || 0 ) { die 1 }},
            q{die 1 if $ARGV[0] eq 'collector';},
            q{unless ( $ARGV[0] ne 'collector' ) { die 1 }},
            "if (0) { x() } else { $guard }",
            q{if ( $ARGV[0] eq 'collector' ) { warn 1; die 1 }},
          ) ],
        [ (0) x 9, (1) x 5 ],
        'gate probe: a collector guard in a qq or double-quoted string, '
          . 'under if(0), unless(1), while(0) or an empty string, behind '
          . 'an and-constant-false or with its die in a string holds no '
          . 'exclusion, and an or-zero, modifier, unless-ne, else and '
          . 'warn-then-die guard is the real one' );

    is_deeply(
        [ [ _env_names_in( join( "\n",
                '(gate_sub=1; echo ${gate_sub:-})',
                'case x in a) gate_case=1;; esac',
                'let gate_let=1; ((gate_arith=1)); ((gate_incr++))',
                'mapfile -t -n 5 gate_mapn',
                q{readarray -d '' gate_rda},
                'coproc gate_coproc { cmd; }; integer gate_int=1',
                q{printf -v "gate_pq" x; time gate_time=1 cmd},
                'echo ${gate_case:-} ${gate_let:-} ${gate_arith:-} ${gate_incr:-}',
                'echo ${gate_mapn:-} ${gate_rda:-} ${gate_coproc:-} ${gate_int:-}',
                'echo ${gate_pq:-} ${gate_time:-} ${gate_inherited:-}',
            ), 1 ) ],
          [ _env_names_in( join "\n",
                'local -x GATE_LOCAL_X=1',
                'gate_app=1',
                'export gate_app+=2',
                'export "GATE_QUOTED=1"',
                'export -- GATE_DASHDASH=1',
                'env GATE_ENVCMD=1 OTHER_GATE=2 cmd',
                'env -i GATE_ENVI=1 cmd; env -u GATE_ENVU cmd',
                q{env -S 'GATE_ENVS=1 cmd'},
                'sudo GATE_SUDO=1 cmd; exec env GATE_EXECENV=1 cmd',
                'case x in a) export GATE_CASE_EXP=1;; esac',
                'export -p',
            ) ] ],
        [ ['gate_inherited'],
          [ qw(GATE_CASE_EXP GATE_DASHDASH GATE_ENVCMD GATE_ENVI GATE_ENVS
              GATE_ENVU GATE_EXECENV GATE_LOCAL_X GATE_QUOTED GATE_SUDO
              OTHER_GATE gate_app) ] ],
        'gate probe: a shell local set in a subshell, a case arm, by '
          . 'let, arithmetic, mapfile or readarray arguments, coproc, '
          . 'integer, a quoted printf -v or time is no environment, and '
          . 'a local -x, an append, quoted or dash-dash export, the env '
          . 'command in its -i, -u and -S forms, sudo and a case-arm '
          . 'export are units, export -p naming nothing' );

    is_deeply(
        [ _routes_in( join "\n",
              q{get '/x;y' => sub { };},
              q{get '/x,y' => sub { };},
              q{if ( $path eq '/x!y' ) { }},
              q{get '/x(y)' => sub { };},
              q{get '/x$y' => sub { };},
              q{get '/x[y]' => sub { };},
              q{get '/x/:id[Int]' => sub { };},
          ) ],
        [ '/x!y', '/x$y', '/x(y)', '/x,y', '/x/:id[Int]', '/x;y', '/x[y]' ],
        'gate probe: a semicolon, comma, bang, parenthesis, dollar and '
          . 'bracket route, a typed token included, is one whole unit' );
    ok( _route_documented( '/x;y', 'the `/x;y` route' )
          && !_route_documented( '/x', 'the `/x;y` route' )
          && !_route_documented( '/x', 'the `/x,y` route' )
          && !_route_documented( '/x', 'the `/x(y)` route' )
          && !_route_documented( '/x', 'the `/x[y]` route' )
          && !_route_documented( '/x', 'the `/x$y` route' )
          && _route_documented( '/login', '    GET /login; does the sign in' )
          && _route_documented( '/login', 'the `(/login)` route' ),
        'gate probe: a sub-delim route needs its whole token, and a '
          . 'sentence semicolon or a wrapping parenthesis still names '
          . 'the route inside it' );

    is_deeply(
        [ _image_verdict(
              [qw(a.png b.png c.png sub/d.png e.PNG v1.2.png f.png)],
              [ '![x](../images/a.png) <img src="images/b.png"> '
                  . 'docs/images/c.png docs/images/sub/d.png docs/images/e.PNG '
                  . 'docs/images/v1.2.png docs/images/f.png?raw=1' ] ),
          _image_verdict( ['a.png'], ['<!-- docs/images/a.png -->'] ) ],
        [ [], ['a.png is on disk and referenced on no published page'] ],
        'gate probe: a relative, img src, subfolder, dotted, uppercase '
          . 'extension and query image reference counts, and an image '
          . 'named only in an HTML comment is on no published page' );
}

# ---- Ruth round at 6a62ad7bb probes (18 Dec 2026) ------------------
# The bounded minimum that round named, each shape held in a cell.
{
    # The hang, under an alarm so a regression fails instead of
    # wedging the proof it wedged before.
    my @hang;
    {
        local $SIG{ALRM} = sub { die "env flag walk did not terminate\n" };
        alarm 10;
        @hang = _env_names_in( join "\n",
            'env -i', 'env --help', 'env --version',
            'env -uFOO1 GATE_HANG=1 cmd', 'env' );
        alarm 0;
    }
    is_deeply( \@hang, [qw(FOO1 GATE_HANG)],
        'gate probe: env -i, --help, --version and a bare env standing '
          . 'alone and an attached -uFOO1 terminate, and the unset and '
          . 'set names are units' );

    is_deeply(
        [ [ _routes_in( join "\n",
                q{get '/environ' => sub { };},
                q{if ( $path eq '/api/environ' ) { }},
                q{get '/qw/' => sub { };},
            ) ],
          [ sort keys %{ _option_names_in(
                q{GetOptions( 'environ=s' => \$e, 'helper_names=s' => \$h );} ) } ],
          [ _configuration_keys_in(
                q{my $a = $cfg->{'environ'}; my $b = $cfg->{helper_names};} ) ] ],
        [ [qw(/api/environ /environ /qw/)], [qw(--environ --helper_names)],
          [qw(environ helper_names)] ],
        'gate probe: blanking eats no bare word, so an environ route, '
          . 'specification and key, a qw route and a plain helper_names '
          . 'word are units' );

    my $core_paren = join "\n",
      q{if ( $x eq '(' ) { _prepare() }},
      q{if ( $y =~ /\(/ ) { _more() }},
      q{GetOptionsFromArray( \@argv, 'paren-after=s' => $a );},
      q{if ( $cmd eq 'alpha' ) { $action eq 'one' }},
      q{elsif ( $cmd eq 'environ' ) { $action eq 'two' }},
      '';
    is_deeply(
        [ [ sort keys %{ _option_names_in( _core_preamble_from($core_paren) ) } ],
          [ map { $_->{command} } _core_sections_from($core_paren) ],
          [ _actions_in( ( _core_sections_from($core_paren) )[1]{text}, ['action'] ) ] ],
        [ ['--paren-after'], [qw(alpha environ)], ['two'] ],
        'gate probe: paren text in a core condition, a quoted opener '
          . 'and a pattern, loses no GetOptions and merges no section, '
          . 'and an environ section opens its own' );

    is_deeply(
        [ [ _configuration_keys_in( join "\n",
                q{$cfg = load($x // {}) // { assigned_k => 1 };},
                q{$settings = load($x // { wrong_inner => 1 }) || { or_k => 1 };},
                q{save_global_defaults( load($a, $b) // { save_k => 1 } );},
                q{$defaults //= $x // { chain_k => 1 };},
                q{$overlay ||= {} || { or_chain_k => 1 };},
                q{my $a = ( $cfg->{web} //= {} )->{assign_inner};},
                q{save_global_defaults( $x ? { save_tern_a => 1 } : { save_tern_b => 1 } );},
                q{return $cfg ? $cfg : { return_tern => 1 };},
                q{$cfg = { section => $x // { hash_value_k => 1 } };},
                q{$settings = $x // [ { array_k => 1 } ];},
                q{$c->save_global_web_settings( before_k => 1 );},
                'sub save_global_web_settings {',
                q{    $result->{inside_k} = 1;},
                '}',
            ) ],
          [ _env_names_in( join "\n",
                q{$env = load($x // {}) // { GATE_AK => 1 };},
                q{spawn({ env => load($a, $b) // { GATE_FIELD_K => 1 } });},
                q{spawn({ env => $x ? { GATE_FT_A => 1 } : { GATE_FT_B => 1 } });},
                q{$child_env //= $x // { GATE_CHAIN => 1 };},
                q{my $a = ( $other_env //= {} )->{GATE_ASSIGN_INNER};},
                'sub _probe_env {',
                q{    return load($x // {}) // { GATE_RET_K => 1 };},
                '}',
                q{sub _tern_env { return $x ? { GATE_RT_A => 1 } : { GATE_RT_B => 1 }; }},
            ) ] ],
        [ [ qw(array_k assign_inner assigned_k before_k chain_k hash_value_k
              inside_k or_chain_k or_k return_tern save_k save_tern_a
              save_tern_b section web) ],
          [ qw(GATE_AK GATE_ASSIGN_INNER GATE_CHAIN GATE_FIELD_K GATE_FT_A
              GATE_FT_B GATE_RET_K GATE_RT_A GATE_RT_B) ] ],
        'gate probe: an inner literal steals nothing on either face, '
          . 'assigned, save, return and field fallbacks and ternaries, '
          . 'defined-or and or-assign chains, a read through an assign '
          . 'fallback, a hash value, an array fallback and a caller '
          . 'above its own sub are units, and the seeded wrong inner '
          . 'literal is not' );

    my $guard = q{if ( $ARGV[0] eq 'collector' ) { die 1 }};
    is_deeply(
        [ map { _collector_guard_in($_) } (
            q{if ( $ARGV[0] eq 'collector' ) { die 1 if 0 }},
            q{if ( $ARGV[0] eq 'collector' ) { die 1 unless 1 }},
            q{if ( !($ARGV[0] eq 'collector') ) { die 1 }},
            q{if ( not ($ARGV[0] eq 'collector') ) { die 1 }},
            q{if ( ($ARGV[0] eq 'collector') == 0 ) { die 1 }},
            q{if ( $ARGV[0] eq 'collector' and 0 ) { die 1 }},
            "if (1) { _x() } else { $guard }",
            "if (00) { $guard }",
            q{die 1 if $ARGV[0] eq 'collector' and 0;},
            q{if ( 'collector' eq $ARGV[0] ) { die 1 }},
            q{if ( defined $ARGV[0] && 'collector' eq $ARGV[0] ) { die 1 }},
            "if (0) { _x() } else { $guard }",
          ) ],
        [ (0) x 9, (1) x 3 ],
        'gate probe: a collector die behind if 0 or unless 1, a negated '
          . 'or zero-tested comparison, an and 0, the else of if(1) and '
          . 'if(00) hold no exclusion, and a reversed eq and the else of '
          . 'if(0) are the real guard, no false red' );

    is_deeply(
        [ [ _helper_names_in(
                "sub helper_names {\n my \$platform = 'darwin';\n"
                  . " return qw(alpha), (\$^O eq 'linux' ? 'platcmd' : ());\n}\n" ) ],
          [ _configuration_keys_in(
                q~my $s = "\$cfg->{escaped_k}"; my $t = "$cfg->{real_k}";~ ) ],
          [ _env_names_in( join "\n",
                q~my $s = "\$ENV{GATE_ESCAPED}";~,
                'my $h = <<PERL;',
                q{print $ENV{GATE_HEREDOC};},
                'PERL',
            ) ],
          [ _env_names_in(
                q{echo '${GATE_SQ:-}' ${GATE_LIVE:-};# ${GATE_COMMENT:-}}, 1 ) ] ],
        [ [qw(alpha platcmd)], ['real_k'], ['GATE_HEREDOC'], ['GATE_LIVE'] ],
        'gate probe: a plain local in helper_names is no command, an '
          . 'escaped interpolation in a quoted string reads nothing '
          . 'where a real and a heredoc read stay, and a single-quoted '
          . 'shell expansion and a hash comment hard after a semicolon '
          . 'are no read' );

    is_deeply(
        [ [ _env_names_in( join "\n",
                'a=1 && GATE_AND="${GATE_AND:-x}"',
                'b=1 || GATE_OR="${GATE_OR:-x}"',
                'if x; then :; else GATE_ELSE="${GATE_ELSE:-x}"; fi',
                'cmd | GATE_PIPE="${GATE_PIPE:-x}" cat',
                'GATE_FIRST=1 GATE_SECOND="${GATE_SECOND:-x}" cmd',
                'x=1; GATE_SEMI="${GATE_SEMI:-x}"',
            ) ],
          [ _env_names_in( join "\n",
                'GATE_TWO=1',
                'export GATE_TWO',
                'export GATE_D1=$(date +%s) GATE_D2=2',
                'sudo -u root GATE_SUDO_U=1 cmd',
                'sudo --preserve-env=GATE_PE_A,GATE_PE_B cmd',
                'if env GATE_IF_ENV=1 cmd; then :; fi',
                'timeout 5 env GATE_TIMEOUT=1 cmd',
                '/usr/bin/env GATE_PATH_ENV=1 cmd',
                'nohup env GATE_NOHUP=1 cmd',
            ) ],
          [ _env_names_in( join( "\n",
                'out=$(gate_cmd=1; echo ${gate_cmd:-})',
                'echo ${BASH_SOURCE[0]} ${PIPESTATUS[0]} ${BASH_VERSION:-}',
                'echo ${GATE_Q@Q} ${gate_inherited2:-}',
            ), 1 ) ] ],
        [ [qw(GATE_AND GATE_ELSE GATE_OR GATE_PIPE GATE_SECOND GATE_SEMI)],
          [ qw(GATE_D1 GATE_D2 GATE_IF_ENV GATE_NOHUP GATE_PATH_ENV
              GATE_PE_A GATE_PE_B GATE_SUDO_U GATE_TIMEOUT GATE_TWO) ],
          [qw(GATE_Q gate_inherited2)] ],
        'gate probe: a shell self-default after and, or, else, a pipe, '
          . 'another assignment or a semicolon, a two-step export, an '
          . 'export past a command substitution, sudo -u and '
          . 'preserve-env, env after if, a timeout, its path or nohup '
          . 'and an at-Q expansion are units, and a command '
          . 'substitution local and bash-supplied names are no false red' );

    is_deeply(
        [ [ sort keys %{ _ps1_options_in( join "\n",
                q{static const char *const names[] = { "jobs" };},
                'static int opt_name_kind(const char *name) {',
                q{    if (strcmp(name, "paren") == 0) return (3);},
                q{    if (strcmp(name, "braced") == 0) { note(); return 3; }},
                q{    return 0;},
                '}',
            ) } ],
          [ _underscore_exports_in( join "\n",
                q{$EXPORT_TAGS{all} = [qw(_tag_key)];},
                q{push @{$EXPORT_TAGS{all}}, '_tag_pushed';},
                q{our %EXPORT_TAGS = ( all => [qw(_tag_whole)] );},
            ) ],
          _image_verdict(
              [ 'a@2x.png', 'v1.2/d.png', 'my pic.png', 'e.bmp', 'f.avif', 'g.ico' ],
              [ 'docs/images/a@2x.png docs/images/v1.2/d.png '
                  . 'docs/images/my%20pic.png docs/images/e.bmp '
                  . 'docs/images/f.avif docs/images/g.ico' ] ),
          _image_verdict( ['a.png'], ['docs/images/a.pngx docs/images/a.png.bak'] ) ],
        [ [qw(--braced --jobs --no-braced --no-paren --paren)],
          [qw(_tag_key _tag_pushed _tag_whole)],
          [],
          ['a.png is on disk and referenced on no published page'] ],
        'gate probe: a ps1 return (3) and a braced block with a call '
          . 'before its return owe their negations, an EXPORT_TAGS key '
          . 'and push are exports, a retina, dotted folder, spaced, '
          . 'bmp, avif and ico image counts, and a.pngx or a.png.bak '
          . 'credits no a.png' );

    ok( ( grep { $_->[0] eq 'docs/images/diagrams.py' } _environment_sources() ),
        'gate probe: docs/images/diagrams.py is an environment source, '
          . 'so a variable planted there is not silent' );
}

# ---- Ruth round at 68180fd probes (19 Dec 2026) --------------------
# Her bounded minimum, each shape probed against the scanners at
# that head first and held in a cell here.
{
    is_deeply(
        [ [ _env_names_in( join( "\n",
                q{echo 'x' ${GATE_SQ_SPAN:-} 'y'},
                q{printf '%s\n' "${GATE_SQ_PRINTF:-}" 'done'},
                q{echo '${GATE_SQ_PHANTOM:-}' '$DD_SQ_PHANTOM'},
                q{echo "a # b" ${GATE_HASH_DQ#x} ${GATE_AFTER_HASH:-} ${GATE_HASH_PLAIN}},
                q{echo 'a # b' ${#GATE_HASH_LEN} $DD_AFTER_HASH},
                q{perl -e 'print $ENV{GATE_PERL_E}'},
                q{"$perl_path" -MConfig -e 'print $ENV{GATE_PERL_VAR}'},
                q{# perl -e 'print $ENV{GATE_PERL_GHOST}'},
                q{sh -c 'echo ${GATE_SH_C:-}'},
                q{sed -e 's/${GATE_SED_PHANTOM:-}/x/' file},
            ), 1 ) ] ],
        [ [ qw(DD_AFTER_HASH GATE_AFTER_HASH GATE_HASH_DQ GATE_HASH_LEN
              GATE_HASH_PLAIN GATE_PERL_E GATE_PERL_VAR GATE_SH_C
              GATE_SQ_PRINTF GATE_SQ_SPAN) ] ],
        'gate probe: a single-quote span blanks its own inside and '
          . 'nothing beside it, a hash in quotes kills no hash form, '
          . 'plain or product name after it, a perl -e or shell -c '
          . 'program keeps its reads, and a single-quoted expansion, '
          . 'a comment naming a program and a sed script are no read' );

    is_deeply(
        [ _env_names_in( join( "\n",
                'export GATE_T1=$(echo 1; echo 2) GATE_T2=2',
                'export GATE_T3="x;y" GATE_T4=2',
                q{export GATE_T5='x;y' GATE_T6=2},
                "export GATE_T7=1 \\\n GATE_T8=2",
                q{export GATE_T9=x\ y GATE_T10=2},
                'env GATE_U1=$(echo 1; echo 2) GATE_U2=2 cmd',
                'sudo GATE_U3="x;y" GATE_U4=2 cmd',
                "env GATE_U5=1 \\\n GATE_U6=2 cmd",
                "sudo GATE_U7=1 \\\n GATE_U8=2 cmd",
            ), 1 ) ],
        [ qw(GATE_T1 GATE_T10 GATE_T2 GATE_T3 GATE_T4 GATE_T5 GATE_T6
              GATE_T7 GATE_T8 GATE_T9 GATE_U1 GATE_U2 GATE_U3 GATE_U4
              GATE_U5 GATE_U6 GATE_U7 GATE_U8) ],
        'gate probe: an export, env or sudo statement ends at no '
          . 'semicolon in a command substitution or in quotes, at no '
          . 'escaped space and at no backslash continuation, so no '
          . 'name after one is lost' );

    is_deeply(
        [ [ _env_names_in( q{my $h = $ENV{HOSTNAME}; my $p = $ENV{PWD};} ) ],
          [ _env_names_in( 'export HOSTNAME=x; env PWD=y cmd', 1 ) ],
          [ _env_names_in( join( ' ',
                'echo ${HOSTNAME:-} ${BASHPID:-} ${EPOCHSECONDS:-}',
                '${EPOCHREALTIME:-} ${BASH_ARGV0:-} ${BASH_EXECUTION_STRING:-}',
                '${COMP_WORDBREAKS:-} ${COPROC:-} ${MAPFILE:-} ${SRANDOM:-}',
                '${PWD:-} ${COLUMNS:-} ${SHLVL:-} ${OPTARG:-} ${ZSH_VERSION:-}',
                '${ZSH_NAME:-} ${ZSH_SUBSHELL:-} ${zsh_eval_context:-}',
                '${functions:-} ${funcstack:-} ${dirstack:-} ${pipestatus:-}',
                '${COMP_WORDS[0]} ${words:-} ${jobstates:-} ${GATE_SUPPLIED_KEEP:-}',
            ), 1 ) ] ],
        [ [qw(HOSTNAME PWD)], [qw(HOSTNAME PWD)],
          [qw(COMP_WORDS GATE_SUPPLIED_KEEP jobstates words)] ],
        'gate probe: a shell-supplied name is no setting where a '
          . 'shell expansion reads it, the bash and zsh lists whole, '
          . 'and $ENV{HOSTNAME}, $ENV{PWD}, an export and the env '
          . 'command are units, the stale-checked exclusions standing' );

    is_deeply(
        [ [ _env_names_in( join( "\n",
                'echo "Usage: GATE_D1=1"',
                'GATE_D1="${GATE_D1:-x}"',
                'printf "%s" GATE_D2=1',
                'GATE_D2="${GATE_D2:-x}"',
                'grep GATE_D3=1 file',
                'GATE_D3="${GATE_D3:-x}"',
                'case $x in',
                '  GATE_D4=1) ;;',
                'esac',
                'GATE_D4="${GATE_D4:-x}"',
                'case $x in a) GATE_D5="${GATE_D5:-x}";; esac',
                'y=$(GATE_D6=1; echo 1)',
                'GATE_D6="${GATE_D6:-x}"',
                'y=$(GATE_D7="${GATE_D7:-x}"; echo)',
                '(GATE_D8=1)',
                'GATE_D8="${GATE_D8:-x}"',
                'GATE_D9=1 cmd',
                'GATE_D9="${GATE_D9:-x}"',
                'GATE_E1="${GATE_E1:?need}"',
            ), 1 ) ],
          [ _env_names_in( "GATE_OWN=1\nGATE_OWN=\"\${GATE_OWN:-x}\"\n"
                . "echo \${GATE_OWN:-}\n", 1 ) ] ],
        [ [qw(GATE_D1 GATE_D2 GATE_D3 GATE_D4 GATE_D5 GATE_D6 GATE_D7
              GATE_D8 GATE_D9 GATE_E1)], [] ],
        'gate probe: a self-default is judged on real assignments '
          . 'alone, so a Usage line, a printf or grep argument, a '
          . 'case pattern, a command prefix and a local in a '
          . 'substitution or subshell hide no inherited read, a case '
          . 'arm and a :? requirement count, and an own local does not' );

    is_deeply(
        [ _env_names_in( join( "\n",
                'sudo env GATE_A1=1 cmd',
                'sudo -u root env GATE_A2=1 cmd',
                '! env GATE_A3=1 cmd',
                'if export GATE_A4=1; then x; fi',
                'while export GATE_A5=1; do x; done',
                'builtin export GATE_A6=1',
                'time env GATE_A7=1 cmd',
                'nice -n 5 env GATE_A8=1 cmd',
                'nice -5 env GATE_A9=1 cmd',
                'cmd | xargs -0 -n 1 env GATE_B1=1 cmd',
                'setsid -w env GATE_B2=1 cmd',
                'timeout -k 5 10 env GATE_B3=1 cmd',
                'env -a myname GATE_B4=1 cmd',
                'env - GATE_B5=1 cmd',
                'env -iu GATE_B6 GATE_B7=1 cmd',
                'env -P /bin -L user GATE_B8=1 cmd',
                'env --split-string=GATE_B9=1 cmd',
                q{env --split-string 'GATE_C1=1 cmd'},
                'sudo -r role GATE_C2=1 cmd',
                'sudo -t type GATE_C3=1 cmd',
                'sudo -a audit GATE_C4=1 cmd',
                'sudo -c class GATE_C5=1 cmd',
                'sudo -U user GATE_C6=1 cmd',
                'declare -g -x GATE_C7=1',
            ), 1 ) ],
        [ qw(GATE_A1 GATE_A2 GATE_A3 GATE_A4 GATE_A5 GATE_A6 GATE_A7
              GATE_A8 GATE_A9 GATE_B1 GATE_B2 GATE_B3 GATE_B4 GATE_B5
              GATE_B6 GATE_B7 GATE_B8 GATE_B9 GATE_C1 GATE_C2 GATE_C3
              GATE_C4 GATE_C5 GATE_C6 GATE_C7) ],
        'gate probe: sudo env, a negation, if and while export, '
          . 'builtin, time, nice, xargs, setsid and a timeout flag '
          . 'with its own argument are anchors, and env -a, a bare -, '
          . 'a cluster, a split string in either spelling, the BSD '
          . '-P and -L, sudo -r, -t, -a, -c and -U and a declare '
          . '-g -x name their variables' );

    is_deeply(
        [ [ _configuration_keys_in( join( "\n",
                q{$cfg=load()//({gate_paren_k=>1});},
                q{save_global_defaults( load() // ({ gate_save_k => 1 }) );},
                q{$settings = $x ? ({ gate_tern_a => 1 }) : ({ gate_tern_b => 1 });},
                q{$defaults = load({ gate_wrong_k => 1 }) // { gate_right_k => 1 };},
            ) ) ],
          [ _env_names_in( join( "\n",
                q{my $env = load() // ({ GATE_PAREN_ENV => 1 });},
                q{spawn({ env => load() // ({ GATE_PAREN_FIELD => 1 }) });},
            ) ) ],
          [ sort keys %{ _option_names_in(
                q{GetOptions( 'qw=s' => \$a, 'qw!' => \$b, 'other=s' => \$c );} ) } ],
          _image_verdict( ['a.png'],
              ['docs/images/a.png-old docs/images/a.png~ docs/images/a.png@2x'] ),
          _image_verdict( [ 'a.png', 'b.apng', 'c.tiff' ],
              ['docs/images/a.png?v=1 docs/images/b.apng docs/images/c.tiff'] ) ],
        [ [qw(gate_paren_k gate_right_k gate_save_k gate_tern_a gate_tern_b)],
          [qw(GATE_PAREN_ENV GATE_PAREN_FIELD)],
          [qw(--no-qw --other --qw)],
          ['a.png is on disk and referenced on no published page'],
          [] ],
        'gate probe: a parenthesised whole branch counts on the '
          . 'configuration, save and environment faces, an inner call '
          . 'literal is no setting, a qw=s or qw! specification '
          . 'is a unit, a.png-old, a.png~ and a.png@2x credit no '
          . 'a.png, and a query, apng and tiff reference counts' );
}

# ---- Maya bounded minimum probes (19 Dec 2026) ----------------------

{
    ok( !_action_documented( 'log all', 'Print logs. Please log all errors today.', '' )
          && !_action_documented( 'log all', "log all errors are printed\n", '' )
          && !_action_documented( 'collector logs',
            'Print one or all collector logs; logs is accepted.', '' )
          && !_action_documented( 'log all', '', "=head2 log all errors\n" )
          && _action_documented( 'log all', 'd2 log all [-t]', '' )
          && _action_documented( 'log all', "log all [-t] [--tail N]\n", '' )
          && _action_documented( 'open-file rg', '', "C<d2\nopen-file rg help> dies\n" )
          && _action_documented( 'log all', '', 'the C<log all> form' )
          && _action_documented( 'log all', '', "=item log all\n" )
          && _action_documented( 'log all', '', '| log all | every log |' )
          && _action_documented( 'log all', '', "    log all [-t]\n" ),
        'gate probe: an action in prose, a prose-led Help field or a '
          . 'heading credits nothing, and a d2-led, wrapped d2-led, '
          . 'usage-led, C<...>, item, table cell and verbatim action counts' );

    is_deeply(
        [   sort keys %{
                _option_names_in(
                    join "\n",
                    q{GetOptions \%o, "gate-final=s{1,3}" or die "gate-phantom";},
                    q{GetOptions \%p, 'gate-first=s', 'gate-semi=s';},
                    q{GetOptions \%q, 'gate-cb=s' => sub { my $x = 1 or 2; return $x; }, 'gate-after-cb=s' || die 'gate-other-phantom';},
                    q{GetOptions \%r, 'gate-modifier=s' if $wanted;},
                    q{sub _get_options_from_array { my $x = 'gate-definition'; return 1; }},
                )
            }
        ],
        [qw(--gate-after-cb --gate-cb --gate-final --gate-first --gate-modifier --gate-semi)],
        'gate probe: a parenthesis-free final, semicolon-ended, '
          . 'callback and modifier specification are enumerated, and '
          . 'a die string after the list and a wrapper definition are '
          . 'no specification' );

    is_deeply(
        [   [ _actions_in(
                join( "\n",
                    q{if ( (($action // '') eq "gate-new") ) { }},
                    q{if ( 'gate-reversed' eq ($action || '') ) { }},
                    q{if ( ($sub // 'list') eq 'gate-defaulted' ) { }},
                    q{if ( $action->name eq 'gate-accessor' ) { }},
                ),
                [qw(action sub)] ) ],
            [ _routes_in(q{if ( (($path // '') eq '/gate-guarded') ) { }}) ],
        ],
        [ [qw(gate-defaulted gate-new gate-reversed)], ['/gate-guarded'] ],
        'gate probe: a defaulted dispatch variable in either operand '
          . 'order and a defaulted path are enumerated, and an '
          . 'accessor expression is not' );

    is_deeply(
        _helper_aliases_in(
            join "\n",
            'sub helper_aliases {',
            q{    my %a = ( real => 'alpha', qmark => '?' );},
            q{    $a{gate-new} = 'alpha';},
            q{    $a{'?'} = 'help';},
            q{    $a->{gate-ref} = "beta";},
            q{    $a{gate-count} = 1;},
            '    return \%a;',
            '}',
            '',
        ),
        { real => 'alpha', qmark => '?', 'gate-new' => 'alpha',
          '?' => 'help', 'gate-ref' => 'beta' },
        'gate probe: an incremental hash and hash-reference alias and '
          . 'a punctuation target are enumerated, and a numeric write '
          . 'is no alias' );

    is_deeply(
        [   [ sort keys %{ _options_named_in(
                join "\n",
                'cpanm accepts `--gate-foreign`, d2 does not.',
                'The `--gate-after` spelling is a cpanm one, d2 has none.',
                'd2 does not accept what cpanm calls `--gate-nearest`.',
            ) } ],
            [ sort keys %{ _options_named_in(
                join "\n",
                'cpanm is installed first. The `--gate-own` spelling follows.',
                'bare C<d2 docker list> does. C<--gate-docker> is its own.',
                '```',
                'd2 docker compose --gate-compose --dry-run',
                '```',
                '| `--gate-row` | the docker environment it sets |',
            ) } ],
        ],
        [ [], [qw(--dry-run --gate-compose --gate-docker --gate-own --gate-row)] ],
        'gate probe: an option attributed to a foreign tool in its own '
          . 'clause credits nothing whatever d2 stands elsewhere on '
          . 'the line, and a new sentence, d2 docker, a d2 docker '
          . 'command line and an option row naming docker count' );

    is_deeply(
        [ sort keys %{ _options_named_in(
            "```\nd2 log -oFILE -ojson -Ilib -MJSON -vf -t50 -ePATTERN\n```") } ],
        [qw(-I -M -e -f -o -t -v)],
        'gate probe: an attached placeholder or value names its first '
          . 'letter alone, never the letters of FILE, json, lib or '
          . 'PATTERN, and a combined short group and -t50 count' );

    ok( !_route_documented( '/tmp', '| GET | `/login` | cache in `/tmp` |' )
          && !_route_documented( '/tmp', 'cache in `/tmp`; routes are below' )
          && !_route_documented( '/tmp', 'the route table is below; cache in `/tmp`' )
          && !_route_documented( '/', "# HTTP / HTTPS\n" )
          && !_route_documented( '/', '| GET | files / directories |' )
          && !_route_documented( '/', "# GET / POST\n" )
          && _route_documented( '/login', '| GET | `/login` | cache in `/tmp` |' )
          && _route_documented( '/gate-two',
            '| GET, POST | `/gate-one`, `/gate-two` | both |' )
          && _route_documented( '/gate-ws', 'the WebSocket `/gate-ws` stream' )
          && _route_documented( '/', "```\nGET /\n```" )
          && _route_documented( '/', '| GET | / | the editor |' ),
        'gate probe: route context anywhere on a line, a description '
          . 'cell path and a bare separator slash credit nothing, and '
          . 'a method cell listing several routes, a WebSocket token '
          . 'and a method-named root count' );

    my $catalogue = _help_catalogue_text(
        join "\n",
        q~my %COMMANDS = ( alpha => { usage => 'd2 alpha',~,
        q~    # usage => 'd2 gate-ghost-usage',~,
        q~    # description => 'd2 gate-ghost-description',~,
        q~    description => 'Alpha real.' } );~,
        q~my %OPTIONS = ();~,
    );
    ok( _command_documented( 'alpha', $catalogue )
          && !_command_documented( 'gate-ghost-usage', $catalogue )
          && !_command_documented( 'gate-ghost-description', $catalogue )
          && scalar( keys %{ _ps1_options_in(
                q{static const char *const names[] = { "jobs", "gate-grown" };} ) } ) == 2,
        'gate probe: a comment inside %COMMANDS, between its real '
          . 'fields and not after the catalogue, credits no command, '
          . 'and a grown ps1 table parses grown for its floor' );
}

# The cell count itself is held (Maya: done_testing alone passed a
# deleted probe block without a word). Adding a cell raises this
# number in the same change; deleting one without lowering it here
# is the silent loss this names. The skip and missing-input shapes
# above end before any face and never reach it.
is( Test::More->builder->current_test, 159,
    'gate cells: every probe and face cell still stands' );

done_testing();

__END__

=head1 NAME

t/1178-issue555-documentation-coverage-gate.t - nothing new lands unnamed on nine faces

=head1 PURPOSE

Enumerate the public surface from the code, never from the
documentation, and fail by name when a unit lands undocumented:
public subs and module POD shape, CLI commands and aliases, CLI
actions, CLI options, configuration keys, environment variables,
literal routes, exported names, and documentation images.

=head1 WHY IT EXISTS

Issue 555 AC22, seated as pair work in issue 596. The counted audit
of 17 Dec 2026 found documentation partial with no test holding any
of the numbers, so 100 percent would have been a day, not a gate.
This file is the instrument; the words it judges are Tim's, routed
through Ryan, and it merges last, never blocking a documentation
change. Its honest claim is narrower than 100 percent: nothing new
lands unnamed on nine faces, with the limits named in the header
comment. Prose truth is the hostile read's job.

=head1 WHEN TO USE

When adding or renaming a public sub, command, action, option,
configuration key, environment variable, literal route or exported
name, and when changing a scanner here. A failure names the unit:
document it, or exclude it by name with a reason where it is truly
internal. A floor passes on growth and fails only on shrink
below it; raise a stale floor to the count it diagnoses in the
same change, the diagnostic alone being the conscious decay the
header names, and never weaken a floor to go green.

=head1 HOW TO USE

    prove -Ilib -Iblib/lib -Iblib/arch t/1178-issue555-documentation-coverage-gate.t

Pure text scanning, no network, no product code loaded. It is not
fast, and the honest numbers are these: at the 18 Dec 2026
measurement on the Muse VM, about 24 seconds of CPU and 38 seconds
of wall clock on the last run, one to two minutes across busier runs
of the same file, the VM being shared, the comment and string
scanners walking every module character by character. An earlier
"about a minute, 64 seconds" here was one wall clock reading of a
smaller gate on a quieter VM, not a property of the file. It skips cleanly in a distribution tarball, where docs/wiki
does not ship and no .git stands at the root. A Git checkout missing
docs/wiki, or a checkout carrying it but missing a required input,
fails naming the path instead of skipping.

=head1 WHAT USES IT

The issue 596 pair workflow and every later branch proof. It
complements the release metadata suite, which gates the Help
catalogue against the manual; this gate enumerates the dispatch and
the code surface itself, so a surface never added to Help still
fails here.

=head1 EXAMPLES

A new public sub with no POD mention fails as
"public subs undocumented: Developer::Dashboard::Probe::new_probe".
A new literal route named only in a coverage list still fails,
because the coverage lists are deliberately not corpus. A stale
exclusion fails too, so the lists cannot rot into an allowlist.

=head1 EXPECTED STATE

Green on the composition measured at 19 Dec 2026, 160 of 160, the
documentation having landed first as the merge-last shape intends:
the reds an earlier base carried - "collector logs", "log all",
"logs all", "logs web", "logs collector" and
Developer::Dashboard::GoRoutine::import, and then the six
configuration keys and two environment names documented as
internal - are cleared by words on master, with no exclusion added
and no floor weakened to get green. Counts at that measurement:
modules 91, wiki pages 18, subs 660, commands 47, actions 73,
options 90, configuration 116, environment 123, routes 15, exports
142 and images 41, each count standing at its floor. A floor is an
at-least assertion, never an exact count: growth passes and is
diagnosed stale so the floor is raised in that change, the
diagnostic-only stale line being the conscious decay the header
names. Those numbers are that day's measurement, not a promise
about a later tree; the run itself is the judge. D2_FONT_DIR and
CPAN_AUDIT_FRESH_DAYS stay excluded and stale-checked, Ryan's ruling
on publishing maintainer inputs owed. A red face lists its gaps by
name for Ryan to route, never a silent allowlist. Scanner probes in
the file keep each selector honest, and the cell count is held too.

=cut
