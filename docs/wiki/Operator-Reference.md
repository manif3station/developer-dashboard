<!-- verified-at: 413db3b919bfe2d4adf488d94d43397033caefbd -->
# Operator Reference

Maintainer and operator reference, checked against the repository tree.
This is the one wiki page that carries continuous integration and
release operation; the rest of the wiki is user and technical
documentation, and a test pin keeps it that way.

Read the limits first. Only what the tree proves is stated as fact
here. No live node state, host name, address, account, credential or
secret value appears on this page, and none should be added. Where a
job, workflow or helper is named in prose but no definition stands in
the tree, that is said plainly rather than repeated as current
operation. Test-only hooks a suite sets are not settings and stay out.
Two internal names are excluded by ruling and their internals are not
documented here or anywhere on the wiki: `core-only` and `_exec`.

The maintainer guide itself is
[lib/Developer/Dashboard/Guide/Maintainer.pod](lib/Developer/Dashboard/Guide/Maintainer.pod).
It is linked, not generated as a wiki page, because parts of it claim
live machinery the tree cannot prove and parts have gone stale; the
last section below separates those from what still holds. The
contributor sequence is [Contributing](Contributing).

## What the tree does and does not hold

| Question | Answer from the tree |
| --- | --- |
| Jenkins job definitions | None. There is no Jenkinsfile or job configuration in the repository, so job names, schedules, agents and leg rosters cannot be read from it |
| Jenkins node setup | Yes, in both installers, with pinned module lists under `share/jenkins/` |
| GitHub workflows | None. `.github/` holds only a Dockerfile, so no tag, release or coverage workflow is defined here |
| Coverage gate | Yes, `Local::CoverageGate` under `t/lib/`, with its checker beside it |
| Distribution and CPAN release configuration | Yes, `dist.ini`, `Makefile.PL`, `MANIFEST.SKIP` and the release tests |
| Wiki sync | Yes, [script/sync-wiki](script/sync-wiki) |
| Platform selection for a coverage chain | A selector module under `t/lib/` names five platforms, but no workflow in the tree calls it |

Anything about a running controller, which machines are online, or
what a particular build did must be read from that system at the time,
never from this page.

## Jenkins test nodes: Unix

[install.sh](install.sh) takes exactly one optional argument. No
argument installs Developer Dashboard for the user; `--jenkins` sets
the machine up as a test node instead; anything else is refused with
usage and exit status 2 before anything is changed.

    ./install.sh --jenkins

The route supports macOS, Debian 13 and later, and Ubuntu 22.04 and
later, and refuses a Debian or Ubuntu whose version it cannot tell.
It does not install the dashboard and does not edit shell rc files.
Everything it owns is relative to `HOME`. Its own header states a
second run on a finished node changes nothing, but as built a repeat
run is not a no-op: on macOS it reapplies the network time and power
settings, checks the time server answers again, and runs the Homebrew
install again; on Debian or Ubuntu it runs `apt-get update` and
`apt-get install` again. What is detected and left alone is the built
Perl, the pinned cpanm, distributions already installed, and the
compiled distributions' own tests where their stamp stands, and the
final check runs every time. Plan a repeat run as a real run with
package-manager and settings effects, not as a free check.

In order, it detects the platform; on macOS sets the network time
server, turns network time on, disables sleep, standby, hibernation
and related power settings, and checks the time server answers;
installs system packages; builds Perl; installs cpanm into that Perl;
sets the OpenSSL environment where that applies; installs the pinned
distributions; runs the compiled distributions' own tests; creates
the agent root; and runs a final check. The wrapped install
commands run with standard input closed so no tool can stop to ask
a question, root work goes through non-interactive `sudo` where the
user is not already root, and any failure ends with one FAILED line
saying the machine is not ready. Success ends with one DONE line.

Pinned in the script:

| Item | Value |
| --- | --- |
| Perl | 5.40.5, built by perlbrew under `$HOME/perl5/perlbrew`, version checked exactly before going on |
| cpanm | App::cpanminus 1.7049, inside that Perl |
| Java | Major 21: `openjdk-21-jre-headless` on apt systems, `openjdk@21` on Homebrew |
| Apt packages | build-essential, ca-certificates, curl, git, libcrypt-dev, libexpat1-dev, libssl-dev, pkg-config, zlib1g-dev, plus Java and make |
| Homebrew packages | curl, expat, git, pkgconf, plus Java, openssl@3 and make |
| Agent root | `$HOME/jenkins` |
| Key modules checked at the end | Net::SSLeay, JSON::XS, Test::Pod |

The pinned lists are
[share/jenkins/modules-unix.txt](share/jenkins/modules-unix.txt)
(119 lines at the verified commit) and
[share/jenkins/modules-compiled.txt](share/jenkins/modules-compiled.txt)
(20 lines). Lines are exact CPAN distribution paths, installed in list
order, so a node is built from named archives rather than whatever is
newest that day. Count the files rather than trusting those numbers
after a list changes. Test-only helpers the compiled tests need are
removed again afterwards, and a stamp file in the Perl tree records
that the compiled tests passed.

There is no environment switch for the Unix route: the argument is
the switch. The ordinary installer variables are in
[Environment-Variables](Environment-Variables).

## Jenkins test nodes: Windows

[install.ps1](install.ps1) carries the matching route as `-Jenkins`,
or `DD_INSTALL_JENKINS=1` for the piped form, which cannot take a
switch. Without the switch and without the variable the installer
runs exactly as it did before the route existed. The switch is read first
and wins outright, so `-Jenkins` beside a nonsense variable still runs the
route. Without the switch, an empty or whitespace variable counts as
unset, a padded `1` is trimmed and accepted, and any other value throws
before anything is installed or changed. The route does not install the dashboard and
does not edit any PowerShell profile.

| Variable | Meaning |
| --- | --- |
| `DD_INSTALL_JENKINS` | `1`, padded or not, selects the test-node route where no switch can be given; unset, empty or whitespace does not; anything else is refused, unless `-Jenkins` was given - the switch is case-insensitive - which wins before the variable is read |
| `DD_INSTALL_JENKINS_JAVA` | Path to the Java 21 `java.exe`, tried before the `java21` folder under the home directory and `PATH`. The route finds Java, it does not install it: with none found it throws and names both places to put one |
| `DD_INSTALL_JENKINS_LIST_DIR` | Folder holding the pinned lists, where the script was not run from a checkout. Default is `share\jenkins` beside the script; missing lists throw |
| `DD_INSTALL_JENKINS_AGENT_ROOT` | Agent folder to create. Unset means none is created and the run says so; unlike the Unix route there is no default |

Pinned in the script: Strawberry Perl 5.38.2.2 at `C:\Strawberry`
(Perl 5.38.2, build string checked as well as the version), Git for
Windows 2.56.1.windows.1 from its pinned installer address rather
than a latest-release resolver, Java major 21, App::cpanminus 1.7049,
and the same three key modules. An existing `C:\Strawberry` with no
`perl\bin\perl.exe` is refused rather than installed over. Lists are
[share/jenkins/modules-windows.txt](share/jenkins/modules-windows.txt)
(118 lines at the verified commit) and
[share/jenkins/modules-compiled-windows.txt](share/jenkins/modules-compiled-windows.txt)
(19 lines), each line checked against the exact distribution path
shape. The final check covers Java, Git, the Perl, cpanm, every pinned
distribution recorded as installed, the key modules loading, and the
agent root where one was named. One DONE or FAILED line ends the run,
and the unique work folder is removed either way.

One contradiction stands in the tree and is not smoothed over here:
the product floor is Perl 5.40.0 in `Makefile.PL`, `cpanfile` and
`dist.ini`, and the Unix node builds 5.40.5, but the Windows node
route pins Strawberry 5.38.2.2. A machine set up by that route
therefore carries a Perl below the declared floor. Treat the Windows
pin as stale until it is moved, and do not read a result from such a
node as proof against the floor.

## Proof legs and platform names

No leg roster is defined in the tree. The nearest thing is
`Local::CiPlatformSelector` under `t/lib/`: given a file of Git tag
names pointing at a commit, it prints five assignments in a fixed
order, `mac`, `ubuntu_amd64`, `ubuntu_arm64`, `win_amd64` and
`win_arm64`, each `true` or `false`. Those underscore names are the
output keys only. The input tags it accepts are hyphenated: `mac`,
`ubuntu-amd64`, `ubuntu-arm64`, `win-amd64` and `win-arm64`. Exact
tag matches select stages, unrelated tags including version tags are
ignored, and no matching tag selects all five - so an underscore
spelling such as `ubuntu_amd64` written as a tag matches nothing,
and on its own selects all five, where `ubuntu-amd64` selects that
one stage. Its own documentation describes a GitHub
Actions selector job and a five-stage coverage chain, but no workflow
in this tree calls it, so it proves the names and the selection rule,
not that any stage runs anywhere today.

The maintainer guide names a shared Jenkins job and a live roster,
including a defined Windows arm64 leg it says has never been live.
None of that can be checked from the repository. Read it as the
guide's claim at the time it was written, and check the controller
before relying on a leg.

What the tree does prove about platforms is in
[Platform-Differences](Platform-Differences), the installer routes
above, and `Makefile.PL`: the macOS and Windows system menu helpers
are always in the build, the Linux helper target is omitted with a
notice where pkg-config or its modules are missing, and
`DD_REQUIRE_SYSTEM_MENU_HELPER=1` makes that omission a configuration
failure instead. The supported system menu is macOS only; helper
source still shipping for other systems is build machinery, not a
supported menu.

## Tests

    prove -lr t

from the repository root runs the full Perl suite. Two staging facts
matter before blaming the code. The contributor procedure for the
design conformance harness is Node and jsdom staged outside the
checkout, with `DD_JSDOM_NODE_MODULES` naming that `node_modules`
directory by absolute path. As built there is a fallback: where that
variable is unset, the harness also accepts `node_modules/jsdom` at
the repository root. In Node's eyes that root copy is not merely a
fallback, though. The harness passes the selected directory as
`NODE_PATH`, and by default Node resolves `node_modules` in the
ancestors of the render driver's real path before `NODE_PATH`. The
driver lives in `t/lib/Local/`, so where no symlink intervenes that
chain is longer than the checkout: a resolvable
`node_modules/jsdom` in `t/lib/Local/`, `t/lib/`, `t/`, the
repository root, or any directory above the checkout, right up to
the filesystem root, can win even where `DD_JSDOM_NODE_MODULES` is
set, nearest first. The renders can then use a different jsdom from
the one the operator selected. Removing a root installation alone
therefore does not settle it. Resolve the driver's real path first
- `t/lib/Local/conformance-render-driver.js` with every symlink in
it resolved, for example by `realpath` where that tool stands - and
check the ancestors of that path, not the ancestors of the path you
typed. A checkout reached through a symlink can sit in reality
under different directories, and by default Node loads its main
module from the real path, so a copy above the real checkout can
win while every visible ancestor looks clean, and a copy above the
symlink alone does not. The harness does not clear `NODE_OPTIONS`,
so where that variable carries `--preserve-symlinks-main` Node
keeps the path it was given instead: drop that flag for the run, or
check both chains. Where the external staging must be the one
used, check every ancestor in the chain that applies for
`node_modules/jsdom` and clear or move the checkout away from any
copy found, since an ancestor above the checkout may not be yours
to delete. The shadowing is not wholly silent where the deadline
pin in the same test runs: that pin puts a delaying shim first on
`NODE_PATH` and asserts the shim left its load marker, so an
ancestor copy resolving first shows up as that marker assertion
failing. A root
`node_modules` tree does not leak into the release either: `dist.ini`
and `MANIFEST.SKIP` both exclude it. External staging stays the
procedure to follow; the fallback is what the code tolerates, not
the setup to copy.

The gate's named assertion is not by itself proof that staging is
missing. It fails, rather than skipping, whenever no rendered page
comes back: Node missing or jsdom unresolvable, but also a launch
failure, a render that exceeds its deadline, a driver error such as
a page that never builds, or empty output. For a deadline, launch or
driver failure the test first prints a diagnostic saying the
script-executing read did not produce the rendered page, carrying
the driver's error or the deadline it exceeded; read that diagnostic
before attributing the failure to staging. Where Node itself is not
found there is no driver diagnostic to read. See
[Contributing](Contributing). And the two Auth files the maintainer
guide names probe a child process first where a second libcrypto can
abort the load: only the affected classification skips, any other
probe failure is an error.

`Devel::Cover` is not one rule across the sources. `Makefile.PL` and
`cpanfile` require it for tests only where the system is not Windows;
`dist.ini` lists it under test prerequisites with no platform
condition. It is never an end-user runtime dependency.

## Coverage gate

The gate is `Local::CoverageGate`, run from the checkout it belongs
to:

    perl -It/lib -MLocal::CoverageGate -e 'exit Local::CoverageGate::main(@ARGV)' -- [options] [test paths]

Check the entry form in the module before copying it into automation;
the maintainer guide shows the no-argument form. Options are
`--database DIR` (default `cover_db`), `--jobs N` (default 8, must be
positive), `--dry-run` (print the resolved environment and commands,
run none) and `--help`. Test paths default to the whole `t/` tree.

It refuses where the working directory is inside a different checkout
from the module's own, so a gate never grades another tree by
accident. It checks that this process and its children resolve the
same Devel::Cover install, and that an existing database stamp agrees,
before running anything. Then, as one process so every command
inherits one environment: drop the database, run the ordinary tests
under Devel::Cover, run the separated tests without the coverage hook,
collect the `lib/` text report with gcov output off, and judge all
four metrics, statement, branch, condition and subroutine, at 100.0.
That 100.0 is what the code enforces; any lower working threshold a
team uses is process, not this gate.

Separation is by reach, not by a short list alone. A file that starts
the GoRoutine engine in its own process runs uninstrumented, because
the coverage hook cannot survive the interpreter clone; detection
reads the file's own code and one level of `t/lib` helpers, over a
named floor of nine files. The maintainer guide's "three ithread
tests" is stale. Separated tests are still mandatory: a failure in
either suite prevents a verdict. With more than one job, a few named
files are pinned sequential by prove rules and the rest run parallel.

Locks: one gate at a time per database, the legacy lock name honoured
for the default database, and a host lock outside a harness so two
tools on one machine cannot run suites over each other.
`DD_SUITE_LOCK` names that host lock path where the default is not
wanted. A tree that moves during the run is reported as moved rather
than graded. Exit statuses in the code: 0 clean, 1 a genuine
shortfall, 2 the gate could not run, a suite step failed, or the
report could not be read, 3 the instrument could not read its own
database, 5 the tree moved, and 255 where the checker itself died.
Status 4 is spent twice and the printed line decides which: the gate
returns it for busy locks, and the checker returns it for stale
uncoverable annotations, marked unreachable but reached. The module's
own usage text lists only 0 to 3 and still names a
`script/check-all-metric-coverage` that does not exist; the checker
is `Local::CoverageChecker` beside the gate. Both are stale wording,
not behaviour.

On Windows, `DD_NATIVE_PROVE_SCRIPT` and `DD_NATIVE_COVER_SCRIPT` may
name the native prove and cover scripts to run through the current
Perl, where the extensionless launchers cannot be used; a named
script that is missing is an unusable gate, not a fallback. They are
ignored on other systems and in a dry run.

## Dependency audit

[script/cpan-audit-project](script/cpan-audit-project) takes exactly
one argument, an isolated Perl library root, and must run under bash:

    cpanm --installdeps --local-lib-contained local .
    script/cpan-audit-project local/lib/perl5

It is fail-closed about its subject. A root outside the checkout is
refused as a shared CPAN tree unless
`DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT=1` says explicitly that the root
really is isolated; advisories in a shared tree are not the product's
exposure. Disposition guards re-check that the code paths behind
`cpan-audit-exclusions.txt` are still not activated, and a missing
`cpan-audit` is "audited nothing", never clean. Exit statuses are
distinct on purpose: 0 clean, 1 a disposition guard fired, 2 usage
error, 3 wrong subject, 4 the gate could not run, 5 advisories found.
For the different question of a shared tree, the script itself points
at `Local::DeclaredChainAudit`, which walks the transitive runtime
closure of the declared chain.

## Building and releasing

Version lives in `lib/Developer/Dashboard/Version.pm`;
`Makefile.PL` reads it from there, the main module exposes the same
scalar, and `dist.ini` carries the same number. `t/15-release-metadata.t`
holds those together, checks every module under `lib/` carries the
release version, and checks `README.md` matches the generated output
exactly where pod2markdown is available. Do not bump a version by
editing one file and hoping.

    dzil clean
    dzil build

[dist.ini](dist.ini) is the packaging truth: GatherDir exclusions,
ShareDir, ManifestSkip, metadata, prerequisites, and an explicit
UploadToCPAN releaser for a deliberate release command. Excluded from
the distribution, among others: `docs/`, `script/`, `integration/`,
`updates/`, `.github/`, `README.md`, the README sync script, local
and coverage trees, and the named browser-automation tests with their
Node drivers, so they never reach CPAN Testers or a user install.
`MANIFEST.SKIP` carries its own list; read both before claiming what
a tarball holds, and prove it from a built tarball's contents where
it matters. Note that ordinary tests are not excluded by `dist.ini`
as it stands, whatever older process notes say: the named
browser-automation files are.

After a build:

    prove -lv t/36-release-kwalitee.t

That gate skips cleanly without Module::CPANTS::Analyse or without a
tarball, then requires exactly one `Developer-Dashboard-X.XX.tar.gz`,
at most one unpacked build directory matching it, and every kwalitee
indicator passing. [Contributing](Contributing) adds the human
sequence: tests, coverage, documentation, `FIXED_BUGS.md` and
`Changes`, rebuild keeping only the latest tarball, and the
blank-environment integration run.

No upload command, tag workflow or release automation is defined in
the tree. The maintainer guide describes pushing a version tag so a
tag-triggered GitHub workflow publishes tarball, checksum, signature
and provenance assets, and a module POD elsewhere mentions GitHub
Actions building and PAUSE upload variables. With no workflow here,
those are unverified descriptions of machinery outside this
repository, and no credential name or value is repeated on this page.
A release is deliberate: build, check the tarball, then use whatever
releaser the maintainer actually holds, verified at the time.

The blank-environment check is
`integration/blank-env/run-host-integration.sh`. Given `TARBALL` it
uses that archive; otherwise it installs Dist::Zilla into a local
`.perl5` where needed, removes earlier build artefacts, builds, and
exports the newest tarball as `DASHBOARD_TARBALL`. It then runs the
post-build guard test and builds and runs the blank container through
Docker Compose. Other `integration/` scripts are smoke machinery for
particular hosts; they are not a standing proof roster, and a
container or emulator result is not a native leg.

## Repository scripts

| Script | What it does |
| --- | --- |
| [script/sync-wiki](script/sync-wiki) | Regenerates this wiki from the repository. Below |
| [script/cpan-audit-project](script/cpan-audit-project) | The dependency audit above |
| `script/draw-*.py` | Six diagram generators: collector flow, Docker Compose layering, env layers, namespacing map, runtime lifecycle, skills flow. Each header names its usage; the images they produce are what the guides carry |
| [bin/sync-readme-from-pod](bin/sync-readme-from-pod) | Regenerates `README.md` from `docs/readme-header.md` and the main module POD, from the INTRODUCTION section on. Needs pod2markdown on `PATH`; `--stdout` renders without writing. Excluded from the distribution |
| [bin/d2](bin/d2) | The product command, not tooling: [CLI-Reference](CLI-Reference) and [CLI-Commands](CLI-Commands) |

`script/` and `docs/` do not ship, so tests over them skip cleanly in
a tarball. Operator-local tooling outside the repository is exactly
that: one test file notes such specs are not reachable from this tree
and skips, so nothing here documents them.

## Wiki sync operation

The repository is the source of truth and the wiki is never
hand-edited. Fix the POD or the authored template, then:

    script/sync-wiki --out <wiki clone>

Options: `--src DIR`, `--out DIR`, `--allow-dirty`,
`--allow-unpublished` and `--canonical-origin URL`. The two allow
flags are for branch work and tests only. A publishing run is clean
and published by default: a dirty tree dies, origin must be the
canonical repository rather than a fork, master is fetched by an
explicit refspec, and a HEAD that is not `origin/master` dies whether
it is ahead unpublished or behind and about to roll the wiki
backwards. A clean run renders an immutable snapshot of the commit it
checked, so an ignored file cannot reach the pages. It needs
Pod::Markdown, a develop recommendation, never a product dependency.

Everything is generated and checked in memory first, POD errata,
leftover spans, page links, anchors and raw master files, and only
then staged and installed, stale pages last. A failed install puts the
previous pages back and says they stand as they were - where it can. The
one failure mode an operator most needs is the other one: where a new page
cannot be unlinked or an old one cannot be moved back, the sync dies naming
the stranded files and says they are preserved in the staging folder's
`old/` directory, which it deliberately does not clean up. That message
overstates it, twice. `old/` holds only old copies: the pages that could
not be moved back, and the old copy of a replaced page whose new copy could
not be unlinked and still stands in the output. A brand-new page - or the
sync marker - that could not be unlinked is named in the same stranded list
and has no copy in `old/` at all, because there was no previous one; it
stands only in the output, where it does not belong. Every page restored
successfully, and every page never moved, is already in the output
directory. So `old/` alone is not a complete backup, and recovery is not
simply the two locations together: put the `old/` copies back over the
output, and remove any named file that has no `old/` copy. The message is
the only pointer to that staging folder. The output directory is guarded: the
source tree or anything inside it is refused however spelled, and a
standing directory is cleaned only where it is empty, a clone of this
wiki by its origin, or marked sync output by an earlier run. Two runs
into one output serialise on a lock beside it. Guides and templates
are discovered: a guide with no placement and no exclusion reason
dies by name, and a template without a full verified-at commit id
dies too. Generated footers name source and commit; authored footers
keep the template's own verified-at hash and are never restamped; the
sidebar carries no footer.

After pushing a wiki clone, read the changed pages back and check
footers against what each kind of page carries. The coverage record,
including what is excluded and why, is `docs/wiki/INVENTORY.md` in the
repository; it is a record, not a page.

## Operator environment variables

Product and installer variables are in
[Environment-Variables](Environment-Variables). The operator-facing
ones this page adds:

| Variable | Read where | Meaning |
| --- | --- | --- |
| `DD_INSTALL_JENKINS` | `install.ps1` | `1`, padded or not, selects the Windows test-node route; unset, empty or whitespace does not; any other value is refused, unless `-Jenkins` was given - the switch is case-insensitive - which wins before the variable is read |
| `DD_INSTALL_JENKINS_JAVA` | `install.ps1` | Java 21 `java.exe` path, tried first |
| `DD_INSTALL_JENKINS_LIST_DIR` | `install.ps1` | Folder holding the pinned lists |
| `DD_INSTALL_JENKINS_AGENT_ROOT` | `install.ps1` | Agent folder to create; no default |
| `DD_REQUIRE_SYSTEM_MENU_HELPER` | `Makefile.PL` | `1` makes a Linux helper that cannot be built - `pkg-config` missing, or GTK 3 and Ayatana not found through it - or an unsupported operating system, a configuration death; without it the helper is skipped with a printed reason. It checks nothing on macOS or Windows |
| `DD_JSDOM_NODE_MODULES` | Conformance harness | Absolute path to jsdom staged outside the checkout |
| `DD_SUITE_LOCK` | Coverage gate | Host lock path, outside a harness |
| `DD_NATIVE_PROVE_SCRIPT` | Coverage gate, Windows | Native prove script run through the current Perl |
| `DD_NATIVE_COVER_SCRIPT` | Coverage gate, Windows | Native cover script, the same way |
| `DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT` | Audit script | `1` confirms an external root really is isolated |
| `TARBALL` | Blank-environment script | Archive to test instead of building one |
| `DASHBOARD_TARBALL` | Set by that script | The archive under test, handed to the container flow |

Test-only hooks, variables the program uses to talk to itself, and
credential variables are deliberately not listed.

## Stale and unverified, named

- The Windows test-node Perl pin, 5.38.2.2 against a 5.40.0 floor.
- The maintainer guide's live Jenkins roster, offline leg, runner
  setup detail and tag-triggered release workflow: no definition in
  the tree proves any of it today.
- The maintainer guide's three separated ithread tests: detection
  plus a named floor of nine now.
- The maintainer guide's authenticated push helper and Scorecard
  sequence: no such helper or workflow stands in the tree.
- The coverage gate usage text: a checker script path that does not
  exist, and exit statuses 4, 5 and 255 unlisted, and 4 spent twice.
- The platform selector's GitHub Actions chain: the selector stands,
  the workflow does not.
- [Contributing](Contributing) still says update documentation in
  `doc/`, where the tree holds `docs/`.
- `AGENTS.md` in the repository carries older version, Perl and
  workflow claims and is team instruction, not product documentation;
  nothing on this page is taken from it.

See [Contributing](Contributing), [Security](Security),
[Setup](Setup), [Installation](Installation),
[Platform-Differences](Platform-Differences),
[Environment-Variables](Environment-Variables) and [Home](Home).
