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
#
# Correction round (2 Jan 2027, after Iris's cross-pair pin
# attack, FAULTS 8, all tests-only): F1 the refusal naming is
# judged on all three ruled elements (namespace, failed proof,
# remedy) in _judge_naming, used by every refusal cell and by
# L7; F2 a pidfile-only record is staged on both roads (L14,
# S8); F3 a state-only record naming a live unproven pid is
# staged on both roads (L15, S9); F4 the supervisor mirror of
# L3 is staged (S10); F5 a proven holder that is dead but
# unreaped is never adopted (L16); F6 W1 judges the status
# running verdict itself; F7 W2 judges that other collectors
# continue in the same supervise round; F8 the seven-section
# POD stands after __END__ below.
#
# Round two (2 Jan 2027, after Iris's delta re-attack, FAULTS 3,
# all bounded residuals of the corrected families): D1 the
# remedy verb alternative in _remedy_re no longer takes the bare
# path-component nouns (loop, state, supervisor) - a verb must
# govern record, pidfile, state file, or this record's own
# pidfile name, so an instruction naming a different record no
# longer greens the remedy element; D2 the state-only supervisor
# shape is staged through the direct start as its own road
# (S11); D3 the supervisor mirror of L16 (S12): a proven
# supervisor holder dead but unreaped is not adopted on the
# direct-start road.
#
# Round three (2 Jan 2027, after Iris's round-two delta
# re-attack, FAULTS 1): D4 the zombie family on the supervise
# entry - W3 stages a proven loop holder dead but unreaped
# through _supervise_collectors_once, the holder forked through
# an intermediate parent so the census cannot reap it (the
# staging is load-bearing and is named in the cell: a direct
# child is reaped by running_loops before judging, and the
# cell would green on master for the reap, not for any proof).
# The same round re-trues the naming comment above
# _judge_naming: the proof-failure element judges the proof
# naming in the product's prove-centred vocabulary, per Ryan's
# ruling on Iris's observation - the tolerance stands and no
# cell changes for it, and the header now says so, so the
# staging is not overstated.
#
# Delta hostile round (2 Jan 2027, after the original tester's
# hostile read of the implementation - NOT PASS on two cells,
# both in this file's own staging): L6's premise is corrected
# and its staging made live. The booted loop's child resolves
# its home from the environment it inherits, so the cell
# localises HOME to the fixture home, waits for the loop's own
# title (set only after its publication was confirmed) before
# deleting the record, and asserts the holder's proc state is
# not Z - the discipline L16 and W3 already carry - so the cell
# judges the census road on a genuinely live record-lost loop,
# not on a corpse that kill(0) alone reads as live (fault F-A).
# W1 gains the prior-status combination beside its
# no-prior-status fixture: a standing running=1 from an earlier
# round, over the same undecidable record, must not survive the
# refused pass - no running key stands afterwards, and a
# sibling status key the refusal branch does not write
# (last_success_at) survives untouched (fault F-B).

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

# 16 loop cells + 12 supervisor cells + 3 watchdog cells = 31.
plan tests => 31;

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

# The remedy element of a ruled refusal: the record file paths
# themselves, or a clear/remove instruction naming THIS record.
# The verb alternative's object is tied to the found record
# (delta fault D1): record, pidfile, state file, or this record's
# own pidfile name. The bare path-component nouns (loop, state,
# supervisor) are not objects - they appear inside any record's
# own paths, so "remove <another record's loop.json>" greened
# the remedy element for the wrong record.
sub _remedy_re {
    my ( $pidfile, $statefile ) = @_;
    my $pidbase = ( File::Spec->splitpath($pidfile) )[2];
    return qr/\Q$pidfile\E|\Q$statefile\E|(?:remove|delete|clear)\b.{0,120}?(?:record|pidfile|state\s+file|\Q$pidbase\E)/is;
}

# The ruled naming (attack fault F1): a refusal names the record
# it found - pid, namespace, what proof failed - and the remedy,
# what to clear. Judged wording-tolerantly on the three ruled
# elements: the namespace or seat, a proof-failure element, and
# a remedy element. Used by _judge_refusal and by L7.
#
# The proof-failure element judges the proof naming in the
# product's prove-centred vocabulary (Ryan's ruling on Iris's
# round-two observation): the ruling's own words and the
# product's readers are prove-words - a record "it cannot prove
# is its own"; _record_proves_pid, _state_confirms_managed_loop -
# so a refusal naming the failed proof in that voice passes the
# element. Verify-family synonyms are outside the judged centre
# and the pins do not owe them; the tolerance is prove-centred
# by ruling, not a claim that any faithful wording greens.
sub _judge_naming {
    my (%a) = @_;
    my $label = $a{label};
    like( $a{loud}, $a{seat_re}, "$label: the refusal names the namespace or seat it guards" );
    like( $a{loud}, qr/unproven|unproved|cannot prove|proof (?:failed|failure)|not proven|unconfirmed|no proof/i,
        "$label: the refusal names what proof failed" );
    like( $a{loud}, $a{remedy_re}, "$label: the refusal names the remedy (what to clear)" );
    return;
}

# The refusal shape the ruling demands, judged the same way on both
# roads: nothing spawned, the refusal loud and naming the held pid,
# the namespace, the failed proof and the remedy, no raw crash
# text, both record files byte-identical, holder alive and
# untouched.
sub _judge_refusal {
    my (%a) = @_;
    my $label = $a{label};
    ok( !defined $a{ret}, "$label: start spawns nothing over the live unproven record" );
    like( $a{loud}, qr/\Q$a{holder}\E/, "$label: the refusal names the held pid $a{holder}" );
    _judge_naming(
        label     => $label,
        loud      => $a{loud},
        seat_re   => $a{seat_re},
        remedy_re => $a{remedy_re} || _remedy_re( $a{pidfile}, $a{statefile} ),
    );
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

# A holder forked through an intermediate parent: the parent forks
# the holder and sleeps without reaping it, so the holder is NOT
# this file's child. The staging is load-bearing (delta fault D4):
# a direct child of the judging process is reaped by running_loops'
# census before it can be judged, and a cell staging a direct
# child would green on master for the reap, not for any proof.
# Returns (parent, holder). The parent is this file's own child
# and is pushed to @mine; the holder is this file's own fixture
# process one generation down, killed only as the staged corpse
# step below and reaped by init once the parent is cleaned up.
sub _detached_holder {
    my $rd;
    pipe( $rd, my $wr ) or die "pipe: $!";
    my $parent = fork();
    die "fork: $!" if !defined $parent;
    if ( $parent == 0 ) {
        close $rd;
        my $holder = fork();
        die "fork: $!" if !defined $holder;
        if ( $holder == 0 ) { sleep 600; _exit(0); }
        print {$wr} "$holder\n";
        close $wr;
        sleep 600;
        _exit(0);
    }
    close $wr;
    push @mine, $parent;
    my $holder = <$rd>;
    close $rd;
    chomp $holder if defined $holder;
    return ( $parent, $holder + 0 );
}

sub _proc_state_ppid {
    my ($pid) = @_;
    my $stat = _slurp("/proc/$pid/stat");
    return ( undef, undef ) if !defined $stat;
    return ( $1, $2 + 0 ) if $stat =~ /\) ([A-Za-z]) (\d+) /;
    return ( undef, undef );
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
        seat_re       => qr/\Q$name\E/,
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
        seat_re       => qr/\Q$name\E/,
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
        seat_re       => qr/\Q$name\E/,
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
        seat_re       => qr/\Q$name\E/,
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
    # The booted loop is a separate process that resolves its
    # own home from the environment it inherits: under the
    # suite's scratch HOME it cannot read this fixture's job,
    # dies at once ('Unknown collector') and stands as a corpse
    # the census cannot see - the shape the hostile read faulted
    # (F-A). Localising HOME to the fixture home for this cell
    # lets the spawned loop find its job, confirm the
    # publication its starter wrote and reach steady state
    # alive.
    local $ENV{HOME} = $home;
    my $p1 = $runner->start_loop($job);
    push @mine, $p1;
    ok( $p1, 'premise: a real loop boots in the fixture home' );
    # Steady state is the loop's own title standing on its
    # cmdline: the loop sets it only after its publication was
    # confirmed and it has daemonized, so a loop still starting
    # - or one that died unconfirmed - never shows it. The
    # record is deleted only once the loop is past that gate;
    # deleting it earlier kills the loop at its publication
    # await and the cell stages a corpse again.
    my $steady          = 0;
    my $steady_deadline = time() + 30;
    while ( time() < $steady_deadline ) {
        my $seen = $runner->_read_process_title($p1);
        if ( defined $seen && $seen eq $title ) { $steady = 1; last; }
        sleep 0.2;
    }
    ok( $steady, 'premise: the booted loop reached steady state alive (its title stands on its cmdline, set only after its publication was confirmed)' );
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
    my ( $pstate, undef ) = _proc_state_ppid($p1);
    ok( defined $pstate && $pstate ne 'Z',
        'premise: the record-lost loop is not a dead-but-unreaped corpse (its proc state is not Z, the discipline L16 and W3 carry) - the start below is judged on a live holder, not on kill(0) succeeding over a corpse' );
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
    _judge_naming(
        label     => 'L7',
        loud      => $loud,
        seat_re   => qr/\Q$name\E/,
        remedy_re => _remedy_re( $pidfile, $statefile ),
    );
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

subtest 'L14 loop: pidfile-only record naming a live unproven pid refuses' => sub {
    my $name = 'i733.l14';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my $holder = _sleeper();
    _write_file( $pidfile, "$holder\n" );
    ok( _alive($holder), 'premise: the pidfile holder is live' );
    ok( !-f $statefile, 'premise: no state record stands (pidfile-only record, named a refusing shape by December rule 3)' );
    is( $runner->_is_managed_loop( $holder, $name ), 0, 'premise: identity proof does not prove the holder managed' );
    is( $runner->_state_confirms_managed_loop( $name, $holder ), 0, 'premise: no record confirms the holder' );
    my $pidfile_before = _slurp($pidfile);
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    _judge_refusal(
        label         => 'L14',
        ret           => $ret,
        loud          => $loud,
        seat_re       => qr/\Q$name\E/,
        holder        => $holder,
        pidfile       => $pidfile,
        statefile     => $statefile,
        pidfile_before => $pidfile_before,
        state_before  => undef,
    );
    ok( !-f $statefile, 'L14: the refusal publishes no state record over the pidfile-only record' );
    _finish_loop_cell( $runner, $name, $ret, $holder );
    done_testing();
};

subtest 'L15 loop: state-only record naming a live unproven pid refuses' => sub {
    my $name = 'i733.l15';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my $holder = _sleeper();
    _write_file( $statefile,
        encode_json( { name => $name, pid => $holder, process_name => $title, status => 'running' } ) );
    ok( _alive($holder), 'premise: the state-named holder is live' );
    ok( !-f $pidfile, 'premise: no pidfile stands (state-only record; the December rule 4 census includes the state record)' );
    is( $runner->_is_managed_loop( $holder, $name ), 0, 'premise: identity proof does not prove the holder managed' );
    is( $runner->_state_confirms_managed_loop( $name, $holder ), 0, 'premise: the record does not confirm the holder' );
    my $state_before = _slurp($statefile);
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    _judge_refusal(
        label         => 'L15',
        ret           => $ret,
        loud          => $loud,
        seat_re       => qr/\Q$name\E/,
        holder        => $holder,
        pidfile       => $pidfile,
        statefile     => $statefile,
        pidfile_before => undef,
        state_before  => $state_before,
    );
    my $after_pid = _slurp($pidfile);
    ok( !defined $after_pid || $after_pid =~ /^\Q$holder\E\r?\n?$/,
        'L15: no pidfile is created naming another pid' );
    _finish_loop_cell( $runner, $name, $ret, $holder );
    done_testing();
};

subtest 'L16 loop control: a proven holder that is dead but unreaped (zombie) is not adopted; the dead record starts a fresh generation' => sub {
    my $name = 'i733.l16';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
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
                startticks   => $htok->{ticks},
                runtime      => $paths->state_root,
                home         => $home,
            }
        ) );
    is( $runner->_state_confirms_managed_loop( $name, $holder ), 1, 'premise: while it lives, the record proves the holder' );
    is( $runner->_is_managed_loop( $holder, $name ), 1, 'premise: while it lives, identity proof proves the holder' );
    kill 'KILL', $holder;
    my $zstate   = '?';
    my $deadline = time() + 10;
    while ( time() < $deadline ) {
        my $stat = _slurp("/proc/$holder/stat");
        $zstate = ( defined $stat && $stat =~ /\) ([A-Za-z]) / ) ? $1 : '?';
        last if $zstate eq 'Z';
        sleep 0.05;
    }
    is( $zstate, 'Z', 'premise: the holder is dead but unreaped (proc state Z); this file has not reaped its own child' );
    ok( kill( 0, $holder ), 'premise: kill(0) still succeeds on the corpse, so signal-liveness alone would adopt it' );
    is( $runner->_state_confirms_managed_loop( $name, $holder ), 1, 'premise: the record proof still reads proven on the corpse (the trap this cell pins)' );
    is( $runner->_is_managed_loop( $holder, $name ), 1, 'premise: identity proof still reads proven on the corpse' );
    my ( $ret, $err, $loud ) = _call_captured( sub { $runner->start_loop($job) } );
    ok( defined $ret && $ret != $holder, 'the zombie is not adopted as the running loop: a fresh generation starts over the dead record (December rule 4)' );
    is( $err, '', 'the dead-record road does not die' );
    my $after = $runner->loop_state($name);
    is( $after && $after->{pid}, $ret, 'the fresh generation is the recorded one' );
    _finish_loop_cell( $runner, $name, $ret, $holder );
    waitpid( $holder, 0 );
    @mine = grep { $_ != $holder } @mine;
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
        seat_re       => qr/supervisor/i,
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
        seat_re       => qr/supervisor/i,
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
        seat_re       => qr/supervisor/i,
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
        seat_re       => qr/supervisor/i,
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

subtest 'S8 supervisor: pidfile-only record naming a live unproven pid refuses' => sub {
    my $name = 'i733.s8';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    my ( $suppidfile, $supstate ) = _sup_files($paths);
    my $holder = _sleeper();
    _write_file( $suppidfile, "$holder\n" );
    ok( _alive($holder), 'premise: the pidfile holder is live' );
    ok( !-f $supstate, 'premise: no supervisor state record stands (pidfile-only record, named a refusing shape by December rule 3)' );
    is( $manager->_is_collector_supervisor($holder), 0, 'premise: the holder is not proven a supervisor of this runtime' );
    my $pidfile_before = _slurp($suppidfile);
    my ( $ret, $err, $loud ) =
      _call_captured( sub { $manager->_set_collector_supervisor_targets( [$name] ) } );
    _judge_refusal(
        label         => 'S8',
        ret           => $ret,
        loud          => $loud,
        seat_re       => qr/supervisor/i,
        holder        => $holder,
        pidfile       => $suppidfile,
        statefile     => $supstate,
        pidfile_before => $pidfile_before,
        state_before  => undef,
    );
    ok( !-f $supstate, 'S8: the refusal publishes no supervisor state over the pidfile-only record' );
    _finish_sup_cell( $manager, $ret, $holder );
    done_testing();
};

subtest 'S9 supervisor: state-only record naming a live unproven pid refuses' => sub {
    my $name = 'i733.s9';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    my ( $suppidfile, $supstate ) = _sup_files($paths);
    my $holder = _sleeper();
    _write_file( $supstate,
        encode_json(
            {   pid           => $holder,
                process_name  => 'd2 collector supervisor',
                status        => 'running',
                watched_names => [$name],
            }
        ) );
    ok( _alive($holder), 'premise: the state-named holder is live' );
    ok( !-f $suppidfile, 'premise: no supervisor pidfile stands (state-only record)' );
    is( $manager->_is_collector_supervisor($holder), 0, 'premise: the holder is not proven a supervisor of this runtime' );
    my $state_before = _slurp($supstate);
    my ( $ret, $err, $loud ) =
      _call_captured( sub { $manager->_set_collector_supervisor_targets( [$name] ) } );
    _judge_refusal(
        label         => 'S9',
        ret           => $ret,
        loud          => $loud,
        seat_re       => qr/supervisor/i,
        holder        => $holder,
        pidfile       => $suppidfile,
        statefile     => $supstate,
        pidfile_before => undef,
        state_before  => $state_before,
    );
    my $after_pid = _slurp($suppidfile);
    ok( !defined $after_pid || $after_pid =~ /^\Q$holder\E\r?\n?$/,
        'S9: no supervisor pidfile is created naming another pid' );
    _finish_sup_cell( $manager, $ret, $holder );
    done_testing();
};

subtest 'S10 supervisor: torn state with a live pidfile holder refuses' => sub {
    my $name = 'i733.s10';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    my ( $suppidfile, $supstate ) = _sup_files($paths);
    my $holder = _sleeper();
    _write_file( $suppidfile, "$holder\n" );
    _write_file( $supstate, '{"pid": torn' );
    ok( _alive($holder), 'premise: the pidfile holder is live' );
    ok( !eval { decode_json( _slurp($supstate) ); 1 }, 'premise: the supervisor state record is torn (not decodable)' );
    is( $manager->_is_collector_supervisor($holder), 0, 'premise: the holder is not proven a supervisor of this runtime' );
    my $pidfile_before = _slurp($suppidfile);
    my $state_before   = _slurp($supstate);
    my ( $ret, $err, $loud ) =
      _call_captured( sub { $manager->_set_collector_supervisor_targets( [$name] ) } );
    _judge_refusal(
        label         => 'S10 (the supervisor mirror of L3: the torn read on this road is a different reader)',
        ret           => $ret,
        loud          => $loud,
        seat_re       => qr/supervisor/i,
        holder        => $holder,
        pidfile       => $suppidfile,
        statefile     => $supstate,
        pidfile_before => $pidfile_before,
        state_before  => $state_before,
    );
    _finish_sup_cell( $manager, $ret, $holder );
    done_testing();
};

subtest 'S11 supervisor: state-only record naming a live unproven pid refuses through the direct start' => sub {
    my $name = 'i733.s11';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    my ( $suppidfile, $supstate ) = _sup_files($paths);
    my $holder = _sleeper();
    _write_file( $supstate,
        encode_json(
            {   pid           => $holder,
                process_name  => 'd2 collector supervisor',
                status        => 'running',
                watched_names => [$name],
            }
        ) );
    ok( _alive($holder), 'premise: the state-named holder is live' );
    ok( !-f $suppidfile, 'premise: no supervisor pidfile stands (state-only record)' );
    is( $manager->_is_collector_supervisor($holder), 0, 'premise: the holder is not proven a supervisor of this runtime' );
    my $state_before = _slurp($supstate);
    my ( $ret, $err, $loud ) =
      _call_captured( sub { $manager->_start_collector_supervisor } );
    _judge_refusal(
        label         => 'S11 (the direct-start road of S9: the state-only shape through _start_collector_supervisor itself, the caller S1 pins for the full-record shape)',
        ret           => $ret,
        loud          => $loud,
        seat_re       => qr/supervisor/i,
        holder        => $holder,
        pidfile       => $suppidfile,
        statefile     => $supstate,
        pidfile_before => undef,
        state_before  => $state_before,
    );
    my $after_pid = _slurp($suppidfile);
    ok( !defined $after_pid || $after_pid =~ /^\Q$holder\E\r?\n?$/,
        'S11: no supervisor pidfile is created naming another pid' );
    _finish_sup_cell( $manager, $ret, $holder );
    done_testing();
};

subtest 'S12 supervisor control: a proven supervisor that is dead but unreaped (zombie) is not adopted; the dead record starts a fresh generation' => sub {
    my $name = 'i733.s12';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    my ( $suppidfile, $supstate ) = _sup_files($paths);
    my $holder = _sleeper();
    my $htok   = $manager->_identity_token($holder);
    _write_file( $suppidfile, "$holder\n" );
    _write_file( $supstate,
        encode_json(
            {   pid           => $holder,
                process_name  => 'd2 collector supervisor',
                status        => 'running',
                kind          => 'collector-supervisor',
                startticks    => $htok->{ticks},
                runtime       => $paths->state_root,
                home          => $home,
                watched_names => [$name],
            }
        ) );
    is( $manager->_is_collector_supervisor($holder), 1, 'premise: while it lives, the record proves the holder' );
    kill 'KILL', $holder;
    my $zstate   = '?';
    my $deadline = time() + 10;
    while ( time() < $deadline ) {
        my $stat = _slurp("/proc/$holder/stat");
        $zstate = ( defined $stat && $stat =~ /\) ([A-Za-z]) / ) ? $1 : '?';
        last if $zstate eq 'Z';
        sleep 0.05;
    }
    is( $zstate, 'Z', 'premise: the holder is dead but unreaped (proc state Z); this file has not reaped its own child' );
    ok( kill( 0, $holder ), 'premise: kill(0) still succeeds on the corpse, so signal-liveness alone would adopt it' );
    is( $manager->_is_collector_supervisor($holder), 1, 'premise: the supervisor proof still reads proven on the corpse (the trap this cell pins)' );
    my ( $ret, $err, $loud ) = _call_captured( sub { $manager->_start_collector_supervisor } );
    ok( defined $ret && $ret != $holder, 'the zombie is not adopted as the running supervisor: a fresh generation starts over the dead record (the supervisor mirror of L16)' );
    is( $err, '', 'the dead-record road does not die' );
    my $after = eval { decode_json( _slurp($supstate) // '{}' ) } || {};
    is( $after->{pid}, $ret, 'the fresh generation is the recorded one' );
    _finish_sup_cell( $manager, $ret, $holder );
    waitpid( $holder, 0 );
    @mine = grep { $_ != $holder } @mine;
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
    ok( !defined $status->{running},
        'no running verdict is stamped over the survivor (December rule 6: the refusal is written as neither running=1 nor running=0; in this fixture no prior status stands, so running stays undefined)' );
    ok( $status->{watchdog_attention_required}, 'attention is raised for the blocked collector' );
    # The prior-status combination (hostile fault F-B): the
    # production sequence is a collector that WAS running - a
    # standing status with running=1 already stands - whose
    # record then turns undecidable. Stage that prior verdict
    # over the same record, with a sibling key the refusal
    # branch does not write, and supervise again: the refused
    # pass must leave no running key standing, and the sibling
    # key must survive untouched.
    $store->write_status(
        $name,
        {   running         => 1,
            watchdog_status => 'running',
            last_success_at => '2027-01-02T00:00:00+0000',
        }
    );
    my $prior = $store->read_status($name) || {};
    is( $prior->{running}, 1, 'premise: a prior running=1 verdict stands in the collector status (the collector was running before its record turned undecidable)' );
    my ( $ret2, $err2, $loud2 ) =
      _call_captured( sub { $manager->_supervise_collectors_once( names => [$name] ) } );
    my $status2 = $store->read_status($name) || {};
    like( $status2->{watchdog_status} || '', qr/blocked|unknown/,
        'the second refused pass is still written blocked or unknown' );
    ok( !exists $status2->{running},
        'no running key stands after the refusal: the prior running=1 verdict does not survive beside blocked (the merge-write shape reds here)' );
    ok( $status2->{watchdog_attention_required}, 'attention is raised again for the blocked collector' );
    is( $status2->{last_success_at}, '2027-01-02T00:00:00+0000',
        'a sibling status key the refusal branch does not write survives the refused pass untouched' );
    is( _slurp($pidfile), "$holder\n", 'the second pass still spawns no duplicate: the pidfile still names the held pid' );
    my $restarted2_named = grep { ( $_->{name} || '' ) eq $name } @{ $ret2->{restarted} || [] };
    is( $restarted2_named, 0, 'the second outcome is not reported as a restart' );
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

subtest 'W2 watchdog: one undecidable record blocks only its own collector; another collector continues in the same round' => sub {
    my $name  = 'i733.w2a';
    my $other = 'i733.w2b';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    $store->write_job(
        $other,
        {   name     => $other,
            command  => q{perl -e "print 1"},
            cwd      => 'home',
            interval => 300,
        }
    );
    my $other_job = $store->read_job($other);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    $config->save_global( { collectors => [ $job, $other_job ] } );
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my ( $opidfile, $ostatefile, $otitle ) = _loop_files( $paths, $other );
    my $holder = _sleeper();
    _write_file( $pidfile, "$holder\n" );
    _write_file( $statefile,
        encode_json( { name => $name, pid => $holder, process_name => $title, status => 'running' } ) );
    my %in_config = map { ( $_->{name} || '' ) => 1 }
      grep { ref($_) eq 'HASH' } @{ $config->collectors || [] };
    ok( $in_config{$name} && $in_config{$other}, 'premise: both watched jobs stand in the manager config' );
    ok( _alive($holder), 'premise: the recorded holder is live' );
    is( $runner->_is_managed_loop( $holder, $name ), 0, 'premise: identity proof does not prove the holder managed' );
    is( $runner->_state_confirms_managed_loop( $name, $holder ), 0, 'premise: the record does not confirm the holder' );
    ok( !-f $opidfile && !-f $ostatefile, 'premise: the other collector has no record standing' );
    my ( $ret, $err, $loud ) =
      _call_captured( sub { $manager->_supervise_collectors_once( names => [ $name, $other ] ) } );
    is( _slurp($pidfile), "$holder\n", 'the blocked collector keeps its held record: no duplicate spawned over it' );
    my $status = $store->read_status($name) || {};
    like( $status->{watchdog_status} || '', qr/blocked|unknown/,
        'the undecidable collector is written blocked or unknown' );
    my $orecorded = _slurp($opidfile);
    my ($opid) = defined $orecorded ? ( $orecorded =~ /^(\d+)/ ) : (undef);
    ok( $opid && $opid != $holder && _alive($opid),
        'the other collector starts in the same supervise round (a refusal that bricks the round reds here)' );
    my $ostatus = $store->read_status($other) || {};
    my $other_restarted = grep { ( $_->{name} || '' ) eq $other } @{ $ret->{restarted} || [] };
    ok( ( $ostatus->{watchdog_status} || '' ) =~ /running|restarted/ || $other_restarted,
        'the other collector is reported running or restarted in that round' );
    ok( _alive($holder), 'the held process is left alive and untouched' );
    _finish_loop_cell( $runner, $other, $opid, undef ) if $opid;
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

subtest 'W3 watchdog: a proven loop holder dead but unreaped (zombie), staged through an intermediate parent, is not counted as the running loop by the supervise pass' => sub {
    my $name = 'i733.w3';
    my ( $home, $paths, $files, $store, $runner, $job ) = _fixture($name);
    my ( $manager, $config ) = _manager_for( $paths, $files, $store, $runner );
    $config->save_global( { collectors => [$job] } );
    my ( $pidfile, $statefile, $title ) = _loop_files( $paths, $name );
    my $in_config = grep { ref($_) eq 'HASH' && ( $_->{name} || '' ) eq $name }
      @{ $config->collectors || [] };
    is( $in_config, 1, 'premise: the watched job stands in the manager config' );
    my ( $parent, $holder ) = _detached_holder();
    my ( undef, $hppid ) = _proc_state_ppid($holder);
    is( $hppid, $parent,
        'premise: the holder was forked through the intermediate parent (the load-bearing staging: a direct child of this file is reaped by the census before it can be judged, and the cell would green for the reap)' );
    ok( $hppid != $$, 'premise: the holder is not this file\'s child' );
    my $htok = $runner->_loop_start_token($holder);
    _write_file( $pidfile, "$holder\n" );
    _write_file( $statefile,
        encode_json(
            {   name         => $name,
                pid          => $holder,
                process_name => $title,
                status       => 'running',
                kind         => 'collector',
                startticks   => $htok->{ticks},
                runtime      => $paths->state_root,
                home         => $home,
            }
        ) );
    is( $runner->_state_confirms_managed_loop( $name, $holder ), 1, 'premise: while it lives, the record proves the holder' );
    is( $runner->_is_managed_loop( $holder, $name ), 1, 'premise: while it lives, identity proof proves the holder' );
    kill 'KILL', $holder;
    my $zstate   = '?';
    my $deadline = time() + 10;
    while ( time() < $deadline ) {
        my ( $st, undef ) = _proc_state_ppid($holder);
        $zstate = defined $st ? $st : '?';
        last if $zstate eq 'Z';
        sleep 0.05;
    }
    is( $zstate, 'Z', 'premise: the holder is dead but unreaped (proc state Z); the intermediate parent has not reaped it and this file cannot - it is not this file\'s child' );
    ok( kill( 0, $holder ), 'premise: kill(0) still succeeds on the corpse, so signal-liveness alone would count it running' );
    is( $runner->_state_confirms_managed_loop( $name, $holder ), 1, 'premise: the record proof still reads proven on the corpse (the trap this cell pins)' );
    is( $runner->_is_managed_loop( $holder, $name ), 1, 'premise: identity proof still reads proven on the corpse' );
    my @running = $runner->running_loops;
    my ( $state_after_census, undef ) = _proc_state_ppid($holder);
    is( $state_after_census, 'Z', 'premise: the census does not reap the corpse - it is not the census process\'s child either - so the staging survives the census' );
    my ($corpse_entry) = grep { ( $_->{name} || '' ) eq $name && ( $_->{pid} || 0 ) == $holder } @running;
    ok( !$corpse_entry, 'running_loops does not return the corpse as a running entry' );
    my ( $ret, $err, $loud ) =
      _call_captured( sub { $manager->_supervise_collectors_once( names => [$name] ) } );
    is( $err, '', 'the supervise pass does not die over the corpse' );
    my $after_pid_raw = _slurp($pidfile);
    my ($after_pid) = defined $after_pid_raw ? ( $after_pid_raw =~ /^(\d+)/ ) : (undef);
    my $after_state = eval { $runner->loop_state($name) };
    my $fresh = defined $after_pid && $after_pid != $holder && _alive($after_pid)
      && ref($after_state) eq 'HASH' && ( $after_state->{pid} || 0 ) == $after_pid;
    my $status = $store->read_status($name) || {};
    my ($att) = grep { ( $_->{name} || '' ) eq $name } @{ $ret->{attention} || [] };
    my $blocked_named = ( ( $status->{watchdog_status} || '' ) =~ /blocked|unknown/ || $att )
      && ( ( $status->{watchdog_last_error} || '' ) =~ /\Q$holder\E/
        || ( $att && ( $att->{reason} || '' ) =~ /\Q$holder\E/ )
        || $loud =~ /\Q$holder\E/ );
    ok( $fresh || $blocked_named,
        'the corpse is not the recorded running loop after the pass: a fresh generation is restarted and recorded, or the collector is written blocked/attention naming the dead record' );
    if ($fresh) {
        _finish_loop_cell( $runner, $name, $after_pid, $holder );
    }
    else {
        my $recorded = _slurp($pidfile);
        if ( defined $recorded && $recorded =~ /^(\d+)/ && $1 != $holder ) {
            my $spawned = $1 + 0;
            push @mine, $spawned;
            eval { $runner->stop_loop($name) };
            kill 'TERM', $spawned if _alive($spawned);
            @mine = grep { $_ != $spawned } @mine;
        }
    }
    kill 'KILL', $parent;
    waitpid( $parent, 0 );
    @mine = grep { $_ != $parent } @mine;
    done_testing();
};

__END__

=head1 NAME

t/1313-issue733-refuse-and-report.t - collector start refuses and reports over a live unproven record, on both start roads

=head1 PURPOSE

This test pins the REFUSE-AND-REPORT design ruled for Issue 733: when a
collector start finds a live loop or supervisor record in its own namespace
that identity proof cannot prove is its own, the start refuses loudly -
naming the record it found (pid, namespace, what proof failed) and the
remedy - and never spawns over it, never silently discards it. It pins both
start roads (the CollectorRunner loop road and the RuntimeManager supervisor
road, including the targets caller and the watchdog supervise round), the
refusal naming on all three ruled elements, the record-shape census
(pidfile-only, state-only, torn, []), the proven-record boundary (a proven
holder that is dead but unreaped is not adopted), and the controls (dead,
absent and proven records start or adopt cleanly; torn-with-nobody spawns
loud).

=head1 WHY IT EXISTS

Before this design, both start roads discarded a live unproven record,
cleaned or overwrote its files, and spawned a duplicate in silence, leaving
the real holder alive and invisible: stop and status could never see it
again. Michael's REFUSE-AND-REPORT ruling (ticket comment 8297118328,
2 Jan 2027) governs over Ryan's December ruling where the two differ, and
this file is the executable statement of that reconciliation.

=head1 WHEN TO USE

Run this Issue 733 test when changing CollectorRunner start or adopt
(C<start_loop>, C<_adopt_existing_loop_if_running>), RuntimeManager
supervisor start or its callers (C<_start_collector_supervisor>,
C<_set_collector_supervisor_targets>, C<_supervise_collectors_once>), or the
loop and supervisor record formats.

=head1 HOW TO USE

Run C<prove -b -j 10 -lv t/1313-issue733-refuse-and-report.t> from the
repository root. The test stages every record shape in throwaway fixture
homes with its own sleeper children only, signals no unproven pid, and
stages the roads on Linux /proc only; the Windows and macOS legs are staged
on their own legs per the ticket ruling - a skip on another OS is never a
pass.

=head1 WHAT USES IT

The Perl test harness uses this test as the focused regression check for
Issue 733's start-refusal behaviour. C<Developer::Dashboard::CollectorRunner>
and C<Developer::Dashboard::RuntimeManager> supply the start, adopt,
supervisor and supervise methods under test.

=head1 EXAMPLES

A live unproven record on either road refuses, naming the held pid, the
collector or supervisor namespace, the proof that failed and what to clear,
with both record files byte-identical and the holder left alive. A torn
record with nobody discoverable spawns loud instead of bricking the start.
A proven own loop or supervisor is adopted or returned with no duplicate.
A proven holder that died unreaped is not adopted: the dead record starts a
fresh generation, and the fresh pid is the recorded one. A watchdog round
over an undecidable record writes that collector blocked or unknown with no
running verdict and attention raised, while another collector in the same
round starts normally.

=cut
