use strict;
use warnings;

use Config ();
use Errno ();
use Fcntl ();
use File::Spec;
use FindBin qw($Bin);
use Socket ();
use Test::More;

BEGIN {
    if ( !$Config::Config{useithreads} ) {
        plan skip_all => 'threadless perl: plain go() WebSocket server cannot run (595/710 revisit); skip is never a pass';
    }
}

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;
use JSON::XS ();

# Issue 752: fragmentation state in _consume_frames. An opcode-0
# continuation with no message in progress, and a new data frame
# while a fragmented message is incomplete, are RFC 6455 section
# 5.4 protocol errors: 1002 close decided first, nothing routed.
# Conformance and fail-closed hygiene only; no safety hole is
# claimed (the orphan met the same cap, decode and router as text).
#
# Census at pin time (master 7a67221382ba, _consume_frames and
# _parse_frame whole): RSV, unmasked, reserved opcodes, fragmented
# or oversized control frames, 64-bit length with a high word, the
# per-frame and accumulated caps and 1007 all stand. Two other
# non-RFC states are NAMED to Ryan in the pin record and deliberately
# not pinned here at first. Ryan ruled 20 Dec: non-minimal length
# is IN (RFC 6455 minimal encoding is a MUST, same _parse_frame
# frame-error seat as RSV/unmasked), pinned below. The ending for
# that seat changed under issue 869: a frame-layer error now ends
# with the counted 1002 protocol close before the drop, not a
# bare drop, and the frame_error cells below assert that shape. A close payload never judged is
# OUT with no ticket, ruled the same pass: the payload is never
# routed, echoed or logged, an empty close is queued and the
# client dropped whatever it carries, valid codes not echoed
# either, so one byte, a reserved code or invalid UTF-8 reason
# changes no product behaviour. Not a residual. An
# incomplete message is bounded by the accumulated cap, MAX_CLIENTS
# and liveness; a close drops the client so no state rides it.
# 547 touches WebSocket and is in review: composition is judged at
# whichever gate comes second. This ticket absorbs none of
# 547/744/729/595/549.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
my $JSON   = JSON::XS->new->allow_nonref;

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

# Every frame until a close, the socket ending, or the window.
sub drain {
    my ( $sock, $seconds ) = @_;
    my @frames;
    # Default is the controls' window: defect cells must not red a
    # correct fix on a shorter window alone on a loaded leg (Lena).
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

# The verdict every protocol-error cell shares: 1002, the
# connection dropped after the close (requirement 1 - queueing
# 1002 and keeping the client must red), and the named
# subscription never routed (so no subscription state, no producer).
sub protocol_error {
    my ( $name, $sock, $frames, $identity ) = @_;
    my $closed = Local::WebSocketProbe::ws_socket_closed( $sock, 5 );
    my $ok = ( close_code($frames) // '' ) eq '1002'
      && $closed
      && ( !defined $identity || routed( $frames, $identity ) == 0 )
      && !@{ texts($frames) };
    ok( $ok, $name ) or diag 'closed=' . ( $closed // 0 ) . ' ' . show($frames);
    return;
}

# ---- Controls, green on master and on the fix -------------------
{
    my $s = conn();
    sendf( $s, payload => 'ws:collector:nope752plain' );
    my $f = drain( $s, 5 );
    is( routed( $f, 'ws:collector:nope752plain' ), 1, 'control: ordinary text routed once' )
      or diag show($f);
    close $s;
}
{
    # A three-byte character split across the fragment boundary.
    my $bytes = "ws:collector:nope752\xe4\xb8\xad";
    my $s     = conn();
    sendf( $s, opcode => 1, fin => 0, payload => substr( $bytes, 0, length($bytes) - 1 ) );
    sendf( $s, opcode => 0, fin => 1, payload => substr( $bytes, -1 ) );
    my $f = drain( $s, 5 );
    my @t = @{ texts($f) };
    ok( @t == 1 && $t[0] =~ /unknown collector/i && index( $t[0], "nope752\xe4\xb8\xad" ) >= 0,
        'control: valid fragmented text routed exactly once, whole, split multi-byte character survives' )
      or diag show($f) . ' ' . join( '|', @t );
    is( scalar @{ texts( drain( $s, 1 ) ) }, 0, 'control: and no second routing follows it' );
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 2, fin => 0, payload => "\xff\xfe" );
    sendf( $s, opcode => 0, fin => 1, payload => "\x00\x80" );
    sendf( $s, payload => 'ws:collector:nope752afterbin' );
    my $f = drain( $s, 5 );
    ok( routed( $f, 'ws:collector:nope752afterbin' ) == 1 && @{ texts($f) } == 1,
        'control: fragmented binary stays unjudged bytes, routes no verb, connection lives' )
      or diag show($f);
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 1, fin => 0, payload => 'ws:collector:nope752' );
    sendf( $s, opcode => 9, payload => 'p752' );
    sendf( $s, opcode => 10, payload => 'p752' );
    sendf( $s, opcode => 0, fin => 1, payload => 'ping' );
    my $f = drain( $s, 5 );
    my @pong = grep { $_->[0] == 10 } @$f;
    ok( @pong == 1 && $pong[0][1] eq 'p752' && routed( $f, 'ws:collector:nope752ping' ) == 1,
        'control: interleaved ping answered exact, pong swallowed by nothing, message completes whole' )
      or diag show($f);
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 1, fin => 0, payload => 'ws:collector:nope752' );
    sendf( $s, opcode => 8, payload => pack( 'n', 1000 ) );
    my $f = drain( $s, 5 );
    ok( defined close_code($f) && !@{ texts($f) },
        'control: interleaved close closes, partial never routed' ) or diag show($f);
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 1, payload => "\xff\xfe" );
    my $f = drain( $s, 5 );
    is( close_code($f), 1007, 'standing: invalid UTF-8 in a real text message is still 1007' );
    close $s;
}
for my $case (
    [ 'unmasked', { masked => 0, payload => 'ws:collector:nope752x' } ],
    [ 'RSV set',  { rsv => 1,    payload => 'ws:collector:nope752x' } ],
    [ 'reserved opcode 3',  { opcode => 3,  payload => 'x' } ],
    [ 'reserved opcode 11', { opcode => 11, payload => 'x' } ],
    [ 'fragmented ping',    { opcode => 9, fin => 0, payload => 'x' } ],
  )
{
    my $s = conn();
    sendf( $s, %{ $case->[1] } );
    ok( Local::WebSocketProbe::ws_socket_closed( $s, 5 ),
        "standing: $case->[0] still drops the connection" );
    close $s;
}
{
    # Declared per-frame cap: header alone, no payload ever sent.
    my $s   = conn();
    my $max = Developer::Dashboard::WebSocket::MAX_FRAME_PAYLOAD();
    Local::WebSocketProbe::ws_write_all( $s,
        pack( 'CCNN', 0x81, 0x80 | 127, 0, $max + 1 ) . "\x00\x00\x00\x00", 5 );
    ok( Local::WebSocketProbe::ws_socket_closed( $s, 5 ),
        'standing: a frame declaring past the per-frame cap still drops at the header' );
    close $s;
}
{
    my $s   = conn();
    my $max = Developer::Dashboard::WebSocket::MAX_FRAME_PAYLOAD();
    sendf( $s, opcode => 1, fin => 0, payload => 'A' x ( $max - 1024 ), timeout => 60 );
    sendf( $s, opcode => 0, fin => 1, payload => 'B' x 4096,          timeout => 60 );
    ok( Local::WebSocketProbe::ws_socket_closed( $s, 30 ),
        'standing: the accumulated cap across fragments still drops' );
    close $s;
}

{
    # Lawful many-fragment message with an empty middle
    # continuation: a fix clearing state after the first
    # continuation, or refusing an empty opcode 0 outright (the
    # empty-orphan cell invites that shape), reds here.
    my $s = conn();
    sendf( $s, opcode => 1, fin => 0, payload => 'ws:collector:nope752' );
    sendf( $s, opcode => 0, fin => 0, payload => 'many' );
    sendf( $s, opcode => 0, fin => 0, payload => '' );
    sendf( $s, opcode => 0, fin => 1, payload => 'parts' );
    my $f = drain( $s, 5 );
    ok( routed( $f, 'ws:collector:nope752manyparts' ) == 1 && @{ texts($f) } == 1,
        'control: four fragments with an empty middle continuation routed exactly once whole' )
      or diag show($f);
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 1, fin => 0, payload => '' );
    sendf( $s, opcode => 0, fin => 0, payload => 'ws:collector:nope752empty' );
    sendf( $s, opcode => 0, fin => 1, payload => 'opener' );
    my $f = drain( $s, 5 );
    ok( routed( $f, 'ws:collector:nope752emptyopener' ) == 1 && @{ texts($f) } == 1,
        'control: an empty opener then continuations routed exactly once whole' )
      or diag show($f);
    close $s;
}

# ---- The defect cells -------------------------------------------
{
    my $s = conn();
    sendf( $s, opcode => 0, payload => 'ws:collector:nope752orphan' );
    protocol_error( 'orphan FIN continuation with a valid subscription: 1002, never routed',
        $s, drain($s), 'ws:collector:nope752orphan' );
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 0, fin => 0, payload => 'ws:collector:nope752' );
    protocol_error( 'orphan continuation without FIN refused at once, not accumulated', $s, drain($s), undef );
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 0, payload => "\xff\xfe" );
    protocol_error( 'orphan invalid UTF-8: the protocol error decided first, 1002 never 1007',
        $s, drain($s), undef );
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 0, payload => '' );
    protocol_error( 'empty orphan continuation is still a protocol error', $s, drain($s), undef );
    close $s;
}
{
    my $s = conn();
    sendf( $s, payload => 'ws:collector:nope752first' );
    my $first = drain( $s, 5 );
    is( routed( $first, 'ws:collector:nope752first' ), 1,
        'premise: the completed text message really routed' ) or diag show($first);
    sendf( $s, opcode => 0, payload => 'ws:collector:nope752second' );
    protocol_error( 'continuation after a completed text message: 1002, no state to ride',
        $s, drain($s), 'ws:collector:nope752second' );
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 2, payload => "\xff\x00" );
    sendf( $s, opcode => 0, payload => 'ws:collector:nope752afterbinary' );
    protocol_error( 'continuation after a completed binary message: 1002',
        $s, drain($s), 'ws:collector:nope752afterbinary' );
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 1, fin => 0, payload => 'ws:collector:nope752partial' );
    sendf( $s, opcode => 1, payload => 'ws:collector:nope752newtext' );
    protocol_error( 'new text frame while a fragmented message is incomplete: 1002, never a silent discard',
        $s, drain($s), 'ws:collector:nope752newtext' );
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 1, fin => 0, payload => 'ws:collector:nope752partial' );
    sendf( $s, opcode => 2, payload => "\xff" );
    protocol_error( 'new binary frame while a text message is incomplete: 1002', $s, drain($s), undef );
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 2, fin => 0, payload => "\xff" );
    sendf( $s, opcode => 1, payload => 'ws:collector:nope752overbin' );
    protocol_error( 'new text frame while a binary message is incomplete: 1002',
        $s, drain($s), 'ws:collector:nope752overbin' );
    close $s;
}
{
    # The intruding opener need not be complete: a guard keyed on
    # FIN, refusing only complete new messages, reds here.
    my $s = conn();
    sendf( $s, opcode => 1, fin => 0, payload => 'ws:collector:nope752partial' );
    sendf( $s, opcode => 1, fin => 0, payload => 'ws:collector:nope752newopener' );
    protocol_error( 'new opener without FIN while a fragmented message is incomplete: 1002',
        $s, drain($s), 'ws:collector:nope752newopener' );
    close $s;
}
{
    my $s = conn();
    sendf( $s, opcode => 2, fin => 0, payload => "\xff" );
    sendf( $s, opcode => 2, payload => "\x00" );
    protocol_error( 'new binary frame while a binary message is incomplete: 1002', $s, drain($s), undef );
    close $s;
}
{
    # One client only. The bystander assertion is green on both
    # trees; a fix that drops the room reds it.
    my $by  = conn();
    my $bad = conn();
    sendf( $bad, opcode => 0, payload => 'ws:collector:nope752offender' );
    my $bf = drain($bad);
    sendf( $by, payload => 'ws:collector:nope752bystander' );
    my $yf = drain( $by, 5 );
    is( routed( $yf, 'ws:collector:nope752bystander' ), 1,
        'one client only: the bystander still routes after the offender' ) or diag show($yf);
    protocol_error( 'one client only: the offender itself got 1002', $bad, $bf,
        'ws:collector:nope752offender' );
    close $by;
    close $bad;
}

{
    # Fill a Unix socket's send queue, then send an orphan
    # continuation through the production frame consumer. The
    # 1002 must stay queued in the bounded drain state until the
    # peer reads again; dropping immediately turns it into 1006.
    my $af = eval { Socket::AF_UNIX() };
    my $stream = eval { Socket::SOCK_STREAM() };
    my $proto = eval { Socket::PF_UNSPEC() };
    my ( $server_sock, $peer_sock );
    SKIP: {
        if ( !defined($af) || !defined($stream) || !defined($proto)
            || !socketpair( $server_sock, $peer_sock, $af, $stream, $proto ) )
        {
            skip 'socketpair unavailable for the local backpressure pin', 3;
        }
        else {
            my $fd = fileno($server_sock);
            my $buffer_bytes = pack( 'i', 4096 );
            my $buffer_ok = setsockopt( $server_sock, Socket::SOL_SOCKET(), Socket::SO_SNDBUF(), $buffer_bytes );
            my $flags = fcntl( $server_sock, Fcntl::F_GETFL(), 0 );
            my $nonblocking = defined($flags)
              && fcntl( $server_sock, Fcntl::F_SETFL(), $flags | Fcntl::O_NONBLOCK() );
            if ( !$buffer_ok || !$nonblocking ) {
                close $server_sock;
                close $peer_sock;
                skip 'could not configure nonblocking socket backpressure', 3;
            }
            else {
                my $filler = 'x' x 4096;
                my $filled = 0;
                my $would_block = 0;
                while ( $filled < 16 * 1024 * 1024 ) {
                    my $written = syswrite( $server_sock, $filler );
                    if ( !defined $written ) {
                        my $errno = 0 + $!;
                        $would_block = $errno == Errno::EAGAIN() || $errno == Errno::EWOULDBLOCK();
                        last;
                    }
                    last if !$written;
                    $filled += $written;
                }
                ok( $would_block, 'premise: server socket send queue is full' );

                my $mask = "\x01\x02\x03\x04";
                my $wire = pack( 'CC', 0x80, 0x81 ) . $mask . chr( ord('x') ^ ord(substr( $mask, 0, 1 ) ) );
                my $client = {
                    fd => $fd, sock => $server_sock, in => $wire, out => '', subs => {},
                    frag_opcode => undef, frag_data => '',
                };
                my $cfg = { liveness_seconds => 2 };
                my $state = {
                    clients => { $fd => $client }, producers => {}, dying => [], cfg => $cfg,
                };
                Developer::Dashboard::WebSocket::_consume_frames( $cfg, $state, $client, {}, {}, undef );
                ok( $state->{clients}{$fd} && ( $client->{phase} // '' ) eq 'draining',
                    'premise: protocol error remains in the bounded draining-close state under backpressure' );

                fcntl( $peer_sock, Fcntl::F_SETFL(), Fcntl::O_NONBLOCK() );
                while (1) {
                    my $read = sysread( $peer_sock, my $chunk, 65536 );
                    last if !defined($read) || !$read;
                }
                Developer::Dashboard::WebSocket::_flush_pending($state);
                my $close_wire = '';
                my $read = sysread( $peer_sock, $close_wire, 16 );
                is( defined($read) ? $close_wire : '', pack( 'CCn', 0x88, 2, 1002 ),
                    '1002 close reaches the peer after it drains the blocked backlog' );
                close $peer_sock;
            }
        }
    }
}

# ---- Non-minimal length (Ryan ruling, in 752) -------------------
sub raw_frame {
    my ( $sock, $opcode, $form, $payload ) = @_;
    my $len = length $payload;
    my $head = pack( 'CC', 0x80 | $opcode, 0x80 | $form );
    $head .= pack( 'n', $len ) if $form == 126;
    $head .= pack( 'NN', 0, $len ) if $form == 127;
    return Local::WebSocketProbe::ws_write_all( $sock, $head . "\x00\x00\x00\x00" . $payload, 60 );
}
sub frame_error {
    my ( $name, $sock ) = @_;
    my $f = drain( $sock, 5 );
    my $closed = Local::WebSocketProbe::ws_socket_closed( $sock, 5 );
    # Issue 869 shape: the 1002 close frame is the only frame, then
    # the connection drops; nothing is routed on the way.
    my $ok = $closed
      && ( close_code($f) // '' ) eq '1002'
      && !@{ texts($f) };
    ok( $ok, $name ) or diag 'closed=' . ($closed//0) . ' ' . show($f);
    return;
}
{
    # Lawful boundaries first, so a fix refusing the forms
    # outright reds here.
    for my $size ( 125, 126 ) {
        my $id = 'ws:collector:nope752len' . $size;
        $id .= 'a' x ( $size - length $id );
        my $s = conn();
        sendf( $s, payload => $id );
        my $f = drain( $s, 5 );
        is( routed( $f, $id ), 1, "boundary: $size bytes in its minimal form routes" )
          or diag show($f);
        close $s;
    }
    for my $size ( 65535, 65536 ) {
        my $s = conn();
        sendf( $s, opcode => 2, payload => 'B' x $size, timeout => 60 );
        sendf( $s, payload => 'ws:collector:nope752len' . $size );
        my $f = drain( $s, 15 );
        ok( routed( $f, 'ws:collector:nope752len' . $size ) == 1,
            "boundary: $size bytes in its minimal form accepted, connection lives" )
          or diag show($f);
        close $s;
    }
}
{
    my $id = 'ws:collector:nope752nonmin126';
    $id .= 'a' x ( 125 - length $id );
    my $s = conn();
    raw_frame( $s, 1, 126, $id );
    frame_error( 'non-minimal: 125 bytes in the 126 form drops, nothing routed', $s );
    close $s;
}
{
    my $s = conn();
    raw_frame( $s, 1, 127, 'ws:collector:nope752nonmin127' );
    frame_error( 'non-minimal: a small text in the 127 form drops, nothing routed', $s );
    close $s;
}
{
    my $id = 'ws:collector:nope752nonmin1000';
    $id .= 'a' x ( 1000 - length $id );
    my $s = conn();
    raw_frame( $s, 1, 127, $id );
    frame_error( 'non-minimal: a 126-form-sized 1000 bytes in the 127 form drops', $s );
    close $s;
}
{
    my $s = conn();
    raw_frame( $s, 2, 127, 'B' x 65535 );
    frame_error( 'non-minimal: 65535 bytes in the 127 form drops at the edge', $s );
    close $s;
}
{
    my $s = conn();
    raw_frame( $s, 9, 126, 'p752' );
    frame_error( 'non-minimal: a ping in the 126 form drops, no pong', $s );
    close $s;
}


eval { $server->stop } if $server;
done_testing();

__END__

=head1 NAME

t/1275-issue752-orphan-continuation.t - issue 752 fragmentation-state protocol errors

=head1 PURPOSE

Prove on the wire that an opcode-0 continuation with no message in
progress, and a new data frame while a fragmented message is
incomplete, close 1002 with nothing routed, while valid fragmented
text and binary, interleaved control frames, backpressured close
draining, and every standing bound keep their behaviour.

=head1 WHY IT EXISTS

The 549 round found the orphan continuation routed as ordinary text
(or closed 1007), and a new data frame silently discarding a
partial message. RFC 6455 section 5.4 makes both protocol errors.
The 1002 must remain queued until pending output drains or the
shared close bound passes. No safety difference was found; this is
conformance and fail-closed hygiene, pinned so the state machine
cannot drift back.

=head1 WHEN TO USE

Run whenever WebSocket.pm frame consumption or parsing changes, and
in the 752 neighbour pack with the 549 liveness and Unicode pins.

=head1 HOW TO USE

prove -Ilib t/1275-issue752-orphan-continuation.t

=head1 WHAT USES IT

Nothing imports this file; it is a test. It uses
Local::WebSocketProbe for the fixture home, handshake and raw frames.

=head1 EXAMPLES

A masked FIN opcode-0 frame carrying a subscription expects a 1002
close and no envelope, including when the socket send queue is full;
the same subscription fragmented lawfully, with a multi-byte
character split across the boundary, expects exactly one refusal
envelope whole.

=cut
