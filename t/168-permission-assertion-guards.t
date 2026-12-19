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
# output:  a list of [ start, end, \@args_after_program ] for
#          the valid launches.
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
        push @valid, [ $start, $pos, [@argv] ]
          if defined $program && $program eq '$' . $script;
    }
    return @valid;
}


# purpose: normalise an octal chmod mode as written - 0, 000,
#          0000 and 0o0 all remove the same access - to four
#          octal characters.
# input:   $mode - a literal beginning 0 or 0o. A bare decimal
#          such as 644 is not an octal mode and never reaches here.
# output:  the mode as four octal characters.
sub _normalise_mode {
    my ($mode) = @_;
    $mode =~ s/\A0o//;
    return sprintf '%04o', oct $mode;
}

# purpose: collect the names a path answers to, in two grades.
#          Exact names are the same path: a plain copy, a copy
#          in parentheses or double quotes, or a copy joined
#          only to empty strings. Related names add paths built
#          from a known name - catfile or catdir under it, an
#          interpolation or concatenation continuing it with a
#          separator, or a join on a slash - a dash or dot
#          suffix is a sibling, not a path under it - so a
#          lock file inside a sealed directory, or a write
#          probe inside it, is seen to belong to that directory.
#          One line assignments only, and a name reused in
#          another scope of the same file is not told apart:
#          that is a stated limit of this line scanner.
# input:   $lines - the file's lines; @seeds - variable names.
# output:  ( \%exact, \%related ).
sub _path_names {
    my ( $lines, @seeds ) = @_;
    my %exact   = map { $_ => 1 } @seeds;
    my %related = %exact;
    my $changed = 1;
    while ($changed) {
        $changed = 0;
        for my $line (@$lines) {
            next if $line !~ /\$(\w+)\s*(?<![=!<>])=(?![=~>])\s*([^;]+);/;
            my ( $name, $rhs ) = ( $1, $2 );
            $rhs =~ s/\A\s+//;
            $rhs =~ s/\s+\z//;
            if ( !$exact{$name} ) {
                my $bare = $rhs;
                $bare =~ s/\s+//g;
                $bare =~ s/\A\((.*)\)\z/$1/;
                my ($copied) =
                    $bare =~ /\A\$(\w+)\z/           ? $1
                  : $bare =~ /\A"\$(\w+)"\z/         ? $1
                  : $bare =~ /\A\$\{(\w+)\}\z/       ? $1
                  : $bare =~ /\A(?:(?:''|"")\.)*\$(\w+)(?:\.(?:''|""))+\z/ ? $1
                  : $bare =~ /\A(?:(?:''|"")\.)+\$(\w+)\z/ ? $1
                  : undef;
                if ( defined $copied && $exact{$copied} ) {
                    $exact{$name} = $related{$name} = 1;
                    $changed = 1;
                    next;
                }
            }
            next if $related{$name};
            my ($from) =
                $rhs =~ /\bcat(?:file|dir)\s*\(\s*\$(\w+)\b/      ? $1
              : $rhs =~ /\A"\$\{?(\w+)\}?\//                 ? $1
              : $rhs =~ /\A\$(\w+)\s*\.\s*['"]\//            ? $1
              : $rhs =~ /\bjoin\s*\(?\s*['"]\/['"]\s*,\s*\$(\w+)\b/ ? $1
              : undef;
            if ( defined $from && $related{$from} ) {
                $related{$name} = 1;
                $changed = 1;
            }
        }
    }
    return ( \%exact, \%related );
}

# purpose: decide whether one launch argument hands the child a
#          known path, or a path built from one in the argument
#          itself. A sibling built by appending a suffix, and
#          any other expression, do
#          not count.
# input:   $arg - the argument text; $related - known names.
# output:  true when the argument carries a known path.
sub _arg_carries_path {
    my ( $arg, $related ) = @_;
    my ($name) =
        $arg =~ /\A\$(\w+)\z/                       ? $1
      : $arg =~ /\A\$\{(\w+)\}\z/                   ? $1
      : $arg =~ /\bcat(?:file|dir)\s*\(\s*\$(\w+)\b/ ? $1
      : $arg =~ /\A"\$\{?(\w+)\}?[\/"]/          ? $1
      : $arg =~ /\A\$(\w+)\s*\.\s*['"]\//      ? $1
      : undef;
    return defined $name && $related->{$name};
}

# purpose: decide whether a launch stands where it will run when
#          the chmod before it has run: not inside a conditional,
#          loop or sub block opened after the chmod - if (0) is
#          the pinned case, and a condition this scanner cannot
#          evaluate earns no more credit than a false one - not
#          behind a short circuit or ternary in its own
#          statement, and not carrying a postfix condition.
#          A bare, do, eval or SKIP block, and any block that
#          already enclosed the chmod, still run it.
# input:   $after - source from the chmod; $start, $end - the
#          launch call's offsets in it.
# output:  true when the launch is unconditional in that sense.
sub _launch_runs {
    my ( $after, $start, $end ) = @_;
    my $prefix = join "\n", map { ( _lex_line($_) )[0] } split /\n/, substr( $after, 0, $start ), -1;
    my @stack;
    my $pending = '';
    for my $c ( split //, $prefix ) {
        if ( $c eq '{' ) {
            push @stack,
              $pending =~ /\b(?:if|elsif|else|unless|while|until|for|foreach|sub|given|when)\b/
              ? 'conditional' : 'block';
            $pending = '';
        }
        elsif ( $c eq '}' ) { pop @stack; $pending = '' }
        elsif ( $c eq ';' ) { $pending = '' }
        else                { $pending .= $c }
    }
    return 0 if grep { $_ eq 'conditional' } @stack;
    return 0 if $pending =~ /&&|\|\||\?|\b(?:and|or)\b/;
    my ($tail) = substr( $after, $end ) =~ /\A([^;]*);/s;
    $tail = join "\n", map { ( _lex_line($_) )[0] } split /\n/, $tail // '', -1;
    return $tail !~ /\b(?:if|unless|while|until|for|foreach)\b/;
}

# purpose: read the path variable of an open, opendir or sysopen
#          call: the handle is dropped, and the first variable
#          left is the path, or the directory a catfile builds
#          the path under.
# input:   $span - the source; $at - the call's offset in it.
# output:  the variable name, or undef where none is readable.
sub _probe_path_var {
    my ( $span, $at ) = @_;
    my ($call) = substr( $span, $at ) =~ /\A([^;{]*)/s;
    $call =~ s/\A(?:open|opendir|sysopen)\b//;
    $call =~ s/\A\s*\(?\s*(?:my|local|our)?\s*\$\w+\s*,//;
    my ($var) = $call =~ /\$(\w+)/;
    return $var;
}

# purpose: decide whether a span carries a probe that can see a
#          denial: an open, opendir or sysopen whose result
#          drives a skip, on the chmodded path or a path built
#          from it after the chmod, or on a sacrificial path the
#          same span first chmodded to an owner-losing mode -
#          the probe-once shape, where one mode-0000 directory
#          answers for the sites after it. A probe on any other
#          file says nothing about this denial.
# input:   $span, $target, $chmod_at - the span, the chmodded
#          variable with its sigil, the chmod's offset in the
#          span; $lines - the whole file, for path names.
# output:  true when such a probe stands.
sub _probe_guard {
    my ( $span, $target, $chmod_at, $lines ) = @_;
    my ( undef, $target_related ) = _path_names( $lines, substr( $target, 1 ) );
    my @denied;
    while ( $span =~ /chmod\s*\(?\s*(0o[0-7]+|0[0-7]*)\s*,\s*\$(\w+)/g ) {
        push @denied, [ $-[0], $2 ] if owner_loses( _normalise_mode($1) );
    }
    my %related_of;
    my $tied = sub {
        my ($at) = @_;
        my $var = _probe_path_var( $span, $at );
        return 0 if !defined $var;

        # A mode restored before the attempt was not attempted
        # under the denial, for the target and a sacrifice alike.
        my $restored = sub {
            my ( $from, $seed ) = @_;
            my $seg = substr $span, $from, $at - $from;
            $seg =~ s/\A[^;]*;//s;
            return $seg =~ /chmod\s*\(?\s*(?:0o[0-7]+|0[0-7]*)\s*,\s*\$\Q$seed\E\b/;
        };
        return 1
          if $at > $chmod_at && $target_related->{$var}
          && !$restored->( $chmod_at, substr( $target, 1 ) );
        for my $site (@denied) {
            next if $site->[0] >= $at || $restored->( $site->[0], $site->[1] );
            $related_of{ $site->[1] } //= ( _path_names( $lines, $site->[1] ) )[1];
            return 1 if $related_of{ $site->[1] }{$var};
        }
        return 0;
    };
    my @calls;
    while ( $span =~ /\bskip\b[^\n;]*\bif\s+\(?(open|opendir|sysopen)\b/g ) {
        push @calls, $-[1];
    }
    while ( $span =~ /\bif\s*\(\s*(open|opendir|sysopen)\b/g ) {
        my $at = $-[1];
        push @calls, $at if substr( $span, $at, 600 ) =~ /\bskip\b/;
    }
    while ( $span =~ /\$(\w+)\s*=\s*(open|opendir|sysopen)\b/g ) {
        my ( $var, $at ) = ( $1, $-[2] );
        push @calls, $at
          if substr( $span, $at ) =~ /\bskip\b.{0,200}?\bif\b.{0,80}?\$\Q$var\E\b/s;
    }
    return grep { $tied->($_) } @calls;
}

# purpose: decide whether a file stages its denials under a dropped-uid child -
#          a spawned child script, written in the file as a heredoc, that drops
#          from uid 0 to a non-zero uid before it runs, with the drop itself
#          asserted, so the parent's privileges cannot defeat the denial.
#          This is a line scanner, not a proof about arbitrary
#          Perl: it credits only the shape spelled out below and
#          in the fixture table, and a shape outside that spelling
#          - a goto, an eval string, a redefinition in another
#          file, a name reused in another scope, a multi line
#          assignment - can still pass or fail it unseen. Within
#          the spelling, an unreadable part keeps the finding.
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
    my ( $exact, $related ) = _path_names( $lines, substr( $target, 1 ) );
    my %names = %$exact;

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
        # The launch must run, and must hand the child the
        # chmodded path or a path built from it - a child given
        # no target stages no denial on it, and the real abort
        # child is given the lock file inside the sealed
        # directory, which is why a built path counts.
        my @launches = grep {
            my $before = substr $after, 0, $_->[0];
            $before =~ s/\A[^;]*;//s;
            $before !~ /chmod\s*\(?\s*(?:0o[0-7]+|0[0-7]*)\s*,\s*\$(?:@{[ join '|', map { quotemeta } keys %names ]})\b/
              && _launch_runs( $after, $_->[0], $_->[1] )
              && grep { _arg_carries_path( $_, $related ) } @{ $_->[2] }
        } _script_launches( $after, $script );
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
        my $in_pod = 0;
        for my $j ( $i + 1 .. $#$lines ) {
            my $raw = $lines->[$j];
            if (@skip) {
                shift @skip if _heredoc_end( $raw, $skip[0] );
                next;
            }
            last if _heredoc_end( $raw, $opened->[0] );

            # POD is documentation, not code the child runs: a
            # drop written between =pod and =cut drops nothing.
            if ( $raw =~ /\A=[A-Za-z]/ ) { $in_pod = $raw !~ /\A=cut\b/ ? 1 : 0; next }
            next if $in_pod;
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
            # filesystem op, a system or exec, or a backtick or
            #            qx command - any of them before the verified drop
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
                    && $code =~ /(?:\A|[;{=(!])\s*(?:open|sysopen|opendir|unlink|rename|mkdir|rmdir|truncate|chmod|system|exec|syscall)\b/ )
                || $raw =~ /`|\bqx\s*[({\[\/#!|]/ ) );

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
        # A literal octal mode and one variable target, on one
        # line: 0, 000, 0000 and 0o0 alike. A mode in a variable,
        # a decimal literal, a list of targets and a chmod split
        # over lines are outside what this scanner sees, and the
        # POD below says so rather than claiming the whole suite.
        my ( $mode, $target ) = $lines[$i] =~ /chmod \s* \(? \s* (0o[0-7]+|0[0-7]*) \s* , \s* (\$\w+)/x
          or next;
        $mode = _normalise_mode($mode);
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
                if ( $l =~ /chmod \s* \(? \s* (?:0o[0-7]+|0[0-7]*) \s* , \s* \Q$target\E/x ) { $end = $j - 1; last }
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
        # use filetest 'access' on its own is not a probe either:
        # it changes what a later -r asks, and this scanner does
        # not credit -r in any form. _probe_guard credits the
        # three attempt shapes - skip if open, if (open) with a
        # skip in the block, and a result carried in a variable
        # to a skip - only where the attempt is on the chmodded
        # path, a path built from it, or a sacrificial path the
        # span first denied. The condition may sit on the next
        # line, so none of it is line anchored.
        my $chmod_at = $start == $i ? 0 : length( join "\n", @lines[ $start .. $i - 1 ] ) + 1;
        next if _probe_guard( $span, $target, $chmod_at, \@lines );

        # skip ... if !denial_observable();  - a NAMED probe helper, accepted only
        # when this file actually defines one that denies a path of its own and
        # then attempts an operation on that same path. The name alone is not
        # enough: a helper that tested $>, or opened some other file, would be
        # exactly the defect, wearing a reassuring name.
        if ( $span =~ /\bskip\b .{0,200}? \bif \b .{0,80}? \b(\w+_observable) \s* \(/xs ) {
            my $helper = $1;
            my $whole  = join "\n", @lines;
            if ( $whole =~ /\bsub \s+ \Q$helper\E \s* \{ (.*?) \n \}/xs ) {
                my $body = $1;
                my @body_lines = split /\n/, $body;
                my $real = 0;
                while ( $body =~ /chmod\s*\(?\s*(0o[0-7]+|0[0-7]*)\s*,\s*\$(\w+)/g ) {
                    my ( $at, $denied ) = ( $-[0], $2 );
                    next if !owner_loses( _normalise_mode($1) );
                    my $related = ( _path_names( \@body_lines, $denied ) )[1];
                    my $rest = substr $body, $at;
                    while ( $rest =~ /\b(open|opendir|sysopen)\b/g ) {
                        my $var = _probe_path_var( $rest, $-[1] );
                        $real = 1 if defined $var && $related->{$var};
                    }
                }
                next if $real && $body !~ /\$>/;
            }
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
        # helper requires the chain spelled out in its own
        # comments and the fixture table: the heredoc bound
        # to a child launched unconditionally and handed the
        # path, the drop AND its assertion, and the verified
        # drop before the child's first operation - a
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

is( $total, 0, 'every exercised literal-octal owner-losing chmod denial site in the other test files carries an observable-denial probe or a verified dropped-uid child' )
  or diag(
    "Unguarded denial sites - each removes the owner's access and then asserts,\n"
      . "with nothing checking that the running process can actually be denied.\n"
      . "Under uid 0 with CAP_DAC_OVERRIDE these assertions cannot pass.\n"
      . "Guard with the attempt probe already used in t/103, t/115 and t/95 - a\n"
      . "bare -r, -w or -x is NOT that probe: filetest operators are mode-bit\n"
      . "arithmetic, answer true for uid 0 whatever the mode, and this scan\n"
      . "reports them:\n"
      . "    chmod 0000, \$file or skip 'chmod not honored on this filesystem', 1;\n"
      . "    if ( open my \$probe, '<', \$file ) { close \$probe; skip 'this process can read a mode-0000 file, so the open failure cannot occur', 1; }\n"
      . "The attempt must be on the chmodded path, a path built from it, or a\n"
      . "sacrificial path the same span first denied.\n"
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

Report the places this line scanner can see where a test removes the owner's
read or write access and then asserts on the resulting denial, without first
checking that the running process is capable of being denied. Exactly what is
seen: a one line chmod of a literal octal mode (0, 000, 0000, 0o0 and the rest)
on one variable, in a span that asserts or evals, credited only by an attempt
probe on that path, a path built from it by a one line assignment, or a
sacrificial path the span first denied, by a named observable helper that
denies and then attempts its own path, or by the dropped-uid child shape
below. It is not a proof about arbitrary Perl and does not claim to be fail
closed: a mode in a variable, a decimal literal, a list of chmod targets, a
chmod or assignment split over lines, a goto, an eval string, a redefinition
in another file, a name reused in another scope, and denial staged by other
means than chmod can all pass or fail it unseen. The fixture table in the file
is the exact list of shapes proven, in both directions; the suite total says
no more than that no site in that spelling stands unguarded.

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
    if ( open my $probe, '<', $file ) { close $probe; skip 'this process can read a mode-0000 file, so the open failure cannot occur', 1; }
    like( ( eval { $runner->loop_state('x'); 1 } ? '' : $@ ), qr/Unable to read/, '...' );

Also guarded: a denial staged under a dropped-uid child. Where the operation
under test runs in a spawned child script, the child may drop from uid 0 to a
non-zero uid before it runs, so the denial bites whatever the parent's
privileges. The scan accepts that shape only with the whole chain standing:
the heredoc is bound to the launched child through its write target (the
variable the heredoc is written to is the program the chmod's span launches),
the launch stands unconditional after the chmod and hands the child the
chmodded path or a path built from it, the parent does not touch that path or
an exact alias of it outside the launch, the drop itself is asserted (the
setuid checked on its own statement, and the effective uid compared against
the target afterwards), and the verified drop stands before the child's first
method call, defined-sub call, filesystem operation, system, exec or command,
so the denial is in force before the operation it guards. A drop nobody
verified, a drop in a script nothing launches, in POD, a string or a nested
heredoc, a child given no target, a launch in a conditional block, or a drop
that lands after the operation, is still reported.

Unguarded, and reported:

    chmod 0000, $file or die "Unable to chmod $file: $!";
    like( ( eval { $runner->loop_state('x'); 1 } ? '' : $@ ), qr/Unable to read/, '...' );

=cut
