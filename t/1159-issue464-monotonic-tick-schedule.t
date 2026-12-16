use strict;
use warnings;

use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use FindBin;
use Time::HiRes ();

use lib 'lib';
use lib 'blib/lib';
use lib 'blib/arch';
use lib File::Spec->catdir( $FindBin::Bin, 'lib' );

use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::Collector;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::CollectorRunner;

# Issue 464: the t/1059 fixture's tick generation degrades under
# proof-like tenant load. The settled problem statement (ticket
# comment 7759109852): the fixture's ticks are CollectorRunner
# loops; under load the cadence stretches (mean about 1.5 s
# against the 1 s cadence, silences to about 35 s) and the frames
# in a silence are never generated, not delayed. The mechanism in
# the code: _run_loop_child sleeps the FULL interval after each
# tick's work through _sleep_until_next_tick, and that sleeper
# counts its budget down by each slice's stated length rather
# than by elapsed time - a relative schedule with no monotonic
# anchor and no lateness recorded, so every scheduling delay on
# a loaded host stretches the period permanently and invisibly.
#
# These pins judge the fix shape the ticket names first, the tick
# source: ticks anchored to an absolute (monotonic) schedule, a
# wake past a due time ticking at once instead of sleeping a
# further full interval, and the slip made visible in the loop's
# own state record as last_tick_slip_ms, so a degraded fixture is
# a measured fact in the run. No pin touches a t/1059 assertion
# and none lengthens any wait.
#
# Staging follows the t/1026 Part A shape: a real runner in an
# isolated home, real loops through start_loop, and the package
# sleep wrapper installed while the loop starts - the loop child
# is forked under the wrapper and keeps it, which is how a loaded
# host is simulated: every sleep slice in the loop takes longer
# than its stated length. The tick command appends a high
# resolution timestamp to a file per tick, so tick times are read
# back as data, never inferred from the test's own sleeps.

my $under_cover = (
    ( $ENV{HARNESS_PERL_SWITCHES} || '' ) =~ /Devel::Cover/
      || ( $ENV{PERL5OPT} || '' ) =~ /Devel::Cover/
) ? 1 : 0;

my $home = tempdir( CLEANUP => 1 );

# The loop child resolves some of its paths from the process
# HOME, not from the registry home alone, so an unrelated real
# home leaks into the staging (a corrupt leftover config in the
# developer's own .developer-dashboard stalled every loop at
# "starting" in the first local run). The whole test runs with
# HOME pointed at the isolated home.
$ENV{HOME} = $home;

my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);

sub _tick_command {
    my ($tickfile) = @_;

    # No $ variables of the one-liner's own: collector commands
    # run through a shell, which would expand them out of the
    # double-quoted -e string before Perl ever saw them (the
    # first local run's zero ticks taught this). A bareword
    # handle keeps the command free of them.
    return qq{perl -e "use Time::HiRes (); open TICKF, '>>', '$tickfile' or die; print TICKF sprintf(qq(%.3f\\n), Time::HiRes::time()); close TICKF"};
}

sub _read_ticks {
    my ($tickfile) = @_;
    return () if !-f $tickfile;
    open my $fh, '<', $tickfile or return ();
    my @ticks = map { chomp; $_ + 0 } <$fh>;
    close $fh;
    return @ticks;
}

# Starts a loop under a sleep wrapper chosen by $mode:
#   overshoot - every slice takes its stated length plus 0.06 s
#   stall     - the first slice over 0.05 s takes an extra 2.5 s
#   plain     - no wrapper
# The wrapper is installed only across start_loop; the forked
# loop child keeps its copy, the parent process is unaffected.
sub _start_loop {
    my ( $job, $mode ) = @_;
    my $pid;
    if ( $mode eq 'plain' ) {
        $pid = $runner->start_loop($job);
        return $pid;
    }
    my $stalled = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($secs) = @_;
        $secs = 0 if !defined $secs;
        if ( $mode eq 'overshoot' ) {
            Time::HiRes::sleep( $secs + 0.06 );
        }
        elsif ( $mode eq 'stall' && !$stalled && $secs > 0.05 ) {
            $stalled = 1;
            Time::HiRes::sleep( $secs + 2.5 );
        }
        else {
            Time::HiRes::sleep($secs);
        }
    };
    $pid = $runner->start_loop($job);
    return $pid;
}

sub _collect_ticks {
    my ( $tickfile, $want, $deadline_seconds ) = @_;
    my $deadline = Time::HiRes::time() + $deadline_seconds;
    while ( Time::HiRes::time() < $deadline ) {
        my @ticks = _read_ticks($tickfile);
        return @ticks if @ticks >= $want;
        Time::HiRes::sleep(0.05);
    }
    return _read_ticks($tickfile);
}

sub _write_job {
    my ( $name, %fields ) = @_;
    $store->write_job( $name, { name => $name, cwd => 'home', %fields } );
    return $store->read_job($name);
}

SKIP: {
    skip 'loop spawn is not exercised under Devel::Cover (the t/1026 shape)', 16
      if $under_cover;

    # ------------------------------------------ Groups 1 and 2
    # Anchoring and count truth, one staging: every sleep slice
    # in the loop overshoots by 0.06 s, the loaded-host shape.
    # The relative schedule's period becomes the work plus a
    # two-second budget that takes about 3.2 s of real time to
    # count down; the anchored schedule holds the ticks on the
    # absolute timeline whatever the slices cost. The pins stage
    # a two-second interval (the fixture's own is one) so a slow
    # leg's per-tick work stays inside the interval and the
    # schedule, not the spawn cost, is what the gaps measure.
    my $tickfile1 = File::Spec->catfile( $home, 'ticks-anchor.log' );
    my $job1 = _write_job(
        'anchor.one',
        command  => _tick_command($tickfile1),
        interval => 2,
    );
    my $pid1 = _start_loop( $job1, 'overshoot' );
    ok( $pid1, 'the overshoot loop starts' );
    my @ticks1 = _collect_ticks( $tickfile1, 4, 10 );
    $runner->stop_loop('anchor.one') if $pid1;
    is( scalar @ticks1, 4, 'count truth: four ticks land inside the window the anchored schedule promises' );
    my @gaps1 = map { $ticks1[ $_ + 1 ] - $ticks1[$_] } 0 .. $#ticks1 - 1;
    ok( @gaps1 == 3 && ( grep { $_ <= 2.9 } @gaps1 ) == scalar @gaps1,
        'anchoring: no gap between ticks stretches past 2.9 s under a per-slice overshoot' )
      or diag( 'gaps: ' . join( ', ', map { sprintf '%.2f', $_ } @gaps1 ) );
    ok( @ticks1 >= 2 && ( $ticks1[-1] - $ticks1[0] ) <= 6.9,
        'anchoring: the fourth tick lands on the absolute schedule, not three stretched periods out' )
      or diag( 'span: ' . ( @ticks1 >= 2 ? sprintf( '%.2f', $ticks1[-1] - $ticks1[0] ) : 'n/a' ) );

    # ------------------------------------------------ Group 3
    # No silent loss: one 2.5 s stall inside the first sleep.
    # On waking past the due time the loop ticks at once - the
    # following tick is not a further full interval away - and
    # the loop's state record carries the slip as a measured
    # figure, last_tick_slip_ms, instead of the silence standing
    # unexplained.
    my $tickfile2 = File::Spec->catfile( $home, 'ticks-stall.log' );
    my $job2 = _write_job(
        'stall.one',
        command  => _tick_command($tickfile2),
        interval => 2,
    );
    my $pid2 = _start_loop( $job2, 'stall' );
    ok( $pid2, 'the stall loop starts' );
    my $max_slip;
    my $deadline2 = Time::HiRes::time() + 26;
    my @ticks2;
    while ( Time::HiRes::time() < $deadline2 ) {
        @ticks2 = _read_ticks($tickfile2);
        my $state = eval { $runner->loop_state('stall.one') };
        if ( $state && defined $state->{last_tick_slip_ms} ) {
            $max_slip = $state->{last_tick_slip_ms}
              if !defined $max_slip || $state->{last_tick_slip_ms} > $max_slip;
        }
        last if @ticks2 >= 3 && defined $max_slip;
        Time::HiRes::sleep(0.1);
    }
    $runner->stop_loop('stall.one') if $pid2;
    is( scalar @ticks2, 3, 'the stalled loop still delivers its ticks' );
    ok( @ticks2 >= 3 && ( $ticks2[2] - $ticks2[1] ) <= 0.6,
        'no silent loss: the tick after a stalled sleep follows at once, not a full interval later' )
      or diag( 'post-stall gap: '
          . ( @ticks2 >= 3 ? sprintf( '%.2f', $ticks2[2] - $ticks2[1] ) : 'n/a' ) );
    ok( defined $max_slip, 'the slip is visible: the loop state record carries last_tick_slip_ms' );
    ok( defined $max_slip && $max_slip >= 1500,
        'the recorded slip measures the stall (at least 1500 ms of the 2.5 s stall)' )
      or diag( 'max slip seen: ' . ( defined $max_slip ? $max_slip : 'none' ) );

    # ------------------------------------------------ Group 4
    # The standing behaviours the schedule change must preserve:
    # a plain unstalled loop keeps its cadence, finished workers
    # are reaped inside the schedule's waits, and a cron loop
    # still polls its matcher and fires inside its minute.
    my $tickfile3 = File::Spec->catfile( $home, 'ticks-plain.log' );
    my $job3 = _write_job(
        'plain.one',
        command  => _tick_command($tickfile3),
        interval => 2,
    );
    my $pid3 = _start_loop( $job3, 'plain' );
    ok( $pid3, 'the plain loop starts' );
    my @ticks3 = _collect_ticks( $tickfile3, 3, 16 );
    is( scalar @ticks3, 3, 'the plain loop ticks on its interval' );
    my @gaps3 = map { $ticks3[ $_ + 1 ] - $ticks3[$_] } 0 .. $#ticks3 - 1;
    ok( @gaps3 == 2 && ( grep { $_ >= 1.2 && $_ <= 7.0 } @gaps3 ) == scalar @gaps3,
        'the plain loop keeps ticking at roughly its interval, neither bursting nor dying' )
      or diag( 'gaps: ' . join( ', ', map { sprintf '%.2f', $_ } @gaps3 ) );

    # Reaping, judged by rotation: on a slow leg a worker is
    # almost always in flight, so an empty active list is the
    # wrong observable. A reaping loop replaces its worker -
    # successive states name different pids - and a singleton
    # loop never accumulates more than one.
    my %seen_pids;
    my $accumulated = 0;
    my $deadline4 = Time::HiRes::time() + 8;
    while ( Time::HiRes::time() < $deadline4 && keys %seen_pids < 2 ) {
        my $state = eval { $runner->loop_state('plain.one') };
        if ( $state && $state->{active_worker_pids} ) {
            $accumulated = 1 if @{ $state->{active_worker_pids} } > 1;
            $seen_pids{$_} = 1 for @{ $state->{active_worker_pids} };
        }
        Time::HiRes::sleep(0.15);
    }
    $runner->stop_loop('plain.one') if $pid3;
    ok( keys %seen_pids >= 2 && !$accumulated,
        'finished workers are reaped: the active worker is replaced, never accumulated' );

    my $tickfile4 = File::Spec->catfile( $home, 'ticks-cron.log' );
    my $job4 = _write_job(
        'cron.one',
        command => _tick_command($tickfile4),
        cron    => '* * * * *',
    );
    my $pid4 = _start_loop( $job4, 'plain' );
    ok( $pid4, 'the cron loop starts' );
    my @ticks4 = _collect_ticks( $tickfile4, 1, 10 );
    my $cron_state = $pid4 ? eval { $runner->loop_state('cron.one') } : undef;
    $runner->stop_loop('cron.one') if $pid4;
    is( scalar @ticks4, 1, 'the cron loop fires inside its minute under the new schedule' );
    is( $cron_state ? $runner->_schedule_mode( $store->read_job('cron.one') ) : undef,
        'cron', 'the cron job stays in cron mode after its loop starts' );
}

done_testing();
