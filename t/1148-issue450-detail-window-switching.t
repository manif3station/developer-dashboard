use strict;
use warnings;

# t/1148-issue450-detail-window-switching.t
#
# Issue 450: the macOS system menu's detail window does
# not switch to the newly selected item. A user opens one
# entry's detail window from its hint popup, leaves it
# open, and selects another entry's hint popup; the
# standing window keeps the first entry's title and
# output, and the second selection is silently ignored.
#
# The mapping (Maya, confirmed by Ryan, against master
# 32d63af2): the helper holds one detail window, created
# once and reused, and presentDetailForName:text:report:
# is the single presentation path - it sets the title
# and the text together and runs the window
# application-modal. Two roads lead into it. The command
# road is guarded: handleCommand:'s detail branch, when
# a presentation stands modal, stops the modal, returns
# the command to the front of the queue, and defers, so
# the successor presents after the unwind on the reused
# window. The hint-click road - hintItemClicked: into
# openDetailForName: into the same presentation - has
# no such handling anywhere: no modal check, no
# stopModal, no defer, so a selection made while a
# window stands is swallowed by the standing modal.
#
# The pins are the source contract for the confirmed fix
# shape (the t/243 pattern): the hint road takes the
# command road's displacement discipline - a selection
# arriving while a presentation stands ends that
# presentation with its window left standing and
# presents the new selection deferred, on the reused
# window, never as a nested modal. They read the
# helper's source and judge the road's own bodies, so
# they run on every leg; at master the displacement
# assertions stand red for the reason above, and the
# guards beside them stand green.
#
# What this file cannot prove, and does not claim:
# whether the second click's handler fires during the
# modal and dies at the nested run, or is never
# delivered in the modal's modes, and the live switch
# itself on a real machine. Those are the rig drive's
# evidence (piece 3 of Iris's session plan: a second
# entry's hint clicked with the window open), which
# settles the delivery question behind these pins.

use File::Spec;
use Test::More;

my $source = File::Spec->catfile( 'native', 'system_menu_helper_mac.m' );
open my $handle, '<', $source
  or die "Unable to read macOS system-menu helper '$source': $!";
my $contents = do { local $/; <$handle> };
close $handle
  or die "Unable to close macOS system-menu helper '$source': $!";

# A method's body: from its signature line to the first
# line that is a closing brace alone, the file's own
# method layout throughout. The search begins at the
# @implementation and skips signature lines ending in a
# semicolon: those are the @interface declarations, and
# anchoring on one runs the extraction through whatever
# follows the declaration instead of the method itself -
# the two hint-road methods are declared in the
# interface, so their extractions never reached the
# real bodies until this was corrected (Iris's pin
# check, proven by mutation in both directions).
sub _method_body {
    my ($signature) = @_;
    my @lines = split /\n/, $contents;
    my $impl = 0;
    for my $i ( 0 .. $#lines ) {
        if ( $lines[$i] =~ /^\@implementation/ ) { $impl = $i; last; }
    }
    my $start;
    for my $i ( $impl .. $#lines ) {
        next if $lines[$i] =~ /;\s*$/;
        if ( $lines[$i] =~ /^\Q$signature\E/ ) { $start = $i; last; }
    }
    return undef if !defined $start;
    my @body;
    for my $i ( $start .. $#lines ) {
        push @body, $lines[$i];
        last if $i > $start && $lines[$i] eq '}';
    }
    return join "\n", @body;
}

my $hint_click = _method_body('- (void)hintItemClicked:');
my $open_detail = _method_body('- (void)openDetailForName:');
my $present = _method_body('- (void)presentDetailForName:');
my $command = _method_body('- (void)handleCommand:');
my $window_or_create = _method_body('- (NSWindow *)detailWindowOrCreate');

ok( $hint_click && $open_detail && $present && $command && $window_or_create,
    'the helper source carries the presentation paths the pins judge (fixture)' );

# The hint road: the click handler and its presentation
# entry, read together.
my $hint_road = join "\n", grep { defined } ( $hint_click, $open_detail );

# The standing modal is consulted on the hint road, or
# at the head of the presentation both roads share,
# before any modal run: a selection is never presented
# blind into a standing session. The consultation is a
# conditional read - the presentation's own assignment
# of the flag, and its arming of the command drain for
# the modal's duration, stand in that head at master
# and satisfy nothing here.
my $present_head = '';
if ($present) {
    my ($head) = $present =~ /\A(.*?runModalForWindow)/s;
    $present_head = $head // '';
}
my $head_consults = $present_head =~ /if\s*\([^)]*detailModalActive/s ? 1 : 0;
ok( $hint_road =~ /if\s*\([^)]*detailModalActive/s || $head_consults,
    'a hint selection consults the standing presentation before presenting (AC1)' );

# A standing presentation is ended from the hint road,
# as the command road ends it, or the selection is
# routed into the command machinery that does.
ok( $hint_road =~ /stopModal/ || $present_head =~ /stopModal/
      || $hint_road =~ /handleCommand|commandQueue/,
    'a hint selection ends the standing presentation, or routes where it is ended (AC1)' );

# The successor is deferred behind the unwind, in the
# command road's own vocabulary or an equivalent
# scheduling of the presentation after the stop - never
# presented inside the standing session. On the shared
# presentation's head, the deferral shape is the
# consultation returning before the modal run.
my $head_defers = $head_consults && $present_head =~ /return\s*;/ ? 1 : 0;
ok( $hint_road =~ /drainDeferred|scheduleCommandDrain|insertObject|performSelector|dispatch_async|NSTimer/ || $head_defers,
    'the newly selected presentation is deferred behind the standing one (AC1)' );

# Guards: the disciplines the fix must not break. The
# presentation still sets the title and the text
# together, ahead of its one modal run, so a presented
# pair always names one entry.
my $title_at = $present ? index( $present, 'window.title' ) : -1;
my $text_at  = $present ? index( $present, 'textView.string' ) : -1;
my $modal_at = $present ? index( $present, 'runModalForWindow' ) : -1;
ok( $title_at >= 0 && $text_at >= 0 && $title_at < $modal_at && $text_at < $modal_at,
    'the presentation sets title and text together before its modal run (AC2)' );
my $modal_runs = $present ? () = $present =~ /runModalForWindow/g : 0;
is( $modal_runs, 1,
    'the presentation runs its modal exactly once (AC3)' );

# The window stays a singleton: the create path returns
# the standing window, so a switch can never raise a
# duplicate.
ok( $window_or_create && $window_or_create =~ /if \(self\.detailWindow\) return self\.detailWindow;/,
    'the detail window is created once and reused on a switch (AC3)' );

# The command road's displacement stands intact: the
# fix adds the discipline to the hint road without
# taking it from the road that already carries it.
ok( $command && $command =~ /detailModalActive/ && $command =~ /stopModal/
      && $command =~ /insertObject:command atIndex:0/,
    'the command road still displaces a standing presentation (AC1 guard)' );

# The interleave seam (Maya's hostile read at
# 29af6546, Ryan's adjudication: closed on the code
# fact): A stands, B is selected and deferred, and C is
# selected inside the unwind interval, before B's
# deferred presentation can land. C takes the direct
# path, no modal standing at its instant; when C's
# presentation ends, B's deferred lands and presents B
# - the earlier selection standing last, against the
# latest-selection rule. The deferred entry point must
# not bypass the consult its own road established:
# either it re-enters the consult when it lands, so a
# standing later selection displaces it again, or a new
# selection cancels a pending deferred outright. The
# pin judges that outcome's guarantee, not which of
# the two shapes carries it.
my $deferred = _method_body('- (void)presentDeferredDetail:');
my $reenters = $deferred && $deferred =~ /openDetailForName/ ? 1 : 0;
my $cancels = $hint_road =~ /cancelPreviousPerformRequests/ ? 1 : 0;
ok( $reenters || $cancels,
    'a deferred selection cannot displace a later one: it re-enters the consult, or a new selection cancels it (AC3)' );

done_testing;

__END__

=head1 NAME

t/1148-issue450-detail-window-switching.t - issue 450 detail window switching pins

=head1 PURPOSE

Pins the macOS helper's hint-click road taking the command road's
displacement discipline, so selecting another entry's hint popup while a
detail window stands open presents the newly selected entry.

=head1 WHY IT EXISTS

Issue 450: the standing detail window kept the first entry's title and
output when a second entry's hint was selected, and the selection was
silently ignored - the hint road had no modal handling where the command
road had it.

=head1 WHEN TO USE

Run with the system-menu suite on any leg; the behavioural proof of the
live switch is the Mac rig drive, not this file.

=head1 HOW TO USE

prove -Ilib t/1148-issue450-detail-window-switching.t

=head1 WHAT USES IT

The issue 450 branch's test suite; nothing in production code uses it.

=head1 EXAMPLES

A hint selection made while a presentation stands ends that presentation
and presents the new entry deferred, on the reused window.

=cut
