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
use Developer::Dashboard::WebSocket::Companion;
use Developer::Dashboard::GoRoutine qw(process_exited);
use Local::WebSocketProbe;

require Developer::Dashboard::WebSocket;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
my $companion = Developer::Dashboard::WebSocket::Companion->new;
my $companion_pid = $companion->start( { mode => 'control-probe', ready_dir => $home } );
ok( defined $companion_pid && $companion_pid > 0 && $companion_pid != $$,
    'the companion launcher creates a distinct operating-system process' );
ok( defined $companion_pid && !process_exited($companion_pid),
    'the companion remains alive while its parent control pipe is open' );
my $companion_stopped = eval { $companion->stop };
my $companion_stop_error = $@;
ok( $companion_stopped, 'closing the parent control pipe stops the companion cleanly' )
  or diag $companion_stop_error;
ok( defined $companion_pid && process_exited($companion_pid),
    'the companion process exits after parent-owned control-channel closure' );

my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    cwd             => $home,
    workspace_roots => [],
    project_roots   => [],
);
my $config = Developer::Dashboard::Config->for_paths($paths);
make_path( $paths->config_root );
$config->save_global( { web => { host => '127.0.0.1', websocket_port => 0 } } );

my $default_server = Developer::Dashboard::WebSocket->new( paths => $paths );
is( $default_server->{setup_seconds}, 30,
    'the production setup deadline leaves enough time for a cold companion startup' );
my $override_server = Developer::Dashboard::WebSocket->new( paths => $paths, setup_seconds => 17 );
is( $override_server->{setup_seconds}, 17,
    'a caller-provided setup deadline remains honoured' );

my $plain_go_calls = 0;
my $server = Developer::Dashboard::WebSocket->new(
    paths         => $paths,
    setup_seconds => 30,
);
my $started = 0;
END { eval { $server->stop } if $started }
my $start_error;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::WebSocket::go = sub {
        ++$plain_go_calls;
        die "issue 595 pin: plain go callback reached\n";
    };
    $started = eval { $server->start; 1 };
    $start_error = $@;
}

ok( $started, 'WebSocket startup succeeds without entering a plain GoRoutine callback' )
  or diag $start_error;
is( $plain_go_calls, 0, 'the WebSocket service does not invoke plain go()' );

my $port = $server->port;
my $service_pid = $started ? $server->{companion}->pid : undef;
ok( defined $port && $port =~ /\A\d+\z/ && $port > 0,
    'successful startup reports the listener port assigned by the operating system' );
my $active_owners = defined $port && $port > 0
  ? Local::WebSocketProbe::listener_owners($port)
  : [];
is_deeply( $active_owners, [ $service_pid ],
    'the reported listener belongs to the production companion process' );

my ( $probe, $status ) = defined $port && $port > 0
  ? Local::WebSocketProbe::ws_handshake($port)
  : ( undef, undef );
ok( $probe && ( $status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the reported listener is ready for a real WebSocket upgrade' );
close $probe if $probe;

my $stop_result = eval { $server->stop };
my $stop_error = $@;
ok( $started && $stop_result, 'stop returns its documented true success value after a started service' )
  or diag $stop_error;
$started = 0 if $started && $stop_result;
ok( $stop_result && defined $service_pid && process_exited($service_pid),
    'the production companion exits after its parent closes the control pipe' );

my $owners_after_stop = defined $port && $port > 0
  ? Local::WebSocketProbe::listener_owners($port)
  : [];
my %active_owner = map { $_ => 1 } @{$active_owners};
my @stale_owners = grep { $active_owner{$_} } @{$owners_after_stop};
ok( !@stale_owners, 'the stopped service releases its original listener owner' )
  or diag "original owners: @{$active_owners}; owners after stop: @{$owners_after_stop}";

__END__

=pod

=head1 NAME

1242-issue595-websocket-launcher.t - Pin that WebSocket startup avoids the plain GoRoutine callback

=head1 PURPOSE

This focused Issue 595 test guards the first product seam in moving the WebSocket loop to a companion process. It intercepts the module's imported C<go> function while starting the service, then requires a positive operating-system-assigned port, proves the port belongs to the companion process, and requires a real C<101 Switching Protocols> response. It stops a successfully started service and verifies that the exact original listener owner is gone, so a concurrent test that reuses the ephemeral port cannot masquerade as a leaked listener.

The opening assertions separately exercise the companion controller's process
identity and parent-pipe EOF lifecycle. They prove the launch primitive, not
that the production WebSocket listener has moved into that child.

=head1 WHEN TO RUN

Run this file while changing the WebSocket service launcher or its companion startup path. It is a ticket-specific pin and does not replace the socket, lifecycle, identity, auth, or cross-platform Issue 595 pins.

=head1 RUNNING

From the repository root:

  d2 exec prove -blv t/1242-issue595-websocket-launcher.t

The test initialises a temporary dashboard home, selects a free loopback port, starts the WebSocket service, and stops it when startup succeeds. The temporary home is removed by its fixture.

=head1 EXAMPLES

Run only this pin while iterating on startup:

  d2 exec prove -blv t/1242-issue595-websocket-launcher.t

Run it alongside one directly related WebSocket ticket pin when reviewing a composed change:

  d2 exec prove -blv t/1242-issue595-websocket-launcher.t t/1043-websocket-handshake-frames.t

=head1 LIMITS

This pin checks that production startup avoids the plain GoRoutine callback,
that the child-owned listener becomes reachable, and that stop closes it. The
opening smoke assertions separately exercise process identity and parent-pipe
EOF. This file does not exercise threadless Perl. Separate Issue 595 pins prove
threadless realtime, process identity, control-channel security, full
lifecycle and platform behaviour.

=cut
