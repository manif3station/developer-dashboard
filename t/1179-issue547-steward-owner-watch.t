#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();

# One call, lib before blib (the issue 580 shape): stacked
# use lib lines each unshift, so blib/lib would stand before
# lib and a stale blib copy would be judged instead of the
# branch's own. The XS still resolves from blib/arch later.
use lib "$Bin/lib", "$Bin/../lib", "$Bin/../blib/lib", "$Bin/../blib/arch";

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
# The audit round (the issue 580 shapes, lifted): a collected
# dead pid is the system's again, so no dead number is judged
# across a reuse window - on Windows a test-owned OpenProcess
# handle holds it, uncollected, and exit state must still read
# dead under that handle; where absence itself is the staging,
# or on POSIX where a zombie reads alive, the staging is
# re-staged instead. A ready file is judged by its content,
# never its existence. A live-owner control proves the steward
# truly polled. And WAIT_FAILED is pinned at a fake Win32::API
# seam: a failed wait plus a failed exit-code read, and a
# failed GetProcessId, are no evidence of a death.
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

sub _slurp {
    my ($file) = @_;
    open my $fh, '<', $file or return '';
    local $/;
    my $text = <$fh> // '';
    close $fh;
    return $text;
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

# A test-owned OpenProcess handle (QUERY_LIMITED_INFORMATION,
# 0x1000), opened while the owner lives, or nothing. This is
# the reuse guard, never the spawn registry's word: that
# registry records a bare 1 when its open fails, so an
# uncollected owner there may hold nothing and its number can
# be taken by a living stranger between the staging and the
# judgement (issue 580). Exit state must still read dead under
# this handle - that is this ticket.
sub _open_process_handle {
    my ($pid) = @_;
    return eval {
        require Win32::API;
        my $open = Win32::API->new( 'kernel32', 'OpenProcess', 'NIN', 'Q' )
          or die "OpenProcess import failed\n";
        my $close = Win32::API->new( 'kernel32', 'CloseHandle', 'Q', 'I' )
          or die "CloseHandle import failed\n";
        my $handle = $open->Call( 0x1000, 0, $pid )
          or die "OpenProcess $pid failed\n";
        [ $handle, $close ];
    };
}

sub _close_process_handle {
    my ($held) = @_;
    $held->[1]->Call( $held->[0] ) if $held;
    return;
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

    # The content, never existence, and the answer is returned
    # for the caller to assert by name (issue 580): the child
    # creates the file before it prints, so a file standing
    # empty under load is no owner, and a discarded wait let an
    # owner dead at staging pass every cell built on it. The
    # premise travels back rather than asserting here, so a
    # re-staging loop can fold it into one fixed cell.
    my $ready_ok = _wait_until( 15, sub { _slurp($ready) =~ /\A$pid\s*\z/ } );
    return ( $pid, $release, $ready_ok && !_child_finished($pid) ? 1 : 0 );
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
    my ( $name, $owner_pid, $extra_inc, $poll_log ) = @_;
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
    # With a poll log, the child counts its own polls (issue
    # 580): the wrapper records and delegates, so every verdict
    # is the harness watch's own, and a live-owner control can
    # prove the steward started, polled and left the directory
    # standing on a real alive verdict - a sleep proves only
    # that time passed, and releasing the owner with nothing
    # between proves no transition at all.
    my @program = ( '-MLocal::TempSteward', '-e',
        'Local::TempSteward::steward_main()' );
    if ( defined $poll_log ) {
        my $script = File::Spec->catfile( $SCRATCH, "$name-counting-steward.pl" );
        open my $sfh, '>', $script or die "script $script: $!";
        print {$sfh} <<'CHILD';
use strict;
use warnings;
require Local::TempSteward;
my $orig = \&Local::TempSteward::_owner_alive;
no warnings 'redefine';
*Local::TempSteward::_owner_alive = sub {
    my $verdict = $orig->(@_);
    if ( open my $fh, '>>', $ENV{ISSUE547_POLLS} ) {
        print {$fh} "poll $verdict\n";
        close $fh;
    }
    return $verdict;
};
Local::TempSteward::steward_main();
CHILD
        close $sfh;
        @program = ($script);
    }

    # An extra include directory stands FIRST, before every
    # tree path and before PERL5LIB (-I precedes it in @INC):
    # the blind staging is a Win32/API.pm stub there, and a
    # stub behind the real module stages nothing.
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, ( defined $extra_inc ? "-I$extra_inc" : () ),
          "-I$Bin/lib", "-I$Bin/../lib", "-I$Bin/../blib/lib",
          "-I$Bin/../blib/arch", @program ],
        {   env => {
                %ENV,
                TMPDIR                   => $stage,
                TMP                      => $stage,
                TEMP                     => $stage,
                DD_HARNESS_STEWARD_CHILD => 1,
                STEWARD_OWNER_PID        => $owner_pid,
                STEWARD_OWNER_STARTTIME  => '',
                ( defined $poll_log ? ( ISSUE547_POLLS => $poll_log ) : () ),
            },
            stdout => File::Spec->catfile( $SCRATCH, "$name-steward.out" ),
            stderr => File::Spec->catfile( $SCRATCH, "$name-steward.err" ),
        } );
    push @children, $pid;
    return ( $pid, $dir );
}

# Controls, every leg: the living read alive, the dead read
# dead, and a steward whose owner is gone releases and exits.
# The dead number is never judged across a reuse window
# (issue 580). On Windows this file's own OpenProcess handle,
# opened while the owner lives, holds the number uncollected
# across the verdict and the steward whole - exit state must
# still read dead under that handle, which is this ticket, and
# the steward can never be set watching a living stranger. On
# POSIX a zombie reads alive, so collected is the only dead
# staging, and reuse is answered by re-staging: a watch that
# keeps every dead owner alive reds every attempt, while a
# reuse spoils only its own. Reuse under the steward is told
# apart from a fault, never assumed - the pid read dead before
# the steward was spawned, so a pid reading alive again after
# the steward's bound is a stranger, and a steward standing
# over a still-dead pid is the fault, judged as it stands.
ok( Local::TempSteward::_owner_alive( $$, undef ),
    'control: this living process reads alive' );
like( Local::TempSteward::_blind_watch_message('1'), qr/\(1\)/,
    'issue 547: a failure reason equal to one is kept in the refusal message' );
{
    my ( $premise, $dead, $steward_exited, $released ) = ( 0, 0, 0, 0 );
    for my $attempt ( 1 .. 5 ) {
        ( $premise, $dead, $steward_exited, $released ) = ( 0, 0, 0, 0 );
        my ( $pid, $release, $ready ) = _spawn_owner("collected-$attempt");
        my $held = $^O eq 'MSWin32' ? _open_process_handle($pid) : undef;
        _touch($release);
        my $owner_exited = _wait_until( 15,
            sub { Developer::Dashboard::GoRoutine::process_exited($pid) } );
        $premise =
          $ready && $owner_exited && ( $^O ne 'MSWin32' || $held ) ? 1 : 0;
        if ( !$premise ) {
            _collect($pid);
            _close_process_handle($held);
            last;
        }
        _collect($pid) if $^O ne 'MSWin32';
        $dead = !Local::TempSteward::_owner_alive( $pid, undef ) ? 1 : 0;
        if ( !$dead ) {

            # Windows, held and uncollected: no reuse is
            # possible, so this is the watch's own verdict.
            # POSIX: the collected number may already be a
            # stranger, so only a fresh staging can say.
            my $restage = $^O ne 'MSWin32' && $attempt < 5;
            if ( $^O eq 'MSWin32' ) {
                _collect($pid);
                _close_process_handle($held);
            }
            diag("collected pid read alive, re-staged (attempt $attempt)")
              if $restage;
            next if $restage;
            last;
        }
        my ( $steward, $dir ) = _spawn_steward( "gone-$attempt", $pid );
        $steward_exited = _wait_until( 15,
            sub { Developer::Dashboard::GoRoutine::process_exited($steward) } );
        $released = !-d $dir ? 1 : 0;
        my $reused = $^O ne 'MSWin32' && !$steward_exited
          && Local::TempSteward::_owner_alive( $pid, undef ) ? 1 : 0;
        _collect($steward);
        if ( $^O eq 'MSWin32' ) {
            _collect($pid);
            _close_process_handle($held);
        }
        last if !$reused || $attempt == 5;
        diag("collected pid was reused under the steward, re-staged (attempt $attempt)");
    }
    ok( $premise,
        'control premise: the owner reported ready under its own pid and exited, its number held by this test handle on Windows' );
    ok( $dead,
        'control: an exited owner reads dead - held against reuse on Windows, collected on POSIX' );
    ok( $steward_exited,
        'control: the steward of a gone owner exits inside a bound' );
    ok( $released, 'control: and its registered directory is released' );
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
    ok( _wait_until( 15, sub { Developer::Dashboard::GoRoutine::process_exited($probe) } ),
        'premise: the blind probe finishes inside a bound' );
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
    skip 'the held-handle owner watch is the Windows road; POSIX controls stand above', 22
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
    # No handle can guard this one, absence is the staging,
    # so it is re-staged up to five attempts (issue 580): a
    # collected number on a busy leg may already be a living
    # stranger, and one shot at it is a false red waiting for
    # a reuse. A guard that keeps every absent pid alive reds
    # every attempt; only a reuse can spoil one.
    {
        my ( $premise, $dead ) = ( 0, 0 );
        for my $attempt ( 1 .. 5 ) {
            my ( $gone, $gone_release, $ready ) =
              _spawn_owner("missing-$attempt");
            _touch($gone_release);
            my $exited = _wait_until( 15,
                sub { Developer::Dashboard::GoRoutine::process_exited($gone) } );
            $premise = $ready && $exited ? 1 : 0;
            _collect($gone);
            last if !$premise;
            $dead = !Local::TempSteward::_owner_alive( $gone, undef ) ? 1 : 0;
            last if $dead || $attempt == 5;
            diag("collected pid read alive, absence re-staged (attempt $attempt)");
        }
        ok( $premise,
            'premise: the absent owner reported ready under its own pid, exited and was collected, handle and all' );
        ok( $dead,
            'issue 547: a pid that does not stand reads dead - confirmed absence, never kept alive by the guard' );
    }

    my ( $pid, $release, $ready ) = _spawn_owner('held');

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
    ok( $ready && Local::TempSteward::_owner_alive( $pid, undef ),
        'premise: the held owner reported ready under its own pid and stands living' );

    # The live transition, proven before the release (issue
    # 580): the steward counts its own polls, so these cells
    # say it started, judged this owner alive at least three
    # times on the watch's own verdicts, and left the
    # directory standing - never a steward that may not have
    # started until the owner was already dead.
    my $poll_log = File::Spec->catfile( $SCRATCH, 'held-steward-polls.log' );
    my ( $steward, $dir ) = _spawn_steward( 'held', $pid, undef, $poll_log );
    my $alive_polls = sub {
        scalar grep { /\Apoll 1\z/ } split /\n/, _slurp($poll_log);
    };
    ok( _wait_until( 20, sub { $alive_polls->() >= 3 } ),
        'premise: the steward truly polled a living owner at least three times' );
    ok( !Developer::Dashboard::GoRoutine::process_exited($steward) && -d $dir,
        'issue 547: a live owner is never released early - the steward stands, the directory unreleased' );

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
        my ( $still, $still_release, $still_ready ) = _spawn_owner( 'status-259', 259 );
        my $still_handle = _hold_windows_handle($still);
        ok( $still_ready && $still_handle,
            'premise: the 259 owner reported ready under its own pid, and this file holds its own handle on it before its release' );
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
        my ( $living, $living_release, $living_ready ) = _spawn_owner('blind');
        ok( $living_ready && Local::TempSteward::_owner_alive( $living, undef ),
            'premise: the blind steward owner reported ready under its own pid and stands living - no guessed death can be judged on a dead owner' );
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
# Staged, not raced, and re-staged at the 547 recompose
# (20 Dec 2026) for issue 479, which landed between: there
# is no /T tree kill and no bare pid set any more. A worker
# is signalled only proven - the t/14 evidence whole: the
# collector-worker-foreground argv naming this collector
# and this process as its loop (the Windows CIM channel),
# the runtime markers in its initial environ, the
# "d2 collector worker: <name> --runtime <key>" title it
# sets on itself (the POSIX channel), and its spawn token
# held in the active set - and the identity gate itself is
# never stubbed; its verdict is a premise cell before any
# stop. Off Windows only the unreadable Windows channels
# stand at seams, the t/09 shape: the CIM identity read
# answers this worker's own staged argv and real creation
# token, and no tree listing, so the verified worker alone
# is judged; the gate, the scope rule and the send all run
# for real. On real Windows nothing is seamed.
#
# The 479 meaning, stated plainly because it supersedes
# this block's first form: an exact-pid taskkill exiting
# 255 without killing is a failed leaf, never a signal
# sent, so no native fallback is licensed and the proven
# worker stands, kept in the set, the road false - a
# record is never cleaned away over it. The 547 contract
# is unchanged through all of it: a stop never decides
# its caller's exit status, $? exactly as left, not merely
# zero. A second stop whose taskkill truly kills and exits
# clean is the stopped control, and an unproven plain
# sleeper in the same set is left alone throughout, named
# in no taskkill line.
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
    my $collector_name = 'issue547.stop.worker';
    my $identity = sub {
        return { name => $collector_name, loop_pid => $$, recorded_at => time };
    };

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
    # Two roads by environment word: failing (record, kill
    # nobody, 255) and clean (record, truly kill the exact
    # pid named - the real System32 taskkill on Windows,
    # never this shim again - and exit 0).
    open my $tfh, '>', $taskkill or die "write $taskkill: $!";
    if ($real_windows) {
        print {$tfh} "\@echo off\r\n";
        print {$tfh} "echo %* >> \"%ISSUE547_TASKKILL_ARGS%\"\r\n";
        print {$tfh} "if defined ISSUE547_TASKKILL_KILL (\r\n";
        print {$tfh} "  \"%SystemRoot%\\System32\\taskkill.exe\" %*\r\n";
        print {$tfh} "  exit /b 0\r\n";
        print {$tfh} ")\r\n";
        print {$tfh} "exit /b 255\r\n";
    }
    else {
        print {$tfh} "#!/bin/sh\n";
        print {$tfh} "printf '%s\\n' \"\$*\" >> \"\$ISSUE547_TASKKILL_ARGS\"\n";
        print {$tfh} "if [ -n \"\$ISSUE547_TASKKILL_KILL\" ]; then kill -9 \"\$2\"; exit 0; fi\n";
        print {$tfh} "exit 255\n";
    }
    close $tfh;
    chmod 0755, $taskkill;

    # A worker standing until killed, TERM disposition and,
    # where verified, title in place before it announces
    # readiness, so the gate never races it. Lifetime 600s,
    # never 90: t/14's proof 1278 lesson, a Windows teardown
    # of CIM listings can outlive a short worker and the
    # cell would judge natural expiry, not the stop.
    my $spawn_worker = sub {
        my ( $name, %options ) = @_;
        my $ready = File::Spec->catfile( $home, "$name.ready" );
        my @argv;
        my %env = ( %ENV, READY => $ready );
        if ( $options{verified} ) {
            my $code = join( "\n",
                'my ( $cname, $key ) = @ARGV;',
                '$SIG{TERM} = "IGNORE";',
                '$0 = "d2 collector worker: $cname --runtime $key";',
                'open my $fh, ">", $ENV{READY} or die $!;',
                'print {$fh} "$$\n"; close $fh;',
                'select undef, undef, undef, 600;',
            );
            @argv = (
                $^X, '-e', $code, $collector_name,
                $runner->_runtime_state_key,
                'collector-worker-foreground', '--name',
                $collector_name, '--loop-pid', $$,
            );
            $env{DEVELOPER_DASHBOARD_WORKER_RUNTIME} =
              $runner->_runtime_state_key;
            $env{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = $paths->state_root;
        }
        else {
            # The unproven control carries none of it: no
            # worker argv, no title, no markers, a bare
            # number nobody vouched for.
            delete @env{qw(DEVELOPER_DASHBOARD_WORKER_RUNTIME
              DEVELOPER_DASHBOARD_RUNTIME_ROOT)};
            @argv = (
                $^X, '-e',
                'open my $fh, ">", $ENV{READY} or die $!;'
                  . ' print {$fh} "$$\n"; close $fh;'
                  . ' select undef, undef, undef, 600;',
            );
        }
        my $pid = Developer::Dashboard::GoRoutine::spawn(
            \@argv,
            {   env    => \%env,
                stdout => File::Spec->catfile( $home, "$name.out" ),
                stderr => File::Spec->catfile( $home, "$name.err" ),
                ( $options{process_group} ? ( process_group => 1 ) : () ),
            } );
        push @children, $pid;

        # Readiness is a premise cell, never ignored
        # (CodeRabbit, PR 557): a worker that died at staging
        # lets both stop cells green without a TERM-ignoring
        # worker ever standing in the road.
        my $stood = _wait_until( 15, sub { _slurp($ready) =~ /\A$pid\s*\z/ } );
        ok( $stood && !_child_finished($pid),
            "premise: the $name worker stands living, TERM handler in place, before the stop" );
        return $pid;
    };

    my $worker   = $spawn_worker->( 'windows-road', verified => 1 );
    my $stranger = $spawn_worker->('unproven-road');
    my $token    = $runner->_loop_start_token($worker);
    ok( $token,
        'premise: the spawner captured the proven worker start token, as the loop set holds it' );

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
        ok( $held_handle,
            'premise: this file holds its own handle on the worker across the product stop, so its number cannot be reused before cleanup' );
    }

    # One Windows stop, warnings captured. Off Windows the
    # two unreadable channels stand at seams and nothing
    # else does: CIM answers this worker's own argv and
    # real token (nobody else's - the stranger reads
    # unknown and fails closed), and there is no listing.
    require Developer::Dashboard::RuntimeManager;
    my $real_cim =
      \&Developer::Dashboard::CollectorRunner::_worker_process_identity;
    my $real_rows =
      \&Developer::Dashboard::RuntimeManager::_windows_process_tree_rows;
    my $windows_stop = sub {
        my ( $active, $kill_road, $judge ) = @_;
        no warnings 'redefine';
        local *Developer::Dashboard::CollectorRunner::_worker_process_identity =
          $real_windows ? $real_cim : sub {
            my ( undef, $pid ) = @_;
            return ( undef, undef, undef ) if $pid != $worker;
            return (
                "perl collector-worker-foreground --name $collector_name --loop-pid $$",
                $token->{started},
                $token->{ticks} // $token->{started},
            );
          };
        local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows =
          $real_windows ? $real_rows : sub { return undef };
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        local $ENV{ISSUE547_TASKKILL_ARGS} = $args_file;
        local $ENV{ISSUE547_TASKKILL_KILL} = $kill_road ? 1 : undef;
        local $ENV{PATH} =
          join( $real_windows ? ';' : ':', $fake_bin, ( $ENV{PATH} // '' ) );
        $judge->() if $judge;
        my @warnings;
        my $stopped;
        $? = 7 << 8;
        {
            local $SIG{__WARN__} = sub { push @warnings, $_[0] };
            $stopped = $runner->_terminate_loop_workers( $active, $identity->() );
        }
        my $after = $?;
        $? = 0;
        return ( $stopped, $after, \@warnings );
    };
    my $read_args = sub {
        open my $afh, '<', $args_file or return '';
        local $/;
        my $args = <$afh> // '';
        close $afh;
        return $args;
    };

    my %active = ( $worker => $token, $stranger => 1 );
    my ( $failed_stop, $after, $warnings ) = $windows_stop->(
        \%active, 0,
        sub {
            ok( $runner->_worker_pid_is_verified(
                    $worker,
                    { %{ $identity->() },
                      worker_tokens => { $worker => $token } } ),
                'premise: the 479 identity gate itself proves this worker for this loop and runtime before the stop' );
            ok( !$runner->_worker_pid_is_verified( $stranger, $identity->() ),
                'premise: and refuses the plain sleeper in the same set' );
        } );
    my $taskkill_args = $read_args->();
    like( $taskkill_args, qr{^/PID \Q$worker\E /F\s*$}m,
        'premise: the staged failing taskkill ran, the proven worker by exact pid' )
      or diag "taskkill args: $taskkill_args warnings: @{$warnings}";
    unlike( $taskkill_args, qr{/T\b},
        'issue 479: no unchecked tree flag stands in any taskkill line' );
    unlike( $taskkill_args, qr{/PID \Q$stranger\E\b},
        'control: the unproven worker is named in no taskkill line, never signalled' );
    ok( !$failed_stop && exists $active{$worker} && !_child_finished($worker),
        'issue 479: a taskkill exiting 255 without killing is never a signal sent - the proven worker stands, kept, the road false' );
    ok( !_child_finished($stranger),
        'control: the unproven worker is left alone, living' );
    is( $after, 7 << 8,
        'issue 547: a stop never decides its caller exit status - $? stands exactly as left, taskkill 255 and all' );

    unlink $args_file;
    my ( $clean_stop, $clean_after, $clean_warnings ) =
      $windows_stop->( \%active, 1 );
    ok( $clean_stop && !keys %active,
        'control: the same proven worker, its taskkill truly killing and clean, stops and clears the set' )
      or diag "warnings: @{$clean_warnings} args: " . $read_args->();
    ok( _wait_until( 10, sub { _child_finished($worker) } ),
        'control: and the worker is truly finished' );
    is( $clean_after, 7 << 8,
        'control: the clean stop leaves $? exactly as its caller left it too' );
    _collect($stranger);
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
        skip 'the POSIX stop road is judged on a real POSIX leg', 4
          if $real_windows;
        my $posix_worker = $spawn_worker->(
            'posix-road', verified => 1, process_group => 1 );
        my $posix_token = $runner->_loop_start_token($posix_worker);
        ok( $posix_token
              && $runner->_worker_pid_is_verified(
                $posix_worker,
                { %{ $identity->() },
                  worker_tokens => { $posix_worker => $posix_token } } ),
            'premise: the 479 gate proves the POSIX worker, title, runtime and token, before the stop' );
        my %posix_active = ( $posix_worker => $posix_token );
        $? = 7 << 8;
        my $posix_stopped =
          $runner->_terminate_loop_workers( \%posix_active, $identity->() );
        my $posix_after = $?;
        $? = 0;
        ok( $posix_stopped
              && _wait_until( 10, sub { _child_finished($posix_worker) } ),
            'control: the POSIX stop still stops a proven TERM-ignoring worker' );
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
    ok( _wait_until( 15, sub { _child_finished($child) } ),
        'premise: the blind registration child finishes inside a bound' );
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
# that box would meet it; the living owner is this process.
#
# Loop-back 11 (CodeRabbit, PR 557): one collected dead pid
# judged across both sweeps was a reuse window - on a busy
# POSIX leg the number could be a living stranger by the
# second sweep, or the sweep child itself, and a root red
# for a reuse, not a scan. So the dead owner is fresh per
# case and per attempt, bounded re-staging mirroring the
# collected-owner loop above: the pid is read dead before
# the stage is built, and an attempt is spoiled, never
# judged, only where POSIX, a dead-side artefact standing
# after the sweep, and the pid reading alive again (or the
# sweep child wearing it) all stand together - a scan that
# sees nothing leaves the artefacts standing over a pid
# still dead, so the fault reds every attempt, while a
# reuse spoils only its own. The fifth attempt is judged
# as it stands. Windows never re-stages: this file's own
# OpenProcess handle, opened while the owner lives and held
# uncollected across the sweep, holds the number, so no
# reuse is possible and exit state must still read dead
# under that handle - that is this ticket. POSIX is the
# mirror: an uncollected zombie reads alive, so collected
# is the only dead staging there. Counts stand as before:
# one premise, eight cells a case, emitted over the final
# attempt of each.
{
    my @judged;
    for my $case ( [ 'plain-root', 'a plain temp root (control)' ],
        [ 'with space', 'a temp root containing a space' ] )
    {
        my ( $name, $label ) = @$case;
        my $tag = $name =~ s/\W+/-/gr;
        my $out;
        for my $attempt ( 1 .. 5 ) {
            my ( $dead, $dead_release, $dead_ready ) =
              _spawn_owner("space-$tag-$attempt");
            my $dead_held =
              $^O eq 'MSWin32' ? _open_process_handle($dead) : undef;
            _touch($dead_release);
            my $dead_exited = _wait_until( 15,
                sub { Developer::Dashboard::GoRoutine::process_exited($dead) } );
            _collect($dead) if $^O ne 'MSWin32';
            $out = {
                label   => $label,
                premise => ( $dead_ready && $dead_exited
                      && ( $^O ne 'MSWin32' || $dead_held ) ) ? 1 : 0,
            };
            if ( !$out->{premise} ) {
                if ( $^O eq 'MSWin32' ) {
                    _collect($dead);
                    _close_process_handle($dead_held);
                }
                last;
            }
            if ( $^O ne 'MSWin32'
                && Local::TempSteward::_owner_alive( $dead, undef )
                && $attempt < 5 )
            {
                diag("collected pid read alive before the $tag stage, re-staged (attempt $attempt)");
                next;
            }
            my $stage = File::Spec->catdir( $SCRATCH, "$name-$attempt" );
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
            $out->{records} = scalar _registry_record_files($root);

            my $child = Developer::Dashboard::GoRoutine::spawn(
                [ $^X, "-I$Bin/lib", '-MLocal::TempSteward', '-e',
                  'Local::TempSteward::_sweep(undef)' ],
                {   env => { %ENV, TMPDIR => $stage, TMP => $stage, TEMP => $stage },
                    stdout => File::Spec->catfile( $SCRATCH, "sweep-$tag-$attempt.out" ),
                    stderr => File::Spec->catfile( $SCRATCH, "sweep-$tag-$attempt.err" ),
                } );
            push @children, $child;
            $out->{finished} = _wait_until( 15, sub { _child_finished($child) } );
            _collect($child);
            $out->{dead_dir}      = -d $dead_dir      ? 1 : 0;
            $out->{dead_record}   = -e $dead_record   ? 1 : 0;
            $out->{gone_record}   = -e $gone_record   ? 1 : 0;
            $out->{torn_record}   = -e $torn_record   ? 1 : 0;
            $out->{err_log}       = -e $err_log       ? 1 : 0;
            $out->{living} = ( -d $living_dir && -e $living_record ) ? 1 : 0;
            my $spoiled = $^O ne 'MSWin32'
              && ( $out->{dead_dir} || $out->{dead_record} || $out->{err_log} )
              && ( $child == $dead
                || Local::TempSteward::_owner_alive( $dead, undef ) );
            if ( $^O eq 'MSWin32' ) {
                _collect($dead);
                _close_process_handle($dead_held);
            }
            last if !$spoiled || $attempt == 5;
            diag("collected pid was reused under the $tag sweep, re-staged (attempt $attempt)");
        }
        push @judged, $out;
    }
    ok( ( grep { $_->{premise} } @judged ) == @judged,
        'premise: each dead owner reported ready under its own pid and exited, its number held by this test handle on Windows and collected on POSIX, fresh per case' );
    for my $out (@judged) {
        my $label = $out->{label};
        is( $out->{records}, 4,
            "premise: four records stand under $label, counted by directory reading" );
        ok( $out->{finished},
            "premise: the sweep under $label finished inside a bound" );
        ok( !$out->{dead_dir},
            "issue 547: under $label the dead owner's directory is released" );
        ok( !$out->{dead_record},
            "issue 547: under $label the release removes its own record with it" );
        ok( !$out->{gone_record},
            "issue 547: under $label a record whose directory is gone is pruned" );
        ok( !$out->{torn_record},
            "issue 547: under $label an aged record the reader rejects is pruned" );
        ok( !$out->{err_log},
            "issue 547: under $label a dead steward's error log is dropped" );
        ok( $out->{living},
            "control: under $label the living owner's directory and record stand" );
    }
}

# WAIT_FAILED and a failed GetProcessId at the Win32::API seam
# (the audit round, the issue 580 shape). WaitForSingleObject
# can answer neither signalled nor timeout but WAIT_FAILED
# (0xFFFFFFFF), and no real leg can be asked to fail it, or
# GetProcessId, on demand for a handle opened with
# SYNCHRONIZE, so the seam is a fake Win32::API first in a
# child's path with $^O localised to MSWin32: every verdict is
# the harness watch's own arithmetic over named answers.
# Judged from the code as read: a failed wait falls through to
# the exit code. A code other than 259 proves the process
# ended, and 259 is ambiguous, where alive is the safe
# poll-again answer - both stand. But a failed wait plus a
# failed exit-code read is no evidence at all, and the watch
# answers dead there: a guessed death, releasing a living
# owner's directories on a query that said nothing. A failed
# GetProcessId is the same fault one line earlier: its failure
# return is 0, not a different pid - the import is 'N', so 0
# is the named answer, undef only a Perl-side call failure on
# the same branch - and the watch answers dead before it ever
# looks at the wait, even where the wait timed out on a process
# OpenProcess had just opened by its exact pid. No evidence,
# and evidence of life ignored, must both poll again. Those
# two cells are red today; the same seam judges ACCESS_DENIED
# and confirmed absence deterministically, which a queryable
# System process cannot.
{
    my $fake = File::Spec->catdir( $SCRATCH, 'fake-win32-lib' );
    make_path( File::Spec->catdir( $fake, 'Win32' ) );
    my $api_pm = File::Spec->catfile( $fake, 'Win32', 'API.pm' );
    open my $afh, '>', $api_pm or die "fake api: $!";
    print {$afh} <<'FAKE';
package Win32::API;
use strict;
use warnings;
our $PID;
our $CLOSED = 0;
sub new {
    my ( $class, $dll, $name ) = @_;
    return bless { name => $name }, $class;
}
sub Call {
    my $self = shift;
    my $name = $self->{name};
    if ( $name eq 'OpenProcess' ) {
        $PID = $_[2];
        return $ENV{ISSUE547_OPEN} ? 12345 : 0;
    }
    return $ENV{ISSUE547_PID_OK} ? $PID : 0 if $name eq 'GetProcessId';
    if ( $name eq 'GetExitCodeProcess' ) {
        return 0 if !$ENV{ISSUE547_CODE_OK};
        $_[1] = pack 'L', $ENV{ISSUE547_CODE};
        return 1;
    }
    return $ENV{ISSUE547_WAIT} + 0  if $name eq 'WaitForSingleObject';
    return $ENV{ISSUE547_ERROR} + 0 if $name eq 'GetLastError';
    if ( $name eq 'CloseHandle' ) { $CLOSED++; return 1 }
    die "fake Win32::API: unknown call $name\n";
}
1;
FAKE
    close $afh;

    my $script = File::Spec->catfile( $SCRATCH, 'wait-failed.pl' );
    open my $sfh, '>', $script or die "script: $!";
    print {$sfh} <<'CHILD';
use strict;
use warnings;
require Local::TempSteward;
local $^O = 'MSWin32';
my $FAILED = 4294967295;    # WAIT_FAILED, 0xFFFFFFFF
my @cases = (
    [ object0_259    => { WAIT => 0,       CODE => 259, CODE_OK => 1, OPEN => 1, PID_OK => 1 } ],
    [ timeout_nocode => { WAIT => 258,     CODE => 0,   CODE_OK => 0, OPEN => 1, PID_OK => 1 } ],
    [ failed_code7   => { WAIT => $FAILED, CODE => 7,   CODE_OK => 1, OPEN => 1, PID_OK => 1 } ],
    [ failed_259     => { WAIT => $FAILED, CODE => 259, CODE_OK => 1, OPEN => 1, PID_OK => 1 } ],
    [ failed_nocode  => { WAIT => $FAILED, CODE => 0,   CODE_OK => 0, OPEN => 1, PID_OK => 1 } ],
    [ failed_pid     => { WAIT => 258,     CODE => 259, CODE_OK => 1, OPEN => 1, PID_OK => 0 } ],
    [ absent         => { WAIT => 0, CODE => 0, CODE_OK => 0, OPEN => 0, PID_OK => 1, ERROR => 87 } ],
    [ denied         => { WAIT => 0, CODE => 0, CODE_OK => 0, OPEN => 0, PID_OK => 1, ERROR => 5 } ],
);
for my $case (@cases) {
    my ( $name, $set ) = @$case;
    $ENV{ISSUE547_ERROR} = 0;
    $ENV{ 'ISSUE547_' . $_ } = $set->{$_} for keys %$set;
    print "$name=" . Local::TempSteward::_owner_alive( 4242, undef ) . "\n";
}
print "closed=$Win32::API::CLOSED\n";
CHILD
    close $sfh;
    my $out_file = File::Spec->catfile( $SCRATCH, 'wait-failed.out' );
    my $err_file = File::Spec->catfile( $SCRATCH, 'wait-failed.err' );
    my $child = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$fake", "-I$Bin/lib", $script ],
        { env => {%ENV}, stdout => $out_file, stderr => $err_file } );
    push @children, $child;
    ok( _wait_until( 15, sub { _child_finished($child) } ),
        'WAIT_FAILED premise: the seam probe finishes inside a bound' );
    _collect($child);
    my %seen;
    for my $line ( split /\n/, _slurp($out_file) ) {
        $seen{$1} = $2 if $line =~ /\A(\w+)=(\d+)\s*\z/;
    }
    diag( 'wait seam: ' . _slurp($err_file) ) if !%seen;
    is( $seen{object0_259}, 0,
        'control: signalled reads dead even at status 259' );
    is( $seen{timeout_nocode}, 1,
        'control: a wait timeout reads alive even when the code read fails' );
    is( $seen{failed_code7}, 0,
        'issue 547: WAIT_FAILED with a real exit code reads dead - the code proves the end' );
    is( $seen{failed_259}, 1,
        'issue 547: WAIT_FAILED at 259 reads alive - ambiguous is poll again, never a guessed death' );
    is( $seen{failed_nocode}, 1,
        'issue 547: WAIT_FAILED with no exit code reads alive - no evidence is never a death' );
    is( $seen{failed_pid}, 1,
        'issue 547: a failed GetProcessId reads alive - 0 is a failed query, not a different pid, and the timed-out wait proves life' );
    is( $seen{absent}, 0,
        'control: a confirmed absent pid reads dead at the seam' );
    is( $seen{denied}, 1,
        'issue 547: ACCESS_DENIED reads alive deterministically, queryable System process or not' );
    is( $seen{closed}, 6,
        'issue 547: every opened handle was closed, failed waits and failed pid included' );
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
exact-pid taskkill fails must leave the caller exit status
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
before the start time is compared. The audit round reds two
more at the fake Win32::API seam, and only those two:
WAIT_FAILED with no exit code reads dead on no evidence, and
a failed GetProcessId (0, a failed query, not a different
pid) reads dead before the timed-out wait that proves life.
No collected dead pid is judged across a reuse window, a
ready file is judged by content, and the live-owner control
proves the steward truly polled.

=cut
