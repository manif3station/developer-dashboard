#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Capture::Tiny qw(capture);
use IO::Socket::INET;
use LWP::UserAgent;
use Test::More;
use Time::HiRes qw(clock_gettime sleep CLOCK_MONOTONIC);

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine qw(spawn process_exited wait_process terminate_process);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Local::WebSocketProbe;

plan skip_all => 'lsof is required to inspect only this fixture listener port'
  if $^O eq 'linux' && !grep { -x File::Spec->catfile( $_, 'lsof' ) } File::Spec->path;
plan tests => 30;

my @procfs_visibility_errors;
my %reaped_child_pids;
my ( $cleanup_probe_pid, $cleanup_probe_ticks );

ok( !_generation_is_gone( 900001, '12', sub { undef }, sub { 1 } ),
    'an unreadable live PID is not mistaken for a gone generation' );
ok( !_original_listener_owners_gone( [], [] ),
    'an empty pre-stop owner set cannot prove listener release' );
ok( _original_listener_owners_gone( [ 1001 ], [ 2002 ] ),
    'a different process reusing the released port does not count as the original owner' );
ok( !_original_listener_owners_gone( [ 1001 ], [ 1001, 2002 ] ),
    'a post-stop listener still owned by the original process is not released' );

my $owner_diagnostic;
{
    no warnings qw(redefine once);
    local *Local::WebSocketProbe::listener_owners = sub {
        die "issue 595 pin: owner inspection failed deliberately\n";
    };
    $owner_diagnostic = _listener_owners_diagnostic( 54321, 'websocket_owners' );
}
like( $owner_diagnostic,
    qr/websocket_owners inspection failed: issue 595 pin: owner inspection failed deliberately/,
    'listener-owner diagnostic reports inspection errors without replacing the shutdown assertion' );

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
my ( $web_port, $ws_port ) = _reserve_distinct_ports();
$config->save_global(
    { web => { host => '127.0.0.1', port => $web_port, websocket_port => $ws_port } }
);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user( username => 'issue595-public', password => 'issue595-public-pin-password' );
my $session = Developer::Dashboard::SessionStore->new( paths => $paths )->create(
    username    => 'issue595-public',
    remote_addr => '127.0.0.1',
);
my $cookie = 'dashboard_session=' . $session->{session_id};
my $log_file = File::Spec->catfile( $home, 'issue595-public-serve.log' );

my $neighbour_pid = spawn(
    [ $^X, '-e', 'sleep 120' ],
    { cwd => $home, env => { HOME => $home } },
);
my $neighbour_ticks = defined $neighbour_pid ? _process_start_ticks($neighbour_pid) : undef;
my $serve_pid = spawn(
    [ $^X, "-I$repo_root/lib", "-I$repo_root/blib/lib", "-I$repo_root/blib/arch",
      $dashboard, 'serve', '--foreground', '--host', '127.0.0.1', '--port', $web_port ],
    { cwd => $home, env => { HOME => $home }, stdout => $log_file, stderr => $log_file, process_group => 1 },
);
my $serve_ticks = defined $serve_pid ? _process_start_ticks($serve_pid) : undef;
ok( $serve_pid, 'the public d2 serve command starts in its own child process' );
my $owns_process_group = $^O eq 'linux' && defined $serve_pid
  && _process_group_id($serve_pid) == $serve_pid ? 1 : 0;
SKIP: {
    skip 'process-group membership proof uses Linux procfs; native family cleanup runs on each platform', 1
      if $^O ne 'linux';
    ok( $owns_process_group,
        'the d2 serve child leads the private process group created by its spawn' );
}
SKIP: {
    skip 'process-group membership proof uses Linux procfs', 1 if $^O ne 'linux';
    ok( defined $neighbour_pid && !process_exited($neighbour_pid)
          && defined $serve_pid && _process_group_id($neighbour_pid) != $serve_pid,
        'an unrelated live child is outside the serve process group' );
}

my $http = LWP::UserAgent->new( timeout => 5, max_redirect => 0 );
my ( $http_response, $http_attempts ) = _wait_for_http_dashboard(
    $http, "http://127.0.0.1:$web_port/", $cookie, 60,
);
is( $http_response->code, 200,
    'the public CLI serves the authenticated HTTP dashboard route after app readiness' )
  or diag "HTTP readiness attempts: $http_attempts; last response: "
      . $http_response->code . ' ' . $http_response->message,
      'web listener owners: ' . join( q{,}, @{ Local::WebSocketProbe::listener_owners($web_port) } ),
      'WebSocket listener owners: ' . join( q{,}, @{ Local::WebSocketProbe::listener_owners($ws_port) } ),
      'serve child: ' . _process_snapshot($serve_pid),
      'serve log: ' . ( _read_file($log_file) || '(empty)' );
like( $http_response->decoded_content, qr/<!doctype\s+html/i,
    'the HTTP response contains the rendered dashboard document' );

my ( $client, $status ) = _wait_for_handshake( $ws_port, undef, 35 );
ok( $client && ( $status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the public service exposes a live WebSocket handshake after HTTP readiness' )
  or diag 'serve log: ' . _read_file($log_file),
    'serve child snapshot: ' . _process_snapshot($serve_pid);
close $client if $client;

my ( $public_origin, $public_origin_status ) = Local::WebSocketProbe::ws_handshake(
    $ws_port, origin => "http://127.0.0.1:$web_port",
);
like( $public_origin_status // q{}, qr/\AHTTP\/1\.1 101\b/,
    'the companion accepts the actual public HTTP port independently of its WebSocket listener' );
close $public_origin if $public_origin;

my ( $wrong_public_origin, $wrong_public_origin_status ) = Local::WebSocketProbe::ws_handshake(
    $ws_port, origin => 'http://127.0.0.1:' . ( $web_port + 1 ),
);
like( $wrong_public_origin_status // q{}, qr/\AHTTP\/1\.1 403\b/,
    'the companion refuses a same-host Origin on a different public port' );
close $wrong_public_origin if $wrong_public_origin;

my ( $authenticated, $authenticated_status ) = _wait_for_handshake( $ws_port, $cookie );
ok( $authenticated && ( $authenticated_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the public service accepts a valid session cookie on the WebSocket handshake' )
  or diag 'serve log: ' . _read_file($log_file);
close $authenticated if $authenticated;

my ( $malformed, $malformed_status ) = _wait_for_handshake($ws_port);
ok( $malformed && ( $malformed_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'a fresh public WebSocket connection is available for malformed-frame proof' );
if ($malformed) {
    Local::WebSocketProbe::ws_send_frame( $malformed, rsv => 1, payload => 'issue595-invalid-rsv' );
}
my $malformed_closed = $malformed ? Local::WebSocketProbe::ws_socket_closed( $malformed, 5 ) : 0;
ok( $malformed_closed, 'the public WebSocket rejects a frame with an unnegotiated RSV bit' );
close $malformed if $malformed;

my ( $recovered, $recovered_status ) = _wait_for_handshake($ws_port);
ok( $recovered && ( $recovered_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the public service remains live after refusing the malformed client frame' );
close $recovered if $recovered;

my $owner_pid = _listener_owner_pid($ws_port);
my $original_listener_owners = Local::WebSocketProbe::listener_owners($ws_port);
ok( @{$original_listener_owners},
    'the listener has at least one observed owner before service shutdown' );
SKIP: {
    skip 'listener process identity reads Linux procfs only; run the native platform pin here', 2
      if $^O ne 'linux';
    ok( defined $owner_pid && defined $serve_pid && $owner_pid != $serve_pid,
        'the live WebSocket listener belongs to a process distinct from d2 serve' );
    my $owner_ticks = defined $owner_pid ? _process_start_ticks($owner_pid) : undef;
    ok( defined $owner_ticks && defined $serve_pid && _descends_from( $owner_pid, $serve_pid )
          && ( _process_start_ticks($owner_pid) // q{} ) eq $owner_ticks,
        'the exact listener-owner generation descends from this d2 serve process' );
    $main::issue595_owner_ticks = $owner_ticks;
    $main::issue595_owner_pid = $owner_pid;
}

my ( $exited, $reaped, $group_clean ) = $serve_pid
  ? _terminate_and_reap_exact( $serve_pid, $serve_ticks )
  : ( 0, 0, 0 );
ok( $exited, 'the exact public d2 serve process exits within the TERM grace bound' );
ok( $reaped, 'the exact serve child is reaped, with KILL escalation only if still owned' );
SKIP: {
    skip 'process-group membership proof uses Linux procfs; native family cleanup runs on each platform', 1
      if $^O ne 'linux';
    ok( $group_clean, 'the fixture-owned serve process group has no remaining family members' );
}
ok( defined $neighbour_pid && !process_exited($neighbour_pid),
    'service shutdown leaves the unrelated child alive' );
if ( defined $neighbour_pid ) {
    # Model a recycled PID: the recorded generation was reaped, and an
    # unrelated live child now occupies the same numeric PID.
    $reaped_child_pids{$neighbour_pid} = 1;
    my ( $stale_exited, $stale_reaped ) = _terminate_and_reap_exact( $neighbour_pid, $neighbour_ticks );
    ok( !$stale_exited && !$stale_reaped && !process_exited($neighbour_pid),
        'cleanup refuses a previously reaped PID now belonging to an unrelated live child' );
    delete $reaped_child_pids{$neighbour_pid};
}
else {
    fail('cleanup refuses a previously reaped PID now belonging to an unrelated live child');
}
my ( $neighbour_exited, $neighbour_reaped ) = $neighbour_pid
  ? _terminate_and_reap_exact( $neighbour_pid, $neighbour_ticks )
  : ( 0, 0 );
ok( $neighbour_exited && $neighbour_reaped,
    'the fixture cleans up and reaps its exact unrelated child' );

my $listener_owners_after_shutdown = Local::WebSocketProbe::listener_owners($ws_port);
ok( _original_listener_owners_gone( $original_listener_owners, $listener_owners_after_shutdown ),
    'the original WebSocket listener owner is gone after service termination' )
  or diag 'original owners before shutdown=[' . join( q{,}, @{$original_listener_owners} )
    . ']; owners after shutdown=[' . join( q{,}, @{$listener_owners_after_shutdown} )
    . ']; serve child: ' . _process_snapshot($serve_pid);
$cleanup_probe_pid = spawn(
    [ $^X, '-e', 'sleep 120' ],
    { cwd => $home, env => { HOME => $home } },
);
$cleanup_probe_ticks = defined $cleanup_probe_pid ? _process_start_ticks($cleanup_probe_pid) : undef;
my $seeded_cleanup_status = 7 << 8;
$? = $seeded_cleanup_status;
my $cleanup_probe_result = eval {
    _cleanup_test_children( [ $cleanup_probe_pid, $cleanup_probe_ticks ] );
    1;
};
my $cleanup_probe_error = $@;
my $cleanup_status_after = $?;
ok( $cleanup_probe_result, 'the shared END cleanup helper stops and reaps a fixture child' )
  or diag $cleanup_probe_error;
is( $cleanup_status_after, $seeded_cleanup_status,
    'child cleanup preserves a pre-existing non-zero test exit status' );
SKIP: {
    skip 'listener process identity reads Linux procfs only; run the native platform pin here', 1
      if $^O ne 'linux';
    my $owner_ticks_now = defined $main::issue595_owner_pid
      ? _process_start_ticks($main::issue595_owner_pid)
      : undef;
    ok( defined $main::issue595_owner_ticks
          && _generation_is_gone(
              $main::issue595_owner_pid,
              $main::issue595_owner_ticks,
              sub { _process_start_ticks($_[0]) },
              sub { -d "/proc/$_[0]" },
          ),
        'the exact recorded listener-owner generation is gone after shutdown' );
}

END {
    _cleanup_test_children(
        [ $serve_pid, $serve_ticks ],
        [ $neighbour_pid, $neighbour_ticks ],
        [ $cleanup_probe_pid, $cleanup_probe_ticks ],
    );
}

# _original_listener_owners_gone($before, $after)
# Determines whether every previously observed process stopped owning a port,
# even if another process acquired that port after shutdown. Inputs are the
# owner PID arrays captured before and after shutdown; output is true only for
# a non-empty original set with no original PID remaining in the current set.
sub _original_listener_owners_gone {
    my ( $before, $after ) = @_;
    return 0 if ref($before) ne 'ARRAY' || !@{$before};
    return 0 if ref($after) ne 'ARRAY';
    my %original = map { $_ => 1 } grep { defined $_ && /\A[1-9][0-9]*\z/ } @{$before};
    return 0 if !%original;
    return !grep { $original{$_} } grep { defined $_ && /\A[1-9][0-9]*\z/ } @{$after};
}

# _cleanup_test_children($generation ...)
# Stops and reaps each test-owned child generation while preserving the caller's
# exit status. Inputs are [pid, generation-token] array references; output is
# true after cleanup, or dies when an owned child cannot be confirmed stopped.
sub _cleanup_test_children {
    my (@generations) = @_;
    local $?;
    for my $generation (@generations) {
        die "invalid test child generation cleanup record\n"
          if ref($generation) ne 'ARRAY' || @{$generation} != 2;
        my ( $pid, $ticks ) = @{$generation};
        next if !defined $pid || !$pid || process_exited($pid);
        my ( $exited, $reaped ) = _terminate_and_reap_exact( $pid, $ticks );
        die "test child $pid did not exit and reap during cleanup\n"
          if !$exited || !$reaped;
    }
    return 1;
}

# _reserve_distinct_ports()
# Finds two available loopback ports in this process's candidate range while
# holding both probe sockets, then releases them for the service startup.
# Input is none; output is two distinct positive integer port numbers.
sub _reserve_distinct_ports {
    my $range = 30_000;
    my $first_candidate = 20_000 + ( $$ % $range );
    my ( $web_socket, $web_port, $ws_socket, $ws_port );
    for my $offset ( 0 .. $range - 1 ) {
        my $candidate = 20_000 + ( ( $first_candidate - 20_000 + $offset ) % $range );
        my $socket = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => $candidate, Proto => 'tcp', Listen => 1,
        );
        next if !$socket;
        $web_socket = $socket;
        $web_port = $candidate;
        last;
    }
    die "cannot reserve a web loopback port in process-derived range starting at $first_candidate"
      if !$web_socket;
    for my $offset ( 1 .. $range - 1 ) {
        my $candidate = 20_000 + ( ( $first_candidate - 20_000 + $offset ) % $range );
        next if $candidate == $web_port;
        my $socket = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => $candidate, Proto => 'tcp', Listen => 1,
        );
        next if !$socket;
        $ws_socket = $socket;
        $ws_port = $candidate;
        last;
    }
    die "cannot reserve a WebSocket loopback port distinct from web port $web_port"
      if !$ws_socket;
    close $web_socket or die "cannot close reserved web port $web_port: $!";
    close $ws_socket or die "cannot close reserved WebSocket port $ws_port: $!";
    return ( $web_port, $ws_port );
}

# _read_file($path)
# Reads a short startup log for failure diagnostics. Input is a file path;
# output is file text or an empty string when no readable log exists.
sub _read_file {
    my ($path) = @_;
    open my $fh, '<', $path or return q{};
    my $text = do { local $/; <$fh> };
    close $fh or die "cannot close $path: $!";
    return defined $text ? $text : q{};
}

# _listener_owners_diagnostic($port, $label)
# Collects listener owners for a failed shutdown assertion without allowing
# owner-inspection errors to replace that assertion. Input is a TCP port and
# diagnostic label; output is an owner list or explicit inspection-error text.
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
    return "$label unavailable: listener-owner inspector returned no owner list"
      if ref $owners ne 'ARRAY';
    return "$label=[" . join( q{,}, @{$owners} ) . ']';
}

# _process_snapshot($pid)
# Captures the exact child state and command line for failed startup
# diagnostics. Input is a process ID; output is readable procfs state or an
# explicit unavailable marker on platforms without Linux procfs.
sub _process_snapshot {
    my ($pid) = @_;
    return 'pid unavailable' if !defined $pid || !$pid;
    return 'procfs unavailable' if $^O ne 'linux';
    my $status = _read_file("/proc/$pid/status");
    my $command = _read_file("/proc/$pid/cmdline");
    $command =~ s/\0/ /g;
    $command =~ s/\s+\z//;
    return 'process already exited; status unavailable'
      if $status eq q{} && $command eq q{};
    return 'exited=' . ( process_exited($pid) ? 'yes' : 'no' )
      . '; command=' . ( $command || '(empty)' )
      . '; status=' . ( $status || '(empty)' );
}

# _terminate_and_reap_exact($pid)
# Sends TERM to the exact test-owned child, waits within bounds, then uses
# KILL only while that child is still live. Input is its spawn PID; outputs
# are booleans for TERM exit and eventual reap.
sub _terminate_and_reap_exact {
    my ( $pid, $expected_ticks ) = @_;
    return ( 0, 0 ) if !defined $pid || !$pid;
    return ( 0, 0, 0 ) if $reaped_child_pids{$pid};
    my $generation_matches = sub {
        return 1 if $^O ne 'linux';
        return defined $expected_ticks
          && ( _process_start_ticks($pid) // q{} ) eq $expected_ticks;
    };
    return ( 0, 0, 0 ) if !$generation_matches->();
    my $normal_exit = process_exited($pid) ? 1 : 0;
    my $owns_group = $^O eq 'linux' && ( _process_group_id($pid) // 0 ) == $pid ? 1 : 0;
    if ( !$normal_exit ) {
        return ( 0, 0, 0 ) if !$generation_matches->();
        terminate_process( $pid, 'TERM' );
        my $term_deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
        while ( !process_exited($pid) && clock_gettime(CLOCK_MONOTONIC) < $term_deadline ) {
            sleep 0.05;
        }
        $normal_exit = process_exited($pid) ? 1 : 0;
    }
    if ( $owns_group && $generation_matches->()
        && ( _process_group_id($pid) // 0 ) == $pid
        && _process_group_has_members( $pid, $pid ) ) {
        kill 'TERM', -$pid;
        my $group_term_deadline = clock_gettime(CLOCK_MONOTONIC) + 2;
        while ( _process_group_has_members( $pid, $pid )
            && clock_gettime(CLOCK_MONOTONIC) < $group_term_deadline ) {
            sleep 0.05;
        }
    }
    if ( $owns_group && $generation_matches->()
        && _process_group_has_members( $pid, $pid )
        && ( _process_group_id($pid) // 0 ) == $pid )
    {
        # process_group => 1 created this group with the serve PID as leader.
        # Keep that leader unreaped until the group is quiet so the ID cannot
        # be recycled onto an unrelated group before this scoped KILL.
        kill 'KILL', -$pid;
        my $group_kill_deadline = clock_gettime(CLOCK_MONOTONIC) + 3;
        while ( _process_group_has_members( $pid, $pid )
            && clock_gettime(CLOCK_MONOTONIC) < $group_kill_deadline ) {
            sleep 0.05;
        }
    }
    if ( !$normal_exit && !process_exited($pid) ) {
        # The parent has not reaped the spawn child, so its PID cannot be
        # recycled. Signal only that still-live child handle from this test.
        return ( 0, 0, 0 ) if !$generation_matches->();
        terminate_process( $pid, 'KILL' );
        my $kill_deadline = clock_gettime(CLOCK_MONOTONIC) + 3;
        while ( !process_exited($pid) && clock_gettime(CLOCK_MONOTONIC) < $kill_deadline ) {
            sleep 0.05;
        }
    }
    my $reaped = process_exited($pid) ? 1 : 0;
    if ($reaped) {
        wait_process($pid);
        $reaped_child_pids{$pid} = 1;
    }
    my $group_clean = $^O eq 'linux' ? !_process_group_has_members( $pid, $pid ) : 0;
    return ( $normal_exit, $reaped, $group_clean );
}

# _process_start_ticks($pid)
# Reads a Linux process-generation token. Input is a positive PID; output is
# its start-time tick string or undef when it is unavailable.
sub _process_start_ticks {
    my ($pid) = @_;
    return undef if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    my $fh;
    if ( !open $fh, '<', "/proc/$pid/stat" ) {
        push @procfs_visibility_errors, "/proc/$pid/stat: $!" if -d "/proc/$pid";
        return undef;
    }
    my $stat = do { local $/; <$fh> };
    close $fh or die "cannot close /proc/$pid/stat: $!";
    return undef if !defined $stat || $stat !~ /\A\d+ \(.*\) .*/;
    my ($tail) = $stat =~ /\A\d+ \(.*\) (.*)\z/s;
    my @field = split ' ', $tail // q{};
    return $field[19] if @field > 19 && $field[19] =~ /\A\d+\z/;
    return undef;
}

# _generation_is_gone($pid, $expected_ticks, $read_ticks, $pid_exists)
# Confirms a process generation ended or its PID was reused. Inputs are the
# PID, expected Linux start token, and read/existence callbacks; output is
# true only when procfs proves absence or a readable different generation.
sub _generation_is_gone {
    my ( $pid, $expected, $read_ticks, $pid_exists ) = @_;
    return 0 if !defined $pid || !defined $expected || !$read_ticks || !$pid_exists;
    return 1 if !$pid_exists->($pid);
    my $current = $read_ticks->($pid);
    return defined $current && $current ne $expected ? 1 : 0;
}

# _process_parent_pid($pid)
# Reads one Linux process's parent PID. Input is a positive PID; output is a
# positive parent PID or undef when its procfs record is unavailable.
sub _process_parent_pid {
    my ($pid) = @_;
    return undef if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    my $fh;
    if ( !open $fh, '<', "/proc/$pid/stat" ) {
        push @procfs_visibility_errors, "/proc/$pid/stat: $!" if -d "/proc/$pid";
        return undef;
    }
    my $stat = do { local $/; <$fh> };
    close $fh or die "cannot close /proc/$pid/stat: $!";
    my ($tail) = defined $stat ? $stat =~ /\A\d+ \(.*\) (.*)\z/s : ();
    my @field = split ' ', $tail // q{};
    return $field[1] if @field > 1 && $field[1] =~ /\A[1-9][0-9]*\z/;
    return undef;
}

# _descends_from($pid, $ancestor)
# Checks one bounded Linux parent chain. Inputs are positive PIDs; output is
# true only when the first process is the ancestor or its descendant.
sub _descends_from {
    my ( $pid, $ancestor ) = @_;
    return 0 if !defined $pid || !defined $ancestor;
    my %seen;
    my $at = $pid;
    for ( 1 .. 32 ) {
        return 1 if $at == $ancestor;
        return 0 if $seen{$at}++;
        my $parent = _process_parent_pid($at);
        return 0 if !defined $parent || $parent <= 1;
        $at = $parent;
    }
    return 0;
}

# _process_group_id($pid)
# Reads the Linux process-group identifier for one PID. Input is a positive
# PID; output is a numeric group identifier or undef when unreadable.
sub _process_group_id {
    my ($pid) = @_;
    return undef if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    open my $fh, '<', "/proc/$pid/stat" or return undef;
    my $line = <$fh>;
    close $fh or die "cannot close /proc/$pid/stat: $!";
    return undef if !defined $line;
    my ( $state, $ppid, $pgrp ) = $line =~ /^\d+ \(.*\) (\S) (\d+) (\d+)/;
    return defined $pgrp ? 0 + $pgrp : undef;
}

# _process_group_has_members($pgid, $exclude_pid)
# Checks whether a Linux group has members besides an optional leader PID.
# Inputs are a positive group ID and optional PID; output is a boolean.
sub _process_group_has_members {
    my ( $pgid, $exclude_pid ) = @_;
    return 0 if !defined $pgid || $pgid !~ /\A[1-9][0-9]*\z/;
    my ( $stdout, $stderr, $exit ) = capture {
        system( 'ps', '-o', 'pid=', '-g', $pgid );
    };
    return 0 if $exit == 256;
    die "ps could not inspect fixture process group $pgid (exit $exit): $stderr" if $exit;
    my @members = grep { /\A[1-9][0-9]*\z/ } split /\s+/, $stdout;
    return scalar grep { !defined $exclude_pid || $_ != $exclude_pid } @members;
}

# _wait_for_handshake($port, $cookie)
# Retries a real WebSocket handshake until success or a monotonic deadline.
# Inputs are a port and optional cookie string; output is socket and status.
sub _wait_for_handshake {
    my ( $port, $cookie_value, $seconds ) = @_;
    $seconds = 5 if !defined $seconds;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    my ( $socket, $response, $attempts ) = ( undef, undef, 0 );
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        $attempts++;
        ( $socket, $response ) = Local::WebSocketProbe::ws_handshake(
            $port, ( defined $cookie_value ? ( cookie => $cookie_value ) : () )
        );
        return ( $socket, $response, $attempts ) if $socket && ( $response // q{} ) =~ /\AHTTP\/1\.1 101\b/;
        close $socket if $socket;
        sleep 0.05;
    }
    return ( undef, $response, $attempts );
}

# _wait_for_http_dashboard($agent, $url, $cookie, $seconds)
# Waits for the authenticated dashboard route to return HTTP 200, not just for
# a socket to accept TCP. Input is a user agent, URL, session cookie, and bound;
# output is the last HTTP response and the number of probes made.
sub _wait_for_http_dashboard {
    my ( $agent, $url, $cookie_value, $seconds ) = @_;
    $seconds = 15 if !defined $seconds;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    my ( $response, $attempts ) = ( undef, 0 );
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        $attempts++;
        $response = $agent->get( $url, 'Cookie' => $cookie_value );
        return ( $response, $attempts ) if $response->code == 200;
        sleep 0.05;
    }
    return ( $response, $attempts );
}

# _listener_owner_pid($port)
# Maps a Linux listening socket inode to its process owner.
# Input is a TCP port; output is its unique PID or undef when not unique.
sub _listener_owner_pid {
    my ($port) = @_;
    return undef if $^O ne 'linux' || !defined $port;
    my ( $stdout, $stderr, $exit ) = capture {
        system( 'lsof', '-nP', '-t', "-iTCP:$port", '-sTCP:LISTEN' );
    };
    die "lsof could not inspect fixture port $port (exit $exit): $stderr"
      if $exit != 0 && $exit != 256;
    my %owners = map { $_ => 1 } grep { /\A[1-9][0-9]*\z/ } split /\s+/, $stdout;
    return keys(%owners) == 1 ? ( keys %owners )[0] : undef;
}

__END__

=head1 NAME

t/1251-issue595-public-serve-identity.t - pin public serve WebSocket identity and shutdown

=head1 PURPOSE

Starts the public foreground C<d2 serve> command from an isolated scratch working directory and home, fetches the authenticated dashboard over HTTP, performs real anonymous-loopback and session-cookie WebSocket handshakes, checks the operating-system listener owner, then sends C<TERM> only to the exact owned serve process, escalates to C<KILL> only while that un-reaped child remains alive, and proves process and port shutdown.

=head1 WHY IT EXISTS

The companion requirement must hold through the actual CLI service path. A unit-level WebSocket object can pass while C<d2 serve> still runs its listener in the web process or shutdown leaves the public port open.

=head1 WHEN TO USE

Run this pin when changing the dashboard service launcher, companion process ownership, WebSocket startup, or service termination path.

=head1 HOW TO USE

  d2 exec prove -blv t/1251-issue595-public-serve-identity.t

It creates two free loopback ports, writes only a temporary config and session under a private temporary home, launches the repository's C<bin/d2>, and bounds handshake and shutdown waits with monotonic deadlines.

If the shutdown probe still connects, the failure output includes a
cross-platform listener-owner inspection and the final serve-child snapshot.
Inspection errors are reported as diagnostics and do not replace the failed
shutdown assertion. A small contract assertion verifies that behaviour.

=head1 WHAT USES IT

The Issue 595 pin-first workflow uses this test to judge the public service path rather than a private launcher seam.

=head1 EXAMPLES

Run only this public CLI pin:

  d2 exec prove -blv t/1251-issue595-public-serve-identity.t

The expected pre-companion red is the listener owner equalling the C<d2 serve> process. The handshake and exact-process termination checks remain required observations around that identity check. Cleanup retains the spawn child until it is reaped and never performs a process-table sweep.

The final cleanup assertion also models PID reuse directly: a previously reaped numeric PID must not be used to signal a different live child.

=head1 LIMITS

The listener PID and process-group membership checks read Linux procfs and are named skips elsewhere. The WebSocket and public CLI checks are portable. It verifies that a malformed RSV frame is refused without taking down the public service and that shutdown leaves a separately spawned child alive. This pin does not prove threadless Perl, private control-frame refusal, bounded control queues, revocation delivery, or Windows/macOS process identity.

=cut
