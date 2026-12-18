package Developer::Dashboard::CommandRunner;

our $VERSION = '6.59';

use strict;
use warnings;
use Capture::Tiny qw(capture);
use Developer::Dashboard::PathIdentity qw(current_working_directory);
use Encode qw(encode);
use File::Temp qw(tempfile);
use MIME::Base64 qw(encode_base64);
use Time::HiRes qw(sleep time);
use Developer::Dashboard::PerlEnv ();
use File::Spec ();
use Config qw(%Config);
use Developer::Dashboard::Platform qw(command_in_path is_windows shell_command_argv);

# DD-947: extracted from CollectorRunner.pm's command-execution cluster
# (run_command through exit_code_from_status) - confirmed zero instance-
# state ($self->{...}) dependency before extraction, so every function
# here takes its own explicit arguments and calls its own siblings
# directly (no $self), matching this project's own established pattern
# for a cohesive, low-coupling extraction (docs/oversized-module-
# extraction-cohesive-cluster-pattern.md). CollectorRunner.pm keeps
# thin one-line forwarder methods at every original call site, so no
# caller anywhere else in the codebase or test suite needed to change.

# run_command(%args)
# Executes a collector command as an owned child process with captured
# stdout/stderr, timeout handling, and complete subtree cleanup. POSIX hosts
# interrupt the blocking wait with SIGALRM; Windows cannot dispatch that signal
# while system() waits, so it spawns the command asynchronously and polls it.
# Input: command string, cwd path, env hash, and timeout_ms.
# Output: list of stdout, stderr, exit_code, and timed_out flag.
sub run_command {
    my (%args) = @_;

    # DD-597: system() below mutates the caller's global $? as a side effect;
    # without this guard that stays set in the caller's process after this
    # sub returns, regardless of the exit code already captured in this sub's
    # own return value.
    local $?;
    my $cmd              = $args{source};
    my $inline_perl_file;

    # Issue 494: on Windows, a POSIX-capable shell present on the
    # machine takes command-mode runs, so a command written for a
    # POSIX shell runs as written. The resolution is consulted
    # before the PowerShell construction, and the perl-inline
    # rewrite below belongs to the PowerShell route only - under
    # a POSIX shell the command reaches the shell exactly as
    # written, unrewritten.
    my $windows_posix_shell;
    my $posix_script_file;
    if ( is_windows() ) {
        $windows_posix_shell = _windows_posix_shell();
        if ( defined $windows_posix_shell ) {
            # The command text travels out of band, in a temp
            # script file of our own making: on Windows the spawn
            # joins argv into one command line whose quoting the
            # POSIX shell's own runtime reconstructs wrongly
            # (proof 928: the shell exited 2 on the damaged text),
            # so the only thing allowed to cross that boundary is
            # the script's path, which carries no quotes. The
            # file is removed below once the child has run, on
            # the perl-inline temp file's lifecycle.
            $posix_script_file = _windows_posix_script_file($cmd);
        }
    }

    # On Windows, PowerShell -Command quoting does not survive a double-quoted
    # -e script: the Win32 command-line construction mangles the nested
    # quotes before PowerShell ever sees them, so the child perl receives an
    # empty program ("syntax error at -e line 1, at EOF"). Run the script from
    # a temp file instead; the file is removed below once the child has run.
    if ( is_windows() && !defined $windows_posix_shell ) {
        my $rewritten = _windows_perl_inline_command($cmd);
        if ( defined $rewritten ) {
            $cmd              = $rewritten->{command};
            $inline_perl_file = $rewritten->{file};
        }
    }
    my $cwd        = $args{cwd};
    my $env        = ref( $args{env} ) eq 'HASH' ? $args{env} : {};
    my $timeout_ms = $args{timeout_ms} || 30_000;

    my $old = current_working_directory();
    my $timed_out = 0;
    my ( $stdout, $stderr, $exit_code );
    my $pidfile;
    my ( $captured, $capture_error );
    # The preparation span is guarded: the run's temp files
    # exist from the Windows preparation above, so a raise
    # anywhere in this span - the chdir, the pid file, the
    # capture itself - reaches the one cleanup below, which
    # removes them all before the error propagates.
    my $prepared = eval {
        chdir $cwd or die "Unable to chdir to $cwd: $!";
        local @ENV{ keys %$env } = values %$env if %$env;
        my %dashboard_env = %{ Developer::Dashboard::PerlEnv->dashboard_child_env() };
        local @ENV{ keys %dashboard_env } = values %dashboard_env;
        my ( $pid_fh, $pf ) = tempfile( 'dashboard-collector-command-XXXXXX', TMPDIR => 1, UNLINK => 0 );
        $pidfile = $pf;
        CORE::close $pid_fh or die "Unable to close collector command pid file $pidfile: $!";
        $captured = eval {
            ( $stdout, $stderr, $exit_code ) = capture {
        # On Windows the command goes through _windows_powershell_argv, not
        # shell_command_argv: see that sub for why -Command loses quotes.
        # Issue 494: where the presence resolution found a POSIX-capable
        # shell, the run takes it instead, the command delivered out of
        # band in its temp script file (see _windows_posix_script_file).
        my @argv = !is_windows()
            ? shell_command_argv( $cmd, login => 0 )
            : defined $windows_posix_shell
            ? ( $windows_posix_shell, $posix_script_file )
            : _windows_powershell_argv($cmd);

        local $SIG{TERM} = sub { forward_command_signal( $pidfile, 'TERM', 15, $posix_script_file, $inline_perl_file ) };
        local $SIG{INT}  = sub { forward_command_signal( $pidfile, 'INT',  2, $posix_script_file, $inline_perl_file ) };
        local $SIG{HUP}  = sub { forward_command_signal( $pidfile, 'HUP',  1, $posix_script_file, $inline_perl_file ) };
        local $ENV{PERL5OPT} = $ENV{PERL5OPT};
        local $ENV{HARNESS_PERL_SWITCHES} = $ENV{HARNESS_PERL_SWITCHES};
        delete @ENV{qw(PERL5OPT HARNESS_PERL_SWITCHES)};

        if ( is_windows() ) {
            my ( $windows_exit, $expired ) = await_windows_command( $pidfile, $timeout_ms, @argv );
            $timed_out = $expired;
            return $windows_exit;
        }

        my @launcher = command_launcher_argv( $pidfile, @argv );
        local $SIG{ALRM} = sub { die "__COLLECTOR_TIMEOUT__\n" };
        # Issue 552: a sub-second timeout means what it says.
        # The whole-second alarm rounded 100 ms up to 1.01 s.
        # Time::HiRes::alarm is unimplemented on Windows; the
        # whole-second alarm is that platform's route.
        if ( $^O eq 'MSWin32' ) { alarm( int( ( $timeout_ms + 999 ) / 1000 ) ) }
        else { Time::HiRes::alarm( $timeout_ms / 1000 ) }
        my $ok = eval {
            system { $launcher[0] } @launcher;
            return exit_code_from_status($?);
        };
        if ($@) {
            die $@ if $@ !~ /__COLLECTOR_TIMEOUT__/;
            $timed_out = 1;
            alarm(0);
            terminate_command_process( await_command_pid($pidfile) );
            return 124;
        }
        alarm(0);
        # Issue 552: every ending tears the command group down,
        # normal included. A collector runs on a cadence, so a
        # descendant orphaned on a clean exit accumulates tick
        # by tick. The launcher setsid'd, so the group is the
        # command's own; a setsid escapee is the named limit.
        _teardown_command_group( command_pid_from_file($pidfile) );
        return $ok;
            };
            1;
        };
        $capture_error = $@;
        1;
    };
    my $prepare_error = $prepared ? undef : $@;
    alarm(0);
    unlink $pidfile if defined $pidfile && $pidfile ne '';
    unlink $inline_perl_file if defined $inline_perl_file && $inline_perl_file ne '';
    unlink $posix_script_file if defined $posix_script_file && $posix_script_file ne '';
    chdir $old or die "Unable to restore cwd to $old: $!";
    die $prepare_error if defined $prepare_error;
    die $capture_error if !$captured;

    # Issue 468: the Windows exit plumbing masquerade. A command
    # PowerShell cannot resolve fails there as a statement error, not a
    # terminating one, so the script runs on to the appended
    # '; exit $LASTEXITCODE' with that variable never set and the
    # process exits 0 - nothing on stdout, the command-not-found error
    # stream (serialised as CLIXML) on stderr. That shape - exit 0, no
    # output, a CLIXML error record on stderr - is a command that did
    # not run, so the run records as a failure carrying the command's
    # own stderr, never as a success for a later step to convert.
    # Issue 494: the inference belongs to the PowerShell route alone.
    # Where a POSIX shell was resolved the run took that shell, and a
    # command whose own stderr carries the CLIXML shape, exiting 0,
    # records the success it was - the shell ran it.
    if ( is_windows() && !defined $windows_posix_shell && !$exit_code
        && ( !defined $stdout || $stdout eq '' )
        && defined $stderr
        && $stderr =~ /#< CLIXML/
        && $stderr =~ /<S S="Error">/ )
    {
        $exit_code = 255;
    }

    # Issue 552: the complete stdout travels its own channel
    # where the caller asks for it. A JSON icon template must
    # judge the whole document - the cap's marker inside a
    # large string is invalid JSON and marked a good run error
    # 255 - while diagnostic and persisted output stay capped.
    ${ $args{complete_stdout_ref} } = $stdout
      if ref( $args{complete_stdout_ref} ) eq 'SCALAR';
    # Issue 552: kept output is capped per stream, head and
    # tail behind a named marker, so a runaway command cannot
    # persist megabytes into the status JSON. Exit and status
    # stand unchanged; the cap runs after the CLIXML inference
    # above, which judges the command's own stderr.
    return ( _capped_output($stdout), _capped_output($stderr), $exit_code, $timed_out );
}

# _teardown_command_group($pid)
# Ends whatever still stands in a finished POSIX command's own process
# group: group TERM, a bounded poll for the group to go, then group KILL
# where it still answers, so a TERM-resistant descendant escalates. An
# empty group costs one existence check and no delay. The group id cannot
# be reissued while the group stands, so the signals cannot reach a
# foreign process.
# Input: direct command child pid integer, or undef.
# Output: true value.
sub _teardown_command_group {
    my ($pid) = @_;
    return 1 if !defined $pid || $pid !~ /^\d+$/ || $pid < 2;
    if ( kill 0, -$pid ) {
        kill 'TERM', -$pid;
        for ( 1 .. 50 ) {
            last if !kill 0, -$pid;
            sleep 0.01;
        }
        kill 'KILL', -$pid if kill 0, -$pid;
    }
    # Job control survivors stand outside the group, inside the
    # launcher session (issue 552).
    return _teardown_command_session($pid);
}

# _session_pids($sid)
# The processes still standing in one POSIX session. Job control
# (set -m) puts a background job in its own process group inside
# the launcher session, where a group teardown cannot reach it;
# the session is the launcher's own, so its members are exactly
# the command's survivors and no bystander outside it can match.
# Membership is judged by getsid(2) through the native layer:
# Darwin ps reports a masked session pointer, never the numeric
# id (proof 1037). The pid list comes from procfs where it stands
# and ps elsewhere.
# Input: session id integer.
# Output: list of member pids, the caller never included.
sub _session_pids {
    my ($sid) = @_;
    local $?;    # the ps backticks must not leak a status
    require Developer::Dashboard::GoRoutine;
    my @pids;
    if ( -d '/proc' ) {
        @pids = map { m{/proc/(\d+)\z} ? $1 : () } glob('/proc/[0-9]*');
    }
    else {
        my $table = `ps -axo pid= 2>/dev/null`;
        @pids = ( defined $table ? $table : '' ) =~ /(\d+)/g;
    }
    # Zombies are excluded: a killed member awaiting its
    # parent's reap holds the session id but no life, and
    # counting it would burn the whole bounded census.
    return grep {
        $_ > 1 && $_ != $$
          && Developer::Dashboard::GoRoutine::process_session($_) == $sid
          && do {
            my $row = Developer::Dashboard::GoRoutine::process_row($_);
            !$row || ( $row->{state} || '' ) ne 'Z';
          }
    } @pids;
}

# _own_session()
# The caller's own session id through the native getsid.
# Input: none.
# Output: session id integer, or 0 where it cannot be read.
sub _own_session {
    require Developer::Dashboard::GoRoutine;
    return Developer::Dashboard::GoRoutine::process_session($$);
}

# _teardown_command_session($pid)
# Ends the survivors of a command's own session after its group
# teardown: TERM to each member, a bounded poll, then KILL where
# any still stand. Refused whole where the session is the caller's
# own, so a launcher that failed to setsid can never turn this on
# the supervisor or its bystanders. A descendant that deliberately
# setsid'd into a new session is the named limit.
# Input: direct command child pid integer, or undef.
# Output: true value.
sub _teardown_command_session {
    my ($pid) = @_;
    return 1 if !defined $pid || $pid !~ /^\d+$/ || $pid < 2;
    return 1 if $pid == _own_session();
    # The census refreshes each round: a replacement started
    # from a TERM handler stands in the same session and must
    # not outlive the snapshot that ended its parent.
    for ( 1 .. 5 ) {
        my @members = _session_pids($pid);
        return 1 if !@members;
        kill 'TERM', @members;
        my $before = @members;
        for ( 1 .. 50 ) {
            @members = grep { kill 0, $_ } @members;
            last if !@members;
            sleep 0.01;
        }
        # Nothing moved: the standing members resist TERM, and
        # further TERM rounds only delay the KILL.
        last if @members == $before;
    }
    # Post-KILL the census stands until the session is empty,
    # bounded: a member can start one last replacement between
    # the snapshot and its KILL, and the teardown is not done
    # while the session still holds anyone.
    for ( 1 .. 40 ) {
        my @standing = _session_pids($pid);
        return 1 if !@standing;
        kill 'KILL', @standing;
        sleep 0.05;
    }
    return 1;
}

# capped_output($text)
# The one cap discipline, for callers whose own capture stands outside
# run_command (the collector code mode): see _capped_output.
# Input: captured stream string or undef.
# Output: the string to keep.
sub capped_output { return _capped_output( $_[0] ) }

# _capped_output($text)
# Keeps one stream to 1,000,000 bytes: head and tail with the middle
# elided behind a named marker carrying the true byte count, never a
# silent cut and never a token slice. The budget is bytes, not
# characters: a caller whose handles carry an encoding layer gets
# decoded text back from the capture, where a character count would
# under-read a multibyte stream and let it past the cap. Decoded text
# is measured and cut in UTF-8 bytes, the cuts moved to character
# boundaries so no sequence is split, and returned decoded. Output
# under the cap, and undef, stand byte exact.
# Input: captured stream string or undef.
# Output: the string to keep.
sub _capped_output {
    my ($text) = @_;
    return $text if !defined $text;
    my $decoded = utf8::is_utf8($text);
    my $bytes   = $decoded ? Encode::encode( 'UTF-8', $text ) : $text;
    return $text if length($bytes) <= 1_000_000;
    my $total  = length($bytes);
    my $marker = "\n[... elided: $total bytes of output in total, middle removed ...]\n";
    my $kept   = 1_000_000 - length($marker);
    my $head   = int( $kept / 2 );
    my $tail   = $total - ( $kept - $head );
    if ($decoded) {
        $head-- while $head > 0 && ( ord( substr( $bytes, $head, 1 ) ) & 0xC0 ) == 0x80;
        $tail++ while $tail < $total && ( ord( substr( $bytes, $tail, 1 ) ) & 0xC0 ) == 0x80;
    }
    my $capped = substr( $bytes, 0, $head ) . $marker . substr( $bytes, $tail );
    return $decoded ? Encode::decode( 'UTF-8', $capped ) : $capped;
}

# _windows_perl_inline_command($command)
# Rewrites a Windows perl -e invocation into a temp .pl file invocation, so
# the script survives the PowerShell -Command quoting that mangles nested
# double quotes. Only the exact <perl> [-flags] -e "<code>" shape is
# rewritten; anything else passes through untouched (undef).
# Input: shell command string.
# Output: { command => ..., file => ... } hash ref, or undef.
sub _windows_perl_inline_command {
    my ($command) = @_;
    return if !defined $command;
    return if $command !~ /\A\s*(\S*perl(?:\.exe)?)\s+((?:-\S+\s+)*)-e\s+"(.*)"\s*\z/s;
    my ( $perl, $flags, $code ) = ( $1, $2, $3 );
    $flags =~ s/\s+\z//;
    my ( $fh, $file ) = tempfile( 'dashboard-perl-inline-XXXXXX', SUFFIX => '.pl', TMPDIR => 1, UNLINK => 0 );
    print {$fh} $code or die "Unable to write $file: $!";
    close $fh or die "Unable to close $file: $!";
    my $rewritten = join ' ', grep { $_ ne '' } ( $perl, $flags, $file );
    return { command => $rewritten, file => $file };
}

# _windows_posix_script_file($command)
# Issue 494's out-of-band delivery for the POSIX route: writes
# the command byte for byte to a temp script file and returns
# its path, so the spawn argv carries (shell, path) and no
# fragment of the command crosses the Windows argv-joining
# boundary, whose reconstruction by the shell's runtime damaged
# the raw text on proof 928. The caller unlinks the file once
# the run returns, on the perl-inline temp file's lifecycle.
# Input: shell command string.
# Output: the script file's path.
sub _windows_posix_script_file {
    my ($command) = @_;
    die "Unable to write the POSIX command script: no command given"
      if !defined $command;
    my ( $fh, $file ) = tempfile( 'dashboard-posix-command-XXXXXX', SUFFIX => '.sh', TMPDIR => 1, UNLINK => 0 );
    my $written = eval {
        binmode $fh or die "Unable to set binmode on $file: $!";
        print {$fh} $command or die "Unable to write $file: $!";
        close $fh or die "Unable to close $file: $!";
        1;
    };
    if ( !$written ) {
        my $error = $@;
        # Close before unlinking: on Windows an open file
        # cannot be unlinked, so the order is the correction.
        close $fh;
        unlink $file;
        die $error;
    }
    return $file;
}

# _windows_posix_shell_locations()
# The well-known Git-for-Windows install locations a POSIX-capable
# shell can be present at without standing on the run's PATH: the
# box's own C:\Git first, then the standard 64-bit and 32-bit
# Program Files installs. Each directory is probed joined with the
# program name (sh.exe, bash.exe its twin) through File::Spec, so
# the join follows the running platform as the rest of the
# codebase's path code does.
# Input: none.
# Output: candidate directory list.
sub _windows_posix_shell_locations {
    return (
        'C:\Git\usr\bin',
        'C:\Program Files\Git\usr\bin',
        'C:\Program Files (x86)\Git\usr\bin',
    );
}

# _windows_posix_shell()
# Issue 494's presence resolution, consulted by run_command's
# Windows branch before the PowerShell construction. A
# POSIX-capable shell is present when one resolves through the
# run's PATH - the PATH in force when run_command is called - or
# stands at one of the well-known locations. The rerouting is
# total: a shell found here takes every command-mode run on that
# machine. Where neither shape finds a shell, undef leaves
# today's PowerShell route and its honest failure unchanged.
# Input: none.
# Output: the resolved shell path, or undef.
sub _windows_posix_shell {
    my $resolved;
    # On Windows only a runnable image can be selected: an
    # extensionless file named sh is not launchable there, and
    # the bare name stands first in the candidate order, so the
    # PATH shape probes the .exe images and moves to the next
    # candidate when a match is not one - falling through to
    # the ruled locations, and to no shell at all, when the
    # PATH offers nothing runnable. The candidate semantics
    # follow the platform name, as Platform's own path code
    # records, so this branch reads Platform::is_windows
    # directly rather than the run branch's dispatch.
    if ( Developer::Dashboard::Platform::is_windows() ) {
        my $sep = $Config{path_sep} || ';';
        DIR: for my $dir ( split( /\Q$sep\E/, $ENV{PATH} // '' ) ) {
            # A Windows PATH entry may carry its directory in
            # double quotes, and File::Spec::Win32::path - the
            # list Platform::command_in_path walks - removes
            # those quotes before any directory is probed. This
            # walk splits PATH itself, so it owes the same
            # normalization, and it owes it before the launcher
            # exclusions below, so a quoted System32 is still
            # recognised as the launcher class. No implicit dot:
            # an entry that is empty, or empty once unquoted, is
            # passed over, never read as the current directory.
            $dir =~ s/"//g;
            next if $dir eq '';
            # The WSL launcher is not a candidate: the bash.exe
            # standing in a Windows system directory - System32,
            # or SysWOW64 for the 32-bit launcher - opens a
            # different environment and cannot read the
            # Windows-format script path the run delivers, so a
            # PATH whose only shell image is a launcher's does
            # not end discovery - the ruled locations behind it
            # are still reached.
            my @parts = grep { $_ ne '' } File::Spec->splitdir($dir);
            next DIR
              if @parts
              && ( lc( $parts[-1] ) eq 'system32'
                || lc( $parts[-1] ) eq 'syswow64' );
            for my $program ( 'sh.exe', 'bash.exe' ) {
                my $candidate = File::Spec->catfile( $dir, $program );
                if ( -f $candidate ) { $resolved = $candidate; last DIR; }
            }
        }
    }
    else {
        for my $name ( 'sh', 'bash' ) {
            my $found = command_in_path($name);
            if ( defined $found && $found ne '' ) { $resolved = $found; last; }
        }
    }
    if ( !defined $resolved ) {
        for my $dir ( _windows_posix_shell_locations() ) {
            for my $program ( 'sh.exe', 'bash.exe' ) {
                my $candidate = File::Spec->catfile( $dir, $program );
                if ( -f $candidate ) { $resolved = $candidate; last; }
            }
            last if defined $resolved;
        }
    }
    return if !defined $resolved;
    # The run changes into the job's directory before it spawns,
    # so a shell discovered through a relative PATH entry would
    # resolve a second time, against the wrong directory - a
    # namesake planted there is what would run. Make the path
    # absolute here, against the directory discovery ran in,
    # so the shell that was discovered is the shell that runs.
    return File::Spec->rel2abs($resolved);
}

# _windows_powershell_argv($command)
# Builds the Windows PowerShell argv for one collector command so double
# quotes survive BOTH Windows quoting layers, each proven by a micro-repro
# (t/05 1079, Jenkins builds #59/#61):
#   (1) The -Command handoff: Perl list-form system() does not escape
#       embedded quotes when it joins argv into powershell.exe's command
#       line, so the child's argv parser strips them before PowerShell
#       parses the script - a cmdlet (Write-Output) lost them too, which
#       rules out the native boundary as the only layer. Base64
#       -EncodedCommand defeats this: the argument carries no quotes or
#       spaces, so nothing can be mangled in transit.
#   (2) PowerShell 5.1 native forwarding: even with the script delivered
#       intact (base64, or read from a .ps1 file), PowerShell strips
#       embedded quotes when it builds a native executable's command line.
#       Escaping " as \" inside single-quoted strings defeats this: the
#       backslash survives PowerShell's literal single-quote parsing and
#       the child's argv parser turns \" back into ". Proven end to end
#       by micro v5 probe 2 (build #61): printf '{"a":123}' comes back
#       intact. pwsh is NOT installed on the Windows node, so the
#       PowerShell 7 native-argument fix is not an option here.
#   (3) Exit-code propagation: powershell.exe does NOT return a native
#       command's exit code as its own process exit code - a native command
#       exiting 2 leaves powershell.exe exiting 1 (probe526 cases A/B on
#       win-ts, Jenkins build #161: run_once reported 1 for a command
#       exiting 2). $LASTEXITCODE inside the script IS the real code
#       (probe526 case C), so the script exits with it explicitly. A
#       script ending in its own `exit N` never reaches the appended
#       statement, and a cmdlet-only script sees $LASTEXITCODE 0, so
#       neither case changes (probe526b G1/G2). A script ending in a cmdlet
#       after a failed native command now reports the failure instead of 0
#       (probe526b G6) - the correct outcome for a collector.
#   (4) Progress stream: a fresh PowerShell process emits a 'Preparing
#       modules for first use.' progress record, serialised as CLIXML to
#       stderr, which lands in the collector log and adds two lines to
#       every record - breaking the 4-line record shape the log --tail
#       counts rely on (t/1004 test 12, Jenkins builds #171/#172, R118).
#       $ProgressPreference='SilentlyContinue' as the first statement
#       suppresses the progress stream, so stderr stays clean.
# The escaping is deliberately limited to single-quoted strings: a " there
# is data, never PowerShell syntax, so \" cannot change what the script
# means - while a " in a double-quoted region IS syntax and is left alone.
# Input: shell command string.
# Output: PowerShell argv list.
sub _windows_powershell_argv {
    my ($command) = @_;
    my $escaped = _escape_windows_powershell_single_quotes($command);
    $escaped = q{$ProgressPreference='SilentlyContinue'; } . $escaped;
    $escaped .= '; exit $LASTEXITCODE';
    my $encoded = encode_base64( encode( 'UTF-16LE', $escaped ), '' );
    return ( 'powershell', '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
        '-EncodedCommand', $encoded );
}

# _escape_windows_powershell_single_quotes($command)
# Escapes double quotes inside single-quoted PowerShell strings as \",
# so they survive PowerShell 5.1's native-argument forwarding (see
# _windows_powershell_argv). Single-quoted strings are literal in
# PowerShell - no interpolation - so the backslash reaches the native
# command line unchanged, where the child's argv parser restores the
# quote. Double-quoted regions are left alone, and '' (PowerShell's
# escaped quote inside a single-quoted string) passes through unchanged.
# An unbalanced single quote (an apostrophe in a bareword) treats the
# rest of the command as single-quoted; such a command is already broken
# in PowerShell, and escaping its later quotes changes nothing it could
# have done.
# Input: shell command string (undef or empty passes through unchanged).
# Output: command string with " escaped as \" inside single quotes only.
sub _escape_windows_powershell_single_quotes {
    my ($command) = @_;
    return $command if !defined $command || $command eq '';
    my $out       = '';
    my $in_single = 0;
    my $i         = 0;
    my $len       = length $command;
    while ( $i < $len ) {
        my $ch = substr( $command, $i, 1 );
        if ($in_single) {
            if ( $ch eq q{'} ) {
                if ( substr( $command, $i + 1, 1 ) eq q{'} ) {
                    $out .= q{''};
                    $i += 2;
                    next;
                }
                $in_single = 0;
                $out .= $ch;
                $i++;
                next;
            }
            if ( $ch eq q{"} ) {
                $out .= q{\\"};
                $i++;
                next;
            }
            $out .= $ch;
            $i++;
            next;
        }
        $in_single = 1 if $ch eq q{'};
        $out .= $ch;
        $i++;
    }
    return $out;
}

# await_windows_command($pidfile, $timeout_ms, @command_argv)
# Runs one collector command on native Windows without ever blocking inside
# system(). Windows dispatches Perl's alarm emulation only at operation
# boundaries, so the SIGALRM timeout that guards the POSIX path never interrupts
# a synchronous system() and a hung command outlives its timeout. The command
# shell is therefore spawned asynchronously, published through the same pid file
# the POSIX launcher writes for itself, so signal forwarding keeps one source
# of truth, and polled against a deadline. Expiry terminates the whole command
# subtree.
# Input: pid-file path, timeout in milliseconds, and the shell command argv.
# Output: list of the collector exit code and the timed-out flag.
sub await_windows_command {
    my ( $pidfile, $timeout_ms, @argv ) = @_;

    # DD-597: waitpid below reads $? into this sub's own return value, but
    # without this guard the raw $? from that reap stays set in the caller's
    # process after this sub returns.
    local $?;
    my $pid = spawn_windows_command(@argv);
    die "Unable to spawn collector command '$argv[0]': $!\n" if $pid < 1;
    record_command_pid( $pidfile, $pid );

    my $deadline = time() + ( $timeout_ms / 1000 );
    while (1) {
        my $reaped = waitpid( $pid, 1 );
        die "Unable to wait for collector command process $pid: $!\n" if $reaped < 0;
        return ( exit_code_from_status($?), 0 ) if $reaped > 0;
        if ( time() >= $deadline ) {
            terminate_command_process($pid);
            return ( 124, 1 );
        }
        sleep 0.02;
    }
}

# spawn_windows_command(@command_argv)
# Starts one collector command shell with the asynchronous form of system(),
# which returns the new process designator immediately instead of waiting for
# the command to exit. The command inherits the caller's already-redirected
# stdout and stderr, so its output is still captured.
# Input: shell command argv list.
# Output: process designator integer, or a value below one when the spawn fails.
sub spawn_windows_command {
    my (@argv) = @_;
    my $spawned = system 1, @argv;
    return 0 + $spawned;
}

# record_command_pid($pidfile, $pid)
# Publishes an asynchronously spawned command pid through the same pid-file
# contract the POSIX launcher writes for itself, so signal forwarding and
# subtree termination read one source of truth on every platform.
# Input: pid-file path and process id integer.
# Output: true value.
sub record_command_pid {
    my ( $pidfile, $pid ) = @_;
    open my $fh, '>', $pidfile or die "Unable to write collector command pid file $pidfile: $!";
    print {$fh} $pid;
    CORE::close($fh)
      or die "Unable to close collector command pid file $pidfile: $!";
    return 1;
}

# command_launcher_argv($pidfile, @command_argv)
# Builds a small uninstrumented Perl launcher that records its pid before
# becoming the collector command. This preserves system()'s fast native spawn
# path under Devel::Cover while making the command subtree addressable.
# Input: pid-file path followed by the shell command argv.
# Output: launcher argv list.
sub command_launcher_argv {
    my ( $pidfile, @argv ) = @_;
    my $launcher = <<'PERL';
use strict;
use warnings;
use POSIX ();
my $pidfile = shift @ARGV;
open my $pid_fh, '>', $pidfile or die "Unable to write collector command pid file $pidfile: $!";
print {$pid_fh} $$;
close $pid_fh or die "Unable to close collector command pid file $pidfile: $!";
POSIX::setsid() if $^O ne 'MSWin32';
exec { $ARGV[0] } @ARGV or die "Unable to exec collector command: $!";
PERL
    return ( $^X, '-e', $launcher, $pidfile, @argv );
}

# command_pid_from_file($pidfile)
# Reads and validates the direct command pid recorded by the launcher.
# Input: pid-file path.
# Output: positive pid integer or undef.
sub command_pid_from_file {
    my ($pidfile) = @_;
    return if !defined $pidfile || $pidfile eq '' || !-f $pidfile;
    open my $fh, '<', $pidfile or return;
    my $pid = <$fh>;
    close $fh;
    return if !defined $pid || $pid !~ /^(\d+)$/ || $pid < 1;
    return 0 + $pid;
}

# await_command_pid($pidfile)
# Waits briefly for the native-spawned launcher to record its pid. This closes
# the startup race where an immediate timeout or stop signal could otherwise
# arrive before the command subtree became addressable.
# Input: pid-file path.
# Output: positive pid integer or undef after a bounded wait.
sub await_command_pid {
    my ($pidfile) = @_;
    for ( 1 .. 100 ) {
        my $pid = command_pid_from_file($pidfile);
        return $pid if defined $pid;
        sleep 0.01;
    }
    return;
}

# forward_command_signal($pidfile, $signal, $number, @more_files)
# Cleans up an executing command subtree before preserving the signal semantics
# of the CollectorRunner process that received the external stop request.
# Input: command pid-file path, signal name, and numeric POSIX signal value.
# Output: never returns.
sub forward_command_signal {
    my ( $pidfile, $signal, $number, @more_files ) = @_;
    # Issue 552: a stop stays a stop. The run's timeout alarm is
    # disarmed before the teardown, so an alarm landing inside a
    # resistant descendant's cleanup can never swallow the stop
    # into a timeout 124.
    alarm(0);
    $SIG{ALRM} = 'IGNORE';
    terminate_command_process( await_command_pid($pidfile) );
    unlink $pidfile if defined $pidfile && $pidfile ne '';
    # The stop path takes the run's own temp files with it -
    # the POSIX script, and the perl-inline file on the
    # PowerShell route - not only the pid file: a stopped run
    # leaves nothing of its run behind.
    for my $file (@more_files) {
        unlink $file if defined $file && $file ne '';
    }
    if ( !is_windows() ) {
        $SIG{$signal} = 'DEFAULT';
        kill $signal, $$;
    }
    CORE::exit( 128 + $number );
}

# terminate_command_process($pid)
# Terminates and reaps one owned command process plus every descendant. POSIX
# commands are isolated session leaders, while Windows uses taskkill's tree mode.
# Input: direct command child pid integer.
# Output: true value after bounded TERM/KILL cleanup.
sub terminate_command_process {
    my ($pid) = @_;
    local $?;    # DD-1019: guard $? so this sub's own waitpid/system calls never leak a mutated exit status to whatever runs in the caller after it returns.
    return 1 if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;

    if ( is_windows() ) {
        capture { system 'taskkill', '/PID', $pid, '/T', '/F' };
        # taskkill reports SUCCESS once termination is issued, and
        # Perl's waitpid cannot reap a CreateProcess child on
        # Windows (a later WNOHANG waitpid still returns the dead
        # pid), so neither of those leaves the child gone. The
        # spawn registry keeps one process handle open per child
        # until it is collected, and that handle is what makes kill 0
        # report a dead child alive - so poll the registry until the
        # child is collected, or the caller still sees it afterwards.
        # The poll exists only to collect that kept handle: a pid the
        # registry never saw has no handle to collect, so the poll
        # can never succeed for it and would only burn its whole
        # bound (t/122: 5s timeout + 5s poll = 10.067s against < 10,
        # for a command spawn_windows_command starts with system()
        # and therefore never registers, and for every POSIX
        # simulation where the registry stays empty by design).
        # Only poll when the child is registry-tracked.
        require Developer::Dashboard::GoRoutine;
        if ( Developer::Dashboard::GoRoutine::is_spawn_child($pid) ) {
            for ( 1 .. 500 ) {
                last if Developer::Dashboard::GoRoutine::reap_child($pid);
                sleep 0.01;
            }
        }
        waitpid( $pid, 0 );
        return 1;
    }

    kill 'TERM', -$pid;
    kill 'TERM', $pid;
    my $reaped = 0;
    for ( 1 .. 20 ) {
        my $waited = waitpid( $pid, 1 );
        if ( $waited == $pid || $waited == -1 ) {
            $reaped = 1;
            last;
        }
        sleep 0.01;
    }
    kill 'KILL', -$pid;
    kill 'KILL', $pid if !$reaped;
    waitpid( $pid, 0 ) if !$reaped;
    return _teardown_command_session($pid);
}

# exit_code_from_status($status)
# Converts a raw child wait status into a collector exit code that stays
# non-zero when the command was terminated by a signal, so a crashed or killed
# run is never mistaken for a successful (exit 0) run.
# Input: raw $? style wait status integer (or undef).
# Output: non-negative exit code integer.
sub exit_code_from_status {
    my ($status) = @_;
    $status = 0 if !defined $status;
    my $signal = $status & 127;
    return 128 + $signal if $signal;
    return $status >> 8;
}

1;

__END__

=head1 NAME

Developer::Dashboard::CommandRunner - spawn, poll, signal, and terminate a
collector-owned external command process

=head1 SYNOPSIS

  my ( $stdout, $stderr, $exit, $timed_out ) =
    Developer::Dashboard::CommandRunner::run_command(
      source     => 'echo hi',
      cwd        => $dir,
      env        => \%env,
      timeout_ms => 5000,
    );

=head1 DESCRIPTION

Plain functions, no object and no exports: call them fully qualified.
C<run_command> is the whole spawn, capture, timeout and cleanup flow for one
collector-owned shell command. The rest are its building blocks, public because
the collector runner's signal forwarders call them directly and because the
pid-file contract between the launcher, the timeout and the signal handler is
only testable at that grain. A command that outlives its timeout, or whose
owner is stopped, loses its whole subtree on both POSIX and Windows, and a
signal death never reads as a successful exit.

=head1 FUNCTIONS

=head2 await_windows_command

Takes a pid-file path, a timeout in milliseconds and the shell command argument
list. Native Windows only: Perl's alarm emulation is dispatched only at
operation boundaries there, so the timeout that guards the POSIX path never
interrupts a synchronous C<system> and a hung command would outlive it. The
shell is therefore spawned asynchronously, published through the same pid file
the POSIX launcher writes for itself so signal forwarding keeps one source of
truth, and polled against a deadline; expiry terminates the whole subtree. A
spawn or wait failure dies. Returns the exit code and the timed-out flag, the
code being C<124> on expiry.

  my ( $exit, $timed_out ) =
    Developer::Dashboard::CommandRunner::await_windows_command(
        $pidfile, 5000, @shell_argv );   # native Windows only

=head2 spawn_windows_command

Takes the shell command argument list and starts it with the asynchronous form
of C<system>, which returns the new process designator at once instead of
waiting. The command inherits the caller's already-redirected stdout and
stderr, so its output is still captured. Returns that designator, or a value
below one when the spawn fails.

  my $designator =
    Developer::Dashboard::CommandRunner::spawn_windows_command(@shell_argv);

=head2 record_command_pid

Takes a pid-file path and a process id and publishes the id through the same
pid-file contract the POSIX launcher writes for itself, so signal forwarding
and subtree termination read one source of truth on every platform. A write or
close failure dies. Returns true.

  Developer::Dashboard::CommandRunner::record_command_pid( $pidfile, $pid );

=head2 command_launcher_argv

Takes a pid-file path and the shell command argument list, and returns the
argument list of a small uninstrumented Perl launcher that records its own pid
in that file before execing the command. That keeps the native spawn path fast
under coverage while making the command subtree addressable. Nothing is run.

  my @argv = Developer::Dashboard::CommandRunner::command_launcher_argv(
      $pidfile, @command_argv );

=head2 command_pid_from_file

Takes a pid-file path and returns the positive pid recorded there, or undef
when the path is empty, the file is absent or unreadable, or its content is not
a positive integer.

  my $pid = Developer::Dashboard::CommandRunner::command_pid_from_file($pidfile);
  # undef when nothing usable is recorded

=head2 await_command_pid

Takes a pid-file path and waits briefly, in bounded steps, for the
native-spawned launcher to record its pid, closing the startup race where an
immediate timeout or stop signal could arrive before the subtree became
addressable. Returns the pid, or undef when the bound runs out.

  my $pid = Developer::Dashboard::CommandRunner::await_command_pid($pidfile);

=head2 forward_command_signal

Takes a command pid-file path, a signal name, its numeric POSIX value and any
further temporary files the run owns. It terminates the command subtree,
removes the pid file and those temporary files, then preserves the signal
semantics of the process that received the external stop request by re-raising
the signal on itself, exiting with 128 plus the signal number if that returns.
It never returns to its caller.

  # In a signal handler only: this ends the command subtree, removes
  # the files, and then ends this process with the same signal.
  Developer::Dashboard::CommandRunner::forward_command_signal(
      $pidfile, 'TERM', 15, @temp_files );

=head2 exit_code_from_status

Takes a raw C<$?>-style wait status, or undef, and returns a non-negative exit
code: 128 plus the signal number when the command was killed by a signal, so a
crashed or killed run is never mistaken for a successful one, otherwise the
child's own exit code.

  my $code = Developer::Dashboard::CommandRunner::exit_code_from_status($?);

=head2 run_command

  my ( $stdout, $stderr, $exit_code, $timed_out ) =
    Developer::Dashboard::CommandRunner::run_command(
      source => $command, cwd => $dir, env => \%env, timeout_ms => $ms );

Runs one shell command string and captures it. Source is the command, cwd
the directory to run in, env an optional hash reference of extra environment
values, and timeout_ms the bound, 30000 by default. The dashboard child
environment is layered in, PERL5OPT and HARNESS_PERL_SWITCHES are removed,
and the caller's working directory and $? are restored whatever happens. On
Windows a resolved POSIX shell takes the command as written, through a
temporary script file; otherwise PowerShell runs it, an inline perl -e going
through a temporary file so its quoting survives. Returns STDOUT, STDERR,
the exit code and a timed-out flag: a timeout terminates the process tree
and reports 124 on the POSIX route, and a Windows command PowerShell could
not resolve reports 255 rather than the 0 its plumbing produced. A cwd that
cannot be entered or restored dies, after the run's temporary files are
removed.

=head2 terminate_command_process

  Developer::Dashboard::CommandRunner::terminate_command_process($pid);

Takes a process id and ends that process and its tree, returning 1. An
undefined, non-numeric or non-positive pid is a no-op that also returns 1.
On POSIX it sends TERM to the process group and the process, waits briefly,
then KILLs what is left and reaps it. On Windows it runs taskkill over the
tree and, for a child the spawn registry tracks, polls until that child is
collected. The caller's $? is left as it was.

=head1 PURPOSE

Runs one shell command as an owned child process with captured stdout/
stderr, a bounded timeout, and complete subtree cleanup on POSIX and
Windows, and provides the pid-file/signal-forwarding contract that keeps
that cleanup reachable from a signal handler.

=head1 WHY IT EXISTS

Extracted from lib/Developer/Dashboard/CollectorRunner.pm (DD-947, itself
part of DD-641's oversized-module finding): this cluster of ten functions
was confirmed to have zero dependency on CollectorRunner's own instance
state before the move, making it a safe, cohesive, low-coupling piece to
give its own module rather than leaving it inside an already 1963-line
file. CollectorRunner.pm keeps thin one-line forwarder methods at every
original call site, so nothing outside this module changed.

=head1 WHEN TO USE

Use this module directly (as plain function calls, no object) whenever
spawning an owned, timeout-bounded external command with reliable subtree
cleanup is needed - not only from CollectorRunner.

=head1 HOW TO USE

Call C<run_command(source =E<gt> $shell_cmd, cwd =E<gt> $dir, env =E<gt>
\%env, timeout_ms =E<gt> $ms)> for the whole spawn-capture-timeout-cleanup
flow. Every POSIX ending tears the command's own process group down,
normal included, so no descendant is orphaned; kept output is capped
at 1,000,000 bytes per stream, head and tail behind an elided marker
carrying the true byte count, with the complete stdout on its own
C<complete_stdout_ref> channel where a JSON template must judge the
whole document; and the timeout is millisecond true,
never rounded up to whole seconds (issue 552). The other nine
functions are its own internal building blocks,
exposed individually because CollectorRunner's forwarders and this
module's own test suite call them directly too.

=head1 WHAT USES IT

lib/Developer/Dashboard/CollectorRunner.pm's forwarder methods, and
t/199-commandrunner-coverage.t.

C<capped_output($text)> is the shared output cap for a caller whose
capture stands outside C<run_command>: 1,000,000 bytes per stream,
head and tail behind an elided marker carrying the true byte count,
decoded text measured in UTF-8 bytes and cut at character
boundaries, output under the cap byte exact.

=head1 EXAMPLES

Example 1:

  my ( $stdout, $stderr, $exit, $timed_out ) = Developer::Dashboard::CommandRunner::run_command(
      source     => 'echo hi',
      cwd        => '/tmp',
      env        => {},
      timeout_ms => 5000,
  );

Example 2:

  Developer::Dashboard::CommandRunner::terminate_command_process($pid);

=cut
