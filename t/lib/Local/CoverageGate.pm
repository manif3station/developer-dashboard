package Local::CoverageGate;

# IMPORTANT: the whole point of this script is that it is ONE process. The
# coverage chain is three commands - drop the database, run the instrumented
# suite, read the report back - and each is a separate interpreter with its own
# @INC. Devel::Cover::DB::IO picks its on-disk serialization format at BEGIN
# from whatever @INC makes visible and records that choice nowhere, so a chain
# typed as three shell lines can set the library path on one of them and omit it
# from the next, leaving the reader unable to parse what the writer just wrote.
# Running the three as children of one process makes that split impossible: they
# inherit one environment because there is only one to inherit. Do not
# reintroduce per-command environment overrides here.

use strict;
use warnings;

our $CHILD_INSTRUMENT_ERROR = '';


use Config ();
use Cwd ();
use File::Spec ();

# BEFORE anything tries to load Devel::Cover. The product's dependencies live in
# the operator's local library tree, and PERL5LIB is exported only by the
# interactive shell profile - so cron, transient systemd units and agent
# tool-shells all start without it. Launched that way the gate died immediately
# with "Can't locate Crypt/URandom.pm ... you may need to install the
# Crypt::URandom module", naming a dependency that IS declared in cpanfile,
# dist.ini and Makefile.PL and IS installed. The diagnosis pointed at the product
# and the fault was the environment.
#
# This must extend the ONE environment the three coverage commands inherit, never
# be set per command: the note at the top of this file exists because a chain
# typed as three shell lines can set the library path on one and omit it from the
# next, leaving the reader unable to parse what the writer just wrote.
BEGIN {
    require File::Basename;
    my $repository = Cwd::abs_path( File::Spec->catdir( File::Basename::dirname( Cwd::abs_path(__FILE__) ), File::Spec->updir, File::Spec->updir, File::Spec->updir ) );
    my $blib_arch = defined $repository
      ? File::Spec->catdir( $repository, 'blib', 'arch' )
      : undef;
    my $home = $ENV{HOME};
    my $local_lib = defined $home && length $home ? "$home/perl5/lib/perl5" : undef;
    my @leading_paths = grep { defined $_ && -d $_ } ( $blib_arch, $local_lib );
    my $path_sep = $Config::Config{path_sep} || ':';
    my %seen;
    my @perl5lib = grep { length $_ && !$seen{$_}++ } (
        @leading_paths,
        split( /\Q$path_sep\E/, $ENV{PERL5LIB} // q{} ),
    );
    $ENV{PERL5LIB} = join $path_sep, @perl5lib if @perl5lib;

    for my $path ( reverse @leading_paths ) {
        unshift @INC, $path if !grep { $_ eq $path } @INC;
    }
}

use Capture::Tiny qw(capture);
use Digest::SHA qw(sha256_hex);
use Fcntl qw(:flock);
use File::Find ();
use File::Basename qw(basename dirname);
use Getopt::Long qw(GetOptions);

use constant EXIT_CLEAN    => 0;
use constant EXIT_UNUSABLE => 2;
use constant EXIT_BUSY     => 4;
use constant EXIT_MOVED    => 5;

# The lock lives beside the database rather than inside it, because the gate's
# first act is to delete the database and a lock stored in there would be
# removed by the very run it is meant to protect. It is a dotfile so that
# Dist::Zilla's gatherer, which skips dotfiles, cannot ship it.
#
# It is named AFTER the database instead of being one fixed path, because what
# must not be shared is the database, not the script. A single repository-wide
# lock also refuses runs that were never in conflict - a gate given its own
# --database contends for nothing - and that is not a theoretical tidiness: the
# suite's own tests drive this script, so a fixed lock meant the gate could never
# pass the suite it was running. It held the lock for the whole run and then
# refused its own tests (DD-526).
sub _gate_lock_path {
    my ($database) = @_;

    my ( $volume, $directories, $file ) = File::Spec->splitpath( File::Spec->rel2abs($database) );

    return File::Spec->catpath( $volume, $directories, ".$file.lock" );
}

# The name this lock used to have, before it was named after its database. A gate
# started from the older script guards THIS path, so a gate started from the newer
# one must guard it too or the two do not exclude each other at all - which is not
# hypothetical: four gates ran against one cover_db while this was being written,
# in two groups that were each internally exclusive and mutually invisible.
#
# The general rule, which outlives this particular rename: a lock is only a mutex
# if every contender agrees on its name, so renaming one is never a pure refactor.
# The changeover has to hold BOTH names for one release, after which this can go.
#
# A second and nastier property was found the same afternoon and is worth writing
# down here, where the next person to touch this will see it: an flock's identity
# is an INODE, not a path. Deleting a lock file does not fail and does not warn -
# it silently revokes exclusion for every process still holding it, because the
# next arrival creates a fresh file at the same path and locks that instead. Do
# not unlink these, ever, and do not let a cleanup rule match them.
use constant LEGACY_GATE_LOCK => '.coverage-gate.lock';

# DD-734. THE HOST LOCK, WHICH GUARDS SOMETHING THE DATABASE LOCK DOES NOT.
#
# The lock above stops two gates sharing one coverage database. It does not stop
# a full SUITE running underneath a coverage pass: run-suite takes a host-wide
# lock at DD_SUITE_LOCK (DD-696) and this script never looked at that path, so
# both tools locked, on different files, and neither could block the other. A
# suite starting mid-coverage invalidates the coverage verdict silently.
#
# Same default as run-suite, and injectable for the same reason: this suite is
# sometimes run BY the gate, and a test that took the real path would block or be
# blocked by a genuine run.
use constant HOST_GATE_LOCK => '/tmp/dd-gate-host.lock';

# Purpose: the host lock this run must hold, or nothing when it must not take one.
# Input:   none - it reads DD_SUITE_LOCK and HARNESS_ACTIVE from the environment.
# Output:  the single host lock path, or an empty list under a harness.
sub _host_gate_lock_paths {

    # THE GUARD THAT STOPS THIS BEING DD-526 AGAIN. run-suite holds the host lock
    # for the whole prove run, and the suite it runs invokes this script in nine
    # test files, none of which injects a lock path. Taking the host lock
    # unconditionally would have every one of them refused by a lock held by the
    # suite running them - which is DD-526 word for word: the gate could never
    # pass the suite it was running.
    #
    # An flock does not rescue it. Descriptors duplicated by fork are references
    # to ONE lock and cannot self-block, but this script OPENS the path itself,
    # and a separate open() of the same file contends.
    #
    # So a gate under a harness is a test FIXTURE rather than a verification run,
    # and takes no host lock. A gate reached from coverage-run is a real run and
    # HARNESS_ACTIVE is unset there.
    return () if $ENV{HARNESS_ACTIVE};

    return ( $ENV{DD_SUITE_LOCK} || HOST_GATE_LOCK );
}

# Purpose: list every lock path this run must hold to be sure it is alone with its
#          database - which during a rename means the new name and the old one.
# Input: the database this run intends to own.
# Output: the lock paths, most specific first.
sub _gate_lock_paths {
    my ($database) = @_;

    my @paths = ( _gate_lock_path($database) );

    # Only the default database ever had the legacy lock. A run with its own
    # --database never contended for it, so demanding it here would refuse runs
    # that conflict with nothing - the exact fault DD-526 was fixed to avoid.
    push @paths, File::Spec->rel2abs(LEGACY_GATE_LOCK)
        if File::Spec->rel2abs($database) eq File::Spec->rel2abs('cover_db');

    # The host lock is appended rather than replacing anything: the database lock
    # keeps doing the work it was moved to the database FOR, and two gates given
    # different --database paths must still not refuse each other.
    push @paths, _host_gate_lock_paths();

    return @paths;
}


# Purpose: find the git checkout root containing a directory.
# Input:   a directory path.
# Output:  the canonical root, or undef when the path is not inside a checkout.
#
# Walks up looking for .git rather than shelling out to git, so the gate gains no
# subprocess and no PATH dependency. It tests for EXISTENCE, not for a directory:
# a linked worktree carries .git as a FILE, and this project works every ticket in
# a worktree, so a -d test would report every sandbox as "not a checkout" and the
# guard below would never fire where it matters most.
sub _checkout_root {
    my ($dir) = @_;
    return undef if !defined $dir || $dir eq '';

    # CANONICALISE FIRST, and this is not tidiness - it is the whole
    # correctness of the comparison below. $repository arrives as
    # "<root>/script/.." because it is built with File::Spec->updir, and
    # rel2abs does NOT collapse "..". Testing -e on "<root>/script/../.git"
    # succeeds, so without abs_path this returns the uncollapsed string, which
    # then compares UNEQUAL to the caller's "<root>" and the gate refuses to
    # run in its own checkout. Measured exactly that way before this line
    # existed.
    my $here = Cwd::abs_path($dir);
    return undef if !defined $here;
    my %seen;
    while ( defined $here && !$seen{$here}++ ) {
        return $here if -e File::Spec->catfile( $here, '.git' );
        # abs_path, NOT rel2abs, and the difference is a hang. rel2abs does not
        # collapse "..", so the walk produced "/tmp/x/..", then "/tmp/x/../..",
        # then "/tmp/x/../../.." - a string that grows for ever and never equals
        # its predecessor, so the loop never terminated and the %seen guard never
        # fired because every value was new. It only bites when NOTHING is found,
        # which is why a checkout resolved instantly and a temp directory hung.
        my $up = Cwd::abs_path( File::Spec->catdir( $here, File::Spec->updir ) );
        last if !defined $up || $up eq $here;
        $here = $up;
    }
    return undef;
}


# Purpose: run the gate, restoring the caller's working directory. The
# script form owned its process, so its chdir into the repository root
# ended with the process; in module form the caller (a test) keeps
# running afterwards, so main preserves its directory.
# Input: the raw argument list, as for _gate_main.
# Output: the gate's exit code, as for _gate_main.
sub main {
    my @argv = @_;
    my $cwd = Cwd::getcwd();
    my $rc = eval { _gate_main(@argv) };
    my $error = $@;
    chdir $cwd if defined $cwd && length $cwd;
    die $error if $error;
    return $rc;
}

# Purpose: run the four-metric coverage gate end to end inside one environment.
# Input: the raw @ARGV list - optional --database, --dry-run and --help, plus
#        optional test paths which default to the whole t/ tree.
# Output: an exit code - 0 every metric at 100.0, 1 a genuine shortfall, 2 the
#         gate could not run or could not read its report, 3 the coverage
#         instrument could not read its own database, 4 another gate already
#         holds the database and this run refused rather than corrupt it, 5 the
#         tree moved while the suite ran so the number describes no single state
#         of it.
sub _gate_main {
    my @argv = @_;

    my $database = 'cover_db';

    my ( $dry_run, $help, $jobs ) = ( 0, 0, 8 );

    local @ARGV = @argv;
    GetOptions(
        'database=s' => \$database,
        'dry-run'    => \$dry_run,
        'jobs=i'     => \$jobs,
        'help'       => \$help,
    ) or return _usage('unrecognized option');

    if ($help) {
        print _usage_text();
        return EXIT_CLEAN;
    }

    return _usage('--jobs must be a positive integer') if $jobs < 1;

    my @tests = @ARGV ? @ARGV : ('t');

    my $module_directory = dirname( File::Spec->rel2abs(__FILE__) );
    my $repository       = File::Spec->catdir( $module_directory, File::Spec->updir, File::Spec->updir, File::Spec->updir );
    my $checker          = File::Spec->catfile( $module_directory, 'CoverageChecker.pm' );
    return _unusable("the coverage checker is missing: $checker") if !-f $checker;
    require $checker;

    # WHICH TREE IS ABOUT TO BE GRADED - refuse rather than choose silently (DD-744).
    #
    # This gate derives its repository from its OWN file location, which is
    # deliberate: run from anywhere, "grade the repository I belong to" is the
    # sane reading. It stops being sane when the caller is standing in a
    # DIFFERENT checkout, because then the tool makes a choice the caller never
    # saw - it grades another tree, succeeds, and prints a normal-looking result.
    #
    # THE CONDITION IS NARROW ON PURPOSE, and widening it breaks real specs.
    # Refusing whenever the two paths differ would break every spec that copies
    # this gate into a throwaway directory and runs it from the real checkout -
    # t/151-coverage-gate-launch-boundary.t does exactly that six times. A
    # temp directory is not a checkout, so requiring BOTH sides to be checkouts
    # leaves those runs untouched and still catches the case that matters.
    my $caller_checkout = _checkout_root( File::Spec->curdir );
    my $repo_checkout   = _checkout_root($repository);

    # COMPARE CASE-INSENSITIVELY WHERE THE FILESYSTEM IS. On Windows and on a
    # case-tolerant macOS volume, C:\proj and c:\proj are ONE directory, and
    # abs_path does not promise a canonical case - so a plain `ne` would report
    # a divergence that does not exist and refuse the gate in its OWN checkout.
    # That is a false refusal: safe in direction (it declines rather than
    # grading the wrong tree) but it would block every legitimate run there.
    #
    # File::Spec->case_tolerant() is FALSE on Linux, so this leaves the
    # behaviour on this host exactly as the specs already measure it.
    my $diverged = 0;
    if ( defined $caller_checkout && defined $repo_checkout ) {
        $diverged = File::Spec->case_tolerant()
          ? ( lc($caller_checkout) ne lc($repo_checkout) )
          : ( $caller_checkout ne $repo_checkout );
    }

    if ( defined $caller_checkout && defined $repo_checkout && $diverged ) {
        return _unusable(
                  "this gate would grade $repo_checkout, but you are standing in "
                . "$caller_checkout - two different checkouts. Run that checkout's own "
                . 'Local::CoverageGate instead, or pass --database explicitly if you '
                . 'really mean to grade the other tree' );
    }

    chdir $repository or return _unusable("cannot enter the repository root $repository: $!");

    # The assignment identity: the separation below reads the test
    # files, so the tree fingerprint is taken before the expansion,
    # and compared again before the database drop - an edit between
    # the assignment and the grading is reported as a moved tree,
    # never graded silently on the earlier assignment.
    my $assignment_identity = _grading_identity($database, @tests);

    my @test_files = _expand_test_paths(@tests);
    my ( $native_thread_tests, $instrumented_tests ) = _separate_engine_tests(@test_files);
    my @native_thread_tests = @{$native_thread_tests};
    my @instrumented_tests  = @{$instrumented_tests};
    return _unusable('no instrumentable test files remain after separating native-thread tests')
        if !@instrumented_tests;

    my $instrument = _instrument_module();
    return _unusable(
        'Devel::Cover::DB::IO could not be loaded, so this chain could neither write nor read a '
            . 'coverage database; install Devel::Cover or put it on PERL5LIB before running the gate'
    ) if !defined $instrument;

    # The launch boundary. Everything above proves what THIS process loaded; the
    # suite and the report run as CHILDREN, and they resolve Devel::Cover
    # independently. On a host with two installs those resolutions can differ:
    # running the gate directly with PERL5LIB set picks ~/perl5, while running the
    # identical command through a login shell - which rebuilds PERL5LIB and PATH
    # from the profile - picks /usr/local. Same command, same directory, same perl,
    # two different serializers.
    #
    # That is not a cosmetic difference. One install writes the database and the
    # other reads it, the formats disagree, and the gate reports a coverage failure
    # that has nothing to do with the code. The card that produced this fix exists
    # because two rounds were spent chasing exactly that ghost.
    #
    # So ask a child the same question and refuse if the answers differ.
    my $child_instrument = _child_instrument_module();
    if ( !defined $child_instrument ) {
        return _unusable(
            'a child process could not load Devel::Cover::DB::IO at all, though this process can. '
                . 'The suite and the report run as children, so the chain would write or read nothing usable'
                . ( length $CHILD_INSTRUMENT_ERROR ? "\n  child probe: $CHILD_INSTRUMENT_ERROR" : '' )
        );
    }
    if ( !_same_instrument_path( $child_instrument, $instrument ) ) {
        return _unusable(
            "this process and its children resolve different Devel::Cover installs, so the suite would "
                . "write a database the report cannot read:\n"
                . "  this process : $instrument\n"
                . "  its children : $child_instrument"
        );
    }

    # The database is what actually crosses the launch boundary. Within a single
    # run the writer and the reader always agree, because they share one
    # environment - which is why the existing checks pass and the failure still
    # happened. What they cannot see is the PREVIOUS run: cover_db persists, and a
    # gate launched through a login shell resolves /usr/local while the same gate
    # launched with PERL5LIB set resolves ~/perl5. One writes the database, the
    # other reads it, the formats disagree, and the resulting failure is
    # indistinguishable from a real one.
    #
    # So the database carries a stamp of who wrote it, and a run that would read a
    # database written by a different serializer refuses and says so, naming both.
    my $stamp_failure = _check_database_stamp( $database, $instrument );
    return $stamp_failure if defined $stamp_failure;

    # Native Strawberry Perl can dispatch a bare cover command through
    # Git Bash's MSYS shebang resolver. That changes how Windows drive-letter
    # PERL5LIB entries are interpreted and makes Devel::Cover's JSON/Storable
    # serializer unavailable even though the current interpreter loads it.
    # Execute the configured installed script with this same Perl instead.
    # Preserve the original command in dry-run output for contract tests.
    my @cover_command = ('cover');
    if ( $^O eq 'MSWin32' && !$dry_run && defined $ENV{DD_NATIVE_COVER_SCRIPT}
        && length $ENV{DD_NATIVE_COVER_SCRIPT} ) {
        my $script = $ENV{DD_NATIVE_COVER_SCRIPT};
        return _unusable("the configured native cover script is missing: $script") if !-f $script;
        @cover_command = ( $^X, $script );
    }
    # The extensionless prove launcher has the same MSYS shebang problem as
    # cover on Windows. Keep the harness and its TAP modules under the pinned
    # native Perl interpreter; preserve ordinary dry-run output for contracts.
    my @prove_command = ('prove');
    if ( $^O eq 'MSWin32' && !$dry_run && defined $ENV{DD_NATIVE_PROVE_SCRIPT}
        && length $ENV{DD_NATIVE_PROVE_SCRIPT} ) {
        my $script = $ENV{DD_NATIVE_PROVE_SCRIPT};
        return _unusable("the configured native prove script is missing: $script") if !-f $script;
        @prove_command = ( $^X, $script );
    }
    my @delete = ( @cover_command, $database, '-delete' );
    # Some integration-style tests own real ports or inspect transient source
    # files. Keep those test files isolated from other workers; the remaining
    # suite still has all requested parallel slots.
    my @parallel = $jobs > 1 ? (
        '-j', $jobs,
        '--rules=seq=t/05-cli-smoke.t',
        '--rules=seq=t/09-runtime-manager.t',
        '--rules=seq=t/15-release-metadata.t',
        # t/149 creates a temporary file under t/ as part of its own test.
        # Running it beside t/148 can change the latter's grading fingerprint.
        '--rules=seq=t/{148-coverage-gate-entrypoint,149-coverage-gate-moving-target}.t',
        '--rules=par=**',
    ) : ();
    my @suite  = ( @prove_command, @parallel, '-l', @instrumented_tests );
    my @native_thread_suite = @native_thread_tests ? ( @prove_command, @parallel, '-l', @native_thread_tests ) : ();
    my @report = (
        @cover_command, $database, '-report', 'text', '-select_re', '^lib/', '-gcov', '0',
        '-coverage', 'statement',
        '-coverage', 'branch',
        '-coverage', 'condition',
        '-coverage', 'subroutine',
    );

    _announce( $instrument, $database, \@delete, \@suite, \@native_thread_suite, \@report, \@native_thread_tests );
    return EXIT_CLEAN if $dry_run;

    # Taken after the dry run returns, so describing the chain never blocks on a
    # run in flight, and held in a lexical for the rest of main: the handle must
    # outlive the suite, because closing it releases the lock.
    my $locks = _hold_gate_locks($database);
    return EXIT_BUSY if !defined $locks;

    return _tree_moved() if _grading_identity($database, @tests) ne $assignment_identity;

    my $dropped = _run( 'coverage database drop', @delete );
    return $dropped if $dropped != EXIT_CLEAN;

    # The drop itself is a window: an edit landing during it must
    # still report a moved tree, and the checks below grade against
    # the assignment identity itself, not a baseline retaken after
    # the drop.
    return _tree_moved() if _grading_identity($database, @tests) ne $assignment_identity;

    my $before = $assignment_identity;

    # Only repository lib/ is the coverage target. Devel::Cover's select
    # regex takes priority over ignore: all lib/ code is measured, while tests,
    # temporary source trees, and generated subroutines are not collected.
    # Collecting dynamic test-fixture sources from different Perl processes
    # causes incompatible structures and 'ignoring extra' merge diagnostics,
    # which make an otherwise complete 100% report untrustworthy.
    # -blib,0 also ensures the built copy does not shadow lib/ during coverage.
    local $ENV{HARNESS_PERL_SWITCHES}
        = "-MDevel::Cover=-db,$database,-blib,0,-select,^lib/,-ignore,^";
    # cmd.exe rejects command lines longer than 8191 characters. The full
    # instrumented test list grows beyond that limit on Windows; split only
    # the invocation, not the coverage database or the selected test suite.
    # Every batch still uses the requested prove -j worker count and contributes
    # to the same Devel::Cover database before the single final report.
    my $ran;
    if ( $^O eq 'MSWin32' ) {
        my @prefix = ( @prove_command, @parallel, '-l' );
        my @batch;
        for my $test (@instrumented_tests) {
            push @batch, $test;
            if ( @batch >= 40 ) {
                $ran = _run( 'instrumented suite batch', @prefix, @batch );
                last if $ran != EXIT_CLEAN;
                @batch = ();
            }
        }
        $ran = _run( 'instrumented suite final batch', @prefix, @batch )
            if ( !defined($ran) || $ran == EXIT_CLEAN ) && @batch;
        $ran = EXIT_CLEAN if !defined $ran;
    }
    else {
        $ran = _run( 'instrumented suite', @suite );
    }

    if ( $ran != EXIT_CLEAN ) {
        return _grading_identity($database, @tests) eq $before ? $ran : _tree_moved();
    }

    if (@native_thread_suite) {
        {
            local $ENV{HARNESS_PERL_SWITCHES};
            delete $ENV{HARNESS_PERL_SWITCHES};
            $ran = _run( 'native-thread suite', @native_thread_suite );
        }
        if ( $ran != EXIT_CLEAN ) {
            return _grading_identity($database, @tests) eq $before ? $ran : _tree_moved();
        }
    }

    return _tree_moved() if _grading_identity($database, @tests) ne $before;

    my ( $stdout, $stderr, $status ) = capture {
        system(@report);
    };


    _warn( sprintf 'the report command exited %d; its output is being judged anyway', $status >> 8 )
        if $status != 0;

    return _judge( $checker, $database, $stdout . $stderr );
}

# Purpose: expand requested test files and directories into an explicit stable
#          list so selected ithread tests can run outside Devel::Cover.
# Input: one or more test file or directory paths.
# Output: test file paths in request order, with each directory's files sorted.
sub _expand_test_paths {
    my (@requested) = @_;
    my @expanded;

    for my $path (@requested) {
        if ( !-d $path ) {
            push @expanded, $path;
            next;
        }

        my @found;
        File::Find::find(
            {
                no_chdir => 1,
                wanted   => sub {
                    my $candidate = $File::Find::name;
                    push @found, $candidate if -f $candidate && $candidate =~ /\.t\z/;
                },
            },
            $path,
        );
        push @expanded, sort @found;
    }

    return @expanded;
}

# Purpose: split the requested test files into the instrumented suite and the
#          uninstrumented suite. A file joins the uninstrumented suite when it
#          starts the GoRoutine engine in its own process: under Devel::Cover
#          the first engine start clones the interpreter, Devel::Cover's CLONE
#          hook refuses the clone, and the process dies before printing a plan
#          (issue 409). Detection reads the file's own code, so a new
#          engine-driving file is caught as it lands; a short named list
#          stands as the floor for the files detection cannot separate from
#          the text that merely mentions the same calls.
# Input: the expanded test file paths, in request order.
# Output: two array references, the uninstrumented files and the instrumented
#         files, each in request order.
sub _separate_engine_tests {
    my (@test_files) = @_;

    # The named floor. The eight goroutine and system-menu files were the
    # gate's original hand-kept separation. t/09 joins them by name because
    # its engine start is a source-string spawn through GoRoutine::spawn,
    # whose call shape no text marker separates from the string mentions of
    # the same call in files that never start the engine.
    my %named = map { $_ => 1 } qw(
        09-runtime-manager.t
        17-web-server-ssl.t
        231-goroutine-integration.t
        237-goroutine-shared-objects.t
        238-goroutine-routine-controls.t
        241-system-menu-runner.t
        244-goroutine-channels.t
        245-goroutine-native-reference-types.t
        248-dashboard-goroutine-exports.t
    );

    my ( @separated, @instrumented );
    for my $file (@test_files) {
        if ( $named{ basename($file) } || _starts_engine_in_process($file) ) {
            push @separated, $file;
        }
        else {
            push @instrumented, $file;
        }
    }
    return ( \@separated, \@instrumented );
}

# Purpose: decide whether one test file starts the engine in its own process,
#          from the reach of its own code: a load of the websocket module
#          (which loads the engine), a websocket server construction, a
#          routine spawn in the file's own code, or the same reach one level
#          down through a t/lib helper the file uses.
# Input: a test file path.
# Output: true when the file reaches an engine start, false otherwise.
sub _starts_engine_in_process {
    my ($file) = @_;

    my $code = _code_only_text($file);
    return 1 if _engine_reach($code);

    my $helper_dir = _helper_dir_for($file);
    my %seen;
    for my $module ( _referenced_local_modules($code) ) {
        next if $seen{$module}++;
        my $helper = _resolve_helper_file( $helper_dir, $module );
        next if !defined $helper;
        return 1 if _engine_reach( _code_only_text($helper) );
    }
    return 0;
}

# Purpose: the helper directory a file's references resolve
#          against. The directory belongs to the tree, not to the
#          file's own directory: a test file one directory down
#          reaches the same t/lib/Local as one at the root. Walk up
#          from the file's directory to the first ancestor that
#          holds a lib/Local.
# Input: a file path.
# Output: the helper directory path.
sub _helper_dir_for {
    my ($file) = @_;
    my $walk = dirname($file);
    for ( 1 .. 5 ) {
        my $candidate = File::Spec->catdir( $walk, 'lib', 'Local' );
        return $candidate if -d $candidate;
        my $parent = dirname($walk);
        last if $parent eq $walk;
        $walk = $parent;
    }
    return File::Spec->catdir( dirname($file), 'lib', 'Local' );
}

# Purpose: the Local:: modules a file's code references: package
#          tokens, and the literal paths of require operands (kept
#          by the string pass for exactly this scan), converted to
#          the packages they load.
# Input: code text, already reduced by _code_only_text.
# Output: the referenced module names, in scan order.
sub _referenced_local_modules {
    my ($code) = @_;
    my @modules;
    while ( $code =~ /(Local::[A-Za-z0-9_:]+)/g ) { push @modules, $1 }
    while ( $code =~ /\brequire\s*\(?\s*(?:['"]([^'"]+?\.pm)['"]|q\s*\(\s*([^()]+?\.pm)\s*\)|q\s*\{\s*([^{}]+?\.pm)\s*\})/g ) {
        my $path = defined $1 ? $1 : defined $2 ? $2 : $3;
        next if $path !~ m{(?:\A|/)(Local/.+)\.pm\z};
        ( my $package = $1 ) =~ s{/}{::}g;
        push @modules, $package;
    }
    return @modules;
}

# Purpose: resolve a referenced module to the helper file the scan
#          reads for it. The captured chain may end in a function
#          name, not a package segment (Local::Probe::start is a
#          call on the Probe helper): walk the chain from the
#          longest name down and take the first prefix that names
#          a real helper file. The gate and its checker are never
#          helper sources: the gate's own text carries the marker
#          patterns as data, so reading it as a helper would
#          separate every test that exercises the gate itself.
# Input: the helper directory, and a module name.
# Output: the helper file path, or undef when none resolves.
sub _resolve_helper_file {
    my ( $helper_dir, $module ) = @_;
    my %not_a_helper = map { $_ => 1 } qw(Local::CoverageGate Local::CoverageChecker);
    my @segments = split /::/, $module;
    while ( @segments > 1 ) {
        my $candidate = join '::', @segments;
        if ( !$not_a_helper{$candidate} ) {
            ( my $leaf = $candidate ) =~ s/\ALocal:://;
            $leaf =~ s{::}{/}g;
            my $helper = File::Spec->catfile( $helper_dir, "$leaf.pm" );
            return $helper if -f $helper;
        }
        pop @segments;
    }
    return undef;
}

# Purpose: the helper files the classification reads for a file -
#          the same resolution the engine scan performs - so the
#          grading identity can track them alongside the file.
# Input: a file path.
# Output: the resolved helper file paths.
sub _resolved_helper_files {
    my ($file) = @_;
    my $helper_dir = _helper_dir_for($file);
    my $code       = _code_only_text($file);
    my %seen;
    my @helpers;
    for my $module ( _referenced_local_modules($code) ) {
        next if $seen{$module}++;
        my $helper = _resolve_helper_file( $helper_dir, $module );
        push @helpers, $helper if defined $helper;
    }
    return @helpers;
}

# Purpose: match the engine-start markers in code text: the loads and calls
#          through which a test process starts the engine itself, as opposed
#          to driving it in a child process.
# Input: code-only text from _code_only_text.
# Output: true when a marker is present, false otherwise.
sub _engine_reach {
    my ($code) = @_;

    return 1 if $code =~ /(?:use|require)\s+Developer::Dashboard::WebSocket\b/;
    return 1 if $code =~ /Developer::Dashboard::WebSocket->new\b/;
    return 1 if _go_call_starts_engine($code);
    return 1 if $code =~ /\bgo\s+[A-Za-z_]\w*(?:::\w+)*\s*\(/;
    return 1 if $code =~ /Developer::Dashboard::GoRoutine::pump\b/;
    return 1 if $code =~ /Developer::Dashboard::GoRoutine->(?:spawn|go|new)\b/;
    return 1 if $code =~ /Developer::Dashboard::RuntimeManager::start\b/;
    return 0;
}

# Purpose: decide whether the go calls in code text include one that
#          starts the engine. A go call whose options carry a defined
#          trigger (after, every, readable, writable or pid, or a
#          true repeat) never reaches the engine: the product's go()
#          keeps those on the main thread by construction. A go call
#          with no options, or with options carrying no trigger, is
#          dispatched to an engine thread.
# Input: code text, already reduced by _code_only_text.
# Output: true when some go call in the text starts the engine.
sub _go_call_starts_engine {
    my ($code) = @_;
    while ( $code =~ /\bgo\s*\(?\s*(?:sub\s*)?\{/g ) {
        my $brace = pos($code) - 1;
        my ( $block, $after ) = _balanced_block( $code, $brace );
        my $rest = substr( $code, $after );
        if ( $rest =~ /\A\s*,\s*\{/ ) {
            my $opt_brace = $after + length($&) - 1;
            my ( $options, $opt_after ) = _balanced_block( $code, $opt_brace );
            next if _options_triggered($options);
        }
        return 1;
    }
    return 0;
}

# Purpose: decide whether a go call's options hash provably selects
#          main-thread dispatch, reading only its top-level pairs:
#          a trigger key (after, every, readable, writable, pid)
#          whose value is not the literal undef, or a repeat key
#          whose value is a true numeric literal. A key nested in a
#          deeper hash is data, not a trigger - the product reads
#          the top level only.
# Input: the options hash's contents, already string-stripped.
# Output: true when a top-level trigger stands.
sub _options_triggered {
    my ($options) = @_;
    my @segments;
    my $depth   = 0;
    my $current = '';
    for my $ch ( split //, $options ) {
        if ( $ch eq '{' || $ch eq '[' || $ch eq '(' ) { $depth++ }
        elsif ( $ch eq '}' || $ch eq ']' || $ch eq ')' ) { $depth-- }
        if ( $ch eq ',' && $depth == 0 ) {
            push @segments, $current;
            $current = '';
            next;
        }
        $current .= $ch;
    }
    push @segments, $current if length $current;
    for my $segment (@segments) {
        next if $segment !~ /\A\s*([A-Za-z_]\w*)\s*=>\s*(.+?)\s*\z/s;
        my ( $key, $value ) = ( $1, $2 );
        if ( $key eq 'after' || $key eq 'every' || $key eq 'readable'
            || $key eq 'writable' || $key eq 'pid' )
        {
            return 1 if $value ne 'undef';
        }
        elsif ( $key eq 'repeat' ) {
            return 1
              if $value =~ /\A[0-9]*\.?[0-9]+\z/ && $value != 0;
        }
    }
    return 0;
}

# Purpose: reduce a Perl file to the text that can execute: heredoc bodies
#          (the plain form and the indented <<~ form), POD, comment-only
#          lines and everything from __END__ or __DATA__ down are dropped,
#          because engine calls staged inside them run in a child process or
#          never run at all, and counting them would separate files that
#          pass under instrumentation.
# Input: a file path.
# Output: the remaining code as one string; empty when the file cannot be read.
sub _code_only_text {
    my ($path) = @_;

    open my $handle, '<', $path or return '';
    my @code;
    my @heredocs;
    my $pod      = 0;
    my $in_quote;
    while ( my $line = <$handle> ) {
        if (@heredocs) {
            my $current = $heredocs[0];
            if ( $current->{indented}
                ? $line =~ /^\s*\Q$current->{tag}\E\r?\n?\z/
                : $line =~ /^\Q$current->{tag}\E\r?\n?\z/ )
            {
                if ( $current->{interpolates} ) {
                    # The body is scanned whole, at its terminator:
                    # an interpolation block may span several lines,
                    # and only the complete body shows its shape.
                    my $body_code = _heredoc_body_code( $current->{body} // '' );
                    push @code, "$body_code\n" if length $body_code;
                }
                shift @heredocs;
                next;
            }
            $current->{body} .= $line if $current->{interpolates};
            next;
        }
        if ($pod) {
            $pod = 0 if $line =~ /^=cut/;
            next;
        }
        if ( defined $in_quote ) {
            my $rest = _after_string_close( $line, $in_quote );
            if ( !defined $rest ) { push @code, $line; next }
            $in_quote = undef;
            my ( $openers, $end_quote ) = _scan_code_line($rest);
            push @heredocs, @{$openers};
            $in_quote = $end_quote;
            push @code, $line;
            next;
        }
        last if $line =~ /^(?:__END__|__DATA__)\r?\n?\z/;
        if ( $line =~ /^=[a-z]/ ) { $pod = 1; next }
        next if $line =~ /^\s*#/;
        my ( $openers, $end_quote ) = _scan_code_line($line);
        push @heredocs, @{$openers};
        $in_quote = $end_quote;
        push @code, $line;
    }
    close $handle;
    return _without_string_contents( join '', @code );
}

# Purpose: when a q-family operator (q, qq, qx, qw, qr) stands at a
#          given position, find the end of its literal.
# Input: the text and the position of the operator.
# Output: the position just past the literal's closing delimiter, or
#         undefined when no operator stands there. The operator test
#         is the string pass's own: the previous character must not
#         make the letter part of a name, a sigil or a method arrow,
#         and the autoquoted hash key shape (a q whose closing brace
#         follows it) is not an operator.
sub _q_literal_end {
    my ( $text, $pos ) = @_;
    return undef if substr( $text, $pos, 1 ) ne 'q';
    if ( $pos > 0 ) {
        my $prev = substr( $text, $pos - 1, 1 );
        return undef if $prev =~ /[A-Za-z0-9_:\$\@\%]/;
        if ( $prev eq '>' && $pos > 1 && substr( $text, $pos - 2, 1 ) eq '-' ) {
            return undef;
        }
        return undef
          if $prev eq '{' && substr( $text, $pos ) =~ /\Aq[ \t]*\}/;
    }
    return undef
      if substr( $text, $pos ) !~ /\Aq(q|w|x|r)?[ \t]*([^A-Za-z0-9_ \t])/;
    my $open = $2;
    my %pairs = ( '(' => ')', '{' => '}', '[' => ']', '<' => '>' );
    my $close  = $pairs{$open} // $open;
    my $paired = exists $pairs{$open} ? 1 : 0;
    my $scan   = $pos;
    $scan++ while substr( $text, $scan, 1 ) =~ /[qwxr \t]/;
    $scan++;
    my $depth = 1;
    while ( $scan < length $text ) {
        my $ch = substr( $text, $scan, 1 );
        if ( $ch eq '\\' ) { $scan += 2; next }
        if ( $paired && $ch eq $open ) { $depth++ }
        elsif ( $ch eq $close ) {
            $depth--;
            return $scan + 1 if $depth == 0;
        }
        $scan++;
    }
    return length $text;
}

# Purpose: scan one line of code for heredoc openers, finding every
#          opener on the line but only where each is lexically
#          active: an opener token inside a string literal or in a
#          trailing comment is inert text, and a << that follows a
#          numeric literal or a string is a left shift, not an
#          opener - Perl expects a term after a heredoc opener and
#          an operand after a shift, and a closing brace cannot
#          tell the two apart (a print block ends in one too).
# Input: one line of source.
# Output: a reference to the list of openers found, each a hash of
#         tag, indented and interpolates (the single-quoted form
#         does not interpolate), and the quote character the line
#         ends inside, or undefined when it ends in plain code.
sub _scan_code_line {
    my ($line) = @_;
    my @openers;
    my $len       = length $line;
    my $pos       = 0;
    my $last_sig  = '';
    my $end_quote;
    while ( $pos < $len ) {
        my $ch = substr( $line, $pos, 1 );
        if ( $ch eq '#' ) {
            my $prev = $pos > 0 ? substr( $line, $pos - 1, 1 ) : '';
            last if $prev ne '$';
            $last_sig = $ch;
            $pos++;
            next;
        }
        if ( $ch eq q{'} || $ch eq q{"} || $ch eq q{`} ) {
            my $quote = $ch;
            $pos++;
            my $closed = 0;
            while ( $pos < $len ) {
                my $inner = substr( $line, $pos, 1 );
                if ( $inner eq '\\' ) { $pos += 2; next }
                if ( $inner eq $quote ) { $closed = 1; $pos++; last }
                $pos++;
            }
            if ( !$closed ) { $end_quote = $quote; last }
            $last_sig = $quote;
            next;
        }
        if ( $ch eq 'q' ) {
            my $end = _q_literal_end( $line, $pos );
            if ( defined $end ) { $pos = $end; $last_sig = ')'; next }
        }
        if ( $ch eq '<' && substr( $line, $pos + 1, 1 ) eq '<' ) {
            my $rest = substr( $line, $pos );
            if ( $rest =~ /\A<<(~?)[ \t]*(?:'([A-Za-z_][A-Za-z0-9_]*)'|"([A-Za-z_][A-Za-z0-9_]*)"|`([A-Za-z_][A-Za-z0-9_]*)`|\\([A-Za-z_][A-Za-z0-9_]*)|([A-Za-z_][A-Za-z0-9_]*))/ ) {
                my ( $tilde, $sq, $dq, $bt, $bs, $bare ) = ( $1, $2, $3, $4, $5, $6 );
                my $tag = defined $sq ? $sq : defined $dq ? $dq : defined $bt ? $bt : defined $bs ? $bs : $bare;
                my $is_shift = !$tilde
                  && $last_sig =~ /[0-9"'`]/;
                if ( !$is_shift ) {
                    push @openers,
                      {
                        tag          => $tag,
                        indented     => $tilde eq '~' ? 1 : 0,
                        interpolates => ( defined $sq || defined $bs ) ? 0 : 1,
                      };
                    $pos += $+[0];
                    $last_sig = '>';
                    next;
                }
            }
        }
        $last_sig = $ch if $ch !~ /\s/;
        $pos++;
    }
    return ( \@openers, $end_quote );
}

# Purpose: find the end of a string that opened on an earlier line:
#          the text after its closing quote on this line.
# Input: the line and the quote character the string opened with.
# Output: the remainder of the line after the closing quote, or
#         undefined when the string does not close on this line.
sub _after_string_close {
    my ( $line, $quote ) = @_;
    my $len = length $line;
    my $pos = 0;
    while ( $pos < $len ) {
        my $ch = substr( $line, $pos, 1 );
        if ( $ch eq '\\' ) { $pos += 2; next }
        return substr( $line, $pos + 1 ) if $ch eq $quote;
        $pos++;
    }
    return undef;
}

# Purpose: extract the executable code from one line of an
#          interpolating heredoc body: the contents of its @{...}
#          and ${...} blocks, which run when the body is built.
# Input: one heredoc body line.
# Output: the blocks' contents joined by spaces, or an empty
#         string when the line carries no interpolation block.
sub _heredoc_body_code {
    my ($line) = @_;
    my @parts;
    my $pos = 0;
    my $len = length $line;
    while ( $pos < $len ) {
        my $ch = substr( $line, $pos, 1 );
        if ( $ch eq '\\' ) { $pos += 2; next }
        if ( ( $ch eq '@' || $ch eq '$' )
            && substr( $line, $pos + 1, 1 ) eq '{' )
        {
            my ( $block, $after ) = _balanced_block( $line, $pos + 1 );
            push @parts, $block if length $block;
            $pos = $after;
            next;
        }
        $pos++;
    }
    return join ' ', @parts;
}

# Purpose: take one balanced brace block out of code text. Braces
#          inside a quoted span inside the block do not count toward
#          the balance: a quoted brace is data, not a boundary. A
#          q-family literal inside the block is read as one literal,
#          so an apostrophe inside it opens no quoted span.
# Input: the text and the offset of its opening brace.
# Output: the block's inner text, itself reduced by
#         _without_string_contents, and the offset just past the
#         closing brace; an empty text and the end offset when the
#         block never closes.
sub _balanced_block {
    my ( $text, $open_pos ) = @_;

    my $len   = length $text;
    my $depth = 0;
    my $quote;
    my $pos   = $open_pos;
    while ( $pos < $len ) {
        my $char = substr( $text, $pos, 1 );
        if ( defined $quote ) {
            if ( $char eq '\\' ) { $pos += 2; next }
            $quote = undef if $char eq $quote;
            $pos++;
            next;
        }
        if ( $char eq '\\' ) { $pos += 2; next }
        if ( $char eq q{'} || $char eq '"' || $char eq '`' ) { $quote = $char; $pos++; next }
        if ( $char eq 'q' ) {
            my $end = _q_literal_end( $text, $pos );
            if ( defined $end ) { $pos = $end; next }
        }
        if    ( $char eq '{' ) { $depth++ }
        elsif ( $char eq '}' ) {
            $depth--;
            if ( $depth == 0 ) {
                return ( _without_string_contents( substr( $text, $open_pos + 1, $pos - $open_pos - 1 ) ), $pos + 1 );
            }
        }
        $pos++;
    }
    return ( '', $len );
}

# Purpose: empty the contents of every string literal in code text -
#          single-quoted, double-quoted, backtick and the q family - so a
#          marker carried as data inside a literal is never matched as a
#          call, while the code around the literals is left exactly as it
#          stands. The shapes the pass must not lose code to: a comment
#          runs to the end of its line, but the # of the $# sigil opens
#          no comment; a quote inside a qr regex token opens no literal;
#          the q of a hash subscript ($h{q}) is no quote operator; and
#          inside an interpolating literal, a @{...} or ${...} block is
#          executable code, so its contents are kept as code while the
#          literal text around it is emptied.
# Input: code text, already reduced by _code_only_text.
# Output: the same text with every literal's inert contents removed.
sub _without_string_contents {
    my ($text) = @_;

    my %closing = ( '(' => ')', '{' => '}', '[' => ']', '<' => '>' );
    my $out = '';
    my $pos = 0;
    my $len = length $text;
    while ( $pos < $len ) {
        my $char = substr( $text, $pos, 1 );
        if ( $char eq '#' ) {
            my $previous = $pos > 0 ? substr( $text, $pos - 1, 1 ) : '';
            if ( $previous eq '$' ) { $out .= $char; $pos++; next }
            my $eol = index( $text, "\n", $pos );
            last if $eol < 0;
            $out .= "\n";
            $pos = $eol + 1;
            next;
        }
        if ( $char eq q{'} || $char eq '"' || $char eq '`' ) {
            my $previous = $pos > 0 ? substr( $text, $pos - 1, 1 ) : '';
            if ( $previous eq '$' ) { $out .= $char; $pos++; next }
            if ( substr( $text, 0, $pos ) =~ /\brequire\s*\(?\s*\z/ ) {
                # The literal operand of a require is a path the
                # helper scan must read, not data: copy it whole.
                $out .= $char;
                $pos++;
                while ( $pos < $len ) {
                    my $inner = substr( $text, $pos, 1 );
                    if ( $inner eq '\\' ) { $out .= substr( $text, $pos, 2 ); $pos += 2; next }
                    $out .= $inner;
                    $pos++;
                    last if $inner eq $char;
                }
                next;
            }
            my $interpolates = $char ne q{'};
            $out .= $char;
            $pos++;
            while ( $pos < $len ) {
                my $inner = substr( $text, $pos, 1 );
                if ( $inner eq '\\' ) { $pos += 2; next }
                if ( $interpolates
                    && ( $inner eq '@' || $inner eq '$' )
                    && substr( $text, $pos + 1, 1 ) eq '{' )
                {
                    my ( $block, $after ) = _balanced_block( $text, $pos + 1 );
                    $out .= $block;
                    $pos = $after;
                    next;
                }
                $pos++;
                last if $inner eq $char;
            }
            $out .= $char;
            next;
        }
        if ( $char eq 'q'
            && substr( $text, $pos ) =~ /\Aq(q|w|x|r)?[ \t]*([^A-Za-z0-9_ \t])/s )
        {
            my $previous = $pos > 0 ? substr( $text, $pos - 1, 1 ) : '';
            if ( $previous =~ /[A-Za-z0-9_:\$\@%]/ ) { $out .= $char; $pos++; next }
            if ( $previous eq '>' && $pos > 1 && substr( $text, $pos - 2, 1 ) eq '-' ) {
                # A method call on a bare q ($o->q): the q is a method
                # name, not a quote operator.
                $out .= $char; $pos++; next;
            }
            if ( $previous eq '{' && substr( $text, $pos ) =~ /\Aq[ \t]*\}/ ) {
                # An autoquoted hash key ($h{q}): the q is a bareword,
                # not a quote operator. The exemption is exactly this
                # shape - a genuine q literal after a brace, as in a do
                # block, is an operator and its contents are emptied.
                $out .= $char; $pos++; next;
            }
            my $operator = defined $1 ? $1 : '';
            my $open  = $2;
            my $close = $closing{$open};
            my $depth = defined $close ? 1 : 0;
            $close = $open if !defined $close;
            if ( $operator eq ''
                && substr( $text, 0, $pos ) =~ /\brequire\s*\(?\s*\z/ )
            {
                # The q-form operand of a require is a path the
                # helper scan must read: copy the literal whole.
                my $end = _q_literal_end( $text, $pos );
                $end = $len if !defined $end;
                $out .= substr( $text, $pos, $end - $pos );
                $pos = $end;
                next;
            }
            my $interpolates = ( $operator eq 'q' || $operator eq 'x' );
            $pos += $+[0];
            $out .= q{''};
            while ( $pos < $len ) {
                my $inner = substr( $text, $pos, 1 );
                if ( $inner eq '\\' ) { $pos += 2; next }
                if ( $interpolates
                    && ( $inner eq '@' || $inner eq '$' )
                    && substr( $text, $pos + 1, 1 ) eq '{' )
                {
                    my ( $block, $after ) = _balanced_block( $text, $pos + 1 );
                    $out .= $block;
                    $pos = $after;
                    next;
                }
                if ( defined $closing{$open} ) {
                    if    ( $inner eq $open )  { $depth++ }
                    elsif ( $inner eq $close ) { $depth--; $pos++; last if $depth == 0; next }
                }
                elsif ( $inner eq $close ) { $pos++; last }
                $pos++;
            }
            next;
        }
        $out .= $char;
        $pos++;
    }
    return $out;
}

# Purpose: emit the standard refusal when grading inputs changed during either
#          test suite, so a coverage number cannot describe a moving tree.
# Input: none.
# Output: EXIT_MOVED after writing a visible diagnostic.
sub _tree_moved {
    print "coverage gate: refusing to report - the code being graded changed while the suite ran\n";
    print "coverage gate: t/ or lib/ is not what it was at the start, so this run describes no single "
        . "state of the tree and its number would be unsafe to trust\n";
    print "coverage gate: rerun it on a tree nobody is moving\n";
    return EXIT_MOVED;
}

# Purpose: fingerprint Perl source and tests so the gate can refuse a result
#          when the tree changes during a run.
# Input:   none.
# Output: a stable SHA-256 digest of source paths, sizes, and modification times.
sub _grading_identity {
    my ( $database, @extra ) = @_;

    # Gate-owned artefacts are not source: the database directory
    # (with the serializer stamp inside it) and the gate's locks are
    # written by the run itself, so a fingerprint that counted them
    # would report a moved tree on every run that creates them.
    my $database_abs = File::Spec->rel2abs($database);
    my %artefact     = map { $_ => 1 } (
        _gate_lock_path($database),
        File::Spec->rel2abs(LEGACY_GATE_LOCK),
    );
    my $is_artefact = sub {
        my ($path) = @_;
        my $abs = File::Spec->rel2abs($path);
        return 1 if $artefact{$abs};
        return 1 if $abs eq $database_abs;
        return 1 if $abs =~ /^\Q$database_abs\E[\\\/]/;
        return 0;
    };

    my @facts;
    my $collect = sub {
        my $path = $File::Find::name;
        if ( -d $path ) {
            $File::Find::prune = 1 if $is_artefact->($path);
            return;
        }
        return if !-f $path;
        return if $is_artefact->($path);
        my @stat = stat $path;
        push @facts, join '|', $path, $stat[7], $stat[9];
    };
    File::Find::find(
        {
            no_chdir => 1,
            wanted   => $collect,
        },
        grep { -d } qw(t lib)
    );

    # Explicitly selected tests outside the walked roots are part of
    # the assignment too: an edit to one must move the identity just
    # as an edit inside the tree does, and so must an edit to a
    # helper the classification resolved for one - a helper that
    # loses its engine call after classification must not leave a
    # stale assignment standing.
    for my $path (@extra) {
        if ( -f $path ) {
            my @stat = stat $path;
            push @facts, join '|', $path, $stat[7], $stat[9];
            for my $helper ( _resolved_helper_files($path) ) {
                next if $is_artefact->($helper);
                my @hstat = stat $helper;
                push @facts, join '|', $helper, $hstat[7], $hstat[9];
            }
        }
        elsif ( -d $path ) {
            File::Find::find(
                {
                    no_chdir => 1,
                    wanted   => $collect,
                },
                $path
            );
        }
    }
    @facts = sort @facts;
    return sha256_hex( join "\n", @facts );
}

# Purpose: take an exclusive, non-blocking lock so that only one gate at a time
#          owns the coverage database. Two gates sharing one database is not a
#          slow build, it is a false number: each one's first act is to delete
#          the database, so a second start wipes the first's accumulated data
#          mid-suite and both then report on whatever survived. A run that
#          cannot own the database must refuse rather than produce a figure.
# Input: the database this run intends to own; the lock is named after it, so
#        two gates conflict exactly when they would share a database and not
#        merely when they run at the same time.
# Output: the open handle on success - the caller must keep it, since closing it
#         releases the lock - or undef, having explained who holds it.
sub _hold_gate_locks {
    my ($database) = @_;

    my @held;
    for my $path ( _gate_lock_paths($database) ) {
        my $handle = _hold_gate_lock($path);

        # All or nothing. Holding one of two names is worse than holding neither,
        # because it looks like exclusion and is not: the run would proceed while
        # a gate guarding the other name proceeded alongside it.
        return undef if !defined $handle;

        push @held, $handle;
    }

    return \@held;
}

# Purpose: take one named lock, reporting who holds it if it cannot be had.
# Input: the lock path.
# Output: the open handle, or undef having explained itself.
sub _hold_gate_lock {
    my ($path) = @_;

    my $handle;
    if ( !open $handle, '+>>', $path ) {
        _warn("the gate lock $path could not be opened: $!");
        return undef;
    }

    if ( flock $handle, LOCK_EX | LOCK_NB ) {
        # Record who holds it, for the benefit of whoever is refused next. The
        # truncate matters: the file is opened for append so a shorter pid would
        # otherwise leave the tail of a longer one behind it.
        truncate $handle, 0;
        seek $handle, 0, 0;
        print {$handle} "$$\n";
        $handle->flush if $handle->can('flush');
        return $handle;
    }

    my $holder = _lock_holder($path);
    print "coverage gate: refusing to run - another gate holds $path"
        . ( defined $holder ? " (pid $holder)" : '' ) . "\n";
    print "coverage gate: two gates on one database delete each other's data, "
        . "so this run would report a number that means nothing\n";
    close $handle;
    return undef;
}

# Purpose: read the pid recorded by whichever gate currently holds the lock, so
#          a refusal can name it instead of leaving the operator to hunt.
# Input: the lock path.
# Output: the recorded pid, or undef when it cannot be read.
sub _lock_holder {
    my ($path) = @_;

    open my $handle, '<', $path or return undef;
    my $line = <$handle>;
    close $handle;

    return undef if !defined $line;
    chomp $line;
    return $line =~ /\A([0-9]+)\z/ ? $1 : undef;
}

# Purpose: resolve the Devel::Cover serializer module this chain will use, so an
#          unusable instrument is reported before a host-exclusive suite slot is
#          spent rather than after.
# Input: none.
# Output: the resolved module path, or undef when it cannot be loaded.
sub _instrument_module {
    return undef if !eval { require Devel::Cover::DB::IO; 1 };
    my $loaded = $INC{ File::Spec->catfile(qw(Devel Cover DB IO.pm)) };
    return defined $loaded ? $loaded : $INC{'Devel/Cover/DB/IO.pm'};
}

# Purpose: compare resolved Devel::Cover module identities across processes.
# Input: two module paths reported by Perl's %INC.
# Output: true when both names identify the same existing module file.
#
# Login shells may add `$HOME/perl5/bin/../lib/perl5` while the invoking process
# already has `$HOME/perl5/lib/perl5` in @INC. Those are the same installation;
# resolving the existing module file preserves rejection of genuinely different
# Devel::Cover installs without treating a harmless `..` spelling as one.
sub _same_instrument_path {
    my ( $left, $right ) = @_;
    return 0 if !defined $left || !defined $right;
    my $resolved_left  = Cwd::abs_path($left)  // $left;
    my $resolved_right = Cwd::abs_path($right) // $right;
    return $resolved_left eq $resolved_right;
}

# Purpose: ask a child process which Devel::Cover serializer IT resolves, because
#          the suite and the report are children and resolve it independently of
#          this process.
# Input:   none
# Output:  the child's resolved path, or undef when the child cannot load it.
sub _child_instrument_module {
    # Avoid shell quoting: cmd.exe does not interpret Unix single quotes.
    # A list-form system uses the selected Perl on Windows and Unix.
    my ( $stdout, $stderr, $status ) = capture {
        system $^X, '-MDevel::Cover::DB::IO',
            '-e', 'print $INC{q(Devel/Cover/DB/IO.pm)}';
    };
    if ( $status != 0 || !defined $stdout || $stdout eq '' ) {
        $CHILD_INSTRUMENT_ERROR = "exit status $status";
        $stderr =~ s/\s+\z// if defined $stderr;
        $CHILD_INSTRUMENT_ERROR .= "; stderr: $stderr" if defined $stderr && length $stderr;
        return undef;
    }
    chomp $stdout;
    return undef if !length $stdout;
    return $stdout;
}

# Purpose: refuse to grade a database written by a different Devel::Cover than the
#          one that will read it, and stamp its sibling metadata file for the next run.
# Input:   the database directory and this run's resolved serializer path.
# Output:  EXIT_UNUSABLE when the stamps disagree, undef when it is safe to go on.
sub _check_database_stamp {
    my ( $database, $instrument ) = @_;

    my $stamp_file        = _database_stamp_path($database);
    my $legacy_stamp_file = File::Spec->catfile( $database, 'gate-serializer' );

    if ( -d $database ) {
        for my $candidate ( $stamp_file, $legacy_stamp_file ) {
            next if !-f $candidate;
            my $previous = _slurp_stamp($candidate);
            next if !defined $previous;
            next if _same_instrument_path( $previous, $instrument );
            return _unusable(
                "this database was written by a different Devel::Cover than the one that would read it "
                    . "now, so any number it produced would be meaningless:\n"
                    . "  written by : $previous\n"
                    . "  reading as : $instrument\n"
                    . 'This is the launch boundary: a login shell rebuilds PERL5LIB from the profile and '
                    . 'selects the other install. Delete cover_db and run the whole chain in one environment'
            );
        }

        if ( -f $legacy_stamp_file && !unlink $legacy_stamp_file ) {
            return _unusable("cannot remove the old in-database serializer marker $legacy_stamp_file: $!");
        }
    }

    # Stamp for whoever comes next. A failure to write it is not fatal - the run
    # itself is still sound - but it is announced rather than hidden, because a
    # missing stamp means the next run cannot make this check.
    if ( -d $database ) {
        if ( open my $fh, '>', $stamp_file ) {
            print {$fh} "$instrument\n";
            close $fh;
        }
        else {
            _warn("could not stamp the coverage database at $stamp_file: $!");
        }
    }

    return undef;
}

# Purpose: place the serializer identity beside, not inside, Devel::Cover's database.
# Input:   the coverage database directory path.
# Output:  an absolute sibling-file path unique to that database.
sub _database_stamp_path {
    my ($database) = @_;
    my ( $volume, $directories, $file ) = File::Spec->splitpath( File::Spec->rel2abs($database) );
    return File::Spec->catpath( $volume, $directories, ".$file.coverage-gate-serializer" );
}

# Purpose: read a serializer stamp, tolerating an unreadable or empty file.
# Input:   the stamp file path.
# Output:  the recorded path, or undef.
sub _slurp_stamp {
    my ($path) = @_;
    open my $fh, '<', $path or return undef;
    my $line = <$fh>;
    close $fh;
    return undef if !defined $line;
    chomp $line;
    return length $line ? $line : undef;
}

# Purpose: print the one environment and the coverage commands, so the operator
#          can verify the database and command chain before execution.
# Input: the resolved instrument path, the database, the command lists, and
#        the uninstrumented file set the separation produced.
# Output: nothing; writes to standard output.
sub _announce {
    my ( $instrument, $database, $delete, $suite, $native_thread_suite, $report, $uninstrumented ) = @_;

    print "coverage gate: one environment for the whole chain\n";
    printf "coverage gate:   perl        : %s\n",       $^X;
    printf "coverage gate:   PERL5LIB    : %s\n",       defined $ENV{PERL5LIB} ? $ENV{PERL5LIB} : '(unset)';
    printf "coverage gate:   serializer  : %s\n",       $instrument;
    # ABSOLUTE, not the configured name. "cover_db" is byte-identical whichever
    # tree this resolves in, so printing it answers nothing about which database
    # is about to be deleted and rebuilt - the exact reason this defect survived
    # a --dry-run inspection (DD-744).
    printf "coverage gate:   database    : %s\n",       File::Spec->rel2abs($database);
    printf "coverage gate:   drop        : %s\n", join ' ', @{$delete};
    printf "coverage gate:   instrumented suite: %s\n", join ' ', @{$suite};
    printf "coverage gate:   native-thread suite: %s\n", @{$native_thread_suite} ? join ' ', @{$native_thread_suite} : '(none)';
    printf "coverage gate:   uninstrumented set: %s\n", @{$uninstrumented} ? join ' ', @{$uninstrumented} : '(none)';
    print "coverage gate:   the uninstrumented set contributes no coverage to the reported figure\n";
    printf "coverage gate:   report      : %s\n", join ' ', @{$report};

    return;
}

# Purpose: run one step of the chain with its output streamed, so a long suite
#          never looks like a stalled one.
# Input: a human name for the step, then the command and its arguments.
# Output: EXIT_CLEAN when the step succeeded, EXIT_UNUSABLE otherwise.
sub _run {
    my ( $step, @command ) = @_;

    my $status = system @command;
    return EXIT_CLEAN if $status == 0;

    return _unusable( sprintf 'the %s step failed (%s): %s', $step, _describe_status($status), join ' ', @command );
}

# Purpose: turn a wait status into a phrase that says which of the three
#          different failures it was.
# Input: the raw value returned by system().
# Output: a short description.
sub _describe_status {
    my ($status) = @_;

    return "could not be executed: $!" if $status == -1;
    return sprintf 'killed by signal %d', $status & 127 if $status & 127;
    return sprintf 'exit status %d', $status >> 8;
}

# Purpose: hand the collected report to the enforcing checker and adopt its
#          verdict, so there is exactly one place that decides what a report
#          means. The hand-off is in-process in this module form (R573):
#          Local::CoverageChecker::main receives the report text directly.
# Input: the checker module path (named in diagnostics), the coverage
#        database, and the collected report text with the report command's
#        diagnostics appended.
# Output: the checker's exit status; 255 when the checker itself died, the
#        status a child process die would have produced.
sub _judge {
    my ( $checker, $database, $report ) = @_;

    my $status = eval {
        Local::CoverageChecker::main( '--database', $database, '--report', $report );
    };
    if ( !defined $status ) {
        my $error = $@;
        print {*STDERR} $error;
        return 255;
    }

    return $status;
}

# Purpose: report a condition that stops the gate from reaching any verdict.
# Input: the reason, without a trailing newline.
# Output: EXIT_UNUSABLE, after writing the reason to standard error.
sub _unusable {
    my ($reason) = @_;
    _warn($reason);
    return EXIT_UNUSABLE;
}

# Purpose: write one diagnostic line in the gate's own voice.
# Input: the message, without a trailing newline.
# Output: nothing; writes to standard error.
sub _warn {
    my ($message) = @_;
    print {*STDERR} "coverage gate: $message\n";
    return;
}

# Purpose: refuse an invocation the gate does not understand, rather than
#          running a several-minute chain on a guess about what was meant.
# Input: the reason, without a trailing newline.
# Output: EXIT_UNUSABLE, after writing the reason and the usage to standard
#         error.
sub _usage {
    my ($reason) = @_;
    _warn($reason);
    print {*STDERR} _usage_text();
    return EXIT_UNUSABLE;
}

# Purpose: describe the gate for a reader at the terminal.
# Input: none.
# Output: the usage text as one string.
sub _usage_text {
    return <<'USAGE';
usage: Local::CoverageGate [--database DIR] [--jobs N] [--dry-run] [--help] [TEST_PATH...]

Refuses when your working directory is inside a different git checkout from the
one this module belongs to - run that checkout's own Local::CoverageGate.

Runs the whole four-metric coverage gate as one process, so every command in the
chain inherits one environment:

  1. drop the coverage database
  2. run ordinary tests under Devel::Cover
  3. run the separated engine-starting tests without the unsupported coverage hook
  4. collect the lib/ report for statement, branch, condition and subroutine
  5. enforce 100.0 on all four through script/check-all-metric-coverage

  --database DIR  use DIR as the coverage database (default: cover_db)
  --jobs N        run both prove suites with N parallel workers (default: 8)
  --dry-run       print the resolved environment and each command, run none
  --help          print this text

Exit status: 0 all four metrics at 100.0, 1 a genuine shortfall, 2 the gate could
not run or could not read its report, 3 the coverage instrument could not read
its own database.
USAGE
}

1;

__END__

=head1 NAME

Local::CoverageGate - run the whole four-metric coverage gate inside one environment

=head1 WHAT IT IS

The canonical entrypoint for the repository coverage gate. It drops the coverage
database, runs ordinary tests under Devel::Cover, runs every test that starts
the GoRoutine engine in its own process separately without that unsupported
hook, collects the C<lib/> report for statement, branch, condition and
subroutine coverage, and enforces 100.0 on all four through
C<script/check-all-metric-coverage>.

=head1 PURPOSE

It is the one command a developer, an automated round, or a continuous
integration job runs to answer "does C<lib/> still measure 100.0 on every
metric?". The documented gate and the executed gate are the same thing because
there is only one of them.

=head1 WHY IT EXISTS

The gate used to be three shell lines. Each is its own interpreter with its own
C<@INC>, so the library path had to be repeated on all three, and
C<Devel::Cover::DB::IO> chooses its on-disk serialization format at C<BEGIN>
from whatever C<@INC> makes visible - Sereal, then JSON, then Storable - without
recording the choice beside the data.

On a host carrying two C<Devel::Cover> installations whose available serializers
differ, omitting the library path from one line of the chain leaves the reader
unable to parse what the writer produced moments earlier. It surfaces as C<File
is not a perl storable> or C<Bad Sereal header>: both read as a corrupt
database, and the obvious response - delete it and run again - fails
identically, spending another host-exclusive multi-minute suite slot every time.
Two automated rounds paid that cost inside two hours, and the second did not
recognise the first.

Documentation had already been written telling readers to repeat the library
path, and it did not prevent the recurrence. Running the three commands as
children of one process removes the hazard instead of warning about it: they
inherit one environment because there is only one to inherit.

=head1 WHEN TO USE

Before claiming any change complete, and as the coverage step of every
continuous integration workflow. Only one coverage run may be in flight on a
host at a time, because instrumented timing-sensitive tests misread under
contention.

=head1 HOW TO USE

Run it from anywhere INSIDE its own checkout, or from outside any checkout; it
enters the repository root itself. It will B<refuse> when the working directory
is inside a DIFFERENT git checkout from the one it belongs to, naming both, and
tell you to run that checkout's own copy instead - because otherwise it would
grade a tree the caller never meant, succeed, and print a normal-looking result
(DD-744). The refusal is narrow by design: it needs BOTH sides to be checkouts,
so a copy running from a scratch directory is unaffected.

The resolved database is reported as an ABSOLUTE path. The configured name is
relative and therefore identical whichever tree it lands in, which is precisely
why a C<--dry-run> inspection could not tell two trees apart. The default C<t/>
directory is expanded to an explicit sorted list. Every test that starts the
GoRoutine engine in its own process is excluded from the instrumented
invocation and run in a second C<prove> process, because the first engine
start clones the interpreter and Devel::Cover's CLONE hook refuses the clone,
killing the process before it prints a plan. The separation is by detection -
the gate reads each file's code for the loads and calls that reach an engine
start, one t/lib helper level down - over a short named floor, so a new
engine-driving file is separated as it lands. The run's announcement names
the uninstrumented set and states that it contributes no coverage to the
reported figure. That invocation uses C<-l> to load checkout modules
alongside built XS libraries from C<PERL5LIB>. They remain mandatory
functional tests; a failure in either suite prevents report generation. A coverage request must include at least one instrumentable test: a request whose tests all separate is refused, because no instrumentable test remains to produce a meaningful library coverage report. Give it test paths to
narrow the run, C<--database> to keep the database somewhere other than
C<cover_db>, and C<--dry-run> to see the resolved environment and every command
before spending a suite slot.

The reader identity stamp is stored in a hidden sibling file next to the
database, never inside C<cover_db>, because Devel::Cover treats unknown files
in that directory as invalid database content. A prior C<gate-serializer>
marker inside the database is compared with the current reader and removed
before the database is dropped; a mismatch still fails closed.

The coverage collector selects every repository C<lib/> source and ignores
all non-library test and transient fixture code. Devel::Cover may otherwise
merge dynamic anonymous subroutines created in different test processes and
produce C<ignoring extra> warnings that invalidate a strict coverage report.
The selection never excludes library source and does not reduce the enforced
statement, branch, condition, or subroutine coverage target. The report
also disables optional C<gcov> output: its contract covers Perl files under
C<lib/>, while native XS paths are verified by functional tests. C<gcov> adds
extra C-file tables and diagnostics to the text stream, which the fail-closed
Perl report checker must reject rather than mistake for part of its single
coverage table.

It takes TWO locks, and they guard different things. The first is named after
the coverage B<database>, so two gates conflict exactly when they would share a
database rather than merely when they run at the same time - a gate given its
own C<--database> contends for nothing. The second is a B<host> lock at
C<DD_SUITE_LOCK> (default F</tmp/dd-gate-host.lock>), the same path
C<run-suite> takes, because a full suite running underneath a coverage pass
invalidates the coverage verdict and until DD-734 nothing stopped it: both tools
locked, on different files, so neither could block the other.

The host lock is B<not> taken when C<HARNESS_ACTIVE> is set. That is not an
escape hatch, it is what keeps the gate able to pass the suite that runs it:
nine test files invoke this script, and under C<run-suite> - which holds the
host lock for the whole run - every one of them would otherwise be refused by
its own suite. That is the DD-526 failure, in which a repository-wide lock made
the gate refuse the very tests driving it. A gate under a harness is a test
fixture; a gate reached from C<coverage-run> is a real run, and
C<HARNESS_ACTIVE> is unset there.

Exit statuses are the interface:

=over 4

=item * B<0> - statement, branch, condition and subroutine are all 100.0.

=item * B<1> - a genuine shortfall; the failing metrics are named.

=item * B<2> - the gate could not run, or could not read its report.

=item * B<3> - the coverage instrument could not read its own database.

=back

=head1 WHAT USES IT

The C<test> and C<release-github> workflows, the contributor testing guide,
and C<t/148-coverage-gate-entrypoint.t>, which is its acceptance contract.

=head1 EXAMPLES

Example 1:

  Local::CoverageGate::main()

Run the full gate over the whole suite.

Example 2:

  Local::CoverageGate::main('--dry-run')

Print the resolved interpreter, library path, serializer module and the three
commands, and run none of them. Use this to confirm the instrument before
committing a host-exclusive slot to it.

Example 3:

  Local::CoverageGate::main( '--database', '/tmp/scratch-db', 't/107-all-metric-coverage-gate.t' )

Collect coverage for a focused set of tests into a scratch database, leaving the
repository's own C<cover_db> untouched.

=cut
