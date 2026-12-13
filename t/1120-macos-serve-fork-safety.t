#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;

use lib 'lib';
use lib 'blib/lib';
use lib 'blib/arch';

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use POSIX qw(WNOHANG);

use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::Platform ();

# t/1120-macos-serve-fork-safety.t - the issue 330 pins, re-shaped
# against the core-entry guard. Full POD at the end of the file.

my $GUARD_VAR = 'OBJC_DISABLE_INITIALIZE_FORK_SAFETY';

# _with_env($value_or_undef, $code)
# Runs $code with the guard variable set to the given value, or
# deleted when the value is undef, restoring the ambient value
# afterwards whatever happens.
sub _with_env {
    my ( $value, $code ) = @_;
    my $had   = exists $ENV{$GUARD_VAR};
    my $saved = $ENV{$GUARD_VAR};
    if ( defined $value ) { $ENV{$GUARD_VAR} = $value; }
    else                  { delete $ENV{$GUARD_VAR}; }
    my @result = eval { $code->() };
    my $error  = $@;
    if ($had) { $ENV{$GUARD_VAR} = $saved; }
    else      { delete $ENV{$GUARD_VAR}; }
    die $error if $error;
    return @result;
}

# _verdict()
# Drives the contract's guard step, returning its verdict hash
# reference (or an empty hash when the step does not exist yet).
sub _verdict {
    my $verdict = eval { Developer::Dashboard::Platform::serve_fork_safety_guard() };
    return $verdict && ref($verdict) eq 'HASH' ? $verdict : {};
}

# _entry($command)
# Drives the contract's core-entry guard for one command word,
# returning its return value (or undef when the entry does not
# exist yet).
sub _entry {
    my ($command) = @_;
    my $result = eval { Developer::Dashboard::Platform::guard_serve_entry($command) };
    return $result;
}

# --- A. The guard step's verdicts, on the platform seam --------------------

{
    ok( Developer::Dashboard::Platform->can('serve_fork_safety_guard'),
        'the guard step stands in the platform layer under its contract name' );
    ok( Developer::Dashboard::Platform->can('serve_platform'),
        'the platform seam stands under its contract name' );
    ok( Developer::Dashboard::Platform->can('guard_serve_entry'),
        'the core-entry guard stands under its contract name' );

    _with_env( undef, sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::Platform::serve_platform = sub { 'darwin' };
        my $verdict = _verdict();
        is( $ENV{$GUARD_VAR}, 'YES',
            'on darwin, with the variable unset, the step sets the guard to YES' );
        is( $verdict->{value}, 'YES', 'the step reports the value it set' );
        ok( $verdict->{set_by_guard}, 'the step reports that the guard set the value' );
    } );

    _with_env( 'NO', sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::Platform::serve_platform = sub { 'darwin' };
        my $verdict = _verdict();
        is( $ENV{$GUARD_VAR}, 'NO',
            'on darwin, an operator value already standing is left standing' );
        is( $verdict->{value}, 'NO', 'the step reports the operator value it left' );
        ok( !$verdict->{set_by_guard}, 'the step reports that the guard set nothing' );
    } );

    _with_env( 'YES', sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::Platform::serve_platform = sub { 'darwin' };
        my $verdict = _verdict();
        is( $ENV{$GUARD_VAR}, 'YES', 'on darwin, an operator YES stands as set' );
        is( $verdict->{value}, 'YES', 'the step reports the operator YES it left' );
        ok( !$verdict->{set_by_guard}, 'the step reports that the guard set nothing over an operator YES' );
    } );

    _with_env( undef, sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::Platform::serve_platform = sub { 'linux' };
        my $verdict = _verdict();
        ok( !exists $ENV{$GUARD_VAR}, 'off darwin, the step sets nothing' );
        ok( !defined $verdict->{value}, 'off darwin, the step reports that nothing stands' );
        ok( !$verdict->{set_by_guard}, 'off darwin, the step reports that the guard set nothing' );
    } );

    _with_env( undef, sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::Platform::serve_platform = sub { 'darwin' };
        _verdict();
        my $second = _verdict();
        is( $second->{value}, 'YES', 'driven twice, the guard value stands' );
        ok( !$second->{set_by_guard},
            'the second drive sets nothing: the guard is set at most once' );
    } );
}

# --- B. The core entry: the re-exec, and only where it belongs -------------

# _entry_drive($platform, $command, $preset)
# Drives the entry with the platform and the re-exec stood down:
# the re-exec is recorded (with the environment at the moment it
# fires) instead of replacing this process. Returns the recording.
sub _entry_drive {
    my ( $platform, $command, $preset ) = @_;
    my %seen = ( reexecs => 0, reexec_env => undef, env_after => undef );
    _with_env( $preset, sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::Platform::serve_platform = sub { $platform };
        local *Developer::Dashboard::Platform::_serve_reexec = sub {
            $seen{reexecs}++;
            $seen{reexec_env} = exists $ENV{$GUARD_VAR} ? $ENV{$GUARD_VAR} : '<absent>';
            return 1;
        };
        _entry($command);
        $seen{env_after} = exists $ENV{$GUARD_VAR} ? $ENV{$GUARD_VAR} : '<absent>';
    } );
    return \%seen;
}

{
    my $serve = _entry_drive( 'darwin', 'serve', undef );
    is( $serve->{reexecs}, 1,
        'darwin, serve entry, variable unset: the entry re-execs exactly once' );
    is( $serve->{reexec_env}, 'YES',
        'the guard stands in the environment at the re-exec, so the new process is born under it' );

    my $helper = _entry_drive( 'darwin', 'web-foreground', undef );
    is( $helper->{reexecs}, 1,
        'darwin, web-foreground entry, variable unset: the entry re-execs exactly once' );

    my $backend = _entry_drive( 'darwin', 'web-ssl-backend-foreground', undef );
    is( $backend->{reexecs}, 1,
        'darwin, SSL backend entry, variable unset: the entry re-execs exactly once' );

    my $operator = _entry_drive( 'darwin', 'serve', 'NO' );
    is( $operator->{reexecs}, 0, 'darwin, serve entry, operator value standing: no re-exec' );
    is( $operator->{env_after}, 'NO',
        'the operator value is the environment the serve body starts under' );

    my $other = _entry_drive( 'darwin', 'status', undef );
    is( $other->{reexecs}, 0, 'darwin, a non-serve entry: no re-exec' );
    is( $other->{env_after}, '<absent>',
        'a non-serve entry sets nothing: the guard belongs to the serve entries only' );

    my $linux = _entry_drive( 'linux', 'serve', undef );
    is( $linux->{reexecs}, 0, 'off darwin, serve entry: no re-exec' );
    is( $linux->{env_after}, '<absent>', 'off darwin, serve entry: nothing is set' );

    # The second pass is the re-exec'd process itself: it is born
    # with the variable standing, so its entry consults the guard,
    # sets nothing, and does not re-exec again - and the variable
    # is the environment its serve body starts under.
    my $second = _entry_drive( 'darwin', 'serve', 'YES' );
    is( $second->{reexecs}, 0, 'the re-exec happens once only: the born-guarded process does not re-exec again' );
    is( $second->{env_after}, 'YES',
        'the variable stands in the environment the serve body starts under' );
}

# --- C. The re-exec step itself, driven in children --------------------------
#
# The two cells in this section judge the real _serve_reexec, so
# they cannot run in this process: a successful re-exec replaces
# the process that calls it. Each cell spawns a child (through
# the GoRoutine spawn shape, the only spawn the fork guard
# allows) running a small driver the test writes into its
# temporary directory as data, in the shape t/1117 uses for its
# process-tree helper.

# _write_lines($path, @lines)
sub _write_lines {
    my ( $path, @lines ) = @_;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} "$_\n" for @lines;
    close $fh or die "Unable to close $path: $!";
    return $path;
}

# _slurp($path)
sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or return '';
    my $content = do { local $/; <$fh> };
    close $fh;
    return defined $content ? $content : '';
}

# _run_child(@argv)
# Spawns the child and waits for it, bounded; returns its raw
# exit status, or undef when it did not finish inside the bound.
sub _run_child {
    my (@argv) = @_;
    my $pid = Developer::Dashboard::GoRoutine::spawn( \@argv, {} );
    return undef if !$pid || $pid <= 0;
    my $deadline = time() + 30;
    while ( time() < $deadline ) {
        my $done = waitpid( $pid, WNOHANG );
        return $? if $done == $pid;
        select( undef, undef, undef, 0.1 );
    }
    kill 9, $pid;
    waitpid( $pid, 0 );
    return undef;
}

my $REPO_ROOT = do {
    require Cwd;
    Cwd::abs_path( File::Spec->catdir( $Bin, '..' ) );
};
my @CHILD_INC = map { '-I' . File::Spec->catdir( $REPO_ROOT, $_ ) }
  ( 'lib', 'blib/lib', 'blib/arch' );

{
    # The hardening cell: the real step, driven in a child with
    # the running-helper variable deleted - and again with it
    # empty - dies at once naming the missing variable. Before
    # the hardening, the step warned and exec'd with the path
    # dropped, and the process exited in silence.
    my $dir    = tempdir( CLEANUP => 1 );
    my $driver = _write_lines(
        File::Spec->catfile( $dir, 'hardening-driver.pl' ),
        q{use strict;},
        q{use warnings;},
        q{require File::Spec;},
        q{open STDIN, '<', File::Spec->devnull;},
        q{my ( $mode, $out_file ) = @ARGV;},
        q{open my $out, '>', $out_file or exit 97;},
        q{if ( $mode eq 'deleted' ) { delete $ENV{DEVELOPER_DASHBOARD_RUNNING_HELPER}; }},
        q{else { $ENV{DEVELOPER_DASHBOARD_RUNNING_HELPER} = ''; }},
        q{require Developer::Dashboard::Platform;},
        q{my $returned = eval { Developer::Dashboard::Platform::_serve_reexec('serve'); 1 };},
        q{my $error = $@;},
        q{print {$out} "returned\n" if $returned;},
        q{print {$out} "error: $error" if $error;},
        q{close $out;},
        q{exit( $returned ? 0 : 3 );},
    );
    for my $mode ( 'deleted', 'empty' ) {
        my $out_file = File::Spec->catfile( $dir, "hardening-$mode.out" );
        my $status   = _run_child( $^X, @CHILD_INC, $driver, $mode, $out_file );
        my $record   = _slurp($out_file);
        like( $record, qr/error: .*DEVELOPER_DASHBOARD_RUNNING_HELPER is not set/,
            "the real re-exec step, driven in a child with the helper variable $mode, dies at once naming the missing variable" );
        if ( $mode eq 'deleted' ) {
            ok( defined $status && ( $status >> 8 ) == 3,
                'the child reports that death: no silent exit on a bare program' );
        }
    }
}

{
    # The wrapper-shaped-invocation cell: with the helper variable
    # naming a wrapper-shaped path (a file whose contract is
    # arguments only, its command word baked in), the entry's
    # re-exec must address the core beside it - never the wrapper
    # itself - with the serve command and the arguments exactly as
    # the first pass received them. Both neighbours are recorders:
    # whichever the re-exec addresses writes its record, and the
    # argv it received.
    my $dir     = tempdir( CLEANUP => 1 );
    my $wrapper = _write_lines(
        File::Spec->catfile( $dir, 'serve-wrapper' ),
        q{use strict;},
        q{my $file = $ENV{DD_1120_WRAPPER_RECORD} or exit 98;},
        q{open my $fh, '>', $file or exit 97;},
        q{print {$fh} "addressed: wrapper\n";},
        q{print {$fh} 'argv: ', join( ' ', @ARGV ), "\n";},
        q{close $fh;},
        q{exit 0;},
    );
    my $core = _write_lines(
        File::Spec->catfile( $dir, '_dashboard-core' ),
        q{use strict;},
        q{my $file = $ENV{DD_1120_CORE_RECORD} or exit 98;},
        q{open my $fh, '>', $file or exit 97;},
        q{print {$fh} "addressed: core\n";},
        q{print {$fh} 'argv: ', join( ' ', @ARGV ), "\n";},
        q{print {$fh} 'guard: ', ( exists $ENV{OBJC_DISABLE_INITIALIZE_FORK_SAFETY} ? $ENV{OBJC_DISABLE_INITIALIZE_FORK_SAFETY} : '<absent>' ), "\n";},
        q{close $fh;},
        q{exit 0;},
    );
    my $driver = _write_lines(
        File::Spec->catfile( $dir, 'entry-driver.pl' ),
        q{use strict;},
        q{use warnings;},
        q{require File::Spec;},
        q{open STDIN, '<', File::Spec->devnull;},
        q{my ($helper_path) = @ARGV;},
        q{$ENV{DEVELOPER_DASHBOARD_RUNNING_HELPER} = $helper_path;},
        q{delete $ENV{OBJC_DISABLE_INITIALIZE_FORK_SAFETY};},
        q{require Developer::Dashboard::Platform;},
        q{no warnings qw(redefine once);},
        q{local *Developer::Dashboard::Platform::serve_platform = sub { 'darwin' };},
        q{@ARGV = ( '--workers', '3' );},
        q{Developer::Dashboard::Platform::guard_serve_entry('web-foreground');},
        q{exit 4;},
    );
    my $wrapper_record = File::Spec->catfile( $dir, 'wrapper.record' );
    my $core_record    = File::Spec->catfile( $dir, 'core.record' );
    local $ENV{DD_1120_WRAPPER_RECORD} = $wrapper_record;
    local $ENV{DD_1120_CORE_RECORD}    = $core_record;
    _run_child( $^X, @CHILD_INC, $driver, $wrapper );
    my $core_seen = _slurp($core_record);
    ok( $core_seen ne '' && !-f $wrapper_record,
        'with the helper variable naming a wrapper-shaped path, the re-exec addresses the core beside it, never the wrapper itself' );
    like( $core_seen, qr/^argv: web-foreground --workers 3$/m,
        'the core receives the serve command and the arguments exactly as the first pass received them, with nothing added and nothing lost' );
    like( $core_seen, qr/^guard: YES$/m,
        'the guard variable stands in the environment the re-exec is born under' );
}

done_testing;

__END__

=head1 NAME

t/1120-macos-serve-fork-safety.t - issue 330 macOS serve
fork-safety guard pins, re-shaped against the core entry

=head1 PURPOSE

Pins issue 330 as re-shaped after the acceptance failure and the
investigation that followed it: the fork-safety guard stands at
the core entry, in the platform layer, and where the guard had to
set the variable the entry re-execs itself, so the protection
stands from the serving process's exec rather than from a setenv
partway through its run. The pins judge the entry through the
contract the pin design names as the build's requirement:

  Developer::Dashboard::Platform::serve_fork_safety_guard()
      reads the platform from serve_platform() and, on darwin,
      sets $ENV{OBJC_DISABLE_INITIALIZE_FORK_SAFETY} to 'YES' when
      it is unset, leaving an operator's explicit value standing
      when it is set; off darwin it does nothing. It returns a
      verdict hash reference: { value => the value standing after
      the step, or undef when none stands; set_by_guard => true
      when this call set the value }.
  Developer::Dashboard::Platform::serve_platform()
      returns the platform string ($^O in the product).
  Developer::Dashboard::Platform::guard_serve_entry($command)
      the entry the core consults immediately after the command is
      shifted. For any command outside the three serve entries
      (serve, web-foreground, web-ssl-backend-foreground) it does
      nothing. For a serve entry it calls the guard step by its
      fully-qualified name; where the step set the variable, it
      re-execs the current program exactly once through
      _serve_reexec(); where an operator value already stood, it
      does not re-exec. It returns the value standing.
  Developer::Dashboard::Platform::_serve_reexec()
      re-execs the core with the serve command and the arguments
      exactly as the first pass received them. The core's address
      is built from the helper variable's directory: the variable
      names a file in the core's own directory - the staged
      command wrapper, whose command word is baked into it and
      whose contract is arguments only, or the core itself where
      the core set the variable - so the program addressed is the
      _dashboard-core beside it, never the variable's own path.
      A helper variable that is undefined or empty dies at once
      naming DEVELOPER_DASHBOARD_RUNNING_HELPER, before any exec;
      an exec that returns is likewise a failure and dies naming
      it, so a darwin serve never proceeds unguarded in silence.

Every step is called by its fully-qualified name at the point of
use, so a suite can stand the platform and the re-exec down with
local redefinitions, the shape t/1117 uses for the process table.
The in-process guard the first shape placed in RuntimeManager's
start_web is removed by the same ruling that shapes these pins:
exactly one guard stands in the product, at this entry, and these
pins judge no other.

=head1 WHY IT EXISTS

The first shape set the variable inside start_web, and its pins
proved the variable stood in the serve start path - but the Mac
acceptance run (named-set run 679) fell anyway: with the job-side
variable out, t/05's serve children died on the Objective-C
fork-safety abort, child after child on signal 6. The
investigation (Maya's report, accepted on issue 330) found why:
the variable is read by the Objective-C runtime when it
initialises in a process, so a setenv partway through the serving
process's life cannot establish the protection - the job-side
setting worked precisely because it stood at the exec of every
process. The forking process is the Starman master inside the
foreground serving process, and it holds a live FSEvents stream
at fork time on the real serve path. A third gap was code-proven:
the SSL backend helper never passes through start_web, so the
in-process step never ran there at all. The re-shaped guard
answers all three: it stands at the one entry every serving
process passes through, ahead of everything the process loads or
builds, and the re-exec makes the protection an exec-time fact.

=head1 WHEN TO USE

Run this test after changing the core entry, the platform guard,
or the set of serve entries. The pins run on the platform seam;
the macOS leg's serve cells running with the job-side variable
out are the real-environment evidence, and the timing-dependent
abort itself is not a pin target anywhere in this file.

=head1 HOW TO USE

Run it with prove from the repository root:

    prove -Ilib -Iblib/lib -Iblib/arch t/1120-macos-serve-fork-safety.t

The verdict cells drive the guard step directly with the platform
stood down to darwin or linux, scrubbing the guard variable first
so no job-side setting can satisfy them. The entry cells drive
guard_serve_entry with the re-exec stood down to a recorder that
captures the environment at the moment the re-exec would fire, so
the born-guarded fact is judged at the exec point itself; the
second-pass cell then drives the entry as the re-exec'd process
finds it, with the variable already standing. The last two cells
judge the real re-exec step, so each spawns a child running a
driver the test writes into its temporary directory: one drives
the step with the helper variable deleted, and again empty, and
judges the naming death; the other drives the whole entry with
the helper variable naming a wrapper-shaped path whose two
neighbours are recorders, and judges which program the re-exec
addresses and the exact argv and environment it is born with.

=head1 WHAT USES IT

Nothing in the product reads this file; it is a test. The release
metadata suite (t/15) requires the full POD heads this file
carries. The issue 330 acceptance reads these pins beside the
macOS leg's serve cells with the job-side variable out, and the
macOS watcher suites that stand as the unchanged regression
contract (t/1115 for the close verdict, t/1118 for the
delivery wait).

=head1 EXAMPLES

Example: with the platform stood down to darwin, the guard
variable deleted, and the re-exec stood down to a recorder,
guard_serve_entry('serve') sets the variable to YES and records
exactly one re-exec, with YES already standing in the environment
the recorder observes - the environment the new process is born
under. Driven again as that new process finds it, the entry
records no second re-exec, and the serve body starts under the
standing YES. With the variable preset to NO by an operator, the
same entry records no re-exec at all and the serve body starts
under the operator's NO. Driven for real in a child, with the
helper variable naming a wrapper in a scratch directory, the
re-exec lands on the recorder core beside the wrapper, which
records argv "web-foreground --workers 3" and the guard standing
at YES; and driven with the helper variable deleted, the step
dies in the child naming DEVELOPER_DASHBOARD_RUNNING_HELPER
before any exec happens.

=cut
