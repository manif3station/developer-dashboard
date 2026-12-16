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
# The investigation settled the mechanism (Maya, on
# Iris's piece 3 rig verdict at 42ed43a2, accepted by
# Ryan): DELIVERY, not deferral. The presentation stood
# as an application-modal session, and that session
# filters the menu item's action away - the menu tracks,
# the hint shows, the menu closes, and the action is
# never delivered, so the selection never reaches the
# helper at all. The deferral arm was excluded on the
# rig's own evidence: the helper idles in the default
# run-loop mode, a default-mode perform cannot survive
# the standing window's close unwinding the loop, and
# closing the window brought no successor either.
#
# The fix's ground follows: the presentation stops being
# application-modal. Felix's design is MODELESS (a
# window-modal session is a sheet, a sheet needs a
# parent window, and this helper's detail window is
# standalone): no modal run and no modal stop anywhere
# in the file, the verified render from 452 unchanged,
# the window ordered front on both roads, and the
# presentation's standing recorded on the controller so
# a successor selection can displace it. The displaced-
# successor discipline survives per road: the hint road
# cancels a pending deferred and defers the successor
# behind a standing presentation's successor, the
# command road presents its successor at once on the
# reused window.
#
# These pins are the source contract for that shape (the
# t/243 pattern): they read the helper's source and judge
# the named bodies, so they run on every leg. The
# extractor tracks brace depth from each signature, so
# its reach does not rest on the file's brace style, and
# fixture assertions below prove each judged body is
# reached to its end. At the modal head the mechanism
# assertions stand red for the settled reason, and the
# carried guards stand green.
#
# What this file cannot prove, and does not claim: the
# live switch itself on a real machine. That is the rig
# drive's evidence, re-run behind the new head.

use File::Spec;
use Test::More;

my $source = File::Spec->catfile( 'native', 'system_menu_helper_mac.m' );
open my $handle, '<', $source
  or die "Unable to read macOS system-menu helper '$source': $!";
my $contents = do { local $/; <$handle> };
close $handle
  or die "Unable to close macOS system-menu helper '$source': $!";

my @lines = split /\n/, $contents;
my $impl = 0;
for my $i ( 0 .. $#lines ) {
    if ( $lines[$i] =~ /^\@implementation/ ) { $impl = $i; last; }
}

# A method's body by brace depth: from its signature
# line (declarations, which end in a semicolon, are
# skipped) through the line where the depth first
# returns to zero. Braces inside string literals do not
# occur in the judged bodies.
sub _method_body {
    my ($signature) = @_;
    my $start;
    for my $i ( $impl .. $#lines ) {
        next if $lines[$i] =~ /;\s*$/;
        if ( $lines[$i] =~ /^\Q$signature\E/ ) { $start = $i; last; }
    }
    return undef if !defined $start;
    my $depth = 0;
    my @body;
    for my $i ( $start .. $#lines ) {
        push @body, $lines[$i];
        my $opens  = () = $lines[$i] =~ /\{/g;
        my $closes = () = $lines[$i] =~ /\}/g;
        $depth += $opens - $closes;
        last if $i > $start && $depth <= 0;
    }
    return join "\n", @body;
}

# A block inside a body: from the line carrying the
# marker through its own closing brace, by depth.
sub _block {
    my ( $body, $marker ) = @_;
    my @blines = split /\n/, $body;
    my $start;
    for my $i ( 0 .. $#blines ) {
        if ( $blines[$i] =~ /\Q$marker\E/ ) { $start = $i; last; }
    }
    return undef if !defined $start;
    my $depth = 0;
    my @block;
    for my $i ( $start .. $#blines ) {
        push @block, $blines[$i];
        my $opens  = () = $blines[$i] =~ /\{/g;
        my $closes = () = $blines[$i] =~ /\}/g;
        $depth += $opens - $closes;
        last if $i > $start && $depth <= 0;
    }
    return join "\n", @block;
}

my $present   = _method_body('- (void)presentDetailForName:');
my $open      = _method_body('- (void)openDetailForName:');
my $deferred  = _method_body('- (void)presentDeferredDetail:');
my $willclose = _method_body('- (void)windowWillClose:');
my $command   = _method_body('- (void)handleCommand:');
my $window_or_create = _method_body('- (NSWindow *)detailWindowOrCreate');
my $drain     = _method_body('- (void)processCommandQueue');

# Reach fixtures: each judged body is extracted to its
# end - the presentation's standing record, the command
# handler's last branch, the drain's deferred resume.
ok( $present && $present =~ /layout_complete/
      && $open && $deferred && $willclose
      && $command && $command =~ /\@"stop"/
      && $drain && $window_or_create,
    'the judged bodies are extracted whole, to their ends (fixture)' );

# The settled mechanism: no application-modal session
# stands anywhere in the helper - no modal run, no
# modal stop, and the modal-era properties are gone.
ok( $contents !~ /runModalForWindow/,
    'no application-modal session is run anywhere in the helper (AC1)' );
ok( $contents !~ /stopModal/,
    'no modal stop remains anywhere in the helper (AC1)' );
ok( $contents !~ /detailModalActive|detailWindowClosed/,
    'the modal-era presentation properties are removed (AC1)' );

# The presentation: the verified render stands - title
# and text set together, the layout forced and verified
# before any standing is recorded, an uncovered payload
# reported detail-failed with no presentation, an empty
# payload shown the explicit empty-output message.
ok( $present && $present =~ /window\.title/ && $present =~ /textView\.string/
      && $present =~ /ensureLayoutForTextContainer/,
    'the presentation sets title and text and forces the layout (AC2)' );
ok( $present && $present =~ /detail-failed/ && $present =~ /layoutComplete/,
    'an uncovered payload is reported detail-failed, never presented (AC2)' );
ok( $present && $present =~ /No output was captured for this item\./,
    'an empty payload presents the explicit empty-output message (AC2)' );

# On a verified render the window is ordered front on
# both roads: the order-front stands outside the
# report-only block, and the presentation records its
# standing and its entry's name.
my $report_block = $present ? _block( $present, 'if (report)' ) : undef;
ok( $present && $present =~ /makeKeyAndOrderFront/
      && !( $report_block && $report_block =~ /makeKeyAndOrderFront/ ),
    'the window is ordered front on both roads, not the report path alone (AC1)' );
ok( $present && $present =~ /self\.detailPresented = YES/
      && $present =~ /self\.presentedDetailName = name/,
    'the presentation records its standing and its entry (AC1)' );

# No command drain is armed inside the presentation:
# the modal-mode arming went with the session.
ok( $present && $present !~ /scheduleCommandDrainInModes/,
    'the presentation arms no command drain (AC1)' );

# Presented reporting keeps 452's shape: the event and
# its four fields, on the report path.
ok( $report_block && $report_block =~ /detail-presented/
      && $report_block =~ /payload_length/ && $report_block =~ /rendered_length/
      && $report_block =~ /origin_at_start/ && $report_block =~ /layout_complete/,
    'the presented report keeps its event and fields (AC1 guard)' );

# Closed reporting lives in windowWillClose: when the
# closing window is the detail window and a presentation
# stands, the closing is reported under the presented
# name and the standing is cleared.
ok( $willclose && $willclose =~ /detail-closed/ && $willclose =~ /presentedDetailName/
      && $willclose =~ /self\.detailPresented = NO/,
    'a close reports detail-closed under the presented name and clears the standing (AC3)' );

# The window stays a singleton: the create path returns
# the standing window, so a switch can never raise a
# duplicate.
ok( $window_or_create && $window_or_create =~ /if \(self\.detailWindow\) return self\.detailWindow;/,
    'the detail window is created once and reused on a switch (AC3)' );

# Hint road freshness, pinned by the cancellation
# itself (review 6365041654's successor item): a new
# selection cancels a pending deferred against the held
# dictionary - required, not an alternative to
# re-entry.
ok( $open && $open =~ /cancelPreviousPerformRequestsWithTarget/
      && $open =~ /\@selector\(presentDeferredDetail:\)/
      && $open =~ /self\.pendingDeferredDetail/,
    'a new selection cancels the pending deferred against its held dictionary (AC3)' );

# Hint road displacement: with a presentation standing,
# the successor defers in the default mode alone, and
# the deferred entry re-enters the road at its landing.
ok( $open && $open =~ /if \(self\.detailPresented\)/
      && $open =~ /NSDefaultRunLoopMode/ && $open =~ /pendingDeferredDetail = deferred/,
    'a selection against a standing presentation defers its successor (AC1)' );
ok( $deferred && $deferred =~ /openDetailForName/,
    'the deferred selection re-enters the road at its landing (AC1)' );

# Command road: the detail branch presents its
# successor at once - its modal block is gone from the
# branch - while the drain's deferred resume stands for
# the drain's other users.
my $detail_branch = $command ? _block( $command, 'if ([op isEqualToString:@"detail"])' ) : undef;
ok( $detail_branch && $detail_branch !~ /stopModal|insertObject:command atIndex:0|drainDeferred/
      && $detail_branch =~ /presentDetailForName:.*report:YES/s,
    'a detail command presents its successor at once through the reporting presentation, its modal block gone (AC1)' );
ok( $drain && $drain =~ /drainDeferred/,
    'the drain keeps its deferred resume for its other users (AC1 guard)' );

# The landing seam (Maya's hostile read at 34b9c897):
# the standing flag is cleared only by a close, so a
# deferred successor that re-enters the consult finds
# the displaced presentation still standing and defers
# again, at zero delay, for ever - the successor never
# presents. In the modal design the presentation's own
# end cleared the flag; in the modeless shape the
# displacement itself must end the standing, or the
# landing must present without re-consulting. Either
# sufficient shape satisfies this pin; the loop's
# absence under both is what it judges.
my $consult_block = $open ? _block( $open, 'if (self.detailPresented)' ) : undef;
my $ends_standing = $consult_block && $consult_block =~ /self\.detailPresented = NO/ ? 1 : 0;
my $presents_on_landing = $deferred && $deferred =~ /presentDetailForName/ ? 1 : 0;
ok( $ends_standing || $presents_on_landing,
    'a deferred successor can land: the displacement ends the standing it replaces, or the landing presents (AC1)' );

# Review 6368088744, comment 4943421559 (Maya's staging:
# HELD): a close is the user's last word on the window.
# A deferred successor still pending when the window
# closes must not land afterwards and reopen it: the
# close supersedes the pending selection, in the one
# funnel every close crosses.
ok( $willclose && $willclose =~ /cancelPreviousPerformRequestsWithTarget/
      && $willclose =~ /\@selector\(presentDeferredDetail:\)/
      && $willclose =~ /pendingDeferredDetail/,
    'a close cancels a pending deferred selection, so the window cannot reopen behind the user (AC3)' );

# Review 6368088744, comment 4943421574 (Maya's staging:
# HELD): freshness runs across the roads, not only
# within one. A presentation the command road makes
# while a hint deferral is pending is the newer
# selection; the older deferral must not land after it
# and displace it. The cancellation may live in the
# shared presentation or in the command branch - either
# home leaves no presentation standing over a live
# pending deferral.
my $presentation_cancels = $present && $present =~ /cancelPreviousPerformRequestsWithTarget/ ? 1 : 0;
my $branch_cancels = $detail_branch && $detail_branch =~ /cancelPreviousPerformRequestsWithTarget/ ? 1 : 0;
ok( $presentation_cancels || $branch_cancels,
    'a newer presentation cancels a pending hint deferral, so the last selection stands (AC3)' );

done_testing;

__END__

=head1 NAME

t/1148-issue450-detail-window-switching.t - issue 450 detail window switching pins

=head1 PURPOSE

Pins the macOS helper's modeless detail presentation, so selecting another
entry's hint popup while a detail window stands open presents the newly
selected entry: no application-modal session filters the selection away,
and a standing presentation is displaced per road.

=head1 WHY IT EXISTS

Issue 450: the standing detail window kept the first entry's title and
output when a second entry's hint was selected. The investigation settled
the mechanism as delivery - the application-modal session filtered the
menu action away before it ever reached the helper.

=head1 WHEN TO USE

Run with the system-menu suite on any leg; the behavioural proof of the
live switch is the Mac rig drive, not this file.

=head1 HOW TO USE

prove -Ilib t/1148-issue450-detail-window-switching.t

=head1 WHAT USES IT

The issue 450 branch's test suite; nothing in production code uses it.

=head1 EXAMPLES

A hint selection made while a presentation stands displaces it and
presents the new entry on the reused window; a detail command does the
same at once.

=cut
