package Developer::Dashboard::WriteSequence;

use strict;
use warnings;

our $VERSION = '6.59';

use Exporter 'import';
use Fcntl qw(:flock O_RDWR O_CREAT);
use File::Spec;

our @EXPORT_OK = qw(next_write_number);

# next_write_number($paths)
# Takes the next number from the monotonic write sequence kept
# for the paths object's state root (issue 472, limb 2). One
# counter file lives at the state root, beside the collectors
# and indicators trees, so a state root is self-contained and
# two roots never share numbers. The read, increment and
# persist happen inside one exclusive flock on the counter
# file, in the same critical section discipline as the write
# the number is taken for, so a number is never issued without
# its write landing and never issued twice. Record writes
# through the indicator store and capture writes through the
# collector store draw from this one sequence, which is what
# lets the capture-ownership tie order writes by sequence
# instead of by filesystem clock - on platforms whose file
# stamps are quantised (whole seconds on the Windows proof
# leg) causally ordered writes can share a stamp, while their
# sequence numbers always differ.
# Input: paths object (Developer::Dashboard::PathRegistry).
# Output: the next sequence number (integer, starting at 1).
sub next_write_number {
    my ($paths) = @_;
    my $file = File::Spec->catfile( $paths->state_root, 'write-sequence' );
    sysopen my $fh, $file, O_RDWR | O_CREAT
      or die "Unable to open $file: $!";
    flock $fh, LOCK_EX or die "Unable to lock $file: $!";
    seek $fh, 0, 0 or die "Unable to seek $file: $!";
    my $text = do { local $/; <$fh> };
    my $current = ( defined $text && $text =~ /(\d+)/ ) ? $1 : 0;
    my $next = $current + 1;
    seek $fh, 0, 0 or die "Unable to seek $file: $!";
    truncate $fh, 0 or die "Unable to truncate $file: $!";
    print {$fh} "$next\n" or die "Unable to write $file: $!";
    close $fh or die "Unable to close $file: $!";
    return $next;
}

1;
