#!/usr/bin/env perl

use strict;
use warnings;

use File::Temp qw(tempdir);
use Test::More;

use lib 'lib';
use lib 'blib/lib';
use lib 'blib/arch';

use Developer::Dashboard::FileRegistry ();
use Developer::Dashboard::PathRegistry ();
use Developer::Dashboard::RuntimeManager ();

# t/1120-macos-serve-fork-safety.t - the issue 330 pins.
# Full POD at the end of the file.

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

# _guard_step()
# Drives the contract's guard step, returning its return value (or
# undef when the step does not exist yet).
sub _guard_step {
    my $result = eval { Developer::Dashboard::RuntimeManager::_serve_fork_safety_guard() };
    return $result;
}

package Local::ServeGuardStubServer {
    sub new { my ( $class, %args ) = @_; return bless \%args, $class; }
    sub run { return 'stub server ran'; }
}

package main;

# --- A. The guard step's own verdicts, on the platform seam --------------

{
    ok( Developer::Dashboard::RuntimeManager->can('_serve_fork_safety_guard'),
        'the guard step stands under its contract name' );
    ok( Developer::Dashboard::RuntimeManager->can('_serve_platform'),
        'the platform seam stands under its contract name' );

    _with_env( undef, sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::RuntimeManager::_serve_platform = sub { 'darwin' };
        my $returned = _guard_step();
        is( $ENV{$GUARD_VAR}, 'YES',
            'on darwin, with the variable unset, the step sets the guard to YES' );
        is( $returned, 'YES', 'the step reports the value it set' );
    } );

    _with_env( 'NO', sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::RuntimeManager::_serve_platform = sub { 'darwin' };
        my $returned = _guard_step();
        is( $ENV{$GUARD_VAR}, 'NO',
            'on darwin, an operator value already standing is left standing' );
        is( $returned, 'NO', 'the step reports the operator value it left' );
    } );

    _with_env( 'YES', sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::RuntimeManager::_serve_platform = sub { 'darwin' };
        my $returned = _guard_step();
        is( $ENV{$GUARD_VAR}, 'YES',
            'on darwin, an operator YES stands as set' );
        is( $returned, 'YES', 'the step reports the operator YES it left' );
    } );

    _with_env( undef, sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::RuntimeManager::_serve_platform = sub { 'linux' };
        my $returned = _guard_step();
        ok( !exists $ENV{$GUARD_VAR},
            'off darwin, the step sets nothing' );
        ok( !defined $returned, 'off darwin, the step reports that nothing stands' );
    } );

    _with_env( undef, sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::RuntimeManager::_serve_platform = sub { 'darwin' };
        _guard_step();
        _guard_step();
        is( $ENV{$GUARD_VAR}, 'YES', 'the step is idempotent: driven twice, the guard stands once' );
    } );
}

# --- B. Ordering: the guard stands before the serve builds anything ------

sub _manager {
    my (%args) = @_;
    my $home  = tempdir( CLEANUP => 1 );
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    return Developer::Dashboard::RuntimeManager->new(
        config      => bless( {}, 'Local::ServeGuardStub' ),
        files       => $files,
        paths       => $paths,
        runner      => bless( {}, 'Local::ServeGuardStub' ),
        collectors  => bless( {}, 'Local::ServeGuardStub' ),
        app_builder => $args{app_builder},
    );
}

{
    my $builder_seen;
    my $companion_seen;
    my $manager = _manager(
        app_builder => sub {
            $builder_seen = exists $ENV{$GUARD_VAR} ? $ENV{$GUARD_VAR} : '<absent>';
            return Local::ServeGuardStubServer->new;
        },
    );
    _with_env( undef, sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::RuntimeManager::_serve_platform = sub { 'darwin' };
        # The companion's own start binds a listener; the pin judges
        # the environment at the point it would start, so the
        # companion stands down to a recorder here.
        local *Developer::Dashboard::RuntimeManager::_start_websocket_companion = sub {
            $companion_seen = exists $ENV{$GUARD_VAR} ? $ENV{$GUARD_VAR} : '<absent>';
            return 1;
        };
        local $SIG{__WARN__} = sub { };
        eval { $manager->start_web( foreground => 1, port => 17899 ) };
    } );
    ok( defined $builder_seen, 'the foreground serve start reached the app build' );
    is( $builder_seen, 'YES',
        'the guard already stands when the serve builds its app' );
    is( $companion_seen, 'YES',
        'the guard already stands when the websocket companion would start' );
}

{
    my $background_seen;
    my $manager = _manager( app_builder => sub { return Local::ServeGuardStubServer->new; } );
    _with_env( undef, sub {
        no warnings qw(redefine once);
        local *Developer::Dashboard::RuntimeManager::_serve_platform = sub { 'darwin' };
        # The background entry spawns the real serve process; the
        # pin judges the environment at the point of the spawn, so
        # the entry stands down to a recorder here.
        local *Developer::Dashboard::RuntimeManager::_start_web_background = sub {
            my ( $self, %args ) = @_;
            $background_seen = exists $ENV{$GUARD_VAR} ? $ENV{$GUARD_VAR} : '<absent>';
            return 4242;
        };
        local $SIG{__WARN__} = sub { };
        eval { $manager->start_web( port => 17899 ) };
    } );
    ok( defined $background_seen, 'the background serve start reached its spawn point' );
    is( $background_seen, 'YES',
        'the guard already stands when the serve process is spawned, so the child inherits it' );
}

done_testing;

__END__

=head1 NAME

t/1120-macos-serve-fork-safety.t - issue 330 macOS serve
fork-safety guard pins

=head1 PURPOSE

Pins issue 330: where the serve starts on macOS, the product sets
the Objective-C fork-safety guard before anything that can acquire
a watcher, so a serve process never forks with a live FSEvents
stream unguarded. The pins judge the guard through the contract
the pin design names as the build's requirement:

  Developer::Dashboard::RuntimeManager::_serve_fork_safety_guard()
      reads the platform from _serve_platform() and, on darwin,
      sets $ENV{OBJC_DISABLE_INITIALIZE_FORK_SAFETY} to 'YES' when
      it is unset, leaving an operator's explicit value standing
      when it is set; off darwin it does nothing. It returns the
      value standing after the step, or undef when none stands.
  Developer::Dashboard::RuntimeManager::_serve_platform()
      returns the platform string ($^O in the product).

Both are called by their fully-qualified names at the point of
use, so a suite can stand the platform down with a local
redefinition, the shape t/1117 uses for the process table. The
wiring requirement: the serve start path (RuntimeManager's
start_web, ahead of its foreground and background entries) invokes
the guard step before the app is built, before the websocket
companion starts, and before any serve process is spawned.

=head1 WHY IT EXISTS

Build 673's macOS leg lost its serve children at fork with the
Objective-C fork-safety abort, because the process held a live
FSEvents stream and no fork-safety guard stands anywhere in the
product - no environment guard, no atfork protection, in lib,
share, bin or the build files. The investigation (Maya's report,
accepted into issue 330) classified the exposure as latent, not
proven live: the product's own subprocess paths all use
posix_spawn, and the one plain fork in the serve tree happens in a
master that holds no stream, because watchers are acquired lazily
on request paths. The exposure goes live the day any plain fork
lands in a stream-holding process, and nothing would warn us.
Peter's job-side environment setting after build 673 protects the
leg's runs; it is not the product carrying its own guard, which is
what these pins hold the build to.

=head1 WHEN TO USE

Run this test after changing the serve start path, the guard step,
or the watcher acquisition points in the serve tree. The pins run
on the platform seam; the macOS leg's serve cells running under
the product's own protection are the real-environment evidence,
and the timing-dependent abort itself is not a pin target anywhere
in this file.

=head1 HOW TO USE

Run it with prove from the repository root:

    prove -Ilib -Iblib/lib -Iblib/arch t/1120-macos-serve-fork-safety.t

The value cells drive the guard step directly with the platform
stood down to darwin or linux, scrubbing the guard variable first
so no job-side setting can satisfy them. The ordering cells drive
the real start_web on the seam: the app builder is a stub that
records the environment at build time, and the two points whose
own starts would bind or spawn (the websocket companion, the
background entry) stand down to recorders that capture the
environment at the exact point they were reached.

=head1 WHAT USES IT

Nothing in the product reads this file; it is a test. The release
metadata suite (t/15) requires the full POD heads this file
carries. The issue 330 acceptance reads these pins beside the
macOS watcher suites that stand as the unchanged regression
contract (t/1115 for the close verdict, t/1118 for the
delivery wait) and the macOS leg's serve cells.

=head1 EXAMPLES

Example: with the platform stood down to darwin and the guard
variable deleted, one call of the guard step leaves the variable
standing at YES, and a foreground serve start driven immediately
afterwards builds its app with the variable already at YES in the
environment the builder observes. With the variable preset to NO
by an operator, the same step leaves NO standing and reports NO:
the serve is never left unguarded by silence, and a deliberate
setting is never overridden in silence either.

=cut
