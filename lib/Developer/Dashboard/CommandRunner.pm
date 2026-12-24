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
use Developer::Dashboard::ProcessSupervision qw(_bounded_system _powershell_command _taskkill_command);

# Issue 479: sessions this process has proven its own, by
# session id. An entry stands only between the moment of proof
# and its teardown - never for the life of the process, or a
# number reissued long after would inherit the proof. Proof is
# one of two captures: the launcher's pidfile record carrying
# the one-run nonce this process generated before the spawn
# (clean ending, leader already reaped), or the root standing
# as this process's own unreaped child and its own session
# leader (terminate, captured before anything is signalled).
# A bare session number is in neither, so it proves nobody.
my %PROVEN_SESSION;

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
        # Issue 479: the one-run session proof. The launcher
        # deletes it from its environment before the exec, so
        # the command itself never sees it, and writes it into
        # the private pidfile beside its pid only after setsid
        # stood. That record is what still proves the session
        # ours after system() has reaped the leader.
        my $session_nonce = _session_nonce();
        local $ENV{DD_COMMAND_SESSION_PROOF} = $session_nonce;
        local $SIG{ALRM} = sub { die "__COLLECTOR_TIMEOUT__\n" };
        # Issue 552: a sub-second timeout means what it says.
        # The whole-second alarm rounded 100 ms up to 1.01 s.
        # The fractional seconds travel through the proven
        # seam (issue 479), which picks the platform route.
        _signal_proven( 'ALRM', $$,
            { kind => 'self', seconds => $timeout_ms / 1000 } );
        my $ok = eval {
            system { $launcher[0] } @launcher;
            return exit_code_from_status($?);
        };
        if ($@) {
            die $@ if $@ !~ /__COLLECTOR_TIMEOUT__/;
            $timed_out = 1;
            _signal_proven( 'ALRM', $$, { kind => 'self', seconds => 0 } );
            my $command_pid = await_command_pid($pidfile);
            warn "d2 command: timed-out command never published a "
              . "pid, so its cleanup is unproven\n"
              if !defined $command_pid;
            warn "d2 command: timed-out command pid $command_pid "
              . "cleanup left a survivor or an unproven subtree\n"
              if defined $command_pid
              && !terminate_command_process($command_pid);
            return 124;
        }
        _signal_proven( 'ALRM', $$, { kind => 'self', seconds => 0 } );
        # Issue 552: every ending tears the command session
        # down, normal included. A collector runs on a
        # cadence, so a descendant orphaned on a clean exit
        # accumulates tick by tick. The launcher setsid'd, so
        # the session is the command's own; a setsid escapee
        # is the named limit. Every send is exact-pid through
        # _signal_proven's session kind (issue 479).
        _teardown_command_group(
            _proven_session_from_pidfile( $pidfile, $session_nonce ) );
        return $ok;
            };
            1;
        };
        $capture_error = $@;
        1;
    };
    my $prepare_error = $prepared ? undef : $@;
    _signal_proven( 'ALRM', $$, { kind => 'self', seconds => 0 } );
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
# Ends whatever still stands in a finished POSIX command's own
# session. The launcher setsid'd, so its process group and any
# job-control groups (set -m) all stand inside that one session;
# a group signal would reach members no census named, so there
# is none here (issue 479): the session is censused and each
# member is signalled by exact pid through _signal_proven's
# session kind. An empty session costs one census and no delay.
# The session id cannot be reissued while the session stands,
# and membership is re-judged live inside the seam, so a signal
# cannot reach a foreign process. A descendant that
# deliberately setsid'd into a new session is the named limit.
# Input: direct command child pid integer, or undef.
# Output: 1 where the session is empty, 0 where survivors stand
# past the bound.
sub _teardown_command_group {
    my ($pid) = @_;
    return 1 if !defined $pid || $pid !~ /^\d+$/ || $pid < 2;
    return _teardown_command_session($pid);
}

# _session_nonce()
# One run's unguessable session proof, 32 hex characters.
# Input: none. Output: hex string.
sub _session_nonce {
    my $bytes = '';
    if ( open my $fh, '<:raw', '/dev/urandom' ) {
        my $read = sysread( $fh, $bytes, 16 );
        close $fh;
        $bytes = '' if !defined $read || $read != 16;
    }
    $bytes = pack( 'V4', $$, int( time() * 1000 ), int( rand(2**31) ),
        int( rand(2**31) ) )
      if $bytes eq '';
    return unpack( 'H*', $bytes );
}

# _proven_session_from_pidfile($pidfile, $nonce)
# Issue 479: binds a finished run's session to this process.
# The pidfile is this run's private tempfile and the record
# must carry the exact nonce generated before the spawn, which
# only the launcher ever held; the launcher wrote it after
# setsid stood, so the number was a session of ours. The leader
# was reaped by the run itself, so a live process holding that
# number now is a reissue and the session is refused whole.
# While any original member stands the id cannot be reissued,
# so members censused under a bound, leaderless session are
# the command's own. Named limit: a session that emptied, was
# reissued, and lost its new leader again, all inside the
# moments between the reap and this read, reads as ours; pid
# reissue needs a full wrap, and no road here widens that
# window past one file read.
# Input: pid-file path, this run's nonce.
# Output: proven session id, or undef.
sub _proven_session_from_pidfile {
    my ( $pidfile, $nonce ) = @_;
    return if !defined $nonce || $nonce !~ /\A[0-9a-f]{32}\z/;
    return if !defined $pidfile || $pidfile eq '' || !-f $pidfile;
    open my $fh, '<', $pidfile or return;
    my $record = <$fh>;
    close $fh;
    return
      if !defined $record
      || $record !~ /\A(\d+) \Q$nonce\E\s*\z/
      || $1 < 2;
    my $sid = 0 + $1;
    return if kill 0, $sid;
    $PROVEN_SESSION{$sid} = 1;
    return $sid;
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
# Output: list of member pids, the caller never included, or
# one undef where the census itself could not be read -
# unknown, never an empty session. Issue 618: this answers
# a command teardown, not only a stop, so the refusal is
# unconditional, no stop deadline needed; a hung ps ended
# at its bound, or a ps that failed outright, names nobody
# and proves nobody gone. Every caller judges the undef an
# unclean verdict, and no census loop retries a hung ps.
sub _session_pids {
    my ($sid) = @_;
    local $?;    # the ps backticks must not leak a status
    require Developer::Dashboard::GoRoutine;
    my @pids;
    if ( -d '/proc' ) {
        @pids = map { m{/proc/(\d+)\z} ? $1 : () } glob('/proc/[0-9]*');
    }
    else {
        my ( $table, undef, $exit_code ) = capture {
            _bounded_system 'ps', '-axo', 'pid=';
            return $? >> 8;
        };
        if ( !defined $exit_code || $exit_code != 0 ) {
            warn "d2 command: session census scan timed out or "
              . "failed; who stands in session $sid is unknown, "
              . "refusing to report the teardown clean\n";
            return (undef);
        }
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
# Output: 1 where the session is empty, 0 where survivors
# stand past the bound.
sub _teardown_command_session {
    my ($pid) = @_;
    return 1 if !defined $pid || $pid !~ /^\d+$/ || $pid < 2;
    if ( $pid == _own_session() || !$PROVEN_SESSION{$pid} ) {

        # Issue 479: refused is safe, clean would be a lie.
        # The caller's own session and a bare number nobody
        # proved ours signal nobody; standing members are an
        # unproven teardown, an empty census is truly empty.
        delete $PROVEN_SESSION{$pid};
        my @standing = _session_pids($pid);
        return @standing ? 0 : 1;
    }
    my $verdict = _teardown_proven_session($pid);
    delete $PROVEN_SESSION{$pid};
    return $verdict;
}

# _teardown_proven_session($pid)
# The bounded TERM-then-KILL census for a session already
# proven this process's own; the registry entry stands for
# exactly this span, so every send re-judges it at the seam.
# Input: proven session id. Output: 1 empty, 0 survivors.
sub _teardown_proven_session {
    my ($pid) = @_;
    # The census refreshes each round: a replacement started
    # from a TERM handler stands in the same session and must
    # not outlive the snapshot that ended its parent.
    for ( 1 .. 5 ) {
        my @members = _session_pids($pid);
        return 0 if grep { !defined } @members;
        return 1 if !@members;
        _signal_proven( 'TERM', $_, { kind => 'session', session => $pid } )
          for @members;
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
        return 0 if grep { !defined } @standing;
        return 1 if !@standing;
        _signal_proven( 'KILL', $_, { kind => 'session', session => $pid } )
          for @standing;
        sleep 0.05;
    }
    my @left = _session_pids($pid);
    # _session_pids returns (undef) when its census is unknown.
    # That is a non-empty list, so this conservative verdict
    # stays unclean rather than treating an unreadable scan as
    # an empty session.
    return @left ? 0 : 1;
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
            warn "d2 command: timed-out Windows command pid $pid "
              . "cleanup left a survivor or an unproven subtree\n"
              if !terminate_command_process($pid);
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
my $proof = delete $ENV{DD_COMMAND_SESSION_PROOF};
if ( $^O ne 'MSWin32' ) {
    my $sid = POSIX::setsid();
    die "Unable to start the collector command in its own session: $!\n"
      if $sid != $$;
}
open my $pid_fh, '>', $pidfile or die "Unable to write collector command pid file $pidfile: $!";
print {$pid_fh} $$
  . ( defined $proof && $proof =~ /\A[0-9a-f]{32}\z/ ? " $proof" : '' );
close $pid_fh or die "Unable to close collector command pid file $pidfile: $!";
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
    return if !defined $pid || $pid !~ /\A(\d+)(?: [0-9a-f]{32})?\s*\z/ || $1 < 1;
    return 0 + $1;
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
    _signal_proven( 'ALRM', $$, { kind => 'self', seconds => 0 } );
    $SIG{ALRM} = 'IGNORE';
    my $command_pid = await_command_pid($pidfile);
    warn "d2 command: stopped command never published a pid, so "
      . "its cleanup is unproven\n"
      if !defined $command_pid;
    warn "d2 command: stopped command pid $command_pid cleanup "
      . "left a survivor or an unproven subtree\n"
      if defined $command_pid && !terminate_command_process($command_pid);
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
        _signal_proven( $signal, $$, { kind => 'self' } );
    }
    CORE::exit( 128 + $number );
}

# _signal_proven($signal, $pid, $proof)
# Issue 479: THE signal seam for this file. Every signal this
# module sends goes through here, and the gate sits here, before
# the leaf, not in each caller. The full inventory: the TERM and
# KILL of a command and of each proven descendant and the
# Windows exact-pid taskkill /F (terminate_command_process), the
# TERM and KILL of each live member of a finished command's own
# session (issue 552, the session kind), the
# self re-raise that preserves a forwarded TERM, INT or HUP
# (forward_command_signal), and the self SIGALRM timer and its
# three cancels (run_command's timeout). No signal here is ever
# a process-group signal and no taskkill ever carries /T: a
# subtree is censused and its proven members are signalled by
# exact pid, one call each. What is not a send from this file:
# the SIGTERM, SIGINT, SIGHUP and SIGALRM handlers run_command
# installs, and the collection of an exited child (waitpid, and
# GoRoutine's reap_child, whose job close is GoRoutine's own
# leaf, reached only for a child already exited).
# A proof is never a flag a caller can mint. Own-child is
# re-judged here at the moment of the send (see
# _own_unreaped_child); a descendant's descent, session or
# recorded token is recomputed here from the census rows the
# proof carries, judged as captured - the census was taken
# while the leader stood proven - and the row's stamp is
# then read exact against the live holder at the send
# (_descendant_row_still_live_holder), because the snapshot
# alone cannot say who holds the number now; a session
# member's getsid is re-judged live here and
# the caller must stand outside that session; self names this
# process and no other.
# Input: 'TERM', 'KILL', 'INT', 'HUP', 'ALRM' or 'TASKKILL',
# the exact pid, and the proof hash reference.
# Output: true only where the gate held and the leaf itself
# reported the send - a taskkill that exits non-zero, or a
# kill the kernel delivers to nobody, is never a signal
# sent, so no road above cleans a record away over it.
sub _signal_proven {
    my ( $signal, $pid, $proof ) = @_;
    local $?;
    return 0 if $signal !~ /\A(?:TERM|KILL|INT|HUP|ALRM|TASKKILL)\z/;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || ( $pid <= 1 && $pid != $$ );
    return 0 if !_signal_proof_holds( $signal, $pid, $proof );
    return 0 if !_descendant_row_still_live_holder( $pid, $proof );
    if ( $signal eq 'ALRM' ) {

        # Issue 552: fractional seconds mean what they say.
        # Time::HiRes::alarm is unimplemented on Windows; the
        # whole-second alarm, rounded up so a sub-second bound
        # never disarms itself, is that platform's route.
        my $seconds = $proof->{seconds} || 0;
        $seconds = 0 if $seconds !~ /\A\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\z/;
        if ( is_windows() ) {
            alarm( $seconds ? int($seconds) + ( $seconds == int($seconds) ? 0 : 1 ) : 0 );
        }
        else { Time::HiRes::alarm($seconds) }
        return 1;
    }
    if ( $signal eq 'TASKKILL' ) {
        my ( undef, undef, $status ) =
          capture { _bounded_system _taskkill_command(), '/PID', $pid, '/F' };
        return defined $status && $status == 0 ? 1 : 0;
    }
    return kill( $signal, $pid ) ? 1 : 0;
}

# _descendant_row_still_live_holder($pid, $proof)
# Issue 479, PR 582 review: a census row is not the process
# now holding its number. The descendant proof recomputes
# descent, session or record from the snapshot as captured,
# but the command is stopped first, so a descendant ending
# before its own send is the ordinary case, and on Windows
# a full CIM listing and one taskkill spawn per target
# already sent stand in that window: a number reissued
# there was signalled on the saved row alone, recorded
# stamp exact against the row and read against nobody live.
# At the send itself, then, the row's start stamp must read
# exact against a fresh per-process read of the live holder
# in the census's own stamp space. The other kinds already
# judge the live holder inside the gate (own-child pinned
# by the kernel, session by a live getsid, self), so they
# pass here untouched. An unreadable or absent live holder
# fails closed. The named residual is the compare-to-send
# instant after this read; no pidfd or held handle rides
# the proof.
# Input: exact pid and proof hash reference.
# Output: boolean.
sub _descendant_row_still_live_holder {
    my ( $pid, $proof ) = @_;
    return 1 if ( $proof->{kind} || '' ) ne 'descendant';
    return 0 if ref( $proof->{rows} ) ne 'ARRAY';
    my ($row) = grep { $_->{pid} == $pid } @{ $proof->{rows} };
    return 0
      if !$row || !defined $row->{started}
      || $row->{started} !~ /\A\d+\z/;
    my $live = _live_start_stamp($pid);
    return defined $live && "$live" eq "$row->{started}" ? 1 : 0;
}

# _live_start_stamp($pid)
# One live process's start stamp in _process_census_rows'
# own space, read for that process alone, never a fresh
# full census per send: the filtered CIM creation ticks on
# Windows, the procfs start ticks where procfs stands, else
# the ps start time parsed to a whole-second epoch under
# UTC, exactly as the census reads each. A zombie still
# carries its own stamp - it is the same generation, and a
# send to it reaches nobody else. Absent or unreadable is
# undef, never a stamp.
# Input: pid integer. Output: digit string or undef.
sub _live_start_stamp {
    my ($pid) = @_;
    local $?;
    return if !defined $pid || $pid !~ /\A\d+\z/;
    if ( is_windows() ) {
        my $script = sprintf(
            q{$ErrorActionPreference = 'Stop'; Get-CimInstance Win32_Process -Filter 'ProcessId = %d' | ForEach-Object { if ($null -ne $_.CreationDate) { [Console]::Out.WriteLine($_.CreationDate.ToUniversalTime().Ticks.ToString()) } }},
            $pid,
        );
        # Issue 618: the identity read is bounded and
        # resolved like every other stop leaf. A hung CIM,
        # a spent deadline or no PowerShell at all is no
        # stamp, so the send gate fails closed and signals
        # nobody over an unread identity.
        my $powershell = _powershell_command;
        return if !$powershell;
        my ( $stdout, undef, $exit_code ) = capture {
            _bounded_system( $powershell, '-NoLogo', '-NoProfile',
                '-NonInteractive', '-Command', $script );
            return $? >> 8;
        };
        return if !defined $exit_code || $exit_code != 0 || !defined $stdout;
        return $stdout =~ /\A\s*(\d+)\s*\z/ ? $1 : undef;
    }
    if ( -d '/proc' ) {
        open my $fh, '<', "/proc/$pid/stat" or return;
        my $stat = <$fh>;
        close $fh;
        return if !defined $stat;
        my $rp = rindex( $stat, ')' );
        return if $rp < 0;
        my @f = split ' ', substr( $stat, $rp + 2 );
        return defined $f[19] && $f[19] =~ /\A\d+\z/ ? $f[19] : undef;
    }
    my ( $lstart, undef, $exit_code ) = capture {
        local $ENV{TZ} = 'UTC';
        _bounded_system 'ps', '-o', 'lstart=', '-p', $pid;
        return $? >> 8;
    };
    return if ( defined $exit_code && $exit_code != 0 ) || !$lstart;
    $lstart =~ s/\s+/ /g;
    $lstart =~ s/\A\s+|\s+\z//g;
    return if $lstart eq '';
    my $piece = eval {
        require Time::Piece;
        Time::Piece->strptime( $lstart, '%a %b %d %H:%M:%S %Y' );
    };
    return $piece ? $piece->epoch : undef;
}

# _signal_proof_holds($signal, $pid, $proof)
# The gate inside _signal_proven, one rule per kind. Self is
# this process only, and the timer and the forwarded INT and
# HUP are self-only signals; an unknown kind, a taskkill aimed
# at this process, and a proof for another pid all fail closed.
# Input: signal name, exact pid and proof hash reference.
# Output: boolean.
sub _signal_proof_holds {
    my ( $signal, $pid, $proof ) = @_;
    return 0 if ref($proof) ne 'HASH';
    my $kind = $proof->{kind} || '';
    if ( $kind eq 'self' ) {
        return $pid == $$ && $signal ne 'TASKKILL' && $signal ne 'KILL' ? 1 : 0;
    }
    return 0 if $pid == $$ || $signal !~ /\A(?:TERM|KILL|TASKKILL)\z/;
    return _own_unreaped_child($pid) if $kind eq 'own-child';
    if ( $kind eq 'descendant' ) {
        return _descendant_proven( $proof->{rows}, $proof->{root}, $pid, $proof->{recorded} );
    }
    if ( $kind eq 'session' ) {
        return _session_member_proven( $signal, $pid, $proof->{session} );
    }
    return 0;
}

# _session_member_proven($signal, $pid, $sid)
# Issues 479 and 552: the session kind. A finished command's
# job-control survivors stand outside its proven subtree but
# inside the launcher's own session, and the leader may already
# be reaped, so neither own-child nor descent can name them.
# Session membership can, judged live here at the moment of
# the send: getsid(2) through the native layer must answer the
# launcher's session for this exact pid, the caller must stand
# outside that session (a launcher that failed to setsid can
# never turn this on the supervisor or its bystanders), and a
# zombie holds the id but no life. The session id cannot be
# reissued while the session stands, and a pid reissued between
# census and send answers its new session here, so no foreign
# process can match. POSIX TERM and KILL only; no taskkill, no
# group signal. A descendant that deliberately setsid'd into a
# new session is the named limit.
# Input: signal name, exact pid, launcher session id.
# Output: boolean.
sub _session_member_proven {
    my ( $signal, $pid, $sid ) = @_;
    return 0 if $signal !~ /\A(?:TERM|KILL)\z/ || is_windows();
    return 0
      if !defined $sid || $sid !~ /\A\d+\z/ || $sid < 2 || $pid == $$;
    require Developer::Dashboard::GoRoutine;
    return 0 if _own_session() == $sid || !$PROVEN_SESSION{$sid};
    return 0
      if Developer::Dashboard::GoRoutine::process_session($pid) != $sid;
    my $row = Developer::Dashboard::GoRoutine::process_row($pid);
    return 0 if $row && ( $row->{state} || '' ) eq 'Z';
    return 1;
}

# _own_unreaped_child($pid)
# Issue 479: the one identity proof a command pid can carry in
# this module. Nothing here records a generation token for a
# command, so a bare number read back from a pid file, or handed
# in by a caller, proves nobody - except where the kernel still
# holds it as this process's own unreaped child, because an
# unreaped child's number cannot be reissued to anyone else.
# That is a spawn-registry entry GoRoutine still holds (its kept
# handle pins the number on Windows, the unreaped child pins it
# on POSIX), consulted only where GoRoutine is already loaded,
# which it is wherever it spawned the child; or a non-blocking
# waitpid answering zero, the child standing and still ours. A
# waitpid that collects the child, or knows no such child, ends
# the proof in the same moment: the number may already be
# someone else's, so nobody is signalled on it. Named out
# of scope, the registry handle race: the native spawn
# closes its handle and the registry reopens the bare pid,
# so a number reissued inside that window, or an open that
# failed and left the entry unpinned, pins nobody - a
# native change to close, inherited by every road here.
# Input: pid integer. Output: boolean.
sub _own_unreaped_child {
    my ($pid) = @_;
    local $?;
    return 1
      if $INC{'Developer/Dashboard/GoRoutine.pm'}
      && Developer::Dashboard::GoRoutine::is_spawn_child($pid);
    return waitpid( $pid, 1 ) == 0 ? 1 : 0;
}

# _started_not_before($child_started, $parent_started)
# Compares two start stamps given as runs of digits - procfs
# ticks, a whole-second epoch, or CIM creation ticks, like for
# like within one census. A real child never starts before its
# parent, so a process naming a parent pid but older than the
# process holding that pid is not its child: on Windows that is
# the old orphan still naming a reused ppid, the stranger
# taskkill /T used to take unchecked. A stamp that cannot be
# read proves nothing. Compared as digits, never as numbers,
# so a CIM tick count past a float's exact range still judges
# exactly.
# Input: child start stamp, parent start stamp.
# Output: boolean.
sub _started_not_before {
    my ( $child, $parent ) = @_;
    return 0 if !defined $child  || $child  !~ /\A\d+\z/;
    return 0 if !defined $parent || $parent !~ /\A\d+\z/;
    $child  =~ s/\A0+(?=\d)//;
    $parent =~ s/\A0+(?=\d)//;
    return length $child > length $parent ? 1 : 0 if length $child != length $parent;
    return $child ge $parent ? 1 : 0;
}

# _descendant_proven($rows, $root, $pid, $recorded)
# Issue 479: whether one censused process is proven the
# command's own. Descent, session or record, never a ppid or a
# group number alone. Descent and session stand only under a
# root proven own here, at the seam: the root must still be
# this process's own unreaped child (_own_unreaped_child,
# re-judged now, never taken from the caller), so rows naming
# any other root - a stranger, a number already reaped - lend
# proof to nobody under them, however clean their chains
# read. Descent is the ppid chain in this census, every hop
# started not before its parent, ending at that root, and an
# old orphan naming its number fails the first hop on age.
# Session is the POSIX member the chain can no longer name: a
# grandchild whose parent died reparents to init but stays in
# the session the launcher made, so a member of it started
# not before the leader, and reparented to init (or to no
# parent at all), is the command's. A session member whose
# standing parent is anyone else is never proven on the
# session number alone: its chain names a stranger, not this
# command, and whatever history put it in the session, this
# census cannot prove it - it is refused and named, like
# every other unproven member. Named out of scope: a
# session member reparented to a subreaper rather than to
# init stands with that subreaper as its parent, so it
# falls in the refused case above until a subreaper-aware
# proof exists; it is never taken on the session alone. Where the leader made no
# session of its own this proves nobody. Record is the start
# stamp the census bound for this pid while descent or session still read, exact
# again in a fresh census: a descendant that ignores TERM
# reparents when the command dies, so at KILL only the record
# still names it, and a reissued number carries another stamp.
# A zombie is already dead and proves no send.
# Input: census rows, root pid, descendant pid, and the recorded
# pid-to-stamp hash or undef.
# Output: boolean.
sub _descendant_proven {
    my ( $rows, $root, $pid, $recorded ) = @_;
    return 0 if !$rows || !defined $root || $root !~ /\A\d+\z/ || $pid == $root;
    my %by_pid = map { $_->{pid} => $_ } @{$rows};
    my $row = $by_pid{$pid} or return 0;
    return 0 if ( $row->{state} // '' ) eq 'Z';
    return 0 if !defined $row->{started} || $row->{started} !~ /\A\d+\z/;
    # The record alone outlives the root: it was bound while
    # the root stood proven own and descent or session still
    # read, so a root since dead and reaped does not unprove
    # the exact generation it named.
    return 1
      if $recorded && defined $recorded->{$pid}
      && $recorded->{$pid} eq $row->{started};
    my $root_row = $by_pid{$root} or return 0;
    return 0 if !_own_unreaped_child($root);
    my %seen;
    my $current = $row;
    CHAIN: while (1) {
        last CHAIN if $seen{ $current->{pid} }++;
        my $parent = $by_pid{ $current->{ppid} } or last CHAIN;
        last CHAIN
          if !_started_not_before( $current->{started}, $parent->{started} );
        return 1 if $parent->{pid} == $root;
        $current = $parent;
    }
    return 1
      if defined $row->{ppid} && $row->{ppid} =~ /\A[01]\z/
      && defined $root_row->{sid} && $root_row->{sid} == $root
      && defined $row->{sid} && $row->{sid} == $root
      && _started_not_before( $row->{started}, $root_row->{started} );
    return 0;
}

# _command_descendants($rows, $pid)
# Every live process one census puts within reach of the
# command - the ppid walk below it, and on POSIX the members of
# its session and of the group it leads, which is where a
# reparented grandchild still stands - judged one by one by
# _descendant_proven. The walk that found a process is not the
# proof; a reached process the proof refuses (the old orphan
# naming a reused ppid, a group member nobody can bind) is
# returned refused, never dropped, so the caller names it and
# leaves it. This process is never a candidate.
# Input: census rows and the command pid.
# Output: list of the proven rows and the refused pids.
sub _command_descendants {
    my ( $rows, $pid ) = @_;
    my %by_pid = map { $_->{pid} => $_ } @{$rows};
    my %children;
    push @{ $children{ $_->{ppid} } }, $_ for grep { $_->{pid} != $_->{ppid} } @{$rows};
    my %candidate;
    my @queue = ($pid);
    my %seen  = ( $pid => 1 );
    while ( my $current = shift @queue ) {
        for my $row ( @{ $children{$current} || [] } ) {
            next if $seen{ $row->{pid} }++;
            $candidate{ $row->{pid} } = $row;
            push @queue, $row->{pid};
        }
    }
    my $root = $by_pid{$pid};
    if ($root) {
        for my $row ( @{$rows} ) {
            next if $row->{pid} == $pid;
            $candidate{ $row->{pid} } = $row
              if ( defined $root->{sid} && $root->{sid} == $pid
                && defined $row->{sid} && $row->{sid} == $pid )
              || ( defined $root->{pgid} && $root->{pgid} == $pid
                && defined $row->{pgid} && $row->{pgid} == $pid );
        }
    }
    my ( @proven, @refused );
    for my $row ( sort { $a->{pid} <=> $b->{pid} } values %candidate ) {
        next if $row->{pid} == $$ || ( $row->{state} // '' ) eq 'Z';
        if ( _descendant_proven( $rows, $pid, $row->{pid}, undef ) ) {
            push @proven, $row;
        }
        else {
            push @refused, $row->{pid};
        }
    }
    return ( \@proven, \@refused );
}

# _process_census_rows()
# Issue 479: one listing of every process, so a command subtree
# can be walked and judged here instead of handed to taskkill /T
# or a group signal unchecked. Windows reads the CIM table (pid,
# ppid, creation ticks); POSIX reads procfs where it stands (the
# raw start ticks, with group, session and state), else the ps
# table (macOS), its start time parsed to a whole-second epoch.
# Stamps compare like for like within one platform's censuses,
# which is all the proofs above ever ask.
# Input: none.
# Output: array reference of pid, ppid, pgid, sid, state and
# started rows, or undef where no table could be listed - never
# an empty listing passed off as nobody standing.
sub _process_census_rows {
    local $?;
    if ( is_windows() ) {

        # Issue 618: resolved, never the bare name. No
        # PowerShell anywhere is unknown fast, undef,
        # never a spawn of a decoy or a timeout nobody had.
        my $powershell = _powershell_command;
        return if !$powershell;
        my ( $stdout, undef, $exit_code ) = capture {
            _bounded_system(
                $powershell,
                '-NoLogo',
                '-NoProfile',
                '-NonInteractive',
                '-Command',
                q{$ErrorActionPreference = 'Stop'; Get-CimInstance Win32_Process | ForEach-Object { $t = ''; if ($null -ne $_.CreationDate) { $t = $_.CreationDate.ToUniversalTime().Ticks.ToString() }; [Console]::Out.WriteLine($_.ProcessId.ToString() + [char]9 + $_.ParentProcessId.ToString() + [char]9 + $t) }},
            );
            return $? >> 8;
        };
        return if !defined $exit_code || $exit_code != 0 || !defined $stdout;
        my @rows;
        for my $line ( split /\n/, $stdout ) {
            next if $line !~ /^\s*(\d+)\t(\d+)\t(\d*)\s*$/;
            push @rows, { pid => $1 + 0, ppid => $2 + 0, started => $3 };
        }
        return @rows ? \@rows : undef;
    }
    if ( opendir my $dh, '/proc' ) {
        my @pids = grep { /\A[0-9]+\z/ } readdir $dh;
        closedir $dh;
        my @rows;
        for my $pid (@pids) {
            open my $fh, '<', "/proc/$pid/stat" or next;
            my $stat = <$fh>;
            close $fh;
            next if !defined $stat;
            my $rp = rindex( $stat, ')' );
            next if $rp < 0;
            my @f = split ' ', substr( $stat, $rp + 2 );
            next if !defined $f[19] || $f[19] !~ /^\d+$/;
            push @rows, {
                pid     => $pid + 0,
                ppid    => $f[1] + 0,
                pgid    => $f[2] + 0,
                sid     => $f[3] + 0,
                state   => $f[0],
                started => $f[19],
            };
        }
        return \@rows if @rows;
    }
    my ( $table, undef, $exit_code ) = capture {
        local $ENV{TZ} = 'UTC';
        _bounded_system 'ps', '-eo', 'pid=,ppid=,pgid=,sess=,stat=,lstart=';
        return $? >> 8;
    };
    return undef if ( defined $exit_code && $exit_code != 0 ) || !$table;
    my @rows;
    for my $line ( split /\n/, $table ) {
        next if $line !~ /\A\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\S+)\s+(.*\S)\s*\z/;
        my ( $pid, $ppid, $pgid, $sid, $state, $lstart ) = ( $1, $2, $3, $4, $5, $6 );
        $lstart =~ s/\s+/ /g;
        my $piece = eval {
            require Time::Piece;
            Time::Piece->strptime( $lstart, '%a %b %d %H:%M:%S %Y' );
        };
        push @rows, {
            pid     => $pid + 0,
            ppid    => $ppid + 0,
            pgid    => $pgid + 0,
            sid     => $sid + 0,
            state   => substr( $state, 0, 1 ),
            started => $piece ? $piece->epoch : undef,
        };
    }
    return @rows ? \@rows : undef;
}

# _command_pid_standing($pid)
# Whether a bare number is a live process: kill 0 delivered,
# or refused for permission (EPERM is a process standing,
# never one gone). A procfs zombie is dead. This proves
# existence only, never identity, so it gates no signal.
# Input: pid integer. Output: boolean.
sub _command_pid_standing {
    my ($pid) = @_;
    if ( !kill 0, $pid ) {
        return $!{EPERM} ? 1 : 0;
    }
    if ( open my $fh, '<', "/proc/$pid/stat" ) {
        my $stat = <$fh>;
        close $fh;
        my $rp = defined $stat ? rindex( $stat, ')' ) : -1;
        return 0 if $rp >= 0 && substr( $stat, $rp + 2, 1 ) eq 'Z';
    }
    return 1;
}

# _command_recorded_standing($recorded)
# Which recorded pids still stand in a fresh census under
# the exact start stamp bound for them: a reissued number
# carries another stamp and is the recorded process gone, a
# zombie is dead. No census is undef, never an empty list
# passed off as nobody standing.
# Input: pid-to-stamp hash reference.
# Output: standing pid array reference, or undef.
sub _command_recorded_standing {
    my ($recorded) = @_;
    return [] if !%{$recorded};
    my $rows = _process_census_rows() or return undef;
    my %by_pid = map { $_->{pid} => $_ } @{$rows};
    return [
        grep {
            my $row = $by_pid{$_};
            $row
              && defined $row->{started}
              && $row->{started} eq $recorded->{$_}
              && ( $row->{state} // '' ) ne 'Z'
        } sort { $a <=> $b } keys %{$recorded}
    ];
}

# terminate_command_process($pid)
# Terminates and reaps one owned command process plus every
# proven descendant, exact pids only, every send through
# _signal_proven. Issue 479 closed both unchecked roads this
# sub used to take: taskkill /T /F, which took every process
# naming the command's number as its parent, an old orphan
# naming a reused ppid included, and the POSIX group KILL sent
# after the leader was reaped, when the group number alone
# named nobody this process could still prove. Now the command
# must stand as this process's own unreaped child before
# anything is signalled at all - a number already reaped, never
# ours, or read back stale from a pid file signals nobody - the
# subtree is censused while that proof stands, a reached
# process the proof refuses is named and left alone, and the
# command is stopped before its descendants so a shell cannot
# run on to its next statement while they die. No census takes
# the proven command alone, never a tree on trust; a census
# that does not name the command lends no proof to anything
# naming it as parent. On POSIX the TERM census records one
# start stamp per proven descendant, so the KILL after the
# grace reaches a TERM-resistant descendant reparented by the
# command's death by its exact pid and exact stamp in a fresh
# census, and withholds everyone else.
# Issue 479, Ryan ruling: the return is the verdict, not a
# constant. It is the processes as they stand at the end of
# the bound, so an undelivered signal - a failing taskkill,
# a kill delivered to nobody - is false wherever its target
# still stands, and no blocking wait hides a survivor by
# hanging on it. A target confirmed down is down whoever
# ended it. False also covers a live number this process
# cannot prove its own, a refused descendant still standing,
# and a subtree no census could read: uncensused is unknown,
# never clean. True only where the command and everything
# the census reached are down, or were already down; a call
# naming no pid at all has nothing to stop.
# Input: direct command child pid integer.
# Output: 1 only where down or already down, 0 otherwise.
sub terminate_command_process {
    my ($pid) = @_;
    local $?;    # DD-1019: guard $? so this sub's own waitpid/system calls never leak a mutated exit status to whatever runs in the caller after it returns.
    return 1 if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    require Developer::Dashboard::GoRoutine if is_windows();
    if ( !_own_unreaped_child($pid) ) {
        return 1 if !_command_pid_standing($pid);
        warn "d2 command: pid $pid stands but is not this "
          . "process's unreaped child; left standing, no signal sent\n";
        return 0;
    }

    # Issue 479: the session is bound now, while the root
    # stands proven this process's own unreaped child - and
    # only where it leads its own session, never the caller's.
    if ( !is_windows() ) {
        require Developer::Dashboard::GoRoutine;
        $PROVEN_SESSION{$pid} = 1
          if Developer::Dashboard::GoRoutine::process_session($pid) == $pid
          && _own_session() != $pid;
    }
    my $rows = _process_census_rows();
    my ( $proven, $refused ) = ( [], [] );
    my $censused = $rows && ( grep { $_->{pid} == $pid } @{$rows} ) ? 1 : 0;
    if ($rows) {
        ( $proven, $refused ) = _command_descendants( $rows, $pid );
        warn "d2 command: descendant left alone, not proven the "
          . "command's own: under command pid $pid, pid $_\n"
          for @{$refused};
    }
    my %row_by_pid = $rows ? ( map { $_->{pid} => $_ } @{$rows} ) : ();
    my $undelivered = 0;
    my $root_down   = 0;

    # The record is bound now, while the root still stands
    # proven own and every descendant was just judged under
    # it, and every descendant send below carries it: the
    # command is stopped first, so by the time its
    # descendants are signalled the root may be dead, and a
    # dead root proves no fresh descent - the exact stamp
    # bound here is what still names each one.
    my $recorded = { map { $_->{pid} => $_->{started} } @{$proven} };
    if ( is_windows() ) {
        $undelivered++
          if !_signal_proven( 'TASKKILL', $pid, { kind => 'own-child' } );
        for my $descendant ( @{$proven} ) {
            $undelivered++
              if !_signal_proven(
                'TASKKILL', $descendant->{pid},
                {   kind     => 'descendant',
                    rows     => $rows,
                    root     => $pid,
                    recorded => $recorded,
                } );
        }
        # taskkill reports SUCCESS once termination is issued, and
        # Perl's waitpid cannot reap a CreateProcess child on
        # Windows (a later WNOHANG waitpid still returns the dead
        # pid), so neither of those leaves the child gone. The
        # spawn registry keeps one process handle open per child
        # until it is collected, and that handle is what makes kill 0
        # report a dead child alive - so poll the registry until the
        # child is collected, or the caller still sees it afterwards.
        # A child the registry never saw (spawn_windows_command
        # starts it with system()) is polled in Perl's own child
        # table instead. Either poll is bounded and non-blocking:
        # the blocking waitpid this replaced hung on a survivor a
        # failing taskkill left standing, so the survivor could
        # never be reported at all (t/122's bound is the same 5s,
        # burnt only where the child really still stands).
        my $registry = Developer::Dashboard::GoRoutine::is_spawn_child($pid);
        for ( 1 .. 500 ) {
            if ($registry) {
                $root_down = 1
                  if Developer::Dashboard::GoRoutine::reap_child($pid);
            }
            else {
                my $waited = waitpid( $pid, 1 );
                $root_down = 1 if $waited == $pid || $waited == -1;
            }
            last if $root_down;
            sleep 0.01;
        }
    }
    else {
        $undelivered++
          if !_signal_proven( 'TERM', $pid, { kind => 'own-child' } );
        for my $descendant ( @{$proven} ) {
            $undelivered++
              if !_signal_proven(
                'TERM', $descendant->{pid},
                {   kind     => 'descendant',
                    rows     => $rows,
                    root     => $pid,
                    recorded => $recorded,
                } );
        }
        my $reaped = 0;
        for ( 1 .. 20 ) {
            my $waited = waitpid( $pid, 1 );
            if ( $waited == $pid || $waited == -1 ) {
                $reaped = 1;
                last;
            }
            sleep 0.01;
        }
        if ( %{$recorded} ) {
            my $fresh = _process_census_rows();
            if ($fresh) {
                _signal_proven(
                    'KILL', $_,
                    {   kind     => 'descendant',
                        rows     => $fresh,
                        root     => $pid,
                        recorded => $recorded,
                    } )
                  for sort { $a <=> $b } keys %{$recorded};
            }
        }
        if ( !$reaped ) {
            $undelivered++
              if !_signal_proven( 'KILL', $pid, { kind => 'own-child' } );

            # Bounded, never the blocking waitpid this replaced: a
            # KILL that was not delivered leaves a survivor to
            # report, not a caller hanging on it.
            for ( 1 .. 100 ) {
                my $waited = waitpid( $pid, 1 );
                if ( $waited == $pid || $waited == -1 ) {
                    $reaped = 1;
                    last;
                }
                sleep 0.01;
            }
        }
        $root_down = $reaped;
    }

    $root_down = 1 if !$root_down && !_command_pid_standing($pid);
    my $reached = {
        %{$recorded},
        map { $_ => $row_by_pid{$_}->{started} }
          grep { ( $row_by_pid{$_}->{started} // '' ) =~ /\A\d+\z/ }
          @{$refused}
    };
    my @unjudged =
      grep { !exists $reached->{$_} && _command_pid_standing($_) }
      @{$refused};
    my $standing;
    my $deadline = time() + 1;
    while (1) {
        $standing = _command_recorded_standing($reached);
        last if $standing && !@{$standing};
        last if time() >= $deadline;
        sleep 0.02;
    }
    if ( !$censused || !$root_down || !$standing || @{$standing} || @unjudged ) {
        warn "d2 command: command pid $pid cleanup is not clean: "
          . join(
            ', ',
            ( $censused ? () : 'no census named the command' ),
            ( $root_down ? () : 'the command still stands' ),
            ( $standing ? () : 'no fresh census could judge the subtree' ),
            ( $standing && @{$standing}
                ? 'pid(s) ' . join( ' ', @{$standing} ) . ' still stand'
                : () ),
            ( @unjudged ? 'unproven pid(s) ' . join( ' ', @unjudged ) . ' stand unjudged' : () ),
            ( $undelivered ? "$undelivered signal(s) undelivered" : () ),
          )
          . "\n";
        delete $PROVEN_SESSION{$pid};
        return 0;
    }
    # The proven subtree is down; job-control survivors can
    # still stand outside it inside the launcher's own
    # session (issue 552). POSIX only, exact pids only, every
    # send through _signal_proven's session kind - never the
    # bare group KILL 479 closed. The session verdict is the
    # return: survivors past the bound are not clean.
    return 1 if is_windows();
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
