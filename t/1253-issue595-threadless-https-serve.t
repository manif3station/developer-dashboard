#!/usr/bin/env perl

use strict;
use warnings;

use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Select;
use IO::Socket::INET;
use IO::Socket::IP;
use IO::Socket::SSL ();
use JSON::XS;
use POSIX qw(WNOHANG);
use Socket qw(SOCK_STREAM);
use Test::More;
use Time::HiRes qw(CLOCK_MONOTONIC clock_gettime sleep);

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::GoRoutine qw(spawn);
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Local::WebSocketProbe;

my $threadless = !defined $Config::Config{useithreads}
  || !$Config::Config{useithreads}
  || $Config::Config{useithreads} eq 'undef';
plan skip_all => 'this product HTTPS pin requires the workflow-built threadless Perl'
  if !$threadless;
plan tests => 13;

ok( $threadless, 'the deciding HTTPS test uses a threadless Perl' );

my $silent_listener = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1, Proto => 'tcp',
) or die "cannot create silent HTTP fixture listener: $!";
my $silent_client = IO::Socket::INET->new(
    PeerAddr => '127.0.0.1', PeerPort => $silent_listener->sockport, Proto => 'tcp', Timeout => 1,
) or die "cannot connect silent HTTP fixture client: $!";
my $silent_server = $silent_listener->accept or die "cannot accept silent HTTP fixture client: $!";
my $silent_started = clock_gettime(CLOCK_MONOTONIC);
my ( $silent_response, $silent_error ) = _read_http_response(
    $silent_client, $silent_started + 0.05 );
my $silent_elapsed = clock_gettime(CLOCK_MONOTONIC) - $silent_started;
like( $silent_error, qr/HTTP response deadline expired/,
    'the plain HTTP probe reports a response-read deadline when its peer stalls' );
ok( $silent_elapsed < 0.5,
    'the plain HTTP probe returns within its response-read deadline bound' );
close $silent_client or die "cannot close silent HTTP fixture client: $!";
close $silent_server or die "cannot close silent HTTP fixture server: $!";
close $silent_listener or die "cannot close silent HTTP fixture listener: $!";

my $repo_root = File::Spec->catdir( $Bin, '..' );
my $dashboard = File::Spec->catfile( $repo_root, 'bin', 'd2' );
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
my ( $port, $websocket_port ) = _reserve_distinct_ports();
die 'cannot reserve distinct loopback ports for the threadless HTTPS fixture'
  if !defined $port || !defined $websocket_port;
my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    cwd             => $home,
    workspace_roots => [],
    project_roots   => [],
);
make_path( $paths->config_root );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user( username => 'issue595-https', password => 'issue595-https-pin-password' );
my $session = Developer::Dashboard::SessionStore->new( paths => $paths )->create(
    username    => 'issue595-https',
    remote_addr => '127.0.0.1',
);
my $cookie = 'dashboard_session=' . $session->{session_id};
Developer::Dashboard::Config->for_paths($paths)->save_global(
    { web => { host => '127.0.0.1', port => $port, websocket_port => $websocket_port } }
);
my $skill_dir = $paths->skill_root('issue595-public');
my $cli_dir = File::Spec->catdir( $skill_dir, 'cli' );
make_path($cli_dir);
my $skill_file = File::Spec->catfile( $skill_dir, 'SKILL.md' );
open my $skill_fh, '>', $skill_file or die "cannot create '$skill_file': $!";
print {$skill_fh} "# issue595-public\n" or die "cannot write '$skill_file': $!";
close $skill_fh or die "cannot close '$skill_file': $!";
my $echo_file = File::Spec->catfile( $cli_dir, 'echo' );
open my $echo_fh, '>', $echo_file or die "cannot create '$echo_file': $!";
print {$echo_fh}
  "#!/usr/bin/env perl\nuse strict;\nuse warnings;\n\$| = 1;\n"
  . "print qq(ready\\n);\nwhile (my \$line = <STDIN>) { print qq(echo: \$line); }\n"
  or die "cannot write '$echo_file': $!";
close $echo_fh or die "cannot close '$echo_file': $!";
chmod 0755, $echo_file or die "cannot chmod '$echo_file': $!";
my $test_owner_pid = $$;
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

my $https_response = $serve_pid ? _wait_for_https( $port, $cookie ) : q{};
like( $https_response, qr/\AHTTP\/1\.[01] 200\b/,
    'the dashboard serves a session-authenticated HTTPS request under threadless Perl' );

my ( $wss_client, $wss_status ) = $serve_pid
  ? _wait_for_wss_handshake( $websocket_port, $port )
  : ( undef, q{} );
like( $wss_status, qr/\AHTTP\/1\.1 101\b/,
    'the public threadless d2 serve path accepts a WebSocket-over-TLS upgrade' );
my $json = JSON::XS->new->allow_nonref;
if ($wss_client) {
    Local::WebSocketProbe::ws_send_text( $wss_client, 'ws:cmd@issue595-public.echo' );
}
my @ready_payloads = _collect_tls_payloads( $wss_client, $json, 'ready', 5 );
ok( scalar @ready_payloads, 'the public TLS companion delivers a collector readiness delta' );
if ($wss_client) {
    Local::WebSocketProbe::ws_send_text(
        $wss_client, 'send ws:cmd@issue595-public.echo threadless-public-roundtrip' );
}
my @echo_payloads = _collect_tls_payloads( $wss_client, $json, 'echo: threadless-public-roundtrip', 5 );
ok( scalar @echo_payloads, 'the public TLS companion returns a collector command round trip' );
my $close_sent = $wss_client ? Local::WebSocketProbe::ws_send_close($wss_client) : 0;
my ( $close_opcode, undef ) = $close_sent
  ? _read_tls_frame( $wss_client, clock_gettime(CLOCK_MONOTONIC) + 3 )
  : ( undef, undef );
ok( defined $close_opcode && $close_opcode == 8,
    'the public TLS companion acknowledges the WebSocket disconnect frame' );
close $wss_client if $wss_client;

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

# _reserve_distinct_ports()
# Reserves two different loopback TCP ports, then releases both for the public
# service fixture. Input is none; output is (HTTPS port, WebSocket port), or
# two undef values when either socket cannot be allocated.
sub _reserve_distinct_ports {
    my $https_socket = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1,
        ReuseAddr => 1, Proto => 'tcp',
    ) or return undef;
    my $https_port = $https_socket->sockport;
    my $websocket_socket = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1,
        ReuseAddr => 1, Proto => 'tcp',
    ) or return;
    my $websocket_port = $websocket_socket->sockport;
    if ( $https_port == $websocket_port ) {
        close $websocket_socket or die "cannot release duplicate fixture socket: $!";
        close $https_socket or die "cannot release HTTPS fixture socket: $!";
        return _reserve_distinct_ports();
    }
    close $websocket_socket or die "cannot release WebSocket fixture socket: $!";
    close $https_socket or die "cannot release HTTPS fixture socket: $!";
    return ( $https_port, $websocket_port );
}

# _tcp_accepts($port)
# Checks whether a loopback TCP listener accepts this fixture port. Input is
# a TCP port; output is true when a connection succeeds.
sub _tcp_accepts {
    my ($port) = @_;
    return 0 if !defined $port;
    my $socket = IO::Socket::IP->new(
        PeerHost => '127.0.0.1', PeerPort => $port,
        Type => SOCK_STREAM, Proto => 'tcp', Timeout => 0.2,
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
        my $socket = IO::Socket::IP->new(
            PeerHost => '127.0.0.1', PeerPort => $port,
            Type => SOCK_STREAM, Proto => 'tcp', Timeout => 0.5,
        );
        if ($socket) {
            print {$socket} "GET / HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nConnection: close\r\n\r\n"
              or die "cannot write plain HTTP fixture request: $!";
            my ( $response, $read_error ) = _read_http_response(
                $socket, clock_gettime(CLOCK_MONOTONIC) + 5 );
            close $socket or die "cannot close plain HTTP fixture socket: $!";
            die "$read_error\n" if defined $read_error;
            return $response if length $response;
        }
        sleep 0.05;
    }
    return q{};
}

# _read_http_response($socket, $deadline)
# Reads a plain HTTP response until close or an absolute monotonic deadline.
# Inputs are a connected socket and deadline; output is response bytes and an
# optional diagnostic when the response stalls or a read fails.
sub _read_http_response {
    my ( $socket, $deadline ) = @_;
    die "HTTP response read requires a connected socket and deadline\n"
      if !$socket || !defined $deadline || $deadline <= 0;
    my $selector = IO::Select->new($socket);
    my $response = q{};
    while (1) {
        my $remaining = $deadline - clock_gettime(CLOCK_MONOTONIC);
        return ( $response, 'HTTP response deadline expired' ) if $remaining <= 0;
        return ( $response, 'HTTP response deadline expired' ) if !$selector->can_read($remaining);
        my $chunk = q{};
        my $read = sysread( $socket, $chunk, 4096 );
        return ( $response, "cannot read HTTP response: $!" ) if !defined $read;
        return ( $response, undef ) if $read == 0;
        $response .= $chunk;
    }
}

# _wait_for_https($port, $cookie)
# Waits for a successful TLS handshake on the public port and requests the root
# dashboard route with a fixture session cookie. Inputs are the TCP port and
# session cookie; output is the HTTP response or an empty string when TLS never
# becomes ready.
sub _wait_for_https {
    my ( $port, $cookie ) = @_;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 25;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        my $socket = IO::Socket::SSL->new(
            PeerHost => '127.0.0.1', PeerPort => $port,
            SSL_verify_mode => 0, Timeout => 1,
        );
        if ($socket) {
            print {$socket}
              "GET / HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nCookie: $cookie\r\nConnection: close\r\n\r\n"
              or die "cannot write HTTPS fixture request: $!";
            my $response = do { local $/; <$socket> } // q{};
            close $socket or die "cannot close HTTPS fixture socket: $!";
            return $response if length $response;
        }
        sleep 0.05;
    }
    return q{};
}

# _wait_for_wss_handshake($port, $public_port)
# Retries a TLS WebSocket upgrade until the companion responds or a deadline
# expires. Inputs are the companion port and public HTTPS port; output is the
# TLS socket and HTTP status line, or undef and an empty status on failure.
sub _wait_for_wss_handshake {
    my ( $port, $public_port ) = @_;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 25;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        my $socket = IO::Socket::SSL->new(
            PeerHost => '127.0.0.1', PeerPort => $port,
            SSL_verify_mode => 0, Timeout => 1,
        );
        if ($socket) {
            my $request = join "\r\n",
              'GET / HTTP/1.1',
              "Host: 127.0.0.1:$port",
              'Upgrade: websocket',
              'Connection: Upgrade',
              'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==',
              'Sec-WebSocket-Version: 13',
              "Origin: https://127.0.0.1:$public_port",
              q{},
              q{};
            print {$socket} $request or die "cannot write WSS upgrade request: $!";
            my $head = _read_tls_until( $socket, "\r\n\r\n", 5 );
            my ($status) = defined $head ? $head =~ /\A([^\r\n]+)/ : ();
            return ( $socket, $status // q{} ) if defined $status;
            close $socket or die "cannot close incomplete WSS handshake: $!";
        }
        sleep 0.05;
    }
    return ( undef, q{} );
}

# _read_tls_until($socket, $marker, $seconds)
# Reads decrypted TLS bytes until a marker or timeout. Inputs are an SSL socket,
# marker string, and positive time limit; output is collected bytes or undef on
# read failure.
sub _read_tls_until {
    my ( $socket, $marker, $seconds ) = @_;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    my $selector = IO::Select->new($socket);
    my $buffer = q{};
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        return $buffer if index( $buffer, $marker ) >= 0;
        my $remaining = $deadline - clock_gettime(CLOCK_MONOTONIC);
        next if !$socket->pending && !$selector->can_read( $remaining > 0.2 ? 0.2 : $remaining );
        my $chunk = q{};
        my $read = $socket->sysread( $chunk, 4096 );
        return undef if !defined $read;
        return $buffer if $read == 0;
        $buffer .= $chunk;
    }
    return $buffer;
}

# _collect_tls_payloads($socket, $json, $wanted, $seconds)
# Reads text frames from a TLS-wrapped WebSocket until the wanted decoded
# payload arrives or time expires. Inputs are an SSL socket, JSON decoder,
# expected payload, and positive limit; output is matching payloads.
sub _collect_tls_payloads {
    my ( $socket, $json_decoder, $wanted, $seconds ) = @_;
    return () if !$socket;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    my @matches;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        my ( $opcode, $payload ) = _read_tls_frame( $socket, $deadline );
        last if !defined $opcode;
        next if $opcode != 1;
        my $envelope = eval { $json_decoder->decode($payload) };
        next if !$envelope || ref $envelope ne 'HASH' || !exists $envelope->{payload};
        push @matches, $envelope->{payload}
          if !ref $envelope->{payload} && $envelope->{payload} eq $wanted;
        return @matches if @matches;
    }
    return @matches;
}

# _read_tls_frame($socket, $deadline)
# Reads one unmasked server WebSocket frame from a TLS socket before an
# absolute monotonic deadline. Inputs are the SSL socket and deadline; output
# is (opcode, payload) or an empty list if the frame is incomplete or invalid.
sub _read_tls_frame {
    my ( $socket, $deadline ) = @_;
    my $header = _read_tls_exact( $socket, 2, $deadline );
    return if !defined $header;
    my ( $first, $second ) = unpack 'CC', $header;
    my $length = $second & 0x7f;
    if ( $length == 126 ) {
        my $extended = _read_tls_exact( $socket, 2, $deadline );
        return if !defined $extended;
        $length = unpack 'n', $extended;
    }
    elsif ( $length == 127 ) {
        my $extended = _read_tls_exact( $socket, 8, $deadline );
        return if !defined $extended;
        my ( $high, $low ) = unpack 'NN', $extended;
        return if $high;
        $length = $low;
    }
    return if $second & 0x80;
    my $payload = _read_tls_exact( $socket, $length, $deadline );
    return if !defined $payload;
    return ( $first & 0x0f, $payload );
}

# _read_tls_exact($socket, $count, $deadline)
# Reads exactly count decrypted bytes before an absolute monotonic deadline.
# Inputs are an SSL socket, byte count, and deadline; output is bytes or undef.
sub _read_tls_exact {
    my ( $socket, $count, $deadline ) = @_;
    return q{} if !$count;
    my $selector = IO::Select->new($socket);
    my $buffer = q{};
    while ( length($buffer) < $count ) {
        my $remaining = $deadline - clock_gettime(CLOCK_MONOTONIC);
        return undef if $remaining <= 0;
        return undef if !$socket->pending && !$selector->can_read($remaining);
        my $chunk = q{};
        my $read = $socket->sysread( $chunk, $count - length($buffer) );
        return undef if !defined $read || $read == 0;
        $buffer .= $chunk;
    }
    return $buffer;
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

t/1253-issue595-threadless-https-serve.t - prove public threadless HTTP, HTTPS, and WebSocket serving

=head1 PURPOSE

Starts the public C<d2 serve --ssl> command under a threadless Perl. It proves that plain HTTP redirects to the configured HTTPS port, performs a session-authenticated TLS dashboard request, upgrades a TLS WebSocket connection through the public service's companion, subscribes a local echo collector, receives its ready delta, sends a command and receives the echo delta, then sends a disconnect frame. It finally confirms that the exact service child stops and releases the HTTPS listener.

=head1 WHY IT EXISTS

Issue 595 requires the public service composition to work without Perl interpreter threads. A direct WebSocket object test does not prove that C<d2 serve> starts its companion, routes TLS WebSocket traffic to it, or carries collector and command deltas over that public path. This pin joins those runtime checks under the workflow's threadless interpreter.

=head1 WHEN TO USE

Run this pin on the native macOS threadless Perl lane when changing service startup, SSL backend lifecycle, or process-backed WebSocket composition.

=head1 HOW TO USE

  d2 exec prove -blv t/1253-issue595-threadless-https-serve.t

The test uses a temporary home, distinct operating-system-selected loopback ports, a local echo collector, the product CLI, a TLS HTTP client, and a TLS WebSocket client. It does not contact external services.

The plain HTTP probe applies a separate monotonic response-read deadline after
connect. It uses IO::Socket::IP for timed TCP connections so a socket is only
used after the connection result has been checked. A silent accepted connection
reports a deadline diagnostic rather than blocking the integration pin
indefinitely. The listener-closure check uses the same bounded connection API.

After the HTTPS request, the test forks a short-lived child and verifies that its inherited END hook cannot stop the service owned by the test parent.

=head1 WHAT USES IT

The Issue 595 native pin workflow uses this test on the threadless macOS lane as the public HTTP, HTTPS, and realtime part of the product-wide threadless proof.

=head1 EXAMPLES

Run only the threadless public serve proof:

  d2 exec prove -blv t/1253-issue595-threadless-https-serve.t

=head1 LIMITS

This file proves public HTTP-to-HTTPS redirect, HTTPS response, TLS WebSocket upgrade, collector readiness delta, command echo delta, client disconnect, and exact service-child shutdown. The other ticket pins cover process identity, native Windows ACLs, held foreign ports, session revocation, and wider lifecycle cases.

=cut
