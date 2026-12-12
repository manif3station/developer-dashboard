#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;

use lib 'lib';
use lib 'blib/lib';
use lib 'blib/arch';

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
      re-execs the current program with its original arguments;
      an exec that returns is a failure and dies naming it, so a
      darwin serve never proceeds unguarded in silence.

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
finds it, with the variable already standing.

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
under the operator's NO.

=cut
