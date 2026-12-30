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
use Time::HiRes qw(time sleep);

plan skip_all => 'this pin reads Linux procfs process descriptors'
  if $^O ne 'linux';
plan skip_all => 'lsof is required to inspect only this fixture listener port'
  if !grep { -x File::Spec->catfile( $_, 'lsof' ) } File::Spec->path;
plan tests => 16;

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Config;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::WebSocket::Companion;
use Local::WebSocketProbe;

require Developer::Dashboard::WebSocket;

my @procfs_visibility_errors;
my @sentinel_visibility_errors;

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

pipe( my $sentinel_read, my $sentinel_write ) or die "cannot create sentinel pipe: $!";
my @sentinel_targets;
for my $fd_path ( "/proc/$$/fd/" . fileno($sentinel_read), "/proc/$$/fd/" . fileno($sentinel_write) ) {
    my $target = readlink $fd_path;
    if ( defined $target ) {
        push @sentinel_targets, $target;
    }
    elsif ( -e $fd_path || -l $fd_path ) {
        push @sentinel_visibility_errors, "$fd_path: $!";
    }
}
my %parent_fds_before = map { $_ => 1 } @{ _process_fd_targets($$) };
my $secret_sentinel = 'issue595-control-secret-sentinel-' . $$;
local $ENV{DD_ISSUE595_CONTROL_SECRET_SENTINEL} = $secret_sentinel;
my $control_ready_file = File::Spec->catfile(
    $paths->temp_root, 'issue595-control-probe-ready-' . $$ . '.txt' );

my $control_owner = Developer::Dashboard::WebSocket::Companion->new;
my $control_pid = $control_owner->start( {
    mode              => 'control-probe',
    ready_dir         => $paths->temp_root,
    control_eof_file  => $control_ready_file,
} );
my $control_ready;
my $control_ready_deadline = time() + 10;
while ( time() < $control_ready_deadline ) {
    if ( -f $control_ready_file ) {
        open my $ready_fh, '<', $control_ready_file
          or die "cannot read control-probe readiness file: $!";
        my $record = <$ready_fh>;
        close $ready_fh or die "cannot close control-probe readiness file: $!";
        if ( defined $record && $record =~ /\n\z/ ) {
            $control_ready = $record;
            last;
        }
    }
    sleep 0.01;
}
is( $control_ready, "READY\n",
    'the companion consumes its startup frame before descriptor inspection and stop' );
my $control_fds = defined $control_pid ? _process_fd_targets($control_pid) : [];
my $control_fd_entries = defined $control_pid ? _process_fd_entries($control_pid) : [];
my %control_parent_pipes = map { $_ => 1 }
  grep { /\Apipe:\[\d+\]\z/ && !$parent_fds_before{$_} }
  @{ _process_fd_targets($$) };
my @owned_control_pipes = grep { $control_parent_pipes{$_} }
  grep { /\Apipe:\[\d+\]\z/ } @{$control_fds};
my $control_environ = defined $control_pid
  ? _read_proc_bytes("/proc/$control_pid/environ")
  : q{};
ok( defined $control_pid && $control_pid != $$,
    'the control-channel owner is a distinct spawned process' );
ok( @owned_control_pipes,
    'parent and companion share a private inherited control pipe candidate' );
my @control_stdin = grep {
    $_->{fd} == 0
      && $control_parent_pipes{ $_->{target} }
      && $_->{target} =~ /\Apipe:\[\d+\]\z/
      && defined $_->{flags}
      && ( oct($_->{flags}) & 3 ) == 0
} @{$control_fd_entries};
my @control_write_ends = grep {
    $control_parent_pipes{ $_->{target} }
      && $_->{target} =~ /\Apipe:\[\d+\]\z/
      && defined $_->{flags}
      && ( oct($_->{flags}) & 3 ) != 0
} @{$control_fd_entries};
ok( @control_stdin && !@control_write_ends,
    'child stdin is the read end of the parent control pipe with no child writer to block EOF' );
ok( index( $control_environ, $secret_sentinel ) < 0,
    'the companion removes the parent sentinel from its environment' );
my $control_stopped = eval { $control_owner->stop };
die "unable to stop control-pipe fixture child: " . ( $@ || 'stop returned false' )
  if !$control_stopped;
unlink $control_ready_file if -e $control_ready_file;

my $server = Developer::Dashboard::WebSocket->new(
    paths         => $paths,
    setup_seconds => 30,
);
my $start_attempted = 1;
my $started = eval { $server->start; 1 };
my $start_error = $@;
END {
    local $?;
    if ($start_attempted) {
        my $stopped = eval { $server->stop };
        my $stop_error = $@;
        diag "fixture WebSocket cleanup failed: $stop_error"
          if $stop_error || !$stopped;
    }
}

ok( $started, 'the service reaches startup before control-channel descriptors are inspected' )
  or diag $start_error;
my $port = $started ? $server->port : undef;
my ( $probe, $status ) = defined $port ? Local::WebSocketProbe::ws_handshake($port) : ( undef, undef );
ok( $probe && ( $status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the reported WebSocket listener answers a real handshake' );
close $probe if $probe;

my $owners = defined $port ? _listener_owners_for_port($port) : [];
is( scalar @{$owners}, 1, 'the WebSocket listener has exactly one OS-visible owner' );
my $companion_pid = @{$owners} == 1 ? $owners->[0]{pid} : undef;
ok( defined $companion_pid && $companion_pid != $$,
    'the listener belongs to a distinct companion process' );

my $owner_fds = defined $companion_pid ? _process_fd_targets($companion_pid) : [];
my %parent_pipes = map { $_ => 1 }
  grep { /\Apipe:\[\d+\]\z/ && !$parent_fds_before{$_} }
  @{ _process_fd_targets($$) };
my @shared_control_pipes = grep { $parent_pipes{$_} } grep { /\Apipe:\[\d+\]\z/ } @{$owner_fds};
my %sentinel = map { $_ => 1 } @sentinel_targets;
@shared_control_pipes = grep { !$sentinel{$_} } @shared_control_pipes;
ok( @shared_control_pipes,
    'the running companion and parent share a non-sentinel inherited pipe candidate' );

my @leaked_sentinels = grep { $sentinel{$_} } @{$owner_fds};
is_deeply( \@leaked_sentinels, [],
    'an unrelated parent sentinel pipe is not inherited by the companion' );

my $environ = defined $companion_pid ? _read_proc_bytes("/proc/$companion_pid/environ") : q{};
my $cmdline = defined $companion_pid ? _read_proc_bytes("/proc/$companion_pid/cmdline") : q{};
my $secret_visible = defined $companion_pid && $companion_pid == $$
  ? ( ( $ENV{DD_ISSUE595_CONTROL_SECRET_SENTINEL} // q{} ) eq $secret_sentinel ? 1 : 0 )
  : ( index( $environ, $secret_sentinel ) >= 0 || index( $cmdline, $secret_sentinel ) >= 0 ? 1 : 0 );
ok( defined $companion_pid
      && !$secret_visible,
    'the sentinel control secret is absent from companion environment and argv' );

my @listen_ports = defined $companion_pid ? _listening_ports_for_pid($companion_pid) : ();
my $distinct_companion = defined $companion_pid && $companion_pid != $$;
is_deeply( \@listen_ports, [ $distinct_companion && defined $port ? $port : -1 ],
    'the companion exposes only its WebSocket listener, with no TCP control listener' );
ok( !@procfs_visibility_errors,
    'all procfs descriptor, environment and command-line reads were visible' )
  or diag 'unreadable live procfs item(s): '
    . join ' | ', @procfs_visibility_errors[ 0 .. ( $#procfs_visibility_errors < 9 ? $#procfs_visibility_errors : 9 ) ];
ok( !@sentinel_visibility_errors && @sentinel_targets == 2,
    'both fixture sentinel descriptors had readable procfs link targets' )
  or diag 'unreadable sentinel link(s): ' . join ' | ', @sentinel_visibility_errors;

my $stop_ok = $started && eval { $server->stop };
ok( $stop_ok, 'the WebSocket generation stops after descriptor inspection' ) or diag $@;
$start_attempted = 0 if $stop_ok;
close $sentinel_read or die "cannot close sentinel read end: $!";
close $sentinel_write or die "cannot close sentinel write end: $!";

END {
    close $sentinel_read
      if defined $sentinel_read && defined fileno($sentinel_read);
    close $sentinel_write
      if defined $sentinel_write && defined fileno($sentinel_write);
}

# _listener_owners_for_port($port)
# Uses lsof for one fixture port. Input is a TCP port; output is a sorted
# list of hash refs containing pid and port.
sub _listener_owners_for_port {
    my ($port) = @_;
    return [] if !defined $port || $port !~ /\A[1-9][0-9]*\z/;
    my ( $stdout, $stderr, $exit ) = capture {
        system( 'lsof', '-nP', '-t', "-iTCP:$port", '-sTCP:LISTEN' );
    };
    die "lsof could not inspect fixture port $port (exit $exit): $stderr"
      if $exit != 0 && $exit != 256;
    my %owners = map { $_ => 1 } grep { /\A[1-9][0-9]*\z/ } split /\s+/, $stdout;
    return [ map { { pid => $_, port => 0 + $port } } sort { $a <=> $b } keys %owners ];
}

# _listening_ports_for_pid($pid)
# Returns the sorted TCP listen ports whose socket inodes appear in the
# given process's descriptors. Input is a positive PID; output is ports.
sub _listening_ports_for_pid {
    my ($pid) = @_;
    return () if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    my %sockets;
    for my $target ( @{ _process_fd_targets($pid) } ) {
        $sockets{$1} = 1 if $target =~ /\Asocket:\[(\d+)\]\z/;
    }
    my %ports;
    for my $table ( '/proc/net/tcp', '/proc/net/tcp6' ) {
        open my $fh, '<', $table or die "cannot read $table: $!";
        while ( my $line = <$fh> ) {
            my @field = split ' ', $line;
            next if @field < 10 || $field[3] ne '0A' || !$sockets{ $field[9] };
            my ( undef, $local_port ) = split /:/, $field[1], 2;
            $ports{ hex($local_port) } = 1 if defined $local_port && $local_port =~ /\A[0-9A-Fa-f]+\z/;
        }
        close $fh or die "cannot close $table: $!";
    }
    return sort { $a <=> $b } keys %ports;
}

# _process_fd_targets($pid)
# Reads symlink targets in one Linux process's descriptor directory.
# Input is a positive PID; output is an array ref of defined targets.
sub _process_fd_targets {
    my ($pid) = @_;
    return [] if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    my $fd_dir = "/proc/$pid/fd";
    my $dh;
    if ( !opendir $dh, $fd_dir ) {
        push @procfs_visibility_errors, "$fd_dir: $!" if -d $fd_dir;
        return [];
    }
    my @names = grep { /\A\d+\z/ } readdir $dh;
    closedir $dh or die "cannot close /proc/$pid/fd: $!";
    my @targets;
    for my $name (@names) {
        my $path = "$fd_dir/$name";
        my $target = readlink $path;
        if ( defined $target ) {
            push @targets, $target;
        }
        elsif ( -e $path || -l $path ) {
            push @procfs_visibility_errors, "$path: $!";
        }
    }
    return \@targets;
}

# _process_fd_entries($pid)
# Reads each visible descriptor target and access mode from procfs.
# Input is a positive PID; output is entries containing fd, target and flags.
sub _process_fd_entries {
    my ($pid) = @_;
    return [] if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    my $fd_dir = "/proc/$pid/fd";
    my $dh;
    if ( !opendir $dh, $fd_dir ) {
        push @procfs_visibility_errors, "$fd_dir: $!" if -d $fd_dir;
        return [];
    }
    my @names = grep { /\A\d+\z/ } readdir $dh;
    closedir $dh or die "cannot close /proc/$pid/fd: $!";
    my @entries;
    for my $name (@names) {
        my $fd_path = "$fd_dir/$name";
        my $target = readlink $fd_path;
        if ( !defined $target ) {
            push @procfs_visibility_errors, "$fd_path: $!" if -e $fd_path || -l $fd_path;
            next;
        }
        my $info_path = "/proc/$pid/fdinfo/$name";
        open my $info, '<', $info_path or do {
            push @procfs_visibility_errors, "$info_path: $!" if -e $info_path;
            next;
        };
        my $flags;
        while ( my $line = <$info> ) {
            $flags = $1 if $line =~ /\Aflags:\s*([0-7]+)\s*\z/;
        }
        close $info or die "cannot close $info_path: $!";
        push @entries, { fd => 0 + $name, target => $target, flags => $flags };
    }
    return \@entries;
}

# _read_proc_bytes($path)
# Reads a procfs byte file such as environ or cmdline. Input is a path;
# output is its contents or an empty string if the process is gone.
sub _read_proc_bytes {
    my ($path) = @_;
    my $fh;
    if ( !open $fh, '<:raw', $path ) {
        my ($proc_dir) = $path =~ m{\A(/proc/[1-9][0-9]*)/};
        push @procfs_visibility_errors, "$path: $!" if defined $proc_dir && -d $proc_dir;
        return q{};
    }
    my $bytes = do { local $/; <$fh> };
    close $fh or die "cannot close $path: $!";
    return defined $bytes ? $bytes : q{};
}

__END__

=head1 NAME

t/1245-issue595-control-pipe.t - prove private inherited control pipe and no TCP control listener

=head1 PURPOSE

This Linux Issue 595 pin first checks the isolated launch controller's child
identity, shared stdin pipe and cleared environment. It then starts the
production WebSocket service and inspects its listener owner independently
through procfs. The production assertions require a distinct companion
process, a parent-shared non-sentinel inherited pipe candidate, no test secret
in the companion's environment or arguments, and no TCP listening socket
beyond the configured WebSocket listener. The controller smoke check does not
prove that its pipe currently carries production WebSocket control messages.

=head1 WHY IT EXISTS

The companion needs a bounded private control channel. A localhost TCP control listener would be reachable by an unowned local caller, while inherited test descriptors or token material in argv and environment widen the process trust boundary. This pin keeps those channel properties separate from the WebSocket handshake and parent-crash lifecycle pins.

=head1 WHEN TO USE

Run while changing companion spawn, inherited file descriptor handling, control channel setup, or process environment. It is Linux-only because it reads procfs directly; it does not judge Windows pipe ACLs or macOS descriptor behavior.

=head1 HOW TO USE

  d2 exec prove -blv t/1245-issue595-control-pipe.t

The test creates a temporary dashboard home, one unrelated pipe sentinel, and
a synthetic environment secret before starting both the controller smoke child
and the WebSocket service. The control-probe child publishes a complete READY
record after consuming its startup frame; the test waits for that record before
inspecting descriptors and closing the pipe. The service uses port zero so the
operating system selects the realtime listener. Unreadable live process
descriptor or metadata paths are an explicit failed assertion, not an empty
result interpreted as absence.

=head1 WHAT USES IT

The Issue 595 pin-first workflow uses this file to verify the production process boundary. The product must spawn a companion with a private inherited stdin pipe and bind its WebSocket listener in that process. The initial startup configuration and parent-close EOF use the pipe; readiness is reported through a private file in the dashboard temporary root.

=head1 EXAMPLES

Run only the control pipe pin:

  d2 exec prove -blv t/1245-issue595-control-pipe.t

=head1 LIMITS

This pin proves that production listener ownership belongs to a distinct child, that the parent and child share a non-sentinel inherited pipe, and that unrelated descriptors and test secrets do not cross the process boundary. Unreadable sentinel links fail the visibility assertion and cannot establish non-inheritance. The companion receives startup settings over the pipe and exits when its parent closes it. This file does not inspect frame bytes, prove frame bounds, bounded queues, backpressure, malformed frame rejection, or Windows pipe security.

=cut
