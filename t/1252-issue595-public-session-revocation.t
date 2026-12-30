#!/usr/bin/env perl

use strict;
use warnings;

use Capture::Tiny qw(capture);
use Errno qw(ECONNREFUSED);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Select;
use IO::Socket::INET;
use IO::Socket::IP;
use JSON::XS;
use Socket qw(SOCK_STREAM SOL_SOCKET SO_ERROR);
use Test::More;
use Time::HiRes qw(CLOCK_MONOTONIC clock_gettime sleep);

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine qw(spawn process_exited wait_process terminate_process);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Local::WebSocketProbe;

my $bind_ip = _routed_non_loopback_ipv4();
plan skip_all => 'no routed non-loopback IPv4 address is available for the public session-gate pin'
  if !defined $bind_ip;

plan tests => 53;

my $owner_diagnostic;
{
    no warnings qw(redefine once);
    local *Local::WebSocketProbe::listener_owners = sub {
        die "issue 595 pin: owner inspection failed deliberately\n";
    };
    $owner_diagnostic = _listener_owners_diagnostic( 54321, 'web_owners' );
}
like( $owner_diagnostic, qr/web_owners inspection failed: issue 595 pin: owner inspection failed deliberately/,
    'listener-owner diagnostic reports inspection errors without aborting the original failure path' );

my $owner_snapshot;
{
    no warnings qw(redefine once);
    local *Local::WebSocketProbe::listener_owners = sub { return [ 1001, 1002 ] };
    $owner_snapshot = _listener_owner_snapshot(54321);
}
is( ref $owner_snapshot, 'ARRAY',
    'the session-start owner snapshot keeps the helper array reference flat' );
is_deeply( $owner_snapshot, [ 1001, 1002 ],
    'the session-start owner snapshot retains the listener PIDs' );

my $test_source;
{
    open my $source_fh, '<', $0 or die "cannot read this test source '$0': $!";
    local $/;
    $test_source = <$source_fh>;
    close $source_fh or die "cannot close this test source '$0': $!";
}
my ($effect_assertion_block) = $test_source =~ /# BEGIN UNCONDITIONAL REVOCATION EFFECT ASSERTIONS\n(.*?)\n# END UNCONDITIONAL REVOCATION EFFECT ASSERTIONS/s;
ok( defined $effect_assertion_block,
    'the live-revocation assertion block is present for the unconditional-check pin' );
unlike( $effect_assertion_block, qr/\bskip\b/i,
    'failed setup or revoke prerequisites cannot skip live-revocation effect assertions' );

my ( @startup_attempts, @retired_startup_children );
my $startup_retry = _retry_session_port_collision(
    sub {
        my ($attempt) = @_;
        push @startup_attempts, $attempt;
        return $attempt == 1
          ? { bind_collision => 1, pid => 43001, token => 'first-session-attempt' }
          : { bind_collision => 0, pid => 43002, token => 'ready-session-attempt' };
    },
    sub {
        my ($failed) = @_;
        push @retired_startup_children, $failed->{pid};
        return 1;
    },
    3,
);
is_deeply( \@startup_attempts, [ 1, 2 ],
    'only an explicit listener bind collision starts one fresh-port service attempt' );
is_deeply( \@retired_startup_children, [43001],
    'the exact failed service child is cleaned before a fresh-port attempt' );
is( $startup_retry->{token}, 'ready-session-attempt',
    'fresh-port retry returns the first service generation that became ready' );
my @missing_listener_attempts;
my $missing_listener = _retry_session_port_collision(
    sub {
        my ($attempt) = @_;
        push @missing_listener_attempts, $attempt;
        return { bind_collision => 0, pid => 43003, error => 'listener never became ready' };
    },
    sub { die "cleanup must not run for an unconfirmed collision\n" },
    3,
);
is_deeply( \@missing_listener_attempts, [1],
    'a missing listener without an explicit bind collision is not retried' );
ok( _is_explicit_port_bind_collision("bind failed: Address already in use\n")
      && _is_explicit_port_bind_collision(
        'bind failed: Only one usage of each socket address (protocol/network address/port) is normally permitted.'
      ),
    'the startup retry marker accepts explicit Unix and Windows address-in-use errors' );
ok( _is_explicit_port_bind_collision(
        'Unable to bind the websocket listener on 127.0.0.1:54321: Permission denied',
        '127.0.0.1', 54321, [ $$ ], $$,
    ),
    'Windows access-denied output permits retry when the exact port belongs to the fixture' );
ok( !_is_explicit_port_bind_collision(
        'Unable to bind the websocket listener on 127.0.0.1:54322: Permission denied',
        '127.0.0.1', 54321, [ $$ ], $$,
    ),
    'Windows access-denied output for a different port does not permit retry' );
ok( !_is_explicit_port_bind_collision(
        'Unable to bind the websocket listener on 127.0.0.2:54321: Permission denied',
        '127.0.0.1', 54321, [ $$ ], $$,
    ),
    'Windows access-denied output for a different host does not permit retry' );
ok( !_is_explicit_port_bind_collision(
        'Unable to bind the websocket listener on 127.0.0.1:54321: Permission denied',
        '127.0.0.1', 54321, [ 43001 ], $$,
    ),
    'Windows access-denied output does not permit retry for a different port owner' );
ok( !_is_explicit_port_bind_collision("listener readiness expired without an error\n"),
    'missing readiness without a bind-error marker remains a failure' );
is( _listener_probe_state( ECONNREFUSED, undef ), 'refused',
    'a socket-level connection refusal is classified as refused' );
is( _listener_probe_state( 0, 'peer address' ), 'connected',
    'a successful socket status with a peer confirms a live listener' );
is( _listener_probe_state( 0, undef ), 'pending',
    'a socket without a peer is not treated as a live listener' );
is( _listener_probe_state( 12345, undef ), 'error',
    'an unexpected socket error remains distinct from refusal and connection' );
is( _classify_session_start_probe(
        'HTTP/1.1 101 Switching Protocols',
        "another listener answered while the serve child logged Address already in use\n",
    ), 'collision',
    'a late explicit bind-collision log takes precedence over a competing listener handshake' );
is( _classify_session_start_probe( 'HTTP/1.1 101 Switching Protocols', q{} ), 'ready',
    'a successful handshake without a bind-collision log proves service readiness' );
is( _classify_session_start_probe( 'HTTP/1.1 403 Forbidden', q{} ), 'not-ready',
    'a non-upgrade response without a bind-collision log is not treated as a retry signal' );

my $silent_listener = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1, Proto => 'tcp',
) or die "cannot create silent response fixture listener: $!";
my $silent_client = IO::Socket::INET->new(
    PeerAddr => '127.0.0.1', PeerPort => $silent_listener->sockport, Proto => 'tcp', Timeout => 1,
) or die "cannot connect silent response fixture client: $!";
my $silent_server = $silent_listener->accept
  or die "cannot accept silent response fixture client: $!";
my $silent_read_started = clock_gettime(CLOCK_MONOTONIC);
my ( $silent_response, $silent_error ) = _read_http_response(
    $silent_client, $silent_read_started + 0.05 );
my $silent_read_elapsed = clock_gettime(CLOCK_MONOTONIC) - $silent_read_started;
like( $silent_error, qr/response deadline expired/,
    'a stalled public HTTP response reports its read deadline' );
ok( $silent_read_elapsed < 0.5,
    'a stalled public HTTP response returns within its read deadline bound' );
is( $silent_response, q{}, 'a stalled HTTP response retains the empty partial response' );
close $silent_client or die "cannot close silent response fixture client: $!";
close $silent_server or die "cannot close silent response fixture server: $!";
close $silent_listener or die "cannot close silent response fixture listener: $!";

my $owner_error_log = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'owner-inspection-error.log' );
open my $owner_error_fh, '>', $owner_error_log or die "cannot create owner error fixture: $!";
print {$owner_error_fh} "Unable to bind the websocket listener on 127.0.0.1:54321: Permission denied\n"
  or die "cannot write owner error fixture: $!";
close $owner_error_fh or die "cannot close owner error fixture: $!";
my $owner_probe_safe;
{
    no warnings qw(redefine once);
    local *Local::WebSocketProbe::listener_owners = sub {
        die "listener owner probe failed deliberately\n";
    };
    local *_read_file = sub { return "Permission denied\n" };
    local *Local::WebSocketProbe::ws_handshake = sub { return ( undef, undef, undef, undef, undef ) };
    $owner_probe_safe = eval {
        _wait_for_session_start( 54321, '127.0.0.1', '127.0.0.1:54321', '127.0.0.1',
            $owner_error_log, 0.01 );
        1;
    };
}
ok( $owner_probe_safe,
    'listener-owner inspection failure does not escape the startup wait or mask the bind diagnostic' );

my $listener_probe = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp', Listen => 1,
) or die "cannot create listener-wait probe: $!";
my $listener_probe_port = $listener_probe->sockport;
my $listener_wait_started = clock_gettime(CLOCK_MONOTONIC);
my $listener_stayed_up = !_wait_for_listener_gone( '127.0.0.1', $listener_probe_port, 0.15 );
my $listener_wait_elapsed = clock_gettime(CLOCK_MONOTONIC) - $listener_wait_started;
ok( $listener_stayed_up && $listener_wait_elapsed >= 0.12,
    'listener wait polls an open listener through its deadline and closes successful probes' )
  or diag sprintf 'listener wait observed stayed_up=%d elapsed=%.6f', $listener_stayed_up, $listener_wait_elapsed;
close $listener_probe or die "cannot close listener-wait probe: $!";
my $refusal_wait_started = clock_gettime(CLOCK_MONOTONIC);
my $refusal_confirmed = _wait_for_listener_gone( '127.0.0.1', $listener_probe_port, 3 );
my $refusal_wait_elapsed = clock_gettime(CLOCK_MONOTONIC) - $refusal_wait_started;
my $refusal_errno = 0 + $!;
my $refusal_error = "$!";
ok( $refusal_confirmed && $refusal_wait_elapsed < 1,
    'listener wait returns promptly when no TCP connection can be established' )
  or diag sprintf 'refusal wait observed confirmed=%d elapsed=%.6f errno=%d (%s)',
    $refusal_confirmed, $refusal_wait_elapsed, $refusal_errno, $refusal_error;

my $repo_root = File::Spec->catdir( $Bin, '..' );
my $dashboard = File::Spec->catfile( $repo_root, 'bin', 'd2' );
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    cwd             => $home,
    workspace_roots => [],
    project_roots   => [],
);
my $config = Developer::Dashboard::Config->for_paths($paths);
make_path( $paths->config_root );
my ( $web_port, $ws_port ) = _reserve_distinct_ports($bind_ip);
$config->save_global(
    { web => { host => $bind_ip, port => $web_port, websocket_port => $ws_port } }
);

my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $skill_root = $paths->skill_root('issue595');
my $cli_dir = File::Spec->catdir( $skill_root, 'cli' );
make_path($cli_dir);
my $skill_path = File::Spec->catfile( $skill_root, 'SKILL.md' );
open my $skill_fh, '>', $skill_path or die "cannot create '$skill_path': $!";
print {$skill_fh} "# Issue 595 revocation pin\n" or die "cannot write '$skill_path': $!";
close $skill_fh or die "cannot close '$skill_path': $!";
my $command_path = File::Spec->catfile( $cli_dir, 'echo' );
open my $command_fh, '>', $command_path or die "cannot create '$command_path': $!";
print {$command_fh}
  "#!/usr/bin/env perl\nuse strict;\nuse warnings;\n\$|=1;\n"
  . "print qq(ready\\n);\nwhile (my \$line = <STDIN>) { print qq(echo: \$line); }\n"
  or die "cannot write '$command_path': $!";
close $command_fh or die "cannot close '$command_path': $!";
chmod 0755, $command_path or die "cannot chmod '$command_path': $!";

my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user( username => 'issue595-revoke', password => 'issue595-revoke-pin-password' );

my $log_file = File::Spec->catfile( $home, 'issue595-revoke-serve.log' );
my ( $initial_web_port, $initial_ws_port ) = ( $web_port, $ws_port );
my $collision_holder = IO::Socket::INET->new(
    LocalAddr => $bind_ip, LocalPort => $initial_ws_port, Proto => 'tcp', Listen => 1,
) or die "cannot create the owned WebSocket collision fixture on $bind_ip:$initial_ws_port: $!";
ok( $collision_holder, 'the test owns the initial WebSocket port to exercise explicit bind-collision retry' );
my $service_start = _start_public_session_service_with_port_retry(
    address   => $bind_ip,
    config    => $config,
    dashboard => $dashboard,
    repo_root => $repo_root,
    home      => $home,
    web_port  => $web_port,
    ws_port   => $ws_port,
    log_file  => $log_file,
);
( $web_port, $ws_port, $log_file ) = @{$service_start}{qw(web_port ws_port log_file)};
close $collision_holder or die "cannot close the owned WebSocket collision fixture: $!";
is( $service_start->{attempt_number}, 2,
    'the service starts only after the explicit first-port collision is retired' );
ok( $web_port != $initial_web_port && $ws_port != $initial_ws_port && $web_port != $ws_port,
    'the collision retry uses a fresh distinct web and WebSocket port pair' );
my $serve_pid = $service_start->{pid};
ok( $serve_pid, 'the public d2 serve process starts on the selected non-loopback address' );

my ( $source_probe, $source_probe_status, $source_probe_response_head )
  = @{$service_start}{qw(handshake status response_head)};
my $session_remote_addr = $source_probe ? $source_probe->sockhost : undef;
ok( $source_probe && ( $source_probe_status // q{} ) =~ /\AHTTP\/1\.1 101\b/
      && defined $session_remote_addr && $session_remote_addr eq $bind_ip,
    'the valid-session fixture captures the exact non-loopback source address explicitly bound by the client' )
  or diag "source probe diagnostics: target=$bind_ip local_addr=$bind_ip "
    . 'web_port=' . $web_port . ' websocket_port=' . $ws_port
    . ' status=' . ( $source_probe_status // 'no handshake response' )
    . ' response_head=' . ( $source_probe_response_head // '(unavailable)' )
    . ' observed_source=' . ( $session_remote_addr // 'unavailable' )
    . ' child=' . _process_snapshot($serve_pid)
    . ' ' . _listener_owners_diagnostic( $ws_port, 'websocket_owners' )
    . "\nserve log: " . ( _read_file($log_file) || '(empty)' );
if ( !$source_probe || ( $source_probe_status // q{} ) !~ /\AHTTP\/1\.1 101\b/
    || !defined $session_remote_addr || $session_remote_addr ne $bind_ip ) {
    close $source_probe if $source_probe;
    die "cannot bind the session fixture to its required non-loopback WebSocket source address '$bind_ip'\n";
}
my $session_source_is_non_loopback = !$auth->ip_is_loopback($session_remote_addr);
ok( $session_source_is_non_loopback,
    'the observed client source address is non-loopback, so the session gate is exercised' );
die "cannot bind the session fixture to a loopback WebSocket client source address\n"
  if !$session_source_is_non_loopback;
close $source_probe or die "cannot close the session source probe: $!";
my ( $login_status, $cookie, $login_source, $login_response ) = _public_login_cookie(
    $bind_ip, $web_port, $session_remote_addr,
    'issue595-revoke', 'issue595-revoke-pin-password',
);
is( $login_status, 302, 'the bound public login POST returns its redirect response' )
  or diag 'public login response: ' . ( $login_response // '(no response)' )
    . "\nserve child: " . _process_snapshot($serve_pid)
    . "\nserve log: " . ( _read_file($log_file) || '(empty)' );
like( $cookie // q{}, qr/\Adashboard_session=[A-Fa-f0-9]{64}\z/,
    'the public login response issues a dashboard session cookie' )
  or diag 'public login response: ' . ( $login_response // '(no response)' )
    . "\nserve child: " . _process_snapshot($serve_pid)
    . "\nserve log: " . ( _read_file($log_file) || '(empty)' );
is( $login_source, $session_remote_addr,
    'the public login POST uses the exact non-loopback source stored for WebSocket admission' );

my ( $bound_host_client, $bound_host_status ) = _wait_for_handshake(
    $ws_port, $bind_ip, undef, "$bind_ip:$ws_port", 60
);
ok( $bound_host_client && ( $bound_host_status // q{} ) =~ /\AHTTP\/1\.1 403\b/,
    'the actual bound non-loopback Host is explicitly refused by the current host-alias policy' );
if ( !$bound_host_client || ( $bound_host_status // q{} ) !~ /\AHTTP\/1\.1 403\b/ ) {
    my $loopback_probe = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $ws_port, Proto => 'tcp', Timeout => 0.2,
    );
    my $loopback_accepts = $loopback_probe ? 1 : 0;
    close $loopback_probe if $loopback_probe;
    diag "bound-host diagnostics: address=$bind_ip web_port=$web_port ws_port=$ws_port "
      . 'bound_response=' . ( $bound_host_status // 'no response' )
      . " loopback_tcp_accepts=$loopback_accepts child=" . _process_snapshot($serve_pid)
      . ' ' . _listener_owners_diagnostic( $web_port, 'web_owners' )
      . ' ' . _listener_owners_diagnostic( $ws_port, 'websocket_owners' )
      . "\nserve log: " . ( _read_file($log_file) || '(empty)' );
}
close $bound_host_client if $bound_host_client;

my ( $invalid_client, $invalid_status ) = _wait_for_handshake(
    $ws_port, $bind_ip, 'dashboard_session=issue595-invalid-session'
);
ok( $invalid_client && ( $invalid_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the public WebSocket accepts a connection before subscription authentication' )
  or diag "handshake status: " . ( $invalid_status // 'no response' )
    . "\nserve log: " . _read_file($log_file);
if ($invalid_client) {
    Local::WebSocketProbe::ws_send_text( $invalid_client, 'ws:cmd@issue595.echo' );
}
my $invalid_refusal = $invalid_client
  ? _wait_for_payload( $invalid_client, qr/Subscription refused: the helper login is required/, 3 )
  : undef;
ok( defined $invalid_refusal,
    'an invalid session cookie cannot start a command subscription from a non-loopback peer' );
unlike( _read_file($log_file), qr/WebSocket worker configuration is missing its Config object/,
    'the companion child hydrates WebSocket configuration before authenticating subscriptions' );
Local::WebSocketProbe::ws_send_close($invalid_client) if $invalid_client;
close $invalid_client if $invalid_client;

my ( $valid_client, $valid_status ) = _wait_for_handshake(
    $ws_port, $bind_ip, $cookie, undef, 60, $session_remote_addr,
);
ok( $valid_client && ( $valid_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the public WebSocket accepts the independently valid session cookie' )
  or diag "handshake status: " . ( $valid_status // 'no response' )
    . "\nserve log: " . _read_file($log_file);
my $valid_client_source = $valid_client ? $valid_client->sockhost : undef;
ok( defined $valid_client_source && $valid_client_source eq $session_remote_addr,
    'the valid-session connection uses the exact source address stored in its session' )
  or diag 'session source binding: stored=' . ( $session_remote_addr // 'undef' )
    . ' valid_client=' . ( $valid_client_source // 'undef' );
my $sent_valid_subscription = $valid_client
  ? Local::WebSocketProbe::ws_send_text( $valid_client, 'ws:cmd@issue595.echo' )
  : 0;
ok( $sent_valid_subscription, 'the valid client writes its command subscription frame' );
my @subscription_payloads;
my @subscription_frames;
my $ready = $valid_client
  ? _wait_for_payload( $valid_client, qr/\Aready\z/, 10, \@subscription_payloads, \@subscription_frames )
  : undef;
my $valid_subscription = defined $ready ? 1 : 0;
ok( $valid_subscription, 'the valid session starts a live command subscription before revocation' );
diag 'subscription payloads: ' . join ' | ', @subscription_payloads
  if !$valid_subscription && @subscription_payloads;
diag 'subscription frames: ' . join ' | ', @subscription_frames
  if !$valid_subscription && @subscription_frames;
if ( !$valid_subscription ) {
    my $parent_session = Developer::Dashboard::SessionStore->new( paths => $paths )->from_cookie(
        $cookie, remote_addr => $session_remote_addr,
    );
    my $parent_stands = $auth->session_stands($parent_session) ? 1 : 0;
    diag "parent session diagnostics: found=" . ( $parent_session ? 1 : 0 )
      . " stands=$parent_stands stored_source=$session_remote_addr"
      . ' client_source=' . ( $valid_client_source // 'undef' );
}
diag 'serve log: ' . _read_file($log_file) if !$valid_subscription;

my $revoke_command = join ' ', map { _shell_quote($_) }
  ( $^X, $dashboard, 'auth', 'revoke-sessions', 'issue595-revoke' );
my ( $revoke_stdout, $revoke_stderr, $revoke_exit ) = capture {
    if ( $^O eq 'MSWin32' ) {
        system { $^X } $^X, $dashboard, 'auth', 'revoke-sessions', 'issue595-revoke';
    }
    else {
        system($revoke_command);
    }
};
my $revoked = defined $revoke_exit && $revoke_exit == 0;
ok( $revoked, 'the public d2 auth revoke-sessions command returns success for the live user' )
  or diag "revoke exit: " . ( defined $revoke_exit ? $revoke_exit : 'undefined' )
    . "\nstdout: $revoke_stdout\nstderr: $revoke_stderr";
# BEGIN UNCONDITIONAL REVOCATION EFFECT ASSERTIONS
my ( $refusal_opcode, $refusal_payload ) = $valid_subscription && $revoked && $valid_client
  ? Local::WebSocketProbe::ws_recv_frame( $valid_client, 5 )
  : ( undef, undef );
my $refusal = defined $refusal_payload
  ? eval { JSON::XS->new->allow_nonref->decode($refusal_payload) }
  : undef;
my $has_revocation_refusal = $valid_subscription && $revoked
      && defined $refusal_opcode && $refusal_opcode == 1
      && ref $refusal eq 'HASH'
      && ( $refusal->{kind} // q{} ) eq 'refusal'
      && ( $refusal->{refusal_kind} // q{} ) eq 'session_revoked';
ok( $has_revocation_refusal,
    'successful public revocation sends a named refusal to the already-open live WebSocket' )
  or diag "revocation frame opcode: " . ( defined $refusal_opcode ? $refusal_opcode : 'none' )
    . " payload: " . ( defined $refusal_payload ? $refusal_payload : 'none' )
    . " prerequisites: live_subscription=$valid_subscription revoke_success=$revoked";
my ( $close_opcode, $close_payload ) = $has_revocation_refusal
  ? Local::WebSocketProbe::ws_recv_frame( $valid_client, 5 )
  : ( undef, undef );
ok( $has_revocation_refusal && defined $close_opcode && $close_opcode == 8,
    'the session revocation is followed by a WebSocket close frame' )
  or diag "close frame opcode: " . ( defined $close_opcode ? $close_opcode : 'none' )
    . " payload: " . ( defined $close_payload ? unpack( 'H*', $close_payload ) : 'none' );
my $transport_closed = $has_revocation_refusal
  ? Local::WebSocketProbe::ws_socket_closed( $valid_client, 5 ) : 0;
ok( $transport_closed,
    'the WebSocket server closes the transport after the revocation close frame' )
  or diag "revoke stdout: $revoke_stdout\nrevoke stderr: $revoke_stderr";
# END UNCONDITIONAL REVOCATION EFFECT ASSERTIONS
Local::WebSocketProbe::ws_send_close($valid_client) if $valid_client;
close $valid_client if $valid_client;

my $listener_owners_before_shutdown = Local::WebSocketProbe::listener_owners($ws_port);
ok( @{$listener_owners_before_shutdown},
    'the public WebSocket listener has an observed owner before exact serve shutdown' )
  or diag "pre-shutdown listener owners=[]; serve child: " . _process_snapshot($serve_pid);
my $stopped = _stop_exact_child($serve_pid);
ok( $stopped, 'the test stops and reaps its exact public serve child' );
my ( $original_listener_owners_gone, $listener_owners_after_shutdown ) =
  _wait_for_original_listener_owners_gone( $listener_owners_before_shutdown, $ws_port, 3 );
ok( $original_listener_owners_gone,
    'every original WebSocket listener owner is gone after exact serve shutdown' )
  or diag 'original owners before shutdown=[' . join( q{,}, @{$listener_owners_before_shutdown} )
    . ']; owners after shutdown=[' . join( q{,}, @{$listener_owners_after_shutdown} )
    . ']; serve child: ' . _process_snapshot($serve_pid);
my $listener_gone = _wait_for_listener_gone( $bind_ip, $ws_port, 3 );
my $replacement_listener_owners = !$listener_gone
  ? Local::WebSocketProbe::listener_owners($ws_port)
  : [];
my $tcp_probe_accounted_for = $listener_gone
  || ( $original_listener_owners_gone && @{$replacement_listener_owners} );
ok( $tcp_probe_accounted_for,
    'the TCP probe confirms refusal or is explained by a replacement listener owner' )
  or diag 'post-shutdown TCP probe found no refusal and no identifiable replacement owner; '
    . _listener_owners_diagnostic( $ws_port, 'websocket_owners' );
diag 'post-shutdown TCP probe connected to replacement listener owner(s) ['
  . join( q{,}, @{$replacement_listener_owners} ) . ']'
  if !$listener_gone && $tcp_probe_accounted_for;

END {
    local $?;
    _stop_exact_child($serve_pid) if defined $serve_pid && $serve_pid && !process_exited($serve_pid);
}

# _routed_non_loopback_ipv4()
# Selects the local IPv4 source that the kernel would route to a remote peer.
# Input is none; output is a usable non-loopback address or undef when absent.
sub _routed_non_loopback_ipv4 {
    my $route = IO::Socket::INET->new(
        Proto    => 'udp',
        PeerAddr => '8.8.8.8',
        PeerPort => 53,
        Timeout  => 1,
    );
    return undef if !$route;
    my $address = $route->sockhost;
    close $route or die "cannot close route probe: $!";
    return undef if !defined $address || $address !~ /\A(?:\d{1,3}\.){3}\d{1,3}\z/
      || $address =~ /\A127\./ || $address eq '0.0.0.0';
    return $address;
}

# _reserve_distinct_ports($address, @excluded_ports)
# Reserves two ephemeral ports on one local IPv4 address, excluding prior
# startup candidates. Input is the address and optional old ports; output is
# two distinct positive port numbers that do not reuse an excluded candidate.
sub _reserve_distinct_ports {
    my ( $address, @excluded_ports ) = @_;
    die "port reservation requires an IPv4 address\n"
      if !defined $address || $address !~ /\A(?:\d{1,3}\.){3}\d{1,3}\z/;
    my %excluded = map { $_ => 1 } grep { defined $_ && /\A[1-9][0-9]*\z/ } @excluded_ports;
    my ( $web, $web_port, $ws, $ws_port );
    for my $attempt ( 1 .. 100 ) {
        $web = IO::Socket::INET->new(
            LocalAddr => $address, LocalPort => 0, Proto => 'tcp', Listen => 1,
        ) or die "cannot reserve web port on $address: $!";
        $web_port = $web->sockport;
        last if !$excluded{$web_port};
        close $web or die "cannot close excluded web port $web_port: $!";
        undef $web;
    }
    die "cannot reserve a fresh web port on $address after 100 attempts\n" if !$web;
    $excluded{$web_port} = 1;
    for my $attempt ( 1 .. 100 ) {
        $ws = IO::Socket::INET->new(
            LocalAddr => $address, LocalPort => 0, Proto => 'tcp', Listen => 1,
        ) or do {
            close $web or die "cannot close reserved web port $web_port: $!";
            die "cannot reserve WebSocket port on $address: $!";
        };
        $ws_port = $ws->sockport;
        last if !$excluded{$ws_port};
        close $ws or die "cannot close excluded WebSocket port $ws_port: $!";
        undef $ws;
    }
    if (!$ws) {
        close $web or die "cannot close reserved web port $web_port: $!";
        die "cannot reserve a fresh WebSocket port on $address after 100 attempts\n";
    }
    close $web or die "cannot close reserved web port $web_port: $!";
    close $ws or die "cannot close reserved WebSocket port $ws_port: $!";
    return ( $web_port, $ws_port );
}

# _retry_session_port_collision($attempt, $cleanup, $maximum)
# Repeats startup only when the attempt reports an explicit bind collision and
# retires that exact failed child before the next attempt. Inputs are attempt
# and cleanup callbacks plus a positive limit; output is the first non-collision
# result or a fatal error if cleanup fails or all bounded attempts collide.
sub _retry_session_port_collision {
    my ( $attempt, $cleanup, $maximum ) = @_;
    die "session service start callback is required\n" if ref($attempt) ne 'CODE';
    die "session service cleanup callback is required\n" if ref($cleanup) ne 'CODE';
    die "session service attempt limit must be a positive integer\n"
      if !defined $maximum || $maximum !~ /\A[1-9][0-9]*\z/;
    for my $number ( 1 .. $maximum ) {
        my $result = $attempt->($number);
        die "session service start attempt $number returned an invalid result\n"
          if ref($result) ne 'HASH';
        return $result if !$result->{bind_collision};
        my $cleaned = $cleanup->($result);
        die "session service attempt $number collision child cleanup failed\n" if !$cleaned;
        die "session service kept colliding after $maximum bounded attempts\n"
          if $number == $maximum;
    }
    die "session service retry loop ended without a result\n";
}

# _is_explicit_port_bind_collision($log)
# Recognises address-in-use diagnostics and Windows access-denied output only
# when the exact requested endpoint has the fixture as its sole owner.
# Inputs are the service log and optional endpoint/owner evidence; output is
# true only for an explicit collision or a proven Windows test-held collision.
sub _is_explicit_port_bind_collision {
    # Windows can report an occupied test-held port as Permission denied.
    # That text is accepted only when the exact endpoint's sole owner is the
    # fixture process; unrelated access-denied failures remain fatal.
    my ( $log, $host, $port, $owners, $expected_owner ) = @_;
    return 0 if !defined $log || ref $log;
    return 1 if $log =~ /(?:Address already in use|Only one usage of each socket address)/i;
    return 0 if !defined $host || ref $host || !defined $port || $port !~ /\A[1-9][0-9]*\z/;
    return 0 if !defined $expected_owner || $expected_owner !~ /\A[1-9][0-9]*\z/;
    return 0 if ref($owners) ne 'ARRAY' || @{$owners} != 1;
    return 0 if !defined $owners->[0] || $owners->[0] != $expected_owner;
    my $host_pattern = quotemeta $host;
    my $port_pattern = quotemeta $port;
    return $log =~ /Unable to bind the websocket listener on $host_pattern:$port_pattern:\s*Permission denied\b/i
      ? 1 : 0;
}

# _classify_session_start_probe($status, $log, @collision_evidence)
# Classifies one source-bound startup probe, giving explicit child bind errors
# precedence over a response from a competing listener. Inputs are the HTTP
# status line, service log and optional host/port/owner evidence; output is
# collision, ready or not-ready.
sub _classify_session_start_probe {
    my ( $status, $log, @collision_evidence ) = @_;
    return 'collision' if _is_explicit_port_bind_collision( $log, @collision_evidence );
    return 'ready' if defined $status && $status =~ /\AHTTP\/1\.1 101\b/;
    return 'not-ready';
}

# _wait_for_session_start($port, $address, $host_header, $local_addr, $log, $seconds)
# Waits for a successful WebSocket handshake or a logged port bind collision.
# A Windows Permission denied entry additionally needs the exact fixture-owned
# endpoint before the wait reports a collision.
# Inputs are destination port/address, Host header, source address, log path and
# timeout; output is socket/status/raw response and an explicit collision flag.
sub _wait_for_session_start {
    my ( $port, $address, $host_header, $local_addr, $log_path, $seconds ) = @_;
    die "session startup probe requires a positive timeout\n"
      if !defined $seconds || $seconds <= 0;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    my ( $last_status, $last_response );
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        my $log = _read_file($log_path);
        my @collision_evidence;
        if ( defined $log && $log =~ /Permission denied/i ) {
            my $owners = _listener_owner_snapshot($port);
            @collision_evidence = ( $address, $port, $owners, $$ ) if $owners;
        }
        return ( undef, $last_status, $last_response, 1 )
          if _is_explicit_port_bind_collision( $log, @collision_evidence );
        my ( $socket, $status, undef, undef, $response_head ) = Local::WebSocketProbe::ws_handshake(
            $port,
            host        => $address,
            host_header => $host_header,
            local_addr  => $local_addr,
        );
        my $probe_log = _read_file($log_path);
        my @probe_collision_evidence;
        if ( defined $probe_log && $probe_log =~ /Permission denied/i ) {
            my $owners = _listener_owner_snapshot($port);
            @probe_collision_evidence = ( $address, $port, $owners, $$ ) if $owners;
        }
        my $classification = _classify_session_start_probe( $status, $probe_log, @probe_collision_evidence );
        if ( $classification eq 'collision' ) {
            close $socket if $socket;
            return ( undef, $status, $response_head, 1 );
        }
        if ( $socket && $classification eq 'ready' ) {
            return ( $socket, $status, $response_head, 0 );
        }
        close $socket if $socket;
        ( $last_status, $last_response ) = ( $status, $response_head );
        sleep 0.05;
    }
    return ( undef, $last_status, $last_response, 0 );
}

# _start_public_session_service_with_port_retry(%args)
# Starts d2 serve and retries only an explicit companion bind collision, using
# fresh web/WebSocket ports after exact child cleanup. Inputs include config,
# executable paths, home, address, ports and log path; output includes the
# final service process, ports, log and first successful source-bound handshake.
sub _start_public_session_service_with_port_retry {
    my (%args) = @_;
    for my $required (qw(address config dashboard repo_root home web_port ws_port log_file)) {
        die "public session startup requires $required\n" if !defined $args{$required};
    }
    my ( $web_port, $ws_port ) = @args{qw(web_port ws_port)};
    my %seen_ports = map { $_ => 1 } ( $web_port, $ws_port );
    return _retry_session_port_collision(
        sub {
            my ($attempt_number) = @_;
            if ( $attempt_number > 1 ) {
                ( $web_port, $ws_port ) = _reserve_distinct_ports(
                    $args{address}, keys %seen_ports,
                );
                @seen_ports{ ( $web_port, $ws_port ) } = ( 1, 1 );
            }
            my $attempt_log = $attempt_number == 1
              ? $args{log_file}
              : File::Spec->catfile( $args{home}, "issue595-revoke-serve-attempt-$attempt_number.log" );
            $args{config}->save_global(
                { web => { host => $args{address}, port => $web_port, websocket_port => $ws_port } }
            );
            my $pid = spawn(
                [ $^X, "-I$args{repo_root}/lib", "-I$args{repo_root}/blib/lib",
                  "-I$args{repo_root}/blib/arch", $args{dashboard}, 'serve', '--foreground',
                  '--host', $args{address}, '--port', $web_port ],
                { cwd => $args{home}, env => { HOME => $args{home} },
                  stdout => $attempt_log, stderr => $attempt_log, process_group => 1 },
            );
            return {
                bind_collision => 0,
                pid            => $pid,
                web_port       => $web_port,
                ws_port        => $ws_port,
                log_file       => $attempt_log,
            } if !$pid;
            my ( $probe, $status, $response_head, $collision ) = _wait_for_session_start(
                $ws_port, $args{address}, "127.0.0.1:$ws_port", $args{address}, $attempt_log, 60,
            );
            return {
                bind_collision => $collision,
                attempt_number => $attempt_number,
                pid            => $pid,
                web_port       => $web_port,
                ws_port        => $ws_port,
                log_file       => $attempt_log,
                handshake      => $probe,
                status         => $status,
                response_head  => $response_head,
            };
        },
        sub {
            my ($failed_attempt) = @_;
            return _stop_exact_child( $failed_attempt->{pid} );
        },
        3,
    );
}

# _read_file($path)
# Reads a short service log for failure diagnostics. Input is a file path;
# output is file text or an empty string when the log is unreadable.
sub _read_file {
    my ($path) = @_;
    open my $fh, '<', $path or return q{};
    my $text = do { local $/; <$fh> };
    close $fh or die "cannot close '$path': $!";
    return defined $text ? $text : q{};
}

# _process_snapshot($pid)
# Reports the exact fixture-owned service process state at a failed readiness
# probe. Input is the spawned service PID; output is compact command, state and
# parent data or an unavailable marker when procfs has no entry.
sub _process_snapshot {
    my ($pid) = @_;
    return 'pid unavailable' if !defined $pid || !$pid;
    return 'spawned pid=' . $pid . ' state=' . ( process_exited($pid) ? 'exited' : 'running' );
}

# _listener_owner_snapshot($port)
# Reads the listener owner array for one fixture port without changing its
# shape. Input is the fixture port; output is an array reference or undef when
# owner inspection fails or returns an unexpected value.
sub _listener_owner_snapshot {
    my ($port) = @_;
    my $owners = eval { Local::WebSocketProbe::listener_owners($port) };
    return if $@ || ref $owners ne 'ARRAY';
    return $owners;
}

# _listener_owners_diagnostic($port, $label)
# Captures listener-owner data for a diagnostic without hiding the original
# assertion failure. Input is the listener port and output label; output is a
# formatted owner list or an explicit inspection-error string.
sub _listener_owners_diagnostic {
    my ( $port, $label ) = @_;
    my $owners;
    my $inspected = eval {
        $owners = Local::WebSocketProbe::listener_owners($port);
        1;
    };
    if ( !$inspected ) {
        my $error = $@ || 'unknown listener-owner inspection failure';
        $error =~ s/\s+\z//;
        return "$label inspection failed: $error";
    }
    return "$label=[" . join( q{,}, @{$owners} ) . ']';
}

# _shell_quote($value)
# Quotes one argument for the POSIX command string required by Capture::Tiny.
# Input is one scalar argument; output is a POSIX-shell-safe single-quoted value.
sub _shell_quote {
    my ($value) = @_;
    $value =~ s/'/'\\''/g;
    return "'$value'";
}

# _wait_for_handshake($port, $address, $cookie)
# Retries a WebSocket handshake against one local address.
# Inputs are port, connect address, optional cookie and Host header, timeout,
# and optional local source address; output is socket, status and response bytes
# for exact failure diagnostics.
sub _wait_for_handshake {
    my ( $port, $address, $cookie_value, $host_header, $seconds, $local_addr ) = @_;
    $seconds = 5 if !defined $seconds;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    my ( $socket, $status, $response_head );
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        ( $socket, $status, undef, undef, $response_head ) = Local::WebSocketProbe::ws_handshake(
            $port,
            host        => $address,
            host_header => ( $host_header // "127.0.0.1:$port" ),
            ( defined $local_addr ? ( local_addr => $local_addr ) : () ),
            ( defined $cookie_value ? ( cookie => $cookie_value ) : () ),
        );
        return ( $socket, $status, $response_head ) if $socket && defined $status;
        close $socket if $socket;
        sleep 0.05;
    }
    return ( undef, $status, $response_head );
}

# _public_login_cookie($address, $port, $source, $username, $password)
# Posts credentials to the public login route from one explicitly bound IPv4
# address and extracts the session cookie returned by the running service. The
# loopback Host keeps the login redirect inside the server's host allowlist;
# source-address binding remains independent and exercises the non-loopback gate.
# Input: service address, HTTP port, local source address, username and password.
# Output: HTTP status, dashboard cookie or undef, observed local source and raw
#        response text.
sub _public_login_cookie {
    my ( $address, $port, $source, $username, $password ) = @_;
    my $body = "username=$username&password=$password";
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 30;
    my ( $socket, $connect_error );
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        $socket = IO::Socket::IP->new(
            LocalHost => $source,
            PeerHost  => $address,
            PeerPort  => $port,
            Type      => SOCK_STREAM,
            Proto     => 'tcp',
            Timeout   => 1,
        );
        if ($socket) {
            my $socket_error = $socket->getsockopt( SOL_SOCKET, SO_ERROR );
            if ( !defined $socket_error || $socket_error !~ /\A[0-9]+\z/ ) {
                my $inspection_error = "$!" || 'SO_ERROR was not a decimal value';
                close $socket or die "cannot close uninspectable public login socket: $!\n";
                die "cannot inspect public login socket SO_ERROR: $inspection_error\n";
            }
            my $error_number = 0 + $socket_error;
            my $probe_state = _listener_probe_state( $error_number, $socket->peername );
            if ( $probe_state eq 'connected' ) {
                last;
            }
            close $socket or die "cannot close unconfirmed public login socket: $!";
            $socket = undef;
            $connect_error = "socket state=$probe_state SO_ERROR=$error_number";
        }
        else {
            $connect_error = "$!";
        }
        sleep 0.05;
    }
    return ( undef, undef, undef, "cannot connect to public login route: "
          . ( $connect_error || 'connection deadline elapsed' ) )
      if !$socket;
    my $observed_source = $socket->sockhost;
    my $request = join "\r\n",
      "POST /login HTTP/1.1",
      "Host: 127.0.0.1:$port",
      'Content-Type: application/x-www-form-urlencoded',
      'Content-Length: ' . length($body),
      'Connection: close',
      '',
      $body;
    print {$socket} $request or do {
        my $error = "cannot send public login POST: $!";
        close $socket;
        return ( undef, undef, $observed_source, $error );
    };
    shutdown $socket, 1 or do {
        my $error = "cannot finish public login POST: $!";
        close $socket;
        return ( undef, undef, $observed_source, $error );
    };
    my ( $response, $read_error ) = _read_http_response(
        $socket, clock_gettime(CLOCK_MONOTONIC) + 30 );
    if ( defined $read_error ) {
        close $socket;
        return ( undef, undef, $observed_source, "$read_error\n$response" );
    }
    close $socket or die "cannot close public login socket: $!";
    my ($status) = $response =~ /\AHTTP\/1\.[01]\s+(\d{3})\b/;
    my ($cookie_id) = $response =~ /^Set-Cookie:\s*dashboard_session=([^;\r\n]+)/im;
    my $cookie = defined $cookie_id ? "dashboard_session=$cookie_id" : undef;
    return ( $status, $cookie, $observed_source, $response );
}

# _read_http_response($socket, $deadline)
# Reads a public HTTP response without blocking beyond its absolute monotonic
# deadline. Inputs are a connected socket and deadline; output is response bytes
# and an optional diagnostic string.
sub _read_http_response {
    my ( $socket, $deadline ) = @_;
    die "HTTP response read requires a connected socket and deadline\n"
      if !$socket || !defined $deadline || $deadline <= 0;
    my $selector = IO::Select->new($socket);
    my $response = q{};
    while (1) {
        my $remaining = $deadline - clock_gettime(CLOCK_MONOTONIC);
        return ( $response, 'public HTTP response deadline expired' ) if $remaining <= 0;
        return ( $response, 'public HTTP response deadline expired' )
          if !$selector->can_read($remaining);
        my $chunk = q{};
        my $read = sysread( $socket, $chunk, 4096 );
        return ( $response, "cannot read public HTTP response: $!" ) if !defined $read;
        return ( $response, undef ) if $read == 0;
        $response .= $chunk;
    }
}

# _wait_for_listener_gone($address, $port, $seconds)
# Probes the public WebSocket port until an explicit refusal or a monotonic
# deadline. Inputs are a bound IPv4 address, TCP port and duration; output is
# true only for an explicit connection refusal and false when the deadline ends.
sub _wait_for_listener_gone {
    my ( $address, $port, $seconds ) = @_;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    my $last_probe_error;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        my $probe = IO::Socket::IP->new(
            PeerHost => $address, PeerPort => $port, Type => SOCK_STREAM,
            Proto => 'tcp', Timeout => 0.2,
        );
        if ($probe) {
            my $socket_error = $probe->getsockopt( SOL_SOCKET, SO_ERROR );
            if ( !defined $socket_error || $socket_error !~ /\A[0-9]+\z/ ) {
                my $inspection_error = "$!" || 'SO_ERROR was not a decimal value';
                close $probe or die "cannot close uninspectable listener probe: $!\n";
                die "cannot inspect listener probe SO_ERROR: $inspection_error\n";
            }
            my $error_number = 0 + $socket_error;
            my $peer_name = $probe->peername;
            my $probe_state = _listener_probe_state( $error_number, $peer_name );
            close $probe or die "cannot close listener probe: $!";
            return 1 if $probe_state eq 'refused';
            $last_probe_error = $error_number if $probe_state eq 'error';
            Time::HiRes::sleep(0.05);
            next;
        }
        my $connect_error = 0 + $!;
        return 1 if $connect_error == ECONNREFUSED;
        $last_probe_error = $connect_error;
        Time::HiRes::sleep(0.05);
    }
    $! = $last_probe_error if defined $last_probe_error;
    return 0;
}

# _listener_probe_state($socket_error, $peer_name)
# Classifies a timed socket using SO_ERROR and its peer address. Inputs are the
# numeric SO_ERROR and peer name or undef; output is connected, refused,
# pending, or error.
sub _listener_probe_state {
    my ( $socket_error, $peer_name ) = @_;
    die "listener probe socket error is undefined\n" if !defined $socket_error;
    return 'refused' if $socket_error == ECONNREFUSED;
    return 'error' if $socket_error != 0;
    return defined $peer_name ? 'connected' : 'pending';
}

# _original_listener_owners_gone($before, $after)
# Confirms no process that owned the fixture port before shutdown still owns it.
# Inputs are sorted pre-shutdown and post-shutdown owner arrays; output is true
# when the pre-shutdown set is non-empty and every original owner is absent.
sub _original_listener_owners_gone {
    my ( $before, $after ) = @_;
    return 0 if ref $before ne 'ARRAY' || !@{$before} || ref $after ne 'ARRAY';
    my %after = map { $_ => 1 } @{$after};
    return 0 if grep { $after{$_} } @{$before};
    return 1;
}

# _wait_for_original_listener_owners_gone($before, $port, $seconds)
# Polls listener ownership until every pre-shutdown process is gone or the
# deadline expires. Inputs are original owner PIDs, port and timeout; output is
# a boolean plus the final observed owner PID array.
sub _wait_for_original_listener_owners_gone {
    my ( $before, $port, $seconds ) = @_;
    die "listener owner shutdown wait requires owner array, port and positive timeout\n"
      if ref $before ne 'ARRAY' || !defined $port || $port !~ /\A[1-9][0-9]*\z/
      || !defined $seconds || $seconds <= 0;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    my $after = [];
    while (1) {
        $after = Local::WebSocketProbe::listener_owners($port);
        return ( 1, $after ) if _original_listener_owners_gone( $before, $after );
        last if clock_gettime(CLOCK_MONOTONIC) >= $deadline;
        sleep 0.05;
    }
    return ( 0, $after );
}

# _wait_for_payload($socket, $pattern, $seconds, $received, $frames)
# Reads text WebSocket envelopes until one payload matches or the deadline ends.
# Inputs are a socket, payload regex, positive duration and optional scalar array
# reference and optional frame diagnostic array; output is payload or undef,
# with observed text payloads and frame summaries appended.
sub _wait_for_payload {
    my ( $socket, $pattern, $seconds, $received, $frames ) = @_;
    my $decoder = JSON::XS->new->allow_nonref;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        my ( $opcode, $frame ) = Local::WebSocketProbe::ws_recv_frame($socket, 1);
        if ( defined $opcode && ref $frames eq 'ARRAY' ) {
            push @{$frames}, "opcode=$opcode bytes=" . ( defined $frame ? length($frame) : 0 );
        }
        next if !defined $opcode || $opcode != 1;
        my $envelope = eval { $decoder->decode($frame) };
        next if !$envelope || ref $envelope ne 'HASH' || !exists $envelope->{payload};
        my $payload = $envelope->{payload};
        push @{$received}, $payload if ref $received eq 'ARRAY' && defined $payload && !ref $payload;
        return $payload if defined $payload && !ref $payload && $payload =~ $pattern;
    }
    return undef;
}

# _stop_exact_child($pid)
# Sends TERM to the exact still-owned spawn child, escalates to KILL while it is unreaped,
# and waits under monotonic bounds. Input is a spawn PID; output is successful reap status.
sub _stop_exact_child {
    my ($pid) = @_;
    return 0 if !defined $pid || !$pid;
    if ( !process_exited($pid) ) {
        terminate_process( $pid, 'TERM' );
        my $deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
        while ( !process_exited($pid) && clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
            sleep 0.05;
        }
    }
    if ( !process_exited($pid) ) {
        terminate_process( $pid, 'KILL' );
        my $deadline = clock_gettime(CLOCK_MONOTONIC) + 3;
        while ( !process_exited($pid) && clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
            sleep 0.05;
        }
    }
    return 0 if !process_exited($pid);
    wait_process($pid);
    return 1;
}

__END__

=head1 NAME

t/1252-issue595-public-session-revocation.t - pin public non-loopback session gating and revocation

=head1 PURPOSE

Starts public C<d2 serve> on a routed non-loopback IPv4 address, proves that an invalid cookie is refused when starting a command subscription, proves a valid cookie can start that subscription from the same explicitly bound local source address stored in the session, then invokes the public session-revocation command and requires a named revocation refusal, a WebSocket close frame and transport closure on the already-open socket. Before shutdown it records a non-empty listener-owner set and afterward requires every original owner to be absent. A bounded TCP refusal probe is supplementary evidence; each returned socket is checked with SO_ERROR and its peer address before being accepted as connected. A replacement listener is accepted only when owner inspection identifies it as distinct from the original set. It separately records the current host-alias policy: the actual bound non-loopback Host is refused, while a trusted loopback Host alias can reach the service over a non-loopback peer connection.

=head1 WHY IT EXISTS

Issue 595 must preserve the 545 peer session gate and 573 session revocation through the companion move. A loopback client cannot prove the session gate because the documented loopback exemption intentionally allows it. This pin uses a real non-loopback peer and the public CLI command.

=head1 WHEN TO USE

Run this pin when changing the public WebSocket session gate, session revocation, service composition, or companion connection lifecycle.

=head1 HOW TO USE

  d2 exec prove -blv t/1252-issue595-public-session-revocation.t

The test selects the routed local IPv4 address without sending traffic to the route probe, creates a private temporary dashboard home, starts C<d2 serve>, and bounds handshake, payload and shutdown waits with monotonic deadlines. It holds the first WebSocket port to force a real startup collision, then accepts a retry only when the service log contains an explicit address-in-use diagnostic. On Windows, C<Permission denied> is accepted only when the exact logged host and port are still owned solely by this fixture. The failed serve child is stopped and reaped before a fresh, non-reused port pair is configured. A missing listener or failed source bind is still a test failure. The source probe explicitly binds to the selected non-loopback address and records the kernel-reported local source. The test posts credentials to the public C</login> route through a separate HTTP socket explicitly bound to that same address, verifies the returned cookie and source, and uses that public cookie for the live WebSocket subscription. The later valid-session client also binds to the stored address and is checked against it. For the session-gate steps it sends the service's currently trusted loopback Host alias because the current host policy rejects a non-loopback Host; a separate assertion pins that rejection. After revocation, the client reads the named C<session_revoked> refusal, reads the server close frame, and confirms the transport has closed. It skips the whole pin only when no routed non-loopback IPv4 source is available.

Failure diagnostics include service-process state and listener owners. Owner
inspection errors remain fatal and visible, while owner inspection failure
during startup polling is treated as missing collision evidence so it cannot
replace the underlying bind diagnostic. The public login response read has its
own monotonic deadline. Post-shutdown owner checks poll for the original
listener generation to disappear within a fixed bound, then distinguish it
from a new process that may reuse the same port.

=head1 WHAT USES IT

The Issue 595 pin-first workflow uses this file for public session-gate and live-revocation evidence.

=head1 EXAMPLES

Run only the public session-gate and revocation pin:

  d2 exec prove -blv t/1252-issue595-public-session-revocation.t

The live-revocation effect assertions are unconditional once a routed non-loopback source exists. If valid-session setup or the public revoke command fails, the refusal and close assertions fail; they are never converted to skips. The whole pin skips only when no routed non-loopback IPv4 source is available. Command output is diagnostic; a quiet successful command still has to close the socket. The final bounded probe checks the public port after service shutdown and validates SO_ERROR and the peer address for each successful socket object. This pin maps to Issue 595 AC4 and AC9.

=head2 Public login fixture

C<_public_login_cookie> sends the fixture's form-safe credential pair over HTTP
from the same explicit IPv4 source used by the WebSocket client. The returned
C<Set-Cookie> value becomes that client's cookie. This runs the service's real
session-creation path while keeping the source-address binding assertion
explicit.

=head1 LIMITS

This pin requires a routed non-loopback IPv4 address and does not prove threadless execution, TLS, the private control-channel protocol, or Windows/macOS process identity. The valid-cookie subscription and public revocation effects remain separate assertions. A skip is not evidence for the unsupported network/platform case.

=cut
