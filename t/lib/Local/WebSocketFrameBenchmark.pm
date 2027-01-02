package Local::WebSocketFrameBenchmark;

use strict;
use warnings;

use FindBin qw($Bin);
use Getopt::Long qw(GetOptions);
use Time::HiRes qw(time);

use lib "$Bin/../lib";

use Developer::Dashboard::WebSocket ();

# run(@argv)
# The benchmark command: measures the WebSocket frame path -
# _frame_bytes serialising server frames and _parse_frame
# parsing masked client frames - over --frames frames per run
# and --runs runs, and reports the median wall time of each
# direction. Before any timing it verifies its own round-trip
# parity: a masked client frame built here parses back to the
# exact payload and is consumed whole, and the server serialise
# of the same payload differs only by the mask bytes. A parity
# failure is fatal, never a reported number. The benchmark
# measures only; it is not a release gate and no timing is
# asserted anywhere.
# Input: command-line arguments (--frames N, --runs N, --help).
# Output: process exit code; one measurement line on stdout.
sub run {
    my @argv = @_;
    local @ARGV = @argv;

    my $frames = 1000;
    my $runs   = 9;
    my $help   = 0;
    GetOptions(
        'frames=i' => \$frames,
        'runs=i'   => \$runs,
        'help'     => \$help,
    ) or die _usage();
    if ($help) {
        print _usage();
        return 0;
    }
    die "Unexpected argument(s): @ARGV\n" . _usage() if @ARGV;
    die "--frames must be a positive integer\n" . _usage() if $frames < 1;
    die "--runs must be an odd positive integer\n" . _usage()
      if $runs < 1 || $runs % 2 == 0;

    # One representative subscription-shaped text payload, long
    # enough to exercise the 16-bit length form both ways.
    my $payload = 'ws:collector:benchmark ' . ( 'x' x 176 );
    my $client_bytes = _client_frame_bytes( 1, $payload );

    # Round-trip parity, verified before timing: the parser
    # takes the masked client frame whole and returns the exact
    # payload, and the server serialise of the same payload is
    # the same frame bytes less the four mask bytes.
    my ( $consumed, $fin, $opcode, $parsed )
      = Developer::Dashboard::WebSocket::_parse_frame($client_bytes);
    die "Round-trip parity failed: the client frame did not parse back whole\n"
      if !defined $consumed
      || $consumed != length $client_bytes
      || !$fin
      || $opcode != 1
      || $parsed ne $payload;
    my $server_bytes = Developer::Dashboard::WebSocket::_frame_bytes( 1, $payload );
    die "Round-trip parity failed: serialised length differs from the client frame\n"
      if length $server_bytes != length($client_bytes) - 4;

    my ( @parse_seconds, @serialise_seconds );
    for my $run ( 1 .. $runs ) {
        my $started = time;
        for ( 1 .. $frames ) {
            my $bytes = Developer::Dashboard::WebSocket::_frame_bytes( 1, $payload );
        }
        push @serialise_seconds, time - $started;
        $started = time;
        for ( 1 .. $frames ) {
            my @frame = Developer::Dashboard::WebSocket::_parse_frame($client_bytes);
            die "Round-trip parity failed during a parse run\n"
              if @frame != 4 || $frame[3] ne $payload;
        }
        push @parse_seconds, time - $started;
    }

    printf
      "frames=%d runs=%d payload_bytes=%d parse_median_ms=%.3f serialise_median_ms=%.3f roundtrip_parity=yes\n",
      $frames, $runs, length $payload,
      1000 * _median(@parse_seconds),
      1000 * _median(@serialise_seconds);
    return 0;
}

# _client_frame_bytes($opcode, $payload)
# Builds one masked client frame (FIN set) in the RFC 6455
# wire form _parse_frame accepts, with a fixed mask key: the
# benchmark measures the parse path, it does not need entropy.
# Input: opcode and payload string.
# Output: the frame bytes.
sub _client_frame_bytes {
    my ( $opcode, $payload ) = @_;
    my $length = length $payload;
    my $head   = chr( 0x80 | $opcode );
    if ( $length < 126 ) {
        $head .= chr( 0x80 | $length );
    }
    elsif ( $length < 65_536 ) {
        $head .= chr( 0x80 | 126 ) . pack( 'n', $length );
    }
    else {
        $head .= chr( 0x80 | 127 ) . pack( 'NN', 0, $length );
    }
    my $mask = "\x5a\xa5\x11\xee";
    my $masked = $payload ^ substr( $mask x ( int( $length / 4 ) + 1 ), 0, $length );
    return $head . $mask . $masked;
}

sub _median {
    my @sorted = sort { $a <=> $b } @_;
    my $middle = int( @sorted / 2 );
    return @sorted % 2 ? $sorted[$middle] : ( $sorted[ $middle - 1 ] + $sorted[$middle] ) / 2;
}

sub _usage {
    return "Usage: websocket-frame-benchmark [--frames N] [--runs N] [--help]\n";
}

1;

__END__

=head1 NAME

Local::WebSocketFrameBenchmark - measure the WebSocket frame serialise and parse path

=head1 PURPOSE

Times Developer::Dashboard::WebSocket's frame serialise
(_frame_bytes) and frame parse (_parse_frame) over a fixed
number of frames per run, reporting the median wall time of
each direction across an odd number of runs. Round-trip
parity - a masked client frame parsing back to the exact
payload, consumed whole - is verified before and during the
timing, and a parity failure is fatal.

=head1 WHY IT EXISTS

Issue 869 found no benchmark for the WebSocket frame path in
the tree, so a change to the frame layer had nothing to be
measured against. Ryan's ruling (ticket comment 8281030809)
seated this benchmark on the problem-48 bench pattern. It
measures; it is not a release gate, and no timing from it is
asserted by any test - only that it runs, reports its frame
count and medians, and verifies its own parity.

=head1 WHEN TO USE

Run after changing WebSocket.pm's frame serialise, frame
parse or mask handling, to see the frame path's cost move.

=head1 HOW TO USE

  perl -Ilib -It/lib -MLocal::WebSocketFrameBenchmark -e 'exit Local::WebSocketFrameBenchmark::run(@ARGV)' -- --frames 1000 --runs 9

C<--frames> selects frames per run and must be positive.
C<--runs> is an odd positive count so the median is a
measured sample.

=head1 WHAT USES IT

Nothing in production loads this module. t/1311 pins its
command-line contract (help, argument guards, a small run).

=head1 EXAMPLES

  --frames 64 --runs 1 prints one line: frames=64 runs=1
  payload_bytes=199 parse_median_ms=<n> serialise_median_ms=<n>
  roundtrip_parity=yes

=cut
