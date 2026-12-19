use strict;
use warnings;

use Test::More;
use Cwd qw(cwd);
use File::Spec;
use File::Temp qw(tempdir);
use Time::HiRes ();
use JSON::XS ();

use lib 'lib';
use lib 'blib/lib';
use lib 'blib/arch';

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager ();
use Developer::Dashboard::SkillManager ();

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
elsif ( $case eq 'exponent' ) {
    # The reachable route, not a hand-typed string: the job
    # value passes _effective_interval_seconds and comes back
    # numeric, stringifying in exponent form.
    $args{interval} = $runner->_effective_interval_seconds(
        { command => 'printf child', interval => '0.00001' } );
}
elsif ( $case eq 'plain' )    { $args{interval} = 0.5 }
elsif ( $case eq 'configured' ) {

    # A numeric configured value, as a decoded job carries it:
    # 0.00001 stringifies 1e-05. The interval the loop is handed
    # stands different, so the state record owes both numbers.
    $args{job}{interval} = 0.00001;
    $args{interval}      = 0.5;
}
elsif ( $case eq 'infinite' ) { $args{interval} = '1e999' }
elsif ( $case eq 'infinite_configured' ) {

    # The configured side of the same spelling: the loop runs an
    # ordinary interval, so a non-finite configured value would
    # stand in the state record beside it if it were kept.
    $args{job}{interval} = '1e999';
    $args{interval}      = 0.5;
}
elsif ( $case eq 'effective_numeric' ) {

    # start_loop's own route: a job as JSON decoding leaves it,
    # the interval numeric, through the effective rule and on
    # into the loop child.
    $args{job}{interval} = 0.00001;
    $args{job}{allow_fast_poll} = 1;
    $args{interval} = $runner->_effective_interval_seconds( $args{job} );
}
elsif ( $case eq 'rounding' ) { $args{interval} = 0.3; $args{single_tick} = 0 }
elsif ( $case eq 'epsilon' )  { $args{interval} = 86400; $args{single_tick} = 0 }
elsif ( $case eq 'tiny' )     { $args{interval} = '1e-320'; $args{single_tick} = 0 }
# 'undef' passes no interval at all.

if ( $case eq 'worker_error_infinite' || $case eq 'worker_error_small' ) {

    # The worker as collector-worker-foreground stands it: the
    # job read back fresh, so a JSON number 1e999 stands numeric
    # Inf never stringified, and run_once dies on the missing
    # cwd before anything rewrites the job. The error state is
    # the one record this worker owes, and _run_loop_worker
    # writes the job interval into it raw.
    my $job = {
        name     => $name,
        command  => 'printf child',
        cwd      => File::Spec->catdir( $home, 'no-such-cwd-584' ),
        interval => $case eq 'worker_error_infinite' ? '1e999' + 0 : 0.00001,
    };
    $runner->_run_loop_worker( $job, $name, $runner->_process_title($name), $$ );
    exit 3;
}

if ( $case eq 'run_once_infinite' || $case eq 'run_once_small' ) {

    # run_once with a real cwd, so nothing dies before the job
    # write: a JSON number 1e999 stands numeric Inf never
    # stringified, and write_job is handed the job interval
    # raw. Execution after the write is stubbed, because the
    # persisted job record is the thing under test, never the
    # command.
    local *Developer::Dashboard::CollectorRunner::_run_job = sub {
        return ( 'child', '', 0, 0 );
    };
    my $result = $runner->run_once(
        {
            name     => $name,
            command  => 'printf child',
            cwd      => $home,
            interval => $case eq 'run_once_infinite' ? '1e999' + 0 : 0.00001,
        }
    );
    exit( $result && !$result->{exit_code} ? 0 : 3 );
}

if ( $case eq 'start_loop_infinite' || $case eq 'start_loop_small' ) {

    # start_loop itself, with only adoption and the process
    # spawn stubbed: the interval rules, the stored job and the
    # starting state are the product's own. A JSON number
    # 1e999 stands numeric Inf; the effective rule stringifies
    # it while rejecting it, so the raw configured copy at
    # CollectorRunner 503 lands in the starting state as the
    # string Inf, and the stored job beside it carries the
    # same. The control is a dashboard subcommand at 0.00001,
    # floored to thirty, so a valid configured value that
    # differs from the interval that ran is owed in the state.
    delete $ENV{DEVELOPER_DASHBOARD_MIN_DASHBOARD_COMMAND_INTERVAL_SECONDS};
    local *Developer::Dashboard::CollectorRunner::_adopt_existing_loop_if_running = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_windows_background_loop_command = sub { return ('true') };
    local *Developer::Dashboard::CollectorRunner::_spawn_windows_background_command = sub { return $$ };
    my $pid = $runner->start_loop(
        {
            name     => $name,
            command  => $case eq 'start_loop_small' ? 'd2 status' : 'printf child',
            cwd      => $home,
            interval => $case eq 'start_loop_infinite' ? '1e999' + 0 : 0.00001,
        }
    );
    exit( $pid ? 0 : 3 );
}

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

if ( $case eq 'rounding' || $case eq 'epsilon' || $case eq 'tiny' ) {

    # A fake monotonic clock, so the float boundary is exact
    # and no timing race decides the cell. The only
    # clock_gettime reads in the product are the loop's anchor,
    # its cycle and its sleep, in that order: anchored at
    # 10000, the rounding cycle wakes at 10000.9 on a 0.3
    # second interval, owing the due times 10000, 10000.3,
    # 10000.6 and 10000.9, and the epsilon cycle wakes at
    # 96399.99996 on an 86400 second interval, forty
    # microseconds before the beat due at 96400.
    my $cycle_at = $case eq 'epsilon' ? 96399.99996 : $case eq 'tiny' ? 10001 : 10000.9;
    my $reads = 0;
    local *Time::HiRes::clock_gettime = sub {
        return ++$reads == 1 ? 10000 : $cycle_at;
    };
    local *Developer::Dashboard::CollectorRunner::_sleep_until_next_tick = sub {
        my ( $self, %sleep ) = @_;
        open my $sfh, '>', "$marker.sleep"
          or die "Unable to write sleep marker: $!";
        printf {$sfh} "%.9f\n", $sleep{interval};
        close $sfh or die "Unable to close sleep marker: $!";
        die "584-rounding-sentinel\n";
    };
    my $ok = eval { $runner->_run_loop_child(%args); 1 };
    exit( !$ok && $@ =~ /584-rounding-sentinel/ ? 0 : 3 );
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
    my $sleep_seconds;
    if ( -f "$marker.sleep" ) {
        open my $sfh, '<', "$marker.sleep" or die "Unable to read sleep marker: $!";
        $sleep_seconds = <$sfh>;
        close $sfh;
        chomp $sleep_seconds if defined $sleep_seconds;
    }
    my $state = eval { $runner->loop_state($name) };
    my $job   = eval { Developer::Dashboard::Collector->new( paths => $paths )->read_job($name) };
    return {
        pid     => $pid,
        exited  => $exited ? 1 : 0,
        code    => $code,
        elapsed => $elapsed,
        ticks   => scalar @ticks,
        sleep   => $sleep_seconds,
        state   => $state,
        job     => $job,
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

# CodeRabbit on PR 597, first Minor: a small positive interval
# that _effective_interval_seconds accepts comes back numeric
# and stringifies in exponent form (0.00001 reads 1e-05), and
# the loop's own regex then rejects the very value the gate
# passed, silently standing thirty seconds in its place. The
# child takes the reachable route through the effective rule,
# never a hand-typed exponent string.
{
    my $effective = $runner->_effective_interval_seconds(
        { command => 'printf child', interval => '0.00001' } );
    ok( $effective == 0.00001 && "$effective" =~ /e/i,
        'exponent interval: the effective rule passes 0.00001 back numeric in exponent form (premise)' )
      or diag("effective=$effective");
    my $r = _run_case( 'exponent', 'issue584.exponent' );
    ok( $r->{pid}, 'exponent interval: the loop child stands spawned (premise)' );
    ok( $r->{exited} && defined $r->{code} && $r->{code} == 0 && $r->{elapsed} < $bound_seconds,
        "exponent interval: single_tick returns cleanly inside $bound_seconds seconds" )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $r->{exited}, defined $r->{code} ? $r->{code} : 'undef', $r->{elapsed} );
    is( $r->{ticks}, 1, 'exponent interval: exactly one tick fired at once' );
    my $state = $r->{state} || {};
    ok( defined $state->{interval}
          && abs( $state->{interval} - 0.00001 ) < 0.000000001,
        'exponent interval: the loop keeps the small positive interval the gate passed, never the thirty second fallback' )
      or diag( 'state interval='
          . ( defined $state->{interval} ? $state->{interval} : 'undef' ) );
    ok( $r->{pid} && !Developer::Dashboard::GoRoutine::process_running( $r->{pid} ),
        'exponent interval: no loop child left standing' );

    my $c = _run_case( 'plain', 'issue584.plain' );
    is( $c->{ticks}, 1, 'plain decimal control: exactly one tick fired at once' );
    my $control = $c->{state} || {};
    ok( defined $control->{interval} && $control->{interval} == 0.5,
        'plain decimal control: an ordinary positive decimal stands untouched' )
      or diag( 'state interval='
          . ( defined $control->{interval} ? $control->{interval} : 'undef' ) );
    ok( $c->{pid} && !Developer::Dashboard::GoRoutine::process_running( $c->{pid} ),
        'plain decimal control: no loop child left standing' );
}

# CodeRabbit on PR 597, second Minor: the arithmetic advance
# loses a beat on a float boundary. Anchored at 10000 on a 0.3
# second interval and waking at 10000.9, the loop owes four due
# times, but (10000.9 - 10000) / 0.3 reads just under three, so
# int() plus one counts three and the next due time lands
# exactly on the cycle time: a zero sleep and an immediate
# extra cycle, with ticks_due short one beat. A fake monotonic
# clock in the child makes the boundary exact, so this pins the
# behaviour, never a statement spelling.
{
    my $r = _run_case( 'rounding', 'issue584.rounding' );
    ok( $r->{pid}, 'rounding boundary: the loop child stands spawned (premise)' );
    ok( $r->{exited} && defined $r->{code} && $r->{code} == 0,
        'rounding boundary: the loop reaches its sleep and the sentinel' )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $r->{exited}, defined $r->{code} ? $r->{code} : 'undef', $r->{elapsed} );
    is( $r->{ticks}, 1, 'rounding boundary: the owed beats fire once, never burst' );
    my $state = $r->{state} || {};
    is( $state->{ticks_due}, 4,
        'rounding boundary: ticks_due counts all four due times, the float boundary losing none' )
      or diag( 'ticks_due=' . ( defined $state->{ticks_due} ? $state->{ticks_due} : 'undef' ) );
    ok( defined $r->{sleep} && $r->{sleep} > 0.29 && $r->{sleep} < 0.31,
        'rounding boundary: the next due time stands strictly after the cycle, so the sleep is a full interval and never zero' )
      or diag( 'sleep=' . ( defined $r->{sleep} ? $r->{sleep} : 'undef' ) );
    ok( $r->{pid} && !Developer::Dashboard::GoRoutine::process_running( $r->{pid} ),
        'rounding boundary: no loop child left standing' );
}

# CodeRabbit on PR 597, the epsilon follow-up: the correction
# for the boundary above must not count a beat before its
# deadline. Anchored at 10000 on an 86400 second interval and
# waking at 96399.99996, only the beat at 10000 is due; the
# next stands at 96400, forty microseconds later. An
# unconditional epsilon on the ratio, which reads just under
# one, counts two beats and stands the next due time at
# 182800, skipping the beat almost due and sleeping a day in
# its place. The same fake monotonic clock makes it exact:
# the last counted beat is due, and the next beat is future.
{
    my $r = _run_case( 'epsilon', 'issue584.epsilon' );
    ok( $r->{pid}, 'epsilon boundary: the loop child stands spawned (premise)' );
    ok( $r->{exited} && defined $r->{code} && $r->{code} == 0,
        'epsilon boundary: the loop reaches its sleep and the sentinel' )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $r->{exited}, defined $r->{code} ? $r->{code} : 'undef', $r->{elapsed} );
    is( $r->{ticks}, 1, 'epsilon boundary: the one due beat fires once, never burst' );
    my $state = $r->{state} || {};
    is( $state->{ticks_due}, 1,
        'epsilon boundary: ticks_due counts no beat before its deadline' )
      or diag( 'ticks_due=' . ( defined $state->{ticks_due} ? $state->{ticks_due} : 'undef' ) );
    ok( defined $r->{sleep} && $r->{sleep} > 0.00003 && $r->{sleep} < 0.00005,
        'epsilon boundary: the sleep is the forty microseconds left to the next beat, tiny and positive, never a further interval' )
      or diag( 'sleep=' . ( defined $r->{sleep} ? $r->{sleep} : 'undef' ) );
    ok( $r->{pid} && !Developer::Dashboard::GoRoutine::process_running( $r->{pid} ),
        'epsilon boundary: no loop child left standing' );
}

# Amazon Q on PR 597: the exponent extension reached the loop
# interval regex but not the configured interval beside it. A
# numeric job interval of 0.00001 stringifies 1e-05, the plain
# decimal regex reads it as no interval at all, and when the
# interval the loop runs stands different the state record
# silently omits configured_interval, losing the one number
# that says what was configured against what ran.
{
    my $configured = 0.00001;
    ok( "$configured" =~ /e/i,
        'configured exponent: a numeric 0.00001 stringifies in exponent form (premise)' )
      or diag("configured=$configured");
    my $r = _run_case( 'configured', 'issue584.configured' );
    ok( $r->{pid}, 'configured exponent: the loop child stands spawned (premise)' );
    ok( $r->{exited} && defined $r->{code} && $r->{code} == 0 && $r->{elapsed} < $bound_seconds,
        "configured exponent: single_tick returns cleanly inside $bound_seconds seconds" )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $r->{exited}, defined $r->{code} ? $r->{code} : 'undef', $r->{elapsed} );
    is( $r->{ticks}, 1, 'configured exponent: exactly one tick fired at once' );
    my $state = $r->{state} || {};
    ok( defined $state->{interval} && $state->{interval} == 0.5,
        'configured exponent: the state record carries the interval that ran' )
      or diag( 'state interval='
          . ( defined $state->{interval} ? $state->{interval} : 'undef' ) );
    ok( defined $state->{configured_interval}
          && abs( $state->{configured_interval} - 0.00001 ) < 0.000000001,
        'configured exponent: configured_interval stands present at 0.00001, never dropped for its exponent form' )
      or diag( 'configured_interval='
          . ( defined $state->{configured_interval}
            ? $state->{configured_interval}
            : 'undef' ) );
    ok( $r->{pid} && !Developer::Dashboard::GoRoutine::process_running( $r->{pid} ),
        'configured exponent: no loop child left standing' );
}

# The exponent extension opened one more spelling: 1e999
# passes the interval regex and numerifies to infinity, which
# reads positive, so the loop would keep it, advance the next
# due time to infinity and sleep forever after its first tick,
# and the state record carrying a bare inf is not even valid
# JSON, so loop_state can never read it back. A non-finite interval
# is invalid like any other: it falls back to thirty seconds,
# and a non-finite configured value never stands in state.
{
    my $huge = '1e999' + 0;
    ok( $huge > 0 && $huge - $huge != 0,
        'infinite interval: 1e999 numerifies non-finite yet positive (premise)' )
      or diag("huge=$huge");
    my $r = _run_case( 'infinite', 'issue584.infinite' );
    ok( $r->{pid}, 'infinite interval: the loop child stands spawned (premise)' );
    ok( $r->{exited} && defined $r->{code} && $r->{code} == 0 && $r->{elapsed} < $bound_seconds,
        "infinite interval: single_tick returns cleanly inside $bound_seconds seconds" )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $r->{exited}, defined $r->{code} ? $r->{code} : 'undef', $r->{elapsed} );
    is( $r->{ticks}, 1, 'infinite interval: exactly one tick fired at once' );
    my $state = $r->{state} || {};
    is( $state->{interval}, 30,
        'infinite interval: a non-finite interval falls back to thirty seconds, never Inf in state' )
      or diag( 'state interval='
          . ( defined $state->{interval} ? $state->{interval} : 'undef' ) );
    ok( $r->{pid} && !Developer::Dashboard::GoRoutine::process_running( $r->{pid} ),
        'infinite interval: no loop child left standing' );

    my $c = _run_case( 'infinite_configured', 'issue584.infinite-configured' );
    is( $c->{ticks}, 1,
        'infinite configured: exactly one tick fired at once on the ordinary interval' );
    my $configured_state = $c->{state} || {};
    ok( defined $configured_state->{interval} && $configured_state->{interval} == 0.5,
        'infinite configured: the state record carries the interval that ran' )
      or diag( 'state interval='
          . ( defined $configured_state->{interval}
            ? $configured_state->{interval}
            : 'undef' ) );
    ok( defined $configured_state->{interval}
          && !defined $configured_state->{configured_interval},
        'infinite configured: a non-finite configured interval never stands in state, and the state stands readable beside it' )
      or diag( 'configured_interval='
          . ( defined $configured_state->{configured_interval}
            ? $configured_state->{configured_interval}
            : 'undef, state unreadable' ) );
    ok( $c->{pid} && !Developer::Dashboard::GoRoutine::process_running( $c->{pid} ),
        'infinite configured: no loop child left standing' );
}

# Amazon Q on PR 597 at e9aa125e: the gate itself is the third
# site. _effective_interval_seconds carries the plain decimal
# regex with no exponent, and start_loop hands its answer to
# the loop, so a job whose interval stands numeric - exactly
# what decoding a JSON number leaves, 0.00001 reading 1e-05 -
# is clamped to thirty seconds before the loop ever sees it,
# while the same value as a JSON string passes untouched.
# Extending that regex opens 1e999 in its turn, so the finite
# side stands pinned beside it: non-finite falls back like any
# invalid value, never Inf onward into the loop or state.
{
    my $job = JSON::XS->new->decode('{"interval":0.00001}');
    ok( $job->{interval} == 0.00001 && "$job->{interval}" =~ /e/i,
        'effective exponent: a JSON number 0.00001 decodes numeric in exponent form (premise)' )
      or diag( 'decoded=' . $job->{interval} );
    my $effective = $runner->_effective_interval_seconds(
        { command => 'printf child', interval => $job->{interval}, allow_fast_poll => 1 } );
    ok( abs( $effective - 0.00001 ) < 0.000000001,
        'effective exponent: the gate keeps a numeric small positive interval, never clamping it to thirty' )
      or diag("effective=$effective");
    my $string = $runner->_effective_interval_seconds(
        { command => 'printf child', interval => '0.00001', allow_fast_poll => 1 } );
    ok( abs( $string - 0.00001 ) < 0.000000001,
        'effective exponent: the string spelling stands kept beside it (control)' )
      or diag("effective=$string");
    is( $runner->_effective_interval_seconds(
            { command => 'printf child', interval => '1e2', allow_fast_poll => 1 } ),
        100,
        'effective exponent: an exponent spelling reads its number, not the fallback' );
    is( $runner->_effective_interval_seconds(
            { command => 'printf child', interval => '1e999', allow_fast_poll => 1 } ),
        30,
        'effective exponent: 1e999 falls back to thirty, the extension never passing Inf' );
    is( $runner->_effective_interval_seconds(
            { command => 'printf child', interval => '1e999' + 0, allow_fast_poll => 1 } ),
        30,
        'effective exponent: a numeric Inf falls back to thirty beside it' );

    my $r = _run_case( 'effective_numeric', 'issue584.effective-numeric' );
    ok( $r->{pid}, 'effective route: the loop child stands spawned (premise)' );
    ok( $r->{exited} && defined $r->{code} && $r->{code} == 0 && $r->{elapsed} < $bound_seconds,
        "effective route: single_tick returns cleanly inside $bound_seconds seconds" )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $r->{exited}, defined $r->{code} ? $r->{code} : 'undef', $r->{elapsed} );
    is( $r->{ticks}, 1, 'effective route: exactly one tick fired at once' );
    my $state = $r->{state} || {};
    ok( defined $state->{interval}
          && abs( $state->{interval} - 0.00001 ) < 0.000000001,
        'effective route: start_loop gate to loop child keeps 0.00001 in state, never thirty' )
      or diag( 'state interval='
          . ( defined $state->{interval} ? $state->{interval} : 'undef' ) );
    ok( $r->{pid} && !Developer::Dashboard::GoRoutine::process_running( $r->{pid} ),
        'effective route: no loop child left standing' );
}

# The fourth interval site, swept on Ryan's word:
# RuntimeManager::_loop_job_for_named_start promotes an explicit
# manual collector to interval for a named start, and its rule
# was its own: digits only, at least one. A manual job carrying
# 1.5, or a JSON number 0.00001 reading 1e-05, was silently
# clamped to thirty seconds, while every other site keeps the
# same value. One interval rule everywhere: positive and
# finite stands kept whatever its spelling, anything else
# falls back to thirty. The method reads no manager state, so
# a bare manager stands it, as t/23 and t/236 already do.
{
    my $manager = bless {}, 'Developer::Dashboard::RuntimeManager';
    my $decoded = JSON::XS->new->decode('{"interval":0.00001}');
    ok( $decoded->{interval} == 0.00001 && "$decoded->{interval}" =~ /e/i,
        'manual named start: a JSON number 0.00001 decodes numeric in exponent form (premise)' )
      or diag( 'decoded=' . $decoded->{interval} );

    my $fractional = $manager->_loop_job_for_named_start(
        { name => 'm', schedule => 'manual', interval => 1.5 } );
    is( $fractional->{schedule}, 'interval',
        'manual named start: the manual collector stands promoted to interval' );
    ok( defined $fractional->{interval} && $fractional->{interval} == 1.5,
        'manual named start: a fractional 1.5 stands kept, never clamped to thirty' )
      or diag( 'interval='
          . ( defined $fractional->{interval} ? $fractional->{interval} : 'undef' ) );

    my $small = $manager->_loop_job_for_named_start(
        { name => 'm', schedule => 'manual', interval => $decoded->{interval} } );
    ok( defined $small->{interval}
          && abs( $small->{interval} - 0.00001 ) < 0.000000001,
        'manual named start: a numeric exponent-form 0.00001 stands kept, no one second floor of its own' )
      or diag( 'interval='
          . ( defined $small->{interval} ? $small->{interval} : 'undef' ) );

    is( $manager->_loop_job_for_named_start(
            { name => 'm', schedule => 'manual', interval => '1e2' } )->{interval},
        100,
        'manual named start: an exponent spelling reads its number, not the fallback' );

    for my $bad (
        [ 'a non-numeric interval', 'abc' ],
        [ 'interval 0',             0 ],
        [ '1e999',                  '1e999' ],
        [ 'a numeric Inf',          '1e999' + 0 ],
      )
    {
        my ( $label, $value ) = @{$bad};
        is( $manager->_loop_job_for_named_start(
                { name => 'm', schedule => 'manual', interval => $value } )->{interval},
            30,
            "manual named start: $label falls back to thirty, the extension never passing it on" );
    }
}

# Beside the four sites, the raw write at CollectorRunner 1130:
# _run_loop_worker writes the job interval itself into the
# error state. The worker re-reads its job fresh, so a JSON
# number 1e999 stands numeric Inf never stringified, the
# encoder writes a bare inf, and the one record that says the
# run failed is not valid JSON at all: loop_state dies on it
# for every later reader. The child dies run_once on a missing
# cwd, the reachable shape, never a stubbed failure.
{
    my $r = _run_case( 'worker_error_infinite', 'issue584.worker-error-infinite' );
    ok( $r->{pid}, 'worker error Inf: the worker child stands spawned (premise)' );
    ok( $r->{exited} && defined $r->{code} && $r->{code} == 255,
        'worker error Inf: the failing worker exits 255 through its error path' )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $r->{exited}, defined $r->{code} ? $r->{code} : 'undef', $r->{elapsed} );
    my $state = $r->{state} || {};
    ok( ( $state->{status} || '' ) eq 'error',
        'worker error Inf: the error state stands readable JSON, never a bare inf record' )
      or diag( 'state status='
          . ( defined $state->{status} ? $state->{status} : 'undef, state unreadable' ) );
    ok( ( $state->{status} || '' ) eq 'error'
          && ( !defined $state->{interval}
            || ( $state->{interval} =~ /^(?:\d+|\d*\.\d+)(?:[eE][+-]?\d+)?$/
                && $state->{interval} > 0
                && $state->{interval} - $state->{interval} == 0 ) ),
        'worker error Inf: no non-finite interval stands in the error state, absent or normalised' )
      or diag( 'state interval='
          . ( defined $state->{interval} ? $state->{interval} : 'undef' ) );
    ok( $r->{pid} && !Developer::Dashboard::GoRoutine::process_running( $r->{pid} ),
        'worker error Inf: no worker child left standing' );

    my $c = _run_case( 'worker_error_small', 'issue584.worker-error-small' );
    ok( $c->{exited} && defined $c->{code} && $c->{code} == 255,
        'worker error control: the failing worker exits 255 beside it' )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $c->{exited}, defined $c->{code} ? $c->{code} : 'undef', $c->{elapsed} );
    my $control = $c->{state} || {};
    ok( ( $control->{status} || '' ) eq 'error'
          && defined $control->{interval}
          && abs( $control->{interval} - 0.00001 ) < 0.000000001,
        'worker error control: a small positive interval stands kept in the error state' )
      or diag( 'state interval='
          . ( defined $control->{interval} ? $control->{interval} : 'undef' ) );
    ok( $c->{pid} && !Developer::Dashboard::GoRoutine::process_running( $c->{pid} ),
        'worker error control: no worker child left standing' );
}

# CodeRabbit on PR 597, the tiny end: a very small finite
# interval passes every regex and finiteness check, and the
# arithmetic advance then divides the stall by it. 1e-300
# needs a stall of years to overflow, but 1e-320 overflows on
# one second: beats reads Inf, ticks_due stands Inf, the state
# record carries a bare inf no reader can decode, and the next
# due time stands at infinity, so the loop sleeps forever
# after one tick. The contract is the outcome, never a
# spelling: a beats cap, an interval floor or a fallback all
# pass, so long as the state stands readable, ticks_due finite
# and the sleep finite. Same fake monotonic clock, anchored
# at 10000 and waking one second later.
{
    my $tiny = '1e-320' + 0;
    my $ratio = 1 / $tiny;
    ok( $tiny > 0 && $tiny - $tiny == 0 && $ratio - $ratio != 0,
        'tiny interval: 1e-320 stands finite and positive, and one second over it overflows (premise)' )
      or diag("tiny=$tiny ratio=$ratio");
    my $r = _run_case( 'tiny', 'issue584.tiny' );
    ok( $r->{pid}, 'tiny interval: the loop child stands spawned (premise)' );
    ok( $r->{exited} && defined $r->{code} && $r->{code} == 0,
        'tiny interval: the loop reaches its sleep and the sentinel, never spinning' )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $r->{exited}, defined $r->{code} ? $r->{code} : 'undef', $r->{elapsed} );
    is( $r->{ticks}, 1, 'tiny interval: the owed beats fire once, never burst' );
    my $state = $r->{state} || {};
    ok( ( $state->{status} || '' ) eq 'running',
        'tiny interval: the state record stands readable JSON, never a bare inf' )
      or diag( 'state status='
          . ( defined $state->{status} ? $state->{status} : 'undef, state unreadable' ) );
    ok( defined $state->{ticks_due}
          && $state->{ticks_due} =~ /^\d+(?:\.\d+)?(?:[eE][+-]?\d+)?$/
          && $state->{ticks_due} >= 1
          && $state->{ticks_due} - $state->{ticks_due} == 0,
        'tiny interval: ticks_due stands finite, capped, floored or fallen back, never Inf' )
      or diag( 'ticks_due='
          . ( defined $state->{ticks_due} ? $state->{ticks_due} : 'undef' ) );
    ok( defined $r->{sleep} && $r->{sleep} =~ /^\d+(?:\.\d+)?$/,
        'tiny interval: the sleep stands finite, the next due time never at infinity' )
      or diag( 'sleep=' . ( defined $r->{sleep} ? $r->{sleep} : 'undef' ) );
    ok( $r->{pid} && !Developer::Dashboard::GoRoutine::process_running( $r->{pid} ),
        'tiny interval: no loop child left standing' );
}

# The last raw write, CollectorRunner 145: run_once persists
# the job before it runs, interval raw. The worker error cell
# above dies on its missing cwd before this write, but a
# numeric Inf job with a real cwd reaches it: the encoder
# writes a bare inf into job.json, and read_job, the record
# every later start re-reads, dies on it. The contract is the
# outcome: the persisted job stands readable JSON with no
# non-finite interval, absent or normalised, and a small
# positive interval stands kept beside it.
{
    my $r = _run_case( 'run_once_infinite', 'issue584.run-once-infinite' );
    ok( $r->{pid}, 'run_once Inf: the child stands spawned (premise)' );
    ok( $r->{exited} && defined $r->{code} && $r->{code} == 0,
        'run_once Inf: the run with a real cwd returns cleanly' )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $r->{exited}, defined $r->{code} ? $r->{code} : 'undef', $r->{elapsed} );
    my $job = $r->{job} || {};
    is( $job->{name}, 'issue584.run-once-infinite',
        'run_once Inf: the persisted job stands readable JSON, never a bare inf record' );
    ok( ( $job->{name} || '' ) eq 'issue584.run-once-infinite'
          && ( !defined $job->{interval}
            || ( $job->{interval} =~ /^(?:\d+|\d*\.\d+)(?:[eE][+-]?\d+)?$/
                && $job->{interval} > 0
                && $job->{interval} - $job->{interval} == 0 ) ),
        'run_once Inf: no non-finite interval stands in the persisted job, absent or normalised' )
      or diag( 'job interval='
          . ( defined $job->{interval} ? $job->{interval} : 'undef' ) );
    ok( $r->{pid} && !Developer::Dashboard::GoRoutine::process_running( $r->{pid} ),
        'run_once Inf: no child left standing' );

    my $c = _run_case( 'run_once_small', 'issue584.run-once-small' );
    ok( $c->{exited} && defined $c->{code} && $c->{code} == 0,
        'run_once control: the small interval run returns cleanly beside it' )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $c->{exited}, defined $c->{code} ? $c->{code} : 'undef', $c->{elapsed} );
    my $control = $c->{job} || {};
    ok( ( $control->{name} || '' ) eq 'issue584.run-once-small'
          && defined $control->{interval}
          && abs( $control->{interval} - 0.00001 ) < 0.000000001,
        'run_once control: a small positive interval stands kept in the persisted job' )
      or diag( 'job interval='
          . ( defined $control->{interval} ? $control->{interval} : 'undef' ) );
    ok( $c->{pid} && !Developer::Dashboard::GoRoutine::process_running( $c->{pid} ),
        'run_once control: no child left standing' );
}

# The last sweep, first site: start_loop copies the job
# interval raw at CollectorRunner 503 and hands it to the loop
# process, whose starting state writes it as
# configured_interval whenever it differs from the effective
# interval, while the stored job keeps the same raw value.
# Reachable from ordinary config: a JSON number 1e999 decodes
# numeric Inf, the effective rule stringifies it in rejecting
# it, so the records stand readable JSON carrying the string
# Inf as an interval no reader can use, rather than a bare
# inf. Contract is the outcome: no non-finite interval in the
# starting state or the stored job, absent or normalised, and
# a valid configured 0.00001 floored to thirty stands kept.
{
    my $r = _run_case( 'start_loop_infinite', 'issue584.start-loop-infinite' );
    ok( $r->{pid}, 'start_loop Inf: the child stands spawned (premise)' );
    ok( $r->{exited} && defined $r->{code} && $r->{code} == 0,
        'start_loop Inf: the loop start returns cleanly' )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $r->{exited}, defined $r->{code} ? $r->{code} : 'undef', $r->{elapsed} );
    my $state = $r->{state} || {};
    is( $state->{status}, 'starting',
        'start_loop Inf: the starting state stands readable (premise)' );
    is( $state->{interval}, 30,
        'start_loop Inf: the interval that ran stands normalised to thirty' );
    my $finite = sub {
        my ($v) = @_;
        return !defined $v
          || ( $v =~ /^(?:\d+|\d*\.\d+)(?:[eE][+-]?\d+)?$/ && $v > 0 && $v - $v == 0 );
    };
    ok( ( $state->{status} || '' ) eq 'starting' && $finite->( $state->{configured_interval} ),
        'start_loop Inf: no non-finite configured_interval stands in the starting state, absent or normalised' )
      or diag( 'configured_interval='
          . ( defined $state->{configured_interval} ? $state->{configured_interval} : 'undef' ) );
    my $job = $r->{job} || {};
    ok( ( $job->{name} || '' ) eq 'issue584.start-loop-infinite' && $finite->( $job->{interval} ),
        'start_loop Inf: no non-finite interval stands in the stored job' )
      or diag( 'job interval=' . ( defined $job->{interval} ? $job->{interval} : 'undef' ) );
    ok( $r->{pid} && !Developer::Dashboard::GoRoutine::process_running( $r->{pid} ),
        'start_loop Inf: no child left standing' );

    my $c = _run_case( 'start_loop_small', 'issue584.start-loop-small' );
    ok( $c->{exited} && defined $c->{code} && $c->{code} == 0,
        'start_loop control: the floored loop start returns cleanly beside it' )
      or diag( sprintf 'exited=%s code=%s elapsed=%.2f',
        $c->{exited}, defined $c->{code} ? $c->{code} : 'undef', $c->{elapsed} );
    my $control = $c->{state} || {};
    ok( ( $control->{interval} || 0 ) == 30
          && defined $control->{configured_interval}
          && abs( $control->{configured_interval} - 0.00001 ) < 0.000000001,
        'start_loop control: a valid configured 0.00001 stands kept beside the floored thirty' )
      or diag( 'interval=' . ( defined $control->{interval} ? $control->{interval} : 'undef' )
          . ' configured=' . ( defined $control->{configured_interval} ? $control->{configured_interval} : 'undef' ) );
    ok( $c->{pid} && !Developer::Dashboard::GoRoutine::process_running( $c->{pid} ),
        'start_loop control: no child left standing' );
}

# The last sweep, second site: SkillManager _collector_details
# copies a skill config interval raw at 3451 into the usage
# metadata, and d2 skills usage -o json encodes that metadata
# whole. Reachable from an ordinary skill config: a JSON
# number 1e999 decodes numeric Inf never stringified on this
# route, so the encoder writes a bare inf and the command's
# JSON output is not JSON at all. Contract: the details
# round-trip as JSON with no non-finite interval, absent or
# normalised, and a small positive interval stands kept. The
# method reads no manager state beyond the config file, so a
# bare manager stands it.
{
    my $skill = File::Spec->catdir( $home, 'skill584' );
    my $config_dir = File::Spec->catdir( $skill, 'config' );
    require File::Path;
    File::Path::make_path($config_dir);
    my $write_config = sub {
        my ($interval_json) = @_;
        open my $fh, '>', File::Spec->catfile( $config_dir, 'config.json' )
          or die "Unable to write skill config: $!";
        print {$fh} '{"collectors":[{"name":"probe","command":"printf x","interval":'
          . $interval_json . '}]}';
        close $fh or die "Unable to close skill config: $!";
    };
    my $manager = bless {}, 'Developer::Dashboard::SkillManager';

    $write_config->('1e999');
    my $details = $manager->_collector_details( 'skill584', $skill );
    is( scalar @{$details}, 1,
        'skill details Inf: the configured collector stands listed (premise)' );
    my $encoded = JSON::XS->new->canonical->encode($details);
    my $round = eval { JSON::XS->new->decode($encoded) };
    ok( $round && $round->[0]{name} eq 'probe',
        'skill details Inf: the usage metadata round-trips as JSON, never a bare inf' )
      or diag("encoded=$encoded");
    my $interval = $round ? $round->[0]{interval} : 'unreadable';
    ok( $round
          && ( !defined $interval
            || ( $interval =~ /^(?:\d+|\d*\.\d+)(?:[eE][+-]?\d+)?$/
                && $interval > 0 && $interval - $interval == 0 ) ),
        'skill details Inf: no non-finite interval stands in the details, absent or normalised' )
      or diag( 'interval=' . ( defined $interval ? $interval : 'undef' ) );

    $write_config->('0.00001');
    my $small = $manager->_collector_details( 'skill584', $skill );
    ok( @{$small} == 1 && defined $small->[0]{interval}
          && abs( $small->[0]{interval} - 0.00001 ) < 0.000000001,
        'skill details control: a small positive interval stands kept' )
      or diag( 'interval='
          . ( @{$small} && defined $small->[0]{interval} ? $small->[0]{interval} : 'undef' ) );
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
the slip measured in the loop state. Two later cells carry
the CodeRabbit Minors on PR 597: a small positive interval
the effective rule returns in exponent form stands kept,
never rejected to the fallback, and the arithmetic advance
loses no beat on a float boundary, pinned on a fake
monotonic clock so the boundary is exact. A third cell on
the same clock pins the other side of that correction: no
beat is counted before its deadline, so a cycle forty
microseconds short of a day-long interval's next beat sleeps
those forty microseconds, never a further interval. A final
cell carries Amazon Q's finding on the same pull request: a
numeric configured interval in exponent form stands in the
state record as configured_interval when the interval that
ran differs, never dropped for its spelling. The exponent
spelling's other end is pinned too: 1e999 numerifies to
infinity and reads positive, so a non-finite interval falls
back to thirty seconds like any invalid value, and a
non-finite configured interval never stands in the state
record. The gate itself is pinned last: a JSON number
0.00001 decodes numeric in exponent form, and
_effective_interval_seconds must keep it rather than clamp
it to thirty before start_loop hands it to the loop, with
1e999 and a numeric Inf falling back beside it. The fourth
site and the raw write beside them close the sweep:
RuntimeManager::_loop_job_for_named_start must keep a manual
1.5 and a numeric exponent-form 0.00001 for a named start,
with invalid and non-finite values falling back, and
_run_loop_worker must never write a numeric Inf raw into its
error state, where a bare inf would leave the one failure
record unreadable JSON. The tiny end stands pinned beside
it on the fake clock: 1e-320 is finite and positive, one
second over it overflows the beats division to Inf, and the
outcome owed is readable state, finite ticks_due and a
finite sleep, by cap, floor or fallback alike. The last raw
write closes the sweep: run_once must never persist a numeric
Inf job interval into job.json, where a bare inf would leave
the record every later start re-reads unreadable, with a
small positive interval kept beside it. The final sweep
pins start_loop's raw configured copy, where a numeric Inf
lands as the string Inf in the starting state and stored
job, and SkillManager's collector details, where the same
value never stringified would leave d2 skills usage -o json
carrying a bare inf, each with a valid small interval kept
beside it.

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
