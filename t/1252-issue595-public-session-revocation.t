#!/usr/bin/env perl

use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Socket::INET;
use JSON::XS;
use Test::More;
use Time::HiRes qw(CLOCK_MONOTONIC clock_gettime sleep);

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine qw(spawn process_exited wait_process terminate_process);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Local::WebSocketProbe;

my $bind_ip = _routed_non_loopback_ipv4();
plan skip_all => 'no routed non-loopback IPv4 address is available for the public session-gate pin'
  if !defined $bind_ip;

plan tests => 14;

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
my ( $web_port, $ws_port ) = _reserve_distinct_ports($bind_ip);
$config->save_global(
    { web => { host => $bind_ip, port => $web_port, websocket_port => $ws_port } }
);

my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $skill_root = $paths->skill_root('issue595');
my $cli_dir = File::Spec->catdir( $skill_root, 'cli' );
make_path($cli_dir);
my $skill_path = File::Spec->catfile( $skill_root, 'SKILL.md' );
open my $skill_fh, '>', $skill_path or die "cannot create '$skill_path': $!";
print {$skill_fh} "# Issue 595 revocation pin\n" or die "cannot write '$skill_path': $!";
close $skill_fh or die "cannot close '$skill_path': $!";
my $command_path = File::Spec->catfile( $cli_dir, 'echo' );
open my $command_fh, '>', $command_path or die "cannot create '$command_path': $!";
print {$command_fh}
  "#!/usr/bin/env perl\nuse strict;\nuse warnings;\n\$|=1;\n"
  . "print qq(ready\\n);\nwhile (my \$line = <STDIN>) { print qq(echo: \$line); }\n"
  or die "cannot write '$command_path': $!";
close $command_fh or die "cannot close '$command_path': $!";
chmod 0755, $command_path or die "cannot chmod '$command_path': $!";

my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user( username => 'issue595-revoke', password => 'issue595-revoke-pin-password' );
my $session = Developer::Dashboard::SessionStore->new(paths => $paths)->create(
    username    => 'issue595-revoke',
    remote_addr => $bind_ip,
);
my $cookie = 'dashboard_session=' . $session->{session_id};

my $log_file = File::Spec->catfile( $home, 'issue595-revoke-serve.log' );
my $serve_pid = spawn(
    [ $^X, "-I$repo_root/lib", "-I$repo_root/blib/lib", "-I$repo_root/blib/arch",
      $dashboard, 'serve', '--foreground', '--host', $bind_ip, '--port', $web_port ],
    { cwd => $home, env => { HOME => $home }, stdout => $log_file, stderr => $log_file,
      process_group => 1 },
);
ok( $serve_pid, 'the public d2 serve process starts on the selected non-loopback address' );

my ( $bound_host_client, $bound_host_status ) = _wait_for_handshake(
    $ws_port, $bind_ip, undef, "$bind_ip:$ws_port", 60
);
ok( $bound_host_client && ( $bound_host_status // q{} ) =~ /\AHTTP\/1\.1 403\b/,
    'the actual bound non-loopback Host is explicitly refused by the current host-alias policy' );
if ( !$bound_host_client || ( $bound_host_status // q{} ) !~ /\AHTTP\/1\.1 403\b/ ) {
    my $loopback_probe = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $ws_port, Proto => 'tcp', Timeout => 0.2,
    );
    my $loopback_accepts = $loopback_probe ? 1 : 0;
    close $loopback_probe if $loopback_probe;
    diag "bound-host diagnostics: address=$bind_ip web_port=$web_port ws_port=$ws_port "
      . 'bound_response=' . ( $bound_host_status // 'no response' )
      . " loopback_tcp_accepts=$loopback_accepts child=" . _process_snapshot($serve_pid)
      . ' web_owners=[' . join( q{,}, @{ Local::WebSocketProbe::listener_owners($web_port) } ) . ']'
      . ' websocket_owners=[' . join( q{,}, @{ Local::WebSocketProbe::listener_owners($ws_port) } ) . ']'
      . "\nserve log: " . ( _read_file($log_file) || '(empty)' );
}
close $bound_host_client if $bound_host_client;

my ( $invalid_client, $invalid_status ) = _wait_for_handshake(
    $ws_port, $bind_ip, 'dashboard_session=issue595-invalid-session'
);
ok( $invalid_client && ( $invalid_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the public WebSocket accepts a connection before subscription authentication' )
  or diag "handshake status: " . ( $invalid_status // 'no response' )
    . "\nserve log: " . _read_file($log_file);
if ($invalid_client) {
    Local::WebSocketProbe::ws_send_text( $invalid_client, 'ws:cmd@issue595.echo' );
}
my $invalid_refusal = $invalid_client
  ? _wait_for_payload( $invalid_client, qr/Subscription refused: the helper login is required/, 3 )
  : undef;
ok( defined $invalid_refusal,
    'an invalid session cookie cannot start a command subscription from a non-loopback peer' );
unlike( _read_file($log_file), qr/WebSocket worker configuration is missing its Config object/,
    'the companion child hydrates WebSocket configuration before authenticating subscriptions' );
Local::WebSocketProbe::ws_send_close($invalid_client) if $invalid_client;
close $invalid_client if $invalid_client;

my ( $valid_client, $valid_status ) = _wait_for_handshake( $ws_port, $bind_ip, $cookie );
ok( $valid_client && ( $valid_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the public WebSocket accepts the independently valid session cookie' )
  or diag "handshake status: " . ( $valid_status // 'no response' )
    . "\nserve log: " . _read_file($log_file);
my $sent_valid_subscription = $valid_client
  ? Local::WebSocketProbe::ws_send_text( $valid_client, 'ws:cmd@issue595.echo' )
  : 0;
ok( $sent_valid_subscription, 'the valid client writes its command subscription frame' );
my @subscription_payloads;
my @subscription_frames;
my $ready = $valid_client
  ? _wait_for_payload( $valid_client, qr/\Aready\z/, 10, \@subscription_payloads, \@subscription_frames )
  : undef;
my $valid_subscription = defined $ready ? 1 : 0;
ok( $valid_subscription, 'the valid session starts a live command subscription before revocation' );
diag 'subscription payloads: ' . join ' | ', @subscription_payloads
  if !$valid_subscription && @subscription_payloads;
diag 'subscription frames: ' . join ' | ', @subscription_frames
  if !$valid_subscription && @subscription_frames;
diag 'serve log: ' . _read_file($log_file) if !$valid_subscription;

my $revoke_command = join ' ', map { _shell_quote($_) }
  ( $^X, $dashboard, 'auth', 'revoke-sessions', 'issue595-revoke' );
my ( $revoke_stdout, $revoke_stderr, $revoke_exit ) = capture {
    if ( $^O eq 'MSWin32' ) {
        system { $^X } $^X, $dashboard, 'auth', 'revoke-sessions', 'issue595-revoke';
    }
    else {
        system($revoke_command);
    }
};
my $revoked = defined $revoke_exit && $revoke_exit == 0;
ok( $revoked, 'the public d2 auth revoke-sessions command returns success for the live user' )
  or diag "revoke exit: " . ( defined $revoke_exit ? $revoke_exit : 'undefined' )
    . "\nstdout: $revoke_stdout\nstderr: $revoke_stderr";
SKIP: {
    skip 'valid live subscription and successful public revoke command are prerequisites', 3
      if !$valid_subscription || !$revoked;
    my ( $refusal_opcode, $refusal_payload ) = Local::WebSocketProbe::ws_recv_frame( $valid_client, 5 );
    my $refusal = defined $refusal_payload
      ? eval { JSON::XS->new->allow_nonref->decode($refusal_payload) }
      : undef;
    my $has_revocation_refusal = defined $refusal_opcode && $refusal_opcode == 1
          && ref $refusal eq 'HASH'
          && ( $refusal->{kind} // q{} ) eq 'refusal'
          && ( $refusal->{refusal_kind} // q{} ) eq 'session_revoked';
    ok( $has_revocation_refusal,
        'successful public revocation sends a named refusal to the already-open live WebSocket' )
      or diag "revocation frame opcode: " . ( defined $refusal_opcode ? $refusal_opcode : 'none' )
        . " payload: " . ( defined $refusal_payload ? $refusal_payload : 'none' );
    SKIP: {
        skip 'a named revocation refusal is required before the close-frame checks', 2
          if !$has_revocation_refusal;
        my ( $close_opcode, $close_payload ) = Local::WebSocketProbe::ws_recv_frame( $valid_client, 5 );
        ok( defined $close_opcode && $close_opcode == 8,
            'the session revocation is followed by a WebSocket close frame' )
          or diag "close frame opcode: " . ( defined $close_opcode ? $close_opcode : 'none' )
            . " payload: " . ( defined $close_payload ? unpack( 'H*', $close_payload ) : 'none' );
        ok( Local::WebSocketProbe::ws_socket_closed( $valid_client, 5 ),
            'the WebSocket server closes the transport after the revocation close frame' )
          or diag "revoke stdout: $revoke_stdout\nrevoke stderr: $revoke_stderr";
    }
}
Local::WebSocketProbe::ws_send_close($valid_client) if $valid_client;
close $valid_client if $valid_client;

my $stopped = _stop_exact_child($serve_pid);
ok( $stopped, 'the test stops and reaps its exact public serve child' );
my $listener_gone = _wait_for_listener_gone( $bind_ip, $ws_port, 3 );
ok( $listener_gone, 'the public WebSocket listener is gone after exact serve shutdown' );

END {
    _stop_exact_child($serve_pid) if defined $serve_pid && $serve_pid && !process_exited($serve_pid);
}

# _routed_non_loopback_ipv4()
# Selects the local IPv4 source that the kernel would route to a remote peer.
# Input is none; output is a usable non-loopback address or undef when absent.
sub _routed_non_loopback_ipv4 {
    my $route = IO::Socket::INET->new(
        Proto    => 'udp',
        PeerAddr => '8.8.8.8',
        PeerPort => 53,
        Timeout  => 1,
    );
    return undef if !$route;
    my $address = $route->sockhost;
    close $route or die "cannot close route probe: $!";
    return undef if !defined $address || $address !~ /\A(?:\d{1,3}\.){3}\d{1,3}\z/
      || $address =~ /\A127\./ || $address eq '0.0.0.0';
    return $address;
}

# _reserve_distinct_ports($address)
# Holds two ephemeral ports on one specific address before releasing them.
# Input is a local IPv4 address; output is two distinct positive port numbers.
sub _reserve_distinct_ports {
    my ($address) = @_;
    my $web = IO::Socket::INET->new(
        LocalAddr => $address, LocalPort => 0, Proto => 'tcp', Listen => 1,
    ) or die "cannot reserve web port on $address: $!";
    my $ws = IO::Socket::INET->new(
        LocalAddr => $address, LocalPort => 0, Proto => 'tcp', Listen => 1,
    ) or die "cannot reserve WebSocket port on $address: $!";
    my ( $web_port, $ws_port ) = ( $web->sockport, $ws->sockport );
    close $web or die "cannot close reserved web port: $!";
    close $ws or die "cannot close reserved WebSocket port: $!";
    die 'the operating system returned the same web and WebSocket port' if $web_port == $ws_port;
    return ( $web_port, $ws_port );
}

# _read_file($path)
# Reads a short service log for failure diagnostics. Input is a file path;
# output is file text or an empty string when the log is unreadable.
sub _read_file {
    my ($path) = @_;
    open my $fh, '<', $path or return q{};
    my $text = do { local $/; <$fh> };
    close $fh or die "cannot close '$path': $!";
    return defined $text ? $text : q{};
}

# _process_snapshot($pid)
# Reports the exact fixture-owned service process state at a failed readiness
# probe. Input is the spawned service PID; output is compact command, state and
# parent data or an unavailable marker when procfs has no entry.
sub _process_snapshot {
    my ($pid) = @_;
    return 'pid unavailable' if !defined $pid || !$pid;
    my $status = _read_file("/proc/$pid/status");
    my $command = _read_file("/proc/$pid/cmdline");
    return 'process entry unavailable' if $status eq q{} && $command eq q{};
    $command =~ s/\0/ /g;
    $command =~ s/\s+\z//;
    my ($state) = $status =~ /^State:\s+(.+)$/m;
    my ($parent) = $status =~ /^PPid:\s+(\d+)$/m;
    return 'command=' . ( $command || '(empty)' )
      . '; state=' . ( $state || 'unknown' )
      . '; parent=' . ( $parent || 'unknown' );
}

# _shell_quote($value)
# Quotes one argument for the POSIX command string required by Capture::Tiny.
# Input is one scalar argument; output is a POSIX-shell-safe single-quoted value.
sub _shell_quote {
    my ($value) = @_;
    $value =~ s/'/'\\''/g;
    return "'$value'";
}

# _wait_for_handshake($port, $address, $cookie)
# Retries a real WebSocket handshake against one non-loopback local address.
# Inputs are port, address and optional cookie; output is socket and status.
sub _wait_for_handshake {
    my ( $port, $address, $cookie_value, $host_header, $seconds ) = @_;
    $seconds = 5 if !defined $seconds;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    my ( $socket, $status );
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        ( $socket, $status ) = Local::WebSocketProbe::ws_handshake(
            $port,
            host        => $address,
            host_header => ( $host_header // "127.0.0.1:$port" ),
            ( defined $cookie_value ? ( cookie => $cookie_value ) : () ),
        );
        return ( $socket, $status ) if $socket && defined $status;
        close $socket if $socket;
        sleep 0.05;
    }
    return ( undef, $status );
}

# _wait_for_listener_gone($address, $port, $seconds)
# Probes the public WebSocket port until refusal or a monotonic deadline.
# Inputs are a bound IPv4 address, TCP port and duration; output is a boolean.
sub _wait_for_listener_gone {
    my ( $address, $port, $seconds ) = @_;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        my $probe = IO::Socket::INET->new(
            PeerAddr => $address, PeerPort => $port, Proto => 'tcp', Timeout => 0.2,
        );
        return 0 if $probe;
        sleep 0.05;
    }
    return 1;
}

# _wait_for_payload($socket, $pattern, $seconds, $received, $frames)
# Reads text WebSocket envelopes until one payload matches or the deadline ends.
# Inputs are a socket, payload regex, positive duration and optional scalar array
# reference and optional frame diagnostic array; output is payload or undef,
# with observed text payloads and frame summaries appended.
sub _wait_for_payload {
    my ( $socket, $pattern, $seconds, $received, $frames ) = @_;
    my $decoder = JSON::XS->new->allow_nonref;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        my ( $opcode, $frame ) = Local::WebSocketProbe::ws_recv_frame($socket, 1);
        if ( defined $opcode && ref $frames eq 'ARRAY' ) {
            push @{$frames}, "opcode=$opcode bytes=" . ( defined $frame ? length($frame) : 0 );
        }
        next if !defined $opcode || $opcode != 1;
        my $envelope = eval { $decoder->decode($frame) };
        next if !$envelope || ref $envelope ne 'HASH' || !exists $envelope->{payload};
        my $payload = $envelope->{payload};
        push @{$received}, $payload if ref $received eq 'ARRAY' && defined $payload && !ref $payload;
        return $payload if defined $payload && !ref $payload && $payload =~ $pattern;
    }
    return undef;
}

# _stop_exact_child($pid)
# Sends TERM to the exact still-owned spawn child, escalates to KILL while it is unreaped,
# and waits under monotonic bounds. Input is a spawn PID; output is successful reap status.
sub _stop_exact_child {
    my ($pid) = @_;
    return 0 if !defined $pid || !$pid;
    if ( !process_exited($pid) ) {
        terminate_process( $pid, 'TERM' );
        my $deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
        while ( !process_exited($pid) && clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
            sleep 0.05;
        }
    }
    if ( !process_exited($pid) ) {
        terminate_process( $pid, 'KILL' );
        my $deadline = clock_gettime(CLOCK_MONOTONIC) + 3;
        while ( !process_exited($pid) && clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
            sleep 0.05;
        }
    }
    return 0 if !process_exited($pid);
    wait_process($pid);
    return 1;
}

__END__

=head1 NAME

t/1252-issue595-public-session-revocation.t - pin public non-loopback session gating and revocation

=head1 PURPOSE

Starts public C<d2 serve> on a routed non-loopback IPv4 address, proves that an invalid cookie is refused when starting a command subscription, proves a valid cookie can start that subscription, then invokes the public session-revocation command and requires a named revocation refusal, a WebSocket close frame and transport closure on the already-open socket. It separately records the current host-alias policy: the actual bound non-loopback Host is refused, while a trusted loopback Host alias can reach the service over a non-loopback peer connection.

=head1 WHY IT EXISTS

Issue 595 must preserve the 545 peer session gate and 573 session revocation through the companion move. A loopback client cannot prove the session gate because the documented loopback exemption intentionally allows it. This pin uses a real non-loopback peer and the public CLI command.

=head1 WHEN TO USE

Run this pin when changing the public WebSocket session gate, session revocation, service composition, or companion connection lifecycle.

=head1 HOW TO USE

  d2 exec prove -blv t/1252-issue595-public-session-revocation.t

The test selects the routed local IPv4 address without sending traffic to the route probe, creates a private temporary dashboard home, starts C<d2 serve>, and bounds handshake, payload and shutdown waits with monotonic deadlines. The connection target is the bound non-loopback address. For the session-gate steps it sends the service's currently trusted loopback Host alias because the current host policy rejects a non-loopback Host; a separate assertion pins that rejection. After revocation, the client reads the named C<session_revoked> refusal, reads the server close frame, and confirms the transport has closed. It skips the whole pin only when no routed non-loopback IPv4 source is available.

=head1 WHAT USES IT

The Issue 595 pin-first workflow uses this file for public session-gate and live-revocation evidence.

=head1 EXAMPLES

Run only the public session-gate and revocation pin:

  d2 exec prove -blv t/1252-issue595-public-session-revocation.t

The expected baseline red is the already-open socket surviving before Issue 573's public revoke command and live-socket contract are composed onto C<revolution>. Issue 573 is currently open in draft and is not in this base; this red records the composition gap, not a failure claim against its branch. The follow-on socket-close assertion is skipped only when the valid-cookie subscription or public command itself fails. Command output is diagnostic; a quiet successful command still has to close the socket. The final listener-refusal assertion judges the public port after service shutdown. This pin maps to Issue 595 AC4 and AC9.

=head1 LIMITS

This pin requires a routed non-loopback IPv4 address and does not prove threadless execution, TLS, the private control-channel protocol, or Windows/macOS process identity. The valid-cookie subscription and public revocation effects remain separate assertions. A skip is not evidence for the unsupported network/platform case.

=cut
