package Developer::Dashboard::ProcessSupervision;

use strict;
use warnings;

our $VERSION = '6.59';

use Exporter 'import';

use Capture::Tiny qw(capture);
use Config qw(%Config);
use Cwd qw(getcwd);
use Errno qw(EAGAIN EWOULDBLOCK ESRCH);
use Fcntl qw(LOCK_EX LOCK_NB);
use File::Spec;
use Time::HiRes qw(sleep time);

# POSIX WITHOUT IMPORTING, deliberately. This module only uses fully
# qualified POSIX calls, so filehandle close remains Perl's built-in and
# reports buffered write failures.
use POSIX ();

use Developer::Dashboard::Platform qw(command_in_path is_windows);

# Capture the directory in which Perl loaded its process helpers. Relative
# @INC entries remain relative after chdir, but a fresh child would resolve
# them against its new cwd rather than the location that loaded this runtime.
our $PERL_LIBRARY_BASE = getcwd();

# These are exported into the consuming package rather than called as functions,
# so every existing call site stays `$self->_helper(...)` unchanged. Perl resolves
# a method call through the invoking package's symbol table, so an imported sub is
# found there and receives $self as its first argument - which is the signature
# these already had as methods.
#
# That is not a stylistic choice. Two of them call helpers that legitimately
# DIFFER between the consuming modules: _pid_is_running calls _read_process_state,
# and _replace_state_file calls _replace_path_via_powershell. Keeping method
# dispatch means each consumer's own version is used, preserving today's behaviour
# exactly. Extracting these as plain functions would bind them to one version and
# silently change the other module - against a test suite that would stay green,
# because each version satisfies its own module's tests.
our @EXPORT_OK = qw(
    _perl_library_args
    _current_perl_command
    _dashboard_core_helper_path
    _descriptor_is_inherited_pipe
    _open_file_descriptors
    _overwrite_state_file_in_place
    _pid_is_running
    _lifetime_owner_pid
    _lifetime_owner_is_gone
    _lifetime_owner_poll_seconds
    _pid_namespace_id
    _powershell_command
    _powershell_single_quote
    _taskkill_command
    _netstat_command
    _process_exists
    _read_process_env_marker
    _reap_child_process
    _rename_path
    _replace_state_file
    _source_is_movable
    _unlink_path
    _helper_file_supports_internal_command
    _same_pid_namespace
    _close_inherited_fds
    _bounded_system
    _stop_deadline_spent
    _charged_sleep
    _lock_file_until_stop_deadline
    _refuse_unknown_stop_scan
    _rethrow_unknown_stop_scan
);

# _reap_child_process($pid)
# Reaps one direct runtime child when it has already exited so background
# lifecycle helpers do not accumulate zombie processes.
# Input: process id integer.
# Output: boolean true when waitpid reaped the child.
sub _reap_child_process {
    my ( $self, $pid ) = @_;
    # A QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS. waitpid below reads the
    # reaped child's status into $?, and without this guard that value stays set
    # in the caller after a question - "is this pid still mine to reap" - has been
    # answered. Same rule as _read_process_state and the rest of the $?-touching
    # functions; the copies this sub was extracted from were missing it, and the
    # leak only became visible once a test process ended with the stale value.
    local $?;
    return 0 if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    if ( is_windows() ) {
        # A GoRoutine (CreateProcess) child is reaped through the native
        # process API, because waitpid below cannot reliably see one once
        # its process object is gone. A pid the spawn registry does not
        # know falls through to waitpid, which keeps its existing behaviour
        # for any other direct child.
        require Developer::Dashboard::GoRoutine;
        return 1 if Developer::Dashboard::GoRoutine::reap_child($pid);
    }
    my $waited = waitpid( $pid, 1 );
    return $waited == $pid ? 1 : 0;
}

# _process_has_exited($pid)
# Native exit proof for one pid, independent of the existence probe. The
# GoRoutine XS check asks the operating system for the process's completion
# state directly (waitid on POSIX, the process object's signalled state on
# Windows), so it can prove a pid has exited in exactly the case the probe
# cannot: on Windows the probe degrades to a bare kill(0) when the Win32 API
# import has failed, and kill(0) keeps answering yes for an exited process
# whose object lingers while a handle to it is held (proof 312, item 33).
# The proof is one-directional: it only ever vetoes a "running" answer, and
# any doubt - a live process, an uninspectable pid, an XS error - answers
# false here and leaves the decision to the checks around it, so behaviour
# is unchanged wherever this proof does not positively fire. Called as a
# plain function, not a method: it needs no object state and no per-module
# variation. Input: process id integer. Output: boolean true when the pid
# has provably exited.
sub _process_has_exited {
    my ($pid) = @_;
    require Developer::Dashboard::GoRoutine;
    my $exited = eval { Developer::Dashboard::GoRoutine::process_exited($pid) };
    return $exited ? 1 : 0;
}

# _pid_is_running($pid)
# Determines whether one runtime-managed pid is still alive after opportunistic
# child reaping.
# Input: process id integer.
# Output: boolean true when the process is still running.
sub _pid_is_running {
    my ( $self, $pid ) = @_;
    return 0 if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    return 0 if $self->_reap_child_process($pid);
    return 0 if ( $self->_read_process_state($pid) || '' ) eq 'Z';
    return 0 if _process_has_exited($pid);
    return $self->_process_exists($pid) ? 1 : 0;
}

# _lifetime_owner_pid()
# Returns the pid this runtime's lifetime is tied to. A starter opts in
# by exporting DEVELOPER_DASHBOARD_LIFETIME_PID before it starts the
# runtime; every process the runtime starts inherits it. It exists for
# starters that can be killed without ever running a stop, such as a
# test run ended by a CI stop-all: the web, the supervisor and the loops
# are all detached, so nothing else would ever end them. An ordinary
# user never sets it, so a runtime started from a shell still outlives
# that shell exactly as before. The calling process's own pid is
# refused, so a process cannot be tied to itself. This is the one
# reader of the variable: the collector supervisor, each collector loop
# and the web owner watcher all go through it.
# Input: none.
# Output: pid integer, or undef when no usable owner pid is set.
sub _lifetime_owner_pid {
    my ($self) = @_;
    my $value = $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID};
    # An explicit undef, never a bare return: callers build a hash with
    # this value in list context, and an empty list there would shift
    # the next key into the pid slot and make an ordinary user look
    # opted in to an owner that can never be alive.
    return undef if !defined $value || $value !~ /\A\d+\z/ || $value < 1;    ## no critic (ProhibitExplicitReturnUndef)
    return undef if $value == $$;                                             ## no critic (ProhibitExplicitReturnUndef)
    return $value + 0;
}

# _lifetime_owner_is_gone($owner)
# Counts one liveness poll of the opted-in lifetime owner and reports
# whether it is now confirmed dead. The owner must be seen dead on two
# polls in a row, so one failed liveness probe cannot end a healthy
# process; a live poll resets the count. Liveness is the consumer's own
# _pid_is_running, reached by method dispatch like every other helper
# here, so the identical platform-aware path runs on Windows.
# Input: owner-state hash reference the caller keeps across polls (pid,
# dead_polls). An undef pid means the starter did not opt in.
# Output: boolean true once the owner has been dead on two polls in a
# row, false otherwise.
sub _lifetime_owner_is_gone {
    my ( $self, $owner ) = @_;
    return 0 if ref($owner) ne 'HASH' || !defined $owner->{pid};
    if ( $self->_pid_is_running( $owner->{pid} ) ) {
        $owner->{dead_polls} = 0;
        return 0;
    }
    $owner->{dead_polls}++;
    return $owner->{dead_polls} >= 2 ? 1 : 0;
}

# _lifetime_owner_poll_seconds()
# Returns how many seconds pass between two polls of the opted-in
# lifetime owner in a process that has no faster loop of its own to
# poll from. Two dead polls in a row are needed, so such a process ends
# about twice this long after its owner dies.
# Input: none.
# Output: seconds number.
sub _lifetime_owner_poll_seconds {
    return 5;
}

# _replace_state_file($source, $target)
# Replaces one runtime state file with a prepared temporary file, including a
# Windows-specific retry path when the destination already exists and plain
# rename replacement semantics are unavailable.
# Input: temporary source path and final state-file path.
# Output: true value after the target file has been replaced.
sub _replace_state_file {
    my ( $self, $source, $target ) = @_;
    return 1 if $self->_rename_path( $source, $target );

    my $rename_error = $!;
    if ( $self->is_windows ) {
        # A rename can fail two ways: the target already exists (a collision,
        # where the source itself is movable) or the source is locked against
        # rename/delete (which the writer itself holds briefly after close).
        # Only the second case goes straight to the in-place overwrite: it
        # reads the source (which still works while the source is locked) and
        # rewrites the target without ever removing it, so a reader never
        # finds the target missing. The unlink-then-rename and PowerShell
        # paths below delete the target first and can leave it missing for
        # seconds (PowerShell startup) while a locked source defeats every
        # move, which starved loop_state and killed the t/07 stale-loop
        # test at 580.
        if ( !$self->_source_is_movable($source) ) {
            my ( $overwrite_ok, $overwrite_error ) = $self->_overwrite_state_file_in_place( $source, $target );
            return 1 if $overwrite_ok;
            if ( defined $overwrite_error && $overwrite_error ne '' ) {
                chomp $overwrite_error;
                $rename_error = "$rename_error; in-place overwrite fallback failed: $overwrite_error";
            }
        }
        for my $attempt ( 1 .. 10 ) {
            my ( $fallback_ok, $fallback_error ) = $self->_replace_path_via_powershell( $source, $target );
            return 1 if $fallback_ok;
            if ( defined $fallback_error && $fallback_error ne '' ) {
                chomp $fallback_error;
                $rename_error = "$rename_error; PowerShell Move-Item fallback failed: $fallback_error";
            }
            my ( $overwrite_ok, $overwrite_error ) = $self->_overwrite_state_file_in_place( $source, $target );
            return 1 if $overwrite_ok;
            if ( defined $overwrite_error && $overwrite_error ne '' ) {
                chomp $overwrite_error;
                $rename_error = "$rename_error; in-place overwrite fallback failed: $overwrite_error";
            }
            last if $attempt == 10;
            sleep 0.05;
            return 1 if $self->_rename_path( $source, $target );
            $rename_error = $!;
        }
    }

    die "Unable to rename $source to $target: $rename_error";
}

# _rename_path($source, $target)
# Wraps rename so tests can simulate platform-specific file replacement
# failures without mutating the real filesystem behavior globally.
# Input: source file path and destination file path.
# Output: true when the rename succeeds, false otherwise.
sub _rename_path {
    my ( $self, $source, $target ) = @_;
    return rename $source, $target;
}

# _unlink_path($path)
# Wraps unlink so tests can observe cleanup and Windows replacement retries in
# isolation from the caller.
# Input: one filesystem path string.
# Output: true when the path was removed, false otherwise.
sub _unlink_path {
    my ( $self, $path ) = @_;
    return unlink $path;
}

# _source_is_movable($source)
# Probes whether a prepared temporary file can be renamed, to tell a target
# collision (the rename failed only because the destination exists) from a
# locked source (the rename fails because the source itself cannot be moved).
# Renames the source to a probe name and straight back, so the file ends up
# exactly where it started; uses the real rename, not the _rename_path
# wrapper, so a test stubbing that wrapper to simulate a collision still sees
# the true movability of the file on disk.
# Input: temporary source path string.
# Output: true when the source renames away and back, false otherwise.
sub _source_is_movable {
    my ( $self, $source ) = @_;
    my $probe = $source . '.movable-probe';
    return 0 if !CORE::rename( $source, $probe );
    CORE::rename( $probe, $source )
      or die "Unable to restore $source after movability probe: $!";
    return 1;
}

# _overwrite_state_file_in_place($source, $target)
# Rewrites one runtime state target in place from the prepared temporary
# payload when Windows denies delete-or-move replacement but still permits a
# direct overwrite.
# Input: temporary source path and final state-file path.
# Output: boolean publication flag and optional failure or cleanup text. A
#         source unlink failure after a complete target write returns success,
#         warns, and leaves the source path visible for later cleanup.
sub _overwrite_state_file_in_place {
    my ( $self, $source, $target ) = @_;
    return ( 0, '' ) if !$self->is_windows;
    return ( 0, "Refusing non-regular state source $source" ) if -l $source || !-f $source;
    open my $source_fh, '<:raw', $source or return ( 0, "Unable to read $source for in-place overwrite: $!" );
    local $/;
    local $! = 0;
    my $content = <$source_fh>;
    my $source_read_error = $!;
    return ( 0, "Unable to read $source for in-place overwrite: $source_read_error" )
      if $source_read_error;
    if ( !close $source_fh ) {
        return ( 0, "Unable to close $source after in-place overwrite read: $!" );
    }
    my $target_exists = -e $target || -l $target;
    return ( 0, "Refusing non-regular state target $target" )
      if -l $target || ( $target_exists && !-f $target );
    my $prior;
    if ($target_exists) {
        open my $prior_fh, '<:raw', $target
          or return ( 0, "Unable to read prior $target before in-place overwrite: $!" );
        local $! = 0;
        $prior = <$prior_fh>;
        my $prior_read_error = $!;
        if ($prior_read_error) {
            my $read_error = $prior_read_error;
            close $prior_fh;
            return ( 0, "Unable to read prior $target before in-place overwrite: $read_error" );
        }
        if ( !close $prior_fh ) {
            return ( 0, "Unable to close prior $target before in-place overwrite: $!" );
        }
    }
    open my $target_fh, '>:raw', $target
      or return ( 0, "Unable to open $target for in-place overwrite: $!" );
    my $write_ok = print {$target_fh} ( defined $content ? $content : '' );
    my $write_error = $!;
    my $close_ok = close $target_fh;
    my $close_error = $!;
    if ( !$write_ok || !$close_ok ) {
        my $reason = !$write_ok
          ? "Unable to write $target during in-place overwrite: $write_error"
          : "Unable to close $target during in-place overwrite: $close_error";
        if ($target_exists) {
            my $restore_fh;
            if ( !open $restore_fh, '>:raw', $target ) {
                return ( 0, "$reason; unable to reopen prior $target for restoration: $!" );
            }
            my $restore_write = print {$restore_fh} ( defined $prior ? $prior : '' );
            my $restore_write_error = $!;
            my $restore_close = close $restore_fh;
            my $restore_close_error = $!;
            return ( 0, "$reason; prior $target could not be restored: "
                  . ( !$restore_write ? $restore_write_error : $restore_close_error ) )
              if !$restore_write || !$restore_close;
        }
        else {
            $self->_unlink_path($target)
              or return ( 0, "$reason; unable to remove incomplete $target: $!" );
        }
        return ( 0, $reason );
    }
    if ( !$self->_unlink_path($source) ) {
        my $cleanup_error = $! || 'unknown cleanup error';
        my $message = "Unable to remove replaced state source $source after committing target $target: $cleanup_error";
        warn "$message\n";
        return ( 1, $message );
    }
    return ( 1, '' );
}

# _open_file_descriptors()
# Lists the current process file-descriptor numbers from procfs or /dev/fd so
# detached runtime children can close inherited caller pipes safely.
# Input: none.
# Output: sorted list of descriptor integers.
sub _open_file_descriptors {
    my ($self) = @_;
    if ( is_windows() ) {
        # There is no /proc or /dev/fd on Windows, so there is no
        # directory to list descriptors from. Probe the CRT descriptor
        # table instead: a descriptor that duplicates is open, one that
        # does not is not. The bound is the common CRT table size; a
        # detached child only ever inherits low-numbered descriptors,
        # and the standard three are always found this way, so the
        # listing still includes stdin.
        my @fds;
        for my $fd ( 0 .. 1023 ) {
            my $handle;
            if ( open( $handle, '<&', $fd ) || open( $handle, '>&', $fd ) ) {
                push @fds, $fd;
                close $handle;
            }
        }
        return @fds;
    }
    my %seen;
    my @fds;
    for my $path ( Developer::Dashboard::ProcessSupervision::_fd_candidate_paths($self) ) {
        my ($fd) = $path =~ m{(\d+)\z};
        $fd += 0;
        next if $seen{$fd}++;
        push @fds, $fd;
    }
    return sort { $a <=> $b } @fds;
}

# _fd_candidate_paths()
# Returns procfs and devfs descriptor paths; isolated as a method so tests can
# supply duplicated directory entries on hosts without both descriptor trees.
# Input: none.
# Output: list of descriptor-path strings.
sub _fd_candidate_paths {
    my ($self) = @_;
    return ( glob('/proc/self/fd/*'), glob('/dev/fd/*') );
}

# _descriptor_is_inherited_pipe($fd)
# Returns whether one descriptor currently points at an inherited capture or
# IPC endpoint that a detached runtime child should close after stdio has been
# redirected.
# Input: descriptor integer.
# Output: boolean true when the descriptor target is an inherited pipe,
# socketpair, or anonymous kernel handle.
sub _descriptor_is_inherited_pipe {
    my ( $self, $fd, %args ) = @_;
    return 0 if !defined $fd || $fd !~ /^\d+$/;
    my $handle;
    open( $handle, '<&', $fd ) or open( $handle, '>&', $fd ) or return 0;
    my $pipe   = -p $handle ? 1 : 0;
    my $socket = -S $handle ? 1 : 0;
    close $handle;
    return 1 if $pipe;
    return 0 if !$args{close_ipc};
    return 1 if $socket;
    my $target = _fd_link_target($fd);
    return defined($target) && $target =~ /^anon_inode:/ ? 1 : 0;
}

# Linux anonymous kernel handles have no ordinary socket or pipe file type.
# Keep their procfs identity check while using portable fstat for other FDs.
sub _fd_link_target {
    my ($fd) = @_;
    my $target = readlink("/proc/self/fd/$fd");
    return defined $target ? $target : readlink("/dev/fd/$fd");
}

# _current_perl_command()
# Resolves a runnable Perl interpreter path for detached helper launches,
# including Windows sessions where $^X can point at a nonexistent local::lib
# shim path.
# Input: none.
# Output: executable path string for the current Perl interpreter.
sub _current_perl_command {
    my ($self) = @_;
    if ($self->is_windows) {
        return command_in_path('perl')     if command_in_path('perl');
        return command_in_path('perl.exe') if command_in_path('perl.exe');
    }
    return $^X if defined $^X && $^X ne '' && -f $^X;
    return command_in_path('perl')     if command_in_path('perl');
    return command_in_path('perl.exe') if command_in_path('perl.exe');
    return $^X;
}

# _perl_library_args()
# Builds literal Perl -I arguments for string-valued entries in the current
# interpreter's @INC, preserving its active module search path in native child
# processes that cannot inherit in-memory use lib changes. Relative entries are
# made absolute against the directory that loaded this helper. Every path is
# canonicalised (File::Spec->canonpath): on Windows @INC routinely mixes
# separators, because Strawberry Perl and local::lib PERL5LIB entries use
# forward slashes (e.g. C:\...\try\lib\perl5/MSWin32-x64-multi-thread), while
# the spawned child must receive the native form the dashboard's own path
# comparisons and the t/236 contract expect.
# Input: none; reads the current interpreter's @INC.
# Output: list of -I<path> argument strings; reference hooks are omitted because
#         they are not filesystem paths and cannot be passed to another Perl.
sub _perl_library_args {
    my ($self) = @_;
    my $base = $PERL_LIBRARY_BASE || getcwd();
    return map {
        my $path = $_;
        $path = File::Spec->rel2abs( $path, $base ) if !File::Spec->file_name_is_absolute($path);
        $path = File::Spec->canonpath($path);
        "-I$path";
    } grep { defined && !ref && length } @INC;
}

# _powershell_command()
# Resolves the PowerShell executable to invoke on Windows. Tries PATH under both
# spellings, then the SystemRoot install path, because a Windows host commonly has
# powershell.exe present at its standard location while PATH does not name it.
# Shared by RuntimeManager and CollectorRunner (DD-753): RuntimeManager previously
# hardcoded the bare string at four call sites and so failed through system() with
# an empty capture, while CollectorRunner resolved it and named the failure.
# Called as a plain function, not a method - it needs no object state.
# Input: none.
# Output: a usable PowerShell command string, or the empty string when none
#         resolves or the host is not Windows. Callers branch on empty and report
#         which executable was missing.
sub _powershell_command {

    # Issue 618: no host gate of its own. Every caller
    # stands in its own Windows branch already, and a
    # second judgement here, in this package's spelling,
    # answered empty to a caller that had rightly taken
    # that branch - unknown over a PowerShell standing
    # on PATH. Off Windows nothing resolves in practice:
    # no PATH spelling and no SystemRoot file.
    return command_in_path('powershell')     if command_in_path('powershell');
    return command_in_path('powershell.exe') if command_in_path('powershell.exe');
    my $system_root = $ENV{SystemRoot} || 'C:\\Windows';
    my $fallback = File::Spec->catfile( $system_root, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe' );
    return $fallback if -f $fallback;
    return '';
}

# _taskkill_command()
# Resolves the taskkill executable _send_signal shells out to on
# Windows. A bare 'taskkill' handed to system() is resolved by
# CreateProcess, which only appends .exe, so a .bat on PATH is
# invisible to it - the t/09 fake taskkill.bat never ran and build
# #269 died reading the args file it never wrote (the real taskkill
# ran instead and exited 128 for the nonexistent pids; micro t/988
# proved it). Resolving here through command_in_path, which expands
# PATHEXT, finds the .bat, and the absolute path runs it through cmd.
# Falls back to System32 taskkill.exe when PATH cannot find it, and
# to the bare name when even that is absent, so callers that stub
# capture keep their existing behaviour. Called as a plain function,
# not a method - it needs no object state.
# Input: none.
# Output: taskkill path string (resolved, System32 fallback, or bare name).
sub _taskkill_command {
    return 'taskkill' if !is_windows();
    my $resolved = command_in_path('taskkill');
    return $resolved if defined $resolved && $resolved ne '';
    my $system_root = $ENV{SystemRoot} || 'C:\\Windows';
    my $fallback = File::Spec->catfile( $system_root, 'System32', 'taskkill.exe' );
    return $fallback if -f $fallback;
    return 'taskkill';
}

# _netstat_command()
# Issue 618: resolves netstat for the Windows listener
# scan. A bare name is found by CreateProcess in System32
# before PATH and a .bat is invisible to it (Jenkins
# 1343), so resolve through command_in_path, then the
# SystemRoot System32 file. The PowerShell contract, not
# taskkill's: where nothing resolves the answer is the
# empty string exact, never the bare name, so the caller
# falls through to its PowerShell road instead of dying
# on a silent 127. No host gate of its own, for the
# _powershell_command reason: callers stand in their own
# Windows branch already.
# Input: none.
# Output: netstat path string, or the empty string.
sub _netstat_command {
    return command_in_path('netstat')     if command_in_path('netstat');
    return command_in_path('netstat.exe') if command_in_path('netstat.exe');
    my $system_root = $ENV{SystemRoot} || 'C:\\Windows';
    my $fallback = File::Spec->catfile( $system_root, 'System32', 'netstat.exe' );
    return $fallback if -f $fallback;
    return '';
}

# _powershell_single_quote($value)
# Escapes one literal string for safe use in a single-quoted PowerShell
# argument position.
# Input: raw scalar string value.
# Output: single-quoted PowerShell literal string.
sub _powershell_single_quote {
    my ($value) = @_;
    $value = '' if !defined $value;
    $value =~ s/'/''/g;
    return "'$value'";
}

# Issue 618: one shared bounded external-command road.
# $STOP_DEADLINE, when set, is the ONE absolute wall-clock
# deadline (Time::HiRes time) every stop command and process
# scan is charged to: a stop entry sets it once and no burst,
# phase or leaf may reset it, so a hang per pid can never
# multiply and scans are charged to the same ceiling as the
# sends. $EXTERNAL_COMMAND_SECONDS is the per-command bound
# that stands whether or not a deadline does, so a hung table
# read outside a stop is bounded too. Both live here, in the
# one module every leaf already shares, so no road can read a
# second deadline of its own.
our $STOP_DEADLINE;
our $EXTERNAL_COMMAND_SECONDS = 15;

# _stop_deadline_spent()
# True where a shared stop deadline stands and the wall clock
# has reached it. No deadline is never spent: outside a stop
# every wait keeps its own established bound.
sub _stop_deadline_spent {
    return defined $STOP_DEADLINE && time() >= $STOP_DEADLINE ? 1 : 0;
}

# _charged_sleep($seconds, $sleep_callback)
# One stop wait's sleep, charged to the shared ceiling: where
# a deadline stands the sleep is cut at it, and a deadline
# already spent sleeps nothing, so a poll loop entered past
# the ceiling reaches its verdict at once instead of sleeping
# its whole private window uncharged. Outside a stop it is
# the plain sleep it replaces. The loop's own poll count or
# condition still decides the verdict: this bounds the
# waiting, it judges nobody.
# Input: requested seconds and an optional CODE reference for sleeping.
# Output: the return value from the selected sleep callback.
sub _charged_sleep {
    my ( $seconds, $sleep_callback ) = @_;
    return 0 if !defined $seconds || $seconds <= 0;
    if ( defined $STOP_DEADLINE ) {
        my $left = $STOP_DEADLINE - time();
        return 0 if $left <= 0;
        $seconds = $left if $left < $seconds;
    }
    # Keep fractional precision by default, while allowing a caller
    # to provide its package-local sleep seam for deterministic tests.
    $sleep_callback = \&Time::HiRes::sleep if !defined $sleep_callback;
    die "Sleep callback must be a code reference\n"
      if ref($sleep_callback) ne 'CODE';
    return $sleep_callback->($seconds);
}

# _lock_file_until_stop_deadline($fh, $path, $label)
# Acquires an exclusive file lock. Outside a stop it keeps the
# blocking lock behavior; inside a stop it polls nonblocking under
# the shared deadline and returns false rather than hanging teardown.
# Input: open filehandle, path for diagnostics, and descriptive label.
# Output: true when locked, false when the stop deadline expires.
sub _lock_file_until_stop_deadline {
    my ( $fh, $path, $label ) = @_;
    $label = 'file' if !defined $label || $label eq '';
    if ( !defined $STOP_DEADLINE ) {
        flock( $fh, LOCK_EX ) or die "Unable to lock $label $path: $!";
        return 1;
    }
    while (1) {
        local $! = 0;
        return 1 if flock( $fh, LOCK_EX | LOCK_NB );
        my $error = 0 + $!;
        die "Unable to lock $label $path: $!"
          if $error != EWOULDBLOCK && $error != EAGAIN;
        my $remaining = $STOP_DEADLINE - time();
        if ( $remaining <= 0 ) {
            warn "d2 stop: shared deadline expired waiting for $label lock $path; state retained\n";
            return 0;
        }
        my $interval = $remaining < 0.02 ? $remaining : 0.02;
        _charged_sleep($interval);
    }
}

# _refuse_unknown_stop_scan($exit_code, $what, $nomatch_stderr, $absent_falls_through, $per_pid_stdout, $allow_silent_no_match, $pid)
# Ryan's rulings, issue 618: unknown refuses, and an
# ordinary nonzero scan inside a stop is unknown too. A
# scan ended at its bound answers 124, one killed by a
# signal 128 plus the signal, and ss, ps -eo or a CIM
# table exiting nonzero has no legitimate nobody shape -
# they exit 0 on nobody - so empty must never read as
# nobody: a failed ss released the port and a failed ps
# made a burst a clean success over whoever stood. Where
# a stop deadline stands the scan dies by name, so the
# refusal travels to the verdict whichever bound or
# failure ended it. Outside a stop a query keeps
# degrading as it always did: no rows, no die, so a slow
# or failing table read in a readiness poll is not fatal.
# The third argument is passed only where the tool itself
# tells a legitimate nobody apart by silence: lsof and
# netstat no match, and a per-pid ps or CIM read of a gone
# pid. That nobody is exit 1 silent, exactly - never any
# silent nonzero. A fork or spawn failure in the bounded
# road answers 127 silent, and a scan that never ran must
# refuse, not read as the no match it never looked for;
# the bound's 124, a signal death and nonzero with stderr
# refuse likewise. The fourth argument stands only where
# another road beside this scan can answer (lsof beside
# proc, netstat beside PowerShell): there the bounded
# road's own 127 Can't exec shape is the tool absent, not
# unknown, and the caller falls through to that road.
# Silent 127 never takes it, and no other scan does - a
# missing identity read has no second road to answer it.
# The sixth argument is for a silent exit-1 no-match answer.
# When the caller provides a per-pid value, the seventh
# argument must also prove that pid absent with ESRCH;
# permission failures and other silent errors stay unknown.
# Whole-table no-match consumers do not provide a pid.
# The fifth argument stands only on a per-pid ps read, and
# carries that read's stdout. There the gone shape is the
# shape, not every nonzero line: macOS ps writes stderr for
# a dead or out-of-range pid (Jenkins 1281, saved pid 444444
# killed an ordinary stop), so only a named missing-pid
# response with empty stdout answers nobody. A generic table
# failure, permission error, or holder on stdout refuses,
# because reading an unreadable process table as gone would
# clean a stop over a holder nobody was allowed to see. Any
# other exit, the bound and a signal death keep the
# judgements above; whole-table and listener scans never
# pass it, so their nonzero shapes are untouched.
sub _refuse_unknown_stop_scan {
    my ( $exit_code, $what, $nomatch_stderr, $absent_falls_through,
        $per_pid_stdout, $allow_silent_no_match, $pid )
      = @_;
    return 0 if !defined $STOP_DEADLINE;
    return 0 if !defined $exit_code || $exit_code == 0;
    if ( $exit_code == 124 ) {
        die "d2 stop: $what scan timed out or the stop deadline "
          . "is spent; who stands is unknown, refusing to report "
          . "the stop clean\n";
    }
    return 0
      if defined $absent_falls_through
      && $exit_code == 127
      && defined $nomatch_stderr
      && $nomatch_stderr =~ /Can't exec/;
    return 0
      if @_ > 4
      && $exit_code == 1
      && !( defined $per_pid_stdout && $per_pid_stdout =~ /\S/ )
      && defined $nomatch_stderr
      && $nomatch_stderr =~ /(?:no such process|pid too large|process .* not found)/i;
    return 0
      if defined $allow_silent_no_match && $allow_silent_no_match
      && $exit_code == 1
      && !( defined $nomatch_stderr && $nomatch_stderr =~ /\S/ )
      && ( !defined $pid || _pid_is_confirmed_absent($pid) );
    die "d2 stop: $what scan failed with exit code $exit_code; "
      . "who stands is unknown, refusing to report the stop clean\n";
}

# _pid_is_confirmed_absent($pid)
# Confirms that a per-pid query's silent no-match is explained by a
# process that is no longer present. Permission errors and invalid pids
# remain unconfirmed so callers refuse to report a clean stop.
# Input: process id integer.
# Output: true only when kill(0, $pid) fails specifically with ESRCH.
sub _pid_is_confirmed_absent {
    my ($pid) = @_;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid < 1;
    local $! = 0;
    return 0 if kill 0, $pid;
    return $! == ESRCH ? 1 : 0;
}

# _rethrow_unknown_stop_scan($error)
# An eval that guards a best-effort read must not swallow
# the refusal above: swallowed, unknown reads as unproven,
# and unproven beside a live holder has roads that answer
# clean. The refusal travels, timed out or failed alike;
# every other error keeps the eval's own established
# handling.
sub _rethrow_unknown_stop_scan {
    my ($error) = @_;
    die $error
      if defined $error
      && $error =~ /\Ad2 stop: .* scan (?:timed out or the stop deadline is spent|failed with exit code \d+);/s;
    return 0;
}

# _bounded_system(@argv)
# Runs one external command in place of a list-form system(),
# wall-clock bounded. The bound is the earlier of the shared
# stop deadline, where one stands, and the per-command bound
# from now. A deadline already spent starts nothing at all:
# charging a scan to the ceiling means the command after the
# ceiling never runs, not that it runs briefly. A command
# still standing at its bound is ended and reaped, never
# leaked, and answers 124, the timeout verdict, so every
# caller reads a truthful failure and no invented rows or
# success. Output is inherited, so a capture block around
# the call captures exactly what system() gave it, and the
# identity gate in front of every send is untouched: this
# road bounds commands, it judges no pid.
# The spawn is by the real platform, never a simulated one
# (Config, not $^O, which a caller can localise):
# GoRoutine's native spawn on POSIX (t/246: no direct Perl
# fork), in the child's own process group so the bound can
# end what the command itself spawned, and the
# asynchronous system() form on Windows, where no signal
# interrupts a synchronous wait.
# Input: command argv list, never a shell string.
# Output: raw status as system() answers it, with $? set the
# same, so "$? >> 8" beside the call reads the exit code.
sub _bounded_system {
    my (@argv) = @_;

    # The run itself is guarded: its waits and spawns never
    # leak an incidental status into the caller (t/159). The
    # one status published is the command's own verdict,
    # set here deliberately because this road stands in
    # place of a list-form system() and its callers read
    # the exit code beside the call, exactly as they read
    # system()'s. Unknown or incidental is never published.
    my $status;
    {
        local $?;
        $status = _bounded_system_run(@argv);
    }
    $? = $status;
    return $status;
}

# _bounded_system_run(@argv)
# The guarded run behind _bounded_system: every wait and
# spawn status stays local, and the command's raw verdict
# is answered as a value alone.
# Input: command argv list, never a shell string.
# Output: raw status as system() answers it.
sub _bounded_system_run {
    my (@argv) = @_;
    local $?;
    my $per = $EXTERNAL_COMMAND_SECONDS;
    $per = 15 if !defined $per || $per !~ /\A\d+(?:\.\d+)?\z/ || $per <= 0;
    my $now   = time();
    my $bound = $now + $per;
    if ( defined $STOP_DEADLINE ) {
        # A timed-out child needs a short TERM grace and a
        # bounded reap window after KILL. Reserve both inside
        # the shared stop ceiling: allowing the command to
        # run all the way to STOP_DEADLINE would make cleanup
        # extend the stop past its stated wall-clock limit.
        my $cleanup_margin = 2.5;
        my $command_deadline = $STOP_DEADLINE - $cleanup_margin;
        $bound = $command_deadline if $command_deadline < $bound;
    }
    if ( !@argv || !defined $argv[0] || $argv[0] eq '' || $bound <= $now ) {
        $? = 124 << 8;
        return $?;
    }

    # A SIGCHLD handler of the caller's must not reap this
    # child out from under the wait below: its status is this
    # command's verdict. local restores the handler on every
    # exit, and a child of the caller's ending meanwhile is a
    # zombie for at most this command's bound.
    local $SIG{CHLD} = 'DEFAULT';
    my $pid;
    if ( $Config{osname} eq 'MSWin32' ) {
        $pid = system 1, @argv;
        if ( !defined $pid || $pid < 1 ) {
            $? = 127 << 8;
            return $?;
        }
    }
    else {
        require Developer::Dashboard::GoRoutine;
        $pid = eval {
            Developer::Dashboard::GoRoutine::spawn(
                \@argv, { process_group => 1 } );
        };
        if ( !$pid ) {

            # A shebang-less shim, as execvp always answered
            # it: ENOEXEC alone retries through /bin/sh, the
            # script resolved through PATH where a bare name
            # found it. Every other failure is the absent
            # shape below, never a shell over a missing tool.
            my $error = $@ || '';
            if ( $error =~ /unable to spawn GoRoutine child process: /
                && index( $error, POSIX::strerror( POSIX::ENOEXEC() ) ) >= 0 )
            {
                my ( $program, @rest ) = @argv;
                if ( $program !~ m{/} ) {
                    for my $dir ( split /:/, $ENV{PATH} // '' ) {
                        my $cand = File::Spec->catfile(
                            $dir eq '' ? '.' : $dir, $program );
                        if ( -f $cand && -x $cand ) { $program = $cand; last }
                    }
                }
                $pid = eval {
                    Developer::Dashboard::GoRoutine::spawn(
                        [ '/bin/sh', $program, @rest ],
                        { process_group => 1 } );
                };
                $error = $@ || '' if !$pid;
            }
            if ( !$pid ) {
                $error =~ s/\Aunable to spawn GoRoutine child process: //;
                $error =~ s/ at \S+ line \d+\.?\s*\z//;
                $error =~ s/\s+\z//;
                print {*STDERR} "Can't exec \"$argv[0]\": "
                  . ( $error ne '' ? $error : 'No such file or directory' )
                  . "\n";
                $? = 127 << 8;
                return $?;
            }
        }
    }
    my $nohang = $Config{osname} eq 'MSWin32' ? 1 : POSIX::WNOHANG();
    while (1) {
        my $reaped = waitpid( $pid, $nohang );
        if ( $reaped == $pid ) {

            # A signal death is not success: the raw wait
            # status carries the signal in its low bits, so
            # "$? >> 8" read 0 for a scan killed mid-listing
            # and its partial output stood as the whole
            # table. Answer 128 plus the signal, the shell's
            # shape, so every caller reads a nonzero exit.
            $? = ( 128 + ( $? & 127 ) ) << 8 if $? & 127;
            return $?;
        }
        if ( $reaped < 0 ) {

            # Nobody to wait for and no status read: the
            # command's verdict is unknown, and unknown is a
            # failure here, never a success nobody saw.
            $? = 1 << 8;
            return $?;
        }
        last if time() >= $bound;
        sleep 0.005;
    }

    # At the bound the command is ended, not abandoned: TERM
    # to its whole group on POSIX (its own, made at the
    # spawn, so nothing outside the command can match), a
    # short grace, then KILL, and the child reaped either
    # way. The grace is bounded too, so the road answers
    # inside its bound plus that grace, never a second wait.
    my $killer;
    if ( $Config{osname} eq 'MSWin32' ) {
        $killer = _windows_end_bounded_tree($pid);
    }
    else { kill 'TERM', -$pid }
    # Issue 618: minus one is down too, in both windows,
    # exactly as the main wait loop rules it. A child ended
    # by the tree ender can answer nobody to wait for, and
    # accepting only the pid itself paid the whole grace
    # plus reap wait on every hung command. The verdict
    # stays 124 either way.
    my $reaped = 0;
    my $native_fallback_attempted = 0;
    my $grace  = time() + 0.25;
    if ( $Config{osname} eq 'MSWin32' ) {
        while ( time() < $grace ) {
            # Observe the asynchronous tree-ending helper directly.
            # The command root is deliberately unreaped here, so kill 0
            # cannot tell whether it has exited and would burn this
            # whole grace window on every timeout.
            if ($killer) {
                my $helper_wait = waitpid( $killer, $nohang );
                if ( $helper_wait == $killer || $helper_wait < 0 ) {
                    $killer = undef;
                    last;
                }
            }
            else {
                last if !kill 0, $pid;
            }
            sleep 0.005;
        }
    }
    else {
        # Do not reap the group leader before the final group
        # signal: while its PID is reserved, the PGID cannot
        # be reused by an unrelated process group. TERM may
        # end the root and leave a descendant standing, so
        # wait the bounded grace without waitpid, then KILL
        # the still-owned group before reaping the root.
        while ( time() < $grace && kill( 0, -$pid ) ) {
            sleep 0.005;
        }
        kill 'KILL', -$pid if kill( 0, -$pid );
    }
    if ( $Config{osname} eq 'MSWin32' ) {
        # taskkill is itself an asynchronous child. The preceding
        # grace window is spent checking the command root; give the
        # taskkill helper its own short bounded chance to finish the
        # tree before ending it. Both windows stay inside the 2.5
        # seconds reserved above, and the native child signal remains
        # the fallback for an unreaped command root.
        if ($killer) {
            my $helper_bound = time() + 0.25;
            while ( time() < $helper_bound ) {
                my $helper_wait = waitpid( $killer, $nohang );
                if ( $helper_wait == $killer || $helper_wait < 0 ) {
                    $killer = undef;
                    last;
                }
                sleep 0.005;
            }
            kill 9, $killer if $killer;
            if ( $killer && !$reaped ) {
                # If the helper cannot be reaped within its own bound,
                # make one final native attempt against the command
                # child. Keep its PID unreaped until the helper is
                # confirmed gone so taskkill cannot race PID reuse.
                kill 9, $pid;
                $native_fallback_attempted = 1;
            }
        }
    }
    my $reap_bound = time() + 2;
    while ( time() < $reap_bound && ( !$reaped || $killer ) ) {
        if ($killer) {
            my $helper_wait = waitpid( $killer, $nohang );
            $killer = undef if $helper_wait == $killer || $helper_wait < 0;
        }
        if ( !$killer && !$reaped ) {
            my $wait_result = waitpid( $pid, $nohang );
            if ( $wait_result == $pid || $wait_result < 0 ) {
                $reaped = 1;
            }
            elsif ( $Config{osname} eq 'MSWin32'
                && !$native_fallback_attempted )
            {
                # The tree helper has finished, but its command root
                # still stands. Only now may the native child fallback
                # end it; the PID could not have been reused before
                # this point because the root remained unreaped.
                kill 9, $pid;
                $native_fallback_attempted = 1;
            }
        }
        sleep 0.005 if !$reaped || $killer;
    }
    warn "Unable to reap Windows taskkill helper within the reserved cleanup window\n"
      if $killer && $Config{osname} eq 'MSWin32';
    warn "Unable to reap timed-out command within the reserved cleanup window\n"
      if !$reaped;
    $? = 124 << 8;
    return $?;
}

# _windows_end_bounded_tree($pid)
# Ends one hung bounded command on Windows, tree and all.
# Jenkins 1291 proved kill 9 alone never landed the reap
# (2 bound + 0.25 grace + the whole 2 second reap wait),
# and a root-only end leaks what the command itself
# spawned - cmd plus its child, PowerShell plus its own -
# where POSIX ends the command's own group. The tree here
# is not a recorded process judged from a file: it is the
# child this road spawned itself and has not reaped, so
# its pid cannot have been reused and its descendants are
# the command's own, exactly the POSIX group. The killer
# is the real System32 taskkill.exe by absolute path,
# never _taskkill_command: PATH may hold the very fake or
# shim whose hang is being ended. Its output goes to NUL,
# never into a caller's capture of the command's rows.
# Input: pid of the unreaped bounded child.
# Output: killer pid to reap, or undef where no taskkill
# stands and the bare kill fallback was sent.
sub _windows_end_bounded_tree {
    my ($pid) = @_;
    my $root    = $ENV{SystemRoot} || 'C:\\Windows';
    my $killer  = File::Spec->catfile( $root, 'System32', 'taskkill.exe' );
    if ( !-f $killer ) { kill 9, $pid; return undef }
    my $kpid;
    my ( $saved_out, $saved_err );
    open $saved_out, '>&', \*STDOUT;
    open $saved_err, '>&', \*STDERR;
    if ( $saved_out && $saved_err
        && open( STDOUT, '>', File::Spec->devnull )
        && open( STDERR, '>', File::Spec->devnull ) )
    {
        $kpid = system 1, $killer, '/PID', $pid, '/T', '/F';
    }
    open STDOUT, '>&', $saved_out if $saved_out;
    open STDERR, '>&', $saved_err if $saved_err;
    CORE::close($saved_out) if $saved_out;
    CORE::close($saved_err) if $saved_err;
    if ( !defined $kpid || $kpid < 1 ) { kill 9, $pid; return undef }
    return $kpid;
}

# Default procfs root; tests may use a private fixture directory so process
# metadata parsing is exercised on systems without Linux procfs.
our $PROCFS_ROOT = '/proc';

# _read_process_env_marker($pid, $key)
# Reads a specific environment variable from a running process when possible.
# Input: process id integer and env key string.
# Output: env value string or undef.
sub _read_process_env_marker {
    my ( $self, $pid, $key ) = @_;
    my $proc = "$PROCFS_ROOT/$pid/environ";
    return if !-r $proc;
    open my $fh, '<', $proc or return;
    local $/;
    my $env = scalar <$fh>;
    return if !defined $env || $env eq '';
    for my $pair ( split /\0/, $env ) {
        next if $pair !~ /^([^=]+)=(.*)$/s;
        return $2 if $1 eq $key;
    }
    return;
}

# _pid_namespace_id($pid)
# Reads the pid-namespace identity for one process from procfs when available.
# Input: process id integer.
# Output: namespace identity string or undef.
sub _pid_namespace_id {
    my ( $self, $pid ) = @_;
    my $path = "$PROCFS_ROOT/$pid/ns/pid";
    return if !-l $path;
    return readlink $path;
}

# Cached Win32 process-query imports, attempted once; a failed import is
# never retried, so a missing Win32 primitive degrades to kill(0) exactly
# once (the Watch.pm _windows_peek_named_pipe shape).
my $_WINDOWS_PROCESS_API;
my $_WINDOWS_PROCESS_API_FAILED;

# STILL_ACTIVE is the exit code GetExitCodeProcess reports for a process
# that has not exited; PROCESS_QUERY_LIMITED_INFORMATION is the access
# right OpenProcess needs to query it (micro t/997, solo #385).
my $_WINDOWS_STILL_ACTIVE              = 259;
my $_WINDOWS_QUERY_LIMITED_INFORMATION = 0x1000;

# _windows_process_api()
# Imports the four kernel32 functions the Windows liveness check needs,
# once, and caches them. Win32::API is loaded lazily so Unix legs never
# pay for it and a leg without it keeps working.
# Input: none.
# Output: hash reference of imported function objects, or undef when the
# import fails (callers fall back to kill(0)).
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
        {
            open_process   => $open_process,
            get_exit_code  => $get_exit_code,
            get_process_id => $get_process_id,
            close_handle   => $close_handle,
        };
    };
    if ( !$api ) {
        $_WINDOWS_PROCESS_API_FAILED = 1;
        return undef;
    }
    $_WINDOWS_PROCESS_API = $api;
    return $api;
}

# _process_exists_windows($pid)
# Windows-only liveness check. A bare kill(0) cannot be trusted here:
# Perl's kill(0) on Windows is OpenProcess-based, and OpenProcess rounds
# the requested pid DOWN to a multiple of 4 (Windows pids are multiples
# of 4), so kill(0, 3101) tests live pid 3100 and answers true - and a
# process object can linger after exit while some handle to it is still
# open, so the exit code must be checked too (round 42, t/09 test 209
# with fake loop pids 3101/3102; micro t/997 proved both traps in solo
# #385). All three must hold: the handle opened, GetProcessId on the
# handle is exactly the pid asked for, and the exit code is STILL_ACTIVE.
# The handle is closed on every path once opened: the values are read
# into Perl scalars first and CloseHandle runs before any of the verdict
# returns below, so there is no early return that can leak it. Called as
# a plain function, not a method - it needs no object state. When the
# Win32 imports are unavailable the check falls back to kill(0), so
# behaviour degrades to today's rather than dying.
# Input: process id integer.
# Output: boolean true when the process is really running.
sub _process_exists_windows {
    my ($pid) = @_;
    my $api = _windows_process_api();
    return kill( 0, $pid ) ? 1 : 0 if !$api;
    my $handle = $api->{open_process}->Call( $_WINDOWS_QUERY_LIMITED_INFORMATION, 0, $pid );
    return 0 if !$handle;
    my $real_pid = $api->{get_process_id}->Call($handle);
    my $code_buf = pack 'L', 0;
    my $ok = $api->{get_exit_code}->Call( $handle, $code_buf );
    my $code = $ok ? unpack( 'L', $code_buf ) : undef;
    $api->{close_handle}->Call($handle);
    return 0 if !defined $real_pid || $real_pid != $pid;
    return 0 if !defined $code;
    return $code == $_WINDOWS_STILL_ACTIVE ? 1 : 0;
}

# _process_exists($pid)
# Checks whether one process id still exists from the current runtime view.
# On Windows a bare kill(0) is not that check: OpenProcess rounds the pid
# down to a multiple of 4 and a lingering process object still opens, so
# _process_exists_windows verifies the handle, the real pid and the exit
# code instead (round 42, micro t/997). Unix keeps the bare kill(0),
# which is exact there.
# Input: process id integer.
# Output: boolean true when the process is really running.
sub _process_exists {
    my ( $self, $pid ) = @_;
    return _process_exists_windows($pid) if is_windows();
    return kill( 0, $pid ) ? 1 : 0;
}

1;

# _dashboard_core_helper_path($command)
# Resolves the private _dashboard-core helper that advertises one internal
# command, preferring the staged working copy over the shipped dist asset.
# $command is REQUIRED: both former per-class copies of this helper were
# identical apart from a default (web-foreground in RuntimeManager,
# collector-loop-foreground in CollectorRunner), and no caller in lib/ ever
# relied on either - every one passes the command it wants. A default that only
# tests exercise is behaviour that looks supported and is never proven, so the
# argument is now required and each call site states its own command (DD-669).
# Input: internal helper command string.
# Output: absolute helper path string.
sub _dashboard_core_helper_path {
    my ( $self, $command ) = @_;
    my $staged = File::Spec->catfile( $self->{paths}->home_runtime_root, 'cli', 'dd', '_dashboard-core' );
    return $staged if $self->_helper_file_supports_internal_command( $staged, $command );

    my $shipped = eval { Developer::Dashboard::InternalCLI::_helper_asset_path('_dashboard-core') };
    $shipped = '' if !defined $shipped;
    return $shipped if $self->_helper_file_supports_internal_command( $shipped, $command );

    return $staged;
}

# _helper_file_supports_internal_command($path, $command)
# Purpose: whether a staged or shipped helper file implements a given internal
#          command, decided by looking for the command name in its text.
# Input:   the file path, and the command name to look for
# Output:  1 when the file exists and mentions the command, 0 otherwise
#
# SHARED (DD-669). RuntimeManager and CollectorRunner carried this under the same
# name with the same behaviour - the only difference was that one assigned the
# match to a variable before returning it. Same name, same behaviour, two copies
# is the cheapest kind of divergence to remove and the easiest to let drift.
sub _helper_file_supports_internal_command {
    my ( $self, $path, $command ) = @_;
    return 0 if !defined $path || $path eq '' || !-f $path;
    return 0 if !defined $command || $command eq '';
    open my $fh, '<:raw', $path or return 0;
    local $/;
    my $content = <$fh>;
    CORE::close($fh) or return 0;
    return $content =~ /\Q$command\E/ ? 1 : 0;
}

# _same_pid_namespace($pid)
# Purpose: whether a pid lives in the same PID namespace as this process, so a
#          liveness answer about it can be trusted.
# Input:   the pid to check
# Output:  1 when the namespaces match or either is unknown, 0 when they differ
#
# SHARED (DD-669). RuntimeManager and CollectorRunner carried this under the same
# name with the same behaviour; the only difference was that RuntimeManager
# reached the current namespace through a one-line _current_pid_namespace_id
# wrapper and CollectorRunner called _pid_namespace_id($$) directly. The wrapper
# is gone with this extraction - it had exactly one caller, this sub.
#
# UNKNOWN IS TRUSTED, DELIBERATELY: a namespace id we cannot read must not make a
# live process look dead, so an unreadable id on either side answers 1.
sub _same_pid_namespace {
    my ( $self, $pid ) = @_;
    return 0 if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    my $current = $self->_pid_namespace_id($$);
    my $target  = $self->_pid_namespace_id($pid);
    return 1 if !defined $current || $current eq '';
    return 1 if !defined $target  || $target eq '';
    return $current eq $target ? 1 : 0;
}

# _close_inherited_fds(%args)
# Purpose: close file descriptors this process inherited but must not keep, so a
#          detached child cannot hold a parent's pipe open.
# Input:   keep => [fd, ...] to spare; preserve_harness => 1 to do nothing under
#          an in-process TAP harness; further args reach the inherited-pipe test
# Output:  1 always
#
# SHARED (DD-669), and it is a UNION rather than a choice. The two copies were
# identical except that RuntimeManager's carried the preserve_harness guard and
# CollectorRunner's built its keep-set with an explicit loop instead of map/grep -
# a style difference, not a behavioural one. preserve_harness is an ARGUMENT, and
# exactly one caller in the tree passes it (RuntimeManager, for in-process TAP),
# so keeping the guard costs CollectorRunner nothing: its single caller passes
# close_ipc and never reaches the early return.
#
# This card first classified it as a genuine behavioural difference needing a
# rename. Reading the callers showed one version is a strict superset of the
# other, which is why it is reconciled instead.
sub _close_inherited_fds {
    my ( $self, %args ) = @_;
    return 1 if $args{preserve_harness} && $ENV{HARNESS_ACTIVE};
    my %keep = map { $_ => 1 } grep { defined $_ && $_ =~ /^\d+$/ } @{ $args{keep} || [] };
    $keep{0} = 1;
    $keep{1} = 1;
    $keep{2} = 1;
    for my $fd ( $self->_open_file_descriptors ) {
        next if $keep{$fd};
        next if !$self->_descriptor_is_inherited_pipe( $fd, %args );
        POSIX::close($fd);
    }
    return 1;
}

__END__

=head1 NAME

Developer::Dashboard::ProcessSupervision - process-supervision helpers shared by the runtime manager and the collector runner

=head1 SYNOPSIS

  use Developer::Dashboard::ProcessSupervision
      qw(_pid_is_running _reap_child_process _replace_state_file);

  return if !$self->_pid_is_running($pid);

=head1 DESCRIPTION

This module has no public API and says so in its names: every helper is
underscore-named, nothing is exported by default, and a consumer imports exactly
the ones it uses. Most then arrive as methods on the importing class, taking the
invocant its importer gives them, so call sites read as they always did. Three
do not: C<_powershell_single_quote>, C<_powershell_command> and
C<_taskkill_command> are plain functions, called with no invocant. That matters
most for C<_powershell_single_quote>, whose first argument is the value to
quote, so calling it as a method would quote the invocant and ignore the value;
the other two take no argument at all. They are listed here because they are the
module's whole face, and because a second copy of any one of them is the drift
this module was made to end.

=over 4

=item Liveness

C<_pid_is_running> answers whether a runtime-managed pid is still alive, after
opportunistic reaping, where a bare C<kill 0> would report a zombie as running.
C<_process_exists> is the existence check under it, and on Windows it is not
C<kill 0> where the Win32 API can be imported: OpenProcess rounds a pid down
to a multiple of four and a lingering process object still opens, so the
handle, the real pid and the exit code are verified instead. If those imports
fail, the Windows check falls back to a bare C<kill 0> rather than dying, and
that fallback verifies none of the three, so it can answer true for a pid
that rounds down to a live one or for a lingering exited process. A caller
must not read a Windows true as exact in every case. C<_reap_child_process> reaps one direct child that has
already exited and answers whether it did. C<_pid_namespace_id> reads a process's
pid-namespace identity from procfs, or undef, and C<_same_pid_namespace> answers
whether a pid shares this process's namespace, so a liveness answer about it can
be trusted - true when they match or either is unknown.
C<_read_process_env_marker> reads one environment variable from a running process
where the platform permits it, or undef.

=item The lifetime owner

C<_lifetime_owner_pid> returns the pid this runtime's lifetime is tied to, opted
into by a starter exporting C<DEVELOPER_DASHBOARD_LIFETIME_PID> before it starts
the runtime, for starters that can be killed without ever running a stop.
C<_lifetime_owner_is_gone> counts one poll of that owner and reports it confirmed
dead only after two dead polls in a row, so one failed probe cannot end a healthy
process; a live poll resets the count. C<_lifetime_owner_poll_seconds> is the gap
between polls in a process with no faster loop of its own.

=item State files

C<_replace_state_file> replaces a state file with a prepared temporary one,
including the Windows retry path where the destination exists and plain rename
replacement is unavailable. Whole-old-or-whole-new visibility holds only where
the first rename does the replacement on its own. The Windows fallbacks after a
failed rename are not atomic: one unlinks the target before retrying the rename
or handing the move to PowerShell, so a concurrent reader can find the file
absent, and the in-place overwrite truncates the target before writing the new
content, so a reader can find it empty or incomplete. Readers of these state
files have to tolerate both. C<_source_is_movable> tells a target collision
from a locked source by renaming the source to a probe name and straight back.
C<_overwrite_state_file_in_place> rewrites the target in place when Windows denies
delete-or-move replacement but permits a direct overwrite, returning a success
flag and any failure text. C<_rename_path> and C<_unlink_path> are the two
filesystem calls as steps of their own: each takes the invocant and its paths
and answers exactly what the underlying C<rename> or C<unlink> answered, with
no retry, no directory creation and no error text of their own.

=item Descriptors and children

C<_open_file_descriptors> lists this process's descriptor numbers, sorted:
from procfs and F</dev/fd> where they exist, and on Windows, which has
neither, by probing descriptors 0 to 1023, so an open descriptor above that
bound is not listed. C<_descriptor_is_inherited_pipe> answers whether one points at
an inherited capture or IPC endpoint a detached child should close once its stdio
is redirected. C<_close_inherited_fds> closes those, sparing a C<keep> list and
doing nothing under an in-process test harness when asked to preserve it, so a
detached child cannot hold a parent's pipe open. C<_current_perl_command> resolves
a runnable interpreter for a detached launch, including a Windows session whose
C<$^X> points at a shim that is not there. C<_perl_library_args> builds literal
C<-I> arguments from this interpreter's C<@INC>, relative entries made absolute,
for a native child that cannot inherit in-memory library changes.

=item Windows commands and helpers

The first three here are the plain functions named above, called with no
invocant. C<_powershell_command> resolves the PowerShell executable, trying
PATH under both spellings and then the system install path, because a Windows
host commonly has it present where PATH does not name it, and answers the
empty string when nothing resolves, a non-Windows host included, so an empty
answer is its failure check. C<_taskkill_command> is not the same contract: it
resolves taskkill through PATH, PATHEXT expansion included, because a bare
name handed to C<system> is resolved by CreateProcess, which only appends
C<.exe>, then tries the System32 copy, and when even that is absent - or the
host is not Windows - it answers the bare name C<taskkill>, never the empty
string. A caller must not use one helper's failure check for the other.
C<_powershell_single_quote>
escapes one value as a single-quoted PowerShell literal.
C<_dashboard_core_helper_path> resolves the private core helper advertising
one internal command, the command required, preferring the staged working
copy over the shipped asset. When neither copy advertises the command it
still answers the staged path, unvalidated - that file may be stale, or
absent altogether - so the returned path is where the helper belongs, never
proof that a helper implementing the command stands there. And
C<_helper_file_supports_internal_command> answers whether a helper file implements
a command, decided by the command name in its text.

=back

=head1 PURPOSE

Hold the one definition of each low-level helper that RuntimeManager and
CollectorRunner both need: deciding whether a pid is alive, forking and reaping
children, reading a process's namespace and environment, replacing state
files - by rename where that works, and by the non-atomic Windows fallbacks
above where it does not - and resolving the PowerShell executable to invoke on
Windows.

=head1 WHY IT EXISTS

Both modules supervise processes, and both grew their own copy of the same
helpers. The copies did not merely cost duplicated maintenance - they had to
receive the same fix independently more than once, across separate pieces of
work, until a standing test sweep was added to catch the next recurrence. Worse,
the duplication hid a subtler problem: two copies can be identical in code while
only one of them has a test, so both files report full coverage and one outcome
is never exercised.

=head1 WHEN TO USE

Import a helper here when a module needs to ask whether a process is running,
start or reap a child, inspect a process through the platform's process
interface, or replace a state file with the Windows retry paths handled -
not where a reader must never see an absent or partial file, because those
fallbacks can expose both, as the state-file description above states.

Do NOT move a helper here because two modules happen to have one with the same
name. Some same-named helpers differ deliberately between consumers; sharing one
of those imposes a single behaviour on both and no existing test will object.

=head1 HOW TO USE

    use Developer::Dashboard::ProcessSupervision qw(_pid_is_running _reap_child_process);

    # call sites are unchanged - these arrive as methods on the importing class
    return if !$self->_pid_is_running($pid);

Import only what the module uses. Nothing is exported by default.
Bounded POSIX commands keep the group leader unreaped until the final signal
is sent to surviving group members, so the process-group id remains reserved
through cleanup.
On Windows, a timed-out taskkill helper gets a bounded 0.25-second chance to
finish its process tree before the helper and any unreaped command root are
ended. This follows the command grace and stays inside the reserved cleanup
window.

=head1 WHAT USES IT

C<Developer::Dashboard::RuntimeManager> and
C<Developer::Dashboard::CollectorRunner>.

=head1 EXAMPLES

Asking whether a supervised child is still alive, where a bare C<kill 0> would
report a zombie as running:

    if ( !$self->_pid_is_running($pid) ) {
        $self->_restart_collector($name);
    }

Replacing a cached state file from a prepared temporary one. Whole-old-or-
whole-new visibility holds only where the first rename does the replacement on
its own; the Windows fallbacks after a failed rename can leave a concurrent
reader finding the file absent, empty or incomplete, so readers tolerate all
three:

    $self->_replace_state_file( $temporary_path, $state_path );

=cut
