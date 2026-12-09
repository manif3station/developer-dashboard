use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

# Item 84 part 1, acceptance J2 to J4 (Ryan's plan of record,
# 9 Dec 2026), pinned as real behaviour: the served bridge library
# is loaded into Node (v24, built-in WebSocket client) with a
# minimal window stub and driven against the real WebSocket
# server, in the item 80 probe pattern. J2: three subscriptions on
# one page open exactly one underlying socket. J3: frames route
# only to their identity's handlers; unsubscribe (the new server
# verb, Ryan's ruling (b)) stops delivery; resubscribe after the
# producer idles out re-primes from the collector's own output.
# J4: killing the socket under the library reconnects and
# re-subscribes everything live, with the state hooks firing, and
# no developer code. J5 is pinned server-side in t/1060.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

# Two ticking collectors whose lines carry their name and epoch.
my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);

# Fixture teardown: every loop this file starts is reaped at
# interpreter end, pass or fail. A collector daemon left behind
# outlives its temporary home and loads the box the proofs are
# timed on (Peter's sweep of the AMD64 leg, 9 Dec 2026).
my @started_loops;
END { for my $name (@started_loops) { eval { $runner->stop_loop($name) } } }

my @jobs;
for my $name (qw(flowA flowB)) {
    my $job = {
        name     => $name,
        command  => qq{perl -e "print qq($name tick ), time(), qq(\\n)"},
        cwd      => 'home',
        interval => 1,
    };
    $config->save_global( { %{ $config->load_global }, collectors => [ @jobs, $job ] } );
    push @jobs, $job;
    $store->write_job($job);
    my $pid;
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::CollectorRunner::sleep = sub {
            my ($seconds) = @_;
            return Time::HiRes::sleep($seconds) if !defined $seconds;
            return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
        };
        $pid = $runner->start_loop($job);
    }
    push @started_loops, $name;
    ok( $pid, "the fixture collector $name starts" );
}
Time::HiRes::sleep(2.4);

# The library under test is the SERVED asset, fetched through the
# real request handler, exactly as a page would receive it.
my $app = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( paths => $paths, files => $files ),
    config   => $config,
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
    prompt   => Developer::Dashboard::Prompt->new(
        paths => $paths,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
my $response = $app->handle(
    path        => '/js/websocket.js',
    query       => '',
    remote_addr => '127.0.0.1',
    headers     => { host => '127.0.0.1' },
);
my ( $lib_status, undef, $lib_body ) = $response ? @$response : ();
is( $lib_status, 200, 'the bridge library serves for the behaviour run (J1 feed)' );

my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 ) : undef;
my $started = $server && eval { $server->start; 1 };
ok( $started, 'the WebSocket server starts with a 2 second idle window' );

my %obs;
SKIP: {
    skip 'library or server unavailable', 8 if $lib_status != 200 || !$started;

    my $dir = tempdir( CLEANUP => 1 );
    my $lib_file = File::Spec->catfile( $dir, 'websocket.js' );
    open my $lfh, '>', $lib_file or die "cannot stage library: $!";
    print $lfh $lib_body;
    close $lfh;
    my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-bridge-driver.js' );
    my ( $out, $err ) = capture {
        system( 'timeout', '120', 'node', $driver, "ws://127.0.0.1:$port", $lib_file );
    };
    my $JSON = JSON::PP->new;
    for my $line ( split /\n/, $out // '' ) {
        next if $line !~ /^OBS (\{.*\})$/;
        my $decoded = eval { $JSON->decode($1) };
        $obs{ $decoded->{check} } = $decoded if $decoded && $decoded->{check};
        diag "driver fatal: $decoded->{fatal}" if $decoded && $decoded->{fatal};
    }
    diag "driver stderr: $err" if $err && length $err;

    is( $obs{one_socket_for_three_subscriptions}{sockets}, 1,
        'three subscriptions open exactly one underlying socket (J2)' );
    ok( ( $obs{collector_frames_routed}{aTicks} // 0 ) >= 1
          && ( $obs{collector_frames_routed}{bTicks} // 0 ) >= 1,
        'each collector stream reaches its own handler (J3)' );
    ok( !$obs{no_cross_delivery}{aSawSnapshot}
          && !$obs{no_cross_delivery}{sSawTick}
          && ( $obs{no_cross_delivery}{sSnapshots} // 0 ) >= 1,
        'no frame crosses to another identity, and the status snapshot arrives (J3)' );
    is( $obs{unsubscribe_stops_delivery}{aGrew}, 0,
        'after unsubscribe the identity delivers nothing further (J3)' );
    ok( ( $obs{unsubscribe_stops_delivery}{bGrew} // 0 ) >= 1,
        'the other subscriptions keep flowing across an unsubscribe (J3)' );
    ok( ( $obs{resubscribe_reprimes}{newFrames} // 0 ) >= 1
          && $obs{resubscribe_reprimes}{sawTickFromUnsubscribedWindow},
        'resubscribe after the idle window re-primes ticks written while unsubscribed (J3)' );
    is( $obs{reconnect_after_drop}{sockets}, 2,
        'a killed socket is replaced by exactly one reconnect (J4)' );
    my $states = join( ' ', @{ $obs{reconnect_after_drop}{statesAfterDrop} // [] } );
    ok( $states =~ /close/ && $states =~ /reconnect/
          && ( $obs{reconnect_after_drop}{bGrew} // 0 ) >= 1
          && ( $obs{reconnect_after_drop}{sGrew} // 0 ) >= 1,
        'the state hooks fire across the drop and every live subscription resumes unaided (J4)' )
      or diag "states after drop: $states";
}

$server->stop if $server && $started;

done_testing();

__END__

=head1 NAME

t/1059-websocket-js-bridge-behaviour.t - the bridge library behaves against the real server

=head1 PURPOSE

Pins item 84 criteria J2, J3 and J4 as behaviour, not source: the
served /js/websocket.js library is loaded into Node with a
minimal window stub and driven against the real WebSocket server,
asserting one socket for three subscriptions, per-identity
routing, unsubscribe and resubscribe semantics over the new
server verb, and unaided reconnect with state hooks after the
socket is killed.

=head1 WHY IT EXISTS

Ryan's ruling on the item 84 reflection: behaviour over source
wherever behaviour can speak. The library is JavaScript; the
honest test of JavaScript is a JavaScript runtime against the
real server, and this environment has Node v24 with a built-in
WebSocket client. Source pins remain only where behaviour cannot
speak (t/1058 for the serving and scheme facts, t/1056 for the
page wiring).

=head1 WHEN TO USE

Run when changing the bridge library, the subscription grammar,
the unsubscribe verb, or the server's producer lifecycle.

=head1 HOW TO USE

Run with prove from the repository root. The file fetches the
library through the real request handler, starts the real server
with a 2 second idle window, and runs t/lib/Local/ws-bridge-driver.js
under node with a bounded timeout, asserting on its observations.

=head1 WHAT USES IT

The item 84 TDD branch; Robin's bridge implementation and the
server unsubscribe verb are verified against it.

=head1 EXAMPLES

At the item 84 base the library does not serve, so the behaviour
run is skipped on the serving assertion's failure; once served,
a library that opened one socket per subscription would fail the
J2 count, and one without reconnect would fail J4's resumption.

=head1 EXPECTED STATE

Red at the item 84 base (no library, no unsubscribe verb); green
once the bridge and the verb are implemented to the plan.

=cut
