#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path remove_tree);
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

# Issue 381: the temp steward's registry is one per machine,
# shared by every run on the box, and every registration sweeps
# it: an entry whose registering process has exited is released
# on the spot, its holders ended and its tree removed. When two
# suites interleave on one box (proofs 662 and 663), a directory
# whose registering process was shorter-lived than the work it
# serves - a setup child that registered and exited while its
# suite's serve and holders stood - is reaped from under the
# live suite by the other suite's next registration. These pins
# hold the scoped behaviour: a registration reaps only its own
# suite's dead-registrant leftovers, and never another suite's.
#
# The staging contract: a suite is a process tree rooted at a
# driver that shares one working root (its checkout) with every
# run of that suite, past and future; the two suites staged here
# share one TMPDIR, and so one registry, exactly as the suites
# on the proof box do. The pins judge only the observable
# outcomes - survival across suites, reap within a suite - and
# no part of the mechanism that carries the suite identity.

plan skip_all => 'these pins stage POSIX process deaths'
  if $^O eq 'MSWin32';

my $SCRATCH = tempdir( CLEANUP => 1 );
my $STAGE   = File::Spec->catdir( $SCRATCH, 'shared' );
make_path($STAGE);
my $ROOT_A = File::Spec->catdir( $STAGE, 'suite-a' );
my $ROOT_B = File::Spec->catdir( $STAGE, 'suite-b' );
make_path( $ROOT_A, $ROOT_B );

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
    }
    return 1;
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

sub _reap {
    my ($pid) = @_;
    _wait_until( 10, sub { !_alive($pid) } );
    eval { Developer::Dashboard::GoRoutine::wait_process($pid) };
    return;
}

# Spawns one suite driver: a child process that runs the given
# snippet with the shared stage as its TMPDIR (one registry for
# both suites) and its suite root as its working directory (the
# identity its suite's runs share). Results land in the
# rendezvous file as name=value lines.
sub _spawn_driver {
    my ( $name, $root, $code ) = @_;
    my $rdv    = File::Spec->catfile( $SCRATCH, "$name.rdv" );
    my $stdout = File::Spec->catfile( $SCRATCH, "$name.out" );
    my $stderr = File::Spec->catfile( $SCRATCH, "$name.err" );
    my $pid    = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$Bin/lib", "-I$Bin/../lib", "-I$Bin/../blib/lib",
          "-I$Bin/../blib/arch", '-MLocal::TempSteward', '-e', $code ],
        {   cwd    => $root,
            env    => { %ENV, TMPDIR => $STAGE, RDV => $rdv },
            stdout => $stdout,
            stderr => $stderr,
        } );
    push @child_pids, $pid;
    return ( $pid, $rdv );
}

sub _driver_results {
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

# The steward process watching a given owner, found by the
# owner pid in its environment - the crashed-run staging kills
# owner and steward together, as a process-group kill does, so
# the sweep and not the steward is the reaper under judgement.
sub _steward_of {
    my ($owner) = @_;
    for my $dir ( glob('/proc/[0-9]*') ) {
        next if $dir !~ m{/(\d+)\z};
        my $pid = $1;
        next if !open my $fh, '<', "$dir/environ";
        local $/;
        my $env = <$fh>;
        close $fh;
        next if !defined $env;
        return $pid
          if $env =~ /\ASTEWARD_OWNER_PID=$owner(?:\0|\z)|\0STEWARD_OWNER_PID=$owner(?:\0|\z)/;
    }
    return undef;
}

# One crash-leftover sequence, staged for a given suite root
# and directory: a run registers and stands with its holder,
# owner and steward are killed together, and the suite's next
# run must reap the crashed run's directory and end its
# holder - the sweep, not the steward, is the reaper under
# judgement, exactly as cell 2 stages it.
sub _crash_leftover_leg {
    my ( $label, $name, $root, $dir ) = @_;
    my $crash = join( "\n",
        'use File::Path qw(make_path);',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'Local::TempSteward::register($dir);',
        'my $holder = fork();',
        'die "fork failed: $!" unless defined $holder;',
        'if ( $holder == 0 ) {',
        '    open my $fh, ">>", "$dir/held.log" or exit 1;',
        '    print {$fh} "held by $$\n"; $fh->flush;',
        '    open my $hf, ">", "$ENV{RDV}.ready" or exit 1;',
        '    print {$hf} "ready\n"; close $hf;',
        '    sleep 300;',
        '    exit 0;',
        '}',
        'my $ready = 0;',
        'for ( 1 .. 100 ) {',
        '    if ( -e "$ENV{RDV}.ready" ) { $ready = 1; last; }',
        '    select( undef, undef, undef, 0.1 );',
        '}',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'print {$rf} "holder=$holder\n";',
        'print {$rf} "holder_ready=$ready\n";',
        'close $rf;',
        'sleep 300;',
    );
    my ( $pid, $rdv );
    {
        local $ENV{SUITE_DIR} = $dir;
        ( $pid, $rdv ) = _spawn_driver( $name, $root, $crash );
    }
    my $r = _driver_results( $rdv, 30 );
    my $holder = $r->{holder};
    push @child_pids, $holder if $holder;
    push @leaked_dirs, $dir;
    ok( $r->{dir} && $r->{holder_ready} && -d $dir && $holder && _alive($holder),
        "$label: the first run stands with its holder before the crash" );
    my $steward;
    _wait_until( 10, sub { $steward = _steward_of($pid) } );
    ok( $steward,
        "$label: the crashed run steward is found before the crash is staged" );
    kill 'KILL', $pid;
    kill 'KILL', $steward if $steward;
    _reap($pid);
    ok( -d $dir && $holder && _alive($holder),
        "$label: the crashed run directory and holder stand until the next registration" );
    my $next = join( "\n",
        'use File::Path qw(make_path);',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'Local::TempSteward::register($dir);',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'close $rf;',
        'exit 0;',
    );
    my $next_dir = File::Spec->catdir( $STAGE, "$name-next" );
    my ( $n_pid, $n_rdv );
    {
        local $ENV{SUITE_DIR} = $next_dir;
        ( $n_pid, $n_rdv ) = _spawn_driver( "$name-next", $root, $next );
    }
    my $rn = _driver_results( $n_rdv, 30 );
    _reap($n_pid);
    push @leaked_dirs, $rn->{dir} if $rn->{dir};
    my $reaped = _wait_until( 10, sub { !-d $dir } );
    ok( $reaped, "$label: the next run reaps the crashed run directory" );
    ok( $holder && !_alive($holder),
        "$label: the next run ends the crashed run holder" );
    return;
}

# Cell 1 - the concurrent interleave. Suite A's setup child
# registers dirA and exits while suite A's holder stands in it
# and suite A's driver lives; suite B then registers twice.
# Both suites' directories and holders must survive.
SKIP: {
    skip 'the holder cases need /proc holder detection', 4 if !-d '/proc';
    my $setup_a = join( "\n",
        'use File::Path qw(make_path);',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'Local::TempSteward::register($dir);',
        'my $holder = fork();',
        'die "fork failed: $!" unless defined $holder;',
        'if ( $holder == 0 ) {',
        '    open my $fh, ">>", "$dir/held.log" or exit 1;',
        '    print {$fh} "held by $$\n"; $fh->flush;',
        '    open my $hf, ">", "$ENV{RDV}.ready" or exit 1;',
        '    print {$hf} "ready\n"; close $hf;',
        '    sleep 300;',
        '    exit 0;',
        '}',
        'my $ready = 0;',
        'for ( 1 .. 100 ) {',
        '    if ( -e "$ENV{RDV}.ready" ) { $ready = 1; last; }',
        '    select( undef, undef, undef, 0.1 );',
        '}',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'print {$rf} "holder=$holder\n";',
        'print {$rf} "holder_ready=$ready\n";',
        'close $rf;',
        'exit 0;',
    );
    my $dir_a = File::Spec->catdir( $STAGE, 'a-live' );
    my ( $setup_pid, $setup_rdv );
    {
        local $ENV{SUITE_DIR} = $dir_a;
        ( $setup_pid, $setup_rdv ) = _spawn_driver( 'a-setup', $ROOT_A, $setup_a );
    }
    my $ra = _driver_results( $setup_rdv, 30 );
    _reap($setup_pid);
    my $holder_a = $ra->{holder};
    push @child_pids, $holder_a if $holder_a;
    push @leaked_dirs, $dir_a;
    ok( $ra->{dir} && $ra->{holder_ready} && -d $dir_a && $holder_a && _alive($holder_a),
        'interleave: suite A stands - its setup child registered and exited, its holder holds the directory' );

    my $drive_b = join( "\n",
        'use File::Path qw(make_path);',
        'my $one = "$ENV{SUITE_DIR}/one"; make_path($one);',
        'Local::TempSteward::register($one);',
        'sleep 2;',
        'my $two = "$ENV{SUITE_DIR}/two"; make_path($two);',
        'Local::TempSteward::register($two);',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "one=$one\n";',
        'print {$rf} "two=$two\n";',
        'close $rf;',
        'sleep 300;',
    );
    my $dir_b = File::Spec->catdir( $STAGE, 'b-live' );
    my ( $b_pid, $b_rdv );
    {
        local $ENV{SUITE_DIR} = $dir_b;
        ( $b_pid, $b_rdv ) = _spawn_driver( 'b-drive', $ROOT_B, $drive_b );
    }
    my $rb = _driver_results( $b_rdv, 30 );
    push @leaked_dirs, $dir_b;
    ok( $rb->{one} && -d $dir_b,
        'interleave: suite B registered its own directories against the shared registry' );
    ok( -d $dir_a,
        'interleave: suite A directory survives suite B registrations' );
    ok( $holder_a && _alive($holder_a),
        'interleave: suite A holder survives suite B registrations' );
    kill 'KILL', $b_pid if $b_pid;
    _reap($b_pid);
    kill 'KILL', $holder_a if $holder_a && _alive($holder_a);
}

# Cell 2 - the same-suite leftover. Suite A's first run crashes
# (owner and steward killed together); its directory and holder
# stand until suite A's next run registers, and that
# registration reaps them.
SKIP: {
    skip 'the holder cases need /proc holder detection', 5 if !-d '/proc';
    my $crash_a = join( "\n",
        'use File::Path qw(make_path);',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'Local::TempSteward::register($dir);',
        'my $holder = fork();',
        'die "fork failed: $!" unless defined $holder;',
        'if ( $holder == 0 ) {',
        '    open my $fh, ">>", "$dir/held.log" or exit 1;',
        '    print {$fh} "held by $$\n"; $fh->flush;',
        '    open my $hf, ">", "$ENV{RDV}.ready" or exit 1;',
        '    print {$hf} "ready\n"; close $hf;',
        '    sleep 300;',
        '    exit 0;',
        '}',
        'my $ready = 0;',
        'for ( 1 .. 100 ) {',
        '    if ( -e "$ENV{RDV}.ready" ) { $ready = 1; last; }',
        '    select( undef, undef, undef, 0.1 );',
        '}',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'print {$rf} "holder=$holder\n";',
        'print {$rf} "holder_ready=$ready\n";',
        'close $rf;',
        'sleep 300;',
    );
    my $dir_ac = File::Spec->catdir( $STAGE, 'a-crashed' );
    my ( $a1_pid, $a1_rdv );
    {
        local $ENV{SUITE_DIR} = $dir_ac;
        ( $a1_pid, $a1_rdv ) = _spawn_driver( 'a-crash', $ROOT_A, $crash_a );
    }
    my $rc = _driver_results( $a1_rdv, 30 );
    my $holder_ac = $rc->{holder};
    push @child_pids, $holder_ac if $holder_ac;
    push @leaked_dirs, $dir_ac;
    ok( $rc->{dir} && $rc->{holder_ready} && -d $dir_ac && $holder_ac && _alive($holder_ac),
        'leftover: suite A first run stands with its holder before the crash' );
    my $steward;
    _wait_until( 10, sub { $steward = _steward_of($a1_pid) } );
    ok( $steward,
        'leftover: the crashed run steward is found before the crash is staged' );
    kill 'KILL', $a1_pid;
    kill 'KILL', $steward if $steward;
    _reap($a1_pid);
    ok( -d $dir_ac && $holder_ac && _alive($holder_ac),
        'leftover: the crashed run directory and holder stand until the next registration' );

    my $next_a = join( "\n",
        'use File::Path qw(make_path);',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'Local::TempSteward::register($dir);',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'close $rf;',
        'exit 0;',
    );
    my ( $a2_pid, $a2_rdv );
    {
        local $ENV{SUITE_DIR} = File::Spec->catdir( $STAGE, 'a-next' );
        ( $a2_pid, $a2_rdv ) = _spawn_driver( 'a-next', $ROOT_A, $next_a );
    }
    my $rn = _driver_results( $a2_rdv, 30 );
    _reap($a2_pid);
    push @leaked_dirs, $rn->{dir} if $rn->{dir};
    my $reaped = _wait_until( 10, sub { !-d $dir_ac } );
    ok( $reaped, 'leftover: suite A next run reaps the crashed run directory' );
    ok( $holder_ac && !_alive($holder_ac),
        'leftover: suite A next run ends the crashed run holder' );
}

# Cell 3 - the live-registrant guard, in run terms: a suite
# whose registering process still lives is never reaped by the
# other suite's registrations. Green before the fix and after.
{
    my $live_a = join( "\n",
        'use File::Path qw(make_path);',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'Local::TempSteward::register($dir);',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'close $rf;',
        'sleep 300;',
    );
    my $dir_la = File::Spec->catdir( $STAGE, 'a-held-live' );
    my ( $la_pid, $la_rdv );
    {
        local $ENV{SUITE_DIR} = $dir_la;
        ( $la_pid, $la_rdv ) = _spawn_driver( 'a-live', $ROOT_A, $live_a );
    }
    my $rl = _driver_results( $la_rdv, 30 );
    push @leaked_dirs, $dir_la;
    my $reg_b = join( "\n",
        'use File::Path qw(make_path);',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'Local::TempSteward::register($dir);',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'close $rf;',
        'exit 0;',
    );
    my ( $lb_pid, $lb_rdv );
    {
        local $ENV{SUITE_DIR} = File::Spec->catdir( $STAGE, 'b-guard' );
        ( $lb_pid, $lb_rdv ) = _spawn_driver( 'b-guard', $ROOT_B, $reg_b );
    }
    my $rg = _driver_results( $lb_rdv, 30 );
    _reap($lb_pid);
    push @leaked_dirs, $rg->{dir} if $rg->{dir};
    Time::HiRes::sleep(1);
    ok( $rl->{dir} && -d $dir_la && _alive($la_pid),
        'guard: a live registrant suite directory survives the other suite registration' );
    kill 'KILL', $la_pid if $la_pid;
    _reap($la_pid);
}

# Cell 4 - the unknown-scope registration. A registration
# whose caller has no scope to read - its working directory
# is gone, so no working root exists - must not release
# another suite's scoped entry, while an entry with no
# recorded scope keeps the standing behaviour and stays
# eligible to any sweep. The unscoped entry is staged first
# under a live owner, so no earlier sweep can take it; its
# owner is killed once the scoped entry stands, and the
# judged act is the unknown-scope registration that follows.
# A caller with a deleted working directory cannot complete
# a directory removal (the removal itself needs a working
# directory), so this cell judges the sweep's decision by
# the holders: a release that is attempted ends the holder
# before any removal, and a release that is correctly
# skipped leaves holder and directory standing together.
SKIP: {
    skip 'the holder cases need /proc holder detection', 6 if !-d '/proc';
    my $gone_head = join( "\n",
        'use File::Path qw(make_path);',
        'use Cwd ();',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'my $doom = "$ENV{DOOM}"; make_path($doom);',
        'chdir $doom or die $!;',
        'rmdir $doom or die $!;',
        'my $cwd = Cwd::getcwd();',
    );
    my $g1 = join( "\n",
        $gone_head,
        'Local::TempSteward::register($dir);',
        'my $holder = fork();',
        'die "fork failed: $!" unless defined $holder;',
        'if ( $holder == 0 ) {',
        '    open my $fh, ">>", "$dir/held.log" or exit 1;',
        '    print {$fh} "held by $$\n"; $fh->flush;',
        '    open my $hf, ">", "$ENV{RDV}.ready" or exit 1;',
        '    print {$hf} "ready\n"; close $hf;',
        '    sleep 300;',
        '    exit 0;',
        '}',
        'my $ready = 0;',
        'for ( 1 .. 100 ) {',
        '    if ( -e "$ENV{RDV}.ready" ) { $ready = 1; last; }',
        '    select( undef, undef, undef, 0.1 );',
        '}',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'print {$rf} "holder=$holder\n";',
        'print {$rf} "holder_ready=$ready\n";',
        'print {$rf} "cwd_gone=" . ( defined $cwd ? 0 : 1 ) . "\n";',
        'close $rf;',
        'sleep 300;',
    );
    my $dir_u = File::Spec->catdir( $STAGE, 'u-unscoped' );
    my ( $g1_pid, $g1_rdv );
    {
        local $ENV{SUITE_DIR} = $dir_u;
        local $ENV{DOOM} = File::Spec->catdir( $ROOT_B, 'doomed-g1' );
        ( $g1_pid, $g1_rdv ) = _spawn_driver( 'g1-unscoped', $ROOT_B, $g1 );
    }
    my $ru = _driver_results( $g1_rdv, 30 );
    my $holder_u = $ru->{holder};
    push @child_pids, $holder_u if $holder_u;
    push @leaked_dirs, $dir_u;
    ok( $ru->{cwd_gone} && $ru->{holder_ready} && -d $dir_u && $holder_u && _alive($holder_u),
        'unknown scope: the unscoped entry stands under its live owner, registered with its working directory gone' );

    my $setup_s = join( "\n",
        'use File::Path qw(make_path);',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'Local::TempSteward::register($dir);',
        'my $holder = fork();',
        'die "fork failed: $!" unless defined $holder;',
        'if ( $holder == 0 ) {',
        '    open my $fh, ">>", "$dir/held.log" or exit 1;',
        '    print {$fh} "held by $$\n"; $fh->flush;',
        '    open my $hf, ">", "$ENV{RDV}.ready" or exit 1;',
        '    print {$hf} "ready\n"; close $hf;',
        '    sleep 300;',
        '    exit 0;',
        '}',
        'my $ready = 0;',
        'for ( 1 .. 100 ) {',
        '    if ( -e "$ENV{RDV}.ready" ) { $ready = 1; last; }',
        '    select( undef, undef, undef, 0.1 );',
        '}',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'print {$rf} "holder=$holder\n";',
        'print {$rf} "holder_ready=$ready\n";',
        'close $rf;',
        'exit 0;',
    );
    my $dir_s = File::Spec->catdir( $STAGE, 'a-scoped' );
    my ( $s_pid, $s_rdv );
    {
        local $ENV{SUITE_DIR} = $dir_s;
        ( $s_pid, $s_rdv ) = _spawn_driver( 'a-scoped', $ROOT_A, $setup_s );
    }
    my $rs = _driver_results( $s_rdv, 30 );
    _reap($s_pid);
    my $holder_s = $rs->{holder};
    push @child_pids, $holder_s if $holder_s;
    push @leaked_dirs, $dir_s;
    ok( $rs->{dir} && $rs->{holder_ready} && -d $dir_s && $holder_s && _alive($holder_s),
        'unknown scope: suite A scoped entry stands, its setup child exited, its holder holds the directory' );

    kill 'KILL', $g1_pid if $g1_pid;
    _reap($g1_pid);

    my $g2 = join( "\n",
        $gone_head,
        'Local::TempSteward::register($dir);',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'print {$rf} "cwd_gone=" . ( defined $cwd ? 0 : 1 ) . "\n";',
        'close $rf;',
        'exit 0;',
    );
    my $dir_g2 = File::Spec->catdir( $STAGE, 'g2-own' );
    my ( $g2_pid, $g2_rdv );
    {
        local $ENV{SUITE_DIR} = $dir_g2;
        local $ENV{DOOM} = File::Spec->catdir( $ROOT_B, 'doomed-g2' );
        ( $g2_pid, $g2_rdv ) = _spawn_driver( 'g2-unscoped', $ROOT_B, $g2 );
    }
    my $rg2 = _driver_results( $g2_rdv, 30 );
    _reap($g2_pid);
    push @leaked_dirs, $dir_g2;
    ok( $rg2->{cwd_gone},
        'unknown scope: the judged registration is made with its working directory gone' );
    ok( -d $dir_s,
        'unknown scope: the scoped entry of the other suite survives the unknown-scope registration' );
    ok( $holder_s && _alive($holder_s),
        'unknown scope: the scoped entry holder survives the unknown-scope registration' );
    my $u_released = _wait_until( 10, sub { $holder_u && !_alive($holder_u) } );
    ok( $u_released,
        'unknown scope: the unscoped entry stays eligible - the same registration ends its holder' );
    kill 'KILL', $holder_s if $holder_s && _alive($holder_s);
    kill 'KILL', $holder_u if $holder_u && _alive($holder_u);
}

# Cell 5 - the line-safe entry. The registry entry is a
# line-based record, so a value carrying a literal newline
# must survive the round trip whole: a suite whose working
# root contains a newline records its scope across two
# lines and reads back only the first, so its own next run
# computes a scope the recorded entry does not match and
# skips its own leftover; and a registered directory whose
# own path contains a newline is recorded truncated, so a
# release aims at the fragment and the real directory and
# its holder stand. Both legs stage the crash-leftover
# sequence of cell 2 and judge the reap.
SKIP: {
    skip 'the holder cases need /proc holder detection', 10 if !-d '/proc';
    my $root_n = File::Spec->catdir( $STAGE, "suite\nnl" );
    make_path($root_n);
    _crash_leftover_leg( 'newline root', 'nlroot', $root_n,
        File::Spec->catdir( $root_n, 'nl-dir' ) );
    _crash_leftover_leg( 'newline path', 'nlpath', $ROOT_A,
        File::Spec->catdir( $STAGE, "a\npath" ) );
}

# Cell 6 - a legacy entry. Entries written before the
# line-safe format stand in the registry in the raw form:
# the path unencoded and no scope line. A reader that
# decodes every value reads a legacy path carrying a %HH
# sequence as a different directory, so a dead owner's
# sweep can release that other directory, or drop the
# entry and lose the real one. The cell stages a legacy
# entry whose path carries %20, with the directory at the
# decoded path standing by as an innocent bystander.
SKIP: {
    skip 'the holder cases need /proc holder detection', 6 if !-d '/proc';
    require Digest::MD5;
    my $dir_l = File::Spec->catdir( $STAGE, 'legacy%20dir' );
    my $dir_d = File::Spec->catdir( $STAGE, 'legacy dir' );
    make_path($dir_d);
    push @leaked_dirs, $dir_l, $dir_d;
    my $legacy = join( "\n",
        'use File::Path qw(make_path);',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'Local::TempSteward::register($dir);',
        'my $holder = fork();',
        'die "fork failed: $!" unless defined $holder;',
        'if ( $holder == 0 ) {',
        '    open my $fh, ">>", "$dir/held.log" or exit 1;',
        '    print {$fh} "held by $$\n"; $fh->flush;',
        '    open my $hf, ">", "$ENV{RDV}.ready" or exit 1;',
        '    print {$hf} "ready\n"; close $hf;',
        '    sleep 300;',
        '    exit 0;',
        '}',
        'my $ready = 0;',
        'for ( 1 .. 100 ) {',
        '    if ( -e "$ENV{RDV}.ready" ) { $ready = 1; last; }',
        '    select( undef, undef, undef, 0.1 );',
        '}',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'print {$rf} "holder=$holder\n";',
        'print {$rf} "holder_ready=$ready\n";',
        'close $rf;',
        'exit 0;',
    );
    my ( $l_pid, $l_rdv );
    {
        local $ENV{SUITE_DIR} = $dir_l;
        ( $l_pid, $l_rdv ) = _spawn_driver( 'legacy', $ROOT_B, $legacy );
    }
    my $rl = _driver_results( $l_rdv, 30 );
    my $holder_l = $rl->{holder};
    push @child_pids, $holder_l if $holder_l;
    ok( $rl->{dir} && $rl->{holder_ready} && -d $dir_l && $holder_l
          && _alive($holder_l),
        'legacy: the entry stands registered with its holder before the crash' );
    my $steward_l;
    _wait_until( 10, sub { $steward_l = _steward_of($l_pid) } );
    ok( $steward_l,
        'legacy: the registering run steward is found before the crash is staged' );
    kill 'KILL', $l_pid;
    kill 'KILL', $steward_l if $steward_l;
    _reap($l_pid);
    my $entry_file = File::Spec->catfile(
        File::Spec->catdir( $STAGE, 'dd-harness-temp-registry' ),
        'e-' . Digest::MD5::md5_hex($dir_l) . "-$l_pid" );
    my $legacy_form = 0;
    if ( open my $efh, '<', $entry_file ) {
        local $/;
        my $content = <$efh> // '';
        close $efh;
        my ($pid_line)   = $content =~ /^(pid=.*)$/m;
        my ($start_line) = $content =~ /^(starttime=.*)$/m;
        if ( $pid_line && open my $ofh, '>', $entry_file ) {
            print {$ofh} "path=$dir_l\n";
            print {$ofh} "$pid_line\n";
            print {$ofh} "$start_line\n" if $start_line;
            close $ofh;
            $legacy_form = 1;
        }
    }
    ok( $legacy_form, 'legacy: the entry is rewritten in the raw pre-format form' );
    my $register_b6 = join( "\n",
        'use File::Path qw(make_path);',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'Local::TempSteward::register($dir);',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'close $rf;',
        'exit 0;',
    );
    my $dir_b6 = File::Spec->catdir( $STAGE, 'b6-next' );
    my ( $s_pid, $s_rdv );
    {
        local $ENV{SUITE_DIR} = $dir_b6;
        ( $s_pid, $s_rdv ) = _spawn_driver( 'b6-next', $ROOT_B, $register_b6 );
    }
    my $rs = _driver_results( $s_rdv, 30 );
    _reap($s_pid);
    push @leaked_dirs, $rs->{dir} if $rs->{dir};
    ok( -d $dir_d,
        'legacy: the sweep leaves the directory at the decoded path standing' );
    my $reaped_l = _wait_until( 10, sub { !-d $dir_l } );
    ok( $reaped_l, 'legacy: the sweep reaps the legacy entry directory itself' );
    ok( $holder_l && !_alive($holder_l),
        'legacy: the sweep ends the legacy entry holder' );
    kill 'KILL', $holder_l if $holder_l && _alive($holder_l);
}

done_testing;

__END__

=pod

=head1 NAME

t/1130-harness-temp-run-scope.t - one suite's registrations never reap another suite's directories

=head1 PURPOSE

Pins issue 381: the temp steward's machine-shared registry is
swept by every registration, and the sweep must be scoped per
suite - a registration reaps only its own suite's
dead-registrant leftovers, never another suite's directories or
holders, however short-lived their registering process was.

=head1 WHY IT EXISTS

The registry is one per machine, shared by every run on the
box, in both copies of the steward. When two suites interleave
on one box, a directory whose registering process has exited
while its suite's work still stands in it is released by the
next registration anywhere - holders killed, tree removed -
which ate a live suite's files while proofs 662 and 663
interleaved. These pins stage that interleave and the
same-suite leftover case beside it, so the scoping has a
regression net and the standing leftover behaviour is not
broken by it. They also stage the caller with no scope to
read - a registration made with its working directory gone -
which must leave other suites' scoped entries standing
while unscoped entries stay eligible to any sweep, and the
entry record's own line safety: a working root or a
registered path carrying a literal newline must round-trip
whole, or the suite's own next run cannot reap its
leftover. They also stage an entry in the raw pre-format
form, whose path a decoding reader must not mistake for
another directory.

=head1 WHEN TO USE

Run this file when changing the temp steward's registry,
sweep, entry format or release in either copy, or how the
harness helpers register the directories they create.

=head1 HOW TO USE

Run it under prove from the repository root:

  prove -Ilib -Iblib/lib -Iblib/arch t/1130-harness-temp-run-scope.t

Each cell spawns real driver processes for two suites sharing
one registry under one TMPDIR, distinguished by the working
root each suite's runs share. The interleave cell's setup
child registers and exits while its suite's holder stands;
the leftover cell crashes a run together with its steward so
the sweep, not the steward, is the reaper under judgement.
The holder cells read holders through /proc and skip where
that detection is unavailable.

=head1 WHAT USES IT

The release metadata suite (t/15) requires the full POD heads
this file carries. Its neighbour t/1116 pins the steward's
standing release behaviour, which this file does not restage.

=head1 EXAMPLES

Example: with the defect present, suite B's first registration
removes suite A's directory and kills its holder, and the
interleave cell fails on their survival; with per-suite
scoping, both stand, and the same-suite leftover cell still
passes because suite A's own next run reaps its crashed run.

=cut
