#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Capture::Tiny qw(capture);
use IO::Socket::INET;
use Test::More;
use Time::HiRes qw(CLOCK_MONOTONIC clock_gettime sleep);

use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Developer::Dashboard::Config;
use Developer::Dashboard::GoRoutine qw(spawn process_exited wait_process terminate_process);
use Developer::Dashboard::PathRegistry;
use Local::WebSocketProbe;

require Developer::Dashboard::WebSocket;

if ( @ARGV && $ARGV[0] eq '--issue595-term-driver' ) {
    shift @ARGV;
    _run_term_driver(@ARGV);
    exit 0;
}

plan skip_all => 'lsof is required to inspect only this fixture listener port'
  if $^O ne 'MSWin32' && !grep { -x File::Spec->catfile( $_, 'lsof' ) } File::Spec->path;

my $neighbour_cleanup_ok = eval {
    _stop_neighbour_for_end( bless( {}, 'Local::Issue595::FailingStop' ), undef, undef );
    1;
};
my $neighbour_cleanup_error = $@;
ok( !$neighbour_cleanup_ok && $neighbour_cleanup_error =~ /fixture neighbour stop failed/,
    'END cleanup surfaces a neighbour stop failure' );

my @cleanup_attempts;
my $cleanup_sequence_ok = eval {
    _run_cleanup_steps(
        [
            [ 'primary service stop', sub {
                push @cleanup_attempts, 'primary';
                die "fixture primary stop failed\n";
            } ],
            [ 'neighbour stop', sub { push @cleanup_attempts, 'neighbour'; return 1 } ],
            [ 'TERM driver cleanup', sub { push @cleanup_attempts, 'term'; return 1 } ],
            [ 'INT driver cleanup', sub { push @cleanup_attempts, 'interrupt'; return 1 } ],
        ]
    );
    1;
};
my $cleanup_sequence_error = $@;
ok( !$cleanup_sequence_ok,
    'cleanup reports a primary service stop failure after attempting every cleanup action' );
is_deeply( \@cleanup_attempts, [qw(primary neighbour term interrupt)],
    'a primary stop failure does not prevent neighbour or TERM/INT cleanup' );
like( $cleanup_sequence_error, qr/primary service stop: fixture primary stop failed/,
    'the aggregated cleanup error preserves the original primary stop failure' );

my $clean_start_server = bless {}, 'Local::Issue595::FailedStart';
my $clean_start_result = eval { _stop_failed_companion_start($clean_start_server); 1 };
ok( $clean_start_result, 'a failed occupied-port start is stopped before retry' );
is( $clean_start_server->{stop_calls}, 1, 'the failed controller receives one stop check' );
my $unclean_start_server = bless { fail_stop => 1 }, 'Local::Issue595::FailedStart';
my $unclean_start_result = eval { _stop_failed_companion_start($unclean_start_server); 1 };
ok( !$unclean_start_result && $@ =~ /failed-start cleanup was not confirmed/,
    'an unconfirmed occupied-port cleanup prevents retry' );
is( $unclean_start_server->{stop_calls}, 1,
    'the cleanup failure is surfaced without retrying the stop check' );
my $stopped_companion = bless { pid => 41003 }, 'Local::Issue595::Companion';
my $clearing_start_server = bless { companion => $stopped_companion }, 'Local::Issue595::ClearingStart';
my $captured_failed_pid = eval { _stop_failed_companion_start($clearing_start_server) };
is( $captured_failed_pid, 41003,
    'failed-start cleanup returns the companion PID captured before controller stop' );
ok( !defined $clearing_start_server->{companion},
    'the confirmed failed-start stop clears its companion reference' );
my $false_start_server = bless {}, 'Local::Issue595::FalseStart';
my $false_start_result = eval { _stop_failed_companion_start($false_start_server); 1 };
ok( !$false_start_result && $@ =~ /stop returned false without an error message/,
    'a false stop result prevents replacing the failed controller' );

my $requested_bind_error =
  'Unable to bind the websocket listener on 127.0.0.1:54321: Address already in use';
my $requested_windows_bind_error =
  'Unable to bind the websocket listener on 127.0.0.1:54321: Permission denied';
ok( _retry_is_exact_occupied_port_collision(
        $requested_bind_error, '127.0.0.1', 54321, [ 41001 ], 41001,
    ),
    'an explicit bind error for the requested port and exact neighbour permits retry' );
ok( _retry_is_exact_occupied_port_collision(
        $requested_windows_bind_error, '127.0.0.1', 54321, [ 41001 ], 41001,
    ),
    'Windows access-denied bind output permits retry only for the exact owned port' );
ok( !_retry_is_exact_occupied_port_collision(
        'Unable to bind the websocket listener on 127.0.0.1:54322: Permission denied',
        '127.0.0.1', 54321, [ 41001 ], 41001,
    ),
    'Windows access-denied output for a different port does not permit retry' );
ok( !_retry_is_exact_occupied_port_collision(
        'Unable to bind the websocket listener on 127.0.0.2:54321: Permission denied',
        '127.0.0.1', 54321, [ 41001 ], 41001,
    ),
    'Windows access-denied output for a different host does not permit retry' );
ok( !_retry_is_exact_occupied_port_collision(
        'Unable to bind the websocket listener on 127.0.0.1:54322: Address already in use',
        '127.0.0.1', 54321, [ 41001 ], 41001,
    ),
    'a bind error naming a different port does not permit retry' );
ok( !_retry_is_exact_occupied_port_collision(
        'Unable to bind the websocket listener on 127.0.0.2:54321: Address already in use',
        '127.0.0.1', 54321, [ 41001 ], 41001,
    ),
    'a bind error naming a different host does not permit retry' );
ok( !_retry_is_exact_occupied_port_collision(
        $requested_windows_bind_error, '127.0.0.1', 54321, [ 41002 ], 41001,
    ),
    'Windows access-denied output from another process does not permit retry' );
ok( !_retry_is_exact_occupied_port_collision(
        $requested_windows_bind_error, '127.0.0.1', 54321, [ 41001, 41002 ], 41001,
    ),
    'Windows access-denied output with multiple listener owners does not permit retry' );
ok( !_retry_is_exact_occupied_port_collision(
        $requested_bind_error . "\nWebSocket startup cleanup also failed: companion still running\n",
        '127.0.0.1', 54321, [ 41001 ], 41001,
    ),
    'an occupied-port bind error with failed startup cleanup does not permit retry' );

my $repo_root = File::Spec->catdir( $Bin, '..' );
my $home = tempdir( CLEANUP => 1 );
my $neighbour_home = tempdir( CLEANUP => 1 );
my ( $server, $neighbour );
my ( $term_driver_pid, $term_companion_pid );
my ( $neighbour_port, $neighbour_pid );
my ( $server_started, $neighbour_started ) = ( 0, 0 );
my $server_crash_reaped = 0;
my ( $interrupt_driver_pid, $interrupt_companion_pid );

END {
    local $?;
    _run_cleanup_steps(
        [
            [ 'monitored service stop', sub {
                if ( $server_started && $server && !$server_crash_reaped ) {
                    # Cleanup goes through the owning controller. The known
                    # crash path is the only case skipped above.
                    $server->stop;
                }
                return 1;
            } ],
            [ 'neighbour stop', sub {
                _stop_neighbour_for_end( $neighbour, $neighbour_port, $neighbour_pid )
                  if $neighbour_started && $neighbour;
                return 1;
            } ],
            [ 'TERM driver cleanup', sub {
                if ( defined $term_driver_pid && $term_driver_pid > 0
                    && !process_exited($term_driver_pid) )
                {
                    terminate_process( $term_driver_pid, 'KILL' );
                    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
                    while ( !process_exited($term_driver_pid)
                        && clock_gettime(CLOCK_MONOTONIC) < $deadline )
                    {
                        sleep 0.05;
                    }
                }
                wait_process($term_driver_pid)
                  if defined $term_driver_pid && $term_driver_pid > 0 && process_exited($term_driver_pid);
                return 1;
            } ],
            [ 'TERM companion cleanup', sub {
                if ( defined $term_companion_pid && $term_companion_pid > 0 ) {
                    my $companion_deadline = clock_gettime(CLOCK_MONOTONIC) + 10;
                    while ( !process_exited($term_companion_pid)
                        && clock_gettime(CLOCK_MONOTONIC) < $companion_deadline )
                    {
                        sleep 0.05;
                    }
                    die "fixture-owned companion $term_companion_pid survived parent-pipe cleanup\n"
                      if !process_exited($term_companion_pid);
                }
                return 1;
            } ],
            [ 'INT driver cleanup', sub {
                if ( defined $interrupt_driver_pid && $interrupt_driver_pid > 0
                    && !process_exited($interrupt_driver_pid) )
                {
                    terminate_process( $interrupt_driver_pid, 'KILL' );
                    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
                    while ( !process_exited($interrupt_driver_pid)
                        && clock_gettime(CLOCK_MONOTONIC) < $deadline )
                    {
                        sleep 0.05;
                    }
                }
                wait_process($interrupt_driver_pid)
                  if defined $interrupt_driver_pid && $interrupt_driver_pid > 0
                  && process_exited($interrupt_driver_pid);
                return 1;
            } ],
            [ 'INT companion cleanup', sub {
                if ( defined $interrupt_companion_pid && $interrupt_companion_pid > 0 ) {
                    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 10;
                    while ( !process_exited($interrupt_companion_pid)
                        && clock_gettime(CLOCK_MONOTONIC) < $deadline )
                    {
                        sleep 0.05;
                    }
                    die "fixture-owned SIGINT companion $interrupt_companion_pid survived parent-pipe cleanup\n"
                      if !process_exited($interrupt_companion_pid);
                }
                return 1;
            } ],
        ]
    );
}

my $paths = _paths_for($home);
$server = Developer::Dashboard::WebSocket->new( paths => $paths, setup_seconds => 30 );
my $started = eval { $server->start; 1 };
my $start_error = $@;
$server_started = $started ? 1 : 0;
ok( $started, 'the monitored WebSocket service starts' ) or diag $start_error;
my $port = $started ? $server->port : undef;
my $companion_pid = $started ? $server->{companion}->pid : undef;
ok( defined $companion_pid && $companion_pid > 0,
    'the monitored service exposes the exact companion process it owns' );
my $companion_identity = defined $companion_pid ? _process_record($companion_pid) : undef;
ok( $companion_identity && defined $companion_identity->{generation},
    'the exact companion process generation is recorded before crash injection' );
my $reused_companion_identity = $companion_identity
  ? { %{$companion_identity}, generation => $companion_identity->{generation} . '-reused' }
  : undef;
ok( !_same_process_generation( $companion_identity, $reused_companion_identity ),
    'a reused PID with a different creation generation is rejected' );
my $owners_before = defined $port ? Local::WebSocketProbe::listener_owners($port) : [];
ok( @{$owners_before}, 'the monitored port has an observed listener before the companion crash' );
is_deeply( $owners_before, [ defined $companion_pid ? $companion_pid : () ],
    'the companion is the sole observed owner of its listener' );
my ( $client, $status ) = defined $port
  ? Local::WebSocketProbe::ws_handshake($port)
  : ( undef, undef );
ok( $client && ( $status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the exact companion serves a real WebSocket upgrade before failure' );
close $client if $client;

$neighbour = Developer::Dashboard::WebSocket->new( paths => _paths_for($neighbour_home), setup_seconds => 30 );
my $neighbour_started_ok = eval { $neighbour->start; 1 };
my $neighbour_start_error = $@;
$neighbour_started = $neighbour_started_ok ? 1 : 0;
ok( $neighbour_started_ok, 'an independent neighbour WebSocket service starts' )
  or diag $neighbour_start_error;
$neighbour_port = $neighbour_started_ok ? $neighbour->port : undef;
$neighbour_pid = $neighbour_started_ok ? $neighbour->{companion}->pid : undef;
my $neighbour_owners = defined $neighbour_port
  ? Local::WebSocketProbe::listener_owners($neighbour_port)
  : [];
ok( @{$neighbour_owners}, 'the neighbour port has an observed listener before failure' );
is_deeply( $neighbour_owners, [ defined $neighbour_pid ? $neighbour_pid : () ],
    'the neighbour listener has its own observed companion owner' );
my ( $neighbour_client, $neighbour_status ) = defined $neighbour_port
  ? Local::WebSocketProbe::ws_handshake($neighbour_port)
  : ( undef, undef );
ok( $neighbour_client && ( $neighbour_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the neighbour serves a real WebSocket upgrade before failure' );
close $neighbour_client if $neighbour_client;

my $current_companion_identity = defined $companion_pid ? _process_record($companion_pid) : undef;
my $same_companion_generation = _same_process_generation(
    $companion_identity, $current_companion_identity );
ok( $same_companion_generation,
    'the companion PID still identifies the originally recorded process generation' );
my $owners_before_kill = defined $port ? Local::WebSocketProbe::listener_owners($port) : [];
my $companion_is_sole_owner = defined $companion_pid
  && @{$owners_before_kill} == 1
  && $owners_before_kill->[0] == $companion_pid ? 1 : 0;
ok( $companion_is_sole_owner,
    'the recorded companion is still the sole owner immediately before crash injection' );
my $companion_killed = $same_companion_generation && $companion_is_sole_owner
  ? terminate_process( $companion_pid, 'KILL' )
  : 0;
ok( $companion_killed, 'the fixture terminates only the recorded companion process' );
my $companion_exit_deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
while ( defined $companion_pid && !process_exited($companion_pid)
    && clock_gettime(CLOCK_MONOTONIC) < $companion_exit_deadline ) {
    sleep 0.05;
}
my $companion_exited = defined $companion_pid && process_exited($companion_pid) ? 1 : 0;
ok( $companion_exited, 'the recorded companion process has exited' );

my $restart_result = eval { $server->start; 1 };
my $crash_report = $@;
$server_crash_reaped = 1
  if defined $companion_pid
  && $crash_report =~ /WebSocket companion \Q$companion_pid\E exited with status (?!0)\d+; serving teardown was not proven stopped/;
ok( !$restart_result, 'the owning WebSocket server refuses to hide a crashed companion' )
  or diag 'unexpected start result after companion crash';
like( $crash_report,
    defined $companion_pid
      ? qr/WebSocket companion \Q$companion_pid\E exited with status (?!0)\d+; serving teardown was not proven stopped/
      : qr/WebSocket companion .* exited with status (?!0)\d+; serving teardown was not proven stopped/,
    'the loud crash report names the exact failed companion generation and nonzero status' );

my $listener_deadline = clock_gettime(CLOCK_MONOTONIC) + 10;
my $owners_after_crash = defined $port ? Local::WebSocketProbe::listener_owners($port) : [];
while ( defined $port && @{$owners_after_crash} && clock_gettime(CLOCK_MONOTONIC) < $listener_deadline ) {
    sleep 0.05;
    $owners_after_crash = Local::WebSocketProbe::listener_owners($port);
}
is_deeply( $owners_after_crash, [],
    'the failed companion releases its listener within ten seconds' );
ok( defined $neighbour_pid && !process_exited($neighbour_pid),
    'companion failure leaves the neighbour process alive' );
is_deeply( defined $neighbour_port ? Local::WebSocketProbe::listener_owners($neighbour_port) : [],
    $neighbour_owners, 'companion failure leaves the neighbour listener owner unchanged' );
my ( $neighbour_after_client, $neighbour_after_status ) = defined $neighbour_port
  ? Local::WebSocketProbe::ws_handshake($neighbour_port)
  : ( undef, undef );
ok( $neighbour_after_client && ( $neighbour_after_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the neighbour still serves WebSocket upgrades after companion failure' );
close $neighbour_after_client if $neighbour_after_client;

my $term_home = tempdir( CLEANUP => 1 );
my $term_ready = File::Spec->catfile( $term_home, 'term-ready.txt' );
my $term_blocked_port = $neighbour_port;
my $term_port;
$term_driver_pid = spawn(
    [ $^X, "-I$repo_root/lib", "-I$repo_root/blib/lib", "-I$repo_root/blib/arch",
      $0, '--issue595-term-driver', $term_home, $term_blocked_port, $term_ready, $neighbour_pid ],
    { cwd => $repo_root, env => { HOME => $term_home } },
);
ok( defined $term_driver_pid && $term_driver_pid > 0,
    'the signal-path service parent starts as a fixture-owned process' );
my $ready_line = _wait_for_ready( $term_ready, 60, $term_driver_pid );
my ( $ready_port, $ready_companion ) = defined $ready_line
  ? $ready_line =~ /\AREADY ([1-9][0-9]*) ([1-9][0-9]*)\z/
  : ();
$term_port = $ready_port if defined $ready_port;
$term_companion_pid = $ready_companion if defined $ready_companion;
ok( defined $ready_port && $ready_port != $term_blocked_port,
    'an occupied requested port is retried and the signal-path parent reports its new ready port' );
is_deeply( Local::WebSocketProbe::listener_owners($term_blocked_port), [$neighbour_pid],
    'the occupied-port retry preserves the exact pre-existing neighbour owner' );
ok( defined $term_companion_pid && $term_companion_pid > 0,
    'the signal-path readiness report names its companion process' );
my $term_owners_before = defined $term_port ? Local::WebSocketProbe::listener_owners($term_port) : [];
ok( @{$term_owners_before}, 'the signal-path port has an observed listener before termination' );
is_deeply( $term_owners_before,
    [ defined $term_companion_pid ? $term_companion_pid : () ],
    'the signal-path companion alone owns the reported listener before termination' );

my $term_sent = defined $term_driver_pid && !process_exited($term_driver_pid)
  ? terminate_process( $term_driver_pid, 'TERM' ) : 0;
ok( $term_sent, 'the fixture terminates the owning parent through the TERM path' );
my $parent_exit_deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
while ( defined $term_driver_pid && !process_exited($term_driver_pid)
    && clock_gettime(CLOCK_MONOTONIC) < $parent_exit_deadline ) {
    sleep 0.05;
}
my $parent_exited = defined $term_driver_pid && process_exited($term_driver_pid) ? 1 : 0;
if ($parent_exited) {
    wait_process($term_driver_pid);
    $term_driver_pid = undef;
}
ok( $parent_exited, 'the exact signal-path parent exits and is reaped' );

my $term_cleanup_deadline = clock_gettime(CLOCK_MONOTONIC) + 10;
my $term_owners_after = defined $term_port ? Local::WebSocketProbe::listener_owners($term_port) : [];
my $term_companion_exited = defined $term_companion_pid ? process_exited($term_companion_pid) : 0;
while ( clock_gettime(CLOCK_MONOTONIC) < $term_cleanup_deadline
    && ( @{$term_owners_after} || !$term_companion_exited ) ) {
    sleep 0.05;
    $term_owners_after = defined $term_port ? Local::WebSocketProbe::listener_owners($term_port) : [];
    $term_companion_exited = defined $term_companion_pid ? process_exited($term_companion_pid) : 0;
}
is_deeply( $term_owners_after, [],
    'parent termination closes the companion listener within ten seconds' );
ok( $term_companion_exited,
    'parent termination ends the exact companion process without an orphan' );
ok( defined $neighbour_pid && !process_exited($neighbour_pid),
    'parent termination leaves the neighbour process alive' );
is_deeply( defined $neighbour_port ? Local::WebSocketProbe::listener_owners($neighbour_port) : [],
    $neighbour_owners, 'parent termination leaves the neighbour listener owner unchanged' );
my ( $term_neighbour_client, $term_neighbour_status ) = defined $neighbour_port
  ? Local::WebSocketProbe::ws_handshake($neighbour_port)
  : ( undef, undef );
ok( $term_neighbour_client && ( $term_neighbour_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the neighbour still serves WebSocket upgrades after parent termination' );
close $term_neighbour_client if $term_neighbour_client;

SKIP: {
    skip 'POSIX SIGINT is not available on Windows', 13 if $^O eq 'MSWin32';
    my $interrupt_home = tempdir( CLEANUP => 1 );
    my $interrupt_ready = File::Spec->catfile( $interrupt_home, 'interrupt-ready.txt' );
    my $interrupt_blocked_port = $neighbour_port;
    my $interrupt_port;
    $interrupt_driver_pid = spawn(
        [ $^X, "-I$repo_root/lib", "-I$repo_root/blib/lib", "-I$repo_root/blib/arch",
          $0, '--issue595-term-driver', $interrupt_home, $interrupt_blocked_port, $interrupt_ready,
          $neighbour_pid ],
        { cwd => $repo_root, env => { HOME => $interrupt_home } },
    );
    ok( defined $interrupt_driver_pid && $interrupt_driver_pid > 0,
        'the SIGINT-path service parent starts as a fixture-owned process' );
    my $interrupt_ready_line = _wait_for_ready( $interrupt_ready, 60, $interrupt_driver_pid );
    my ( $interrupt_ready_port, $interrupt_ready_companion ) = defined $interrupt_ready_line
      ? $interrupt_ready_line =~ /\AREADY ([1-9][0-9]*) ([1-9][0-9]*)\z/
      : ();
    $interrupt_port = $interrupt_ready_port if defined $interrupt_ready_port;
    $interrupt_companion_pid = $interrupt_ready_companion if defined $interrupt_ready_companion;
    ok( defined $interrupt_ready_port && $interrupt_ready_port != $interrupt_blocked_port,
        'the SIGINT-path parent retries an occupied requested port and reports a different port' );
    is_deeply( Local::WebSocketProbe::listener_owners($interrupt_blocked_port), [$neighbour_pid],
        'the SIGINT-path retry preserves the exact pre-existing neighbour owner' );
    ok( defined $interrupt_companion_pid && $interrupt_companion_pid > 0,
        'the SIGINT-path readiness report names its companion process' );
    my $interrupt_owners_before = defined $interrupt_port
      ? Local::WebSocketProbe::listener_owners($interrupt_port) : [];
    ok( @{$interrupt_owners_before}, 'the SIGINT-path port has an observed listener before interruption' );
    is_deeply( $interrupt_owners_before,
        [ defined $interrupt_companion_pid ? $interrupt_companion_pid : () ],
        'the SIGINT-path companion alone owns the reported listener before interruption' );

    my $interrupt_sent = defined $interrupt_driver_pid
      ? terminate_process( $interrupt_driver_pid, 'INT' ) : 0;
    ok( $interrupt_sent, 'the fixture sends SIGINT only to the owning parent' );
    my $interrupt_parent_deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
    while ( defined $interrupt_driver_pid && !process_exited($interrupt_driver_pid)
        && clock_gettime(CLOCK_MONOTONIC) < $interrupt_parent_deadline )
    {
        sleep 0.05;
    }
    my $interrupt_parent_exited = defined $interrupt_driver_pid && process_exited($interrupt_driver_pid) ? 1 : 0;
    if ($interrupt_parent_exited) {
        wait_process($interrupt_driver_pid);
        $interrupt_driver_pid = undef;
    }
    ok( $interrupt_parent_exited, 'the exact SIGINT-path parent exits and is reaped' );

    my $interrupt_cleanup_deadline = clock_gettime(CLOCK_MONOTONIC) + 10;
    my $interrupt_owners_after = defined $interrupt_port
      ? Local::WebSocketProbe::listener_owners($interrupt_port) : [];
    my $interrupt_companion_exited = defined $interrupt_companion_pid
      ? process_exited($interrupt_companion_pid) : 0;
    while ( clock_gettime(CLOCK_MONOTONIC) < $interrupt_cleanup_deadline
        && ( @{$interrupt_owners_after} || !$interrupt_companion_exited ) )
    {
        sleep 0.05;
        $interrupt_owners_after = defined $interrupt_port
          ? Local::WebSocketProbe::listener_owners($interrupt_port) : [];
        $interrupt_companion_exited = defined $interrupt_companion_pid
          ? process_exited($interrupt_companion_pid) : 0;
    }
    is_deeply( $interrupt_owners_after, [],
        'SIGINT closes the companion listener within ten seconds' );
    ok( $interrupt_companion_exited,
        'SIGINT ends the exact companion process without an orphan' );
    ok( defined $neighbour_pid && !process_exited($neighbour_pid),
        'SIGINT leaves the neighbour process alive' );
    is_deeply( defined $neighbour_port ? Local::WebSocketProbe::listener_owners($neighbour_port) : [],
        $neighbour_owners, 'SIGINT leaves the neighbour listener owner unchanged' );
    my ( $interrupt_neighbour_client, $interrupt_neighbour_status ) = defined $neighbour_port
      ? Local::WebSocketProbe::ws_handshake($neighbour_port)
      : ( undef, undef );
    ok( $interrupt_neighbour_client && ( $interrupt_neighbour_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
        'the neighbour still serves WebSocket upgrades after SIGINT' );
    close $interrupt_neighbour_client if $interrupt_neighbour_client;
}

my $neighbour_stopped = $neighbour_started ? eval { $neighbour->stop; 1 } : 0;
my $neighbour_stop_error = $@;
$neighbour_started = 0 if $neighbour_stopped;
ok( $neighbour_stopped, 'the surviving neighbour is explicitly stopped after the pins' )
  or diag $neighbour_stop_error;
my $neighbour_owners_after_stop = defined $neighbour_port
  ? Local::WebSocketProbe::listener_owners($neighbour_port)
  : [];
is_deeply( $neighbour_owners_after_stop, [],
    'the neighbour listener is released by its own confirmed stop' );

done_testing();

sub _paths_for {
    # Builds an isolated path registry and writes its local WebSocket config.
    # Inputs are a temporary home and optional fixed port; output is the registry.
    my ( $home_path, $configured_port ) = @_;
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $home_path,
        cwd             => $home_path,
        workspace_roots => [],
        project_roots   => [],
    );
    make_path( $paths->config_root );
    my $config = Developer::Dashboard::Config->for_paths($paths);
    $config->save_global(
        { web => { host => '127.0.0.1', websocket_port => defined $configured_port ? $configured_port : 0 } }
    );
    return $paths;
}

sub _process_record {
    # Reads the cross-platform parent and creation-generation identity for one process.
    # Input is a positive PID; output is { ppid, generation } or undef when absent.
    my ($pid) = @_;
    return undef if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    if ( $^O eq 'linux' ) {
        my $fh;
        if ( !open $fh, '<', "/proc/$pid/stat" ) {
            return undef if !-d "/proc/$pid";
            die "cannot read live process record /proc/$pid/stat: $!\n";
        }
        my $stat = do { local $/; <$fh> };
        close $fh or die "cannot close process record /proc/$pid/stat: $!\n";
        my ($tail) = defined $stat ? $stat =~ /\A\d+ \(.*\) (.*)\z/s : ();
        my @field = split ' ', $tail // q{};
        return undef if @field < 20 || $field[1] !~ /\A\d+\z/ || $field[19] !~ /\A\d+\z/;
        return { ppid => 0 + $field[1], generation => $field[19] };
    }
    if ( $^O eq 'MSWin32' ) {
        my $command = "try { \$p = Get-CimInstance Win32_Process -Filter 'ProcessId = $pid' -ErrorAction Stop; if (\$null -ne \$p) { \$created = [datetime]\$p.CreationDate; [Console]::Out.WriteLine(([string][int]\$p.ParentProcessId) + '|' + \$created.ToUniversalTime().Ticks) } } catch { [Console]::Error.WriteLine(\$_); exit 1 }";
        my ( $stdout, $stderr, $exit ) = capture {
            system( 'powershell.exe', '-NoProfile', '-NonInteractive', '-Command', $command );
        };
        die "cannot inspect Windows process $pid (exit $exit): $stderr\n" if $exit != 0;
        my ( $ppid, $generation ) = $stdout =~ /\A\s*(\d+)\|([^\r\n]+)\s*\z/;
        return undef if !defined $ppid || !defined $generation;
        return { ppid => 0 + $ppid, generation => $generation };
    }
    my ( $stdout, $stderr, $exit ) = capture {
        system( 'ps', '-p', $pid, '-o', 'ppid=', '-o', 'lstart=' );
    };
    return undef if $exit != 0 || $stdout !~ /\A\s*(\d+)\s+(.+?)\s*\z/s;
    return { ppid => 0 + $1, generation => $2 };
}

sub _same_process_generation {
    # Compares a saved process record with a fresh OS record before signalling.
    # Inputs are two process-record hash references; output is true only when
    # both parent identity and OS creation generation still match.
    my ( $expected, $current ) = @_;
    return 0 if ref($expected) ne 'HASH' || ref($current) ne 'HASH';
    return 0 if !defined $expected->{ppid} || !defined $current->{ppid};
    return 0 if !defined $expected->{generation} || !defined $current->{generation};
    return 0 if $expected->{ppid} != $current->{ppid};
    return $expected->{generation} eq $current->{generation} ? 1 : 0;
}

sub _run_cleanup_steps {
    # Attempts every cleanup callback and reports errors after the list ends.
    # Input is an array reference of [label, callback] pairs; output is true if
    # all callbacks return, otherwise labelled errors are thrown after all
    # callbacks have been attempted.
    my ($steps) = @_;
    die "cleanup steps must be an array reference\n" if ref($steps) ne 'ARRAY';
    my @errors;
    for my $step ( @{$steps} ) {
        die "cleanup step must contain a label and callback\n"
          if ref($step) ne 'ARRAY' || @{$step} != 2
          || !defined $step->[0] || ref( $step->[1] ) ne 'CODE';
        my ( $label, $callback ) = @{$step};
        my $ok = eval { $callback->(); 1 };
        next if $ok;
        my $error = $@ || 'cleanup callback failed without an exception';
        $error =~ s/[\r\n]+\z//;
        push @errors, "$label: $error";
    }
    die join( "\n", @errors ) . "\n" if @errors;
    return 1;
}

sub _reserve_port {
    # Reserves then releases one loopback TCP port for a child fixture.
    # Input is none; output is the selected positive port number.
    my $reservation = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => 0,
        Listen    => 1,
        Proto     => 'tcp',
        ReuseAddr => 0,
    ) or die "cannot reserve a test port: $!";
    my $port = $reservation->sockport;
    close $reservation or die "cannot release reserved test port: $!";
    return $port;
}

sub _run_term_driver {
    # Starts a WebSocket owner, retrying only when the requested port is held by
    # the exact expected neighbour. Inputs are home, requested port, readiness
    # path and expected owner PID; output is a flushed READY record before wait.
    my ( $home_path, $port, $ready_path, $expected_owner ) = @_;
    local $ENV{HOME} = $home_path;
    my $paths = _paths_for( $home_path, $port );
    my $server = Developer::Dashboard::WebSocket->new( paths => $paths, setup_seconds => 30 );
    my $started = eval { $server->start; 1 };
    my $start_error = $@;
    if ( !$started ) {
        my $owners = Local::WebSocketProbe::listener_owners($port);
        die $start_error
          if !_retry_is_exact_occupied_port_collision(
            $start_error, '127.0.0.1', $port, $owners, $expected_owner,
          );
        my $failed_pid = _stop_failed_companion_start($server);
        die "occupied-port startup left its failed companion alive\n"
          if defined $failed_pid && !process_exited($failed_pid);
        $paths = _paths_for( $home_path, 0 );
        $server = Developer::Dashboard::WebSocket->new( paths => $paths, setup_seconds => 30 );
        $server->start;
    }
    _write_line( $ready_path, 'READY ' . $server->port . ' ' . $server->{companion}->pid . "\n" );
    while (1) { sleep 1 }
}

sub _stop_failed_companion_start {
    # Confirms the failed controller cleaned its companion and registry before
    # the occupied-port fixture replaces that controller. Input is the failed
    # WebSocket controller; output is its captured companion PID, or a visible
    # cleanup exception when the controller did not stop cleanly.
    my ($server) = @_;
    my $companion = $server->{companion};
    my $failed_pid = $companion ? $companion->pid : undef;
    my $stopped = eval { $server->stop };
    die "occupied-port startup cleanup failed: "
      . ( $@ || 'stop returned false without an error message' )
      if !$stopped;
    return $failed_pid;
}

sub _retry_is_exact_occupied_port_collision {
    # Authorizes a retry only when the bind diagnostic names the requested
    # host/port and the sole listener owner is the expected neighbour PID.
    # Windows can report this occupied-port case as Permission denied;
    # the exact host, port and owner checks are still mandatory for that form.
    # Inputs are error text, host, port, owner array, and expected PID; output
    # is true only for that exact occupied-port case.
    my ( $error, $host, $port, $owners, $expected_owner ) = @_;
    return 0 if !defined $error || ref $error || !defined $host || ref $host;
    return 0 if $error =~ /startup cleanup also failed:/i;
    return 0 if !defined $port || $port !~ /\A[1-9][0-9]*\z/;
    return 0 if !defined $expected_owner || $expected_owner !~ /\A[1-9][0-9]*\z/;
    return 0 if ref($owners) ne 'ARRAY' || @{$owners} != 1;
    return 0 if !defined $owners->[0] || $owners->[0] != $expected_owner;
    my $host_pattern = quotemeta $host;
    my $port_pattern = quotemeta $port;
    return $error =~ /Unable to bind the websocket listener on $host_pattern:$port_pattern:\s*(?:Address already in use|Only one usage of each socket address|Permission denied)\b/i
      ? 1 : 0;
}

sub _write_line {
    # Writes one complete newline-terminated readiness record by closing it.
    # Inputs are the destination path and record; output is true after successful close.
    my ( $path, $line ) = @_;
    open my $fh, '>', $path or die "cannot write readiness file '$path': $!";
    print {$fh} $line or die "cannot write readiness file '$path': $!";
    close $fh or die "cannot close readiness file '$path': $!";
    return 1;
}

sub _wait_for_ready {
    # Waits for one complete readiness line, stopping early if its owned driver exits.
    # Inputs are the file path, timeout seconds and optional driver PID; output is the line without newline or undef.
    my ( $path, $seconds, $driver_pid ) = @_;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        if ( -f $path ) {
            open my $fh, '<', $path or die "cannot read readiness file '$path': $!";
            my $line = <$fh>;
            close $fh or die "cannot close readiness file '$path': $!";
            if ( defined $line && $line =~ /\n\z/ ) {
                chomp $line;
                return $line;
            }
        }
        return undef if defined $driver_pid && process_exited($driver_pid);
        sleep 0.05;
    }
    return undef;
}

sub _stop_neighbour_for_end {
    # Stops the neighbour and proves its listener and companion are gone.
    # Inputs are the WebSocket controller, listener port, and companion PID;
    # output is true only after stop and cleanup are confirmed, otherwise dies.
    my ( $controller, $port, $pid ) = @_;
    my $stopped = eval { $controller->stop; 1 };
    my $stop_error = $@;
    die "END cleanup could not stop the neighbour WebSocket service: "
      . ( $stop_error || 'stop returned without confirmation' )
      if !$stopped;
    my $remaining_owners = defined $port
      ? Local::WebSocketProbe::listener_owners($port)
      : [];
    die "END cleanup left neighbour listener owners on port $port: "
      . join( q{, }, @{$remaining_owners} ) . "\n"
      if @{$remaining_owners};
    die "END cleanup left neighbour companion $pid alive\n"
      if defined $pid && !process_exited($pid);
    return 1;
}

package Local::Issue595::FailingStop;

sub stop {
    die "fixture neighbour stop failed\n";
}

package Local::Issue595::FailedStart;
sub stop {
    my ($self) = @_;
    $self->{stop_calls}++;
    die "failed-start cleanup was not confirmed\n" if $self->{fail_stop};
    return 1;
}
package Local::Issue595::Companion;
sub pid {
    my ($self) = @_;
    return $self->{pid};
}
package Local::Issue595::ClearingStart;
sub stop {
    my ($self) = @_;
    delete $self->{companion};
    return 1;
}
package Local::Issue595::FalseStart;
sub stop {
    return 0;
}
package main;

__END__

=head1 NAME

t/1258-issue595-companion-crash-interrupt.t - pin companion crash and parent termination cleanup

=head1 PURPOSE

This native Issue 595 pin kills the exact WebSocket companion, requires its owning server to report the failed generation with a nonzero status, and proves the listener is released while a neighbour remains usable. It then terminates a separate service parent through the TERM path and verifies that control-pipe EOF ends its exact companion without leaving the listener behind.

=head1 WHY IT EXISTS

Issue 595 requires loud companion-crash detection, bounded cleanup, parent termination cleanup, and neighbour safety. Ordinary stop and restart pins do not prove that a dead companion is identified or that an independently running service is left alone.

=head1 WHEN TO USE

Run this pin while changing companion supervision, process identity, control-pipe EOF handling, signal termination, or listener cleanup.

=head1 HOW TO USE

  d2 exec prove -blv t/1258-issue595-companion-crash-interrupt.t

The test uses temporary dashboard homes, local loopback ports, one fixture-owned neighbour, and the platform's listener inspection helper. It does not contact external services or inspect unrelated listeners. Both the TERM and POSIX SIGINT drivers first attempt the neighbour's known occupied port. A retry is allowed only when the bind diagnostic names that exact host and port and the sole listener owner is the recorded neighbour PID. Windows may report this occupied-port case as C<Permission denied>; that text never permits a retry without the same exact endpoint and owner proof. Each readiness record must then name a different live listener owned only by the new companion; a failed or unrelated bind does not trigger the retry.

Its END block runs cleanup through a labelled sequence. If stopping the primary
service fails, cleanup still attempts the neighbour, TERM driver and companion,
and SIGINT driver and companion. After all actions run, the test reports the
collected cleanup errors together; it does not hide the original stop failure.

=head1 WHAT USES IT

The Issue 595 native-pins workflow runs this file on Linux AMD64, Linux ARM64, macOS, and Windows. Windows uses the repository's process termination helper for the TERM-labelled parent termination path; POSIX runners send SIGTERM. A POSIX-only SIGINT case separately proves the Ctrl-C interruption path closes the owning parent and companion without disturbing the neighbour.

=head1 EXAMPLES

Run only the lifecycle regression pin:

  d2 exec prove -blv t/1258-issue595-companion-crash-interrupt.t

Run it beside the parent-crash and restart pins:

  d2 exec prove -blv t/1249-issue595-websocket-restart.t t/1255-issue595-parent-crash-native.t t/1258-issue595-companion-crash-interrupt.t

=head1 LIMITS

The test proves one direct companion failure and one parent TERM/termination path with exact fixture-owned identities. It does not replace the threadless realtime, authentication, session-revocation, TLS, malformed-control-frame, or port-identity pins. A named skip for missing POSIX C<lsof> is a skip, never a pass.

=cut
