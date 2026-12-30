#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Capture::Tiny qw(capture);
use IO::Socket::INET;
use Test::More;
use Time::HiRes qw(CLOCK_MONOTONIC clock_gettime sleep);

use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Developer::Dashboard::Config;
use Developer::Dashboard::GoRoutine qw(spawn process_exited wait_process terminate_process stdin_eof);
use Developer::Dashboard::PathRegistry;
use Local::WebSocketProbe;

require Developer::Dashboard::WebSocket;

if ( @ARGV && $ARGV[0] eq '--issue595-parent-driver' ) {
    shift @ARGV;
    _run_parent_driver(@ARGV);
    exit 0;
}

plan skip_all => 'lsof is required to inspect only this fixture listener port'
  if $^O ne 'MSWin32' && !grep { -x File::Spec->catfile( $_, 'lsof' ) } File::Spec->path;
plan tests => 41;

my $windows_owner_command = _windows_listener_owners_command(12345);
like( $windows_owner_command, qr/-ErrorAction Stop/,
    'Windows listener inspection turns PowerShell lookup failures into errors' );
like( $windows_owner_command,
    qr/FullyQualifiedErrorId\s+-like\s+'CmdletizationQuery_NotFound_\*,Get-NetTCPConnection'/,
    'only the explicit no-listener query result is accepted as an empty owner set' );
like( $windows_owner_command,
    qr/CategoryInfo\.Category\s+-eq\s+'ObjectNotFound'\s+-and\s+\(.*FullyQualifiedErrorId\s+-eq\s+'CmdletizationQuery_NotFound,Get-NetTCPConnection'/,
    'the generic no-listener query result is accepted only for ObjectNotFound' );
unlike( $windows_owner_command, qr/SilentlyContinue/,
    'Windows listener inspection does not suppress command or provider errors' );

my @cleanup_signals;
my @cleanup_records = (
    { generation => 'fixture-generation' },
    { generation => 'fixture-generation' },
    undef,
);
my $cleanup_record_index = 0;
my $cleanup_clock = 0;
my $cleanup_result = eval {
    _terminate_generation_matched_process(
        4242,
        'fixture-generation',
        'fixture companion',
        {
            record => sub { return $cleanup_records[ $cleanup_record_index++ ] },
            terminate => sub { push @cleanup_signals, [@_]; return },
            clock => sub { return $cleanup_clock },
            sleep => sub { $cleanup_clock += $_[0]; return },
            timeout => 0.2,
            poll_interval => 0.05,
        },
    );
};
ok( $cleanup_result && !$@,
    'fallback cleanup waits for the matching companion generation to disappear' );
is_deeply( \@cleanup_signals, [],
    'fallback cleanup does not signal a descendant by a racy PID check' );

my @reused_pid_signals;
my @reused_pid_records = (
    { generation => 'old-generation' },
    { generation => 'new-generation' },
);
my $reused_pid_record_index = 0;
my $reused_pid_result = eval {
    _terminate_generation_matched_process(
        4243,
        'old-generation',
        'reused companion pid',
        {
            record => sub { return $reused_pid_records[ $reused_pid_record_index++ ] },
            terminate => sub { push @reused_pid_signals, [@_]; return },
            clock => sub { return 0 },
            sleep => sub { return },
            timeout => 0.2,
            poll_interval => 0.05,
        },
    );
};
ok( $reused_pid_result && !$@ && !@reused_pid_signals,
    'fallback cleanup accepts PID reuse after the recorded generation disappears without signalling' );

my $stuck_clock = 0;
my $stuck_error = eval {
    _terminate_generation_matched_process(
        4244,
        'stuck-generation',
        'stuck companion',
        {
            record => sub { return { generation => 'stuck-generation' } },
            terminate => sub { return },
            clock => sub { return $stuck_clock },
            sleep => sub { $stuck_clock += $_[0]; return },
            timeout => 0.1,
            poll_interval => 0.05,
        },
    );
    return;
} // $@;
like( $stuck_error, qr/stuck companion generation .* remained alive after 0\.1 seconds; no safe atomic signal is available/,
    'fallback cleanup fails loudly when the exact generation survives its bounded wait' );

my $confirmed_absent = _parse_process_record_output( 4245, 'ps', q{}, q{}, 0 );
ok( !defined $confirmed_absent,
    'a successful empty ps result confirms that the process is absent' );
my $vanished_ps_record = _parse_process_record_output( 4245, 'ps', q{}, q{}, 256 );
ok( !defined $vanished_ps_record,
    'a vanished process reported by ps with exit one and no output confirms absence' );
my $ps_error = eval {
    _parse_process_record_output( 4245, 'ps', q{}, 'ps inspection failed', 256 );
    return;
} // $@;
like( $ps_error, qr/cannot inspect process 4245 \(exit 256\): ps inspection failed/,
    'a failed ps inspection is not reported as process absence' );
my $malformed_process_record = eval {
    _parse_process_record_output( 4245, 'ps', "not a process record\n", q{}, 0 );
    return;
} // $@;
like( $malformed_process_record, qr/malformed process inspection output for pid 4245/,
    'malformed process inspection output fails loudly instead of confirming cleanup' );
my $windows_absent_record = _parse_process_record_output( 4246, 'windows', "ABSENT\r\n", q{}, 0 );
ok( !defined $windows_absent_record,
    'Windows process absence requires its explicit successful sentinel' );
my $windows_empty_record = eval {
    _parse_process_record_output( 4246, 'windows', q{}, q{}, 0 );
    return;
} // $@;
like( $windows_empty_record, qr/malformed process inspection output for pid 4246/,
    'an empty Windows process query is malformed rather than confirmed absence' );

my @cleanup_steps_seen;
my $cleanup_steps_error = eval {
    _run_cleanup_steps(
        [
            sub { push @cleanup_steps_seen, 'child'; die "child cleanup failed\n" },
            sub { push @cleanup_steps_seen, 'neighbour'; return },
            sub { push @cleanup_steps_seen, 'temporary directories'; return },
        ]
    );
    return;
} // $@;
is_deeply( \@cleanup_steps_seen, [ 'child', 'neighbour', 'temporary directories' ],
    'later END cleanup steps run after an earlier cleanup action fails' );
like( $cleanup_steps_error, qr/child cleanup failed/,
    'END cleanup reports the earlier failure after attempting every cleanup step' );

SKIP: {
    skip 'stdin descriptor polling is POSIX-specific', 5 if $^O eq 'MSWin32';
    open my $saved_stdin, '<&', \*STDIN or die "cannot preserve stdin: $!";
    pipe my $control_read, my $control_write or die "cannot create control pipe: $!";
    open STDIN, '<&', $control_read or die "cannot install control pipe as stdin: $!";
    is( stdin_eof(), 0, 'an open control pipe is not EOF' );
    close $control_write or die "cannot close control pipe writer: $!";
    is( stdin_eof(), 1, 'a closed control pipe writer is EOF' );

    pipe $control_read, $control_write or die "cannot create buffered control pipe: $!";
    open STDIN, '<&', $control_read or die "cannot install buffered control pipe as stdin: $!";
    print {$control_write} 'unexpected control bytes' or die "cannot write buffered control pipe: $!";
    close $control_write or die "cannot close buffered control pipe writer: $!";
    my $buffered_stdin_result = eval { stdin_eof() };
    my $buffered_stdin_error = $@;
    ok( !defined($buffered_stdin_result) && $buffered_stdin_error =~ /unexpected data on WebSocket companion control pipe/,
        'buffered control bytes followed by hangup are reported instead of treated as EOF' )
      or diag "buffered stdin result: " . ( defined($buffered_stdin_result) ? $buffered_stdin_result : '<error>' )
        . "; error: $buffered_stdin_error";
    close STDIN or die "cannot close control pipe stdin: $!";
    my $invalid_stdin_result = eval { stdin_eof() };
    my $invalid_stdin_error = $@;
    is( $invalid_stdin_result, 1,
        'an invalid stdin descriptor is treated as a closed control pipe' )
      or diag "stdin_eof error: $invalid_stdin_error";

    pipe $control_read, $control_write or die "cannot create failed control pipe: $!";
    close $control_read or die "cannot close failed control pipe reader: $!";
    open STDIN, '<&', $control_write or die "cannot install failed control pipe as stdin: $!";
    is( stdin_eof(), 1,
        'a control pipe poll error is treated as a closed control pipe' );
    close STDIN or die "cannot close failed control pipe stdin: $!";
    open STDIN, '<&', $saved_stdin or die "cannot restore stdin: $!";
}

my $repo_root = File::Spec->catdir( $Bin, '..' );
my $home = tempdir( CLEANUP => 0 );
my $ready_file = File::Spec->catfile( $home, 'parent-ready.txt' );
open my $partial_ready_fh, '>', $ready_file or die "cannot create '$ready_file': $!";
print {$partial_ready_fh} 'READY 12345' or die "cannot write '$ready_file': $!";
close $partial_ready_fh or die "cannot close '$ready_file': $!";
is( _wait_for_ready( $ready_file, 0.1 ), undef,
    'a partial readiness record without its newline is not accepted' );
my $newline_appended = 0;
my $completed_ready_line = _wait_for_ready( $ready_file, 2, sub {
    return if $newline_appended;
    open my $append_ready_fh, '>>', $ready_file
      or die "cannot append readiness newline to '$ready_file': $!";
    print {$append_ready_fh} "\n" or die "cannot write readiness newline to '$ready_file': $!";
    close $append_ready_fh or die "cannot close readiness file '$ready_file': $!";
    $newline_appended = 1;
} );
ok( $newline_appended,
    'the readiness writer appends only after the poller observes an incomplete record' );
is( $completed_ready_line, 'READY 12345',
    'polling accepts the record after its newline arrives between reads' );
unlink $ready_file or die "cannot remove readiness fixture '$ready_file': $!";
my $port = _reserve_port();

my $driver_pid = spawn(
    [ $^X, "-I$repo_root/lib", "-I$repo_root/blib/lib", "-I$repo_root/blib/arch",
      $0, '--issue595-parent-driver', $home, $port, $ready_file ],
    { cwd => $repo_root, env => { HOME => $home } },
);
ok( defined $driver_pid && $driver_pid > 0,
    'the external WebSocket-owning parent starts as an OS process' );

my $ready_wait_started_at = clock_gettime(CLOCK_MONOTONIC);
my $ready_line = _wait_for_ready( $ready_file, 60 );
my $ready_wait_elapsed = clock_gettime(CLOCK_MONOTONIC) - $ready_wait_started_at;
if ( !defined $ready_line || $ready_line ne "READY $port" ) {
    my $ready_contents = '<missing>';
    if ( -e $ready_file ) {
        open my $ready_snapshot_fh, '<', $ready_file
          or die "cannot inspect readiness file '$ready_file': $!";
        local $/;
        $ready_contents = <$ready_snapshot_fh>;
        close $ready_snapshot_fh or die "cannot close readiness file '$ready_file': $!";
        $ready_contents = '<empty>' if !defined $ready_contents || !length $ready_contents;
    }
    my $driver_record = defined $driver_pid && $driver_pid > 0
      ? _process_record($driver_pid)
      : undef;
    my $driver_state = $driver_record
      ? join q{, }, map { "$_=" . ( defined $driver_record->{$_} ? $driver_record->{$_} : '<undef>' ) }
        sort keys %{$driver_record}
      : '<not-visible>';
    diag sprintf(
        'readiness diagnostic: elapsed=%.3fs expected=READY %s actual=%s file=%s parent_pid=%s parent_record={%s}',
        $ready_wait_elapsed,
        $port,
        defined $ready_line ? $ready_line : '<undef>',
        $ready_contents,
        defined $driver_pid ? $driver_pid : '<undef>',
        $driver_state,
    );
}
like( $ready_line // q{}, qr/\AREADY \Q$port\E\z/,
    'the parent reports readiness only after its configured listener starts' );
my $owners = _wait_for_listener($port, 5);
is( scalar @{$owners}, 1, 'the reported port has exactly one OS-visible listener owner' );
my $owner_pid = @{$owners} == 1 ? $owners->[0] : undef;
ok( defined $owner_pid && defined $driver_pid && $owner_pid != $driver_pid,
    'the listener belongs to a distinct companion process' );
my $owner_record = defined $owner_pid ? _process_record($owner_pid) : undef;
my $owner_is_companion = defined $owner_record && defined $driver_pid
  && $owner_pid != $driver_pid && _is_descendant( $owner_pid, $driver_pid ) ? 1 : 0;
ok( $owner_is_companion,
    'the companion process is an owned descendant of the service parent' );
my $owner_generation = $owner_record ? $owner_record->{generation} : undef;

my ( $client, $status ) = Local::WebSocketProbe::ws_handshake($port);
ok( $client && ( $status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the companion answers a real WebSocket upgrade before parent death' );
close $client if $client;

my $neighbour_home = tempdir( CLEANUP => 0 );
my $neighbour_ready = File::Spec->catfile( $neighbour_home, 'parent-ready.txt' );
my $neighbour_port = _reserve_port();
my $neighbour_pid = spawn(
    [ $^X, "-I$repo_root/lib", "-I$repo_root/blib/lib", "-I$repo_root/blib/arch",
      $0, '--issue595-parent-driver', $neighbour_home, $neighbour_port, $neighbour_ready ],
    { cwd => $repo_root, env => { HOME => $neighbour_home } },
);
ok( defined $neighbour_pid && $neighbour_pid > 0,
    'an unrelated neighbour WebSocket service starts as an OS process' );
my $neighbour_ready_line = _wait_for_ready( $neighbour_ready, 60 );
like( $neighbour_ready_line // q{}, qr/\AREADY \Q$neighbour_port\E\z/,
    'the neighbour service reports its own listener ready' )
  or diag 'neighbour readiness diagnostic: expected READY '
    . $neighbour_port . '; actual='
    . ( defined $neighbour_ready_line ? $neighbour_ready_line : '<undef>' )
    . '; file=' . ( -e $neighbour_ready ? $neighbour_ready : '<missing>' );
my $neighbour_owners = _wait_for_listener( $neighbour_port, 5 );
is( scalar @{$neighbour_owners}, 1,
    'the neighbour service has one independently observed listener owner' );
my $neighbour_owner = @{$neighbour_owners} == 1 ? $neighbour_owners->[0] : undef;
my $neighbour_owner_record = defined $neighbour_owner ? _process_record($neighbour_owner) : undef;
my $neighbour_owner_is_companion = defined $neighbour_owner_record && defined $neighbour_pid
  && $neighbour_owner != $neighbour_pid && _is_descendant( $neighbour_owner, $neighbour_pid ) ? 1 : 0;
ok( $neighbour_owner_is_companion,
    'the neighbour listener belongs to its own distinct companion process' );
my ( $neighbour_client, $neighbour_status ) = Local::WebSocketProbe::ws_handshake($neighbour_port);
ok( $neighbour_client && ( $neighbour_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the unrelated neighbour WebSocket accepts a real upgrade before the crash' );
close $neighbour_client if $neighbour_client;
my $killed = defined $driver_pid ? terminate_process( $driver_pid, 'KILL' ) : 0;
my $driver_deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
while ( defined $driver_pid && !process_exited($driver_pid)
    && clock_gettime(CLOCK_MONOTONIC) < $driver_deadline ) {
    sleep 0.05;
}
my $driver_reaped = defined $driver_pid && process_exited($driver_pid) ? 1 : 0;
if ($driver_reaped) {
    wait_process($driver_pid);
    $driver_pid = undef;
}
ok( $killed && $driver_reaped,
    'the test forcibly terminates and reaps the exact service parent' );

my $cleanup_deadline = clock_gettime(CLOCK_MONOTONIC) + 10;
my $current_owners = _listener_owners($port);
my $current_generation = defined $owner_pid ? _process_record($owner_pid) : undef;
while ( clock_gettime(CLOCK_MONOTONIC) < $cleanup_deadline
    && ( @{$current_owners}
      || ( defined $owner_generation && defined $current_generation
        && $current_generation->{generation} eq $owner_generation ) ) ) {
    sleep 0.05;
    $current_owners = _listener_owners($port);
    $current_generation = defined $owner_pid ? _process_record($owner_pid) : undef;
}
is( scalar @{$current_owners}, 0,
    'parent death releases the companion listener within ten seconds' );
ok( defined $owner_generation
      && ( !defined $current_generation
        || $current_generation->{generation} ne $owner_generation ),
    'the exact companion process generation is gone within the same deadline' );
ok( defined $neighbour_pid && !process_exited($neighbour_pid),
    'parent crash leaves the unrelated neighbour service alive' );
my $neighbour_owners_after = _listener_owners($neighbour_port);
is_deeply( $neighbour_owners_after, $neighbour_owners,
    'parent crash leaves the neighbour listener owner unchanged' );
my ( $neighbour_after_client, $neighbour_after_status ) = Local::WebSocketProbe::ws_handshake($neighbour_port);
ok( $neighbour_after_client && ( $neighbour_after_status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the unrelated neighbour service still accepts WebSocket upgrades after the crash' );
close $neighbour_after_client if $neighbour_after_client;

if ( defined $neighbour_pid && !process_exited($neighbour_pid) ) {
    terminate_process( $neighbour_pid, 'KILL' );
    my $neighbour_deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
    while ( !process_exited($neighbour_pid) && clock_gettime(CLOCK_MONOTONIC) < $neighbour_deadline ) {
        sleep 0.05;
    }
    if ( process_exited($neighbour_pid) ) {
        wait_process($neighbour_pid);
        $neighbour_pid = undef;
    }
}
if ( defined $owner_pid && defined $owner_generation ) {
    _terminate_generation_matched_process(
        $owner_pid, $owner_generation, 'parent-crash companion fallback cleanup'
    );
}
remove_tree($home) if -d $home;
remove_tree($neighbour_home) if defined $neighbour_home && -d $neighbour_home;

END {
    local $?;
    my @cleanup_steps;
    for my $pid ( $driver_pid, $neighbour_pid ) {
        next if !defined $pid || $pid < 1;
        my $child_pid = $pid;
        push @cleanup_steps, sub {
            if ( !process_exited($child_pid) ) {
                terminate_process( $child_pid, 'KILL' );
                my $deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
                while ( !process_exited($child_pid) && clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
                    sleep 0.05;
                }
                die "END cleanup could not confirm owned child pid $child_pid exited within five seconds\n"
                  if !process_exited($child_pid);
            }
            wait_process($child_pid) if process_exited($child_pid);
        };
    }
    for my $generation (
        [ $owner_is_companion, $owner_pid, $owner_generation ],
        [ $neighbour_owner_is_companion, $neighbour_owner,
            $neighbour_owner_record ? $neighbour_owner_record->{generation} : undef ] ) {
        my ( $proven, $pid, $expected ) = @{$generation};
        next if !$proven || !defined $pid || !defined $expected;
        my ( $owned_pid, $owned_generation ) = ( $pid, $expected );
        push @cleanup_steps, sub {
            _terminate_generation_matched_process(
                $owned_pid, $owned_generation, "END companion fallback cleanup for pid $owned_pid"
            );
        };
    }
    push @cleanup_steps, sub { remove_tree($home) if defined $home && -d $home };
    push @cleanup_steps,
      sub { remove_tree($neighbour_home) if defined $neighbour_home && -d $neighbour_home };
    _run_cleanup_steps( \@cleanup_steps ) if @cleanup_steps;
}

# _reserve_port()
# Reserves and releases an ephemeral loopback TCP port for one fixture.
# Input: none. Output: a positive decimal port number.
sub _reserve_port {
    my $reservation = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => 0,
        Listen    => 1,
        Proto     => 'tcp',
        ReuseAddr => 0,
    ) or die "cannot reserve a test port: $!";
    my $port = $reservation->sockport;
    close $reservation or die "cannot release reserved test port: $!";
    return $port;
}

# _run_parent_driver($home, $port, $ready_file)
# Starts the real WebSocket service under a separate test-owned process.
# Inputs are the temporary home, selected port and readiness path; output is
# a flushed READY line after the WebSocket service confirms setup.
sub _run_parent_driver {
    my ( $home, $port, $ready_file ) = @_;
    local $ENV{HOME} = $home;
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $home,
        cwd             => $home,
        workspace_roots => [],
        project_roots   => [],
    );
    my $config = Developer::Dashboard::Config->for_paths($paths);
    make_path( $paths->config_root );
    $config->save_global( { web => { host => '127.0.0.1', websocket_port => $port } } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths         => $paths,
        setup_seconds => 30,
    );
    my $started = eval { $server->start; 1 };
    if ( !$started ) {
        my $error = $@ || 'start failed without an exception';
        $error =~ s/[\r\n]+/ /g;
        _write_ready( $ready_file, "ERROR $error\n" );
        return;
    }
    _write_ready( $ready_file, "READY " . $server->port . "\n" );
    while (1) { sleep 1 }
}

# _write_ready($path, $line)
# Writes one parent startup result and closes it before the test reads it.
# Inputs are a file path and one protocol line; output is true on success.
sub _write_ready {
    my ( $path, $line ) = @_;
    open my $fh, '>', $path or die "cannot open readiness file '$path': $!";
    print {$fh} $line or die "cannot write readiness file '$path': $!";
    close $fh or die "cannot close readiness file '$path': $!";
    return 1;
}

# _wait_for_ready($path, $seconds, $after_incomplete)
# Waits a bounded interval for one complete service-parent readiness result.
# Inputs are a path and positive timeout; output is a newline-terminated line
# without its newline, or undef while the record remains incomplete/times out.
# The optional callback runs after an incomplete record has been read and closed.
sub _wait_for_ready {
    my ( $path, $seconds, $after_incomplete ) = @_;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        if ( -f $path ) {
            open my $fh, '<', $path or die "cannot read readiness file '$path': $!";
            my $line = <$fh>;
            my $complete = defined $line && $line =~ /\n\z/;
            close $fh or die "cannot close readiness file '$path': $!";
            if ($complete) {
                chomp $line;
                return $line;
            }
            $after_incomplete->() if defined $line && defined $after_incomplete;
        }
        sleep 0.05;
    }
    return undef;
}

# _wait_for_listener($port, $seconds)
# Polls only the fixture's selected TCP port until an owner appears or times out.
# Inputs are a positive port and timeout; output is an array reference of PIDs.
sub _wait_for_listener {
    my ( $port, $seconds ) = @_;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    my $owners = [];
    while ( clock_gettime(CLOCK_MONOTONIC) < $deadline ) {
        $owners = _listener_owners($port);
        return $owners if @{$owners};
        sleep 0.05;
    }
    return $owners;
}

# _listener_owners($port)
# Reads OS listener ownership for one fixture port, independent of product code.
# Input is a decimal TCP port; output is a sorted array reference of PIDs.
sub _listener_owners {
    my ($port) = @_;
    return [] if !defined $port || $port !~ /\A[1-9][0-9]*\z/;
    my ( $stdout, $stderr, $exit );
    if ( $^O eq 'MSWin32' ) {
        my $command = _windows_listener_owners_command($port);
        ( $stdout, $stderr, $exit ) = capture {
            system( 'powershell.exe', '-NoProfile', '-NonInteractive', '-Command', $command );
        };
    }
    else {
        ( $stdout, $stderr, $exit ) = capture {
            system( 'lsof', '-nP', '-t', "-iTCP:$port", '-sTCP:LISTEN' );
        };
    }
    die "cannot inspect fixture listener port $port (exit $exit): $stderr"
      if $^O eq 'MSWin32'
      ? $exit != 0
      : ( $exit != 0 && ( $exit != 256 || length $stderr ) );
    my %owners = map { $_ => 1 } grep { /\A[1-9][0-9]*\z/ } split /\s+/, $stdout;
    return [ sort { $a <=> $b } keys %owners ];
}

# _windows_listener_owners_command($port)
# Builds a PowerShell query for one TCP listener port. Input is a validated
# positive port; output treats only the exact no-listener query result as an
# empty owner set and writes every other inspection error to stderr with a
# nonzero process status.
sub _windows_listener_owners_command {
    my ($port) = @_;
    die "invalid Windows listener port\n" if !defined $port || $port !~ /\A[1-9][0-9]*\z/;
    return "try { Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction Stop | ForEach-Object { \$_.OwningProcess } } catch { if (\$_.CategoryInfo.Category -eq 'ObjectNotFound' -and (\$_.FullyQualifiedErrorId -like 'CmdletizationQuery_NotFound_*,Get-NetTCPConnection' -or \$_.FullyQualifiedErrorId -eq 'CmdletizationQuery_NotFound,Get-NetTCPConnection')) { exit 0 }; [Console]::Error.WriteLine(\$_); exit 1 }";
}

# _process_record($pid)
# Reads one OS process parent and generation token without product code.
# Input is a positive PID; output is { ppid, generation } or undef if absent.
sub _process_record {
    my ($pid) = @_;
    return undef if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    if ( $^O eq 'linux' ) {
        my $fh;
        if ( !open $fh, '<', "/proc/$pid/stat" ) {
            return undef if !-d "/proc/$pid";
            die "cannot read live process record /proc/$pid/stat: $!";
        }
        my $stat = do { local $/; <$fh> };
        close $fh or die "cannot close /proc/$pid/stat: $!";
        my ($tail) = defined $stat ? $stat =~ /\A\d+ \(.*\) (.*)\z/s : ();
        my @field = split ' ', $tail // q{};
        if ( @field < 20 || $field[1] !~ /\A\d+\z/ || $field[19] !~ /\A\d+\z/ ) {
            return undef if !-d "/proc/$pid";
            die "malformed live process record /proc/$pid/stat for pid $pid\n";
        }
        return { ppid => 0 + $field[1], generation => $field[19] };
    }
    if ( $^O eq 'MSWin32' ) {
        my $command = "try { \$p = Get-CimInstance Win32_Process -Filter 'ProcessId = $pid' -ErrorAction Stop; if (\$null -eq \$p) { [Console]::Out.WriteLine('ABSENT') } else { \$created = [datetime]\$p.CreationDate; [Console]::Out.WriteLine(([string][int]\$p.ParentProcessId) + '|' + \$created.ToUniversalTime().Ticks) } } catch { [Console]::Error.WriteLine(\$_); exit 1 }";
        my ( $stdout, $stderr, $exit ) = capture {
            system( 'powershell.exe', '-NoProfile', '-NonInteractive', '-Command', $command );
        };
        return _parse_process_record_output( $pid, 'windows', $stdout, $stderr, $exit );
    }
    my ( $stdout, $stderr, $exit ) = capture {
        system( 'ps', '-p', $pid, '-o', 'ppid=', '-o', 'lstart=' );
    };
    return _parse_process_record_output( $pid, 'ps', $stdout, $stderr, $exit );
}

# _parse_process_record_output($pid, $platform, $stdout, $stderr, $exit)
# Parses one platform's process-query result and distinguishes confirmed
# absence from command failure or malformed output. Inputs are the queried PID,
# platform parser name, captured output and raw wait status; output is a process
# record or undef only for a confirmed absence.
sub _parse_process_record_output {
    my ( $pid, $platform, $stdout, $stderr, $exit ) = @_;
    die "invalid process inspection pid\n" if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    die "unsupported process inspection platform\n"
      if !defined $platform || ( $platform ne 'windows' && $platform ne 'ps' );
    $stdout //= q{};
    $stderr //= q{};
    return undef
      if $platform eq 'ps'
      && defined $exit
      && ( $exit >> 8 ) == 1
      && ( $exit & 127 ) == 0
      && !length($stdout)
      && !length($stderr);
    die "cannot inspect process $pid (exit $exit): $stderr"
      if !defined $exit || $exit != 0 || length($stderr);
    if ( $platform eq 'windows' ) {
        return undef if $stdout =~ /\AABSENT\r?\n?\z/;
        my ( $ppid, $generation ) = $stdout =~ /\A\s*(\d+)\|([^\r\n]+)\s*\z/;
        die "malformed process inspection output for pid $pid\n"
          if !defined $ppid || !defined $generation;
        return { ppid => 0 + $ppid, generation => $generation };
    }
    return undef if !length $stdout && !length($stderr // q{});
    my ( $ppid, $generation ) = $stdout =~ /\A\s*(\d+)\s+(.+?)\s*\z/s;
    die "malformed process inspection output for pid $pid\n"
      if !defined $ppid || !defined $generation;
    return { ppid => 0 + $ppid, generation => $generation };
}

# _run_cleanup_steps($steps)
# Runs every owned cleanup action, collecting failures so one error cannot
# prevent later child reaping or temporary-directory removal. Input is an
# array reference of cleanup callbacks; output is true on success or a
# combined diagnostic after all callbacks have been attempted.
sub _run_cleanup_steps {
    my ($steps) = @_;
    die "cleanup steps must be an array reference\n" if ref($steps) ne 'ARRAY';
    my @errors;
    for my $index ( 0 .. $#$steps ) {
        my $step = $steps->[$index];
        die "cleanup step $index is not callable\n" if ref($step) ne 'CODE';
        my $completed = eval {
            $step->();
            1;
        };
        if ( !$completed ) {
            my $error = $@ || "cleanup step $index failed without an error\n";
            chomp $error;
            push @errors, "step $index: $error";
        }
    }
    die "cleanup failed after all steps were attempted: " . join( '; ', @errors ) . "\n"
      if @errors;
    return 1;
}

# _is_descendant($pid, $ancestor)
# Walks parent IDs to prove a process belongs to the service parent.
# Inputs are positive PIDs; output is true only for the ancestor or a descendant.
sub _is_descendant {
    my ( $pid, $ancestor ) = @_;
    return 0 if !defined $pid || !defined $ancestor;
    my %seen;
    my $at = $pid;
    for ( 1 .. 32 ) {
        return 1 if $at == $ancestor;
        return 0 if $seen{$at}++;
        my $record = _process_record($at) or return 0;
        return 0 if $record->{ppid} <= 1;
        $at = $record->{ppid};
    }
    return 0;
}

# _terminate_generation_matched_process($pid, $generation, $label, $operations)
# Waits for one recorded companion generation to disappear without signalling a
# descendant through a check-then-signal PID race. Inputs are a positive PID,
# captured generation, diagnostic label and optional test callbacks; output is
# true on confirmed absence/PID reuse, and a bounded cleanup failure is raised
# while the exact generation remains alive.
sub _terminate_generation_matched_process {
    my ( $pid, $generation, $label, $operations ) = @_;
    die "invalid process id for $label\n"
      if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
    die "missing process generation for $label\n"
      if !defined $generation || !length $generation;
    die "missing cleanup label\n" if !defined $label || !length $label;
    $operations = {} if !defined $operations;
    die "invalid cleanup operations for $label\n" if ref($operations) ne 'HASH';

    my $record_cb = $operations->{record} // \&_process_record;
    my $clock_cb = $operations->{clock} // sub { return clock_gettime(CLOCK_MONOTONIC) };
    my $sleep_cb = $operations->{sleep} // \&sleep;
    my $timeout = $operations->{timeout} // 5;
    my $poll_interval = $operations->{poll_interval} // 0.05;
    die "invalid cleanup timeout for $label\n"
      if $timeout !~ /\A(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)\z/ || $timeout <= 0;
    die "invalid cleanup poll interval for $label\n"
      if $poll_interval !~ /\A(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)\z/ || $poll_interval <= 0;

    my $initial = $record_cb->($pid);
    return 1 if !defined $initial;
    die "malformed process record for $label pid $pid\n"
      if ref($initial) ne 'HASH' || !defined $initial->{generation}
        || !length $initial->{generation};
    return 1 if $initial->{generation} ne $generation;

    my $deadline = $clock_cb->() + $timeout;
    while (1) {
        my $current = $record_cb->($pid);
        return 1 if !defined $current;
        die "malformed process record for $label pid $pid\n"
          if ref($current) ne 'HASH' || !defined $current->{generation}
            || !length $current->{generation};
        return 1 if $current->{generation} ne $generation;
        my $now = $clock_cb->();
        die "$label generation $generation remained alive after $timeout seconds; no safe atomic signal is available, so it was left untouched\n"
          if $now >= $deadline;
        my $remaining = $deadline - $now;
        $sleep_cb->( $remaining < $poll_interval ? $remaining : $poll_interval );
    }
}

__END__

=head1 NAME

t/1255-issue595-parent-crash-native.t - prove native companion cleanup after parent death

=head1 PURPOSE

This Issue 595 pin first checks the native control-pipe EOF contract, including open pipes, clean writer closure, buffered data at hangup, invalid stdin, and a poll error. It then launches a separate service parent process, confirms the WebSocket companion owns the listener, and forcibly terminates that parent. It checks that the exact companion generation and listener disappear within one ten-second deadline while an unrelated process survives.

=head1 WHY IT EXISTS

The companion process must be independently owned and must detect parent death through control-channel EOF. Unread post-startup bytes remain an explicit error; a closed or invalid descriptor and terminal poll error count as EOF so the companion cannot remain alive after its parent disappears. A Linux-only procfs test cannot prove this lifecycle on macOS or Windows, and an ordinary stop test cannot reveal an orphan after the parent crashes.

=head1 WHEN TO USE

Run this file while changing companion startup, process identity, control-channel ownership, parent-death detection, or shutdown.

=head1 HOW TO USE

  d2 exec prove -blv t/1255-issue595-parent-crash-native.t

The test first leaves a readiness record incomplete, then uses a test-only
callback to append the newline only after the poller observes and closes that
incomplete record. The helper polls again and returns only the complete line.
It also starts its own service driver and one unrelated neighbour process. It
inspects only the selected listener port and terminates only its exact fixture
process IDs. Companion fallback cleanup waits up to five seconds for the exact
captured generation to disappear naturally after parent death; it does not
signal a descendant by PID because the supported platforms do not provide an
atomic cross-platform generation-bound signal. If that generation remains, the
test fails loudly and leaves it untouched. A different generation at the same
PID is treated as reuse only after a valid process record proves the change.
Process-query errors and malformed output fail rather than masquerading as
absence. For the Unix C<ps> query, exit status one with empty stdout and stderr
means the requested PID has disappeared; other non-zero statuses still fail.
Direct driver and neighbour processes are owned children, so END cleanup
terminates and waits for those exact child processes before reaping. Its
C<END> cleanup attempts every child, generation and temporary-directory action
even if an earlier action fails, then reports the collected cleanup errors.
The block preserves the test runner exit status while doing that cleanup.

=head1 WHAT USES IT

The native Issue 595 workflow runs this pin on Linux, macOS, and Windows. Unix uses lsof plus process records; Windows uses Get-NetTCPConnection and CIM process records. On Windows, only an ObjectNotFound result with one of the two known no-listener Get-NetTCPConnection identifiers means an empty owner list. Missing cmdlets and other PowerShell inspection failures are printed and fail the pin.

=head1 EXAMPLES

Run only the native parent-crash pin:

  d2 exec prove -blv t/1255-issue595-parent-crash-native.t

Run it with the Issue 595 control-channel protocol pin:

  d2 exec prove -blv t/1254-issue595-control-protocol.t t/1255-issue595-parent-crash-native.t

=head1 LIMITS

This pin proves listener ownership and parent-crash cleanup. It does not prove companion-crash detection, malformed control-frame handling, authentication, WebSocket TLS, or the complete threadless command round trip. Those claims require their own Issue 595 pins.

=cut
