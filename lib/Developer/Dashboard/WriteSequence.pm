package Developer::Dashboard::WriteSequence;

use strict;
use warnings;

our $VERSION = '6.59';

use Exporter 'import';
use Fcntl qw(:flock);
use File::Spec;
use Time::HiRes qw(time);

our @EXPORT_OK = qw(next_write_number destination_state_root);

my $_counter_tmp_seq = 0;

# destination_state_root($dir)
# The state root holding a collector or indicator
# destination directory: the directory two components up
# (<root>/collectors/<name> or <root>/indicators/<name>).
# Components are removed from the string itself, so the
# prefix stands exactly as resolved - a UNC share, a
# drive, an extended-length prefix, a POSIX root or a
# relative path - where splitdir and catdir would drop or
# collapse it. Shared by both writers, one root per write.
# Input: destination directory string.
# Output: its state root string.
sub _path_separator {
    my ($path) = @_;

    # Shape decides, so a Windows path reads the same on
    # any platform and a literal backslash in a POSIX name
    # is never a separator: UNC, extended-length, drive
    # and backslash-rooted shapes are Windows, as is every
    # path on Windows itself.
    return qr{[\\/]}
      if $^O eq 'MSWin32'
      || $path =~ /\A(?:\\\\|[A-Za-z]:|\\[^\\])/;
    return qr{/};
}

sub destination_state_root {
    my ($dir) = @_;
    my $sep = _path_separator($dir);
    $dir =~ s{$sep+\z}{};
    for ( 1 .. 2 ) {
        $dir =~ s{$sep(?:(?!$sep).)+\z}{}s
          or $dir =~ s{(?:(?!$sep).)+\z}{}s;
    }
    return '\\' if $dir eq '' && $_[0] =~ /\A\\/;
    return '/' if $dir eq '' && $_[0] =~ m{\A/};
    return $dir . '\\' if $dir =~ /\A[A-Za-z]:\z/;
    return $dir eq '' ? '.' : $dir;
}

# next_write_number($paths)
# Takes the next number from the monotonic write sequence kept
# for the paths object's state root (issue 472, limb 2). One
# counter file lives at the state root, beside the collectors
# and indicators trees, so a state root is self-contained and
# two roots never share numbers. The update is crash-safe: a
# separate, stable lock file (write-sequence.lock, itself never
# replaced) carries the exclusive flock; under it the current
# value is read, the next value is written complete to a
# per-writer temporary file and atomically renamed over the
# counter file, so the counter is never observed empty or torn
# once it has held a value and no number is ever reissued -
# an update that cannot complete leaves the previous value
# intact. Record writes through the indicator store and
# capture writes through the collector store draw from this
# one sequence, which is what lets the capture-ownership tie
# order writes by sequence instead of by filesystem clock -
# on platforms whose file stamps are quantised (whole seconds
# on the Windows proof leg) causally ordered writes can share
# a stamp, while their sequence numbers always differ. A
# number is meaningful only inside its counter domain (the
# state root it was issued in); callers carry the domain
# (the paths object's state_root_key) alongside the number.
# Input: paths object (Developer::Dashboard::PathRegistry).
# Output: the next sequence number (integer, starting at 1);
# in list context, the number and its counter domain together.
sub next_write_number {
    my ( $paths, $pinned_root ) = @_;
    my $root = defined $pinned_root ? $pinned_root : $paths->state_root;

    # The domain comes from the pinned root itself - its
    # final component is the state root key - never a
    # second runtime resolution a nearer layer could move.
    my $sep = _path_separator($root);
    my ($domain) = $root =~ m{((?:(?!$sep).)+)$sep*\z}s;
    my $file = File::Spec->catfile( $root, 'write-sequence' );
    my $lock = File::Spec->catfile( $root, 'write-sequence.lock' );
    open my $lock_fh, '>>', $lock or die "Unable to open $lock: $!";
    flock $lock_fh, LOCK_EX or die "Unable to lock $lock: $!";
    my $current = 0;
    if ( -e $file || -l $file ) {
        # A counter that stands is never reset: one that
        # cannot be opened, or whose contents are not a
        # bare number, fails the call and is preserved,
        # because numbers already carried by records and
        # captures must never be issued again. Only a
        # counter that does not exist at all may start
        # from zero.
        open my $in, '<:raw', $file
          or die "Unable to read the standing counter $file: $!";
        my $text = do { local $/; <$in> };
        close $in;
        die "The standing counter $file does not hold a number"
          if !defined $text || $text !~ /\A(\d+)\s*\z/;
        $current = $1;
    }
    my $digits = "$current";
    $digits =~ s/\A0+(?=\d)//;
    my $maximum = '18446744073709551615';
    die "The standing counter $file is at its maximum"
      if length($digits) > length($maximum)
      || ( length($digits) == length($maximum)
        && $digits ge $maximum );
    my $next = $current + 1;
    my $tmp = sprintf '%s.%s.%s.%s.pending', $file, $$, time,
      ++$_counter_tmp_seq;
    $paths->atomic_write_secure( $tmp, $file, "$next\n" );
    close $lock_fh or die "Unable to close $lock: $!";
    # Number and domain travel together: the domain is
    # the counter's own, read before the number issues,
    # so a nearer layer appearing afterwards cannot
    # relabel the sequence.
    return wantarray ? ( $next, $domain ) : $next;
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
the collectors and indicators trees. The update is crash-safe:
a separate stable lock file, C<write-sequence.lock>, carries
the exclusive C<flock>; under it the current value is read and
the next value is written complete to a per-writer temporary
file and atomically renamed over the counter file, so the
counter is never observed empty or torn once it has held a
value, an update that cannot complete leaves the previous
value intact, and no number is ever reissued. Record writes
through C<Developer::Dashboard::IndicatorStore> take a number
inside the record's own lock and carry it in the record as
C<write_seq>, together with the counter domain as
C<write_domain>. Capture writes through
C<Developer::Dashboard::Collector> take a number before the
capture is published and publish it, with its domain, in the
status write alongside the capture marker's own value and in
the sidecar beside the marker, so the pair a reader is handed
belongs to one generation: the tie accepts the number only
on three-way consistency - status, sidecar and marker
agreeing. The capture-ownership
tie in C<Developer::Dashboard::SystemMenu> orders writes by
these numbers, compared only inside one counter domain,
instead of by filesystem clock.

=head1 FUNCTIONS

=head2 next_write_number($paths)

Returns the next sequence number for the state root $paths
names, and persists it as the counter's new standing value
before returning. The first number issued in a root is 1.
In list context it returns the number and its counter
domain together, the domain taken from the pinned counter
root itself, so no second runtime resolution can relabel
the sequence; callers carrying a domain use that pair.
An optional pinned root issues from that destination
counter, one root per write. A counter at its maximum
fails before persisting anything.

The counter is never reset. Only a counter file that does
not exist at all starts from zero: a counter that stands but
cannot be opened, or whose contents are not a bare number,
fails the call with an exception and is left exactly as it
stood, because numbers already carried by records and
captures must never be issued again. The call likewise dies
when the lock file cannot be opened or locked, or when the
new value cannot be written - no number is ever issued
without the counter landing, and none is issued twice.

The update is crash-safe: under the exclusive flock on the
separate stable lock file, the next value is written
complete to a per-writer temporary file and atomically
renamed over the counter file, so an interrupted update
leaves the previous value intact and the counter is never
observed empty or torn once it has held a value.

=head2 destination_state_root($dir)

Returns the state root holding a collector or indicator
destination directory, two components up. Components are
removed from the string itself, so the prefix stands
exactly as resolved: a UNC share, a drive, an
extended-length prefix, a POSIX root or a relative path.
Both writers share it, so a write's counter is always its
destination root's counter.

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
the writes it numbers, is exact on every platform. Three hardening
findings from the PR 483 recheck shaped the final
form: the capture's number is published with the marker's own
value in one status write and is accepted only while the two
agree, rather than standing as a separate sidecar write a
reader could pair with a newer marker, so a reader is never
handed a new marker with the previous capture's number;
numbers carry their counter domain
and compare only inside it, because the layered state roots
each keep their own counter and a number from one root says
nothing about a write in another (a cross-domain pair falls
back to the timestamp ordering); and the counter update
itself is crash-safe, as described above, where the first
implementation truncated the counter file in place and a
process stopped in that window would have left it empty and
reissued sequence 1. Writes predating the numbering carry no
number; readers treat them as unnumbered, sorting before
every numbered write and ordering among themselves by the old
stamp rule, so a mixed store degrades to the previous
behaviour for its old writes and is exact from the first
numbered write onward, with no migration step.

=head1 WHEN TO USE

Any code path that persists a write into a state root whose
causal order against other writes matters to a later reader
should take its number from this module inside the write's own
critical section, rather than relying on the file's
modification stamp. Today that is exactly the indicator
record write and the collector capture write; a new writer
that joins the same ordering (anything the ownership tie or a
successor judgement must order against records and captures)
takes a number the same way, and carries the state root's
domain (C<state_root_key>) alongside it.

=head1 HOW TO USE

  use Developer::Dashboard::WriteSequence qw(next_write_number);
  my $number = next_write_number($paths);

C<$paths> is the C<Developer::Dashboard::PathRegistry> object
for the state root being written to; the counter belongs to
that root, so two roots never share numbers and copying or
wiping a root takes its counter with it. The call dies when
the lock or counter file cannot be opened, locked or written -
a number is never issued without the counter landing, and
never issued twice. Callers store the returned number with
the write it numbers, together with its counter domain (in
the record's C<write_seq> and C<write_domain>, for indicator
writes; in the capture's status beside the marker's value,
for captures) and treat a write with no stored number as
unnumbered.

=head1 WHAT USES IT

C<Developer::Dashboard::IndicatorStore> (C<set_indicator>,
taking the number inside the record's per-indicator lock on
every write and storing it as the record's C<write_seq> with
the domain as C<write_domain>);
C<Developer::Dashboard::Collector> (C<write_result>, taking
the capture's number before the capture is published and
publishing it, with its domain, in the status write beside
the marker's value). The numbers are read by
C<Developer::Dashboard::SystemMenu>'s capture-ownership tie,
which orders the filed capture and the candidate sibling
records by sequence within one domain.

=head1 EXAMPLES

Taking a number for a record write, inside the write's lock:

  ( $data{write_seq}, $data{write_domain} ) =
    next_write_number( $self->{paths}, $destination_root );
  $paths->atomic_write_secure( $tmp, $file, json_encode( \%data ) );

Taking a number for a capture and publishing it with the
marker's value as one generation, in the status write:

  my ( $capture_seq, $domain ) =
    next_write_number( $self->{paths}, $destination_root );
  # ... and in write_result's status update, beside last_run:
  #   capture_seq    => $capture_seq,
  #   capture_domain => $domain,

Two successive calls against one state root return successive
numbers, whatever the wall clock does in between:

  my $first  = next_write_number($paths);   # e.g. 41
  my $second = next_write_number($paths);   # always 42

=cut
