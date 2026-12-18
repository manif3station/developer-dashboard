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
use Errno qw(ECHILD);
use POSIX qw(WNOHANG);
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
# CodeRabbit's later round (PR 557) sharpened three edges,
# all true on the code as read, and pinned below: STILL_ACTIVE
# alone cannot tell a running owner from one that exited with
# status 259, so the watch must judge the signalled process,
# not only its exit code; a registry under a temp root
# containing a space is invisible to a glob that splits the
# path, in this file's own lookup and in every module scan;
# and EPERM proves a pid exists, not that it is still the
# recorded owner, so it must reach the /proc start-time
# comparison. The held-owner staging also now holds a
# test-owned handle and reads the exit status back, because
# GoRoutine::spawn can return a pid whose handle it failed
# to retain, and a vanished object would pass an
# existence-only check for the wrong reason.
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

# Registry records by directory reading, never glob
# (CodeRabbit, PR 557): core glob splits its pattern on
# whitespace, so a temp root containing a space makes every
# record under it invisible, and this file would report a
# missing record where one stands.
sub _registry_record_files {
    my ($root) = @_;
    opendir my $dh, $root or return ();
    my @names = grep { /\Ae-/ } readdir $dh;
    closedir $dh;
    return map { File::Spec->catfile( $root, $_ ) } @names;
}

# A test-owned Windows handle on the exact pid, or nothing.
# The spawn registry's handle is not evidence: _keep_spawn_handle
# records a bare 1 when Win32::Process::Open fails, and the
# pid stands either way, so only a handle this file opened
# itself, and an exit status read back through it, prove the
# process object was retained across the exit.
sub _hold_windows_handle {
    my ($pid) = @_;
    return eval {
        require Win32::Process;
        my $object;
        Win32::Process::Open( $object, $pid, 0 ) or die "open $pid\n";
        $object;
    };
}

sub _windows_exit_code {
    my ($handle) = @_;
    return undef if !$handle;
    my $code;
    $handle->GetExitCode($code);
    return $code;
}

# An owner that stands until released, then exits with a
# named code. Spawned through GoRoutine, so on Windows this
# process holds its handle until wait_process - the held
# process object is the staging, not an accident of it.
sub _spawn_owner {
    my ( $name, $exit_code ) = @_;
    $exit_code //= 7;
    my $ready   = File::Spec->catfile( $SCRATCH, "$name.ready" );
    my $release = File::Spec->catfile( $SCRATCH, "$name.release" );
    my $code    = join( "\n",
        'open my $fh, ">", $ENV{READY} or die $!;',
        'print {$fh} "$$\n"; close $fh;',
        'my $end = time() + 90;',
        'while ( !-f $ENV{RELEASE} && time() < $end ) { select undef, undef, undef, 0.1 }',

        # Above 255 on Windows the status goes through
        # ExitProcess itself, so 259 is the process exit
        # status whole, never whatever a C runtime exit
        # chose to keep of it.
        'my $status = $ENV{EXIT_CODE} // 7;',
        'if ( $^O eq q{MSWin32} && $status > 255 ) { require Win32::API;'
          . ' my $exit = Win32::API->new( q{kernel32}, q{ExitProcess}, q{N}, q{V} );'
          . ' die q{ExitProcess import failed} if !$exit; $exit->Call($status) }',
        'exit $status;',
    );
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', $code ],
        {   env    => { %ENV, READY => $ready, RELEASE => $release, EXIT_CODE => $exit_code },
            stdout => File::Spec->catfile( $SCRATCH, "$name.out" ),
            stderr => File::Spec->catfile( $SCRATCH, "$name.err" ),
        } );
    push @children, $pid;
    _wait_until( 15, sub { -f $ready } );
    return ( $pid, $release );
}

# Is this child finished, judged by ownership, never by a
# bare pid (CodeRabbit, PR 557)? The product stop reaps the
# worker it stops, and a reaped pid can be reused by a
# stranger before cleanup runs: process_exited then reads
# the stranger as still running (ECHILD plus kill(0)) and a
# cleanup KILL lands on it. On POSIX waitpid decides whole:
# 0 is our child still running (an unreaped zombie keeps
# its number, so signalling it is safe), the pid is our
# child exited and reaped by this call, and ECHILD is
# already reaped by someone else - finished either way, and
# never signalled again. On Windows the spawn registry
# handle, and the handle this file holds across a product
# stop, keep the number ours until collection.
sub _child_finished {
    my ($pid) = @_;
    if ( $^O ne 'MSWin32' ) {
        local $?;
        my $reaped = waitpid( $pid, WNOHANG );
        return 0 if $reaped == 0;
        return 1 if $reaped == $pid;
        return 1 if $reaped < 0 && $! == ECHILD;
        return 0;
    }
    return Developer::Dashboard::GoRoutine::process_exited($pid) ? 1 : 0;
}

sub _collect {
    my ($pid) = @_;
    return if !$pid;

    # Off the cleanup list first: a collected pid left standing
    # there can be reused by the system before the final sweep,
    # and the sweep would kill a stranger.
    @children = grep { $_ != $pid } @children;

    # Ownership before any signal: a child the product stop
    # already reaped is finished, whatever process now holds
    # its number, and nothing here may signal or wait on it.
    if ( _child_finished($pid) ) {

        # Windows still owes the collection, or the registry
        # handle keeps the object standing and the truly-gone
        # cells stage nothing. Safe by the wrapper: a child
        # already reaped answers the unknown status without
        # opening whatever now holds the number.
        eval { Developer::Dashboard::GoRoutine::wait_process($pid) }
          if $^O eq 'MSWin32';
        return;
    }
    eval { Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' ) };
    _wait_until( 10, sub { _child_finished($pid) } );

    # A blocking wait only on a confirmed exit still ours to
    # collect: past the deadline wait_process is an infinite
    # Windows wait, and eval imposes no bound - the very hang
    # this file pins, in its own teardown. Off Windows the
    # ownership check above already reaped it.
    if ( $^O eq 'MSWin32' && _child_finished($pid) ) {
        eval { Developer::Dashboard::GoRoutine::wait_process($pid) };
    }
    elsif ( !_child_finished($pid) ) {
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
    skip 'the held-handle owner watch is the Windows road; POSIX controls stand above', 18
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

    # This file's own handle, taken before the release and
    # kept through the assertions and the collection
    # (CodeRabbit, PR 557): spawn can return the pid with no
    # handle retained, the exited object then disappears,
    # and even the old existence-only check would read it
    # dead. A failed open fails this premise, so the pid
    # checks below can never pass as proof of a held object.
    my $held_handle = _hold_windows_handle($pid);
    ok( $held_handle,
        'premise: this file holds its own handle on the owner, not the spawn registry word for it' );
    ok( Local::TempSteward::_owner_alive( $pid, undef ),
        'premise: the held owner stands living' );
    my ( $steward, $dir ) = _spawn_steward( 'held', $pid );

    _touch($release);
    ok( _wait_until( 15, sub { Developer::Dashboard::GoRoutine::process_exited($pid) } ),
        'premise: the owner exited, its handle still held by this process, nothing collected' );
    is( _windows_exit_code($held_handle), 7,
        'premise: its exit status is still readable through the held handle - the object truly stands' );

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
    undef $held_handle;

    # Exit status 259 (CodeRabbit, PR 557): GetExitCodeProcess
    # answers 259 for a running process and for one that
    # exited with status 259, so a watch judging the code
    # alone keeps a dead owner alive for as long as a handle
    # stands - the circular wait again, for one status. The
    # outcome is pinned, not the import: the signalled
    # process reads dead, its steward exits and releases.
    {
        my ( $still, $still_release ) = _spawn_owner( 'status-259', 259 );
        my $still_handle = _hold_windows_handle($still);
        ok( $still_handle,
            'premise: this file holds its own handle on the 259 owner before its release' );
        my ( $still_steward, $still_dir ) = _spawn_steward( 'status-259', $still );
        _touch($still_release);
        ok( _wait_until( 15,
                sub { Developer::Dashboard::GoRoutine::process_exited($still) } ),
            'premise: the 259 owner exited, nothing collected' );
        is( _windows_exit_code($still_handle), 259,
            'premise: its retained exit status is 259, the one STILL_ACTIVE cannot tell from life' );
        ok( _wait_until( 10, sub { !Local::TempSteward::_owner_alive( $still, undef ) } ),
            'issue 547: an owner that exited with status 259 reads dead - the signalled process, never the code alone' );
        ok( _wait_until( 15,
                sub { Developer::Dashboard::GoRoutine::process_exited($still_steward) } ),
            'issue 547: its steward exits inside a bound while the handle is still held' );
        ok( !-d $still_dir,
            'issue 547: and the registered directory is released, not kept by a status' );
        _collect($still_steward);
        _collect($still);
        undef $still_handle;
    }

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
    # The log path travels as data in the environment, never
    # as shell source (CodeRabbit, PR 557): a temp root
    # carrying a literal $NAME or %NAME% would be expanded
    # by the shim's shell, the shim would still exit 255,
    # and the premise cell would fail for a staging reason.
    open my $tfh, '>', $taskkill or die "write $taskkill: $!";
    if ($real_windows) {
        print {$tfh} "\@echo off\r\n";
        print {$tfh} "echo %* >> \"%ISSUE547_TASKKILL_ARGS%\"\r\n";
        print {$tfh} "exit /b 255\r\n";
    }
    else {
        print {$tfh} "#!/bin/sh\n";
        print {$tfh} "printf '%s\\n' \"\$*\" >> \"\$ISSUE547_TASKKILL_ARGS\"\n";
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

        # Readiness is a premise cell, never ignored
        # (CodeRabbit, PR 557): a worker that died at staging
        # lets both stop cells green without a TERM-ignoring
        # worker ever standing in the road.
        my $stood = _wait_until( 15, sub { -f $ready } );
        ok( $stood && !_child_finished($pid),
            "premise: the $name worker stands living, TERM handler in place, before the stop" );
        return $pid;
    };

    my $worker = $spawn_worker->('windows-road');

    # On real Windows this file holds its own handle across
    # the product stop: the stop reaps the worker and
    # releases the spawn registry handle, and without a
    # handle standing the number could be reused before
    # cleanup judged it. The handle keeps the number ours.
    my $held_handle;
    if ($real_windows) {
        $held_handle = eval {
            require Win32::Process;
            my $object;
            Win32::Process::Open( $object, $worker, 0 ) or die "open $worker\n";
            $object;
        };
        diag "could not hold a handle on the worker: $@" if !$held_handle;
    }
    my $after;
    {
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        local $ENV{ISSUE547_TASKKILL_ARGS} = $args_file;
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
            sub { _child_finished($worker) } ),
        'issue 547: the worker is still stopped when the tree kill fails' );
    is( $after, 7 << 8,
        'issue 547: a stop never decides its caller exit status - $? stands exactly as left, taskkill 255 and all' );
    if ( $real_windows && !$held_handle ) {

        # No handle, no ownership: never signal a number the
        # stop may have handed to a stranger.
        @children = grep { $_ != $worker } @children;
    }
    else {
        _collect($worker);
    }
    undef $held_handle;

    SKIP: {
        skip 'the POSIX stop road is judged on a real POSIX leg', 3
          if $real_windows;
        my $posix_worker = $spawn_worker->('posix-road');
        $? = 7 << 8;
        $runner->_terminate_loop_workers( { $posix_worker => 1 } );
        my $posix_after = $?;
        $? = 0;
        ok( _wait_until( 10,
                sub { _child_finished($posix_worker) } ),
            'control: the POSIX stop still stops a TERM-ignoring worker' );
        is( $posix_after, 7 << 8,
            'control: and leaves $? exactly as its caller left it' );
        _collect($posix_worker);
    }

    chdir $cwd or die "chdir $cwd: $!";
}


# Blind registration still prunes what needs no liveness
# verdict (CodeRabbit, PR 557). Without Win32::API the sweep
# is skipped whole today, so a normal File::Temp cleanup
# removes the directory and every later registration leaves
# its record standing for ever, one more each time. The
# refusal is about guessing life or death: a record whose
# directory is gone and an aged record the reader rejects
# need no owner verdict at all, and must still be pruned,
# while a standing directory - whatever its owner - is
# never released blind. Staged in a child on every leg: the
# blind stub first in its path and $^O localised to MSWin32,
# so the real blind road runs, not a simulation of it.
{
    my $stage = File::Spec->catdir( $SCRATCH, 'blind-prune' );
    my $root  = File::Spec->catdir( $stage, 'dd-harness-temp-registry' );
    my $standing = File::Spec->catdir( $stage, 'standing-home' );
    my $fresh    = File::Spec->catdir( $stage, 'fresh-home' );
    make_path($root);
    make_path($standing);
    make_path($fresh);
    _touch( File::Spec->catfile( $standing, 'standing.txt' ) );

    my $write_entry = sub {
        my ( $file, $dir, $pid ) = @_;
        open my $fh, '>', $file or die $!;
        print {$fh} "format=percent-1\n";
        print {$fh} 'path=' . Local::TempSteward::_encode_entry_value($dir) . "\n";
        print {$fh} "pid=$pid\n";
        close $fh;
    };
    my $gone_record = File::Spec->catfile( $root, 'e-issue547-gone' );
    $write_entry->( $gone_record,
        File::Spec->catdir( $stage, 'already-removed-home' ), 999999 );
    my $standing_record = File::Spec->catfile( $root, 'e-issue547-standing' );
    $write_entry->( $standing_record, $standing, 999998 );
    my $torn_record = File::Spec->catfile( $root, 'e-issue547-torn' );
    open my $th, '>', $torn_record or die $!;
    print {$th} "format=percent-1\npath=/torn\n";
    close $th;
    my $old = time() - 3600;
    utime $old, $old, $torn_record or die "utime $torn_record: $!";

    my $blind = File::Spec->catdir( $SCRATCH, 'blind-lib', 'Win32' );
    make_path($blind);
    open my $sf, '>', File::Spec->catfile( $blind, 'API.pm' ) or die $!;
    print {$sf} "die \"Win32::API staged unavailable for issue 547\\n\";\n";
    close $sf;

    my $err_file = File::Spec->catfile( $SCRATCH, 'blind-prune.err' );
    my $child = Developer::Dashboard::GoRoutine::spawn(
        [   $^X, '-I' . File::Spec->catdir( $SCRATCH, 'blind-lib' ),
            "-I$Bin/lib", '-MLocal::TempSteward', '-e',
            'local $^O = q{MSWin32}; Local::TempSteward::register($ENV{FRESH_HOME})' ],
        {   env => {
                %ENV,
                TMPDIR     => $stage,
                TMP        => $stage,
                TEMP       => $stage,
                FRESH_HOME => $fresh,
            },
            stdout => File::Spec->catfile( $SCRATCH, 'blind-prune.out' ),
            stderr => $err_file,
        } );
    push @children, $child;
    _wait_until( 15, sub { _child_finished($child) } );
    _collect($child);

    ok( !-e $gone_record,
        'issue 547: blind registration prunes a record whose directory is gone - no liveness verdict needed' );
    ok( !-e $torn_record,
        'issue 547: and an aged record the reader rejects, on the same age gate as the sighted sweep' );
    ok( -d $standing && -e $standing_record,
        'issue 547: and no standing directory is released blind, whatever its owner' );
    my @fresh_records = grep {
        my $entry = Local::TempSteward::_read_entry($_);
        $entry && $entry->{path} eq $fresh
    } _registry_record_files($root);
    is( scalar @fresh_records, 1,
        'control: the blind registration itself is still recorded, unmonitored' );
}

# EPERM is existence, not identity (CodeRabbit, PR 557). A
# dead owner's pid reused by another uid answers kill(0)
# with EPERM while /proc still names the new process's start
# time, and the watch today returns alive before ever
# comparing it, so the dead run's directory stands for as
# long as the stranger does. A real other-uid pid is not
# stageable on demand - a root leg never meets EPERM, a
# single-user box may hold no other uid, hidepid may hide
# the stat - so the seam is kill itself, in a child: the
# override is installed before the module compiles, answers
# EPERM for the named pid only, and every other fact is
# real - this child's own /proc start time, a pid with no
# /proc entry at all, and the module's own comparison. The
# contract: EPERM reaches the start-time comparison, and
# the alive fallback stands only where no comparison can
# be made.
SKIP: {
    skip 'the EPERM start-time road needs /proc; the Windows watch is judged above', 5
      if $^O eq 'MSWin32' || !defined Local::TempSteward::_starttime($$);

    my $probe_file = File::Spec->catfile( $SCRATCH, 'eperm-probe.pl' );
    open my $pf, '>', $probe_file or die "write $probe_file: $!";
    print {$pf} <<'PERL';
use strict;
use warnings;
BEGIN {
    require Errno;
    Errno->import('EPERM');
    *CORE::GLOBAL::kill = sub {
        my ( $signal, @pids ) = @_;
        if (   defined $signal && $signal eq '0'
            && $ENV{FAKE_EPERM_PID}
            && grep { $_ == $ENV{FAKE_EPERM_PID} } @pids )
        {
            $! = EPERM();
            return 0;
        }
        return CORE::kill( $signal, @pids );
    };
}
require Local::TempSteward;
my $real = Local::TempSteward::_starttime($$);
die "no start time for $$\n" if !defined $real;
$ENV{FAKE_EPERM_PID} = $$;
my $refused = !kill( 0, $$ ) && $! == Errno::EPERM() ? 1 : 0;
print "eperm=$refused\n";
print 'mismatch=' . Local::TempSteward::_owner_alive( $$, $real + 1 ) . "\n";
print 'match=' . Local::TempSteward::_owner_alive( $$, $real ) . "\n";
print 'unrecorded=' . Local::TempSteward::_owner_alive( $$, undef ) . "\n";
my ($absent) = grep { !-e "/proc/$_" } reverse 900_000 .. 999_999;
die "no absent pid\n" if !defined $absent;
$ENV{FAKE_EPERM_PID} = $absent;
print 'unreadable=' . Local::TempSteward::_owner_alive( $absent, $real ) . "\n";
PERL
    close $pf;
    my $out_file = File::Spec->catfile( $SCRATCH, 'eperm-probe.out' );
    my $err_file = File::Spec->catfile( $SCRATCH, 'eperm-probe.err' );
    my $probe = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$Bin/lib", $probe_file ],
        { env => {%ENV}, stdout => $out_file, stderr => $err_file } );
    push @children, $probe;
    _wait_until( 15, sub { _child_finished($probe) } );
    _collect($probe);
    my %seen;
    if ( open my $of, '<', $out_file ) {
        while ( my $line = <$of> ) { $seen{$1} = $2 if $line =~ /\A(\w+)=(\d+)\s*\z/ }
        close $of;
    }
    if ( !%seen && open my $ef, '<', $err_file ) {
        local $/;
        diag 'eperm probe: ' . ( <$ef> // '' );
        close $ef;
    }
    is( $seen{eperm}, 1,
        'premise: kill(0) on the staged pid is refused with EPERM, its /proc start time readable' );
    is( $seen{mismatch}, 0,
        'issue 547: EPERM with a different start time reads dead - a recycled pid is not the recorded owner' );
    is( $seen{match}, 1,
        'control: EPERM with the recorded start time reads alive - unsignallable is never a death' );
    is( $seen{unrecorded}, 1,
        'control: EPERM with no recorded start time keeps the alive fallback' );
    is( $seen{unreadable}, 1,
        'control: EPERM with no readable start time keeps the alive fallback - no comparison, no guessed death' );
}

# A registry under a temp root containing a space
# (CodeRabbit, PR 557). Core glob splits its pattern on
# whitespace, so every module scan built on glob - the
# entries, the aged-record prune, the release's own record
# removal and the dead steward logs - sees nothing there:
# a dead run's directory is never released and its records
# stand for ever, on exactly the boxes whose temp path
# carries a space. The same staging runs under a plain root
# as the control, so a path-parsing failure can never be
# mistaken for a pruning failure, and this file's own
# enumeration reads the directory, so the premise counts
# what truly stands before the sweep. The sweep runs in a
# child whose temp root is the stage, as a registration on
# that box would meet it; the living owner is this process,
# the dead one exited and collected before either root.
{
    my ( $dead, $dead_release ) = _spawn_owner('space-dead');
    _touch($dead_release);
    _wait_until( 15, sub { Developer::Dashboard::GoRoutine::process_exited($dead) } );
    _collect($dead);

    for my $case ( [ 'plain-root', 'a plain temp root (control)' ],
        [ 'with space', 'a temp root containing a space' ] )
    {
        my ( $name, $label ) = @$case;
        my $stage = File::Spec->catdir( $SCRATCH, $name );
        my $root  = File::Spec->catdir( $stage, 'dd-harness-temp-registry' );
        my $dead_dir   = File::Spec->catdir( $stage, 'dead-home' );
        my $living_dir = File::Spec->catdir( $stage, 'living-home' );
        make_path($root);
        make_path($dead_dir);
        make_path($living_dir);
        _touch( File::Spec->catfile( $dead_dir,   'standing.txt' ) );
        _touch( File::Spec->catfile( $living_dir, 'standing.txt' ) );

        my $write_entry = sub {
            my ( $file, $dir, $pid ) = @_;
            open my $fh, '>', $file or die $!;
            print {$fh} "format=percent-1\n";
            print {$fh} 'path=' . Local::TempSteward::_encode_entry_value($dir) . "\n";
            print {$fh} "pid=$pid\n";
            close $fh;
        };
        my $dead_record   = File::Spec->catfile( $root, 'e-issue547-dead' );
        my $living_record = File::Spec->catfile( $root, 'e-issue547-living' );
        my $gone_record   = File::Spec->catfile( $root, 'e-issue547-gone' );
        my $torn_record   = File::Spec->catfile( $root, 'e-issue547-torn' );
        $write_entry->( $dead_record,   $dead_dir,   $dead );
        $write_entry->( $living_record, $living_dir, $$ );
        $write_entry->( $gone_record,
            File::Spec->catdir( $stage, 'already-removed-home' ), $dead );
        open my $th, '>', $torn_record or die $!;
        print {$th} "format=percent-1\npath=/torn\n";
        close $th;
        my $old = time() - 3600;
        utime $old, $old, $torn_record or die "utime $torn_record: $!";
        my $err_log = File::Spec->catfile( $root, "steward-$dead.err" );
        _touch($err_log);

        is( scalar _registry_record_files($root), 4,
            "premise: four records stand under $label, counted by directory reading" );

        my $tag = $name =~ s/\W+/-/gr;
        my $child = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$Bin/lib", '-MLocal::TempSteward', '-e',
              'Local::TempSteward::_sweep(undef)' ],
            {   env => { %ENV, TMPDIR => $stage, TMP => $stage, TEMP => $stage },
                stdout => File::Spec->catfile( $SCRATCH, "sweep-$tag.out" ),
                stderr => File::Spec->catfile( $SCRATCH, "sweep-$tag.err" ),
            } );
        push @children, $child;
        ok( _wait_until( 15, sub { _child_finished($child) } ),
            "premise: the sweep under $label finished inside a bound" );
        _collect($child);

        ok( !-d $dead_dir,
            "issue 547: under $label the dead owner's directory is released" );
        ok( !-e $dead_record,
            "issue 547: under $label the release removes its own record with it" );
        ok( !-e $gone_record,
            "issue 547: under $label a record whose directory is gone is pruned" );
        ok( !-e $torn_record,
            "issue 547: under $label an aged record the reader rejects is pruned" );
        ok( !-e $err_log,
            "issue 547: under $label a dead steward's error log is dropped" );
        ok( -d $living_dir && -e $living_record,
            "control: under $label the living owner's directory and record stand" );
    }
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
stop carries the same local $? as every sibling kill. Blind
registration reds on the gone and torn records until the
prune that needs no liveness verdict runs sighted or not.
The later round reds three more: an owner exiting with
status 259 reads alive while the code alone is judged, a
registry under a temp root containing a space is invisible
to every glob scan, and EPERM on a recycled pid reads alive
before the start time is compared.

=cut
