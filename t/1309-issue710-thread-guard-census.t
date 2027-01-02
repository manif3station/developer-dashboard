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
# Three strengthenings from CodeRabbit's review of PR 888, each
# staged as a live hole before it was closed (Sana's premise
# judgement, 2 Jan 2027):
#   - classification evaluates trigger VALUES as GoRoutine.pm
#     does: a defined-key (after/every/readable/writable/pid)
#     carrying literal undef is no trigger, and a lone repeat
#     with a false literal is no trigger; after => 0 stays
#     triggered, because the product reads definedness there;
#   - whole-file skip detection recognises parenthesised plan
#     calls - plan( skip_all => ... ) and plan skip_all(...) -
#     not only the whitespace form;
#   - the census also EXECUTES: on a threadless perl each of the
#     six files is run and its TAP compared with the citations,
#     so a guard widened only in its condition (counts and
#     citations unchanged) reds on the executed skip set.
# Two more strengthenings, from Gitar review of the same PR,
# each staged as a live hole before it was closed (Sana
# premise judgement, 2 Jan 2027):
#   - citation counts accumulate per skip reason, so two skip
#     statements sharing one reason text sum in the comparison
#     instead of the second overwriting the first;
#   - the executed census judges the child termination - exit
#     status and signal, per file - so a child that dies after
#     printing its expected TAP reds; t/1011 expected exit is
#     its pre-existing section 4d death, 255, not 0.

my $THREADLESS_710 = !$Config::Config{useithreads};

my %EXPECTED_SKIP_TOTALS = (
    '248-dashboard-goroutine-exports.t'  => 2,
    '1020-goroutine-wait-composition.t'  => 4,
    '254-goroutine-sad-paths.t'          => 5,
    '238-goroutine-routine-controls.t'   => 4,
    '1007-goroutine-m3.t'                => 6,
    '1011-m7-tail.t'                     => 2,
);

# Threadless TAP totals per file (test lines emitted, skips
# included): the threaded baseline counts of the census record,
# which the narrowed files reproduce exactly on the threadless
# leg (t/1011 emits its 253 and then meets its pre-existing
# section 4d death, on master and at the head alike).
my %EXPECTED_TAP_TOTALS = (
    '248-dashboard-goroutine-exports.t' => 40,
    '1020-goroutine-wait-composition.t' => 8,
    '254-goroutine-sad-paths.t'         => 11,
    '238-goroutine-routine-controls.t'  => 75,
    '1007-goroutine-m3.t'               => 129,
    '1011-m7-tail.t'                    => 253,
);

# Child termination the executed census requires per file: the
# five completable files exit 0; t/1011 exits 255 at its
# pre-existing section 4d death (state-file cleanup not
# confirmed), the same death shape on master and at the head.
# Judging the status is what stops a child that dies after
# printing its expected TAP from passing the census (Gitar,
# PR 888).
my %EXPECTED_CHILD_EXIT = (
    '248-dashboard-goroutine-exports.t'  => 0,
    '1020-goroutine-wait-composition.t'  => 0,
    '254-goroutine-sad-paths.t'          => 0,
    '238-goroutine-routine-controls.t'   => 0,
    '1007-goroutine-m3.t'                => 0,
    '1011-m7-tail.t'                     => 255,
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

# The executed census (CodeRabbit PR 888, point 1): the static
# cells above judge the six files' text - citations, counts and
# classification. They cannot see a guard widened only in its
# condition: staged on t/1020, a skip condition widened to a
# timer shape left every static cell green while the threadless
# run skipped 6 tests against the census 4 and a timer shape
# never judged. So on a threadless perl each file is executed
# and its TAP must show exactly the cited skips - same reasons,
# same counts - no not-ok, and the baseline total of test lines.
SKIP: {
    skip 'executed threadless census cells judge only on a threadless perl',
        scalar keys %EXPECTED_SKIP_TOTALS
        if !$THREADLESS_710;
    for my $file ( sort keys %EXPECTED_SKIP_TOTALS ) {
        my $path = File::Spec->catfile( $Bin, $file );
        open my $fh, '<', $path or die "cannot read $path: $!";
        my @lines = <$fh>;
        close $fh or die "cannot close $path: $!";
        chomp @lines;
        my ( undef, undef, $by_reason ) = _skip_citations( \@lines );
        is_deeply(
            _executed_census($file),
            {   total   => $EXPECTED_TAP_TOTALS{$file},
                not_ok  => 0,
                skipped => $by_reason,
                exit    => $EXPECTED_CHILD_EXIT{$file},
                signal  => 0,
            },
            "$file: executed threadless skips are exactly the census citations and every other cell executes",
        );
    }
}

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
        next if $lines->[$i] !~ /^\s*plan\s*\(?\s*skip_all\b/;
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
    return undef if $stmt !~ /plan\s*\(?\s*skip_all\b/s;
    my $rest = substr( $stmt, $+[0] );
    $rest =~ s/\A[\s(]*(?:=>)?\s*//s;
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
        next if _go_options_triggered($options);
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

# _go_options_triggered($options_text)
# Mirrors GoRoutine::go's own classification (one verdict, read
# once in the product): a call is triggered when its repeat value
# is true, or when any of after/every/readable/writable/pid is
# DEFINED. Key presence alone is not the product's rule - an
# after => undef or a lone repeat => 0 is a plain call there and
# dies loud on a threadless perl (CodeRabbit PR 888, point 3;
# staged live before this fix: both shapes stood uncited in
# t/248 with the pin fully green). Literal values are judged as
# written; a non-literal value (a variable, a call) is taken at
# face value as a defined, true value, which is how every real
# site in the six files uses it (readable => $fh, after => 0 -
# zero is defined, so a timer at zero is triggered, exactly as
# the product reads it).
sub _go_options_triggered {
    my ($options) = @_;
    return 0 if !defined $options;
    while ( $options =~ /\b(after|every|readable|writable|pid|repeat)\s*=>\s*(undef|[-+0-9.eE]+|'[^']*'|"[^"]*"|\$[A-Za-z_]\w*|[A-Za-z_]\w*)/g )
    {
        my ( $key, $value ) = ( $1, $2 );
        if ( $key eq 'repeat' ) {
            return 1 if _trigger_value_true($value);
        }
        else {
            return 1 if $value ne 'undef';
        }
    }
    return 0;
}

# _trigger_value_true($value_token)
# A literal false value (undef, 0, '', "") is no trigger; any
# other literal is true, and a non-literal token is taken at
# face value as true.
sub _trigger_value_true {
    my ($value) = @_;
    return 0 if $value eq 'undef';
    return 0 if $value eq q{''} || $value eq q{""};
    return 0 if $value =~ /\A[-+]?0+(?:\.0+)?(?:[eE][-+]?\d+)?\z/;
    return 1;
}

# _skip_citations($lines)
# Returns (arrayref of cited plain go line numbers, total skipped
# test count, hashref of full skip reason => summed skip count)
# for one file's issue 710 narrowed skips.
sub _skip_citations {
    my ($lines) = @_;
    my @cited;
    my $total = 0;
    my %by_reason;
    for my $line ( @{$lines} ) {
        next if $line !~ /skip\s+'(plain go\(\) perl_clone ground \(issue 710\):[^']* - plain go at lines? [0-9]+(?: and [0-9]+)?)',\s*(\d+)/;
        my ( $reason, $count ) = ( $1, $2 );
        $reason =~ /plain go at lines? ([0-9]+(?: and [0-9]+)?)/;
        push @cited, split / and /, $1;
        $total += $count;
        $by_reason{$reason} += $count;
    }
    return ( \@cited, $total, \%by_reason );
}

# _executed_census($file)
# Runs one of the six files under this same (threadless) perl
# and reads its TAP: the total of test lines, the not-ok count,
# and the executed issue 710 skips grouped by full reason, plus
# the child exit status and signal taken from the close. The
# child inherits a PERL5LIB that names this tree's blib and lib
# whether or not the pin itself was started under prove -b.
sub _executed_census {
    my ($file) = @_;
    my $root = File::Spec->catdir( $Bin, '..' );
    my @inc  = (
        File::Spec->catdir( $root, 'blib', 'lib' ),
        File::Spec->catdir( $root, 'blib', 'arch' ),
        File::Spec->catdir( $root, 'lib' ),
    );
    local $ENV{PERL5LIB} = join ':',
        ( grep { -d $_ } @inc ),
        ( defined $ENV{PERL5LIB} ? $ENV{PERL5LIB} : () );
    my $path = File::Spec->catfile( $Bin, $file );
    open my $fh, '-|', $^X, $path or die "cannot run $path: $!";
    my ( $total, $not_ok ) = ( 0, 0 );
    my %skipped;
    while ( my $line = <$fh> ) {
        if ( $line =~ /^not ok\b/ ) { $total++; $not_ok++; next }
        next if $line !~ /^ok\b/;
        $total++;
        next if $line !~ /#\s*skip\s+(plain go\(\) perl_clone ground \(issue 710\):.*)\s*$/;
        $skipped{$1}++;
    }
    close $fh;
    my $status = $?;
    return {
        total   => $total,
        not_ok  => $not_ok,
        skipped => \%skipped,
        exit    => $status >> 8,
        signal  => $status & 127,
    };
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
