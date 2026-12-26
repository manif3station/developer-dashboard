package Developer::Dashboard::Housekeeper;

use strict;
use warnings;

our $VERSION = '6.59';

use Encode qw(decode encode FB_CROAK);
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
# reports the judgement of what a real run would scan/hold/remove/rotate,
# removing and rotating nothing; it still ensures the state base and
# roots and runtime.json, the sessions root and the log lock, refusals
# are only met on a real run, and the preview is no promise.
# Output: hash reference summary with scan counts and removed item details.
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

    my $held = [];
    my @faults;
    # Issue 573: a config nobody can load loses no whole run. The
    # preflight loaded the merged config unguarded before any stage,
    # so one unparseable config.json - a file only the collector-log
    # stage needs - died with no state root, no temp file and no
    # expired session collected and no report to say so. The load is
    # judged alone now, whatever it dies of: unparseable JSON, an
    # unsupported collector mode, a bad multiple value, storage
    # refusing the read. The fault stands in the report under
    # config, ok false, the collector-log stage alone does not run,
    # and every cleanup that needs no config - state roots, temp
    # files, the expired-session sweep - is done and named as usual.
    # Never silent whole loss, never silent success over a config
    # nobody could read.
    my $jobs = eval { $self->_config->collectors || [] };
    if ( !defined $jobs ) {
        my $fault = $@ || "the merged config could not be loaded, without a reason\n";
        _rethrow_collector_timeout($fault);
        $fault =~ s/\s+\z//;
        push @faults, { kind => 'config', fault => "the merged config could not be loaded, so no collector log was rotated: $fault" };
    }
    else {
        # Issue 573: a rotation nobody can honour loses no whole
        # run, whatever shape the fault takes. An unsupported key
        # is no stated retention at all; a supported key stating a
        # value nobody can honour - weeks "soon" - and a rotation
        # that is no hash at all are the same seat: that job's
        # fault in the report, in words exactly as explicitly as
        # the old death named it, never a death before every stage
        # losing the state roots, the temp files, the expired
        # sessions and the report. That job's log alone is not
        # rotated, ok is false, and the cleanup that needs no
        # rotation is done and named as usual.
        my @honourable;
        for my $job ( @{$jobs} ) {
            if ( ref($job) ne 'HASH' || !$job->{name} ) { push @honourable, $job; next; }
            my $name = $job->{name};
            my ($bad_shape) = grep { exists $job->{$_} && ref( $job->{$_} ) ne 'HASH' } qw(rotation rotations);
            if ($bad_shape) {
                push @faults, { kind => 'collector-logs',
                    fault => "collector $bad_shape for $name must be a hash of retention values, so no log was rotated for $name" };
                next;
            }
            my $rotation = $self->_collector_rotation($job);
            if ( !keys %{$rotation} ) { push @honourable, $job; next; }
            my $judged = eval { $self->_collector_store->_normalize_rotation( $name, $rotation ); 1 };
            if ($judged) { push @honourable, $job; next; }
            my $fault = $@ || "the collector rotation for $name could not be judged, without a reason\n";
            _rethrow_collector_timeout($fault);
            $fault =~ s/\s+\z//;
            push @faults, { kind => 'collector-logs', fault => "$fault, so no log was rotated for $name" };
        }
        $jobs = \@honourable;
    }
    # Issue 573: no stage loses the report. Each stage records its
    # removals into the report as they happen and is guarded alone, so
    # a refusal in any one - a temp unlink storage refuses after a
    # real state removal, a rotation fault - leaves the cleanup done
    # named, the fault named beside it, ok false, and the later stages
    # still run. Never cleaned and lost, never silent success.
    my @stages = (
        [ 'state-roots', sub { $self->_cleanup_state_roots( min_age_seconds => $min_age_seconds, scanned => $scanned, dry_run => $dry_run, held => $held, removed_sink => $removed ) } ],
        [ 'temp-files', sub { $self->_cleanup_temp_files( min_age_seconds => $min_age_seconds, scanned => $scanned, dry_run => $dry_run, removed_sink => $removed ) } ],
        ( defined $jobs ? [ 'collector-logs', sub { $self->_rotate_collector_logs( jobs => $jobs, scanned => $scanned, now_epoch => $args{now_epoch}, dry_run => $dry_run, removed_sink => $removed ) } ] : () ),
    );
    for my $stage (@stages) {
        my $done = eval { $stage->[1]->(); 1 };
        next if $done;
        my $fault = $@ || "the $stage->[0] stage failed without a reason\n";
        _rethrow_collector_timeout($fault);
        $fault =~ s/\s+\z//;
        push @faults, { kind => $stage->[0], fault => $fault };
    }
    # Issue 573: the expired-session sweep asks the strict session roots,
    # so beside a layer storage cannot judge it dies loud - after the
    # removals above have really happened. Unguarded, the whole report
    # died with it and the operator was told cleanup failed over a tree
    # already cleaned, with nothing anywhere saying what went. The sweep
    # resolves every root before it unlinks anything, so a death here
    # means no session was touched: the cleanup that can be done stands
    # in the report, the fault is named in it in words, ok is false, and
    # no session is counted as collected. Never cleaned and lost, and
    # never silent success over a layer nobody could judge. A standing
    # session name that is no regular file, a fifo above all, or one
    # storage cannot judge is the sweep's own fault beside its work,
    # never an open that hangs the run and never a silent skip: the
    # record is left standing and named where no record stands behind
    # the name, the expired sessions beside it are collected and
    # counted as collected, and ok is false.
    my @session_faults;
    my $swept = eval { $self->_sweep_expired_sessions( dry_run => $dry_run, faults => \@session_faults ) };
    push @faults, map { { kind => 'expired-sessions', fault => $_ } } @session_faults;
    if ( defined $swept ) {
        $scanned->{expired_sessions} = $swept;
    }
    else {
        my $fault = $@ || "the expired-session sweep failed without a reason\n";
        _rethrow_collector_timeout($fault);
        $fault =~ s/\s+\z//;
        push @faults, {
            kind  => 'expired-sessions',
            fault => $fault,
        };
    }

    return {
        ok               => @faults ? 0 : 1,
        happened_at      => _now_iso8601( tz => "utc" ),
        min_age_seconds  => $min_age_seconds + 0,
        dry_run          => $dry_run,
        scanned          => $scanned,
        removed          => $removed,
        removed_count    => scalar @{$removed},
        ( @{$held} ? ( held => $held ) : () ),
        ( @faults ? ( faults => \@faults ) : () ),
    };
}

# _rethrow_collector_timeout($fault)
# Lets the CollectorRunner timeout sentinel escape local report-building evals.
# Input: captured exception text.
# Output: no value; rethrows the timeout sentinel and returns for other faults.
sub _rethrow_collector_timeout {
    my ($fault) = @_;
    die $fault if defined $fault && $fault =~ /\A__COLLECTOR_TIMEOUT__\s*\z/;
    return;
}

# _sweep_expired_sessions(%args)
# Removes expired helper-session records through the session store so stale
# session files cannot accumulate unbounded between logins.
# Input: optional dry_run boolean, and an optional faults array reference
# the sweep's unjudgeable-record faults are pushed into in words.
# Output: count of expired session files removed (or that would be removed).
sub _sweep_expired_sessions {
    my ( $self, %args ) = @_;
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $self->{paths} );
    return $sessions->sweep_expired( dry_run => $args{dry_run}, faults => $args{faults} );
}

# _rotate_collector_logs(%args)
# Applies configured collector log retention rules through the collector storage layer.
# Input: scanned hash reference, optional now_epoch integer, optional dry_run
# boolean, and optional jobs array reference - the collectors the caller
# already loaded and judged, so a run never loads the merged config twice;
# absent, the config is loaded here as it always was.
# Output: list of collector-log rotation summary hash references.
sub _rotate_collector_logs {
    my ( $self, %args ) = @_;
    my @rotated;
    my $jobs = exists $args{jobs} ? $args{jobs} : $self->_config->collectors;
    for my $job ( @{ $jobs || [] } ) {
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
        if ($result) { push @rotated, $result; push @{ $args{removed_sink} }, $result if $args{removed_sink}; }
    }
    return @rotated;
}

# _cleanup_state_roots(%args)
# Removes stale hashed runtime state roots from the shared temp state tree.
# Input: min_age_seconds integer, scanned hash reference, optional dry_run
# boolean, and optional held array reference - an aged root storage cannot
# attribute or judge is pushed there, path and reason, instead of removed.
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
        my ( $verdict, $reason ) = $self->_state_root_verdict( $dir, $args{min_age_seconds} );
        if ( $verdict eq 'held' ) {
            push @{ $args{held} }, { kind => 'state-root', path => $dir, reason => $reason }
              if $args{held};
            next;
        }
        next if $verdict ne 'stale';
        my $item = $self->_remove_tree( $dir, 'state-root', dry_run => $args{dry_run} );
        push @removed, $item;
        push @{ $args{removed_sink} }, $item if $args{removed_sink};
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
        my $item = { kind => $kind, path => $path };
        push @removed, $item;
        push @{ $args{removed_sink} }, $item if $args{removed_sink};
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

# _state_root_verdict($dir, $min_age_seconds)
# Judges one hashed runtime state root for cleanup.
# Input: state root directory path and minimum-age integer.
# Output: 'stale' when the root should be removed, 'held' plus a reason in
# words when an aged root cannot be attributed or judged and must stand
# whole, or 'kept' for a root cleanup simply leaves alone.
sub _state_root_verdict {
    my ( $self, $dir, $min_age_seconds ) = @_;
    return 'kept' if !$self->_path_is_old_enough( $dir, $min_age_seconds );
    return 'kept' if $self->_state_root_has_live_collectors($dir);

    # Issue 573: no metadata is cannot-tell, never stale. An aged root
    # with no runtime.json, a corrupt one, or one recording no runtime
    # root was stale unconditionally, sessions included, even where the
    # real layer was looped, dangling or a dead mount - nobody could say
    # whose state it was, and the answer taken was deletion, ok true.
    # Each such root is held whole and named in the report so the
    # operator can judge the orphan; held silently for ever is no answer
    # either.
    my $metadata = eval { $self->_read_state_metadata($dir) };
    if ( !$metadata ) {
        return ( 'held', 'its runtime metadata stands but cannot be read, so nobody can say whose state it is' )
          if $@;
        my $file = File::Spec->catfile( $dir, 'runtime.json' );
        return ( 'held', 'its runtime metadata is corrupt or not a record, so nobody can say whose state it is' )
          if -f $file;
        return ( 'held', 'its runtime metadata name stands but cannot be judged, so nobody can say whose state it is' )
          if lstat $file;
        return ( 'held', 'no runtime metadata stands, so nobody can say whose state it is' );
    }
    my $runtime_root = $metadata->{runtime_root};
    return ( 'held', 'its runtime metadata records no runtime root, so nobody can say whose state it is' )
      if !defined $runtime_root || ref $runtime_root || $runtime_root eq '';

    # Issue 573: a recorded root that is no absolute path is
    # cannot-tell too. The writer records an absolute layer path,
    # only, so a bare name, blank space, a number or a relative
    # path is metadata it could never have written. Judging such
    # a name resolves it against whatever directory the collector
    # happens to stand in: absent there read as a layer confirmed
    # absent and deleted the whole aged root, sessions included,
    # while the same root judged from another directory could
    # stand. Held whole and named, exactly as the rootless ones;
    # no file test is ever made of a non-absolute recorded root.
    # On Windows the predicate answers in grades: a root-relative
    # name (one leading separator, no drive) and a drive-relative
    # one can read absolute while resolving against the collector
    # drive or directory - cell 47 transposed. Spelling alone
    # judges there: fully absolute is a drive with a separator, or
    # a UNC pair, nothing else.
    my $fully_absolute = $^O eq 'MSWin32'
      ? $runtime_root =~ m{\A(?:[A-Za-z]:[\\/]|[\\/]{2})}
      : File::Spec->file_name_is_absolute($runtime_root);
    return ( 'held', 'its runtime metadata records no absolute runtime root, so nobody can say whose state it is' )
      if !$fully_absolute;
    # Issue 573: cannot-tell is never stale. Tolerant discovery
    # skips a layer it cannot judge, so that layer's aged state
    # root is no active root, and one file test of the recorded
    # runtime root answers not-a-directory for a loop, a dangling
    # name and a dead mount alike - the whole root, sessions
    # included, went as routine cleanup in the same report whose
    # strict sweep named the layer unjudgeable. A root whose layer
    # storage cannot judge is held whole, and named like the
    # unattributable ones; only confirmed absence, or a standing
    # name judged perfectly well as no directory, is stale.
    return ( 'held', 'the layer its runtime metadata records cannot be judged by storage' )
      if $self->{paths}->path_unjudgeable($runtime_root);
    return -d $runtime_root ? 'kept' : 'stale';
}

# _state_root_is_stale($dir, $min_age_seconds)
# Checks whether one hashed runtime state root is old enough and no longer needed.
# Input: state root directory path and minimum-age integer.
# Output: boolean true when the state root should be removed.
sub _state_root_is_stale {
    my ( $self, $dir, $min_age_seconds ) = @_;
    my ($verdict) = $self->_state_root_verdict( $dir, $min_age_seconds );
    return $verdict eq 'stale' ? 1 : 0;
}

# _state_root_has_live_collectors($dir)
# Checks whether one state root still tracks any live managed collector process.
# Input: state root directory path.
# Output: boolean true when a collector pidfile still points at a live process.
sub _state_root_has_live_collectors {
    my ( $self, $dir ) = @_;
    my $collectors_root = File::Spec->catdir( $dir, 'collectors' );
    return 0 if !-d $collectors_root;
    opendir my $dh, $collectors_root or die "Unable to read $collectors_root: $!";
    while ( my $entry = readdir $dh ) {
        next if $entry eq '.' || $entry eq '..';
        next if $entry !~ /\.pid\z/;
        my $pidfile = File::Spec->catfile( $collectors_root, $entry );
        next if !-f $pidfile;
        open my $fh, '<', $pidfile or die "Unable to read $pidfile: $!";
        my $pid = <$fh>;
        close $fh or die "Unable to close $pidfile: $!";
        chomp $pid if defined $pid;
        next if !defined $pid || $pid !~ /\A\d+\z/;
        # DD-598: a bare kill(0,$pid) only proves SOME process holds this pid,
        # not that it is still the collector that recorded it - low pids are
        # reused quickly after a reboot, and an unrelated process inheriting a
        # dead collector's old pid made this return a false "still alive"
        # forever. Reuse CollectorRunner's already-established identity check
        # (pid namespace + env marker/process-title match) instead of
        # duplicating it, keyed off the collector name the pidfile is named for.
        # Issue 479: judged in the SCANNED root's own scope, read-only -
        # the current runtime's gate refused a neighbour's living loop
        # for naming the neighbour, and accepted the current runtime's
        # own collector named by a stale pidfile here.
        my ($name) = $entry =~ /\A(.*)\.pid\z/;
        if ( $name ne '' && $self->_collector_runner->_is_managed_loop_in_state_root( $pid, $name, $dir ) ) {
            closedir $dh;
            return 1;
        }
    }
    closedir $dh;
    return 0;
}

# _read_state_metadata($dir)
# Loads the runtime metadata recorded for one hashed state root.
# Input: state root directory path.
# Output: hash reference or undef when metadata is missing or unreadable.
sub _read_state_metadata {
    my ( $self, $dir ) = @_;
    my $file = File::Spec->catfile( $dir, 'runtime.json' );
    return if !-f $file;
    open my $fh, '<', $file or die "Unable to read $file: $!";
    local $/;
    my $raw = <$fh>;
    close $fh or die "Unable to close $file: $!";
    my $data = eval { json_decode_stored($raw) };
    return if !$data || ref($data) ne 'HASH';
    $data->{runtime_root} = _repaired_runtime_root( $data->{runtime_root} )
      if defined $data->{runtime_root} && !ref $data->{runtime_root};
    return $data;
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
that exceed their declared retention windows.

Temp-file candidates are found by listing the system temp directory and keeping
the entries whose names carry a dashboard-owned prefix. That listing is the
containment boundary: no candidate can name a path outside the temp directory,
whatever characters the temp path itself contains. A shell-glob pattern built
from the temp path is deliberately not used, because the built-in C<glob> splits
on whitespace and honours backslash escapes, so a temp path shaped like a
typical Windows one both hid the real temp files and produced relative patterns
that resolved against the process working directory. A temp directory that is
absent yields an empty scan; one that exists and cannot be read is named in
the report as a C<temp-files> fault with C<ok> false, never reported as an
empty scan, and the later stages still run.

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
its lock file before the dry-run check, so a dry run is not disk-silent.
Returns a hash reference: C<ok>, C<happened_at>, C<min_age_seconds> and
C<dry_run> as used, C<scanned> counts by kind - C<state_roots>,
C<ajax_temp_files>, C<result_temp_files>, C<collector_logs> and
C<expired_sessions> - the C<removed> items and their C<removed_count>.
Two further keys stand only where they have something to name. C<held>
names each aged state root storage could not attribute or judge, held
whole instead of removed, by kind, path and reason, so the operator can
judge the orphan; a held root alone leaves C<ok> true. C<faults> names
each stage that faulted - C<config>, C<state-roots>, C<temp-files>,
C<collector-logs> or C<expired-sessions> - beside its fault in words,
the later stages still run and the removals already done still named,
and C<ok> is false exactly where C<faults> stands. No stage fault loses
the report, and none is reported as silent success.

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
hash reference that reports what was scanned and what was removed. Collector
definitions can add C<rotation> or C<rotations> with C<lines>,
C<minutes>/C<minute>, C<hours>/C<hour>, C<days>/C<day>, C<weeks>/C<week>, and
C<months>/C<month> retention values for housekeeper-managed transcript
rotation. Pass C<< dry_run => 1 >> to C<run> to get the same summary shape
back - the same items reported as scanned/removed/rotated - without anything
actually being removed, rotated, or unlinked on disk; it still ensures
the state base and roots and F<runtime.json>, the sessions root and the
log lock, refusals are only met on a real run, and the preview is a
judgement, not a promise. The expired-session
sweep asks the strict session roots (issue 573): beside a layer storage
cannot judge it touches no session and the report still stands, naming the
removals that were done and the fault in C<faults>, with C<ok> false, rather
than dying whole after the cleanup or reporting silent success; every other
stage is guarded the same way, its removals recorded as they happen, so no
stage fault - a refused temp unlink, a rotation fault - loses the report.
Each fault stands in C<faults> under its stage name - C<config>,
C<state-roots>, C<temp-files>, C<collector-logs> or C<expired-sessions> -
C<ok> is false where any stage faulted, the later stages still run, and
C<held> and C<faults> stand in the report only where they have something to
name. A merged config nobody can load loses no whole run either: one
unparseable F<config.json>, an unsupported collector mode or any other load
fault stands in the report under C<config> at C<ok> false, the collector-log
stage alone does not run, and the cleanup that needs no config - state roots,
temp files, the expired-session sweep - is done and named as usual, never
silent whole loss and never silent success, at the real C<d2 housekeeper>
command included: the shared core defers its startup merged-config alias
loads for that command and the exact bulk revoke alone, neither
needing an alias set, so this
guarded load is the one that runs; config loading is tolerant nowhere
else and every other shared-core command still dies loud at startup over
a config nobody can load, the collector run of the housekeeper included;
help, version, a dedicated helper such as C<d2 jq> and a custom command
never load it. A standing session name that is no regular file, a fifo
above all, or one storage cannot judge hangs and loses nothing either:
judged before any open, left standing, named in the report where no
record stands behind the name, the expired sessions beside it collected
and counted, C<ok> false and the command non-zero; the name stands in
the fault only where no copy stands or cannot be judged in any deeper
root either, so a fifo shadowing a live deeper session prints the
whole bearer token nowhere, and a refused expired-session unlink is a
fault in words at C<ok> false, the record standing, its whole id
nowhere, and a corrupt or unreadable regular session record is never
silent success either: a fault in words at C<ok> false, unnamed, the
record standing - cleanup deletes nothing it cannot judge - the
expired sessions beside it collected. A rotation nobody can honour
loses no whole run, whatever its shape: an unsupported key, a
supported key stating an invalid value, or a rotation that is no hash
at all is that job's fault under C<collector-logs> at C<ok> false, in
words exactly as explicitly as a death would name it, that job's log
alone not rotated, the cleanup that needs no rotation done and named. An expired
session copy in the write-target root is left governing, and not counted in
a dry run, where another copy stands in a deeper root - a corrupt one
included - or storage cannot judge it: routine cleanup neither serves the
deeper copy again nor reaches into an inherited store, and a sole expired
session is collected exactly as before.
On Windows a recorded root is fully absolute by spelling alone, a drive
with a separator or a UNC pair: a root-relative or drive-relative name is
held, never judged against the collector drive. An aged state
root whose recorded layer storage cannot judge is likewise held whole, sessions
standing, never removed as stale: only confirmed absence, or a standing name
judged as no directory, is stale. No metadata is cannot-tell too: an aged root
with no F<runtime.json>, a corrupt or unreadable one, one recording no
runtime root, or one recording no absolute runtime root - a bare name, blank
space, a number or a relative path, none of which the writer can have
written, and never judged against the collector directory - is held whole,
never deleted unconditionally, and every held root
stands in the report under C<held>, path and reason, so the operator can judge
the orphan - held silently for ever is no answer either.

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
