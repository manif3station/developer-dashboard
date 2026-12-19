use strict;
use warnings;
use Errno qw(EPERM);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();

# Issue 580 pins: the product TempSteward judges owner life by
# exit state, never by process-object existence.
#
# On Windows bare kill(0) tests the process object: while any
# handle stands, an exited owner reads alive for ever, its
# directories are never released and the steward leaks (the
# harness twin proved this in proof 1060). Access denied must
# read alive, but denied-is-alive must not drop identity: a
# denied pid whose start time does not match is a recycled pid,
# not the owner (Maya's 544 flag, both directions pinned where
# the leg can stage them).
#
# The registry stands in this file's own temp root, never the
# machine registry.
#
# Retargeted onto master 59830558c (Ryan ruling 19 Dec 2026,
# Tomas map 580-native-port-map): 479's native
# GoRoutine::process_running is the watch, no second Win32::API
# watch and no new dependency lands (Win32::API here only stages
# and reads held handles, as t/1188 does), and master's validated
# _release is taken whole. What remains, each pinned red on
# master where stageable: (1) POSIX EPERM reaches the start-time
# comparison, (2) a temp root containing a space is read by
# directory, never glob, every scan, (3) dead steward error logs
# judged by the watch, not bare kill(0), (4) the blind road -
# native layer unavailable refuses loudly, guesses neither life
# nor death, blind registration prunes only what needs no verdict
# and never breaks its caller; a WAIT_FAILED croak from the
# sighted native call propagates in _owner_alive and the steward,
# is no verdict for that entry in register's sweep (register
# never breaks its caller), and kill(0) is never the authority
# on either road, (5) a non-numeric or oversized pid is refused
# at _owner_alive itself. Plus the spawn-registry hole: a
# spawned, unwaited, exited owner must not read alive where it
# is waitable, in this process or its sweep - process_running
# alone answers 1 for a registered child on Windows, and a
# POSIX zombie answers kill(0).
#
# Seam, named before implementation: no product seam is asked
# for. A GoRoutine stub first in a child's path is the native
# layer: one that dies on require is blind, one whose
# process_running croaks is WAIT_FAILED, and env-named alive or
# dead answers prove kill(0) never overrules the native call.
#
# Residuals, named never silent: Windows recycled-pid identity
# (no start time there), XS other-open-errors answer 0 and its
# WAIT_FAILED error number read after CloseHandle (outside
# TempSteward, Ryan's word), Windows holders empty by
# construction (/proc only). A queryable pid 4 leg leaves the
# ACCESS_DENIED branch to the hostile read and t/1145. A
# process_exited croak beside running=1 is named unjudged:
# denied pid 4 makes that croak not-evidence on a natural
# correct shape, so loudness there cannot be pinned without
# prescribing the shape (modes are split in the stub anyway).
# Packaging: ships; Win32::API is a Windows test prereq in
# Makefile.PL and cpanfile, the XS bundle is the product's
# own built bundle, no exclusion.
#
# Fixtures are the writer scheme e-<md5_hex(path)>-<pid>, own
# user, direct child of the temp root; the sweep forged twin is
# scheme-shaped with the true digest and wrong pid, green on
# master only because validated release stands - losing it reds.
# A live-owner control proves the steward truly polled, and no
# collected dead pid is judged across a reuse window.

my $root;
BEGIN {
    $root = File::Temp::tempdir( CLEANUP => 1 );
    $ENV{TMPDIR} = $root;
    $ENV{TMP}    = $root;
    $ENV{TEMP}   = $root;
}

# One call, lib first: stacked use lib lines each unshift, so
# blib/lib would stand before lib and a stale blib copy of
# TempSteward would be judged instead of the branch's own.
# The XS still resolves from blib/arch later in the path.
use lib "$Bin/../lib", "$Bin/../blib/lib", "$Bin/../blib/arch";
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::Platform::TempSteward ();

my $TS = 'Developer::Dashboard::Platform::TempSteward';
# Only own unreaped children are ever signalled in teardown:
# a waited pid may already be reused, so it leaves this set
# the moment its exit is collected. An unreaped child cannot
# be reused, zombie on POSIX, held handle on Windows.
my %tracked;
END { _stop($_) for keys %tracked; }

sub _spawn_sleeper {
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'sleep 180' ],
        { stdin => File::Spec->devnull() } );
    $tracked{$pid} = 1;
    return $pid;
}

sub _wait_until {
    my ( $code, $seconds ) = @_;
    my $until = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $until ) {
        return 1 if $code->();
        select undef, undef, undef, 0.05;
    }
    return $code->() ? 1 : 0;
}

# Kill only if still standing, confirm exit inside a bound,
# collect, and forget the pid so teardown can never signal a
# reused one. Returns the confirmation.
sub _stop {
    my ($pid) = @_;
    return 1 if !$pid || !$tracked{$pid};
    my $exited = sub {
        eval { Developer::Dashboard::GoRoutine::process_exited($pid) } ? 1 : 0;
    };
    kill 'KILL', $pid if !$exited->();
    my $confirmed = _wait_until( $exited, 10 );
    eval { Developer::Dashboard::GoRoutine::wait_process($pid) } if $confirmed;
    delete $tracked{$pid};
    return $confirmed;
}

# The writer scheme exactly, as _entry_file names a real
# registration and master's _validated_temp_path judges it:
# the digest of the recorded path string itself, never a
# canonicalised twin, and the recorded owner pid.
sub _entry_name {
    my ( $dir, $pid ) = @_;
    require Digest::MD5;
    return 'e-' . Digest::MD5::md5_hex($dir) . "-$pid";
}

sub _entry_path {
    my ( $reg, $dir, $pid ) = @_;
    return File::Spec->catfile( $reg, _entry_name( $dir, $pid ) );
}

sub _write_entry {
    my ( $dir, $pid ) = @_;
    my $reg = $TS->registry_root;
    make_path($reg);
    my $file = _entry_path( $reg, $dir, $pid );
    open my $fh, '>', $file or die "entry: $!";
    # The product's own percent-1 encoder: a raw path under
    # the format marker would decode a %HH sequence in the
    # temp root as a different directory.
    my $encoded = $TS->can('_encode_entry_value')->($dir);
    print {$fh} "format=percent-1\npath=$encoded\npid=$pid\n";
    close $fh;
    return $file;
}

my @child_inc = ( "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch" );

sub _spawn_tracked {
    my ( $argv, $opts ) = @_;
    my $pid = Developer::Dashboard::GoRoutine::spawn( $argv, $opts );
    $tracked{$pid} = 1;
    return $pid;
}

sub _finished {
    my ($pid) = @_;
    return sub { eval { Developer::Dashboard::GoRoutine::process_exited($pid) } ? 1 : 0 };
}

sub _slurp {
    my ($file) = @_;
    open my $fh, '<', $file or return '';
    local $/;
    my $text = <$fh> // '';
    close $fh;
    return $text;
}

# Registry records by directory reading, never glob: this
# file must count what truly stands under a root containing
# a space, where glob sees nothing (the 547 lesson).
sub _record_files {
    my ($reg) = @_;
    opendir my $dh, $reg or return ();
    my @names = grep { /\Ae-/ } readdir $dh;
    closedir $dh;
    return map { File::Spec->catfile( $reg, $_ ) } @names;
}

sub _write_entry_at {
    my ( $file, $dir, $pid, $starttime ) = @_;
    open my $fh, '>', $file or die "entry $file: $!";
    print {$fh} "format=percent-1\n";
    print {$fh} 'path=' . $TS->can('_encode_entry_value')->($dir) . "\n";
    print {$fh} "pid=$pid\n";
    print {$fh} "starttime=$starttime\n" if defined $starttime;
    close $fh;
    return $file;
}

# A pid no process can ever be given on this leg: one past
# the kernel pid_max where /proc names it, else 999999,
# above the macOS maximum pid of 99999 (the standing shape
# in t/1008). Unlike a collected pid or a merely absent one,
# it cannot be allocated to a living stranger between the
# staging and the judgement, so a pid-only fixture (a steward
# error log carries no start time) is deterministic.
sub _absent_pid {
    if ( open my $fh, '<', '/proc/sys/kernel/pid_max' ) {
        my $max = <$fh>;
        close $fh;
        return $1 + 1 if defined $max && $max =~ /\A(\d+)/;
    }
    return 999999;
}

sub _torn_record {
    my ( $reg, $name, $aged ) = @_;
    $name //= '/torn'; $aged //= 1;
    my $file = _entry_path( $reg, $name, 999999 );
    open my $fh, '>', $file or die "torn $file: $!";
    print {$fh} "format=percent-1\npath=$name\n";
    close $fh;
    if ($aged) { my $old = time() - 3600; utime $old, $old, $file or die "utime $file: $!"; }
    return $file;
}

# Native-layer stubs first in a child's path. Blind: GoRoutine
# dies on require, exactly an absent XS - no steward can be
# spawned through a module that will not load, so that is named,
# not pinned as an observation. Sighted-but-failing: spawn is
# recorded and process_running answers by DD580_NATIVE - croak
# (WAIT_FAILED, the XS shape), alive, dead or undef - so kill(0)
# can be proved never the authority in either direction.
my %STUB_LIB;

sub _stub_lib {
    my ($kind) = @_;
    return $STUB_LIB{$kind} if $STUB_LIB{$kind};
    my $lib = File::Spec->catdir( $root, "$kind-lib" );
    make_path( File::Spec->catdir( $lib, 'Developer', 'Dashboard' ) );
    my $file = File::Spec->catfile( $lib, 'Developer', 'Dashboard', 'GoRoutine.pm' );
    open my $fh, '>', $file or die "stub: $!";
    if ( $kind eq 'blind' ) {
        print {$fh} "die \"native GoRoutine layer staged unavailable for issue 580\\n\";\n";
    }
    else {
        print {$fh} <<'STUB';
package Developer::Dashboard::GoRoutine;
use strict;
use warnings;
sub spawn {
    if ( my $log = $ENV{DD580_SPAWN_LOG} ) {
        open my $fh, '>>', $log or die "spawn log: $!";
        print {$fh} "spawn\n";
        close $fh;
    }
    return 999999;
}
sub process_exited {
    my $mode = $ENV{DD580_EXITED} // $ENV{DD580_NATIVE} // 'croak';
    die "unable to inspect GoRoutine child process (Windows error 6)\n"
      if $mode eq 'croak';
    return 1 if $mode eq 'exited';
    return 0;
}
sub is_spawn_child { return $ENV{DD580_SPAWN_CHILD} ? 1 : 0 }
sub reap_child { return 0 }
sub release_child { return 0 }
sub reap_any_exited { return () }
sub wait_process { return 0 }
sub process_running {
    my $mode = $ENV{DD580_NATIVE} // 'croak';
    return 1 if $mode eq 'alive';
    return 0 if $mode eq 'dead';
    return undef if $mode eq 'undef';
    die "unable to inspect GoRoutine child process (Windows error 6)\n";
}
1;
STUB
    }
    close $fh;
    return $STUB_LIB{$kind} = $lib;
}

# One _owner_alive verdict in a child under a named stub and
# native mode, $^O localised to MSWin32. Returns out and err.
sub _stub_verdict {
    my ( $name, $kind, $mode, $pid ) = @_;
    my $out_file = File::Spec->catfile( $root, "$name.out" );
    my $err_file = File::Spec->catfile( $root, "$name.err" );
    my $child = _spawn_tracked(
        [   $^X, '-I' . _stub_lib($kind), @child_inc,
            '-MDeveloper::Dashboard::Platform::TempSteward', '-e',
            'local $^O = q{MSWin32};'
              . ' print Developer::Dashboard::Platform::TempSteward::_owner_alive($ENV{DD580_PID})'
              . ' ? qq{ALIVE\n} : qq{DEAD\n}' ],
        { env => { %ENV, DD580_NATIVE => $mode, DD580_PID => $pid },
          stdin => File::Spec->devnull(), stdout => $out_file, stderr => $err_file } );
    my $done = _wait_until( _finished($child), 20 );
    _stop($child);
    return ( $done, _slurp($out_file), _slurp($err_file) );
}

# --- Controls on every leg ------------------------------------
{
    my $live = _spawn_sleeper();
    ok( $TS->can('_owner_alive')->($live), 'control: a live owner reads alive' );
    ok( _stop($live), 'control premise: the owner exit is confirmed and collected' );

    # A collected pid is the system's again the moment it is
    # collected, and on a busy Windows leg it may already be
    # a living stranger: judging that one number across a
    # ten-second poll is a false red waiting for a reuse.
    # Judge immediately, and re-stage if the number was
    # taken. A watch that keeps every dead owner alive reds
    # every attempt; only a reuse can spoil one.
    my $dead_read = !$TS->can('_owner_alive')->($live) ? 1 : 0;
    for my $attempt ( 2 .. 5 ) {
        last if $dead_read;
        my $again = _spawn_sleeper();
        _stop($again);
        $dead_read = !$TS->can('_owner_alive')->($again) ? 1 : 0;
        diag("collected pid read alive, re-staged (attempt $attempt)") if !$dead_read;
    }
    ok( $dead_read,
        'control: an exited owner with no handle standing reads dead' );
}

# Spawned, unwaited, exited: waitable, so never alive. Windows
# process_running answers 1 for a registered child until waited
# on, and a POSIX zombie answers kill(0); process_exited
# (WNOWAIT / signalled) is the evidence either way. Red on
# master on both roads. The in-process Windows sweep below is
# the same hole where it bites a release.
{
    my $zombie = _spawn_sleeper();
    kill 'KILL', $zombie;
    ok( _wait_until( _finished($zombie), 10 ),
        'zombie premise: the spawned owner exited, nothing waited on it' );
    ok( !$TS->can('_owner_alive')->($zombie),
        'a spawned unwaited exited owner reads dead where waitable, never alive' );
    _stop($zombie);
}

# Fix 5: _owner_alive is the choke point. A non-numeric pid
# numifies - abc to the process group, $$ . q{x} to this process -
# and an oversized one truncates in the XS DWORD cast.
{
    local $SIG{__WARN__} = sub { };
    my $watch = $TS->can('_owner_alive');
    # Master dies inside kill on a non-numeric pid; a refusal is
    # a returned 0, so a death reds the cell, never the file.
    my $alive = sub { my $v = eval { $watch->( $_[0] ) }; return $@ ? 1 : $v };
    ok( !$alive->('abc'),        'a non-numeric pid is refused, never the process group' );
    ok( !$alive->($$ . q{x}),       'a pid with a tail is refused, never numified' );
    ok( !$alive->(" $$"),       'a pid with leading space is refused' );
    ok( !$alive->(-1),           'a negative pid is refused' );
    ok( !$alive->(4294967296),   'a pid past the DWORD range is refused, never truncated' );
    ok( !$alive->(4294967295),   '4294967295 refused, never pid -1 after pid_t truncation' );
    ok( !$alive->(2147483648),   'past INT_MAX refused, the bound the XS itself carries' );
    ok( !$alive->(0) && !$alive->(undef), 'control: zero and undef stay refused' );
}

if ( $^O eq 'MSWin32' ) {
    my $api = eval {
        require Win32::API;
        +{
            open  => Win32::API->new( 'kernel32', 'OpenProcess', 'NIN', 'Q' ),
            code  => Win32::API->new( 'kernel32', 'GetExitCodeProcess', 'QP', 'I' ),
            close => Win32::API->new( 'kernel32', 'CloseHandle', 'Q', 'I' ),
            err   => Win32::API->new( 'kernel32', 'GetLastError', '', 'N' ),
        };
    };
    ok( $api && $api->{open}, 'windows premise: kernel32 process query imports' )
      or BAIL_OUT('Win32::API unavailable on the Windows leg is a failure, not a skip');

    my $exit_code = sub {
        my ($handle) = @_;
        my $buf = pack 'L', 0;
        return $api->{code}->Call( $handle, $buf ) ? unpack( 'L', $buf ) : undef;
    };
    # Owner whose handle this test holds open past its exit:
    # the exact 1060 shape, staged for real.
    my $held_owner = sub {
        my $pid    = _spawn_sleeper();
        my $handle = $api->{open}->Call( 0x1000, 0, $pid );
        die "OpenProcess owner failed" if !$handle;
        return ( $pid, $handle );
    };

    # An owner that stands until released, then exits with a
    # named code. Above 255 the status goes through
    # ExitProcess itself, so 259 is the process exit status
    # whole, never whatever a C runtime exit kept of it.
    my $spawn_releasable = sub {
        my ( $name, $code ) = @_;
        my $ready   = File::Spec->catfile( $root, "$name.ready" );
        my $release = File::Spec->catfile( $root, "$name.release" );
        my $body    = join( "\n",
            'open my $fh, ">", $ENV{DD580_READY} or die $!;',
            'print {$fh} "$$\n"; close $fh;',
            'my $end = time() + 180;',
            'while ( !-f $ENV{DD580_RELEASE} && time() < $end )'
              . ' { select undef, undef, undef, 0.1 }',
            'my $status = $ENV{DD580_EXIT_CODE} // 7;',
            'if ( $status > 255 ) { require Win32::API;'
              . ' my $exit = Win32::API->new( q{kernel32}, q{ExitProcess}, q{N}, q{V} );'
              . ' die q{ExitProcess import failed} if !$exit; $exit->Call($status) }',
            'exit $status;',
        );
        my $pid = _spawn_tracked(
            [ $^X, '-e', $body ],
            {   env => { %ENV, DD580_READY => $ready,
                           DD580_RELEASE => $release, DD580_EXIT_CODE => $code },
                stdin  => File::Spec->devnull(),
                stdout => File::Spec->catfile( $root, "$name.out" ),
                stderr => File::Spec->catfile( $root, "$name.err" ),
            } );
        # Asserted, never merely waited for: an owner dead at
        # staging would let the blind and 259 cells judge a
        # process that never stood living. The wait is for the
        # content, never existence: the child creates the file
        # before it prints, so a file standing empty or half
        # written under load would false-red a premise whose
        # owner is in fact standing (Maya's re-attack).
        my $ready_ok = _wait_until( sub { _slurp($ready) =~ /\A$pid\s*\z/ }, 15 );
        ok( $ready_ok && !_finished($pid)->(),
            "$name premise: the owner reported ready under its own pid and stands living" );
        return ( $pid, $release );
    };

    # A steward in an isolated stage, as _ensure_steward
    # launches it, with an optional include directory first in
    # its path (the blind stub). Returns steward, directory,
    # and its combined log file.
    my $spawn_steward_at = sub {
        my ( $name, $owner, $extra_inc ) = @_;
        my $stage = File::Spec->catdir( $root, $name );
        my $dir   = File::Spec->catdir( $stage, 'owned-dir' );
        my $reg   = File::Spec->catdir( $stage, 'dd-harness-temp-registry' );
        make_path($dir);
        make_path($reg);
        _write_entry_at( _entry_path( $reg, $dir, $owner ), $dir, $owner );
        my $log = File::Spec->catfile( $root, "$name-steward.log" );
        my $pid = _spawn_tracked(
            [ $^X, ( defined $extra_inc ? "-I$extra_inc" : () ), @child_inc,
              '-MDeveloper::Dashboard::Platform::TempSteward', '-e',
              'Developer::Dashboard::Platform::TempSteward::steward_main()' ],
            {   env => { %ENV, TMPDIR => $stage, TMP => $stage, TEMP => $stage,
                           DD_PRODUCT_STEWARD_CHILD => 1,
                           DD_PRODUCT_STEWARD_OWNER_PID => $owner,
                           DD_PRODUCT_STEWARD_OWNER_STARTTIME => '' },
                stdin => File::Spec->devnull(), stdout => $log, stderr => $log,
            } );
        return ( $pid, $dir, $log );
    };

    {
        my ( $pid, $handle ) = $held_owner->();
        kill 'KILL', $pid;
        # Termination window (proof 1186, cells 7 and 27):
        # TerminateProcess is asynchronous, and Windows sets
        # the exit code before it signals the process object,
        # so a code-only premise can pass while the object
        # stands unsignalled. The watch gives the signal
        # priority over the code (the 259 discipline) and
        # rightly answers alive until signalled; a single-shot
        # verdict in that window reds a sound watch. So the
        # premise is code AND signalled (_finished is
        # process_exited: SYNCHRONIZE plus a zero wait).
        # Signalled is monotonic, so the single shot below
        # must read dead, and an alive-for-ever watch still
        # reds. The steward and closure premises carry the
        # same pair.
        ok( _wait_until( sub { ( $exit_code->($handle) // 259 ) != 259 }, 10 )
              && _wait_until( _finished($pid), 10 ),
            'handle premise: the owner has exited and its object is signalled, exit state read from the held handle' );
        ok( kill( 0, $pid ),
            'handle premise: bare kill 0 still sees the process object' );
        ok( !$TS->can('_owner_alive')->($pid),
            'exited owner with a handle standing reads dead, never alive for ever' );

        # Error log of that dead steward is dropped by the sweep.
        my $reg = $TS->registry_root;
        make_path($reg);
        my $err = File::Spec->catfile( $reg, "steward-$pid.err" );
        open my $efh, '>', $err or die $!;
        print {$efh} "dead\n";
        close $efh;
        my $sweep_dir = File::Spec->catdir( $root, 'sweep-owned' );
        make_path($sweep_dir);
        my $entry = _write_entry( $sweep_dir, $pid );
        $TS->can('_sweep')->(undef);
        ok( !-e $err, 'dead steward error log dropped even with a handle standing' );
        ok( !-d $sweep_dir && !-e $entry,
            'sweep releases a dead owner entry and directory with a handle standing' );
        $api->{close}->Call($handle);
        _stop($pid);
    }

    {
        # Whole steward: registered directory released and the
        # steward itself exits, bounded, handle standing.
        my ( $pid, $handle ) = $held_owner->();
        my $dir = File::Spec->catdir( $root, 'owned-dir' );
        make_path($dir);
        _write_entry( $dir, $pid );
        # The steward child counts its own polls: a fixed
        # sleep before the live-owner assertion proves only
        # that time passed, not that the steward started,
        # polled, and left the directory standing on a real
        # alive verdict. The wrapper records and delegates;
        # every verdict is the product watch's own.
        my $polls = File::Spec->catfile( $root, 'steward-polls.log' );
        my $script = File::Spec->catfile( $root, 'counting-steward.pl' );
        open my $sfh, '>', $script or die "script: $!";
        print {$sfh} <<'CHILD';
use strict;
use warnings;
require Developer::Dashboard::Platform::TempSteward;
my $orig = \&Developer::Dashboard::Platform::TempSteward::_owner_alive;
no warnings 'redefine';
*Developer::Dashboard::Platform::TempSteward::_owner_alive = sub {
    my $verdict = $orig->(@_);
    if ( open my $fh, '>>', $ENV{DD580_POLLS} ) {
        print {$fh} "poll $verdict\n";
        close $fh;
    }
    return $verdict;
};
Developer::Dashboard::Platform::TempSteward::steward_main();
CHILD
        close $sfh;
        my $steward = _spawn_tracked(
            [ $^X, @child_inc, $script ],
            { env => { %ENV, DD_PRODUCT_STEWARD_CHILD => 1,
                       DD_PRODUCT_STEWARD_OWNER_PID => $pid,
                       DD_PRODUCT_STEWARD_OWNER_STARTTIME => '',
                       DD580_POLLS => $polls },
              stdin  => File::Spec->devnull(),
              stdout => File::Spec->catfile( $root, 'counting-steward.out' ),
              stderr => File::Spec->catfile( $root, 'counting-steward.err' ) } );
        my $alive_polls = sub {
            scalar grep { /\Apoll 1\z/ } split /\n/, _slurp($polls);
        };
        ok( _wait_until( sub { $alive_polls->() >= 3 }, 20 ),
            'steward premise: the steward truly polled a living owner at least three times' );
        ok( !_finished($steward)->() && -d $dir,
            'steward control: a live owner is never released early, steward still standing' );
        kill 'KILL', $pid;
        ok( _wait_until( sub { ( $exit_code->($handle) // 259 ) != 259 }, 10 )
              && _wait_until( _finished($pid), 10 ),
            'steward premise: owner exited and signalled under the held handle' );
        ok( _wait_until( sub { !-d $dir }, 20 ),
            'steward releases the dead owner directory within bounded polls' );
        ok( _wait_until(
                sub { eval { Developer::Dashboard::GoRoutine::process_exited($steward) } },
                20 ),
            'steward itself exits, never leaks polling a dead owner' );
        _stop($steward);
        $api->{close}->Call($handle);
        _stop($pid);
    }

    {
        # Exit status 259 whole (547): GetExitCodeProcess
        # answers 259 for a running process and for one that
        # exited with status 259, so a watch judging the code
        # alone keeps a dead owner alive while a handle stands
        # - the circular wait again, for one status. The
        # signalled process must read dead, its steward exit
        # bounded, its directory go.
        my ( $pid, $release ) = $spawn_releasable->( 'status-259', 259 );
        my $handle = $api->{open}->Call( 0x1000, 0, $pid );
        ok( $handle, '259 premise: this test holds its own handle before the release' );
        my ( $steward, $dir ) = $spawn_steward_at->( 'status-259', $pid );
        open my $rfh, '>', $release or die $!;
        close $rfh;
        ok( _wait_until( _finished($pid), 15 ),
            '259 premise: the owner exited, nothing collected' );
        is( $exit_code->($handle), 259,
            '259 premise: its retained exit status is 259, the one STILL_ACTIVE cannot tell from life' );
        ok( _wait_until( sub { !$TS->can('_owner_alive')->($pid) }, 10 ),
            'an owner that exited with status 259 reads dead, the signalled process, never the code alone' );
        ok( _wait_until( _finished($steward), 20 ),
            'its steward exits inside a bound while the handle is still held' );
        ok( !-d $dir, 'and the registered directory is released, not kept by a status' );
        _stop($steward);
        $api->{close}->Call($handle) if $handle;
        _stop($pid);
    }

    {
        # A blind steward whole (547): the dying stub first in
        # its path, a living owner. No kill(0) fallback (the
        # circular wait), no alive for ever, no guessed death:
        # it exits inside a bound, loudly, directory standing.
        my ( $pid, $release ) = $spawn_releasable->( 'blind-owner', 7 );
        my ( $steward, $dir, $log ) =
          $spawn_steward_at->( 'blind-steward', $pid, _stub_lib('blind') );
        ok( _wait_until( _finished($steward), 20 ),
            'a steward without the native layer exits inside a bound, never polls blind for ever' );
        like( _slurp($log), qr/native|watch/i,
            'and its refusal is loud, naming the native layer or the watch' );
        ok( -d $dir, 'and no death is guessed, the living owner directory stands' );
        _stop($steward);
        open my $rfh, '>', $release or die $!;
        close $rfh;
        _stop($pid);
    }

    {
        # Handle closure: a watch that opens the owner and
        # keeps the handle would itself keep the exited
        # object standing. This test's own handle and the
        # spawn registry's are accounted for, and no steward
        # stands here - but a collected number may be reused
        # in the gap, or a stranger on a busy leg may hold a
        # handle this file cannot account for, and either
        # false-reds a single staging. So re-stage: a watch
        # that leaks its handle in this process keeps every
        # object standing and reds every attempt, while a
        # reuse or a foreign handle spoils only its own.
        my ( $premise, $judged, $gone ) = ( 0, 0, 0 );
        for my $attempt ( 1 .. 3 ) {
            last if $gone;
            my ( $pid, $handle ) = $held_owner->();
            kill 'KILL', $pid;
            # Code and signalled, as the handle premise above:
            # the loop re-stages only on a standing object, so
            # a transient alive verdict in the termination
            # window would otherwise be kept for ever.
            $premise = _wait_until(
                sub { ( $exit_code->($handle) // 259 ) != 259 }, 10 )
              && _wait_until( _finished($pid), 10 );
            $judged = !$TS->can('_owner_alive')->($pid) ? 1 : 0;
            $api->{close}->Call($handle);
            _stop($pid);    # collects, releasing the registry handle
            $gone = _wait_until( sub { !kill( 0, $pid ) }, 3 );
            diag("closure object still stood, re-staged (attempt $attempt)")
              if !$gone && $attempt < 3;
        }
        ok( $premise, 'closure premise: the owner exited and signalled under the held handle' );
        ok( $judged, 'closure: the watch judges the held owner dead' );
        ok( $gone,
            'closure: the object is gone once the known handles close, the watch kept none' );
    }

    {
        # Pid 4, the System process, stands on every Windows
        # leg: denied or queryable, it must read alive. No
        # skip, no conditional - a denied-is-dead fix fails
        # here wherever the leg denies the query. The probe
        # carries the watch's own mask, SYNCHRONIZE (0x00100000)
        # only, as the XS opens it, so the diag names the
        # road the watch itself took: ACCESS_DENIED (5) where
        # the leg denies it, queryable where it does not, and
        # a queryable leg leaves the denied branch to the
        # hostile read (header residual).
        my $h = $api->{open}->Call( 0x00100000, 0, 4 );
        my $e = $h ? 0 : $api->{err}->Call();
        $api->{close}->Call($h) if $h;
        diag( $h ? 'pid 4 queryable on this leg' : "pid 4 query error $e on this leg" );
        ok( $TS->can('_owner_alive')->(4),
            'pid 4 reads alive unconditionally, denied is never a death' );
    }
}
else {
    # POSIX identity controls, unchanged behaviour.
    my $live = _spawn_sleeper();
    my $start = $TS->can('_starttime')->($live);
    SKIP: {
        skip 'no /proc start time on this leg', 2 if !defined $start;
        ok( $TS->can('_owner_alive')->( $live, $start ),
            'posix: matching start time reads alive' );
        ok( !$TS->can('_owner_alive')->( $live, $start + 1 ),
            'posix: a recycled pid, start time moved, is refused' );
    }

    # EPERM, both directions, staged for real. As root, a child
    # drops to nobody and judges a root-owned sleeper; as a
    # normal user, pid 1 is the denied shape where the leg
    # denies it.
    my $probe = File::Spec->catfile( $root, 'eperm-probe.pl' );
    open my $pfh, '>', $probe or die $!;
    print {$pfh} <<'PROBE';
use strict; use warnings; use Errno qw(EPERM); use POSIX ();
my ($pid) = @ARGV;
# Load before dropping: the checkout may not be readable by
# nobody, and the denial under test is the signal, not the file.
require Developer::Dashboard::Platform::TempSteward;
if ( $> == 0 ) { POSIX::setgid(65534); POSIX::setuid(65534); }
my $TS = 'Developer::Dashboard::Platform::TempSteward';
my $k = kill 0, $pid; my $e = $! + 0;
my $start = $TS->can('_starttime')->($pid);
print "eperm=", ( !$k && $e == EPERM ? 1 : 0 ), "\n";
print "start=", ( defined $start ? $start : '' ), "\n";
print "alive=", ( $TS->can('_owner_alive')->($pid) ? 1 : 0 ), "\n";
print "alive_wrong=",
  ( defined $start && $TS->can('_owner_alive')->( $pid, $start + 1 ) ? 1 : 0 ), "\n";
PROBE
    close $pfh;
    my $target = $> == 0 ? $live : 1;
    my $out = File::Spec->catfile( $root, 'eperm.out' );
    my $child = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch", $probe, $target ],
        { stdout => $out, stderr => $out } );
    $tracked{$child} = 1;
    my $probe_done = _wait_until(
        sub { eval { Developer::Dashboard::GoRoutine::process_exited($child) } }, 20 );
    ok( $probe_done, 'eperm premise: the probe finishes inside its deadline' );
    _stop($child);
    my %r;
    if ( open my $fh, '<', $out ) {
        while (<$fh>) { $r{$1} = $2 if /\A([a-z_]+)=(.*)\n?\z/; }
        close $fh;
    }
    SKIP: {
        skip 'this leg cannot stage a real EPERM owner; residual named on issue 580', 3
          if !$r{eperm};
        ok( $r{eperm}, 'eperm premise: kill 0 is really denied for this owner' );
        ok( $r{alive}, 'denied reads alive: EPERM is never a death' );
        skip 'start time unreadable for the denied pid', 1 if $r{start} eq '';
        ok( !$r{alive_wrong},
            'denied-is-alive keeps identity: a denied recycled pid is still refused' );
    }
    _stop($live);
}

# --- The 547 lessons, every leg -------------------------------

# Blind and WAIT_FAILED at the seam, every leg, $^O localised.
# Blind (require dies) and a sighted croak must both refuse
# loudly with no verdict, for a living pid and an absent one
# alike - kill(0) would answer both, and is never the
# authority. Env-named native answers prove the converse.
{
    my ( $done, $out, $err ) = _stub_verdict( 'blind-seam', 'blind', 'croak', $$ );
    ok( $done && $out !~ /ALIVE|DEAD/,
        'the blind watch answers neither alive nor dead in silence' );
    like( $err, qr/native|watch/i, 'it refuses loudly, naming the native layer or the watch' );

    ( $done, $out, $err ) = _stub_verdict( 'croak-live', 'native', 'croak', $$ );
    ok( $done && $out !~ /ALIVE|DEAD/ && $err =~ /unable|watch/i,
        'WAIT_FAILED for a living pid propagates loud, kill 0 never answers alive for it' );
    ( $done, $out, $err ) = _stub_verdict( 'croak-absent', 'native', 'croak', 999998 );
    ok( $done && $out !~ /ALIVE|DEAD/ && $err =~ /unable|watch/i,
        'WAIT_FAILED for an absent pid propagates loud, kill 0 never answers dead for it' );
    ( $done, $out, $err ) = _stub_verdict( 'native-undef', 'native', 'undef', $$ );
    ok( $done && $out !~ /ALIVE|DEAD/ && $err =~ /native|watch|unable/i,
        'a native call answering nothing refuses loud, no verdict, never a kill 0 fallback' );
    ( $done, $out ) = _stub_verdict( 'native-alive', 'native', 'alive', 999998 );
    is( $out, "ALIVE\n", 'control: the native alive answer stands over an absent pid' );
    ( $done, $out ) = _stub_verdict( 'native-dead', 'native', 'dead', $$ );
    is( $out, "DEAD\n", 'control: the native dead answer stands over a living pid' );
}

# WAIT_FAILED in the steward whole, every leg: croak propagates,
# bounded loud exit, directory standing. A steward catching it
# and polling for ever, or exiting silent, reds.
{
    my $stage = File::Spec->catdir( $root, 'croak-steward' );
    my $reg = File::Spec->catdir( $stage, 'dd-harness-temp-registry' );
    my $dir = File::Spec->catdir( $stage, 'owned-dir' );
    make_path($reg); make_path($dir);
    _write_entry_at( _entry_path( $reg, $dir, $$ ), $dir, $$ );
    my $log = File::Spec->catfile( $root, 'croak-steward.log' );
    my $child = _spawn_tracked(
        [ $^X, '-I' . _stub_lib('native'), @child_inc,
          '-MDeveloper::Dashboard::Platform::TempSteward', '-e',
          'local $^O = q{MSWin32}; Developer::Dashboard::Platform::TempSteward::steward_main()' ],
        { env => { %ENV, TMPDIR=>$stage, TMP=>$stage, TEMP=>$stage, DD580_NATIVE=>'croak',
                   DD_PRODUCT_STEWARD_CHILD=>1, DD_PRODUCT_STEWARD_OWNER_PID=>$$,
                   DD_PRODUCT_STEWARD_OWNER_STARTTIME=>'' },
          stdin=>File::Spec->devnull(), stdout=>$log, stderr=>$log } );
    ok( _wait_until( _finished($child), 10 ),
        'a WAIT_FAILED steward exits inside a bound, never polls for ever' );
    like( _slurp($log), qr/unable|native|watch/i, 'and loudly' );
    ok( -d $dir, 'and releases nothing without a verdict' );
    _stop($child);
}

# Blind and WAIT_FAILED registration still prune what needs no
# liveness verdict, every leg. A gone record and an aged torn
# record need no owner verdict; a standing directory, whatever
# its dead-looking owner, is never released without one.
# Register must not die or break its caller on either road -
# blind (the unguarded require in _ensure_steward dies there on
# master) or a WAIT_FAILED croak inside the sweep, which is no
# verdict for that entry, never the caller's failure. The fresh
# registration is recorded. No steward can spawn through a
# module that will not load; under a transient croak the steward
# start is unjudged here, named. The child leaves by _exit,
# skipping the END drop as an abnormal end would.
for my $case ( [ 'blind', 'blind' ], [ 'croak', 'native' ] ) {
    my ( $name, $kind ) = @$case;
    my $stage    = File::Spec->catdir( $root, "$name-prune" );
    my $reg      = File::Spec->catdir( $stage, 'dd-harness-temp-registry' );
    my $standing = File::Spec->catdir( $stage, 'standing-dir' );
    my $fresh    = File::Spec->catdir( $stage, 'fresh-dir' );
    make_path($reg);
    make_path($standing);
    make_path($fresh);
    my $gone_dir = File::Spec->catdir( $stage, 'already-removed-dir' );
    my $gone_record =
      _write_entry_at( _entry_path( $reg, $gone_dir, 999999 ), $gone_dir, 999999 );
    my $standing_record =
      _write_entry_at( _entry_path( $reg, $standing, 999998 ), $standing, 999998 );
    my $torn_record = _torn_record($reg);
    my $err_log = File::Spec->catfile( $reg, 'steward-999998.err' );
    open my $efh, '>', $err_log or die $!; print {$efh} "x\n"; close $efh;

    my $script = File::Spec->catfile( $root, "$name-register.pl" );
    open my $sfh, '>', $script or die "script: $!";
    print {$sfh} <<'CHILD';
use strict;
use warnings;
use POSIX ();
require Developer::Dashboard::Platform::TempSteward;
local $^O = 'MSWin32';
Developer::Dashboard::Platform::TempSteward::register( $ENV{DD580_FRESH_DIR} );
open my $fh, '>', $ENV{DD580_MARKER} or die $!;
print {$fh} "registered\n";
close $fh;
POSIX::_exit(0);
CHILD
    close $sfh;
    my $marker = File::Spec->catfile( $root, "$name-register.done" );
    my $child = _spawn_tracked(
        [ $^X, '-I' . _stub_lib($kind), @child_inc, $script ],
        {   env => { %ENV, TMPDIR => $stage, TMP => $stage, TEMP => $stage,
                       DD580_NATIVE => 'croak',
                       DD580_FRESH_DIR => $fresh, DD580_MARKER => $marker },
            stdin  => File::Spec->devnull(),
            stdout => File::Spec->catfile( $root, "$name-register.out" ),
            stderr => File::Spec->catfile( $root, "$name-register.err" ),
        } );
    ok( _wait_until( _finished($child), 20 ),
        "$name registration premise: the child finishes inside a bound" );
    _stop($child);
    is( _slurp($marker), "registered\n",
        "$name register does not die or break its caller" );
    ok( !-e $gone_record,
        "$name registration prunes a record whose directory is gone, no verdict needed" );
    ok( !-e $torn_record,
        "$name: and an aged torn record, on the same age gate as the sighted sweep" );
    ok( -d $standing && -e $standing_record,
        "$name: and no standing directory is released without a verdict, whatever its owner" );
    my @fresh_records = grep {
        my $entry = $TS->can('_read_entry')->($_);
        $entry && $entry->{path} eq $fresh
    } _record_files($reg);
    is( scalar @fresh_records, 1, "$name: the fresh registration is recorded" );
    ok( -d $fresh, "$name: and its directory stands" );
    ok( -e $err_log, "$name: the steward error log stands, no verdict no guess, caller unbroken" );
}

# EPERM is existence, not identity (547), deterministically.
# A real other-uid pid is not stageable on demand, so the seam
# is kill itself, in a child: the override is installed before
# the module compiles, answers EPERM for the named pid only,
# and every other fact is real - the child's own /proc start
# time, a pid with no /proc entry, the module's own
# comparison. The real-EPERM cells above stand beside it; this
# one cannot skip for want of another uid.
SKIP: {
    skip 'the deterministic EPERM road needs /proc; the Windows watch is judged above', 5
      if $^O eq 'MSWin32' || !defined $TS->can('_starttime')->($$);

    my $script = File::Spec->catfile( $root, 'eperm-seam.pl' );
    open my $sfh, '>', $script or die "script: $!";
    print {$sfh} <<'CHILD';
use strict;
use warnings;
BEGIN {
    require Errno;
    Errno->import('EPERM');
    *CORE::GLOBAL::kill = sub {
        my ( $signal, @pids ) = @_;
        if (   defined $signal && $signal eq '0'
            && $ENV{DD580_FAKE_EPERM_PID}
            && grep { $_ == $ENV{DD580_FAKE_EPERM_PID} } @pids )
        {
            $! = EPERM();
            return 0;
        }
        return CORE::kill( $signal, @pids );
    };
}
require Developer::Dashboard::Platform::TempSteward;
my $TS   = 'Developer::Dashboard::Platform::TempSteward';
my $real = $TS->can('_starttime')->($$);
die "no start time for $$\n" if !defined $real;
$ENV{DD580_FAKE_EPERM_PID} = $$;
my $refused = !kill( 0, $$ ) && $! == Errno::EPERM() ? 1 : 0;
print "eperm=$refused\n";
print 'mismatch=' . $TS->can('_owner_alive')->( $$, $real + 1 ) . "\n";
print 'match=' . $TS->can('_owner_alive')->( $$, $real ) . "\n";
print 'unrecorded=' . $TS->can('_owner_alive')->( $$, undef ) . "\n";
# One past pid_max, never a merely absent number the kernel
# could hand to a stranger before the call below, whose
# readable start time would then red the unreadable cell.
open my $mfh, '<', '/proc/sys/kernel/pid_max' or die "pid_max: $!";
my $absent = (<$mfh> =~ /(\d+)/)[0] + 1;
close $mfh;
$ENV{DD580_FAKE_EPERM_PID} = $absent;
print 'unreadable=' . $TS->can('_owner_alive')->( $absent, $real ) . "\n";
CHILD
    close $sfh;
    my $out_file = File::Spec->catfile( $root, 'eperm-seam.out' );
    my $err_file = File::Spec->catfile( $root, 'eperm-seam.err' );
    my $child = _spawn_tracked(
        [ $^X, @child_inc, $script ],
        { stdin => File::Spec->devnull(), stdout => $out_file, stderr => $err_file } );
    _wait_until( _finished($child), 20 );
    _stop($child);
    my %seen;
    for my $line ( split /\n/, _slurp($out_file) ) {
        $seen{$1} = $2 if $line =~ /\A(\w+)=(\d+)\s*\z/;
    }
    diag( 'eperm seam: ' . _slurp($err_file) ) if !%seen;
    is( $seen{eperm}, 1,
        'eperm premise: kill 0 on the staged pid is refused with EPERM, its /proc start time readable' );
    is( $seen{mismatch}, 0,
        'EPERM with a different start time reads dead, a recycled pid is not the recorded owner' );
    is( $seen{match}, 1,
        'EPERM with the recorded start time reads alive, unsignallable is never a death' );
    is( $seen{unrecorded}, 1,
        'EPERM with no recorded start time keeps the alive fallback' );
    is( $seen{unreadable}, 1,
        'EPERM with no readable start time keeps the alive fallback, no comparison, no guessed death' );
}

# A registry under a temp root containing a space (547). Core
# glob splits its pattern on whitespace, so every glob scan -
# entries, aged prune, the release's own record removal, dead
# steward logs, and the END entry drop below - sees nothing
# there: a dead run's directory is never released, on exactly
# the boxes whose temp path carries a space. The same staging
# runs under a plain root as the control, so a path failure
# can never be mistaken for a pruning failure. The sweep runs
# in a child whose temp root is the stage; the living owner is
# this process, the dead one exited first (held against reuse
# on Windows; on POSIX identity by start time or a pid no
# process can be given, and the pid-only error log always the
# latter there - a collected number carried across two sweeps
# may be a living stranger by the second, PR 614).
{
    my $dead = _spawn_sleeper();
    my ( $dead_handle, $close_handle, $dead_start, $err_pid );
    if ( $^O eq 'MSWin32' ) {

        # This test's own OpenProcess handle, opened while
        # the owner lives and held explicitly across both
        # sweeps and the END child (Maya's re-attack), never
        # the spawn registry's: that registry falls back to
        # no handle at all when its open fails or
        # Win32::Process is unavailable, so an uncollected
        # owner there holds nothing and its number can be
        # reused by a living stranger between the staging
        # and the second sweep - exactly the false red a
        # collected dead pid invites on a busy leg. Exit
        # state must still read dead under this handle -
        # that is this ticket. Closed only after the owner
        # is collected at the end of the block.
        require Win32::API;
        my $open = Win32::API->new( 'kernel32', 'OpenProcess', 'NIN', 'Q' );
        $close_handle = Win32::API->new( 'kernel32', 'CloseHandle', 'Q', 'I' );
        $dead_handle = $open && $open->Call( 0x1000, 0, $dead );
        kill 'KILL', $dead;
        ok( $dead_handle && _wait_until( _finished($dead), 10 ),
            'space premise: the dead owner exited, its number held by this test handle against reuse' );
        $err_pid = $dead;    # held, so the pid-only log is safe too
    }
    else {
        # POSIX is the mirror: an uncollected zombie reads
        # alive, so collected is the only dead staging - and
        # a collected number is the system's again. Its start
        # time, captured while it lived, is the identity the
        # records carry, exactly as register writes it; where
        # /proc gives none (macOS) the dead owner is a pid no
        # process can be given instead of a number that may
        # already be a living stranger by the second sweep.
        $dead_start = $TS->can('_starttime')->($dead);
        my $collected = _stop($dead);
        $dead = _absent_pid() if !defined $dead_start;
        $err_pid = _absent_pid();
        ok( $collected && !$TS->can('_owner_alive')->( $dead, $dead_start )
              && !$TS->can('_owner_alive')->( $err_pid, undef ),
            'space premise: the dead owner reads dead by identity or unallocatable pid, reuse-proof' );
    }

    for my $case ( [ 'plain-root', 'a plain temp root (control)' ],
        [ 'with space', 'a temp root containing a space' ] )
    {
        my ( $name, $label ) = @$case;
        my $stage      = File::Spec->catdir( $root, $name );
        my $reg        = File::Spec->catdir( $stage, 'dd-harness-temp-registry' );
        my $dead_dir   = File::Spec->catdir( $stage, 'dead-dir' );
        my $living_dir = File::Spec->catdir( $stage, 'living-dir' );
        my $forged_dir = File::Spec->catdir( $stage, 'forged-dir' );
        make_path($reg);
        make_path($dead_dir);
        make_path($living_dir);
        make_path($forged_dir);
        my $dead_record = _write_entry_at(
            _entry_path( $reg, $dead_dir, $dead ), $dead_dir, $dead,
            $dead_start );
        my $living_record = _write_entry_at(
            _entry_path( $reg, $living_dir, $$ ), $living_dir, $$ );
        my $gone_dir = File::Spec->catdir( $stage, 'already-removed-dir' );
        my $gone_record = _write_entry_at(
            _entry_path( $reg, $gone_dir, $dead ), $gone_dir, $dead,
            $dead_start );
        # The forged twin (479's validated release): the same
        # dead owner and a direct child of the same root, so
        # only the name can save it - scheme-shaped with the
        # true digest but another pid, which a shape regex
        # would wave through and the exact writer name refuses.
        # Red on this branch alone, which never validated.
        my $forged_record = _write_entry_at(
            _entry_path( $reg, $forged_dir, $dead + 1 ), $forged_dir, $dead,
            $dead_start );
        my $torn_record = _torn_record($reg);
        my $fresh_torn = _torn_record( $reg, '/fresh-torn', 0 );
        my $err_log = File::Spec->catfile( $reg, "steward-$err_pid.err" );
        open my $efh, '>', $err_log or die $!;
        print {$efh} "dead\n";
        close $efh;
        my $live_err = File::Spec->catfile( $reg, "steward-$$.err" );
        open my $lfh, '>', $live_err or die $!; print {$lfh} "live\n"; close $lfh;

        is( scalar _record_files($reg), 6,
            "premise: six records stand under $label, counted by directory reading" );
        my $tag = $name =~ s/\W+/-/gr;
        my $child = _spawn_tracked(
            [   $^X, @child_inc,
                '-MDeveloper::Dashboard::Platform::TempSteward', '-e',
                'Developer::Dashboard::Platform::TempSteward::_sweep(undef)' ],
            {   env    => { %ENV, TMPDIR => $stage, TMP => $stage, TEMP => $stage },
                stdin  => File::Spec->devnull(),
                stdout => File::Spec->catfile( $root, "sweep-$tag.out" ),
                stderr => File::Spec->catfile( $root, "sweep-$tag.err" ),
            } );
        ok( _wait_until( _finished($child), 20 ),
            "premise: the sweep under $label finished inside a bound" );
        _stop($child);

        ok( !-d $dead_dir,     "under $label the dead owner directory is released" );
        ok( !-e $dead_record,  "under $label the release removes its own record with it" );
        ok( !-e $gone_record,  "under $label a record whose directory is gone is pruned" );
        ok( !-e $torn_record,  "under $label an aged torn record is pruned" );
        ok( !-e $err_log,      "under $label a dead steward error log is dropped" );
        ok( -d $living_dir && -e $living_record,
            "control: under $label the living owner directory and record stand" );
        ok( -d $forged_dir && -e $forged_record,
            "under $label a forged entry name is refused whole, directory and record standing" );
        ok( -e $live_err, "control: under $label a live steward error log stands" );
        ok( -e $fresh_torn, "control: under $label a fresh torn record stands, age gate kept" );
    }

    # The END entry drop under a space, the scan the sweep
    # cells cannot see: a child registers its own directory
    # (no steward, DD_PRODUCT_STEWARD_CHILD=1), proves by
    # directory reading that its entry stood before the exit,
    # and leaves normally. A glob END drops nothing there, so
    # the entry would stand until some later sweep - the
    # normal path leaving something behind.
    my $stage = File::Spec->catdir( $root, 'end with space' );
    my $reg   = File::Spec->catdir( $stage, 'dd-harness-temp-registry' );
    my $own   = File::Spec->catdir( $stage, 'own-dir' );
    make_path($own);
    my $foreign = File::Spec->catdir( $stage, 'foreign-dir' );
    make_path($foreign); make_path($reg);
    my $foreign_record = _write_entry_at( _entry_path( $reg, $foreign, $$ ), $foreign, $$ );
    my $script = File::Spec->catfile( $root, 'end-space.pl' );
    open my $sfh, '>', $script or die "script: $!";
    print {$sfh} <<'CHILD';
use strict;
use warnings;
use File::Spec;
require Developer::Dashboard::Platform::TempSteward;
my $TS = 'Developer::Dashboard::Platform::TempSteward';
$TS->can('register')->( $ENV{DD580_OWN_DIR} );
my $reg = $TS->registry_root;
opendir my $dh, $reg or die "registry $reg: $!";
my @names = grep { /\Ae-/ } readdir $dh;
closedir $dh;
my @mine = grep {
    my $entry = $TS->can('_read_entry')->( File::Spec->catfile( $reg, $_ ) );
    $entry && $entry->{pid} == $$ && $entry->{path} eq $ENV{DD580_OWN_DIR}
} @names;
print 'stood=' . scalar(@mine) . "\n";
CHILD
    close $sfh;
    my $out_file = File::Spec->catfile( $root, 'end-space.out' );
    my $child = _spawn_tracked(
        [ $^X, @child_inc, $script ],
        {   env => { %ENV, TMPDIR => $stage, TMP => $stage, TEMP => $stage,
                       DD_PRODUCT_STEWARD_CHILD => 1, DD580_OWN_DIR => $own },
            stdin  => File::Spec->devnull(),
            stdout => $out_file,
            stderr => File::Spec->catfile( $root, 'end-space.err' ),
        } );
    ok( _wait_until( _finished($child), 20 ),
        'END premise: the child under a space root finishes inside a bound' );
    _stop($child);
    like( _slurp($out_file), qr/\bstood=1\b/,
        'END premise: its entry truly stood before the normal exit' );
    is( scalar _record_files($reg), 1,
        'under a space root the normal exit drops its own entry only' );
    ok( -d $foreign && -e $foreign_record,
        'control: a living foreign entry and directory stand through the END drop' );
    ok( -d $own, 'control: the directory itself is the caller cleanup, not the END drop' );
    _stop($dead);    # collect the held Windows owner at last
    $close_handle->Call($dead_handle) if $dead_handle && $close_handle;
}

done_testing();

__END__

=head1 NAME

t/1184-issue580-tempsteward-windows.t - issue 580 pins: product TempSteward exit-state liveness

=head1 PURPOSE

Pins owner liveness by exit state: an exited Windows owner with
a handle standing reads dead, its directory is released and the
steward exits; denied reads alive without dropping start-time
identity. The 547 harness lessons stand here too: the blind
native layer refuses loudly, blind and WAIT_FAILED registration
prune what needs no verdict, exit status 259 reads dead
whole, the watch keeps no handle, EPERM reaches the start-time
comparison deterministically, and a registry under a temp root
containing a space is seen by every scan, the END drop included.
WAIT_FAILED propagates loud in the watch and is no verdict in
register, kill(0) never the authority; a spawned unwaited
exited owner reads dead where waitable; non-numeric pids are
refused; a live-owner control proves the steward
truly polled, and no collected dead pid is judged across a
reuse window.

=head1 WHY IT EXISTS

Bare kill(0) on Windows tests the process object, so a dead
owner with a standing handle read alive for ever, leaking the
steward and its directories, the harness twin's proven 1060
hang. POSIX EPERM read dead today, and a naive denied-is-alive
would import the recycled-pid fault.

=head1 WHEN TO USE

Run when changing TempSteward liveness, sweep or steward_main.
The Windows leg runs the handle cells for real; a skip is not a
pass.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1184-issue580-tempsteward-windows.t

=head1 WHAT USES IT

The issue 580 TDD cycle and its branch proof on all legs.

=head1 EXAMPLES

A Windows owner exits while this test holds its handle: bare
kill(0) still sees the object, and the steward must still
release the directory and exit. Expected at master: the handle
cells and the EPERM alive cell fail; controls pass. The 547
round reds more: the blind watch answers ALIVE in silence,
blind registration releases a standing directory and starts a
steward that takes the fresh one, an owner exiting with status
259 is kept by the code alone, a blind steward polls for ever,
EPERM reads dead before the start time is compared, and every
glob scan is blind under a temp root containing a space.

Residuals stand in the header, named never silent: Windows
recycled-pid identity, XS other-open-errors, and a queryable
pid 4 leg leaving ACCESS_DENIED to the hostile read.

=cut
