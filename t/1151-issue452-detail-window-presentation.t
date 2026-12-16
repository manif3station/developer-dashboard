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

my $dir = tempdir( CLEANUP => 1 );

# The toolchain is probed on its own, apart from the
# helper's compilation: a machine with no working
# compiler skips this file, but a machine whose
# compiler works while the helper source fails to
# build must FAIL here, never skip - a skip would let
# a broken helper pass its own contract unexamined
# (PR 461, CodeRabbit 4938758463).
my $probe_src = File::Spec->catfile( $dir, 'probe.m' );
my $probe_bin = File::Spec->catfile( $dir, 'probe' );
{
    open my $fh, '>', $probe_src or die "probe source: $!";
    print {$fh} "int main(void) { return 0; }\n";
    close $fh;
}
my $probe = system( 'cc', '-o', $probe_bin, $probe_src,
    '-framework', 'Foundation' );
plan skip_all => 'no working Objective-C toolchain in this environment'
  unless $probe == 0 && -x $probe_bin;

my $helper = File::Spec->catfile( $dir, 'system_menu_helper' );
my $build  = system( 'cc', '-fobjc-arc',
    '-Werror=deprecated-declarations', '-o', $helper, $src,
    '-framework', 'AppKit', '-framework', 'Foundation' );
BAIL_OUT('the macOS helper source does not compile')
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

# The next detail-lifecycle events in arrival order,
# up to $count of them or the bound, whichever comes
# first - for the cells that judge a sequence rather
# than a single event.
sub _next_detail_events {
    my ( $timeout, $count ) = @_;
    my @events;
    my $deadline = time + $timeout;
    while ( @events < $count ) {
        my $left = $deadline - time;
        last if $left <= 0;
        my $event = _next_event( $left, undef );
        last unless $event;
        next unless ( $event->{event} // q{} ) =~ /\Adetail-/;
        push @events, $event;
    }
    return @events;
}

# Several commands in a single write, so they stand in
# the helper's input together, in this order.
sub _send_lines {
    my (@commands) = @_;
    print {$in} join( "\n", map { encode_json($_) } @commands ) . "\n";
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

# A burst of commands arriving together is the input
# the command queue was built for: the queue is fed
# from the input handler's own context while the
# drain runs on the main run loop, so the two must
# not race. The span is judged at its head, its
# middle and its tail - the points a racing drain
# puts at risk (PR 461, Q 4938691021 and CodeRabbit
# 4938758453; the span sampling per the second-tester
# check and the review 6362608379 staging).
subtest 'a burst of commands is handled across its sampled span' => sub {
    my @names = map { "burst$_" } 1 .. 40;
    _send_lines(
        map {
            +{ op => 'payloads', name => $_,
               hint => "$_ hint", detail => "detail for $_" }
        } @names
    );
    _send( { op => 'detail', name => 'burst40' } );
    my $last = _next_event( 15, 'detail-presented' );
    ok( $last, 'the burst tail presentation is reported' );
    is( $last->{name}, 'burst40', 'the burst tail is named' );
    is( $last->{rendered_length}, length 'detail for burst40',
        'the burst tail payload stands in full' );
    _send( { op => 'detail-close' } );
    _send( { op => 'detail', name => 'burst20' } );
    my $middle = _next_event( 15, 'detail-presented' );
    ok( $middle, 'the burst middle presentation is reported' );
    is( $middle->{rendered_length}, length 'detail for burst20',
        'the burst middle payload stands in full - the span between the ends is judged, not assumed' );
    _send( { op => 'detail-close' } );
    _send( { op => 'detail', name => 'burst1' } );
    my $first = _next_event( 15, 'detail-presented' );
    ok( $first, 'the burst head presentation is reported' );
    is( $first->{rendered_length}, length 'detail for burst1',
        'the burst head payload stands in full' );
    _send( { op => 'detail-close' } );
};

# Commands batched behind a standing modal keep their
# order: a close queued behind a deferred detail
# belongs to that detail's presentation, and a
# further detail queued behind the close presents
# after it - the close is never spent on the
# presentation it was not sent for (PR 461,
# CodeRabbit 4938758430).
subtest 'commands batched during a modal keep their order' => sub {
    _send( { op => 'payloads', name => 'gamma',
             hint => 'gamma hint', detail => 'gamma detail text' } );
    _send( { op => 'detail', name => 'alpha' } );
    my $alpha = _next_event( 15, 'detail-presented' );
    ok( $alpha, 'order premise: the standing presentation is reported' );
    _send_lines(
        { op => 'detail',       name => 'beta' },
        { op => 'detail-close' },
        { op => 'detail',       name => 'gamma' },
    );
    my $beta = _next_event( 15, 'detail-presented' );
    ok( $beta, 'the deferred presentation is reported' );
    is( $beta->{name}, 'beta', 'the deferred presentation is the second item' );
    my $gamma = _next_event( 15, 'detail-presented' );
    ok( $gamma,
        'the presentation behind the batched close is reported in its order' );
    is( $gamma->{name}, 'gamma', 'the third presentation is the third item' );
    _send( { op => 'detail-close' } );

    # Clear any late presentation the batched commands
    # left standing, so no event of this cell leaks
    # into the next one.
    my $late = _next_event( 3, 'detail-presented' );
    _send( { op => 'detail-close' } ) if $late;
};

# An item carrying a real submenu still has its own
# detail: the run records the detail the producer
# sent for it, and its detail command presents that
# payload, not the empty message (PR 461, CodeRabbit
# 4938758439).
subtest 'an item with a real submenu presents its own detail' => sub {
    my $parent_detail = 'the parent item captured output';
    _send( { op => 'run', items => [
        { name => 'parent', detail => $parent_detail,
          menu => [ { name => 'child', click => 'callback' } ] },
    ] } );
    _send( { op => 'detail', name => 'parent' } );
    my $event = _next_event( 15, 'detail-presented' );
    ok( $event, 'the submenu item presentation is reported' );
    is( $event->{payload_length}, length $parent_detail,
        'the payload is the detail the producer sent for the item' );
    is( $event->{rendered_length}, length $parent_detail,
        'the submenu item payload renders in full' );
    _send( { op => 'detail-close' } );
};

# The nested form of the same claim: a parent inside
# another item's submenu, carrying a detail and a
# submenu of its own, reaches the menu builder's
# children branch - its detail is recorded there too
# (PR 461, review 6362608379).
subtest 'a nested submenu parent presents its own detail' => sub {
    my $nested_detail = 'the nested parent captured output';
    _send( { op => 'run', items => [
        { name => 'root', menu => [
            { name => 'nested', detail => $nested_detail,
              menu => [ { name => 'leaf', click => 'callback' } ] },
        ] },
    ] } );
    _send( { op => 'detail', name => 'nested' } );
    my $event = _next_event( 15, 'detail-presented' );
    ok( $event, 'the nested parent presentation is reported' );
    is( $event->{payload_length}, length $nested_detail,
        'the payload is the detail the producer sent for the nested parent' );
    is( $event->{rendered_length}, length $nested_detail,
        'the nested parent payload renders in full' );
    _send( { op => 'detail-close' } );
};

# Order inside the burst, on one name: three updates
# with lengths that tell them apart, sent in one
# write - the presentation must carry the LAST
# update, not the first and not the longest, so a
# queue that reorders same-name commands serves a
# stale payload and fails here (PR 461, review
# 6362608379).
subtest 'repeated updates to one name in a burst land in order' => sub {
    _send_lines(
        { op => 'payloads', name => 'flux',
          hint => 'flux hint', detail => 'one' },
        { op => 'payloads', name => 'flux',
          hint => 'flux hint', detail => 'twenty-two characters!' },
        { op => 'payloads', name => 'flux',
          hint => 'flux hint', detail => 'mid length text' },
    );
    _send( { op => 'detail', name => 'flux' } );
    my $event = _next_event( 15, 'detail-presented' );
    ok( $event, 'the updated item presentation is reported' );
    is( $event->{rendered_length}, length 'mid length text',
        'the presentation carries the last update of the burst, in order' );
    _send( { op => 'detail-close' } );
};

# The close's own effect, observed on its own event:
# batched behind a standing modal, a detail, its
# close and a further detail must report presented,
# closed, presented in that order - the close is
# spent on the presentation it was sent for, and its
# report is what proves it (PR 461, review
# 6362608379; the detail-closed emission is the
# protocol's symmetric answer to detail-presented).
subtest 'a batched close reports its own closing before the next presentation' => sub {
    _next_detail_events( 1, 10 );

    # This cell installs its own three items: a run
    # replaces the whole registry, and the cells
    # before this one have sent runs of their own
    # since the file's opening run, so alpha and beta
    # cannot be assumed to stand (PR 461, review
    # 6363078354).
    _send( { op => 'run', items => [
        { name => 'alpha', hint => 'alpha hint',
          detail => $long_detail },
        { name => 'beta', hint => 'beta hint',
          detail => $short_detail },
        { name => 'gamma', hint => 'gamma hint',
          detail => 'gamma detail text' },
    ] } );
    _send( { op => 'detail', name => 'alpha' } );
    my $alpha = _next_event( 15, 'detail-presented' );
    ok( $alpha, 'close premise: the standing presentation is reported' );
    _send_lines(
        { op => 'detail',       name => 'beta' },
        { op => 'detail-close' },
        { op => 'detail',       name => 'gamma' },
    );
    my @sequence = _next_detail_events( 15, 3 );
    is( scalar @sequence, 3,
        'the batched sequence reports three lifecycle events' );
    is( ( $sequence[0]{event} // q{} ) . ' ' . ( $sequence[0]{name} // q{} ),
        'detail-presented beta',
        'first the deferred presentation is reported' );
    is( ( $sequence[1]{event} // q{} ) . ' ' . ( $sequence[1]{name} // q{} ),
        'detail-closed beta',
        'then its closing is reported on its own event' );
    is( ( $sequence[2]{event} // q{} ) . ' ' . ( $sequence[2]{name} // q{} ),
        'detail-presented gamma',
        'then the next presentation is reported' );
    _send( { op => 'detail-close' } );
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
