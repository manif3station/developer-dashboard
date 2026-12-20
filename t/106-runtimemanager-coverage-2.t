#!/usr/bin/env perl

use strict;
use warnings;
use utf8;

use Cwd qw(getcwd);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use lib 'lib';

use Developer::Dashboard::Config;
use Developer::Dashboard::Collector;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;
use Developer::Dashboard::GoRoutine ();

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
    # Make every internal poll loop instant and hermetic.
    *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
}

my $RM = 'Developer::Dashboard::RuntimeManager';

# A minimal collector runner: none of the target methods drive real loops.
{
    package Local::Runner;
    sub new           { return bless {}, shift }
    sub running_loops { return () }
    sub start_loop    { return 4242 }
    sub stop_loop     { return 1 }
}

my $original_cwd = getcwd();
my $test_cwd     = tempdir( CLEANUP => 1 );
chdir $test_cwd or die "Unable to chdir to $test_cwd: $!";

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
local $ENV{DEVELOPER_DASHBOARD_CHECKERS};

my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $runner = Local::Runner->new;

my $manager = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub { return bless {}, 'Local::Server' },
    config      => $config,
    files       => $files,
    paths       => $paths,
    runner      => $runner,
);

# Ensure the runtime state root exists so we can plant supervisor pid files.
make_path( $paths->state_root ) if !-d $paths->state_root;

# ---------------------------------------------------------------------------
# Environment-driven tuning knobs: exercise every condition cell of the
# "defined $value && $value =~ /re/ && $value > 0" guards (source lines
# 1758, 1769, 1781, 3193) plus the fractional interval guard (line 1792).
# ---------------------------------------------------------------------------
my @env_int_cases = (
    [ '_collector_restart_limit',          'DEVELOPER_DASHBOARD_COLLECTOR_RESTART_LIMIT',           3 ],
    [ '_collector_restart_window_seconds', 'DEVELOPER_DASHBOARD_COLLECTOR_RESTART_WINDOW_SECONDS', 300 ],
    [ '_collector_stall_grace_seconds',    'DEVELOPER_DASHBOARD_COLLECTOR_STALL_GRACE_SECONDS',     10 ],
    [ '_runtime_stability_polls',          'DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS',          300 ],
);
for my $case (@env_int_cases) {
    my ( $method, $var, $default ) = @{$case};
    {
        delete local $ENV{$var};
        is( $manager->$method, $default, "$method falls back to its default when the override is unset" );
    }
    {
        local $ENV{$var} = 'abc';
        is( $manager->$method, $default, "$method ignores a non-numeric override" );
    }
    {
        local $ENV{$var} = '0';
        is( $manager->$method, $default, "$method ignores a zero override" );
    }
    {
        local $ENV{$var} = '7';
        is( $manager->$method, 7, "$method honors a positive integer override" );
    }
}

{
    my $var = 'DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR_POLL_INTERVAL';
    {
        delete local $ENV{$var};
        is( $manager->_collector_supervisor_poll_interval, 5, 'poll interval default when the override is unset' );
    }
    {
        local $ENV{$var} = 'abc';
        is( $manager->_collector_supervisor_poll_interval, 5, 'poll interval ignores a non-numeric override' );
    }
    {
        local $ENV{$var} = '0';
        is( $manager->_collector_supervisor_poll_interval, 5, 'poll interval ignores a zero override' );
    }
    {
        local $ENV{$var} = '2.5';
        is( $manager->_collector_supervisor_poll_interval, 2.5, 'poll interval honors a fractional override' );
    }
}

# ---------------------------------------------------------------------------
# _managed_ajax_processes: issue 479. A d2 ajax title and a singleton
# environ name are candidacy, never identity. Only this runtime's own
# runtime-root marker (or a token-exact ajax record / bound descent,
# pinned elsewhere) claims a worker; empty, absent and foreign markers
# claim nobody, an empty runtime root claims nobody, and procfs being
# unavailable never upgrades a markerless title. The proven own-marker
# worker beside each refusal is the positive control. Evidence seams
# only are stubbed (table, environ reads); the identity gate is real.
# ---------------------------------------------------------------------------
{
    no warnings 'redefine';
    my ( @procs, %markers, %singletons, $procfs, $state_root );
    local *Developer::Dashboard::RuntimeManager::_find_processes_by_prefix = sub { return @procs };
    local *Developer::Dashboard::RuntimeManager::_ps_processes             = sub { return @procs };
    local *Developer::Dashboard::RuntimeManager::_proc_owned_by_current_user = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_read_process_title       = sub { return undef };

    # Issue 479 hostile eleven: the root names the runtime, never the
    # kind, and the singleton name is candidacy, not a kind word. Every
    # staged worker therefore carries the ajax word its spawner sets
    # (AJAX_FILE, and no other kind word) - the empty, absent and
    # foreign twins included, so each is refused for its root, never
    # for a missing word - and stands in the listing with a readable
    # start token, parent 1 so no descent is invented. The earlier
    # reader answered the root value for every non-singleton key, so
    # the own holder read as ajax, collector and collector-worker at
    # once (a conflict) over an empty listing: refused twice over,
    # neither time for the reason these cells judge. Only the named
    # keys read now; every other kind word is absent.
    my $listed_started = time() - 60;
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [
            map {
                {   pid     => $_->{pid} + 0,
                    ppid    => 1,
                    pgid    => $_->{pid} + 0,
                    state   => 'S',
                    ticks   => 1000 + $_->{pid},
                    started => $listed_started,
                }
            } @procs
        ];
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        my ( $self, $pid, $key ) = @_;
        return '/staged/ajax.pl' if $key eq 'DEVELOPER_DASHBOARD_AJAX_FILE';
        my $table =
            $key eq 'DEVELOPER_DASHBOARD_AJAX_SINGLETON' ? \%singletons
          : $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT'   ? \%markers
          :                                                undef;
        return undef if !$table;
        return exists $table->{$pid} ? $table->{$pid} : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return $procfs };
    local *Developer::Dashboard::PathRegistry::state_root          = sub { return $state_root };

    $state_root = '/root';
    $procfs     = 1;
    @procs      = (
        { pid => 101, args => 'd2 ajax: a' },
        { pid => 102, args => 'd2 ajax: b' },
        { pid => 103, args => 'd2 ajax: c' },
        { pid => 104, args => 'd2 ajax: d' },
    );
    %markers    = ( 101 => '', 103 => '/root', 104 => 'other' );
    %singletons = ( 101 => 'a', 102 => 'b', 103 => 'c', 104 => 'd' );
    is_deeply(
        [ map { $_->{pid} } $manager->_managed_ajax_processes ],
        [103],
        'issue 479: _managed_ajax_processes claims only the own-marker worker, never empty, absent or foreign markers'
    );

    # An empty runtime root is no scope at all: no marker can be this
    # runtime's own, so titled singleton workers stay unproven.
    $state_root = '';
    $procfs     = 1;
    @procs      = (
        { pid => 101, args => 'd2 ajax: a' },
        { pid => 102, args => 'd2 ajax: b' },
    );
    %markers    = ( 101 => '' );
    %singletons = ( 101 => 'a', 102 => 'b' );
    is_deeply(
        [ map { $_->{pid} } $manager->_managed_ajax_processes ],
        [],
        'issue 479 TRUE FAULT: an empty runtime root claims no ajax worker by title or singleton name'
    );

    # Procfs unavailable: the singleton scan never runs, the
    # markerless title is still unproven, and the own-marker control
    # beside it - root, ajax word and listed token - is still claimed
    # on the title road through the gate.
    $state_root = '/root';
    $procfs     = 0;
    @procs      = (
        { pid => 102, args => 'd2 ajax: b' },
        { pid => 103, args => 'd2 ajax: c' },
    );
    %markers    = ( 103 => '/root' );
    %singletons = ( 102 => 'b', 103 => 'c' );
    is_deeply(
        [ map { $_->{pid} } $manager->_managed_ajax_processes ],
        [103],
        'issue 479: procfs unavailable never claims a markerless ajax title, own-marker control claimed'
    );
}

# ---------------------------------------------------------------------------
# _collector_supervisor_running: exercise every short-circuit stage of the
# five-term guard on source line 1634, including the previously-missing
# "alive but a different pid namespace" arm.
# ---------------------------------------------------------------------------
{
    no warnings 'redefine';
    # Issue 479: the supervisor judgement itself is real. A pidfile
    # number proves nobody; the proven fixture carries this runtime's
    # own runtime-root marker plus the supervisor shape (its environ
    # flag, which is also the kind word the gate asks for), and the
    # non-supervisor control carries the own marker with no supervisor
    # shape at all. Hostile eleven: the holder stands in the listing
    # with a readable start token, parent 1 so no descent is invented
    # - over the earlier empty listing the proven cell was refused
    # for a missing generation, not judged on its root and flag, and
    # the root-alone control below is refused for its missing kind
    # and shape, never for a missing token. This is the flag road
    # t/46 proves direct, not a title cell: no title stands here.
    my ( $ns, $super ) = ( 1, 1 );
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return $ns };
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows     = sub {
        return [ { pid => $$, ppid => 1, pgid => $$, state => 'S', ticks => '123456', started => '1000' } ];
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub {
        my ( $self, $pid, $key ) = @_;
        return $paths->state_root if $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return $super ? '1' : undef if $key eq 'DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR';
        return undef;
    };

    my $pidfile = $manager->_collector_supervisor_pidfile;
    my $plant   = sub {
        my ($content) = @_;
        open my $fh, '>', $pidfile or die "Unable to write $pidfile: $!";
        print {$fh} $content;
        close $fh;
    };

    $plant->('');
    is( $manager->_collector_supervisor_running, undef, 'supervisor running: empty pid file yields undef' );

    $plant->('abc');
    is( $manager->_collector_supervisor_running, undef, 'supervisor running: non-numeric pid yields undef' );

    $plant->('999999');
    is( $manager->_collector_supervisor_running, undef, 'supervisor running: dead numeric pid yields undef' );

    $ns = 0;
    $plant->("$$");
    is( $manager->_collector_supervisor_running, undef, 'supervisor running: live pid in another namespace yields undef' );

    $ns    = 1;
    $super = 0;
    $plant->("$$");
    is( $manager->_collector_supervisor_running, undef, 'issue 479: supervisor running: own marker with no supervisor shape yields undef' );

    $super = 1;
    $plant->("$$");
    is( $manager->_collector_supervisor_running, $$ + 0, 'issue 479: supervisor running: own-marker supervisor-shaped pid is returned' );

    $manager->_cleanup_collector_supervisor_files;
}

# ---------------------------------------------------------------------------
# _merge_collector_supervisor_targets: cover the "$names || []" branch on
# source line 1405 for both a truthy and a falsy names argument, and for both
# an empty and a populated persisted watch set.
# ---------------------------------------------------------------------------
{
    no warnings 'redefine';
    my $sup_state = {};
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return $sup_state };
    local *Developer::Dashboard::RuntimeManager::_set_collector_supervisor_targets = sub {
        my ( $self, $targets ) = @_;
        return scalar @{ $targets || [] };
    };

    $sup_state = {};
    is( $manager->_merge_collector_supervisor_targets( ['alpha'] ), 1, 'merge with a truthy names list and an empty watch set' );
    is( $manager->_merge_collector_supervisor_targets(undef),       0, 'merge with an undef names list defaults to an empty list' );

    $sup_state = { watched_names => ['xray'] };
    is( $manager->_merge_collector_supervisor_targets( ['bravo'] ), 2, 'merge unions a truthy names list with the persisted watch set' );
}

# ---------------------------------------------------------------------------
# _start_web_windows_background: issue 479. The listener is minted only
# on proven identity - here bound descent from the tokened spawn
# (listed child, started not before the spawn). A listener on the port
# that nothing proves is named in the failure, never recorded, and the
# spawn family alone is torn down.
# ---------------------------------------------------------------------------
{
    no warnings 'redefine';
    my @listeners = (4321);
    my @terminated;
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command  = sub { return ('serve') };
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return 4242 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port          = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections      = sub { return 1 };
    # Issue 734: the judged-host address read (620) was the
    # one seam this block never staged, so the synthetic
    # listeners drove a real netstat every poll and, never
    # being named by it, repeated PowerShell
    # Get-NetTCPConnection refreshes across the whole
    # exhaustion - build 1435 lost cells 35-47 on Windows
    # to the FAIL-SAFE. Both synthetic listeners stand
    # named on the wildcard the start judges, so a wrong
    # address here filters them and the cells below red;
    # the poll count and every assertion stand whole. The
    # real tables behind the seam are recorders, so this
    # block reaching one again is a red, never a slow leg.
    my @real_tables;
    local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port = sub {
        my ( $self, $port, @candidates ) = @_;
        return { map { $_ => ['0.0.0.0'] } @candidates };
    };
    local *Developer::Dashboard::RuntimeManager::_listener_addrs_from_table       = sub { push @real_tables, 'addrs'; return {} };
    local *Developer::Dashboard::RuntimeManager::_powershell_listener_table       = sub { push @real_tables, 'powershell'; return [] };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_netstat = sub { push @real_tables, 'netstat'; return () };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows       = sub { push @real_tables, 'cim'; return undef };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker         = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_procfs_available                = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows                  = sub {
        return [
            { pid => 4242, ppid => 1,    ticks => 1000, started => 100, state => 'S' },
            { pid => 4321, ppid => 4242, ticks => 1100, started => 101, state => 'S' },
            { pid => 4322, ppid => 1,    ticks => 900,  started => 99,  state => 'S' },
        ];
    };
    # Issue 479, PR 582 review: _gated_terminate takes the
    # exact-pid taskkill backend on Windows and the GoRoutine
    # leaf on POSIX, so stubbing the leaf alone sent these
    # synthetic pids to a real taskkill on the Windows leg and
    # left the recorder blind to the teardown. Both backends
    # record into the same list; no synthetic pid reaches a
    # real signal on either platform.
    local *Developer::Dashboard::GoRoutine::terminate_process = sub { push @terminated, $_[0]; return 1 };
    local *Developer::Dashboard::RuntimeManager::_kill_exact_pids = sub {
        my ( $self, @pids ) = @_;
        push @terminated, @pids;
        return scalar @pids;
    };
    local *Developer::Dashboard::GoRoutine::wait_process      = sub { return 255 };

    my $pid = $manager->_start_web_windows_background(
        host    => '0.0.0.0',
        port    => 7890,
        workers => 1,
        ssl     => 0,
    );
    is( $pid, 4321, 'issue 479: _start_web_windows_background returns the listener proven by bound descent from the spawn' );
    is( $manager->web_state->{startticks}, '1100', 'issue 479: the minted Windows record carries the proven listener start ticks' );
    $manager->_cleanup_web_files;

    @listeners = (4322);
    my $err = eval {
        $manager->_start_web_windows_background( host => '0.0.0.0', port => 7890, workers => 1, ssl => 0 );
        1;
    } ? '' : $@;
    like( $err, qr/unproven listener\(s\) 4322/, 'issue 479: an unproven Windows listener is named, never minted as this serve' );
    is( $manager->web_state, undef, 'issue 479: no web state stands behind the unproven Windows listener' );
    is_deeply( \@terminated, [4242], 'issue 479: only the spawned child is torn down, the unproven listener takes no signal' );
    is_deeply( \@real_tables, [], 'issue 734: the synthetic Windows starts reach no real netstat, PowerShell or CIM table' );
}

# ---------------------------------------------------------------------------
# _listener_pids_for_port (Windows PowerShell path): cover both condition
# nodes of source line 2763, including the empty-stdout arm.
# ---------------------------------------------------------------------------
{
    no warnings 'redefine';
    my @cap;
    local *Developer::Dashboard::RuntimeManager::is_windows                        = sub { return 1 };
    # DD-753: the PowerShell executable is resolved now rather than hardcoded, so
    # forcing is_windows is not enough - without a resolvable command the sub
    # returns early and the three fallback assertions below would pass for the
    # WRONG reason (empty from the early return, not from the fallback path).
    local *Developer::Dashboard::RuntimeManager::_powershell_command              = sub { return 'pwsh' };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_netstat = sub { return () };
    local *Developer::Dashboard::RuntimeManager::capture                           = sub (&) { return @cap };

    @cap = ( '', '', 1 );
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [], 'windows listener lookup: non-zero exit falls back' );

    @cap = ( undef, '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [], 'windows listener lookup: undef stdout falls back' );

    @cap = ( '', '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [], 'windows listener lookup: empty stdout falls back' );

    @cap = ( "123\n456\n123\n", '', 0 );
    is_deeply( [ $manager->_listener_pids_for_port(7890) ], [ 123, 456 ], 'windows listener lookup: parses and de-duplicates pids' );
}

# ---------------------------------------------------------------------------
# _read_process_state: cover both arms of the /proc stat regex on source line
# 3332 by feeding a real stat line and a defined-but-empty read.
# ---------------------------------------------------------------------------
{
    no warnings 'redefine';
    my $slurp;
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_slurp_proc_file  = sub { return $slurp };

    $slurp = '4242 (perl) S 1 4242 4242 0';
    is( $manager->_read_process_state(4242), 'S', '_read_process_state extracts the state letter from a real stat line' );

    $slurp = '';
    is( $manager->_read_process_state(4242), undef, '_read_process_state returns undef when the stat line does not match' );

    $slurp = undef;
    is( $manager->_read_process_state(4242), undef, '_read_process_state returns undef when the stat file is unreadable' );
}

# ---------------------------------------------------------------------------
# _read_process_env_marker: cover both arms of the KEY=VALUE split guard on
# source line 3251. Our own environ supplies well-formed pairs; a child whose
# process title has overwritten its environ region supplies the malformed
# pairs that make the skip branch fire.
# ---------------------------------------------------------------------------
{
    # /proc/self/environ reflects the environ captured at process start, so we
    # assert a well-formed pair was parsed rather than the value of a variable
    # mutated after startup.
    my $home_value = $manager->_read_process_env_marker( $$, 'HOME' );
    SKIP: {
        skip 'current process environment requires procfs', 1 if !-r "/proc/$$/environ";
        ok( defined $home_value && $home_value ne '',
            '_read_process_env_marker reads a well-formed KEY=VALUE pair from the current process' );
    }
    is( $manager->_read_process_env_marker( $$, 'DD_ABSENT_KEY_XYZ' ), undef, '_read_process_env_marker returns undef for an absent key' );

    my $worker_title = 'd2 collector coverage worker ' . ( 'z' x 512 );
    my $worker_script = q{
        my ($title) = @ARGV;
        $0 = $title;
        select undef, undef, undef, 5;
        exit 0;
    };
    my $child = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', $worker_script, $worker_title ],
        {},
    );

    my $environ = "/proc/$child/environ";
    my $ready   = 0;
    for ( 1 .. 200 ) {
        if ( -r $environ ) { $ready = 1; last }
        select undef, undef, undef, 0.02;
    }
    SKIP: {
        skip 'child /proc environ not readable on this host', 1 if !$ready;
        my $marker = $manager->_read_process_env_marker( $child, 'DD_ABSENT_KEY_XYZ' );
        is( $marker, undef, '_read_process_env_marker skips malformed environ entries and returns undef' );
    }
    Developer::Dashboard::GoRoutine::terminate_process( $child, 'KILL' );
    Developer::Dashboard::GoRoutine::wait_process($child);
}

chdir $original_cwd or die "Unable to restore cwd: $!";

done_testing;

__END__

=pod

=head1 NAME

t/106-runtimemanager-coverage-2.t - branch and condition closure for the runtime lifecycle manager

=head1 PURPOSE

This test drives the residual branch and condition arms of
C<Developer::Dashboard::RuntimeManager> that the rest of the suite never
reaches: the empty-runtime-root arms of the managed Ajax worker filter, the
alive-but-foreign-namespace arm of the collector supervisor discovery guard,
the environment-tuning fallbacks, the Windows PowerShell listener parser, the
process-state and process-environ readers, and the Windows background
state-assembly path. It exists so those arms are exercised by a real,
observable behavior rather than an annotation.

=head1 WHY IT EXISTS

The all-metric coverage gate requires C<lib/> to report 100.0 on statement,
subroutine, branch, AND condition. The runtime manager accumulated a handful of
short-circuit arms and environ/stat edge cases that only occur against live
process trees or Windows hosts, so ordinary functional tests left them dark.
Two of those arms were previously masked with C<# uncoverable> annotations even
though real dashboard processes (whose C<$0> rewrite scrambles their environ,
and whose stat reads can come back empty) genuinely reach them; this test
replaces those annotations with executed coverage.

=head1 WHEN TO USE

Use this file when changing runtime lifecycle discovery, the collector
watchdog supervisor, the managed Ajax worker filter, the process
inspection helpers, or the Windows web-service background launch path.

=head1 HOW TO USE

Run C<d2 docker compose exec dev prove -blv t/106-runtimemanager-coverage-2.t> while iterating on the
runtime manager. Keep it green under C<d2 docker compose exec dev prove -blr t>, and confirm the runtime
manager still reports 100.0 on every Devel::Cover metric before release.

=head1 WHAT USES IT

Developers during TDD, the repository test suite, and the coverage gate use
this file to keep the runtime manager's process-lifecycle edge cases exercised.

=head1 EXAMPLES

Example 1:

  d2 docker compose exec dev prove -blv t/106-runtimemanager-coverage-2.t

Run the dedicated runtime-manager branch/condition closure check by itself.

Example 2:

  d2 docker compose exec dev prove -blr t

Run it inside the full repository suite before release.

=cut
