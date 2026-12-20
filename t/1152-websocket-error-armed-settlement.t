use strict;
use warnings;

# NAME: websocket-error-armed-settlement - issue 458
# acceptance pins: a refused connect settles its pending
# calls even when the transport delivers the error event
# and never the close event.
#
# PURPOSE: Pin the failure road off the error event. At
# master a pending runCommand call settles with kind
# "connection" by one road only: fireState('close') out of
# onclose, which the call's state handler answers.
# openSocket's onerror does nothing but call ws.close().
# On a transport that delivers the error event and never
# the close event - the signature staged out of proof 819
# and standing on the ARM64 and macOS proof legs - onclose
# never runs and the call never settles.
#
# WHY IT EXISTS: The defect stands identically on master;
# it predates the issue 389 conversion and is not caused
# by it. The fix arms the close-path failure routine off
# the error event as well, under a once-guard per socket,
# so the second arrival is a no-op and settlement stays
# exactly once. Reconnect scheduling stays where the
# close path drives it: no reconnect is demanded off the
# error event (that retry question is issue 404's ground).
#
# WHEN TO USE: Run when openSocket's error or close
# handling, fireState, or runCommand's settlement changes.
#
# HOW TO USE: prove -Ilib t/1152-websocket-error-armed-settlement.t
#
# WHAT USES IT: The issue 458 TDD branch. Neighbours:
# t/1125 test 16 (the acceptance cell this unblocks),
# t/1059 test 21 (the same signature in the bridge
# phases), t/1134 (the typed-frame pins on this library).
#
# EXAMPLES: The driver stands at
# t/lib/Local/ws-error-settle-driver.js and drives the
# served library in Node over a scripted fake transport.
# Phase A stages a refused connect whose error arrives
# and whose close never does; the transport's own event
# counters are asserted as the premise before the
# settlement is judged. Phase B stages the healthy
# error-then-close. Phases C and D stage the two arrival
# orders of both events. Phase F stages a mid-call error
# with output already collected. Phase E runs a dead
# call and then a live call on one library instance.
# Phase G (added on the PR 469 CodeRabbit Minor, staged
# and upheld) stages a close event that arrives for an
# obsolete socket after the error arm freed its slot and
# a replacement socket opened: at the implementation
# head the stale close still publishes 'reconnecting'
# and overwrites the standing current state, because
# onclose's publication and reconnect arming stand
# outside the once-guard that now covers the cleanup and
# the close state. Phase C's settlement-order assertion
# is judged in the close delivery callback itself, not
# by elapsed time, so a stalled event loop cannot fail
# it on correct behaviour.
#
# Phase N (added on CodeRabbit review 6369639254,
# staged and upheld): onclose publishes 'reconnecting'
# before it installs the retry timer, so a state
# listener that closes the library synchronously during
# the publication cancels the handle that stands at that
# moment - and the interrupted handler then arms a fresh
# timer after the explicit close, which constructs a
# socket in the next session after that session's socket
# errors. The retry must be installed before the state
# is published, so the close can cancel the very timer
# the publication announces.
#
# Phase M (added on CodeRabbit review 6368801688,
# staged and upheld): a first socket's reconnect timer,
# orphaned when a second socket's close replaces the
# shared timer handle, survives an explicit close -
# which cancels only the handle it can see - and
# constructs a fourth socket in a later connection
# session after that session's socket errors. Distinct
# from the armed-retry Trivial judged not a defect in
# the previous round: there no explicit close
# intervened, and the timer executed inside the session
# that armed it.
#
# Phases K and L (added on CodeRabbit review 6368437528,
# staged and upheld): phase K closes the library while
# the handshake is still pending - at 2a2aa544 the
# retirement settles the socket's guard without
# releasing the shared connecting flag, whose only reset
# stood in the close path the retirement bypasses, so no
# later connect ever constructs again. Phase L arms the
# stale-unsubscribe exception on a standing command
# subscription, closes before its refusal arrives, and
# has the successor genuinely refuse the replay: at
# 2a2aa544 the armed exception survives the retirement
# (the close path that cleared it never runs), so the
# genuine refusal is consumed as the stale answer and
# the entry stands live and wedged.
#
# Phases H and I (added on CodeRabbit review 6367769545,
# staged and upheld): phase H stages a socket retired by
# an explicit library close whose first error arrives
# after the page reconnected and a successor call stands
# pending - at c6c3220a the retired error runs the close
# path and rejects the successor's call, because the
# close() retirement never consumed the socket's
# once-guard and the closedByUser shield drops when the
# page reconnects. Phase I stages the first socket's
# late close after its successor already published
# 'reconnecting' on its own close: at c6c3220a the late
# close publishes a second 'reconnecting', because the
# successor key Lucas added passes when the slot stands
# empty again. The driver's phases that observe chained
# events wait for the event under a bound rather than
# sleeping a fixed interval (the same review's inline
# Minor).
#
# EXPECTED STATE: Red at master a16e3c8f on phases A, E
# and F (the error-only and mid-call calls never settle)
# and on phase C's timing assertion (the call settles
# only when the late close arrives, not at the error).
# The premises, the healthy control (phase B) and the
# close-first order (phase D) pass at master. On the
# implemented head every assertion passes. On a machine
# with no node binary the block skips, naming node.

use Cwd qw( abs_path );
use File::Basename qw( dirname );
use File::Spec;
use File::Temp qw( tempdir );
use FindBin qw( $Bin );
use lib File::Spec->catdir( $Bin, 'lib' );
use Test::More;
use Capture::Tiny qw( capture );
use JSON::PP ();

use lib File::Spec->catdir( $Bin, '..', 'lib' );
# Shared resolver only (633): Platform carries the Windows PATHEXT
# candidates, so node.exe and GNU timeout.exe are seen on a
# provisioned Windows leg. A local exact-name twin here skipped
# all 62 cells under a green census (Nora, 19 Dec 2026).
use Developer::Dashboard::Platform qw(command_in_path);

my $JSON = JSON::PP->new->canonical(1);

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh or die "close $path: $!";
}

sub _read {
    my ($path) = @_;
    open my $fh, '<', $path or return undef;
    local $/;
    my $content = <$fh>;
    close $fh;
    return $content;
}

my $root = abs_path( File::Spec->catdir( dirname(__FILE__), '..' ) );
my $lib_source = _read( File::Spec->catfile( $root, 'share', 'public', 'js', 'websocket.js' ) );
my $served = defined $lib_source && $lib_source =~ /D2WS/;
ok( $served, 'setup: the bridge library stands in the tree at share/public/js/websocket.js' );

SKIP: {
    skip 'the library was not found, so the driver cannot run', 62 if !$served;
    BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');
    skip 'node is not available on this machine', 62 if !command_in_path('node');
    skip 'timeout is not available on this machine', 62 if !command_in_path('timeout');

    my $dir = tempdir( CLEANUP => 1 );
    _write( File::Spec->catfile( $dir, 'websocket.js' ), $lib_source );
    my $driver_file = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-error-settle-driver.js' );
    my $libfile = File::Spec->catfile( $dir, 'websocket.js' );
    my ($out) = capture {
        system( 'timeout', '60', 'node', $driver_file, $libfile );
    };
    my %obs;
    for my $line ( split /\n/, $out // '' ) {
        next if $line !~ /^OBS (\S+) (\{.*\})$/;
        my $obj = eval { $JSON->decode($2) };
        $obs{$1} = $obj if $obj;
    }
    ok( $obs{done} && $obs{done}{ok}, 'the driver ran clean' );

    my $pa = $obs{phaseA} || {};
    ok( $pa->{premiseError}, 'error-only, premise: the transport delivered the error event' );
    ok( $pa->{premiseNoClose}, 'error-only, premise: no close event arrived inside the whole window' );
    ok( $pa->{closeCalledByLibrary}, 'error-only, premise: the library answered the error by calling close, as today' );
    ok( $pa->{settled}, 'error-only: the pending call settles even though the close never arrives' );
    is( $pa->{settleCount}, 1, 'error-only: the call settles exactly once' );
    is( $pa->{kind}, 'connection', 'error-only: the settlement kind is connection' );
    is( $pa->{output}, '', 'error-only: the settlement carries no output - none was collected' );
    is( $pa->{closeStates}, 1, 'error-only: the close state fires exactly once, off the error arm' );

    my $pb = $obs{phaseB} || {};
    ok( $pb->{premiseError} && $pb->{premiseClose}, 'healthy, premise: the transport delivered the error and then the close' );
    is( $pb->{settleCount}, 1, 'healthy: both events together settle the call exactly once' );
    is( $pb->{kind}, 'connection', 'healthy: the settlement kind is connection' );
    is( $pb->{closeStates}, 1, 'healthy: the close state fires exactly once though both events arrived' );
    is( $pb->{constructions}, 2, 'healthy: the close still arms the reconnect - a second socket is constructed, as today' );

    my $pc = $obs{phaseC} || {};
    ok( $pc->{premiseError} && $pc->{premiseClose}, 'error then late close, premise: both events arrived, the error first' );
    ok( $pc->{settledBeforeClose}, 'error then late close: the call settles at the error, before the close arrives - the error arm does the settling, not the close' );
    is( $pc->{settleCount}, 1, 'error then late close: the call settles exactly once - the late close does not settle it again' );
    is( $pc->{closeStates}, 1, 'error then late close: the close state fires exactly once' );
    is( $pc->{constructions}, 2, 'error then late close: the late close still arms the reconnect' );

    my $pd = $obs{phaseD} || {};
    ok( $pd->{premiseClose} && $pd->{premiseError}, 'close then late error, premise: both events arrived, the close first' );
    is( $pd->{settleCount}, 1, 'close then late error: the call settles exactly once - the late error delivers nothing' );
    is( $pd->{closeStates}, 1, 'close then late error: the close state fires exactly once' );
    is( $pd->{constructions}, 2, 'close then late error: the close arms the reconnect, as today' );

    my $pe = $obs{phaseE} || {};
    ok( $pe->{firstSettled}, 'one instance: the dead-endpoint call settles off the error arm' );
    is( $pe->{firstKind}, 'connection', 'one instance: the dead-endpoint call settles as connection' );
    is( $pe->{constructions}, 2, 'one instance: the live call constructs a second socket - the dead socket was detached, not joined' );
    ok( $pe->{secondResolved}, 'one instance: a later call on the same instance, against a live endpoint, completes normally - the arming leaves nothing latched' );
    is( $pe->{secondOutput}, 'alpha one', 'one instance: the later call resolves with its output' );

    my $pf = $obs{phaseF} || {};
    ok( $pf->{premiseError} && $pf->{premiseNoClose}, 'mid-call error, premise: the error arrived after output and no close followed' );
    ok( $pf->{settled}, 'mid-call error: the pending call settles even though the close never arrives' );
    is( $pf->{kind}, 'connection', 'mid-call error: the settlement kind is connection' );
    is( $pf->{output}, 'alpha one', 'mid-call error: the rejection carries the output collected before the failure' );

    my $pg = $obs{phaseG} || {};
    ok( $pg->{premiseTwoSockets}, 'stale close, premise: the error arm freed the slot and a second, distinct socket was constructed and opened' );
    ok( $pg->{settledByErrorArm}, 'stale close, premise: the dead call settled through the first socket error arm' );
    ok( !$pg->{reconnectingFromStaleClose}, 'stale close: the obsolete socket close publishes no reconnecting state while its replacement stands open' );
    is( $pg->{replayedAfterStaleClose}, 'open', 'stale close: a state handler registering afterwards is replayed the standing state, open - the stale close does not overwrite the current state' );

    my $ph = $obs{phaseH} || {};
    ok( $ph->{premiseTwoSockets}, 'retired error, premise: the page closed the library and reconnected on a second, distinct socket' );
    ok( $ph->{pendingBefore}, 'retired error, premise: the successor call stands pending with output collected when the retired error arrives' );
    ok( !$ph->{settledByRetiredError}, 'retired error: the retired socket first error settles nothing on its successor - the call stays pending' );
    is( $ph->{closeStatesAfter}, $ph->{closeStatesBefore}, 'retired error: no close state is published against the successor standing connection' );
    ok( $ph->{resolvedAfter}, 'retired error: the successor call completes on its own closing frame' );
    is( $ph->{outputAfter}, 'alpha one', 'retired error: the successor call resolves with the output it collected' );

    my $pi = $obs{phaseI} || {};
    is( $pi->{reconnectingBefore}, 1, 'obsolete close, premise: the successor own close published reconnecting once and armed the reconnect' );
    is( $pi->{reconnectingAfter}, 1, 'obsolete close: the first socket late close publishes no second reconnecting - the recovery decision belongs to the successor' );
    is( $pi->{constructions}, 3, 'obsolete close: exactly one reconnect construction follows the successor close' );

    my $pj = $obs{phaseJ} || {};
    ok( $pj->{premiseTwoSockets} && $pj->{premiseSettledByErrorArm}, 'stale close arming, premise: the error arm freed the slot and the successor stood open when the stale close arrived' );
    is( $pj->{constructions}, 2, 'stale close arming: no reconnect timer was armed by the stale close - after the successor itself detached, no third socket is constructed into the empty slot' );
    is( $pj->{reconnectingStates}, 0, 'stale close arming: no reconnecting state is published by the stale close or by the successor error' );

    my $pk = $obs{phaseK} || {};
    ok( $pk->{premiseOneSocket}, 'close during connecting, premise: one socket stood with its handshake pending when the page closed' );
    is( $pk->{constructions}, 2, 'close during connecting: a later connect constructs a fresh socket - the retirement released the in-progress connection state' );
    ok( $pk->{resolved}, 'close during connecting: a call on the reconnected bridge resolves' );
    is( $pk->{output}, 'alpha one', 'close during connecting: the call resolves with the output it collected' );

    my $pl = $obs{phaseL} || {};
    ok( $pl->{premiseRedeclaredOnA}, 'retirement flags, premise: the resubscribe armed the stale-unsubscribe exception, unsubscribed and redeclared on the first socket' );
    is( $pl->{replayedOnB}, 1, 'retirement flags, premise: the successor replayed the standing subscription once' );
    ok( $pl->{retransmittedAfterRefusal}, 'retirement flags: the successor genuine refusal clears liveness - a fresh subscribe transmits the identity again, not consumed as the stale unsubscribe answer' );

    my $pm = $obs{phaseM} || {};
    ok( $pm->{premiseThreeSockets}, 'surviving callback, premise: three sockets stood across the two sessions and the third replayed the standing subscription' );
    is( $pm->{constructionsAfterFirstTimer}, 3, 'surviving callback: the first socket timer, orphaned by the second arming and surviving the explicit close, constructs nothing in the later session' );
    is( $pm->{constructionsFinal}, 3, 'surviving callback: no further construction follows - the newer timer was the explicit close own to cancel, and the older one is spent with its session' );

    my $pn = $obs{phaseN} || {};
    ok( $pn->{premiseClosedDuringPublication} && $pn->{premiseTwoSockets}, 'arming order, premise: the listener closed the library synchronously during the reconnecting publication, and the page then connected a second socket' );
    is( $pn->{replayedOnB}, 1, 'arming order, premise: the second socket rejoined the standing subscription before it errored, in either spelling (issue 486)' );
    is( $pn->{constructions}, 2, 'arming order: the explicit close inside the publication cancels the closing socket recovery - no timer installed after it constructs a socket in the later session' );
}

done_testing();

__END__

=head1 NAME

t/1152-websocket-error-armed-settlement.t - pins the WebSocket bridge settlement when an error event arms the close path (issue 458)

=head1 PURPOSE

Pins the rule that a refused or failed connection settles
its pending calls even when the transport delivers an
error event and then withholds the close event: the
error arms the same close path the close event would
have delivered, under a once-guard, so every pending
call settles exactly once with the connection kind and
whatever output was collected before the failure.

=head1 WHY IT EXISTS

The bridge originally settled pending calls only from
its close handler, so a transport that reported an
error and never closed left every caller hanging for
the life of the page. The phases also pin the shapes
the reviewers found around that core: a retired
socket's late events must not publish, arm or settle
against a successor; an explicit close during the
connecting phase must not wedge the next connect; and
a reconnect timer must never outlive the session that
armed it.

=head1 WHEN TO USE

Run it when changing the WebSocket bridge client, its
connect, close or reconnect handling, or the
subscription replay and retirement paths.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1152-websocket-error-armed-settlement.t

The file drives the shipped bridge source in node
through a scripted fake transport, so each phase
arranges its socket events explicitly - a connect that
errors with no close behind it, a stale socket closing
after its successor opened, a close requested while
connecting - and reads the settlements, publications
and socket constructions the bridge produces.

=head1 WHAT USES IT

The issue 458 TDD cycle and its review rounds: the
core settlement pins first, then the stale-socket,
generation, connecting-flag, subscription-mark, timer
orphan and arming-order phases as each was staged,
judged and corrected, and the branch proof that
carried the composed head.

=head1 EXAMPLES

A socket whose connect is refused with an error event
and no close event settles its two pending calls once
each, kind connection, and arms no reconnect off the
error itself.

A socket retired by an explicit close while still
connecting leaves the shared connecting flag clear, so
the next connect attempt builds a fresh socket instead
of wedging against the retired attempt's state.

=cut
