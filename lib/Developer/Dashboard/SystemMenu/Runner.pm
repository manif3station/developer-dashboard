package Developer::Dashboard::SystemMenu::Runner;

use strict;
use warnings;

our $VERSION = '6.59';

use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempfile);
use Fcntl qw(:flock);
use JSON::XS ();

use Developer::Dashboard::GoRoutine qw(
  process_running
  spawn
  terminate_process
  wait_process
);
use Developer::Dashboard::Platform qw(passwd_home_directory);
use Developer::Dashboard::SystemMenu;

# new(%args)
# Builds a platform-specific menu runner using the current indicator store.
# Input: config hash reference, store object, platform name, and optional
#        worker command array reference for tests or specialized
#        integrations (defaults to the private system-menu-foreground
#        helper, which runs the native menu in its own process).
# Output: runner object; invalid dependencies are rejected with an error.
sub new {
    my ( $class, %args ) = @_;
    die "config must be a hash reference\n" if ref( $args{config} ) ne 'HASH';
    die "store must provide list_indicators\n"
      if !ref( $args{store} ) || !$args{store}->can('list_indicators');
    die "platform must be a non-empty string\n"
      if !defined $args{platform} || ref( $args{platform} ) || $args{platform} eq '';
    die "worker_command must be an array reference\n"
      if defined $args{worker_command} && ref( $args{worker_command} ) ne 'ARRAY';

    return bless {
        config         => $args{config},
        store          => $args{store},
        platform       => $args{platform},
        worker_command => $args{worker_command},
        menu_pid       => undef,
        items_file     => undef,
        instance_lock  => undef,
    }, $class;
}

# start()
# Starts the native menu worker only when the current platform has visible
# configured indicators. The menu runs in its own process (the private
# system-menu-foreground helper): the items are plain data, so they travel
# as JSON on the worker's stdin, and the parent never needs to pump an
# engine while the foreground web service blocks in its server loop.
# The menu is a singleton per machine (issue 436): before spawning, the
# start claims the machine-wide instance lock below; a start that finds
# a live instance standing yields - it returns undef and spawns
# nothing. The claim is held for the worker's whole life and released
# by stop, and the operating system releases it if the holding process
# dies, so the yield is a standing check, never a latch; and the yield
# follows the standing worker itself, so a worker that dies under its
# live runner frees the next start to stand a new instance.
# Input: runner object.
# Output: worker process id when started, or undef when the menu is
#         disabled or an instance already stands.
sub start {
    my ($self) = @_;
    die "system menu runner is already active\n" if $self->{menu_pid};

    my $states = [ $self->{store}->list_indicators ];
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $self->{config},
        indicators => $states,
        platform   => $self->{platform},
    );
    return if !@{$items};

    my $lock_fh = $self->_take_instance_lock;
    return if !$lock_fh;

    my $items_json = JSON::XS->new->utf8->canonical->encode($items);
    my ( $fh, $items_file ) = tempfile( UNLINK => 0 );
    print {$fh} $items_json or die "Unable to write menu items file: $!";
    close $fh or die "Unable to close menu items file: $!";
    # The worker is handed the items file's path and then the
    # serving process's pid as the final arguments of its command:
    # the menu's life is tied to the service, so the worker watches
    # that pid and ends itself when the service dies without
    # unwinding this runner's stop (a signal death of the foreground
    # process never reaches stop) - removing the items file on that
    # exit, as stop does on the clean path.
    my @command = @{ $self->{worker_command} || $self->_default_worker_command };
    push @command, $items_file, $$;
    my $pid = eval { spawn( \@command, { stdin => $items_file } ) };
    if ( !$pid ) {
        my $error = $@ || "the menu worker could not be spawned\n";
        unlink $items_file;
        close $lock_fh;
        die $error;
    }
    $self->{menu_pid}      = $pid;
    $self->{items_file}    = $items_file;
    $self->{instance_lock} = $lock_fh;
    $self->_record_instance($pid);
    return $pid;
}

# _instance_lock_path()
# The instance lock's home: one fixed place per machine and user -
# the account's home directory as the passwd entry records it, so
# the path follows neither the caller's temp directory nor any
# other part of its environment (a start under a different TMPDIR
# must still find the standing instance). The temp directory is
# only the last resort, when no home can be resolved at all.
# Input: runner object.
# Output: the lock file's path.
sub _instance_lock_path {
    my ($self) = @_;
    my $home = passwd_home_directory($>) || $ENV{HOME} || File::Spec->tmpdir;
    return File::Spec->catfile( $home, '.developer-dashboard-system-menu.lock' );
}

# _take_instance_lock()
# Claims the machine-wide system menu instance for this start. The
# claim is an exclusive flock on the standing lock file, and the
# file carries the standing worker's record - its pid and its
# process-table start token - written by its holder. A start that
# finds the flock held reads the record: a live worker standing
# under it means this start yields; a record naming a worker that
# has died (or whose pid now names another process) means the
# instance is gone though its holder stands, and this start takes
# the instance over by replacing the lock file; no record at all
# means a claim is mid-start, and this start yields. A takeover
# claim is revalidated before the start proceeds - the held
# handle stat-matched against the file the lock path currently
# names - because a second contender replacing the file in the
# same window would otherwise leave two claims on two inodes.
# The file itself is never removed by a holder - removing a lock
# file races the next taker - only replaced by a taker-over,
# whose unlink leaves the old holder's handle pointing at an
# unlinked file its stop closes without touching the new claim.
# On a successful claim the record is cleared at once, so no
# contender can read a stale record in the window before the
# new worker is recorded.
# Input: runner object.
# Output: the open lock handle when this start may stand the menu,
#         or undef when an instance already stands.
sub _take_instance_lock {
    my ($self) = @_;
    my $lock_path = $self->_instance_lock_path;
    open my $lock_fh, '>>', $lock_path
      or die "Unable to open system menu instance lock '$lock_path': $!";
    $lock_fh->autoflush(1);
    if ( flock( $lock_fh, LOCK_EX | LOCK_NB ) ) {
        $self->_clear_instance_record($lock_fh);
        return $lock_fh;
    }
    my ( $standing_pid, $standing_token ) = $self->_read_instance_record($lock_path);
    close $lock_fh;
    return if !$standing_pid;
    return if $self->_standing_instance_alive( $standing_pid, $standing_token );

    # The recorded worker is gone: take the instance over.
    unlink $lock_path;
    open my $takeover_fh, '>>', $lock_path
      or die "Unable to open system menu instance lock '$lock_path': $!";
    $takeover_fh->autoflush(1);
    if ( !flock( $takeover_fh, LOCK_EX | LOCK_NB ) ) {
        close $takeover_fh;
        return;
    }
    # Revalidate the claim before anything spawns: a second
    # contender can read the same dead record and replace the
    # file after this start's unlink, leaving this handle flocked
    # on an orphaned inode the path no longer names - two claims
    # and two instances. The claim stands only while the held
    # handle is the very file the lock path currently names, by
    # device and inode; on a mismatch this start yields to the
    # claim the path names.
    my @held_stat  = stat($takeover_fh);
    my @named_stat = stat($lock_path);
    if (   !@held_stat
        || !@named_stat
        || $held_stat[0] != $named_stat[0]
        || $held_stat[1] != $named_stat[1] )
    {
        close $takeover_fh;
        return;
    }
    $self->_clear_instance_record($takeover_fh);
    return $takeover_fh;
}

# _read_instance_record($lock_path)
# Reads the standing worker's record from the lock file: its pid
# and, when the holder could read one, its start token.
# Input: the lock file's path.
# Output: the recorded pid and start token, either possibly undef.
sub _read_instance_record {
    my ( $self, $lock_path ) = @_;
    open my $fh, '<', $lock_path or return ( undef, undef );
    my $line = <$fh>;
    close $fh;
    return ( undef, undef ) if !defined $line;
    my ( $pid, $token ) = split /\s+/, $line;
    return ( undef, undef ) if !defined $pid || $pid !~ /\A[0-9]+\z/;
    return ( $pid + 0, $token );
}

# _standing_instance_alive($pid, $token)
# Judges whether the recorded worker still stands as itself, on
# the process table wherever the platform has one: a row at state
# Z is a dead worker its service never reaped - no instance,
# whatever its token says, though kill 0 still answers for it; a
# missing row is a process gone from the table; and when a start
# token was recorded the row must carry that token - a recycled
# pid is another process, not the instance. Where the platform
# has no table the token cannot be judged and the existence
# check alone decides.
# Input: the recorded pid and start token.
# Output: true when the recorded instance still stands.
sub _standing_instance_alive {
    my ( $self, $pid, $token ) = @_;
    my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
    if ( $table && !$table->{table_absent} ) {
        for my $row ( @{ $table->{rows} || [] } ) {
            next if !$row->{pid} || $row->{pid} != $pid;
            return 0 if $row->{state} && $row->{state} eq 'Z';
            return 1 if !defined $token || $token eq '';
            return ( defined $row->{start_token} && $row->{start_token} eq $token ) ? 1 : 0;
        }
        return 0;
    }
    return process_running($pid) ? 1 : 0;
}

# _record_instance($pid)
# Writes the standing worker's record into the held lock file,
# through the held handle: the worker's pid and its start token
# as the process table reads it now, while the pid is known to
# name the worker this start just spawned.
# Input: runner object and the worker's process id.
# Output: none; the record stands in the lock file.
sub _record_instance {
    my ( $self, $pid ) = @_;
    my $lock_fh = $self->{instance_lock} or return;
    my $token;
    my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
    if ( $table && !$table->{table_absent} ) {
        for my $row ( @{ $table->{rows} || [] } ) {
            next if !$row->{pid} || $row->{pid} != $pid;
            $token = $row->{start_token};
            last;
        }
    }
    seek( $lock_fh, 0, 0 ) or return;
    truncate( $lock_fh, 0 ) or return;
    print {$lock_fh} defined $token ? "$pid $token\n" : "$pid\n";
    $lock_fh->flush;
}

# _clear_instance_record($lock_fh)
# Empties the lock file's record through a held handle.
# Input: the open lock handle.
# Output: none; the record is cleared.
sub _clear_instance_record {
    my ( $self, $lock_fh ) = @_;
    seek( $lock_fh, 0, 0 );
    truncate( $lock_fh, 0 );
    return;
}

# stop()
# Requests native menu shutdown and waits until its worker process exits.
# The worker stops cleanly on TERM (its signal handler asks the menu to
# stop, so the native helper is stopped too); on Windows TERM maps to
# native process termination and the helper exits when its stdin closes.
# Input: runner object.
# Output: true after clean shutdown.
sub stop {
    my ($self) = @_;
    my $pid = $self->{menu_pid} or return 0;
    terminate_process( $pid, 'TERM' ) if process_running($pid);
    wait_process($pid);
    $self->{menu_pid} = undef;
    if ( defined $self->{items_file} ) {
        unlink $self->{items_file};
        $self->{items_file} = undef;
    }
    if ( $self->{instance_lock} ) {
        $self->_clear_instance_record( $self->{instance_lock} );
        close $self->{instance_lock};
        $self->{instance_lock} = undef;
    }
    return 1;
}

# run_with($callback)
# Runs one foreground service while the configured native menu worker is active,
# then stops and joins that worker on normal return or exception.
# Input: runner object and a code reference for the foreground service.
# Output: the service callback's scalar return value; propagates service or
#        shutdown errors without leaving an active menu worker.
sub run_with {
    my ( $self, $callback ) = @_;
    die "foreground callback must be a code reference\n" if ref($callback) ne 'CODE';

    my ( $result, $run_ok, $run_error );
    $run_ok = eval {
        $self->start;
        $result = $callback->();
        1;
    };
    $run_error = $@;

    my ( $stop_ok, $stop_error );
    $stop_ok = eval { $self->stop; 1 };
    $stop_error = $@;

    die "$run_error\nSystem menu shutdown also failed: $stop_error"
      if !$run_ok && !$stop_ok;
    die $run_error if !$run_ok;
    die $stop_error if !$stop_ok;
    return $result;
}

# _default_worker_command()
# Resolves the private system-menu-foreground helper beside the running
# d2 helper, in the same way the SSL backend command does.
# Input: runner object.
# Output: argv array reference for the menu worker process.
sub _default_worker_command {
    my ($self) = @_;
    my $running_helper = $ENV{DEVELOPER_DASHBOARD_RUNNING_HELPER};
    die 'Missing private Dashboard helper for system menu process'
      if !defined $running_helper || $running_helper eq '';
    my $helper = File::Spec->catfile( dirname($running_helper), '_dashboard-core' );
    return [ $^X, $helper, 'system-menu-foreground' ];
}

1;

__END__

=head1 NAME

Developer::Dashboard::SystemMenu::Runner - opt-in native indicator menu lifecycle

=head1 PURPOSE

This module maps the configured Dashboard indicators for one operating system
and runs the native System Menu adapter in its own worker process. It keeps
the blocking native event loop out of the command's main execution path and
out of the GoRoutine engine: the menu worker is a plain process, so the
foreground web service never has to pump an engine while it blocks in its
server loop.

=head1 WHY IT EXISTS

System Menu's C<run> method owns a blocking native event loop. Running that loop
directly would prevent the Dashboard process from continuing its normal work.
This runner starts no native adapter when the current platform has no enabled
indicator, and it retains one explicit stop-and-wait lifecycle for enabled
menus. The worker is a separate process because the foreground callback blocks
in the web server (Starman for plain HTTP, the SSL frontend for HTTPS), and
neither server loop pumps the GoRoutine engine: a timer routine driving the
menu would never fire. The menu items are plain data (name and icon only, no
code references), so they travel to the worker as JSON on its stdin.

=head1 WHEN TO USE

Use this runner from the private C<web-foreground> runtime after configuration
layers and current indicator state have been loaded. Do not instantiate it
from lightweight CLI commands. Native desktop visibility and shutdown still
require hosted checks on each supported operating system.

=head1 HOW TO USE

    my $runner = Developer::Dashboard::SystemMenu::Runner->new(
        config   => $config,
        store    => $indicator_store,
        platform => 'macos',
    );
    my $worker = $runner->start;
    # ... normal Dashboard runtime ...
    $runner->stop if $worker;

C<start> returns undef and does not load the native adapter when there are no
visible configured indicators. When enabled, it projects current states in
configuration order, writes them as JSON to a temporary file, and spawns the
private C<system-menu-foreground> helper with that file as the worker's stdin
and, as the final arguments of the worker command, the items file's path and
then the serving process's pid, so the worker can end itself - and remove the
items file, as a clean stop does - when the service dies without a clean stop.
C<stop> terminates the worker, waits for it to exit, and removes the items
file.

C<run_with($callback)> owns the common foreground-service lifecycle. It starts
the menu, invokes the callback, then requests and waits for menu shutdown after
either a normal callback return or an exception. The callback must be a code
reference. Its scalar result is returned unchanged; service errors are
re-thrown, and shutdown errors remain visible (including alongside a service
error).

=head1 EXAMPLES

An opt-in macOS configuration can select the build indicator:

    {
        indicators => [
            { name => 'build', indicator => { macos => 1 } },
        ],
    }

The same runner accepts C<windows> or C<ubuntu> as its platform key. Tests may
pass a C<worker_command> array reference to substitute a fake worker process
instead of the private helper; production callers omit it. A disabled
configuration returns no worker and does not spawn a process.

The foreground web service uses the wrapper form:

    my $status = $runner->run_with(sub { $server->run });

=head1 WHAT USES IT

The runtime menu integration uses this class to connect merged configuration,
IndicatorStore state, the pure SystemMenu projection, and the native event loop.
The focused Docker regression test injects a fake worker command to verify
selection and lifecycle without claiming native UI behavior.

=cut
