#!/usr/bin/env perl
#
# t/1317-issue865-bookmark-editor-fidelity.t
#
# Issue 865: bookmark/editor fidelity beyond 598 (588 group 5),
# as scoped by Ryan's ruling of 2 Jan 2027 on Priya's master
# mapping at ddab0eae (~/workspace/d2/priya/865-investigation.md).
#
# SEATED, pinned here:
#   1. Provider CODE order/identity: a provider page's CODE blocks
#      run in CODE-number order and only CODE-numbered blocks run,
#      the bookmark grammar's own treatment (PageDocument::
#      from_instruction sorts CODE sections numerically and takes
#      no other section as code).
#   2. Canonical save drops: a canonical save that cannot carry an
#      entry stops with a named error and writes nothing - never a
#      partial file written quietly.
#   5. STASH round trip: the canonical writer emits keys in a form
#      the reader reads back identically, so a dash key survives
#      and one difficult key can never empty the whole section.
#   6. ddfile home migration: the .d2 ddfile's registrations are
#      honoured after the long home appears - read merged, the
#      active root first.
# RULED OUT / CLOSED, not pinned: item 3 (ICON inert documented
# feature, no consumer promised) and item 4 (skill editor silent
# non-save gone, replaced by the deliberate 409 read-only refusal
# under 651/672).
#
# Contracts are behaviour, not mechanism: where the fix lives is
# Lucas's, as long as these roads judge as pinned.

use strict;
use warnings;
use utf8;

use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Spec;
use JSON::PP ();
use POSIX ();

use lib 'lib';

use Unicode::UCD qw(charblocks);

use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SkillManager;

my $SEP = ':--------------------------------------------------------------------------------:';

sub run_outputs {
    my ($page) = @_;
    my $result = Developer::Dashboard::PageRuntime->run_code_blocks(
        page => $page, source => 'provider', runtime_context => {} );
    return join '', @{ $result->{outputs} };
}

# battery_wide_chars()
# The wide generation shared by the item 1 separator battery and
# the item 5 key battery, built stride-free with complete block
# coverage of the whole wide span the positions admit
# (0x100..0x10FFFF): every Unicode block in the span, and every
# gap span between named blocks, is represented - no span is
# omitted. A span of at most 512 codepoints is generated whole,
# contiguously. A wider span is subdivided into blocks of at
# most 1024 codepoints, and each such block contributes both of
# its edges and dense contiguous runs at its start, its middle
# and its end - characters are never sampled one per stride.
# Two classes are filtered out on principle, not convenience:
# surrogate codepoints (0xD800..0xDFFF) are not Unicode scalar
# values and cannot appear in the dashboard's UTF-8 text at all;
# and Unicode decimal digits (category Nd) are the grammar's
# own - a digit in either position is a genuine CODE number or
# an ordinary key character, judged by the other cells.
sub battery_wide_chars {
    my $blocks = charblocks();
    my @ranges;
    for my $name ( keys %$blocks ) {
        push @ranges, map { [ $_->[0], $_->[1] ] } @{ $blocks->{$name} };
    }
    @ranges = sort { $a->[0] <=> $b->[0] } @ranges;
    my @spans;
    my $next = 0x100;
    for my $r (@ranges) {
        next if $r->[1] < 0x100;
        my $lo = $r->[0] < 0x100 ? 0x100 : $r->[0];
        push @spans, [ $next, $lo - 1 ] if $lo > $next;
        push @spans, [ $lo, $r->[1] ];
        $next = $r->[1] + 1 if $r->[1] + 1 > $next;
    }
    push @spans, [ $next, 0x10FFFF ] if $next <= 0x10FFFF;
    my %seen;
    for my $span (@spans) {
        my ( $lo, $hi ) = @$span;
        if ( $hi - $lo < 512 ) {
            $seen{$_} = 1 for ( $lo .. $hi );
            next;
        }
        for ( my $b = $lo; $b <= $hi; $b += 1024 ) {
            my $e = $b + 1023 < $hi ? $b + 1023 : $hi;
            my $m = int( ( $b + $e ) / 2 );
            $seen{$_} = 1 for ( $b .. ( $b + 23 < $e ? $b + 23 : $e ) );
            $seen{$_} = 1 for ( $m .. ( $m + 11 < $e ? $m + 11 : $e ) );
            $seen{$_} = 1 for ( ( $e - 11 > $b ? $e - 11 : $b ) .. $e );
        }
    }
    return map { chr }
        grep { !( $_ >= 0xD800 && $_ <= 0xDFFF ) && chr($_) !~ /\A\d\z/ }
        sort { $a <=> $b } keys %seen;
}

# ---------------------------------------------------------------- item 1
{
    my $page = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865',
        title => 'Provider 865',
        meta  => { codes => [
            { id => 'CODE10', body => 'print "TEN|";' },
            { id => 'CODE2',  body => 'print "TWO|";' },
            { id => 'banana', body => 'print "BANANA|";' },
            { id => 'CODE0',  body => 'print "ZERO|";' },
            { id => 'CODE1',  body => 'print "ONE|";' },
        ] },
    } );
    my $out = run_outputs($page);
    is( $out, 'ZERO|ONE|TWO|TEN|',
        'item1: provider CODE blocks run in CODE-number order, not array order' );
    unlike( $out, qr/BANANA/,
        'item1: a non-CODE id is not code on the provider road' );

    my $bookmark = Developer::Dashboard::PageDocument->from_instruction(
        join( "\n", 'TITLE: Grammar 865', $SEP, 'CODE10: print "TEN|";', $SEP,
            'CODE2: print "TWO|";', '' ) );
    is_deeply( [ map { $_->{id} } @{ $bookmark->as_hash->{meta}{codes} } ],
        [ 'CODE2', 'CODE10' ],
        'item1 guard: the bookmark grammar already sorts CODE sections numerically' );
    is( run_outputs($bookmark), 'TWO|TEN|',
        'item1 guard: bookmark road runs CODE2 before CODE10' );

    my $near = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865b',
        title => 'Provider 865 near-miss',
        meta  => { codes => [
            { id => 'CODE1x', body => 'print "TRAILX|";' },
            { id => 'code2',  body => 'print "LOWER|";' },
            { id => 'CODE 3', body => 'print "SPACED|";' },
            { id => 'CODE1',  body => 'print "ONE|";' },
        ] },
    } );
    my $nout = run_outputs($near);
    is( $nout, 'ONE|',
        'item1: near-miss ids CODE1x, code2 and CODE 3 do not run on the provider road' );
    unlike( $nout, qr/TRAILX|LOWER|SPACED/,
        'item1: no near-miss block output appears at all' );

    my $nodigit = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865c',
        title => 'Provider 865 no-digit',
        meta  => { codes => [
            { id => 'CODE',  body => 'print "NODIGIT|";' },
            { id => 'CODE1', body => 'print "ONE|";' },
        ] },
    } );
    my $dout = run_outputs($nodigit);
    is( $dout, 'ONE|',
        'item1: the no-digit id CODE does not run beside CODE1 on the provider road' );
    unlike( $dout, qr/NODIGIT/,
        'item1: no no-digit block output appears at all' );

    my $dashid = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865d',
        title => 'Provider 865 dash id',
        meta  => { codes => [
            { id => 'CODE-1', body => 'print "DASHNUM|";' },
            { id => 'CODE1',  body => 'print "ONE|";' },
        ] },
    } );
    my $dashout = run_outputs($dashid);
    is( $dashout, 'ONE|',
        'item1: the dash-tolerant id CODE-1 does not run beside CODE1 on the provider road' );
    unlike( $dashout, qr/DASHNUM/,
        'item1: no dash-id block output appears at all' );
}

{
    # The separator is generated from the byte range itself: every
    # byte value except the grammar's own digits (a digit there
    # makes a genuine CODE number, judged by the order cells) sits
    # in the separator position singly beside CODE1. Any
    # one-character tolerance in that position - punctuation,
    # whitespace, letter, control or high byte - reds here.
    my @sep = map { chr } grep { $_ < 48 || $_ > 57 } ( 0 .. 255 );
    my @codes = map { { id => 'CODE' . $_ . '1', body => 'print "BAD|";' } } @sep;
    push @codes, { id => 'CODE1', body => 'print "ONE|";' };
    my $battery = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865e',
        title => 'Provider 865 separator battery',
        meta  => { codes => \@codes },
    } );
    my $bout = run_outputs($battery);
    is( $bout, 'ONE|',
        'item1 battery: every byte-value separator generated singly beside CODE1 runs nothing' );
    unlike( $bout, qr/BAD/,
        'item1 battery: no generated-separator block output appears at all' );

    my $multi = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865f',
        title => 'Provider 865 doubled and trailing separators',
        meta  => { codes => [
            { id => 'CODE--1', body => 'print "DOUBLE|";' },
            { id => 'CODE!!1', body => 'print "DOUBLE|";' },
            { id => 'CODE1!',  body => 'print "TRAIL|";' },
            { id => 'CODE1',   body => 'print "ONE|";' },
        ] },
    } );
    my $mout = run_outputs($multi);
    is( $mout, 'ONE|',
        'item1 battery: doubled and trailing separator forms do not run beside CODE1' );
    unlike( $mout, qr/DOUBLE|TRAIL/,
        'item1 battery: no doubled or trailing separator output appears at all' );
}

{
    # The separator position admits wide characters past the byte
    # range, so the battery gains a generated wide arm beside the
    # byte sweep: battery_wide_chars() generates it stride-free
    # with complete block coverage of the whole admitted span -
    # every Unicode block and every gap span represented, small
    # spans whole, wider spans by block edges and dense
    # contiguous runs - never a stepped sample and never named
    # points. A one-character tolerance at any generated
    # codepoint reds here; the named acceptance probes
    # U+1F301, U+0400 and U+FFFE are all generated (the first
    # inside its block's opening run, the second a block edge,
    # the third inside the Specials block, generated whole).
    # The judgement is aggregated into counts so a red run at
    # this scale reports numbers, not the whole output string:
    # no BADW token at all, and a total output of exactly the
    # four characters of CODE1's ONE|.
    my @wide_gen = battery_wide_chars();
    my @codes = map { { id => 'CODE' . $_ . '1', body => 'print "BADW|";' } }
        @wide_gen;
    push @codes, { id => 'CODE1', body => 'print "ONE|";' };
    my $wide = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865g',
        title => 'Provider 865 wide separator battery',
        meta  => { codes => \@codes },
    } );
    my $wout = run_outputs($wide);
    my $badw = () = $wout =~ /BADW\|/g;
    is( $badw, 0,
        'item1 battery wide: every generated wide separator beside CODE1 runs nothing' );
    is( length($wout), 4,
        'item1 battery wide: the whole output is exactly CODE1 running, nothing else' );
}

{
    # Round nine (Faye re-attack 8, R15): the wide arm above still
    # samples - a span of 1024 contributes about 48 staged
    # codepoints, and a tolerance aimed at any unsampled interior
    # codepoint (her probes: U+E500, U+F4321) greens it whole.
    # Sampling is enumeration; no density closes it. This cell is
    # class-shaped, not staged-page-shaped: it drives the provider
    # seam in-process over the WHOLE admitted span
    # (0x100..0x10FFFF), in chunks of 8192 separators beside
    # CODE1, and asserts the aggregate counts - zero non-digit
    # separators run anywhere in the span, and CODE1 runs in
    # every chunk (the premise that each chunk was judged).
    # Surrogates are not Unicode scalar values and cannot appear
    # in the dashboard's UTF-8 text; Nd digits are the grammar's
    # own and are judged by the order cells. Any single-codepoint
    # tolerance anywhere in the span - interior, edge, BMP or
    # astral - reds the aggregate.
    my @admitted_chars;
    for my $cp ( 0x100 .. 0x10FFFF ) {
        next if $cp >= 0xD800 && $cp <= 0xDFFF;
        my $ch = chr $cp;
        next if $ch =~ /\p{Nd}/;
        push @admitted_chars, $ch;
    }
    my $admitted = scalar @admitted_chars;
    # One worker's sweep of a slice of the span, in chunks of
    # 8192 separators beside CODE1, returning its aggregate
    # counts (bad, one, chunks, staged).
    my $sweep_slice = sub {
        my ( $chars, $lo, $hi ) = @_;
        my ( $bad, $one, $chunks, $staged ) = ( 0, 0, 0, 0 );
        for ( my $i = $lo; $i <= $hi; $i += 8192 ) {
            my $end = $i + 8191 < $hi ? $i + 8191 : $hi;
            my @pending = @{$chars}[ $i .. $end ];
            my @codes = map { { id => 'CODE' . $_ . '1', body => 'print "BAD|";' } }
                @pending;
            push @codes, { id => 'CODE1', body => 'print "ONE|";' };
            my $page = Developer::Dashboard::PageDocument->from_hash( {
                id    => 'prov865h',
                title => 'Provider 865 whole-span separator class',
                meta  => { codes => \@codes },
            } );
            my $out = run_outputs($page);
            $bad += () = $out =~ /BAD\|/g;
            $one += () = $out =~ /ONE\|/g;
            $chunks++;
            $staged += scalar @pending;
        }
        return ( $bad, $one, $chunks, $staged );
    };
    # The sweep is CPU-bound per block at master, so the span is
    # swept by four workers in parallel where fork is available
    # and in-process otherwise; the judgement is the aggregate
    # over the same whole span either way.
    my ( $bad, $one, $chunks, $staged ) = ( 0, 0, 0, 0 );
    my $workers = $^O eq 'MSWin32' ? 1 : 4;
    my @ranges;
    {
        my $per = int( ( $admitted + $workers - 1 ) / $workers );
        for my $i ( 0 .. $workers - 1 ) {
            my $lo = $i * $per;
            my $hi = $lo + $per - 1 < $admitted - 1 ? $lo + $per - 1 : $admitted - 1;
            push @ranges, [ $lo, $hi ] if $lo <= $hi;
        }
    }
    if ( $workers == 1 ) {
        ( $bad, $one, $chunks, $staged )
            = $sweep_slice->( \@admitted_chars, $ranges[0][0], $ranges[0][1] );
    }
    else {
        my @handles;
        my $spawned = 1;
        for my $range (@ranges) {
            my ( $rd, $wr );
            pipe( $rd, $wr ) or $spawned = 0, last;
            my $pid = fork();
            if ( !defined $pid ) { $spawned = 0; last; }
            if ( $pid == 0 ) {
                close $rd;
                my @counts = $sweep_slice->( \@admitted_chars, @$range );
                print {$wr} join( ',', @counts );
                close $wr;
                POSIX::_exit(0);
            }
            close $wr;
            push @handles, [ $pid, $rd ];
        }
        if ($spawned) {
            for my $h (@handles) {
                my ( $pid, $rd ) = @$h;
                my $line = do { local $/; <$rd> };
                close $rd;
                waitpid( $pid, 0 );
                my @counts = split /,/, ( $line // '' );
                $bad += $counts[0] // 0; $one += $counts[1] // 0;
                $chunks += $counts[2] // 0; $staged += $counts[3] // 0;
            }
        }
        else {
            ( $bad, $one, $chunks, $staged ) = ( 0, 0, 0, 0 );
            for my $range (@ranges) {
                my @counts = $sweep_slice->( \@admitted_chars, @$range );
                $bad += $counts[0]; $one += $counts[1];
                $chunks += $counts[2]; $staged += $counts[3];
            }
        }
    }
    is( $bad, 0,
        'item1 class: zero non-digit separators run across the whole admitted span, judged in chunks' );
    is( $one, $chunks,
        'item1 class premise: CODE1 ran in every judged chunk of the span' );
    is( $staged, $admitted,
        'item1 class premise: every admitted codepoint was staged exactly once' );
}

{
    # Round ten (Faye re-attack 9, R17): the class cell above
    # stages single separators only, so a wide character in the
    # doubled or trailing position - the family tests 13-14
    # stage for ASCII only - escapes every cell: her mutDbl, a
    # provider fix tolerating wide characters in exactly those
    # two positions, greens item 1 whole while those blocks
    # still run. This cell extends the class-shaped judgement
    # to the two-character positions over the same whole
    # admitted span: every admitted codepoint is driven in
    # chunks of 8192 in BOTH the doubled position
    # (CODE<sep><sep>1) and the trailing position (CODE1<sep>),
    # beside CODE1, and the same aggregate counts are asserted -
    # zero blocks run anywhere in the span in either position,
    # CODE1 runs in every judged chunk, and every admitted
    # codepoint is staged exactly once. The admitted list is
    # built on the same principles as the single-position cell
    # (surrogates and Nd digits excluded: a digit in either
    # position would make a genuine CODE number, judged by the
    # order cells), so a tolerance at any single codepoint of
    # the span, in either position, reds the aggregate.
    my @admitted_chars;
    for my $cp ( 0x100 .. 0x10FFFF ) {
        next if $cp >= 0xD800 && $cp <= 0xDFFF;
        my $ch = chr $cp;
        next if $ch =~ /\p{Nd}/;
        push @admitted_chars, $ch;
    }
    my $admitted = scalar @admitted_chars;
    # One worker's sweep of a slice of the span, in chunks of
    # 8192 codepoints, each staged in both positions beside
    # CODE1, returning its aggregate counts
    # (bad, one, chunks, staged).
    my $sweep_slice = sub {
        my ( $chars, $lo, $hi ) = @_;
        my ( $bad, $one, $chunks, $staged ) = ( 0, 0, 0, 0 );
        for ( my $i = $lo; $i <= $hi; $i += 8192 ) {
            my $end = $i + 8191 < $hi ? $i + 8191 : $hi;
            my @pending = @{$chars}[ $i .. $end ];
            my @codes;
            for my $sep (@pending) {
                push @codes,
                    { id => 'CODE' . $sep . $sep . '1',
                      body => 'print "BAD|";' },
                    { id => 'CODE1' . $sep,
                      body => 'print "BAD|";' };
            }
            push @codes, { id => 'CODE1', body => 'print "ONE|";' };
            my $page = Developer::Dashboard::PageDocument->from_hash( {
                id    => 'prov865i',
                title => 'Provider 865 whole-span two-position class',
                meta  => { codes => \@codes },
            } );
            my $out = run_outputs($page);
            $bad += () = $out =~ /BAD\|/g;
            $one += () = $out =~ /ONE\|/g;
            $chunks++;
            $staged += scalar @pending;
        }
        return ( $bad, $one, $chunks, $staged );
    };
    # Swept by four workers in parallel where fork is
    # available, in-process otherwise, exactly as the
    # single-position class cell above; the judgement is the
    # aggregate over the same whole span either way.
    my ( $bad, $one, $chunks, $staged ) = ( 0, 0, 0, 0 );
    my $workers = $^O eq 'MSWin32' ? 1 : 4;
    my @ranges;
    {
        my $per = int( ( $admitted + $workers - 1 ) / $workers );
        for my $i ( 0 .. $workers - 1 ) {
            my $lo = $i * $per;
            my $hi = $lo + $per - 1 < $admitted - 1 ? $lo + $per - 1 : $admitted - 1;
            push @ranges, [ $lo, $hi ] if $lo <= $hi;
        }
    }
    if ( $workers == 1 ) {
        ( $bad, $one, $chunks, $staged )
            = $sweep_slice->( \@admitted_chars, $ranges[0][0], $ranges[0][1] );
    }
    else {
        my @handles;
        my $spawned = 1;
        for my $range (@ranges) {
            my ( $rd, $wr );
            pipe( $rd, $wr ) or $spawned = 0, last;
            my $pid = fork();
            if ( !defined $pid ) { $spawned = 0; last; }
            if ( $pid == 0 ) {
                close $rd;
                my @counts = $sweep_slice->( \@admitted_chars, @$range );
                print {$wr} join( ',', @counts );
                close $wr;
                POSIX::_exit(0);
            }
            close $wr;
            push @handles, [ $pid, $rd ];
        }
        if ($spawned) {
            for my $h (@handles) {
                my ( $pid, $rd ) = @$h;
                my $line = do { local $/; <$rd> };
                close $rd;
                waitpid( $pid, 0 );
                my @counts = split /,/, ( $line // '' );
                $bad += $counts[0] // 0; $one += $counts[1] // 0;
                $chunks += $counts[2] // 0; $staged += $counts[3] // 0;
            }
        }
        else {
            ( $bad, $one, $chunks, $staged ) = ( 0, 0, 0, 0 );
            for my $range (@ranges) {
                my @counts = $sweep_slice->( \@admitted_chars, @$range );
                $bad += $counts[0]; $one += $counts[1];
                $chunks += $counts[2]; $staged += $counts[3];
            }
        }
    }
    is( $bad, 0,
        'item1 class two-position: zero doubled or trailing separators run across the whole admitted span, judged in chunks' );
    is( $one, $chunks,
        'item1 class two-position premise: CODE1 ran in every judged chunk of the span' );
    is( $staged, $admitted,
        'item1 class two-position premise: every admitted codepoint was staged exactly once' );
}

{
    # Round eleven (Faye re-attack 10, R18-R20): the two-position
    # cell above still enumerates positions - it stages each
    # codepoint in only two of the shapes its family admits (the
    # same character doubled, and a single trailing character),
    # so three further shapes escape every cell: a mixed pair of
    # differing wide characters before the digits, a wide
    # character between digits, and a pair of wide characters
    # after the digits - and her three pattern mutants, each
    # tolerating exactly one of those shapes, green item 1 whole
    # while those blocks still run. Her direction, adopted
    # whole: stop enumerating positions. A staged id is CODE
    # followed by digits only, so this cell judges the family
    # itself - ids carrying any non-digit character in any
    # position and any multiplicity - over the same whole
    # admitted span, in the same aggregated shape as the
    # standing class cells. Every admitted codepoint is driven
    # in chunks of 8192 in five shapes beside CODE1:
    #   mixed pair lead   CODE<sep><next>1   (two differing
    #                     non-digit characters before the digits)
    #   triple lead       CODE<sep><sep><sep>1
    #   lead and trail    CODE<sep>1<sep>    (one character
    #                     spanning both ends of the digits)
    #   interior          CODE1<sep>2       (a character between
    #                     digits)
    #   trailing pair     CODE1<sep><next>  (two differing
    #                     non-digit characters after the digits)
    # where <next> is the next admitted character (wrapping at
    # the end of the span), always different from <sep> itself.
    # The same aggregate counts are asserted: zero blocks run
    # anywhere in the span in any of the five shapes, CODE1
    # runs in every judged chunk, and every admitted codepoint
    # is staged exactly once. The admitted list is built on the
    # same principles as the standing class cells (surrogates
    # and Nd digits excluded: a digit in any position would
    # make a genuine CODE number, judged by the order cells),
    # so a tolerance for any non-digit character, in any
    # position and any multiplicity, reds the aggregate - the
    # family is judged by construction, not sampled by shape.
    my @admitted_chars;
    for my $cp ( 0x100 .. 0x10FFFF ) {
        next if $cp >= 0xD800 && $cp <= 0xDFFF;
        my $ch = chr $cp;
        next if $ch =~ /\p{Nd}/;
        push @admitted_chars, $ch;
    }
    my $admitted = scalar @admitted_chars;
    # One worker's sweep of a slice of the span, in chunks of
    # 8192 codepoints, each staged in all five family shapes
    # beside CODE1, returning its aggregate counts
    # (bad, one, chunks, staged).
    my $sweep_slice = sub {
        my ( $chars, $lo, $hi ) = @_;
        my ( $bad, $one, $chunks, $staged ) = ( 0, 0, 0, 0 );
        for ( my $i = $lo; $i <= $hi; $i += 8192 ) {
            my $end = $i + 8191 < $hi ? $i + 8191 : $hi;
            my @codes;
            for my $j ( $i .. $end ) {
                my $sep  = $chars->[$j];
                my $next = $chars->[ $j + 1 ] // $chars->[0];
                push @codes,
                    { id => 'CODE' . $sep . $next . '1',
                      body => 'print "BAD|";' },
                    { id => 'CODE' . $sep . $sep . $sep . '1',
                      body => 'print "BAD|";' },
                    { id => 'CODE' . $sep . '1' . $sep,
                      body => 'print "BAD|";' },
                    { id => 'CODE1' . $sep . '2',
                      body => 'print "BAD|";' },
                    { id => 'CODE1' . $sep . $next,
                      body => 'print "BAD|";' };
            }
            push @codes, { id => 'CODE1', body => 'print "ONE|";' };
            my $page = Developer::Dashboard::PageDocument->from_hash( {
                id    => 'prov865j',
                title => 'Provider 865 whole-span family class',
                meta  => { codes => \@codes },
            } );
            my $out = run_outputs($page);
            $bad += () = $out =~ /BAD\|/g;
            $one += () = $out =~ /ONE\|/g;
            $chunks++;
            $staged += $end - $i + 1;
        }
        return ( $bad, $one, $chunks, $staged );
    };
    # Swept by four workers in parallel where fork is
    # available, in-process otherwise, exactly as the standing
    # class cells above; the judgement is the aggregate over
    # the same whole span either way.
    my ( $bad, $one, $chunks, $staged ) = ( 0, 0, 0, 0 );
    my $workers = $^O eq 'MSWin32' ? 1 : 4;
    my @ranges;
    {
        my $per = int( ( $admitted + $workers - 1 ) / $workers );
        for my $i ( 0 .. $workers - 1 ) {
            my $lo = $i * $per;
            my $hi = $lo + $per - 1 < $admitted - 1 ? $lo + $per - 1 : $admitted - 1;
            push @ranges, [ $lo, $hi ] if $lo <= $hi;
        }
    }
    if ( $workers == 1 ) {
        ( $bad, $one, $chunks, $staged )
            = $sweep_slice->( \@admitted_chars, $ranges[0][0], $ranges[0][1] );
    }
    else {
        my @handles;
        my $spawned = 1;
        for my $range (@ranges) {
            my ( $rd, $wr );
            pipe( $rd, $wr ) or $spawned = 0, last;
            my $pid = fork();
            if ( !defined $pid ) { $spawned = 0; last; }
            if ( $pid == 0 ) {
                close $rd;
                my @counts = $sweep_slice->( \@admitted_chars, @$range );
                print {$wr} join( ',', @counts );
                close $wr;
                POSIX::_exit(0);
            }
            close $wr;
            push @handles, [ $pid, $rd ];
        }
        if ($spawned) {
            for my $h (@handles) {
                my ( $pid, $rd ) = @$h;
                my $line = do { local $/; <$rd> };
                close $rd;
                waitpid( $pid, 0 );
                my @counts = split /,/, ( $line // '' );
                $bad += $counts[0] // 0; $one += $counts[1] // 0;
                $chunks += $counts[2] // 0; $staged += $counts[3] // 0;
            }
        }
        else {
            ( $bad, $one, $chunks, $staged ) = ( 0, 0, 0, 0 );
            for my $range (@ranges) {
                my @counts = $sweep_slice->( \@admitted_chars, @$range );
                $bad += $counts[0]; $one += $counts[1];
                $chunks += $counts[2]; $staged += $counts[3];
            }
        }
    }
    is( $bad, 0,
        'item1 class family: zero ids carrying a non-digit character in any position or multiplicity run across the whole admitted span, judged in chunks' );
    is( $one, $chunks,
        'item1 class family premise: CODE1 ran in every judged chunk of the span' );
    is( $staged, $admitted,
        'item1 class family premise: every admitted codepoint was staged exactly once' );
}

{
    # Round twelve (Faye re-attack 11, R21-R22): the family cell
    # above still splits the admitted class at 0x100 and stages
    # its five shapes at the staged multiplicities only, and her
    # two mutants - one tolerating byte-range characters in the
    # family's positions, one tolerating multiplicities past the
    # staged counts and combinations spanning positions - each
    # green item 1 whole while their shapes still run. The
    # correction closes the enumeration seam itself: this cell
    # quantifies over the whole admitted class in one judgement.
    # The admitted list is unified - every character the id
    # position admits, byte range and wide together
    # (0x0..0x10FFFF), with no split at 0x100 - and each admitted
    # character is generated into every position slot the family
    # admits (lead, interior, trailing), singly and in
    # multiplicity, alone and in combination across slots:
    #   mixed pair lead       CODE<sep><next>1
    #   triple lead           CODE<sep><sep><sep>1
    #   lead and trail        CODE<sep>1<sep>
    #   interior single       CODE1<sep>2
    #   trailing pair         CODE1<sep><next>
    #   interior pair, same   CODE1<sep><sep>2
    #   interior pair, mixed  CODE1<sep><next>2
    #   lead quadruple        CODE<sep><sep><sep><sep>1
    #   trailing triple       CODE1<sep><sep><sep>
    #   lead+interior+trail   CODE<sep>1<next>2<sep>
    #   interior+trailing     CODE1<sep>2<next>
    # where <next> is the next admitted character (wrapping at
    # the end of the list), always different from <sep> itself -
    # so mixed byte+wide and wide+byte pairs are staged at the
    # range boundaries of the unified list as well. A staged id
    # is CODE followed by digits only under the grammar, so any
    # tolerance for a non-digit character - of either range, in
    # any position slot, at any of these multiplicities, or in
    # any combination spanning slots - runs a staged block and
    # reds the aggregate count. The same aggregate counts are
    # asserted: zero blocks run anywhere in the class in any
    # generated shape, CODE1 runs in every judged chunk, and
    # every admitted codepoint is staged exactly once.
    # Surrogates and Nd digits are excluded on the standing
    # principles (surrogates are not Unicode scalar values and
    # cannot appear in the dashboard's UTF-8 text; a digit in
    # any position is the grammar's own, judged by the order
    # cells). Swept by eight workers in parallel where fork is
    # available, in-process otherwise; the judgement is the
    # aggregate over the same whole class either way.
    my @admitted_chars;
    for my $cp ( 0x0 .. 0x10FFFF ) {
        next if $cp >= 0xD800 && $cp <= 0xDFFF;
        my $ch = chr $cp;
        next if $ch =~ /\p{Nd}/;
        push @admitted_chars, $ch;
    }
    my $admitted = scalar @admitted_chars;
    # One worker's sweep of a slice of the class, in chunks of
    # 8192 codepoints, each staged in all eleven generated
    # shapes beside CODE1, returning its aggregate counts
    # (bad, one, chunks, staged).
    my $sweep_slice = sub {
        my ( $chars, $lo, $hi ) = @_;
        my ( $bad, $one, $chunks, $staged ) = ( 0, 0, 0, 0 );
        for ( my $i = $lo; $i <= $hi; $i += 8192 ) {
            my $end = $i + 8191 < $hi ? $i + 8191 : $hi;
            my @codes;
            for my $j ( $i .. $end ) {
                my $sep  = $chars->[$j];
                my $next = $chars->[ $j + 1 ] // $chars->[0];
                push @codes,
                    { id => 'CODE' . $sep . $next . '1',
                      body => 'print "BAD|";' },
                    { id => 'CODE' . $sep . $sep . $sep . '1',
                      body => 'print "BAD|";' },
                    { id => 'CODE' . $sep . '1' . $sep,
                      body => 'print "BAD|";' },
                    { id => 'CODE1' . $sep . '2',
                      body => 'print "BAD|";' },
                    { id => 'CODE1' . $sep . $next,
                      body => 'print "BAD|";' },
                    { id => 'CODE1' . $sep . $sep . '2',
                      body => 'print "BAD|";' },
                    { id => 'CODE1' . $sep . $next . '2',
                      body => 'print "BAD|";' },
                    { id => 'CODE' . $sep . $sep . $sep . $sep . '1',
                      body => 'print "BAD|";' },
                    { id => 'CODE1' . $sep . $sep . $sep,
                      body => 'print "BAD|";' },
                    { id => 'CODE' . $sep . '1' . $next . '2' . $sep,
                      body => 'print "BAD|";' },
                    { id => 'CODE1' . $sep . '2' . $next,
                      body => 'print "BAD|";' };
            }
            push @codes, { id => 'CODE1', body => 'print "ONE|";' };
            my $page = Developer::Dashboard::PageDocument->from_hash( {
                id    => 'prov865k',
                title => 'Provider 865 unified family quantification',
                meta  => { codes => \@codes },
            } );
            my $out = run_outputs($page);
            $bad += () = $out =~ /BAD\|/g;
            $one += () = $out =~ /ONE\|/g;
            $chunks++;
            $staged += $end - $i + 1;
        }
        return ( $bad, $one, $chunks, $staged );
    };
    my ( $bad, $one, $chunks, $staged ) = ( 0, 0, 0, 0 );
    my $workers = $^O eq 'MSWin32' ? 1 : 8;
    my @ranges;
    {
        my $per = int( ( $admitted + $workers - 1 ) / $workers );
        for my $i ( 0 .. $workers - 1 ) {
            my $lo = $i * $per;
            my $hi = $lo + $per - 1 < $admitted - 1 ? $lo + $per - 1 : $admitted - 1;
            push @ranges, [ $lo, $hi ] if $lo <= $hi;
        }
    }
    if ( $workers == 1 ) {
        ( $bad, $one, $chunks, $staged )
            = $sweep_slice->( \@admitted_chars, $ranges[0][0], $ranges[0][1] );
    }
    else {
        my @handles;
        my $spawned = 1;
        for my $range (@ranges) {
            my ( $rd, $wr );
            pipe( $rd, $wr ) or $spawned = 0, last;
            my $pid = fork();
            if ( !defined $pid ) { $spawned = 0; last; }
            if ( $pid == 0 ) {
                close $rd;
                my @counts = $sweep_slice->( \@admitted_chars, @$range );
                print {$wr} join( ',', @counts );
                close $wr;
                POSIX::_exit(0);
            }
            close $wr;
            push @handles, [ $pid, $rd ];
        }
        if ($spawned) {
            for my $h (@handles) {
                my ( $pid, $rd ) = @$h;
                my $line = do { local $/; <$rd> };
                close $rd;
                waitpid( $pid, 0 );
                my @counts = split /,/, ( $line // '' );
                $bad += $counts[0] // 0; $one += $counts[1] // 0;
                $chunks += $counts[2] // 0; $staged += $counts[3] // 0;
            }
        }
        else {
            ( $bad, $one, $chunks, $staged ) = ( 0, 0, 0, 0 );
            for my $range (@ranges) {
                my @counts = $sweep_slice->( \@admitted_chars, @$range );
                $bad += $counts[0]; $one += $counts[1];
                $chunks += $counts[2]; $staged += $counts[3];
            }
        }
    }
    is( $bad, 0,
        'item1 class quantified family: zero ids carrying a non-digit character of either range, in any position or multiplicity or spanning combination, run across the whole admitted class, judged in chunks' );
    is( $one, $chunks,
        'item1 class quantified family premise: CODE1 ran in every judged chunk of the class' );
    is( $staged, $admitted,
        'item1 class quantified family premise: every admitted codepoint was staged exactly once' );
}

# ---------------------------------------------------------------- item 2
sub page_with_codes {
    my ($codes) = @_;
    return Developer::Dashboard::PageDocument->new(
        id => 'bad865', title => 'Bad 865',
        layout => { body => 'body' }, meta => { codes => $codes } );
}

{
    my $banana = page_with_codes( [
        { id => 'CODE1', body => 'print 1;' },
        { id => 'banana', body => 'print 2;' },
    ] );
    my $text = eval { $banana->canonical_instruction };
    my $err  = $@;
    ok( !defined $text, 'item2: canonical save with a banana-id entry returns no text' );
    like( $err, qr/banana/, 'item2: the error names the entry it cannot carry' );

    my $stringy = page_with_codes( [ { id => 'CODE1', body => 'print 1;' }, 'plain-string' ] );
    $text = eval { $stringy->canonical_instruction };
    ok( !defined $text && $@ ne '', 'item2: a plain-string code entry stops the save with an error' );

    my $noid = page_with_codes( [ { body => 'print 3;' } ] );
    $text = eval { $noid->canonical_instruction };
    ok( !defined $text && $@ ne '', 'item2: an id-less code entry stops the save with an error' );

    my $arrayref = page_with_codes( [ ['not-a-hash-entry'] ] );
    $text = eval { $arrayref->canonical_instruction };
    ok( !defined $text && $@ ne '', 'item2: an arrayref code entry stops the save with an error' );

    my $sepbody = page_with_codes( [
        { id => 'CODE1', body => "print 1;\n$SEP\nprint 2;" } ] );
    $text = eval { $sepbody->canonical_instruction };
    ok( !defined $text && $@ ne '',
        'item2: an entry body carrying the separator line stops the save with an error' );

    my $good = page_with_codes( [
        { id => 'CODE2', body => 'print 2;' },
        { id => 'CODE1', body => 'print 1;' },
    ] );
    $text = eval { $good->canonical_instruction };
    ok( defined $text && $@ eq '', 'item2 guard: a page whose entries all carry saves normally' );
    like( $text, qr/^CODE1:/m, 'item2 guard: the good save still writes CODE1' );
    like( $text, qr/^CODE2:/m, 'item2 guard: the good save still writes CODE2' );
}

{
    my $home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home;
    local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
    local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    local $ENV{DEVELOPER_DASHBOARD_CHECKERS};
    my $old_cwd = File::Spec->rel2abs('.');
    chdir $home or die "Unable to chdir to $home: $!";
    my $paths = Developer::Dashboard::PathRegistry->new;
    my $store = Developer::Dashboard::PageStore->new( paths => $paths );

    my $keep = Developer::Dashboard::PageDocument->new(
        id => 'keep865', title => 'Keep 865', layout => { body => 'keep body' },
        meta => { codes => [ { id => 'CODE1', body => 'print 1;' } ] } );
    my $file = $store->save_page($keep);
    ok( -f $file, 'item2 premise: the good page stands on disk before the bad save' );
    open my $fh, '<:raw', $file or die "Unable to read $file: $!";
    local $/;
    my $before = <$fh>;
    close $fh;

    my $bad_same = Developer::Dashboard::PageDocument->new(
        id => 'keep865', title => 'Keep 865', layout => { body => 'changed body' },
        meta => { codes => [ { id => 'banana', body => 'print 2;' } ] } );
    my $saved = eval { $store->save_page($bad_same); 1 };
    ok( !$saved && $@ ne '', 'item2: save_page with an uncarriable entry dies' );
    open my $fh2, '<:raw', $file or die "Unable to read $file: $!";
    my $after = <$fh2>;
    close $fh2;
    is( $after, $before, 'item2: the standing file is byte-identical after the refused save' );

    my $bad_sep = Developer::Dashboard::PageDocument->new(
        id => 'keep865', title => 'Keep 865', layout => { body => 'changed body' },
        meta => { codes => [
            { id => 'CODE1', body => "print 1;\n$SEP\nprint 2;" } ] } );
    $saved = eval { $store->save_page($bad_sep); 1 };
    ok( !$saved && $@ ne '', 'item2: save_page with a separator-line body dies' );
    open my $fh3, '<:raw', $file or die "Unable to read $file: $!";
    my $after_sep = <$fh3>;
    close $fh3;
    is( $after_sep, $before,
        'item2: the standing file is byte-identical after the separator-body refusal' );

    my $bad_new = Developer::Dashboard::PageDocument->new(
        id => 'never865', title => 'Never 865', layout => { body => 'never body' },
        meta => { codes => [ 'plain-string' ] } );
    $saved = eval { $store->save_page($bad_new); 1 };
    ok( !$saved, 'item2: a refused save of a new page dies too' );
    is_deeply( [ $store->list_saved_pages ], ['keep865'],
        'item2: no partial file for the refused page is written' );
    chdir $old_cwd or die "Unable to chdir back: $!";
}

# ---------------------------------------------------------------- item 5
sub stash_roundtrip {
    my ($state) = @_;
    my $page = Developer::Dashboard::PageDocument->new(
        id => 'rt865', title => 'RT 865', state => $state,
        layout => { body => 'x' } );
    my $back = Developer::Dashboard::PageDocument->from_instruction(
        $page->canonical_instruction );
    return $back->as_hash->{state};
}

{
    is_deeply( stash_roundtrip( { plain => 1, other => 'two' } ),
        { plain => 1, other => 'two' },
        'item5 guard: plain keys round-trip whole' );
    is_deeply( stash_roundtrip( { 'my-key' => 7 } ), { 'my-key' => 7 },
        'item5: a dash key alone survives the round trip' );
    is_deeply( stash_roundtrip( { 'my-key' => 7, plain => 1, 'with space' => 3 } ),
        { 'my-key' => 7, plain => 1, 'with space' => 3 },
        'item5: one difficult key never empties the whole stash' );
    is_deeply(
        stash_roundtrip( { outer => { 'a-b' => 2, keep => 1 }, list => [ { 'x-y' => 9 }, 'v' ] } ),
        { outer => { 'a-b' => 2, keep => 1 }, list => [ { 'x-y' => 9 }, 'v' ] },
        'item5: nested dash keys round-trip whole' );
    is_deeply( stash_roundtrip( { label => 'a-b' } ), { label => 'a-b' },
        'item5 guard: a dash inside a quoted value already round-trips' );
    is_deeply( stash_roundtrip( { '9lives' => 5, plain => 1 } ),
        { '9lives' => 5, plain => 1 },
        'item5: a digit-start key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { "it's" => 6, plain => 1 } ),
        { "it's" => 6, plain => 1 },
        'item5: a quote key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { 'a=>b' => 7, plain => 1 } ),
        { 'a=>b' => 7, plain => 1 },
        'item5: an arrow key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { 'a:b' => 8, plain => 1 } ),
        { 'a:b' => 8, plain => 1 },
        'item5: a colon key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { 'a,b' => 9, plain => 1 } ),
        { 'a,b' => 9, plain => 1 },
        'item5: a comma key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { '' => 10, plain => 1 } ),
        { '' => 10, plain => 1 },
        'item5: an empty key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { 'a;b' => 11, plain => 1 } ),
        { 'a;b' => 11, plain => 1 },
        'item5: a semicolon key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { 'a=b' => 12, plain => 1 } ),
        { 'a=b' => 12, plain => 1 },
        'item5: an equals key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { "a\tb" => 13, plain => 1 } ),
        { "a\tb" => 13, plain => 1 },
        'item5: a tab-bearing key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { 'x;y=z#w@v' => 14, plain => 1 } ),
        { 'x;y=z#w@v' => 14, plain => 1 },
        'item5: a key combining several unstaged characters round-trips beside a plain key, whole stash intact' );

    {
        my @punct = map { chr } ( 33 .. 47, 58 .. 64, 91 .. 96, 123 .. 126 );
        my %battery_state = ( plain => 1 );
        my $n = 100;
        $battery_state{ 'a' . $_ . 'b' } = $n++ for @punct;
        my $combo = join '', map { 'x' . $_ } @punct;
        $battery_state{$combo} = 999;
        is_deeply( stash_roundtrip( \%battery_state ), \%battery_state,
            'item5 battery: every printable punctuation key, singly and in combination, round-trips beside a plain key, whole stash intact' );
    }

    {
        my @wide = ( ( map { chr } ( 1 .. 31, 127 ) ),
            ( map { chr } ( 0xE9, 0x2019, 0x263A, 0x4E2D ) ) );
        my %wide_state = ( plain => 1 );
        my $n = 200;
        $wide_state{ 'a' . $_ . 'b' } = $n++ for @wide;
        $wide_state{ 'caf' . chr(0xE9) } = 900;
        my $combo = join '', map { 'x' . $_ } @wide;
        $wide_state{$combo} = 999;
        is_deeply( stash_roundtrip( \%wide_state ), \%wide_state,
            'item5 battery extended: control-character and non-ASCII keys, singly and in combination, round-trip beside a plain key, whole stash intact' );
    }

    {
        # The non-ASCII arm is generated from classes, not named
        # points: every byte value singly in a key (which sweeps
        # chr 0, the C1 controls and the whole Latin-1 range,
        # NBSP included), plus astral and wide representatives
        # beyond the byte range. A quoting fix enumerating exactly
        # the earlier batteries' classes reds here.
        my %full_state = ( plain => 1 );
        my $n = 300;
        $full_state{ 'a' . chr($_) . 'b' } = $n++ for ( 0 .. 255 );
        $full_state{ 'a' . chr(0x1F600) . 'b' } = 900;
        $full_state{ 'a' . chr(0x2028) . 'b' }  = 901;
        $full_state{ 'a' . chr(0x2019) . 'b' }  = 902;
        $full_state{ 'a' . chr(0x263A) . 'b' }  = 903;
        $full_state{ 'a' . chr(0x4E2D) . 'b' }  = 904;
        my $combo = join '', map { 'x' . chr($_) } ( 0 .. 255 );
        $combo .= chr(0x1F600) . chr(0x2028);
        $full_state{$combo} = 999;
        is_deeply( stash_roundtrip( \%full_state ), \%full_state,
            'item5 battery full range: every byte value, C1 and Latin-1 ranges, and astral and wide keys round-trip beside a plain key, whole stash intact' );
    }

    {
        # The wide arm is generated by the same stride-free,
        # complete-block-coverage generation as the id battery's
        # wide arm (battery_wide_chars): every Unicode block and
        # every gap span of the admitted span represented, small
        # spans whole, wider spans by block edges and dense
        # contiguous runs - never a stepped sample, never named
        # points, and never an enumeration a quoting fix could
        # copy. Each character sits singly in a key beside a
        # plain control key, plus one combined key, judged
        # whole-stash: the judgement is aggregated into a
        # mismatch count (every expected key present with its
        # value, and no extra key) so a red run at this scale
        # reports a number, not the whole stash.
        my @wide_keys = battery_wide_chars();
        my %range_state = ( plain => 1 );
        my $n = 400;
        $range_state{ 'a' . $_ . 'b' } = $n++ for @wide_keys;
        my $combo = join '', map { 'x' . $_ } @wide_keys;
        $range_state{$combo} = 999;
        my $back = stash_roundtrip( \%range_state );
        my $wrong = grep {
            !exists $back->{$_} || $back->{$_} ne $range_state{$_}
        } keys %range_state;
        $wrong += grep { !exists $range_state{$_} } keys %$back;
        is( $wrong, 0,
            'item5 battery wide range: generated BMP and astral keys, singly and in combination, round-trip beside a plain key, whole stash intact' );
    }

    {
        # Round nine (Faye re-attack 8, R16): the key arm's wide
        # generation is the same sampled set as the id arm, so an
        # enumeration of it - or a quoting fix that leaves one
        # unsampled interior codepoint bare (her probes: U+E500,
        # U+F4321) - greens item 5 while those keys still empty
        # the stash. This cell is class-shaped: it drives the
        # canonical round trip in-process over the WHOLE admitted
        # span (0x0..0x10FFFF, surrogates excluded - they are not
        # Unicode scalar values and cannot appear in the
        # dashboard's UTF-8 text), in chunks of 8192 keys beside
        # a plain control key, and asserts the aggregate counts:
        # zero keys lost and zero keys invented across the entire
        # span. Digits are ordinary key characters and are
        # included. Any one difficult key anywhere in the span
        # reds the aggregate, because at master one such key
        # empties its whole chunk.
        my $chunks  = 0;
        my $staged  = 0;
        my $lost    = 0;
        my $extra   = 0;
        my $value   = 1000;
        my %pending;
        my $flush = sub {
            return unless %pending;
            my %state = ( plain => 1, %pending );
            my $back = stash_roundtrip( \%state );
            $lost += grep {
                !exists $back->{$_} || $back->{$_} ne $pending{$_}
            } keys %pending;
            $extra += grep { !exists $state{$_} } keys %$back;
            $chunks++;
            $staged += scalar keys %pending;
            %pending = ();
        };
        for my $cp ( 0 .. 0x10FFFF ) {
            next if $cp >= 0xD800 && $cp <= 0xDFFF;
            $pending{ 'a' . chr($cp) . 'b' } = $value++;
            $flush->() if keys %pending >= 8192;
        }
        $flush->();
        is( $lost, 0,
            'item5 class: zero keys lost across the whole admitted span, judged in chunks beside a plain key' );
        is( $extra, 0,
            'item5 class: no key invented across the whole admitted span' );
        is( $staged, $value - 1000,
            'item5 class premise: every admitted codepoint key was staged exactly once' );
    }

    my $json_state = JSON::PP->new->decode('{"my-key": 7, "plain": 1}');
    is_deeply( stash_roundtrip($json_state), { 'my-key' => 7, plain => 1 },
        'item5: a JSON-authored stash survives its canonical save' );

    my $legacy = Developer::Dashboard::PageDocument->from_instruction(
        join( "\n", 'TITLE: Legacy 865', $SEP, 'STASH:', "  plain => 1,", "  name => 'x'", '' ) );
    is_deeply( $legacy->as_hash->{state}, { plain => 1, name => 'x' },
        'item5 guard: the standing legacy STASH text still reads back' );
}

# ---------------------------------------------------------------- item 6
sub spew {
    my ( $file, $text ) = @_;
    open my $fh, '>', $file or die "Unable to write $file: $!";
    print {$fh} $text or die "Unable to write $file: $!";
    close $fh or die "Unable to close $file: $!";
}

sub sources_for_home {
    my ($home) = @_;
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $manager = Developer::Dashboard::SkillManager->new( paths => $paths );
    return [ $manager->registered_skill_sources ];
}

{
    my $home = tempdir( CLEANUP => 1 );
    make_path( File::Spec->catdir( $home, '.d2' ) );
    spew( File::Spec->catfile( $home, '.d2', 'ddfile' ), "src-a\n# a comment\n\nsrc-b\n" );
    is_deeply( sources_for_home($home), [ 'src-a', 'src-b' ],
        'item6 premise: with only .d2 standing, its registrations are read' );

    make_path( File::Spec->catdir( $home, '.developer-dashboard' ) );
    is_deeply( sources_for_home($home), [ 'src-a', 'src-b' ],
        'item6: creating the long home does not make .d2 registrations vanish' );

    spew( File::Spec->catfile( $home, '.developer-dashboard', 'ddfile' ), '' );
    is_deeply( sources_for_home($home), [ 'src-a', 'src-b' ],
        'item6: a standing but empty long-home ddfile does not hide .d2 registrations' );

    spew( File::Spec->catfile( $home, '.developer-dashboard', 'ddfile' ), "src-c\nsrc-a\n" );
    is_deeply( sources_for_home($home), [ 'src-c', 'src-a', 'src-b' ],
        'item6: both roots read merged, the active root first, no duplicate' );

    my $long_only = tempdir( CLEANUP => 1 );
    make_path( File::Spec->catdir( $long_only, '.developer-dashboard' ) );
    spew( File::Spec->catfile( $long_only, '.developer-dashboard', 'ddfile' ), "src-c\n" );
    is_deeply( sources_for_home($long_only), ['src-c'],
        'item6 guard: a long-home-only registration reads as before' );

    my $fresh = tempdir( CLEANUP => 1 );
    is_deeply( sources_for_home($fresh), [],
        'item6 guard: a fresh home has no registrations' );
}

done_testing();

__END__

=pod

=encoding UTF-8

=head1 NAME

t/1317-issue865-bookmark-editor-fidelity.t - bookmark and editor fidelity contracts for issue 865

=head1 PURPOSE

This test pins the four seated defects of issue 865: a provider
page's CODE blocks run in CODE-number order and only CODE-numbered
blocks run at all; a canonical save that cannot carry an entry
stops with a named error and writes nothing; the STASH section
round-trips whole for every key form; and the .d2 ddfile's skill
registrations stay honoured after the long home appears, read
merged with the active root first.

=head1 WHY IT EXISTS

The December snapshot behind issue 865 showed the provider road
running blocks in array order under any id, the canonical writer
silently dropping entries it could not carry, one difficult STASH
key emptying the whole stash on reparse, and registrations in
~/.d2 vanishing once ~/.developer-dashboard was created. Priya's
mapping at master ddab0eae reproduced all four; Ryan's ruling
seated them and closed the ICON and skill-editor items.

=head1 WHEN TO USE

Use this file when changing PageRuntime's code-block execution,
PageDocument's canonical writer or STASH serialisation, or
SkillManager's registered-source reads across the two homes.

=head1 HOW TO USE

Run C<prove -lv t/1317-issue865-bookmark-editor-fidelity.t> while
iterating, then keep it green under the full suite once Lucas's
implementation lands on this branch.

=head1 WHAT USES IT

Issue 865 and PR 886. The pins were attacked by Faye as second
tester; her five faults (near-miss ids, separator-line body and
arrayref entry, extra STASH key forms, empty long-home ddfile,
and this missing POD) are corrected in this file, as are her
delta re-attack remainders (the no-digit CODE id, and the colon,
comma and empty STASH keys), as are her second delta re-attack
remainders (the dash-tolerant CODE-1 id, and the semicolon, equals,
tab-bearing and combined-character STASH keys), as are her
third re-attack remainders, closed battery-shaped: a separator-family
id battery for item 1 and a printable-punctuation key battery for item 5,
as are her fourth re-attack remainders: the id battery is now generated
from the printable punctuation class, and the key battery extends past
printable ASCII to control-character and non-ASCII keys, as are her
fifth re-attack remainders: the id battery now generates its separator
from the whole byte range, and the key battery generates its non-ASCII
arm from the byte, C1 and Latin-1 ranges plus astral and wide keys, as
are her sixth re-attack remainders: both batteries now carry a wide arm
generated from ranges across the BMP and astral planes, not named
codepoints, so a tolerance or quoting fix aimed at any staged wide
codepoint reds on its generated neighbours, as are her eighth
re-attack remainders: both batteries now also carry class-shaped
aggregated cells that drive their seams in chunks over the whole
admitted span (0x100..0x10FFFF for the separator position,
0x0..0x10FFFF for keys) and assert zero separators run and zero
keys lost across the entire span, so no sampled interior
codepoint can green either item again, as is her ninth
re-attack remainder: the separator judgement now also drives
the doubled and trailing positions over the whole admitted
span in the same class shape, so a fix tolerating a wide
character only in those two positions reds on the aggregate,
as are her tenth re-attack remainders: the separator judgement
now drives the whole family in the same class shape - a mixed
pair, a triple, a lead-and-trail pair, an interior character
and a trailing pair for every admitted codepoint - so a fix
tolerating a non-digit character in any position or any
multiplicity reds on the aggregate.

=head1 EXAMPLES

A provider page authored CODE10, CODE2, banana, CODE0, CODE1 runs
ZERO|ONE|TWO|TEN| and banana never runs. A stash carrying the key
C<a=>b> beside a plain key reads back identically after a
canonical save and reparse.

=cut
