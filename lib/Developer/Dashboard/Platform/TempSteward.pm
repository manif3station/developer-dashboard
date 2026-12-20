package Developer::Dashboard::Platform::TempSteward;

use strict;
use warnings;

our $VERSION = '6.59';

use Errno qw(EPERM);
use File::Path qw(remove_tree);
use File::Spec;
use Time::HiRes ();

# Developer::Dashboard::Platform::TempSteward - the product-side
# steward for the platform layer's own temporary directories.
#
# Issue 324's harness steward (Local::TempSteward) releases the
# test harness's temporary directories when a run ends abnormally,
# but the harness cannot hook product code, so the platform
# layer's own temporary directories - the Java build and source
# roots, the Maven classpath directory and the Windows ACL probe
# directory - stood outside that arrangement, covered only by the
# machine-side guard. This module is the product's half of the
# same arrangement, in the same shape:
#
# - Every registered directory is recorded in the same registry
#   the harness steward established, under the temp root, in the
#   same entry format (path, owner pid, owner process start time
#   - the pair a recycled pid cannot fake), under the same entry
#   filename scheme, so either steward's sweep reads the other's
#   entries correctly.
# - Each registering process starts one steward process, spawned
#   through the GoRoutine engine under the same discipline as the
#   harness's: an environment flag keeps a steward child from
#   starting another steward, the started flag is set only after
#   a successful spawn, and the spawn is eval-guarded so a failure
#   here never breaks the caller's own work. The steward watches
#   its owner's life: when the owner dies, by any signal or a
#   plain exit, the steward releases the owner's registered
#   directories. No process is ever signalled (issue 479): a
#   descriptor holder was never spawned here and nothing proves
#   it the dead owner's own, so a held directory stands with
#   its entry until no holder does, and only a validated own
#   temp path is ever removed (see _validated_temp_path).
# - Registration also sweeps: an entry whose directory is gone is
#   dropped, and an entry whose owner is dead is released on the
#   spot - the backstop for the case where a whole process group,
#   steward included, was killed together.
# - The sweep is scoped per suite (issue 381), in the same shape
#   as the harness steward's: every entry records the registering
#   process's working root, and a registration releases only
#   dead-owner entries from its own scope, so two suites sharing
#   the registry never reap each other's directories. An entry
#   with no recorded scope predates the scoping and keeps the
#   standing behaviour: any sweep may reap it. The steward's own
#   release and the sweep alike leave a held directory
#   standing for the owner's own suite's next registration
#   sweep to retry once it is unheld.
#
# One deliberate difference from the harness steward: there is no
# file cap. The harness caps fixture logs while a run lives;
# product directories hold build inputs and outputs, and
# truncating one mid-build would be a behaviour change on the
# normal path, which issue 333 forbids. Registration itself
# changes nothing on the normal path either: the File::Temp
# cleanup still happens first, and the steward's later release of
# the same path is a no-op.

my $POLL = 0.25;

my $STEWARD_STARTED_FOR;

sub registry_root {
    return File::Spec->catdir( File::Spec->tmpdir, 'dd-harness-temp-registry' );
}

sub _entry_file {
    my ($dir) = @_;
    # The filename carries a digest of the path, not the path
    # itself: a sanitised long path can exceed the filesystem's
    # name limit, and registration then failed silently, leaving
    # that directory unmonitored (the harness steward's Q claim 3,
    # PR 336 - the same scheme, so the shared registry stays
    # uniform).
    require Digest::MD5;
    return File::Spec->catfile( registry_root(),
        'e-' . Digest::MD5::md5_hex($dir) . "-$$" );
}

# The entry record is line-based, so the path and scope values
# are written percent-encoded and decoded on read, in the same
# shape as the harness steward's (issue 381, the line-safety
# follow-up): a value carrying a literal newline would
# otherwise be written across two lines and read back as only
# its first line, and a release acts on the path it reads back.
# The decoding applies only to entries carrying the format
# marker the writer stamps in (format=percent-1): entries
# written before the line-safe format stand in the raw form,
# and decoding one of those would read a raw path carrying a
# %HH sequence as a different directory.
sub _encode_entry_value {
    my ($value) = @_;
    return $value if !defined $value;
    $value =~ s/%/%25/g;
    $value =~ s/\n/%0A/g;
    $value =~ s/\r/%0D/g;
    return $value;
}

sub _decode_entry_value {
    my ($value) = @_;
    return $value if !defined $value;
    $value =~ s/%([0-9A-Fa-f]{2})/chr( hex($1) )/ge;
    return $value;
}

sub _read_entry {
    my ($file) = @_;
    open my $fh, '<', $file or return undef;
    my %entry;
    while ( my $line = <$fh> ) {
        chomp $line;
        $entry{$1} = $2 if $line =~ /\A(format|path|pid|starttime|scope)=(.*)\z/;
    }
    close $fh;
    if ( defined $entry{format} && $entry{format} eq 'percent-1' ) {
        $entry{path}  = _decode_entry_value( $entry{path} )  if defined $entry{path};
        $entry{scope} = _decode_entry_value( $entry{scope} ) if defined $entry{scope};
    }
    # Entry validation, as the harness steward's: a pid or start
    # time that is not digits is no entry at all, so a corrupt pid
    # can never reach kill() in _owner_alive.
    return undef if !defined $entry{pid} || $entry{pid} !~ /\A\d+\z/;
    return undef if defined $entry{starttime} && $entry{starttime} !~ /\A\d+\z/;
    return ( $entry{path} && $entry{pid} ) ? \%entry : undef;
}

# Issue 580: registry scans read the directory, never glob.
# Core glob splits its pattern on whitespace and reads
# metacharacters in it, so a temp root containing a space (or
# brackets) made every glob scan - entries, aged prune, dead
# steward logs, the END drop - see nothing at all, on exactly
# the boxes whose temp path carries one. The pattern judges
# the bare name only; order is readdir order, which no caller
# depends on (every loop is per-file independent).
sub _registry_files {
    my ($pattern) = @_;
    my $root = registry_root();
    opendir my $dh, $root or return ();
    my @names = grep { /$pattern/ } readdir $dh;
    closedir $dh;
    return map { File::Spec->catfile( $root, $_ ) } @names;
}

sub _entries {
    my @entries;
    for my $file ( _registry_files(qr/\Ae-/) ) {
        my $entry = _read_entry($file);
        push @entries, [ $file, $entry ] if $entry;
    }
    return @entries;
}

# The process start time from /proc, read by splitting the field
# list after the LAST closing parenthesis: the comm field may
# itself contain parentheses, and the fields are only true after
# the real one.
sub _starttime {
    my ($pid) = @_;
    open my $fh, '<', "/proc/$pid/stat" or return undef;
    my $stat = <$fh>;
    close $fh;
    return undef if !defined $stat;
    my $idx = rindex( $stat, ')' );
    return undef if $idx < 0;
    my @fields = split ' ', substr( $stat, $idx + 1 );
    return $fields[19];
}

# Issue 580: the native layer probe, cached. Load is split
# from call on purpose: one eval around both (master's shape)
# read a WAIT_FAILED croak from the sighted call as an absent
# layer and fell back to bare kill(0), the circular wait this
# ticket exists to close. The probe answers sighted or blind
# with the failure reason kept; the call itself then stands
# outside any eval, so its croak propagates.
my $NATIVE_WATCH;          # 1 sighted, else the failure reason
my $NATIVE_WATCH_WARNED;

sub _native_watch {
    return $NATIVE_WATCH if defined $NATIVE_WATCH;
    my $loaded = eval { require Developer::Dashboard::GoRoutine; 1 };
    if ( !$loaded ) {
        my $reason = $@ // 'unknown failure';
        $reason =~ s/\s+\z//;
        return $NATIVE_WATCH = $reason eq '' ? 'unknown failure' : $reason;
    }
    return $NATIVE_WATCH = 1;
}

sub _native_sighted {
    my $watch = _native_watch();
    return $watch eq '1' ? 1 : 0;
}

# A sweep that can get no verdict says so once, not once per
# entry per registration: the directories stand unmonitored
# or unjudged, and that is worth one loud line, never a flood
# and never silence.
sub _warn_no_verdict_once {
    my ($reason) = @_;
    return if $NATIVE_WATCH_WARNED;
    $NATIVE_WATCH_WARNED = 1;
    $reason //= 'no verdict';
    $reason =~ s/\s+\z//;
    warn "TempSteward native watch gave no verdict, nothing released on a guess: $reason\n";
    return;
}

sub _owner_alive {
    my ( $pid, $starttime ) = @_;

    # Issue 580: this sub is the choke point, so the pid is
    # judged here whatever a caller already checked. A
    # non-numeric pid numifies (abc to the process group, a
    # tail to this process), and one past INT_MAX - the bound
    # the XS itself carries - truncates in a pid_t or DWORD
    # cast, 4294967295 to pid -1. Refused is a returned 0,
    # never a death inside kill and never a guessed process.
    return 0
      if !defined $pid || $pid !~ /\A\d+\z/ || $pid < 1 || $pid > 2147483647;

    # Issue 479, proof 1239: bare kill(0) on Windows answers
    # yes for an exited process whose object lingers while a
    # handle to it is held, so a steward whose owner died
    # under a parent still holding that handle watched a dead
    # owner for ever. The native check asks the process
    # object's signalled state instead; access denied still
    # reads alive there. Issue 580 closes the rest of that
    # road: an unavailable native layer refuses loudly rather
    # than falling back to kill(0), a WAIT_FAILED croak from
    # the sighted call propagates, a call answering nothing
    # refuses too, and kill(0) is never the authority.
    if ( $^O eq 'MSWin32' ) {
        die "TempSteward native watch unavailable, no liveness verdict guessed: "
          . _native_watch() . "\n"
          if !_native_sighted();
        my $running = Developer::Dashboard::GoRoutine::process_running($pid);
        die "TempSteward native watch answered nothing for pid $pid, "
          . "no liveness verdict guessed\n"
          if !defined $running;
        return 0 if !$running;

        # The spawn-registry hole: process_running answers 1
        # for a child this process spawned and has not waited
        # on, exited or not (the POSIX zombie shape), so a
        # sweep in a parent that spawned the dead owner would
        # read it alive for ever. The signalled state is the
        # second question. Its croak beside running=1 is not
        # evidence - a denied pid 4 croaks there exactly - so
        # only a plain exited answer ends the life, and denied
        # stays alive.
        my $exited = eval {
            Developer::Dashboard::GoRoutine::process_exited($pid);
        };
        return 0 if $exited;
    }
    elsif ( !kill( 0, $pid ) ) {

        # Issue 580: EPERM is existence, not identity, and
        # never a death. $! is judged immediately, nothing
        # between the kill and the read; a denied owner falls
        # through to the start-time comparison below, so a
        # denied recycled pid is still refused where /proc can
        # be read, and the alive fallback stands where it
        # cannot. No exited question here: a denied pid is not
        # this process's child to wait on.
        return 0 if $! != EPERM;
    }
    else {
        # A POSIX zombie answers kill(0) until waited on, the
        # same spawned-unwaited hole as the Windows registry.
        # Where the native layer stands, its non-reaping
        # exited answer ends that life; where it does not, the
        # standing POSIX evidence is the whole answer, as it
        # was before the native layer was asked at all.
        if (_native_sighted()) {
            my $exited = eval {
                Developer::Dashboard::GoRoutine::process_exited($pid);
            };
            return 0 if $exited;
        }
    }
    return 1 if !defined $starttime;
    my $now = _starttime($pid);
    return 1 if !defined $now;    # cannot read /proc: the watch is the evidence
    return $now eq $starttime ? 1 : 0;
}

# One liveness verdict for a sweep, or no verdict at all.
# Register never breaks its caller: a blind native layer or a
# WAIT_FAILED croak is no verdict for that entry - the
# directory and its record stand, nothing is guessed - while
# _owner_alive itself and the steward keep the loud refusal.
sub _sweep_verdict {
    my ( $pid, $starttime ) = @_;
    my $alive = eval { _owner_alive( $pid, $starttime ) };
    if ( my $reason = $@ ) {
        _warn_no_verdict_once($reason);
        return undef;
    }
    return $alive;
}

sub _holders {
    my ($dir) = @_;
    my %holders;
    return () if !-d '/proc';
    for my $fd ( glob('/proc/[0-9]*/fd/*') ) {
        my $target = readlink $fd;
        next if !defined $target;
        $target =~ s/ \(deleted\)\z//;
        next if $target ne $dir && $target !~ /^\Q$dir\E\//;
        # Each holder is captured with its start time, so the
        # answer names the process that was scanned, not a pid
        # recycled since. Nobody here is ever signalled (see
        # _release).
        $holders{$1} = _starttime($1) if $fd =~ m{/proc/(\d+)/fd/};
    }
    delete $holders{$$};
    return %holders;
}

# A canonical form for path comparison only: symlinks resolved
# (so a symlinked TMPDIR and the directory File::Temp made
# under it still compare as parent and child), separators
# unified, and case folded where the filesystem folds it.
sub _canonical_path {
    my ($path) = @_;
    require Cwd;
    my $abs = Cwd::abs_path($path);
    return undef if !defined $abs || $abs eq '';
    $abs =~ s{\\}{/}g;
    $abs =~ s{/\z}{} if length $abs > 1;
    return $^O eq 'MSWin32' ? lc $abs : $abs;
}

# Issue 479: the only directory a release may remove. The
# registry is shared and its entries are plain files, so an
# entry is a claim, never proof on its own: the file must be
# the one the writer scheme names for exactly this path and
# owner pid (e-<digest of the path>-<pid>), the entry file and
# the directory must belong to this effective user where the
# platform reports an owner, the directory must not be a
# symlink, and canonically it must be a direct child of the
# temp root the registry itself stands in, never the registry
# - which is the shape of every directory this steward
# registers (a File::Temp directory under the temp root; a
# harness entry outside that shape is the harness steward's
# to reap, never this one's) and
# of nothing a forged or corrupt entry can widen it to: a
# home, a checkout or a nested path named in an entry is
# refused, entry and tree alike left standing. A same-user
# writer is not a boundary this can draw - that user could
# remove its own temp directory directly - so what the gate
# closes is the confused deputy: another user's entry, an
# arbitrary path, and (in _release) any signal at all.
# Input: the entry file and its parsed entry.
# Output: the canonical directory, or undef when refused.
sub _validated_temp_path {
    my ( $file, $entry ) = @_;
    return undef if !$file || !$entry || $entry->{pid} <= 1;
    require Digest::MD5;
    my $name = ( File::Spec->splitpath($file) )[2];
    return undef
      if $name ne 'e-' . Digest::MD5::md5_hex( $entry->{path} ) . '-' . $entry->{pid};
    return undef if -l $entry->{path} || !-d $entry->{path};
    if ( $^O ne 'MSWin32' ) {
        my @file_stat = stat $file;
        my @dir_stat  = stat $entry->{path};
        return undef
          if !@file_stat || !@dir_stat
          || $file_stat[4] != $> || $dir_stat[4] != $>;
    }
    my $dir = _canonical_path( $entry->{path} );
    my $tmp = _canonical_path( File::Spec->tmpdir );
    return undef if !defined $dir || !defined $tmp;
    my $prefix = $tmp eq '/' ? '' : $tmp;
    return undef if $dir !~ m{\A\Q$prefix\E/([^/]+)\z};
    return $1 eq 'dd-harness-temp-registry' ? undef : $dir;
}

# Issue 479: a release signals nobody. A process found holding
# a descriptor inside the directory was never spawned by this
# steward and no record proves it the dead owner's own - a
# compiler the owner left, an editor, a tail and a stranger
# read identically in /proc, and the owner being dead is
# exactly when parentage can no longer prove it either. So
# holders are named in the answer, never ended, and a held
# directory stands with its entry for a later sweep, the same
# leave-standing rule the steward's own release already kept
# (issue 381); the sweep no longer escalates where the steward
# would not. Where /proc offers no holder scan (macOS, Windows)
# no holder can be named and the validated tree removal is the
# whole release, as it was. Only the validated entry file goes
# with the tree, and only once the tree is gone.
# Input: the entry file and its parsed entry, its owner already
#        judged dead and its scope already judged the caller's.
# Output: a hashref naming the outcome - released, refused, or
#         held with the holder pids.
sub _release {
    my ( $file, $entry ) = @_;
    return { refused => 1 } if !$file || !$entry;
    if ( !-d $entry->{path} ) {
        unlink $file;
        return { released => 1 };
    }
    my $dir = _validated_temp_path( $file, $entry );
    return { refused => 1 } if !defined $dir;
    my %holders = _holders($dir);
    %holders = ( %holders, _holders( $entry->{path} ) )
      if $entry->{path} ne $dir;
    return { held => [ sort { $a <=> $b } keys %holders ] } if %holders;
    remove_tree($dir);
    remove_tree($dir) if -d $dir;
    return { held => [] } if -d $dir;
    unlink $file;
    return { released => 1 };
}

# The scope a registration acts for: the calling process's
# working root, canonicalised - the identity a suite's runs
# share, as the harness steward's _scope computes it, so an
# entry written by either steward is scoped the same way.
sub _scope {
    require Cwd;
    my $cwd = Cwd::getcwd();
    return undef if !defined $cwd || $cwd eq '';
    my $abs = Cwd::abs_path($cwd);
    return defined $abs && $abs ne '' ? $abs : File::Spec->rel2abs($cwd);
}

sub _sweep {
    my ($scope) = @_;
    # Prune entry files the reader rejects, guarded by the file's
    # age as the harness steward's sweep is: a registration still
    # being written is momentarily partial, and its file is never
    # a minute old, so a live write is never taken.
    for my $file ( _registry_files(qr/\Ae-/) ) {
        next if _read_entry($file);
        my $mtime = ( stat $file )[9];
        unlink $file if defined $mtime && time() - $mtime > 60;
    }
    for my $pair ( _entries() ) {
        my ( $file, $entry ) = @$pair;
        if ( !-d $entry->{path} ) {
            unlink $file;
            next;
        }
        my $alive = _sweep_verdict( $entry->{pid}, $entry->{starttime} );
        next if !defined $alive || $alive;
        # Issue 381, as the harness steward's sweep: a
        # registration releases only its own suite's dead-owner
        # leftovers; another suite's scoped entry is left
        # standing for its own suite's next registration, a
        # caller that cannot name its own scope skips every
        # scoped entry the same way, and an entry with no
        # recorded scope keeps the standing behaviour - any
        # sweep may reap it.
        next if defined $entry->{scope} && ( !defined $scope || $entry->{scope} ne $scope );
        _release( $file, $entry );
    }
    # Steward error logs of dead owners are dropped with them
    # (the name carries the owner's pid, as _ensure_steward
    # writes it), judged by the same watch, never bare
    # kill(0): a handle standing on the dead owner kept its
    # log for ever (issue 580). No start time stands for a
    # log, so a recycled pid keeps a stale log standing -
    # bounded litter, never a wrong release. No verdict, no
    # guess: the log stands.
    for my $err ( _registry_files(qr/\Asteward-.*\.err\z/) ) {
        next if $err !~ /steward-(\d+)\.err\z/;
        my $alive = _sweep_verdict( $1, undef );
        unlink $err if defined $alive && !$alive;
    }
    return;
}

END {
    # A normal exit drops this process's own entries: the
    # File::Temp cleanup removes the directories themselves in
    # the same exit sequence, and an entry left standing would
    # name a gone directory until some later registration's sweep
    # pruned it - the normal path must leave nothing behind, the
    # pins hold it to exactly that. Entries are matched on the
    # recorded owner pid, so a forked child's exit never drops
    # its parent's registrations. An abnormal end never reaches
    # here; the steward covers those.
    my $root = registry_root();
    if ( -d $root ) {
        for my $file ( _registry_files(qr/\Ae-/) ) {
            my $entry = _read_entry($file);
            next if !$entry || $entry->{pid} != $$;
            my $mine = _starttime($$);
            next
              if defined $mine && defined $entry->{starttime}
              && $entry->{starttime} ne $mine;
            unlink $file;
        }
    }
}

sub register {
    my ($dir) = @_;
    return if !defined $dir || !-d $dir;
    my $root = registry_root();
    if ( !-d $root ) {
        # A racing process may create the root between the check
        # and the mkdir; only a root that is still absent after a
        # failed mkdir is a reason to give up.
        if ( !mkdir $root ) {
            return if !-d $root;
        }
    }
    my $scope = _scope();
    _sweep($scope);
    my $file = _entry_file($dir);
    if ( open my $fh, '>', $file ) {
        print {$fh} "format=percent-1\n";
        print {$fh} 'path=' . _encode_entry_value($dir) . "\n";
        print {$fh} "pid=$$\n";
        my $starttime = _starttime($$);
        print {$fh} "starttime=$starttime\n" if defined $starttime;
        print {$fh} 'scope=' . _encode_entry_value($scope) . "\n" if defined $scope;
        close $fh;
    }
    _ensure_steward();
    return;
}

sub _ensure_steward {
    return if $ENV{DD_PRODUCT_STEWARD_CHILD};
    return if $STEWARD_STARTED_FOR && $STEWARD_STARTED_FOR == $$;
    my $module_path = $INC{'Developer/Dashboard/Platform/TempSteward.pm'} or return;
    my $lib_dir     = $module_path;
    $lib_dir =~ s{/Developer/Dashboard/Platform/TempSteward\.pm\z}{};
    $lib_dir = File::Spec->rel2abs($lib_dir);
    my $err = File::Spec->catfile( registry_root(), "steward-$$.err" );

    # Issue 580: a blind box starts no steward. The require
    # here stood unguarded, so an unavailable native layer
    # died inside the caller's registration; the directory is
    # recorded, one loud line names it unmonitored, and the
    # caller's own work stands. No steward can be spawned
    # through a module that will not load in any case.
    if ( !_native_sighted() ) {
        _warn_no_verdict_once( _native_watch() );
        return;
    }
    my $starttime = _starttime($$) // '';
    # The started flag is set only after a successful spawn: a
    # spawn that fails or throws leaves the flag unset, so the
    # next registration retries instead of the process's
    # directories going unmonitored for its lifetime. The spawn is
    # eval-guarded for the same reason - a failure here must never
    # break the caller's own work.
    my $pid = eval {
        Developer::Dashboard::GoRoutine::spawn(
            [   $^X, "-I$lib_dir",
                '-MDeveloper::Dashboard::Platform::TempSteward', '-e',
                'Developer::Dashboard::Platform::TempSteward::steward_main()' ],
            {   env => {
                    %ENV,
                    DD_PRODUCT_STEWARD_CHILD        => 1,
                    DD_PRODUCT_STEWARD_OWNER_PID    => $$,
                    DD_PRODUCT_STEWARD_OWNER_STARTTIME => $starttime,
                },
                stdout => $err,
                stderr => $err,
            } );
    };
    $STEWARD_STARTED_FOR = $$ if $pid;
    return;
}

sub steward_main {
    # Both environment values are validated where they are read,
    # as the registry entries are: a non-digit owner pid is
    # treated as absent, so the steward exits without acting
    # rather than dying inside the liveness check; a non-digit
    # start time is treated as absent, so liveness falls back to
    # existence alone and can never manufacture a death for a
    # live owner.
    my $owner_pid = $ENV{DD_PRODUCT_STEWARD_OWNER_PID};
    $owner_pid = undef if !defined $owner_pid || $owner_pid !~ /\A\d+\z/;
    return if !$owner_pid;
    my $owner_starttime = $ENV{DD_PRODUCT_STEWARD_OWNER_STARTTIME};
    $owner_starttime = undef
      if !defined $owner_starttime || $owner_starttime !~ /\A\d+\z/;
    while (1) {
        if ( !_owner_alive( $owner_pid, $owner_starttime ) ) {
            for my $pair ( _entries() ) {
                my ( $file, $entry ) = @$pair;
                next if $entry->{pid} != $owner_pid;
                # Issue 479: the pid alone is not the owner. Where
                # both the steward and the entry carry a start
                # time they must agree, so an entry a recycled
                # pid registered after the owner's death is never
                # this steward's to release.
                next
                  if defined $owner_starttime && defined $entry->{starttime}
                  && $entry->{starttime} ne $owner_starttime;
                # Issue 381, as the harness steward: a directory
                # still held when its owner dies is the suite's
                # living work standing in it, not the dead owner's
                # leftover. _release leaves a held directory
                # standing (and signals nobody, issue 479); the
                # owner's own suite's next registration sweep
                # retries it once no holder stands.
                _release( $file, $entry );
            }
            return;
        }
        Time::HiRes::sleep($POLL);
    }
}

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::Platform::TempSteward - the product-side steward for the platform layer's temporary directories

=head1 SYNOPSIS

  use Developer::Dashboard::Platform::TempSteward ();

  my $dir = tempdir( CLEANUP => 1 );
  Developer::Dashboard::Platform::TempSteward::register($dir);

=head1 DESCRIPTION

Plain functions, nothing exported. C<register> is the call a product process
makes: it records one temporary directory in the shared registry with the calling
process's pid, its start time and its suite scope, sweeps its own suite's
dead-owner entries still standing, and starts that process's one steward. A
directory that is not there is ignored, and a spawn failure never breaks the
caller's own work. Owner liveness is judged by exit state through the native
watch, never by process-object existence: an exited owner with a handle still
standing, or spawned and unwaited, reads dead, access denied reads alive
without dropping start-time identity, and a non-numeric or oversized pid is
refused. Where the native layer is unavailable on Windows the watch refuses
loudly and guesses neither life nor death - registration records the
directory, prunes only what needs no verdict, starts no steward and never
breaks its caller, and a steward without the layer exits loudly releasing
nothing. Registry scans read the directory, so a temp root containing a space
is seen by every scan. Normal-exit cleanup is unchanged - the ordinary temporary
directory removal still happens first, and the steward's later release of the
same path is a no-op - so registration changes nothing on the normal path and
everything on the abnormal one.

=head1 FUNCTIONS

=head2 registry_root

Takes no argument and returns the shared registry directory under the system
temporary directory, the same one the harness steward established and in the same
entry format, so either steward's sweep reads the other's entries correctly.
Nothing is created.

  my $root = Developer::Dashboard::Platform::TempSteward::registry_root();

=head2 steward_main

The steward process body, run in the child C<register> spawns and not called by
product code. It reads its owner's pid and start time from the environment,
validating both where they are read: a non-digit pid is treated as absent and the
steward exits without acting, and a non-digit start time falls back to existence
alone, so a malformed value can never manufacture a death for a live owner. It
then polls until the owner is gone, releases that owner's registered directories,
and returns. A directory still held when its owner dies is left standing, being
the suite's living work rather than the dead owner's leftover; that suite's next
registration sweep is its reaper.

  # The child register spawns, in shape - product code never calls this
  # directly; the owner arrives through the environment alone.
  #   DD_PRODUCT_STEWARD_CHILD=1
  #   DD_PRODUCT_STEWARD_OWNER_PID=<owner pid>
  #   DD_PRODUCT_STEWARD_OWNER_STARTTIME=<owner start time>
  #   perl -MDeveloper::Dashboard::Platform::TempSteward -e
  #     'Developer::Dashboard::Platform::TempSteward::steward_main()'

=head2 register

  Developer::Dashboard::Platform::TempSteward::register($dir);

Records one temporary directory this process owns, so the steward can
release it when the process ends abnormally. The entry carries the path,
this process id, its start time where the platform has one, and the scope,
and registering also sweeps the scope and makes sure a steward stands.
Returns nothing. It is best effort by design and never dies on the
registry's account: an undefined argument, a path that is not a directory, a
registry root that cannot be created and an entry that cannot be opened all
simply register nothing.

=head1 PURPOSE

Registers the platform layer's own temporary directories with
the steward registry the issue 324 harness change established,
so an abnormally ended product run releases them on the same
terms as the harness's directories, with no behaviour change on
the normal path.

=head1 WHY IT EXISTS

The harness steward covers the directories the test harness
creates, but it cannot hook product code: the platform layer
builds its Java build and source roots, its Maven classpath
directory and its Windows ACL probe directory as plain
File::Temp directories, whose cleanup runs only on a normal
process exit. A killed or wedged product run leaked them,
covered only by the machine-side guard. This module is the
product's half of the arrangement (issue 333).

=head1 WHEN TO USE

Use it at a platform-layer site that creates a temporary
directory a product run depends on: register the directory at
creation and the steward covers its release.

=head1 HOW TO USE

  use Developer::Dashboard::Platform::TempSteward ();
  my $dir = tempdir( CLEANUP => 1 );
  Developer::Dashboard::Platform::TempSteward::register($dir);

Registration records the directory in the shared registry with
the calling process's pid and start time and the suite scope
(the calling process's working root), sweeps its own suite's
dead runs' directories still standing - never another suite's
(issue 381) - and starts the calling process's one steward. Nothing else is required of the caller, and
normal-exit cleanup is unchanged: the File::Temp removal still
happens, the exiting process drops its own registry entries in
the same exit sequence, and the steward's later release of the
same path is a no-op. Unlike the harness steward there is no file cap:
product directories hold build inputs and outputs, and
truncating one mid-build would change normal-path behaviour.

=head1 WHAT USES IT

Developer::Dashboard::Platform registers each of its four
temporary-directory creation sites: the Java build root, the
Java source root, the Maven classpath directory and the Windows
ACL probe directory. The steward process is this same module
run with steward_main, reading its owner from its environment.

=head1 EXAMPLES

Example: a product process stages a Java source root, is
killed, and a compiler child is left standing with a file open
inside the root. The steward sees its owner die but signals
nobody: nothing proves the holder the owner's own, so the
held root and its entry stand until the holder ends of its own
accord, and the next registration sweep of the same suite then
removes the validated tree and drops the entry. An unheld root
is gone within a poll interval of the death.

=cut
