#!/usr/bin/env perl

use strict;
use warnings;

use File::Find qw(find);
use File::Spec;
use Test::More;

# Issue 644, road b: PPI where PPI is available, a named regex
# fallback where it is not, and the guard never absent. Both engines
# feed one token judge, so a call shape is judged by the same rules
# either way; the engines differ only in how honestly they can cut
# the source into tokens. PPI cuts structure (multi-line literals,
# split arrows, regex literals, heredocs) and dies loudly on source
# it cannot complete. The fallback is a sequential lexer, not line
# masking: comments, POD, DATA, strings, quote-like literals,
# regexes and heredocs are consumed whole in order, so an apostrophe
# in a double-quoted string or a hash in a substitution cannot hide
# the rest of a line. Its named limits stand in the POD below.
#
# Tokens alone would regress catches the old guard had, so literal
# content that Perl executes is judged as code in both engines:
# unescaped ${...} and @{...} interpolation, regex (?{...}) blocks,
# a substitution replacement under /e, and a literal string eval.
# A plain ${name} is a variable, never a call.

my %PAIRED = ( '(' => ')', '{' => '}', '[' => ']', '<' => '>' );
my %WORD_OP = map { $_ => 1 } qw(and or xor eq ne lt gt le ge cmp isa);
my %EXPECT_TERM_WORD = map { $_ => 1 } qw(
  return if unless while until for foreach given when split grep map
  sort print say die warn eval not my our local state use require do
  defined undef exists delete scalar keys values push pop shift
  unshift splice join reverse chomp length substr index sprintf
  printf open close system exec exit sleep int abs ref bless
  wantarray caller test
);

# ---- executable content inside literals -------------------------------

sub _balanced_braces {
    my ( $text, $i ) = @_;    # $i at the opening brace
    my $depth = 0;
    my $start = $i + 1;
    while ( $i < length $text ) {
        my $c = substr( $text, $i, 1 );
        if ( $c eq '\\' ) { $i += 2; next }
        if ( $c eq q{'} || $c eq q{"} ) {
            my $quote = $c;
            ++$i;
            while ( $i < length $text ) {
                my $d = substr( $text, $i, 1 );
                if ( $d eq '\\' ) { $i += 2; next }
                ++$i;
                last if $d eq $quote;
            }
            next;
        }
        if ( $c eq '{' ) { ++$depth }
        elsif ( $c eq '}' ) {
            --$depth;
            return ( substr( $text, $start, $i - $start ), $i + 1 ) if $depth == 0;
        }
        ++$i;
    }
    return ( substr( $text, $start ), length $text );
}

sub _line_at {
    my ( $text, $offset, $line ) = @_;
    my $before = substr( $text, 0, $offset );
    return $line + ( $before =~ tr/\n// );
}

# Unescaped ${...} / @{...} whose content is not a plain variable
# name is code Perl runs while building the string.
sub _interpolation_code {
    my ( $text, $line ) = @_;
    my @snippets;
    my $i = 0;
    while ( $i < length $text ) {
        my $c = substr( $text, $i, 1 );
        if ( $c eq '\\' ) { $i += 2; next }
        if ( ( $c eq '$' || $c eq '@' ) && substr( $text, $i + 1, 1 ) eq '{' ) {
            my ( $code, $end ) = _balanced_braces( $text, $i + 1 );
            if ( $code !~ /\A\s*(?:[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*|\^.|.)\s*\z/s ) {
                push @snippets, [ $code, _line_at( $text, $i, $line ) ];
            }
            $i = $end;
            next;
        }
        ++$i;
    }
    return @snippets;
}

# Regex pattern content: (?{...}) and (??{...}) blocks are code,
# and interpolation inside a pattern runs too. The rest of a
# pattern is not code, however it is spelled.
sub _pattern_code {
    my ( $text, $line ) = @_;
    my @snippets;
    my $i = 0;
    while ( $i < length $text ) {
        my $c = substr( $text, $i, 1 );
        if ( $c eq '\\' ) { $i += 2; next }
        if ( substr( $text, $i, 5 ) =~ /\A\(\?\??\{/ ) {
            my $brace = $i + $+[0] - 1;
            my ( $code, $end ) = _balanced_braces( $text, $brace );
            push @snippets, [ $code, _line_at( $text, $i, $line ) ];
            $i = $end;
            next;
        }
        ++$i;
    }
    return ( @snippets, _interpolation_code( $text, $line ) );
}

# ---- the fallback lexer ----------------------------------------------
# One sequential pass. Every literal is consumed whole where it
# stands, so nothing inside one can be mistaken for code and no
# masking step can eat code that follows it.

# A close brace ends a statement only where its opening brace
# opened one: a control or subroutine block, an else, a bare
# block. A subscript, a hashref, and a do, eval, grep, map or
# sort block are expressions, so a slash after one is division.
sub _statement_close {
    my ($tokens) = @_;
    my $close = $tokens->[-1];
    return $close->{_statement} if defined $close->{_statement};
    my $depth = 0;
    my $open;
    for ( my $i = $#{$tokens} ; $i >= 0 ; --$i ) {
        my $content = $tokens->[$i]{content};
        if    ( $content eq '}' ) { ++$depth }
        elsif ( $content eq '{' ) { $open = $i, last if --$depth == 0 }
    }
    my $statement = 0;
    if ( defined $open ) {
        my $before = $open > 0 ? $tokens->[ $open - 1 ] : undef;
        if ( !$before || $before->{content} =~ /\A[;{}]\z/ ) {
            $statement = 1;
        }
        elsif ( $before->{type} eq 'word'
            && $before->{content} !~ /\A(?:do|eval|grep|map|sort)\z/ )
        {
            $statement = 1 if $before->{content} =~ /\A(?:else|try|finally)\z/;
            for ( my $i = $open - 1 ; $i >= 0 && !$statement ; --$i ) {
                last if $tokens->[$i]{content} =~ /\A[;{}]\z/;
                $statement = 1
                  if $tokens->[$i]{type} eq 'word' && $tokens->[$i]{content} eq 'sub';
            }
        }
        elsif ( $before->{content} eq ')' ) {
            my $parens = 0;
            my $start;
            for ( my $i = $open - 1 ; $i >= 0 ; --$i ) {
                my $content = $tokens->[$i]{content};
                if    ( $content eq ')' ) { ++$parens }
                elsif ( $content eq '(' ) { $start = $i, last if --$parens == 0 }
            }
            for ( my $i = ( $start // 0 ) - 1 ; $i >= 0 && !$statement ; --$i ) {
                last if $tokens->[$i]{content} =~ /\A[;{}]\z/;
                $statement = 1
                  if $tokens->[$i]{type} eq 'word'
                  && $tokens->[$i]{content}
                  =~ /\A(?:if|elsif|unless|while|until|for|foreach|given|when|sub)\z/;
            }
        }
    }
    return $close->{_statement} = $statement;
}

sub _expect_term {
    my ($tokens) = @_;
    my $p = @{$tokens} ? $tokens->[-1] : undef;
    return 1 if !$p;
    return 1 if $p->{type} eq 'op';
    return _statement_close($tokens) if $p->{type} eq 'struct' && $p->{content} eq '}';
    return 1 if $p->{type} eq 'struct' && $p->{content} =~ /\A[(\[{;,]\z/;
    return 1 if $p->{type} eq 'word'
      && ( $EXPECT_TERM_WORD{ $p->{content} } || $p->{content} =~ /\A(?:CORE::|::)?eval\z/ );
    return 0;
}

sub _lex {
    my ( $text, $line ) = @_;
    $line //= 1;
    my @tokens;
    my @heredocs;
    pos($text) = 0;

    my $emit = sub { push @tokens, { type => $_[0], content => $_[1], line => $_[2], %{ $_[3] || {} } } };
    my $prev = sub { @tokens ? $tokens[-1] : undef };

    my $expect_term = sub { _expect_term( \@tokens ) };
    my $consume_to = sub {
        my ($end) = @_;
        my $chunk = substr( $text, pos($text), $end - pos($text) );
        $line += ( $chunk =~ tr/\n// );
        pos($text) = $end;
        return $chunk;
    };

    # Consume a delimited section whose opening delimiter is at pos.
    # Returns the content between the delimiters.
    my $scan_delimited = sub {
        my ($is_regex) = @_;
        my $open  = substr( $text, pos($text), 1 );
        my $close = $PAIRED{$open} // $open;
        my $i     = pos($text) + 1;
        my $start = $i;
        my $depth = 0;
        my $class = 0;
        while ( $i < length $text ) {
            my $c = substr( $text, $i, 1 );
            if ( $c eq '\\' ) { $i += 2; next }
            if ($is_regex) {
                if ( $c eq '[' && !$class ) { $class = 1; ++$i; next }
                if ( $c eq ']' && $class )  { $class = 0; ++$i; next }
            }
            if ( !$class ) {
                if ( $PAIRED{$open} && $c eq $open ) { ++$depth }
                elsif ( $c eq $close ) {
                    if ( $depth == 0 ) {
                        my $content = substr( $text, $start, $i - $start );
                        $consume_to->( $i + 1 );
                        return $content;
                    }
                    --$depth;
                }
            }
            ++$i;
        }
        my $content = substr( $text, $start );
        $consume_to->( length $text );
        return $content;
    };

    my $modifiers = sub {
        return $text =~ /\G([a-z]*)/gc ? $1 : q{};
    };

    my $literal = sub {
        my ( $kind, $content, $at, $snippets ) = @_;
        $emit->( 'literal', $kind, $at,
            { kind => $kind, body => $content, snippets => $snippets || [] } );
    };

    while ( pos($text) < length $text ) {
        my $at_line_start = pos($text) == 0 || substr( $text, pos($text) - 1, 1 ) eq "\n";
        if ($at_line_start) {
            last if substr( $text, pos($text), 16 ) =~ /\A__(?:DATA|END)__\b/;
            if ( substr( $text, pos($text), 16 ) =~ /\A=[A-Za-z]/ ) {
                # POD, whole, to its =cut line or the end of the file.
                while ( pos($text) < length $text ) {
                    my $eol = index( $text, "\n", pos($text) );
                    $eol = length($text) - 1 if $eol < 0;
                    my $chunk = $consume_to->( $eol + 1 );
                    last if $chunk =~ /\A=cut\b/;
                }
                next;
            }
        }

        my $c = substr( $text, pos($text), 1 );

        if ( $c =~ /\s/ ) {
            my $was_newline = $c eq "\n";
            $consume_to->( pos($text) + 1 );
            if ( $was_newline && @heredocs ) {
                for my $hd (@heredocs) {
                    $hd->{body_line} = $line;
                    my $body = q{};
                    while ( pos($text) < length $text ) {
                        my $eol = index( $text, "\n", pos($text) );
                        $eol = length($text) - 1 if $eol < 0;
                        my $chunk = $consume_to->( $eol + 1 );
                        my $bare  = $chunk;
                        $bare =~ s/\r?\n\z//;
                        $bare =~ s/\A\s+// if $hd->{squiggly};
                        last if $bare eq $hd->{terminator};
                        $body .= $chunk;
                    }
                    $hd->{body} = $body;
                    $hd->{snippets} = $hd->{interp}
                      ? [ _interpolation_code( $body, $hd->{body_line} ) ]
                      : [];
                }
                @heredocs = ();
            }
            next;
        }
        if ( $c eq '#' ) {
            my $eol = index( $text, "\n", pos($text) );
            pos($text) = $eol < 0 ? length $text : $eol;
            next;
        }

        my $at = $line;

        # Heredoc, only where a term stands: a shift keeps its operator.
        if ( $c eq '<' && $expect_term->()
            && substr( $text, pos($text), 128 ) =~ /\A<<(~)?[ \t]*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"|`([A-Za-z_]\w*)`|([A-Za-z_]\w*))/ )
        {
            my ( $squiggly, $single, $double, $command, $bare ) = ( $1, $2, $3, $4, $5 );
            $consume_to->( pos($text) + $+[0] );
            $literal->( 'heredoc', q{}, $at, [] );
            my $token = $tokens[-1];
            $token->{terminator} = $single // $double // $command // $bare;
            $token->{squiggly}   = $squiggly ? 1 : 0;
            $token->{interp}     = $single ? 0 : 1;
            push @heredocs, $token;
            next;
        }

        # Plain strings.
        if ( $c eq q{'} || $c eq q{"} || $c eq '`' ) {
            my $body = $scan_delimited->(0);
            $literal->( 'string', $body, $at,
                $c eq q{'} ? [] : [ _interpolation_code( $body, $at ) ] );
            next;
        }

        # A regex where a term stands; division and defined-or elsewhere.
        if ( $c eq '/' && $expect_term->() ) {
            my $body = $scan_delimited->(1);
            $modifiers->();
            $literal->( 'regex', $body, $at, [ _pattern_code( $body, $at ) ] );
            next;
        }

        # Words, and the quote-like literals that start with one.
        if ( $text =~ /\G(::[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*|[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*)/gc ) {
            my $word = $1;
            my $p    = $prev->();
            my $d    = substr( $text, pos($text), 1 );
            # Perl takes any punctuation as a quote delimiter, equals,
            # semicolon, comma and the closing shapes included. The
            # one spelling that is not a delimiter is the fat comma
            # after a bareword key: {q=>1} names a key, it quotes nothing.
            if (   $word =~ /\A(?:q|qq|qx|qw|qr|m|s|tr|y)\z/
                && length $d
                && index( "#/({[<!|:~^%&*+-.?\@\$\"'`\\=;,)\]}>", $d ) >= 0
                && !( $d eq '=' && substr( $text, pos($text) + 1, 1 ) eq '>' )
                && !( $p && $p->{content} eq '->' )
                && !( $p && $p->{type} eq 'word' && $p->{content} =~ /\A(?:sub|package|goto)\z/ )
                && ( $expect_term->() || ( $p && $p->{type} eq 'word' ) ) )
            {
                if ( $word eq 's' || $word eq 'tr' || $word eq 'y' ) {
                    my $first = $scan_delimited->( $word eq 's' ? 1 : 0 );
                    if ( $PAIRED{$d} ) {
                        $text =~ /\G[ \t]*/gc;
                    }
                    else {
                        pos($text) = pos($text) - 1;    # the shared delimiter opens part two
                    }
                    my $second_line = $line;
                    my $second      = $scan_delimited->(0);
                    my $mods        = $modifiers->();
                    my @snippets;
                    if ( $word eq 's' ) {
                        @snippets = _pattern_code( $first, $at );
                        push @snippets,
                          $mods =~ /e/
                          ? [ $second, $second_line ]
                          : _interpolation_code( $second, $second_line );
                    }
                    $literal->( $word eq 's' ? 'regex' : 'words', $first, $at, \@snippets );
                }
                elsif ( $word eq 'm' || $word eq 'qr' ) {
                    my $body = $scan_delimited->(1);
                    $modifiers->();
                    $literal->( 'regex', $body, $at, [ _pattern_code( $body, $at ) ] );
                }
                elsif ( $word eq 'qw' ) {
                    my $body = $scan_delimited->(0);
                    $literal->( 'words', $body, $at, [] );
                }
                else {
                    my $body = $scan_delimited->(0);
                    $literal->( 'string', $body, $at,
                        $word eq 'q' ? [] : [ _interpolation_code( $body, $at ) ] );
                }
                next;
            }
            if ( $WORD_OP{$word} || $word eq 'not' || ( $word eq 'x' && !$expect_term->() ) ) {
                $emit->( 'op', $word, $at );
            }
            else {
                $emit->( 'word', $word, $at );
            }
            next;
        }

        # Sigils and symbols.
        if ( $c =~ /[\$\@\%\&*]/ ) {
            my $rest = substr( $text, pos($text), 200 );
            if ( $c eq '%' && !$expect_term->() ) {
                $text =~ /\G(%=|%)/gc;
                $emit->( 'op', $1, $at );
                next;
            }
            if ( $c eq '*' && !$expect_term->() ) {
                $text =~ /\G(\*\*=|\*\*|\*=|\*)/gc;
                $emit->( 'op', $1, $at );
                next;
            }
            if ( $c eq '&' && $rest =~ /\A(&&|&=)/ ) {
                $consume_to->( pos($text) + length $1 );
                $emit->( 'op', $1, $at );
                next;
            }
            if ( $rest =~ /\A(\$#(?:[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*)?|\$\^(?:[A-Za-z]|\{[^}]*\})|\$\d+|[\$\@\%\&*][A-Za-z_]\w*(?:::[A-Za-z_]\w*)*|[\@\%]\^[A-Za-z])/ )
            {
                $consume_to->( pos($text) + length $1 );
                $emit->( 'symbol', $1, $at );
                next;
            }
            if ( $c eq '$' && $rest =~ /\A(\$[^A-Za-z0-9_\s{\$])/ ) {
                $consume_to->( pos($text) + length $1 );
                $emit->( 'symbol', $1, $at );
                next;
            }
            if ( $rest =~ /\A([\@][+\-!])/ ) {
                $consume_to->( pos($text) + length $1 );
                $emit->( 'symbol', $1, $at );
                next;
            }
            # A dereference sigil before a brace or another sigil, or a
            # bare operator: what follows is ordinary code.
            $consume_to->( pos($text) + 1 );
            $emit->( 'op', $c, $at );
            next;
        }

        if ( $text =~ /\G(0[xX][0-9a-fA-F_]+|0[bB][01_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?|\.\d+(?:[eE][+-]?\d+)?)/gc ) {
            $emit->( 'literal', 'number', $at, { kind => 'number', body => $1, snippets => [] } );
            next;
        }
        if ( $c =~ /[()\[\]{};,]/ ) {
            $consume_to->( pos($text) + 1 );
            $emit->( 'struct', $c, $at );
            next;
        }
        if ( $text =~ /\G(<=>|\*\*=|\/\/=|\|\|=|&&=|<<=|>>=|\.\.\.|=>|=~|!~|->|\+\+|--|<<|>>|<=|>=|==|!=|\*\*|\/\/|\|\||&&|\.\.|\+=|-=|\*=|\/=|%=|\.=|&=|\|=|\^=|=|<|>|\+|-|\*|\/|%|!|~|\?|:|\.|\\|\||&|\^)/gc )
        {
            $emit->( 'op', $1, $at );
            next;
        }
        $consume_to->( pos($text) + 1 );
        $emit->( 'op', $c, $at );
    }
    return \@tokens;
}

# ---- the PPI engine ---------------------------------------------------
# PPI cuts the structure; each literal it finds is then read by the
# same literal rules as the fallback, so interpolation, regex code
# blocks and string eval are judged identically.

sub _ppi_tokens {
    my ( $path, $source ) = @_;
    my $doc = PPI::Document->new( \$source, readonly => 1 );
    die "PPI could not parse '$path'\n" if !$doc;
    # An unclosed structure is unparseable source. The document as a
    # whole is not the judge: PPI also calls a DATA section and a
    # prototype declaration incomplete, and both are ordinary Perl.
    my $structures = $doc->find('PPI::Structure') || [];
    die "PPI could not complete '$path': unparseable source is never a clean scan\n"
      if grep { !$_->complete } @{$structures};
    my @tokens;
    my @line_start = (0);
    push @line_start, pos($source) while $source =~ /\n/g;
    my $offset_of = sub {
        my $location = $_[0]->location or return undef;
        return $line_start[ $location->[0] - 1 ] + $location->[1] - 1;
    };
    my $skip_until = 0;
    for my $t ( $doc->tokens ) {
        if ($skip_until) {
            my $at = $offset_of->($t);
            next if defined $at && $at < $skip_until;
            $skip_until = 0;
        }
        my $class = ref $t;
        next if $class =~ /::(?:Whitespace|Comment|Pod|Data|End|Separator)\z/;
        my $content = $t->content;

        # PPI reads a regex standing after a statement block as
        # division: if (1) { } /fork()/; arrives as operators and a
        # word. A slash where a term stands is a regex in Perl, so it
        # is re-read from the source at its own offset by the same
        # lexer rules, and the PPI tokens inside it are skipped. A
        # slash after a subscript or an expression block is division
        # and never reaches this.
        if ( $class eq 'PPI::Token::Operator' && $content eq '/' && _expect_term( \@tokens ) ) {
            my $at = $offset_of->($t);
            if ( defined $at && substr( $source, $at, 1 ) eq '/' ) {
                my $line  = $t->location->[0];
                my $lexed = _lex( substr( $source, $at ), $line );
                if ( @{$lexed} && $lexed->[0]{type} eq 'literal' && $lexed->[0]{kind} eq 'regex' ) {
                    my $end = $at + 2 + length $lexed->[0]{body};
                    $end += length $1 if substr( $source, $end ) =~ /\A([a-z]*)/;
                    $skip_until = $end;
                    push @tokens, $lexed->[0];
                    next;
                }
            }
        }
        # A location is read only for a token that can be named in a
        # call, but what can be named is the code a token carries,
        # not the spelling of the token itself: a heredoc opener
        # never spells what its body runs, so gating on the opener
        # alone reported every heredoc body near line 1 however
        # deep it stood. The body decides, as the fallback's own
        # body line always did.
        my $heredoc = $class eq 'PPI::Token::HereDoc' ? join q{}, $t->heredoc : undef;
        my $located = ( $content =~ /fork|eval/ || ( defined $heredoc && $heredoc =~ /fork|eval/ ) )
          ? $t->location
          : undef;
        my $line = $located ? $located->[0] : 1;
        if ( defined $heredoc ) {
            my $body = $heredoc;
            push @tokens,
              { type => 'literal', content => 'heredoc', line => $line, kind => 'heredoc',
                body => $body, body_line => $line + 1,
                snippets => $content =~ /\A<<~?\s*'/ ? []
                : [ _interpolation_code( $body, $line + 1 ) ] };
        }
        elsif ( $class =~ /::(?:Quote|QuoteLike|Regexp)(?:::|\z)/ && $class !~ /Readline/ ) {
            my $lexed = _lex( $content, $line );
            if ( @{$lexed} && $lexed->[0]{type} eq 'literal' ) {
                push @tokens, $lexed->[0];
            }
            else {
                push @tokens,
                  { type => 'literal', content => 'string', line => $line,
                    kind => 'string', body => $content, snippets => [] };
            }
        }
        elsif ( $class eq 'PPI::Token::Word' ) {
            push @tokens, { type => 'word', content => $content, line => $line };
        }
        elsif ( $class eq 'PPI::Token::Symbol' || $class eq 'PPI::Token::Magic' ) {
            push @tokens, { type => 'symbol', content => $content, line => $line };
        }
        elsif ( $class eq 'PPI::Token::Structure' ) {
            push @tokens, { type => 'struct', content => $content, line => $line };
        }
        elsif ( $class eq 'PPI::Token::Operator' || $class eq 'PPI::Token::Cast' ) {
            push @tokens,
              { type => $content eq ',' ? 'struct' : 'op', content => $content, line => $line };
        }
        elsif ( $class eq 'PPI::Token::Label' ) {
            push @tokens, { type => 'struct', content => ';', line => $line };
        }
        else {
            push @tokens,
              { type => 'literal', content => 'number', line => $line,
                kind => 'number', body => $content, snippets => [] };
        }
    }
    return \@tokens;
}

# ---- one judge for both engines ---------------------------------------

# A bareword is a name, not the builtin it spells, where the tokens
# around it make it one: a method, a declaration, a hash key, a
# label, or a subscript or plain variable brace. One judge for fork
# and eval alike, so a method named eval holds an ordinary literal
# (whose interpolation is still judged) and never runs its body.
sub _named_word {
    my ( $tokens, $i ) = @_;
    my $prev = $i > 0           ? $tokens->[ $i - 1 ] : undef;
    my $next = $i < $#{$tokens} ? $tokens->[ $i + 1 ] : undef;
    return 1 if $prev && $prev->{content} eq '->';
    return 1 if $prev && $prev->{type} eq 'word'
      && $prev->{content} =~ /\A(?:sub|package|goto|last|next|redo)\z/;
    return 1 if $next && $next->{content} eq '=>';
    # A label stands where a statement stands, after a block
    # close included; a ternary colon always has its question
    # mark before the bareword, never a statement boundary.
    return 1 if $next && $next->{content} eq ':'
      && ( !$prev || $prev->{content} =~ /\A[;{}]\z/ );
    if ( $prev && $prev->{content} eq '{' && $next && $next->{content} eq '}' ) {
        my $before = $i > 1 ? $tokens->[ $i - 2 ] : undef;
        return 1 if $before
          && ( $before->{type} eq 'symbol'
            || $before->{content} =~ /\A(?:->|\]|\}|\)|\$|\@|\%|\&|\*)\z/ );
    }
    return 0;
}

sub _judge {
    my ( $tokens, $path, $calls, $depth ) = @_;
    return if $depth > 8;
    my %consumed;
    for my $i ( 0 .. $#{$tokens} ) {
        my $t = $tokens->[$i];

        # A literal string eval runs its body as code. A block eval is
        # ordinary code already, and a variable eval is a named residual.
        if ( $t->{type} eq 'word' && $t->{content} =~ /\A(?:CORE::|::)?eval\z/
            && !_named_word( $tokens, $i ) ) {
            my $j = $i + 1;
            ++$j
              while $j <= $#{$tokens} && $tokens->[$j]{content} =~ /\A[(+]\z/;
            if ( $j <= $#{$tokens}
                && $tokens->[$j]{type} eq 'literal'
                && $tokens->[$j]{kind} =~ /\A(?:string|heredoc)\z/ )
            {
                $consumed{$j} = 1;
                _judge( _lex( $tokens->[$j]{body}, $tokens->[$j]{body_line} // $tokens->[$j]{line} ),
                    $path, $calls, $depth + 1 );
            }
            next;
        }
        if ( $t->{type} eq 'literal' ) {
            if ( !$consumed{$i} ) {
                for my $snippet ( @{ $t->{snippets} || [] } ) {
                    _judge( _lex( $snippet->[0], $snippet->[1] ), $path, $calls, $depth + 1 );
                }
            }
            next;
        }

        my $prev = $i > 0           ? $tokens->[ $i - 1 ] : undef;
        my $next = $i < $#{$tokens} ? $tokens->[ $i + 1 ] : undef;

        if ( $t->{type} eq 'symbol' && $t->{content} =~ /\A&(?:CORE::)?fork\z/ ) {
            # &fork and &fork() call it, \&fork aliases it into a
            # coderef someone can call later, so both are uses and
            # both are caught on purpose (t/1206 coderef alias cell
            # wants it caught); only a question about the
            # subroutine is not a use of it.
            next if $prev && $prev->{type} eq 'word'
              && $prev->{content} =~ /\A(?:defined|exists|undef)\z/;
            push @{$calls}, "$path:$t->{line}";
            next;
        }
        if ( $t->{type} eq 'symbol' && $t->{content} =~ /\A\*(?:CORE::)?fork\z/ ) {
            push @{$calls}, "$path:$t->{line}"
              if $next && $next->{content} eq '{';
            next;
        }
        next unless $t->{type} eq 'word' && $t->{content} =~ /\A(?:CORE::|::)?fork\z/;

        next if _named_word( $tokens, $i );
        push @{$calls}, "$path:$t->{line}";
    }
    return;
}

# ---- the guard --------------------------------------------------------

my $have_ppi = eval { require PPI; require PPI::Document; 1 } ? 1 : 0;

my @source_files;
find(
    {
        no_chdir => 1,
        wanted   => sub {
            return unless -f $_;
            return unless /\.(?:pm|pl|t)\z/;
            return if /(?:^|[\\\/])246-no-direct-perl-fork\.t\z/;
            push @source_files, $_;
        },
    },
    qw(lib t),
);

# Progress inside the loop, proof 1300: the scan printed nothing
# until it ended and met the no-output failsafe twice with zero
# not-ok under load. The engine is named before the first file,
# then count-based progress at least every 10 files - deterministic
# on any box, and far inside any silence bound even loaded. Proof
# 1304: these must be real ok results, never TAP comments - the
# Unix proof formatter strips every comment and plan line, so note
# progress was invisible to the failsafe and the VM died silent
# again with zero not-ok. A single file whose parse alone outlasts
# a bound would still trip it; that limit stands in the POD.
ok( @source_files > 0,
    $have_ppi ? 'engine: PPI' : 'engine: regex fallback' );

my @fork_calls;
my $done = 0;
for my $path ( sort @source_files ) {
    open my $source_fh, '<', $path
      or die "Unable to read Perl source '$path': $!";
    local $/;
    my $source = <$source_fh>;
    close $source_fh or die "Unable to close Perl source '$path': $!";
    $source = q{} unless defined $source;
    my $tokens = $have_ppi ? _ppi_tokens( $path, $source ) : _lex( $source, 1 );
    _judge( $tokens, $path, \@fork_calls, 0 );
    $done++;
    ok( $done <= @source_files,
        "progress: $done of " . scalar(@source_files) . ' files' )
      if $done % 10 == 0 || $done == @source_files;
}

ok( $done == @source_files, 'scanned ' . scalar(@source_files) . ' files' );

is_deeply( \@fork_calls, [], 'no direct Perl fork calls remain in lib or tests' )
  or diag "Remaining call sites:\n  " . join( "\n  ", @fork_calls );

my %stale_fork_claims = (
    'lib/Developer/Dashboard/CollectorRunner.pm' => qr/
        newly\ forked\ collector\ pid
        |start_loop\ fork\ a\ duplicate
        |before\ any\ fork
        |fork-timing\ risk
        |parent\ records\ the\ forked\ pid
        |fork\ another\ loop
        |freshly\ forked\ child
    /ix,
    't/153-collector-loop-accumulation.t' => qr/start_loop\ is\ a\ plain\ fork/i,
    't/lib/Local/CollectorFixture.pm' => qr/
        forked\ fixture\ child
        |after\ the\ fork
        |fork\ the\ child
        |forks\ a\ stand-in
    /ix,
);

for my $path ( sort keys %stale_fork_claims ) {
    open my $source_fh, '<', $path
      or die "Unable to read Perl source '$path': $!";
    local $/;
    my $source = <$source_fh>;
    close $source_fh or die "Unable to close Perl source '$path': $!";
    unlike( $source, $stale_fork_claims{$path}, "$path does not describe migrated process launch as Perl fork" );
}

done_testing;

__END__

=head1 NAME

t/246-no-direct-perl-fork.t - enforce GoRoutine process migration

=head1 PURPOSE

Scans repository-owned Perl modules, scripts and tests for executable direct
C<fork> calls, in every ordinary spelling: parenthesised or bareword, in a
condition, arithmetic, a list or a hash value, C<CORE::> and ampersand
forms, literal string eval, string interpolation that runs code, regex
C<(?{...})> blocks and a substitution replacement under C</e>. The migration
target is GoRoutine's native routine or process API, selected according to
whether the behavior needs a thread or an OS process.

=head1 WHY IT EXISTS

This project must not retain platform-specific direct Perl C<fork()> paths
after integrating GoRoutine. A source-level guard makes that requirement
visible in ordinary test runs rather than relying on a manual search.

Issue 644 replaced line regex masking, which both missed real calls
(apostrophes inside double quotes, a hash inside a substitution, a bareword
with no parentheses) and rejected harmless text (trailing comments, escaped
interpolation, a literal in a block eval, a DATA section). Road b: PPI
parses the source where PPI is available, and a named sequential lexer is
the fallback where it is not, so the guard is never absent and never claims
a parser it did not run. The output names exactly one engine and the exact
number of files scanned. No test dependency was added: a leg without PPI
still gates every ordinary shape, and t/1206 skips its structure-only cells
there by name rather than counting them as passes.

=head1 WHEN TO USE

Run after changing asynchronous runtime code, subprocess helpers, test
fixtures, or GoRoutine integration. Any reported location must be migrated
without weakening the behavior assertions in its surrounding test.

=head1 HOW TO USE

  d2 docker compose exec dev prove -lv t/246-no-direct-perl-fork.t

The scanner visits every C<.pm>, C<.pl> and C<.t> file under C<lib/> and
C<t/> except itself. Comments, POD, DATA and END sections, strings,
quote-like literals, regex patterns, word lists and heredoc bodies are not
code; variables, method names, other packages, hash keys, labels and
declarations are not calls. Content Perl executes inside a literal is
judged as code. Under PPI, source the parser cannot complete fails loudly
instead of scanning clean. Separate assertions also reject obsolete
fork-based descriptions in the collector supervisor and its process-backed
test fixture.

Named limits, not claimed: string eval through a variable or
concatenation, a call spelled by concatenation or reached through a symbol
table at runtime, C<CORE::GLOBAL::fork> replacement (a test seam, not a
call), and, in the fallback only, shapes that need real structure such
as a method arrow split across lines or a regex literal standing where
a term cannot be told from division. A bareword in a hash slice is not
a key: C<@h{fork,other}> and C<@h{other,fork}> both carry a real fork
op in Perl's own optree, so both are calls here; only the single
subscript C<$h{fork}> autoquotes. PPI Unknown tokens inside otherwise
complete source are not judged. Parsing the whole corpus with PPI
takes minutes, not seconds; the fallback is fast.

=head1 WHAT USES IT

The distribution's test harness runs this guard as part of its normal suite,
and t/1206-issue644-fork-scanner.t judges it shape by shape under both
engines. It complements lifecycle-specific parity tests; it does not prove
process semantics by itself.

=head1 EXAMPLES

Run the source guard in Docker:

  d2 docker compose exec dev prove -lv t/246-no-direct-perl-fork.t

Run it with the current process integration contracts:

  d2 docker compose exec dev prove -lv t/232-goroutine-process.t t/246-no-direct-perl-fork.t

=cut
