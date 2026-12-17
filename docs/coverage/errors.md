# Errors coverage - the denominator (issue 555, AC2)

Verified at master `413db3b919bfe2d4adf488d94d43397033caefbd`, 17 Dec 2026.
The user-facing catalogue is `lib/Developer/Dashboard/Guide/Errors.pod`
(1338 bullets, the same text once per area by design, plus the exit
codes, the JavaScript kinds and the prose shapes); this file is the unit
list behind it: every class, its count, the counting rule, and every
exclusion named. A number without its list is not a denominator.

## Method

Two independent enumerations from code, diffed against the guide, every
unmatched line hand-checked against the source:

- June's hostile enumeration (issue 555 AC2): `errors-enumerate.py` (Perl
  die/warn extraction, POD and comments stripped, trailing conditions cut,
  interpolations normalised to `<value>` and `<system error>`, fragment
  diff against the guide) and `errors-surfaces.py` (error fields, exits,
  C/XS, JavaScript, installers), at this same master.
- Tim's `doc-audit-errors.py` (lib, bin, share/private-cli, app.psgi, xlib,
  native, both installers; POD, heredocs and comments stripped first,
  statement ends quote-aware, one unit one site), re-run at this head.

Re-run at closure: the Perl diff leaves no product message unmatched
except the test seam named below and script renderings where an empty
interpolation splits fixed text (hand-checked: Config.pm:767, JSON.pm:212
and 227, RuntimeManager.pm:588 and 650, SkillManager.pm:2574 and 3148,
WebSocket.pm:2717 - each stands whole in the guide). The fields, native
and JavaScript surfaces leave only the same rendering artefacts, the
sentinel, and the success messages named below.

Counting rules. User-visible: the text can reach a terminal, log, browser,
JSON field or an API caller, uncaught or caught-and-surfaced; argument
errors count, they are the Perl API's contract. Internal: sentinel
control-flow dies caught locally and never printed, propagation or bare
re-dies carrying no new text, and computed text, counted at the helper
that owns the words. No invariant or assertion class exists in the Perl
(zero internal error, invariant, unreachable or BUG messages); Carp is
unused in Perl, croak lives only in XS.

## Classes in the guide

| Class | Count at 413db3b91 | Where it stands |
| --- | --- | --- |
| Perl product die/warn, lib + share/private-cli + bin/d2 | 1,418 sites, 1,324 user-visible, 936 distinct normalised texts (of 1,485 Perl sites in all: die user-visible 1,350, warn user-visible 41, sentinel 8, computed 20, propagation/bare 66; two JavaScript regex lines in Web/App.pm are script false positives, removed) | Warnings, computed messages, and the areas |
| Standard-error prints | 14 sites, all relays except three text owners (Ask Can't exec, skills usage errors, the collector code's own error) | Warnings and areas |
| Error, message, detail and problem fields with literal text | 104 sites, doctor findings and fallback tails included | Areas, Doctor findings |
| C/XS, xlib and native | croak 93 sites (1 sentinel), ps1_die 19, ps1_die_errno 24, fprintf to standard error 17; the Mac and Windows helpers print nothing, their failures are silent exit codes | Perl modules and the native engine, exit codes |
| HTTP | 11 statuses returned (101, 200, 204, 302, 307, 400, 401, 403, 404, 500, 501); no 405, 409, 413, 422, 429, 502 or 503 literal in lib, the served stack still answering the framework 405 for a method name outside its supported set | HTTP error responses, non-error statuses tabled there too |
| WebSocket | 2 envelope refusal kinds (subscription, send), handshake refusal (2 causes), protocol error (2), Subscription refused 20 sites, Send refused 5 sites, 3 closing lines, 6 silent-drop rules, empty close frame, no close codes | WebSocket streams |
| Browser JavaScript | D2WS.runCommand 6 rejection kinds (invalid, cancelled, refused, error, connection, timeout), 12 texts in all with the 2 console errors and the 2 page-data rejections; send() false when not open | Browser and JavaScript errors |
| Ask, model-visible | 6 tool refusals, plus the attachment read error | Ask and external backends |
| Doctor | 6 finding texts, the textless permission field shape, 3 certificate severities | Doctor findings |
| Native Windows grep | the option errors and the 4 file errors (Is a directory, No such file or directory, directory and file system errors) | Paths, files and aliases |
| Installers, user route | install.sh 29 fail sites plus the unknown-argument refusal (exit 2), install.ps1 25 thrown texts (no exit statement; PowerShell's code), 2 notices | Upgrade and installers |
| Exit codes | 0, 1, 2, 3, 111, 124, 127, 128 + signal, 255, -1 in a result field, the child's own, PowerShell's own. No product 4 or 5 | Exit codes |

Landed since the 555 baseline (f664bcc6) and closed here: 472, the three
standing-counter errors in the guide and the state files and fields in
`docs/wiki/File-Layout.md` (write-sequence, write-sequence.lock, the
per-writer pending temporary, last_run.seq; write_seq, write_domain,
capture_seq, capture_domain, terminal_capture_seq,
terminal_capture_domain, terminal_capture_marker - the WriteSequence
module POD is the modules surface, not duplicated here); 535, the
streaming signal exit in full (TERM 143, KILL 137, SEGV 139, core-dump bit
excluded, timeout -1, the no-child 255, Windows untouched); 550, no new
error, warning or exit code (native Mac helper only, and it prints
nothing). The 34-plus concatenation-mangled bullets the hostile read named
are fixed from source; no `<value><value>` stands in the guide.

## Exclusions, named

Scope ruling flagged for Ryan: maintainer, CI and Jenkins errors are
named-excluded in this list and kept out of the user guide, and test seams
are out. If that ruling goes the other way, the lists below are the units
to move, whole.

### Internal, never user text

- Sentinels, 8 Perl sites and 5 tokens, plus 1 XS: `__ACTION_TIMEOUT__`
  (ActionRunner.pm:513), `__COLLECTOR_TIMEOUT__` (CollectorRunner.pm:2515,
  CommandRunner.pm:132), `__DD_AJAX_STREAM_DISCONNECTED__`
  (PageRuntime.pm:776, 793), `__DD_STOP__` (PageRuntime.pm:1916),
  `__STREAMING_COMMAND_TIMEOUT__` (SkillManager.pm:1683, StreamDrain.pm:192),
  `__GOROUTINE_EXIT__` (xlib/GoRoutineEvent.h:70).
- Propagation or bare, 66 sites (die 65, warn 1): no new text, counted at
  the origin.
- Computed, 20 sites: counted at the helper that owns the words (usage
  helpers, the missing-backend and ripgrep messages, the ask usage text,
  page code's own stop message).
- Test seam: `websocket serving setup failed: the ws-setup-fail seam is
  present in the sessions root` (WebSocket.pm:921). Test seams are out.
- Vendored `jquery-4.0.0.min.js`; success messages (the skill
  "successfully" messages, SkillManager.pm:179, 220, 253, 304, 336, 361, 387,
  1166, and `done collecting`), which are not errors; the other tool's own
  output carried inside a product message.

### Maintainer Perl, 67 sites, 58 distinct texts

`script/` and `bin/sync-readme-from-pod`, both excluded from the
distribution (dist.ini; EXE_FILES is bin/d2 only).

- `bin/sync-readme-from-pod:17` Missing POD source: <value>
- `bin/sync-readme-from-pod:18` Missing README header: <value>
- `bin/sync-readme-from-pod:19` pod2markdown is required on PATH to sync the checkout manual
- `bin/sync-readme-from-pod:26` pod2markdown failed while generating the checkout manual: <value>
- `bin/sync-readme-from-pod:33` Generated manual has no INTRODUCTION section to keep after the header
- `bin/sync-readme-from-pod:55` Unable to close <value>: <system error>
- `script/cpan-audit-project:274` Pod::Text security floor failed: module was not loaded from the audited root
- `script/cpan-audit-project:276` Pod::Text security floor failed: loaded version (unknown) is older than 6.1.1
- `script/sync-wiki:58` sync-wiki needs Pod::Markdown, which is not installed. Install the develop dependencies (cpanm --installdeps --with-develop --with-recommends .) or Pod::Markdown itself, then re-run.
- `script/sync-wiki:76` usage: sync-wiki [--src DIR] [--out DIR] [--allow-dirty] [--allow-unpublished] [--canonical-origin URL]
- `script/sync-wiki:79` source directory not found
- `script/sync-wiki:80` <value> is not a Developer Dashboard checkout
- `script/sync-wiki:172` output directory <value> is the source tree or inside it (<value>); pass --out outside the checkout, because the clean step replaces every top-level Markdown file there.
- `script/sync-wiki:177` output path <value> exists and is not a directory
- `script/sync-wiki:181` <value>/<value>: <system error>
- `script/sync-wiki:188` refusing to clean <value>: its marker <value> does not carry the sync output line, so this script did not write it.
- `script/sync-wiki:212` <value>: <system error>
- `script/sync-wiki:227` refusing to clean <value>: it carries Markdown ( , ) and is neither a wiki clone nor marked sync output, so nothing was deleted.
- `script/sync-wiki:232` refusing to clean <value>: it is not empty and is neither a wiki clone nor marked sync output, so nothing was deleted.
- `script/sync-wiki:247` <value>.sync-wiki.lock: <system error>
- `script/sync-wiki:248` cannot lock <value> for sync: <system error>
- `script/sync-wiki:256` cannot run git: <system error>
- `script/sync-wiki:264` git <value> in <value> could not be run
- `script/sync-wiki:265` git <value> in <value> was killed by signal
- `script/sync-wiki:272` cannot read source commit in <value>
- `script/sync-wiki:277` cannot read git status in <value>
- `script/sync-wiki:278` source tree <value> is dirty, so the pages would not match commit <value>: <value> Commit or stash first, or pass --allow-dirty for branch work.
- `script/sync-wiki:297` origin in <value> is  missing , not the canonical repository : its master cannot certify publication. Clone the canonical repository, name a mirror with --canonical-origin, or pass --allow-unpublished
- `script/sync-wiki:315` cannot fetch origin in <value>, so publication cannot be checked; fix the remote, or pass --allow-unpublished for branch work.
- `script/sync-wiki:321` no origin/master in <value>, so publication cannot be checked; fetch first, or pass --allow-unpublished for branch work.
- `script/sync-wiki:330` HEAD <value> is behind origin/master <value>: publishing would roll the wiki backwards. Pull first, or pass --allow-unpublished for branch work.
- `script/sync-wiki:334` HEAD <value> is not an ancestor of origin/master: the footers and raw master links would name an unpublished commit. Push and merge first, or pass --allow-unpublished for branch work.
- `script/sync-wiki:364` cannot snapshot commit <value> from <value>, so the pages cannot be rendered from the commit that was checked.
- `script/sync-wiki:377` <value> is a symlink, not a regular file in the checked commit; the wiki renders only what the commit holds.
- `script/sync-wiki:380` <value> is not a regular file in the checked commit.
- `script/sync-wiki:399` two sources both produce the wiki page <value>
- `script/sync-wiki:451` <value>: <system error>
- `script/sync-wiki:458` guide lib/Developer/Dashboard/Guide/<value>.pod has no section and title in script/sync-wiki and is not on the exclusion list; place it or exclude it with a reason, never omit it silently.
- `script/sync-wiki:464` script/sync-wiki names guide <value>, but lib/Developer/Dashboard/Guide/<value>.pod does not exist.
- `script/sync-wiki:526` POD errors in <value>:
- `script/sync-wiki:533` leftover POD span in the Markdown from <value>: $1 Fix the source POD; the wiki never patches it over.
- `script/sync-wiki:536` POD ERRORS section in the Markdown from <value>
- `script/sync-wiki:559` section <value> not found in <value>
- `script/sync-wiki:605` cli_commands_markdown: no source directory
- `script/sync-wiki:671` CLI supplement for '<value>' no longer matches <value>; update cli_commands_markdown
- `script/sync-wiki:745` no usage for <value>
- `script/sync-wiki:835` CLI switchboard form '<value>' no longer in bin/d2; update cli_commands_markdown
- `script/sync-wiki:919` <value>: <system error>
- `script/sync-wiki:923` no authored templates in docs/wiki/
- `script/sync-wiki:927` docs/wiki/<value>.md does not open with <!-- verified-at: HASH -->; name the commit it was verified against, because the footer will not invent one.
- `script/sync-wiki:937` docs/wiki/<value>.md verified-at <value> is not a full 40 character commit id; name the commit a person actually verified it against, in full.
- `script/sync-wiki:944` docs/wiki/<value>.md verified-at <value> is not a commit in this repository; name the commit a person actually verified it against.
- `script/sync-wiki:990` no modules found under <value>/lib
- `script/sync-wiki:1186` broken links in the generated wiki:
- `script/sync-wiki:1208` <value>: <system error>
- `script/sync-wiki:1218` <value>/<value> is a directory where a generated page belongs; move it aside yourself, because the sync replaces page files only and nothing was touched.
- `script/sync-wiki:1227` <value>/<value>.md: <system error>
- `script/sync-wiki:1229` <value>/<value>.md: <system error>
- `script/sync-wiki:1230` <value>/<value>.md: <system error>
- `script/sync-wiki:1235` <value>/<value>: <system error>
- `script/sync-wiki:1236` <value>/<value>: <system error>
- `script/sync-wiki:1237` <value>/<value>: <system error>
- `script/sync-wiki:1241` <value>: <system error>
- `script/sync-wiki:1247` cannot move standing <value>/<value> aside: <system error>
- `script/sync-wiki:1256` cannot install <value>/<value>: <system error>
- `script/sync-wiki:1273` The previous pages could not all be put back ( , ); they are preserved in <value>/old.
- `script/sync-wiki:1278` The previous pages stand as they were.

### Maintainer gates and drawing scripts

- `script/cpan-audit-project` has its own exit table, the only 4 and 5 in
  the tree: 0 clean, 1 a disposition guard fired, 2 usage, 3 the gate was
  pointed at the wrong subject, 4 the gate could not run at all, 5
  advisories were found; its standard-error texts stand in the script, and
  its variables are DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT and
  CPAN_AUDIT_FRESH_DAYS.
- `script/draw-*.py`, 6 files: `no usable font found for <value>; tried:
  <value>. Set D2_FONT_DIR...`

### Jenkins test-node installer routes

`install.sh --jenkins` (38 fail sites and the FAILED line) and
`install.ps1 -Jenkins` (20 thrown texts and the FAILED line). Texts shared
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
- `install.ps1:1587` install.ps1 -Jenkins: FAILED (<value>). This machine is not ready to be a Jenkins test node. (then the error is rethrown)
