use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;

# Item 80, AC4: the collector stream. A registered collector's log is
# tailed with follow: recent lines first, then new lines as written. An
# unknown collector is refused by name, and arguments on a collector
# subscription are refused.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);

# The fixture collector: one tick line per second, each stamped with its
# epoch second so recent lines and new lines are distinguishable.
my $job = {
    name     => 'ws.demo',
    command  => q{perl -e "print qq(tick ), time(), qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($job);
my $loop_pid;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    $loop_pid = $runner->start_loop($job);
}
ok( $loop_pid, 'the fixture collector loop starts' );

# Let at least two ticks land before subscribing, so the tail has recent
# lines to deliver.
Time::HiRes::sleep(2.4);

my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
my $started = $server && eval { $server->start; 1 };
ok( $started, 'the WebSocket server starts' );

SKIP: {
    skip 'server did not start', 8 if !$started;

    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake($port);
    ok( $sock, 'a client connects' );
    my $subscribed_at = time();
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collector:ws.demo' );
    my @lines = Local::WebSocketProbe::ws_collect_text( $sock, 5 );
    ok( scalar(@lines) >= 2, 'the subscription delivers lines' )
      or diag 'received: ' . join( ' | ', @lines );
    my @ticks = grep { /^tick \d+$/ } @lines;
    is( scalar(@ticks), scalar(@lines), 'every delivered frame is a collector log line' );
    ok( ( grep { $_ < $subscribed_at } map { /^tick (\d+)$/ ? $1 : () } @ticks ),
        'recent log lines (written before the subscription) are delivered first' );
    ok( ( grep { $_ >= $subscribed_at } map { /^tick (\d+)$/ ? $1 : () } @ticks ),
        'new lines are delivered as they are written' );
    close $sock;

    my ( $bad, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $bad, 'ws:collector:no-such-collector' );
    my ( undef, $refusal ) = Local::WebSocketProbe::ws_recv_frame( $bad, 5 );
    like( $refusal // '', qr/no-such-collector/, 'an unknown collector is refused, naming it' );
    like( $refusal // '', qr/refus|unknown|no such/i, 'the unknown-collector answer is a refusal' );
    close $bad;

    my ( $arg, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $arg, 'ws:collector:ws.demo?lines=5' );
    my ( undef, $arg_refusal ) = Local::WebSocketProbe::ws_recv_frame( $arg, 5 );
    like( $arg_refusal // '', qr/refus|argument/i,
        'arguments on a collector subscription are refused, naming the cause' );
    close $arg;
}

eval { $server->stop } if $server;
$runner->stop_loop('ws.demo') if $loop_pid;
done_testing();

__END__

=head1 NAME

t/1045-websocket-collector-stream.t - item 80 AC4 pins: the collector log stream

=head1 PURPOSE

These pins hold the collector subscription (ws:collector:<name>): a
subscriber receives the registered collector's recent log lines first and
then new lines as the collector writes them, an unknown collector is refused
with its name in the refusal, and a collector subscription carrying
arguments is refused with the cause named. The collector is real: a fixture
loop started through CollectorRunner, stamping one tick line per second into
its own log, so the stream is proven against the product's own log rather
than a staged file.

=head1 WHY IT EXISTS

The collector stream is the WebSocket server's primary use - the web page
watches collector logs live. Its two halves are separable failure modes: a
tail that only follows (no recent lines) leaves a reopened page blank, and a
follow that replays history forever drowns the live lines. The refusals are
pinned because the specification promises named refusals, never silent
drops, for the two ways a collector subscription can be wrong.

=head1 WHEN TO USE

Run it when subscription parsing, the collector tail or the refusal shapes
change. It is part of the item 80 TDD branch: at the branch base the module
does not exist and the server assertions fail for that reason.

=head1 HOW TO USE

  prove -lv t/1045-websocket-collector-stream.t

The collector's sleep guard is the t/1026 pattern (the CollectorRunner
package glob, because the module imports Time::HiRes::sleep at compile
time), capped at one second so the fixture ticks at a testable pace.

=head1 WHAT USES IT

The item 80 workflow: Ryan checks these pins, Robin implements against
them, and the Jenkins proof runs them on the Linux AMD64 leg.

=head1 EXAMPLES

Tick lines are stamped with their epoch second (tick 1765000123), which is
what lets the pin tell a recent line from a new one without guessing from
arrival order alone.

=head1 EXPECTED STATE

At the TDD branch base: the server assertions fail (the module is absent);
the fixture collector itself starts and ticks. After the implementation:
all pass.

=cut
