package Developer::Dashboard::Housekeeper;

use strict;
use warnings;

our $VERSION = '6.59';

use Encode qw(decode encode FB_CROAK);
use Errno qw(EPERM ENOENT);
use File::Path qw(remove_tree);
use File::Spec;
use Time::HiRes qw(time);

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::Config;
use Developer::Dashboard::TimeUtils qw(_now_iso8601);
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::JSON qw(json_decode_stored);
use Developer::Dashboard::PathsRegistryArg qw(require_paths_arg);
use Developer::Dashboard::SessionStore;

# new(%args)
# Constructs the temp-state cleanup service.
# Input: path registry object.
# Output: Developer::Dashboard::Housekeeper object.
sub new {
    my ( $class, %args ) = @_;
    my $paths = require_paths_arg(%args);
    return bless {
        paths => $paths,
    }, $class;
}

# run(%args)
# Removes stale dashboard temp state and dashboard-owned temp files.
# Input: optional min_age_seconds integer, optional now_epoch integer for
# deterministic testing, and optional dry_run boolean (DD-613) - when true,
# reports exactly what a real run would scan/remove/rotate without touching
# any file, directory, collector log, or session record on disk.
# Output: hash reference with scan counts, removed item details, and retained
# state-root details for any old root whose holder could not be ruled out.
sub run {
    my ( $self, %args ) = @_;
    my $min_age_seconds = defined $args{min_age_seconds} ? $args{min_age_seconds} : 3600;
    die "min_age_seconds must be a non-negative integer\n"
      if $min_age_seconds !~ /\A\d+\z/;
    my $dry_run = $args{dry_run} ? 1 : 0;

    my $removed = [];
    my $scanned = {
        state_roots       => 0,
        ajax_temp_files   => 0,
        result_temp_files => 0,
        collector_logs    => 0,
        expired_sessions  => 0,
    };
    my $retained = [];

    push @{$removed}, $self->_cleanup_state_roots(
        min_age_seconds => $min_age_seconds,
        scanned         => $scanned,
        retained        => $retained,
        dry_run         => $dry_run,
    );
    push @{$removed}, $self->_cleanup_temp_files( min_age_seconds => $min_age_seconds, scanned => $scanned, dry_run => $dry_run );
    push @{$removed}, $self->_rotate_collector_logs( scanned => $scanned, now_epoch => $args{now_epoch}, dry_run => $dry_run );
    $scanned->{expired_sessions} = $self->_sweep_expired_sessions( dry_run => $dry_run );

    return {
        ok               => 1,
        happened_at      => _now_iso8601( tz => "utc" ),
        min_age_seconds  => $min_age_seconds + 0,
        dry_run          => $dry_run,
        scanned          => $scanned,
        removed          => $removed,
        retained         => $retained,
        removed_count    => scalar @{$removed},
    };
}

# _sweep_expired_sessions(%args)
# Removes expired helper-session records through the session store so stale
# session files cannot accumulate unbounded between logins.
# Input: optional dry_run boolean.
# Output: count of expired session files removed (or that would be removed).
sub _sweep_expired_sessions {
    my ( $self, %args ) = @_;
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $self->{paths} );
    return $sessions->sweep_expired( dry_run => $args{dry_run} );
}

# _rotate_collector_logs(%args)
# Applies configured collector log retention rules through the collector storage layer.
# Input: scanned hash reference, optional now_epoch integer, and optional dry_run boolean.
# Output: list of collector-log rotation summary hash references.
sub _rotate_collector_logs {
    my ( $self, %args ) = @_;
    my @rotated;
    for my $job ( @{ $self->_config->collectors || [] } ) {
        next if ref($job) ne 'HASH';
        my $name = $job->{name} || next;
        my $rotation = $self->_collector_rotation($job);
        next if !keys %{$rotation};
        $args{scanned}{collector_logs}++;
        my $result = $self->_collector_store->rotate_log(
            $name,
            $rotation,
            now_epoch => $args{now_epoch},
            dry_run   => $args{dry_run},
        );
        push @rotated, $result if $result;
    }
    return @rotated;
}

# _cleanup_state_roots(%args)
# Removes stale hashed runtime state roots from the shared temp state tree.
# Input: min_age_seconds integer, scanned hash reference, optional retained array
# reference, and optional dry_run boolean.
# Output: list of removed (or would-be-removed) item hash references.
sub _cleanup_state_roots {
    my ( $self, %args ) = @_;
    my $base = $self->{paths}->state_base_root;
    return () if !-d $base;

    my %active_roots = map {
        $self->{paths}->_state_root_for_layer($_) => 1
    } $self->{paths}->runtime_layers;

    opendir my $dh, $base or die "Unable to read $base: $!";
    my @removed;
    while ( my $entry = readdir $dh ) {
        next if $entry eq '.' || $entry eq '..';
        my $dir = File::Spec->catdir( $base, $entry );
        next if !-d $dir;
        $args{scanned}{state_roots}++;
        next if $active_roots{$dir};
        next if !$self->_path_is_old_enough( $dir, $args{min_age_seconds} );
        my $census = $self->_state_root_holder_census($dir);
        if ( $census->{retain} ) {
            push @{ $args{retained} }, {
                kind   => 'state-root',
                path   => $dir,
                reason => $census->{reason},
            } if ref $args{retained} eq 'ARRAY';
            next;
        }
        if ( !$self->_state_root_is_stale( $dir, $args{min_age_seconds}, $census ) ) {
            push @{ $args{retained} }, {
                kind   => 'state-root',
                path   => $dir,
                reason => $census->{reason} || 'State root still belongs to an existing runtime',
            } if ref $args{retained} eq 'ARRAY';
            next;
        }
        push @removed, $self->_remove_tree( $dir, 'state-root', dry_run => $args{dry_run} );
    }
    closedir $dh;
    return @removed;
}

# _cleanup_temp_files(%args)
# Removes stale dashboard-owned temp files left under the system temp directory.
# Input: min_age_seconds integer and scanned hash reference.
# Output: list of removed item hash references.
sub _cleanup_temp_files {
    my ( $self, %args ) = @_;
    my @removed;
    for my $path ( $self->_temp_file_candidates ) {
        next if !-f $path;
        my ( undef, undef, $entry ) = File::Spec->splitpath($path);
        my ( $kind, $scan_key ) = $self->_temp_file_kind($entry);
        next if !$kind;
        $args{scanned}{$scan_key}++;
        next if !$self->_path_is_old_enough( $path, $args{min_age_seconds} );
        if ( !$args{dry_run} && !unlink $path ) {
            next if !-e $path;
            my $label = $kind eq 'ajax-temp-file' ? 'Ajax temp file' : 'runtime result temp file';
            die "Unable to remove stale $label $path: $!";
        }
        push @removed, {
            kind => $kind,
            path => $path,
        };
    }
    return @removed;
}

# _temp_file_candidates()
# Returns the dashboard-owned temp file paths that housekeeper may remove.
# This lists the system temp directory itself and keeps the entries whose names
# carry a dashboard-owned prefix. It deliberately does NOT expand a shell-glob
# pattern built from the temp path: Perl's built-in glob() is csh_glob, which
# splits its argument on whitespace and honours backslash escapes, so a temp
# directory whose path contains either (the ordinary shape of a Windows temp
# path) yielded fragments instead of the intended pattern -- the genuine temp
# files were never matched, and the trailing fragment was relative, so it
# resolved against this process's working directory and offered up unrelated
# files for deletion. Listing the directory confines every candidate to it by
# construction. A temp directory that is absent is an empty scan; one that
# exists but cannot be read is an error, because "could not look" must never be
# reported as "there was nothing there".
# Input: none.
# Output: name-sorted list of candidate temp file path strings.
sub _temp_file_candidates {
    my ($self) = @_;
    my $tmpdir = File::Spec->tmpdir;
    return () if !-d $tmpdir;
    opendir my $dh, $tmpdir or die "Unable to read temp directory $tmpdir: $!";
    my @entries = readdir $dh;
    closedir $dh;
    return map { File::Spec->catfile( $tmpdir, $_ ) }
      sort grep { my ($kind) = $self->_temp_file_kind($_); defined $kind } @entries;
}

# _temp_file_kind($entry)
# Maps one temp-directory entry name to the dashboard-owned cleanup category.
# Input: basename string from the system temp directory.
# Output: kind string and scanned hash key, or empty list when the file is unrelated.
sub _temp_file_kind {
    my ( $self, $entry ) = @_;
    return ( 'ajax-temp-file', 'ajax_temp_files' ) if $entry =~ /\Adeveloper-dashboard-ajax-/;
    return ( 'result-temp-file', 'result_temp_files' ) if $entry =~ /\Adashboard-result-/;
    return;
}

# _collector_rotation($job)
# Merges the supported collector rotation configuration keys from one collector definition.
# Input: collector job hash reference.
# Output: merged rotation hash reference.
sub _collector_rotation {
    my ( $self, $job ) = @_;
    my %rotation;
    if ( ref( $job->{rotation} ) eq 'HASH' ) {
        %rotation = ( %rotation, %{ $job->{rotation} } );
    }
    if ( ref( $job->{rotations} ) eq 'HASH' ) {
        %rotation = ( %rotation, %{ $job->{rotations} } );
    }
    return \%rotation;
}

# _state_root_is_stale($dir, $min_age_seconds)
# Checks whether one hashed runtime state root is old enough and no longer needed.
# Input: state root directory path, minimum-age integer, and optional prior census.
# Output: boolean true when the state root should be removed.
sub _state_root_is_stale {
    my ( $self, $dir, $min_age_seconds, $census ) = @_;
    if ( !$self->_path_is_old_enough( $dir, $min_age_seconds ) ) {
        $census->{reason} = "State root changed after age check: $dir" if $census;
        return 0;
    }
    $census ||= $self->_state_root_holder_census($dir);
    return 0 if $census->{retain};
    my $collector_recheck_reason = $self->_state_root_has_live_collectors( $dir, $census );
    if (defined $collector_recheck_reason) {
        $census->{reason} = $collector_recheck_reason;
        return 0;
    }

    my ( $metadata, $metadata_error ) = $self->_read_state_metadata($dir);
    if (defined $metadata_error) {
        return 1 if $metadata_error =~ /\ARuntime metadata is invalid:/;
        $census->{reason} = $metadata_error;
        return 0;
    }
    if ($metadata) {
        my $runtime_root = $metadata->{runtime_root} || '';
        return 1 if $runtime_root eq '' || !-d $runtime_root;
        $census->{reason} = "Runtime root still exists at $runtime_root";
        return 0;
    }

    return 1;
}

# _state_root_holder_census($dir)
# Recursively checks every process record under a candidate state root before
# age-based deletion, retaining roots with live holders or unreadable/unknown
# state that prevents ruling out a holder.
# Input: state-root directory path.
# Output: hash reference containing a retain boolean and, when retained, a reason.
sub _state_root_holder_census {
    my ( $self, $dir ) = @_;
    my %collector_pidfiles;
    my @root_info = lstat $dir;
    return { retain => 1, reason => "Unable to inspect state root $dir: $!" } if !@root_info;
    return { retain => 1, reason => "State root is a symbolic link and its holder cannot be ruled out: $dir" }
      if -l _;
    my @pending = ($dir);
    while ( my $directory = pop @pending ) {
        opendir my $dh, $directory
          or return { retain => 1, reason => "Unable to read state directory $directory: $!" };
        my ( $entries, $read_error ) = $self->_read_state_directory_entries( $dh, $directory );
        if (defined $read_error) {
            my $close_error = $self->_close_state_directory( $dh, $directory );
            my $reason = $read_error;
            $reason .= "; $close_error" if defined $close_error;
            return { retain => 1, reason => $reason };
        }
        my $close_error = $self->_close_state_directory( $dh, $directory );
        return { retain => 1, reason => $close_error } if defined $close_error;
        for my $entry ( @{$entries} ) {
            my $path = File::Spec->catfile( $directory, $entry );
            my @info = lstat $path;
            return { retain => 1, reason => "Unable to inspect state entry $path: $!" } if !@info;
            if ( -l _ ) {
                return { retain => 1, reason => "State entry is a symbolic link and its holder cannot be ruled out: $path" };
            }
            if ( -d _ ) {
                my $relative = File::Spec->abs2rel( $path, $dir );
                if ( $self->_is_state_record_directory($relative) ) {
                    return { retain => 1, reason => "State record is a directory and cannot be read: $path" };
                }
                push @pending, File::Spec->catdir( $directory, $entry );
                next;
            }
            next if $entry !~ /(?:\.pid|\.json)(?:\z|\.)/;
            return { retain => 1, reason => "State record is a non-regular entry and cannot be read: $path" }
              if !-f _;
            my ( $raw, $record_error ) = $self->_read_state_record($path);
            return { retain => 1, reason => $record_error } if defined $record_error;
            my @relative_parts = File::Spec->splitdir( File::Spec->abs2rel( $path, $dir ) );
            my $is_collector_pid = @relative_parts >= 2 && $relative_parts[0] eq 'collectors';
            my $is_supervisor_pid = @relative_parts == 1 && $relative_parts[0] eq 'collector-supervisor.pid';
            if ( $entry =~ /\.pid\z/ && ( $is_collector_pid || $is_supervisor_pid ) ) {
                $collector_pidfiles{$path} = defined $raw ? $raw : '';
            }

            my @pids;
            my $is_pidfile = $entry =~ /\.pid(?:\z|\.)/ ? 1 : 0;
            if ($is_pidfile) {
                while ( $raw =~ /\b([1-9][0-9]*)\b/g ) {
                    push @pids, $1;
                }
            }
            else {
                my $record = eval { json_decode_stored($raw) };
                if ( !$@ && ( ref($record) eq 'HASH' || ref($record) eq 'ARRAY' ) ) {
                    _collect_record_pids( $record, \@pids );
                    my @relative_parts = File::Spec->splitdir( File::Spec->abs2rel( $path, $dir ) );
                    if ( @relative_parts == 3
                        && $relative_parts[0] eq 'collectors'
                        && $relative_parts[2] eq 'loop.json'
                        && ref($record) eq 'HASH' ) {
                        my $status = $record->{status};
                        my $loop_pid = $record->{pid};
                        if ( (!defined $status || $status ne 'stopped')
                            && (!defined $loop_pid || ref($loop_pid) || $loop_pid !~ /\A[1-9][0-9]*\z/) ) {
                            return { retain => 1, reason => "Collector loop may have a holder but has no valid PID in $path" };
                        }
                    }
                    if ( $entry =~ /\Acollector-supervisor\.json(?:\z|\.)/ && ref($record) eq 'HASH' ) {
                        my $status = $record->{status};
                        if ( !defined $status || $status !~ /\A(?:starting|running|error|stopped)\z/ ) {
                            return { retain => 1, reason => "Unknown collector supervisor state in $path" };
                        }
                        my $supervisor_pid = $record->{pid};
                        if ( $status ne 'stopped'
                            && ( !defined $supervisor_pid || ref($supervisor_pid)
                                || $supervisor_pid !~ /\A[1-9][0-9]*\z/ ) ) {
                            return { retain => 1, reason => "Collector supervisor state may have a holder but has no valid PID in $path" };
                        }
                    }
                    elsif ( $entry =~ /\Acollector-supervisor\.json(?:\z|\.)/ ) {
                        return { retain => 1, reason => "Unknown collector supervisor state in $path" };
                    }
                }
                else {
                    if ( !_collect_torn_worker_pids( $raw, \@pids ) ) {
                        return {
                            retain => 1,
                            reason => "Torn collector loop worker collection cannot be inspected safely in $path",
                        };
                    }
                    while ( $raw =~ /(?:\A|[\{,\s])(?:"|')?(?:[A-Za-z_]+_)?pid(?:"|')?\s*:\s*(?:"|')?([1-9][0-9]*)/g ) {
                        push @pids, $1;
                    }
                }
            }
            my %seen_pid;
            @pids = grep { !$seen_pid{$_}++ } @pids;
            for my $pid (@pids) {
                next if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/;
                my $pid_status = $self->_probe_state_pid($pid);
                return { retain => 1, reason => "PID $pid in $path exists but cannot be ruled out (EPERM)" }
                  if !defined $pid_status;
                return { retain => 1, reason => "Live PID $pid is named by state record $path" }
                  if $pid_status;
            }
        }
    }
    return { retain => 0, reason => '', collector_pidfiles => \%collector_pidfiles };
}

# _read_state_directory_entries($directory_handle, $directory)
# Reads all names from one directory and reports an incomplete read explicitly.
# Input: open directory handle and its path for a useful error message.
# Output: ( array reference of non-dot entries, undef ) or ( undef, error text ).
sub _read_state_directory_entries {
    my ( $self, $dh, $directory ) = @_;
    my @entries;
    $! = 0;
    while ( defined( my $entry = readdir $dh ) ) {
        push @entries, $entry if $entry ne '.' && $entry ne '..';
    }
    return ( undef, "Unable to read state directory $directory: $!" ) if $!;
    return ( \@entries, undef );
}

# _close_state_directory($directory_handle, $directory)
# Closes one state directory handle and reports close failures.
# Input: open directory handle and its path.
# Output: undef after a successful close or an explicit error string.
sub _close_state_directory {
    my ( $self, $dh, $directory ) = @_;
    closedir $dh or return "Unable to close state directory $directory: $!";
    return;
}

# _is_state_record_directory($relative_path)
# Identifies directories occupying a known state-record file location.
# Input: path relative to one state root.
# Output: true only for exact record-file locations, not collector names that
#         merely contain a .pid or .json suffix.
sub _is_state_record_directory {
    my ( $self, $relative_path ) = @_;
    $relative_path =~ s{\\}{/}g;
    return 1 if $relative_path eq 'runtime.json'
      || $relative_path eq 'collector-supervisor.json'
      || $relative_path eq 'collector-supervisor.pid'
      || $relative_path =~ m{\Acollectors/[^/]+/loop\.json\z};
    return 0;
}

# _read_state_record($path)
# Reads one state record without treating a failed slurp as a valid empty file.
# Input: state-record path.
# Output: ( raw file bytes, undef ) or ( undef, explicit error text ).
sub _read_state_record {
    my ( $self, $path ) = @_;
    return $self->_read_state_bytes($path);
}

# _read_state_bytes($path, $reader)
# Reads a complete raw file and rejects any I/O error, including one after partial bytes.
# Input: file path and optional read callback receiving filehandle, scalar reference, and
#        maximum bytes; the callback returns bytes read or undef on error.
# Output: (complete raw bytes, undef) or (undef, explicit error text).
sub _read_state_bytes {
    my ( $self, $path, $reader ) = @_;
    open my $fh, '<:raw', $path
      or return ( undef, "Unable to read state file $path: $!" );
    my $raw = '';
    my $read_chunk = $reader || sub {
        my ( $handle, $chunk_ref, $limit ) = @_;
        my $chunk = '';
        my $count = sysread( $handle, $chunk, $limit );
        ${$chunk_ref} = $chunk if defined $count;
        return $count;
    };
    while (1) {
        my $chunk = '';
        $! = 0;
        my $count = $read_chunk->( $fh, \$chunk, 65536 );
        if ( !defined $count ) {
            my $read_error = $! || 'unknown I/O error';
            close $fh;
            return ( undef, "Unable to read state file $path: $read_error" );
        }
        last if $count == 0;
        if ( $count < 0 || length($chunk) != $count ) {
            close $fh;
            return ( undef, "Unable to read state file $path: inconsistent read length" );
        }
        $raw .= $chunk;
    }
    close $fh
      or return ( undef, "Unable to close state file $path: $!" );
    return ( $raw, undef );
}

# _probe_state_pid($pid, $probe)
# Determines whether a recorded PID exists without mistaking permission denial
# for a dead process.
# Input: positive PID and optional callback that emulates kill(0, PID) in tests.
# Output: true for a live PID, false for a missing PID, undef when EPERM leaves
#         process existence uncertain.
sub _probe_state_pid {
    my ( $self, $pid, $probe ) = @_;
    local $! = 0;
    my $alive = $probe ? $probe->($pid) : kill 0, $pid;
    return 1 if $alive;
    return undef if $! == EPERM;
    return 0;
}

# _collect_record_pids($record, $pids)
# Adds numeric PID fields recursively, including persisted active worker lists
# and the PID keys of active worker-token maps.
# Input: decoded JSON value and array reference to receive PID strings.
# Output: true after all nested fields have been examined.
sub _collect_record_pids {
    my ( $record, $pids ) = @_;
    if ( ref($record) eq 'HASH' ) {
        for my $key ( keys %{$record} ) {
            my $value = $record->{$key};
            push @{$pids}, $value
              if $key =~ /(?:\A|_)pid\z/ && defined $value && !ref($value) && $value =~ /\A[1-9][0-9]*\z/;
            if ( $key eq 'active_worker_pids' && ref($value) eq 'ARRAY' ) {
                push @{$pids}, grep { defined && !ref && /\A[1-9][0-9]*\z/ } @{$value};
            }
            if ( $key eq 'active_worker_tokens' && ref($value) eq 'HASH' ) {
                push @{$pids}, grep { /\A[1-9][0-9]*\z/ } keys %{$value};
            }
            next if $key eq 'active_worker_pids' || $key eq 'active_worker_tokens';
            _collect_record_pids( $value, $pids );
        }
    }
    elsif ( ref($record) eq 'ARRAY' ) {
        _collect_record_pids( $_, $pids ) for @{$record};
    }
    return 1;
}

# _collect_torn_worker_pids($raw, $pids)
# Recovers complete persisted worker PID collections from an otherwise malformed loop record.
# Input: raw torn record bytes and array reference receiving numeric PID strings.
# Output: true when every worker collection is complete and inspectable, false otherwise.
sub _collect_torn_worker_pids {
    my ( $raw, $pids ) = @_;
    while ( $raw =~ /(?:\A|[{,])\s*"active_worker_pids"\s*:\s*/g ) {
        my $start = pos($raw);
        if ( substr( $raw, $start ) =~ /\Anull(?=\s*(?:,|[}\]]|\z))/ ) {
            pos($raw) = $start + 4;
            next;
        }
        my $end = _matching_json_collection_end( $raw, $start, '[' );
        return 0 if !defined $end;
        my $collection = substr( $raw, $start, $end - $start + 1 );
        my $workers = eval { json_decode_stored($collection) };
        return 0 if $@ || ref($workers) ne 'ARRAY';
        for my $pid ( @{$workers} ) {
            return 0 if !defined $pid || ref($pid) || $pid !~ /\A[1-9][0-9]*\z/;
            push @{$pids}, $pid;
        }
        pos($raw) = $end + 1;
    }
    while ( $raw =~ /(?:\A|[{,])\s*"active_worker_tokens"\s*:\s*/g ) {
        my $start = pos($raw);
        if ( substr( $raw, $start ) =~ /\Anull(?=\s*(?:,|[}\]]|\z))/ ) {
            pos($raw) = $start + 4;
            next;
        }
        my $end = _matching_json_collection_end( $raw, $start, '{' );
        return 0 if !defined $end;
        my $collection = substr( $raw, $start, $end - $start + 1 );
        my $workers = eval { json_decode_stored($collection) };
        return 0 if $@ || ref($workers) ne 'HASH';
        for my $pid ( keys %{$workers} ) {
            return 0 if $pid !~ /\A[1-9][0-9]*\z/;
            push @{$pids}, $pid;
        }
        pos($raw) = $end + 1;
    }
    return 1;
}

# _matching_json_collection_end($raw, $start, $opening)
# Finds the matching close delimiter for one worker collection while respecting JSON strings.
# Input: raw record bytes, opening-delimiter offset, and expected opening bracket or brace.
# Output: matching delimiter offset, or undef when the collection is incomplete or malformed.
sub _matching_json_collection_end {
    my ( $raw, $start, $opening ) = @_;
    return if !defined $start || substr( $raw, $start, 1 ) ne $opening;
    my @closing = ( $opening eq '[' ? ']' : '}' );
    my $in_string = 0;
    my $escaped = 0;
    for ( my $index = $start + 1; $index < length($raw); $index++ ) {
        my $char = substr( $raw, $index, 1 );
        if ($in_string) {
            if ($escaped) {
                $escaped = 0;
            }
            elsif ( $char eq '\\' ) {
                $escaped = 1;
            }
            elsif ( $char eq '"' ) {
                $in_string = 0;
            }
            next;
        }
        if ( $char eq '"' ) {
            $in_string = 1;
            next;
        }
        if ( $char eq '[' ) {
            push @closing, ']';
        }
        elsif ( $char eq '{' ) {
            push @closing, '}';
        }
        elsif ( $char eq ']' || $char eq '}' ) {
            return if !@closing || pop(@closing) ne $char;
            return $index if !@closing;
        }
    }
    return;
}

# _state_root_has_live_collectors($dir)
# Checks whether a live or unproven collector PID appeared after the root census.
# Input: state root directory path.
# Output: retain reason string when a holder is live or cannot be checked; undef when clear.
sub _state_root_has_live_collectors {
    my ( $self, $dir, $census ) = @_;
    my $seen_before = ref($census) eq 'HASH' && ref( $census->{collector_pidfiles} ) eq 'HASH'
      ? $census->{collector_pidfiles} : {};
    my $supervisor_pidfile = File::Spec->catfile( $dir, 'collector-supervisor.pid' );
    my @supervisor_info = lstat $supervisor_pidfile;
    if (@supervisor_info) {
        return "Supervisor PID entry cannot be safely rechecked: $supervisor_pidfile" if -l _ || !-f _;
        my ( $supervisor_pid, $supervisor_error, $supervisor_raw ) = $self->_read_collector_pidfile($supervisor_pidfile);
        return $supervisor_error if defined $supervisor_error;
        my $supervisor_unchanged = exists $seen_before->{$supervisor_pidfile}
          && $seen_before->{$supervisor_pidfile} eq $supervisor_raw;
        chomp $supervisor_pid if defined $supervisor_pid;
        my $supervisor_pid_valid = defined $supervisor_pid && $supervisor_pid =~ /\A[1-9][0-9]*\z/;
        return "New or changed supervisor PID entry is empty or invalid: $supervisor_pidfile"
          if !$supervisor_unchanged && !$supervisor_pid_valid;
        # An unchanged supervisor entry can contain more than one PID token.
        my %seen_supervisor_pid;
        my @supervisor_pids = $supervisor_raw =~ /\b([1-9][0-9]*)\b/g;
        for my $recheck_pid ( grep { !$seen_supervisor_pid{$_}++ } @supervisor_pids ) {
            my $supervisor_status = $self->_probe_state_pid($recheck_pid);
            return "Live or unproven supervisor PID present at final recheck: $supervisor_pidfile"
              if !defined $supervisor_status || $supervisor_status;
        }
    }
    elsif ( $! != ENOENT ) {
        return "Unable to inspect supervisor PID entry $supervisor_pidfile: $!";
    }
    my $collectors_root = File::Spec->catdir( $dir, 'collectors' );
    my @collectors_info = lstat $collectors_root;
    if ( !@collectors_info ) {
        return if $! == ENOENT;
        return "Unable to inspect collector directory $collectors_root: $!";
    }
    return "Collector directory cannot be safely rechecked: $collectors_root" if -l _ || !-d _;
    my @pending = ($collectors_root);
    while ( my $collector_directory = pop @pending ) {
        opendir my $dh, $collector_directory
          or return "Unable to recheck collector directory $collector_directory: $!";
        my ( $entries, $read_error ) = $self->_read_state_directory_entries( $dh, $collector_directory );
        if (defined $read_error) {
            my $close_error = $self->_close_state_directory( $dh, $collector_directory );
            return defined $close_error ? "$read_error; $close_error" : $read_error;
        }
        my $close_error = $self->_close_state_directory( $dh, $collector_directory );
        return $close_error if defined $close_error;
        for my $entry ( @{$entries} ) {
            my $path = File::Spec->catfile( $collector_directory, $entry );
            my @entry_info = lstat $path;
            return "Unable to inspect collector entry $path: $!" if !@entry_info;
            return "Collector entry cannot be safely rechecked: $path" if -l _;
            if ( -d _ ) {
                push @pending, File::Spec->catdir( $collector_directory, $entry );
                next;
            }
            next if $entry !~ /\.pid\z/;
            return "Collector PID entry cannot be safely read: $path" if !-f _;
            my ( $pid, $pid_error, $raw_pidfile ) = $self->_read_collector_pidfile($path);
            return $pid_error if defined $pid_error;
            my $unchanged = exists $seen_before->{$path} && $seen_before->{$path} eq $raw_pidfile;
            chomp $pid if defined $pid;
            return "New or changed collector PID entry is empty or invalid: $path"
              if !$unchanged && ( !defined $pid || $pid !~ /\A[1-9][0-9]*\z/ );
            # Issue 736 requires keeping live but identity-unproven holders. A
            # recycled PID may extend retention, but must not authorise deletion.
            # Inspect every distinct token even when an unchanged first line is not a bare PID.
            my %seen_recheck_pid;
            my @recheck_pids = $raw_pidfile =~ /\b([1-9][0-9]*)\b/g;
            for my $recheck_pid ( grep { !$seen_recheck_pid{$_}++ } @recheck_pids ) {
                my $pid_status = $self->_probe_state_pid($recheck_pid);
                if ( !defined $pid_status || $pid_status ) {
                    return "Live or unproven collector PID present at final recheck: $path";
                }
            }
        }
    }
    return;
}

# _read_collector_pidfile($pidfile)
# Reads the current contents of one collector PID file and reports I/O errors.
# Input: collector PID file path.
# Output: (first line, undef, raw bytes) or (undef, visible error string).
sub _read_collector_pidfile {
    my ( $self, $pidfile ) = @_;
    my ( $raw, $read_error ) = $self->_read_state_bytes($pidfile);
    return ( undef, "Unable to read collector PID entry $pidfile: $read_error" )
      if defined $read_error;
    my ($pid) = split /\r?\n/, $raw, 2;
    return ( $pid, undef, $raw );
}

# _read_state_metadata($dir)
# Loads the runtime metadata recorded for one hashed state root.
# Input: state root directory path.
# Output: (metadata hash reference or undef when missing, error string or undef).
sub _read_state_metadata {
    my ( $self, $dir ) = @_;
    my $want_error = wantarray;
    my $file = File::Spec->catfile( $dir, 'runtime.json' );
    my @file_info = lstat $file;
    if ( !@file_info ) {
        return _state_metadata_result( $want_error, undef, undef ) if $! == ENOENT;
        return _state_metadata_result( $want_error, undef, "Unable to inspect runtime metadata $file: $!" );
    }
    return _state_metadata_result( $want_error, undef, "Runtime metadata cannot be safely read: $file" )
      if -l _ || !-f _;
    my ( $raw, $read_error ) = $self->_read_state_bytes($file);
    return _state_metadata_result( $want_error, undef, "Unable to read runtime metadata $file: $read_error" )
      if defined $read_error;
    my $data = eval { json_decode_stored($raw) };
    return _state_metadata_result( $want_error, undef, "Runtime metadata is invalid: $file", 'undef' )
      if !$data || ref($data) ne 'HASH';
    $data->{runtime_root} = _repaired_runtime_root( $data->{runtime_root} )
      if defined $data->{runtime_root} && !ref $data->{runtime_root};
    return _state_metadata_result( $want_error, $data, undef );
}

# _state_metadata_result($want_error, $metadata, $error, $scalar_error_mode)
# Preserves the metadata reader's scalar API while exposing errors in list context.
# Input: caller-context boolean, metadata hash reference or undef, error string or undef,
# and optional scalar error mode (die by default; undef preserves decode failures).
# Output: metadata hash reference or undef in scalar context; metadata/error pair in list context.
sub _state_metadata_result {
    my ( $want_error, $metadata, $error, $scalar_error_mode ) = @_;
    return ( $metadata, $error ) if $want_error;
    return if defined $error && defined $scalar_error_mode && $scalar_error_mode eq 'undef';
    die "$error\n" if defined $error;
    return $metadata;
}

# _repaired_runtime_root($root)
# The one repair read for a standing double-encoded
# runtime.json (issue 753): the old utf8 encoder took each
# path byte for a Latin-1 character, so the file names a
# mojibake directory that does not stand while the true
# runtime does. Existence is the judge, never shape alone -
# a root that stands as written is kept whole (the UTF-8 and
# Latin-1 twins may both stand), and only when the written
# root is absent and the byte-for-byte original stands is
# that original read true. A genuinely gone runtime has
# neither standing and cleans as before; torn or missing
# metadata is 736's ground, untouched here.
# Input: runtime root string. Output: the true root string.
sub _repaired_runtime_root {
    my ($root) = @_;
    return $root if !utf8::is_utf8($root) || $root =~ /[^\x00-\xff]/;
    return $root if $root !~ /[^\x00-\x7f]/ || -d $root;
    my $bytes = encode( 'iso-8859-1', $root );
    return $root if !-d $bytes;
    my $text = eval { decode( 'UTF-8', $bytes, FB_CROAK ) };
    return defined $text ? $text : $bytes;
}

# _path_is_old_enough($path, $min_age_seconds)
# Checks whether one file-system path is older than the requested minimum age.
# Input: file or directory path plus minimum-age integer.
# Output: boolean true when the path age is at least the threshold.
sub _path_is_old_enough {
    my ( $self, $path, $min_age_seconds ) = @_;
    my @stat = stat($path);
    return 0 if !@stat;
    return ( time - $stat[9] ) >= $min_age_seconds ? 1 : 0;
}

# _remove_tree($path, $kind, %args)
# Removes one stale directory tree and returns the summary payload.
# Input: directory path, removal kind string, and optional dry_run boolean
# (DD-613) - when true, reports what would be removed without touching it.
# Output: hash reference describing the removed (or would-be-removed) path.
sub _remove_tree {
    my ( $self, $path, $kind, %args ) = @_;
    if ( !$args{dry_run} ) {
        my $errors = [];
        remove_tree( $path, { error => \$errors } );
        if ( @{$errors} && !$self->_only_missing_tree_errors($errors) ) {
            die "Unable to remove stale $kind $path\n";
        }
    }
    return {
        kind => $kind,
        path => $path,
    };
}

# _only_missing_tree_errors($errors)
# Checks whether File::Path removal failures are only benign missing-path races.
# Input: File::Path error array reference.
# Output: boolean true when every reported error is an ENOENT-style missing-path race.
sub _only_missing_tree_errors {
    my ( $self, $errors ) = @_;
    return 1 if ref($errors) ne 'ARRAY' || !@{$errors};
    for my $entry ( @{$errors} ) {
        my ($message) = values %{ $entry || {} };
        return 0 if !defined $message || $message !~ /No such file or directory/;
    }
    return 1;
}

# _collector_store()
# Lazily constructs the collector storage helper for runtime housekeeping work.
# Input: none.
# Output: Developer::Dashboard::Collector object.
sub _collector_store {
    my ($self) = @_;
    $self->{collector_store} = Developer::Dashboard::Collector->new( paths => $self->{paths} ) if !$self->{collector_store};
    return $self->{collector_store};
}

# _collector_runner()
# Lazily constructs the collector runner used only for its established
# managed-process identity check, so this class does not duplicate
# _same_pid_namespace/marker/title matching (DD-598).
# Input: none.
# Output: Developer::Dashboard::CollectorRunner object.
sub _collector_runner {
    my ($self) = @_;
    $self->{collector_runner} = Developer::Dashboard::CollectorRunner->new(
        paths      => $self->{paths},
        collectors => $self->_collector_store,
        files      => Developer::Dashboard::FileRegistry->new( paths => $self->{paths} ),
    ) if !$self->{collector_runner};
    return $self->{collector_runner};
}

# _config()
# Lazily constructs the merged runtime config loader for housekeeping work.
# Input: none.
# Output: Developer::Dashboard::Config object.
sub _config {
    my ($self) = @_;
    $self->{config} = Developer::Dashboard::Config->for_paths( $self->{paths} ) if !$self->{config};
    return $self->{config};
}

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::Housekeeper - cleanup stale dashboard temp state

=head1 SYNOPSIS

  use Developer::Dashboard::Housekeeper;

  my $housekeeper = Developer::Dashboard::Housekeeper->new( paths => $paths );
  my $summary = $housekeeper->run;

=head1 DESCRIPTION

This module removes stale dashboard-owned temp artefacts from the shared temp
area. It currently targets hashed runtime state roots under
F</tmp/E<lt>userE<gt>/developer-dashboard/state/>, oversized Ajax payload temp
files created under F</tmp/>, file-backed runtime result payloads created
under F</tmp/dashboard-result-*>, and configured collector log transcripts
that exceed their declared retention windows. Aged, non-active state roots are
removed only after a recursive record census finds no live process holder. A
live proven or unproven PID, an unreadable state record, or an unknown
collector-supervisor state keeps the complete root unchanged.

Temp-file candidates are found by listing the system temp directory and keeping
the entries whose names carry a dashboard-owned prefix. That listing is the
containment boundary: no candidate can name a path outside the temp directory,
whatever characters the temp path itself contains. A shell-glob pattern built
from the temp path is deliberately not used, because the built-in C<glob> splits
on whitespace and honours backslash escapes, so a temp path shaped like a
typical Windows one both hid the real temp files and produced relative patterns
that resolved against the process working directory. A temp directory that is
absent yields an empty scan; one that exists and cannot be read raises an error
rather than reporting an empty scan.

=head1 METHODS

=head2 new

  my $keeper = Developer::Dashboard::Housekeeper->new( paths => $paths );

Takes the required paths registry and returns the housekeeper over it. A
missing registry dies.

=head2 run

  my $summary = $keeper->run(%args);

Removes stale dashboard temp state and dashboard-owned temp files, rotates
collector logs and sweeps expired sessions. Min_age_seconds is how old a
thing must be before it is removed, 3600 by default, and anything that is
not a non-negative integer dies. Now_epoch fixes the clock for the log
rotation, and a true dry_run reports what a real run would scan, remove and
rotate without removing a cleanup target, rotating log contents or deleting
a session record. That is the whole guarantee: the lookups on the way can
still create state directories and runtime records, and log rotation opens
its lock file before the dry-run check, so a dry run is not disk-silent. Returns a hash
reference: ok, happened_at, the age and dry-run flag used, scanned counts by
kind, removed items and their count, and retained state-root paths with the
reason each root was kept.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module is the cleanup service for dashboard-owned temp artefacts. It keeps
the shared temp state area from filling up with dead runtime roots and removes
leftover oversized Ajax payload files plus stale runtime result temp files once
they are old enough to be considered abandoned. It also enforces configured
collector log retention through the same built-in housekeeper path.

=head1 WHY IT EXISTS

It exists because state was intentionally moved out of the persistent runtime
tree and into F</tmp/> so reboot cleanup could discard stale state safely.
Without a runtime-owned cleanup pass, repeated project-layer work and test runs
can still accumulate dead hashed state directories and orphaned temp payload
files between reboots, while collector transcript logs can also grow without a
separate retention pass.

=head1 WHEN TO USE

Use this file when changing temp-state layout, stale-state retention rules, or
the built-in cleanup command and collector that keep the shared temp area tidy,
including collector log rotation policy.

=head1 HOW TO USE

Construct it with the active path registry, then call C<run>. The result is a
hash reference that reports what was scanned, removed and retained. Collector
definitions can add C<rotation> or C<rotations> with C<lines>,
C<minutes>/C<minute>, C<hours>/C<hour>, C<days>/C<day>, C<weeks>/C<week>, and
C<months>/C<month> retention values for housekeeper-managed transcript
rotation. Pass C<< dry_run => 1 >> to C<run> to get the same summary shape
back - the same items reported as scanned/removed/retained/rotated - without anything
actually being removed, rotated, or unlinked on disk.

=head1 WHAT USES IT

It is used by the built-in C<d2 housekeeper> command and by the built-in
C<housekeeper> collector job that runs through the normal collector runtime.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::Housekeeper -e 1

Compile-load the module directly from a source checkout.

Example 2:

  d2 housekeeper

Run the built-in command path and print the JSON cleanup summary.

Example 3:

  d2 collector run housekeeper

Run the built-in housekeeper collector through the collector runtime and store
its output like any other managed collector.

Example 4:

  prove -lv t/05-cli-smoke.t t/07-core-units.t

Recheck the focused CLI and unit regressions that cover this cleanup module and
its built-in command surface.


=for comment FULL-POD-DOC END

=cut
