#!/usr/bin/env perl

use strict;
use warnings;
use utf8;

use Cwd qw(cwd);
use File::Spec;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use Socket qw(AF_UNIX SOCK_STREAM PF_UNSPEC);
use Test::More;
use Time::HiRes qw(time);

use lib 'lib';

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::FileSlurp;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::InternalCLI ();
use Developer::Dashboard::JSON qw(json_encode);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::GoRoutine ();

my $repo_root = cwd();

# _run_perl_child($source, @arguments)
# Runs an isolated Perl fixture through GoRoutine and returns its exit code.
# Input: Perl source and arguments passed to that source.
# Output: child exit code.
sub _run_perl_child {
    my ( $source, @arguments ) = @_;
    my @include = map { '-I' . File::Spec->catdir( $repo_root, $_ ) } qw(lib blib/lib blib/arch);
    my %options;
    my $coverage_switches = $ENV{HARNESS_PERL_SWITCHES};
    if ( defined $coverage_switches && length $coverage_switches && $coverage_switches =~ /Devel::Cover/ ) {
        # These fixtures normally inherit the temporary HOME as their CWD.
        # During coverage, start at the checkout so Devel::Cover recognizes the
        # repository modules loaded by each isolated GoRoutine child.
        $options{cwd} = $repo_root;
        $options{env} = { PERL5OPT => $coverage_switches };
    }
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, @include, '-e', $source, @arguments ],
        \%options,
    );
    die "GoRoutine spawn failed: $!" if !defined $pid;
    return Developer::Dashboard::GoRoutine::wait_process($pid);
}

# _spawn_sleeping_loop_process($name, $group)
# Starts a long-lived isolated Perl process for pid and process-group tests.
# Input: process title string and boolean requesting a private process group.
# Output: spawned process pid.
sub _spawn_sleeping_loop_process {
    my ( $name, $group ) = @_;
    my $source = q{
        my ($name) = @ARGV;
        $0 = $name;
        $ENV{DEVELOPER_DASHBOARD_LOOP_NAME} = $name;
        $SIG{TERM} = 'DEFAULT';
        select undef, undef, undef, 30;
    };
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', $source, $name ],
        { $group ? ( process_group => 1 ) : () },
    );
    die "GoRoutine spawn failed: $!" if !defined $pid;
    return $pid;
}

# ---------------------------------------------------------------------------
# Hermetic runtime rooted in a throwaway HOME. The config root resolves from
# the deepest .developer-dashboard layer discovered from the CWD, so we must
# chdir into the temp home before building any object.
# ---------------------------------------------------------------------------
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    workspace_roots => [ File::Spec->catdir( $home, 'workspace' ) ],
);
my $files           = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $collector_store = Developer::Dashboard::Collector->new( paths => $paths );
my $indicator_store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $runner          = Developer::Dashboard::CollectorRunner->new(
    collectors => $collector_store,
    files      => $files,
    indicators => $indicator_store,
    paths      => $paths,
);


# Issue 617: a spawn whose start token cannot be read
# fails closed, and a live pid is published only with its
# token, so a spawn mock handing over a bare number no
# process stands behind stages a holder the product
# rightly refuses. The spawn cells below therefore stand
# a real live child: a bounded sleeper holding no harness
# pipe, registered with the start token captured at
# spawn, ended only by that proven generation and reaped,
# never a bare number (t/46's discipline). On Windows no
# table token stands; the spawn layer holds a handle per
# child until it is collected, so an own child not yet
# exited cannot have had its pid reissued, and that is
# the only tokenless signal here. The real spawn is
# captured before any cell stubs it, so a spawn stub can
# launch the child it hands the product.
my $i617_real_spawn = \&Developer::Dashboard::GoRoutine::spawn;
my %i617_child_token;

# _i617_sleeper()
# Starts one real bounded sleeper, streams on the null
# device, and registers its captured start token.
# Input: none. Output: the child's real pid.
sub _i617_sleeper {
    my $null = File::Spec->devnull;
    my $pid  = $i617_real_spawn->(
        [ $^X, '-e', q{for ( 1 .. 1200 ) { select undef, undef, undef, 0.1 }} ],
        { stdin => $null, stdout => $null, stderr => $null },
    );
    die "i617 sleeper spawn returned no pid\n" if !$pid;
    my $token;
    for ( 1 .. 40 ) {
        my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
        $token = $row->{start_token} if ref $row eq 'HASH';
        last if defined $token && $token ne '';
        last if $^O eq 'MSWin32';
        select undef, undef, undef, 0.05;
    }
    die "i617 sleeper $pid start token never read; no unproven child is staged\n"
      if $^O ne 'MSWin32' && ( !defined $token || $token eq '' );
    $i617_child_token{$pid} = $token;
    return $pid;
}

# _i617_end_child($pid)
# Ends one registered sleeper by its captured generation
# exact and reaps it, bounded.
# Input: registered pid. Output: true value.
sub _i617_end_child {
    my ($pid) = @_;
    return 1 if !$pid || !exists $i617_child_token{$pid};
    my $token = delete $i617_child_token{$pid};
    if ( !Developer::Dashboard::GoRoutine::process_exited($pid) ) {
        if ( defined $token && $token ne '' ) {
            eval { Developer::Dashboard::GoRoutine::validate_and_signal( $pid, $token, 9 ) };
        }
        elsif ( $^O eq 'MSWin32' ) {
            Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
        }
    }
    for ( 1 .. 100 ) {
        last if Developer::Dashboard::GoRoutine::process_exited($pid);
        select undef, undef, undef, 0.05;
    }
    die "i617 sleeper $pid still standing after its proven KILL\n"
      if !Developer::Dashboard::GoRoutine::process_exited($pid);
    Developer::Dashboard::GoRoutine::wait_process($pid);
    return 1;
}

END { _i617_end_child($_) for keys %i617_child_token }

# _i617_record_exact($record, $pid, \%live_fields)
# Whether a record names the live child and carries every
# start token field the live holder reads, exact, and at
# least one token field at all.
# Input: record, live pid, live identity fields.
# Output: boolean.
sub _i617_record_exact {
    my ( $record, $pid, $live ) = @_;
    return 0 if ref $record ne 'HASH' || ( $record->{pid} // 0 ) != $pid;
    my @fields = grep { defined $live->{$_} } qw(startticks starttime);
    return 0 if !@fields;
    return 0 if grep { !defined $record->{$_} || "$record->{$_}" ne "$live->{$_}" } @fields;
    return 1;
}

# _i617_raw_loop_state($runner, $name, \%record)
# A pre-617 legacy loop record written straight to disk.
# Through the state writer another live tokenless pid is
# now dropped, so a tokenless legacy cell staged through
# the writer judges a pid-less record and passes
# vacuously, never the legacy one it names.
# Input: runner, name, record. Output: true value.
sub _i617_raw_loop_state {
    my ( $runner, $name, $record ) = @_;
    make_path( $runner->{paths}->collector_dir($name) );
    open my $fh, '>', $runner->_statefile($name) or die $!;
    print {$fh} json_encode($record);
    close $fh or die $!;
    return 1;
}

# _i617_loop_tokenless_premise($runner, $name, $pid)
# Whether the standing loop record names the live pid
# with no start token at all.
# Input: runner, name, pid. Output: boolean.
sub _i617_loop_tokenless_premise {
    my ( $runner, $name, $pid ) = @_;
    my $state = $runner->loop_state($name);
    return ref $state eq 'HASH' && ( $state->{pid} // 0 ) == $pid
      && !defined $state->{startticks} && !defined $state->{starttime} ? 1 : 0;
}

# _i617_loop_record_exact($runner, $name, $pid)
# Whether the standing loop record names the live child
# with its start token exact.
# Input: runner, name, pid. Output: boolean.
sub _i617_loop_record_exact {
    my ( $runner, $name, $pid ) = @_;
    return _i617_record_exact( $runner->loop_state($name), $pid,
        { $runner->_loop_identity_fields($pid) } );
}

{
    my $cwd_marker = File::Spec->catfile( $home, 'goroutine-child-cwd.txt' );
    my $source = q{
        use Cwd qw(cwd);
        open my $fh, '>', $ARGV[0] or die "Unable to write child cwd marker: $!";
        print {$fh} cwd(), "\n";
        close $fh or die "Unable to close child cwd marker: $!";
    };
    is( _run_perl_child( $source, $cwd_marker ), 0, 'GoRoutine coverage-CWD probe exits successfully' );
    open my $fh, '<', $cwd_marker or die "Unable to read child cwd marker '$cwd_marker': $!";
    my $child_cwd = <$fh>;
    close $fh or die "Unable to close child cwd marker '$cwd_marker': $!";
    my $expected_cwd = ( $ENV{HARNESS_PERL_SWITCHES} // q{} ) =~ /Devel::Cover/ ? $repo_root : $home;
    ( my $portable_child_cwd = $child_cwd ) =~ s{/private(?=/var/folders/)}{}g;
    ( my $portable_expected_cwd = "$expected_cwd\n" ) =~ s{/private(?=/var/folders/)}{}g;
    # Windows spells the same directory two ways: Cwd::cwd() returns
    # forward slashes while File::Temp::tempdir returns backslashes, so
    # the raw strings never match there (round 52, test 2). Compare
    # with one separator; Unix paths carry no backslashes to disturb.
    $portable_child_cwd =~ s{\\}{/}g;
    $portable_expected_cwd =~ s{\\}{/}g;
    is( $portable_child_cwd, $portable_expected_cwd, 'coverage-instrumented GoRoutine children start in the checkout while ordinary fixtures retain the temporary HOME cwd' );
}

# _proven_loop_state($runner, $name, $pid, %extra)
# Issue 479: records a loop the way its spawner does - pid, name and
# title plus the collector kind, this runtime/home scope and the live
# holder's start token. A tokenless record is a claim, not identity.
# Input: runner, collector name, live pid and extra state fields.
# Output: merged state hash reference.
sub _proven_loop_state {
    my ( $runner, $name, $pid, %extra ) = @_;
    return $runner->_write_loop_state( $name, {
        pid => $pid, name => $name, process_name => $runner->_process_title($name),
        status => 'running', %extra, $runner->_loop_identity_fields($pid) } );
}

# _scoped_loop_markers($runner, $name, $pid)
# The initial-environ evidence a real loop carries, as a reader seam:
# this loop's name AND this runtime's key and root, for one pid only.
# A bare name marker proves nothing; the gate itself runs for real.
# Input: runner, collector name, pid. Output: env-marker reader.
sub _scoped_loop_markers {
    my ( $runner, $name, $pid ) = @_;
    return sub {
        my ( undef, $asked, $key ) = @_;
        return undef if $asked != $pid;
        return $name                            if $key eq 'DEVELOPER_DASHBOARD_LOOP_NAME';
        return $runner->_runtime_state_key      if $key eq 'DEVELOPER_DASHBOARD_LOOP_RUNTIME';
        return $runner->{paths}->state_root     if $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return undef;
    };
}

# _spawn_verified_worker($dir, $name)
# A TERM-ignoring worker carrying a real worker's evidence: the
# collector-worker-foreground argv naming this collector and this
# process as its loop, and the worker title it sets on itself,
# announced ready only once both handler and title are in place.
# Input: directory, collector name. Output: worker pid.
sub _spawn_verified_worker {
    my ( $dir, $name ) = @_;
    my $ready = File::Spec->catfile( $dir, "verified-worker.$$.ready" );
    unlink $ready;
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e',
          q{my ( $name, $ready ) = @ARGV; $SIG{TERM} = 'IGNORE'; $0 = "d2 collector worker: $name"; open my $fh, '>', $ready or die $!; close $fh; select undef, undef, undef, 60;},
          $name, $ready, 'collector-worker-foreground', '--name', $name, '--loop-pid', $$ ],
        { process_group => 1 },
    );
    die "GoRoutine spawn failed: $!" if !defined $pid;
    my $deadline = time + 30;
    until ( -f $ready || time > $deadline ) { select undef, undef, undef, 0.02 }
    die "verified worker fixture $name never became ready" if !-f $ready;
    unlink $ready;
    return $pid;
}

my $PKG = 'Developer::Dashboard::CollectorRunner';

# write_raw_state: force a specific loop.json payload for a collector so the
# lifecycle readers see crafted state fields the normal writer would never
# emit (missing pid/name/process_name/status, non-hash JSON, etc.).
sub write_raw_state {
    my ( $name, $json ) = @_;
    my $file = File::Spec->catfile( $paths->collector_dir($name), 'loop.json' );
    open my $fh, '>', $file or die "Unable to write $file: $!";
    print {$fh} $json;
    close $fh or die "Unable to close $file: $!";
    return $file;
}

# ===========================================================================
# run_once: cwd resolution, indicator materialization exit-code handling.
# ===========================================================================

# L52 cwd fallback: a job without cwd falls through to cwd().
{
    my $result = $runner->run_once( { name => 'nocwd.collector', command => q{printf ok} } );
    is( $result->{exit_code}, 0, 'run_once defaults cwd to the process cwd when the job omits cwd' );
}

# L53 middle condition: a relative cwd that is not a path-registry method dies
# on the "does not exist" guard before any work happens.
{
    my $err = eval { $runner->run_once( { name => 'relcwd.collector', command => q{printf ok}, cwd => 'relative-not-a-method' } ); 1 } ? '' : $@;
    like( $err, qr/does not exist/, 'run_once rejects a relative cwd that is neither absolute nor a path-registry accessor' );
}

# L89 schedule: an explicit schedule value is used verbatim by mark_run_started.
{
    my $result = $runner->run_once( { name => 'sched.collector', command => q{printf ok}, cwd => $home, schedule => 'interval' } );
    is( $result->{exit_code}, 0, 'run_once accepts an explicit schedule on the job' );
    is( $collector_store->read_status('sched.collector')->{schedule}, 'interval', 'run_once records the explicit schedule verbatim' );
}

# L124 false side: a failing command whose indicator template also fails keeps
# the non-zero command exit code instead of forcing it to 255.
{
    my $result = $runner->run_once(
        {
            name      => 'failtemplate.collector',
            command   => q{printf 'not json'; exit 3},
            cwd       => $home,
            indicator => {
                name => 'failtemplate.indicator',
                icon => '[% a %]',
            },
        }
    );
    is( $result->{exit_code}, 3, 'run_once preserves a non-zero command exit code even when indicator materialization fails' );
}

# L104 left side: a runner without an indicator store skips indicator work.
{
    my $runner_no_indicators = Developer::Dashboard::CollectorRunner->new(
        collectors => $collector_store,
        files      => $files,
        paths      => $paths,
    );
    my $result = $runner_no_indicators->run_once(
        { name => 'noindicators.collector', command => q{printf ok}, cwd => $home, indicator => { name => 'x' } } );
    is( $result->{exit_code}, 0, 'run_once skips indicator materialization when no indicator store is configured' );
}

# ===========================================================================
# _materialize_indicator_state / _render_indicator_icon_template /
# _indicator_template_vars / _append_error_text / _collector_source.
# ===========================================================================

# L187/L188 required-argument dies.
like( ( eval { $runner->_materialize_indicator_state(); 1 } ? '' : $@ ), qr/Missing collector job/, '_materialize_indicator_state requires a job' );
like( ( eval { $runner->_materialize_indicator_state( job => { name => 'x' } ); 1 } ? '' : $@ ), qr/Missing indicator payload/, '_materialize_indicator_state requires an indicator payload' );

# L191: icon_template absent / empty / present.
{
    my $absent = $runner->_materialize_indicator_state( job => { name => 'm' }, indicator => { name => 'i' } );
    ok( !exists $absent->{icon}, '_materialize_indicator_state leaves icon untouched with no icon_template' );

    my $empty = $runner->_materialize_indicator_state( job => { name => 'm' }, indicator => { name => 'i', icon_template => '' } );
    ok( !exists $empty->{icon}, '_materialize_indicator_state skips rendering for an empty icon_template' );

    my $present = $runner->_materialize_indicator_state(
        job       => { name => 'm' },
        indicator => { name => 'i', icon_template => 'static' },
        stdout    => '{}',
    );
    is( $present->{icon}, 'static', '_materialize_indicator_state renders a present icon_template' );
}

# L208/L209 required-argument dies and L216 template-process failure.
like( ( eval { $runner->_render_indicator_icon_template(); 1 } ? '' : $@ ), qr/Missing collector name/, '_render_indicator_icon_template requires a collector name' );
like( ( eval { $runner->_render_indicator_icon_template( collector_name => 'c' ); 1 } ? '' : $@ ), qr/Missing indicator icon template/, '_render_indicator_icon_template requires a template' );
like(
    ( eval { $runner->_render_indicator_icon_template( collector_name => 'c', template => q{[% THROW myerr 'boom' %]}, stdout => '{"a":1}' ); 1 } ? '' : $@ ),
    qr/indicator icon template failed/,
    '_render_indicator_icon_template dies when the TT template fails to process',
);

# L228/L229/L238 template variable decoding.
like( ( eval { $runner->_indicator_template_vars(); 1 } ? '' : $@ ), qr/Missing collector name/, '_indicator_template_vars requires a collector name' );
like( ( eval { $runner->_indicator_template_vars( collector_name => 'c' ); 1 } ? '' : $@ ), qr/requires collector stdout JSON/, '_indicator_template_vars dies on an undef (defaulted-empty) stdout' );
{
    my $vars = $runner->_indicator_template_vars( collector_name => 'c', stdout => '[1,2,3]' );
    is_deeply( $vars->{data}, [ 1, 2, 3 ], '_indicator_template_vars decodes a non-hash payload into data only' );
    my $hash_vars = $runner->_indicator_template_vars( collector_name => 'c', stdout => '{"a":1}' );
    is( $hash_vars->{a}, 1, '_indicator_template_vars flattens a hash payload into template variables' );
}

# L250/L251/L252/L253 error-text merging.
is( $runner->_append_error_text( undef, 'boom' ), "boom\n", '_append_error_text tolerates an undef stderr' );
is( $runner->_append_error_text( 'keep', undef ), 'keep', '_append_error_text returns stderr unchanged for an undef error' );
is( $runner->_append_error_text( 'keep', '' ),    'keep', '_append_error_text returns stderr unchanged for an empty error' );
is( $runner->_append_error_text( 'abc', 'def' ), "abc\ndef\n", '_append_error_text separates a newline-less stderr from the appended error' );
is( $runner->_append_error_text( "abc\n", 'def' ), "abc\ndef\n", '_append_error_text does not double the separator when stderr already ends in a newline' );

# L263/L264/L265 source resolution.
like( ( eval { $runner->_collector_source( { command => '', code => '' } ); 1 } ? '' : $@ ), qr/missing command or code/, '_collector_source treats empty command and code as missing' );
like( ( eval { $runner->_collector_source( { name => 'named' } ); 1 } ? '' : $@ ), qr/'named' missing command or code/, '_collector_source names a hash job in its error' );
like( ( eval { $runner->_collector_source( bless {}, 'Some::Blessed' ); 1 } ? '' : $@ ), qr/'\(unnamed\)' missing/, '_collector_source labels a non-plain-hash job as unnamed' );

# L275 unknown/missing mode.
like( ( eval { $runner->_run_job(); 1 } ? '' : $@ ), qr/Missing collector mode/, '_run_job requires a mode' );

# ===========================================================================
# _collector_execution_policy / _effective_interval_seconds /
# _minimum_dashboard_command_interval_seconds / _is_dashboard_subcommand_collector.
# ===========================================================================

# L552/L553/L557.
is_deeply( [ $runner->_collector_execution_policy(undef) ], [ 'singleton', 1 ], '_collector_execution_policy defaults an undef job to singleton' );
is_deeply( [ $runner->_collector_execution_policy( { mode => '' } ) ], [ 'singleton', 1 ], '_collector_execution_policy treats an empty mode as singleton' );
is_deeply( [ $runner->_collector_execution_policy( { mode => 'multiple', multiple => 3 } ) ], [ 'multiple', 3 ], '_collector_execution_policy honors a bounded multiple limit' );
like( ( eval { $runner->_collector_execution_policy( { name => 'p', mode => 'multiple', multiple => 'abc' } ); 1 } ? '' : $@ ), qr/positive integer/, '_collector_execution_policy rejects a non-numeric multiple value' );
like( ( eval { $runner->_collector_execution_policy( { name => 'p', mode => 'multiple', multiple => 0 } ); 1 } ? '' : $@ ), qr/positive integer/, '_collector_execution_policy rejects a zero multiple value' );

# L570/L571/L572.
is( $runner->_effective_interval_seconds(undef),                 30, '_effective_interval_seconds defaults an undef job to 30s' );
is( $runner->_effective_interval_seconds( { interval => 'abc' } ), 30, '_effective_interval_seconds falls back for a non-numeric interval' );
is( $runner->_effective_interval_seconds( { interval => 0 } ),     30, '_effective_interval_seconds falls back for a non-positive interval' );
is( $runner->_effective_interval_seconds( { interval => 5 } ),     5,  '_effective_interval_seconds keeps a valid positive interval' );

# L590/L591 minimum floor env parsing.
{
    local $ENV{DEVELOPER_DASHBOARD_MIN_DASHBOARD_COMMAND_INTERVAL_SECONDS} = '';
    is( $runner->_minimum_dashboard_command_interval_seconds, 30, 'minimum floor defaults when the env value is empty' );
}
{
    local $ENV{DEVELOPER_DASHBOARD_MIN_DASHBOARD_COMMAND_INTERVAL_SECONDS} = 'abc';
    is( $runner->_minimum_dashboard_command_interval_seconds, 30, 'minimum floor defaults when the env value is non-numeric' );
}
{
    local $ENV{DEVELOPER_DASHBOARD_MIN_DASHBOARD_COMMAND_INTERVAL_SECONDS} = '15';
    is( $runner->_minimum_dashboard_command_interval_seconds, 15, 'minimum floor honors a numeric env value' );
}

# L603/L605/L607.
is( $runner->_is_dashboard_subcommand_collector('not-a-hash'), 0, '_is_dashboard_subcommand_collector rejects a non-hash job' );
is( $runner->_is_dashboard_subcommand_collector( { command => '' } ), 0, '_is_dashboard_subcommand_collector rejects an empty command' );
is( $runner->_is_dashboard_subcommand_collector( { command => '/opt/tools/dashboard status' } ), 1, '_is_dashboard_subcommand_collector detects an absolute d2 path command' );

# ===========================================================================
# _sleep_until_next_tick internals.
# ===========================================================================
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::sleep = sub { return 0 };
    is( $runner->_sleep_until_next_tick( interval => -5 ), 1, '_sleep_until_next_tick clamps a negative interval to zero' );
    is( $runner->_sleep_until_next_tick(),                 1, '_sleep_until_next_tick tolerates a missing interval and worker set' );
    is( $runner->_sleep_until_next_tick( interval => 0.3, active_workers => {} ), 1, '_sleep_until_next_tick drains a positive interval through its slices' );
}

# ===========================================================================
# _active_worker_pids / _state_active_worker_pids / _reap_finished_loop_workers.
# ===========================================================================
is_deeply( [ $runner->_active_worker_pids(undef) ], [], '_active_worker_pids tolerates an undef worker set' );
is( $runner->_reap_finished_loop_workers(undef), 0, '_reap_finished_loop_workers tolerates an undef worker set' );
is_deeply( [ $runner->_state_active_worker_pids(undef) ], [], '_state_active_worker_pids rejects an undef name' );
is_deeply( [ $runner->_state_active_worker_pids('') ],    [], '_state_active_worker_pids rejects an empty name' );
{
    $runner->_write_loop_state( 'awp.collector', { active_worker_pids => [ 5, 5, 0, -1, 'x', undef, 7 ] } );
    is_deeply( [ $runner->_state_active_worker_pids('awp.collector') ], [ 5, 7 ], '_state_active_worker_pids filters and de-dupes recorded worker pids' );
}

# ===========================================================================
# _same_pid_namespace / _pid_namespace_id and pid-shape guards.
# ===========================================================================
is( $runner->_same_pid_namespace(undef), 0, '_same_pid_namespace rejects an undef pid' );
is( $runner->_same_pid_namespace('abc'), 0, '_same_pid_namespace rejects a non-numeric pid' );
is( $runner->_same_pid_namespace(0),     0, '_same_pid_namespace rejects a zero pid' );
is( $runner->_same_pid_namespace($$),    1, '_same_pid_namespace treats the current pid as same-namespace' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_pid_namespace_id = sub { return undef };
    is( $runner->_same_pid_namespace($$), 1, '_same_pid_namespace assumes same namespace when the current ns id is unavailable' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_pid_namespace_id = sub { return '' };
    is( $runner->_same_pid_namespace($$), 1, '_same_pid_namespace assumes same namespace when a target ns id is empty' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_pid_namespace_id = sub { my ( undef, $pid ) = @_; return $pid == $$ ? 'ns:current' : '' };
    is( $runner->_same_pid_namespace(1), 1, '_same_pid_namespace assumes same namespace when the target ns id is empty but the current is known' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_pid_namespace_id = sub { my ( undef, $pid ) = @_; return $pid == $$ ? 'ns:a' : 'ns:b' };
    is( $runner->_same_pid_namespace(1), 0, '_same_pid_namespace rejects a differing target namespace' );
}

# _reap_child_process / _pid_is_running pid-shape guards.
is( $runner->_reap_child_process(undef), 0, '_reap_child_process rejects an undef pid' );
is( $runner->_reap_child_process('abc'), 0, '_reap_child_process rejects a non-numeric pid' );
is( $runner->_reap_child_process(0),     0, '_reap_child_process rejects a zero pid' );
is( $runner->_pid_is_running(undef), 0, '_pid_is_running rejects an undef pid' );
is( $runner->_pid_is_running('abc'), 0, '_pid_is_running rejects a non-numeric pid' );
is( $runner->_pid_is_running(0),     0, '_pid_is_running rejects a zero pid' );

# ===========================================================================
# _is_managed_loop / _state_confirms_managed_loop.
# ===========================================================================
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 0 };
    is( $runner->_is_managed_loop( $$, 'demo' ), 0, '_is_managed_loop rejects a pid outside the current namespace' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace     = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = sub {
        my ( undef, undef, $key ) = @_;
        return 'other-loop'                 if $key eq 'DEVELOPER_DASHBOARD_LOOP_NAME';
        return $runner->_runtime_state_key  if $key eq 'DEVELOPER_DASHBOARD_LOOP_RUNTIME';
        return $runner->{paths}->state_root if $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return undef;
    };
    local *Developer::Dashboard::CollectorRunner::_read_process_title      = sub { return 'unrelated' };
    is( $runner->_is_managed_loop( $$, 'demo' ), 0, '_is_managed_loop rejects a pid whose env marker names a different loop' );
}

is( $runner->_state_confirms_managed_loop( undef, $$ ), 0, '_state_confirms_managed_loop rejects an undef name' );
is( $runner->_state_confirms_managed_loop( '',    $$ ), 0, '_state_confirms_managed_loop rejects an empty name' );
is( $runner->_state_confirms_managed_loop( 'demo', 0 ), 0, '_state_confirms_managed_loop rejects a falsy pid' );
{
    write_raw_state( 'confirm.array', '[1,2,3]' );
    is( $runner->_state_confirms_managed_loop( 'confirm.array', $$ ), 0, '_state_confirms_managed_loop rejects non-hash recorded state' );
}
{
    write_raw_state( 'confirm.pid', json_encode( { pid => 0 } ) );
    is( $runner->_state_confirms_managed_loop( 'confirm.pid', $$ ), 0, '_state_confirms_managed_loop rejects a mismatched recorded pid' );
}
{
    write_raw_state( 'confirm.name', json_encode( { pid => $$ } ) );
    is( $runner->_state_confirms_managed_loop( 'confirm.name', $$ ), 0, '_state_confirms_managed_loop rejects a missing recorded name' );
}
{
    write_raw_state( 'confirm.title', json_encode( { pid => $$, name => 'confirm.title' } ) );
    is( $runner->_state_confirms_managed_loop( 'confirm.title', $$ ), 0, '_state_confirms_managed_loop rejects a missing recorded process title' );
}
{
    write_raw_state( 'confirm.stopped', json_encode( { pid => $$, name => 'confirm.stopped', process_name => $runner->_process_title('confirm.stopped'), status => 'stopped' } ) );
    is( $runner->_state_confirms_managed_loop( 'confirm.stopped', $$ ), 0, '_state_confirms_managed_loop rejects a recorded loop that already marked itself stopped' );
}
{
    write_raw_state( 'confirm.ok', json_encode( { pid => $$, name => 'confirm.ok', process_name => $runner->_process_title('confirm.ok'), status => 'running' } ) );
    is( $runner->_state_confirms_managed_loop( 'confirm.ok', $$ ), 0, '_state_confirms_managed_loop refuses a tokenless record, pid name and title notwithstanding' );
    write_raw_state( 'confirm.ok', json_encode( { pid => $$, name => 'confirm.ok', process_name => $runner->_process_title('confirm.ok'), status => 'running', $runner->_loop_identity_fields($$), startticks => '1', starttime => '1' } ) );
    is( $runner->_state_confirms_managed_loop( 'confirm.ok', $$ ), 0, '_state_confirms_managed_loop refuses a holder whose start token is not the record token' );
    write_raw_state( 'confirm.ok', json_encode( { pid => $$, name => 'confirm.ok', process_name => $runner->_process_title('confirm.ok'), status => 'running', $runner->_loop_identity_fields($$), kind => 'serve' } ) );
    is( $runner->_state_confirms_managed_loop( 'confirm.ok', $$ ), 0, '_state_confirms_managed_loop refuses another kind record, token exact and all' );
    write_raw_state( 'confirm.ok', json_encode( { pid => $$, name => 'confirm.ok', process_name => $runner->_process_title('confirm.ok'), status => 'running', $runner->_loop_identity_fields($$) } ) );
    is( $runner->_state_confirms_managed_loop( 'confirm.ok', $$ ), 1, '_state_confirms_managed_loop confirms a live recorded loop identity' );
}
{
    # Matching identity with no recorded status: the status fallback yields the
    # empty string, which is not 'stopped', so the loop is still confirmed.
    write_raw_state( 'confirm.nostatus', json_encode( { pid => $$, name => 'confirm.nostatus', process_name => $runner->_process_title('confirm.nostatus'), $runner->_loop_identity_fields($$) } ) );
is( $runner->_state_confirms_managed_loop( 'confirm.nostatus', $$ ), 1, '_state_confirms_managed_loop confirms a live recorded loop with no recorded status' );
}

# ===========================================================================
# _read_process_env_marker / _read_process_title / _read_process_state.
# ===========================================================================
is( $runner->_read_process_env_marker( 999999999, 'ANY' ), undef, '_read_process_env_marker returns undef for an unreadable environ' );
SKIP: {
    skip 'procfs environment unavailable', 1 if !-r "/proc/$$/environ";
    ok( defined $runner->_read_process_env_marker( $$, 'PATH' ),
        '_read_process_env_marker reads a present env marker for the current process' );
}

# A child that clears %ENV before exec has a genuinely empty (zero-length)
# environ, which reads back as a defined empty string and drives the
# empty-environ return path.
#
# This used to delegate to `env -i sleep 30` and poll /proc/<pid>/cmdline for
# /sleep/, but the intermediate env process already matches that pattern in its
# own cmdline, so the poll returned on its first iteration - before env had
# exec'd sleep and installed the empty environment. Measured 10 runs out of 10,
# the environ at that moment was still the inherited one (1564 and 1820 bytes in
# two samples), so whether the routine below saw an empty environ at all came
# down to env finishing its exec inside the gap between the poll exiting and the
# call being made. Nothing pinned that: is($marker, undef) is satisfied just as
# well by a populated environ that lacks the key, so the empty-environ leg could
# stop being exercised without a single assertion failing. Clearing the
# environment in this very child process removes the intermediate process entirely, and
# the environ assertion below turns the precondition into a real one.
SKIP: {
    skip 'empty environment probe requires procfs', 2 if !-r "/proc/$$/environ";
    my ($sleep_bin) = grep { -x } qw(/bin/sleep /usr/bin/sleep);
    skip 'no sleep binary available to hold an empty environment open', 2 if !defined $sleep_bin;
    my $probe_title = 'dd-empty-environ-probe';
    my $child = Developer::Dashboard::GoRoutine::spawn(
        [
            $^X, '-e',
            'my ($sleep, $title, $duration) = @ARGV; %ENV = (); exec { $sleep } $title, $duration; die "exec failed: $!\n";',
            '--', $sleep_bin, $probe_title, '30'
        ],
        {},
    );
    # Poll on the exec'd argv[0] together with the empty environ: neither
    # alone proves the child has reached the post-exec state. The title is
    # argv[0] after exec, but it is NOT at offset 0 of the cmdline string
    # under an emulator - qemu-aarch64 prefixes the exec'd argv with its own
    # binary path, so the title sits at a later offset - and before exec the
    # title is already present as an argument to the -e program while the
    # environ is still the inherited (populated) one. So the title is matched
    # as a substring, and the match is only accepted once the environ reads
    # back empty. A zombie's cmdline is empty, so it can never match the
    # title and the poll cannot mistake a dead child for a live one.
    #
    # BOUND BY WALL-CLOCK, NOT A POLL COUNT (DD-767, closing a gap DD-482
    # specified but never shipped). DD-482 measured 678 polls (~6.8s) needed
    # under coverage on a quiet host - a fixed iteration count is not a time
    # bound, since each poll's own cost varies with instrumentation overhead
    # and host contention, the two things this bound most needs to survive.
    # Raising the count to 3000 still failed a third time on a genuinely
    # loaded host (DD-767); raising it again would be the same fix shipped a
    # third time, to fail a fourth - the bound is expressed in seconds
    # instead, with real headroom over the measured need.
    #
    # Widening a poll loop is normally a smell, and in this repo it has been
    # an actual defect (a loop once widened past a sleep that was silently
    # zero). The difference is that the mechanism here was demonstrated
    # before the bound was changed, and the timeout below now reports what
    # it saw so a future failure is diagnosable instead of a bare undef.
    my $probe_deadline_seconds = $ENV{DD_EMPTY_ENVIRON_PROBE_SECONDS} || 60;
    my $probe_environ;
    my $probe_polls    = 0;
    my $probe_deadline = time() + $probe_deadline_seconds;
    while ( time() < $probe_deadline ) {
        $probe_polls++;
        my $cmdline = '';
        if ( open my $cf, '<', "/proc/$child/cmdline" ) { local $/; $cmdline = <$cf>; close $cf; }
        if ( defined $cmdline && index( $cmdline, $probe_title ) >= 0 ) {
            if ( open my $ef, '<', "/proc/$child/environ" ) { local $/; $probe_environ = <$ef>; close $ef; }
            if ( defined $probe_environ && $probe_environ eq '' ) {
                last;
            }
            $probe_environ = undef;
        }
        select undef, undef, undef, 0.01;
    }

    # A bare "got undef" says nothing about which of the two very different
    # failures happened: the child never reached its exec, or its environ could
    # not be read. Note that undef never means "the environ was empty" -- a
    # genuinely empty /proc/<pid>/environ reads back as '' with length 0.
    #
    # "-e /proc/<pid>" is TRUE FOR A ZOMBIE (DD-767), so the old "alive/gone"
    # wording could report a dead child as alive. Read the actual cmdline
    # too: together with state it distinguishes exec-never-ran (cmdline is
    # still the parent interpreter), exec-ran-with-unexpected-argv0, and
    # genuinely-died.
    if ( !defined $probe_environ ) {
        my $state = eval {
            open my $st, '<', "/proc/$child/stat" or die;
            my $line = <$st>;
            close $st;
            ( split / /, $line )[2];
        } // '?';
        my $cmd = '';
        if ( open my $cf, '<', "/proc/$child/cmdline" ) { local $/; $cmd = <$cf> // ''; close $cf; }
        $cmd =~ s/\0/ /g;
        $cmd = '(empty)' if $cmd eq '';
        diag("probe gave up after $probe_polls polls (deadline ${probe_deadline_seconds}s); "
            . "child state=$state cmdline=<$cmd> expected argv[0]=<$probe_title>");
    }
    # Pin the precondition the coverage below depends on. Without this the
    # marker assertion is satisfied by any environ that lacks the key, so the
    # empty-environ leg can stop being exercised without a single test failing.
    is( $probe_environ, '', 'the probe child exposes a readable zero-length environ' );
    is( $runner->_read_process_env_marker( $child, 'ANY' ), undef, '_read_process_env_marker returns undef for an empty environ' );
    Developer::Dashboard::GoRoutine::terminate_process( $child, 'KILL' );
    Developer::Dashboard::GoRoutine::wait_process($child);
}

# _read_process_title: proc cmdline path, then the ps fallback under a mocked
# capture so every exit-code and defined-title branch is exercised.
{
    # On Windows the reader returns the CIM launch command line for a
    # live process (the t/07 work: a $0 assignment never rewrites the
    # Windows launch command line, but the process table still lists
    # the full launch command), so the title is defined there too; on
    # a Unix host the current process always has a readable cmdline.
    if ( $^O eq 'MSWin32' ) {
        my $title = $runner->_read_process_title($$);
        ok( defined $title && $title ne '', '_read_process_title reads the current process command line on Windows via CIM' );
    }
    else {
        my $title = $runner->_read_process_title($$);
        ok( defined $title && $title ne '', '_read_process_title reads the current process cmdline' );
    }
}
{
    # Windows branch: with procfs mocked away the reader takes the CIM
    # path on a live Windows host, where PowerShell resolves, so the
    # capture runs once and returns the trimmed title; on a simulated
    # Windows there is no PowerShell to run, so it returns undef
    # without spawning anything at all. Proved on Linux by mocking
    # the procfs read and localizing the platform; on Windows the
    # branch is live.
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { return undef };
    my $capture_called = 0;
    local *Developer::Dashboard::CollectorRunner::capture = sub { $capture_called++; return ( 'ps-title   ', '', 0 ) };
    {
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        if ( $^O eq 'MSWin32' ) {
            is( $runner->_read_process_title($$), 'ps-title', 'on Windows _read_process_title reads the title via CIM when procfs is unavailable' );
        }
        else {
            is( $runner->_read_process_title($$), undef, 'on Windows _read_process_title returns undef without spawning ps' );
        }
    }
    if ( $^O eq 'MSWin32' ) {
        is( $capture_called, 1, 'on Windows _read_process_title calls capture once for the CIM read' );
    }
    else {
        is( $capture_called, 0, 'on Windows _read_process_title does not spawn ps at all' );
    }
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { return undef };
    {
        local *Developer::Dashboard::CollectorRunner::capture = sub { return ( 'ps-title   ', '', 0 ) };
        is( $runner->_read_process_title($$), 'ps-title', '_read_process_title trims a successful ps fallback title' );
    }
    {
        local *Developer::Dashboard::CollectorRunner::capture = sub { return ( '', '', 1 ) };
        is( $runner->_read_process_title($$), undef, '_read_process_title returns undef when the ps fallback exits non-zero' );
    }
    {
        local *Developer::Dashboard::CollectorRunner::capture = sub { return ( undef, '', undef ) };
        is( $runner->_read_process_title($$), undef, '_read_process_title returns undef when the ps fallback yields no title' );
    }
}

# _read_process_state: procfs parse variants plus the ps fallback.
{
    no warnings 'redefine';
    {
        local *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { return '4242 (cmd) R 1 4242 4242' };
        is( $runner->_read_process_state($$), 'R', '_read_process_state parses a running state from procfs stat' );
    }
    {
        local *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { return 'garbage-without-format' };
        local *Developer::Dashboard::CollectorRunner::capture         = sub { return ( ' Ss ', '', 0 ) };
        if ( $^O eq 'MSWin32' ) {
            # ps does not exist on Windows, so a state procfs did not
            # supply is simply unavailable there (the product returns
            # early) and the callers treat undef as unknown.
            is( $runner->_read_process_state($$), undef, '_read_process_state returns undef on Windows, where ps does not exist and state is unavailable' );
        }
        else {
            is( $runner->_read_process_state($$), 'S', '_read_process_state falls back to ps when procfs stat is unparseable' );
        }
    }
    {
        local *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { return '' };
        local *Developer::Dashboard::CollectorRunner::capture         = sub { return ( 'R', '', 0 ) };
        if ( $^O eq 'MSWin32' ) {
            is( $runner->_read_process_state($$), undef, '_read_process_state returns undef on Windows, where ps does not exist and state is unavailable' );
        }
        else {
            is( $runner->_read_process_state($$), 'R', '_read_process_state falls back to ps when procfs stat is empty' );
        }
    }
    {
        local *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { return undef };
        local *Developer::Dashboard::CollectorRunner::capture         = sub { return ( '', '', 1 ) };
        is( $runner->_read_process_state($$), undef, '_read_process_state returns undef when the ps fallback exits non-zero' );
    }
    {
        local *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { return undef };
        local *Developer::Dashboard::CollectorRunner::capture         = sub { return ( undef, '', undef ) };
        is( $runner->_read_process_state($$), undef, '_read_process_state returns undef when the ps fallback yields no state' );
    }
    {
        local *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { return undef };
        local *Developer::Dashboard::CollectorRunner::capture         = sub { return ( '', '', 0 ) };
        is( $runner->_read_process_state($$), undef, '_read_process_state returns undef when the ps fallback state is empty' );
    }
}

# ===========================================================================
# loop_state error/empty/retry paths.
# ===========================================================================
is( $runner->loop_state('missing.loop'), undef, 'loop_state returns undef when no state file exists' );
{
    # An unreadable-but-present state file makes the open fail.
    my $file = write_raw_state( 'unreadable.loop', json_encode( { status => 'running' } ) );
  SKIP: {
        chmod 0000, $file or skip 'chmod not honored on this filesystem', 1;
        # Was `if -r $file`. Filetest operators are mode-bit arithmetic and
        # special-case uid 0, so -r answers true for root even where the open is
        # denied. Probe by attempting it.
        if ( open my $probe, '<', $file ) {
            close $probe or die "Unable to close probe on $file: $!";
            skip 'this process can read a mode-0000 file, so the open failure cannot occur', 1;
        }
        like( ( eval { $runner->loop_state('unreadable.loop'); 1 } ? '' : $@ ), qr/Unable to read/, 'loop_state dies when a present state file cannot be opened' );
        chmod 0600, $file;
    }
}
{
    write_raw_state( 'emptypayload.loop', '' );
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::sleep = sub { return 0 };
    like( ( eval { $runner->loop_state('emptypayload.loop'); 1 } ? '' : $@ ), qr/was empty/, 'loop_state reports a truly empty state payload' );
}
{
    write_raw_state( 'nonref.loop', '{ not: valid json' );
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::sleep = sub { return 0 };
    ok( !eval { $runner->loop_state('nonref.loop'); 1 }, 'loop_state dies after retrying an undecodable state payload' );
}
{
    # A decode that yields a falsy-but-defined value (no exception) drives the
    # default decode-error fallback message.
    write_raw_state( 'falsydecode.loop', '{}' );
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::sleep       = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::json_decode_stored = sub { return 0 };
    ok( !eval { $runner->loop_state('falsydecode.loop'); 1 }, 'loop_state falls back to the default decode-error message when json_decode yields a falsy value' );
}

# ===========================================================================
# _write_loop_state: undef data merge and temp-open failure.
# ===========================================================================
{
    my $state = $runner->_write_loop_state( 'undefdata.loop', undef );
    is( $state->{name}, 'undefdata.loop', '_write_loop_state tolerates an undef data payload' );
}
{
  SKIP: {
        my $dir = $paths->collector_dir('nowrite.loop');
        chmod 0500, $dir or skip 'chmod not honored on this filesystem', 1;
        # Was `if -w $dir`. Probe by attempting to create a file: -w is mode-bit
        # arithmetic and answers true for uid 0 whatever the mode.
        my $wprobe = File::Spec->catfile( $dir, '.write-probe' );
        if ( open my $probe, '>', $wprobe ) {
            close $probe or die "Unable to close probe on $wprobe: $!";
            unlink $wprobe;
            skip 'this process can write into a mode-0500 directory, so the write failure cannot occur', 1;
        }
        like( ( eval { $runner->_write_loop_state( 'nowrite.loop', { status => 'running' } ); 1 } ? '' : $@ ), qr/Unable to write/, '_write_loop_state dies when the temp state file cannot be opened' );
        chmod 0700, $dir;
    }
}

# ===========================================================================
# slurp_file failure (CollectorRunner.pm-shaped call: text mode, dies on missing).
# ===========================================================================
like( ( eval { Developer::Dashboard::FileSlurp::slurp_file( File::Spec->catfile( $home, 'no-such-slurp-file' ) ); 1 } ? '' : $@ ), qr/Unable to read/, 'slurp_file (CollectorRunner.pm-shaped call) dies for a missing file' );

# ===========================================================================
# _descriptor_is_inherited_pipe fd classification.
# ===========================================================================
is( $runner->_descriptor_is_inherited_pipe(undef), 0, '_descriptor_is_inherited_pipe rejects an undef fd' );
is( $runner->_descriptor_is_inherited_pipe('abc'), 0, '_descriptor_is_inherited_pipe rejects a non-numeric fd' );
is( $runner->_descriptor_is_inherited_pipe(999999999), 0, '_descriptor_is_inherited_pipe rejects an fd with no symlink target' );
{
    open my $reg, '>', File::Spec->catfile( $home, 'fd-regular' ) or die $!;
    is( $runner->_descriptor_is_inherited_pipe( fileno($reg) ), 0, '_descriptor_is_inherited_pipe ignores a plain-file fd without close_ipc' );
    is( $runner->_descriptor_is_inherited_pipe( fileno($reg), close_ipc => 1 ), 0, '_descriptor_is_inherited_pipe ignores a plain-file fd even with close_ipc' );
    close $reg;

    socketpair my $sa, my $sb, AF_UNIX, SOCK_STREAM, PF_UNSPEC or die "socketpair failed: $!";
    is( $runner->_descriptor_is_inherited_pipe( fileno($sa), close_ipc => 1 ), 1, '_descriptor_is_inherited_pipe treats a socket fd as an IPC endpoint under close_ipc' );
    close $sa;
    close $sb;
}

# ===========================================================================
# _current_perl_command / _dashboard_core_helper_path /
# _helper_file_supports_internal_command / _powershell_command /
# _powershell_single_quote / _replace_path_via_powershell /
# _overwrite_state_file_in_place / _spawn_windows_background_command.
# ===========================================================================

# _current_perl_command: Windows branch and the $^X shape guards on Linux.
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows = sub { return 1 };
    {
        local *Developer::Dashboard::CollectorRunner::command_in_path = sub { return '/win/perl' };
        local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::CollectorRunner::command_in_path;
        is( $runner->_current_perl_command, '/win/perl', '_current_perl_command prefers perl on Windows when present' );
    }
    {
        my %answers = ( 'perl' => undef, 'perl.exe' => '/win/perl.exe' );
        local *Developer::Dashboard::CollectorRunner::command_in_path = sub { return $answers{ $_[0] } };
        local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::CollectorRunner::command_in_path;
        is( $runner->_current_perl_command, '/win/perl.exe', '_current_perl_command falls back to perl.exe on Windows' );
    }
    {
        local *Developer::Dashboard::CollectorRunner::command_in_path = sub { return undef };
        local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::CollectorRunner::command_in_path;
        local $^X = 'x';
        is( $runner->_current_perl_command, 'x', '_current_perl_command falls through to $^X when no Windows perl is resolvable' );
    }
}
SKIP: {
    # The Linux path is unreachable on Windows: _current_perl_command takes
    # the Windows branch first there, so the mocked '/usr/bin/perl' is what
    # a Windows host returns, not $^X.
    skip 'the Linux _current_perl_command path is unreachable on Windows', 4 if $^O eq 'MSWin32';
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::command_in_path = sub { return '/usr/bin/perl' };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::CollectorRunner::command_in_path;
    is( $runner->_current_perl_command, $^X, '_current_perl_command returns a runnable $^X on Linux' );
    {
        local $^X = '';
        is( $runner->_current_perl_command, '/usr/bin/perl', '_current_perl_command skips an empty $^X' );
    }
    {
        no warnings 'uninitialized';
        local $^X = undef;
        is( $runner->_current_perl_command, '/usr/bin/perl', '_current_perl_command skips an undef $^X' );
    }
    {
        local $^X = File::Spec->catfile( $home, 'not-a-real-perl-binary' );
        is( $runner->_current_perl_command, '/usr/bin/perl', '_current_perl_command skips a non-existent $^X' );
    }
}

# _dashboard_core_helper_path: the command argument is REQUIRED since DD-669 reconciled
# the two per-class copies, which differed only in their default. A bare call is now a
# misuse rather than a supported form, and must still answer deterministically with the
# staged path rather than warning - _helper_file_supports_internal_command rejects an
# undef command, so both lookups miss and the staged path falls out of the end.
is( $runner->_dashboard_core_helper_path(), $runner->_dashboard_core_helper_path(''),
    '_dashboard_core_helper_path answers the staged path for a missing command instead of warning' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::InternalCLI::_helper_asset_path = sub { return undef };
    ok( defined $runner->_dashboard_core_helper_path('collector-loop-foreground'), '_dashboard_core_helper_path tolerates an undef shipped helper path' );
}

# _helper_file_supports_internal_command: argument guards and unreadable file.
is( $runner->_helper_file_supports_internal_command( undef, 'cmd' ), 0, '_helper_file_supports_internal_command rejects an undef path' );
is( $runner->_helper_file_supports_internal_command( '',    'cmd' ), 0, '_helper_file_supports_internal_command rejects an empty path' );
is( $runner->_helper_file_supports_internal_command( File::Spec->catfile( $home, 'no-helper' ), 'cmd' ), 0, '_helper_file_supports_internal_command rejects a missing file' );
{
    my $helper = File::Spec->catfile( $home, 'helper-body' );
    open my $fh, '>', $helper or die $!;
    print {$fh} "collector-loop-foreground body\n";
    close $fh;
    is( $runner->_helper_file_supports_internal_command( $helper, undef ), 0, '_helper_file_supports_internal_command rejects an undef command' );
    is( $runner->_helper_file_supports_internal_command( $helper, '' ),    0, '_helper_file_supports_internal_command rejects an empty command' );
    is( $runner->_helper_file_supports_internal_command( $helper, 'collector-loop-foreground' ), 1, '_helper_file_supports_internal_command detects a present command token' );
  SKIP: {
        chmod 0000, $helper or skip 'chmod not honored on this filesystem', 1;
        # Was `if -r $helper`. Probe by attempting the read.
        if ( open my $probe, '<', $helper ) {
            close $probe or die "Unable to close probe on $helper: $!";
            skip 'this process can read a mode-0000 file, so the open failure cannot occur', 1;
        }
        is( $runner->_helper_file_supports_internal_command( $helper, 'collector-loop-foreground' ), 0, '_helper_file_supports_internal_command returns false when a present file cannot be opened' );
        chmod 0600, $helper;
    }
}

# _powershell_command / _powershell_single_quote on Linux.
SKIP: {
    skip '_powershell_command resolves the real PowerShell on a Windows host', 1 if $^O eq 'MSWin32';
    is( $runner->_powershell_command, '', '_powershell_command returns empty on a non-Windows host' );
}
is( Developer::Dashboard::CollectorRunner::_powershell_single_quote(undef), q{''}, '_powershell_single_quote defaults an undef value to an empty literal' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows      = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::command_in_path = sub { return undef };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::CollectorRunner::command_in_path;
    # _powershell_command is compiled in ProcessSupervision, so its
    # is_windows check must be mirrored there too (the t/07 pattern):
    # without it this block passes vacuously off Windows and never
    # exercises the SystemRoot fallback it names.
    local *Developer::Dashboard::ProcessSupervision::is_windows = sub { return 1 };
    {
        local $ENV{SystemRoot} = '/tmp/win-system-root';
        is( $runner->_powershell_command, '', '_powershell_command falls back through SystemRoot and returns empty when no binary exists' );
    }
    {
        local %ENV = %ENV;
        delete $ENV{SystemRoot};
        # With SystemRoot unset the resolver guesses the standard
        # C:\Windows root (deliberate since the original resolver in
        # a8a95985, kept by DD-753): on a Windows host that file exists
        # and is returned, off Windows the guess names nothing.
        my $default = File::Spec->catfile( 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe' );
        my $expected = -f $default ? $default : '';
        is( $runner->_powershell_command, $expected, '_powershell_command defaults SystemRoot when it is unset' );
    }
}

# _replace_path_via_powershell early return, powershell-missing guards, and the
# stderr/stdout merge on a non-zero PowerShell exit.
SKIP: {
    skip '_replace_path_via_powershell runs real PowerShell on a Windows host', 1 if $^O eq 'MSWin32';
    is_deeply( [ $runner->_replace_path_via_powershell( 'a', 'b' ) ], [ 0, '' ], '_replace_path_via_powershell no-ops on a non-Windows host' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows = sub { return 1 };
    {
        local *Developer::Dashboard::CollectorRunner::_powershell_command = sub { return '' };
        my ( $ok, $err ) = $runner->_replace_path_via_powershell( 'a', 'b' );
        is( $ok, 0, '_replace_path_via_powershell fails when PowerShell resolves to an empty string' );
        like( $err, qr/PowerShell/, '_replace_path_via_powershell explains the missing PowerShell binary' );
    }
    {
        local *Developer::Dashboard::CollectorRunner::_powershell_command = sub { return undef };
        my ( $ok ) = $runner->_replace_path_via_powershell( 'a', 'b' );
        is( $ok, 0, '_replace_path_via_powershell fails when PowerShell resolves to undef' );
    }
    {
        local *Developer::Dashboard::CollectorRunner::_powershell_command = sub { return 'pwsh' };
        local *Developer::Dashboard::CollectorRunner::capture             = sub { return ( '', '', 0 ) };
        my ( $ok ) = $runner->_replace_path_via_powershell( 'a', 'b' );
        is( $ok, 1, '_replace_path_via_powershell reports success on a zero PowerShell exit' );
    }
    {
        local *Developer::Dashboard::CollectorRunner::_powershell_command = sub { return 'pwsh' };
        local *Developer::Dashboard::CollectorRunner::capture             = sub { return ( 'out-msg', 'err-msg', 1 ) };
        my ( $ok, $err ) = $runner->_replace_path_via_powershell( 'a', 'b' );
        is( $ok, 0, '_replace_path_via_powershell fails on a non-zero PowerShell exit' );
        is( $err, 'err-msgout-msg', '_replace_path_via_powershell merges stderr and stdout on failure' );
    }
    {
        local *Developer::Dashboard::CollectorRunner::_powershell_command = sub { return 'pwsh' };
        local *Developer::Dashboard::CollectorRunner::capture             = sub { return ( '', '', 1 ) };
        my ( $ok, $err ) = $runner->_replace_path_via_powershell( 'a', 'b' );
        is( $err, '', '_replace_path_via_powershell yields an empty message when both streams are empty' );
    }
}

# _overwrite_state_file_in_place: Linux no-op and Windows failure/success paths.
if ( $^O eq 'MSWin32' ) {
    # On Windows the helper does not no-op: it takes the Windows path and
    # tries to read the source, so a missing source fails with a read
    # error instead of the (0, '') no-op (solo #410, test 137). Match
    # the stable error prefix; the trailing $! text varies by platform.
    my ( $ok, $err ) = $runner->_overwrite_state_file_in_place( 'a', 'b' );
    ok( !$ok && $err =~ /\AUnable to read a for in-place overwrite: /, '_overwrite_state_file_in_place fails to read a missing source on Windows' );
}
else {
    is_deeply( [ $runner->_overwrite_state_file_in_place( 'a', 'b' ) ], [ 0, '' ], '_overwrite_state_file_in_place no-ops on a non-Windows host' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows = sub { return 1 };
    my $src = File::Spec->catfile( $home, 'ovr-src' );
    my $tgt = File::Spec->catfile( $home, 'ovr-tgt' );

    {
        my ( $ok ) = $runner->_overwrite_state_file_in_place( File::Spec->catfile( $home, 'ovr-missing-src' ), $tgt );
        is( $ok, 0, '_overwrite_state_file_in_place fails when the source cannot be read' );
    }
    {
        open my $sfh, '>', $src or die $!;
        print {$sfh} 'payload';
        close $sfh;
        my ( $ok ) = $runner->_overwrite_state_file_in_place( $src, File::Spec->catfile( $home, 'no-such-dir', 'ovr-tgt' ) );
        is( $ok, 0, '_overwrite_state_file_in_place fails when the target cannot be opened' );
    }
    SKIP: {
        # Character device only, and absent is a named owed leg, never a
        # pass (a plain open of a missing /dev/full on a root leg would
        # recreate it as a regular file, and on Windows this cell once
        # greened vacuously on the open failure alone).
        skip '/dev/full absent or not a character device; in-place flush leg owed named, never a pass', 2
          if !-c '/dev/full';
        # Writing more than one PerlIO buffer to /dev/full makes the mid-print
        # flush fail. The implicit close of the returned-from handle then re-tries
        # the flush and emits an expected ENOSPC close warning; tolerate exactly
        # that one artifact while still turning any other warning into a failure.
        local $SIG{__WARN__} = sub {
            my ($w) = @_;
            return if defined $w && $w =~ /unable to close filehandle.*No space left on device/;
            die $w;
        };
        open my $sfh, '>', $src or die $!;
        print {$sfh} ( 'payload' x 5000 );    # larger than the PerlIO buffer so the write flushes mid-print
        close $sfh;
        # Issue 617: the failure road once unlinked a target it had read
        # no prior bytes from, and on a root leg this very cell DELETED
        # /dev/full itself. _unlink_path is recorded and performs nothing
        # here, so the cell keeps biting on that call without ever
        # endangering the device, fixed code or not.
        my @unlinks;
        local *Developer::Dashboard::CollectorRunner::_unlink_path = sub {
            push @unlinks, $_[1];
            return 1;
        };
        my ( $ok ) = $runner->_overwrite_state_file_in_place( $src, '/dev/full' );
        is( $ok, 0, '_overwrite_state_file_in_place fails when the target write cannot be flushed' );
        ok( !grep( { $_ eq '/dev/full' } @unlinks ) && -c '/dev/full',
            '_overwrite_state_file_in_place never unlinks a pre-existing device target on failure' )
          or diag "unlinks=@unlinks";
    }
    {
        open my $sfh, '>', $src or die $!;
        print {$sfh} 'payload';
        close $sfh;
        my ( $ok ) = $runner->_overwrite_state_file_in_place( $src, $tgt );
        is( $ok, 1, '_overwrite_state_file_in_place overwrites the target and removes the source' );
        ok( !-e $src, '_overwrite_state_file_in_place unlinks the source after a successful overwrite' );
    }
    {
        open my $sfh, '>', $src or die $!;
        print {$sfh} 'payload';
        close $sfh;
        local *Developer::Dashboard::CollectorRunner::_unlink_path = sub { return 0 };
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        my ( $ok, $err ) = $runner->_overwrite_state_file_in_place( $src, $tgt );
        is( $ok, 1, '_overwrite_state_file_in_place reports committed success when source cleanup fails' );
        like( $err, qr/Unable to remove replaced state source/, 'the source cleanup failure is explicit' );
        like( join( '', @warnings ), qr/Unable to remove replaced state source/,
            'the source cleanup failure is visible as a warning' );
        ok( -e $src, 'the pending source remains visible after the simulated unlink failure' );
        open my $tfh, '<', $tgt or die $!;
        local $/;
        is( <$tfh>, 'payload', 'the committed target contains the replacement after source cleanup fails' );
        close $tfh;
        unlink $src;
    }
}

# _spawn_windows_background_command: native spawn failure and PID validation.
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::GoRoutine::spawn = sub { die "native spawn failed\n" };
    like( ( eval { $runner->_spawn_windows_background_command( 'perl', 'x' ); 1 } ? '' : $@ ), qr/native spawn failed/, '_spawn_windows_background_command exposes native spawn errors' );
}
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::GoRoutine::spawn = sub { return undef };
    like( ( eval { $runner->_spawn_windows_background_command( 'perl', 'x' ); 1 } ? '' : $@ ), qr/Unable to launch detached collector process/, '_spawn_windows_background_command rejects a missing process id' );
}
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::GoRoutine::spawn = sub { return 4242 };
    is( $runner->_spawn_windows_background_command( 'perl', 'x' ), 4242, '_spawn_windows_background_command returns the native process id' );
}

# ===========================================================================
# _replace_state_file: Linux non-Windows failure, and the Windows retry loop.
# ===========================================================================
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_rename_path = sub { return 0 };
    like( ( eval { $runner->_replace_state_file( File::Spec->catfile( $home, 'no-src' ), File::Spec->catfile( $home, 'no-tgt' ) ); 1 } ? '' : $@ ), qr/Unable to rename/, '_replace_state_file dies when a non-Windows rename fails and the source is gone' );

    my $existing_src = File::Spec->catfile( $home, 'rs-src' );
    open my $sfh, '>', $existing_src or die $!;
    close $sfh;
    my $rs_tgt = File::Spec->catfile( $home, 'no-tgt2' );
    if ( $^O eq 'MSWin32' ) {
        # On Windows the rename failure is rescued by the retry path:
        # the PowerShell fallback runs first, and the in-place overwrite
        # rescues it even when PowerShell fails, so the call succeeds and
        # the file is moved instead of dying (solo #411, test 148).
        ok( $runner->_replace_state_file( $existing_src, $rs_tgt ) && !-e $existing_src && -e $rs_tgt, '_replace_state_file succeeds on Windows by moving the file when the rename fails' );
    }
    else {
        like( ( eval { $runner->_replace_state_file( $existing_src, $rs_tgt ); 1 } ? '' : $@ ), qr/Unable to rename/, '_replace_state_file keeps an existing source available after a non-Windows rename failure' );
        ok( -e $existing_src, '_replace_state_file leaves the pending source available for retry after rename failure' );
        unlink $existing_src;
    }
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows   = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::sleep        = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_unlink_path = sub { $! = 13; return 0 };
    local *Developer::Dashboard::CollectorRunner::_replace_path_via_powershell = sub { return ( 0, 'ps denied' ) };

    my $src = File::Spec->catfile( $home, 'rsw-existing-src' );
    my $tgt = File::Spec->catfile( $home, 'rsw-existing-tgt' );
    open my $sfh, '>', $src or die $!;
    print {$sfh} 'new';
    close $sfh;
    open my $tfh, '>', $tgt or die $!;
    print {$tfh} 'prior';
    close $tfh;
    local *Developer::Dashboard::CollectorRunner::_rename_path = sub { return 0 };
    my @warnings;
    my $published;
    { local $SIG{__WARN__} = sub { push @warnings, @_ };
      $published = eval { $runner->_replace_state_file( $src, $tgt ) }; }
    ok( $published,
        '_replace_state_file reports committed publication when Windows source cleanup fails' );
    like( join( '', @warnings ), qr/Unable to remove replaced state source.*rsw-existing-src/s,
        'the source cleanup warning remains explicit after publication commits' );
    open my $check_fh, '<', $tgt or die $!;
    is( do { local $/; <$check_fh> }, 'new', 'the Windows target contains the complete new state when source cleanup fails' );
    close $check_fh or die $!;
    unlink $src;
    unlink $tgt;
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows                  = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::sleep                       = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_replace_path_via_powershell = sub { return ( 0, undef ) };
    local *Developer::Dashboard::CollectorRunner::_overwrite_state_file_in_place = sub { return ( 0, undef ) };
    my $rename_calls = 0;
    local *Developer::Dashboard::CollectorRunner::_rename_path = sub { $rename_calls++; return $rename_calls >= 2 ? 1 : 0 };
    ok( $runner->_replace_state_file( File::Spec->catfile( $home, 'rsw2-src' ), File::Spec->catfile( $home, 'rsw2-tgt' ) ), '_replace_state_file recovers when a later Windows rename retry succeeds (undef fallback messages)' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows                  = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::sleep                       = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_rename_path                = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_replace_path_via_powershell = sub { return ( 0, '' ) };
    local *Developer::Dashboard::CollectorRunner::_overwrite_state_file_in_place = sub { return ( 0, '' ) };
    local *Developer::Dashboard::CollectorRunner::_unlink_path                = sub { return 1 };
    like(
        ( eval { $runner->_replace_state_file( File::Spec->catfile( $home, 'rsw3-src' ), File::Spec->catfile( $home, 'rsw3-tgt' ) ); 1 } ? '' : $@ ),
        qr/Unable to rename/,
        '_replace_state_file exhausts the Windows retry loop with empty fallback messages and dies',
    );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows                  = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::sleep                       = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_rename_path                = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_replace_path_via_powershell = sub { return ( 0, "psh error\n" ) };
    local *Developer::Dashboard::CollectorRunner::_overwrite_state_file_in_place = sub { return ( 0, "overwrite error\n" ) };
    local *Developer::Dashboard::CollectorRunner::_unlink_path                = sub { return 1 };
    like(
        ( eval { $runner->_replace_state_file( File::Spec->catfile( $home, 'rsw4-src' ), File::Spec->catfile( $home, 'rsw4-tgt' ) ); 1 } ? '' : $@ ),
        qr/PowerShell Move-Item fallback failed.*in-place overwrite fallback failed/s,
        '_replace_state_file accumulates non-empty fallback error messages before dying',
    );
}

# ===========================================================================
# cron scheduling: _job_is_due, _cron_due, _cron_match.
# ===========================================================================
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::loop_state = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_write_loop_state = sub { return {} };
    ok( $runner->_cron_due( '* * * * *', 'cron.undefined-state' ),
        '_cron_due handles absent prior state before recording the current slot' );
}
ok( !$runner->_job_is_due( { schedule => 'manual' }, 'cron.c' ), '_job_is_due rejects a manual collector' );
ok( $runner->_job_is_due( { interval => 10 }, 'cron.c' ),       '_job_is_due accepts an interval collector' );
ok( $runner->_job_is_due( { schedule => 'interval' }, 'cron.c' ), '_job_is_due accepts an explicit interval schedule' );
ok( !$runner->_cron_due( undef, 'cron.undef' ), '_cron_due rejects a missing expression instead of running every tick' );
ok( !$runner->_cron_due( '',    'cron.empty' ), '_cron_due rejects an empty expression instead of running every tick' );
ok( !$runner->_cron_due( '60 * * * *', 'cron.min' ),  '_cron_due rejects an unmatchable minute field' );
ok( !$runner->_cron_due( '* 25 * * *', 'cron.hour' ), '_cron_due rejects an unmatchable hour field' );
ok( !$runner->_cron_due( '* * 32 * *', 'cron.mday' ), '_cron_due rejects an unmatchable day-of-month field' );
ok( !$runner->_cron_due( '* * * 13 *', 'cron.mon' ),  '_cron_due rejects an unmatchable month field' );
ok( !$runner->_cron_due( '* * * * 8', 'cron.wday' ),  '_cron_due rejects an unmatchable weekday field' );

# Problem 30: the five-field config.json cron contract follows crontab field
# names, steps and the day-of-month/day-of-week OR rule. Pick the current
# weekday and a different valid day-of-month so this is stable on every date.
my @cron_now = localtime();
my $other_month_day = $cron_now[3] == 1 ? 2 : 1;
ok( $runner->_cron_due( "* * $other_month_day * $cron_now[6]", 'problem30.day-or' ),
    'Problem 30: cron fires when either day-of-month or day-of-week matches' );
my $other_weekday = ( $cron_now[6] + 1 ) % 7;
ok( !$runner->_cron_due( '* * * * ' . $other_weekday, 'problem30.day-no-match' ),
    'Problem 30: cron does not fire when a restricted weekday does not match' );
ok( !$runner->_cron_due( "* * $other_month_day * $other_weekday", 'problem30.day-neither-match' ),
    'Problem 30: when both day fields are restricted, neither match means the cron job is not due' );
ok( $runner->_cron_due( "* * $cron_now[3] * *", 'problem30.dom-wild-dow' ),
    'Problem 30: a matching day-of-month applies when day-of-week is a wildcard' );
# The non-matching fields below are picked far from now on purpose, not one
# step away: @cron_now was captured at the top of this block and the four
# _cron_due calls above it take about 0.9s on Windows (real state file reads
# and writes), so a minute one step ahead can tick into "now" before the
# assertion below evaluates it and the cron then fires - that is what flaked
# test 168 in round 70. A minute 30 minutes ahead, an hour 12 hours ahead
# and a month 6 months ahead cannot become current during this test, so the
# "rejects" assertions below are stable. Proved by probe-t103-cron-boundary
# on win-ts: the +1 minute expression flipped from not-due to due across a
# real minute boundary while the +30 expression stayed not-due.
my $other_minute = ( $cron_now[1] + 30 ) % 60;
my $other_hour   = ( $cron_now[2] + 12 ) % 24;
my $other_month  = ( $cron_now[4] + 6 ) % 12 + 1;
ok( !$runner->_cron_due( "$other_minute * * * *", 'problem30.minute-no-match' ),
    'Problem 30: cron rejects a non-matching minute' );
ok( !$runner->_cron_due( "* $other_hour * * *", 'problem30.hour-no-match' ),
    'Problem 30: cron rejects a non-matching hour' );
ok( !$runner->_cron_due( "* * * $other_month *", 'problem30.month-no-match' ),
    'Problem 30: cron rejects a non-matching month' );
ok( Developer::Dashboard::CollectorRunner::_cron_match( 'jan', 1, 1, 12,
        { JAN => 1, FEB => 2, MAR => 3, APR => 4, MAY => 5, JUN => 6, JUL => 7, AUG => 8, SEP => 9, OCT => 10, NOV => 11, DEC => 12 } ),
    'Problem 30: cron month names are case-insensitive' );
ok( Developer::Dashboard::CollectorRunner::_cron_match( 'MON-FRI', 3, 0, 7,
        { SUN => 0, MON => 1, TUE => 2, WED => 3, THU => 4, FRI => 5, SAT => 6 } ),
    'Problem 30: cron weekday name ranges match their numeric day values' );
ok( Developer::Dashboard::CollectorRunner::_cron_match( '1-15/2', 3 ),
    'Problem 30: cron range steps match values within the range' );
ok( ! $runner->_job_is_due( { schedule => 'cron' }, 'problem30.missing-expression' ),
    'Problem 30: a cron schedule without its expression is not due on every one-second poll' );

my ( $parsed_cron, $parsed_cron_error ) = Developer::Dashboard::CollectorRunner::_parse_cron_expression('*/5 9-17/2 1,15 JAN,MAR MON-FRI');
ok( $parsed_cron && !$parsed_cron_error, 'Problem 30: config-style five-field expressions parse into field sets' );
ok( $parsed_cron->[4]{1} && $parsed_cron->[4]{5}, 'Problem 30: named weekday range expands to its numeric values' );
ok( !$parsed_cron->[4]{0} && !$parsed_cron->[4]{6}, 'Problem 30: named weekday range excludes values outside the range' );
for my $bad_cron (
    [ undef, 'missing expression' ],
    [ '   ', 'blank expression' ],
    [ ('* ' x 129) . '*', 'expression length limit' ],
    [ '* * * *', 'too few fields' ],
    [ '* * * * * extra', 'too many fields' ],
    [ '1,,2 * * * *', 'empty comma-list item' ],
    [ '*/0 * * * *', 'zero step' ],
    [ '*/x * * * *', 'non-numeric step' ],
    [ '*/99999 * * * *', 'oversized step' ],
    [ '1/2 * * * *', 'step attached to a scalar' ],
    [ '9-1 * * * *', 'descending range' ],
    [ 'JAN-MON * * * *', 'invalid range endpoint name' ],
    [ '1-BOGUS * * * *', 'one invalid range endpoint' ],
    [ '60 * * * *', 'field value outside limits' ],
    [ '* * 0 * *', 'day-of-month below its field minimum' ],
    [ '999999 * * * *', 'oversized numeric field' ],
    [ '1/2/3 * * * *', 'multiple step separators' ],
) {
    my ( $expression, $label ) = @{$bad_cron};
    my ( $fields, $error ) = Developer::Dashboard::CollectorRunner::_parse_cron_expression($expression);
    ok( !$fields && $error ne '', "Problem 30: rejects $label" );
}
ok( ! $runner->_cron_due( 'not a cron expression', 'problem30.invalid-expression' ),
    'Problem 30: an invalid expression is never due' );
like(
    eval { $runner->start_loop( { name => 'problem30.invalid-start', command => 'true', schedule => 'cron', cron => 'bad' } ); 1 } ? '' : $@,
    qr/invalid cron expression: expected exactly five fields/,
    'Problem 30: starting a collector with malformed cron fails before spawning a loop',
);
my $cron_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
$cron_config->save_global(
    {
        collectors => [
            { name => 'problem30.config-json', command => 'true', cwd => $home, cron => '* * * * *' },
        ],
    }
);
my ($cron_job) = grep { ( $_->{name} || '' ) eq 'problem30.config-json' } @{ $cron_config->collectors };
ok( $cron_job && $cron_job->{cron} eq '* * * * *', 'Problem 30: config.json collector cron expression survives configuration loading' );
# The two _job_is_due calls below must land in the same minute: the
# de-duplication stamp is minute-granular, so if the clock ticks into a new
# minute between them the second call is legitimately due again and the
# "runs only once" assertion fails - that is what flaked test 199 in solo
# #467. A _job_is_due call takes up to about 1s on Windows (real state file
# reads and writes), so wait until at least 5 seconds of the current minute
# remain before starting. The fully qualified Time::HiRes::sleep is
# deliberate: this file imports only Time::HiRes::time, so a bare sleep would
# compile to CORE::sleep and truncate the fraction to 0. Proved by micro
# t/997 on win-ts: due then not-due inside one minute, due then due again
# across a boundary 2 seconds apart.
my $waited_for_minute = 0;
while ( ( localtime() )[0] > 55 && $waited_for_minute < 10 ) {
    Time::HiRes::sleep(0.5);
    $waited_for_minute += 0.5;
}
ok( $runner->_job_is_due( $cron_job, 'problem30.config-json' ), 'Problem 30: a loaded config.json cron collector is due in its matching minute' );
ok( !$runner->_job_is_due( $cron_job, 'problem30.config-json' ), 'Problem 30: a config.json cron collector runs only once in the matching minute' );

is( Developer::Dashboard::CollectorRunner::_cron_match( undef, 5 ), 1, '_cron_match treats an undef spec as a wildcard' );
is( Developer::Dashboard::CollectorRunner::_cron_match( '',    5 ), 1, '_cron_match treats an empty spec as a wildcard' );
is( Developer::Dashboard::CollectorRunner::_cron_match( '*',   5 ), 1, '_cron_match treats a star spec as a wildcard' );
is( Developer::Dashboard::CollectorRunner::_cron_match( '*/0', 5 ), 0, '_cron_match rejects a zero step divisor' );
is( Developer::Dashboard::CollectorRunner::_cron_match( '1', '999999' ), 0, '_cron_match rejects oversized numeric values without numeric warnings' );
is( Developer::Dashboard::CollectorRunner::_cron_match( '1', undef ), 0, '_cron_match rejects an undefined current value' );
is( Developer::Dashboard::CollectorRunner::_cron_match( '1', 'not-a-number' ), 0, '_cron_match rejects a non-numeric current value' );
is( Developer::Dashboard::CollectorRunner::_cron_match( '1', -1 ), 0, '_cron_match rejects a current value below its field minimum' );
is( Developer::Dashboard::CollectorRunner::_cron_match( '1', 0, 1, 31 ), 0, '_cron_match rejects a numeric value below a nonzero field minimum' );
is( Developer::Dashboard::CollectorRunner::_cron_match( '1', 61 ), 0, '_cron_match rejects a current value above its field maximum' );
is( Developer::Dashboard::CollectorRunner::_cron_match( '*/2', 4 ), 1, '_cron_match matches a step divisor' );
is( Developer::Dashboard::CollectorRunner::_cron_match( '10-20', 5 ),  0, '_cron_match rejects a value below a range' );
is( Developer::Dashboard::CollectorRunner::_cron_match( '10-20', 25 ), 0, '_cron_match rejects a value above a range' );
is( Developer::Dashboard::CollectorRunner::_cron_value('JAN'), undef, '_cron_value rejects a name when no name map is supplied' );
is( Developer::Dashboard::CollectorRunner::_cron_value( undef, {} ), undef, '_cron_value accepts an undefined token without warnings' );
is( Developer::Dashboard::CollectorRunner::_cron_value( '9999', {} ), undef, '_cron_value rejects an overlong numeric token' );
for my $empty_field ( undef, '' ) {
    my ( $empty_set, $empty_error ) = Developer::Dashboard::CollectorRunner::_parse_cron_field( $empty_field, 0, 59, {} );
    ok( !$empty_set && $empty_error eq 'field is empty', '_parse_cron_field rejects an absent or empty field' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_adopt_existing_loop_if_running = sub { return 303030 };
    is(
        $runner->start_loop( { name => 'problem30.valid-start', command => 'true', cwd => $home, schedule => 'cron', cron => '* * * * *' } ),
        303030,
        'Problem 30: valid cron expressions reach existing-loop adoption without forking',
    );
}
is( Developer::Dashboard::CollectorRunner::_cron_match( '10-20', 15 ), 1, '_cron_match accepts a value inside a range' );

# DD-631: crontab(5) allows weekday 0-7 where BOTH 0 and 7 mean Sunday, but
# localtime's wday is always 0..6 - a literal '7' token must alias to Sunday(0)
# before the field reaches the generic _cron_match (which must NOT treat 7 as
# an alias for other fields - hour/mday/mon have no such convention).
is( Developer::Dashboard::CollectorRunner::_cron_wday_normalize( '7' ),     '0',   '_cron_wday_normalize aliases a bare weekday 7 to Sunday(0)' );
is( Developer::Dashboard::CollectorRunner::_cron_wday_normalize( '1,7' ),   '1,0', '_cron_wday_normalize aliases weekday 7 inside a comma list' );
is( Developer::Dashboard::CollectorRunner::_cron_wday_normalize( '8' ),     '8',   '_cron_wday_normalize leaves an already-invalid weekday untouched' );
is( Developer::Dashboard::CollectorRunner::_cron_wday_normalize( '*' ),     '*',   '_cron_wday_normalize leaves a wildcard weekday untouched' );
is( Developer::Dashboard::CollectorRunner::_cron_wday_normalize( '*/7' ),   '*/7', '_cron_wday_normalize leaves a step weekday spec untouched' );
is( Developer::Dashboard::CollectorRunner::_cron_wday_normalize( undef ), undef,   '_cron_wday_normalize passes an undef spec through unchanged' );
is( $runner->_cron_due( '* * * * 7', 'cron.wday7' ), $runner->_cron_due( '* * * * 0', 'cron.wday0' ),
    '_cron_due treats weekday 7 identically to weekday 0 for the current day' );

# ===========================================================================
# _run_command / _run_code: chdir failures, timeout, error propagation, env.
# ===========================================================================
like( ( eval { $runner->_run_command( source => 'true', cwd => File::Spec->catdir( $home, 'no-such-cwd' ), timeout_ms => 1000 ); 1 } ? '' : $@ ), qr/Unable to chdir/, '_run_command dies when it cannot chdir into the collector cwd' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::CommandRunner::shell_command_argv = sub { die "argv boom\n" };
    # On Windows the command goes through _windows_powershell_argv, not
    # shell_command_argv, so only mocking the latter leaves the die
    # unfired there (solo #412, test 228). Mock both builders; each
    # platform calls exactly one of them.
    local *Developer::Dashboard::CommandRunner::_windows_powershell_argv = sub { die "argv boom\n" };
    # Issue 494 (proof 1216): a Windows box with a POSIX shell
    # takes that route and calls neither builder, so pin the
    # resolution absent and the PowerShell builder is the one
    # judged there.
    local *Developer::Dashboard::CommandRunner::_windows_posix_shell = sub { return undef };
    like( ( eval { $runner->_run_command( source => 'true', cwd => $home, timeout_ms => 1000 ); 1 } ? '' : $@ ), qr/argv boom/, '_run_command re-throws a non-timeout error from the command build' );
}
{
    # Proof 1216: $^X unquoted is a backslash path under the
    # 494 POSIX shell on Windows, exit 127 before any timeout.
    # perl on PATH runs on every route.
    my ( $stdout, $stderr, $exit_code, $timed_out ) = $runner->_run_command( source => q{perl -e "sleep 5"}, cwd => $home, timeout_ms => 100 );
    is( $exit_code, 124, '_run_command reports a timeout exit code' );
    ok( $timed_out, '_run_command flags a timed-out command' );
}

# Command-launcher pid tracking and platform-specific subtree cleanup branches.
{
    my $pidfile = File::Spec->catfile( $home, 'command.pid' );
    ok( !defined $runner->_command_pid_from_file(undef), '_command_pid_from_file rejects an undef path' );
    ok( !defined $runner->_command_pid_from_file(''), '_command_pid_from_file rejects an empty path' );
    ok( !defined $runner->_command_pid_from_file($pidfile), '_command_pid_from_file rejects a missing file' );

    open my $fh, '>', $pidfile or die $!;
    print {$fh} "not-a-pid\n";
    close $fh;
    ok( !defined $runner->_command_pid_from_file($pidfile), '_command_pid_from_file rejects non-numeric content' );

    open $fh, '>', $pidfile or die $!;
    print {$fh} "0\n";
    close $fh;
    ok( !defined $runner->_command_pid_from_file($pidfile), '_command_pid_from_file rejects pid zero' );

    open $fh, '>', $pidfile or die $!;
    print {$fh} "4242\n";
    close $fh;
    is( $runner->_command_pid_from_file($pidfile), 4242, '_command_pid_from_file returns a positive pid' );

    is( $runner->_await_command_pid($pidfile), 4242,
        '_await_command_pid returns a pid as soon as the launcher records it' );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CommandRunner::command_pid_from_file = sub { return undef };
        local *Developer::Dashboard::CommandRunner::sleep = sub { return 0 };
        ok( !defined $runner->_await_command_pid($pidfile),
            '_await_command_pid stops after its bounded startup wait' );
    }

    my @launcher = $runner->_command_launcher_argv( $pidfile, 'command', 'arg' );
    is( $launcher[0], $^X, '_command_launcher_argv uses the current Perl interpreter' );
    is_deeply( [ @launcher[ -3 .. -1 ] ], [ $pidfile, 'command', 'arg' ],
        '_command_launcher_argv preserves the pid file and command argv' );
}

ok( $runner->_terminate_command_process(undef), '_terminate_command_process tolerates an undef pid' );
ok( $runner->_terminate_command_process('bad'), '_terminate_command_process tolerates a non-numeric pid' );
ok( $runner->_terminate_command_process(0), '_terminate_command_process tolerates pid zero' );
{
    my $fake_bin = File::Spec->catdir( $home, 'fake-taskkill-bin' );
    make_path($fake_bin);
    my $taskkill = File::Spec->catfile( $fake_bin, 'taskkill' );
    open my $fh, '>', $taskkill or die $!;
    print {$fh} "#!/bin/sh\nexit 0\n";
    close $fh;
    chmod 0755, $taskkill or die $!;
    local $ENV{PATH} = "$fake_bin:$ENV{PATH}";
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows = sub { return 1 };
    ok( $runner->_terminate_command_process(999999999),
        '_terminate_command_process invokes the Windows taskkill tree path' );
}
SKIP: {
    skip 'stubborn command cleanup needs POSIX process groups', 1
      if Developer::Dashboard::Platform::is_windows();
    my $child = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', q{$SIG{TERM} = 'IGNORE'; select undef, undef, undef, 30;} ],
        { process_group => 1 },
    );
    die "GoRoutine spawn failed: $!" if !defined $child;
    ok( $runner->_terminate_command_process($child),
        '_terminate_command_process escalates a stubborn POSIX group to KILL' );
}
{
    my $pidfile = File::Spec->catfile( $home, 'forwarded-command.pid' );
    open my $fh, '>', $pidfile or die $!;
    print {$fh} "4242\n";
    close $fh;
    my $source = q{
        use Developer::Dashboard::CommandRunner;
        no warnings 'redefine';
        local *Developer::Dashboard::CommandRunner::is_windows = sub { return 1 };
        local *Developer::Dashboard::CommandRunner::await_command_pid = sub { return 4242 };
        local *Developer::Dashboard::CommandRunner::terminate_command_process = sub { return 1 };
        Developer::Dashboard::CommandRunner::forward_command_signal( $ARGV[0], 'TERM', 15 );
    };
    is( _run_perl_child( $source, $pidfile ), 143,
        '_forward_command_signal preserves the numeric signal exit on Windows' );
    ok( !-e $pidfile, '_forward_command_signal removes the command pid file' );
}

like( ( eval { $runner->_run_code( source => '1', cwd => File::Spec->catdir( $home, 'no-such-cwd' ), timeout_ms => 1000 ); 1 } ? '' : $@ ), qr/Unable to chdir/, '_run_code dies when it cannot chdir into the collector cwd' );
{
    my ( undef, undef, $exit_code ) = $runner->_run_code( source => 'undef', cwd => $home );
    is( $exit_code, 0, '_run_code maps an undef result to exit 0' );
}
{
    my ( undef, undef, $exit_code ) = $runner->_run_code( source => '"not-a-number"', cwd => $home );
    is( $exit_code, 0, '_run_code maps a non-numeric result to exit 0' );
}
{
    my ( undef, undef, $exit_code ) = $runner->_run_code( source => '42', cwd => $home, env => { CODE_ENV => 'v' } );
    is( $exit_code, 42, '_run_code passes through a numeric result as the exit code' );
}
{
    my ( undef, undef, $exit_code ) = $runner->_run_code( source => '7', cwd => $home, env => {} );
    is( $exit_code, 7, '_run_code tolerates an empty env hash' );
}

# _run_command / _run_code cwd-restore failure: the command removes the
# original cwd so the chdir back fails.
{
    my $old_cwd = File::Spec->catdir( $home, 'restore-old-cmd' );
    my $run_cwd = File::Spec->catdir( $home, 'restore-run-cmd' );
    make_path( $old_cwd, $run_cwd );
    chdir $old_cwd or die $!;
    # A cold powershell.exe spawn on Windows takes about 2.2s (first-use
    # module preparation), longer than the 2000ms this fixture used to
    # allow, so the command was killed before rmdir ran, the directory
    # survived, and the chdir back succeeded instead of dying (solo
    # #413, test 253). Give it the product's own 30s default budget;
    # the point of the test is the restore failure, not the timeout.
    #
    # The remover is perl, not a bare rmdir. rmdir is no shell builtin:
    # on POSIX it is /bin/rmdir, in PowerShell an alias, but on the
    # issue 494 route it is a coreutils binary in Git's usr/bin - and
    # that route spawns the shell by absolute path, non-login, from
    # the well-known locations precisely when the Windows PATH may
    # not carry usr/bin at all. A non-login sh never sources
    # /etc/profile, and the child PATH dashboard_child_env builds is
    # the inherited Windows PATH plus the current perl, so nothing
    # puts usr/bin on it: bare rmdir can exit 127, command not found,
    # while the neighbouring cells pass because true and printf are
    # builtins and perl is PATH-repaired. That fits the shape seen on
    # Windows at 79ef3224e (test 256, err empty, the _run_code twin
    # below passing in-process), and the old fixture discarded the
    # run's return value, so the shell's stderr and exit code that
    # would have named it were thrown away. perl on PATH runs on
    # every route (see the timeout cell above), and the
    # double-quoted -e form is the one the PowerShell route
    # rewrites to a temp file.
    #
    # The target path stands nowhere in the command string
    # (issue 479 review, item 49). It used to be embedded in
    # that double-quoted -e code, so a $ or backtick in the
    # home or temp path was expanded by sh, bash or zsh on
    # POSIX and by Git's sh reading its script file on
    # Windows, an unbalanced } ended the q{} early, and
    # the forward-slash rewrite corrupted a POSIX name
    # carrying a backslash;
    # the remover then aimed at some other spelling and this
    # cell judged the fixture, not the restore. Quoting the
    # path harder cannot fix one string read by three routes,
    # so the path crosses out of band instead: the env
    # argument, which run_command locals into %ENV before the
    # spawn and dashboard_child_env does not touch (it
    # overlays PATH and PERL5LIB only). No shell ever parses
    # the value, no Win32 command line carries it, and it
    # keeps its native absolute spelling, so the removal owes
    # nothing to the shell's own cwd or to a relative spelling
    # either - this cell judges the restore failure, not cwd
    # delivery.
    #
    # That is also why the code reads the variable as a hash
    # slice, (@ENV{q{...}})[0], and never as $ENV{...}: a
    # bare $ inside the double quotes is expanded by the
    # POSIX and Git shells before perl sees it, while an
    # escaped \$ would reach perl verbatim on the PowerShell
    # route, whose rewrite lifts the code out of the quotes
    # into a temp .pl file untouched - and there it is a
    # scalar reference, not the path. The slice spelling
    # carries no $, backtick, backslash or inner quote at
    # all, so the identical bytes are the program after
    # double-quote processing on one route and verbatim in
    # the temp file on the other. The bounded retry covers a
    # transient Windows handle on the directory (indexer,
    # antivirus); it cannot paper over a locked or non-empty
    # one, which still stands after it and is named by the
    # diag below.
    my $source = q{perl -e "for (1..50) { last if rmdir((@ENV{q{DD_T103_RESTORE_TARGET}})[0]); select undef, undef, undef, 0.1 } print -d((@ENV{q{DD_T103_RESTORE_TARGET}})[0]) ? q{still-present} : q{removed}; exit(-d((@ENV{q{DD_T103_RESTORE_TARGET}})[0]) ? 3 : 0)"};
    my @result;
    my $err = eval { @result = $runner->_run_command( source => $source, cwd => $run_cwd, timeout_ms => 30000, env => { DD_T103_RESTORE_TARGET => $old_cwd } ); 1 } ? '' : $@;
    chdir $home or die $!;
    if ( -d $old_cwd ) {

        # The run only returns at all when the restore succeeded, so
        # its stdout, stderr, exit code and timed-out flag stand here
        # exactly when they are needed: 127 with a shell error is a
        # missing remover, exit 3 with an empty listing a held
        # directory, a listing with names a directory that was never
        # empty. Never discard them again.
        my @names;
        if ( opendir my $dh, $old_cwd ) {
            @names = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
            closedir $dh;
        }
        diag(   'restore-old-cmd survived the command: err=['
              . $err
              . '] stdout=['
              . ( $result[0] // '' )
              . '] stderr=['
              . ( $result[1] // '' )
              . '] exit=['
              . ( $result[2] // '' )
              . '] timed_out=['
              . ( $result[3] // '' )
              . '] contents=['
              . join( ',', @names )
              . ']' );
    }
    ok( !-d $old_cwd, 'premise: the command really removed the original cwd' );
    like( $err, qr/Unable to restore cwd/, '_run_command dies when it cannot chdir back to the original cwd' );
}
{
    my $old_cwd = File::Spec->catdir( $home, 'restore-old-code' );
    my $run_cwd = File::Spec->catdir( $home, 'restore-run-code' );
    make_path( $old_cwd, $run_cwd );
    chdir $old_cwd or die $!;

    # Same out-of-band crossing as the command twin above, for
    # the same reason in its in-process form: no shell reads
    # this code, but a path embedded in a single-quoted Perl
    # literal is still broken by an apostrophe in the home
    # path, and a backslash pair in it collapses to one.
    # _run_code locals the env argument into %ENV around
    # the eval, and with no shell
    # in between the plain $ENV{...} spelling is honest here.
    my $err = eval { $runner->_run_code( source => q{rmdir $ENV{DD_T103_RESTORE_TARGET}; 0}, cwd => $run_cwd, timeout_ms => 2000, env => { DD_T103_RESTORE_TARGET => $old_cwd } ); 1 } ? '' : $@;
    chdir $home or die $!;
    like( $err, qr/Unable to restore cwd/, '_run_code dies when it cannot chdir back to the original cwd' );
}

# ===========================================================================
# start_loop: name guard, GoRoutine process-launch failure, pidfile-open failure,
# and returned process identifiers with matching and differing intervals.
# ===========================================================================
like( ( eval { $runner->start_loop( {} ); 1 } ? '' : $@ ), qr/missing name/, 'start_loop requires a collector name' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_find_running_loop = sub { return undef };
    local *Developer::Dashboard::GoRoutine::spawn = sub { return undef };
    like( ( eval { $runner->start_loop( { name => 'forkfail.loop', command => 'sleep 1', cwd => $home, interval => 5 } ); 1 } ? '' : $@ ), qr/Unable to launch detached collector process/, 'start_loop dies when GoRoutine cannot launch the collector process' );
}
{
    my $dir_pidfile = $runner->_pidfile('pidfiledir.loop');
    make_path($dir_pidfile);
    my ( undef, $pidfile_parent ) = File::Spec->splitpath($dir_pidfile);
    my @staging_before = sort glob File::Spec->catfile( $pidfile_parent, '.dashboard-write-*' );
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_find_running_loop = sub { return undef };
    my $child;
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $child = _i617_sleeper() };
    # Issue 617: the spawn is a real tokened child, so the
    # failure judged is the atomic pidfile publish onto a
    # directory, never the tokenless refusal ahead of it.
    # Loud death, no pid returned as success, no pending
    # litter beside the blocked pidfile.
    my $returned;
    my $err = eval { $returned = $runner->start_loop( { name => 'pidfiledir.loop', command => 'sleep 1', cwd => $home, interval => 5 } ); 1 } ? '' : $@;
    like( $err, qr/Unable to rename .* to \Q$dir_pidfile\E/, 'start_loop dies when the pidfile cannot be atomically published onto a directory' );
    is( $returned, undef, 'issue 617: a failed pidfile publish returns no pid as success' );
    is_deeply( [ sort glob File::Spec->catfile( $pidfile_parent, '.dashboard-write-*' ) ], \@staging_before,
        'issue 617: the failed publish leaves no new staging files beside the pidfile' );
    _i617_end_child($child);
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_find_running_loop = sub { return undef };
    my $child;
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $child = _i617_sleeper() };
    is( $runner->start_loop( { name => 'parent.matching.loop', command => 'sleep 1', cwd => $home, interval => 5 } ), $child, 'start_loop returns the GoRoutine process identifier' );
    my $state = $runner->loop_state('parent.matching.loop');
    ok( !exists $state->{configured_interval}, 'start_loop omits configured_interval when the effective interval matches' );
    ok( _i617_loop_record_exact( $runner, 'parent.matching.loop', $child ),
        'issue 617: start_loop records the live child start token exact, never a bare pid' );
    $runner->_cleanup_loop_files('parent.matching.loop');
    _i617_end_child($child);
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_find_running_loop = sub { return undef };
    my $child;
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $child = _i617_sleeper() };
    is( $runner->start_loop( { name => 'parent.floored.loop', command => 'dashboard status', cwd => $home, interval => 1 } ), $child, 'start_loop returns the GoRoutine process identifier for a floored d2 collector' );
    is( $runner->loop_state('parent.floored.loop')->{configured_interval}, 1, 'start_loop records configured_interval when the effective interval is floored' );
    ok( _i617_loop_record_exact( $runner, 'parent.floored.loop', $child ),
        'issue 617: the floored loop record carries the live child start token exact' );
    $runner->_cleanup_loop_files('parent.floored.loop');
    _i617_end_child($child);
}

# start_loop existing-pidfile branch: an already-running loop recognized by
# process identity, by recorded state, a stale pidfile, and a falsy recorded pid.
# Issue 479: the gate is never stubbed - scoped environ evidence proves
# the first, the spawner's token record the second (a foreign namespace
# makes process identity answer no, so the record alone must carry it),
# and a holder with neither is replaced.
{
    my $name = 'existing.managed.loop';
    open my $fh, '>', $runner->_pidfile($name) or die $!;
    print {$fh} "$$\n";
    close $fh;
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = sub {
        my ( undef, undef, $key ) = @_;
        return $key eq 'DEVELOPER_DASHBOARD_LOOP_NAME' ? $name : undef;
    };
    local *Developer::Dashboard::CollectorRunner::_read_process_title = sub { return $runner->_process_title($name) };
    is( $runner->_is_managed_loop( $$, $name ), 0, '_is_managed_loop refuses a bare title and name marker with no runtime scope' );
    local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = _scoped_loop_markers( $runner, $name, $$ );
    is( $runner->start_loop( { name => $name, command => 'sleep 1', cwd => $home, interval => 5, schedule => 'interval' } ), $$, 'start_loop returns and refreshes an already-running managed loop' );
    is( $runner->loop_state($name)->{status}, 'running', 'start_loop refreshes state for an already-running managed loop' );
    $runner->_cleanup_loop_files($name);
}
{
    my $name = 'existing.confirmed.loop';
    open my $fh, '>', $runner->_pidfile($name) or die $!;
    print {$fh} "$$\n";
    close $fh;
    _proven_loop_state( $runner, $name, $$ );
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace      = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_read_process_title      = sub { return '' };
    is( $runner->start_loop( { name => $name, command => 'sleep 1', cwd => $home, interval => 5 } ), $$, 'start_loop returns a state-confirmed already-running loop' );
    $runner->_cleanup_loop_files($name);
}
{
    my $name = 'existing.stale.loop';
    open my $fh, '>', $runner->_pidfile($name) or die $!;
    print {$fh} "$$\n";
    close $fh;
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_read_process_title      = sub { return 'unrelated' };
    local *Developer::Dashboard::CollectorRunner::_find_running_loop       = sub { return undef };
    my $child;
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $child = _i617_sleeper() };
    is( $runner->start_loop( { name => $name, command => 'sleep 1', cwd => $home, interval => 5 } ), $child, 'start_loop replaces a stale pidfile and starts a new loop' );
    ok( _i617_loop_record_exact( $runner, $name, $child ),
        'issue 617: the replacement loop record carries the live child start token exact' );
    $runner->_cleanup_loop_files($name);
    _i617_end_child($child);
}
{
    my $name = 'existing.falsypid.loop';
    open my $fh, '>', $runner->_pidfile($name) or die $!;
    print {$fh} "0\n";
    close $fh;
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_find_running_loop = sub { return undef };
    my $child;
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $child = _i617_sleeper() };
    is( $runner->start_loop( { name => $name, command => 'sleep 1', cwd => $home, interval => 5 } ), $child, 'start_loop discards a falsy recorded pid and starts a new loop' );
    ok( _i617_loop_record_exact( $runner, $name, $child ),
        'issue 617: the replacement loop record carries the live child start token exact' );
    $runner->_cleanup_loop_files($name);
    _i617_end_child($child);
}

# ===========================================================================
# _start_windows_loop_process: argument guards, spawn failure, pidfile failure,
# and the two configured-interval branches.
# ===========================================================================
like( ( eval { $runner->_start_windows_loop_process(); 1 } ? '' : $@ ), qr/Missing collector job/, '_start_windows_loop_process requires a job' );
like( ( eval { $runner->_start_windows_loop_process( job => {} ); 1 } ? '' : $@ ), qr/Missing collector name/, '_start_windows_loop_process requires a name' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_windows_background_loop_command  = sub { return ('cmd') };
    local *Developer::Dashboard::CollectorRunner::_spawn_windows_background_command = sub { return 0 };
    like(
        ( eval { $runner->_start_windows_loop_process( job => { name => 'winspawn' }, name => 'winspawn', title => 't', interval => 5, configured_interval => 10, schedule_mode => 'interval' ); 1 } ? '' : $@ ),
        qr/Unable to launch collector 'winspawn' on Windows/,
        '_start_windows_loop_process dies when the detached spawn fails',
    );
}
{
    my $dir_pidfile = $runner->_pidfile('winpiddir');
    make_path($dir_pidfile);
    my ( undef, $pidfile_parent ) = File::Spec->splitpath($dir_pidfile);
    my @staging_before = sort glob File::Spec->catfile( $pidfile_parent, '.dashboard-write-*' );
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_windows_background_loop_command  = sub { return ('cmd') };
    my $child;
    local *Developer::Dashboard::CollectorRunner::_spawn_windows_background_command = sub { return $child = _i617_sleeper() };
    my $returned;
    my $err = eval { $returned = $runner->_start_windows_loop_process( job => { name => 'winpiddir' }, name => 'winpiddir', title => 't', interval => 5, configured_interval => 10, schedule_mode => 'interval' ); 1 } ? '' : $@;
    like( $err, qr/Unable to rename .* to \Q$dir_pidfile\E/,
        '_start_windows_loop_process dies when the detached pidfile cannot be atomically published onto a directory' );
    is( $returned, undef, 'issue 617: the detached failed publish returns no pid as success' );
    is_deeply( [ sort glob File::Spec->catfile( $pidfile_parent, '.dashboard-write-*' ) ], \@staging_before,
        'issue 617: the detached failed publish leaves no new staging files beside the pidfile' );
    _i617_end_child($child);
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_windows_background_loop_command  = sub { return ('cmd') };
    my $child;
    local *Developer::Dashboard::CollectorRunner::_spawn_windows_background_command = sub { return $child = _i617_sleeper() };
    is(
        $runner->_start_windows_loop_process( job => { name => 'windiff', command => 'x' }, name => 'windiff', title => 't', interval => 5, configured_interval => 10, schedule_mode => 'cron' ),
        $child,
        '_start_windows_loop_process records a differing configured interval and returns the spawned pid',
    );
    is( $runner->loop_state('windiff')->{configured_interval}, 10, '_start_windows_loop_process persists a differing configured interval' );
    ok( _i617_loop_record_exact( $runner, 'windiff', $child ),
        'issue 617: the detached loop record carries the live child start token exact' );
    $runner->_cleanup_loop_files('windiff');
    _i617_end_child($child);
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_windows_background_loop_command  = sub { return ('cmd') };
    my $child;
    local *Developer::Dashboard::CollectorRunner::_spawn_windows_background_command = sub { return $child = _i617_sleeper() };
    is(
        $runner->_start_windows_loop_process( job => { name => 'winsame', command => 'x' }, name => 'winsame' ),
        $child,
        '_start_windows_loop_process defaults title/interval/schedule and returns the spawned pid',
    );
    ok( !exists $runner->loop_state('winsame')->{configured_interval}, '_start_windows_loop_process omits configured_interval when defaults match' );
    ok( _i617_loop_record_exact( $runner, 'winsame', $child ),
        'issue 617: the defaulted detached loop record carries the live child start token exact' );
    $runner->_cleanup_loop_files('winsame');
    _i617_end_child($child);
}

# ===========================================================================
# _run_loop_child: argument guards and single-tick coverage of the scheduling
# body run in-process (daemonize => 0). Coverage-env vars are preserved because
# the child scrubs them when instrumentation is active.
# ===========================================================================
like( ( eval { $runner->_run_loop_child(); 1 } ? '' : $@ ), qr/Missing collector job/, '_run_loop_child requires a job' );
like( ( eval { $runner->_run_loop_child( job => {} ); 1 } ? '' : $@ ), qr/Missing collector name/, '_run_loop_child requires a name' );

{
    my $harness  = $ENV{HARNESS_PERL_SWITCHES};
    my $perl5opt = $ENV{PERL5OPT};
    my $loopname = $ENV{DEVELOPER_DASHBOARD_LOOP_NAME};
    my $loopstat = $ENV{DEVELOPER_DASHBOARD_LOOP_STATUS};

    # Interval zero in interval mode: the anchored schedule
    # advances the due time by the interval, so zero never
    # advances and the due loop spins forever, single tick
    # or not. The loop must floor the interval and return.
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_job_is_due              = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_reap_finished_loop_workers = sub { return 0 };
        local *Developer::Dashboard::CollectorRunner::_start_loop_worker       = sub { $main::zero_ticks++; return 0 };
        local *Developer::Dashboard::CollectorRunner::_sleep_until_next_tick   = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_settle_single_tick_workers = sub { return 1 };
        my $done = eval {
            local $SIG{ALRM} = sub { die "interval zero spun\n" };
            alarm 5;
            my $r = $runner->_run_loop_child( daemonize => 0, single_tick => 1, interval => 0, job => { command => 'true', cwd => $home }, name => 'tick.zero', schedule_mode => 'interval', title => 't' );
            alarm 0;
            $r;
        };
        alarm 0;
        ok( $done, q{_run_loop_child returns bounded at interval zero} );
        ok( ($main::zero_ticks || 0) <= 1, q{_run_loop_child ticks at most once at interval zero} );
    }

    # Tick with due=false: no worker spawned; effective interval equals the job
    # interval so configured_interval is omitted.
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_job_is_due              = sub { return 0 };
        local *Developer::Dashboard::CollectorRunner::_sleep_until_next_tick   = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_settle_single_tick_workers = sub { return 1 };
        ok(
            $runner->_run_loop_child( daemonize => 0, single_tick => 1, interval => 30, job => { command => 'true', cwd => $home, interval => 30 }, name => 'tick.notdue', schedule_mode => 'interval', title => 't' ),
            '_run_loop_child completes a non-due single tick',
        );
    }

    # Tick with a spawned worker (cron schedule drives the sleep-interval ternary).
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_job_is_due              = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_reap_finished_loop_workers = sub { return 0 };
        local *Developer::Dashboard::CollectorRunner::_start_loop_worker       = sub { return 777777 };
        local *Developer::Dashboard::CollectorRunner::_sleep_until_next_tick   = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_settle_single_tick_workers = sub { return 1 };
        ok(
            $runner->_run_loop_child( daemonize => 0, single_tick => 1, interval => 0, job => { command => 'true', cwd => $home }, name => 'tick.spawn', schedule_mode => 'cron', title => 't' ),
            '_run_loop_child spawns and records a worker on a due tick',
        );
    }

    # Tick where the worker start returns a falsy pid (no worker recorded).
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_job_is_due              = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_reap_finished_loop_workers = sub { return 0 };
        local *Developer::Dashboard::CollectorRunner::_start_loop_worker       = sub { return 0 };
        local *Developer::Dashboard::CollectorRunner::_sleep_until_next_tick   = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_settle_single_tick_workers = sub { return 1 };
        ok(
            $runner->_run_loop_child( daemonize => 0, single_tick => 1, interval => 0, job => { command => 'true', cwd => $home }, name => 'tick.noworker', schedule_mode => 'interval', title => 't' ),
            '_run_loop_child tolerates a worker start that yields no pid',
        );
    }

    # Tick that is due but already at capacity: the reaper pre-populates the
    # active set so the singleton capacity check declines to spawn.
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_job_is_due              = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_reap_finished_loop_workers = sub { my ( undef, $aw ) = @_; $aw->{424242} = 1; return 0 };
        local *Developer::Dashboard::CollectorRunner::_start_loop_worker       = sub { die "should not spawn at capacity\n" };
        local *Developer::Dashboard::CollectorRunner::_sleep_until_next_tick   = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_settle_single_tick_workers = sub { return 1 };
        ok(
            $runner->_run_loop_child( daemonize => 0, single_tick => 1, interval => 0, job => { command => 'true', cwd => $home, mode => 'singleton' }, name => 'tick.capacity', schedule_mode => 'interval', title => 't' ),
            '_run_loop_child declines to spawn when the singleton capacity is reached',
        );
    }

    # Tick where the worker start dies: exercises the error state write, with a
    # differing configured interval.
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_job_is_due              = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_reap_finished_loop_workers = sub { return 0 };
        local *Developer::Dashboard::CollectorRunner::_start_loop_worker       = sub { die "forced worker start failure\n" };
        local *Developer::Dashboard::CollectorRunner::_sleep_until_next_tick   = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_settle_single_tick_workers = sub { return 1 };
        ok(
            $runner->_run_loop_child( daemonize => 0, single_tick => 1, interval => 0, job => { command => 'true', cwd => $home, interval => 5 }, name => 'tick.err.diff', schedule_mode => 'interval', title => 't' ),
            '_run_loop_child records an error state when a worker start dies (differing interval)',
        );
        is( $runner->loop_state('tick.err.diff')->{status}, 'error', '_run_loop_child persists the error status' );
    }

    # Error tick with a matching interval and defaulted title.
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_job_is_due              = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_reap_finished_loop_workers = sub { return 0 };
        local *Developer::Dashboard::CollectorRunner::_start_loop_worker       = sub { die "forced worker start failure\n" };
        local *Developer::Dashboard::CollectorRunner::_sleep_until_next_tick   = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_settle_single_tick_workers = sub { return 1 };
        ok(
            $runner->_run_loop_child( daemonize => 0, single_tick => 1, job => { command => 'true', cwd => $home, interval => 30 }, name => 'tick.err.same', schedule_mode => 'interval' ),
            '_run_loop_child records an error state when a worker start dies (matching interval, defaulted title)',
        );
    }

    $ENV{HARNESS_PERL_SWITCHES}              = $harness  if defined $harness;
    $ENV{PERL5OPT}                           = $perl5opt if defined $perl5opt;
    $ENV{DEVELOPER_DASHBOARD_LOOP_NAME}      = $loopname if defined $loopname;
    $ENV{DEVELOPER_DASHBOARD_LOOP_STATUS}    = $loopstat if defined $loopstat;
    delete $ENV{DEVELOPER_DASHBOARD_LOOP_NAME}   if !defined $loopname;
    delete $ENV{DEVELOPER_DASHBOARD_LOOP_STATUS} if !defined $loopstat;
}

# The CHLD handler guard: capture the installed handler during a tick, then
# invoke it with different signal globals to drive both its guard sides.
{
    my $harness  = $ENV{HARNESS_PERL_SWITCHES};
    my $perl5opt = $ENV{PERL5OPT};
    my $captured;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_job_is_due              = sub { $captured = $SIG{CHLD}; return 0 };
        local *Developer::Dashboard::CollectorRunner::_sleep_until_next_tick   = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_settle_single_tick_workers = sub { return 1 };
        $runner->_run_loop_child( daemonize => 0, single_tick => 1, interval => 0, job => { command => 'true', cwd => $home }, name => 'tick.chld', schedule_mode => 'interval', title => 't' );
    }
    $ENV{HARNESS_PERL_SWITCHES} = $harness  if defined $harness;
    $ENV{PERL5OPT}              = $perl5opt if defined $perl5opt;
    ok( ref($captured) eq 'CODE', 'captured the loop CHLD handler installed during a tick' );

    no warnings 'redefine';
    my $reaped = 0;
    local *Developer::Dashboard::CollectorRunner::_reap_finished_loop_workers = sub { $reaped++; return 0 };
    {
        local $Developer::Dashboard::CollectorRunner::SIGNAL_RUNNER = undef;
        $captured->();
    }
    {
        local $Developer::Dashboard::CollectorRunner::SIGNAL_RUNNER       = $runner;
        local $Developer::Dashboard::CollectorRunner::SIGNAL_LOOP_WORKERS = 'not-a-hash';
        $captured->();
    }
    {
        local $Developer::Dashboard::CollectorRunner::SIGNAL_RUNNER       = $runner;
        local $Developer::Dashboard::CollectorRunner::SIGNAL_LOOP_WORKERS = {};
        $captured->();
    }
    is( $reaped, 1, 'the CHLD handler only reaps when a runner and worker hash are both present' );
}

# The managed signal handler records both an explicit signal and its documented
# fallback when called without an argument, then delegates shutdown once.
{
    my @logged;
    my @shutdown;
    no warnings 'redefine';
    local *Developer::Dashboard::Collector::append_log_entry = sub {
        my ( $store, $name, %entry ) = @_;
        push @logged, [ $name, \%entry ];
        return 1;
    };
    local *Developer::Dashboard::CollectorRunner::_shutdown_loop = sub {
        my ( $instance, @args ) = @_;
        push @shutdown, \@args;
        return 1;
    };
    {
        local $Developer::Dashboard::CollectorRunner::SIGNAL_RUNNER = $runner;
        local $Developer::Dashboard::CollectorRunner::SIGNAL_LOOP_NAME = 'coverage.signal';
        local $Developer::Dashboard::CollectorRunner::SIGNAL_LOOP_WORKERS = {};
        Developer::Dashboard::CollectorRunner::_signal_stop();
    }
    like( $logged[-1][1]{error}, qr/^SIGunknown received by pid \d+$/, '_signal_stop records unknown when no signal argument is supplied' );
    {
        local $Developer::Dashboard::CollectorRunner::SIGNAL_RUNNER = $runner;
        local $Developer::Dashboard::CollectorRunner::SIGNAL_LOOP_NAME = 'coverage.signal';
        local $Developer::Dashboard::CollectorRunner::SIGNAL_LOOP_WORKERS = {};
        Developer::Dashboard::CollectorRunner::_signal_stop('TERM');
    }
    like( $logged[-1][1]{error}, qr/^SIGTERM received by pid \d+$/, '_signal_stop records the supplied signal name' );
    is( scalar @shutdown, 2, '_signal_stop delegates both cases to shutdown' );
}

# The compatibility wrapper forwards the process-signal arguments unchanged.
{
    my @received;
    no warnings 'redefine';
    local *Developer::Dashboard::CommandRunner::forward_command_signal = sub {
        @received = @_;
        return 'forwarded';
    };
    is( $runner->_forward_command_signal('collector.pid', 'TERM', 15), 'forwarded', 'collector signal wrapper returns the delegated result' );
    is_deeply( \@received, [ 'collector.pid', 'TERM', 15 ], 'collector signal wrapper forwards all process-signal arguments' );
}

# ===========================================================================
# _run_loop_child daemon path: successful single tick (spawned process), and the STDOUT
# reopen failure when the collector log path is a directory (fresh runtime).
# ===========================================================================
{
    my $source = q{
        use File::Spec;
        use Developer::Dashboard::Collector;
        use Developer::Dashboard::CollectorRunner;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::IndicatorStore;
        use Developer::Dashboard::PathRegistry;
        my ( $home, $name ) = @ARGV;
        $ENV{HOME} = $home;
        chdir $home or die "Unable to chdir to $home: $!";
        my $paths = Developer::Dashboard::PathRegistry->new(
            home => $home,
            workspace_roots => [ File::Spec->catdir( $home, 'workspace' ) ],
        );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
            indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
            paths => $paths,
        );
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_job_is_due = sub { return 0 };
        my $ok = eval {
            $runner->_run_loop_child(
                single_tick   => 1,
                interval      => 1,
                job           => { command => 'true', cwd => $home },
                name          => $name,
                schedule_mode => 'interval',
                title         => $runner->_process_title($name),
            );
            1;
        };
        exit( $ok ? 0 : 1 );
    };
    is( _run_perl_child( $source, $home, 'daemon.tick' ), 0,
        '_run_loop_child completes a default-daemonized single tick and exits cleanly' );
}
{
    my $home2 = tempdir( CLEANUP => 1 );
    my $paths2 = Developer::Dashboard::PathRegistry->new( home => $home2, workspace_roots => [ File::Spec->catdir( $home2, 'workspace' ) ] );
    my $files2 = Developer::Dashboard::FileRegistry->new( paths => $paths2 );
    my $runner2 = Developer::Dashboard::CollectorRunner->new(
        collectors => Developer::Dashboard::Collector->new( paths => $paths2 ),
        files      => $files2,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths2 ),
        paths      => $paths2,
    );
    make_path( $files2->collector_log );    # make the log path a directory so the append open fails

    my $source = q{
        use File::Spec;
        use Developer::Dashboard::Collector;
        use Developer::Dashboard::CollectorRunner;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::IndicatorStore;
        use Developer::Dashboard::PathRegistry;
        my ($home) = @ARGV;
        $ENV{HOME} = $home;
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
            indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
            paths => $paths,
        );
        open STDERR, '>', File::Spec->devnull() or die "Unable to silence expected daemon failure: $!";
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_job_is_due = sub { return 0 };
        my $died = eval {
            $runner->_run_loop_child(
                daemonize     => 1,
                single_tick   => 1,
                interval      => 1,
                job           => { command => 'true', cwd => $home },
                name          => 'daemon.logfail',
                schedule_mode => 'interval',
                title         => $runner->_process_title('daemon.logfail'),
            );
            0;
        } ? 0 : 1;
        open STDOUT, '>', File::Spec->devnull();
        exit( $died ? 3 : 0 );
    };
    is( _run_perl_child( $source, $home2 ), 3,
        '_run_loop_child dies in the daemon child when the collector log cannot be reopened for append' );
}

# ===========================================================================
# _start_loop_worker (GoRoutine spawn failure) and _run_loop_worker
# (setsid guard and the error-branch loop-state write).
# ===========================================================================
{
    my @spawned;
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows                     = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_windows_background_worker_command = sub { my ( undef, $name, $loop ) = @_; return ( 'perl.exe', $name, $loop ) };
    local *Developer::Dashboard::CollectorRunner::_spawn_windows_background_command = sub { shift; @spawned = @_; return 6262 };
    is( $runner->_start_loop_worker( { command => 'true' }, 'win.worker', 'title' ), 6262, '_start_loop_worker returns the detached Windows worker pid' );
    # Issue 479: the runtime scope travels with the command, in the spawn
    # env, so the worker can later prove which runtime it belongs to. A
    # command forwarded without that scope is the obsolete shape.
    is_deeply( \@spawned,
        [ 'perl.exe', 'win.worker', $$,
          { env => { DEVELOPER_DASHBOARD_WORKER_RUNTIME => $paths->state_root_key,
                     DEVELOPER_DASHBOARD_RUNTIME_ROOT   => $paths->state_root } } ],
        '_start_loop_worker forwards the Windows worker command with its runtime scope' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_spawn_windows_background_command = sub { die "Unable to launch detached collector process\n" };
    like( ( eval { $runner->_start_loop_worker( { command => 'true' }, 'spawnfail.worker', 'title' ); 1 } ? '' : $@ ), qr/Unable to launch detached collector process/, '_start_loop_worker reports a GoRoutine worker launch failure' );
}

# _run_loop_worker error branch (run_once dies) with a supplied loop pid/title/schedule.
{
    my $source = q{
        use File::Spec;
        use Developer::Dashboard::Collector;
        use Developer::Dashboard::CollectorRunner;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::IndicatorStore;
        use Developer::Dashboard::PathRegistry;
        my ($home) = @ARGV;
        $ENV{HOME} = $home;
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
            indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
            paths => $paths,
        );
        open STDERR, '>', File::Spec->devnull() or die "Unable to silence expected worker failure: $!";
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::run_once = sub { die "worker body failure\n" };
        $runner->_run_loop_worker( { command => 'x', schedule => 'interval' }, 'worker.explicit', 'explicit-title', 4242 );
        exit 9;
    };
    is( _run_perl_child( $source, $home ), 255,
        '_run_loop_worker exits non-zero when the worker body dies (explicit identity)' );
    my $state = $runner->loop_state('worker.explicit');
    is( $state->{pid}, 4242, '_run_loop_worker records the supplied loop pid on failure' );
    is( $state->{process_name}, 'explicit-title', '_run_loop_worker records the supplied title on failure' );
}
{
    my $source = q{
        use File::Spec;
        use Developer::Dashboard::Collector;
        use Developer::Dashboard::CollectorRunner;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::IndicatorStore;
        use Developer::Dashboard::PathRegistry;
        my ($home) = @ARGV;
        $ENV{HOME} = $home;
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
            indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
            paths => $paths,
        );
        open STDERR, '>', File::Spec->devnull() or die "Unable to silence expected worker failure: $!";
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::run_once = sub { die "worker body failure\n" };
        $runner->_run_loop_worker( { command => 'x', interval => 5 }, 'worker.defaulted', undef, 0 );
        exit 9;
    };
    is( _run_perl_child( $source, $home ), 255,
        '_run_loop_worker exits non-zero when the worker body dies (defaulted identity)' );
    my $state = $runner->loop_state('worker.defaulted');
    ok( $state->{pid} > 0, '_run_loop_worker falls back to the current pid when no loop pid is supplied' );
    is( $state->{process_name}, $runner->_process_title('worker.defaulted'), '_run_loop_worker falls back to the process title when none is supplied' );
    is( $state->{schedule}, 'interval', '_run_loop_worker derives the schedule from the job when none is recorded' );
}
# _run_loop_worker on the Windows branch skips setsid before running.
{
    my $source = q{
        use File::Spec;
        use Developer::Dashboard::Collector;
        use Developer::Dashboard::CollectorRunner;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::IndicatorStore;
        use Developer::Dashboard::PathRegistry;
        my ($home) = @ARGV;
        $ENV{HOME} = $home;
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
            indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
            paths => $paths,
        );
        open STDERR, '>', File::Spec->devnull() or die "Unable to silence expected worker output: $!";
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::is_windows = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::run_once = sub { return {} };
        $runner->_run_loop_worker( { command => 'x' }, 'worker.windows', 'title', 5 );
        exit 9;
    };
    is( _run_perl_child( $source, $home ), 0,
        '_run_loop_worker skips setsid and exits cleanly on the Windows branch' );
}

# ===========================================================================
# _terminate_loop_workers: undef set default, and the Windows (no process-group
# kill) branch alongside the real POSIX group-kill branch.
# ===========================================================================
ok( $runner->_terminate_loop_workers(undef), '_terminate_loop_workers tolerates an undef worker set' );
{
    # Issue 479, evidence seams only, gate for real: CIM argv verifies
    # the worker for this loop and carries its creation ticks, so the
    # token is exact at KILL; no tree listing takes the verified
    # worker alone, never a tree on trust; the holder dies on KILL.
    require Developer::Dashboard::RuntimeManager;
    my $name = 'windows.branch.worker';
    my $live = 1;
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::is_windows          = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_pid_is_running     = sub { return $live };
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::sleep               = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_taskkill_command   = sub { return ( $^X, '-e', 'exit 0', '--' ) };
    local *Developer::Dashboard::CollectorRunner::_worker_process_identity = sub {
        return ( "perl _dashboard-core collector-worker-foreground --name $name --loop-pid $$", 1000, '111' );
    };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows = sub { return undef };
    my @terminated;
    local *Developer::Dashboard::GoRoutine::terminate_process = sub { push @terminated, [@_]; $live = 0 if $_[1] eq 'KILL'; return 1 };
    my %active = ( 909090 => 1 );
    my @warnings;
    my $bare;
    {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $bare = $runner->_terminate_loop_workers( \%active );
    }
    is( $bare, 0, '_terminate_loop_workers refuses a bare worker set with no loop identity on the Windows branch' );
    like( join( '', @warnings ), qr/no loop identity to prove them: pid 909090/,
        '_terminate_loop_workers names the worker it left alone without an identity' );
    # Name and loop pid are not scope: the same argv with no spawn token
    # recorded for this pid is a neighbour runtime's worker as far as
    # anyone can prove, so nobody is signalled on its number.
    $runner->_terminate_loop_workers( \%active, { name => $name, loop_pid => $$, recorded_at => 2000 } );
    is_deeply( \@terminated, [], '_terminate_loop_workers signals no tokenless Windows worker, however exact its argv' );
    # Positive control, same shape: the spawn token this runtime captured
    # (ticks exact against the CIM holder) proves the scope, and that
    # worker IS terminated, TERM first and KILL on escalation, so the
    # refusal above cannot pass by doing nothing.
    %active = ( 909090 => { ticks => '111', started => '1000' } );
    ok( $runner->_terminate_loop_workers( \%active, { name => $name, loop_pid => $$, recorded_at => 2000 } ), '_terminate_loop_workers skips process-group kills on the Windows branch' );
    is_deeply( \@terminated, [ [ 909090, 'TERM' ], [ 909090, 'KILL' ] ],
        '_terminate_loop_workers control: the token-proven Windows worker is signalled' );
    is_deeply( \%active, {}, '_terminate_loop_workers still clears the active set on the Windows branch' );
}
{
    # The Windows branch resolves taskkill through the shared
    # _taskkill_command helper, the one RuntimeManager's _send_signal uses,
    # instead of handing a bare name to system(). The helper is replaced
    # here with a Perl recorder so the check runs the same way on every
    # platform and never starts a real taskkill. Issue 479: no /T ever -
    # the tree is listed, a descendant stands only bound to the worker's
    # captured generation (the older child below is refused and named),
    # proven descendants die deepest first by exact pid /F, then the
    # worker, first on the live worker and again on escalation. The same
    # holder standing through both returns 0, kept and named.
    require Developer::Dashboard::RuntimeManager;
    no warnings qw(redefine prototype);
    my $recorder = File::Spec->catfile( $home, 'r93-taskkill-recorder.pl' );
    my $recorded = File::Spec->catfile( $home, 'r93-taskkill-args.txt' );
    open my $recorder_fh, '>', $recorder or die "Unable to write $recorder: $!";
    print {$recorder_fh} <<'RECORDER';
open my $fh, '>>', $ENV{R93_TASKKILL_ARGS} or die "Unable to append $ENV{R93_TASKKILL_ARGS}: $!";
print {$fh} join( ' ', @ARGV ), "\n";
close $fh or die "Unable to close $ENV{R93_TASKKILL_ARGS}: $!";
exit 0;
RECORDER
    close $recorder_fh or die "Unable to close $recorder: $!";
    local $ENV{R93_TASKKILL_ARGS} = $recorded;
    my $name = 'windows.tree.worker';
    my $live = 1;
    my $dies = 1;
    my $helper_calls = 0;
    my @terminated;
    local *Developer::Dashboard::CollectorRunner::is_windows          = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_pid_is_running     = sub { return $live };
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::sleep               = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_taskkill_command   = sub { $helper_calls++; return ( $^X, $recorder ) };
    # The filtered CIM read answers per pid, as the real one does:
    # only the worker carries the worker argv, its command
    # descendants are plain processes, and each live holder stands
    # in the generation the tree listing below names for it. One
    # answer for every pid made the proven descendants holders of
    # another generation, whom the seam rightly refuses. The older
    # 808083 is exact against its own row too, so the generation
    # bound alone refuses it, never a tick mismatch. A pid nobody
    # listed reads as no holder at all, never as the worker.
    my %live_identity = (
        808080 => [ "perl _dashboard-core collector-worker-foreground --name $name --loop-pid $$", 1000, '111' ],
        808081 => [ 'cmd.exe /c perl -e sleep', 1000, '222' ],
        808082 => [ 'perl -e sleep',            1000, '333' ],
        808083 => [ 'perl -e sleep',            1000, '50' ],
    );
    local *Developer::Dashboard::CollectorRunner::_worker_process_identity = sub {
        my ( undef, $want ) = @_;
        my $live_row = $live_identity{$want};
        return $live_row ? @{$live_row} : ( undef, undef, undef );
    };
    my $tree_rows = [
        { pid => 808080, ppid => 1,      started => '111' },
        { pid => 808081, ppid => 808080, started => '222' },
        { pid => 808082, ppid => 808081, started => '333' },
        { pid => 808083, ppid => 808080, started => '50' },
    ];
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows = sub { return $tree_rows };
    local *Developer::Dashboard::GoRoutine::terminate_process = sub {
        push @terminated, [@_];
        $live = 0 if $dies && $_[1] eq 'KILL';
        return 1;
    };
    my $identity = { name => $name, loop_pid => $$, recorded_at => 2000 };
    # The spawn token is the scope proof (see the tokenless refusal
    # above); a bare 1 here proved nobody and the whole block passed or
    # failed on a worker nobody had vouched for.
    my %active = ( 808080 => { ticks => '111', started => '1000' } );
    my @warnings;
    my $returned;
    {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $returned = $runner->_terminate_loop_workers( \%active, $identity );
    }
    is( $returned, 0, '_terminate_loop_workers never calls a tree with a refused descendant a success' );
    is( $helper_calls, 6, '_terminate_loop_workers asks _taskkill_command for every exact Windows kill' );
    my @recorded_lines;
    if ( open my $recorded_fh, '<', $recorded ) {
        @recorded_lines = <$recorded_fh>;
        close $recorded_fh;
        s/\r?\n\z// for @recorded_lines;
    }
    is_deeply(
        \@recorded_lines,
        [ ('/PID 808082 /F', '/PID 808081 /F', '/PID 808080 /F') x 2 ],
        '_terminate_loop_workers taskkills proven descendants deepest first by exact pid /F, never /T, first on the live worker and again on escalation'
    );
    ok( !grep( { m{(?:\s|^)/T(?:\s|$)} } @recorded_lines ),
        '_terminate_loop_workers sends no unchecked tree kill' );
    like( join( '', @warnings ), qr/worker descendant left alone: under worker pid 808080, pid 808083/,
        '_terminate_loop_workers names the older descendant it refused' );
    is_deeply(
        \@terminated,
        [ [ 808080, 'TERM' ], [ 808080, 'KILL' ] ],
        '_terminate_loop_workers still terminates a worker the exact kills leave behind, TERM first and KILL on escalation'
    );
    is_deeply( \%active, { 808080 => { ticks => '111', started => '1000' } },
        '_terminate_loop_workers keeps the worker whose refused descendant stands, record and all' );
    like( join( '', @warnings ), qr/worker pid 808080 kept, survivors refused or standing: 808083/,
        '_terminate_loop_workers names the refused survivor it kept the worker for' );
    # Clean control, same shape minus the older descendant: every proven
    # pid dies, nothing is refused, and only then is the road a success
    # with the set cleared.
    $tree_rows = [ @{$tree_rows}[ 0 .. 2 ] ];
    ( $live, $dies ) = ( 1, 1 );
    my %clean = ( 808080 => { ticks => '111', started => '1000' } );
    ok( $runner->_terminate_loop_workers( \%clean, $identity ),
        '_terminate_loop_workers control: a wholly proven tree that dies is a success' );
    is_deeply( \%clean, {}, '_terminate_loop_workers control: the clean tree clears the active set' );
    ( $live, $dies ) = ( 1, 0 );
    my %standing = ( 808080 => { ticks => '111', started => '1000' } );
    @warnings = ();
    {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $returned = $runner->_terminate_loop_workers( \%standing, $identity );
    }
    is( $returned, 0, '_terminate_loop_workers never calls a Windows worker standing through TERM and KILL a success' );
    is_deeply( \%standing, { 808080 => { ticks => '111', started => '1000' } }, '_terminate_loop_workers keeps a standing Windows worker in the active set' );
    like( join( '', @warnings ), qr/worker pid 808080 still standing.*kept in the active set/,
        '_terminate_loop_workers names the standing Windows worker it kept' );
}
{
    # Real branch: a stubborn verified worker child that ignores SIGTERM.
    my $worker_name = 'coverage.stubborn.worker';
    my $worker = _spawn_verified_worker( $home, $worker_name );
    ok( $runner->_terminate_loop_workers( { $worker => 1 },
            { name => $worker_name, loop_pid => $$, recorded_at => time } ),
        '_terminate_loop_workers group-kills a stubborn verified worker on the POSIX branch' );
    kill 9, $worker;
    waitpid( $worker, 0 ) if kill 0, $worker;
}

# ===========================================================================
# stop_loop: missing pidfile, falsy recorded pid, and the managed/foreign/
# reaped/unrecognized branch matrix.
# ===========================================================================
ok( !defined $runner->stop_loop('stop.missing'), 'stop_loop returns undef with no pidfile' );
{
    my $pidfile = $runner->_pidfile('stop.zeropid');
    open my $fh, '>', $pidfile or die $!;
    print {$fh} "0\n";
    close $fh;
    is( $runner->stop_loop('stop.zeropid'), '0', 'stop_loop tolerates a zero recorded pid and returns it' );
}

# Live managed loop: full kill path (real POSIX group kill).
{
    my $name  = 'stop.managed.posix';
    my $child = _spawn_sleeping_loop_process( $runner->_process_title($name), 1 );
    my $pidfile = $runner->_pidfile($name);
    open my $fh, '>', $pidfile or die $!;
    print {$fh} $child;
    close $fh;
    _i617_raw_loop_state( $runner, $name, { pid => $child, name => $name, process_name => $runner->_process_title($name), status => 'running' } );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = sub {
            my ( undef, undef, $key ) = @_;
            return $key eq 'DEVELOPER_DASHBOARD_LOOP_NAME' ? $name : undef;
        };
        ok( _i617_loop_tokenless_premise( $runner, $name, $child ),
            'issue 617 premise: the stop record names the live pid tokenless, never dropped by the writer' );
        is( $runner->_is_managed_loop( $child, $name ), 0,
            'a bare name marker and tokenless record prove no loop to stop' );
        local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = _scoped_loop_markers( $runner, $name, $child );
        is( $runner->stop_loop($name), $child, 'stop_loop returns the pid of a managed loop it terminates' );
    }
    select undef, undef, undef, 0.2;
    ok( !kill( 0, $child ), 'stop_loop terminates the managed loop process' );
    waitpid( $child, 0 ) if kill 0, $child;
}

# Live managed loop under the Windows branch: no process-group kill.
{
    my $name  = 'stop.managed.windows';
    my $child = _spawn_sleeping_loop_process( $runner->_process_title($name), 0 );
    my $pidfile = $runner->_pidfile($name);
    open my $fh, '>', $pidfile or die $!;
    print {$fh} $child;
    close $fh;
    _i617_raw_loop_state( $runner, $name, { pid => $child, name => $name, process_name => $runner->_process_title($name), status => 'running' } );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::is_windows               = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = _scoped_loop_markers( $runner, $name, $child );
        # CIM creation ticks, the Windows token evidence, exact at KILL.
        local *Developer::Dashboard::CollectorRunner::_worker_process_identity = sub { return ( '', 1000, '111' ) };
        is( $runner->stop_loop($name), $child, 'stop_loop returns the managed loop pid on the Windows branch' );
    }
    select undef, undef, undef, 0.2;
    kill 9, $child;
    waitpid( $child, 0 ) if kill 0, $child;
}

# Already-reaped loop child: the reap short-circuits the kill path.
{
    my $name  = 'stop.reaped';
    my $child = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'exit 0;' ], {} );
    die "GoRoutine spawn failed: $!" if !defined $child;
    my $pidfile = $runner->_pidfile($name);
    open my $fh, '>', $pidfile or die $!;
    print {$fh} $child;
    close $fh;
    _i617_raw_loop_state( $runner, $name, { pid => $child, name => $name, process_name => $runner->_process_title($name), status => 'running' } );
    select undef, undef, undef, 0.1;
    is( $runner->stop_loop($name), $child, 'stop_loop returns the pid of an already-exited loop it reaps' );
}

# Foreign-namespace loop: pid is alive but reported in another namespace.
{
    my $name  = 'stop.foreign';
    my $child = _spawn_sleeping_loop_process( 'foreign-process', 0 );
    my $pidfile = $runner->_pidfile($name);
    open my $fh, '>', $pidfile or die $!;
    print {$fh} $child;
    close $fh;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 0 };
        is( $runner->stop_loop($name), $child, 'stop_loop returns a foreign-namespace pid without signalling it' );
    }
    ok( kill( 0, $child ), 'stop_loop leaves a foreign-namespace loop running' );
    kill 9, $child;
    waitpid( $child, 0 ) if kill 0, $child;
}

# Unrecognized live loop with recorded worker pids: else-branch worker sweep.
{
    my $name  = 'stop.unrecognized';
    my $child = _spawn_sleeping_loop_process( 'unrecognized-process', 0 );
    my $pidfile = $runner->_pidfile($name);
    open my $fh, '>', $pidfile or die $!;
    print {$fh} $child;
    close $fh;
    _i617_raw_loop_state( $runner, $name, { pid => $child, name => $name, process_name => 'unrelated-title', status => 'running', active_worker_pids => [ 2000000001 ] } );
    ok( _i617_loop_tokenless_premise( $runner, $name, $child ),
        'issue 617 premise: the unrecognized record names the live pid tokenless, never dropped by the writer' );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_read_process_env_marker  = sub { return undef };
        local *Developer::Dashboard::CollectorRunner::_read_process_title       = sub { return 'unrelated-title' };
        # No gate or road stub: the unrelated tokenless record refuses
        # for real, and the recorded worker number is already gone, so
        # the real sweep clears it without signalling anybody.
        is( $runner->stop_loop($name), $child, 'stop_loop sweeps recorded workers for an unrecognized live loop' );
    }
    kill 9, $child;
    waitpid( $child, 0 ) if kill 0, $child;
}

# ===========================================================================
# running_loops: empty pidfile, reaped child, managed loop, foreign loop, and
# an unrecognized (swept) loop.
# ===========================================================================
{
    # Use a fresh runtime so the collectors root holds only these pidfiles and
    # every readdir branch/condition outcome is exercised deterministically.
    my $rl_home  = tempdir( CLEANUP => 1 );
    my $rl_paths = Developer::Dashboard::PathRegistry->new( home => $rl_home, workspace_roots => [ File::Spec->catdir( $rl_home, 'workspace' ) ] );
    my $rl_runner = Developer::Dashboard::CollectorRunner->new(
        collectors => Developer::Dashboard::Collector->new( paths => $rl_paths ),
        files      => Developer::Dashboard::FileRegistry->new( paths => $rl_paths ),
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $rl_paths ),
        paths      => $rl_paths,
    );
    my $root = $rl_paths->collectors_root;

    # Empty pidfile -> skipped on the falsy-pid guard (slurps to undef).
    { open my $fh, '>', File::Spec->catfile( $root, 'rl.empty.pid' ) or die $!; close $fh; }
    # "0\n" pidfile -> survives the pre-chomp guard, chomps to the falsy "0".
    { open my $fh, '>', File::Spec->catfile( $root, 'rl.zero.pid' ) or die $!; print {$fh} "0\n"; close $fh; }

    # Reaped (exited, unwaited) child -> reaped and cleaned up.
    my $reaped = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'exit 0;' ], {} );
    die "GoRoutine spawn failed: $!" if !defined $reaped;
    { open my $fh, '>', File::Spec->catfile( $root, 'rl.reaped.pid' ) or die $!; print {$fh} $reaped; close $fh; }
    select undef, undef, undef, 0.1;

    # Live loop recognized by process identity -> reported.
    my $managed = _spawn_sleeping_loop_process( 'managed-process', 0 );
    { open my $fh, '>', File::Spec->catfile( $root, 'rl.managed.pid' ) or die $!; print {$fh} $managed; close $fh; }

    # Live loop recognized only by recorded state (process identity unavailable).
    my $confirmed = _spawn_sleeping_loop_process( 'confirmed-process', 0 );
    { open my $fh, '>', File::Spec->catfile( $root, 'rl.confirmed.pid' ) or die $!; print {$fh} $confirmed; close $fh; }
    _proven_loop_state( $rl_runner, 'rl.confirmed', $confirmed );

    # Unrecognized same-namespace live loop -> pidfile swept.
    my $unrec = _spawn_sleeping_loop_process( 'unrecognized-process', 0 );
    { open my $fh, '>', File::Spec->catfile( $root, 'rl.unrec.pid' ) or die $!; print {$fh} $unrec; close $fh; }

    # Foreign-namespace live loop -> skipped without cleanup.
    my $foreign = _spawn_sleeping_loop_process( 'foreign-process', 0 );
    { open my $fh, '>', File::Spec->catfile( $root, 'rl.foreign.pid' ) or die $!; print {$fh} $foreign; close $fh; }

    my %by_name;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_read_process_env_marker = _scoped_loop_markers( $rl_runner, 'rl.managed', $managed );
        local *Developer::Dashboard::CollectorRunner::_read_process_title      = sub { my ( undef, $pid ) = @_; return $pid == $managed ? $rl_runner->_process_title('rl.managed') : 'other-title' };
        local *Developer::Dashboard::CollectorRunner::_same_pid_namespace      = sub { my ( undef, $pid ) = @_; return $pid == $foreign ? 0 : 1 };
        %by_name = map { $_->{name} => $_ } $rl_runner->running_loops;
    }
    ok( $by_name{'rl.managed'},   'running_loops reports a process-identity managed loop' );
    ok( $by_name{'rl.confirmed'}, 'running_loops reports a state-confirmed loop when process identity is unavailable' );
    ok( !$by_name{'rl.unrec'},    'running_loops drops an unrecognized same-namespace loop' );
    ok( -f File::Spec->catfile( $root, 'rl.empty.pid' ),   'running_loops skips an empty pidfile on the falsy-pid guard' );
    ok( -f File::Spec->catfile( $root, 'rl.foreign.pid' ), 'running_loops leaves a foreign-namespace pidfile in place' );
    ok( !-f File::Spec->catfile( $root, 'rl.unrec.pid' ),  'running_loops sweeps the pidfile of an unrecognized loop' );
    ok( !-f File::Spec->catfile( $root, 'rl.zero.pid' ),   'running_loops sweeps a pidfile that chomps to a falsy zero pid' );

    for my $pid ( $managed, $confirmed, $unrec, $foreign ) { kill 9, $pid; waitpid( $pid, 0 ) if kill 0, $pid; }
}

# ===========================================================================
# _shutdown_loop: falsy and truthy status, with and without a worker set.
# ===========================================================================
{
    my $source = q{
        use Developer::Dashboard::Collector;
        use Developer::Dashboard::CollectorRunner;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::IndicatorStore;
        use Developer::Dashboard::PathRegistry;
        my ($home) = @ARGV;
        $ENV{HOME} = $home;
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
            indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
            paths => $paths,
        );
        $runner->_shutdown_loop( 'shutdown.default', '', undef );
    };
    is( _run_perl_child( $source, $home ), 0,
        '_shutdown_loop defaults a falsy status to stopped and exits cleanly' );
}
{
    my $source = q{
        use Developer::Dashboard::Collector;
        use Developer::Dashboard::CollectorRunner;
        use Developer::Dashboard::FileRegistry;
        use Developer::Dashboard::IndicatorStore;
        use Developer::Dashboard::PathRegistry;
        my ($home) = @ARGV;
        $ENV{HOME} = $home;
        my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
            indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
            paths => $paths,
        );
        $runner->_shutdown_loop( 'shutdown.crashed', 'crashed', {} );
    };
    is( _run_perl_child( $source, $home ), 0,
        '_shutdown_loop honors an explicit status and terminates the worker set' );
}

# ---------------------------------------------------------------------------
# DD-585: a QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS.
#
# _read_process_title falls back to `system 'ps' -p $pid` when /proc/$pid/cmdline
# is unreadable, which is the normal case for a process that vanished between
# readdir and the read. ps then exits 1 and leaves $? at 256, and the function
# returns without restoring it.
#
# That poisoned $? decided whether a whole test file passed. t/153's END block
# walks every entry in /proc; END blocks run last-in-first-out, so it ran before
# Test::Builder's, which then read $?, printed "Looks like your test exited with
# 256 just after 15" and failed the file with exit 255 - while all 15 of its
# subtests had passed. CI run 32011417394 on 07babd9 died exactly that way, and
# it is load-sensitive rather than random: a busy runner churns processes, so the
# vanish-window is hit far more often than on a quiet box.
#
# Proven three ways before this assertion was written: an END with a failing
# system exits 255, the same call with `local $?` exits 0, and no END exits 0.
{
    local $? = 0;
    my $missing_pid = 999_999;
    $missing_pid++ while kill( 0, $missing_pid ) && $missing_pid < 4_000_000;
    my $title = $runner->_read_process_title($missing_pid);
    is( $?, 0,
        'reading the title of a vanished process leaves $? alone, so a caller in an END block does not inherit a false exit status' );
    is( $title, undef, 'and it reports no title for a process that is not there' );

    # THE SIBLING, because the same shape is the same defect. _read_process_state
    # has an identical ps fallback and leaked identically; fixing only the function
    # that happened to be noticed is how the next caller inherits it.
    local $? = 0;
    my $state = $runner->_read_process_state($missing_pid);
    is( $?, 0, 'and reading the STATE of a vanished process leaves $? alone too' );
    is( $state, undef, 'reporting no state for a process that is not there' );
}

# DD-597: same bug class as the ps-fallback readers above - _run_command's own
# system() call mutates the global $?, and without a guard that stays set in
# the caller's process after this sub returns. A real (unmocked) command runs
# here specifically to prove the guard, not just this sub's own return value.
{
    $? = 12 << 8;    ## no critic (Variables::RequireLocalizedPunctuationVars)
    $runner->_run_command( source => 'true', cwd => $home, timeout_ms => 2000 );
    is( $? >> 8, 12,
        '_run_command does not leak its own subprocess status into the caller global $?' );
}

# DD-850: same shape as DD-848 in Zipper.pm - exercising the real
# path-generation helper directly, which no other test in this file does.
{
    my @paths = map { $runner->_pending_loop_state_file('/tmp/dd850-loopstate-target') } 1 .. 50;
    my %seen;
    my @dupes = grep { $seen{$_}++ } @paths;
    is( scalar(@dupes), 0,
        'DD-850: 50 real, rapid-fire calls to _pending_loop_state_file for the same destination never repeat a staging path' );
}

# DD-881: run_once's cwd resolution must not dispatch a job-supplied cwd
# string to ANY public method the bound PathRegistry object happens to
# answer can() true for - only its intended no-arg directory getters. A
# spy paths object proves whether the vulnerable dispatch was actually
# attempted, independent of what -d does afterward.
{
    package DDCollectorRunnerCwdSpy;
    my @CALLS;
    sub new { return bless {}, shift }
    sub calls { return @CALLS }
    sub reset { @CALLS = () }
    sub named_paths { push @CALLS, 'named_paths'; return {} }
}

{
    DDCollectorRunnerCwdSpy::reset();
    my $spy_paths  = DDCollectorRunnerCwdSpy->new;
    my $spy_runner = Developer::Dashboard::CollectorRunner->new(
        collectors => $collector_store,
        files      => $files,
        paths      => $spy_paths,
    );
    eval { $spy_runner->run_once( { name => 'dd881.spy', command => 'true', cwd => 'named_paths' } ) };
    my @calls = DDCollectorRunnerCwdSpy::calls();
    is( scalar(@calls), 0,
        "DD-881: run_once(cwd => 'named_paths') never dispatches to the spy's named_paths method"
    );
}

{
    my $result = $runner->run_once( { name => 'dd881.legit', command => 'true', cwd => 'home' } );
    is( $result->{exit_code}, 0, 'DD-881: a legitimate accessor alias (home) still resolves' );
}

# Problem 28: collector cwd accepts configured path aliases and installed
# skill Folder.pm aliases, while retaining the same collector execution path.
{
    is( $runner->_resolve_collector_cwd_alias(undef), undef,
        'Problem 28: cwd alias resolver leaves an undefined value unchanged' );
    my $reference_cwd = [];
    is( $runner->_resolve_collector_cwd_alias($reference_cwd), $reference_cwd,
        'Problem 28: cwd alias resolver leaves a reference unchanged' );

    {
        package DDCollectorRunnerCwdBarePaths;
        # new()
        # Builds a deliberately minimal registry with no alias methods.
        # Input: class name.
        # Output: bare registry object.
        sub new { return bless {}, shift }
    }
    my $bare_runner = Developer::Dashboard::CollectorRunner->new(
        collectors => $collector_store,
        files      => $files,
        paths      => DDCollectorRunnerCwdBarePaths->new,
    );
    is( $bare_runner->_resolve_collector_cwd_alias('bare-alias'), 'bare-alias',
        'Problem 28: a registry without alias resolver methods leaves the cwd unchanged' );

    my $alias_root = File::Spec->catdir( $home, 'collector-alias-root' );
    make_path($alias_root);
    my $config = Developer::Dashboard::Config->for_paths($paths);
    $config->save_global_path_alias( 'collector_alias', $alias_root );
    my $result = $runner->run_once(
        { name => 'problem28.config-alias', command => 'true', cwd => 'collector_alias' } );
    is( $result->{exit_code}, 0, 'Problem 28: collector runs with a configured path alias' );
    is( $collector_store->read_job('problem28.config-alias')->{cwd}, $alias_root,
        'Problem 28: resolved configured alias is persisted as the effective collector cwd' );

    my $skills_root = $paths->skills_root;
    my $skill_root = File::Spec->catdir( $skills_root, 'collectorpaths' );
    my $skill_lib = File::Spec->catdir( $skill_root, 'lib' );
    make_path( $skill_lib, $alias_root );
    my $folder_module = File::Spec->catfile( $skill_lib, 'Folder.pm' );
    open my $folder_fh, '>', $folder_module or die "Unable to write $folder_module: $!";

    # No shell reads this one, but the path is still embedded
    # in a single-quoted Perl literal, where an apostrophe in
    # the home path ends it early and a backslash pair
    # collapses to one. Backslash and apostrophe are the only
    # two characters that literal treats specially, so
    # escaping exactly those makes the module return the path
    # byte for byte.
    ( my $alias_literal = $alias_root ) =~ s/([\\'])/\\$1/g;
    print {$folder_fh} "package Folder;\nsub collector_root { return '$alias_literal'; }\n1;\n";
    close $folder_fh or die "Unable to close $folder_module: $!";
    my $folder_result = $runner->run_once(
        { name => 'problem28.folder-alias', command => 'true', cwd => 'collectorpaths.collector_root' } );
    is( $folder_result->{exit_code}, 0, 'Problem 28: collector runs with a skill Folder.pm alias' );
    is( $collector_store->read_job('problem28.folder-alias')->{cwd}, $alias_root,
        'Problem 28: Folder.pm alias resolves to its declared collector cwd' );

    my $unknown_alias_error = eval {
        $runner->run_once( { name => 'problem28.unknown-alias', command => 'true', cwd => 'missing-skill.workspace' } );
        1;
    } ? '' : $@;
    like( $unknown_alias_error, qr/Collector cwd 'missing-skill\.workspace' does not exist/,
        'Problem 28: an unknown qualified alias remains an explicit invalid-cwd error' );
}

# ===========================================================================
# Lifetime owner: a starter that can be killed without ever running a stop
# ties each loop it starts to its own pid through
# DEVELOPER_DASHBOARD_LIFETIME_PID. Mocked throughout: no real process is
# started, stopped or probed.
# ===========================================================================
{
    # The loop reads the owner through the one shared reader.
    {
        local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID};
        delete $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID};
        is( scalar( $runner->_lifetime_owner_pid ), undef, 'a loop has no lifetime owner when the starter did not opt in' );
        $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = 'abc';
        is( scalar( $runner->_lifetime_owner_pid ), undef, 'a loop ignores a malformed lifetime owner value' );
        $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = 0;
        is( scalar( $runner->_lifetime_owner_pid ), undef, 'a loop ignores a zero lifetime owner value' );
        $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;
        is( scalar( $runner->_lifetime_owner_pid ), undef, 'a loop is never tied to its own pid' );
        $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = 4242;
        is( scalar( $runner->_lifetime_owner_pid ), 4242, 'a loop takes a numeric lifetime owner value as its owner pid' );
    }
    is(
        \&Developer::Dashboard::CollectorRunner::_lifetime_owner_pid,
        \&Developer::Dashboard::ProcessSupervision::_lifetime_owner_pid,
        'the loop and the supervisor share one owner-pid reader',
    );
    ok( $runner->_lifetime_owner_poll_seconds > 0, 'the lifetime owner poll period is a positive number of seconds' );

    my $owner_running = 1;
    my @probed;
    my @logged;
    my @shutdown;
    no warnings 'redefine';
    local *Developer::Dashboard::CollectorRunner::_pid_is_running = sub {
        my ( undef, $pid ) = @_;
        push @probed, $pid;
        return $owner_running;
    };
    local *Developer::Dashboard::Collector::append_log_entry = sub {
        my ( $store, $name, %entry ) = @_;
        push @logged, [ $name, \%entry ];
        die "log write failed\n";
    };
    local *Developer::Dashboard::CollectorRunner::_shutdown_loop = sub {
        my ( $instance, @args ) = @_;
        push @shutdown, \@args;
        die "shutdown-$args[1]\n";
    };

    # The two-dead-polls rule itself.
    is( $runner->_lifetime_owner_is_gone(undef), 0, 'no owner state is never a dead owner' );
    is( $runner->_lifetime_owner_is_gone( { pid => undef, dead_polls => 0 } ), 0, 'an owner state with no pid is never a dead owner' );
    is_deeply( \@probed, [], 'no liveness probe is made when there is no owner' );
    my $owner = { pid => 4242, dead_polls => 1, slept => 0 };
    is( $runner->_lifetime_owner_is_gone($owner), 0, 'a live owner is not gone' );
    is( $owner->{dead_polls}, 0, 'a live poll resets the dead-poll count' );
    $owner_running = 0;
    is( $runner->_lifetime_owner_is_gone($owner), 0, 'one dead poll alone is not enough' );
    is( $runner->_lifetime_owner_is_gone($owner), 1, 'two dead polls in a row confirm the owner is gone' );
    is_deeply( \@probed, [ 4242, 4242, 4242 ], 'each poll probes the owner pid through the liveness helper' );

    # The loop's own reaction.
    $owner = { pid => 4242, dead_polls => 0, slept => 0 };
    my $workers = { 77 => 1 };
    $owner_running = 1;
    is( scalar( $runner->_check_loop_lifetime_owner( 'coverage.owner', $owner, $workers ) ),
        undef, 'the loop carries on while its owner is alive' );
    $owner_running = 0;
    is( scalar( $runner->_check_loop_lifetime_owner( 'coverage.owner', $owner, $workers ) ),
        undef, 'the loop carries on after one dead poll' );
    is( scalar @shutdown, 0, 'nothing is shut down before the second dead poll' );
    my $error = eval {
        $runner->_check_loop_lifetime_owner( 'coverage.owner', $owner, $workers );
        return '';
    } || $@;
    like( $error, qr/shutdown-lifetime-owner-gone/, 'a second dead poll in a row shuts the loop down' );
    is_deeply( $shutdown[-1], [ 'coverage.owner', 'lifetime-owner-gone', $workers ],
        'the shutdown names the loop, records that the lifetime owner is gone, and is handed the workers to end' );
    is( $logged[-1][0], 'coverage.owner', 'the reason is written to the collector log of that loop' );
    like( $logged[-1][1]{error}, qr/^lifetime owner pid 4242 is gone; loop pid \d+ is stopping$/,
        'the log entry names the dead owner and the stopping loop, and a failed log write does not keep the loop alive' );

    # The sleep polls the owner only when one is set, and only once per
    # poll period of slept time.
    my @checks;
    my $period = 5;
    local *Developer::Dashboard::CollectorRunner::sleep = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_reap_finished_loop_workers = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_lifetime_owner_poll_seconds = sub { return $period };
    local *Developer::Dashboard::CollectorRunner::_check_loop_lifetime_owner = sub {
        my ( undef, @args ) = @_;
        push @checks, \@args;
        return;
    };
    $runner->_sleep_until_next_tick( interval => 12, active_workers => $workers, name => 'coverage.owner' );
    $runner->_sleep_until_next_tick(
        interval       => 12,
        active_workers => $workers,
        name           => 'coverage.owner',
        lifetime_owner => { pid => undef, dead_polls => 0, slept => 0 },
    );
    is( scalar @checks, 0, 'a loop with no lifetime owner never polls for one while it sleeps' );
    $owner = { pid => 4242, dead_polls => 0, slept => 0 };
    $period = 0.25;
    $runner->_sleep_until_next_tick(
        interval       => 1,
        active_workers => $workers,
        name           => 'coverage.owner',
        lifetime_owner => $owner,
    );
    ok( @checks >= 2 && @checks <= 4, 'a loop with a lifetime owner polls it once per poll period of slept time, not on every slice' );
    is_deeply( $checks[0], [ 'coverage.owner', $owner, $workers ],
        'the sleep hands the loop name, the owner state and the workers to the owner check' );
}

# ===========================================================================
# Issue 479, CodeRabbit PR 582 findings 19 and 26: a census row is not
# the process now holding its number. Judged by interval, not by the
# word TOCTOU. POSIX here is fresh per phase with no sleep in it - the
# group census before TERM, a fresh census in _kill_proven_group_members
# after the grace, the command census before TERM and a fresh one for
# the descendant KILL after its reap poll - and a Linux census measured
# 5-7ms, so that much is the accepted compare-to-send instant. The seam
# is shared with roads that are not an instant: a Windows tree listing
# (a full CIM enumeration, seconds by this file's own note at
# _worker_process_identity) is reused across the root's filtered CIM
# re-verification and then one taskkill spawn per descendant, the
# command's CIM listing across its root and descendant taskkills, and
# on macOS ps spawns stand between census and send. A descendant that
# ends in that window - its root is stopped first, so ending is the
# ordinary case - and whose number is reissued is signalled on the
# saved row alone, because neither descendant kind ever reads the live
# holder. Every other kind in these files already does: the loop and
# worker tokens exact against the live holder at this seam, the menu
# member re-judged by a fresh per-process read, ActionRunner through
# validate_and_signal. The pin is only that a holder ALREADY in another
# generation when the seam judges it is refused; the compare-to-send
# gap after a live read, no pidfd or held handle riding the proof,
# stays the named residual and nothing here asks for a handle.
# ===========================================================================
{
    my $cr_alive = sub {
        my ($pid) = @_;
        my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
        return $row && ( $row->{state} // '' ) ne 'Z' ? 1 : 0;
    };
    my $cr_gone = sub {
        my ($pid) = @_;
        for ( 1 .. 100 ) {
            return 1 if !$cr_alive->($pid);
            select undef, undef, undef, 0.05;
        }
        return $cr_alive->($pid) ? 0 : 1;
    };
    my $cr_end = sub {
        my ($pid) = @_;
        return if !$pid;
        kill 9, $pid;
        waitpid( $pid, 0 );
        return;
    };

    SKIP: {
        skip 'the group and command descendant stagings need POSIX signals', 6
          if $^O eq 'MSWin32';

        # Finding 19, group member: the row names the live number in
        # an earlier generation, descent and group exact as the
        # census read them. That is the reissued number, not a
        # malformed proof, so only a live read can refuse it.
        for my $case (qw(stale control)) {
            my $pid  = _spawn_sleeping_loop_process( "cr582 group $case", 0 );
            my $live = $runner->_loop_start_token($pid);
            my %row  = %{$live};
            if ( $case eq 'stale' ) {
                $row{ticks}   = int( $row{ticks} / 2 )   if $row{ticks};
                $row{started} = $row{started} - 1000    if $row{started};
            }
            my %leader;
            $leader{ticks}   = int( $row{ticks} / 2 ) if $row{ticks};
            $leader{started} = $row{started} - 10    if $row{started};
            my $leader_pid = 999999;
            my $rows = [
                { pid => $leader_pid, ppid => 1, pgid => $leader_pid,
                  state => 'S', %leader },
                { pid => $pid, ppid => $leader_pid, pgid => $leader_pid,
                  state => 'S', %row },
            ];
            my $premise = $live && $cr_alive->($pid);
            my $sent = $runner->_signal_proven(
                'TERM', $pid,
                {   kind       => 'group-member',
                    rows       => $rows,
                    leader     => $leader_pid,
                    generation => \%leader,
                    recorded   => undef,
                } );
            if ( $case eq 'stale' ) {
                ok( $premise,
                    'issue 479: a live holder stands under a census row of an earlier generation (premise)' );
                ok( !$sent && $cr_alive->($pid),
                    'issue 479: a group member whose number was reissued since the census is never signalled on the saved row' );
            }
            else {
                ok( $sent && $cr_gone->($pid),
                    'issue 479: control, a group member still in the censused generation is signalled' );
            }
            $cr_end->($pid);
        }

        # Finding 26, command descendant: the recorded stamp exact
        # against the saved row, which is all the seam reads today,
        # and another generation holding the number live.
        for my $case (qw(stale control)) {
            my $pid = _spawn_sleeping_loop_process( "cr582 command $case", 0 );
            my $all = Developer::Dashboard::CommandRunner::_process_census_rows();
            my ($real) = grep { $_->{pid} == $pid } @{ $all || [] };
            my $started = $real
              ? ( $case eq 'stale' ? int( $real->{started} / 2 ) : $real->{started} )
              : 0;
            my $rows = [ { pid => $pid, ppid => 1, pgid => $pid, sid => $pid,
                           state => 'S', started => "$started" } ];
            my $premise = $real && $cr_alive->($pid);
            my $sent = $real
              ? Developer::Dashboard::CommandRunner::_signal_proven(
                    'TERM', $pid,
                    {   kind     => 'descendant',
                        rows     => $rows,
                        root     => 999998,
                        recorded => { $pid => "$started" },
                    } )
              : undef;
            if ( $case eq 'stale' ) {
                ok( $premise,
                    'issue 479: a live holder stands under a recorded descendant stamp of an earlier generation (premise)' );
                ok( defined $sent && !$sent && $cr_alive->($pid),
                    'issue 479: a command descendant whose number was reissued since the census is never signalled on the saved row' );
            }
            else {
                ok( $sent && $cr_gone->($pid),
                    'issue 479: control, a command descendant still in the recorded generation is signalled' );
            }
            $cr_end->($pid);
        }
    }

    # Finding 19, the Windows half, where the interval is longest:
    # the listing bounds the descendant to the root's generation,
    # and the live CIM identity of that number is another process.
    # Evidence seams only, in this file's manner - the listing, the
    # filtered CIM read, the per-process row and the taskkill
    # program - the gate itself for real.
    {
        my $pid        = _spawn_sleeping_loop_process( 'cr582 windows descendant', 0 );
        my $live_ticks = '999';
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::is_windows = sub { return 1 };
        local *Developer::Dashboard::CollectorRunner::_taskkill_command
          = sub { return ( $^X, '-e', 'exit 0', '--' ) };
        local *Developer::Dashboard::CollectorRunner::_worker_process_identity = sub {
            my ( undef, $want ) = @_;
            return ( 'perl', 1000, $want == 808080 ? '111' : $live_ticks );
        };
        local *Developer::Dashboard::GoRoutine::process_row = sub {
            my ($want) = @_;
            return { pid => $want, ppid => 808080, state => 'S',
                     start_token => $want == 808080 ? '111' : $live_ticks };
        };
        my $rows = [
            { pid => 808080, ppid => 1,      started => '111' },
            { pid => $pid,   ppid => 808080, started => '222' },
        ];
        my $proof = { kind => 'windows-descendant', rows => $rows,
                      root => 808080, bound => '111' };
        ok( !$runner->_signal_proven( 'TASKKILL', $pid, $proof ),
            'issue 479: a Windows descendant reissued since the tree listing is never taskkilled on the listing alone' );
        $live_ticks = '222';
        ok( $runner->_signal_proven( 'TASKKILL', $pid, $proof ),
            'issue 479: control, a Windows descendant still in the listed generation is taskkilled' );
        $cr_end->($pid);
    }
}

done_testing;

__END__

=head1 NAME

t/103-collectorrunner-coverage.t - branch and condition closure for the collector runner

=head1 PURPOSE

This file is the executable branch-and-condition coverage contract for
C<Developer::Dashboard::CollectorRunner>. It drives every remaining
partially-covered decision in the collector execution and loop-management
runtime: cwd accessor, configured path-alias, skill C<Folder.pm> alias, and
schedule resolution in C<run_once>, indicator template
materialization, collector-source and execution-policy normalization, interval
and cron scheduling, process-identity and namespace probing, loop pidfile and
state lifecycle, the daemonized child and worker process paths, the Windows
detached-launch and PowerShell state-replacement fallbacks, and the timeout and
chdir-restore error paths in the command and code executors. It also verifies
the collector signal handler's explicit and unknown-signal diagnostics and the
compatibility wrapper that forwards a process signal to C<CommandRunner>.
Problem 30 cases pin the config.json cron property, five-field parsing, names,
lists, range steps, crontab day-of-month/day-of-week semantics, invalid-input
startup errors, and per-minute execution deduplication. The in-place state
replacement cell also checks that a committed target remains successful and
visible when source cleanup fails, while preserving the warning and source.

=head1 WHY IT EXISTS

The collector runner concentrates a large amount of process-lifecycle and
platform-conditional logic whose failure and fallback arms are invisible to the
broader runtime suites, which carry heavy setup and monkey-patched state. Those
arms are exactly where a regression silently orphans a worker, mis-reports a
timeout, or breaks a Windows launch. This file pins each decision in isolation
so the coverage gate stays honest and a regression surfaces immediately, with a
minimal, targeted reproduction per behavior.

=head1 WHEN TO USE

Run it whenever you change collector cwd alias resolution, process spawning,
pid validation, loop state persistence, cron or interval scheduling, indicator icon rendering, the
Windows detached-launch and state-replacement fallbacks, or the command and
code timeout handling. It is the first check to run when touching C<run_once>,
C<start_loop>, C<stop_loop>, C<running_loops>, C<_run_loop_child>,
C<_run_loop_worker>, or the private state-file and process-probe helpers.

=head1 HOW TO USE

Run it directly while iterating:

  perl -Ilib t/103-collectorrunner-coverage.t

Run it under the repository coverage gate when closing the library coverage:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lv t/103-collectorrunner-coverage.t

Several checks launch isolated managed-loop and worker processes through
GoRoutine, install real pidfiles and loop-state files under a throwaway HOME,
and reap the children afterward. Others mock the platform predicate, capture
helper, GoRoutine launcher, and rename primitives so Windows and failure arms
run deterministically on a Linux host.

=head1 WHAT USES IT

This is a standalone author regression test for
C<Developer::Dashboard::CollectorRunner>. It is exercised by C<prove -lr t> and
by the repository coverage gate; nothing in the shipped library depends on it.

=head1 EXAMPLES

Drive only this file with verbose output while iterating on a fix:

  prove -lv t/103-collectorrunner-coverage.t

Confirm the collector runner still reads clean under the all-metric coverage
gate after a change:

  cover -delete
  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t
  cover -report text -select_re '^lib/' -coverage branch -coverage condition

=cut
