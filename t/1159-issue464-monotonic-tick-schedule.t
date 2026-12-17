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
# isolated home and real loops through start_loop. The tick
# command appends a high resolution timestamp to a file per
# tick, so tick times are read back as data, never inferred
# from the test's own sleeps. No load is simulated: the loop
# child is a detached process on every platform, so nothing
# installed in the test process can reach it - proof 914's
# investigation established that the first staging's sleep
# wrapper never landed, and the group comments say what judges
# each leg instead.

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
    # handle keeps the command free of them. The path itself is
    # escaped for the double-quoted shell context - the four
    # characters that stay live inside double quotes - so the
    # interpolation is closed structurally, not by the luck of
    # what File::Temp happens to generate (PR 496, CodeRabbit).
    my $escaped = $tickfile;
    $escaped =~ s/([\\"\$`])/\\$1/g;
    return qq{perl -e "use Time::HiRes (); open TICKF, '>>', '$escaped' or die; print TICKF sprintf(qq(%.3f\\n), Time::HiRes::time()); close TICKF"};
}

sub _read_ticks {
    my ($tickfile) = @_;
    return () if !-f $tickfile;
    open my $fh, '<', $tickfile or return ();
    my @ticks = map { chomp; $_ + 0 } <$fh>;
    close $fh;
    return @ticks;
}

# Starts a loop. (An earlier staging wrapped the runner's
# sleep across this call; proof 914's investigation established
# the wrapper could not reach the detached loop child, and the
# machinery was deleted - nothing is staged here any more.)
sub _start_loop {
    my ($job) = @_;
    return $runner->start_loop($job);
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
    skip 'loop spawn is not exercised under Devel::Cover (the t/1026 shape)', 20
      if $under_cover;

    # ------------------------------------------ Groups 1 and 2
    # Anchoring and count truth. The staging stages NO artificial
    # load, and says why: the loop child is a detached process on
    # every platform, so a sleep wrapper installed in the test
    # process cannot reach it (the first staging tried exactly
    # that; proof 914's investigation established it never landed
    # - the POSIX discrimination came from the legs' real load,
    # where the relative schedule's period genuinely becomes work
    # plus spawn latency plus interval, the 3.18 s stretch the
    # visiting check measured, while the anchored form holds its
    # timeline). The load-independent discriminators are group
    # 3's freeze and group 5's construction cell. The pins stage
    # a two-second interval (the fixture's own is one) so a slow
    # leg's per-tick work stays inside the interval.
    #
    # On Windows the landed-tick form is not stageable: the
    # sandbox leg's worker spawn latency under proof load eats
    # any honest window (proof 914: the loop start alone took
    # about seven seconds and one tick landed in ten; the
    # ticket's own evidence records silences of about 35 s on
    # that leg under load). There the schedule is judged from
    # the loop's own state record instead - the beats the
    # absolute schedule owed, the beats fired, and the measured
    # slip - which is the schedule's truth without the workers'
    # latency conflated into it.
    my $tickfile1 = File::Spec->catfile( $home, 'ticks-anchor.log' );
    my $job1 = _write_job(
        'anchor.one',
        command  => _tick_command($tickfile1),
        interval => 2,
    );
    my $pid1 = _start_loop( $job1 );
    ok( $pid1, 'the anchoring loop starts' );
    my @ticks1 = _collect_ticks( $tickfile1, 4, 10 );
    my $state1 = $pid1 ? eval { $runner->loop_state('anchor.one') } : undef;
    $runner->stop_loop('anchor.one') if $pid1;
    my $state1_diag = 'state: '
      . ( $state1
          ? join( ', ', map { "$_=" . ( defined $state1->{$_} ? $state1->{$_} : 'undef' ) } qw(ticks_due ticks_fired last_tick_slip_ms) )
          : 'unreadable' );
  SKIP: {
        skip 'landed ticks judge the POSIX legs; on Windows the schedule is judged from its state record', 3
          if $^O eq 'MSWin32';
        is( scalar @ticks1, 4, 'count truth: four ticks land inside the window the anchored schedule promises' )
          or diag($state1_diag);
        my @gaps1 = map { $ticks1[ $_ + 1 ] - $ticks1[$_] } 0 .. $#ticks1 - 1;
        ok( @gaps1 == 3 && ( grep { $_ <= 2.9 } @gaps1 ) == scalar @gaps1,
            'anchoring: no gap between ticks stretches past 2.9 s under load' )
          or diag( 'gaps: ' . join( ', ', map { sprintf '%.2f', $_ } @gaps1 ) . "; $state1_diag" );
        ok( @ticks1 >= 2 && ( $ticks1[-1] - $ticks1[0] ) <= 6.9,
            'anchoring: the fourth tick lands on the absolute schedule, not three stretched periods out' )
          or diag( 'span: ' . ( @ticks1 >= 2 ? sprintf( '%.2f', $ticks1[-1] - $ticks1[0] ) : 'n/a' ) . "; $state1_diag" );
    }
  SKIP: {
        skip 'the state-record form judges the Windows leg only', 2
          if $^O ne 'MSWin32';
        ok( $state1 && defined $state1->{ticks_due} && $state1->{ticks_due} >= 4,
            'schedule truth on Windows: the state record shows the absolute schedule owed at least four beats inside the window' )
          or diag($state1_diag);
        ok( $state1 && ( $state1->{ticks_fired} || 0 ) >= 1 && defined $state1->{last_tick_slip_ms},
            'schedule truth on Windows: fired ticks and their measured slip stand in the state record' )
          or diag($state1_diag);
    }

    # ------------------------------------------------ Group 3
    # No silent loss: the loop child is frozen with SIGSTOP for
    # 4.5 s across a due time, then released. The freeze spans a
    # full interval past any due time, so the first tick fired
    # after the release is at least 2.5 s late by construction -
    # the expected slip is derived from the schedule, not from
    # the freeze duration and a leg's latency (PR 496,
    # CodeRabbit). (The first staging
    # stalled a sleep slice through the wrapper, but which sleep
    # a slice belongs to differs between implementations, so the
    # stall landed inconsistently; a stopped process is the same
    # fact for every schedule.) On waking past the due time the
    # anchored loop ticks at once instead of sleeping out a
    # remaining relative budget, and the loop's state record
    # carries the slip as a measured figure, last_tick_slip_ms,
    # instead of the silence standing unexplained. Windows has
    # no SIGSTOP, so the three stall cells judge the POSIX legs
    # and stand down there with the reason named.
    my $tickfile2 = File::Spec->catfile( $home, 'ticks-stall.log' );
    my $job2 = _write_job(
        'stall.one',
        command  => _tick_command($tickfile2),
        interval => 2,
    );
    my $pid2 = _start_loop( $job2 );
    ok( $pid2, 'the stall loop starts' );
    my @ticks2 = _collect_ticks( $tickfile2, 1, 12 );
    is( scalar @ticks2, 1, 'the stall loop delivers its first tick before the freeze' );
  SKIP: {
        skip 'SIGSTOP staging judges the POSIX legs; Windows has no process freeze', 3
          if $^O eq 'MSWin32';
        my $cont_at;
        if ( $pid2 && @ticks2 ) {
            kill 'STOP', $pid2;
            Time::HiRes::sleep(4.5);
            $cont_at = Time::HiRes::time();
            kill 'CONT', $pid2;
        }
        my $max_slip;
        my $deadline2 = Time::HiRes::time() + 16;
        while ( Time::HiRes::time() < $deadline2 ) {
            @ticks2 = _read_ticks($tickfile2);
            my $state = eval { $runner->loop_state('stall.one') };
            if ( $state && defined $state->{last_tick_slip_ms} ) {
                $max_slip = $state->{last_tick_slip_ms}
                  if !defined $max_slip || $state->{last_tick_slip_ms} > $max_slip;
            }
            last if @ticks2 >= 2 && defined $max_slip && $max_slip >= 1500;
            Time::HiRes::sleep(0.1);
        }
        ok( @ticks2 >= 2 && defined $cont_at && ( $ticks2[1] - $cont_at ) <= 2.2,
            'no silent loss: on release the overdue tick fires at once, not after a remaining budget' )
          or diag( 'release-to-tick: '
              . ( @ticks2 >= 2 && defined $cont_at ? sprintf( '%.2f', $ticks2[1] - $cont_at ) : 'n/a' ) );
        ok( defined $max_slip, 'the slip is visible: the loop state record carries last_tick_slip_ms' );
        ok( defined $max_slip && $max_slip >= 1500,
            'the recorded slip measures the freeze (at least 1500 ms; the schedule guarantees 2500)' )
          or diag( 'max slip seen: ' . ( defined $max_slip ? $max_slip : 'none' ) );
    }
    $runner->stop_loop('stall.one') if $pid2;

    # ------------------------------------------------ Group 4
    # The standing behaviours the schedule change must preserve:
    # a plain unstalled loop keeps its cadence, finished workers
    # are reaped inside the schedule's waits, and a cron loop
    # still polls its matcher and fires inside its minute. The
    # cron cells have never run on the Windows leg in a proof -
    # the failsafe stopped the file at the plain cells in both
    # 914 and 916 - so their Windows behaviour stands unjudged
    # here, named rather than assumed, until a proof runs the
    # file past them there.
    my $tickfile3 = File::Spec->catfile( $home, 'ticks-plain.log' );
    my $job3 = _write_job(
        'plain.one',
        command  => _tick_command($tickfile3),
        interval => 2,
    );
    my $pid3 = _start_loop( $job3 );
    ok( $pid3, 'the plain loop starts' );
    my @ticks3 = _collect_ticks( $tickfile3, 3, 16 );
    my $state3 = $pid3 ? eval { $runner->loop_state('plain.one') } : undef;
    my $state3_diag = 'state: '
      . ( $state3
          ? join( ', ', map { "$_=" . ( defined $state3->{$_} ? $state3->{$_} : 'undef' ) } qw(ticks_due ticks_fired last_tick_slip_ms) )
          : 'unreadable' );

    # The plain loop's landed cells carry the same Windows
    # limit as group 1's: proof 916 landed two of its three
    # ticks on that leg with the one printed gap at 6.24 s,
    # inside the bounds - the window starved the count, not the
    # schedule - so on Windows the plain loop's schedule truth
    # is judged from its state record, exactly as group 1's is.
  SKIP: {
        skip 'landed ticks judge the POSIX legs; on Windows the plain loop is judged from its state record', 2
          if $^O eq 'MSWin32';
        is( scalar @ticks3, 3, 'the plain loop ticks on its interval' )
          or diag($state3_diag);
        my @gaps3 = map { $ticks3[ $_ + 1 ] - $ticks3[$_] } 0 .. $#ticks3 - 1;
        ok( @gaps3 == 2 && ( grep { $_ >= 1.2 && $_ <= 7.0 } @gaps3 ) == scalar @gaps3,
            'the plain loop keeps ticking at roughly its interval, neither bursting nor dying' )
          or diag( 'gaps: ' . join( ', ', map { sprintf '%.2f', $_ } @gaps3 ) . "; $state3_diag" );
    }
  SKIP: {
        skip 'the state-record form judges the Windows leg only', 2
          if $^O ne 'MSWin32';
        ok( $state3 && defined $state3->{ticks_due} && $state3->{ticks_due} >= 3
              && ( $state3->{ticks_fired} || 0 ) >= 2,
            'schedule truth on Windows: the plain loop owed at least three beats and fired at least two inside the window' )
          or diag($state3_diag);
        ok( $state3 && defined $state3->{last_tick_slip_ms},
            'schedule truth on Windows: the plain loop slip stands measured in its state record' )
          or diag($state3_diag);
    }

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
    my $pid4 = _start_loop( $job4 );
    ok( $pid4, 'the cron loop starts' );
    my @ticks4 = _collect_ticks( $tickfile4, 1, 10 );
    my $cron_state = $pid4 ? eval { $runner->loop_state('cron.one') } : undef;
    $runner->stop_loop('cron.one') if $pid4;
    is( scalar @ticks4, 1, 'the cron loop fires inside its minute under the new schedule' );
    is( $cron_state ? $runner->_schedule_mode( $store->read_job('cron.one') ) : undef,
        'cron', 'the cron job stays in cron mode after its loop starts' );
}

# ---------------------------------------------------- Group 5
# The anchor's clock (construction): the schedule the ticket
# names is a MONOTONIC one. An anchor read from the wall clock
# can be stretched silently by a clock step - a backward step
# delays every due time while the recorded slip reads zero,
# the same invisible stretch this ticket exists to expose,
# from a second cause. The loop child's due-time arithmetic
# must read a monotonic source (CLOCK_MONOTONIC), whatever the
# wall clock does. This cell reads the runner's source the way
# t/1150's construction pins read the native header, and it
# counts EXECUTABLE clock reads - the call shape, which the
# implementation's own comment does not contain - so a comment
# left standing over regressed wall-clock code cannot pass it
# (PR 496, CodeRabbit).
{
    my $source_file = File::Spec->catfile( 'lib', 'Developer', 'Dashboard', 'CollectorRunner.pm' );
    my $source = do {
        open my $fh, '<', $source_file or die "read $source_file: $!";
        local $/;
        <$fh>;
    };
    my $body = '';
    if ( $source =~ /sub _run_loop_child \{/ ) {
        my $start = index( $source, '{', $-[0] );
        my $depth = 0;
        my $seen  = 0;
        for my $i ( $start .. length($source) - 1 ) {
            my $ch = substr( $source, $i, 1 );
            if ( $ch eq '{' ) { $depth++; $seen = 1 }
            $depth-- if $ch eq '}';
            $body .= $ch;
            last if $seen && $depth == 0;
        }
    }
    my $clock_reads = () = $body =~ /clock_gettime\(\s*Time::HiRes::CLOCK_MONOTONIC/g;
    ok( $clock_reads >= 2,
        'construction: the loop schedule reads a monotonic clock in executable code, so a wall-clock step cannot stretch it silently' )
      or diag( "monotonic clock reads in the loop child: $clock_reads" );
}

done_testing();

__END__

=head1 NAME

t/1159-issue464-monotonic-tick-schedule.t - pins the monotonic tick schedule for collector loops (issue 464)

=head1 PURPOSE

Pins the requirement that an interval collector loop's
ticks are anchored to an absolute schedule read from a
monotonic clock - due times at the loop's start plus k
times the interval - that a wake past a due time ticks at
once instead of sleeping a further full interval, and
that each fired tick's lateness stands in the loop's
state record as last_tick_slip_ms, beside the ticks_due
and ticks_fired counts, so a degraded cadence is a
measured fact in the run rather than a silent stretch.

=head1 WHY IT EXISTS

The issue 464 investigation settled that under proof-like
tenant load the t/1059 fixture's tick generation degrades
on its own host: ticks slip without catching up and frames
in a silence are never generated, on every stream at once,
observed identically by every client. The mechanism stood
in the loop itself - the sleeper slept the full interval
after each tick's work and counted its budget down by each
slice's stated length rather than by elapsed time, a
relative schedule with no monotonic anchor and no lateness
recorded. This file is that investigation as pins, in the
fix shape the ticket named first: the tick source.

=head1 WHEN TO USE

Run it when changing CollectorRunner's loop scheduling,
the interval sleeper, the monotonic anchor, or the loop
state record's shape. Run it beside t/1059 whenever a
fixture cadence question is in play.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1159-issue464-monotonic-tick-schedule.t

The file drives real CollectorRunner loops in an isolated
home through start_loop, staging a two-second interval
(the fixture's own is one) so a slow leg's per-tick work
stays inside the interval. Tick times are read from
high-resolution timestamps the collector command appends
to a file per tick, never inferred from the test's own
sleeps. The platforms judge in different forms, each
named in the file: landed ticks on the POSIX legs, the
schedule judged from the loop's own state record on
Windows, where worker spawn latency under load eats any
landed window, and a SIGSTOP freeze across a due time for
the slip cells on the POSIX legs (Windows has no process
freeze, so those cells stand down there with the reason
named). One construction cell counts the executable
monotonic clock reads in the loop child, so a comment
cannot pass for the code.

=head1 WHAT USES IT

The issue 464 TDD cycle and its follow-ups: these pins
first, the anchored implementation against them, and the
branch proofs that carried this file with its neighbours
(t/1059, t/153, t/1026 and the guard sweeps). The release
metadata gate (t/15) reads the block this file carries
after __END__; the block's absence put that gate red on
master behind the 464 merge, which is issue 497.

=head1 EXAMPLES

A loop on a two-second interval whose host stalls it for
four and a half seconds across a due time fires its
overdue tick at once on release - not a further interval
later - and its state record carries a last_tick_slip_ms
of at least 2500, the lateness the schedule guarantees
from the stall's span.

The same loop on the relative schedule this file was
written against sleeps out its remaining budget after
the stall, lands its ticks at the stretched period the
load imposes (the visiting check measured gaps of
3.18 s at a two-second interval), and records no slip
anywhere: the silence stands unexplained, which is the
state of the code these pins were built to convict.

=cut
