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
        next if !open my $fh, '<', "$dir/environ";
        local $/;
        my $env = <$fh>;
        close $fh;
        next if !defined $env;
        return $1 if $dir =~ m{/(\d+)\z} && $env =~ /\ASTEWARD_OWNER_PID=$owner\0|\0STEWARD_OWNER_PID=$owner\0/;
    }
    return undef;
}

# Cell 1 - the concurrent interleave. Suite A's setup child
# registers dirA and exits while suite A's holder stands in it
# and suite A's driver lives; suite B then registers twice.
# Both suites' directories and holders must survive.
{
    my $setup_a = join( "\n",
        'use File::Path qw(make_path);',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'Local::TempSteward::register($dir);',
        'my $holder = fork();',
        'if ( $holder == 0 ) {',
        '    open my $fh, ">>", "$dir/held.log" or exit 1;',
        '    print {$fh} "held by $$\n"; $fh->flush;',
        '    sleep 300;',
        '    exit 0;',
        '}',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'print {$rf} "holder=$holder\n";',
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
    ok( $ra->{dir} && -d $dir_a && $holder_a && _alive($holder_a),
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
{
    my $crash_a = join( "\n",
        'use File::Path qw(make_path);',
        'my $dir = "$ENV{SUITE_DIR}"; make_path($dir);',
        'Local::TempSteward::register($dir);',
        'my $holder = fork();',
        'if ( $holder == 0 ) {',
        '    open my $fh, ">>", "$dir/held.log" or exit 1;',
        '    print {$fh} "held by $$\n"; $fh->flush;',
        '    sleep 300;',
        '    exit 0;',
        '}',
        'open my $rf, ">", $ENV{RDV} or die $!;',
        'print {$rf} "dir=$dir\n";',
        'print {$rf} "holder=$holder\n";',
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
    ok( $rc->{dir} && -d $dir_ac && $holder_ac && _alive($holder_ac),
        'leftover: suite A first run stands with its holder before the crash' );
    my $steward = _wait_until( 10, sub { _steward_of($a1_pid) } )
      ? _steward_of($a1_pid) : undef;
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

done_testing;

__END__

=pod

=head1 NAME

t/1125-harness-temp-run-scope.t - one suite's registrations never reap another suite's directories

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
broken by it.

=head1 WHEN TO USE

Run this file when changing the temp steward's registry,
sweep, entry format or release in either copy, or how the
harness helpers register the directories they create.

=head1 HOW TO USE

Run it under prove from the repository root:

  prove -Ilib -Iblib/lib -Iblib/arch t/1125-harness-temp-run-scope.t

Each cell spawns real driver processes for two suites sharing
one registry under one TMPDIR, distinguished by the working
root each suite's runs share. The interleave cell's setup
child registers and exits while its suite's holder stands;
the leftover cell crashes a run together with its steward so
the sweep, not the steward, is the reaper under judgement.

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
