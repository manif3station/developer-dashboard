use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();

use lib "$Bin/../blib/arch";
use lib "$Bin/../blib/lib";
use lib "$Bin/../lib";

use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::SystemMenu::Runner ();
use JSON::XS ();

plan skip_all => 'replacement watcher retry checks require POSIX process control'
  if $^O eq 'MSWin32';

my ( $short_run_backoff, $short_run_timestamp ) =
  Developer::Dashboard::SystemMenu::Runner::_backoff_after_stability( 16, 100, 159 );
is( $short_run_backoff, 16,
    'backoff remains capped until the last replacement has stood for a full minute' );
ok( !defined $short_run_timestamp, 'a lost watcher stability timestamp is consumed once' );
my ( $stable_run_backoff, $stable_run_timestamp ) =
  Developer::Dashboard::SystemMenu::Runner::_backoff_after_stability( 16, 100, 160 );
is( $stable_run_backoff, 1,
    'backoff resets after a replacement stands for a full minute' );
ok( !defined $stable_run_timestamp, 'a stable watcher timestamp is cleared after its loss' );
my ($retry_after_loss) =
  Developer::Dashboard::SystemMenu::Runner::_backoff_after_stability( 2, $stable_run_timestamp, 220 );
is( $retry_after_loss, 2,
    'failed replacements do not reset backoff without a stable replacement timestamp' );

{
    my $runner = Developer::Dashboard::SystemMenu::Runner->new(
        config => { collectors => [] }, platform => 'linux',
        worker_command => [ $^X, '-e', '1' ],
        store => Local::Issue551RetryStore->new,
    );
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'sleep 300' ], {} );
    my @signals;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::terminate_process = sub {
            my ( $child, $signal ) = @_;
            push @signals, $signal;
            kill $signal, $child or die "kill $signal $child: $!";
            return 1;
        };
        ok( $runner->_stop_spawned_child($pid),
            'a replacement watcher that exits on TERM is collected' );
    }
    is_deeply( \@signals, ['TERM'],
        'cleanup does not signal KILL after the replacement pid is reaped' );
}

{
    my $note = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'watcher' );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_row = sub {
            die "temporary process identity lookup failure\n";
        };
        ok( !Developer::Dashboard::SystemMenu::Runner::_note_pid( $note, $$ ),
            'a watcher identity lookup failure refuses to publish a bare pid' );
    }
    ok( !-e $note,
        'a missing watcher identity cannot leave a recovery-blocking note' );
}

{
    my $note = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'watcher' );
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'exit 0' ], {} );
    my $until = Time::HiRes::time() + 5;
    select undef, undef, undef, 0.02
      while !Developer::Dashboard::GoRoutine::process_exited($pid)
      && Time::HiRes::time() < $until;
    _write( $note, "$pid \n" );
    ok( Developer::Dashboard::GoRoutine::process_exited($pid),
        'the bare-note recovery premise is a completed child' );
    ok( !Developer::Dashboard::SystemMenu::Runner::_note_unreadable($note),
        'an exited child with a bare pid note does not block monitor recovery' );
    my $runner = Developer::Dashboard::SystemMenu::Runner->new(
        config => { collectors => [] }, platform => 'linux',
        worker_command => [ $^X, '-e', '1' ],
        store => Local::Issue551RetryStore->new,
    );
    ok( $runner->_collect_if_exited($pid),
        'the monitor can collect an exited bare-note watcher before replacement' );
}

{
    my $collect_dir = tempdir( CLEANUP => 1 );
    my %state = (
        config => { collectors => [] }, platform => 'macos',
        worker_command => [ $^X, '-e', 'sleep 300' ], indicators => [],
        service => $$,
        map { $_ => File::Spec->catfile( $collect_dir, $_ ) }
          qw(verdict worker watcher shutdown),
    );
    $state{stopping_file} = File::Spec->catfile( $collect_dir, 'stopping' );
    $state{state} = File::Spec->catfile( $collect_dir, 'state.json' );
    $state{service_token} = Developer::Dashboard::GoRoutine::process_row($$)->{start_token};
    _write( $state{worker}, "\n" );
    _write( $state{shutdown}, "0\n" );
    _write( $state{state}, JSON::XS->new->utf8->canonical->encode( \%state ) );
    my $report = File::Spec->catfile( $collect_dir, 'order' );
    my $ready = File::Spec->catfile( $collect_dir, 'monitor-ready' );
    my $monitor_err = File::Spec->catfile( $collect_dir, 'monitor.err' );
    my $script = _write( File::Spec->catfile( $collect_dir, 'monitor.pl' ), <<'MONITOR' );
use strict;
use warnings;
require Developer::Dashboard::SystemMenu::Runner;
require Developer::Dashboard::GoRoutine;
require JSON::XS;
require Time::HiRes;
my ( $state_path, $report, $ready ) = @ARGV;
my $state = JSON::XS->new->utf8->decode(
    Developer::Dashboard::SystemMenu::Runner::_watch_state_read($state_path)
);
my $old = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'exit 0' ], {} );
my $until = Time::HiRes::time() + 5;
select undef, undef, undef, 0.02
  while !Developer::Dashboard::GoRoutine::process_exited($old)
  && Time::HiRes::time() < $until;
die "old watcher did not exit\n"
  if !Developer::Dashboard::GoRoutine::process_exited($old);
my $real_exited = \&Developer::Dashboard::GoRoutine::process_exited;
Developer::Dashboard::SystemMenu::Runner::_watch_state_write(
    $state->{watcher}, "$old \n"
) or die "write bare watcher note failed\n";
my $real_wait = \&Developer::Dashboard::SystemMenu::Runner::wait_process;
no warnings qw(redefine prototype);
*Developer::Dashboard::GoRoutine::process_exited = sub {
    return 1 if $_[0] == $old;
    return $real_exited->(@_);
};
*Developer::Dashboard::SystemMenu::Runner::wait_process = sub ($) {
    my ($pid) = @_;
    if ( $pid == $old ) {
        open my $fh, '>>', $report or die "open $report: $!";
        print {$fh} "collected\n" or die "write $report: $!";
        close $fh or die "close $report: $!";
    }
    return $real_wait->(@_);
};
*Developer::Dashboard::SystemMenu::Runner::_end_own_orphan = sub { return 1 };
*Developer::Dashboard::SystemMenu::Runner::_spawn_watcher = sub {
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'sleep 300' ], {} );
    open my $fh, '>>', $report or die "open $report: $!";
    print {$fh} "spawned $pid\n" or die "write $report: $!";
    close $fh or die "close $report: $!";
    Developer::Dashboard::SystemMenu::Runner::_watch_state_write(
        $state->{stopping_file}, "stopping\n"
    ) or die "publish stopping marker failed\n";
    return $pid;
};
open my $ready_fh, '>', $ready or die "write monitor ready marker: $!";
close $ready_fh or die "close monitor ready marker: $!";
Developer::Dashboard::SystemMenu::Runner->monitor_main($state_path);
MONITOR
    my @inc = map { "-I$_" } grep { !ref && length } @INC;
    my $monitor = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, @inc, $script, $state{state}, $report, $ready ],
        { stderr => $monitor_err } );
    my $ready_until = Time::HiRes::time() + 30;
    select undef, undef, undef, 0.05
      while !-e $ready
      && Developer::Dashboard::GoRoutine::process_running($monitor)
      && Time::HiRes::time() < $ready_until;
    ok( -e $ready, 'monitor recovery fixture loaded before lifecycle assertion' );
    my $ended = _gone_inside( 15, $monitor );
    my $order = -e $report ? _read($report) : '';
    ok( $ended, 'monitor exits after replacing an exited bare-note watcher' );
    like( $order, qr/\Acollected\nspawned \d+\n\z/,
        'monitor collects the exited watcher before publishing its replacement' )
      or diag "collection order: $order",
      -e $monitor_err ? " monitor stderr: " . _read($monitor_err) : '';
    my ($replacement) = $order =~ /spawned (\d+)/;
    if ($replacement) {
        kill 'KILL', $replacement if kill 0, $replacement;
        eval { Developer::Dashboard::GoRoutine::wait_process($replacement) };
    }
    Developer::Dashboard::GoRoutine::wait_process($monitor) if $ended;
    kill 'KILL', $monitor if !$ended;
}

{
    my $race_dir = tempdir( CLEANUP => 1 );
    my %race_state = (
        config => { collectors => [
            { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
        ] },
        platform => 'macos',
        worker_command => [ $^X, '-e', 'sleep 300' ],
        indicators => [ { name => 'build', icon => 'B', status => 'ok' } ],
        service => $$,
        map { $_ => File::Spec->catfile( $race_dir, $_ ) }
          qw(verdict worker watcher shutdown),
    );
    $race_state{stopping_file} = File::Spec->catfile( $race_dir, 'stopping' );
    $race_state{state} = File::Spec->catfile( $race_dir, 'state.json' );
    $race_state{service_token} = Developer::Dashboard::GoRoutine::process_row($$)->{start_token};
    my $old = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'exit 0' ], {} );
    my $old_row = Developer::Dashboard::GoRoutine::process_row($old);
    my $old_token = $old_row->{start_token};
    my $old_until = Time::HiRes::time() + 5;
    select undef, undef, undef, 0.02
      while !Developer::Dashboard::GoRoutine::process_exited($old)
      && Time::HiRes::time() < $old_until;
    _write( $race_state{watcher}, "$old $old_token\n" );
    _write( $race_state{worker}, "\n" );
    _write( $race_state{state}, JSON::XS->new->utf8->canonical->encode( \%race_state ) );
    my $report = File::Spec->catfile( $race_dir, 'replacement-spawned' );
    my $monitor_err = File::Spec->catfile( $race_dir, 'monitor.err' );
    my $ready = File::Spec->catfile( $race_dir, 'monitor-ready' );
    my $script = _write( File::Spec->catfile( $race_dir, 'monitor-race.pl' ), <<'RACE' );
use strict;
use warnings;
require Developer::Dashboard::SystemMenu::Runner;
require Developer::Dashboard::GoRoutine;
my ( $state_path, $report, $ready ) = @ARGV;
no warnings 'redefine';
*Developer::Dashboard::SystemMenu::Runner::_spawn_watcher = sub {
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', '$SIG{TERM} = "IGNORE"; sleep 300' ], {} );
    kill 'STOP', $pid;
    Developer::Dashboard::SystemMenu::Runner::_watch_state_write(
        $report, "$pid\n" ) or die "publish replacement report: $!\n";
    select undef, undef, undef, 0.5;
    return $pid;
};
open my $ready_fh, '>', $ready or die "write monitor ready marker: $!";
close $ready_fh or die "close monitor ready marker: $!";
Developer::Dashboard::SystemMenu::Runner->monitor_main($state_path);
RACE
    my @race_inc = map { "-I$_" } grep { !ref && length } @INC;
    my $monitor = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, @race_inc, $script, $race_state{state}, $report, $ready ],
        { stderr => $monitor_err } );
    my $until = Time::HiRes::time() + 30;
    select undef, undef, undef, 0.05
      while !-e $ready
      && Developer::Dashboard::GoRoutine::process_running($monitor)
      && Time::HiRes::time() < $until;
    ok( -e $ready, 'replacement race monitor loaded before watcher lifecycle assertion' );
    $until = Time::HiRes::time() + 10;
    select undef, undef, undef, 0.05 while !-e $report && Time::HiRes::time() < $until;
    my ($replacement) = -e $report ? _read($report) =~ /\A([0-9]+)/ : ();
    my $monitor_row = eval { Developer::Dashboard::GoRoutine::process_row($monitor) } || {};
    ok( $replacement && kill( 0, $replacement ) && $monitor_row->{start_token},
        'a live service with a dead watcher reaches replacement spawn before note publication' )
      or diag "replacement=", $replacement // 'undef', " report=", -e $report ? _read($report) : 'missing',
      " monitor stderr=", -e $monitor_err ? _read($monitor_err) : '';
    my $watch = {
        dir => $race_dir, monitor => $monitor,
        monitor_token => $monitor_row->{start_token}, pid => $old, pid_token => $old_token,
        map { $_ => $race_state{$_} } qw(state verdict worker watcher shutdown stopping_file),
    };
    _write( $race_state{shutdown}, "0\n" );
    my $runner = Developer::Dashboard::SystemMenu::Runner->new(
        config => { collectors => [] }, platform => 'linux',
        worker_command => [ $^X, '-e', '1' ],
        store => Local::Issue551RetryStore->new,
    );
    my $stopped = eval { $runner->_stop_watcher($watch) };
    my $stop_error = $@;
    ok( !$stop_error && $stopped,
        'shutdown joins the replacement spawned before its watcher note' )
      or diag "stop=", $stopped // 'undef', " error=$stop_error";
    ok( !$replacement || _gone_inside( 5, $replacement ),
        'the pending replacement cannot outlive shutdown' );
    kill 'CONT', $replacement if $replacement && kill 0, $replacement;
    kill 'KILL', $replacement if $replacement && kill 0, $replacement;
    kill 'KILL', $monitor if $monitor && kill 0, $monitor;
    eval { Developer::Dashboard::GoRoutine::wait_process($monitor) } if $monitor;
    eval { Developer::Dashboard::GoRoutine::wait_process($old) } if $old;
}

my $dir = tempdir( CLEANUP => 1 );
my %state = (
    config => { collectors => [] }, platform => 'macos',
    worker_command => [ $^X, '-e', 'sleep 300' ], indicators => [],
    service => $$,
    map { $_ => File::Spec->catfile( $dir, $_ ) }
      qw(verdict worker watcher shutdown),
);
$state{stopping_file} = File::Spec->catfile( $dir, 'stopping' );
$state{state} = File::Spec->catfile( $dir, 'state.json' );
my $service_row = Developer::Dashboard::GoRoutine::process_row($$);
$state{service_token} = $service_row->{start_token};
_write( $state{watcher}, "99999999 stale-token\n" );
_write( $state{worker}, "\n" );
_write( $state{shutdown}, "0\n" );
_write( $state{state}, JSON::XS->new->utf8->canonical->encode( \%state ) );

my $report = File::Spec->catfile( $dir, 'attempt' );
my $script = _write( File::Spec->catfile( $dir, 'retry-monitor.pl' ), <<'RETRY' );
use strict;
use warnings;
require Developer::Dashboard::SystemMenu::Runner;
require Developer::Dashboard::GoRoutine;
my ( $state_path, $report, $watcher_path ) = @ARGV;
my $real_note = \&Developer::Dashboard::SystemMenu::Runner::_note_pid;
my $real_row = \&Developer::Dashboard::GoRoutine::process_row;
my $real_stop = \&Developer::Dashboard::SystemMenu::Runner::_stop_spawned_child;
my @spawned;
my @prior_gone;
my $unreadable_pid;
my $attempt = 0;
my $stop_attempt = 0;
no warnings qw(redefine prototype);
*Developer::Dashboard::SystemMenu::Runner::_spawn_watcher = sub {
    push @prior_gone,
      @spawned ? !Developer::Dashboard::GoRoutine::process_running( $spawned[-1] ) : 1;
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'sleep 300' ], {} );
    push @spawned, $pid;
    $unreadable_pid = $pid if @spawned == 1;
    return $pid;
};
*Developer::Dashboard::GoRoutine::process_row = sub {
    die "replacement watcher identity is unreadable\n"
      if defined $unreadable_pid && $_[0] == $unreadable_pid;
    return $real_row->(@_);
};
*Developer::Dashboard::SystemMenu::Runner::_note_pid = sub {
    my ( $path, $pid, $token ) = @_;
    if ( $path eq $watcher_path ) {
        ++$attempt;
        my $text = join ' ', $attempt, sprintf( '%.6f', Time::HiRes::time() ),
          $prior_gone[ $attempt - 1 ], @spawned;
        Developer::Dashboard::SystemMenu::Runner::_watch_state_write(
            "$report.$attempt", "$text\n"
        ) or die "publish $report: state write failed\n";
        return 0 if $attempt <= 3;
    }
    return $real_note->(@_);
};
*Developer::Dashboard::SystemMenu::Runner::_stop_spawned_child = sub {
    my @args = @_;
    ++$stop_attempt;
    Developer::Dashboard::SystemMenu::Runner::_watch_state_write(
        "$report.stops", "$stop_attempt\n"
    ) or die "publish $report.stops: state write failed\n";
    return 0 if $stop_attempt == 1;
    return $real_stop->(@args);
};
Developer::Dashboard::SystemMenu::Runner->monitor_main($state_path);
RETRY

my @inc = map { "-I$_" } grep { !ref && length } @INC;
my $monitor = Developer::Dashboard::GoRoutine::spawn(
    [ $^X, @inc, $script, $state{state}, $report, $state{watcher} ], {} );
my $until = Time::HiRes::time() + 45;
my ( @times, @pids, @prior_gone );
for my $number ( 1 .. 4 ) {
    my $path = "$report.$number";
    select undef, undef, undef, 0.05
      while !-e $path && Time::HiRes::time() < $until;
    last if !-e $path;
    my ( undef, $when, $first_gone, @children ) = split ' ', _read($path);
    push @times, $when;
    push @prior_gone, $first_gone;
    @pids = @children;
}

is( scalar @times, 4,
    'monitor retries three failed identity publications before one succeeds' );
my @gaps = map { $times[$_] - $times[ $_ - 1 ] } 1 .. $#times;
ok( @gaps == 3 && $gaps[0] >= 0.8
      && $gaps[1] > $gaps[0] + 0.5
      && $gaps[2] > $gaps[1] + 1.0,
    'each repeated publication failure uses growing capped backoff' )
  or diag 'retry gaps: ' . join( ', ', map { sprintf '%.2f', $_ } @gaps );
is( scalar @pids, 4, 'every replacement attempt records its child' );
my $stop_path = "$report.stops";
my $stop_until = Time::HiRes::time() + 5;
select undef, undef, undef, 0.05
  while !-e $stop_path && Time::HiRes::time() < $stop_until;
my $stop_attempts = -e $stop_path ? _read($stop_path) : '';
cmp_ok( $stop_attempts, '>=', 2,
    'an unreadable replacement is retried after its first cleanup attempt fails' );
SKIP: {
    skip 'four replacement reports are required for child-state assertions', 5
      if @pids != 4;
    is_deeply( \@prior_gone, [ 1, 1, 1, 1 ],
        'each prior child is gone immediately before the next replacement spawn' );
    ok( !_stands( $pids[0] ),
        'a replacement with unreadable process identity is ended without trapping monitor cleanup' );
    for my $pid ( @pids[ 1 .. 2 ] ) {
        ok( !_stands($pid), "failed replacement child $pid ended before retry" );
    }
    ok( _stands( $pids[3] ), 'the successful replacement remains available' );
}
ok( !-e $state{stopping_file}, 'retryable note failures do not request service stop' );
_write( $state{stopping_file}, "stopping\n" );
my $monitor_ended = _gone_inside( 10, $monitor );
ok( $monitor_ended, 'monitor exits after an explicit service stop' );
kill 'KILL', grep { $_ && kill 0, $_ } @pids;
kill 'KILL', $monitor if $monitor && kill 0, $monitor;

done_testing();

{
    package Local::Issue551RetryStore;
    use strict;
    use warnings;

    # new()
    # Creates an empty indicator store for watcher cleanup tests.
    # Input: no arguments.
    # Output: a store object accepted by the system menu runner.
    sub new { return bless {}, shift }

    # list_indicators()
    # Supplies no indicators because the tests exercise watcher lifecycle only.
    # Input: store object.
    # Output: an empty array reference.
    sub list_indicators { return [] }
}

# _write($path, $text)
# Writes one temporary state or report file completely.
# Input: destination path and text content.
# Output: the destination path, or a fatal error if writing fails.
sub _write {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $text or die "write $path: $!";
    close $fh or die "close $path: $!";
    return $path;
}

# _read($path)
# Reads one report file completely.
# Input: the path to an existing UTF-8 compatible text file.
# Output: the full file contents, or a fatal error if reading fails.
sub _read {
    my ($path) = @_;
    open my $fh, '<', $path or die "read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh or die "close $path: $!";
    return $text;
}

# _stands($pid)
# Determines whether a child still has a live, non-zombie process identity.
# Input: a numeric process identifier.
# Output: true while the process is live, false after exit or zombie state.
sub _stands {
    my ($pid) = @_;
    return 0 if !$pid || !Developer::Dashboard::GoRoutine::process_running($pid);
    return 0 if eval { Developer::Dashboard::GoRoutine::process_exited($pid) };
    my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) } || {};
    return ( $row->{state} || '' ) =~ /\AZ/ ? 0 : 1;
}

# _gone_inside($seconds, $pid)
# Waits a bounded interval for one process to exit.
# Input: maximum wait in seconds and a numeric process identifier.
# Output: true when the process no longer stands, false on timeout.
sub _gone_inside {
    my ( $seconds, $pid ) = @_;
    my $until = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $until ) {
        return 1 if !_stands($pid);
        Time::HiRes::sleep(0.05);
    }
    return !_stands($pid);
}

__END__

=head1 NAME

t/1176-issue551-replacement-note-retry.t - verify bounded system menu watcher replacement retries

=head1 PURPOSE

This focused regression test verifies issue 551's recovery loop after a
replacement watcher starts but its identity note cannot be published. It
forces three note failures, then permits publication, and checks that retry
delays grow while failed children are stopped and the successful child stays
available. Use it when changing C<monitor_main> watcher restoration or its
retry timing. The system menu runner uses the monitor in normal service
operation; this test starts the monitor directly with temporary state files.

=head1 USAGE

Run the focused proof with C<prove -b -lv t/1176-issue551-replacement-note-retry.t>.
The test uses short lived temporary state and child processes and removes its
temporary directory when it exits.

=head1 EXAMPLES

    prove -b -lv t/1176-issue551-replacement-note-retry.t
    prove -j 10 -b -lv t/1176-issue551-replacement-note-retry.t

=head1 OUTPUT

The test reports whether four publication attempts occurred, whether retry
gaps increased, whether failed children ended, and whether an explicit stop
ends the monitor. It also checks that an unavailable process identity does
not publish a bare watcher pid and that an exited child with an older bare
note is collected before the monitor publishes a replacement. It checks that
failed cleanup is retried, a successful reap does not lead to another signal,
and the previous child is gone before each retry. A failure identifies which
lifecycle or backoff guarantee did not hold.

=cut
