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
# loses - rather than growing one-for-one with what the child
# writes. The normal exit path is pinned as a guard: it already
# cleans up today, and nothing any test asserts may change.

plan skip_all => 'these pins stage POSIX process deaths'
  if $^O eq 'MSWin32';

my $SCRATCH = tempdir( CLEANUP => 1 );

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
            env    => { RDV => $rdv, %ENV },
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
    ok( !$held,
        'standing: no process holds a deleted file under the released home' );
    push @leaked_dirs, $home if $home && -d $home;
}

# Pin 4: a flooding fixture's log consumes bounded space.
{
    my $count = File::Spec->catfile( $SCRATCH, 'flood.count' );
    local $ENV{FLOOD_COUNT} = $count;
    my $snippet = join( "\n",
        'my $grand = fork();',
        'if ( $grand == 0 ) {',
        '    open my $lf, ">", "$home/flood.log" or exit 1;',
        '    my $chunk = "x" x ( 1024 * 1024 );',
        '    my $done = 0;',
        '    while ( $done < 64 ) {',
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
        return $attempted >= 64;
    } );
    ok( $attempted >= 64,
        'flood: the flooding child attempted at least 64 MB of log' );
    my @fst = ( $home && -f "$home/flood.log" ) ? stat "$home/flood.log" : ();
    my $stored = @fst ? ( ( $fst[12] || 0 ) * 512 ) : 0;
    $stored = $fst[7] if @fst && $stored == 0 && $fst[7] > ( $attempted * 1024 * 1024 ) / 2;
    ok( $stored < ( $attempted * 1024 * 1024 ) / 2,
        'flood: the stored log consumes bounded space well under the attempted volume' );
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
