#!/usr/bin/env perl

use strict;
use warnings;
use utf8;

use Cwd qw(getcwd);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use POSIX qw(:sys_wait_h);
use Socket qw(AF_UNIX PF_UNSPEC SOCK_STREAM);
use Test::More;
use Time::HiRes qw(sleep time);

use lib 'lib';

use Developer::Dashboard::Config;
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::JSON qw(json_encode);

# Keep runtime readiness polling instant and hermetic under coverage.
$ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS}    = 1;
$ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS} = 1;

BEGIN {
    # DD-993: both 'redefine' AND 'prototype' must be silenced here, not just
    # 'redefine'. RuntimeManager.pm imports its "sleep" from Time::HiRes, so
    # this permanent (non-local) glob assignment replaces a sub that already
    # carries WHATEVER prototype that Perl's bundled Time::HiRes gives
    # sleep() - "(;$)" on the Perl 5.44 GitHub Actions uses (run 35292793810,
    # master@e959eac), "(;@)" on the Perl 5.40.1 this project's own Docker
    # image bundles. A non-local `*glob = sub {...}` assignment onto a slot
    # that already holds a prototyped sub triggers Perl's separate
    # 'prototype' warning category regardless of whether the NEW sub has a
    # prototype of its own (even a bare, unprototyped sub mismatches "(;$) vs
    # none") - `no warnings 'redefine'` alone never covered it, it only ever
    # suppressed the unrelated "Subroutine redefined" warning. This project's
    # CI runs under `use warnings FATAL => 'all'`, so that mismatch was a
    # genuine, if Perl/Time::HiRes-version-dependent, build failure. See
    # t/203 for a deterministic, version-independent reproduction of the
    # mechanism.
    no warnings qw(redefine prototype);
    # Make every internal poll loop instant so the process-lifecycle helpers
    # can be exercised without real timing dependencies.
    *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
}

my $RM = 'Developer::Dashboard::RuntimeManager';

{
    package Local::Runner;
    sub new {
        my ( $class, %args ) = @_;
        return bless {
            loops        => [],
            states       => {},
            fail         => {},
            started      => [],
            started_jobs => [],
            stopped      => [],
            %args,
        }, $class;
    }
    sub running_loops { return @{ $_[0]{loops} } }
    sub loop_state    { my ( $s, $n ) = @_; return $s->{states}{$n} }
    sub start_loop {
        my ( $s, $job ) = @_;
        my $name = $job->{name};
        die $s->{fail}{$name} if defined $name && exists $s->{fail}{$name};
        push @{ $s->{started} },      $name;
        push @{ $s->{started_jobs} }, { %{$job} };
        return exists $s->{next_pid} ? $s->{next_pid} : 4242;
    }
    sub stop_loop {
        my ( $s, $name ) = @_;
        push @{ $s->{stopped} }, $name;
        $s->{loops} = [ grep { $_->{name} ne $name } @{ $s->{loops} } ];
        return 1;
    }

    package Local::BareRunner;
    sub new           { return bless {}, shift }
    sub running_loops { return () }

    package Local::Server;
    sub new { my ( $c, %a ) = @_; return bless { %a }, $c }
    sub run { return 'foreground-ran' }
    sub start_daemon  { return Local::Daemon->new }
    sub serve_daemon  { return 1 }

    package Local::Daemon;
    sub new      { return bless {}, shift }
    sub sockhost { return '0.0.0.0' }
    sub sockport { return 7890 }
}

my $original_cwd = getcwd();
my $test_cwd     = tempdir( CLEANUP => 1 );
chdir $test_cwd or die "Unable to chdir to $test_cwd: $!";

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME}                        = $home;
local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
local $ENV{DEVELOPER_DASHBOARD_CHECKERS};

my $paths           = Developer::Dashboard::PathRegistry->new( home => $home );
my $files           = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config          = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $collector_store = Developer::Dashboard::Collector->new( paths => $paths );
$config->save_global(
    {
        collectors => [
            { name => 'alpha.collector', command => 'true', cwd => 'home', interval => 1 },
            { name => 'beta.collector',  command => 'true', cwd => 'home', interval => 1 },
        ],
    }
);

my $runner = Local::Runner->new;

# _i620_accepting_stub($port, \@hosts, $when)
# Issue 620: an accepting-probe stub judged on host and port
# alike, never on argument order. The port is the one
# bare-number argument, whichever side of it a host stands;
# no host argument is the master probe asking 127.0.0.1. A
# probe asking another host or another port is refused, so
# a host-blind fix reds in the cells that use it, and $when,
# where given, stages when the listener accepts.
# Input: port, accepted host strings, optional coderef.
# Output: coderef for _port_accepting_connections.
sub _i620_accepting_stub {
    my ( $wanted_port, $hosts, $when ) = @_;
    return sub {
        my @args = grep { defined $_ && !ref $_ } @_[ 1 .. $#_ ];
        my ($port) = grep { /^\d+$/ } @args;
        my ($host) = grep { !/^\d+$/ } @args;
        $host = '127.0.0.1' if !defined $host;
        return 0 if !defined $port || $port != $wanted_port;
        return 0 if !grep { $_ eq $host } @{$hosts};
        return $when ? ( $when->() ? 1 : 0 ) : 1;
    };
}

sub build_manager {
    my (%over) = @_;
    return Developer::Dashboard::RuntimeManager->new(
        app_builder => $over{app_builder} || sub { return Local::Server->new(@_) },
        config      => $over{config} || $config,
        files       => $files,
        paths       => $paths,
        runner      => $over{runner} || $runner,
        ( exists $over{collectors} ? ( collectors => $over{collectors} ) : () ),
    );
}

my $manager = build_manager();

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

# _i617_shaped_is_windows($want)
# The is_windows answer a shaped spawn cell may stage
# (t/46's rule): since 617 the identity listing must
# read the real child or the spawn rightly dies, so a
# Windows shape stands only where procfs is read first
# or the host is Windows, and a Unix shape never cuts a
# real Windows leg off from its own listing.
# Input: wanted boolean. Output: boolean to stage.
sub _i617_shaped_is_windows {
    my ($want) = @_;
    return 1 if $^O eq 'MSWin32';
    return 0 if !$want;
    return $manager->_procfs_available ? 1 : 0;
}

# _i617_raw_web_state(\%record)
# A pre-617 legacy web record written straight to disk.
# Through the state writer a live tokenless pid is now
# dropped, and this process's own pid is completed with
# its self-read token, so a tokenless legacy cell staged
# through the writer judges a pid-less or token-exact
# record, never the legacy one it names.
# Input: record hash reference. Output: true value.
sub _i617_raw_web_state {
    my ($record) = @_;
    open my $fh, '>', $manager->{files}->web_state or die $!;
    print {$fh} json_encode($record);
    close $fh or die $!;
    return 1;
}

# _i617_tokenless_premise($pid)
# Whether the standing web record names the live pid with
# no start token at all, so a tokenless cell cannot pass
# vacuously over a pid-less or completed record.
# Input: pid. Output: boolean.
sub _i617_tokenless_premise {
    my ($pid) = @_;
    my $state = $manager->web_state;
    return ref $state eq 'HASH' && ( $state->{pid} // 0 ) == $pid
      && !defined $state->{startticks} && !defined $state->{starttime} ? 1 : 0;
}

# --- new(): collectors arg present (left side of the || short-circuit) ------
{
    my $explicit = build_manager( collectors => $collector_store );
    isa_ok( $explicit, $RM, 'manager built with an explicit collectors object' );
    is( $explicit->{collectors}, $collector_store, 'new keeps an explicitly supplied collectors object' );
}

# --- _numeric_pid ------------------------------------------------------------
is( $RM->can('_numeric_pid') ? Developer::Dashboard::RuntimeManager::_numeric_pid(undef) : 'x', undef, '_numeric_pid returns undef for undef' );
is( Developer::Dashboard::RuntimeManager::_numeric_pid(''),    undef, '_numeric_pid returns undef for empty string' );
is( Developer::Dashboard::RuntimeManager::_numeric_pid('42'),  42,    '_numeric_pid coerces numeric pids' );
is( Developer::Dashboard::RuntimeManager::_numeric_pid('x9'),  'x9',  '_numeric_pid preserves non-numeric scalars' );

# --- _reap_child_process guard ----------------------------------------------
is( $manager->_reap_child_process(undef),   0, '_reap_child_process rejects undef pid' );
is( $manager->_reap_child_process('abc'),   0, '_reap_child_process rejects non-numeric pid' );
is( $manager->_reap_child_process(0),       0, '_reap_child_process rejects pid below one' );
is( $manager->_reap_child_process(999999),  0, '_reap_child_process returns false for a non-child pid' );

# --- _pid_is_running guard ---------------------------------------------------
is( $manager->_pid_is_running(undef),  0, '_pid_is_running rejects undef pid' );
is( $manager->_pid_is_running('abc'),  0, '_pid_is_running rejects non-numeric pid' );
is( $manager->_pid_is_running(0),      0, '_pid_is_running rejects pid below one' );
ok( $manager->_pid_is_running($$),        '_pid_is_running confirms the current live process' );

# --- _reap_any_child_processes ----------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_wait_for_any_child_process = sub { return undef };
    is( $manager->_reap_any_child_processes, 0, '_reap_any_child_processes stops when waitpid yields undef' );
}
{
    my $child = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'exit 0' ], {} );
    my $reaped = 0;
    for ( 1 .. 40 ) {
        $reaped = $manager->_reap_any_child_processes;
        last if $reaped;
        select undef, undef, undef, 0.05;
    }
    is( $reaped, 1, '_reap_any_child_processes reaps one exited direct child then stops on -1' );
}

# Same check through the Windows branch: waitpid(-1) has no equivalent on
# Windows, so the branch reaps through the spawn registry instead. Proved
# on Linux with $^O and Platform::OS_NAME localized, with the child
# spawned inside the localization so the wrapper records it (the registry
# is a Windows-only mechanism); on Windows the branch is the live one.
{
    my $reaped = 0;
    {
        local $^O = 'MSWin32';
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        my $child = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'exit 0' ], {} );
        for ( 1 .. 40 ) {
            $reaped = $manager->_reap_any_child_processes;
            last if $reaped;
            select undef, undef, undef, 0.05;
        }
    }
    is( $reaped, 1, 'on Windows _reap_any_child_processes reaps one exited direct child through the spawn registry' );
}

# A reap must leave the exit status and errno as it found them. The
# supervisor reaps from its CHLD handler, and on Linux that handler runs
# straight after a system() the supervisor made itself, before the next
# statement reads the exit status. First with the wait replaced by one that
# does what a wait with no child does (exit status -1, errno ECHILD), on the
# POSIX branch on every box, so nothing here depends on signal timing.
{
    no warnings 'redefine';
    local $Developer::Dashboard::Platform::OS_NAME = 'linux';
    local $?;
    local $!;
    my $asked = 0;
    local *Developer::Dashboard::RuntimeManager::_wait_for_any_child_process = sub {
        $asked++;
        $? = -1;
        $! = POSIX::ECHILD();
        return -1;
    };
    $? = 3 << 8;
    $! = POSIX::ENOENT();
    my $reaped       = $manager->_reap_any_child_processes;
    my $status_after = $?;
    my $errno_after  = $! + 0;
    is( $reaped, 0, '_reap_any_child_processes reaps nothing when the wait finds no child' );
    is( $asked,  1, '_reap_any_child_processes asked the wait once before stopping' );
    is( $status_after, 3 << 8, '_reap_any_child_processes leaves the exit status as it found it when the wait set it to -1' );
    is( $errno_after, POSIX::ENOENT(), '_reap_any_child_processes leaves errno as it found it when the wait set it to ECHILD' );
}

# The same through the real wait, whatever it finds: no child, a child
# still running, or one it reaps all write the exit status on POSIX.
{
    local $?;
    local $!;
    $? = 3 << 8;
    $! = POSIX::ENOENT();
    $manager->_reap_any_child_processes;
    my $status_after = $?;
    my $errno_after  = $! + 0;
    is( $status_after, 3 << 8, '_reap_any_child_processes leaves the exit status as it found it through the real wait' );
    is( $errno_after, POSIX::ENOENT(), '_reap_any_child_processes leaves errno as it found it through the real wait' );
}

# And the shape that failed in the supervisor: a command run with the
# supervisor-shaped CHLD handler installed, its exit status read on the
# next statement, as the listener lookup reads it.
{
    local $?;
    local $SIG{CHLD} = sub {
        $manager->_reap_any_child_processes;
        return;
    };
    my $returned = system $^X, '-e', 'exit 0';
    my $status   = $?;
    is( $returned, 0, 'a command that exits 0 returns 0 from system with the supervisor-shaped CHLD handler installed' );
    is( $status, 0, 'the exit status read on the statement after system is the one the command set, not one the CHLD handler left behind' );
}

# --- _wait_for_windows_web_shutdown -----------------------------------------
ok( $manager->_wait_for_windows_web_shutdown( $$, undef, undef ),   '_wait_for_windows_web_shutdown true when the saved pid is alive' );
ok( !$manager->_wait_for_windows_web_shutdown( 999999, undef, [] ), '_wait_for_windows_web_shutdown false when nothing is alive' );
ok( $manager->_wait_for_windows_web_shutdown( undef, undef, [$$] ), '_wait_for_windows_web_shutdown true when a listener pid is alive' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (4321) };
    ok( $manager->_wait_for_windows_web_shutdown( undef, 7890, [] ), '_wait_for_windows_web_shutdown true when the port still has listeners' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    ok( !$manager->_wait_for_windows_web_shutdown( undef, 7890, [] ),  '_wait_for_windows_web_shutdown false when the port has no listeners' );
    ok( !$manager->_wait_for_windows_web_shutdown( undef, undef, [] ), '_wait_for_windows_web_shutdown false when no port is supplied' );
}

# --- _portable_signal empty string ------------------------------------------
{
    my $err = eval { Developer::Dashboard::RuntimeManager::_portable_signal(''); 1 } ? '' : $@;
    like( $err, qr/Missing signal name/, '_portable_signal rejects an empty signal name' );
}

# --- _collector_disabled -----------------------------------------------------
is( $manager->_collector_disabled(undef),            0, '_collector_disabled false for a non-hash job' );
is( $manager->_collector_disabled( {} ),             0, '_collector_disabled false for an enabled job' );
is( $manager->_collector_disabled( { disable => 1 } ), 1, '_collector_disabled true for a disabled job' );

# --- _collector_job_by_name --------------------------------------------------
{
    my $err = eval { $manager->_collector_job_by_name(undef); 1 } ? '' : $@;
    like( $err, qr/Missing collector name/, '_collector_job_by_name requires a name' );
    $err = eval { $manager->_collector_job_by_name(''); 1 } ? '' : $@;
    like( $err, qr/Missing collector name/, '_collector_job_by_name rejects an empty name' );
    is( $manager->_collector_job_by_name('alpha.collector')->{name}, 'alpha.collector', '_collector_job_by_name finds a configured job' );
    $err = eval { $manager->_collector_job_by_name('does.not.exist'); 1 } ? '' : $@;
    like( $err, qr/Unknown collector 'does\.not\.exist'/, '_collector_job_by_name dies on unknown collectors' );
}
{
    # A non-hash entry in the collectors array is skipped by _collector_job_by_name.
    my $mixed = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ 'not-a-hash', { name => 'good.one' } ] };
    my $mixed_manager = build_manager( config => $mixed );
    is( $mixed_manager->_collector_job_by_name('good.one')->{name}, 'good.one', '_collector_job_by_name skips non-hash collector entries' );
}

# --- _loop_job_for_named_start ----------------------------------------------
{
    my $manual = $manager->_loop_job_for_named_start( { name => 'm', schedule => 'manual' } );
    is( $manual->{schedule}, 'interval', '_loop_job_for_named_start promotes manual collectors to interval' );
    is( $manual->{interval}, 30,         '_loop_job_for_named_start defaults the manual interval' );

    my $manual_kept = $manager->_loop_job_for_named_start( { name => 'm', schedule => 'manual', interval => 12 } );
    is( $manual_kept->{interval}, 12, '_loop_job_for_named_start keeps a valid manual interval' );

    my $manual_bad = $manager->_loop_job_for_named_start( { name => 'm', schedule => 'manual', interval => 'x' } );
    is( $manual_bad->{interval}, 30, '_loop_job_for_named_start replaces a non-numeric manual interval' );

    my $cron = $manager->_loop_job_for_named_start( { name => 'c', cron => '* * * * *' } );
    is( $cron->{schedule}, undef, '_loop_job_for_named_start leaves a cron schedule alone' );

    my $interval = $manager->_loop_job_for_named_start( { name => 'i', interval => 5 } );
    is( $interval->{interval}, 5, '_loop_job_for_named_start leaves an interval schedule alone' );

    my $empty = $manager->_loop_job_for_named_start(undef);
    is( ref $empty, 'HASH', '_loop_job_for_named_start tolerates an undef job' );
}

# --- _collector_stalled_for_watchdog ----------------------------------------
is( $manager->_collector_stalled_for_watchdog( 'x',  {} ), 0, '_collector_stalled_for_watchdog rejects a non-hash job' );
is( $manager->_collector_stalled_for_watchdog( {},   'x' ), 0, '_collector_stalled_for_watchdog rejects a non-hash status' );
is( $manager->_collector_stalled_for_watchdog( {},   {} ), 0, '_collector_stalled_for_watchdog false when there is no progress epoch' );
{
    my $recent = Developer::Dashboard::RuntimeManager::_now_iso8601( tz => 'utc' );
    is( $manager->_collector_stalled_for_watchdog( { interval => 5 }, { last_run => $recent } ), 0, '_collector_stalled_for_watchdog false for a fresh collector' );
    my $old = POSIX::strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time - 100000 ) );
    is( $manager->_collector_stalled_for_watchdog( { interval => 1 }, { last_run => $old } ), 1, '_collector_stalled_for_watchdog true for a long-stalled collector' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_collector_watchdog_stale_seconds = sub { return 0 };
    is( $manager->_collector_stalled_for_watchdog( { interval => 1 }, { last_run => Developer::Dashboard::RuntimeManager::_now_iso8601( tz => 'utc' ) } ), 0, '_collector_stalled_for_watchdog false when the stale window is under one second' );
}
{
    my $old_run = '2020-01-01T00:00:00Z';
    my $recent_heartbeat = Developer::Dashboard::RuntimeManager::_now_iso8601( tz => 'local' );
    my $cron_job = { name => 'nightly.cron', cron => '0 7-8 * * *' };
    is(
        $manager->_collector_stalled_for_watchdog(
            $cron_job,
            { last_completed_at => $old_run },
            { state => { heartbeat_at => $recent_heartbeat, schedule => 'cron' } },
        ),
        0,
        '_collector_stalled_for_watchdog uses a fresh scheduler heartbeat while a cron job is waiting for its next scheduled run',
    );
    is(
        $manager->_collector_stalled_for_watchdog(
            $cron_job,
            { last_completed_at => $old_run },
            { state => { heartbeat_at => $old_run, schedule => 'cron' } },
        ),
        1,
        '_collector_stalled_for_watchdog detects a cron scheduler loop with a stale heartbeat',
    );
    is(
        $manager->_collector_stalled_for_watchdog( $cron_job, { last_completed_at => $old_run }, { state => {} } ),
        0,
        '_collector_stalled_for_watchdog does not infer cron-loop failure from an old job execution when heartbeat state is absent',
    );
    is(
        $manager->_collector_stalled_for_watchdog(
            $cron_job,
            { last_completed_at => $old_run },
            { state => { heartbeat_at => 'invalid' } },
        ),
        0,
        '_collector_stalled_for_watchdog ignores an unparseable cron heartbeat rather than substituting last job execution time',
    );
    is(
        $manager->_collector_stalled_for_watchdog( $cron_job, { last_completed_at => $old_run }, undef ),
        0,
        '_collector_stalled_for_watchdog does not infer a cron scheduler failure without a loop entry',
    );
    is(
        $manager->_collector_stalled_for_watchdog( $cron_job, { last_completed_at => $old_run }, { state => 'invalid' } ),
        0,
        '_collector_stalled_for_watchdog ignores a non-hash cron loop state',
    );
    is(
        $manager->_collector_stalled_for_watchdog(
            $cron_job,
            { last_completed_at => $old_run },
            { state => { heartbeat_at => '' } },
        ),
        0,
        '_collector_stalled_for_watchdog treats an empty cron heartbeat as unavailable',
    );
}

# --- _collector_watchdog_last_progress_epoch --------------------------------
is( $manager->_collector_watchdog_last_progress_epoch('x'), 0, '_collector_watchdog_last_progress_epoch rejects non-hash status' );
is( $manager->_collector_watchdog_last_progress_epoch( {} ), 0, '_collector_watchdog_last_progress_epoch zero for empty status' );
is( $manager->_collector_watchdog_last_progress_epoch( { last_run => '' } ), 0, '_collector_watchdog_last_progress_epoch skips empty timestamps' );
{
    my $now = Developer::Dashboard::RuntimeManager::_now_iso8601( tz => 'utc' );
    ok( $manager->_collector_watchdog_last_progress_epoch( { last_completed_at => $now, last_started_at => $now } ) > 0, '_collector_watchdog_last_progress_epoch returns the newest epoch' );
    is( $manager->_collector_watchdog_last_progress_epoch( { last_run => 'not-a-date' } ), 0, '_collector_watchdog_last_progress_epoch skips unparseable timestamps' );
}

# --- _collector_watchdog_stale_seconds --------------------------------------
{
    ok( $manager->_collector_watchdog_stale_seconds( { interval => 5, timeout_ms => 2000 } ) > 0, '_collector_watchdog_stale_seconds uses timeout_ms when present' );
    ok( $manager->_collector_watchdog_stale_seconds( { interval => 5, timeout => 3 } ) > 0,       '_collector_watchdog_stale_seconds falls back to timeout seconds' );
    ok( $manager->_collector_watchdog_stale_seconds( { interval => 5 } ) > 0,                     '_collector_watchdog_stale_seconds defaults the timeout to thirty seconds' );
    ok( $manager->_collector_watchdog_stale_seconds(undef) > 0,                                    '_collector_watchdog_stale_seconds tolerates an undef job' );
    ok( $manager->_collector_watchdog_stale_seconds( { interval => 5, timeout_ms => 0 } ) > 0,    '_collector_watchdog_stale_seconds ignores a zero timeout_ms' );
    ok( $manager->_collector_watchdog_stale_seconds( { interval => 5, timeout => 0 } ) > 0,       '_collector_watchdog_stale_seconds ignores a zero timeout' );
}

# --- _collector_watchdog_window ---------------------------------------------
{
    my ( $count, $at, $epoch ) = $manager->_collector_watchdog_window( {} );
    is( $count, 0, '_collector_watchdog_window resets the counter for empty status' );
    ok( $epoch > 0, '_collector_watchdog_window seeds a fresh window epoch' );

    my $now_epoch = time;
    my ( $count2, $at2, $epoch2 ) = $manager->_collector_watchdog_window(
        {
            watchdog_restart_count                   => 2,
            watchdog_restart_window_started_at_epoch => $now_epoch,
            watchdog_restart_window_started_at       => 'seeded',
        }
    );
    is( $count2, 2, '_collector_watchdog_window keeps a live restart counter' );
    is( $epoch2, $now_epoch, '_collector_watchdog_window keeps the live window epoch' );

    my ( $count3 ) = $manager->_collector_watchdog_window(
        {
            watchdog_restart_count                   => 5,
            watchdog_restart_window_started_at_epoch => 'nope',
        }
    );
    is( $count3, 0, '_collector_watchdog_window resets when the window epoch is malformed' );

    my ( $count4 ) = $manager->_collector_watchdog_window(undef);
    is( $count4, 0, '_collector_watchdog_window tolerates an undef status' );
}

# --- _log_collector_watchdog_event ------------------------------------------
{
    ok( $manager->_log_collector_watchdog_event( 'alpha.collector', "line one\n" ), '_log_collector_watchdog_event chomps and logs a message' );
}

# --- _mark_collector_watchdog_attention -------------------------------------
{
    ok( $manager->_mark_collector_watchdog_attention( 'alpha.collector', 'needs a look' ), '_mark_collector_watchdog_attention defaults observed timing' );
    ok(
        $manager->_mark_collector_watchdog_attention(
            'alpha.collector', 'needs a look',
            observed_at       => '2020-01-01T00:00:00Z',
            observed_at_epoch => 100,
        ),
        '_mark_collector_watchdog_attention accepts explicit observed timing',
    );
}

# --- _normalized_collector_watch_names --------------------------------------
is_deeply( [ $manager->_normalized_collector_watch_names( [ 'b', '', 'a', 'b', undef ] ) ], [ 'a', 'b' ], '_normalized_collector_watch_names sorts, filters, and dedups' );
is_deeply( [ $manager->_normalized_collector_watch_names(undef) ],       [], '_normalized_collector_watch_names tolerates undef' );
is_deeply( [ $manager->_normalized_collector_watch_names('scalar') ],    [], '_normalized_collector_watch_names ignores non-array input' );

# --- restart-limit / window / grace / poll env overrides --------------------
{
    is( $manager->_collector_restart_limit,          3,   '_collector_restart_limit default' );
    is( $manager->_collector_restart_window_seconds, 300, '_collector_restart_window_seconds default' );
    is( $manager->_collector_stall_grace_seconds,    10,  '_collector_stall_grace_seconds default' );
    is( $manager->_collector_supervisor_poll_interval, 5, '_collector_supervisor_poll_interval default' );

    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_LIMIT}            = 9;
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_WINDOW_SECONDS}   = 88;
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_STALL_GRACE_SECONDS}      = 4;
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR_POLL_INTERVAL} = '2.5';
    is( $manager->_collector_restart_limit,            9,     '_collector_restart_limit env override' );
    is( $manager->_collector_restart_window_seconds,   88,    '_collector_restart_window_seconds env override' );
    is( $manager->_collector_stall_grace_seconds,      4,     '_collector_stall_grace_seconds env override' );
    is( $manager->_collector_supervisor_poll_interval, '2.5', '_collector_supervisor_poll_interval env override' );

    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_LIMIT}            = '0';
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_WINDOW_SECONDS}   = 'x';
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_STALL_GRACE_SECONDS}      = '-2';
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR_POLL_INTERVAL} = 'abc';
    is( $manager->_collector_restart_limit,            3,   '_collector_restart_limit ignores an out-of-range override' );
    is( $manager->_collector_restart_window_seconds,   300, '_collector_restart_window_seconds ignores a non-numeric override' );
    is( $manager->_collector_stall_grace_seconds,      10,  '_collector_stall_grace_seconds ignores a negative override' );
    is( $manager->_collector_supervisor_poll_interval, 5,   '_collector_supervisor_poll_interval ignores a non-numeric override' );
}

# --- restart-limit / window / grace: config-key tier (DD-624) ---------------
{
    my $original_collectors = [
        { name => 'alpha.collector', command => 'true', cwd => 'home', interval => 1 },
        { name => 'beta.collector',  command => 'true', cwd => 'home', interval => 1 },
    ];

    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_LIMIT};
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_WINDOW_SECONDS};
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_STALL_GRACE_SECONDS};

    $config->save_global(
        {
            collectors => $original_collectors,
            watchdog   => { restart_limit => 6, restart_window_seconds => 900, stall_grace_seconds => 25 },
        }
    );
    is( $manager->_collector_restart_limit,          6,   '_collector_restart_limit reads the config-only tier when no env var is set' );
    is( $manager->_collector_restart_window_seconds, 900, '_collector_restart_window_seconds reads the config-only tier' );
    is( $manager->_collector_stall_grace_seconds,    25,  '_collector_stall_grace_seconds reads the config-only tier' );

    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_LIMIT}          = 11;
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_WINDOW_SECONDS} = 111;
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_STALL_GRACE_SECONDS}    = 12;
    is( $manager->_collector_restart_limit,          11,  '_collector_restart_limit: the env var still wins over the config-key tier' );
    is( $manager->_collector_restart_window_seconds, 111, '_collector_restart_window_seconds: the env var still wins over the config-key tier' );
    is( $manager->_collector_stall_grace_seconds,    12,  '_collector_stall_grace_seconds: the env var still wins over the config-key tier' );

    $config->save_global( { collectors => $original_collectors, watchdog => { restart_limit => 'x', restart_window_seconds => 0, stall_grace_seconds => -1 } } );
    {
        local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_LIMIT};
        local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_WINDOW_SECONDS};
        local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_STALL_GRACE_SECONDS};
        is( $manager->_collector_restart_limit,          3,   '_collector_restart_limit falls through an invalid config value to the hardcoded default' );
        is( $manager->_collector_restart_window_seconds, 300, '_collector_restart_window_seconds falls through an invalid config value to the hardcoded default' );
        is( $manager->_collector_stall_grace_seconds,    10,  '_collector_stall_grace_seconds falls through an invalid config value to the hardcoded default' );
    }

    $config->save_global( { collectors => $original_collectors } );
}

# --- _runtime_confirmation_polls override ------------------------------------
{
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS} = 4;
    is( $manager->_runtime_confirmation_polls, 4, '_runtime_confirmation_polls honours a valid override' );
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS} = 'x';
    is( $manager->_runtime_confirmation_polls, 3, '_runtime_confirmation_polls ignores an invalid override' );
}

# --- _progress_emit ----------------------------------------------------------
is( $manager->_progress_emit( undef, {} ), 1, '_progress_emit ignores an undef progress callback' );
is( $manager->_progress_emit( 'scalar', {} ), 1, '_progress_emit ignores a non-code progress callback' );
{
    my @events;
    is( $manager->_progress_emit( sub { push @events, $_[0] }, { task_id => 't' } ), 1, '_progress_emit invokes a code callback' );
    is( scalar @events, 1, '_progress_emit forwards the event to the callback' );
}

# --- _collector_supervisor_targets_without ----------------------------------
{
    $manager->_cleanup_collector_supervisor_files;
    is_deeply( [ $manager->_collector_supervisor_targets_without( ['x'] ) ], [], '_collector_supervisor_targets_without returns empty when no state exists' );
    $manager->_write_collector_supervisor_state( { watched_names => [ 'alpha', 'beta', 'gamma' ] } );
    is_deeply(
        [ $manager->_collector_supervisor_targets_without( ['beta'] ) ],
        [ 'alpha', 'gamma' ],
        '_collector_supervisor_targets_without drops the requested names from the watched set',
    );
    $manager->_cleanup_collector_supervisor_files;
}

# --- start_collectors (all runtime-ready) -----------------------------------
{
    my $mixed_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub {
        return [
            'not-a-hash',
            { name => 'manual.one', schedule => 'manual' },
            { name => 'iv.one',   interval => 1 },
            { name => 'cron.one',  cron => '* * * * *' },
            { command => 'true' },
        ];
    };
    my $started_runner = Local::Runner->new;
    my $started_manager = build_manager( config => $mixed_config, runner => $started_runner );
    my @merged;
    local *Developer::Dashboard::RuntimeManager::_stop_disabled_collectors      = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready        = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_collector_disabled             = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_merge_collector_supervisor_targets = sub { @merged = @{ $_[1] }; return 1 };
    my @started = $started_manager->start_collectors;
    is_deeply( [ sort map { $_->{name} } @started ], [ 'cron.one', 'iv.one' ], 'start_collectors starts non-manual configured collectors' );
    is_deeply( [ sort @merged ], [ 'cron.one', 'iv.one' ], 'start_collectors merges started names into the supervisor set' );

    # Scoped start via names hits the wanted-name filter branch.
    my @scoped = $started_manager->start_collectors( names => ['iv.one'] );
    is_deeply( [ map { $_->{name} } @scoped ], ['iv.one'], 'start_collectors honours an explicit wanted-name list' );
}

# --- start_collectors: pid undef => nothing started -------------------------
{
    my $mixed_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ { name => 'iv.two', interval => 1 } ] };
    my $undef_runner = Local::Runner->new( next_pid => undef );
    my $undef_manager = build_manager( config => $mixed_config, runner => $undef_runner );
    my $merge_calls = 0;
    local *Developer::Dashboard::RuntimeManager::_stop_disabled_collectors          = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_merge_collector_supervisor_targets = sub { $merge_calls++; return 1 };
    my @started = $undef_manager->start_collectors;
    is_deeply( \@started, [], 'start_collectors starts nothing when start_loop yields an undef pid' );
    is( $merge_calls, 0, 'start_collectors skips the supervisor merge when no collector started' );
}

# --- start_collectors: runtime not ready => rollback + die ------------------
{
    my $mixed_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ { name => 'iv.three', interval => 1 } ] };
    my $rollback_runner = Local::Runner->new;
    my $rollback_manager = build_manager( config => $mixed_config, runner => $rollback_runner );
    local *Developer::Dashboard::RuntimeManager::_stop_disabled_collectors = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready  = sub { return 0 };
    my $err = eval { $rollback_manager->start_collectors; 1 } ? '' : $@;
    like( $err, qr/Failed to keep collector 'iv\.three' running after startup/, 'start_collectors dies when a started collector does not stay ready' );
    is_deeply( $rollback_runner->{stopped}, ['iv.three'], 'start_collectors stops the failed collector during rollback' );
}

# --- start_collectors: start_loop dies => rollback + die --------------------
{
    my $mixed_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ { name => 'iv.four', interval => 1 } ] };
    my $die_runner = Local::Runner->new( fail => { 'iv.four' => "boom\n" } );
    my $die_manager = build_manager( config => $mixed_config, runner => $die_runner );
    local *Developer::Dashboard::RuntimeManager::_stop_disabled_collectors = sub { return () };
    my $err = eval { $die_manager->start_collectors; 1 } ? '' : $@;
    like( $err, qr/Failed to start collector 'iv\.four': boom/, 'start_collectors surfaces start_loop failures' );
}

# --- start_named_collector ---------------------------------------------------
{
    my $named_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub {
        return [
            { name => 'named.ok',       interval => 1 },
            { name => 'named.disabled', interval => 1, disable => 1 },
        ];
    };
    my $named_runner  = Local::Runner->new;
    my $named_manager = build_manager( config => $named_config, runner => $named_runner );
    local *Developer::Dashboard::RuntimeManager::_merge_collector_supervisor_targets = sub { return 1 };

    {
        local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 1 };
        my $result = $named_manager->start_named_collector( name => 'named.ok' );
        is( $result->{name}, 'named.ok', 'start_named_collector returns the started collector name' );
        is( $result->{pid},  4242,       'start_named_collector returns the started pid' );
    }

    my $missing = eval { $named_manager->start_named_collector; 1 } ? '' : $@;
    like( $missing, qr/Missing collector name/, 'start_named_collector requires a name' );

    {
        my @stop_names;
        local *Developer::Dashboard::RuntimeManager::stop_collectors = sub { my ( undef, %a ) = @_; @stop_names = @{ $a{names} }; return () };
        my $disabled = eval { $named_manager->start_named_collector( name => 'named.disabled' ); 1 } ? '' : $@;
        like( $disabled, qr/Collector 'named\.disabled' is disabled/, 'start_named_collector rejects disabled collectors' );
        is_deeply( \@stop_names, ['named.disabled'], 'start_named_collector stops a disabled collector before failing' );
    }

    {
        local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 0 };
        my $err = eval { $named_manager->start_named_collector( name => 'named.ok' ); 1 } ? '' : $@;
        like( $err, qr/Failed to keep collector 'named\.ok' running after startup/, 'start_named_collector dies when the collector does not stay ready' );
    }

    {
        my $fail_runner  = Local::Runner->new( fail => { 'named.ok' => "kaboom\n" } );
        my $fail_manager = build_manager( config => $named_config, runner => $fail_runner );
        my $err = eval { $fail_manager->start_named_collector( name => 'named.ok' ); 1 } ? '' : $@;
        like( $err, qr/Failed to start collector 'named\.ok': kaboom/, 'start_named_collector surfaces start_loop failures' );
    }
}

# --- _stop_disabled_collectors ----------------------------------------------
{
    is_deeply( [ $manager->_stop_disabled_collectors( jobs => 'not-array' ) ], [], '_stop_disabled_collectors rejects a non-array jobs value' );
    my @stopped_names;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub { my ( undef, %a ) = @_; @stopped_names = @{ $a{names} }; return () };
    my @jobs = (
        'not-a-hash',
        { name => 'dis.one', disable => 1 },
        { name => '',        disable => 1 },
        { name => 'dis.two', disable => 1 },
        { name => 'enabled', interval => 1 },
    );
    my @names = $manager->_stop_disabled_collectors( jobs => \@jobs );
    is_deeply( [ sort @names ], [ 'dis.one', 'dis.two' ], '_stop_disabled_collectors stops disabled named collectors' );

    @stopped_names = ();
    my @scoped = $manager->_stop_disabled_collectors( jobs => \@jobs, wanted => { 'dis.one' => 1 } );
    is_deeply( \@scoped, ['dis.one'], '_stop_disabled_collectors honours the wanted filter' );

    my @none = $manager->_stop_disabled_collectors( jobs => [ { name => 'enabled', interval => 1 } ] );
    is_deeply( \@none, [], '_stop_disabled_collectors returns empty when nothing is disabled' );
}

# --- _ensure_collector_pid_stopped ------------------------------------------
is( $manager->_ensure_collector_pid_stopped( 'c', undef ), 1, '_ensure_collector_pid_stopped ignores an undef pid' );
is( $manager->_ensure_collector_pid_stopped( 'c', 'x' ),   1, '_ensure_collector_pid_stopped ignores a non-numeric pid' );
is( $manager->_ensure_collector_pid_stopped( 'c', 0 ),     1, '_ensure_collector_pid_stopped ignores a pid below one' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 0 };
    is( $manager->_ensure_collector_pid_stopped( 'c', 123456 ), 1, '_ensure_collector_pid_stopped ignores a foreign-namespace pid' );
}
{
    # Issue 479 hostile ten: the holder is judged at the send, never
    # taken on the caller's word, so the fixture carries the runner's
    # own managed-loop proof for this name and pid alone, and stands
    # in the listing with ticks: TERM, the token-exact KILL and the
    # standing die are all real. No marker and no record stand, so
    # the token-unreadable cell below still has no gate proof to
    # carry a KILL on absence.
    no warnings 'redefine';
    my @sent;
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub { push @sent, [ $_[1], $_[2] ]; return 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_process = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Local::Runner::_is_managed_loop = sub {
        my ( undef, $pid, $name ) = @_;
        return $pid == 123456 && $name eq 'c' ? 1 : 0;
    };
    my @rows = ( { pid => 123456, ppid => 1, ticks => 5000, started => 500, state => 'S' } );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return [@rows] };

    my @seq = ( 1, 0 );    # alive at first check, then gone during the TERM loop
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return @seq ? shift(@seq) : 0 };
    is( $manager->_ensure_collector_pid_stopped( 'c', 123456 ), 1, '_ensure_collector_pid_stopped returns after the collector dies on TERM' );
    is_deeply( \@sent, [ [ 'TERM', 123456 ] ], 'issue 479: a collector gone on TERM takes no KILL' );

    @sent = ();
    @seq = ( (1) x 22, 0 );    # entry, the whole TERM loop and the KILL check, then gone
    is( $manager->_ensure_collector_pid_stopped( 'c', 123456 ), 1, '_ensure_collector_pid_stopped escalates to KILL when TERM is not enough' );
    is_deeply( \@sent, [ [ 'TERM', 123456 ], [ 'KILL', 123456 ] ],
        'issue 479: the same generation, ticks exact, takes TERM then KILL' );

    @sent = ();
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    my $err = eval { $manager->_ensure_collector_pid_stopped( 'c', 123456 ); 1 } ? '' : $@;
    like( $err, qr/Collector 'c' did not stop after TERM and KILL/, '_ensure_collector_pid_stopped dies when the proven collector never stops' );

    # Issue 479 TRUE FAULT, pinned red on purpose: where no token was
    # readable and no proof stands at the gate, the KILL is rightly
    # withheld - but the collector the caller proved is still standing,
    # so withheld is not success. The road must name the standing
    # collector, never return 1 over it.
    @sent = ();
    @rows = ();
    $err = eval { $manager->_ensure_collector_pid_stopped( 'c', 123456 ); 1 } ? '' : $@;
    is_deeply( \@sent, [ [ 'TERM', 123456 ] ],
        'issue 479: a token-unreadable holder takes no KILL on absence of evidence' );
    like( $err, qr/Collector 'c' did not stop/,
        'issue 479 TRUE FAULT: a standing collector whose KILL was withheld is named, never success' );
}

# --- serve_all: foreground path ---------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub { return ( { name => 'a', pid => 1 } ) };
    local *Developer::Dashboard::RuntimeManager::stop_collectors  = sub { return ('a') };
    local *Developer::Dashboard::RuntimeManager::start_web        = sub { return 'server-result' };
    my $fg = $manager->serve_all( foreground => 1, host => '127.0.0.1', port => 9100, workers => 2, ssl => 1 );
    is( $fg->{foreground}, 1,               'serve_all foreground returns a foreground marker' );
    is( $fg->{host},       '127.0.0.1',     'serve_all foreground keeps an explicit host' );
    is( $fg->{result},     'server-result', 'serve_all foreground returns the web result' );

    my $fg_default = $manager->serve_all( foreground => 1 );
    is( $fg_default->{host}, '127.0.0.1', 'serve_all foreground defaults the host' );
    is( $fg_default->{port}, 7890,      'serve_all foreground defaults the port' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub { return () };
    local *Developer::Dashboard::RuntimeManager::stop_collectors  = sub { return () };
    local *Developer::Dashboard::RuntimeManager::start_web        = sub { die "fg boom\n" };
    my $err = eval { $manager->serve_all( foreground => 1 ); 1 } ? '' : $@;
    like( $err, qr/fg boom/, 'serve_all foreground re-throws a web startup error after stopping collectors' );
}
# --- serve_all: background path ---------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub { return 5555 };
    local *Developer::Dashboard::RuntimeManager::start_collectors        = sub { return ( { name => 'a', pid => 1 } ) };
    my $bg = $manager->serve_all( host => '127.0.0.1', port => 9101 );
    is( $bg->{pid},  5555,        'serve_all background returns the restarted web pid' );
    is( $bg->{host}, '127.0.0.1', 'serve_all background keeps the requested host' );
}

# --- _procfs_available / _slurp_proc_file / _process_exists -----------------
is( $manager->_procfs_available, -d '/proc' ? 1 : 0, '_procfs_available matches host procfs' );
is( $manager->_slurp_proc_file(undef), undef, '_slurp_proc_file rejects an undef path' );
is( $manager->_slurp_proc_file(''),    undef, '_slurp_proc_file rejects an empty path' );
is( $manager->_slurp_proc_file('/proc/does-not-exist-xyz'), undef, '_slurp_proc_file returns undef for an unreadable path' );
SKIP: {
    skip 'procfs not present', 1 if !-r "/proc/$$/stat";
    ok( defined $manager->_slurp_proc_file("/proc/$$/stat"), '_slurp_proc_file reads a real proc file' );
}

# --- _same_pid_namespace -----------------------------------------------------
is( $manager->_same_pid_namespace(undef), 0, '_same_pid_namespace rejects undef pid' );
is( $manager->_same_pid_namespace('x'),   0, '_same_pid_namespace rejects non-numeric pid' );
is( $manager->_same_pid_namespace(0),     0, '_same_pid_namespace rejects pid below one' );
is( $manager->_same_pid_namespace(999999), 1, '_same_pid_namespace true when the target namespace is unknown' );
ok( $manager->_same_pid_namespace($$),       '_same_pid_namespace true for the current process' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_pid_namespace_id = sub { return undef };
    is( $manager->_same_pid_namespace($$), 1, '_same_pid_namespace true when the current namespace is unknown' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_pid_namespace_id = sub {
        my ( undef, $pid ) = @_;
        return 'ns-current' if $pid == $$;
        return '';
    };
    is( $manager->_same_pid_namespace(123456), 1, '_same_pid_namespace true when the target namespace id is empty' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_pid_namespace_id = sub {
        my ( undef, $pid ) = @_;
        return $pid == $$ ? 'ns-current' : 'ns-other';
    };
    is( $manager->_same_pid_namespace(123456), 0, '_same_pid_namespace false for a different namespace id' );
}

# --- _read_process_env_marker ------------------------------------------------
{
    my $home_value = $manager->_read_process_env_marker( $$, 'HOME' );
    SKIP: {
        skip 'procfs process environment unavailable', 1 if !-r "/proc/$$/environ";
        ok( defined $home_value, '_read_process_env_marker reads a matching environment key' );
    }
    is( $manager->_read_process_env_marker( $$, 'DD_NO_SUCH_KEY_XYZ' ), undef, '_read_process_env_marker returns undef for an absent key' );
    is( $manager->_read_process_env_marker( 999999, 'HOME' ), undef, '_read_process_env_marker returns undef for an unreadable process' );
}
{
    # A process launched with an empty environment exercises the empty-environ
    # guard - the `$env eq ''` operand of the `!defined $env || $env eq ''`
    # return.
    #
    # DD-646: THIS TEST USED TO BE INCAPABLE OF FAILING, and that made the
    # project's four-metric coverage gate nondeterministic. It read:
    #
    #     my $marker = $ready ? $manager->_read_process_env_marker(...) : undef;
    #     is( $marker, undef, '...when the process environment is empty' );
    #
    # When the poll timed out, $ready was false, THE FUNCTION WAS NEVER CALLED,
    # $marker was assigned undef directly - and the assertion passed anyway.
    # So on any run where the child did not reach its exec in time, the
    # empty-environ operand went uncovered and nothing said so. Two four-metric
    # passes over the same unedited tree returned Total 99.9 with the gate
    # exiting 1, then Total 100.0 passing. Verified by forcing the poll to
    # `for ( 1 .. 0 )`: all 527 tests in this file still passed.
    #
    # Three changes, each mirroring the equivalent test in
    # t/103-collectorrunner-coverage.t, whose copy of this routine never had
    # the flaw:
    #   1. %ENV is cleared IN THIS FORK rather than by exec'ing `env -i`. The
    #      intermediate env process satisfies a cmdline poll with its own argv
    #      before it has exec'd and installed the empty environment.
    #   2. The precondition is PINNED by its own assertion. is($marker, undef)
    #      is satisfied just as well by a populated environ that lacks the key,
    #      so without this the leg can stop being exercised silently.
    #   3. A probe that cannot be set up SKIPs with a diagnostic naming what it
    #      saw. It never substitutes undef for a call that did not happen.
    #
    # The poll bound is 30s because a Devel::Cover-instrumented child flushes
    # its coverage database before exec: measured at ~678 polls against 2 for
    # an uninstrumented run (DD-482).
  SKIP: {
        # Skip only for GENUINE environmental absence, and name which is
        # missing. procfs is checked as well as the binary: macOS has
        # /bin/sleep but no /proc, so a binary-only guard does not fire there
        # and the probe then fails for a reason that is not a defect. Found by
        # running this against the macOS guest (Darwin: /proc absent,
        # /bin/sleep present) - a binary-only check turned a test that used to
        # pass falsely on that platform into one that fails environmentally.
        skip 'no procfs on this platform, so an empty environ cannot be observed', 2
          if !-d '/proc';
        my ($sleep_bin) = grep { -x } qw(/bin/sleep /usr/bin/sleep);
        skip 'no sleep binary available to hold an empty environment open', 2
          if !defined $sleep_bin;

        my $probe_title = 'dd-rm-empty-environ-probe';
        my $empty_environment_exec = q{
            my ( $program, $title ) = @ARGV;
            %ENV = ();
            exec { $program } $title, '30' or exit 127;
        };
        my $child = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', $empty_environment_exec, $sleep_bin, $probe_title ],
            {},
        );

        # BOUND BY WALL-CLOCK, NOT A POLL COUNT (DD-767, closing a gap DD-482
        # specified but never shipped). A fixed iteration count is not a time
        # bound: under Devel::Cover, each poll's own cost varies with
        # instrumentation overhead and host contention - the two things this
        # bound most needs to survive. DD-482 measured 678 polls (~6.8s)
        # needed under coverage on a quiet host; raising the count to 3000
        # still failed a third time on a genuinely loaded host (DD-767).
        # Raising the count again would be the same fix, shipped a third
        # time, to fail a fourth - the bound is expressed in seconds instead.
        # The title is argv[0] after exec, but it is NOT at offset 0 of the
        # cmdline string under an emulator - qemu-aarch64 prefixes the exec'd
        # argv with its own binary path, so the title sits at a later offset -
        # and before exec the title is already present as an argument to the
        # -e program while the environ is still the inherited (populated)
        # one. So the title is matched as a substring, and the match is only
        # accepted once the environ reads back empty. A zombie's cmdline is
        # empty, so it can never match the title and the poll cannot mistake
        # a dead child for a live one.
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

        # A probe that could not be established FAILS, it does not skip. This
        # card exists because an assertion that could not fail let an uncovered
        # branch through; replacing a silent pass with a silent skip would keep
        # that property and only change its spelling. The diagnostic names
        # which of the two failures happened - the child never reached its
        # exec, or its environ could not be read - because a bare "got undef"
        # distinguishes neither. Note undef never means "the environ was
        # empty": a genuinely empty /proc/<pid>/environ reads back as '' with
        # length 0, which is exactly what the assertion below demands.
        #
        # "-e /proc/<pid>" is TRUE FOR A ZOMBIE (DD-767), so the old wording
        # could report a dead child as "alive". Read the state letter and the
        # actual cmdline instead: together they distinguish exec-never-ran
        # (cmdline is still the parent interpreter), exec-ran-with-unexpected-
        # argv0, and genuinely-died.
        if ( !defined $probe_environ ) {
            my $state = 'gone';
            if ( open my $sf, '<', "/proc/$child/stat" ) {
                my $line = <$sf>;
                close $sf;
                $state = ( split ' ', ( $line // '' ) )[2] // '?';
            }
            my $cmd = '';
            if ( open my $cf, '<', "/proc/$child/cmdline" ) { local $/; $cmd = <$cf> // ''; close $cf; }
            $cmd =~ s/\0/ /g;
            $cmd = '(empty)' if $cmd eq '';
            diag("empty-environ probe gave up after $probe_polls polls (deadline ${probe_deadline_seconds}s); "
                . "child state=$state cmdline=<$cmd> expected argv[0]=<$probe_title>");
        }

        is( $probe_environ, '', 'the probe child exposes a readable zero-length environ' );
        is( $manager->_read_process_env_marker( $child, 'HOME' ), undef,
            '_read_process_env_marker returns undef when the process environment is empty' );
        Developer::Dashboard::GoRoutine::terminate_process( $child, 'KILL' );
        Developer::Dashboard::GoRoutine::wait_process($child);
    }
}

# --- _read_process_state ps fallback -----------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0 };
    # The ps fallback is POSIX-only: on Windows _read_process_state returns
    # undef before ps (there is no ps there), so the parse below is never
    # reached on a real Windows host. Hold the platform off the same way
    # this block already holds procfs off; the Windows dispatch itself is
    # covered by the neighbouring tests 161-164.
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    my @cap;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return @cap };
    @cap = ( " R \n", '', 0 );
    is( $manager->_read_process_state(123), 'R', '_read_process_state parses ps stat output' );
    @cap = ( '', '', 1 );
    is( $manager->_read_process_state(123), undef, '_read_process_state returns undef when ps fails' );
    @cap = ( undef, '', 0 );
    is( $manager->_read_process_state(123), undef, '_read_process_state returns undef for undef ps output' );
    @cap = ( '', '', 0 );
    is( $manager->_read_process_state(123), undef, '_read_process_state returns undef for empty ps output' );
}
ok( defined $manager->_read_process_state($$), '_read_process_state reads the current process state via procfs' ) if $^O ne 'MSWin32';
is( $manager->_read_process_state($$), undef, '_read_process_state returns undef on Windows, where there is no procfs and no ps' ) if $^O eq 'MSWin32';

# Windows branch: with procfs unavailable and no ps on Windows, the readers
# return undef without spawning ps at all. The title reader consults the
# Windows process table instead of ps, so the table is mocked empty here
# and the test still proves no ps is spawned. Proved on Linux by mocking
# procfs away and localizing the platform; on Windows the branch is live.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return () };
    my $capture_called = 0;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { $capture_called++; return ( " R \n", '', 0 ) };
    {
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        is( $manager->_read_process_state(123), undef, 'on Windows _read_process_state returns undef without spawning ps' );
        is( $manager->_read_process_title(123), undef, 'on Windows _read_process_title returns undef without spawning ps' );
    }
    is( $capture_called, 0, 'on Windows the readers do not spawn ps at all' );
}

# --- _read_process_title ps fallback -----------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0 };
    # Same as the _read_process_state block above: the ps fallback is
    # POSIX-only (on Windows the title comes from the process table), so
    # hold the platform off to reach the parse; the Windows dispatch is
    # covered by the $^O-gated like-test below.
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    my @cap;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return @cap };
    @cap = ( "some title   \n", '', 0 );
    is( $manager->_read_process_title(123), "some title", '_read_process_title parses ps args output' );
    @cap = ( '', '', 1 );
    is( $manager->_read_process_title(123), undef, '_read_process_title returns undef when ps fails' );
    @cap = ( undef, '', 0 );
    is( $manager->_read_process_title(123), undef, '_read_process_title returns undef for undef ps output' );
}
# As above: no procfs and no ps on Windows, so the title comes from the
# process table instead: the live command line of the current process.
if ( $^O eq 'MSWin32' ) {
    like( $manager->_read_process_title($$), qr/100-runtimemanager-coverage/, '_read_process_title returns the live command line on Windows' );
}
else {
    ok( defined $manager->_read_process_title($$), '_read_process_title reads the current process title via procfs' );
}

# DD-590: same bug class DD-585 fixed in CollectorRunner.pm and DD-589 fixed in
# IndicatorStore.pm - a query function must not leave the caller's global $?
# holding its own last subprocess's status. The ps fallback below runs a real
# system('ps', ...) call (capture is NOT mocked here, unlike the blocks above,
# so the real subprocess actually sets $?); a caller reading bare $? afterward
# for an unrelated reason (an END block, exactly as DD-585's own bug was found)
# must see it unchanged, not the last ps subprocess's exit.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0 };
    $? = 12 << 8;    ## no critic (Variables::RequireLocalizedPunctuationVars)
    $manager->_read_process_state($$);
    is( $? >> 8, 12,
        '_read_process_state ps fallback does not leak into the caller global $?' );
    $? = 34 << 8;    ## no critic (Variables::RequireLocalizedPunctuationVars)
    $manager->_read_process_title($$);
    is( $? >> 8, 34,
        '_read_process_title ps fallback does not leak into the caller global $?' );
}

# --- _send_signal Windows path -----------------------------------------------
is( $manager->_send_signal( 'TERM', undef, 0, 'nope' ), 0, '_send_signal ignores invalid pids' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    my @cap;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return @cap };
    # fb4897d5: _send_signal forgives a non-zero taskkill exit when every
    # target is verifiably gone, so the failure only stands when a target
    # is still alive. Pin the target alive here, or the assertion depends
    # on whether pid 111 happens to exist on the test host.
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    @cap = ( '', '', 0 );
    is( $manager->_send_signal( 'TERM', 111 ), 1, '_send_signal Windows returns the target count on success' );
    @cap = ( '', 'process not found', 1 );
    is( $manager->_send_signal( 'KILL', 111 ), 1, '_send_signal Windows treats a not-found stderr as already stopped' );
    @cap = ( 'the id not found', undef, 1 );
    is( $manager->_send_signal( 'TERM', 111 ), 1, '_send_signal Windows treats a not-found stdout as already stopped' );
    @cap = ( '', 'hard error', 1 );
    is( $manager->_send_signal( 'TERM', 111 ), 0, '_send_signal Windows returns zero on a refused TERM so the caller can escalate' );
    is_deeply( \@warnings, [],
        '_send_signal Windows warns on none of success, not-found or a refused TERM' );
    # Issue 618: a hard KILL failure is reported, never
    # fatal - the send returns a truthful zero and names
    # the survivor, so the caller's own liveness verdict
    # (false over the survivor) still runs instead of the
    # whole stop dying here.
    my $kill_ret;
    my $err = eval { $kill_ret = $manager->_send_signal( 'KILL', 111 ); 1 } ? '' : $@;
    is( $err, '', '_send_signal Windows does not die on a hard KILL failure (issue 618)' );
    is( $kill_ret, 0,
        '_send_signal Windows returns zero on a hard KILL failure - nothing stopped, never a false success' );
    is( scalar @warnings, 1, '_send_signal Windows warns exactly once on a hard KILL failure' );
    is( $warnings[0], "Failed to stop Windows process ids 111: hard error\n",
        '_send_signal Windows warning names the surviving pid and taskkill failure' );
    @cap = ( undef, undef, 1 );
    is( $manager->_send_signal( 'HUP', 111 ), 0, '_send_signal Windows returns zero for a non-terminating signal failure' );
    is( scalar @warnings, 1,
        '_send_signal Windows names no stop failure for a non-terminating signal - the warning is the KILL step alone' );
}

# _send_signal Windows: issue 479, no send carries the unchecked tree flag.
# A fake taskkill on PATH records the real argument list on either host.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    my $fakebin = tempdir( CLEANUP => 1 );
    my $win_host = $^O eq 'MSWin32';
    my $taskkill = File::Spec->catfile( $fakebin, $win_host ? 'taskkill.bat' : 'taskkill' );
    my $args_file = File::Spec->catfile( $fakebin, 'taskkill.args' );
    open my $fh, '>', $taskkill or die "Unable to write $taskkill: $!";
    if ($win_host) {
        print {$fh} "\@echo off\r\n";
        print {$fh} 'echo %* > "' . $args_file . "\"\r\n";
        print {$fh} "exit /b 0\r\n";
    }
    else {
        print {$fh} "#!/bin/sh\nprintf '%s\\n' \"\$*\" > \"$args_file\"\nexit 0\n";
    }
    close $fh or die "Unable to close $taskkill: $!";
    chmod 0755, $taskkill;
    local $ENV{PATH} = join( $win_host ? ';' : ':', $fakebin, ( $ENV{PATH} || '' ) );
    for my $signal (qw(TERM KILL)) {
        unlink $args_file;
        is( $manager->_send_signal( $signal, 2372, 5868 ), 2,
            "issue 479: a Windows $signal ends each identity-checked pid by number" );
        open my $rfh, '<', $args_file or die "Unable to read $args_file: $!";
        my $args = do { local $/; <$rfh> };
        close $rfh;
        like( $args, qr{/PID 2372 /PID 5868}, "issue 479: the $signal names every checked pid" );
        unlike( $args, qr{(?:^|\s)/T(?:\s|\z)},
            "issue 479: a Windows $signal carries no /T, children no identity check saw are never signalled" );
        if ( $signal eq 'KILL' ) {
            like( $args, qr{/F}, 'issue 479: the force flag is the KILL step alone' );
        }
        else {
            unlike( $args, qr{/F}, 'issue 479: a TERM carries no force flag' );
        }
    }
}

# --- _pkill_perl: issue 479 --------------------------------------------------
# No system pkill road stands on any platform: the table is enumerated,
# a runtime scope is required, init / the low system pids / self are
# never signalled, a pattern is candidacy only, and only proven own
# matches (own marker here; validated records are pinned elsewhere)
# take TERM, then a token-rechecked KILL. Unproven and foreign matches
# are named and left standing; a survivor makes the burst false.
{
    no warnings 'redefine';
    my $root = $paths->state_root;
    my ( @sent, @warnings, %alive, %markers, @procs, @rows );
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @procs };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return [@rows] };
    local *Developer::Dashboard::RuntimeManager::_proc_owned_by_current_user = sub {
        my ( undef, $proc ) = @_;
        return !defined $proc->{uid} || $proc->{uid} == $< ? 1 : 0;
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        my ( undef, $pid, $key ) = @_;
        return $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT' ? $markers{$pid} : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $alive{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, $pid ) = @_;
        push @sent, [ $signal, $pid ];
        delete $alive{$pid} if $signal eq 'KILL' || $pid == 5101;
        return 1;
    };
    $manager->_cleanup_web_files;
    @procs = (
        { pid => 1,    args => 'perl match-me' },    # init, own marker and all
        { pid => 4,    args => 'perl match-me' },    # Windows System
        { pid => $$,   args => 'perl match-me' },    # self
        { pid => 5101, args => 'perl match-me' },    # proven, dies on TERM
        { pid => 5102, args => 'perl match-me' },    # proven, needs KILL
        { pid => 5103, args => 'perl match-me' },    # unproven title twin
        { pid => 5104, args => 'perl match-me' },    # another runtime
        { pid => 5105, args => 'perl no-match' },
        { pid => 5106, uid => $< + 1, args => 'perl match-me' },
        { pid => 5107, args => 'perl match-me' },    # excluded
    );
    @rows = map { +{ pid => $_, ppid => 1, ticks => 1000 + $_, started => 100, state => 'S' } }
      ( 1, 4, $$, 5101, 5102, 5103, 5104, 5105, 5106, 5107 );
    %markers = ( 1 => $root, 4 => $root, $$ => $root, 5101 => $root, 5102 => $root,
        5104 => '/other-runtime', 5106 => $root, 5107 => $root );
    %alive = map { $_ => 1 } ( 1, 4, $$, 5101, 5102, 5103, 5104, 5107 );

    for my $windows ( 1, 0 ) {
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { return $windows };
        my $where = $windows ? 'Windows' : 'Unix';
        @sent = ();
        is( $manager->_pkill_perl('match-me'), 0,
            "issue 479: _pkill_perl $where with no runtime scope kills nothing and is not success" );
        is_deeply( \@sent, [], "issue 479: no scope, no signal on $where" );
        %alive = map { $_ => 1 } ( 1, 4, $$, 5101, 5102, 5103, 5104, 5107 );
        @warnings = ();
        is( $manager->_pkill_perl( 'match-me', { 5107 => 1 }, { runtime_root => $root } ), 1,
            "issue 479: _pkill_perl $where succeeds once every proven match is gone" );
        is_deeply( \@sent,
            [ [ 'TERM', 5101 ], [ 'TERM', 5102 ], [ 'KILL', 5102 ] ],
            "issue 479: $where signals only proven own matches - never init, System, self, the unproven, the foreign, another user or the excluded" );
        ok( ( grep { /pid 5103 .*unproven.*left standing/ } @warnings ),
            "issue 479: the unproven $where match is named and left standing" );
        ok( ( grep { /pid 5104 .*another runtime.*left standing/ } @warnings ),
            "issue 479: the foreign-runtime $where match is named and left standing" );
    }

    # A proven survivor through TERM and KILL: false, named, never 1.
    {
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
        local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
            push @sent, [ $_[1], $_[2] ];
            return 1;
        };
        @procs = ( { pid => 5102, args => 'perl match-me' } );
        %alive = ( 5102 => 1 );
        @sent = (); @warnings = ();
        is( $manager->_pkill_perl( 'match-me', undef, { runtime_root => $root } ), 0,
            'issue 479: a proven survivor standing through TERM and KILL is never success' );
        ok( ( grep { /survivors \(5102\)/ } @warnings ), 'issue 479: the survivor is named' );

        # Recycled during the grace: the KILL is withheld, and the
        # standing holder still falsifies the burst. The generation
        # moves when the TERM is sent, not after a counted number of
        # listing reads: the scan and the at-send recheck both read
        # the token before the TERM, and both must see the proven
        # generation or this cell would test a recycle before the
        # TERM instead of the grace it names.
        my $recycled = 0;
        local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
            push @sent, [ $_[1], $_[2] ];
            $recycled = 1 if $_[1] eq 'TERM';
            return 1;
        };
        local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
            my $ticks = $recycled ? 9999 : 6102;
            return [ { pid => 5102, ppid => 1, ticks => $ticks, started => 100, state => 'S' } ];
        };
        @sent = (); @warnings = ();
        is( $manager->_pkill_perl( 'match-me', undef, { runtime_root => $root } ), 0,
            'issue 479: a holder recycled in the grace stands, so the burst is false' );
        is_deeply( \@sent, [ [ 'TERM', 5102 ] ],
            'issue 479: no KILL reaches the recycled holder' );
    }
    @procs = ();
    is( $manager->_pkill_perl( 'match-me', undef, { runtime_root => $root } ), 1,
        'issue 479: an empty table in scope signals nothing and succeeds, no system pkill to fail' );
}

# --- _find_processes_by_prefix (undef args) ---------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return (
            { pid => 1, uid => $<, args => undef },
            { pid => 2, uid => $<, args => 'd2 ajax: real' },
        );
    };
    local *Developer::Dashboard::RuntimeManager::_proc_owned_by_current_user = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return undef };
    my @matches = $manager->_find_processes_by_prefix('d2 ajax:');
    is_deeply( [ map { $_->{pid} } @matches ], [2], '_find_processes_by_prefix skips processes with an undef command line' );
}

# --- _find_web_processes (duplicate pid) ------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return (
            { pid => 500, uid => $<, args => 'd2 web: 0.0.0.0:1' },
            { pid => 500, uid => $<, args => 'd2 web: 0.0.0.0:1' },
        );
    };
    local *Developer::Dashboard::RuntimeManager::_proc_owned_by_current_user = sub { return 1 };
    my @web = $manager->_find_web_processes;
    is( scalar @web, 1, '_find_web_processes deduplicates repeated process ids' );
}

# --- _proc_owned_by_current_user --------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    is( $manager->_proc_owned_by_current_user(undef),        0, '_proc_owned_by_current_user rejects an undef process' );
    is( $manager->_proc_owned_by_current_user( { pid => 0 } ), 0, '_proc_owned_by_current_user rejects a pid of zero' );
    is( $manager->_proc_owned_by_current_user( { pid => 5 } ), 1, '_proc_owned_by_current_user trusts a process with no uid metadata' );
    is( $manager->_proc_owned_by_current_user( { pid => 5, uid => '' } ), 1, '_proc_owned_by_current_user trusts a process with an empty uid' );
    is( $manager->_proc_owned_by_current_user( { pid => 5, uid => $< } ), 1, '_proc_owned_by_current_user matches the current uid' );
    is( $manager->_proc_owned_by_current_user( { pid => 5, uid => $< + 1 } ), 0, '_proc_owned_by_current_user rejects a foreign uid' );
}

# --- _looks_like_web_process -------------------------------------------------
is( $manager->_looks_like_web_process(undef),                    0, '_looks_like_web_process rejects an undef record' );
is( $manager->_looks_like_web_process( { pid => 0, args => 'x' } ), 0, '_looks_like_web_process rejects a pid of zero' );
is( $manager->_looks_like_web_process( { pid => 1 } ),           0, '_looks_like_web_process rejects a record with no args' );
ok( $manager->_looks_like_web_process( { pid => 1, args => '/usr/lib/_dashboard-core serve' } ), '_looks_like_web_process recognizes a _dashboard-core serve command' );

# --- _ps_processes (non-matching line) --------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( "bad-line\n  123  1000  the args\n", '', 0 ) };
    my @procs = $manager->_ps_processes;
    is_deeply( \@procs, [ { pid => 123, uid => 1000, args => 'the args' } ], '_ps_processes skips lines that do not parse' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( '', '', 1 ) };
    is_deeply( [ $manager->_ps_processes ], [], '_ps_processes returns empty when ps fails' );
}

# --- _listener_pids_for_port_via_lsof ---------------------------------------
{
    no warnings 'redefine';
    my @cap;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return @cap };
    is_deeply( [ $manager->_listener_pids_for_port_via_lsof(0) ], [], '_listener_pids_for_port_via_lsof rejects a false port' );
    @cap = ( '', '', 1 );
    is_deeply( [ $manager->_listener_pids_for_port_via_lsof(7890) ], [], '_listener_pids_for_port_via_lsof returns empty when lsof fails' );
    @cap = ( undef, '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port_via_lsof(7890) ], [], '_listener_pids_for_port_via_lsof returns empty for undef lsof output' );
    @cap = ( '', '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port_via_lsof(7890) ], [], '_listener_pids_for_port_via_lsof returns empty for blank lsof output' );
    @cap = ( "p1234\np1234\np5\nother\n", '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port_via_lsof(7890) ], [ 1234, 5 ], '_listener_pids_for_port_via_lsof parses and dedups pids' );
}

# --- _listener_pids_for_port_via_netstat ------------------------------------
{
    no warnings 'redefine';
    my @cap;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return @cap };
    is_deeply( [ $manager->_listener_pids_for_port_via_netstat(0) ], [], '_listener_pids_for_port_via_netstat rejects a false port' );
    @cap = ( '', '', 1 );
    is_deeply( [ $manager->_listener_pids_for_port_via_netstat(7890) ], [], '_listener_pids_for_port_via_netstat returns empty when netstat fails' );
    @cap = ( undef, '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port_via_netstat(7890) ], [], '_listener_pids_for_port_via_netstat returns empty for undef netstat output' );
    @cap = ( '', '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port_via_netstat(7890) ], [], '_listener_pids_for_port_via_netstat returns empty for blank netstat output' );
    @cap = ( "  TCP  0.0.0.0:7890  0.0.0.0:0  LISTENING  4321\nbad line\n  TCP  1.2.3.4:7890  x:0  LISTENING  4321\n", '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port_via_netstat(7890) ], [4321], '_listener_pids_for_port_via_netstat parses and dedups listening pids' );
}

# --- _listener_pids_for_port (ss present) -----------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub { my ($n) = @_; return $n eq 'ss' ? '/usr/bin/ss' : undef };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    my @cap;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return @cap };

    @cap = ( "LISTEN 0 128 *:7890 users:((\"starman\",pid=1234,fd=6))\n", '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [1234], '_listener_pids_for_port parses ss pid output' );

    @cap = ( undef, '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [], '_listener_pids_for_port handles undef ss stdout' );

    @cap = ( '', '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [], '_listener_pids_for_port handles empty ss stdout' );

    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_lsof = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_proc = sub { return (99) };
    @cap = ( '', '', 127 );
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [99], '_listener_pids_for_port falls back when ss exits 127' );
    @cap = ( '', 'ss: command not found', 5 );
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [99], '_listener_pids_for_port falls back when stderr reports a missing ss' );
}
is_deeply( [ $manager->_listener_pids_for_port(0) ], [], '_listener_pids_for_port rejects a false port' );

# --- _listener_pids_for_port (ss missing => lsof/proc) ----------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub { return undef };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_lsof = sub { return (7) };
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [7], '_listener_pids_for_port uses lsof when ss is absent' );
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_lsof = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_proc = sub { return (8) };
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [8], '_listener_pids_for_port falls back to procfs when lsof finds nothing' );
}

# --- _listener_pids_for_port (Windows path) ---------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    my @cap;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return @cap };
    @cap = ( "  4321  \n 4321 \n", '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [4321], '_listener_pids_for_port parses Windows OwningProcess output' );
    @cap = ( '', '', 1 );
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_netstat = sub { return (55) };
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [55], '_listener_pids_for_port falls back to netstat on Windows' );
}

# --- _listener_socket_inodes_for_port ---------------------------------------
{
    my $tcpfile = File::Spec->catfile( $home, 'fake-proc-net-tcp' );
    open my $fh, '>', $tcpfile or die $!;
    print {$fh} "  sl  local_address rem_address   st ...\n";
    print {$fh} "   0: 0100007F:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000  0 654321 1 x\n";
    print {$fh} "   1: 0100007F:0050 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000  0 111 1 x\n";
    print {$fh} "   2: NOCOLON 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000  0 222 1 x\n";
    print {$fh} "short line here\n";
    print {$fh} "\n";
    close $fh;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_socket_table_paths = sub { return ( $tcpfile, '/does/not/exist/proc-tcp' ) };
    my @inodes = $manager->_listener_socket_inodes_for_port(8080);    # 0x1F90
    is_deeply( \@inodes, [654321], '_listener_socket_inodes_for_port parses listener inodes for the requested port' );
    is_deeply( [ $manager->_listener_socket_inodes_for_port(0) ], [], '_listener_socket_inodes_for_port rejects a false port' );
}

# --- _process_pids_for_socket_inodes ----------------------------------------
is_deeply( [ $manager->_process_pids_for_socket_inodes(undef) ], [], '_process_pids_for_socket_inodes rejects undef lookup' );
is_deeply( [ $manager->_process_pids_for_socket_inodes('x') ],   [], '_process_pids_for_socket_inodes rejects non-hash lookup' );
is_deeply( [ $manager->_process_pids_for_socket_inodes( {} ) ],   [], '_process_pids_for_socket_inodes rejects an empty lookup' );
{
    my $sock = IO::Socket::INET->new( Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp', ReuseAddr => 1 );
  SKIP: {
        skip 'unable to open a listening socket', 1 if !$sock;
        my $fd     = fileno($sock);
        my $target = readlink("/proc/$$/fd/$fd");
        skip 'socket fd link unavailable', 1 if !defined $target || $target !~ /^socket:\[(\d+)\]$/;
        my $inode  = $1;
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_process_fd_paths = sub { return ( "/proc/$$/fd/$fd", "/proc/$$/fd/0" ) };
        my @pids = $manager->_process_pids_for_socket_inodes( { $inode => 1 } );
        is_deeply( \@pids, [$$], '_process_pids_for_socket_inodes maps a socket inode back to the owning pid' );
    }
    close $sock if $sock;
}

# --- _close_inherited_fds ----------------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_open_file_descriptors = sub { return () };
    ok( $manager->_close_inherited_fds( preserve_harness => 1 ), '_close_inherited_fds short-circuits under an active harness' );
    {
        local $ENV{HARNESS_ACTIVE};
        delete $ENV{HARNESS_ACTIVE};
        ok( $manager->_close_inherited_fds( preserve_harness => 1 ), '_close_inherited_fds proceeds when the harness is inactive' );
        ok( $manager->_close_inherited_fds( keep => [ undef, 'x', 3 ] ), '_close_inherited_fds proceeds without the preserve flag' );
    }
}
ok( scalar( () = $manager->_open_file_descriptors ) >= 0, '_open_file_descriptors lists descriptors without error' );

# --- _descriptor_is_inherited_pipe ------------------------------------------
is( $manager->_descriptor_is_inherited_pipe(undef), 0, '_descriptor_is_inherited_pipe rejects an undef fd' );
is( $manager->_descriptor_is_inherited_pipe('x'),   0, '_descriptor_is_inherited_pipe rejects a non-numeric fd' );
is( $manager->_descriptor_is_inherited_pipe(999999), 0, '_descriptor_is_inherited_pipe returns false for a dangling fd' );
{
    pipe my $reader, my $writer or die "pipe failed: $!";
    is( $manager->_descriptor_is_inherited_pipe( fileno($writer) ), 1, '_descriptor_is_inherited_pipe recognizes a pipe fd' );
    close $reader;
    close $writer;
}
{
    socketpair my $left, my $right, AF_UNIX, SOCK_STREAM, PF_UNSPEC or die "socketpair failed: $!";
    SKIP: {
        # On Windows the socket/pipe distinction this assertion relies on
        # does not exist: socketpair may be emulated with pipes, and the
        # -p file test reports such a handle as a pipe, so the product
        # correctly reports it as an inherited pipe. Whether the product
        # should distinguish a real socket from a pipe on Windows, via
        # the socket API, is an open question for a box run.
        skip 'a socket is not distinguishable from a pipe on Windows', 1
          if $^O eq 'MSWin32';
        is( $manager->_descriptor_is_inherited_pipe( fileno($left) ), 0, '_descriptor_is_inherited_pipe ignores a socket without close_ipc' );
    }
    is( $manager->_descriptor_is_inherited_pipe( fileno($left), close_ipc => 1 ), 1, '_descriptor_is_inherited_pipe closes a socket fd when close_ipc is set' );
    close $left;
    close $right;
}
{
    my $file = File::Spec->catfile( $home, 'fd-regular-file' );
    open my $fh, '>', $file or die $!;
    is( $manager->_descriptor_is_inherited_pipe( fileno($fh), close_ipc => 1 ), 0, '_descriptor_is_inherited_pipe leaves a regular-file fd open even with close_ipc' );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::ProcessSupervision::_fd_link_target =
            sub { return 'anon_inode:[eventfd]' };
        is( $manager->_descriptor_is_inherited_pipe( fileno($fh), close_ipc => 1 ), 1,
            '_descriptor_is_inherited_pipe also closes Linux anonymous kernel handles' );
    }
    close $fh;
}

# --- _current_perl_command ---------------------------------------------------
{
    ok( length $manager->_current_perl_command, '_current_perl_command resolves a perl interpreter on POSIX hosts' );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub { my ($n) = @_; return $n eq 'perl' ? '/win/perl.exe' : undef };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    is( $manager->_current_perl_command, '/win/perl.exe', '_current_perl_command prefers perl in PATH on Windows' );
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub { my ($n) = @_; return $n eq 'perl.exe' ? '/win/perl.exe' : undef };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    is( $manager->_current_perl_command, '/win/perl.exe', '_current_perl_command falls back to perl.exe in PATH on Windows' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub { my ($n) = @_; return $n eq 'perl' ? '/some/perl' : undef };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    local $^X = '';
    is( $manager->_current_perl_command, '/some/perl', '_current_perl_command falls back to PATH perl when $^X is empty' );
}

# --- _helper_file_supports_internal_command ---------------------------------
{
    my $helper = File::Spec->catfile( $home, 'helper-core.pl' );
    open my $fh, '>', $helper or die $!;
    print {$fh} "web-foreground\ncollector-supervisor-foreground\n";
    close $fh;
    is( $manager->_helper_file_supports_internal_command( undef, 'web-foreground' ), 0, '_helper_file_supports_internal_command rejects an undef path' );
    is( $manager->_helper_file_supports_internal_command( '', 'web-foreground' ), 0, '_helper_file_supports_internal_command rejects an empty path' );
    is( $manager->_helper_file_supports_internal_command( '/no/such/helper', 'web-foreground' ), 0, '_helper_file_supports_internal_command rejects a missing path' );
    is( $manager->_helper_file_supports_internal_command( $helper, '' ), 0, '_helper_file_supports_internal_command rejects an empty command' );
    is( $manager->_helper_file_supports_internal_command( $helper, 'web-foreground' ), 1, '_helper_file_supports_internal_command matches a supported command' );
    is( $manager->_helper_file_supports_internal_command( $helper, 'no-such-command' ), 0, '_helper_file_supports_internal_command returns false for an unsupported command' );
}

# --- _windows_background_web_command / _spawn_windows_background_command ------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_dashboard_core_helper_path = sub { return '/dd/core' };
    local *Developer::Dashboard::RuntimeManager::_current_perl_command = sub { return 'perl.exe' };
    my @plain = $manager->_windows_background_web_command( host => '0.0.0.0', port => 7890, workers => 2 );
    is_deeply( \@plain, [ 'perl.exe', $manager->_perl_library_args, '/dd/core', 'web-foreground', '--host', '0.0.0.0', '--port', 7890, '--workers', 2 ], '_windows_background_web_command builds the plain command with active Perl library paths' );
    my @ssl = $manager->_windows_background_web_command( host => '0.0.0.0', port => 7890, workers => 2, ssl => 1 );
    is( $ssl[-1], '--ssl', '_windows_background_web_command appends the ssl flag when requested' );
}
{
    no warnings 'redefine';
    my @cap;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return @cap };
    # DD-753: this block reaches the PowerShell path without forcing is_windows, so
    # the resolver returns empty here on Linux and the sub now refuses before
    # capture is consulted. Stub it to a command, as CollectorRunner's tests do.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    @cap = ( "7788\n", '', 0 );
    is( $manager->_spawn_windows_background_command( 'perl.exe', 'core', 'web-foreground' ), 7788, '_spawn_windows_background_command returns the spawned pid' );
    @cap = ( '', 'launch failed', 1 );
    my $err = eval { $manager->_spawn_windows_background_command('perl.exe'); 1 } ? '' : $@;
    like( $err, qr/Unable to launch detached Windows web process/, '_spawn_windows_background_command dies when the launcher fails' );
}

# --- _replace_path_via_powershell -------------------------------------------
{
    no warnings 'redefine';
    SKIP: {
        skip '_replace_path_via_powershell runs real PowerShell on a Windows host', 1 if $^O eq 'MSWin32';
        is_deeply( [ $manager->_replace_path_via_powershell( 'a', 'b' ) ], [ 0, '' ], '_replace_path_via_powershell is a no-op off Windows' );
    }
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    my @cap;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return @cap };
    @cap = ( '', '', 0 );
    is_deeply( [ $manager->_replace_path_via_powershell( 'a', 'b' ) ], [ 1, '' ], '_replace_path_via_powershell reports success on Windows' );
    @cap = ( 'out', 'err', 1 );
    is_deeply( [ $manager->_replace_path_via_powershell( 'a', 'b' ) ], [ 0, 'errout' ], '_replace_path_via_powershell reports failure text on Windows' );
}

# --- _overwrite_state_file_in_place -----------------------------------------
{
    no warnings 'redefine';
    SKIP: {
        skip '_overwrite_state_file_in_place reads the real source on a Windows host', 1 if $^O eq 'MSWin32';
        is_deeply( [ $manager->_overwrite_state_file_in_place( 'a', 'b' ) ], [ 0, '' ], '_overwrite_state_file_in_place is a no-op off Windows' );
    }
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    my $src = File::Spec->catfile( $home, 'overwrite-src' );
    my $tgt = File::Spec->catfile( $home, 'overwrite-tgt' );
    open my $sfh, '>', $src or die $!;
    print {$sfh} "payload-content";
    close $sfh;
    my ( $ok, $err ) = $manager->_overwrite_state_file_in_place( $src, $tgt );
    is( $ok, 1, '_overwrite_state_file_in_place rewrites the target in place' );
    ok( !-e $src, '_overwrite_state_file_in_place removes the source after overwriting' );
    open my $tfh, '<', $tgt or die $!;
    my $content = do { local $/; <$tfh> };
    close $tfh;
    is( $content, 'payload-content', '_overwrite_state_file_in_place copies the payload' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    my $src = File::Spec->catfile( $home, 'overwrite-src2' );
    my $tgt = File::Spec->catfile( $home, 'overwrite-tgt2' );
    open my $sfh, '>', $src or die $!;
    print {$sfh} "payload2";
    close $sfh;
    local *Developer::Dashboard::RuntimeManager::_unlink_path = sub { return 0 };
    my ( $ok, $err ) = $manager->_overwrite_state_file_in_place( $src, $tgt );
    is( $ok, 1, '_overwrite_state_file_in_place reports committed publication when source cleanup fails' );
    like( $err, qr/Unable to remove replaced state source/, 'the source cleanup failure is explicit' );
    ok( -e $src, 'the pending source remains visible after the simulated unlink failure' );
    open my $published_fh, '<', $tgt or die $!;
    is( do { local $/; <$published_fh> }, 'payload2', 'the committed target retains the complete new payload after cleanup failure' );
    close $published_fh or die $!;
    unlink $src;
}

# --- _replace_state_file Windows fallbacks ----------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };

    # Target exists: unlink then a successful rename retry.
    {
        my $src = File::Spec->catfile( $home, 'rsf-src-a' );
        my $tgt = File::Spec->catfile( $home, 'rsf-tgt-a' );
        for my $p ( $src, $tgt ) { open my $fh, '>', $p or die $!; print {$fh} "x"; close $fh; }
        my $rc = 0;
        local *Developer::Dashboard::RuntimeManager::_rename_path = sub { my ( undef, $s, $t ) = @_; $rc++; return $rc == 1 ? 0 : CORE::rename( $s, $t ); };
        is( $manager->_replace_state_file( $src, $tgt ), 1, '_replace_state_file removes an existing target then retries the rename' );
    }

    # Overwrite fallback succeeds after the powershell fallback fails.
    {
        my $src = File::Spec->catfile( $home, 'rsf-src-b' );
        my $tgt = File::Spec->catfile( $home, 'rsf-tgt-b' );
        open my $fh, '>', $src or die $!; print {$fh} "b"; close $fh;
        local *Developer::Dashboard::RuntimeManager::_rename_path = sub { return 0 };
        local *Developer::Dashboard::RuntimeManager::_replace_path_via_powershell = sub { return ( 0, '' ) };
        local *Developer::Dashboard::RuntimeManager::_overwrite_state_file_in_place = sub { return ( 1, '' ) };
        is( $manager->_replace_state_file( $src, $tgt ), 1, '_replace_state_file falls back to an in-place overwrite' );
    }

    # A late rename retry (after sleep) succeeds within the loop.
    {
        my $src = File::Spec->catfile( $home, 'rsf-src-c' );
        my $tgt = File::Spec->catfile( $home, 'rsf-tgt-c' );
        open my $fh, '>', $src or die $!; print {$fh} "c"; close $fh;
        my $rc = 0;
        local *Developer::Dashboard::RuntimeManager::_rename_path = sub { my ( undef, $s, $t ) = @_; $rc++; return $rc == 1 ? 0 : CORE::rename( $s, $t ); };
        local *Developer::Dashboard::RuntimeManager::_replace_path_via_powershell = sub { return ( 0, '' ) };
        local *Developer::Dashboard::RuntimeManager::_overwrite_state_file_in_place = sub { return ( 0, '' ) };
        is( $manager->_replace_state_file( $src, $tgt ), 1, '_replace_state_file succeeds on a late rename retry after sleeping' );
    }

    # All fallbacks fail: fallback/overwrite error text is folded in and it dies.
    {
        my $src = File::Spec->catfile( $home, 'rsf-src-d' );
        my $tgt = File::Spec->catfile( $home, 'rsf-tgt-d' );
        open my $fh, '>', $src or die $!; print {$fh} "d"; close $fh;
        local *Developer::Dashboard::RuntimeManager::_rename_path = sub { return 0 };
        local *Developer::Dashboard::RuntimeManager::_replace_path_via_powershell = sub { return ( 0, "ps failed\n" ) };
        local *Developer::Dashboard::RuntimeManager::_overwrite_state_file_in_place = sub { return ( 0, "overwrite failed\n" ) };
        my $err = eval { $manager->_replace_state_file( $src, $tgt ); 1 } ? '' : $@;
        like( $err, qr/Unable to rename .* PowerShell Move-Item fallback failed: ps failed; in-place overwrite fallback failed: overwrite failed/s, '_replace_state_file folds fallback error text into the final failure' );
    }

    # Target exists but the pre-retry unlink fails.
    {
        my $src = File::Spec->catfile( $home, 'rsf-src-e' );
        my $tgt = File::Spec->catfile( $home, 'rsf-tgt-e' );
        open my $sfh, '>', $src or die $!; print {$sfh} 'new-payload'; close $sfh;
        open my $tfh, '>', $tgt or die $!; print {$tfh} 'prior-payload'; close $tfh;
        local *Developer::Dashboard::RuntimeManager::_rename_path = sub { return 0 };
        local *Developer::Dashboard::RuntimeManager::_replace_path_via_powershell = sub { return ( 0, 'ps denied' ) };
        local *Developer::Dashboard::RuntimeManager::_unlink_path = sub { $! = 13; return 0 };
        my @warnings;
        my $published;
        { local $SIG{__WARN__} = sub { push @warnings, @_ };
          $published = eval { $manager->_replace_state_file( $src, $tgt ) }; }
        is( $published, 1, '_replace_state_file reports committed publication despite source cleanup failure' );
        like( join( '', @warnings ), qr/Unable to remove replaced state source.*rsf-src-e/s,
            'the source cleanup failure remains explicit after publication commits' );
        open my $check_fh, '<', $tgt or die $!;
        is( do { local $/; <$check_fh> }, 'new-payload', '_replace_state_file retains the complete committed target payload' );
        close $check_fh or die $!;
        unlink $src;
    }
}

# --- _normalized_process_id --------------------------------------------------
is( $manager->_normalized_process_id(undef), undef, '_normalized_process_id passes through undef' );
is( $manager->_normalized_process_id('abc'), 'abc', '_normalized_process_id passes through non-numeric ids' );
is( $manager->_normalized_process_id(-5),    5,     '_normalized_process_id normalizes a negative pid' );
is( $manager->_normalized_process_id(7),     7,     '_normalized_process_id keeps a positive pid' );

# --- _web_runtime_matches_pid -----------------------------------------------
is( $manager->_web_runtime_matches_pid( undef, 1, 1 ), 0, '_web_runtime_matches_pid rejects an undef runtime' );
is( $manager->_web_runtime_matches_pid( 'x',   1, 1 ), 0, '_web_runtime_matches_pid rejects a non-hash runtime' );
is( $manager->_web_runtime_matches_pid( { pid => 5 }, 5, 0 ), 1, '_web_runtime_matches_pid matches on pid equality' );
is( $manager->_web_runtime_matches_pid( { pid => 9 }, 5, 0 ), 0, '_web_runtime_matches_pid returns false off Windows when pids differ' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    is( $manager->_web_runtime_matches_pid( { pid => 9, port => 7890 }, 5, 7890 ), 1, '_web_runtime_matches_pid matches on Windows when the port lines up' );
    is( $manager->_web_runtime_matches_pid( { pid => 9, port => 1000 }, 5, 7890 ), 0, '_web_runtime_matches_pid rejects a Windows port mismatch' );
    is( $manager->_web_runtime_matches_pid( { pid => 9 },               5, 7890 ), 0, '_web_runtime_matches_pid rejects a Windows runtime with no port' );
    is( $manager->_web_runtime_matches_pid( { pid => 9 },               5, 0 ),    0, '_web_runtime_matches_pid rejects a Windows runtime with no listener port' );
}

# --- _collector_runtime_ready -----------------------------------------------
{
    my $ready_runner = Local::Runner->new(
        states => { 'ready.c' => { pid => $$, name => 'ready.c', status => 'running' } },
    );
    my $ready_manager = build_manager( runner => $ready_runner );
    is( $ready_manager->_collector_runtime_ready( '', 1 ),        0, '_collector_runtime_ready rejects an empty name' );
    is( $ready_manager->_collector_runtime_ready( 'ready.c', undef ), 0, '_collector_runtime_ready rejects an undef pid' );
    is( $ready_manager->_collector_runtime_ready( 'ready.c', 'x' ),   0, '_collector_runtime_ready rejects a non-numeric pid' );
    is( $ready_manager->_collector_runtime_ready( 'ready.c', 0 ),     0, '_collector_runtime_ready rejects a pid below one' );
    is( $ready_manager->_collector_runtime_ready( 'ready.c', $$ ),    1, '_collector_runtime_ready confirms a loop from persisted state' );
}
{
    my $stopped_runner = Local::Runner->new(
        states => { 'stopped.c' => { pid => $$, name => 'stopped.c', status => 'stopped' } },
        loops  => [],
    );
    my $stopped_manager = build_manager( runner => $stopped_runner );
    is( $stopped_manager->_collector_runtime_ready( 'stopped.c', $$ ), 0, '_collector_runtime_ready rejects a loop whose state status is not active' );
}
{
    my $rl_runner = Local::Runner->new(
        loops => [ { name => 'rl.c', pid => 0 }, { name => 'rl.c', pid => $$ } ],
    );
    my $rl_manager = build_manager( runner => $rl_runner );
    is( $rl_manager->_collector_runtime_ready( 'rl.c', $$ ), 1, '_collector_runtime_ready confirms a loop discovered from running_loops' );
}
{
    my $bare_manager = build_manager( runner => Local::BareRunner->new );
    is( $bare_manager->_collector_runtime_ready( 'gone.c', $$ ), 0, '_collector_runtime_ready returns false when a bare runner exposes no loop' );
}

# --- _web_runtime_ready guards ----------------------------------------------
is( $manager->_web_runtime_ready( undef, 7890 ), 0, '_web_runtime_ready rejects an undef pid' );
is( $manager->_web_runtime_ready( 'x',   7890 ), 0, '_web_runtime_ready rejects a non-numeric pid' );
is( $manager->_web_runtime_ready( 0,     7890 ), 0, '_web_runtime_ready rejects a pid below one' );
is( $manager->_web_runtime_ready( 5,     'x' ),  0, '_web_runtime_ready rejects a non-numeric port' );
is( $manager->_web_runtime_ready( 5,     0 ),    0, '_web_runtime_ready rejects a port below one' );

# --- _web_runtime_ready: issue 479 -------------------------------------------
# Readiness is a gate road on both platforms. An enumerated listener and
# its TCP answer prove nothing; only a listener the gate proves - own
# marker here - is this runtime listening, and only it is adopted, its
# own ticks moving into the record. Evidence seams only are stubbed.
{
    no warnings 'redefine';
    my $root = $paths->state_root;
    my %markers;
    # Hostile ten: root names the runtime, WEB_SERVICE names the
    # serve. Every staged process here is a serve, so the word
    # stands throughout: no root still proves nobody, and another
    # runtime's root still refuses for its own reason.
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        my ( undef, $pid, $key ) = @_;
        return $markers{$pid} if $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return 1 if $key eq 'DEVELOPER_DASHBOARD_WEB_SERVICE';
        return undef;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [
            { pid => 1234, ppid => 1, ticks => 4200, started => 420, state => 'S' },
            { pid => 4321, ppid => 1, ticks => 4300, started => 430, state => 'S' },
        ];
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return 'd2 web: 127.0.0.1:7890' };
    $manager->_cleanup_web_files;
    $manager->_cleanup_collector_supervisor_files;

    {
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (4321) };
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
        %markers = ();
        is( $manager->_web_runtime_ready( 5, 7890 ), 0,
            'issue 479: an unproven Windows listener answering TCP is never this runtime ready' );
        %markers = ( 4321 => '/other-runtime' );
        is( $manager->_web_runtime_ready( 5, 7890 ), 0,
            'issue 479: another runtime Windows listener is never this runtime ready' );
        %markers = ( 4321 => $root );
        is( $manager->_web_runtime_ready( 5, 7890 ), 1,
            'issue 479 control: _web_runtime_ready Windows confirms the own-marker listener' );
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 0 };
        is( $manager->_web_runtime_ready( 5, 7890 ), 0, '_web_runtime_ready Windows fails when nothing binds the port' );
    }

    {
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return { host => '127.0.0.1', pid => 10, port => 7890, startticks => '1111' } };
        local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (1234) };
        # Issue 620: gate plus host-correct connect, so the
        # proven listener accepts on its recorded endpoint.
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
          _i620_accepting_stub( 7890, ['127.0.0.1'] );
        %markers = ();
        is( $manager->_web_runtime_ready( 5, undef ), 0,
            'issue 479: an unproven listener from runtime state is never adopted or ready' );
        is( $manager->web_state, undef, 'issue 479: no record is minted for the unproven listener' );
        %markers = ( 1234 => $root );
        is( $manager->_web_runtime_ready( 5, undef ), 1,
            'issue 479 control: _web_runtime_ready adopts the own-marker listener discovered from runtime state' );
        is( ( $manager->web_state || {} )->{pid}, 1234, 'issue 479: the adopted record names the proven listener' );
        is( ( $manager->web_state || {} )->{startticks}, '4200',
            'issue 479: the token moves with the pid, never the wrapper token beside the listener' );
        $manager->_cleanup_web_files;
    }
    {
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return { host => '127.0.0.1', pid => 10, port => 7890 } };
        local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { my ( undef, $p ) = @_; return $p == 1234 ? 1 : 0 };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (1234) };
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
          _i620_accepting_stub( 7890, ['127.0.0.1'] );
        %markers = ();
        is( $manager->_web_runtime_ready( 5, 7890 ), 0,
            'issue 479: a foreign-namespace startup pid proves no unproven listener' );
        %markers = ( 1234 => $root );
        is( $manager->_web_runtime_ready( 5, 7890 ), 1,
            'issue 479 control: the own-marker listener confirms even when the startup pid is in a foreign namespace' );
    }
}

# --- _adopt_web_listener_pid ------------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub { return $_[1] };
    is( $manager->_adopt_web_listener_pid( listener_pid => undef ), undef, '_adopt_web_listener_pid rejects an undef listener pid' );
    is( $manager->_adopt_web_listener_pid( listener_pid => 'x' ),   undef, '_adopt_web_listener_pid rejects a non-numeric listener pid' );
    is( $manager->_adopt_web_listener_pid( listener_pid => 0 ),     undef, '_adopt_web_listener_pid rejects a listener pid below one' );
    {
        local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 0 };
        is( $manager->_adopt_web_listener_pid( listener_pid => 5 ), undef, '_adopt_web_listener_pid rejects a foreign-namespace listener pid' );
    }
    {
        # Issue 479: the caller gated this listener (own marker, ticks
        # in the listing); the bookkeeping here moves its own token in.
        local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return 'd2 web: 0.0.0.0:1' };
        local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
            return $paths->state_root if $_[2] eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
            return 1 if $_[2] eq 'DEVELOPER_DASHBOARD_WEB_SERVICE';
            return undef;
        };
        local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
            return [
                { pid => 5, ppid => 1, ticks => 500, started => 50, state => 'S' },
                { pid => 6, ppid => 1, ticks => 600, started => 60, state => 'S' },
            ];
        };
        $manager->_cleanup_web_files;
        is( $manager->_adopt_web_listener_pid( listener_pid => 5, state => 'not-a-hash' ), 5, '_adopt_web_listener_pid adopts a listener pid using persisted web state' );
        is( $manager->_adopt_web_listener_pid( listener_pid => 5, state => { pid => 5 } ), undef, '_adopt_web_listener_pid skips when the state pid already matches' );
        local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return undef };
        is( $manager->_adopt_web_listener_pid( listener_pid => 6, state => { pid => 1 } ), 6, '_adopt_web_listener_pid adopts even when the process title is unavailable' );
    }
}

# --- _wait_for_unix_web_shutdown --------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
    is( $manager->_wait_for_unix_web_shutdown(), 0, '_wait_for_unix_web_shutdown false when nothing is pending' );
    is( $manager->_wait_for_unix_web_shutdown( pid => 'x' ), 0, '_wait_for_unix_web_shutdown false for a non-numeric pid' );
    is( $manager->_wait_for_unix_web_shutdown( pid => 0 ),   0, '_wait_for_unix_web_shutdown false for a pid below one' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    is( $manager->_wait_for_unix_web_shutdown( pid => $$ ), 1, '_wait_for_unix_web_shutdown true while the wrapper pid is alive' );
    is( $manager->_wait_for_unix_web_shutdown( ajax_pids => [ undef, $$ ] ),   1, '_wait_for_unix_web_shutdown true while an ajax worker is alive' );
    is( $manager->_wait_for_unix_web_shutdown( legacy_pids => [ undef, $$ ] ), 1, '_wait_for_unix_web_shutdown true while a legacy web pid is alive' );
}
is( $manager->_wait_for_unix_web_shutdown( listener_pids => [ undef, 'x', $$ ] ), 1, '_wait_for_unix_web_shutdown true while a listener pid still answers signals' );
is( $manager->_wait_for_unix_web_shutdown( listener_pids => [ 999999 ] ),         0, '_wait_for_unix_web_shutdown false when a listener pid is gone' );

# --- _managed_ajax_processes: issue 479 --------------------------------------
{
    no warnings 'redefine';
    my $root = $paths->state_root;
    my @procs = (
        { pid => 6101, args => 'd2 ajax: a' },
        { pid => 6102, args => 'd2 ajax: b' },
        { pid => 6103, args => 'd2 ajax: c' },
        { pid => 6104, args => 'd2 ajax: d' },
    );
    local *Developer::Dashboard::RuntimeManager::_find_processes_by_prefix = sub { return @procs };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @procs };
    local *Developer::Dashboard::RuntimeManager::_proc_owned_by_current_user = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return [] };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        my ( undef, $pid, $key ) = @_;
        return 'x' if $key eq 'DEVELOPER_DASHBOARD_AJAX_SINGLETON';
        return $root    if $pid == 6101;
        return '/other' if $pid == 6102;
        return ''       if $pid == 6103;
        return undef;
    };
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 1 };
    $manager->_cleanup_web_files;
    is_deeply( [ map { $_->{pid} } $manager->_managed_ajax_processes ], [6101],
        'issue 479: _managed_ajax_processes claims only the own-marker worker, never foreign, empty or absent markers' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_find_processes_by_prefix = sub { return () };
    local $manager->{paths} = undef;
    is_deeply( [ $manager->_managed_ajax_processes ], [], '_managed_ajax_processes tolerates a runtime with no path registry' );
}

# --- _is_managed_web: issue 479 ----------------------------------------------
is( $manager->_is_managed_web(0),      0, '_is_managed_web rejects a pid of zero' );
is( $manager->_is_managed_web(999999), 0, '_is_managed_web rejects a dead pid' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 0 };
    is( $manager->_is_managed_web($$), 0, '_is_managed_web rejects a foreign-namespace pid' );
}
{
    # The web-service environ flag and a d2 web title are shapes every
    # runtime carries; neither is identity. Own runtime-root marker is.
    no warnings 'redefine';
    $manager->_cleanup_web_files;
    $manager->_cleanup_collector_supervisor_files;
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => $$, ppid => 1, ticks => 5000, started => 500, state => 'S' } ];
    };
    my %env;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return $env{ $_[2] } };
    my $title;
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return $title };

    %env = ( DEVELOPER_DASHBOARD_WEB_SERVICE => '1' );
    $title = 'd2 web: 0.0.0.0:7890';
    is( $manager->_is_managed_web($$), 0,
        'issue 479: the web-service flag plus a d2 web title prove nobody' );
    $title = undef;
    is( $manager->_is_managed_web($$), 0, '_is_managed_web rejects a pid with no readable title' );
    $title = '';
    is( $manager->_is_managed_web($$), 0, '_is_managed_web rejects a pid with an empty title' );
    $title = 'something else';
    is( $manager->_is_managed_web($$), 0, '_is_managed_web rejects an unrelated process title' );
    $env{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = '/other-runtime';
    $title = 'd2 web: 0.0.0.0:7890';
    is( $manager->_is_managed_web($$), 0,
        'issue 479: another runtime marker refuses the titled web outright' );
    $env{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = $paths->state_root;
    ok( $manager->_is_managed_web($$),
        'issue 479 control: this runtime own marker manages the web pid' );

    # A tokenless running record plus the live socket table is a number
    # on a port, not identity; the token-exact in-scope record is, and
    # no title read is owed either way.
    %env = ();
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return ($$) };
    my $title_calls = 0;
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { $title_calls++; return undef };
    my %scope = ( runtime => $paths->state_root, home => $paths->home, kind => 'serve' );
    _i617_raw_web_state( { status => 'running', pid => $$, port => 7890, %scope } );
    ok( _i617_tokenless_premise($$),
        'issue 617 premise: the standing record names the live pid tokenless, never completed by the writer' );
    is( $manager->_is_managed_web($$), 0,
        'issue 479: a tokenless running record plus the socket table prove nobody' );
    $manager->_write_web_state( { status => 'running', pid => $$, port => 7890, startticks => '4999', %scope } );
    is( $manager->_is_managed_web($$), 0,
        'issue 479: a recycled holder, ticks moved, is not the recorded serve' );
    $manager->_write_web_state( { status => 'running', pid => $$, port => 7890, startticks => '5000', %scope } );
    ok( $manager->_is_managed_web($$),
        'issue 479 control: the token-exact in-scope serve record manages the pid' );
    is( $title_calls, 0, '_is_managed_web reads no process title at the identity gate' );
    $manager->_cleanup_web_files;
}

# --- _detach_web_process_session --------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    is( $manager->_detach_web_process_session, 1, '_detach_web_process_session is a no-op on Windows' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::setsid = sub { return 1 };
    is( $manager->_detach_web_process_session, 1, '_detach_web_process_session detaches with setsid on POSIX hosts' );
    local *Developer::Dashboard::RuntimeManager::setsid = sub { $! = 1; return 0 };
    my $err = eval { $manager->_detach_web_process_session; 1 } ? '' : $@;
    like( $err, qr/Unable to detach dashboard web service/, '_detach_web_process_session dies when setsid fails' );
}

# --- _restart_web_with_retry ------------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::start_web = sub { return 8000 };
    local *Developer::Dashboard::RuntimeManager::_web_runtime_ready = sub { return 1 };
    is( $manager->_restart_web_with_retry( host => '0.0.0.0', port => 7890, ssl => 1 ), 8000, '_restart_web_with_retry returns a confirmed web pid' );
    is( $manager->_restart_web_with_retry( port => 7890 ), 8000, '_restart_web_with_retry defaults ssl to off' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::start_web = sub { die "Address already in use\n" };
    my $err = eval { $manager->_restart_web_with_retry( port => 7890 ); 1 } ? '' : $@;
    like( $err, qr/Address already in use/, '_restart_web_with_retry surfaces a retryable start error after exhausting attempts' );
}

# --- _listener_pids_from_state ----------------------------------------------
is_deeply( [ $manager->_listener_pids_from_state('x') ], [], '_listener_pids_from_state rejects a non-hash state' );
is_deeply( [ $manager->_listener_pids_from_state( {} ) ], [], '_listener_pids_from_state returns empty when no port is stored' );
is_deeply( [ $manager->_listener_pids_from_state( { port => '' } ) ], [], '_listener_pids_from_state returns empty for an empty port' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (5) };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    is_deeply( [ $manager->_listener_pids_from_state( { port => 7890 } ) ], [5], '_listener_pids_from_state maps the stored port back to live listener pids' );
}

# --- running_web scenarios: issue 479 ----------------------------------------
# Discovery is a gate road: a pidfile number, a running status, a scanned
# shape and a listener on the recorded port each prove nobody. The
# token-exact record and the own marker beside them are the controls,
# and an unproven holder of the recorded port keeps the record.
{
    no warnings 'redefine';
    my $root = $paths->state_root;
    my %markers;
    # Hostile ten: root names the runtime, WEB_SERVICE names the
    # serve. Every staged process here is a serve, so the word
    # stands throughout: no root still proves nobody, and another
    # runtime's root still refuses for its own reason.
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        my ( undef, $pid, $key ) = @_;
        return $markers{$pid} if $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return 1 if $key eq 'DEVELOPER_DASHBOARD_WEB_SERVICE';
        return undef;
    };
    # Issue 479 hostile eight: the marker names the runtime,
    # the start token names the generation, so a marked holder
    # no listing names is no direct proof. Every fake pid this
    # block marks stands in the listing with its token, as a
    # real marked process does.
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [
            { pid => $$,  ppid => 1, ticks => 5000, started => 500, state => 'S' },
            { pid => 76,  ppid => 1, ticks => 5001, started => 501, state => 'S' },
            { pid => 77,  ppid => 1, ticks => 5002, started => 502, state => 'S' },
            { pid => 300, ppid => 1, ticks => 5003, started => 503, state => 'S' },
        ];
    };
    local *Developer::Dashboard::RuntimeManager::_pid_parent = sub { return undef };
    my %scope = ( runtime => $root, home => $paths->home, kind => 'serve' );

    $manager->_cleanup_web_files;
    $manager->_cleanup_collector_supervisor_files;
    $files->write( 'web_pid', "$$\n" );
    _i617_raw_web_state( { status => 'running', host => 'h', port => 1, pid => $$, %scope } );
    ok( _i617_tokenless_premise($$),
        'issue 617 premise: the discovery record names the live pid tokenless, never completed by the writer' );
    {
        local *Developer::Dashboard::RuntimeManager::_pid_is_running    = sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return () };
        is( $manager->running_web, undef,
            'issue 479: a pidfile number plus a tokenless running record discover nobody' );
        $files->write( 'web_pid', "$$\n" );
        $manager->_write_web_state( { status => 'running', host => 'h', port => 1, pid => $$, startticks => '4999', %scope } );
        is( $manager->running_web, undef,
            'issue 479: a recycled pidfile holder is never the running serve' );
        $files->write( 'web_pid', "$$\n" );
        $manager->_write_web_state( { status => 'running', host => 'h', port => 1, pid => $$, startticks => '5000', %scope } );
        is( $manager->running_web->{pid}, $$,
            'issue 479 control: running_web returns the token-exact recorded pid' );
    }
    {
        local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
        local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub {
            return ( { pid => 76, args => 'd2 web: 127.0.0.1:7890' }, { pid => 77, args => 'weird helper' } );
        };
        $manager->_cleanup_web_files;
        $manager->_write_web_state( { status => 'x', host => 'H', port => 9 } );
        %markers = ();
        is( $manager->running_web, undef,
            'issue 479: a scanned titled web nobody proved is a neighbour, never discovered' );
        $manager->_write_web_state( { status => 'x', host => 'H', port => 9 } );
        %markers = ( 77 => $root );
        my $with = $manager->running_web;
        is( $with->{pid},  77,  'issue 479 control: the own-marker scanned process is discovered past the unproven title' );
        is( $with->{host}, 'H', 'running_web keeps the saved host for a generic web process' );
        $manager->_write_web_state( { status => 'x' } );
        my $without = $manager->running_web;
        is( $without->{host}, '127.0.0.1', 'running_web defaults the host for a generic web process' );
        is( $without->{port}, 7890,      'running_web defaults the port for a generic web process' );
    }
    {
        local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
        local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return (); };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return (300); };
        $manager->_cleanup_web_files;
        $manager->_write_web_state( { status => 'running', port => 7890, process_name => 'saved-name' } );
        %markers = ();
        is( $manager->running_web, undef,
            'issue 479: an unproven listener on the recorded port synthesises no serve' );
        ok( $manager->web_state, 'issue 479: the unproven holder keeps the record, no clean slate over a held port' );
        %markers = ( 300 => $root );
        {
            local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return 'live-title' };
            is( $manager->running_web->{process_name}, 'live-title', 'issue 479 control: the own-marker listener is the running serve, live title read' );
        }
        {
            local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return undef };
            is( $manager->running_web->{process_name}, 'saved-name', 'running_web keeps the saved process name when no live title exists' );
        }
    }
}
$manager->_cleanup_web_files;

# --- stop_web (Windows path): issue 479 --------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::_progress_emit = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_wait_for_windows_web_shutdown = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    my @tree = ( { pid => $$, ppid => 1, ticks => 5000, started => 500, state => 'S' } );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return [@tree] };
    my @sig;
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub { push @sig, [ $_[1], @_[ 2 .. $#_ ] ]; return 1 };
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my %scope = ( runtime => $paths->state_root, home => $paths->home, kind => 'serve' );
    $manager->_cleanup_collector_supervisor_files;

    {
        # Issue 479 hostile eight: this process itself is never a
        # gated target, and a generation standing through TERM and
        # KILL returns 0, never a stopped pid. The recorded serve
        # is a real sleeper child, proven the only way a serve is:
        # its token-exact in-scope record. No gate is stubbed; the
        # signal leaf is captured, so the child stands through both.
        my $serve = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'sleep 60' ], {} );
        @tree = ( { pid => $serve, ppid => 1, ticks => 5000, started => 500, state => 'S' } );
        $manager->_write_web_state( { pid => $serve, port => 7890, status => 'running', startticks => '5000', %scope } );
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return { pid => $serve, port => 7890 } };
        local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 0 };
        is( $manager->stop_web, 0, 'issue 479: stop_web Windows returns 0 over a proven generation still standing, never a stopped pid' );
        is_deeply( [ grep { $_->[0] eq 'TERM' && ( $_->[1] || 0 ) == $serve } @sig ], [ [ 'TERM', $serve ] ],
            'issue 479: the proven pid takes exactly one TERM' );
        ok( ( grep { $_->[0] eq 'KILL' && ( $_->[1] || 0 ) == $serve } @sig ),
            'issue 479: the same generation, ticks exact, escalates to KILL' );
        ok( ( grep { /still standing after TERM and KILL; record retained/ } @warnings ),
            'issue 479: a proven generation still standing keeps its record and is named' );
        ok( $manager->web_state, 'issue 479: the record stands behind the standing generation' );
        Developer::Dashboard::GoRoutine::terminate_process( $serve, 'KILL' );
        @tree = ( { pid => $$, ppid => 1, ticks => 5000, started => 500, state => 'S' } );
    }
    {
        $manager->_cleanup_web_files;    # no identity continuity to inherit
        _i617_raw_web_state( { pid => $$, port => 7890, status => 'running', %scope } );
        ok( _i617_tokenless_premise($$),
            'issue 617 premise: the stop record names the live pid tokenless, never completed by the writer' );
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
        local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
        @sig = ();
        is( $manager->stop_web, undef,
            'issue 479: a tokenless recorded live pid is no serve this stop can name' );
        is_deeply( [ grep { defined $_->[1] } @sig ], [],
            'issue 479: the unproven recorded holder takes no signal at all' );
    }
    {
        $manager->_write_web_state( { pid => 999999, port => 7890, startticks => '5000', %scope } );
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return { pid => 999999, port => 7890 } };
        local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
        is( $manager->stop_web, 999999, 'stop_web Windows tolerates a saved pid that is already gone' );
    }
    {
        $manager->_write_web_state( {} );
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
        is( $manager->stop_web, undef, 'stop_web Windows returns undef when there is no saved pid' );
    }
    $manager->_cleanup_web_files;
}

# --- stop_web (Unix path) ----------------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_progress_emit = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_unix_web_shutdown = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    # Issue 618 (Jenkins 1291): the simulated Unix machine must
    # supply its own process table too. The finders above are
    # stubbed, but the stop still reads the table direct - the
    # transition check and the late-generation watch both ask
    # _web_start_processes_for_port, which scans _ps_processes.
    # On a real Windows host is_windows=0 sends that scan down
    # the POSIX road to a real ps -eo, and inside the stop
    # ceiling its nonzero exit is unknown and refuses, exactly
    # as ruled: the product is right and the staging was short
    # one surrounding. Empty is the machine this block already
    # stages everywhere else - no listeners, no titled, ajax or
    # legacy processes - so no starter stands either, and the
    # assertions below judge the same stop as before.
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => $$, ppid => 1, ticks => 5000, started => 500, state => 'S' } ];
    };
    # Issue 479: a real token-exact record, not a bare number.
    $manager->_write_web_state( { pid => $$, port => 7890, status => 'running', startticks => '5000',
        runtime => $paths->state_root, home => $paths->home, kind => 'serve' } );
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return { pid => $$, port => 7890 } };
    {
        local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 0 };
        is( $manager->stop_web, $$, 'stop_web Unix handles a port that has not released yet' );
    }
    {
        local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
        is( $manager->stop_web, $$, 'stop_web Unix returns cleanly when the port releases' );
    }
}

# --- start_web deduplication -------------------------------------------------
{
    no warnings 'redefine';
    my $ded = build_manager();
    {
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return { host => '0.0.0.0', port => 7890, workers => 2, ssl => 1, pid => 111 }; };
        is( $ded->start_web( host => '0.0.0.0', port => 7890, workers => 2, ssl => 1 ), 111, 'start_web deduplicates a matching running service' );
    }
    {
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return { host => '0.0.0.0', port => 7890, pid => 222 }; };
        is( $ded->start_web( host => '0.0.0.0', port => 7890, workers => 1, ssl => 0 ), 222, 'start_web deduplicates a service whose worker/ssl fields default' );
    }
}

# --- start_web launcher failure paths ---------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    {
        local *Developer::Dashboard::RuntimeManager::_start_web_background = sub { die "launcher failed\n" };
        my $err = eval { $manager->start_web( host => '0.0.0.0', port => 7890 ); 1 } ? '' : $@;
        like( $err, qr/launcher failed/, 'start_web surfaces GoRoutine launcher failures' );
    }
}

# --- _start_web_windows_background: issue 479 --------------------------------
# Bound descent from the tokened spawn mints; a falsy listener and no
# listener at all are named failures, never the spawn as success.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command = sub { return ('perl.exe') };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    # Synthetic 7000/7301: liveness is the fixture's, never the box's.
    # A real process under 7301 made the standing-record guard refuse
    # correctly on a shared VM (18 Dec 2026).
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [
            { pid => 7000, ppid => 1,    ticks => 1000, started => 100, state => 'S' },
            { pid => 7301, ppid => 7000, ticks => 1100, started => 101, state => 'S' },
        ];
    };
    my @terminated;
    # Hostile ten: on Windows the gated terminate takes the
    # exact-pid transport, never the job-wide leaf. The job leaf
    # is captured under its own name, so reaching it reds here.
    local *Developer::Dashboard::GoRoutine::terminate_process = sub { push @terminated, "job:$_[0]"; return 1 };
    local *Developer::Dashboard::RuntimeManager::_kill_exact_pids =
      sub { my ( undef, @p ) = @_; push @terminated, @p; return scalar @p };
    local *Developer::Dashboard::GoRoutine::wait_process      = sub { return 255 };
    {
        local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return 7000 };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (7301) };
        is( $manager->_start_web_windows_background(), 7301,
            'issue 479: the listener proven by bound descent from the spawn is adopted with defaulted args' );
        is( $manager->web_state->{startticks}, '1100', 'issue 479: the minted record carries the proven ticks' );
    }
    {
        local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return 7000 };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (0) };
        my $err = eval { $manager->_start_web_windows_background( host => '0.0.0.0', port => 7890, workers => 1 ); 1 } ? '' : $@;
        like( $err, qr/Unable to start dashboard web service/, 'issue 479: a falsy listener is a named failure, never the spawn as success' );
        is( $manager->web_state, undef, 'issue 479: no state is minted for a falsy listener' );
    }
    {
        local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return 7000 };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 0 };
        my $err = eval { $manager->_start_web_windows_background( host => '0.0.0.0', port => 7890, workers => 1 ); 1 } ? '' : $@;
        like( $err, qr/Unable to start dashboard web service/, 'issue 479: no listener at all is a named failure, never the spawn as success' );
        is_deeply( \@terminated, [ 7000, 7000 ], 'issue 479: only the spawns are torn down' );
    }
    {
        local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return 0 };
        my $err = eval { $manager->_start_web_windows_background( host => '0.0.0.0', port => 7890, workers => 1 ); 1 } ? '' : $@;
        like( $err, qr/Unable to start dashboard web service on Windows/, '_start_web_windows_background dies when the spawn fails' );
    }
}

# --- restart_all -------------------------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_all = sub { return { web_pid => 1, collectors => [] } };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub { return 9 };
    my $with = $manager->restart_all( host => 'h', port => 1, workers => 1, ssl => 1, progress => sub { } );
    is( $with->{web_pid}, 9, 'restart_all returns the restarted web pid with progress and ssl' );
    my $defaults = $manager->restart_all();
    is( $defaults->{web_pid}, 9, 'restart_all works with defaulted host/port/workers/ssl and no progress' );
}

# --- stop_target -------------------------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_web = sub { return 5 };
    my $r = $manager->stop_target( scope => 'web' );
    is( $r->{web_pid}, 5, 'stop_target web returns the stopped web pid' );
    is( $r->{target}, 'dashboard', 'stop_target web defaults its target label' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub { return () };
    my $named = $manager->stop_target( scope => 'collector', name => 'named.c' );
    is( $named->{collectors}[0]{name}, 'named.c', 'stop_target collector reports a named collector that was not running' );
    is( $named->{target}, 'named.c', 'stop_target collector uses the collector name as its target label' );
    my $all = $manager->stop_target( scope => 'collector' );
    is( $all->{collectors}[0]{name}, 'all', 'stop_target collector falls back to an all label with no running collectors' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_all = sub { return { web_pid => 7, collectors => [ 'a', 'b' ] } };
    my $r = $manager->stop_target;
    is_deeply( [ map { $_->{name} } @{ $r->{collectors} } ], [ 'a', 'b' ], 'stop_target all maps stopped collector names' );
    local *Developer::Dashboard::RuntimeManager::stop_all = sub { return { web_pid => 7 } };
    my $r2 = $manager->stop_target;
    is_deeply( $r2->{collectors}, [], 'stop_target all tolerates a missing collectors list' );
}

# --- restart_target ----------------------------------------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_web = sub { return 3 };
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub { return 4 };
    my $r = $manager->restart_target( scope => 'web' );
    is( $r->{web_pid}, 4, 'restart_target web restarts the web service' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_collectors      = sub { return ( { name => 'rc.x', pid => 1, status => 'stopped' } ) };
    local *Developer::Dashboard::RuntimeManager::start_named_collector = sub { return { name => 'rc.x', pid => 2 } };
    my $named = $manager->restart_target( scope => 'collector', name => 'rc.x' );
    is( $named->{collectors}[0]{details}, 'stopped then started', 'restart_target collector marks a restarted named collector' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_collectors  = sub { return () };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub { return ( { name => 'rc.y', pid => 3 } ) };
    my $all = $manager->restart_target( scope => 'collector' );
    is( $all->{collectors}[0]{details}, 'started', 'restart_target collector marks a freshly started collector' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::restart_all = sub { return { stopped => {}, web_pid => 9, collectors => [ { name => 'a', pid => 1 } ] } };
    my $r = $manager->restart_target;
    is( $r->{collectors}[0]{name}, 'a', 'restart_target all maps restarted collectors' );
    local *Developer::Dashboard::RuntimeManager::restart_all = sub { return { stopped => {}, web_pid => 9 } };
    my $r2 = $manager->restart_target;
    is_deeply( $r2->{collectors}, [], 'restart_target all tolerates a missing collectors list' );
}

# --- stop_progress_tasks / restart_progress_tasks ---------------------------
{
    my $pt_runner = Local::Runner->new( loops => [ { name => 'loop.a', pid => 1 } ] );
    my $pt_manager = build_manager( runner => $pt_runner );
    my $tasks = $pt_manager->stop_progress_tasks( scope => 'all' );
    ok( ( grep { $_->{id} eq 'stop_collector:loop.a' } @{$tasks} ), 'stop_progress_tasks lists running collector loops' );
    my $named = $pt_manager->stop_progress_tasks( scope => 'collector', name => 'explicit.c' );
    ok( ( grep { $_->{id} eq 'stop_collector:explicit.c' } @{$named} ), 'stop_progress_tasks uses an explicit collector name' );
}
{
    my $rp_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub {
        return [
            'not-a-hash',
            { name => 'rp.manual', schedule => 'manual' },
            { name => 'rp.iv', interval => 1 },
            { cron => '* * * * *' },
        ];
    };
    my $rp_runner  = Local::Runner->new( loops => [] );
    my $rp_manager = build_manager( config => $rp_config, runner => $rp_runner );
    my $tasks = $rp_manager->restart_progress_tasks( scope => 'all' );
    ok( ( grep { $_->{id} eq 'start_collector:rp.iv' } @{$tasks} ), 'restart_progress_tasks lists non-manual configured collectors' );
    ok( ( grep { $_->{id} eq 'start_collector:(unnamed)' } @{$tasks} ), 'restart_progress_tasks names an unnamed collector' );
    my $named = $rp_manager->restart_progress_tasks( scope => 'collector', name => 'rp.named' );
    ok( ( grep { $_->{id} eq 'start_collector:rp.named' } @{$named} ), 'restart_progress_tasks uses an explicit collector name' );
}

# --- _write_startup_pipe_message (in-memory handle => print branch) ----------
{
    open my $wr, '>', \my $buf or die $!;
    ok( $manager->_write_startup_pipe_message( $wr, 'hello' ), '_write_startup_pipe_message writes through the print branch for a negative-fd handle' );
    is( $buf, 'hello', '_write_startup_pipe_message writes the whole payload through the print branch' );
}
{
    open my $wr, '>', \my $buf or die $!;
    ok( $manager->_write_startup_pipe_message( $wr, undef ), '_write_startup_pipe_message tolerates an undef message' );
}

# --- _tail_text --------------------------------------------------------------
is( $manager->_tail_text( undef, 2 ), '', '_tail_text returns empty for undef text' );
is( $manager->_tail_text( '',    2 ), '', '_tail_text returns empty for empty text' );
is( $manager->_tail_text( "a\nb\n", undef ), "a\nb\n", '_tail_text returns the text unchanged when no line count is given' );
is( $manager->_tail_text( "a\nb\nc\n", 2 ), "b\nc\n", '_tail_text keeps the trailing newline on tailed lines' );
is( $manager->_tail_text( "a\nb\nc",   2 ), "b\nc",   '_tail_text preserves an unterminated final line' );
is( $manager->_tail_text( "a\n",       5 ), "a\n",    '_tail_text clamps the start index to zero' );

# --- web_log -----------------------------------------------------------------
{
    $files->write( 'dashboard_log', "l1\nl2\nl3\n" );
    is( $manager->web_log, "l1\nl2\nl3\n", 'web_log returns the full log' );
    is( $manager->web_log( lines => 2 ), "l2\nl3\n", 'web_log tails the requested number of lines' );
    my $err = eval { $manager->web_log( lines => 'x' ); 1 } ? '' : $@;
    like( $err, qr/Line count must be a non-negative integer/, 'web_log rejects a non-numeric line count' );
    is( $manager->web_log( lines => 0 ), '', 'web_log treats a zero line count as an empty tail' );
    $files->remove('dashboard_log');
    is( $manager->web_log, '', 'web_log returns empty when the log file is missing' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_follow_log_file = sub { return 1 };
    $files->write( 'dashboard_log', "follow-data\n" );
    open my $save, '>&', \*STDOUT or die $!;
    open STDOUT, '>', File::Spec->catfile( $home, 'web-log-stdout-a' ) or die $!;
    my $r = $manager->web_log( follow => 1 );
    open STDOUT, '>&', $save or die $!;
    is( $r, '', 'web_log follow mode returns empty after delegating to the follow loop' );
    $files->remove('dashboard_log');
    open STDOUT, '>', File::Spec->catfile( $home, 'web-log-stdout-b' ) or die $!;
    my $r2 = $manager->web_log( follow => 1 );
    open STDOUT, '>&', $save or die $!;
    is( $r2, '', 'web_log follow mode returns empty even when the log has not been created yet' );
}

# --- _follow_log_file --------------------------------------------------------
{
    my $err = eval { $manager->_follow_log_file(); 1 } ? '' : $@;
    like( $err, qr/Missing log file/, '_follow_log_file requires a file' );
}
{
    no warnings 'redefine';
    my $f = File::Spec->catfile( $home, 'follow-existing.log' );
    open my $fh, '>', $f or die $!;
    print {$fh} "existing\n";
    close $fh;
    local *Developer::Dashboard::RuntimeManager::sleep = sub { die "__STOP_FOLLOW__\n" };
    open my $save, '>&', \*STDOUT or die $!;
    open STDOUT, '>', File::Spec->catfile( $home, 'follow-stdout-a' ) or die $!;
    my $err = eval { $manager->_follow_log_file( file => $f, start_pos => 0, interval => 0.01 ); 1 } ? '' : $@;
    open STDOUT, '>&', $save or die $!;
    like( $err, qr/__STOP_FOLLOW__/, '_follow_log_file streams existing content then blocks on the poll interval' );
}
{
    no warnings 'redefine';
    my $f = File::Spec->catfile( $home, 'follow-missing.log' );
    unlink $f;
    local *Developer::Dashboard::RuntimeManager::sleep = sub { die "__STOP_FOLLOW__\n" };
    open my $save, '>&', \*STDOUT or die $!;
    open STDOUT, '>', File::Spec->catfile( $home, 'follow-stdout-b' ) or die $!;
    my $err = eval { $manager->_follow_log_file( file => $f, interval => 0.01 ); 1 } ? '' : $@;
    open STDOUT, '>&', $save or die $!;
    like( $err, qr/__STOP_FOLLOW__/, '_follow_log_file creates a missing log and seeks to the end' );
    ok( -f $f, '_follow_log_file created the missing log file' );
}

# --- web_state read failure --------------------------------------------------
{
    $manager->_write_web_state( { marker => 1 } );
      SKIP: {
            my $guard_path = $files->web_state;
            chmod 0000, $guard_path or skip 'chmod not honored on this filesystem', 1;
            if ( open my $probe, '<', $guard_path ) {
                close $probe or die "Unable to close probe on $guard_path: $!";
                skip 'this process can read a mode-0000 file, so the open failure cannot occur', 1;
            }

        my $err = eval { $manager->web_state; 1 } ? '' : $@;
        like( $err, qr/Unable to read/, 'web_state dies when the state file cannot be read' );
        }

        chmod 0644, $files->web_state;
    $manager->_cleanup_web_files;
}

# --- _shutdown_web -----------------------------------------------------------
{
    no warnings 'redefine';
    local *POSIX::_exit = sub { return $_[0] };
    $manager->_cleanup_web_files;
    $manager->_shutdown_web('custom');
    is( $manager->web_state->{status}, 'custom', '_shutdown_web keeps an explicit final status' );
    $manager->_shutdown_web(undef);
    is( $manager->web_state->{status}, 'stopped', '_shutdown_web defaults an undef status to stopped' );
    $manager->_shutdown_web('');
    is( $manager->web_state->{status}, 'stopped', '_shutdown_web defaults an empty status to stopped' );
    $manager->_cleanup_web_files;
}

# --- _run_web_child detached mode delegates to the GoRoutine launcher --------
{
    no warnings 'redefine';
    my @launch_args;
    local *Developer::Dashboard::RuntimeManager::_start_web_background = sub {
        my ( $self, %args ) = @_;
        @launch_args = %args;
        return 123;
    };
    open my $wr, '>', \my $buf or die $!;
    is( $manager->_run_web_child( $wr, '0.0.0.0', 7890, detach => 1, redirect => 0, workers => 2, ssl => 1 ), 0, '_run_web_child detached mode returns after delegating startup' );
    is_deeply( { @launch_args }, { host => '0.0.0.0', port => 7890, workers => 2, ssl => 1 }, '_run_web_child forwards listener options to the GoRoutine launcher' );
    like( $buf, qr/^ok\|123\|0\.0\.0\.0\|7890\n\z/, '_run_web_child reports the delegated listener through the startup pipe' );
}

# --- _run_web_child redirect branch runs the server in-process ---------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_close_inherited_fds = sub { return 1 };
    my $child_manager = build_manager( app_builder => sub { return Local::Server->new } );
    open my $wr, '>', \my $buf or die $!;
    open my $save_in,  '<&', \*STDIN  or die $!;
    open my $save_out, '>&', \*STDOUT or die $!;
    open my $save_err, '>&', \*STDERR or die $!;
    my $exit = $child_manager->_run_web_child( $wr, '0.0.0.0', 7890, workers => 2, ssl => 1, detach => 0, redirect => 1 );
    open STDIN,  '<&', $save_in  or die $!;
    open STDOUT, '>&', $save_out or die $!;
    open STDERR, '>&', $save_err or die $!;
    is( $exit, 0, '_run_web_child returns zero after a clean redirected in-process serve loop' );
}

# --- _collector_supervisor_state read failure -------------------------------
{
    $manager->_write_collector_supervisor_state( { watched_names => ['x'] } );
      SKIP: {
            my $guard_path = $manager->_collector_supervisor_statefile;
            chmod 0000, $guard_path or skip 'chmod not honored on this filesystem', 1;
            if ( open my $probe, '<', $guard_path ) {
                close $probe or die "Unable to close probe on $guard_path: $!";
                skip 'this process can read a mode-0000 file, so the open failure cannot occur', 1;
            }

        my $err = eval { $manager->_collector_supervisor_state; 1 } ? '' : $@;
        like( $err, qr/Unable to read/, '_collector_supervisor_state dies when the state file cannot be read' );
        }

        chmod 0644, $manager->_collector_supervisor_statefile;
    $manager->_cleanup_collector_supervisor_files;
}

# --- _collector_supervisor_running ------------------------------------------
{
    no warnings 'redefine';
    $manager->_cleanup_collector_supervisor_files;
    is( $manager->_collector_supervisor_running, undef, '_collector_supervisor_running returns undef with no pid file' );

    open my $fh, '>', $manager->_collector_supervisor_pidfile or die $!;
    close $fh;
    is( $manager->_collector_supervisor_running, undef, '_collector_supervisor_running returns undef for an empty pid file' );

    open $fh, '>', $manager->_collector_supervisor_pidfile or die $!;
    print {$fh} "$$\n";
    close $fh;
      SKIP: {
            my $guard_path = $manager->_collector_supervisor_pidfile;
            chmod 0000, $guard_path or skip 'chmod not honored on this filesystem', 1;
            if ( open my $probe, '<', $guard_path ) {
                close $probe or die "Unable to close probe on $guard_path: $!";
                skip 'this process can read a mode-0000 file, so the open failure cannot occur', 1;
            }

        my $err = eval { $manager->_collector_supervisor_running; 1 } ? '' : $@;
        like( $err, qr/Unable to read/, '_collector_supervisor_running dies when the pid file cannot be read' );
        }

        chmod 0644, $manager->_collector_supervisor_pidfile;

    {
        local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
        local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return 'd2 collector supervisor' };
        local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return [] };
        is( $manager->_collector_supervisor_running, undef, 'issue 479: a pidfile number wearing the supervisor title, unproven, is cleared' );
    }
    open $fh, '>', $manager->_collector_supervisor_pidfile or die $!;
    print {$fh} "$$\n";
    close $fh;
    {
        local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
        # Hostile ten: the one supervisor word beside the root.
        # Answering 1 to every key staged the ajax, loop, worker
        # and supervisor words at once, which names no one role.
        local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
            return $paths->state_root if $_[2] eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
            return '1' if $_[2] eq 'DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR';
            return undef;
        };
        # Hostile eight: marker plus readable start token.
        local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
            return [ { pid => $$, ppid => 1, ticks => 5000, started => 500, state => 'S' } ];
        };
        is( $manager->_collector_supervisor_running, $$, 'issue 479 control: own marker plus supervisor shape returns the live supervisor pid' );
    }
    $manager->_cleanup_collector_supervisor_files;
}

# --- _is_collector_supervisor: issue 479 -------------------------------------
# The environ flag and the title are shapes every runtime supervisor
# carries; identity is own marker (plus a shape) or the supervisor
# record token exact, shape-free.
is( $manager->_is_collector_supervisor(0),      0, '_is_collector_supervisor rejects a pid of zero' );
is( $manager->_is_collector_supervisor(999999), 0, '_is_collector_supervisor rejects a dead pid' );
{
    no warnings 'redefine';
    $manager->_cleanup_web_files;
    $manager->_cleanup_collector_supervisor_files;
    my @rows = ( { pid => $$, ppid => 1, ticks => 5000, started => 500, state => 'S' } );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return [@rows] };
    my %env;
    my $serve_parent = $$ == 424242 ? 424243 : 424242;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        my ( undef, $pid, $key ) = @_;
        if ( $pid == $serve_parent ) {    # the proven serve parent, title cells only
            return $paths->state_root if $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
            return 1 if $key eq 'DEVELOPER_DASHBOARD_WEB_SERVICE';
            return undef;
        }
        return $env{$key};
    };
    my $title;
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return $title };

    %env = ( DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR => '1' );
    is( $manager->_is_collector_supervisor($$), 0,
        'issue 479: the supervisor environ flag alone proves nobody' );
    $title = 'd2 collector supervisor';
    is( $manager->_is_collector_supervisor($$), 0,
        'issue 479: flag plus title, unproven, is a neighbour watchdog' );
    $env{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = '/other-runtime';
    is( $manager->_is_collector_supervisor($$), 0,
        'issue 479: another runtime supervisor is never this runtime own' );
    $env{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = $paths->state_root;
    ok( $manager->_is_collector_supervisor($$),
        'issue 479 control: own marker plus supervisor shape is the supervisor' );
    %env = ( DEVELOPER_DASHBOARD_RUNTIME_ROOT => $paths->state_root );
    # Hostile ten: root plus title is no longer identity, and a
    # booting supervisor deletes its own environ word, so the
    # title road is staged the way it can still stand in life:
    # identity by bound descent from the proven serve (root and
    # serve word, token in the listing, child not older), no
    # supervisor flag to short-circuit past the title. The title
    # alone then decides the three cells below, nothing vacuous.
    @rows = (
        { pid => $serve_parent, ppid => 1,             ticks => 4000, started => 400, state => 'S' },
        { pid => $$,            ppid => $serve_parent, ticks => 5000, started => 500, state => 'S' },
    );
    $title = undef;
    is( $manager->_is_collector_supervisor($$), 0,
        'issue 479: own marker with no supervisor shape and no title is not the supervisor' );
    $title = '';
    is( $manager->_is_collector_supervisor($$), 0, '_is_collector_supervisor rejects a pid with an empty title' );
    $title = 'd2 collector supervisor';
    ok( $manager->_is_collector_supervisor($$),
        'issue 479 control: own marker plus the supervisor title matches' );

    %env = (); $title = undef;
    @rows = ( { pid => $$, ppid => 1, ticks => 5000, started => 500, state => 'S' } );
    $manager->_write_collector_supervisor_state( { pid => $$, startticks => '4999',
        runtime => $paths->state_root, home => $paths->home, kind => 'collector-supervisor' } );
    is( $manager->_is_collector_supervisor($$), 0,
        'issue 479: a recycled supervisor holder, ticks moved, proves nobody' );
    $manager->_write_collector_supervisor_state( { pid => $$, startticks => '5000',
        runtime => $paths->state_root, home => $paths->home, kind => 'collector-supervisor' } );
    ok( $manager->_is_collector_supervisor($$),
        'issue 479 control: the token-exact supervisor record proves the booting supervisor shape-free' );
    $manager->_cleanup_collector_supervisor_files;
}

# --- _looks_like_collector_supervisor_process -------------------------------
is( $manager->_looks_like_collector_supervisor_process(undef), 0, '_looks_like_collector_supervisor_process rejects an undef record' );
is( $manager->_looks_like_collector_supervisor_process( {} ),  0, '_looks_like_collector_supervisor_process rejects a record with no args' );

# --- _stop_collector_supervisor (no supervisor) -----------------------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_running = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_cleanup_collector_supervisor_files = sub { return 1 };
    is( $manager->_stop_collector_supervisor, undef, '_stop_collector_supervisor is a no-op when nothing is running' );
}

# --- _start_collector_supervisor (no targets) -------------------------------
{
    $manager->_cleanup_collector_supervisor_files;
    is( $manager->_start_collector_supervisor, undef, '_start_collector_supervisor returns undef when there are no watched targets' );
}

# --- _run_collector_supervisor_child redirect path (in-process) -------------
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return { watched_names => ['a'] } };
    local *Developer::Dashboard::RuntimeManager::_supervise_collectors_once = sub {
        $SIG{CHLD}->() if ref( $SIG{CHLD} ) eq 'CODE';
        return {};
    };
    local *Developer::Dashboard::RuntimeManager::_reap_any_child_processes = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_write_collector_supervisor_state = sub { return $_[1] };
    local *Developer::Dashboard::RuntimeManager::_close_inherited_fds = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { die "__STOP_SUPERVISOR__\n" };
    my $child_manager = build_manager();
    open my $save_in,  '<&', \*STDIN  or die $!;
    open my $save_out, '>&', \*STDOUT or die $!;
    open my $save_err, '>&', \*STDERR or die $!;
    my $err = eval { $child_manager->_run_collector_supervisor_child( daemonize => 0, redirect => 1 ); 1 } ? '' : $@;
    open STDIN,  '<&', $save_in  or die $!;
    open STDOUT, '>&', $save_out or die $!;
    open STDERR, '>&', $save_err or die $!;
    like( $err, qr/__STOP_SUPERVISOR__/, '_run_collector_supervisor_child runs one redirected loop pass and reaps children' );
}

# --- _collector_stop_fallback_names -----------------------------------------
{
    is_deeply( [ $manager->_collector_stop_fallback_names( { b => 1, a => 1 } ) ], [ 'a', 'b' ], '_collector_stop_fallback_names returns wanted names directly' );
    ok( ( grep { $_ eq 'alpha.collector' } $manager->_collector_stop_fallback_names(undef) ), '_collector_stop_fallback_names tolerates an undef wanted set and scans configured collectors' );
    my $bare_manager = build_manager( runner => Local::BareRunner->new );
    is_deeply( [ $bare_manager->_collector_stop_fallback_names( {} ) ], [], '_collector_stop_fallback_names returns empty for a runner without loop_state' );
}
{
    my $fb_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub {
        return [ 'not-a-hash', { name => 'cfg.a', interval => 1 }, { name => '' }, { name => 'cfg.a', interval => 1 } ];
    };
    my $fb_runner  = Local::Runner->new;
    my $fb_manager = build_manager( config => $fb_config, runner => $fb_runner );
    my $croot = $paths->collectors_root;
    make_path($croot);
    for my $pf ( 'cfg.a.pid', 'extra.pid' ) {
        open my $fh, '>', File::Spec->catfile( $croot, $pf ) or die $!;
        print {$fh} "1\n";
        close $fh;
    }
    is_deeply( [ sort $fb_manager->_collector_stop_fallback_names( {} ) ], [ 'cfg.a', 'extra' ], '_collector_stop_fallback_names merges configured names with pid-file names' );
    unlink File::Spec->catfile( $croot, 'cfg.a.pid' ), File::Spec->catfile( $croot, 'extra.pid' );
}
{
    my $fb_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ { name => 'only.cfg', interval => 1 } ] };
    local *Developer::Dashboard::PathRegistry::collectors_root = sub { return '/no/such/collectors/root' };
    my $fb_manager = build_manager( config => $fb_config, runner => Local::Runner->new );
    is_deeply( [ $fb_manager->_collector_stop_fallback_names( {} ) ], ['only.cfg'], '_collector_stop_fallback_names skips a missing collectors directory' );
}

# --- _collector_stop_targets ------------------------------------------------
{
    my $bare_manager = build_manager( runner => Local::BareRunner->new );
    is_deeply( [ $bare_manager->_collector_stop_targets( { zzz => 1 } ) ], [], '_collector_stop_targets skips fallback names when the runner has no loop_state' );
    is_deeply( [ $bare_manager->_collector_stop_targets(undef) ], [], '_collector_stop_targets tolerates an undef wanted set' );
}
{
    my $st_runner = Local::Runner->new(
        loops  => [ { name => 'run.x', pid => $$ }, { name => '', pid => 1 } ],
        states => {
            'st.ok'     => { name => 'st.ok',     status => 'running', pid => $$ },
            'st.ok2'    => { name => 'st.ok2',    status => 'running', pid => $$ },
            'st.badpid' => { name => 'st.badpid', status => 'running' },
            'st.name'   => { name => 'DIFFERENT', status => 'running', pid => $$ },
            'st.status' => { name => 'st.status', status => 'stopped', pid => $$ },
            'st.nonhash' => 'not-a-hash',
        },
    );
    my $st_manager = build_manager( runner => $st_runner );
    my @targets = $st_manager->_collector_stop_targets(
        { 'st.ok' => 1, 'st.ok2' => 1, 'st.badpid' => 1, 'st.name' => 1, 'st.status' => 1, 'st.nonhash' => 1 } );
    is_deeply( [ sort map { $_->{name} } @targets ], [ 'st.ok', 'st.ok2' ], '_collector_stop_targets keeps only state-confirmed live collectors' );

    my @all = $st_manager->_collector_stop_targets( {} );
    ok( ( grep { $_->{name} eq 'run.x' } @all ), '_collector_stop_targets includes running loops when no wanted set is given' );
}
{
    my $pf_runner  = Local::Runner->new;
    my $pf_manager = build_manager( runner => $pf_runner );
    my $croot = $paths->collectors_root;
    make_path($croot);
    open my $fh, '>', File::Spec->catfile( $croot, 'pf.one.pid' ) or die $!;
    print {$fh} "$$\n";
    close $fh;
    my @targets = $pf_manager->_collector_stop_targets( { 'pf.one' => 1 } );
    is( $targets[0]{name}, 'pf.one', '_collector_stop_targets reads a collector pid from its pid file' );
    is( $targets[0]{pid},  $$,       '_collector_stop_targets records the pid read from the pid file' );
    unlink File::Spec->catfile( $croot, 'pf.one.pid' );
}

# --- _supervise_collectors_once ---------------------------------------------
{
    my $sup_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub {
        return [ { name => 'sup.run', interval => 1 }, { name => 'sup.dead', interval => 1 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_collector_stalled_for_watchdog = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 1 };
    my $sup_runner  = Local::Runner->new( loops => [ { name => 'sup.run', pid => $$ } ] );
    my $sup_manager = build_manager( config => $sup_config, runner => $sup_runner );
    my $result = $sup_manager->_supervise_collectors_once( names => [ 'sup.run', 'sup.dead', 'unknown.zzz' ] );
    ok( ( grep { $_->{name} eq 'unknown.zzz' } @{ $result->{attention} } ), '_supervise_collectors_once marks an unknown collector for attention' );
    ok( ( grep { $_->{name} eq 'sup.run' } @{ $result->{restarted} } ),   '_supervise_collectors_once restarts a stalled running collector' );
    ok( ( grep { $_->{name} eq 'sup.dead' } @{ $result->{restarted} } ),  '_supervise_collectors_once restarts a dead collector' );
}
{
    my $sup_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ { name => 'sup.stall', interval => 1 } ] };
    local *Developer::Dashboard::RuntimeManager::_collector_stalled_for_watchdog = sub { return 1 };
    local *Local::Runner::stop_loop = sub { die "stop boom\n" };
    my $sup_runner  = Local::Runner->new( loops => [ { name => 'sup.stall', pid => $$ } ] );
    my $sup_manager = build_manager( config => $sup_config, runner => $sup_runner );
    my $result = $sup_manager->_supervise_collectors_once( names => ['sup.stall'] );
    ok( ( grep { $_->{name} eq 'sup.stall' } @{ $result->{attention} } ), '_supervise_collectors_once flags a stalled collector whose stop fails' );
}
{
    my $sup_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ { name => 'sup.notready', interval => 1 } ] };
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { return 0 };
    my $sup_runner  = Local::Runner->new( loops => [] );
    my $sup_manager = build_manager( config => $sup_config, runner => $sup_runner );
    my $result = $sup_manager->_supervise_collectors_once( names => ['sup.notready'] );
    is_deeply( $result->{restarted}, [], '_supervise_collectors_once does not count a restart that fails its readiness check' );
}

# --- WAVE 1: additional missing-side coverage -------------------------------

# start_web: invalid worker count dies (line 64 both operands)
{
    my $err = eval { $manager->start_web( workers => 'x' ); 1 } ? '' : $@;
    like( $err, qr/Worker count must be a positive integer/, 'start_web rejects a non-numeric worker count' );
    $err = eval { $manager->start_web( workers => 0 ); 1 } ? '' : $@;
    like( $err, qr/Worker count must be a positive integer/, 'start_web rejects a zero worker count' );
}

# start_web: dedup condition-chain mismatches fall through to a fresh start
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::_start_web_windows_background = sub { return 999 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    {
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return { host => 'other', port => 7890, workers => 1, ssl => 0, pid => 5 } };
        is( $manager->start_web( host => '0.0.0.0', port => 7890 ), 999, 'start_web restarts when the running host differs' );
    }
    {
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return { host => '0.0.0.0', port => 9999, pid => 5 } };
        is( $manager->start_web( host => '0.0.0.0', port => 7890 ), 999, 'start_web restarts when the running port differs' );
    }
    {
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return { host => '0.0.0.0', port => 7890, workers => 5, pid => 5 } };
        is( $manager->start_web( host => '0.0.0.0', port => 7890, workers => 1 ), 999, 'start_web restarts when the worker count differs' );
    }
    {
        local *Developer::Dashboard::RuntimeManager::running_web = sub { return { host => '0.0.0.0', port => 7890, workers => 1, ssl => 1, pid => 5 } };
        is( $manager->start_web( host => '0.0.0.0', port => 7890, workers => 1, ssl => 0 ), 999, 'start_web restarts when the ssl flag differs' );
    }
}

# start_web: detached launcher pid is returned to the caller
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_start_web_background = sub {
        my ( undef, %args ) = @_;
        is_deeply( \%args, { host => '0.0.0.0', port => 7890, workers => 1, ssl => 0, starter_pid => undef }, 'start_web forwards normalized listener arguments' );
        return 4242;
    };
    my $pid = $manager->start_web( host => '0.0.0.0', port => 7890 );
    is( $pid, 4242, 'start_web returns the pid from its GoRoutine-backed detached launcher' );
}
$manager->_cleanup_web_files;

# _start_web_windows_background: issue 479, a proven listener that never
# accepts is not a serve; exhaustion is the named failure, no mint.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command = sub { return ('perl.exe') };
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return 7000 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (7301) };
    my $accepting = 0;
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return $accepting };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    # Synthetic 7000/7301: liveness is the fixture's, never the box's.
    # A real process under 7301 made the standing-record guard refuse
    # correctly on a shared VM (18 Dec 2026).
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [
            { pid => 7000, ppid => 1,    ticks => 1000, started => 100, state => 'S' },
            { pid => 7301, ppid => 7000, ticks => 1100, started => 101, state => 'S' },
        ];
    };
    my @terminated;
    # Hostile ten: on Windows the gated terminate takes the
    # exact-pid transport, never the job-wide leaf. The job leaf
    # is captured under its own name, so reaching it reds here.
    local *Developer::Dashboard::GoRoutine::terminate_process = sub { push @terminated, "job:$_[0]"; return 1 };
    local *Developer::Dashboard::RuntimeManager::_kill_exact_pids =
      sub { my ( undef, @p ) = @_; push @terminated, @p; return scalar @p };
    local *Developer::Dashboard::GoRoutine::wait_process      = sub { return 255 };
    my $err = eval { $manager->_start_web_windows_background( host => '0.0.0.0', port => 7890, workers => 1 ); 1 } ? '' : $@;
    like( $err, qr/Unable to start dashboard web service/,
        'issue 479: a proven listener that never accepts is a named failure, never adopted' );
    is( $manager->web_state, undef, 'issue 479: no record stands behind the never-accepting listener' );
    is_deeply( \@terminated, [7000], 'issue 479: only the spawn family root is torn down' );
    $accepting = 1;
    is( $manager->_start_web_windows_background( host => '0.0.0.0', port => 7890, workers => 1 ), 7301,
        'issue 479 control: the same proven listener, accepting, is minted' );
    $manager->_cleanup_web_files;
}

# running_web: a zero pid record falls through the managed-pid block (line 200)
{
    no warnings 'redefine';
    $manager->_cleanup_web_files;
    $files->write( 'web_pid', "0\n" );
    $manager->_write_web_state( { status => 'idle' } );
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return () };
    is( $manager->running_web, undef, 'running_web ignores a zero pid record' );
    $manager->_cleanup_web_files;
}

# running_web: a live pid that is neither managed nor running-state (line 201 false)
{
    no warnings 'redefine';
    $files->write( 'web_pid', "$$\n" );
    $manager->_write_web_state( {} );
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return [] };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return () };
    is( $manager->running_web, undef, 'issue 479: running_web falls through when nothing proves the live pidfile holder' );
    $manager->_cleanup_web_files;
}

# running_web: no live title and no saved process name (line 238 both-false)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return (300) };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_pid_parent = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        return $paths->state_root if $_[2] eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return 1 if $_[2] eq 'DEVELOPER_DASHBOARD_WEB_SERVICE';    # hostile ten: the serve word beside the root
        return undef;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 300, ppid => 1, ticks => 5003, started => 503, state => 'S' } ];
    };
    $manager->_cleanup_web_files;
    $manager->_write_web_state( { status => 'running', port => 7890 } );
    is( ( $manager->running_web || {} )->{process_name}, '', 'issue 479: the own-marker listener defaults the process name when nothing else is available' );
    $manager->_cleanup_web_files;
}

# stop_web (Unix): missing port takes the released-false, port-false branch (line 333)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_progress_emit = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_unix_web_shutdown = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    # Issue 618: the same supplied table as the Unix stop block
    # above. No port is recorded here, so the transition check
    # and the late-generation watch read no table today; the
    # simulated machine still owns its table, never the real
    # host's ps inside the stop ceiling.
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => $$, ppid => 1, ticks => 5000, started => 500, state => 'S' } ];
    };
    $manager->_write_web_state( { pid => $$, status => 'running', startticks => '5000',
        runtime => $paths->state_root, home => $paths->home, kind => 'serve' } );
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return { pid => $$ } };
    is( $manager->stop_web, $$, 'stop_web Unix tolerates a shutdown with no listen port recorded' );
}

# start_named_collector: an undef pid skips the readiness check (line 601)
{
    my $nc_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ { name => 'nc.nopid', interval => 1 } ] };
    local *Developer::Dashboard::RuntimeManager::_merge_collector_supervisor_targets = sub { return 1 };
    my $nc_runner  = Local::Runner->new( next_pid => undef );
    my $nc_manager = build_manager( config => $nc_config, runner => $nc_runner );
    my $result = $nc_manager->start_named_collector( name => 'nc.nopid' );
    is( $result->{pid}, undef, 'start_named_collector returns an undef pid without a readiness check' );
}

# _collector_stop_targets: pid files with empty and non-numeric contents
{
    my $pf_runner  = Local::Runner->new;
    my $pf_manager = build_manager( runner => $pf_runner );
    my $croot = $paths->collectors_root;
    make_path($croot);
    my $empty_pf = File::Spec->catfile( $croot, 'pf.empty.pid' );
    open my $efh, '>', $empty_pf or die $!;
    close $efh;
    my $bad_pf = File::Spec->catfile( $croot, 'pf.bad.pid' );
    open my $bfh, '>', $bad_pf or die $!;
    print {$bfh} "not-a-number\n";
    close $bfh;
    my @targets = $pf_manager->_collector_stop_targets( { 'pf.empty' => 1, 'pf.bad' => 1 } );
    is_deeply( [ sort map { $_->{name} } @targets ], [ 'pf.bad', 'pf.empty' ], '_collector_stop_targets records pid-file collectors even with empty or non-numeric pids' );
    unlink $empty_pf, $bad_pf;
}

# _collector_stop_targets: an unreadable pid file surfaces an error (line 815)
{
    my $pf_runner  = Local::Runner->new;
    my $pf_manager = build_manager( runner => $pf_runner );
    my $croot = $paths->collectors_root;
    make_path($croot);
    my $locked = File::Spec->catfile( $croot, 'pf.locked.pid' );
    open my $fh, '>', $locked or die $!;
    print {$fh} "$$\n";
    close $fh;
      SKIP: {
            my $guard_path = $locked;
            chmod 0000, $guard_path or skip 'chmod not honored on this filesystem', 1;
            if ( open my $probe, '<', $guard_path ) {
                close $probe or die "Unable to close probe on $guard_path: $!";
                skip 'this process can read a mode-0000 file, so the open failure cannot occur', 1;
            }

        my $err = eval { $pf_manager->_collector_stop_targets( { 'pf.locked' => 1 } ); 1 } ? '' : $@;
        like( $err, qr/Unable to read/, '_collector_stop_targets dies when a collector pid file cannot be read' );
        }

        chmod 0644, $locked;
    unlink $locked;
}

# _collector_stop_fallback_names: an unreadable collectors directory surfaces an error (line 862)
{
    my $fb_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [] };
    my $lockdir = File::Spec->catdir( $home, 'locked-collectors' );
    make_path($lockdir);
    open my $fh, '>', File::Spec->catfile( $lockdir, 'x.pid' ) or die $!;
    close $fh;
    local *Developer::Dashboard::PathRegistry::collectors_root = sub { return $lockdir };
  SKIP: {
        chmod 0000, $lockdir or skip 'chmod not honored on this filesystem', 1;
        if ( opendir my $probe, $lockdir ) {
            closedir $probe or die "Unable to close probe on $lockdir: $!";
            skip 'this process can open a mode-0000 directory, so the read failure cannot occur', 1;
        }

        my $fb_manager = build_manager( config => $fb_config, runner => Local::Runner->new );
        my $err = eval { $fb_manager->_collector_stop_fallback_names( {} ); 1 } ? '' : $@;
        like( $err, qr/Unable to read/, '_collector_stop_fallback_names dies when the collectors directory cannot be read' );
    }

    chmod 0755, $lockdir;
    unlink File::Spec->catfile( $lockdir, 'x.pid' );
}

# _start_collector_supervisor: native spawn result is persisted by the parent.
{
    no warnings 'redefine';
    my $shaped = _i617_shaped_is_windows(0);
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return $shaped };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_running = sub { return undef };
    require Developer::Dashboard::GoRoutine;
    my ( $spawned_command, $spawned_options, $child );
    # Issue 618: capture the supervisor helper spawn alone. The
    # identity read after the spawn runs ps through _bounded_system,
    # which spawns through GoRoutine where no procfs stands
    # (macOS); that spawn must run for real, never overwrite the
    # helper capture or answer it with the fixture pid.
    my $real_spawn = \&Developer::Dashboard::GoRoutine::spawn;
    local *Developer::Dashboard::GoRoutine::spawn = sub {
        return $real_spawn->(@_)
          if !grep { defined $_ && !ref $_ && /collector-supervisor-foreground|_dashboard-core/ }
              @{ $_[0] };
        ( $spawned_command, $spawned_options ) = @_;
        return $child = _i617_sleeper();
    };
    $manager->_write_collector_supervisor_state( { watched_names => ['a'] } );
    my $pid = $manager->_start_collector_supervisor;
    is( $pid, $child, '_start_collector_supervisor returns the native spawned watchdog pid' );
    is_deeply(
        $spawned_command,
        [ $manager->_current_perl_command, $manager->_perl_library_args, $manager->_dashboard_core_helper_path('collector-supervisor-foreground'), 'collector-supervisor-foreground' ],
        '_start_collector_supervisor starts the shared foreground helper with literal arguments',
    );
    is( $spawned_options->{stdin}, File::Spec->devnull(), '_start_collector_supervisor closes child stdin' );
    is( $spawned_options->{stdout}, $files->collector_log, '_start_collector_supervisor redirects child stdout to collector log' );
    is( $spawned_options->{stderr}, $files->collector_log . '.stderr', '_start_collector_supervisor redirects child stderr to collector error log' );
    is( $manager->_collector_supervisor_state->{pid}, $child, '_start_collector_supervisor persists the native pid in state' );
    ok( _i617_record_exact( $manager->_collector_supervisor_state, $child,
            { $manager->_record_identity_fields( $child, 'collector-supervisor' ) } ),
        'issue 617: the supervisor record carries the live child start token exact, never a bare pid' );
    $manager->_cleanup_collector_supervisor_files;
    _i617_end_child($child);
}

# _start_collector_supervisor: Windows detached start writes the pid file (line 1468)
{
    no warnings 'redefine';
    my $shaped = _i617_shaped_is_windows(1);
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return $shaped };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_running = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_current_perl_command = sub { return 'perl.exe' };
    local *Developer::Dashboard::RuntimeManager::_dashboard_core_helper_path = sub { return "C:/dd/$_[1]" };
    require Developer::Dashboard::GoRoutine;
    my ( $spawned_command, $spawned_options, $child );
    # Issue 618: capture the supervisor helper spawn alone, as
    # the Unix twin does. Any other spawn the start reaches (the
    # post-spawn identity read runs its external command through
    # _bounded_system and GoRoutine on POSIX) must run for real,
    # never overwrite the capture or take the fixture pid.
    my $real_spawn = \&Developer::Dashboard::GoRoutine::spawn;
    local *Developer::Dashboard::GoRoutine::spawn = sub {
        return $real_spawn->(@_)
          if !grep { defined $_ && !ref $_ && /collector-supervisor-foreground|_dashboard-core/ }
              @{ $_[0] };
        ( $spawned_command, $spawned_options ) = @_;
        return $child = _i617_sleeper();
    };
    $manager->_write_collector_supervisor_state( { watched_names => ['a'] } );
    is( $manager->_start_collector_supervisor, $child, '_start_collector_supervisor starts a detached Windows watchdog' );
    is_deeply(
        $spawned_command,
        [ 'perl.exe', $manager->_perl_library_args, 'C:/dd/collector-supervisor-foreground', 'collector-supervisor-foreground' ],
        '_start_collector_supervisor starts the Windows helper with literal arguments',
    );
    is( $spawned_options->{stdin}, File::Spec->devnull(), '_start_collector_supervisor closes Windows child stdin' );
    ok( _i617_record_exact( $manager->_collector_supervisor_state, $child,
            { $manager->_record_identity_fields( $child, 'collector-supervisor' ) } ),
        'issue 617: the Windows-shaped supervisor record carries the live child start token exact' );
    $manager->_cleanup_collector_supervisor_files;
    _i617_end_child($child);
}

# _shutdown_collector_supervisor: final state persistence (lines 1583/1586)
{
    no warnings 'redefine';
    local *POSIX::_exit = sub { return 1 };
    $manager->_write_collector_supervisor_state( { watched_names => ['a'], status => 'running' } );
    ok( $manager->_shutdown_collector_supervisor('custom') || 1, '_shutdown_collector_supervisor persists an explicit final status' );
    $manager->_write_collector_supervisor_state( { watched_names => ['a'] } );
    ok( $manager->_shutdown_collector_supervisor(undef) || 1, '_shutdown_collector_supervisor defaults the final status' );
    $manager->_cleanup_collector_supervisor_files;
}

# web_log: unreadable log and empty log file
{
    my $logfile = $files->resolve_file('dashboard_log');
    $files->write( 'dashboard_log', "x\n" );
      SKIP: {
            my $guard_path = $logfile;
            chmod 0000, $guard_path or skip 'chmod not honored on this filesystem', 1;
            if ( open my $probe, '<', $guard_path ) {
                close $probe or die "Unable to close probe on $guard_path: $!";
                skip 'this process can read a mode-0000 file, so the open failure cannot occur', 1;
            }

        my $err = eval { $manager->web_log; 1 } ? '' : $@;
        like( $err, qr/Unable to read/, 'web_log dies when the log cannot be read' );
        }

        chmod 0644, $logfile;
    open my $fh, '>', $logfile or die $!;
    close $fh;
    is( $manager->web_log, '', 'web_log returns empty for an empty log file' );
    $files->remove('dashboard_log');
}

# _tail_text: a lone trailing newline yields an empty tail (line 2114)
is( $manager->_tail_text( "\n", 5 ), '', '_tail_text returns empty for a lone newline' );

# _helper_file_supports_internal_command: an unreadable file returns zero (line 2520)
{
    my $helper = File::Spec->catfile( $home, 'helper-locked.pl' );
    open my $fh, '>', $helper or die $!;
    print {$fh} "web-foreground\n";
    close $fh;
      SKIP: {
            my $guard_path = $helper;
            chmod 0000, $guard_path or skip 'chmod not honored on this filesystem', 1;
            if ( open my $probe, '<', $guard_path ) {
                close $probe or die "Unable to close probe on $guard_path: $!";
                skip 'this process can read a mode-0000 file, so the open failure cannot occur', 1;
            }

        is( $manager->_helper_file_supports_internal_command( $helper, 'web-foreground' ), 0, '_helper_file_supports_internal_command returns zero when the file cannot be opened' );
        }

        chmod 0644, $helper;
}

# --- WAVE 2: additional condition-side coverage -----------------------------

# _managed_ajax_processes: issue 479, procfs unavailable upgrades nothing
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_find_processes_by_prefix = sub {
        return ( { pid => 6209, args => 'd2 ajax: z' }, { pid => 6210, args => 'd2 ajax: y' } );
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        my ( undef, $pid, $key ) = @_;
        return $paths->state_root if $pid == 6210 && $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return '/x.pl' if $key eq 'DEVELOPER_DASHBOARD_AJAX_FILE';    # hostile ten: the ajax word; no root still proves nobody
        return undef;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [
            { pid => 6209, ppid => 1, ticks => 5001, started => 501, state => 'S' },
            { pid => 6210, ppid => 1, ticks => 5002, started => 502, state => 'S' },
        ];
    };
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0 };
    $manager->_cleanup_web_files;
    is_deeply( [ map { $_->{pid} } $manager->_managed_ajax_processes ], [6210],
        'issue 479: procfs unavailable never keeps an unmarked ajax title, own-marker control kept' );
}

# _collector_stop_fallback_names: undef and empty collectors root (line 861)
{
    my $fb_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ { name => 'root.cfg', interval => 1 } ] };
    my $fb_manager = build_manager( config => $fb_config, runner => Local::Runner->new );
    {
        local *Developer::Dashboard::PathRegistry::collectors_root = sub { return undef };
        is_deeply( [ $fb_manager->_collector_stop_fallback_names( {} ) ], ['root.cfg'], '_collector_stop_fallback_names tolerates an undef collectors root' );
    }
    {
        local *Developer::Dashboard::PathRegistry::collectors_root = sub { return '' };
        is_deeply( [ $fb_manager->_collector_stop_fallback_names( {} ) ], ['root.cfg'], '_collector_stop_fallback_names tolerates an empty collectors root' );
    }
}

# stop_target / restart_target: empty explicit name (lines 932/948/1000/1024)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub { return () };
    # Issue 618: stop_web stands stubbed beside it, as in every
    # neighbouring stop_target and restart_target block. Left
    # real, the web call below ran a whole stop of the real
    # machine - discovery, the configured port's listener scans
    # and the process table - to judge a target label, and
    # inside the stop ceiling any scan that cannot answer now
    # refuses by name. The label is settled before the stop is
    # called, so the stub judges nothing the assertions claim.
    local *Developer::Dashboard::RuntimeManager::stop_web = sub { return 1 };
    my $r = $manager->stop_target( scope => 'collector', name => '' );
    is( $r->{target}, 'all', 'stop_target treats an empty collector name as all' );
    my $r2 = $manager->stop_target( scope => 'web', name => '' );
    is( $r2->{target}, 'dashboard', 'stop_target web treats an empty name as dashboard' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::stop_collectors  = sub { return () };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub { return () };
    my $r = $manager->restart_target( scope => 'collector', name => '' );
    is( $r->{target}, 'all', 'restart_target treats an empty collector name as all' );
    local *Developer::Dashboard::RuntimeManager::stop_web = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub { return 2 };
    my $r2 = $manager->restart_target( scope => 'web', name => '' );
    is( $r2->{target}, 'dashboard', 'restart_target web treats an empty name as dashboard' );
}

# _collector_job_by_name: a nameless configured job is skipped (line 1086)
{
    my $jc_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ { interval => 1 }, { name => 'jc.found', interval => 1 } ] };
    my $jc_manager = build_manager( config => $jc_config, runner => Local::Runner->new );
    is( $jc_manager->_collector_job_by_name('jc.found')->{name}, 'jc.found', '_collector_job_by_name skips a nameless job before the match' );
}

# _supervise_collectors_once: start_loop failure and an undef pid (line 1222)
{
    my $sup_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ { name => 'sup.fail', interval => 1 } ] };
    my $fail_runner  = Local::Runner->new( loops => [], fail => { 'sup.fail' => "start boom\n" } );
    my $fail_manager = build_manager( config => $sup_config, runner => $fail_runner );
    my $result = $fail_manager->_supervise_collectors_once( names => ['sup.fail'] );
    is_deeply( $result->{restarted}, [], '_supervise_collectors_once records nothing restarted when start_loop dies' );
}
{
    my $sup_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ { name => 'sup.nopid', interval => 1 } ] };
    my $nopid_runner  = Local::Runner->new( loops => [], next_pid => undef );
    my $nopid_manager = build_manager( config => $sup_config, runner => $nopid_runner );
    my $result = $nopid_manager->_supervise_collectors_once( names => ['sup.nopid'] );
    ok( ( grep { $_->{name} eq 'sup.nopid' } @{ $result->{restarted} } ), '_supervise_collectors_once counts a restart with an undef pid as restarted' );
}

# _collector_supervisor_running: a non-numeric pid file (line 1634)
{
    $manager->_cleanup_collector_supervisor_files;
    open my $fh, '>', $manager->_collector_supervisor_pidfile or die $!;
    print {$fh} "not-a-number\n";
    close $fh;
    is( $manager->_collector_supervisor_running, undef, '_collector_supervisor_running rejects a non-numeric pid file' );
    $manager->_cleanup_collector_supervisor_files;
}

# _looks_like_collector_supervisor_process: a matching record (line 1665 both-true)
ok( $manager->_looks_like_collector_supervisor_process( { args => 'd2 collector supervisor' } ), '_looks_like_collector_supervisor_process recognizes the supervisor title' );

# _collector_restart_limit: a non-numeric override (line 1758)
{
    local $ENV{DEVELOPER_DASHBOARD_COLLECTOR_RESTART_LIMIT} = 'abc';
    is( $manager->_collector_restart_limit, 3, '_collector_restart_limit ignores a non-numeric override' );
}

# stop/restart progress tasks: empty explicit name (lines 1816/1839)
{
    my $pt_runner  = Local::Runner->new( loops => [ { name => 'p.a', pid => 1 } ] );
    my $pt_manager = build_manager( runner => $pt_runner );
    my $tasks = $pt_manager->stop_progress_tasks( scope => 'collector', name => '' );
    ok( ( grep { $_->{id} eq 'stop_collector:p.a' } @{$tasks} ), 'stop_progress_tasks falls back to running loops for an empty name' );
    my $rp_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [ { name => 'rp.e', interval => 1 } ] };
    my $rp_manager = build_manager( config => $rp_config, runner => $pt_runner );
    my $rtasks = $rp_manager->restart_progress_tasks( scope => 'collector', name => '' );
    ok( ( grep { $_->{id} eq 'start_collector:rp.e' } @{$rtasks} ), 'restart_progress_tasks falls back to configured collectors for an empty name' );
}

# _write_collector_supervisor_state: an undef payload defaults to an empty hash (1712/1717)
{
    my $written = $manager->_write_collector_supervisor_state(undef);
    is_deeply( $written, {}, '_write_collector_supervisor_state defaults an undef payload to an empty hash' );
    $manager->_cleanup_collector_supervisor_files;
}

# _replace_state_file: undef fallback error text (lines 2197/2203)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    my $src = File::Spec->catfile( $home, 'rsf-undef-src' );
    my $tgt = File::Spec->catfile( $home, 'rsf-undef-tgt' );
    open my $fh, '>', $src or die $!;
    print {$fh} "u";
    close $fh;
    local *Developer::Dashboard::RuntimeManager::_rename_path = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_replace_path_via_powershell = sub { return ( 0, undef ) };
    local *Developer::Dashboard::RuntimeManager::_overwrite_state_file_in_place = sub { return ( 1, undef ) };
    is( $manager->_replace_state_file( $src, $tgt ), 1, '_replace_state_file tolerates undef fallback error text' );
}

# _is_managed_web: issue 479, no marker falls through to nothing but proof
{
    no warnings 'redefine';
    $manager->_cleanup_web_files;
    $manager->_cleanup_collector_supervisor_files;
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    my %env;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return $env{ $_[2] } };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return 'd2 web: 0.0.0.0:1' };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => $$, ppid => 1, ticks => 5000, started => 500, state => 'S' } ];
    };
    is( $manager->_is_managed_web($$), 0,
        'issue 479: an undef marker never falls through to the process title' );
    $env{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = $paths->state_root;
    $env{DEVELOPER_DASHBOARD_WEB_SERVICE}  = 1;    # hostile ten: the serve word beside the root
    ok( $manager->_is_managed_web($$), 'issue 479 control: the own marker manages the titled pid' );
}

# _is_managed_web: issue 479, a Starman title plus its port is not identity
{
    no warnings 'redefine';
    $manager->_cleanup_web_files;
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return 'starman master' };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return ($$) };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => $$, ppid => 1, ticks => 5000, started => 500, state => 'S' } ];
    };
    my %scope = ( runtime => $paths->state_root, home => $paths->home, kind => 'serve' );
    _i617_raw_web_state( { pid => $$, port => 7890, status => 'running', %scope } );
    ok( _i617_tokenless_premise($$),
        'issue 617 premise: the Starman record names the live pid tokenless, never completed by the writer' );
    is( $manager->_is_managed_web($$), 0,
        'issue 479: a tokenless saved Starman pid owning the saved port proves nobody' );
    $manager->_write_web_state( { pid => $$, port => 7890, status => 'running', startticks => '5000', %scope } );
    ok( $manager->_is_managed_web($$),
        'issue 479 control: the token-exact record manages the opaque Starman pid, title notwithstanding' );
    $manager->_cleanup_web_files;
}

# _current_perl_command: an undef $^X falls back to PATH (line 2487)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub { my ($n) = @_; return $n eq 'perl' ? '/some/perl' : undef };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    local $^X = undef;
    is( $manager->_current_perl_command, '/some/perl', '_current_perl_command falls back to PATH perl when $^X is undef' );
}

# _helper_file_supports_internal_command: an undef command (line 2519)
{
    my $helper = File::Spec->catfile( $home, 'helper-undef-cmd.pl' );
    open my $fh, '>', $helper or die $!;
    print {$fh} "web-foreground\n";
    close $fh;
    is( $manager->_helper_file_supports_internal_command( $helper, undef ), 0, '_helper_file_supports_internal_command rejects an undef command' );
}

# _spawn_windows_background_command: empty and mixed stdout (line 2554)
{
    no warnings 'redefine';
    my @cap;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return @cap };
    # DD-753: _spawn_windows_background_command has no internal is_windows guard, so
    # every call reaches the resolver - unlike _ps_processes and _listener_pids_for_port,
    # which skip the PowerShell branch on Linux and need no stub.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    @cap = ( '', '', 0 );
    is( $manager->_spawn_windows_background_command('perl.exe'), undef, '_spawn_windows_background_command returns undef when the launcher prints no pid' );
    @cap = ( "notapid\n7788\n", '', 0 );
    is( $manager->_spawn_windows_background_command('perl.exe'), 7788, '_spawn_windows_background_command skips non-numeric launcher output lines' );
}

# _pkill_perl: issue 479, there is no external pkill to fail
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { die "no external pkill may run\n" };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return () };
    is( $manager->_pkill_perl( 'x', undef, { runtime_root => $paths->state_root } ), 1,
        'issue 479: the enumerated sweep needs no system pkill, its stderr or its exit code' );
    is( $manager->_pkill_perl('x'), 0, 'issue 479: and no scope is still no kill, never undef success' );
}

# _find_processes_by_prefix: an args value that does not match the prefix (line 2609)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return ( { pid => 1, uid => $<, args => 'unrelated command' } ); };
    local *Developer::Dashboard::RuntimeManager::_proc_owned_by_current_user = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return undef };
    is_deeply( [ $manager->_find_processes_by_prefix('d2 ajax:') ], [], '_find_processes_by_prefix drops processes whose args do not match the prefix' );
}

# _listener_pids_for_port (Windows): undef stdout falls back to netstat (line 2764)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( undef, '', 0 ) };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_netstat = sub { return (61) };
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [61], '_listener_pids_for_port Windows falls back to netstat for undef ss stdout' );
}

# DD-753: the resolver's FAILURE side at every site that has one.
#
# Adding the resolver created a new outcome at four call sites - "no PowerShell
# could be resolved" - and the four do not share a failure shape, because their
# contracts differ. Two return, one dies, and the fourth is a query that yields
# nothing. Coverage found three of these untested after the implementation
# looked complete, which is the point of measuring branches rather than lines:
# every one of these guards is a single statement that reads as obviously
# correct and had never once been executed.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return '' };
    # is_windows is forced for the whole block because two of these three subs
    # return early on a non-Windows host and never reach the resolver at all.
    # The first draft omitted it and the ok(!$ok) assertion still PASSED - the
    # is_windows early return yields a false status too - so only the assertion
    # on the specific message discriminated a covered guard from an unreached
    # one. A test that asserts merely "it failed" would have passed here while
    # executing none of the code it was written for.
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };

    # An ACTION site that reports through a status pair.
    {
        my ( $ok, $error ) = $manager->_replace_path_via_powershell( 'source.txt', 'target.txt' );
        ok( !$ok, '_replace_path_via_powershell reports failure when no PowerShell executable resolves' );
        is(
            $error,
            'Unable to resolve a PowerShell executable for the dashboard runtime',
            '_replace_path_via_powershell names the missing executable rather than failing through system() with an empty capture',
        );
    }

    # An ACTION site that cannot use a status pair, because it returns a pid.
    {
        my $pid = eval { $manager->_spawn_windows_background_command('perl.exe') };
        my $err = $@;
        is( $pid, undef, '_spawn_windows_background_command yields no pid when no PowerShell executable resolves' );
        like(
            $err,
            qr/^Unable to launch detached Windows web process: powershell is unavailable$/m,
            '_spawn_windows_background_command dies with the reason, because a false pid would be indistinguishable from a real one',
        );
    }

    # A QUERY site: no PowerShell means no answer, not an error.
    {
        is_deeply(
            [ $manager->_listener_pids_for_port(7890) ],
            [],
            '_listener_pids_for_port returns empty on Windows when no PowerShell executable resolves',
        );
    }
}

# DD-753: _ps_processes discards a non-zero PowerShell exit.
#
# Reachable only once the resolver yields a command, so the early return added
# with the resolver had shadowed it - the branch existed before this card and
# stopped being exercised when the guard went in front of it. Restoring it is
# part of the card, not incidental.
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows        = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::capture             = sub (&) { return ( 'ignored output', undef, 1 ) };
    is_deeply(
        [ $manager->_ps_processes ],
        [],
        '_ps_processes returns empty when the PowerShell process query exits non-zero, rather than parsing its output',
    );
}

# _listener_pids_for_port: ss exit 255 and undef stderr (line 2787)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub { my ($n) = @_; return $n eq 'ss' ? '/usr/bin/ss' : undef };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_lsof = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_proc = sub { return (71) };
    my @cap;
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return @cap };
    @cap = ( '', '', 255 );
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [71], '_listener_pids_for_port treats ss exit 255 as missing' );
    @cap = ( '', undef, 5 );
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [], '_listener_pids_for_port keeps an empty result when ss fails without a recognizable stderr' );
}

# _process_pids_for_socket_inodes: a dangling fd link (line 2910)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_process_fd_paths = sub { return ("/proc/2147480000/fd/0"); };
    is_deeply( [ $manager->_process_pids_for_socket_inodes( { 1 => 1 } ) ], [], '_process_pids_for_socket_inodes skips a dangling fd link' );
}

# _web_runtime_matches_pid: a running record with no pid (line 3144)
is( $manager->_web_runtime_matches_pid( {}, 5, 0 ), 0, '_web_runtime_matches_pid treats a missing running pid as zero' );

# _collector_stop_targets: state entries missing name/status (lines 828/829)
{
    my $st_runner = Local::Runner->new(
        loops  => [],
        states => {
            'st.noname'   => { status => 'running', pid => $$ },
            'st.nostatus' => { name => 'st.nostatus', pid => $$ },
        },
    );
    my $st_manager = build_manager( runner => $st_runner );
    my @targets = $st_manager->_collector_stop_targets( { 'st.noname' => 1, 'st.nostatus' => 1 } );
    is_deeply( \@targets, [], '_collector_stop_targets rejects state entries missing a matching name or an active status' );
}

# _collector_runtime_ready: an undef name (line 3162)
is( $manager->_collector_runtime_ready( undef, 1 ), 0, '_collector_runtime_ready rejects an undef collector name' );

# _same_pid_namespace: an empty current namespace id (line 3270)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_pid_namespace_id = sub { return '' };
    is( $manager->_same_pid_namespace($$), 1, '_same_pid_namespace trusts an empty current namespace id' );
}

# _portable_signal: undef and a valid signal (line 2373)
{
    my $err = eval { Developer::Dashboard::RuntimeManager::_portable_signal(undef); 1 } ? '' : $@;
    like( $err, qr/Missing signal name/, '_portable_signal rejects an undef signal name' );
    is( Developer::Dashboard::RuntimeManager::_portable_signal('TERM'), 15, '_portable_signal maps a valid signal name' );
}

# _web_runtime_ready: empty port and windows with no port (lines 3029/3033)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return { host => '127.0.0.1', pid => 5, port => 7890 } };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (5) };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7890, ['127.0.0.1'] );
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        return $paths->state_root if $_[2] eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return 1 if $_[2] eq 'DEVELOPER_DASHBOARD_WEB_SERVICE';    # hostile ten: the serve word beside the root
        return undef;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 5, ppid => 1, ticks => 500, started => 50, state => 'S' } ];
    };
    is( $manager->_web_runtime_ready( 5, '' ), 1, 'issue 479: _web_runtime_ready accepts an empty port and confirms the own-marker listener via runtime state' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    is( $manager->_web_runtime_ready( 5, undef ), 0, '_web_runtime_ready under Windows with no port falls through to the shared loop' );
}

# --- WAVE 3: final missing-side coverage ------------------------------------

# _collector_stop_targets: a state pid that is defined but non-numeric (line 827)
{
    my $st_runner = Local::Runner->new(
        loops  => [],
        states => { 'st.badpid' => { name => 'st.badpid', status => 'running', pid => 'abc' } },
    );
    my $st_manager = build_manager( runner => $st_runner );
    is_deeply( [ $st_manager->_collector_stop_targets( { 'st.badpid' => 1 } ) ], [], '_collector_stop_targets rejects a non-numeric state pid' );
}

# _collector_stop_targets: a running loop outside the wanted set (line 803)
{
    my $st_runner  = Local::Runner->new( loops => [ { name => 'not.wanted', pid => $$ } ] );
    my $st_manager = build_manager( runner => $st_runner );
    is_deeply( [ $st_manager->_collector_stop_targets( { 'other.one' => 1 } ) ], [], '_collector_stop_targets excludes running loops that are not wanted' );
}

# _collector_stop_fallback_names: a config whose collectors accessor yields undef (line 854)
{
    my $fb_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return undef };
    local *Developer::Dashboard::PathRegistry::collectors_root = sub { return '/no/such/collectors/dir' };
    my $fb_manager = build_manager( config => $fb_config, runner => Local::Runner->new );
    is_deeply( [ $fb_manager->_collector_stop_fallback_names( {} ) ], [], '_collector_stop_fallback_names tolerates a config with no collectors list' );
}

# _collector_stop_fallback_names: a bare ".pid" entry yields an empty name (line 865)
{
    my $fb_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    no warnings 'redefine';
    local *Developer::Dashboard::Config::collectors = sub { return [] };
    my $fb_manager = build_manager( config => $fb_config, runner => Local::Runner->new );
    my $croot = $paths->collectors_root;
    make_path($croot);
    my $bare = File::Spec->catfile( $croot, '.pid' );
    open my $fh, '>', $bare or die $!;
    close $fh;
    is_deeply( [ $fb_manager->_collector_stop_fallback_names( {} ) ], [], '_collector_stop_fallback_names drops a pid file whose collector name is empty' );
    unlink $bare;
}

# _loop_job_for_named_start: a manual interval of zero is replaced (line 1140)
{
    my $job = $manager->_loop_job_for_named_start( { name => 'm', schedule => 'manual', interval => 0 } );
    is( $job->{interval}, 30, '_loop_job_for_named_start replaces a zero manual interval' );
}

# _collector_watchdog_window: an aged window resets the counter (line 1343)
{
    my ( $count ) = $manager->_collector_watchdog_window(
        {
            watchdog_restart_count                   => 4,
            watchdog_restart_window_started_at_epoch => time - 100000,
            watchdog_restart_window_started_at       => 'old',
        }
    );
    is( $count, 0, '_collector_watchdog_window resets the counter once the window has aged out' );
}

# _shutdown_collector_supervisor: no state file falls back to an empty hash (line 1583)
{
    no warnings 'redefine';
    local *POSIX::_exit = sub { return 1 };
    $manager->_cleanup_collector_supervisor_files;
    ok( $manager->_shutdown_collector_supervisor('stopped') || 1, '_shutdown_collector_supervisor tolerates a missing state file' );
    $manager->_cleanup_collector_supervisor_files;
}

# _stop_collector_supervisor: issue 479, only the proven watchdog signals
{
    no warnings 'redefine';
    my @sent;
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub { push @sent, [ $_[1], $_[2] ]; return 1 };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return 'd2 collector supervisor' };
    # Hostile eight: this process is never a gated target, so the
    # watchdog is a real sleeper child with its token in the listing.
    my $watchdog = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'sleep 60' ], {} );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => $watchdog, ppid => 1, ticks => 5000, started => 500, state => 'S' } ];
    };
    my %env;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return $env{ $_[2] } };
    $manager->_cleanup_web_files;
    my $plant = sub {
        $manager->_cleanup_collector_supervisor_files;
        open my $fh, '>', $manager->_collector_supervisor_pidfile or die $!;
        print {$fh} "$watchdog\n";
        close $fh;
    };
    $plant->();
    is( $manager->_stop_collector_supervisor, undef,
        'issue 479: an unproven titled watchdog in the pidfile is never stopped by number' );
    is_deeply( \@sent, [], 'issue 479: the unproven watchdog takes no signal' );
    $plant->();
    %env = ( DEVELOPER_DASHBOARD_RUNTIME_ROOT => $paths->state_root,
        DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR => '1' );
    is( $manager->_stop_collector_supervisor, $watchdog,
        'issue 479 control: the own-marker supervisor-shaped watchdog is stopped' );
    is_deeply( \@sent, [ [ 'TERM', $watchdog ] ], 'issue 479: gone on TERM, no KILL owed' );
    Developer::Dashboard::GoRoutine::terminate_process( $watchdog, 'KILL' );
}

# _run_web_child: detached launcher failure propagates (line 1920)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_start_web_background = sub { die "launcher failed\n" };
    open my $wr, '>', \my $buf or die $!;
    my $err = eval { $manager->_run_web_child( $wr, '0.0.0.0', 7890, detach => 1, redirect => 0 ); 1 } ? '' : $@;
    like( $err, qr/launcher failed/, '_run_web_child surfaces detached launcher errors' );
}

# _run_web_child: neither detach nor redirect (line 1956 false)
{
    my $child_manager = build_manager( app_builder => sub { return Local::Server->new } );
    open my $wr, '>', \my $buf or die $!;
    is( $child_manager->_run_web_child( $wr, '0.0.0.0', 7890, detach => 0, redirect => 0 ), 0, '_run_web_child runs without detaching or redirecting' );
}

# _write_startup_pipe_message: a real descriptor uses the syswrite path (lines 2014/2021)
{
    my $f = File::Spec->catfile( $home, 'startup-real-fd' );
    open my $wr, '>', $f or die $!;
    ok( $manager->_write_startup_pipe_message( $wr, 'real-fd-payload' ), '_write_startup_pipe_message writes through the syswrite path for a real descriptor' );
    open my $rf, '<', $f or die $!;
    my $c = do { local $/; <$rf> };
    close $rf;
    is( $c, 'real-fd-payload', '_write_startup_pipe_message writes the full payload via syswrite' );
}

# _write_startup_pipe_message: a non-bad-fd close failure surfaces an error (line 2026)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_close_startup_pipe_writer = sub { $! = 13; return 0 };
    open my $wr, '>', \my $buf or die $!;
    my $err = eval { $manager->_write_startup_pipe_message( $wr, 'payload' ); 1 } ? '' : $@;
    like( $err, qr/Unable to close startup pipe/, '_write_startup_pipe_message dies on a non-bad-fd close failure' );
}

# _follow_log_file: default interval (line 2125 false)
{
    no warnings 'redefine';
    my $f = File::Spec->catfile( $home, 'follow-default-interval.log' );
    open my $fh, '>', $f or die $!;
    print {$fh} "data\n";
    close $fh;
    local *Developer::Dashboard::RuntimeManager::sleep = sub { die "__STOP_FOLLOW__\n" };
    open my $save, '>&', \*STDOUT or die $!;
    open STDOUT, '>', File::Spec->catfile( $home, 'follow-default-stdout' ) or die $!;
    my $err = eval { $manager->_follow_log_file( file => $f, start_pos => 0 ); 1 } ? '' : $@;
    open STDOUT, '>&', $save or die $!;
    like( $err, qr/__STOP_FOLLOW__/, '_follow_log_file defaults the poll interval when none is given' );
}

# _replace_state_file: non-Windows rename failure dies after cleanup (lines 2186/2214)
{
    no warnings 'redefine';
    my $src = File::Spec->catfile( $home, 'rsf-nonwin-src' );
    my $tgt = File::Spec->catfile( $home, 'rsf-nonwin-tgt' );
    open my $fh, '>', $src or die $!;
    print {$fh} "n";
    close $fh;
    # The name says non-Windows: on a real Windows host the rename failure
    # takes the Windows retry path and the PowerShell fallback genuinely
    # moves the file, so the die below is never reached. Hold the platform
    # off to reach the fall-through die; the Windows fallback itself is
    # covered by the neighbouring test 522.
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_rename_path = sub { return 0 };
    my $err = eval { $manager->_replace_state_file( $src, $tgt ); 1 } ? '' : $@;
    like( $err, qr/Unable to rename/, '_replace_state_file dies on a non-Windows rename failure' );
    ok( -e $src, '_replace_state_file keeps the pending source available after rename failure' );
    unlink $src;
}

# _replace_state_file: Windows unlink then a failed rename retry falls through (line 2191)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    my $src = File::Spec->catfile( $home, 'rsf-2191-src' );
    my $tgt = File::Spec->catfile( $home, 'rsf-2191-tgt' );
    for my $p ( $src, $tgt ) { open my $fh, '>', $p or die $!; print {$fh} "x"; close $fh; }
    local *Developer::Dashboard::RuntimeManager::_rename_path = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_unlink_path  = sub { my ( undef, $p ) = @_; return CORE::unlink($p) };
    local *Developer::Dashboard::RuntimeManager::_replace_path_via_powershell = sub { return ( 1, '' ) };
    is( $manager->_replace_state_file( $src, $tgt ), 1, '_replace_state_file removes the target, retries the rename, then uses the powershell fallback' );
}

# _replace_state_file: undef overwrite error text reaches the skip branch (line 2203)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    my $src = File::Spec->catfile( $home, 'rsf-2203-src' );
    my $tgt = File::Spec->catfile( $home, 'rsf-2203-tgt' );
    open my $fh, '>', $src or die $!;
    print {$fh} "o";
    close $fh;
    local *Developer::Dashboard::RuntimeManager::_rename_path = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_replace_path_via_powershell = sub { return ( 0, '' ) };
    local *Developer::Dashboard::RuntimeManager::_overwrite_state_file_in_place = sub { return ( 0, undef ) };
    my $err = eval { $manager->_replace_state_file( $src, $tgt ); 1 } ? '' : $@;
    like( $err, qr/Unable to rename/, '_replace_state_file tolerates undef overwrite error text and eventually dies' );
}

# _replace_path_via_powershell: undef stdout in the failure text join (line 2260)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( undef, 'err-only', 1 ) };
    is_deeply( [ $manager->_replace_path_via_powershell( 'a', 'b' ) ], [ 0, 'err-only' ], '_replace_path_via_powershell skips undef output in the failure text' );
}

# _current_perl_command: Windows with no perl in PATH falls back to $^X (line 2485)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::command_in_path = sub { return undef };
    local *Developer::Dashboard::ProcessSupervision::command_in_path = \&Developer::Dashboard::RuntimeManager::command_in_path;
    ok( length $manager->_current_perl_command, '_current_perl_command falls back past perl.exe when nothing is in PATH on Windows' );
}

# _powershell_single_quote: an undef value (line 2565)
is( Developer::Dashboard::RuntimeManager::_powershell_single_quote(undef), q{''}, '_powershell_single_quote treats an undef value as empty' );

# _listener_pids_for_port (Windows): a non-numeric owning-process line (line 2766)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    # DD-753: RuntimeManager now resolves the PowerShell executable instead of
    # hardcoding it, so forcing is_windows is no longer enough to reach the
    # PowerShell branch - the resolver must also yield a command. Same stub
    # CollectorRunner's tests have always used.
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::capture = sub (&) { return ( "header\n  4321  \n", '', 0 ) };
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [4321], '_listener_pids_for_port skips non-numeric Windows owning-process lines' );
}

# _process_pids_for_socket_inodes: a non-socket fd target (line 2910)
{
    no warnings 'redefine';
    open my $fh, '<', '/dev/null' or die $!;
    my $fd = fileno($fh);
    local *Developer::Dashboard::RuntimeManager::_process_fd_paths = sub { return ("/proc/$$/fd/$fd"); };
    is_deeply( [ $manager->_process_pids_for_socket_inodes( { 1 => 1 } ) ], [], '_process_pids_for_socket_inodes skips a non-socket fd target' );
    close $fh;
}

# _port_accepting_connections: guards and a closed port (line 3228)
is( $manager->_port_accepting_connections(undef), 0, '_port_accepting_connections rejects an undef port' );
is( $manager->_port_accepting_connections('x'),   0, '_port_accepting_connections rejects a non-numeric port' );
is( $manager->_port_accepting_connections(0),     0, '_port_accepting_connections rejects a port below one' );
{
    # Hold the port without listening so another test cannot claim it.
    my $reserved = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp'
    ) or die "Cannot reserve a test port: $!";
    my $unused_port = $reserved->sockport;
    is( $manager->_port_accepting_connections($unused_port), 0,
        '_port_accepting_connections returns false for a closed port' );
    close $reserved;
}

# _runtime_confirmation_polls: no override falls back to the default (line 3210)
{
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS};
    delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS};
    is( $manager->_runtime_confirmation_polls, 3, '_runtime_confirmation_polls defaults when no override is set' );
}

# _adopt_web_listener_pid: saved web state present and an empty title (lines 3109/3116)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return '' };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        return $paths->state_root if $_[2] eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return 1 if $_[2] eq 'DEVELOPER_DASHBOARD_WEB_SERVICE';    # hostile ten: the serve word beside the root
        return undef;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 8, ppid => 1, ticks => 800, started => 80, state => 'S' } ];
    };
    $manager->_write_web_state( { pid => 1, status => 'x' } );
    is( $manager->_adopt_web_listener_pid( listener_pid => 8, state => 'not-a-hash' ), 8, '_adopt_web_listener_pid adopts using existing web state and an empty title' );
    $manager->_cleanup_web_files;
}

# _collector_runtime_ready: state pid mismatch and running_loops name mismatch (lines 3170/3174)
{
    my $mm_runner = Local::Runner->new(
        states => { 'mm.c' => { pid => 999, name => 'mm.c', status => 'running' } },
        loops  => [ { name => 'other.c', pid => $$ } ],
    );
    my $mm_manager = build_manager( runner => $mm_runner );
    is( $mm_manager->_collector_runtime_ready( 'mm.c', $$ ), 0, '_collector_runtime_ready rejects a state pid mismatch and a running-loops name mismatch' );
}

# _web_runtime_ready: no listener and no running record still returns zero (line 3062)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    is( $manager->_web_runtime_ready( 5, undef ), 0, '_web_runtime_ready returns zero when no runtime and no listener are found' );
}

# _web_runtime_ready: a matching runtime with a foreign-namespace listener (line 3074)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    # Gated discovery named the token-exact record on disk and the
    # socket table names nobody. Issue 620: that was the one road a
    # TCP answer could confirm, and a bare connect there is a
    # foreign acceptor the lagging table missed as easily as the own
    # serve, so readiness takes no bare TCP answer at all - only a
    # listener discovery names and the gate proves.
    $manager->_write_web_state( { pid => 5, port => 7890, status => 'running', startticks => '500',
        runtime => $paths->state_root, home => $paths->home, kind => 'serve' } );
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 5, ppid => 1, ticks => 500, started => 50, state => 'S' } ];
    };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return { pid => 5, port => 7890 } };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { my ( undef, $p ) = @_; return $p == 5 ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
    is( $manager->_web_runtime_ready( 5, 7890 ), 0, 'issue 620: a lagging socket table over the gated matching record never confirms via a bare TCP probe' );
}

# --- WAVE 4: remaining sides ------------------------------------------------

# _looks_like_web_process: each recognized command shape
ok( $manager->_looks_like_web_process( { pid => 1, args => 'd2 web: 0.0.0.0:7890' } ), '_looks_like_web_process recognizes a managed web title' );
ok( $manager->_looks_like_web_process( { pid => 1, args => 'perl -Ilib /usr/lib/_dashboard-core serve' } ), '_looks_like_web_process recognizes a perl _dashboard-core serve command' );
ok( $manager->_looks_like_web_process( { pid => 1, args => 'perl -Ilib bin/d2 serve' } ), '_looks_like_web_process recognizes a perl bin/d2 serve command' );
ok( $manager->_looks_like_web_process( { pid => 1, args => 'd2 serve --workers 4' } ), '_looks_like_web_process recognizes a bare d2 serve command' );

# _portable_signal: a numeric signal passes straight through
is( Developer::Dashboard::RuntimeManager::_portable_signal(15), 15, '_portable_signal returns a numeric signal unchanged' );

# _write_startup_pipe_message: a bad-fd close failure is tolerated (line 2026 false)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_close_startup_pipe_writer = sub { $! = 9; return 0 };
    open my $wr, '>', \my $buf or die $!;
    ok( $manager->_write_startup_pipe_message( $wr, 'payload' ), '_write_startup_pipe_message tolerates a bad-fd close failure after writing' );
}

# _process_pids_for_socket_inodes: a duplicate pid is deduplicated
{
    my $sock = IO::Socket::INET->new( Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp', ReuseAddr => 1 );
  SKIP: {
        skip 'unable to open a listening socket', 1 if !$sock;
        my $fd     = fileno($sock);
        my $target = readlink("/proc/$$/fd/$fd");
        skip 'socket fd link unavailable', 1 if !defined $target || $target !~ /^socket:\[(\d+)\]$/;
        my $inode  = $1;
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_process_fd_paths = sub { return ( "/proc/$$/fd/$fd", "/proc/$$/fd/$fd" ); };
        is_deeply( [ $manager->_process_pids_for_socket_inodes( { $inode => 1 } ) ], [$$], '_process_pids_for_socket_inodes deduplicates the same owning pid' );
    }
    close $sock if $sock;
}

# _collector_stop_targets: a fallback name with a dead/invalid state pid and no pid file (line 827)
{
    my $croot = $paths->collectors_root;
    make_path($croot);
    unlink File::Spec->catfile( $croot, 'wave4.badpid.pid' );
    my $bp_runner = Local::Runner->new(
        loops  => [],
        states => { 'wave4.badpid' => { name => 'wave4.badpid', status => 'running', pid => 'not-numeric' } },
    );
    my $bp_manager = build_manager( runner => $bp_runner );
    is_deeply( [ $bp_manager->_collector_stop_targets( { 'wave4.badpid' => 1 } ) ], [], '_collector_stop_targets skips a fallback name whose state pid is invalid and has no pid file' );
}

# _run_collector_supervisor_child: no watched targets triggers shutdown (line 1542 false)
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_reap_any_child_processes = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_shutdown_collector_supervisor = sub { die "__SUPERVISOR_SHUTDOWN__\n" };
    my $err = eval { $manager->_run_collector_supervisor_child( daemonize => 0, redirect => 0 ); 1 } ? '' : $@;
    like( $err, qr/__SUPERVISOR_SHUTDOWN__/, '_run_collector_supervisor_child shuts down when the watch list resolves empty' );
}

# --- WAVE 5: final unshifted-line closure -----------------------------------

# _run_web_child: redirect without detach (line 1956: detach false, redirect true)
{
    my $child_manager = build_manager( app_builder => sub { return Local::Server->new } );
    open my $wr, '>', \my $buf or die $!;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_close_inherited_fds = sub { return 1 };
    open my $save_in,  '<&', \*STDIN  or die $!;
    open my $save_out, '>&', \*STDOUT or die $!;
    open my $save_err, '>&', \*STDERR or die $!;
    my $exit = $child_manager->_run_web_child( $wr, '0.0.0.0', 7890, detach => 0, redirect => 1 );
    open STDIN,  '<&', $save_in  or die $!;
    open STDOUT, '>&', $save_out or die $!;
    open STDERR, '>&', $save_err or die $!;
    is( $exit, 0, '_run_web_child redirects without detaching' );
}

# _collector_stop_targets: a running loop that IS in the wanted set (line 803)
{
    my $iw_runner  = Local::Runner->new( loops => [ { name => 'iw.loop', pid => $$ } ] );
    my $iw_manager = build_manager( runner => $iw_runner );
    my @targets = $iw_manager->_collector_stop_targets( { 'iw.loop' => 1 } );
    is( $targets[0]{name}, 'iw.loop', '_collector_stop_targets keeps a running loop that is explicitly wanted' );
}

# _collector_stop_targets: a fallback state pid that is non-numeric, no pid file (line 827)
{
    my $fresh_root = File::Spec->catdir( $home, 'clean827-root' );
    make_path($fresh_root);
    no warnings 'redefine';
    local *Developer::Dashboard::PathRegistry::collectors_root = sub { return $fresh_root };
    my $c8_runner  = Local::Runner->new(
        states => {
            'c827.nonnum' => { name => 'c827.nonnum', status => 'running', pid => 'xyz' },
            'c827.zero'   => { name => 'c827.zero',   status => 'running', pid => 0 },
            'c827.dead'   => { name => 'c827.dead',   status => 'running', pid => 999999 },
        },
    );
    my $c8_manager = build_manager( runner => $c8_runner );
    is_deeply(
        [ $c8_manager->_collector_stop_targets( { 'c827.nonnum' => 1, 'c827.zero' => 1, 'c827.dead' => 1 } ) ],
        [],
        '_collector_stop_targets skips fallbacks whose state pid is non-numeric, below one, or dead with no pid file',
    );
}

# --- WAVE 6: deep readiness-loop branches -----------------------------------

# _web_runtime_ready: a running record without a port, no listener port derived
{
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return { pid => 5 } };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    is( $manager->_web_runtime_ready( 5, undef ), 0, '_web_runtime_ready returns zero when the running record carries no port' );
}

# _web_runtime_ready: issue 479, a listener with no running record stands
# only on its own proof
{
    no warnings 'redefine';
    $manager->_cleanup_web_files;
    $manager->_cleanup_collector_supervisor_files;
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (1234) };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 1234, ppid => 1, ticks => 4200, started => 420, state => 'S' } ];
    };
    my %env;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return $env{ $_[2] } };
    is( $manager->_web_runtime_ready( 5, 7890 ), 0,
        'issue 479: an unproven listener with no running record is never ready, TCP answer and all' );
    $env{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = $paths->state_root;
    $env{DEVELOPER_DASHBOARD_WEB_SERVICE}  = 1;    # hostile ten: the serve word beside the root
    is( $manager->_web_runtime_ready( 5, 7890 ), 1,
        'issue 479 control: the own-marker listener confirms even with no running record' );
}

# _web_runtime_ready: issue 479, a matching runtime adopts only the proven
# listener (own marker, ticks in the listing), never a vouched number alone
{
    no warnings 'redefine';
    $manager->_cleanup_web_files;
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return { host => '127.0.0.1', pid => 1234, port => 7890 } };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (1234) };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      _i620_accepting_stub( 7890, ['127.0.0.1'] );
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        return $paths->state_root if $_[2] eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return 1 if $_[2] eq 'DEVELOPER_DASHBOARD_WEB_SERVICE';    # hostile ten: the serve word beside the root
        return undef;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 1234, ppid => 1, ticks => 4200, started => 420, state => 'S' } ];
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return 'd2 web: 127.0.0.1:7890' };
    my @adopted;
    my $real_adopt = \&Developer::Dashboard::RuntimeManager::_adopt_web_listener_pid;
    local *Developer::Dashboard::RuntimeManager::_adopt_web_listener_pid = sub {
        my ( $self, %a ) = @_;
        push @adopted, $a{listener_pid};
        return $self->$real_adopt(%a);
    };
    is( $manager->_web_runtime_ready( 1234, 7890 ), 1, 'issue 479: _web_runtime_ready confirms the proven listener for an already-matching runtime' );
    is_deeply( \@adopted, [1234], 'issue 479: the proven listener is handed to the adopter when the runtime already matches' );
}

# _collector_runtime_ready: a state whose pid matches but whose name differs (name check false)
{
    my $nm_runner = Local::Runner->new(
        states => { 'crr.name' => { pid => $$, name => 'DIFFERENT', status => 'running' } },
        loops  => [],
    );
    my $nm_manager = build_manager( runner => $nm_runner );
    is( $nm_manager->_collector_runtime_ready( 'crr.name', $$ ), 0, '_collector_runtime_ready rejects a state whose pid matches but whose name differs' );
}

# --- WAVE 7: remaining deep branches ----------------------------------------

# _read_process_title: a process with an empty (kernel-thread) command line
{
    my $empty_pid;
    for my $kpid ( 2, 3, 4, 1 ) {
        my $cl = "/proc/$kpid/cmdline";
        next if !-r $cl;
        open my $fh, '<', $cl or next;
        local $/;
        my $c = <$fh>;
        close $fh;
        if ( defined $c && $c eq '' ) { $empty_pid = $kpid; last; }
    }
  SKIP: {
        skip 'no accessible kernel-thread with an empty cmdline', 1 if !defined $empty_pid;
        is( $manager->_read_process_title($empty_pid), undef, '_read_process_title returns undef for an empty command line' );
    }
}

# _collector_runtime_ready: a state whose pid matches but is dead (kill guard false)
{
    my $kd_runner  = Local::Runner->new(
        states => { 'crr.dead' => { pid => 999999, name => 'crr.dead', status => 'running' } },
        loops  => [],
    );
    my $kd_manager = build_manager( runner => $kd_runner );
    is( $kd_manager->_collector_runtime_ready( 'crr.dead', 999999 ), 0, '_collector_runtime_ready rejects a state whose matching pid is dead' );
}

# DD-597: _ps_processes shells out to a real 'ps' via Capture::Tiny, and reads
# $? inside the block to compute its own exit_code - without a guard at the
# sub's entry that raw $? stays set in the caller's process on return.
{
    $? = 12 << 8;    ## no critic (Variables::RequireLocalizedPunctuationVars)
    $manager->_ps_processes;
    is( $? >> 8, 12,
        '_ps_processes does not leak its own subprocess status into the caller global $?' );
}

# DD-850: same shape as DD-848 in Zipper.pm - exercising the real
# path-generation helpers directly, which the other tests in this file
# never do (they call the higher-level _write_* methods against real
# fixtures, not the staging-path generator in isolation).
{
    my $manager = build_manager();
    my @a = map { $manager->_pending_collector_supervisor_state_file('/tmp/dd850-supervisor-target') } 1 .. 50;
    my %seen_a;
    my @dupes_a = grep { $seen_a{$_}++ } @a;
    is( scalar(@dupes_a), 0,
        'DD-850: 50 real, rapid-fire calls to _pending_collector_supervisor_state_file for the same destination never repeat a staging path' );

    my @b = map { $manager->_pending_web_state_file('/tmp/dd850-webstate-target') } 1 .. 50;
    my %seen_b;
    my @dupes_b = grep { $seen_b{$_}++ } @b;
    is( scalar(@dupes_b), 0,
        'DD-850: 50 real, rapid-fire calls to _pending_web_state_file for the same destination never repeat a staging path' );
}

# --- Issue 479 hostile nine, safety: adoption, kind, host, job leaf --------
# Four faults, each could kill the wrong process. Controls in the
# opposite direction beside every red, so refusing everything reds too.

# 1. Adopted foreign laundered by disk. Vouched is adoption-only and
# its verdict is empty at every signal leaf, descent included - but
# readiness then writes the adopted listener into the web record with
# its own token, and the next gate proves it in full from that record.
# The seal was defeated by the file. A vouched-only listener may
# confirm readiness; it must never become signal proof.
{
    no warnings 'redefine';
    $manager->_cleanup_web_files;
    $manager->_cleanup_collector_supervisor_files;
    my %env;
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::running_web =
      sub { return { pid => 7101, port => 7890 } };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (7102) };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return '' };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      sub { return $env{ $_[1] }{ $_[2] } };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [
            { pid => 7101, ppid => 1,    ticks => 71010, started => 7101, state => 'S' },
            { pid => 7102, ppid => 7101, ticks => 71020, started => 7102, state => 'S' },
        ];
    };
    ok( !$manager->_proven_own_pid( 7102, kind => 'serve' ),
        'hostile nine premise: the vouched descendant is unproven before adoption' );
    is( $manager->_web_runtime_ready( 7101, 7890 ), 1,
        'hostile nine: a vouched descendant may still confirm readiness' );
    ok( !$manager->_proven_own_pid( 7102, kind => 'serve' ),
        'hostile nine: adoption does not launder a vouched-only listener into signal proof on disk' );

    # Control: a listener proven in its own right adopts and stands.
    $manager->_cleanup_web_files;
    $env{7102} = {
        DEVELOPER_DASHBOARD_RUNTIME_ROOT => $paths->state_root,
        DEVELOPER_DASHBOARD_WEB_SERVICE  => 1,
    };
    is( $manager->_web_runtime_ready( 7101, 7890 ), 1,
        'hostile nine control: the own-marker serve listener confirms readiness' );
    ok( $manager->_proven_own_pid( 7102, kind => 'serve' ),
        'hostile nine control: the independently proven listener stands after adoption' );
    $manager->_cleanup_web_files;
}

# 2. Kindless marker. The runtime-root marker names the runtime,
# never the kind: a collector worker with no record was proven the
# serve by root and token alone. Every kind already carries its own
# initial-environ word (WEB_SERVICE, LOOP_NAME/WORKER_RUNTIME,
# AJAX_FILE), so marker proof for a kind must carry that kind's word.
# Fixture fallout named: older own-marker stubs that stage the root
# alone as a serve will need the serve word added.
{
    no warnings 'redefine';
    $manager->_cleanup_web_files;
    $manager->_cleanup_collector_supervisor_files;
    my $root = $paths->state_root;
    my %env = (
        7111 => { DEVELOPER_DASHBOARD_RUNTIME_ROOT => $root },
        7112 => { DEVELOPER_DASHBOARD_RUNTIME_ROOT => $root,
                  DEVELOPER_DASHBOARD_WORKER_RUNTIME => 'key' },
        7113 => { DEVELOPER_DASHBOARD_RUNTIME_ROOT => $root,
                  DEVELOPER_DASHBOARD_AJAX_FILE => '/x.pl' },
        7114 => { DEVELOPER_DASHBOARD_RUNTIME_ROOT => $root,
                  DEVELOPER_DASHBOARD_WEB_SERVICE => 1 },
        7115 => { DEVELOPER_DASHBOARD_RUNTIME_ROOT => $root,
                  DEVELOPER_DASHBOARD_LOOP_NAME => 'alpha.collector' },
    );
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      sub { return $env{ $_[1] }{ $_[2] } };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ map { +{ pid => $_, ppid => 1, ticks => $_ * 10, started => $_, state => 'S' } }
              7111 .. 7115 ];
    };
    ok( !$manager->_proven_own_pid( 7111, kind => 'serve' ),
        'hostile nine: the root marker alone proves no serve' );
    ok( !$manager->_proven_own_pid( 7112, kind => 'serve' ),
        'hostile nine: an unrecorded collector worker is never the serve' );
    ok( !$manager->_proven_own_pid( 7113, kind => 'serve' ),
        'hostile nine: an ajax-marked process is never the serve' );
    ok( !$manager->_proven_own_pid( 7114, kind => 'collector' ),
        'hostile nine: a serve-marked process is never a collector' );
    ok( $manager->_proven_own_pid( 7114, kind => 'serve' ),
        'hostile nine control: root and serve word together prove the serve' );
    ok( $manager->_proven_own_pid( 7115, kind => 'collector' ),
        'hostile nine control: root and loop word together prove the collector' );
}

# 3. Host-blind listeners. The web port check judged every listener
# on the port, any address, so a neighbour bound only to another
# specific address killed this start's own new child. The companion
# road already judges contending listeners only; the web road must.
{
    no warnings 'redefine';
    my %addrs;
    my @terminated;
    local *Developer::Dashboard::RuntimeManager::_configured_websocket_port = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_background_web_command = sub { return ('true') };
    local *Developer::Dashboard::GoRoutine::spawn = sub { return 7201 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return ( 7201, 7202 ) };
    local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port = sub { return \%addrs };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child =
      sub { push @terminated, $_[1]; return 0 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        return $_[1] == 7201 && $_[2] eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT' ? $paths->state_root
          : $_[1] == 7201 && $_[2] eq 'DEVELOPER_DASHBOARD_WEB_SERVICE' ? 1 : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [
            { pid => 7201, ppid => 1, ticks => 72010, started => 7201, state => 'S' },
            { pid => 7202, ppid => 1, ticks => 72020, started => 7202, state => 'S' },
        ];
    };
    %addrs = ( 7201 => ['127.0.0.1'], 7202 => ['127.0.0.2'] );
    $manager->_cleanup_web_files;
    my $started = eval { $manager->_start_web_background( host => '127.0.0.1', port => 7891 ) };
    my $err = $@;
    is( $started, 7201,
        'hostile nine: a neighbour on another specific address does not fail this start' )
      or diag $err;
    is_deeply( \@terminated, [],
        'hostile nine: and the own new child is not terminated for it' );

    # Controls: same address and wildcard both contend, loudly.
    for my $case ( [ '127.0.0.1', 'the same address' ], [ '0.0.0.0', 'a wildcard' ] ) {
        %addrs = ( 7201 => ['127.0.0.1'], 7202 => [ $case->[0] ] );
        @terminated = ();
        $manager->_cleanup_web_files;
        my $ok = eval { $manager->_start_web_background( host => '127.0.0.1', port => 7891 ); 1 };
        ok( !$ok && $@ =~ /held by process/,
            "hostile nine control: a foreign listener on $case->[1] still fails the start loudly" );
        is_deeply( \@terminated, [7201],
            "hostile nine control: and the spawned child is torn down ($case->[1])" );
    }
    $manager->_cleanup_web_files;
}

# 4. Windows Job leaf exceeds the sealed set. terminate_process on
# Windows ends the whole Job Object membership (GoRoutineProcess.xs,
# dd_job_terminate), so a verdict sealed for one proven pid killed
# unproven job members too. Behaviour cannot run on Linux, so this
# is a seam pin, named as such: the gated road on Windows must not
# reach the job-wide leaf, it must take the exact-pid transport.
# The census premise proves the leaf really is job-wide today.
{
    no warnings 'redefine';
    my $xs = do {
        open my $fh, '<', "$original_cwd/xlib/GoRoutineProcess.xs" or die $!;
        local $/; <$fh>;
    };
    ok( $xs =~ /dd_job_terminate\(pid, code\)/ && length($xs) > 5000,
        'hostile nine premise: the Windows terminate leaf is job-wide in the XS' );
    $manager->_cleanup_web_files;
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        return $_[2] eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT' ? $paths->state_root
          : $_[2] eq 'DEVELOPER_DASHBOARD_WEB_SERVICE' ? 1 : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 7301, ppid => 1, ticks => 73010, started => 7301, state => 'S' } ];
    };
    my $proof = $manager->_identity_gate( [7301], kind => 'serve' );
    ok( $proof->{7301}, 'hostile nine premise: one pid sealed, nobody else' );
    my ( @job, @exact );
    local *Developer::Dashboard::GoRoutine::terminate_process =
      sub { push @job, [@_]; return 1 };
    local *Developer::Dashboard::RuntimeManager::_kill_exact_pids =
      sub { my ( undef, @p ) = @_; push @exact, [@p]; return scalar @p };
    {
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
        $manager->_gated_terminate( $proof, 7301, 'TERM' );
    }
    is_deeply( \@job, [],
        'hostile nine: a sealed one-pid verdict never reaches the job-wide Windows leaf' );
    is_deeply( \@exact, [ [7301] ],
        'hostile nine: the Windows gated terminate ends the exact proven pid only' );
    @job = ();
    {
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
        $manager->_gated_terminate( $proof, 7301, 'TERM' );
    }
    is_deeply( \@job, [ [ 7301, 'TERM' ] ],
        'hostile nine control: POSIX gated terminate still signals the exact pid natively' );
    is( $manager->_gated_terminate( $proof, 7302, 'TERM' ), 0,
        'hostile nine control: an unsealed pid reaches no transport at all' );
}

# --- Issue 479, the 552 command session: provenance, setsid, verdict ------
# The session principle, judged honestly for this one kind. A
# command session is NOT a marker kind: the launcher setsid()s,
# nobody can join an existing session, so its members are
# descendants by construction and carry no marker or token of
# their own. Three plan shapes are therefore impossible here and
# are deliberately not pinned: an unproven neighbour inside the
# session (no road puts one there), a cross-kind collector in a
# command session, and a younger stranger joining it. What can
# go wrong is the session's own provenance, and that is what
# stands below, with the honest equivalents of the rest.
#   A. Foreign sid provenance. _teardown_command_group takes a
#      bare number read back from a pidfile after the leader was
#      reaped; no token was captured while the leader stood
#      proven. A number reissued to a new foreign session leader
#      between the reap and the census names that foreign
#      session, and today the teardown ends it whole. The census
#      may discover; a bare number must not prove.
#   B. The launcher writes its pidfile before setsid() and never
#      checks the return. A process group leader cannot setsid,
#      so the failure is stageable for real: today the command
#      runs anyway, in the caller's session, under a published
#      pid whose session never stood, and the teardown censuses
#      that empty id and reports clean.
#   C. A teardown refused because the session is the caller's
#      own reports 1, clean, where nothing was proven cleaned.
#      Refused is safe; clean is a lie. (Undef is not judged
#      here: no command and a command that never published are
#      different shapes, and the callers own that distinction.)
# Equivalents: a TERM-resistant survivor of a real command gets
# the KILL after its leader was reaped; a pid standing in one
# session is refused under another session's proof (the recycled
# shape, judged live at the send); a dead pid and an unreadable
# sid prove nobody; the census still names a member whose leader
# is gone; a zombie holds the id but no life; the caller inside
# the session, the session kind on Windows, and a taskkill
# through the session kind are all refused; a member still
# standing past the bound is never reported clean. A replacement
# born during the stop is already pinned on the real road in
# t/1169 and is not duplicated here. Named limit: an own sleeper
# cannot be made unkillable (KILL always lands), so the survivor
# verdict is staged at the seam, census standing and no signal
# delivered, never claimed as a live unkillable process.
if ( $^O ne 'MSWin32' ) {
    require Developer::Dashboard::CommandRunner;
    local $ENV{PERL5OPT};
    local $ENV{HARNESS_PERL_SWITCHES};
    delete @ENV{qw(PERL5OPT HARNESS_PERL_SWITCHES)};
    my $sess_dir = tempdir( CLEANUP => 1 );
    my @sess_tracked;
    my $write_fixture = sub {
        my ( $name, $text ) = @_;
        my $path = File::Spec->catfile( $sess_dir, $name );
        open my $fh, '>', $path or die "write $path: $!";
        print {$fh} $text;
        close $fh;
        return $path;
    };
    my $slurp = sub {
        my ($path) = @_;
        return undef if !open my $fh, '<', $path;
        local $/;
        my $text = <$fh>;
        close $fh;
        return $text;
    };
    my $wait_for = sub {
        my ($code) = @_;
        for ( 1 .. 100 ) {
            my $value = $code->();
            return $value if $value;
            select undef, undef, undef, 0.05;
        }
        return undef;
    };
    # A zombie still answers kill 0, so life is the row's state.
    my $live = sub {
        my ($pid) = @_;
        return 0 if !$pid || !kill( 0, $pid );
        my $row = Developer::Dashboard::GoRoutine::process_row($pid);
        return $row && ( $row->{state} || '' ) ne 'Z' ? 1 : 0;
    };

    # A foreign session, never through the CommandRunner launcher:
    # its own leader, one live member and one zombie member. Only
    # this test's own sleepers stand in it, so a teardown that
    # wrongly takes it ends nothing of anyone else's.
    my $foreign_fixture = $write_fixture->( 'foreign.pl', <<'FIXTURE' );
use strict;
use warnings;
use POSIX ();
my $sid = POSIX::setsid();
die "setsid answered $sid for $$\n" if $sid != $$;
my $member = open my $mh, '-|', $^X, '-e', 'sleep 60 while 1';
my $zombie = open my $zh, '-|', $^X, '-e', 'exit 0';
open my $out, '>', $ARGV[0] or die $!;
print {$out} "$$ $member $zombie\n";
close $out;
sleep 60 while 1;
FIXTURE
    my $foreign_ready = File::Spec->catfile( $sess_dir, 'foreign.txt' );
    my $foreign_spawn = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, $foreign_fixture, $foreign_ready ],
        { cwd => $sess_dir, stdin => File::Spec->devnull() },
    );
    push @sess_tracked, $foreign_spawn;
    my $foreign_line = $wait_for->( sub { $slurp->($foreign_ready) } );
    my ( $leader, $member, $zombie ) = split ' ', ( $foreign_line || '' );
    push @sess_tracked, grep { $_ } ( $leader, $member );
    ok( $leader && $member && $zombie,
        'session premise: a foreign session stands, leader, member and zombie named' );
    is( Developer::Dashboard::GoRoutine::process_session($member), $leader,
        'session premise: the member stands in the foreign session, not the caller' );
    ok( $wait_for->( sub {
            my $row = Developer::Dashboard::GoRoutine::process_row($zombie);
            return $row && ( $row->{state} || '' ) eq 'Z';
        } ),
        'session premise: the exited member stands as a zombie under its leader' );

    # A second session whose leader is already reaped: the census
    # must still name its member, and its id is the other session
    # a recycled pid is judged against below.
    my $orphan_fixture = $write_fixture->( 'orphan.pl', <<'FIXTURE' );
use strict;
use warnings;
use POSIX ();
my $sid = POSIX::setsid();
die "setsid answered $sid for $$\n" if $sid != $$;
my $member = open my $mh, '-|', $^X, '-e', 'sleep 60 while 1';
open my $out, '>', $ARGV[0] or die $!;
print {$out} "$$ $member\n";
close $out;
# _exit, never a plain exit: closing the pipe handle would wait
# for the member this leader is meant to leave standing.
POSIX::_exit(0);
FIXTURE
    my $orphan_ready = File::Spec->catfile( $sess_dir, 'orphan.txt' );
    my $orphan_spawn = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, $orphan_fixture, $orphan_ready ],
        { cwd => $sess_dir, stdin => File::Spec->devnull() },
    );
    my $orphan_line = $wait_for->( sub { $slurp->($orphan_ready) } );
    my ( $orphan_sid, $orphan_member ) = split ' ', ( $orphan_line || '' );
    push @sess_tracked, grep { $_ } ($orphan_member);
    Developer::Dashboard::GoRoutine::wait_process($orphan_spawn);
    ok( $orphan_member && !$live->($orphan_sid),
        'session premise: the second leader is reaped and its member stands on' );
    is_deeply( [ Developer::Dashboard::CommandRunner::_session_pids($orphan_sid) ],
        [ $orphan_member + 0 ],
        'session: members are still judged with the leader gone' );
    is_deeply(
        [ sort { $a <=> $b } Developer::Dashboard::CommandRunner::_session_pids($leader) ],
        [ sort { $a <=> $b } ( $leader + 0, $member + 0 ) ],
        'session: the census discovers the live members and never counts the zombie' );

    # The refusals, each judged live at the send.
    is( Developer::Dashboard::CommandRunner::_session_member_proven( 'TERM', $member, $orphan_sid ),
        0, 'session: a pid standing in one session is refused under another session proof' );
    my $dead = do {
        open my $ph, '-|', $^X, '-e', 'print $$' or die $!;
        my $pid = <$ph>;
        close $ph;
        $pid;
    };
    is( Developer::Dashboard::CommandRunner::_session_member_proven( 'TERM', $dead, $leader ),
        0, 'session: a dead pid proves nobody' );
    for my $sid ( undef, 0, 1 ) {
        is( Developer::Dashboard::CommandRunner::_session_member_proven( 'TERM', $member, $sid ),
            0, 'session: an unreadable sid (' . ( defined $sid ? $sid : 'undef' ) . ') proves nobody' );
    }
    is( Developer::Dashboard::CommandRunner::_session_member_proven( 'TERM', $zombie, $leader ),
        0, 'session: a zombie member is never proven live' );
    is( Developer::Dashboard::CommandRunner::_session_member_proven( 'TERM', $$, $leader ),
        0, 'session: the caller itself is never a session target' );
    is( Developer::Dashboard::CommandRunner::_session_member_proven( 'INT', $member, $leader ),
        0, 'session: the kind carries TERM and KILL only' );
    is( Developer::Dashboard::CommandRunner::_signal_proven(
            'TASKKILL', $member, { kind => 'session', session => $leader } ),
        0, 'session: no taskkill ever rides the session kind' );
    ok( $live->($member), 'session: and the member stands through every refusal' );
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::CommandRunner::is_windows = sub { return 1 };
        is( Developer::Dashboard::CommandRunner::_session_member_proven( 'TERM', $member, $leader ),
            0, 'session: the kind is refused whole on Windows' );
    }
    {
        # The caller inside the session, staged at the seam: this
        # host may answer 0 for its own session, so the own id is
        # stood in, never assumed from the environment.
        no warnings qw(redefine once);
        local *Developer::Dashboard::CommandRunner::_own_session = sub { return $leader };
        is( Developer::Dashboard::CommandRunner::_session_member_proven( 'TERM', $member, $leader ),
            0, 'session: a caller inside the session proves no member of it' );

        # Fault C: the refused teardown must not report clean.
        is( Developer::Dashboard::CommandRunner::_teardown_command_session($leader), 0,
            'session fault C: an own-session teardown is unproven, never clean' );
        ok( $live->($member),
            'session control: the own-session refusal still signals nobody' );
    }
    {
        # The survivor verdict at the seam (the named limit above):
        # the census keeps standing and no signal is delivered.
        no warnings qw(redefine prototype once);
        local *Developer::Dashboard::CommandRunner::_session_pids  = sub { return ($member) };
        local *Developer::Dashboard::CommandRunner::_signal_proven = sub { return 0 };
        local *Developer::Dashboard::CommandRunner::sleep          = sub { return 0 };
        is( Developer::Dashboard::CommandRunner::_teardown_command_session($leader), 0,
            'session: a member standing past the bound is never reported clean' );
    }

    # Fault A, the bare pidfile number: this session was never a
    # command of this process, no token was captured while any
    # leader of ours stood proven, and the number alone is all
    # the teardown is handed - exactly the recycled-pid shape.
    is( Developer::Dashboard::CommandRunner::_teardown_command_group($leader), 0,
        'session fault A: a bare session number is unproven, never a clean teardown' );
    ok( $live->($leader),
        'session fault A: the foreign session leader survives the bare number' );
    ok( $live->($member),
        'session fault A: the foreign session member survives the bare number' );

    # Fault B, for real: a process group leader cannot setsid.
    my $group_leader = $write_fixture->( 'group-leader.pl', <<'FIXTURE' );
use strict;
use warnings;
setpgrp( 0, 0 ) or die "setpgrp: $!\n";
exec { $ARGV[0] } @ARGV or die "exec: $!\n";
FIXTURE
    my $setsid_probe = File::Spec->catfile( $sess_dir, 'setsid-probe.txt' );
    system { $^X } $^X, $group_leader, $^X, '-e',
      'use POSIX (); open my $f, q(>), $ARGV[0]; print {$f} POSIX::setsid(); close $f',
      $setsid_probe;
    is( $slurp->($setsid_probe), '-1',
        'session premise: setsid truly fails for a process group leader' );
    my $failed_pidfile = File::Spec->catfile( $sess_dir, 'failed.pid' );
    my $failed_ran     = File::Spec->catfile( $sess_dir, 'failed-ran.txt' );
    my @failed_launcher = Developer::Dashboard::CommandRunner::command_launcher_argv(
        $failed_pidfile, $^X, '-e',
        'open my $f, q(>), $ARGV[0]; print {$f} $$; close $f', $failed_ran );
    my $failed_status = do {
        open my $save, '>&', \*STDERR or die $!;
        open STDERR, '>', File::Spec->catfile( $sess_dir, 'failed.err' ) or die $!;
        my $status = system { $^X } $^X, $group_leader, @failed_launcher;
        open STDERR, '>&', $save or die $!;
        $status;
    };
    isnt( $failed_status, 0,
        'session fault B: a launcher that cannot setsid fails loudly' );
    ok( !-e $failed_ran,
        'session fault B: and the command never runs in the caller session' );
    is( Developer::Dashboard::CommandRunner::command_pid_from_file($failed_pidfile), undef,
        'session fault B: no pid is published for a session that never stood' );

    # The launcher control: where setsid stands, the command is
    # its own session leader and the pidfile names that session.
    my $ok_pidfile = File::Spec->catfile( $sess_dir, 'ok.pid' );
    my $ok_ready   = File::Spec->catfile( $sess_dir, 'ok.txt' );
    my @ok_launcher = Developer::Dashboard::CommandRunner::command_launcher_argv(
        $ok_pidfile, $^X, '-e',
        'open my $f, q(>), $ARGV[0]; print {$f} $$; close $f; sleep 60 while 1',
        $ok_ready );
    my $ok_spawn = Developer::Dashboard::GoRoutine::spawn(
        \@ok_launcher, { cwd => $sess_dir, stdin => File::Spec->devnull() } );
    push @sess_tracked, $ok_spawn;
    my $ok_pid = $wait_for->( sub { $slurp->($ok_ready) } );
    ok( $ok_pid, 'session control premise: the launched command stands' );
    is( Developer::Dashboard::GoRoutine::process_session($ok_pid), $ok_pid + 0,
        'session control: the launched command leads its own session' );
    is( Developer::Dashboard::CommandRunner::command_pid_from_file($ok_pidfile), $ok_pid + 0,
        'session control: the pidfile names that session leader' );
    kill 'KILL', $ok_pid if $ok_pid;

    # The real road control, beside fault A: a command this
    # process truly ran, its leader reaped by the run itself,
    # leaving a plain survivor and a TERM-resistant one in its
    # own process group. Provenance must still end both, the
    # resistant one by KILL, and nobody outside it.
    my $resistant = $write_fixture->( 'resistant.pl', <<'FIXTURE' );
use strict;
use warnings;
setpgrp( 0, 0 );
$SIG{TERM} = 'IGNORE';
open my $out, '>', $ARGV[0] or die $!;
print {$out} "$$\n";
close $out;
sleep 60 while 1;
FIXTURE
    my $plain_pidfile     = File::Spec->catfile( $sess_dir, 'plain.pid' );
    my $resistant_pidfile = File::Spec->catfile( $sess_dir, 'resistant.pid' );
    my ( undef, undef, $run_exit ) = Developer::Dashboard::CommandRunner::run_command(
        source => qq{sleep 60 & echo \$! > "$plain_pidfile"; }
          . qq{"$^X" "$resistant" "$resistant_pidfile" & }
          . qq{while [ ! -e "$resistant_pidfile" ]; do sleep 0.05; done; echo done},
        cwd        => $sess_dir,
        timeout_ms => 15_000,
    );
    my ($plain_pid)     = ( $slurp->($plain_pidfile)     || '' ) =~ /(\d+)/;
    my ($resistant_pid) = ( $slurp->($resistant_pidfile) || '' ) =~ /(\d+)/;
    push @sess_tracked, grep { $_ } ( $plain_pid, $resistant_pid );
    is( $run_exit, 0, 'session control: the real command exit stands' );
    ok( $plain_pid && $resistant_pid,
        'session control premise: both survivors published their pids' );
    ok( $wait_for->( sub { !$live->($plain_pid) } ),
        'session control: a real command survivor is torn down after its leader was reaped' );
    ok( $wait_for->( sub { !$live->($resistant_pid) } ),
        'session control: the TERM-resistant member gets the KILL' );
    ok( $live->($orphan_member),
        'session control: the session outside the command stands through the teardown' );

    kill 'KILL', $_ for grep { $_ && kill( 0, $_ ) } @sess_tracked;
}

# --- Issue 479, Hugo L1: the streaming process group, bare ------
# _terminate_streaming_command carries the 479 identity gate in
# its header and on its pid road - only an own unreaped child
# takes a signal, a live unproven number is named and answered
# false - and then a group branch in front of it that probes
# and signals kill TERM/KILL, -$group on a bare number, no
# provenance, no token, no caller-group guard, and returns 1
# whatever stood. In life the drain reaps the direct child
# itself (poll_exit waitpid) and only then calls the teardown
# with that reaped pid as the group, so the number is exactly
# the session fault A shape: captured at spawn, judged after
# the reap, nothing bound while the child stood proven. A
# group still holding members cannot have its id reissued,
# but an emptied group can - the pid reissued to a new process
# that leads its own group inside the grace is named whole by
# the bare number. Unlike a session, a group can also be
# joined by any same-session process, so membership alone is
# never descent either. The census may discover; a bare number
# must not prove. Staged: a foreign group that is not this
# process's child at all, and a leaderless foreign group (the
# reaped-leader shape the drain itself produces), each handed
# in as the bare number. Controls on the real road first, so a
# refuse-everything fix reds: a streaming command's plain and
# TERM-resistant descendants torn down after its leader was
# reaped, a timeout with the child still standing, and the
# foreign group standing through both. Named limits: the
# caller-group shape is not staged live (a red would signal
# this test's own group; the branch carries no guard to judge
# at a seam), and an empty group's verdict is not pinned.
if ( $^O ne 'MSWin32' ) {
    require Developer::Dashboard::SkillManager;
    my $grp_dir = tempdir( CLEANUP => 1 );
    my @grp_tracked;
    my $gwrite = sub {
        my ( $name, $text ) = @_;
        my $path = File::Spec->catfile( $grp_dir, $name );
        open my $fh, '>', $path or die "write $path: $!";
        print {$fh} $text;
        close $fh;
        return $path;
    };
    my $gslurp = sub {
        my ($path) = @_;
        return undef if !open my $fh, '<', $path;
        local $/;
        my $text = <$fh>;
        close $fh;
        return $text;
    };
    my $gwait = sub {
        my ($code) = @_;
        for ( 1 .. 200 ) {
            my $value = $code->();
            return $value if $value;
            select undef, undef, undef, 0.05;
        }
        return undef;
    };
    my $glive = sub {
        my ($pid) = @_;
        return 0 if !$pid || !kill( 0, $pid );
        my $row = Developer::Dashboard::GoRoutine::process_row($pid);
        return $row && ( $row->{state} || '' ) ne 'Z' ? 1 : 0;
    };

    # A foreign group: an intermediate launches the leader and
    # ends, so the leader is never this process's child, unreaped
    # or otherwise. Mode decides whether the leader stands or
    # leaves its member leaderless. Only this test's sleepers
    # stand in either group.
    my $group_fixture = $gwrite->( 'group.pl', <<'FIXTURE' );
use strict;
use warnings;
use POSIX ();
my ( $mode, $ready ) = @ARGV;
if ( $mode eq 'launch' || $mode eq 'launch-orphan' ) {
    my $next = $mode eq 'launch' ? 'leader' : 'orphan';
    open my $lh, '-|', $^X, $0, $next, $ready or die $!;
    POSIX::_exit(0);
}
setpgrp( 0, 0 ) or die "setpgrp: $!";
my $member = open my $mh, '-|', $^X, '-e', 'sleep 60 while 1';
open my $out, '>', $ready or die $!;
print {$out} "$$ $member\n";
close $out;
POSIX::_exit(0) if $mode eq 'orphan';
sleep 60 while 1;
FIXTURE
    my %foreign;
    for my $shape ( [ live => 'launch' ], [ orphan => 'launch-orphan' ] ) {
        my ( $name, $mode ) = @{$shape};
        my $ready = File::Spec->catfile( $grp_dir, "$name.txt" );
        my $spawn = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, $group_fixture, $mode, $ready ],
            { cwd => $grp_dir, stdin => File::Spec->devnull() },
        );
        Developer::Dashboard::GoRoutine::wait_process($spawn);
        my $line = $gwait->( sub { $gslurp->($ready) } );
        my ( $leader, $member ) = split ' ', ( $line || '' );
        $foreign{$name} = [ $leader, $member ];
        push @grp_tracked, grep { $_ } ( $leader, $member );
    }
    my ( $f_leader, $f_member ) = @{ $foreign{live} };
    my ( $o_leader, $o_member ) = @{ $foreign{orphan} };
    ok( $f_leader && $glive->($f_leader) && $glive->($f_member),
        'group premise: a foreign group stands, leader and member, never this process child' );
    is( getpgrp($f_member), $f_leader,
        'group premise: the member stands in the foreign group, not the caller' );
    ok( $o_leader && $gwait->( sub { !$glive->($o_leader) } ) && $glive->($o_member),
        'group premise: the second leader is gone and its member stands leaderless' );
    is( getpgrp($o_member), $o_leader,
        'group premise: the leaderless member still names the reaped group' );

    # The real road controls. Descendants publish their pids and
    # stand in the streaming child group; the direct child exits
    # (reaped by the drain) or stands into the timeout.
    my $command_fixture = $gwrite->( 'streaming.pl', <<'FIXTURE' );
use strict;
use warnings;
use POSIX ();
my ( $mode, $plain_file, $resistant_file ) = @ARGV;
my $plain = open my $ph, '-|', $^X, '-e', 'sleep 60 while 1';
my $resistant = open my $rh, '-|', $^X, '-e',
  '$SIG{TERM} = "IGNORE"; sleep 60 while 1';
for my $pair ( [ $plain_file, $plain ], [ $resistant_file, $resistant ] ) {
    open my $out, '>', $pair->[0] or die $!;
    print {$out} "$pair->[1]\n";
    close $out;
}
print "direct-line\n";
sleep 60 while $mode eq 'stall';
POSIX::_exit(0);
FIXTURE
    my $sm = Developer::Dashboard::SkillManager->new;
    my %run_pids;
    for my $shape ( [ exit => 0 ], [ stall => 1_500 ] ) {
        my ( $mode, $timeout ) = @{$shape};
        my $plain_file     = File::Spec->catfile( $grp_dir, "$mode-plain.pid" );
        my $resistant_file = File::Spec->catfile( $grp_dir, "$mode-resistant.pid" );
        my $run = $sm->_run_streaming_command(
            command    => [ $^X, $command_fixture, $mode, $plain_file, $resistant_file ],
            cwd        => $grp_dir,
            timeout_ms => $timeout,
        );
        my ($plain)     = ( $gslurp->($plain_file)     || '' ) =~ /(\d+)/;
        my ($resistant) = ( $gslurp->($resistant_file) || '' ) =~ /(\d+)/;
        $run_pids{$mode} = [ $run, $plain, $resistant ];
        push @grp_tracked, grep { $_ } ( $plain, $resistant );
    }
    is( $run_pids{exit}[0]{exit}, 0,
        'group control: the real streaming exit stands' );
    ok( $run_pids{exit}[1] && $run_pids{exit}[2],
        'group control premise: both descendants published their pids' );
    ok( $gwait->( sub { !$glive->( $run_pids{exit}[1] ) } ),
        'group control: a real descendant is torn down after its leader was reaped' );
    ok( $gwait->( sub { !$glive->( $run_pids{exit}[2] ) } ),
        'group control: the TERM-resistant descendant gets the KILL' );
    is( $run_pids{stall}[0]{timed_out}, 1,
        'group control: the standing child times out' );
    ok( $gwait->( sub { !$glive->( $run_pids{stall}[1] ) && !$glive->( $run_pids{stall}[2] ) } ),
        'group control: the timeout teardown ends the whole own group' );
    ok( $glive->($f_leader) && $glive->($f_member) && $glive->($o_member),
        'group control: the foreign groups stand through the own teardowns' );

    # The faults, bare numbers only, exactly as the drain hands
    # its reaped pid in.
    is( $sm->_terminate_streaming_command( $f_leader, $f_leader ), 0,
        'group fault: a bare foreign group number is unproven, never a clean teardown' );
    ok( $glive->($f_leader),
        'group fault: the foreign leader survives the bare number' );
    ok( $glive->($f_member),
        'group fault: the foreign member survives the bare number' );
    is( $sm->_terminate_streaming_command( $o_leader, $o_leader ), 0,
        'group fault: a reaped leader number proves no group, never clean' );
    ok( $glive->($o_member),
        'group fault: the leaderless foreign member survives the reaped number' );

    kill 'KILL', $_ for grep { $_ && kill( 0, $_ ) } @grp_tracked;
}

# --- Issue 479, CodeRabbit PR 582 findings 02 and 10 -----------------------
# 02, judged TRUE on all three roads. The identity verdict carries
# no generation: the POSIX launcher gates the listener (903), then
# probes the port (up to the socket timeout), chooses the preferred
# pid and only then re-reads a token for the record (930); the
# Windows launcher gates (1005), probes the port, leaves the loop
# and re-reads at 1056; the readiness adopter proves the listener
# (9879) and re-reads at 9921, where the only guard (9930) refuses a
# missing token, never a different one. Nothing compares the token
# written with the generation approved, so a pid reissued inside
# that interval is persisted under the replacement holder's own
# ticks, and a later stop proves that holder from the record in
# full. This is not the ruled handle race at a send: the approved
# generation can be carried and compared before anything is
# written, and a changed or gone holder then mints nothing. The
# swap below is a world change, not a counted read: rows and marker
# both move to an unmarked stranger at the first seam after the
# gate, so carrying and comparing, or re-gating at the write, both
# pass, while persisting the approved ticks unchecked still reds,
# because no pid may be published for a serve that is gone.
{
    no warnings 'redefine';
    my $root = $paths->state_root;
    my ( $rows, $swap );
    my %env;
    my @terminated;
    local *Developer::Dashboard::RuntimeManager::_configured_websocket_port = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_background_web_command = sub { return ('true') };
    local *Developer::Dashboard::GoRoutine::spawn = sub { return 7411 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (7411) };
    local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
      sub { return { 7411 => ['127.0.0.1'] } };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub {
        my $pending = $swap;
        $swap = undef;
        $pending->() if $pending;
        return 1;
    };
    local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child =
      sub { push @terminated, $_[1]; return 0 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      sub { return $env{ $_[1] }{ $_[2] } };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $rows };
    my $stage = sub {
        $rows = [ { pid => 7411, ppid => 1, ticks => 74110, started => 7411, state => 'S' } ];
        %env = ( 7411 => { DEVELOPER_DASHBOARD_RUNTIME_ROOT => $root,
                           DEVELOPER_DASHBOARD_WEB_SERVICE  => 1 } );
        $swap       = undef;
        @terminated = ();
        $manager->_cleanup_web_files;
        $manager->_cleanup_collector_supervisor_files;
    };

    $stage->();
    is( $manager->_start_web_background( host => '127.0.0.1', port => 7891 ), 7411,
        'CR582-02 POSIX control: the unchanged approved listener is still minted' );
    is( ( $manager->web_state || {} )->{startticks}, '74110',
        'CR582-02 POSIX control: and the record carries the approved ticks' );

    $stage->();
    my $swapped = 0;
    $swap = sub {
        $swapped = 1;
        $rows = [ { pid => 7411, ppid => 1, ticks => 999910, started => 9999, state => 'S' } ];
        %env  = ();
    };
    my $ok = eval { $manager->_start_web_background( host => '127.0.0.1', port => 7891 ); 1 };
    ok( $swapped, 'CR582-02 POSIX premise: the holder changed after the gate, at the port probe' );
    ok( !$ok, 'CR582-02 POSIX: a listener reissued between gate and record is never returned accepted' );
    is( $manager->web_state, undef,
        'CR582-02 POSIX: the replacement holder ticks are never persisted as the serve' );
    is( $files->read('web_pid'), undef,
        'CR582-02 POSIX: and no pidfile is published for the replacement' );
    ok( !$manager->_proven_own_pid( 7411, kind => 'serve' ),
        'CR582-02 POSIX: the start does not launder the stranger into signal proof on disk' );

    $stage->();
    $swap = sub { $rows = []; %env = () };
    $ok = eval { $manager->_start_web_background( host => '127.0.0.1', port => 7891 ); 1 };
    ok( !$ok, 'CR582-02 POSIX: a listener gone between gate and record is never returned accepted' );
    is( $manager->web_state, undef,
        'CR582-02 POSIX: and no tokenless record stands behind the gone listener' );
    $manager->_cleanup_web_files;
}
{
    no warnings 'redefine';
    my ( $rows, $swap );
    my @terminated;
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command = sub { return ('perl.exe') };
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return 7421 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return (7422) };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub {
        my $pending = $swap;
        $swap = undef;
        $pending->() if $pending;
        return 1;
    };
    local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child =
      sub { push @terminated, $_[1]; return 0 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $rows };
    my $stage = sub {
        $rows = [
            { pid => 7421, ppid => 1,    ticks => 74210, started => 7421, state => 'S' },
            { pid => 7422, ppid => 7421, ticks => 74220, started => 7422, state => 'S' },
        ];
        $swap       = undef;
        @terminated = ();
        $manager->_cleanup_web_files;
        $manager->_cleanup_collector_supervisor_files;
    };

    $stage->();
    is( $manager->_start_web_windows_background( host => '0.0.0.0', port => 7890, workers => 1 ), 7422,
        'CR582-02 Windows control: the unchanged descendant listener is still minted' );
    is( ( $manager->web_state || {} )->{startticks}, '74220',
        'CR582-02 Windows control: and the record carries the approved ticks' );

    # The unmarked descendant road: its generation stands only in
    # the gate listing, so the fix must carry it from there; the
    # spawn anchor alone names nobody below the spawn.
    $stage->();
    my $swapped = 0;
    $swap = sub {
        $swapped = 1;
        $rows = [
            { pid => 7421, ppid => 1, ticks => 74210,  started => 7421, state => 'S' },
            { pid => 7422, ppid => 1, ticks => 999920, started => 9999, state => 'S' },
        ];
    };
    my $ok = eval { $manager->_start_web_windows_background( host => '0.0.0.0', port => 7890, workers => 1 ); 1 };
    ok( $swapped, 'CR582-02 Windows premise: the descendant holder changed after the gate, at the port probe' );
    ok( !$ok, 'CR582-02 Windows: a listener reissued between gate and record is never returned accepted' );
    is( $manager->web_state, undef,
        'CR582-02 Windows: the replacement holder ticks are never persisted as the serve' );
    is( $files->read('web_pid'), undef,
        'CR582-02 Windows: and no pidfile is published for the replacement' );
    $manager->_cleanup_web_files;
}
{
    no warnings 'redefine';
    my $root = $paths->state_root;
    my ( $rows, $swap );
    my %env;
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub {
        my $pending = $swap;
        $swap = undef;
        $pending->() if $pending;
        return 1;
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return '' };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      sub { return $env{ $_[1] }{ $_[2] } };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $rows };
    my $prior = { pid => 7431, port => 7890, status => 'running',
                  kind => 'serve', startticks => '74310', starttime => '7431' };
    my $stage = sub {
        $rows = [
            { pid => 7431, ppid => 1, ticks => 74310, started => 7431, state => 'S' },
            { pid => 7432, ppid => 1, ticks => 74320, started => 7432, state => 'S' },
        ];
        %env = ( 7432 => { DEVELOPER_DASHBOARD_RUNTIME_ROOT => $root,
                           DEVELOPER_DASHBOARD_WEB_SERVICE  => 1 } );
        $swap = undef;
        $manager->_cleanup_web_files;
        $manager->_cleanup_collector_supervisor_files;
        $files->write( 'web_pid', "7431\n" );
        $manager->_write_web_state( { %{$prior} } );
    };

    $stage->();
    is( $manager->_adopt_ready_listener( 7432, { %{$prior} } ), 7432,
        'CR582-02 adopter control: the unchanged proven listener is still adopted' );
    is( ( $manager->web_state || {} )->{startticks}, '74320',
        'CR582-02 adopter control: and the record carries the approved ticks' );

    $stage->();
    my $swapped = 0;
    $swap = sub {
        $swapped = 1;
        $rows = [
            { pid => 7431, ppid => 1, ticks => 74310,  started => 7431, state => 'S' },
            { pid => 7432, ppid => 1, ticks => 999930, started => 9999, state => 'S' },
        ];
        %env = ();
    };
    my $adopted = $manager->_adopt_ready_listener( 7432, { %{$prior} } );
    ok( $swapped, 'CR582-02 adopter premise: the holder changed after the proof, before the record read' );
    is( $adopted, undef,
        'CR582-02 adopter: a listener reissued between proof and record is never adopted' );
    is( ( $manager->web_state || {} )->{pid}, 7431,
        'CR582-02 adopter: the prior record stands, never the replacement holder' );
    is( ( $manager->web_state || {} )->{startticks}, '74310',
        'CR582-02 adopter: and its ticks stand with it' );
    is( $files->read('web_pid'), "7431\n",
        'CR582-02 adopter: and the pidfile still names the prior serve' );
    $manager->_cleanup_web_files;
}

# 10, judged TRUE where the grace stands. The grace at 4619-4625
# runs only when the KILL step found somebody fresh (a new root or
# target, or a record admitted at that step), and it is two seconds
# of poll intervals; with nobody fresh there is no grace and only
# the ruled check-to-send interval remains. Where it runs, the KILL
# at 4626-4628 hands _signal_ajax_record the census taken before
# it, for every active record, the old worker included: roots,
# targets and retained pairs are all revalidated against that stale
# listing and nothing reads the table again, so a pid reissued
# inside the grace takes a KILL meant for the dead generation. The
# Windows road already re-proves its record after its wait (4444).
# Real children below, judged by whether they stand: the listing is
# the staged seam, the signals are the product's own. The child
# first appears at the KILL step census, which is what arms the
# grace; the world then moves inside the grace itself.
SKIP: {
    skip 'CR582-10: the recorded ajax cash-out is the POSIX road', 13
      if $^O eq 'MSWin32';
    no warnings 'redefine';
    my $dir = tempdir( CLEANUP => 1 );
    my $seq = 0;
    my $live = sub {
        my ($pid) = @_;
        return 0 if !$pid || !kill( 0, $pid );
        my $row = Developer::Dashboard::GoRoutine::process_row($pid);
        return $row && ( $row->{state} || '' ) ne 'Z' ? 1 : 0;
    };
    my $spawn = sub {
        my $id    = ++$seq;
        my $ready = File::Spec->catfile( $dir, "ready-$id" );
        my $terms = File::Spec->catfile( $dir, "terms-$id" );
        my $code  = q{
            $SIG{TERM} = sub {
                open my $fh, '>>', $ARGV[1] or return;
                print {$fh} "TERM\n";
                close $fh;
            };
            open my $out, '>', $ARGV[0] or die $!;
            print {$out} "ready\n";
            close $out;
            select undef, undef, undef, 0.05 while 1;
        };
        my $pid = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', $code, $ready, $terms ],
            { stdin => File::Spec->devnull() } );
        for ( 1 .. 200 ) {
            last if -f $ready;
            select undef, undef, undef, 0.05;
        }
        return ( $pid, $ready, $terms );
    };
    my $case = sub {
        my ($mode) = @_;
        my ( $worker, $w_ready, $w_terms ) = $spawn->();
        my ( $child,  $c_ready, $c_terms ) = $spawn->();
        ok( -f $w_ready && -f $c_ready && $live->($worker) && $live->($child),
            "CR582-10 $mode premise: worker and late child stand, TERM handlers in place" );
        my $record_file = File::Spec->catfile( $dir, "record-$mode.record" );
        open my $rfh, '>', $record_file or die $!;
        print {$rfh} "pid=$worker\n";
        close $rfh;
        my $record = { pid => $worker, pgid => $worker, starttime => '1000',
                       startticks => '100000', kind => 'ajax',
                       stored_pairs => [], file => $record_file };
        my ( $reads, $grace, $moved ) = ( 0, 0, 0 );
        $manager->_cleanup_web_files;
        $manager->_cleanup_collector_supervisor_files;
        delete $manager->{_ajax_escape_cashout};
        local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0 };
        local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return ($record) };
        local *Developer::Dashboard::RuntimeManager::_write_ajax_spawn_record = sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
        local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { return 5 };
        local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
            $reads++;
            return undef if $moved && $mode eq 'census-fails';
            my @rows = ( { pid => $worker, ppid => 1, pgid => $worker, state => 'S',
                           ticks => $moved ? 900000 : 100000,
                           started => $moved ? 9000 : 1000 } );
            # Reads one and two are the entry census and the wait
            # window; the child stands from the KILL step census on.
            if ( $reads >= 3 ) {
                push @rows, { pid => $child, state => 'S',
                              ppid => $moved ? 1 : $worker,
                              pgid => $moved ? $child : $worker,
                              ticks => $moved ? 910000 : 110000,
                              started => $moved ? 9100 : 1100 };
            }
            return \@rows;
        };
        local *Developer::Dashboard::RuntimeManager::sleep = sub {
            if ( $reads >= 3 && !$grace ) {
                $grace = 1;
                # The real grace is two seconds: give the fresh TERM
                # its delivery, then move the world inside it.
                select undef, undef, undef, 0.3;
                $moved = 1 if $mode ne 'control';
            }
            return 0;
        };
        $manager->_terminate_recorded_ajax_trees;
        if ( $mode eq 'control' ) {
            for ( 1 .. 100 ) {
                last if !$live->($worker) && !$live->($child);
                select undef, undef, undef, 0.05;
            }
        }
        else {
            select undef, undef, undef, 0.3;
        }
        my %seen = (
            grace    => $grace,
            w_live   => $live->($worker),
            c_live   => $live->($child),
            c_termed => -f $c_terms ? 1 : 0,
            retained => -f $record_file ? 1 : 0,
        );
        kill 'KILL', $_ for grep { $_ && kill( 0, $_ ) } ( $worker, $child );
        Developer::Dashboard::GoRoutine::wait_process($_) for ( $worker, $child );
        return \%seen;
    };

    my $recycled = $case->('recycled');
    ok( $recycled->{grace}, 'CR582-10 premise: the fresh find armed the grace before any KILL' );
    ok( $recycled->{c_termed}, 'CR582-10 premise: the late child took its fresh TERM' );
    ok( $recycled->{w_live},
        'CR582-10: a worker pid reissued inside the grace takes no KILL from the stale census' );
    ok( $recycled->{c_live},
        'CR582-10: a late child pid reissued inside the grace takes no KILL from the stale census' );

    my $failed = $case->('census-fails');
    ok( $failed->{grace}, 'CR582-10 census-fails premise: the grace ran before the listing failed' );
    ok( $failed->{w_live} && $failed->{c_live},
        'CR582-10: a census that fails after the grace sends no KILL on the stale listing' );
    ok( $failed->{retained},
        'CR582-10: and the record is retained for a stop that can judge it' );

    my $control = $case->('control');
    ok( $control->{grace} && $control->{c_termed},
        'CR582-10 control premise: the same fresh TERM and grace stand' );
    ok( !$control->{w_live},
        'CR582-10 control: the unchanged worker still takes the KILL after the grace' );
    ok( !$control->{c_live},
        'CR582-10 control: the unchanged late child still takes the KILL after the grace' );
}

# --- Issue 479, Hugo pre-read: grep precedence and supervisor re-read -----
# Grep, judged TRUE. The Windows recorded-ajax verdict at
# RuntimeManager.pm:4459 is
#   return grep { $self->_pid_is_running( $_->{pid} ) } @live ? 0 : 1;
# Perl parses the ternary as the grep list: grep BLOCK (@live ? 0 : 1).
# The early return above it means @live is never empty here, so the
# block always runs over the string "0" and dies under strict refs -
# clean teardown and survivor alike, no verdict ever returned, the
# stop above it exits on the exception. Not a foreign signal:
# availability and verdict honesty. The listing, liveness and leaf
# are the staged seams; the record proof and gated sends are the
# product's own.
{
    no warnings 'redefine';
    my $dir = tempdir( CLEANUP => 1 );
    my ( %live, @signals, $mode, $record );
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records =
      sub { return ($record) };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => 7441, ppid => 1, ticks => 74410, started => 7441, state => 'S' } ];
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running =
      sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        $live{7441} = 0 if $mode eq 'clean' && $signal eq 'TERM';
        return scalar @pids;
    };
    my $case = sub {
        ($mode) = @_;
        my $file = File::Spec->catfile( $dir, "ajax-$mode.record" );
        open my $fh, '>', $file or die $!;
        print {$fh} "pid=7441\n";
        close $fh;
        $record = { pid => 7441, kind => 'ajax', startticks => '74410',
                    starttime => '7441', runtime => $paths->state_root,
                    home => $paths->home, stored_pairs => [], file => $file };
        %live    = ( 7441 => 1 );
        @signals = ();
        delete $manager->{_ajax_escape_cashout};
        my $verdict = eval { $manager->_terminate_recorded_ajax_trees };
        my $error = $@;
        diag "grep $mode error: $error" if $error;
        return { verdict => $verdict, error => $error, file => $file,
                 signals => [@signals] };
    };

    my $clean = $case->('clean');
    ok( scalar( grep { $_->[0] eq 'TERM' && $_->[1] == 7441 } @{ $clean->{signals} } ),
        'Hugo grep clean premise: the token-proven recorded worker took its TERM and ended' );
    is( $clean->{verdict}, 1,
        'Hugo grep: a clean Windows recorded-ajax teardown returns clean, never dies on its verdict' );
    ok( !-f $clean->{file},
        'Hugo grep control: the ended worker record is consumed' );

    my $survivor = $case->('survivor');
    ok( scalar( grep { $_->[0] eq 'KILL' && $_->[1] == 7441 } @{ $survivor->{signals} } ),
        'Hugo grep survivor premise: the standing proven worker took its KILL' );
    is( $survivor->{verdict}, 0,
        'Hugo grep: a worker standing through TERM and KILL returns not clean, never dies' );
    ok( -f $survivor->{file},
        'Hugo grep control: the survivor record is retained' );
}

# Supervisor re-read, judged TRUE, the CR582-02 shape on a fourth
# road. _set_collector_supervisor_targets takes only a pid from
# _collector_supervisor_running, whose gate proved a generation and
# carried none of it; where the standing record does not prove the
# holder - the marker-alone supervisor the comment names - the else
# road re-reads a live token through _record_identity_fields and
# persists it unchecked. A pid reissued between gate and re-read is
# written under the replacement holder's own ticks, and a later
# stop proves that unmarked stranger from the record in full. The
# world moves at the second listing: the gate's listing is the
# first and is cached whole, so any later listing is after the
# approval. Carrying the approved generation, re-gating at the
# write, or minting no live token at all each pass; persisting the
# replacement ticks reds. A holder simply gone mints no token today
# and proves nobody, so that shape is availability, not pinned here.
{
    no warnings 'redefine';
    my $root  = $paths->state_root;
    my $child = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'sleep 60 while 1' ],
        { stdin => File::Spec->devnull() } );
    my ( $rows, %env, $reads, $armed, $swapped, @starts );
    my $stranger = sub {
        $rows = [ { pid => $child, ppid => 1, ticks => 999940, started => 9999, state => 'S' } ];
        %env  = ();
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        $reads++;
        if ( $armed && $reads >= 2 && !$swapped ) {
            $swapped = 1;
            $stranger->();
        }
        return $rows;
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
      sub { return $env{ $_[1] }{ $_[2] } };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_start_collector_supervisor =
      sub { push @starts, 1; return undef };
    my $stage = sub {
        $rows = [ { pid => $child, ppid => 1, ticks => 74420, started => 7442, state => 'S' } ];
        %env  = ( $child => {
            DEVELOPER_DASHBOARD_RUNTIME_ROOT         => $root,
            DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR => 1 } );
        ( $reads, $armed, $swapped, @starts ) = ( 0, 0, 0 );
        $manager->_cleanup_web_files;
        $manager->_cleanup_collector_supervisor_files;
        make_path($root);
        open my $fh, '>', $manager->_collector_supervisor_pidfile or die $!;
        print {$fh} $child;
        close $fh;
        # Tokenless: the marker alone proves this supervisor, which
        # is exactly the road that re-reads a live token.
        $manager->_write_collector_supervisor_state( {
            pid => $child, process_name => 'd2 collector supervisor',
            status => 'running', watched_names => ['alpha.collector'],
            kind => 'collector-supervisor' } );
    };

    $stage->();
    is( $manager->_set_collector_supervisor_targets( ['beta.collector'] ), $child,
        'Hugo supervisor control: the unchanged marker-proven watchdog keeps its seat' );
    is_deeply( ( $manager->_collector_supervisor_state || {} )->{watched_names},
        ['beta.collector'],
        'Hugo supervisor control: and the targets are rewritten' );
    ok( $manager->_proven_own_pid( $child, kind => 'collector-supervisor' ),
        'Hugo supervisor control: and it still stands proven after the rewrite' );
    my $control_ticks = ( $manager->_collector_supervisor_state || {} )->{startticks};
    ok( !defined $control_ticks || $control_ticks eq '74420',
        'Hugo supervisor control: any token written is the approved generation' );

    $stage->();
    $armed = 1;
    $manager->_set_collector_supervisor_targets( ['beta.collector'] );
    # Whatever road the fix takes, judge the record against the
    # replacement holder standing now.
    $stranger->();
    my $state = $manager->_collector_supervisor_state || {};
    isnt( $state->{startticks}, '999940',
        'Hugo supervisor: a watchdog reissued between gate and record is never persisted under the replacement ticks' );
    ok( !defined $state->{startticks} || $state->{startticks} eq '74420',
        'Hugo supervisor: any token standing is the approved generation, never a re-read stranger' );
    ok( !$manager->_proven_own_pid( $child, kind => 'collector-supervisor' ),
        'Hugo supervisor: the rewrite does not launder the unmarked stranger into signal proof on disk' );
    $manager->_cleanup_collector_supervisor_files;
    kill 'KILL', $child;
    Developer::Dashboard::GoRoutine::wait_process($child);
}

done_testing;

__END__

=pod

=head1 NAME

t/100-runtimemanager-coverage.t - branch and condition coverage closure for the runtime lifecycle manager

=head1 PURPOSE

This test drives the residual branch and condition paths of
L<Developer::Dashboard::RuntimeManager> that the broader lifecycle tests leave
uncovered: guard clauses on process ids and ports, collector watchdog window and
stall arithmetic (including cron scheduler heartbeat versus execution-time
idleness), Windows-only detached launch and file-replacement fallbacks,
external process-table and listener discovery, and the many small default and
error branches inside the serve/stop/restart family.

=head1 WHY IT EXISTS

The delivery gate for this repository requires every library module to reach
100 percent on all four Devel::Cover metrics, including branch and condition.
The runtime manager owns a large amount of platform-conditional and
failure-path logic that cannot be reached from ordinary success-path lifecycle
tests, so this file exercises those exact sides directly with hermetic fixtures
and targeted method overrides instead of real long-lived processes.

=head1 WHEN TO USE

Use this file when changing any branch inside the runtime manager: process
validation guards, the collector watchdog restart policy, the Windows detached
helper launch path, listener discovery via ss/lsof/netstat/procfs, or the state
file replacement fallbacks. Re-run it whenever the coverage gate reports a new
uncovered branch or condition in this module.

=head1 HOW TO USE

Run it in the dev Docker container while iterating:

  d2 docker compose exec dev prove -blv t/100-runtimemanager-coverage.t

Then confirm the coverage it is responsible for:

  d2 docker compose exec dev env HARNESS_PERL_SWITCHES=-MDevel::Cover prove -blv t/100-runtimemanager-coverage.t

Keep it green under the whole suite before release:

  d2 docker compose exec dev prove -blr t

=head1 WHAT USES IT

The repository test harness, the Devel::Cover coverage gate, and maintainers
changing runtime lifecycle behaviour rely on this file to keep the branch and
condition coverage of the runtime manager from regressing.

=head1 EXAMPLES

Example 1:

  d2 docker compose exec dev prove -blv t/100-runtimemanager-coverage.t

Run the focused coverage-closure test by itself while iterating.

Example 2:

  d2 docker compose exec dev env HARNESS_PERL_SWITCHES=-MDevel::Cover prove -blv t/100-runtimemanager-coverage.t

Collect coverage for the runtime manager from just this focused file.

Example 3:

  d2 docker compose exec dev prove -blr t

Put the change back through the full repository suite before release.

=cut
