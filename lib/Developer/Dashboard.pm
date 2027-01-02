package Developer::Dashboard;

use strict;
use warnings;

use Exporter ();
use Developer::Dashboard::PathIdentity qw(current_working_directory);
use Developer::Dashboard::GoRoutine;
use Developer::Dashboard::Handle;
use Developer::Dashboard::Version ();

our $VERSION = $Developer::Dashboard::Version::VERSION;
our @ISA = qw(Exporter);

our @EXPORT = ( 'd2', @Developer::Dashboard::GoRoutine::EXPORT );
our @EXPORT_OK = @EXPORT;

# import()
# Exports d2 and GoRoutine's public API into the requesting package, while
# installing GoRoutine's syntax filter in the importing source file.
# Input: optional list of exported symbol names.
# Output: none; symbols and the GoRoutine source filter are installed.
sub import {
    my ( $class, @symbols ) = @_;
    Developer::Dashboard::GoRoutine->import();
    return $class->export_to_level( 1, $class, @symbols );
}

my %HANDLE_BY_CWD;

# d2()
# Returns a Developer::Dashboard::Handle scoped to the current working
# directory - the same runtime, project-root discovery, and configured path
# aliases the dashboard/d2 command line resolves, callable in-process. See
# Developer::Dashboard::Handle for what the returned object can do
# (->paths, ->run, and any d2 subcommand as a bareword method).
# Memoized per working directory: repeated calls from the same directory
# reuse the same handle instead of rebuilding its registry each time.
# Input: none.
# Output: Developer::Dashboard::Handle object.
sub d2 {
    my $cwd = current_working_directory();
    $HANDLE_BY_CWD{$cwd} = Developer::Dashboard::Handle->new( cwd => $cwd ) if !$HANDLE_BY_CWD{$cwd};
    return $HANDLE_BY_CWD{$cwd};
}

# package env
# Provides the env->include(...) bareword class-method entry point usable
# from a .env.pl file after "use Developer::Dashboard;", the .env.pl
# counterpart to the "# include <skill.path>" comment directive
# Developer::Dashboard::EnvLoader recognizes in plain .env files. Perl
# resolves a bareword before "->" as a literal package name string at parse
# time regardless of any same-named sub, so this has to be a real package
# (not a plain exported sub like d2 itself) for "env->include(...)" to work
# at all - loading Developer::Dashboard is what makes it available, the same
# practical effect DD-979 asked for, even though it is not (and cannot be) a
# literal @EXPORT entry the way d2 is.
package env;

# include($spec)
# Forwards to Developer::Dashboard::EnvInclude->include - see that module for
# the full resolution, loading, and namespacing behaviour.
# Input: dotted skill path string, optionally suffixed with ".*".
# Output: ordered array reference of the env files that were loaded.
sub include {
    my ( undef, $spec ) = @_;
    require Developer::Dashboard::EnvInclude;
    return Developer::Dashboard::EnvInclude->include($spec);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Developer Dashboard - a home for day-to-day development

=head1 VERSION

6.59

=head1 SYNOPSIS

  d2 init
  d2 doctor
  d2 collector list

  use Developer::Dashboard;

  my $dir = d2->paths->{reports};
  my $out = d2->collector->list->();

=head1 DESCRIPTION

This module is the front door in both directions. Its POD is the product manual
that follows, and its code is the small Perl face a program loads to reach the
same runtime the command line resolves: the C<d2()> handle, the concurrency
functions, and the env include entry point. Everything else in the distribution
is reached through those, or through the command line; no caller needs to build a
path registry, a file registry and a config loader to answer one question.

=head1 FUNCTIONS

=head2 import

Called by C<use Developer::Dashboard>, and not usually called directly. It takes
an optional list of exported symbol names, installs the concurrency syntax filter
in the importing source file, and exports C<d2> together with that module's public
functions into the requesting package. Loading the module is also what makes the
C<env> package below available.

  use Developer::Dashboard;            # d2 and the concurrency functions
  # or, naming the exported symbol wanted:
  use Developer::Dashboard qw(d2);

=head2 d2

Takes no argument and returns a runtime handle scoped to the current working
directory: the same runtime, project-root discovery and configured path aliases
the command line resolves from there, callable in process. It is memoised per
directory, so repeated calls from one directory reuse the handle instead of
rebuilding its registry. Paths resolve in process; any other bareword method
starts a lazy command chain that runs nothing until it is terminated with a call.
L<Developer::Dashboard::Guide::Embedding> carries the worked form.

  my $handle = d2();
  my $paths  = $handle->paths;   # this directory's resolved path aliases
  my $again  = d2();             # the same memoised handle, not a rebuild

=head2 include

  my $loaded = env->include($spec);

C<env> is a real second package declared in this file, because Perl resolves a
bareword immediately before an arrow as a literal package name at parse time
whatever subroutines exist, so it cannot be an exported function like C<d2>. Its
one method takes a dotted skill path, optionally suffixed with C<.*> for every
skill nested under it, loads that skill's env files with every resulting variable
namespaced under the skill's path, and returns an ordered array reference of the
files loaded. It is the Perl env file counterpart of the include directive a
plain env file can use, and L<Developer::Dashboard::Guide::EnvFiles> describes
the resolution and namespacing in full.

  # In a .env.pl file, after "use Developer::Dashboard;":
  my $loaded = env->include('foo.bar');    # that skill's env files, in order
  env->include('foo.bar.*');               # and every skill nested under it

=head1 INTRODUCTION

Developer Dashboard brings the everyday tools of local development into one
place. Its browser interface, shell commands, prompt status, and scheduled
checks share the same saved pages, settings, and runtime data.

Use it to keep project links and notes close at hand, run repeatable checks,
open files quickly, inspect structured data, and manage recurring container
workflows. Project-specific settings can sit alongside shared home settings,
so one installation can support several codebases without forcing them to use
the same pages or commands.

=begin html

<p><img src="https://raw.githubusercontent.com/manif3station/developer-dashboard/master/docs/images/init.png" alt="A terminal session: d2 init reports the runtime it created in the home directory, and d2 page list shows the two built-in provider pages, project-context and system-status." /></p>

=end html

First run: C<d2 init> creates the runtime and reports where it lives. It seeds no saved pages; C<system-status> and C<project-context> are built-in provider pages generated when they are asked for.

=head2 Start Here

New users can follow the guide in this order:

=over 4

=item *

Install the command line tool using L</Installation>.

=item *

Create the initial runtime and open the browser using L</First Run>.

=item *

Add saved pages and actions using L<Working With Pages|Developer::Dashboard::Guide::Pages>.

=item *

Connect checks to prompt and browser status using L<Working With Collectors|Developer::Dashboard::Guide::Collectors>
and L<Prompt Integration|Developer::Dashboard::Guide::Prompt>.

=back

Experienced users can go directly to the reference topics for
L<Environment Customisation|Developer::Dashboard::Guide::EnvFiles>, L<Browser Access Model|Developer::Dashboard::Guide::Access>, L<Docker Compose|Developer::Dashboard::Guide::Docker>,
and L<Skills System|Developer::Dashboard::Guide::Skills>.

=head2 Main Capabilities

=over 4

=item *

B<Browser pages> for links, notes, forms, and reusable actions.

=item *

B<Command line tools> for opening files, navigating to project paths, querying
structured data, managing pages, and running repeatable tasks.

=item *

B<Collectors and prompt status> for scheduled checks whose latest results can
appear in the browser and shell prompt.

WebSocket command completion preserves the child's exit code and signal in
the closing envelope. On Windows, the native spawn layer retains the process
handle before the child resumes, so even a fast command keeps a readable exit
code until the bridge captures it. If a native status read raises an
exception, the server logs a warning and reports an unknown status rather
than treating the command as successful.

=item *

B<WebSocket close handling> preserves a received close status and reason.
Invalid UTF-8 text is never routed and closes with code 1007. These close
frames drain behind buffered output within the existing bounded deadline, so
one partial write does not discard the close; a malformed one-byte close
gets a bounded 1002 protocol-error close. Reserved close statuses are rejected
with 1002, and invalid UTF-8 close reasons with 1007. Explicit reconnects
replay retained subscriptions on the successor socket; stale-listener
declarations are deferred to that socket to prevent duplicate command runs.
Producer envelopes carry a run identifier so delayed output from an earlier
command run cannot confirm a later replacement declaration.
At the drain cap, ordinary peer closes cannot displace pending server eviction
or overflow closes, and an output-loss close keeps its 4002 classification.
Invalid UTF-8 after an overflow latch also keeps 4002; invalid text without a
prior output loss still closes with 1007.
A connection admitted through the helper-session gate is checked about once
per second and before every command send. Rotation, removal, logout, explicit
revocation or expiry removes it from producers and starts a bounded drain;
the `session_revoked` refusal is best effort, while the connection closes
inside the ten-second bound. An already-draining connection keeps its queued
close frame and priority; revocation shortens its deadline to the earlier of
the existing deadline and the remaining bound, capped by a shorter liveness
setting. An expired budget closes immediately. No later command input or
producer output is accepted.
TLS handshakes keep connections registered while OpenSSL reports C<WANT_READ>
or C<WANT_WRITE>, comparing the numeric error codes even when their display
strings differ. Transient C<EAGAIN> while reading pending TLS bytes preserves
the client for a later readable retry. Once 64 clients are open, the next
valid WebSocket upgrade receives HTTP 503 with C<Connection: close> before any
HTTP 101 response, so the browser keeps its failed connection and reconnects
under its normal backoff. The refusal increments the visible
handshake-refusal count, logged on the first refusal and every 64th refusal
after it.
At a mixed drain cap, the oldest ordinary drain is selected first; only
server-owned eviction and overflow closes can claim priority, never a peer
close that echoes those status codes. Input for a command remains locally
refused after reconnect until the successor socket transmits its declaration
or its shared attach. A deduplicated command entry becomes sendable once that
attach is transmitted. A live named command explicitly
resubscribed by a stale-state listener replays its requested spelling rather
than an attach. If a close-state listener closes and reconnects while the old
close is being published, that old completion cannot arm a retry in the new
session. Reviving an unsubscribed sibling after a shared attach clears its old
rejoin mark, and a stale named resubscribe clears the earlier close snapshot
before retirement so the successor sends the requested declaration.
If an open-state callback closes and immediately reconnects, the retired
handler stops before replay so only the successor sends declarations.
Named declarations revived during stale recovery replay in the page's latest
declaration order, so the final replacement remains the run selected by the
page. Declarations made by reconnected-state callbacks join that ordered replay,
preserving page order when older declarations are pending. A named command
explicitly resubscribed by a reconnected-state callback is staged as a fresh
declaration with its requested spelling, rather than replaying an attach for
the previous run. Unsubscribe and resubscribe send a leading leave only when
the current socket has transmitted or rejoined that entry; this avoids a
server refusal for a declaration the successor has not sent yet, while stale
recovery retains the old socket's captured hold state. A displaced entry is
the exception: its resubscribe sends a leave on an open successor to retire
the server-side hold, tracking any refusal separately. A replacement's
historical acceptance remains separate from current-socket transmission: withdrawing a
deduplicated sibling after an attach clears the shared hold, allowing the
remaining spelling to declare a fresh run. An output frame confirms that the
server stood the new run; a refusal rejects it. If the socket closes without
either response, an offline withdrawal reattaches the previous live spelling
on the successor, declaring it only if the attach is refused because no run
stands. Withdrawing an unconfirmed replacement on an open socket also attaches
first and declares the previous spelling only after refusal. If a newer spelling
has been sent before that refusal arrives, the older spelling is not declared
over it. A send alone cannot retire a run the server may not have replaced.
Withdrawing a confirmed replacement still retires the older spelling it
displaced. Repeated attach attempts carry a decimal C<#attempt-id> suffix and
the no-standing-run refusal echoes that id. Other refusal paths may omit it,
so raw clients use the echoed attach identity when the field is absent; a
delayed refusal cannot answer a later restoration. For a command name
containing a literal C<#>, the
bridge carries the attempt id as C<?attach_attempt_id=E<lt>decimal-idE<gt>> so
the command name stays intact. Only the latest refusal record per attach
identity is retained; earlier replies cannot answer a later attempt. Refusal
correlation preserves command names that contain line breaks. A source
frame delivered through shared attach fan-out still reaches each page
subscription, while one pending C<runCommand> call collects that frame only
once. A redeclared command waits for an acknowledgement carrying the exact
producer C<run_id> before output can confirm it, so queued frames from an
earlier run cannot confirm a fresh declaration. Producer C<run_id> values
include the server generation
and producer sequence; the bridge reads them from the envelope, not from the
application payload, when judging delayed output. Within one server generation,
the bridge also tracks the newest producer sequence for each named command
group, so an earlier spelling's delayed frame cannot confirm a later declaration
after a newer spelling's run has been observed. A fresh restoration attach
keeps its restored spelling live as the withdrawn shared hold is retired.
Entering the bounded close
drain also releases any incomplete fragmented input payload.
Elapsed-time checks use a monotonic clock. The protocol ping and application
heartbeat use min(liveness_seconds / 3, 15 seconds), keeping the browser-visible
heartbeat within its 45-second stale window even when an embedding caller widens
the server bound.
The real-server browser proof checks both protocol pings and application
heartbeat envelopes with the production default bound, so protocol traffic
alone cannot hide a missing browser-visible heartbeat.
Stale listeners can declare a fresh short-form command for replay, while
subscriptions declared during reconnect are sent only once. Delayed close
events from a socket retired by an explicit close cannot arm recovery in a
later connection session.

=item *

B<Project configuration> for path aliases, command extensions, API settings,
and Docker Compose overlays, with project settings layered over shared settings.

=item *

B<Skills and integrations> for reusable commands, pages, and runtime extensions,
including workspace-aware conversations through supported AI command line tools.

=item *

B<Cross-platform use> with installers and runtime support for macOS, Linux, and
Windows.

=back

=head1 USER GUIDE

=head2 Installation

Bootstrap a blank Alpine, Debian, Ubuntu, Fedora, or macOS machine with the
streamed installer. The streamed form is the primary route; running
C<./install.sh> from a checkout or an extracted tarball also works, and the
installer then uses that checkout by default. The streamed form needs C<curl> already
present; where it is not, install it first with the system package manager
(on Alpine, C<apk add curl> as root, or C<sudo apk add curl> where C<sudo> is
already available):

  curl https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.sh | sh

Bootstrap a blank Windows PowerShell host with the streamed installer, the
primary route, or by running the script from a checkout:

  irm https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.ps1 | iex
  powershell -ExecutionPolicy Bypass -File .\install.ps1

The two Windows forms do not install different code by default. Unless
C<DD_INSTALL_CPAN_TARGET> names another target, F<install.ps1> clones the
current GitHub C<master> head into a temporary checkout and installs that,
streamed or run from a checkout alike: running it from a checkout does not
install that checkout. To install a particular tree on Windows, set
C<DD_INSTALL_CPAN_TARGET> to it first. That is the opposite of
F<install.sh>, which installs the checkout it is run from by default.

F<install.sh> and F<install.ps1> are bootstrap helpers whose primary route is
the streamed form above. They ship in the source tree and release tarball.
CPAN and C<cpanm> do not install them as global commands.

When the Unix-like installer is streamed through C<sh> without a checkout,
such as C<curl ... | sh>, it uses embedded package manifests, with one
exception: the installer looks beside itself first, and streamed through
C<sh> that is the working directory, so a F<aptfile>, F<apkfile>,
F<dnfile> or F<brewfile> standing there is used instead of the embedded
manifest for that host, whatever it lists and whatever it omits. Stream
the installer from a directory carrying none of those files unless that
manifest is the one meant. Unless
C<DD_INSTALL_CPAN_TARGET> names another target, clones the current GitHub
C<master> head at install time into a temporary checkout before installing.
That clone is not pinned to the copy of the installer that was streamed, so
it is not guaranteed to be the same source snapshot; it does avoid relying
on an older published release. Run from a checkout or extracted tarball,
F<install.sh> instead installs that checkout by default.

On Unix-like systems, the installer uses the package manifest for the host
(Debian-family, Alpine, Fedora, or macOS) to install system prerequisites. It
then prepares a user-local Perl environment, installs Developer Dashboard,
configures shell integration, and runs C<d2 init>.

The installer displays progress and may ask for the operating-system password
when a system package manager requires elevated access. It prepares the
runtime and shell configuration for future sessions; a terminal-backed
installation also activates the new shell setup when possible.

The Linux perlbrew fallback is a plain perlbrew build, C<perl-5.44.0> by
default: no hardening flags stand anywhere in the installer - an earlier
version of this page called it a hardened baseline, and nothing in the
source hardens it - no threads flag either, and C<DD_INSTALL_PERLBREW_PERL>
overrides the version outright. That is the scope of the claim, and an
earlier version of this page also said more:
release validation as shipped in this tree is not uniformly C<5.44>, since
the Unix test-node route builds C<perl-5.40.5> and the Windows test-node
route still pins a Strawberry Perl below the distribution floor, a stale
pin named as one in the operator reference rather than smoothed over here.
The Unix bootstrap accepts an existing host Perl from C<5.40.5>
(C<5.040005> in F<install.sh>), a bootstrap minimum stricter than the
distribution's own C<5.40.0> floor, which is a floor and never a pin. The
isolated perlbrew fallback is Linux only: on Alpine, Debian, Ubuntu, or
Fedora, a host Perl below that minimum makes it install
C<perlbrew --notest install> of that Perl, with no threads flag. The product
WebSocket service runs in a dedicated companion process and works without
interpreter threads; plain GoRoutine C<go> callbacks still require an
ithreads Perl. Check C<perl -V:useithreads> rather than assuming how a Perl
was built. The WebSocket runtime calls GoRoutine's stdin-EOF helper by its
fully qualified name, so loading either WebSocket module does not depend on
that helper being exported. The companion receives an allowlisted runtime
environment for layered path setup and the same checker filter as the parent,
plus a separate full parent environment snapshot for command launches. Skill
and runtime layers update this command snapshot without losing unchanged
values. POSIX companions run in a separate process group so terminal-directed
SIGINT does not signal both the web parent and companion. If shutdown does not
complete after the control pipe closes, the owner keeps the child pid and
permits a later stop retry instead of killing a process that may still own
command producers. If the child has exited but readiness-file cleanup fails,
the saved exit result lets a later stop retry cleanup without waiting on the
same pid again. A serving-loop exception triggers explicit producer, client,
listener, and registry cleanup before a replacement generation starts;
cleanup failures stop the supervisor. A Windows registry replacement race
keeps the last complete producer snapshot for the next read. A companion
startup failure that permits degraded serving leaves plain HTTP pages
available, with live streams unavailable. A WebSocket bind failure aborts
background startup, stops the web child, and raises an error.
Windows challenge-file ACL verification retries an account-name mismatch with
the canonical identity from bounded C<whoami> and keeps the fail-closed result
if the identities still do not match. The owner-only challenge ACL uses
Windows PowerShell ACL APIs in one bounded invocation to remove inherited and
explicit entries before granting the current user full control. Path and
identity travel as encoded data, not PowerShell source. Unflagged native paths
and account components are decoded separately with the active Windows ANSI
code page before UTF-8 encoding; redirected C<icacls> and C<whoami> output uses
the OEM code page only when Encode supports that page. Already-decoded Unicode
is preserved. The bounded Windows PowerShell 5.1 child receives its system
module directory and safe optional program-wide and user directories, excluding
inherited PowerShell 7 paths and unsafe optional roots.
When the all-collectors stream is available, each tab gets
its own status snapshot and later collector changes reach every open tab on
the next tick. A temporary empty builder result does not wipe tabs; a valid
empty projection from deleted collectors or collectors hidden with
C<prompt_visible = 0> does. Command closing frames carry the exit code or
signal; status-bearing closings resolve only with exit code zero, while the
legacy fieldless ordinary-finished closing still resolves. Malformed
collector configuration cannot authorise removal of managed indicator rows;
unavailable managed inventory is treated the same way, and rows remain until
a valid configuration and inventory are available. Configured indicator
names are used consistently by status validation and visibility checks, and
layered status validation stops after the first valid record. On macOS there
is no perlbrew fallback, but no Perl need
stand first either: the Homebrew packages, C<perl> among them, are
installed first and that Perl is preferred, so the minimum stops the run
only where the Homebrew Perl is still below C<5.40.5> or a custom manifest
left it out. A C compiler is required on every route and the brew manifest
carries none, so a Mac needs the Xcode Command Line Tools first.
The dependency set also requires C<HTTP::Tiny> C<0.096> or newer - a
minimum in F<Makefile.PL>, F<cpanfile> and F<dist.ini>, not a pin - so the
transitive
minimum inherited through Plack cannot resolve to versions with known TLS,
request-validation, or cross-origin redirect credential vulnerabilities. It
requires C<YAML> C<1.30> or newer. The provenance, exactly: the repository's fixed-bugs record
records the floor raised from 1.28 after a live declared-chain audit named
CPANSA-YAML-2017-20285 as permitting 1.28. Nothing else in the tree confirms
that identifier - the audit exclusion list names no YAML advisory, and the
security metadata test names a different one, CPANSA-YAML-2019-01, against a
fixture - so this page claims the declared floor and that recorded reason,
not an advisory the current gate lists re-confirm. The podlators advisory
below stands differently: the gate, its exclusion list and the test all name
it.

The Unix-like installer prepares its user-local Perl dependencies before
installing the checkout and initialising the runtime.

On Windows, F<install.ps1> installs Git and Node.js where missing and
Strawberry Perl only where no C<perl.exe> or C<perl> is found on C<PATH> - the
lookup is C<Get-Command> and nothing else, so a C<perl.bat> or C<perl.cmd> on
C<PATH> is accepted too and a Perl standing off C<PATH> counts as
absent and a second one is installed - while a Perl on C<PATH> of any version
is accepted with no version check. Winget is the primary route and chooses
the build itself; the installer's own architecture choice - the x64
Strawberry build on x64 and on ARM64 too, an unrecognised 64-bit
architecture defaulting to x64, and x86 only for x86 or a 32-bit
machine - stands only in the
official vendor MSI fallback, reached where winget itself is broken. A Node
present without C<npm> or without C<npx> - either missing - is a thrown
error rather than a repair.
It then installs the dashboard and initialises its runtime. It installs no tmux,
so the tmux workspace on Windows needs a C<tmux> you supplied. It configures
the current user's PowerShell profile to load the generated environment and
shell bootstrap files. Use C<d2 shell ps> to refresh those generated
PowerShell files later.

Future PowerShell sessions do not rely on installer-only helper functions
while loading the generated profile block.

The generated bash, zsh, POSIX sh, and PowerShell bootstraps share the same
tmux prompt behaviour, where a C<tmux> binary stands to run it in. In a C<d2 workspace> session with
C<DEVELOPER_DASHBOARD_TMUX_STATUS=1>, indicators appear on the first row of the
two-line bottom status block. The second row keeps tmux's session and window
list.

The compiled prompt engine counts valid UTF-8 code points when it decides
whether collector text fits the tmux status width. Each malformed or
truncated byte counts once, and the engine does not read beyond the NUL
terminator; valid UTF-8 output is unchanged.
The engine and ticket pin share the portable bounds helpers in
C<xlib/Utf8Bounds.h>; native Windows runs compile those helpers directly, while
the full tmux renderer pin runs on Unix.

The inline
prompt suppresses indicator fragments with C<d2 ps1 --no-indicators>.

Developer Dashboard does not edit the user's tmux config file to provide
that behaviour. The shell hook sets its status options on the session it
runs in, apart from the saved default status it records globally, but
C<d2 workspace> sets the status options globally on that tmux server -
C<set-option -gq>, position, rows, interval and formats included - so
another session on the same server that inherits them picks up the same
two-line block. That is a defect against the session-local behaviour this
page used to promise, named as one rather than documented as a contract.
Those dashboard-managed tmux
sessions also refresh the status block at a 15-second cadence instead of a
hot 2-second loop.

When helper staging reruns during upgrades, the managed home runtime also
removes dashboard-owned older flat helper files from the home runtime's
F<cli/> - F<~/.developer-dashboard/>, or F<~/.d2/> where only that name
stands - so the public command and shell bootstrap
always converge on the current F<cli/dd/> helper
generation instead of silently reusing stale wrappers from older releases.

The Windows bootstrap does not try to self-install C<App::cpanminus> while the downloaded
C<cpanm> bootstrap script is still running, which avoids the Windows file
replacement failure that can break streamed C<irm .../install.ps1 | iex>
installs.

The shipped distribution metadata also keeps C<Plack::Test> and
C<Test::Pod> out of the end-user install prerequisite path so blank Windows
hosts do not have to pull the C<Test::SharedFork> dependency chain during the
bootstrap. The Windows bootstrap target stays literal: when
C<DD_INSTALL_CPAN_TARGET> is set, F<install.ps1> passes that exact value
through to C<cpanm --notest> instead of trying to reinterpret it.

When that
override is unset, including in the streamed C<irm .../install.ps1 | iex>
path, F<install.ps1> clones the current GitHub C<master> head at install
time into a temporary local tree and installs that clone instead of an older
CPAN release. That clone is not pinned to the copy of the installer that
ran, so it is not guaranteed to be the same snapshot that shipped the
installer; to install a particular checkout or tarball, name it in
C<DD_INSTALL_CPAN_TARGET>.

The Windows smoke script also checks that a new profile-loaded PowerShell
session can resolve C<dashboard>, print C<d2 version>, run
C<d2 restart>, install one deterministic local fixture skill - a temporary
directory carrying a C<.env>, a C<cpanfile>, a C<Makefile> whose targets
append to a log, and an empty C<.git> directory, not a published skill -
check that its make targets ran, and run C<d2 logs>.

The generated PowerShell shell
bootstrap now forces UTF-8 console input and output encoding before it returns
the multi-line prompt from C<d2 ps1>, so the prompt keeps the trailing
command marker on the next line and preserves indicator plus branch glyphs
such as heartbeat status and the trailing C<🌿branch> fragment in normal
Windows terminals.

Useful bootstrap examples:

  ./install.sh
  SHELL=/bin/zsh ./install.sh
  DD_INSTALL_CPAN_TARGET=./Developer-Dashboard-X.XX.tar.gz ./install.sh
  curl https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.sh | sh
  powershell -ExecutionPolicy Bypass -File .\install.ps1
  $env:DD_INSTALL_CPAN_TARGET = '.\Developer-Dashboard-X.XX.tar.gz'; irm https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.ps1 | iex

Install from CPAN with:

  cpanm --no-wget --notest Developer::Dashboard

The CLI renders its usage and help output through C<Pod::Usage> and
C<Pod::Text>. The distribution requires C<Pod::Text> 6.1.1 or later because
older C<podlators> releases are vulnerable to CPU and memory exhaustion when
formatting deeply nested POD (CPANSA-podlators-2026-82560, the advisory
the audit gate and its exclusion list name). The minimum is declared in
C<cpanfile>, C<Makefile.PL>, and C<dist.ini>, and regression tests keep the
three dependency sources aligned.

No GitHub Actions workflow stands in this tree - F<.github> carries a
Dockerfile and nothing else - and an earlier version of this page
described a cross-platform test workflow, a Windows job and an
C<App::Prove> invocation that the tree does not contain. What the tree
does contain is this. C<Test::Harness> 3.48 is a test-only prerequisite,
and C<TAP::Harness::Env>, needed by nested Windows test runs and not
guaranteed in Strawberry Perl, stands in the F<cpanfile> test phase beside
C<DBI>, C<DBD::SQLite> and C<CPAN::Audit>; none of that adds a test module
to end-user runtime installation. C<Makefile.PL> always declares
C<Test::Harness> for test runs and declares C<Devel::Cover> only outside
Windows, so an ordinary Windows configure does not require coverage tools.
A comment beside that declaration, and its F<cpanfile> twin, says Windows
CI installs C<Devel::Cover> explicitly; a comment is not a workflow, and
nothing in this tree does it. F<dist.ini> lists C<Devel::Cover> with no
platform condition. The Maintainer guide reads the sources separately.

Or install from a checkout, with the dependency step first, because
C<Makefile.PL> needs C<File::ShareDir::Install> before it can configure at
all and the suite needs the F<cpanfile> test phase that C<TEST_REQUIRES>
does not name in full. C<File::ShareDir::Install> stands in the configure
phase alone, so the step asks for that phase by name; cpanm already
includes the test phase for a root C<--installdeps>, and has no
C<--with-test> option to ask with:

  cpanm --installdeps --with-configure .
  perl Makefile.PL
  make
  make test
  make install

C<Makefile.PL> uses a project-local C<.perl5> library when it contains
installed modules. Otherwise it checks the user's C<perl5> library under
C<HOME>, or C<USERPROFILE> where C<HOME> is unset or empty, and falls back
to the project-local candidate as the named root where neither carries
modules. One case uses neither: a non-empty C<PERL5LIB> is taken as the
active runtime's dependency contract, and no local library path is appended
at all, so a checkout-local tree built for another Perl cannot shadow the
modules you named. If neither home variable is set, it uses only the
project-local candidate and emits no undefined-variable warning.

On Windows, a bare drive value such as C<D:> is resolved through that drive's
current directory before it becomes the home path. Home-relative runtime,
configuration, skill, source and workspace paths use C<PathRegistry> joins, so
a drive-relative path such as C<D:Users\casey> stays drive-relative and a
rooted path such as C<D:\Users\casey> stays rooted.

=head2 First Run

Initialise the runtime:

  d2 init

Inspect resolved paths:

  d2 paths
  d2 paths -o json
  d2 path resolve bookmarks_root
  d2 path add foobar /tmp/foobar
  d2 path add foobar /tmp/foobar -o json
  d2 path add .
  d2 path add scratch /tmp/scratch --create
  d2 path add scratch /tmp/scratch --create 0777
  d2 path del foobar
  d2 path rm foobar
  d2 files
  d2 files -o json
  d2 file add notes ~/notes.txt
  d2 file add notes ~/notes.txt -o json
  d2 file add scratch /tmp/scratch/notes.txt --create
  d2 file resolve notes
  d2 file del notes
  d2 which jq
  d2 which layered-tool
  d2 which nest.level1.level2.here
  d2 which --edit jq

Custom path aliases are stored in the effective d2 config root so shell
helpers such as C<cdr foobar> and C<which_dir foobar> keep working across
sessions. Installed skills can also provide C<lib/Folder.pm> with path methods:
C<cdr demo.workspace> checks the effective skill C<config/config.json> alias
first, then loads C<Folder.pm> and calls C<Folder-E<gt>workspace> only when no
configured alias exists.

If the module implements C<Folder-E<gt>__list__>, its
list-context alias names are merged into C<d2 paths>, C<d2 path
list>, C<cdr> completion, and C<d2 demo.> shell completion.

Typing a skill name
followed by a dot offers that skill's config aliases and listed module aliases;
only the named skill's module is loaded for this completion. That runtime merge
is read-only; C<d2 path add> continues to write to config, and a config alias overrides a collision
with a module method. When a project-local F<./.developer-dashboard> tree exists, alias
writes go there first; otherwise they go to the home runtime.

Under
C<DD-OOP-LAYERS>, that write stays local to the deepest participating layer:
adding one child-layer alias does not copy inherited parent C<config.json>
domains into the child file.

The child layer keeps only its own new delta and
still inherits the rest from home and parent layers at read time. When an
alias points inside the current home directory, the stored config uses
C<$HOME/...> instead of a hard-coded absolute home path so a shared fallback
runtime remains portable across different developer accounts. Re-adding an
existing alias updates it without error, and deleting a missing alias is also
safe.

On Windows, a bare drive supplied as C<HOME> or C<USERPROFILE> is resolved at
intake to that drive's current directory. Child paths then use the shared home
path registry, so drive-root paths are not selected by an individual feature.
In plain C<.env> values, a leading C<~>, C<$HOME>, or C<${HOME}> uses this
normalized home. Only the separator immediately after the marker is
normalized; the remaining text is preserved, including command arguments and
URLs. Leading C<.> and C<..> components are consumed in sequence and resolved
lexically against the configured home spelling, including for rooted or
symlinked homes. The remaining suffix is preserved literally.

For C<d2 paths>, the global alias view and skill-qualified aliases
share one installed-skill configuration inventory. Each participating skill's
layered C<config/config.json> data is read once for that operation, preserving
home-to-project precedence while avoiding a second filesystem scan.

The machine-readable C<d2 paths -o json> route does not load terminal
table-rendering helpers. Human-readable output still loads those helpers on
demand, so C<d2 paths> and C<d2 path list> retain their table
format without paying that import cost when only JSON is requested.

Runtime-layer ownership checks also canonicalise a candidate only once when
testing it against multiple layers. Each root remains freshly canonicalised
and compared at a path-component boundary, preserving symlink-aware security
checks while avoiding repeated candidate resolution.

The aggregate C<d2 paths> inventory shares its runtime-layer candidate
list only for the duration of that one inventory call. This avoids repeating
the same ancestor scan across its permission checks without retaining a stale
layer list for later operations; a subsequent lookup discovers newly created
or removed runtime layers.

C<PathRegistry::runtime_layers> follows the same freshness rule for a retained
registry object: unscoped calls refresh filesystem discovery, while the path
CLI shares a result only within one command. This keeps repeated reads within
one operation bounded while later operations discover newly created or removed
runtime layers.

When resolving path aliases, one grouped inventory is used and only each
skill's layered C<path_aliases> domain is recursively merged. Unrelated config
fields and underscored skill namespaces do not affect the alias result, so
they are omitted without changing skill alias precedence or output.

Developer Dashboard now uses one CLI output contract for operator-facing
built-ins. By default, inventory and mutation commands print a human-readable
summary table. When a script or LLM needs the full raw payload, pass
C<-o json>. Shell-plumbing commands that need one stable direct value such as
C<d2 path resolve>, C<d2 path project-root>, C<cdr>, and
C<which_dir> keep their direct output contracts instead of forcing a summary
table.

C<cdr> now follows a two-stage path flow instead of only jumping to one alias
or one top-level project name. If the first argument resolves as a saved alias
and there are no later arguments, C<cdr alias> still goes straight there.

If
the first argument resolves as a saved alias and more arguments remain,
C<cdr> enters the alias root, then searches every directory under that root
with AND-matched regex keywords taken from the remaining arguments. One match
means C<cd> into that directory; multiple matches mean print the full list and
stay at the alias root.

If the first argument is not a saved alias, C<cdr>
treats every argument as an AND-matched regex search beneath the current
directory. One match means C<cd> there; multiple matches mean print the list
and leave the current directory unchanged.

C<which_dir> follows the same
selection logic but only prints the chosen target or match list instead of
changing directory. Unreadable subdirectories are skipped explicitly during
that search so one protected tree does not abort the whole lookup.

For C<cdr> completion, the first argument lists aliases and direct child
directories only. Each following argument narrows one directory level and
lists that level's direct children; completion never recursively walks
unrelated descendants. An unregistered first argument remains a search term
just like later arguments, narrowing both directory lookup and completion.
This keeps TAB responsive in repositories with large dependency folders.

Both C<cdr> and C<which_dir> therefore use regex narrowing arguments, not
quoted substring tokens.

Examples:

  cdr foobar
  cdr foobar alpha foo bar
  cdr foobar 'alpha-foo$'
  cdr alpha red
  which_dir foobar alpha

Use C<Developer::Dashboard::Folder> for runtime path helpers. It resolves the
same runtime, bookmark, config, and configured alias names exposed by
C<d2 paths>, and therefore backs the same folder-oriented flow that
C<cdr> and C<which_dir> use, including names such as C<docker>, without relying on
unscoped CPAN-global module names.

C<d2 path add .> saves the current working directory under its basename.
C<d2 path add E<lt>nameE<gt> .> uses the current working directory as the
target for an explicit alias. C<d2 path del .> and C<d2 path rm .>
remove the alias that points at the current working directory instead of
treating C<.> as a literal error token.

C<d2 path add E<lt>nameE<gt> E<lt>pathE<gt> -c|--create[=MODE]> (DD-1005)
marks the alias as lazily creatable: the first time C<cdr>, a workspace
route, or any direct Perl caller resolves it and the target directory does
not yet exist, it is created (with parents) before being returned - chmod'd
to the given octal mode (bare, C<--create 0777>, C<--create=0777>, or
C<-c 0777> all work) when one is provided, or left at the implicit
umask-governed default otherwise.

An alias saved without C<-c>/C<--create>
behaves exactly as before this feature existed.

C<d2 file add>
accepts the identical flag, but since a file alias points at a file rather
than a directory, "lazy create" there means only the file's PARENT
directory chain is created - the file itself is left absent for the
caller to write.

Use C<Developer::Dashboard::File> for runtime file helpers. It resolves the
same built-in and config-backed file aliases exposed by C<d2 files> and
C<d2 file list>, supports direct reads and writes through one public
wrapper, and keeps file alias behaviour parallel with the folder/path contract.

It is the file-side twin of the existing Folder contract in the same way that
C<d2 of> and C<d2 open-file> are the file-side twins of
C<cdr> and C<which_dir>.

If you need the whole C<d2 paths> payload in Perl, call
C<Developer::Dashboard::Folder-E<gt>all> or
C<Developer::Dashboard::PathRegistry-E<gt>all_paths> instead of rebuilding the
hash by hand. If you need a fresh path registry object from that public Folder
inventory, call C<Developer::Dashboard::PathRegistry-E<gt>new_from_all_folders>.

Runtime-layer ancestry stops at the configured home or project boundary. Exact
path spellings stop without canonicalisation; symlink-equivalent boundaries
resolve their canonical identity once per walk.

During one C<all_paths> inventory or path CLI operation, ancestor runtime
layers are discovered once and reused by path resolution and permission checks;
the result is discarded at the operation boundary so later operations see
runtime-layer creation and removal. If you need a collector store from the same Folder-derived runtime roots, call
C<Developer::Dashboard::Collector-E<gt>new_from_all_folders>.

If you need the whole C<d2 files> payload in Perl, call
C<Developer::Dashboard::File-E<gt>all> or
C<Developer::Dashboard::FileRegistry-E<gt>all_files> instead of rebuilding the
hash by hand.

File aliases follow the same effective-config write rules as path aliases. C<d2 file add E<lt>nameE<gt> E<lt>pathE<gt>> writes to the deepest
participating config layer, keeps C<$HOME/...> storage portable when the
target lives under the current home directory, updates existing aliases
idempotently, and lets C<d2 file resolve E<lt>nameE<gt>>,
C<d2 of E<lt>nameE<gt>>, or
C<Developer::Dashboard::File-E<gt>resolve($name)> read that alias back later.

When the alias name is a valid Perl method token,
C<Developer::Dashboard::File-E<gt>$name()> also works directly.

When the alias
is numeric such as C<123>, use a scalar method name like
C<my $name = 123; Developer::Dashboard::File-E<gt>$name()> because bare
C<-E<gt>123> is not valid Perl syntax. C<d2 files> prints the full
built-in plus configured file inventory as a table by default, while
C<d2 file list> prints only the named configured file aliases.

Use
C<-o json> with either command when you need the full raw payload.

C<d2 of> and C<d2 open-file> now treat configured file aliases
as direct file targets before they fall back to Perl-module, Java-class, or
regex search behaviour. If the first token resolves as a saved path alias and
the remaining tokens join into one existing relative file path inside that
aliased directory, C<d2 of E<lt>path-aliasE<gt> E<lt>relative-fileE<gt>>
opens that exact file instead of treating the remaining tokens as regex
patterns.

That means flows such as
C<d2 file add 123 /tmp/123.txt> followed by C<d2 of 123>, or
C<d2 path add foobar .> followed by C<d2 of foobar 456.txt>, now
resolve the exact configured or scoped file target directly.

The hashed C<state_root>, C<collectors_root>, C<indicators_root>, and
C<sessions_root> paths live under the shared temp state tree, not inside the
layered runtime config tree. If a reboot or temp cleanup removes one of those
hashed state roots, the path registry recreates them automatically the next
time dashboard code resolves them.

Its F<runtime.json> metadata is rewritten
only when missing, stale, or not owner-only; an unchanged owner-owned regular
file is left untouched, and a metadata symlink is refused.

Before the housekeeper removes an aged, non-active state root, it walks the
whole root for collector and supervisor pidfiles and JSON records, including
persisted worker PID lists and token maps. Any live or unproven PID, EPERM
probe, unreadable record, incomplete directory census, or unknown supervisor
state keeps the root and all its records unchanged. Collector directories are
inspected even when their names contain `.pid` or `.json`. A torn record is
eligible for age-based removal only after the existing age threshold and only
when the full walk finds no live holder. A collector loop record with an
 active or unknown status and no valid numeric PID also keeps its root.
complete worker PID array or token map is recovered from a torn loop record
only when its key is an object member, while a `null` collection means there
are no workers. An incomplete worker collection keeps the root because its
holders cannot be fully inspected. A file read error after partial bytes also keeps the root. A
live or unproven collector PID that appears after the census is checked again
before removal. Final rechecks probe every distinct positive numeric token in
unchanged collector and supervisor PID files, including tokens after a non-bare
first line; new or changed invalid entries remain refusals.
The housekeeper result names each retained root and gives the reason.

For each path-registry instance, the account name used in the state-root path
is reused while the relevant environment values stay unchanged; changes to
those values are detected and resolved again.

Use C<d2 which E<lt>targetE<gt>> to inspect what C<d2> would
execute before you run it. The command prints one
C<COMMAND /full/path> line for the resolved file and then one
C<HOOK /full/path> line for each participating hook in runtime execution
order.

That works for built-in helpers such as C<jq>, layered custom commands
such as C<layered-tool>, single-level skill commands such as
C<example-skill.somecmd>, and multi-level nested skill commands such as
C<nest.level1.level2.here>.

Command names are string identities, so C<0> is valid when a runnable command
exists at that name. A skill command at C<cli/0> can be invoked as
C<d2 example-skill.0>; a top-level custom command at C<cli/0> can be invoked as
C<d2 0>. Hooks in C<cli/0.d> run before their matching command, including on
the WebSocket command road. C<d2 which 0> and C<d2 which example-skill.0>
report the resolved file and hook paths. Empty or missing command names remain
invalid, and custom command lookup rejects path traversal outside its CLI root.

WebSocket command hooks run in an owned worker process, so a slow hook chain
does not block the serving loop. The service polls completion without waiting,
starts the command only after hooks finish, and retains the service environment
for the hook and command without putting that snapshot in the worker argument
vector. Result-channel variables are reset for each command so stale inline
values cannot override a fresh file-backed result. A pending subscription
keeps its command identity while hooks run. When its last subscriber leaves
and the idle period expires, the worker and its subprocesses are stopped and
reaped before that identity can be reused. Failed hook results refuse the
subscription explicitly. Same-command replacements are queued in arrival
order, so only one replacement hook worker runs at a time; subscribers move
from the existing command only after the replacement has started successfully.
A repeat of a pending replacement joins it directly only when no later
replacement is queued; otherwise the repeat stays at its arrival position. A
terminating exact-identity run also queues behind the active replacement
instead of starting a competing producer.
A failed replacement leaves the last running command and its subscribers
intact. If cancellation stops a producer that owns queued replacements, each
connected queued client receives an explicit refusal before that producer is
released, including when TERM collects the worker immediately. While cancelled
hook descendants are still terminating, queued replay refuses a competing
producer for the same named command. A listener may still join the already-running
replacement during that teardown. Queue replay only
starts for the same client record while it remains
registered and is not draining. Only adjacent live requests for the same
identity coalesce, so intervening replacements retain their position. Duplicate
adjacent declarations share a producer while each keeps its own declaration
acknowledgement. Replay reuses a live matching producer and moves a terminating
producer out of the identity slot before starting its replacement. Producer
cleanup removes an identity slot only while it still points to that producer.
Unsubscribing a queued replacement removes only that queued request. A standing
command subscription the client already holds remains attached and keeps its
idle clock unchanged. The producer PID remains owned until non-blocking
collection lands; a pending collection cannot release its identity.
Worker requests preserve valid UTF-8 filesystem paths as JSON text; paths
containing bytes that are not valid UTF-8 use a validated hexadecimal byte
envelope, so the worker can reconstruct the exact filesystem bytes before hook
lookup. The request is limited to 8 MiB and stored in a private temp file
rather than passed as one process argument. It uses mode 0600 on POSIX; bounded
worker reads and both cleanup paths remove it. Oversized requests are refused
after removing their temporary output and result files. File-backed hook result
channels retain the owned tempfile path separately from the child-readable
descriptor path; clearing a channel drops registry ownership before close and
unlink, tolerates a file already removed, and reports other cleanup errors
without wedging later channel updates. A running command producer takes
ownership of its file-backed RESULT and LAST_RESULT channels, keeping their
descriptors and named files alive through another command's preflight. Producer
teardown closes and removes those files. A channel release failure remains
visible as an explicit warning and does not prevent queued input cleanup. The
ended producer leaves its active identity slot and stays retained for a later
cleanup retry through idle termination and replacement; shutdown reports a
cleanup failure and keeps its producer ownership state. A result handle whose
close fails is not closed a second time, while remaining tempfile cleanup can
still be retried. Failure to allocate either command tempfile returns an
explicit subscription refusal; if hook-result allocation fails after the
output tempfile was created, that output tempfile is removed. A replacement
marks a pending-hook producer cancelled. Its completed hook result is drained
without starting the retired command, and the command identity stays reserved
until worker descendants finish terminating. Invalid WebSocket text remains
rejected by the frame decoder.

If you add C<--edit>, C<d2 which> skips the
inspection output and re-enters C<d2 open-file> with the resolved
command file path so the normal editor-selection behaviour is reused.

Render shell bootstrap for bash, zsh, POSIX sh, or PowerShell:

  d2 shell bash
  d2 shell zsh
  d2 shell sh
  d2 shell ps

The generated zsh bootstrap now loads C<compinit> before any C<compdef>
registration, so a fresh macOS zsh shell can evaluate it without raising
C<command not found: compdef>.

Audit runtime permissions:

  d2 doctor
  d2 doctor --fix

The doctor command also checks staged helper drift under the home runtime's
F<cli/dd/> (the long or short home name, as above) and repairs
dashboard-managed helper content with C<--fix> when the installed helper
assets are current. It also repairs dashboard-managed shell bootstrap lines
previously appended after the non-interactive C<return> guard in
F<~/.bashrc>, with no operating system, distribution or shell check: any host
carrying that file, that guard and those lines after it gets the finding,
Debian-family or not. A comment in the code names Debian-family bash as where
it was met; the code does not test for it.

Resolve or open files from the CLI:

  d2 of --print My::Module
  d2 open-file --print com.example.App
  d2 open-file --print javax.jws.WebService
  d2 of --print notes
  d2 of --print . 'Ok\.js$'
  d2 of --print foobar 456.txt
  d2 open-file --print path/to/file.txt
  d2 open-file --print bookmarks index

Query structured files from the CLI:

  printf '{"alpha":{"beta":2}}' | d2 jq alpha.beta
  printf 'alpha:\n  beta: 3\n' | d2 yq alpha.beta
  printf '[alpha]\nbeta = 4\n' | d2 tomq alpha.beta
  printf 'alpha.beta=5\n' | d2 propq alpha.beta
  d2 jq file.json '$d'

Start the local app:

  d2 serve

Open a saved page at its rendered route, C</app/E<lt>idE<gt>>. On a saved
page render, Share or Bookmark This Page links to that canonical render,
View Source opens the plain-text C</app/E<lt>idE<gt>/source> route, and
Edit this page opens C</app/E<lt>idE<gt>/edit>. Nested page ids keep their
path segments, and encoded characters are escaped once. If an id ends in
C</source> or C</edit> after a preceding path segment, its Share link adds
C<?dd_render=1> so the dispatcher opens the rendered page instead of the
colliding source or editor route; bare IDs C<source> and C<edit> keep ordinary
Share URLs. These rendered-page links do not change the root editor's existing
Share link. When a saved bookmark occupies or invalidates the C</app> alias of an
explicitly opened /skill route, Share and View Source stay on that skill route.
The same applies when a child skill owns the longer smart route for a parent
dashboard. A custom route remains the Share and View Source destination when
its /app alias selects a child skill; decoded custom path segments are
percent-encoded once. Legacy C</app> C<bookmarks> handling is
also included in that alias check: if consuming the prefix would select a
different dashboard, Share and View Source stay on the explicit skill route.
Edit remains available when only the render alias consumes the prefix and
C</app/E<lt>idE<gt>/edit> still resolves to the requested dashboard; it is omitted
when the editor alias resolves elsewhere. Nested skill identities dispatch by longest installed
prefix. A C</skill> URL ending at a nested child skill serves that child's
index instead of a same-named parent route; a bare top-level
C</skill/E<lt>nameE<gt>> route remains unavailable. When a saved bookmark or
provider shadows its C</app> alias, a nested skill whose route tail is empty
keeps its bare C</skill> URL for Share and View Source, so a deeper installed
skill named C<index> cannot take over those links. Registered page providers
also reserve their C</app> aliases, so explicit skill Share
links do not open a provider page. If only a provider owns the rendered alias
and no saved bookmark does, Edit remains because its editor route still
resolves to the skill document. Malformed provider inventories warn and keep
the explicit skill route. Invalid saved aliases and other saved-entry read
failures stay visible as warnings while the explicit skill route remains
available. Edit is omitted when a saved bookmark or another skill makes its
alias resolve to a different document; a raw
URL bookmark's editor route keeps its 409 response because the entry is not
editable. The ordinary /app route keeps saved-bookmark precedence, including
redirects for raw URL entries. A skill Play
POST renders typed content in memory, so its existing View Source door stays
on the editor route; the source route reads the stored skill file instead.

With C<d2 serve --no-editor>, these rendered Share, View Source, and Edit
links are hidden and the direct editor and source routes remain guarded.

Open the root path with no bookmark path to get the free-form bookmark editor directly. The browser now splits bookmark sections into separate editor blocks instead of making you manage one long source textarea by hand, but it still saves the same on-disk bookmark file format behind the scenes.

Keyboard or pointer focus on any editor control shows a 2px blue C<#2273c2> ring around the whole editor block, including its label and editor surface. The shared C<.editor-block:focus-within> rule covers instruction blocks, multiline title areas and single-line title fields. The ring uses a shadow, so gaining or losing focus does not change block dimensions or scroll geometry. The title input clears its native outline to avoid a second indicator. In forced-colours mode, the whole block receives a 2px C<CanvasText> outline with a 2px offset so focus remains visible when the operating system suppresses box shadows.

The editor focus regression test parses selector lists only at top-level commas, rejects malformed selectors, checks layout declarations across all focus selectors that can affect editor controls and their enclosing form and page elements, and requires coverage for outline suppression outside the exact whole-block ring. It also verifies the title input's native outline suppression, rejects extra forced-colours indicators on inner controls, handles escaped declaration delimiters, rejects unsupported selector-list members as a whole, checks non-focus selectors that could reset the winning forced-colours outline with element-type specificity, treats C<:where()> as zero-specificity even when it wraps nested selector functions, and rejects fallbacks gated by unproven C<@supports> conditions or cascade layers. The served-page count shares the cascade check's fallback eligibility, excluding the no-grid support branch because this editor is grid-based. Layered suppressions cannot outrank the unlayered fallback.

On long editor pages, the Play and Save page bar stays at the top of the viewport while the page scrolls. Above 900px, the page-sections rail sticks below the bar and scrolls within its own column when it is taller than the available viewport. At phone widths, the rail keeps its existing layout and the bar keeps the same buttons, rows, size, order, and wording. The page measures the rendered toolbar height synchronously and uses it for the desktop rail and focused-field offsets. A ResizeObserver keeps the value current when toolbar content wraps or changes size; when ResizeObserver is unavailable, a window resize listener remeasures it. The 59px desktop and 90px phone CSS values are initial fallbacks. Printing returns the bar and rail to normal document flow.

An existing bookmark that the editor cannot read is shown as uneditable. Save, Play, and autosave are refused without changing it, including when the bookmark shares a direct route with a skill page. Invalid write targets, including non-directory ancestors in the active layer, retain PageStore's 400 response. The recovery link opens a blank editor even when the saved index page is the ordinary root destination.

On Windows, wide page-reparse checks and directory-watch registration interpret the exact filesystem path bytes through the active Windows ANSI code page (ACP). ACP 65001 uses Encode's C<UTF-8> name directly. This keeps nested page saves and watches aligned with the name that the byte filesystem road placed on disk, including non-ASCII ancestor bytes. This path does not add support for names outside the active ACP; Linux and macOS paths are unchanged.

If you start the web service with C<d2 serve --no-editor> or C<d2 serve --no-endit>, the browser stays read-only. The server refuses direct editor/source routes, action POSTs, executable Ajax and skill routes, registered skill API routes, WebSocket command subscriptions, attach requests, and input sent to a running command. Caller-supplied transient page and Ajax CODE tokens are refused in both modes, whether they arrive in the query or form body. A transient page token containing Template Toolkit directives is also refused, since templates can call Perl helpers even without a CODE section. Saved C</ajax/E<lt>fileE<gt>> and C</ajax?file=E<lt>fileE<gt>> handlers keep a request parameter named C<token> as handler data and never decode it as transient CODE. Configured saved-page rendering remains available. Login/logout, static assets, status reads, C<ws:collectors>, and C<d2.ws.status> remain available. In normal editor mode, saved actions and executable Ajax/skill routes still work; transient CODE tokens remain refused.

If you start it with C<d2 serve --no-indicators> or C<d2 serve --no-indicator>, the right-top browser chrome is cleared while normal page rendering still works.

Stop the local app and collector loops:

  d2 stop

Interactive terminal runs now print a task board on C<stderr> first, then
mark each stop step as it finishes so the command does not appear hung while
the runtime waits for managed shutdown.

Stop returns success only after its owned web process family is confirmed
gone. It waits up to 10 seconds after TERM, sends KILL only to members whose
identity still matches, then confirms for up to 5 further elapsed seconds.
An already-gone family returns without waiting. If a member or collector
survivor cannot be confirmed, C<d2 stop> names it and exits non-zero; it does
not signal another runtime's process.

When the workers starter can read its start token, managed web starts publish
a complete process identity before a helper can replace the starter record.
If the starter token is unreadable, it warns and continues to helper launch
without a record or pidfile, as ruled on 19 Dec 2026. The identity includes the
process start token and runtime scope. A stop signals only a generation that
passes the matching identity checks. The pre-TERM recheck compares packed
snapshots by start ticks first, so an epoch refinement does not withhold TERM
from the same generation; an actual start-tick mismatch still refuses the
signal. A refused family member is named and
retained as unproven;
the captured token, when available, is saved for a later stop to compare with
the live generation. A tokenless claim is naming-only and never authorises a
signal. A fresh census token replaces an older saved token for that same pid.
If the live holder cannot be proven, the stop remains pending and reports it;
the retained claim never authorises a signal, including after pid reuse.
If a writer cannot establish whether a pid is live, record publication fails
instead of leaving that pid tokenless. If the stop-time record census or ajax
record directory, file or liveness check fails, the naming pass reports the
error rather than claiming that the scan completed cleanly.
If a start-time identity census cannot read its records, startup reports the
census error before launching a web service; it does not treat an incomplete
scan as an empty one. Existing malformed or empty web and supervisor state
files, and collector loop state that decodes to a non-object, also make that
strict census fail visibly.

When a complete web state record has been published but its pidfile write
fails, the command reports the pidfile error and keeps the complete state
record available for discovery. It does not terminate the recorded listener.
If the state record itself fails to publish, teardown is limited to the
spawned process family identified by its captured identity anchor. A source
file that cannot be unlinked after a complete state overwrite produces a
visible cleanup warning; it does not turn the committed target into a failed
publication.
Serve-worker startup aborts before writing `web_pid` if the starting-state
record is refused. Collector loop-state writes use `CORE::close` to detect a
failed final flush and attempt to remove the incomplete staging file while
preserving the previous committed state. If staging-file removal fails, the
writer warns and leaves the file for later cleanup. Stale collector recovery warns and retains files if
the loop record cannot be read; stop refuses to act when its cleanup snapshot
cannot be read, and shutdown exits with a visible warning while retaining the
files. Windows web teardown keeps a failed kill-confirmation result even when
later cleanup succeeds.

An active C<starting> record is not reported as an already-running service to
a concurrent start. Unresolved family claims remain in web state through
discovery and cleanup until their generation is positively known to be gone.
When a stop retains a family claim, it reads the latest published web state
under the exclusive state-publication lock before saving the claim and
preserves that generation's identity and endpoint. Claims from the current
state and the stop verdict are merged without granting signal authority to
any claim.
Claim pruning also reads and updates the latest state under that lock, so a
concurrent stop cannot erase a newly merged claim. Cleanup checks the captured
generation against the latest state before removing files and refuses stale
or tokenless snapshots. A cleanup without a snapshot preserves a live recorded
process. The late-generation watch compares normalized process tokens while
still excluding zombies, so raw procfs formatting differences do not drop a
same-generation process.
Web discovery warns if it cannot refresh state under the publication lock and
continues read-only discovery from the last state it read, so a lock failure
does not hide a proven listener from stop. It checks the refreshed state again
before returning a running service, so a concurrently published live
C<starting> record is not adopted. If refresh fails on a stale C<starting>
snapshot, discovery excludes that same pid but may return a separate proven
listener. It does not retry the lock through cleanup. Signal shutdown reuses a
state lock already held by the interrupted operation instead of waiting on the
same lock again. A tokened family claim replaces a tokenless claim for the same
pid, and empty cleanup succeeds without a stale-generation warning when no
current state exists. Proven descendants captured by the early family census
remain in the final stop verdict even if teardown reparents them before the
later census.
An incomplete process-family census remains incomplete even if the final
census succeeds. Collector-loop discovery also checks a regular committed
C<loop.json> when pidfile publication failed or a stale pidfile names a reaped
predecessor. Stop prefers a distinct live PID from committed state when the
stale predecessor's number has been reused by an unrelated process, so the
reused PID is neither signalled nor used to delete the successor's records.
Discovery returns that loop only when the live process matches the record's
identity and runtime scope, and checks the state before removing it.
If no committed state remains, a stale pidfile is then cleaned up. Collector
startup also retries process and state discovery after rejecting a stale
pidfile PID, adopts a proven successor, and repairs the pidfile before return.
If the adopted successor's start token is unreadable, it warns and returns the
PID without publishing or repairing a record.
Every detached collector loop waits on its per-collector publication lock and
confirms its committed identity record before its first tick can launch a
worker. A starter that deliberately proceeds without a readable process token
passes a unique one-start authorisation marker so that this documented
tokenless path can continue; a missing identity record alone never grants that
permission. If other starter publication fails, the loop exits without
starting work.
Stale loop cleanup uses the same lock, compares the observed generation with
current state including both ticks and epoch tokens, and retains records while
active worker PIDs remain. A web stop also returns an unconfirmed result if
state-file cleanup fails, emits a failed progress status, and keeps restart
from claiming that a process survived when teardown completed but cleanup did
not.
The focused pre-TERM generation regression also asserts that it read the
refined identity snapshot before accepting TERM after an epoch refinement.
The all-scope stop performs its legacy-record census before collector teardown.
If that census fails, it still attempts collector and web teardown and then
reports the census failure. If the collector supervisor state cannot be read,
collector loops are still stopped before that error is reported; an all-scope
stop also attempts web teardown and then reports the supervisor error. A
collector-only stop does not depend on the web and ajax census.

Restart the local app and configured collector loops:

  d2 restart

Interactive restarts print a task board on C<stderr>. The active step is
highlighted, and completed or failed steps receive a status marker. The final
JSON result remains on C<stdout>.

The central stop helper converts a signal name to its number before
signalling, which is what a minimal Alpine or iSH Perl that does not accept
names such as C<TERM> needs. The collector fleet is numeric too, signalling
15 then 9 on POSIX. Other teardown paths - command and action endings, the
temp steward where procfs stands, parts of the runtime and skill managers,
the serve-children ending, and menu teardown's named C<STOP> while it
censuses a wedged helper's family - still signal by name, and Windows ends
processes with C<taskkill>. So a name-rejecting Perl
is supported on the central path and not promised a clean stop on every
path; that gap is a defect, not a property.

Stop commands and process scans share one 180-second wall-clock deadline.
A timeout or unreadable scan cannot be reported as a clean stop. On POSIX,
if a saved-Ajax worker is live while its process-tree census cannot be read,
the worker record is marked unjudged. A later successful listing does not
clear that mark because a child may have left the visible tree during the
unreadable interval; the record is kept and the stop reports the uncertainty.
An empty process-tree result is unknown as well as a failed read, both for the
initial census and for records published during escalation. Saved Ajax record
locks use nonblocking waits during a stop. Before consuming a record, cleanup
holds the same sibling lock as publishers, reloads the current generation,
sticky unjudged mark and retained child pairs, and keeps the record if that
state cannot be judged clear. It takes a fresh process listing to judge the
reloaded pairs. Escape cleanup follows the same rule. When cleanup keeps a
record, newly merged retained child pairs are written back while the sibling
lock is still held. A signal escape re-entering interrupted cleanup keeps the
record without reacquiring its active lock.
Bounded external commands leave up to 2.5 seconds inside that deadline for
termination and reaping; a command is not started when that cleanup window
cannot be preserved.
Windows shutdown polling uses the same deadline-charged wait and passes the
runtime sleep callback so its polling seam remains observable.
The Windows taskkill helper gets a bounded chance to finish the process tree
before fallback cleanup; helper cleanup and command reaping stay inside the
reserved deadline window.
Bounded POSIX command cleanup keeps the process-group leader unreaped until
the final signal is sent to any surviving group members, preventing a reused
group id from receiving that signal. An all-scope restart reports collectors
that remain live as C<left standing> entries in its result, with their stop
details. Automatic restart selection excludes manual collectors even when a
structured stop result says they stopped; manual jobs remain on-demand.
Windows listener discovery accepts only the specific no-match response as an
empty listener table. Other query errors refuse a clean stop, and a missing
per-process title reader has no alternate road and also refuses. Per-pid C<ps>
title and creation-time queries accept the silent missing-pid result as an
absent process while still refusing timeouts and real scan errors. A
creation-time query also refuses when C<ps> cannot start.
When procfs is unavailable on POSIX, RuntimeManager reads one complete
C<ps> process listing with pid, parent pid, process group, state, and UTC start
time. A failed, empty, or malformed listing stays unavailable and cannot be
mistaken for a quiet family census. The native macOS Issue 574 proof starts a
detail-open helper as a child of a registered foreground fixture, invokes
C<d2 stop web>, checks that the service and helper are absent from the process
census, then starts a fresh foreground and helper.
The bounded POSIX census skips pid-zero or pgid-zero kernel rows; malformed
ordinary process rows leave the census unavailable.
Web-state and collector publication locks poll nonblocking against the shared
stop deadline and retain state when the lock cannot be acquired in time.
Collector status and log locks use the same deadline during stop operations and
keep their established blocking behavior outside a stop. Stop status updates
run before loop-file removal, and internal cleanup clears stale running counters
without recording a user-stop timestamp. If a collector removes its own loop
files after TERM, the waiting stop still reconciles status under the publication
lock. Internal rollback, watchdog, and update stops do not create user-stop
records.
Unconfirmed collector cleanup remains an unclean stop result. Post-KILL confirmation
uses that same deadline. Internal restart returns
detailed stop results without recording idle collectors as user-stopped.
Configured automatic idle collectors still take part in restart selection;
manual collectors remain on-demand. A surviving supervisor and any automatic
restarts withheld by it remain explicit in the result.

Create a helper login user:

  d2 auth add-user <username> [--password-stdin]

Inspect helper accounts and their standing browser sessions:

  d2 auth list-users
  d2 auth list-sessions

Revoke sessions while retaining the helper account:

  d2 auth revoke-sessions <username>
  d2 auth revoke-sessions --all

The session listing shows only an eight-character session-id prefix. The
account listing omits password salts and hashes. Bulk revocation attempts
every account it can reach and exits with a named failure if any account
could not be judged or updated; restore the affected storage and rerun the
revoke in the same layer context. To revoke a username literally named
C<help>, use C<d2 auth revoke-sessions -- help>.

Session-epoch revocation is enforced only by server processes that check the
account epoch. Drain every pre-epoch HTTP and WebSocket process sharing these
account and session roots before relying on session revocation; older binaries
do not read the epoch and cannot enforce it. Before rolling back to a pre-epoch
build, stop the epoch-aware readers and isolate or clear retained session files
across all affected layers before starting the older build.

Remove a helper login user:

  d2 auth remove-user helper

Helper sessions show a Logout link in the page chrome. Logging out ends only
the presented session and keeps the helper account. Rotating the helper
password or removing the account invalidates its issued sessions. Other
sessions for the same account remain valid after one session logs out. Helper
page views also show the helper username in the top-right chrome instead of
the local system account. Exact-loopback admin requests do not show a Logout
link.

=head1 SYSTEM MENU SERVICE ISOLATION

The macOS System Menu is an optional surface around the foreground dashboard
service. C<SystemMenu::Runner-E<gt>run_with> keeps the service callback running when
menu startup or a later worker start fails, and reports the menu failure on
stderr. A dedicated watcher process owns the menu worker and restarts an
unexpectedly ended worker with growing backoff capped at 30 seconds. Service
shutdown stops and joins the watcher and worker; an unconfirmed shutdown stays
visible and keeps ownership state for a later retry.

If a replacement watcher starts but its identity note cannot be published,
the monitor confirms cleanup of that child, reports the failure, and retries
with growing backoff capped at 30 seconds while the foreground service remains
available.

On POSIX, watcher notes require a readable process start token. If identity
capture fails, the monitor ends and reaps the child it just spawned before it
retries; an older bare pid note for an exited child does not block recovery.
Live processes with unproven identity remain untouched, and the monitor does
not start a duplicate watcher while their status is uncertain. The monitor
collects an exited child named by an older bare pid note before replacing it.
Unreadable replacement cleanup retries until the child is confirmed gone, and
the bounded reap result prevents a second signal after the child has been
collected.

Menu hints are capped at 500 bytes. Detail text is capped at 64 KB with a
head, tail, and byte-count marker. UTF-8 boundaries are preserved. The menu
root normally uses the visible name C<D2>; when a collector takes that name,
the root receives a collision-free internal identity that stays consistent
across projection, wire updates, and refreshes. Collector names and icons
remain unchanged. The menu worker uses processes and does not require Perl
interpreter threads. The C<Issue 551 native platform proof> workflow runs the
ticket pin on native Linux AMD64, Linux ARM64, macOS ARM64, and Windows AMD64
runners; Windows cells that stage POSIX-only menu shapes are named skips.

=head1 RENDERED PAGE PRINTING

Printing a rendered page uses a print-only Letter sheet with zero page margins and a white product background. The print rules hide C<.dd-top-chrome> and the product navigation and live-update notice only when marked with C<data-dd-print-owned> under C<body E<gt> main>. User-authored navigation in page content or direct CODE output, and user content reusing the notice ID, remain printable. They set the product body text to 16 CSS pixels and position the product card with a 69px top margin, 684px maximum width, and 28px padding. They remove the shadow only from C<body E<gt> main>. Generic C<header>, C<nav>, nested C<main>, and universal selectors are not targeted, preserving user-authored content and styling. The editor route does not receive these rules, and the rules are inactive on screen. The focused regression is C<t/1269-issue742-rendered-print.t>; the Letter PDF proof at 110 DPI compares the 935x1210 first page with the Ada reference. The measured full-page RMSE is 0.00718638. With the 20-paragraph fixture, page one matches the 19 paragraphs visible in the reference and the 20th paragraph flows to page two without clipping.

=head1 SECURITY

Security-sensitive changes require an OWASP ASVS review and a cross-check against the OWASP Top 10, alongside repository security checks. The repository checklist still lists the fourteen ASVS 4.0 chapters; OWASP ASVS 5.0.0 has seventeen, and the remap of the checklist and its evidence to those chapters is still owed, so full ASVS 5.0 coverage is not claimed.

On Windows, owner-only ACL setup decodes native paths and account identity components separately with the active ANSI code page and decodes redirected C<icacls> and C<whoami> output with the active OEM code page after confirming Encode supports that page. Already-decoded Unicode is preserved. The bounded Windows PowerShell 5.1 child receives its system module directory and safe optional program-wide and user directories, excluding inherited PowerShell 7 paths and unsafe optional roots. Broad or unreadable ACLs remain fatal; startup can continue after a setter failure only when a fresh ACL read confirms owner-only access. Cross-platform ACL fixtures provide code-page stubs so their fakes do not load Windows-only APIs.

WebSocket companion shutdown uses the earlier of its two-second wait limit and the absolute shared stop deadline when one is active. A companion that does not exit remains owned for a later stop retry.

The CPAN audit gate checks Perl source in C<app.psgi>, C<bin>, C<lib> and C<share>. Its disposition guards ignore POD, text after C<__END__> or C<__DATA__>, comments and JavaScript, while retaining the executable Dancer2, XSendfile and File::Temp activation forms. Source symlinks and scan errors stop the gate explicitly rather than being followed or ignored.

=head1 TESTING BOUNDARIES

The Issue 547 native WSS proof runs C<t/1174-issue547-wss-bridge.t> and
C<t/1179-issue547-steward-owner-watch.t> on Linux AMD64, Linux ARM64, macOS
ARM64 and Windows AMD64. The second file pins bounded harness-owner shutdown
after the Windows wait hang. The Windows workflow stages Socket with its native
XS bootstrap, verifies the module in the architecture-specific install
directory, and activates that path before probing it. The workflow contract
pins run in Git checkouts and fail if the workflow file is missing. Distribution
archives omit Git metadata and the workflow file, so those repository-only
assertions skip there.

The C<t/1191-issue612-play-after-typing.t> test extracts the real editor script from the app response and runs it in Node's VM with DOM stubs and a virtual clock. The focused C<t/1224-issue634-harness-limits.t> test instead extracts the driver from C<t/1191>, supplies an empty page script, and probes the harness itself; it does not test the editor script. The driver can stage scenario-specific confirmation answers and models target-local focus and blur events, including their order, related target, and active element checkpoints. It does not model layout, painting, general event bubbling or capture, browser default actions, real navigation, back-forward cache timing, or live fetch and beacon delivery. Its 64 KiB item describes the cumulative keepalive request-body budget shared by keepalive fetches still in flight and queued beacons; it does not describe browser storage or eviction. Form submissions are replayed by the test rather than bridged to a running application. A passing VM test proves only the behavior its probes drive; it is not evidence for browser behavior the model does not implement. The C<t/1224> child runner checks timeout and signal status before JSON decoding, so empty output from a failed child is reported as a child failure; it also enforces a 60-second timeout. The C<t/1191> runner captures raw wait status and has no timeout. The two signal-status checks skip on Win32 because its wait statuses do not use POSIX signal encodings. Run C<prove -j 10 -b -lv t/1224-issue634-harness-limits.t> from a source checkout; this test and its driver are excluded from release archives.

=head1 SEE ALSO

The deep topics live in their own guides:

=over 4

=item * L<Developer::Dashboard::Guide::Pages> - creating and working with saved pages

=item * L<Developer::Dashboard::Guide::Collectors> - working with collectors

=item * L<Developer::Dashboard::Guide::WebSocket> - live streams over WebSocket; browser sources are checked against the actual public serving port, including SSL front-proxy and overridden C<--port> runs; invalid explicit serving ports remain unknown and fail the origin check; explicit ASCII Host ports must match the WebSocket listener, outer optional Host whitespace is trimmed, and duplicate authority headers are refused

=item * L<Developer::Dashboard::Guide::Docker> - Docker Compose workflows

=item * L<Developer::Dashboard::Guide::Prompt> - prompt integration

=item * L<Developer::Dashboard::Guide::Access> - browser access model and API keys

=item * L<Developer::Dashboard::Guide::Runtime> - runtime lifecycle and state updates

=item * L<Developer::Dashboard::Guide::Skills> - the skills system

=item * L<Developer::Dashboard::Guide::Features> - feature reference

=item * L<Developer::Dashboard::Guide::EnvFiles> - layered environment files and variables

=item * L<Developer::Dashboard::Guide::Namespacing> - module namespacing and built-in command help

=item * L<Developer::Dashboard::Guide::FAQ> - frequently asked questions

=item * L<Developer::Dashboard::Guide::Errors> - errors, warnings and exit codes

=item * L<Developer::Dashboard::Guide::Embedding> - embedding in Perl code

=item * L<Developer::Dashboard::Guide::Maintainer> - maintainer guide

=back

=head1 AUTHOR

Developer Dashboard Contributors

=head1 LICENCE

This library is free software; you can redistribute it and/or modify it under
the terms of the MIT licence. The repository root C<LICENSE> file carries the
canonical MIT text for the repository and for GitHub licence detection. It is
not the file the distribution packages: F<dist.ini> excludes the root
C<LICENSE> from the gathered tree and generates the licence file from the
declared MIT licence instead.

Like most widely used open-source licences, those licence texts include strong
disclaimers. In practical terms the software is provided C<"as is">, no
warranty is given, and the authors are not accepting liability for damages
caused by somebody using the free software wrongly or suffering a problem on
their own side. That licence disclaimer is the main baseline protection for
normal open-source distribution, although it is not unlimited and local law
can still matter.

=cut
