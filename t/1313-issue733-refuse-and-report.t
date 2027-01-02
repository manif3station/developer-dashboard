#!/usr/bin/env perl

use strict;
use warnings;

# Issue 733: collector start must REFUSE-AND-REPORT over a live
# unproven record, on both start roads.
#
# The ticket: CollectorRunner::_adopt_existing_loop_if_running
# (called by start_loop) and RuntimeManager's supervisor start
# (_start_collector_supervisor, and its caller
# _set_collector_supervisor_targets) discard a live same-namespace
# loop or supervisor record that identity proof cannot prove,
# clean or overwrite its files, and spawn a duplicate in silence.
# The holder is left alive and invisible: stop and status can
# never see it again.
#
# Requirement 1 (the executed start reproduction) was staged by
# the original tester on master ddab0eaee0d8 (2 Jan 2027), both
# roads, throwaway homes, own sleeper children only, no unproven
# pid signalled. What it showed, case by case:
# - Loop, live unproven tokenless record: silent cleanup and
#   spawn-over. Live holder behind an intact token that positively
#   mismatches (foreign generation): silent cleanup and spawn-over.
#   Torn state naming a live pid: a warning about the unreadable
#   state, then spawn-over anyway, files overwritten. State file
#   holding [] naming a live pid: start spawns, the spawn's own
#   state publication dies raw 'Not a HASH reference'
#   (CollectorRunner.pm _write_loop_state) and the spawned process
#   is torn down - a crash shape, not a refusal, and the holder is
#   never named. [] state behind a PROVEN marker holder: start
#   dies raw 'Not a HASH reference' in the adopt state write.
#   A real loop whose record files are deleted at steady state
#   (managed, state-confirms and process-table discovery all read
#   false): a second start spawns a duplicate; the original keeps
#   collecting, invisible. Dead loop record with a live recorded
#   worker: silent spawn, the worker's record overwritten.
#   Torn state with nobody discoverable: start spawns (the ruled
#   outcome) but in silence - nothing names the torn record.
# - Supervisor, live unproven record: the targets caller rewrites
#   the state first (pid dropped, status 'starting') and then
#   spawns over it; direct start's running check silently cleans
#   both files and spawns over it. Foreign token mismatch through
#   the targets caller: silent rewrite and spawn-over. Torn
#   supervisor state with nobody discoverable: spawns, silent.
# - Watchdog (_supervise_collectors_once) over a live unproven
#   loop record: a duplicate loop is spawned and the collector
#   status is written running=1, watchdog_status 'running' - the
#   dashboard shows healthy over two loops.
# - Controls at the same head: dead and absent records start
#   cleanly on both roads; a proven own loop adopts with no
#   duplicate; a proven own supervisor returns its pid.
#
# The design, as ruled on the ticket:
# - Ryan's ruling in the ticket body (20 Dec 2026): C provably
#   foreign first, A prove harder (adopt stamps kind and token;
#   a dead loop's live recorded worker is asked), B refuse for a
#   live undecidable holder, the torn split (a discoverable live
#   holder refuses; torn-nobody, after a whole census discovers
#   nobody, spawns loud), crashes qualified, and the callers in
#   scope (the targets caller gated before its rewrite; a
#   watchdog refusal never written running or restart_failed).
# - Michael's ruling recorded on the ticket (2 Jan 2027,
#   comment 8297118328), REFUSE-AND-REPORT, which GOVERNS where
#   the two differ: when a start finds a live loop or supervisor
#   record in its own namespace that it cannot prove is its own,
#   it refuses loudly - naming the record it found (pid,
#   namespace, what proof failed) - and never spawns over it,
#   never silently discards it. The PID-reuse cost is accepted
#   with the ruling: a live foreign pid blocks that collector
#   until a person clears the files, and the refusal is what
#   tells them what to clear.
#
# Named reconciliation (the conflicts are pinned, not hidden):
# 1. December rule 1 (provably foreign cleans and spawns) is
#    SUPERSEDED for a live holder: the foreign-mismatch cells
#    below (L2, S3) pin REFUSAL, exactly as the January ruling
#    directs. Token mismatch with NO live holder is the dead
#    control and still starts (L9, S6).
# 2. The torn split does not conflict: torn-nobody has no live
#    holder and nothing is spawned over, so December rule 4
#    stands and L8/S5 pin spawn-loud. Torn WITH a discoverable
#    live holder refuses under both rulings (L3).
# 3. December rules 2, 5 and 6 (adopt stamps its token, crashes
#    qualified, callers judged) do not conflict with
#    refuse-and-report and are pinned where they touch the two
#    roads: L5 ([] behind a proven holder adopts and rewrites a
#    tokened record, never a raw crash), L7 (the worker ask),
#    S2 (the targets gate sits before the rewrite), W1 (the
#    watchdog writes a named blocked/unknown status, never
#    running or restart_failed over a survivor).
#
# Identity principle (479/574) governs throughout: signalling
# and adoption require proven identity - recorded pid plus
# start token plus own runtime/home scope, rechecked; title,
# pattern and descent are candidacy only; no scope, no kill;
# pid 1 and self never. No pin here asks any road to signal an
# unproven pid, and every staged holder is this file's own
# child, killed only by this file's own cleanup of pids it
# spawned and recorded itself.
#
# Named limits, never passes: this file stages the roads on
# Linux /proc only. The Windows booted-loop CommandLine proof
# and the Mac legs are staged on their own legs per the ruling;
# the Mac same-second token weakness (1-second lstart, a
# mismatch inside one second is undecidable either way) is the
# ticket's named AC6 residual, not judged here. Supervisor
# quiesce-low (December rule 6: an unknown/live retained loop
# blocks quiesce) has no callable seam outside the supervisor
# child's own loop, so it is not pinned here; it stands
# code-evident from _run_collector_supervisor_child and is
# named for the hostile read, not silently dropped.

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use JSON::XS qw(encode_json decode_json);
use POSIX qw(_exit WNOHANG);
use Test::More;
use Time::HiRes qw(sleep time);

use lib 'lib';

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;

plan skip_all =>
  'issue 733 start roads are staged on Linux /proc in this file; Windows and macOS legs are staged on their own legs per the ticket ruling - a skip is never a pass'
  if $^O ne 'linux';

# 13 loop cells + 7 supervisor cells + 1 watchdog cell = 21.
plan tests => 21;

my $scratch_home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $scratch_home;
local $ENV{DEVELOPER_DASHBOARD_CHECKERS};
local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
local $ENV{DEVELOPER_DASHBOARD_CONFIGS};

my @mine;    # pids this file spawned and recorded - the only pids it signals
END {
    for my $pid (@mine) {
        next if !$pid || $pid == $$;
        kill 'TERM', $pid if kill( 0, $pid );
    }
    my $deadline = time() + 3;
    while ( time() < $deadline ) {
        last if !grep { kill( 0, $_ ) } @mine;
        sleep 0.1;
    }
    for my $pid (@mine) {
        next if !$pid || $pid == $$;
        kill 'KILL', $pid if kill( 0, $pid );
        waitpid( $pid, WNOHANG );
    }
}

sub _alive { my ($pid) = @_; return ( $pid && kill( 0, $pid ) ) ? 1 : 0 }

sub _slurp {
    my ($file) = @_;
    open my $fh, '<', $file or return undef;
    local $/;
    my $data = <$fh>;
    close $fh;
    return $data;
}

sub _write_file {
    my ( $file, $data ) = @_;
    open my $fh, '>', $file or die "write $file: $!";
    print {$fh} $data;
    close $fh or die "close $file: $!";
    return $file;
}

sub _sleeper {
    my $pid = fork();
    die "fork: $!" if !defined $pid;
    if ( $pid == 0 ) { sleep 600; _exit(0); }
    push @mine, $pid;
    return $pid;
}

# A generation that lived and died, its start token read while it lived,
# with a jiffy gap before any later spawn so the next holder's token
# provably differs (two spawns inside one jiffy share a start tick).
sub _dead_generation {
    my ($runner) = @_;
    my $pid = _sleeper();
    my $tok = $runner->_loop_start_token($pid);
    kill 'KILL', $pid;
    waitpid( $pid, 0 );
    @mine = grep { $_ != $pid } @mine;
    sleep 0.25;
    return ( $pid, $tok );
}

sub _fixture {
    my ($name) = @_;
    my $home  = tempdir( CLEANUP => 1 );
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $store = Developer::Dashboard::Collector->new( paths => $paths );
    my $runner = Developer::Dashboard::CollectorRunner->new(
        collectors => $store,
        files      => $files,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
        paths      => $paths,
    );
    $store->write_job(
        $name,
        {   name     => $name,
            command  => q{perl -e "print 1"},
            cwd      => 'home',
            interval => 300,
        }
    );
    my $job = $store->read_job($name);
    return ( $home, $paths, $files, $store, $runner, $job );
}

sub _manager_for {
    my ( $paths, $files, $store, $runner ) = @_;
    my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "app builder must not run in issue 733 pins\n" },
        collectors  => $store,
        config      => $config,
        files       => $files,
        paths       => $paths,
        runner      => $runner,
    );
    return ( $manager, $config );
}

sub _call_captured {
    my ($code) = @_;
    my @warns;
    my $ret;
    my $err;
    {
        local $SIG{__WARN__} = sub { push @warns, "@_" };
        $ret = eval { $code->() };
        $err = $@;
    }
    $err = '' if !defined $err;
    chomp $err;
    my $loud = join( ' | ', $err, map { my $w = $_; chomp $w; $w } @warns );
    return ( $ret, $err, $loud );
}

sub _loop_files {
    my ( $paths, $name ) = @_;
    my $dir = $paths->collector_dir($name);
    make_path($dir);
    return (
        File::Spec->catfile( $paths->collectors_root, "$name.pid" ),
        File::Spec->catfile( $dir, 'loop.json' ),
        "d2 collector: $name",
    );
}

sub _sup_files {
    my ($paths) = @_;
    return (
        File::Spec->catfile( $paths->state_root, 'collector-supervisor.pid' ),
        File::Spec->catfile( $paths->state_root, 'collector-supervisor.json' ),
    );
}

# The refusal shape the ruling demands, judged the same way on both
# roads: nothing spawned, the refusal loud and naming the held pid,
# no raw crash text, both record files byte-identical, holder alive
# and untouched.
sub _judge_refusal {
    my (%a) = @_;
    my $label = $a{label};
    ok( !defined $a{ret}, "$label: start spawns nothing over the live unproven record" );
    like( $a{loud}, qr/\Q$a{holder}\E/, "$label: the refusal names the held pid $a{holder}" );
    unlike( $a{loud}, qr/Not a HASH reference/, "$label: no raw crash text in the refusal" );
    is( _slurp( $a{pidfile} ), $a{pidfile_before}, "$label: pidfile byte-identical" );
    is( _slurp( $a{statefile} ), $a{state_before}, "$label: state record byte-identical" );
    ok( _alive( $a{holder} ), "$label: the held process is left alive and untouched" );
    return;
}

# Cell cleanup: stop a loop this file's start spawned (its pid was
# recorded from the start's own return), never the staged holder.
sub _finish_loop_cell {
    my ( $runner, $name, $ret, $holder ) = @_;
    return if !defined $ret || ( defined $holder && $ret == $holder );
    push @mine, $ret;
    eval { $runner->stop_loop($name) };
    if ( _alive($ret) ) {
        kill 'TERM', $ret;
        my $deadline = time() + 2;
        while ( time() < $deadline && _alive($ret) ) { sleep 0.1 }
        kill 'KILL', $ret if _alive($ret);
    }
    @mine = grep { $_ != $ret } @mine;
    return;
}

sub _finish_sup_cell {
    my ( $manager, $ret, $holder ) = @_;
    return if !defined $ret || ( defined $holder && $ret == $holder );
    push @mine, $ret;
    eval { $manager->_stop_collector_supervisor };
    if ( _alive($ret) ) {
        kill 'TERM', $ret;
        my $deadline = time() + 2;
        while ( time() < $deadline && _alive($ret) ) { sleep 0.1 }
        kill 'KILL', $ret if _alive($ret);
    }
    @mine = grep { $_ != $ret } @mine;
    return;
}

# ---------------- THE LOOP ROAD (start_loop / adopt) ----------------

subtest 'L1 loop: live unproven record refuses' => sub {
    my $name = 'i733.l1';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my $holder = _sleeper();
    _write_file( $pidfile, "$holder\n" );
    _write_file( $statefile,
        encode_json( { name => $name, pid => $holder, process_name => $title, status => 'running' } ) );
    ok( _alive($holder), 'premise: the recorded holder is live' );
    is( $runner->_is_managed_loop( $holder, $name ), 0, 'premise: identity proof does not prove the holder managed' );
    is( $runner->_state_confirms_managed_loop( $name, $holder ), 0, 'premise: the record does not confirm the holder' );
    my $pidfile_before = _slurp($pidfile);
    my $state_before   = _slurp($statefile);
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    _judge_refusal(
        label         => 'L1',
        ret           => $ret,
        loud          => $loud,
        holder        => $holder,
        pidfile       => $pidfile,
        statefile     => $statefile,
        pidfile_before => $pidfile_before,
        state_before  => $state_before,
    );
    _finish_loop_cell( $runner, $name, $ret, $holder );
    done_testing();
};

subtest 'L2 loop: live foreign holder with an intact mismatching token refuses' => sub {
    my $name = 'i733.l2';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my ( $dead, $dtok ) = _dead_generation($runner);
    my $holder = _sleeper();
    my $htok   = $runner->_loop_start_token($holder);
    _write_file( $pidfile, "$holder\n" );
    _write_file( $statefile,
        encode_json(
            {   name         => $name,
                pid          => $holder,
                process_name => $title,
                status       => 'running',
                kind         => 'collector',
                startticks   => $dtok->{ticks},
                runtime      => $paths->state_root,
                home         => $home,
            }
        ) );
    ok( _alive($holder), 'premise: the recorded holder is live' );
    ok( $dtok->{ticks} ne $htok->{ticks}, 'premise: the record token positively mismatches the live holder (foreign generation)' );
    is( $runner->_state_confirms_managed_loop( $name, $holder ), 0, 'premise: the record does not confirm the holder' );
    is( $runner->_is_managed_loop( $holder, $name ), 0, 'premise: identity proof does not prove the holder managed' );
    my $pidfile_before = _slurp($pidfile);
    my $state_before   = _slurp($statefile);
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    _judge_refusal(
        label         => 'L2 (January ruling: a live foreign pid refuses; December clean-and-spawn is superseded)',
        ret           => $ret,
        loud          => $loud,
        holder        => $holder,
        pidfile       => $pidfile,
        statefile     => $statefile,
        pidfile_before => $pidfile_before,
        state_before  => $state_before,
    );
    _finish_loop_cell( $runner, $name, $ret, $holder );
    done_testing();
};

subtest 'L3 loop: torn state naming a live pid refuses' => sub {
    my $name = 'i733.l3';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my $holder = _sleeper();
    _write_file( $pidfile, "$holder\n" );
    _write_file( $statefile, '{"name": torn' );
    ok( _alive($holder), 'premise: the pidfile holder is live' );
    my $state_err = do { my $s = eval { $runner->loop_state($name) }; $@ };
    ok( $state_err, 'premise: the state record is torn (its read dies)' );
    my $pidfile_before = _slurp($pidfile);
    my $state_before   = _slurp($statefile);
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    _judge_refusal(
        label         => 'L3',
        ret           => $ret,
        loud          => $loud,
        holder        => $holder,
        pidfile       => $pidfile,
        statefile     => $statefile,
        pidfile_before => $pidfile_before,
        state_before  => $state_before,
    );
    _finish_loop_cell( $runner, $name, $ret, $holder );
    done_testing();
};

subtest 'L4 loop: [] state naming a live pid gives a qualified refusal, never a raw crash' => sub {
    my $name = 'i733.l4';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my $holder = _sleeper();
    _write_file( $pidfile, "$holder\n" );
    _write_file( $statefile, '[]' );
    ok( _alive($holder), 'premise: the recorded holder is live' );
    is( $runner->_is_managed_loop( $holder, $name ), 0, 'premise: identity proof does not prove the holder managed' );
    is( $runner->_state_confirms_managed_loop( $name, $holder ), 0, 'premise: the [] record confirms nobody' );
    my $pidfile_before = _slurp($pidfile);
    my $state_before   = _slurp($statefile);
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    _judge_refusal(
        label         => 'L4',
        ret           => $ret,
        loud          => $loud,
        holder        => $holder,
        pidfile       => $pidfile,
        statefile     => $statefile,
        pidfile_before => $pidfile_before,
        state_before  => $state_before,
    );
    _finish_loop_cell( $runner, $name, $ret, $holder );
    done_testing();
};

subtest 'L5 loop: [] state behind a proven holder adopts and rewrites a tokened record' => sub {
    my $name = 'i733.l5';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my $holder = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'sleep 600' ],
        {   env => {
                DEVELOPER_DASHBOARD_LOOP_NAME    => $name,
                DEVELOPER_DASHBOARD_LOOP_RUNTIME => $paths->state_root_key,
            }
        }
    );
    push @mine, $holder;
    sleep 0.3;
    _write_file( $pidfile, "$holder\n" );
    _write_file( $statefile, '[]' );
    is( $runner->_is_managed_loop( $holder, $name ), 1, 'premise: the holder is proven own by its initial-environ marker in this runtime scope' );
    ok( _alive($holder), 'premise: the proven holder is live' );
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    is( $err, '', 'no raw crash: start does not die on the [] record' );
    is( $ret, $holder, 'the proven holder is adopted, not refused and not duplicated' );
    my $after = eval { decode_json( _slurp($statefile) // '' ) };
    is( ref $after, 'HASH', 'the rewritten record is a hash, not the [] it replaces' );
    is( ref $after eq 'HASH' ? $after->{pid} : undef,
        $holder, 'the rewritten record names the adopted holder' );
    ok( ref $after eq 'HASH' && ( $after->{startticks} || $after->{starttime} ),
        'adopt stamps the record with the holder start token (December rule 2)' );
    ok( _alive($holder), 'the proven holder is left alive' );
    done_testing();
};

subtest 'L6 loop: a real loop whose record is lost at steady state is never duplicated' => sub {
    my $name = 'i733.l6';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my $p1 = $runner->start_loop($job);
    push @mine, $p1;
    ok( $p1, 'premise: a real loop boots in the fixture home' );
    unlink $pidfile, $statefile;
    my $unproven = 0;
    my $deadline = time() + 15;
    while ( time() < $deadline ) {
        my $found = $runner->_find_running_loop($name);
        if (   !$runner->_is_managed_loop( $p1, $name )
            && !$runner->_state_confirms_managed_loop( $name, $p1 )
            && !defined $found )
        {
            $unproven = 1;
            last;
        }
        sleep 0.2;
    }
    ok( $unproven, 'premise: at steady state every proof road reads false for the record-lost loop' );
    ok( _alive($p1), 'premise: the record-lost loop is still live and collecting' );
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    ok( ( !defined $ret && $loud =~ /\Q$p1\E/ ) || ( defined $ret && $ret == $p1 ),
        'the second start spawns no duplicate: it refuses naming the found pid, or adopts the loop back' );
    ok( _alive($p1), 'the record-lost loop is left alive' );
    my $recorded = _slurp($pidfile);
    ok( !defined $recorded || $recorded =~ /^\Q$p1\E\r?\n?$/,
        'no second generation is recorded over the lost record' );
    if ( defined $ret && $ret != $p1 ) {
        _finish_loop_cell( $runner, $name, $ret, $p1 );
        kill 'TERM', $p1 if _alive($p1);
    }
    else {
        eval { $runner->stop_loop($name) };
        kill 'TERM', $p1 if _alive($p1);
    }
    @mine = grep { $_ != $p1 } @mine;
    done_testing();
};

subtest 'L7 loop: dead loop with a live recorded worker refuses and retains the record' => sub {
    my $name = 'i733.l7';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my ( $dead, $dtok ) = _dead_generation($runner);
    my $worker = _sleeper();
    _write_file( $pidfile, "$dead\n" );
    _write_file( $statefile,
        encode_json(
            {   name               => $name,
                pid                => $dead,
                process_name       => $title,
                status             => 'running',
                kind               => 'collector',
                active_worker_pids => [$worker],
            }
        ) );
    ok( !_alive($dead), 'premise: the recorded loop pid is dead' );
    ok( _alive($worker), 'premise: the recorded worker is live' );
    is( $runner->_is_managed_loop( $worker, $name ), 0, 'premise: the live worker is unproven' );
    my $state_before = _slurp($statefile);
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    ok( !defined $ret, 'start spawns nothing while a live unproven worker stands in the record' );
    like( $loud, qr/\Q$worker\E/, 'the refusal names the live worker pid' );
    unlike( $loud, qr/Not a HASH reference/, 'no raw crash text in the refusal' );
    is( _slurp($statefile), $state_before, 'the record naming the worker is retained byte-identical' );
    ok( _alive($worker), 'the live worker is left alive and untouched' );
    _finish_loop_cell( $runner, $name, $ret, $worker );
    done_testing();
};

subtest 'L8 loop: torn state with nobody discoverable spawns loud' => sub {
    my $name = 'i733.l8';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    _write_file( $statefile, '{"name": torn' );
    ok( !-f $pidfile, 'premise: no pidfile stands' );
    is( $runner->_find_running_loop($name), undef, 'premise: the whole census discovers nobody for this collector' );
    my $state_err = do { my $s = eval { $runner->loop_state($name) }; $@ };
    ok( $state_err, 'premise: the state record is torn (its read dies)' );
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    ok( $ret, 'torn-nobody does not brick start: a fresh loop spawns' );
    is( $err, '', 'the spawn-loud road does not die' );
    like( $loud, qr/torn|unreadable|cannot read|corrupt|invalid/i,
        'the warning names the record as torn or unreadable' );
    like( $loud, qr/\Q$name\E/, 'the warning names the collector whose record is torn' );
    my $after = $runner->loop_state($name);
    is( $after && $after->{pid}, $ret, 'the fresh loop is the recorded generation' );
    _finish_loop_cell( $runner, $name, $ret, undef );
    done_testing();
};

subtest 'L9 loop control: dead record starts cleanly' => sub {
    my $name = 'i733.l9';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my ( $dead, $dtok ) = _dead_generation($runner);
    _write_file( $pidfile, "$dead\n" );
    _write_file( $statefile,
        encode_json( { name => $name, pid => $dead, process_name => $title, status => 'running' } ) );
    ok( !_alive($dead), 'premise: the recorded pid is dead' );
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    ok( $ret && $ret != $dead, 'a fresh loop starts over a dead record' );
    is( $err, '', 'no refusal on the dead road' );
    my $after = $runner->loop_state($name);
    is( $after && $after->{pid}, $ret, 'the fresh loop is the recorded generation' );
    _finish_loop_cell( $runner, $name, $ret, undef );
    done_testing();
};

subtest 'L10 loop control: absent record starts cleanly' => sub {
    my $name = 'i733.l10';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    ok( !-f $pidfile,   'premise: no pidfile stands' );
    ok( !-f $statefile, 'premise: no state record stands' );
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    ok( $ret, 'a fresh loop starts with no record at all' );
    is( $err, '', 'no refusal on the absent road' );
    _finish_loop_cell( $runner, $name, $ret, undef );
    done_testing();
};

subtest 'L11 loop control: zero pidfile starts cleanly' => sub {
    my $name = 'i733.l11';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    _write_file( $pidfile, "0\n" );
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    ok( $ret, 'a fresh loop starts over a zero pidfile' );
    is( $err, '', 'no refusal on the zero road' );
    _finish_loop_cell( $runner, $name, $ret, undef );
    done_testing();
};

subtest 'L12 loop control: stopped record naming a dead pid starts cleanly' => sub {
    my $name = 'i733.l12';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my ( $dead, $dtok ) = _dead_generation($runner);
    _write_file( $pidfile, "$dead\n" );
    _write_file( $statefile,
        encode_json( { name => $name, pid => $dead, process_name => $title, status => 'stopped' } ) );
    ok( !_alive($dead), 'premise: the stopped record pid is dead' );
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    ok( $ret && $ret != $dead, 'a fresh loop starts over a stopped record' );
    is( $err, '', 'no refusal on the stopped road' );
    _finish_loop_cell( $runner, $name, $ret, undef );
    done_testing();
};

subtest 'L13 loop control: proven own loop adopts with no duplicate' => sub {
    my $name = 'i733.l13';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my $p1 = $runner->start_loop($job);
    push @mine, $p1;
    ok( $p1, 'premise: a real loop boots in the fixture home' );
    is( $runner->_state_confirms_managed_loop( $name, $p1 ), 1, 'premise: the booted loop is proven by its stamped record' );
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    is( $ret, $p1, 'the second start returns the proven loop, no duplicate' );
    is( $err, '', 'no refusal on the proven road' );
    is( _slurp($pidfile), "$p1", 'the pidfile still names the proven loop, byte-exact in the bare-pid shape the writer stamps' );
    eval { $runner->stop_loop($name) };
    @mine = grep { $_ != $p1 } @mine;
    done_testing();
};

# ---------------- THE SUPERVISOR ROAD ----------------

subtest 'S1 supervisor: direct start over a live unproven record refuses' => sub {
    my $name = 'i733.s1';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    my ( $suppidfile, $supstate ) = _sup_files($paths);
    my $holder = _sleeper();
    _write_file( $suppidfile, "$holder\n" );
    _write_file( $supstate,
        encode_json(
            {   pid           => $holder,
                process_name  => 'd2 collector supervisor',
                status        => 'running',
                watched_names => [$name],
            }
        ) );
    ok( _alive($holder), 'premise: the recorded supervisor holder is live' );
    is( $manager->_is_collector_supervisor($holder), 0, 'premise: the holder is not proven a supervisor of this runtime' );
    my $pidfile_before = _slurp($suppidfile);
    my $state_before   = _slurp($supstate);
    my ( $ret, $err, $loud ) = _call_captured( sub { $manager->_start_collector_supervisor } );
    _judge_refusal(
        label         => 'S1',
        ret           => $ret,
        loud          => $loud,
        holder        => $holder,
        pidfile       => $suppidfile,
        statefile     => $supstate,
        pidfile_before => $pidfile_before,
        state_before  => $state_before,
    );
    _finish_sup_cell( $manager, $ret, $holder );
    done_testing();
};

subtest 'S2 supervisor: the targets caller is gated before it rewrites state' => sub {
    my $name = 'i733.s2';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    my ( $suppidfile, $supstate ) = _sup_files($paths);
    my $holder = _sleeper();
    _write_file( $suppidfile, "$holder\n" );
    _write_file( $supstate,
        encode_json(
            {   pid           => $holder,
                process_name  => 'd2 collector supervisor',
                status        => 'running',
                watched_names => [$name],
            }
        ) );
    ok( _alive($holder), 'premise: the recorded supervisor holder is live' );
    is( $manager->_is_collector_supervisor($holder), 0, 'premise: the holder is not proven a supervisor of this runtime' );
    my $pidfile_before = _slurp($suppidfile);
    my $state_before   = _slurp($supstate);
    my ( $ret, $err, $loud ) =
      _call_captured( sub { $manager->_set_collector_supervisor_targets( [$name] ) } );
    _judge_refusal(
        label         => 'S2 (state byte-identical proves the gate sits before the rewrite)',
        ret           => $ret,
        loud          => $loud,
        holder        => $holder,
        pidfile       => $suppidfile,
        statefile     => $supstate,
        pidfile_before => $pidfile_before,
        state_before  => $state_before,
    );
    _finish_sup_cell( $manager, $ret, $holder );
    done_testing();
};

subtest 'S3 supervisor: live foreign holder with an intact mismatching token refuses' => sub {
    my $name = 'i733.s3';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    my ( $suppidfile, $supstate ) = _sup_files($paths);
    my ( $dead, $dtok ) = _dead_generation($runner);
    my $holder = _sleeper();
    my $htok   = $runner->_loop_start_token($holder);
    _write_file( $suppidfile, "$holder\n" );
    _write_file( $supstate,
        encode_json(
            {   pid           => $holder,
                process_name  => 'd2 collector supervisor',
                status        => 'running',
                watched_names => [$name],
                kind          => 'collector-supervisor',
                startticks    => $dtok->{ticks},
                runtime       => $paths->state_root,
                home          => $home,
            }
        ) );
    ok( _alive($holder), 'premise: the recorded supervisor holder is live' );
    ok( $dtok->{ticks} ne $htok->{ticks}, 'premise: the record token positively mismatches the live holder (foreign generation)' );
    is( $manager->_is_collector_supervisor($holder), 0, 'premise: the holder is not proven a supervisor of this runtime' );
    my $pidfile_before = _slurp($suppidfile);
    my $state_before   = _slurp($supstate);
    my ( $ret, $err, $loud ) =
      _call_captured( sub { $manager->_set_collector_supervisor_targets( [$name] ) } );
    _judge_refusal(
        label         => 'S3 (January ruling: a live foreign pid refuses; December clean-and-spawn is superseded)',
        ret           => $ret,
        loud          => $loud,
        holder        => $holder,
        pidfile       => $suppidfile,
        statefile     => $supstate,
        pidfile_before => $pidfile_before,
        state_before  => $state_before,
    );
    _finish_sup_cell( $manager, $ret, $holder );
    done_testing();
};

subtest 'S4 supervisor: [] state naming a live pid gives a qualified refusal, never a raw crash' => sub {
    my $name = 'i733.s4';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    my ( $suppidfile, $supstate ) = _sup_files($paths);
    my $holder = _sleeper();
    _write_file( $suppidfile, "$holder\n" );
    _write_file( $supstate, '[]' );
    ok( _alive($holder), 'premise: the pidfile holder is live' );
    is( $manager->_is_collector_supervisor($holder), 0, 'premise: the holder is not proven a supervisor of this runtime' );
    my $pidfile_before = _slurp($suppidfile);
    my $state_before   = _slurp($supstate);
    my ( $ret, $err, $loud ) = _call_captured( sub { $manager->_start_collector_supervisor } );
    _judge_refusal(
        label         => 'S4',
        ret           => $ret,
        loud          => $loud,
        holder        => $holder,
        pidfile       => $suppidfile,
        statefile     => $supstate,
        pidfile_before => $pidfile_before,
        state_before  => $state_before,
    );
    _finish_sup_cell( $manager, $ret, $holder );
    done_testing();
};

subtest 'S5 supervisor: torn state with nobody discoverable spawns loud' => sub {
    my $name = 'i733.s5';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    my ( $suppidfile, $supstate ) = _sup_files($paths);
    _write_file( $supstate, '{"pid": torn' );
    ok( !-f $suppidfile, 'premise: no supervisor pidfile stands' );
    ok( -f $supstate,    'premise: the torn supervisor state stands' );
    my ( $ret, $err, $loud ) =
      _call_captured( sub { $manager->_set_collector_supervisor_targets( [$name] ) } );
    ok( $ret, 'torn-nobody does not brick start: a fresh supervisor spawns' );
    is( $err, '', 'the spawn-loud road does not die' );
    like( $loud, qr/torn|unreadable|cannot read|corrupt|invalid/i,
        'the warning names the record as torn or unreadable' );
    like( $loud, qr/supervisor/i, 'the warning names the supervisor record' );
    my $after = eval { decode_json( _slurp($supstate) // '{}' ) } || {};
    is( $after->{pid}, $ret, 'the fresh supervisor is the recorded generation' );
    _finish_sup_cell( $manager, $ret, undef );
    done_testing();
};

subtest 'S6 supervisor control: dead record starts cleanly through the targets caller' => sub {
    my $name = 'i733.s6';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    my ( $suppidfile, $supstate ) = _sup_files($paths);
    my ( $dead, $dtok ) = _dead_generation($runner);
    _write_file( $suppidfile, "$dead\n" );
    _write_file( $supstate,
        encode_json(
            {   pid           => $dead,
                process_name  => 'd2 collector supervisor',
                status        => 'running',
                watched_names => [$name],
            }
        ) );
    ok( !_alive($dead), 'premise: the recorded supervisor pid is dead' );
    my ( $ret, $err, $loud ) =
      _call_captured( sub { $manager->_set_collector_supervisor_targets( [$name] ) } );
    ok( $ret && $ret != $dead, 'a fresh supervisor starts over a dead record' );
    is( $err, '', 'no refusal on the dead road' );
    _finish_sup_cell( $manager, $ret, undef );
    done_testing();
};

subtest 'S7 supervisor control: proven own supervisor returns its pid, no duplicate' => sub {
    my $name = 'i733.s7';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    my ( $suppidfile, $supstate ) = _sup_files($paths);
    my $p1 = $manager->_set_collector_supervisor_targets( [$name] );
    push @mine, $p1 if $p1;
    ok( $p1, 'premise: a real supervisor boots in the fixture home' );
    sleep 0.5;
    my ( $ret, $err, $loud ) =
      _call_captured( sub { $manager->_set_collector_supervisor_targets( [$name] ) } );
    is( $ret, $p1, 'the second targets call returns the proven supervisor, no duplicate' );
    is( $err, '', 'no refusal on the proven road' );
    my $after = eval { decode_json( _slurp($supstate) // '{}' ) } || {};
    is( $after->{pid}, $p1, 'the supervisor record still names the proven generation' );
    eval { $manager->_stop_collector_supervisor };
    @mine = grep { $_ != $p1 } @mine;
    done_testing();
};

# ---------------- THE WATCHDOG CALLER ----------------

subtest 'W1 watchdog: a refused start is written blocked or unknown, never running or restart_failed' => sub {
    my $name = 'i733.w1';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    $config->save_global( { collectors => [$job] } );
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my $holder = _sleeper();
    _write_file( $pidfile, "$holder\n" );
    _write_file( $statefile,
        encode_json( { name => $name, pid => $holder, process_name => $title, status => 'running' } ) );
    my $in_config = grep { ref($_) eq 'HASH' && ( $_->{name} || '' ) eq $name }
      @{ $config->collectors || [] };
    is( $in_config, 1, 'premise: the watched job stands in the manager config' );
    ok( _alive($holder), 'premise: the recorded holder is live' );
    is( $runner->_is_managed_loop( $holder, $name ), 0, 'premise: identity proof does not prove the holder managed' );
    is( $runner->_state_confirms_managed_loop( $name, $holder ), 0, 'premise: the record does not confirm the holder' );
    my ( $ret, $err, $loud ) =
      _call_captured( sub { $manager->_supervise_collectors_once( names => [$name] ) } );
    is( _slurp($pidfile), "$holder\n", 'the watchdog spawns no duplicate: the pidfile still names the held pid' );
    my $restarted_named = grep { ( $_->{name} || '' ) eq $name } @{ $ret->{restarted} || [] };
    is( $restarted_named, 0, 'the outcome is not reported as a restart' );
    my $status = $store->read_status($name) || {};
    like( $status->{watchdog_status} || '', qr/blocked|unknown/,
        'the collector status names a blocked or unknown watchdog state' );
    ok( $status->{watchdog_attention_required}, 'attention is raised for the blocked collector' );
    ok( _alive($holder), 'the held process is left alive and untouched' );
    my $recorded = _slurp($pidfile);
    if ( defined $recorded && $recorded =~ /^(\d+)/ && $1 != $holder ) {
        my $spawned = $1 + 0;
        push @mine, $spawned;
        eval { $runner->stop_loop($name) };
        kill 'TERM', $spawned if _alive($spawned);
        @mine = grep { $_ != $spawned } @mine;
    }
    done_testing();
};
