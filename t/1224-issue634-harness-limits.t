# Issue 634 pins: the t/1191 vm harness itself, scope B as ruled
# by Ryan 19 Dec 2026 (issue comment, ruling record in Ryan's
# records): POD complete with what a green cell does not prove,
# confirm() cell-controlled, blur()/focus() in browser order.
# Bubbling/capture, alert blocking and the real-browser rig are
# ruled out of 634; the form-listener control below pins that
# boundary so a future bubbling ticket changes it deliberately.
#
# The driver under test is the real one: extracted whole from
# t/1191 and run in node with an empty page script, because the
# harness is the subject and the served script calls confirm
# nowhere today. The probe scenarios stand in the t/1191 driver
# beside every other scenario. This file reads t/1191, which
# never ships, so it is excluded on all three roads itself.
#
# Contract the pins spell, tester-led ticket, one writer:
# spec.confirm_answers is consumed in order, true where none
# stands or the list is spent; bare confirm() in the vm is the
# same stub as window.confirm. focus() on an unfocused element
# fires blur then focusout on the old element (relatedTarget
# the new), then focus then focusin on the new (relatedTarget
# the old), activeElement the new element while focus fires;
# refocusing the standing element and blurring an unfocused one
# fire nothing; blur() on the standing element fires blur then
# focusout with no relatedTarget and leaves the body active.
# No event bubbles.
#
# Counts honesty: the POD counts cell can only judge that a
# run-stamped count stands and the stale one is gone. The
# numbers themselves are judged by the hostile read against a
# run at the exact head, never by this file and never by grep.
#
# Sequencing risk, named: open branches 627, 651 and 625 all
# modify t/1191's driver and POD anchors. This branch inserts
# two scenarios before the driver's return and touches POD in
# the fix round, so whichever lands first, the rest recompose
# and the POD limits and counts are re-verified against the
# driver as it then stands - a limits head verified against a
# driver that later changed is exactly the false confidence
# 634 exists to kill.

# Run record, unfixed base cd054387009f, node v24.22.1, Linux:
# 31 cells, 27 red, 4 green. Green: 1 setup, 2 confirm default
# control, 8 focus premise, 15 focus control. Red: 3-7 confirm
# (bare ReferenceError, always true), 9-14 focus (zero events,
# empty blur keeps focus standing), 16-31 POD (no HARNESS LIMITS
# head, stale 522 count standing). Green shape proven for cells
# 1-15 with a temporary driver tightening, then restored
# byte-for-byte to pins only; POD cells are paper the fix round
# writes. t/15 PASS 9163 with the exclusion sample. The served
# script calls editor.focus() once (App.pm) and confirm nowhere,
# so the fix round watches that focus firing on the editor alone.

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IPC::Open3 ();
use JSON::PP ();
use Test::More tests => 31;

use lib "$Bin/../lib";
use Developer::Dashboard::Platform qw(command_in_path);

BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the harness cells cannot run, and their skip is not a pass')
  if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');

my $source_path = File::Spec->catfile( $Bin, '1191-issue612-play-after-typing.t' );
open my $sfh, '<', $source_path or die "read $source_path: $!";
my $source = do { local $/; <$sfh> };
close $sfh;

my ($driver) = $source =~ /my \$driver = <<'JS';\n(.*?)\nJS\n/s;
ok( defined $driver
      && $driver =~ /function dispatch\(/
      && $driver =~ /harness634_confirm/
      && $driver =~ /harness634_focus/
      && $driver =~ /spec\.scenarios/,
    'setup: the real t/1191 driver is extracted whole, dispatch and both 634 probes included, never a copy spelled here' );

my $dir = tempdir( CLEANUP => 1 );
my $write = sub {
    my ( $name, $text ) = @_;
    my $path = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $text;
    close $fh;
    return $path;
};
my $driver_path = $write->( 'driver.js', $driver // '' );
my $script_path = $write->( 'page.js',   "// empty page: the harness is the subject\n" );
my $spec_seq    = 0;
my $run         = sub {
    my ($spec) = @_;
    my $spec_path = $write->( 'spec' . ++$spec_seq . '.json',
        JSON::PP->new->encode($spec) );
    my $pid = IPC::Open3::open3( my $in, my $out, my $err,
        'node', $driver_path, $script_path, $spec_path );
    close $in;
    my $stdout = do { local $/; <$out> } // '';
    my $stderr = do { local $/; <$err> } // '';
    waitpid $pid, 0;
    my $facts = eval { JSON::PP->new->decode($stdout) } || {};
    $facts->{_stderr} = $stderr;
    $facts->{_exit}   = $? >> 8;
    return $facts;
};

SKIP: {
    skip 'node is not available on this machine', 14 if !command_in_path('node');

    my $confirm = sub {
        my ($answers) = @_;
        my $spec = { scenarios => ['harness634_confirm'] };
        $spec->{confirm_answers} = $answers if $answers;
        my $f = $run->($spec);
        return ( $f->{harness634_confirm} || {}, $f );
    };

    my ( $default, $default_run ) = $confirm->(undef);
    my $dp = $default->{probe634} || {};
    ok( !$default_run->{_exit}
          && @{ $dp->{asked} || [] } == 2
          && join( ',', @{ $dp->{answers} || [] } ) eq '1,1'
          && ( $dp->{went} // 0 ) == 2
          && @{ $default->{submits} || [] } == 2
          && grep( { $_ eq 'discard-634' } @{ $default->{alerts} || [] } ),
        '634 confirm control: no answers staged, the handler is asked twice, told yes twice, the flow goes twice and the words stand recorded - the standing default every other cell relies on' )
      or diag( JSON::PP->new->encode($default) . $default_run->{_stderr} );
    ok( ( $dp->{bare} // -1 ) == 1 && !( $dp->{bareError} // 'missing' ),
        '634 confirm: bare confirm() in the page, as the served script would spell it, answers instead of a ReferenceError in the vm' )
      or diag( JSON::PP->new->encode($dp) );

    my ($cancel) = $confirm->( [ 0, 0 ] );
    my $cp = $cancel->{probe634} || {};
    ok( @{ $cp->{asked} || [] } == 2
          && join( ',', @{ $cp->{answers} || [] } ) eq '0,0'
          && !( $cp->{went} // 1 )
          && !@{ $cancel->{submits} || [] },
        '634 confirm: Cancel staged, the handler really asks twice and the flow never goes - no submit, a Cancel flow provable at last instead of always true' )
      or diag( JSON::PP->new->encode($cancel) );

    my ($then_yes) = $confirm->( [ 0, 1 ] );
    my $tp = $then_yes->{probe634} || {};
    ok( join( ',', @{ $tp->{answers} || [] } ) eq '0,1'
          && !( $tp->{submitsAfterFirst} // 1 )
          && ( $tp->{submitsAfterSecond} // 0 ) == 1
          && ( $tp->{went} // 0 ) == 1,
        '634 confirm: answers are consumed in order, Cancel stops the first press whole and yes lets the second through exactly once, never one answer for the page life' )
      or diag( JSON::PP->new->encode($then_yes) );

    my ($spent) = $confirm->( [0] );
    my $sp = $spent->{probe634} || {};
    ok( join( ',', @{ $sp->{answers} || [] } ) eq '0,1'
          && !( $sp->{submitsAfterFirst} // 1 )
          && ( $sp->{submitsAfterSecond} // 0 ) == 1,
        '634 confirm: a spent answer list falls back to yes, the named default, never to a silent no that would red cells staging one Cancel' )
      or diag( JSON::PP->new->encode($spent) );

    my ($bare_no) = $confirm->( [ 1, 1, 0 ] );
    my $bp = $bare_no->{probe634} || {};
    ok( join( ',', @{ $bp->{answers} || [] } ) eq '1,1'
          && defined $bp->{bare} && !$bp->{bare}
          && !( $bp->{bareError} // 'missing' ),
        '634 confirm: bare confirm() drinks from the same staged list as window.confirm, the third answer no, one stub and not two' )
      or diag( JSON::PP->new->encode($bare_no) );

    my $focus_run = $run->( { scenarios => ['harness634_focus'] } );
    my $focus     = $focus_run->{harness634_focus} || {};
    my $probe     = $focus->{probe634} || {};
    my $events    = $probe->{events} || [];
    my $marks     = $probe->{marks} || {};
    my $shape     = sub {
        my ( $from, $to ) = @_;
        return join ' ', map {
            join ':', $_->{type} // '?', $_->{target} // '?',
              defined $_->{related} ? $_->{related} : 'null'
        } @{$events}[ $from .. $to ];
    };

    ok( !$focus_run->{_exit}
          && !( $marks->{start}{events} // 1 )
          && !defined $marks->{start}{active},
        '634 focus premise: the probe page starts with nothing focused and no event fired, so every event below is the model producing it' )
      or diag( JSON::PP->new->encode($focus) . $focus_run->{_stderr} );
    ok( ( $marks->{editorFocused}{events} // 0 ) == 2
          && $shape->( 0, 1 ) eq
            'focus:probe-editor-634:null focusin:probe-editor-634:null'
          && ( $events->[0]{active} // '' ) eq 'probe-editor-634'
          && ( $marks->{editorFocused}{active} // '' ) eq 'probe-editor-634',
        '634 focus: focus() from nothing fires focus then focusin on the element, no relatedTarget, and activeElement already stands there while focus fires, never a silent assignment' )
      or diag( JSON::PP->new->encode($probe) );
    ok( ( $marks->{saveFocused}{events} // 0 ) == 6
          && $shape->( 2, 5 ) eq join( ' ',
            'blur:probe-editor-634:editor-save-button',
            'focusout:probe-editor-634:editor-save-button',
            'focus:editor-save-button:probe-editor-634',
            'focusin:editor-save-button:probe-editor-634' )
          && ( $events->[4]{active} // '' ) eq 'editor-save-button'
          && ( $marks->{saveFocused}{active} // '' ) eq 'editor-save-button',
        '634 focus: moving focus fires blur, focusout, focus, focusin in browser order, relatedTarget naming the other element both ways - the order cells hand-spelled, produced by the model' )
      or diag( JSON::PP->new->encode($probe) );
    ok( ( $marks->{saveRefocused}{events} // 0 ) == 6
          && ( $marks->{saveRefocused}{active} // '' ) eq 'editor-save-button',
        '634 focus: focusing the element already focused fires nothing at all, six events standing, never a second blur and focus pair a browser never sends' )
      or diag( JSON::PP->new->encode($probe) );
    ok( ( $marks->{unfocusedBlurred}{events} // 0 ) == 6
          && ( $marks->{unfocusedBlurred}{active} // '' ) eq 'editor-save-button',
        '634 focus: blurring an element that does not hold focus fires nothing and moves nothing, the standing focus untouched' )
      or diag( JSON::PP->new->encode($probe) );
    ok( ( $marks->{saveBlurred}{events} // 0 ) == 8
          && $shape->( 6, 7 ) eq
            'blur:editor-save-button:null focusout:editor-save-button:null'
          && ( $marks->{saveBlurred}{active} // '' ) eq 'body',
        '634 focus: blur() on the standing element fires blur then focusout with no relatedTarget and leaves the body active, never the empty method that kept focus standing' )
      or diag( JSON::PP->new->encode($probe) );
    ok( @{$events} == 8 && !@{ $probe->{formEvents} || [1] },
        '634 focus boundary: eight events on the fields and the form hears none of them - bubbling is ruled out of 634 and named, a future ticket changes this cell deliberately' )
      or diag( JSON::PP->new->encode($probe) );
    ok( !@{ $focus->{errors} || [1] } && !@{ $focus->{fetches} || [1] },
        '634 focus control: the probe runs with no listener error and no carrier, the harness judged and nothing else' )
      or diag( JSON::PP->new->encode($focus) );
}

# POD, checkable as far as paper can be: one HARNESS LIMITS head,
# an item per limit, every limit item saying in so many words what
# a green cell does not prove. Completeness against the driver is
# the hostile read's judgement; a deleted item or a limit named
# without its qualification reds here.
my ($limits) = $source =~ /^=head1 HARNESS LIMITS\n(.*?)^=head1 /ms;
ok( defined $limits && length($limits) > 1000,
    '634 POD: one HARNESS LIMITS head stands in t/1191, a real section and not the four lines RESIDUALS carried' );
$limits //= '';
my @items = split /^=item\s+/m, $limits;
my $item_with = sub {
    my ($pattern) = @_;
    my ($item) = grep { /$pattern/i } @items[ 1 .. $#items ];
    return $item // '';
};
for my $case (
    [ qr/bubbling.*capture|capture.*bubbling/s, 'no bubbling and no capture, dispatch on the target alone' ],
    [ qr/stopPropagation/,                      'stopPropagation a no-op' ],
    [ qr/focusout/,                             'blur and focusout, order modelled and bubbling not' ],
    [ qr/alert.*confirm|confirm.*alert/s,      'alert recorded never blocking, confirm cell-controlled' ],
    [ qr/layout/,                               'no layout, focus rendering or painting' ],
    [ qr/virtual clock/,                        'the virtual clock, timers and throttling' ],
    [ qr/64KiB/,                                'the 64KiB quota as a model of the specification' ],
    [ qr/replayed/,                             'form submits replayed, not bridged live' ],
    [ qr/bfcache/,                              'navigation, bfcache and beacon timing on unload' ],
    [ qr/default action/,                       'no default actions, disabled and Tab included' ],
    [ qr{t/03.*t/08}s,                          'the t/03 and t/08 neighbours, cite-only' ],
  )
{
    my ( $pattern, $label ) = @{$case};
    my $item = $item_with->($pattern);
    ok( $item ne '' && $item =~ /does not prove/i,
        "634 POD: $label - named in its own item with what a green cell does not prove" );
}
ok( $item_with->(qr/bridged live/) =~ /real server|real app/i,
    '634 POD: fetch and beacon bridged live to the real server named beside the limits, confidence placed right and not only doubt' );
ok( $limits =~ /bubbling[^.]*ruled out|ruled out[^.]*bubbling/is
      && $limits =~ /alert blocking/i
      && $limits =~ /real-browser rig[^.]*not ruled in|only if Michael rules/is,
    '634 POD: a ruling line with its reason for every fix not landed - bubbling, alert blocking, the real-browser rig not ruled in' );
ok( $limits =~ /run at [0-9a-f]{7,}[^.]*\d+ cells[^.]*\d+ TODO/is
      && $limits =~ /skip/i,
    '634 POD: counts stamped from a run at a named head, cells and TODO and skips, no number from grep - the figures themselves the hostile read judges against that run' );
ok( $source !~ /stands at 522 cells/ && $source !~ /522 cells, 40 of them TODO/,
    '634 POD: the stale 522-cell count is gone whole, never a new count standing beside the old one' );

__END__

=head1 NAME

t/1224-issue634-harness-limits.t - the t/1191 vm harness, confirm, focus order and named limits

=head1 PURPOSE

Issue 634 scope B pins. The real t/1191 driver is extracted whole
and driven through its two harness634 probe scenarios: confirm()
cell-controlled so a Cancel flow is provable, bare and window
alike; focus() and blur() producing blur, focusout, focus and
focusin in browser order with relatedTarget and activeElement,
and nothing bubbling, bubbling being ruled out of 634. The POD
cells judge that t/1191 carries one HARNESS LIMITS head, an item
per limit with what a green cell does not prove, the bridged-live
half beside them, a ruling line per fix not landed, run-stamped
counts and no stale count.

=head1 WHY IT EXISTS

A harness whose confirm always says yes, whose blur() is empty
and whose limits are four lines lets cells claim more than the
model proves, and the next reader rediscovers the gap as
confidence.

=head1 WHEN TO USE

Run it when the t/1191 driver, its DOM stubs or its POD limits
change, and before any ticket that widens the harness.

=head1 HOW TO USE

    prove -lv t/1224-issue634-harness-limits.t

Node cells skip where node is missing; a skip is not a pass, and
DD_REQUIRE_NODE=1 bails out instead. The POD cells run anywhere.

=head1 WHAT USES IT

The issue 634 branch proof, beside t/1191 itself.

=head1 EXAMPLES

Stage confirm_answers [0], press the probe handler: it asks,
is told no, and no submit stands. On the unfixed driver confirm
always answers true and the submit stands, so the cell reds.

=head1 RESIDUALS

The POD counts figures are judged by the hostile read against a
run at the exact head; this file judges only that a run-stamped
count stands and the stale one is gone. Open branches 627, 651
and 625 modify the same driver and POD anchors, so limits and
counts are re-verified at whichever recomposition lands last.
Disabled-element focusability, capture and default actions are
named limits, not modelled here.

=cut
