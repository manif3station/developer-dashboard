use strict;
use warnings;

use FindBin;
use File::Spec;

# Load the fresh checkout lib first, ahead of the node's blib build,
# so this process runs the tip's Perl modules. Same pattern as t/05.
use lib File::Spec->catdir( $FindBin::Bin, '..', 'lib' );

use File::Temp qw(tempdir);
use Test::More;
use Time::HiRes qw(time);

use Developer::Dashboard;

# R590 pin (Michael's ruling, 4 Dec 2026): go() MUST be parallel.
# Michael's exact case: ten go callbacks, each sleeping a random time
# up to 2 seconds and reporting its number, then wait_all. If go is
# parallel, the run takes roughly the longest single sleep, not the
# sum of the sleeps, and the completion order follows the sleeps, not
# the launch order. The R589 classification established that the
# current engine dispatches the callbacks one at a time on the main
# thread, so this file fails on the current engine for exactly that
# reason.
#
# The callbacks record their completion to a file each (the number,
# the sleep drawn, the finish time) instead of printing: prints from
# parallel workers would interleave into the TAP stream and could
# not be asserted on. Files are observable under any mechanism the
# fix chooses. The loop, the random sleeps, the per-routine number
# and the exit are Michael's shape unchanged.

my $dir = tempdir( CLEANUP => 1 );

my $started = time();
foreach my $i ( 1 .. 10 ) {
    go sub {
        my $slept = rand 2;
        sleep $slept;
        my $path = File::Spec->catfile( $dir, "done-$i.txt" );
        open my $fh, '>', $path or die "cannot record completion: $!";
        print {$fh} "$slept " . ( time() - $started ) . "\n";
        close $fh;
        exit;
    };
}
wait_all;
my $elapsed = time() - $started;

my @records;
foreach my $i ( 1 .. 10 ) {
    my $path = File::Spec->catfile( $dir, "done-$i.txt" );
    next unless -e $path;
    open my $fh, '<', $path or die "cannot read completion: $!";
    my $line = <$fh>;
    close $fh;
    my ( $slept, $finished ) = split /\s+/, $line;
    push @records, { i => $i, slept => $slept, finished => $finished };
}

is( scalar(@records), 10, 'all ten go routines completed under wait_all' );

my $sum_slept = 0;
my $max_slept = 0;
foreach my $rec (@records) {
    $sum_slept += $rec->{slept};
    $max_slept = $rec->{slept} if $rec->{slept} > $max_slept;
}

# Parallel shape, part one: the wall clock is bounded by the longest
# single sleep plus scheduling slack - never by the sum of sleeps.
# The 2.5 second slack is for worker startup on a slow leg; a serial
# dispatch lands far outside this bound (6.0 seconds against a 4.4
# bound on the red run that shipped this pin, with a drawn sum of
# 11.9).
cmp_ok( $elapsed, '<=', $max_slept + 2.5,
    "elapsed $elapsed tracks the longest sleep $max_slept, not the sum $sum_slept" );

# Parallel shape, part two: completion order follows the sleeps.
# Sorted by finish time, the drawn sleeps are non-decreasing, up to
# a 0.35 second tolerance for scheduling jitter between routines
# whose draws landed close together.
my @by_finish = sort { $a->{finished} <=> $b->{finished} } @records;
my $order_violations = 0;
foreach my $k ( 1 .. $#by_finish ) {
    $order_violations++
        if $by_finish[$k]{slept} < $by_finish[ $k - 1 ]{slept} - 0.35;
}
is( $order_violations, 0,
    'completion order follows the sleeps, not the launch order' );

# The serial engine always completes in launch order. When the draws
# in launch order contain an inversion beyond the tolerance, the
# completion order must not be the launch order.
my @launch_sleeps = map { $_->{slept} } @records;
my $has_inversion = 0;
foreach my $k ( 1 .. $#launch_sleeps ) {
    $has_inversion = 1
        if $launch_sleeps[$k] < $launch_sleeps[ $k - 1 ] - 0.35;
}
my @finish_order = map { $_->{i} } @by_finish;
my $is_launch_order = join( ',', @finish_order ) eq join( ',', 1 .. 10 );
ok( !$has_inversion || !$is_launch_order,
    'completion order is not forced to launch order when the sleeps invert' );

done_testing();

=head1 NAME

t/1016-goroutine-parallel.t - go() routines run in parallel: bounded
by the longest sleep, completing in sleep order (R590).

=head1 PURPOSE

Michael ruled on 4 Dec 2026 that go() must be parallel: the whole
point of GoRoutine is parallel jobs, a replacement for fork and
threads, and an engine that runs the callbacks in sequence adds
nothing over writing the loop without go. This file pins the
required behaviour with his exact case - ten go callbacks, each
sleeping a random time up to 2 seconds and reporting its number,
then wait_all - asserting the parallel shape: the run completes in
roughly the longest single sleep rather than the sum of the
sleeps, and completion order follows the sleeps rather than the
launch order.

=head1 WHY IT EXISTS

The R589 classification established from the source that the
current engine is a single-threaded event loop: go() registers a
callback, wait_all pumps, and the callbacks dispatch one at a time
on the main thread in registration order, so Michael's script
prints 1 to 10 in exact order. That classification stands as the
evidence base; Michael's ruling overturns the design, not the
evidence. This pin is the TDD half of the change: it fails on the
sequential engine for exactly the ruled reason, and passes under
any mechanism that genuinely runs the routines concurrently.

=head1 WHEN TO USE

Run this file when changing the GoRoutine engine, the go and
wait_all implementation, or anything that decides whether routines
run concurrently. It is part of the standard test suite and runs
wherever t/ runs.

=head1 HOW TO USE

Run it like any other test file:

    prove -Ilib t/1016-goroutine-parallel.t

The test launches the ten routines exactly as in Michael's
script, except each callback records its number, its drawn sleep
and its finish time to its own file in a temporary directory
instead of printing, because prints from parallel workers would
interleave into the TAP stream. After wait_all it reads the
records back and asserts the parallel shape.

=head1 WHAT USES IT

The GoRoutine design work that follows R590 prices itself against
this pin, and the proof that carries the fix must show this file
passing on all five legs.

=head1 EXAMPLES

Michael's case, the shape this file mirrors:

    foreach my $i (1..10) {
        go sub {
            sleep rand 2;
            print "$i\n";
            exit;
        };
    }
    wait_all;
    print "Done\n";

Under the ruled behaviour the numbers print out of order, in the
order the random sleeps end, and Done follows after roughly the
longest single sleep.

=head1 EXPECTED STATE

On the sequential engine this file fails: the elapsed time tracks
the sum of the sleeps and the completion order is the launch
order. Once go() is parallel it passes in full, and it must keep
passing on every leg.

=cut
