package Developer::Dashboard::Platform;

use strict;
use warnings;

our $VERSION = '6.59';

use Exporter 'import';
use File::Basename qw(basename dirname);
use File::Copy qw(copy);
use File::Spec;
use File::Spec::Win32 ();
use File::Temp qw(tempdir tempfile);
use Encode qw(decode encode FB_CROAK LEAVE_SRC);
use MIME::Base64 qw(encode_base64);

use Developer::Dashboard::Platform::TempSteward ();
use Developer::Dashboard::PathIdentity qw(_ancestor_walk_at_bound _ancestor_walk_examinable);

our @EXPORT_OK = qw(
  is_windows
  native_shell_name
  normalize_shell_name
  shell_command_argv
  command_in_path
  command_in_path_direct
  is_runnable_file
  resolve_runnable_file
  command_argv_for_path
  shell_quote_for
  passwd_user_name
  passwd_home_directory
  system_menu_instance_lock_path
  system_menu_helper_standing
  is_real_windows
  effective_mode_octal
  windows_acl_is_owner_only
  windows_acl_set_owner_only
  windows_acl_can_set_owner_only
);

our $OS_NAME = $^O;
our $EXEC_LAUNCHER = sub { exec @_ };
our $SYSTEM_LAUNCHER = sub { system @_ };

# Issue 781: the one deadline the icacls read, PowerShell ACL update,
# and whoami fallback share, in milliseconds. Short enough
# that a serial ensure_dir chain on a dead share is a delay,
# long enough for a healthy icacls. A package variable so a
# test can state the timeout it judges; the diagnostic names
# the value that fired.
our $WINDOWS_ACL_TIMEOUT_MS = 3000;

# Issue 781: the ACL argv seam, mapping a seat's argv to the
# argv actually spawned, identity by default. It exists
# because a PATH fake cannot shadow System32 icacls.exe under
# CreateProcess search order, so without it no leg could stage
# an unanswering icacls. A package variable, never an
# environment road: no environment value may choose the ACL
# executable.
our $WINDOWS_ACL_COMMAND = sub { @_ };

# The real operating system, captured at load time. $OS_NAME above is a
# localizable package variable: tests set it to MSWin32 to simulate Windows
# on Linux (for shell argv, PowerShell quoting and the like). That simulation
# cannot extend to ACLs - icacls and Windows DACLs do not exist on Linux -
# so every function below that touches the real filesystem keys off this
# flag, never off is_windows(). Same pattern as
# Developer::Dashboard::GoRoutine's $_REAL_OS_IS_WINDOWS.
my $_REAL_OS_IS_WINDOWS = $^O eq 'MSWin32';

# is_windows()
# Detects whether the active Perl runtime is running on Windows.
# Input: none.
# Output: boolean true for Strawberry/Windows-style runtimes, false otherwise.
sub is_windows {
    return $OS_NAME eq 'MSWin32' ? 1 : 0;
}

# is_real_windows()
# Detects whether the process is really running on Windows, immune to the
# $OS_NAME simulation tests use. Use this (not is_windows()) for any branch
# that touches the real Windows filesystem or a Windows-only tool: a
# simulated Windows on Linux has no icacls and no DACL to read or set.
# Input: none.
# Output: boolean true only on a real Windows runtime, false otherwise.
sub is_real_windows {
    return $_REAL_OS_IS_WINDOWS ? 1 : 0;
}

# serve_platform()
# The platform the serve fork-safety guard acts on: $^O in the
# product. A step of its own so a suite can stand the platform
# down through the seam, the shape t/1117 uses for the process
# table.
# Input: none.
# Output: the platform string.
sub serve_platform {
    return $^O;
}

# serve_fork_safety_guard()
# The macOS serve fork-safety guard step (issue 330). The
# Objective-C runtime reads OBJC_DISABLE_INITIALIZE_FORK_SAFETY
# when it initialises in a process, so the variable establishes
# the protection only when it stands from the process's exec -
# a setenv partway through the serving process's life cannot
# establish it. On darwin the step sets the variable to YES
# when it is unset; an operator's explicit value is left
# standing exactly as set. Off darwin the step does nothing.
# Input: none.
# Output: a verdict hash reference - value, the value standing
# after the step (undef when none stands), and set_by_guard,
# true only when this call set the value.
sub serve_fork_safety_guard {
    if ( serve_platform() eq 'darwin'
        && !exists $ENV{OBJC_DISABLE_INITIALIZE_FORK_SAFETY} )
    {
        $ENV{OBJC_DISABLE_INITIALIZE_FORK_SAFETY} = 'YES';
        return { value => 'YES', set_by_guard => 1 };
    }
    return { value => $ENV{OBJC_DISABLE_INITIALIZE_FORK_SAFETY}, set_by_guard => 0 };
}

# guard_serve_entry($command)
# The guard the core consults immediately after the command is
# shifted (issue 330): the protection must stand from the
# serving process's exec, so a serve entry whose guard step had
# to set the variable re-execs itself through _serve_reexec and
# is born under it; the re-execed process finds the variable
# standing and proceeds, so the re-exec happens at most once.
# A command outside the three serve entries (serve,
# web-foreground, web-ssl-backend-foreground) is not a serving
# process and the guard does not belong to it: nothing is set
# and nothing re-execs.
# Input: the command word the core shifted.
# Output: the value standing after the step, or undef when none stands.
sub guard_serve_entry {
    my ($command) = @_;
    return $ENV{OBJC_DISABLE_INITIALIZE_FORK_SAFETY}
      if $command ne 'serve'
      && $command ne 'web-foreground'
      && $command ne 'web-ssl-backend-foreground';
    my $verdict = Developer::Dashboard::Platform::serve_fork_safety_guard();
    if ( $verdict->{set_by_guard} ) {
        Developer::Dashboard::Platform::_serve_reexec($command);
    }
    return $verdict->{value};
}

# _serve_reexec($command)
# Re-execs the core with the serve command and the arguments
# exactly as the first pass received them, under the guard
# variable the step just set. The core's address is built the
# way every spawn in the product builds it: DEVELOPER_DASHBOARD_
# RUNNING_HELPER names a file in the core's own directory - the
# staged command wrapper, whose command word is baked into it
# and whose contract is arguments only, or the core itself where
# the core set the variable - so the program is the
# _dashboard-core beside it, never the variable's own path, and
# the command word goes to the core, which expects it. A missing
# or empty variable dies at once naming it: without the check
# the exec would go through with the path dropped and the
# process would exit in silence, this ticket's own failure
# family. An exec that returns is likewise a failure, and dies
# naming it: a darwin serve never proceeds unguarded in silence.
# Input: the serve command word.
# Output: never returns on success.
sub _serve_reexec {
    my ($command) = @_;
    my $running_helper = $ENV{DEVELOPER_DASHBOARD_RUNNING_HELPER};
    die "Could not re-exec the serve entry under the fork-safety guard: DEVELOPER_DASHBOARD_RUNNING_HELPER is not set\n"
      if !defined $running_helper || $running_helper eq '';
    my $program = File::Spec->catfile( dirname($running_helper), '_dashboard-core' );
    exec { $^X } $^X, $program, $command, @ARGV;
    die "Could not re-exec the serve entry under the fork-safety guard: $!\n";
}

# _passwd_entry($uid)
# Reads one passwd database record without ever letting the lookup itself abort
# the caller. Windows perl leaves the passwd functions unimplemented and dies
# when one is called, so the lookup is skipped there outright, and the eval
# keeps any other runtime without a usable passwd database from propagating a
# fatal error into a fallback chain.
# Input: numeric user id.
# Output: list of passwd record fields, or the empty list when no record is resolvable.
sub _passwd_entry {
    my ($uid) = @_;
    return () if is_windows();
    my @entry = eval { getpwuid($uid) };
    return @entry;
}

# passwd_user_name($uid)
# Resolves the account name recorded for one user id.
# Input: numeric user id.
# Output: account name string, or undef when the passwd database cannot answer.
sub passwd_user_name {
    my ($uid) = @_;
    my @entry = _passwd_entry($uid);
    return @entry ? $entry[0] : undef;
}

# passwd_home_directory($uid)
# Resolves the home directory recorded for one user id.
# Input: numeric user id.
# Output: home directory path string, or undef when the passwd database cannot answer.
sub passwd_home_directory {
    my ($uid) = @_;
    my @entry = _passwd_entry($uid);
    return @entry ? $entry[7] : undef;
}

# system_menu_instance_lock_path($uid)
# The one resolver for the system menu's single-instance lock
# path, shared by both ends of the claim - the runner that
# opens the claim and the foreground worker that completes
# its record - so the two can never resolve different locks
# for one account. The DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK
# seam stands first: a test suite sets it per run so its
# starts contend on its own lock file and never the
# account's; production never sets it. Then the account's
# passwd home, where one stands (an entry whose home field
# is empty is no home: it would resolve the lock relative
# to the caller's working directory). Where no passwd home
# stands, the fallback is a fixed system path keyed by the
# account's uid - per-account in fact as well as in intent,
# so two passwd-less accounts on one machine resolve
# different locks and different arbiters (the arbiter
# derives from the lock path at both ends), while the same
# account resolves the one lock under any environment. The
# fallback never derives from the caller's temp directory,
# which two starts may differ in.
# Input: numeric user id.
# Output: the lock file's path.
sub system_menu_instance_lock_path {
    my ($uid) = @_;
    my $seam = $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};
    return $seam if defined $seam && $seam ne '';
    my $home = passwd_home_directory($uid);
    return File::Spec->catfile( $home, '.developer-dashboard-system-menu.lock' )
      if defined $home && $home ne '';
    return File::Spec->catfile( '/tmp', ".developer-dashboard-system-menu-$uid.lock" );
}

# system_menu_helper_standing()
# Reports whether a system menu helper currently stands, judged
# from the instance record the menu's own claim maintains at
# system_menu_instance_lock_path: the record names the standing
# worker's process (a spawning marker names the claiming process
# while its worker stands up), and the helper stands exactly
# when that named process is still running. No record, an
# unreadable or unparseable record, or a record whose process
# has ended all read as no helper standing, and the judgement
# never dies. This is the display judgement the prompt and the
# page top bar read before moving a macmenu collector into the
# menu (issue 871): it is deliberately lighter than the runner's
# claim judgement, which also matches the record's start token
# before letting a start take the instance over - a surface
# deciding only whether a collector may leave it reads the
# record's process liveness alone, and never takes anything over.
# Input: none.
# Output: 1 when a menu helper stands, otherwise 0.
sub system_menu_helper_standing {
    my $path = system_menu_instance_lock_path($>);
    return 0 if !defined $path || !-f $path;
    open my $fh, '<', $path or return 0;
    my $buffer = '';
    my $read   = read( $fh, $buffer, 256 );
    close $fh;
    return 0 if !$read;
    my ($line) = split /\n/, $buffer, 2;
    return 0 if !defined $line;
    my @fields = split /\s+/, $line;
    shift @fields if @fields && $fields[0] eq 'spawning';
    my ($pid) = @fields;
    return 0 if !defined $pid || $pid !~ /\A[0-9]+\z/;
    # A pid of 0 is not a helper: kill with pid 0 probes the
    # caller's own process group, which always reads as alive.
    return 0 if $pid == 0;
    # A pid past INT_MAX is not a pid this platform can hold:
    # numifying an oversized token truncates it onto an unrelated
    # pid (or -1), whose probe reads as alive for a helper that
    # does not stand. The bound stands before the probe, as in
    # GoRoutineProcess.xs (pid == 0 || pid > (UV)INT_MAX).
    return 0 if $pid > 2147483647;
    return kill( 0, $pid + 0 ) ? 1 : 0;
}

# _capture($code)
# Runs $code with stdout and stderr captured, WITHOUT loading
# Capture::Tiny: the lightweight hot path (d2 ps1 / d2 paths) must never
# load it - t/30 guards this with a poison Capture/Tiny.pm - yet on real
# Windows the hot path genuinely invokes the ACL functions below (the
# runtime paths are secured during config load), and those need icacls
# output. A lazy `require Capture::Tiny` is NOT enough: the require
# itself is what the poison trips (solo #187). So the capture is done by
# redirecting the standard handles to temporary files and slurping them
# back, which is all Capture::Tiny does for this use. The returned exit
# value is the raw wait status ($?), exactly as
# Capture::Tiny::capture returns it: 0 on success, non-zero otherwise.
# Input: code reference.
# Output: the captured (stdout, stderr, exit status) list.
sub _capture {
    my ($code) = @_;

    # DD-597: the $code->() call below (typically a system/icacls launch)
    # sets the global $? as a side effect; without this guard that stays
    # set in the caller's process after this sub returns. The $rc = $?
    # read below reads the localized value, so the returned wait status
    # is unchanged.
    local $?;
    # R128/R131 fault 1: on Windows a parent print's \n is translated
    # to \r\n on write, so the captured output is not byte-exact.
    # The '>:raw' open below is kept (it is harmless), but it does
    # NOT strip :crlf - the diagnostic proved the layers still read
    # unix,crlf after it. The fix is the binmode on STDOUT and STDERR
    # after the redirect below: binmode sets the fd to binary at the
    # CRT level, and the diagnostic proved that gives byte-exact
    # output even though the layer list still reads unix,crlf.
    my ( $out_fh, $out_name ) = tempfile( UNLINK => 0 );
    my ( $err_fh, $err_name ) = tempfile( UNLINK => 0 );
    close $out_fh;
    close $err_fh;
    open $out_fh, '>:raw', $out_name or die "Unable to open capture file $out_name: $!";
    open $err_fh, '>:raw', $err_name or die "Unable to open capture file $err_name: $!";
    my ( $out, $err, $rc );
    my ( $saved_out, $saved_err );
    my $ok = eval {
        # Save the real handles, then dup the temp files onto fd 1/2.
        # This MUST be an explicit save/restore, not `local *STDOUT`
        # plus a reopen: on a localized glob the reopen can land on
        # a different fd, so Perl prints are captured but a spawned
        # child still inherits the original fd 1 (proven by probe).
        open $saved_out, '>&', \*STDOUT or die "Unable to save stdout for capture: $!";
        open $saved_err, '>&', \*STDERR or die "Unable to save stderr for capture: $!";
        open STDOUT, '>&', $out_fh or die "Unable to redirect stdout for capture: $!";
        open STDERR, '>&', $err_fh or die "Unable to redirect stderr for capture: $!";
        # R131: binmode the redirected handles, so prints go through
        # raw. The dup carries the :crlf layer onto STDOUT/STDERR, and
        # the '>:raw' open above does not strip it, so without this a
        # parent print's \n is translated to \r\n on Windows.
        binmode STDOUT, ':raw';
        binmode STDERR, ':raw';
        $code->();
        $rc = $?;
        1;
    };
    my $error = $@;
    # Restore unconditionally, even when $code died, so the caller's
    # handles are never left pointing at the temp files.
    if ( defined $saved_out ) {
        open STDOUT, '>&', $saved_out or warn "Unable to restore stdout after capture: $!";
        close $saved_out;
    }
    if ( defined $saved_err ) {
        open STDERR, '>&', $saved_err or warn "Unable to restore stderr after capture: $!";
        close $saved_err;
    }
    close $out_fh;
    close $err_fh;
    $out = _slurp_raw_file($out_name);
    $err = _slurp_raw_file($err_name);
    unlink $out_name;
    unlink $err_name;
    die $error if !$ok;
    return ( $out, $err, $rc );
}

# _slurp_raw_file($path)
# Reads one file back as raw bytes (no CRLF translation), so captured
# icacls output keeps the exact bytes the command wrote.
# Input: file path string.
# Output: file contents string, or '' when the file cannot be read.
sub _slurp_raw_file {
    my ($path) = @_;
    open my $fh, '<:raw', $path or return '';
    my $contents = do { local $/; <$fh> };
    close $fh;
    return defined $contents ? $contents : '';
}

# _bounded_acl_capture(@argv)
# Issue 781: runs one icacls, PowerShell, or whoami spawn under
# $WINDOWS_ACL_TIMEOUT_MS and captures its output through
# _capture, so byte-exactness and handle restoration keep the
# standing guarantees: the child inherits the redirected raw
# fd 1 and 2, and restore and slurp happen after the reap or
# the bounded termination. The spawn is the standing
# GoRoutine road, lazily loaded as Platform::TempSteward
# loads it, never a direct process creation of our own (the
# t/246 migration guard). POSIX asks for its own process
# group, Windows for a Job Object, so expiry ends the tree
# we created and nobody else; a member that leaves the group
# can still escape on POSIX, and that limit is named, not
# hidden. The child is polled against the deadline: no alarm
# guards anything here, because Windows alarm emulation
# cannot interrupt a synchronous wait. A spawn that cannot
# start at all - a missing executable above all - answers
# the raw -1 a failed system() answered, with the reason in
# the captured stderr, never a fabricated exit status.
# POSIX collects the raw wait status itself, retrying an
# interrupted wait rather than abandoning a live child;
# Windows asks the native layer and shapes the exit code as
# the raw status callers have always read. Taskkill and stop
# bounds for the product's own workers stay with issue 618;
# nothing of that seam is here.
# Input: the seat's argv list.
# Output: (stdout, stderr, raw wait status, timed_out,
# timeout_ms). A timeout never fabricates a success status.
sub _bounded_acl_capture {
    my (@seat_argv) = @_;
    # The status this sub sets for _capture to read is its own:
    # the caller's $? is never left mutated (t/159).
    local $?;
    my @argv = $WINDOWS_ACL_COMMAND->(@seat_argv);
    my $ms   = $WINDOWS_ACL_TIMEOUT_MS;
    $ms = 3000 if !defined $ms || $ms !~ /\A\d+\z/ || $ms < 1;
    $ms = 0 + $ms;
    require Time::HiRes;
    my $timed_out = 0;
    my ( $out, $err, $rc ) = _capture(
        sub {
            my $pid = eval {
                require Developer::Dashboard::GoRoutine;
                my %spawn_options = ( process_group => 1, job_object => 1 );
                if ( $^O eq 'MSWin32'
                    && lc( $argv[0] // '' ) eq lc( _windows_system32_powershell() ) ) {
                    $spawn_options{env} = _windows_powershell_environment();
                }
                Developer::Dashboard::GoRoutine::spawn(
                    \@argv,
                    \%spawn_options );
            };
            if ( !defined $pid || $pid < 1 ) {
                my $reason = $@;
                $reason = 'spawn answered no process' if !defined $reason || $reason eq '';
                $reason =~ s/\s+\z//;
                print STDERR "$argv[0]: $reason\n";
                $? = -1;
                return;
            }
            my $deadline = Time::HiRes::time() + $ms / 1000;
            while (1) {
                my $status = _collect_acl_spawn($pid);
                if ( defined $status ) { $? = $status; return; }
                last if Time::HiRes::time() >= $deadline;
                select undef, undef, undef, 0.02;
            }
            $timed_out = 1;
            _terminate_acl_spawn($pid);
            $? = 124 << 8;
            return;
        }
    );
    return ( $out, $err, $rc, $timed_out, $ms );
}

# _windows_system32_icacls()
# Resolves the Windows ACL utility from the operating system directory so a
# Perl or toolchain directory earlier on PATH cannot select another program.
# Input: none; uses the native SystemRoot environment value.
# Output: absolute path to System32\\icacls.exe. Dies when SystemRoot is
# missing or invalid rather than falling back to PATH lookup.
sub _windows_system32_icacls {
    my $system_root = $ENV{SystemRoot};
    die "Missing Windows SystemRoot for icacls\n"
      if !defined $system_root || $system_root eq '' || !File::Spec::Win32->file_name_is_absolute($system_root);
    return File::Spec::Win32->catfile( $system_root, 'System32', 'icacls.exe' );
}

# _windows_system32_powershell()
# Resolves the inbox Windows PowerShell executable without consulting PATH.
# Input: none; uses the native SystemRoot environment value.
# Output: absolute path to WindowsPowerShell\\v1.0\\powershell.exe. Dies
# when SystemRoot is missing or invalid rather than selecting another program.
sub _windows_system32_powershell {
    my $system_root = $ENV{SystemRoot};
    die "Missing Windows SystemRoot for PowerShell ACL updates\n"
      if !defined $system_root || $system_root eq '' || !File::Spec::Win32->file_name_is_absolute($system_root);
    return File::Spec::Win32->catfile( $system_root, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe' );
}

# _windows_powershell_environment()
# Builds an environment override for Windows PowerShell 5.1 that excludes
# PowerShell 7 module directories inherited by Perl. Input: none; reads the
# Windows system root, Program Files and user profile from the environment.
# Output: a hash reference with the inbox and each safe optional Windows
# PowerShell module directory; an invalid SystemRoot dies explicitly and
# invalid optional roots are excluded.
sub _windows_powershell_environment {
    my $system_root = $ENV{SystemRoot};
    die "Missing Windows SystemRoot for PowerShell module path\n"
      if !defined $system_root || ref $system_root
      || !File::Spec::Win32->file_name_is_absolute($system_root)
      || index( $system_root, ';' ) >= 0 || index( $system_root, "\0" ) >= 0;
    my @directories = (
        File::Spec::Win32->catdir( $system_root, 'System32', 'WindowsPowerShell', 'v1.0', 'Modules' ),
    );
    for my $root_name (qw(ProgramFiles USERPROFILE)) {
        my $root = $ENV{$root_name};
        next if !defined $root || $root eq '';
        next
          if ref $root || !File::Spec::Win32->file_name_is_absolute($root)
          || index( $root, ';' ) >= 0 || index( $root, "\0" ) >= 0;
        push @directories,
          $root_name eq 'ProgramFiles'
          ? File::Spec::Win32->catdir( $root, 'WindowsPowerShell', 'Modules' )
          : File::Spec::Win32->catdir( $root, 'Documents', 'WindowsPowerShell', 'Modules' );
    }
    my %seen;
    @directories = grep { !$seen{ lc File::Spec::Win32->canonpath($_) }++ } @directories;
    return { PSModulePath => join ';', @directories };
}

# _windows_owner_only_acl_command($path, $user, $is_dir)
# Builds a PowerShell command that replaces one path's DACL with a single
# allow rule for the current user. Path and identity travel as UTF-8 base64
# data, never as PowerShell source, so quotes and metacharacters remain data.
# Input: filesystem path, resolved Windows identity, and directory boolean.
# Output: an argument list for noninteractive Windows PowerShell.
sub _windows_owner_only_acl_command {
    my ( $path, $user, $is_dir ) = @_;
    my $encoding = _windows_native_encoding();
    my $path_text = _windows_native_text( $path, $encoding );
    my $user_text = _windows_native_text( $user, $encoding );
    my $path64 = encode_base64( encode( 'UTF-8', $path_text, FB_CROAK | LEAVE_SRC ), '' );
    my $user64 = encode_base64( encode( 'UTF-8', $user_text, FB_CROAK | LEAVE_SRC ), '' );
    my $script = join "\n",
      q{$ErrorActionPreference = 'Stop'},
      q{$path = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('} . $path64 . q{'))},
      q{$user = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('} . $user64 . q{'))},
      q[try {],
      q{    $acl = Get-Acl -LiteralPath $path -ErrorAction Stop},
      q{    $acl.SetAccessRuleProtection($true, $false)},
      q{    foreach ($rule in @($acl.Access)) { [void]$acl.RemoveAccessRuleSpecific($rule) }},
      q{    $inheritance = [System.Security.AccessControl.InheritanceFlags]::None},
      ( $is_dir
          ? q{    $inheritance = [System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit}
          : q{} ),
      q{    $rule = [System.Security.AccessControl.FileSystemAccessRule]::new($user, [System.Security.AccessControl.FileSystemRights]::FullControl, $inheritance, [System.Security.AccessControl.PropagationFlags]::None, [System.Security.AccessControl.AccessControlType]::Allow)},
      q{    [void]$acl.AddAccessRule($rule)},
      q{    Set-Acl -LiteralPath $path -AclObject $acl -ErrorAction Stop},
      q[} catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }],
      q{};
    $script =~ s/\n\n/\n/g;
    my $encoded = encode_base64( encode( 'UTF-16LE', $script ), '' );
    return ( _windows_system32_powershell(), '-NoLogo', '-NoProfile', '-NonInteractive', '-EncodedCommand', $encoded );
}

# _windows_native_encoding()
# Resolves the active Windows ANSI code page for undecoded native byte strings.
# Input: none; reads the Windows ANSI code page from kernel32. Output: Encode
# name for that code page, or an error if Windows cannot report a valid page.
sub _windows_native_encoding {
    require Win32::API;
    my $acp_api = Win32::API->new( 'kernel32', 'GetACP', '', 'N' )
      or die "Unable to resolve the Windows ANSI code page for ACL data\n";
    my $acp = $acp_api->Call();
    die "Windows ANSI code page is unreadable for ACL data\n"
      if !defined $acp || $acp !~ /\A\d+\z/ || $acp < 1;
    return $acp == 65001 ? 'UTF-8' : "cp$acp";
}

# _windows_oem_encoding()
# Resolves the active Windows OEM code page used by redirected console output.
# Input: none; reads the OEM code page from kernel32. Output: Encode name for
# that page, or an error if Windows cannot report a valid page.
sub _windows_oem_encoding {
    require Win32::API;
    my $oem_api = Win32::API->new( 'kernel32', 'GetOEMCP', '', 'N' )
      or die "Unable to resolve the Windows OEM code page for ACL output\n";
    my $oem = $oem_api->Call();
    return _windows_oem_encoding_name($oem);
}

# _windows_oem_encoding_name($codepage)
# Resolves a Windows OEM code-page number to an encoding supported by Encode.
# Input: numeric code page reported by the operating system. Output: UTF-8 or
# its cpNNN name; invalid or unsupported pages die with an explicit diagnostic.
sub _windows_oem_encoding_name {
    my ($oem) = @_;
    die "Windows OEM code page is unreadable for ACL output\n"
      if !defined $oem || ref $oem || $oem !~ /\A\d+\z/ || $oem < 1;
    return 'UTF-8' if $oem == 65001;
    my $name = "cp$oem";
    die "Windows OEM code page $oem has no Encode mapping for ACL output\n"
      if !Encode::find_encoding($name);
    return $name;
}

# _windows_native_text($value, $encoding)
# Converts an undecoded Windows-native byte string to Perl Unicode while
# preserving strings already marked as Unicode. Inputs are a defined scalar
# and the active Windows encoding name. Output is decoded Unicode or a fatal
# decoding error for invalid native bytes.
sub _windows_native_text {
    my ( $value, $encoding ) = @_;
    die "Windows ACL text value is undefined\n" if !defined $value;
    die "Windows ACL text encoding is missing\n" if !defined $encoding || $encoding eq '';
    return $value if utf8::is_utf8($value);
    return decode( $encoding, $value, FB_CROAK | LEAVE_SRC );
}

# _windows_system32_whoami()
# Resolves whoami from the operating-system directory so an executable in the
# application or current directory cannot replace the identity probe.
# Input: none; uses the native SystemRoot environment value.
# Output: absolute path to System32\\whoami.exe. Dies when SystemRoot is
# missing or invalid rather than falling back to PATH lookup.
sub _windows_system32_whoami {
    my $system_root = $ENV{SystemRoot};
    die "Missing Windows SystemRoot for whoami\n"
      if !defined $system_root || $system_root eq '' || !File::Spec::Win32->file_name_is_absolute($system_root);
    return File::Spec::Win32->catfile( $system_root, 'System32', 'whoami.exe' );
}

# _collect_acl_spawn($pid)
# Collects one ACL spawn when it has ended and answers its
# raw wait status explicitly, under its own local $? so the
# caller's is never mutated and the status is never lost to
# that guard restoring (t/159). POSIX waits without
# blocking: an interrupted wait is no verdict at all, so
# the child still stands and the caller polls again; a
# child already collected elsewhere answers -1. Windows
# asks the native exited question first, so the collecting
# wait never blocks, and shapes the exit code as a raw
# status.
# Input: the spawned pid.
# Output: raw wait status when collected (0 included),
# undef while it still stands.
sub _collect_acl_spawn {
    my ($pid) = @_;
    local $?;
    if ($_REAL_OS_IS_WINDOWS) {
        return undef if !Developer::Dashboard::GoRoutine::process_exited($pid);
        my $code = Developer::Dashboard::GoRoutine::wait_process($pid);
        return ( defined $code ? $code : 255 ) << 8;
    }
    my $reaped = waitpid( $pid, 1 );
    return $? if $reaped > 0;
    if ( $reaped < 0 ) {
        return undef if $!{EINTR};
        return -1;
    }
    return undef;
}

# _terminate_acl_spawn($pid)
# Ends one ACL spawn this process created and still holds
# uncollected, within a bound of its own. POSIX signals the
# process group the spawn started (the direct pid alone when
# the group is already gone), waits a bounded grace, forces
# what stands, and reaps the direct child so no zombie of
# ours stands. Windows terminates over the Job Object, the
# whole tree, then collects within a bound; anything still
# standing is released, which closes the job under its
# kill-on-close backstop.
# Input: the spawned pid.
# Output: none.
sub _terminate_acl_spawn {
    my ($pid) = @_;
    local $?;
    if ($_REAL_OS_IS_WINDOWS) {
        eval { Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' ) };
        my $until = Time::HiRes::time() + 1;
        while ( Time::HiRes::time() < $until ) {
            return if defined eval { _collect_acl_spawn($pid) };
            select undef, undef, undef, 0.02;
        }
        eval { Developer::Dashboard::GoRoutine::release_child($pid) };
        return;
    }
    kill 'TERM', -$pid or kill 'TERM', $pid;
    my $until     = Time::HiRes::time() + 1;
    my $collected = 0;
    while ( Time::HiRes::time() < $until ) {
        $collected = 1 if !$collected && defined _collect_acl_spawn($pid);
        last if $collected && !kill( 0, -$pid );
        select undef, undef, undef, 0.02;
    }
    kill 'KILL', -$pid;
    kill 'KILL', $pid if !$collected;
    return if $collected;
    $until = Time::HiRes::time() + 1;
    while ( Time::HiRes::time() < $until ) {
        return if defined _collect_acl_spawn($pid);
        select undef, undef, undef, 0.02;
    }
    return;
}

# _windows_current_user($path, $force_whoami)
# Resolves the current Windows account as the DOMAIN\user identity icacls
# prints. The environment names come first (a logon always sets them); whoami
# is the fallback for a service logon without them. whoami lower-cases the
# spelling, so callers must compare identities case-insensitively. When the
# optional force_whoami input is true, it bypasses environment aliases so ACL
# verification can retry a principal mismatch with Windows' reported identity.
# The whoami spawn is bounded (issue 781): a timeout answers
# no user and warns one line naming the path concerned,
# whoami and the timeout, never an invented identity.
# Input: optional path concerned and optional boolean force_whoami.
# Output: DOMAIN\user string, or undef when neither source can answer.
sub _windows_current_user {
    my ( $path, $force_whoami ) = @_;
    if ( !$force_whoami && defined $ENV{USERNAME} && $ENV{USERNAME} ne '' ) {
        my $encoding = _windows_native_encoding();
        my $username = _windows_native_text( $ENV{USERNAME}, $encoding );
        my $identity = defined $ENV{USERDOMAIN} && $ENV{USERDOMAIN} ne ''
          ? _windows_native_text( $ENV{USERDOMAIN}, $encoding ) . "\\$username" : $username;
        return $identity;
    }
    my ( $out, undef, $rc, $timed_out, $ms ) = _bounded_acl_capture(_windows_system32_whoami());
    if ($timed_out) {
        warn 'whoami timed out after ' . $ms . ' ms for ' . ( defined $path && $path ne '' ? $path : 'the current user' ) . "\n";
        return;
    }
    return if $rc != 0;
    $out = _windows_native_text( $out, _windows_oem_encoding() );
    $out =~ s/\s+\z//;
    return $out ne '' ? $out : undef;
}

# _windows_icacls_aces($path)
# Reads one path's DACL through icacls and returns its access entries.
# icacls is used instead of a Win32 API binding because Win32::FileSecurity
# is not installed on Strawberry Perl and the raw advapi32 calls need
# hand-packed SID/ACL structs; icacls ships with every Windows and its ACE
# lines (identity and parenthesised flags) are not localised, so parsing
# them is stable. Lines that parse as an ACE are collected. The known
# successful-processing trailer and non-ACE informational lines are ignored,
# while any other colon-bearing line fails closed because it may be a
# malformed ACE that cannot safely be excluded from the DACL verdict.
# Input: file or directory path string.
# Output: array reference of [identity, flags] pairs, or undef when icacls
# fails (including a missing path), meaning the ACL cannot be verified.
sub _windows_icacls_aces {
    my ($path) = @_;
    my ( $out, $err, $rc, $timed_out, $ms ) = _bounded_acl_capture( _windows_system32_icacls(), $path );
    if ($timed_out) {
        # Issue 781: exactly an icacls failure, so no path is
        # verified owner-only on a read that never answered,
        # with the path named instead of a silent hang.
        warn "icacls read timed out after $ms ms for $path\n";
        return;
    }
    return if $rc != 0;
    my $path_text = _windows_native_text( $path, _windows_native_encoding() );
    $out = _windows_native_text( $out, _windows_oem_encoding() );
    my @aces;
    for my $line ( split /\r?\n/, $out ) {
        $line =~ s/^\s+//;
        $line =~ s/\s+\z//;
        next if $line eq '';
        # The first line carries the path ahead of its first ACE; strip the
        # exact path passed in before parsing the ACE. icacls separates the
        # displayed path from its first ACE with whitespace; later lines hold
        # one ACE each.
        if ( _windows_acl_path_prefix_matches( $line, $path_text ) ) {
            $line = substr( $line, length($path_text) );
            $line =~ s/^\s+//;
        }
        if ( $line =~ /\A(.+?):((?:\([^)]*\))+)\z/ ) {
            push @aces, [ $1, $2 ];
            next;
        }
        return if index( $line, ':' ) >= 0;
    }
    return \@aces;
}

# _windows_acl_path_prefix_matches($line, $path)
# Compares the decoded path prefix emitted by icacls with the requested path.
# Input: one Unicode icacls output line and the ANSI-decoded Windows path. Output: 1
# when the line begins with the same path after Windows case/separator
# normalization and the whitespace delimiter icacls prints before its first
# ACE; otherwise 0. This only recognizes the path prefix and does not change
# the identity or ACE checks that follow.
sub _windows_acl_path_prefix_matches {
    my ( $line, $path ) = @_;
    return 0 if !defined $line || ref $line || !defined $path || ref $path;
    my $line_prefix = substr( $line, 0, length($path) );
    for ( $line_prefix, $path ) {
        $_ = lc $_;
        tr{/}{\\};
    }
    return $line_prefix eq $path
      && substr( $line, length($path) ) =~ /\A\s+/ ? 1 : 0;
}

# windows_acl_is_owner_only($path)
# Checks whether one path's Windows DACL grants access to the current user
# only, with full control. The check is strict on purpose: any ACE for
# another identity, any inherited ACE, any deny or no-access ACE, any ACE
# without full control, and (for directories) any ACE missing the
# container/object inherit flags all fail it, because each one leaves a
# way in for someone other than the owner or lets a future child escape.
# Input: file or directory path string.
# Output: 1 when the DACL is owner-only, 0 when it is not, undef when the
# ACL cannot be verified (missing path, unknown user, icacls failure).
# Non-Windows callers get undef: this is a Windows-only check.
sub windows_acl_is_owner_only {
    my ($path) = @_;
    return wantarray ? ( undef, undef ) : undef
      if !defined $path || ref $path || $path eq '' || !-e $path;
    return wantarray ? ( undef, undef ) : undef if !is_real_windows();
    my $user = _windows_current_user($path);
    return wantarray ? ( undef, 'identity-unavailable' ) : undef if !defined $user;
    my $aces = _windows_icacls_aces($path);
    my $reason = _windows_acl_owner_only_failure_reason( $path, $user, $aces );
    if ( defined $reason && $reason eq 'non-owner-entry' ) {
        my $canonical_user = _windows_current_user( $path, 1 );
        if ( defined $canonical_user && lc($canonical_user) ne lc($user) ) {
            $reason = _windows_acl_owner_only_failure_reason( $path, $canonical_user, $aces );
        }
    }
    if ( defined $reason ) {
        return wantarray ? ( undef, $reason ) : undef
          if $reason eq 'identity-unavailable' || $reason eq 'acl-unavailable';
        return wantarray ? ( 0, $reason ) : 0;
    }
    return wantarray ? ( 1, undef ) : 1;
}

# _windows_acl_owner_only_failure_reason($path, $user, $aces)
# Classifies why a candidate DACL is not proven owner-only without returning
# account names or ACE text. Inputs are a path, resolved user or undef, and
# parsed ACE array or undef. Output is a fixed category string on failure, or
# undef when the ACL grants only the resolved user full control.
sub _windows_acl_owner_only_failure_reason {
    my ( $path, $user, $aces ) = @_;
    return 'identity-unavailable' if !defined $user || ref $user || $user eq '';
    return 'acl-unavailable' if !defined $aces;
    return 'invalid-acl-data' if ref $aces ne 'ARRAY';
    return 'empty-dacl' if !@{$aces};
    my $is_dir = defined $path && !ref $path && -d $path ? 1 : 0;
    for my $ace ( @{$aces} ) {
        return 'malformed-entry' if ref $ace ne 'ARRAY' || @{$ace} != 2;
        my ( $identity, $flags ) = @{$ace};
        return 'malformed-entry'
          if !defined $identity || ref $identity || !defined $flags || ref $flags;
        return 'non-owner-entry' if lc($identity) ne lc($user);
        return 'inherited-entry' if $flags =~ /\(I\)/;
        return 'denied-entry' if $flags =~ /\(DENY\)/i;
        return 'inherit-only-entry' if $flags =~ /\(IO\)/;
        return 'no-access-entry' if $flags =~ /\(N\)/;
        return 'missing-full-control' if $flags !~ /\(F\)/;
        return 'missing-directory-inheritance'
          if $is_dir && ( $flags !~ /\(OI\)/ || $flags !~ /\(CI\)/ );
    }
    return undef;
}

# _in_test_mode()
# Michael's test-mode switch (R400): $ENV{DD_TEST_MODE} tells the program
# it is running under the test suite. This helper is the single read of
# that variable; both ACL gates below consult it, and nothing else does.
# Input: none.
# Output: 1 in test mode (the variable is defined and true), 0 otherwise.
sub _in_test_mode {
    return ( defined $ENV{DD_TEST_MODE} && $ENV{DD_TEST_MODE} ) ? 1 : 0;
}

# windows_acl_set_owner_only($path)
# Replaces one path's Windows DACL, removes inheritance, then grants full
# control only to the current user in one bounded PowerShell invocation. It
# removes inherited and explicit ACEs from this path; it does not change ACLs on
# existing directory children. Directories
# get container/object inherit flags so newly created children inherit the
# owner-only DACL.
# In test mode (R400) the lock is not applied: the path is returned
# untouched, so securing a directory succeeds on a machine that cannot
# set owner-only ACLs. With the switch absent nothing changes.
# Input: file or directory path string.
# Output: the path string. Dies when the user cannot be determined or
# PowerShell fails, with its output attached so the failure is diagnosable.
sub windows_acl_set_owner_only {
    my ($path) = @_;
    die "Missing path for Windows owner-only ACL\n" if !defined $path || $path eq '';
    return $path if _in_test_mode();
    my $user = _windows_current_user($path);
    die "Unable to determine the current Windows user for owner-only ACL on $path\n" if !defined $user;
    my @command = _windows_owner_only_acl_command( $path, $user, -d $path ? 1 : 0 );
    my ( $out, $err, $rc, $timed_out, $ms ) = _bounded_acl_capture(@command);
    die "Unable to set owner-only ACL on $path: PowerShell timed out after $ms ms\n" if $timed_out;
    die sprintf "Unable to set owner-only ACL on %s: PowerShell exited %d: %s%s\n", $path, $rc, $out, $err if $rc != 0;
    return $path;
}

# _acl_probe_result($ok)
# Shapes one probe verdict for both calling contexts.
# Input: boolean, 1 when the environment can set owner-only ACLs.
# Output: in list context ($ok, $reason); in scalar context $ok alone.
#   $reason is undef when capable; when incapable it names the missing
#   owner-only ACL capability and Windows PowerShell, the mechanism that cannot do it.
sub _acl_probe_result {
    my ($ok) = @_;
    return wantarray ? ( 1, undef ) : 1 if $ok;
    my $reason = 'cannot set owner-only ACLs: Windows PowerShell cannot apply an owner-only ACL in this environment';
    return wantarray ? ( 0, $reason ) : 0;
}

# windows_acl_can_set_owner_only()
# Answers whether this environment can set owner-only ACLs, the single
# capability the ACL-dependent tests need. On a host that cannot, those
# tests skip with this reason instead of failing.
# Input: none.
# Output: in list context ($ok, $reason); in scalar context $ok alone.
#   $ok is 1 when the environment can set owner-only ACLs, 0 when it
#   cannot. $reason is undef when capable; when incapable it names the
#   missing owner-only ACL capability and Windows PowerShell.
# $ENV{DD_TEST_WINDOWS_ACL} is the simulation hook, following the existing
# DD_TEST_* pattern: '0' forces incapable (the tester sandbox shape), '1'
# forces capable, anything else means a real check. The verdict never
# consults the CPU architecture: 32-bit is out of scope entirely, so the
# verdict is arch-independent.
# Test mode (R400) is checked first and outranks the simulation hook:
# with DD_TEST_MODE set the lock is not applied (see
# windows_acl_set_owner_only), so the ACL step cannot block; the probe
# reports ok true with a reason naming test mode, so probe-guarded tests
# run instead of skipping on an ACL-incapable machine. The reason never
# claims the environment itself can set ACLs.
sub windows_acl_can_set_owner_only {
    if ( _in_test_mode() ) {
        my $reason = 'owner-only ACL step will not block in test mode: DD_TEST_MODE is set, so the owner-only lock is not applied';
        return wantarray ? ( 1, $reason ) : 1;
    }
    if ( defined $ENV{DD_TEST_WINDOWS_ACL} && $ENV{DD_TEST_WINDOWS_ACL} eq '0' ) {
        return _acl_probe_result(0);
    }
    if ( defined $ENV{DD_TEST_WINDOWS_ACL} && $ENV{DD_TEST_WINDOWS_ACL} eq '1' ) {
        return _acl_probe_result(1);
    }
    # On Unix the owner-only mechanism is mode bits, which work, so the
    # environment is capable. Only real Windows needs a live check.
    return _acl_probe_result(1) if !is_real_windows();
    # Real Windows check: set an owner-only ACL on a throwaway directory
    # and verify it. icacls failing (the tester sandbox shape) dies inside
    # the eval, and an unverifiable DACL is not capable either.
    my $dir = tempdir( CLEANUP => 1 );
    Developer::Dashboard::Platform::TempSteward::register($dir);
    my $ok = eval {
        windows_acl_set_owner_only($dir);
        windows_acl_is_owner_only($dir) ? 1 : 0;
    };
    return _acl_probe_result( $ok ? 1 : 0 );
}

# effective_mode_octal($path)
# Returns the permission bits for one file-system entry in four-digit octal
# form, in the terms the product's owner-only policy understands on this
# platform. On Unix that is the stat mode, unchanged. On Windows stat mode
# bits do not reflect ACLs (a file stays 0666 whatever its DACL says), so
# the mode is derived from the DACL instead: owner-only maps to 0700 for a
# directory, and to 0700 for an executable file or 0600 otherwise - the
# same -x rule the doctor's expected mode uses, so the two can never
# disagree. A path whose DACL is not owner-only reports its stat mode, so
# a loose path still reads loose and still gets flagged.
# Input: file or directory path string.
# Output: four-digit octal mode string or undef when stat fails.
sub effective_mode_octal {
    my ($path) = @_;
    my @stat = stat($path);
    return undef if !@stat;
    return sprintf '%04o', $stat[2] & 07777 if !is_real_windows();
    return sprintf '%04o', $stat[2] & 07777 if !windows_acl_is_owner_only($path);
    return '0700' if -d $path;
    return -x $path ? '0700' : '0600';
}

# native_shell_name($requested)
# Chooses the most suitable interactive shell name for the current platform.
# Input: optional requested shell selector or executable path.
# Output: normalized shell name string.
sub native_shell_name {
    my ($requested) = @_;
    return normalize_shell_name($requested) if defined $requested && $requested ne '';

    if (is_windows()) {
        return command_in_path('pwsh') ? 'pwsh' : 'powershell';
    }

    my $shell = $ENV{SHELL} || '';
    $shell =~ s{.*[\\/]}{} if $shell ne '';
    return normalize_shell_name($shell) if $shell ne '';

    return 'bash' if command_in_path('bash');
    return 'zsh'  if command_in_path('zsh');
    return 'sh';
}

# normalize_shell_name($shell)
# Normalizes user-provided shell selectors and common aliases into supported names.
# Input: optional shell selector string or executable path.
# Output: normalized shell name string or dies when unsupported.
sub normalize_shell_name {
    my ($shell) = @_;
    $shell = native_shell_name() if !defined $shell || $shell eq '';
    $shell =~ s{.*[\\/]}{};
    $shell = lc( $shell || '' );

    return 'powershell' if $shell eq 'ps' || $shell eq 'powershell.exe';
    return 'pwsh'       if $shell eq 'pwsh.exe';
    return $shell if $shell eq 'bash' || $shell eq 'zsh' || $shell eq 'sh' || $shell eq 'powershell' || $shell eq 'pwsh';
    die "Unsupported shell '$shell'\n";
}

# shell_command_argv($command, %args)
# Builds the argv list used to execute one shell command string on the current platform.
# Input: command string plus optional shell selector override and login boolean.
# Output: command argv list suitable for system/open3.
sub shell_command_argv {
    my ( $command, %args ) = @_;
    die "Missing shell command\n" if !defined $command;

    my $shell = normalize_shell_name( $args{shell} || native_shell_name() );
    my $login = $args{login} ? 1 : 0;
    return ( $shell, $login ? '-lc' : '-c', $command ) if $shell eq 'bash' || $shell eq 'zsh' || $shell eq 'sh';
    return ( $shell, '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', $command )
      if $shell eq 'powershell' || $shell eq 'pwsh';
    die "Unsupported shell '$shell'\n";
}

# command_in_path($name)
# Resolves a command name from PATH using PATHEXT semantics on Windows when needed.
# A candidate counts when it is a regular file; the execute bit is never tested.
# Input: bare command name.
# Output: matched file path string or undef when not found.
sub command_in_path {
    my ($name) = @_;
    return if !defined $name || $name eq '';

    # DD-765: a BARE name (no directory separator) is a request to search
    # PATH - the caller's cwd is not on PATH, and never was. Testing the
    # bare name as a relative filesystem path here resolved it against the
    # process's cwd, so a same-named file sitting in whatever directory
    # dashboard happened to be run from was preferred over the real PATH
    # executable and returned as a RELATIVE string - a dot-in-PATH hazard
    # reached without dot ever being on PATH, and unconditionally wrong the
    # moment any caller's cwd changes between the check and the use. Every
    # current caller passes a bare name, so this loop never had a legitimate
    # reason to exist; a caller with an actual path does not need this
    # resolver at all.
    if ( $name =~ m{[\\/]} ) {
        for my $candidate ( _path_candidates($name) ) {
            return $candidate if -f $candidate;
        }
    }

    # DD-765 follow-up: File::Spec::Win32::path() prepends '.' to the list,
    # and File::Spec rewrites empty PATH entries to '.' on Unix, so without
    # this guard the caller's cwd is searched as if it were on PATH - the
    # same dot-in-PATH hazard the bare-name check above was written to
    # close, reached through the platform path list instead.
    for my $dir ( File::Spec->path ) {
        next if !defined $dir || $dir eq '';
        next if $dir eq '.' || File::Spec->canonpath($dir) eq '.';
        for my $candidate ( _path_candidates( File::Spec->catfile( $dir, $name ) ) ) {
            return $candidate if -f $candidate;
        }
    }

    return;
}

# command_in_path_direct($name)
# Resolves a bare command name from PATH to the first matching file meant
# for a direct native process spawn. On Windows only .exe/.com/.bat/.cmd
# candidates count: an extensionless POSIX script is NOT returned, even
# though it is a file on PATH, because neither CreateProcess nor cmd can
# execute it - handing it to a bare system() call fails with rc 65280
# (t/05 tests 694/696: the fake vim). A bare name carrying a path
# separator is not a PATH lookup at all and returns undef. On Unix this
# is command_in_path unchanged, which tests -f and never -x, so a
# non-executable file earlier in PATH wins over an executable one later
# and the result may not be executable at all.
# Input: bare command name.
# Output: matched file path string or undef when not found.
sub command_in_path_direct {
    my ($name) = @_;
    return if !defined $name || $name eq '';
    return if $name =~ m{[\\/]};
    return command_in_path($name) if !is_windows();

    for my $dir ( File::Spec->path ) {
        next if !defined $dir || $dir eq '';
        next if $dir eq '.' || File::Spec->canonpath($dir) eq '.';
        for my $candidate ( _path_candidates( File::Spec->catfile( $dir, $name ) ) ) {
            next if $candidate !~ /\.(?:com|exe|bat|cmd)\z/i;
            return $candidate if -f $candidate;
        }
    }

    return;
}

# is_runnable_file($path)
# Checks whether one file path should be treated as runnable on this platform.
# Input: file path string.
# Output: boolean true when the file can be executed by dashboard helpers.
sub is_runnable_file {
    my ($path) = @_;
    my $resolved = resolve_runnable_file($path);
    return $resolved ? 1 : 0;
}

# resolve_runnable_file($path)
# Resolves one logical runnable file path, including Windows script extensions.
# Input: requested file path string.
# Output: concrete runnable file path string or undef when unavailable.
sub resolve_runnable_file {
    my ($path) = @_;
    return if !defined $path || $path eq '';

    for my $candidate ( _runnable_path_candidates($path) ) {
        next if !-f $candidate;
        return $candidate if !is_windows() && -x $candidate;
        return $candidate if is_windows() && _is_windows_runnable_candidate($candidate);
        # The simulated platform cannot change the real filesystem: on
        # real Windows -x is extension-based, so a script file fails it
        # even when the dashboard can run it through an interpreter. When
        # the simulated platform says Linux but the real OS is Windows,
        # accept what the real platform can run. This line cannot fire on
        # real Linux (is_real_windows() is false) or in production on real
        # Windows (is_windows() is true there); it only repairs the
        # simulation, where the caller localized $OS_NAME to 'linux'.
        return $candidate if !is_windows() && is_real_windows() && _is_windows_runnable_candidate($candidate);
    }

    return;
}

# command_argv_for_path($path)
# Resolves the argv list required to execute one script or runnable file path.
# Input: file path string.
# Output: command argv list suitable for exec/system/open3.
sub command_argv_for_path {
    my ($path) = @_;
    my $resolved = ( -f $path ? $path : resolve_runnable_file($path) ) || die "Unable to find runnable file for $path";
    my $lower = lc $resolved;

    # DD-856: an actual shebang line, when present, names the interpreter the
    # file's author intended - it must be honoured BEFORE any extension-based
    # guess. Without this check first, a shell script saved with a .pl suffix
    # (or any other mismatched extension) was silently force-run through the
    # wrong interpreter by extension alone, producing undefined behaviour
    # instead of running the script or reporting a clear error.
    if ( !is_windows() && _has_shebang($resolved) ) {
        return ( $^X, '-I', _module_lib_root(), $resolved ) if _shebang_uses_perl($resolved);
        return ($resolved);
    }

    # On Windows, extensionless POSIX skill scripts cannot be executed by
    # CreateProcess using their Unix shebang. Only route recognized shell
    # interpreters through an installed POSIX shell; keep Perl shebangs on
    # native Strawberry Perl and never execute arbitrary shebang commands.
    if ( is_windows() && _has_shebang($resolved) ) {
        return ( $^X, $resolved ) if _shebang_uses_perl($resolved);
        open my $shebang_fh, '<', $resolved
          or die "Unable to read $resolved: $!";
        my $first_line = <$shebang_fh> // '';
        close $shebang_fh or die "Unable to close $resolved: $!";
        if ( $first_line =~ m{\A\#!\s*(?:/usr/bin/env\s+|/bin/)(sh|bash)(?:\s|\z)} ) {
            my $shell = _posix_shell_binary($1);
            return ( $shell, _path_for_posix_shell( $shell, $resolved ) );
        }
    }

    return ( $^X, '-I', _module_lib_root(), $resolved ) if $lower =~ /\.pl\z/;
    if ( $lower =~ /\.py\z/ ) {
        my $venv_python = _find_layer_venv_python($resolved);
        return ( $venv_python, $resolved ) if defined $venv_python;
        return ( _python_binary(), $resolved );
    }
    return ( _node_binary(), $resolved ) if $lower =~ /\.js\z/;
    return ( $^X, '-I', _module_lib_root(), '-MDeveloper::Dashboard::Platform', '-e', 'Developer::Dashboard::Platform::_exec_go_source(@ARGV)', $resolved )
      if $lower =~ /\.go\z/;
    return ( $^X, '-I', _module_lib_root(), '-MDeveloper::Dashboard::Platform', '-e', 'Developer::Dashboard::Platform::_exec_java_source(@ARGV)', $resolved )
      if $lower =~ /\.java\z/;
    return ( _powershell_binary(), '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $resolved )
      if $lower =~ /\.ps1\z/;
    return ( _cmd_binary(), '/d', '/c', $resolved ) if $lower =~ /\.(?:cmd|bat)\z/;
    return ( _posix_shell_binary('bash'), $resolved ) if $lower =~ /\.bash\z/;
    return ( _posix_shell_binary('sh'),   $resolved ) if $lower =~ /\.sh\z/;
    return ($resolved) if !is_windows();
    return ($^X, $resolved);
}

# _shebang_uses_perl($path)
# Detects whether one shebang-backed script should run through the current Perl interpreter.
# Input: file path string.
# Output: boolean true when the shebang names perl.
sub _shebang_uses_perl {
    my ($path) = @_;
    open my $fh, '<', $path or die "Unable to read $path: $!";
    my $first = <$fh>;
    close $fh;
    return 0 if !defined $first;
    return $first =~ /^#!.*\bperl(?:\s|\z)/ ? 1 : 0;
}

# shell_quote_for($shell, $value)
# Quotes one scalar for interpolation into generated shell bootstrap scripts.
# Input: normalized shell name plus scalar string value.
# Output: safely quoted shell token string.
sub shell_quote_for {
    my ( $shell, $value ) = @_;
    $shell = normalize_shell_name($shell);
    $value = '' if !defined $value;

    if ( $shell eq 'powershell' || $shell eq 'pwsh' ) {
        $value =~ s/'/''/g;
        return "'$value'";
    }

    $value =~ s/'/'\\''/g;
    return "'$value'";
}

# _path_candidates($path)
# Builds filename candidates for a command/path, including PATHEXT variants on Windows.
# Input: command or path string.
# Output: ordered list of candidate path strings.
sub _path_candidates {
    my ($path) = @_;
    my @candidates = ($path);
    # PATHEXT expansion is a real-filesystem concern: the candidates feed
    # -f checks, so they must follow the real OS, not the simulated one.
    # On real Windows the variants are needed even when the caller
    # localized $OS_NAME to 'linux' - without them command_in_path('node')
    # cannot find node.exe although it is on PATH (t/07 test 170, solo
    # #154). The gate still honors the simulation on Linux, where
    # is_real_windows() is false and nothing changes.
    return @candidates if !is_windows() && !is_real_windows();
    return @candidates if $path =~ /\.[^\\\/.]+\z/;

    my @extensions = split /;/, ( $ENV{PATHEXT} || '.COM;.EXE;.BAT;.CMD;.PS1' );
    for my $ext (@extensions) {
        next if $ext eq '';
        push @candidates, $path . lc($ext);
        push @candidates, $path . uc($ext);
    }
    return @candidates;
}

# _runnable_path_candidates($path)
# Expands one logical command path into runnable file candidates, including
# dashboard-supported source-script extensions when the caller omits them.
# Input: command or file path string.
# Output: ordered list of candidate path strings.
sub _runnable_path_candidates {
    my ($path) = @_;
    my @candidates = _path_candidates($path);
    return @candidates if $path =~ /\.[^\\\/.]+\z/;

    for my $suffix (qw(.pl .py .js .go .java .ps1 .cmd .bat .sh .bash)) {
        push @candidates, _path_candidates( $path . $suffix );
    }

    my %seen;
    return grep { !$seen{$_}++ } @candidates;
}

# _is_windows_runnable_candidate($path)
# Determines whether one existing Windows file should be treated as runnable.
# Input: concrete existing file path.
# Output: boolean true for executable/script candidates, false for data files.
sub _is_windows_runnable_candidate {
    my ($path) = @_;
    return 1 if $path =~ /\.(?:pl|ps1)\z/i;
    return 1 if $path =~ /\.py\z/i && ( command_in_path('python') || command_in_path('python3') );
    return 1 if $path =~ /\.js\z/i && command_in_path('node');
    return 1 if $path =~ /\.go\z/i;
    return 1 if $path =~ /\.java\z/i;
    return 1 if $path =~ /\.(?:com|exe|bat|cmd)\z/i;
    return 1 if $path =~ /\.(?:sh|bash)\z/i && ( command_in_path('bash') || command_in_path('sh') || _git_for_windows_shell('sh') );
    return 1 if _has_shebang($path);
    return 0;
}

# _has_shebang($path)
# Detects whether one text file starts with a Unix shebang.
# Input: file path string.
# Output: boolean true when the file starts with #!.
sub _has_shebang {
    my ($path) = @_;
    open my $fh, '<', $path or die "Unable to read $path: $!";
    my $first = <$fh>;
    close $fh;
    return defined $first && $first =~ /^#!/ ? 1 : 0;
}

# _powershell_binary()
# Resolves the preferred PowerShell executable name for the current platform.
# Input: none.
# Output: executable path or command name string.
sub _powershell_binary {
    return command_in_path('pwsh') || command_in_path('powershell') || 'powershell';
}

# _python_binary()
# Resolves the preferred Python executable name for Python-backed hooks and commands.
# Input: none.
# Output: executable path or command name string.
sub _python_binary {
    return command_in_path('python') || command_in_path('python3') || 'python';
}

# _find_layer_venv_python($path)
# Walks up from a .py file's own directory looking for a DD-OOP-LAYERS skill
# layer's own local/venv (DD-824) - reuses the existing per-layer walk
# pattern (same as DD-823's _find_layer_pom) rather than inventing a new
# top-level convention.
# Input: Python source file path.
# Output: absolute venv python interpreter path string, or undef when no
# layer in the file's ancestry has one.
sub _find_layer_venv_python {
    my ($path) = @_;
    my $dir = dirname($path);
    return undef if !_ancestor_walk_examinable($dir);
    while (1) {
        my $python = is_windows()
          ? File::Spec->catfile( $dir, 'local', 'venv', 'Scripts', 'python.exe' )
          : File::Spec->catfile( $dir, 'local', 'venv', 'bin',     'python' );
        return $python if -f $python;
        last if _ancestor_walk_at_bound($dir);
        my $parent = dirname($dir);
        last if $parent eq $dir;
        $dir = $parent;
    }
    return undef;
}

# _node_binary()
# Resolves the preferred Node.js executable name for JavaScript-backed hooks and commands.
# Input: none.
# Output: executable path or command name string.
sub _node_binary {
    return command_in_path('node') || 'node';
}

# _cmd_binary()
# Resolves the Windows command processor used for .cmd and .bat scripts.
# Input: none.
# Output: executable path or command name string, normalized back to cmd.exe
# when PATH or ComSpec resolves through a generic cmd shim instead of the
# canonical Windows command processor name.
sub _cmd_binary {
    my $candidate = $ENV{ComSpec} || command_in_path('cmd') || 'cmd.exe';
    my $base = lc( basename($candidate) );
    return 'cmd.exe' if $base eq 'cmd.exe' || $base eq 'cmd';
    return $candidate;
}

# _posix_shell_binary($preferred)
# Resolves a POSIX shell interpreter when one is explicitly needed for script execution.
# Input: preferred shell command name such as bash or sh.
# Output: executable path or command name string.
sub _posix_shell_binary {
    my ($preferred) = @_;
    return command_in_path($preferred)
      || command_in_path('sh')
      || _git_for_windows_shell($preferred)
      || _git_for_windows_shell('sh')
      || $preferred;
}

# _git_for_windows_shell($preferred)
# Resolves a POSIX shell from a Git for Windows install, if one is present.
# Git for Windows ships sh.exe and bash.exe in <root>\usr\bin, but that
# directory is not on PATH, so a plain PATH lookup never finds them and
# every shell-script invocation failed with 'sh' is not recognized.
# Input: preferred shell name such as sh or bash.
# Output: absolute shell path string, or undef.
sub _git_for_windows_shell {
    my ($preferred) = @_;
    for my $root ( _git_for_windows_roots() ) {
        my $shell = File::Spec->catfile( $root, 'usr', 'bin', "$preferred.exe" );
        return $shell if -f $shell;
    }
    return;
}

# _git_for_windows_roots()
# Lists candidate Git for Windows install roots: the install that owns the
# git on PATH, plus the conventional %ProgramFiles% locations. A candidate
# only counts when it actually contains usr/bin/sh.exe.
# Input: none.
# Output: install-root path strings.
sub _git_for_windows_roots {
    my @roots;
    my %seen;
    my $git = command_in_path('git');
    if ( defined $git && $git ne '' ) {
        my ( $volume, $dirs ) = File::Spec->splitpath($git);
        my @parts = grep { $_ ne '' } File::Spec->splitdir($dirs);
        # git.exe lives in <root>\cmd, <root>\bin or <root>\mingw64\bin.
        pop @parts while @parts && $parts[-1] =~ /\A(?:cmd|bin|mingw64|mingw32)\z/i;
        my $root = File::Spec->catdir( $volume . File::Spec->rootdir(), @parts );
        push @roots, $root if !$seen{$root}++;
    }
    for my $program_files ( grep { defined && $_ ne '' } $ENV{ProgramFiles}, $ENV{'ProgramFiles(x86)'} ) {
        my $root = File::Spec->catdir( $program_files, 'Git' );
        push @roots, $root if !$seen{$root}++;
    }
    return grep { -f File::Spec->catfile( $_, 'usr', 'bin', 'sh.exe' ) } @roots;
}

# _is_msys_shell($binary)
# Detects whether one resolved shell binary is an MSYS shell (Git for
# Windows), which spells Windows paths /c/... . A Cygwin or other sh lives
# elsewhere and must not get the MSYS spelling.
# Input: resolved shell binary path string.
# Output: boolean true when the binary is a Git for Windows MSYS shell.
sub _is_msys_shell {
    my ($binary) = @_;
    return 0 if !defined $binary || $binary eq '';
    return $binary =~ m{[\\/]usr[\\/]bin[\\/](?:sh|bash)(?:\.exe)?\z}i ? 1 : 0;
}

# _path_for_posix_shell($shell, $path)
# Spells one native path the way the resolved POSIX shell expects it. An
# MSYS shell (Git for Windows) takes /c/... spellings; any other shell gets
# the native path unchanged, which both MSYS and Cygwin convert themselves.
# Input: resolved shell binary path plus native file path.
# Output: path string as the shell should receive it.
sub _path_for_posix_shell {
    my ( $shell, $path ) = @_;
    return $path if !_is_msys_shell($shell);
    my $msys = $path;
    $msys =~ s{\\}{/}g;
    $msys =~ s{\A([A-Za-z]):}{'/' . lc($1)}e;
    return $msys;
}

# _module_lib_root()
# Resolves the lib root that contains this loaded Platform module so child perl
# wrappers can force the same module version they were built from.
# Input: none.
# Output: absolute lib root path string.
sub _module_lib_root {
    my $path = $INC{'Developer/Dashboard/Platform.pm'} || __FILE__;
    return dirname( dirname( dirname($path) ) );
}

# _exec_go_source($path, @args)
# Re-execs one executable Go source file through go run so hook and command
# launch code can treat it like any other runnable script. Passes -C <the
# source file's own directory> (Go 1.20+) so go.mod discovery starts at the
# file's own skill layer instead of walking up from the caller's cwd - a
# bare `go run <path>` silently misses a skill's own go.mod unless the
# caller happens to already be inside that directory tree (DD-825). When a
# go.mod is found, GOMODCACHE/GOCACHE are also pointed at that layer's own
# local/go-cache/ directory (DD-951) so two skills never share one global
# module/build cache, mirroring DD-823's per-pom Maven build and DD-824's
# per-skill venv. A skill with no go.mod is unaffected - the env vars are
# only set when a real module file was found.
# Input: Go source file path plus passthrough argv.
# Output: does not return on success; dies when exec fails.
sub _exec_go_source {
    my ( $path, @args ) = @_;
    die "Missing Go source path\n" if !defined $path || $path eq '';
    my $dir = dirname($path);
    my $go_mod = _find_layer_go_mod($dir);
    my ( $mod_cache, $build_cache );
    if ( defined $go_mod ) {
        my $cache_root = File::Spec->catdir( dirname($go_mod), 'local', 'go-cache' );
        $mod_cache   = File::Spec->catdir( $cache_root, 'mod' );
        $build_cache = File::Spec->catdir( $cache_root, 'build' );
    }
    local $ENV{GOMODCACHE} = $mod_cache   if defined $mod_cache;
    local $ENV{GOCACHE}    = $build_cache if defined $build_cache;
    $EXEC_LAUNCHER->( 'go', 'run', '-C', $dir, $path, @args ) or die "Unable to exec go run for $path: $!";
}

# _find_layer_go_mod($dir)
# Walks up from a Go source file's own directory looking for a sibling
# go.mod - the same per-layer walk pattern _find_layer_pom uses for
# config/pom.xml (DD-823), reused here rather than inventing a second
# convention. Unlike pom.xml, go.mod is Go's own idiomatic module root
# marker, so it is looked for directly beside the source tree, not under
# a config/ subdirectory.
# Input: starting directory path.
# Output: absolute go.mod path string, or undef when no layer has one.
sub _find_layer_go_mod {
    my ($dir) = @_;
    return undef if !_ancestor_walk_examinable($dir);
    while (1) {
        my $go_mod = File::Spec->catfile( $dir, 'go.mod' );
        return $go_mod if -f $go_mod;
        last if _ancestor_walk_at_bound($dir);
        my $parent = dirname($dir);
        last if $parent eq $dir;
        $dir = $parent;
    }
    return undef;
}

# _find_layer_pom($path)
# Walks up from a source file's own directory looking for a DD-OOP-LAYERS
# skill layer's config/pom.xml - reuses the existing per-layer walk pattern
# rather than inventing a new top-level convention (DD-823).
# Input: source file path.
# Output: absolute pom.xml path string, or undef when no layer has one.
sub _find_layer_pom {
    my ($path) = @_;
    my $dir = dirname($path);
    return undef if !_ancestor_walk_examinable($dir);
    while (1) {
        my $pom = File::Spec->catfile( $dir, 'config', 'pom.xml' );
        return $pom if -f $pom;
        last if _ancestor_walk_at_bound($dir);
        my $parent = dirname($dir);
        last if $parent eq $dir;
        $dir = $parent;
    }
    return undef;
}

# _exec_java_source($path, @args)
# Runs one executable Java source file. When its DD-OOP-LAYERS skill layer
# carries a config/pom.xml, builds and resolves dependencies through mvn
# (DD-823) so a layer's declared Maven dependencies are available; otherwise
# falls back to compiling standalone with javac into an isolated temp
# directory exactly as before, unchanged.
# Input: Java source file path plus passthrough argv.
# Output: does not return on success; dies when compilation or exec fails.
sub _exec_java_source {
    my ( $path, @args ) = @_;

    # DD-597: the javac/mvn launches below mutate the caller's global $? as a
    # side effect; without this guard that stays set in the caller's process
    # after this sub returns (the die path only - a successful exec below
    # replaces the process image and never returns).
    local $?;
    die "Missing Java source path\n" if !defined $path || $path eq '';

    my $class = _java_main_class($path);
    my ($simple_class) = $class =~ /([^\.]+)\z/;
    die "Unable to resolve Java main class for $path\n" if !defined $simple_class;

    my $pom = _find_layer_pom($path);
    return _exec_java_source_via_mvn( $pom, $class, @args ) if defined $pom;

    my $build_root = tempdir( CLEANUP => 1 );
    Developer::Dashboard::Platform::TempSteward::register($build_root);
    my $source_root = tempdir( CLEANUP => 1 );
    Developer::Dashboard::Platform::TempSteward::register($source_root);
    my $staged_source = File::Spec->catfile( $source_root, $simple_class . '.java' );
    copy( $path, $staged_source ) or die "Unable to stage Java source $path as $staged_source: $!";

    $SYSTEM_LAUNCHER->( 'javac', '-d', $build_root, $staged_source );
    my $exit_code = $? >> 8;
    die "javac failed for $path with exit code $exit_code\n" if $exit_code != 0;

    $EXEC_LAUNCHER->( 'java', '-cp', $build_root, $class, @args ) or die "Unable to exec java for $path: $!";
}

# _exec_java_source_via_mvn($pom, $class, @args)
# Builds one skill layer through its own config/pom.xml (treating the layer
# as one Maven module) and execs the resolved main class with mvn's declared
# dependencies on the classpath (DD-823).
# Input: pom.xml path, fully qualified main class name, passthrough argv.
# Output: does not return on success; dies when build or exec fails.
sub _exec_java_source_via_mvn {
    my ( $pom, $class, @args ) = @_;

    # DD-597 convention: the mvn launches below mutate the caller's global $?
    # as a side effect; without this guard that stays set in the caller's
    # process after this sub returns (the die path only - a successful exec
    # replaces the process image and never returns).
    local $?;
    my $layer_root = dirname( dirname($pom) );

    $SYSTEM_LAUNCHER->( 'mvn', '-f', $pom, '-q', 'compile' );
    my $compile_exit = $? >> 8;
    die "mvn compile failed for $pom with exit code $compile_exit\n" if $compile_exit != 0;

    my $cp_dir = tempdir( CLEANUP => 1 );
    Developer::Dashboard::Platform::TempSteward::register($cp_dir);
    my $cp_file = File::Spec->catfile( $cp_dir, 'classpath.txt' );
    $SYSTEM_LAUNCHER->( 'mvn', '-f', $pom, '-q', 'dependency:build-classpath', "-Dmdep.outputFile=$cp_file" );
    my $cp_exit = $? >> 8;
    die "mvn dependency:build-classpath failed for $pom with exit code $cp_exit\n" if $cp_exit != 0;

    open my $fh, '<', $cp_file or die "Unable to read resolved classpath $cp_file: $!";

    my $dependency_classpath = do { local $/; <$fh> };
    close $fh;
    $dependency_classpath =~ s/\s+\z//;

    my $classes_dir = File::Spec->catdir( $layer_root, 'target', 'classes' );
    # The JVM splits -cp on ';' on Windows and ':' everywhere else, and mvn
    # writes its resolved classpath with the same platform separator. A ':'
    # join on Windows fuses the layer classes directory and the first
    # dependency into one unusable entry (and collides with drive letters).
    my $classpath_separator = is_windows() ? ';' : ':';
    my $classpath = $dependency_classpath eq '' ? $classes_dir : $classes_dir . $classpath_separator . $dependency_classpath;

    $EXEC_LAUNCHER->( 'java', '-cp', $classpath, $class, @args ) or die "Unable to exec java for $pom: $!";
}

# _java_main_class($path)
# Resolves the fully qualified Java main class name from one source file,
# honoring an optional package declaration.
# Input: Java source file path.
# Output: class name string suitable for java -cp execution.
sub _java_main_class {
    my ($path) = @_;
    die "Missing Java source path\n" if !defined $path || $path eq '';

    open my $fh, '<', $path or die "Unable to read $path: $!";
    my $package = '';
    my $class = '';
    while ( my $line = <$fh> ) {
        if ( $line =~ /^\s*package\s+([A-Za-z_][A-Za-z0-9_\.]*)\s*;/ ) {
            $package = $1;
            next;
        }
        if ( $line =~ /^\s*(?:public\s+)?(?:final\s+|abstract\s+)?(?:class|interface|enum|record)\s+([A-Za-z_][A-Za-z0-9_]*)\b/ ) {
            $class = $1;
            last;
        }
    }
    close $fh;

    if ( $class eq '' ) {
        $class = basename($path);
        $class =~ s/\.java\z//i;
    }

    return $package eq '' ? $class : $package . '.' . $class;
}

1;

__END__

=head1 NAME

Developer::Dashboard::Platform - platform and shell helpers for Developer Dashboard

=head1 SYNOPSIS

  use Developer::Dashboard::Platform qw(
    native_shell_name
    shell_command_argv
    command_argv_for_path
  );

  my $shell = native_shell_name();
  my @cmd = shell_command_argv('git status');

=head1 DESCRIPTION

This module centralizes the small amount of operating-system and shell
awareness needed by Developer Dashboard so prompt integration, command
execution, and extension loading can work across Unix-style systems and
Windows Strawberry Perl installs.

=head1 FUNCTIONS

=head2 is_windows, native_shell_name, normalize_shell_name, shell_command_argv, command_in_path, is_runnable_file, resolve_runnable_file, command_argv_for_path, shell_quote_for

Platform and shell helpers used by the CLI and runtime.

=head2 is_real_windows

Real-OS Windows detection, immune to the C<$OS_NAME> simulation tests use.
Use this for any branch that touches the real Windows filesystem or a
Windows-only tool.

=head2 passwd_user_name, passwd_home_directory

Guarded passwd database accessors. Windows perl leaves the passwd functions
unimplemented and dies when one is called, so both accessors report undef
instead of a fatal error whenever the current runtime cannot answer the lookup.
Callers use them as one step of an environment-first fallback chain.

=head2 system_menu_instance_lock_path

Takes a numeric user id and returns the system menu's single-instance lock
path for that account. It is the one resolver shared by both ends of the
claim - the runner that opens the claim and the foreground worker that
completes its record - so the two can never resolve different locks for one
account. A non-empty C<DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK> stands first: a
test seam a suite sets per run so its starts contend on its own lock file and
never the account's, and production never sets it. Then the account's passwd
home, where a non-empty one stands, carrying
C<.developer-dashboard-system-menu.lock>. Where no passwd home stands, the
fallback is a fixed system path keyed by the account's uid, built from
C</tmp> and C<.developer-dashboard-system-menu-UID.lock> through
C<File::Spec>, so two passwd-less
accounts on one machine resolve different locks where their uids differ.
That spelling is literal only on a Unix-style system: on Windows
C<File::Spec> returns the rooted C<\tmp\.developer-dashboard-system-menu-UID.lock>,
with no drive letter, so it names the C<tmp> folder at the root of the
caller's current drive and two starts standing on different drives resolve
different files. Nor does the same account resolve the one lock under any
environment: a non-empty C<DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK> stands
first and wins over the passwd home and the fallback alike, so two starts
handed different seam values, or one handed a seam and one not, contend on
different locks. Apart from that seam, the fallback never derives from
the caller's temp directory, which two starts may differ in.

=head2 system_menu_helper_standing

Reports whether a system menu helper currently stands, judged from
the instance record the menu's own claim maintains at the path
C<system_menu_instance_lock_path> resolves for the current account:
the record names the standing worker's process (a spawning marker
names the claiming process while its worker stands up), and the
helper stands exactly when that named process is still running. No
record, an unreadable or unparseable record, or a record whose
process has ended all read as no helper standing. The prompt and the
page top bar read this judgement before moving a macmenu collector
into the menu, so a collector is never moved into a menu no helper
is standing to show. It is deliberately lighter than the runner's
claim judgement, which also matches the record's start token before
letting a start take the instance over; this judgement takes
nothing over and reads the record's process liveness alone.

=head2 serve_fork_safety_guard, guard_serve_entry

The macOS serve fork-safety guard. The Objective-C runtime reads
C<OBJC_DISABLE_INITIALIZE_FORK_SAFETY> when it initialises in a process, so
the variable establishes the protection only when it stands from the
process's exec; setting it partway through a serving process's life cannot.
Neither function is exported; callers use the fully qualified name.

C<serve_fork_safety_guard> takes no arguments. On darwin it sets the variable
to C<YES> when it is unset and leaves an operator's explicit value standing
exactly as set; off darwin it does nothing. It returns a verdict hash
reference: C<value>, the value standing after the step (undef when none
stands), and C<set_by_guard>, true only when this call set the value.

C<guard_serve_entry> takes the command word the core shifted and is consulted
immediately after that shift. Only the three serve entries - C<serve>,
C<web-foreground> and C<web-ssl-backend-foreground> - are serving processes:
for any other command nothing is set and nothing re-execs. A serve entry
whose guard step had to set the variable re-execs the core with the same
command and arguments, so it is born under the protection; the re-execed
process finds the variable standing and proceeds, so the re-exec happens at
most once, and a missing C<DEVELOPER_DASHBOARD_RUNNING_HELPER> or a failed
exec dies naming the problem rather than serving unguarded in silence. Where
it returns, it returns the value standing after the step, or undef when none
stands.

=head2 effective_mode_octal, windows_acl_is_owner_only, windows_acl_set_owner_only

Windows owner-only permissions through real ACLs. Unix mode bits do not exist
on Windows (chmod only toggles the read-only attribute and stat keeps
reporting 0777/0666), so the setter replaces the DACL with one full-control
ACE for the current user and disables inheritance, the checker reads the DACL
back through icacls, and the mode helper reports 0700/0600 from the DACL
instead of the meaningless stat bits. On Unix the mode helper is the stat mode
unchanged.

C<windows_acl_is_owner_only> still returns true only when the DACL is proven
owner-only, false when the DACL is readable but violates that policy, and
undef when the path or ACL cannot be verified. Scalar context preserves that
three-valued contract and stays quiet. List context returns the same verdict
plus a fixed, non-sensitive failure category such as C<identity-unavailable>,
C<acl-unavailable>, or C<non-owner-entry>; it never includes an account name
or raw ACE. This lets a caller explain a failed startup while repair-oriented
callers can continue to check quietly.
The private C<_windows_acl_owner_only_failure_reason> classifier accepts a
path, resolved user, and parsed ACE array, and returns one of those category
strings or undef for a verified owner-only ACL. It does not relax the ACL
policy or make an unverifiable ACL pass. C<_windows_icacls_aces> removes the
reported path prefix before parsing ACE lines; that prefix comparison is
case-insensitive and treats either slash as a Windows separator because
C<icacls> may render a filesystem-equivalent spelling. Identity and ACE
matching remain case-insensitive only for the account identity and strict for
the access flags. The rendered path is separated from its first ACE by
whitespace, as in native C<icacls> output. C<t/1259-issue595-control-caller.t>
feeds an actual-shaped C<icacls> line with that delimiter, a differently cased
drive, and alternate slash style through the parser to pin that boundary.

=for comment FULL-POD-DOC START

=head2 serve_platform

Takes no arguments and returns the platform the serve fork-safety guard acts on,
which in the product is C<$^O>. It is a step of its own so a suite can stand the
platform down through the seam instead of faking the interpreter.

=head2 windows_acl_can_set_owner_only

Takes no arguments and answers whether this environment can set owner-only
ACLs, the single capability the ACL-dependent tests need, so a host that cannot
skips with a reason instead of failing. In list context it returns the verdict
and the reason; in scalar context the verdict alone. The reason is undef when
the environment is capable, and otherwise names the missing capability and
C<icacls>. A non-Windows host is capable, since chmod carries the lock there.
Test mode is checked first and outranks the C<DD_TEST_WINDOWS_ACL> simulation
hook: with C<DD_TEST_MODE> set the lock is not applied at all, so the probe
reports that the step will not block, in words that never claim the environment
itself can set ACLs. The verdict never consults the CPU architecture.

=head2 command_in_path_direct

Takes a bare command name and resolves it from C<PATH> to the first matching
file meant for a direct native process spawn, or undef. On Windows only
C<.exe>, C<.com>, C<.bat> and C<.cmd> candidates count: an extensionless POSIX
script on PATH is not returned, because neither CreateProcess nor cmd can
execute it and handing it to a bare C<system> call fails. A name carrying a
path separator is not a PATH lookup at all and returns undef. On Unix it is
C<command_in_path> unchanged, and that lookup tests only that a candidate is a
regular file, never that it is executable. A non-executable file earlier in
C<PATH> therefore wins over an executable one later in C<PATH>, and the result
is not a promise that a native spawn can execute what came back; a caller that
needs that promise has to test the execute bit itself.

=head1 PURPOSE

This module owns platform-specific command execution details. It resolves which file is runnable on the current operating system, decides how script paths should be turned into argv arrays, and smooths over Unix versus Windows command launch differences for the CLI and helper layers.

=head1 WHY IT EXISTS

It exists because command launch portability is a system concern. The dashboard has many staged helpers, hook scripts, skill commands, and Windows-oriented runners, and they all need one place that understands how to invoke a file correctly on the current host.

=head1 WHEN TO USE

Use this file when changing executable resolution, script-extension handling, PowerShell versus pwsh selection, or any bug where a helper runs on one platform but not another.

=head1 HOW TO USE

Call C<resolve_runnable_file>, C<is_runnable_file>, or C<command_argv_for_path> before launching a file. Higher-level code should pass the resulting argv into C<system>, C<exec>, or C<open3> instead of guessing the platform rules itself.

=head1 WHAT USES IT

It is used by C<bin/d2>, skill dispatch, hook execution, private helper staging, and platform-specific tests that cover Unix and Windows command launch semantics.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::Platform -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/07-core-units.t t/21-refactor-coverage.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
