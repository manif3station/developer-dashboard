use strict;
use warnings;

# NAME: websocket-typed-frames - issue 389 acceptance pins:
# protocol signals are typed in the envelope, never read off
# payload text, at both ends of the bridge.
#
# PURPOSE: Pin the distinction the text protocol cannot make.
# The server envelope gains a structural kind, set at every
# emission site: an output frame carries kind "output", a
# refusal frame carries kind "refusal" with refusal_kind
# "subscription" or "send", and the run-closing frame carries
# kind "closing". The bridge client's route() classifies on
# that field only: output is delivered untouched whatever its
# text says, a send refusal is delivered to the identity's
# handlers without marking the subscription not live (a
# subscription refusal still does), and a closing frame is
# delivered to the identity's handlers with the envelope as
# the frame's json, exactly as a refusal is delivered today,
# so a consumer settles on the field and never on the text.
#
# WHY IT EXISTS: On master the envelope is { identity,
# payload } only, and route() classifies a string payload by
# /^(Subscription|Send) refused:/ - so a command whose genuine
# output begins with a refusal prefix is misread as a refusal
# (and marks its subscription not live, dropping everything
# after it), a send refusal for a live command is read as a
# subscription refusal, and the closing line
# "Command '<command>' finished - stream ended" travels as a
# plain string payload indistinguishable from an output line
# carrying the same text, so any consumer matching the text
# settles the run on the command's own output.
#
# WHEN TO USE: Run when the WebSocket envelope shape, the
# refusal paths, the producer finalise, or the bridge routing
# changes.
#
# HOW TO USE: prove -Ilib t/1134-websocket-typed-frames.t
#
# WHAT USES IT: The issue 389 TDD branch. Neighbours: t/1065
# (envelope, server half), t/1066 (routing, client half),
# t/1061 and t/1062 (send), t/1058, t/1059, t/1060, t/15.
#
# EXAMPLES: The ws389.tricky command prints, in order, a line
# beginning "Subscription refused:", a line beginning
# "Send refused:", the exact genuine closing text as a
# mid-output line, and a plain trailing line, then exits so
# the genuine closing frame follows. The ws389.holder command
# prints one ready line and then runs without reading input,
# so one over-bound send draws the queue-full send refusal.
# The client half drives the served websocket.js in Node over
# a fake transport that feeds crafted envelopes straight to
# route(); the driver stands at
# t/lib/Local/ws-typed-frames-driver.js.
#
# EXPECTED STATE: Red at master 3f72095e on every kind
# assertion: the envelope has no kind field, route() drops
# the tricky output after its first line, and a send refusal
# kills the holder subscription's liveness in the client.
# The text, identity, delivery and genuine-refusal controls
# pass at master. On the implemented head every assertion
# passes. On a machine with no node binary the client block
# skips, naming node.
#
# Phase D (added on the PR 398 CodeRabbit Minor, staged and
# accepted): at the implementation head fe997c08 the restart
# assertion is red - an ended-command send refusal leaves
# the client subscription marked live, the resubscribe's
# leading unsubscribe draws a subscription refusal, and
# that refusal clears liveness after re-subscription, so
# the restarted command's output is discarded. The fix head
# turns phase D green without moving phase B.
#
# Phases E and F (added on the PR 398 CodeRabbit comment
# 4912482738, staged and accepted): at the restart-fix head
# c95d5606 the stale-unsubscribe marker is a bare flag, so
# a genuine subscription refusal after a silently accepted
# unsubscribe (phase E), or after a resubscribe that sent
# nothing because the socket was down (phase F), is
# delivered without clearing liveness, and a later
# subscribe() sends nothing. Both liveness assertions are
# red at c95d5606; the corrected fix, which ties the stale
# exception to an unsubscribe actually sent and refused,
# turns them green with phases B and D unmoved.
#
# Phase G (added on the PR 398 CodeRabbit comment
# 7699783474, staged and adjudicated in): a stopped
# collector's closing frame is not an ending - the server
# keeps that subscription held, so a resubscribe's
# unsubscribe is accepted silently and the genuine
# refusal behind it must clear liveness. The corrected
# fix at a16a4116 marks any closing frame server-ended,
# so phase G's liveness assertion is red at a16a4116; the
# next fix distinguishes the two closing meanings.
#
# Phases H and I (added on the architecture review
# 6331444379, both staged and adjudicated in): H, the
# socket-loss shape - a resubscribe arms the stale
# exception and the socket drops before the expected
# refusal arrives; the marker and the ended state must
# not survive into the new connection, where a genuine
# refusal must clear liveness. I, the queue-full replay
# shape - a preserved subscription's reconnect replay
# must attach to the standing run without reasserting
# its original arguments. Both liveness and replay
# assertions are red at d8537855. Phase I also reads the
# positive property: a second subscriber's run under
# different arguments is staged in a driver model of the
# server's replacement rule, and its survival across the
# replay is asserted, not only the absence of the old
# arguments. The property pinned is joins-on-observed-
# spelling: the replacement happens while this page is
# connected and the new spelling is fed to it on the
# wire before the drop, so a replay of the last observed
# spelling joins the standing run. A replacement inside
# the disconnect window is not staged and not demanded:
# its spelling is unobservable from the client, and
# safety there would need a server-recognised
# attach-only form that the grammar does not have. Under
# the modelled rule a bare replay (empty arguments) also
# displaces an argument-carrying standing run, so the
# absence-only fix at 2d6df655 leaves the survival
# assertion red.
#
# Phase J (added on the CodeRabbit review 6332656070,
# staged and adjudicated in): after a replacement is
# observed on the wire, a send refusal arrives under the
# superseded spelling. route() at ca9441af records every
# routed frame's identity as the subscription's spelling
# before the kind branch, refusals included, so the
# refusal moves the recorded spelling back and the
# reconnect replay sends the superseded spelling. The
# phase J pin is red at ca9441af on its replay
# assertion; the fix records spellings only from frames
# that evidence a standing run.

use Capture::Tiny qw(capture);
use File::Path qw(make_path);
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

$SIG{PIPE} = 'IGNORE';

my $JSON = JSON::PP->new->allow_nonref;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh;
}

my $CLOSING = q{Command 'ws389.tricky' finished - stream ended};

my $skill_dir = $paths->skill_root('ws389');
make_path( File::Spec->catdir( $skill_dir, 'cli' ) );
_write( File::Spec->catfile( $skill_dir, 'SKILL.md' ), "# ws389\n" );
_write( File::Spec->catfile( $skill_dir, 'cli', 'tricky' ),
        "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n"
      . "print \"Subscription refused: just output, not a refusal\\n\";\n"
      . "print \"Send refused: just output, not a refusal\\n\";\n"
      . "print \"Command 'ws389.tricky' finished - stream ended\\n\";\n"
      . "print \"trailing plain line after the marker\\n\";\n"
      . "select(undef, undef, undef, 1.0);\n" );
chmod 0755, File::Spec->catfile( $skill_dir, 'cli', 'tricky' );
_write( File::Spec->catfile( $skill_dir, 'cli', 'holder' ),
        "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n"
      . "print \"holder ready\\n\";\n"
      . "while (1) { select(undef, undef, undef, 0.5); }\n" );
chmod 0755, File::Spec->catfile( $skill_dir, 'cli', 'holder' );

my $COOKIE;
{
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 30 );

sub conn {
    my (%opts) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, %opts );
    return $sock;
}

sub collect_frames {
    my ( $sock, $seconds ) = @_;
    my @frames;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        next if !defined $opcode || $opcode != 1;
        push @frames, $payload;
    }
    return \@frames;
}

sub envelope {
    my ($frame) = @_;
    my $obj = eval { $JSON->decode($frame) };
    return undef if !$obj || ref $obj ne 'HASH';
    return undef if !defined $obj->{identity} || !exists $obj->{payload};
    return $obj;
}

my $TRICKY = 'ws:cmd@ws389.tricky';
my $HOLDER = 'ws:cmd@ws389.holder';

# The server half needs interpreter threads: WebSocket::start
# launches its serve loop through GoRoutine, which dies on a
# threadless perl (the Mac leg, build 1095). The client half
# below is Node over a fake transport and needs no threads,
# so only these 17 cells skip here.
SKIP: {
    skip 'this perl is built without interpreter threads, so the WebSocket server half is not judged here', 17
      if !$Config::Config{useithreads};
    my $started     = eval { $server->start; 1 };
    my $start_error = $@;
    ok( $started, 'setup: the WebSocket server starts' );
    diag "WebSocket server start failed: $start_error" if !$started;
    skip 'the WebSocket server did not start, so its wire cells cannot run', 16 if !$started;

# Server half, phase 1: the tricky command's output frames
# and its genuine closing frame, on the raw wire.
{
    my $c = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $c, $TRICKY );
    my $frames = collect_frames( $c, 8 );
    my @env = grep { defined } map { envelope($_) } @$frames;
    my @mine = grep { $_->{identity} eq $TRICKY } @env;
    my @payloads = map { $_->{payload} } @mine;
    ok( @payloads >= 5, 'tricky: the four output lines and the closing frame all arrive' );
    is( $payloads[0], 'Subscription refused: just output, not a refusal',
        'tricky: the first output line arrives whole, as text' );
    is( $mine[0]{kind}, 'output',
        'tricky: a line beginning with a refusal prefix carries the output kind' );
    is( $mine[1]{kind}, 'output',
        'tricky: a line beginning with the send prefix carries the output kind' );
    is( $payloads[2], $CLOSING,
        'tricky: the mid-output closing text arrives whole, as text' );
    is( $mine[2]{kind}, 'output',
        'tricky: the mid-output closing text carries the output kind, not the closing kind' );
    is( $payloads[3], 'trailing plain line after the marker',
        'tricky: output after the marker line still arrives' );
    is( $payloads[-1], $CLOSING,
        'tricky: the genuine closing frame is the last frame, with the closing text' );
    is( $mine[-1]{kind}, 'closing',
        'tricky: the genuine closing frame carries the closing kind' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

# Server half, phase 2: a genuine subscription refusal is
# typed as one.
{
    my $c = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $c, 'ws:cmd@ws389.nope' );
    my $frames = collect_frames( $c, 4 );
    my @env = grep { defined } map { envelope($_) } @$frames;
    my ($refusal) = grep { !ref $_->{payload} && $_->{payload} =~ /^Subscription refused:/ } @env;
    ok( $refusal && $refusal->{payload} =~ /unknown command/,
        'refusal: a genuine subscription refusal arrives, naming its cause' );
    is( $refusal ? $refusal->{kind} : undef, 'refusal',
        'refusal: the subscription refusal carries the refusal kind' );
    is( $refusal ? $refusal->{refusal_kind} : undef, 'subscription',
        'refusal: the subscription refusal is marked as a subscription refusal' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

# Server half, phase 3: a genuine send refusal (one payload
# over the 64 KiB input bound, refused whole) is typed as a
# send refusal, distinct from a subscription refusal.
{
    my $c = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $c, $HOLDER );
    my $first = collect_frames( $c, 4 );
    my @first_env = grep { defined } map { envelope($_) } @$first;
    ok( ( grep { !ref $_->{payload} && $_->{payload} eq 'holder ready' } @first_env ) >= 1,
        'send: the holder command streams its ready line (control)' );
    Local::WebSocketProbe::ws_send_text( $c, "send $HOLDER " . ( 'x' x 70000 ) );
    my $frames = collect_frames( $c, 4 );
    my @env = grep { defined } map { envelope($_) } @$frames;
    my ($refusal) = grep { !ref $_->{payload} && $_->{payload} =~ /^Send refused:/ } @env;
    ok( $refusal ? 1 : 0, 'send: the over-bound send draws a send refusal frame' );
    is( $refusal ? $refusal->{kind} : undef, 'refusal',
        'send: the send refusal carries the refusal kind' );
    is( $refusal ? $refusal->{refusal_kind} : undef, 'send',
        'send: the send refusal is marked as a send refusal, not a subscription refusal' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

}

# Client half: the served bridge in Node over a fake
# transport that feeds crafted envelopes to route().
my $pages = Developer::Dashboard::PageStore->new( paths => $paths );
my $app   = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( paths => $paths, files => $files ),
    config   => $config,
    pages    => $pages,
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


SKIP: {
    skip 'the library was not served, so the driver cannot run', 91 if !$served;
    skip 'node is not available on this machine', 91 if !command_in_path('node');
    skip 'timeout is not available on this machine', 91 if !command_in_path('timeout');

    my $dir = tempdir( CLEANUP => 1 );
    _write( File::Spec->catfile( $dir, 'websocket.js' ), $rbody );
    my $driver_file = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-typed-frames-driver.js' );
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
    my $pa = $obs{phaseA} || {};
    is( $pa->{count}, 5,
        'client output: all four tricky lines and the closing frame reach the handler - none is eaten as a refusal' );
    is( $pa->{lastKind}, 'closing',
        'client output: the genuine closing frame reaches the handler marked as closing, on its field' );
    my $pb = $obs{phaseB} || {};
    is( $pb->{count}, 3,
        'client send refusal: output after a send refusal still arrives - the subscription stayed live' );
    is( $pb->{refusalKind}, 'send',
        'client send refusal: the refusal reaches the handler marked as a send refusal' );
    my $pc = $obs{phaseC} || {};
    is( $pc->{count}, 1,
        'client subscription refusal: a frame after a genuine subscription refusal is not delivered - the subscription is not live' );
    is( $pc->{kind}, 'refusal',
        'client subscription refusal: the refusal reaches the handler marked as a refusal, on its field' );
    is( $pc->{refusalKind}, 'subscription',
        'client subscription refusal: the refusal is marked as a subscription refusal' );
    my $pd = $obs{phaseD} || {};
    ok( ( $pd->{raws} && $pd->{raws}[0] eq 'first run line' && ( $pd->{count} // 0 ) >= 3 ),
        'client restart: the first run line, the closing frame and the ended send refusal reach the handler before the restart' );
    ok( $pd->{restartedDelivered},
        'client restart: output of the restarted command reaches the handler after an ended-command send refusal and a resubscribe - the unsubscribe refusal does not swallow it' );
    my $pe = $obs{phaseE} || {};
    ok( $pe->{refusalDelivered},
        'client genuine refusal, silent unsubscribe: the session refusal reaches the handler' );
    ok( $pe->{livenessCleared},
        'client genuine refusal, silent unsubscribe: the refusal clears liveness - a later subscribe re-sends the subscription' );
    my $pf = $obs{phaseF} || {};
    ok( $pf->{refusalDelivered},
        'client genuine refusal, socket down: the session refusal reaches the handler on the new socket' );
    ok( $pf->{livenessCleared},
        'client genuine refusal, socket down: the refusal clears liveness even though the resubscribe sent no unsubscribe - a later subscribe re-sends the subscription' );
    my $pg = $obs{phaseG} || {};
    ok( $pg->{refusalDelivered},
        'client genuine refusal, stopped collector: the session refusal reaches the handler' );
    ok( $pg->{livenessCleared},
        'client genuine refusal, stopped collector: the refusal clears liveness - a collector closing frame leaves the subscription held server-side, so no stale exception stands against it' );
    my $ph = $obs{phaseH} || {};
    ok( $ph->{refusalDelivered},
        'client genuine refusal, socket lost: the session refusal reaches the handler on the new connection' );
    ok( $ph->{livenessCleared},
        'client genuine refusal, socket lost: the refusal clears liveness - the stale marker and the ended state belong to the connection that armed them and do not survive its loss' );
    my $pi = $obs{phaseI} || {};
    ok( $pi->{sendRefusalDelivered},
        'client replay, queue full: the send refusal reaches the handler and the subscription stands preserved' );
    ok( !$pi->{reassertsOriginalArgs},
        'client replay, queue full: the reconnect replay attaches to the standing run without reasserting the original arguments, so it cannot replace a newer run' );
    ok( $pi->{standingRunSurvives},
        'client replay, queue full: the standing run under different arguments, observed on the wire before the drop, survives the replay undisplaced (read against a driver model of the server replacement rule in WebSocket.pm _replace_id_run, under which a bare replay carrying empty arguments also displaces)' );
    ok( $pi->{attachSent} && !$pi->{cmdSpellingSent},
        'client replay, queue full: the rejoin is the attach form for the id - the observed spelling is a witness to what stood before the drop, never to what stands after it, so the replay sends no command spelling for the id (issue 437, restaged on the hostile read)' );
    my $pj = $obs{phaseJ} || {};
    ok( $pj->{sendRefusalDelivered},
        'client refusal spelling: the send refusal under the superseded spelling reaches the handler' );
    ok( $pj->{attachSent},
        'client refusal spelling: the reconnect rejoins the id by the attach form - a refusal under the superseded spelling moves nothing (issue 437, restaged on the hostile read)' );
    ok( !$pj->{standingSpellingSent} && !$pj->{supersededSpellingSent},
        'client refusal spelling: the replay sends neither the standing nor the superseded spelling for the id' );
    my $pk = $obs{phaseK} || {};
    ok( $pk->{betaGotOrdinary} && $pk->{betaGotClosingText},
        'client declaration completion, premise: the standing replacement receives its ordinary output and its closing-text output alike, both as output' );
    ok( $pk->{controlVerbs} && !@{ $pk->{controlVerbs} },
        'client declaration completion, premise: ordinary output leaves the standing declaration in place - resubscribing the superseded entry sends nothing' );
    ok( $pk->{stagedVerbs} && !@{ $pk->{stagedVerbs} },
        'client declaration completion: an output frame carrying the closing text does not complete the standing declaration - the superseded entry still sends nothing on resubscribe' );
    my $pl = $obs{phaseL} || {};
    ok( $pl->{premiseDelivered},
        'client short-form exactness, premise: an output frame addressed to the held argument spelling is delivered to its handler' );
    ok( !$pl->{betaOutputAtAlpha},
        'client short-form exactness: an output frame addressed to a different argument variant is not delivered to the held variant - argument-specific short-form identities do not merge' );
    ok( !$pl->{betaRefusalAtAlpha},
        'client short-form exactness: a subscription refusal addressed to a different argument variant does not reach the held variant' );
    ok( $pl->{alphaAfterRefusal},
        'client short-form exactness: the held variant stays live after the other variant refusal - its own output still arrives' );
    ok( $pl->{namedFallbackDelivered},
        'client short-form exactness, control: a named identity keeps its replacement fallback - a frame under the spelling the named run was replaced by still resolves to the held key' );
    my $pm = $obs{phaseM} || {};
    ok( ( $pm->{controlResolved} // '' ) eq 'control genuine line' && !$pm->{controlRejected},
        'client shield buffer, control (issue 545): a typed send refusal answers an input, not the call - with no shield the call completes with its output and the refusal text nowhere in it' );
    ok( ( $pm->{stagedResolved} // '' ) eq 'staged genuine line' && !$pm->{stagedRejected},
        'client shield buffer (issue 545, PR 558 review 6399668608): a send denial buffered behind an unresolved stale leave keeps its subtype - on closing the call returns its completed output, never rejects as refused and never carries the refusal text' );
    ok( ( $pm->{preserveResolved} // '' ) =~ /buffered genuine line/,
        'client shield buffer, preservation: an ordinary output line held in the same buffer still flushes ahead of the closing and the call resolves with it' );
    my $pn = $obs{phaseN} || {};
    ok( ( $pn->{firstResolved} // '' ) eq 'shared staged line' && ( $pn->{secondResolved} // '' ) eq 'shared staged line' && !$pn->{firstRejected} && !$pn->{secondRejected},
        'client shield holders (issue 545): two calls sharing one inherited shield both survive a buffered send denial - every holder is notified and both return the completed output' );
    ok( ( $pn->{preserveFirst} // '' ) =~ /shared genuine line/ && ( $pn->{preserveSecond} // '' ) =~ /shared genuine line/,
        'client shield holders, preservation: two calls sharing the shield are both flushed - a genuine line buffered by both resolves both calls with it' );
    my $po = $obs{phaseO} || {};
    ok( $po->{attachSent},
        'client attach replay: the reconnect replay sends the attach form for the id, claiming no arguments' );
    ok( !$po->{cmdSpellingSent},
        'client attach replay: the replay sends no command spelling for the id - no held or observed spelling is reasserted' );
    ok( $po->{standingRunSurvives},
        'client attach replay: the run replaced inside the window by another actor survives the replay undisplaced (read against the driver model of the server replacement rule, under which the attach form joins and only a command spelling with differing arguments displaces)' );
    ok( $po->{betaDelivered},
        'client attach replay: output of the run that stands reaches the handler after the attach - the subscription is carried onto the standing run' );
    my $pp = $obs{phaseP} || {};
    ok( $pp->{refusalDelivered},
        'client refused attach: the typed refusal of the attach reaches the handler' );
    ok( !$pp->{resentAfterRefusal},
        'client refused attach: the refusal marks the subscription not live - the next reconnect sends nothing for the id' );
    my $pq = $obs{phaseQ} || {};
    ok( $pq->{attachSent} && $pq->{attachBeforeBeta},
        'client in-window replacement: on reconnect the attach for the id goes first and the replacement follows as its own explicit subscribe - the replay never carries the replacement' );
    ok( !$pq->{alphaSpellingSent},
        'client in-window replacement: the superseded spelling is not reasserted on the reconnect' );
    my $pr = $obs{phaseR} || {};
    ok( $pr->{attachSent} && !$pr->{cmdSpellingSent},
        'client observed rejoin, quiet window: a replacement observed before the drop still rejoins by the attach form - the observed spelling is never sent' );
    ok( $pr->{standingRunSurvives},
        'client observed rejoin, quiet window: the observed standing run survives the rejoin undisplaced' );
    my $ps = $obs{phaseS} || {};
    ok( $ps->{attachSent} && !$ps->{cmdSpellingSent},
        'client observed rejoin, replaced in window: the rejoin is the attach form, not the observed spelling the window has already superseded' );
    ok( $ps->{standingRunSurvives},
        'client observed rejoin, replaced in window: the run that stands after the window survives the rejoin undisplaced - the hostile read staged form of the ticket harm, now pinned' );
    my $pt = $obs{phaseT} || {};
    ok( $pt->{rejoinAttachOnly} && $pt->{leaveWentOut},
        'client dedup leave, premise: two spellings of one id stood at the drop, the rejoin sent the one attach, and the deduplicated entry leave goes out' );
    ok( !$pt->{resentAfterWithdrawal},
        'client dedup leave, ruled shape: the deduplicated entry was never transmitted on this socket, and its leave detaches the connection single hold on the id - the withdrawal ends the liveness of the id other held entries without the displaced mark, so a reconnect after it sends nothing for the id' );
    ok( $pt->{resubSpellingOnly} && $pt->{alphaOutputDelivered},
        'client dedup leave, ruled shape: the sibling resubscribe afterwards is a clean revival - its spelling only, no leave owed for a hold the connection no longer has, and its run output is delivered' );
    ok( !$pt->{resentAfterRefusal},
        'client dedup leave: no refusal count arms on the withdrawal or the revival - a refusal for the sibling reads as genuine, clears liveness, and the next reconnect sends nothing for the id' );
    my $pu = $obs{phaseU} || {};
    ok( $pu->{replayAttachThenBeta},
        'client attach refusal, premise: alpha stood at the drop, beta was declared in the window, and the reconnect sent the attach then beta explicit subscribe' );
    ok( $pu->{alphaGotRefusal} && !$pu->{betaGotRefusal},
        'client attach refusal: the refusal settles the entry the attach covered - alpha - and is never delivered to beta, the group latest declaration the attach did not cover' );
    ok( $pu->{betaOutputDelivered},
        'client attach refusal: beta stays live after the refusal and its run output is delivered' );
    my $pv = $obs{phaseV} || {};
    ok( $pv->{spellingSent},
        'client unsent declaration: a declaration made while connecting, the socket closing before it opened, starts its command on the next connection - standing is judged on transmitted evidence' );
    ok( !$pv->{attachSent},
        'client unsent declaration: no attach is sent for a declaration that was never transmitted' );
    my $pw1 = $obs{phaseW1} || {};
    ok( $pw1->{stoodWitness},
        'client revived declaration, premise: the entry stood and was transmitted before the drop' );
    ok( $pw1->{spellingSent} && !$pw1->{attachSent},
        'client revived declaration: an unsubscribe and subscribe while down clears the standing stamp - the new declaration sends its own spelling and no attach' );
    my $pw2 = $obs{phaseW2} || {};
    ok( $pw2->{stoodWitness},
        'client revived declaration by resubscribe, premise: the entry stood and was transmitted before the drop' );
    ok( $pw2->{spellingSent} && !$pw2->{attachSent},
        'client revived declaration by resubscribe: the resubscribe revival clears the standing stamp on the same terms' );
    my $px = $obs{phaseX} || {};
    ok( $px->{stoodWitness},
        'client failed attempt, premise: the entry stood and was transmitted on the socket that dropped' );
    ok( $px->{attachSent},
        'client failed attempt: a connection attempt that never opens does not rewrite the standing snapshot - the next connection rejoins the entry by the attach' );
    ok( !$px->{spellingSent},
        'client failed attempt: the entry own spelling is not sent on the next connection - an explicit subscribe there could replace a run another client started under the id during the disconnect' );
    my $py = $obs{phaseY} || {};
    ok( $py->{attachSent} && $py->{betaControlDelivered},
        'client attached routing, premise: the rejoin sent the one attach, and a frame addressed to a held spelling is delivered as ever' );
    ok( $py->{gammaOutputReached},
        'client attached routing: output from the run the attach selected, travelling under a spelling the page never held, reaches an entry the attach covered instead of falling to the unheld identity' );
    ok( $py->{gammaClosingReached},
        'client attached routing: the attached run closing frame reaches a covered entry on the same terms' );
    my $pz = $obs{phaseZ} || {};
    ok( $pz->{attachSent} && $pz->{gammaOutputDelivered} && $pz->{earlySendNamesAlpha},
        'client send handle, premise: the attach rejoined the id, the replacement run output reaches the entry, and a send while the page spelling stood named that spelling' );
    ok( $pz->{lateSendAcceptable} && !$pz->{lateSendSuperseded},
        'client send handle: after the rejoin, a send through the page argument-qualified handle names a spelling the server accepts for the held run - the bare id or the standing spelling - never the superseded spelling it refuses' );
    my $paa = $obs{phaseAA} || {};
    ok( $paa->{beforeNamesGamma} && $paa->{resubPair},
        'client resubscribe spelling, premise: while the observed replacement stands a send addresses it, and the explicit resubscribe emits the leave and the entry own spelling' );
    ok( $paa->{afterNamesAlpha},
        'client resubscribe spelling: after the explicit resubscribe, a send names the entry own spelling - the recorded spelling it superseded is spent, and the server refuses it now the connection holds the entry' );
    ok( $paa->{revEmitted},
        'client resubscribe spelling, revival premise: the resubscribe of the withdrawn entry emits its own spelling' );
    ok( $paa->{revAfterNamesAlpha},
        'client resubscribe spelling: after the revival resubscribe, a send names the entry own spelling on the same terms' );
    my $pab = $obs{phaseAB} || {};
    ok( $pab->{beforeNamesGamma},
        'client offline revival spelling, premise: while the observed replacement stands a send addresses its spelling, so the recording the revival must spend is live' );
    ok( $pab->{replayNamesAlpha} && !$pab->{replayNamesGamma},
        'client offline revival spelling: a resubscribe while disconnected revives the entry under its own spelling - the replay sends the entry own spelling, never the replacement spelling recorded against it' );
    ok( $pab->{controlNamesOwn},
        'client offline revival spelling, control: an entry with no foreign spelling recorded rides the same drop and revival and replays its own spelling' );
    my $pat = $obs{phaseABattach} || {};
    ok( $pat->{beforeNamesGamma},
        'client offline revival attach, premise: while the observed replacement stands a send addresses its spelling, so the recording is live when the revival comes' );
    ok( $pat->{attachOnly},
        'client offline revival attach, staging: the entry stood at the drop and the resubscribe lands offline, so the replay only attaches and declares nothing' );
    ok( $pat->{afterNamesGamma} && !$pat->{afterNamesAlpha},
        'client offline revival attach: the revival keeps the recorded spelling - a send after the attach-only rejoin names the standing spelling the connection holds the run under, never the entry own superseded spelling the server refuses' );
    my $pcl = $obs{phaseABclosing} || {};
    ok( $pcl->{beforeNamesGamma},
        'client offline revival closing, premise: while the observed replacement stands a send addresses its spelling, so the recording is live when the closing-window revival comes' );
    ok( $pcl->{attachOnly},
        'client offline revival closing, staging: the entry holds transmission on the socket now closing and stands at its snapshot, so the replay only attaches for it' );
    ok( $pcl->{afterNamesGamma} && !$pcl->{afterNamesAlpha},
        'client offline revival closing: a resubscribe landing while the socket is closing keeps the recorded spelling - the unfinished stamp does not spend what the entry transmission on the closing socket proves it still needs' );
    my $prj = $obs{phaseABrejoined} || {};
    ok( $prj->{rejoinAttachOnly} && $prj->{alphaRedeclared},
        'client offline revival rejoined, premise: the rejoin sent the one attach for the id, so the second spelling stands as the rejoined sibling, and after its leave the standing sibling re-declares on its own holding before the window opens' );
    ok( $prj->{betaDeclared},
        'client offline revival rejoined: the sibling lapses and is resubscribed inside the closing window, and the replay declares its own spelling - the revival clears the rejoined mark with its stamps, so the snapshot cannot name the revived entry stood' );
    ok( $prj->{replayAttachAndBeta},
        'client offline revival rejoined: the replay carries the standing sibling attach and then the revived entry own declaration, in that order' );
    my $pac = $obs{phaseAC} || {};
    is( $pac->{resolved},
        "before json\n" . '{"refusal_kind":"send","note":"genuine output"}' . "\n"
          . '{"kind":"refusal","refusal_kind":"send"}' . "\nafter json",
        'client output kind (issue 545): command output that is JSON carrying refusal_kind send is delivered whole, told by the envelope kind and never by fields in the output itself' );
    ok( !$pac->{rejected},
        'client output kind, control: that output settles nothing as a refusal' );
    my $pad = $obs{phaseAD} || {};
    ok( $pad->{stood},
        'client session ended group, premise (issue 545): alpha and beta both stood under one colon id before the refusal' );
    is_deeply( $pad->{groupReplay}, [],
        'client session ended group (issue 545): a session_ended refusal for the held identity retires the whole group, so the superseded sibling replays no attach and no declaration on reconnect' );
    ok( $pad->{controlReplayed},
        'client session ended group, control: a live subscription beside the group still replays, so the road itself works' );
}

$server->stop;
done_testing();

__END__

=head1 NAME

websocket-typed-frames - issue 389 acceptance pins

=head1 PURPOSE

Pin the typed protocol distinction at both ends of the
WebSocket bridge: output, refusals (subscription and send)
and the run-closing frame are told apart by a structural
kind in the envelope, never by payload text, so genuine
command output is never misread as protocol traffic and
genuine signals are still detected.

=head1 WHY IT EXISTS

On master the envelope carries only identity and payload,
and the bridge classifies a string payload by its opening
words: output beginning with a refusal prefix is taken for
a refusal and kills the subscription's liveness, a send
refusal is taken for a subscription refusal, and the closing
line is a plain string an output line can imitate exactly.

=head1 WHEN TO USE

Run when the envelope shape, the refusal paths, the producer
finalise or the bridge routing changes.

=head1 HOW TO USE

prove -Ilib t/1134-websocket-typed-frames.t

=head1 WHAT USES IT

The issue 389 TDD branch; Lucas implements on top of these
pins without changing them.

=head1 EXAMPLES

The ws389.tricky command prints a refusal-prefix line, a
send-prefix line, the exact closing text mid-output and a
trailing line, then exits. The Node driver feeds crafted
envelopes to the served bridge's route() over a fake
transport.

=head1 EXPECTED STATE

Red at master 3f72095e on every kind assertion, with the
text, identity and delivery controls green. Green whole on
the implemented head. The client block skips, naming node,
on a machine with no node binary. Phase D, the
ended-command restart sequence added on the PR 398
CodeRabbit Minor, is red at implementation head fe997c08
on the restarted line's delivery and green on its control;
the fix head turns it green without moving phase B.
Phases E and F, the genuine-refusal shapes added on
comment 4912482738, are red at restart-fix head c95d5606
on their liveness assertions and green on their delivery
controls. Phase G, the stopped-collector shape added on
comment 7699783474, is red at corrected-fix head a16a4116
on its liveness assertion and green on its delivery
control. Phases H and I, the architecture shapes added
on review 6331444379, are red at d8537855 on their
liveness and replay assertions and green on their
delivery controls.

=cut
