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
#   - no whole-file ithreads skip_all stands in any of the six;
#   - every plain go() call site in the six is named by exactly one
#     narrowed skip citation, and every citation names a line that
#     really is a plain go() call site (a call whose options carry
#     no after/every/readable/writable/pid/repeat trigger);
#   - the per-file threadless skip totals match the census record
#     (records: 710 census, Req 2), so a widened or narrowed skip
#     count reds here instead of drifting silently.
# The scanner classifies a go() statement by its own window (the
# statement's lines, brace-balanced), never by the file's prose.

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

    unlike(
        join( "\n", @lines ),
        qr/plan\s+skip_all\s*=>\s*'this perl is built without interpreter threads'/,
        "$file: no whole-file ithreads skip_all remains",
    );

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

# _plain_go_sites($lines)
# Returns the 1-based line numbers of the plain go() call sites in
# one file's code lines: statements starting a go() whose window
# carries no trigger option. A statement whose options argument is
# a non-hash scalar (the go() validation shape) dies before
# classification on every perl and is counted as an exclusion
# instead - it is not engine ground.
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
        next if $text =~ /(?:after|every|readable|writable|pid|repeat)\s*=>/;
        if ( $text =~ /,\s*['"]/ && $line =~ /eval\s*\{/ ) {
            $validation_exclusions++;
            next;
        }
        push @sites, $i + 1;
    }
    return @sites;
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

t/1293-issue710-thread-guard-census.t - census pin for the narrowed ithreads guards of issue 710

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

  prove -b -lv t/1293-issue710-thread-guard-census.t

The pin reads the six files as text and classifies each go()
statement by its own window, so it needs no engine run for the
census cells. Its two premise cells judge only on a threadless
perl and skip, named, everywhere else.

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
