use strict;
use warnings;

use Test::More;
use Cwd qw(cwd);
use File::Spec;
use File::Temp qw(tempdir);
use Time::HiRes ();

use lib 'lib';
use lib 'blib/lib';
use lib 'blib/arch';

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PathRegistry;

# Issue 584: _run_loop_child trusts its interval argument, and
# the issue 464 anchored schedule advances the next due time by
# that interval in a while loop. Interval 0 never moves the due
# time, a negative interval moves it backwards, and a
# non-numeric interval adds zero: the loop spins at full CPU,
# never ticks, never writes state and never returns, even for
# single_tick. t/14 hangs on master for exactly this.
#
# Ryan's ruling, 17 Dec 2026: normalise, never refuse. A
# non-positive, non-numeric or undefined interval falls back
# through the _effective_interval_seconds rule, single_tick
# still ticks at once and returns inside a named bound (it must
# not sleep out the normalised thirty seconds first), and the
# missed-beat advance must be unable to spin. The ordinary
# production path was already guarded by
# _effective_interval_seconds, so no user reachability through
# the normal CLI is claimed here; the loop itself is the defect.
#
# Every case runs in its own child process under a parent
# deadline, so master fails by timeout with the child killed,
# never by hanging the suite. The tick is a marker file the
# worker stub appends to, and the loop state is read back, so
# return alone never passes a cell.

my $repo_root = cwd();
my $home      = tempdir( CLEANUP => 1 );
$ENV{HOME} = $home;

my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => Developer::Dashboard::Collector->new( paths => $paths ),
    files      => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);

my $bound_seconds = 25;

my $child_script = File::Spec->catfile( $home, 'loop-child.pl' );
{
    open my $fh, '>', $child_script or die "Unable to write child script: $!";
    print {$fh} <<'CHILD';
use strict;
use warnings;
use File::Spec;
use Time::HiRes ();
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PathRegistry;

my ( $home, $name, $case, $marker ) = @ARGV;
$ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => Developer::Dashboard::Collector->new( paths => $paths ),
    files      => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);

my $ticks = 0;
no warnings 'redefine';
local *Developer::Dashboard::CollectorRunner::_job_is_due = sub { return 1 };
local *Developer::Dashboard::CollectorRunner::_start_loop_worker = sub {
    $ticks++;
    open my $mfh, '>>', $marker or die "Unable to write tick marker: $!";
    print {$mfh} "tick $ticks\n";
    close $mfh or die "Unable to close tick marker: $!";
    return 51500 + $ticks;
};
local *Developer::Dashboard::CollectorRunner::_reap_finished_loop_workers = sub {
    my ( $self, $active ) = @_;
    %{$active} = ();
    return 1;
};

my %args = (
    daemonize     => 0,
    job           => { command => 'printf child', cwd => $home },
    name          => $name,
    schedule_mode => 'interval',
    single_tick   => 1,
    title         => $runner->_process_title($name),
);
if    ( $case eq 'zero' )     { $args{interval} = 0 }
elsif ( $case eq 'negative' ) { $args{interval} = -5 }
elsif ( $case eq 'word' )     { $args{interval} = 'abc' }
elsif ( $case eq 'manual' )   { $args{interval} = 0; $args{schedule_mode} = 'manual' }
elsif ( $case eq 'cadence' )  { $args{interval} = 0.2; $args{single_tick} = 0 }
# 'undef' passes no interval at all.

if ( $case eq 'cadence' ) {
    my $sleeps = 0;
    local *Developer::Dashboard::CollectorRunner::_sleep_until_next_tick = sub {
        $sleeps++;
        die "584-cadence-sentinel\n" if $sleeps > 1;
        Time::HiRes::sleep(0.65);
        return 1;
    };
    my $ok = eval { $runner->_run_loop_child(%args); 1 };
    exit( !$ok && $@ =~ /584-cadence-sentinel/ ? 0 : 3 );
}

my $ok = $runner->_run_loop_child(%args);
exit( $ok ? 0 : 1 );
CHILD
    close $fh or die "Unable to close child script: $!";
}

sub _run_case {
    my ( $case, $name ) = @_;
    my $marker = File::Spec->catfile( $home, "ticks-$case.log" );
    my @include = map { '-I' . File::Spec->catdir( $repo_root, $_ ) } qw(lib blib/lib blib/arch);
    my $started = Time::HiRes::time();
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, @include, $child_script, $home, $name, $case, $marker ], {} );
    my $deadline = $started + $bound_seconds;
    while ( $pid && !Developer::Dashboard::GoRoutine::process_exited($pid)
        && Time::HiRes::time() < $deadline )
    {
        Time::HiRes::sleep(0.05);
    }
    my $exited = $pid && Developer::Dashboard::GoRoutine::process_exited($pid);
    my $code;
    if ($exited) {
        $code = Developer::Dashboard::GoRoutine::wait_process($pid);
    }
    elsif ($pid) {
        Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
        my $kill_deadline = Time::HiRes::time() + 5;
        while ( !Developer::Dashboard::GoRoutine::process_exited($pid)
            && Time::HiRes::time() < $kill_deadline )
        {
            Time::HiRes::sleep(0.05);
        }
        Developer::Dashboard::GoRoutine::wait_process($pid)
          if Developer::Dashboard::GoRoutine::process_exited($pid);
    }
    my $elapsed = Time::HiRes::time() - $started;
    my @ticks;
    if ( -f $marker ) {
        open my $fh, '<', $marker or die "Unable to read tick marker: $!";
        @ticks = <$fh>;
        close $fh;
    }
    my $state = eval { $runner->loop_state($name) };
    return {
        pid     => $pid,
        exited  => $exited ? 1 : 0,
        code    => $code,
        elapsed => $elapsed,
        ticks   => scalar @ticks,
        state   => $state,
    };
}

for my $case (
    [ zero     => 'interval 0' ],
    [ negative => 'a negative interval' ],
    [ word     => 'a non-numeric interval' ],
    [ undef    => 'no interval at all' ],
    [ manual   => 'interval 0 in manual mode' ],
  )
{
    my ( $key, $label ) = @{$case};
    my $name = "issue584.$key";
    my $r    = _run_case( $key, $name );
    ok( $r->{pid}, "$label: the loop child stands spawned (premise)" );
    ok( $r->{exited} && defined $r->{code} && $r->{code} == 0 && $r->{elapsed} < $bound_seconds,
        "$label: single_tick returns cleanly inside $bound_seconds seconds, never spinning and never sleeping out the normalised interval" )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $r->{exited}, defined $r->{code} ? $r->{code} : 'undef', $r->{elapsed} );
    is( $r->{ticks}, 1, "$label: exactly one tick fired at once" );
    my $state = $r->{state} || {};
    is( $state->{interval}, 30,
        "$label: the state record carries the normalised thirty second interval" );
    ok( ( $state->{status} || '' ) eq 'running'
          && ( $key eq 'manual'
            || ( ( $state->{ticks_due} || 0 ) >= 1
                && ( $state->{ticks_due} || 0 ) <= 2
                && ( $state->{ticks_fired} || 0 ) == 1 ) ),
        "$label: state written with one beat due and fired, no busy-wait count" )
      or diag( 'state: '
          . join( ', ',
            map { "$_=" . ( defined $state->{$_} ? $state->{$_} : 'undef' ) }
              qw(status interval ticks_due ticks_fired last_tick_slip_ms) ) );
    ok( $r->{pid} && !Developer::Dashboard::GoRoutine::process_running( $r->{pid} ),
        "$label: no loop child left standing" );
}

# Positive control, issue 464 semantics: a 0.2 second interval
# stalled 0.65 seconds across due times. The second cycle must
# count every beat the stall swallowed in ticks_due, fire once
# rather than burst, and carry the measured slip.
{
    my $r = _run_case( 'cadence', 'issue584.cadence' );
    ok( $r->{pid}, 'positive cadence: the loop child stands spawned (premise)' );
    ok( $r->{exited} && defined $r->{code} && $r->{code} == 0,
        'positive cadence: the stalled loop reaches its second cycle and the sentinel' )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $r->{exited}, defined $r->{code} ? $r->{code} : 'undef', $r->{elapsed} );
    is( $r->{ticks}, 2, 'positive cadence: missed beats are skipped, never burst' );
    my $state = $r->{state} || {};
    ok( ( $state->{ticks_due} || 0 ) >= 3,
        'positive cadence: ticks_due counts every beat the stall swallowed' )
      or diag( 'ticks_due=' . ( defined $state->{ticks_due} ? $state->{ticks_due} : 'undef' ) );
    ok( ( $state->{ticks_fired} || 0 ) == 2
          && defined $state->{last_tick_slip_ms}
          && $state->{last_tick_slip_ms} >= 200,
        'positive cadence: two ticks fired and the slip stands measured in state' )
      or diag( 'state: '
          . join( ', ',
            map { "$_=" . ( defined $state->{$_} ? $state->{$_} : 'undef' ) }
              qw(ticks_due ticks_fired last_tick_slip_ms) ) );
    ok( $r->{pid} && !Developer::Dashboard::GoRoutine::process_running( $r->{pid} ),
        'positive cadence: no loop child left standing' );
}

done_testing;

__END__

=head1 NAME

t/1185-issue584-interval-zero.t - pins interval normalisation in the collector loop (issue 584)

=head1 PURPOSE

Pins Ryan's ruling of 17 Dec 2026: a non-positive,
non-numeric or undefined interval handed to
CollectorRunner::_run_loop_child normalises through the
_effective_interval_seconds rule, single_tick ticks at once
and returns inside a named bound, and the issue 464 anchored
cadence for positive intervals keeps its semantics - missed
beats counted in ticks_due, skipped rather than burst, and
the slip measured in the loop state.

=head1 WHY IT EXISTS

The anchored schedule advances the next due time by the
interval in a while loop. Interval 0 never moves the due
time, a negative interval moves it backwards, and a
non-numeric interval adds zero, so the loop spun at full CPU
forever, never ticking and never returning; t/14 hung on
master behind it. The ordinary production path was already
guarded by _effective_interval_seconds, so this file claims
no user reachability through the normal CLI: the loop itself
is the defect, and any future caller outside that gate got a
silent spin.

=head1 WHEN TO USE

Run it when changing CollectorRunner loop scheduling, the
interval normalisation, the anchored due-time advance, or
the single_tick return path. Run it beside t/14 and t/1159.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1185-issue584-interval-zero.t

Every case runs in its own child process under a parent
deadline of twenty-five seconds, so a spinning loop fails by
timeout with the child killed rather than hanging the suite.
The bound also convicts a normalisation that sleeps out the
thirty second fallback before single_tick returns. Ticks are
a marker file the worker stub appends to and the loop state
is read back, so return alone never passes a cell.

=head1 WHAT USES IT

The issue 584 TDD cycle: these pins first, the normalising
implementation against them, and the branch proof carrying
this file with t/14 and the collector neighbours.

=head1 EXAMPLES

A single_tick loop handed interval 0 fires exactly one tick,
writes state carrying the normalised thirty second interval
with one beat due and fired, and returns cleanly inside the
bound with no child left standing. On the code this file was
written against, the same call never returns: the due-time
while loop adds zero forever and the parent deadline kills
the child.

=cut
