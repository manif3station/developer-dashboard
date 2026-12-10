use strict;
use warnings;

# A socket send on a connection the peer has already closed must
# not kill this test process before the assertion that names the
# failure runs.
$SIG{PIPE} = 'IGNORE';

use Test::More;
use File::Spec;
use FindBin qw($Bin);
use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Time::HiRes qw(sleep time);

use Local::WebSocketProbe ();

require Developer::Dashboard::Collector;
require Developer::Dashboard::CollectorRunner;
require Developer::Dashboard::FileRegistry;
require Developer::Dashboard::IndicatorStore;
require Developer::Dashboard::RuntimeManager;

# ----------------------------------------------------------------
# Item 103, the AC4 guard: the dashboard started in background
# mode through its own shape - RuntimeManager::start_web in
# background mode, which spawns the staged web-foreground helper
# as a detached child - serves its websocket companion: a client
# handshake completes with 101 and the first status frame
# arrives. This passes on a clean home today and stands as the
# guard over the background startup order: the listener bind and
# the go() of the serving routine happen inside the child before
# its HTTP service runs, and the companion must be answering by
# the time the start reports success.
#
# The parent process's app_builder is never invoked on the
# background path - the child builds its own web stack inside
# the staged helper - so the builder here only has to exist.
# ----------------------------------------------------------------

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

subtest 'background-mode start: handshake and first status frame' => sub {
    my $home = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home;
    local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    my $http_port = Local::WebSocketProbe::free_port();
    my $ws_port   = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '127.0.0.1', websocket_port => $ws_port } );

    my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $runner = Developer::Dashboard::CollectorRunner->new(
        collectors => Developer::Dashboard::Collector->new( paths => $paths ),
        files      => $files,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
        paths      => $paths,
    );
    my $runtime = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "the background path never builds in the parent\n" },
        config      => $config,
        files       => $files,
        paths       => $paths,
        runner      => $runner,
    );

    my $pid = eval { $runtime->start_web( host => '127.0.0.1', port => $http_port, workers => 1 ) };
    my $start_error = $@;
    ok( $pid, 'the background start reports a running service' )
      or diag "start_web failed: $start_error";

    my $frame;
    if ($pid) {
        # The companion starts inside the child before its HTTP
        # service runs, and start_web returns once the HTTP port
        # accepts, so the websocket handshake should complete at
        # once; the deadline only absorbs process startup jitter.
        my $sock;
        my $deadline = time() + 30;
        while ( time() < $deadline ) {
            my ( $try, $status ) = Local::WebSocketProbe::ws_handshake($ws_port);
            if ( $try && defined $status && $status =~ /101/ ) { $sock = $try; last; }
            close $try if $try;
            sleep 0.25;
        }
        ok( $sock, 'a client handshake completes with 101 against the background service' );
        if ($sock) {
            # The status command from a loopback peer needs no
            # session (item 92); its first snapshot is the first
            # status frame.
            Local::WebSocketProbe::ws_send_text( $sock, 'ws:cmd@d2.ws.status' );
            my $until = time() + 15;
            while ( time() < $until ) {
                my ( $op, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 2 );
                next if !defined $op;
                if ( defined $payload && $payload =~ /d2\.ws\.status/ ) { $frame = $payload; last; }
            }
            close $sock;
        }
    }
    ok( $frame, 'the first status frame arrives from the background service' );

    # Teardown always runs: the background child must not outlive
    # the test.
    eval { $runtime->stop_web };
    ok( !$pid || !kill( 0, $pid ), 'the background service is stopped at the end' );
};

done_testing();

__END__

=pod

=head1 NAME

t/1084-websocket-background-startup.t - the background-mode startup guard for the websocket companion

=head1 PURPOSE

Pins the healthy background startup: started through the dashboard's
own RuntimeManager background shape on a clean fixture home, the
websocket companion completes a client handshake and delivers its
first status frame.

=head1 WHY IT EXISTS

Item 103: on an affected install the dashboard's listener stood bound
and accepting with HTTP healthy while no websocket accept was ever
answered from the start - the serving routine's setup phase is the
suspect window. This guard holds the clean-home behaviour the issue
contrasts against, so a regression in the background startup order is
caught the day it appears.

=head1 WHEN TO USE

Run it when the web startup, the websocket companion's start path or
the RuntimeManager background machinery changes.

=head1 HOW TO USE

Run with prove in the usual way. It starts a real background web
service child on free loopback ports inside a fixture home and stops
it again at the end.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1084-websocket-background-startup.t

=head1 EXPECTED STATE

All tests pass on a clean checkout: the background start reports a
running service, the handshake completes with 101, the first status
frame arrives, and the service is stopped at the end.

=cut
