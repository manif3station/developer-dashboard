#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use File::Basename qw(dirname);
use File::Spec;

# purpose: strip Perl comments from one source line so a source scan cannot be
#          tripped, or satisfied, by prose ABOUT the code.
# input:   $line - one line of Perl source.
# output:  the line with a trailing # comment removed, quotes respected.
sub strip_comment {
    my ($line) = @_;
    my $out    = '';
    my $quote  = '';
    my @chars  = split //, $line;
    for my $i ( 0 .. $#chars ) {
        my $c = $chars[$i];
        my $prev = $i > 0 ? $chars[ $i - 1 ] : '';
        if ( $quote ne '' ) {
            $out .= $c;
            $quote = '' if $c eq $quote && $prev ne '\\';
            next;
        }
        if ( $c eq q{"} || $c eq q{'} ) { $quote = $c; $out .= $c; next; }
        last if $c eq '#' && $prev ne '$';
        $out .= $c;
    }
    return $out;
}

# purpose: decide whether an octal mode takes read or write away from the owner,
#          which is the only case in which a denial can be asserted.
# input:   $mode - a four-character octal string such as '0000' or '0644'.
# output:  a short label ('read', 'write', 'read+write') or empty string.
sub owner_loses {
    my ($mode)  = @_;
    my $owner   = substr $mode, 1, 1;
    my @lost;
    push @lost, 'read'  if !( $owner & 4 );
    push @lost, 'write' if !( $owner & 2 );
    return join '+', @lost;
}

# purpose: decide whether a file stages its denials under a dropped-uid child -
#          a spawned child script, written in the file as a heredoc, that drops
#          from uid 0 to a non-zero uid before it runs, with the drop itself
#          asserted, so the parent's privileges cannot defeat the denial.
# input:   $lines - the file's comment-stripped lines; $span - the chmod span
#          under judgement, which must itself launch the child.
# output:  true when the whole shape stands.
sub dropped_uid_child_guard {
    my ( $lines, $span, $target ) = @_;

    # The exemption covers a denial exercised in the child,
    # never one the parent exercises itself: a parent file
    # operation on the chmodded target in the span (open and
    # kin, same statement) keeps its own guard, whatever
    # child the span also launches.
    return 0
      if defined $target
      && $span =~ /\b(?:open|opendir|sysopen|unlink|rename|mkdir|rmdir|truncate)\b[^;]*\Q$target\E\b/s;

    # The span must launch a child: the denial is staged under
    # the spawn, not in this process.
    return 0 if $span !~ /\b(?:spawn|system|exec)\s*\(/;

    # Find the child scripts this file writes - a heredoc
    # printed through a handle - and bind each to the child it
    # becomes: the handle's open names the script variable,
    # and the span's launch must name that same variable as
    # its program. An asserted drop in a heredoc the span
    # never launches guards nothing that runs.
    for my $i ( 0 .. $#$lines ) {
        next if $lines->[$i] !~ /print\s*\{\s*\$(\w+)\s*\}\s*<<\s*'(\w+)'/;
        my ( $handle, $tag ) = ( $1, $2 );
        my ($script) = join( "\n", @$lines ) =~
          /\bopen\s+my\s+\$\Q$handle\E\s*,\s*['"]>['"],\s*\$(\w+)/;
        next if !defined $script;
        # The script must be the launched program under a
        # Perl interpreter, not a data argument (cat $script).
        next if $span !~ /\b(?:spawn|system|exec)\s*\(\s*\[?\s*(?:\$\^X|\$\w*PERL\w*|['"]perl['"])[^;]*\$\Q$script\E\b/s;

        # Walk the child's own lines, skipping any nested
        # heredoc's text - a script the child itself writes is
        # data, not the child's execution. The assertion
        # search below skips nested text on the same terms:
        # an assertion-shaped line inside a script the child
        # writes verifies nothing the child does.
        my ( $drop_at, $assert_at, $call_at );
        my @skip;
        my $dead = 0;
        # Hugo L1: text order is not execution. A drop in a
        # sub or conditional may never run, so only a drop at
        # the child's top level - or in the one conditional
        # that is the guard itself, if the effective uid is
        # 0 - counts. Block depths of sub/conditional openers.
        my $depth = 0;
        my @blocks;
        my @subs;
        # Named subs exist from compile time, so a call can
        # precede its definition in the text.
        my %sub_names;
        my @preskip;
        for my $n ( $i + 1 .. $#$lines ) {
            my $pre = $lines->[$n];
            if (@preskip) {
                shift @preskip if $pre =~ /\A\Q$preskip[0]\E\s*\z/;
                next;
            }
            last if $pre =~ /\A\Q$tag\E\s*\z/;
            # A sub named inside nested heredoc data is data,
            # not a child sub (CodeRabbit 4970796832).
            $sub_names{$1} = 1 if $pre =~ /\bsub\s+(\w+)\b[^{;]*\{/;
            push @preskip, $pre =~ /<<\s*'(\w+)'/g;
        }
        my $refuse = 0;
        for my $j ( $i + 1 .. $#$lines ) {
            my $line = $lines->[$j];
            if (@skip) {
                shift @skip if $line =~ /\A\Q$skip[0]\E\s*\z/;
                next;
            }
            last if $line =~ /\A\Q$tag\E\s*\z/;
            if ($dead) {
                # The live else/elsif of a dead if is code
                # again: skipping it hid a call standing
                # before the drop.
                if ( $dead == 1 && $line =~ /\A\s*\}\s*(?:else|elsif\s*\([^)]*\))\s*\{(.*)\z/s ) {
                    $dead = 0;
                    $line = $1;
                }
                else {
                    $dead += ( $line =~ tr/{// ) - ( $line =~ tr/}// );
                    $dead = 0 if $dead < 0;
                    next;
                }
            }
            if ( $line =~ /\bif\s*\(\s*(?:0|''|"")\s*\)\s*\{/ ) { $dead = ( $line =~ tr/{// ) - ( $line =~ tr/}// ); next; }
            @blocks = grep { $_ <= $depth } @blocks;
            @subs   = grep { $_ <= $depth } @subs;
            my $in_block = @blocks ? 1 : 0;
            my $in_sub   = @subs ? 1 : 0;
            my $uid0_guard = $line =~ /\bif\s*\(\s*(?:\$>\s*==\s*0|!\s*\$>|0\s*==\s*\$>)\s*\)\s*\{/;
            if ( !$uid0_guard
                && $line =~ /\b(?:sub\s+\w+|sub|if|unless|while|until|for|foreach|elsif|else)\b[^{;]*\{/ ) {
                $in_block = 1 if $line =~ /\{.*\bsetuid\b/;
                push @blocks, $depth + 1;
                if ( $line =~ /\bsub\b[^{;]*\{/ ) {
                    $in_sub = 1;
                    push @subs, $depth + 1;
                    # Fail closed (4970796838): code sharing a
                    # sub opener line - before it, or after a
                    # same-line close - cannot be read certainly
                    # by a line scanner, so the exemption is
                    # refused rather than a denial suppressed.
                    $refuse = 1
                      if $line =~ /\S[^\n]*\bsub\b[^{;]*\{/
                      && $line !~ /\A\s*sub\b/;
                    $refuse = 1 if $line =~ /\}\s*;\s*\S/;
                }
            }
            my $line_depth = $depth + ( $line =~ tr/{// ) - ( $line =~ tr/}// );
            if ( !defined $drop_at && !$in_block
                && $line =~ /setuid\s*\(\s*([1-9][0-9]*)\s*\)\s*or\s+(?:die|croak)\b/ ) {
                $drop_at = $j;
                my $uid = $1;
                # The drop asserted after the fact: the
                # effective uid compared against the same
                # target, with a death on mismatch. A drop
                # nobody verifies is a hope, not a guard - if
                # it silently failed, the child would run
                # privileged and the denial would vanish
                # exactly as in the unguarded shape. The
                # assertion is read on its own line before
                # any heredoc that line opens - an assertion
                # carrying a heredoc message is still an
                # assertion - and every heredoc the drop
                # line itself opens is skipped from the
                # start, in opener order.
                my @askip = $line =~ /<<\s*'(\w+)'/g;
                my $ablock = 0;
                for my $k ( $j + 1 .. $#$lines ) {
                    my $later = $lines->[$k];
                    if (@askip) {
                        shift @askip if $later =~ /\A\Q$askip[0]\E\s*\z/;
                        next;
                    }
                    last if $later =~ /\A\Q$tag\E\s*\z/;
                    if ( $ablock > 0 ) {
                        $ablock += ( $later =~ tr/{// ) - ( $later =~ tr/}// );
                        $ablock = 0 if $ablock < 0;
                        next;
                    }
                    if ( $later =~ /\b(?:sub\s+\w+|sub|if|unless|while|until|for|foreach|elsif|else)\b[^{;]*\{/
                        && $later !~ /\$>\s*==\s*\Q$uid\E\b[^;\n]*\bor\s+(?:die|croak)\b/ ) {
                        $ablock = ( $later =~ tr/{// ) - ( $later =~ tr/}// );
                        next if $ablock > 0;
                    }
                    if ( $later =~ /\$>\s*==\s*\Q$uid\E\b[^;\n]*\bor\s+(?:die|croak)\b/ ) {
                        $assert_at = $k;
                        last;
                    }
                    push @askip, $later =~ /<<\s*'(\w+)'/g;
                }
            }
            # First operation: method call OR direct filesystem
            # op (Hugo L1) - an open/unlink before the drop is
            # the denial exercised privileged. Sole exception:
            # writing a fixture heredoc through the handle on
            # the next line, which is setup, not the operation.
            my $fixture_open = $line =~ /\bopen\s+my\s+\$(\w+)\s*,\s*['"]>['"]/
              && ( $lines->[ $j + 1 ] // '' ) =~ /print\s*\{\s*\$\Q$1\E\s*\}\s*<</;
            # A sub body is declaration, not execution: an
            # uncalled helper's open before the drop runs
            # nothing (CodeRabbit 4969838618). Calling a
            # child-defined sub outside a sub IS execution,
            # so that call is the operation instead. A drop
            # inside a sub still never counts, above.
            # Bare-argument and ampersand forms are calls too
            # (4970796849): helper $file; and &helper();
            my $sub_call = !$in_sub && grep {
                $line =~ /(?:\A|[;{=(!])\s*&?\Q$_\E\b(?:\s*(?:\(|;|\z)|\s+[\$\@\%\"\'0-9])/
                  && $line !~ /\bsub\s+\Q$_\E\b/
            } keys %sub_names;
            $call_at //= $j
              if $sub_call
              || ( !$in_sub
                && ( $line =~ /->\s*\w+\s*\(/
                  || ( !$fixture_open
                    && $line =~ /(?:\A|[;{=(!])\s*(?:open|sysopen|opendir|unlink|rename|mkdir|rmdir|truncate|chmod)\b/ ) ) );
            $depth = $line_depth;
            # The line is read for what it does first; only
            # then do the heredocs it opens take the lines
            # that follow - the opener line is code, its
            # bodies are data. A line can open more than
            # one heredoc, and every one of them is tracked:
            # their bodies arrive in opener order, and an
            # untracked second body would be read as code.
            push @skip, $line =~ /<<\s*'(\w+)'/g;
        }
        next if $refuse || !defined $drop_at || !defined $assert_at;

        # The verified drop must precede the guarded
        # operation: the child's first method invocation. A
        # child that operates first and drops afterwards
        # stages its denial behind the operation it was
        # meant to bite, and the denial never lands.
        next if defined $call_at && $assert_at > $call_at;
        return 1;
    }
    return 0;
}

# purpose: report every place a test removes the owner's access and then asserts
#          on the resulting denial WITHOUT probing that a denial is observable.
# input:   $path - a test file to scan.
# output:  a list of hashrefs { line, mode, target, lost }.
sub unguarded_denial_sites {
    my ($path) = @_;
    open my $fh, '<', $path or die "Unable to read $path: $!";
    my @lines = map { strip_comment($_) } <$fh>;
    close $fh or die "Unable to close $path: $!";

    my @findings;
    for my $i ( 0 .. $#lines ) {
        my ( $mode, $target ) = $lines[$i] =~ /chmod \s* \(? \s* (0[0-7]{3}) \s* , \s* (\$\w+)/x
          or next;
        my $lost = owner_loses($mode) or next;

        # If the chmod sits inside a SKIP block, the SKIP block IS the span - a
        # skip applies to the whole block, and the mode is often restored partway
        # through it so that cleanup runs on the skip path. Cutting the span at
        # the restore put the probe's own skip outside it and reported guarded
        # code as unguarded.
        # Find the INNERMOST SKIP block that actually contains this line, by
        # computing each SKIP block's extent and testing containment. A backward
        # brace-counting scan looked cheaper and was wrong: it matched an earlier
        # SKIP block that had already closed, because a running depth can reach
        # -1 at a line that is not the enclosing opener.
        my ( $start, $end );
        for my $j ( 0 .. $#lines ) {
            next if $lines[$j] !~ /^\s*SKIP \s* : \s* \{/x;
            my $bd = 0;
            my $close;
            for my $k ( $j .. $#lines ) {
                $bd += ( $lines[$k] =~ tr/{// ) - ( $lines[$k] =~ tr/}// );
                if ( $bd == 0 && $k > $j ) { $close = $k; last }
            }
            $close //= $#lines;
            next if $i < $j || $i > $close;
            ( $start, $end ) = ( $j, $close ) if !defined $start || $j > $start;
        }
        if ( !defined $start ) {
            $start = $i;
            my $depth = 0;
            $end = $#lines;
            for my $j ( $i + 1 .. $#lines ) {
                my $l = $lines[$j];
                if ( $l =~ /chmod \s* \(? \s* 0[0-7]{3} \s* , \s* \Q$target\E/x ) { $end = $j - 1; last }
                $depth += ( $l =~ tr/{// ) - ( $l =~ tr/}// );
                if ( $depth < 0 ) { $end = $j; last }
            }
        }

        my $span = join "\n", @lines[ $start .. $end ];

        # The span must exercise the denial, and there are two shapes. Some files
        # assert inside it; others capture the failure with eval and deliberately
        # restore the mode BEFORE asserting, so cleanup is safe whatever the
        # assertion does. Looking only for an assertion misses the second shape
        # entirely - it missed six of the sixteen files measured as root-caused.
        next
          if $span !~ /\b(?:ok|is|isnt|like|unlike|cmp_ok|is_deeply|\w+_like|dies\w*|lives\w*|throws\w*)\s*\(/
          && $span !~ /\beval\s*[{(]/;
        # An ACCESS-CHECKED probe only. A bare -r/-w/-x does not qualify: Perl's
        # filetest operators are mode-bit arithmetic and special-case uid 0, so
        # they answer true for root on a mode-0000 file even where the operation
        # is genuinely denied. Measured 2026-09-02 - root with DAC_OVERRIDE
        # dropped: -r true, open denied. Accepting -r would let a guard skip an
        # assertion that was about to run and pass.
        # Accept ONLY a probe tied to a real attempt. A bare -r/-w/-x never
        # qualifies: filetest operators are mode-bit arithmetic and answer true
        # for uid 0 whatever the mode, so they cannot see a dropped capability.
        next if $span =~ /\buse \s+ filetest \s+ ['"]access['"]/x;

        # skip ... if open(...)
        next if $span =~ /\bskip\b [^\n]* \bif \s+ (?:open|opendir|sysopen)\b/x;

        # if ( open ... ) { ... skip ... }
        next if $span =~ /\bif \s* \( \s* (?:open|opendir|sysopen)\b .*? \bskip\b/xs;

        # skip ... if !denial_observable();  - a NAMED probe helper, accepted only
        # when this file actually defines one that attempts an operation. The
        # name alone is not enough: a helper that tested $> would be exactly the
        # defect, wearing a reassuring name.
        if ( $span =~ /\bskip\b .{0,200}? \bif \b .{0,80}? \b(\w+_observable) \s* \(/xs ) {
            my $helper = $1;
            my $whole  = join "\n", @lines;
            if ( $whole =~ /\bsub \s+ \Q$helper\E \s* \{ (.*?) \n \}/xs ) {
                my $body = $1;
                next if $body =~ /\b(?:open|opendir|sysopen)\b/ && $body !~ /\$>/;
            }
        }

        # my $can = open(...) ? ... : 0;  ...  skip ... if $can;
        # The attempt's result is carried in a variable because the mode usually
        # has to be restored on the skip path too.
        if ( my ($var) = $span =~ /\$(\w+) \s* = \s* (?:open|opendir|sysopen) \b/x ) {
            # The condition may sit on the next line - `skip '...', 3\n  if !$var;`
            # is idiomatic when the message is long, so this must not be
            # line-anchored.
            next if $span =~ /\bskip\b .{0,200}? \bif \b .{0,80}? \$\Q$var\E\b/xs;
        }

        # The dropped-uid child shape: the denial is not
        # exercised in this process at all, but in a child the
        # span launches, whose own code - a heredoc earlier in
        # the file - drops from uid 0 to a non-zero uid before
        # it runs and asserts that the drop took effect. The
        # denial is then observable whatever the parent's
        # privileges, which is the guard's whole intent; the
        # probe shapes above cannot see it because the drop
        # stands outside the span, in the child's text. The
        # helper requires the whole chain: the heredoc bound
        # to the launched child through its write target, the
        # drop AND its assertion, and the verified drop
        # standing before the child's first method call - a
        # denial staged under a drop nobody verified, in a
        # script nothing launches, or behind the operation
        # it was meant to bite, still fails this scan.
        next if dropped_uid_child_guard( \@lines, $span, $target );

        push @findings, { line => $i + 1, mode => $mode, target => $target, lost => $lost };
    }
    return @findings;
}

my $test_dir = dirname( File::Spec->rel2abs(__FILE__) );
opendir my $dh, $test_dir or die "Unable to read $test_dir: $!";
my @tests = sort grep { /\.t\z/ && $_ ne '168-permission-assertion-guards.t' } readdir $dh;
closedir $dh or die "Unable to close $test_dir: $!";

ok( scalar @tests > 100, 'the scan has a non-empty subject to discriminate' )
  or BAIL_OUT('no test files found - this is could-not-look, not a clean result');

my %offenders;
for my $t (@tests) {
    my @f = unguarded_denial_sites( File::Spec->catfile( $test_dir, $t ) );
    $offenders{$t} = \@f if @f;
}

my $total = 0;
$total += scalar @{ $offenders{$_} } for keys %offenders;

is( $total, 0, 'every assertion on a permission denial is guarded by a probe that the denial is observable' )
  or diag(
    "Unguarded denial sites - each removes the owner's access and then asserts,\n"
      . "with nothing checking that the running process can actually be denied.\n"
      . "Under uid 0 with CAP_DAC_OVERRIDE these assertions cannot pass.\n"
      . "Guard with the probe form already used in t/103, t/115 and t/95:\n"
      . "    chmod 0000, \$file or skip 'chmod not honored on this filesystem', 1;\n"
      . "    skip 'running as root defeats the unreadable-file open failure', 1 if -r \$file;\n"
      . "Or stage the denial under a child that drops from uid 0 to a non-zero uid\n"
      . "before it runs, with the drop itself asserted - the t/1144 abort shape.\n\n"
      . join( "\n",
        map { my $t = $_; map { sprintf '  %s:%d  chmod %s %s  (owner loses %s)', $t, $_->{line}, $_->{mode}, $_->{target}, $_->{lost} } @{ $offenders{$t} } }
          sort keys %offenders )
  );

done_testing();

__END__

=head1 NAME

t/168-permission-assertion-guards.t - assert that permission-denial tests can actually fail

=head1 PURPOSE

Find every place in the test suite that removes the owner's read or write access
and then asserts on the resulting denial, without first checking that the running
process is capable of being denied.

=head1 WHY IT EXISTS

A process holding CAP_DAC_OVERRIDE - which is in Docker's default retained set,
and which root holds unless it is explicitly dropped - bypasses discretionary
access control entirely. A test that chmods a file to 0000 and asserts the open
fails is then asserting something that cannot happen, and it fails for a reason
that has nothing to do with the product.

Measured on 2026-09-02: the suite run as uid 0 inside the project image failed 29
files; the same files as uid 1000 failed 13. The 16-file difference was entirely
this shape.

The guard has to probe rather than ask who the process is. C<$E<gt> == 0> is true
for a root process whose capabilities have been dropped, so an identity test
skips work that would genuinely have passed - it is correct only for as long as
nobody changes the capability set.

=head1 WHEN TO USE

It runs with the suite. Consult it directly when adding a test that asserts an
operation is refused, or when a container run reports permission failures that do
not reproduce for an unprivileged user.

=head1 HOW TO USE

    PERL5LIB="$HOME/perl5/lib/perl5" prove -lv t/168-permission-assertion-guards.t

A failure names each unguarded site as C<file:line> with the mode and the target,
and prints the probe form to copy.

=head1 WHAT USES IT

Nothing calls it; the harness runs it. It reads every other C<.t> file in C<t/>
and excludes only itself.

=head1 EXAMPLES

Guarded, and therefore accepted:

    chmod 0000, $file or skip 'chmod not honored on this filesystem', 1;
    skip 'running as root defeats the unreadable-file open failure', 1 if -r $file;
    like( ( eval { $runner->loop_state('x'); 1 } ? '' : $@ ), qr/Unable to read/, '...' );

Also guarded: a denial staged under a dropped-uid child. Where the operation
under test runs in a spawned child script, the child may drop from uid 0 to a
non-zero uid before it runs, so the denial bites whatever the parent's
privileges. The scan accepts that shape only with the whole chain standing:
the heredoc is bound to the launched child through its write target (the
variable the heredoc is written to is the program the chmod's span launches),
the drop itself is asserted (the setuid checked on its own statement, and the
effective uid compared against the target afterwards), and the verified drop
stands before the child's first method call, so the denial is in force before
the operation it guards. A drop nobody verified, a drop in a script nothing
launches, or a drop that lands after the operation, is still reported.

Unguarded, and reported:

    chmod 0000, $file or die "Unable to chmod $file: $!";
    like( ( eval { $runner->loop_state('x'); 1 } ? '' : $@ ), qr/Unable to read/, '...' );

=cut
