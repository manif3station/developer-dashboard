#!/usr/bin/env perl

use strict;
use warnings;

use File::Find qw(find);
use File::Spec;
use FindBin qw($Bin);
use Test::More;

# Issue 595, family B and the wording half of I (ruling 19 Dec 2026):
# the WebSocket companion is a process, so the product is fully
# threadless. That claim is only as good as a census that can see a
# plain go() however it is ordinarily spelled, so this file carries
# its own scanner and judges the scanner first, probe by probe,
# before it judges the repository. A grep that greens on nothing
# proves nothing.
#
# Why not PPI, as t/1206 road b uses where it loads? PPI is not a
# dependency of this distribution (dist.ini skips it), and the
# deciding leg for 595 is the threadless Mac. A census that skipped
# or weakened itself where PPI is absent would be absent exactly
# where it matters, so the engine here is one self-contained
# sequential lexer, in the t/246 fallback shape: POD, DATA,
# comments, strings, quote-like literals, regexes and heredocs are
# consumed whole in order, and literal content Perl executes (a
# literal string eval, unescaped interpolation, a substitution
# replacement under /e, a regex code block) is fed back through
# the same judge. Its named limits stand in the POD below.
#
# The classification is GoRoutine's own, read from sub go at this
# master, not invented here: a call is triggered when repeat is
# true or any of after, every, readable, writable, pid is defined;
# everything else, an empty hash, an unknown key, an undefined
# trigger and a false repeat included, takes the plain engine road
# and needs interpreter threads. Options the scanner cannot prove
# (a variable hash, a spread with no literal trigger) are faults,
# not passes: product code that wants a trigger spells it where
# the census can see it.
#
# Names judged: bare go anywhere in product code (the product
# defines no go of its own outside GoRoutine.pm, a cell below, so
# import-tracking would only add roads a call could hide on),
# Developer::Dashboard...::go in any package under the product
# (an imported go leaks as that package's ::go), main::go, and
# the plain roads by their private names, _go_call and _eng_go.
# Plain Exporter cannot rename an export (checked live: a
# go => { -as => ... } import dies as not exported), so the alias
# roads that exist are a glob or a coderef, and taking either is a
# fault by itself: once go stands behind another name no census
# can judge its calls. GoRoutine.pm itself is exempt as the API
# definition, and a premise cell proves the exemption is
# load-bearing by showing the scanner faults inside it.

my $repo = File::Spec->catdir( $Bin, File::Spec->updir );

my %PAIRED = ( '(' => ')', '{' => '}', '[' => ']', '<' => '>' );
my %EXPECT_TERM_WORD = map { $_ => 1 } qw(
  return if unless while until elsif for foreach given when split
  grep map sort print say die warn eval not my our local state use
  require do defined undef exists delete scalar keys values push
  pop shift unshift splice join reverse chomp length substr index
  sprintf printf open close system exec exit sleep int abs ref
  bless wantarray caller and or xor eq ne lt gt le ge cmp isa test
);
my @TRIGGERS = qw(after every readable writable pid);

# ---- the lexer -----------------------------------------------------
# Tokens: word, string, var, num, regex, punct, each with its line.
# A string carries whether it interpolates; a literal that holds
# code Perl runs carries that code as snippets for the judge.

sub _expect_term {
    my ($tokens) = @_;
    return 1 if !@{$tokens};
    my $p = $tokens->[-1];
    return $EXPECT_TERM_WORD{ $p->{v} } ? 1 : 0 if $p->{t} eq 'word';
    return 0 if $p->{t} ne 'punct';
    return 0 if $p->{v} =~ /\A(?:\)|\]|}|\+\+|--)\z/;
    return 1;
}

sub _lex {
    my ($src) = @_;
    my @tokens;
    my @errors;
    my @heredocs;
    my $pos  = 0;
    my $line = 1;
    my $len  = length $src;
    my $emit = sub { push @tokens, { t => $_[0], v => $_[1], line => $_[2], %{ $_[3] || {} } } };
    my $count_nl = sub { my ($s) = @_; $line += ( $s =~ tr/\n// ); return $s };

    # Consume a delimited section whose opening delimiter is at $pos.
    # In a pattern, a character class hides the delimiter. Returns
    # the content, or undef with an error recorded: unterminated
    # source is loud, never a clean scan.
    my $scan_delimited = sub {
        my ($pattern) = @_;
        my $open  = substr( $src, $pos, 1 );
        my $close = $PAIRED{$open} // $open;
        my $start_line = $line;
        ++$pos;
        my $start = $pos;
        my $depth = 1;
        my $class = 0;
        while ( $pos < $len ) {
            my $c = substr( $src, $pos, 1 );
            if ( $c eq '\\' ) { $count_nl->( substr( $src, $pos, 2 ) ); $pos += 2; next }
            if ($pattern) {
                if    ( $c eq '[' ) { ++$class }
                elsif ( $c eq ']' && $class ) { --$class }
            }
            if ( !$class ) {
                if ( $PAIRED{$open} && $c eq $open ) { ++$depth }
                elsif ( $c eq $close ) {
                    --$depth;
                    if ( $depth == 0 ) {
                        my $content = substr( $src, $start, $pos - $start );
                        ++$pos;
                        return $content;
                    }
                }
            }
            $count_nl->($c);
            ++$pos;
        }
        push @errors, "unterminated literal opened at line $start_line";
        return undef;
    };
    my $modifiers = sub {
        my $m = q{};
        while ( $pos < $len && substr( $src, $pos, 1 ) =~ /[a-z]/ ) {
            $m .= substr( $src, $pos, 1 );
            ++$pos;
        }
        return $m;
    };

    while ( $pos < $len ) {
        my $rest = substr( $src, $pos, 8192 );    # a window: no token, line or operator is 8k, and copying the file tail per token is quadratic
        my $at_line_start = $pos == 0 || substr( $src, $pos - 1, 1 ) eq "\n";

        if ( $rest =~ /\A[ \t\r\f]+/ ) { $pos += length $&; next }
        if ( substr( $src, $pos, 1 ) eq "\n" ) {
            ++$pos;
            ++$line;
            # Heredoc bodies stand after the line that opened them,
            # in the order they were opened.
            while (@heredocs) {
                my $h = shift @heredocs;
                my $body = q{};
                my $found = 0;
                while ( $pos < $len ) {
                    my ($l) = substr( $src, $pos, 65536 ) =~ /\A([^\n]*\n?)/;
                    last if !length $l;
                    $pos += length $l;
                    ++$line if $l =~ /\n\z/;
                    my $bare = $l;
                    $bare =~ s/\r?\n\z//;
                    $bare =~ s/\A\s+// if $h->{squiggly};
                    if ( $bare eq $h->{tag} ) { $found = 1; last }
                    $body .= $l;
                }
                push @errors, "unterminated heredoc $h->{tag} opened at line $h->{line}"
                  if !$found;
                $h->{token}{v} = $body;
            }
            next;
        }
        if ($at_line_start) {
            last if $rest =~ /\A__(?:END|DATA)__[ \t]*\r?\n/ || $rest =~ /\A__(?:END|DATA)__\z/;
            if ( $rest =~ /\A=[A-Za-z]/ ) {
                # POD, whole, to its =cut line or the end of the
                # file: the one place the whole tail is read, since
                # a POD block outruns the token window.
                if ( substr( $src, $pos ) =~ /\A(.*?^=cut[^\n]*(?:\n|\z))/ms ) {
                    $count_nl->($1);
                    $pos += length $1;
                }
                else { $pos = $len }
                next;
            }
        }
        if ( substr( $src, $pos, 1 ) eq '#' ) {
            my ($l) = $rest =~ /\A([^\n]*)/;
            $pos += length $l;
            next;
        }

        my $c    = substr( $src, $pos, 1 );
        my $here = $line;

        # Heredoc, only where a term stands: a shift keeps its operator.
        if ( $rest =~ /\A<<(~?)[ \t]*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"|`([A-Za-z_]\w*)`|([A-Za-z_]\w*))/
            && _expect_term( \@tokens ) )
        {
            my ( $squiggly, $single, $double, $back, $bare ) = ( $1, $2, $3, $4, $5 );
            $pos += length $&;
            $emit->( 'string', q{}, $here, { interp => $single ? 0 : 1 } );
            push @heredocs,
              { tag => $single // $double // $back // $bare,
                squiggly => $squiggly ? 1 : 0, line => $here, token => $tokens[-1] };
            next;
        }

        # Plain strings.
        if ( $c eq q{'} || $c eq q{"} || $c eq '`' ) {
            my $content = $scan_delimited->(0);
            $emit->( 'string', $content // q{}, $here, { interp => $c eq q{'} ? 0 : 1 } );
            next;
        }

        # A regex where a term stands; division and defined-or elsewhere.
        if ( $c eq '/' && substr( $src, $pos, 2 ) !~ /\A\/[\/=]/ && _expect_term( \@tokens ) ) {
            my $content = $scan_delimited->(1);
            $modifiers->();
            $emit->( 'regex', $content // q{}, $here );
            next;
        }

        # Quote-like operators. The q family stands wherever it is
        # spelled as one (a method, a subroutine name and a hash key
        # spelled q are guarded out); m, s, tr and y only where a
        # term stands, so ordinary words keep their names.
        if ( $rest =~ /\A(qq|qw|qx|qr|q|tr|m|s|y)([^A-Za-z0-9_\s])/ ) {
            my ( $op, $delim ) = ( $1, $2 );
            my $prev = @tokens ? $tokens[-1] : undef;
            my $guarded =
                 ( $prev && $prev->{t} eq 'punct' && $prev->{v} =~ /\A(?:->|&)\z/ )
              || ( $prev && $prev->{t} eq 'word'  && $prev->{v} eq 'sub' )
              || $delim =~ /\A[})\];,:]\z/
              || ( $delim eq '=' && substr( $src, $pos + length($op) + 1, 1 ) =~ /[>=]/ )
              || ( $op !~ /\Aq/ && !_expect_term( \@tokens ) );
            if ( !$guarded ) {
                $pos += length $op;
                my $pattern = $op =~ /\A(?:qr|m|s)\z/ ? 1 : 0;
                my $first = $scan_delimited->($pattern);
                if ( $op =~ /\A(?:s|tr|y)\z/ ) {
                    # A paired first delimiter takes a second pair.
                    # An unpaired one has already eaten its closing
                    # delimiter, so the second section runs from
                    # where $pos stands to that delimiter again.
                    my $second;
                    if ( $PAIRED{$delim} ) {
                        $pos++ while $pos < $len && substr( $src, $pos, 1 ) =~ /[ \t]/;
                        $second = $pos < $len ? $scan_delimited->(0) : undef;
                    }
                    else {
                        my $start = $pos;
                        while ( $pos < $len ) {
                            my $d = substr( $src, $pos, 1 );
                            if ( $d eq '\\' ) { $count_nl->( substr( $src, $pos, 2 ) ); $pos += 2; next }
                            last if $d eq $delim;
                            $count_nl->($d);
                            ++$pos;
                        }
                        if ( $pos < $len ) {
                            $second = substr( $src, $start, $pos - $start );
                            ++$pos;
                        }
                        else {
                            push @errors, "unterminated second section opened at line $here";
                        }
                    }
                    my $mods = $modifiers->();
                    my @code;
                    push @code, [ $second, $here ]
                      if $op eq 's' && $mods =~ /e/ && defined $second;
                    $emit->( 'regex', $first // q{}, $here, { code => \@code } );
                }
                elsif ( $op =~ /\A(?:qr|m)\z/ ) {
                    $modifiers->();
                    $emit->( 'regex', $first // q{}, $here );
                }
                else {
                    $emit->( 'string', $first // q{}, $here,
                        { interp => $op =~ /\A(?:qq|qx)\z/ ? 1 : 0, qw => $op eq 'qw' ? 1 : 0 } );
                }
                next;
            }
        }

        # Variables. A sigil before a brace stands alone, so the
        # brace and everything inside it are judged as code.
        if ( $rest =~ /\A(\$#[A-Za-z_]\w*(?:::\w+)*|\$#|\$\^.|[\$\@][A-Za-z_]\w*(?:::\w+)*|\$\d+|[\$\@][!\@_\/\\";,.:?&=~%+`'()<>~\[\]-]|\$\$)/ )
        {
            $emit->( 'var', $1, $here );
            $pos += length $1;
            next;
        }
        if ( $c eq '%' && _expect_term( \@tokens )
            && $rest =~ /\A(%[A-Za-z_]\w*(?:::\w+)*)/ )
        {
            $emit->( 'var', $1, $here );
            $pos += length $1;
            next;
        }
        if ( $c =~ /[\$\@%]/ && substr( $src, $pos + 1, 1 ) eq '{' ) {
            $emit->( 'var', $c, $here );
            ++$pos;
            next;
        }

        if ( $rest =~ /\A(0[xXbBoO][0-9A-Fa-f_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?|\.\d[\d_]*(?:[eE][+-]?\d+)?)/ )
        {
            $emit->( 'num', $1, $here );
            $pos += length $1;
            next;
        }
        if ( $rest =~ /\A([A-Za-z_]\w*(?:::(?:[A-Za-z_]\w*)?)*)/ ) {
            $emit->( 'word', $1, $here );
            $pos += length $1;
            next;
        }
        if ( $rest =~ /\A(<=>|\.\.\.|[\*\/\|\&\+\-\.\<\>\%\^]=|\/\/=|\|\|=|&&=|<<=|>>=|\*\*=|->|=>|=~|!~|\+\+|--|<=|>=|==|!=|\/\/|\|\||&&|<<|>>|\.\.|::|~~|\*\*)/ )
        {
            $emit->( 'punct', $1, $here );
            $pos += length $1;
            next;
        }
        $emit->( 'punct', $c, $here );
        ++$pos;
    }
    push @errors, 'a heredoc was opened and no line followed it' if @heredocs;
    return ( \@tokens, \@errors );
}

# Code Perl runs inside a literal: unescaped ${...} and @{...}
# whose content is not a plain variable name, and regex (?{...})
# blocks. A plain ${name} is a variable, never a call.
sub _balanced_braces {
    my ( $text, $i ) = @_;
    my $depth = 0;
    my $start = $i + 1;
    while ( $i < length $text ) {
        my $c = substr( $text, $i, 1 );
        if ( $c eq '\\' ) { $i += 2; next }
        if ( $c eq '{' ) { ++$depth }
        elsif ( $c eq '}' ) {
            --$depth;
            return ( substr( $text, $start, $i - $start ), $i + 1 ) if $depth == 0;
        }
        ++$i;
    }
    return ( substr( $text, $start ), length $text );
}

sub _literal_code {
    my ($token) = @_;
    my @snippets = @{ $token->{code} || [] };
    my $text = $token->{v};
    my $i    = 0;
    while ( $i < length $text ) {
        my $c = substr( $text, $i, 1 );
        if ( $c eq '\\' ) { $i += 2; next }
        if ( $token->{t} eq 'regex' && substr( $text, $i, 5 ) =~ /\A\(\?\??\{/ ) {
            my $line = $token->{line} + ( substr( $text, 0, $i ) =~ tr/\n// );
            my ( $code, $end ) = _balanced_braces( $text, $i + $+[0] - 1 );
            push @snippets, [ $code, $line ];
            $i = $end;
            next;
        }
        if ( ( $token->{interp} || $token->{t} eq 'regex' )
            && ( $c eq '$' || $c eq '@' )
            && substr( $text, $i + 1, 1 ) eq '{' )
        {
            my $line = $token->{line} + ( substr( $text, 0, $i ) =~ tr/\n// );
            my ( $code, $end ) = _balanced_braces( $text, $i + 1 );
            push @snippets, [ $code, $line ]
              if $code !~ /\A\s*(?:[A-Za-z_]\w*(?:::\w+)*|\^.|.)\s*\z/s;
            $i = $end;
            next;
        }
        ++$i;
    }
    return @snippets;
}

# ---- the judge -----------------------------------------------------

sub _is_go_name {
    my ($v) = @_;
    return 1 if $v eq 'go';
    return 1 if $v =~ /\A(?:Developer::Dashboard(?:::\w+)*|main)::go\z/;
    return 0;
}
sub _is_plain_road {
    my ($v) = @_;
    return 1 if $v =~ /\A(?:_go_call|_eng_go)\z/;
    return 1 if $v =~ /\ADeveloper::Dashboard(?:::\w+)*::(?:_go_call|_eng_go)\z/;
    return 0;
}

sub _matching {
    my ( $tokens, $i ) = @_;
    my $open  = $tokens->[$i]{v};
    my $close = $PAIRED{$open};
    my $depth = 0;
    for ( my $j = $i ; $j < @{$tokens} ; ++$j ) {
        next if $tokens->[$j]{t} ne 'punct';
        if    ( $tokens->[$j]{v} eq $open )  { ++$depth }
        elsif ( $tokens->[$j]{v} eq $close ) { --$depth; return $j if $depth == 0 }
    }
    return undef;
}

# Top-level comma parts of a token span, by index range.
sub _parts {
    my ( $tokens, $from, $to ) = @_;
    my @parts;
    my $start = $from;
    my $depth = 0;
    for ( my $i = $from ; $i <= $to ; ++$i ) {
        next if $tokens->[$i]{t} ne 'punct';
        my $v = $tokens->[$i]{v};
        if    ( $v =~ /\A[({\[]\z/ ) { ++$depth }
        elsif ( $v =~ /\A[)}\]]\z/ ) { --$depth }
        elsif ( $v eq ',' && $depth == 0 ) {
            push @parts, [ $start, $i - 1 ];
            $start = $i + 1;
        }
    }
    push @parts, [ $start, $to ] if $start <= $to;
    return grep { $_->[0] <= $_->[1] } @parts;
}

# Options, as GoRoutine classifies them. Returns a verdict word:
# triggered, plain, or unprovable. A trigger key whose whole value
# is undef is no trigger; a true literal repeat is one, a false
# literal repeat is not; a value the scanner cannot read stands as
# spelled, which is the named runtime-undef residual in the POD.
sub _classify_options {
    my ( $tokens, $from, $to ) = @_;
    return 'plain' if !defined $from;
    my $i = $from;
    ++$i if $i <= $to && $tokens->[$i]{t} eq 'punct' && $tokens->[$i]{v} eq '+';
    return 'unprovable'
      if $i > $to || $tokens->[$i]{t} ne 'punct' || $tokens->[$i]{v} ne '{';
    my $close = _matching( $tokens, $i );
    return 'unprovable' if !defined $close || $close > $to;
    return 'plain' if $close == $i + 1;
    for my $part ( _parts( $tokens, $i + 1, $close - 1 ) ) {
        my ( $a, $b ) = @{$part};
        next if $a > $b;
        next if $b < $a + 2;
        next if $tokens->[ $a + 1 ]{t} ne 'punct' || $tokens->[ $a + 1 ]{v} ne '=>';
        next if $tokens->[$a]{t} !~ /\A(?:word|string)\z/;
        my $key   = $tokens->[$a]{v};
        my @value = @{$tokens}[ $a + 2 .. $b ];
        my $whole = @value == 1 ? $value[0] : undef;
        my $undef = $whole && $whole->{t} eq 'word' && $whole->{v} eq 'undef';
        if ( grep { $_ eq $key } @TRIGGERS ) {
            return 'triggered' if !$undef;
        }
        elsif ( $key eq 'repeat' ) {
            my $false = $undef
              || ( $whole && $whole->{t} eq 'num'    && $whole->{v} =~ /\A0+(?:\.0+)?\z/ )
              || ( $whole && $whole->{t} eq 'string' && $whole->{v} =~ /\A0?\z/ );
            return 'triggered' if !$false;
        }
    }
    return 'plain';    # entries, and not one of them a trigger
}

# One call, from the name at $i. Returns the verdict and its reason.
sub _judge_call {
    my ( $tokens, $i ) = @_;
    my $n = $i + 1;
    return ( 'fault', 'go with nothing after it' ) if $n >= @{$tokens};
    my $next = $tokens->[$n];

    if ( $next->{t} eq 'punct' && $next->{v} eq '(' ) {
        my $close = _matching( $tokens, $n );
        return ( 'fault', 'unclosed go(...) call' ) if !defined $close;
        my @parts = _parts( $tokens, $n + 1, $close - 1 );
        return ( 'fault', 'go() with no callback' ) if !@parts;
        return ( 'fault', 'go() with more than a callback and options' ) if @parts > 2;
        return ( 'fault', 'plain go, no options' ) if @parts == 1;
        my $v = _classify_options( $tokens, @{ $parts[1] } );
        return $v eq 'triggered' ? ( 'allowed', 'triggered go' )
          : ( 'fault', "$v options on go" );
    }

    my $callback_end;
    if ( $next->{t} eq 'word' && $next->{v} eq 'sub' ) {
        my $j = $n + 1;
        ++$j while $j < @{$tokens}
          && !( $tokens->[$j]{t} eq 'punct' && $tokens->[$j]{v} eq '{' )
          && !( $tokens->[$j]{t} eq 'punct' && $tokens->[$j]{v} eq ';' );
        return ( 'fault', 'go sub with no block' )
          if $j >= @{$tokens} || $tokens->[$j]{v} ne '{';
        $callback_end = _matching( $tokens, $j );
    }
    elsif ( $next->{t} eq 'punct' && $next->{v} eq '{' ) {
        # A bare block callback can never take options: Perl ends
        # the call at the block (proved live, deparse and a running
        # prototype double, 19 Dec 2026), so a trigger hash after
        # a comma is a separate statement and the call is plain
        # however triggered it looks.
        return ( 'fault', 'bare block go, always plain' );
    }
    elsif ( $next->{t} eq 'punct' && $next->{v} eq '\\'
        && $n + 2 < @{$tokens} && $tokens->[ $n + 1 ]{v} eq '&' )
    {
        $callback_end = $n + 2;
    }
    elsif ( $next->{t} eq 'var' ) {
        $callback_end = $n;
    }
    elsif ( $next->{t} eq 'word' ) {
        # The source filter's named-call form: always the plain
        # road, and no options hash after it can change that.
        return ( 'fault', 'named-call go, always plain' );
    }
    return ( 'fault', 'unclassified go shape' ) if !defined $callback_end;

    my $after = $callback_end + 1;
    return ( 'fault', 'plain go, no options' )
      if $after >= @{$tokens}
      || $tokens->[$after]{t} ne 'punct'
      || $tokens->[$after]{v} ne ',';
    my $opt = $after + 1;
    return ( 'fault', 'go options missing after the comma' ) if $opt >= @{$tokens};
    my $j = $opt;
    ++$j if $tokens->[$j]{t} eq 'punct' && $tokens->[$j]{v} eq '+';
    my $opt_end =
      ( $j < @{$tokens} && $tokens->[$j]{t} eq 'punct' && $tokens->[$j]{v} eq '{' )
      ? _matching( $tokens, $j )
      : $opt;
    return ( 'fault', 'unclosed go options' ) if !defined $opt_end;
    my $v = _classify_options( $tokens, $opt, $opt_end );
    return $v eq 'triggered' ? ( 'allowed', 'triggered go' )
      : ( 'fault', "$v options on go" );
}

sub _scan_tokens {
    my ( $tokens, $line_offset, $depth ) = @_;
    $depth //= 0;
    my @calls;
    my @defs;
    for ( my $i = 0 ; $i < @{$tokens} ; ++$i ) {
        my $t = $tokens->[$i];

        # Code inside a literal, and a literal string eval, judged
        # by this same judge.
        if ( $depth < 4 && $t->{t} =~ /\A(?:string|regex)\z/ ) {
            for my $snippet ( _literal_code($t) ) {
                my ( $inner, ) = _lex( $snippet->[0] );
                my $r = _scan_tokens( $inner, $line_offset + $snippet->[1] - 1, $depth + 1 );
                push @calls, @{ $r->{calls} };
            }
        }
        if ( $depth < 4 && $t->{t} eq 'word' && $t->{v} eq 'eval' ) {
            my $j = $i + 1;
            ++$j while $j < @{$tokens} && $tokens->[$j]{t} eq 'punct'
              && $tokens->[$j]{v} =~ /\A[(+]\z/;
            if ( $j < @{$tokens} && $tokens->[$j]{t} eq 'string' && !$tokens->[$j]{qw} ) {
                my ( $inner, ) = _lex( $tokens->[$j]{v} );
                my $r = _scan_tokens( $inner, $line_offset + $tokens->[$j]{line} - 1, $depth + 1 );
                push @calls, @{ $r->{calls} };
            }
        }

        next if $t->{t} ne 'word';
        next if !_is_go_name( $t->{v} ) && !_is_plain_road( $t->{v} );
        my $prev  = $i > 0 ? $tokens->[ $i - 1 ] : undef;
        my $prev2 = $i > 1 ? $tokens->[ $i - 2 ] : undef;
        my $next  = $i + 1 < @{$tokens} ? $tokens->[ $i + 1 ] : undef;
        my $line  = $t->{line} + $line_offset;
        my $record = sub {
            push @calls, { line => $line, name => $t->{v}, verdict => $_[0], reason => $_[1] };
        };

        next if $prev && $prev->{t} eq 'punct' && $prev->{v} eq '->';
        if ( $prev && $prev->{t} eq 'word' && $prev->{v} eq 'sub' ) {
            push @defs, $line if $t->{v} eq 'go';
            next;
        }
        next if $next && $next->{t} eq 'punct' && $next->{v} eq '=>';
        next if $next && $next->{t} eq 'punct' && $next->{v} eq ':';
        next if $prev && $prev->{v} eq '{' && $next && $next->{v} eq '}';
        # defined &go and exists &go ask a question, they take nothing.
        next if $prev && $prev->{v} eq '&' && $prev2 && $prev2->{t} eq 'word'
          && $prev2->{v} =~ /\A(?:defined|exists)\z/;

        if ( $prev && $prev->{t} eq 'punct' && $prev->{v} eq '&'
            && $prev2 && $prev2->{t} eq 'punct' && $prev2->{v} eq '\\' )
        {
            $record->( 'fault', 'a coderef of go taken, its calls unjudgeable' );
            next;
        }
        if ( $prev && $prev->{t} eq 'punct' && $prev->{v} eq '*' ) {
            $record->( 'fault', 'the glob of go taken, its calls unjudgeable' );
            next;
        }
        if ( _is_plain_road( $t->{v} ) ) {
            $record->( 'fault', 'a private plain-go road by name' );
            next;
        }
        # A bareword in a use or no list names an import, not a call.
        if ( !$next || ( $next->{t} eq 'punct' && $next->{v} =~ /\A[,;)]\z/ ) ) {
            my $in_use = 0;
            for ( my $j = $i - 1 ; $j >= 0 ; --$j ) {
                last if $tokens->[$j]{t} eq 'punct' && $tokens->[$j]{v} =~ /\A[;{}]\z/;
                if ( $tokens->[$j]{t} eq 'word' && $tokens->[$j]{v} =~ /\A(?:use|no)\z/ ) {
                    $in_use = 1;
                    last;
                }
            }
            next if $in_use;
            $record->( 'fault', 'go standing where no call shape follows' );
            next;
        }
        $record->( _judge_call( $tokens, $i ) );
    }
    return { calls => \@calls, defs => \@defs };
}

sub _scan_source {
    my ($src) = @_;
    my ( $tokens, $errors ) = _lex($src);
    my $r = _scan_tokens( $tokens, 0 );
    return { tokens => $tokens, errors => $errors, calls => $r->{calls}, defs => $r->{defs} };
}
sub _faults { return grep { $_->{verdict} eq 'fault' } @{ $_[0]->{calls} } }

# A threads gate in code: product code outside GoRoutine.pm may not
# ask whether this Perl has interpreter threads, in any spelling,
# because every answer to that question in product code is a road
# where realtime quietly does not start. Tokens, so POD and
# comments never count and a string that names the gate does.
sub _threads_gate_tokens {
    my ($tokens) = @_;
    my @hits;
    for ( my $i = 0 ; $i < @{$tokens} ; ++$i ) {
        my $t = $tokens->[$i];
        if ( $t->{t} =~ /\A(?:word|string)\z/
            && $t->{v} =~ /(?:useithreads|usethreads|\bithreads\b|interpreter\s+threads)/i )
        {
            push @hits, "$t->{line}: $t->{v}";
        }
        if ( $t->{t} eq 'word' && $t->{v} eq 'threads' && $i > 0
            && $tokens->[ $i - 1 ]{t} eq 'word'
            && $tokens->[ $i - 1 ]{v} =~ /\A(?:use|require)\z/ )
        {
            push @hits, "$t->{line}: the threads module loaded";
        }
    }
    return @hits;
}

# The same gate in a shell or PowerShell installer, line by line
# with whole-line comments out. -pthread is the C engine's own
# threading and a Strawberry arch name is an arch name; neither is
# a Perl ithreads requirement, and probes below prove both pass.
sub _threads_gate_text {
    my ($text) = @_;
    my @hits;
    my $n = 0;
    for my $l ( split /\n/, $text ) {
        ++$n;
        next if $l =~ /\A\s*#/;
        push @hits, "$n: $l"
          if $l =~ /(?:-Dusei?threads\b|useithreads|usethreads|\bithreads\b|interpreter\s+threads|--thread\b)/i;
    }
    return @hits;
}

# A false claim in prose: a clause that makes streams, the
# WebSocket, realtime or the companion need interpreter threads,
# or that serves pages without them. Clauses, not files, so the
# true compound (plain go needs ithreads; the companion does not)
# stands, and a negation before the need stands too.
sub _false_claims {
    my ($text) = @_;
    $text =~ s/[A-Z]<+([^<>]*)>+/ $1 /g for 1 .. 3;
    $text =~ s/\s+/ /g;
    my @hits;
    for my $clause ( split /(?:[.;]|\s-\s|\|)/, $text ) {
        my $subject = $clause =~ /\b(?:streams?|websocket|realtime|companion)\b/i;
        my $threads = $clause =~ /(?:\bithreads\b|interpreter\s+threads|threaded\s+perl)/i;
        my $negated = $clause =~ /\b(?:does\s+not|do\s+not|did\s+not|never|no\s+longer|not|no)\b[^,]{0,40}\b(?:need|require|built)/i;
        if ( $subject && $threads && !$negated
            && $clause =~ /\b(?:needs?|requires?|required|depends|must\s+be\s+built\s+with|built\s+with|only\s+(?:on|with))\b/i )
        {
            push @hits, $clause =~ /\A\s*(.*?)\s*\z/ ? $1 : $clause;
            next;
        }
        if ( $clause =~ /\b(?:without\s+(?:them|it|ithreads|interpreter\s+threads)|threadless|no\s+ithreads)\b/i
            && $clause =~ /(?:no\s+streams|pages\s+serve|serves\s+pages|does\s+not\s+start|no\s+realtime|streams\s+(?:are\s+)?(?:absent|down|off))/i )
        {
            push @hits, $clause =~ /\A\s*(.*?)\s*\z/ ? $1 : $clause;
        }
    }
    return @hits;
}

# ---- probes: the scanner judged before the repository -------------
# Each probe is source through the same scanner the census uses.
# Fault probes name the exact fault count, so a scanner that faults
# everything fails the clean half and one that faults nothing fails
# this half.

my @fault_probes = (
    [ 'plain go sub',            q~go sub { _serve($cfg) };~, 1 ],
    [ 'plain go block',          q~go { _serve($cfg) };~, 1 ],
    [ 'a block callback with a trigger hash after it, still plain',
        q~go { 1 }, { after => 1 };~, 1 ],
    [ 'plain go parentheses',    q~go(sub { 1 });~, 1 ],
    [ 'ampersand go, a variable callback', q~&go($cb);~, 1 ],
    [ 'go of a named coderef',   q~go \&_serve;~, 1 ],
    [ 'named-call go',           q~go _serve($cfg);~, 1 ],
    [ 'named-call go with a trigger hash after it',
        q~go _serve($cfg), { after => 1 };~, 1 ],
    [ 'fully qualified plain go',
        q~Developer::Dashboard::GoRoutine::go sub { 1 };~, 1 ],
    [ 'the re-exported Dashboard go', q~Developer::Dashboard::go(sub { 1 });~, 1 ],
    [ 'go leaked as an importing package name',
        q~Developer::Dashboard::WebSocket::go sub { 1 };~, 1 ],
    [ 'main go',                 q~main::go sub { 1 };~, 1 ],
    [ 'an empty options hash',   q~go sub { 1 }, {};~, 1 ],
    [ 'an unknown key only',     q~go sub { 1 }, { timeout => 5 };~, 1 ],
    [ 'an undefined trigger',    q~go sub { 1 }, { after => undef };~, 1 ],
    [ 'a false repeat',          q~go sub { 1 }, { repeat => 0 };~, 1 ],
    [ 'options in a variable, unprovable', q~go sub { 1 }, $opts;~, 1 ],
    [ 'options spread with no literal trigger',
        q~go sub { 1 }, { %base };~, 1 ],
    [ 'a trigger hash inside the callback is not options',
        q~go sub { my $h = { every => 1 }; _serve($h) };~, 1 ],
    [ 'a plain outer call round a triggered inner one',
        q~go sub { go sub { 1 }, { after => 1 } };~, 1 ],
    [ 'two plain calls are two faults',
        "go sub { 1 };\ngo sub { 2 };\n", 2 ],
    [ 'a coderef of go taken',   q~my $launch = \&go;~, 1 ],
    [ 'a glob alias of go',
        q~*launch = \&Developer::Dashboard::GoRoutine::go;~, 1 ],
    [ 'the glob itself taken',
        q~*launch = *Developer::Dashboard::GoRoutine::go;~, 1 ],
    [ 'the private named-call road',
        q~Developer::Dashboard::GoRoutine::_go_call(\&_serve);~, 1 ],
    [ 'the private engine road',
        q~Developer::Dashboard::GoRoutine::_eng_go($cb);~, 1 ],
    [ 'a literal string eval',   q~eval q{go sub { 1 }};~, 1 ],
    [ 'interpolation that runs go', q~my $s = "${\go(sub { 1 })}";~, 1 ],
    [ 'a regex code block',      q#"a" =~ /(?{ go(sub { 1 }) })/;#, 1 ],
    [ 'a substitution replacement under e',
        q#my $s = 'a'; $s =~ s/a/go(sub { 1 })/e;#, 1 ],
    [ 'plain go across lines',
        "my \$r = Developer::Dashboard::GoRoutine::go(\n    sub { _serve(\$cfg) },\n);\n", 1 ],
    [ 'go after a hash in a string and a comment',
        "my \$s = '#'; go sub { 1 }; # go sub { 2 }\n", 1 ],
    [ 'goto go',                 q~sub x { goto &go }~, 1 ],
);

my @clean_probes = (
    [ 'after',        q~go sub { 1 }, { after => 2 };~ ],
    [ 'every',        q~my $r = go sub { 1 }, { every => 0.05 };~ ],
    [ 'readable with repeat', q~go sub { 1 }, { readable => $fh, repeat => 1 };~ ],
    [ 'writable',     q~go sub { 1 }, { writable => $fh };~ ],
    [ 'pid',          q~go sub { 1 }, { pid => $pid };~ ],
    [ 'a true repeat, GoRoutine own classification',
        q~go sub { 1 }, { repeat => 1 };~ ],
    [ 'the real Server shape, fully qualified and multiline',
        "\$state->{routine} = Developer::Dashboard::GoRoutine::go(\n"
          . "    sub { _step(\$state) },\n    { every => 0.05 },\n);\n" ],
    [ 'quoted trigger keys', q~go sub { 1 }, { 'after' => 1 };~ ],
    [ 'a spread beside a literal trigger', q~go sub { 1 }, { %base, every => 1 };~ ],
    [ 'a comment',    "# go sub { 1 }\nmy \$x = 1; # go sub { 2 }\n" ],
    [ 'POD',          "=head2 go\n\ngo sub { 1 };\n\n=cut\n\nmy \$x = 1;\n" ],
    [ 'a DATA section', "my \$x = 1;\n__DATA__\ngo sub { 1 }\n" ],
    [ 'strings of every ordinary kind',
        q~my $a = 'go sub { 1 }'; my $b = "go sub { 2 }"; my $c = q{go sub { 3 }}; my $d = qw(go sub);~ ],
    [ 'a quoted heredoc', "my \$s = <<'END595';\ngo sub { 1 }\nEND595\n" ],
    [ 'a regex literal', q#"x" =~ /go sub/; my $r = qr/go\(/; $s =~ s/go sub/x/;#, ],
    [ 'a method named go', q~$server->go(sub { 1 }); $server->go;~ ],
    [ 'another package go', q~Other595::go(sub { 1 });~ ],
    [ 'hash keys',    q~my %h = ( go => 1 ); my $v = $h{go}; my $w = $h->{go};~ ],
    [ 'a label and longer words',
        q~go: my $gopher = goto_count($going);~ ],
    [ 'the import list itself',
        "use Developer::Dashboard::GoRoutine qw(go channel spawn);\n"
          . "use Developer::Dashboard::GoRoutine go, spawn;\n" ],
    [ 'defined and exists questions', q~my $a = defined &go; my $b = exists &go;~ ],
    [ 'division and a regex on one line',
        q#my $r = ($a - $b) / $c; $s =~ /go/; my $n = 10 / 2;# ],
    [ 'a shift is not a heredoc', q~my $x = $a << 2; my $y = 1 << $n;~ ],
    [ 'apostrophes in double quotes',
        q~warn "can't start"; my $x = 1; die "can't go";~ ],
    [ 'triggered go inside a triggered callback',
        q~go sub { go sub { 1 }, { pid => $p } }, { every => 1 };~ ],
    [ 'a sub definition is recorded, not a call', q~sub go { 1 }~ ],
    [ 'file tests, slices and sigils',
        q~my @v = @h{qw(go other)}; if (-f $p) { $#arr = 1; print $$, $^O, %h }~ ],
);

my @claim_probes = (
    [ 1, 'streams need threads',
        'Streams of any kind also need a Perl built with interpreter threads.' ],
    [ 1, 'pages without them',
        'without them the companion does not start and pages serve alone.' ],
    [ 1, 'realtime requires ithreads', 'Realtime requires ithreads on every platform.' ],
    [ 1, 'the websocket depends on a threaded perl',
        'whether the WebSocket streams start depends on a threaded Perl.' ],
    [ 0, 'the true compound',
        'Plain go() needs ithreads; the WebSocket companion does not need interpreter threads.' ],
    [ 0, 'threadless and working',
        'The companion is a process, so streams work on a threadless Perl.' ],
    [ 0, 'plain go alone',
        'A plain go callback needs a Perl built with interpreter threads (ithreads), and dies without them.' ],
    [ 0, 'no longer', 'Streams no longer need interpreter threads.' ],
);

my @gate_probes = (
    [ 1, 'a Config gate with a warning and a return',
        q~if ( !$Config{useithreads} ) { warn "websocket disabled\n"; return 0 }~ ],
    [ 1, 'the threads module', "use threads;\n" ],
    [ 1, 'ithreads named in a string', q~warn "no ithreads, no realtime\n";~ ],
    [ 0, 'the generic companion warning, held port and all',
        q~warn "Dashboard websocket companion did not start: $error\n"; return 0;~ ],
    [ 0, 'POD and comments never count',
        "# ithreads\n=head1 X\n\ninterpreter threads\n\n=cut\n\nmy \$x = 1;\n" ],
);

my @text_gate_probes = (
    [ 1, 'a perlbrew threads flag', 'perlbrew install perl-5.44.0 -Dusethreads' ],
    [ 1, 'an ithreads configure flag', './Configure -Duseithreads -des' ],
    [ 0, 'pthread is the C engine', q~CCFLAGS => $Config{ccflags} . ' -pthread'~ ],
    [ 0, 'a Strawberry arch name', q~'x64' { 'MSWin32-x64-multi-thread' }~ ],
    [ 0, 'a plain perlbrew build', 'perlbrew --notest install "$PERLBREW_PERL"' ],
);

# Corpus cells, counted where they stand below: denominator, lexer
# honesty, the exempt premise, no own go, the census, a real
# triggered call seen, the code gate, the go POD, the prose claims,
# the installer gate, the installer claims, and two premises.
my $corpus_cells = 13;
plan tests => @fault_probes + @clean_probes + @claim_probes
  + @gate_probes + @text_gate_probes + $corpus_cells;

for my $probe (@fault_probes) {
    my $r = _scan_source( $probe->[1] );
    my @f = _faults($r);
    is( scalar @f, $probe->[2], "fault probe: $probe->[0]" )
      or diag explain( $r->{calls} ), explain( $r->{errors} );
}
for my $probe (@clean_probes) {
    my $r = _scan_source( $probe->[1] );
    my @f = _faults($r);
    ok( !@f && !@{ $r->{errors} }, "clean probe: $probe->[0]" )
      or diag explain( $r->{calls} ), explain( $r->{errors} );
}
for my $probe (@claim_probes) {
    my @hits = _false_claims( $probe->[2] );
    ok( $probe->[0] ? @hits : !@hits, "claim probe: $probe->[1]" )
      or diag explain \@hits;
}
for my $probe (@gate_probes) {
    my @hits = _threads_gate_tokens( _scan_source( $probe->[2] )->{tokens} );
    ok( $probe->[0] ? @hits : !@hits, "gate probe: $probe->[1]" )
      or diag explain \@hits;
}
for my $probe (@text_gate_probes) {
    my @hits = _threads_gate_text( $probe->[2] );
    ok( $probe->[0] ? @hits : !@hits, "installer gate probe: $probe->[1]" )
      or diag explain \@hits;
}

# ---- the repository ------------------------------------------------

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh;
    return defined $text ? $text : q{};
}
sub _rel {
    my ($path) = @_;
    my $rel = File::Spec->abs2rel( $path, $repo );
    $rel =~ s{\\}{/}g;
    return $rel;
}

my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub { push @modules, $_ if -f $_ && /\.pm\z/ },
    },
    File::Spec->catdir( $repo, 'lib' ),
);
@modules = sort @modules;
my $exempt = File::Spec->catfile( $repo, 'lib', 'Developer', 'Dashboard', 'GoRoutine.pm' );
my @product = (
    ( grep { $_ ne $exempt } @modules ),
    File::Spec->catfile( $repo, 'bin', 'd2' ),
    File::Spec->catfile( $repo, 'bin', 'sync-readme-from-pod' ),
    File::Spec->catfile( $repo, 'app.psgi' ),
);
ok( @modules > 80
      && ( grep { $_ eq $exempt } @modules )
      && ( grep { _rel($_) eq 'lib/Developer/Dashboard/WebSocket.pm' } @product )
      && ( grep { _rel($_) eq 'lib/Developer/Dashboard/Web/Server.pm' } @product )
      && ( grep { -f $_ } @product ) == @product,
    'the denominator is the product: ' . scalar(@product)
      . ' files, every lib module but GoRoutine.pm, both bin scripts and app.psgi' );

my %scan;
my @lexer_errors;
for my $file ( @product, $exempt ) {
    $scan{$file} = _scan_source( _slurp($file) );
    push @lexer_errors, map { _rel($file) . ": $_" } @{ $scan{$file}{errors} };
    push @lexer_errors, _rel($file) . ': no tokens at all'
      if !@{ $scan{$file}{tokens} };
}
is_deeply( \@lexer_errors, [],
    'every product file lexes whole, no unterminated literal hiding its tail' )
  or diag explain \@lexer_errors;

my @exempt_faults = _faults( $scan{$exempt} );
ok( @exempt_faults && @{ $scan{$exempt}{defs} },
    'premise: GoRoutine.pm itself faults under the scanner and defines go, '
      . 'so its exemption is load-bearing, not decoration' )
  or diag explain( $scan{$exempt}{calls} );

my @own_defs = map { my $f = $_; map { _rel($f) . ":$_" } @{ $scan{$f}{defs} } } @product;
is_deeply( \@own_defs, [],
    'no product file outside GoRoutine.pm defines a go of its own' )
  or diag explain \@own_defs;

my @census = map {
    my $f = $_;
    map { _rel($f) . ":$_->{line} $_->{name} - $_->{reason}" } _faults( $scan{$f} )
} @product;
is_deeply( \@census, [],
    'no product code calls plain go, by any name or road: the product is threadless' )
  or diag explain \@census;

my @allowed = map {
    my $f = $_;
    map { _rel($f) . ":$_->{line}" }
      grep { $_->{verdict} eq 'allowed' } @{ $scan{$f}{calls} }
} @product;
ok( @allowed,
    'premise: a real triggered product call is seen and allowed (' . join( ', ', @allowed ) . '), '
      . 'so the census is reading the corpus, not an empty room' );

my @gate = map {
    my $f = $_;
    map { _rel($f) . ":$_" } _threads_gate_tokens( $scan{$f}{tokens} )
} @product;
is_deeply( \@gate, [],
    'no product code outside GoRoutine.pm asks about interpreter threads: '
      . 'with no plain go, the warning-and-no-realtime road cannot be reached' )
  or diag explain \@gate;

# Plain go keeps its ithreads need, and the API page must say so
# where a reader of go stands, by meaning and not by one exact
# phrase: a clause in the go section that ties the plain form to
# ithreads or interpreter threads with a need, a requirement, a
# build or a death in it.
{
    my $pod = _slurp($exempt);
    my ($section) = $pod =~ /^=head2 go\n(.*?)^=head2 /ms;
    $section //= q{};
    my $flat = $section;
    $flat =~ s/[A-Z]<+([^<>]*)>+/ $1 /g for 1 .. 3;
    $flat =~ s/\s+/ /g;
    my @clauses = split /(?:[.;]|\s-\s)/, $flat;
    my @saying = grep {
             /\bplain\b/i
          && /(?:\bithreads\b|interpreter\s+threads)/i
          && /\b(?:needs?|requires?|required|built\s+with|dies|fails|cannot|only)\b/i
    } @clauses;
    ok( length($section) > 500 && @saying,
        'the go POD says the plain form needs interpreter threads, where go is documented' )
      or diag 'go section stands at ' . length($section)
        . ' characters and no clause in it ties the plain form to interpreter threads';
}

# Prose that ships with the product: lib POD, the Guide pages and
# the generated README. docs/wiki is Tim's same workflow, named in
# the POD below, not silently claimed here.
{
    my @pod_files;
    find(
        {   no_chdir => 1,
            wanted   => sub { push @pod_files, $_ if -f $_ && /\.(?:pm|pod)\z/ },
        },
        File::Spec->catdir( $repo, 'lib' ),
    );
    push @pod_files, File::Spec->catfile( $repo, 'README.md' );
    my @claims;
    for my $file ( sort @pod_files ) {
        my $text = _slurp($file);
        if ( $file =~ /\.pm\z/ ) {
            my @pod;
            push @pod, $1 while $text =~ /(^=[A-Za-z].*?)(?:^=cut[^\n]*\n|\z)/gms;
            $text = join "\n", @pod;
        }
        push @claims, map { _rel($file) . ": $_" } _false_claims($text);
    }
    is_deeply( \@claims, [],
        'no shipped prose makes streams need interpreter threads or serves pages without them' )
      or diag explain \@claims;
}

{
    my %file = (
        'install.sh'  => File::Spec->catfile( $repo, 'install.sh' ),
        'install.ps1' => File::Spec->catfile( $repo, 'install.ps1' ),
        'Makefile.PL' => File::Spec->catfile( $repo, 'Makefile.PL' ),
    );
    my %text = map { $_ => _slurp( $file{$_} ) } keys %file;
    my @hits = (
        ( map { "install.sh:$_" } _threads_gate_text( $text{'install.sh'} ) ),
        ( map { "install.ps1:$_" } _threads_gate_text( $text{'install.ps1'} ) ),
        ( map { "Makefile.PL:$_" }
              _threads_gate_tokens( _scan_source( $text{'Makefile.PL'} )->{tokens} ) ),
    );
    is_deeply( \@hits, [],
        'no installer and no Makefile.PL requires, builds or gates on Perl ithreads' )
      or diag explain \@hits;
    my @claims = map { my $n = $_; map { "$n: $_" } _false_claims( $text{$n} ) } sort keys %text;
    is_deeply( \@claims, [],
        'no installer wording makes realtime need threads' )
      or diag explain \@claims;
    ok( $text{'Makefile.PL'} =~ /-pthread/,
        'premise: Makefile.PL still links pthread for the C engine, '
          . 'so the gate above is judging Perl ithreads, not the word thread' );
    ok( $text{'install.sh'} =~ /perlbrew[^\n]*install/,
        'premise: install.sh still builds a Perl where one is missing, '
          . 'so its missing threads flag is a fact about a real build road' );
}

__END__

=head1 NAME

t/1230-issue595-plain-go-census.t - no product plain go, no threads gate, wording true

=head1 PURPOSE

Pins issue 595 family B and the wording half of family I: no
product code in lib, bin or app.psgi calls plain go() by any
ordinary spelling, name or private road, triggered go standing;
no product code outside GoRoutine.pm asks whether this Perl has
interpreter threads; the go POD states the plain form's ithreads
need; and no shipped prose or installer makes streams need
threads. The scanner is judged by probes before it judges the
repository.

=head1 WHY IT EXISTS

At this master the one product plain go() is the WebSocket serving
routine, so a threadless Perl serves pages with a warning and no
realtime, and the threadless Mac leg judges no WebSocket server
cell at all. Moving that one call into a companion process only
makes the product threadless for as long as nothing else takes the
plain road, including behind an alias, a private name, a variable
options hash or a string eval. The generic companion warning in
RuntimeManager is not banned here: a held port must still be loud,
and its loudness is another family's cells. What is banned is
every road by which threads could be the reason: no plain go, and
no threads question in product code.

=head1 WHEN TO USE

Run when changing GoRoutine's call forms or classification, any
product go call site, the WebSocket companion, the installers, or
the shipped wording about threads.

=head1 HOW TO USE

  prove -lv t/1230-issue595-plain-go-census.t

No build, no XS and no PPI: the census reads source, so it gates
on the threadless leg exactly as on a threaded one. A fault names
the file, the line, the name and the reason.

=head1 WHAT USES IT

The issue 595 branch and its proof legs. The runtime half, a
threadless serve delivering realtime with no threads warning in
the log, is the headline family's file; this file proves the
roads are closed, not that the companion runs.

=head1 EXAMPLES

  prove -lv t/1230-issue595-plain-go-census.t

Residuals, named and not claimed: a trigger spelled with a value
that is undef at runtime (C<< { after => $x } >> with C<$x> undef)
classifies plain inside GoRoutine and triggered here, because no
source census can read a runtime value; the literal undef spelling
is a fault. String eval through a variable or a concatenation, a
call spelled by concatenation or through a symbol table built at
runtime, and a C<go> reached through another module's re-export
outside the Developer::Dashboard tree are deliberate evasion, in
the t/1206 sense, not ordinary spelling. The lexer reads a slash
after an unknown bareword function as division, a statement regex
straight after a block as division, and a quote operator with a
closing delimiter as a word; an unterminated literal is loud, so
those roads red a file rather than green it where they bite.
docs/wiki still carries the old claim at this master (the stream
server row and the platform page); it is Tim's same-workflow
paper, deliberately outside this census, and must be corrected
there rather than claimed here. Test code is outside the census
by design: plain go() API ground may skip threadless, in its own
files, and only product code owes threadless.

=cut
