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

__END__

=head1 NAME

Developer::Dashboard::WriteSequence - monotonic write sequence for one state root

=head1 SYNOPSIS

  use Developer::Dashboard::WriteSequence qw(next_write_number);
  my $number = next_write_number($paths);

=head1 DESCRIPTION

Provides C<next_write_number>, the single home for the monotonic
write sequence each state root keeps (issue 472, limb 2). One
counter file, C<write-sequence>, lives at the state root beside
the collectors and indicators trees; every call reads,
increments and persists it inside one exclusive C<flock> on the
counter file, and returns the new number. Record writes through
C<Developer::Dashboard::IndicatorStore> take a number inside the
record's own lock and carry it in the record as C<write_seq>;
capture writes through C<Developer::Dashboard::Collector> take
a number before the capture file is written and keep it in a
C<last_run.seq> sidecar beside the filed capture. The
capture-ownership tie in C<Developer::Dashboard::SystemMenu>
orders writes by these numbers instead of by filesystem clock.

=head1 PURPOSE

Give every write to a state root a position in one causal
order that never depends on the platform's clock granularity,
so a reader comparing two writes can always tell which landed
first - including on platforms whose file modification stamps
are quantised to whole seconds, where two causally ordered
writes routinely share a stamp and no clock reading can order
them.

=head1 WHY IT EXISTS

The capture-ownership tie originally ordered sibling record
writes by file modification time. On the Windows proof leg the
stored stamps are whole seconds: any two writes inside one
second read equal, the tie's stable sort kept listing order,
and the wrong record was named the capture's owner (build 904,
t/1156 test 56, while macOS and ARM64 passed the same head).
No finer clock read exists on that platform - the stamps
themselves are whole seconds - and withholding on a stamp tie
would withhold genuinely own captures wholesale there, so the
evidence itself had to change: a counter the store keeps,
advanced under lock in the same critical section discipline as
the writes it numbers, is exact on every platform. Writes
predating the numbering carry no number; readers treat them as
unnumbered, sorting before every numbered write and ordering
among themselves by the old stamp rule, so a mixed store
degrades to the previous behaviour for its old writes and is
exact from the first numbered write onward, with no migration
step.

=head1 WHEN TO USE

Any code path that persists a write into a state root whose
causal order against other writes matters to a later reader
should take its number from this module inside the write's own
critical section, rather than relying on the file's
modification stamp. Today that is exactly the indicator
record write and the collector capture write; a new writer
that joins the same ordering (anything the ownership tie or a
successor judgement must order against records and captures)
takes a number the same way.

=head1 HOW TO USE

  use Developer::Dashboard::WriteSequence qw(next_write_number);
  my $number = next_write_number($paths);

C<$paths> is the C<Developer::Dashboard::PathRegistry> object
for the state root being written to; the counter belongs to
that root, so two roots never share numbers and copying or
wiping a root takes its counter with it. The call dies when
the counter file cannot be opened, locked or written - a
number is never issued without the counter landing, and never
issued twice. Callers store the returned number with the write
it numbers (in the record, for indicator writes; in the
C<last_run.seq> sidecar, for captures) and treat a write with
no stored number as unnumbered.

=head1 WHAT USES IT

C<Developer::Dashboard::IndicatorStore> (C<set_indicator>,
taking the number inside the record's per-indicator lock on
every write and storing it as the record's C<write_seq>);
C<Developer::Dashboard::Collector> (C<write_result>, taking
the capture's number before C<last_run> is written and storing
it in the C<last_run.seq> sidecar). The numbers are read by
C<Developer::Dashboard::SystemMenu>'s capture-ownership tie,
which orders the filed capture and the candidate sibling
records by sequence.

=head1 EXAMPLES

Taking a number for a record write, inside the write's lock:

  $data{write_seq} = next_write_number( $self->{paths} );
  $paths->atomic_write_secure( $tmp, $file, json_encode( \%data ) );

Taking a number for a capture and keeping it beside the
capture file:

  my $capture_seq = next_write_number( $self->{paths} );
  $self->_atomic_write_text( $paths->{last_run}, $timestamp . "\n" );
  $self->_atomic_write_text(
      File::Spec->catfile( $dir, 'last_run.seq' ),
      $capture_seq . "\n" );

Two successive calls against one state root return successive
numbers, whatever the wall clock does in between:

  my $first  = next_write_number($paths);   # e.g. 41
  my $second = next_write_number($paths);   # always 42

=cut
