use strict;
use warnings;

# Issue 547 diagnostic watcher, diagnostic branch only.
#
# A separate process, spawned by the diagnostic test at arm
# time, holding the console handles on purpose. Every five
# seconds it echoes new marker-log lines and a process
# snapshot into the proof console as TAP comments, so the
# harness fail-safe (three minutes with no output) never
# fires blind. It bounds the run itself: a join hang, an exit
# hang, a clean exit with a pipe holder standing, or the
# total cap each end with thread evidence, stacks where the
# box carries a debugger, the steward ended first and
# observed, and only then the test process if it still stands.

use File::Spec;
use Time::HiRes ();

my ( $test_pid, $log_path ) = @ARGV;
die "usage: watcher TEST_PID LOG\n" if !$test_pid || !$log_path;

$| = 1;
my $started   = Time::HiRes::time();
my $is_win    = $^O eq 'MSWin32';
my %seen_at;
my %own_steward;

# An exited test can stand as a zombie while prove waits on
# the pipe, and a Windows process with no threads has exited
# whatever the table says. Neither is alive.
sub _test_alive {
    my ($proc) = @_;
    return 0 if !$proc;
    return 0 if $proc->{cmd} =~ /<defunct>/;
    return 0 if $proc->{threads} =~ /\A0\z/;
    return 1;
}
my $log_lines = 0;
my $ps_path;

sub _now {
    my $t = Time::HiRes::time();
    my @g = gmtime( int $t );
    return sprintf '%04d-%02d-%02dT%02d:%02d:%02d.%03dZ',
      $g[5] + 1900, $g[4] + 1, $g[3], $g[2], $g[1], $g[0],
      int( ( $t - int $t ) * 1000 );
}

sub say_line {
    my ($text) = @_;
    $text =~ s/\s+\z//;
    print '# DIAG547 ' . _now() . " $text\n";
    return;
}

sub _write_ps {
    return $ps_path if $ps_path;
    $ps_path = $log_path . '.ps1';
    open my $fh, '>', $ps_path or return undef;
    print {$fh} <<'PS';
param([string]$Mode, [int]$TargetPid)
$ErrorActionPreference = 'SilentlyContinue'
if ($Mode -eq 'snapshot') {
  Get-CimInstance Win32_Process -Filter "Name='perl.exe' OR Name='node.exe' OR Name='cmd.exe'" | ForEach-Object {
    $cmd = [string]$_.CommandLine
    if ($cmd.Length -gt 320) { $cmd = $cmd.Substring(0,320) }
    "PROC pid=$($_.ProcessId) parent=$($_.ParentProcessId) name=$($_.Name) threads=$($_.ThreadCount) cmd=$cmd"
  }
} elseif ($Mode -eq 'threads') {
  Get-CimInstance Win32_Thread -Filter "ProcessHandle='$TargetPid'" | ForEach-Object {
    "THREAD handle=$($_.Handle) state=$($_.ThreadState) waitreason=$($_.ThreadWaitReason) start=$($_.StartAddress) user=$($_.UserModeTime) kernel=$($_.KernelModeTime)"
  }
  $p = Get-Process -Id $TargetPid
  if ($p) { "PROCESS handles=$($p.HandleCount) threads=$($p.Threads.Count) cpu=$($p.CPU) ws=$($p.WorkingSet64)" }
} elseif ($Mode -eq 'stacks') {
  $cdb = (Get-Command cdb.exe).Source
  if (-not $cdb) {
    foreach ($c in @('C:\Program Files (x86)\Windows Kits\10\Debuggers\x64\cdb.exe','C:\Program Files\Windows Kits\10\Debuggers\x64\cdb.exe','C:\D2Tools\cdb.exe','C:\D2Tools\Debuggers\x64\cdb.exe')) {
      if (Test-Path $c) { $cdb = $c; break }
    }
  }
  $dump = (Get-Command procdump64.exe).Source
  if (-not $dump) { $dump = (Get-Command procdump.exe).Source }
  if (-not $dump) {
    foreach ($c in @('C:\D2Tools\procdump64.exe','C:\D2Tools\procdump.exe','C:\Sysinternals\procdump64.exe')) {
      if (Test-Path $c) { $dump = $c; break }
    }
  }
  "STACKTOOLS cdb=$cdb procdump=$dump"
  if ($cdb) {
    $out = [IO.Path]::Combine([IO.Path]::GetTempPath(), "issue547-cdb-$TargetPid.txt")
    $proc = Start-Process -FilePath $cdb -ArgumentList @('-p',"$TargetPid",'-c','~*k; q') -NoNewWindow -PassThru -RedirectStandardOutput $out -RedirectStandardError "$out.err"
    if (-not $proc.WaitForExit(40000)) { $proc.Kill(); "CDB timed out at 40 seconds and was ended" }
    if (Test-Path $out) { Get-Content $out -TotalCount 400 | ForEach-Object { "CDB $_" } }
    if (Test-Path "$out.err") { Get-Content "$out.err" -TotalCount 40 | ForEach-Object { "CDBERR $_" } }
  } elseif ($dump) {
    $out = [IO.Path]::Combine([IO.Path]::GetTempPath(), "issue547-$TargetPid.dmp")
    $proc = Start-Process -FilePath $dump -ArgumentList @('-accepteula','-ma',"$TargetPid",$out) -NoNewWindow -PassThru
    if (-not $proc.WaitForExit(40000)) { $proc.Kill(); "PROCDUMP timed out at 40 seconds" }
    if (Test-Path $out) { "PROCDUMP dump=$out bytes=$((Get-Item $out).Length) (binary, not console evidence)" }
  } else {
    "STACKTOOLS none on this box: no cdb, no procdump; thread states above are the stack evidence available"
  }
}
PS
    close $fh;
    return $ps_path;
}

sub _run_ps {
    my ( $mode, $pid ) = @_;
    my $ps = _write_ps() or return ();
    my $cmd = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "'
      . $ps . '" -Mode ' . $mode . ' -TargetPid ' . ( $pid // 0 ) . ' 2>&1';
    my @lines = qx($cmd);
    chomp @lines;
    return grep { length $_ } @lines;
}

sub snapshot {
    if ($is_win) { return _run_ps( 'snapshot', 0 ) }
    my @lines;
    for my $line ( qx(ps -eo pid=,ppid=,comm=,args= 2>/dev/null) ) {
        chomp $line;
        next if $line !~ /\A\s*(\d+)\s+(\d+)\s+(\S+)\s+(.*)\z/;
        my ( $pid, $parent, $name, $cmd ) = ( $1, $2, $3, $4 );
        next if $name !~ /perl|node/;
        push @lines, "PROC pid=$pid parent=$parent name=$name threads=? cmd=$cmd";
    }
    return @lines;
}

sub _parse {
    my (@lines) = @_;
    my @procs;
    for my $line (@lines) {
        next if $line !~ /\APROC pid=(\d+) parent=(\d+) name=(\S+) threads=(\S+) cmd=(.*)\z/;
        push @procs,
          { pid => $1, parent => $2, name => $3, threads => $4, cmd => $5 };
    }
    return @procs;
}

sub _kill_pid {
    my ( $pid, $why ) = @_;
    say_line("KILL pid=$pid $why");
    if ($is_win) { system( 'taskkill', '/PID', $pid, '/F' ) }
    else         { kill 9, $pid }
    return;
}

sub _echo_log {
    open my $fh, '<', $log_path or return;
    my @lines = <$fh>;
    close $fh;
    for my $line ( @lines[ $log_lines .. $#lines ] ) {
        chomp $line;
        say_line("LOG $line");
        for my $name (
            qw(JOIN-BEGIN JOIN-END MAIN-DONE END-FIRST END-LAST ENGINE VERSIONS))
        {
            $seen_at{$name} //= Time::HiRes::time() if $line =~ /\b\Q$name\E\b/;
        }
    }
    $log_lines = scalar @lines;
    return;
}

sub _finish {
    my ( $verdict, @procs ) = @_;
    say_line("VERDICT $verdict");
    _echo_log();
    say_line( 'MARKERS '
          . join( ' ', map { "$_=" . ( $seen_at{$_} ? 'seen' : 'absent' ) }
            qw(JOIN-BEGIN JOIN-END MAIN-DONE END-FIRST END-LAST) ) );
    say_line($_) for map { "FINAL $_" } snapshot();
    my ($test) = grep { $_->{pid} == $test_pid } @procs;

    if ( _test_alive($test) && $is_win ) {
        say_line($_) for _run_ps( 'threads', $test_pid );
        say_line($_) for _run_ps( 'stacks',  $test_pid );
    }

    # The steward first, alone, and observed: if it was the
    # sole pipe holder, that separation is the evidence.
    my @stewards = grep { $own_steward{ $_->{pid} } } @procs;
    if (@stewards) {
        _kill_pid( $_->{pid}, 'steward first, alone' ) for @stewards;
        sleep 10;
        say_line('AFTER-STEWARD-KILL snapshot follows');
        say_line($_) for snapshot();
        @procs = _parse( snapshot() );
    }
    else {
        say_line('no steward standing at verdict');
    }

    if ( _test_alive( ( grep { $_->{pid} == $test_pid } @procs )[0] ) ) {
        _kill_pid( $test_pid, 'test process still standing after evidence' );
        sleep 5;
    }

    # Any child of the test still standing would hold the
    # console pipe past this watcher; name and end it so prove
    # returns with the evidence instead of a blind fail-safe.
    for my $proc ( _parse( snapshot() ) ) {
        next if $proc->{parent} != $test_pid || $proc->{pid} == $$;
        _kill_pid( $proc->{pid}, "test child still standing: $proc->{cmd}" );
    }
    say_line('WATCHER-DONE');
    return;
}

say_line("watcher pid=$$ test=$test_pid log=$log_path windows=$is_win");
my $gone_since;
my $last_full = 0;
while (1) {
    _echo_log();
    my @lines = snapshot();
    my @procs = _parse(@lines);
    my ($test) = grep { $_->{pid} == $test_pid } @procs;
    my $now = Time::HiRes::time();

    if ( $now - $last_full >= 30 ) {
        $last_full = $now;
        say_line($_) for @lines;
    }
    # Only a steward first seen as this test's own child is
    # ever named or ended; other runs on the box keep theirs.
    for my $proc (@procs) {
        $own_steward{ $proc->{pid} } = 1
          if $proc->{parent} == $test_pid && $proc->{cmd} =~ /TempSteward/;
    }
    my @stewards = map { $_->{pid} } grep { $own_steward{ $_->{pid} } } @procs;
    $test = undef if !_test_alive($test);
    my @children =
      map { $_->{pid} } grep { $_->{parent} == $test_pid && $_->{pid} != $$ } @procs;
    say_line( 'STATE test=' . ( $test ? "alive threads=$test->{threads}" : 'gone' )
          . ' stewards=' . ( join( ',', @stewards ) || 'none' )
          . ' children=' . ( join( ',', @children ) || 'none' )
          . ' elapsed=' . int( $now - $started ) . 's' );

    if ( $seen_at{'JOIN-BEGIN'} && !$seen_at{'JOIN-END'}
        && $now - $seen_at{'JOIN-BEGIN'} >= 60 )
    {
        _finish(
            'JOIN-HANG: _eng_join_all never returned; a worker thread never exited (callback or interpreter teardown)',
            @procs );
        last;
    }
    if ( $seen_at{'MAIN-DONE'} && $test
        && $now - $seen_at{'MAIN-DONE'} >= 60 )
    {
        _finish(
            'EXIT-HANG: join returned, done_testing returned, process still standing; END markers above place it in the drain, global destruction or atexit',
            @procs );
        last;
    }
    if ( !$test ) {
        $gone_since //= $now;
        if ( $now - $gone_since >= 15 ) {
            _finish(
                'TEST-EXITED: the test process is gone; anything standing below held the console pipe, or the exit was clean',
                @procs );
            last;
        }
    }
    else {
        $gone_since = undef;
    }
    if ( $now - $started >= 420 ) {
        _finish( 'TOTAL-CAP: seven minutes without a verdict road', @procs );
        last;
    }
    sleep 5;
}

__END__

=head1 NAME

issue547-diag-watcher.pl - external watcher for the issue 547 Windows exit diagnostic

=head1 PURPOSE

Echo markers and process snapshots into the proof console,
bound the diagnostic run, capture thread states and stacks
where a debugger exists, and end the steward before the test.

=head1 WHY IT EXISTS

The Windows pin process hangs after its plan and the harness
fail-safe kills it blind. A watcher holding the console turns
that blind kill into named evidence.

=head1 WHEN TO USE

Only on the diagnostic branch, spawned by the diagnostic test.

=head1 HOW TO USE

Spawned by Local::Issue547Diag with the test pid and log path.

=head1 WHAT USES IT

The diagnostic copy of the issue 547 pin file.

=head1 EXAMPLES

JOIN-HANG names a worker thread that never exited; EXIT-HANG
with END-LAST seen names global destruction or atexit;
TEST-EXITED with a steward standing names the pipe road.

=cut
