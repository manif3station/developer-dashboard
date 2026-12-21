use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use IO::Socket::INET;
use Test::More;
use Config ();
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;

# Item 80, PR 200 Q round: the client drop paths and the serving
# loop's crash surface.
# Finding 1: a client whose socket fails on write is dropped - the
#   overflow case below makes the failure concrete: a subscriber
#   that never reads lets the stream overflow its out-buffer, the
#   flush attempts fail, and the client must be dropped (entry
#   removed, socket closed, its producer left empty and idle-stamped)
#   instead of being retried for ever. A live but slow client is
#   untouched.
# Finding 2: dropping a client whose socket is already closed still
#   removes its real entry - no zombie keyed on a dead fd.
# Finding 4: a serving-loop failure is surfaced as a warning naming
#   the error, not swallowed by the eval in _serve.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;

# Item 87 re-pin helper: the payloads of the envelopes for one
# identity, in arrival order. A frame that is not an envelope for
# that identity becomes the sentinel string, so shape assertions
# fail on it by name.
sub payloads_of {
    my ( $identity, @frames ) = @_;
    my @out;
    for my $frame (@frames) {
        my $env = eval { $JSON->decode($frame) };
        push @out,
          ( $env && ref $env eq 'HASH' && ( $env->{identity} // '' ) eq $identity
              && defined $env->{payload} && !ref $env->{payload} )
          ? $env->{payload}
          : '__NOT_AN_ENVELOPE__';
    }
    return @out;
}

# Bounded premise wait, the proof 1297 shape, loop-back 11
# (CodeRabbit, PR 557): the socket is never sliced. Each collect
# is handed the whole time left to the deadline and reads one
# frame whole, because a one second slice could cut a frame in
# flight - ws_recv_frame discards a frame it cannot finish
# inside its timeout, so the next slice read the remainder as a
# new head and the stream was desynchronised for good, a fixture
# fault wearing a product red. Everything returned accumulates
# (a collect drains the socket, so a frame thrown away is lost),
# and the wait stops the moment the premise holds over the whole
# accumulation. The deadline is named by the caller and is the
# only bound: a premise that never arrives - a frame still
# partial at the deadline included - returns unmet there, so the
# caller's assertion reds by name, never a skip and never a
# longer fixed sleep that load can outlast again. The short pause
# stands on an empty collect alone, so a closed socket, whose
# collect returns at once, is not polled in a tight loop for the
# whole deadline. Returns (met, collected...).
# One text frame whole, inside the time handed in, as its
# payload for the identity (loop-back 11): ws_collect_text over
# a slice is what cut frames in flight, so the premise waits
# below read frame by frame instead. A close, a non-text frame
# or nothing inside the bound is an empty collect, never a
# partial frame carried into the next read.
sub one_payload {
    my ( $sock, $identity, $seconds ) = @_;
    my ( $opcode, $payload ) =
      Local::WebSocketProbe::ws_recv_frame( $sock, $seconds );
    return () if !defined $opcode || $opcode != 1;
    return payloads_of( $identity, $payload );
}

sub collect_until_premise {
    my ( $deadline_seconds, $collect_slice, $premise_met ) = @_;
    my $end = Time::HiRes::time() + $deadline_seconds;
    my @collected;
    while (1) {
        my $left = $end - Time::HiRes::time();
        last if $left <= 0;
        my @frame = $collect_slice->($left);
        push @collected, @frame;
        return ( 1, @collected ) if $premise_met->(@collected);
        next if @frame;
        my $pause = $end - Time::HiRes::time();
        last if $pause <= 0;
        Time::HiRes::sleep( $pause < 0.2 ? $pause : 0.2 );
    }
    return ( 0, @collected );
}

# Finding 4, as a source pin (the serving loop runs on the engine
# thread; its crash cannot be provoked from the wire): the _serve
# body must surface the caught error as a warning naming the error.
# The error may reach the warning directly ($@ on the warn line) or
# through a lexical captured from $@ inside the body - the capture
# shape is the adjudicated one (the error is read into a lexical
# immediately after the eval, so nothing can reset the global
# before the warning reads it). What the pin forbids is a warning
# that stops naming the error at all.
{
    my $source = do {
        my $path = File::Spec->catfile( Local::WebSocketProbe::repo_root(),
            'lib', 'Developer', 'Dashboard', 'WebSocket.pm' );
        open my $fh, '<', $path or die "cannot read WebSocket.pm: $!";
        local $/;
        <$fh>;
    };
    my ($serve_body) = $source =~ /sub _serve \{(.*?)\n\}/s;
    my $names_error = 0;
    if ($serve_body) {
        $names_error = 1
          if $serve_body =~ /warn[^\n]*\$\@|carp[^\n]*\$\@/;
        if ( !$names_error
            && $serve_body =~ /my\s+\$([A-Za-z_]\w*)\s*=\s*\$\@/ )
        {
            my $captured = $1;
            $names_error = 1
              if $serve_body =~ /warn[^\n]*\$$captured\b|carp[^\n]*\$$captured\b/;
        }
    }
    ok( $names_error,
        'finding 4: _serve surfaces a serving-loop failure as a warning naming the error' );
}

# Finding 1, from the wire.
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
my $tick_job = {
    name     => 'ws.demo',
    command  => q{perl -e "print qq(tick ), time(), qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
# Issue 552 caps collector output at 1,000,000 bytes per stream,
# so one 1 MiB line no longer overflows anything: capped, it stands
# about 48,000 bytes under MAX_OUT_BUFFER (1,048,576), identical
# runs are never redelivered, and the producer stands for ever -
# exactly the proof 1112 red on ARM64 and Windows. Two premises
# therefore stand together, and the fixture carries both. Size:
# the cap is per stream and combined is stdout plus stderr with no
# separator, so a stamped 1 MiB line on each stream caps to
# exactly 1,000,000 bytes a stream (head, elision marker, tail)
# and 2,000,000 combined. At subscribe the recent block queues
# every line before one flush, and the capped lines alone pass
# MAX_OUT_BUFFER part way through, so the overflow latch sets
# deterministically, with no kernel-buffer arithmetic and no
# timing race. Change: each stream opens with a fixed 21 byte
# run stamp (ten digit time, hyphen, nine digit random, space),
# inside the head the cap keeps, so no two runs dedupe and the
# capped runs keep coming. The premise cells below assert both
# halves - the output large and changing between runs, and the
# staged combined output really passing the bound - so the next
# cap or dedupe change reds by name.
my $firehose_job = {
    name    => 'ws.firehose',
    command => q{perl -e "print time(), q(-), sprintf(q(%09d), int(rand(1e9))), q( ), q(x) x 1048576, qq(\n); print STDERR time(), q(-), sprintf(q(%09d), int(rand(1e9))), q( ), q(y) x 1048576, qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($tick_job);
$store->write_job($firehose_job);
# Finding 2, at the module's own seam: the serving state lives on the
# engine thread and no wire sequence drops the same client twice, so
# the invariant is pinned where it lives - a client record built by
# the module's own accept step, its socket then closed behind its
# back, must still be removed whole by the drop step. The state
# carries a real auth object, as the production state always does
# (item 96): since item 92 the accept step takes its peer decision
# through Auth, so a state without one is outside the accept step's
# contract and dies on the first connection. The block sits after
# the wire fixture's own setup and builds its auth from that
# fixture's paths and files, as production builds it: the folder
# registry behind paths_and_config is a process-wide singleton
# settled by the first home it sees, so a second fixture home in
# the same process would poison the wire fixture's paths.
{
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0,
        Listen => 5, Proto => 'tcp', ReuseAddr => 1,
    );
    ok( $listener, 'finding 2: fixture listener opens' );
    require Developer::Dashboard::Auth;
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    my $peer = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $listener->sockport,
        Proto => 'tcp', Timeout => 5,
    );
    $listener->blocking(0);
    my $state = { listener => $listener, clients => {}, producers => {}, auth => $auth };
    Developer::Dashboard::WebSocket::_accept_clients( {}, $state );
    my ($fd) = keys %{ $state->{clients} };
    my $record = $fd ? $state->{clients}{$fd} : undef;
    ok( $record, 'finding 2: the accept step registered the client' );
    SKIP: {
        skip 'accept step did not register a client', 3 if !$record;
        $state->{producers}{'ws:collector:gone'} =
          { subscribers => { $fd => $record }, last_empty_at => undef };
        $record->{subs} = { 'ws:collector:gone' => 1 };
        close $record->{sock};
        Developer::Dashboard::WebSocket::_drop_client( {}, $state, $record );
        is( scalar keys %{ $state->{clients} }, 0,
            'finding 2: dropping a client whose socket is already closed removes its real entry' );
        is( scalar keys %{ $state->{producers}{'ws:collector:gone'}{subscribers} }, 0,
            'finding 2: the drop leaves the producer with no subscribers' );
        ok( $state->{producers}{'ws:collector:gone'}{last_empty_at},
            'finding 2: the producer it fed is idle-stamped' );
    }
    close $peer if $peer;
    close $listener;
}

my @loop_pids;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    push @loop_pids, $runner->start_loop($tick_job);
    push @loop_pids, $runner->start_loop($firehose_job);
}
ok( @loop_pids == 2, 'finding 1: both fixture collector loops start' );
Time::HiRes::sleep(2.4);

my $server = $LOADED
  ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2, liveness_seconds => 600 )
  : undef;
my $started = $server && eval { $server->start; 1 };
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'finding 1: the WebSocket server starts' );
}

SKIP: {
    skip 'server did not start', 7 if !$started;

    # The slow client first, while the server is fresh: it reads,
    # pauses, and reads again, and is never dropped.
    my ( $slow, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $slow, 'ws:collector:ws.demo' );
    # The same fixture fault the proof 1297 correction below names,
    # one cell earlier: a fixed 1.5 second collect assumes the
    # first tick already stands and is delivered inside that
    # window, and under load the collector's first run (spawn,
    # collector machinery) or the serving loop can outlast it, so
    # this cell red on the fixture while the client stood
    # subscribed and its producer registered beside it. The
    # judgement is unchanged - a real tick payload for this
    # identity on this socket - but it waits on that exact premise
    # under a named deadline instead of a fixed window. Thirty
    # seconds is this file's own standing bound for a collector
    # run to land (the combined-move and firehose premise waits
    # below), many runs of a one second collector, and still
    # bounded: a client never subscribed, dropped, or sent
    # nothing but other identities reds here at the deadline.
    my $early_deadline = 30;
    my ( $early_met, @early ) = collect_until_premise(
        $early_deadline,
        sub { one_payload( $slow, 'ws:collector:ws.demo', $_[0] ) },
        sub { grep { /^tick \d+$/ } @_ },
    );
    ok( ( grep { /^tick \d+$/ } @early ), 'finding 1: the slow client receives its stream' )
      or diag "premise never met within the ${early_deadline}s deadline"
      . " (met=$early_met): no tick payload for ws:collector:ws.demo"
      . ' arrived on the slow client socket, frames='
      . scalar(@early) . ' payloads=' . join( ' | ', @early );
    # Proof 1297, Windows: a fixed three second pause plus a 1.5
    # second collect assumes the collector's cadence, and on a
    # loaded Windows leg one run (spawn, collector machinery, the
    # interval sleep after it) can outlast that whole window, so
    # no new tick existed to receive and the cell red on the
    # fixture, producer still registered beside it. The pause
    # stands, but the judgement waits on its premise: the
    # combined file really moves to a new run, then the tick is
    # collected under a bound. A dropped client still reds, as
    # the run it should have been sent never arrives.
    my $demo_combined = File::Spec->catfile(
        $paths->collector_dir('ws.demo'), 'combined' );
    my $demo_head = sub {
        open my $fh, '<:raw', $demo_combined or return undef;
        my $n = read $fh, my $buf, 128;
        close $fh;
        return $n ? $buf : undef;
    };
    my $demo_before = $demo_head->();
    Time::HiRes::sleep(3);
    my $demo_moved = 0;
    for ( 1 .. 60 ) {
        my $head = $demo_head->();
        if ( defined $head && ( !defined $demo_before || $head ne $demo_before ) ) {
            $demo_moved = 1;
            last;
        }
        Time::HiRes::sleep(0.5);
    }
    # Loop-back 11: the same whole-frame wait, fifteen seconds
    # whole, never fifteen one second slices that could cut a
    # frame in flight and desynchronise the socket.
    my ( undef, @later ) = collect_until_premise(
        15,
        sub { one_payload( $slow, 'ws:collector:ws.demo', $_[0] ) },
        sub { grep { /^tick \d+$/ } @_ },
    );
    ok( ( grep { /^tick \d+$/ } @later ),
        'finding 1: a live but slow client is untouched - still subscribed after a pause' )
      or diag "slow client: combined moved=$demo_moved frames="
      . scalar(@later) . ' payloads=' . join( ' | ', @later );
    is( $server->producer_count('ws:collector:ws.demo'), 1,
        'finding 1: the slow client producer is still registered' );
    close $slow;

    # Premise, load-bearing (issue 549 round): the firehose really
    # produces large, changing output. Issue 552 caps each stream
    # at 1,000,000 bytes, under MAX_OUT_BUFFER on its own, and the
    # collector poll dedupes identical content, so an identical
    # one-megabyte line could never overflow anything: one capped
    # delivery, then silence. The run stamp on each stream makes
    # every run differ; assert the combined file is large and its
    # head moves before judging the drop. Liveness is set far away
    # above, so only the overflow path can end this client.
    my $combined = File::Spec->catfile(
        $paths->collector_dir('ws.firehose'), 'combined' );
    my $head_of = sub {
        open my $fh, '<:raw', $combined or return undef;
        my $n = read $fh, my $buf, 64;
        close $fh;
        return $n ? $buf : undef;
    };
    my $first_head = $head_of->();
    my $premise    = 0;
    for ( 1 .. 60 ) {
        Time::HiRes::sleep(0.5);
        my $head = $head_of->();
        if (   defined $first_head
            && defined $head
            && $head ne $first_head
            && ( -s $combined ) > 900_000 )
        {
            $premise = 1;
            last;
        }
        $first_head = $head if !defined $first_head;
    }
    ok( $premise,
        'finding 1 premise: the firehose output is large and changes between runs' );

    # The overflow client: it subscribes to the firehose and never
    # reads. Its out-buffer overflows at the subscribe prime, and
    # the end must follow: producer emptied, idle-stamped and reaped,
    # and the socket closed by the server. Since issue 549 that end
    # is the loud draining close, code 4002 behind the whole frames
    # already queued (pinned on the wire in t/1177, not re-judged
    # here): the subscriptions are reclaimed the slice the latch is
    # met, so the producer still empties and reaps on its idle
    # stamp, and the closed-socket check below reads the drain out,
    # after which the transport is dropped behind its close frame.
    # Neither cell weakens under 549; both name the same contract.
    # Premise first, waited for
    # and asserted: the firehose run standing in the combined file
    # really passes the out-buffer bound, or this case judges
    # nothing (issue 552's per-stream cap, proof 1112).
    my $combined_bytes = 0;
    for ( 1 .. 40 ) {
        my $combined = $store->read_output('ws.firehose')->{combined};
        $combined_bytes = defined $combined ? length $combined : 0;
        last if $combined_bytes > Developer::Dashboard::WebSocket::MAX_OUT_BUFFER();
        Time::HiRes::sleep(0.5);
    }
    ok( $combined_bytes > Developer::Dashboard::WebSocket::MAX_OUT_BUFFER(),
        'premise: the staged firehose combined output passes MAX_OUT_BUFFER' )
      or diag "combined bytes standing: $combined_bytes, bound: "
      . Developer::Dashboard::WebSocket::MAX_OUT_BUFFER();
    my ( $dead, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $dead, 'ws:collector:ws.firehose' );
    my $dropped = 0;
    for ( 1 .. 120 ) {
        Time::HiRes::sleep(0.5);
        if ( $server->producer_count('ws:collector:ws.firehose') == 0 ) { $dropped = 1; last; }
    }
    ok( $dropped,
        'finding 1: a client whose socket fails on write is dropped and its producer reaped' );
    ok( $dropped && Local::WebSocketProbe::ws_socket_closed( $dead, 5 ),
        'finding 1: the dropped client socket is closed by the server' );
    close $dead;
}
eval { $server->stop } if $server;
eval { $runner->stop_loop('ws.demo') }     if @loop_pids;
eval { $runner->stop_loop('ws.firehose') } if @loop_pids;

done_testing();

__END__

=head1 NAME

t/1052-websocket-client-drop-paths.t - pins for the WebSocket client drop paths and the serving crash surface (PR 200 Q round)

=head1 PURPOSE

Prove three behaviours the Q review of PR 200 found missing: a
client whose socket fails on write is dropped whole (entry removed,
socket closed, producers it fed left empty and idle-stamped) while a
live but slow client is untouched; dropping a client whose socket is
already closed still removes its real entry; and a serving-loop
failure is surfaced as a warning naming the error.

=head1 WHY IT EXISTS

The Q review found the write-error leak in _flush_client (on a
syswrite failure the buffer was at most cleared and the client never
dropped, so a dead socket stayed in the table and the loop retried
the same failed write for ever), the null-fd zombie in _drop_client
(it re-took fileno of the socket and guarded on that key, so for an
already-closed socket the guard tested the empty slot and the real
entry was never removed), and the silent eval in _serve (a crashed
serving loop stopped the server with no warning and no log). Each
pin states the behaviour, not the fix shape.

=head1 WHEN TO USE

Run with the item 80 pin set whenever WebSocket.pm's flush, drop,
accept or serving code changes.

=head1 HOW TO USE

prove -Ilib t/1052-websocket-client-drop-paths.t

=head1 WHAT USES IT

Nothing imports this file; it is a test. It uses
Local::WebSocketProbe for the fixture home and the wire shapes, and
the product's own Collector and CollectorRunner for the fixture
collectors. The finding 2 case also calls the module's own accept
and drop steps directly, because the serving state lives on the
engine thread and no wire sequence drops the same client twice; the
record it drops was built by the module's own accept step, so the
pin follows whatever fields the implementation keeps on it.

=head1 EXAMPLES

The firehose collector prints a stamped one-megabyte line on each
stream every second: issue 552 caps each stream at 1,000,000 bytes,
so one stream alone stands under the out-buffer bound, and the run
stamp means no two runs dedupe and the capped runs keep coming.
Premise cells assert the output large and changing and the combined
output past that bound, then the overflow case subscribes and never
reads, polls producer_count
until the drop and the idle reap show, and checks the server closed
the socket. The slow control subscribes to the one-line-per-second
collector, pauses its reading for three seconds, and is still
subscribed afterwards.

=head1 EXPECTED STATE

Against the code the Q review read, the finding 1 drop case, the
finding 2 removal cases and the finding 4 source case fail; with
the fixes, every assertion passes, including the slow-client
control.

=cut
