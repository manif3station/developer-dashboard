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

plan skip_all => 'this pin reads Linux procfs process identity'
  if $^O ne 'linux';
plan skip_all => 'lsof is required to inspect only this fixture listener port'
  if !grep { -x File::Spec->catfile( $_, 'lsof' ) } File::Spec->path;
plan tests => 12;

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Config;
use Developer::Dashboard::PathRegistry;
use Local::WebSocketProbe;

require Developer::Dashboard::WebSocket;

my @procfs_visibility_errors;

ok( !_generation_is_gone( 900001, '12', sub { undef }, sub { 1 } ),
    'an unreadable live PID is not mistaken for a gone generation' );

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
$config->save_global( { web => { host => '127.0.0.1', websocket_port => 0 } } );

my $server = Developer::Dashboard::WebSocket->new( paths => $paths, setup_seconds => 30 );
my $start_attempted = 1;
my ( $owner1, $ticks1, $safe1 ) = ( undef, undef, 0 );
my ( $owner2, $ticks2, $safe2 ) = ( undef, undef, 0 );
END {
    local $?;
    if ($start_attempted) {
        my $stopped = eval { $server->stop };
        my $stop_error = $@;
        diag "fixture WebSocket cleanup failed: $stop_error"
          if $stop_error || !$stopped;
    }
}

my $started1 = eval { $server->start; 1 };
my $start_error1 = $@;
ok( $started1, 'the first WebSocket generation starts' ) or diag $start_error1;
my $port1 = $started1 ? $server->port : undef;
my $owners1 = defined $port1 ? _listener_owners($port1) : [];
is( scalar @{$owners1}, 1, 'the first listener has exactly one OS-visible owner' );
$owner1 = @{$owners1} == 1 ? $owners1->[0] : undef;
$ticks1 = defined $owner1 ? _process_start_ticks($owner1) : undef;
$safe1 = defined $owner1 && defined $ticks1 && _descends_from( $owner1, $$ )
  && ( _process_start_ticks($owner1) // q{} ) eq $ticks1;
ok( $safe1 && $owner1 != $$,
    'the first listener belongs to a distinct descendant process generation' );

my $stop1 = $started1 && $safe1
  && ( _process_start_ticks($owner1) // q{} ) eq $ticks1
  && eval { $server->stop };
my $stop_error1 = $@;
ok( $stop1, 'the first exact generation is stopped after identity recheck' )
  or diag $safe1 ? $stop_error1 : 'refusing to stop an unproven owner';
my $deadline1 = clock_gettime(CLOCK_MONOTONIC) + 2;
while ( defined $ticks1
    && !_generation_is_gone( $owner1, $ticks1, sub { _process_start_ticks($_[0]) }, sub { -d "/proc/$_[0]" } )
    && clock_gettime(CLOCK_MONOTONIC) < $deadline1 ) {
    sleep 0.02;
}
my $owner1_gone = defined $ticks1
  && _generation_is_gone( $owner1, $ticks1, sub { _process_start_ticks($_[0]) }, sub { -d "/proc/$_[0]" } );
ok( $owner1_gone, 'the exact first process generation is gone before a restart' );
$start_attempted = 0 if $owner1_gone;

SKIP: {
    skip 'first exact companion generation was not confirmed gone; refusing to risk an overlapping restart', 5
      if !$stop1 || !$owner1_gone;

    $start_attempted = 1;
    my $started2 = eval { $server->start; 1 };
    my $start_error2 = $@;
    ok( $started2, 'the server object starts a second WebSocket generation' )
      or diag $start_error2;
    my $port2 = $started2 ? $server->port : undef;
    my $owners2 = defined $port2 ? _listener_owners($port2) : [];
    $owner2 = @{$owners2} == 1 ? $owners2->[0] : undef;
    $ticks2 = defined $owner2 ? _process_start_ticks($owner2) : undef;
    $safe2 = defined $owner2 && defined $ticks2 && _descends_from( $owner2, $$ )
      && ( _process_start_ticks($owner2) // q{} ) eq $ticks2;
    ok( $safe2 && $owner2 != $$
          && ( $owner2 != $owner1 || $ticks2 ne $ticks1 ),
        'the restarted listener is owned by a distinct new process generation' );
    my ( $client, $status ) = defined $port2
      ? Local::WebSocketProbe::ws_handshake($port2)
      : ( undef, undef );
    ok( $client && ( $status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
        'the restarted generation answers a real WebSocket handshake' );
    close $client if $client;
    my $stop2 = $started2 && $safe2
      && ( _process_start_ticks($owner2) // q{} ) eq $ticks2
      && eval { $server->stop };
    my $stop_error2 = $@;
    ok( $stop2, 'the second exact generation stops after identity recheck' )
      or diag $safe2 ? $stop_error2 : 'refusing to stop an unproven restarted owner';
    my $deadline2 = clock_gettime(CLOCK_MONOTONIC) + 2;
    while ( defined $ticks2
        && !_generation_is_gone( $owner2, $ticks2, sub { _process_start_ticks($_[0]) }, sub { -d "/proc/$_[0]" } )
        && clock_gettime(CLOCK_MONOTONIC) < $deadline2 ) {
        sleep 0.02;
    }
    ok( defined $ticks2
          && _generation_is_gone( $owner2, $ticks2, sub { _process_start_ticks($_[0]) }, sub { -d "/proc/$_[0]" } ),
        'the exact second process generation is gone after stop' );
    $start_attempted = 0 if $stop2;
}

ok( !@procfs_visibility_errors,
    'every live process identity procfs read was visible' )
  or diag 'unreadable live procfs item(s): '
    . join ' | ', @procfs_visibility_errors[ 0 .. ( $#procfs_visibility_errors < 9 ? $#procfs_visibility_errors : 9 ) ];

# _listener_owners($port)
# Uses lsof on one fixture port. Input is a decimal port; output is a
# sorted list of owner PIDs.
sub _listener_owners {
    my ($port) = @_;
    return [] if !defined $port || $port !~ /\A[1-9][0-9]*\z/;
    my ( $stdout, $stderr, $exit ) = capture {
        system( 'lsof', '-nP', '-t', "-iTCP:$port", '-sTCP:LISTEN' );
    };
    die "lsof could not inspect fixture port $port (exit $exit): $stderr"
      if $exit != 0 && $exit != 256;
    my %owners = map { $_ => 1 } grep { /\A[1-9][0-9]*\z/ } split /\s+/, $stdout;
    return [ sort { $a <=> $b } keys %owners ];
}

# _process_start_ticks($pid)
# Reads a Linux process-generation token. Input is a PID; output is its
# start-time tick string or undef when the process no longer exists.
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
# Reads a Linux process parent PID. Input is a PID; output is a positive
# parent PID or undef if the process no longer exists.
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
# Checks a bounded Linux parent chain. Inputs are PIDs; output is true
# only when the process is the ancestor or one of its descendants.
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

__END__

=head1 NAME

t/1250-issue595-restart-identity-linux.t - prove a fresh companion generation after restart

=head1 PURPOSE

This Linux-only Issue 595 pin records the listening process PID and Linux start-time token for one WebSocket generation, confirms its exact stop, and permits restart only after that generation is gone. It then requires the second listener owner to be a distinct process generation, answers a real handshake, and confirms the second generation is reaped.

=head1 WHY IT EXISTS

State-level restart can pass while a stale companion or reused PID still owns the listener. Issue 595 requires no adoption across restarts and identity before action, so the test observes each OS listener owner independently and rechecks its generation token immediately before stop.

=head1 WHEN TO USE

Run this pin while changing companion identity records, restart, stop confirmation, or stale process handling.

=head1 HOW TO USE

  d2 exec prove -blv t/1250-issue595-restart-identity-linux.t

The test uses one temporary dashboard home and an ephemeral loopback port. It reads only Linux procfs for ownership and process generation.

=head1 WHAT USES IT

The Issue 595 lifecycle pin suite uses this file to distinguish state restart from a genuinely fresh companion process.

=head1 EXAMPLES

Run only the process-identity restart pin:

  d2 exec prove -blv t/1250-issue595-restart-identity-linux.t

=head1 LIMITS

This test is Linux-only and names unsupported platforms as skipped. Any live process identity or descriptor path that exists but cannot be read makes the explicit procfs-visibility assertion fail; no owner or generation absence is inferred from unreadable data. If the first exact process generation cannot be proven stopped, it refuses to start another and names all dependent cells as skipped; those skips are not passes. It does not cover parent crash, companion crash, interrupt escalation, control framing, threadless full product, or non-Linux identity evidence.

=cut
