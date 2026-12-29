package Developer::Dashboard::WebSocket::ControlChannel;

use strict;
use warnings FATAL => 'all';

use Encode qw(decode FB_CROAK);
use JSON::XS ();

our $VERSION = '6.59';

# new(%args)
# Creates a bounded WebSocket companion control-frame codec and FIFO queue.
# Input: optional positive max_frame_bytes and max_queue_frames integers.
# Output: a ControlChannel object configured with UTF-8 JSON encoding.
sub new {
    my ( $class, %args ) = @_;
    my $max_frame_bytes = defined $args{max_frame_bytes} ? $args{max_frame_bytes} : 1_048_576;
    my $max_queue_frames = defined $args{max_queue_frames} ? $args{max_queue_frames} : 128;
    die "max_frame_bytes must be a positive integer\n"
      if $max_frame_bytes !~ /\A[1-9][0-9]*\z/;
    die "max_queue_frames must be a positive integer\n"
      if $max_queue_frames !~ /\A[1-9][0-9]*\z/;

    return bless {
        json            => JSON::XS->new->utf8(1)->canonical(1),
        max_frame_bytes => 0 + $max_frame_bytes,
        max_queue_frames => 0 + $max_queue_frames,
        queue           => [],
    }, $class;
}

# encode_frame($message)
# Serialises one control record to a bounded length-prefixed byte frame.
# Input: a hash reference containing one control record.
# Output: a four-byte network-order length followed by UTF-8 JSON bytes.
sub encode_frame {
    my ( $self, $message ) = @_;
    die "Control frame message must be a hash reference\n"
      if ref $message ne 'HASH';
    my $payload = eval { $self->{json}->encode( _json_character_values($message) ) };
    if ( !defined $payload ) {
        my $error = $@ || 'unknown JSON encoding error';
        chomp $error;
        die "Control frame JSON encoding failed: $error\n";
    }
    my $length = length $payload;
    die "Control frame size $length exceeds limit $self->{max_frame_bytes}\n"
      if $length > $self->{max_frame_bytes};
    return pack( 'N', $length ) . $payload;
}

# _json_character_values($value)
# Converts unflagged non-ASCII UTF-8 byte strings in a control record into
# character scalars before JSON encoding, recursively preserving references.
# Input: scalar, array, or hash value from a control record. Output: copied
# structure with UTF-8 text represented as characters, or a clear decode error.
sub _json_character_values {
    my ($value) = @_;
    if ( !ref $value ) {
        return $value if !defined $value || utf8::is_utf8($value)
          || $value !~ /[^\x00-\x7F]/;
        my $decoded = eval { decode( 'UTF-8', $value, FB_CROAK ) };
        die "Control frame text is not valid UTF-8: " . ( $@ || 'decode failed' )
          if !defined $decoded;
        return $decoded;
    }
    if ( ref $value eq 'ARRAY' ) {
        return [ map { _json_character_values($_) } @{$value} ];
    }
    if ( ref $value eq 'HASH' ) {
        my %decoded;
        for my $key ( keys %{$value} ) {
            my $decoded_key = _json_character_values($key);
            $decoded{$decoded_key} = _json_character_values( $value->{$key} );
        }
        return \%decoded;
    }
    return $value;
}

# decode_frame($frame)
# Decodes exactly one bounded length-prefixed UTF-8 JSON control record.
# Input: a scalar containing one complete frame.
# Output: the decoded control record hash reference, or dies on malformed data.
sub decode_frame {
    my ( $self, $frame ) = @_;
    die "Control frame header is truncated\n"
      if !defined $frame || ref $frame || length($frame) < 4;
    my $declared = unpack( 'N', substr( $frame, 0, 4 ) );
    die "Control frame size $declared exceeds limit $self->{max_frame_bytes}\n"
      if $declared > $self->{max_frame_bytes};
    my $payload = substr( $frame, 4 );
    die "Control frame payload is truncated\n"
      if length($payload) < $declared;
    die "Control frame has trailing bytes after one complete payload\n"
      if length($payload) > $declared;

    my $message = eval { $self->{json}->decode($payload) };
    if ( !defined $message ) {
        my $error = $@ || 'decoded JSON was not an object';
        chomp $error;
        die "Control frame JSON decode failed: $error\n";
    }
    die "Control frame JSON must be an object\n"
      if ref $message ne 'HASH';
    return $message;
}

# enqueue($frame)
# Validates an encoded control frame and adds it to the bounded FIFO without
# discarding it on pressure. Input: a scalar containing one encoded frame.
# Output: 'queued' when accepted or 'backpressure' when the caller must retry.
sub enqueue {
    my ( $self, $frame ) = @_;
    die "Control queue frame must be a scalar\n"
      if !defined $frame || ref $frame;
    $self->decode_frame($frame);
    return 'backpressure' if @{ $self->{queue} } >= $self->{max_queue_frames};
    push @{ $self->{queue} }, $frame;
    return 'queued';
}

# dequeue()
# Removes the oldest accepted frame from the control FIFO.
# Input: none.
# Output: the oldest frame, or undef when the queue is empty.
sub dequeue {
    my ($self) = @_;
    return shift @{ $self->{queue} };
}

1;

__END__

=head1 NAME

Developer::Dashboard::WebSocket::ControlChannel - bound private companion messages

=head1 PURPOSE

This module encodes and decodes the framed messages exchanged between the
WebSocket parent and companion process, and provides a bounded FIFO for
outgoing frames.

=head1 WHY IT EXISTS

Issue 595 moves WebSocket serving out of the parent interpreter. The private
pipe pair must have explicit message boundaries, a byte limit, loud malformed
input errors, and backpressure that keeps the caller-owned frame available for
retry. This module owns that protocol so the process boundary does not depend
on unbounded or implicit reads.

=head1 WHEN TO USE

Use this module when adding or changing a parent-companion control message,
validating a complete frame, or applying bounded queue backpressure. Do not use
the codec as an authentication decision; process identity and token-first
authentication belong to the companion launcher protocol.

=head1 HOW TO USE

Construct a channel with optional frame and queue limits, encode a hash
reference, and decode exactly one frame:

  my $channel = Developer::Dashboard::WebSocket::ControlChannel->new(
      max_frame_bytes => 65536,
      max_queue_frames => 64,
  );
  my $frame = $channel->encode_frame({ type => 'ready', port => 9001 });
  my $record = $channel->decode_frame($frame);

When the queue reports C<backpressure>, retain and retry the frame after a
successful dequeue. C<enqueue> validates the complete frame before retaining
it, so malformed, truncated, trailing, and oversized bytes fail loudly and
cannot bypass the configured per-frame memory bound. Encoding and decoding
errors are fatal protocol errors and must be surfaced to the caller.

=head1 WHAT USES IT

The Issue 595 WebSocket companion and its parent use this module for readiness,
bounded status records, lifecycle messages, and runtime deltas. The companion
process layer is responsible for writing and reading complete frames from the
inherited pipe descriptors.

=head1 EXAMPLES

Encode and decode a ready record:

  my $wire = $channel->encode_frame({ type => 'ready', port => 9001 });
  my $ready = $channel->decode_frame($wire);

Keep a delta pending when the queue is full:

  my $wire = $channel->encode_frame({ type => 'delta', sequence => 7 });
  my $result = $channel->enqueue($wire);
  if ( $result eq 'backpressure' ) {
      my $sent = $channel->dequeue;
      $result = $channel->enqueue($wire);
  }

=head1 LIMITS

The queue is in-memory and single-owner; it does not provide concurrent access
or pipe I/O. Each frame is one JSON object. Multi-frame streams must read the
four-byte header and the declared payload before calling C<decode_frame>.

=cut
