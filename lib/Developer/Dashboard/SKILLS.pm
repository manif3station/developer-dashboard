package Developer::Dashboard::SKILLS;

use strict;
use warnings;

our $VERSION = '6.59';

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::SKILLS - shipped skill authoring reference for Developer Dashboard

=head1 SYNOPSIS

  # Read the long-form guide in the repository root
  perldoc Developer::Dashboard::SKILLS

Skill lifecycle:

  d2 skills install git@github.com:user/example-skill.git
  d2 skills install /absolute/path/to/example-skill
  d2 skills install --ddfile
  d2 skills install
  d2 skills list
  d2 example-skill.hello arg1 arg2
  d2 skills uninstall example-skill

=head1 DESCRIPTION

This module is documentation-first. It exists to ship a human-readable skill
authoring reference with the distribution and to keep that installed reference
available even when a machine no longer has the source checkout.

Use a skill when you want a Git-backed package that can ship:

=over 4

=item *

isolated CLI commands

=item *

skill-local hook files with C<RESULT>, C<LAST_RESULT>, and explicit
C<[[STOP]]> control

=item *

browser pages rendered from C</app/E<lt>repo-nameE<gt>> and
C</app/E<lt>repo-nameE<gt>/E<lt>idE<gt>>

=item *

skill-local saved Ajax handlers rendered from
C</ajax/E<lt>repo-nameE<gt>/...>

=item *

skill-local public assets rendered from
C</js/E<lt>repo-nameE<gt>/...>, C</css/E<lt>repo-nameE<gt>/...>, and
C</others/E<lt>repo-nameE<gt>/...>

=item *

collectors and indicator definitions in skill-local C<config/config.json>
that join the managed fleet under repo-qualified names

=item *

an isolated config, docker, state, logs, system-package, and local dependency
root

=back

=head1 QUICK START

Create a Git repository with at least:

  example-skill/
  |-- cli/
  |   `-- hello
  |-- config/
  |   `-- config.json
  `-- dashboards/
      `-- welcome

Install it:

  # from Git
  d2 skills install file:///absolute/path/to/example-skill
  # or from a direct checked-out local repo with .git/ and .env VERSION=...
  d2 skills install /absolute/path/to/example-skill
  # or install several sources in one ordered batch
  d2 skills install browser foo/bar git@github.com:user/example-skill.git
  # singular skill is an alias for skills management commands
  d2 skill list

Repeated C<d2 skills install ...> calls reinstall or refresh the
isolated installed copy instead of failing on an existing repo name, using
C<rsync> when it is available for direct local checkouts and a built-in Perl
tree-copy fallback when it is not. Each explicit install, including every
source in a multi-source command, also appends the exact source to the home
root F<~/.developer-dashboard/ddfile> unless the same non-comment entry
already exists. Bare C<d2 skills install> reads that root F<ddfile>
and reinstalls every listed source into the home skills root. It is not one
update command for every installed copy: a copy an explicit install placed
in a deeper project layer is not refreshed by it, and lookup checks the
deepest layer first, so that stale copy can shadow the updated home copy
until the source is installed again from inside that layer, and sources a
C<--ddfile> manifest installed are not registered in the root F<ddfile> at
all. Install prints a progress rundown before long work
starts and defaults to a table summary with each skill's F<.env> C<VERSION>
before and after the install; first-time installs from that root F<ddfile>
still report C<installed> even when the skill ships no F<.env> C<VERSION>
metadata. Pass C<-o json> for the raw result payload.
C<d2 skill> is only a singular alias for the
skills management command family; installed commands still use the dotted
C<d2 E<lt>skillE<gt>.E<lt>commandE<gt>> form. If the home runtime
already has F<~/.developer-dashboard/.gitignore>, each install also appends
C<skills/E<lt>repo-nameE<gt>/> without duplicates so cloned skill trees stay
out of runtime Git status. An existing F<~/.developer-dashboard/.gitiignore>
spelling is honored for compatibility.

Run an operator manifest install from the current directory:

  d2 skills install --ddfile

If F<ddfile> exists there, each listed source installs into the base
home-layer skills root at
F<~/.developer-dashboard/skills/E<lt>repo-nameE<gt>/> even when the command is
run from a deeper child F<.developer-dashboard/> layer. If F<ddfile.local>
exists there, each listed source installs into the current directory's nested
F<skills/E<lt>repo-nameE<gt>/> tree instead. When both manifests are present,
F<ddfile> runs first and F<ddfile.local> runs second. Repeated
C<d2 skills install --ddfile> runs also act as reinstall and refresh
for existing targets.

Run its command:

  d2 example-skill.hello

Open its bookmark:

  /app/example-skill
  /app/example-skill/welcome
  /ajax/example-skill/status?type=text
  /js/example-skill/app.js

=head1 LAYOUT

Installed skills live under the active C<DD-OOP-LAYERS> skills roots such as
F<~/.developer-dashboard/skills/E<lt>repo-nameE<gt>/> or
F<E<lt>projectE<gt>/.developer-dashboard/skills/E<lt>repo-nameE<gt>/>.
Installing a skill writes into the deepest participating layer. Resolving a
skill by repo name also follows C<DD-OOP-LAYERS>, so the deepest matching repo
name is the active skill and shadows the same repo name from higher layers.

The prepared layout is:

=over 4

=item B<cli/>

Executable skill commands. These are run through
C<d2 E<lt>repo-nameE<gt>.E<lt>commandE<gt>> and are not installed
into the system PATH. Nested skill trees under
C<skills/E<lt>repo-nameE<gt>/cli/> also stay reachable through the same dotted
syntax across multiple nested levels, so C<skills/foo/skills/bar/cli/baz> is
invoked as C<d2 E<lt>repo-nameE<gt>.foo.bar.baz>.

=item B<cli/E<lt>commandE<gt>.d/>

Executable hook files for a command. They run in sorted order before the main
command. Their results are serialized into C<RESULT>, the immediate previous
hook is exposed through C<LAST_RESULT>, and oversized hook payloads spill into
C<RESULT_FILE> or C<LAST_RESULT_FILE> before later skill hook or command execs
would hit the kernel arg/env limit. Later hooks stop only when a hook writes
C<[[STOP]]> to C<stderr>. Executable F<.go> hooks run through C<go run>.
Executable F<.java> hooks compile with C<javac> and then run through C<java>.

=item B<config/config.json>

Skill-owned JSON config. Developer Dashboard guarantees the file exists, does
not impose a rich schema, and merges it into the effective d2 config
under C<_E<lt>repo-nameE<gt>>. If the skill declares C<collectors> there,
those collectors join the normal managed fleet under names such as
C<example-skill.status>, so serve, restart, stop, prompt rendering, and
browser status treat them the same way they treat system-owned collectors.

=item B<config/docker/>

Reserved root for skill-local Docker or Compose files. The dispatcher exposes
this path through C<DEVELOPER_DASHBOARD_SKILL_DOCKER_ROOT>, and docker service
lookup includes installed skill docker roots from each participating runtime
layer instead of treating the home skill tree as the only skill-docker source.

=item B<dashboards/>

Bookmark instruction files shipped by the skill, including
C<dashboards/index> for C</app/E<lt>repo-nameE<gt>>.

Top-level skill routes are:

=over 4

=item *

C</app/E<lt>repo-nameE<gt>> and C</app/E<lt>repo-nameE<gt>/E<lt>pageE<gt>>

=item *

C</ajax/E<lt>repo-nameE<gt>/E<lt>fileE<gt>>

=item *

C</js/E<lt>repo-nameE<gt>/E<lt>fileE<gt>>,
C</css/E<lt>repo-nameE<gt>/E<lt>fileE<gt>>, and
C</others/E<lt>repo-nameE<gt>/E<lt>fileE<gt>>

=back

Nested child skills under C<skills/E<lt>sub-skillE<gt>/> extend those same
prefixes, for example
C</app/E<lt>repo-nameE<gt>/E<lt>sub-skillE<gt>>,
C</ajax/E<lt>repo-nameE<gt>/E<lt>sub-skillE<gt>/E<lt>fileE<gt>>, and
C</js/E<lt>repo-nameE<gt>/E<lt>sub-skillE<gt>/E<lt>fileE<gt>>.

=back

=head2 Dancer2 extensions

A skill may provide F<lib/Dashboard.pm> to register routes, settings, and
request hooks on the shared C<DeveloperDashboard> Dancer2 app. The module is
loaded once while the web server constructs its PSGI app at startup; module
top-level code is not re-evaluated for each request. Registered hooks such as
C<before> still run for each request.

Use Dancer2's C<hook> declaration (not a bare C<before =E<gt> sub { ... }>
expression) to set app variables or response headers:

  use Dancer2 appname => 'DeveloperDashboard';
  hook before => sub {
      var foo => 'bar';
      response_header 'Content-Security-Policy'
          => "script-src 'self' 'unsafe-inline' 'unsafe-eval'";
  };

Skill bookmark CODE can read the current request's variable by importing the
same app:

  use Dancer2 appname => 'DeveloperDashboard';
  print var('foo');

For headers also supplied by the dashboard defaults, the value set by the
skill before hook takes precedence; a header explicitly returned by the
backend takes precedence over both. Adding C<unsafe-eval> weakens the browser's
script policy for that response, so only trusted skill code should request it.

Developer Dashboard resolves the longest installed skill prefix first and, if
the skill-local ajax or public asset file does not exist, falls back to the
normal nested saved-bookmark file path instead of assuming the leading path
segments must always belong to a skill.

Optional C<config/routes.json> metadata can also publish canonical custom
paths for skill-local C<dashboards/> pages, C<dashboards/ajax/*> handlers, and
C<dashboards/public/*> assets. The flat schema is a JSON object whose keys are the
public custom paths and whose values are either one smart local route string
such as C</ajax/status> or an object with C<to> plus an optional C<type>; a
typed schema with aliases also stands, below, and one file must not mix
them. When
this metadata exists, skill pages emit the declared canonical custom Ajax path
instead of the default C</ajax/E<lt>repo-nameE<gt>/...> url. The smart
longest-prefix C</app/...>, C</ajax/...>, C</js/...>, C</css/...>, and
C</others/...> routes still stay the parent resolvers.

A custom path is reached only where no dispatcher pattern matches at
all, which is stricter than fallback after a miss: a missing smart-route
target, an exact route and C<POST /action> return their handler result,
404 included, and never fall through, so a declared custom path under a
matching pattern is silently dead and C</> is unreachable as one. Two
schemas stand and one file must not mix them: the flat public-path schema
above, and a typed C<{version: 1, kind: {target: {path, aliases, type}}}>
schema with aliases. An invalid or mixed file, an unknown typed
top-level key, an unknown field in a flat object entry, a duplicate
target within one flat file, or a duplicate path or alias among the
entries kept for one skill and kind dies rather than being skipped.
Duplicate-target rejection stops at that one flat manifest: where two
layers of the same skill declare the same target for one kind, the
first layer in lookup order wins and the later entry is silently
skipped before its paths are checked, so only the winning definition
is available and no error is raised. An extra field inside a typed entry is not checked at all: it
is silently ignored, so a misspelt C<tyep> does not fail and simply
leaves the configured type unset. Precedence is runtime before
skills, then skill name,
then kind order app, ajax, js, css, others; across skills the first match
wins. A flat skill Ajax entry defaults to C<json> and a typed one has no
such default; flat refuses C<type> for app, js and css, typed for app only,
and a typed js or css type is applied to a served skill asset. A configured
skill type also applies to the direct smart path, not only the alias. A
missing skill Ajax file under a custom route keeps the configured type on
the saved fallback, where a missing static asset drops it. A runtime route
is re-dispatched and that escapes the declared kind, as-built behaviour to
know and not a design to build on: an app target ending C</edit> or
C</source>, a POST C<x/action/y>, an ajax C<singleton/stop> and a js
C<jquery.js> dispatch as those routes, and a skill app target of
C<bookmarks> returns the JSON bookmark list.

A flat skill-owned Ajax custom route defaults to C<json> unless an
explicit C<type> is supplied, any scalar the Ajax type map accepts or a raw
mime type, and a request that carries its own C<type> parameter
does not get the configured one. That request-level override is Ajax only:
a static asset never reads a request C<type>. This flat schema refuses
C<type> for app, js and css targets, so beside Ajax only an C</others/>
target may declare one, and a served skill C<others> asset uses that
configured type even where the request carries C<?type=...>, or the kind and
extension type where none stands. That configured type belongs to a
served skill asset only: where the skill asset is missing and a runtime
asset of the same name answers instead, the configured type is dropped
and the response type is inferred from the runtime asset's kind and
extension. A runtime-level C<routes.json> route is
different: it is re-dispatched to its smart path without the configured
type, so its Ajax alias to a normal saved handler answers C<text/plain>
unless the request itself sets C<type>, while its static alias still ignores
a request C<type> and the smart path's own skill metadata, where it lands on
a skill asset, or its kind and extension decides.

=over 4

=item B<dashboards/nav/>

Skill nav fragments and bookmark pages loaded into the skill app routes.
They also join the shared nav strip rendered above normal saved
C</app/E<lt>pageE<gt>> routes such as C</app/index>, so multiple installed
skills can contribute top-level nav at once.

=item B<state/>

Persistent skill-owned state.

=item B<logs/>

Persistent skill-owned logs.

=item B<ddfile>

Optional dependent skill list installed after package managers run.

=item B<ddfile.local>

Optional local dependent skill list installed after C<ddfile> into the same
skills root as the current skill install target.

=item B<aptfile>

Optional Debian-family system package declaration. When present, Developer
Dashboard checks each listed package first, prints only the missing packages,
and installs those through C<sudo apt-get install -y>.

=item B<wingetfile>

Optional Windows package declaration, one winget package id per line. When
present on a Windows host, Developer Dashboard installs each listed id
through C<winget install --id ... --exact --accept-package-agreements
--accept-source-agreements --disable-interactivity>. On any other host it
is skipped.

=item B<brewfile>

Optional macOS Homebrew package declaration. When present, Developer Dashboard
prints the requested package list and installs it through C<brew install>.

=item B<package.json>

Optional Node dependency declaration. When present, Developer Dashboard runs
C<npm install E<lt>dependency-spec...E<gt>> inside a private dashboard staging
workspace and then merges the resulting packages into C<$HOME/node_modules>.

=item B<cpanfile>

Optional shared Perl dependency declaration. When present, Developer
Dashboard runs C<cpanm --notest -L ~/perl5 --cpanfile cpanfile --installdeps
E<lt>skill-rootE<gt>>.

=item B<cpanfile.local>

Optional skill-local Perl dependency declaration. When present, Developer
Dashboard runs C<cpanm --notest -L E<lt>skill-rootE<gt>/perl5 --cpanfile
cpanfile.local --installdeps E<lt>skill-rootE<gt>>.

=back

=head1 SKILL COMMANDS AND HOOKS

Skill commands are file-based commands. Create runnable files such as:

=over 4

=item *

F<cli/report>

=item *

F<cli/report.pl>

=item *

F<cli/report.sh>

=item *

F<cli/report.ps1>

=back

Do not rely on a directory-backed C<run> pattern for skill commands. That
pattern belongs to dashboard-wide custom CLI commands under
F<~/.developer-dashboard/cli/E<lt>commandE<gt>/run> or
F<./.developer-dashboard/cli/E<lt>commandE<gt>/run>.

Hook files live under C<cli/E<lt>commandE<gt>.d/> and:

=over 4

=item *

must be executable to run

=item *

run in sorted filename order

=item *

have their C<stdout>, C<stderr>, and exit codes captured into C<RESULT>

=item *

expose the immediate previous hook payload through C<LAST_RESULT>

=item *

run executable F<.go> hooks through C<go run>

=item *

compile executable F<.java> hooks with C<javac> and then run them through C<java>

=item *

skip later hooks only when a hook writes C<[[STOP]]> to C<stderr>

=item *

do not treat plain non-zero exit status as an implicit stop

=back

=head1 SKILL ENVIRONMENT

Skill hooks and commands currently receive these environment variables:

=over 4

=item *

C<DEVELOPER_DASHBOARD_SKILL_NAME>

=item *

C<DEVELOPER_DASHBOARD_SKILL_ROOT>

=item *

C<DEVELOPER_DASHBOARD_SKILL_COMMAND>

=item *

C<DEVELOPER_DASHBOARD_SKILL_CLI_ROOT>

=item *

C<DEVELOPER_DASHBOARD_SKILL_CONFIG_ROOT>

=item *

C<DEVELOPER_DASHBOARD_SKILL_DOCKER_ROOT>

=item *

C<DEVELOPER_DASHBOARD_SKILL_STATE_ROOT>

=item *

C<DEVELOPER_DASHBOARD_SKILL_LOGS_ROOT>

=item *

C<DEVELOPER_DASHBOARD_SKILL_LOCAL_ROOT>

=item *

C<RESULT>

=item *

C<LAST_RESULT>

=item *

C<PERL5LIB>

=back

If the skill has installed Perl dependencies, C<PERL5LIB> is prefixed with the
shared C<~/perl5/lib/perl5> tree and then any participating skill-local
C<perl5/lib/perl5> trees from the inherited skill layers.

=head1 BOOKMARKS

Skill bookmark files live under C<dashboards/>.

Current route surface:

=over 4

=item *

app index: C</app/E<lt>repo-nameE<gt>>

=item *

app page: C</app/E<lt>repo-nameE<gt>/E<lt>idE<gt>>

=item *

list bookmarks: C</skill/E<lt>repo-nameE<gt>/bookmarks>

=item *

render bookmark: C</skill/E<lt>repo-nameE<gt>/bookmarks/E<lt>idE<gt>>

=back

Examples:

  /app/example-skill
  /app/example-skill/welcome
  /skill/example-skill/bookmarks/welcome
  /skill/example-skill/bookmarks/nav/help.tt

Important current behavior:

=over 4

=item *

the list route only lists top-level files

=item *

nested bookmark files can still be rendered directly when the path is known

=item *

the skill app and older compatibility routes are render surfaces, not browser
edit/source surfaces

=back

=head1 SKILL COLLECTOR FLEET

Skill collectors are declared inside the skill's C<config/config.json>:

  {
    "collectors": [
      {
        "name": "status",
        "command": "printf 'ok'",
        "cwd": "home",
        "indicator": {
          "label": "Example Skill",
          "icon": "E"
        }
      }
    ]
  }

When that skill is installed, the collector joins the same managed fleet used
by the main d2 config. The runtime qualifies the collector name with
the repo name, so the effective collector becomes
C<example-skill.status> instead of a bare C<status>. That qualified name is
what the collector runner uses for loop metadata, process titles, and managed
indicator rows.

Operationally that means:

=over 4

=item *

C<d2 serve> starts skill collectors together with the system fleet

=item *

C<d2 restart> restarts both the system collectors and the installed
skill collectors

=item *

C<d2 stop> stops the whole managed collector fleet, including skills

=item *

collector indicator config in the skill file feeds the same prompt and browser
status surfaces as system-owned collectors

=back

=head1 BOOKMARK LANGUAGE

Bookmark files use the original separator-line syntax with directives such as:

=over 4

=item *

C<TITLE:>

=item *

C<ICON:>

=item *

C<BOOKMARK:>

=item *

C<NOTE:>

=item *

C<STASH:>

=item *

C<HTML:>

=item *

C<CODE1:> and other C<CODE*> blocks

=back

Rules that matter:

=over 4

=item *

C<TITLE:> sets the browser title and is exposed to templates as C<title>

=item *

Earlier C<CODE*> blocks run before final template rendering

=item *

Returned hashes merge into stash

=item *

Printed C<STDOUT> becomes visible runtime output

=item *

C<STDERR> becomes visible error output

=item *

C<---> can also act as a section separator

=back

=head1 BOOKMARK HELPERS

The bookmark bootstrap exposes:

=over 4

=item *

C<fetch_value(url, target, options, formatter)>

=item *

C<stream_value(url, target, options, formatter)>

=item *

C<stream_data(url, target, options, formatter)>

=back

Bookmark pages can also use the built-in C</js/jquery.js> compatibility shim
for C<$>, C<$(document).ready(...)>, and C<$.ajax(...)>.

For normal saved runtime bookmarks, C<Ajax(file =E<gt> 'name', ...)> can create
stable saved Ajax endpoints. That capability is tied to the saved runtime
bookmark path. Skill bookmarks render through the skill route surface, so do
not assume stable saved C</ajax/E<lt>fileE<gt>> handlers there unless you have
tested that path explicitly.

=head1 NAV AND DASHBOARD-WIDE CLI

Normal runtime bookmarks support shared C<nav/*.tt> fragments above non-nav
saved pages. Skill pages auto-load C<dashboards/nav/*> into
C</app/E<lt>repo-nameE<gt>> and C</app/E<lt>repo-nameE<gt>/...> routes, and
the same installed skill nav fragments are also rendered above normal saved
C</app/E<lt>pageE<gt>> routes such as C</app/index>. Skills can still render
files such as C<dashboards/nav/help.tt> directly through
C</skill/E<lt>repo-nameE<gt>/bookmarks/nav/help.tt>.

Dashboard-wide custom CLI hooks are separate from skill hooks. They live under
F<./.developer-dashboard/cli/E<lt>commandE<gt>.d> or
F<~/.developer-dashboard/cli/E<lt>commandE<gt>.d> and are used for normal
C<d2 E<lt>commandE<gt>> commands. They can also use directory-backed
C<run> commands, which skill commands do not currently use.

=head1 FAQ

=head2 Do I need every folder?

No. Use the parts your skill actually needs.

=head2 Can a skill expose browser pages?

Yes, through C<dashboards/> with C</app/...> routes and the older
C</skill/.../bookmarks/...> route.

=head2 Can a skill ship collectors or indicators?

Yes. Declare them in the skill's C<config/config.json>. They join the managed
fleet under repo-qualified names such as C<example-skill.status>, and their
indicator config participates in the normal prompt and browser status flow.

=head2 Can I use isolated Perl dependencies?

Yes. Ship a C<cpanfile> for shared skill dependencies in C<~/perl5>, and ship
a C<cpanfile.local> when that skill also needs a skill-local C<./perl5> tree.

=head2 Can a skill install system packages first?

Yes. Ship a C<ddfile> for dependent skills, a C<ddfile.local> for dependent
skills that must stay at the current install level, an C<aptfile> for
Debian-family packages, an C<apkfile> for Alpine packages, a C<dnfile> for
Fedora packages, a C<wingetfile> for Windows packages (one winget package
id per line, installed by exact id), a C<brewfile> for
macOS packages, or a C<package.json> for Node dependencies that should land under
C<$HOME/node_modules>. The
explicit operator manifest order for C<d2 skills install --ddfile> is
the deferred C<< ddfile -> ddfile.local >> pass, while the automatic per-skill
dependency order is C<< aptfile -> apkfile -> dnfile -> wingetfile ->
brewfile -> package.json -> requirements.txt -> cpanfile ->
cpanfile.local -> Makefile -> dockerfile -> ddfile -> ddfile.local >>. Each system-package
step runs only on its own host kind, so a C<wingetfile> does nothing off
Windows.

=head2 Where is the long-form guide?

The repository ships a separate skill authoring guide, while the installed
distribution keeps this POD available through C<perldoc>.

=head1 SEE ALSO

L<Developer::Dashboard>, L<Developer::Dashboard::SkillManager>,
L<Developer::Dashboard::SkillDispatcher>

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module is documentation-only and ships the long-form skill authoring reference inside the installed distribution. It explains the skill directory layout, command and hook model, bookmark routing, isolated dependency root, and environment variables visible to skill commands.

=head1 WHY IT EXISTS

It exists because a source-tree-only markdown guide is not enough for tarball and CPAN installs. The skill system needs a shipped manual that survives installation and can be read through C<perldoc> on a machine that does not have the Git checkout.

=head1 WHEN TO USE

Use this file when the skill feature gains new layout rules, command semantics, environment variables, or bookmark routing behavior, or when the shipped skill authoring manual needs to stay aligned with the repository's separate skill authoring guide.

=head1 HOW TO USE

Treat it as installed reference documentation. Keep its content synchronized with the repository's separate skill authoring guide and focus on explaining how skill authors should structure repos and commands rather than on internal implementation details.

=head1 WHAT USES IT

It is used by C<perldoc Developer::Dashboard::SKILLS>, by release metadata checks that compare the shipped docs to the repository skill authoring guide, and by contributors authoring or reviewing d2 skills.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::SKILLS -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/19-skill-system.t t/20-skill-web-routes.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
