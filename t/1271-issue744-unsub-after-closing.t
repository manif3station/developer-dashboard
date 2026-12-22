# t/1271-issue744-unsub-after-closing.t
#
# Issue 744 pins (t/1271 reserved by Ryan, 20 Dec 2026):
# plain unsubscribe() after a command closing, then
# immediate subscribe() of the same identity, silently lost
# the whole fresh stream. Closing sets serverEnded but live
# stays true; unsubscribe sent the leave anyway and cleared
# serverEnded and the stale shield; the server, which had
# detached and freed the identity, refused the leave
# not-subscribed first and then accepted the fresh
# subscribe; the unshielded refusal cleared live and every
# fresh frame was dropped at deliver(). resubscribe()
# already armed the shield for exactly this; the plain road
# did not. Found by Iris closing 701, build 1451 Windows,
# where the refusal frame itself was unshown in the console.
#
# The driver (t/lib/Local/ws-744-driver.js) runs the served
# library unmodified against a deterministic server model,
# never an assumed frame script: held subscriptions, a
# command closing frees the identity and a collector
# closing does not, an unheld leave draws the server's exact
# not-subscribed refusal, verbs processed in wire order only
# when pumped. Same turn is therefore exact, no sleep, no
# timing window, and either ruled fix passes - no verb for
# an ended entry (no refusal owed, none invented) or the
# stale shield (the refusal recorded in the server log, in
# order, ahead of the fresh frames). The premise cell judges
# that conditional honestly: a leave sent must have drawn
# its refusal before the fresh stream.
#
# Controls: genuine refusal clears liveness two ways (a
# later frame undelivered, a fresh subscribe really resent)
# so a shield-everything or never-clear-live mutant reds by
# name; the fresh subscribe genuinely refused behind the
# stale answer; resubscribe, live unsubscribe, collector
# stop and collector genuine refusal (no stale exception
# may be armed there), delayed subscribe, a different
# identity, double unsubscribe, ended and left, and the
# cross-identity road (a genuine refusal queued ahead of
# the ended leave, which a socket-wide shield swallows). Reconnect
# replay judged, not assumed: replay carries live entries
# only, so the falsely not-live fresh entry was skipped
# whole - pinned as the exact attach form.
#
# Composition named, not absorbed: 728 subscriptions object
# merged before these pins and the chain re-read in it; 547
# in flight on this surface, 549/729/595/752 untouched,
# delta at the gate. Skips never pass: node absence skips by
# name, DD_REQUIRE_NODE bails. Windows and Mac unrun here
# are never passes; 1451 was Windows.

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IPC::Open3 ();
use JSON::PP ();
use Symbol qw(gensym);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Platform qw(command_in_path_direct);
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the 744 cells cannot run, and their skip is not a pass')
  if $ENV{DD_REQUIRE_NODE} && !command_in_path_direct('node');

my $JSON = JSON::PP->new->allow_nonref;
my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $auth  = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user( username => 'ws744', password => 'ws744-password', role => 'helper' );
my $app = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => $config,
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
    prompt   => Developer::Dashboard::Prompt->new(
        paths      => $paths,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
my $response = $app->handle(
    path => '/js/websocket.js', query => '', remote_addr => '127.0.0.1',
    headers => { host => '127.0.0.1:7890' } );
my ( $rstatus, undef, $rbody ) = $response ? @$response : ();
my $served = ( $rstatus // 0 ) == 200 && ( $rbody // '' ) =~ /D2WS/;
ok( $served, 'setup: the bridge library is served at /js/websocket.js' );
my $A = 'ws:cmd:a744:fix744.echo';
my $B = 'ws:cmd:b744:fix744.echo';
my $C = 'ws:collector:c744';
my $D = 'ws:cmd:d744:fix744.echo';
my $CELLS = 20;

SKIP: {
    skip 'the library was not served', $CELLS if !$served;
    my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-744-driver.js' );
    skip 'ws-744-driver.js is not in this tree (tarball shape)', $CELLS if !-f $driver;
    skip 'node is not available on this machine', $CELLS
      if !command_in_path_direct('node');

    my $dir = tempdir( CLEANUP => 1 );
    my $lib = File::Spec->catfile( $dir, 'websocket.js' );
    open my $fh, '>', $lib or die "write $lib: $!";
    print {$fh} $rbody;
    close $fh;
    my $err_fh = gensym;
    my $pid = IPC::Open3::open3( my $in, my $out_fh, $err_fh,
        command_in_path_direct('node'), $driver, $lib );
    close $in;
    my $out = do { local $/; <$out_fh> } // '';
    my $err = do { local $/; <$err_fh> } // '';
    waitpid( $pid, 0 );
    my $status = $?;
    my %obs;
    for my $line ( split /\n/, $out ) {
        next if $line !~ /^OBS (\S+) (\{.*\})$/;
        my $o = eval { $JSON->decode($2) };
        $obs{$1} = $o if $o;
    }
    is( $status, 0, 'driver: exits clean' ) or diag $err;

    # Markers in delivery order, refusals apart: whether the
    # stale refusal reaches the handler is the fix shape's
    # own (the shield delivers it, no verb owes none), never
    # pinned here.
    my $markers = sub {
        my ($got) = @_;
        return [ grep { !/^Subscription refused:/ } @{ $got || [] } ];
    };
    my $ended_ok = sub {
        my ($o) = @_;
        my $p = ( $o || {} )->{pre} || {};
        return $p->{heldBefore} && !$p->{heldAfterClosing};
    };

    my $d = $obs{deciding} || {};
    ok( $ended_ok->($d) && $d->{heldFresh} && $d->{heldSecond},
        'premises: held, command closing delivered and freed it, '
          . 'the server accepted and holds each fresh subscribe' )
      or diag $JSON->encode($d);
    {
        my @verbs = @{ $d->{verbs} || [] };
        my $leave = grep { $_ eq "unsubscribe $A" } @verbs;
        my $refusal =
          "Subscription refused: this connection is not subscribed to '$A'";
        my @at_fresh = @{ $d->{logAtFresh} || [] };
        ok( ( grep { $_ eq $A } @verbs )
              && ( !$leave || ( grep { $_ eq $refusal } @at_fresh ) )
              && ( $leave || !( grep { $_ eq $refusal } @at_fresh ) ),
            'premise in wire order: the fresh verb went out same turn, '
              . 'and a leave sent drew its exact not-subscribed refusal '
              . 'before the fresh stream (no verb, no refusal invented)' )
          or diag $JSON->encode($d);
    }
    is_deeply(
        $markers->( $d->{got} ),
        [ 'first-one', 'closing-one', 'fresh-start-744', 'fresh-mid-744',
          'fresh-terminal-744', 'second-start-744', 'second-terminal-744' ],
        'deciding: unsubscribe after closing then immediate subscribe '
          . 'delivers fresh start, output and terminal whole, and the '
          . 'same cycle again - no silent drop' )
      or diag $JSON->encode($d);

    my $r = $obs{replay} || {};
    ok( $ended_ok->($r) && $r->{heldFresh} && ( $r->{sockets} || 0 ) == 2
          && join( ',', @{ $markers->( $r->{got} ) } )
            eq 'first-replay,closing-replay,fresh-before-drop-744'
          && join( ',', @{ $r->{replay} || [] } )
            eq 'ws:attach:a744:fix744.echo',
        'reconnect replay: the fresh entry stands live, its frame '
          . 'delivered before the drop and exactly its attach form '
          . 'replayed on the successor' )
      or diag $JSON->encode($r);

    my $g = $obs{genuine} || {};
    ok( !$g->{held}
          && join( ',', @{ $markers->( $g->{got} ) } ) eq 'accepted-after-744'
          && join( ',', @{ $g->{resent} || [] } ) eq $A,
        'genuine refusal still clears liveness: later frame '
          . 'undelivered, a fresh subscribe really resent and accepted '
          . '(shield-everything reds here)' )
      or diag $JSON->encode($g);

    my $f = $obs{freshRefused} || {};
    ok( $ended_ok->($f) && !$f->{held}
          && join( ',', @{ $markers->( $f->{got} ) } )
            eq 'first-freshrefused,closing-freshrefused,recovered-744'
          && join( ',', @{ $f->{resent} || [] } ) eq $A,
        'the fresh subscribe genuinely refused behind the stale '
          . 'answer: that refusal is never swallowed, liveness clears '
          . 'and a later subscribe recovers' )
      or diag $JSON->encode($f);

    my $s = $obs{resubscribe} || {};
    ok( $ended_ok->($s) && $s->{held}
          && join( ',', @{ $markers->( $s->{got} ) } )
            eq 'first-resub,closing-resub,resub-start-744,resub-terminal-744',
        'resubscribe control unchanged' )
      or diag $JSON->encode($s);

    my $l = $obs{liveUnsub} || {};
    ok( !$l->{heldAfterLeave} && !( $l->{refusals} // 1 )
          && join( ',', @{ $l->{got} || [] } ) eq 'live-one-744,live-again-744',
        'live unsubscribe unchanged: leave accepted silently, '
          . 'delivery stops, a later subscribe works' )
      or diag $JSON->encode($l);

    my $lr = $obs{liveRefused} || {};
    ok( $lr->{heldBefore} && !$lr->{held}
          && join( ',', @{ $lr->{verbs} || [] } ) eq "unsubscribe $A,$A"
          && join( ',', @{ $lr->{refusals} || [] } )
            eq "Subscription refused: command 'fix744.echo' could not be started"
          && join( ',', @{ $markers->( $lr->{got} ) } )
            eq 'held-live-744,live-recovered-744'
          && join( ',', @{ $lr->{resent} || [] } ) eq $A,
        'no stale exception armed by a live command leave: held, '
          . 'leave accepted silently (the one refusal is the genuine '
          . 'could-not-be-started), later frame undelivered, verb '
          . 'resent exact and recovery delivered '
          . '(shield-on-any-command-unsubscribe reds here)' )
      or diag $JSON->encode($lr);

    my $c = $obs{collector} || {};
    ok( $c->{heldAfterStop} && $c->{heldFresh} && !( $c->{refusals} // 1 )
          && join( ',', @{ $c->{got} || [] } )
            eq 'collector-one-744,collector-stop-744,collector-fresh-744',
        'collector closing untouched: still held, leave accepted, '
          . 'fresh stream delivered, no refusal anywhere' )
      or diag $JSON->encode($c);

    my $cr = $obs{collectorRefused} || {};
    ok( join( ',', @{ $markers->( $cr->{got} ) } ) eq 'collector-stop-744'
          && join( ',', @{ $cr->{resent} || [] } ) eq $C,
        'no stale exception armed by a collector stop: the genuine '
          . 'refusal after it clears liveness whole' )
      or diag $JSON->encode($cr);

    my $y = $obs{delayed} || {};
    ok( $ended_ok->($y) && $y->{held}
          && join( ',', @{ $markers->( $y->{got} ) } )
            eq 'first-delayed,closing-delayed,delayed-fresh-744',
        'delayed subscribe, after the leave was answered, works' )
      or diag $JSON->encode($y);

    my $o = $obs{other} || {};
    ok( $ended_ok->($o) && $o->{heldB}
          && join( ',', @{ $markers->( $o->{gotA} ) } ) eq 'first-other,closing-other'
          && join( ',', @{ $o->{gotB} || [] } ) eq 'other-fresh-744',
        'a different identity subscribed in the same turn is whole' )
      or diag $JSON->encode($o);

    my $b = $obs{double} || {};
    ok( $ended_ok->($b) && $b->{held}
          && join( ',', @{ $markers->( $b->{got} ) } )
            eq 'first-double,closing-double,double-fresh-744',
        'double unsubscribe after closing, then subscribe, delivers '
          . 'the fresh stream' )
      or diag $JSON->encode($b);

    my $x = $obs{left} || {};
    ok( $ended_ok->($x) && !$x->{err}
          && join( ',', @{ $markers->( $x->{got} ) } ) eq 'first-left,closing-left',
        'ended and left, never revived: nothing throws, nothing '
          . 'delivered afterwards' )
      or diag $JSON->encode($x);

    my $k = $obs{crosstalk} || {};
    {
        my @verbs = @{ $k->{verbs} || [] };
        my $leave = grep { $_ eq "unsubscribe $A" } @verbs;
        my $genuine =
          "$B|Subscription refused: command 'fix744.echo' could not be started";
        my $stale =
          "$A|Subscription refused: this connection is not subscribed to '$A'";
        ok( $ended_ok->($k) && $k->{heldA} && !$k->{heldB}
              && join( ',', @verbs )
                eq ( $leave ? "$B,unsubscribe $A,$A" : "$B,$A" )
              && join( "\n", @{ $k->{refusals} || [] } )
                eq ( $leave ? "$genuine\n$stale" : $genuine )
              && join( ',', @{ $markers->( $k->{gotA} ) } )
                eq 'first-cross,closing-cross,cross-fresh-744,cross-terminal-744'
              && join( ',', @{ $markers->( $k->{gotB} ) } )
                eq 'cross-recovered-744'
              && join( ',', @{ $k->{resent} || [] } ) eq $B,
            'cross-identity: B genuinely refused first in wire '
              . 'order (refusal log asserted whole, stale second '
              . 'where a leave went out), B later frame '
              . 'undelivered and verb resent exact, A fresh '
              . 'delivered whole (socket-wide shield reds here)' )
          or diag $JSON->encode($k);
    }

    my $w = $obs{twoEnded} || {};
    {
        my @verbs = @{ $w->{verbs} || [] };
        my $leaveA = grep { $_ eq "unsubscribe $A" } @verbs;
        my $leaveD = grep { $_ eq "unsubscribe $D" } @verbs;
        my @want_verbs = (
            ( $leaveA ? "unsubscribe $A" : () ),
            ( $leaveD ? "unsubscribe $D" : () ), $A, $D );
        my @want_refusals = (
            ( $leaveA ? "$A|Subscription refused: this connection is not subscribed to '$A'" : () ),
            ( $leaveD ? "$D|Subscription refused: this connection is not subscribed to '$D'" : () ) );
        my $pre_ok = sub { my $p = $_[0] || {}; $p->{heldBefore} && !$p->{heldAfterClosing} };
        ok( $pre_ok->( $w->{preA} ) && $pre_ok->( $w->{preD} )
              && $w->{heldA} && $w->{heldD}
              && join( ',', @verbs ) eq join( ',', @want_verbs )
              && join( "\n", @{ $w->{refusals} || [] } ) eq join( "\n", @want_refusals )
              && join( ',', @{ $markers->( $w->{gotA} ) } )
                eq 'first-two-a,closing-two-a,two-a-fresh-744,two-a-terminal-744'
              && join( ',', @{ $markers->( $w->{gotD} ) } )
                eq 'first-two-d,closing-two-d,two-d-fresh-744,two-d-terminal-744',
            'two ended commands, both leaves and fresh subscribes '
              . 'same turn: premises held/ended, refusal log whole '
              . 'either shape (A,D stale in order, or none no-verb), '
              . 'both fresh and terminal delivered '
              . '(single-slot shield reds here)' )
          or diag $JSON->encode($w);
    }
    {
        my $y = $obs{cycle} || {};
        my @verbs = @{ $y->{verbs} || [] };
        my $leave = @verbs && $verbs[0] eq "unsubscribe $A";
        my @want_verbs = $leave
          ? ( "unsubscribe $A", $A, "unsubscribe $A", $A )
          : ( $A, "unsubscribe $A", $A );
        my @want_refusals = $leave
          ? ("Subscription refused: this connection is not subscribed to '$A'")
          : ();
        ok( $ended_ok->($y) && $y->{held}
              && join( ',', @verbs ) eq join( ',', @want_verbs )
              && join( "\n", @{ $y->{refusals} || [] } ) eq join( "\n", @want_refusals )
              && join( ',', @{ $markers->( $y->{got} ) } )
                eq 'first-cycle,closing-cycle,cycle-fresh-744,cycle-terminal-744',
            'second unsubscribe cycle before any answer lands: '
              . 'the armed exception for the first leave stands, '
              . 'refusal log whole either shape, final fresh and '
              . 'terminal delivered' )
          or diag $JSON->encode($y);
    }
    {
        my $z = $obs{cycleRefused} || {};
        my @verbs = @{ $z->{verbs} || [] };
        my $leave = @verbs && $verbs[0] eq "unsubscribe $A";
        my @want_verbs = $leave
          ? ( "unsubscribe $A", $A, "unsubscribe $A", $A )
          : ( $A, "unsubscribe $A", $A );
        my $genuine =
          "Subscription refused: command 'fix744.echo' could not be started";
        my @want_refusals = $leave
          ? ( "Subscription refused: this connection is not subscribed to '$A'",
              $genuine )
          : ($genuine);
        ok( $ended_ok->($z) && !$z->{held}
              && join( ',', @verbs ) eq join( ',', @want_verbs )
              && join( "\n", @{ $z->{refusals} || [] } ) eq join( "\n", @want_refusals )
              && join( ',', @{ $markers->( $z->{got} ) } )
                eq 'first-cyclerefused,closing-cyclerefused,cycle-recovered-744'
              && join( ',', @{ $z->{resent} || [] } ) eq $A,
            'cycle with the final subscribe genuinely refused: '
              . 'first subscribe accepted, held leave silent, '
              . 'refusal log whole either shape (stale then genuine, '
              . 'or genuine alone no-verb), later frame undelivered, '
              . 'verb resent exact and recovery delivered '
              . '(counted shield overcounting the cycle reds here)' )
          or diag $JSON->encode($z);
    }
}

done_testing();

__END__

=head1 NAME

t/1271-issue744-unsub-after-closing.t - issue 744: plain unsubscribe after a command closing never loses the fresh stream

=head1 PURPOSE

Pin that unsubscribe() after a command closing, then
immediate subscribe() of the same identity in the same turn,
delivers the fresh start, output and terminal whole and
again on a second cycle, that the fresh entry stands live
for reconnect replay (its exact attach form), and that no
shield swallows a genuine refusal - plain, behind the stale
answer, after a live held command leave, or after a
collector stop. Resubscribe, live
unsubscribe, collector closing, delayed subscribe, a
different identity, double unsubscribe, ended-and-left
cross-identity (a genuine refusal for another identity
queued ahead of the ended leave - a socket-wide shield
reds there), two ended commands revived in one turn
(a single-slot shield reds there), a second unsubscribe
cycle before any answer lands, and that cycle with its
final subscribe genuinely refused (a shield counting
leaves beyond the ended one reds there) stand as controls.
An intermediate subscribe genuinely refused in the same
turn is the general generation problem, beyond 744 and
not claimed.

=head1 WHY IT EXISTS

Closing set serverEnded with live still true; unsubscribe
sent the leave anyway and cleared the shield, the server
refused the unheld leave first and accepted the fresh
subscribe, and the unshielded refusal cleared live so every
fresh frame dropped silently (Iris, build 1451 Windows,
closing 701; the refusal frame was unshown there, and is
recorded in wire order here).

=head1 WHEN TO USE

Run when the bridge library's unsubscribe, subscribe,
resubscribe, refusal delivery, closing handling or replay
changes.

=head1 HOW TO USE

prove -Ilib t/1271-issue744-unsub-after-closing.t - the
served library runs unmodified in Node against a
deterministic server model, verbs pumped in wire order, no
timing window; without node the driver cells skip by name
and DD_REQUIRE_NODE bails. Excluded from the CPAN
distribution with its driver.

=head1 WHAT USES IT

Nothing in the product. It is a test.

=head1 EXAMPLES

A command closes, the page unsubscribes and subscribes the
same identity before any answer arrives, and the fresh
start and terminal are delivered; a genuinely refused
subscribe still clears liveness and must be resent.

=head1 EXPECTED STATE

On master 451ed43bf9ec the deciding, replay, double,
cross-identity and two-ended cells red for the reasons named in
the file head; premises
and controls green. Either ruled fix - no verb for an ended
entry, or the stale-refusal shield - passes whole, and a
never-clear-live mutant reds the genuine cells. Windows and
Mac unrun locally are never passes.

=cut
