package Developer::Dashboard::SystemMenu::Runner;

use strict;
use warnings;

our $VERSION = '6.59';

use Capture::Tiny qw(capture);
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempfile);
use Fcntl qw(:flock);
# Issue 776: product encode goes through the house salvage road, never
# the raw XS encoder, whose blessed-boolean test reads process-wide
# statics the clone hook zeroes - after any routine it would refuse.
use Developer::Dashboard::JSON qw(json_encode_with_options);

use Developer::Dashboard::GoRoutine qw(
  process_running
  spawn
  terminate_process
  wait_process
);
use Developer::Dashboard::Platform qw(passwd_home_directory system_menu_instance_lock_path);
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
# anything spawns. The arbiter is held across the claim window
# only - the judgement, the takeover and the marker - and is
# then released: the marker protects the spawn window, the
# claim waits the worker's publish without holding the lock,
# and the arbiter is re-acquired to validate the publish and
# complete the record where the worker has not. The yield
# follows the standing worker itself, so a worker that dies
# under its live runner frees the next start to stand a new
# instance.
# Input: runner object.
# Output: worker process id when started, or undef when the menu is
#         disabled or an instance already stands.
sub start {
    my ($self) = @_;
    die "system menu runner is already active\n" if $self->{menu_pid};
    $self->{_worker_ended_early} = 0;

    my $states = [ $self->{store}->list_indicators ];
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $self->{config},
        indicators => $states,
        platform   => $self->{platform},
    );
    return if !@{$items};

    my $mode = $self->_token_mode;
    my ($arbiter_fh) = $self->_take_instance_lock;
    return if !$arbiter_fh;

    # The claim's first phase: the spawning marker, written
    # under the arbiter before the spawn. A marker that cannot
    # be written, or that would stand tokenless where the
    # platform has a token source, unwinds the claim here -
    # nothing has spawned, and no record a contender could
    # misjudge is left standing.
    my ($own_token) = $self->_own_start_token($mode);
    my $lock_path = $self->_instance_lock_path;
    if ( $mode ne 'none' && !defined $own_token ) {
        close $arbiter_fh;
        die "Unable to read this process's start token for the system menu instance record in '$lock_path'\n";
    }
    my $marker = defined $own_token ? "spawning $$ $own_token\n" : "spawning $$\n";
    if ( !$self->_write_instance_record($marker) ) {
        my $error = "$!";
        $self->_clear_instance_record;
        close $arbiter_fh;
        die "Unable to record the system menu instance in '$lock_path': $error\n";
    }
    # The claim window closes with the marker standing: the
    # arbiter is released before the spawn, and the marker
    # protects the window the publish lands in - a contender
    # reads the live spawner's marker and yields, so the lock
    # is not held across the wait.
    close $arbiter_fh;

    # Anything that fails at the spawn clears the record again
    # before it propagates: a marker left standing names this
    # live process, and a later start in it would yield to its
    # own dead claim.
    my ( $pid, $items_file );
    my $spawn_ok = eval {
        my $items_json = json_encode_with_options( $items, utf8 => 1 );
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
        # exit, as stop does on the clean path. The worker is also
        # handed the service's own start token, in its environment:
        # its service watch judges the service by that token, and a
        # token captured by the worker after its bootstrap could
        # name a recycled pid's process instead.
        my @command = @{ $self->{worker_command} || $self->_default_worker_command };
        push @command, $items_file, $$;
        my %options = ( stdin => $items_file );
        if ( defined $own_token ) {
            $options{env} = {
                %ENV,
                DEVELOPER_DASHBOARD_SYSTEM_MENU_SERVICE_TOKEN => $own_token,
            };
        }
        $pid = spawn( \@command, \%options );
        die "the menu worker could not be spawned\n" if !$pid;
        1;
    };
    if ( !$spawn_ok ) {
        my $error = $@ || "the menu worker could not be spawned\n";
        unlink $items_file if defined $items_file;
        $self->_clear_instance_record;
        die $error;
    }
    $self->{menu_pid}   = $pid;
    $self->{menu_pid_token}
      = ( eval { Developer::Dashboard::GoRoutine::process_row($pid) } || {} )->{start_token};
    $self->{items_file} = $items_file;
    # Under the spawned watcher the pid is noted the instant
    # it spawns (issue 551): a watcher killed inside the
    # publish grace below still leaves its worker named, so
    # restoration ends the orphan, never leaves it double.
    _note_pid( $self->{_watch_worker_file}, $pid )
      if $self->{_watch_worker_file};
    _watch_state_write( $self->{_watch_worker_file} . '.items', "$items_file\n" )
      if $self->{_watch_worker_file} && $items_file;

    # The claim's second phase: the record completed. The
    # worker completes it with its own identity as its first
    # act; the claim waits a short grace for that publish,
    # holding no lock, and where the worker has not published
    # the arbiter is re-acquired to validate the record and
    # complete it from the spawned pid - a worker that cannot
    # record itself (a test double) still leaves a record
    # naming it, never a standing worker no record names. The
    # completion is checked like the marker was: the worker's
    # token lands in the record, or the start unwinds before
    # the error propagates. A worker the completion finds
    # already ended (its row at state Z, its process gone)
    # completes nothing - the claim clears its marker and
    # reports none standing, so the dead claim latches no
    # later start. A completion that fails unwinds the other
    # way: the worker is shut down inside the shutdown bound
    # and the error reports, and the claim's fate splits on
    # the termination - confirmed gone, the claim clears;
    # only an unconfirmed termination retains it as a record,
    # the marker judged by its dead or living spawner like
    # any other, rather than a held lock - and the arbiter
    # is never left held across the wait.
    my $published = $self->_record_completed_by_worker( $pid, $mode );
    if ($published) {
        # The published path judges the worker's life as the
        # fallback path does, and judges it under the
        # validation arbiter: a publisher holds that arbiter
        # across its rename, so taking it proves the rename
        # is finished - not that the publisher has ended.
        # An exiting publisher can release the arbiter while
        # still standing in its exit tail, token intact and
        # not yet waitable, and no instant check tells that
        # worker from one that published and runs on; it
        # reads standing here, and its record is judged
        # dead and taken over by the next contender once
        # the exit completes. A worker the check finds
        # ended is not a standing instance: its claim
        # clears and the start reports none standing. A
        # record that no longer names this worker under the
        # arbiter is a successor's, and the start unwinds.
        my $validate_fh = $self->_take_arbiter_bounded;
        if ( !$validate_fh ) {
            $self->_shutdown_worker( rollback => 1 );
            die "Unable to take system menu instance arbiter within the bounded startup wait\n";
        }
        my ( $p_pid, $p_token, $p_spawning ) = $self->_read_instance_record($lock_path);
        my $names_worker = ( $p_pid && $p_pid == $pid && !$p_spawning ) ? 1 : 0;
        my $alive = $names_worker ? $self->_standing_instance_alive( $pid, $p_token ) : undef;
        $alive = 0 if !defined $alive && $names_worker && $self->_spawned_child_exited($pid);
        close $validate_fh;
        if ( !$names_worker ) {
            my $gone = $self->_shutdown_worker( rollback => 1 );
            die "Unable to confirm the system menu worker shutdown on rollback\n" if !$gone;
            $self->_clear_own_claim($pid);
            return;
        }
        if ( defined $alive && !$alive ) {
            $self->{_worker_ended_early} = 1;
            my $gone = $self->_shutdown_worker( rollback => 1 );
            die "Unable to confirm the system menu worker shutdown on rollback\n" if !$gone;
            $self->_clear_own_claim($pid);
            return;
        }
    }
    if ( !$published ) {
        my $validate_fh = $self->_take_arbiter_bounded;
        if ( !$validate_fh ) {
            $self->_shutdown_worker( rollback => 1 );
            die "Unable to take system menu instance arbiter within the bounded startup wait\n";
        }
        my ( $status, $error );
        if ( $self->_record_completed_now( $pid, $mode ) ) {
            # A publication that landed after the grace's last
            # poll is judged through the same liveness check
            # the published path applies, here under the
            # validation arbiter: a worker that published and
            # died in that window is no standing instance, and
            # its claim is routed through the dead handling
            # below like any ended worker's.
            my ( $r_pid, $r_token, $r_spawning ) = $self->_read_instance_record($lock_path);
            if ( $r_pid && $r_pid == $pid && !$r_spawning ) {
                my $alive = $self->_standing_instance_alive( $pid, $r_token );
                $alive = 0 if !defined $alive && $self->_spawned_child_exited($pid);
                $status = 'dead' if defined $alive && !$alive;
            }
        }
        else {
            ( $status, $error ) = $self->_complete_instance_record( $pid, $mode );
        }
        close $validate_fh;
        if ( defined $status && $status eq 'dead' ) {
            $self->{_worker_ended_early} = 1;
            my $gone = $self->_shutdown_worker( rollback => 1 );
            die "Unable to confirm the system menu worker shutdown on rollback\n" if !$gone;
            $self->_clear_own_claim($pid);
            return;
        }
        if ( defined $status && $status eq 'superseded' ) {
            my $gone = $self->_shutdown_worker( rollback => 1 );
            die "Unable to confirm the system menu worker shutdown on rollback\n" if !$gone;
            return;
        }
        if ( defined $status && $status eq 'error' ) {
            my $gone = $self->_shutdown_worker( rollback => 1 );
            $self->_clear_own_claim($pid) if $gone;
            die "Unable to record the system menu instance in '$lock_path': $error\n";
        }
    }
    # The completed record this start stands behind, read
    # back for stop: stop clears the record only when it
    # still stands exactly as this start left it, pid and
    # token together - a successor's record at the same pid
    # is not this stop's to clear. On a none-token platform
    # the record carries no token, so the snapshot also
    # carries the record's generation: a successor at a
    # reused pid writes an identical text, and only the
    # generation tells its record from this start's.
    my ( $record_pid, $record_token, $record_spawning ) = $self->_read_instance_record($lock_path);
    if ( $record_pid && $record_pid == $pid && !$record_spawning ) {
        # The record is the authoritative completion identity,
        # including when the first post-spawn row lookup failed.
        # Keep it on the runner for stop and rollback signal gates.
        $self->{menu_pid_token} = $record_token if defined $record_token;
        $self->{_instance_record} = [ $record_pid, $record_token, $self->_record_generation($lock_path) ];
    }
    return $pid;
}

# _record_completed_by_worker($pid, $mode)
# Waits a short grace for the spawned worker to complete the
# instance record with its own identity, as its first act:
# polls the record while it still stands as this start's
# spawning marker. A completion counts only when it carries
# the same token discipline the claim side applies - a
# pid-only publish (an older build's shape) is not a
# completion where the platform has a token source, and the
# claim goes on to complete the record itself, token and
# all.
# Input: runner object, the worker's process id and the
#        claim's token mode.
# Output: true when the record stands completed naming the
#         worker, false when the grace passes with the marker
#         still standing.
sub _record_completed_by_worker {
    my ( $self, $pid, $mode ) = @_;
    require Time::HiRes;
    for ( 1 .. 20 ) {
        return 1 if $self->_record_completed_now( $pid, $mode );
        my ( $record_pid, $record_token, $spawning ) = $self->_read_instance_record( $self->_instance_lock_path );
        return 0 if !$spawning;
        Time::HiRes::sleep(0.05);
    }
    return $self->_record_completed_now( $pid, $mode ) ? 1 : 0;
}

# _record_completed_now($pid, $mode)
# A single read of the completion question the grace polls:
# whether the record stands completed by the worker now,
# under the same token discipline.
# Input: runner object, the worker's process id and the
#        claim's token mode.
# Output: true when the record stands completed naming the
#         worker.
sub _record_completed_now {
    my ( $self, $pid, $mode ) = @_;
    my ( $record_pid, $record_token, $spawning ) = $self->_read_instance_record( $self->_instance_lock_path );
    return ( !$spawning && $record_pid && $record_pid == $pid
          && ( $mode eq 'none' || defined $record_token ) ) ? 1 : 0;
}

# _complete_instance_record($pid, $mode)
# Completes the instance record from the spawned worker's
# pid, in the claim, when the worker has not completed it
# itself: the worker's identity as the platform's token
# source reads it now, while the pid is known to name the
# worker this start just spawned. The read judges the
# worker's state as well as its token - a worker already
# ended (its table row at state Z, its process gone) is no
# standing instance and completes nothing. Every step is
# checked - where the platform has a token source the token
# must land, and the write must land - because an unrecorded
# or tokenless record defeats every later contender's
# judgement.
# Input: runner object, the worker's process id and the
#        claim's token mode.
# Output: a status and, on failure, the error text: 'done'
#         when the record stands completed, 'dead' when the
#         worker has already ended, 'error' with its text
#         when the completion could not be made.
sub _complete_instance_record {
    my ( $self, $pid, $mode ) = @_;
    my $token;
    if ( $mode eq 'table' ) {
        my $row = $self->_table_row($pid);
        return ('dead') if $row && defined $row->{state} && $row->{state} eq 'Z';
        if ( !$row ) {
            # The row is already gone - the worker exited
            # and was reaped before this read, the shape the
            # source and none modes judge dead on their
            # existence evidence. The child's own exit state
            # and bare existence judge it here: exited is
            # dead, and only a worker still standing with
            # its row unreadable keeps the error below.
            return ('dead') if $self->_spawned_child_exited($pid) || !process_running($pid);
            return ( 'error', 'the worker start token could not be read' );
        }
        $token = $row->{start_token};
        return ( 'error', 'the worker start token could not be read' ) if !defined $token;
    }
    elsif ( $mode eq 'source' ) {
        return ('dead') if $self->_start_state($pid) eq 'Z';
        return ('dead') if !process_running($pid);
        $token = $self->_start_ticks($pid);
        return ( 'error', 'the worker start token could not be read' ) if !defined $token;
    }
    else {
        return ('dead') if !process_running($pid) || $self->_spawned_child_exited($pid);
    }
    # The completion writes only over this start's own claim:
    # where a successor's claim replaced the marker during
    # the grace, the completion leaves that record intact
    # and reports the start superseded. A record standing
    # completed in this worker's own name is this claim's
    # to complete - a pid-only publish still wants the
    # token the completion writes.
    my $lock_path = $self->_instance_lock_path;
    my ( $standing_pid, $standing_token, $standing_spawning ) = $self->_read_instance_record($lock_path);
    my $own = ( $standing_spawning && $standing_pid && $standing_pid == $$ )
      || ( !$standing_spawning && $standing_pid && $standing_pid == $pid );
    return ('superseded') if !$own;
    my $record = defined $token ? "$pid $token\n" : "$pid\n";
    if ( $self->_publish_instance_record($record) ) {
        $self->{menu_pid_token} = $token if defined $token;
        return ('done');
    }
    return ( 'error', "$!" );
}

# _instance_lock_path()
# The instance lock's home, resolved by the one resolver both
# ends of the claim share - the platform's
# system_menu_instance_lock_path: the seam, then the account's
# passwd home, then the uid-keyed fallback where no passwd
# home stands. The runner and the foreground worker resolve
# through the same function, so they can never resolve
# different locks for one account.
# Input: runner object.
# Output: the lock file's path.
sub _instance_lock_path {
    my ($self) = @_;
    return system_menu_instance_lock_path($>);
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
# read until its marker stands written (the caller releases
# it there; the completion is validated under a re-acquired
# arbiter, in start). A second taker therefore waits out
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
#   spawner and does not latch the instance. A marker naming
#   this very process is its own abandoned claim - a failed
#   clear can leave one behind - and never latches it: this
#   start takes its own claim over, where another process's
#   marker still yields as above;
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

    # The awaited worker completes the record under this
    # same arbiter, so a wait for its completion cannot hold
    # the arbiter - it would hold the lock for its whole
    # bound and the completion it waits for could never
    # land inside it. The wait therefore runs at most once
    # per claim, with the arbiter released, and the record
    # is judged afresh on the re-take.
    my $awaited = 0;
    while (1) {
        my $arbiter_fh = $self->_take_arbiter_bounded;
        return if !$arbiter_fh;
        $arbiter_fh->autoflush(1);

        my ( $standing_pid, $standing_token, $spawning ) = $self->_read_instance_record($lock_path);
        if ( $spawning && $standing_pid && $standing_pid != $$ ) {
            my $alive = $self->_standing_instance_alive( $standing_pid, $standing_token );
            if ( !defined $alive || $alive ) {
                close $arbiter_fh;
                return;
            }
            if ( !$awaited ) {
                $awaited = 1;
                close $arbiter_fh;
                $self->_await_completed_record($lock_path);
                next;
            }
        }
        if ( !$spawning && $standing_pid ) {
            my $alive = $self->_standing_instance_alive( $standing_pid, $standing_token );
            if ( !defined $alive || $alive ) {
                close $arbiter_fh;
                return;
            }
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

# _record_generation($lock_path)
# The standing record's generation: the filesystem
# identity of the record as it was written - device,
# inode and the modification and change times at
# sub-second resolution. A successor's record replaces
# the write, by rename or in place, and reads as a
# different generation even where its text is identical
# to the record it replaced, which on a none-token
# platform it can be: the pid alone cannot tell a
# successor at a reused pid from the worker this start
# left. Read at the moment a start leaves its record
# standing and checked by its stop, the generation is
# the identity the token is where tokens exist.
# Input: the lock file's path.
# Output: the generation string, or undef when the file
#         cannot be stated.
sub _record_generation {
    my ( $self, $lock_path ) = @_;
    my @stat = eval { require Time::HiRes; Time::HiRes::stat($lock_path) };
    @stat = stat $lock_path if !@stat;
    return undef if !@stat;
    return join( ':', $stat[0], $stat[1], $stat[9], $stat[10] );
}

# _same_record_generation($standing, $snapshot)
# Whether two generations name the same written record:
# device, inode and mtime decide, never ctime alone. The
# ctime can settle after the rename that published the
# record, so a snapshot read at start may carry the
# pre-settling ctime of the very record still standing,
# and demanding it would leave that record past its stop
# (issue 551, proof 1330). A successor differs where it
# must: a rename lands a new inode, an in-place rewrite a
# new mtime. An unreadable or malformed generation on
# either side fails closed.
# Input: the standing and snapshot generation strings.
# Output: true where they name the same record.
sub _same_record_generation {
    my ( $standing, $snapshot ) = @_;
    return 0 if !defined $standing || !defined $snapshot;
    my @standing = split /:/, $standing;
    my @snapshot = split /:/, $snapshot;
    return 0 if @standing < 3 || @snapshot < 3;
    return join( ':', @standing[ 0 .. 2 ] ) eq join( ':', @snapshot[ 0 .. 2 ] ) ? 1 : 0;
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
    return ( undef, undef, 0 ) if !-f $lock_path;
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
# under the claim's token mode. On a platform whose process
# table enumerates, the table judges: a row at state Z is a
# dead process its parent never reaped - not standing,
# whatever its token says, though kill 0 still answers for
# it; a missing row is a process gone from the table; and
# the row must carry the recorded start token - a recycled
# pid is another process, not the instance. A record without
# a token is unproven, never standing: a missing token does
# not widen the judgement to existence alone, which any
# long-lived process inheriting the pid would satisfy
# forever. Where the table cannot enumerate but a token
# source exists, the token and the state are read per
# process from that source and judged the same way - the
# state first, so an unreaped dead process is not standing
# there either. Where the platform has
# no token source at all no token can exist or be judged,
# and the existence check alone decides, as it always has
# there. A lookup that cannot decide - the table read
# failed or stands absent in the table's mode, the
# per-process token unreadable while the process stands
# in the degraded mode - answers undef, neither standing
# nor ended: takeover is for a confirmed end or a token
# that differs, never for an unreadable one, and the
# caller preserves the record on an undecided lookup.
# Input: the recorded pid and start token.
# Output: true when the recorded process stands as itself,
#         false when it stands decided ended or another
#         process, undef when the lookup cannot decide.
sub _standing_instance_alive {
    my ( $self, $pid, $token ) = @_;
    return 0 if !$pid;
    my $mode = $self->_token_mode;
    return ( process_running($pid) && !$self->_spawned_child_exited($pid) ) ? 1 : 0 if $mode eq 'none';
    return 0 if !defined $token || $token eq '';
    if ( $mode eq 'source' ) {
        return 0 if $self->_start_state($pid) eq 'Z';
        my $ticks = $self->_start_ticks($pid);
        return ( $ticks eq $token ) ? 1 : 0 if defined $ticks;
        return process_running($pid) ? undef : 0;
    }
    my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
    return undef if !$table || $table->{table_absent};
    for my $row ( @{ $table->{rows} || [] } ) {
        next if !$row->{pid} || $row->{pid} != $pid;
        return 0 if $row->{state} && $row->{state} eq 'Z';
        return ( defined $row->{start_token} && $row->{start_token} eq $token ) ? 1 : 0;
    }
    return process_running($pid) ? undef : 0;
}

# _token_mode()
# The claim's token mode, consulted once per runner from
# the platform's capabilities - never inferred from one
# table read's shape alone. The process table's capability
# report names the platform's token source: 'none' (the
# Windows shape) means no start tokens exist there, and the
# claim runs on existence alone. A table that enumerates is
# the token source for every judgement ('table'). A table
# that cannot enumerate - present but listing nothing, or
# absent where the platform's fallback leaves it so - is
# not a token source at all, and the tokens are read per
# process from the source the capability names ('source':
# on POSIX, the procfs start ticks the collector's portable
# read already uses, the same values the table carries).
# Input: runner object.
# Output: 'table', 'source' or 'none'.
sub _token_mode {
    my ($self) = @_;
    return $self->{_token_mode} if defined $self->{_token_mode};
    my $caps = eval { Developer::Dashboard::GoRoutine::process_table_capabilities() } || {};
    my $mode;
    if ( defined $caps->{token_source} && $caps->{token_source} eq 'none' ) {
        $mode = 'none';
    }
    else {
        my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
        $mode = ( $table && !$table->{table_absent} && @{ $table->{rows} || [] } ) ? 'table' : 'source';
    }
    return $self->{_token_mode} = $mode;
}

# _table_row($pid)
# One process's row from a fresh process table read, or
# undef when the table cannot be read, stands absent, or
# lists no such process.
# Input: runner object and a process id.
# Output: the row hash, or undef.
sub _table_row {
    my ( $self, $pid ) = @_;
    my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
    return undef if !$table || $table->{table_absent};
    for my $row ( @{ $table->{rows} || [] } ) {
        next if !$row->{pid} || $row->{pid} != $pid;
        return $row;
    }
    return undef;
}

# _start_ticks($pid)
# One process's start token from the platform's token
# source read per process. On a platform with procfs the
# read is the collector's portable one - the procfs start
# ticks, whose values are the table's own start tokens
# there - and its undef stands as the source's verdict:
# a token unreadable on a platform that has one is an
# undecided lookup, never decided by a value from
# another space. Where the platform has no procfs - the
# seam's root itself absent, the macOS shape - the read
# routes through the native layer's per-pid read, which
# answers in the table's own token space on that
# platform (the sysctl start time at microsecond
# granularity), so a record the table wrote and a record
# this mode writes are judged in the one space. A
# coarser substitute is no substitute: a whole-second
# start string can never match the table's token for the
# same process, and judging by it would decide a standing
# worker another process and take its record over.
# Input: runner object and a process id.
# Output: the start token, or undef.
sub _start_ticks {
    my ( $self, $pid ) = @_;
    require Developer::Dashboard::CollectorRunner;
    my $ticks = Developer::Dashboard::CollectorRunner->_process_start_ticks_posix($pid);
    return $ticks if defined $ticks;
    return undef if -d $Developer::Dashboard::CollectorRunner::PROCFS_ROOT;
    return undef if !defined $pid || $pid !~ /\A[0-9]+\z/;
    my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
    return $row ? $row->{start_token} : undef;
}

# _start_state($pid)
# One process's state letter from the same per-process
# source the start ticks ride on - the procfs stat read's
# state field, taken through the collector's procfs root
# seam so the read stands where every other procfs read in
# the collector stands - so the degraded mode's identity
# judgement reads the state with the token: a process at
# state Z has ended and stands unreaped, and is not a
# standing instance whatever its token says, in this mode
# as in the table's. Where the seam's stat cannot be read
# (no procfs on the platform), the state falls back to the
# platform's own per-process state read, ps, whose first
# state letter is the table's one letter. An empty string
# only where neither read can answer, where the token
# comparison alone judges, as it did before the state rode
# along.
# Input: runner object and a process id.
# Output: the state letter, or an empty string.
sub _start_state {
    my ( $self, $pid ) = @_;
    return '' if !defined $pid || $pid !~ /\A[0-9]+\z/;
    require Developer::Dashboard::CollectorRunner;
    my $stat = Developer::Dashboard::CollectorRunner->_read_proc_file(
        "$Developer::Dashboard::CollectorRunner::PROCFS_ROOT/$pid/stat" );
    if ( defined $stat ) {
        my $rp = rindex( $stat, ')' );
        return '' if $rp < 0;
        my @fields = split /\s+/, substr( $stat, $rp + 2 );
        return $fields[0] || '';
    }
    return $self->_platform_state($pid);
}

# _platform_state($pid)
# One process's state letter from the platform's own
# per-process read, ps, for the platforms procfs does not
# reach: the first letter of the state ps reports, the
# same one letter the process table carries (Z for a
# zombie). An empty string where ps cannot answer - the
# process is gone, or ps itself failed.
# Input: runner object and a process id.
# Output: the state letter, or an empty string.
sub _platform_state {
    my ( $self, $pid ) = @_;
    return '' if !defined $pid || $pid !~ /\A[0-9]+\z/;
    local $?;
    my ( $state, undef, $exit_code ) = capture {
        system 'ps', '-o', 'state=', '-p', $pid;
        return $? >> 8;
    };
    return '' if defined $exit_code && $exit_code != 0;
    return '' if !defined $state;
    $state =~ s/\s+//g;
    return substr( $state, 0, 1 );
}

# _own_start_token($mode)
# This process's own start token under the claim's token
# mode, for the spawning marker: the marker names the
# spawner so a contender can judge whether the claim's
# owner still stands. Undef where the platform has no
# token source (the marker then names the pid alone), and
# undef as a capture failure where a source exists but
# this process's token cannot be read from it.
# Input: runner object and the token mode.
# Output: the token, or undef.
sub _own_start_token {
    my ( $self, $mode ) = @_;
    return undef if $mode eq 'none';
    return $self->_start_ticks($$) if $mode eq 'source';
    my $row = $self->_table_row($$);
    return $row ? $row->{start_token} : undef;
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

# _clear_instance_record()
# Clears the lock file's record, checked: the empty write
# must land, and where it cannot the file itself is removed
# - a missing file reads as no record, which is the cleared
# state. A clear left unchecked can leave a failed claim's
# marker standing to latch its own process's retry.
# Input: runner object.
# Output: true when no record stands afterwards.
sub _clear_instance_record {
    my ($self) = @_;
    return 1 if $self->_write_instance_record('');
    my $lock_path = $self->_instance_lock_path;
    return unlink($lock_path) ? 1 : 0;
}

# _remove_instance_record($path)
# Removes one instance-record path and reports failure while it
# still exists, so a caller never treats an unsuccessful unlink
# as a completed singleton cleanup.
# Input: runner object and the lock-record path.
# Output: true when the record is absent, false when it remains.
sub _remove_instance_record {
    my ( $self, $path ) = @_;
    return 1 if !-e $path;
    return 1 if unlink($path);
    return 1 if !-e $path;
    print STDERR "system menu instance record could not be cleared: $!\n";
    return 0;
}

# _take_arbiter_bounded()
# The takeover arbiter inside a bound, never a hang, and
# never a clear without it (issue 551, Ryan ruling): a held
# arbiter must not block a stop or a rollback behind the
# same holder for ever, but on expiry the caller clears
# nothing - a clear outside the arbiter could drop a
# successor record replaced between the read and the clear.
# The skip is loud, and the standing record is left for the
# next contender, which an own dead record never latches.
# An arbiter that cannot even be opened is the same skip,
# never a silent one, on every caller - rollback, stop
# and watcher alike, because the loudness stands here at
# the seat, not in any caller: the warning names the
# arbiter and the open failure, and the record is left
# byte-identical. A standing non-regular file - a
# directory, a fifo - is unopenable without trying, so a
# fifo can never hang the bounded road either.
# Input: runner object.
# Output: the locked arbiter handle, or undef.
sub _take_arbiter_bounded {
    my ($self) = @_;
    require Time::HiRes;
    my $arbiter_path = $self->_instance_arbiter_path;
    my $unopenable   = sub {
        my ($error) = @_;
        warn "system menu instance arbiter '$arbiter_path' "
          . "could not be opened ($error), so the instance "
          . "record was not cleared and is left standing "
          . "for the next contender\n";
        return undef;
    };
    return $unopenable->('not a regular file')
      if -e $arbiter_path && !-f $arbiter_path;
    my $arbiter_fh;
    if ( !open $arbiter_fh, '>>', $arbiter_path ) {
        my $error = "$!";
        return $unopenable->($error);
    }
    my $until  = Time::HiRes::time() + 2;
    my $locked = flock( $arbiter_fh, LOCK_EX | LOCK_NB );
    while ( !$locked && Time::HiRes::time() < $until ) {
        Time::HiRes::sleep(0.05);
        $locked = flock( $arbiter_fh, LOCK_EX | LOCK_NB );
    }
    if ( !$locked ) {
        close $arbiter_fh;
        warn "system menu instance arbiter is held by another "
          . "process, so the instance record was not cleared "
          . "and is left standing for the next contender\n";
        return undef;
    }
    return $arbiter_fh;
}

# _own_record_identity($record_pid, $record_token, $own_pid, $own_token)
# Whether a standing record is proven this start's own, by
# pid and token exactly: a successor at a recycled pid, a
# tokenless record, or no captured token clears nothing
# where tokens exist. Only the none-token platform, where
# no token can exist, keeps the pid match alone, or every
# clear would latch there.
# Input: runner object, the record's pid and token, and the
#        pid and captured token it must match.
# Output: true only on proven identity.
sub _own_record_identity {
    my ( $self, $record_pid, $record_token, $own_pid, $own_token ) = @_;
    return 0 if !$record_pid || !$own_pid || $record_pid != $own_pid;
    return 1 if $self->_token_mode eq 'none';
    return ( defined $own_token && defined $record_token && $record_token eq $own_token )
      ? 1 : 0;
}

# _own_spawning_marker($record_pid, $record_token)
# Whether a spawning marker is this process's own: its pid
# with the start token this process reads for itself, never
# the pid alone where tokens exist.
# Input: runner object and the marker's pid and token.
# Output: true only on proven identity.
sub _own_spawning_marker {
    my ( $self, $record_pid, $record_token ) = @_;
    return $self->_own_record_identity( $record_pid, $record_token, $$,
        $self->_own_start_token( $self->_token_mode ) );
}

# _clear_own_claim($worker_pid)
# Clears the instance record only when it still stands as
# this start's own claim - its spawning marker, or the
# completed record naming this start's worker - because a
# successor's claim may already have replaced it, and a
# successor's record is not this start's to clear on any
# unwind path. The read and the clear run under the
# takeover arbiter, as every claim decision does: a
# rollback running them unguarded races the very
# contenders the arbiter serializes, and a record replaced
# between the read and the clear would be cleared on a
# stale judgement. The shutdown that precedes a rollback
# clear stays outside this hold - it is bounded in
# seconds, where the arbiter is held for a read and a
# write. A claim whose arbiter cannot be taken is left
# standing rather than cleared unguarded: its own spawner
# judgement answers for it at the next contention.
# Input: runner object and this start's worker pid, or
#        undef when no worker was spawned.
# Output: nothing.
sub _clear_own_claim {
    my ( $self, $worker_pid ) = @_;
    my $lock_path = $self->_instance_lock_path;
    # Proven token only (issue 551 hostile seat 2): the pid
    # alone cleared a successor at the reaped worker's pid, a
    # tokenless record, or a marker carrying another token.
    # The worker's token stands captured at spawn and the
    # spawner's own is readable; what is not proven own is
    # left for the next contender. Bounded arbiter, loud on
    # expiry, nothing cleared without it.
    my $arbiter_fh = $self->_take_arbiter_bounded or return;
    my ( $record_pid, $record_token, $spawning ) = $self->_read_instance_record($lock_path);
    if ($record_pid) {
        my $own = $spawning
          ? $self->_own_spawning_marker( $record_pid, $record_token )
          : $self->_own_record_identity( $record_pid, $record_token,
              $worker_pid, $self->{menu_pid_token} );
        $self->_clear_instance_record if $own;
    }
    close $arbiter_fh;
    return;
}

# _publish_instance_record($record)
# Publishes a completed record over the lock path without
# putting the standing claim at risk from the write: the
# record is written to a temp file beside the lock and
# renamed over it, so a write that fails leaves the
# standing record - the claim's marker - exactly as it
# stood, where an in-place write would have truncated it
# first and left the lock empty behind a live claim.
# Input: runner object and the record text.
# Output: true when the record stands published.
sub _publish_instance_record {
    my ( $self, $record ) = @_;
    my $lock_path = $self->_instance_lock_path;
    my $tmp_path  = "$lock_path.completing-$$";
    open my $fh, '>', $tmp_path or return 0;
    if ( !print {$fh} $record ) {
        close $fh;
        unlink $tmp_path;
        return 0;
    }
    if ( !close $fh ) {
        unlink $tmp_path;
        return 0;
    }
    if ( !rename $tmp_path, $lock_path ) {
        unlink $tmp_path;
        return 0;
    }
    return 1;
}

# _worker_token($pid)
# The worker's start token as this start recorded it (issue
# 479): the snapshot stop stands behind where it names this
# pid, else the completed instance record where it still
# names this pid - the rollback roads run before the snapshot
# is taken, and the record the worker or the claim completed
# is the same evidence. A spawning marker names the spawner,
# never the worker, and a successor's record at another pid
# lends no token.
# Input: runner object and the worker pid.
# Output: the token, or undef.
sub _worker_token {
    my ( $self, $pid ) = @_;
    my $orphan = $self->{_orphan_identity};
    return $orphan->[1] if $orphan && $orphan->[0] == $pid;
    my $snapshot = $self->{_instance_record};
    return $snapshot->[1]
      if $snapshot && $snapshot->[0] == $pid && defined $snapshot->[1];
    my ( $record_pid, $record_token, $spawning ) =
      $self->_read_instance_record( $self->_instance_lock_path );
    return $record_token
      if !$spawning && $record_pid && $record_pid == $pid;
    return undef;
}

# _signal_worker($pid, $signal)
# Issue 479: the one worker send this runner makes, gated on the
# worker's identity at the moment of the signal. Existence
# proved nobody - process_running and process_exited both
# read whoever holds a reissued number, and this worker
# stands in the serving process, where another waiter or a
# SIGCHLD disposition can reap it - so the TERM and the KILL
# once went to a bare pid on a liveness probe. Now a WNOHANG
# waitpid answering zero proves the kernel still holds it as
# this process's own unreaped child, and that child takes
# the signal; a waitpid that collects it ends the matter,
# the worker already ended. Where the worker is not this
# process's child to wait on - a forked serving process
# stopping a worker its parent spawned - the token this
# start recorded judges it through the native
# validate-and-signal step, so a reissued number is refused
# at the send. No token and no unreaped child signals
# nobody. On Windows the spawn registry entry gates the
# native terminate, with its named limit: the native spawn
# closes its handle and the registry reopens the bare pid,
# so a number reissued inside that window, or an open that
# failed and left the entry unpinned, pins nobody - closing
# that is a native change, not this file's to make.
# Input: runner object, the worker pid and the signal name.
# Output: true where the signal was sent, false where
#         nobody was signalled.
sub _signal_worker {
    my ( $self, $pid, $signal ) = @_;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid <= 1 || $pid == $$;
    return 0 if $signal !~ /\A(?:TERM|KILL|STOP|CONT)\z/;
    if ( $^O eq 'MSWin32' ) {

        # No STOP on Windows, and no family census owed
        # there either (issue 521): refused, never mapped
        # onto a terminate.
        return 0 if $signal eq 'STOP' || $signal eq 'CONT';
        return 0 if !Developer::Dashboard::GoRoutine::is_spawn_child($pid);
        terminate_process( $pid, $signal );
        return 1;
    }
    local $?;
    require POSIX;

    # A worker standing as this process's own zombie has
    # already ended and births nothing: the signal is moot,
    # and collecting it here to learn that would erase the
    # very record the 521 census and the reap bound judge -
    # a teardown staged unconfirmable would turn unclosed
    # forever. Its parentage, and its recorded token where
    # one stands, prove it; the reap collects it in its turn.
    my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
    if ( $row && ( $row->{state} // '' ) eq 'Z' && ( $row->{ppid} // 0 ) == $$ ) {
        my $token = $self->_worker_token($pid);
        return 1
          if !defined $token
          || ( defined $row->{start_token} && $row->{start_token} eq $token );
        return 0;
    }
    my $waited = waitpid( $pid, POSIX::WNOHANG() );
    if ( $waited == 0 ) {
        return kill( POSIX::SIGSTOP(), $pid ) ? 1 : 0 if $signal eq 'STOP';
        return kill( POSIX::SIGCONT(), $pid ) ? 1 : 0 if $signal eq 'CONT';
        terminate_process( $pid, $signal );
        return 1;
    }
    return 0 if $waited == $pid;
    my $token = $self->_worker_token($pid);
    return 0 if !defined $token;
    my $result = eval {
        Developer::Dashboard::GoRoutine::validate_and_signal(
            $pid, $token,
            $signal eq 'TERM' ? POSIX::SIGTERM()
            : $signal eq 'STOP' ? POSIX::SIGSTOP()
            : $signal eq 'CONT' ? POSIX::SIGCONT()
            :                     POSIX::SIGKILL() );
    };
    return $result && $result->{signalled} ? 1 : 0;
}

# _signal_member($member, $signal)
# Issues 479 and 521 composed: the one family-member send,
# gated at the moment of the signal. The census token is
# re-judged against a fresh per-process read inside this
# seam, so a member whose token moved, whose identity
# cannot be read, or who has already ended takes no signal
# on its bare number - the STOP and the KILL 521 sent on a
# census read alone now stand behind the same proof at the
# send. The remaining window is the compare-to-send gap,
# the fallback window validate_and_signal names for the
# worker; members stand stopped across the KILL, which is
# what keeps it narrow. POSIX only: Windows owes no census.
# Input: runner object, the member hash and the signal name.
# Output: true where the signal was sent, false where
#         nobody was signalled.
sub _signal_member {
    my ( $self, $member, $signal ) = @_;
    return 0 if $^O eq 'MSWin32';
    return 0 if $signal !~ /\A(?:STOP|KILL)\z/;
    my $pid = $member->{pid};
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid <= 1 || $pid == $$;
    return 0 if $self->_member_identity($member) ne 'stands';
    if ( $signal eq 'STOP' ) {
        require POSIX;
        return kill( POSIX::SIGSTOP(), $pid ) ? 1 : 0;
    }
    terminate_process( $pid, 'KILL' );
    return 1;
}

# _shutdown_snapshot($pid)
# Issue 479: the TERM, with the family named first while
# the worker still stands live to name it. A worker that
# ends inside or just past the reap grace leaves its
# children reparented and unnamed, and a census over the
# zombie closes on the emptied chain beside a live helper
# - so the proven worker is stopped, its descendants read
# with their tokens, and only then sent TERM and continued
# so its handler runs. The snapshot is spent only where
# the worker has ended by the KILL step, or where a member
# it named still stands past a clean reap; a live worker
# earns the fresh close. Where no family stands, the why
# stands in its place, because the three are not one
# thing: Windows owes no census at all, a worker already
# ended at entry named nobody and its children reparented
# before this stop began, and an unseen family (absent
# table, a STOP never confirmed) is a live worker nobody
# could census. The last two confirm nothing on a reap
# alone. Its named limit, stated plainly and claimed as
# no proof: a child the worker forks unsupervised during
# the TERM grace, then dies over, stands in no snapshot;
# and a grandchild whose root died uncontained cannot be
# named from parentage alone, its chain already reparented
# away. Containment at the spend (see _close_named_family)
# names everything still chained to a member it can stop,
# and nothing beyond that.
# Input: runner object and the worker's process id.
# Output: a hash carrying the snapshot family, or undef
#         family with its why - windows, ended or unseen -
#         or false where a live number took no signal.
sub _shutdown_snapshot {
    my ( $self, $pid ) = @_;
    my $family;
    my $why = $^O eq 'MSWin32' ? 'windows' : 'unseen';
    if ( $^O ne 'MSWin32' && $self->_member_gone($pid) ) {
        $why = 'ended';
    }
    elsif ( $^O ne 'MSWin32'
        && $self->_signal_worker( $pid, 'STOP' )
        && $self->_stop_confirmed($pid) )
    {
        if ( $self->_member_gone($pid) ) {
            $why = 'ended';
        }
        else {
            $family = $self->_worker_descendants($pid);
            if ( $self->_member_gone($pid) ) {

                # Ended inside the table read itself: the
                # chain read may already stand emptied, so
                # the family is no snapshot at all.
                $family = undef;
                $why    = 'ended';
            }
        }
    }
    my $termed = $self->_signal_worker( $pid, 'TERM' );
    $self->_signal_worker( $pid, 'CONT' ) if $^O ne 'MSWin32';

    # A worker ended at entry takes no TERM where it stands
    # already collected, and that is this stop's verdict to
    # carry - unconfirmed, nobody named - never the clean
    # reap the unsignalled road below would read into it.
    return { family => undef, why => 'ended' }
      if !$termed && $why eq 'ended';
    return 0 if !$termed;
    return { family => $family, why => $family ? undef : $why };
}

# _shutdown_worker()
# Stops the spawned worker and removes its items file,
# without touching the claim's record or the arbiter: the
# half of stop a start's rollback can run whether or not
# the arbiter is in hand, where reacquiring it would wedge
# the start on its own lock. The shutdown is bounded: the
# worker is asked with TERM and given a five-second grace
# to be reaped, then sent KILL and given a bounded reap
# wait - a worker ignoring TERM must not wedge the start
# (and the arbiter it may hold) forever behind it. The
# worker's identity is retained until its exit stands
# confirmed: an unconfirmed shutdown leaves the pid on the
# runner, so a later stop retries the same worker - the
# state it leaves behind, a killed child standing
# unreaped, is exactly what the retry collects. Every send
# goes through _signal_worker (issue 479): a worker whose
# identity cannot be proven is never signalled on its bare
# number, and where that number still reads live the
# shutdown stands unconfirmed and named, never a clean stop
# over a stranger left standing or a worker left running.
# One contract split stands named: a start's rollback is
# not a standing worker's stop. A worker validation finds
# already ended inside its publish grace reports none
# standing and clears its claim, issue 436's dead route,
# and reading that reap unconfirmed here wedged every such
# start on a corpse and left its claim standing. The
# rollback therefore confirms on the worker's collection
# where no family could be named, with the limit stated:
# a helper that worker stood and died over inside the
# grace is unnamed there, exactly as a child forked
# unsupervised through a TERM grace is. A live rollback
# worker takes the whole snapshot and containment like any
# stop, and a standing worker's stop confirms nothing on
# a reap alone.
# Input: runner object and rollback for a start's unwind.
# Output: true when the worker stands confirmed gone -
#         collected inside the bound, or already gone -
#         false when its end could not be confirmed.
# _identity_state($pid, $token)
# Issue 551: one signal gate. A pid is signalled only when its
# captured start token still matches a fresh row ('stands'), or
# on the none-token platform where the spawn handle is the
# identity. No token, no row under a live pid: 'unproven', never
# signalled. A different token: 'moved', our process is gone.
sub _identity_state {
    my ( $self, $pid, $token ) = @_;
    return 'gone' if !$pid || !process_running($pid);
    return 'stands' if $self->_token_mode eq 'none';
    return 'unproven' if !defined $token || $token eq '';
    my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
    return 'unproven' if !$row || !defined $row->{start_token};
    return $row->{start_token} eq $token ? 'stands' : 'moved';
}
sub _shutdown_worker {
    my ( $self, %opts ) = @_;
    my $gone = 1;
    if ( my $pid = $self->{menu_pid} ) {
        my $identity = $self->_identity_state( $pid, $self->{menu_pid_token} );
        if ( $identity eq 'moved' ) {
            # Our worker is gone and the pid is a stranger's,
            # never signalled. A retained family is still ours
            # by token, though: success beside a standing
            # member is the 521 orphan again (proof 1282), so
            # the retained teardown below judges the members,
            # the root already collected. An unclosed family
            # stays unconfirmed, its members unnamed.
            return 0
              if $self->{_unconfirmed_teardown} && $self->{_unconfirmed_teardown}{pid} == $pid;
            if ( $self->{_closed_teardown}
                && $self->{_closed_teardown}{pid} == $pid )
            {
                $self->{_closed_teardown}{collected} = 1;
            }
            else {
                $self->{menu_pid} = $self->{menu_pid_token} = undef;
                $self->{_closed_teardown} = undef;
                if ( defined $self->{items_file} ) { unlink $self->{items_file}; $self->{items_file} = undef }
                return 1;
            }
        }
        return 0 if $identity eq 'unproven' && !_process_zombie($pid);
        if ( $self->{_unconfirmed_teardown}
            && $self->{_unconfirmed_teardown}{pid} == $pid )
        {
            # Issue 521: a teardown that could not close the
            # family stays unconfirmed on retry where the
            # worker has ended - its children stand
            # reparented and unnamed, so a later stop seeing
            # no worker has seen no family either. Issue 479:
            # the bare pid this latch used to carry could
            # judge none of that. It wedged a worker still
            # live and proven, whose family a fresh stop can
            # census whole, and it left members an earlier
            # census had named standing through every retry.
            # The record now carries the named family and
            # whether the worker was collected. A collected
            # worker is never judged by its number again
            # (Hugo L1: it may stand recycled). A worker
            # still live is proven by the STOP itself - the
            # one send that proves and holds it in the same
            # step - and a proven worker earns the real
            # shutdown again from the top, snapshot and all;
            # the snapshot TERMs and continues it, so the
            # STOP taken here leaves nothing held. A worker
            # dead or unproven re-judges the named members
            # by token, KILLs whoever still stands, reaps
            # what is this runner's to reap, and still
            # answers unconfirmed: the unnamed stay unnamed.
            my $record = $self->{_unconfirmed_teardown};
            if (   !$record->{collected}
                && !$self->_member_gone($pid)
                && $self->_signal_worker( $pid, 'STOP' ) )
            {
                $self->{_unconfirmed_teardown} = undef;
                $self->{_unconfirmed_pid}      = undef;
                return $self->_shutdown_worker;
            }
            for my $member ( @{ $record->{family} } ) {
                $self->_signal_member( $member, 'KILL' )
                  if $self->_member_identity($member) eq 'stands'
                  && !$self->_member_gone( $member->{pid} );
            }
            $record->{collected} = 1
              if !$record->{collected} && $self->_reap_within( $pid, 1 );
            return 0;
        }
        if ( $self->{_closed_teardown}
            && $self->{_closed_teardown}{pid} == $pid )
        {
            # Issue 521: the closed family's members stand
            # recorded, so the retry judges them by name - a
            # retry that saw only the dead worker would
            # confirm beside a member still standing.
            my @pids;
            my $readable = 1;
            for my $member ( @{ $self->{_closed_teardown}{family} } ) {
                my $identity = $self->_member_identity($member);
                $readable = 0 if $identity eq 'unreadable';
                next if $identity ne 'stands';
                push @pids, $member->{pid};
                $self->_signal_member( $member, 'KILL' )
                  if !$self->_member_gone( $member->{pid} );
            }
            # Hugo L1: a collected worker is done - its pid may
            # stand recycled by a stranger, so the retry never
            # signals or re-reaps it.
            my $reaped = $self->{_closed_teardown}{collected} ? 1 : 0;
            if ( !$reaped ) {
                $self->_signal_worker( $pid, 'KILL' );
                $reaped = $self->_reap_within( $pid, 5 );
                $self->{_closed_teardown}{collected} = 1 if $reaped;
            }
            my $family_gone = $self->_family_gone_within( \@pids, 5 );
            $gone = ( $readable && $reaped && $family_gone ) ? 1 : 0;
            $self->{_closed_teardown} = undef if $gone;
        }
        elsif ( my $snapshot = $self->_shutdown_snapshot($pid) ) {
            # _shutdown_snapshot sends the TERM itself, after
            # naming the family while the worker still stood
            # live to name it (see there); a false answer
            # means nobody was signalled.

            # Issue 479 wins the entry: only a worker proven
            # this runner's own at the TERM send earns the
            # 521 family census. An unproven live number is
            # never censused, stopped or killed, and falls
            # to the unconfirmed road below.
            my $reaped_in_grace = $self->_reap_within( $pid, 5 );
            if ( !$reaped_in_grace ) {
                # Issue 521: close the worker's family before
                # the KILL - worker stopped, members stopped
                # as found, census to quiet - while the
                # children still stand
                # named as its own. Killing the worker pid
                # alone orphaned a wedged helper - stopped,
                # so neither the stop op nor a stdin EOF could
                # move it - and reported the shutdown gone
                # beside it. The family dies with the worker,
                # and the confirmation judges the whole family,
                # so the claim and items file clear only on a
                # teardown that left nothing standing.
                # A worker still live earns the fresh close,
                # births through the grace and all. A worker
                # ended inside or just past the reap bound
                # can name nobody now, so the family named
                # before the TERM stands in its place - not
                # declared closed as read, which is what the
                # snapshot spend used to do beside whatever
                # those members had forked through the grace,
                # but contained member by member (see
                # _close_named_family). Where no snapshot
                # stood, the close answers unclosed over the
                # corpse, never closed.
                my ( $family, $state )
                  = $self->_member_gone($pid) && $snapshot->{family}
                  ? $self->_close_named_family( $snapshot->{family} )
                  : $self->_close_worker_family( $pid, $snapshot->{family} );
                $gone = $self->_finish_teardown( $pid, $family, $state, 0 );
            }
            elsif ( $snapshot->{family} ) {

                # The clean grace: the worker ended on its
                # TERM, and a member it left standing or
                # unreadable is not confirmed away by that
                # reap - a handler that exits without ending
                # its helper read exactly like a cooperative
                # one here. The named family takes the same
                # containment, with members already ended
                # accepted: ending its own helper is the
                # cooperative worker's whole contract, and
                # demanding a corpse stand for its STOP
                # would unconfirm every clean stop there is.
                # The worker itself stands collected and is
                # never signalled by its number again.
                my @left = grep {
                    my $identity = $self->_member_identity($_);
                    $identity eq 'stands' || $identity eq 'unreadable';
                } @{ $snapshot->{family} };
                if (@left) {
                    my ( $family, $state ) = $self->_close_named_family(
                        $snapshot->{family}, accept_ended => 1 );
                    $gone = $self->_finish_teardown( $pid, $family, $state, 1 );
                }
            }
            elsif ( ( $snapshot->{why} || '' ) ne 'windows'
                && !$opts{rollback} )
            {

                # No family was ever named: the worker had
                # already ended at entry, its children
                # reparented before this stop began, or no
                # census could see it live. Its reap confirms
                # the worker and nobody else, so the teardown
                # stands unconfirmed and recorded, never a
                # clean stop read off a collection. Windows
                # alone owes no census and confirms as it
                # always did.
                if ( $self->{_census_pid} && $self->{_census_pid} == $pid ) {
                    # The watcher censused this worker while it
                    # lived (551): its family was named, so the
                    # ended worker takes containment, not a
                    # permanent unconfirmed wedge.
                    my ( $family, $state ) = $self->_close_named_family(
                        $self->{_census_family} || [], accept_ended => 1 );
                    $gone = $self->_finish_teardown( $pid, $family, $state, 1 );
                }
                else {
                    $gone = 0;
                    $self->_record_unconfirmed( $pid, [], 1 );
                }
            }
        }
        else {

            # Nobody was signalled and the number stands
            # live and unproven (a worker ended at entry
            # carries its own verdict above), which confirms
            # nothing and is said out loud. The reap still
            # runs: a worker that ended between the snapshot
            # and here is this runner's to collect, though
            # its family stays as unnamed as it was.
            $gone = $self->_reap_within( $pid, 1 ) ? 1 : 0;
            warn "system menu worker pid $pid could not be proven "
              . "this runner's own worker, so it was left alone and "
              . "the shutdown stands unconfirmed\n"
              if !$gone;
        }
        $self->{menu_pid} = undef if $gone;
    }
    # The items file is removed on the confirmation, as
    # the pid clearing above is: an unconfirmed shutdown
    # leaves a worker that may still run and still reads
    # its items file on its poll, and the retry a later
    # stop makes must find the file standing to complete
    # the cleanup.
    if ( $gone && defined $self->{items_file} ) {
        unlink $self->{items_file};
        $self->{items_file} = undef;
    }
    return $gone;
}

# _record_unconfirmed($pid, $family, $collected)
# The unconfirmed teardown on record whole: the worker,
# the members a census named, and whether the worker
# stands collected, so a retry can judge each by what it
# is (see _shutdown_worker). The bare pid field rides
# along for any reader of the old shape; nothing in this
# file judges by it any more. What an unconfirmed record
# means for reuse stands exactly as it stood and is not
# changed silently here: menu_pid stays set, so this
# runner's start still dies already active and the claim
# and items file stay standing. Whether a runner whose
# worker is collected but whose family was never closed
# may start again, and what marker such a start would
# carry, is a ruling owed, not this file's to take.
# Input: runner object, worker pid, named family and the
#        collected flag.
# Output: true.
sub _record_unconfirmed {
    my ( $self, $pid, $family, $collected ) = @_;
    $self->{_unconfirmed_teardown} = {
        pid       => $pid,
        family    => $family,
        collected => $collected ? 1 : 0,
    };
    $self->{_unconfirmed_pid} = $pid;
    return 1;
}

# _finish_teardown($pid, $family, $state, $collected)
# The KILL step and the confirmation, one road for the
# fresh close and the contained snapshot alike: every
# standing member KILLd by its token, the worker KILLd
# and reaped where it does not already stand collected -
# a collected number may stand recycled and is never
# signalled again - and the whole family judged gone
# inside the bound. Only the unclosed family may hold
# members no census named, so only it takes the
# unconfirmed record; a closed family, and a quiet census
# whose only fault was an unreadable identity, stand
# recorded for the retry that judges them by name: a
# transient read failure must not wedge every later retry.
# Input: runner object, worker pid, family, its state and
#        whether the worker stands collected already.
# Output: true where the teardown stands confirmed gone.
sub _finish_teardown {
    my ( $self, $pid, $family, $state, $collected ) = @_;
    my @pids;
    my @members;
    my @standing;
    for my $member ( @{$family} ) {
        my $identity = $self->_member_identity($member);
        $state = 'retained'
          if $identity eq 'unreadable' && $state eq 'closed';
        push @members, $member
          if $identity eq 'stands' || $identity eq 'unreadable';
        if ( $identity eq 'stands' ) {
            push @pids,     $member->{pid};
            push @standing, $member;
        }
    }
    $self->_signal_member( $_, 'KILL' ) for @standing;
    my $reaped = $collected ? 1 : 0;
    if ( !$reaped ) {
        $self->_signal_worker( $pid, 'KILL' );
        $reaped = $self->_reap_within( $pid, 5 );
    }
    my $family_gone = $self->_family_gone_within( \@pids, 5 );
    my $gone = ( $state eq 'closed' && $reaped && $family_gone ) ? 1 : 0;
    $self->_record_unconfirmed( $pid, \@members, $reaped )
      if $state eq 'unclosed';
    $self->{_closed_teardown}
      = { pid => $pid, family => \@members, collected => $reaped ? 1 : 0 }
      if $state ne 'unclosed' && !$gone;
    return $gone;
}

# _worker_descendants($pid)
# Every process standing under the worker in one process
# table read, children and below, taken before the KILL
# step while the worker still names them as its own - after
# it dies they stand reparented and unnamed. This process
# and the worker itself never stand in the family. A table
# that cannot be read answers undef, never an empty family:
# unseen is not gone. Each member carries the start token
# the census read, so its identity can be judged again
# before any signal reaches it.
# Input: runner object and the worker's process id.
# Output: array reference of member hashes, or undef when
#         the table stands absent or unreadable.
sub _worker_descendants {
    my ( $self, $pid ) = @_;
    return $self->_named_descendants( [$pid] );
}

# _named_descendants(\@roots)
# The census above from several roots in one table read:
# everything still chained by parentage to any root,
# children and below. The roots themselves and this
# process never stand in the answer, and a table that
# cannot be read answers undef, never nobody.
# Input: runner object and the root process ids.
# Output: array reference of member hashes, or undef when
#         the table stands absent or unreadable.
sub _named_descendants {
    my ( $self, $roots ) = @_;
    my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
    return undef if !$table || $table->{table_absent};
    my %children;
    my %token;
    for my $row ( @{ $table->{rows} || [] } ) {
        next if !$row->{pid} || !$row->{ppid} || $row->{pid} == $row->{ppid};
        push @{ $children{ $row->{ppid} } }, $row->{pid};
        $token{ $row->{pid} } = $row->{start_token};
    }
    my @family;
    my %seen = ( $$ => 1, map { $_ => 1 } @{$roots} );
    my @queue = @{$roots};
    while (@queue) {
        my $parent = shift @queue;
        for my $child ( @{ $children{$parent} || [] } ) {
            next if $seen{$child}++;
            push @family, { pid => $child, start_token => $token{$child} };
            push @queue,  $child;
        }
    }
    return \@family;
}

# _member_identity($member)
# One censused member judged by its start token against a
# fresh per-process read, fail-closed. A pid whose token
# has moved is a recycled pid holding a foreign process,
# never the worker child, and drops out of the family. An
# identity that cannot be read - no token in the census, no
# row, no token in the row - is never signalled either, and
# leaves the family unclosed: unproven is not the child,
# and not gone.
# Input: runner object and the member hash.
# Output: stands, moved, unreadable or gone - a member that
#         has exited is ended, not unreadable forever.
sub _member_identity {
    my ( $self, $member ) = @_;
    return 'gone' if !process_running( $member->{pid} );
    return 'unreadable'
      if !defined $member->{start_token} || $member->{start_token} eq '';
    my $row = eval { Developer::Dashboard::GoRoutine::process_row( $member->{pid} ) };
    return 'unreadable' if !$row || !defined $row->{start_token};
    return $row->{start_token} eq $member->{start_token} ? 'stands' : 'moved';
}

# _close_worker_family($pid)
# The full issue 515 discipline around the census: the
# worker is stopped first, so it births nothing through
# the window; every member is stopped as it is found, so a
# forking child births nothing further either; and the
# census repeats, bounded, until a round finds nobody new
# - a fork already in flight when its parent stopped lands
# in a later round and is stopped there. One census with
# no STOP let a worker still spawning birth children all
# through the family KILL that no census ever named. The
# platform split: on Windows there is no process table by
# design and the helper stop is already bounded in the XS,
# so no census is owed and the worker reap confirms as it
# always did; on POSIX an absent table, or a census that
# runs out of rounds still finding members, leaves the
# family unclosed and the teardown unconfirmed - unseen
# and unclosed are never gone. Issue 479: the census is
# owed only while the worker itself stands proven and
# held stopped. The TERM can stand proven and the worker
# still end inside the reap grace, collected by another
# waiter, its number reissued children and all before
# this close runs; a member token then proves who a child
# is, never whose it is, so walking the bare pid would
# stop a foreign family for the caller to KILL. A refused
# or unconfirmed worker STOP, or a worker no longer
# standing, therefore admits nobody new - unclosed, with
# only members an earlier proven round already named -
# and the proof is made again before every census round,
# so a worker lost mid-census admits nobody further.
# Input: runner object and the worker's process id.
# Output: the family array reference and its state - closed,
#         retained (quiet, an identity unreadable) or
#         unclosed.
sub _close_worker_family {
    my ( $self, $pid, $snapshot ) = @_;
    # A pid the pre-TERM snapshot named under another token
    # has moved since: whoever holds it now is not the child
    # that stood there, and the fresh census must not launder
    # it back into the family under its new token.
    my %named = map { $_->{pid} => $_->{start_token} } @{ $snapshot || [] };
    return ( [], 'closed' ) if $^O eq 'MSWin32';
    require Time::HiRes;
    my $unclosed   = 0;
    my $unreadable = 0;
    my @family;
    my %seen;
    my $quiet = 0;
    for ( 1 .. 20 ) {

        # Issue 479: no census under a pid whose worker
        # proof was lost. The proven STOP, its confirmation
        # and the worker still standing are all owed before
        # the table is read - _stop_confirmed alone also
        # answers for a worker already gone, whose number
        # may stand reissued. A zombie worker is gone in
        # the same way, however intact its record: the
        # STOP is moot for an own zombie, a zombie counts
        # as a confirmed stop and kill 0 still answers for
        # it, yet its children reparented the moment it
        # ended, so the chain the census would walk stands
        # already emptied and two quiet rounds would close
        # the family beside a live helper nobody named. A
        # worker already ended can name nobody: unclosed,
        # with only members an earlier proven round named.
        return ( \@family, 'unclosed' )
          if !$self->_signal_worker( $pid, 'STOP' )
          || !$self->_stop_confirmed($pid)
          || $self->_member_gone($pid);
        my $found = $self->_worker_descendants($pid);
        return ( \@family, 'unclosed' ) if !defined $found;

        # The worker can end inside the table read itself -
        # stopped, so only an outside KILL ends it, but
        # that KILL empties the chain exactly the same, and
        # its number can stand reissued, children and all,
        # before the read returns: _member_gone passes a
        # live replacement, and each replacement token
        # proves who a child is, never whose it is. The
        # whole root proof therefore runs again after the
        # read - proven STOP, confirmation, still standing
        # - before anybody the table named is admitted or
        # signalled, and a root lost inside the read
        # discards the round whole, unclosed, with only
        # members an earlier proven round named.
        return ( \@family, 'unclosed' )
          if !$self->_signal_worker( $pid, 'STOP' )
          || !$self->_stop_confirmed($pid)
          || $self->_member_gone($pid);

        # The laundering guard, with its verdict kept. A pid
        # the snapshot named under another token has moved:
        # whoever holds it now takes no signal, and the
        # child that stood there ended uncontained, whatever
        # it forked first - unclosed, never a member quietly
        # dropped out of a family then reported closed. A
        # fresh read with no token at all judges nobody
        # either way: the member stands retained under the
        # token the snapshot bound, unreadable this round,
        # for the retry to judge by name.
        my @new;
        for my $member ( @{$found} ) {
            next if $seen{ $member->{pid} }++;
            if (   exists $named{ $member->{pid} }
                && defined $named{ $member->{pid} }
                && ( !defined $member->{start_token}
                    || $member->{start_token} ne $named{ $member->{pid} } ) )
            {
                if ( defined $member->{start_token} ) {
                    $unclosed = 1;
                }
                else {
                    $unreadable = 1;
                    push @family,
                      { pid         => $member->{pid},
                        start_token => $named{ $member->{pid} } };
                }
                next;
            }
            push @new, $member;
        }
        if ( !@new ) {
            # Two quiet rounds, never one: a fork in flight
            # when its parent stopped can land after a single
            # quiet read, and the second round is where it is
            # named.
            return ( \@family,
                $unclosed ? 'unclosed' : $unreadable ? 'retained' : 'closed' )
              if ++$quiet >= 2;
            Time::HiRes::sleep(0.05);
            next;
        }
        $quiet = 0;
        for my $member (@new) {
            my $identity = $self->_member_identity($member);
            if ( $identity eq 'unreadable' ) {
                $unreadable = 1;
                push @family, $member;
                next;
            }
            if ( $identity eq 'gone' || $identity eq 'moved' ) {

                # Ended, or ended and reissued, before its
                # STOP: the new holder takes no signal, and
                # the member itself died uncontained - it may
                # have forked outside the tree first - so the
                # family stands unclosed either way, never
                # closed over a member dropped in silence.
                $unclosed = 1;
                next;
            }
            next if $identity ne 'stands';
            $unclosed = 1 if !$self->_signal_member( $member, 'STOP' );
            $unclosed = 1 if !$self->_stop_confirmed( $member->{pid} );
            push @family, $member;
        }
        Time::HiRes::sleep(0.05);
    }
    return ( \@family, 'unclosed' );
}

# _close_named_family(\@roots, %opts)
# Issue 479: containment for a family named before the
# TERM, spent where the worker can name nobody now. The
# snapshot as read was never a closed family: its members
# ran unsupervised through the whole grace, free to fork
# children no snapshot named, and declaring it closed
# confirmed the teardown beside them. Each standing root
# is therefore stopped by its token and the stop
# confirmed, the census walks parentage from the stopped
# roots in one table read a round, members found are
# stopped as found, and the rounds repeat, bounded, to
# two quiet - the fresh close's discipline, rooted at the
# named members instead of the worker. A root gone or
# moved before its STOP died uncontained and leaves the
# family unclosed, its number never signalled; the clean
# grace alone accepts an ended root, ending its own helper
# being the cooperative worker's contract, and even there
# a root still standing is contained in full. An
# unreadable root is signalled by nobody and walked by
# nobody - its chain could be a stranger's - and stands
# retained for the retry. A stopped root lost mid-census
# empties its chain exactly as a lost worker does:
# unclosed, nobody further admitted under it.
# The honest limits, named and claimed as no proof: a
# child the worker forked unsupervised during the grace
# and then died over stands in no snapshot and under no
# root here; a grandchild whose root died uncontained
# cannot be named from parentage alone; and a zombie
# intermediate member has already reparented its children
# away, so it judges as ended - unclosed past the bound,
# accepted only on the clean road - while the fresh close
# still reads a zombie helper under a live worker as gone,
# its own children the same unnamed limit.
# Input: runner object, the named member hashes and
#        accept_ended for the clean grace.
# Output: the family array reference and its state -
#         closed, retained or unclosed.
sub _close_named_family {
    my ( $self, $roots, %opts ) = @_;
    return ( [], 'closed' ) if $^O eq 'MSWin32';
    require Time::HiRes;
    my $unclosed   = 0;
    my $unreadable = 0;
    my @family;
    my @held;
    my %seen;
    my $admit = sub {
        my ( $member, $root ) = @_;
        my $identity = $self->_member_identity($member);
        $identity = 'gone'
          if $identity eq 'stands' && $self->_member_gone( $member->{pid} );
        if ( $identity eq 'unreadable' ) {
            $unreadable = 1;
            push @family, $member;
            return;
        }
        if ( $identity ne 'stands' ) {
            $unclosed = 1 if !( $root && $opts{accept_ended} );
            return;
        }
        push @family, $member;
        if (   $self->_signal_member( $member, 'STOP' )
            && $self->_stop_confirmed( $member->{pid} )
            && !$self->_member_gone( $member->{pid} ) )
        {
            push @held, $member;
        }
        else {
            $unclosed = 1;
        }
        return;
    };
    for my $root ( @{$roots} ) {
        next if $seen{ $root->{pid} }++;
        $admit->( $root, 1 );
    }
    my $state = sub {
        $unclosed ? 'unclosed' : $unreadable ? 'retained' : 'closed';
    };
    return ( \@family, $state->() ) if !@held;
    my $quiet = 0;
    for ( 1 .. 20 ) {
        my @standing;
        for my $member (@held) {
            if ( $self->_member_identity($member) eq 'stands'
                && !$self->_member_gone( $member->{pid} ) )
            {
                push @standing, $member;
            }
            else {
                $unclosed = 1;
            }
        }
        @held = @standing;
        return ( \@family, 'unclosed' ) if !@held;
        my $found = $self->_named_descendants( [ map { $_->{pid} } @held ] );
        return ( \@family, 'unclosed' ) if !defined $found;

        # A held root can end inside the table read and its
        # number stand reissued, children and all, before
        # the read returns: proving it before the read says
        # nothing about the table's chain, and a replacement
        # token proves who a child is, never whose it is.
        # Every held root is therefore proven again after
        # the read, by its token at a STOP send, confirmed
        # and still standing, before anybody the table named
        # is admitted or signalled; one root lost inside the
        # read discards the round whole - conservative where
        # siblings stood, because the table cannot say which
        # chains it read before the loss - unclosed, with
        # only members an earlier proven round named.
        for my $member (@held) {
            return ( \@family, 'unclosed' )
              if !$self->_signal_member( $member, 'STOP' )
              || !$self->_stop_confirmed( $member->{pid} )
              || $self->_member_gone( $member->{pid} );
        }
        my @new = grep { !$seen{ $_->{pid} }++ } @{$found};
        if ( !@new ) {
            return ( \@family, $state->() ) if ++$quiet >= 2;
            Time::HiRes::sleep(0.05);
            next;
        }
        $quiet = 0;
        $admit->( $_, 0 ) for @new;
        Time::HiRes::sleep(0.05);
    }
    return ( \@family, 'unclosed' );
}

# _stop_confirmed($pid)
# A STOP judged by the process state, never by the signal's
# delivery alone: stopped, zombie or gone inside a short
# bound confirms it; a member still running past the bound
# leaves the family unclosed, because a running member can
# still birth children no census has named.
# Input: runner object and the member's process id.
# Output: true when the stop stands confirmed.
sub _stop_confirmed {
    my ( $self, $pid ) = @_;
    require Time::HiRes;
    for ( 1 .. 25 ) {
        return 1 if !process_running($pid);
        my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
        return 1
          if $row && ( ( $row->{state} // '' ) eq 'T'
            || ( $row->{state} // '' ) eq 'Z' );
        Time::HiRes::sleep(0.02);
    }
    return 0;
}

# _family_gone_within($family, $seconds)
# Polls the censused family, up to the bound, until no
# member stands running. An empty family stands gone at
# once, so a worker with no children confirms exactly as
# it did before the census existed.
# Input: runner object, the family array reference and the
#        bound in seconds.
# Output: true when the whole family stands gone inside
#         the bound.
sub _family_gone_within {
    my ( $self, $family, $seconds ) = @_;
    require Time::HiRes;
    my $tries = int( $seconds / 0.05 );
    for ( 1 .. $tries ) {
        return 1 if !grep { !$self->_member_gone($_) } @{$family};
        Time::HiRes::sleep(0.05);
    }
    return ( !grep { !$self->_member_gone($_) } @{$family} ) ? 1 : 0;
}

# _member_gone($pid)
# One family member judged ended: no longer running, or
# standing as a zombie - a zombie helper has already ended
# and only its record waits on a parent that may never reap
# it, so running forever is the one thing it is not.
# Input: runner object and the member's process id.
# Output: true when the member stands ended.
sub _member_gone {
    my ( $self, $pid ) = @_;
    return 1 if !process_running($pid);
    my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
    return ( $row && ( $row->{state} // '' ) eq 'Z' ) ? 1 : 0;
}

# _spawned_child_exited($pid)
# The direct child-exit check on a worker this process
# spawned: the platform's completion state for its own
# child, which stands readable when every table route has
# failed. The publication judgements consult it when the
# identity lookup cannot decide - an exited publisher is
# decided on this evidence, never accepted on an
# unreadable table, and a live child is untouched by it.
# Input: runner object and the worker's process id.
# Output: true when the spawned child stands exited.
sub _spawned_child_exited {
    my ( $self, $pid ) = @_;
    my $exited = eval { Developer::Dashboard::GoRoutine::process_exited($pid) };
    return $exited ? 1 : 0;
}

# _reap_within($pid, $seconds)
# Polls for a spawned child to complete, up to the bound,
# and collects it when it has: the platform's completion
# check reports the child ended, and the wait then
# collects it without blocking. A child already gone from
# the process table also counts as collected.
# Input: runner object, the child's process id and the
#        bound in seconds.
# Output: true when the child stands collected inside
#         the bound.
sub _reap_within {
    my ( $self, $pid, $seconds ) = @_;
    require Time::HiRes;
    my $tries = int( $seconds / 0.05 );
    for ( 1 .. $tries ) {
        return 1 if $self->_collect_if_exited($pid);
        Time::HiRes::sleep(0.05);
    }
    return $self->_collect_if_exited($pid) ? 1 : 0;
}

# _collect_if_exited($pid)
# Collects one spawned child when it has already exited:
# the completion check speaks first, and the wait that
# follows it cannot block on a child already ended. A
# child no longer in the process table at all is already
# collected in every way that matters here.
# Input: runner object and the child's process id.
# Output: true when the child stands collected.
sub _collect_if_exited {
    my ( $self, $pid ) = @_;
    my $exited = eval { Developer::Dashboard::GoRoutine::process_exited($pid) };
    if ($exited) {
        wait_process($pid);
        return 1;
    }
    return !process_running($pid) ? 1 : 0;
}

# _stop_spawned_child($self, $pid)
# Ends one watcher child returned directly by _spawn_watcher
# when its process identity note cannot be read. The parent
# relationship proves this exact child before its pid can be
# reused; completion is checked before signalling, then TERM
# and bounded KILL/reap keep an unreadable identity from
# trapping monitor recovery or allowing a duplicate watcher.
# Input: runner object and the pid returned by the spawn call.
# Output: true when the owned child was collected, false when
#         its end could not be confirmed.
sub _stop_spawned_child {
    my ( $self, $pid ) = @_;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid <= 1 || $pid == $$;
    my $exited = eval { Developer::Dashboard::GoRoutine::process_exited($pid) };
    if ($exited) {
        my $reaped = eval { wait_process($pid); 1 };
        return $reaped ? 1 : 0;
    }
    my $term_ok = eval { terminate_process( $pid, 'TERM' ); 1 };
    warn "system menu replacement watcher TERM failed: $@" if !$term_ok;
    return 1 if $self->_bounded_reap($pid);
    my $kill_ok = eval { terminate_process( $pid, 'KILL' ); 1 };
    warn "system menu replacement watcher KILL failed: $@" if !$kill_ok;
    return $self->_bounded_reap($pid) ? 1 : 0;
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
    my $gone = $self->_shutdown_worker;
    if ( !$gone ) {
        # The worker's end could not be confirmed inside the
        # shutdown bound: the claim is not this stop's to
        # clear - a worker that may still stand keeps its
        # record - and the stop reports the failure rather
        # than a clean shutdown that did not happen.
        return;
    }
    # The claim's record is cleared under the arbiter, and only
    # when it still names this runner's own start exactly -
    # the completed record naming its worker with the token
    # this start left in it, or its spawning marker - because
    # a takeover may already have replaced the claim with a
    # new holder's, whose record is not this stop's to clear,
    # and a successor's record can stand at the same pid with
    # a token of its own. Where the platform carries no
    # tokens the record is pid-only, and the check is the
    # pid match against the record this start left together
    # with that record's generation, which a successor's
    # identical text cannot reproduce. A record judged not
    # this start's own is no failure; an arbiter that cannot
    # be taken is, below.
    my $arbiter_taken = 1;
    eval {
        my $lock_path = $self->_instance_lock_path;
        # Bounded, loud, nothing cleared without the arbiter:
        # an unbounded flock here hung service stop for ever
        # behind a holder (issue 551). Bounded is not clean,
        # though: the worker ended, but its claim could not
        # even be judged, so the shutdown stands unconfirmed
        # over the service result, never a silent success
        # beside a standing record.
        my $arbiter_fh = $self->_take_arbiter_bounded;
        if ( !$arbiter_fh ) { $arbiter_taken = 0; die "arbiter held\n" }
        my ( $record_pid, $record_token, $spawning ) = $self->_read_instance_record($lock_path);
        my $snapshot = $self->{_instance_record};
        my $generation = $self->_record_generation($lock_path);
        # The match is the pid against the record this start
        # left, with the token compared where tokens exist:
        # where a token stands on either side both must carry
        # it and agree, and where neither side carries one -
        # the none-token platform's pid-only record - the pid
        # match alone is the whole identity the platform has,
        # and demanding a defined token there would leave
        # every such record standing past its stop. The
        # pid-only match is checked against the record's
        # generation, though: a successor whose worker
        # received this worker's reaped pid leaves a record
        # of identical text, and only the generation tells
        # its record from the one this start left. An
        # unknown generation fails closed on both sides -
        # a snapshot that could not read one, or a standing
        # record that cannot be read now, leaves the record
        # standing for the next contender to judge, never
        # cleared on the pid match alone.
        my $mine = $record_pid
          && ( ( !$spawning && $record_pid == $pid
                 && $snapshot
                 && ( ( !defined $snapshot->[1] && !defined $record_token
                        && defined $snapshot->[2]
                        && _same_record_generation( $generation, $snapshot->[2] ) )
                      || ( defined $snapshot->[1] && defined $record_token
                           && $record_token eq $snapshot->[1] ) ) )
               || ( $spawning
                    && $self->_own_spawning_marker( $record_pid, $record_token ) ) );
        $self->_clear_instance_record if $mine;
        close $arbiter_fh;
    };
    return $arbiter_taken ? 1 : undef;
}

# The spawned menu watcher (issue 551, Michael 17 Dec 2026).
# t/246 forbids direct Perl fork and the product Perl on the
# Mac is threadless, so the watch is a process spawned through
# GoRoutine spawn: no fork, no threads. The watcher owns the
# worker from the first spawn, restarts it on bounded backoff,
# ends it when the service dies, and the service restores a
# killed watcher under a new one from a monitor process, so
# restoration needs no serving pump.

package Developer::Dashboard::SystemMenu::Runner::SnapshotStore;
sub new { my ( $class, $rows ) = @_; return bless { rows => $rows }, $class }
sub list_indicators { return @{ $_[0]->{rows} } }

package Developer::Dashboard::SystemMenu::Runner;

# _watch_state_write($path, $text) / _watch_state_read($path)
# One small state file each way between service and watcher,
# written whole by rename so a reader never reads a torn line.
sub _watch_state_write {
    my ( $path, $text ) = @_;
    open my $fh, '>', "$path.tmp-$$" or return 0;
    my $ok = print {$fh} $text;
    $ok = close($fh) && $ok;
    $ok = $ok && rename( "$path.tmp-$$", $path );
    unlink "$path.tmp-$$" if !$ok;
    return $ok ? 1 : 0;
}
sub _watch_state_read {
    my ($path) = @_;
    return '' if !-f $path;
    open my $fh, '<', $path or return '';
    local $/;
    my $text = <$fh>;
    close $fh;
    return defined $text ? $text : '';
}

# _note_pid($file, $pid, $captured_token) / _noted_pid($file)
# A pid noted with its start token, the 436 shape: a reaped
# watcher's pid can recycle, and an innocent process must
# never read as the watcher or take its TERM. Startup may
# supply the token it already captured with the child pid,
# avoiding a second fallible lookup; other callers capture
# the token here. A note whose token no longer matches the
# process row names nobody. POSIX notes require a readable
# start token: a bare live pid cannot distinguish the child
# from a recycled, unrelated process and must not block
# monitor recovery after the child exits. Windows has no
# process-token source and retains its pid-only note format.
sub _note_pid {
    my ( $file, $pid, $token ) = @_;
    if ( @_ < 3 ) {
        my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
        $token = $row ? ( $row->{start_token} || '' ) : '';
    }
    return 0 if $^O ne 'MSWin32' && ( !defined $token || $token eq '' );
    return _watch_state_write( $file, "$pid $token\n" );
}
sub _noted_pid {
    my ($file) = @_;
    my $note = _watch_state_read($file);
    return if !defined $note || $note !~ /\A([0-9]+)(?: ([^\s]+))?/;
    my ( $pid, $token ) = ( $1 + 0, $2 );
    return if !defined $token || $token eq '';
    my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
    return if !$row || ( $row->{start_token} || '' ) ne $token;
    return $pid;
}

# _end_own_orphan($self, $worker_file, $retain_items)
# Ends the worker a dead watcher left, read from the run's own
# worker file. A watcher killed inside its start, after the
# worker entered and before it could note the pid, leaves the
# file saying starting: the instance record then names that
# worker, and it is ours exactly because our watcher was the
# one starting - a yielded watcher notes none, never starting
# standing. When shutdown is unconfirmed, the optional flag
# keeps its items file even after the worker has been ended.
# Input: runner object, worker-state path, and optional true
#        flag to retain the items file after confirmed cleanup.
# Output: true when the named worker and family have ended,
#         false when ownership or cleanup remains unconfirmed.
# _note_unreadable($file): a live noted pid whose token is
# absent or whose row cannot be read. Such identity is
# unproven: defer restoration, never signal it or duplicate it.
sub _note_unreadable {
    my ($file) = @_;
    my $note = _watch_state_read($file);
    my ( $pid, $token ) = defined $note ? $note =~ /\A([0-9]+)(?: ([^\s]*))?/ : ();
    return 0 if !defined $pid;
    $pid += 0;
    # The watcher owns this child. Completion is decisive even
    # when an old bare note has no start token: a zombie child
    # cannot be a live stranger, and waiting for process_running
    # to turn false would trap recovery before the parent reaps it.
    my $exited = eval { Developer::Dashboard::GoRoutine::process_exited($pid) };
    return 0 if $exited;
    return 0 if !process_running($pid);
    return 1 if !defined $token || $token eq '';
    my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
    return ( !$row || !defined $row->{start_token} ) ? 1 : 0;
}
sub _end_own_orphan {
    my ( $self, $file, $retain_items ) = @_;
    my $items = _watch_state_read( $file . '.items' ); chomp $items;
    require Time::HiRes;
    my $pid = _noted_pid($file);
    if ( !$pid && _watch_state_read($file) =~ /\A([0-9]+)(?: ([^\s]*))?/ ) {
        my ( $noted, $token ) = ( $1 + 0, $2 );
        if ( $noted != $$ && process_running($noted) ) {
            return 0 if !defined $token || $token eq '';
            my $row;
            my $read_ok = eval {
                $row = Developer::Dashboard::GoRoutine::process_row($noted);
                1;
            };
            if ( !$read_ok || !$row || !defined $row->{start_token} ) {
                my $error = $@ || "process row was unavailable\n";
                warn "system menu worker identity could not be confirmed: $error";
                return 0;
            }
            # A readable mismatch proves pid reuse. Do not signal
            # the stranger; continue to token-check the saved family.
            $pid = undef if $row->{start_token} ne $token;
        }
    }
    # Recheck between note and any signal (551): identity that
    # moved after the note names nobody, STOP included.
    $pid = undef if $pid && ( _noted_pid($file) || 0 ) != $pid;
    my @saved = map { /^([0-9]+) (.*)$/ ? { pid => $1, start_token => ( $2 eq '' ? undef : $2 ) } : () }
      split /\n/, _watch_state_read( $file . '.family' );
    @saved = grep { $_->{pid} != $$ && $self->_member_identity($_) eq 'stands' } @saved;
    my $kill_stands = sub {
        my @now = grep { $self->_member_identity($_) eq 'stands' } @_;
        $self->_signal_member( $_, 'KILL' ) for @now;
        return [ map { $_->{pid} } @now ];
    };
    my $finish_named_family = sub {
        my @roots = grep { !$self->_member_gone( $_->{pid} ) } @_;
        return 1 if !@roots;
        my ( $named, $family_state ) = $self->_close_named_family( \@roots );
        return 0 if $family_state ne 'closed';
        my $killed = $kill_stands->( @{$named}, @roots );
        return $self->_family_gone_within( $killed, 5 ) ? 1 : 0;
    };
    if ( !$pid || $pid == $$ || !process_running($pid) ) {
        my $killed = $kill_stands->(@saved);
        return 0 if @{$killed} && !$self->_family_gone_within( $killed, 5 );
        unlink $items if $items && !$retain_items;
        return 1;
    }
    # 551: the family verdict is never discarded. An unclosed
    # or retained family is retried while the proven worker
    # still stands, and refused (0, items retained) rather
    # than killing the worker beside a helper no census named;
    # the callers' loops retry a refusal. A worker already gone
    # can name nobody and its death is not ours to refuse.
    # The note's token is the orphan's proven identity: the
    # census STOP must not fail for want of an instance record.
    local $self->{_orphan_identity} =
      _watch_state_read($file) =~ /\A([0-9]+) ([^\s]+)/ && $1 == $pid
      ? [ $pid, $2 ] : undef;
    my ( $family, $state );
    for ( 1 .. 10 ) {
        ( $family, $state ) = $self->_close_worker_family($pid);
        last if $state eq 'closed' || $self->_member_gone($pid)
          || ( _noted_pid($file) || 0 ) != $pid;
        Time::HiRes::sleep(0.1);
    }
    return 0
      if $state ne 'closed'
      && !$self->_member_gone($pid)
      && ( _noted_pid($file) || 0 ) == $pid;
    if ( ( _noted_pid($file) || 0 ) != $pid ) {
        return 0 if !$finish_named_family->( @{$family}, @saved );
        unlink $items if $items && !$retain_items;
        return 1;
    }
    if ( !$self->_signal_worker( $pid, 'TERM' ) ) {
        return 0
          if ( ( _noted_pid($file) || 0 ) == $pid && process_running($pid) );
        # The worker may end after its family was named but
        # before TERM. Its captured family remains our cleanup
        # responsibility even though the worker itself is gone.
        return 0 if !$finish_named_family->( @{$family}, @saved );
        unlink $items if $items && !$retain_items;
        return 1;
    }
    my $until = Time::HiRes::time() + 3;
    Time::HiRes::sleep(0.05)
      while process_running($pid) && Time::HiRes::time() < $until;
    # Every KILL rejudged after the wait, family and worker alike.
    my $killed = $kill_stands->( @{$family}, @saved );
    if ( ( _noted_pid($file) || 0 ) == $pid
        && !$self->_signal_worker( $pid, 'KILL' ) )
    {
        return 0 if process_running($pid);
    }
    return 0 if @{$killed} && !$self->_family_gone_within( $killed, 5 );
    my $gone = Time::HiRes::time() + 3;
    Time::HiRes::sleep(0.05)
      while process_running($pid) && Time::HiRes::time() < $gone;
    return 0 if !$self->_member_gone($pid);
    unlink $items if $items && !$retain_items;
    return 1;
}

# _spawn_watcher(\%watch)
# Spawns one watcher process over the run's state file.
# Output: the watcher process id.
sub _spawn_watcher {
    my ( $self, $watch ) = @_;
    my @inc = map { "-I$_" } grep { !ref && length } @INC;
    return spawn(
        [ $^X, @inc,
          '-e', '$SIG{TERM} = "IGNORE"; $SIG{INT} = "IGNORE"; '
            . 'require Developer::Dashboard::SystemMenu::Runner; '
            . 'Developer::Dashboard::SystemMenu::Runner->watcher_main($ARGV[0])',
          $watch->{state} ],
        {},
    );
}

# _start_watched()
# Stands the spawned watcher for one run_with service, POSIX
# only, and waits its first verdict: a failure is named loudly
# by the watcher and the service serves without the menu, the
# watcher retrying; a yield keeps its watcher for the
# takeover. A monitor sibling restores a killed watcher.
# Output: (watch state, worker pid, attempted); a service
#         identity lookup error is reported and returned as an
#         attempted menu failure so the service can continue.
sub _start_watched {
    my ($self) = @_;
    return if $^O eq 'MSWin32';
    require File::Temp;
    require Time::HiRes;
    my $dir = eval { File::Temp::tempdir( 'd2-menu-watch-XXXXXX', TMPDIR => 1, CLEANUP => 0 ) };
    if ( !$dir ) {
        print STDERR "system menu could not start and the dashboard serves without it: $@";
        return ( undef, undef, 1 );
    }
    my $watch = {
        dir     => $dir,
        state   => File::Spec->catfile( $dir, 'state.json' ),
        verdict => File::Spec->catfile( $dir, 'verdict' ),
        worker  => File::Spec->catfile( $dir, 'worker' ),
        watcher => File::Spec->catfile( $dir, 'watcher' ),
        stopping_file => File::Spec->catfile( $dir, 'stopping' ),
        shutdown => File::Spec->catfile( $dir, 'shutdown' ),
        pid     => undef,
        stopping => 0,
    };
    my @indicators = eval { $self->{store}->list_indicators };
    if ( my $error = $@ ) {
        print STDERR
          "system menu could not start and the dashboard serves without it: $error";
        rmdir $dir;
        return ( undef, undef, 1 );
    }
    my $items = eval {
        Developer::Dashboard::SystemMenu->items_for_platform(
            config => $self->{config}, indicators => \@indicators,
            platform => $self->{platform} );
    };
    if ( my $error = $@ ) {
        print STDERR "system menu could not start and the dashboard serves without it: $error";
        rmdir $dir;
        return ( undef, undef, 1 );
    }
    if ( $items && !@{$items} ) { rmdir $dir; return ( undef, undef, 1 ) }
    my $service_row;
    my $service_row_read = eval {
        $service_row = Developer::Dashboard::GoRoutine::process_row($$);
        1;
    };
    if ( !$service_row_read ) {
        my $error = $@ || "process row was unavailable\n";
        print STDERR
          "system menu could not start: service identity lookup failed; "
          . "the dashboard serves without it: $error";
        rmdir $dir;
        return ( undef, undef, 1 );
    }
    if ( $self->_token_mode ne 'none'
        && ( !$service_row || !defined $service_row->{start_token}
          || $service_row->{start_token} eq '' ) )
    {
        print STDERR "system menu could not start: service identity could not be confirmed\n";
        rmdir $dir;
        return ( undef, undef, 1 );
    }
    my $snapshot = {
        config         => $self->{config},
        platform       => $self->{platform},
        worker_command => $self->{worker_command},
        indicators     => \@indicators,
        service        => $$,
        service_token  => $service_row ? $service_row->{start_token} : undef,
        verdict        => $watch->{verdict},
        worker         => $watch->{worker},
        watcher        => $watch->{watcher},
        stopping_file  => $watch->{stopping_file},
        shutdown       => $watch->{shutdown},
        state          => $watch->{state},
    };
    my $encoded = eval { json_encode_with_options( $snapshot, utf8 => 1 ) };
    if ( !defined $encoded ) {
        print STDERR "system menu could not start and the dashboard serves without it: $@";
        rmdir $dir;
        return ( undef, undef, 1 );
    }
    if ( !_watch_state_write( $watch->{state}, $encoded ) ) {
        print STDERR "system menu could not start and the dashboard serves without it: state write failed\n";
        rmdir $dir;
        return ( undef, undef, 1 );
    }
    $watch->{pid} = eval { $self->_spawn_watcher($watch) };
    $watch->{pid_token} = ( eval { Developer::Dashboard::GoRoutine::process_row( $watch->{pid} ) } || {} )->{start_token} if $watch->{pid};
    if ( !$watch->{pid} ) {
        print STDERR "system menu watcher could not start: $@";
        unlink $watch->{state};
        rmdir $dir;
        return ( undef, undef, 1 );
    }
    if ( !_note_pid( $watch->{watcher}, $watch->{pid}, $watch->{pid_token} ) ) {
        print STDERR "system menu watcher identity note could not be written; "
          . "the dashboard serves without the menu\n";
        my $stopped = $self->_stop_watcher($watch);
        return $stopped ? ( undef, undef, 1 ) : ( $watch, undef, 1 );
    }
    $watch->{monitor} = eval {
        my @inc = map { "-I$_" } grep { !ref && length } @INC;
        spawn( [ $^X, @inc, '-MDeveloper::Dashboard::SystemMenu::Runner',
                 '-e', 'Developer::Dashboard::SystemMenu::Runner->monitor_main($ARGV[0])',
                 $watch->{state} ], {} );
    };
    $watch->{monitor_token} = ( eval { Developer::Dashboard::GoRoutine::process_row( $watch->{monitor} ) } || {} )->{start_token} if $watch->{monitor};
    print STDERR "system menu monitor could not start: $@" if !$watch->{monitor};
    my $until = Time::HiRes::time() + 7;
    my $line;
    while ( Time::HiRes::time() < $until ) {
        $line = _watch_state_read( $watch->{verdict} );
        last if defined $line && length $line;
        Time::HiRes::sleep(0.05);
    }
    if ( !defined $line || !length $line ) {
        # No verdict is a menu failure, never silence (issue
        # 551): under load a lock failure can outlast the
        # bound before the watcher names it, and the service
        # served with nothing said. The watcher keeps
        # retrying; serving never waits on it.
        print STDERR "system menu watcher gave no verdict within 7 seconds; "
          . "the dashboard serves without the menu while the watcher retries\n";
    }
    my $started;
    if ( defined $line && $line =~ /\Astarted\t([0-9]+)\t([^\n]*)/ ) {
        $started = $1 + 0;
        $self->{menu_pid}   = $started;
        $self->{items_file} = $2;
    }
    return ( $watch, $started, 1 );
}

# _stopping_requested(\%state)
# The one stopping predicate (issue 551): the stop's file.
# A stop that cannot prove a watcher writes it and returns
# without a TERM, so every loop and wait in watcher and
# monitor must ask this, never a local copy of the check.
sub _stopping_requested {
    my ($state) = @_;
    return $state->{stopping_file} && -e $state->{stopping_file} ? 1 : 0;
}

# _backoff_after_stability($backoff, $stable_since, $now)
# Resets retry delay only after the last published watcher has stood for a minute.
# Input: current delay in seconds, watcher publication time or undef, and current time.
# Output: the current delay, or one second after a full minute of stability.
sub _backoff_after_stability {
    my ( $backoff, $stable_since, $now ) = @_;
    my $next = defined($stable_since) && $now - $stable_since >= 60 ? 1 : $backoff;
    return ( $next, undef );
}

# monitor_main($state_path)
# The monitor process (issue 551 hostile read): restoration
# cannot live in a service SIGCHLD handler, because the real
# serving callback is Starman and Net::Server installs its
# own reaper inside it. A sibling monitor polls the watcher
# instead: a watcher dead under a live service is named
# loudly, its orphan ended, a new watcher spawned over the
# same state. If the replacement identity note cannot be
# published, the monitor confirms that child ended before
# retrying with capped exponential backoff; the foreground
# service continues. The monitor ends with the service or stop.
sub monitor_main {
    my ( $class, $state_path ) = @_;
    require Time::HiRes;
    my $state = eval { JSON::XS->new->utf8->decode( _watch_state_read($state_path) ) };
    if ( !$state ) { print STDERR "system menu watch state is gone; the system menu is lost\n"; exit 2 }
    my $self  = $class->new(
        config => $state->{config}, platform => $state->{platform},
        worker_command => $state->{worker_command},
        store => Developer::Dashboard::SystemMenu::Runner::SnapshotStore->new( $state->{indicators} ),
    );
    # A stop may arrive while a replacement is being spawned.
    # Let the monitor publish that replacement's identity note
    # before it exits, so the service can stop the actual child.
    my $monitor_stopping = 0;
    $SIG{TERM} = sub { $monitor_stopping = 1 };
    my $ending = sub {
        return $monitor_stopping || !_service_alive( $state->{service}, $state->{service_token} )
          || _stopping_requested($state);
    };
    my $backoff = 1;
    my $stable_since = Time::HiRes::time();
    while ( !$ending->() ) {
        my $pid = _noted_pid( $state->{watcher} );
        if ( !$pid && _note_unreadable( $state->{watcher} ) ) {
            # unreadable is not dead: no duplicate watcher
            Time::HiRes::sleep(0.1); next;
        }
        if ( !$pid && _watch_state_read( $state->{watcher} ) =~ /\A([0-9]+)/ ) {
            my $noted_pid = $1 + 0;
            my $exited = eval { Developer::Dashboard::GoRoutine::process_exited($noted_pid) };
            if ($exited) {
                my $collected = eval { $self->_collect_if_exited($noted_pid) };
                if ( !$collected ) {
                    my $error = $@ || "child collection did not confirm completion\n";
                    print STDERR "system menu exited watcher $noted_pid could not be collected: $error";
                    Time::HiRes::sleep(0.1);
                    next;
                }
            }
        }
        if ( ( !$pid && -e $state->{watcher} )
            || ( $pid && ( !process_running($pid)
                || eval { Developer::Dashboard::GoRoutine::process_exited($pid) }
                || _process_zombie($pid) ) ) )
        {
            ( $backoff, $stable_since ) =
              _backoff_after_stability( $backoff, $stable_since, Time::HiRes::time() );
            eval { wait_process($pid) } if $pid;
            print STDERR
              "system menu watcher " . ( $pid || "gone" ) . " ended under the live service; "
              . "restoring the menu under a new watcher\n";
            if ( !( $self->_end_own_orphan( $state->{worker} ) // 1 ) ) {
                # Refusal: unreadable worker standing, never a duplicate.
                my $until = Time::HiRes::time() + $backoff;
                Time::HiRes::sleep(0.05)
                  while Time::HiRes::time() < $until && !_stopping_requested($state);
                next;
            }
            unlink $1 if _watch_state_read( $state->{verdict} ) =~ /started\t[0-9]+\t([^\n]+)/;
            unlink $state->{verdict};
            if ( $state->{shutdown}
                && !_watch_state_write( $state->{shutdown}, "pending\n" ) )
            {
                print STDERR
                  "system menu shutdown verdict could not be invalidated; replacement is deferred\n";
                my $until = Time::HiRes::time() + $backoff;
                Time::HiRes::sleep(0.05)
                  while Time::HiRes::time() < $until && !_stopping_requested($state);
                next;
            }
            last if $ending->();
            my $new = eval { $self->_spawn_watcher( { state => $state_path } ) };
            if ( !$new ) {
                print STDERR "system menu watcher could not be restored: $@";
                my $until = Time::HiRes::time() + $backoff;
                Time::HiRes::sleep(0.05)
                  while Time::HiRes::time() < $until && !$ending->();
                $backoff = $backoff * 2 > 30 ? 30 : $backoff * 2;
                next;
            }
            if ( !_note_pid( $state->{watcher}, $new ) ) {
                print STDERR "system menu replacement watcher identity note could not be written; "
                  . "restoration is deferred\n";
                my $row = eval { Developer::Dashboard::GoRoutine::process_row($new) };
                print STDERR "system menu replacement watcher identity lookup failed: $@"
                  if $@;
                my $member = { pid => $new, start_token => $row ? $row->{start_token} : undef };
                my $identity = $self->_member_identity($member);
                if ( $identity eq 'unreadable' && $self->_stop_spawned_child($new) ) {
                    $identity = 'gone';
                }
                if ( $identity eq 'stands' ) {
                    $self->_signal_member( $member, 'TERM' );
                    $self->_bounded_reap($new);
                }
                $identity = $self->_member_identity($member);
                if ( $identity eq 'stands' ) {
                    $self->_signal_member( $member, 'KILL' );
                    $self->_bounded_reap($new);
                }
                $identity = $self->_member_identity($member);
                while ( !$ending->() && ( $identity eq 'stands' || $identity eq 'unreadable' ) ) {
                    if ( $identity eq 'stands' ) {
                        $self->_signal_member( $member, 'KILL' );
                        $self->_bounded_reap($new);
                    }
                    else {
                        print STDERR
                          "system menu replacement watcher identity remains unconfirmed; "
                          . "no second watcher will start until cleanup is confirmed\n";
                        $identity = 'gone' if $self->_stop_spawned_child($new);
                    }
                    Time::HiRes::sleep(0.1);
                    $identity = $self->_member_identity($member);
                }
                last if $ending->();
                my $until = Time::HiRes::time() + $backoff;
                Time::HiRes::sleep(0.05)
                  while Time::HiRes::time() < $until && !$ending->();
                $backoff = $backoff * 2 > 30 ? 30 : $backoff * 2;
                next;
            }
            $stable_since = Time::HiRes::time();
            last if $ending->();
            Time::HiRes::sleep($backoff);
            $backoff = $backoff * 2 > 30 ? 30 : $backoff * 2;
        }
        Time::HiRes::sleep(0.1);
    }
    _cleanup_watch_dir_after_service_death($state)
      if !_service_alive( $state->{service}, $state->{service_token} )
      && !_stopping_requested($state);
    exit 0;
}

# _process_zombie($pid) / _service_alive($pid, $captured_token)
# A zombie row is a dead process its parent never reaped,
# whatever kill 0 says.
# Input: process id and the optional start token captured by
#        the watcher or monitor.
# Output: true while identity is alive or unconfirmed, false
#         when the process ended or its token changed.
sub _process_zombie {
    my ($pid) = @_;
    my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
    return $row && ( $row->{state} || '' ) =~ /\AZ/ ? 1 : 0;
}
sub _service_alive {
    my ( $pid, $captured_token ) = @_;
    return 0 if !process_running($pid) || _process_zombie($pid);
    return 1 if !defined $captured_token || $captured_token eq '';
    my $row;
    my $row_read = eval {
        $row = Developer::Dashboard::GoRoutine::process_row($pid);
        1;
    };
    if ( !$row_read ) {
        my $error = $@ || "process row was unavailable\n";
        warn "system menu service identity lookup failed; treating it as alive: $error";
        return 1;
    }
    return 1 if !$row || !defined $row->{start_token};
    return $row->{start_token} eq $captured_token ? 1 : 0;
}

# _cleanup_watch_dir_after_service_death($state)
# Removes a private watch directory only after the dashboard
# service is gone, its watcher has ended, and that watcher
# published a successful worker shutdown. An unproven or
# standing watcher, or an unconfirmed shutdown, keeps its
# files available for safe recovery and diagnosis.
# Input: the decoded watch-state hash.
# Output: true when confirmed cleanup completed, false when
#         ownership or shutdown could not be confirmed.
sub _cleanup_watch_dir_after_service_death {
    my ($state) = @_;
    my $watcher_file = $state->{watcher};
    my $until = Time::HiRes::time() + 45;
    while ( Time::HiRes::time() < $until ) {
        my $pid = _noted_pid($watcher_file);
        if ( !$pid ) {
            last if !_note_unreadable($watcher_file);
        }
        elsif ( !process_running($pid)
            || eval { Developer::Dashboard::GoRoutine::process_exited($pid) }
            || _process_zombie($pid) )
        {
            last;
        }
        Time::HiRes::sleep(0.1);
    }
    my $pid = _noted_pid($watcher_file);
    return 0 if $pid && process_running($pid)
      && !eval { Developer::Dashboard::GoRoutine::process_exited($pid) }
      && !_process_zombie($pid);
    return 0 if !$pid && _note_unreadable($watcher_file);
    my $shutdown = _watch_state_read( $state->{shutdown} );
    return 0 if !defined $shutdown || $shutdown !~ /\A0\s*\z/;
    my @files = map { $state->{$_} }
      qw(state verdict worker watcher stopping_file shutdown);
    push @files, $state->{worker} . '.family', $state->{worker} . '.items';
    for my $path ( grep { defined $_ && -e $_ } @files ) {
        next if unlink $path;
        warn "system menu watch cleanup could not remove '$path': $!\n";
        return 0;
    }
    my $dir = dirname( $state->{state} );
    return 1 if rmdir $dir;
    warn "system menu watch cleanup could not remove '$dir': $!\n";
    return 0;
}

# watcher_main($state_path)
# The watcher process's whole life: the first start and its
# verdict, then a worker that dies named loudly and restarted
# with growing, bounded backoff - one second, doubling to a
# thirty second cap, reset only by a worker that stood a
# minute. A yield or a failure is waited out on the same
# backoff. TERM from the service, or the service itself gone,
# stops the current worker through the runner's own stop; the
# exit code is the shutdown verdict.
sub watcher_main {
    my ( $class, $state_path ) = @_;
    require Time::HiRes;
    my $state = eval { JSON::XS->new->utf8->decode( _watch_state_read($state_path) ) };
    if ( !$state ) { print STDERR "system menu watch state is gone; the system menu is lost\n"; exit 2 }
    my $stopping = 0;
    $SIG{TERM} = sub { $stopping = 1 };
    $SIG{INT}  = sub { $stopping = 1 };
    unlink $state->{shutdown} if $state->{shutdown};
    if ( _stopping_requested($state) || !_service_alive( $state->{service}, $state->{service_token} ) ) {
        _watch_state_write( $state->{verdict}, "none\n" ) if $state->{verdict};
        _watch_state_write( $state->{shutdown}, "0\n" ) if $state->{shutdown};
        exit 0;
    }
    my $self  = $class->new(
        config         => $state->{config},
        platform       => $state->{platform},
        worker_command => $state->{worker_command},
        store          => Developer::Dashboard::SystemMenu::Runner::SnapshotStore->new(
            $state->{indicators} ),
    );
    $self->{_watch_worker_file} = $state->{worker};
    my $service_gone = sub { !_service_alive( $state->{service}, $state->{service_token} ) };
    # One ending judgement for every loop and wait below:
    # signal, stopping file, or service gone.
    my $ending = sub { $stopping || _stopping_requested($state) || $service_gone->() };
    my $note_worker = sub {
            $self->{menu_pid}
          ? _note_pid( $state->{worker}, $self->{menu_pid} )
          : _watch_state_write( $state->{worker}, "\n" );
    };
    my $named_early = sub {
        return if !$self->{_worker_ended_early};
        $self->{_worker_ended_early} = 0;
        print STDERR
          "system menu worker ended during startup; "
          . "restarting it with bounded backoff\n";
    };
    # A restored watcher ends its predecessor's orphaned
    # worker first, read from the run's own worker file, never
    # the instance record: a standing record may be another
    # service's menu, this file only ever names our own.
    while ( !( $self->_end_own_orphan( $state->{worker} ) // 1 ) ) {
        # Refusal: never start a duplicate beside the unreadable worker.
        _watch_state_write( $state->{verdict}, "none\n" );
        if ( $ending->() ) {
            # Bounded even when no TERM can be proven: the
            # unreadable worker and its note stand, unconfirmed.
            _watch_state_write( $state->{shutdown}, "2\n" ) if $state->{shutdown};
            exit 2;
        }
        Time::HiRes::sleep(0.2);
    }
    unlink $1 if _watch_state_read( $state->{verdict} ) =~ /started\t[0-9]+\t([^\n]+)/;
    if ( !_watch_state_write( $state->{worker}, "starting\n" ) ) {
        print STDERR "system menu watcher could not publish its worker ownership note; no worker was started\n";
        _watch_state_write( $state->{verdict}, "none\n" ) if $state->{verdict};
        _watch_state_write( $state->{shutdown}, "0\n" ) if $state->{shutdown};
        exit 0;
    }
    my $started = eval { $self->start };
    if ( my $error = $@ ) {
        print STDERR
          "system menu could not start and the dashboard serves without it: $error";
    }
    $named_early->() if !$started;
    $note_worker->();
    _watch_state_write( $state->{verdict},
        $started ? "started\t$started\t$self->{items_file}\n" : "none\n" );
    my $wait = sub {
        my ($seconds) = @_;
        my $until = Time::HiRes::time() + $seconds;
        my $announced = 0;
        while ( !$ending->() && Time::HiRes::time() < $until ) {
            Time::HiRes::sleep(0.05);
            if ( !$announced && $seconds >= 1 ) {
                _watch_state_write( $state->{verdict}, "backoff-active\t$until\n" );
                $announced = 1;
            }
        }
    };
    my $backoff = 1;
    my $known_family = [];
    my $since   = Time::HiRes::time();
    while ( !$ending->() ) {
        my $pid = $self->{menu_pid};
        if ( $pid && process_running($pid) && !$self->_spawned_child_exited($pid) ) {
            $backoff = 1 if Time::HiRes::time() - $since >= 60;
            my $census = eval { $self->_worker_descendants($pid) };
            if ($census) { $self->{_census_pid} = $pid; $self->{_census_family} = $census }
            if ( $census && @{$census} ) {
                $known_family = $census;
                _watch_state_write( $state->{worker} . '.family',
                    join( '', map { "$_->{pid} " . ( $_->{start_token} // '' ) . "\n" } @{$census} ) );
            }
            $wait->(0.2);
            next;
        }
        if ($pid) {
            print STDERR
              "system menu worker $pid ended under the live service; "
              . "restarting it with bounded backoff\n";
            my $stopped = eval { $self->stop };
            my @left = map { $_->{pid} }
              grep { $self->_member_identity($_) eq 'stands' } @{$known_family};
            terminate_process( $_, 'KILL' ) for @left;
            $self->_family_gone_within( \@left, 5 ) if @left;
            $known_family = [];
            if ( !$stopped && $self->{menu_pid} ) {
                print STDERR
                  "system menu worker $pid shutdown could not be "
                  . "confirmed; holding the claim and retrying\n";
                $wait->($backoff);
                $backoff = $backoff * 2 > 30 ? 30 : $backoff * 2;
                next;
            }
            $self->{_instance_record} = undef;
            $note_worker->();
        }
        $wait->($backoff);
        $backoff = $backoff * 2 > 30 ? 30 : $backoff * 2;
        last if $ending->();
        _watch_state_write( $state->{worker}, "starting\n" );
        my $restarted = eval { $self->start };
        if ( my $error = $@ ) {
            print STDERR "system menu restart failed: $error";
        }
        $named_early->() if !$restarted;
        $note_worker->();
        _watch_state_write( $state->{verdict},
            $restarted ? "started\t$restarted\t$self->{items_file}\n" : "none\n" );
        $since = Time::HiRes::time() if $restarted;
    }
    my $had_worker = $self->{menu_pid} ? 1 : 0;
    my $stopped    = eval { $self->stop };
    my @final = map { $_->{pid} }
      grep {
          my $identity = $self->_member_identity($_);
          $identity eq 'stands' || $identity eq 'unreadable';
      } @{$known_family};
    terminate_process( $_->{pid}, 'KILL' )
      for grep { $self->_member_identity($_) eq 'stands' } @{$known_family};
    my $family_gone = @final ? $self->_family_gone_within( \@final, 5 ) : 1;
    my $code = ( $had_worker && !$stopped ) || !$family_gone ? 2 : 0;
    _watch_state_write( $state->{shutdown}, "$code\n" ) if $state->{shutdown};
    exit $code;
}

# _stop_watcher(\%watch)
# Ends one run's watcher and reads its shutdown verdict: TERM
# asks the watcher to stop the current worker through the
# runner's own stop, and its exit code says whether that
# confirmed. Restoration stands down first, so the stop never
# respawns what it ends. The caller's $? is the caller's.
# Output: true when the worker shutdown confirmed.
# A bare wait on a live own child has no bound (551): poll
# completion briefly, collect only the exited, leave the
# living (unproven or standing) unsignalled and unwaited.
# _bounded_reap($self, $pid)
# Polls an owned child for completion and collects it before returning success.
# Input: runner object and process id of one directly spawned child.
# Output: true when the child is collected, false when the bound expires.
sub _bounded_reap {
    my ( $self, $pid ) = @_;
    return 0 if !$pid;
    require Time::HiRes;
    my $until = Time::HiRes::time() + 2;
    while (1) {
        return 1 if eval { $self->_collect_if_exited($pid) };
        return 0 if Time::HiRes::time() >= $until;
        Time::HiRes::sleep(0.05);
    }
}

sub _stop_watcher {
    my ( $self, $watch ) = @_;
    local $?;
    require Time::HiRes;
    $watch->{stopping} = 1;
    _watch_state_write( $watch->{stopping_file}, "stopping\n" );
    my $monitor_proven = sub {
        $watch->{monitor}
          && $self->_identity_state( $watch->{monitor}, $watch->{monitor_token} ) eq 'stands';
    };
    kill 'TERM', $watch->{monitor} if $monitor_proven->();
    my $pid;
    my ($own_worker) = _watch_state_read( $watch->{worker} ) =~ /\A([0-9]+)/;
    # Hugo L1 (551): a bare pid never clears the instance
    # record. A successor whose worker or spawner received
    # the recycled pid leaves a record pid-equal with a
    # token of its own, and unlinking it drops the singleton
    # claim and admits a duplicate menu. The clear stands
    # under the takeover arbiter and only on identity: the
    # completed record must carry the noted worker's pid
    # and token exactly, a spawning marker this run's
    # watcher's. A tokenless or moved note clears nothing,
    # and what is not proven own is left for the next
    # contender to judge - an own dead record never latches
    # it. Only the none-token platform, where no token can
    # exist, keeps the pid match alone.
    my $record_clear_failed = 0;
    my $clear_record = sub {
        my ($note) = @_;
        my ( $worker, $worker_token ) =
          defined $note ? $note =~ /\A([0-9]+)(?: ([^\s]+))?/ : ();
        my ($watcher_token) = _watch_state_read( $watch->{watcher} ) =~ /\A[0-9]+ ([^\s]+)/;
        my $same = sub {
            my ( $record_pid, $record_token, $own_pid, $own_token ) = @_;
            return 0 if !$own_pid || $record_pid != $own_pid;
            return 1 if $self->_token_mode eq 'none';
            return defined $own_token && defined $record_token && $record_token eq $own_token;
        };
        my $arbiter_fh;
        my $clear_ok = eval {
            $arbiter_fh = $self->_take_arbiter_bounded;
            die "arbiter unavailable\n" if !$arbiter_fh;
            my ( $record, $record_token, $spawning ) =
              $self->_read_instance_record( $self->_instance_lock_path );
            if ( $record
              && ( $spawning
                ? $same->( $record, $record_token, $watch->{pid}, $watch->{pid_token} )
                  || $same->( $record, $record_token, $pid, $watcher_token )
                : $same->( $record, $record_token, $worker, $worker_token ) ) ) {
                my $path = $self->_instance_lock_path;
                if ( !$self->_remove_instance_record($path) ) {
                    $record_clear_failed = 1;
                }
            }
            close $arbiter_fh or die "close arbiter failed: $!\n";
            1;
        };
        if ( !$clear_ok ) {
            my $error = $@ || "unknown record-clear failure\n";
            $record_clear_failed = 1;
            print STDERR "system menu instance record clear failed: $error";
            close $arbiter_fh if $arbiter_fh;
        }
    };
    if ( $monitor_proven->() ) {
        my $until = Time::HiRes::time() + 3;
        Time::HiRes::sleep(0.05)
          while process_running( $watch->{monitor} )
          && !_process_zombie( $watch->{monitor} )
          && Time::HiRes::time() < $until;
        kill 'KILL', $watch->{monitor}
          if $monitor_proven->() && !_process_zombie( $watch->{monitor} );
        $self->_bounded_reap( $watch->{monitor} );
    }
    # Read only after the monitor has finished publishing its final
    # replacement identity; otherwise a concurrent spawn can escape stop.
    $pid = _noted_pid( $watch->{watcher} );
    # Identity decides, never the raw note (issue 551): a
    # note that proves nobody - absent, bare, or a token
    # matching no row - cannot hide the original watcher
    # this service captured at spawn. The captured token
    # matching the live row is proof; anything else is not.
    $pid = $watch->{pid}
      if !$pid && $watch->{pid}
      && $self->_identity_state( $watch->{pid}, $watch->{pid_token} ) eq 'stands';
    return 0 if !$pid && _note_unreadable( $watch->{watcher} );
    my $orphan_refused = 0;
    my $verdict;
    my $shutdown_confirmed = sub {
        my $final = _watch_state_read( $watch->{shutdown} );
        return 0 if !defined $final || $final !~ /\A([0-9]+)\n?\z/;
        return $1 == 0 ? 1 : 0;
    };
    if ( !$pid ) {
        # A token mismatch names nobody: never the bare pid.
        my $note4 = _watch_state_read( $watch->{worker} );
        if ( !$shutdown_confirmed->() ) {
            # A dead watcher cannot publish a verdict after death.
            # End only the worker whose own note proves identity,
            # but retain items and record for diagnosis or retry.
            $orphan_refused = !( $self->_end_own_orphan( $watch->{worker}, 1 ) // 1 );
            $verdict = 2;
        }
        else {
            $orphan_refused = !( $self->_end_own_orphan( $watch->{worker} ) // 1 );
            if ( !$orphan_refused && defined $note4 && $note4 =~ /\A([0-9]+)/ ) {
                $clear_record->($note4);
            }
            $verdict = $orphan_refused ? 2 : 0;
        }
    }
    my $identity_still = sub {
        if ( $watch->{pid} && $pid == $watch->{pid} && $watch->{pid_token} ) {
            my $r = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
            return $r && ( $r->{start_token} || '' ) eq $watch->{pid_token};
        }
        my $again = _noted_pid( $watch->{watcher} );
        return $again && $again == $pid;
    };
    if ( $pid && !$identity_still->() ) {
        $verdict = 2;
        my $watcher_gone = !process_running($pid);
        if ( !$watcher_gone ) {
            my $exited = Developer::Dashboard::GoRoutine::process_exited($pid);
            $watcher_gone = $exited || _process_zombie($pid);
        }
        if ($watcher_gone) {
            $orphan_refused = !( $self->_end_own_orphan( $watch->{worker}, 1 ) // 1 );
        }
    }
    if ($pid && !defined $verdict) {
        kill 'TERM', $pid;
        my $until = Time::HiRes::time() + 40;
        while ( Time::HiRes::time() < $until ) {
            # No verdict road skips orphan cleanup: a dead
            # watcher below ends its worker first, then its
            # shutdown code is judged.
            my $row = eval { Developer::Dashboard::GoRoutine::process_row($pid) };
            if ( $row && ( $row->{state} || '' ) =~ /\AT/ ) {
                if ( !$identity_still->() ) { $verdict = 2; last }
                # A stopped watcher cannot take its TERM.
                kill 'KILL', $pid;
            }
            if ( !process_running($pid) || _process_zombie($pid) ) {
                # A watcher dead at the stop never leaves its
                # worker an orphan behind a success verdict.
                my $final = _watch_state_read( $watch->{shutdown} );
                if ( !defined $final || $final !~ /\A([0-9]+)\n?\z/ || $1 != 0 ) {
                    $orphan_refused = !( $self->_end_own_orphan( $watch->{worker}, 1 ) // 1 );
                    $verdict = 2;
                    last;
                }
                my $note2 = _watch_state_read( $watch->{worker} );
                $orphan_refused = !( $self->_end_own_orphan( $watch->{worker} ) // 1 );
                if ( !$orphan_refused && defined $note2 && $note2 =~ /\A([0-9]+)/ ) {
                    $clear_record->($note2);
                }
                $verdict = $orphan_refused ? 2 : 0;
                last;
            }
            Time::HiRes::sleep(0.05);
        }
        if ( !defined $verdict ) {
            kill 'KILL', $pid if $identity_still->();
            my $final = _watch_state_read( $watch->{shutdown} );
            if ( !defined $final || $final !~ /\A([0-9]+)\n?\z/ || $1 != 0 ) {
                $orphan_refused = !( $self->_end_own_orphan( $watch->{worker}, 1 ) // 1 );
                $verdict = 2;
            }
            else {
                my $note3 = _watch_state_read( $watch->{worker} );
                $orphan_refused = !( $self->_end_own_orphan( $watch->{worker} ) // 1 );
                if ( !$orphan_refused && defined $note3 && $note3 =~ /\A([0-9]+)/ ) {
                    $clear_record->($note3);
                }
                $verdict = $orphan_refused ? 2 : 0;
            }
        }
        $self->_bounded_reap($pid);
    }
    if ( $monitor_proven->() ) {
        # Never an unbounded wait: a stopped monitor cannot
        # take its TERM, so the bound ends in a KILL.
        my $until = Time::HiRes::time() + 3;
        Time::HiRes::sleep(0.05)
          while process_running( $watch->{monitor} )
          && !_process_zombie( $watch->{monitor} )
          && Time::HiRes::time() < $until;
        kill 'KILL', $watch->{monitor}
          if $monitor_proven->() && !_process_zombie( $watch->{monitor} );
        $self->_bounded_reap( $watch->{monitor} );
    }
    # Bounded is not success (issue 551): an own process still
    # standing at the end refuses, stopping file retained so
    # nothing restores behind it. A proven original watcher
    # beside its replacement is stopped for real; an unproven
    # one is never signalled. A monitor gets a bounded grace
    # to end on the stopping file itself before refusal.
    my $live = sub { $_[0] && process_running( $_[0] ) && !_process_zombie( $_[0] ) };
    my $standing_refused = 0;
    if ( $watch->{pid} && ( !$pid || $watch->{pid} != $pid )
        && $live->( $watch->{pid} ) ) {
        my $state = $self->_identity_state( $watch->{pid}, $watch->{pid_token} );
        if ( $state eq 'stands' ) {
            kill 'TERM', $watch->{pid};
            my $until = Time::HiRes::time() + 5;
            Time::HiRes::sleep(0.05)
              while $live->( $watch->{pid} ) && Time::HiRes::time() < $until;
            kill 'KILL', $watch->{pid}
              if $live->( $watch->{pid} )
              && $self->_identity_state( $watch->{pid}, $watch->{pid_token} ) eq 'stands';
        }
        $standing_refused = 1
          if $state ne 'moved' && $live->( $watch->{pid} );
    }
    $self->_bounded_reap( $watch->{pid} )
      if $watch->{pid} && ( !$pid || $watch->{pid} != $pid );
    if ( $live->( $watch->{monitor} ) ) {
        my $state = $self->_identity_state( $watch->{monitor}, $watch->{monitor_token} );
        if ( $state ne 'moved' && $state ne 'gone' ) {
            my $until = Time::HiRes::time() + 3;
            Time::HiRes::sleep(0.05)
              while $live->( $watch->{monitor} ) && Time::HiRes::time() < $until;
            $standing_refused = 1 if $live->( $watch->{monitor} );
        }
    }
    if ( $pid && $live->($pid) ) {
        my ($tok) = _watch_state_read( $watch->{watcher} ) =~ /\A[0-9]+ ([^\s]+)/;
        $tok = $watch->{pid_token} if !$tok && $watch->{pid} && $watch->{pid} == $pid;
        $standing_refused = 1
          if $self->_identity_state( $pid, $tok ) ne 'moved';
    }
    if ( $own_worker && $live->($own_worker) ) {
        my ($wtok) = _watch_state_read( $watch->{worker} ) =~ /\A[0-9]+ ([^\s]+)/;
        $standing_refused = 1
          if $wtok && $self->_identity_state( $own_worker, $wtok ) ne 'moved';
    }
    # Refusal retains note and state for retry, never success.
    return 0 if $orphan_refused || $standing_refused || $record_clear_failed;
    return 0 if defined $verdict && $verdict != 0;
    my $final_note = _watch_state_read( $watch->{worker} );
    $clear_record->($final_note) if $own_worker;
    return 0 if $record_clear_failed;
    unlink $watch->{state}, $watch->{verdict}, $watch->{worker},
      $watch->{watcher}, $watch->{stopping_file}, $watch->{shutdown},
      $watch->{worker} . '.family', $watch->{worker} . '.items';
    unlink $self->{items_file} if $self->{items_file};
    rmdir $watch->{dir};
    $self->{menu_pid}   = undef;
    $self->{items_file} = undef;
    return 1;
}

# _shutdown_identity_evidence($watch, $started)
# Summarises the identity and running state left after an unconfirmed stop.
# Input: runner object, optional watcher state hash, and optional direct worker pid.
# Output: a diagnostic string with process ids and ownership states, never tokens.
sub _shutdown_identity_evidence {
    my ( $self, $watch, $started ) = @_;
    my @evidence;
    my $describe = sub {
        my ( $label, $pid, $token ) = @_;
        return "$label=none" if !$pid;
        my $identity = $self->_identity_state( $pid, $token );
        my $running = process_running($pid) ? 1 : 0;
        return "$label=$pid identity=$identity running=$running";
    };

    if ($watch) {
        my ( $worker, $worker_token ) = defined $watch->{worker}
          ? _watch_state_read( $watch->{worker} ) =~ /\A([0-9]+)(?: ([^\s]+))?/
          : ();
        my ( $watcher, $watcher_token ) = defined $watch->{watcher}
          ? _watch_state_read( $watch->{watcher} ) =~ /\A([0-9]+)(?: ([^\s]+))?/
          : ();
        push @evidence,
          $describe->( 'worker', $worker || $started, $worker_token || $self->{menu_pid_token} );
        push @evidence, $describe->( 'watcher', $watcher || $watch->{pid},
            $watcher_token || $watch->{pid_token} );
        push @evidence,
          $describe->( 'monitor', $watch->{monitor}, $watch->{monitor_token} );

        my $shutdown_path = $watch->{shutdown};
        my $shutdown = defined $shutdown_path && -e $shutdown_path
          ? _watch_state_read($shutdown_path) : undef;
        my $shutdown_state = !defined $shutdown ? 'missing'
          : $shutdown =~ /\A0\n?\z/ ? 'success'
          : $shutdown =~ /\A[0-9]+\n?\z/ ? 'failure' : 'malformed';
        push @evidence, "shutdown_note=$shutdown_state";
    }
    else {
        push @evidence, $describe->( 'worker', $started, $self->{menu_pid_token} );
        push @evidence, 'watcher=none', 'monitor=none', 'shutdown_note=not-applicable';
    }
    return join '; ', @evidence;
}


# run_with($callback)
# Runs one foreground service while the configured native menu worker is active,
# then stops and joins that worker on normal return or exception. The menu
# is an optional surface (issue 551): a start that fails - the instance
# record unwritable, the spawn refused - is named loudly on stderr and
# the service serves without it, never stopped by it; and a worker that
# dies under the live service is restarted by the watcher with growing,
# bounded backoff. An unconfirmed shutdown still surfaces over the
# service result, exactly as before.
# Input: runner object and a code reference for the foreground service.
# Output: the service callback's scalar return value; propagates service or
#        shutdown errors without leaving an active menu worker.
sub run_with {
    my ( $self, $callback ) = @_;
    die "foreground callback must be a code reference\n" if ref($callback) ne 'CODE';
    die "system menu runner is already active\n" if $self->{menu_pid};

    my ( $watcher, $started, $attempted ) = $self->_start_watched;
    if ( !$attempted ) {
        # No watch on this platform: the start stands
        # direct, isolated the
        # same way.
        $started = eval { $self->start };
        if ( my $start_error = $@ ) {
            print STDERR
              "system menu could not start and the dashboard serves without it: $start_error";
            $started = undef;
        }
        if ( $started ) {
            # Existence is not life: a held exited child reads
            # running on Windows. Completion state judges.
            require Time::HiRes;
            my $until = Time::HiRes::time() + 2;
            while ( Time::HiRes::time() < $until ) {
                last if $self->_spawned_child_exited($started);
                Time::HiRes::sleep(0.05);
            }
            if ( $self->_spawned_child_exited($started) ) {
                $self->{_worker_ended_early} = 1;
                eval { $self->stop };
                $started = undef;
            }
        }
        print STDERR "system menu worker ended during startup; the dashboard serves without it\n"
          if !$started && $self->{_worker_ended_early};
    }

    my ( $result, $run_ok, $run_error );
    $run_ok = eval {
        $result = $callback->();
        1;
    };
    $run_error = $@;

    my ( $stop_ok, $stop_error, $stop_result );
    $stop_ok = eval {
        $stop_result = $watcher ? $self->_stop_watcher($watcher) : $self->stop;
        1;
    };
    $stop_error = $@;

    my $shutdown_note;
    if ( !$stop_ok ) {
        $shutdown_note = $stop_error;
    }
    elsif ( ( $started || $watcher ) && !$stop_result ) {
        $shutdown_note = 'the menu worker shutdown could not be confirmed';
    }
    die "$run_error\nSystem menu shutdown also failed: $shutdown_note"
      if !$run_ok && defined $shutdown_note;
    die $run_error if !$run_ok;
    die $stop_error if !$stop_ok;
    # A shutdown this run's own worker needed and did not
    # confirm is a failure of the run, not a detail under
    # its result: the service result does not stand over a
    # worker that may still be running. The no-worker
    # result is distinct - a start that yielded to a
    # standing instance started nothing, its stop has
    # nothing to confirm, and the result stands.
    if ( ( $started || $watcher ) && !$stop_result ) {
        my $evidence = $self->_shutdown_identity_evidence( $watcher, $started );
        die "System menu shutdown could not be confirmed for the menu worker\n"
          . "shutdown evidence: $evidence\n";
    }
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

=head1 SYNOPSIS

  my $runner = Developer::Dashboard::SystemMenu::Runner->new(
      config   => $config,
      store    => $indicator_store,
      platform => 'macos',
  );
  my $worker = $runner->start;
  $runner->stop if $worker;

  $runner->run_with( sub { $service->serve } );

=head1 DESCRIPTION

The lifecycle around the projection. C<new> requires a config hash reference, a
store that can list indicators and a non-empty platform string, and dies naming
whichever is wrong; a worker command may be supplied as an array reference.
C<start> spawns the native menu in its own plain worker process, out of the
GoRoutine engine, and returns undef having spawned nothing in two cases an
operator should not read as failure: no visible configured indicators, and a live
instance already standing, the menu being a singleton per machine. C<stop> shuts
the worker down and clears the instance claim only when that claim still names
this runner's own start exactly, since a takeover may already have replaced it
with a successor's; it returns C<0> when no worker was standing, true on a
confirmed shutdown, and undef when the worker's end could not be confirmed inside
the bound, leaving the record for the next contender to judge rather than
reporting a clean stop that did not happen. C<run_with> takes a code reference,
runs that foreground service while the menu worker is active, and stops and joins
the worker on a normal return or an exception alike.

=head1 METHODS

=head2 new

  my $runner = Developer::Dashboard::SystemMenu::Runner->new(
      config => \%config, store => $store, platform => $platform );

Builds the runner that stands the configured menu in its own worker process.
Config must be a hash reference, store must provide list_indicators, and
platform must be a non-empty string; each refusal dies naming the argument.
Worker_command is an optional array reference replacing the private
system-menu helper command, which is how tests stand in for the worker.
Returns the runner, with nothing started.

=head2 start

  my $pid = $runner->start;

Starts the menu worker when this platform has visible configured items,
claiming the machine-wide menu instance first: a live instance already
standing means this start yields, spawns nothing and returns undef, as does a
platform with no items. The claim stands as a spawning marker before the
spawn and is completed with the worker's own identity after it, so no crash
leaves a worker no record names. Returns the worker process id, or undef when
nothing stands, a worker that ended inside the claim window included. A
runner already active dies, and a marker, record, arbiter or spawn failure
unwinds the claim and the worker before dying with the reason - as far as
the unwind can be confirmed. Where a rollback shutdown cannot confirm the
worker's exit, the worker pid, its items file and the claim are left standing
rather than cleared under a worker that may still run, and the caller
retries C<stop> to finish it. Claim cleanup is not guaranteed on one further
path: where reopening or taking the validation arbiter fails - the worker
not yet published and its spawning marker still standing included - the
worker is shut down and the failure dies, but the claim is not removed, even
where that shutdown is confirmed. A later start judges the standing marker
by its spawner, like any other.

=head2 stop

  my $stopped = $runner->stop;

Shuts this runner's worker down and clears the instance record only when it
still stands exactly as this runner's start left it, pid and token or
generation together, so a successor's record is never cleared here. Returns
0 when no worker was started, 1 when the worker is confirmed gone, and undef
when its end could not be confirmed inside the shutdown bound, the record
left standing for a worker that may still be running. On POSIX, a worker that
does not end inside its TERM grace is not killed alone: it and the processes
standing under it are stopped and censused to quiet first, each member judged
by its start token before any signal, and the confirmation judges that whole
family, so a wedged helper is not left orphaned beside a shutdown reported
gone; a family the census cannot see or close is not confirmed gone. The
family is named before the TERM, while the worker still stands live to name
it, and where the worker has ended by the KILL step, or leaves a named member
standing past a clean reap, those members are contained in their turn:
stopped by token, censused to quiet from the stopped roots, and judged whole.
A worker already ended when the stop began, or one no census could see,
confirms nothing on its reap alone. The honest limits stand named, not
claimed as proof: a child the worker forks unsupervised during its TERM
grace and then dies over stands in no snapshot, a grandchild whose root died
uncontained cannot be named from parentage alone, and a zombie intermediate
member has already reparented its children away. On
Windows there is no process table by design, so no census stands and the
worker reap confirms. Record keeping is best
effort: stop is called on unwind paths and does not die on its account.

=head2 run_with

  my $result = $runner->run_with( sub { ... } );

Takes a code reference for the foreground service, dying when given anything
else, starts the menu, runs the callback in scalar context, and stops the
worker on normal return and on exception alike. Returns the callback's scalar
result. A service error propagates, carrying a shutdown failure with it when
both happened; a worker this run started whose shutdown could not be
confirmed dies rather than letting the result stand over it. A start that
yielded to a standing instance started nothing, so its result stands.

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
menu would never fire. The projected menu items are plain data, with no
code references, so they travel to the worker as JSON on its stdin. On
macOS that projection is the one C<D2> summary item - its C<name>,
C<counts>, C<title> and C<menu>, each listed collector carrying its
C<name>, C<icon>, C<label> and C<status> - and the click, hint and detail
the helper needs are built in the worker when it turns the summary into
wire items, never carried across. Name and icon alone is only the shape
the unsupported C<windows> and C<ubuntu> selectors project.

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

An opt-in macOS configuration selects the build collector through the
collector's own indicator hash, the sole route in on that platform:

    {
        collectors => [
            { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
        ],
    }

That projects the one C<D2> summary item listing C<build>, reading as not
started until it has a current state. The top-level C<indicators> array
plays no part on macOS: a top-level C<{ name =E<gt> 'build', indicator =E<gt>
{ macos =E<gt> 1 } }> entry there selects nothing and projects an empty
array, and a collector whose configuration disables it is no menu member
either, whatever its indicator says.

The supported system menu is macOS only at this time. The same runner still
accepts C<windows> or C<ubuntu> as its platform key in code, but those keys
are not a supported configuration route. Tests may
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
