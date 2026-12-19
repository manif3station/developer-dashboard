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
# spec.confirm_answers is a fresh copy per scenario (never one
# list drained across scenarios in a process), consumed in
# order, true where none
# stands or the list is spent; bare confirm() in the vm is the
# same stub as window.confirm. focus() on an unfocused element
# fires blur then focusout on the old element (relatedTarget
# the new), then focus then focusin on the new (relatedTarget
# the old), activeElement the new element while focus fires;
# refocusing the standing element and blurring an unfocused one
# fire nothing; blur() on the standing element fires blur then
# focusout with no relatedTarget and leaves the body active;
# focus from body fires only focus then focusin, relatedTarget
# null, never blur/focusout on body. body.focus() itself is not
# modelled and is named in the POD focus item. No event bubbles.
# POD shape the cells judge: each limit its own =item whose
# first line names it (no item reused for two limits), a distinct
# bridged-live item naming fetch and beacon, ruling lines of the
# shape "<fix> ruled out / not ruled in because ...", and counts
# "run at <head>: N cells, N TODO, N skips".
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

# Run record, unfixed base cd054387009f, node v24, Linux, after
# Sana cross-pair attack at 4f27264f91: 33 cells, 29 red, 4 green
# (1 setup, 2 confirm control, 9 focus premise, 17 focus
# control). Red 3-8 confirm (bare ReferenceError, always true,
# per-scenario scope), 10-16 focus (zero events, focus from body
# included), 18-33 POD. Green shape proven for 1-17 with a
# temporary correct driver tightening, then restored; Sana's
# one-mega-item POD probe now reds 20-30 and the 1-cell counts
# probe reds 32. Child handles on files, 60 second bound, no
# uninitialized stderr warnings. t/15 PASS with the exclusion.

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IPC::Open3 ();
use JSON::PP ();
use Test::More tests => 33;

use lib "$Bin/../lib";
use Developer::Dashboard::Platform qw(command_in_path);

my $node = command_in_path('node');
BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the harness cells cannot run, and their skip is not a pass')
  if $ENV{DD_REQUIRE_NODE} && !$node;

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
    my $seq = ++$spec_seq;
    my $spec_path = $write->( 'spec' . $seq . '.json',
        JSON::PP->new->encode($spec) );
    # Handles on files, never pipes to drain (Win32 select is
    # sockets alone, and an unopened open3 stderr loses the
    # evidence), resolved node path, and a hard bound: a driver
    # hang reds a cell, never hangs the leg.
    my $out_path = File::Spec->catfile( $dir, "out$seq.txt" );
    my $err_path = File::Spec->catfile( $dir, "err$seq.txt" );
    open my $out_fh, '>', $out_path or die "write $out_path: $!";
    open my $err_fh, '>', $err_path or die "write $err_path: $!";
    require POSIX;
    my $pid = IPC::Open3::open3( my $in, '>&' . fileno($out_fh),
        '>&' . fileno($err_fh), $node, $driver_path, $script_path, $spec_path );
    close $in;
    my ( $exit, $timed_out ) = ( undef, 0 );
    my $deadline = time + 60;
    while (1) {
        my $done = waitpid( $pid, POSIX::WNOHANG() );
        if ( $done == $pid || $done == -1 ) { $exit = $?; last }
        if ( time >= $deadline ) {
            $timed_out = 1;
            kill 9, $pid;
            waitpid $pid, 0;
            $exit = $?;
            last;
        }
        select undef, undef, undef, 0.05;
    }
    close $out_fh;
    close $err_fh;
    my $slurp = sub {
        open my $fh, '<', $_[0] or die "read $_[0]: $!";
        my $text = do { local $/; <$fh> };
        close $fh;
        return $text // '';
    };
    my $facts = eval { JSON::PP->new->decode( $slurp->($out_path) ) } || {};
    $facts->{_stderr}    = $slurp->($err_path);
    $facts->{_timed_out} = $timed_out;
    $facts->{_exit}      = $timed_out ? 124 : ( $exit // 0 ) >> 8;
    return $facts;
};

SKIP: {
    skip 'node is not available on this machine', 16 if !$node;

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
          && !@{ $cancel->{submits} || [] }
          && join( ',', @{ $cancel->{alerts} || [] } ) eq 'discard-634,discard-634,bare-634',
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
          && !( $bp->{bareError} // 'missing' )
          && grep( { $_ eq 'bare-634' } @{ $bare_no->{alerts} || [] } ),
        '634 confirm: bare confirm() drinks from the same staged list as window.confirm, the third answer no, one stub and not two' )
      or diag( JSON::PP->new->encode($bare_no) );

    my $twice = $run->( { scenarios => [ 'harness634_confirm', 'harness634_confirm_second' ],
                          confirm_answers => [ 0, 0, 0 ] } );
    ok( !$twice->{_exit} && !$twice->{_timed_out}
          && !( grep {
              my $q = ( $twice->{$_} || {} )->{probe634} || {};
              join( ',', @{ $q->{answers} || [] } ) ne '0,0'
                || ( $q->{went} // 1 ) || !defined $q->{bare} || $q->{bare}
                || @{ ( $twice->{$_} || {} )->{submits} || [] }
          } qw(harness634_confirm harness634_confirm_second) ),
        '634 confirm: two scenarios in one process, one spec - each gets a fresh copy of the answers and each Cancel stops whole, never a global list the first scenario drains for the second' )
      or diag( JSON::PP->new->encode($twice) );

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
    ok( ( $marks->{editorFromBody}{events} // 0 ) == 10
          && $shape->( 8, 9 ) eq
            'focus:probe-editor-634:null focusin:probe-editor-634:null'
          && ( $marks->{editorFromBody}{active} // '' ) eq 'probe-editor-634'
          && !grep( { ( $_->{target} // '' ) eq 'body' } @{$events} ),
        '634 focus: focus from body, the standing shape after any blur, fires only focus then focusin with no relatedTarget - never blur or focusout on body, which no browser sends' )
      or diag( JSON::PP->new->encode($probe) );
    ok( @{$events} == 10 && !@{ $probe->{formEvents} || [1] },
        '634 focus boundary: ten events on the fields and the form hears none of them - bubbling is ruled out of 634 and named, a future ticket changes this cell deliberately' )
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
my @items = ( split /^=item\s+/m, $limits )[ 1 .. 999 ];
@items = grep { defined && /\S/ } @items;
# Distinct item per limit, pattern anchored to the item head
# (first line): one mega-item of keywords, or a bubbling item
# mentioning focusout, can satisfy at most one cell (634 attack).
my %claimed;
my $claim = sub {
    my ($pattern) = @_;
    for my $i ( 0 .. $#items ) {
        next if $claimed{$i};
        my ($head) = split /\n/, $items[$i];
        next if ( $head // '' ) !~ /$pattern/i;
        $claimed{$i} = 1;
        return $items[$i];
    }
    return '';
};
for my $case (
    [ qr/bubbling.*capture|capture.*bubbling/, 'no bubbling and no capture, dispatch on the target alone' ],
    [ qr/stopPropagation/,                      'stopPropagation a no-op' ],
    [ qr/focusout/,                             'blur and focusout, order modelled and bubbling not, body.focus() not modelled', qr/body\.focus\(\)/ ],
    [ qr/alert.*confirm|confirm.*alert/,        'alert recorded never blocking, confirm cell-controlled' ],
    [ qr/layout/,                               'no layout, focus rendering or painting' ],
    [ qr/virtual clock/,                        'the virtual clock, timers and throttling' ],
    [ qr/64KiB/,                                'the 64KiB quota as a model of the specification' ],
    [ qr/replayed/,                             'form submits replayed, not bridged live' ],
    [ qr/bfcache/,                              'navigation, bfcache and beacon timing on unload' ],
    [ qr/default action/,                       'no default actions, disabled and Tab included' ],
    [ qr{t/03.*t/08},                           'the t/03 and t/08 neighbours, cite-only' ],
  )
{
    my ( $pattern, $label, $also ) = @{$case};
    my $item = $claim->($pattern);
    ok( $item ne '' && $item =~ /does not prove/i
          && ( !$also || $item =~ /$also/ ),
        "634 POD: $label - named in its own distinct item, head naming it, with what a green cell does not prove" );
}
my $bridged = $claim->(qr/bridged live/);
ok( $bridged =~ /\bfetch\b/i && $bridged =~ /\bbeacon\b/i
      && $bridged =~ /real server|real app/i,
    '634 POD: fetch and beacon bridged live to the real server in their own item beside the limits, never the replayed item negating it' );
my $ruled = sub {
    my ( $term, $state ) = @_;
    return $limits =~ /$term.{0,400}?$state.{0,400}?\b(?:because|since|cost)\b/is;
};
ok( $ruled->( qr/bubbling/, qr/ruled out/ )
      && $ruled->( qr/alert blocking/, qr/ruled out|not ruled in/ )
      && $ruled->( qr/real-browser rig/, qr/not ruled in|only if Michael rules/ ),
    '634 POD: a ruling line with its because for every fix not landed - bubbling, alert blocking, the real-browser rig not ruled in' );
my ( $cells_n, $todo_n, $skip_n ) =
  $limits =~ /run at [0-9a-f]{7,40}\b[^.]*?(\d+) cells[^.]*?(\d+) TODO[^.]*?(\d+) skips?\b/is;
ok( defined $cells_n && $cells_n >= 100 && $cells_n != 522,
    '634 POD: counts stamped from a run at a named head, cells and TODO and skips as numbers, no number from grep - the figures themselves the hostile read judges against that run' );
ok( $source !~ /\b522 cells\b/,
    '634 POD: the stale 522 cells count is gone in every spelling, never a new count standing beside the old one' );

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
