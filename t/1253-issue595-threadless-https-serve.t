#!/usr/bin/env perl

use strict;
use warnings;

use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Socket::INET;
use IO::Socket::SSL ();
use POSIX qw(WNOHANG);
use Test::More;
use Time::HiRes qw(CLOCK_MONOTONIC clock_gettime sleep);

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::GoRoutine qw(spawn);
use Developer::Dashboard::Config;
use Developer::Dashboard::PathRegistry;

my $threadless = !defined $Config::Config{useithreads}
  || $Config::Config{useithreads} eq 'undef';
plan skip_all => 'this product HTTPS pin requires the workflow-built threadless Perl'
  if !$threadless;
plan tests => 7;

ok( $threadless, 'the deciding HTTPS test uses a threadless Perl' );

my $repo_root = File::Spec->catdir( $Bin, '..' );
my $dashboard = File::Spec->catfile( $repo_root, 'bin', 'd2' );
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
my $port = _reserve_port();
die 'cannot reserve a loopback port for the threadless HTTPS fixture'
  if !defined $port;
my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    cwd             => $home,
    workspace_roots => [],
    project_roots   => [],
);
make_path( $paths->config_root );
Developer::Dashboard::Config->for_paths($paths)->save_global(
    { web => { host => '127.0.0.1', port => $port, websocket_port => 0 } }
);
my $serve_pid = spawn(
      [ $^X, "-I$repo_root/lib", "-I$repo_root/blib/lib", "-I$repo_root/blib/arch",
        $dashboard, 'serve', '--foreground', '--host', '127.0.0.1', '--port', $port, '--ssl' ],
      { cwd => $home, env => { HOME => $home } },
    );
ok( $serve_pid, 'the public HTTPS service starts from the CLI under threadless Perl' );

my $plain_response = $serve_pid ? _wait_for_http($port) : q{};
like( $plain_response, qr/\AHTTP\/1\.[01] 307\b/,
    'the public HTTPS frontend redirects plain HTTP on its configured port' );
like( $plain_response, qr/\r\nLocation: https:\/\/127\.0\.0\.1:\Q$port\E\//i,
    'the redirect names the same public HTTPS port' );

my $https_response = $serve_pid ? _wait_for_https($port) : q{};
like( $https_response, qr/\AHTTP\/1\.[01] 200\b/,
    'the dashboard serves a real HTTPS request under threadless Perl' );

my $test_owner_pid = $$;
my $forked_exit_pid = fork();
die "cannot fork END ownership fixture: $!" if !defined $forked_exit_pid;
if ( !$forked_exit_pid ) {
    exit 0;
}
waitpid( $forked_exit_pid, 0 ) == $forked_exit_pid
  or die 'cannot reap END ownership fixture child';
ok( _tcp_accepts($port), 'a forked test child cannot stop its parent-owned HTTPS service in END' );

my $stopped = _stop_exact_child($serve_pid);
$serve_pid = undef if $stopped;
ok( $stopped && !_tcp_accepts($port),
    'confirmed stop closes the HTTPS listener and reaps the exact service child' );

# _reserve_port()
# Reserves then releases one loopback TCP port for this fixture. Input is
# nothing; output is an available ephemeral port or undef on allocation error.
sub _reserve_port {
    my $socket = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1,
        ReuseAddr => 1, Proto => 'tcp',
    ) or return undef;
    my $port = $socket->sockport;
    close $socket or die "cannot release reserved HTTPS fixture port: $!";
    return $port;
}

# _tcp_accepts($port)
# Checks whether a loopback TCP listener accepts this fixture port. Input is
# a TCP port; output is true when a connection succeeds.
sub _tcp_accepts {
    my ($port) = @_;
    return 0 if !defined $port;
    my $socket = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 0.2,
    );
    return 0 if !$socket;
    close $socket or die "cannot close HTTPS fixture probe: $!";
    return 1;
}

# _wait_for_http($port)
# Waits for the public listener, sends one plain HTTP request, and returns its
# response bytes. Input is a TCP port; output is a response or an empty string.
sub _wait_for_http {
    my ($port) = @_;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 25;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        my $socket = IO::Socket::INET->new(
            PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 0.5,
        );
        if ($socket) {
            print {$socket} "GET / HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nConnection: close\r\n\r\n"
              or die "cannot write plain HTTP fixture request: $!";
            my $response = do { local $/; <$socket> } // q{};
            close $socket or die "cannot close plain HTTP fixture socket: $!";
            return $response if length $response;
        }
        sleep 0.05;
    }
    return q{};
}

# _wait_for_https($port)
# Waits for a successful TLS handshake on the public port, requests the root
# dashboard route, and returns response bytes. Input is a TCP port; output is
# the HTTP response or an empty string when TLS never becomes ready.
sub _wait_for_https {
    my ($port) = @_;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 25;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        my $socket = IO::Socket::SSL->new(
            PeerHost => '127.0.0.1', PeerPort => $port,
            SSL_verify_mode => 0, Timeout => 1,
        );
        if ($socket) {
            print {$socket} "GET / HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nConnection: close\r\n\r\n"
              or die "cannot write HTTPS fixture request: $!";
            my $response = do { local $/; <$socket> } // q{};
            close $socket or die "cannot close HTTPS fixture socket: $!";
            return $response if length $response;
        }
        sleep 0.05;
    }
    return q{};
}

# _stop_exact_child($pid)
# Sends TERM to the one test-owned service child, waits up to ten seconds,
# escalates only while that unreaped PID is still live, and reaps it. Input is
# the child PID; output is true only when that exact child was reaped.
sub _stop_exact_child {
    my ($pid) = @_;
    return 0 if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    kill 'TERM', $pid or return 0;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 10;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        my $waited = waitpid( $pid, WNOHANG );
        return 1 if $waited == $pid;
        return 0 if $waited < 0;
        sleep 0.05;
    }
    return 0 if !kill 0, $pid;
    kill 'KILL', $pid or return 0;
    return waitpid( $pid, 0 ) == $pid ? 1 : 0;
}

END {
    local $?;
    _stop_exact_child($serve_pid) if defined $serve_pid && $$ == $test_owner_pid;
}

__END__

=head1 NAME

t/1253-issue595-threadless-https-serve.t - prove public HTTPS serving under threadless Perl

=head1 PURPOSE

Starts the public C<d2 serve --ssl> command under a threadless Perl, proves that plain HTTP redirects to the same HTTPS port, performs a real TLS request to the dashboard, then confirms that stopping the exact service child releases the listener.

=head1 WHY IT EXISTS

Issue 595 requires the product's serve, HTTP, SSL, and WebSocket paths to work on threadless Perl. A direct WebSocket object test cannot prove the public CLI starts the SSL frontend or that its TLS backend can serve a dashboard request.

=head1 WHEN TO USE

Run this pin on the native macOS threadless Perl lane when changing service startup, SSL backend lifecycle, or process-backed WebSocket composition.

=head1 HOW TO USE

  d2 exec prove -blv t/1253-issue595-threadless-https-serve.t

The test uses a temporary home, an operating-system-selected loopback port, the product CLI, and a real TLS client. It does not contact external services.

After the HTTPS request, the test forks a short-lived child and verifies that its inherited END hook cannot stop the service owned by the test parent.

=head1 WHAT USES IT

The Issue 595 native pin workflow uses this test on the threadless macOS lane as the public HTTPS part of the product-wide threadless proof.

=head1 EXAMPLES

Run only the threadless HTTPS proof:

  d2 exec prove -blv t/1253-issue595-threadless-https-serve.t

=head1 LIMITS

This file proves public HTTP-to-HTTPS redirect, TLS handshake, HTTPS response, and exact service-child shutdown. It does not prove WebSocket-over-TLS traffic or process ownership of the SSL backend; those remain separate ticket pins.

=cut
