use strict;
use warnings;

# Keep one final status marker registered before any product modules load, so
# it runs after their END handlers. Input: Perl's final child status and this
# test's last named stage. Output: failure-only teardown diagnostics on stderr.
our $ISSUE547_FINAL_STAGE = 'test compilation';
BEGIN {
    END {
        my $raw_status = $?;
        if ($raw_status != 0) {
            print STDERR "issue547 final END status [$raw_status] stage [$main::ISSUE547_FINAL_STAGE] errno [$!] error [$@]\n";
        }
    }
}

# Issue 547 pins: the HTTPS WebSocket bridge lives.
#
# The page derives wss: from an HTTPS page, but the
# WebSocket listener was plain INET with no TLS anywhere, the
# companion never learned the serve was SSL, and the browser
# retried flat every second for ever with nothing shown.
# Investigation 537 cases 12, 95 and 94, one root.
#
# Contract, ruled by Ryan on 17 Dec 2026:
#
# - Developer::Dashboard::WebSocket->new(paths => $paths,
#   ssl => 1) terminates TLS on the websocket port with the
#   dashboard certificate (Web::Server's self-signed pair).
#   Optional ssl_cert_file and ssl_key_file constructor
#   arguments name another pair; absent, the dashboard pair
#   stands. An unusable pair dies at start naming the
#   certificate - the listener never serves plain in silence
#   under an ssl construction.
# - Without ssl the plain ws listener is unchanged by this
#   issue, including admission of a client while earlier
#   handshakes are incomplete. The bounded handshake table
#   applies only to the TLS listener.
# - A plain client against the TLS listener is refused
#   without taking the loop down: the next TLS client is
#   still served.
# - The companion reads the serve's SSL standing
#   (DEVELOPER_DASHBOARD_WEB_SSL, set by the foreground
#   roads before the companion starts), so an HTTPS serve
#   starts a TLS companion, and a certificate death in the
#   ssl form is rethrown, never swallowed as an ordinary
#   warning: the web must not serve believing the bridge
#   is up. Staged real below, judged on the wire.
# - The certificate served is the certificate named: the
#   dashboard pair by default, the explicit pair when given,
#   judged by fingerprint. An expired certificate dies at
#   start naming it.
# - Live collector data travels over TLS, a large line
#   whole, and a plain client held open wedges nothing.
# - The page surface is a real element, id
#   bridge-disconnected: visible with text while the bridge
#   is disconnected, cleared on a successful open. Staged
#   real below, the rendered page in jsdom.
# - The bridge reconnect backs off: first retry after
#   1000 ms, doubling on consecutive failures, capped at
#   30000 ms, reset by a successful open. A failed or
#   dropped connection fires the named disconnected state
#   through onstate, and the dashboard page shows it.
#
# Honesty limits, named not chased: a browser refuses an
# expired or untrusted wss certificate before JavaScript
# sees a reason, so the page can show disconnected, never
# why; the named certificate failure is the start-side
# death. The companion is staged through RuntimeManager
# in the fixture home and the page through the product's
# own rendering in jsdom; a whole background serve and a
# real browser still belong to the branch proof and rig,
# and a Linux green here is not that evidence.
#
# The issue 734 seam, named bound to Ryan, never glossed
# (20 Dec 2026, read against the recomposed tree and issue
# 547's acceptance criteria). The Windows background start
# now carries a 33 second wall deadline from the start of
# the start (RuntimeManager _start_web_windows_background),
# beside the 300 poll count. Two things this file does NOT
# judge, and no seam cell here may pretend to:
# (1) A slow SSL start inside that window. The child builds
#     the web server (the certificate generation and profile
#     verify inside it), starts the TLS companion (its own
#     setup bound, 5 seconds by default, a non-certificate
#     setup failure there being a warning the web serves
#     through), and only then runs and binds the web port
#     the poll watches - all of it inside the 33 seconds,
#     with slow Windows enumeration spending the same
#     window. t/1255 pins the poll's own arithmetic at seams
#     (a proven listener at 28 seconds still minted, a
#     refusal inside 50); the real SSL child's time to bind
#     on a loaded Windows leg is a real-leg fact, and a seam
#     that staged the listener's appearance would judge the
#     seam's clock, not the child's. Acceptance criterion 2
#     (whole background HTTPS serve on a real leg) is where
#     it is judged, timed, or it stands unjudged.
# (2) Criterion 3, background certificate death: RuntimeManager
#     prepares and proves the dashboard pair before spawning the
#     background server. An expired pair makes start_web fail with
#     the certificate path and expiry; no listener or running state
#     is left behind. The cells below exercise the real background
#     start on each road at its own budget, then run a valid-pair
#     control on the same ports. Each road is judged only on its own
#     platform: the Windows cells skip by name on this POSIX leg. The
#     dedicated workflow is build-only on Windows, so it does not provide
#     native Windows runtime proof for these cells.

use Config ();
use Capture::Tiny qw(capture);
use Cwd qw(abs_path);
use Digest::SHA qw(sha1);
use Errno qw(EACCES EAGAIN EWOULDBLOCK);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Select;
use IO::Socket::INET;
use JSON::XS ();
use MIME::Base64 qw(encode_base64);
use Scalar::Util qw(dualvar refaddr weaken);
use Test::More;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
# One call, lib first (the t/1184 shape): this file named no
# product path of its own, so a prove -b run judged blib/lib
# alone and a stale blib copy could stand in for the branch.
# Stacked use lib lines each unshift, so they would reverse
# this order; the XS still resolves from blib/arch later.
use lib "$Bin/../lib", "$Bin/../blib/lib", "$Bin/../blib/arch";
use Developer::Dashboard::PerlEnv ();
use Local::WebSocketProbe;

use Developer::Dashboard::Platform qw(command_in_path_direct is_windows);

{
    package Local::Issue547::PendingSocket;
    our @ISA = ('IO::Socket::INET');

    # pending()
    # Reports TLS record-layer bytes for a non-blocking fixture socket.
    # Input: socket object; the fixture deliberately keeps this true so a
    #         later loop pass retries bytes that were not readable earlier.
    # Output: true.
    sub pending { return 1 }
}
{
    package Local::Issue547::WantSocket;
    our @ISA = ('IO::Socket::INET');

    # accept_SSL()
    # Models a non-blocking TLS handshake that still wants I/O.
    # Input: socket object; no handshake bytes are consumed by this fixture.
    # Output: undef, matching IO::Socket::SSL while a handshake is incomplete.
    sub accept_SSL { return }
}
{
    package Local::Issue547::ProcessCensusRunner;

    # _process_group_census_rows()
    # Returns a deterministic platform process census for the RuntimeManager pin.
    # Input: runner object. Output: its configured process row array reference.
    sub _process_group_census_rows {
        my ($self) = @_;
        $self->{calls}++;
        return $self->{rows};
    }
}
{
    package IO::Socket::SSL;
    our $SSL_ERROR;
}
package main;

my $JSON = JSON::XS->new->allow_nonref;

# _fixture_child_perl5lib()
# Builds the ordered Perl library path passed to dashboard child processes.
# Input: none; reads this test's @INC, checkout location and optional staged
# XS override from DEVELOPER_DASHBOARD_PERL5LIB_PREPEND.
# Output: PERL5LIB string that keeps a staged native Socket pair ahead of the
# active Perl core paths while retaining checkout-local library ordering.
sub _fixture_child_perl5lib {
    my $repo_root = abs_path( File::Spec->catdir( $Bin, '..' ) );
    my $dashboard_lib = File::Spec->catdir( $repo_root, 'lib' );
    my @existing = map { File::Spec->rel2abs($_) }
      grep { defined && !ref && length } @INC;
    my $switchboard_local = File::Spec->catdir(
        $repo_root, 'bin', '..', 'local', 'lib', 'perl5'
    );
    push @existing, $switchboard_local,
      File::Spec->catdir( $switchboard_local, $Config::Config{archname} || '' );
    return Developer::Dashboard::PerlEnv->perl5lib_env(
        dashboard_lib => $dashboard_lib,
        existing      => \@existing,
    );
}

die 'DD_REQUIRE_ITHREADS is set but this Perl has no interpreter threads; t/1174 cannot be judged on this leg'
  if $ENV{DD_REQUIRE_ITHREADS} && !$Config::Config{useithreads};
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
my $socket_pair_dir = tempdir( CLEANUP => 1 );
{
    local $ENV{DEVELOPER_DASHBOARD_PERL5LIB_PREPEND} = $socket_pair_dir;
    my $path_sep = Developer::Dashboard::PerlEnv::path_separator();
    my @child_paths = split /\Q$path_sep\E/, _fixture_child_perl5lib();
    my $socket_pair_index = -1;
    my $perl_core_index  = -1;
    for my $index ( 0 .. $#child_paths ) {
        my $path = File::Spec->canonpath( $child_paths[$index] );
        $socket_pair_index = $index
          if $path eq File::Spec->canonpath($socket_pair_dir);
        $perl_core_index = $index
          if $path eq File::Spec->canonpath( $Config::Config{privlib} );
    }
    ok( $socket_pair_index >= 0 && $perl_core_index >= 0
          && $socket_pair_index < $perl_core_index,
        'issue 547: fixture child keeps the staged Socket pair ahead of core Perl XS paths' );
}
{
    my @candidates = ( undef, 0, 70000, 45232, 45233, 45233, 45234 );
    my %occupied = ( 45232 => 1 );
    my ( $web_port, $ws_port ) = _issue547_pick_free_port_pair(
        sub { shift @candidates }, sub { $occupied{ $_[0] } },
    );
    is_deeply( [ $web_port, $ws_port ], [ 45233, 45234 ],
        'issue 547: port pair retries invalid, occupied and duplicate allocator results' );
    my $died = !eval {
        _issue547_pick_free_port( sub { undef } );
        1;
    };
    my $exhaustion_error = $@;
    ok( $died, 'issue 547: port selection dies when the allocator never returns a port' );
    like( $exhaustion_error, qr/could not allocate a valid local port after 16 attempts/,
        'issue 547: port selection reports allocator exhaustion' );
}
{
    is_deeply(
        _issue547_ephemeral_port_range_from_output( 'linux', "32768\t60999\n" ),
        { first => 32768, last => 60999 },
        'issue 547: parses the Linux configured ephemeral port range'
    );
    is_deeply(
        _issue547_ephemeral_port_range_from_output( 'darwin', "49152\n65535\n" ),
        { first => 49152, last => 65535 },
        'issue 547: parses the macOS configured ephemeral port range'
    );
    is_deeply(
        _issue547_ephemeral_port_range_from_output(
            'MSWin32',
            "Protocol tcp Dynamic Port Range\nStart Port      : 49152\nNumber of Ports : 16384\n",
        ),
        { first => 49152, last => 65535 },
        'issue 547: parses the Windows configured ephemeral port range'
    );
    is_deeply(
        _issue547_ephemeral_port_range_from_output(
            'MSWin32',
            "Protocole TCP plage dynamique\nPort de début : 49152\nNombre de ports : 16384\n",
        ),
        { first => 49152, last => 65535 },
        'issue 547: parses Windows port numbers without English labels'
    );
    my $bad_windows_range = !eval {
        _issue547_ephemeral_port_range_from_output(
            'MSWin32', "Protocole TCP plage dynamique\nPort de début : 49152\n"
        );
        1;
    };
    ok( $bad_windows_range,
        'issue 547: rejects an incomplete Windows range after a valid parse' );
    my $bad_range = !eval {
        _issue547_ephemeral_port_range_from_output( 'linux', "65530 61000\n" );
        1;
    };
    ok( $bad_range, 'issue 547: rejects an invalid or reversed ephemeral range' );
    my @checked;
    my $candidate = _issue547_allocate_non_ephemeral_port(
        { first => 32768, last => 60999 },
        sub { push @checked, $_[0]; return $_[0] == 12000 },
        12000,
    );
    is( $candidate, 12001,
        'issue 547: allocator advances past a bind-confirmed occupied candidate below the ephemeral range' );
    is_deeply( \@checked, [ 12000, 12001 ],
        'issue 547: allocator checks every candidate instead of blindly retrying' );
    my @reserved_checks;
    my $reserved_candidate = _issue547_allocate_non_ephemeral_port(
        { first => 32768, last => 60999 },
        sub { push @reserved_checks, $_[0]; return 0 },
        12000,
        [12000],
    );
    is( $reserved_candidate, 12001,
        'issue 547: allocator skips a port reserved by the other member of the pair' );
    is_deeply( \@reserved_checks, [12001],
        'issue 547: reserved candidates are not mistaken for bind-tested availability' );
    my @high_checks;
    my $high_candidate = _issue547_allocate_non_ephemeral_port(
        { first => 1024, last => 60999 },
        sub { push @high_checks, $_[0]; return $_[0] == 61000 },
        61000,
    );
    is( $high_candidate, 61001,
        'issue 547: allocator searches above a low-start ephemeral range' );
    is_deeply( \@high_checks, [ 61000, 61001 ],
        'issue 547: upper candidates receive the same occupancy checks' );
}
{
    my ( $diagnostic, $warning ) = ( undef, '' );
    {
        local $SIG{__WARN__} = sub { $warning .= $_[0] };
        $diagnostic = _issue547_node_failure_diagnostic( 'DOM', undef, 'launch failed' );
    }
    is( $warning, '',
        'issue 547: missing Node status diagnostics do not emit uninitialized warnings' );
    like( $diagnostic, qr/DOM Node child shell-style exit status \[unavailable\]/,
        'issue 547: missing Node status is named unavailable as a shell-style exit status' );
    like( $diagnostic, qr/output:\nlaunch failed/,
        'issue 547: Node failure diagnostics preserve the launch failure output' );
    like( _issue547_node_failure_diagnostic( 'backoff', 1, 'driver exited' ),
        qr/backoff Node child shell-style exit status \[1\]/,
        'issue 547: decoded Node status is labelled as a shell-style exit status' );
}
{
    my $days = 37;
    my $seconds = $days * 86400;
    my $generated_at = 1_801_654_338;
    ok( _issue547_certificate_lifetime_matches(
            $generated_at, $generated_at + $seconds, $days, 180 ),
        'issue 547: certificate lifetime uses its own not-before and not-after, independent of test delay' );
    ok( !_issue547_certificate_lifetime_matches(
            $generated_at, $generated_at + $seconds - 181, $days, 180 ),
        'issue 547: certificate lifetime rejects a pair outside the configured lifetime tolerance' );
}
{
    is(
        _issue547_child_start_failure_diagnostic(
            'Unable to start dashboard web service (child exited with status 2)',
            "older stderr\n",
            "older stderr\nAddress already in use\n",
        ),
        "death [Unable to start dashboard web service (child exited with status 2)], child stderr delta [Address already in use\n]",
        'issue 547: status-2 child diagnostics retain the exact failure and only this start stderr'
    );
}
{
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0,
        Proto => 'tcp', Listen => 1,
    ) or die "issue 547 probe listener could not bind: $!\n";
    my $port = $listener->sockport;
    ok( _issue547_port_is_listening($port),
        'issue 547: listener-state probe detects an active listener' );
    close $listener or die "issue 547 probe listener close failed: $!\n";
    ok( !_issue547_port_is_listening($port),
        'issue 547: listener-state probe reports a closed listener as available' );
}
{
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0,
        Proto => 'tcp', Listen => 1,
    ) or die "issue 547 TIME_WAIT listener could not bind: $!\n";
    my $port = $listener->sockport;
    my $client = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port,
        Proto => 'tcp', Timeout => 2,
    ) or die "issue 547 TIME_WAIT client could not connect: $!\n";
    my $accepted = $listener->accept
      or die "issue 547 TIME_WAIT listener could not accept: $!\n";
    close $accepted or die "issue 547 TIME_WAIT accepted socket close failed: $!\n";
    close $client or die "issue 547 TIME_WAIT client close failed: $!\n";
    close $listener or die "issue 547 TIME_WAIT listener close failed: $!\n";
    ok( !_issue547_port_is_listening($port),
        'issue 547: a released port in TCP TIME_WAIT is not reported as listening' );
}
{
    no warnings 'redefine';
    local *main::command_in_path_direct = sub { return; };
    my $died = !eval {
        _issue547_port_is_listening( 43210 );
        1;
    };
    like( $@,
        qr/\Aissue 547 listener state inspection requires (?:ss on Linux|netstat on macOS|Windows netstat)\n\z/,
        'issue 547: missing native state tool is reported with a clean newline' );
    ok( $died, 'issue 547: listener probe dies when native state cannot be inspected' );
}
{
    my $progress_file = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'issue547-progress.txt' );
    local $ENV{DD_ISSUE547_PROGRESS_FILE} = $progress_file;
    ok( _issue547_progress('issue 547: progress marker fixture'),
        'issue 547: progress marker records a stage when configured' );
    open my $fh, '<', $progress_file or die "issue 547 progress marker is unreadable: $!\n";
    my $line = <$fh>;
    close $fh or die "issue 547 progress marker close failed: $!\n";
    is( $line, "issue 547: progress marker fixture\n",
        'issue 547: progress marker writes the exact current stage' );
}
ok( !_issue547_should_skip_workflow_contract( 1, 0 ),
    'issue 547 workflow gate: a Git checkout cannot skip a missing workflow' );
ok( !_issue547_should_skip_workflow_contract( 0, 1 ),
    'issue 547 workflow gate: an available workflow is always checked' );
ok( _issue547_should_skip_workflow_contract( 0, 0 ),
    'issue 547 workflow gate: a distribution without Git metadata and workflow skips' );
my $repository_metadata = File::Spec->catfile( $Bin, '..', '.git' );
my $native_workflow_path = File::Spec->catfile(
    $Bin, '..', '.github', 'workflows', 'issue-547-native-wss.yml'
);
SKIP: {
    skip 'workflow contract is repository-only; distribution archives omit .github', 15
      if _issue547_should_skip_workflow_contract(
        -e $repository_metadata, -e $native_workflow_path );
    my $native_workflow_fh;
    my $native_workflow_open = open $native_workflow_fh, '<', $native_workflow_path;
    ok( $native_workflow_open,
        'issue 547 workflow contract: the dedicated workflow file is readable' )
      or diag "workflow path: $native_workflow_path; open error: $!";
    my $native_workflow = $native_workflow_open
      ? do { local $/; <$native_workflow_fh> }
      : '';
    if ($native_workflow_open) {
        close $native_workflow_fh
          or diag "workflow close error for $native_workflow_path: $!";
    }
    like( $native_workflow, qr/^name: Issue 547 native WSS proof\s*$/m,
        'issue 547 workflow contract: a dedicated native WSS proof is defined' );
    for my $runner (qw(ubuntu-24.04 ubuntu-24.04-arm macos-26 windows-2025)) {
        like( $native_workflow, qr/\Q$runner\E/,
            "issue 547 workflow contract: native proof includes $runner" );
    }
    my ($windows_skip_step) = $native_workflow =~
      /^      - name: Skip Issue 547 runtime tests on Windows\r?\n(.*?)(?=^      - name:|\z)/ms;
    my ($unix_proof_step) = $native_workflow =~
      /^      - name: Run Issue 547 WSS bridge proof on Unix\r?\n(.*?)(?=^      - name:|\z)/ms;
    ok( defined $windows_skip_step,
        'issue 547 workflow contract: Windows runtime tests have an explicit skip step' );
    ok( defined $unix_proof_step,
        'issue 547 workflow contract: the Unix proof step exists' );
    like( $windows_skip_step // '',
        qr/if:\s+runner\.os\s+==\s+'Windows'.*?::notice::Windows runtime tests are skipped per user direction/s,
        'issue 547 workflow contract: Windows skip explains that runtime tests are out of scope' );
    unlike( $windows_skip_step // '', qr/\bprove\b/,
        'issue 547 workflow contract: the Windows skip step does not launch tests' );
    like( $unix_proof_step // '',
        qr/^\s+run:\s+prove\s+-j\s+10\s+-blv\s+t\/1174-issue547-wss-bridge\.t\s+t\/1179-issue547-steward-owner-watch\.t\s*$/m,
        'issue 547 workflow contract: Unix runs both focused ticket proofs with -j 10' );
    my ($windows_build_step) = $native_workflow =~
      /^      - name: Build XS and native targets on Windows\r?\n(.*?)(?=^      - name:|\z)/ms;
    like( $windows_build_step // '', qr/gmake\s+-j\s+10/,
        'issue 547 workflow contract: Windows keeps the XS and native build check' );
    like( $native_workflow,
        qr/Set up Node for the bridge page proof\r?\n\s+if:\s+runner\.os\s+!=\s+'Windows'/,
        'issue 547 workflow contract: Node-backed runtime setup is Unix-only' );
    unlike( $native_workflow, qr/Stage a matched Socket XS pair on Windows/,
        'issue 547 workflow contract: Windows does not stage test-only Socket dependencies' );
    my @owner_watch_inputs = qw(
      t/1179-issue547-steward-owner-watch.t
      t/lib/Local/TempSteward.pm
      lib/Developer/Dashboard/Collector.pm
      lib/Developer/Dashboard/CollectorRunner.pm
      lib/Developer/Dashboard/FileRegistry.pm
      lib/Developer/Dashboard/GoRoutine.pm
      lib/Developer/Dashboard/PathRegistry.pm
      lib/Developer/Dashboard/PerlEnv.pm
      lib/Developer/Dashboard/Platform.pm
      lib/Developer/Dashboard/ProcessSupervision.pm
    );
    my @missing_owner_watch_inputs = grep {
        $native_workflow !~ /^\s+- '\Q$_\E'\s*$/m
    } @owner_watch_inputs;
    is_deeply( \@missing_owner_watch_inputs, [],
        'issue 547 workflow contract: path filter covers the owner-watch test, fixture and Perl runtime inputs' );
}
# The required-node guard stands here, at the top, before the
# certificate premise, any server and the collector loop: the
# teardown in this file is inline at the end by design, with no
# END block, so a bail deep in the node section leaked the
# detached collector loop and the servers on a required leg
# without node, and burned the whole TLS half first. The six
# jsdom cells still skip on a required node leg when the jsdom
# staging is absent - named in the t/1218 register, never judged.
my $required_node = command_in_path_direct('node');
BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !$required_node;
if ( $ENV{DD_REQUIRE_NODE} ) {
    my $required_jsdom_modules = $ENV{DD_JSDOM_NODE_MODULES};
    my $required_jsdom = defined $required_jsdom_modules
      && length $required_jsdom_modules
      && -f File::Spec->catfile( $required_jsdom_modules, 'jsdom', 'package.json' );
    ok( $required_jsdom,
        'issue 547 native workflow: required jsdom package is staged for the real page cells' )
      or diag 'DD_REQUIRE_NODE is set but DD_JSDOM_NODE_MODULES does not contain jsdom';
}
# IO::Socket::SSL is a product dependency (the SSL frontend
# loads it), so its absence is a failure on every leg, never
# a skip that reads as a pass.
my $ssl_loaded = eval { require IO::Socket::SSL; 1 };
if ( !$ssl_loaded ) {
    ok( 0, 'prerequisite: IO::Socket::SSL, a product dependency, loads' )
      or diag $@;
    done_testing();
    exit 0;
}
ok( 1, 'prerequisite: IO::Socket::SSL, a product dependency, loads' );
my $socket_ready = eval {
    require Socket;
    die "Socket $Socket::VERSION is below the required 2.041 API floor\n"
      if !defined $Socket::VERSION || $Socket::VERSION < 2.041;
    my $packed = Socket::inet_pton( Socket::AF_INET(), '127.0.0.1' );
    die "Socket inet_pton did not encode the IPv4 fixture\n" if !defined $packed;
    1;
};
ok( $socket_ready,
    'prerequisite: Socket 2.041 or newer loads its matching native bootstrap and inet_pton' )
  or diag $@;
my $websocket_source_path = File::Spec->catfile(
    $Bin, '..', 'lib', 'Developer', 'Dashboard', 'WebSocket.pm'
);
open my $websocket_source_fh, '<', $websocket_source_path
  or BAIL_OUT("Unable to read the WebSocket source for the warning-policy pin: $!");
my $websocket_source = do { local $/; <$websocket_source_fh> };
close $websocket_source_fh
  or BAIL_OUT("Unable to close the WebSocket source after the warning-policy pin: $!");
ok( $websocket_source !~ /no\s+warnings\b[^;\n]*\bonce\b/,
    'issue 547: product WebSocket handling does not suppress the once warning' );
require Developer::Dashboard::WebSocket;
require Developer::Dashboard::Web::Server;
require Developer::Dashboard::RuntimeManager;

# macOS has no procfs. RuntimeManager must use the runner's cross-platform
# census rather than declaring that no process family could be listed.
SKIP: {
    skip 'the shared no-procfs process census is a POSIX-only fallback', 2
      if is_windows();
    my $rows = [
        { pid => 4101, ppid => 1, pgid => 4101, state => 'S', started => 1700000000 },
        { pid => 4102, ppid => 4101, pgid => 4101, state => 'S', started => 1700000001 },
    ];
    my $runner = bless { calls => 0, rows => $rows }, 'Local::Issue547::ProcessCensusRunner';
    my $runtime = bless { runner => $runner }, 'Developer::Dashboard::RuntimeManager';
    my $identity_rows;
    {
        no warnings qw(redefine prototype);
        local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return undef };
        $identity_rows = $runtime->_identity_rows;
    }
    is_deeply( $identity_rows, $rows,
        'issue 547 macOS review pin: identity lookup falls back to the shared process census' );
    is( $runner->{calls}, 1,
        'issue 547 macOS review pin: identity lookup asks the configured runner once' );
}

# IO::Socket::SSL reports WANT_READ and WANT_WRITE as dualvars. The numeric
# error code is the comparison contract; the displayed error string differs.
{
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0,
        Listen => 1, Proto => 'tcp', ReuseAddr => 1,
    ) or BAIL_OUT("Unable to create the TLS WANT fixture listener: $!");
    my $peer = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $listener->sockport,
        Proto => 'tcp', Timeout => 5,
    ) or BAIL_OUT("Unable to connect the TLS WANT fixture peer: $!");
    my $sock = $listener->accept
      or BAIL_OUT("Unable to accept the TLS WANT fixture peer: $!");
    bless $sock, 'Local::Issue547::WantSocket';
    my $fd = fileno $sock;
    my $state = { clients => { $fd => { fd => $fd, sock => $sock, phase => 'tls' } } };
    for my $want (
        [ IO::Socket::SSL::SSL_WANT_READ(),  'read' ],
        [ IO::Socket::SSL::SSL_WANT_WRITE(), 'write' ],
      )
    {
        local $IO::Socket::SSL::SSL_ERROR = dualvar( $want->[0], 'SSL wants more I/O' );
        Developer::Dashboard::WebSocket::_advance_tls_clients( { ssl => 1 }, $state );
        ok( exists $state->{clients}{$fd},
            "issue 547 review pin: dualvar WANT_$want->[1] keeps the TLS client for another slice" );
    }
    close $sock;
    close $peer;
    close $listener;
}

# A full open-client table must refuse the next upgrade before HTTP 101, so
# browsers keep the failed connection visible and advance their backoff.
{
    my %clients = map {
        $_ => { fd => $_, phase => 'open' }
    } 1 .. Developer::Dashboard::WebSocket::MAX_CLIENTS();
    my $fd = Developer::Dashboard::WebSocket::MAX_CLIENTS() + 1;
    my $client = {
        fd => $fd,
        phase => 'handshake',
        in => "GET / HTTP/1.1\r\nUpgrade: websocket\r\n"
          . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n",
    };
    $clients{$fd} = $client;
    my $state = { clients => \%clients, handshake_refusals => 0 };
    my @responses;
    my @warned;
    my $drop_calls = 0;
    {
        no warnings qw(redefine prototype);
        local $SIG{__WARN__} = sub { push @warned, $_[0] };
        local *Developer::Dashboard::WebSocket::_flush_client = sub {
            push @responses, $_[1]{out};
            return;
        };
        local *Developer::Dashboard::WebSocket::_drop_client = sub {
            $drop_calls++;
            delete $_[1]{clients}{ $_[2]{fd} };
            return;
        };
        Developer::Dashboard::WebSocket::_answer_handshake( {}, $state, $client );
    }
    ok( !grep { /\AHTTP\/1\.1 101/ } @responses,
        'issue 547 review pin: the full open-client cap refuses before HTTP 101' );
    like( $responses[0] // '', qr/\AHTTP\/1\.1 503/,
        'issue 547 review pin: the full open-client cap returns a capacity refusal' );
    is( $drop_calls, 1,
        'issue 547 review pin: the capacity refusal uses common client teardown' );
    is( $state->{handshake_refusals}, 1,
        'issue 547 review pin: the capacity refusal increments refusal accounting' );
    like( join( '', @warned ), qr/open-client cap of 64.*count 1/s,
        'issue 547 review pin: the capacity refusal is counted in its visible log' );
}

# A TLS record can be reported pending just as the non-blocking descriptor
# stops being readable. EAGAIN must preserve the client so the next loop pass
# can retry the still-pending record bytes.
{
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0,
        Listen => 1, Proto => 'tcp', ReuseAddr => 1,
    ) or BAIL_OUT("Unable to create the pending-byte fixture listener: $!");
    my $peer = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $listener->sockport,
        Proto => 'tcp', Timeout => 5,
    ) or BAIL_OUT("Unable to connect the pending-byte fixture peer: $!");
    my $sock = $listener->accept
      or BAIL_OUT("Unable to accept the pending-byte fixture peer: $!");
    $sock->blocking(0);
    bless $sock, 'Local::Issue547::PendingSocket';
    my $fd = fileno $sock;
    my $client = { fd => $fd, sock => $sock, phase => 'handshake', in => '' };
    my $state = { clients => { $fd => $client } };
    Developer::Dashboard::WebSocket::_read_tls_pending(
        { ssl => 1 }, $state, undef, undef, undef
    );
    my $first_errno = 0 + $!;
    ok( $first_errno == EAGAIN || $first_errno == EWOULDBLOCK,
        'issue 547 review pin: the pending TLS read can hit transient EAGAIN' );
    ok( exists $state->{clients}{$fd},
        'issue 547 review pin: transient EAGAIN leaves the pending client registered' );
    my $request = "GET / HTTP/1.1\r\n";
    my $written = syswrite( $peer, $request );
    is( $written, length $request,
        'issue 547 review pin: the peer supplies bytes before the retry pass' );
    ok( IO::Select->new($sock)->can_read(5),
        'issue 547 review pin: the pending descriptor becomes readable before retry' );
    Developer::Dashboard::WebSocket::_read_tls_pending(
        { ssl => 1 }, $state, undef, undef, undef
    );
    is( $client->{in}, $request,
        'issue 547 review pin: a later pending pass consumes bytes after EAGAIN' );
    close $sock;
    close $peer;
    close $listener;
}

# d2 init is a child process too. Keep its startup environment on the same
# normalised search path used by the SSL fixture children below.
local $ENV{PERL5LIB} = _fixture_child_perl5lib();
my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

{
    Local::WebSocketProbe::set_web_config( $config,
        { host => '127.0.0.2', ssl_validity_days => 37,
          ssl_subject_alt_names => ['alias.example'] } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths => $paths, ssl => 1,
    );
    my $sentinel = Developer::Dashboard::WebSocket::CERTIFICATE_DEATH();
    my @start_args;
    {
        no warnings qw(redefine prototype once);
        local $ENV{DEVELOPER_DASHBOARD_WEB_HOST} = '127.0.0.3';
        local *Developer::Dashboard::WebSocket::_ssl_pair_or_die = sub {
            @start_args = @_;
            die "issue547 start argument capture\n";
        };
        my $started = eval { $server->start; 1 };
        ok( !$started, 'issue 547: the SSL start reaches certificate preparation before binding' );
    }
    is( $start_args[1], '127.0.0.2',
        'issue 547: certificate preparation keeps the companion bind host' );
    is_deeply( $start_args[2], ['alias.example', '127.0.0.3'],
        'issue 547: shared certificate preparation keeps configured aliases and the requested web host' );
    is( $start_args[3], 37,
        'issue 547: certificate preparation receives configured certificate lifetime' );

    my %prepared_args;
    {
        no warnings qw(redefine prototype once);
        local *Developer::Dashboard::Web::Server::generate_self_signed_cert = sub {
            %prepared_args = @_;
            return '/tmp/issue547-prepared.crt';
        };
        local *Developer::Dashboard::Web::Server::get_ssl_cert_paths = sub {
            return ( '/tmp/issue547-prepared.crt', '/tmp/issue547-prepared.key' );
        };
        local *Developer::Dashboard::WebSocket::_prove_ssl_pair = sub {
            return ( undef, 'issue547-digest' );
        };
        $server->_ssl_pair_or_die( '203.0.113.9', [ 'alias.example' ], 37 );
    }
    is_deeply( \%prepared_args,
        {
            host          => '203.0.113.9',
            hosts         => ['alias.example'],
            validity_days => 37,
        },
        'issue 547: direct WebSocket certificate preparation forwards host, SANs and lifetime' );

    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::RuntimeManager;
    my $runtime = Developer::Dashboard::RuntimeManager->new(
        config => $config,
        files  => Developer::Dashboard::FileRegistry->new( paths => $paths ),
        paths  => $paths,
        runner => bless( {}, 'Local::Issue547::Runner' ),
        app_builder => sub { die "issue547 runtime manager test has no app\n" },
    );
    my ( %runtime_cert_args, %runtime_start_args );
    {
        no warnings qw(redefine prototype once);
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
        local *Developer::Dashboard::RuntimeManager::_start_web_background = sub {
            my ( $self, %args ) = @_;
            %runtime_start_args = %args;
            return 4321;
        };
        local *Developer::Dashboard::RuntimeManager::_start_web_windows_background = sub {
            my ( $self, %args ) = @_;
            %runtime_start_args = %args;
            return 4321;
        };
        local *Developer::Dashboard::Web::Server::get_ssl_cert_paths = sub {
            return ( '/tmp/issue547-web.crt', '/tmp/issue547-web.key' );
        };
        local *Developer::Dashboard::Web::Server::generate_self_signed_cert = sub {
            %runtime_cert_args = @_;
            return '/tmp/issue547-web.crt';
        };
        local *Developer::Dashboard::WebSocket::_prove_ssl_pair = sub {
            return ( undef, 'issue547-runtime-digest' );
        };
        my $pid = $runtime->start_web( host => '127.0.0.3', ssl => 1 );
        is( $pid, 4321,
            'issue 547: the background runtime accepts the requested web host' );
    }
    is( $runtime_cert_args{host}, '127.0.0.3',
        'issue 547: background certificate preparation includes the requested web host' );
    is_deeply( $runtime_cert_args{hosts}, ['alias.example', '127.0.0.2'],
        'issue 547: background certificate preparation also keeps the companion host' );
    is( $runtime_start_args{host}, '127.0.0.3',
        'issue 547: background web staging receives the same requested host' );

    # A conflicting standing service is refused before SSL
    # preparation can replace the certificate it is serving.
    my ( $refusal_generation, $refusal_error ) = ( 0, '' );
    {
        no warnings qw(redefine prototype once);
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
        local *Developer::Dashboard::RuntimeManager::_refuse_start_over_standing_record = sub {
            die "standing dashboard service must be preserved\n";
        };
        local *Developer::Dashboard::Web::Server::get_ssl_cert_paths = sub {
            return ( '/tmp/issue547-standing.crt', '/tmp/issue547-standing.key' );
        };
        local *Developer::Dashboard::Web::Server::generate_self_signed_cert = sub {
            $refusal_generation++;
            return '/tmp/issue547-standing.crt';
        };
        local *Developer::Dashboard::WebSocket::_prove_ssl_pair = sub {
            return ( undef, 'issue547-standing-digest' );
        };
        local *Developer::Dashboard::RuntimeManager::_start_web_background = sub {
            my ( $self, %args ) = @_;
            $self->_refuse_start_over_standing_record( port => $args{port} );
            return 4322;
        };
        eval { $runtime->start_web( host => '127.0.0.9', ssl => 1 ); 1 };
        $refusal_error = $@ // '';
    }
    like( $refusal_error, qr/standing dashboard service must be preserved/,
        'issue 547: a conflicting background start is refused' );
    is( $refusal_generation, 0,
        'issue 547: refusal happens before certificate preparation can replace the standing pair' );

    # A fatal SSL companion must withdraw the foreground
    # running record before the error leaves start_web.
    my $foreground_companion_error = '';
    {
        no warnings qw(redefine prototype once);
        local $runtime->{app_builder} = sub { return bless {}, 'Local::Issue547::ForegroundProbe' };
        local *Developer::Dashboard::RuntimeManager::_refuse_start_over_standing_record = sub { 1 };
        my $real_web_state = \&Developer::Dashboard::RuntimeManager::web_state;
        my $web_state_reads = 0;
        local *Developer::Dashboard::RuntimeManager::web_state = sub {
            my ($self) = @_;
            $web_state_reads++;
            return undef if $web_state_reads == 2;
            return $real_web_state->($self);
        };
        local *Developer::Dashboard::RuntimeManager::_start_websocket_companion = sub {
            die "required wss companion failed\n";
        };
        my $ran = eval {
            local $ENV{DEVELOPER_DASHBOARD_WEB_SSL} = 1;
            $runtime->start_web( foreground => 1, ssl => 1 );
            1;
        };
        $foreground_companion_error = $@ // '' if !$ran;
    }
    like( $foreground_companion_error, qr/required wss companion failed/,
        'issue 547: a fatal foreground companion failure remains visible' );
    ok( !defined $runtime->web_state,
        'issue 547: a fatal foreground companion failure clears its web state record' );
    ok( !defined $runtime->{files}->read('web_pid'),
        'issue 547: a fatal foreground companion failure clears the web pid file' );

    my $existing_companion = bless { start_calls => 0 },
      'Local::Issue547::CompanionProbe';
    $runtime->{websocket_server} = $existing_companion;
    {
        local $ENV{DEVELOPER_DASHBOARD_WEB_SSL} = 1;
        ok( $runtime->_start_websocket_companion,
            'issue 547: a retained companion can be asked to restart after retirement' );
    }
    is( $existing_companion->{start_calls}, 1,
        'issue 547: the runtime wrapper checks the retained companion instead of returning early' );

    my $retained_failure = bless {
        start_calls => 0,
        start_error => "retained websocket setup failed\n",
    }, 'Local::Issue547::CompanionProbe';
    $runtime->{websocket_server} = $retained_failure;
    my ( $plain_retained_return, $plain_retained_died, $plain_retained_warning ) =
      ( undef, 0, '' );
    {
        local $ENV{DEVELOPER_DASHBOARD_WEB_SSL} = 0;
        local $SIG{__WARN__} = sub { $plain_retained_warning .= join '', @_ };
        my $ran = eval {
            $plain_retained_return = $runtime->_start_websocket_companion;
            1;
        };
        $plain_retained_died = !$ran;
    }
    ok( !$plain_retained_died && !$plain_retained_return,
        'issue 547: a retained plain companion failure stays non-fatal' );
    like( $plain_retained_warning, qr/Dashboard websocket companion did not start: retained websocket setup failed/,
        'issue 547: a retained plain companion failure remains visible as a warning' );
    my $retained_ssl_error = '';
    {
        local $ENV{DEVELOPER_DASHBOARD_WEB_SSL} = 1;
        my $started = eval { $runtime->_start_websocket_companion; 1 };
        $retained_ssl_error = $@ // '';
        ok( !$started,
            'issue 547: a retained SSL companion failure fails the web start' );
    }
    like( $retained_ssl_error, qr/Dashboard websocket companion did not start: retained websocket setup failed/,
        'issue 547: a retained SSL companion failure is reported to its owner' );

    my $failed_runtime = Developer::Dashboard::RuntimeManager->new(
        config => $config,
        files  => Developer::Dashboard::FileRegistry->new( paths => $paths ),
        paths  => $paths,
        runner => bless( {}, 'Local::Issue547::Runner' ),
        app_builder => sub { die "issue547 runtime manager test has no app\n" },
    );
    require Developer::Dashboard::Web::StarmanServer;
    my $companion_error;
    {
        no warnings qw(redefine prototype once);
        local $ENV{DEVELOPER_DASHBOARD_WEB_SSL} = 1;
        local *Developer::Dashboard::WebSocket::new = sub {
            return bless {}, 'Local::Issue547::FailedCompanionProbe';
        };
        local *Developer::Dashboard::Web::StarmanServer::set_close_hook = sub { 1 };
        my $started = eval { $failed_runtime->_start_websocket_companion; 1 };
        $companion_error = $@ // '';
        ok( !$started,
            'issue 547: an SSL companion setup timeout fails the web start' );
    }
    like( $companion_error, qr/Dashboard websocket companion did not start/i,
        'issue 547: the failed SSL companion outcome is reported to its owner' );

    my $generation_failure = sub {
        my ($message) = @_;
        no warnings qw(redefine prototype once);
        local *Developer::Dashboard::Web::Server::generate_self_signed_cert = sub {
            die $message;
        };
        my $started = eval {
            $server->_ssl_pair_or_die( '127.0.0.1', [] );
            1;
        };
        return ( $started, $@ // '' );
    };

    my ( $io_started, $io_error ) = $generation_failure->(
        "Unable to write SSL certificate: permission denied\n"
    );
    ok( !$io_started,
        'issue 547: a dashboard certificate generation I/O failure still fails the TLS start' );
    unlike( $io_error, qr/\Q$sentinel\E/,
        'issue 547: and a generation I/O failure is not labelled a certificate validity death' );
    like( $io_error, qr/permission denied/,
        'issue 547: the original certificate generation I/O error is preserved' );

    my ( $expired_started, $expired_error ) = $generation_failure->(
        "Dashboard SSL certificate /tmp/issue547-expired.crt has expired; refusing to regenerate an existing pair in silence\n"
    );
    ok( !$expired_started,
        'issue 547: an expired dashboard certificate still fails the TLS start' );
    like( $expired_error, qr/^\Q$sentinel\E/,
        'issue 547: and an expired dashboard certificate remains a certificate validity death' );
    like( $expired_error, qr/has expired/,
        'issue 547: and the certificate validity reason remains visible' );
}
{
    package Local::Issue547::CompanionProbe;
    sub start {
        my ($self) = @_;
        $self->{start_calls}++;
        die $self->{start_error} if $self->{start_error};
        return 1;
    }
}
{
    package Local::Issue547::FailedCompanionProbe;
    sub start { die "websocket serving setup did not complete within 5 seconds\n" }
}
package main;
Local::WebSocketProbe::set_web_config( $config, { host => '127.0.0.1' } );

# The dashboard certificate, generated by the product's own
# road in this home, is the premise the TLS cells stand on.
# That road runs the openssl executable (req to generate,
# verify in the profile check), so the executable is a
# prerequisite of this file on every leg, whatever the
# Utils-staged pairs below need - and a leg without it has
# no HTTPS product either, so its absence reds here, never
# skips. A failed premise stops the file here, before the
# collector or any server starts (CodeRabbit, PR 557):
# carrying on left the missing pair to abort the file at a
# later lookup, with the collector loop running and its
# teardown never reached.
my $cert_made = eval {
    Developer::Dashboard::Web::Server::generate_self_signed_cert();
    1;
};
my $cert_error = $@;
ok( $cert_made, 'premise: the dashboard certificate stands in the fixture home' )
  or diag $cert_error;
if ( !$cert_made ) {
    done_testing();
    exit 0;
}

my @servers;

# _issue547_pick_free_port($allocate_port, $options)
# Picks a valid port that is neither reserved by this fixture nor occupied.
# Input: allocator code reference and optional reserved ports and occupancy callback.
# Output: an available positive TCP port, or dies after 16 rejected candidates.
sub _issue547_pick_free_port {
    my ( $allocate_port, $options ) = @_;
    $options = {} if !defined $options;
    die 'issue 547 port selection requires an allocator callback'
      if ref $allocate_port ne 'CODE';
    die 'issue 547 port selection options must be a hash reference'
      if ref $options ne 'HASH';
    my @reserved = @{ $options->{reserved} || [] };
    my $is_occupied = $options->{is_occupied};
    die 'issue 547 port occupancy check must be a callback'
      if defined $is_occupied && ref $is_occupied ne 'CODE';
    my %reserved = map { $_ => 1 } @reserved;
    for ( 1 .. 16 ) {
        my $port = $allocate_port->( { reserved => \@reserved } );
        next
          if !defined $port || $port !~ /\A\d+\z/ || $port < 1 || $port > 65535;
        next if $reserved{$port};
        next if $is_occupied && $is_occupied->($port);
        return $port;
    }
    die "issue 547 could not allocate a valid local port after 16 attempts\n";
}

# _issue547_pick_free_port_pair($allocate_port, $is_occupied)
# Selects distinct, unoccupied web and WebSocket ports, retrying if a port
# becomes occupied between selection and the final preflight check.
# Input: allocator and callback that returns true for an occupied TCP port.
# Output: two distinct available TCP ports, or dies after bounded retries.
sub _issue547_pick_free_port_pair {
    my ( $allocate_port, $is_occupied ) = @_;
    die 'issue 547 port pair requires an occupancy callback'
      if ref $is_occupied ne 'CODE';
    for ( 1 .. 16 ) {
        my $web_port = _issue547_pick_free_port(
            $allocate_port, { is_occupied => $is_occupied } );
        my $ws_port = _issue547_pick_free_port(
            $allocate_port,
            { reserved => [$web_port], is_occupied => $is_occupied },
        );
        return ( $web_port, $ws_port )
          if !$is_occupied->($web_port) && !$is_occupied->($ws_port);
    }
    die "issue 547 could not allocate two unoccupied local ports after 16 attempts\n";
}

# _issue547_ephemeral_port_range_from_output($platform, $output)
# Parses the operating system's configured outbound ephemeral TCP port range.
# Input: platform name and native range output. Output: first and last ports,
# or dies when the output is unsupported or invalid.
sub _issue547_ephemeral_port_range_from_output {
    my ( $platform, $output ) = @_;
    die 'issue 547 ephemeral range platform is required'
      if !defined $platform || $platform eq '';
    die 'issue 547 ephemeral range output is required'
      if !defined $output || $output eq '';
    my ( $first, $last );
    if ( $platform eq 'linux' ) {
        ( $first, $last ) = $output =~ /\A\s*(\d+)\s+(\d+)\s*\z/;
    }
    elsif ( $platform eq 'darwin' ) {
        my @values = $output =~ /^\s*(\d+)\s*$/mg;
        ( $first, $last ) = @values if @values == 2;
    }
    elsif ( $platform eq 'MSWin32' ) {
        my @values = $output =~ /:\s*(\d+)\s*$/mg;
        my ( $start, $count );
        ( $start, $count ) = @values if @values == 2;
        ( $first, $last ) = ( $start, $start + $count - 1 )
          if defined $start && defined $count && $count > 0;
    }
    else {
        die "issue 547 does not support ephemeral range platform [$platform]\n";
    }
    die "issue 547 could not parse ephemeral TCP port range for [$platform]\n"
      if !defined $first || !defined $last
      || $first < 1024 || $first > 65535 || $last < $first || $last > 65535;
    return { first => $first + 0, last => $last + 0 };
}

# _issue547_local_ephemeral_port_range()
# Reads the configured ephemeral TCP port range on this host. Input: none.
# Output: first and last ports, or dies with the native query failure.
sub _issue547_local_ephemeral_port_range {
    my ($output, $status);
    if ( $^O eq 'linux' ) {
        open my $fh, '<', '/proc/sys/net/ipv4/ip_local_port_range'
          or die "issue 547 cannot read Linux ephemeral port range: $!\n";
        $output = do { local $/; <$fh> };
        close $fh or die "issue 547 cannot close Linux ephemeral port range: $!\n";
    }
    elsif ( $^O eq 'darwin' ) {
        ( $output, my $stderr, $status ) = capture {
            system 'sysctl', '-n', 'net.inet.ip.portrange.first', 'net.inet.ip.portrange.last';
        };
        die "issue 547 macOS ephemeral port range query failed (status $status): $stderr\n"
          if $status != 0;
    }
    elsif ( $^O eq 'MSWin32' ) {
        ( $output, my $stderr, $status ) = capture {
            system 'netsh', 'int', 'ipv4', 'show', 'dynamicport', 'tcp';
        };
        die "issue 547 Windows ephemeral port range query failed (status $status): $stderr\n"
          if $status != 0;
    }
    else {
        die "issue 547 cannot query ephemeral port range on [$^O]\n";
    }
    return _issue547_ephemeral_port_range_from_output( $^O, $output );
}

# _issue547_allocate_non_ephemeral_port($range, $is_occupied, $start)
# Finds a bind-checked non-privileged port outside the host's ephemeral range.
# Input: parsed range, occupancy callback, and optional first candidate.
# Output: available candidate, or dies when the non-ephemeral range is full.
sub _issue547_allocate_non_ephemeral_port {
    my ( $range, $is_occupied, $start, $reserved ) = @_;
    die 'issue 547 non-ephemeral allocator requires a range hash'
      if ref $range ne 'HASH'
      || !defined $range->{first} || !defined $range->{last}
      || $range->{first} < 1024 || $range->{first} > 65535
      || $range->{last} < $range->{first} || $range->{last} > 65535;
    die 'issue 547 non-ephemeral allocator requires an occupancy callback'
      if ref $is_occupied ne 'CODE';
    $reserved = [] if !defined $reserved;
    die 'issue 547 non-ephemeral allocator reserved ports must be an array reference'
      if ref $reserved ne 'ARRAY';
    my %reserved = map { $_ => 1 } @{$reserved};
    my @intervals = (
        [ 1024, $range->{first} - 1 ],
        [ $range->{last} + 1, 65535 ],
    );
    @intervals = grep { $_->[0] <= $_->[1] } @intervals;
    my $count = 0;
    $count += $_->[1] - $_->[0] + 1 for @intervals;
    die "issue 547 host ephemeral range leaves no non-privileged test ports\n"
      if !$count;
    my $start_offset;
    if ( !defined $start ) {
        $start_offset = $$ % $count;
    }
    else {
        die 'issue 547 non-ephemeral allocator start candidate is invalid'
          if $start !~ /\A\d+\z/;
        my $prior_size = 0;
        for my $interval (@intervals) {
            if ( $start >= $interval->[0] && $start <= $interval->[1] ) {
                $start_offset = $prior_size + $start - $interval->[0];
                last;
            }
            $prior_size += $interval->[1] - $interval->[0] + 1;
        }
        die 'issue 547 non-ephemeral allocator start candidate is invalid'
          if !defined $start_offset;
    }
    for my $offset ( 0 .. $count - 1 ) {
        my $index = ( $start_offset + $offset ) % $count;
        my $candidate;
        for my $interval (@intervals) {
            my $size = $interval->[1] - $interval->[0] + 1;
            if ( $index < $size ) {
                $candidate = $interval->[0] + $index;
                last;
            }
            $index -= $size;
        }
        next if $reserved{$candidate};
        return $candidate if !$is_occupied->($candidate);
    }
    die "issue 547 no bindable non-ephemeral TCP port is available outside $range->{first}-$range->{last}\n";
}

# _issue547_certificate_lifetime_matches($not_before, $not_after, $days, $tolerance)
# Compares the generated certificate's own validity interval with its configured
# lifetime, independent of the time spent starting or inspecting the service.
# Input: Unix validity timestamps, positive lifetime days, and seconds of
# permitted certificate timestamp rounding. Output: true when the interval
# matches the configured duration within tolerance, otherwise false.
sub _issue547_certificate_lifetime_matches {
    my ( $not_before, $not_after, $days, $tolerance ) = @_;
    return 0
      if !defined $not_before || !defined $not_after
      || $not_before !~ /\A\d+\z/ || $not_after !~ /\A\d+\z/
      || !defined $days || $days !~ /\A\d+\z/ || $days < 1
      || !defined $tolerance || $tolerance !~ /\A\d+\z/;
    return abs( ( $not_after - $not_before ) - ( $days * 86400 ) ) <= $tolerance ? 1 : 0;
}

# _issue547_node_failure_diagnostic($operation, $status, $output)
# Formats a failed Node child result without assuming that a status exists.
# Input: operation label, decoded shell-style exit status, and captured output.
# Output: explicit diagnostic text with unavailable status and output preserved.
sub _issue547_node_failure_diagnostic {
    my ( $operation, $status, $output ) = @_;
    $operation = 'Node' if !defined $operation || $operation eq '';
    my $status_text = defined $status ? $status : 'unavailable';
    $output = '' if !defined $output;
    return "issue 547 $operation Node child shell-style exit status [$status_text], output:\n$output";
}

# _issue547_child_start_failure_diagnostic($death, $before, $after)
# Reports the caller death and only stderr written by that child start.
# Input: start failure text and stderr snapshots before and after the start.
# Output: a readable failure diagnostic with the append or replacement delta.
sub _issue547_child_start_failure_diagnostic {
    my ( $death, $before, $after ) = @_;
    $death  = '' if !defined $death;
    $before = '' if !defined $before;
    $after  = '' if !defined $after;
    my $delta = index( $after, $before ) == 0
      ? substr( $after, length $before )
      : $after;
    return "death [$death], child stderr delta [$delta]";
}

# _issue547_port_is_listening($port)
# Inspects native TCP state without opening client connections or counting
# TIME_WAIT sockets as listeners. Input: positive TCP port integer. Output:
# true for LISTEN state, false otherwise, or dies when native inspection fails.
sub _issue547_port_is_listening {
    my ($port) = @_;
    die 'issue 547 listener probe requires a valid TCP port'
      if !defined $port || $port !~ /\A\d+\z/ || $port < 1 || $port > 65535;
    my ( $command, @arguments );
    if ( $^O eq 'linux' ) {
        $command = command_in_path_direct('ss');
        die "issue 547 listener state inspection requires ss on Linux\n"
          if !$command;
        @arguments = ( '-H', '-ltn', 'sport = :' . $port );
    }
    elsif ( $^O eq 'darwin' ) {
        $command = command_in_path_direct('netstat');
        die "issue 547 listener state inspection requires netstat on macOS\n"
          if !$command;
        @arguments = ( '-an', '-p', 'tcp' );
    }
    elsif ( $^O eq 'MSWin32' ) {
        $command = command_in_path_direct('netstat');
        die "issue 547 listener state inspection requires Windows netstat\n"
          if !$command;
        @arguments = ( '-ano', '-p', 'tcp' );
    }
    else {
        die "issue 547 listener state inspection is unsupported on $^O\n";
    }
    my ( $stdout, $stderr, $exit ) = capture {
        system( $command, @arguments );
    };
    die "issue 547 listener state inspection failed (exit [$exit]): $stderr\n"
      if !defined $exit || $exit != 0;
    return $stdout =~ /\S/ ? 1 : 0 if $^O eq 'linux';
    for my $line ( split /\n/, $stdout ) {
        my @fields = split ' ', $line;
        if ( $^O eq 'darwin' ) {
            return 1
              if @fields >= 6
              && $fields[3] =~ /(?:\.|:)\Q$port\E\z/
              && uc( $fields[5] ) eq 'LISTEN';
        }
        else {
            return 1
              if @fields >= 4
              && uc( $fields[0] ) eq 'TCP'
              && $fields[1] =~ /(?:\.|:)\Q$port\E\z/
              && uc( $fields[3] ) eq 'LISTENING';
        }
    }
    return 0;
}

# _issue547_socket_ownership_diagnostic($port, $managed_pid)
# Captures Linux TCP socket and process ownership after a failed bind or
# listener predicate. Input: TCP port and managed background pid. Output: a
# diagnostic containing ss and ps results, or an explicit unavailable/error
# description when the native inspection tools cannot run.
sub _issue547_socket_ownership_diagnostic {
    my ( $port, $managed_pid ) = @_;
    return "listener ownership inspection is Linux-only (platform $^O)"
      if $^O ne 'linux';
    my $ss = command_in_path_direct('ss');
    my $ps = command_in_path_direct('ps');
    return 'listener ownership inspection unavailable: ss or ps is missing'
      if !$ss || !$ps;
    my ( $ss_out, $ss_err, $ss_exit ) = capture {
        system( $ss, '-H', '-tanp', 'sport = :' . $port );
    };
    my @owner_pids = $ss_out =~ /\bpid=(\d+)/g;
    my %seen = map { $_ => 1 } grep { defined && /^\d+$/ } ( $managed_pid, @owner_pids );
    my $pid_list = join ',', sort { $a <=> $b } keys %seen;
    return "ss exit [$ss_exit] stdout [$ss_out] stderr [$ss_err]; "
      . 'no TCP socket or managed pid was reported for ps inspection'
      if !length $pid_list;
    my ( $ps_out, $ps_err, $ps_exit ) = capture {
        system( $ps, '-o', 'pid=,ppid=,pgid=,args=', '-p', $pid_list );
    };
    return "ss exit [$ss_exit] stdout [$ss_out] stderr [$ss_err]; "
      . "ps exit [$ps_exit] stdout [$ps_out] stderr [$ps_err]";
}

# _issue547_progress($stage)
# Appends one named ticket-test stage to the optional workflow progress file.
# Input: non-empty stage text; output: true when written, false when unconfigured.
sub _issue547_progress {
    my ($stage) = @_;
    my $path = $ENV{DD_ISSUE547_PROGRESS_FILE};
    return 0 if !defined $path || !length $path;
    die 'issue 547 progress marker requires a stage label'
      if !defined $stage || !length $stage;
    open my $fh, '>>', $path or die "issue 547 progress marker open failed: $!\n";
    print {$fh} "$stage\n" or die "issue 547 progress marker write failed: $!\n";
    close $fh or die "issue 547 progress marker close failed: $!\n";
    return 1;
}

# _start_on(%args)
# Starts one test WebSocket server on a currently-free local port.
# Input: constructor arguments for Developer::Dashboard::WebSocket.
# Output: server object, chosen port, start boolean and start error text.
sub _start_on {
    my (%args) = @_;
    my $port = _issue547_pick_free_port( sub { Local::WebSocketProbe::free_port() } );
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    # The product default is five seconds for a cloned
    # interpreter to finish its whole setup; on a loaded
    # Windows leg that is a staging coin toss, not a verdict
    # any cell here means to judge. Thirty unless a caller
    # names its own - no cell in this file tests the setup
    # timeout itself, and an override still stands as given.
    $args{setup_seconds} //= 30;
    my $server = Developer::Dashboard::WebSocket->new( paths => $paths, %args );
    push @servers, $server;
    my $ok = eval { $server->start; 1 };
    return ( $server, $port, $ok, $@ );
}

# TLS-aware reads, with the deadline enforced inside the
# read itself (CodeRabbit, PR 557). A readable descriptor
# can hold only part of a TLS record, and a blocking
# SSL_read then waits for the rest of that record however
# long the peer takes - IO::Socket::SSL's Timeout bounds
# the handshake, never a sysread - so select-then-blocking
# made every deadline here a hope, and a peer that stopped
# mid-record hung the file. The socket goes non-blocking
# for the read alone and back to blocking on every way out,
# so the writes between reads stand as they were. The read
# is tried first, before any select: bytes standing whole
# in the SSL buffer while the descriptor reads quiet return
# at once, which is what asking pending first used to buy.
# A WANT answer waits in its own direction, inside the
# remaining budget only; anything else - end of stream, a
# real error - is the undef the callers already judge.
sub _read_some {
    my ( $sock, $deadline ) = @_;
    $sock->blocking(0);
    my $chunk;
    while ( Time::HiRes::time() < $deadline ) {
        my $buffer = '';
        my $n = sysread( $sock, $buffer, 4096 );
        if ( defined $n ) {
            $chunk = $buffer if $n > 0;
            last;
        }
        my $want = $IO::Socket::SSL::SSL_ERROR;
        my $wants_write =
          defined $want && $want == IO::Socket::SSL::SSL_WANT_WRITE();
        last
          if !$wants_write
          && !( defined $want && $want == IO::Socket::SSL::SSL_WANT_READ() )
          && !$!{EINTR};
        next if $sock->can('pending') && $sock->pending;
        my $left = $deadline - Time::HiRes::time();
        last if $left <= 0;
        my $slice  = $left < 0.2 ? $left : 0.2;
        my $select = IO::Select->new($sock);
        $wants_write ? $select->can_write($slice) : $select->can_read($slice);
    }
    $sock->blocking(1);
    return $chunk;
}

sub _tls_handshake {
    my ( $port, $timeout ) = @_;
    $timeout //= 5;
    my $sock = IO::Socket::SSL->new(
        PeerAddr        => '127.0.0.1',
        PeerPort        => $port,
        Proto           => 'tcp',
        Timeout         => $timeout,
        SSL_verify_mode => 0,
        SSL_hostname    => '127.0.0.1',
    );
    return ( undef, undef, {} ) if !$sock;
    my $key = encode_base64( '0123456789abcdef', '' );
    print {$sock} join( "\r\n",
        'GET / HTTP/1.1',
        "Host: 127.0.0.1:$port",
        'Upgrade: websocket',
        'Connection: Upgrade',
        "Sec-WebSocket-Key: $key",
        'Sec-WebSocket-Version: 13',
        '', '' );
    my $raw      = '';
    my $deadline = Time::HiRes::time() + $timeout;
    while ( index( $raw, "\r\n\r\n" ) < 0 ) {
        my $chunk = _read_some( $sock, $deadline );
        last if !defined $chunk;
        $raw .= $chunk;
    }
    my ($head) = split /\r\n\r\n/, $raw, 2;
    my @lines = split /\r\n/, $head // '';
    my $status = shift @lines;
    my %headers;
    for my $line (@lines) {
        my ( $name, $value ) = split /:\s*/, $line, 2;
        $headers{ lc $name } = $value if defined $name && defined $value;
    }
    return ( $sock, $status, \%headers, $key );
}

# A plain upgrade with a caller-named deadline, for the 65th
# plain client alone. The shared probe fixes five seconds on
# integer time() and takes no timeout, so a slow leg could red
# a client the loop was still working towards; the harness is
# not this file's to edit, so the long read stands here. The
# request is the probe's own shape. A client starved for good
# still reds, at the deadline; only slowness is forgiven.
# The raw bytes and whether the peer closed ride back too
# (20 Dec 2026): a refused client and a starved one both
# carry no status, and only the close tells the cap's
# refusal from a loop that never answered. A reset counts
# as the close it is - the cap closes a socket whose upgrade
# bytes nobody read.
sub _plain_handshake {
    my ( $port, $timeout ) = @_;
    my $sock = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port,
        Proto => 'tcp', Timeout => $timeout,
    );
    return ( undef, undef, '', 0 ) if !$sock;
    my $key = encode_base64( '0123456789abcdef', '' );
    print {$sock} join( "\r\n",
        'GET / HTTP/1.1',
        "Host: 127.0.0.1:$port",
        'Upgrade: websocket',
        'Connection: Upgrade',
        "Sec-WebSocket-Key: $key",
        'Sec-WebSocket-Version: 13',
        '', '' );
    my $raw      = '';
    my $closed   = 0;
    my $deadline = Time::HiRes::time() + $timeout;
    while ( index( $raw, "\r\n\r\n" ) < 0
        && Time::HiRes::time() < $deadline )
    {
        my $left = $deadline - Time::HiRes::time();
        my $slice = $left < 0.2 ? $left : 0.2;
        next if !IO::Select->new($sock)->can_read($slice);
        my $buffer = '';
        my $n = sysread( $sock, $buffer, 4096 );
        if ( !defined $n || $n == 0 ) { $closed = 1; last }
        $raw .= $buffer;
    }
    my ($status) = split /\r\n/, $raw, 2;
    return ( $sock, $status, $raw, $closed );
}

# A node driver under a caller-side deadline, the t/1124
# bounded spawn shape: the resolved executable path (never a
# bare name re-searched by a shell), output and error to
# files, a child that outlives the bound terminated and
# collected. A hung driver answers with that fact by name,
# so the premise cell reds on it instead of the file hanging
# to the harness kill with no cell named.
sub _run_node {
    my ( $node, @args ) = @_;
    require Developer::Dashboard::GoRoutine;
    my $dir      = tempdir( CLEANUP => 1 );
    my $out_file = File::Spec->catfile( $dir, 'driver.out' );
    my $err_file = File::Spec->catfile( $dir, 'driver.err' );
    my $pid      = eval {
        Developer::Dashboard::GoRoutine::spawn(
            [ $node, @args ],
            { stdout => $out_file, stderr => $err_file, process_group => 1 } );
    };
    return 'the node driver could not be launched: ' . ( $@ || 'no process' )
      if !$pid;
    my $bound    = 60;
    my $deadline = Time::HiRes::time() + $bound;
    while ( !Developer::Dashboard::GoRoutine::process_exited($pid) ) {
        if ( Time::HiRes::time() >= $deadline ) {
            Developer::Dashboard::GoRoutine::terminate_process( $pid, 'TERM' );
            my $grace = Time::HiRes::time() + 2;
            Time::HiRes::sleep(0.05)
              while !Developer::Dashboard::GoRoutine::process_exited($pid)
              && Time::HiRes::time() < $grace;
            Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' )
              if !Developer::Dashboard::GoRoutine::process_exited($pid);
            Developer::Dashboard::GoRoutine::wait_process($pid);
            return "the node driver exceeded its $bound second caller deadline and was terminated";
        }
        Time::HiRes::sleep(0.05);
    }
    my $status = Developer::Dashboard::GoRoutine::wait_process($pid);
    my $slurp = sub {
        my ($file) = @_;
        open my $fh, '<', $file or return '';
        local $/;
        my $bytes = <$fh>;
        close $fh;
        return $bytes // '';
    };
    my $err = $slurp->($err_file);
    my $output = $slurp->($out_file) . ( length $err ? "\n$err" : '' );
    return ( $output, $status );
}

# _tls_recv_frame stores any trailing bytes against the live socket object,
# not just its stringified display value, which Perl may recycle.
my ( %frame_buffer, %frame_socket );
sub _tls_recv_frame {
    my ( $sock, $seconds ) = @_;
    my $key      = "$sock";
    my $identity = refaddr($sock);
    for my $old_key ( keys %frame_buffer ) {
        next if defined $frame_socket{$old_key};
        delete $frame_buffer{$old_key};
        delete $frame_socket{$old_key};
    }
    if ( exists $frame_buffer{$key}
        && ( !defined $frame_socket{$key}
            || refaddr( $frame_socket{$key} ) != $identity ) )
    {
        delete $frame_buffer{$key};
        delete $frame_socket{$key};
    }
    $frame_socket{$key} = $sock;
    weaken( $frame_socket{$key} );
    my $buffer   = $frame_buffer{$key} // '';
    my $deadline = Time::HiRes::time() + ( $seconds // 8 );
    my $need = sub {
        my ($n) = @_;
        while ( length $buffer < $n ) {
            my $chunk = _read_some( $sock, $deadline );
            return 0 if !defined $chunk;
            $buffer .= $chunk;
        }
        return 1;
    };
    return () if !$need->(2);
    my ( $b1, $b2 ) = unpack( 'CC', substr( $buffer, 0, 2 ) );
    my $len = $b2 & 0x7F;
    my $at  = 2;
    if ( $len == 126 ) {
        return () if !$need->(4);
        $len = unpack( 'n', substr( $buffer, 2, 2 ) );
        $at  = 4;
    }
    elsif ( $len == 127 ) {
        return () if !$need->(10);
        my ( $hi, $lo ) = unpack( 'NN', substr( $buffer, 2, 8 ) );
        $len = $lo;
        $at  = 10;
    }
    return () if !$need->( $at + $len );
    my $remaining = substr( $buffer, $at + $len );
    if ( length $remaining ) {
        $frame_buffer{$key} = $remaining;
    }
    else {
        delete $frame_buffer{$key};
        delete $frame_socket{$key};
    }
    return ( $b1 & 0x0F, substr( $buffer, $at, $len ) );
}

{
    package Local::Issue547::FrameSocket;
    use overload '""' => sub { 'issue547-socket-buffer-slot' }, fallback => 1;
}

package main;
{
    my $wire_frame = sub {
        my ($payload) = @_;
        return pack( 'CC', 0x81, length $payload ) . $payload;
    };
    my $retired = bless {
        bytes => $wire_frame->('retired-first') . $wire_frame->('retired-stale'),
    }, 'Local::Issue547::FrameSocket';
    my $replacement = bless {
        bytes => $wire_frame->('replacement-fresh'),
    }, 'Local::Issue547::FrameSocket';
    local *main::_read_some = sub {
        my ($sock) = @_;
        return delete $sock->{bytes};
    };

    my ( undef, $first ) = _tls_recv_frame($retired);
    is( $first, 'retired-first',
        'premise: the TLS probe reads one frame and retains same-connection bytes' );
    my ( undef, $fresh ) = _tls_recv_frame($replacement);
    is( $fresh, 'replacement-fresh',
        'issue 547: a replacement socket with a reused display key never reads retired frame bytes' );
}

sub _cert_fingerprint {
    my ($file) = @_;
    require IO::Socket::SSL::Utils;
    my $cert = IO::Socket::SSL::Utils::PEM_file2cert($file) or return '';
    return IO::Socket::SSL::get_fingerprint( undef, 'sha256', $cert ) // '';
}

sub _make_pair {
    my ( $dir, $cn, %when ) = @_;
    require IO::Socket::SSL::Utils;
    my ( $cert, $key ) = IO::Socket::SSL::Utils::CERT_create(
        subject => { commonName => $cn }, %when );
    my $cert_file = File::Spec->catfile( $dir, "$cn.crt" );
    my $key_file  = File::Spec->catfile( $dir, "$cn.key" );
    IO::Socket::SSL::Utils::PEM_cert2file( $cert, $cert_file );
    IO::Socket::SSL::Utils::PEM_key2file( $key, $key_file );
    return ( $cert_file, $key_file );
}

# The paper tells the bridge truth (loop-back 11, CodeRabbit,
# PR 557), node-free: the Guide and the bridge library's own
# comments still carried the pre-547 account beside the true
# one - a fixed one second reconnect, no lengthening backoff,
# no disconnected surface, states running stale, close,
# reconnecting - so a reader could believe either. Judged by
# named false-claim shapes over whitespace-normalised text
# (comment leaders stripped, so a claim wrapped across //
# lines is one claim), never by whole-file wording: the true
# "no fixed one-second loop" greens, because loop is not a
# timer, reconnect or retry standing fixed. Synthetic false
# and true strings prove the checker faults and forgives
# before either real file is judged, and the positive half is
# scoped to Connection Liveness alone, so the true account
# elsewhere in the Guide cannot stand in for the section a
# liveness reader lands on.
{
    my @false_shapes = (
        [ 'a fixed one second timer, reconnect or retry',
          qr/\bfixed (?:1|one)[ -]seconds? (?:timer|reconnect|retry)\b/i ],
        [ 'a standing one second timer, reconnect or retry',
          qr/\bstanding (?:1|one)[ -]seconds? (?:timer|reconnect|retry)\b/i ],
        [ 'no lengthening backoff', qr/\bno lengthening backoff\b/i ],
        [ 'no disconnected display, surface or state',
          qr/\bno disconnected (?:display|surface|state)\b/i ],
        [ 'states running stale, close, reconnecting with no disconnected',
          qr/\bstale, close, reconnecting\b/i ],
    );
    my $normalise = sub {
        my ($text) = @_;
        $text //= '';
        $text =~ s{^\s*//}{}gm;
        $text =~ s/\s+/ /g;
        return $text;
    };
    my $faults = sub {
        my $text = $normalise->( $_[0] );
        return map { $_->[0] } grep { $text =~ $_->[1] } @false_shapes;
    };
    is( scalar $faults->(
            "the standing fixed 1 second timer;\n// the standing one second reconnect is armed. "
              . 'There is no lengthening backoff and no disconnected display; '
              . 'the states run stale, close, reconnecting, reconnected.' ),
        scalar @false_shapes,
        'premise: the checker faults every named false shape, wrapped comments included' );
    is( scalar $faults->(
            'There is no fixed one-second loop, and no silent one either: '
              . 'the disconnected surface shows while the bridge is down, '
              . 'the retry doubling with each failure and capped at 30 seconds; '
              . 'the states run stale, close, disconnected, reconnecting, reconnected.' ),
        0,
        'premise: and forgives the true account whole, no fixed one-second loop included' );
    my $root = Local::WebSocketProbe::repo_root();
    my $read = sub {
        my ($file) = @_;
        open my $fh, '<', $file or return '';
        local $/;
        my $text = <$fh>;
        close $fh;
        return $text // '';
    };
    my $pod = $read->( File::Spec->catfile( $root, 'lib', 'Developer',
        'Dashboard', 'Guide', 'WebSocket.pod' ) );
    my $js = $read->( File::Spec->catfile( $root, 'share', 'public',
        'js', 'websocket.js' ) );
    ok( length $pod && !$faults->($pod),
        'issue 547 paper: the Guide carries no pre-547 reconnect claim anywhere' )
      or diag 'faults: ' . join( '; ', $faults->($pod) );
    ok( length $js && !$faults->($js),
        'issue 547 paper: and the bridge library comments carry none either' )
      or diag 'faults: ' . join( '; ', $faults->($js) );
    my $normalised_js = $normalise->($js);
    ok( $normalised_js =~
        /states run stale,\s*close,\s*disconnected,\s*reconnecting,\s*reconnected/i,
        'issue 547 paper: the bridge comment names the complete recovery sequence' );
    my ($handshake_response) =
      $pod =~ /The handshake accepts any path on(.*?)(?:Current as-built limit)/s;
    ok( ( $handshake_response // '' ) =~ /503.*open-client/is,
        'issue 547 paper: the handshake response reference includes capacity refusal' );
    my ($max_clients_pod) = $websocket_source =~
      /^=head2 MAX_CLIENTS\s*$(.*?)(?:^=head2 |^=head1 |\z)/ms;
    ok( ( $max_clients_pod // '' ) =~ /HTTP 503.*HTTP 101.*handshake-refusal count/is,
        'issue 547 paper: MAX_CLIENTS documents the capacity response and its accounting' );
    my ($liveness) =
      $pod =~ /^=head1 Connection Liveness\s*$(.*?)(?:^=head1 |\z)/ms;
    $liveness = $normalise->($liveness);
    ok( length $liveness
          && $liveness =~ /\b45 seconds\b/
          && $liveness =~ /\bdisconnected\b/i
          && $liveness =~ /\b(?:backoff|doubling)\b/i
          && $liveness =~ /(?:\bcap\w*[^.]{0,60}\b(?:30|thirty)\b|\b(?:30|thirty)\b[^.]{0,60}\bcap)/i
          && $liveness =~ /\bstale, close, disconnected, reconnecting, reconnected\b/i,
        'issue 547 paper: Connection Liveness itself carries the true account - 45 seconds, disconnected, the doubling backoff and its 30 second cap' )
      or diag 'section bytes ' . length $liveness;
    like( $pod, qr/every failed TLS upgrade or handshake are counted/i,
        'issue 547 paper: every failed TLS upgrade and handshake is counted' );
    like( $pod, qr/logs the first event and each 64th event/i,
        'issue 547 paper: logs sample the first and every 64th failure' );
}

# A real collector, ticking, whose run carries one large
# line past any single TLS record, so the TLS cells judge
# live product data and the pending buffer, not a refusal.
my $collector_runner;
{
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::CollectorRunner;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::IndicatorStore;
    my $script = File::Spec->catfile( $home, 'issue547-collector.pl' );
    open my $fh, '>', $script or die $!;
    print {$fh} "print qq(live-tick ), time(), qq(\n);\n";
    print {$fh} "print q(LARGE547:), q(x) x 70000, qq(:END\n);\n";
    close $fh;
    my $store = Developer::Dashboard::Collector->new( paths => $paths );
    $collector_runner = Developer::Dashboard::CollectorRunner->new(
        collectors => $store,
        files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
        paths => $paths,
    );
    my $job = { name => 'ws.issue547', command => qq{"$^X" "$script"},
        cwd => 'home', interval => 1 };
    $store->write_job($job);
    my $pid;
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::CollectorRunner::sleep = sub {
            my ($n) = @_;
            return Time::HiRes::sleep( !defined $n ? 1 : $n < 1 ? $n : 1 );
        };
        $pid = $collector_runner->start_loop($job);
    }
    ok( $pid, 'premise: the fixture collector loop starts' );
    Time::HiRes::sleep(2.4);
}

# Control: plain ws, no ssl, unchanged.
{
    my ( $server, $port, $ok ) = _start_on();
    ok( $ok, 'control premise: the plain server starts' );
    my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($port);
    like( $status // '', qr{^HTTP/1\.1 101},
        'control: plain ws still answers the upgrade 101' );
    close $sock if $sock;
    eval { $server->stop };
}

# The wss listener: real TLS, real handshake, real data.
my ( $tls_server, $tls_port, $tls_ok, $tls_error ) = _start_on( ssl => 1 );
ok( $tls_ok, 'issue 547 premise: the ssl server starts' ) or diag $tls_error;
{
    my ( $sock, $status, $headers, $key ) = _tls_handshake($tls_port);
    ok( $sock, 'issue 547: a TLS client completes the TLS handshake' )
      or diag 'TLS error: ' . ( IO::Socket::SSL::errstr() // 'none' );
    like( $status // '', qr{^HTTP/1\.1 101},
        'issue 547: the wss upgrade is answered 101 over TLS' );
    my $expected = encode_base64(
        sha1( encode_base64( '0123456789abcdef', '' )
            . '258EAFA5-E914-47DA-95CA-C5AB0DC85B11' ), '' );
    is( $headers->{'sec-websocket-accept'} // '', $expected,
        'issue 547: Sec-WebSocket-Accept is the RFC 6455 value' );
    my ( $opcode, $payload );
    if ($sock) {
        Local::WebSocketProbe::ws_send_text( $sock, 'ws:collector:no-such-collector' );
        ( $opcode, $payload ) = _tls_recv_frame($sock);
    }
    is( $opcode // 0, 1, 'issue 547: data travels - the refusal arrives as a text frame over TLS' );
    my $env = eval { $JSON->decode( $payload // '' ) };
    is( ref $env eq 'HASH' ? $env->{identity} // '' : '',
        'ws:collector:no-such-collector',
        'issue 547: the frame names the identity it answers' );
    my ($dash_cert) = eval { Developer::Dashboard::Web::Server::get_ssl_cert_paths() };
    is( $sock ? ( $sock->get_fingerprint('sha256') // '' ) : '',
        $dash_cert ? _cert_fingerprint($dash_cert) : 'no dashboard cert',
        'issue 547: the certificate served is the dashboard certificate, by fingerprint' );
    close $sock if $sock;

    # Live collector data over TLS, large line whole.
    my ( $live, $live_status ) = _tls_handshake($tls_port);
    my @payloads;
    if ($live) {
        Local::WebSocketProbe::ws_send_text( $live, 'ws:collector:ws.issue547' );
        # The frame read carries the long bound itself: its
        # eight second default ended this loop on the first
        # slow frame whatever the outer deadline said, and a
        # retry after a part-read frame would lose those bytes.
        my $deadline = Time::HiRes::time() + 30;
        while ( Time::HiRes::time() < $deadline ) {
            my ( $op, $frame ) = _tls_recv_frame( $live, 25 );
            last if !defined $op;
            my $e = eval { $JSON->decode( $frame // '' ) };
            push @payloads, $e->{payload}
              if ref $e eq 'HASH' && defined $e->{payload};
            last if ( grep { /^live-tick / } @payloads )
              && ( grep { /^LARGE547:/ } @payloads );
        }
    }
    ok( ( grep { /^live-tick \d+$/ } @payloads ) >= 1,
        'issue 547: live collector data arrives over TLS' );
    my ($large) = grep { /^LARGE547:/ } @payloads;
    is( $large // '', 'LARGE547:' . ( 'x' x 70000 ) . ':END',
        'issue 547: a 70000 byte collector line arrives whole over TLS' );
    close $live if $live;
}

# A plain client held open, partial garbage sent, wedges
# nothing: the next TLS client is served while it stands.
{
    my $plain = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $tls_port,
        Proto => 'tcp', Timeout => 5,
    );
    # The premise is judged, not assumed (CodeRabbit,
    # PR 557): a probe that never connected sent nothing,
    # and the TLS client below then passed both cells with
    # no held peer standing at all.
    my $plain_error = $plain ? '' : "$!";
    my $wrote = $plain ? syswrite( $plain, pack( 'C*', 0x16, 0x03, 0x01, 0x00 ) ) : undef;
    ok( $plain && defined $wrote && $wrote == 4,
        'premise: the plain probe connected and wrote its partial record, and stands held open' )
      or diag 'plain probe: ' . ( $plain ? 'connected, wrote ' . ( $wrote // 'nothing' ) : "never connected: $plain_error" );
    # A beat for the loop to accept it into its TLS phase,
    # so the client below meets a held peer, not a backlog.
    # No client count is observable from outside, so this is
    # a settle, named as one: long enough for a loaded leg's
    # slice, where 0.3 seconds was a hope.
    Time::HiRes::sleep(1.5);
    my $t0 = Time::HiRes::time();
    my ( $sock, $status ) = _tls_handshake($tls_port);
    like( $status // '', qr{^HTTP/1\.1 101},
        'issue 547: with a plain client held open the next TLS client is still served' );
    # Twelve, not eight: the probe itself may spend five on
    # the TLS handshake and five on the upgrade, so eight
    # could red a served client for slowness alone. A loop
    # wedged on the held socket answers nothing inside the
    # probe at all, which the cell above already reds.
    cmp_ok( ( $status // '' ) =~ m{^HTTP/1\.1 101} ? Time::HiRes::time() - $t0 : 999, '<', 12,
        'issue 547: and inside a bound, the loop is not wedged on the held socket' );
    close $sock if $sock;
    close $plain if $plain;
    eval { $tls_server->stop };
}

# An explicit pair is the pair served; an expired
# certificate dies at start naming it. These pairs are
# staged with IO::Socket::SSL::Utils; the file's openssl
# prerequisite is the dashboard fixture above, whose
# product generator runs the executable.
{
    my $dir = tempdir( CLEANUP => 1 );
    my ( $cert, $key ) = _make_pair( $dir, 'issue547-explicit' );
    my ( $server, $port, $ok ) = _start_on(
        ssl => 1, ssl_cert_file => $cert, ssl_key_file => $key );
    my ( $sock, $status ) = $ok ? _tls_handshake($port) : ();
    is( $sock ? ( $sock->get_fingerprint('sha256') // '' ) : '',
        _cert_fingerprint($cert),
        'issue 547: an explicit certificate pair is the pair served, by fingerprint' );
    close $sock if $sock;
    eval { $server->stop };

    my ( $old_cert, $old_key ) = _make_pair( $dir, 'issue547-expired',
        not_before => time() - 10 * 86400, not_after => time() - 86400 );
    my ( $s2, $p2, $ok2, $error2 ) = _start_on(
        ssl => 1, ssl_cert_file => $old_cert, ssl_key_file => $old_key );
    ok( !$ok2, 'issue 547: an expired certificate fails the start' );
    # The path itself, and the reason apart from it
    # (CodeRabbit, PR 557): a generic certificate failure
    # passed the old wording match without naming anything.
    like( $error2 // '', qr/\Q$old_cert\E/,
        'issue 547: the expired failure names the certificate path' );
    like( $error2 // '', qr/expired/i,
        'issue 547: and names the expiry as the reason' );
    eval { $s2->stop };
}

# The re-proof, loudly. _prove_ssl_pair runs again in the
# serving setup and on the supervisor's recovery road, with
# the digest start() proved, so a pair left expired, rotated
# or deleted across that gap is a named certificate death,
# never a silent adoption on loadability alone. Judged at
# the private seam on purpose: the gap itself - between the
# start proof and the setup inside the serving routine, or
# between a failure and its recovery - cannot be staged from
# outside without racing the routine, and a pin that races
# proves the race, not the proof. The start and companion
# deaths above and below judge the same sentinel whole.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $sentinel = Developer::Dashboard::WebSocket::CERTIFICATE_DEATH();
    my $file_digest = sub {
        my ($file) = @_;
        require Digest::SHA;
        open my $fh, '<', $file or die $!;
        binmode $fh;
        my $sha = Digest::SHA->new(256);
        $sha->addfile($fh);
        close $fh;
        return $sha->hexdigest;
    };
    my $prove = sub {
        my (@args) = @_;
        my @got = eval { Developer::Dashboard::WebSocket::_prove_ssl_pair(@args) };
        return ( \@got, $@ // '' );
    };

    my ( $cert, $key ) = _make_pair( $dir, 'issue547-reproved' );
    my $digest = $file_digest->($cert);
    my ( $got, $error ) = $prove->( $cert, $key, $digest );
    ok( $got->[0] && $got->[1] eq $digest && !$error,
        'control: the same pair against its proved digest re-proves, context and digest returned' )
      or diag $error;

    # Left expired across the gap: the very pair start proved,
    # digest matching, validity gone by the time setup or a
    # recovery asks again.
    my ( $old_cert, $old_key ) = _make_pair( $dir, 'issue547-reproved-expired',
        not_before => time() - 10 * 86400, not_after => time() - 86400 );
    ( $got, $error ) = $prove->( $old_cert, $old_key, $file_digest->($old_cert) );
    ok( !@$got, 'issue 547: an expired pair fails the re-proof, no context adopted' );
    like( $error, qr/^\Q$sentinel\E.*expired/is,
        'issue 547: and it dies loudly, the certificate sentinel naming the expiry' );

    # Rotated across the gap: a perfectly valid new pair is
    # still not the pair this start proved.
    my ( $new_cert, $new_key ) = _make_pair( $dir, 'issue547-rotated' );
    ( $got, $error ) = $prove->( $new_cert, $new_key, $digest );
    ok( !@$got, 'issue 547: a rotated valid pair fails the re-proof, never adopted mid-serve' );
    like( $error, qr/^\Q$sentinel\E.*(?:not the pair|rotated)/is,
        'issue 547: and the rotation death carries the certificate sentinel' );

    ( $got, $error ) = $prove->(
        File::Spec->catfile( $dir, 'gone.crt' ),
        File::Spec->catfile( $dir, 'gone.key' ), $digest );
    ok( !@$got, 'issue 547: a missing pair fails the re-proof' );
    like( $error, qr/^\Q$sentinel\E/,
        'issue 547: and the missing pair dies with the certificate sentinel, never a bare throw' );

    # The serving setup must carry and enforce the digest from
    # start(), including when the supervisor enters recovery.
    my $setup_digest_seen;
    {
        no warnings qw(redefine prototype once);
        local *IO::Socket::INET::new_from_fd = sub {
            return bless {}, 'Local::Issue547::SetupSocket';
        };
        local *Local::Issue547::SetupSocket::blocking = sub { return 1 };
        # _serve_setup records the adopted listener's port; keep this
        # descriptor stub compatible with that production socket contract.
        local *Local::Issue547::SetupSocket::sockport = sub { return 44301 };
        local *Developer::Dashboard::GoRoutine::context = sub { return '' };
        local *Developer::Dashboard::WebSocket::_prove_ssl_pair = sub {
            my ( $cert_path, $key_path, $expected_digest ) = @_;
            $setup_digest_seen = $expected_digest;
            return ( bless( {}, 'Local::Issue547::SSLContext' ), 'setup-digest' );
        };
        local *IO::Socket::SSL::SSL_Context::new = sub { return bless {}, 'Local::Issue547::SSLContext' };
        my $setup_cfg = {
            paths => $paths, listener_fd => 1, ctx_run => 'issue547-setup-test',
            ssl => 1, ssl_cert_file => $cert, ssl_key_file => $key,
            ssl_cert_digest => $digest, handshake_seconds => 1,
        };
        my $setup_state = Developer::Dashboard::WebSocket::_serve_setup($setup_cfg);
        ok( $setup_state && $setup_state->{ssl_context},
            'issue 547: TLS serving setup builds its context through certificate proof' );
    }
    is( $setup_digest_seen, $digest,
        'issue 547: TLS serving setup re-proves the certificate digest established at start' );
}

# Certificate readings are freed on every road. A parsed
# certificate here is a raw OpenSSL pointer, not an object:
# IO::Socket::SSL::Utils hands back the X509 address itself
# and nothing destroys it when the Perl scalar goes, so a
# reading not passed to X509_free leaks for the life of the
# process - probed at about 82 megabytes over twenty
# thousand guard calls, and the guard runs at every SSL
# server construction. Judged by counting X509_free at its
# seam, deterministic on every leg, rather than by resident
# memory, which an allocator may keep or return as it
# pleases. CERT_asHash can truly die on a readable
# certificate (an unknown subjectAltName type is its own
# die), so that death is staged at the seam: it must become
# a named certificate death with the reading freed, never a
# bare throw that skips the cleanup - and never silence,
# which would let an expired pair with a strange name slip
# the window guard whole.
{
    require Developer::Dashboard::Web::Server;
    require Net::SSLeay;
    my $dir      = tempdir( CLEANUP => 1 );
    my $sentinel = Developer::Dashboard::WebSocket::CERTIFICATE_DEATH();
    my $real_free = \&Net::SSLeay::X509_free;
    my $counted = sub {
        my ($code) = @_;
        my $frees = 0;
        no warnings qw(redefine prototype once);
        local *Net::SSLeay::X509_free = sub ($) { $frees++; $real_free->(@_) };
        my $ok = eval { $code->(); 1 };
        return ( $ok, $@ // '', $frees );
    };
    my $guard = sub {
        Developer::Dashboard::Web::Server::_die_if_existing_ssl_pair_outside_validity(@_);
    };

    my ( $cert, $key ) = _make_pair( $dir, 'issue547-freed' );
    my ( $ok, $error, $frees ) = $counted->(
        sub { Developer::Dashboard::WebSocket::_prove_ssl_pair( $cert, $key ) } );
    ok( $ok, 'control: a valid pair proves' ) or diag $error;
    is( $frees, 1,
        'control: a proved pair frees its own leaf reading, the context keeping its reference' );

    ( $ok, $error, $frees ) = $counted->( sub { $guard->( $cert, $key ) } );
    ok( $ok, 'control: the window guard passes a pair inside its window' );
    is( $frees, 1,
        'issue 547: and frees the certificate it read, no leak per construction' );

    my ( $old_cert, $old_key ) = _make_pair( $dir, 'issue547-freed-expired',
        not_before => time() - 10 * 86400, not_after => time() - 86400 );
    ( $ok, $error, $frees ) = $counted->( sub { $guard->( $old_cert, $old_key ) } );
    ok( !$ok && $error =~ /expired/i,
        'control: the window guard still dies on the expired pair' );
    is( $frees, 1, 'issue 547: and the expired reading is freed on the way out' );

    # A key that is not the certificate's: the context load
    # fails, and our leaf reading is still ours to free. One
    # certificate staged, so no chain ownership is in play.
    my ( undef, $other_key ) = _make_pair( $dir, 'issue547-other' );
    ( $ok, $error, $frees ) = $counted->(
        sub { Developer::Dashboard::WebSocket::_prove_ssl_pair( $cert, $other_key ) } );
    ok( !$ok && $error =~ /^\Q$sentinel\E/,
        'control: a mismatched key dies with the certificate sentinel' );
    is( $frees, 1,
        'issue 547: and the leaf reading is freed when the context load fails' );

    {
        no warnings qw(redefine prototype once);
        local *IO::Socket::SSL::Utils::CERT_asHash =
          sub { die "unknown type 99 in subjectAltName\n" };

        ( $ok, $error, $frees ) = $counted->(
            sub { Developer::Dashboard::WebSocket::_prove_ssl_pair( $cert, $key ) } );
        like( $error, qr/^\Q$sentinel\E.*\Q$cert\E/s,
            'issue 547: a certificate whose standing cannot be read dies with the sentinel naming it, never a bare throw' );
        is( $frees, 1,
            'issue 547: and that reading is freed, the throw skips no cleanup' );

        ( $ok, $error, $frees ) = $counted->( sub { $guard->( $cert, $key ) } );
        ok( !$ok && $error =~ /\Q$cert\E/,
            'issue 547: the window guard dies naming a certificate it cannot read, never silence and never a bare throw' )
          or diag $error;
        is( $frees, 1, 'issue 547: and frees that reading too' );
    }
}

# An unusable certificate dies at start, named, and the
# port never serves plain behind the failure.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $bad_cert = File::Spec->catfile( $dir, 'bad.crt' );
    my $bad_key  = File::Spec->catfile( $dir, 'bad.key' );
    for my $file ( $bad_cert, $bad_key ) {
        open my $fh, '>', $file or die $!;
        print {$fh} "this is not a certificate\n";
        close $fh;
    }
    my ( $server, $port, $ok, $error ) = _start_on(
        ssl => 1, ssl_cert_file => $bad_cert, ssl_key_file => $bad_key );
    ok( !$ok, 'issue 547: an unusable certificate fails the start' );
    like( $error // '', qr/\Q$bad_cert\E/,
        'issue 547: the failure names the certificate path' );
    ok( !_issue547_port_is_listening($port),
        'issue 547: nothing serves plain on the port behind the failure' );
    eval { $server->stop };
}

# The companion, staged real: a RuntimeManager in this
# fixture home under the SSL standing the foreground roads
# set, its companion started through the product's own
# call, and the port judged by a real TLS client. No source
# is read here.
{
    require Developer::Dashboard::RuntimeManager;
    require Developer::Dashboard::FileRegistry;
    my $make_manager = sub {
        return Developer::Dashboard::RuntimeManager->new(
            config      => $config,
            files       => Developer::Dashboard::FileRegistry->new( paths => $paths ),
            paths       => $paths,
            runner      => $collector_runner,
            app_builder => sub { die "no web server is built in the companion cells\n" },
        );
    };
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    my $manager = $make_manager->();
    my $started;
    {
        local $ENV{DEVELOPER_DASHBOARD_WEB_SSL} = 1;
        $started = eval { $manager->_start_websocket_companion };
    }
    ok( $started, 'premise: the companion starts under the SSL standing' )
      or diag $@;
    my ( $sock, $status ) = _tls_handshake($port);
    like( $status // '', qr{^HTTP/1\.1 101},
        'issue 547: an SSL serve companion serves wss itself, judged on the wire' );
    my ($dash_cert) = eval { Developer::Dashboard::Web::Server::get_ssl_cert_paths() };
    is( $sock ? ( $sock->get_fingerprint('sha256') // '' ) : '',
        $dash_cert ? _cert_fingerprint($dash_cert) : 'no dashboard cert',
        'issue 547: and with the dashboard certificate, by fingerprint' );
    close $sock if $sock;
    eval { $manager->_stop_websocket_companion };

    # The dashboard pair itself expired, in its own place:
    # the companion start must die naming the certificate,
    # never warn and leave the web serving believing the
    # bridge is up, and nothing may serve plain behind it.
    my ( $cert_file, $key_file ) =
      Developer::Dashboard::Web::Server::get_ssl_cert_paths();
    my %kept;
    for my $file ( $cert_file, $key_file ) {
        open my $fh, '<', $file or die $!;
        local $/;
        $kept{$file} = <$fh>;
        close $fh;
    }
    my $dir = tempdir( CLEANUP => 1 );
    my ( $old_cert, $old_key ) = _make_pair( $dir, 'issue547-companion-expired',
        not_before => time() - 10 * 86400, not_after => time() - 86400 );
    for my $pair ( [ $old_cert, $cert_file ], [ $old_key, $key_file ] ) {
        open my $in, '<', $pair->[0] or die $!;
        local $/;
        my $bytes = <$in>;
        close $in;
        open my $out, '>', $pair->[1] or die $!;
        print {$out} $bytes;
        close $out;
    }
    my $port2 = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port2 } );
    my $manager2 = $make_manager->();
    my $lived;
    my $death = '';
    {
        local $ENV{DEVELOPER_DASHBOARD_WEB_SSL} = 1;
        $lived = eval { $manager2->_start_websocket_companion; 1 };
        $death = $@ // '';
    }
    ok( !$lived,
        'issue 547: an expired dashboard certificate kills the companion start, not swallowed' );
    like( $death, qr/\Q$cert_file\E/,
        'issue 547: and the death names the dashboard certificate path' );
    like( $death, qr/expired/i,
        'issue 547: and names the expiry as the reason' );
    ok( !_issue547_port_is_listening($port2),
        'issue 547: nothing serves plain behind the companion death' );
    eval { $manager2->_stop_websocket_companion };
    for my $file ( $cert_file, $key_file ) {
        open my $fh, '>', $file or die $!;
        print {$fh} $kept{$file};
        close $fh;
    }
}

# The generation seam itself, as the product reaches it:
# Web::Server->new under ssl calls generate_self_signed_cert
# before anything serves, and its profile check ends in
# openssl verify, which rejects an expired certificate - so
# without the validity guard an expired dashboard pair was
# replaced in silence inside server construction and the
# companion proved the replacement. An existing expired pair
# dies loudly here instead, bytes untouched; a valid pair is
# reused untouched, and first-time generation when no pair
# stands is unchanged.
{
    my ( $cert_file, $key_file ) =
      Developer::Dashboard::Web::Server::get_ssl_cert_paths();
    my $slurp = sub {
        my ($file) = @_;
        open my $fh, '<', $file or return undef;
        binmode $fh;
        local $/;
        my $bytes = <$fh>;
        close $fh;
        return $bytes;
    };
    my $lay = sub {
        my ( $file, $bytes ) = @_;
        open my $fh, '>', $file or die $!;
        binmode $fh;
        print {$fh} $bytes;
        close $fh;
    };
    my $generate = sub {
        my $got = eval {
            Developer::Dashboard::Web::Server::generate_self_signed_cert();
        };
        return ( $got, $@ // '' );
    };

    my %valid = map { $_ => $slurp->($_) } ( $cert_file, $key_file );
    my ( $got, $error ) = $generate->();
    is( $got, $cert_file,
        'control: a valid existing pair is reused by the generation seam' )
      or diag $error;
    is( $slurp->($cert_file), $valid{$cert_file},
        'control: and its certificate bytes stand unchanged' );
    is( $slurp->($key_file), $valid{$key_file},
        'control: and its key bytes stand unchanged' );

    my $dir = tempdir( CLEANUP => 1 );
    my ( $old_cert, $old_key ) = _make_pair( $dir, 'issue547-generation-expired',
        not_before => time() - 10 * 86400, not_after => time() - 86400 );
    $lay->( $cert_file, $slurp->($old_cert) );
    $lay->( $key_file,  $slurp->($old_key) );
    my %expired = map { $_ => $slurp->($_) } ( $cert_file, $key_file );
    ( $got, $error ) = $generate->();
    ok( !defined $got && $error ne '',
        'issue 547: an existing expired pair fails the generation seam, never regenerated in silence' );
    like( $error, qr/certificate \Q$cert_file\E has expired/i,
        'issue 547: and the death names the certificate and its expiry' );
    like( $error,
        qr/remove \Q$cert_file\E and \Q$key_file\E to generate a new pair, or replace them with a valid pair/i,
        'issue 547: and the death names the road out' );
    is( $slurp->($cert_file), $expired{$cert_file},
        'issue 547: the expired certificate bytes stand unchanged behind the death' );
    is( $slurp->($key_file), $expired{$key_file},
        'issue 547: and the expired key bytes stand unchanged' );

    # The road out, walked: no pair standing is first-time
    # generation, exactly as before the guard.
    unlink $cert_file, $key_file;
    ( $got, $error ) = $generate->();
    is( $got, $cert_file,
        'control: with no pair standing, first-time generation still makes one' )
      or diag $error;
    ok( -f $cert_file && -f $key_file,
        'control: and both files stand' );
}

# Expiry during the profile verify, a partial certificate
# override, a retained port behind a failed restart, the
# handshake cap's true scope, and a retired worker: the
# hostile-read findings on this head, each staged on the
# wire or at the one seam its gap allows.
{
    my $slurp = sub {
        my ($file) = @_;
        open my $fh, '<', $file or return undef;
        binmode $fh;
        local $/;
        my $bytes = <$fh>;
        close $fh;
        return $bytes;
    };
    my $lay = sub {
        my ( $file, $bytes ) = @_;
        open my $fh, '>', $file or die $!;
        binmode $fh;
        print {$fh} $bytes;
        close $fh;
    };
    my ( $dash_cert, $dash_key ) =
      Developer::Dashboard::Web::Server::get_ssl_cert_paths();
    my %valid = map { $_ => $slurp->($_) } ( $dash_cert, $dash_key );

    # Finding 2: the validity guard runs before the profile
    # check, and the profile check is several openssl runs -
    # a pair can stand inside its window at the guard and
    # expire while its profile is verified. A failed profile
    # then read as a legacy pair and was regenerated in
    # silence, the exact replacement the guard exists to
    # refuse. Staged at the profile seam, because the gap
    # cannot be timed from outside: the seam records that it
    # was entered inside the window, waits past the expiry,
    # and answers as a failed verify answers. The control
    # first: a legacy pair inside its window still
    # regenerates, so the fix may not freeze that road.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my ( $legacy_cert, $legacy_key ) = _make_pair( $dir, 'issue547-legacy' );
        $lay->( $dash_cert, $slurp->($legacy_cert) );
        $lay->( $dash_key,  $slurp->($legacy_key) );
        my $legacy_bytes = $slurp->($dash_cert);
        my $got = eval {
            Developer::Dashboard::Web::Server::generate_self_signed_cert();
        };
        is( $got, $dash_cert,
            'control: a legacy pair inside its window still regenerates' )
          or diag $@;
        isnt( $slurp->($dash_cert), $legacy_bytes,
            'control: and the regenerated certificate is a new pair' );

        # The key is made first, before any clock starts:
        # RSA keygen inside the window was the whole risk, a
        # loaded leg eating the old five seconds before the
        # seam was ever reached. CERT_create takes a standing
        # key, so what remains inside the window is a signing,
        # two file lays and the in-process validity guard.
        # Fifteen seconds for that, judged strictly below -
        # the cell waits the window out at the seam, so it
        # costs about fifteen seconds, named, not thirty.
        require IO::Socket::SSL::Utils;
        my $standing_key = IO::Socket::SSL::Utils::KEY_create_rsa();
        my $expiry = time() + 15;
        my ( $soon_cert, $soon_key ) = _make_pair( $dir, 'issue547-expiring',
            key => $standing_key,
            not_before => $expiry - 120, not_after => $expiry );
        $lay->( $dash_cert, $slurp->($soon_cert) );
        $lay->( $dash_key,  $slurp->($soon_key) );
        my %staged = map { $_ => $slurp->($_) } ( $dash_cert, $dash_key );
        my $entered_at;
        my ( $lived, $error );
        {
            no warnings qw(redefine once);
            local *Developer::Dashboard::Web::Server::_ssl_cert_has_expected_profile =
              sub {
                if ( !defined $entered_at ) {
                    $entered_at = time();
                    my $bound = Time::HiRes::time() + 45;
                    Time::HiRes::sleep(0.05)
                      while time() <= $expiry && Time::HiRes::time() < $bound;
                }
                return 0;
              };
            $lived = eval {
                Developer::Dashboard::Web::Server::generate_self_signed_cert();
                1;
            };
            $error = $@ // '';
        }
        ok( defined $entered_at && $entered_at < $expiry,
            'premise: the profile verify was entered inside the window, the expiry fell inside it' )
          or diag 'entered ' . ( $entered_at // 'never' ) . ", expiry $expiry";
        ok( !$lived,
            'issue 547: a pair expiring during the profile verify fails the generation seam' );
        like( $error, qr/certificate \Q$dash_cert\E has expired/i,
            'issue 547: and the death names the certificate and its expiry, never a silent regeneration' );
        is( $slurp->($dash_cert), $staged{$dash_cert},
            'issue 547: the expired certificate bytes stand byte-identical' );
        is( $slurp->($dash_key), $staged{$dash_key},
            'issue 547: and the expired key bytes stand byte-identical' );
        $lay->( $_, $valid{$_} ) for ( $dash_cert, $dash_key );
    }

    # Finding 3: half an override was completed from the
    # dashboard pair in silence, so a certificate-only copy
    # of the dashboard certificate served on the dashboard
    # key nobody named. The pair is named whole or not at
    # all: either argument alone is a certificate death
    # naming both. Construction and start stand in one eval,
    # so the death counts at whichever of the two it lands.
    {
        my $dir      = tempdir( CLEANUP => 1 );
        my $sentinel = Developer::Dashboard::WebSocket::CERTIFICATE_DEATH();
        my $copy_cert = File::Spec->catfile( $dir, 'only.crt' );
        my $copy_key  = File::Spec->catfile( $dir, 'only.key' );
        $lay->( $copy_cert, $valid{$dash_cert} );
        $lay->( $copy_key,  $valid{$dash_key} );
        for my $arm (
            [ 'a certificate-only override', { ssl_cert_file => $copy_cert } ],
            [ 'a key-only override',         { ssl_key_file  => $copy_key } ],
          )
        {
            my ( $name, $args ) = @{$arm};
            Local::WebSocketProbe::set_web_config( $config,
                { websocket_port => Local::WebSocketProbe::free_port() } );
            my $server;
            my $lived = eval {
                $server = Developer::Dashboard::WebSocket->new(
                    paths => $paths, ssl => 1, setup_seconds => 30, %{$args} );
                push @servers, $server;
                $server->start;
                1;
            };
            my $error = $@ // '';
            ok( !$lived, "issue 547: $name never starts, no half is borrowed" );
            like( $error, qr/^\Q$sentinel\E/,
                "issue 547: $name dies with the certificate sentinel" );
            like( $error, qr/ssl_cert_file/,
                "issue 547: and the death names ssl_cert_file" );
            like( $error, qr/ssl_key_file/,
                "issue 547: and the death names ssl_key_file" );
            eval { $server->stop } if $server;
        }
    }

    # Finding 4: stop() retains the port, and a restart whose
    # pair proof died before the bind retained it too - a
    # not-running server reporting a port nothing serves.
    # The retained port after an ordinary stop is the
    # control; the failed start must leave it undef, as the
    # bind-failure road already does.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my ( $cert, $key ) = _make_pair( $dir, 'issue547-port' );
        my ( $server, $port, $ok ) = _start_on(
            ssl => 1, ssl_cert_file => $cert, ssl_key_file => $key );
        ok( $ok && $server->port == $port,
            'premise: the valid TLS server starts on its port' );
        $server->stop;
        is( $server->port, $port,
            'control: an ordinary stop retains the port it served' );
        my ( $old_cert, $old_key ) = _make_pair( $dir, 'issue547-port-expired',
            not_before => time() - 10 * 86400, not_after => time() - 86400 );
        $lay->( $cert, $slurp->($old_cert) );
        $lay->( $key,  $slurp->($old_key) );
        my $lived = eval { $server->start; 1 };
        my $error = $@ // '';
        ok( !$lived && $error =~ /expired/i,
            'premise: the restart on the expired pair at the same paths dies naming the expiry' )
          or diag $error;
        is( $server->port, undef,
            'issue 547: and the failed start leaves no retained port behind it' );
        eval { $server->stop };
    }

    # Finding 6: the existing handshake cap remains in force
    # for plain ws, while TLS also refuses its 65th incomplete
    # handshake. HTTP ws behaviour stays at its prior cap.
    # The count and log are checked directly at the accept
    # seam; the wire arms check both admission behaviours.
    # Held connections go up
    # in batches inside the listen backlog, the handshake
    # window stands long so no reap can thin them, and the
    # population is judged standing (connected, nothing
    # readable, no close) before the 65th is tried. The
    # refusal itself is part of the premise's proof, not a
    # hope beside it: the accept drains the backlog in
    # order and carries its count through the drain, so a
    # table short of 64 admits the next and answers its
    # upgrade - a short population reds here, it cannot
    # pass vacuously. The counted and logged half is judged
    # at the accept table in this process, the t/1177 shape,
    # because the count lives in the serving thread's state
    # and its log line is a warn there; no wire cell can read
    # either, and claiming it from the wire would be gloss.
    {
        # Acceptance itself is not observable from outside -
        # the registry snapshot carries producers, never a
        # client count, and nothing readable is as true of a
        # backlog as of a client table - so the staging is
        # paced and retried, and named as that, never claimed
        # as proof of acceptance. Four at a time with half a
        # second between batches puts the listen backlog of
        # 32 about four seconds of loop stall away, where
        # eight every 0.15 seconds reached it inside one; a
        # connect that still fails or times out - the backlog
        # full under a longer stall - is retried after a pause
        # inside one overall bound, so the loop draining is
        # what admits the rest. A listener that never accepts
        # still reds the premise: the backlog holds 32, the
        # retries reach the bound, and 64 never stand. A
        # server that closes held connections reds it too, as
        # readable sockets after the settle.
        my $hold = sub {
            my ($port) = @_;
            my @held;
            my $bound = Time::HiRes::time() + 90;
            while ( @held < 64 && Time::HiRes::time() < $bound ) {
                my $sock = IO::Socket::INET->new(
                    PeerAddr => '127.0.0.1', PeerPort => $port,
                    Proto => 'tcp', Timeout => 3,
                );
                if ( !$sock ) {
                    Time::HiRes::sleep(1);
                    next;
                }
                push @held, $sock;
                Time::HiRes::sleep(0.5) if @held % 4 == 0 && @held < 64;
            }
            # The settle: slices for the loop to accept the
            # last batch, then a full second in which any close
            # may show itself readable, not an instant sample.
            Time::HiRes::sleep(2);
            my @readable = @held ? IO::Select->new(@held)->can_read(1) : ();
            return ( \@held, scalar @readable );
        };

        # Counted and logged, at the accept table: a full
        # TLS handshake table standing, real connections pending
        # on a real listener, the product's own accept run
        # over them. The records are the table, named as that
        # - the wire arm below is where 64 real held clients
        # are judged; this arm reads what only the state and
        # the log can say. Two refusals, because the log is
        # throttled (the first, then every 64th): the count
        # must move where the log line lawfully does not.
        {
            my $listen = IO::Socket::INET->new(
                LocalAddr => '127.0.0.1', LocalPort => 0,
                Listen => 32, ReuseAddr => 1 );
            my @handles;
            my $state = { clients => {}, producers => {},
                listener => $listen, handshake_refusals => 0 };
            if ($listen) {
                $listen->blocking(0);
                for ( 1 .. 64 ) {
                    open my $fh, '<', File::Spec->devnull or last;
                    push @handles, $fh;
                    $state->{clients}{ fileno $fh } =
                      { sock => $fh, fd => fileno $fh, phase => 'handshake' };
                }
            }
            my $pending = sub {
                my $peer = $listen && IO::Socket::INET->new(
                    PeerAddr => '127.0.0.1', PeerPort => $listen->sockport,
                    Proto => 'tcp', Timeout => 5 );
                my $seen = $peer
                  && IO::Select->new($listen)->can_read(5) ? 1 : 0;
                return ( $peer, $seen );
            };
            my ( $peer, $seen ) = $pending->();
            ok( $listen && keys %{ $state->{clients} } == 64 && $seen,
                'premise: a full 64 handshake table standing, one real connection pending' )
              or diag scalar( keys %{ $state->{clients} } ) . ' standing';
            my @warned;
            {
                local $SIG{__WARN__} = sub { push @warned, $_[0] };
                Developer::Dashboard::WebSocket::_accept_clients( { ssl => 1 }, $state )
                  if $seen;
            }
            ok( $state->{handshake_refusals} == 1
                  && keys %{ $state->{clients} } == 64
                  && grep( { /refused at accept.*handshake cap of 64.*count 1/s } @warned ),
                'issue 547: the refusal past the TLS cap is counted once, logged naming the cap and its count, and the table stands at 64' )
              or diag "refusals $state->{handshake_refusals}, warned: @warned";
            close $peer if $peer;
            ( $peer, $seen ) = $pending->();
            {
                local $SIG{__WARN__} = sub { push @warned, $_[0] };
                Developer::Dashboard::WebSocket::_accept_clients( { ssl => 1 }, $state )
                  if $seen;
            }
            ok( $seen && $state->{handshake_refusals} == 2
                  && keys %{ $state->{clients} } == 64,
                'issue 547: a second TLS refusal is counted too, past the throttled log, never silent in the account' )
              or diag "refusals $state->{handshake_refusals}";
            close $peer if $peer;
            close $listen if $listen;
            close $_ for @handles;
        }

        my ( $plain_server, $plain_port, $plain_ok ) =
          _start_on( handshake_seconds => 600 );
        # The lawful client first, open before the table
        # fills. Plain admission remains unchanged: the
        # existing 64 pending-handshake cap refuses the next.
        my ( $lawful, $lawful_status ) =
          $plain_ok ? _plain_handshake( $plain_port, 20 ) : ();
        my ( $held, $readable ) = $hold->($plain_port);
        ok( $plain_ok && ( $lawful_status // '' ) =~ m{^HTTP/1\.1 101}
              && @{$held} == 64 && $readable == 0,
            'premise: one lawful client open and 64 silent plain handshake connections held, none closed' )
          or diag scalar( @{$held} ) . " held, $readable readable, lawful "
          . ( $lawful_status // 'none' );
        # Twenty seconds, this file's own read: a loop working
        # through 64 held sockets on a loaded leg is slow, not
        # starved, and the shared probe's fixed five could not
        # tell the two apart. Plain mode keeps the previous
        # admission behaviour and refuses at the 64 cap.
        my ( $sock, $status, $raw, $refused_closed ) =
          _plain_handshake( $plain_port, 20 );
        ok( $sock && $refused_closed && ( $raw // '' ) !~ m{HTTP/1\.1 101},
            'issue 547: the 65th plain handshake client is refused at the existing cap' )
          or diag 'closed ' . ( $refused_closed // 0 ) . ', bytes: ' . ( $raw // '' );
        close $sock if $sock;

        # Lawful still works through the refusal: a ping with
        # this cell's own payload, its pong read back exact.
        # Liveness beats and any standing text may stand in
        # front of it, so frames are read to the pong inside
        # one bound, never one frame assumed.
        my $pong = '';
        if ($lawful) {
            Local::WebSocketProbe::ws_send_frame( $lawful,
                opcode => 9, payload => 'cap547' );
            my $bound = Time::HiRes::time() + 20;
            while ( Time::HiRes::time() < $bound && $pong ne 'cap547' ) {
                my $left = $bound - Time::HiRes::time();
                my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame(
                    $lawful, $left < 1 ? 1 : int $left );
                last if !defined $opcode;
                $pong = $payload if $opcode == 10;
            }
        }
        is( $pong, 'cap547',
            'issue 547: the lawful open client still answers through the full table, ping for pong exact' );

        # The slot returns. One held client closes; the loop
        # must read that end of file before the slot is free,
        # and a connect accepted in the same slice ahead of
        # the read is lawfully refused - so the client retries
        # inside one bound, which is its own backed-off road
        # back, and only a 101 with the other 63 still held
        # greens. A slot leaked for good refuses every retry
        # and reds at the bound.
        close shift @{$held};
        my ( $next, $next_status ) = ( undef, '' );
        my $slot_bound = Time::HiRes::time() + 60;
        while ( Time::HiRes::time() < $slot_bound ) {
            my ( $try, $try_status ) = _plain_handshake( $plain_port, 10 );
            if ( ( $try_status // '' ) =~ m{^HTTP/1\.1 101} ) {
                ( $next, $next_status ) = ( $try, $try_status );
                last;
            }
            close $try if $try;
            Time::HiRes::sleep(0.25);
        }
        my @still = @{$held} ? IO::Select->new( @{$held} )->can_read(0.5) : ();
        ok( ( $next_status // '' ) =~ m{^HTTP/1\.1 101}
              && @{$held} == 63 && !@still,
            'issue 547: a held client closing leaves plain admission available, the next client gets its 101, the other 63 stand' )
          or diag 'next ' . ( $next_status || 'none' ) . ', '
          . scalar( @{$held} ) . ' held, ' . scalar(@still) . ' readable';
        close $next if $next;
        close $lawful if $lawful;
        close $_ for @{$held};
        Time::HiRes::sleep(0.2);
        eval { $plain_server->stop };

        my ( $cap_server, $cap_port, $cap_ok ) =
          _start_on( ssl => 1, handshake_seconds => 600 );
        ( $held, $readable ) = $hold->($cap_port);
        ok( $cap_ok && @{$held} == 64 && $readable == 0,
            'premise: 64 silent TLS-phase connections stand held, none closed' )
          or diag scalar( @{$held} ) . " held, $readable readable";
        my $extra = IO::Socket::INET->new(
            PeerAddr => '127.0.0.1', PeerPort => $cap_port,
            Proto => 'tcp', Timeout => 10,
        );
        my $closed = 0;
        if ($extra) {
            # Twenty seconds for the close: the accept that
            # refuses it waits behind the same slices the held
            # 64 cost, and five red a cap that was standing.
            # A connection admitted and held still reds here.
            my $deadline = Time::HiRes::time() + 20;
            while ( Time::HiRes::time() < $deadline ) {
                if ( IO::Select->new($extra)->can_read(0.2) ) {
                    my $buffer = '';
                    my $n = sysread( $extra, $buffer, 4096 );
                    $closed = 1 if !defined $n || $n == 0;
                    last;
                }
            }
        }
        ok( $extra && $closed,
            'issue 547: the 65th TLS-phase connection is closed at accept' );
        close $extra if $extra;
        close $_ for @{$held};
        Time::HiRes::sleep(0.2);
        eval { $cap_server->stop };
    }

    # Finding 5: a worker that retires for good - the loop
    # forced out, its recovery refusing the rotated pair
    # three times running, the supervisor leaving - left the
    # object reporting itself running, so start() answered
    # true for ever and nothing served again. A start() after
    # the retirement is a restart: it proves the pair now
    # standing and serves it on the same fixed port. The
    # ws-force-exit seam is the t/1082 pattern; serving is
    # observed down before the seam is lifted, so the poll
    # cannot race a loop that never left, and the poll bound
    # carries the supervisor's own retries inside it.
    {
        my $dir = tempdir( CLEANUP => 1 );
        my ( $cert, $key ) = _make_pair( $dir, 'issue547-worker-a' );
        my ( $b_cert, $b_key ) = _make_pair( $dir, 'issue547-worker-b' );
        my $fp_a = _cert_fingerprint($cert);
        my $fp_b = _cert_fingerprint($b_cert);
        ok( $fp_a ne '' && $fp_b ne '' && $fp_a ne $fp_b,
            'premise: pairs A and B are two certificates, by fingerprint' );
        my ( $server, $port, $ok ) = _start_on(
            ssl => 1, ssl_cert_file => $cert, ssl_key_file => $key );
        my ( $sock, $status ) = $ok ? _tls_handshake($port) : ();
        is( $sock ? ( $sock->get_fingerprint('sha256') // '' ) : '', $fp_a,
            'premise: the worker serves pair A' );
        close $sock if $sock;

        $lay->( $cert, $slurp->($b_cert) );
        $lay->( $key,  $slurp->($b_key) );
        my $seam = File::Spec->catfile( $paths->sessions_root, 'ws-force-exit' );
        open my $sfh, '>', $seam or die "place the exit seam: $!";
        print {$sfh} "force exit\n";
        close $sfh;
        # The seam stands until down is shown twice running,
        # never on one unanswered probe. The loop meets the
        # seam only at a slice boundary, so a loop stalled
        # inside a slice under load failed the old one second
        # probe while still serving A - and the seam was then
        # unlinked before that slice ever ended, the worker
        # served A for good, and three cells red on staging.
        # Each probe here may spend three seconds on TLS and
        # three on the upgrade, the two stand a second apart,
        # and any 101 resets the count: the seam is lifted
        # only after about seven seconds of nothing completing
        # with it placed the whole while, so a stall that ends
        # inside that span meets the seam and leaves. The
        # listener handle the object holds means connects land
        # in a backlog rather than being refused, so refused
        # is not evidence on offer; unanswered, twice, is.
        my $down     = 0;
        my $quiet    = 0;
        my $deadline = Time::HiRes::time() + 60;
        while ( Time::HiRes::time() < $deadline && !$down ) {
            my ( $probe, $probe_status ) = _tls_handshake( $port, 3 );
            $quiet = ( $probe_status // '' ) =~ m{^HTTP/1\.1 101} ? 0 : $quiet + 1;
            $down  = 1 if $quiet >= 2;
            close $probe if $probe;
            Time::HiRes::sleep(1) if !$down;
        }
        unlink $seam;
        ok( $down,
            'premise: with the seam placed and the pair rotated, wss stops completing' );

        my ( $served_status, $served_fp, $last_error ) = ( '', '', '' );
        $deadline = Time::HiRes::time() + 60;
        while ( Time::HiRes::time() < $deadline ) {
            my $started = eval { $server->start; 1 };
            $last_error = $@ // '' if !$started;
            my ( $probe, $probe_status ) = _tls_handshake( $port, 2 );
            if ( ( $probe_status // '' ) =~ m{^HTTP/1\.1 101} ) {
                $served_status = $probe_status;
                $served_fp = $probe->get_fingerprint('sha256') // '';
            }
            close $probe if $probe;
            last if $served_fp eq $fp_b;
            Time::HiRes::sleep(0.25);
        }
        like( $served_status, qr{^HTTP/1\.1 101},
            'issue 547: start() after the worker retired serves wss again inside the bound' )
          or diag "last start error: $last_error";
        is( $served_fp, $fp_b,
            'issue 547: and the pair served is the rotated pair B, proved at that start' );
        is( $server->port, $port,
            'issue 547: on the same fixed port' );
        eval { $server->stop };
    }

    # Loop-back 11 (CodeRabbit, PR 557): a retirement whose
    # teardown was never proven. The clean control above
    # leaves through the force-exit seam; here the serving
    # loop itself throws - _select_ready redefined before
    # start, wrapping the original, dying one-shot when its
    # flag file stands (the seam precedents in this file) -
    # and the recovery then refuses the rotated pair's digest
    # three times running and retires. No live producer is
    # needed to stage the unconfirmed teardown: the loop
    # throw itself is reported "not proven stopped" on the
    # generation's stop channel, whatever producers stood.
    # Today start() meets the retirement, clears running and
    # the producer map without ever reading that channel, a
    # restart replaces the channel whole, and stop() answers
    # clean over a teardown nobody proved - and where the
    # restart's certificate proof fails instead, stop() still
    # answers 1. The invariant, never the mechanism: either
    # start() dies naming the unconfirmed teardown, or the
    # restart serves pair B and the stop() after it dies
    # naming what was not proven stopped. Success with a
    # clean unnamed stop is the fault, in both arms. These
    # servers stand outside @servers on purpose: a retained
    # stop error is the verdict being judged, and the inline
    # teardown at the end of this file must not die over it.
    {
        my $flag_dir = tempdir( CLEANUP => 1 );
        my $throw_flag = File::Spec->catfile( $flag_dir, 'throw-in-loop' );
        my $real_select = \&Developer::Dashboard::WebSocket::_select_ready;
        {
            no warnings qw(redefine once);
            *Developer::Dashboard::WebSocket::_select_ready = sub {
                if ( -e $throw_flag ) {
                    unlink $throw_flag;
                    die "issue547 staged serving loop explosion\n";
                }
                return $real_select->(@_);
            };
        }
        my $unconfirmed =
          qr/not proven stopped|did not stop cleanly|unconfirmed|teardown/i;
        my $retire = sub {
            my ($mode) = @_;
            my $dir = tempdir( CLEANUP => 1 );
            my ( $cert, $key ) = _make_pair( $dir, "issue547-thrown-a-$mode" );
            my ( $b_cert, $b_key ) = _make_pair( $dir, "issue547-thrown-b-$mode" );
            my $fp_a = _cert_fingerprint($cert);
            my $fp_b = _cert_fingerprint($b_cert);
            my $port = Local::WebSocketProbe::free_port();
            Local::WebSocketProbe::set_web_config( $config,
                { websocket_port => $port } );
            my $server = Developer::Dashboard::WebSocket->new(
                paths => $paths, ssl => 1, setup_seconds => 30,
                ssl_cert_file => $cert, ssl_key_file => $key );
            my $started = eval { $server->start; 1 };
            my ( $sock, $status ) = $started ? _tls_handshake($port) : ();
            my $served_a = $sock
              && ( $status // '' ) =~ m{^HTTP/1\.1 101}
              && ( $sock->get_fingerprint('sha256') // '' ) eq $fp_a;
            close $sock if $sock;
            $lay->( $cert, $slurp->($b_cert) );
            $lay->( $key,  $slurp->($b_key) );
            $lay->( $throw_flag, "throw\n" );
            my $bound = Time::HiRes::time() + 30;
            Time::HiRes::sleep(0.05)
              while -e $throw_flag && Time::HiRes::time() < $bound;
            my $threw = !-e $throw_flag ? 1 : 0;
            if ( $mode eq 'certfail' ) {
                my ( undef, $c_key ) = _make_pair( $dir, 'issue547-thrown-c' );
                $lay->( $key, $slurp->($c_key) );
            }
            my ( $start_died, $start_error, $served_b ) = ( 0, '', 0 );
            my $start_calls = 0;
            $bound = Time::HiRes::time() + 90;
            while ( Time::HiRes::time() < $bound ) {
                $start_calls++;
                my $lived = eval { $server->start; 1 };
                if ( !$lived ) {
                    $start_died  = 1;
                    $start_error = $@ // '';
                    last;
                }
                if ( $mode eq 'restart' ) {
                    my ( $probe, $probe_status ) = _tls_handshake( $port, 2 );
                    $served_b = 1
                      if $probe
                      && ( $probe_status // '' ) =~ m{^HTTP/1\.1 101}
                      && ( $probe->get_fingerprint('sha256') // '' ) eq $fp_b;
                    close $probe if $probe;
                    last if $served_b;
                }
                Time::HiRes::sleep(0.25);
            }
            my $running_before_stop = $server->{running} ? 1 : 0;
            my $stop_lived = eval { $server->stop; 1 };
            my $stop_error = $@ // '';
            my ($retired_queued) =
              Developer::Dashboard::GoRoutine::_eng_chan_snapshot(
                $server->{chan_retired} );
            eval { $server->stop };
            return {
                served_a => $served_a, threw => $threw,
                start_died => $start_died, start_error => $start_error,
                served_b => $served_b,
                start_calls => $start_calls,
                running_before_stop => $running_before_stop,
                stop_lived => $stop_lived ? 1 : 0, stop_error => $stop_error,
                retired_queued => $retired_queued,
            };
        };

        my $arm = $retire->('restart');
        ok( $arm->{served_a},
            'premise: the worker serves pair A before the loop throws' );
        ok( $arm->{threw} && ( $arm->{start_died} || $arm->{served_b} ),
            'premise: the loop threw one-shot, recovery refused the rotated digest and retired, and start-before-stop reached a verdict inside the bound' )
          or diag "start [$arm->{start_error}]";
        ok( ( $arm->{start_died} && $arm->{start_error} =~ $unconfirmed )
              || ( $arm->{served_b} && !$arm->{stop_lived}
                && $arm->{stop_error} =~ /not proven stopped/i ),
            'issue 547: an unconfirmed teardown is never lost - start dies naming it, or the restart serves pair B and stop dies naming what was not proven stopped, never success with a clean unnamed stop' )
          or diag "start_died=$arm->{start_died} [$arm->{start_error}], "
          . "served_b=$arm->{served_b}, "
          . "retired_queued=$arm->{retired_queued}, "
          . "stop_lived=$arm->{stop_lived} [$arm->{stop_error}]";

        $arm = $retire->('certfail');
        ok( $arm->{served_a} && $arm->{threw},
            'premise: the second worker serves pair A and its loop throws, the pair then mismatched' );
        ok( $arm->{start_died},
            'issue 547: start-before-stop over the mismatched pair dies inside the bound' )
          or diag "start_died=$arm->{start_died} [$arm->{start_error}], "
          . "served_b=$arm->{served_b}, calls=$arm->{start_calls}, "
          . "running=$arm->{running_before_stop}, retired_queued=$arm->{retired_queued}, "
          . "stop_lived=$arm->{stop_lived} [$arm->{stop_error}]";
        ok( !$arm->{stop_lived} && $arm->{stop_error} =~ $unconfirmed,
            'issue 547: and stop still dies naming the unconfirmed teardown behind that failed start, never 1' )
          or diag "start [$arm->{start_error}], stop_lived=$arm->{stop_lived} [$arm->{stop_error}]";

        no warnings qw(redefine once);
        *Developer::Dashboard::WebSocket::_select_ready = $real_select;
    }
}

# The page, staged real: the dashboard page as the product
# renders it, run in jsdom with the real bridge library and
# a scripted socket, the disconnected surface read from
# the document itself. jsdom staging follows t/1124:
# DD_JSDOM_NODE_MODULES, or node_modules beside the root.
{
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::PageStore;
    require Developer::Dashboard::SessionStore;
    require Developer::Dashboard::Web::App;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $app   = Developer::Dashboard::Web::App->new(
        auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
        config   => $config,
        pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
    );
    my $r = $app->handle(
        path => '/', remote_addr => '127.0.0.1',
        headers => { host => '127.0.0.1' },
    );
    my $body = $r->[2];
    if ( ref $body eq 'HASH' && ref $body->{stream} eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    ok( $r->[0] == 200 && length( $body // '' ) > 0,
        'premise: the real dashboard page serves through the product road' );

    my $modules = $ENV{DD_JSDOM_NODE_MODULES};
    if ( !$modules ) {
        my $repo_modules = File::Spec->catfile( $Bin, '..', 'node_modules' );
        $modules = $repo_modules
          if -d File::Spec->catfile( $repo_modules, 'jsdom' );
    }
  SKIP: {
        # The direct resolver, and its path kept: the driver
        # is spawned natively, so on Windows an extensionless
        # shim is no executable, and a bare name would be
        # searched again by whoever launched it.
        my $node = command_in_path_direct('node');
        skip 'node and the jsdom staging (DD_JSDOM_NODE_MODULES, the t/1124 pattern), named prerequisites for the DOM cells, are not available on this leg', 6
          if !$node || !$modules;
        my $dir       = tempdir( CLEANUP => 1 );
        my $page_file = File::Spec->catfile( $dir, 'page.html' );
        open my $fh, '>', $page_file or die $!;
        print {$fh} $body;
        close $fh;
        my $root   = Local::WebSocketProbe::repo_root();
        my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-dom-driver.js' );
        my $lib    = File::Spec->catfile( $root, 'share', 'public', 'js', 'websocket.js' );
        my $out;
        {
            local $ENV{NODE_PATH} = $modules;
            my $status;
            ( $out, $status ) = _run_node( $node, $driver, $page_file, $lib );
            diag _issue547_node_failure_diagnostic( 'DOM', $status, $out )
              if !defined $status || $status != 0;
        }
        $out //= '';
        my ($line) = $out =~ /^OBS (\{.*\})$/m;
        my $obs = $line ? eval { $JSON->decode($line) } : undef;
        ok( $obs, 'premise: the DOM driver ran the real page' ) or diag $out;
        $obs ||= {};
        like( $obs->{endpoint} // '', qr{^wss://},
            'premise: the page itself constructed a wss socket' );
        ok( $obs->{afterFailure} && $obs->{afterFailure}{exists},
            'issue 547: the bridge-disconnected element stands in the real DOM' );
        ok( $obs->{visibleAfterFailure},
            'issue 547: a failed socket shows it, visible with text' )
          or diag $JSON->encode( $obs->{afterFailure} // {} );
        ok( $obs->{afterOpen} && $obs->{afterOpen}{exists}
              && !$obs->{visibleAfterOpen},
            'issue 547: a successful open clears it again' )
          or diag $JSON->encode( $obs->{afterOpen} // {} );
        ok( $obs->{afterClosed} && $obs->{afterClosed}{exists}
              && !$obs->{visibleAfterClosed},
            'issue 547: an explicit close clears the reconnect notice' )
          or diag $JSON->encode( $obs->{afterClosed} // {} );
    }
}

# The bridge backoff, as behaviour over captured timers.
SKIP: {
    my $node = command_in_path_direct('node');
    skip 'node, named prerequisite for the bridge behaviour cells, is not available on this leg', 18 if !$node;
    my $root   = Local::WebSocketProbe::repo_root();
    my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-backoff-driver.js' );
    my $lib    = File::Spec->catfile( $root, 'share', 'public', 'js', 'websocket.js' );
    my ( $out, $status ) = _run_node( $node, $driver, $lib );
    diag _issue547_node_failure_diagnostic( 'backoff', $status, $out )
      if !defined $status || $status != 0;
    $out //= '';
    my ($line) = $out =~ /^OBS (\{.*\})$/m;
    my $obs = $line ? eval { $JSON->decode($line) } : undef;
    ok( $obs, 'premise: the backoff driver reported' ) or diag $out;
    $obs ||= {};
    is( $obs->{endpoint} // '', 'wss://127.0.0.1:7531',
        'premise: an HTTPS page derives the wss endpoint' );
    is_deeply(
        $obs->{delays} // [],
        [ 1000, 2000, 4000, 8000, 16000, 30000, 30000, 30000 ],
        'issue 547: reconnect delays double from one second and cap at thirty, never flat' );
    ok( ( grep { $_ eq 'disconnected' } @{ $obs->{statesAfterFailures} // [] } ) >= 1,
        'issue 547: a failed connection fires the named disconnected state' );
    is( $obs->{resetDelay} // 0, 1000,
        'issue 547: a successful open resets the delay to the first step' );
    is( $obs->{errorCloseTimers} // -1, 1,
        'issue 547: error followed by close arms one reconnect timer, never two' );
    is( $obs->{errorCloseDelay} // 0, 2000,
        'issue 547: and the delay steps once, not twice for one failure' );
    is_deeply( $obs->{lateDownReplay} // [],
        [ 'disconnected', 'reconnecting' ],
        'issue 547: a handler registered late, while the bridge stands down, is told disconnected first' );
    is_deeply( $obs->{lateOpenReplay} // [],
        [ 'reconnected' ],
        'issue 547: after a successful open a late handler hears the standing state alone, no stale disconnected' );
    is_deeply( $obs->{lateClosedReplay} // ['unreported'],
        [],
        'issue 547: after a user close a late handler hears nothing until the next state' );
    # CodeRabbit, PR 557: A closes the library inside its
    # disconnected callback, B stands after A. Closed is the
    # last word B hears - the superseded outer dispatch may
    # not deliver disconnected behind it.
    is_deeply( $obs->{supersededA} // [],
        [ 'close', 'disconnected', 'closed' ],
        'issue 547: the handler that closes on disconnected hears it, then closed' );
    is_deeply( $obs->{supersededB} // [],
        [ 'close', 'closed' ],
        'issue 547: a later handler ends closed, never a stale disconnected behind the close' );
    ok( ( $obs->{supersededTimers} // -1 ) == 0
          && !@{ $obs->{supersededLate} // ['unreported'] },
        'issue 547: and no retry stands armed, a late handler hears nothing' );
    # CodeRabbit, PR 557: A calls close() again inside its
    # closed callback. A repeated close changes no session,
    # so B behind it - the page handler's place - must still
    # hear closed, or the notice stands over a stopped bridge.
    is_deeply( $obs->{repeatA} // [], ['closed'],
        'issue 547: the handler that closes again on closed hears closed once' );
    is_deeply( $obs->{repeatB} // [], ['closed'],
        'issue 547: a later handler still hears closed - a repeated close invalidates nothing' );
    ok( ( $obs->{repeatTimers} // -1 ) == 0
          && !@{ $obs->{repeatLate} // ['unreported'] },
        'issue 547: and no retry stands, a late handler hears nothing' );
    is( $obs->{postCloseCommandOutcome} // 'missing', 'connection',
        'issue 547: a repeated close settles a command queued after the first close' );
    ok( ( $obs->{constructions} // 0 ) >= 9,
        'guard: the bridge keeps trying inside the cap, it does not give up' );
}

# A TLS handshake that consumes its entire budget is still a
# failed TLS handshake and must appear in the same counter as
# a terminal TLS error, before its socket is dropped.
{
    my $client = {
        fd => 4811, phase => 'tls', accepted_at => 10,
        subs => {}, sock => undef,
    };
    my $state = {
        clients => { 4811 => $client },
        producers => {}, tls_failures => 0,
    };
    my $warning = '';
    {
        no warnings qw(redefine prototype once);
        local *Developer::Dashboard::WebSocket::_monotonic_now = sub { return 20 };
        local $SIG{__WARN__} = sub { $warning .= join '', @_ };
        Developer::Dashboard::WebSocket::_reap_handshakes(
            { handshake_seconds => 5 }, $state );
    }
    is( $state->{tls_failures}, 1,
        'issue 547: an expired TLS handshake increments TLS failure accounting' );
    ok( !exists $state->{clients}{4811},
        'issue 547: the timed-out TLS handshake is removed from the client table' );
    like( $warning, qr/a TLS handshake timed out and the connection was dropped \(count 1\)/,
        'issue 547: the timed-out TLS handshake is logged as a failure' );
}

# Criterion 3, the real background roads (Ryan, 20 Dec
# 2026: in 547, no weakening, no new ticket, pinned red
# first). An expired certificate in background: the start
# fails NAMING IT, nothing plain, no state record claiming
# running. Today the child dies naming the certificate into
# its own stderr log and the parent's exhaustion death names
# the child pid and status (Windows) or those and the log
# paths (POSIX), never the certificate - so the naming cell
# on each road is designed red until the product fix, and
# every other cell here is the guard that stops a fix buying
# the name with a plain serve or a lying record. No seam: a
# staged spawn writing the log itself could red a correct
# fix that detects the real child's death and green one that
# only reads a log no child wrote, so the start staged is
# RuntimeManager's own background start_web, whole, at its
# own budgets - no poll override, because a shortened budget
# could red a correct fix on a leg whose child had not died
# yet. That makes the expired arm as slow as the product's
# refusal is (the 300 polls on POSIX, the 33 second wall on
# Windows); the slowness is the product's fact, not staging
# to trim. Each road is judged only on its own platform and
# skips by name on the other, never a pass: the Windows road is
# not run by this workflow, whose Windows job builds only. The valid control
# runs on the same ports behind the expired arm, so a start
# that could never stage in this fixture reds the control
# instead of passing the refusal vacuously; on Windows it
# also carries the slow SSL child inside the 33 seconds, the
# criterion 2 fact named at the head of this file, judged
# here as a control and never loosened into a hope.
#
# The naming judge, structural. The death must carry the
# certificate path itself (either separator form, since the
# child and the parent may spell it differently on Windows),
# and that path must stand in the very clause that judges it,
# with expired as the predicate of that certificate - never
# words merely sharing the output (Ryan, 20 Dec 2026, on
# Sana's pin attacks, rounds 1 to 3). The pair staged is
# expired, so that is the only reason class, in the shapes a
# relayed death can honestly take: certificate [at] CERTPATH
# [has/is] expired, expired certificate [at] CERTPATH,
# certificate expired: CERTPATH, and expiry passed bound the
# same way. So unusable, invalid, unreadable, could not be
# checked, not yet valid, a bare expiry noun (a future date,
# tomorrow, not reached, a hypothetical passes), an expiry
# belonging to another subject across a comma, semicolon,
# sentence, line, colon, dash, parenthesis, and or slash, a
# path standing in a different clause from the expiry, and a
# file called expired-certificate all red: every other path
# token, a bare slash included, becomes a clause boundary
# rather than vanishing and joining its neighbours. A kept
# refusal guard covers what adjacency alone cannot, and its
# context side is a whitelist, never a synonym list (Ryan,
# 20 Dec 2026, loop-back 5: a blacklist finds the next word
# every round, likely and suspected being the most plausible
# lazy fix of all). After a recognised failure wrapper (could
# not start, child died, unable to start and their kin) is
# stripped phrase only, the clause context before the noun
# phrase may carry only an article, the product's own nouns
# and status (Dashboard, SSL, TLS, websocket, web, server,
# service, companion, child, exited, status, a pid, a
# host:port), because, and an error or fatal label, the
# websocket death sentinel and an OpenSSL verify error
# included; anything else reds, so no, not, if, whether,
# possible, check, previous, likely, suspected, probably,
# hint, tip, example, a common cause, reasons include and
# every word nobody has thought of yet all red by not being
# on the list, and a separator never resets that context.
# Uncertainty behind the shape (probably, suspected and kin)
# and a denial hard behind it or in the following segment
# (expired? no, actually no, but not really, which is false, a
# correction that it has not) red too. The clause-separated
# list form, clause-identical to lawful, takes one finite
# whole-output guard for its own markers only: common or
# possible causes, reasons include, troubleshooting, cause
# unknown or unknown cause in any clause reds the cell, and
# several reasons joins that finite marker class. A clause
# separator never resets the frame either (loop-back 6):
# if, whether, when, unless, either, or, previous or stale
# anywhere in the shape's sentence before it reds, a frame
# word behind it in its own clause or opening the next clause
# of the same sentence reds (expired or the port is busy,
# expired; or bad config, expired, for example), and a shape
# clause that is only a bullet or a list number reds. Or is
# not judged clauses later in the sentence, on evidence: the
# product's own death ends its remedy with remove the pair,
# or replace them with a valid pair, so an or anywhere behind
# would red the verbatim relay a correct fix must green. The
# path's right boundary is end, space, quote, paren, clause
# punctuation or a sentence dot only, so CERTPATH.bak, -old,
# ~, +old, @2026, #old and %20old name a different file and
# red, while a sentence final CERTPATH. still greens. Two
# contrived shapes stand bounded out in writing, not chased:
# a denial two segments on, and stale in the following
# segment; the hostile read verifies real certificate
# detection in code, which is the gate that matters. The product's own strings - the web child's
# certificate CERTPATH has expired, the websocket sentinel
# relay, and the doctor's certificate at CERTPATH expired N
# day(s) ago - all green, and a wrapper naming the failure
# first (unable to start, because, a colon) greens with them.
# Pid, status and log paths alone red. Only the output
# returned to the caller is judged, never a log file the
# caller was pointed at.
sub _ac3_failure_names_certificate {
    my ( $output, $cert_file ) = @_;
    return 0 if !defined $output || $output eq '' || !defined $cert_file;
    my %forms;
    $forms{$cert_file} = 1;
    ( my $forward = $cert_file ) =~ s{\\}{/}g;
    ( my $back    = $cert_file ) =~ s{/}{\\}g;
    $forms{$forward} = 1;
    $forms{$back}    = 1;
    return 0 if !grep { index( $output, $_ ) >= 0 } keys %forms;
    my $text = $output;
    $text =~ s/\Q$_\E/CERTPATH/g for keys %forms;
    return 0
      if $text
      =~ /\b(?:common|possible)\s+causes?\b|\breasons\s+include\b|\btroubleshooting\b|\bcause\s+unknown\b|\bunknown\s+cause\b|\bseveral\s+reasons\b/i;
    $text =~ s{\S*[/\\]\S*}{ ; }g;
    my $path = qr/\(?["']?CERTPATH(?=\z|\s|["'](?=\z|[\s.,;:!?\)\]])|[\)\]](?=\z|[\s.,;:!?])|[,;]|\.(?=\s|\z)|[:!?](?=\s|\z))["']?\)?/;
    my $atpath = qr/(?:at\s+)?$path/;
    my $aux    = qr/(?:(?:has\s+been|had\s+been|has|is|was|had)\s+)?(?:(?:now|already)\s+)?/;
    my $join   = qr/(?:\s+|\s*:\s*)/;
    my @shapes = (
        qr/(?<![-\w])certificate(?:\s+file)?$join$atpath\s*(?:[:\-]\s*)?${aux}expired\b/i,
        qr/(?<![-\w])expired\s+(?:(?:ssl|tls|dashboard|websocket)\s+)*certificate$join$atpath(?!\w)/i,
        qr/(?<![-\w])certificate\s+${aux}expired\s*[:\-]?\s*$atpath(?!\w)/i,
        qr/(?<![-\w])certificate$join$atpath\s*(?:[:\-]\s*)?expiry\s+(?:date\s+)?(?:(?:has|is|was)\s+)?passed\b/i,
        qr/(?<![-\w])expiry\s+(?:date\s+)?of\s+(?:the\s+)?certificate$join$atpath\s+(?:(?:has|is|was)\s+)?passed\b/i,
        qr/(?<![-\w])certificate\s+expiry\s+(?:date\s+)?(?:has\s+)?passed\s*[:\-]?\s*$atpath(?!\w)/i,
        qr/(?<![-\w])expiry\s+(?:has\s+)?passed\s+for\s+(?:the\s+)?certificate$join$atpath(?!\w)/i,
        qr/$path\s*(?:[:\-]\s*)?certificate\s+${aux}expired\b/i,
    );
    my $spans = sub {
        my ($delimiter) = @_;
        my @spans;
        my $start = 0;
        while ( $text =~ /$delimiter/g ) {
            push @spans, [ $start, $-[0] ];
            $start = $+[0];
        }
        push @spans, [ $start, length $text ];
        return @spans;
    };
    my @clause_spans   = $spans->(qr/[;,\n]|\.(?=\s|\z)/);
    my @sentence_spans = $spans->(qr/[\n]|\.(?=\s|\z)/);
    my @clauses =
      map { substr( $text, $_->[0], $_->[1] - $_->[0] ) } @clause_spans;
    for my $index ( 0 .. $#clauses ) {
        my $clause    = $clauses[$index];
        my $following = $index < $#clauses ? $clauses[ $index + 1 ] : '';
        for my $shape (@shapes) {
            while ( $clause =~ /$shape/g ) {
                my $context = substr( $clause, 0, $-[0] );
                my $behind  = substr( $clause, $+[0] );
                my $at      = $clause_spans[$index][0] + $-[0];
                my ($sentence) =
                  grep { $_->[0] <= $at && $at <= $_->[1] } @sentence_spans;
                next
                  if $sentence
                  && substr( $text, $sentence->[0], $at - $sentence->[0] )
                  =~ /\b(?:if|whether|when|unless|either|or|previous|stale)\b/i;
                next
                  if $behind
                  =~ /\b(?:if|whether|when|unless|either|or)\b/i
                  || $behind =~ /^\s+(?:is|was)\s+(?:one|among)\b/i
                  || $behind =~ /\bfor\s+example\b/i;
                next
                  if $sentence
                  && $index < $#clauses
                  && $clause_spans[ $index + 1 ][0] <= $sentence->[1]
                  && $following
                  =~ /^\s*(?:or|either|if|whether|when|unless|for\s+example)\b/i;
                next
                  if substr( $text, 0, $at )
                  =~ /(?:\A|[;,\n])\s*(?:[-*]|\d{1,2}\s*[.)]?)\s+(?:(?:the|a|an)\s+)?\z/;
                $context
                  =~ s/\b(?:could\s+not|couldn't|cannot|can't|did\s+not|does\s+not|has\s+not|unable|failed|refused|refusing)(?:\s+to)?\s+(?:start|started|launch|spawn|run|be\s+started)\b/ /gi;
                $context =~ s/\bchild\s+(?:died|exited|failed)\b/ /gi;
                next
                  if $context
                  =~ /\b(?:no|not|never|without|hardly|barely|scarcely|if|whether|when|once|unless|should|would|could|may|might|perhaps|maybe|possibly|possible|possibility|hypothetical|unknown|unproven|allegedly|supposedly|previous|stale|earlier)\b/i
                  || $context =~ /n't\b/i
                  || $context =~ /\bcheck\s*(?::|\z)/i
                  || $context =~ /\bcheck\s+(?:whether|if)\b/i;
                my $rest = $context;
                $rest =~ s/\bDD-WS-CERTIFICATE-DEATH\b/ /gi;
                $rest =~ s/\bverify\s+error\s*:\s*num\s*=\s*\d+\b/ /gi;
                $rest =~ s/\b(?:\d+(?:\.\d+)*|localhost)(?::\d+)?\b/ /gi;
                $rest =~ s/'s\b/ /gi;
                $rest
                  =~ s/\b(?:the|a|an|on|at|with|because|dashboard|ssl|tls|websocket|ws|web|server|service|companion|child|process|doctor|backend|listener|windows|staging|exited|died|failed|failure|error|fatal|death|status|code|pid|exit|start|started|starting|startup|spawn|launch|refusing|refused|stderr|reason|log|tail)\b/ /gi;
                next if $rest =~ /[^\s:\-\(\)\[\]=\?'"]/;
                next
                  if $behind
                  =~ /\b(?:likely|probably|suspected|suspect|possibly|perhaps|maybe|might|uncertain|unproven|seems|appears|presumably|apparently|guess|hypothetical)\b/i;
                next
                  if $behind =~ /^\s*\?/
                  || $behind =~ /^\s*(?:[:\-]\s*)?(?:actually\s+)?(?:no(?!\s+longer\b)|never|false|untrue)\b/i
                  || $behind =~ /^\s+but\s+not\s+(?:really|expired|true|at\s+all)\b/i
                  || $behind =~ /^\s*(?:[:\-]\s*)?not\s+(?:expired|true|at\s+all|the\s+case)\b/i
                  || $behind =~ /^\s*\(\s*(?:no|not|never|false)\b/i
                  || $behind =~ /^\s+(?:is|was|has|had)\s+(?:never|no\b|not\s+(?:expired|true|found|standing|present|the\b|a\b|an\b))/i
                  || $behind =~ /^\s+(?:check|checks)\s+(?:passed|ok|green)\b/i;
                next
                  if $following
                  =~ /^\s*(?:which\s+is\s+|that\s+is\s+|this\s+is\s+)?(?:false|untrue|not\s+true|wrong|allegedly|supposedly)\b/i
                  || $following =~ /^\s*(?:correction|actually|retraction)\b.*\b(?:no|not|false|never)\b/i
                  || $following
                  =~ /^\s*(?:likely|probably|suspected|possibly|perhaps|maybe|presumably|apparently)\b/i
                  || $following =~ /^\s*it\s+(?:has|is|was)\s+not\b/i
                  || $following =~ /^\s*(?:but\s+)?not\s+really\b/i;
                return 1;
            }
        }
    }
    return 0;
}

{
    require Developer::Dashboard::RuntimeManager;
    require Developer::Dashboard::FileRegistry;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $slurp = sub {
        my ($file) = @_;
        open my $fh, '<', $file or return undef;
        binmode $fh;
        local $/;
        my $bytes = <$fh>;
        close $fh;
        return $bytes;
    };
    my $lay = sub {
        my ( $file, $bytes ) = @_;
        open my $fh, '>', $file or die $!;
        binmode $fh;
        print {$fh} $bytes;
        close $fh;
    };
    # The window read back from the file standing in the
    # dashboard's place, never from what the staging meant.
    my $not_after = sub {
        my ($file) = @_;
        require IO::Socket::SSL::Utils;
        my $cert = IO::Socket::SSL::Utils::PEM_file2cert($file) or return undef;
        my $hash = eval { IO::Socket::SSL::Utils::CERT_asHash($cert) };
        return $hash ? $hash->{not_after} : undef;
    };
    my $not_before = sub {
        my ($file) = @_;
        require IO::Socket::SSL::Utils;
        my $cert = IO::Socket::SSL::Utils::PEM_file2cert($file) or return undef;
        my $hash = eval { IO::Socket::SSL::Utils::CERT_asHash($cert) };
        return $hash ? $hash->{not_before} : undef;
    };
    my $listening = sub {
        my ($port) = @_;
        return _issue547_port_is_listening($port);
    };

    my $road = sub {
        my ($label) = @_;
        # The children must find the library this process is
        # judging. An installed product and a prove -b run
        # carry it in the environment; a direct perl run of
        # this file may not, and the SSL backend spawn passes
        # no -I of its own. Put repository core paths ahead of
        # checkout-local libraries so stale local XS copies do
        # not mask the active Perl's core modules.
        local $ENV{PERL5LIB} = _fixture_child_perl5lib();
        my ( $cert_file, $key_file ) =
          Developer::Dashboard::Web::Server::get_ssl_cert_paths();
        my %valid = map { $_ => $slurp->($_) } ( $cert_file, $key_file );
        my $dir = tempdir( CLEANUP => 1 );
        my ( $old_cert, $old_key ) = _make_pair( $dir, 'identity',
            not_before => time() - 10 * 86400, not_after => time() - 86400 );
        $lay->( $cert_file, $slurp->($old_cert) );
        $lay->( $key_file,  $slurp->($old_key) );
        my $manager = Developer::Dashboard::RuntimeManager->new(
            config => $config,
            files  => $files,
            paths  => $paths,
            runner => $collector_runner,
            app_builder =>
              sub { die "no web server is built in the background parent\n" },
        );
        my $expired_at = $not_after->($cert_file);
        ok( defined $expired_at && $expired_at < time(),
            "premise: $label, the dashboard pair standing is truly expired, read back from its own file" )
          or diag 'not_after ' . ( $expired_at // 'unread' ) . ', now ' . time();
        my $ephemeral_range = _issue547_local_ephemeral_port_range();
        my ( $web_port, $ws_port ) = _issue547_pick_free_port_pair(
            sub {
                my ($options) = @_;
                _issue547_allocate_non_ephemeral_port(
                    $ephemeral_range, $listening, undef, $options->{reserved} );
            },
            $listening,
        );
        Local::WebSocketProbe::set_web_config( $config,
            { websocket_port => $ws_port, ssl_validity_days => 37 } );
        is( $manager->_configured_websocket_port, $ws_port,
            "issue 547: $label parent manager reads the exact configured WSS port" );
        ok( !$listening->($web_port) && !$listening->($ws_port),
            "premise: $label, both ports stand free before the expired start" );
        _issue547_progress("$label: expired-certificate start beginning");
        my $pid = eval {
            $manager->start_web(
                host => '127.0.0.1', port => $web_port,
                workers => 1, ssl => 1 );
        };
        my $death = $@ // '';
        _issue547_progress("$label: expired-certificate start returned");
        ok( !$pid && $death ne '',
            "issue 547 criterion 3: $label, an expired certificate fails the background start" )
          or diag "pid " . ( $pid // 'none' ) . ", death [$death]";
        ok( _ac3_failure_names_certificate( $death, $cert_file ),
            "issue 547 criterion 3: $label, the failure returned to the caller names the certificate and its expiry, not pid, status or log paths alone" )
          or diag "death [$death]";
        ok( !$listening->($web_port),
            "issue 547 criterion 3: $label, nothing serves plain on the web port behind the failure" );
        ok( !$listening->($ws_port),
            "issue 547 criterion 3: $label, nothing serves plain on the websocket port behind the failure" );
        my $state = eval { $manager->web_state };
        ok( !$state || ( $state->{status} // '' ) ne 'running',
            "issue 547 criterion 3: $label, no state record claims a running serve" )
          or diag $JSON->encode( $state // {} );
        # A start that somehow stood is stopped before the
        # control, so one red never wedges the rest of the file.
        eval { $manager->stop_web } if $pid;


        # The negative control, loop-back 7 (Sana, Ryan
        # ruling 20 Dec 2026): English enumeration ends here.
        # Any fix that detects nothing and appends an expiry
        # claim to the exhaustion death -- X, Y, or Z two
        # clauses later, a heading list, a lettered list, a
        # hint, three bare assertions, in any wording nobody
        # has thought of -- appends it on this failure too,
        # because the road, the budgets and the caller death
        # are the same and only the window fact differs. So
        # the pair is judged together: the expired arm above
        # must name the certificate expired, and this
        # not-yet-valid arm must not say expired anywhere in
        # what the caller is returned. A detecting fix (the
        # parent judges the window itself) and a relaying fix
        # (the child's own death carried up) both green: the
        # product not-yet-valid string carries no expired.
        # The window premise is therefore disjunctive and
        # load-bearing, never mechanism-dictating: either
        # the caller death itself names not yet valid, or
        # the child's stderr, written during this start
        # alone, carries that same window death behind a
        # caller exhaustion death. A start that failed for
        # some other reason entirely reds that cell instead
        # of passing the control vacuously. Bounded out in
        # writing, not chased: plain heading grammar, a
        # denial two segments on, stale following, quoted
        # or question shapes, new synonyms, a slashless
        # if.log. The hostile read still verifies real
        # detection in code.
        diag "issue 547: $label not-yet-valid negative control, the same background road at its own budgets";
        my ( $early_cert, $early_key ) = _make_pair( $dir, 'identity-early',
            not_before => time() + 86400, not_after => time() + 10 * 86400 );
        $lay->( $cert_file, $slurp->($early_cert) );
        $lay->( $key_file,  $slurp->($early_key) );
        my $early_from = $not_before->($cert_file);
        ok( defined $early_from && $early_from > time(),
            "premise: $label, the dashboard pair standing is truly not yet valid, read back from its own file" )
          or diag 'not_before ' . ( $early_from // 'unread' ) . ', now ' . time();
        ok( !$listening->($web_port) && !$listening->($ws_port),
            "premise: $label, both ports stand free before the not-yet-valid start" );
        my $child_log = $files->dashboard_log . '.stderr';

        # Snapshot the bytes, never the size (loop-back 8,
        # Sana): POSIX spawn appends to this log, the Windows
        # spawn overwrites it (PowerShell -RedirectStandardError),
        # and size alone cannot tell append from
        # truncate-and-regrow -- the early death is longer than
        # the expired one by construction, so a size delta on
        # Windows is its last few bytes and the window premise
        # reds under a lawful expired-only preflight.
        my $log_before = $slurp->($child_log) // '';
        _issue547_progress("$label: not-yet-valid-certificate start beginning");
        my $early_pid = eval {
            $manager->start_web(
                host => '127.0.0.1', port => $web_port,
                workers => 1, ssl => 1 );
        };
        my $early_death = $@ // '';
        _issue547_progress("$label: not-yet-valid-certificate start returned");
        ok( !$early_pid && $early_death ne '',
            "issue 547 criterion 3 control: $label, a not-yet-valid certificate fails the same background start" )
          or diag "pid " . ( $early_pid // 'none' ) . ", death [$early_death]";
        my $log_bytes = $slurp->($child_log) // '';

        # Standing bytes that start with the snapshot were
        # appended to: the delta is the suffix alone, so the
        # expired arm's line cannot enter it. Anything else
        # was truncated or rotated under us: the delta is the
        # whole standing file, which on the overwriting road
        # is this start's own log and nothing older.
        my $log_delta =
          substr( $log_bytes, 0, length $log_before ) eq $log_before
          ? substr( $log_bytes, length $log_before )
          : $log_bytes;
        ok( $early_death =~ /not yet valid/i
              || ( $log_delta =~ /certificate \Q$cert_file\E is not yet valid/i
                && $early_death =~ /Unable to start dashboard web service/ ),
            "premise: $label, the same window death was truly reached - named to the caller, or the child's own not-yet-valid death behind caller exhaustion" )
          or diag "death [$early_death], child stderr delta [$log_delta]";
        # Loop-back 11 (CodeRabbit, PR 557): the known staged
        # paths come out first, exact and longest first - a
        # temp root or home carrying the word expired in its
        # own name rode into the death inside those paths and
        # red this control for its address, not its claim. No
        # generic path stripping: only the four paths this
        # staging knows, so an expiry claim anywhere else in
        # the death, a path nobody staged included, still reds.
        my $early_claim = $early_death;
        for my $staged ( sort { length $b <=> length $a }
            grep { defined && length }
            ( $child_log, $files->dashboard_log, $cert_file, $key_file ) )
        {
            $early_claim =~ s/\Q$staged\E/ /g;
        }
        unlike( $early_claim, qr/expired/i,
            "issue 547 criterion 3 control: $label, the failure returned to the caller says expired nowhere outside the staged paths - an expiry claim appended without detection reds here in any wording" )
          or diag "death [$early_death]";
        ok( !$listening->($web_port) && !$listening->($ws_port),
            "issue 547 criterion 3 control: $label, nothing serves plain on either port behind the failure" );
        my $early_state = eval { $manager->web_state };
        ok( !$early_state || ( $early_state->{status} // '' ) ne 'running',
            "issue 547 criterion 3 control: $label, no state record claims a running serve" )
          or diag $JSON->encode( $early_state // {} );
        eval { $manager->stop_web } if $early_pid;
        diag "issue 547: $label valid control behind both window arms";

        $lay->( $_, $valid{$_} ) for ( $cert_file, $key_file );
        my $valid_until = $not_after->($cert_file);
        ok( defined $valid_until && $valid_until > time(),
            "premise: $label, the valid dashboard pair stands restored, read back from its own file" )
          or diag 'not_after ' . ( $valid_until // 'unread' ) . ', now ' . time();
        _issue547_progress("$label: valid-certificate start beginning");
        my $good_child_log = $files->dashboard_log . '.stderr';
        my $good_log_before = $slurp->($good_child_log) // '';
        my $good_pid = eval {
            $manager->start_web(
                host => '127.0.0.1', port => $web_port,
                workers => 1, ssl => 1 );
        };
        my $good_death = $@ // '';
        my $good_log_after = $slurp->($good_child_log) // '';
        my $good_failure_diagnostic = _issue547_child_start_failure_diagnostic(
            $good_death, $good_log_before, $good_log_after );
        _issue547_progress("$label: valid-certificate start returned");
        ok( $good_pid,
            "control: $label, the same background start on the valid pair and the same ports succeeds" )
          or diag $good_failure_diagnostic;
        diag "WSS listener owner immediately after failed start on port [$ws_port]: "
          . _issue547_socket_ownership_diagnostic( $ws_port, $good_pid )
          if !$good_pid && $good_failure_diagnostic =~ /Address already in use/i;
        my ( $ws_sock, $ws_status ) =
          $good_pid ? _tls_handshake( $ws_port, 10 ) : ();
        like( $ws_status // '', qr{^HTTP/1\.1 101},
            "control: $label, and its companion serves wss, judged on the wire" )
          or do {
            my $good_log_at_handshake = $slurp->($good_child_log) // '';
            diag "WSS handshake failure on port [$ws_port], response ["
              . ( $ws_status // 'no response' ) . "]; listener/process ownership: "
              . _issue547_socket_ownership_diagnostic( $ws_port, $good_pid );
            diag _issue547_child_start_failure_diagnostic(
                $good_death, $good_log_before, $good_log_at_handshake );
          };
        close $ws_sock if $ws_sock;
        my $web_tls = $good_pid ? IO::Socket::SSL->new(
            PeerAddr => '127.0.0.1', PeerPort => $web_port,
            Proto => 'tcp', Timeout => 10,
            SSL_verify_mode => 0, SSL_hostname => '127.0.0.1',
        ) : undef;
        ok( $web_tls,
            "control: $label, and the web port itself completes TLS, never plain" )
          or diag( $IO::Socket::SSL::SSL_ERROR // '' );
        close $web_tls if $web_tls;
        my $running = eval { $manager->web_state };
        ok( $running && ( $running->{status} // '' ) eq 'running'
              && ( $running->{port} // 0 ) == $web_port,
            "control: $label, and the record claims running only now, on this port" )
          or diag $JSON->encode( $running // {} );
        my $stopped = $good_pid ? eval { $manager->stop_web; 1 } : 0;
        my $stop_death = $@ // '';
        my $deadline = Time::HiRes::time() + 30;
        Time::HiRes::sleep(0.2)
          while ( $listening->($web_port) || $listening->($ws_port) )
          && Time::HiRes::time() < $deadline;
        my $web_listener_remains = $listening->($web_port);
        my $ws_listener_remains  = $listening->($ws_port);
        ok( $stopped && !$web_listener_remains && !$ws_listener_remains,
            "control: $label, and the serve stops clean, both ports released" )
          or do {
            my $managed_pid_state = defined $good_pid && $good_pid =~ /^\d+$/
              ? ( kill( 0, $good_pid ) ? 'alive' : 'not alive' )
              : 'not started';
            my $managed_pid_text = defined $good_pid ? $good_pid : 'not started';
            diag "stop death [$stop_death]; managed pid [$managed_pid_text] state ["
              . $managed_pid_state . "]; web port [$web_port] occupied [$web_listener_remains]; websocket port [$ws_port] occupied [$ws_listener_remains]";
            diag "web listener owner: "
              . _issue547_socket_ownership_diagnostic( $web_port, $good_pid )
              if $web_listener_remains;
            diag "websocket listener owner: "
              . _issue547_socket_ownership_diagnostic( $ws_port, $good_pid )
              if $ws_listener_remains;
          };

        # Loop-back 11 (CodeRabbit, PR 557): a legacy pair the
        # foreground regenerates, refused in background. An
        # in-window certificate failing the expected profile
        # (no SANs, the legacy shape) with a key that is not
        # its own: the child's own server build would judge
        # the profile, find a legacy pair and regenerate it
        # whole, exactly as the foreground does - but the
        # background parent proves the standing pair first,
        # the mismatched key dies there, and the child that
        # would have replaced both files never spawns. The
        # parent may defer only what the child truly replaces:
        # a profile-failing pair inside its window. The guard
        # behind it stops defer-everything - a profile-passing
        # certificate with a mismatched key is replaced by
        # nobody, so the background start still fails naming
        # the certificate. The expired and not-yet-valid arms
        # above stand unweakened: outside the window, no
        # profile reading may defer a thing.
        diag "issue 547: $label legacy profile-failing pair with a mismatched key";
        my ( $legacy_cert, undef ) = _make_pair( $dir, 'identity-legacy' );
        my ( undef, $other_key ) = _make_pair( $dir, 'identity-other' );
        $lay->( $cert_file, $slurp->($legacy_cert) );
        $lay->( $key_file,  $slurp->($other_key) );
        my $legacy_from  = $not_before->($cert_file);
        my $legacy_until = $not_after->($cert_file);
        ok( defined $legacy_from && defined $legacy_until
              && $legacy_from <= time() && time() < $legacy_until,
            "premise: $label, the legacy certificate stands inside its window, read back from its own file" )
          or diag 'window ' . ( $legacy_from // 'unread' ) . ' to '
          . ( $legacy_until // 'unread' ) . ', now ' . time();
        ok( !Developer::Dashboard::Web::Server::_ssl_cert_has_expected_profile($cert_file),
            "premise: $label, and it fails the expected profile - the SAN-lacking legacy shape the child regenerates" );
        my $legacy_proved = eval {
            Developer::Dashboard::WebSocket::_prove_ssl_pair( $cert_file, $key_file );
            1;
        };
        my $legacy_proof_death = $@ // '';
        ok( !$legacy_proved && $legacy_proof_death =~ /\Q$cert_file\E/,
            "premise: $label, and the standing pair truly does not prove - the key is not the certificate's" )
          or diag "proof death [$legacy_proof_death]";
        my $legacy_bytes = $slurp->($cert_file);
        _issue547_progress("$label: legacy-pair regeneration start beginning");
        my $legacy_child_log = $files->dashboard_log . '.stderr';
        my $legacy_log_before = $slurp->($legacy_child_log) // '';
        my $legacy_pid = eval {
            $manager->start_web(
                host => '127.0.0.1', port => $web_port,
                workers => 1, ssl => 1 );
        };
        my $legacy_death = $@ // '';
        my $legacy_log_after = $slurp->($legacy_child_log) // '';
        my $legacy_failure_diagnostic = _issue547_child_start_failure_diagnostic(
            $legacy_death, $legacy_log_before, $legacy_log_after );
        _issue547_progress("$label: legacy-pair regeneration start returned");
        ok( $legacy_pid,
            "issue 547: $label, the background start over the legacy mismatched pair succeeds, as the foreground does" )
          or diag $legacy_failure_diagnostic;
        diag "WSS listener owner immediately after failed legacy start on port [$ws_port]: "
          . _issue547_socket_ownership_diagnostic( $ws_port, $legacy_pid )
          if !$legacy_pid && $legacy_failure_diagnostic =~ /Address already in use/i;
        my $regenerated_proved = eval {
            Developer::Dashboard::WebSocket::_prove_ssl_pair( $cert_file, $key_file );
            1;
        };
        my $regenerated_from = $not_before->($cert_file);
        my $regenerated_until = $not_after->($cert_file);
        ok( $slurp->($cert_file) ne $legacy_bytes && $regenerated_proved,
            "issue 547: $label, and the pair standing is a regenerated one that proves whole" )
          or diag 'proof death [' . ( $@ // '' ) . ']';
        ok( _issue547_certificate_lifetime_matches(
                $regenerated_from, $regenerated_until, 37, 180 ),
            "issue 547: $label, background regeneration honours the configured 37-day certificate lifetime" )
          or diag 'not_before ' . ( $regenerated_from // 'unread' ) . ', not_after '
          . ( $regenerated_until // 'unread' ) . ', expected interval near ' . ( 37 * 86400 );
        my $legacy_web_listening = $listening->($web_port);
        my $legacy_ws_listening  = $listening->($ws_port);
        ok( $legacy_pid && $legacy_web_listening && $legacy_ws_listening,
            "issue 547: $label, with both ports listening behind it" )
          or do {
            diag "legacy background listener state: web port [$web_port] listening [$legacy_web_listening], WSS port [$ws_port] listening [$legacy_ws_listening]";
            diag _issue547_child_start_failure_diagnostic(
                $legacy_death, $legacy_log_before, $legacy_log_after );
            if ( $legacy_pid && !$legacy_ws_listening ) {
                my $websocket_port_from_json = sub {
                    my ($file) = @_;
                    my $bytes = $slurp->($file);
                    return 'missing config file' if !defined $bytes;
                    my $decoded = eval { $JSON->decode($bytes) };
                    return 'invalid config JSON' if !$decoded || ref($decoded) ne 'HASH';
                    my $web = ref( $decoded->{web} ) eq 'HASH' ? $decoded->{web} : {};
                    return defined $web->{websocket_port} ? $web->{websocket_port} : 'unset';
                };
                my $write_config_path = File::Spec->catfile(
                    $paths->config_root, 'config.json' );
                my @config_layers = map {
                    my $path = File::Spec->catfile( $_, 'config.json' );
                    "$path websocket_port [" . $websocket_port_from_json->($path) . ']'
                } $paths->config_roots;
                my @child_argv = $manager->_background_web_command(
                    host => '127.0.0.1', port => $web_port, workers => 1, ssl => 1 );
                my $parent_port = $manager->_configured_websocket_port;
                diag "legacy WSS config trace: expected port [$ws_port], parent configured port ["
                  . ( defined $parent_port ? $parent_port : 'unavailable' )
                  . "], write target [$write_config_path], JSON port ["
                  . $websocket_port_from_json->($write_config_path) . '], layers ['
                  . join( '; ', @config_layers ) . ']';
                diag 'legacy WSS child launch trace: argv [' . $JSON->encode( \@child_argv )
                  . '], HOME [' . ( $ENV{HOME} // 'unset' )
                  . '], cwd [' . Cwd::getcwd() . '], runtime root ['
                  . ( $paths->state_root // 'unavailable' )
                  . '], config override [' . ( $ENV{DEVELOPER_DASHBOARD_CONFIGS} // 'unset' )
                  . '], config overlay ['
                  . ( $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY} // 'unset' )
                  . '], child has no explicit websocket-port environment value';
            }
            diag "legacy web listener/process ownership: "
              . _issue547_socket_ownership_diagnostic( $web_port, $legacy_pid );
            diag "legacy WSS listener/process ownership: "
              . _issue547_socket_ownership_diagnostic( $ws_port, $legacy_pid );
          };
        my $legacy_stopped = $legacy_pid ? eval { $manager->stop_web; 1 } : 0;
        my $legacy_stop_death = $legacy_pid ? ($@ // '') : 'no serve stood to stop';
        $deadline = Time::HiRes::time() + 30;
        Time::HiRes::sleep(0.2)
          while ( $listening->($web_port) || $listening->($ws_port) )
          && Time::HiRes::time() < $deadline;
        ok( $legacy_stopped && !$listening->($web_port) && !$listening->($ws_port),
            "issue 547: $label, and that serve stops clean, both ports released" )
          or diag "stop death [$legacy_stop_death]";
        diag "issue 547: $label profile-passing guard behind the legacy arm";

        $lay->( $cert_file, $valid{$cert_file} );
        $lay->( $key_file,  $slurp->($other_key) );
        my $guard_proved = eval {
            Developer::Dashboard::WebSocket::_prove_ssl_pair( $cert_file, $key_file );
            1;
        };
        ok( Developer::Dashboard::Web::Server::_ssl_cert_has_expected_profile($cert_file)
              && !$guard_proved,
            "premise: $label, the product-generated certificate passes the profile and its mismatched key does not prove" );
        _issue547_progress("$label: profile-passing mismatch start beginning");
        my $guard_pid = eval {
            $manager->start_web(
                host => '127.0.0.1', port => $web_port,
                workers => 1, ssl => 1 );
        };
        my $guard_death = $@ // '';
        _issue547_progress("$label: profile-passing mismatch start returned");
        ok( !$guard_pid && $guard_death =~ /\Q$cert_file\E/,
            "issue 547 guard: $label, a profile-passing pair nobody regenerates still fails the background start naming the certificate - deferral is the legacy shape alone" )
          or diag "pid " . ( $guard_pid // 'none' ) . ", death [$guard_death]";
        ok( !$listening->($web_port) && !$listening->($ws_port),
            "issue 547 guard: $label, and nothing serves on either port behind it" );
        eval { $manager->stop_web } if $guard_pid;
        $lay->( $_, $valid{$_} ) for ( $cert_file, $key_file );
    };

    SKIP: {
        skip 'the POSIX background road is judged on a POSIX leg, never a pass on Windows', 30
          if $^O eq 'MSWin32';
        $road->('POSIX background');
    }
    SKIP: {
        skip 'Windows runtime tests are skipped by workflow per user direction; no pass is claimed', 30
          if $^O ne 'MSWin32';
        $road->('Windows background');
    }
}

# Teardown inline, unswallowed, before the plan closes: the
# END-block eval form hung the Windows leg, where a stop
# inside END meets an interpreter already coming down and
# its failure is swallowed either way. Here a stop that
# dies or hangs reds this file by name.
$ISSUE547_FINAL_STAGE = 'before final collector and server teardown';
$collector_runner->stop_loop('ws.issue547') if $collector_runner;
for my $s (@servers) { $s->stop }
$ISSUE547_FINAL_STAGE = 'after final collector and server teardown';

# _issue547_should_skip_workflow_contract($has_git, $workflow_present)
# Decides whether the repository-only workflow contract assertions should
# skip. Input: booleans for Git metadata and the required workflow file.
# Output: true only when neither repository metadata nor the workflow file
# exists, which identifies an unpacked distribution archive.
sub _issue547_should_skip_workflow_contract {
    my ( $has_git, $workflow_present ) = @_;
    return !$has_git && !$workflow_present ? 1 : 0;
}

done_testing();
$ISSUE547_FINAL_STAGE = 'after done_testing';

__END__

=head1 NAME

t/1174-issue547-wss-bridge.t - pins for the HTTPS WebSocket bridge: TLS on the websocket port, capped backoff, a named disconnected state

=head1 PURPOSE

Pin issue 547 under the contract Ryan ruled on 17 Dec 2026:
an ssl construction of the WebSocket server terminates TLS
with the dashboard certificate and carries real handshake
and frame data, plain ws stands unchanged by this issue
(the existing 64-handshake cap remains), a TLS handshake
cap of 64 (the 65th refused, counted and logged), a plain client
against the TLS listener takes nothing down, an unusable
certificate dies at start naming it with nothing serving
plain behind the failure, the companion passes the serve
SSL standing through, the page shows a disconnected
surface, and the bridge reconnect doubles from one second
to a thirty second cap, resetting on a successful open.

=head1 WHY IT EXISTS

The page derived wss: from an HTTPS page while the listener
was plain INET, the companion never learned the serve was
SSL, and the browser retried flat every second for ever
with nothing shown to the user. Investigation 537 cases
12, 95 and 94, one root, and no test opened wss.

=head1 WHEN TO USE

On any change to the WebSocket listener, the companion
start, the dashboard page bridge wiring or the bridge
library reconnect, and as the TDD pins for issue 547.

=head1 HOW TO USE

    prove -Ilib -Iblib/lib -Iblib/arch -j 10 -lv t/1174-issue547-wss-bridge.t t/1179-issue547-steward-owner-watch.t

The native platform proof is defined in
.github/workflows/issue-547-native-wss.yml. It runs both
focused issue 547 files with -j 10 on Linux AMD64, Linux
ARM64 and macOS ARM64. Windows runs the XS and native build
checks, then reports that runtime tests are skipped per user
direction. It does not stage Socket 2.043 or provide Windows
runtime WSS, certificate, port-selection or owner-watch proof.
The second file pins bounded cleanup and harness-owner liveness
on the Unix runtime legs so the original wait failure cannot
return silently. Unix workflow legs stage Node plus jsdom so
the page cells cannot silently skip.
A local run without Node or jsdom reports named skips and does
not count as native proof.
The workflow contract assertions run from Git checkouts and fail
if the workflow file is missing. Distribution archives omit Git
metadata and .github, so those contract cells skip by name.
The Windows workflow evidence is limited to dependency
installation and XS/native target builds. Do not infer runtime
coverage from a green Windows build job. A local Windows run
of this test exercises the native path, but no such run is
required or claimed by this workflow.
The background certificate-failure proof retries a bounded set of candidate
ports when a local listener already owns one, then checks both selected ports
immediately before the expired-certificate start. Exhaustion is a test error,
not a reason to continue with an occupied port.
The native prerequisite pin loads Socket's required inet_pton
API as well as its Perl module when the runtime road executes.

The TLS cells use the fixture home's own dashboard
certificate and a real IO::Socket::SSL client with bounded
timeouts; the companion is staged through RuntimeManager
in the fixture home, and the page as the product renders
it in jsdom (DD_JSDOM_NODE_MODULES, the t/1124 pattern;
without that staging the six DOM cells skip by name). The backoff cells drive the bridge library in
Node over a scripted transport with captured timers, so no
wall clock is waited out; without Node they skip by name as eighteen cells. IO::Socket::SSL
is a product dependency, so its absence fails, never skips.
The openssl executable is a prerequisite on every leg: the
fixture dashboard certificate is made by the product's own
generator, which runs it, so a leg without it reds at that
premise and stops there, before any collector or server
starts. The explicit and expired pairs alone are staged
with IO::Socket::SSL::Utils. Criterion 3 stages the real
background start whole, thirty cells a road: the POSIX
road on a POSIX leg, the Windows road on a local Windows leg,
the other skipping by name, never a pass. On a POSIX leg
the Windows road's thirty cells are named skips; the Windows
workflow builds but does not run them. An expired
dashboard pair must fail the start naming the certificate
and its expiry in the failure returned to the caller, with
nothing plain on either port and no running record, and a
valid pair on the same ports must stage, serve wss and
HTTPS, record running and stop clean. The expired arm runs
at the product's own refusal budget, so it is as slow as
that refusal is. Behind the window arms and the valid
control, each road also judges a legacy profile-failing
pair with a mismatched key - the background start must
regenerate and serve it as the foreground does - and the
profile-passing mismatched guard, which must still fail
naming the certificate. A retirement whose serving loop
threw must never lose its unconfirmed teardown to a
start-before-stop, in the restart and certificate-failure
arms alike, and the Guide and bridge comments carry no
pre-547 reconnect claim, Connection Liveness carrying the
true account itself.

=head1 WHAT USES IT

The issue 547 branch, its second-tester pin check, hostile
read and proofs. The real-serve and real-browser evidence
is still owed on the proof legs and rig.

=head1 EXAMPLES

Red on master for the TLS handshake, live and large collector
data, certificate identity and deaths, the held plain socket,
the staged companion and DOM, the flat
1000 ms delays and the missing disconnected state; the
plain control and premises green. A listener that serves
plain under an ssl construction reds the TLS cells, and a
flat or uncapped retry reds the delay sequence exactly.

=cut
