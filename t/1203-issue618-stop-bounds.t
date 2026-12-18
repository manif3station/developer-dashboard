use strict;
use warnings;

# Issue 618, stacked on 479 head 81e50c30, prep only: re-run at
# the merged 479 head before implementation, per the ticket.
# Availability only; the 479 proven-identity ruling stands in
# full and nothing here may widen a sweep or signal an unproven
# pid to save time.
#
# Pinned seam, for Ryan's ruling before implementation: one
# shared bounded external-command road in ProcessSupervision.
# $STOP_DEADLINE, when set, is the ONE absolute wall-clock
# deadline (Time::HiRes time) every stop command and scan is
# charged to. The driver sets only it, never RuntimeManager's
# old $_SIGNAL_DEADLINE, so a road reading a second deadline
# reds. $EXTERNAL_COMMAND_SECONDS is the
# production per-command bound when no deadline stands. Without
# a scaled seam a hung-command pin can only wait out production
# minutes or guess the constant, so the seam is named here
# rather than discovered. The 180 second shared ceiling in the
# ticket lives nowhere in the product today (15 second burst
# waits are a different thing): these pins judge that commands
# and scans obey whatever shared deadline the stop sets and
# that the production per-command default is small. Ryan's
# ruling now stands: 180 seconds, RuntimeManager, shared, so
# $Developer::Dashboard::RuntimeManager::STOP_CEILING_SECONDS
# is 180, stop_all sets one deadline both phases inherit, and
# nested bursts never reset it. Coverage is dead globally per
# 18 Dec 2026, not held.
#
# Every hung cell runs in a child driver under a hard parent
# timeout, so a product hang reds a cell and never hangs a leg.
# The fake taskkill/PowerShell hangs 20 seconds; a bounded road
# answers inside its 2 second deadline plus grace. Windows
# decides the taskkill cells for real (batch fake); POSIX runs
# the same cells with is_windows simulated and a shell fake,
# which judges the bound but not Windows process teardown.
# Named Windows bound (Iris attack): a bare system('taskkill')
# may never run a .bat fake through CreateProcess, so the
# invoked premises red loudly there until every leaf routes
# through its command seam; that red is evidence, not a skip.

use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use IPC::Open3 qw(open3);
use POSIX qw(WNOHANG);
use Time::HiRes qw(time sleep);
use lib 'lib';

my $tmp = tempdir( CLEANUP => 1 );
my $win = $^O eq 'MSWin32';
my $fakebin = File::Spec->catdir( $tmp, 'bin' );
mkdir $fakebin or die $!;
my $fake = File::Spec->catfile( $fakebin, $win ? 'taskkill.bat' : 'taskkill' );
my $log  = File::Spec->catfile( $tmp, 'invoked.log' );

sub _write {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or die "$path: $!";
    print {$fh} $text;
    close $fh or die $!;
}

if ($win) {
    _write( $fake, join "\r\n",
        '@echo off',
        'echo %* >> "%FAKE618_LOG%"',
        'if "%FAKE618_MODE%"=="hang" ping -n 21 127.0.0.1 >nul',
        'if "%FAKE618_MODE%"=="slow" ping -n 2 127.0.0.1 >nul',
        'if "%FAKE618_MODE%"=="fail" exit /b 1',
        "if \"%FAKE618_MODE%\"==\"rows\" echo 618001\t1\t123456",
        'exit /b 0', '' );
}
else {
    _write( $fake, <<'SH' );
#!/bin/sh
echo "PID=$$ $@" >> "$FAKE618_LOG"
case "$FAKE618_MODE" in
  hang) exec sleep 20 ;;
  slow) sleep 1 ;;
  fail) echo "ERROR: access denied" >&2; exit 1 ;;
  rows) printf '618001\t1\t123456\n' ;;
esac
exit 0
SH
    chmod 0755, $fake or die $!;
}

for my $name (qw(ps netstat lsof powershell ss)) {
    my $path = File::Spec->catfile( $fakebin, $win ? "$name.bat" : $name );
    open my $in, '<', $fake or die $!; local $/; my $body = <$in>; close $in;
    _write( $path, $body ); chmod 0755, $path;
}
my $driver = File::Spec->catfile( $tmp, 'driver.pl' );
_write( $driver, <<'PERL' );
use strict;
use warnings;
use Time::HiRes qw(time);
my ( $cell, $fake ) = @ARGV;
require Developer::Dashboard::RuntimeManager;
require Developer::Dashboard::CollectorRunner;
require Developer::Dashboard::CommandRunner;
require Developer::Dashboard::ProcessSupervision;
no warnings 'redefine';
*Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
*Developer::Dashboard::RuntimeManager::_taskkill_command = sub { $fake };
*Developer::Dashboard::RuntimeManager::_powershell_command = sub { $fake };
*Developer::Dashboard::RuntimeManager::_pid_is_running = sub { 1 };
*Developer::Dashboard::CollectorRunner::_taskkill_command = sub { $fake };
my $proof = $ENV{FAKE618_PROOF} ? 1 : 0;
*Developer::Dashboard::CollectorRunner::_signal_proof_holds = sub { $proof };
*Developer::Dashboard::CommandRunner::_signal_proof_holds = sub { $proof };
my $span = $ENV{FAKE618_DEADLINE};
if ( defined $span ) {
    my $when = time() + $span;
    $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE = $when;
}
$Developer::Dashboard::ProcessSupervision::EXTERNAL_COMMAND_SECONDS = $ENV{FAKE618_PERCOMMAND} if defined $ENV{FAKE618_PERCOMMAND};
*Developer::Dashboard::CommandRunner::is_windows = sub { 1 };
my @warnings;
$SIG{__WARN__} = sub { push @warnings, @_ };
my $rt = bless {}, 'Developer::Dashboard::RuntimeManager';
my $cr = bless {}, 'Developer::Dashboard::CollectorRunner';
my $t0 = time();
my $result = eval {
    if ( $cell eq 'send' ) { $rt->_send_signal( 'KILL', 618001 ) }
    elsif ( $cell eq 'exact' ) { $rt->_kill_exact_pids( 618001 .. 618008 ) }
    elsif ( $cell eq 'collector' ) {
        $cr->_signal_proven( 'TASKKILL', 618001, { kind => 'x' } ) }
    elsif ( $cell eq 'command' ) {
        Developer::Dashboard::CommandRunner::_signal_proven(
            'TASKKILL', 618001, { kind => 'x' } ) }
    elsif ( $cell eq 'tree' ) {
        my $rows = $rt->_windows_process_tree_rows;
        $rows ? scalar @{$rows} : 'undef' }
    elsif ( $cell eq 'ps' ) { scalar $rt->_ps_processes }
    elsif ( $cell eq 'default' ) {
        my $v = $Developer::Dashboard::ProcessSupervision::EXTERNAL_COMMAND_SECONDS;
        defined $v ? $v : 'undef' }
    elsif ( $cell eq 'ceiling' ) {
        my @seen;
        *Developer::Dashboard::RuntimeManager::stop_web = sub { push @seen, $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE; undef };
        *Developer::Dashboard::RuntimeManager::stop_collectors = sub { push @seen, $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE; () };
        my $before = time(); $rt->stop_all;
        !defined $seen[0] ? 'undef' : sprintf( '%d/%d', int( $seen[0] - $before + 0.5 ), ( defined $seen[1] && $seen[1] == $seen[0] ) ? 1 : 0 ) }
    elsif ( $cell eq 'constant' ) { $Developer::Dashboard::RuntimeManager::STOP_CEILING_SECONDS // 'undef' }
    elsif ( $cell eq 'ajax' ) {
        *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { ( { pid => 618001, file => '/nonexistent618' } ) };
        *Developer::Dashboard::RuntimeManager::_record_proves_pid = sub { 1 };
        $rt->_terminate_recorded_ajax_trees }
    elsif ( $cell eq 'netstat' ) { scalar $rt->_listener_pids_for_port_via_netstat(7890) }
    elsif ( $cell eq 'lsof' ) { scalar $rt->_listener_pids_for_port_via_lsof(7890) }
    elsif ( $cell eq 'cmdcensus' ) { my $r = Developer::Dashboard::CommandRunner::_process_census_rows(); $r ? scalar @{$r} : 'undef' }
    elsif ( $cell eq 'colcensus' ) {
        *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { undef };
        my $r = $cr->_process_group_census_rows; $r ? scalar @{$r} : 'undef' }
    elsif ( $cell eq 'posixps' ) {
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        scalar $rt->_ps_processes }
    elsif ( $cell eq 'title' ) {
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        *Developer::Dashboard::RuntimeManager::_procfs_available = sub { 0 };
        my $t = $rt->_read_process_title(618001); defined $t ? length $t : 'undef' }
    else { die "unknown cell $cell" }
};
my $err = $@ || '';
$err =~ s/\s+/ /g;
open my $ofh, '>>', $ENV{FAKE618_OUT} or die $!;
print {$ofh} "ELAPSED=", sprintf("%.2f", time()-$t0), " RESULT=", ( defined $result ? $result : 'undef' ), " ERR=$err WARN=@warnings\n";
close $ofh;
PERL

my @drivers;
END { kill 9, grep { $_ } @drivers }

sub _run {
    my ( $cell, %env ) = @_;
    unlink $log;
    my $out = File::Spec->catfile( $tmp, 'out.txt' );
    unlink $out;
    local %ENV = %ENV;
    $ENV{FAKE618_LOG}   = $log;
    $ENV{FAKE618_OUT}   = $out;
    $ENV{FAKE618_PROOF} = 1;
    $ENV{PATH} = join( $win ? ';' : ':', $fakebin, $ENV{PATH} || '' );
    delete $ENV{FAKE618_DEADLINE};
    $ENV{$_} = $env{$_} for keys %env;
    open my $ofh, '>', File::Spec->devnull or die $!;
    my $started = time();
    my $pid = open3( my $in, $ofh, $ofh, $^X, '-Ilib', $driver, $cell, $fake );
    push @drivers, $pid;
    close $in;
    my $finished = 0;
    while ( time() - $started < 12 ) {
        my $r = waitpid( $pid, WNOHANG );
        if ( $r == $pid || $r == -1 ) { $finished = 1; last }
        sleep 0.05;
    }
    my $elapsed = time() - $started;
    if ( !$finished ) { kill 9, $pid; waitpid( $pid, 0 ) }
    @drivers = grep { $_ != $pid } @drivers;
    close $ofh;
    my $text = '';
    if ( open my $fh, '<', $out ) { local $/; $text = <$fh> || '' }
    my $invoked = '';
    if ( open my $fh, '<', $log ) { local $/; $invoked = <$fh> || '' }
    my ($result) = $text =~ /RESULT=(\S+)/;
    my ($inside) = $text =~ /ELAPSED=([0-9.]+)/;
    my ($err)    = $text =~ /ERR=(.*?) WARN=/s;
    return { finished => $finished, elapsed => $elapsed, result => $result,
             err => $err || '', text => $text, invoked => $invoked, inside => $inside };
}

sub _bounded {
    my ( $r, $name ) = @_;
    ok( $r->{finished} && defined $r->{inside} && $r->{inside} < 4,
        "$name: returns inside the shared deadline plus grace" )
      or diag "finished=$r->{finished} elapsed=$r->{elapsed} text=$r->{text}";
}

# Controls first: a normal command still works and is fast, so
# refusing or abandoning everything cannot pass.
for my $cell (qw(send collector command)) {
    my $r = _run( $cell, FAKE618_MODE => 'ok' );
    ok( $r->{finished} && defined $r->{inside} && $r->{inside} < 2, "$cell control: normal stop fast" );
    is( $r->{result}, 1, "$cell control: send reported" );
    like( $r->{invoked}, qr/618001/, "$cell control: taskkill really invoked" );
}
{
    my $r = _run( 'exact', FAKE618_MODE => 'ok' );
    is( $r->{result}, 8, 'exact control: eight pids ended' );
    my $t = _run( 'tree', FAKE618_MODE => 'rows' );
    is( $t->{result}, 1, 'tree control: listing read' );
    my $s = _run( 'send', FAKE618_MODE => 'slow', FAKE618_DEADLINE => 4 );
    is( $s->{result}, 1, 'boundary: a command finishing before the deadline succeeds' );
}

# Hung taskkill at every leaf.
for my $cell (qw(send collector command)) {
    my $r = _run( $cell, FAKE618_MODE => 'hang', FAKE618_DEADLINE => 2 );
    _bounded( $r, "$cell hung taskkill" );
    is( $r->{result}, 0, "$cell hung taskkill: truthful failure, never success" );
    ok( $r->{finished} && $r->{err} eq '', "$cell hung taskkill: reported, not fatal" );
    like( $r->{invoked}, qr/618001/, "$cell hung taskkill: premise, it really ran" );
}
{
    my $r = _run( 'exact', FAKE618_MODE => 'hang', FAKE618_DEADLINE => 2 );
    _bounded( $r, 'exact hung taskkill, eight pids' );
    is( $r->{result}, 0,
        'exact: one shared deadline, a hang per pid never multiplies' );
}

# Scans charged to the same deadline.
for my $cell (qw(tree ps)) {
    my $r = _run( $cell, FAKE618_MODE => 'hang', FAKE618_DEADLINE => 2 );
    _bounded( $r, "$cell hung table read" );
    ok( $r->{finished} && ( $r->{result} eq 'undef' || $r->{result} eq '0' ),
        "$cell hung table read: no invented rows" );
}
{
    my $r = _run( 'send', FAKE618_MODE => 'ok', FAKE618_DEADLINE => -1 );
    is( $r->{invoked}, '',
        'charged: with the shared deadline already spent, no new command starts' );
    is( $r->{result}, 0, 'charged: spent deadline is a truthful failure' );
    my $e = _run( 'exact', FAKE618_MODE => 'ok', FAKE618_DEADLINE => -1 );
    is( $e->{invoked}, '', 'charged: exact-pid road starts nothing past the deadline' );
}

# Failed KILL: reported with the survivor named, never fatal.
{
    my $r = _run( 'send', FAKE618_MODE => 'fail', FAKE618_DEADLINE => 4 );
    is( $r->{err}, '', 'failed KILL does not die' );
    is( $r->{result}, 0, 'failed KILL returns truthful failure' );
    like( $r->{text}, qr/618001/, 'failed KILL names the survivor' );
}

# Safety inside an availability ticket: time pressure never
# skips the identity gate.
for my $cell (qw(collector command)) {
    my $r = _run( $cell, FAKE618_MODE => 'ok', FAKE618_PROOF => 0,
        FAKE618_DEADLINE => 2 );
    is( $r->{invoked}, '', "$cell unproven: taskkill never invoked, deadline or not" );
    is( $r->{result}, 0, "$cell unproven: nobody signalled" );
}

{
    my $r = _run( 'default', FAKE618_MODE => 'ok' );
    ok( defined $r->{result} && $r->{result} =~ /\A\d+(?:\.\d+)?\z/
          && $r->{result} > 0 && $r->{result} <= 15,
        'production per-command bound stands and is at most 15 seconds' )
      or diag "default=$r->{result}";
}


# Iris attack: the 180 second shared ceiling itself.
{
    my $r = _run( 'constant', FAKE618_MODE => 'ok' );
    is( $r->{result}, 180, 'ceiling: RuntimeManager constant is 180 seconds' );
    my $c = _run( 'ceiling', FAKE618_MODE => 'ok' );
    like( $c->{result} || '', qr/\A(?:179|180)\/1\z/,
        'ceiling: stop_all sets one 180s deadline both phases inherit exact' )
      or diag "ceiling=$c->{result} $c->{text}";
    my $a = _run( 'ajax', FAKE618_MODE => 'ok', FAKE618_DEADLINE => -1 );
    is( $a->{invoked}, '', 'nested: ajax burst never resets a spent shared deadline' );
    is( $a->{result}, 0, 'nested: spent deadline verdict truthful' );
}

# Census roads beyond the first five, hung at capture level.
for my $cell (qw(netstat lsof cmdcensus colcensus posixps title)) {
    my $r = _run( $cell, FAKE618_MODE => 'hang', FAKE618_DEADLINE => 2 );
    _bounded( $r, "$cell hung external command" );
    like( $r->{invoked}, qr/PID=/, "$cell premise: fake really ran" );
}

# Abandoned child and per-command behaviour with no deadline.
{
    my $r = _run( 'send', FAKE618_MODE => 'hang', FAKE618_PERCOMMAND => 2 );
    _bounded( $r, 'per-command bound used, no shared deadline standing' );
    is( $r->{result}, 0, 'per-command: truthful failure' );
    my ($fpid) = $r->{invoked} =~ /PID=(\d+)/;
    ok( $fpid && !kill( 0, $fpid ), 'abandoned hung child killed and reaped, never leaked' );
    kill 9, $fpid if $fpid;
}

# Caller truth: a failed KILL leaves the stop verdict false
# and names the survivor, never claimed stopped.
{
    my $r = _run( 'ajax', FAKE618_MODE => 'fail', FAKE618_DEADLINE => 4 );
    is( $r->{result}, 0, 'caller: survivor keeps stop verdict false' );
    like( $r->{text}, qr/618001/, 'caller: survivor named in the verdict' );
}

done_testing();

__END__

=head1 NAME

t/1203-issue618-stop-bounds.t - hung stop commands and scans bounded

=head1 PURPOSE

Pins issue 618: every external stop command and process-table
scan is wall-clock bounded and charged to one shared deadline,
a failed KILL is reported truthfully instead of dying, and the
identity gate is never skipped to save time.

=head1 WHY IT EXISTS

At the 479 head a hung taskkill or table read sits outside every
bound, a failed KILL dies, and scans are uncharged to the stop
budget, so no shared ceiling is assured.

=head1 WHEN TO USE

Before releasing 618 implementation, at its hostile read, and
on any change to the signal leaves or process-table readers.
Stacked prep: re-run at the merged 479 head first.

=head1 HOW TO USE

    prove -Ilib t/1203-issue618-stop-bounds.t

=head1 WHAT USES IT

The 618 pair, the cross-pair pin attacker, and proof legs.
Windows decides the taskkill cells for real; a skip is not a pass.

=head1 EXAMPLES

A fake taskkill hanging 20 seconds under a 2 second deadline
must answer truthful failure inside the deadline plus grace,
in a child driver so a product hang reds a cell, never a leg.

=cut
