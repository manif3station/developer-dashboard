# Errors coverage - the denominator (issue 555, AC2; corrected under issue 588)

Verified at master `f3d1fec1aafc34c477bd0c11e795c42009fe7830`, 18 Dec 2026,
by a second independent re-enumeration under the rule below. The first
enumeration stood at `cdf579729`; the sole product delta since is one die,
`lib/Developer/Dashboard/System/Menu.pm:308` (the unconfirmed system menu
helper stop), and 23 `script/sync-wiki` citations that had drifted when
that script moved between the snapshot and the correction merge. Both are
carried below, as this page's own current-record rule requires.
The user-facing catalogue is `lib/Developer/Dashboard/Guide/Errors.pod`;
this file is the record behind it: the classes counted and their counts,
the classes known but not counted, the counting rule, the exclusions
named, and the maintainer sites listed in full. It does not claim every
error text in the product: returned and variable-built error strings are
a named class below, hand-found and not mechanically counted, so a text
of that shape can stand in the code and in neither this page nor the
guide until issue 596's gate counts it. It is
not a site-by-site product list, and does not claim to be one: the literal
product texts stand in the guide, apart from the test-only hook named
below, the sentinels are named here, and the 110 non-literal product sites
are counted as a class, not listed one by one. A number without its method
and limits is not a denominator. The earlier version of this page named three enumerators that
stood nowhere in the tree, and its Perl totals were undercounted because the
count behind them missed `open ... or die` and `print {*STDERR}`. Those
totals are withdrawn, not adjusted. The counts below stand as enumerated at
`f3d1fec1`; the instrument that produced them is not in the tree, and this
page does not claim they can be re-run from it. A maintained, tested
coverage gate is pair work under issue 596; until it lands, these numbers
are a dated enumeration at a named commit, with their limits named below.

## Method

The Perl, field, refusal, native and gate-exit numbers below were enumerated
mechanically from the source at `cdf579729`, sites and all, in the issue 588
correction pass, and re-enumerated independently at `f3d1fec1` under the
same written rule, to the site, together with the bash standard-error lines of one
maintainer file (`script/cpan-audit-project`, 18 of them, below). That scan
covered no other shell and no PowerShell: the installer routes, HTTP,
browser JavaScript, Ask, Doctor, native Windows grep, the drawing scripts
and the product exit codes are hand-read and labelled so. No enumerator stands in the tree: a documentation change
carries no code, and the coverage gate that will own this counting, with
tests, is issue 596. The enumeration was checked against planted shapes
earlier counts missed (`open ... or die`,
`close ... or die`, `print {*STDERR}` with and without a space, a joined
list, a parenthesised fallback, `$1`, a sentinel with and without a carried
message, a re-die, a keyword inside a string, `die("...")`, `die qq{...}`,
`die q{...}`, `die sprintf` bare and parenthesised, Perl `croak`,
`CORE::die`, `$x//die`, a trailing-comment die that must not count, a hash
inside a quoted message, a bare-placeholder relay, and generated-Perl,
HTML and match-only heredocs), so none of them counted wrongly or rendered
as fixed text in that pass. That check was of that enumeration, not a gate
standing over later source.

Counting rule, as applied in that enumeration:

- One unit is one source site: a `die`, a `warn` or a direct print to
  standard error, wherever it stands in a statement. Product Perl is
  `lib/**/*.pm`, `app.psgi`, `bin/d2` and `share/private-cli/*`.
  Maintainer Perl is `bin/sync-readme-from-pod`, `script/sync-wiki` and
  the embedded Perl in `script/cpan-audit-project`.
- POD, `__END__` and `__DATA__` tails, non-Perl heredoc bodies and comments
  (full-line and trailing, outside quotes) are stripped. A heredoc whose tag
  names Perl (`PERL`, `PERL_EVAL`, `WATCHER_PERL`) or is the `BLOCK` helper
  template is generated Perl that runs, so its body is scanned like the file
  around it, an interpolating heredoc unescaped to the code it generates.
  That is 14 product sites an earlier count dropped whole: the collector
  launcher (`CommandRunner.pm:694`, `:696`, `:698`), the managed helper
  exec (`InternalCLI.pm:457`), the saved-Ajax program (`PageRuntime.pm:1678`,
  `:1681`, `:1685`, `:1688`, `:1699`, `:1721`, `:1729`, `:1734`) and the
  CODE-block context (`:1879`, and the `__DD_STOP__` sentinel at `:1916`).
  The one match-only heredoc, the `$legacy_block` text at
  `InternalCLI.pm:418` that is searched for and replaced, never run, is
  excluded by name; its die at `:422` is old text, not a site.
  A keyword inside a quoted string is still text, not a site, which is why
  the two standard-error prints inside the quoted generated WebSocket
  producer program are named below by hand instead of counted by shape.
- A literal site carries quoted text of its own. Normalised text replaces
  interpolation, `sprintf` conversions and concatenated expressions with
  `<value>` and `$!` with `<system error>`, so a join separator, a
  `(unknown)` fallback and `$1` never pose as fixed output and a list that
  is the substance of a message never vanishes. A site whose whole
  normalised text is one placeholder has no fixed words and is non-literal,
  however it is quoted (`OpenFileGrep.pm:128`, `FileSlurp.pm:36`,
  `_dashboard-core:1054`); a leading concatenated value is kept, so
  `script/sync-wiki:278`, `:1302` and `:1307` carry their `<value>`.
  Distinct texts are distinct normalised texts.
- Sentinels are literal sites whose text is one internal token, with a
  carried message or not.
  Non-literal sites carry no quoted text: a bare die, a re-die of `$@` or
  an error variable, `die $!`, or helper-computed text. They are counted,
  never dropped.
- User-visible is every product site except sentinels. That is a claim
  about the shape - the text can reach a terminal, a log, a JSON field or
  an API caller, uncaught or caught and surfaced - not a proof that a
  person has seen each one.
- Beside the Perl sites, the same scan counted these surfaces, and only
  these. Literal fields: an `error`, `message`, `detail` or `problem` key
  whose value opens with a quote, `sprintf`, `q` or `qq`, in product Perl
  after the same stripping. WebSocket refusals: `Subscription refused:`
  and `Send refused:` in `WebSocket.pm` after the same stripping. Native:
  the files directly under `xlib/` and `native/`, comments and preprocessor
  lines set aside, calls to `croak`, `ps1_die`, `ps1_die_errno` and
  `fprintf` to standard error, a definition or declaration never counted as
  a call, and at most one of those kinds counted on any one line. Bash:
  `script/cpan-audit-project` alone, its non-comment lines carrying a
  standard-error redirection, 18 in all. Gate exits: the `EXIT_` constants
  in `t/lib/**/*.pm`. No installer shell, no PowerShell and no other shell
  file was scanned.

Returned error strings stand outside the scan altogether: a text a
subroutine returns, pushes onto an error list or stores for a caller to
surface is no die, warn, field or standard-error print at the site that
owns the words, and the first version of this page named no such class.
They are a class now, hand-found below, with no denominator claimed.

Known limits, named so the numbers are not read as more than they are: the
enumeration was a line-oriented scan, not a Perl parser. It does not follow a message
built in a variable across statements, it reads a trailing statement
modifier only at bracket depth zero, and a site spelled through a helper
that is not `die`, `warn`, `croak` or a standard-error print is counted at
the helper. Generated Perl counts only in a heredoc whose tag names Perl or
is `BLOCK`, so a new tag, and program text built in quoted strings (the two
WebSocket producer prints below), stand outside the mechanical count until
named; shell and PowerShell heredocs inside the Perl are not Perl and were
not scanned as Perl. A hash
inside a regex or a `q#..#` string truncates its line as a comment would, and
a keyword after an odd quote on a line is read as string text. The q/qq limit
is wider than that: statements and comments were cut before q/qq literals
were recognised, so a semicolon inside one (`die q{left;right};`) cuts the
statement at the literal's own semicolon and truncates the fixed text, and a
hash inside one (`die q{disk # unavailable};`) truncates it as a comment
would. A site spelled either way can therefore stand below with shortened
words; fixing that in a parser, with tests, is part of issue 596, not
something this page can claim away. The HTTP, browser JavaScript, installer
and exit-code classes below are hand-read from source, not mechanical counts,
and are labelled so: where one of them carries a number, it is a hand-read
count, not a mechanical one, and for the installer routes no exact total is
quoted at all.

Guide check, heredoc sites included: every literal product site enumerated
at `f3d1fec1` has a fixed fragment standing in `Errors.pod` as changed by
the issue 588 corrections, except the test-only hook named below. At the
second read exactly two stood outside it - that hook, and the new
`Menu.pm:308` stop die, which this correction adds to the guide. That is a
check of the corrected guide, not of the base revision: at `cdf579729`
itself `Errors.pod` carried neither the `no input` entry nor the Maven
Central entry; both were added in that correction. An earlier version of this page
claimed that with the heredocs unscanned, and it was false: `no input`, the `stash()` die in both generated
programs (`PageRuntime.pm:1699`, `:1879`), stood nowhere in the guide. It
stands there now, as does the Java source message at
`lib/Developer/Dashboard/CLI/OpenFileJavaSource.pm:69` an earlier check found.
The other heredoc texts were already in the guide under the same normalised
words raised directly elsewhere.

## Classes in the guide

| Class | Count at f3d1fec1 | Where it stands |
| --- | --- | --- |
| Perl product, enumerated, generated Perl heredocs included | 1,549 sites: die 1,492, warn 44, direct standard-error print 13. Literal 1,431, sentinel 8, non-literal 110; 959 distinct normalised literal texts. User-visible by the rule above: 1,541 sites. The 2 quoted-string producer prints in the next row stand beside this count, not in it | Warnings, computed messages, and the areas |
| Standard-error prints | 13 direct sites enumerated, of which one owns literal text (`OpenFileJavaSource.pm:69`, the Maven Central line), one prints a variable-built text of its own (`CLI/Ask.pm:958`, the fixed `Can't exec "<value>": No such file or directory`, in the returned and variable-built class below) and the rest relay text owned elsewhere; plus 2 inside the generated WebSocket producer program (`WebSocket.pm:2378`, `:2379`), 15 in all | Warnings and areas |
| Literal error, message, detail and problem fields, enumerated | 104 in lib (error 90, message 8, problem 3, detail 3, the two `sprintf` certificate details at `Doctor.pm:531` and `:545` included), plus 3 error fields outside lib in `share/private-cli/_dashboard-core:645`, `:648`, `:658`; 107 product field sites in all. The 102 an earlier count quoted reached quoted lib fields only | Areas, Doctor findings |
| C/XS, xlib and native, enumerated | croak 93, one of them the `__GOROUTINE_EXIT__` sentinel at xlib/GoRoutineEvent.h:70 and 92 user text, ps1_die 18 call sites, one of them the forwarding call inside ps1_die_errno at xlib/Ps1Engine.h:225 and 17 direct, ps1_die_errno 23, fprintf to standard error 17, calls only, the two ps1 definitions at xlib/Ps1Engine.h:215 and :224 excluded; the Mac and Windows helpers print nothing of their own, their failures are silent exit codes | Perl modules and the native engine, exit codes |
| HTTP, hand-read | 11 statuses returned (101, 200, 204, 302, 307, 400, 401, 403, 404, 500, 501); no 405, 409, 413, 422, 429, 502 or 503 returned by lib. The served stack still answers a framework 405 where the method name is outside the framework's supported set, and a framework 404 for PUT, DELETE, PATCH, OPTIONS and QUERY where no skill route claims them; those are framework answers beside the 11, stated in the guide and in the routes section's account | HTTP error responses, non-error statuses tabled there too |
| WebSocket, refusal counts enumerated, the rest hand-read | 2 envelope refusal kinds (subscription, send), handshake refusal (2 causes), protocol errors (2 texts), Subscription refused 19 raising sites and Send refused 5, both enumerated in `WebSocket.pm` - the client-side matcher in `share/public/js/websocket.js` raises nothing and is not a twentieth site - 3 closing lines, 6 silent-drop rules, empty close frame, no close codes | WebSocket streams |
| Browser JavaScript, hand-read | D2WS.runCommand 6 rejection kinds (invalid, cancelled, refused, error, connection, timeout), 11 distinct texts in all with the console errors and page-data rejections - `D2WS.runCommand: <value>` is one text at three sites (websocket.js:1665, :2112 refused, :2124 error), not two or three; send() false when not open | Browser and JavaScript errors |
| Ask, model-visible, hand-read | 6 tool refusals, plus the attachment read error | Ask and external backends |
| Doctor, hand-read | 6 finding texts, the textless permission field shape, 3 certificate severities | Doctor findings |
| Native Windows grep, hand-read | The option errors and the 4 file errors | Paths, files and aliases |
| Installers, user route, hand-read | The `install.sh` failure texts and unknown-argument refusal (exit 2), the `install.ps1` thrown texts (no exit statement; PowerShell's code) and notices. No exact total is quoted: the scan covered no installer shell and no PowerShell - its one bash file is the maintainer audit gate below - and the earlier totals are withdrawn | Upgrade and installers |
| Exit codes, hand-read, beside the enumerated gate constants below | 0, 1, 2, 3, 111, 124, 127, 128 + signal, 255, -1 in a result field, the child's own, PowerShell's own. No product 4 or 5; maintainer gates do use them, below | Exit codes |
| Returned and variable-built error strings, hand-found, not counted | No mechanical count, and none claimed. A second hostile read found at least 18 literal returned or pushed sites in no counted class, plus variable-built texts the line scan cannot follow; the sites found are named under Known but not counted below and their texts stand in the guide, but the class has no denominator until issue 596 counts it | Returned and variable-built messages |

This page is a current record at the commit named at the top, not a pinned
one: line citations move when the source moves, and the fix is to
re-enumerate and restamp - by hand-checked enumeration until the issue 596
gate lands, and through that gate after it. A citation that
has drifted from its commit is a defect in this page, not a convention.

## Exclusions, named

Maintainer, CI and Jenkins errors are named-excluded in this list and kept
out of the user guide; the operator reference is the one page that carries
operator material. Test-only hooks are out of the guide and named here.

### Internal, never user text

- Sentinels enumerated, 8 Perl sites and 5 tokens: `__ACTION_TIMEOUT__`
  (ActionRunner.pm:513), `__COLLECTOR_TIMEOUT__` (CollectorRunner.pm:2529,
  CommandRunner.pm:132), `__DD_AJAX_STREAM_DISCONNECTED__`
  (PageRuntime.pm:776, 793), `__STREAMING_COMMAND_TIMEOUT__`
  (SkillManager.pm:1684, StreamDrain.pm:192), `__DD_STOP__`
  (PageRuntime.pm:1916, in the generated CODE-block context, carrying the
  page code's own optional message). In C, counted in the croak 93 above
  and named here: `__GOROUTINE_EXIT__` (xlib/GoRoutineEvent.h:70).
- Non-literal, 110 product sites enumerated (die 97, warn 1, standard-error
  print 12): bare and propagation re-dies, `die $!`, and helper-computed
  text, counted at the helper that owns the words where one exists. The
  earlier split of this class into propagation 66 and computed 20 came
  from a count that is not in the tree and is withdrawn; no split is quoted
  here, because the enumeration behind this page did not classify one, and
  those 110 sites are not listed one by one on this page.
- Test-only hook: `websocket serving setup failed: the ws-setup-fail seam
  is present in the sessions root` (WebSocket.pm:921). It is the one
  literal product site deliberately absent from the guide.
- Vendored `jquery-4.0.0.min.js`; success messages, which are not errors;
  the other tool's own output carried inside a product message. There is
  no `done collecting` text in lib, bin, share, xlib or native; an earlier
  version of this page excluded a message that does not exist.

### Known but not counted: returned and variable-built error strings

Hand-found at `f3d1fec1`, at least these, never a total. Returned or
pushed, 18 literal sites: the filesystem watch texts at
`IndicatorStore/Watch.pm:418`, `:444`, `:450`, `:454`, `:464`, `:470`,
`:486`, `:512`, `:527`, `:533`, `:538`, `:544` and the push at `:556`
(FSEvents and Windows notification failures, surfaced through
`last_error` into warnings elsewhere); the in-place overwrite texts at
`ProcessSupervision.pm:302`, `:306`, `:308`, folded into the die at
`:251`; and the PowerShell-resolve texts at `CollectorRunner.pm:2280`
and `RuntimeManager.pm:5477`, by the same route. Variable-built, the
named scan limit with real texts in it: `Watch.pm:97`, `:272`, `:275`,
`:492`, `CollectorRunner.pm:1799` (`Loop state file <value> was empty`),
`RuntimeManager.pm:6773` and `:6776`, `Web/Server.pm:406`, and
`CLI/Ask.pm:958`. Their texts stand in the guide under Returned and
variable-built messages. What does not stand anywhere is a count of the
class: finding these by hand proves the class exists, not that these are
all of it, and counting it with tests is issue 596 pair work. Until
then neither this page nor the guide promises every error text.

### Maintainer Perl, 71 sites, 60 distinct normalised texts

`script/` and `bin/sync-readme-from-pod`, excluded from the distribution
(dist.ini; EXE_FILES is bin/d2 only). Enumerated at the commit at the top,
line citations included; no instrument in the tree regenerates it yet
(issue 596). The earlier list missed four `open ... or
die` sites and rendered eight messages mangled or truncated.

- `bin/sync-readme-from-pod:17` Missing POD source: <value>
- `bin/sync-readme-from-pod:18` Missing README header: <value>
- `bin/sync-readme-from-pod:19` pod2markdown is required on PATH to sync the checkout manual
- `bin/sync-readme-from-pod:26` pod2markdown failed while generating the checkout manual: <value>
- `bin/sync-readme-from-pod:33` Generated manual has no INTRODUCTION section to keep after the header
- `bin/sync-readme-from-pod:37` Unable to read <value>: <system error>
- `bin/sync-readme-from-pod:53` Unable to write <value>: <system error>
- `bin/sync-readme-from-pod:55` Unable to close <value>: <system error>
- `script/cpan-audit-project:274` Pod::Text security floor failed: module was not loaded from the audited root
- `script/cpan-audit-project:276` Pod::Text security floor failed: loaded version <value> is older than 6.1.1
- `script/sync-wiki:58` sync-wiki needs Pod::Markdown, which is not installed. Install the develop dependencies (cpanm --installdeps --with-develop --with-recommends .) or Pod::Markdown itself, then re-run.
- `script/sync-wiki:76` usage: sync-wiki [--src DIR] [--out DIR] [--allow-dirty] [--allow-unpublished] [--canonical-origin URL]
- `script/sync-wiki:79` source directory not found
- `script/sync-wiki:80` <value> is not a Developer Dashboard checkout
- `script/sync-wiki:172` output directory <value> is the source tree or inside it (<value>); pass --out outside the checkout, because the clean step replaces every top-level Markdown file there.
- `script/sync-wiki:177` output path <value> exists and is not a directory
- `script/sync-wiki:181` <value>/<value>: <system error>
- `script/sync-wiki:188` refusing to clean <value>: its marker <value> does not carry the sync output line, so this script did not write it.
- `script/sync-wiki:212` <value>: <system error>
- `script/sync-wiki:227` refusing to clean <value>: it carries Markdown (<value>) and is neither a wiki clone nor marked sync output, so nothing was deleted.
- `script/sync-wiki:232` refusing to clean <value>: it is not empty and is neither a wiki clone nor marked sync output, so nothing was deleted.
- `script/sync-wiki:247` <value>.sync-wiki.lock: <system error>
- `script/sync-wiki:248` cannot lock <value> for sync: <system error>
- `script/sync-wiki:256` cannot run git: <system error>
- `script/sync-wiki:264` git <value> in <value> could not be run
- `script/sync-wiki:265` git <value> in <value> was killed by signal <value>
- `script/sync-wiki:272` cannot read source commit in <value>
- `script/sync-wiki:277` cannot read git status in <value>
- `script/sync-wiki:278` source tree <value> is dirty, so the pages would not match commit <value>: <value>Commit or stash first, or pass --allow-dirty for branch work.
- `script/sync-wiki:297` origin in <value> is <value>, not the canonical repository <value>: its master cannot certify publication. Clone the canonical repository, name a mirror with --canonical-origin, or pass --allow-unpublished for branch work.
- `script/sync-wiki:315` cannot fetch origin in <value>, so publication cannot be checked; fix the remote, or pass --allow-unpublished for branch work.
- `script/sync-wiki:321` no origin/master in <value>, so publication cannot be checked; fetch first, or pass --allow-unpublished for branch work.
- `script/sync-wiki:330` HEAD <value> is behind origin/master <value>: publishing would roll the wiki backwards. Pull first, or pass --allow-unpublished for branch work.
- `script/sync-wiki:334` HEAD <value> is not an ancestor of origin/master: the footers and raw master links would name an unpublished commit. Push and merge first, or pass --allow-unpublished for branch work.
- `script/sync-wiki:364` cannot snapshot commit <value> from <value>, so the pages cannot be rendered from the commit that was checked.
- `script/sync-wiki:377` <value> is a symlink, not a regular file in the checked commit; the wiki renders only what the commit holds.
- `script/sync-wiki:380` <value> is not a regular file in the checked commit.
- `script/sync-wiki:388` <value>: <system error>
- `script/sync-wiki:399` two sources both produce the wiki page <value>
- `script/sync-wiki:454` <value>: <system error>
- `script/sync-wiki:461` guide lib/Developer/Dashboard/Guide/<value>.pod has no section and title in script/sync-wiki and is not on the exclusion list; place it or exclude it with a reason, never omit it silently.
- `script/sync-wiki:467` script/sync-wiki names guide <value>, but lib/Developer/Dashboard/Guide/<value>.pod does not exist.
- `script/sync-wiki:529` POD errors in <value>: <value>
- `script/sync-wiki:536` leftover POD span in the Markdown from <value>: <value> Fix the source POD; the wiki never patches it over.
- `script/sync-wiki:539` POD ERRORS section in the Markdown from <value>
- `script/sync-wiki:562` section <value> not found in <value>
- `script/sync-wiki:608` cli_commands_markdown: no source directory
- `script/sync-wiki:617` <value>: <system error>
- `script/sync-wiki:685` CLI supplement for '<value>' no longer matches <value>; update cli_commands_markdown
- `script/sync-wiki:766` no usage for <value>
- `script/sync-wiki:867` CLI switchboard form '<value>' no longer in bin/d2; update cli_commands_markdown
- `script/sync-wiki:971` <value>: <system error>
- `script/sync-wiki:975` no authored templates in docs/wiki/
- `script/sync-wiki:979` docs/wiki/<value>.md does not open with <!-- verified-at: HASH -->; name the commit it was verified against, because the footer will not invent one.
- `script/sync-wiki:989` docs/wiki/<value>.md verified-at <value> is not a full 40 character commit id; name the commit a person actually verified it against, in full.
- `script/sync-wiki:996` docs/wiki/<value>.md verified-at <value> is not a commit in this repository; name the commit a person actually verified it against.
- `script/sync-wiki:1042` no modules found under <value>/lib
- `script/sync-wiki:1239` broken links in the generated wiki: <value>
- `script/sync-wiki:1261` <value>: <system error>
- `script/sync-wiki:1271` <value>/<value> is a directory where a generated page belongs; move it aside yourself, because the sync replaces page files only and nothing was touched.
- `script/sync-wiki:1280` <value>/<value>.md: <system error>
- `script/sync-wiki:1282` <value>/<value>.md: <system error>
- `script/sync-wiki:1283` <value>/<value>.md: <system error>
- `script/sync-wiki:1288` <value>/<value>: <system error>
- `script/sync-wiki:1289` <value>/<value>: <system error>
- `script/sync-wiki:1290` <value>/<value>: <system error>
- `script/sync-wiki:1294` <value>: <system error>
- `script/sync-wiki:1300` cannot move standing <value>/<value> aside: <system error>
- `script/sync-wiki:1309` cannot install <value>/<value>: <system error>
- `script/sync-wiki:1326` <value>The previous pages could not all be put back (<value>); they are preserved in <value>/old.
- `script/sync-wiki:1331` <value>The previous pages stand as they were.

### Maintainer gates and drawing scripts

- `script/cpan-audit-project` has its own exit table, hand-read: 0 clean, 1 a
  disposition guard fired, 2 usage, 3 the gate was pointed at the wrong
  subject, 4 the gate could not run at all, 5 advisories were found. It is
  not the only 4 and 5 in the tree, as an earlier version of this page
  said: `t/lib/Local/CoverageGate.pm:68-69` has EXIT_BUSY 4 and
  EXIT_MOVED 5, and `t/lib/Local/CoverageChecker.pm:22` has EXIT_STALE 4,
  all named here and documented on the operator reference.
  No product command exits 4 or 5. The audit script's variables are
  DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT and CPAN_AUDIT_FRESH_DAYS.
- `script/cpan-audit-project` bash standard-error sites, enumerated 18
  (the embedded Perl dies at :274 and :276 stand in the maintainer Perl list
  above; these are the shell around them, maintainer-excluded like the rest
  of the gate): :10 must be invoked through bash; :16 usage; :61 the
  not-an-isolated-root refusal, a heredoc block; :91, :97 and :108 the three
  invalid-exclusion guards (XSendfile, File::Temp, Dancer2 sessions); :113
  cpan-audit not on PATH; :170, :184, :210 and :229 the advisory database
  that cannot be established, parsed, aged or given a whole-number limit;
  :249 the stale-database refusal with its refresh recipe at :250 to :253;
  :283 a relay of the embedded Perl Pod::Text report, no words of its own;
  :360 cpan-audit exited without a single advisory, a heredoc block.
- `script/draw-*.py`, 6 files, hand-read: `no usable font found for <value>; tried:
  <value>. Set D2_FONT_DIR...`

### Jenkins test-node installer routes

`install.sh --jenkins` and `install.ps1 -Jenkins`, hand-read: the
scan counted no installer shell and no PowerShell, so no exact total stands
here and the earlier ones are withdrawn. Texts shared
with the user route (perlbrew init and build failures) stand in the guide
for the user route; the Jenkins-only texts that had leaked into the draft
(network time, sleep, pinned lists, agent root, work folder, the perlbrew
installer pair, the openssl@3 failure, the malformed pinned line) were
removed from the guide at closure.

- `install.sh:1206` install.sh --jenkins: FAILED (exit <value>). This machine is not ready to be a Jenkins test node.
- `install.sh:1233` install.sh --jenkins supports macOS, Debian and Ubuntu only; this machine is '<value>'.
- `install.sh:1240` install.sh --jenkins cannot tell the Debian version; refusing to set up a test node on an unknown Debian.
- `install.sh:1244` install.sh --jenkins supports Debian 13 and later; this machine is Debian <value>.
- `install.sh:1253` install.sh --jenkins cannot tell the Ubuntu version; refusing to set up a test node on an unknown Ubuntu.
- `install.sh:1257` install.sh --jenkins supports Ubuntu 22.04 and later; this machine is Ubuntu <value>.
- `install.sh:1304` Unable to set the network time server
- `install.sh:1306` Unable to turn network time on
- `install.sh:1308` Unable to switch sleep off
- `install.sh:1310` Unable to read the time from <value>
- `install.sh:1332` Unable to install: <value> <value>
- `install.sh:1336` Unable to install: <value> <value>
- `install.sh:1346` Unable to install: <value> <value>
- `install.sh:1366` The perlbrew installer failed
- `install.sh:1368` The perlbrew installer did not create <value>/bin/perlbrew
- `install.sh:1403` Unable to create <value>
- `install.sh:1409` perlbrew init failed while preparing <value>
- `install.sh:1413` perlbrew failed to build <value> under <value>
- `install.sh:1415` perlbrew did not create <value>
- `install.sh:1417` <value> is not Perl <value>; refusing to go on
- `install.sh:1435` Unable to install cpanm <value> into <value>
- `install.sh:1436` cpanm is missing from <value>
- `install.sh:1446` Homebrew openssl@3 was not found; Net::SSLeay cannot be built without it
- `install.sh:1503` Missing pinned list: <value>
- `install.sh:1517` Unable to install pinned distribution <value>
- `install.sh:1527` Missing compiled list: <value>
- `install.sh:1537` Compiled distribution <value> failed its own tests
- `install.sh:1543` Unable to remove the test-only helper <value>
- `install.sh:1546` Unable to write <value>
- `install.sh:1550` Unable to create <value>
- `install.sh:1557` Homebrew openjdk@<value> was not found; install it with 'brew install openjdk@<value>' and run install.sh --jenkins again
- `install.sh:1561` Homebrew openjdk@<value> prefix <value> is not a directory; reinstall it with 'brew reinstall openjdk@<value>' and run install.sh --jenkins again
- `install.sh:1575` Java <value> was not found
- `install.sh:1577` Java did not run: <value>
- `install.sh:1579` <value> is not Java <value>
- `install.sh:1582` <value> is not Perl <value>
- `install.sh:1584` <value> is not cpanm <value>
- `install.sh:1591` (the pinned-list diff itself, to standard error)
- `install.sh:1592` The installed distributions differ from the pinned list <value>
- `install.sh:1597` <value> does not load in <value>
- `install.sh:1599` Missing agent root <value>
- `install.sh:1605` Unable to create a work folder under <value>
- `install.ps1:1078` install.ps1: DD_INSTALL_JENKINS must be 1 or unset, not '<value>'. Nothing was installed or changed.
- `install.ps1:1155` The official Strawberry Perl release feed does not list <value>.
- `install.ps1:1163` Missing <value>
- `install.ps1:1168` <value> is not Perl <value>; refusing to go on
- `install.ps1:1173` <value> is not Strawberry Perl <value>; refusing to go on
- `install.ps1:1186` <value> exists but holds no perl\bin\perl.exe; refusing to install over it
- `install.ps1:1198` Strawberry's own cpanm is missing at <value>
- `install.ps1:1269` Git <value> was not found after its installer ran
- `install.ps1:1329` Java <value> was not found. Unpack a Java <value> runtime into the java21 folder under the home directory, or name its java.exe in DD_INSTALL_JENKINS_JAVA.
- `install.ps1:1343` The pinned lists were not found. Run install.ps1 from a checkout, or name the folder that holds them in DD_INSTALL_JENKINS_LIST_DIR.
- `install.ps1:1356` Missing pinned list: <value>
- `install.ps1:1362` Malformed line in <value>: <value>
- `install.ps1:1386` Unable to ask <value> for its site folder (<value>)
- `install.ps1:1394` Unable to ask <value> for its site folders
- `install.ps1:1520` <value> is not Java <value>
- `install.ps1:1525` <value> is not Git <value>
- `install.ps1:1532` App::cpanminus <value> does not load in <value>
- `install.ps1:1538` These pinned distributions are not recorded as installed: <value>
- `install.ps1:1543` <value> does not load in <value>
- `install.ps1:1548` Missing agent root <value>
- `install.ps1:1586` install.ps1 -Jenkins: FAILED (<value>). This machine is not ready to be a Jenkins test node. (then the error is rethrown)
