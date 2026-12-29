package Local::TempSteward;

use strict;
use warnings;

use File::Path qw(remove_tree);
use Errno qw(EPERM);
use File::Spec;
use Time::HiRes ();

# Local::TempSteward - the harness's temp-directory steward.
#
# The probe helpers build their homes and scratch directories as
# File::Temp directories whose CLEANUP runs only on a normal process
# exit, so a killed or wedged run leaked the whole directory, a
# child left standing could hold a deleted log open invisibly, and
# a flooding fixture's log grew without bound (issue 324). This
# module is the harness's own arrangement against all three:
#
# - Every registered directory is recorded in a small registry
#   under the temp root, with its owner pid and the owner's process
#   start time (the pair a recycled pid cannot fake).
# - Each registering process starts one steward process. The
#   steward watches its owner's life: when the owner dies, by any
#   signal or a plain exit, the steward releases the owner's
#   registered directories - ending any process still holding a
#   file inside one (TERM, a short grace, then KILL, the team's
#   standing escalation) before removing the tree, so no deleted
#   space stays held. While the owner lives, the steward also
#   bounds the space under its directories: any single file whose
#   allocated blocks pass the cap is truncated, which frees the
#   space whatever offset its writer holds.
# - Registration also sweeps: an entry whose directory is gone is
#   dropped, and an entry whose owner is dead is released on the
#   spot. That is the backstop for the case where a whole process
#   group, steward included, was killed together - the next harness
#   run releases the dead run's directories when it starts.
# - The sweep is scoped per suite (issue 381): every entry records
#   the registering process's working root - the checkout its suite
#   shares, past and future runs alike - and a registration releases
#   only dead-owner entries from its own scope. Two suites
#   interleaving on one box share the registry, and before this
#   scoping one suite's registration released the other's
#   directories whenever their registering process was shorter-lived
#   than the work standing in them. An entry with no recorded scope
#   predates the scoping (or was written by hand, as the corrupt-
#   entry pins stage): it keeps the standing behaviour, and any
#   sweep may reap it.
# - The steward's own release is gated the same way in spirit: a
#   directory still held when its owner dies is the suite's living
#   work, not the dead owner's leftover - the registering process
#   is often a short-lived member of a suite that stands in the
#   directory after it (issue 381 again). The steward leaves held
#   directories standing and exits; the owner's own suite's next
#   registration sweep is their reaper. Unheld directories are
#   released as before.
#
# Peter's machine guard remains the backstop for everything the
# harness cannot attribute; this steward covers the directories the
# probe helpers create.

my $CAP_BYTES = 4 * 1024 * 1024;
my $POLL      = 0.25;

my $STEWARD_STARTED_FOR;

sub registry_root {
    return File::Spec->catdir( File::Spec->tmpdir, 'dd-harness-temp-registry' );
}

sub _entry_file {
    my ($dir) = @_;
    # The filename carries a digest of the path, not the path
    # itself: a sanitised long path can exceed the filesystem's
    # name limit, and registration then failed silently, leaving
    # that directory unmonitored (Q claim 3, PR 336).
    require Digest::MD5;
    return File::Spec->catfile( registry_root(),
        'e-' . Digest::MD5::md5_hex($dir) . "-$$" );
}

# The entry record is line-based, so a value carrying a literal
# newline would be written across two lines and read back as only
# its first line (issue 381, the line-safety follow-up): a working
# root with a newline in it recorded a scope its own suite's next
# run could not match, and a directory path with a newline in it
# was recorded truncated, so a release aimed at the fragment. The
# path and scope values are therefore written percent-encoded -
# the percent sign itself first, then newline and carriage
# return - and decoded on read, in one pass, so an encoded
# sequence in the original value is never decoded twice.
#
# The decoding applies only to entries carrying the format
# marker the writer stamps in (format=percent-1). Entries
# written before the line-safe format stand in the registry in
# the raw form, and a reader that decoded every value would
# read a raw path carrying a %HH sequence as a different
# directory - a sweep could then release that other directory
# and lose the real one. The marker is what tells the two forms
# apart; no marker, no decoding.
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
    # Entry validation (Q claim 1, PR 336): a pid or start time
    # that is not digits is no entry at all. Without this, a
    # corrupt pid reached kill() in _owner_alive and killed the
    # registering process itself, breaking every later
    # registration on that registry.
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
    # split ' ' skips leading whitespace, so the field indices do
    # not depend on exactly one space following the closing
    # parenthesis (Q claim 2, PR 336 - insurance; the kernel's
    # format has the one space, and this keeps the reading right
    # even if that ever changed).
    my @fields = split ' ', substr( $stat, $idx + 1 );
    return $fields[19];
}

# Issue 547: the Windows owner watch. A bare kill(0) there is
# process-object existence, not life: GoRoutine::spawn keeps
# one handle open per child until it is collected, and prove
# holds its test's handle while it waits for pipe EOF, so an
# exited owner read alive for as long as anyone held a handle.
# The steward, holding the inherited pipe, never saw the
# death and never exited; the harness waiting on the pipe
# waited for a process waiting on it. Circular, bounded by
# nothing, three Windows legs running.
#
# The check is the discipline this tree already carries in
# Local::DockerGuard and ProcessSupervision: OpenProcess for
# QUERY_LIMITED_INFORMATION on the exact pid, GetProcessId
# never answering a different pid, and life judged by the
# signalled process and its exit code - a failed query is
# no evidence, never a guessed death.
# Existence is never life, and a live process that cannot be
# signalled - the System process is the staged case - still
# reads alive.
#
# It stands self-contained here, not imported: the steward is
# spawned with only this library directory in its path, so the
# product modules and the GoRoutine XS are not its to require,
# and DockerGuard would drag its capture machinery into every
# steward. Win32::API is loaded lazily, once; Unix legs never
# pay for it.
my $_WINDOWS_PROCESS_API;
my $_WINDOWS_PROCESS_API_FAILED;
my $_WINDOWS_PROCESS_API_FAILURE_REASON;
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
        $_WINDOWS_PROCESS_API_FAILURE_REASON = $reason;
        $_WINDOWS_PROCESS_API_FAILED = 1;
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
# the directories leak to the machine guard; nothing hangs and
# nothing living is released.
# Input: optional failure text for the message regression pin;
# otherwise uses the cached Win32::API import failure reason.
# Output: the refusal message naming why owner liveness is unknown.
sub _blind_watch_message {
    my ($reason) = @_;
    $reason = $_WINDOWS_PROCESS_API_FAILURE_REASON if !@_;
    $reason = defined $reason && length $reason ? " ($reason)" : '';
    return "Local::TempSteward: Win32::API unavailable$reason; "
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
    # Only a different pid is evidence against identity. A
    # failed GetProcessId answers 0 (undef on a Perl-side call
    # failure), and that is a query that said nothing about a
    # handle OpenProcess opened by the exact pid - never a
    # death, and never a reason to ignore the wait below.
    return 0 if defined $real_pid && $real_pid && $real_pid != $pid;
    return 0 if defined $waited && $waited == $_WINDOWS_WAIT_OBJECT_0;
    return 1 if defined $waited && $waited == $_WINDOWS_WAIT_TIMEOUT;
    # WAIT_FAILED is no verdict of its own: a real exit code
    # still proves the end, 259 is ambiguous, and a failed
    # code read is no evidence at all - ambiguous and no
    # evidence poll again, never a guessed death releasing a
    # living owner's directories.
    return 1 if !defined $code;
    return $code == $_WINDOWS_STILL_ACTIVE ? 1 : 0;
}

sub _owner_alive {
    my ( $pid, $starttime ) = @_;
    return 0 if !$pid || $pid !~ /\A\d+\z/;
    return _owner_alive_windows($pid) if $^O eq 'MSWin32';
    if ( !kill( 0, $pid ) ) {

        # EPERM proves a process stands, not that it is the
        # owner: a recycled pid under another uid must meet
        # the start-time comparison below, or its directory
        # is retained in every sweep. Anything else is death.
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
    return _holders_darwin($dir) if $^O eq 'darwin';
    return () if !-d '/proc';
    for my $fd ( glob('/proc/[0-9]*/fd/*') ) {
        my $target = readlink $fd;
        next if !defined $target;
        $target =~ s/ \(deleted\)\z//;
        next if $target ne $dir && $target !~ /^\Q$dir\E\//;
        # Each holder is captured with its start time, so the
        # release can revalidate identity before the kill: a pid
        # recycled since the scan is not the holder that was
        # scanned (Q claim 8, PR 336).
        $holders{$1} = _starttime($1) if $fd =~ m{/proc/(\d+)/fd/};
    }
    delete $holders{$$};
    return %holders;
}

# _holders_darwin($dir)
# macOS has no /proc, so the holder scan reads lsof: every
# process with a file open under the directory, by descriptor
# name, excluding this process. No start time can be had, so
# identity rides the fresh-rescan property the release already
# relies on: a pid is killed only if a fresh scan still shows
# it holding the directory, which a recycle cannot fake.
# The directory is canonicalised first, because lsof names the
# real path (/private/tmp where the caller said /tmp).
# Input: directory path.
# Output: hash of holder pid to undef (no captured start time).
sub _holders_darwin {
    my ($dir) = @_;
    require Cwd;
    my $real = Cwd::abs_path($dir);
    $real = $dir if !defined $real || $real eq '';
    return () if !-d $real;
    my $lsof = -x '/usr/sbin/lsof' ? '/usr/sbin/lsof' : 'lsof';
    my $fh;
    return () if !open $fh, '-|', $lsof, '-nP', '-Fpfn', '+D', $real;
    my ( %holders, $pid, $fd );
    while ( my $line = <$fh> ) {
        chomp $line;
        if ( $line =~ /\Ap(\d+)\z/ ) { $pid = $1; $fd = undef; next }
        if ( $line =~ /\Af(.+)\z/ )  { $fd  = $1; next }

        # A holder holds a descriptor. cwd, txt and the other
        # named entries are not descriptors: the Linux fd scan
        # never sees them, and a bystander merely chdir'd into
        # the tree must not be ended for it (Hugo L1).
        next if !defined $pid || !defined $fd || $fd !~ /\A\d/;
        next if $line !~ /\An(.+)\z/;
        my $name = $1;

        # lsof -F escapes names: newline, carriage return and
        # tab as backslash letters, a literal backslash doubled.
        # One left-to-right pass unescapes, so a literal
        # backslash-n never conflates with a newline.
        $name =~ s/\\(\\|n|r|t)/$1 eq 'n' ? "\n" : $1 eq 'r' ? "\r" : $1 eq 't' ? "\t" : '\\'/ge;
        $holders{$pid} = undef
          if $name eq $real || $name =~ /^\Q$real\E\//;
    }
    close $fh;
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
            # killed only if it still holds the directory -
            # holding it is the holder's defining property, so
            # that evidence cannot be fooled by a recycle (Q
            # round 2 claim 1, PR 336).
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
# working root, canonicalised. A suite is a process tree rooted
# at a driver that shares one working root (its checkout) with
# every run of that suite, so the registering process's working
# directory is the identity its suite's runs have in common -
# the pins for issue 381 stage exactly that and judge only the
# outcomes it produces.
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

sub register {
    my ($dir) = @_;
    return if !defined $dir || !-d $dir;
    my $root = registry_root();
    if ( !-d $root ) {
        # A racing process may create the root between the check
        # and the mkdir; only a root that is still absent after a
        # failed mkdir is a reason to give up (Q claim 7, PR 336).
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
    return if $ENV{DD_HARNESS_STEWARD_CHILD};
    if ( _windows_watch_blind() ) {
        _warn_blind_watch_once();
        return;
    }
    return if $STEWARD_STARTED_FOR && $STEWARD_STARTED_FOR == $$;
    my $module_path = $INC{'Local/TempSteward.pm'} or return;
    my $lib_dir     = $module_path;
    $lib_dir =~ s{/Local/TempSteward\.pm\z}{};
    $lib_dir = File::Spec->rel2abs($lib_dir);
    my $err = File::Spec->catfile( registry_root(), "steward-$$.err" );
    require Developer::Dashboard::GoRoutine;
    my $starttime = _starttime($$) // '';
    # The started flag is set only after a successful spawn (Q
    # claim 5, PR 336): a spawn that fails or throws leaves the
    # flag unset, so the next registration retries instead of the
    # process's directories going unmonitored for its lifetime.
    # The spawn is eval-guarded for the same reason - a failure
    # here must never break the caller's own work.
    my $pid = eval {
        Developer::Dashboard::GoRoutine::spawn(
            [   $^X, "-I$lib_dir", '-MLocal::TempSteward', '-e',
                'Local::TempSteward::steward_main()' ],
            {   env => {
                    %ENV,
                    DD_HARNESS_STEWARD_CHILD => 1,
                    STEWARD_OWNER_PID        => $$,
                    STEWARD_OWNER_STARTTIME  => $starttime,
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
    # as the registry entries are (Q round 2 claim 2, PR 336): a
    # non-digit owner pid is treated as absent, so the steward
    # exits without acting rather than dying inside the liveness
    # check; a non-digit start time is treated as absent, so
    # liveness falls back to existence alone and can never
    # manufacture a death for a live owner.
    my $owner_pid = $ENV{STEWARD_OWNER_PID};
    $owner_pid = undef if !defined $owner_pid || $owner_pid !~ /\A\d+\z/;
    return if !$owner_pid;
    my $owner_starttime = $ENV{STEWARD_OWNER_STARTTIME};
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
                # Issue 381: a directory still held when its owner
                # dies is the suite's living work standing in it,
                # not the dead owner's leftover - the owner is
                # often a short-lived setup member of a suite that
                # runs on without it. The steward leaves a held
                # directory standing; the owner's own suite's next
                # registration sweep is its reaper.
                my %holders = _holders( $entry->{path} );
                next if %holders;
                _release( $entry->{path} );
            }
            return;
        }
        _cap_owner_files($owner_pid);
        Time::HiRes::sleep($POLL);
    }
}

sub _cap_owner_files {
    my ($owner_pid) = @_;
    for my $pair ( _entries() ) {
        my ( $file, $entry ) = @$pair;
        next if $entry->{pid} != $owner_pid;
        _cap_tree( $entry->{path}, 0 );
    }
    return;
}

sub _cap_tree {
    my ( $dir, $depth ) = @_;
    return if $depth > 6 || !-d $dir;
    opendir my $dh, $dir or return;
    my @names = readdir $dh;
    closedir $dh;
    for my $name (@names) {
        next if $name eq '.' || $name eq '..';
        my $path = File::Spec->catfile( $dir, $name );
        next if -l $path;
        if ( -d $path ) {
            _cap_tree( $path, $depth + 1 );
            next;
        }
        next if !-f $path;
        my @st = stat $path;
        next if !@st;
        my $allocated = ( $st[12] || 0 ) * 512;
        next if $allocated <= $CAP_BYTES;
        if ( open my $fh, '+<', $path ) {
            truncate( $fh, 0 );
            close $fh;
        }
    }
    return;
}

1;

__END__

=pod

=head1 NAME

Local::TempSteward - the test harness's temp-directory steward

=head1 PURPOSE

Registers the temporary directories the probe helpers create,
releases them when their owning run ends by any path, and bounds
the space any one file under them can consume.

=head1 WHY IT EXISTS

The probe helpers build their homes and scratch directories as
File::Temp directories whose cleanup runs only on a normal process
exit (issue 324). A killed or wedged run leaked the whole
directory, a child left standing could hold a deleted log open so
the space stayed consumed invisibly, and a flooding fixture's log
grew without bound on a small temporary filesystem. The machine
guard bounds the impact after hours; this steward is the harness's
own arrangement, so a run's directories are released when the run
ends and its files are capped while it runs. On Windows the owner
watch needs Win32::API for an exact-pid exit proof; without it the
watch refuses loudly rather than guessing, registration records
directories unmonitored and starts no steward, and the machine
guard is what reclaims them. Records needing no liveness verdict
are still pruned blind - an aged record the reader rejects, and a
record whose directory is already gone - while no standing
directory is ever released without the query.

=head1 WHEN TO USE

Use it from a harness helper that creates a temporary directory a
test run depends on: register the directory at creation and the
steward covers its release. Test files do not call it directly;
they build homes through the probe helpers as before.

=head1 HOW TO USE

  use Local::TempSteward ();
  my $home = tempdir( CLEANUP => 1 );
  Local::TempSteward::register($home);

Registration records the directory with the calling process's pid
and start time and the suite scope (the calling process's working
root), sweeps its own suite's dead runs' directories still
standing - never another suite's, however dead their registering
process is (issue 381) - and starts the calling process's one
steward. Nothing else is required of the caller, and normal-exit
cleanup is unchanged: the File::Temp removal still happens first,
and the steward's later release of the same path is a no-op.

=head1 WHAT USES IT

Local::WebSocketProbe registers every home it builds, and
Local::BrowserProbe registers its scratch directory. The steward
process is this same module run with steward_main, reading its
owner from its environment.

=head1 EXAMPLES

Example: a test process builds a home through the probe, is
killed, and its fixture child is left standing with a log open
inside the home. The steward sees its owner die but leaves the
held home standing - the fixture may be the suite's living work
(issue 381) - and the suite's next run, registering its own home,
sweeps the dead run's entry: it ends the holder (TERM, a short
grace, then KILL), removes the tree, and drops the registry
entry, so nothing holds the deleted log. A home nobody stands in
is released by the steward itself within a poll interval of the
death.

=cut
