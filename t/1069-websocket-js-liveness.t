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
# clearing the mark - that contract is gone. The
# dashboard page originally reflected the state in its indicators area through a dedicated element;
# issue 256 took that element and its wiring out of the
# shared header, and the page assertions below are re-pinned
# to the label's absence. Issue 547 stands beside 256, not
# over it (Ryan ruling, 20 Dec 2026): the bridge-disconnected
# surface outside the indicators area and the 256 label
# removal both hold. Cells 2 and 4 are unchanged; cell 3 is
# amended narrowly to exactly one bridge-disconnected onstate
# wiring, no bridge state in the indicators area, a second or
# indicators wiring red by name. The exact state vocabulary
# includes disconnected where completeClose publishes it.
# The library half stands as pinned.
#
# COVERED ELSEWHERE, NEVER DUPLICATED HERE: the delay census
# 1/2/4/8/16/30/30 by timer capture, first step one second,
# reset on open, error+close one timer one step, the surface
# shown on a failed socket and cleared by a first open in the
# real DOM, late handlers and the closed dispatches - t/1174.
# The watchdog five second bound, 4001/4002 replay rules and
# explicit close staying closed on the wire - t/1177. The 728
# null-prototype dictionaries - t/1261. This file adds only
# the seams: stale, watchdog and loud closes into the
# backoff, and the surface cleared by reconnected and closed
# with no resurrection.
#
# NAMED LIMIT, NOT PINNED: the server stamps last_sent_at
# with integer time() judged against a HiRes now, so a
# heartbeat can fire under one second early, never late.
# No sub-second heartbeat timing is pinned anywhere here.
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
# and recovery only as stale, close, disconnected,
# reconnecting, reconnected with the subscription replayed.
#
# EXPECTED STATE: Red at the item 85 head: the library has
# no stale state and the page no state element, so the stale
# and page assertions fail while the open control passes. On
# the implemented head every assertion passes. On a machine
# with no node binary the driver block skips, naming node.
# Under issue 256 the page assertions invert: they pass only
# while the header carries no connection state element.

use Capture::Tiny qw(capture);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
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

my $JSON = JSON::PP->new->allow_nonref;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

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

# The dashboard reflection, as re-pinned under issue 256:
# the shared header no longer carries a connection state
# element and the page wires no bridge state into its
# indicators area. The library's own state marking below is
# unchanged; only the page's reflection of it was taken out.
my $page_response = $app->handle(
    path => '/', query => '', remote_addr => '127.0.0.1',
    headers => { host => '127.0.0.1:7890' } );
my ( $pstatus, undef, $pbody ) = $page_response ? @$page_response : ();
my $page = ( $pstatus // 0 ) == 200 ? ( $pbody // '' ) : '';
ok( $page !~ /id="status-ws-state"/, 'dashboard: the indicators area carries no connection state element (issue 256)' );
{
    # Cell 3, amended narrowly (Ryan ruling, 20 Dec 2026).
    # The indicators area is the div standing around
    # status-on-top, cut out by balancing its divs; the
    # wiring is each D2WS.onstate call, cut out by balancing
    # its parentheses. Every fault is named, so a second
    # wiring or an indicators wiring reds by name, never as
    # a bare mismatch.
    my @faults;
    my $anchor = index( $page, 'id="status-on-top"' );
    my $area   = '';
    if ( $anchor < 0 ) { push @faults, 'indicators area absent' }
    else {
        my $start = rindex( substr( $page, 0, $anchor ), '<div' );
        my $rest  = substr( $page, $start );
        my $depth = 0;
        while ( $rest =~ m{(<div\b[^>]*>|</div>)}g ) {
            $depth += substr( $1, 1, 1 ) eq '/' ? -1 : 1;
            if ( $depth == 0 ) { $area = substr( $rest, 0, pos($rest) ); last }
        }
        push @faults, 'indicators area unclosed' if $area eq '';
    }
    push @faults, 'bridge state inside the indicators area'
      if $area =~ /bridge-disconnected|status-ws-state|D2WS\.onstate/;
    my @wirings;
    my $from = 0;
    while ( ( my $at = index( $page, 'D2WS.onstate(', $from ) ) >= 0 ) {
        my $i = index( $page, '(', $at );
        my ( $depth, $quote ) = ( 0, '' );
        for ( ; $i < length $page ; $i++ ) {
            my $ch = substr( $page, $i, 1 );
            if ($quote) {
                if ( $ch eq '\\' ) { $i++ }
                elsif ( $ch eq $quote ) { $quote = '' }
                next;
            }
            if ( $ch =~ /['"`]/ ) { $quote = $ch; next }
            if ( $ch eq '(' ) { $depth++ }
            elsif ( $ch eq ')' && --$depth == 0 ) { $i++; last }
        }
        push @wirings, substr( $page, $at, $i - $at );
        $from = $i;
    }
    push @faults, 'no bridge-disconnected onstate wiring' if !@wirings;
    push @faults, 'second onstate wiring (' . scalar(@wirings) . ' wirings)'
      if @wirings > 1;
    for my $wiring (@wirings) {
        push @faults, 'onstate wiring does not address bridge-disconnected'
          if $wiring !~ /bridge-disconnected/;
        push @faults, 'indicators wiring in onstate'
          if $wiring =~ /status-on-top|status-server|status-datetime|status-ws-state/;
    }
    my @surfaces = $page =~ /id="bridge-disconnected"/g;
    push @faults, 'bridge-disconnected elements: ' . scalar(@surfaces)
      if @surfaces != 1;
    ok( !@faults,
        'dashboard: no bridge state in the indicators area, exactly one bridge-disconnected onstate wiring (issues 256 and 547)' )
      or diag 'cell 3 faults: ' . join( '; ', @faults );
}
ok( $page !~ /status-ws-state/,
    'dashboard: no part of the page addresses a connection state element (issue 256)' );

SKIP: {
    skip 'the library was not served, so the driver cannot run', 17 if !$served;
    BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');
    skip 'node is not available on this machine', 17 if !command_in_path('node');
    skip 'timeout is not available on this machine', 17 if !command_in_path('timeout');
    skip 'this perl is built without interpreter threads', 17 if !$Config::Config{useithreads};

    my $dir = tempdir( CLEANUP => 1 );
    _write( File::Spec->catfile( $dir, 'websocket.js' ), $rbody );
    my $pagefile = File::Spec->catfile( $dir, 'page.html' );
    _write( $pagefile, $page );
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 300 );
    $server->start;
    my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-liveness-driver.js' );
    my $libfile = File::Spec->catfile( $dir, 'websocket.js' );
    my ($out) = capture {
        system( 'timeout', '150', 'node', $driver, "ws://127.0.0.1:$port/ws", $libfile, $cookie, $pagefile );
    };
    $server->stop;

    my %obs;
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
    # Exact, never a subset (issues 549 and 547): a close,
    # a reconnect or a spurious disconnected on a healthy
    # socket all red here by the state that appeared.
    is_deeply( $pa->{states}, ['open'],
        'liveness: the healthy heartbeat-only socket publishes open alone, no close, reconnect or spurious disconnected (issues 549 and 547)' )
        or diag 'phase A states: ' . join( ',', @{ $pa->{states} || [] } );
    cmp_ok( $pa->{pingsAnswered} // 0, '>=', 1,
        'liveness: the server protocol ping really arrived and was ponged (issue 549)' );
    my $pb = $obs{phaseB} || {};
    ok( ( $pb->{staleAt} // -1 ) >= 43 && ( $pb->{staleAt} // 999 ) <= 52,
        'stale: 45 seconds of silence marks the connection stale' );
    ok( $pb->{subscribedBefore} && $pb->{staleSocketClosed},
        'stale: the socket a subscription stood on is closed, never left permanent (issue 549)' );
    ok( defined $pb->{openAfterLateFrame} && !$pb->{openAfterLateFrame},
        'stale: a frame arriving late on the stale socket publishes no open' );
    # The true vocabulary in exact order, from the driver:
    # completeClose publishes disconnected between close and
    # reconnecting (issue 547). Never a subset - a dropped
    # or renamed reconnecting, or a missing disconnected,
    # reds by name.
    is_deeply( $pb->{states}, [qw(open stale close disconnected reconnecting reconnected)],
        'stale: recovery is the reconnect alone, exact states in exact order (issues 549 and 547)' )
        or diag 'phase B states: ' . join( ',', @{ $pb->{states} || [] } );
    ok( $pb->{newSocket} && $pb->{replayed},
        'stale: the successor socket replays the standing subscription' );
    my $pc = $obs{phaseC} || {};
    ok( !$pc->{heartbeatDelivered} && $pc->{liveAfterHeartbeat},
        'liveness identity: a heartbeat envelope is consumed as a beat only - not delivered, and the subscription stays live' );
    ok( $pc->{refusalDelivered} && $pc->{notLiveAfterRefusal},
        'liveness identity: a refusal envelope is delivered to its handler and marks the subscription not-live' );

    # Phase D, captured timers: delays are the armed delays
    # themselves, no sleep and no jitter margin anywhere.
    my $pd = $obs{phaseD} || {};
    my $ds = $pd->{stale} || {};
    ok( "@{ $ds->{armed} || [] }" eq '1000' && "@{ $ds->{next} || [] }" eq '2000',
        'backoff seam: the 45 second stale close arms one timer at step one, and the next failure takes one step (issues 549 and 547)' )
        or diag 'stale phase D: ' . $JSON->encode($ds);
    my $dw = $pd->{watch} || {};
    ok( "@{ $dw->{watchdog} || [] }" eq '5000'
          && "@{ $dw->{armed} || [] }" eq '1000'
          && "@{ $dw->{afterLate} || [] }" eq '1000'
          && $dw->{lateQuiet}
          && "@{ $dw->{next} || [] }" eq '2000',
        'backoff seam: a watchdog-completed close arms one timer and takes one step, the late close event arms and publishes nothing' )
        or diag 'watchdog phase D: ' . $JSON->encode($dw);
    for my $loud ( [ c4001 => '4001 d2-liveness' ], [ c4002 => '4002 d2-overflow' ] ) {
        my $cell = $pd->{ $loud->[0] } || {};
        ok( "@{ $cell->{armed} || [] }" eq '1000'
              && "@{ $cell->{next} || [] }" eq '2000'
              && join( ',', @{ $cell->{states} || [] } )
                 eq 'open,close,disconnected,reconnecting,close,disconnected,reconnecting',
            "backoff seam: a $loud->[1] close goes through the backoff, one timer at step one then one step, exact states" )
            or diag "$loud->[1] phase D: " . $JSON->encode($cell);
    }
    my $sf = $pd->{surface} || {};
    ok( $sf->{hiddenAtLoad} && $sf->{hiddenHealthy} && $sf->{shownDown}
          && $sf->{hiddenReconnected},
        'surface: bridge-disconnected is hidden healthy, shown down, and cleared by reconnected (issue 547)' )
        or diag 'surface phase D: ' . $JSON->encode($sf);
    ok( $sf->{shownAgain} && $sf->{hiddenClosed} && $sf->{hiddenAfterLate}
          && ( $sf->{timersAfterClose} // -1 ) == 0
          && ( $sf->{socketsAfterLate} // -1 ) == ( $sf->{socketsDown} // -2 ),
        'surface: an explicit close clears it and no late event resurrects it, no timer, no successor (issue 547)' )
        or diag 'surface phase D: ' . $JSON->encode($sf);
}

done_testing();

__END__

=head1 NAME

websocket-js-liveness - item 87 acceptance pins, client half: the stale threshold and dashboard reflection

=head1 PURPOSE

Pin the library's stale marking (onstate after 45 seconds
of silence, the stale socket closed in the same tick since
issue 549, a late frame on it resurrecting nothing, and
recovery by reconnect alone with subscriptions replayed)
and, since issue 256
removed the dashboard page's reflection of it, the absence
of any connection state element or state wiring from the
shared header.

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

The item 87 TDD branch and the AMD64 proof over it. The
wire half is pinned in t/1068.

=head1 EXAMPLES

The driver sees open and never stale over heartbeat-only
traffic, stale land between 43 and 52 seconds over a silent
transport, that socket closed, no open from a late frame
on it, and stale, close, disconnected, reconnecting,
reconnected with
the subscription replayed on the successor.

=head1 EXPECTED STATE

Red at the item 85 head on the stale and page assertions,
the open control passing; green whole on the implemented
head. The driver block skips, naming node, on a machine
with no node binary. The page assertions were re-pinned
under issue 256: they now hold the label's absence. The
stale cell was retargeted under issue 549: it once pinned
the next frame clearing the mark, and now holds the close
and the reconnect that replaced that contract.

=cut
