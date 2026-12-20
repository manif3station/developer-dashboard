use strict;
use warnings;

# NAME: websocket-js-late-subscriber - item 97 acceptance pins.
#
# PURPOSE: Pin the D2WS late-subscriber contract in the served
# library: a consumer initialised after the shared socket is
# already open can learn the current state, send its one-shot
# command exactly once, and settle on the answer - instead of
# waiting for a state transition that already happened and
# timing out on a healthy connection.
#
# WHY IT EXISTS: The defect is an ordering race. D2WS.onstate
# only registers a callback for future transitions and never
# replays the current state, and the library offers no
# current-state accessor, so a one-shot wrapper born after open
# waits forever for news that already happened. The Node driver
# (t/lib/Local/ws-late-subscriber-driver.js) loads the real
# /js/websocket.js over a scripted fake transport and models
# the wrapper exactly as a page writes one against the public
# API; this file asserts on the driver's recorded facts,
# including the command frame count on the wire and a clean
# console.
#
# WHEN TO USE: Run when the bridge's state handling, send path
# or reconnect handling changes.
#
# HOW TO USE: prove -Ilib t/1080-websocket-js-late-subscriber.t
#
# WHAT USES IT: The item 97 TDD branch
# (test/item97-late-subscriber-pins). Local-only coverage:
# browser-automation tests never ship, and this file and its
# driver join the dist.ini exclusion list.
#
# EXAMPLES: The after-open scenario connects and opens the
# socket first, then initialises the wrapper, and expects
# exactly one 'send ws:cmd@d2.ws.echo ping' frame on the wire
# and a resolved wrapper once the completion frame arrives.
#
# EXPECTED STATE: At the branch base the late-state, after-open
# and failed-send scenarios fail (no replay, a wrapper timing
# out, a send dropped silently); the rest stand as guards. On a
# machine with no node binary on PATH the file skips, naming
# node, rather than failing.

use Capture::Tiny qw(capture);
use File::Spec;
use FindBin qw($Bin);
use JSON::XS ();
use Test::More;

use Developer::Dashboard::Platform qw(command_in_path_direct);

my $node = command_in_path_direct('node');
BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !defined $node;
plan skip_all => 'node is required for the websocket.js driver'
  if !defined $node;

my $driver = File::Spec->catfile( $Bin, 'lib', 'Local',
    'ws-late-subscriber-driver.js' );
my $library = File::Spec->catfile( $Bin, '..', 'share', 'public',
    'js', 'websocket.js' );

my ( $stdout, $stderr, $exit ) = capture {
    system( $node, $driver, $library );
};
is( $exit, 0, 'the driver runs to completion' )
  or diag "driver stderr: $stderr";

my %result;
for my $line ( split /\n/, $stdout ) {
    next if $line eq q{};
    my $fact = eval { JSON::XS->new->decode($line) };
    next if !$fact || ref($fact) ne 'HASH' || !defined $fact->{scenario};
    $result{ $fact->{scenario} } = $fact;
}

my $late = $result{'late-state'} || {};
is_deeply( $late->{statesSeen}, ['open'],
    'late state: a state handler registered after open is told the current state' );
is( $late->{consoleErrors}, 0, 'late state: the console stayed clean' );

my $after = $result{'after-open'} || {};
is( $after->{outcome}, 'resolved',
    'after open: the wrapper settles on its completion frame, not on a timeout' );
is( $after->{commandFrames}, 1,
    'after open: exactly one command frame went on the wire' );
is( $after->{statusFrames}, 2,
    'after open: the shared status subscription kept receiving frames throughout' );
is( $after->{consoleErrors}, 0, 'after open: the console stayed clean' );

my $connecting = $result{'while-connecting'} || {};
is( $connecting->{framesBeforeOpen}, 0,
    'while connecting: nothing is sent before the socket opens' );
is( $connecting->{commandFrames}, 1,
    'while connecting: exactly one command frame is sent, after open' );
is( $connecting->{outcome}, 'resolved',
    'while connecting: the wrapper settles on its completion frame' );

my $done = $result{'reconnect-completed'} || {};
is( $done->{framesBeforeDrop}, 1,
    'reconnect: the command had gone out and completed before the drop (premise)' );
is( $done->{commandFrames}, 1,
    'reconnect: a completed command is never replayed on the new socket' );
ok( ( grep { $_ eq 'ws:collectors' } @{ $done->{resentOnReconnect} || [] } ),
    'reconnect: the live status subscription is re-sent on the new socket' );
is( $done->{statusFrames}, 1,
    'reconnect: the status subscription keeps receiving frames after reconnect' );

my $flight = $result{'reconnect-inflight'} || {};
is( $flight->{framesBeforeDrop}, 1,
    'reconnect in flight: the command went out once before the drop (premise)' );
is( $flight->{commandFrames}, 1,
    'reconnect in flight: the in-flight command is not duplicated on the new socket' );

my $refused_sub = $result{'refusal-subscription'} || {};
is( $refused_sub->{outcome}, 'rejected',
    'refusal: a refused subscription errors the wrapper promptly, not by timeout' );

my $refused_send = $result{'refusal-send'} || {};
is( $refused_send->{outcome}, 'rejected',
    'refusal: a refused send errors the wrapper promptly, not by timeout' );

my $failed = $result{'failed-send'} || {};
ok( ( $failed->{signal} // '' ) ne 'silent' && ( $failed->{signal} // '' ) ne '',
    'failed send: a send on a socket that is not open signals failure instead of dropping silently' );

done_testing();

__END__

=head1 NAME

t/1080-websocket-js-late-subscriber.t - the D2WS late-subscriber pins

=head1 PURPOSE

Pin the D2WS late-subscriber contract in the served library: a
consumer initialised after the shared socket is already open
can learn the current state, send its one-shot command exactly
once, and settle on the answer - instead of waiting for a state
transition that already happened and timing out on a healthy
connection.

=head1 WHY IT EXISTS

The defect is an ordering race. D2WS.onstate only registers a
callback for future transitions and never replays the current
state, and the library offers no current-state accessor, so a
one-shot wrapper born after open waits forever for news that
already happened. The Node driver loads the real websocket.js
over a scripted fake transport and models the wrapper exactly
as a page writes one against the public API; this file asserts
on the driver's recorded facts, including the command frame
count on the wire and a clean console.

=head1 WHEN TO USE

Run it when the bridge's state handling, send path or
reconnect handling changes.

=head1 HOW TO USE

Run it with prove from the repository root:
prove -Ilib t/1080-websocket-js-late-subscriber.t - on a machine
with no node binary on PATH the file skips, naming node,
rather than failing.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test, driven by
t/lib/Local/ws-late-subscriber-driver.js. It is local-only
coverage: browser-automation tests never ship, and this file
and its driver join the dist.ini exclusion list.

=head1 EXAMPLES

The after-open scenario connects and opens the socket first,
then initialises the wrapper, and expects exactly one
'send ws:cmd@d2.ws.echo ping' frame on the wire and a resolved
wrapper once the completion frame arrives.

=cut
