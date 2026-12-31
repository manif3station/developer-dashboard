use strict;
use warnings;

use Config ();
use Digest::SHA qw(sha1);
use File::Spec;
use FindBin qw($Bin);
use MIME::Base64 qw(encode_base64);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

# Item 80, AC1: the RFC 6455 handshake and frame layer, and the source pin
# over the module's construction rules. The module does not exist yet, so
# every assertion in this file fails for that reason until it is built.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
my $LOAD_ERROR = $@ || '';

use JSON::XS ();
my $JSON = JSON::XS->new->allow_nonref;

# The two parts of a frame envelope, or the sentinel pair.
sub envelope_parts {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( undef, '__NOT_AN_ENVELOPE__' )
      if !$env || ref $env ne 'HASH' || !exists $env->{identity};
    return ( $env->{identity},
        defined $env->{payload} && !ref $env->{payload} ? $env->{payload} : '__NOT_A_TEXT_PAYLOAD__' );
}

# _source_has_threads_load($source, $use_ppi)
# Purpose: detect threads imports and dynamic module loads without counting
# comments, POD or inert string text as executable Perl. Input: source text
# and an optional boolean selecting the dependency-free fallback. Output:
# true if threads may load or a module load cannot be proven static, otherwise
# false.
sub _source_has_threads_load {
    my ( $source, $use_ppi ) = @_;
    return 0 if !defined $source;

    if ( !defined $use_ppi ) {
        $use_ppi = eval { require PPI; 1 } ? 1 : 0;
    }
    if ($use_ppi) {
        my $candidate = $source;
        $candidate =~ s/^__(?:END|DATA)__\b.*\z//ms;
        $candidate =~ s/^[ \t]*#.*$//gm;
        return 0 if $candidate !~ /\b(?:threads|fork|use|require)\b/;
        my $doc = eval { PPI::Document->new( \$source, readonly => 1 ) };
        if ($doc) {
            my $words = $doc->find('PPI::Token::Word') || [];
            for my $word (@$words) {
                my $directive = $word->content;
                next if $directive ne 'use' && $directive ne 'require';
                my $argument = $word->snext_sibling;
                next if !$argument;
                next if $directive eq 'require' && $argument->content eq '=>';
                return 1
                  if $argument->isa('PPI::Token::Word')
                  && $argument->content eq 'threads';
                return 1
                  if ( $argument->isa('PPI::Token::Quote')
                    || $argument->isa('PPI::Token::QuoteLike::Words') )
                  && _source_token_is_threads_module($argument);
                return 1
                  if $directive eq 'require'
                  && $argument->isa('PPI::Structure::List')
                  && $argument->content =~ /\A\(\s*threads(?:\.pm)?\s*\)\z/;
                return 1 if $directive eq 'require' && _source_token_is_dynamic_module($argument);
                next if $directive ne 'use' || $argument->content ne 'if';

                my $condition = $argument->snext_sibling;
                my $condition_has_module = 0;
                if ( $condition && $condition->isa('PPI::Structure::Condition') ) {
                    my ($expression) = $condition->schildren;
                    if ( $expression && $expression->isa('PPI::Statement::Expression') ) {
                        my @condition_tokens = $expression->schildren;
                        for my $index ( 0 .. $#condition_tokens ) {
                            next if $condition_tokens[$index]->content ne ','
                              && $condition_tokens[$index]->content ne '=>';
                            $condition_has_module = 1;
                            my $module = $condition_tokens[ $index + 1 ];
                            return 1
                              if _source_token_is_threads_module($module)
                              || _source_token_is_dynamic_module($module);
                            last;
                        }
                    }
                }
                next if $condition_has_module;

                my $token = $argument;
                my $module;
                while ( $token = $token->snext_sibling ) {
                    last if $token->content eq ';';
                    if ( $token->content eq ',' || $token->content eq '=>' ) {
                        $module = $token->snext_sibling;
                        last;
                    }
                }
                return 1 if $module && _source_token_is_dynamic_module($module);
            }
            my $code = _source_code_fallback($source);
            return 1
              if $code =~ /\buse\s+(?:threads\b|__threads_module__\b)/
              || $code =~ /\brequire\s*(?:\(\s*)?(?:threads\b|__threads_module__\b)/
              || _source_has_dynamic_require($code)
              || _source_has_conditional_threads_load($code);
            return 0;
        }
    }

    my $code = _source_code_fallback($source);
    return $code =~ /\buse\s+(?:threads\b|__threads_module__\b)/
      || $code =~ /\brequire\s*(?:\(\s*)?(?:threads\b|__threads_module__\b)/
      || _source_has_dynamic_require($code)
      || _source_has_conditional_threads_load($code) ? 1 : 0;
}

# _source_has_dynamic_require($code)
# Purpose: reject require expressions whose target is not a statically named
# module or a static quoted path. Input: Perl code with strings masked to
# module sentinels. Output: true for a dynamic or opaque require, otherwise
# false.
sub _source_has_dynamic_require {
    my ($code) = @_;
    while ( $code =~ /\brequire\b/g ) {
        my $tail = substr( $code, pos($code) );
        $tail =~ s/\A\s*//;
        my $before = substr( $code, 0, pos($code) - length('require') );
        $before =~ s/\s+\z//;
        next if $tail =~ /\A=>/;
        next if $before =~ /\$\w+(?:->)?\{\z/ && $tail =~ /\A\}/;
        my ( $argument, $remaining ) = $tail =~ /\A\(\s*([^()]*)\)(.*)\z/s;
        if ( !defined $argument ) {
            ( $argument, $remaining ) = $tail =~ /\A([^\s;()}]+)(.*)\z/s;
        }
        return 1 if !defined $argument;
        $argument =~ s/\A\s+|\s+\z//g;
        return 1 if $argument =~ /\A(?:__dynamic_module__|(?:do|eval|qx|qr)\b|\$|\@)/;
        return 1
          if $argument !~ /\A(?:[A-Za-z_][A-Za-z0-9_:]*|__static_module__|__threads_module__|v?\d+(?:\.\d+)*)\z/;
        $remaining //= '';
        $remaining =~ s/\A\s*//;
        return 1
          if length $remaining
          && $remaining !~ /\A(?:;|\}|if\b|unless\b|or\b|and\b|xor\b|for\b|foreach\b|while\b|until\b|\|\||&&)/;
    }
    return 0;
}

# _source_token_is_threads_module($token)
# Purpose: recognise a literal threads module operand in a PPI token. Input:
# one token that may be a word, quoted module path or qw list. Output: true
# when the token names threads or threads.pm, otherwise false.
sub _source_token_is_threads_module {
    my ($token) = @_;
    return 0 if !$token;
    return 1 if $token->isa('PPI::Token::Word') && $token->content eq 'threads';
    return 0
      if !$token->isa('PPI::Token::Quote')
      && !$token->isa('PPI::Token::QuoteLike::Words');
    return $token->content =~ /\A(?:['"]threads(?:\.pm)?['"]|q[qw]?\s*[({\[<]\s*threads(?:\.pm)?\s*[)}\]>]|q[qw]?\/threads(?:\.pm)?\/|qw\/\s*threads(?:\.pm)?(?:\s[^\/]*)?\/)\z/ ? 1 : 0;
}

# _source_token_is_dynamic_module($token)
# Purpose: determine whether a PPI module argument is dynamic or opaque and
# therefore cannot prove that a threads module is absent. Input: one PPI
# token. Output: true for non-static module expressions, otherwise false.
sub _source_token_is_dynamic_module {
    my ($token) = @_;
    return 0 if !$token;
    my $next = $token->snext_sibling;
    return 1
      if $next
      && $next->content !~ /\A(?:,|=>|;|\)|\}|if|unless|or|and|xor|for|foreach|while|until|\|\||&&)\z/;
    return 1 if $token->isa('PPI::Token::Symbol');
    if ( $token->isa('PPI::Token::Quote::Double')
        || $token->isa('PPI::Token::Quote::Interpolate') ) {
        return $token->content =~ /(?<!\\)(?:\\\\)*[\$\@]/ ? 1 : 0;
    }
    if ( $token->isa('PPI::Token::QuoteLike::Words') ) {
        return 1
          if $token->content =~ /\Aqw\s*(?:[({\[<]\s*threads(?:\.pm)?(?=\s|[)}\]>])|\/\s*threads(?:\.pm)?(?=\s|\/))/;
        return 0;
    }
    return 0
      if $token->isa('PPI::Token::Number')
      && $token->content =~ /\Av?\d+(?:\.\d+)*\z/;
    return 1 if $token->isa('PPI::Token::Quote') && $token->content =~ /\A(?:qx|qr)\b/;
    if ( $token->isa('PPI::Statement::Expression') ) {
        my @children = $token->schildren;
        return 1 if @children != 1;
        return _source_token_is_dynamic_module( $children[0] );
    }
    if ( $token->isa('PPI::Structure::List') ) {
        my @children = $token->schildren;
        return 1 if @children != 1;
        return _source_token_is_dynamic_module( $children[0] );
    }
    if ( $token->isa('PPI::Token::Word') ) {
        return 1 if $next && ref($next) =~ /\APPI::Structure::/;
        return 0;
    }
    return 0 if $token->isa('PPI::Token::Quote');
    return 1;
}

# _source_has_conditional_threads_load($code)
# Purpose: inspect the complete module argument after the top-level condition
# separator in a masked use-if statement. Input: Perl code with strings and
# comments masked. Output: true when threads is selected or the module target
# contains a dynamic expression, otherwise false.
sub _source_has_conditional_threads_load {
    my ($code) = @_;
    while ( $code =~ /\buse\s+if\b/g ) {
        my $cursor = pos($code);
        my $after_if = $cursor;
        $after_if++ while $after_if < length($code)
          && substr( $code, $after_if, 1 ) =~ /\s/;
        if ( substr( $code, $after_if, 1 ) eq '(' ) {
            my $depth = 0;
            my $outer_end;
            my $separator;
            my $separator_length = 0;
            for ( my $index = $after_if; $index < length $code; $index++ ) {
                my $character = substr( $code, $index, 1 );
                if ( $character eq '(' || $character eq '[' || $character eq '{' ) {
                    $depth++;
                    next;
                }
                if ( $character eq ')' || $character eq ']' || $character eq '}' ) {
                    $depth--;
                    if ( !$depth ) {
                        $outer_end = $index;
                        last;
                    }
                    next;
                }
                my $two_chars = substr( $code, $index, 2 );
                if ( $depth == 1 && !$separator && $two_chars eq '=>' ) {
                    $separator = $index;
                    $separator_length = 2;
                    next;
                }
                if ( $character eq ',' && $depth == 1 && !$separator ) {
                    $separator = $index;
                    $separator_length = 1;
                }
            }
            if ( !defined $separator && defined $outer_end ) {
                my $outside = $outer_end + 1;
                $outside++ while $outside < length($code)
                  && substr( $code, $outside, 1 ) =~ /\s/;
                my $outside_two = substr( $code, $outside, 2 );
                my $outside_separator_length = $outside_two eq '=>' ? 2
                  : substr( $code, $outside, 1 ) eq ',' ? 1 : 0;
                if ($outside_separator_length) {
                    my $module_start = $outside + $outside_separator_length;
                    return 1
                      if _source_conditional_module_is_dynamic( substr( $code, $module_start ) );
                    next;
                }
            }
            if ( defined $separator ) {
                my $module_start = $separator + $separator_length;
                my $module_end = length $code;
                my $module_depth = 1;
                for ( my $index = $module_start; $index < length $code; $index++ ) {
                    my $character = substr( $code, $index, 1 );
                    if ( $character eq '(' || $character eq '[' || $character eq '{' ) {
                        $module_depth++;
                        next;
                    }
                    if ( $character eq ')' || $character eq ']' || $character eq '}' ) {
                        $module_depth--;
                        if ( !$module_depth ) {
                            $module_end = $index;
                            last;
                        }
                        next;
                    }
                    if ( $character eq ',' && $module_depth == 1 ) {
                        $module_end = $index;
                        last;
                    }
                }
                my $module = substr( $code, $module_start, $module_end - $module_start );
                return 1 if _source_conditional_module_is_dynamic($module);
                next;
            }
            $cursor = $outer_end + 1 if defined $outer_end;
        }
        my $depth  = 0;
        for ( my $index = $cursor; $index < length $code; $index++ ) {
            my $character = substr( $code, $index, 1 );
            if ( $character eq '(' || $character eq '[' || $character eq '{' ) {
                $depth++;
                next;
            }
            if ( $character eq ')' || $character eq ']' || $character eq '}' ) {
                $depth-- if $depth > 0;
                next;
            }
            last if !$depth && $character eq ';';
            next if $depth;
            my $two_chars = substr( $code, $index, 2 );
            my $separator_length = $two_chars eq '=>' ? 2 : 1;
            next if substr( $code, $index, $separator_length ) ne ','
              && substr( $code, $index, $separator_length ) ne '=>';
            my $module = substr( $code, $index + $separator_length );
            return 1 if _source_conditional_module_is_dynamic($module);
            last;
        }
    }
    return 0;
}

# _source_conditional_module_is_dynamic($module)
# Purpose: prove the first use-if module operand is one static module token.
# Input: masked source text beginning at the module operand. Output: true when
# threads is selected or the operand contains dynamic or trailing expression
# syntax, otherwise false.
sub _source_conditional_module_is_dynamic {
    my ($module) = @_;
    $module =~ s/\A\s*//;
    my $parenthesis_count = 0;
    $parenthesis_count++ while $module =~ s/\A\s*\(\s*//;
    $module =~ s/\A\s*//;
    my ( $argument, $tail ) = $module =~ /\A([^\s;,()]+)(.*)\z/s;
    return 1 if defined $argument && $argument =~ /\A(?:threads\b|__threads_module__\b)/;
    for ( 1 .. $parenthesis_count ) {
        return 1 if !defined $tail || $tail !~ s/\A\s*\)//;
    }
    $tail =~ s/\A\s*// if defined $tail;
    return 1 if !defined $argument
      || $argument =~ /\A(?:__dynamic_module__|(?:do|eval|qx|qr)\b|\$|\@)/
      || $argument !~ /\A(?:[A-Za-z_][A-Za-z0-9_:]*|__static_module__|__threads_module__|v?\d+(?:\.\d+)*)\z/
      || ( defined $tail && length $tail && $tail !~ /\A(?:,|=>|;|\))/ );
    return 0;
}

# _source_has_direct_fork($source, $use_ppi)
# Purpose: detect executable calls to Perl's fork builtin while ignoring
# comments, POD, strings and names that merely contain the word. Input:
# source text and an optional boolean selecting the dependency-free fallback.
# Output: true for a direct fork call, otherwise false.
sub _source_has_direct_fork {
    my ( $source, $use_ppi ) = @_;
    return 0 if !defined $source;

    if ( !defined $use_ppi ) {
        $use_ppi = eval { require PPI; 1 } ? 1 : 0;
    }
    if ($use_ppi) {
        my $candidate = $source;
        $candidate =~ s/^__(?:END|DATA)__\b.*\z//ms;
        $candidate =~ s/^[ \t]*#.*$//gm;
        return 0 if $candidate !~ /\bfork\b/;
        my $doc = eval { PPI::Document->new( \$source, readonly => 1 ) };
        if ($doc) {
            my $words = $doc->find('PPI::Token::Word') || [];
            for my $word (@$words) {
                my $name = $word->content;
                next if $name ne 'fork' && $name ne 'CORE::fork';
                my $previous = $word->sprevious_sibling;
                next if $previous && $previous->content eq '->';
                next if $previous && $previous->content eq 'sub';
                my $parent = $word->parent;
                my $next = $word->snext_sibling;
                next if $name eq 'fork' && $next && $next->content eq '=>';
                next if $name eq 'fork' && $parent && $parent->parent
                  && $parent->parent->isa('PPI::Structure::Subscript')
                  && ( !$next || $next->content !~ /\A\(/ );
                return 1;
            }
            my $quotes = $doc->find('PPI::Token::Quote::Double') || [];
            my $interpolating_quotes = $doc->find('PPI::Token::Quote::Interpolate') || [];
            my @quote_tokens = ( @$quotes, @$interpolating_quotes );
            return 1
              if grep { _source_has_direct_fork( _interpolated_source( $_->content ), 0 ) }
              @quote_tokens;
            return 0;
        }
    }

    my $code = _source_code_fallback($source);
    $code =~ s/\bsub\s+(?:CORE::)?fork\b/ /g;
    $code =~ s/(^|[;{}]\s*)fork\s*:(?=\s*\{)/$1__fork_label__/gm;
    while ( $code =~ s/(\$(?:\w+|::\w+)(?:::\w+)*(?:(?:\{[^{}]*\}|\[[^\[\]]*\]))*?)\s*\{\s*fork\s*\}/$1/g ) { }
    $code =~ s/\$\w+\s*->\s*\{\s*fork\s*\}/ /g;
    $code =~ s/->\s*fork\b/ /g;
    return $code =~ /(?<![\w:\$])(?:CORE::)?fork\b(?!\s*=>)/
      ? 1 : 0;
}

# _source_code_fallback($source)
# Purpose: remove comments, POD, data and quoted text for the dependency-free
# source checks while retaining braced interpolation code and threads module
# arguments. Input: Perl source text. Output: executable source text with
# quoted threads module names retained as a private marker.
sub _source_code_fallback {
    my ($source) = @_;
    my $code = $source;
    $code =~ s/^__(?:END|DATA)__\b.*\z//ms;
    $code =~ s/^=(?!cut\b).*?^=cut\b[^\n]*(?:\n|\z)/ /gms;
    $code =~ s/^=cut\b[^\n]*(?:\n|\z)/ /g;
    $code =~ s{
        ("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|
         (?<![\$\@%])(?<!::)\b(?:qq|qw|qx|qr|q)\s*(?:\{[^{}]*\}|\([^()]*\)|\[[^\[\]]*\]|<[^<>]*>|/[^/]*/)|
         (?<![\$\@%])(?<!::)\b(?:qq|qw|qx|qr|q)\s*(?!=>|\})(?<delimiter>[^A-Za-z0-9\s])(?:\\.|(?!\k<delimiter>)[\s\S])*\k<delimiter>|
         (?<!\$)\#[^\n]*)
    }{
        my $quoted = $1;
        if ( $quoted =~ /\A\#/ ) {
            ' ';
        }
        elsif ( $quoted =~ /\A(?:"|')threads(?:\.pm)?(?:"|')\z/
            || $quoted =~ /\A(?:qq|qw|q)\s*[({\[<]\s*threads(?:\.pm)?\s*[)}\]>]\z/
            || $quoted =~ /\A(?:qq|qw|q)\/threads(?:\.pm)?\/\z/
            || $quoted =~ /\Aqw\s*[({\[<]\s*threads(?:\.pm)?(?:\s|[)}\]>])/
          || $quoted =~ /\Aqw\/\s*threads(?:\.pm)?(?:\s|\/)/ ) {
            '__threads_module__';
        }
        elsif ( my ( $quote_end, $content_start, $operator ) = _quote_like_bounds( $quoted, 0 ) ) {
            my $content = substr( $quoted, $content_start, $quote_end - $content_start );
            if ( ( $operator eq 'q' || $operator eq 'qq' )
                && $content =~ /\A\s*threads(?:\.pm)?\s*\z/ ) {
                '__threads_module__';
            }
            elsif ( $operator eq 'qw' && $content =~ /\A\s*threads(?:\.pm)?(?:\s|\z)/ ) {
                '__threads_module__';
            }
            elsif ( $operator eq 'qq' ) {
                my $interpolated = _interpolated_source($quoted);
                length $interpolated ? '__dynamic_module__ ' . $interpolated
                  : $quoted =~ /(?<!\\)(?:\\\\)*[\$\@]/ ? '__dynamic_module__' : '__static_module__';
            }
            elsif ( $operator eq 'qx' || $operator eq 'qr' ) {
                '__dynamic_module__';
            }
            else {
                '__static_module__';
            }
        }
        elsif ( $quoted =~ /\A"/ ) {
            my $interpolated = _interpolated_source($quoted);
            length $interpolated ? '__dynamic_module__ ' . $interpolated
              : $quoted =~ /(?<!\\)(?:\\\\)*[\$\@]/ ? '__dynamic_module__' : '__static_module__';
        }
        else {
            '__static_module__';
        }
    }gsex;
    return $code;
}

# _quote_like_bounds($source, $start)
# Purpose: find the closing delimiter and content range for a Perl quote-like
# operator so punctuation inside its literal does not change interpolation
# nesting. Input: a source string and the index of a possible q/qq/qw/qx/qr
# operator. Output: closing-delimiter index, content-start index and operator
# name, or an empty list when no closed operator begins there.
sub _quote_like_bounds {
    my ( $source, $start ) = @_;
    my $tail = substr( $source, $start );
    return if $tail =~ /\A(?:qq|qw|qx|qr|q)\s*(?:=>|\})/;
    return if $tail !~ /\A(qq|qw|qx|qr|q)\s*([^\w\s])/;
    my ( $operator, $opening ) = ( $1, $2 );
    my $content_start = $start + length($&);
    my %paired = ( '(' => ')', '[' => ']', '{' => '}', '<' => '>' );
    my $closing = $paired{$opening} // $opening;
    my $depth = 1;
    for ( my $index = $content_start; $index < length($source); $index++ ) {
        my $character = substr( $source, $index, 1 );
        if ( $character eq '\\' ) {
            $index++;
            next;
        }
        if ( $opening ne $closing && $character eq $opening ) {
            $depth++;
            next;
        }
        if ( $character eq $closing ) {
            $depth--;
            return ( $index, $content_start, $operator ) if !$depth;
        }
    }
    return;
}

# _interpolated_source($quoted)
# Purpose: preserve executable code in braced Perl string interpolation while
# masking literal text. Input: one interpolating string token. Output: the
# concatenated contents of its braced interpolation expressions, including
# expressions that contain nested braces.
sub _interpolated_source {
    my ($quoted) = @_;
    return '' if !defined $quoted;
    my $interpolated = '';
    my $offset = 0;
    while ( ( my $start = index( $quoted, '@{[', $offset ) ) >= 0 ) {
        my $slashes = 0;
        for ( my $index = $start - 1; $index >= 0 && substr( $quoted, $index, 1 ) eq '\\'; $index-- ) {
            $slashes++;
        }
        if ( $slashes % 2 ) {
            $offset = $start + 1;
            next;
        }
        my $expression_start = $start + 3;
        my $brace_depth = 1;
        my $bracket_depth = 1;
        my $quote = '';
        my $array_end;
        my $interpolation_end;
        for ( my $index = $expression_start; $index < length $quoted; $index++ ) {
            my $character = substr( $quoted, $index, 1 );
            if ($quote) {
                if ( $character eq '\\' ) {
                    $index++;
                    next;
                }
                $quote = '' if $character eq $quote;
                next;
            }
            if ( $character eq '\\' ) {
                $index++;
                next;
            }
            my $previous = $index ? substr( $quoted, $index - 1, 1 ) : '';
            if ( $previous !~ /[A-Za-z0-9_:\$\@%]/ ) {
                my ( $quote_end, $content_start, $operator ) = _quote_like_bounds( $quoted, $index );
                if ( defined $quote_end ) {
                    if ( $operator eq 'qq' ) {
                        my $nested = substr( $quoted, $content_start, $quote_end - $content_start );
                        $interpolated .= ' ' . _interpolated_source($nested);
                    }
                    $index = $quote_end;
                    next;
                }
            }
            if ( $character eq "'" && $index > 0 && $index + 1 < length($quoted)
                && substr( $quoted, $index - 1, 1 ) =~ /[A-Za-z0-9_]/
                && substr( $quoted, $index + 1, 1 ) =~ /[A-Za-z0-9_]/ ) {
                next;
            }
            if ( $character eq "'" || $character eq '"' || $character eq '`' ) {
                $quote = $character;
                next;
            }
            if ( $character eq '{' ) {
                $brace_depth++;
                next;
            }
            if ( $character eq '}' ) {
                $brace_depth--;
                if ( !$brace_depth ) {
                    $interpolation_end = $index + 1 if defined $array_end;
                    last;
                }
                next;
            }
            if ( $character eq '[' ) {
                $bracket_depth++;
                next;
            }
            if ( $character eq ']' ) {
                $bracket_depth--;
                $array_end = $index if !$bracket_depth;
            }
        }
        if ( defined $array_end && defined $interpolation_end ) {
            $interpolated .= ' ' . _source_code_fallback(
                substr( $quoted, $expression_start, $array_end - $expression_start )
            );
            $offset = $interpolation_end;
        }
        else {
            $offset = $start + 1;
        }
    }
    my $scalar_offset = 0;
    while ( ( my $start = index( $quoted, '${\\', $scalar_offset ) ) >= 0 ) {
        my $slashes = 0;
        for ( my $index = $start - 1; $index >= 0 && substr( $quoted, $index, 1 ) eq '\\'; $index-- ) {
            $slashes++;
        }
        if ( $slashes % 2 ) {
            $scalar_offset = $start + 1;
            next;
        }
        my $expression_start = $start + 3;
        my $brace_depth = 1;
        my $quote = '';
        my $interpolation_end;
        for ( my $index = $expression_start; $index < length($quoted); $index++ ) {
            my $character = substr( $quoted, $index, 1 );
            if ($quote) {
                if ( $character eq '\\' ) {
                    $index++;
                    next;
                }
                $quote = '' if $character eq $quote;
                next;
            }
            if ( $character eq '\\' ) {
                $index++;
                next;
            }
            my $previous = $index ? substr( $quoted, $index - 1, 1 ) : '';
            if ( $previous !~ /[A-Za-z0-9_:\$\@%]/ ) {
                my ( $quote_end, $content_start, $operator ) = _quote_like_bounds( $quoted, $index );
                if ( defined $quote_end ) {
                    if ( $operator eq 'qq' ) {
                        my $nested = substr( $quoted, $content_start, $quote_end - $content_start );
                        $interpolated .= ' ' . _interpolated_source($nested);
                    }
                    $index = $quote_end;
                    next;
                }
            }
            if ( $character eq "'" || $character eq '"' || $character eq '`' ) {
                $quote = $character;
                next;
            }
            if ( $character eq '{' ) {
                $brace_depth++;
                next;
            }
            if ( $character eq '}' ) {
                $brace_depth--;
                if ( !$brace_depth ) {
                    $interpolated .= ' ' . _source_code_fallback(
                        substr( $quoted, $expression_start, $index - $expression_start )
                    );
                    $interpolation_end = $index + 1;
                    last;
                }
            }
        }
        if ( defined $interpolation_end ) {
            $scalar_offset = $interpolation_end;
        }
        else {
            $scalar_offset = $start + 1;
        }
    }
    return $interpolated;
}

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
my $started = $server && eval { $server->start; 1 };
diag "server start failed: $@" if $server && !$started;

ok( $LOADED, 'Developer::Dashboard::WebSocket loads' ) or diag $LOAD_ERROR;

# The source pin: the module's own text must show core-only transport,
# GoRoutine concurrency, and none of the forbidden machinery.
{
    my $root   = Local::WebSocketProbe::repo_root();
    my $source = '';
    my $file   = File::Spec->catfile( $root, 'lib', 'Developer', 'Dashboard', 'WebSocket.pm' );
    if ( open my $fh, '<', $file ) {
        $source = do { local $/; <$fh> };
        close $fh;
    }
    my $companion_file = File::Spec->catfile(
        $root, 'lib', 'Developer', 'Dashboard', 'WebSocket', 'Companion.pm' );
    my $companion_source = '';
    if ( open my $fh, '<', $companion_file ) {
        $companion_source = do { local $/; <$fh> };
        close $fh;
    }
    ok( _source_has_threads_load( 'if (1) { require threads; }', 0 ),
        'source pin recognises an inline threads require' );
    ok( _source_has_threads_load( q{require 'threads.pm';}, 0 ),
        'source pin recognises a quoted threads require' );
    ok( _source_has_threads_load( q{require (threads);}, 0 ),
        'fallback source pin recognises a parenthesised threads require' );
    ok( _source_has_threads_load( 'require $module;', 0 ),
        'fallback source pin rejects a dynamic require whose module is unknown' );
    ok( _source_has_threads_load( 'require($module);', 0 ),
        'fallback source pin rejects a parenthesised dynamic require' );
    ok( _source_has_threads_load( 'require qw(threads);', 0 ),
        'fallback source pin recognises threads in a qw require' );
    ok( _source_has_threads_load( 'require (qw(threads));', 0 ),
        'fallback source pin recognises threads in a parenthesised qw require' );
    ok( _source_has_threads_load( 'require "$module";', 0 ),
        'fallback source pin rejects an interpolated require module' );
    ok( _source_has_threads_load( 'require qq{$module.pm};', 0 ),
        'fallback source pin rejects an interpolated qq require module' );
    ok( _source_has_threads_load( q{require "@m";}, 0 ),
        'fallback source pin rejects an interpolated at-sign module name' );
    ok( _source_has_threads_load( q{require "$::m";}, 0 ),
        'fallback source pin rejects an interpolated package variable module name' );
    ok( _source_has_threads_load( q{require "$4";}, 0 ),
        'fallback source pin rejects an interpolated capture variable module name' );
    ok( !_source_has_threads_load( q{require "\@m";}, 0 ),
        'fallback source pin permits an escaped literal at-sign module name' );
    ok( _source_has_threads_load( q{require "\\\\@m";}, 0 ),
        'fallback source pin detects interpolation after an escaped backslash' );
    ok( _source_has_threads_load( 'require (qq{$module.pm});', 0 ),
        'fallback source pin rejects a parenthesised interpolated qq require module' );
    ok( _source_has_threads_load(
            q{sub module_name { 'threads.pm' } require "@{[ module_name ]}";}, 0 ),
        'fallback source pin keeps executable module interpolation dynamic' );
    ok( _source_has_threads_load( q{require("$module.pm");}, 0 ),
        'fallback source pin rejects a parenthesised interpolated double-quoted require module' );
    ok( _source_has_threads_load( 'require(q{threads.pm});', 0 ),
        'fallback source pin recognises threads in a parenthesised q require' );
    ok( _source_has_threads_load( 'require(qq{threads.pm});', 0 ),
        'fallback source pin recognises threads in a parenthesised qq require' );
    ok( _source_has_threads_load( 'require q/threads.pm/;', 0 ),
        'fallback source pin recognises threads in a slash-delimited q require' );
    ok( _source_has_threads_load( 'require q!threads.pm!;', 0 ),
        'fallback source pin recognises threads in a non-paired q require' );
    ok( _source_has_threads_load( 'require qq/threads.pm/;', 0 ),
        'fallback source pin recognises threads in a slash-delimited qq require' );
    ok( _source_has_threads_load( 'require qw/threads.pm/;', 0 ),
        'fallback source pin recognises threads in a slash-delimited qw require' );
    ok( _source_has_threads_load( 'require q{thr} . q{eads.pm};', 0 ),
        'fallback source pin rejects a concatenated require module' );
    ok( _source_has_threads_load( 'require(q{thr}.q{eads.pm});', 0 ),
        'fallback source pin rejects a parenthesised concatenated require module' );
    ok( _source_has_threads_load( 'require "thr" . $suffix;', 0 ),
        'fallback source pin rejects a quoted require module with a variable suffix' );
    ok( _source_has_threads_load( 'require module_name();', 0 ),
        'fallback source pin rejects a callable require module' );
    ok( _source_has_threads_load( 'require do { "threads" };', 0 ),
        'fallback source pin rejects an expression-built require module' );
    ok( _source_has_threads_load( 'require qx{printf threads};', 0 ),
        'fallback source pin rejects a command-built require module' );
    ok( !_source_has_threads_load( q{require "JSON::XS";}, 0 ),
        'fallback source pin permits a static quoted non-threads module' );
    ok( !_source_has_threads_load( q{require('File/Spec.pm');}, 0 ),
        'fallback source pin permits a parenthesised static module path' );
    ok( !_source_has_threads_load( q{if (1) { require "JSON::XS" }}, 0 ),
        'fallback source pin permits a static require before a block end' );
    ok( !_source_has_threads_load( q{require qq{JSON::XS};}, 0 ),
        'fallback source pin permits a static qq module path' );
    ok( !_source_has_threads_load( 'require 5.038;', 0 ),
        'fallback source pin permits a static Perl version requirement' );
    ok( !_source_has_threads_load( 'require 5.010;', 0 ),
        'fallback source pin permits a common static Perl version requirement' );
    ok( !_source_has_threads_load( 'require v5.10.0;', 0 ),
        'fallback source pin permits a dotted Perl v-string requirement' );
    ok( !_source_has_threads_load( 'require domain;', 0 ),
        'fallback source pin permits a static module beginning with do' );
    ok( !_source_has_threads_load( q{my %h = (require => 1);}, 0 ),
        'fallback source pin ignores require used as an autoquoted hash key' );
    ok( !_source_has_threads_load( q{$h{require};}, 0 ),
        'fallback source pin ignores require used as a bareword hash subscript' );
    for my $modifier (qw(for foreach while until xor)) {
        ok( !_source_has_threads_load( "require JSON::XS $modifier 1;", 0 ),
            "fallback source pin permits a static require with $modifier modifier" );
    }
    ok( _source_has_threads_load( 'use if $enabled, $module;', 0 ),
        'fallback source pin rejects a dynamic conditional module load' );
    ok( !_source_has_threads_load( 'use if $enabled, (qw(JSON::XS));', 0 ),
        'fallback source pin permits a static parenthesised module list' );
    ok( _source_has_threads_load( 'use if $enabled, module_name();', 0 ),
        'fallback source pin rejects a callable conditional module load' );
    ok( _source_has_threads_load( q{use if $enabled, do { 'threads' };}, 0 ),
        'fallback source pin rejects an expression-built conditional module' );
    ok( _source_has_threads_load( q{use if 1, 'thr' . 'eads';}, 0 ),
        'fallback source pin rejects a concatenated conditional module' );
    ok( _source_has_threads_load( q{use if (1, 'threads');}, 0 ),
        'fallback source pin recognises threads in a parenthesised conditional list' );
    ok( _source_has_threads_load( q{use if (1, 'threads'), 'stringify';}, 0 ),
        'fallback source pin sees a threads module before parenthesised import arguments' );
    ok( _source_has_threads_load( q{use if (1, qw/ threads stringify /), 'stringify';}, 0 ),
        'fallback source pin sees threads in a parenthesised padded qw module list' );
    ok( _source_has_threads_load( q{use if (1, $module);}, 0 ),
        'fallback source pin rejects a dynamic module in a parenthesised conditional list' );
    ok( !_source_has_threads_load( q{use if (1, 'constant');}, 0 ),
        'fallback source pin permits a static module in a parenthesised conditional list' );
    ok( !_source_has_threads_load( q{use if 1, 'feature' => 'say';}, 0 ),
        'fallback source pin permits a static conditional import with a fat comma' );
    ok( _source_has_threads_load( q{use if (1 => 'threads');}, 0 ),
        'fallback source pin recognises a parenthesised fat-comma threads target' );
    ok( !_source_has_threads_load( q{use if (1, 2), 'threads';}, 0 ),
        'fallback source pin does not treat a parenthesised import argument as module' );
    ok( _source_has_threads_load( q{use if 1, qw(threads stringify);}, 0 ),
        'fallback source pin finds threads at the start of conditional qw imports' );
    ok( _source_has_threads_load( 'require qw<threads.pm>;', 0 ),
        'fallback source pin recognises threads in angle-delimited qw require' );
    ok( _source_has_threads_load( 'require qw/ threads.pm /;', 0 ),
        'fallback source pin recognises threads after whitespace in slash qw require' );
    ok( _source_has_threads_load( 'use if 1, qw/ threads stringify /;', 0 ),
        'fallback source pin recognises threads after whitespace in slash qw import' );
    ok( _source_has_threads_load( 'my $x = "@{[require threads]}";', 0 ),
        'fallback source pin finds require inside executable interpolation' );
    ok( _source_has_threads_load( 'my $x = qq{@{[require threads]}};', 0 ),
        'fallback source pin finds require inside executable qq interpolation' );
    ok( !_source_has_threads_load( 'my $x = qq{require threads;};', 0 ),
        'fallback source pin ignores require text in static qq content' );
    ok( !_source_has_threads_load(
            qq{my \$note = "require threads;"; # require threads;\n__END__\nrequire threads;\n}, 0 ),
        'source pin ignores strings, comments and POD when checking threads' );
    ok( _source_has_threads_load( 'use if $enabled, qw(threads);', 0 ),
        'fallback source pin recognises a conditional qw threads load' );
    ok( _source_has_threads_load( 'use if $enabled, q{threads};', 0 ),
        'fallback source pin recognises a conditional q threads load' );
    ok( _source_has_threads_load( 'use if $enabled, (qw(threads));', 0 ),
        'fallback source pin recognises a parenthesised conditional threads load' );
    ok( _source_has_threads_load( q{use if $enabled => 'threads';}, 0 ),
        'fallback source pin recognises the conditional fat-comma separator' );
    ok( _source_has_threads_load( q{use if index($^O, 'linux') >= 0, 'threads';}, 0 ),
        'fallback source pin finds the module after a nested condition comma' );
    ok( !_source_has_threads_load( q{use if 1, 'constant', threads => 1;}, 0 ),
        'fallback source pin checks only the conditional module argument' );
    ok( !_source_has_threads_load( q{use if $threads, 'constant';}, 0 ),
        'fallback source pin ignores threads in the conditional expression' );
    ok( _source_has_direct_fork( 'fork or die;', 0 ),
        'source pin recognises a bare fork before an error branch' );
    ok( _source_has_direct_fork( 'CORE::fork;', 0 ),
        'source pin recognises a qualified bare fork' );
    ok( _source_has_direct_fork( 'defined( my $pid = fork )', 0 ),
        'fallback source pin recognises a fork in a defined expression' );
    ok( _source_has_direct_fork( 'fork // die;', 0 ),
        'fallback source pin recognises a fork before defined-or' );
    ok( _source_has_direct_fork( 'fork ? 1 : 0', 0 ),
        'fallback source pin recognises a fork in a conditional expression' );
    ok( _source_has_direct_fork( 'fork == 0', 0 ),
        'fallback source pin recognises a fork in a comparison' );
    ok( !_source_has_direct_fork( q{my $fork = 0; # do not fork}, 0 ),
        'source pin ignores variable names and comments when checking fork' );
    ok( !_source_has_direct_fork( q{my %calls = ( fork => 0 )}, 0 ),
        'source pin ignores an autoquoted fork hash key' );
    ok( !_source_has_direct_fork( q{$h{fork} = 1; $obj->{fork}; $h{a}{fork};}, 0 ),
        'fallback source pin ignores bareword hash subscripts' );
    ok( !_source_has_direct_fork( q{my $x = $Package::q{fork};}, 0 ),
        'fallback source pin ignores a bareword hash key on a package-qualified variable' );
    ok( _source_has_direct_fork( q{fork; my $x = $h{fork};}, 0 ),
        'fallback source pin keeps an executable fork before a trailing literal fork key' );
    ok( !_source_has_direct_fork( q{my $x = $::q{fork};}, 0 ),
        'fallback source pin recognises main-package shorthand for a literal fork key' );
    ok( !_source_has_direct_fork( q{my $x = $::Package::q{fork};}, 0 ),
        'fallback source pin recognises nested package names after the main namespace' );
    ok( _source_has_direct_fork( q{my $x = $::jobs[fork()]{fork};}, 0 ),
        'fallback source pin preserves executable fork in a main-package subscript chain' );
    ok( _source_has_direct_fork( q{my $x = $Package::jobs[fork()]{fork};}, 0 ),
        'fallback source pin preserves executable fork in a qualified subscript chain' );
    ok( !_source_has_direct_fork( q{my $x = $::jobs{fork}[0]{task};}, 0 ),
        'fallback source pin masks an earlier literal key in a main-package subscript chain' );
    ok( !_source_has_direct_fork( q{my $x = $Package::jobs{fork}[0]{task};}, 0 ),
        'fallback source pin masks an earlier literal key in a qualified subscript chain' );
    ok( !_source_has_direct_fork( q{my $x = $::jobs{fork}[0]{fork};}, 0 ),
        'fallback source pin masks earlier literal fork keys in a main-package chain' );
    ok( !_source_has_direct_fork( q{my $x = $Package::jobs{fork}[0]{fork};}, 0 ),
        'fallback source pin masks earlier literal fork keys in a qualified chain' );
    ok( _source_has_direct_fork( q{my $x = $::jobs{fork}[fork()]{fork};}, 0 ),
        'fallback source pin retains executable fork between literal fork keys' );
    ok( !_source_has_direct_fork( q{my $x = "@{[ $Package::q{fork} ]}";}, 0 ),
        'fallback source pin ignores a package-qualified bareword hash key in interpolation' );
    ok( _source_has_direct_fork( q{my $pid = $enabled ? fork : undef;}, 0 ),
        'fallback source pin recognises fork in a ternary true branch' );
    ok( !_source_has_direct_fork( q{fork: { 1; }}, 0 ),
        'fallback source pin ignores a statement label named fork' );
    ok( _source_has_direct_fork( q{my $pid = "@{[fork()]}";}, 0 ),
        'fallback source pin recognises executable interpolation' );
    ok( !_source_has_direct_fork( q{my $text = "${fork}ed";}, 0 ),
        'fallback source pin ignores a braced scalar variable interpolation' );
    ok( _source_has_direct_fork( q{my $text = "${\fork()}";}, 0 ),
        'fallback source pin recognises executable scalar reference interpolation' );
    ok( _source_has_direct_fork( q{my $text = "${\$Package::q{fork()}}";}, 0 ),
        'fallback source pin recognises a fork call inside a scalar-reference subscript' );
    ok( !_source_has_direct_fork( q{my $text = "${\$Package::q{'fork'}}";}, 0 ),
        'fallback source pin ignores a quoted literal key inside scalar-reference interpolation' );
    ok( !_source_has_direct_fork( q{my $text = "@{[ $Package::q{'fork'} ]}";}, 0 ),
        'fallback source pin ignores a quoted literal key inside array interpolation' );
    ok( _source_has_direct_fork( q{my $text = "@{[ q!#!, fork() ]}";}, 0 ),
        'fallback source pin preserves executable fork after a hash-delimited quote' );
    ok( _source_has_direct_fork( q{my $text = "@{[ $h{q}, fork(), $h{x} ]}";}, 0 ),
        'fallback source pin preserves fork between bare q hash keys' );
    ok( _source_has_direct_fork( q{my $text = "@{[ q => fork(), x => 1 ]}";}, 0 ),
        'fallback source pin preserves fork after a q fat-comma key' );
    ok( _source_has_direct_fork( q{my $text = qq!@{[ fork() ]}!;}, 0 ),
        'fallback source pin preserves executable fork inside a non-paired qq quote' );
    ok( !_source_has_direct_fork( q{my $text = "@{[ $Package::q{q!fork!} ]}";}, 0 ),
        'fallback source pin masks a non-paired quote inside array interpolation' );
    ok( !_source_has_direct_fork( q{my $text = "${\$Package::q{q!fork!}}";}, 0 ),
        'fallback source pin masks a non-paired quote inside scalar-reference interpolation' );
    ok( _source_has_direct_fork( 'my $x = qq{@{[fork()]}};', 0 ),
        'fallback source pin finds fork inside executable qq interpolation' );
    ok( _source_has_direct_fork( q{my $x = "@{[ $h{q}, fork() ]}";}, 0 ),
        'fallback source pin finds fork after a q-like hash key in interpolation' );
    ok( _source_has_direct_fork( q{my $x = "@{[ $q, fork() ]}";}, 0 ),
        'fallback source pin finds fork after a q-like variable in interpolation' );
    ok( _source_has_direct_fork( q{my $x = "@{[ q => fork() ]}";}, 0 ),
        'fallback source pin finds fork after a q-like fat-comma key in interpolation' );
    ok( _source_has_direct_fork( q{my $x = "@{[ q=>fork() ]}";}, 0 ),
        'fallback source pin finds fork immediately after a fat comma in interpolation' );
    ok( _source_has_direct_fork( q{my $x = "@{[ $q[fork()] ]}";}, 0 ),
        'fallback source pin finds fork in a subscript on a q-like variable' );
    ok( _source_has_direct_fork( q{my $x = "@{[ $Package::q[fork()] ]}";}, 0 ),
        'fallback source pin finds fork in a subscript on a package-qualified q-like variable' );
    ok( _source_has_direct_fork( q{my $x = "@{[ $Package::q{fork()} ]}";}, 0 ),
        'fallback source pin finds fork in a brace subscript on a package-qualified q-like variable' );
    ok( !_source_has_direct_fork( q{my $x = $enabled ? 1 :q{fork()};}, 0 ),
        'fallback source pin masks a q quote after a ternary colon' );
    ok( !_source_has_direct_fork( q{my $x = $enabled ? 1 :qq{fork()};}, 0 ),
        'fallback source pin masks a qq quote after a ternary colon' );
    ok( !_source_has_direct_fork( q{my $x = $object->fork();}, 0 ),
        'fallback source pin ignores a method named fork after an arrow' );
    ok( !_source_has_direct_fork( q{my $x = $object-> fork();}, 0 ),
        'fallback source pin ignores a method named fork after a spaced arrow' );
    ok( !_source_has_direct_fork( "my \$x = \$object->\nfork();", 0 ),
        'fallback source pin ignores a method named fork after a multiline arrow' );
    ok( !_source_has_direct_fork( 'my $x = qq{fork;};', 0 ),
        'fallback source pin ignores fork text in static qq content' );
    ok( _source_has_direct_fork( 'my $x = "@{[do { fork() }]}";', 0 ),
        'fallback source pin finds fork inside interpolation with nested braces' );
    ok( _source_has_direct_fork( "my \$x = \"\@{[do { q{'}; fork() }]}\";", 0 ),
        'fallback source pin finds fork after a quote inside q interpolation' );
    ok( _source_has_direct_fork( "my \$x = \"\@{[Package'Name::function(); fork()]}\";", 0 ),
        'fallback source pin finds fork after a package separator apostrophe' );
    ok( _source_has_direct_fork( "my \$x = 1; # don't\nfork;", 0 ),
        'fallback source pin does not let comment apostrophes hide fork' );
    ok( _source_has_threads_load( "my \$x = 1; # don't\nrequire threads;", 0 ),
        'fallback source pin does not let comment apostrophes hide threads' );
    ok( _source_has_direct_fork( q{my $n = $#items; fork;}, 0 ),
        'fallback source pin preserves Perl array-index syntax before fork' );
    ok( _source_has_direct_fork( q{do { fork }}, 0 ),
        'fallback source pin recognises fork inside a do block' );
    ok( _source_has_direct_fork( q{if ($x) { 1 } { fork }}, 0 ),
        'fallback source pin recognises fork in a bare block' );
    ok( _source_has_direct_fork( q{$h{CORE::fork}}, 0 ),
        'fallback source pin recognises a qualified fork in a hash expression' );
    ok( _source_has_direct_fork( q{$h{fork()}}, 0 ),
        'fallback source pin recognises a fork call in a hash expression' );
    ok( !_source_has_direct_fork( "=head1 Example\nfork\n=cut\n", 0 ),
        'fallback source pin ignores fork examples in POD' );
    SKIP: {
        my $ppi_available = eval { require PPI; 1 };
        skip 'optional PPI parser is unavailable; dependency-free assertions cover this host', 127
          if !$ppi_available;
        ok( _source_has_threads_load( 'if (1) { require threads; }', 1 ),
            'PPI source pin recognises an inline threads require' );
        ok( _source_has_threads_load( q{require 'threads.pm';}, 1 ),
            'PPI source pin recognises a quoted threads require' );
        ok( _source_has_threads_load( q{require (threads);}, 1 ),
            'PPI source pin recognises a parenthesised threads require' );
        ok( _source_has_threads_load( 'require $module;', 1 ),
            'PPI source pin rejects a dynamic require whose module is unknown' );
        ok( _source_has_threads_load( 'require($module);', 1 ),
            'PPI source pin rejects a parenthesised dynamic require' );
        ok( _source_has_threads_load( 'require qw(threads);', 1 ),
            'PPI source pin recognises threads in a qw require' );
        ok( _source_has_threads_load( 'require (qw(threads));', 1 ),
            'PPI source pin recognises threads in a parenthesised qw require' );
        ok( _source_has_threads_load( 'require "$module";', 1 ),
            'PPI source pin rejects an interpolated require module' );
        ok( _source_has_threads_load( 'require qq{$module.pm};', 1 ),
            'PPI source pin rejects an interpolated qq require module' );
        ok( _source_has_threads_load( q{require "@m";}, 1 ),
            'PPI source pin rejects an interpolated at-sign module name' );
        ok( _source_has_threads_load( q{require "$::m";}, 1 ),
            'PPI source pin rejects an interpolated package variable module name' );
        ok( _source_has_threads_load( q{require "$4";}, 1 ),
            'PPI source pin rejects an interpolated capture variable module name' );
        ok( !_source_has_threads_load( q{require "\@m";}, 1 ),
            'PPI source pin permits an escaped literal at-sign module name' );
        ok( _source_has_threads_load( q{require "\\\\@m";}, 1 ),
            'PPI source pin detects interpolation after an escaped backslash' );
        ok( _source_has_threads_load( 'require (qq{$module.pm});', 1 ),
            'PPI source pin rejects a parenthesised interpolated qq require module' );
        ok( _source_has_threads_load(
                q{sub module_name { 'threads.pm' } require "@{[ module_name ]}";}, 1 ),
            'PPI source pin keeps executable module interpolation dynamic' );
        ok( _source_has_threads_load( q{require("$module.pm");}, 1 ),
            'PPI source pin rejects a parenthesised interpolated double-quoted require module' );
        ok( _source_has_threads_load( 'require(q{threads.pm});', 1 ),
            'PPI source pin recognises threads in a parenthesised q require' );
        ok( _source_has_threads_load( 'require(qq{threads.pm});', 1 ),
            'PPI source pin recognises threads in a parenthesised qq require' );
        ok( _source_has_threads_load( 'require q/threads.pm/;', 1 ),
            'PPI source pin recognises threads in a slash-delimited q require' );
        ok( _source_has_threads_load( 'require q!threads.pm!;', 1 ),
            'PPI source pin recognises threads in a non-paired q require' );
        ok( _source_has_threads_load( 'require qq/threads.pm/;', 1 ),
            'PPI source pin recognises threads in a slash-delimited qq require' );
        ok( _source_has_threads_load( 'require qw/threads.pm/;', 1 ),
            'PPI source pin recognises threads in a slash-delimited qw require' );
        ok( _source_has_threads_load( 'require q{thr} . q{eads.pm};', 1 ),
            'PPI source pin rejects a concatenated require module' );
        ok( _source_has_threads_load( 'require(q{thr}.q{eads.pm});', 1 ),
            'PPI source pin rejects a parenthesised concatenated require module' );
        ok( _source_has_threads_load( 'require "thr" . $suffix;', 1 ),
            'PPI source pin rejects a quoted require module with a variable suffix' );
        ok( _source_has_threads_load( 'require module_name();', 1 ),
            'PPI source pin rejects a callable require module' );
        ok( _source_has_threads_load( 'require do { "threads" };', 1 ),
            'PPI source pin rejects an expression-built require module' );
        ok( _source_has_threads_load( 'require qx{printf threads};', 1 ),
            'PPI source pin rejects a command-built require module' );
        ok( !_source_has_threads_load( q{require "JSON::XS";}, 1 ),
            'PPI source pin permits a static quoted non-threads module' );
        ok( !_source_has_threads_load( q{require('File/Spec.pm');}, 1 ),
            'PPI source pin permits a parenthesised static module path' );
        ok( !_source_has_threads_load( q{if (1) { require "JSON::XS" }}, 1 ),
            'PPI source pin permits a static require before a block end' );
        ok( !_source_has_threads_load( q{require qq{JSON::XS};}, 1 ),
            'PPI source pin permits a static qq module path' );
        ok( !_source_has_threads_load( 'require 5.038;', 1 ),
            'PPI source pin permits a static Perl version requirement' );
        ok( !_source_has_threads_load( 'require 5.010;', 1 ),
            'PPI source pin permits a common static Perl version requirement' );
        ok( !_source_has_threads_load( 'require v5.10.0;', 1 ),
            'PPI source pin permits a dotted Perl v-string requirement' );
        ok( !_source_has_threads_load( 'require domain;', 1 ),
            'PPI source pin permits a static module beginning with do' );
        ok( !_source_has_threads_load( q{my %h = (require => 1);}, 1 ),
            'PPI source pin ignores require used as an autoquoted hash key' );
        ok( !_source_has_threads_load( q{$h{require};}, 1 ),
            'PPI source pin ignores require used as a bareword hash subscript' );
        for my $modifier (qw(for foreach while until xor)) {
            ok( !_source_has_threads_load( "require JSON::XS $modifier 1;", 1 ),
                "PPI source pin permits a static require with $modifier modifier" );
        }
        ok( _source_has_threads_load( 'use if $enabled, $module;', 1 ),
            'PPI source pin rejects a dynamic conditional module load' );
        ok( _source_has_threads_load( 'use if $enabled, module_name();', 1 ),
            'PPI source pin rejects a callable conditional module load' );
        ok( _source_has_threads_load( q{use if $enabled, do { 'threads' };}, 1 ),
            'PPI source pin rejects an expression-built conditional module' );
        ok( _source_has_threads_load( q{use if 1, 'thr' . 'eads';}, 1 ),
            'PPI source pin rejects a concatenated conditional module' );
        ok( _source_has_threads_load( q{use if (1, 'threads');}, 1 ),
            'PPI source pin recognises threads in a parenthesised conditional list' );
        ok( _source_has_threads_load( q{use if (1, 'threads'), 'stringify';}, 1 ),
            'PPI source pin sees a threads module before parenthesised import arguments' );
        ok( _source_has_threads_load( q{use if (1, qw/ threads stringify /), 'stringify';}, 1 ),
            'PPI source pin sees threads in a parenthesised padded qw module list' );
        ok( _source_has_threads_load( q{use if (1, $module);}, 1 ),
            'PPI source pin rejects a dynamic module in a parenthesised conditional list' );
        ok( !_source_has_threads_load( q{use if (1, 'constant');}, 1 ),
            'PPI source pin permits a static module in a parenthesised conditional list' );
        ok( !_source_has_threads_load( q{use if 1, 'feature' => 'say';}, 1 ),
            'PPI source pin permits a static conditional import with a fat comma' );
        ok( _source_has_threads_load( q{use if (1 => 'threads');}, 1 ),
            'PPI source pin recognises a parenthesised fat-comma threads target' );
        ok( !_source_has_threads_load( q{use if (1, 2), 'threads';}, 1 ),
            'PPI source pin does not treat a parenthesised import argument as module' );
        ok( _source_has_threads_load( q{use if 1, qw(threads stringify);}, 1 ),
            'PPI source pin finds threads at the start of conditional qw imports' );
        ok( _source_has_threads_load( 'require qw<threads.pm>;', 1 ),
            'PPI source pin recognises threads in angle-delimited qw require' );
        ok( _source_has_threads_load( 'require qw/ threads.pm /;', 1 ),
            'PPI source pin recognises threads after whitespace in slash qw require' );
        ok( _source_has_threads_load( 'use if 1, qw/ threads stringify /;', 1 ),
            'PPI source pin recognises threads after whitespace in slash qw import' );
        ok( _source_has_threads_load( 'my $x = "@{[require threads]}";', 1 ),
            'PPI source pin finds require inside executable interpolation' );
        ok( _source_has_threads_load( 'my $x = qq{@{[require threads]}};', 1 ),
            'PPI source pin finds require inside executable qq interpolation' );
        ok( !_source_has_threads_load( 'my $x = qq{require threads;};', 1 ),
            'PPI source pin ignores require text in static qq content' );
        ok( _source_has_threads_load( 'use if $enabled, qw(threads);', 1 ),
            'PPI source pin recognises a conditional qw threads load' );
        ok( _source_has_threads_load( 'use if $enabled, q{threads};', 1 ),
            'PPI source pin recognises a conditional q threads load' );
        ok( _source_has_threads_load( 'use if $enabled, (qw(threads));', 1 ),
            'PPI source pin recognises a conditional parenthesised threads list' );
        ok( _source_has_threads_load( q{use if $enabled => 'threads';}, 1 ),
            'PPI source pin recognises the conditional fat-comma separator' );
        ok( _source_has_threads_load( q{use if index($^O, 'linux') >= 0, 'threads';}, 1 ),
            'PPI source pin finds the module after a nested condition comma' );
        ok( _source_has_direct_fork( 'defined( my $pid = fork )', 1 ),
            'PPI source pin recognises a fork in a defined expression' );
        ok( _source_has_direct_fork( 'fork // die;', 1 ),
            'PPI source pin recognises a fork before defined-or' );
        ok( _source_has_direct_fork( 'fork ? 1 : 0', 1 ),
            'PPI source pin recognises a fork in a conditional expression' );
        ok( _source_has_direct_fork( 'fork == 0', 1 ),
            'PPI source pin recognises a fork in a comparison' );
        ok( !_source_has_direct_fork( q{my $fork = 0; # do not fork}, 1 ),
            'PPI source pin ignores variable names and comments when checking fork' );
        ok( !_source_has_direct_fork( q{my %calls = ( fork => 0 )}, 1 ),
            'PPI source pin ignores an autoquoted fork hash key' );
        ok( !_source_has_threads_load( q{use if 1, 'constant', threads => 1;}, 1 ),
            'PPI source pin checks only the conditional module argument' );
        ok( !_source_has_threads_load( q{use if $threads, 'constant';}, 1 ),
            'PPI source pin ignores threads in the conditional expression' );
        ok( !_source_has_direct_fork( q{$h{fork} = 1; $obj->{fork}; $h{a}{fork};}, 1 ),
            'PPI source pin ignores bareword hash subscripts' );
        ok( !_source_has_direct_fork( q{my $x = $Package::q{fork};}, 1 ),
            'PPI source pin ignores a bareword hash key on a package-qualified variable' );
        ok( _source_has_direct_fork( q{fork; my $x = $h{fork};}, 1 ),
            'PPI source pin keeps an executable fork before a trailing literal fork key' );
        ok( !_source_has_direct_fork( q{my $x = $::q{fork};}, 1 ),
            'PPI source pin recognises main-package shorthand for a literal fork key' );
        ok( !_source_has_direct_fork( q{my $x = $::Package::q{fork};}, 1 ),
            'PPI source pin recognises nested package names after the main namespace' );
        ok( _source_has_direct_fork( q{my $x = "@{[ $::jobs[fork()]{fork} ]}";}, 1 ),
            'PPI source pin preserves executable fork in an interpolated main-package subscript chain' );
        ok( _source_has_direct_fork( q{my $x = "@{[ $Package::jobs[fork()]{fork} ]}";}, 1 ),
            'PPI source pin preserves executable fork in an interpolated qualified subscript chain' );
        ok( !_source_has_direct_fork( q{my $x = "@{[ $::jobs{fork}[0]{task} ]}";}, 1 ),
            'PPI source pin masks an earlier literal key in an interpolated main-package chain' );
        ok( !_source_has_direct_fork( q{my $x = "@{[ $Package::jobs{fork}[0]{task} ]}";}, 1 ),
            'PPI source pin masks an earlier literal key in an interpolated qualified chain' );
        ok( !_source_has_direct_fork( q{my $x = "@{[ $::jobs{fork}[0]{fork} ]}";}, 1 ),
            'PPI source pin masks earlier literal fork keys in an interpolated main-package chain' );
        ok( !_source_has_direct_fork( q{my $x = "@{[ $Package::jobs{fork}[0]{fork} ]}";}, 1 ),
            'PPI source pin masks earlier literal fork keys in an interpolated qualified chain' );
        ok( _source_has_direct_fork( q{my $x = "@{[ $::jobs{fork}[fork()]{fork} ]}";}, 1 ),
            'PPI source pin retains executable fork between interpolated literal fork keys' );
        ok( !_source_has_direct_fork( q{my $x = "@{[ $Package::q{fork} ]}";}, 1 ),
            'PPI source pin ignores a package-qualified bareword hash key in interpolation' );
        ok( _source_has_direct_fork( q{my $pid = $enabled ? fork : undef;}, 1 ),
            'PPI source pin recognises fork in a ternary true branch' );
        ok( !_source_has_direct_fork( q{fork: { 1; }}, 1 ),
            'PPI source pin ignores a statement label named fork' );
        ok( _source_has_direct_fork( q{my $pid = "@{[fork()]}";}, 1 ),
            'PPI source pin recognises executable interpolation' );
        ok( !_source_has_direct_fork( q{my $text = "${fork}ed";}, 1 ),
            'PPI source pin ignores a braced scalar variable interpolation' );
        ok( _source_has_direct_fork( q{my $text = "${\fork()}";}, 1 ),
            'PPI source pin recognises executable scalar reference interpolation' );
        ok( _source_has_direct_fork( q{my $text = "${\$Package::q{fork()}}";}, 1 ),
            'PPI source pin recognises a fork call in scalar-reference subscript interpolation' );
        ok( !_source_has_direct_fork( q{my $text = "${\$Package::q{'fork'}}";}, 1 ),
            'PPI source pin ignores a quoted literal key inside scalar-reference interpolation' );
        ok( !_source_has_direct_fork( q{my $text = "@{[ $Package::q{'fork'} ]}";}, 1 ),
            'PPI source pin ignores a quoted literal key inside array interpolation' );
        ok( _source_has_direct_fork( q{my $text = "@{[ q!#!, fork() ]}";}, 1 ),
            'PPI source pin preserves executable fork after a hash-delimited quote' );
        ok( _source_has_direct_fork( q{my $text = "@{[ $h{q}, fork(), $h{x} ]}";}, 1 ),
            'PPI source pin preserves fork between bare q hash keys' );
        ok( _source_has_direct_fork( q{my $text = "@{[ q => fork(), x => 1 ]}";}, 1 ),
            'PPI source pin preserves fork after a q fat-comma key' );
        ok( _source_has_direct_fork( q{my $text = qq!@{[ fork() ]}!;}, 1 ),
            'PPI source pin preserves executable fork inside a non-paired qq quote' );
        ok( !_source_has_direct_fork( q{my $text = "@{[ $Package::q{q!fork!} ]}";}, 1 ),
            'PPI source pin masks a non-paired quote inside array interpolation' );
        ok( !_source_has_direct_fork( q{my $text = "${\$Package::q{q!fork!}}";}, 1 ),
            'PPI source pin masks a non-paired quote inside scalar-reference interpolation' );
        ok( _source_has_direct_fork( 'my $x = qq{@{[fork()]}};', 1 ),
            'PPI source pin finds fork inside executable qq interpolation' );
        ok( _source_has_direct_fork( q{my $x = "@{[ $h{q}, fork() ]}";}, 1 ),
            'PPI source pin finds fork after a q-like hash key in interpolation' );
        ok( _source_has_direct_fork( q{my $x = "@{[ $q, fork() ]}";}, 1 ),
            'PPI source pin finds fork after a q-like variable in interpolation' );
        ok( _source_has_direct_fork( q{my $x = "@{[ q => fork() ]}";}, 1 ),
            'PPI source pin finds fork after a q-like fat-comma key in interpolation' );
        ok( _source_has_direct_fork( q{my $x = "@{[ q=>fork() ]}";}, 1 ),
            'PPI source pin finds fork immediately after a fat comma in interpolation' );
        ok( _source_has_direct_fork( q{my $x = "@{[ $q[fork()] ]}";}, 1 ),
            'PPI source pin finds fork in a subscript on a q-like variable' );
        ok( _source_has_direct_fork( q{my $x = "@{[ $Package::q[fork()] ]}";}, 1 ),
            'PPI source pin finds fork in a subscript on a package-qualified q-like variable' );
        ok( _source_has_direct_fork( q{my $x = "@{[ $Package::q{fork()} ]}";}, 1 ),
            'PPI source pin finds fork in a brace subscript on a package-qualified q-like variable' );
        ok( !_source_has_direct_fork( q{my $x = $enabled ? 1 :q{fork()};}, 1 ),
            'PPI source pin masks a q quote after a ternary colon' );
        ok( !_source_has_direct_fork( q{my $x = $enabled ? 1 :qq{fork()};}, 1 ),
            'PPI source pin masks a qq quote after a ternary colon' );
        ok( !_source_has_direct_fork( q{my $x = $object->fork();}, 1 ),
            'PPI source pin ignores a method named fork after an arrow' );
        ok( !_source_has_direct_fork( q{my $x = $object-> fork();}, 1 ),
            'PPI source pin ignores a method named fork after a spaced arrow' );
        ok( !_source_has_direct_fork( "my \$x = \$object->\nfork();", 1 ),
            'PPI source pin ignores a method named fork after a multiline arrow' );
        ok( !_source_has_direct_fork( 'my $x = qq{fork;};', 1 ),
            'PPI source pin ignores fork text in static qq content' );
        ok( _source_has_direct_fork( 'my $x = "@{[do { fork() }]}";', 1 ),
            'PPI source pin finds fork inside interpolation with nested braces' );
        ok( _source_has_direct_fork( "my \$x = \"\@{[do { q{'}; fork() }]}\";", 1 ),
            'PPI source pin finds fork after a quote inside q interpolation' );
        ok( _source_has_direct_fork( "my \$x = \"\@{[Package'Name::function(); fork()]}\";", 1 ),
            'PPI source pin finds fork after a package separator apostrophe' );
        ok( _source_has_direct_fork( "my \$x = 1; # don't\nfork;", 1 ),
            'PPI source pin does not let comment apostrophes hide fork' );
        ok( _source_has_threads_load( "my \$x = 1; # don't\nrequire threads;", 1 ),
            'PPI source pin does not let comment apostrophes hide threads' );
        ok( _source_has_direct_fork( q{my $n = $#items; fork;}, 1 ),
            'PPI source pin preserves Perl array-index syntax before fork' );
        ok( _source_has_direct_fork( q{do { fork }}, 1 ),
            'PPI source pin recognises fork inside a do block' );
        ok( _source_has_direct_fork( q{if ($x) { 1 } { fork }}, 1 ),
            'PPI source pin recognises fork in a bare block' );
        ok( _source_has_direct_fork( q{$h{CORE::fork}}, 1 ),
            'PPI source pin recognises a qualified fork in a hash expression' );
        ok( _source_has_direct_fork( q{$h{fork()}}, 1 ),
            'PPI source pin recognises a fork call in a hash expression' );
    }
    ok( length $source, 'the WebSocket module source exists' );
    ok( length $companion_source, 'the WebSocket companion source exists' );
    unlike( $source, qr/use\s+(?:Protocol::WebSocket|Net::WebSocket|AnyEvent::WebSocket|WebSocket::|Mojo::|Twiggy|Starman|Plack)/,
        'source pin: no CPAN WebSocket module and no Starman or Plack is loaded' );
    ok( !_source_has_threads_load($source),
        'source pin: no threads module is loaded' );
    ok( !_source_has_threads_load($companion_source),
        'source pin: the serving companion does not load threads' );
    ok( !_source_has_direct_fork($source),
        'source pin: no direct fork call' );
    ok( !_source_has_direct_fork($companion_source),
        'source pin: the serving companion does not call fork directly' );
    like( $source, qr/Developer::Dashboard::GoRoutine/, 'source pin: concurrency is built on the GoRoutine family' );
    like( $source, qr/\$self->\{companion\}->start\(\$cfg\)/,
        'source pin: the server starts its serving companion' );
    like( $companion_source, qr/\bspawn\s*\(\s*\[/,
        'source pin: the companion starts through GoRoutine spawn' );
    like( $companion_source,
        qr/use\s+Developer::Dashboard::GoRoutine\s+qw\([^)]*\bspawn\b[^)]*\)/,
        'source pin: companion spawn comes from the GoRoutine family' );
    like( $source, qr/\bchannel\(\s*slot/, 'source pin: channel slots carry the registry traffic' );
    like( $source, qr/\bcontext\(\s*(?:background|with_cancel|cancel|err)/, 'source pin: context carries cancellation for the run' );
    like( $source, qr/\bwaitgroup\(\s*(?:add|wait|done)/, 'source pin: the waitgroup family tracks the serving loop' );
    like( $source, qr/^\s+spawn\(/m, 'source pin: producers are started with spawn' );
    like( $source, qr/IO::Socket::INET/, 'source pin: transport is core sockets' );
}

# The handshake: a real upgrade request gets a 101 with the RFC 6455
# accept value for the key the client sent.
my $key = encode_base64( '0123456789abcdef', '' );
my ( $sock, $status, $headers );
SKIP: {
    skip 'this perl is built without interpreter threads', 4
      if !$Config::Config{useithreads};
    ( $sock, $status, $headers, undef ) =
      Local::WebSocketProbe::ws_handshake( $port, key => $key );
    ok( $sock, 'the listener accepts a TCP connection' );
    like( $status // '', qr{^HTTP/1\.1 101}, 'the upgrade is answered 101 Switching Protocols' );
    my $expected_accept = encode_base64( sha1( $key . '258EAFA5-E914-47DA-95CA-C5AB0DC85B11' ), '' );
    is( $headers->{'sec-websocket-accept'} // '', $expected_accept,
        'Sec-WebSocket-Accept is the RFC 6455 value for the sent key' );
    like( lc( $headers->{upgrade} // '' ), qr/websocket/, 'the response carries the websocket Upgrade header' );
}

# Frames round-trip: a text frame out (a subscription the server must
# refuse, for a collector that does not exist) is answered by a text
# frame in carrying the refusal envelope - proof the frame layer
# carries text in both directions with its boundaries intact. Item 87:
# a refusal travels in an envelope naming the identity it answers,
# its payload naming the cause.
SKIP: {
    skip 'no connection for the frame round-trip', 5 if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collector:no-such-collector' );
    my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 5 );
    is( $opcode // 0, 1, 'the answer arrives as a text frame' );
    my ( $identity, $cause ) = envelope_parts($payload);
    is( $identity // '', 'ws:collector:no-such-collector',
        'the refusal envelope names the identity it answers' );
    like( $cause, qr/no-such-collector/, 'the refusal names the unknown collector' );
    like( $cause, qr/refus|unknown|no such/i, 'the refusal says it is a refusal' );

    Local::WebSocketProbe::ws_send_close($sock);
    my ( $close_op, undef ) = Local::WebSocketProbe::ws_recv_frame( $sock, 5 );
    is( $close_op // 0, 8, 'a client close frame is answered with a close frame' );
    close $sock;
}

if ($server) { eval { $server->stop }; }
done_testing();

__END__

=head1 NAME

t/1043-websocket-handshake-frames.t - item 80 AC1 pins: RFC 6455 handshake, frames, and the module's construction rules

=head1 PURPOSE

These pins hold the WebSocket module's protocol surface: a client performing
the RFC 6455 upgrade receives a 101 response whose Sec-WebSocket-Accept is
the correct value for the key it sent, and text frames round-trip (a
subscription frame in, a named refusal frame out, a close answered with a
close). Beside the wire behaviour, a source pin holds the construction rules
from the item 80 specification: core sockets only, no CPAN WebSocket module,
no Starman or Plack, no direct fork or threads call, and concurrency built on
the GoRoutine family. Dynamic module loads are rejected because their target
cannot be proven not to load threads.

=head1 WHY IT EXISTS

The handshake and framing are implemented in the module itself, from the RFC,
so their correctness cannot be borrowed from a library's reputation: only a
real client speaking real frames proves the accept computation and the frame
boundaries. The source pin exists because the construction rules (core-only
transport, GoRoutine-only concurrency) are architectural promises a black-box
test cannot see.

=head1 WHEN TO USE

Run it when the module's handshake, framing or imports change. It is part of
the item 80 TDD branch: at the branch base the module does not exist and
every assertion fails for that reason.

=head1 HOW TO USE

  prove -lv t/1043-websocket-handshake-frames.t

The fixture home and the client come from Local::WebSocketProbe; the server
is started on a free port set through the web config, never the default port,
so the pin cannot collide with a live dashboard.

=head1 WHAT USES IT

The item 80 workflow: Ryan checks these pins, Robin implements
Developer::Dashboard::WebSocket against them, and the Jenkins proof runs
them on the Linux AMD64 leg.

=head1 EXAMPLES

The round-trip uses a subscription for a collector that does not exist
(ws:collector:no-such-collector) because a named refusal is the one response
every conforming server must produce at the frame layer, whatever streams it
later supports.

The dynamic-load pin treats unescaped C<$name> and C<@name> targets as
unprovable module names, including after an even number of backslashes, while
an escaped sigil remains literal. Its interpolation scan also preserves
executable calls such as C<fork()> after q-like hash keys, fat-comma keys and
variables, including bracket and brace subscripts on qualified and
unqualified q-like variables. A q-like quote after a single ternary colon
remains quoted, while the double colon in a package-qualified q-like variable
keeps its subscript executable. Literal bareword hash keys on package-qualified
variables remain inert, while executable expressions such as C<fork()> inside
those subscripts stay visible. A method call such as
C<$object-E<gt>fork()> and spaced or multiline arrow method calls remain distinct
from a direct core fork call.

=head1 EXPECTED STATE

At the TDD branch base: all assertions fail (the module is absent). After
the implementation: all pass, and the fixture home and listener are cleaned
up by the file's own teardown.

=cut
