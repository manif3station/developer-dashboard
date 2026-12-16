use strict;
use warnings;
use Test::More;
use FindBin ();

# ---------------------------------------------------------------------------
# Construction-read helpers. The Windows branch of process_running cannot
# execute on a Unix leg, so its behaviour is pinned by reading the XS source
# the way t/1136 reads its fixtures: the extraction premise is asserted as
# its own tests, and every matcher judges code lines with comments stripped,
# in the positions the behaviour has to occupy.
# ---------------------------------------------------------------------------

my $xs_path = "$FindBin::Bin/../xlib/GoRoutineProcess.xs";
my $xs = do {
    open my $fh, '<', $xs_path or die "cannot read $xs_path: $!";
    local $/;
    <$fh>;
};
ok( defined $xs && length $xs, 'premise: the GoRoutineProcess XS source is read' );

# The process_running entry runs from its signature line to its OUTPUT
# block. The premise assertions below record that the extraction is whole:
# a truncated or mis-scoped slice fails here, as a premise, rather than
# letting a later pin pass or fail on a fragment.
my ($entry) = $xs =~ /^(process_running\(pid\).*?^    RETVAL)$/ms;
ok( defined $entry, 'premise: the process_running entry is extracted whole to its OUTPUT block' );
ok( defined $entry && $entry =~ /#ifdef _WIN32/, 'premise: the extracted entry carries the Windows branch' );
ok( defined $entry && $entry =~ /kill\(\(pid_t\)pid, 0\)/,
    'premise: the extracted entry carries the POSIX branch' );

my ($win)   = defined $entry ? $entry =~ /#ifdef _WIN32(.*?)\n#else/s : ();
my ($posix) = defined $entry ? $entry =~ /#else(.*?)\n#endif/s     : ();
ok( defined $win && defined $posix, 'premise: both branches of the entry are located' );

# Strip C comments so a matcher can only be satisfied by code, never by
# comment text naming the same constants.
sub code_only {
    my ($text) = @_;
    return '' if !defined $text;
    $text =~ s{/\*.*?\*/}{}gs;
    $text =~ s{//[^\n]*}{}g;
    return $text;
}
my $win_code   = code_only($win);
my $posix_code = code_only($posix);

# The comparison and the first RETVAL assignment that follows it, judged
# together as one string ("== 1"), or undef when either is absent. Judging
# the comparison with its assignment is what keeps pins 2 and 3 honest:
# each can pass only on its own constant compared with == and assigning
# its own value - a polarity mutation that flips == to != while leaving
# the assignments in place fails, as does a swapped assignment.
sub comparison_assignment_after {
    my ( $code, $constant ) = @_;
    return "$1 $2" if $code =~ /(==|!=)\s*\Q$constant\E.*?RETVAL\s*=\s*(\d)/s;
    return undef;
}

# --- The new distinction: red at master -----------------------------------
# The failure path is the segment the NULL handle takes: from the NULL
# comparison to the end of its statement or block. (The branch's standing
# GetLastError, inside the held-handle croak, is outside this segment and
# cannot satisfy the pin.)

my $failure_segment = '';
if ( $win_code =~ /process\s*==\s*NULL\s*/g ) {
    my $rest = substr( $win_code, pos($win_code) );
    if ( $rest =~ /^\{/ ) {
        my $depth = 0;
        for my $i ( 0 .. length($rest) - 1 ) {
            my $ch = substr( $rest, $i, 1 );
            $depth++ if $ch eq '{';
            $depth-- if $ch eq '}';
            if ( $depth == 0 ) { $failure_segment = substr( $rest, 0, $i + 1 ); last; }
        }
    }
    else {
        ($failure_segment) = $rest =~ /^([^;]*;)/s;
    }
}

ok( $failure_segment =~ /GetLastError\s*\(/,
    'the Windows branch consults GetLastError on the OpenProcess failure path' );

is( comparison_assignment_after( $win_code, 'ERROR_ACCESS_DENIED' ), '== 1',
    'an access-denied OpenProcess failure reads as running (compared with ==, RETVAL = 1)' );

is( comparison_assignment_after( $win_code, 'ERROR_INVALID_PARAMETER' ), '== 0',
    'a no-such-process OpenProcess failure reads as not running (compared with ==, RETVAL = 0)' );

# --- The explicit pid 0 guard: red at master (issue 447) ------------------
# Pid 0's not-running answer on the Windows path must be stated as a
# deliberate guard ahead of OpenProcess, not inherited from the failure
# split above. The guard is pid == 0 alone: the siblings' combined
# oversized-pid half would change the oversized answer on this path,
# which the ticket forbids, so no pin here demands it.

my ($before_open) = $win_code =~ /^(.*?)OpenProcess\s*\(/s;
ok( defined $before_open && $before_open =~ /pid\s*==\s*0/,
    'the Windows branch states a pid == 0 guard ahead of the OpenProcess call' );

is( comparison_assignment_after( $win_code, '0' ), '== 0',
    'the pid == 0 guard answers not running (compared with ==, RETVAL = 0)' );

# --- The standing Windows behaviour: green at master ----------------------

ok( $win_code =~ /WaitForSingleObject\s*\(\s*process\s*,\s*0\s*\)/,
    'a held handle is judged by WaitForSingleObject with a zero wait' );
ok( $win_code =~ /result\s*==\s*WAIT_TIMEOUT\s*\?\s*1\s*:\s*0/,
    'WAIT_TIMEOUT reads as running and the signalled state as not running' );
ok( $win_code =~ /WAIT_FAILED.*?croak/s,
    'a failed wait on a held handle croaks rather than guessing' );
ok( $win_code =~ /CloseHandle\s*\(\s*process\s*\)/,
    'the judged handle is closed' );

# --- POSIX unchanged, in source -------------------------------------------

ok( $posix_code =~ /errno\s*==\s*EPERM\)\s*RETVAL\s*=\s*1/,
    'POSIX: kill success or EPERM reads as running' );
ok( $posix_code =~ /errno\s*==\s*ESRCH\)\s*RETVAL\s*=\s*0/,
    'POSIX: ESRCH reads as not running' );
ok( $posix_code =~ /else\s+croak\(/,
    'POSIX: any other errno croaks rather than guessing' );

# --- POSIX unchanged, in live behaviour ------------------------------------
# These run only where the XS bundle is built and the platform is POSIX:
# the Windows behaviour is construction-pinned above, by design of the
# ticket, and an unbuilt clone skips rather than guessing.

SKIP: {
    skip 'live pins are POSIX-only', 2 if $^O eq 'MSWin32';
    my $loaded = eval {
        require Developer::Dashboard::GoRoutine;
        Developer::Dashboard::GoRoutine->import();
        1;
    };
    skip 'the XS bundle is not built in this checkout', 2 if !$loaded;

    is( Developer::Dashboard::GoRoutine::process_running($$), 1,
        'live: this running process reads as running' );

    my $child = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'exit 0' ], {} );
    Developer::Dashboard::GoRoutine::wait_process($child);
    is( Developer::Dashboard::GoRoutine::process_running($child), 0,
        'live: a spawned and waited-for child reads as not running' );
}

done_testing();

__END__

=head1 NAME

t/1145-process-running-windows-access.t - pins for issue 439: process_running tells access denied from no such process on its Windows path

=head1 PURPOSE

Holds process_running's Windows path to the POSIX branch's distinction:
an OpenProcess failure with ERROR_ACCESS_DENIED reads as running, a
failure with ERROR_INVALID_PARAMETER reads as not running, evidenced by
a construction read of the XS source, with the POSIX behaviour pinned
unchanged beside it in source and in live runs.

=head1 WHY IT EXISTS

process_running's POSIX path distinguishes EPERM from ESRCH: a process the
caller may not signal still reads as running, and only a process that does
not exist reads as gone. Its Windows path returned not running for every
OpenProcess failure, so a live process owned by another user - which
OpenProcess refuses with ERROR_ACCESS_DENIED - read as gone. Every caller
that judges a pid outside its own spawn registry takes the misread at face
value: ActionRunner reports a live action finished, the system menu runner
reports a clean shutdown over a live worker, and the SSL watchdog can kill
the backend under a live frontend. This file pins the distinction the
Windows branch has to make, and pins the POSIX behaviour unchanged beside
it.

=head1 WHEN TO USE

Run it when xlib/GoRoutineProcess.xs changes, above all anywhere near the
process_running entry, and when the caller set of process_running is under
review. The Windows pins are construction reads, so the file runs on any
leg; the live pins run where the XS bundle is built on a POSIX platform.

=head1 HOW TO USE

Run it with prove from the repository root:

  prove -l -b t/1145-process-running-windows-access.t

The construction pins read xlib/GoRoutineProcess.xs relative to the test
file, extract the process_running entry whole (the extraction premises are
asserted first), strip C comments, and judge the Windows and POSIX branches
separately. The comparison and the first RETVAL assignment after it are
judged together for each named error constant, so the access-denied and
no-such-process pins can only pass together under a genuine split of the
failure path, with each constant compared by == to its own value.

=head1 WHAT USES IT

Nothing in the product loads this file; it is a test. It reads
xlib/GoRoutineProcess.xs and, for its live pins, Developer::Dashboard::
GoRoutine's process_running on POSIX platforms where the bundle is built.

=head1 EXAMPLES

At the master the ticket was raised from, the three distinction pins fail
and every other pin passes:

  not ok - the Windows branch consults GetLastError on the OpenProcess failure path
  not ok - an access-denied OpenProcess failure reads as running (compared with ==, RETVAL = 1)
  not ok - a no-such-process OpenProcess failure reads as not running (compared with ==, RETVAL = 0)

Once the Windows branch splits the failure path on GetLastError, the whole
file passes, with the POSIX pins green throughout.

=cut
