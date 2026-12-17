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

use Cwd qw(getcwd);
use Developer::Dashboard::Collector ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::FileRegistry ();
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::PathRegistry ();
use Developer::Dashboard::Platform ();
use Local::TempSteward ();

# Issue 547, the Windows hang cause: a circular wait in the
# harness temp steward, not the bridge.
#
# Local::TempSteward::_owner_alive judges its owner by
# kill(0, pid) alone off /proc. On Windows that is existence,
# not life: GoRoutine::spawn keeps one handle open per child
# until wait_process collects it, so an exited owner's
# process object stands for as long as anyone holds that
# handle, and kill(0) reads it alive. The steward therefore
# never sees its owner die, never releases, never exits -
# and a harness waiting on the steward, or on output pipes
# the steward inherited, waits for a process waiting on it.
# Circular, bounded by nothing, and exactly the shape the
# 547 Windows leg hung in.
#
# The contracted discipline is the one this tree already
# carries twice - Local::DockerGuard::_pid_alive_windows and
# ProcessSupervision's Windows check: OpenProcess for
# QUERY_LIMITED_INFORMATION on the exact pid, GetProcessId
# required to return that pid and no other, and
# GetExitCodeProcess required to answer STILL_ACTIVE (259).
# Existence of a process object is never life. These pins
# judge the outcome, not the imports: an owner that exited
# while its handle is held reads dead, the steward exits and
# releases inside a bound, and a live process this uid may
# not signal still reads alive.
#
# Honesty limits, named: a recycled pid is not stageable on
# demand, so the exact-pid half is judged by the System
# process (pid 4, which kill(0) cannot open at all) and by
# the held exited owner; the GetProcessId equality itself
# belongs to the hostile read. POSIX keeps its standing
# road - kill(0) plus the /proc start time - and the controls
# below hold it. The product's own handle list is a separate
# ticket and is not pinned here.
#
# Nothing here waits unbounded: every poll has a deadline, a
# steward still standing at its deadline is killed by name,
# and a red is a cell, never a hung suite.

my $SCRATCH = tempdir( CLEANUP => 1 );
my @children;

sub _wait_until {
    my ( $seconds, $cond ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        return 1 if $cond->();
        Time::HiRes::sleep(0.1);
    }
    return $cond->() ? 1 : 0;
}

sub _touch {
    my ($file) = @_;
    open my $fh, '>', $file or die "write $file: $!";
    print {$fh} "1\n";
    close $fh;
}

# An owner that stands until released, then exits with a
# named code. Spawned through GoRoutine, so on Windows this
# process holds its handle until wait_process - the held
# process object is the staging, not an accident of it.
sub _spawn_owner {
    my ($name) = @_;
    my $ready   = File::Spec->catfile( $SCRATCH, "$name.ready" );
    my $release = File::Spec->catfile( $SCRATCH, "$name.release" );
    my $code    = join( "\n",
        'open my $fh, ">", $ENV{READY} or die $!;',
        'print {$fh} "$$\n"; close $fh;',
        'my $end = time() + 90;',
        'while ( !-f $ENV{RELEASE} && time() < $end ) { select undef, undef, undef, 0.1 }',
        'exit 7;',
    );
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', $code ],
        {   env    => { %ENV, READY => $ready, RELEASE => $release },
            stdout => File::Spec->catfile( $SCRATCH, "$name.out" ),
            stderr => File::Spec->catfile( $SCRATCH, "$name.err" ),
        } );
    push @children, $pid;
    _wait_until( 15, sub { -f $ready } );
    return ( $pid, $release );
}

sub _collect {
    my ($pid) = @_;
    return if !$pid;

    # Off the cleanup list first: a collected pid left standing
    # there can be reused by the system before the final sweep,
    # and the sweep would kill a stranger.
    @children = grep { $_ != $pid } @children;
    if ( !Developer::Dashboard::GoRoutine::process_exited($pid) ) {
        eval { Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' ) };
        _wait_until( 10, sub { Developer::Dashboard::GoRoutine::process_exited($pid) } );
    }

    # A blocking wait only on a confirmed exit: past the
    # deadline wait_process is an infinite Windows wait or a
    # blocking waitpid, and eval imposes no bound - the very
    # hang this file pins, in its own teardown.
    if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) {
        eval { Developer::Dashboard::GoRoutine::wait_process($pid) };
    }
    else {
        diag "cleanup: pid $pid still stands past its bound, left unwaited";
    }
    return;
}

# A steward of our own staging: isolated registry under the
# stage, one entry owned by the named owner, steward_main in
# its own process reading that owner from its environment,
# exactly as _ensure_steward launches it.
sub _spawn_steward {
    my ( $name, $owner_pid, $extra_inc ) = @_;
    my $stage = File::Spec->catdir( $SCRATCH, $name );
    my $dir   = File::Spec->catdir( $stage, 'owned-home' );
    my $root  = File::Spec->catdir( $stage, 'dd-harness-temp-registry' );
    make_path($dir);
    make_path($root);
    _touch( File::Spec->catfile( $dir, 'standing.txt' ) );
    open my $fh, '>', File::Spec->catfile( $root, "e-issue547-$owner_pid" )
      or die $!;
    print {$fh} "format=percent-1\n";
    print {$fh} 'path=' . Local::TempSteward::_encode_entry_value($dir) . "\n";
    print {$fh} "pid=$owner_pid\n";
    close $fh;
    # An extra include directory stands FIRST, before every
    # tree path and before PERL5LIB (-I precedes it in @INC):
    # the blind staging is a Win32/API.pm stub there, and a
    # stub behind the real module stages nothing.
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, ( defined $extra_inc ? "-I$extra_inc" : () ),
          "-I$Bin/lib", "-I$Bin/../lib", "-I$Bin/../blib/lib",
          "-I$Bin/../blib/arch", '-MLocal::TempSteward', '-e',
          'Local::TempSteward::steward_main()' ],
        {   env => {
                %ENV,
                TMPDIR                   => $stage,
                TMP                      => $stage,
                TEMP                     => $stage,
                DD_HARNESS_STEWARD_CHILD => 1,
                STEWARD_OWNER_PID        => $owner_pid,
                STEWARD_OWNER_STARTTIME  => '',
            },
            stdout => File::Spec->catfile( $SCRATCH, "$name-steward.out" ),
            stderr => File::Spec->catfile( $SCRATCH, "$name-steward.err" ),
        } );
    push @children, $pid;
    return ( $pid, $dir );
}

# Controls, every leg: the living read alive, the collected
# dead read dead, and a steward whose owner is gone outright
# releases and exits.
ok( Local::TempSteward::_owner_alive( $$, undef ),
    'control: this living process reads alive' );
{
    my ( $pid, $release ) = _spawn_owner('collected');
    _touch($release);
    _wait_until( 15, sub { Developer::Dashboard::GoRoutine::process_exited($pid) } );
    _collect($pid);
    ok( !Local::TempSteward::_owner_alive( $pid, undef ),
        'control: an exited and collected owner reads dead' );

    my ( $steward, $dir ) = _spawn_steward( 'gone', $pid );
    ok( _wait_until( 15, sub { Developer::Dashboard::GoRoutine::process_exited($steward) } ),
        'control: the steward of a gone owner exits inside a bound' );
    ok( !-d $dir, 'control: and its registered directory is released' );
    _collect($steward);
}

# The blind watch at its seam, every leg: the Windows check
# is reachable directly, and with Win32::API staged absent
# it must refuse loudly, never answer alive in silence -
# that silent alive is the indefinite poll and the retained
# directories. In a child, so the cached import failure
# never touches this process's own watch.
{
    my $blind = File::Spec->catdir( $SCRATCH, 'blind-lib', 'Win32' );
    make_path($blind);
    open my $sf, '>', File::Spec->catfile( $blind, 'API.pm' ) or die $!;
    print {$sf} "die \"Win32::API staged unavailable for issue 547\\n\";\n";
    close $sf;
    my $out_file = File::Spec->catfile( $SCRATCH, 'blind-probe.out' );
    my $err_file = File::Spec->catfile( $SCRATCH, 'blind-probe.err' );
    my $probe = Developer::Dashboard::GoRoutine::spawn(
        [   $^X, '-I' . File::Spec->catdir( $SCRATCH, 'blind-lib' ),
            "-I$Bin/lib", '-MLocal::TempSteward', '-e',
            'print Local::TempSteward::_owner_alive_windows($$) ? "ALIVE\n" : "DEAD\n"' ],
        { env => {%ENV}, stdout => $out_file, stderr => $err_file } );
    push @children, $probe;
    _wait_until( 15, sub { Developer::Dashboard::GoRoutine::process_exited($probe) } );
    _collect($probe);
    my ( $out, $err ) = ( '', '' );
    if ( open my $of, '<', $out_file ) { local $/; $out = <$of> // ''; close $of }
    if ( open my $ef, '<', $err_file ) { local $/; $err = <$ef> // ''; close $ef }
    ok( $out !~ /ALIVE|DEAD/,
        'issue 547: the blind watch answers neither alive nor dead in silence' );
    like( $err, qr/Win32::API|owner watch|cannot[^\n]*judge/i,
        'issue 547: it refuses loudly, naming the missing query' );
}

SKIP: {
    skip 'the held-handle owner watch is the Windows road; POSIX controls stand above', 10
      if $^O ne 'MSWin32';

    # Exact pid, unsignallable: kill(0) cannot open the System
    # process at all, so existence-by-signal reads the most
    # certainly living process on the box as dead - exactly
    # backwards, and the reason the check is OpenProcess with
    # QUERY_LIMITED_INFORMATION, GetProcessId equality and
    # STILL_ACTIVE, never a signal.
    ok( Local::TempSteward::_owner_alive( 4, undef ),
        'issue 547: the System process reads alive - the watch opens the exact pid, it does not signal it' );

    # Confirmed absence is the other half (CodeRabbit,
    # PR 557): only a pid that does not stand may read dead
    # through a failed OpenProcess, never a live owner the
    # watch merely may not open - the System cell above is
    # that guard, this cell is that the guard must not
    # swallow a real death. Freshly exited and collected,
    # so its process object is truly gone, handle and all.
    {
        my ( $gone, $gone_release ) = _spawn_owner('missing');
        _touch($gone_release);
        _wait_until( 15, sub { Developer::Dashboard::GoRoutine::process_exited($gone) } );
        _collect($gone);
        ok( !Local::TempSteward::_owner_alive( $gone, undef ),
            'issue 547: a pid that does not stand reads dead - confirmed absence, never kept alive by the guard' );
    }

    my ( $pid, $release ) = _spawn_owner('held');
    ok( Local::TempSteward::_owner_alive( $pid, undef ),
        'premise: the held owner stands living' );
    my ( $steward, $dir ) = _spawn_steward( 'held', $pid );

    _touch($release);
    ok( _wait_until( 15, sub { Developer::Dashboard::GoRoutine::process_exited($pid) } ),
        'premise: the owner exited, its handle still held by this process, nothing collected' );

    # The circular wait itself, judged at the seam and then
    # whole: the process object stands, the owner does not.
    ok( _wait_until( 10, sub { !Local::TempSteward::_owner_alive( $pid, undef ) } ),
        'issue 547: an exited owner whose handle is held reads dead - STILL_ACTIVE, never existence' );
    ok( _wait_until( 15, sub { Developer::Dashboard::GoRoutine::process_exited($steward) } ),
        'issue 547: the steward exits inside a bound while the handle is still held - no circular wait' );
    ok( !-d $dir,
        'issue 547: and the registered directory is released, not held by a dead owner' );

    # Only now is anything collected: every cell above stood
    # with the handle held, which is the whole point.
    _collect($steward);
    _collect($pid);

    # A blind steward (CodeRabbit Major, PR 557): Win32::API
    # unavailable, staged by a stub first in the steward's
    # path that dies on require, exactly an absent module.
    # The contract is a loud refusal, never a fallback: a
    # kill(0) fallback reads a held exited owner alive for
    # ever, which is the hang this file exists for, and
    # answering alive for ever polls indefinitely and
    # retains every directory. So a steward that cannot
    # judge its owner exits inside a bound, names the
    # missing query, and guesses no death - the living
    # owner's directory stands.
    {
        my $blind = File::Spec->catdir( $SCRATCH, 'blind-lib', 'Win32' );
        make_path($blind);
        open my $sf, '>', File::Spec->catfile( $blind, 'API.pm' ) or die $!;
        print {$sf} "die \"Win32::API staged unavailable for issue 547\\n\";\n";
        close $sf;
        my ( $living, $living_release ) = _spawn_owner('blind');
        my ( $blind_steward, $blind_dir ) = _spawn_steward( 'blind', $living,
            File::Spec->catdir( $SCRATCH, 'blind-lib' ) );
        ok( _wait_until( 15,
                sub { Developer::Dashboard::GoRoutine::process_exited($blind_steward) } ),
            'issue 547: a steward without the Win32 query exits inside a bound, never polls blind for ever' );
        my $log = '';
        for my $file ( File::Spec->catfile( $SCRATCH, 'blind-steward.err' ),
            File::Spec->catfile( $SCRATCH, 'blind-steward.out' ) )
        {
            if ( open my $lf, '<', $file ) { local $/; $log .= <$lf> // ''; close $lf }
        }
        like( $log, qr/Win32::API|owner watch|cannot[^\n]*judge/i,
            'issue 547: and its refusal is loud, naming the missing query' );
        ok( -d $blind_dir,
            'issue 547: and no death is guessed - the living owner directory stands' );
        _collect($blind_steward);
        _touch($living_release);
        _collect($living);
    }
}


# The other Windows teardown this branch's proof met
# (proof 1085, t/1059): every cell green, the plan printed,
# then exit 255 with no death line. _terminate_loop_workers
# runs taskkill through capture { system @taskkill } with no
# local $? and reads neither status nor output, so a tree
# kill that fails on any process in the subtree - the
# ordinary case for a churning collector, even when the
# target died - leaves its 255 in the caller's $?. In an END
# teardown Test::Builder then reads that as the file's own
# exit. This is the tree's DD-585 lesson in the one stop
# that escaped it; every sibling kill already carries the
# guard, and the t/159 sweep never saw this one because its
# setter regex requires a parenthesis after system.
#
# Staged, not raced: a fake taskkill first on PATH that
# records its arguments and exits 255 without killing,
# exactly the failing tree kill, and a real worker that
# ignores TERM where TERM is a signal, so on POSIX both
# taskkill sites (tree kill and escalation) stand in the
# road. Off Windows the Windows road runs under the
# standing $OS_NAME simulation, so the cell reds on every
# leg today, not only the leg that happened to fire it; on
# real Windows the fake is a batch file, as t/09 stages it.
# The contract: a stop never decides its caller's exit
# status - $? stands exactly as the caller left it, not
# merely reset to zero - and the worker is still stopped.
{
    my $home = File::Spec->catdir( $SCRATCH, 'stop-status-home' );
    make_path($home);
    my $cwd = getcwd();
    local $ENV{HOME} = $home;
    chdir $home or die "chdir $home: $!";
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $home,
        workspace_roots => [ File::Spec->catdir( $home, 'projects' ) ],
    );
    my $runner = Developer::Dashboard::CollectorRunner->new(
        collectors => Developer::Dashboard::Collector->new( paths => $paths ),
        files      => Developer::Dashboard::FileRegistry->new( paths => $paths ),
        paths      => $paths,
    );

    my $real_windows = $^O eq 'MSWin32';
    my $fake_bin     = File::Spec->catdir( $home, 'fake-windows-bin' );
    make_path($fake_bin);
    my $args_file = File::Spec->catfile( $home, 'taskkill.args' );
    my $taskkill  = File::Spec->catfile( $fake_bin,
        $real_windows ? 'taskkill.bat' : 'taskkill' );
    open my $tfh, '>', $taskkill or die "write $taskkill: $!";
    if ($real_windows) {
        print {$tfh} "\@echo off\r\n";
        print {$tfh} 'echo %* >> "' . $args_file . "\"\r\n";
        print {$tfh} "exit /b 255\r\n";
    }
    else {
        print {$tfh} "#!/bin/sh\n";
        print {$tfh} "printf '%s\\n' \"\$*\" >> \"$args_file\"\n";
        print {$tfh} "exit 255\n";
    }
    close $tfh;
    chmod 0755, $taskkill;

    # A worker standing until killed, its TERM handler in
    # place before the stop begins, so the staging never
    # depends on which signal lands first.
    my $spawn_worker = sub {
        my ($name) = @_;
        my $ready = File::Spec->catfile( $home, "$name.ready" );
        my $code  = join( "\n",
            '$SIG{TERM} = "IGNORE";',
            'open my $fh, ">", $ENV{READY} or die $!;',
            'print {$fh} "$$\n"; close $fh;',
            'select undef, undef, undef, 90;',
        );
        my $pid = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', $code ],
            {   env    => { %ENV, READY => $ready },
                stdout => File::Spec->catfile( $home, "$name.out" ),
                stderr => File::Spec->catfile( $home, "$name.err" ),
            } );
        push @children, $pid;
        _wait_until( 15, sub { -f $ready } );
        return $pid;
    };

    my $worker = $spawn_worker->('windows-road');
    my $after;
    {
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        local $ENV{PATH} =
          join( $real_windows ? ';' : ':', $fake_bin, ( $ENV{PATH} // '' ) );
        $? = 7 << 8;
        $runner->_terminate_loop_workers( { $worker => 1 } );
        $after = $?;
    }

    # The poison is judged by the cell below, then cleared:
    # left standing it would decide this file's own exit,
    # which is the defect itself, not evidence for it.
    $? = 0;
    my $taskkill_args = '';
    if ( open my $afh, '<', $args_file ) {
        local $/;
        $taskkill_args = <$afh> // '';
        close $afh;
    }
    like( $taskkill_args, qr{/PID \Q$worker\E /T /F},
        'premise: the staged failing taskkill ran, naming the worker tree' );
    ok( _wait_until( 10,
            sub { Developer::Dashboard::GoRoutine::process_exited($worker) } ),
        'issue 547: the worker is still stopped when the tree kill fails' );
    is( $after, 7 << 8,
        'issue 547: a stop never decides its caller exit status - $? stands exactly as left, taskkill 255 and all' );
    _collect($worker);

    SKIP: {
        skip 'the POSIX stop road is judged on a real POSIX leg', 2
          if $real_windows;
        my $posix_worker = $spawn_worker->('posix-road');
        $? = 7 << 8;
        $runner->_terminate_loop_workers( { $posix_worker => 1 } );
        my $posix_after = $?;
        $? = 0;
        ok( _wait_until( 10,
                sub { Developer::Dashboard::GoRoutine::process_exited($posix_worker) } ),
            'control: the POSIX stop still stops a TERM-ignoring worker' );
        is( $posix_after, 7 << 8,
            'control: and leaves $? exactly as its caller left it' );
        _collect($posix_worker);
    }

    chdir $cwd or die "chdir $cwd: $!";
}

# Teardown inline and bounded: anything still standing is
# killed by name, so this file can never be the hang it pins.
_collect($children[0]) while @children;

done_testing();

__END__

=pod

=head1 NAME

t/1179-issue547-steward-owner-watch.t - the harness temp steward sees a Windows owner die while its handle is held

=head1 PURPOSE

Pin the owner watch in Local::TempSteward on Windows to the
exact-pid, STILL_ACTIVE discipline: an owner that exited while
its process handle is still held reads dead, its steward exits
and releases the registered directory inside a bound, and a
live process that cannot be signalled still reads alive. POSIX
controls hold the standing road. It also pins the other
Windows teardown the 547 proof met: a collector stop whose
taskkill tree kill fails must leave the caller exit status
exactly as it found it.

=head1 WHY IT EXISTS

Issue 547's Windows leg hung in a circular wait. _owner_alive
judged by kill(0, pid), which on Windows is process-object
existence; GoRoutine::spawn keeps one handle open per child
until wait_process collects it, so an exited owner read alive
for as long as the handle stood. The steward never saw the
death, never exited, and the harness waiting on it waited for
a process waiting on it. Local::DockerGuard and
ProcessSupervision already carry the correct check -
OpenProcess on the exact pid, GetProcessId equality,
GetExitCodeProcess answering STILL_ACTIVE - and the steward
must stand on the same ground.

=head1 WHEN TO USE

On any change to Local::TempSteward liveness, GoRoutine spawn
handle keeping, or harness teardown, and as the 547 regression
pins. The Windows cells are the judgement; off Windows they
skip by name at an exact count and the controls stand.

=head1 HOW TO USE

    prove -Ilib -Iblib/lib -Iblib/arch \
      t/1179-issue547-steward-owner-watch.t

Every poll is bounded and a steward still standing at its
deadline is killed by name, so a red is a cell, never a hung
suite.

=head1 WHAT USES IT

The issue 547 branch, its hostile read and proofs. The product
handle list is a separate ticket and is not judged here.

=head1 EXAMPLES

Red on Windows before the fix: the held exited owner reads
alive, the steward stands past its bound, the directory is
never released, and the System process reads dead. Green
after: all four turn, with nothing collected until every cell
has stood with the handle held. The stop-status cell reds on
every leg before its guard - a staged taskkill exiting 255
leaves 65280 in the caller $? - and turns green when the
stop carries the same local $? as every sibling kill.

=cut
