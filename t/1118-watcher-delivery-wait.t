#!/usr/bin/env perl

use strict;
use warnings;

BEGIN { $INC{'Mac/FSEvents.pm'} = 't1118-stub'; }

package Mac::FSEvents;
our @STREAMS;
sub new {
    my ( $class, @args ) = @_;
    pipe( my $read, my $write ) or die "pipe: $!";
    my $self = bless { read => $read, write => $write }, $class;
    push @STREAMS, $self;
    return $self;
}
sub deliver_all { $_->deliver for @STREAMS; return 1 }
sub watch { my ($self) = @_; return $self->{read} }
sub stop { return undef }    # Mac::FSEvents 0.22 healthy behaviour
sub read_events {
    my ($self) = @_;
    my $buffer;
    sysread( $self->{read}, $buffer, 4096 );
    return ('t1118-event');
}
sub deliver { my ($self) = @_; syswrite( $self->{write}, 'x' ); return 1 }

package main;
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use lib 'lib';
use lib 'blib/lib';
use lib 'blib/arch';

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

# t/1118-watcher-delivery-wait.t - the issue 335 pins. Full POD at
# the end of the file.

local $^O = 'darwin';

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $runtime  = Developer::Dashboard::PageRuntime->new( paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth => $auth, config => $config, pages => $store,
    runtime => $runtime, sessions => $sessions,
);
my $page = Developer::Dashboard::PageDocument->new(
    id => 'sample', title => 'Sample', layout => { body => 'body text' } );
$store->save_page($page);

# _nav_render_after_delivery($app, $page, $marker, $attempts)
# The delivery wait in the shape t/08's treatment uses: poll the
# render itself until it carries the marker or the bound expires,
# and return the last render either way. Polling the render (not
# the watcher's unchanged()) leaves the invalidation signal for
# the App's own snapshot state machine to consume.
sub _nav_render_after_delivery {
    my ( $app, $page, $marker, $attempts ) = @_;
    my $html = '';
    for ( 1 .. $attempts ) {
        $html = $app->_nav_items_html(
            page            => $page,
            runtime_context => { params => {} },
        );
        return $html if $html =~ $marker;
        select( undef, undef, undef, 0.01 );
    }
    return $html;
}

my $render1 = $app->_nav_items_html(
    page => $page, runtime_context => { params => {} } );
is( $render1, '', 'with no nav files the render is empty and the snapshot is stored' );

$store->save_page( Developer::Dashboard::PageDocument->new(
    id => 'nav/form.tt', title => 'Form Nav',
    layout => { body => '<form id="nav-form"></form><div id="nav-form-body"></div>' } ) );
my $raw = File::Spec->catfile( $paths->dashboards_root, 'nav', 'here.tt' );
open my $fh, '>', $raw or die $!;
print {$fh} "[% index = '/app/index' %]\n<a href=[% index %]>[% index %]</a>\n";
close $fh or die $!;

my $withheld = $app->_nav_items_html(
    page => $page, runtime_context => { params => {} } );
is( $withheld, '',
    'with delivery withheld the render serves the cached fragment (the exposure)' );

my $short_wait = _nav_render_after_delivery( $app, $page, qr/nav-form/, 20 );
is( $short_wait, '',
    'the delivery wait observes nothing while delivery is withheld' );

Mac::FSEvents::deliver_all();
my $waited = _nav_render_after_delivery( $app, $page, qr/nav-form/, 500 );
like( $waited, qr/nav-form/,
    'once delivery lands the wait observes it and returns the fresh render' );

my $after = $app->_nav_items_html(
    page => $page, runtime_context => { params => {} } );
like( $after, qr/nav-form/,
    'a plain render after the wait serves the fresh fragment' );

done_testing;

__END__

=head1 NAME

t/1118-watcher-delivery-wait.t - issue 335 watcher delivery wait
pins

=head1 PURPOSE

Pins issue 335: a watcher-dependent suite must wait for event
delivery before judging a re-render, now that the saved-nav
snapshot cache stays live on macOS. The file judges the
delivery-wait shape the treatment applies, on the darwin seam:
poll the render itself, in a bounded loop, until it carries the
expected content or the bound expires - judging that delivery
happens within the bound, never how fast the platform delivers.

=head1 WHY IT EXISTS

Issue 326 corrected the macOS watcher backend's close verdict, and
with the verdict fixed the close that runs at every watcher
reconfigure stopped failing - so the saved-nav watcher and its
snapshot cache, which the old verdict had been silently disabling
on macOS all along, went live. The web update coverage suite's
write-then-render cells then lost the FSEvents delivery race on
the Mac leg (build 675, tests 100 to 103): they judged a re-render
that legitimately served the cached fragment because the change
event had not been delivered yet. The investigation that
established the mechanism (Maya's report, accepted into issue 335)
showed the same call sequence at the old head ending with the
watcher gone and the cache unusable, and at the corrected head
with the cache live and the render stale until delivery.

=head1 WHEN TO USE

Run this test after changing the saved-nav snapshot state machine,
the macOS watcher's delivery path, or the delivery-wait shape the
treated suites use. The pins run on the darwin seam with a stubbed
stream; the Mac leg's own run of the treated t/08 suite is the
real-module evidence.

=head1 HOW TO USE

Run it with prove from the repository root:

    prove -Ilib -Iblib/lib -Iblib/arch t/1118-watcher-delivery-wait.t

The file drives a real Web::App and PageStore through the
saved-nav snapshot flow against a stub Mac::FSEvents whose stop
returns undef, the module's healthy behaviour, with event delivery
under the test's control. The stub's stream handle is a pipe:
delivery is a byte written to it, because the backend's unchanged()
keys on the handle's readability before it ever calls read_events,
so the stub models the handle, not only the queue. The wait polls
_nav_items_html rather than the watcher's unchanged(), because
unchanged() consumes the very events the App's snapshot state
machine must see to invalidate; polling the render lets each
attempt run the real state machine.

=head1 WHAT USES IT

Nothing in the product reads this file; it is a test. The release
metadata suite (t/15) requires the full POD heads this file
carries. The issue 335 acceptance reads these pins beside the
treated t/08 suite, which passes whole on the Mac leg with the
cache live; t/669 holds the bounded-poll shape the watcher suites
already use, and t/1115 the seam pattern this file's stub follows.

=head1 EXAMPLES

Example: with the snapshot stored and delivery withheld, the
re-render after a nav write serves the cached fragment - the
exposure. A short wait over the withheld delivery returns that
same stale fragment, fabricating nothing. Once the delivery byte
is written, the wait observes it inside its bound and returns the
fresh render, and a plain render afterwards is fresh too, because
the invalidation the wait triggered persists.

=cut
