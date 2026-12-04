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
# (G1 to G8 plus the addendum lists C1 to C7, X1 to X3, W1 to W3 and
# H1 to H3, saved with the ruling), requirement by requirement, and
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
#   C1 to C7 the channel semantics (capacities, blocking at the
#      bounds, send order, close behaviour)
#   X1 to X4 choose (the specification's select requirements, the
#      function named choose by Michael's ruling), on the confirmed
#      shape (descriptors, into, default, exported like go)
#   W1 to W3 the wait mechanism (W2 is pinned by the G4 block)
#   H1 and H3 the shared-variable story (H2 is a design question
#      for Michael to rule on, not a test, and is not pinned)
# The R589 classification established that the current engine
# dispatches the callbacks one at a time on the main thread, so
# G2, G3, G4, G5 and the C2 handover fail on it, and every X test
# fails because no choose exists yet; the rest pin behaviour the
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
            # The sleep is MEASURED inside the callback and the
            # measurement is what gets recorded (R594): stock sleep
            # in this product truncates to whole seconds, so the
            # drawn fraction is not the sleep that happens, and
            # asserting order against the draw counts violations no
            # parallel mechanism could avoid. The draw stays
            # Michael's (rand 2); the assertions judge the measured
            # sleep, which is what governed the completion.
            my $drawn = rand 2;
            my $s0    = time();
            sleep $drawn;
            my $measured = time() - $s0;
            _record( "g4-$i.txt",
                "$measured " . sprintf( '%.3f', time() - $started ) );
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

    # The wall clock is bounded by the longest single measured
    # sleep plus scheduling slack - never by the sum. The 2.5 second
    # slack is for worker startup on a slow leg; a serial dispatch
    # lands far outside this bound.
    cmp_ok( $g4_elapsed, '<=', $g4_max_slept + 2.5,
        "G4: elapsed $g4_elapsed tracks the longest measured sleep $g4_max_slept, not the sum $sum_slept"
    );

    # Completion order follows the sleeps: sorted by finish time,
    # the measured sleeps are non-decreasing, up to a 0.35 second
    # tolerance for scheduling jitter between close sleeps.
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

# --- C1: channel capacities ------------------------------------------
is( channel()->capacity, 0, 'C1: channel() is unbuffered' );
is( channel(3)->capacity, 3, 'C1: channel(N) is buffered at capacity N' );

# --- C2 with G3: a channel handover is not frozen by a sleeper -------
# The specification's own instruction: pin channel behaviour with a
# routine that also blocks OUTSIDE a channel. A sleeper launched
# first blocks for 2 seconds; the sender and receiver launched after
# it must still meet at once. On the pump engine the sleeper holds
# the main thread, so the handover lands only after it wakes.
{
    my $chan = channel();
    my $t0   = time();
    go sub {
        sleep 2;
        _record( 'c2-sleeper.txt', sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    go sub {
        $chan->send('handed');
        exit;
    };
    go sub {
        my $value = $chan->receive;
        _record( 'c2-handover.txt',
            "$value " . sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    wait_all;
    my ( $value, $handover_at ) = split /\s+/, _read_record('c2-handover.txt');
    my $sleeper_at = _read_record('c2-sleeper.txt');
    is( $value, 'handed', 'C2: the unbuffered handover delivers the value' );
    cmp_ok( $handover_at, '<', 1.0,
        'C2: the handover completes at once, not after an unrelated sleep' );
    cmp_ok( $handover_at, '<', $sleeper_at,
        'C2: channel blocking never stalls unrelated routines (with G3)' );
}

# --- C3: a buffered channel blocks only at its bounds -----------------
# A sender fills a capacity-2 channel and attempts a third send; a
# receiver waits 0.4 seconds before taking one value. The first two
# sends complete at once; the third completes only after the receive.
{
    my $chan = channel(2);
    my $t0   = time();
    go sub {
        $chan->send(1);
        $chan->send(2);
        _record( 'c3-two.txt', sprintf( '%.3f', time() - $t0 ) );
        $chan->send(3);
        _record( 'c3-three.txt', sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    go sub {
        # The delay is a wall-bounded spin, not a sleep: this block
        # measures the channel's blocking, and a callback sleep on
        # the current engine can be cut short by the engine tick,
        # which is a different question (see the G4 block).
        my $until = time() + 0.4;
        my $x     = 0;
        while ( time() < $until ) {
            $x += sqrt($_) foreach 1 .. 2000;
        }
        my $value = $chan->receive;
        _record( 'c3-recv.txt', "$value " . sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    wait_all;
    my $two_at   = _read_record('c3-two.txt');
    my $three_at = _read_record('c3-three.txt');
    cmp_ok( $two_at, '<', 0.3,
        'C3: buffered sends complete while the buffer has room' );
    cmp_ok( $three_at, '>=', 0.35,
        'C3: a buffered send blocks while the buffer is full' );
}

# --- C4: values arrive in send order ----------------------------------
{
    my $chan = channel(5);
    go sub {
        $chan->send($_) foreach 1 .. 5;
        exit;
    };
    wait_all;
    my @got;
    foreach ( 1 .. 5 ) {
        my $value = $chan->receive;
        push @got, $value;
    }
    is( join( ',', @got ), '1,2,3,4,5', 'C4: values arrive in send order' );
}

# --- C5: send on a closed channel dies clearly -------------------------
{
    my $chan = channel();
    $chan->close;
    my $died = eval { $chan->send(1); 1 } ? 0 : 1;
    my $err  = $@;
    ok( $died && $err =~ /closed/, 'C5: send on a closed channel dies clearly' );
}

# --- C6: receive on a closed channel drains, then reports the end -----
{
    my $chan = channel(3);
    $chan->send('a');
    $chan->send('b');
    $chan->close;
    my ( $first, $first_ok )   = $chan->receive;
    my $second                 = $chan->receive;
    my $third                  = $chan->receive;
    my ( $fourth, $fourth_ok ) = $chan->receive;
    is( "$first $first_ok", 'a 1',
        'C6: a good receive returns (value, 1) in list context' );
    is( $second, 'b', 'C6: a closed channel drains its queued values first' );
    ok( !defined $third && !defined $fourth && $fourth_ok == 0,
        'C6: a drained closed channel returns undef, or (undef, 0) in list context' );
}

# --- C7: close wakes every waiting receiver ----------------------------
{
    my $chan = channel();
    foreach my $i ( 1 .. 2 ) {
        go sub {
            my $value = $chan->receive;
            _record( "c7-$i.txt", defined $value ? $value : 'UNDEF' );
            exit;
        };
    }
    Developer::Dashboard::GoRoutine::pump(0.3);
    $chan->close;
    wait_all;
    my $woke = 0;
    foreach my $i ( 1 .. 2 ) {
        my $seen = _read_record("c7-$i.txt");
        $woke++ if defined $seen && $seen eq 'UNDEF';
    }
    is( $woke, 2, 'C7: close wakes every routine waiting in receive' );
}

# --- X1 to X4: choose ---------------------------------------------------
# The confirmed shape (specification, as ruled): choose() takes case
# descriptors and returns the index of the case that fired; a receive
# case delivers its value through the descriptor's into reference as
# part of the choose itself; a default descriptor makes it
# non-blocking, returning at once with a distinguished result (not a
# case index); and choose is exported by use Developer::Dashboard
# alone, like go and channel. The X names keep the specification's
# select trace; the function itself is named choose by Michael's
# ruling - no CORE clash anywhere, so the compile trap a bare
# select(...) call carried (it compiled against CORE::select's
# prototype while the export did not exist) does not arise. The
# calls still go through the coderef can() returns, so while no
# choose exists each X test fails under its own requirement name
# behind the guard instead of dying at the call.
my $choose_fn  = __PACKAGE__->can('choose');
my $has_choose = $choose_fn ? 1 : 0;
if ($has_choose) {

    # X4: the bare name in this package, imported by
    # use Developer::Dashboard with no list, is the export - which
    # every call below also demonstrates by using it.
    ok( $has_choose,
        'X4: choose is available after use Developer::Dashboard alone' );

    # X1: blocked until one is ready, then the first ready proceeds.
    {
        my $chan_a = channel();
        my $chan_b = channel();
        go sub {
            sleep 1;
            $chan_b->send('for-b');
            exit;
        };
        my ( $got_a, $got_b );
        my $t0    = time();
        my $fired = $choose_fn->(
            { recv => $chan_a, into => \$got_a },
            { recv => $chan_b, into => \$got_b },
        );
        my $elapsed = time() - $t0;
        is( $fired, 1, 'X1: choose proceeds with the first case that becomes ready' );
        is( $got_b, 'for-b', 'X1: the fired receive delivers its value through into' );
        cmp_ok( $elapsed, '>=', 0.8,
            'X1: choose blocked until a case became ready' );
        wait_all;
    }

    # X1, send case: a choose whose send case is the ready one fires
    # it and the value lands in the channel.
    {
        my $empty = channel();
        my $room  = channel(1);
        my $got;
        my $fired = $choose_fn->(
            { recv => $empty, into => \$got },
            { send => [ $room, 'sent-by-choose' ] },
        );
        is( $fired, 1, 'X1: a ready send case fires like a receive case' );
        is( scalar $room->receive, 'sent-by-choose',
            'X1: the fired send delivers its value to the channel' );
    }

    # X2: several ready together - no fixed bias. Both channels are
    # refilled before every call; over 40 calls each case must fire
    # a fair share. A fixed-bias choice fires one case 40 times.
    {
        my $chan_a = channel(1);
        my $chan_b = channel(1);
        my %counts;
        foreach ( 1 .. 40 ) {
            $chan_a->send('a');
            $chan_b->send('b');
            my ( $got_a, $got_b );
            my $fired = $choose_fn->(
                { recv => $chan_a, into => \$got_a },
                { recv => $chan_b, into => \$got_b },
            );
            $counts{$fired}++;
            # Drain whichever case did not fire, to refill cleanly.
            if ( $fired == 0 ) { my $drain = $chan_b->receive; }
            else              { my $drain = $chan_a->receive; }
        }
        ok( $counts{0} >= 5 && $counts{1} >= 5,
            "X2: no fixed bias between ready cases (case 0 fired $counts{0} of 40, case 1 fired $counts{1})"
        );
    }

    # X3: the default form proceeds at once when nothing is ready,
    # with a distinguished result that is not a case index.
    {
        my $chan_a = channel();
        my $chan_b = channel();
        my ( $got_a, $got_b );
        my $t0    = time();
        my $fired = $choose_fn->(
            { recv => $chan_a, into => \$got_a },
            { recv => $chan_b, into => \$got_b },
            { default => 1 },
        );
        my $elapsed = time() - $t0;
        ok( ( !defined $fired || $fired < 0 ) && $elapsed < 0.3,
            'X3: the default form returns at once, with a distinguished result' );
    }
}
else {
    ok( 0, 'X4: choose is available after use Developer::Dashboard alone' );
    ok( 0, 'X1: choose proceeds with the first case that becomes ready' );
    ok( 0, 'X1: the fired receive delivers its value through into' );
    ok( 0, 'X1: choose blocked until a case became ready' );
    ok( 0, 'X1: a ready send case fires like a receive case' );
    ok( 0, 'X2: no fixed bias between ready cases' );
    ok( 0, 'X3: the default form returns at once, with a distinguished result' );
}

# --- W1: wait_all waits for every routine started before it ------------
{
    foreach my $i ( 1 .. 3 ) {
        go sub {
            # Wall-bounded spins, as in the C3 block: the elapsed
            # assertion below must rest on durations the engine
            # cannot cut short.
            my $until = time() + 0.3 * $i;
            my $x     = 0;
            while ( time() < $until ) {
                $x += sqrt($_) foreach 1 .. 2000;
            }
            _record( "w1-$i.txt", 'done' );
            exit;
        };
    }
    my $t0 = time();
    wait_all;
    my $elapsed = time() - $t0;
    my $done = 0;
    foreach my $i ( 1 .. 3 ) {
        $done++ if defined _read_record("w1-$i.txt");
    }
    is( $done, 3, 'W1: wait_all returns only after every started routine finished' );
    cmp_ok( $elapsed, '>=', 0.8,
        'W1: wait_all actually blocks for the slowest of them' );
}

# --- W2 is pinned by the G4 block: wait_all collects routines that
# finished out of launch order, so the wait imposes no order. --------

# --- W3: a routine started after wait_all returned is not its concern --
{
    go sub {
        sleep 0.2;
        _record( 'w3-a.txt', 'done' );
        exit;
    };
    wait_all;
    go sub {
        sleep 1.2;
        _record( 'w3-b.txt', 'done' );
        exit;
    };
    ok( !defined _read_record('w3-b.txt'),
        'W3: the returned wait_all did not wait for a routine started after it' );
    wait_all;
    ok( defined _read_record('w3-b.txt'),
        'W3: a later wait_all collects the later routine' );
}

# --- H1: share is one variable, visible to every routine ----------------
{
    share my $shared = 0;
    go sub {
        $shared = 41;
        exit;
    };
    wait_all;
    is( $shared, 41, 'H1: a write by one routine is visible after it' );
    go sub {
        $shared++;
        exit;
    };
    wait_all;
    is( $shared, 42, 'H1: a second routine sees and extends the same variable' );
}

# --- H3: a channel handover synchronises shared writes -------------------
# One routine writes a shared variable and then sends; the receiver
# must see the write once it has received. H2 (what unsynchronised
# concurrent writes promise) is a design question for Michael to
# rule on, not a test, and is deliberately not pinned here.
{
    share my $payload = 'before';
    my $chan = channel();
    go sub {
        $payload = 'written-before-send';
        $chan->send(1);
        exit;
    };
    go sub {
        my $ticket = $chan->receive;
        _record( 'h3.txt', $payload );
        exit;
    };
    wait_all;
    is( _read_record('h3.txt'), 'written-before-send',
        'H3: what was written before a send is visible to the receiver' );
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

On the sequential engine this file fails at G2, G3, G4, G5 and the
C2 handover (a channel meeting frozen behind an unrelated sleep),
and every X test fails because no choose exists yet. It passes at
G1, G6, G7, G8, the rest of the C list, the W list and H1 and H3.
Once go() is genuinely parallel and choose is built to the
confirmed shape, it passes in full, and it must keep passing on
every leg.

=cut
