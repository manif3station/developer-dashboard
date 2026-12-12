#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use Developer::Dashboard::IndicatorStore::Watch ();

# The darwin seam, stubbed: this leg cannot stage Mac::FSEvents, so the
# test supplies the module itself. Pre-seeding %INC makes the backend's
# require a no-op success, and the stub package at the foot of this file
# provides the stream. Its behaviour is switched per scenario through the
# stub's package variables: stop returns undef without dying (the healthy
# 0.22 shape Peter's probe recorded on the Mac node), or stop dies.
$INC{'Mac/FSEvents.pm'} = 'stubbed by t/1112';

sub _darwin_watcher {
    local $^O = 'darwin';
    return Developer::Dashboard::IndicatorStore::Watch->new;
}

my $root = tempdir( CLEANUP => 1 );
my $child = File::Spec->catdir( $root, 'indicator' );
make_path($child);

# Pin 1: a stop returning undef without dying closes cleanly.
{
    $Mac::FSEvents::STOP_MODE  = 'undef';
    $Mac::FSEvents::WATCH_MODE = 'handle';
    my $watcher = _darwin_watcher();
    ok( $watcher, 'darwin seam: watcher builds on the stubbed stream module' );
    ok( $watcher->configure( 'inv-1', [ $root, $child ] ),
        'undef-stop stream: configure succeeds' );
    ok( $watcher->close, 'undef-stop stream: close reports success' );
    ok( !defined $watcher->last_error,
        'undef-stop stream: close leaves no error' );
}

# Pin 2: a stop that dies still fails the close, with its error.
{
    $Mac::FSEvents::STOP_MODE  = 'die';
    $Mac::FSEvents::WATCH_MODE = 'handle';
    my $watcher = _darwin_watcher();
    ok( $watcher->configure( 'inv-2', [ $root, $child ] ),
        'dying-stop stream: configure succeeds' );
    ok( !$watcher->close, 'dying-stop stream: close reports failure' );
    like( $watcher->last_error // q{},
        qr/Unable to stop macOS FSEvents: stub stop explosion/,
        'dying-stop stream: the close error carries the stop error' );
}

# Pin 3: after an undef-stop close the watcher stays disabled, and a fresh
# configure on the same object works.
{
    $Mac::FSEvents::STOP_MODE  = 'undef';
    $Mac::FSEvents::WATCH_MODE = 'handle';
    my $watcher = _darwin_watcher();
    ok( $watcher->configure( 'inv-3', [ $root, $child ] ),
        'post-close reuse: first configure succeeds' );
    ok( $watcher->close, 'post-close reuse: the undef-stop close succeeds' );
    ok( !$watcher->unchanged('inv-3'),
        'post-close reuse: the closed watcher stays disabled' );
    ok( $watcher->configure( 'inv-3b', [ $root, $child ] ),
        'post-close reuse: a fresh configure on the same object works' );
    ok( $watcher->close, 'post-close reuse: the fresh stream closes cleanly' );
}

# Pin 4: the configure path's cleanup verdict. When the stream cannot be
# built (watch returns no handle), configure fails - but a cleanup stop
# that merely returns undef must not be reported as a cleanup failure.
{
    $Mac::FSEvents::STOP_MODE  = 'undef';
    $Mac::FSEvents::WATCH_MODE = 'none';
    my $watcher = _darwin_watcher();
    ok( !$watcher->configure( 'inv-4', [ $root, $child ] ),
        'cleanup verdict: configure fails when no stream handle is returned' );
    like( $watcher->last_error // q{},
        qr/Unable to configure macOS FSEvents: FSEvents did not return a readable event stream/,
        'cleanup verdict: the configure error names the stream failure' );
    unlike( $watcher->last_error // q{}, qr/cleanup failed/,
        'cleanup verdict: a healthy cleanup stop is not reported as failed' );
}

done_testing;

package Mac::FSEvents;

# Stub of the native event module for the darwin seam. Only the surface
# Watch's macOS backend touches: new, watch, read_events, stop. The 0.22
# contract, as its own documentation and DESTROY state it, gives stop no
# return value; the healthy mode therefore returns undef.

our $STOP_MODE  = 'undef';
our $WATCH_MODE = 'handle';
our @PIPES;

sub new {
    my ( $class, $args ) = @_;
    return bless { args => $args }, $class;
}

sub watch {
    my ($self) = @_;
    return if $WATCH_MODE eq 'none';
    pipe( my $reader, my $writer ) or die "Unable to create stub pipe: $!";
    push @PIPES, [ $reader, $writer ];
    return $reader;
}

sub read_events { return () }

sub stop {
    my ($self) = @_;
    die "stub stop explosion\n" if $STOP_MODE eq 'die';
    return;
}

1;

__END__

=head1 NAME

t/1112-macos-watcher-close.t - macOS watcher close verdict pins

=head1 PURPOSE

Pins issue 326: the macOS watcher backend must judge a stream's stop by
whether it died, not by its return value. Mac::FSEvents' stop has no
return value in its contract - it returns undef on a completely healthy
cycle, and the module itself calls it in void context - so a backend that
rests its close verdict on that return reports every healthy close as
"Unable to stop macOS FSEvents: stop returned false". These pins hold
the close, and the configure path's cleanup verdict, to the die-based
judgement.

=head1 WHY IT EXISTS

An all-legs run at master cf00f9b8 failed on the macOS leg in two places
from this one verdict: t/669's native close test, and t/673's no-stderr
assertions, where the two callers that warn on a failed watcher close
(Web::App and SkillDispatcher) printed the false verdict on every run
that closed those watchers. The investigation (Maya's report, accepted
into issue 326) established the mechanism on the node's own evidence: an
isolated probe of Mac::FSEvents 0.22 - new, watch, a delivered batch of
events, then stop - returned undef from stop with no error.

=head1 WHEN TO USE

Run this test after changing IndicatorStore::Watch's macOS backend, its
close path, or the configure cleanup. The AMD64 leg cannot stage the
native module, so the pins run on the darwin seam with a stubbed stream;
the Mac leg's own t/669 and t/673 runs are the real-module evidence.

=head1 HOW TO USE

Run it with prove from the repository root:

    prove -Ilib -Iblib/lib -Iblib/arch t/1112-macos-watcher-close.t

The stub stream's behaviour is switched per scenario through its package
variables: stop returning undef (the healthy shape), stop dying (the
failure shape), and watch returning no handle (the configure-cleanup
shape).

=head1 WHAT USES IT

Nothing in the product reads this file; it is a test. The release
metadata suite (t/15) requires the full POD heads this file carries.
The neighbouring watcher suites cover the adjacent ground: t/669 pins
the native backends end to end on each platform, and t/673 pins the
benchmark's no-stderr contract that this verdict used to break.

=head1 EXAMPLES

Example: a stubbed stream whose stop returns undef configures, closes
with no error recorded, stays disabled, and accepts a fresh configure on
the same watcher object. The same stream with a dying stop fails its
close, and the watcher's last_error reads "Unable to stop macOS
FSEvents: stub stop explosion". A stream whose watch returns no handle
fails configure with the stream error alone - no cleanup-failure suffix
for a cleanup stop that merely returned undef.
