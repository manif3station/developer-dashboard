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
    Developer::Dashboard::GoRoutine::wait_process($pid);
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
my @spawned;
my $unreadable_pid;
my $attempt = 0;
no warnings qw(redefine prototype);
*Developer::Dashboard::SystemMenu::Runner::_spawn_watcher = sub {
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
        my $first_gone = @spawned > 1
          ? !Developer::Dashboard::GoRoutine::process_running( $spawned[0] ) : 1;
        my $text = join ' ', $attempt, sprintf( '%.6f', Time::HiRes::time() ),
          $first_gone, @spawned;
        Developer::Dashboard::SystemMenu::Runner::_watch_state_write(
            "$report.$attempt", "$text\n"
        ) or die "publish $report: state write failed\n";
        return 0 if $attempt <= 3;
    }
    return $real_note->(@_);
};
Developer::Dashboard::SystemMenu::Runner->monitor_main($state_path);
RETRY

my @inc = map { "-I$_" } grep { !ref && length } @INC;
my $monitor = Developer::Dashboard::GoRoutine::spawn(
    [ $^X, @inc, $script, $state{state}, $report, $state{watcher} ], {} );
my $until = Time::HiRes::time() + 45;
my ( @times, @pids );
for my $number ( 1 .. 4 ) {
    my $path = "$report.$number";
    select undef, undef, undef, 0.05
      while !-e $path && Time::HiRes::time() < $until;
    last if !-e $path;
    my ( undef, $when, undef, @children ) = split ' ', _read($path);
    push @times, $when;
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
SKIP: {
    skip 'four replacement reports are required for child-state assertions', 4
      if @pids != 4;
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
note does not block later recovery. A failure
identifies which lifecycle or backoff guarantee did not hold.

=cut
