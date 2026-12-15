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
    }, $class;
}

# start()
# Starts the native menu worker only when the current platform has visible
# configured indicators. The menu runs in its own process (the private
# system-menu-foreground helper): the items are plain data, so they travel
# as JSON on the worker's stdin, and the parent never needs to pump an
# engine while the foreground web service blocks in its server loop.
# The menu is a singleton per machine (issue 436): before spawning, the
# start claims the machine-wide instance under the takeover arbiter
# (see _take_instance_lock); a start that finds a live instance
# standing yields - it returns undef and spawns nothing. The claim
# stands in two phases: under the arbiter the start writes a
# spawning marker carrying its own pid and start token, then the
# spawned worker completes the record with its own identity as its
# first act - so a crash between the spawn and the record leaves
# a marker a contender can judge, never a standing worker no
# record names. The marker write is checked, and a spawner whose
# token cannot be captured on a platform that has tokens never
# leaves a tokenless record standing: the start unwinds before
# anything spawns. The arbiter is held across the whole claim -
# the judgement, the marker, the spawn and the completed record
# - and the yield follows the standing worker itself, so a
# worker that dies under its live runner frees the next start
# to stand a new instance.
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

    my ($arbiter_fh) = $self->_take_instance_lock;
    return if !$arbiter_fh;

    # The claim's first phase: the spawning marker, written
    # under the arbiter before the spawn. A marker that cannot
    # be written, or that would stand tokenless on a platform
    # whose process table carries tokens, unwinds the claim
    # here - nothing has spawned, and no record a contender
    # could misjudge is left standing.
    my ( $own_token, $table_present ) = $self->_own_start_token;
    my $lock_path = $self->_instance_lock_path;
    if ( $table_present && !defined $own_token ) {
        close $arbiter_fh;
        die "Unable to read this process's start token for the system menu instance record in '$lock_path'\n";
    }
    my $marker = defined $own_token ? "spawning $$ $own_token\n" : "spawning $$\n";
    if ( !$self->_write_instance_record($marker) ) {
        my $error = "$!";
        $self->_write_instance_record('');
        close $arbiter_fh;
        die "Unable to record the system menu instance in '$lock_path': $error\n";
    }

    # Anything that fails between the marker and the completed
    # record clears the record again before it propagates: a
    # marker left standing names this live process, and a later
    # start in it would yield to its own dead claim.
    my ( $pid, $items_file );
    my $spawn_ok = eval {
        my $items_json = JSON::XS->new->utf8->canonical->encode($items);
        my ( $fh, $file ) = tempfile( UNLINK => 0 );
        print {$fh} $items_json or die "Unable to write menu items file: $!";
        close $fh or die "Unable to close menu items file: $!";
        $items_file = $file;
        # The worker is handed the items file's path and then the
        # serving process's pid as the final arguments of its command:
        # the menu's life is tied to the service, so the worker watches
        # that pid and ends itself when the service dies without
        # unwinding this runner's stop (a signal death of the foreground
        # process never reaches stop) - removing the items file on that
        # exit, as stop does on the clean path.
        my @command = @{ $self->{worker_command} || $self->_default_worker_command };
        push @command, $items_file, $$;
        $pid = spawn( \@command, { stdin => $items_file } );
        die "the menu worker could not be spawned\n" if !$pid;
        1;
    };
    if ( !$spawn_ok ) {
        my $error = $@ || "the menu worker could not be spawned\n";
        unlink $items_file if defined $items_file;
        $self->_write_instance_record('');
        close $arbiter_fh;
        die $error;
    }
    $self->{menu_pid}   = $pid;
    $self->{items_file} = $items_file;

    # The claim's second phase: the record completed. The
    # worker completes it with its own identity as its first
    # act; the claim waits a short grace for that publish, still
    # under the arbiter, and completes the record itself from
    # the spawned pid when the worker has not - a worker that
    # cannot record itself (a test double, a worker that died
    # at its first act) still leaves a record naming it, never
    # a standing worker no record names. The completion is
    # checked like the marker was: the worker's token lands in
    # the record, or the whole start unwinds - the worker
    # stopped, the record cleared - before the error
    # propagates.
    if ( !$self->_record_completed_by_worker( $pid, $own_token ) ) {
        my $error = $self->_complete_instance_record( $pid, $table_present );
        if ( defined $error ) {
            $self->stop;
            $self->_write_instance_record('');
            close $arbiter_fh;
            die "Unable to record the system menu instance in '$lock_path': $error\n";
        }
    }
    # The arbiter is released with the record standing
    # completed: a waiting taker now reads the worker's record,
    # and only a crash inside the claim leaves a marker for the
    # contender's bounded completion wait.
    close $arbiter_fh;
    return $pid;
}

# _record_completed_by_worker($pid, $marker_token)
# Waits a short grace for the spawned worker to complete the
# instance record with its own identity, as its first act:
# polls the record while it still stands as this start's
# spawning marker.
# Input: runner object, the worker's process id and the
#        marker's spawner token.
# Output: true when the record stands completed naming the
#         worker, false when the grace passes with the marker
#         still standing.
sub _record_completed_by_worker {
    my ( $self, $pid, $marker_token ) = @_;
    require Time::HiRes;
    my $lock_path = $self->_instance_lock_path;
    for ( 1 .. 20 ) {
        my ( $record_pid, $record_token, $spawning ) = $self->_read_instance_record($lock_path);
        return 1 if !$spawning && $record_pid && $record_pid == $pid;
        return 0 if !$spawning;
        Time::HiRes::sleep(0.05);
    }
    my ( $record_pid, $record_token, $spawning ) = $self->_read_instance_record($lock_path);
    return ( !$spawning && $record_pid && $record_pid == $pid ) ? 1 : 0;
}

# _complete_instance_record($pid, $table_present)
# Completes the instance record from the spawned worker's
# pid, in the claim, when the worker has not completed it
# itself: the worker's start token as the process table reads
# it now, while the pid is known to name the worker this
# start just spawned. Every step is checked - on a platform
# whose table carries tokens the token must land, and the
# write must land - because an unrecorded or tokenless record
# defeats every later contender's judgement.
# Input: runner object, the worker's process id and the
#        table-presence flag from the claim.
# Output: undef when the record stands completed, or the
#         failure's error text.
sub _complete_instance_record {
    my ( $self, $pid, $table_present ) = @_;
    my $token;
    my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
    if ( $table && !$table->{table_absent} ) {
        for my $row ( @{ $table->{rows} || [] } ) {
            next if !$row->{pid} || $row->{pid} != $pid;
            $token = $row->{start_token};
            last;
        }
    }
    if ( $table_present && !defined $token ) {
        return 'the worker start token could not be read';
    }
    my $record = defined $token ? "$pid $token\n" : "$pid\n";
    return undef if $self->_write_instance_record($record);
    return "$!";
}

# _instance_lock_path()
# The instance lock's home: one fixed place per machine and user -
# the account's home directory as the passwd entry records it, so
# the path follows neither the caller's temp directory nor any
# other part of its environment (a start under a different TMPDIR
# must still find the standing instance). The temp directory is
# only the last resort, when no home can be resolved at all. The
# DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK seam stands ahead of the
# home: a test suite sets it per run so its starts contend on its
# own lock file and never the account's; production never sets
# it.
# Input: runner object.
# Output: the lock file's path.
sub _instance_lock_path {
    my ($self) = @_;
    my $seam = $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};
    return $seam if defined $seam && $seam ne '';
    my $home = passwd_home_directory($>) || $ENV{HOME} || File::Spec->tmpdir;
    return File::Spec->catfile( $home, '.developer-dashboard-system-menu.lock' );
}

# _instance_arbiter_path()
# The takeover arbiter's home: beside the lock file, derived from
# its path, so the lock-path seam redirects the whole claim
# apparatus with one setting. The arbiter file is never replaced
# and never removed - its stability is what lets it serialize the
# claim window.
# Input: runner object.
# Output: the arbiter file's path.
sub _instance_arbiter_path {
    my ($self) = @_;
    return $self->_instance_lock_path . '-arbiter';
}

# _take_instance_lock()
# Claims the machine-wide system menu instance for this start,
# under the takeover arbiter. The claim window - reading the
# standing record, replacing the lock file when the record does
# not hold the instance, and standing the new claim's marker -
# is serialized on the arbiter: a stable file, never replaced,
# whose blocking flock this start holds from its fresh record
# read until its claim stands completed (the caller releases
# it, after the record lands). A second taker therefore waits out
# the whole claim and then reads a completed record or a live
# claim's marker, where the earlier constructions raced: two
# contenders reading the same dead record before either
# replaced the file each claimed a different inode, and no
# check on a replaceable file can arbitrate between two
# takers. Inside the arbiter the record is read fresh and
# judged on identity, never on existence alone:
# - a worker record naming a live worker standing as itself
#   (its pid, its start token matched in the process table)
#   holds the instance: this start yields;
# - a spawning marker naming a live spawner is a claim in
#   flight: this start yields. A marker whose spawner has
#   died is waited out for a bounded time - the spawned
#   worker completes the record as its first act, and a
#   completion landing inside the bound is judged as a
#   record; no completion means the claim died with its
#   spawner and does not latch the instance;
# - anything else - a dead or recycled worker, a tokenless
#   record (unproven is not standing: a missing token never
#   widens the judgement to existence alone) - does not hold
#   the instance, and this start takes it over by replacing
#   the lock file, orphaning the old holder's record. The
#   replacement is checked: an unlink the filesystem refuses
#   aborts the claim with an error before the file is opened
#   or cleared, because proceeding would leave two holders
#   sharing one inode, each able to clear the other's
#   record. Where no record stands there is no holder to
#   orphan, and the standing file is claimed as it is.
# Input: runner object.
# Output: the arbiter handle when this start may stand the
#         menu, or an empty list when an instance already
#         stands.
sub _take_instance_lock {
    my ($self) = @_;
    my $lock_path    = $self->_instance_lock_path;
    my $arbiter_path = $self->_instance_arbiter_path;

    open my $arbiter_fh, '>>', $arbiter_path
      or die "Unable to open system menu instance arbiter '$arbiter_path': $!";
    $arbiter_fh->autoflush(1);
    flock( $arbiter_fh, LOCK_EX )
      or die "Unable to take system menu instance arbiter '$arbiter_path': $!";

    my ( $standing_pid, $standing_token, $spawning ) = $self->_read_instance_record($lock_path);
    if ( $spawning && $standing_pid ) {
        if ( $self->_standing_instance_alive( $standing_pid, $standing_token ) ) {
            close $arbiter_fh;
            return;
        }
        ( $standing_pid, $standing_token, $spawning ) = $self->_await_completed_record($lock_path);
    }
    if ( !$spawning && $standing_pid && $self->_standing_instance_alive( $standing_pid, $standing_token ) ) {
        close $arbiter_fh;
        return;
    }

    if ( $standing_pid || $spawning ) {
        unlink $lock_path or do {
            my $error = $!;
            close $arbiter_fh;
            die "Unable to replace system menu instance lock '$lock_path': $error\n";
        };
    }
    return $arbiter_fh;
}

# _await_completed_record($lock_path)
# Waits out a dead spawner's marker for the completion the
# spawned worker writes as its first act: polls the record
# until it stops standing as that marker or the bound passes.
# The bound is short - the completion is a starting worker's
# first act - and a claim whose completion never lands does
# not latch the instance.
# Input: the lock file's path.
# Output: the record as it stands when the wait ends - pid,
#         start token and the spawning flag.
sub _await_completed_record {
    my ( $self, $lock_path ) = @_;
    require Time::HiRes;
    my ( $pid, $token, $spawning );
    for ( 1 .. 25 ) {
        Time::HiRes::sleep(0.2);
        ( $pid, $token, $spawning ) = $self->_read_instance_record($lock_path);
        last if !$spawning;
    }
    return ( $pid, $token, $spawning );
}

# _read_instance_record($lock_path)
# Reads the standing record from the lock file: a worker
# record carries the worker's pid and, when its writer could
# read one, its start token; a spawning marker carries the
# word "spawning" ahead of the spawner's own pid and token.
# The read is bounded - a record is a few words, well under
# the bound - because the path can name a device or a damaged
# file whose contents never reach a newline, and an unbounded
# line read against it would consume memory without end. A
# buffer that does not parse is no record.
# Input: the lock file's path.
# Output: the recorded pid and start token, either possibly
#         undef, and a flag true when the record is a
#         spawning marker.
sub _read_instance_record {
    my ( $self, $lock_path ) = @_;
    open my $fh, '<', $lock_path or return ( undef, undef, 0 );
    my $buffer = '';
    my $read   = read( $fh, $buffer, 256 );
    close $fh;
    return ( undef, undef, 0 ) if !$read;
    my ($line) = split /\n/, $buffer, 2;
    return ( undef, undef, 0 ) if !defined $line;
    my @fields = split /\s+/, $line;
    my $spawning = 0;
    if ( @fields && $fields[0] eq 'spawning' ) {
        $spawning = 1;
        shift @fields;
    }
    my ( $pid, $token ) = @fields;
    return ( undef, undef, $spawning ) if !defined $pid || $pid !~ /\A[0-9]+\z/;
    return ( $pid + 0, $token, $spawning );
}

# _standing_instance_alive($pid, $token)
# Judges whether the recorded process still stands as itself,
# on the process table wherever the platform has one: a row
# at state Z is a dead process its parent never reaped - not
# standing, whatever its token says, though kill 0 still
# answers for it; a missing row is a process gone from the
# table; and the row must carry the recorded start token - a
# recycled pid is another process, not the instance. A record
# without a token is unproven, never standing: a missing
# token does not widen the judgement to existence alone,
# which any long-lived process inheriting the pid would
# satisfy forever. Where the platform has no table no token
# can exist or be judged, and the existence check alone
# decides, as it always has there.
# Input: the recorded pid and start token.
# Output: true when the recorded process stands as itself.
sub _standing_instance_alive {
    my ( $self, $pid, $token ) = @_;
    my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
    if ( $table && !$table->{table_absent} ) {
        return 0 if !defined $token || $token eq '';
        for my $row ( @{ $table->{rows} || [] } ) {
            next if !$row->{pid} || $row->{pid} != $pid;
            return 0 if $row->{state} && $row->{state} eq 'Z';
            return ( defined $row->{start_token} && $row->{start_token} eq $token ) ? 1 : 0;
        }
        return 0;
    }
    return process_running($pid) ? 1 : 0;
}

# _own_start_token()
# This process's own start token, as the process table reads
# it, for the spawning marker: the marker names the spawner
# so a contender can judge whether the claim's owner still
# stands.
# Input: runner object.
# Output: the token and a flag true when the platform has a
#         process table at all; the token is undef when this
#         process's row cannot be read.
sub _own_start_token {
    my ($self) = @_;
    my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
    return ( undef, 0 ) if !$table || $table->{table_absent};
    for my $row ( @{ $table->{rows} || [] } ) {
        next if !$row->{pid} || $row->{pid} != $$;
        return ( $row->{start_token}, 1 );
    }
    return ( undef, 1 );
}

# _write_instance_record($text)
# Writes the given text as the lock file's whole record, by
# path, every step checked. The record is the only evidence a
# contender judges by, so a write that cannot land must be
# known to its writer: an unrecorded claim defeats every
# later judgement.
# Input: runner object and the record text.
# Output: true when the record stands written, false on a
#         failed write.
sub _write_instance_record {
    my ( $self, $text ) = @_;
    my $lock_path = $self->_instance_lock_path;
    open my $fh, '>', $lock_path or return 0;
    my $printed = print {$fh} $text;
    my $closed  = close $fh;
    return ( $printed && $closed ) ? 1 : 0;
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
    # The claim's record is cleared under the arbiter, and only
    # when it still names this runner's own start - the
    # completed record naming its worker, or its spawning
    # marker - because a takeover may already have replaced
    # the claim with a new holder's, whose record is not this
    # stop's to clear. Best effort throughout: stop is called
    # on unwind paths and must not fail on the record's
    # account.
    eval {
        my $lock_path    = $self->_instance_lock_path;
        my $arbiter_path = $self->_instance_arbiter_path;
        open my $arbiter_fh, '>>', $arbiter_path or die "arbiter: $!";
        flock( $arbiter_fh, LOCK_EX ) or die "arbiter flock: $!";
        my ( $record_pid, $record_token, $spawning ) = $self->_read_instance_record($lock_path);
        my $mine = $record_pid
          && ( ( !$spawning && $record_pid == $pid ) || ( $spawning && $record_pid == $$ ) );
        $self->_write_instance_record('') if $mine;
        close $arbiter_fh;
    };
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
