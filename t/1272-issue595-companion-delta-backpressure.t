#!/usr/bin/env perl

use strict;
use warnings FATAL => 'all';

use Encode qw(encode_utf8);
use File::Spec;
use FindBin qw($Bin);
use IO::Select;
use IO::Socket::INET;
use Errno qw(EAGAIN EWOULDBLOCK EPIPE);
use JSON::XS ();
use Socket qw(SOL_SOCKET SO_RCVBUF SO_SNDBUF);
use Time::HiRes qw(sleep time);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Collector;
use Developer::Dashboard::Config;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::WebSocket;
use Local::WebSocketProbe;

plan tests => 24;

# Classify one nonblocking socket write result. Positive bytes mean progress,
# EAGAIN/EWOULDBLOCK prove backpressure, and all other outcomes are failures.
# Arguments are the syswrite byte count and numeric errno captured immediately
# after syswrite. Returns 'written' or 'backpressure'; dies on zero or errors.
sub _classify_staging_write {
    my ( $written, $error ) = @_;
    if ( defined $written ) {
        die "zero-byte TCP staging write\n" if !$written;
        return 'written';
    }
    die "unexpected TCP staging write failure with no errno\n"
      if !defined $error;
    return 'backpressure'
      if $error == EAGAIN || $error == EWOULDBLOCK;
    die "unexpected TCP staging write failure (errno $error)\n";
}

# _is_retryable_bind_collision($error)
# Identifies the one startup failure caused by another parallel pin winning
# the free-port race. Input is the companion startup error; output is a boolean.
sub _is_retryable_bind_collision {
    my ($error) = @_;
    return defined $error
      && $error =~ /Unable to bind the websocket listener on 127\.0\.0\.1:\d+: Address already in use/
      ? 1
      : 0;
}

# _stop_failed_companion_start($server)
# Confirms cleanup before a failed bind attempt can be retried. Input is the
# failed production server object. Output is true, or a visible cleanup error.
sub _stop_failed_companion_start {
    my ($server) = @_;
    my $cleaned = eval { $server->stop; 1 };
    die "WebSocket companion cleanup after a bind collision failed: "
      . ( $@ || 'stop returned false without an error message' )
      if !$cleaned;
    return 1;
}

# _start_companion_with_free_port($paths, $config)
# Starts a production companion on a probed loopback port, retrying only an
# explicit address-in-use collision from another parallel test. Inputs are
# the isolated path and config objects. Outputs are (server, started, error).
sub _start_companion_with_free_port {
    my ( $paths, $config ) = @_;
    my ( $server, $last_error );
    for ( 1 .. 5 ) {
        Local::WebSocketProbe::set_web_config( $config,
            { websocket_port => Local::WebSocketProbe::free_port() } );
        $server = Developer::Dashboard::WebSocket->new(
            paths => $paths, idle_seconds => 2, liveness_seconds => 6 );
        my $started = eval { $server->start; 1 };
        return ( $server, 1, undef ) if $started;
        $last_error = $@ || 'WebSocket companion startup failed without an error message';
        last if !_is_retryable_bind_collision($last_error);
        _stop_failed_companion_start($server);
    }
    return ( $server, 0, $last_error );
}

{
    package Local::FailedStartCleanup;
    sub stop {
        my ($self) = @_;
        $self->{stop_calls}++;
        die "cleanup was not confirmed\n" if $self->{fail_cleanup};
        return 1;
    }
}

my $cleaned_server = bless {}, 'Local::FailedStartCleanup';
my $cleanup_result = eval { _stop_failed_companion_start($cleaned_server); 1 };
ok( $cleanup_result, 'a failed companion start can be explicitly stopped before retry' );
is( $cleaned_server->{stop_calls}, 1, 'the failed companion receives one cleanup attempt' );
my $unclean_server = bless { fail_cleanup => 1 }, 'Local::FailedStartCleanup';
my $unclean_result = eval { _stop_failed_companion_start($unclean_server); 1 };
ok( !$unclean_result && $@ =~ /cleanup was not confirmed/,
    'an unconfirmed failed-start cleanup remains an explicit error' );
is( $unclean_server->{stop_calls}, 1, 'the cleanup failure is not hidden by another attempt' );

is( _is_retryable_bind_collision(
        'WebSocket companion startup failed: Unable to bind the websocket listener on 127.0.0.1:34547: Address already in use' ),
    1, 'an exact local WebSocket port collision may select a fresh test port' );
is( _is_retryable_bind_collision(
        'WebSocket companion startup failed: Unable to bind the websocket listener on 127.0.0.1:34547: Permission denied' ),
    0, 'a non-collision startup failure is never retried as a port race' );

is( _classify_staging_write( 8192, 0 ), 'written',
    'a successful staging write is not mistaken for backpressure' );
is( _classify_staging_write( undef, EAGAIN ), 'backpressure',
    'EAGAIN proves a full nonblocking send queue' );
is( _classify_staging_write( undef, EWOULDBLOCK ), 'backpressure',
    'EWOULDBLOCK proves a full nonblocking send queue' );
my $unexpected_write_error = eval {
    _classify_staging_write( undef, EPIPE );
    1;
};
ok( !$unexpected_write_error && $@ =~ /unexpected TCP staging write failure/,
    'an unrelated write error fails instead of claiming backpressure' );
my $zero_write = eval {
    _classify_staging_write( 0, 0 );
    1;
};
ok( !$zero_write && $@ =~ /zero-byte TCP staging write/,
    'a zero-byte write fails instead of claiming backpressure' );

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

my $name = 'ws.issue595.backpressure';
my $collector = Developer::Dashboard::Collector->new( paths => $paths );
my $job_path = $collector->write_job(
    $name,
    { name => $name, command => 'true', cwd => 'home', interval => 60 },
);
ok( -f $job_path, 'the production collector job is present before companion startup' );

my $line = 'issue595-delta-' x 8_000;
my $combined = File::Spec->catfile( $paths->collector_dir($name), 'combined' );
open my $combined_fh, '>:raw', $combined
  or die "cannot create collector output '$combined': $!";
print {$combined_fh} encode_utf8($line) . "\n"
  or die "cannot write collector output '$combined': $!";
close $combined_fh
  or die "cannot close collector output '$combined': $!";

my ( $server, $started, $startup_error ) = _start_companion_with_free_port( $paths, $config );
ok( $started, 'the production companion starts for the backpressure round trip' )
  or diag $startup_error || 'unknown companion startup error';

my ( $socket, $status ) = $started
  ? Local::WebSocketProbe::ws_handshake( $server->port )
  : ( undef, undef );
is( $status, 'HTTP/1.1 101 Switching Protocols',
    'the real WebSocket client upgrades against the companion listener' );

my $buffer_set = $socket
  ? setsockopt( $socket, SOL_SOCKET, SO_RCVBUF, pack( 'i', 8192 ) )
  : undef;
ok( defined $buffer_set && $buffer_set,
    'the client receive window is constrained before the production delta is subscribed' );

my $sent = $socket
  ? Local::WebSocketProbe::ws_send_text( $socket, "ws:collector:$name" )
  : 0;
ok( $sent, 'the client subscribes to the real collector producer' );

# Leave the client unread while the companion queues and flushes the large
# collector delta. Resuming reads must deliver that one production value.
sleep 0.25;
my @wire = $socket ? Local::WebSocketProbe::ws_collect_text( $socket, 6 ) : ();
my @payloads;
for my $frame (@wire) {
    my $decoded = eval { JSON::XS->new->utf8(1)->decode($frame) };
    push @payloads, $decoded->{payload}
      if ref($decoded) eq 'HASH' && defined $decoded->{payload};
}
my $delta_copies = scalar( grep { $_ eq $line } @payloads );
diag( 'text_frames=' . scalar(@wire) . ' payload_lengths=' . join( ',', map { length $_ } @payloads ) )
  if $delta_copies != 1;
is( $delta_copies, 1,
    'the retained production delta is delivered once after the client resumes reading' );

my @later = $socket ? Local::WebSocketProbe::ws_collect_text( $socket, 0.25 ) : ();
my $later_copies = 0;
for my $frame (@later) {
    my $decoded = eval { JSON::XS->new->utf8(1)->decode($frame) };
    $later_copies++
      if ref($decoded) eq 'HASH' && defined $decoded->{payload}
      && $decoded->{payload} eq $line;
}
is( $later_copies, 0, 'the production delta is not repeated on a later flush' );
close $socket or die "cannot close WebSocket test client: $!" if $socket;

SKIP: {
    # A real nonblocking TCP pair lets this pin establish a full kernel send
    # queue before asking the production WebSocket output queue to flush.
    my $listen = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1,
        ReuseAddr => 1, Proto => 'tcp',
    );
    my $peer = $listen
      ? IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $listen->sockport,
        Proto => 'tcp', Timeout => 3,
      )
      : undef;
    my $server_socket = $listen && $peer ? $listen->accept : undef;
    close $listen if $listen;
    my $staged;
    if ( $server_socket && $peer ) {
        binmode $server_socket;
        binmode $peer;
        my $server_nonblocking = $server_socket->blocking(0);
        my $peer_nonblocking = $peer->blocking(0);
        my $send_buffer = setsockopt(
            $server_socket, SOL_SOCKET, SO_SNDBUF, pack( 'i', 4096 ) );
        if ( $server_nonblocking && $peer_nonblocking
            && $send_buffer ) {
            for ( 1 .. 400 ) {
                my $written = syswrite( $server_socket, 'K' x 8192 );
                my $write_errno = 0 + $!;
                if ( _classify_staging_write( $written, $write_errno )
                    eq 'backpressure' ) {
                    $staged = 1;
                    last;
                }
            }
        }
    }
    skip 'platform did not allow a full nonblocking TCP send queue', 6 if !$staged;

    ok( $staged, 'the test socket reaches a proven full kernel send queue' );
    my $fd = fileno $server_socket;
    my $client = {
        fd => $fd, phase => 'open', sock => $server_socket,
        out => q{}, overflow => 0, subs => { "ws:collector:$name" => 1 },
    };
    my $state = { clients => { $fd => $client } };
    Developer::Dashboard::WebSocket::_queue_envelope(
        $client, "ws:collector:$name", $line, kind => 'output' );
    my $expected_frame = $client->{out};
    Developer::Dashboard::WebSocket::_flush_pending($state);
    ok( length $client->{out},
        'the production output queue retains pending bytes after the kernel queue is filled' );
    is( $client->{out}, substr( $expected_frame, -length( $client->{out} ) ),
        'the pending production output is the exact unsent suffix after a partial kernel write' );

    my $received = q{};
    my $deadline = time() + 8;
    while ( time() < $deadline && length $client->{out} ) {
        while (1) {
            my $read = sysread( $peer, my $chunk, 65_536 );
            last if !defined $read || !$read;
            $received .= $chunk;
        }
        Developer::Dashboard::WebSocket::_flush_pending($state);
        sleep(0.005) if length $client->{out};
    }
    shutdown( $server_socket, 1 )
      or die "cannot half-close the drained production test socket: $!";
    my $peer_select = IO::Select->new($peer);
    my $drain_deadline = time() + 2;
    my $peer_eof = 0;
    while ( time() < $drain_deadline ) {
        last if !$peer_select->can_read(0.05);
        my $read = sysread( $peer, my $chunk, 65_536 );
        next if !defined $read;
        if ( !$read ) {
            $peer_eof = 1;
            last;
        }
        $received .= $chunk;
    }
    diag('peer did not observe EOF after half-close') if !$peer_eof;
    ok( !length $client->{out},
        'the production queue drains when the peer resumes reading' );
    my $copies = () = $received =~ /\Q$line\E/g;
    diag( 'received_bytes=' . length($received)
        . ' payload_index=' . index( $received, $line )
        . ' frame_bytes=' . length($expected_frame)
        . ' out_bytes=' . length( $client->{out} )
        . ' client_present=' . ( $state->{clients}{$fd} ? 1 : 0 )
        . ' phase=' . ( $client->{phase} // q{} ) )
      if $copies != 1;
    is( $copies, 1,
        'the production delta crosses the bounded queue exactly once after capacity returns' );
    Developer::Dashboard::WebSocket::_flush_pending($state);
    is( length $client->{out}, 0,
        'a later production flush does not recreate the delivered delta' );
    close $server_socket;
    close $peer;
}

END {
    local $?;
    if ( $server && $server->{running} ) {
        $server->stop;
    }
}

__END__

=head1 NAME

t/1272-issue595-companion-delta-backpressure.t - Retain a production WebSocket delta across slow-client reads

=head1 PURPOSE

This Issue 595 integration pin starts the real companion, subscribes a real
RFC 6455 client to a collector, and makes the client receive window small
before the collector emits a large delta. The client pauses reads briefly,
then resumes. The test requires the exact delta to arrive once and only once.

=head1 WHY IT EXISTS

The WebSocket output path queues complete frames and retries pending writes
after temporary socket backpressure. Codec-only tests cannot show that a
production collector delta survives the companion runtime and reaches a
client after it starts reading again. This pin checks that complete path.

=head1 WHEN TO USE

Run this pin when changing companion startup, collector subscription routing,
client output buffering, socket flush retries, or the bounded output queue.

=head1 HOW TO USE

Run from the repository checkout with its built library paths available:

  prove -blv t/1272-issue595-companion-delta-backpressure.t

The test creates an isolated dashboard home, stores a collector job and a
large UTF-8 log line, starts the companion, performs a WebSocket handshake,
sets a small client receive buffer, subscribes, and delays reading. It then
decodes the received JSON envelopes and counts the exact payload before
checking that a later drain does not repeat it. A second production-path
check fills a nonblocking TCP send queue, queues a complete collector delta
with the WebSocket envelope function, proves that the server out-buffer keeps
the whole frame, drains the peer, and verifies that the frame crosses exactly
once. Platforms that cannot stage a full local TCP send queue skip only this
second set of assertions. Startup, handshake, socket-option, subscription,
delivery, duplicate, or teardown failures remain visible as test failures.
Only EAGAIN or EWOULDBLOCK counts as a full send queue. A zero-byte write or
an unrelated socket error fails the staging proof instead of being counted as
backpressure. Startup retries only an explicit loopback "Address already in
use" collision, which can happen while this pin runs alongside other tests;
permission, socket, protocol, and other startup errors fail immediately.
Before selecting another port, the failed server receives an explicit stop
call; an unconfirmed cleanup aborts the retry with its error visible.

=head1 EXAMPLES

Run the focused pin through the repository command wrapper:

  d2 exec prove -blv t/1272-issue595-companion-delta-backpressure.t

Use verbose TAP output to inspect the real companion and client assertions:

  prove -blv t/1272-issue595-companion-delta-backpressure.t

=head1 WHAT USES IT

The Issue 595 native platform workflow should run this pin on Linux, macOS,
and Windows alongside the companion lifecycle and protocol tests. It covers
the production collector-to-client delta path and complements the isolated
bounded ControlChannel codec test.

=cut
