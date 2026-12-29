#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More tests => 14;

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Config;
use Developer::Dashboard::PathRegistry;
use Local::WebSocketProbe;

require Developer::Dashboard::WebSocket;

for my $failure_mode (qw(throws returns_false)) {
    my $cleanup_failure = eval {
        _stop_server_for_end(
            bless( { failure_mode => $failure_mode }, 'Local::CleanupProbeServer' ),
            'Issue 595 fallback cleanup',
        );
        1;
    };
    like( $@, qr/Issue 595 fallback cleanup: (?:injected stop failure|stop returned false)/,
        "fallback cleanup surfaces a stop that $failure_mode" );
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

my $server = Developer::Dashboard::WebSocket->new( paths => $paths, setup_seconds => 30 );
my $start_attempted = 1;
my $first_started = eval { $server->start; 1 };
my $first_error = $@;
END { _stop_server_for_end( $server, 'Issue 595 WebSocket fallback cleanup' ) if $start_attempted }
ok( $first_started, 'the first WebSocket generation starts' ) or diag $first_error;
my $first_port = $first_started ? $server->port : undef;
my $first_owner = $first_started ? $server->{companion}->pid : undef;
my $first_owners = defined $first_port
  ? Local::WebSocketProbe::listener_owners($first_port)
  : [];
ok( @{$first_owners}, 'the first generation has a recorded listener owner before stop' )
  or diag "generation=first port=$first_port expected_companion_pid="
    . ( $first_owner // 'undef' ) . "; listener owners=[@{$first_owners}]";
is_deeply( $first_owners, [ $first_owner ],
    'the first listener belongs to its companion process' );
my ( $first_client, $first_status ) = defined $first_port
  ? Local::WebSocketProbe::ws_handshake($first_port)
  : ( undef, undef );
ok( $first_client && ( $first_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the first generation answers a real WebSocket handshake' );
close $first_client if $first_client;

my $first_stop = $first_started ? eval { $server->stop } : 0;
my $first_stop_error = $@;
ok( $first_stop, 'the first generation reports confirmed stop' )
  or diag $first_stop_error;
my $first_owners_after = defined $first_port
  ? Local::WebSocketProbe::listener_owners($first_port)
  : [];
my %first_owner = map { $_ => 1 } @{$first_owners};
my @first_stale_owners = grep { $first_owner{$_} } @{$first_owners_after};
ok( @{$first_owners} && !@first_stale_owners,
    'the first generation releases an observed original listener owner before restart' )
  or diag "original owners: @{$first_owners}; owners after stop: @{$first_owners_after}";

my $second_started = 0;
my $second_error = 'not attempted because first stop or listener release was not confirmed';
if ( $first_stop && !@first_stale_owners ) {
    $second_started = eval { $server->start; 1 };
    $second_error = $@;
}
ok( $second_started, 'the same server object starts a fresh second generation' )
  or diag $second_error;
my $second_port = $second_started ? $server->port : undef;
my $second_owner = $second_started ? $server->{companion}->pid : undef;
my $second_owners = defined $second_port
  ? Local::WebSocketProbe::listener_owners($second_port)
  : [];
ok( @{$second_owners}, 'the second generation has a recorded listener owner before stop' )
  or diag "generation=second port=$second_port expected_companion_pid="
    . ( $second_owner // 'undef' ) . "; listener owners=[@{$second_owners}]";
is_deeply( $second_owners, [ $second_owner ],
    'the restarted listener belongs to its new companion process' );
my ( $second_client, $second_status ) = defined $second_port
  ? Local::WebSocketProbe::ws_handshake($second_port)
  : ( undef, undef );
ok( $second_client && ( $second_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the restarted generation answers a real WebSocket handshake' );
close $second_client if $second_client;

my $second_stop = $second_started ? eval { $server->stop } : 0;
my $second_stop_error = $@;
ok( $second_stop, 'the second generation reports confirmed stop' )
  or diag $second_stop_error;
$start_attempted = 0 if $second_stop;
my $second_owners_after = defined $second_port
  ? Local::WebSocketProbe::listener_owners($second_port)
  : [];
my %second_owner = map { $_ => 1 } @{$second_owners};
my @second_stale_owners = grep { $second_owner{$_} } @{$second_owners_after};
ok( @{$second_owners} && !@second_stale_owners,
    'the second generation releases an observed original listener owner after stop' )
  or diag "original owners: @{$second_owners}; owners after stop: @{$second_owners_after}";

# _stop_server_for_end($server, $context)
# Stops the supplied WebSocket server during ordinary or fallback cleanup.
# Inputs are a server object with stop() and a diagnostic context string.
# Output is true on confirmed stop; throws a contextual error on failure.
sub _stop_server_for_end {
    my ( $server, $context ) = @_;
    my $stopped = eval { $server->stop };
    my $error   = $@;
    return 1 if $stopped;
    $error ||= 'stop returned false';
    die "$context: $error";
}

package Local::CleanupProbeServer;

sub stop {
    my ($self) = @_;
    die "injected stop failure\n" if $self->{failure_mode} eq 'throws';
    return 0 if $self->{failure_mode} eq 'returns_false';
    return 1;
}

__END__

=head1 NAME

t/1249-issue595-websocket-restart.t - prove two confirmed WebSocket generations

=head1 PURPOSE

This Issue 595 state-level lifecycle pin starts the same WebSocket server object twice, with a confirmed stop and listener release between generations. Before each stop, it requires a non-empty listener-owner set containing exactly that generation's companion PID. Both generations must answer a real WebSocket handshake and both stops must release the original companion listener owner. The second start is not attempted unless both first-stop and listener-release evidence pass. Listener ownership is checked directly so another parallel pin reusing the released ephemeral port cannot be mistaken for a stale generation. Focused cleanup probes require fallback stop exceptions and false results to remain visible as failures.

=head1 WHY IT EXISTS

Issue 595 requires companion restart without silently reusing a stale process or port record. A single start/stop cycle cannot prove a fresh generation can start after the previous one is confirmed gone.

=head1 WHEN TO USE

Run this pin while changing companion generation management, start/stop state, readiness, or listener cleanup.

=head1 HOW TO USE

  d2 exec prove -blv t/1249-issue595-websocket-restart.t

The test uses one temporary home and an ephemeral loopback WebSocket port. It does not contact external services.

=head1 WHAT USES IT

The Issue 595 lifecycle pin suite uses this test to prove a clean second generation on the same server object.

=head1 EXAMPLES

Run only the restart lifecycle pin:

  d2 exec prove -blv t/1249-issue595-websocket-restart.t

=head1 LIMITS

This test proves state-level restart behavior on the Perl and operating system running it. A separate Linux process-identity restart pin must prove that the second listener belongs to a distinct process generation. This test also does not prove parent crash, companion crash, interrupt escalation, neighbour safety, PID reuse, threadless execution, or platform coverage.

=cut
