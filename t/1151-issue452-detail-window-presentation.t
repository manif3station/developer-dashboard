use strict;
use warnings;

# t/1151-issue452-detail-window-presentation.t
#
# Issue 452: a system-menu item's detail window can open
# blank while its payload is non-empty - the text is present
# to accessibility clients but is not visibly rendered, at
# first presentation, after focusing, and after a wait. The
# payload path is sound; the failure is in the macOS helper's
# presentation path, which on master sets the text view's
# string on the one reused window and runs the modal session
# with nothing forcing a layout or display pass, nothing
# re-establishing the view state the first creation had, and
# nothing verifying that the render happened.
#
# These pins sit at the helper's own protocol, the seam the
# Runner already drives. The contract they specify:
#
# - {"op":"detail","name":N} opens the named item's detail
#   window through the same path as the hint click, and
#   {"op":"detail-close"} ends the presentation as the
#   window's Close button does.
# - A presentation is reported on the helper's stdout as
#   {"event":"detail-presented","name":N,
#    "payload_length":P,"rendered_length":R,
#    "origin_at_start":true,"layout_complete":true}
#   once the window stands presented and laid out - never
#   before its layout completes.
# - A presentation that cannot be verified is reported as
#   {"event":"detail-failed","name":N,"reason":...} - a
#   rendering failure surfaces, it is never a silent blank.
#
# At master the helper speaks none of this: its command set
# is run, icon, payloads, remove and stop, and no
# presentation is ever reported, so every pin here stands
# red on the Mac leg. The file runs only where the helper
# runs: it compiles the helper from native/
# system_menu_helper_mac.m with the same flags Makefile.PL
# uses and drives it over stdin/stdout. Everywhere else it
# skips, as the other Mac-only files do; the visible render
# itself is the rig session's proof, not this file's claim.

use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use IPC::Open3 qw(open3);
use IO::Select;
use JSON::XS qw(encode_json decode_json);
use Symbol qw(gensym);

plan skip_all =>
  'the macOS system menu helper builds and runs on darwin only'
  unless $^O eq 'darwin';

my $repo = File::Spec->rel2abs( File::Spec->catdir( 'native' ) );
my $src  = File::Spec->catfile( $repo, 'system_menu_helper_mac.m' );
plan skip_all => 'the macOS helper source is not present'
  unless -f $src;

my $dir    = tempdir( CLEANUP => 1 );
my $helper = File::Spec->catfile( $dir, 'system_menu_helper' );
my $build  = system( 'cc', '-fobjc-arc',
    '-Werror=deprecated-declarations', '-o', $helper, $src,
    '-framework', 'AppKit', '-framework', 'Foundation' );
plan skip_all => 'the macOS helper does not build in this environment'
  unless $build == 0 && -x $helper;

my ( $in, $out );
my $err = gensym;
my $pid = open3( $in, $out, $err, $helper );
my $sel = IO::Select->new($out);
my $buffer = q{};

sub _send {
    my ($command) = @_;
    print {$in} encode_json($command) . "\n";
    $in->flush;
    return;
}

# The next helper event, or undef when none arrives inside
# the bound. Events are the helper's own stdout lines; a
# line that is not an event for this file is skipped over.
sub _next_event {
    my ( $timeout, $want ) = @_;
    my $deadline = time + $timeout;
    while (1) {
        while ( $buffer =~ s/\A([^\n]*)\n// ) {
            my $line = $1;
            my $event = eval { decode_json($line) };
            next unless ref $event eq 'HASH' && $event->{event};
            return $event if !$want || $event->{event} eq $want;
        }
        my $left = $deadline - time;
        return undef if $left <= 0;
        my @ready = $sel->can_read($left);
        return undef unless @ready;
        my $chunk = q{};
        my $read  = sysread( $out, $chunk, 65536 );
        return undef unless $read;
        $buffer .= $chunk;
    }
}

my $long_detail = join "\n",
  'captured failure response',
  ( map { "output line $_ of the long capture" } 1 .. 60 ),
  'end of the long capture';
my $short_detail = "short captured failure\nsecond line";

_send( { op => 'run', items => [ { name => 'alpha' }, { name => 'beta' } ] } );
_send( { op => 'payloads', name => 'alpha',
         hint => 'alpha hint', detail => $long_detail } );
_send( { op => 'payloads', name => 'beta',
         hint => 'beta hint', detail => $short_detail } );

subtest 'a populated detail presents rendered in full at first presentation' => sub {
    _send( { op => 'detail', name => 'alpha' } );
    my $event = _next_event( 15, 'detail-presented' );
    ok( $event, 'the presentation is reported' );
    is( $event->{name}, 'alpha', 'the report names the item presented' );
    is( $event->{payload_length}, length $long_detail,
        'the report carries the payload length' );
    is( $event->{rendered_length}, length $long_detail,
        'the rendered length equals the payload length' );
    ok( $event->{layout_complete},
        'the presentation is reported only with its layout complete' );
    _send( { op => 'detail-close' } );
};

subtest 'a second, shorter detail presents from its own start on the reused window' => sub {
    _send( { op => 'detail', name => 'beta' } );
    my $event = _next_event( 15, 'detail-presented' );
    ok( $event, 'the second presentation is reported' );
    is( $event->{name}, 'beta', 'the report names the second item' );
    is( $event->{rendered_length}, length $short_detail,
        'the rendered length is the second payload length' );
    ok( $event->{origin_at_start},
        'the second presentation stands at its content start' );
    _send( { op => 'detail-close' } );
};

subtest 'a presentation that cannot be verified surfaces as a failure' => sub {
    _send( { op => 'detail', name => 'no-such-item' } );
    my $event = _next_event( 15, 'detail-failed' );
    ok( $event, 'the unverifiable presentation is reported as failed' );
    is( $event->{name}, 'no-such-item',
        'the failure report names the item' );
};

_send( { op => 'stop' } );
close $in;
waitpid $pid, 0;

done_testing();

__END__

=head1 NAME

t/1151-issue452-detail-window-presentation.t - pins for the macOS detail window presentation contract

=head1 PURPOSE

To hold the presentation invariants of issue 452 at the macOS system menu helper's own protocol: a populated detail renders in full at first presentation, a reused window presents each new payload from its own start, and a presentation that cannot be verified is reported as a failure rather than shown as a silent blank.

=head1 WHY IT EXISTS

On master the helper's presentation path sets the text view's string and runs the modal session with no forced layout or display pass, no re-establishing of the view state, and no verification of the render, so a populated detail window can open blank while accessibility clients read the text in full. These pins name the observable contract the fix must satisfy, at the seam the Runner already drives.

=head1 WHEN TO USE

Run on the macOS leg, and in the rig session for issue 452, whenever the helper's detail window presentation changes. The file skips on every other platform.

=head1 HOW TO USE

prove -v t/1151-issue452-detail-window-presentation.t on a Mac with a working Objective-C toolchain. The file compiles the helper itself and drives it over stdin and stdout; no fixture home or running dashboard is needed.

=head1 WHAT USES IT

The issue 452 TDD branch. The helper implementation that satisfies these pins is Marco's, behind this file; the rig conviction session reads its verdicts alongside the visible render.

=head1 EXAMPLES

A green run shows the three subtests passing: the first presentation rendered in full, the reused window presenting the second payload from its start, and the unverifiable presentation reported as failed.

=cut
