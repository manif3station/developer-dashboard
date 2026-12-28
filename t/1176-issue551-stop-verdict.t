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
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
    _write( $watch->{worker}, "$successor\n" );
    _write( $lock, "$successor $successor_token\n" );
    _write( $watch->{shutdown}, "0\n" );

    my $runner = _runner();
    my $stopped = $runner->_stop_watcher($watch);
    ok( !$stopped,
        'a matching live worker with a tokenless note cannot prove ownership' );
    is( _read($lock), "$successor $successor_token\n",
        'a tokenless note cannot clear the matching successor record' );
    _kill_process($successor);
}

{
    my $dir = tempdir( CLEANUP => 1 );
    my $lock = File::Spec->catfile( $dir, 'menu.lock' );
    my $worker_note = File::Spec->catfile( $dir, 'worker' );
    my $watcher_note = File::Spec->catfile( $dir, 'watcher' );
    my $shutdown_note = File::Spec->catfile( $dir, 'shutdown' );
    my $worker = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'sleep 300' ], {} );
    my $worker_row = Developer::Dashboard::GoRoutine::process_row($worker)
      or die 'worker process identity is unavailable';
    my $watch = {
        dir => $dir, pid => undef, monitor => undef,
        worker => $worker_note, watcher => $watcher_note,
        shutdown => $shutdown_note,
    };
    _write( $worker_note, "$worker $worker_row->{start_token}\n" );
    _write( $watcher_note, "\n" );

    my $runner = _runner();
    my $live_error;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::_start_watched = sub {
            return ( $watch, $worker, 1 );
        };
        local *Developer::Dashboard::SystemMenu::Runner::_stop_watcher = sub { return 0 };
        eval { $runner->run_with( sub { return 'served' } ) };
        $live_error = $@;
    }
    like( $live_error,
        qr/shutdown evidence:.*worker=$worker identity=stands running=1/s,
        'unconfirmed shutdown evidence distinguishes a live token-matched worker' );
    like( $live_error, qr/shutdown_note=missing/,
        'unconfirmed shutdown evidence distinguishes an absent shutdown note' );

    _kill_process($worker);
    my $stale_error;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::_start_watched = sub {
            return ( $watch, $worker, 1 );
        };
        local *Developer::Dashboard::SystemMenu::Runner::_stop_watcher = sub { return 0 };
        eval { $runner->run_with( sub { return 'served' } ) };
        $stale_error = $@;
    }
    like( $stale_error,
        qr/shutdown evidence:.*worker=$worker identity=gone running=0/s,
        'unconfirmed shutdown evidence distinguishes a stale note for an ended worker' );
    unlike( $live_error, qr/\Q$worker_row->{start_token}\E/,
        'shutdown evidence never exposes the process identity token' );
}

{
    my ( $dir, $watch, $lock, $worker, $worker_token ) = _stage();
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
    _write( $watch->{worker}, "$worker $worker_token\n" );
    _write( $watch->{watcher}, "\n" );
    _write( $watch->{shutdown}, "not-a-verdict\n" );

    my $runner = _runner();
    my $error;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::_start_watched = sub {
            return ( $watch, $worker, 1 );
        };
        local *Developer::Dashboard::SystemMenu::Runner::_stop_watcher = sub { return 0 };
        eval { $runner->run_with( sub { return 'served' } ) };
        $error = $@;
    }
    like( $error, qr/shutdown evidence:.*shutdown_note=malformed/s,
        'unconfirmed shutdown evidence distinguishes malformed note contents' );
    _kill_process($worker);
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
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
    _write( $watch->{worker}, "$successor\n" );
    _write( $lock, "$successor $successor_token\n" );

    my $runner = _runner();
    my $stopped = $runner->_stop_watcher($watch);
    ok( !$stopped, 'a dead watcher without a shutdown verdict cannot report success' );
    is( _read($lock), "$successor $successor_token\n",
        'unconfirmed watcher shutdown leaves the successor record intact' );
    _kill_process($successor);
}

{
    my ( $dir, $watch, $lock, $successor, $successor_token ) = _stage();
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock;
    _kill_process($successor);
    _write( $watch->{worker}, "$successor\n" );
    _write( $lock, "$successor $successor_token\n" );
    _write( $watch->{shutdown}, "0\n" );

    my $runner = _runner();
    my $stopped = $runner->_stop_watcher($watch);
    ok( $stopped,
        'an ended worker with a matching tokenless note reaches ownership comparison' );
    is( _read($lock), "$successor $successor_token\n",
        'a matching PID without its record token cannot clear the successor record' );
}

{
    my $dir = tempdir( CLEANUP => 1 );
    my %state = (
        config => { collectors => [] }, platform => 'linux',
        worker_command => [ $^X, '-e', 'sleep 300' ], indicators => [],
        service => $$,
        map { $_ => File::Spec->catfile( $dir, $_ ) }
          qw(verdict worker watcher shutdown),
    );
    $state{stopping_file} = File::Spec->catfile( $dir, 'stopping' );
    $state{state} = File::Spec->catfile( $dir, 'state.json' );
    $state{service_token} = Developer::Dashboard::GoRoutine::process_row($$)->{start_token};
    _write( $state{stopping_file}, "stopping\n" );
    _write( $state{shutdown}, "pending\n" );
    _write( $state{state}, JSON::XS->new->canonical->encode( \%state ) );
    my $ready = File::Spec->catfile( $dir, 'watcher-ready' );
    my $script = _write( File::Spec->catfile( $dir, 'watcher-main.pl' ), <<'WATCHER' );
use strict;
use warnings;
require Developer::Dashboard::SystemMenu::Runner;
open my $ready, '>', $ARGV[1] or die "write ready marker: $!";
close $ready or die "close ready marker: $!";
Developer::Dashboard::SystemMenu::Runner->watcher_main($ARGV[0]);
WATCHER
    my @inc = map { "-I$_" } grep { !ref && length } @INC;
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, @inc, $script, $state{state}, $ready ], {} );
    my $ready_until = Time::HiRes::time() + 30;
    select undef, undef, undef, 0.05
      while !-e $ready
      && Developer::Dashboard::GoRoutine::process_running($pid)
      && Time::HiRes::time() < $ready_until;
    ok( -e $ready, 'preexisting stop: watcher module loaded before lifecycle assertion' );
    my $ended = _wait_ended( 10, $pid );
    ok( $ended, 'preexisting stop: watcher exits while starting without a worker' );
    my $shutdown = -e $state{shutdown} ? _read( $state{shutdown} ) : '<missing>';
    is( $shutdown, "0\n",
        'preexisting stop: watcher publishes the clean no-worker verdict' );
    ok( !-e $state{worker} && !-e "$state{worker}.items" && !-e "$state{worker}.family",
        'preexisting stop: no worker identity or family was started' );
    Developer::Dashboard::GoRoutine::wait_process($pid) if $ended;
    kill 'KILL', $pid if !$ended;
}

{
    my $dir = tempdir( CLEANUP => 1 );
    my $fake_lib = File::Spec->catdir( $dir, 'lib' );
    my $module = File::Spec->catfile(
        $fake_lib, qw(Developer Dashboard SystemMenu Runner.pm) );
    require File::Path;
    File::Path::make_path( File::Spec->catdir( $fake_lib, qw(Developer Dashboard SystemMenu) ) );
    my $loading = File::Spec->catfile( $dir, 'module-loading' );
    my $loaded = File::Spec->catfile( $dir, 'module-loaded' );
    my $source = <<'MODULE';
package Developer::Dashboard::SystemMenu::Runner;
use strict;
use warnings;
open my $ready, '>', '__LOADING__' or die $!;
close $ready;
select undef, undef, undef, 2;
sub watcher_main {
    open my $done, '>', '__LOADED__' or die $!;
    close $done;
    return;
}
1;
MODULE
    $source =~ s/__LOADING__/$loading/;
    $source =~ s/__LOADED__/$loaded/;
    _write( $module, $source );
    my $state = File::Spec->catfile( $dir, 'state.json' );
    local @INC = ( $fake_lib, @INC );
    my $runner = _runner();
    my $pid = $runner->_spawn_watcher( { state => $state } );
    my $until = Time::HiRes::time() + 10;
    select undef, undef, undef, 0.05
      while !-e $loading && Time::HiRes::time() < $until;
    ok( -e $loading, 'preload race: child reached the delayed module load' );
    kill 'TERM', $pid if -e $loading;
    Time::HiRes::sleep(0.1);
    ok( Developer::Dashboard::GoRoutine::process_running($pid),
        'preload race: TERM cannot kill the watcher before its module finishes loading' );
    my $ended = _wait_ended( 10, $pid );
    ok( $ended && -e $loaded,
        'preload race: the watcher entry point runs after a deferred TERM' );
    Developer::Dashboard::GoRoutine::wait_process($pid) if $ended;
    kill 'KILL', $pid if !$ended;
}

{
    my $dir = tempdir( CLEANUP => 1 );
    my $worker_started = File::Spec->catfile( $dir, 'worker-started' );
    my $worker_program = <<'WORKER';
open my $fh, '>', '__WORKER_STARTED__' or die $!;
close $fh;
sleep 300;
WORKER
    $worker_program =~ s/__WORKER_STARTED__/$worker_started/;
    my %state = (
        config => {
            collectors => [],
            indicators => [ { name => 'worker', indicator => { ubuntu => 1 } } ],
        }, platform => 'ubuntu',
        worker_command => [ $^X, '-e', $worker_program ],
        indicators => [ { name => 'worker', icon => 'W', status => 'ok' } ], service => $$,
        map { $_ => File::Spec->catfile( $dir, $_ ) }
          qw(verdict worker watcher shutdown),
    );
    $state{stopping_file} = File::Spec->catfile( $dir, 'stopping' );
    $state{state} = File::Spec->catfile( $dir, 'state.json' );
    $state{service_token} = Developer::Dashboard::GoRoutine::process_row($$)->{start_token};
    my $worker_dir = File::Spec->catdir( $dir, 'worker-note-directory' );
    mkdir $worker_dir or die "mkdir $worker_dir: $!";
    $state{worker} = $worker_dir;
    _write( $state{state}, JSON::XS->new->canonical->encode( \%state ) );
    my $instance_lock = File::Spec->catfile( $dir, 'instance.lock' );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $instance_lock;
    my $ready = File::Spec->catfile( $dir, 'watcher-ready' );
    my $script = _write( File::Spec->catfile( $dir, 'watcher-main.pl' ), <<'WATCHER' );
use strict;
use warnings;
require Developer::Dashboard::SystemMenu::Runner;
open my $ready, '>', $ARGV[1] or die "write ready marker: $!";
close $ready or die "close ready marker: $!";
Developer::Dashboard::SystemMenu::Runner->watcher_main($ARGV[0]);
WATCHER
    my @inc = map { "-I$_" } grep { !ref && length } @INC;
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, @inc, $script, $state{state}, $ready ], {} );
    my $until = Time::HiRes::time() + 30;
    select undef, undef, undef, 0.05
      while !-e $ready
      && Developer::Dashboard::GoRoutine::process_running($pid)
      && Time::HiRes::time() < $until;
    ok( -e $ready, 'worker-note failure: watcher module loaded before ownership check' );
    my $ended = _wait_ended( 20, $pid );
    ok( $ended, 'worker-note failure: watcher ends without starting an untracked worker' );
    ok( !-e $worker_started,
        'worker-note failure: no child starts when its ownership note cannot publish' );
    my $shutdown = -e $state{shutdown} ? _read( $state{shutdown} ) : '<missing>';
    is( $shutdown, "0\n",
        'worker-note failure: shutdown reports the worker was never started' );
    Developer::Dashboard::GoRoutine::wait_process($pid) if $ended;
    kill 'KILL', $pid if !$ended;
}

{
    my $dir = tempdir( CLEANUP => 1 );
    my $worker_started = File::Spec->catfile( $dir, 'worker-started' );
    my $worker_program = <<'WORKER';
open my $fh, '>', '__WORKER_STARTED__' or die $!;
close $fh or die $!;
$SIG{TERM} = sub { exit 0 };
sleep 300;
WORKER
    $worker_program =~ s/__WORKER_STARTED__/$worker_started/;
    my %state = (
        config => {
            collectors => [],
            indicators => [ { name => 'worker', indicator => { ubuntu => 1 } } ],
        }, platform => 'ubuntu',
        worker_command => [ $^X, '-e', $worker_program ],
        indicators => [ { name => 'worker', icon => 'W', status => 'ok' } ], service => $$,
        map { $_ => File::Spec->catfile( $dir, $_ ) }
          qw(verdict worker watcher shutdown),
    );
    $state{stopping_file} = File::Spec->catfile( $dir, 'stopping' );
    $state{state} = File::Spec->catfile( $dir, 'state.json' );
    $state{service_token} = Developer::Dashboard::GoRoutine::process_row($$)->{start_token};
    _write( $state{state}, JSON::XS->new->canonical->encode( \%state ) );
    my $instance_lock = File::Spec->catfile( $dir, 'instance.lock' );
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $instance_lock;
    my $ready = File::Spec->catfile( $dir, 'watcher-ready' );
    my $script = _write( File::Spec->catfile( $dir, 'watcher-main.pl' ), <<'WATCHER' );
use strict;
use warnings;
require Developer::Dashboard::SystemMenu::Runner;
open my $ready, '>', $ARGV[1] or die "write ready marker: $!";
close $ready or die "close ready marker: $!";
Developer::Dashboard::SystemMenu::Runner->watcher_main($ARGV[0]);
WATCHER
    my @inc = map { "-I$_" } grep { !ref && length } @INC;
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, @inc, $script, $state{state}, $ready ], {} );
    my $until = Time::HiRes::time() + 30;
    select undef, undef, undef, 0.05
      while !-e $worker_started
      && Developer::Dashboard::GoRoutine::process_running($pid)
      && Time::HiRes::time() < $until;
    ok( -e $worker_started,
        'worker-note positive control: eligible worker starts when ownership note is writable' );
    _write( $state{stopping_file}, "stopping\n" );
    my $ended = _wait_ended( 20, $pid );
    ok( $ended, 'worker-note positive control: watcher shuts down the noted worker' );
    is( _read( $state{shutdown} ), "0\n",
        'worker-note positive control: watcher publishes clean shutdown after worker stop' );
    Developer::Dashboard::GoRoutine::wait_process($pid) if $ended;
    kill 'KILL', $pid if !$ended;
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

This focused test pins issue 551 stop ownership and verdict guarantees. A
tokenless note for a live matching PID cannot prove ownership; an ended worker
with the same PID as a token-bearing record reaches ownership comparison but
cannot clear that record without its token. A dead watcher without a shutdown
verdict must remain unconfirmed and leave the record intact. The replacement
monitor must invalidate an old successful shutdown verdict before publishing a
new watcher identity. The test uses temporary files and child processes and
does not start a native menu.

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
