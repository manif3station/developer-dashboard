use strict;
use warnings;

# NAME: websocket-js-liveness - item 87 acceptance pins,
# client half: the stale threshold and the dashboard
# reflection of connected versus stale.
#
# PURPOSE: Pin the client half of the liveness contract.
# The library tracks the last frame time on the connection
# and marks it stale through onstate after 45 seconds of
# silence (three missed 15 second heartbeats, pinned on the
# wire in t/1068) and, since issue 549, closes that socket
# in the same tick. A frame arriving late on the stale
# socket clears nothing and resurrects nothing; the only
# recovery is the reconnect, subscriptions replayed. This
# retargets the cell that once pinned the next frame
# clearing the mark - that contract is gone. Issue 547 adds
# a named disconnected surface to the dashboard page; its
# recovery sequence includes disconnected before reconnecting.
#
# WHY IT EXISTS: The silent-indicators observation against
# the 6.44 release: the collectors stream speaks only on
# lifecycle changes, so a healthy page and a dead connection
# are indistinguishable. The heartbeat floor (t/1068) makes
# silence meaningful; this pin makes the page show it.
#
# THE STALE MARK IS THE LIBRARY-SIDE VIEW: a liveness frame
# queued behind a producer burst in a slow client's buffer
# is invisible to the library until it arrives, so under
# congestion a live connection can read stale at 45 seconds
# while the server counts it healthy. That asymmetry is
# accepted and stated here rather than discovered later:
# the stale mark means "this page has seen nothing for 45
# seconds", and the three-missed-beats threshold is what
# absorbs ordinary bursts.
#
# WHEN TO USE: Run when the bridge state handling, the
# liveness threshold or the indicators wiring changes.
#
# HOW TO USE: prove -Ilib t/1069-websocket-js-liveness.t
#
# WHAT USES IT: The item 87 TDD branch and the AMD64 proof
# over it.
#
# EXAMPLES: The driver holds a real connection with no
# subscriptions for 22 seconds (heartbeat traffic only) and
# sees open, never stale; over a silent fake transport it
# sees the stale state land between 43 and 52 seconds, the
# stale socket closed, a late frame on it publish no open,
# and recovery only as stale, close, reconnecting,
# reconnected with the subscription replayed.
#
# EXPECTED STATE: Red at the item 85 head: the library has
# no stale state and the page no state element, so the stale
# and page assertions fail while the open control passes. On
# the implemented head every assertion passes. On a machine
# with no node binary the driver block skips, naming node.
# The page assertions pin the issue 547 status surface and its
# open/reconnected clearing states.

use Capture::Tiny qw(capture);
use File::Spec;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use FindBin qw($Bin);
use JSON::XS ();
use Test::More;
use Config ();
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Platform qw(command_in_path);
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::WebSocket;

my $JSON = JSON::XS->new->allow_nonref;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

my $skill_dir = $paths->skill_root('wsfixture549');
make_path( File::Spec->catdir( $skill_dir, 'cli' ) );
_write( File::Spec->catfile( $skill_dir, 'SKILL.md' ), "# WebSocket liveness fixture\n" );
_write(
    File::Spec->catfile( $skill_dir, 'cli', 'echo' ),
    "#!/usr/bin/env perl\nuse strict;\nuse warnings;\n\$| = 1;\n"
      . 'print "args: " . join(" ", @ARGV) . "\\n";' . "\n"
      . 'while (my $line = <STDIN>) { chomp $line; print "echo: $line\\n"; }' . "\n"
);
chmod 0755, File::Spec->catfile( $skill_dir, 'cli', 'echo' );

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh;
}

my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user( username => 'ws-helper', password => 'ws-helper-password', role => 'helper' );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $session  = $sessions->create( username => 'ws-helper', role => 'helper', remote_addr => '127.0.0.1' );
my $cookie   = 'dashboard_session=' . $session->{session_id};

my $pages = Developer::Dashboard::PageStore->new( paths => $paths );
my $app   = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => $config,
    pages    => $pages,
    prompt   => Developer::Dashboard::Prompt->new(
        paths      => $paths,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => $sessions,
);

my $response = $app->handle(
    path => '/js/websocket.js', query => '', remote_addr => '127.0.0.1',
    headers => { host => '127.0.0.1:7890' } );
my ( $rstatus, undef, $rbody ) = $response ? @$response : ();
my $served = ( $rstatus // 0 ) == 200 && ( $rbody // '' ) =~ /D2WS/;
ok( $served, 'setup: the bridge library is served at /js/websocket.js' );

# The dashboard reflection under issue 547: the shared header
# carries a named disconnected status and clears it on open
# or reconnected. The old issue 256 status-ws-state element
# remains absent.
my $page_response = $app->handle(
    path => '/', query => '', remote_addr => '127.0.0.1',
    headers => { host => '127.0.0.1:7890' } );
my ( $pstatus, undef, $pbody ) = $page_response ? @$page_response : ();
my $page = ( $pstatus // 0 ) == 200 ? ( $pbody // '' ) : '';
ok( $page =~ /id="bridge-disconnected"[^>]*role="status"[^>]*hidden/,
    'issue 547: the dashboard exposes a named hidden bridge-disconnected status' );
ok( $page =~ /D2WS\.onstate\(function\(state\)/
      && $page =~ /state === 'disconnected'/
      && $page =~ /state === 'open' \|\| state === 'reconnected'/,
    'issue 547: the page shows disconnection and clears it on recovery' );
ok( $page !~ /id="status-ws-state"/,
    'issue 256: the obsolete status-ws-state element remains absent' );

ok( $served && $rbody =~ /socketSession !== watchdogSession/,
    'setup: the served client fences close recovery by socket session (issue 549)' );

SKIP: {
    skip 'the library was not served, so the driver cannot run', 57 if !$served;
    BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');
    skip 'node is not available on this machine', 57 if !command_in_path('node');
    skip 'timeout is not available on this machine', 57
      if $^O ne 'MSWin32' && !command_in_path('timeout');
    skip 'this perl is built without interpreter threads', 57 if !$Config::Config{useithreads};

    my $dir = tempdir( CLEANUP => 1 );
    _write( File::Spec->catfile( $dir, 'websocket.js' ), $rbody );
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 300 );
    $server->start;
    my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-liveness-driver.js' );
    my $libfile = File::Spec->catfile( $dir, 'websocket.js' );
    my @driver_command = ( 'node', $driver, "ws://127.0.0.1:$port/ws", $libfile, $cookie );
    @driver_command = ( 'timeout', '150', @driver_command ) if $^O ne 'MSWin32';
    my ( $out, $driver_err, $driver_exit ) = capture {
        system(@driver_command);
    };
    $server->stop;

    my %obs;
    is( $driver_exit, 0, 'liveness: browser driver exits successfully' )
      or diag 'browser driver stderr: ' . ( $driver_err // '' );
    for my $line ( split /\n/, $out // '' ) {
        next if $line !~ /^OBS (\S+) (\{.*\})$/;
        my $obj = eval { $JSON->decode($2) };
        $obs{$1} = $obj if $obj;
    }
    my $pa = $obs{phaseA} || {};
    ok( $pa->{openSeen}, 'liveness: a heartbeat-only connection reports itself open' );
    ok( !$pa->{staleSeen}, 'liveness: heartbeat traffic alone never marks the connection stale' );
    # Issue 549: open plus no-stale alone would also pass a
    # connection the server evicted and the library reconnected,
    # since heartbeat envelopes keep the client clock fresh. The
    # healthy page is one socket standing: no close, no reconnect.
    # The driver pongs protocol pings as a browser does.
    ok( defined $pa->{closeSeen} && !$pa->{closeSeen},
        'liveness: the healthy heartbeat-only socket is never closed or reconnected (issue 549)' )
        or diag 'phase A states: ' . join( ',', @{ $pa->{states} || [] } );
    cmp_ok( $pa->{pingsAnswered} // 0, '>=', 1,
        'liveness: the server protocol ping really arrived and was ponged (issue 549)' );
    cmp_ok( $pa->{applicationHeartbeats} // 0, '>=', 1,
        'liveness: the production-bound server heartbeat reached the browser client (issue 549)' );
    my $pb = $obs{phaseB} || {};
    ok( ( $pb->{staleAt} // -1 ) >= 43 && ( $pb->{staleAt} // 999 ) <= 52,
        'stale: 45 seconds of silence marks the connection stale' );
    ok( $pb->{subscribedBefore} && $pb->{staleSocketClosed},
        'stale: the socket a subscription stood on is closed, never left permanent (issue 549)' );
    ok( defined $pb->{openAfterLateFrame} && !$pb->{openAfterLateFrame},
        'stale: a frame arriving late on the stale socket publishes no open' );
    is_deeply( $pb->{states}, [qw(open stale close disconnected reconnecting reconnected)],
        'issue 547: stale recovery publishes disconnected before reconnecting, in order' )
        or diag 'phase B states: ' . join( ',', @{ $pb->{states} || [] } );
    ok( $pb->{newSocket} && $pb->{replayed},
        'stale: the successor socket replays the standing subscription' );
    my $pc = $obs{phaseC} || {};
    ok( !$pc->{heartbeatDelivered} && $pc->{liveAfterHeartbeat},
        'liveness identity: a heartbeat envelope is consumed as a beat only - not delivered, and the subscription stays live' );
    ok( $pc->{refusalDelivered} && $pc->{notLiveAfterRefusal},
        'liveness identity: a refusal envelope is delivered to its handler and marks the subscription not-live' );
    my $pd = $obs{phaseD} || {};
    is( $pd->{staleListenerSendCount} // 0, 1,
        'stale listener declaration is replayed exactly once on the successor socket (issue 549)' );
    is( $pd->{reconnectListenerSendCount} // 0, 1,
        'reconnected listener declaration is not duplicated by the second replay pass (issue 549)' );
    ok( !$pd->{reconnectListenerInputAccepted} && !$pd->{reconnectListenerInputSentBeforeReplay},
        'input retained by a stale listener stays blocked on the successor until its declaration is transmitted (issue 549)' );
    ok( !$pd->{staleListenerRetryAccepted} && !$pd->{staleListenerRetrySentCount},
        'retrying input retained by a stale listener cannot reach the successor before replay transmits its declaration (issue 549)' );
    is( $pd->{staleResubscribeSendCount} // 0, 1,
        'resubscribe from a stale listener is replayed exactly once (issue 549)' );
    is( $pd->{staleExistingSubscribeSendCount} // 0, 1,
        'redeclaring an already-standing short form from a stale listener is replayed exactly once (issue 549)' );
    is( $pd->{staleListenerOldSocketSendCount} // 0, 0,
        'stale listener declaration is not sent on the retiring socket (issue 549)' );
    ok( !$pd->{staleListenerInputAccepted} && !$pd->{staleListenerInputOldSocketCount},
        'input for a declaration deferred by stale recovery is not accepted or sent to the retiring run (issue 549)' );
    ok( !$pd->{staleExistingInputAccepted} && !$pd->{staleExistingInputOldSocketCount},
        'input for an already-standing short form redeclared during stale recovery is not sent to its retiring run (issue 549)' );
    is( $pd->{staleResubscribeOldSocketSendCount} // 0, 1,
        'stale listener resubscribe adds no declaration on the retiring socket (issue 549)' );
    is( $pd->{staleExistingOldSocketSendCount} // 0, 1,
        'already-standing declaration is not duplicated on the retiring socket (issue 549)' );
    is( $pd->{explicitReconnectReplayCount} // 0, 1,
        'explicit reconnect replays a retained collector subscription on its successor (issue 549)' );
    is( $pd->{deduplicatedAttachCount} // 0, 1,
        'replay sends one shared attach for deduplicated command entries (issue 549)' );
    ok( $pd->{deduplicatedInputAccepted} && $pd->{deduplicatedInputAfterAttach},
        'input for a deduplicated entry is accepted after its shared attach reaches the successor (issue 549)' );
    is( $pd->{deduplicatedRevivalDeclarationCount} // 0, 1,
        'a revived shared-attach sibling is declared on the successor, not reattached (issue 549)' );
    is( $pd->{deduplicatedRevivalAttachCount} // 0, 1,
        'a revived sibling declares while its restored previous spelling reattaches (issue 549)' );
    ok( $pd->{staleNamedResubscribePreservesIntent},
        'resubscribe of a named command from a stale listener replays its explicit spelling, not an attach (issue 549)' )
      or diag 'named resubscribe old identity=' . ( $pd->{staleNamedOldIdentityCount} // '?' )
        . ' old unsubscribe=' . ( $pd->{staleNamedOldUnsubscribeCount} // '?' )
        . ' attach=' . ( $pd->{staleNamedAttachCount} // '?' );
    is( $pd->{staleRestartDeclarationCount} // 0, 1,
        'a second stale-listener resubscribe declares the requested spelling after an earlier reconnect (issue 549)' );
    is( $pd->{staleRestartAttachCount} // 0, 0,
        'a second stale-listener resubscribe does not reuse its old close snapshot (issue 549)' );
    is( $pd->{staleRestartOldSocketDeclarationCount} // 0, 0,
        'a second stale-listener resubscribe is not sent to the retiring socket (issue 549)' );
    is( $pd->{synchronousOpenCloseOldDeclarationCount} // 0, 0,
        'a synchronous close from the open callback does not send the declaration to its retired socket (issue 549)' );
    is( $pd->{synchronousOpenCloseSuccessorDeclarationCount} // 0, 1,
        'a synchronous close and reconnect from the open callback replays the declaration on the successor (issue 549)' );
    ok( $pd->{withdrawnReplacementUncertainRestoresPrevious},
        'withdrawing an unconfirmed replacement offline attaches the previous subscription and declares only after attach refusal (issue 549)' );
    ok( $pd->{openReplacementWithdrawalRestoresPrevious},
        'withdrawing an unconfirmed replacement on an open socket attaches the previous spelling, then declares after refusal (issue 549)' );
    ok( $pd->{legacyRefusalRestoresPrevious},
        'an untyped legacy attach refusal still authorises the previous spelling fallback (issue 549)' );
    ok( $pd->{ordinaryAttachRefusalPreservesEndedState},
        'an ordinary reconnect attach refusal reaches its handler without restarting the ended command (issue 549)' );
    ok( $pd->{oldRunBRemainsAfterAWithdrawal},
        'delayed output from an earlier spelling does not confirm its redeclaration or retire the current spelling (issue 549)' );
    ok( $pd->{oldRunDelayedDidNotConfirm},
        'a fresh declaration cannot be confirmed by output from its earlier producer run (issue 549)' );
    ok( $pd->{unseenOldRunKeepsB},
        'a delayed run id never seen before redeclaration cannot retire the other live spelling (issue 549)' );
    ok( $pd->{restoreRefusalTargetsLiveEntry},
        'a restoration attach refusal is delivered to the live entry that sent that attach (issue 549)' )
      or diag 'restore refusal routing=' . ( $pd->{restoreRefusalTargetDebug} // '?' );
    ok( $pd->{restoredAttachReceivesOutputAndClose},
        'a restored attach recipient receives cross-spelling output and closing frames on an open socket (issue 549)' )
      or diag 'restore fanout=' . ( $pd->{restoredAttachFanoutDebug} // '?' );
    ok( $pd->{attachedFanoutIncludesLiveSpelling},
        'attached recipients also receive frames whose spelling resolves to another live entry (issue 549)' )
      or diag 'attached fanout=' . ( $pd->{attachedFanoutDebug} // '?' );
    ok( $pd->{runCommandFanoutDeduplicatesCollection},
        'runCommand collects an attached fan-out frame once while both subscription handlers receive it (issue 549)' )
      or diag 'runCommand fan-out=' . ( $pd->{runCommandFanoutDebug} // '?' );
    ok( $pd->{literalHashAttachPreserved},
        'reconnect attach preserves a literal hash in the command name and carries separate attempt metadata (issue 549)' )
      or diag 'literal hash attach=' . ( $pd->{literalHashAttachDebug} // '?' );
    ok( $pd->{multilineAttachRefusalRouted},
        'attach correlation parses command names containing line breaks (issue 549)' )
      or diag 'multiline attach=' . ( $pd->{multilineAttachDebug} // '?' );
    ok( $pd->{attachAttemptRecordsBounded},
        'repeated no-ack restores retain one refusal record per attach identity (issue 549)' )
      or diag 'attach attempt record retention=' . ( $pd->{attachAttemptRecordsBoundedDebug} // '?' );
    ok( $pd->{laterAttachOwnsRefusal},
        'a later restoration attach owns its refusal when an earlier attach had no acknowledgement (issue 549)' )
      or diag 'attach attempt records=' . ( $pd->{laterAttachDebug} // '?' );
    ok( $pd->{withdrawnTargetLosesOldFallbackAuthority},
        'a fresh declaration cannot inherit fallback authority from a withdrawn attach target (issue 549)' )
      or diag 'withdrawn attach target=' . ( $pd->{withdrawnTargetDebug} // '?' );
    ok( $pd->{withdrawnTargetReceivesAfterOldRefusal},
        'a stale attach refusal cannot disable a freshly declared target (issue 549)' );
    ok( $pd->{attachRefusalDoesNotRestoreOlderOverNewer},
        'an older attach refusal cannot redeclare over a newer spelling sent while the attach was pending (issue 549)' );
    ok( $pd->{withdrawnReplacementConfirmedPreservesRetirement},
        'withdrawing a confirmed replacement offline keeps its displaced spelling retired (issue 549)' );
    ok( $pd->{staleNamedRecoveryUsesDeclarationOrder},
        'stale recovery sends revived named declarations in the page declaration order (issue 549)' );
    ok( $pd->{openCallbackPreservesDeclarationOrder},
        'a declaration made by the reconnected callback follows older pending declarations (issue 549)' );
    ok( $pd->{sharedHoldWithdrawalRevivesSibling},
        'withdrawing a deduplicated sibling clears the current shared hold and permits a fresh declaration (issue 549)' );
    ok( $pd->{reconnectedNamedResubscribePreservesIntent},
        'a named resubscribe from the reconnected callback is replayed as its requested declaration (issue 549)' );
    ok( $pd->{openingReplayWithdrawalAvoidsLeave},
        'withdrawing and reviving a declaration during opening replay sends no leave for an unheld identity (issue 549)' );
    ok( !$pd->{reentrantCloseRetryArmed},
        'a close listener that closes and reconnects into a constructor failure arms no stale retry (issue 549)' );
    ok( !$pd->{lateCloseReconnectArmed},
        'a retired socket close cannot arm recovery after reconnect construction fails (issue 549)' )
        or diag 'late-close timers: ' . join( ',', @{ $pd->{lateCloseTimerDelays} || [] } )
        . '; states: ' . join( ',', @{ $pd->{lateCloseStates} || [] } );
    ok( !( grep { $_ eq 'reconnecting' } @{ $pd->{lateCloseStates} || [] } ),
        'a delayed retired-socket close does not publish reconnecting (issue 549)' );
    my $pe = $obs{phaseE} || {};
    ok( $pe->{differentSpellingWasStanding},
        'real server: a different named spelling was standing while its client confirmation was withheld (issue 549)' );
    ok( $pe->{realAttached},
        'real server: reconnect attaches to the standing run by id (issue 549)' );
    is( $pe->{realReplacementDeclarationCount} // -1, 0,
        'real server: reconnect does not redeclare the previous spelling over the standing run (issue 549)' );
    ok( $pe->{differentSpellingStayedLive},
        'real server: the differently spelled standing run stays usable after the reconnect attach (issue 549)' );
    ok( $pe->{restoredHandlerReceivedEcho},
        'real server: the restored handler receives output from the attached spelling after reconnect (issue 549)' );
}

done_testing();

__END__

=head1 NAME

websocket-js-liveness - item 87 acceptance pins, client half: the stale threshold and dashboard reflection

=head1 PURPOSE

Pin the library's stale marking (onstate after 45 seconds
of silence, the stale socket closed in the same tick since
issue 549, a late frame on it resurrecting nothing, recovery
by reconnect with subscriptions replayed, and short-form
declarations from stale and reconnected listeners sent once).
It also pins issue 547's bridge-disconnected status element,
its clearing on open or reconnected, and the disconnected
state published before reconnecting. The obsolete
status-ws-state element remains absent.

=head1 WHY IT EXISTS

The heartbeat floor makes silence meaningful only if the
client marks it and the page shows it; otherwise a healthy
dashboard and a dead connection still look the same.

=head1 WHEN TO USE

Run when the bridge state handling, the liveness threshold
or the indicators wiring changes.

=head1 HOW TO USE

prove -Ilib t/1069-websocket-js-liveness.t

=head1 WHAT USES IT

The issue 549 TDD cycle and its browser liveness proof. The
wire and server halves are pinned in t/1068 and t/1177.

=head1 EXAMPLES

The real-server phase checks both a protocol ping and a valid
application heartbeat envelope under the production default
45-second bound, so a ping-only server regression fails. The
driver sees open and never stale over heartbeat-only
traffic, stale land between 43 and 52 seconds over a silent
transport, that socket closed, no open from a late frame
on it, and stale, close, disconnected, reconnecting,
reconnected with the subscription replayed on the successor.
The dashboard status is shown on disconnected and cleared
on open or reconnected. It also proves
that subscribe and resubscribe from a stale listener survive
on the successor. Input retained by a stale listener stays
locally refused when retried from the reconnected listener,
until replay sends its declaration on the successor. A
subscribe from a reconnected listener is not sent twice by
the later replay pass. When two long-form entries share a
command id, replay sends one attach and allows the sibling's
input only after that attach is sent. Its
listener cases use a fake clock and timers, so they do not
wait 45 real seconds. The stale listener also repeats an
already-standing short-form declaration and the successor
sends it once. Both a fresh deferred declaration and an
already-standing declaration repeated by that listener
refuse immediate input locally, instead of sending it to the
retiring run. A stale-state resubscribe of a named long-form
command replays the requested spelling instead of an attach.
A named resubscribe during the reconnected callback likewise clears
the previous close snapshot and is replayed as the requested declaration.
A replacement withdrawn offline is covered both before and after a server
frame confirms it: an uncertain send reattaches the previous live spelling,
then declares it only if the attach is refused. A confirmed replacement keeps
its displaced spelling retired. An unconfirmed replacement withdrawn on an
open socket also attaches first. The real server holds a different spelling
through reconnect and proves that the attach leaves that run in place. The
driver reports its captured error output when it does not exit successfully.
A declaration staged, withdrawn and revived in that callback sends one
declaration and no leave for an identity the successor never held.
A revived sibling after a shared attach clears its old rejoin mark and is
declared with its own spelling. A second stale resubscribe after an earlier
reconnect clears its old close snapshot, including when explicit retirement
suppresses the old socket's terminal event, and declares the requested
spelling on the successor.
A delayed close event from a retired socket
cannot arm another reconnect after successor construction
fails, and a close-state callback that closes and reconnects
into a constructor failure cannot inherit the old retry.
A synchronous close and reconnect from the open callback also stops replay on
the retired socket and leaves the successor to send the declaration.
An ordinary reconnect attach refusal reaches the handler and does not start a
finished command again. A delayed output frame carrying the prior run id cannot
confirm a redeclared spelling. Refusal routing follows the entry recorded for
the attach, and a restored entry receives both cross-spelling output and its
closing frame after the old close snapshot has been cleared. If the wire frame
uses another still-live spelling, the attached sibling receives it too. Since
attach has no success acknowledgement, only the latest attach attempt for a
socket and id owns a refusal. Withdrawing or freshly declaring the fallback
target invalidates the earlier attach's fallback authority. The real-server
phase sends input from a separate holder after reconnect and checks that both
the holder and the restored handler receive the echo. Driver exceptions print
their stack to stderr and exit unsuccessfully.

=head1 EXPECTED STATE

Red at the item 85 head on the stale and page assertions,
the open control passing; green whole on the implemented
head. The driver block skips, naming node, on a machine
with no node binary. The page assertions pin the issue 547
status surface and recovery wiring while retaining the
absence of the obsolete issue 256 element. The stale cell
was retargeted under issue 549 from next-frame clearing to
the close and reconnect contract, then extended for issue
547's disconnected state before reconnecting.

=cut
