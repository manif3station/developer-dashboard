package Developer::Dashboard::Platform::TempSteward;

use strict;
use warnings;

our $VERSION = '6.59';

use Errno qw(EPERM);
use File::Path qw(remove_tree);
use File::Spec;
use Time::HiRes ();

# Developer::Dashboard::Platform::TempSteward - the product-side
# steward for the platform layer's own temporary directories.
#
# Issue 324's harness steward (Local::TempSteward) releases the
# test harness's temporary directories when a run ends abnormally,
# but the harness cannot hook product code, so the platform
# layer's own temporary directories - the Java build and source
# roots, the Maven classpath directory and the Windows ACL probe
# directory - stood outside that arrangement, covered only by the
# machine-side guard. This module is the product's half of the
# same arrangement, in the same shape:
#
# - Every registered directory is recorded in the same registry
#   the harness steward established, under the temp root, in the
#   same entry format (path, owner pid, owner process start time
#   - the pair a recycled pid cannot fake), under the same entry
#   filename scheme, so either steward's sweep reads the other's
#   entries correctly.
# - Each registering process starts one steward process, spawned
#   through the GoRoutine engine under the same discipline as the
#   harness's: an environment flag keeps a steward child from
#   starting another steward, the started flag is set only after
#   a successful spawn, and the spawn is eval-guarded so a failure
#   here never breaks the caller's own work. The steward watches
#   its owner's life: when the owner dies, by any signal or a
#   plain exit, the steward releases the owner's registered
#   directories - ending any process still holding a file inside
#   one (TERM, a short grace, then KILL, with the holder's
#   identity revalidated before the kill) before removing the
#   tree, so no deleted space stays held.
# - Registration also sweeps: an entry whose directory is gone is
#   dropped, and an entry whose owner is dead is released on the
#   spot - the backstop for the case where a whole process group,
#   steward included, was killed together.
# - The sweep is scoped per suite (issue 381), in the same shape
#   as the harness steward's: every entry records the registering
#   process's working root, and a registration releases only
#   dead-owner entries from its own scope, so two suites sharing
#   the registry never reap each other's directories. An entry
#   with no recorded scope predates the scoping and keeps the
#   standing behaviour: any sweep may reap it. The steward's own
#   release is gated as the harness steward's is: a directory
#   still held when its owner dies is left standing for the
#   owner's own suite's next registration sweep.
#
# One deliberate difference from the harness steward: there is no
# file cap. The harness caps fixture logs while a run lives;
# product directories hold build inputs and outputs, and
# truncating one mid-build would be a behaviour change on the
# normal path, which issue 333 forbids. Registration itself
# changes nothing on the normal path either: the File::Temp
# cleanup still happens first, and the steward's later release of
# the same path is a no-op.

my $POLL = 0.25;

my $STEWARD_STARTED_FOR;

sub registry_root {
    return File::Spec->catdir( File::Spec->tmpdir, 'dd-harness-temp-registry' );
}

sub _entry_file {
    my ($dir) = @_;
    # The filename carries a digest of the path, not the path
    # itself: a sanitised long path can exceed the filesystem's
    # name limit, and registration then failed silently, leaving
    # that directory unmonitored (the harness steward's Q claim 3,
    # PR 336 - the same scheme, so the shared registry stays
    # uniform).
    require Digest::MD5;
    return File::Spec->catfile( registry_root(),
        'e-' . Digest::MD5::md5_hex($dir) . "-$$" );
}

# The entry record is line-based, so the path and scope values
# are written percent-encoded and decoded on read, in the same
# shape as the harness steward's (issue 381, the line-safety
# follow-up): a value carrying a literal newline would
# otherwise be written across two lines and read back as only
# its first line, and a release acts on the path it reads back.
# The decoding applies only to entries carrying the format
# marker the writer stamps in (format=percent-1): entries
# written before the line-safe format stand in the raw form,
# and decoding one of those would read a raw path carrying a
# %HH sequence as a different directory.
sub _encode_entry_value {
    my ($value) = @_;
    return $value if !defined $value;
    $value =~ s/%/%25/g;
    $value =~ s/\n/%0A/g;
    $value =~ s/\r/%0D/g;
    return $value;
}

sub _decode_entry_value {
    my ($value) = @_;
    return $value if !defined $value;
    $value =~ s/%([0-9A-Fa-f]{2})/chr( hex($1) )/ge;
    return $value;
}

sub _read_entry {
    my ($file) = @_;
    open my $fh, '<', $file or return undef;
    my %entry;
    while ( my $line = <$fh> ) {
        chomp $line;
        $entry{$1} = $2 if $line =~ /\A(format|path|pid|starttime|scope)=(.*)\z/;
    }
    close $fh;
    if ( defined $entry{format} && $entry{format} eq 'percent-1' ) {
        $entry{path}  = _decode_entry_value( $entry{path} )  if defined $entry{path};
        $entry{scope} = _decode_entry_value( $entry{scope} ) if defined $entry{scope};
    }
    # Entry validation, as the harness steward's: a pid or start
    # time that is not digits is no entry at all, so a corrupt pid
    # can never reach kill() in _owner_alive.
    return undef if !defined $entry{pid} || $entry{pid} !~ /\A\d+\z/;
    return undef if defined $entry{starttime} && $entry{starttime} !~ /\A\d+\z/;
    return ( $entry{path} && $entry{pid} ) ? \%entry : undef;
}

# Registry files by directory reading, never glob: core glob
# splits its pattern on whitespace, so a temp root containing
# a space made every record under it invisible.
sub _registry_files {
    my ($pattern) = @_;
    my $root = registry_root();
    opendir my $dh, $root or return ();
    my @files = map { File::Spec->catfile( $root, $_ ) }
      grep { /$pattern/ } readdir $dh;
    closedir $dh;
    return @files;
}

sub _entries {
    my $root = registry_root();
    return () if !-d $root;
    my @entries;
    for my $file ( _registry_files(qr/\Ae-/) ) {
        my $entry = _read_entry($file);
        push @entries, [ $file, $entry ] if $entry;
    }
    return @entries;
}

# The process start time from /proc, read by splitting the field
# list after the LAST closing parenthesis: the comm field may
# itself contain parentheses, and the fields are only true after
# the real one.
sub _starttime {
    my ($pid) = @_;
    open my $fh, '<', "/proc/$pid/stat" or return undef;
    my $stat = <$fh>;
    close $fh;
    return undef if !defined $stat;
    my $idx = rindex( $stat, ')' );
    return undef if $idx < 0;
    my @fields = split ' ', substr( $stat, $idx + 1 );
    return $fields[19];
}

# Issue 580: the Windows owner watch, the harness
# steward's proven shape (issue 547, proof 1060's circular
# wait) carried into the product steward, which judged
# life by bare kill(0) in exactly the same way. A bare kill(0) there is
# process-object existence, not life: while any handle
# stands - GoRoutine::spawn keeps one per child until it is
# collected - an exited owner read alive, its directories
# were never released and the steward polled for ever.
#
# The check is the discipline this tree already carries in
# Local::DockerGuard and ProcessSupervision: OpenProcess for
# QUERY_LIMITED_INFORMATION on the exact pid, GetProcessId
# required to return that pid and no other, and
# GetExitCodeProcess required to answer STILL_ACTIVE.
# Existence is never life, and a live process that cannot be
# signalled - the System process is the staged case - still
# reads alive.
#
# It stands self-contained here, not imported: the steward child is
# spawned with only lib_dir in its path (_ensure_steward), so
# the GoRoutine XS in blib/arch is not its to require, and a
# capture-machinery import would drag that machinery into
# every steward. Win32::API is loaded lazily, once; Unix legs never
# pay for it.
my $_WINDOWS_PROCESS_API;
my $_WINDOWS_PROCESS_API_FAILED;
my $_WINDOWS_STILL_ACTIVE              = 259;
my $_WINDOWS_QUERY_LIMITED_INFORMATION = 0x1000;
my $_WINDOWS_ERROR_ACCESS_DENIED       = 5;
my $_WINDOWS_SYNCHRONIZE               = 0x00100000;
my $_WINDOWS_WAIT_OBJECT_0             = 0;
my $_WINDOWS_WAIT_TIMEOUT              = 258;

sub _windows_process_api {
    return $_WINDOWS_PROCESS_API if defined $_WINDOWS_PROCESS_API;
    return undef if $_WINDOWS_PROCESS_API_FAILED;
    my $api = eval {
        require Win32::API;
        my $open_process = Win32::API->new( 'kernel32', 'OpenProcess', 'NIN', 'Q' );
        die "OpenProcess import failed\n" if !defined $open_process;
        my $get_exit_code = Win32::API->new( 'kernel32', 'GetExitCodeProcess', 'QP', 'I' );
        die "GetExitCodeProcess import failed\n" if !defined $get_exit_code;
        my $get_process_id = Win32::API->new( 'kernel32', 'GetProcessId', 'Q', 'N' );
        die "GetProcessId import failed\n" if !defined $get_process_id;
        my $close_handle = Win32::API->new( 'kernel32', 'CloseHandle', 'Q', 'I' );
        die "CloseHandle import failed\n" if !defined $close_handle;
        # Imported up front, never after a failed open: the
        # error is read in the next call, with no import
        # machinery between the failure and its reading.
        my $get_last_error = Win32::API->new( 'kernel32', 'GetLastError', '', 'I' );
        die "GetLastError import failed\n" if !defined $get_last_error;
        my $wait = Win32::API->new( 'kernel32', 'WaitForSingleObject', 'QN', 'N' );
        die "WaitForSingleObject import failed\n" if !defined $wait;
        {
            open_process   => $open_process,
            get_exit_code  => $get_exit_code,
            get_process_id => $get_process_id,
            close_handle   => $close_handle,
            get_last_error => $get_last_error,
            wait_single    => $wait,
        };
    };
    if ( !$api ) {
        my $reason = $@ // '';
        $reason =~ s/\s+/ /g;
        $reason =~ s/\A\s+|\s+\z//g;
        $_WINDOWS_PROCESS_API_FAILED = $reason ne '' ? $reason : 1;
        return undef;
    }
    $_WINDOWS_PROCESS_API = $api;
    return $api;
}

# A watch without the Win32 query refuses, by name
# (CodeRabbit Major, PR 557). Answering alive in silence was
# the indefinite poll and the retained directories; a bare
# kill(0) is the circular wait this check replaced; a guessed
# death releases a living owner's directories; a lifetime
# bound is a guessed death by clock. So the check itself dies
# loudly, a steward that cannot judge its owner exits on that
# refusal with nothing released, and registration - which must
# never break the caller's own work - records the directory,
# names the missing query once, and starts no steward. The
# refusal is about guessing life or death, not about records
# that need no owner verdict at all (CodeRabbit, PR 557): a
# blind registration still prunes an aged record the reader
# rejects and a record whose directory is already gone, or
# ordinary File::Temp cleanup would leave one more standing
# record behind every run. A standing directory, whatever its
# owner, is never released blind. On a permanently API-less box
# the directories stand unmonitored; nothing hangs and
# nothing living is released.
sub _blind_watch_message {
    my $reason = $_WINDOWS_PROCESS_API_FAILED;
    $reason = defined $reason && $reason ne '1' ? " ($reason)" : '';
    return "Developer::Dashboard::Platform::TempSteward: Win32::API unavailable$reason; "
      . "the owner watch cannot judge a process, so it refuses "
      . "rather than guessing life or death\n";
}

sub _windows_watch_blind {
    return $^O eq 'MSWin32' && !_windows_process_api() ? 1 : 0;
}

my $BLIND_WATCH_WARNED;

sub _warn_blind_watch_once {
    return if $BLIND_WATCH_WARNED;
    $BLIND_WATCH_WARNED = 1;
    my $message = _blind_watch_message();
    $message =~ s/\n\z//;
    warn "$message; no steward is started and no owner is judged, "
      . "records needing no verdict are pruned and directories "
      . "are recorded but unmonitored\n";
    return;
}

sub _owner_alive_windows {
    my ($pid) = @_;
    my $api = _windows_process_api();
    die _blind_watch_message() if !$api;
    my $handle = $api->{open_process}->Call( $_WINDOWS_QUERY_LIMITED_INFORMATION | $_WINDOWS_SYNCHRONIZE, 0, $pid );
    if ( !$handle ) {

        # A failed open is not one answer (CodeRabbit, PR 557;
        # the GoRoutine XS process_running discipline, t/1145):
        # ERROR_ACCESS_DENIED means the process stands and
        # this user may not open it, and a live owner the watch
        # merely may not open must never read dead, or its
        # directories are released under it.
        # Confirmed absence - ERROR_INVALID_PARAMETER for a
        # pid that does not stand - and every other failure
        # read dead, as the XS answers.
        my $error = $api->{get_last_error}->Call();
        return defined $error && $error == $_WINDOWS_ERROR_ACCESS_DENIED ? 1 : 0;
    }
    my $real_pid = $api->{get_process_id}->Call($handle);
    my $code_buf = pack 'L', 0;
    my $ok = $api->{get_exit_code}->Call( $handle, $code_buf );
    my $code = $ok ? unpack( 'L', $code_buf ) : undef;
    # The signalled process, not the code alone: exit status
    # 259 is STILL_ACTIVE's own number.
    my $waited = $api->{wait_single}->Call( $handle, 0 );

    # Closed on every path once opened, and closed before the
    # verdict: a handle this watch held open would itself keep
    # the exited owner's object standing.
    $api->{close_handle}->Call($handle);
    return 0 if !defined $real_pid || $real_pid != $pid;
    return 0 if defined $waited && $waited == $_WINDOWS_WAIT_OBJECT_0;
    return 1 if defined $waited && $waited == $_WINDOWS_WAIT_TIMEOUT;
    # WAIT_FAILED is no verdict of its own: a real exit code
    # still proves the end, 259 is ambiguous, and no code is
    # no evidence - ambiguous and no evidence poll again,
    # never a guessed death.
    return 1 if !defined $code;
    return $code == $_WINDOWS_STILL_ACTIVE ? 1 : 0;
}

sub _owner_alive {
    my ( $pid, $starttime ) = @_;
    return 0 if !$pid || $pid !~ /\A\d+\z/;
    return _owner_alive_windows($pid) if $^O eq 'MSWin32';
    if ( !kill( 0, $pid ) ) {
        # EPERM proves a pid exists, not that it is still the
        # recorded owner: it reaches the start-time comparison
        # below, with alive as fallback when /proc cannot read.
        return 0 if $! != EPERM;
    }
    return 1 if !defined $starttime;
    my $now = _starttime($pid);
    return 1 if !defined $now;    # cannot read /proc: kill 0 is the evidence
    return $now eq $starttime ? 1 : 0;
}

sub _holders {
    my ($dir) = @_;
    my %holders;
    return () if !-d '/proc';
    for my $fd ( glob('/proc/[0-9]*/fd/*') ) {
        my $target = readlink $fd;
        next if !defined $target;
        $target =~ s/ \(deleted\)\z//;
        next if $target ne $dir && $target !~ /^\Q$dir\E\//;
        # Each holder is captured with its start time, so the
        # release can revalidate identity before the kill: a pid
        # recycled since the scan is not the holder that was
        # scanned.
        $holders{$1} = _starttime($1) if $fd =~ m{/proc/(\d+)/fd/};
    }
    delete $holders{$$};
    return %holders;
}

sub _release {
    my ($dir) = @_;
    return if !defined $dir || $dir eq '';
    if ( -d $dir ) {
        my %holders = _holders($dir);
        if (%holders) {
            kill 'TERM', keys %holders;
            my $deadline = Time::HiRes::time() + 1;
            while ( Time::HiRes::time() < $deadline ) {
                %holders = map { $_ => $holders{$_} }
                  grep { kill( 0, $_ ) } keys %holders;
                last if !%holders;
                Time::HiRes::sleep(0.05);
            }
            # Revalidate before the kill: a survivor whose start
            # time no longer matches the scan is a recycled pid,
            # not the holder, and is left alone. Where no start
            # time could be read at the scan, the pid is
            # re-checked against a fresh descriptor scan and
            # killed only if it still holds the directory.
            my @kill;
            my %fresh;
            my $fresh_done;
            for my $pid ( keys %holders ) {
                my $captured = $holders{$pid};
                if ( !defined $captured ) {
                    if ( !$fresh_done ) {
                        %fresh      = _holders($dir);
                        $fresh_done = 1;
                    }
                    push @kill, $pid if exists $fresh{$pid};
                    next;
                }
                my $now = _starttime($pid);
                push @kill, $pid if !defined $now || $now eq $captured;
            }
            kill 'KILL', @kill if @kill;
            Time::HiRes::sleep(0.1) if @kill;
        }
        remove_tree($dir);
        remove_tree($dir) if -d $dir;
    }
    for my $file ( _registry_files(qr/\Ae-/) ) {
        my $entry = _read_entry($file);
        unlink $file if $entry && $entry->{path} eq $dir;
    }
    return;
}

# The scope a registration acts for: the calling process's
# working root, canonicalised - the identity a suite's runs
# share, as the harness steward's _scope computes it, so an
# entry written by either steward is scoped the same way.
sub _scope {
    require Cwd;
    my $cwd = Cwd::getcwd();
    return undef if !defined $cwd || $cwd eq '';
    my $abs = Cwd::abs_path($cwd);
    return defined $abs && $abs ne '' ? $abs : File::Spec->rel2abs($cwd);
}

# The prune that needs no liveness verdict, sighted or blind
# (CodeRabbit, PR 557). An aged record the reader rejects and
# a record whose directory is already gone say nothing about
# whether an owner lives, so dropping them guesses neither
# life nor death. Returns the entries whose directories still
# stand: only a sighted sweep may go on to judge their owners,
# and a standing directory is never released blind.
sub _prune_records_needing_no_verdict {
    # Prune entry files the reader rejects (Q round 3 claim 1,
    # PR 336): a torn write leaves them behind, and every other
    # path iterates only validated entries, so without this pass
    # they accumulate in the registry root forever. The guard is
    # the file's age: a registration still being written is
    # momentarily partial, and its file is never a minute old,
    # so a live write is never taken.
    for my $file ( _registry_files(qr/\Ae-/) ) {
        next if _read_entry($file);
        my $mtime = ( stat $file )[9];
        unlink $file if defined $mtime && time() - $mtime > 60;
    }
    my @standing;
    for my $pair ( _entries() ) {
        my ( $file, $entry ) = @$pair;
        if ( !-d $entry->{path} ) {
            unlink $file;
            next;
        }
        push @standing, $pair;
    }
    return @standing;
}

sub _sweep {
    my ($scope) = @_;
    for my $pair ( _prune_records_needing_no_verdict() ) {
        my ( $file, $entry ) = @$pair;
        next if _owner_alive( $entry->{pid}, $entry->{starttime} );
        # Issue 381: a registration releases only its own suite's
        # dead-owner leftovers. An entry scoped to another suite
        # is left standing however dead its owner is - its own
        # suite's next registration is its reaper - and a caller
        # that cannot name its own scope (its working directory
        # is gone, so _scope read nothing) skips every scoped
        # entry the same way: an unknown scope matches nothing.
        # An entry with no recorded scope predates the scoping
        # and keeps the standing behaviour: any sweep may reap it.
        next if defined $entry->{scope} && ( !defined $scope || $entry->{scope} ne $scope );
        _release( $entry->{path} );
    }
    # Steward error logs of dead stewards are dropped with them.
    for my $err ( _registry_files(qr/\Asteward-.*\.err\z/) ) {
        if ( $err =~ /steward-(\d+)\.err\z/ && !_owner_alive( $1, undef ) ) {
            unlink $err;
        }
    }
    return;
}

END {
    # A normal exit drops this process's own entries: the
    # File::Temp cleanup removes the directories themselves in
    # the same exit sequence, and an entry left standing would
    # name a gone directory until some later registration's sweep
    # pruned it - the normal path must leave nothing behind, the
    # pins hold it to exactly that. Entries are matched on the
    # recorded owner pid, so a forked child's exit never drops
    # its parent's registrations. An abnormal end never reaches
    # here; the steward covers those.
    my $root = registry_root();
    if ( -d $root ) {
        for my $file ( _registry_files(qr/\Ae-/) ) {
            my $entry = _read_entry($file);
            unlink $file if $entry && $entry->{pid} == $$;
        }
    }
}

sub register {
    my ($dir) = @_;
    return if !defined $dir || !-d $dir;
    my $root = registry_root();
    if ( !-d $root ) {
        # A racing process may create the root between the check
        # and the mkdir; only a root that is still absent after a
        # failed mkdir is a reason to give up.
        if ( !mkdir $root ) {
            return if !-d $root;
        }
    }
    my $scope = _scope();
    if ( _windows_watch_blind() ) {
        _warn_blind_watch_once();

        # No owner is judged and no standing directory is
        # touched, but the records that need no verdict do not
        # accumulate just because the watch is blind.
        _prune_records_needing_no_verdict();
    }
    else {
        _sweep($scope);
    }
    my $file = _entry_file($dir);
    if ( open my $fh, '>', $file ) {
        print {$fh} "format=percent-1\n";
        print {$fh} 'path=' . _encode_entry_value($dir) . "\n";
        print {$fh} "pid=$$\n";
        my $starttime = _starttime($$);
        print {$fh} "starttime=$starttime\n" if defined $starttime;
        print {$fh} 'scope=' . _encode_entry_value($scope) . "\n" if defined $scope;
        close $fh;
    }
    _ensure_steward();
    return;
}

sub _ensure_steward {
    return if $ENV{DD_PRODUCT_STEWARD_CHILD};
    if ( _windows_watch_blind() ) {
        _warn_blind_watch_once();
        return;
    }
    return if $STEWARD_STARTED_FOR && $STEWARD_STARTED_FOR == $$;
    my $module_path = $INC{'Developer/Dashboard/Platform/TempSteward.pm'} or return;
    my $lib_dir     = $module_path;
    $lib_dir =~ s{/Developer/Dashboard/Platform/TempSteward\.pm\z}{};
    $lib_dir = File::Spec->rel2abs($lib_dir);
    my $err = File::Spec->catfile( registry_root(), "steward-$$.err" );
    require Developer::Dashboard::GoRoutine;
    my $starttime = _starttime($$) // '';
    # The started flag is set only after a successful spawn: a
    # spawn that fails or throws leaves the flag unset, so the
    # next registration retries instead of the process's
    # directories going unmonitored for its lifetime. The spawn is
    # eval-guarded for the same reason - a failure here must never
    # break the caller's own work.
    my $pid = eval {
        Developer::Dashboard::GoRoutine::spawn(
            [   $^X, "-I$lib_dir",
                '-MDeveloper::Dashboard::Platform::TempSteward', '-e',
                'Developer::Dashboard::Platform::TempSteward::steward_main()' ],
            {   env => {
                    %ENV,
                    DD_PRODUCT_STEWARD_CHILD        => 1,
                    DD_PRODUCT_STEWARD_OWNER_PID    => $$,
                    DD_PRODUCT_STEWARD_OWNER_STARTTIME => $starttime,
                },
                stdout => $err,
                stderr => $err,
            } );
    };
    $STEWARD_STARTED_FOR = $$ if $pid;
    return;
}

sub steward_main {
    # Both environment values are validated where they are read,
    # as the registry entries are: a non-digit owner pid is
    # treated as absent, so the steward exits without acting
    # rather than dying inside the liveness check; a non-digit
    # start time is treated as absent, so liveness falls back to
    # existence alone and can never manufacture a death for a
    # live owner.
    my $owner_pid = $ENV{DD_PRODUCT_STEWARD_OWNER_PID};
    $owner_pid = undef if !defined $owner_pid || $owner_pid !~ /\A\d+\z/;
    return if !$owner_pid;
    my $owner_starttime = $ENV{DD_PRODUCT_STEWARD_OWNER_STARTTIME};
    $owner_starttime = undef
      if !defined $owner_starttime || $owner_starttime !~ /\A\d+\z/;

    # The child's own path, not the parent's preflight, decides
    # what this steward can query: a blind steward exits here,
    # loudly, releasing nothing, rather than polling blind.
    die _blind_watch_message() if _windows_watch_blind();
    while (1) {
        if ( !_owner_alive( $owner_pid, $owner_starttime ) ) {
            for my $pair ( _entries() ) {
                my ( $file, $entry ) = @$pair;
                next if $entry->{pid} != $owner_pid;
                # Issue 381, as the harness steward: a directory
                # still held when its owner dies is the suite's
                # living work standing in it, not the dead owner's
                # leftover. The steward leaves a held directory
                # standing; the owner's own suite's next
                # registration sweep is its reaper.
                my %holders = _holders( $entry->{path} );
                next if %holders;
                _release( $entry->{path} );
            }
            return;
        }
        Time::HiRes::sleep($POLL);
    }
}

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::Platform::TempSteward - the product-side steward for the platform layer's temporary directories

=head1 PURPOSE

Registers the platform layer's own temporary directories with
the steward registry the issue 324 harness change established,
so an abnormally ended product run releases them on the same
terms as the harness's directories, with no behaviour change on
the normal path.

=head1 WHY IT EXISTS

The harness steward covers the directories the test harness
creates, but it cannot hook product code: the platform layer
builds its Java build and source roots, its Maven classpath
directory and its Windows ACL probe directory as plain
File::Temp directories, whose cleanup runs only on a normal
process exit. A killed or wedged product run leaked them,
covered only by the machine-side guard. This module is the
product's half of the arrangement (issue 333). On Windows the
owner watch judges exit state, never process-object existence,
and needs Win32::API for that exact-pid proof (issue 580);
without it the watch refuses loudly rather than guessing,
registration still prunes records needing no verdict, records
directories unmonitored and starts no steward. Registry scans
read the directory, never glob, so a temp root containing a
space is seen whole.

=head1 WHEN TO USE

Use it at a platform-layer site that creates a temporary
directory a product run depends on: register the directory at
creation and the steward covers its release.

=head1 HOW TO USE

  use Developer::Dashboard::Platform::TempSteward ();
  my $dir = tempdir( CLEANUP => 1 );
  Developer::Dashboard::Platform::TempSteward::register($dir);

Registration records the directory in the shared registry with
the calling process's pid and start time and the suite scope
(the calling process's working root), sweeps its own suite's
dead runs' directories still standing - never another suite's
(issue 381) - and starts the calling process's one steward. Nothing else is required of the caller, and
normal-exit cleanup is unchanged: the File::Temp removal still
happens, the exiting process drops its own registry entries in
the same exit sequence, and the steward's later release of the
same path is a no-op. Unlike the harness steward there is no file cap:
product directories hold build inputs and outputs, and
truncating one mid-build would change normal-path behaviour.

=head1 WHAT USES IT

Developer::Dashboard::Platform registers each of its four
temporary-directory creation sites: the Java build root, the
Java source root, the Maven classpath directory and the Windows
ACL probe directory. The steward process is this same module
run with steward_main, reading its owner from its environment.

=head1 EXAMPLES

Example: a product process stages a Java source root, is
killed, and a compiler child is left standing with a file open
inside the root. The steward sees its owner die, ends the
holder (TERM, a short grace, then KILL), removes the tree, and
drops the registry entry - the directory and its space are gone
within a poll interval of the death.

=cut
