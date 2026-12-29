#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Capture::Tiny qw(capture);
use Test::More;
use Time::HiRes qw(CLOCK_MONOTONIC clock_gettime sleep);

plan skip_all => 'this pin reads Linux /proc listener ownership directly'
  if $^O ne 'linux';
plan skip_all => 'lsof is required to inspect only this fixture listener port'
  if !grep { -x File::Spec->catfile( $_, 'lsof' ) } File::Spec->path;
plan tests => 8;

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Config;
use Developer::Dashboard::PathRegistry;

require Developer::Dashboard::WebSocket;

my @procfs_visibility_errors;

ok( !_generation_is_gone( 900001, '12', sub { undef }, sub { 1 } ),
    'an unreadable live PID is not mistaken for a gone generation' );

# _listener_owners($port) asks lsof for owners of one fixture port.
# Input is a decimal TCP port; output is a sorted process-ID array ref.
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

my $server = Developer::Dashboard::WebSocket->new(
    paths         => $paths,
    setup_seconds => 30,
);
my $start_attempted = 1;
my $started = eval { $server->start; 1 };
my $start_error = $@;
my $companion_pid;
my $owner_ticks;
my $safe_owner_generation = 0;
END {
    if ($start_attempted) {
        my $stopped = eval { $server->stop };
        my $stop_error = $@;
        diag "fixture WebSocket cleanup failed: $stop_error"
          if $stop_error || !$stopped;
    }
}

ok( $started, 'the WebSocket service starts before process identity is inspected' )
  or diag $start_error;

my $port = $started ? $server->port : undef;
ok( defined $port && $port =~ /\A[1-9][0-9]*\z/,
    'startup reports the real non-zero listener port' );

my $owners = defined $port ? _listener_owners($port) : [];
is( scalar @{$owners}, 1,
    'exactly one operating-system process owns the listening socket' );

$companion_pid = @{$owners} == 1 ? $owners->[0] : undef;
ok( defined $companion_pid && $companion_pid != $$,
    'the listener belongs to a distinct companion process, not the web/test process' );

$owner_ticks = defined $companion_pid ? _process_start_ticks($companion_pid) : undef;
$safe_owner_generation = defined $companion_pid
  && defined $owner_ticks
  && _descends_from( $companion_pid, $$ )
  && ( _process_start_ticks($companion_pid) // q{} ) eq $owner_ticks;
ok( $safe_owner_generation,
    'the exact listener-owner generation belongs to this test process tree before stop' );

my $owner_matches_before_stop = $safe_owner_generation
  && ( _process_start_ticks($companion_pid) // q{} ) eq $owner_ticks;
my $stop_ok = $started && $owner_matches_before_stop && eval { $server->stop };
ok( $stop_ok, 'stop confirms the started WebSocket generation' )
  or diag $owner_matches_before_stop ? $@ : 'refusing stop because listener ownership is not proven at action time';
$started = 0 if $stop_ok;
$start_attempted = 0 if $stop_ok;

my $deadline = clock_gettime(CLOCK_MONOTONIC) + 2;
while ( defined $owner_ticks
    && _generation_is_gone( $companion_pid, $owner_ticks, sub { _process_start_ticks($_[0]) }, sub { -d "/proc/$_[0]" } ) == 0
    && clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
    sleep 0.02;
}
ok( defined $owner_ticks
      && _generation_is_gone( $companion_pid, $owner_ticks, sub { _process_start_ticks($_[0]) }, sub { -d "/proc/$_[0]" } ),
    'the exact distinct companion generation is gone after confirmed stop' );

# _process_start_ticks($pid)
# Reads a process-generation token from Linux procfs. Input is a PID;
# output is its start-time tick string or undef when the process is gone.
sub _process_start_ticks {
    my ($pid) = @_;
    return undef if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    open my $fh, '<', "/proc/$pid/stat" or return undef;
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
# Reads the current parent PID from Linux procfs. Input is a PID;
# output is a positive parent PID or undef when unavailable.
sub _process_parent_pid {
    my ($pid) = @_;
    return undef if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    open my $fh, '<', "/proc/$pid/stat" or return undef;
    my $stat = do { local $/; <$fh> };
    close $fh or die "cannot close /proc/$pid/stat: $!";
    my ($tail) = defined $stat ? $stat =~ /\A\d+ \(.*\) (.*)\z/s : ();
    my @field = split ' ', $tail // q{};
    return $field[1] if @field > 1 && $field[1] =~ /\A[1-9][0-9]*\z/;
    return undef;
}

# _descends_from($pid, $ancestor)
# Establishes that a process belongs to the supplied ancestor's tree.
# Inputs are positive PIDs; output is true only for a bounded ancestry walk.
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

t/1243-issue595-companion-identity-linux.t - prove listener process identity and stop reaping

=head1 PURPOSE

This Issue 595 pin checks process identity at the operating-system boundary. It starts a WebSocket service on an ephemeral loopback port, asks C<lsof> for the owner of that exact listening port, and records the process start-time token. Before calling C<stop>, it requires that exact generation to descend from this test process; an unrelated listener owner is never passed to C<stop>. After confirmed stop, it requires the recorded generation to be gone.

=head1 WHY IT EXISTS

Issue 595 moves the WebSocket loop into a companion process so product realtime can work without Perl interpreter threads. A reachable socket alone cannot distinguish a companion from the existing in-process/threaded implementation. This pin proves the listener owner independently of the product, guards the stop call with ancestry and PID-generation evidence, and checks that stop reaps the same generation.

=head1 WHEN TO USE

Run this file while changing WebSocket companion launch, readiness, identity, or stop handling. It is a narrow Linux process identity pin; it does not prove the full WebSocket protocol, control-channel security, crash handling, auth, TLS composition, or other operating systems.

=head1 HOW TO USE

  d2 exec prove -blv t/1243-issue595-companion-identity-linux.t

The test uses an isolated temporary home and port zero, which lets the operating system select a listener port. It does not start external services or alter repository configuration.

=head1 WHAT USES IT

The Issue 595 companion-process TDD workflow uses this pin before product implementation. A successful baseline requires the OS-visible listener owner to be a distinct live process and requires that process to disappear after the service's confirmed stop.

=head1 EXAMPLES

Run the identity pin alone during its TDD cycle:

  d2 exec prove -blv t/1243-issue595-companion-identity-linux.t

=head1 LIMITS

This file judges Linux only and names other operating systems as skipped because it reads Linux procfs directly. Any live process descriptor directory that exists but cannot be read makes the visibility assertion fail; the owner count is not treated as complete evidence in that environment. A skip is not evidence for macOS or Windows. The pin does not establish threadless realtime or prove that every product path avoids plain C<go()>; separate Issue 595 tests own those claims.

=cut
