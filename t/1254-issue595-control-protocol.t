#!/usr/bin/env perl

use strict;
use warnings;

use FindBin qw($Bin);
use File::Spec;
use Test::More tests => 28;
use Encode ();
use JSON::XS;

use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Developer::Dashboard::WebSocket::ControlChannel;

my $channel = Developer::Dashboard::WebSocket::ControlChannel->new(
    max_frame_bytes  => 128,
    max_queue_frames => 2,
);
my $message = { type => 'ready', port => 4351 };
my $frame = $channel->encode_frame($message);
ok( defined $frame, 'a small control record is encoded' );
is( unpack( 'N', substr( $frame, 0, 4 ) ), length($frame) - 4,
    'the four-byte network-order prefix counts encoded bytes' );
is_deeply( $channel->decode_frame($frame), $message,
    'a framed control record round-trips as one JSON object' );

my $unicode_message = { type => 'delta', payload => Encode::decode_utf8("caf\xC3\xA9") };
my $unicode_frame = $channel->encode_frame($unicode_message);
my $unicode_json = JSON::XS->new->canonical->encode($unicode_message);
my $unicode_payload_bytes = Encode::encode_utf8($unicode_json);
ok( length($unicode_payload_bytes) > length($unicode_json),
    'the multibyte fixture has a distinct UTF-8 byte length' );
is( unpack( 'N', substr( $unicode_frame, 0, 4 ) ), length($unicode_payload_bytes),
    'the frame prefix equals the independently encoded UTF-8 byte length' );
is( substr( $unicode_frame, 4 ), $unicode_payload_bytes,
    'the frame payload contains the expected UTF-8 bytes' );
is_deeply( $channel->decode_frame($unicode_frame), $unicode_message,
    'the control protocol round-trips a multibyte payload' );

my $short_header_ok = eval { $channel->decode_frame("\x00\x00"); 1 };
ok( !$short_header_ok, 'a truncated control header is refused' );
like( $@, qr/header|truncated|incomplete/i, 'a truncated header reports a clear error' );

my $short_payload_ok = eval { $channel->decode_frame( pack( 'N', 5 ) . '{}' ); 1 };
ok( !$short_payload_ok, 'a truncated control payload is refused' );
like( $@, qr/payload|truncated|incomplete/i, 'a truncated payload reports a clear error' );

my $oversized_ok = eval { $channel->decode_frame( pack( 'N', 129 ) . ( 'x' x 129 ) ); 1 };
ok( !$oversized_ok, 'a declared frame above the byte limit is refused' );
like( $@, qr/limit|large|size/i, 'an oversized frame reports its size limit' );

my $invalid_json = '{broken';
my $invalid_json_ok = eval {
    $channel->decode_frame( pack( 'N', length($invalid_json) ) . $invalid_json );
    1;
};
ok( !$invalid_json_ok, 'malformed JSON is refused' );
like( $@, qr/json|control|decode|parse/i, 'malformed JSON reports a clear protocol error' );

my $trailing_ok = eval { $channel->decode_frame( $frame . $frame ); 1 };
ok( !$trailing_ok, 'bytes after one complete frame are refused instead of ignored' );

my $too_large_message_ok = eval {
    $channel->encode_frame( { type => 'delta', payload => 'x' x 256 } );
    1;
};
ok( !$too_large_message_ok, 'encoding refuses a message above the byte limit' );

my $first = $channel->encode_frame( { type => 'delta', sequence => 1 } );
my $second = $channel->encode_frame( { type => 'delta', sequence => 2 } );
my $third = $channel->encode_frame( { type => 'delta', sequence => 3 } );
my $raw_queue = Developer::Dashboard::WebSocket::ControlChannel->new(
    max_frame_bytes  => 128,
    max_queue_frames => 2,
);
my $oversized_queue_ok = eval { $raw_queue->enqueue( 'x' x 133 ); 1 };
ok( !$oversized_queue_ok,
    'the queue refuses a raw frame larger than the configured byte bound' );
like( $@, qr/size|limit|frame/i,
    'an oversized queue frame reports the violated bound' );
my $malformed_queue_ok = eval { $raw_queue->enqueue( pack( 'N', 5 ) . '{}' ); 1 };
ok( !$malformed_queue_ok,
    'the queue refuses a truncated frame instead of retaining unvalidated bytes' );
like( $@, qr/truncated|payload|frame/i,
    'a malformed queue frame reports a protocol error' );
is( $channel->enqueue($first), 'queued', 'the first message enters the bounded queue' );
is( $channel->enqueue($second), 'queued', 'the second message fills the bounded queue' );
is( $channel->enqueue($third), 'backpressure',
    'a full queue reports backpressure without discarding the caller-owned message' );
is( $channel->dequeue, $first, 'the first accepted frame remains available in FIFO order' );
is( $channel->enqueue($third), 'queued', 'the caller can retry after capacity becomes available' );
is( $channel->dequeue, $second, 'the second accepted frame remains available in FIFO order' );
is( $channel->dequeue, $third, 'the backpressured frame is delivered after retry' );

__END__

=pod

=head1 NAME

1254-issue595-control-protocol.t - pin bounded WebSocket companion control frames

=head1 PURPOSE

This Issue 595 pin specifies the companion control frame boundary and queue contract. It requires a byte-counted length prefix, strict one-frame decoding, loud refusal of malformed and oversized records, a bounded FIFO queue, and an explicit backpressure result that lets the caller retry without dropping a WebSocket delta.

=head1 WHY IT EXISTS

The companion process replaces several in-process crossings with a private inherited pipe pair. That channel must remain bounded and must not silently lose data when its receiver is behind. A private pipe is not sufficient evidence of safe framing or backpressure.

=head1 WHEN TO USE

Run this test while implementing or changing the Issue 595 parent-companion control protocol. It is a ticket-specific pin and does not replace the process identity, readiness, threadless runtime, authentication, or lifecycle pins.

=head1 HOW TO USE

  d2 exec prove -blv t/1254-issue595-control-protocol.t

The fixture uses a small frame limit and a two-frame queue so boundary and retry behaviour can be checked quickly without starting an external service.

=head1 WHAT USES IT

The companion process and its parent use the control channel for readiness, lifecycle commands, and bounded runtime messages. The WebSocket runtime must retain a delta when the queue reports backpressure and retry it after capacity becomes available.

=head1 EXAMPLES

Run only the protocol pin while implementing framing:

  d2 exec prove -blv t/1254-issue595-control-protocol.t

Run it with the Issue 595 companion descriptor pin:

  d2 exec prove -blv t/1245-issue595-control-pipe.t t/1254-issue595-control-protocol.t

=head1 LIMITS

This pin specifies frame encoding, decoding, and queue backpressure in the shared control channel module. It does not prove that the companion and parent use the same pipe pair for readiness or shutdown; t/1245 owns that process-level correlation. It does not prove native Windows handle inheritance. The token-first contract is covered separately by C<t/1259-issue595-control-caller.t>.

=cut
