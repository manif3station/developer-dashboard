#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Select;
use IO::Socket::INET;
use POSIX qw(_exit);
use Test::More;
use Time::HiRes qw(sleep);

plan skip_all => 'this pin uses Linux fork and procfs process-generation checks'
  if $^O ne 'linux';
plan tests => 7;

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Config;
use Developer::Dashboard::PathRegistry;

require Developer::Dashboard::WebSocket;

my $home = tempdir( CLEANUP => 1 );
my $signal_path = File::Spec->catfile( $home, 'foreign-owner-signals' );
my $reservation = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1',
    LocalPort => 0,
    Listen    => 1,
    Proto     => 'tcp',
    ReuseAddr => 0,
) or die "cannot reserve a fixture port: $!";
my $port = $reservation->sockport;
close $reservation or die "cannot close fixture port reservation: $!";
pipe( my $ready_reader, my $ready_writer ) or die "cannot create readiness pipe: $!";
my $holder_pid = fork();
die "cannot fork foreign listener fixture: $!" if !defined $holder_pid;
if ( !$holder_pid ) {
    close $ready_reader or _exit(90);
    my $holder = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => $port,
        Listen    => 4,
        Proto     => 'tcp',
        ReuseAddr => 0,
    );
    if ( !$holder ) {
        print {$ready_writer} "ERROR $!\n";
        close $ready_writer;
        _exit(91);
    }
    for my $signal (qw(HUP INT TERM QUIT USR1 USR2 ALRM)) {
        $SIG{$signal} = sub { _record_signal( $signal_path, $signal ) };
    }
    print {$ready_writer} "READY\n" or _exit(92);
    close $ready_writer or _exit(93);
    while ( my $client = $holder->accept() ) {
        print {$client} "FOREIGN-OWNER\n";
        close $client;
    }
    _exit(0);
}

close $ready_writer or die "cannot close readiness writer: $!";
my $ready_select = IO::Select->new($ready_reader);
my $ready_line;
if ( $ready_select->can_read(5) ) {
    my $chunk = q{};
    sysread( $ready_reader, $chunk, 256 );
    $ready_line = $chunk;
}
close $ready_reader or die "cannot close readiness reader: $!";
my $holder_ticks = _process_start_ticks($holder_pid);
END {
    local $?;
    if ( defined $holder_pid
        && defined $holder_ticks
        && ( _process_start_ticks($holder_pid) // q{} ) eq $holder_ticks ) {
        kill 'KILL', $holder_pid;
        waitpid( $holder_pid, 0 );
    }
}
ok( defined $ready_line && $ready_line eq "READY\n" && defined $holder_ticks,
    'the fixture foreign listener is running with a recorded process generation' )
  or diag defined $ready_line ? $ready_line : 'foreign listener readiness timed out';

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
my $server = Developer::Dashboard::WebSocket->new( paths => $paths, setup_seconds => 30 );
my $start_ok = eval { $server->start; 1 };
my $start_error = $@;
ok( !$start_ok,
    'startup refuses to adopt an already held foreign port' )
  or diag 'startup unexpectedly succeeded';
ok( defined $start_error
      && $start_error =~ /127\.0\.0\.1/
      && $start_error =~ /\b\Q$port\E\b/,
    'the refused start names the configured host and held port' )
  or diag $start_error || 'start failed without a diagnostic';

my $stop_result = eval { $server->stop };
my $stop_error = $@;
ok( $stop_result, 'stop on the refused server object returns without adopting the holder' )
  or diag $stop_error;

my $holder_client = IO::Socket::INET->new(
    PeerAddr => '127.0.0.1',
    PeerPort => $port,
    Proto    => 'tcp',
    Timeout  => 2,
);
my $holder_reply = q{};
if ($holder_client) {
    $holder_client->timeout(2);
    $holder_reply = <$holder_client> // q{};
    close $holder_client;
}
ok( $holder_reply eq "FOREIGN-OWNER\n",
    'the original holder still answers on its port after the refused start and stop' );

my $signals = _slurp($signal_path);
is( $signals, q{}, 'the refused service never signalled the foreign port owner' );
ok( ( _process_start_ticks($holder_pid) // q{} ) eq $holder_ticks,
    'the exact foreign owner generation remains alive and unchanged' );

# _record_signal($path, $name)
# Records a fixture signal for a parent assertion. Inputs are a file path
# and signal name; output is none, with any write failure made visible.
sub _record_signal {
    my ( $path, $name ) = @_;
    open my $fh, '>>', $path or _exit(94);
    print {$fh} "$name\n" or _exit(95);
    close $fh or _exit(96);
    return;
}

# _process_start_ticks($pid)
# Reads a Linux process generation token. Input is a PID; output is the
# /proc stat start-time tick string or undef if the process has exited.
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

# _slurp($path)
# Reads a fixture marker file. Input is the path; output is its contents,
# or an empty string when no signal marker exists.
sub _slurp {
    my ($path) = @_;
    return q{} if !-e $path;
    open my $fh, '<', $path or die "cannot read '$path': $!";
    my $value = do { local $/; <$fh> };
    close $fh or die "cannot close '$path': $!";
    return defined $value ? $value : q{};
}

__END__

=head1 NAME

t/1248-issue595-held-port-foreign-owner.t - preserve an existing foreign listener

=head1 PURPOSE

This Linux-only Issue 595 pin puts a fixture-owned TCP listener on the configured WebSocket port, attempts to start the product on that port, then calls stop on the refused server object. The fixture records catchable termination signals and answers a real connection so the test can prove the holder was neither signalled nor replaced.

=head1 WHY IT EXISTS

Issue 595 requires held-port refusal and identity-before-action: a port holder must remain untouched unless its exact owned process identity is proven. A port number alone is not authority to adopt or signal a process.

=head1 WHEN TO USE

Run this pin while changing WebSocket readiness, held-port handling, identity records, or stop behavior after failed startup.

=head1 HOW TO USE

  d2 exec prove -blv t/1248-issue595-held-port-foreign-owner.t

The test uses a temporary home, a reserved loopback port, and a forked listener fixture. Cleanup is restricted to the exact fixture PID generation recorded at startup. Non-Linux platforms skip because the pin relies on fork and Linux procfs.

=head1 WHAT USES IT

The Issue 595 pin-first workflow uses this file to verify foreign-holder safety before companion identity and port-reclaim implementation.

=head1 EXAMPLES

Run only the held-port safety pin:

  d2 exec prove -blv t/1248-issue595-held-port-foreign-owner.t

=head1 LIMITS

This Linux process fixture proves one held-port refusal and one refused-object stop path. It does not prove PID reuse, stale-marker recovery, companion identity across configuration changes, or the other platform lifecycle legs. It will be red if product startup returns without a useful host-and-port refusal or if any action reaches the fixture owner.

=cut
