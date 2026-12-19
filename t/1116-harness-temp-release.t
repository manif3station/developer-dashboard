#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(remove_tree);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();

use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::GoRoutine ();

# Issue 324: the harness helpers build their homes as File::Temp
# directories whose CLEANUP runs only on a normal process exit, so a
# run that is killed or wedges leaks the whole directory, and a child
# left standing can hold a deleted log open, keeping the space
# consumed invisibly. These pins hold the release from the outside:
# a deliberately killed harness run leaves no harness directory
# behind, a standing fixture child holds no deleted space after its
# run ends, and a flooding fixture's log consumes bounded space -
# measured by allocated blocks, the space a filesystem actually
# loses, and judged as standing space across a window rather than
# at a single instant (see pin 4). The normal exit path is pinned as a guard: it already
# cleans up today, and nothing any test asserts may change. Three
# further cells pin the steward hardenings from Q's review of the
# first delivery: a corrupt registry entry must not break
# registration, a directory at a long path must still register,
# and a failed steward spawn must be retried.

plan skip_all => 'these pins stage POSIX process deaths'
  if $^O eq 'MSWin32';

my $SCRATCH = tempdir( CLEANUP => 1 );

# The holder scan exists on exactly two shapes of leg: /proc
# (Linux) and darwin lsof (issue 587). Pins that stage holders
# through the real scan gate on this, so a POSIX leg with no
# scan at all skips with the reason named instead of redging
# as if a holder had survived a scan that never ran.
my $HAS_HOLDER_SCAN = -d '/proc' || $^O eq 'darwin';

my @leaked_dirs;
my @child_pids;
END {
    for my $pid (@child_pids) {
        kill 'KILL', $pid if $pid && kill( 0, $pid );
    }
    for my $dir (@leaked_dirs) {
        remove_tree($dir) if $dir && -d $dir;
    }
}

sub _alive {
    my ($pid) = @_;
    return 0 if !$pid || !kill( 0, $pid );
    if ( open my $fh, '<', "/proc/$pid/stat" ) {
        my $stat = <$fh>;
        close $fh;
        return 0 if $stat && $stat =~ /^\d+ \(.*\) Z /;
        return 1;
    }
    # No /proc (macOS): kill(0) alone reads a zombie alive, so
    # the state comes from ps. Z is not alive; no line is gone.
    my $state = qx(ps -o state= -p $pid 2>/dev/null);
    return 0 if !defined $state || $state !~ /\S/;
    return $state =~ /Z/ ? 0 : 1;
}

sub _wait_until {
    my ( $seconds, $cond ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        return 1 if $cond->();
        Time::HiRes::sleep(0.1);
    }
    return $cond->() ? 1 : 0;
}

sub _slurp {
    my ($file) = @_;
    open my $fh, '<', $file or return undef;
    local $/;
    my $text = <$fh>;
    close $fh;
    return $text;
}

# Spawns a real child harness process: it runs with the t/ directory
# as its working directory so the probe's repo root resolves exactly
# as it does for a test file, builds a home through the probe, and
# then follows the scenario snippet.
sub _spawn_harness_child {
    my ( $name, $snippet ) = @_;
    my $rdv    = File::Spec->catfile( $SCRATCH, "$name.rdv" );
    my $stdout = File::Spec->catfile( $SCRATCH, "$name.out" );
    my $stderr = File::Spec->catfile( $SCRATCH, "$name.err" );
    my $code   = join( "\n",
        'my $home = Local::WebSocketProbe::make_home();',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} $home;',
        'close $rf;',
        $snippet,
    );
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$Bin/lib", "-I$Bin/../lib", "-I$Bin/../blib/lib",
          "-I$Bin/../blib/arch", '-MLocal::WebSocketProbe', '-e', $code ],
        {   cwd    => $Bin,
            env    => { %ENV, RDV => $rdv },
            stdout => $stdout,
            stderr => $stderr,
        } );
    push @child_pids, $pid;
    return ( $pid, $rdv );
}

sub _child_home {
    my ( $rdv, $seconds ) = @_;
    my $home;
    _wait_until( $seconds, sub {
        my $text = _slurp($rdv);
        return 0 if !defined $text || $text eq '';
        $home = $text;
        return 1;
    } );
    return $home;
}

sub _reap {
    my ($pid) = @_;
    _wait_until( 10, sub { !_alive($pid) } );
    eval { Developer::Dashboard::GoRoutine::wait_process($pid) };
    return;
}

# Spawns a child that drives Local::TempSteward directly, in an
# isolated TMPDIR of its own, for the hardening cells below. The
# child writes name=value results to its rendezvous file.
sub _spawn_steward_child {
    my ( $name, $stage, $code ) = @_;
    my $rdv    = File::Spec->catfile( $SCRATCH, "$name.rdv" );
    my $stdout = File::Spec->catfile( $SCRATCH, "$name.out" );
    my $stderr = File::Spec->catfile( $SCRATCH, "$name.err" );
    my $pid    = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$Bin/lib", "-I$Bin/../lib", "-I$Bin/../blib/lib",
          "-I$Bin/../blib/arch", '-MLocal::TempSteward', '-e', $code ],
        {   cwd    => $Bin,
            env    => { %ENV, TMPDIR => $stage, STAGE => $stage, RDV => $rdv },
            stdout => $stdout,
            stderr => $stderr,
        } );
    push @child_pids, $pid;
    return ( $pid, $rdv );
}

sub _child_results {
    my ( $rdv, $seconds ) = @_;
    my %results;
    _wait_until( $seconds, sub {
        my $text = _slurp($rdv);
        return 0 if !defined $text || $text !~ /=/;
        %results = $text =~ /^(\w+)=(.*)$/gm;
        return 1;
    } );
    return \%results;
}

# Guard: a run that exits normally leaves no directory behind.
{
    my ( $pid, $rdv ) = _spawn_harness_child( 'normal', 'exit 0;' );
    my $home = _child_home( $rdv, 30 );
    ok( $home && -d $home || _wait_until( 5, sub { $home && !-d $home } ),
        'guard: the normally exiting run built its home' );
    _reap($pid);
    ok( $home && !-d $home,
        'guard: a normally exiting run leaves no harness directory behind' );
    push @leaked_dirs, $home if $home && -d $home;
}

# Pin 1: a TERMed run releases its home (signal-aware release).
{
    my ( $pid, $rdv ) = _spawn_harness_child( 'termed', 'sleep 300;' );
    my $home = _child_home( $rdv, 30 );
    ok( $home && -d $home && _alive($pid),
        'term: the run is alive with its home standing' );
    kill 'TERM', $pid;
    _reap($pid);
    my $gone = _wait_until( 10, sub { $home && !-d $home } );
    ok( $gone, 'term: the killed run leaves no harness directory behind' );
    push @leaked_dirs, $home if $home && -d $home;
}

# Pin 2: a SIGKILLed run's home is released by the harness's own
# arrangement - within a short window of the kill, and no later than
# the start of the next harness run through the same helper.
{
    my ( $pid, $rdv ) = _spawn_harness_child( 'killed', 'sleep 300;' );
    my $home = _child_home( $rdv, 30 );
    kill 'KILL', $pid;
    _reap($pid);
    ok( $home && -d $home,
        'kill: the home stands at the instant of the kill (nothing can release it sooner)' );
    my $gone = _wait_until( 5, sub { $home && !-d $home } );
    if ( !$gone ) {
        my ( $pid2, $rdv2 ) = _spawn_harness_child( 'sweeper', 'exit 0;' );
        my $home2 = _child_home( $rdv2, 30 );
        _reap($pid2);
        push @leaked_dirs, $home2 if $home2 && -d $home2;
        $gone = _wait_until( 10, sub { $home && !-d $home } );
    }
    ok( $gone,
        'kill: the killed run leaves no harness directory behind beyond the release window' );
    push @leaked_dirs, $home if $home && -d $home;
}

# Pin 3: a standing fixture child holds no deleted space after its
# run ends.
{
    my $grand_rdv = File::Spec->catfile( $SCRATCH, 'grand.rdv' );
    local $ENV{GRAND_RDV} = $grand_rdv;
    my $snippet = join( "\n",
        'my $grand = fork();',
        'if ( $grand == 0 ) {',
        '    open my $lf, ">>", "$home/standing.log" or exit 1;',
        '    open my $gf, ">", $ENV{GRAND_RDV} or exit 1;',
        '    print {$gf} $$;',
        '    close $gf;',
        '    while (1) { print {$lf} "standing\n"; $lf->flush; sleep 1; }',
        '    exit 0;',
        '}',
        'sleep 300;',
    );
    my ( $pid, $rdv ) = _spawn_harness_child( 'standing', $snippet );
    my $home = _child_home( $rdv, 30 );
    my $grand_pid;
    _wait_until( 15, sub {
        my $text = _slurp($grand_rdv);
        return 0 if !defined $text || $text !~ /^(\d+)$/;
        $grand_pid = $1;
        return 1;
    } );
    push @child_pids, $grand_pid;
    ok( $home && $grand_pid && _alive($grand_pid),
        'standing: the fixture child stands holding its log inside the home' );
    kill 'TERM', $pid;
    _reap($pid);
    my $gone = _wait_until( 5, sub { $home && !-d $home } );
    if ( !$gone ) {
        my ( $pid2, $rdv2 ) = _spawn_harness_child( 'sweeper2', 'exit 0;' );
        my $home2 = _child_home( $rdv2, 30 );
        _reap($pid2);
        push @leaked_dirs, $home2 if $home2 && -d $home2;
        $gone = _wait_until( 10, sub { $home && !-d $home } );
    }
    ok( $gone, 'standing: the home is released after the run ends' );
    my $held = 0;
    if ( $home && -d '/proc' ) {
        for my $fd ( glob('/proc/[0-9]*/fd/*') ) {
            my $target = readlink $fd;
            next if !defined $target;
            $held = 1
              if $target =~ /^\Q$home\E\/.* \(deleted\)\z/;
        }
    }
    elsif ( $home && $grand_pid && _alive($grand_pid) ) {
        # No /proc to scan (macOS); the staged holder itself is
        # the judgement, and standing is enough: by construction
        # it holds its log open in a loop and never closes it, so
        # a holder still alive after the release holds the
        # deleted space. Asking lsof to name the home would be
        # weaker - lsof spells the canonical path (/private/var
        # where the home said /var) and a deleted name its own
        # way, so a missed string would green a standing holder.
        $held = 1;
    }
    ok( !$held,
        'standing: no process holds a deleted file under the released home' );
    push @leaked_dirs, $home if $home && -d $home;
}

# Pin 4: a flooding fixture's log consumes bounded space. The
# bound is judged over a window, not at an instant: the steward's
# sweep frees the file's space on its own poll, so between sweeps
# the figure is whatever the writer has re-grown, and a single
# sample at the flood's fastest phase reads the regrowth, not the
# guarantee (Faye's finding on the first shape of this cell, red
# twice on that sampling alone, with the truncate shown freeing
# the file to zero allocated while the writer still lived). The
# guarantee the mechanism makes is bounded STANDING space: across
# a window of several seconds under a running flood, the allocated
# figure falls to near zero again and again. Without the
# mechanism it grows to the full written volume and stays there -
# which is exactly the discrimination this pin exists for.
{
    my $count = File::Spec->catfile( $SCRATCH, 'flood.count' );
    local $ENV{FLOOD_COUNT} = $count;
    my $snippet = join( "\n",
        'my $grand = fork();',
        'if ( $grand == 0 ) {',
        '    open my $lf, ">", "$home/flood.log" or exit 1;',
        '    my $chunk = "x" x ( 1024 * 1024 );',
        '    my $done = 0;',
        '    while ( $done < 256 ) {',
        '        print {$lf} $chunk;',
        '        $done++;',
        '        open my $cf, ">", $ENV{FLOOD_COUNT} or exit 1;',
        '        print {$cf} $done;',
        '        close $cf;',
        '    }',
        '    sleep 300;',
        '    exit 0;',
        '}',
        'sleep 300;',
    );
    my ( $pid, $rdv ) = _spawn_harness_child( 'flood', $snippet );
    my $home = _child_home( $rdv, 30 );
    my $attempted = 0;
    _wait_until( 60, sub {
        my $text = _slurp($count);
        return 0 if !defined $text || $text !~ /^(\d+)$/;
        $attempted = $1;
        return $attempted >= 32;
    } );
    # The judged window: the flood is established (the first sweep
    # has had its chance to land), and the allocated figure is
    # sampled across several seconds while the flood runs. The
    # cell judges the window's low point.
    my $log = $home ? "$home/flood.log" : undef;
    my $low;
    my $window_end = Time::HiRes::time() + 6;
    while ( Time::HiRes::time() < $window_end ) {
        my @fst = ( $log && -f $log ) ? stat $log : ();
        if (@fst) {
            my $alloc = ( $fst[12] || 0 ) * 512;
            $alloc = $fst[7] if $alloc == 0 && $fst[7] > $alloc;
            $low = $alloc if !defined $low || $alloc < $low;
        }
        Time::HiRes::sleep(0.2);
    }
    my $final = _slurp($count);
    $attempted = $1 if defined $final && $final =~ /^(\d+)$/;
    ok( $attempted >= 64,
        'flood: the flooding child attempted at least 64 MB of log' );
    # The judged assertion is gated on the premise (Q claim 6,
    # PR 336): when the flood never staged - an environment too
    # slow to raise the counter - the log sits at zero bytes and
    # the window's low point would satisfy the bounds vacuously,
    # reporting a pass that means nothing. Gated, the cell can
    # only pass when the flood staged AND the bound held.
    ok( $attempted >= 64
          && defined $low && $low < 8 * 1024 * 1024
          && $low < ( $attempted * 1024 * 1024 ) / 4,
        'flood: across the window the standing allocated space falls near zero - bounded, not one-for-one' );
    kill 'KILL', $pid;
    _reap($pid);
    push @leaked_dirs, $home if $home && -d $home;

    # Guard: a small log is stored whole.
    my $small_count = File::Spec->catfile( $SCRATCH, 'small.count' );
    local $ENV{FLOOD_COUNT} = $small_count;
    my $small = join( "\n",
        'open my $lf, ">", "$home/small.log" or exit 1;',
        'print {$lf} "y" x ( 2 * 1024 * 1024 );',
        'close $lf;',
        'sleep 300;',
    );
    my ( $pid2, $rdv2 ) = _spawn_harness_child( 'small', $small );
    my $home2 = _child_home( $rdv2, 30 );
    my $whole = _wait_until( 15, sub {
        $home2 && -f "$home2/small.log" && ( -s "$home2/small.log" ) == 2 * 1024 * 1024;
    } );
    ok( $whole, 'guard: a small fixture log is stored whole' );
    kill 'KILL', $pid2;
    _reap($pid2);
    push @leaked_dirs, $home2 if $home2 && -d $home2;
}

# The steward hardenings (Q's review of PR 336, adjudicated):
# a corrupt registry entry, a long-path directory, and a failed
# steward spawn each get a cell, driven in an isolated registry
# so the staging never touches the machine's real one.

# Pin 5: a corrupt entry does not break registration, and a dead
# owner's directory is still swept in the same pass.
{
    my $stage = File::Spec->catdir( $SCRATCH, 'c5-stage' );
    my $code  = join( "\n",
        'use File::Path qw(make_path);',
        'my $root = Local::TempSteward::registry_root();',
        'make_path($root);',
        'my $dead = "$ENV{STAGE}/dead-dir"; make_path($dead);',
        'my $abc  = "$ENV{STAGE}/abc-dir";  make_path($abc);',
        'open my $f1, ">", "$root/e-hand1" or die $!;',
        'print {$f1} "path=$dead\npid=999999\nstarttime=12345\n"; close $f1;',
        'open my $f2, ">", "$root/e-hand2" or die $!;',
        'print {$f2} "path=$abc\npid=abc\nstarttime=12345\n"; close $f2;',
        'my $mine = "$ENV{STAGE}/mine"; make_path($mine);',
        'my $survived = eval { Local::TempSteward::register($mine); 1 } ? 1 : 0;',
        'my $registered = 0;',
        'for my $f ( glob("$root/e-*") ) {',
        '    my $e = Local::TempSteward::_read_entry($f);',
        '    $registered = 1 if $e && $e->{path} eq $mine;',
        '}',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "survived=$survived\n";',
        'print {$rf} "dead_gone=", ( -d $dead ? 0 : 1 ), "\n";',
        'print {$rf} "registered=$registered\n";',
        'close $rf;',
    );
    my ( $pid, $rdv ) = _spawn_steward_child( 'corrupt', $stage, $code );
    my $r = _child_results( $rdv, 30 );
    _reap($pid);
    ok( $r->{survived}, 'corrupt entry: registration survives a corrupt entry in the registry' );
    ok( $r->{dead_gone}, 'corrupt entry: a dead owner directory is still swept in the same pass' );
    ok( $r->{registered}, 'corrupt entry: the registering process own directory is recorded' );
}

# Pin 6: a directory at a long path registers (its entry filename
# is a digest of the path, not the path itself).
{
    my $stage = File::Spec->catdir( $SCRATCH, 'c6-stage' );
    my $code  = join( "\n",
        'use File::Path qw(make_path);',
        'my $deep = $ENV{STAGE};',
        '$deep = File::Spec->catdir( $deep, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ) for 1 .. 9;',
        'make_path($deep);',
        'Local::TempSteward::register($deep);',
        'my $root = Local::TempSteward::registry_root();',
        'my $found = 0;',
        'for my $f ( glob("$root/e-*") ) {',
        '    my $e = Local::TempSteward::_read_entry($f);',
        '    $found = 1 if $e && $e->{path} eq $deep;',
        '}',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "pathlen=", length($deep), "\n";',
        'print {$rf} "found=$found\n";',
        'close $rf;',
    );
    my ( $pid, $rdv ) = _spawn_steward_child( 'longpath', $stage, $code );
    my $r = _child_results( $rdv, 30 );
    _reap($pid);
    ok( $r->{pathlen} && $r->{pathlen} > 240,
        'long path: the staged path is long enough that a path-derived entry name would exceed the filesystem limit (premise)' );
    ok( $r->{found}, 'long path: the directory at the long path is registered' );
}

# Pin 7: a failed steward spawn is retried at the next
# registration, not marked as started for the process's lifetime.
{
    my $stage = File::Spec->catdir( $SCRATCH, 'c7-stage' );
    my $code  = join( "\n",
        'use File::Path qw(make_path);',
        'require Developer::Dashboard::GoRoutine;',
        'my $orig = \&Developer::Dashboard::GoRoutine::spawn;',
        'my $attempts = 0;',
        'no warnings "redefine";',
        '*Developer::Dashboard::GoRoutine::spawn = sub { $attempts++; return undef if $attempts == 1; return $orig->(@_); };',
        'my $d1 = "$ENV{STAGE}/one"; make_path($d1);',
        'my $d2 = "$ENV{STAGE}/two"; make_path($d2);',
        'Local::TempSteward::register($d1);',
        'Local::TempSteward::register($d2);',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "attempts=$attempts\n";',
        'close $rf;',
    );
    my ( $pid, $rdv ) = _spawn_steward_child( 'retry', $stage, $code );
    my $r = _child_results( $rdv, 30 );
    _reap($pid);
    ok( $r->{attempts} && $r->{attempts} == 2,
        'spawn retry: a failed steward spawn is retried at the next registration' );
}

# Pin 8: at the kill step, a holder whose start time was not
# captured at the scan is re-checked against a fresh descriptor
# scan - killed only if it still holds the directory (Q round 2
# claim 1). The child stages two TERM-resistant victims under an
# undef capture: one holding the directory, one not.
SKIP: {
    skip 'holder scan needs /proc or darwin lsof', 3
      if !$HAS_HOLDER_SCAN;
    my $stage = File::Spec->catdir( $SCRATCH, 'c8-stage' );
    my $code  = join( "\n",
        'use File::Path qw(make_path);',
        'require Developer::Dashboard::GoRoutine;',
        'my $dir = "$ENV{STAGE}/held-dir"; make_path($dir);',
        'open my $hf, ">", "$dir/held.txt" or die $!; print {$hf} "x"; close $hf;',
        'my $sleeper = q{',
        '    $SIG{TERM} = "IGNORE";',
        '    my $fh;',
        '    if ( $ENV{HELD} ) { open $fh, "<", $ENV{HELD} or die $!; }',
        '    open my $rf, ">", $ENV{READY} or die $!;',
        '    print {$rf} "ready\n"; close $rf;',
        '    my $end = time() + 60;',
        '    while ( time() < $end ) { select undef, undef, undef, 0.1; }',
        '};',
        'my $v_free = Developer::Dashboard::GoRoutine::spawn( [ $^X, "-e", $sleeper ], { env => { %ENV, HELD => "", READY => "$ENV{STAGE}/v1.ready" }, stdout => "$ENV{STAGE}/v1.out", stderr => "$ENV{STAGE}/v1.err" } );',
        'my $v_hold = Developer::Dashboard::GoRoutine::spawn( [ $^X, "-e", $sleeper ], { env => { %ENV, HELD => "$dir/held.txt", READY => "$ENV{STAGE}/v2.ready" }, stdout => "$ENV{STAGE}/v2.out", stderr => "$ENV{STAGE}/v2.err" } );',
        'my $ready = 0;',
        'for ( 1 .. 300 ) { $ready = ( -e "$ENV{STAGE}/v1.ready" && -e "$ENV{STAGE}/v2.ready" ) ? 1 : 0; last if $ready; select undef, undef, undef, 0.1; }',
        'my $orig = \&Local::TempSteward::_holders;',
        'my $calls = 0;',
        'no warnings "redefine";',
        '*Local::TempSteward::_holders = sub { $calls++; return ( $v_free => undef, $v_hold => undef ) if $calls == 1; return $orig->(@_); };',
        'Local::TempSteward::_release($dir);',
        'my %state;',
        'for my $pair ( [ free => $v_free ], [ hold => $v_hold ] ) {',
        '    my ( $name, $pid ) = @$pair;',
        '    my $alive = 0;',
        '    if ( kill 0, $pid ) {',
        '        if ( open my $sf, "<", "/proc/$pid/stat" ) {',
        '            my $stat = <$sf>; close $sf;',
        '            my $idx = rindex( $stat, ")" );',
        '            my @f = split " ", substr( $stat, $idx + 1 );',
        '            $alive = 1 if ( $f[0] // "Z" ) ne "Z";',
        '        }',
        '        else {',
        '            my $st = qx(ps -o state= -p $pid 2>/dev/null);',
        '            $alive = 1 if defined $st && $st =~ /\\S/ && $st !~ /Z/;',
        '        }',
        '    }',
        '    $state{$name} = $alive;',
        '    kill "KILL", $pid;',
        '}',
        # Atomic rendezvous: _child_results returns on the
        # first name=value it sees, so a file written in place
        # can be read half-written. Write beside, rename over.
        'open my $rf, ">", "$ENV{RDV}.tmp" or die $!;',
        'print {$rf} "ready=$ready\nfree_alive=$state{free}\nhold_alive=$state{hold}\n";',
        'close $rf;',
        'rename "$ENV{RDV}.tmp", $ENV{RDV} or die $!;',
    );
    my ( $pid, $rdv ) = _spawn_steward_child( 'rescan', $stage, $code );
    my $r = _child_results( $rdv, 60 );
    _reap($pid);
    ok( $r->{ready}, 'kill-step rescan premise: both victims ready, TERM disposition set and file held, before the release' );
    ok( $r->{free_alive}, 'kill-step rescan: a holder with no captured start time that no longer holds the directory is left alone' );
    ok( defined $r->{hold_alive} && !$r->{hold_alive}, 'kill-step rescan: a holder with no captured start time that still holds the directory is killed' );
}

# Pin 9: the steward's own environment inputs are validated
# where they are read (Q round 2 claim 2): a non-digit owner pid
# means no owner (the steward returns without acting, and
# without dying), and a non-digit start time falls back to
# existence alone (a live owner is never read as dead).
{
    my $stage = File::Spec->catdir( $SCRATCH, 'c9-stage' );
    my $code  = join( "\n",
        'use File::Path qw(make_path);',
        'require Developer::Dashboard::GoRoutine;',
        'make_path($ENV{STAGE});',
        'my $ts_lib = $INC{"Local/TempSteward.pm"}; $ts_lib =~ s{/Local/TempSteward\\.pm\\z}{};',
        # Case A: non-digit owner pid.
        'my $ga = Developer::Dashboard::GoRoutine::spawn(',
        '    [ $^X, "-I$ts_lib", "-MLocal::TempSteward", "-e",',
        '      q{ my $r = eval { Local::TempSteward::steward_main(); 1 }; open my $fh, ">", $ENV{GRDV} or exit 3; print {$fh} $r ? "returned" : "died"; close $fh; } ],',
        '    { env => { %ENV, TMPDIR => $ENV{STAGE}, DD_HARNESS_STEWARD_CHILD => 1, STEWARD_OWNER_PID => "abc", STEWARD_OWNER_STARTTIME => "12345", GRDV => "$ENV{STAGE}/ga.txt" }, stdout => "$ENV{STAGE}/ga.out", stderr => "$ENV{STAGE}/ga.err" } );',
        'my $ga_result = "";',
        'for ( 1 .. 60 ) { if ( open my $gf, "<", "$ENV{STAGE}/ga.txt" ) { local $/; $ga_result = <$gf> // ""; close $gf; last; } select undef, undef, undef, 0.1; }',
        # Case B: live owner, non-digit start time.
        'my $mine = "$ENV{STAGE}/owned-dir"; make_path($mine);',
        'Local::TempSteward::register($mine);',
        'my $gb = Developer::Dashboard::GoRoutine::spawn(',
        '    [ $^X, "-I$ts_lib", "-MLocal::TempSteward", "-e",',
        '      q{ Local::TempSteward::steward_main(); } ],',
        '    { env => { %ENV, TMPDIR => $ENV{STAGE}, DD_HARNESS_STEWARD_CHILD => 1, STEWARD_OWNER_PID => $$, STEWARD_OWNER_STARTTIME => "abc" }, stdout => "$ENV{STAGE}/gb.out", stderr => "$ENV{STAGE}/gb.err" } );',
        'select undef, undef, undef, 2;',
        'my $dir_stands = -d $mine ? 1 : 0;',
        'kill "KILL", $gb;',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "ga=$ga_result\n";',
        'print {$rf} "dir_stands=$dir_stands\n";',
        'close $rf;',
    );
    my ( $pid, $rdv ) = _spawn_steward_child( 'envguard', $stage, $code );
    my $r = _child_results( $rdv, 30 );
    _reap($pid);
    ok( ( $r->{ga} // '' ) eq 'returned', 'steward inputs: a non-digit owner pid is treated as absent - the steward returns without acting and without dying' );
    ok( $r->{dir_stands}, 'steward inputs: a non-digit owner start time falls back to existence - a live owner directory is not released' );
}

# Pin 10: the sweep prunes entry files the reader rejects - a
# corrupt entry for a gone directory, aged past the write window,
# is removed by a later sweep - while a freshly written partial
# entry (a registration still being written) survives, and
# reading a pid-less entry produces no warning (Q round 3).
{
    my $stage = File::Spec->catdir( $SCRATCH, 'c10-stage' );
    my $code  = join( "\n",
        'use File::Path qw(make_path);',
        'my $root = Local::TempSteward::registry_root();',
        'make_path($root);',
        'open my $f1, ">", "$root/e-corrupt-old" or die $!;',
        'print {$f1} "path=$ENV{STAGE}/gone-dir\npid=abc\nstarttime=12345\n"; close $f1;',
        'my $old = time() - 7200; utime $old, $old, "$root/e-corrupt-old";',
        'open my $f2, ">", "$root/e-partial-fresh" or die $!;',
        'print {$f2} "path=$ENV{STAGE}/gone-dir\n"; close $f2;',
        'my @warns;',
        'local $SIG{__WARN__} = sub { push @warns, "@_" };',
        'my $mine = "$ENV{STAGE}/mine"; make_path($mine);',
        'Local::TempSteward::register($mine);',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "corrupt_gone=", ( -f "$root/e-corrupt-old" ? 0 : 1 ), "\n";',
        'print {$rf} "partial_stands=", ( -f "$root/e-partial-fresh" ? 1 : 0 ), "\n";',
        'print {$rf} "warn_uninit=", ( grep { /uninitialized/ } @warns ) ? 1 : 0, "\n";',
        'close $rf;',
    );
    my ( $pid, $rdv ) = _spawn_steward_child( 'prune', $stage, $code );
    my $r = _child_results( $rdv, 30 );
    _reap($pid);
    ok( $r->{corrupt_gone}, 'pruning: a corrupt entry for a gone directory, aged past the write window, is pruned by a later sweep' );
    ok( $r->{partial_stands}, 'pruning: a freshly written partial entry survives the sweep - a registration still being written is never taken' );
    ok( defined $r->{warn_uninit} && !$r->{warn_uninit}, 'reader: a pid-less entry produces no uninitialized-value warning' );
}

# Pin 11: the harness child's rendezvous path wins over an
# ambient RDV in the calling process's environment (Q round 4):
# the spawn env lists RDV last, so a file run nested under
# another run that uses the same variable still reads its own
# children's rendezvous.
{
    my $bogus = File::Spec->catfile( $SCRATCH, 'ambient-bogus.rdv' );
    my ( $pid, $home );
    {
        local $ENV{RDV} = $bogus;
        my $spawned;
        ( $spawned, my $rdv ) = _spawn_harness_child( 'ambient', 'sleep 300;' );
        $pid  = $spawned;
        $home = _child_home( $rdv, 30 );
    }
    ok( $home && -d $home, 'ambient RDV: the harness child rendezvous is read from its own path, not the ambient one' );
    ok( !-f $bogus, 'ambient RDV: the ambient path is never written' );
    kill 'TERM', $pid if $pid;
    _reap($pid);
}

# Pin 12: EPERM is evidence a pid exists, never evidence it is
# the owner (CodeRabbit, PR 569, on the 547 steward copy this
# branch carries). A dead owner's pid recycled to another uid's
# process answers kill(0) with EPERM while /proc still exposes a
# start time that is not the recorded one; returning alive before
# the identity comparison retains the dead owner's directory in
# every sweep, and a steward whose watch meets it never exits.
# The other-uid process cannot be staged from a suite that may
# run as root or alone on its box, so the child fakes exactly the
# syscall boundary - CORE::GLOBAL::kill answering signal 0 with
# a named errno, installed before the module is required - and
# everything past it is real: the module's own _owner_alive, a
# real live process, its real /proc start time. Where the start
# time cannot be had (none recorded, or /proc unreadable as
# under hidepid) denied still reads alive, so a live owner that
# changed credentials is never released under itself.
# Split for macOS, where no start time can be had: the portable
# truth runs everywhere (signallable alive, denied alive, no such
# process dead) and only the start-time identity cells skip.
{
    my $has_start = -d '/proc' && -f "/proc/$$/stat";
    my $rdv    = File::Spec->catfile( $SCRATCH, 'eperm.rdv' );
    my $stdout = File::Spec->catfile( $SCRATCH, 'eperm.out' );
    my $stderr = File::Spec->catfile( $SCRATCH, 'eperm.err' );
    my $code   = <<'CHILD';
use Errno qw(EPERM ESRCH);
our $FAKE_ERRNO;
BEGIN {
    *CORE::GLOBAL::kill = sub (@) {
        my ( $signal, @pids ) = @_;
        if ( defined $main::FAKE_ERRNO && $signal eq '0' ) {
            $! = $main::FAKE_ERRNO;
            return 0;
        }
        return CORE::kill( $signal, @pids );
    };
}
require Local::TempSteward;
my $starttime = Local::TempSteward::_starttime($$);
my $gone;
for my $candidate ( 4194303, 4000000, 999999, 888888, 777777 ) {
    if ( !kill( 0, $candidate ) && $! == ESRCH ) { $gone = $candidate; last }
}
my %r;
$r{starttime} = defined $starttime && $starttime =~ /\A\d+\z/ ? 1 : 0;
$r{normal_true} = Local::TempSteward::_owner_alive( $$, $starttime );
$r{normal_mismatch} = defined $starttime
  ? Local::TempSteward::_owner_alive( $$, $starttime + 999999 ) : -1;
$FAKE_ERRNO = EPERM;
$r{eperm_mismatch} = defined $starttime
  ? Local::TempSteward::_owner_alive( $$, $starttime + 999999 ) : -1;
$r{eperm_true}  = Local::TempSteward::_owner_alive( $$, $starttime );
$r{eperm_undef} = Local::TempSteward::_owner_alive( $$, undef );
$r{eperm_noproc}
  = defined $gone ? Local::TempSteward::_owner_alive( $gone, 12345 ) : -1;
$FAKE_ERRNO = ESRCH;
$r{esrch} = Local::TempSteward::_owner_alive( $$, $starttime );
open my $rf, '>', $ENV{RDV} or die $!;
print {$rf} "$_=$r{$_}\n" for sort keys %r;
close $rf;
CHILD
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$Bin/lib", '-e', $code ],
        {   cwd    => $Bin,
            env    => { %ENV, RDV => $rdv },
            stdout => $stdout,
            stderr => $stderr,
        } );
    push @child_pids, $pid;
    my $r = _child_results( $rdv, 30 );
    _reap($pid);
    SKIP: {
        skip 'start-time identity needs /proc', 1 if !$has_start;
        ok( $r->{starttime},
            'EPERM identity premise: the staged process carries a real /proc start time' );
    }
    is( $r->{normal_true}, 1,
        'EPERM identity guard: a signallable process with the recorded start time is the owner' );
    SKIP: {
        skip 'start-time identity needs /proc', 1 if !$has_start;
        is( $r->{normal_mismatch}, 0,
            'EPERM identity guard: a signallable process with another start time is a recycled pid, not the owner' );
    }
    SKIP: {
        skip 'start-time identity needs /proc', 1 if !$has_start;
        is( $r->{eperm_mismatch}, 0,
            'EPERM identity: a pid this uid may not signal, carrying another start time, is a recycled pid and reads dead' );
    }
    SKIP: {
        skip 'start-time identity needs /proc', 1 if !$has_start;
        is( $r->{eperm_true}, 1,
            'EPERM identity: a pid this uid may not signal, carrying the recorded start time, is the live owner' );
    }
    is( $r->{eperm_undef}, 1,
        'EPERM identity: denied with no recorded start time reads alive, never a guessed death' );
    is( $r->{eperm_noproc}, 1,
        'EPERM identity: denied with no readable /proc start time reads alive, never a guessed death' );
    is( $r->{esrch}, 0,
        'EPERM identity guard: no such process reads dead whatever start time was recorded' );
}

# Pin 13: a working directory is not a held descriptor (issue
# 587, Hugo L1). lsof +D names a process merely chdir'd into
# the tree where the Linux /proc fd scan never sees cwd, so on
# macOS the release would TERM and KILL a bystander whose only
# tie to the directory is its cwd - a process Linux removes
# the tree under and leaves standing. The contract is the
# Linux one on every leg: release ends processes holding
# files open under the directory, leaves a cwd-only process
# alone, and still removes the tree. The cwd victim carries
# the default TERM disposition on purpose: a TERM-resistant
# victim would let a fix that spares cwd only at the kill step
# pass while a real bystander died at the TERM. The real scan
# is driven whole here, nothing faked: a cwd-only child, a
# TERM-resistant descriptor holder beside it, one release.
SKIP: {
    skip 'holder scan needs /proc or darwin lsof', 4
      if !$HAS_HOLDER_SCAN;
    my $stage = File::Spec->catdir( $SCRATCH, 'c13-stage' );
    my $code  = join( "\n",
        'use File::Path qw(make_path);',
        'require Developer::Dashboard::GoRoutine;',
        'my $dir = "$ENV{STAGE}/cwd-dir"; make_path($dir);',
        'open my $hf, ">", "$dir/held.txt" or die $!; print {$hf} "x"; close $hf;',
        'my $sleeper = q{',
        '    $SIG{TERM} = "IGNORE" if $ENV{RESIST};',
        '    if ( $ENV{CHDIR_TO} ) { chdir $ENV{CHDIR_TO} or die $!; }',
        '    my $fh;',
        '    if ( $ENV{HELD} ) { open $fh, "<", $ENV{HELD} or die $!; }',
        '    open my $rf, ">", $ENV{READY} or die $!;',
        '    print {$rf} "ready\n"; close $rf;',
        '    my $end = time() + 60;',
        '    while ( time() < $end ) { select undef, undef, undef, 0.1; }',
        '};',
        'my @victims;',
        'END { kill "KILL", @victims if @victims; }',
        'my $v_cwd = Developer::Dashboard::GoRoutine::spawn( [ $^X, "-e", $sleeper ], { env => { %ENV, RESIST => "", HELD => "", CHDIR_TO => $dir, READY => "$ENV{STAGE}/cwd.ready" }, stdout => "$ENV{STAGE}/cwd.out", stderr => "$ENV{STAGE}/cwd.err" } );',
        'my $v_hold = Developer::Dashboard::GoRoutine::spawn( [ $^X, "-e", $sleeper ], { env => { %ENV, RESIST => 1, HELD => "$dir/held.txt", CHDIR_TO => "", READY => "$ENV{STAGE}/hold.ready" }, stdout => "$ENV{STAGE}/hold.out", stderr => "$ENV{STAGE}/hold.err" } );',
        '@victims = ( $v_cwd, $v_hold );',
        'my $ready = 0;',
        'for ( 1 .. 300 ) { $ready = ( -e "$ENV{STAGE}/cwd.ready" && -e "$ENV{STAGE}/hold.ready" ) ? 1 : 0; last if $ready; select undef, undef, undef, 0.1; }',
        'Local::TempSteward::_release($dir);',
        'my %state;',
        'for my $pair ( [ cwd => $v_cwd ], [ hold => $v_hold ] ) {',
        '    my ( $name, $pid ) = @$pair;',
        '    my $alive = 0;',
        '    if ( kill 0, $pid ) {',
        '        if ( open my $sf, "<", "/proc/$pid/stat" ) {',
        '            my $stat = <$sf>; close $sf;',
        '            my $idx = rindex( $stat, ")" );',
        '            my @f = split " ", substr( $stat, $idx + 1 );',
        '            $alive = 1 if ( $f[0] // "Z" ) ne "Z";',
        '        }',
        '        else {',
        '            my $st = qx(ps -o state= -p $pid 2>/dev/null);',
        '            $alive = 1 if defined $st && $st =~ /\\S/ && $st !~ /Z/;',
        '        }',
        '    }',
        '    $state{$name} = $alive;',
        '}',
        'my $dir_gone = -d $dir ? 0 : 1;',
        'kill "KILL", @victims;',
        'open my $rf, ">", "$ENV{RDV}.tmp" or die $!;',
        'print {$rf} "ready=$ready\ncwd_alive=$state{cwd}\nhold_alive=$state{hold}\ndir_gone=$dir_gone\n";',
        'close $rf;',
        'rename "$ENV{RDV}.tmp", $ENV{RDV} or die $!;',
    );
    my ( $pid, $rdv ) = _spawn_steward_child( 'cwdholder', $stage, $code );
    my $r = _child_results( $rdv, 60 );
    _reap($pid);
    ok( $r->{ready},
        'cwd holder premise: the cwd-only child stands in the directory and the descriptor holder holds its file, both ready before the release' );
    ok( $r->{cwd_alive},
        'cwd holder: a process whose only tie to the directory is its working directory is left alone by the release' );
    ok( defined $r->{hold_alive} && !$r->{hold_alive},
        'cwd holder guard: the TERM-resistant descriptor holder beside it is still killed' );
    ok( $r->{dir_gone},
        'cwd holder: the tree is still removed under the standing cwd-only process' );
}

# Pin 14: the steward gate itself, on every leg with a scan
# (issue 587, Ruth). Pin 13 drives the release; steward_main
# has its own 381 gate in front of it - a directory still held
# when its owner dies is left standing - and that gate had no
# cell where the scan is lsof: t/1130's holder cases skip
# without /proc. Before the cwd refusal, a macOS directory
# whose only tie was a bystander's working directory read held
# at the gate and stood for ever; a descriptor-held directory
# must still stand. Staged whole, nothing faked: a real owner
# registers both directories and dies, a real steward_main
# judges them, and its return is the rendezvous.
SKIP: {
    skip 'holder scan needs /proc or darwin lsof', 7
      if !$HAS_HOLDER_SCAN;
    my $stage = File::Spec->catdir( $SCRATCH, 'c14-stage' );
    my $code  = join( "\n",
        'use File::Path qw(make_path);',
        'require Developer::Dashboard::GoRoutine;',
        'make_path($ENV{STAGE});',
        'my $cwd_dir = "$ENV{STAGE}/cwd-only"; make_path($cwd_dir);',
        'my $held_dir = "$ENV{STAGE}/held"; make_path($held_dir);',
        'open my $hf, ">", "$held_dir/held.txt" or die $!; print {$hf} "x"; close $hf;',
        'my $ts_lib = $INC{"Local/TempSteward.pm"}; $ts_lib =~ s{/Local/TempSteward\\.pm\\z}{};',
        'my $sleeper = q{',
        '    $SIG{TERM} = "IGNORE" if $ENV{RESIST};',
        '    if ( $ENV{CHDIR_TO} ) { chdir $ENV{CHDIR_TO} or die $!; }',
        '    my $fh;',
        '    if ( $ENV{HELD} ) { open $fh, "<", $ENV{HELD} or die $!; }',
        '    open my $rf, ">", $ENV{READY} or die $!;',
        '    print {$rf} "ready\n"; close $rf;',
        '    my $end = time() + 60;',
        '    while ( time() < $end ) { select undef, undef, undef, 0.1; }',
        '};',
        'my @victims;',
        'END { kill "KILL", @victims if @victims; }',
        # The cwd victim keeps the default TERM disposition, as
        # pin 13: left alone whole, not merely spared a KILL.
        'my $v_cwd = Developer::Dashboard::GoRoutine::spawn( [ $^X, "-e", $sleeper ], { env => { %ENV, RESIST => "", HELD => "", CHDIR_TO => $cwd_dir, READY => "$ENV{STAGE}/cwd.ready" }, stdout => "$ENV{STAGE}/cwd.out", stderr => "$ENV{STAGE}/cwd.err" } );',
        'my $v_hold = Developer::Dashboard::GoRoutine::spawn( [ $^X, "-e", $sleeper ], { env => { %ENV, RESIST => 1, HELD => "$held_dir/held.txt", CHDIR_TO => "", READY => "$ENV{STAGE}/hold.ready" }, stdout => "$ENV{STAGE}/hold.out", stderr => "$ENV{STAGE}/hold.err" } );',
        '@victims = ( $v_cwd, $v_hold );',
        'my $ready = 0;',
        'for ( 1 .. 300 ) { $ready = ( -e "$ENV{STAGE}/cwd.ready" && -e "$ENV{STAGE}/hold.ready" ) ? 1 : 0; last if $ready; select undef, undef, undef, 0.1; }',
        # A real owner: registers both directories under its own
        # pid and exits. Its own steward is suppressed so the
        # one steward under judgement is the one staged below,
        # after the owner is provably dead.
        'my $owner = Developer::Dashboard::GoRoutine::spawn(',
        '    [ $^X, "-I$ts_lib", "-MLocal::TempSteward", "-e",',
        '      q{ Local::TempSteward::register($ENV{CWD_DIR}); Local::TempSteward::register($ENV{HELD_DIR}); open my $fh, ">", $ENV{OWNER_TXT} or die $!; print {$fh} ( Local::TempSteward::_starttime($$) // "" ); close $fh; } ],',
        '    { env => { %ENV, TMPDIR => $ENV{STAGE}, DD_HARNESS_STEWARD_CHILD => 1, CWD_DIR => $cwd_dir, HELD_DIR => $held_dir, OWNER_TXT => "$ENV{STAGE}/owner.txt" }, stdout => "$ENV{STAGE}/owner.out", stderr => "$ENV{STAGE}/owner.err" } );',
        'my $owner_ready = 0;',
        'for ( 1 .. 300 ) { $owner_ready = -e "$ENV{STAGE}/owner.txt" ? 1 : 0; last if $owner_ready; select undef, undef, undef, 0.1; }',
        'eval { Developer::Dashboard::GoRoutine::wait_process($owner) };',
        'my $starttime = "";',
        'if ( open my $of, "<", "$ENV{STAGE}/owner.txt" ) { local $/; $starttime = <$of> // ""; close $of; }',
        'chomp $starttime;',
        # Both records verified through the steward's own
        # validated reader before it starts (CodeRabbit,
        # PR 569): register() can no-op silently, and a
        # held directory that never reaches the steward
        # stands trivially, greening both guard cells.
        'my @mine = grep { $_->[1]{pid} == $owner } Local::TempSteward::_entries();',
        'my %by_path = map { $_->[1]{path} => $_->[1] } @mine;',
        'my $registered = ( @mine == 2 && $by_path{$cwd_dir} && $by_path{$held_dir} ) ? 1 : 0;',
        'my $steward = Developer::Dashboard::GoRoutine::spawn(',
        '    [ $^X, "-I$ts_lib", "-MLocal::TempSteward", "-e",',
        '      q{ Local::TempSteward::steward_main(); open my $fh, ">", $ENV{DONE_TXT} or exit 3; print {$fh} "done\n"; close $fh; } ],',
        '    { env => { %ENV, TMPDIR => $ENV{STAGE}, DD_HARNESS_STEWARD_CHILD => 1, STEWARD_OWNER_PID => $owner, STEWARD_OWNER_STARTTIME => $starttime, DONE_TXT => "$ENV{STAGE}/done.txt" }, stdout => "$ENV{STAGE}/steward.out", stderr => "$ENV{STAGE}/steward.err" } );',
        'push @victims, $steward;',
        'my $done = 0;',
        'for ( 1 .. 300 ) { $done = -e "$ENV{STAGE}/done.txt" ? 1 : 0; last if $done; select undef, undef, undef, 0.1; }',
        'my %state;',
        'for my $pair ( [ cwd => $v_cwd ], [ hold => $v_hold ] ) {',
        '    my ( $name, $pid ) = @$pair;',
        '    my $alive = 0;',
        '    if ( kill 0, $pid ) {',
        '        if ( open my $sf, "<", "/proc/$pid/stat" ) {',
        '            my $stat = <$sf>; close $sf;',
        '            my $idx = rindex( $stat, ")" );',
        '            my @f = split " ", substr( $stat, $idx + 1 );',
        '            $alive = 1 if ( $f[0] // "Z" ) ne "Z";',
        '        }',
        '        else {',
        '            my $st = qx(ps -o state= -p $pid 2>/dev/null);',
        '            $alive = 1 if defined $st && $st =~ /\\S/ && $st !~ /Z/;',
        '        }',
        '    }',
        '    $state{$name} = $alive;',
        '}',
        'my $cwd_gone = -d $cwd_dir ? 0 : 1;',
        'my $held_stands = -d $held_dir ? 1 : 0;',
        'kill "KILL", @victims;',
        'open my $rf, ">", "$ENV{RDV}.tmp" or die $!;',
        'print {$rf} "ready=$ready\nowner_ready=$owner_ready\ndone=$done\nregistered=$registered\ncwd_gone=$cwd_gone\ncwd_alive=$state{cwd}\nheld_stands=$held_stands\nhold_alive=$state{hold}\n";',
        'close $rf;',
        'rename "$ENV{RDV}.tmp", $ENV{RDV} or die $!;',
    );
    my ( $pid, $rdv ) = _spawn_steward_child( 'stewardgate', $stage, $code );
    my $r = _child_results( $rdv, 90 );
    _reap($pid);
    ok( $r->{ready} && $r->{owner_ready},
        'steward gate premise: both victims ready and the owner registered both directories before dying' );
    ok( $r->{registered},
        'steward gate premise: both registry records stand under the dead owner, read through the steward validated reader before it starts' );
    ok( $r->{done},
        'steward gate: the real steward judged the dead owner and returned' );
    ok( $r->{cwd_gone},
        'steward gate: a dead owner directory whose only tie is a working directory is released by the steward' );
    ok( $r->{cwd_alive},
        'steward gate: the cwd-only process is left alive by the steward' );
    ok( $r->{held_stands},
        'steward gate guard: a descriptor-held directory is left standing, the suite living work in it' );
    ok( $r->{hold_alive},
        'steward gate guard: the descriptor holder is left alive by the steward' );
}

# Pin 15: a path lsof has to escape is still a held path
# (issue 587, CodeRabbit Minor on PR 569). lsof -F prints a
# newline in a name as the two characters \n, a carriage
# return as \r, a tab as \t and a literal backslash doubled -
# all four probed against real lsof, 18 Dec 2026, so the
# reviewer's "a literal backslash prints unchanged" is wrong
# and a fix mapping only newline and carriage return would
# still miss tab and backslash directories. The darwin scan
# compared lsof's escaped name against the raw path, so a
# holder under any such directory was omitted and the release
# removed the tree under a standing process; the registry
# encodes newline and carriage return, so these paths are
# reachable, not hypothetical. The contract is the Linux one
# on every leg: the holder is ended whatever the directory is
# called. The literal backslash-n directory stands beside the
# newline one as the collision guard: escaping that conflates
# the two names would end its holder when the newline tree is
# released, and that must not happen.
SKIP: {
    skip 'holder scan needs /proc or darwin lsof', 7
      if !$HAS_HOLDER_SCAN;
    my $stage = File::Spec->catdir( $SCRATCH, 'c15-stage' );
    my $code  = <<'CHILD';
use File::Path qw(make_path);
require Developer::Dashboard::GoRoutine;
make_path($ENV{STAGE});
my %names = (
    nl  => "dir\nname",
    cr  => "dir\rname",
    tab => "dir\tname",
    bsn => 'dir\nname',
);
my $sleeper = q{
    $SIG{TERM} = "IGNORE";
    my %names = ( nl => "dir\nname", cr => "dir\rname",
        tab => "dir\tname", bsn => 'dir\nname' );
    my $dir = "$ENV{STAGE}/" . $names{ $ENV{TAG} };
    open my $fh, "<", "$dir/held.txt" or die $!;
    open my $rf, ">", $ENV{READY} or die $!;
    print {$rf} "ready\n"; close $rf;
    my $end = time() + 90;
    while ( time() < $end ) { select undef, undef, undef, 0.1; }
};
my ( %victims, @pids );
END { kill "KILL", @pids if @pids; }
for my $tag ( sort keys %names ) {
    my $dir = "$ENV{STAGE}/" . $names{$tag};
    make_path($dir);
    open my $hf, ">", "$dir/held.txt" or die $!;
    print {$hf} "x"; close $hf;
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-e", $sleeper ],
        {   env => { %ENV, TAG => $tag, READY => "$ENV{STAGE}/$tag.ready" },
            stdout => "$ENV{STAGE}/$tag.out",
            stderr => "$ENV{STAGE}/$tag.err",
        } );
    $victims{$tag} = $pid;
    push @pids, $pid;
}
my $ready = 0;
for ( 1 .. 300 ) {
    $ready = ( grep { -e "$ENV{STAGE}/$_.ready" } keys %names ) == 4 ? 1 : 0;
    last if $ready;
    select undef, undef, undef, 0.1;
}
my $alive = sub {
    my ($pid) = @_;
    return 0 if !kill 0, $pid;
    if ( open my $sf, "<", "/proc/$pid/stat" ) {
        my $stat = <$sf>; close $sf;
        my $idx = rindex( $stat, ")" );
        my @f = split " ", substr( $stat, $idx + 1 );
        return ( $f[0] // "Z" ) ne "Z" ? 1 : 0;
    }
    my $st = qx(ps -o state= -p $pid 2>/dev/null);
    return defined $st && $st =~ /\S/ && $st !~ /Z/ ? 1 : 0;
};
my %r = ( ready => $ready );
Local::TempSteward::_release( "$ENV{STAGE}/" . $names{nl} );
$r{nl_alive}       = $alive->( $victims{nl} );
$r{bsn_bystander}  = $alive->( $victims{bsn} );
for my $tag (qw(cr tab bsn)) {
    Local::TempSteward::_release( "$ENV{STAGE}/" . $names{$tag} );
    $r{"${tag}_alive"} = $alive->( $victims{$tag} );
}
$r{trees_gone} = ( grep { -d "$ENV{STAGE}/" . $names{$_} } keys %names ) ? 0 : 1;
kill "KILL", @pids;
open my $rf, ">", "$ENV{RDV}.tmp" or die $!;
print {$rf} "$_=$r{$_}\n" for sort keys %r;
close $rf;
rename "$ENV{RDV}.tmp", $ENV{RDV} or die $!;
CHILD
    my ( $pid, $rdv ) = _spawn_steward_child( 'escapedpath', $stage, $code );
    my $r = _child_results( $rdv, 90 );
    _reap($pid);
    ok( $r->{ready},
        'escaped path premise: a TERM-resistant holder stands under each of the newline, carriage return, tab and literal backslash-n directories' );
    ok( defined $r->{nl_alive} && !$r->{nl_alive},
        'escaped path: the holder under a directory whose name carries a newline is ended by the release' );
    ok( $r->{bsn_bystander},
        'escaped path collision guard: releasing the newline tree leaves the literal backslash-n holder alive' );
    ok( defined $r->{cr_alive} && !$r->{cr_alive},
        'escaped path: the holder under a carriage return directory is ended' );
    ok( defined $r->{tab_alive} && !$r->{tab_alive},
        'escaped path: the holder under a tab directory is ended' );
    ok( defined $r->{bsn_alive} && !$r->{bsn_alive},
        'escaped path: the holder under a literal backslash directory is ended' );
    ok( $r->{trees_gone},
        'escaped path: every escaped-name tree is removed' );
}

done_testing;

__END__

=pod

=head1 NAME

t/1116-harness-temp-release.t - a killed harness run releases its temporary directories

=head1 PURPOSE

Pins issue 324: the harness helpers' temporary directories are
released when a run ends abnormally, a standing fixture child holds
no deleted space after its run ends, and a flooding fixture's log
consumes bounded space.

=head1 WHY IT EXISTS

The probe and platform helpers build their homes as File::Temp
directories whose CLEANUP runs only on a normal process exit. A run
that is killed or wedges leaks the whole directory; a child left
standing can hold a deleted log open, keeping the space consumed
invisibly on a small temporary filesystem. These pins stage real
harness processes, kill them the ways runs die, and assert the
release from the outside, so the leak has a regression net whatever
arrangement the harness adopts.

=head1 WHEN TO USE

Run this file when changing how the harness helpers create or
release temporary directories, how fixture children are spawned or
reaped, or how fixture logs are written or bounded.

=head1 HOW TO USE

Run it under prove from the repository root:

  prove -Ilib -Iblib/lib -Iblib/arch t/1116-harness-temp-release.t

Each cell spawns a child process that builds a home through
Local::WebSocketProbe exactly as the suites do, then ends that
process normally, by TERM, or by KILL, and reads the outcome from
the filesystem and /proc. The file removes any directory its red
runs leak, so a failing run leaves nothing behind either.

=head1 WHAT USES IT

The release metadata suite (t/15) requires the full POD heads this
file carries. Nothing in the product reads this file; the suites
that build homes through the probe (the websocket family) are its
neighbours and must run unchanged beside it.

=head1 EXAMPLES

Example: with the defect present, the TERMed child's home is still
standing ten seconds after its death and the pin fails on its
survival; with a signal-aware release, the directory is gone inside
the window and the pin passes.

=cut
