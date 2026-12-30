#!/usr/bin/env perl

use strict;
use warnings;

use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Socket::INET;
use IO::Socket::IP;
use JSON::XS;
use Socket qw(SOCK_STREAM);
use Test::More;
use Time::HiRes qw(CLOCK_MONOTONIC clock_gettime);

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Local::WebSocketProbe;

require Developer::Dashboard::WebSocket;

my $threadless = !defined $Config::Config{useithreads}
  || $Config::Config{useithreads} eq 'undef';
plan skip_all => 'this pin requires the workflow-built threadless Perl'
  if !$threadless;
plan tests => 9;
ok( $threadless, 'the deciding realtime roundtrip runs on a threadless Perl' )
  or diag 'Perl Config useithreads=' . ( $Config::Config{useithreads} // 'undefined' );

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

my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $skill_dir = $paths->skill_root('issue595');
my $cli_dir = File::Spec->catdir( $skill_dir, 'cli' );
make_path($cli_dir);
my $skill_path = File::Spec->catfile( $skill_dir, 'SKILL.md' );
open my $skill_fh, '>', $skill_path or die "cannot write '$skill_path': $!";
print {$skill_fh} "# issue595\n" or die "cannot write '$skill_path': $!";
close $skill_fh or die "cannot close '$skill_path': $!";
my $command_path = File::Spec->catfile( $cli_dir, 'echo' );
open my $command_fh, '>', $command_path or die "cannot write '$command_path': $!";
print {$command_fh}
  "#!/usr/bin/env perl\nuse strict;\nuse warnings;\n\$| = 1;\n"
  . "print qq(ready\\n);\nprint qq(parent-env: \$ENV{DD_595_COMMAND_ENV}\\n);\n"
  . "while (my \$line = <STDIN>) { print qq(echo: \$line); }\n"
  or die "cannot write '$command_path': $!";
close $command_fh or die "cannot close '$command_path': $!";
chmod 0755, $command_path or die "cannot chmod '$command_path': $!";

my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user( username => 'issue595-user', password => 'issue595-pin-password' );
my $session = Developer::Dashboard::SessionStore->new( paths => $paths )->create(
    username    => 'issue595-user',
    remote_addr => '127.0.0.1',
);
my $cookie = 'dashboard_session=' . $session->{session_id};
local $ENV{DD_595_COMMAND_ENV} = 'from-web-parent';

my $server = Developer::Dashboard::WebSocket->new( paths => $paths, setup_seconds => 30 );
my $start_attempted = 1;
my $started = eval { $server->start; 1 };
my $start_error = $@;
END { local $?; eval { $server->stop } if $start_attempted }
ok( $started, 'the WebSocket runtime starts for the realtime roundtrip' )
  or diag $start_error;

my $port = $started ? $server->port : undef;
my $json = JSON::XS->new->allow_nonref;
my ( $client, $status ) = defined $port
  ? Local::WebSocketProbe::ws_handshake($port)
  : ( undef, undef );
ok( $client && ( $status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'a loopback client upgrades under the existing loopback peer exemption' );
if ($client) {
    Local::WebSocketProbe::ws_send_text( $client, 'ws:cmd@issue595.echo' );
}
my @payloads = _collect_payloads( $client, $json, 4 );
my $ready_received = scalar grep { defined $_ && $_ eq 'ready' } @payloads;
ok( $ready_received,
    'the loopback subscription starts its command producer and delivers its ready delta' );
ok( ( grep { $_ eq 'parent-env: from-web-parent' } @payloads ),
    'a command receives the web parent environment separately from companion bootstrap variables' );

my ( $authenticated_probe, $authenticated_status ) = defined $port
  ? Local::WebSocketProbe::ws_handshake( $port, cookie => $cookie )
  : ( undef, undef );
ok( $authenticated_probe && ( $authenticated_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'a session-authenticated client also upgrades to a live WebSocket' );
Local::WebSocketProbe::ws_send_close($authenticated_probe) if $authenticated_probe;
close $authenticated_probe if $authenticated_probe;

my $identity = 'ws:cmd@issue595.echo';
if ($client) {
    Local::WebSocketProbe::ws_send_text( $client, "send $identity threadless-roundtrip" );
}
@payloads = _collect_payloads( $client, $json, 4 );
my $echo_received = scalar grep { defined $_ && $_ eq 'echo: threadless-roundtrip' } @payloads;
ok( $echo_received,
    'a command sent over the WebSocket returns its echoed delta on the same stream' );

Local::WebSocketProbe::ws_send_close($client) if $client;
close $client if $client;
my $stop_result = $started ? eval { $server->stop } : 0;
my $stop_error = $@;
ok( $stop_result, 'the same runtime confirms stop after the command roundtrip' )
  or diag $stop_error;
$started = 0 if $stop_result;
$start_attempted = 0 if $stop_result;
my $after_stop = defined $port ? IO::Socket::IP->new(
    PeerHost => '127.0.0.1',
    PeerPort => $port,
    Type     => SOCK_STREAM,
    Proto    => 'tcp',
    Timeout  => 1,
) : undef;
ok( !$after_stop, 'the roundtrip listener closes after confirmed stop' );
close $after_stop if $after_stop;

# _collect_payloads($socket, $json, $seconds)
# Reads text envelopes from one connected WebSocket. Inputs are a socket,
# a JSON::XS decoder, and a positive duration; output is decoded payloads.
sub _collect_payloads {
    my ( $socket, $json_decoder, $seconds ) = @_;
    return () if !$socket;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    my @payloads;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        my ( $opcode, $frame ) = Local::WebSocketProbe::ws_recv_frame( $socket, 1 );
        next if !defined $opcode || $opcode != 1;
        my $envelope = eval { $json_decoder->decode($frame) };
        next if !$envelope || ref $envelope ne 'HASH' || !exists $envelope->{payload};
        push @payloads, $envelope->{payload} if !ref $envelope->{payload};
    }
    return @payloads;
}

__END__

=head1 NAME

t/1247-issue595-threadless-realtime-roundtrip.t - prove authenticated realtime roundtrip on threadless Perl

=head1 PURPOSE

This Issue 595 integration pin requires a threadless Perl, starts the dashboard WebSocket runtime, proves a session-authenticated handshake, then exercises the documented loopback peer exemption with a real subscription, command input, and echoed output delta over one WebSocket. It then confirms stop and checks the listener port is closed.

=head1 WHY IT EXISTS

Issue 595 acceptance criterion 1 requires WebSocket connect, subscribe, delta delivery, command roundtrip, and disconnect on the threadless Mac lane. The existing loopback peer exemption is part of the 545 contract and must survive composition. A handshake-only test cannot prove realtime works, and a threaded local run cannot stand in for the deciding interpreter configuration.

=head1 WHEN TO USE

Run this file on the threadless Mac proof leg while changing the WebSocket launcher, companion control path, or realtime producer flow.

=head1 HOW TO USE

  d2 exec prove -blv t/1247-issue595-threadless-realtime-roundtrip.t

The test creates a temporary home, a session-gated echo command, and a local WebSocket client. It does not need external services.

=head1 WHAT USES IT

The #595 pin-first workflow and its threadless Mac proof leg use this test as the end-to-end realtime acceptance pin.

=head1 EXAMPLES

Run the ticket-specific roundtrip pin by itself:

  d2 exec prove -blv t/1247-issue595-threadless-realtime-roundtrip.t

=head1 LIMITS

This file proves the loopback-exempt command subscription and echo roundtrip, and separately checks that a valid session allows a handshake, on the Perl running it. It does not prove non-loopback authentication, the whole product-wide plain C<go> census, companion identity, control-frame limits, queue backpressure, malformed frames, or every 545/547/548/549/573 composition contract. Those remain separate pins. On threaded Perl, the threadless precondition fails even if the socket roundtrip works.

=cut
