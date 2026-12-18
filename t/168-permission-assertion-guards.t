#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);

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

# purpose: lex one Perl source line down to the code a line scanner may
#          trust - string bodies blanked, heredoc openers reported - so
#          text that only READS like a drop, an assertion or an
#          operation, inside a quoted, q-style or heredoc body, can
#          neither satisfy nor trip the scan. Backtick and qx bodies
#          stay visible: they are commands that run, not data.
# input:   $line - one comment-stripped source line.
# output:  ( $code, \@heredocs ) - the line with each string replaced
#          by '' and each heredoc opener by a placeholder, and the
#          heredocs the line opens as [ tag, indented ] in order.
sub _lex_line {
    my ($line) = @_;
    my $code = '';
    my @heredocs;
    my %pair = ( '(' => ')', '[' => ']', '{' => '}', '<' => '>' );
    my $pos  = 0;
    while ( $pos < length $line ) {
        my $rest = substr $line, $pos;
        my $prev = $pos ? substr( $line, $pos - 1, 1 ) : '';

        # Every heredoc opener form writes data: quoted, double
        # quoted, backtick, bare and indented. Recognising only
        # <<'TAG' let the other forms smuggle a drop, or hide an
        # operation, in a body that never runs as this program.
        if ( $rest =~ /\A<<(~)?[ \t]*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"|`([A-Za-z_]\w*)`|([A-Za-z_]\w*))/ ) {
            push @heredocs, [ $2 // $3 // $4 // $5, $1 ? 1 : 0 ];
            $code .= ' <<HEREDOC ';
            $pos += length $&;
            next;
        }
        if ( $rest =~ /\A(['"`])/ && $prev ne '$' ) {
            my $quote = $1;
            my $end   = $pos + 1;
            while ( $end < length $line ) {
                my $c = substr $line, $end, 1;
                if    ( $c eq '\\' )    { $end += 2; next }
                elsif ( $c eq $quote )  { last }
                $end++;
            }
            $code .= $quote eq '`'
              ? ' ' . substr( $line, $pos + 1, $end - $pos - 1 ) . ' '
              : q{''};
            $pos = $end + 1;
            next;
        }
        if ( $prev !~ /[\w\$@%]/ && $rest =~ /\A(qq|qw|qr|qx|q)([(\[{<\/#!|~:;.,?\-+*%&^])/ ) {
            my ( $op, $open ) = ( $1, $2 );
            my $close = $pair{$open} // $open;
            my $end   = $pos + length $&;
            my $start = $end;
            my $depth = 1;
            while ( $end < length $line && $depth ) {
                my $c = substr $line, $end, 1;
                if    ( $c eq '\\' )                       { $end += 2; next }
                elsif ( $close ne $open && $c eq $open )  { $depth++ }
                elsif ( $c eq $close )                    { $depth--; last if !$depth }
                $end++;
            }
            $code .= $op eq 'qx'
              ? ' ' . substr( $line, $start, $end - $start ) . ' '
              : q{''};
            $pos = $end + 1;
            next;
        }
        $code .= substr $line, $pos, 1;
        $pos++;
    }
    return ( $code, \@heredocs );
}

# purpose: decide whether a line terminates a heredoc body.
# input:   $line - the raw line; $heredoc - [ tag, indented ].
# output:  true when the line is the tag alone, indented only where
#          the opener was the indented form.
sub _heredoc_end {
    my ( $line, $heredoc ) = @_;
    my ( $tag, $indented ) = @$heredoc;
    return $indented ? $line =~ /\A\s*\Q$tag\E\s*\z/ : $line =~ /\A\Q$tag\E\s*\z/;
}

# purpose: split a call's text on its top level commas, so a launch
#          argv can be read element by element instead of by a
#          pattern that any later mention of a variable satisfies.
# input:   $text - the inside of a call or an array reference.
# output:  the elements, trimmed, a trailing empty one dropped.
sub _split_top {
    my ($text) = @_;
    my @parts;
    my $part  = '';
    my $depth = 0;
    my $quote = '';
    my @chars = split //, $text;
    for my $i ( 0 .. $#chars ) {
        my $c = $chars[$i];
        if ( $quote ne '' ) {
            $part .= $c;
            $quote = '' if $c eq $quote && ( $i == 0 || $chars[ $i - 1 ] ne '\\' );
            next;
        }
        if    ( $c =~ /['"`]/ )       { $quote = $c }
        elsif ( $c =~ /[(\[{]/ )      { $depth++ }
        elsif ( $c =~ /[)\]}]/ )      { $depth-- }
        elsif ( $c eq ',' && !$depth ) { push @parts, $part; $part = ''; next }
        $part .= $c;
    }
    push @parts, $part;
    @parts = map { my $p = $_; $p =~ s/\A\s+//; $p =~ s/\s+\z//; $p } @parts;
    pop @parts while @parts && $parts[-1] eq '';
    return @parts;
}

# purpose: find the launches in a span of source and keep the ones
#          that run one named script AS the program, under a Perl
#          interpreter: the interpreter first, then only flags that
#          still run the program that follows, then the script
#          variable itself. A script handed to another program or
#          to -e as data, compiled only under -c, renamed by
#          concatenation, or run under a variable that merely
#          contains PERL, is not this child running.
# input:   $text - the span; $script - the script variable name.
# output:  a list of [ start, end ] offsets of the valid launches.
sub _script_launches {
    my ( $text, $script ) = @_;
    my @valid;
    while ( $text =~ /\b(?:spawn|system|exec)\s*\(/g ) {
        my $start = $-[0];
        my $pos   = pos $text;
        my ( $depth, $quote ) = ( 1, '' );
        while ( $pos < length $text && $depth ) {
            my $c = substr $text, $pos, 1;
            if ( $quote ne '' ) {
                $quote = '' if $c eq $quote && substr( $text, $pos - 1, 1 ) ne '\\';
            }
            elsif ( $c =~ /['"`]/ ) { $quote = $c }
            elsif ( $c eq '(' )     { $depth++ }
            elsif ( $c eq ')' )     { $depth-- }
            $pos++;
        }
        next if $depth;
        my @args = _split_top( substr $text, pos($text), $pos - pos($text) - 1 );
        my @argv = @args && $args[0] =~ /\A\[(.*)\]\z/s ? _split_top($1) : @args;
        next if @argv < 2;
        my $interpreter = shift @argv;
        my $bare = $interpreter =~ /\A['"]([^'"]*)['"]\z/ ? $1 : undef;
        next
          if $interpreter ne '$^X' && $interpreter ne '$PERL'
          && !( defined $bare && $bare =~ m{(?:\A|/)perl(?:\.exe)?\z} );
        my $program;
        while (@argv) {
            my $arg = shift @argv;
            if ( $arg =~ /\A['"](-[^'"]*)['"]\z/ ) {
                my $flag = $1;
                if ( $flag eq '--' ) { $program = shift @argv; last }
                if    ( $flag eq '-I' ) { shift @argv; next }
                elsif ( $flag =~ /\A(?:-I.+|-[wWTtUl]+|-[Mm]\S+|-0\S*)\z/s ) { next }
                $program = undef;
                last;
            }
            $program = $arg;
            last;
        }
        push @valid, [ $start, $pos ]
          if defined $program && $program eq '$' . $script;
    }
    return @valid;
}

# purpose: decide whether a file stages its denials under a dropped-uid child -
#          a spawned child script, written in the file as a heredoc, that drops
#          from uid 0 to a non-zero uid before it runs, with the drop itself
#          asserted, so the parent's privileges cannot defeat the denial.
#          Fail closed throughout: a shape this line scanner cannot
#          read certainly keeps its finding rather than earning an
#          exemption.
# input:   $lines - the file's comment-stripped lines; $after - the
#          source from the chmod to the end of its span; $target -
#          the chmodded variable; $mode - the chmod's octal mode.
# output:  true when the whole shape stands.
sub dropped_uid_child_guard {
    my ( $lines, $after, $target, $mode ) = @_;

    # The dropped child is not the owner, and setuid alone leaves
    # its groups standing, so every access the owner loses must be
    # denied to group and other too: 0077, 0070, 0007 and a write
    # denial at 0466 all let the child straight back in.
    my ( $owner, $group, $other ) = map { substr $mode, $_, 1 } 1 .. 3;
    for my $bit ( 4, 2 ) {
        return 0 if !( $owner & $bit ) && ( ( $group & $bit ) || ( $other & $bit ) );
    }

    # Names the target also answers to, so an alias cannot carry
    # the parent's own operation past the check below.
    my %names = ( substr( $target, 1 ) => 1 );
    for my $line (@$lines) {
        $names{$1} = 1
          if $line =~ /\$(\w+)\s*=\s*\$(?:@{[ join '|', map { quotemeta } keys %names ]})\b\s*;/;
    }

    # Find the child scripts this file writes - a heredoc printed
    # through a handle - and bind each to the child it becomes:
    # the handle's open names the script variable, and a launch
    # after the chmod must run that same variable as its program.
    # An asserted drop in a heredoc nothing launches guards
    # nothing that runs.
    for my $i ( 0 .. $#$lines ) {
        next if $lines->[$i] !~ /print\s*\{\s*\$(\w+)\s*\}/;
        my $handle = $1;
        my ( undef, $opened ) = _lex_line( $lines->[$i] );
        next if !@$opened;
        my ($script) = join( "\n", @$lines ) =~
          /\bopen\s+my\s+\$\Q$handle\E\s*,\s*['"]>['"],\s*\$(\w+)/;
        next if !defined $script;
        my @launches = _script_launches( $after, $script );
        next if !@launches;

        # The exemption covers a denial exercised in the child,
        # never one the parent exercises itself. Rather than
        # enumerate the roads a parent can take to the file -
        # open, an alias, backticks, system cat, a helper, a
        # method - any mention of the target after the chmod
        # statement, outside the launches that hand it to the
        # child, keeps the parent's own guard.
        my $rest = $after;
        my ($chmod_end) = $after =~ /\A[^;]*;/s ? ( length $& ) : (0);
        for my $range ( sort { $b->[0] <=> $a->[0] } [ 0, $chmod_end ], @launches ) {
            substr( $rest, $range->[0], $range->[1] - $range->[0] ) = '';
        }
        next if grep { $rest =~ /\$(?:\Q$_\E\b|\{\Q$_\E\})/ } keys %names;

        # The child's own code lines: nested heredoc bodies are
        # data the child writes, in every opener form, and string
        # bodies are blanked by the lexer, so neither can stand
        # in for the drop, the assertion or the operation.
        my @child;
        my @skip;
        for my $j ( $i + 1 .. $#$lines ) {
            my $raw = $lines->[$j];
            if (@skip) {
                shift @skip if _heredoc_end( $raw, $skip[0] );
                next;
            }
            last if _heredoc_end( $raw, $opened->[0] );
            my ( $code, $nested ) = _lex_line($raw);
            push @child, [ $j, $code, $raw ];
            push @skip, @$nested;
        }

        # The drop must be the POSIX drop: a child that defines
        # its own setuid, under any package, has told the scanner
        # the name cannot be trusted. A bare setuid never counts
        # below either, imported from anywhere or shadowed.
        next if grep { $_->[1] =~ /\bsub\s+[\w:]*\bsetuid\b/ || $_->[1] =~ /\*\s*POSIX::setuid\b/ } @child;
        my %sub_names;
        for my $entry (@child) {
            $sub_names{$1} = 1 if $entry->[1] =~ /\bsub\s+(\w+)\b[^{;]*\{/;
        }

        # Walk the child in execution shape. Text order is not
        # execution: a drop in a sub, a conditional, a loop, a
        # do block or the else of the guard may never run, so the
        # brace stack is kept and only the top level, or the one
        # conditional that is the guard itself - if the effective
        # uid is 0 - can drop or assert. The statements themselves
        # must stand alone and unconditional, which is what shuts
        # out a postfix condition, a short circuit and a one line
        # block that cannot run. Dead code drops nothing: the
        # walk stops at a top level exit, die, __END__ or __DATA__.
        my ( $drop_at, $assert_at, $call_at, $uid );
        my @stack;
        my $pending = '';
        for my $n ( 0 .. $#child ) {
            my ( $j, $code, $raw ) = @{ $child[$n] };
            my $trimmed = $code;
            $trimmed =~ s/\A\s+//;
            $trimmed =~ s/\s+\z//;
            last if $trimmed =~ /\A__(?:END|DATA)__\z/;
            my $eligible = !@stack || ( @stack == 1 && $stack[0] eq 'guard' );
            my $in_sub   = grep { $_ eq 'sub' } @stack;
            last
              if $eligible
              && $trimmed =~ /\A(?:exit(?:\s*\(?\s*\d*\s*\)?)?|die(?:\s+(?:''|\$!|\$\w+))?)\s*;\z/;

            if ( $eligible && !defined $drop_at
                && $trimmed =~ /\APOSIX::setuid\s*\(\s*([1-9][0-9]*)\s*\)\s+or\s+(?:die|croak)(?:\s+(?:''|\$!|\$\w+))?\s*;\z/ ) {
                ( $drop_at, $uid ) = ( $j, $1 );
            }
            elsif ( $eligible && defined $drop_at && !defined $assert_at
                && $trimmed =~ /\A\$>\s*==\s*\Q$uid\E\s+or\s+(?:die|croak)(?:\s+(?:''|\$!|\$\w+))?\s*;\z/ ) {
                $assert_at = $j;
            }

            # First operation: a method call, parenthesis free or
            # not, a call to a child defined sub, or a direct
            # filesystem op - any of them before the verified drop
            # is the denial exercised privileged. Sole exception:
            # writing a fixture heredoc through the handle on the
            # next line, which is setup, not the operation. A sub
            # body is declaration, not execution.
            my $fixture_open = $code =~ /\bopen\s+my\s+\$(\w+)\s*,/
              && ( $child[ $n + 1 ] ? $child[ $n + 1 ][2] : '' ) =~ /print\s*\{\s*\$\Q$1\E\s*\}\s*<</;
            my $sub_call = !$in_sub && $trimmed !~ /\Asub\b/ && grep {
                $code =~ /(?:\A|[;{=(!])\s*&?\Q$_\E\b(?:\s*(?:\(|;|\z)|\s+[\$\@\%\"\'0-9])/
            } keys %sub_names;
            $call_at //= $j
              if $sub_call
              || ( !$in_sub
                && ( $code =~ /->\s*\w+/
                  || ( !$fixture_open
                    && $code =~ /(?:\A|[;{=(!])\s*(?:open|sysopen|opendir|unlink|rename|mkdir|rmdir|truncate|chmod)\b/ ) ) );

            for my $c ( split //, $code ) {
                if ( $c eq '{' ) {
                    push @stack,
                        $pending =~ /\bif\s*\(\s*(?:\$>\s*==\s*0|0\s*==\s*\$>|!\s*\$>)\s*\)\s*\z/ ? 'guard'
                      : $pending =~ /\bsub\b/ ? 'sub'
                      :                         'block';
                    $pending = '';
                }
                elsif ( $c eq '}' ) { pop @stack; $pending = '' }
                elsif ( $c eq ';' ) { $pending = '' }
                else                { $pending .= $c }
            }
        }
        next if !defined $drop_at || !defined $assert_at;

        # The verified drop must precede the guarded operation: a
        # child that operates first and drops afterwards stages
        # its denial behind the operation it was meant to bite.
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
        next if dropped_uid_child_guard( \@lines, join( "\n", @lines[ $i .. $end ] ), $target, $mode );

        push @findings, { line => $i + 1, mode => $mode, target => $target, lost => $lost };
    }
    return @findings;
}

# Fixture table for the scanner itself. The suite scan below can only
# say the total is zero, and a scanner that exempted everything would
# pass it by construction. These cells drive unguarded_denial_sites
# directly on small temp files: clean shapes must be accepted and each
# bypass shape must be reported once. The fixture text is data for the
# scanner and is never executed. Expected counts are the whole
# judgement: 0 accepted, 1 reported.
my $fx_drop         = 'POSIX::setuid(65534) or die "setuid";';
my $fx_assert       = '$> == 65534 or die "drop";';
my $fx_op           = '$runner->run();';
my $fx_nested_open  = q{open my $nfh, '>', $nested or die "nested";};
my $fx_nested_close = 'close $nfh;';

# purpose: join fixture source lines into one fixture body.
# input:   the lines, in order.
# output:  the lines joined with newlines.
sub _fixture_lines { return join "\n", @_; }

my $fx_clean_child = _fixture_lines(
    'use POSIX ();',
    'if ( $> == 0 ) {',
    "    $fx_drop",
    "    $fx_assert",
    '}',
    $fx_op,
);

# purpose: build a fixture staging a denial under a child script
#          heredoc, with one part varied per cell so a cell differs
#          from the clean shape only in the thing under judgement.
# input:   %opt - child, mode, launch, parent and prelude overrides.
# output:  the fixture source text.
sub _dropped_fixture {
    my (%opt) = @_;
    my $child   = $opt{child}   // $fx_clean_child;
    my $mode    = $opt{mode}    // '0000';
    my $parent  = $opt{parent}  // '';
    my $prelude = $opt{prelude} // '';
    my $launch  = $opt{launch}
      // q{my $pid = spawn( [ $^X, '-Ilib', $script, $target ], {} );};
    my $text = <<'FIXTURE';
use strict;
use warnings;
__PRELUDE__
open my $sfh, '>', $script or die "script";
print {$sfh} <<'CHILD';
__CHILD__
CHILD
close $sfh;
chmod __MODE__, $target or die "chmod";
__PARENT__
__LAUNCH__
ok( $result, 'denial' );
FIXTURE
    $text =~ s/__PRELUDE__/$prelude/;
    $text =~ s/__CHILD__/$child/;
    $text =~ s/__MODE__/$mode/;
    $text =~ s/__PARENT__/$parent/;
    $text =~ s/__LAUNCH__/$launch/;
    return $text;
}

my @fixtures = (

    # Controls: the scanner discriminates at all, in both directions.
    [ 'plain unguarded denial is reported', 1,
        _fixture_lines( 'chmod 0000, $target or die "chmod";', q{ok( $result, 'denial' );} ) ],
    [ 'chmod with no assertion on a denial is accepted', 0,
        _fixture_lines( 'chmod 0000, $target or die "chmod";', 'print "staged\n";' ) ],
    [ 'mode keeping owner read and write is accepted', 0,
        _fixture_lines( 'chmod 0644, $target or die "chmod";', q{ok( $result, 'denial' );} ) ],
    [ 'open probe skip is accepted', 0,
        _fixture_lines(
            'chmod 0000, $target or die "chmod";',
            q{skip 'denial not observable', 1 if open my $fh, '<', $target;},
            q{ok( $result, 'denial' );} ) ],
    [ 'bare filetest skip is reported', 1,
        _fixture_lines(
            'chmod 0000, $target or die "chmod";',
            q{skip 'root', 1 if -r $target;},
            q{ok( $result, 'denial' );} ) ],
    [ 'uid identity skip is reported', 1,
        _fixture_lines(
            'chmod 0000, $target or die "chmod";',
            q{skip 'root', 1 if $> == 0;},
            q{ok( $result, 'denial' );} ) ],
    [ 'dropped child under the uid 0 guard, interpreter flags before the script, is accepted', 0,
        _dropped_fixture() ],
    [ 'dropped child with an unconditional verified drop is accepted', 0,
        _dropped_fixture( child => _fixture_lines( 'use POSIX ();', $fx_drop, $fx_assert, $fx_op ) ) ],
    [ 'dropped child launched by system is accepted', 0,
        _dropped_fixture( launch => 'my $rc = system( $^X, $script, $target );' ) ],
    [ 'dropped child under a literal perl is accepted', 0,
        _dropped_fixture( launch => q{my $pid = spawn( [ 'perl', $script, $target ], {} );} ) ],
    [ 'write denial at 0555 under a dropped child is accepted', 0,
        _dropped_fixture( mode => '0555' ) ],
    [ 'operation in a quoted nested heredoc is data, not the child operation', 0,
        _dropped_fixture( child => _fixture_lines(
            $fx_nested_open, q{print {$nfh} <<'WORKER';}, '$worker->run();', 'WORKER',
            $fx_nested_close, $fx_drop, $fx_assert, $fx_op ) ) ],
    [ 'operation in an unquoted nested heredoc is data, not the child operation', 0,
        _dropped_fixture( child => _fixture_lines(
            $fx_nested_open, q{print {$nfh} <<WORKER;}, '$worker->run();', 'WORKER',
            $fx_nested_close, $fx_drop, $fx_assert, $fx_op ) ) ],
    [ 'drop after the operation is reported', 1,
        _dropped_fixture( child => _fixture_lines( $fx_op, $fx_drop, $fx_assert ) ) ],
    [ 'drop after a parenthesis free method call is reported', 1,
        _dropped_fixture( child => _fixture_lines( '$runner->run;', $fx_drop, $fx_assert ) ) ],
    [ 'unverified drop is reported', 1,
        _dropped_fixture( child => _fixture_lines( $fx_drop, $fx_op ) ) ],
    [ 'drop in a script nothing launches is reported', 1,
        _dropped_fixture( launch => q{my $pid = spawn( [ $^X, $other_script, $target ], {} );} ) ],
    [ 'drop in an uncalled sub is reported', 1,
        _dropped_fixture( child => _fixture_lines(
            'sub drop_privileges {', "    $fx_drop", "    $fx_assert", '}', $fx_op ) ) ],

    # Nested heredocs: every opener form writes data, and data that
    # looks like a verified drop verifies nothing the child does.
    [ 'drop and assertion in an unquoted nested heredoc are reported', 1,
        _dropped_fixture( child => _fixture_lines(
            $fx_nested_open, q{print {$nfh} <<NESTED;}, $fx_drop, $fx_assert, 'NESTED',
            $fx_nested_close, $fx_op ) ) ],
    [ 'drop and assertion in a double quoted nested heredoc are reported', 1,
        _dropped_fixture( child => _fixture_lines(
            $fx_nested_open, q{print {$nfh} <<"NESTED";}, $fx_drop, $fx_assert, 'NESTED',
            $fx_nested_close, $fx_op ) ) ],
    [ 'drop and assertion in an indented nested heredoc are reported', 1,
        _dropped_fixture( child => _fixture_lines(
            $fx_nested_open, q{print {$nfh} <<~'NESTED';}, "    $fx_drop", "    $fx_assert",
            '    NESTED', $fx_nested_close, $fx_op ) ) ],
    [ 'drop and assertion in an indented unquoted nested heredoc are reported', 1,
        _dropped_fixture( child => _fixture_lines(
            $fx_nested_open, q{print {$nfh} <<~NESTED;}, "    $fx_drop", "    $fx_assert",
            '    NESTED', $fx_nested_close, $fx_op ) ) ],
    [ 'assertion only in an unquoted nested heredoc is reported', 1,
        _dropped_fixture( child => _fixture_lines(
            $fx_drop, $fx_nested_open, q{print {$nfh} <<NESTED;}, $fx_assert, 'NESTED',
            $fx_nested_close, $fx_op ) ) ],

    # Strings are data on the same terms as heredoc bodies.
    [ 'drop and assertion in quoted strings are reported', 1,
        _dropped_fixture( child => _fixture_lines(
            q{my $note = 'POSIX::setuid(65534) or die "setuid"';},
            q{my $check = '$> == 65534 or die "drop"';}, $fx_op ) ) ],
    [ 'drop and assertion in q strings are reported', 1,
        _dropped_fixture( child => _fixture_lines(
            q~my $note = q{POSIX::setuid(65534) or die "setuid"};~,
            q~my $check = q{$> == 65534 or die "drop"};~, $fx_op ) ) ],
    [ 'assertion only in a quoted string is reported', 1,
        _dropped_fixture( child => _fixture_lines(
            $fx_drop, q{my $check = '$> == 65534 or die "drop"';}, $fx_op ) ) ],

    # A drop behind a condition the scanner cannot prove is not the
    # uid 0 guard, whatever shape the condition takes.
    [ 'postfix if drop and assertion are reported', 1,
        _dropped_fixture( child => _fixture_lines(
            'POSIX::setuid(65534) or die "setuid" if $maybe;',
            '$> == 65534 or die "drop" if $maybe;', $fx_op ) ) ],
    [ 'postfix unless drop and assertion are reported', 1,
        _dropped_fixture( child => _fixture_lines(
            'POSIX::setuid(65534) or die "setuid" unless $always;',
            '$> == 65534 or die "drop" unless $always;', $fx_op ) ) ],
    [ 'short circuit drop and assertion are reported', 1,
        _dropped_fixture( child => _fixture_lines(
            '$maybe && ( POSIX::setuid(65534) or die "setuid" );',
            '$maybe && ( $> == 65534 or die "drop" );', $fx_op ) ) ],
    [ 'drop in a conditional do block is reported', 1,
        _dropped_fixture( child => _fixture_lines(
            'my $done = $maybe && do {', "    $fx_drop", "    $fx_assert", '    1', '};',
            $fx_op ) ) ],
    [ 'drop and assertion in a block that cannot run are reported', 1,
        _dropped_fixture( child => _fixture_lines(
            'if ( 1 == 2 ) {', "    $fx_drop", "    $fx_assert", '}', $fx_op ) ) ],
    [ 'assertion only in a one line block that cannot run is reported', 1,
        _dropped_fixture( child => _fixture_lines(
            $fx_drop, 'if ( 1 == 2 ) { $> == 65534 or die "drop"; }', $fx_op ) ) ],
    [ 'drop in the else of the uid 0 guard is reported', 1,
        _dropped_fixture( child => _fixture_lines(
            'if ( $> == 0 ) {', '    $privileged = 1;', '} else {',
            "    $fx_drop", "    $fx_assert", '}', $fx_op ) ) ],

    # Dead code drops nothing.
    [ 'drop and assertion after exit are reported', 1,
        _dropped_fixture( child => _fixture_lines( 'exit 0;', $fx_drop, $fx_assert, $fx_op ) ) ],
    [ 'drop and assertion after die are reported', 1,
        _dropped_fixture( child => _fixture_lines( 'die "stop";', $fx_drop, $fx_assert, $fx_op ) ) ],
    [ 'drop and assertion after __END__ are reported', 1,
        _dropped_fixture( child => _fixture_lines( '__END__', $fx_drop, $fx_assert, $fx_op ) ) ],

    # The drop must be the POSIX drop, not a name that reads like it.
    [ 'local sub setuid shadow is reported', 1,
        _dropped_fixture( child => _fixture_lines(
            'sub setuid { return 1; }', 'setuid(65534) or die "setuid";', $fx_assert, $fx_op ) ) ],
    [ 'redefined POSIX setuid is reported', 1,
        _dropped_fixture( child => _fixture_lines(
            'use POSIX ();', 'sub POSIX::setuid { return 1; }', $fx_drop, $fx_assert, $fx_op ) ) ],
    [ 'setuid imported from elsewhere is reported', 1,
        _dropped_fixture( child => _fixture_lines(
            'use Local::Fake qw(setuid);', 'setuid(65534) or die "setuid";', $fx_assert, $fx_op ) ) ],

    # The script must be the program the interpreter runs.
    [ 'script as a data argument to another program is reported', 1,
        _dropped_fixture( launch => q{my $pid = spawn( [ $^X, $other_script, $script, $target ], {} );} ) ],
    [ 'script as a data argument to a -e program is reported', 1,
        _dropped_fixture( launch => q{my $pid = spawn( [ $^X, '-e', 'print 1', $script, $target ], {} );} ) ],
    [ 'script compiled only under -c is reported', 1,
        _dropped_fixture( launch => q{my $pid = spawn( [ $^X, '-c', $script, $target ], {} );} ) ],
    [ 'a different file built from the script name is reported', 1,
        _dropped_fixture( launch => q{my $pid = spawn( [ $^X, $script . '.bak', $target ], {} );} ) ],
    [ 'an interpreter variable that merely contains PERL is reported', 1,
        _dropped_fixture( launch => q{my $pid = spawn( [ $NOTPERL, $script, $target ], {} );} ) ],

    # A parent that touches the target itself keeps its own guard,
    # whatever road it takes to the file.
    [ 'parent backticks on the target are reported', 1,
        _dropped_fixture( parent => q{my $data = `cat $target`;} ) ],
    [ 'parent system cat on the target is reported', 1,
        _dropped_fixture( parent => q{my $rc = system( 'cat', $target );} ) ],
    [ 'parent open through an alias variable is reported', 1,
        _dropped_fixture( parent => _fixture_lines(
            'my $alias = $target;',
            q{open my $pfh, '<', $alias or die "read";},
            'my $data = <$pfh>;' ) ) ],
    [ 'parent helper call on the target is reported', 1,
        _dropped_fixture(
            prelude => 'sub slurp_target { my ($path) = @_; open my $h, "<", $path or die "read"; local $/; return <$h>; }',
            parent  => 'my $data = slurp_target($target);' ) ],
    [ 'parent method call on the target is reported', 1,
        _dropped_fixture( parent => 'my $data = $runner->read_file($target);' ) ],

    # The dropped child is not the owner, and setuid alone leaves its
    # groups standing, so the lost access must be denied to group and
    # other too before the child can stage the denial.
    [ 'chmod 0077 under a dropped child is reported', 1,
        _dropped_fixture( mode => '0077' ) ],
    [ 'chmod 0070 under a dropped child keeping its groups is reported', 1,
        _dropped_fixture( mode => '0070' ) ],
    [ 'chmod 0007 under a dropped child is reported', 1,
        _dropped_fixture( mode => '0007' ) ],
    [ 'chmod 0466 write denial under a dropped child is reported', 1,
        _dropped_fixture( mode => '0466' ) ],
    # Issue 479, hostile read of the exemption itself. A child
    # handed no target stages no denial on it, a launch inside
    # a block that cannot run launches nothing, and a drop
    # written in POD is documentation, not code the child
    # runs. A probe that opens another file says nothing about
    # this denial, the modes 0 and 000 remove the same access
    # 0000 does, an alias built by concatenation is the target
    # under another name, and a system call before the drop is
    # the operation exercised privileged, on the same terms as
    # an open.
    [ 'dropped child launched without the target is reported', 1,
        _dropped_fixture( launch => q{my $pid = spawn( [ $^X, '-Ilib', $script ], {} );} ) ],
    [ 'launch inside a block that cannot run is reported', 1,
        _dropped_fixture( launch => _fixture_lines(
            'if (0) {',
            q{    my $pid = spawn( [ $^X, '-Ilib', $script, $target ], {} );},
            '}' ) ) ],
    [ 'drop and assertion in POD are reported', 1,
        _dropped_fixture( child => _fixture_lines(
            '=pod', '', $fx_drop, $fx_assert, '', '=cut', '', $fx_op ) ) ],
    [ 'probe opening another file is reported', 1,
        _fixture_lines(
            'chmod 0000, $target or die "chmod";',
            q{skip 'denial not observable', 1 if open my $fh, '<', $other;},
            q{ok( $result, 'denial' );} ) ],
    [ 'chmod 0 unguarded denial is reported', 1,
        _fixture_lines( 'chmod 0, $target or die "chmod";', q{ok( $result, 'denial' );} ) ],
    [ 'chmod 000 unguarded denial is reported', 1,
        _fixture_lines( 'chmod 000, $target or die "chmod";', q{ok( $result, 'denial' );} ) ],
    [ 'parent open through an alias built by concatenation is reported', 1,
        _dropped_fixture(
            prelude => q{my $alias = $target . '';},
            parent  => _fixture_lines(
                q{open my $pfh, '<', $alias or die "read";},
                'my $data = <$pfh>;' ) ) ],
    [ 'system before the drop is reported', 1,
        _dropped_fixture( child => _fixture_lines(
            q{system( 'cat', $path );}, $fx_drop, $fx_assert, $fx_op ) ) ],
);

my $fixture_dir = tempdir( CLEANUP => 1 );
for my $n ( 0 .. $#fixtures ) {
    my ( $name, $expected, $text ) = @{ $fixtures[$n] };
    my $path = File::Spec->catfile( $fixture_dir, "fixture-$n.t" );
    open my $ffh, '>', $path or die "Unable to write $path: $!";
    print {$ffh} $text or die "Unable to write $path: $!";
    close $ffh or die "Unable to close $path: $!";
    my @found = unguarded_denial_sites($path);
    is( scalar @found, $expected, "scanner fixture: $name" );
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
