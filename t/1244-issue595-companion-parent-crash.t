#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Capture::Tiny qw(capture);
use IO::Select;
use IO::Socket::INET;
use POSIX qw(_exit);
use Test::More;
use Time::HiRes qw(CLOCK_MONOTONIC clock_gettime sleep);

plan skip_all => 'this pin reads Linux /proc and uses fork'
  if $^O ne 'linux';
plan skip_all => 'lsof is required to inspect only this fixture listener port'
  if !grep { -x File::Spec->catfile( $_, 'lsof' ) } File::Spec->path;
plan tests => 14;

ok( _companion_generation_pending( 1, '12', undef ),
    'a present procfs entry with unreadable start ticks remains pending' );
ok( !_companion_generation_pending( 0, '12', undef ),
    'a disappeared procfs entry ends the exact-generation wait' );
ok( !_companion_generation_pending( 1, '12', '13' ),
    'a reused PID with different start ticks is not the original generation' );

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Config;
use Developer::Dashboard::PathRegistry;
use Local::WebSocketProbe;

require Developer::Dashboard::WebSocket;

ok( !_cleanup_parent_is_current(undef),
    'cleanup refuses to act before the test parent identity is initialised' );

my $home = tempdir( CLEANUP => 0 );
my $test_parent_pid = $$;
my $port_reservation = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1',
    LocalPort => 0,
    Listen    => 1,
    Proto     => 'tcp',
    ReuseAddr => 0,
) or die "cannot reserve a test port: $!";
my $port = $port_reservation->sockport;
close $port_reservation or die "cannot release reserved test port: $!";
my @procfs_visibility_errors;
my $neighbour_pid = fork();
die "cannot fork unrelated neighbour process: $!" if !defined $neighbour_pid;
if ( !$neighbour_pid ) {
    while (1) { sleep 1 }
}
pipe( my $ready_reader, my $ready_writer ) or die "cannot create readiness pipe: $!";
my $web_pid = fork();
die "cannot fork WebSocket service owner: $!" if !defined $web_pid;

if ( !$web_pid ) {
    close $ready_reader or _exit(90);
    local $ENV{HOME} = $home;
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $home,
        cwd             => $home,
        workspace_roots => [],
        project_roots   => [],
    );
    my $config = Developer::Dashboard::Config->for_paths($paths);
    make_path( $paths->config_root );
    $config->save_global( { web => { host => '127.0.0.1', websocket_port => $port } } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths         => $paths,
        setup_seconds => 30,
    );
    my $ok = eval { $server->start; 1 };
    if ( !$ok ) {
        my $error = $@ || 'start failed without an exception';
        $error =~ s/[\r\n]+/ /g;
        print {$ready_writer} "ERROR $error\n";
        close $ready_writer;
        _exit(91);
    }
    my $reported_port = $server->port;
    print {$ready_writer} "READY $reported_port\n";
    close $ready_writer;
    while (1) { sleep 1 }
}

close $ready_writer or die "cannot close readiness writer: $!";
my $ready_select = IO::Select->new($ready_reader);
my $ready_line;
if ( $ready_select->can_read(35) ) {
    my $chunk = q{};
    sysread( $ready_reader, $chunk, 512 );
    $ready_line = $chunk;
}
close $ready_reader or die "cannot close readiness reader: $!";
my ($reported_port) = defined $ready_line && $ready_line =~ /\AREADY ([1-9][0-9]*)\n\z/ ? ($1 + 0) : ();
ok( defined $reported_port && $reported_port == $port,
    'a separate WebSocket-owning process reports readiness on the requested port' )
  or diag defined $ready_line ? $ready_line : 'service readiness timed out';
my ( $ready_socket, $ready_status ) = defined $reported_port
  ? Local::WebSocketProbe::ws_handshake($reported_port)
  : ( undef, undef );
ok( $ready_socket && ( $ready_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the reported ready port answers a real WebSocket upgrade' );
close $ready_socket if $ready_socket;

my $owners = _listener_owners($port);
is( scalar @{$owners}, 1, 'the ready listener has exactly one OS-visible process owner' );
my @owned_generations = grep { _descends_from( $_, $web_pid ) } @{$owners};
my @owned_generation_ticks = map { [ $_, _process_start_ticks($_) ] } @owned_generations;
my $companion_pid = @owned_generations == 1 ? $owned_generations[0] : undef;
my $companion_ticks = @owned_generation_ticks == 1 ? $owned_generation_ticks[0][1] : undef;
ok( defined $companion_pid && $companion_pid != $web_pid,
    'the listener owner is a distinct descendant companion, not the service process' )
  or diag "service parent pid=" . ( $web_pid // 'undef' )
    . ", listener owner pid=" . ( $companion_pid // 'undef' )
    . ", owner start ticks=" . ( $companion_ticks // 'unreadable' );

my $service_parent_pid = $web_pid;
my $killed = kill 'KILL', $service_parent_pid;
my $waited = waitpid( $service_parent_pid, 0 );
$web_pid = undef if $waited == $service_parent_pid;
ok( $killed == 1 && $waited > 0,
    'the test kills and reaps the WebSocket-owning parent process' );

my $deadline = clock_gettime(CLOCK_MONOTONIC) + 10;
my $remaining_owners = _listener_owners($port);
my $current_ticks = defined $companion_pid ? _process_start_ticks($companion_pid) : undef;
while ( clock_gettime(CLOCK_MONOTONIC) < $deadline
    && ( @{$remaining_owners}
      || _companion_generation_pending(
        defined $companion_pid && -d "/proc/$companion_pid",
        $companion_ticks,
        $current_ticks,
      ) ) ) {
    sleep 0.05;
    $remaining_owners = _listener_owners($port);
    $current_ticks = defined $companion_pid ? _process_start_ticks($companion_pid) : undef;
}
is( scalar @{$remaining_owners}, 0,
    'the companion listener is gone within the shared ten-second parent-crash bound' );
ok( defined $companion_pid && defined $companion_ticks
      && ( !-d "/proc/$companion_pid"
        || ( defined $current_ticks && $current_ticks ne $companion_ticks ) ),
    'the exact companion process generation is gone within the same ten-second bound' );
ok( defined $neighbour_pid && kill( 0, $neighbour_pid ),
    'parent crash leaves the unrelated neighbour process alive' );
ok( !@procfs_visibility_errors,
    'listener and process-generation procfs visibility is complete' )
  or diag 'unreadable live procfs data: '
    . join ' | ', @procfs_visibility_errors[ 0 .. ( $#procfs_visibility_errors < 9 ? $#procfs_visibility_errors : 9 ) ];
{
    local $? = 7 << 8;
    _cleanup_test_children();
    is( $?, 7 << 8, 'END cleanup preserves the test process exit status' );
}
if ( defined $neighbour_pid && kill( 0, $neighbour_pid ) ) {
    kill 'TERM', $neighbour_pid;
    waitpid( $neighbour_pid, 0 );
}

sub _cleanup_test_children {
    local $?;
    return if !_cleanup_parent_is_current($test_parent_pid);
    if ( defined $web_pid && $web_pid > 0 ) {
        kill 'KILL', $web_pid;
        waitpid( $web_pid, 0 );
    }
    for my $generation (@owned_generation_ticks) {
        my ( $owned_pid, $owned_ticks ) = @{$generation};
        next if !defined $owned_ticks;
        next if ( _process_start_ticks($owned_pid) // q{} ) ne $owned_ticks;
        kill 'KILL', $owned_pid;
    }
    if ( defined $neighbour_pid && $neighbour_pid > 0 && kill( 0, $neighbour_pid ) ) {
        kill 'KILL', $neighbour_pid;
        waitpid( $neighbour_pid, 0 );
    }
    remove_tree($home) if defined $home && -d $home;
}

# _cleanup_parent_is_current($owner_pid)
# Confirms cleanup is running in the recorded test parent. Input is a defined
# or undefined owner PID; output is true only when it matches the current PID.
sub _cleanup_parent_is_current {
    my ($owner_pid) = @_;
    return defined $owner_pid && $owner_pid =~ /\A[1-9][0-9]*\z/ && $$ == $owner_pid;
}

END { _cleanup_test_children() }

# _listener_owners($port)
# Reads Linux TCP tables and descriptor links without consulting product code.
# Input is a decimal listener port; output is a sorted process-ID array ref.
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
# Reads a Linux process generation token to guard cleanup from PID reuse.
# Input is a positive PID; output is its /proc stat start-time field or undef.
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

# _companion_generation_pending($proc_entry_exists, $baseline_ticks, $current_ticks)
# Decides whether the exact companion generation can still be present.
# Inputs are procfs-entry existence and baseline/current start ticks; output is
# true only while the same generation may still be running.
sub _companion_generation_pending {
    my ( $proc_entry_exists, $baseline_ticks, $current_ticks ) = @_;
    return 0 if !$proc_entry_exists || !defined $baseline_ticks;
    return 1 if !defined $current_ticks;
    return $current_ticks eq $baseline_ticks ? 1 : 0;
}

# _descends_from($pid, $ancestor)
# Walks Linux parent IDs to establish that a listener owner belongs to
# this fixture's service process. Input is two positive PIDs; output is
# true only when the owner is the ancestor or its descendant.
sub _descends_from {
    my ( $pid, $ancestor ) = @_;
    return 0 if !defined $pid || !defined $ancestor;
    my %seen;
    my $at = $pid;
    for ( 1 .. 16 ) {
        return 1 if $at == $ancestor;
        return 0 if $seen{$at}++;
        my $parent = _process_parent_pid($at);
        return 0 if !defined $parent || $parent <= 1;
        $at = $parent;
    }
    return 0;
}

# _process_parent_pid($pid)
# Reads the Linux parent PID from procfs. Input is one positive PID;
# output is its numeric parent PID or undef if procfs cannot provide it.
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
    return $field[1] if @field > 1 && $field[1] =~ /\A\d+\z/;
    return undef;
}

__END__

=head1 NAME

t/1244-issue595-companion-parent-crash.t - prove companion cleanup after parent death

=head1 PURPOSE

This Linux-only Issue 595 pin starts a WebSocket service in a child process, discovers the listening socket owner through Linux procfs, and then kills and reaps the service-owning process. It requires the listener and exact recorded owner generation to disappear within one shared ten-second deadline, not two sequential windows.

=head1 WHY IT EXISTS

Issue 595 requires a WebSocket companion to be a separately identified process and requires parent crash cleanup through control-channel EOF. Ordinary stop and port-closure tests cannot reveal an orphan that survives after the supervising web process dies. This pin observes the OS listener owner and its process generation independently of the product.

=head1 WHEN TO USE

Run while changing companion ownership, readiness, parent-death handling, or lifecycle cleanup. This file is a Linux parent-crash pin and does not prove the control-channel frame protocol, auth, TLS composition, or macOS and Windows behavior.

=head1 HOW TO USE

  d2 exec prove -blv t/1244-issue595-companion-parent-crash.t

The fixture uses a temporary dashboard home, a pipe for readiness, and a port reserved as zero by the test harness before service startup. A successful ready message is followed by a real WebSocket upgrade to the reported port. It records each fixture-descended listener owner's Linux process start-time token before parent death so cleanup will never signal a reused PID. A separately forked neighbour is checked after the service parent is killed and reaped.

=head1 WHAT USES IT

The Issue 595 pin-first workflow uses this test to show the parent-crash orphan condition before a companion lifecycle implementation is attempted. The service process is test-owned and the cleanup guard kills only the exact listener process generation created by this fixture if the expected cleanup fails.

=head1 EXAMPLES

Run the parent-crash pin alone:

  d2 exec prove -blv t/1244-issue595-companion-parent-crash.t

The cleanup helper is also called directly by the test to prove its wait operations do not replace the test process exit status. Its END hook uses the same helper and returns immediately in forked children.

=head1 LIMITS

This test judges Linux procfs and fork only, and it does not claim a pass on unsupported systems. Any unreadable live descriptor or process-stat record fails the visibility assertion; unreadable generation data never counts as a dead process while the procfs entry remains present. A disappeared process entry ends that exact-generation wait, and changed start ticks identify PID reuse. The listener must first be identified as a distinct descendant process; a service that merely loses its in-process listener when its parent is killed is not a companion proof. After parent death, one monotonic test interval is shared by listener disappearance and exact-generation disappearance. If readiness times out or reports an error, the preselected port still allows the test to census fixture-owned listener generations and clean up only those exact PIDs after the service parent is reaped.

=cut
