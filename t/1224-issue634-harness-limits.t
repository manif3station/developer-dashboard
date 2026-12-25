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
# shape "<fix> ruled out / not ruled in because ...", and clear
# separation between t/1191 totals and a t/1224 run record.
#
# Counts honesty: t/1191 totals must be pinned to the merged #612
# revision. The separate t/1224 run record must not be read as a
# t/1191 result or platform-independent count.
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
use JSON::XS ();
use Test::More tests => 40;

use lib "$Bin/../lib";
use Developer::Dashboard::Platform qw(command_in_path);

sub _issue634_wait_status;

require POSIX;
SKIP: {
    skip 'Win32 wait statuses do not use POSIX signal encodings', 1
      if $^O eq 'MSWin32';
    my ( $code, $signal ) = _issue634_wait_status( 9, 0 );
    ok( POSIX::WIFSIGNALED(9) && $code == 137 && $signal == 9,
        '634 runner: a signalled Node child is a failure, never exit zero after shifting the wait status' );
}

my $node = command_in_path('node');
BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the harness cells cannot run, and their skip is not a pass')
  if $ENV{DD_REQUIRE_NODE} && !$node;

my $source_path = File::Spec->catfile( $Bin, '1191-issue612-play-after-typing.t' );
open my $sfh, '<', $source_path or die "read $source_path: $!";
my $source = do { local $/; <$sfh> };
close $sfh or die "close $source_path: $!";

my ($driver_source) = $source =~ /my \$driver = <<'JS';\n(.*?)\nJS\n/s;
ok( defined $driver_source
      && $driver_source =~ /class El\s*\{/
      && $driver_source =~ /function dispatch\(/
      && $driver_source =~ /spec\.scenarios/,
    'setup: the complete current t/1191 driver is extracted, with its own DOM stubs, dispatch and scenario loop' );

# Add probes only to the extracted child process. The production
# t/1191 source stays untouched; these scenarios call its existing
# El, window and vm context so the test can pin their behaviour.
my $probe_driver = <<'JS';
  else if (name === 'harness634_confirm' || name === 'harness634_confirm_second') {
    out.probe634 = { asked: [], answers: [], went: 0, bare: null, bareError: '' };
    save.addEventListener('click', () => {
      out.probe634.asked.push('discard-634');
      const answer = window.confirm('discard-634');
      out.probe634.answers.push(answer ? 1 : 0);
      if (answer) { out.probe634.went++; form.submit(); }
    });
    dispatch(save, 'click', {});
    out.probe634.submitsAfterFirst = out.submits.length;
    dispatch(save, 'click', {});
    out.probe634.submitsAfterSecond = out.submits.length;
    try { out.probe634.bare = vm.runInContext("confirm('bare-634') ? 1 : 0", ctx); }
    catch (e) { out.probe634.bareError = String(e); }
    await settle();
  }
  else if (name === 'harness634_focus') {
    editor.id = 'probe-editor-634';
    const idOf = el => el == null ? null : (el.id || (el === document.body ? 'body' : ''));
    out.probe634 = { events: [], formEvents: [], marks: {} };
    for (const el of [editor, save, document.body])
      for (const type of ['blur', 'focusout', 'focus', 'focusin'])
        el.addEventListener(type, ev => out.probe634.events.push(
          { type, target: idOf(ev.target), related: idOf(ev.relatedTarget),
            active: idOf(document.activeElement) }));
    form.appendChild(editor);
    form.appendChild(save);
    for (const type of ['blur', 'focusout', 'focus', 'focusin'])
      form.addEventListener(type, () => out.probe634.formEvents.push(type));
    const mark = label => { out.probe634.marks[label] =
      { events: out.probe634.events.length, active: idOf(document.activeElement),
        snapshot: out.probe634.events.slice() }; };
    mark('start');
    editor.blur(); mark('editorNoPriorBlur');
    editor.blur(); mark('editorNoPriorBlurRepeated');
    editor.focus(); mark('editorFocused');
    save.focus(); mark('saveFocused');
    save.focus(); mark('saveRefocused');
    editor.blur(); mark('unfocusedBlurred');
    save.blur(); mark('saveBlurred');
    save.blur(); mark('saveBlurredRepeated');
    editor.focus(); mark('editorFromBody');
    await settle();
  }
JS
my $driver = $driver_source // '';
if ( defined $driver_source ) {
    my $injected = $driver =~ s/\n  return out;\n}\n\(async \(\) => \{/\n$probe_driver\n  return out;\n}\n(async () => {/;
    die "insert ticket probes into extracted t/1191 driver failed" if $injected != 1;
}

my $dir = tempdir( CLEANUP => 1 );
my $write = sub {
    my ( $name, $text ) = @_;
    my $path = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $text or die "write $path: $!";
    close $fh or die "close $path: $!";
    return $path;
};
my $driver_path = $write->( 'driver.js', $driver // '' );
my $script_path = $write->( 'page.js',   "// empty page: the harness is the subject\n" );
my $spec_seq    = 0;
my $run         = sub {
    my ( $spec, $timeout_seconds ) = @_;
    $timeout_seconds = 60 if !defined $timeout_seconds;
    my $seq = ++$spec_seq;
    my $spec_path = $write->( 'spec' . $seq . '.json',
        JSON::XS->new->encode($spec) );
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
    close $in or die "close child stdin: $!";
    my ( $exit, $timed_out ) = ( undef, 0 );
    my $deadline = time + $timeout_seconds;
    while (1) {
        my $done = waitpid( $pid, POSIX::WNOHANG() );
        if ( $done == $pid ) { $exit = $?; last }
        die "waitpid($pid) failed: $!" if $done == -1;
        if ( time >= $deadline ) {
            $timed_out = 1;
            kill 9, $pid;
            my $reaped = waitpid $pid, 0;
            die "waitpid($pid) after timeout failed: $!" if $reaped != $pid;
            $exit = $?;
            last;
        }
        select undef, undef, undef, 0.05;
    }
    close $out_fh or die "close $out_path: $!";
    close $err_fh or die "close $err_path: $!";
    my $slurp = sub {
        open my $fh, '<', $_[0] or die "read $_[0]: $!";
        my $text = do { local $/; <$fh> };
        close $fh or die "close $_[0]: $!";
        return $text;
    };
    my $stderr = $slurp->($err_path);
    die "child exit status was not captured" if !defined $exit;
    my ( $child_exit, $signal ) = _issue634_wait_status( $exit, $timed_out );
    die "driver child failed (timed_out=$timed_out exit_code=$child_exit signal=$signal exit_status=$exit); stderr: $stderr"
      if $child_exit;
    my $stdout = $slurp->($out_path);
    my ( $facts, $decode_error );
    eval { $facts = JSON::XS->new->decode($stdout); 1 }
      or $decode_error = $@ || 'unknown JSON decode failure';
    die "driver JSON decode failed (timed_out=$timed_out exit_status=$exit): $decode_error; stderr: $stderr"
      if defined $decode_error;
    die "driver JSON must be an object (timed_out=$timed_out exit_status=$exit); stderr: $stderr"
      if ref($facts) ne 'HASH';
    $facts->{_stderr}    = $stderr;
    $facts->{_timed_out} = $timed_out;
    $facts->{_signal}    = $signal;
    $facts->{_exit}      = $child_exit;
    return $facts;
};

# _issue634_wait_status()
# Converts the child wait status into a command exit code and signal number.
# Input: raw wait status integer and timeout boolean.
# Output: (exit code, signal number); timeouts and signals always fail.
sub _issue634_wait_status {
    my ( $wait_status, $timed_out ) = @_;
    return ( 124, 0 ) if $timed_out;
    if ( $^O ne 'MSWin32' && POSIX::WIFSIGNALED($wait_status) ) {
        my $signal = POSIX::WTERMSIG($wait_status);
        return ( 128 + $signal, $signal );
    }
    return ( $wait_status >> 8, 0 );
}

SKIP: {
    skip 'node is not available on this machine', 22 if !$node;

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
      or diag( JSON::XS->new->encode($default) . $default_run->{_stderr} );
    ok( ( $dp->{bare} // -1 ) == 1 && !( $dp->{bareError} // 'missing' ),
        '634 confirm: bare confirm() in the page, as the served script would spell it, answers instead of a ReferenceError in the vm' )
      or diag( JSON::XS->new->encode($dp) );

    my ($cancel) = $confirm->( [ 0, 0 ] );
    my $cp = $cancel->{probe634} || {};
    ok( @{ $cp->{asked} || [] } == 2
          && join( ',', @{ $cp->{answers} || [] } ) eq '0,0'
          && !( $cp->{went} // 1 )
          && !@{ $cancel->{submits} || [] }
          && join( ',', @{ $cancel->{alerts} || [] } ) eq 'discard-634,discard-634,bare-634',
        '634 confirm: Cancel staged, the handler really asks twice and the flow never goes - no submit, a Cancel flow provable at last instead of always true' )
      or diag( JSON::XS->new->encode($cancel) );

    my ($then_yes) = $confirm->( [ 0, 1 ] );
    my $tp = $then_yes->{probe634} || {};
    ok( join( ',', @{ $tp->{answers} || [] } ) eq '0,1'
          && !( $tp->{submitsAfterFirst} // 1 )
          && ( $tp->{submitsAfterSecond} // 0 ) == 1
          && ( $tp->{went} // 0 ) == 1,
        '634 confirm: answers are consumed in order, Cancel stops the first press whole and yes lets the second through exactly once, never one answer for the page life' )
      or diag( JSON::XS->new->encode($then_yes) );

    my ($spent) = $confirm->( [0] );
    my $sp = $spent->{probe634} || {};
    ok( join( ',', @{ $sp->{answers} || [] } ) eq '0,1'
          && !( $sp->{submitsAfterFirst} // 1 )
          && ( $sp->{submitsAfterSecond} // 0 ) == 1,
        '634 confirm: a spent answer list falls back to yes, the named default, never to a silent no that would red cells staging one Cancel' )
      or diag( JSON::XS->new->encode($spent) );

    my ($bare_no) = $confirm->( [ 1, 1, 0 ] );
    my $bp = $bare_no->{probe634} || {};
    ok( join( ',', @{ $bp->{answers} || [] } ) eq '1,1'
          && defined $bp->{bare} && !$bp->{bare}
          && !( $bp->{bareError} // 'missing' )
          && grep( { $_ eq 'bare-634' } @{ $bare_no->{alerts} || [] } ),
        '634 confirm: bare confirm() drinks from the same staged list as window.confirm, the third answer no, one stub and not two' )
      or diag( JSON::XS->new->encode($bare_no) );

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
      or diag( JSON::XS->new->encode($twice) );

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
          && !defined $marks->{start}{active}
          && ( $marks->{editorNoPriorBlur}{events} // 1 ) == 0
          && !defined $marks->{editorNoPriorBlur}{active}
          && ( $marks->{editorNoPriorBlurRepeated}{events} // 1 ) == 0
          && !defined $marks->{editorNoPriorBlurRepeated}{active},
        '634 focus premise: the probe starts unfocused, and two blur calls before focus leave the event count and activeElement unchanged' )
      or diag( JSON::XS->new->encode($focus) . $focus_run->{_stderr} );
    ok( defined $marks->{editorNoPriorBlurRepeated}{snapshot}
          && JSON::XS->new->canonical->encode( $marks->{editorNoPriorBlurRepeated}{snapshot} )
            eq JSON::XS->new->canonical->encode( $marks->{start}{snapshot} ),
        '634 focus: two blur() calls with no prior focus preserve the exact empty event array' );
    ok( ( $marks->{editorFocused}{events} // 0 ) == 2
          && $shape->( 0, 1 ) eq
            'focus:probe-editor-634:null focusin:probe-editor-634:null'
          && ( $events->[0]{active} // '' ) eq 'probe-editor-634'
          && ( $events->[1]{active} // '' ) eq 'probe-editor-634'
          && ( $marks->{editorFocused}{active} // '' ) eq 'probe-editor-634',
        '634 focus: focus() from nothing fires focus then focusin on the element, no relatedTarget, and activeElement already stands there while focus fires, never a silent assignment' )
      or diag( JSON::XS->new->encode($probe) );
    ok( ( $marks->{saveFocused}{events} // 0 ) == 6
          && $shape->( 2, 5 ) eq join( ' ',
            'blur:probe-editor-634:editor-save-button',
            'focusout:probe-editor-634:editor-save-button',
            'focus:editor-save-button:probe-editor-634',
            'focusin:editor-save-button:probe-editor-634' )
          && ( $events->[4]{active} // '' ) eq 'editor-save-button'
          && ( $events->[5]{active} // '' ) eq 'editor-save-button'
          && ( $marks->{saveFocused}{active} // '' ) eq 'editor-save-button',
        '634 focus: moving focus fires blur, focusout, focus, focusin in browser order, relatedTarget naming the other element both ways - the order cells hand-spelled, produced by the model' )
      or diag( JSON::XS->new->encode($probe) );
    ok( ( $marks->{saveRefocused}{events} // 0 ) == 6
          && ( $marks->{saveRefocused}{active} // '' ) eq 'editor-save-button',
        '634 focus: focusing the element already focused fires nothing at all, six events standing, never a second blur and focus pair a browser never sends' )
      or diag( JSON::XS->new->encode($probe) );
    ok( defined $marks->{saveRefocused}{snapshot}
          && JSON::XS->new->canonical->encode( $marks->{saveRefocused}{snapshot} )
            eq JSON::XS->new->canonical->encode( $marks->{saveFocused}{snapshot} ),
        '634 focus: refocusing the active element preserves the exact event array' );
    ok( ( $marks->{unfocusedBlurred}{events} // 0 ) == 6
          && ( $marks->{unfocusedBlurred}{active} // '' ) eq 'editor-save-button',
        '634 focus: blurring an element that does not hold focus fires nothing and moves nothing, the standing focus untouched' )
      or diag( JSON::XS->new->encode($probe) );
    ok( defined $marks->{unfocusedBlurred}{snapshot}
          && JSON::XS->new->canonical->encode( $marks->{unfocusedBlurred}{snapshot} )
            eq JSON::XS->new->canonical->encode( $marks->{saveFocused}{snapshot} ),
        '634 focus: blur() on an unfocused element preserves the exact event array' );
    ok( ( $marks->{saveBlurred}{events} // 0 ) == 8
          && $shape->( 6, 7 ) eq
            'blur:editor-save-button:null focusout:editor-save-button:null'
          && ( $marks->{saveBlurred}{active} // '' ) eq 'body',
        '634 focus: blur() on the standing element fires blur then focusout with no relatedTarget and leaves the body active, never the empty method that kept focus standing' )
      or diag( JSON::XS->new->encode($probe) );
    ok( ( $marks->{saveBlurredRepeated}{events} // 0 ) == 8
          && ( $marks->{saveBlurredRepeated}{active} // '' ) eq 'body'
          && defined $marks->{saveBlurredRepeated}{snapshot}
          && JSON::XS->new->canonical->encode( $marks->{saveBlurredRepeated}{snapshot} )
            eq JSON::XS->new->canonical->encode( $marks->{saveBlurred}{snapshot} ),
        '634 focus: a repeated blur() after focus moved to body preserves the exact event array and activeElement' )
      or diag( JSON::XS->new->encode($probe) );
    ok( ( $marks->{editorFromBody}{events} // 0 ) == 10
          && $shape->( 8, 9 ) eq
            'focus:probe-editor-634:null focusin:probe-editor-634:null'
          && ( $events->[8]{active} // '' ) eq 'probe-editor-634'
          && ( $events->[9]{active} // '' ) eq 'probe-editor-634'
          && ( $marks->{editorFromBody}{active} // '' ) eq 'probe-editor-634'
          && !grep( { ( $_->{target} // '' ) eq 'body' } @{$events} ),
        '634 focus: focus from body, the standing shape after any blur, fires only focus then focusin with no relatedTarget - never blur or focusout on body, which no browser sends' )
      or diag( JSON::XS->new->encode($probe) );
    ok( @{$events} == 10 && !@{ $probe->{formEvents} || [1] },
        '634 focus boundary: ten events on the fields and the form hears none of them - bubbling is ruled out of 634 and named, a future ticket changes this cell deliberately' )
      or diag( JSON::XS->new->encode($probe) );
    ok( !@{ $focus->{errors} || [1] } && !@{ $focus->{fetches} || [1] },
        '634 focus control: the probe runs with no listener error and no carrier, the harness judged and nothing else' )
      or diag( JSON::XS->new->encode($focus) );
    $write->( 'driver.js', "while (1) {}\n" );
    my ( $timeout_result, $timeout_error );
    eval { $timeout_result = $run->( {}, 0.2 ); 1 }
      or $timeout_error = $@;
    ok( !defined $timeout_result
          && defined $timeout_error
          && $timeout_error =~ /driver child failed \(timed_out=1 exit_code=124 signal=0/
          && $timeout_error !~ /JSON decode failed/,
        '634 runner: a timed-out child with empty stdout is reported as a timeout before JSON decoding' )
      or diag( $timeout_error // 'timeout returned without an error' );

    SKIP: {
        skip 'Node signal status is not POSIX on Win32', 1 if $^O eq 'MSWin32';
        $write->( 'driver.js', "process.kill(process.pid, 'SIGTERM');\n" );
        my ( $signal_result, $signal_error );
        eval { $signal_result = $run->({}); 1 }
          or $signal_error = $@;
        ok( !defined $signal_result
              && defined $signal_error
              && $signal_error =~ /driver child failed \(timed_out=0 exit_code=\d+ signal=\d+/
              && $signal_error !~ /JSON decode failed/,
            '634 runner: a signalled child with empty stdout is reported as a signal before JSON decoding' )
          or diag( $signal_error // 'signal returned without an error' );
    }
}

# POD, checkable as far as paper can be: one HARNESS LIMITS head,
# an item per limit, every limit item saying in so many words what
# a green cell does not prove. Completeness against the driver is
# the hostile read's judgement; a deleted item or a limit named
# without its qualification reds here.
my @limits_heads = $source =~ /^=head1 HARNESS LIMITS$/mg;
my ($limits) = $source =~ /^=head1 HARNESS LIMITS\n(.*?)^=head1 /ms;
ok( @limits_heads == 1 && defined $limits && length($limits) > 1000,
    '634 POD: exactly one HARNESS LIMITS head stands in t/1191, a real section and not the four lines RESIDUALS carried' );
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
        next if ( $head // '' ) !~ $pattern;
        $claimed{$i} = 1;
        my $normalised = $items[$i];
        $normalised =~ s/\s+/ /g;
        return $normalised;
    }
    return '';
};
for my $case (
    [ qr/bubbling.*capture|capture.*bubbling/, 'no bubbling and no capture, dispatch on the target alone' ],
    [ qr/stopPropagation/,                      'stopPropagation a no-op' ],
    [ qr/focusout/,                             'blur and focusout, order modelled and bubbling not, body.focus() not modelled', qr/body\.focus\(\)/ ],
    [ qr/alert.*confirm|confirm.*alert/,        'alert recorded never blocking, confirm cell-controlled' ],
    [ qr/Layout/,                               'no layout, focus rendering or painting' ],
    [ qr/Virtual clock/,                        'the virtual clock, timers and throttling' ],
    [ qr/64KiB/, 'the 64KiB cumulative keepalive request-body budget, not storage or eviction',
      qr/cumulative 64KiB request.body budget shared by keepalive fetches still in.flight and queued beacons.*does not prove browser storage quotas or eviction/i ],
    [ qr/Replayed/,                             'form submits replayed, not bridged live' ],
    [ qr/bfcache/,                              'navigation, bfcache and beacon timing on unload' ],
    [ qr/Default action/,                       'no default actions, disabled and Tab included' ],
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
my $item_ruling = sub {
    my ( $head_pattern, $body_pattern ) = @_;
    for my $item (@items) {
        my ( $head, $body ) = split /\n/, $item, 2;
        next if !defined $head || $head !~ $head_pattern;
        if (defined $body) {
            $body =~ s/\s+/ /g;
            return 1 if $body =~ $body_pattern;
        }
    }
    return 0;
};
my ($real_browser_ruling) = $limits =~
  /^The real-browser rig is not ruled in because ([^\n]+(?:\n(?!\n)[^\n]+)*)/m;
ok( $item_ruling->( qr/no bubbling.*capture/i,
        qr/bubbling was ruled out.*?because/is )
      && $item_ruling->( qr/alert and confirm/i,
        qr/alert blocking was ruled out because/is )
      && defined $real_browser_ruling
      && $real_browser_ruling =~ /only if Michael rules it in/i
      && $real_browser_ruling =~ /browser behaviour rather than app behaviour/i,
    '634 POD: each ruled-out item gives its own reason, and the real-browser rig paragraph states the ticket boundary and reason' );
my @run_lines = grep { /\brun at\b/i } split /\n/, $limits;
my @count_lines = grep {
    /^Counts, from a run and never from grep: run at [0-9a-f]{40}: \d+ cells, \d+ TODO, \d+ skips?, \d+ non-TODO reds\.$/
} split /\n/, $limits;
my $test_source_path = File::Spec->catfile( $Bin, '1224-issue634-harness-limits.t' );
open my $t124_fh, '<', $test_source_path or die "read $test_source_path: $!";
my $t124_source = do { local $/; <$t124_fh> };
close $t124_fh or die "close $test_source_path: $!";
my ($t124_purpose) = $t124_source =~ /^=head1 PURPOSE\n(.*?)(?=^=head1 |\z)/ms;
my ($wait_status_helper) = $t124_source =~ /^sub _issue634_wait_status \{\n(.*?)^\}/ms;
my ($t1191_record) = $limits =~ /^Issue 634 baseline run record: (t\/1191 at f312f20f45608a0737c61a48882d44f76e99ce71 \(merged #612\): prove -b t\/1191-issue612-play-after-typing\.t; \d+ tests, \d+ failed, \d+ skipped; \d+ TODO unexpectedly passed \([\d, ]+\)\.)$/m;
my ($t124_record) = $t124_source =~ /^Issue 634 focused run record: (t\/1224 only; Linux working tree based on [0-9a-f]{40}; command: prove -j 10 -b -lv t\/1224-issue634-harness-limits\.t\.)$/m;
ok( !@run_lines && !@count_lines
      && defined $t1191_record
      && defined $t124_record
      && $t124_record !~ /\b\d+ tests?, \d+ passed, \d+ skipped\b/
      && defined $t124_purpose
      && $t124_purpose =~ /POD\s+checks only require named items and qualifying text in t\/1191/i
      && $t124_purpose =~ /do not prove completeness of the limits or alignment with the current\s+driver/i
      && $t124_purpose =~ /run record without a fixed count/i
      && $t124_purpose !~ /run-stamped count record/i
      && defined $wait_status_helper
      && $wait_status_helper =~ /\$\^O ne \x27MSWin32\x27\s*&&\s*POSIX::WIFSIGNALED/,
    '634 POD and wait-status check: format/scope only, explicit documentation limits, and guarded POSIX signal decoding' );
my ($residuals) = $source =~ /^=head1 RESIDUALS\n(.*?)(?=^=head1 |\z)/ms;
ok( defined $residuals
      && $residuals !~ /\b(?:file stands at|standing counts?)[^\n]*\b\d+ cells\b/i
      && $residuals !~ /\b522 cells\b/,
    '634 POD: no stale unqualified cell total remains beside the one run record' );

__END__

=head1 NAME

t/1224-issue634-harness-limits.t - the t/1191 vm harness, confirm, focus order and named limits

=head1 PURPOSE

Issue 634 scope B pins. This test extracts the whole current
t/1191 driver, then inserts two probe branches into the in-memory
child copy. Those branches call the driver's existing confirm,
focus, blur, dispatch and vm context; t/1191 is not rewritten on
disk. They pin confirm answers, event order, relatedTarget,
post-action activeElement, exact no-op event arrays, and child
timeouts and signal failures before JSON decoding. Separate
POD cells pin the named model limits, one item per limit, what a
green cell does not prove, the bridged-live half, reasons for
ruled-out fixes, and a run record without a fixed count. Those POD
checks only require named items and qualifying text in t/1191; they
do not prove completeness of the limits or alignment with the current
driver.

=head1 WHY IT EXISTS

A harness whose confirm always says yes, whose blur() is empty
and whose limits are four lines lets cells claim more than the
model proves, and the next reader rediscovers the gap as
confidence.

=head1 WHEN TO USE

Run it when the t/1191 driver, its DOM stubs, child process
handling or its POD limits change, and before any ticket that
widens the harness.

=head1 HOW TO USE

    prove -lv t/1224-issue634-harness-limits.t

Node cells skip where node is missing; a skip is not a pass, and
DD_REQUIRE_NODE=1 bails out instead. The two signal-status cells skip
on Win32 because wait statuses there do not use POSIX signal
encodings. The POD cells run anywhere.

=head1 WHAT USES IT

The issue 634 branch proof, beside t/1191 itself.

=head1 EXAMPLES

Stage confirm_answers [0], press the probe handler: it asks,
is told no, and no submit stands. On the unfixed driver confirm
always answers true and the submit stands, so the cell reds. The
focus probe calls blur() twice before focus and again after a
completed blur; both no-op cases must preserve the exact event
array.

=head1 RUN RECORD

Issue 634 focused run record: t/1224 only; Linux working tree based on 70c98c5834a7ad781a9f5d5a44cb59e86341bc0e; command: prove -j 10 -b -lv t/1224-issue634-harness-limits.t.

This record names the focused test and command only. It is not a
t/1191 result or cell total, and does not assert a platform-specific
test, pass, or skip count.

=head1 RESIDUALS

The t/1224 run record above is separate from the t/1191 baseline
record in HARNESS LIMITS. The probe records
activeElement on each event but asserts it only for focus and
focusin plus post-action checkpoints. It makes no cross-browser
claim about activeElement during blur or focusout because this
test has no real-browser leg. Disabled-element focusability,
capture and default actions are named limits, not modelled here.

=cut
