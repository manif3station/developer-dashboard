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

# R590 pin, amended (Michael's ruling, 4 Dec 2026): go() MUST be
# parallel. The pin is written against the GoRoutine specification
# (G1 to G8, saved with the ruling), requirement by requirement, and
# every test names the requirement it pins:
#   G1 launch returns immediately
#   G2 independent progress
#   G3 blocking isolation (the defining guarantee)
#   G4 concurrency in time (Michael's exact case)
#   G5 parallelism where the machine allows (coarse - see its block)
#   G6 cheap (smoke form - see its block)
#   G7 channels synchronise the two sides
#   G8 wait_all collects all, imposes no order, returns neither
#      early nor late
# The R589 classification established that the current engine
# dispatches the callbacks one at a time on the main thread, so
# G2, G3, G4 and G5 fail on it; G1, G6, G7 and G8 pin behaviour the
# design must preserve.
#
# Callbacks record observations to files (numbers, drawn sleeps,
# timestamps) instead of printing: prints from parallel workers
# would interleave into the TAP stream and could not be asserted
# on. Files are observable under any mechanism the fix chooses.

my $dir = tempdir( CLEANUP => 1 );
my $seq = 0;

sub _record {
    my ( $name, $text ) = @_;
    my $path = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $path or die "cannot record $name: $!";
    print {$fh} $text;
    close $fh;
    return;
}

sub _read_record {
    my ($name) = @_;
    my $path = File::Spec->catfile( $dir, $name );
    return undef unless -e $path;
    open my $fh, '<', $path or die "cannot read $name: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    return $text;
}

# --- G1: launch returns immediately --------------------------------
# Five routines whose bodies each sleep a full second: the launches
# themselves must come back in a small fraction of that.
{
    my $launch_start = time();
    foreach my $i ( 1 .. 5 ) {
        go sub {
            sleep 1;
            _record( "g1-$i.txt", 'done' );
            exit;
        };
    }
    my $launch_elapsed = time() - $launch_start;
    cmp_ok( $launch_elapsed, '<', 0.5,
        'G1: go returns immediately, without running the callback' );
    wait_all;
}

# --- G2: independent progress --------------------------------------
# A long routine, a progress routine marking six times, and a short
# routine, launched in that order. Under independent progress the
# short routine finishes and every progress mark lands before the
# long routine finishes.
{
    my $t0 = time();
    go sub {
        sleep 1.6;
        _record( 'g2-long.txt', sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    go sub {
        my $marks = '';
        foreach my $k ( 1 .. 6 ) {
            sleep 0.15;
            $marks .= sprintf( "%.3f\n", time() - $t0 );
        }
        _record( 'g2-progress.txt', $marks );
        exit;
    };
    go sub {
        sleep 0.3;
        _record( 'g2-short.txt', sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    wait_all;
    my $long_at  = _read_record('g2-long.txt');
    my $short_at = _read_record('g2-short.txt');
    my @marks    = split /\n/, _read_record('g2-progress.txt');
    cmp_ok( $short_at, '<', $long_at,
        'G2: a short routine finishes before an earlier long one' );
    cmp_ok( $marks[-1], '<', $long_at,
        'G2: progress marks all land before the long routine finishes' );
}

# --- G3: blocking isolation ----------------------------------------
# Routine A blocks in a 3 second sleep; routine B sleeps 0.2. B must
# finish on its own timescale, not after A. Sleep is the blocking
# call on purpose: a channel wait yields by design on the current
# engine, so it could not show the failure the specification names.
{
    my $t0 = time();
    go sub {
        sleep 3;
        _record( 'g3-a.txt', sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    go sub {
        sleep 0.2;
        _record( 'g3-b.txt', sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    wait_all;
    my $a_at = _read_record('g3-a.txt');
    my $b_at = _read_record('g3-b.txt');
    cmp_ok( $b_at, '<', 1.0,
        'G3: a routine blocked in sleep does not stall the others' );
    cmp_ok( $b_at, '<', $a_at,
        'G3: the unblocked routine finishes first' );
}

# --- G4: concurrency in time (Michael's exact case) ----------------
# Ten go callbacks, each sleeping a random time up to 2 seconds and
# reporting its number, then wait_all - with each completion
# recorded to a file, as the header explains.
my ( $g4_elapsed, $g4_max_slept, @g4_records );
{
    my $started = time();
    foreach my $i ( 1 .. 10 ) {
        go sub {
            my $slept = rand 2;
            sleep $slept;
            _record( "g4-$i.txt",
                "$slept " . sprintf( '%.3f', time() - $started ) );
            exit;
        };
    }
    wait_all;
    $g4_elapsed = time() - $started;
    foreach my $i ( 1 .. 10 ) {
        my ( $slept, $finished ) = split /\s+/, _read_record("g4-$i.txt");
        push @g4_records,
            { i => $i, slept => $slept + 0, finished => $finished + 0 };
    }
    $g4_max_slept = 0;
    my $sum_slept = 0;
    foreach my $rec (@g4_records) {
        $sum_slept += $rec->{slept};
        $g4_max_slept = $rec->{slept} if $rec->{slept} > $g4_max_slept;
    }

    # The wall clock is bounded by the longest single sleep plus
    # scheduling slack - never by the sum of sleeps. The 2.5 second
    # slack is for worker startup on a slow leg; a serial dispatch
    # lands far outside this bound (6.0 seconds against a 4.4 bound
    # on the first red run, with a drawn sum of 11.9).
    cmp_ok( $g4_elapsed, '<=', $g4_max_slept + 2.5,
        "G4: elapsed $g4_elapsed tracks the longest sleep $g4_max_slept, not the sum $sum_slept"
    );

    # Completion order follows the sleeps: sorted by finish time,
    # the drawn sleeps are non-decreasing, up to a 0.35 second
    # tolerance for scheduling jitter between close draws.
    my @by_finish = sort { $a->{finished} <=> $b->{finished} } @g4_records;
    my $order_violations = 0;
    foreach my $k ( 1 .. $#by_finish ) {
        $order_violations++
            if $by_finish[$k]{slept} < $by_finish[ $k - 1 ]{slept} - 0.35;
    }
    is( $order_violations, 0,
        'G4: completion order follows the sleeps, not the launch order' );

    # The serial engine always completes in launch order. When the
    # draws in launch order contain an inversion beyond the
    # tolerance, the completion order must not be the launch order.
    my @launch_sleeps = map { $_->{slept} } @g4_records;
    my $has_inversion = 0;
    foreach my $k ( 1 .. $#launch_sleeps ) {
        $has_inversion = 1
            if $launch_sleeps[$k] < $launch_sleeps[ $k - 1 ] - 0.35;
    }
    my @finish_order = map { $_->{i} } @by_finish;
    my $is_launch_order = join( ',', @finish_order ) eq join( ',', 1 .. 10 );
    ok( !$has_inversion || !$is_launch_order,
        'G4: completion order is not forced to launch order when the sleeps invert'
    );
}

# --- G8: wait_all collects all and waits properly -------------------
is( scalar(@g4_records), 10,
    'G8: wait_all collects completion of all started routines' );
cmp_ok( $g4_elapsed, '>=', $g4_max_slept - 0.35,
    'G8: wait_all does not return before the longest routine finishes' );

# --- G5: parallelism where the machine allows -----------------------
# Coarse and leg-sensitive, and the pin says so: this is not a
# precision gate. Four routines each burn about 1.2 seconds of CPU
# (a wall-bounded spin, so the serial total is a predictable 4.8).
# Spread across cores they finish in about the single workload;
# run one at a time they take the sum. The 3.0 bound sits between
# the two with room for a loaded leg on the parallel side.
{
    my $started = time();
    foreach my $i ( 1 .. 4 ) {
        go sub {
            my $until = time() + 1.2;
            my $x     = 0;
            while ( time() < $until ) {
                $x += sqrt($_) foreach 1 .. 2000;
            }
            _record( "g5-$i.txt", 'done' );
            exit;
        };
    }
    wait_all;
    my $elapsed = time() - $started;
    cmp_ok( $elapsed, '<', 3.0,
        "G5: four CPU-bound routines spread across cores (elapsed $elapsed against a serial 4.8)"
    );
}

# --- G6: cheap, smoke form ------------------------------------------
# The specification sets no performance budget for G6, so this pin
# asserts only what the words support without inventing a number:
# routines can be started at scale and every one completes under
# wait_all. It is a smoke assertion, named for what it is.
{
    foreach my $i ( 1 .. 200 ) {
        go sub {
            _record( "g6-$i.txt", 'done' );
            exit;
        };
    }
    wait_all;
    my $done = 0;
    foreach my $i ( 1 .. 200 ) {
        $done++ if defined _read_record("g6-$i.txt");
    }
    is( $done, 200,
        'G6: 200 routines launch and all complete (smoke form; the specification sets no budget)'
    );
}

# --- G7: channels synchronise the two sides --------------------------
# A receiver routine blocks on an unbuffered channel; the main
# thread sends after a beat. The value must arrive intact, and the
# receive must complete only after the send - send and receive
# synchronise the two sides.
{
    my $chan = channel();
    my $t0   = time();
    go sub {
        my $value = $chan->receive;
        _record( 'g7.txt',
            "$value " . sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    sleep 0.3;
    my $sent_at = time() - $t0;
    $chan->send(42);
    wait_all;
    my ( $value, $received_at ) = split /\s+/, _read_record('g7.txt');
    is( $value, 42, 'G7: a value crosses a channel intact' );
    cmp_ok( $received_at, '>=', $sent_at - 0.05,
        'G7: receive completes only after the send - the two sides synchronise'
    );
}

done_testing();

__END__

=head1 NAME

t/1016-goroutine-parallel.t - go() routines run in parallel, pinned
requirement by requirement against the GoRoutine specification
G1 to G8 (R590).

=head1 PURPOSE

Michael ruled on 4 Dec 2026 that go() must be parallel: the whole
point of GoRoutine is parallel jobs, a replacement for fork and
threads, and an engine that runs the callbacks in sequence adds
nothing over writing the loop without go. The specification for
the change (G1 to G8) was written down before this pin was
amended, and every test in this file names the requirement it
pins: G1 launch returns immediately; G2 independent progress; G3
blocking isolation; G4 concurrency in time, which is Michael's
exact case of ten routines sleeping random times up to 2 seconds;
G5 parallelism across cores; G6 cheap, in the smoke form the
specification supports; G7 channels synchronise; G8 wait_all
collects all and waits properly.

=head1 WHY IT EXISTS

The R589 classification established from the source that the
current engine is a single-threaded event loop: go() registers a
callback, wait_all pumps, and the callbacks dispatch one at a time
on the main thread in registration order, so Michael's script
prints 1 to 10 in exact order. That classification stands as the
evidence base; Michael's ruling overturns the design, not the
evidence. This pin is the TDD half of the change: G2, G3, G4 and
G5 fail on the sequential engine, and G1, G6, G7 and G8 pin the
behaviour the new design must preserve.

=head1 WHEN TO USE

Run this file when changing the GoRoutine engine, the go and
wait_all implementation, channels, or anything that decides
whether routines run concurrently. It is part of the standard
test suite and runs wherever t/ runs.

=head1 HOW TO USE

Run it like any other test file:

    prove -Ilib t/1016-goroutine-parallel.t

Each block launches real routines and records observations
(numbers, drawn sleeps, timestamps, progress marks) to files in a
temporary directory, because prints from parallel workers would
interleave into the TAP stream and could not be asserted on. The
G5 block is deliberately coarse - four CPU spinners against a
generous bound - and is not a precision gate; the G6 block is the
smoke form, because the specification sets no performance budget
for it.

=head1 WHAT USES IT

The GoRoutine design work that follows R590 prices itself against
this pin, and the proof that carries the fix must show this file
passing on all five legs.

=head1 EXAMPLES

Michael's case, the shape the G4 block mirrors:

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

On the sequential engine this file fails at G2, G3, G4 and G5 and
passes at G1, G6, G7 and G8. Once go() is genuinely parallel it
passes in full, and it must keep passing on every leg.

=cut
