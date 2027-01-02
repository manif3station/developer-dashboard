#!/usr/bin/env perl

use strict;
use warnings;

use Config ();
use File::Spec;
use FindBin qw($Bin);
use Test::More;

use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Developer::Dashboard::GoRoutine qw(go wait_all);

# Issue 710 census pin. The six files below once skipped whole-file
# on any perl built without interpreter threads. The narrowing that
# replaced those guards is only honest while three things stay true
# together, and this pin is what keeps them true:
#   - no whole-file ithreads skip_all stands in any of the six,
#     judged on the skip's semantics: any plan skip_all whose
#     reason names ithreads or interpreter threads, in any quoting
#     or wording, counts - not one exact original string;
#   - every plain go() call site in the six is named by exactly one
#     narrowed skip citation, and every citation names a line that
#     really is a plain go() call site (a call whose options carry
#     no after/every/readable/writable/pid/repeat trigger);
#   - the per-file threadless skip totals match the census record
#     (records: 710 census, Req 2), so a widened or narrowed skip
#     count reds here instead of drifting silently.
# The scanner classifies a go() call by the call itself: a call is
# triggered only when a trigger option stands in the call's own
# options, the argument text after the routine body closes. Words
# inside the routine body - a body hash carrying 'after =>', say -
# are body content, not options, and never classify the call
# (Marta's cross-pair attack on 87d14298, decided fault). Where
# the body cannot be closed inside the statement window (a brace
# inside a string or comment ends the window early) the call is
# counted plain, so the pin reds on it rather than passing in
# silence - fail-closed, as before.

my $THREADLESS_710 = !$Config::Config{useithreads};

my %EXPECTED_SKIP_TOTALS = (
    '248-dashboard-goroutine-exports.t'  => 2,
    '1020-goroutine-wait-composition.t'  => 4,
    '254-goroutine-sad-paths.t'          => 5,
    '238-goroutine-routine-controls.t'   => 4,
    '1007-goroutine-m3.t'                => 6,
    '1011-m7-tail.t'                     => 2,
);

my $validation_exclusions = 0;

for my $file ( sort keys %EXPECTED_SKIP_TOTALS ) {
    my $path = File::Spec->catfile( $Bin, $file );
    open my $fh, '<', $path or die "cannot read $path: $!";
    my @lines = <$fh>;
    close $fh or die "cannot close $path: $!";
    chomp @lines;
    # Code part only: POD after __END__ quotes go() examples that
    # are not cells (t/254 line 264, t/248 line 122).
    my $end = scalar @lines;
    for my $i ( 0 .. $#lines ) {
        if ( $lines[$i] eq '__END__' ) { $end = $i; last; }
    }
    @lines = @lines[ 0 .. $end - 1 ];

    is( _whole_file_thread_skips( \@lines ), 0,
        "$file: no whole-file ithreads skip_all remains" );

    my @plain_sites = _plain_go_sites( \@lines );
    my ( $cited, $skip_total ) = _skip_citations( \@lines );
    is_deeply(
        [ sort { $a <=> $b } @{$cited} ],
        [ sort { $a <=> $b } @plain_sites ],
        "$file: every plain go() line is cited by a narrowed skip and every citation names one",
    );
    is( $skip_total, $EXPECTED_SKIP_TOTALS{$file},
        "$file: threadless skip total matches the issue 710 census" );
}

is( $validation_exclusions, 1,
    'exactly one go() validation shape is excluded from the plain census (t/1007 non-hash options die before classification)' );

# The classification premise, judged on the threadless leg itself:
# a plain go() dies loud with the interpreter-threads message, and
# a triggered routine runs. On a threaded perl both cells skip -
# the premise is the deciding leg's evidence, never a local pass.
SKIP: {
    skip 'plain go() perl_clone premise cells judge only on a threadless perl', 2
        if !$THREADLESS_710;
    my $died = eval { go sub { 1 }; 1 } ? '' : $@;
    like( $died, qr/built without interpreter threads/,
        'premise: plain go() dies loud on a threadless perl' );
    my $ran = 0;
    go sub { $ran = 1 }, { after => 0.05 };
    wait_all();
    is( $ran, 1, 'premise: a triggered after routine runs on a threadless perl' );
}

done_testing();

# _whole_file_thread_skips($lines)
# Counts whole-file plan skip_all statements in one file whose
# reason names ithreads or interpreter threads, in any quoting
# ('...', "...", q(...), qq(...) and their paired-delimiter
# forms) and any wording. The match is on the skip's semantics,
# not on one exact string: a double-quoted or reworded
# reintroduction reds the cell exactly as the original wording
# does (Marta's attack on 87d14298, secondary fault). A plan
# skip_all whose reason names another ground entirely - the
# timeout-binary skip in t/1020 - is not counted.
sub _whole_file_thread_skips {
    my ($lines) = @_;
    my $count = 0;
    for my $i ( 0 .. $#{$lines} ) {
        next if $lines->[$i] !~ /^\s*plan\s+skip_all\b/;
        # The statement: this line and its continuations, up to
        # the line carrying the terminating semicolon (the
        # original guard's reason and its if-condition stand on
        # two lines).
        my $stmt = '';
        for my $j ( $i .. $#{$lines} ) {
            $stmt .= $lines->[$j] . "\n";
            last if $lines->[$j] =~ /;/;
            last if $j >= $i + 3;
        }
        my $reason = _skip_all_reason($stmt);
        next if !defined $reason;
        $count++ if $reason =~ /ithreads|interpreter\s+threads/i;
    }
    return $count;
}

# _skip_all_reason($statement_text)
# Extracts the reason string of a plan skip_all statement - the
# first quoted string after the => - across the quoting forms:
# '...', "...", and q/qq with a paired or repeated delimiter.
# Returns undef when the reason is not a plain quoted string.
sub _skip_all_reason {
    my ($stmt) = @_;
    return undef if $stmt !~ /plan\s+skip_all\s*=>\s*/s;
    my $rest = substr( $stmt, $+[0] );
    return $1 if $rest =~ /\A'([^']*)'/s;
    return $1 if $rest =~ /\A"([^"]*)"/s;
    if ( $rest =~ /\Aqq?\s*(.)/s ) {
        my $open = $1;
        my %close = ( '(' => ')', '[' => ']', '{' => '}', '<' => '>' );
        my $close = $close{$open} // $open;
        return $1 if $rest =~ /\Aqq?\s*\Q$open\E(.*?)\Q$close\E/s;
    }
    return undef;
}

# _plain_go_sites($lines)
# Returns the 1-based line numbers of the plain go() call sites in
# one file's code lines: statements starting a go() whose own
# options carry no trigger. The options of a go() call are the
# argument text after the routine body closes (go sub { ... },
# { after => ... }); trigger words inside the body are body
# content and never classify the call. A statement whose options
# argument is a non-hash scalar (the go() validation shape) dies
# before classification on every perl and is counted as an
# exclusion instead - it is not engine ground. A statement whose
# body cannot be closed inside its window (a brace inside a
# string or comment ends the window early) is counted plain, so
# the pin reds on it instead of letting it pass unjudged.
sub _plain_go_sites {
    my ($lines) = @_;
    my @sites;
    for my $i ( 0 .. $#{$lines} ) {
        my $line = $lines->[$i];
        my $candidate =
             $line =~ /\bgo\s+sub\s*\{/
          || $line =~ /\bgo\(\s*sub\s*\{/
          || $line =~ /\bgo\(\s*$/
          || $line =~ /^\s*go\s+[a-z_]\w*\(\)\s*;/;
        next if !$candidate;
        # The window: from the go line until the statement's braces
        # balance and a semicolon has been seen.
        my $text  = '';
        my $depth = 0;
        my $j     = $i;
        while ( $j < @{$lines} ) {
            my $l = $lines->[$j];
            $text .= "$l\n";
            my $opens  = () = $l =~ /\{/g;
            my $closes = () = $l =~ /\}/g;
            $depth += $opens - $closes;
            $j++;
            last if $depth <= 0 && $text =~ /;/;
        }
        my $options = _go_options_text($text);
        next if defined $options
          && $options =~ /(?:after|every|readable|writable|pid|repeat)\s*=>/;
        if ( defined $options && $options =~ /,\s*['"]/ && $line =~ /eval\s*\{/ ) {
            $validation_exclusions++;
            next;
        }
        push @sites, $i + 1;
    }
    return @sites;
}

# _go_options_text($statement_text)
# Returns the argument text of a go() statement that follows the
# routine body - the text the call's options stand in - or undef
# when the statement carries no routine body (the named-call
# shorthand) or the body never closes inside the statement. The
# body is the first sub { ... } after the go keyword; its end is
# found by the same naive brace counting the window uses, so a
# brace inside a string or comment can end it early exactly as it
# ends the window - and the caller counts such a call plain.
sub _go_options_text {
    my ($text) = @_;
    return undef if $text !~ /\bgo\b/s;
    my $rest = substr( $text, $+[0] );
    return undef if $rest !~ /sub\s*\{/s;
    my $body = substr( $rest, $-[0] );
    my $depth = 0;
    for my $k ( 0 .. length($body) - 1 ) {
        my $ch = substr( $body, $k, 1 );
        if ( $ch eq '{' ) { $depth++ }
        elsif ( $ch eq '}' ) {
            $depth--;
            return substr( $body, $k + 1 ) if $depth == 0;
        }
    }
    return undef;
}

# _skip_citations($lines)
# Returns (arrayref of cited plain go line numbers, total skipped
# test count) for one file's issue 710 narrowed skips.
sub _skip_citations {
    my ($lines) = @_;
    my @cited;
    my $total = 0;
    for my $line ( @{$lines} ) {
        next if $line !~ /skip\s+'plain go\(\) perl_clone ground \(issue 710\):[^']* - plain go at lines? ([0-9]+(?: and [0-9]+)?)',\s*(\d+)/;
        my ( $where, $count ) = ( $1, $2 );
        push @cited, split / and /, $where;
        $total += $count;
    }
    return ( \@cited, $total );
}

__END__

=head1 NAME

t/1309-issue710-thread-guard-census.t - census pin for the narrowed ithreads guards of issue 710

=head1 PURPOSE

Pins the shape of the issue 710 guard narrowing across the six
files that once skipped whole-file on a perl built without
interpreter threads: no whole-file skip remains, every plain
go() call site is named by exactly one narrowed skip citation,
every citation names a line that really is a plain go() site,
and the per-file threadless skip totals match the census.

=head1 WHY IT EXISTS

A narrowed guard can drift in silence: a new plain go() cell
added without a skip dies on the threadless leg, a skip widened
by a count hides cells that should judge, and a citation left
pointing at a moved line names the wrong ground. Each drift
would only surface on the threadless Mac leg, the leg with the
least local iteration. This pin turns all three drifts into a
red on every leg, threaded ones included.

=head1 WHEN TO USE

Run this test whenever any of t/248, t/1020, t/254, t/238,
t/1007 or t/1011 changes a go() call or a threadless skip, and
whenever the GoRoutine plain/triggered classification changes.

=head1 HOW TO USE

From the repository root of a built checkout, run:

  prove -b -lv t/1309-issue710-thread-guard-census.t

The pin reads the six files as text and classifies each go()
call by the call's own options - the argument text after the
routine body closes - so it needs no engine run for the census
cells. Its two premise cells judge only on a threadless perl
and skip, named, everywhere else.

=head1 WHAT USES IT

The issue 710 TDD branch and the D2 workflow's hostile read use
this file as the anti-vacuity pin for the guard narrowing: the
second tester and the original tester's hostile read re-run it
against any re-widened or drifted guard.

=head1 EXAMPLES

Example 1: a new plain go() cell lands in t/1007 without a
narrowed skip. The cited set no longer equals the plain-site
set for t/1007, and this pin fails on that file by name.

Example 2: a skip count in t/254 is widened from 3 to 4. The
file's threadless skip total no longer matches the census
total of 5, and this pin fails on that file by name.

=cut
