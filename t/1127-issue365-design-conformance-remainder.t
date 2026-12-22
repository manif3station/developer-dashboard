# Issue 365 pins: the remaining design-conformance differences
# in the Editor Workspace rail, layout and guidance panel.
#
# The issue 349 conformance harness reads 25 pre-existing
# differences between the built page and Ada's specification;
# issue 350 left them standing deliberately, and the tester's
# investigation at master 4fd9c3a8 confirmed all 25 still stand.
# This ticket carries 23 of them - the served-page construction
# group and the ruled Play divergence stay on issue 349 - and
# these pins are their TDD floor. Each pin judges what the
# harness judges, from the served page and its stylesheet, so
# the pins and the harness cannot drift apart: the harness
# remains the acceptance judge beside this file.
#
# The 23, in the ticket's four requirements: at 900px and
# under, the rail and the guidance panel stack into the single
# column instead of being hidden (2); the rail entries are
# links displayed as blocks, the rail declares border-box,
# every entry carries margin-bottom 3px, and the entry name's
# font stack reads as the design declares it (18); the
# workspace declares min-height 640px (1); the guidance
# panel's check box and alert box stand at line-height 1.5,
# judged as the effective value the elements carry (2).

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => $config,
    pages    => $store,
    sessions => $sessions,
);

sub _drain {
    my ($body) = @_;
    return $body if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

sub _get {
    my ($path) = @_;
    my $r = $app->handle(
        path        => $path,
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1' },
    );
    return ( $r->[0], _drain( $r->[2] ) );
}

# Stylesheet rules as [selector, {prop => value}, conditions,
# {prop => 1 where important}] tuples. A rule inside @media
# blocks carries every enclosing block's condition, so a caller
# judging one medium admits it only when all of them match; a
# declaration's !important is split off its value and carried
# in the fourth element, so values always read clean. Within
# one rule a property's value and importance stay paired: a
# later declaration replaces them together only when it wins -
# importance first, the later one among equals.
sub _rules {
    my ( $css, $conditions ) = @_;
    $conditions = defined $conditions ? $conditions : [];
    # Comments are removed before any prelude is classified:
    # a comment standing before an @media block would
    # otherwise be read as part of its prelude, the block
    # would not be recognised as a media block, and its
    # declarations would be lost (PR 367, item AA13).
    $css =~ s{/\*.*?\*/}{}gs;
    my @rules;
    while ( $css =~ /\G\s*([^{}]+)\{/gcs ) {
        my $prelude = $1;
        my $open    = pos($css) - 1;
        my $depth   = 0;
        my $i       = $open;
        while ( $i < length $css ) {
            my $ch = substr( $css, $i, 1 );
            $depth++ if $ch eq '{';
            $depth-- if $ch eq '}';
            last if $depth == 0;
            $i++;
        }
        my $body = substr( $css, $open + 1, $i - $open - 1 );
        pos($css) = $i + 1;
        $prelude =~ s/^\s+|\s+$//g;
        if ( $prelude =~ /^\@media\s+(.*)$/s ) {
            push @rules, @{ _rules( $body, [ @$conditions, $1 ] ) };
        }
        elsif ( $prelude =~ /^\@supports\s+(.*)$/s ) {
            # A supports block recurses on the same footing
            # as a media block, its condition carried tagged
            # so admission can evaluate it as a supports
            # condition (PR 367, item FF3).
            push @rules, @{ _rules( $body, [ @$conditions, '@supports ' . $1 ] ) };
        }
        else {
            my ( $decl, $important ) = _parse_declarations($body);
            push @rules, [ $prelude, $decl, $conditions, $important ];
        }
    }
    return \@rules;
}

# A declaration block's pairs as ({prop => value},
# {prop => 1 where important}): each value split from its
# !important, and a duplicate property's value and importance
# replaced together only when the later declaration wins.
sub _parse_declarations {
    my ($body) = @_;
    my ( %decl, %important );
    for my $pair ( split /;/, $body ) {
        next unless $pair =~ /^\s*([a-z-]+)\s*:\s*(.*?)\s*$/s;
        my ( $prop, $value ) = ( $1, $2 );
        my $imp = $value =~ s/\s*!important\s*$//i ? 1 : 0;
        _note_declaration( \%decl, \%important, $prop, $value, $imp );
        if ( $prop eq 'font' ) {
            # The font shorthand carries a line-height,
            # derived by _font_line_height once the
            # shorthand validates. It competes as a
            # line-height declaration at the shorthand's
            # own position and importance, in declaration
            # order with the explicit ones (PR 367, item
            # BB16). A CSS-wide keyword standing as the
            # whole value carries itself.
            if ( $value =~ /^(?:inherit|initial|unset)$/i ) {
                _note_declaration( \%decl, \%important, 'line-height', $value, $imp );
            }
            else {
                my $lh = _font_line_height($value);
                _note_declaration( \%decl, \%important, 'line-height', $lh, $imp )
                  if defined $lh;
            }
        }
    }
    return ( \%decl, \%important );
}

# The line-height a font shorthand value carries, or undef
# when the shorthand does not stand. The component after the
# size's slash (the slash may stand spaced, on either side)
# where one is written; the initial value (normal) where the
# size carries none. The shorthand validates before it
# expands (PR 367, comment 4915914349): a size and at least
# one family must stand, and no CSS-wide keyword may stand
# as an unquoted family component - a browser discards such
# a declaration whole, while a quoted keyword is an ordinary
# family name.
sub _font_line_height {
    my ($value) = @_;
    my @tokens = _font_tokens($value);
    my ( $size_at, $lh );
    for my $i ( 0 .. $#tokens ) {
        my ( $text, $quoted ) = @{ $tokens[$i] };
        next if $quoted;
        if ( $text =~ /^(?:(?:\d+(?:\.\d+)?|\.\d+)(?:px|em|rem|pt|pc|in|cm|mm|ex|ch|vh|vw|vmin|vmax|%)
                        |xx-small|x-small|small|medium|large|x-large|xx-large|smaller|larger)
                       (?:\/(.+))?$/x ) {
            ( $size_at, $lh ) = ( $i, $1 );
            last;
        }
    }
    return undef if !defined $size_at;
    my @family = @tokens[ $size_at + 1 .. $#tokens ];
    return undef if !@family;
    for my $token (@family) {
        my ( $text, $quoted ) = @$token;
        return undef
          if !$quoted
          && $text =~ /^(?:inherit|initial|unset|revert|revert-layer|default)$/i;
    }
    return defined $lh ? $lh : 'normal';
}

# A font shorthand value as its tokens, each [text, quoted]:
# quoted strings stand whole as one token, commas separate
# families without joining a token, and whitespace around a
# slash is folded away so the slash component reads the
# same spaced or compact (PR 367, comment 4915914332).
sub _font_tokens {
    my ($value) = @_;
    $value =~ s{\s*/\s*}{/}g;
    my @tokens;
    while ( $value =~ /\G\s*(?:"([^"]*)"|'([^']*)'|([^\s,]+))/g ) {
        if ( defined $3 ) { push @tokens, [ $3, 0 ] }
        else              { push @tokens, [ $1 // $2, 1 ] }
    }
    return @tokens;
}

# One declaration noted against the block's standing values:
# a property's value and importance are replaced together
# only when the new declaration wins - importance first, the
# later one among equals.
sub _note_declaration {
    my ( $decl, $important, $prop, $value, $imp ) = @_;
    return if exists $decl->{$prop} && ( $important->{$prop} // 0 ) > $imp;
    $decl->{$prop}     = $value;
    $important->{$prop} = $imp;
    return;
}

# Whether one media condition admits the screen this check
# judges - the wide screen rendering, 1280 wide as the
# captures run. A comma list admits when any of its queries
# does. A query holds when its medium fits the screen (a named
# medium other than screen or all fails it, no named medium
# leaves it to the features) and its width-feature expression
# holds at 1280, parentheses grouping as written; a leading
# not negates the whole query, features included, so
# not-screen-and-a-failing-feature applies.
sub _condition_admits_screen {
    my ($condition) = @_;
    return 1 unless defined $condition;
    if ( $condition =~ /^\@supports\s+(.*)$/s ) {
        return _supports_holds($1) ? 1 : 0;
    }
    for my $query ( split /,/, $condition ) {
        my $negated = $query =~ /^\s*not\b/i ? 1 : 0;
        my %media   = map { lc $_ => 1 } ( $query =~ /\b(screen|print|all|speech)\b/gi );
        my $base    = 1;
        $base = 0 if ( $media{print} || $media{speech} ) && !$media{screen} && !$media{all};
        if ( $query =~ /\(/ ) {
            my $expr = substr( $query, index( $query, '(' ) );
            $base = 0 unless _feature_expr_holds($expr);
        }
        return 1 if $negated ? !$base : $base;
    }
    return 0;
}

# One width leaf's truth at the check's 1280 width, or undef
# when the text is no width leaf: the min-width and max-width
# forms, the range forms with the width on either side, and
# the double-ended range.
sub _cmp {
    my ( $a, $op, $b ) = @_;
    return $a < $b ? 1 : 0 if $op eq '<';
    return $a <= $b ? 1 : 0 if $op eq '<=';
    return $a > $b ? 1 : 0 if $op eq '>';
    return $a >= $b ? 1 : 0 if $op eq '>=';
    return 0;
}

sub _width_leaf_holds {
    my ($inner) = @_;
    my $num = qr/[0-9]+(?:\.[0-9]+)?/;
    if ( $inner =~ /^\s*(min|max)-width\s*:\s*($num)px\s*$/i ) {
        return lc $1 eq 'max' ? ( 1280 <= $2 ? 1 : 0 ) : ( 1280 >= $2 ? 1 : 0 );
    }
    if ( $inner =~ /^\s*width\s*:\s*($num)px\s*$/i ) {
        return 1280 == $1 ? 1 : 0;
    }
    if ( $inner =~ /^\s*($num)px\s*(<=|<)\s*width\s*(<=|<)\s*($num)px\s*$/i ) {
        return ( _cmp( $1, $2, 1280 ) && _cmp( 1280, $3, $4 ) ) ? 1 : 0;
    }
    if ( $inner =~ /^\s*($num)px\s*(>=|>)\s*width\s*(>=|>)\s*($num)px\s*$/i ) {
        return ( _cmp( $1, $2, 1280 ) && _cmp( 1280, $3, $4 ) ) ? 1 : 0;
    }
    if ( $inner =~ /^\s*width\s*(<=|>=|<|>)\s*($num)px\s*$/i ) {
        return _cmp( 1280, $1, $2 );
    }
    if ( $inner =~ /^\s*($num)px\s*(<=|>=|<|>)\s*width\s*$/i ) {
        return _cmp( $1, $2, 1280 );
    }
    return undef;
}

# A parenthesised width-feature expression, evaluated at the
# check's 1280 width with the operators counting at their own
# depth: a parenthesised group is settled as one term before
# the connectors around it, a not before a term negates that
# term alone, widths may be fractional, and within a level and
# binds its terms before or joins them.
# Whether an @supports condition holds for the engine this
# check judges against: the expression machinery of the
# media evaluator with a supports leaf - a declaration test
# (property: value) holds, since the engine the page is
# judged in supports the properties such tests name; a
# function test this checker cannot evaluate does not.
sub _supports_holds {
    my ($condition) = @_;
    return _feature_expr_holds( $condition, \&_supports_leaf_holds );
}

# The display keywords a supports test may name: support is
# for the property and value pair, so a display test holds
# only when every keyword of its value stands in the table
# (PR 367, comment 4918545874).
my %DISPLAY_KEYWORD = map { $_ => 1 } qw(
  block inline run-in flow flow-root list-item contents none
  inline-block inline-table inline-flex inline-grid
  flex grid ruby table
  table-row-group table-header-group table-footer-group
  table-row table-cell table-column-group table-column
  table-caption ruby-base ruby-text ruby-base-container
  ruby-text-container
);

sub _supports_leaf_holds {
    my ($inner) = @_;
    if ( $inner =~ /^\s*([a-z-][a-z0-9-]*)\s*:\s*(\S.*?)\s*$/is ) {
        my ( $property, $value ) = ( lc $1, lc $2 );
        if ( $property eq 'display' ) {
            # The annotation is stripped before the value is
            # validated, and a CSS-wide keyword standing as
            # the complete value is a supported value for
            # every property (PR 367, review 6337932478).
            $value =~ s/\s*!important\s*$//i;
            return 0 if $value eq '';
            return 1
              if $value =~ /^(?:inherit|initial|unset|revert|revert-layer)$/;
            return ( grep { !$DISPLAY_KEYWORD{$_} } split /\s+/, $value ) ? 0 : 1;
        }
        return 1;
    }
    return 0 if $inner =~ /^\s*(?:selector|font-tech|font-format)\s*\(/i;
    return undef;
}

sub _feature_expr_holds {
    my ( $expr, $leaf ) = @_;
    $leaf = $leaf || \&_width_leaf_holds;
    my @items;
    my @conns;
    my $rest   = $expr;
    my $negate = 0;
    while (1) {
        $rest =~ s/^\s+//;
        last unless length $rest;
        if ( $rest =~ s/^not\b//i ) {
            $negate = 1;
        }
        elsif ( substr( $rest, 0, 1 ) eq '(' ) {
            my $depth = 0;
            my $i     = 0;
            while ( $i < length $rest ) {
                my $ch = substr( $rest, $i, 1 );
                $depth++ if $ch eq '(';
                $depth-- if $ch eq ')';
                last if $depth == 0;
                $i++;
            }
            my $inner = substr( $rest, 1, $i - 1 );
            my $leaf_v = $leaf->($inner);
            my $holds = defined $leaf_v ? $leaf_v : _feature_expr_holds( $inner, $leaf );
            push @items, $negate ? ( $holds ? 0 : 1 ) : $holds;
            $negate = 0;
            $rest   = substr( $rest, $i + 1 );
        }
        elsif ( $rest =~ s/^(and|or)\b//i ) {
            push @conns, lc $1;
        }
        else {
            $rest =~ s/^\S+//;
            push @items, 0;
            $negate = 0;
        }
    }
    return 1 unless @items;
    my $result = 0;
    my $group  = shift @items;
    for my $i ( 0 .. $#conns ) {
        if ( $conns[$i] eq 'or' ) {
            $result = $result || $group;
            $group  = $items[$i];
        }
        else {
            $group = $group && $items[$i];
        }
    }
    return ( $result || $group ) ? 1 : 0;
}

# _tag_end($html, $start)
# Finds the closing greater-than sign of one tag while treating
# quoted attribute values as indivisible text.
# Input: source HTML and the byte offset immediately after a tag name.
# Output: byte offset of the closing greater-than sign, or undef.
sub _tag_end {
    my ( $html, $start ) = @_;
    my $quote = '';
    my $after_equals = 0;
    for my $offset ( $start .. length($html) - 1 ) {
        my $char = substr( $html, $offset, 1 );
        if ($quote) {
            $quote = '' if $char eq $quote;
            next;
        }
        if ( $after_equals && $char =~ /\s/ ) {
            next;
        }
        if ( $after_equals && ( $char eq '"' || $char eq "'" ) ) {
            $quote = $char;
            $after_equals = 0;
            next;
        }
        $after_equals = $char eq '=' ? 1 : 0;
        return $offset if $char eq '>';
    }
    return undef;
}

# _tag_attributes($text)
# Reads actual HTML attributes without treating quoted value text as
# additional attributes.
# Input: the source between a tag name and its closing greater-than sign.
# Output: a lower-case attribute-name hash; the first duplicate wins.
sub _tag_attributes {
    my ($text) = @_;
    my %attributes;
    my $length = length $text;
    my $offset = 0;
    while ( $offset < $length ) {
        $offset++ while $offset < $length && substr( $text, $offset, 1 ) =~ /[\s\/]/;
        last if $offset >= $length;
        my $name_start = $offset;
        $offset++ while $offset < $length && substr( $text, $offset, 1 ) !~ /[\s=<>\/]/;
        if ( $offset == $name_start ) {
            $offset++;
            next;
        }
        my $name = lc substr( $text, $name_start, $offset - $name_start );
        $offset++ while $offset < $length && substr( $text, $offset, 1 ) =~ /\s/;
        my $value = '';
        if ( $offset < $length && substr( $text, $offset, 1 ) eq '=' ) {
            $offset++;
            $offset++ while $offset < $length && substr( $text, $offset, 1 ) =~ /\s/;
            if ( $offset < $length && substr( $text, $offset, 1 ) =~ /["']/ ) {
                my $quote = substr( $text, $offset++, 1 );
                my $value_start = $offset;
                $offset++ while $offset < $length && substr( $text, $offset, 1 ) ne $quote;
                $value = substr( $text, $value_start, $offset - $value_start );
                $offset++ if $offset < $length;
            }
            else {
                my $value_start = $offset;
                $offset++ while $offset < $length && substr( $text, $offset, 1 ) !~ /[\s>]/;
                $value = substr( $text, $value_start, $offset - $value_start );
            }
        }
        $attributes{$name} = $value if !exists $attributes{$name};
    }
    return \%attributes;
}

# _next_tag($html, $start)
# Finds and parses the next real tag, skipping comments and text.
# Input: source HTML and the first byte offset to inspect.
# Output: (tag record, next offset), or (undef, end offset).
sub _next_tag {
    my ( $html, $start ) = @_;
    my $length = length $html;
    my $offset = $start;
    while ( $offset < $length ) {
        my $open = index( $html, '<', $offset );
        return ( undef, $length ) if $open < 0;
        if ( substr( $html, $open, 4 ) eq '<!--' ) {
            if ( substr( $html, $open, 5 ) eq '<!-->' ) {
                $offset = $open + 5;
                next;
            }
            if ( substr( $html, $open, 6 ) eq '<!--->' ) {
                $offset = $open + 6;
                next;
            }
            my $close = index( $html, '-->', $open + 4 );
            my $bang_close = index( $html, '--!>', $open + 4 );
            $close = $bang_close if $bang_close >= 0 && ( $close < 0 || $bang_close < $close );
            return ( undef, $length ) if $close < 0;
            $offset = $close + ( substr( $html, $close, 4 ) eq '--!>' ? 4 : 3 );
            next;
        }
        my $source = substr( $html, $open );
        if ( $source !~ /\A<(\/?)([a-z][a-z0-9:-]*)/i ) {
            $offset = $open + 1;
            next;
        }
        my ( $closing, $tag, $head ) = ( $1, lc $2, $& );
        my $attributes_start = $open + length $head;
        my $end = _tag_end( $html, $attributes_start );
        return ( undef, $length ) if !defined $end;
        my $attribute_text = substr( $html, $attributes_start, $end - $attributes_start );
        my $self_closing = !$closing && $attribute_text =~ /\/\s*\z/ ? 1 : 0;
        return (
            {
                closing      => $closing ? 1 : 0,
                tag          => $tag,
                attributes   => _tag_attributes($attribute_text),
                self_closing => $self_closing,
            },
            $end + 1,
        );
    }
    return ( undef, $length );
}

# _markup_tags($html)
# Tokenises the small set of served HTML that this conformance instrument
# judges, keeping comments and raw/RCDATA contents out of the tag stream.
# Input: served HTML text.
# Output: ordered tag records with parsed attributes and closing state.
sub _markup_tags {
    my ($html) = @_;
    my @tags;
    my @foreign_roots;
    my $offset = 0;
    while ( $offset < length $html ) {
        my ( $tag, $next ) = _next_tag( $html, $offset );
        last if !defined $tag;
        push @tags, $tag;
        $offset = $next;
        if ( $tag->{closing} ) {
            if ( $tag->{tag} eq 'svg' || $tag->{tag} eq 'math' ) {
                for ( my $index = $#foreign_roots; $index >= 0; $index-- ) {
                    if ( $foreign_roots[$index] eq $tag->{tag} ) {
                        splice @foreign_roots, $index;
                        last;
                    }
                }
            }
            next;
        }
        my $in_foreign_content = @foreign_roots ? 1 : 0;
        if ( ( $tag->{tag} eq 'svg' || $tag->{tag} eq 'math' ) && !$tag->{self_closing} ) {
            push @foreign_roots, $tag->{tag};
            $in_foreign_content = 1;
        }
        # HTML ignores a trailing solidus on non-void raw-text elements.
        next if $in_foreign_content || $tag->{tag} !~ /\A(?:script|style|textarea|title)\z/;
        my $raw_end;
        my $probe = $offset;
        while ( $probe < length $html ) {
            my $candidate = index( $html, '</', $probe );
            last if $candidate < 0;
            my $tail = substr( $html, $candidate );
            if ( $tail =~ /\A<\/\Q$tag->{tag}\E(?=[\s\/>])/i ) {
                $raw_end = $candidate;
                last;
            }
            $probe = $candidate + 2;
        }
        last if !defined $raw_end;    # An unclosed raw element consumes input through EOF.
        $offset = $raw_end;
    }
    return \@tags;
}

# _served_element($html, $class)
# Reads the first real paragraph carrying a guidance-box class.
# Input: source HTML and the class name to find.
# Output: element record with its own class, ID and inline declarations.
sub _served_element {
    my ( $html, $class ) = @_;
    my $element = { tag => 'p', class => $class, id => '', inline => {}, inline_important => {} };
    for my $tag ( @{ _markup_tags($html) } ) {
        next if $tag->{closing} || $tag->{tag} ne 'p';
        my $attributes = $tag->{attributes};
        my $classes = $attributes->{class} // '';
        next if !grep { $_ eq $class } split /\s+/, $classes;
        # Keep the complete class list so additional class selectors
        # remain available to the rule matcher (PR 367, item AA14).
        $element->{class} = $classes;
        $element->{id} = $attributes->{id} // '';
        if ( exists $attributes->{style} ) {
            my ( $decl, $important ) = _parse_declarations( $attributes->{style} );
            $element->{inline}           = $decl;
            $element->{inline_important} = $important;
        }
        last;
    }
    return $element;
}

# The HTML void elements, which never have contents or an end
# tag; the same list the conformance harness carries.
my %VOID = map { $_ => 1 } qw(area base br col embed hr img input link meta
  param source track wbr);

# The ancestor chain of the element carrying a class, derived
# from the served markup: the tag stack standing open at the
# element's own tag, nearest first, each as { tag, class, id }
# with its inline declarations carried beside them.
# A closing tag removes its matching open element and anything
# nested inside it; a closing tag with no open match changes
# nothing in the stack.
# Input: source HTML and the class name to find.
# Output: nearest-first ancestor records, or an empty array reference.
sub _ancestor_chain {
    my ( $html, $class ) = @_;
    my @stack;
    my @foreign_roots;
    for my $tag ( @{ _markup_tags($html) } ) {
        if ( $tag->{closing} ) {
            my $match;
            for ( my $index = $#stack; $index >= 0; $index-- ) {
                if ( $stack[$index]{tag} eq $tag->{tag} ) {
                    $match = $index;
                    last;
                }
            }
            splice @stack, $match if defined $match;
            if ( $tag->{tag} eq 'svg' || $tag->{tag} eq 'math' ) {
                for ( my $index = $#foreign_roots; $index >= 0; $index-- ) {
                    if ( $foreign_roots[$index] eq $tag->{tag} ) {
                        splice @foreign_roots, $index;
                        last;
                    }
                }
            }
            next;
        }
        my $in_foreign_content = @foreign_roots ? 1 : 0;
        if ( ( $tag->{tag} eq 'svg' || $tag->{tag} eq 'math' ) && !$tag->{self_closing} ) {
            push @foreign_roots, $tag->{tag};
            $in_foreign_content = 1;
        }
        my $attributes = $tag->{attributes};
        my %node = (
            tag              => $tag->{tag},
            class            => $attributes->{class} // '',
            id               => $attributes->{id} // '',
            inline           => {},
            inline_important => {},
        );
        # The node carries its inline declarations, parsed by
        # the file's own declaration parser, so the
        # inheritance walk resolves a styled ancestor as
        # written instead of passing it as unstyled
        # (PR 367, comment 4915063923).
        if ( exists $attributes->{style} ) {
            my ( $decl, $important ) = _parse_declarations( $attributes->{style} );
            $node{inline}           = $decl;
            $node{inline_important} = $important;
        }
        if ( grep { $_ eq $class } split /\s+/, $node{class} ) {
            return [ reverse @stack ];
        }
        # HTML ignores a trailing solidus on non-void HTML elements; foreign
        # elements honour it and therefore do not enter the ancestor stack.
        push @stack, \%node
          unless $VOID{ $tag->{tag} } || ( $in_foreign_content && $tag->{self_closing} );
    }
    return [];
}

# The declarations of every rule whose selector list names the
# given class selector exactly, merged in source order.
sub _decl_for {
    my ( $rules, $class ) = @_;
    my %merged;
    for my $rule (@$rules) {
        my @selectors = map { my $s = $_; $s =~ s/^\s+|\s+$//g; $s } split /,/, $rule->[0];
        next unless grep { $_ eq $class } @selectors;
        $merged{$_} = $rule->[1]{$_} for keys %{ $rule->[1] };
    }
    return \%merged;
}

# The declarations that stand on one served element, resolved
# as the browser resolves them. A rule counts only when its
# selector matches the element as served: the selector's
# subject compound must fit the element itself (its tag where
# the compound names one, and every class it names), and each
# ancestor compound must fit the element's ancestor chain,
# nearest first - a child combinator fits only the immediate
# parent, a descendant combinator any ancestor above the last
# fit. An ID named in a compound must be the node's own ID.
# Rules confined to a print media block never reach this
# screen judgement. Among the declarations that match, the
# cascade decides per property: importance first, then
# specificity (ids, classes, elements), then source order.
# $element is a hashref { tag, class, id } (class may carry
# several space-separated classes), and $ancestors an
# arrayref of the same shape, nearest first.
sub _compound_fits {
    my ( $compound, $node ) = @_;
    my $rest = $compound;
    if ( $rest =~ s/^([a-z][a-z0-9]*)//i ) {
        return 0 unless lc $1 eq lc( $node->{tag} // '' );
    }
    my %carried = map { $_ => 1 } split /\s+/, ( $node->{class} // '' );
    while ( $rest ne '' ) {
        if ( $rest =~ s/^\.([a-z0-9_-]+)//i ) {
            return 0 unless $carried{$1};
        }
        elsif ( $rest =~ s/^#([a-z0-9_-]+)//i ) {
            return 0 unless ( $node->{id} // '' ) eq $1;
        }
        else {
            return 0;
        }
    }
    return 1;
}

sub _selector_matches {
    my ( $selector, $element, $ancestors ) = @_;
    my @tokens = split /\s*(>)\s*|\s+/, $selector;
    my @parts;
    my $combinator = ' ';
    for my $tok (@tokens) {
        if ( defined $tok && $tok eq '>' ) { $combinator = '>'; next; }
        next unless defined $tok && $tok ne '';
        push @parts, [ $combinator, $tok ];
        $combinator = ' ';
    }
    return 0 unless @parts;
    return 0 unless _compound_fits( $parts[-1][1], $element );
    return _match_parts( \@parts, $#parts - 1, $ancestors, 0 );
}

# The parts left of the element, matched right to left against
# the ancestor chain: a child link fixes the next ancestor, a
# descendant link tries each fitting ancestor in turn and
# retries farther ones when the rest of the selector fails
# against the nearer (PR 367, item AA15) - committing to the
# nearest fitting ancestor would reject a selector that
# matches through a farther one.
sub _match_parts {
    my ( $parts, $i, $ancestors, $next ) = @_;
    return 1 if $i < 0;
    my $compound = $parts->[$i][1];
    my $link     = $parts->[ $i + 1 ][0];
    if ( $link eq '>' ) {
        return 0 if $next > $#$ancestors;
        return 0 unless _compound_fits( $compound, $ancestors->[$next] );
        return _match_parts( $parts, $i - 1, $ancestors, $next + 1 );
    }
    for ( my $j = $next; $j <= $#$ancestors; $j++ ) {
        next unless _compound_fits( $compound, $ancestors->[$j] );
        return 1 if _match_parts( $parts, $i - 1, $ancestors, $j + 1 );
    }
    return 0;
}

sub _specificity {
    my ($selector) = @_;
    my $ids      = () = $selector =~ /#[a-z0-9_-]+/gi;
    my $classes  = () = $selector =~ /\.[a-z0-9_-]+/gi;
    my $elements = 0;
    for my $compound ( split /\s*>\s*|\s+/, $selector ) {
        $elements++ if $compound =~ /^[a-z][a-z0-9]*/i;
    }
    return sprintf '%04d-%04d-%04d', $ids, $classes, $elements;
}

sub _decl_for_element {
    my ( $rules, $element, $ancestors ) = @_;
    my %candidates;
    my $order = 0;
    for my $rule (@$rules) {
        $order++;
        my ( $selector_text, $decl, $conditions, $important ) = @$rule;
        next if grep { !_condition_admits_screen($_) } @{ $conditions // [] };
        my @selectors = map { my $s = $_; $s =~ s/^\s+|\s+$//g; $s } split /,/, $selector_text;
        for my $selector (@selectors) {
            next unless _selector_matches( $selector, $element, $ancestors );
            my $spec = _specificity($selector);
            for my $prop ( keys %$decl ) {
                push @{ $candidates{$prop} },
                    [ ( $important && $important->{$prop} ) ? 1 : 0, 0, $spec, $order, $decl->{$prop} ];
            }
        }
    }
    if ( $element->{inline} ) {
        for my $prop ( keys %{ $element->{inline} } ) {
            push @{ $candidates{$prop} },
                [ ( $element->{inline_important} && $element->{inline_important}{$prop} ) ? 1 : 0,
                  1, '', $order + 1, $element->{inline}{$prop} ];
        }
    }
    my %merged;
    for my $prop ( keys %candidates ) {
        my @ranked = sort {
            $a->[0] <=> $b->[0]
                || $a->[1] <=> $b->[1]
                || $a->[2] cmp $b->[2]
                || $a->[3] <=> $b->[3]
        } @{ $candidates{$prop} };
        $merged{$prop} = $ranked[-1][4];
    }
    return \%merged;
}

# The guidance panel's boxes as served are p elements; the
# caller passes either the box's class (its ID read as none,
# the shape the earlier pins judge) or the served element
# itself as { tag, class, id }.
sub _decl_for_box {
    my ( $rules, $box, $ancestors ) = @_;
    # The string path builds its element with the inline
    # keys initialised, as the served-element path does, so
    # the inline cascade is entered the same way on both
    # paths (PR 367, Q finding 4917358155).
    my $element = ref $box eq 'HASH'
      ? $box
      : { tag => 'p', class => $box, id => '', inline => {}, inline_important => {} };
    return _decl_for_element( $rules, $element, $ancestors );
}

# A box's effective line-height: its own winning declaration,
# else the value it inherits - the ancestors resolved in
# order, nearest first, each through the same screen cascade
# with the rest of the chain above it, until one declares a
# line-height. The panel that carries the box is its first
# ancestor, so the standing panel fallback is the walk's
# first step; an unstyled ancestor no longer ends it
# (PR 367, item AA16).
sub _box_line_height {
    my ( $rules, $box, $ancestors ) = @_;
    my $own = _decl_for_box( $rules, $box, $ancestors );
    my $own_lh = _resolved_line_height( $own->{'line-height'} );
    return $own_lh if defined $own_lh;
    for my $k ( 0 .. $#$ancestors ) {
        my @above = @{ $ancestors }[ $k + 1 .. $#$ancestors ];
        my $decl = _decl_for_element( $rules, $ancestors->[$k], \@above );
        my $lh = _resolved_line_height( $decl->{'line-height'} );
        return $lh if defined $lh;
    }
    return undef;
}

# A line-height value as the walk may return it: the CSS-wide
# keywords inherit and unset are not terminal values - for an
# inherited property both name the parent's computed value,
# so the walk continues upward until a value stands
# (PR 367, item BB17).
sub _resolved_line_height {
    my ($value) = @_;
    return undef if !defined $value;
    return undef if $value =~ /^(?:inherit|unset)$/i;
    return $value;
}

my ( $status, $page_html ) = _get('/');

# The fixture's own hygiene (issue 394): an inherited bookmarks
# directory would stand in for the temporary home's page store,
# and a saved index there would turn the blank editor into a
# redirect. The setup deletes the variable; this pin keeps the
# deletion load-bearing wherever the variable is inherited.
ok( !exists $ENV{DEVELOPER_DASHBOARD_BOOKMARKS},
    'the fixture environment carries no inherited bookmarks directory' );
# The same hygiene for the runtime layers (issue 394, on the
# PR 397 evidence): a layer's saved dashboards/index stands in
# the page lookup path, so an inherited layer turns the blank
# editor into the same redirect. The setup deletes this
# variable too.
ok( !exists $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS},
    'the fixture environment carries no inherited runtime layers' );

is( $status, 200, 'the blank editor serves at the root route' );
my ($css) = $page_html =~ /<style[^>]*>(.*?)<\/style>/s;
$css = defined $css ? $css : '';

# The 900px media block, brace-matched out of the sheet.
my $media_css = '';
if ( $css =~ /\@media\s*\(\s*max-width:\s*900px\s*\)\s*\{/ ) {
    my $start = $-[0];
    my $depth = 0;
    my $i     = index( $css, '{', $start );
    my $from  = $i;
    while ( $i < length $css ) {
        my $ch = substr( $css, $i, 1 );
        $depth++ if $ch eq '{';
        $depth-- if $ch eq '}';
        last if $depth == 0;
        $i++;
    }
    $media_css = substr( $css, $from + 1, $i - $from - 1 );
}
my $top_rules   = _rules($css);
my $media_rules = _rules($media_css);

# Requirement 1: narrow-width stacking.
my $media_ws = _decl_for( $media_rules, '.editor-workspace' );
ok( ( $media_ws->{'grid-template-columns'} // '' ) =~ /1fr/,
    'at 900px the workspace takes the single-column template' );
my $media_rail = _decl_for( $media_rules, '.editor-rail' );
isnt( $media_rail->{display} // '', 'none',
    'at 900px the rail is not hidden - it stacks in the single column' );
my $media_guide = _decl_for( $media_rules, '.editor-guide' );
isnt( $media_guide->{display} // '', 'none',
    'at 900px the guidance panel is not hidden - it stacks in the single column' );

# Requirement 2: rail construction and entry styling.
my ($rail_html) = $page_html =~ /(<nav class="editor-rail".*?<\/nav>)/s;
$rail_html = defined $rail_html ? $rail_html : '';
my %entry_tag;
while ( $rail_html =~ /<(a|li|div|span)\b[^>]*class="[^"]*editor-rail-entry[^"]*"[^>]*>(.*?)<\/\1>/gs ) {
    my ( $tag, $inner ) = ( $1, $2 );
    $entry_tag{$1} = $tag if $inner =~ /editor-rail-name">\s*([A-Z0-9]+)\s*</;
}
my @names = qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1);
ok( ( grep { ( $entry_tag{$_} // '' ) eq 'a' } @names ) == 8,
    'every rail entry is built as a link, as the design carries it' );
my $entry_decl = _decl_for( $top_rules, '.editor-rail-entry' );
is( $entry_decl->{display} // '', 'block',
    'the rail entries are displayed as blocks' );
my $rail_decl = _decl_for( $top_rules, '.editor-rail' );
is( $rail_decl->{'box-sizing'} // '', 'border-box',
    'the rail declares box-sizing: border-box' );
my $margin_bottom = $entry_decl->{'margin-bottom'};
if ( !defined $margin_bottom && defined $entry_decl->{margin} ) {
    my @parts = split /\s+/, $entry_decl->{margin};
    $margin_bottom = @parts == 1 ? $parts[0] : @parts == 2 ? $parts[0] : $parts[2];
}
is( $margin_bottom // '', '3px',
    'every rail entry carries margin-bottom 3px' );
my $name_decl = _decl_for( $top_rules, '.editor-rail-name' );
my $family = $name_decl->{'font-family'};
if ( !defined $family && defined $name_decl->{font} ) {
    $family = $1 if $name_decl->{font} =~ /^[0-9.]+(?:px|em|rem|%)\s+(?:[0-9.]+\s+)?(.+)$/;
}
$family = defined $family ? $family : '';
$family =~ s/["']//g;
$family =~ s/\s+/ /g;
is( lc $family, 'consolas, monospace',
    'the entry name font stack reads as the design declares it' );

# Requirement 3: the workspace min-height.
my $ws_decl = _decl_for( $top_rules, '.editor-workspace' );
is( $ws_decl->{'min-height'} // '', '640px',
    'the workspace declares min-height 640px' );

# Requirement 4: the panel boxes' effective line-height - the
# element's own declaration where it stands, else the panel's.

for my $box ( [ 'check', 'editor-guide-check' ], [ 'alert', 'editor-guide-alert' ] ) {
    my $element = _served_element( $page_html, $box->[1] );
    # The chain is derived for each box from its own place
    # in the page: a wrapper standing on one box alone is
    # invisible to a chain borrowed from the other
    # (PR 367, item FF5).
    my $box_chain = _ancestor_chain( $page_html, $box->[1] );
    my $lh = _box_line_height( $top_rules, $element, $box_chain );
    is( $lh // '', '1.5', "the guidance panel's $box->[0] box stands at line-height 1.5" );
}

my $box_chain = _ancestor_chain( $page_html, 'editor-guide-check' );

# The box resolution itself, judged on synthetic sheets (PR 367,
# CodeRabbit round 4, items U10 and U11): a rule counts for the
# box only when its selector matches the box as served - a p
# carrying the box class directly inside the aside - and among
# the rules that match, the cascade decides: specificity first,
# source order among equals.
my $scoped = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' .not-on-this-page .editor-guide p.editor-guide-check { line-height: 2; }'),
    'editor-guide-check', $box_chain );
is( $scoped->{'line-height'}, '1.5',
    'a rule scoped under an ancestor the page does not carry does not reach the box' );
my $child = _decl_for_box(
    _rules('.editor-guide > p.editor-guide-check { line-height: 1.5; }'),
    'editor-guide-check', $box_chain );
is( $child->{'line-height'}, '1.5',
    'a child-combinator rule for the box is read, not missed' );
my $specific = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' .editor-guide-check { line-height: 2; }'),
    'editor-guide-check', $box_chain );
is( $specific->{'line-height'}, '1.5',
    'the more specific rule wins over a later, plainer one' );
my $ordered = _decl_for_box(
    _rules('.editor-guide-check { line-height: 2; }'
          . ' .editor-guide-check { line-height: 1.5; }'),
    'editor-guide-check', $box_chain );
is( $ordered->{'line-height'}, '1.5',
    'among equals in specificity, the later rule wins' );

# Round 5 (PR 367, CodeRabbit items V6, V7, V8): an ID in a
# selector must be the element's own ID; a rule confined to a
# print media block never reaches the screen check; and a
# declaration's importance ranks before specificity.
my $ided = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' p.editor-guide-check#not-the-box { line-height: 2; }'),
    'editor-guide-check', $box_chain );
is( $ided->{'line-height'}, '1.5',
    'a selector naming another element ID does not reach the box' );
my $printed = _decl_for_box(
    _rules('.editor-guide > p.editor-guide-check { line-height: 1.5; }'
          . ' @media print { .editor-guide > p.editor-guide-check { line-height: 2; } }'),
    'editor-guide-check', $box_chain );
is( $printed->{'line-height'}, '1.5',
    'a print-only rule does not move the screen value, the same selector outside print stands' );
my $print_only = _decl_for_box(
    _rules('@media print { .editor-guide-check { line-height: 2; } }'),
    'editor-guide-check', $box_chain );
ok( !defined $print_only->{'line-height'},
    'a print-only rule alone supplies no screen declaration' );
my $important = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' .editor-guide-check { line-height: 2 !important; }'),
    'editor-guide-check', $box_chain );
is( $important->{'line-height'}, '2',
    'an important declaration outranks a more specific normal one, and reads clean' );
my $both_important = _decl_for_box(
    _rules('.editor-guide-check { line-height: 2 !important; }'
          . ' .editor-guide p.editor-guide-check { line-height: 1.5 !important; }'),
    'editor-guide-check', $box_chain );
is( $both_important->{'line-height'}, '1.5',
    'among important declarations, specificity decides' );

# Round 6 (PR 367, CodeRabbit items W1 to W5, as staged): nested
# media conditions accumulate; a duplicate declaration's value
# and importance stay paired; the inherited panel fallback is
# resolved through the same screen cascade; the matcher is
# supplied the served element's own ID; and a not-screen block
# stays out of the screen check.
my $nested = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media print { @media (min-width: 1px) { .editor-guide p.editor-guide-check { line-height: 2; } } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $nested->{'line-height'}, '1.5',
    'a rule nested inside print under a width condition stays out of the screen check' );
my $dup_kept = _decl_for_box(
    _rules('.editor-guide-check { line-height: 2 !important; line-height: 1.5; }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $dup_kept->{'line-height'}, '2',
    'within one rule, the important declaration keeps its own value against a later normal one' );
my $dup_replaced = _decl_for_box(
    _rules('.editor-guide-check { line-height: 2 !important; line-height: 1.5 !important; }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $dup_replaced->{'line-height'}, '1.5',
    'within one rule, a later declaration of equal importance replaces value and importance together' );
my $fallback = _box_line_height(
    _rules('.editor-guide { line-height: 1.55; }'
          . ' @media print { .editor-guide { line-height: 1.5 !important; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $fallback, '1.55',
    'the inherited panel value is resolved through the screen cascade, print kept out' );
my $own_id = _decl_for_box(
    _rules('#starting-check { line-height: 2; }'
          . ' .editor-guide p.editor-guide-check { line-height: 1.5; }'),
    { tag => 'p', class => 'editor-guide-check', id => 'starting-check' }, $box_chain );
is( $own_id->{'line-height'}, '2',
    'an ID selector matching the served element ID reaches the box' );
my $other_id = _decl_for_box(
    _rules('#starting-check { line-height: 2; }'
          . ' .editor-guide p.editor-guide-check { line-height: 1.5; }'),
    { tag => 'p', class => 'editor-guide-check', id => 'another-box' }, $box_chain );
is( $other_id->{'line-height'}, '1.5',
    'an ID selector naming a different ID does not reach the box' );
my $not_screen = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media not screen { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $not_screen->{'line-height'}, '1.5',
    'a not-screen block stays out of the screen check' );
my $screen_block = _decl_for_box(
    _rules('@media screen { .editor-guide-check { line-height: 1.5; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $screen_block->{'line-height'}, '1.5',
    'a screen block is admitted to the screen check' );

# Delta pass (PR 367, CodeRabbit 04:07, two items): a negated
# query is the negation of its whole query, features included;
# and the served element's ID is the id attribute, never a
# data-id.
my $negated_feature = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media not screen and (max-width: 0px) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $negated_feature->{'line-height'}, '2',
    'a not-screen query whose width feature fails on the wide screen applies there' );
my $negated_plain = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media not screen and (min-width: 1px) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $negated_plain->{'line-height'}, '1.5',
    'a not-screen query whose whole query holds on the wide screen stays out' );
my $data_id = _served_element(
    '<p class="editor-guide-check" data-id="not-the-id">x</p>', 'editor-guide-check' );
is( $data_id->{id}, '', 'a data-id attribute is not read as the element ID' );
my $real_id = _served_element(
    '<p data-id="not-the-id" class="editor-guide-check" id="starting-check">x</p>',
    'editor-guide-check' );
is( $real_id->{id}, 'starting-check', 'the id attribute is read where it stands among the others' );

# The 04:25 pass (PR 367, one item): width features joined by
# or keep their Boolean shape at the check's width - a true
# branch carries the query although another branch fails.
my $or_true_branch = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media (min-width: 600px) or (max-width: 900px) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $or_true_branch->{'line-height'}, '2',
    'an or query whose min-width branch holds at 1280 applies although its max-width branch fails' );
my $or_no_branch = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media (min-width: 2000px) or (max-width: 900px) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $or_no_branch->{'line-height'}, '1.5',
    'an or query with no branch holding at 1280 stays out' );
my $and_chain = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media (min-width: 600px) and (max-width: 900px) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $and_chain->{'line-height'}, '1.5',
    'an and chain still fails whole when one feature fails' );

# The 04:35 pass (PR 367, one item): parentheses group width
# conditions - the operators count at their own depth, so an
# or inside parentheses is settled before the and outside it.
my $nested_or = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media ((min-width: 600px) or (max-width: 900px)) and (min-width: 2000px) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $nested_or->{'line-height'}, '1.5',
    'a parenthesised or settled first: (true or false) and false stays out' );
my $nested_and = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media ((min-width: 600px) and (max-width: 900px)) or (min-width: 100px) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $nested_and->{'line-height'}, '2',
    'a parenthesised and settled first: (true and false) or true applies' );

# The 04:54 pass (PR 367, two items): fractional pixel widths
# are valid widths, and a not inside a parenthesised group
# negates at its own depth - only a leading not negates the
# whole query.
my $fractional = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media (min-width: 1000.5px) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $fractional->{'line-height'}, '2',
    'a fractional min-width of 1000.5px holds at 1280 and its rule applies' );
my $fractional_max = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media (max-width: 1000.5px) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $fractional_max->{'line-height'}, '1.5',
    'a fractional max-width of 1000.5px fails at 1280 and its rule stays out' );
my $inner_not = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media (not (min-width: 600px)) or (min-width: 2000px) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $inner_not->{'line-height'}, '1.5',
    'a not inside its group negates at its own depth: (not true) or false is false at 1280' );
my $inner_not_true = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media (not (min-width: 2000px)) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $inner_not_true->{'line-height'}, '2',
    'a grouped not of a failing feature holds: not false applies' );

# Round 7 (PR 367, three items): width range queries; the
# element's inline declarations in the cascade; and the
# ancestor chain as the served markup actually nests it.
my $range = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media (width >= 1000px) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $range->{'line-height'}, '2',
    'a width range query that holds at 1280 applies' );
my $range_out = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media (600px <= width <= 900px) { .editor-guide p.editor-guide-check { line-height: 2; } }'),
    { tag => 'p', class => 'editor-guide-check', id => '' }, $box_chain );
is( $range_out->{'line-height'}, '1.5',
    'a double-ended range query that fails at 1280 stays out' );
my $inline = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5; }'),
    _served_element( '<p class="editor-guide-check" style="line-height: 2">x</p>',
        'editor-guide-check' ),
    $box_chain );
is( $inline->{'line-height'}, '2',
    'a normal inline declaration overrides a normal stylesheet rule' );
my $inline_important = _decl_for_box(
    _rules('.editor-guide p.editor-guide-check { line-height: 1.5 !important; }'),
    _served_element( '<p class="editor-guide-check" style="line-height: 2">x</p>',
        'editor-guide-check' ),
    $box_chain );
is( $inline_important->{'line-height'}, '1.5',
    'an important stylesheet rule retains precedence over a normal inline declaration' );
my $served_chain = _ancestor_chain( $page_html, 'editor-guide-check' );
is( join( ',', map { $_->{tag} } @$served_chain ), 'aside,div,main,body,html',
    'the derived ancestor chain names the aside, the workspace, main, body and html in order' );
my $main_scoped = _decl_for_box(
    _rules('main .editor-guide p.editor-guide-check { line-height: 2; }'),
    _served_element( $page_html, 'editor-guide-check' ), $served_chain );
is( $main_scoped->{'line-height'}, '2',
    'a rule scoped under main matches through the derived chain' );

# Round 8 (PR 367, item Z1): the ancestor stack excludes every
# HTML void element, mirroring the list the conformance
# harness carries - a void element never closes, so one left
# on the stack would pose as the paragraph's parent.
my $void_chain = _ancestor_chain(
    '<html><body><main><div class="editor-workspace"><aside class="editor-guide">'
      . '<wbr><source><col><p class="editor-guide-check">x</p></aside></div></main></body></html>',
    'editor-guide-check' );
is( join( ',', map { $_->{tag} } @$void_chain ), 'aside,div,main,body,html',
    'void elements standing open before the paragraph never enter the chain' );
my $void_chain_two = _ancestor_chain(
    '<html><body><base><main><div class="editor-workspace"><embed>'
      . '<aside class="editor-guide"><p class="editor-guide-check">x</p></aside></div></main></body></html>',
    'editor-guide-check' );
is( join( ',', map { $_->{tag} } @$void_chain_two ), 'aside,div,main,body,html',
    'a base and an embed are likewise left out of the chain' );

# The 14:38 pass (PR 367, items AA13 to AA16): four more
# shapes of the served page and its sheets that the cascade
# must read as written.
my $commented_media = _decl_for_box(
    _rules( '.editor-guide-check { line-height: 1.5; }'
          . ' /* screen override */'
          . ' @media (min-width: 1000px) { .editor-guide-check { line-height: 2; } }' ),
    'editor-guide-check', $box_chain );
is( $commented_media->{'line-height'}, '2',
    'a media block preceded by a comment keeps its declarations' );
my $extra_classed = _served_element(
    '<p class="editor-guide-check extra">x</p>', 'editor-guide-check' );
is( $extra_classed->{class}, 'editor-guide-check extra',
    'the served element keeps its complete class list' );
my $extra_matched = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check.extra { line-height: 2; }'
          . ' .editor-guide p.editor-guide-check { line-height: 1.5; }' ),
    $extra_classed, $box_chain );
is( $extra_matched->{'line-height'}, '2',
    'a rule naming the extra class matches the element that carries it' );
my $fork_chain = [
    { tag => 'aside', class => 'editor-guide', id => '' },
    { tag => 'div',   class => 'editor-guide', id => '' },
    { tag => 'main',  class => '',             id => '' },
    { tag => 'body',  class => '',             id => '' },
    { tag => 'html',  class => '',             id => '' },
];
my $backtracked = _decl_for_box(
    _rules( '.editor-guide-check { line-height: 1.5; }'
          . ' main > .editor-guide p.editor-guide-check { line-height: 2; }' ),
    'editor-guide-check', $fork_chain );
is( $backtracked->{'line-height'}, '2',
    'a descendant step retries farther ancestors when the child check fails' );
my $wrapped_chain = [
    { tag => 'div',   class => '',             id => '' },
    { tag => 'aside', class => 'editor-guide', id => '' },
    { tag => 'main',  class => '',             id => '' },
    { tag => 'body',  class => '',             id => '' },
    { tag => 'html',  class => '',             id => '' },
];
my $inherited = _box_line_height(
    _rules('.editor-guide { line-height: 1.5; }'),
    'editor-guide-check', $wrapped_chain );
is( $inherited, '1.5',
    'inheritance walks past an unstyled ancestor to the panel declaration' );
my $nearest_styled = _box_line_height(
    _rules('.wrap { line-height: 2; } .editor-guide { line-height: 1.5; }'),
    'editor-guide-check',
    [ { tag => 'div',   class => 'wrap',        id => '' },
      { tag => 'aside', class => 'editor-guide', id => '' },
      { tag => 'main',  class => '',             id => '' },
      { tag => 'body',  class => '',             id => '' },
      { tag => 'html',  class => '',             id => '' } ] );
is( $nearest_styled, '2', 'inheritance stops at the nearest styled ancestor' );

# The 15:18 pass (PR 367, comments 4915063907 and
# 4915063923): the class readers take an attribute's name
# whole, and the ancestor chain carries inline styles.
my $named_class = _served_element(
    '<p data-class="example" class="editor-guide-alert extra">x</p>',
    'editor-guide-alert' );
is( $named_class->{class}, 'editor-guide-alert extra',
    'the class reader takes the attribute by its whole name, not the tail of data-class' );
my $not_sought = _served_element(
    '<p data-class="editor-guide-check" class="other" id="real-id">x</p>',
    'editor-guide-check' );
is( $not_sought->{id}, '',
    'a sought class named only inside data-class does not claim the tag' );
my $named_chain = _ancestor_chain(
    '<div data-class="wrong" class="editor-guide"><p class="editor-guide-check">x</p></div>',
    'editor-guide-check' );
is( $named_chain->[0]{class}, 'editor-guide',
    'the chain class reader takes the attribute by its whole name' );
my $styled_chain = _ancestor_chain(
    '<aside class="editor-guide"><div style="line-height: 2"><p class="editor-guide-check">x</p></div></aside>',
    'editor-guide-check' );
my $styled_wrap = _box_line_height(
    _rules('.editor-guide { line-height: 1.5; }'),
    'editor-guide-check', $styled_chain );
is( $styled_wrap, '2',
    'an ancestor inline declaration governs before the panel rule' );
my $styled_beaten = _box_line_height(
    _rules('div { line-height: 3 !important; } .editor-guide { line-height: 1.5; }'),
    'editor-guide-check', $styled_chain );
is( $styled_beaten, '3',
    'an important rule on the wrapper beats its normal inline declaration' );

# Round 11 (PR 367, items BB16 and BB17): the font shorthand
# carries a line-height, and the CSS-wide keywords inherit
# and unset resolve through the walk.
my $font_chain = _ancestor_chain(
    '<aside class="editor-guide"><div style="line-height: 1.5; font: 16px/2 monospace"><p class="editor-guide-check">x</p></div></aside>',
    'editor-guide-check' );
my $font_after = _box_line_height(
    _rules('.editor-guide { line-height: 1.55; }'),
    'editor-guide-check', $font_chain );
is( $font_after, '2',
    'a font shorthand after an explicit line-height sets it from its slash component' );
my $font_before_chain = _ancestor_chain(
    '<aside class="editor-guide"><div style="font: 16px/2 monospace; line-height: 1.5"><p class="editor-guide-check">x</p></div></aside>',
    'editor-guide-check' );
my $font_before = _box_line_height(
    _rules('.editor-guide { line-height: 1.55; }'),
    'editor-guide-check', $font_before_chain );
is( $font_before, '1.5',
    'an explicit line-height after the font shorthand stands over its slash component' );
my $font_reset_chain = _ancestor_chain(
    '<aside class="editor-guide"><div style="line-height: 2; font: 16px monospace"><p class="editor-guide-check">x</p></div></aside>',
    'editor-guide-check' );
my $font_reset = _box_line_height(
    _rules('.editor-guide { line-height: 1.55; }'),
    'editor-guide-check', $font_reset_chain );
is( $font_reset, 'normal',
    'a font shorthand with no slash component resets the line-height to its initial value' );
my $font_sheet = _box_line_height(
    _rules('.wrap { line-height: 1.5; font: 16px/2 monospace; } .editor-guide { line-height: 1.55; }'),
    'editor-guide-check',
    [ { tag => 'div',   class => 'wrap',        id => '', inline => {}, inline_important => {} },
      { tag => 'aside', class => 'editor-guide', id => '', inline => {}, inline_important => {} },
      { tag => 'main',  class => '',             id => '', inline => {}, inline_important => {} },
      { tag => 'body',  class => '',             id => '', inline => {}, inline_important => {} },
      { tag => 'html',  class => '',             id => '', inline => {}, inline_important => {} } ] );
is( $font_sheet, '2',
    'a stylesheet font shorthand expands into the line-height cascade the same way' );
my $inherit_chain = _ancestor_chain(
    '<aside class="editor-guide"><div style="line-height: inherit"><p class="editor-guide-check">x</p></div></aside>',
    'editor-guide-check' );
my $inherit_value = _box_line_height(
    _rules('.editor-guide { line-height: 1.5; }'),
    'editor-guide-check', $inherit_chain );
is( $inherit_value, '1.5',
    'a wrapper line-height of inherit resolves to the panel value' );
my $unset_chain = _ancestor_chain(
    '<aside class="editor-guide"><div style="line-height: unset"><p class="editor-guide-check">x</p></div></aside>',
    'editor-guide-check' );
my $unset_value = _box_line_height(
    _rules('.editor-guide { line-height: 1.5; }'),
    'editor-guide-check', $unset_chain );
is( $unset_value, '1.5',
    'a wrapper line-height of unset resolves as inherit for an inherited property' );
my $own_inherit = _box_line_height(
    _rules('.editor-guide { line-height: 1.5; }'),
    _served_element( '<p class="editor-guide-check" style="line-height: inherit">x</p>',
        'editor-guide-check' ),
    $box_chain );
is( $own_inherit, '1.5',
    'the box own line-height of inherit resolves through its ancestors' );
my $chained_chain = _ancestor_chain(
    '<aside class="editor-guide"><div class="mid"><div style="line-height: inherit"><p class="editor-guide-check">x</p></div></div></aside>',
    'editor-guide-check' );
my $chained = _box_line_height(
    _rules('.editor-guide { line-height: 1.5; } .mid { line-height: 2; }'),
    'editor-guide-check', $chained_chain );
is( $chained, '2',
    'inherit resolves to the nearest computed value above it, not the farthest' );

# The adjudicated Minors on BB16 (PR 367, comments
# 4915914332 and 4915914349): the slash may stand spaced,
# and the shorthand is validated before it expands.
my $spaced_slash = _box_line_height(
    _rules('.editor-guide { line-height: 1.55; }'),
    'editor-guide-check',
    _ancestor_chain(
        '<aside class="editor-guide"><div style="line-height: 2; font: 16px / 1.5 monospace"><p class="editor-guide-check">x</p></div></aside>',
        'editor-guide-check' ) );
is( $spaced_slash, '1.5',
    'a spaced slash in the font shorthand still yields its line-height component' );
my $half_spaced = _box_line_height(
    _rules('.editor-guide { line-height: 1.55; }'),
    'editor-guide-check',
    _ancestor_chain(
        '<aside class="editor-guide"><div style="font: 16px /2 monospace"><p class="editor-guide-check">x</p></div></aside>',
        'editor-guide-check' ) );
is( $half_spaced, '2',
    'a slash spaced on one side only still yields its component' );
my $keyword_family = _box_line_height(
    _rules('.editor-guide { line-height: 1.55; }'),
    'editor-guide-check',
    _ancestor_chain(
        '<aside class="editor-guide"><div style="line-height: 2; font: 16px/1.5 inherit"><p class="editor-guide-check">x</p></div></aside>',
        'editor-guide-check' ) );
is( $keyword_family, '2',
    'a shorthand naming a CSS-wide keyword as its family is discarded whole' );
my $unset_family = _box_line_height(
    _rules('.editor-guide { line-height: 1.55; }'),
    'editor-guide-check',
    _ancestor_chain(
        '<aside class="editor-guide"><div style="line-height: 1.5; font: 16px/2 unset"><p class="editor-guide-check">x</p></div></aside>',
        'editor-guide-check' ) );
is( $unset_family, '1.5',
    'unset as the family voids the shorthand the same way' );
my $quoted_family = _box_line_height(
    _rules('.editor-guide { line-height: 1.55; }'),
    'editor-guide-check',
    _ancestor_chain(
        q{<aside class="editor-guide"><div style="line-height: 2; font: 16px/1.5 'inherit'"><p class="editor-guide-check">x</p></div></aside>},
        'editor-guide-check' ) );
is( $quoted_family, '1.5',
    'a quoted keyword is a family name, and the shorthand stands' );
my $whole_value = _box_line_height(
    _rules('.editor-guide { line-height: 1.5; }'),
    'editor-guide-check',
    _ancestor_chain(
        '<aside class="editor-guide"><div style="font: inherit"><p class="editor-guide-check">x</p></div></aside>',
        'editor-guide-check' ) );
is( $whole_value, '1.5',
    'whole-value font inherit still resolves through the walk' );

# Comment 4916116128: a font size may stand as a
# leading-dot decimal.
my $dot_size = _box_line_height(
    _rules('.editor-guide { line-height: 1.55; }'),
    'editor-guide-check',
    _ancestor_chain(
        '<aside class="editor-guide"><div style="line-height: 2; font: .875rem/1.5 monospace"><p class="editor-guide-check">x</p></div></aside>',
        'editor-guide-check' ) );
is( $dot_size, '1.5',
    'a leading-dot decimal size yields its slash component' );
my $zero_size = _box_line_height(
    _rules('.editor-guide { line-height: 1.55; }'),
    'editor-guide-check',
    _ancestor_chain(
        '<aside class="editor-guide"><div style="line-height: 2; font: 0.875rem/1.5 monospace"><p class="editor-guide-check">x</p></div></aside>',
        'editor-guide-check' ) );
is( $zero_size, '1.5',
    'the leading-zero form of the same size yields the same component' );

# Q finding 4917358155, ruled in as a latent fix: the string
# path into the cascade builds its element with the inline
# keys initialised, in step with the keyed path.
my $step_rules = _rules(
    '.editor-guide p.editor-guide-check { line-height: 1.5; }');
my $via_string_path
  = _decl_for_box( $step_rules, 'editor-guide-check', $box_chain );
my $via_keyed_empty = _decl_for_box( $step_rules,
    { tag => 'p', class => 'editor-guide-check', id => '',
      inline => {}, inline_important => {} },
    $box_chain );
is( $via_string_path->{'line-height'}, $via_keyed_empty->{'line-height'},
    'a string call and a keyed element with no inline declarations agree' );
my $via_keyed_inline = _decl_for_box( $step_rules,
    { tag => 'p', class => 'editor-guide-check', id => '',
      inline => { 'line-height' => '2' }, inline_important => {} },
    $box_chain );
is( $via_keyed_inline->{'line-height'}, '2',
    'the keyed element beside it enters the inline cascade as before' );
my $own_source = do {
    my $self = File::Spec->catfile( $Bin,
        '1127-issue365-design-conformance-remainder.t' );
    open my $fh, '<', $self or die "cannot read $self: $!";
    local $/;
    <$fh>;
};
my ($box_sub) = $own_source =~ /(sub _decl_for_box \{.*?\n\})/s;
ok( $box_sub =~ /inline => \{\}/ && $box_sub =~ /inline_important => \{\}/,
    'the string path initialises both inline keys on the element it builds' );

# Review 6337241672, items FF3 to FF5: @supports blocks
# recurse, the exact-width condition is recognised, and
# the ancestor chain is derived per box.
my $supports_basic = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @supports (display: grid) { .editor-guide p.editor-guide-check { line-height: 2; } }' ),
    'editor-guide-check', $box_chain );
is( $supports_basic->{'line-height'}, '2',
    'a rule inside an applicable @supports block stands in the cascade' );
my $supports_and = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @supports (display: grid) and (aspect-ratio: 1/1) { .editor-guide p.editor-guide-check { line-height: 2; } }' ),
    'editor-guide-check', $box_chain );
is( $supports_and->{'line-height'}, '2',
    'an @supports condition joined by and applies when every test holds' );
my $supports_not = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @supports not (display: grid) { .editor-guide p.editor-guide-check { line-height: 2; } }' ),
    'editor-guide-check', $box_chain );
is( $supports_not->{'line-height'}, '1.5',
    'a negated @supports condition keeps its block out' );
my $supports_nested = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media screen { @supports (display: grid) { .editor-guide p.editor-guide-check { line-height: 2; } } }' ),
    'editor-guide-check', $box_chain );
is( $supports_nested->{'line-height'}, '2',
    'an @supports block nested in a media block carries both conditions' );
my $exact_width = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media (width: 1280px) { .editor-guide p.editor-guide-check { line-height: 2; } }' ),
    'editor-guide-check', $box_chain );
is( $exact_width->{'line-height'}, '2',
    'an exact-width media condition matching the check width applies' );
my $exact_width_off = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @media (width: 1024px) { .editor-guide p.editor-guide-check { line-height: 2; } }' ),
    'editor-guide-check', $box_chain );
is( $exact_width_off->{'line-height'}, '1.5',
    'an exact-width media condition away from the check width stays out' );
my $wrapped_html = '<aside class="editor-guide">'
  . '<p class="editor-guide-check">x</p>'
  . '<div class="special"><p class="editor-guide-alert">x</p></div></aside>';
my $wrapped_rules = _rules(
    '.editor-guide { line-height: 1.5; } .special .editor-guide-alert { line-height: 2; }' );
my $alert_own_chain = _box_line_height( $wrapped_rules,
    _served_element( $wrapped_html, 'editor-guide-alert' ),
    _ancestor_chain( $wrapped_html, 'editor-guide-alert' ) );
is( $alert_own_chain, '2',
    'a wrapper standing on the alert alone governs it through its own chain' );
my ($loop_span) = $own_source =~ /(for my \$box \(.*?editor-guide-alert.*?^})/ms;
ok( $loop_span && $loop_span =~ /_ancestor_chain\(\s*\$page_html,\s*\$box->\[1\]\s*\)/,
    'the panel judgement derives the ancestor chain per box inside its loop' );

# Comment 4918545874: a supports test is a property and
# value pair, not declaration-shaped text.
my $unsupported_value = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @supports (display: definitely-not-a-display) { .editor-guide p.editor-guide-check { line-height: 2; } }' ),
    'editor-guide-check', $box_chain );
is( $unsupported_value->{'line-height'}, '1.5',
    'an unsupported display value keeps the @supports block out' );
my $flex_value = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @supports (display: flex) { .editor-guide p.editor-guide-check { line-height: 2; } }' ),
    'editor-guide-check', $box_chain );
is( $flex_value->{'line-height'}, '2',
    'a further keyword from the display table stands admitted' );

# Review 6337932478, items GG3 and GG4: the annotation is
# stripped before validation, and a CSS-wide keyword is a
# complete display value.
my $annotated_value = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @supports (display: grid !important) { .editor-guide p.editor-guide-check { line-height: 2; } }' ),
    'editor-guide-check', $box_chain );
is( $annotated_value->{'line-height'}, '2',
    'a trailing !important annotation is stripped before the display value is validated' );
my $wide_value = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @supports (display: inherit) { .editor-guide p.editor-guide-check { line-height: 2; } }' ),
    'editor-guide-check', $box_chain );
is( $wide_value->{'line-height'}, '2',
    'a CSS-wide keyword stands as a complete display value' );

# Review 6338220074: default is not a CSS-wide keyword,
# and a value the strip leaves empty fails the test.
my $default_value = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @supports (display: default) { .editor-guide p.editor-guide-check { line-height: 2; } }' ),
    'editor-guide-check', $box_chain );
is( $default_value->{'line-height'}, '1.5',
    'display default is not a CSS-wide keyword and stays rejected' );
my $empty_value = _decl_for_box(
    _rules( '.editor-guide p.editor-guide-check { line-height: 1.5; }'
          . ' @supports (display: !important) { .editor-guide p.editor-guide-check { line-height: 2; } }' ),
    'editor-guide-check', $box_chain );
is( $empty_value->{'line-height'}, '1.5',
    'a value left empty by the annotation strip fails the test' );

# Issue 756: the ancestor-chain instrument judges markup only.
# Cells 49-50 red on master itself because _ancestor_chain
# parses the raw text inside script elements as markup: the
# served chrome script's replace(/</g, ...) reads as a closing
# tag g and empties the stack, so correct markup reports
# aside,div. The cells below stage the whole class the helper
# can meet in a served page, each with tag-like text that a
# browser never puts in the element stack, and judge the exact
# chain beside it. Raw text: script and style. RCDATA:
# textarea (the editor serves the bookmark source inside one,
# Web/App.pm instruction-source) and title (every served
# page). Comments. Quoted attribute values holding angle
# brackets, double and single quoted. The same readers in
# _served_element, which can otherwise take a paragraph that
# exists only inside a script, a comment or a textarea.
# Named out, with the ground in the issue 756 record: xmp,
# iframe, noembed, noframes, plaintext and noscript (none is
# served anywhere in lib or share), CDATA and other bogus
# comments, the script-data double-escape shape (a comment
# opener and a nested script opener inside one script), and
# the inline style and rail extractions above, which read the
# served page alone and take no staged markup. No skip is
# added and no product file is touched by this ticket.
my $i756_tags = sub {
    my ($chain) = @_;
    return join( ',', map { $_->{tag} } @$chain );
};
my $i756_guide = '<div class="editor-workspace"><aside class="editor-guide">'
  . '<p class="editor-guide-check">x</p></aside></div>';

is( $i756_tags->( _ancestor_chain(
        '<html><head><title>T</title><style>.a { color: red; }</style>'
          . '<script src="x.js"></script></head><body><main>&lt;/main&gt;'
          . $i756_guide . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756 control: an external script, a plain style and escaped tag text leave the chain whole' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main><script>var s = t.replace(/</g, \'&lt;\');'
          . ' var h = "</main><div class=\"fake\">"; if (a < b) { go(); }</script>'
          . $i756_guide . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: script raw text holding a replace pattern and tag-like strings never enters the stack' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main><script>var h = \'<p class="editor-guide-check">fake</p>\';</script>'
          . $i756_guide . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: a sought paragraph that exists only inside a script is not the element judged' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main><style>.x::after { content: "</main><div>"; }'
          . ' .a > .b { color: red; }</style>'
          . $i756_guide . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: style raw text holding tag-like content never enters the stack' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main><!-- </main><div class="fake">'
          . '<p class="editor-guide-check">fake</p> -->'
          . $i756_guide . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: a comment holding closing tags and a fake paragraph is not markup' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main><div class="editor-workspace">'
          . '<textarea class="instruction-source"></main>'
          . '<p class="editor-guide-check">source</p></textarea>'
          . '<aside class="editor-guide"><p class="editor-guide-check">x</p></aside></div>'
          . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: textarea source text holding tags is text, never the stack or the element' );

is( $i756_tags->( _ancestor_chain(
        '<html><head><title>Notes </main><div class="fake"></title></head>'
          . '<body><main>' . $i756_guide . '</main></body></html>',
        'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: title text holding tag-like words leaves the body chain whole' );

my $i756_quoted = _ancestor_chain(
    '<html><body><main><div title="a > b" class="editor-workspace" id="ws">'
      . '<aside class="editor-guide"><p class="editor-guide-check">x</p></aside></div>'
      . '</main></body></html>', 'editor-guide-check' );
is( $i756_tags->($i756_quoted) . '|' . $i756_quoted->[1]{class} . '|' . $i756_quoted->[1]{id},
    'aside,div,main,body,html|editor-workspace|ws',
    'issue 756: a greater-than inside a quoted attribute does not end the tag or lose its class and id' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main><div title="</main><span>" class="editor-workspace">'
          . '<aside class="editor-guide"><p class="editor-guide-check">x</p></aside></div>'
          . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: tag-like text inside a quoted attribute opens and closes nothing' );

is( $i756_tags->( _ancestor_chain(
        q{<html><body><main><div title='a > </main><span>' class="editor-workspace">}
          . '<aside class="editor-guide"><p class="editor-guide-check">x</p></aside></div>'
          . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: a single-quoted attribute holding angle brackets is one value' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main><script data-note="</script>">var h = "</main><div>";</script>'
          . $i756_guide . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: a script end tag named inside its own quoted attribute does not end the raw text early' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main><SCRIPT>var h = "</main>";</SCRIPT>'
          . '<Style>.x { content: "<div>"; }</sTyLe>'
          . $i756_guide . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: raw text elements are read without regard to letter case' );

is( $i756_tags->( _ancestor_chain(
        "<html><body><main><script>var h = \"</main>\";</script >"
          . "<style>.x { content: \"<div>\"; }</style\n>"
          . $i756_guide . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: a raw text end tag carrying trailing space still ends it' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main><script>var a = "</style></textarea><!--";</script>'
          . '<style>.x { content: "</script></main>"; }</style>'
          . '<div class="editor-workspace" style="line-height: 2">'
          . '<aside class="editor-guide"><p class="editor-guide-check">x</p></aside></div>'
          . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: one raw element naming another end tag does not cross their boundaries' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main><script>var h = \'<p class="editor-guide-check">x</p>\';',
        'editor-guide-check' ) ),
    '',
    'issue 756: an unclosed script holds the rest of the page as raw text, so no element stands' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main><!-- <p class="editor-guide-check">x</p>',
        'editor-guide-check' ) ),
    '',
    'issue 756: an unclosed comment likewise yields no element' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main></unopened>' . $i756_guide . '</main></body></html>',
        'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: an unmatched closing tag preserves the real open ancestors' );

# The instrument must still tell the truth the other way: with
# the same script standing, a guide moved out of main reports
# no main, and a rule scoped under main does not match. A fix
# that fabricated or retained main would green cells 49-50 and
# red here by name.
my $i756_outside = _ancestor_chain(
    '<html><body><script>var s = t.replace(/</g, \'&lt;\');</script>'
      . '<main><p>elsewhere</p></main>' . $i756_guide . '</body></html>',
    'editor-guide-check' );
is( $i756_tags->($i756_outside), 'aside,div,body,html',
    'issue 756: a guide moved out of main reports a chain with no main in it' );
is( _decl_for_box(
        _rules('main .editor-guide p.editor-guide-check { line-height: 2; }'),
        { tag => 'p', class => 'editor-guide-check', id => '' }, $i756_outside
    )->{'line-height'},
    undef,
    'issue 756: a rule scoped under main does not match a guide standing outside it' );

my $i756_served_script = _served_element(
    '<script>var h = \'<p class="editor-guide-check" id="fake" style="line-height: 9">f</p>\';</script>'
      . '<p class="editor-guide-check" id="real" style="line-height: 2">x</p>',
    'editor-guide-check' );
is( $i756_served_script->{id} . '|' . ( $i756_served_script->{inline}{'line-height'} // '' ),
    'real|2',
    'issue 756: the served element is never a paragraph inside a script' );

my $i756_served_comment = _served_element(
    '<!-- <p class="editor-guide-check" id="fake" style="line-height: 9">f</p> -->'
      . '<textarea><p class="editor-guide-check" id="source" style="line-height: 8">s</p></textarea>'
      . '<p class="editor-guide-check" id="real" style="line-height: 2">x</p>',
    'editor-guide-check' );
is( $i756_served_comment->{id} . '|' . ( $i756_served_comment->{inline}{'line-height'} // '' ),
    'real|2',
    'issue 756: the served element is never a paragraph inside a comment or a textarea' );

my $i756_served_quoted = _served_element(
    '<p title="a > </main>" class="editor-guide-check" id="real" style="line-height: 2">x</p>',
    'editor-guide-check' );
is( $i756_served_quoted->{id} . '|' . ( $i756_served_quoted->{inline}{'line-height'} // '' ),
    'real|2',
    'issue 756: a quoted attribute holding angle brackets before the class does not hide the served element' );

is( $i756_tags->( _ancestor_chain(
        '<html><body><main><script data-note="</script>">'
          . '<p class="editor-guide-check">x</p>',
        'editor-guide-check' ) ),
    '',
    'issue 756: a script end tag inside a quoted attribute closes nothing, so the unclosed script holds the rest' );

# Visitor attack (Iris): three shapes a sequential strip, a
# naive raw opener or the standing attribute readers green by
# accident above. A raw opener inside another region: stripping
# script first finds the opener in the comment, and the unclosed
# script the cells above demand then swallows the page; the
# textarea source likewise holds a script opener and a comment
# opener. Only a scanner that judges each region where it
# stands leaves the chain whole.
is( $i756_tags->( _ancestor_chain(
        '<html><body><main><!-- retired <script> markup -->'
          . '<div class="editor-workspace">'
          . '<textarea class="instruction-source"><script><!-- source</textarea>'
          . '<aside class="editor-guide"><p class="editor-guide-check">x</p></aside></div>'
          . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: a script opener inside a comment or a textarea opens no raw text' );

# The biting quoted-opener form: a greater-than before the end
# tag inside the attribute, so a naive [^>]* opener ends inside
# the quotes and the strip stops at the attribute end tag,
# leaving the raw </main> standing as markup. (The end-tag-only
# cells above green that opener by accident.)
is( $i756_tags->( _ancestor_chain(
        '<html><body><main><script data-note="> </script>">var h = "</main>";</script>'
          . $i756_guide . '</main></body></html>', 'editor-guide-check' ) ),
    'aside,div,main,body,html',
    'issue 756: a greater-than and an end tag inside a script quoted attribute end neither tag nor raw text' );

# Attribute readers judge attributes, never quoted text: a
# single-quoted title naming fake class, id and style beside the
# real ones, on the ancestor and on the served paragraph alike.
my $i756_fake_attrs = q{title=' class="fake" id="fake" style="line-height: 9"'};
my $i756_attr_page =
    '<html><body><main><div ' . $i756_fake_attrs
  . ' class="editor-workspace" id="ws" style="line-height: 2">'
  . '<aside class="editor-guide"><p ' . $i756_fake_attrs
  . ' class="editor-guide-check" id="real" style="line-height: 2">x</p></aside></div>'
  . '</main></body></html>';
my $i756_attr_chain  = _ancestor_chain( $i756_attr_page, 'editor-guide-check' );
my $i756_attr_served = _served_element( $i756_attr_page, 'editor-guide-check' );
is( join( '|',
        $i756_tags->($i756_attr_chain),
        $i756_attr_chain->[1]{class} // '', $i756_attr_chain->[1]{id} // '',
        $i756_attr_chain->[1]{inline}{'line-height'} // '',
        $i756_attr_served->{class}, $i756_attr_served->{id},
        $i756_attr_served->{inline}{'line-height'} // '' ),
    'aside,div,main,body,html|editor-workspace|ws|2|editor-guide-check|real|2',
    'issue 756: fake attributes inside a quoted title are never the class, id or inline style read' );

my $i756_served_style = _served_element(
    q{<style>.x::after { content: '<p class="editor-guide-check" id="fake" style="line-height: 9">f</p>'; }</style>}
      . '<title><p class="editor-guide-check" id="titled" style="line-height: 8">t</p></title>'
      . '<p class="editor-guide-check" id="real" style="line-height: 2">x</p>',
    'editor-guide-check' );
is( $i756_served_style->{id} . '|' . ( $i756_served_style->{inline}{'line-height'} // '' ),
    'real|2',
    'issue 756: the served element is never a paragraph inside a style or a title' );

# Delta attack (Iris), two bounded cells. The fake title above
# stands only before the real attributes, so a last-wins hash
# attribute parser (the natural lazy fix; first-match was the
# standing fault) greens it. Fake after real must read real on
# the ancestor and the served paragraph alike, staged on
# separate pages so neither reader masks the other.
my $i756_after_chain = _ancestor_chain(
    '<html><body><main><div class="editor-workspace" id="ws"'
      . ' style="line-height: 2" ' . $i756_fake_attrs . '>'
      . '<aside class="editor-guide"><p class="editor-guide-check">x</p></aside></div>'
      . '</main></body></html>', 'editor-guide-check' );
my $i756_after_served = _served_element(
    '<p class="editor-guide-check" id="real" style="line-height: 2" '
      . $i756_fake_attrs . '>x</p>', 'editor-guide-check' );
is( join( '|',
        $i756_tags->($i756_after_chain),
        $i756_after_chain->[1]{class} // '', $i756_after_chain->[1]{id} // '',
        $i756_after_chain->[1]{inline}{'line-height'} // '',
        $i756_after_served->{class}, $i756_after_served->{id},
        $i756_after_served->{inline}{'line-height'} // '' ),
    'aside,div,main,body,html|editor-workspace|ws|2|editor-guide-check|real|2',
    'issue 756: fake attributes in a quoted title after the real ones are never the class, id or inline style read' );

# A region search that does not skip ordinary tags takes a
# script opener inside a quoted attribute as unclosed raw text
# and swallows the page. Tag-like quoted text opens nothing,
# raw openers included, and the tag carrying it keeps its class.
my $i756_opener = _ancestor_chain(
    '<html><body><main><div title="<script>" class="editor-workspace">'
      . '<aside class="editor-guide"><p class="editor-guide-check">x</p></aside></div>'
      . '</main></body></html>', 'editor-guide-check' );
is( $i756_tags->($i756_opener) . '|' . ( $i756_opener->[1]{class} // '' ),
    'aside,div,main,body,html|editor-workspace',
    'issue 756: a script opener inside a quoted attribute opens no raw text' );

my $i756_whitespace_opener = _ancestor_chain(
    '<html><body><main></main>< main>' . $i756_guide . '</body></html>',
    'editor-guide-check' );
is( $i756_tags->($i756_whitespace_opener), 'aside,div,body,html',
    'issue 756: whitespace before a tag name does not create an outside main ancestor' );
ok( !_selector_matches(
        'main .editor-guide p.editor-guide-check',
        { tag => 'p', class => 'editor-guide-check', id => '' },
        $i756_whitespace_opener ),
    'issue 756: a main-scoped rule does not match through a whitespace-prefixed opener' );

for my $i756_raw_tag (qw(script style textarea title)) {
    my $i756_end_tag = _served_element(
        '<' . $i756_raw_tag . '>source</' . $i756_raw_tag . '/>'
          . '<p class="editor-guide-check" id="real">x</p>',
        'editor-guide-check' );
    is( $i756_end_tag->{id}, 'real',
        "issue 756: a solidus after the $i756_raw_tag end name closes raw text" );

    my $i756_self_closing_raw = _served_element(
        '<' . $i756_raw_tag . '/><p class="editor-guide-check" id="fake">f</p>'
          . '</' . $i756_raw_tag . '><p class="editor-guide-check" id="real">x</p>',
        'editor-guide-check' );
    is( $i756_self_closing_raw->{id}, 'real',
        "issue 756: a self-closing $i756_raw_tag opener still holds its raw text" );
}

my $i756_self_closing_raw_chain = _ancestor_chain(
    '<html><body><main><script/>source</main></script>' . $i756_guide
      . '</main></body></html>',
    'editor-guide-check' );
is( $i756_tags->($i756_self_closing_raw_chain), 'aside,div,main,body,html',
    'issue 756: a self-closing raw opener keeps its script content out of the ancestor stack' );

my $i756_unquoted_apostrophe_chain = _ancestor_chain(
    '<html><body><main><div title=Ada\'s></div>' . $i756_guide . '</main></body></html>',
    'editor-guide-check' );
is( $i756_tags->($i756_unquoted_apostrophe_chain), 'aside,div,main,body,html',
    'issue 756: an apostrophe in an unquoted attribute value does not hide following markup' );

my $i756_svg_self_closing_title_chain = _ancestor_chain(
    '<svg><title/></svg><html><body><main>' . $i756_guide . '</main></body></html>',
    'editor-guide-check' );
is( $i756_tags->($i756_svg_self_closing_title_chain), 'aside,div,main,body,html',
    'issue 756: a self-closing SVG title does not hide later HTML markup' );

my $i756_unquoted_solidus_chain = _ancestor_chain(
    '<html><body><main><div class="editor-workspace"><div data-base=/app/></div>'
      . '<aside class="editor-guide"><p class="editor-guide-check">x</p></aside>'
      . '</div></main></body></html>',
    'editor-guide-check' );
is( $i756_tags->($i756_unquoted_solidus_chain), 'aside,div,main,body,html',
    'issue 756: a solidus in an unquoted value does not self-close a non-void HTML element' );

my $i756_long_end_name = _served_element(
    '<script>var x = "</scripture><p class="editor-guide-check" id="fake">";</script>'
      . '<p class="editor-guide-check" id="real">x</p>',
    'editor-guide-check' );
is( $i756_long_end_name->{id}, 'real',
    'issue 756: a longer raw end-tag name does not close script text' );

for my $i756_comment_open_close (
    [ '<!-->',  'abrupt empty comment' ],
    [ '<!--->', 'second abrupt empty comment' ],
    [ '<!-- retired </main> --!>', 'bang terminator' ],
  )
{
    my ( $i756_comment, $i756_comment_name ) = @{$i756_comment_open_close};
    my $i756_comment_chain = _ancestor_chain(
        '<html><body>' . $i756_comment . '<main>' . $i756_guide
          . '</main><!-- end --></body></html>', 'editor-guide-check' );
    is( $i756_tags->($i756_comment_chain), 'aside,div,main,body,html',
        "issue 756: markup after the $i756_comment_name remains visible" );
}

done_testing();

__END__

=head1 NAME

t/1127-issue365-design-conformance-remainder.t - pins for the Editor Workspace design-conformance remainder

=head1 PURPOSE

Pin the 23 design-conformance differences issue 365 carries:
the narrow-width stacking of the rail and guidance panel, the
rail's construction and entry styling, the workspace
min-height, and the guidance panel boxes' line-height - each
judged from the served page and its stylesheet, as the issue
349 conformance harness judges them. It also pins the test
instrument's markup reader: comments, raw-text and RCDATA
content, quoted attributes, malformed tag openers and
unmatched closing tags must not fabricate served elements or
ancestor chains.

=head1 WHY IT EXISTS

Issue 350 brought the Editor Workspace to the chosen design
region by region and left the harness's finer readings
standing deliberately. Without pins in the suite, those 23
readings live only in the harness's own branch; this file
holds them in the standing suite, in the same terms the
harness reads, so the correction lands test-first and the
readings cannot silently return. Issue 756 adds regressions
for the reader itself because a false ancestor chain can make
these conformance checks red on correct markup or green on
incorrect markup.

=head1 WHEN TO USE

Run this file when the editor stylesheet's rail, layout,
guidance panel or narrow-width rules change, or when the
Editor Workspace markup for the rail changes. Run it when
the helper that reads served markup changes, including its
handling of comments, raw-text elements, quoted attributes,
tag boundaries or ancestor chains. Unmatched closing tags
leave the open ancestor chain intact. It stands beside
t/1106, t/1107 and t/1126 in the suite.

=head1 HOW TO USE

Run it with prove from the repository root, with the built
library on the include path:

  prove -Ilib -Iblib/lib -Iblib/arch t/1127-issue365-design-conformance-remainder.t

The file boots the web application against a fixture home,
serves the blank editor, and asserts against the served
page's markup and stylesheet. Its focused reader pins use
staged HTML strings to verify that only real tags, attributes
and ancestor relationships are judged.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/. The issue
365 verification and the issue 349 harness readings cite its
results.

=head1 EXAMPLES

A stylesheet whose 900px media block hides the rail fails the
stacking pins; one that stacks the regions passes them. A
rail entry built as a list item fails the entry pin; a link
displayed as a block passes it. A guidance check box whose
effective line-height is the panel's 1.55 fails its pin; one
standing at 1.5 passes. A fake paragraph inside a script or
comment must not become the served guidance box; a quoted
attribute containing a tag opener must not change the
ancestor chain; an unmatched closing tag must preserve that
chain; and a real script end tag followed by a solidus must
still expose the markup that follows it.

=cut
