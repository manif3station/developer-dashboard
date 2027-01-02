use strict;
use warnings;

use Config ();
use File::Spec;
use File::Temp ();
use FindBin qw($Bin);
use Test::More;

BEGIN {
    if ( !$Config::Config{useithreads} ) {
        plan skip_all => 'threadless perl: plain go() WebSocket server cannot run (595/710 revisit); skip is never a pass';
    }
}

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;
use Capture::Tiny qw(capture);
use JSON::XS ();
use IO::Socket::INET ();
use Socket qw(AF_UNIX SOCK_STREAM PF_UNSPEC SO_SNDBUF SO_RCVBUF);

# Issue 869, seated part (d): silent drops. Ryan's scope ruling
# on the ticket (comment 8281030809, 1 Jan 2027), on Amara's
# master mapping at c337db07 (records/869-investigation.md):
# close codes, control frames and binary-as-text are already
# fixed on master and are NOT worked here. What stands is the
# frame-layer drop shape: every frame-layer protocol error -
# _parse_frame returning -1 (RSV set, unmasked, non-minimal
# length, declared payload over the 4 MiB cap, fragmented or
# oversized control frame), a reserved opcode, and a fragmented
# message accumulated over the cap - ends in _drop_client: a
# bare TCP close with no close frame, no log line and no
# counter. The ruling: frame-layer errors get a protocol close
# frame where the protocol allows, plus a log line and a
# counter on the TLS counted-drop pattern (_note_counted:
# "websocket serving: <what> (count N)", first and every 64th).
#
# These pins hold that contract at the wire and at the log:
# for each error shape the peer first receives a close frame
# carrying 1002, the connection then closes, nothing is routed,
# and the first error of the run is on the server log with
# count 1. On master every defect cell reds: the peer sees a
# bare close with no frame, and the log stays empty.
#
# One combination cell stands apart, after the wire sections:
# a client whose output overflow is already latched (the
# queue-time refusal of issue 549) meets a frame-layer error
# in the same _consume_frames pass (Gitar's premise on PR 894,
# judged standing in records/869-gitar-premise.md). Every
# sibling loud close preserves the latch as 4002 d2-overflow
# at server priority; the frame-layer seat must do the same,
# and the counted frame-error line must still land. That road
# cannot be staged at the wire: a latch tripped across reads
# is already ended loudly by _flush_client before any later
# frame is consumed, so the cell stages it in process, through
# _consume_frames itself, on a fabricated client over a
# socketpair (the t/1177 shape). Before the fix it reds: the
# wire close is 1002 and the latched 4002 is lost.
#
# A second combination cell stands after it, for the fourth
# seat Hugo's scan of PR 894 found at the combination head
# (58f3ee08, NOT ALL CLEAN, one low): the fragmentation-state
# protocol error in _consume_frames (a continuation frame with
# no message in progress, or a new data frame while a
# fragmented message is incomplete) begins its draining close
# directly - it never reads the overflow latch, and it lands
# no counted line at all. Its latch is tripped inside the
# same pass, the road the scan staged: routed or pong output
# fills the out-buffer, _queue_frame refuses a frame whole
# and sets the latch, and the stray continuation in the same
# buffer meets the seat with the latch standing.
#
# Seated part (e), the missing WebSocket benchmark, is pinned
# at the foot of this file on the problem-48 bench pattern.
#
# The server log is captured by pointing the process STDERR at
# a file BEFORE the server starts, so the serving thread's
# warnings land in the file; Test::Builder keeps its own
# duplicated handles, so TAP output is unaffected.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
my $JSON   = JSON::XS->new->allow_nonref;

my $err_dir  = File::Temp::tempdir( CLEANUP => 1 );
my $err_file = File::Spec->catfile( $err_dir, 'server-stderr.log' );
open my $saved_err, '>&', \*STDERR or die "dup STDERR: $!";
open STDERR, '>', $err_file or die "redirect STDERR: $!";

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
my $server  = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
my $started = $server && eval { $server->start; 1 };
ok( $started, 'premise: the WebSocket server starts' ) or BAIL_OUT('no server');

sub conn {
    my ($sock) = Local::WebSocketProbe::ws_handshake($port);
    return $sock;
}
sub sendf { Local::WebSocketProbe::ws_send_frame(@_) }

# A masked client frame with a short payload, as the strict
# parser requires of a peer (the in-process cells below feed
# _consume_frames directly, below the handshake).
sub client_frame {
    my ( $fin, $op, $payload ) = @_;
    my $key    = "\x11\x22\x33\x44";
    my $len    = length $payload;
    my $masked = substr( $payload ^ ( $key x int( ( $len + 3 ) / 4 ) ), 0, $len );
    return pack( 'CC', ( $fin ? 0x80 : 0 ) | $op, 0x80 | $len ) . $key . $masked;
}

# Every frame until a close, the socket ending, or the window.
sub drain {
    my ( $sock, $seconds ) = @_;
    my @frames;
    my $end = time() + ( $seconds // 5 );
    while ( time() < $end ) {
        my ( $op, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, $end - time() );
        last if !defined $op;
        push @frames, [ $op, $payload ];
        last if $op == 8;
    }
    return \@frames;
}
sub texts { [ map { $_->[1] } grep { $_->[0] == 1 } @{ $_[0] } ] }
sub close_code {
    my ($frames) = @_;
    my ($c) = grep { $_->[0] == 8 } @$frames;
    return undef if !$c;
    return length( $c->[1] ) >= 2 ? unpack( 'n', substr( $c->[1], 0, 2 ) ) : 'none';
}
sub routed {
    my ( $frames, $identity ) = @_;
    return scalar grep {
        my $e = eval { $JSON->decode($_) };
        $e && ref $e eq 'HASH' && ( $e->{identity} // '' ) eq $identity
          && ( $e->{payload} // '' ) =~ /unknown collector/i;
    } @{ texts($frames) };
}
sub show {
    my ($frames) = @_;
    return 'frames=[' . join( ',', map { $_->[0] . ':' . length( $_->[1] ) } @$frames )
      . '] close=' . ( close_code($frames) // 'none' );
}

# The counted log lines the TLS pattern writes, as they stand.
sub counted_lines {
    open my $lf, '<', $err_file or return ();
    my @lines = grep { /^websocket serving: / } <$lf>;
    close $lf;
    chomp @lines;
    return @lines;
}
sub wait_counted {
    my ($want) = @_;
    my $end = time() + 5;
    while ( time() < $end ) {
        my @lines = counted_lines();
        return \@lines if @lines >= $want;
        select( undef, undef, undef, 0.2 );
    }
    my @lines = counted_lines();
    return \@lines;
}

# The verdict every frame-layer error cell shares: a close
# frame carrying 1002 arrives first, the connection then
# closes, and no text was routed on the way.
sub protocol_close {
    my ( $name, $sock, $frames ) = @_;
    my $closed = Local::WebSocketProbe::ws_socket_closed( $sock, 5 );
    my $ok = ( close_code($frames) // '' ) eq '1002'
      && $closed
      && !@{ texts($frames) };
    ok( $ok, $name ) or diag 'closed=' . ( $closed // 0 ) . ' ' . show($frames);
    return;
}

# ---- Control, green on master and on the fix ----------------
{
    my $s = conn();
    sendf( $s, payload => 'ws:collector:nope869plain' );
    my $f = drain( $s, 5 );
    is( routed( $f, 'ws:collector:nope869plain' ), 1, 'control: ordinary text routed once' )
      or diag show($f);
    close $s;
    my @lines = counted_lines();
    is( scalar @lines, 0, 'control: a clean round writes no counted log line' )
      or diag join( "\n", @lines );
}

# ---- The counted, logged drop (first frame error of the run) -
{
    my $s = conn();
    sendf( $s, masked => 0, payload => 'ws:collector:nope869unmasked' );
    my $f = drain( $s, 5 );
    protocol_close( 'unmasked frame: 1002 close frame, then the connection closes', $s, $f );
    close $s;
    my $lines = wait_counted(1);
    ok( @$lines >= 1, 'the frame-layer drop is logged, not silent' )
      or diag 'no counted line in the server log';
    like( $lines->[0] // '', qr/^websocket serving: .+ \(count 1\)$/,
        'the log line carries the running count, on the counted-drop pattern' );
}

# ---- The remaining frame-layer shapes -----------------------
{
    my $s = conn();
    sendf( $s, rsv => 1, payload => 'ws:collector:nope869rsv' );
    my $f = drain( $s, 5 );
    protocol_close( 'RSV bit set: 1002 close frame, then the connection closes', $s, $f );
    close $s;
}
for my $opcode ( 3, 11 ) {
    my $s = conn();
    sendf( $s, opcode => $opcode, payload => 'x' );
    my $f = drain( $s, 5 );
    protocol_close( "reserved opcode $opcode: 1002 close frame, then the connection closes", $s, $f );
    close $s;
}
{
    # Non-minimal length: a 5-byte payload carried on the
    # 126 (16-bit) length form. Built by hand - the probe's
    # sender always uses the minimal form.
    my $s       = conn();
    my $payload = 'abcde';
    my $mask    = "\x11\x22\x33\x44";
    my $masked  = $payload ^ substr( $mask x 2, 0, length $payload );
    my $bytes   = pack( 'CC', 0x81, 0x80 | 126 ) . pack( 'n', length $payload ) . $mask . $masked;
    Local::WebSocketProbe::ws_write_all( $s, $bytes, 10 );
    my $f = drain( $s, 5 );
    protocol_close( 'non-minimal length encoding: 1002 close frame, then the connection closes', $s, $f );
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 9, payload => 'x' x 126 );
    my $f = drain( $s, 5 );
    protocol_close( 'oversized control frame: 1002 close frame, then the connection closes', $s, $f );
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 9, fin => 0, payload => 'x' );
    my $f = drain( $s, 5 );
    protocol_close( 'fragmented control frame: 1002 close frame, then the connection closes', $s, $f );
    close $s;
}
{
    # Declared payload over the 4 MiB cap: the header alone
    # (127 length form, 4194305) is the whole offence - the
    # parser judges the declared length before any payload.
    my $s     = conn();
    my $bytes = pack( 'CC', 0x81, 0x80 | 127 ) . pack( 'NN', 0, 4_194_305 ) . "\x11\x22\x33\x44";
    Local::WebSocketProbe::ws_write_all( $s, $bytes, 10 );
    my $f = drain( $s, 5 );
    protocol_close( 'declared payload over the cap: 1002 close frame, then the connection closes', $s, $f );
    close $s;
}
{
    # Accumulated fragments over the cap: two halves, neither
    # over the cap alone, together one byte past it. This is
    # the _consume_frames accumulation drop, a different seat
    # from the parser's declared-length refusal above.
    my $s = conn();
    sendf( $s, fin => 0, payload => 'a' x 2_097_152 );
    sendf( $s, opcode => 0, fin => 1, payload => 'a' x 2_097_153 );
    my $f = drain( $s, 10 );
    protocol_close( 'fragmented message over the cap: 1002 close frame, then the connection closes', $s, $f );
    close $s;
}

# ---- Control after the error rounds --------------------------
{
    my $s = conn();
    sendf( $s, payload => 'ws:collector:nope869after' );
    my $f = drain( $s, 5 );
    is( routed( $f, 'ws:collector:nope869after' ), 1, 'control: the server still routes after the error rounds' )
      or diag show($f);
    close $s;
}

# ---- The latched-overflow combination (Gitar, PR 894) --------
{
    # The overflow latch stands (output was refused at queue
    # time, issue 549), then a frame-layer error lands in the
    # same pass: an unmasked frame, the parser-refusal seat.
    my ( $sock_a, $sock_b ) = IO::Socket::INET->socketpair( AF_UNIX, SOCK_STREAM, PF_UNSPEC )
      or die "socketpair: $!";
    $sock_a->blocking(0);
    $sock_b->blocking(0);
    my $payload = 'ws:collector:nope869latched';
    my $frame   = pack( 'CC', 0x81, length $payload ) . $payload;    # mask bit clear: a parser refusal
    my $client  = {
        fd => 99, sock => $sock_a, out => '', in => $frame,
        phase => 'open', subs => {}, frag_opcode => undef, frag_data => '',
        overflow => 1,
    };
    my $state = { clients => { 99 => $client }, cfg => { liveness_seconds => 45 } };
    my @warned;
    {
        local $SIG{__WARN__} = sub { push @warned, @_ };
        Developer::Dashboard::WebSocket::_consume_frames( {}, $state, $client, undef, undef, undef );
    }
    my $f = drain( $sock_b, 2 );
    is( close_code($f), 4002, 'latched overflow: a frame-layer error keeps the latched 4002 close, not 1002' )
      or diag show($f);
    my ($close_frame) = grep { $_->[0] == 8 } @$f;
    is( $close_frame ? substr( $close_frame->[1], 2 ) : undef, 'd2-overflow',
        'latched overflow: the close carries the d2-overflow reason' );
    ok( !@{ texts($f) } && @$f == 1, 'latched overflow: nothing is routed, the close is the only frame' )
      or diag show($f);
    ok( ( grep { /^websocket serving: a frame-layer protocol error ended the connection: .* \(count 1\)$/ } @warned )
          && ( $state->{frame_errors} // 0 ) == 1,
        'latched overflow: the counted frame-error line still lands' )
      or diag join( "\n", @warned );
    close $sock_a;
    close $sock_b;
}


# ---- The latched-overflow combination, fourth seat (Hugo) ---
{
    # The fragmentation-state seat, with the latch tripped
    # inside the pass: the out-buffer stands one frame short
    # of the cap as one whole backlog frame, a ping's pong is
    # refused whole by _queue_frame and sets the latch, and
    # the stray continuation in the same buffer then meets the
    # seat. The pong's absence from the wire is the staging's
    # own proof the latch tripped - with room in the buffer
    # the same ping queues its pong (premise probe, ARM2).
    # Before the fix it reds: the wire close is an ordinary
    # 1002 with no reason and no priority, and no counted
    # frame-error line lands.
    my ( $sock_a, $sock_b ) = IO::Socket::INET->socketpair( AF_UNIX, SOCK_STREAM, PF_UNSPEC )
      or die "socketpair: $!";
    $sock_a->blocking(0);
    $sock_b->blocking(0);
    $sock_a->sockopt( SO_SNDBUF, 4 * 1024 * 1024 );
    $sock_b->sockopt( SO_RCVBUF, 4 * 1024 * 1024 );
    my $backlog = Developer::Dashboard::WebSocket::_frame_bytes( 1, 'x' x ( 1_048_576 - 110 ) );
    my $client  = {
        fd => 99, sock => $sock_a, out => $backlog,
        in       => client_frame( 1, 9, 'p' x 125 ) . client_frame( 1, 0, 'zz' ),
        phase    => 'open', subs => {}, frag_opcode => undef, frag_data => '',
        overflow => 0,
    };
    my $state = { clients => { 99 => $client }, cfg => { liveness_seconds => 45 } };
    my @warned;
    {
        local $SIG{__WARN__} = sub { push @warned, @_ };
        Developer::Dashboard::WebSocket::_consume_frames( {}, $state, $client, undef, undef, undef );
    }
    my $f = drain( $sock_b, 5 );
    is( close_code($f), 4002, 'latched overflow, fragmentation seat: the close keeps the latched 4002, not 1002' )
      or diag show($f);
    my ($close_frame) = grep { $_->[0] == 8 } @$f;
    is( $close_frame ? substr( $close_frame->[1], 2 ) : undef, 'd2-overflow',
        'latched overflow, fragmentation seat: the close carries the d2-overflow reason' );
    ok( !grep( { $_->[0] == 10 } @$f ) && @$f == 2 && $f->[1][0] == 8,
        'latched overflow, fragmentation seat: the pong was refused at the latch, nothing is routed from the stray frame, the close follows the backlog' )
      or diag show($f);
    ok( ( grep { /^websocket serving: a frame-layer protocol error ended the connection: .* \(count 1\)$/ } @warned )
          && ( $state->{frame_errors} // 0 ) == 1,
        'latched overflow, fragmentation seat: the counted frame-error line still lands' )
      or diag join( "\n", @warned );
    close $sock_a;
    close $sock_b;
}

eval { $server->stop } if $server;
open STDERR, '>&', $saved_err or die "restore STDERR: $!";

# ---- Seated part (e): the WebSocket frame benchmark ---------
# On the problem-48 bench pattern: a runnable benchmark module
# under t/lib/Local with a run() command-line contract, pinned
# here for its help, its argument guards and a small run that
# reports its measurements. The benchmark measures the
# WebSocket frame path (frame serialise and parse round trip);
# it is not a release gate, so no timing is asserted - only
# that it runs, reports frame counts and median timings, and
# verifies its own round-trip parity on the way.
my $BENCH_LOADED = eval {
    require Local::WebSocketFrameBenchmark;
    1;
};
ok( $BENCH_LOADED, 'the WebSocket frame benchmark exists (Local::WebSocketFrameBenchmark)' )
  or diag "require failed: $@";

sub bench_run {
    my (@argv) = @_;
    return ( '', '', 255 ) if !$BENCH_LOADED;
    my ( $out, $err, $exit ) = capture {
        my $rc = eval { Local::WebSocketFrameBenchmark::run(@argv) };
        if ( !defined $rc ) {
            print STDERR $@;
            $rc = 255;
        }
        return $rc;
    };
    return ( $out, $err, $exit );
}

SKIP: {
    skip 'benchmark module missing', 9 if !$BENCH_LOADED;
    my ( $help_out, $help_err, $help_exit ) = bench_run('--help');
    is( $help_exit, 0, 'benchmark --help exits successfully' );
    like( $help_out, qr/--frames N/, 'benchmark --help lists the frame count' );
    like( $help_out, qr/--runs N/,   'benchmark --help lists the run count' );
    is( $help_err, '', 'benchmark --help writes nothing to stderr' );

    my ( undef, $bad_err, $bad_exit ) = bench_run( '--runs', '2' );
    isnt( $bad_exit, 0, 'benchmark rejects an even run count' );
    like( $bad_err, qr/Usage:/, 'benchmark rejection reports usage' );

    my ( $run_out, $run_err, $run_exit ) = bench_run( '--frames', '64', '--runs', '1' );
    is( $run_exit, 0, 'a small benchmark run succeeds' );
    like( $run_out, qr/^frames=64 .*parse_median_ms=[0-9]+\.[0-9]{3} .*serialise_median_ms=[0-9]+\.[0-9]{3} .*roundtrip_parity=yes/m,
        'the run reports frames, parse and serialise medians, and verified round-trip parity' );
    is( $run_err, '', 'a successful benchmark run writes nothing to stderr' );
}

done_testing();

__END__

=head1 NAME

t/1311-issue869-websocket-silent-drops.t - pins for issue 869's seated silent-drop fix and WebSocket frame benchmark

=head1 PURPOSE

Prove that a frame-layer protocol error is never dropped
silently: the peer receives a close frame carrying 1002 before
the connection closes, nothing is routed, and the drop is
logged with a running count on the counted-drop pattern, and
that a frame-layer error meeting a latched output overflow
keeps the latched 4002 d2-overflow close while the counted
line still lands, at the parser-refusal seat and at the
fragmentation-state seat alike, the second cell tripping the
latch inside the same pass before the stray continuation. Prove also that a runnable benchmark measuring the WebSocket frame
path stands in the tree on the problem-48 bench pattern.

=head1 WHY IT EXISTS

Issue 869's master mapping found every other named RFC 6455
defect already fixed, but frame-layer errors still ended in
_drop_client: the peer saw a bare TCP close (1006 on its side,
indistinguishable from a network failure) and the server
recorded nothing - no close frame, no log, no counter. A drop
nobody can see is a drop nobody can diagnose, and it is the
one shape the ticket's "no silent acceptance" bar still
caught. Ryan's ruling (ticket comment 8281030809) seated
exactly this remainder, plus the missing benchmark.

=head1 WHEN TO USE

Run whenever WebSocket.pm's frame parsing, frame-error
handling or client drop paths change, and whenever the frame
benchmark's command-line contract changes.

=head1 HOW TO USE

prove -Ilib t/1311-issue869-websocket-silent-drops.t

=head1 WHAT USES IT

Nothing imports this file; it is a test. It uses
Local::WebSocketProbe for the fixture home, the raw frame
shapes and the close watch, and Local::WebSocketFrameBenchmark
for the benchmark contract.

=head1 EXAMPLES

A connection sends an unmasked subscription frame: on master
the socket simply closes; on the fix a close frame carrying
1002 arrives first, the socket then closes, and the server log
gains "websocket serving: ... (count 1)". A small benchmark
run, --frames 64 --runs 1, prints one line naming frames=64
with parse and serialise medians and roundtrip_parity=yes.

=head1 EXPECTED STATE

On master every defect cell reds (bare close, no close frame,
empty log, no benchmark module) while the two routed controls
pass. On the implemented head every assertion passes.

=cut
