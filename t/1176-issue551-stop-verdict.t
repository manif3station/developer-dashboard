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

plan skip_all => 'watcher stop ownership checks need POSIX process tokens'
  if $^O eq 'MSWin32';

{
    my ( $dir, $watch, $lock, $successor, $successor_token ) = _stage();
    my $dead = _dead_process();
    _write( $watch->{worker}, "$dead\n" );
    _write( $lock, "$successor $successor_token\n" );
    _write( $watch->{shutdown}, "0\n" );

    my $runner = _runner();
    my $stopped = $runner->_stop_watcher($watch);
    ok( $stopped, 'a real successful shutdown verdict reaches record ownership judgement' );
    is( _read($lock), "$successor $successor_token\n",
        'a tokenless dead worker note cannot clear a successor record' );
    _kill_process($successor);
}

{
    my $dir = tempdir( CLEANUP => 1 );
    my %state = (
        config => { collectors => [] }, platform => 'macos',
        worker_command => [ $^X, '-e', '1' ], indicators => [],
        service => $$,
        map { $_ => File::Spec->catfile( $dir, $_ ) }
          qw(verdict worker watcher shutdown),
    );
    $state{stopping_file} = File::Spec->catfile( $dir, 'stopping' );
    $state{state} = File::Spec->catfile( $dir, 'state.json' );
    my $service_row = Developer::Dashboard::GoRoutine::process_row($$);
    $state{service_token} = $service_row->{start_token};
    _write( $state{watcher}, "99999999 stale-token\n" );
    _write( $state{shutdown}, "0\n" );
    _write( $state{state}, JSON::XS->new->canonical->encode( \%state ) );

    my $report = File::Spec->catfile( $dir, 'shutdown-before-spawn' );
    my $script = _write( File::Spec->catfile( $dir, 'monitor.pl' ), <<'MONITOR' );
use strict;
use warnings;
require Developer::Dashboard::SystemMenu::Runner;
my ( $state_path, $shutdown_path, $report ) = @ARGV;
no warnings 'redefine';
*Developer::Dashboard::SystemMenu::Runner::_spawn_watcher = sub {
    my $text = Developer::Dashboard::SystemMenu::Runner::_watch_state_read($shutdown_path);
    Developer::Dashboard::SystemMenu::Runner::_watch_state_write(
        $report, defined $text ? $text : "<missing>\n"
    ) or die "publish $report: state write failed\n";
    return $$;
};
Developer::Dashboard::SystemMenu::Runner->monitor_main($state_path);
MONITOR
    my @inc = map { "-I$_" } grep { !ref && length } @INC;
    my $monitor = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, @inc, $script, $state{state}, $state{shutdown}, $report ], {} );
    my $until = Time::HiRes::time() + 15;
    select undef, undef, undef, 0.05
      while !-e $report && Time::HiRes::time() < $until;
    my $at_spawn = -e $report ? _read($report) : '<no spawn report>';
    _write( $state{stopping_file}, "stopping\n" );
    my $ended = _wait_ended( 10, $monitor );
    ok( -e $report,
        'stale shutdown: monitor reaches replacement publication' )
      or diag "monitor report: $at_spawn";
    isnt( $at_spawn, "0\n",
        'stale shutdown: an old success is invalidated before replacement publication' );
    ok( $ended, 'stale shutdown: monitor exits after the stopping marker' );
    Developer::Dashboard::GoRoutine::wait_process($monitor) if $ended;
    kill 'KILL', $monitor if !$ended;
}

{
    my ( $dir, $watch, $lock, $successor, $successor_token ) = _stage();
    my $dead = _dead_process();
    _write( $watch->{worker}, "$dead\n" );
    _write( $lock, "$successor $successor_token\n" );

    my $runner = _runner();
    my $stopped = $runner->_stop_watcher($watch);
    ok( !$stopped, 'a dead watcher without a shutdown verdict cannot report success' );
    is( _read($lock), "$successor $successor_token\n",
        'unconfirmed watcher shutdown leaves the successor record intact' );
    _kill_process($successor);
}

done_testing();

# _runner()
# Builds a runner for direct shutdown checks without starting the native menu.
# Input: no arguments.
# Output: a system menu runner with an empty indicator store.
sub _runner {
    return Developer::Dashboard::SystemMenu::Runner->new(
        config => { collectors => [] },
        platform => 'linux',
        worker_command => [ $^X, '-e', '1' ],
        store => Local::Issue551StopStore->new,
    );
}

# _stage()
# Creates separate watch state and instance-record paths for one stop test.
# Input: no arguments.
# Output: temporary directory, watch hash, lock path, live successor pid/token.
sub _stage {
    my $dir = tempdir( CLEANUP => 1 );
    my $watch_dir = File::Spec->catdir( $dir, 'watch' );
    mkdir $watch_dir or die "mkdir $watch_dir: $!";
    my $lock = File::Spec->catfile( $dir, 'menu.lock' );
    my $watch = {
        dir => $watch_dir,
        monitor => undef,
        map { $_ => File::Spec->catfile( $watch_dir, $_ ) }
          qw(state verdict worker watcher shutdown),
    };
    $watch->{stopping_file} = File::Spec->catfile( $watch_dir, 'stopping' );
    my $successor = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'sleep 300' ], {} );
    my $row = Developer::Dashboard::GoRoutine::process_row($successor)
      or die 'successor process identity is unavailable';
    return ( $dir, $watch, $lock, $successor, $row->{start_token} );
}

# _dead_process()
# Starts and reaps a short child so a dead worker note is real and unambiguous.
# Input: no arguments.
# Output: the process id of a child that has exited.
sub _dead_process {
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'exit 0' ], {} );
    Developer::Dashboard::GoRoutine::wait_process($pid);
    return $pid;
}

# _kill_process($pid)
# Ends and reaps a staged successor process.
# Input: numeric process id.
# Output: no value; failure to signal is fatal.
sub _kill_process {
    my ($pid) = @_;
    kill 'KILL', $pid or die "kill $pid: $!";
    Developer::Dashboard::GoRoutine::wait_process($pid);
    return;
}

# _wait_ended($seconds, $pid)
# Waits for a child to exit or become a zombie under a bounded deadline.
# Input: maximum wait in seconds and a numeric process id.
# Output: true when the child no longer runs, false on timeout.
sub _wait_ended {
    my ( $seconds, $pid ) = @_;
    my $until = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $until ) {
        return 1 if !Developer::Dashboard::GoRoutine::process_running($pid)
          || eval { Developer::Dashboard::GoRoutine::process_exited($pid) };
        Time::HiRes::sleep(0.05);
    }
    return !Developer::Dashboard::GoRoutine::process_running($pid)
      || eval { Developer::Dashboard::GoRoutine::process_exited($pid) };
}

# _write($path, $text)
# Writes one temporary state or lock file.
# Input: path and exact text content.
# Output: path, or a fatal error when writing fails.
sub _write {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $text or die "write $path: $!";
    close $fh or die "close $path: $!";
    return $path;
}

# _read($path)
# Reads one lock record in full.
# Input: path to an existing file.
# Output: complete text content, or a fatal error when reading fails.
sub _read {
    my ($path) = @_;
    open my $fh, '<', $path or die "read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh or die "close $path: $!";
    return $text;
}

{
    package Local::Issue551StopStore;
    use strict;
    use warnings;

    # new()
    # Creates a store whose indicator list is empty.
    # Input: no arguments.
    # Output: a store object accepted by the system menu runner.
    sub new { return bless {}, shift }

    # list_indicators()
    # Supplies no indicators because these tests exercise stop state only.
    # Input: store object.
    # Output: an empty array reference.
    sub list_indicators { return [] }
}

__END__

=head1 NAME

t/1176-issue551-stop-verdict.t - verify issue 551 shutdown verdict and record ownership rules

=head1 PURPOSE

This focused test pins three issue 551 stop guarantees. A successful shutdown
verdict must let the runner reach record ownership comparison, where a
tokenless dead worker note cannot clear a successor's record. A dead watcher
without a shutdown verdict must remain unconfirmed and leave that record
intact. The replacement monitor must also invalidate an old successful
shutdown verdict before publishing a new watcher identity. The test uses
temporary files and child processes and does not start a native menu.

=head1 USAGE

Run it with C<prove -b -lv t/1176-issue551-stop-verdict.t> after building the
distribution's blib libraries.

=head1 EXAMPLES

    prove -b -lv t/1176-issue551-stop-verdict.t
    prove -j 10 -b -lv t/1176-issue551-stop-verdict.t

=head1 OUTPUT

The test reports whether shutdown confirmation is required and whether
successor instance records survive both ownership-protected and unconfirmed
stop paths.

=cut
