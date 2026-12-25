use strict;
use warnings;

# Issue 716: editor focus is invisible. Mapped on master
# b090f1b06532 (658 in): App.pm .instruction-block-editor and
# .editor-title-area carry outline: none, no :focus or
# :focus-within rule stands in the editor stylesheet, and
# .editor-stack has only a static 1px #2a2f36 border. The
# mapping found one seat the ticket's evidence does not name:
# a single-line TITLE is not the textarea at all - the script
# mints an .editor-title-input directly in the block wrapper,
# outside any .editor-stack, with no outline removal and so
# only the browser default. A multi-line TITLE is the
# .editor-title-area textarea inside a stack. The authoritative
# after mock outlines the entire .editor-block, including its
# label and editor surface. One .editor-block:focus-within rule
# covers the title input and every textarea without a second ring.
#
# What this file proves and what it does not. It parses the CSS
# actually served in both editor views (comments stripped,
# @media recursed, selector lists split), so a substring in a
# comment, a neighbour rule or a phone-media override cannot
# pass or hide. Layout shift: box-shadow is paint-only by CSS
# specification and the focus rules are refused every
# layout-affecting declaration, which is stronger than one
# measured width - but it is not a rendered measurement, and
# this harness has no layout engine. AC3's measured cell and
# AC6's eyeball (at least 99 percent, focused and unfocused,
# phone width) stay Ada's on the final head; nothing here
# fakes them. Keyboard and mouse alike needs no separate pin:
# :focus and :focus-within do not distinguish input method,
# unlike :focus-visible, and a :focus-visible-only rule reds
# here because the exact selectors are required.
#
# Census guard (AC5), doable and done: every suppressed outline
# selector in the served editor CSS must be a known seat whose
# covering focus rule stands (the shared .editor-block
# :focus-within wrapper around every seat, premises asserted).
# A future outline-none seat, or
# deleting a covering rule, reds by name. Bounded: the census
# judges the served editor stylesheet, not inline styles the
# script might mint tomorrow; the script is separately refused
# boxShadow and style.outline (AC7, no JavaScript).
#
# Attack round (Amara): a focus rule counts only bare or under
# .editor-block, the wrapper the script premises prove holds
# both seats - .modal .editor-stack:focus-within paints nothing
# in the editor and must never satisfy exactly-one. The cascade
# is judged as a class, not by spelling: no resting box-shadow
# on either seat (a later .editor-block .editor-stack shadow
# ties the focus rule at 0,2,0 and wins), no resting visible
# outline, and no !important box-shadow or outline anywhere in
# the stylesheet, since proving a selector cannot match a seat
# needs a selector engine this harness does not fake. The title
# input clears its browser outline so it cannot double-ring.
# The census also catches outline-style:
# none and outline-width: 0, not the shorthand alone.
#
# Re-attack round, structural fix at the detection seam. The
# first cascade check asked whether a target SPELLED a seat as
# a dot-class, so [class~="editor-stack"], a universal under
# .editor-block, and their whole family greened. The question
# is now inverted: a box-shadow or a visible outline anywhere
# in the served stylesheet is refused unless its selector is
# PROVEN disjoint from both seats, or it is the exact ring on
# an exact focus selector. The seats are premises: a div whose
# sole class is editor-stack and an input whose sole class is
# editor-title-input, neither with an id. Proven disjoint is
# therefore only: a pseudo-element target; a target element
# that is neither div nor input; or a target requiring, outside
# any functional pseudo-class, an id or a class other than the
# two seat classes. Everything else may match and reds, in any
# spelling and at any specificity, order, state or !important:
# dot, [class], [class~=], [class*=], [class^=], [class$=],
# [class|=], other attributes, universal, bare div/input,
# :is/:where/:matches/:not/:has wrappers, CSS-escaped names
# (escapes decoded before judging), substring and case forms,
# ancestors, combinators and media. Selector-list commas inside
# a wrapper split into fragments and each fragment is judged,
# so a seat-bearing arm cannot hide behind a disjoint one.
# Specificity is never computed: refusing every may-match
# shadow is stronger than ranking it, and the stylesheet today
# carries no box-shadow at all, so nothing legitimate is lost;
# a future shadow on a provably disjoint seat (a modal, a
# button) still passes. Honest bound: this judges the served
# stylesheet, not inline styles or a stylesheet minted later,
# and a selector requiring another class is disjoint only while
# the sole-class premises stand, which is why they are asserted.
#
# Third round, fail closed. Shape-fixing killers one at a time
# lost to all:initial, a duplicate !important declaration the
# hash collapsed, and nesting/@scope the parser skipped whole.
# The parser now judges exactly this and refuses the rest
# loudly, by name, in its own cell: flat style rules whose
# bodies are semicolon declarations with plain property names,
# and @media/@supports/@layer blocks recursed (condition never
# excuses a rule). Anything else in served CSS is unjudged and
# reds: every other at-rule (@scope, @container, @keyframes,
# @font-face, @import and kin, block or statement), nested
# rules or a brace in a body, a declaration that does not parse
# or whose property is escaped or otherwise not plain, an
# unmatched brace, and any trailing text. Declarations stand
# as a list and every one is judged, so !important anywhere in
# a rule is true and a duplicate cannot hide behind the last
# value. all is a ring-affecting property (it resets box-shadow
# and outline), vendor-prefixed shadow/outline forms likewise;
# without @keyframes, animation has nothing to run. A
# pseudo-element proves disjoint only with :: outside
# attributes and parentheses, so :not([data-x="::"]) proves
# nothing. Master CSS is flat rules plus one @media, so
# fail-closed costs nothing legitimate; a future construct
# reds here and gets judged properly then, never skipped.
#
# Proportionate shape (Amara, adopted by Ryan; an exact-pair
# allowlist census was tried and dropped - it froze ordinary
# design, margin and font-size included, and still could not
# close occlusion or focus behaviour). The third-round form
# stands, plus named additions only: transition, animation and
# clip-path are ring-affecting on a rule that may match a seat
# (a 9999s delay or clip-path: inset(0) hides the ring whole);
# a proven container may not gain overflow hidden/clip or a
# mask, which reds the realistic accident of a flush stack
# clipped by its block (the seat's own standing overflow:
# hidden stays - a box-shadow is not clipped by its own box);
# and the script is refused hyphenated ring strings,
# setAttribute('style', ...) and style indexing, not every
# attribute or class road. Ordinary design stays green: margin,
# gap, font-size and a data attribute are none of this file's
# business.
#
# Named limit, not faked: no stylesheet census closes
# ::after occlusion, a focusin blur(), a hidden seat, or
# rendered clipping in the built page. Those are judged
# rendered by Ada at at least 99 percent plus phone width at
# the final built head. This file does not claim them.

use Cwd qw(getcwd);
use File::Temp qw(tempdir);
use Test::More;
use FindBin qw($Bin);
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $RING = '0 0 0 2px #2273c2';
my %EXACT_RING = map { $_ => 1 }
  ( '.editor-block:focus-within',
    '.editor-stack:focus-within', '.editor-block .editor-stack:focus-within',
    '.editor-title-input:focus',  '.editor-block .editor-title-input:focus' );

sub _trim { my $s = shift // ''; $s =~ s/\A\s+//; $s =~ s/\s+\z//; $s =~ s/\s+/ /g; $s }

sub _declaration_parts {
    my ($body) = @_;
    my @parts;
    my ( $start, $quote, $escaped, $bad, $trailing_escape ) = ( 0, '', 0, 0, 0 );
    my @close_for;
    for ( my $i = 0 ; $i < length($body) ; $i++ ) {
        my $ch = substr $body, $i, 1;
        if ($quote) {
            if ($escaped) { $escaped = 0 }
            elsif ( $ch eq '\\' ) { $escaped = 1 }
            elsif ( $ch eq $quote ) { $quote = '' }
            next;
        }
        if ( $ch eq '"' || $ch eq "'" ) { $quote = $ch; next }
        if ( $ch eq '\\' ) {
            if ( $i + 1 < length $body ) { $i++; next }
            $trailing_escape = 1;
            next;
        }
        if ( $ch eq '(' ) { push @close_for, ')'; next }
        if ( $ch eq '[' ) { push @close_for, ']'; next }
        if (@close_for) {
            my $expected = $close_for[-1];
            if ( $ch eq $expected ) { pop @close_for }
            elsif ( $ch eq ')' || $ch eq ']' ) { $bad = 1 }
            next;
        }
        $bad = 1 if $ch eq ')' || $ch eq ']';
        if ( $ch eq ';' ) {
            push @parts, substr( $body, $start, $i - $start );
            $start = $i + 1;
        }
    }
    push @parts, substr( $body, $start );
    my $error = ( $escaped || $trailing_escape ) ? 'trailing escape in value'
      : ( $quote || @close_for || $bad ) ? 'unclosed or mismatched value delimiter' : '';
    return ( \@parts, $error );
}

# Recursive rule parser, fail closed: style rules and
# @media/@supports/@layer blocks are judged; anything else is
# collected unjudged and reds in its own cell, never skipped.
sub _rules {
    my ( $css, $cond, $out, $unjudged ) = @_;
    $out //= []; $unjudged //= [];
    while ( $css =~ /\S/ ) {
        $css =~ s/\A\s+//;
        if ( $css =~ /\A([^;{}]+);/s ) {    # a statement: @import, @layer a, stray text
            push @$unjudged, 'statement: ' . _trim($1);
            $css = substr $css, $+[0];
            next;
        }
        unless ( $css =~ /\A([^{}]+)\{/s ) {
            push @$unjudged, 'trailing text: ' . _trim( substr $css, 0, 80 );
            last;
        }
        my $prelude = _trim($1);
        my $rest = substr( $css, $+[0] );
        my ( $depth, $i, $quote ) = ( 1, 0, '' );
        while ( $i < length $rest ) {
            my $ch = substr $rest, $i, 1;
            if    ($quote)          { $quote = '' if $ch eq $quote }
            elsif ( $ch =~ /["']/ ) { $quote = $ch }
            elsif ( $ch eq '{' )    { $depth++ }
            elsif ( $ch eq '}' )    { $depth--; last if $depth == 0 }
            $i++;
        }
        if ($depth) { push @$unjudged, "unmatched brace: $prelude"; last }
        my $body = substr $rest, 0, $i;
        $css = substr $rest, $i + 1;
        if ( $prelude =~ /\A\@(?:media|supports|layer)\b/ ) {
            my $nested_condition = defined $cond && $cond ne ''
              ? "$cond $prelude" : $prelude;
            _rules( $body, $nested_condition, $out, $unjudged );
        }
        elsif ( $prelude =~ /\A\@/ ) {
            push @$unjudged, "at-rule: $prelude";
        }
        elsif ( $body =~ /[{}]/ ) {
            push @$unjudged, "nested rule in: $prelude";
        }
        else {
            my ( %decl, @decls, @order );
            my ( $parts, $parts_error ) = _declaration_parts($body);
            if ($parts_error) {
                push @$unjudged, "$prelude declaration: $parts_error";
                next;
            }
            for my $d ( @{$parts} ) {
                next unless $d =~ /\S/;
                if ( $d =~ /\A\s*(-{0,2}[a-zA-Z][\w-]*)\s*:\s*(.+?)\s*\z/s ) {
                    my ( $p, $v ) = ( lc $1, _trim( lc $2 ) );
                    push @order, $p; push @decls, [ $p, $v ]; $decl{$p} = $v;
                }
                else { push @$unjudged, "$prelude declaration: " . _trim($d) }
            }
            my ( $selectors, $selector_error ) = _selector_list_parts($prelude);
            if ($selector_error) {
                push @$unjudged, "$prelude selector: $selector_error";
                next;
            }
            push @$out, { selectors => $selectors,
                          decl => \%decl, decls => \@decls, props => \@order, cond => $cond // '' };
        }
    }
    return ( $out, $unjudged );
}

sub _vals { my ( $r, $p ) = @_; map { $_->[1] } grep { $_->[0] eq $p } @{ $r->{decls} } }

sub _script_blocks {
    my ($html) = @_;
    return $html =~ m{<script[^>]*>(.*?)</script>}gs;
}

sub _focus_selector_matches {
    my ( $selector, $required ) = @_;
    return $selector eq $required || $selector eq ".editor-block $required";
}

# _ring_rule_selectors_supported($rule, $exact_ring)
# Accept a focus-ring rule only when every selector-list member is an
# explicitly supported editor selector. Inputs: parsed rule and exact
# selector hash. Output: boolean.
sub _ring_rule_selectors_supported {
    my ( $rule, $exact_ring ) = @_;
    return 0 if !$rule || ref $rule ne 'HASH' || ref $rule->{selectors} ne 'ARRAY';
    return 0 if !@{ $rule->{selectors} };
    return !( grep { !$exact_ring->{$_} } @{ $rule->{selectors} } );
}

# _selector_list_parts($prelude)
# Split a CSS selector list only at top-level commas and reject
# unbalanced brackets, functions, quotes or escapes. Input: rule
# selector prelude. Output: selector arrayref and error string.
sub _selector_list_parts {
    my ($prelude) = @_;
    my @parts;
    my @stack;
    my $start = 0;
    my $quote = '';
    my $escaped = 0;
    for my $i ( 0 .. length($prelude) - 1 ) {
        my $ch = substr $prelude, $i, 1;
        if ($escaped) { $escaped = 0; next }
        if ( $ch eq '\\' ) { $escaped = 1; next }
        if ($quote) {
            $quote = '' if $ch eq $quote;
            next;
        }
        if ( $ch eq '"' || $ch eq "'" ) { $quote = $ch; next }
        if ( $ch eq '(' ) { push @stack, ')'; next }
        if ( $ch eq '[' ) { push @stack, ']'; next }
        if ( $ch eq ')' || $ch eq ']' ) {
            return ( [], 'unbalanced selector syntax' )
              if !@stack || pop(@stack) ne $ch;
            next;
        }
        if ( $ch eq ',' && !@stack ) {
            my $part = _trim( substr $prelude, $start, $i - $start );
            return ( [], 'empty selector in selector list' ) if $part eq '';
            push @parts, $part;
            $start = $i + 1;
        }
    }
    return ( [], 'unbalanced selector syntax' ) if $quote || @stack || $escaped;
    my $part = _trim( substr $prelude, $start );
    return ( [], 'empty selector in selector list' ) if $part eq '';
    push @parts, $part;
    return ( \@parts, '' );
}

# _selector_may_affect_editor_focus($selector)
# Decide whether a focus selector can reach an editor seat or
# control. Input: one CSS selector. Output: boolean.
sub _selector_may_affect_editor_focus {
    my ($selector) = @_;
    my $state = $selector;
    $state =~ s/\[[^\]]*\]//g;
    return 0 if $state !~ /:(?:focus-within|focus-visible|focus)(?![\w-])/;
    return 1 if $state =~ /\.(?:editor-(?:workspace|blocks|block|stack|title-area|title-input)|instruction-block-editor)(?![\w-])/;
    return 1 if $state =~ /#(?:instruction-form|instruction-blocks)(?![\w-])/;
    return 1 if $state =~ /(?:^|[\s>+~])(?:html|body|main|form)\b/i;
    return 1 if $state =~ /(?:^|[\s>+~])(?:input|textarea)\b/i;
    return !_disjoint($state);
}

# _focus_layout_findings($rules)
# Find non-paint declarations on focus selectors that can affect
# editor controls. Input: parsed CSS rule arrayref. Output: finding
# strings, including media conditions where present.
sub _focus_layout_findings {
    my ($rules) = @_;
    my %paint = map { $_ => 1 } qw(
      box-shadow outline outline-color outline-offset outline-style outline-width
      border-color color background background-color background-image opacity
    );
    my @findings;
    for my $rule ( @{$rules} ) {
        for my $selector ( @{ $rule->{selectors} } ) {
            next if !_selector_may_affect_editor_focus($selector);
            my $condition = defined $rule->{cond} && $rule->{cond} ne ''
              ? " [$rule->{cond}]" : '';
            for my $declaration ( @{ $rule->{decls} } ) {
                my ( $property, $value ) = @{$declaration};
                next if $paint{$property};
                push @findings, "$selector$condition $property: $value";
            }
        }
    }
    return @findings;
}

# _outline_none_findings($rules, $cover, $exact_ring)
# Find every outline-suppression selector not covered by a verified
# focus ring. Inputs: parsed rules, selector-to-ring cover hash, and
# exact ring selector hash. Output: seat count and uncovered findings.
sub _outline_none_findings {
    my ( $rules, $cover, $exact_ring ) = @_;
    my $seats = 0;
    my @uncovered;
    for my $rule ( @{$rules} ) {
        my $suppressed = grep { _outline_value_suppresses( $_->[0], $_->[1] ) }
          @{ $rule->{decls} || [ map { [ $_, $rule->{decl}{$_} ] } keys %{ $rule->{decl} || {} } ] };
        next unless $suppressed;
        for my $selector ( @{ $rule->{selectors} } ) {
            next if $exact_ring->{$selector};
            $seats++;
            my ($class) = $selector =~ /(\.[\w-]+)\z/;
            if ( !$class || !$cover->{$class} ) {
                push @uncovered, "$selector (unknown outline-none seat)";
            }
            elsif ( !grep {
                !$_->{cond} && ( $_->{decl}{'box-shadow'} // '' ) eq $RING
              } @{ $cover->{$class} } )
            {
                push @uncovered, "$selector (covering focus rule missing or drifted)";
            }
        }
    }
    return ( $seats, \@uncovered );
}

# _outline_value_suppresses($property, $value)
# Reports whether an outline declaration removes a visible focus outline.
# Input: CSS property and value strings. Output: true for a suppression, false otherwise.
sub _outline_value_suppresses {
    my ( $property, $value ) = @_;
    my $zero = qr/\A(?:0(?:\.0+)?|\.0+)(?:[a-z]+|%)?\z/;
    my $normal_property = lc( $property // '' );
    my $normal_value = lc( $value // '' );
    if ( $normal_property eq 'outline' ) {
        return scalar grep { $_ eq 'none' || $_ eq 'hidden' || $_ =~ $zero }
          _outline_top_level_tokens($normal_value);
    }
    return $normal_value =~ /\A(?:none|hidden)\z/
      if $normal_property eq 'outline-style';
    return $normal_value =~ $zero if $normal_property eq 'outline-width';
    return 0;
}

# _media_query_groups($condition)
# Extract @media query lists from a combined nested at-rule condition.
# Input: condition string retained by _rules. Output: arrayref of query-list arrayrefs.
sub _media_query_groups {
    my ($condition) = @_;
    my @groups;
    while ( $condition =~ /(?:\A|\s)(\@media\b.*?)(?=\s\@(?:media|supports|layer)\b|\z)/gsi ) {
        my $prelude = $1;
        $prelude =~ s/\A\@media\b\s*//i;
        my ( @queries, @stack );
        my ( $start, $quote, $escaped ) = ( 0, '', 0 );
        for my $index ( 0 .. length($prelude) - 1 ) {
            my $char = substr $prelude, $index, 1;
            if ($escaped) { $escaped = 0; next }
            if ( $char eq '\\' ) { $escaped = 1; next }
            if ($quote) { $quote = '' if $char eq $quote; next }
            if ( $char eq '"' || $char eq "'" ) { $quote = $char; next }
            if ( $char eq '(' || $char eq '[' ) { push @stack, $char; next }
            if ( $char eq ')' || $char eq ']' ) { pop @stack if @stack; next }
            if ( $char eq ',' && !@stack ) {
                push @queries, _trim( substr $prelude, $start, $index - $start );
                $start = $index + 1;
            }
        }
        push @queries, _trim( substr $prelude, $start );
        push @groups, \@queries;
    }
    return \@groups;
}

# _media_query_and_terms($query)
# Split a media-query conjunction at top-level `and` operators.
# Input: one media query condition string. Output: condition arrayref.
sub _media_query_and_terms {
    my ($query) = @_;
    my @terms;
    my ( $start, $depth, $quote, $escaped ) = ( 0, 0, '', 0 );
    for ( my $index = 0 ; $index < length($query) ; $index++ ) {
        my $char = substr $query, $index, 1;
        if ($escaped) { $escaped = 0; next }
        if ( $char eq '\\' ) { $escaped = 1; next }
        if ($quote) { $quote = '' if $char eq $quote; next }
        if ( $char eq '"' || $char eq "'" ) { $quote = $char; next }
        if ( $char eq '(' || $char eq '[' ) { $depth++; next }
        if ( $char eq ')' || $char eq ']' ) { $depth-- if $depth; next }
        next if $depth || lc( substr $query, $index, 3 ) ne 'and';
        my $before = $index ? substr( $query, $index - 1, 1 ) : ' ';
        my $after  = substr $query, $index + 3, 1;
        next if $before !~ /\s/ || $after !~ /\s/;
        push @terms, _trim( substr $query, $start, $index - $start );
        $start = $index + 3;
        $index += 2;
    }
    push @terms, _trim( substr $query, $start );
    return \@terms;
}

# _negated_media_type_is_always_false_in_forced_colors($query)
# Decide whether a negated all/screen query negates only conditions
# guaranteed true on forced-colour screens. Input: one media query.
# Output: boolean.
sub _negated_media_type_is_always_false_in_forced_colors {
    my ($query) = @_;
    my $conditions = lc _trim( $query // '' );
    return 0 if $conditions !~ s/\Anot\s+(?:all|screen)\b\s*//;
    return 0 if $conditions !~ s/\Aand\s+//;
    my $terms = _media_query_and_terms($conditions);
    return 0 if !@{$terms} || grep { $_ eq '' } @{$terms};
    return !grep { $_ !~ /\A\(\s*forced-colors\s*:\s*active\s*\)\z/ } @{$terms};
}

# _media_query_can_match_forced_colors($query)
# Report whether a media-list alternative can apply on a forced-colour screen.
# Input: one media query string. Output: boolean.
sub _media_query_can_match_forced_colors {
    my ($query) = @_;
    my $normal = lc _trim( $query // '' );
    return 0 if $normal =~ /\A(?:only\s+)?print\b/;
    return 0 if _negated_media_type_is_always_false_in_forced_colors($normal);
    return 0 if $normal =~ /\Anot\s*\(\s*forced-colors\s*:\s*active\s*\)/;
    return 0 if $normal =~ /\(\s*forced-colors\s*:\s*none\s*\)/
      && $normal !~ /\bnot\b/
      && $normal !~ /\bor\b/
      && $normal !~ /\(\s*forced-colors\s*:\s*active\s*\)/;
    return 1;
}

# _media_query_guarantees_forced_color_coverage($query)
# Report whether one media alternative covers every forced-colour screen width.
# Input: one media query string. Output: boolean.
sub _media_query_guarantees_forced_color_coverage {
    my ($query) = @_;
    my $normal = lc _trim( $query // '' );
    return 0 if !_media_query_can_match_forced_colors($normal);
    return 1 if $normal =~ /\A(?:all|screen|only\s+screen|not\s+print)\z/;
    return 1 if $normal =~ /\A(?:all|screen|only\s+screen|not\s+print)\s+and\s+\(\s*forced-colors\s*:\s*active\s*\)\z/;
    return 1 if $normal =~ /\A\(\s*forced-colors\s*:\s*active\s*\)\z/;
    return 0;
}

# _condition_may_match_forced_colors($condition)
# Report whether every @media level has an alternative that can apply in forced colours.
# Input: combined at-rule condition. Output: boolean.
sub _condition_may_match_forced_colors {
    my ($condition) = @_;
    for my $group ( @{ _media_query_groups($condition) } ) {
        return 0 if !grep { _media_query_can_match_forced_colors($_) } @{$group};
    }
    return 1;
}

# _condition_has_forced_colors_active($condition)
# Report whether an @media alternative explicitly enables forced colours.
# Input: combined at-rule condition. Output: boolean.
sub _condition_has_forced_colors_active {
    my ($condition) = @_;
    return scalar grep {
        _media_query_can_match_forced_colors($_)
          && /\(\s*forced-colors\s*:\s*active\s*\)/i
    }
      map { @{$_} } @{ _media_query_groups($condition) };
}

# _condition_viewport_restricted($condition)
# Check that each @media level has no alternative proven to cover forced-colour screens.
# Input: combined at-rule condition. Output: boolean.
sub _condition_viewport_restricted {
    my ($condition) = @_;
    for my $group ( @{ _media_query_groups($condition) } ) {
        my @possible = grep { _media_query_can_match_forced_colors($_) } @{$group};
        next if !@possible;
        return 1 if !grep { _media_query_guarantees_forced_color_coverage($_) } @possible;
    }
    return 0;
}

# _focus_selector_specificity($selector, $required)
# Return the known specificity for an exact focus selector or its editor-block wrapper.
# Inputs: selector and required bare focus selector. Output: 0 if unrelated, otherwise class specificity.
sub _focus_selector_specificity {
    my ( $selector, $required ) = @_;
    return 300 if $selector eq ".editor-block $required";
    return 200 if $selector eq $required;
    return 0;
}

# _selector_without_where_functions($selector)
# Remove complete :where() functions, including nested selector functions,
# from specificity input. Input: one CSS selector. Output: selector text.
sub _selector_without_where_functions {
    my ($selector) = @_;
    my $result = '';
    my ( $quote, $escaped, $brackets ) = ( '', 0, 0 );
    for ( my $index = 0 ; $index < length($selector) ; ) {
        my $char = substr $selector, $index, 1;
        if ($escaped) { $result .= $char; $escaped = 0; $index++; next }
        if ( $char eq '\\' ) { $result .= $char; $escaped = 1; $index++; next }
        if ($quote) { $result .= $char; $quote = '' if $char eq $quote; $index++; next }
        if ( $char eq '"' || $char eq "'" ) { $result .= $char; $quote = $char; $index++; next }
        if ( $char eq '[' ) { $result .= $char; $brackets++; $index++; next }
        if ( $char eq ']' ) { $result .= $char; $brackets-- if $brackets; $index++; next }
        if ( !$brackets && substr( $selector, $index ) =~ /\A:where\s*\(/i ) {
            my $open = index( $selector, '(', $index );
            my ( $depth, $inner_quote, $inner_escape, $inner_brackets ) = ( 0, '', 0, 0 );
            my $end = -1;
            for ( my $cursor = $open ; $cursor < length($selector) ; $cursor++ ) {
                my $inner = substr $selector, $cursor, 1;
                if ($inner_escape) { $inner_escape = 0; next }
                if ( $inner eq '\\' ) { $inner_escape = 1; next }
                if ($inner_quote) { $inner_quote = '' if $inner eq $inner_quote; next }
                if ( $inner eq '"' || $inner eq "'" ) { $inner_quote = $inner; next }
                if ( $inner eq '[' ) { $inner_brackets++; next }
                if ( $inner eq ']' ) { $inner_brackets-- if $inner_brackets; next }
                next if $inner_brackets;
                if ( $inner eq '(' ) { $depth++; next }
                if ( $inner eq ')' ) { $depth--; if ( !$depth ) { $end = $cursor; last } }
            }
            if ( $end >= 0 ) { $index = $end + 1; next }
        }
        $result .= $char;
        $index++;
    }
    return $result;
}

# _focus_suppression_specificity($selector, $required)
# Return a conservative specificity score when a selector can target the
# required focused seat, including rules that omit a focus pseudo-class.
# Inputs: selector and required seat focus selector. Output: score, or zero
# for a proven-disjoint or lower-priority universal target.
sub _focus_suppression_specificity {
    my ( $selector, $required ) = @_;
    my $known = _focus_selector_specificity( $selector, $required );
    return $known if $known;
    return 0 if _disjoint($selector);
    my $target = _target( _unescape($selector) );
    my %seat_tag = (
        '.editor-title-input:focus'   => 'input',
        '.editor-stack:focus-within'  => 'div',
        '.editor-block:focus-within'  => 'div',
    );
    my $seat_tag = $seat_tag{$required};
    my ($element) = $target =~ /\A([a-zA-Z][\w-]*)/;
    return 0 if $seat_tag && $element && lc($element) ne $seat_tag;
    my $specificity_selector = _selector_without_where_functions($selector);
    return 1000000 if $specificity_selector =~ /:(?:is|not|has|nth-[\w-]+)\s*\(/;
    my $specificity = 0;
    $specificity += 10000 while $specificity_selector =~ /#[\w-]+/g;
    $specificity += 100 while $specificity_selector =~ /\.[\w-]+/g;
    $specificity += 100 while $specificity_selector =~ /\[[^\]]+\]/g;
    $specificity += 100 while $specificity_selector =~ /:(?!:)[\w-]+/g;
    $specificity++ while $specificity_selector =~ /(?:\A|[\s>+~])[a-zA-Z][\w-]*/g;
    return $specificity;
}

# _condition_has_unproven_wrapper($condition)
# Detect feature-support and cascade-layer wrappers not modelled by the
# forced-colour fallback proof. Input: retained at-rule condition string.
# Output: boolean.
sub _condition_has_unproven_wrapper {
    my ($condition) = @_;
    return $condition =~ /\@(supports|layer)\b/i ? 1 : 0;
}

# _is_forced_color_fallback($rule, $required)
# Decide whether a parsed rule is an eligible forced-colour fallback.
# Input: one parsed rule and one exact editor focus selector. Output: boolean.
sub _is_forced_color_fallback {
    my ( $rule, $required ) = @_;
    my $condition = $rule->{cond} // '';
    return 0 if _condition_has_unproven_wrapper($condition);
    return 0 if !_condition_has_forced_colors_active($condition);
    return 0 if !_condition_may_match_forced_colors($condition);
    return 0 if !grep { _focus_selector_specificity( $_, $required ) }
      @{ $rule->{selectors} || [] };
    return 0 if !grep { $_->[0] eq 'outline' && $_->[1] eq '2px solid canvastext' }
      @{ $rule->{decls} || [] };
    return 1;
}

# _condition_suppression_can_override($condition)
# Report whether a suppression wrapper can beat an unlayered fallback.
# Input: retained at-rule condition string. Output: boolean.
sub _condition_suppression_can_override {
    my ($condition) = @_;
    return 0 if $condition =~ /\@layer\b/i;
    return 0 if $condition =~ /\@supports\s+not\s*\(\s*display\s*:\s*grid\s*\)/i;
    return _condition_may_match_forced_colors($condition);
}

# _outline_suppression_follows_fallback($rule)
# Find a suppressing outline declaration after the valid CanvasText shorthand in one rule.
# Input: parsed CSS rule. Output: boolean.
sub _outline_suppression_follows_fallback {
    my ($rule) = @_;
    my @declarations = @{ $rule->{decls} || [] };
    for my $index ( 0 .. $#declarations ) {
        my ( $property, $value ) = @{ $declarations[$index] };
        next if $property ne 'outline' || $value ne '2px solid canvastext';
        for my $later ( $index + 1 .. $#declarations ) {
            return 1 if _outline_value_suppresses( @{ $declarations[$later] } );
        }
    }
    return 0;
}

# _forced_color_outline_findings($rules, $required_selector)
# Find invalid, viewport-limited, specificity-overridden, or internally suppressed forced-colour outlines.
# Input: parsed CSS rules and one exact editor focus selector. Output: finding strings.
sub _forced_color_outline_findings {
    my ( $rules, $required ) = @_;
    my @findings;
    my @candidates;
    for my $index ( 0 .. $#{$rules} ) {
        my $rule = $rules->[$index];
        next if !_is_forced_color_fallback( $rule, $required );
        push @candidates, $index;
    }
    if ( @candidates != 1 ) {
        return ( "$required forced-colour fallback count is " . scalar @candidates );
    }
    my $fallback_index = $candidates[0];
    my $fallback = $rules->[$fallback_index];
    if ( !_ring_rule_selectors_supported( $fallback, \%EXACT_RING ) ) {
        push @findings, "$required forced-colour selector list contains an unsupported member";
    }
    if ( _condition_viewport_restricted( $fallback->{cond} // '' ) ) {
        push @findings, "$required forced-colour fallback is viewport-restricted";
    }
    if ( _outline_suppression_follows_fallback($fallback) ) {
        push @findings, "$required forced-colour outline is suppressed inside the fallback";
    }
    my $fallback_specificity = 0;
    for my $selector ( @{ $fallback->{selectors} || [] } ) {
        my $specificity = _focus_selector_specificity( $selector, $required );
        $fallback_specificity = $specificity if $specificity > $fallback_specificity;
    }
    for my $index ( 0 .. $#{$rules} ) {
        next if $index == $fallback_index;
        my $rule = $rules->[$index];
        next if !_condition_suppression_can_override( $rule->{cond} // '' );
        my $is_later = $index > $fallback_index;
        my @declarations = @{ $rule->{decls} || [] };
        my $suppresses = grep {
            $_->[0] =~ /\A(?:outline|outline-style|outline-width)\z/
              && _outline_value_suppresses( $_->[0], $_->[1] )
        } @declarations;
        next if !$suppresses;
        my $finding_count = @findings;
        for my $selector ( @{ $rule->{selectors} || [] } ) {
            my $specificity = _focus_suppression_specificity( $selector, $required );
            next if !$specificity;
            next if $is_later ? $specificity < $fallback_specificity
              : $specificity <= $fallback_specificity;
            push @findings, $is_later
              ? "$required forced-colour outline is overridden by a later suppression"
              : "$required forced-colour outline is overridden by an earlier higher-specificity suppression";
            last;
        }
        last if @findings > $finding_count;
    }
    return @findings;
}

# _inner_forced_indicator_findings($rules)
# Find visible forced-colours indicators left on inner editor seats after the
# whole-block ring is enabled. Input: parsed CSS rules. Output: finding strings.
sub _inner_forced_indicator_findings {
    my ($rules) = @_;
    my @findings;
    for my $rule ( @{$rules} ) {
        next if !_condition_has_forced_colors_active( $rule->{cond} // '' );
        for my $selector ( @{ $rule->{selectors} || [] } ) {
            my $positive_selector = _selector_without_not_pseudos($selector);
            next if $positive_selector !~ /(?:\.editor-stack|\.editor-title-input|\.editor-title-area|\.instruction-block-editor)(?![\w-])[^\s>+~]*:focus(?:-within|-visible)?(?![\w-])/i;
            for my $declaration ( @{ $rule->{decls} || [] } ) {
                my ( $property, $value ) = @{$declaration};
                my $normal_property = lc( $property // '' );
                my $normal_value = lc( $value // '' );
                $normal_value =~ s/\s*!\s*important\s*\z//;
                $normal_value =~ s/\A\s+|\s+\z//g;
                my $visible_shadow = $normal_property eq 'box-shadow' && $normal_value ne 'none';
                my $visible_outline = $normal_property =~ /\Aoutline(?:-[\w-]+)?\z/
                  && !_outline_value_suppresses( $normal_property, $normal_value );
                push @findings, "$selector $property: $value"
                  if $visible_shadow || $visible_outline;
            }
        }
    }
    return @findings;
}

# _selector_without_not_pseudos($selector)
# Remove complete :not() clauses while retaining positive selector states.
# Input: a CSS selector string. Output: selector text without balanced :not() functions.
sub _selector_without_not_pseudos {
    my ($selector) = @_;
    my $positive = '';
    my ( $index, $bracket_depth, $quote ) = ( 0, 0, '' );
    while ( $index < length($selector) ) {
        my $char = substr $selector, $index, 1;
        if ( $char eq '\\' ) {
            my $escaped = substr $selector, $index, 2;
            $positive .= $escaped;
            $index += length $escaped;
            next;
        }
        if ($quote) {
            $positive .= $char;
            $index++;
            $quote = '' if $char eq $quote;
            next;
        }
        if ( $char eq '"' || $char eq "'" ) { $quote = $char; $positive .= $char; $index++; next }
        if ( $char eq '[' ) { $bracket_depth++ }
        elsif ( $char eq ']' && $bracket_depth ) { $bracket_depth-- }
        if ( !$bracket_depth && substr( $selector, $index ) =~ /\A:not\s*\(/i ) {
            my $open = index( $selector, '(', $index );
            my $close = _selector_function_close( $selector, $open );
            return $positive if !defined $close;
            $index = $close + 1;
            next;
        }
        $positive .= $char;
        $index++;
    }
    return $positive;
}

# _selector_function_close($selector, $open)
# Find the closing parenthesis for one CSS selector function.
# Input: selector text and opening-parenthesis index. Output: closing index or undef.
sub _selector_function_close {
    my ( $selector, $open ) = @_;
    my ( $depth, $bracket_depth, $quote, $escaped ) = ( 0, 0, '', 0 );
    for ( my $index = $open ; $index < length($selector) ; $index++ ) {
        my $char = substr $selector, $index, 1;
        if ($escaped) { $escaped = 0; next }
        if ( $char eq '\\' ) { $escaped = 1; next }
        if ($quote) {
            $quote = '' if $char eq $quote;
            next;
        }
        if ( $char eq '"' || $char eq "'" ) { $quote = $char; next }
        if ( $char eq '[' ) { $bracket_depth++; next }
        if ( $char eq ']' && $bracket_depth ) { $bracket_depth--; next }
        next if $bracket_depth;
        if ( $char eq '(' ) { $depth++ }
        elsif ( $char eq ')' ) {
            $depth--;
            return $index if !$depth;
        }
    }
    return;
}

# _title_input_visible_outline_findings($rules)
# Find visible outlines that can target the editor title input and duplicate
# its enclosing block ring. Input: parsed CSS rules. Output: finding strings.
sub _title_input_visible_outline_findings {
    my ($rules) = @_;
    my @findings;
    for my $rule ( @{$rules} ) {
        for my $selector ( @{ $rule->{selectors} || [] } ) {
            next if $selector !~ /\.editor-title-input(?![\w-])/i;
            for my $declaration ( @{ $rule->{decls} || [] } ) {
                my ( $property, $value ) = @{$declaration};
                my $normal_property = lc( $property // '' );
                next if $normal_property !~ /\Aoutline(?:-[\w-]+)?\z/;
                my $normal_value = lc( $value // '' );
                $normal_value =~ s/\s*!\s*important\s*\z//;
                $normal_value =~ s/\A\s+|\s+\z//g;
                next if _outline_value_suppresses( $normal_property, $normal_value );
                push @findings, "$selector $property: $value";
            }
        }
    }
    return @findings;
}

# _outline_top_level_tokens($value)
# Splits an outline shorthand at whitespace outside CSS functions and strings.
# Input: outline declaration value string. Output: lower-case top-level tokens.
sub _outline_top_level_tokens {
    my ($value) = @_;
    my @tokens;
    my ( $start, $depth, $quote, $escaped ) = ( 0, 0, '', 0 );
    for ( my $index = 0 ; $index < length($value); $index++ ) {
        my $char = substr $value, $index, 1;
        if ($escaped) { $escaped = 0; next }
        if ( $char eq '\\' ) { $escaped = 1; next }
        if ($quote) {
            $quote = '' if $char eq $quote;
            next;
        }
        if ( $char eq '"' || $char eq "'" ) { $quote = $char; next }
        if ( $char eq '(' ) { $depth++; next }
        if ( $char eq ')' ) { $depth-- if $depth; next }
        if ( $char =~ /\s/ && !$depth ) {
            my $token = substr $value, $start, $index - $start;
            push @tokens, lc $token if length $token;
            $start = $index + 1;
        }
    }
    my $token = substr $value, $start;
    push @tokens, lc $token if length $token;
    return @tokens;
}

my ( $probe_rules, $probe_unjudged ) = _rules(
    '.probe{content:"left;right";background-image:url("data:image/svg+xml;a;b");box-shadow:0 0 0 2px #2273c2}',
    undef
);
is_deeply( $probe_unjudged, [], 'CSS declaration parser judges quoted and parenthesized semicolons' );
is_deeply(
    $probe_rules->[0]{decls},
    [
        [ content => '"left;right"' ],
        [ 'background-image' => 'url("data:image/svg+xml;a;b")' ],
        [ 'box-shadow' => '0 0 0 2px #2273c2' ],
    ],
    'CSS declaration parser retains all three complete declarations'
);
my ( $escaped_parts, $escaped_error ) = _declaration_parts(
    'custom:escaped\\;semicolon;color:red'
);
is( $escaped_error, '', 'CSS declaration parser accepts an escaped semicolon outside quotes' );
is_deeply( $escaped_parts, [ 'custom:escaped\\;semicolon', 'color:red' ],
    'escaped semicolon stays inside its declaration' );
my ( undef, $trailing_escape_error ) = _declaration_parts('custom:trailing\\');
like( $trailing_escape_error, qr/escape/i, 'CSS declaration parser rejects a trailing backslash' );
my @script_blocks = _script_blocks(
    '<script>first</script><p>ordinary markup</p><script data-role="editor">second</script>'
);
is_deeply( \@script_blocks, [ 'first', 'second' ], 'script extraction isolates each script block' );
ok( _focus_selector_matches( '.editor-stack:focus-within', '.editor-stack:focus-within' ),
    'bare focus selector matches exactly' );
ok( _focus_selector_matches( '.editor-block .editor-stack:focus-within', '.editor-stack:focus-within' ),
    'the proven editor-block ancestor focus selector matches exactly' );
ok( !_focus_selector_matches( '.modal .editor-stack:focus-within', '.editor-stack:focus-within' ),
    'an unrelated scoped ancestor does not satisfy the required focus selector' );
ok( !_focus_selector_matches( '.editor-stack:focus-within.modifier', '.editor-stack:focus-within' ),
    'a selector with an extra state does not satisfy the required focus selector' );

my ( $selector_parts, $selector_error ) = _selector_list_parts(
    '.editor-stack:not(.disabled, .editor-stack:focus-within, .readonly), [data-label="a,b"].editor-title-input:focus'
);
is( $selector_error, '', 'selector-list parser accepts balanced functional and attribute selectors' );
is_deeply(
    $selector_parts,
    [ '.editor-stack:not(.disabled, .editor-stack:focus-within, .readonly)', '[data-label="a,b"].editor-title-input:focus' ],
    'selector-list parser splits only on commas outside brackets and functions'
);
ok(
    !( grep { _focus_selector_matches( $_, '.editor-stack:focus-within' ) } @{$selector_parts} ),
    'an excluded focus argument cannot become a standalone required focus selector'
);
my ( undef, $malformed_selector_error ) = _selector_list_parts(
    'div:not(.disabled, .editor-stack:focus-within'
);
like( $malformed_selector_error, qr/unbalanced/i,
    'selector-list parser reports unbalanced functional selector syntax' );
ok(
    !_ring_rule_selectors_supported(
        { selectors => [ '.editor-stack:focus-within', '.editor-block > > .instruction-block-editor' ] },
        \%EXACT_RING
    ),
    'one invalid member prevents the entire selector list from proving the focus ring'
);
ok(
    _ring_rule_selectors_supported(
        { selectors => [ '.editor-stack:focus-within', '.editor-block .editor-stack:focus-within' ] },
        \%EXACT_RING
    ),
    'the two explicitly supported stack selectors can share a valid ring rule'
);
my ( $excluded_rules, $excluded_unjudged ) = _rules(
    '.editor-stack:not(.disabled, .editor-stack:focus-within, .readonly){box-shadow:0 0 0 2px #2273c2;outline:none}',
    undef
);
is_deeply( $excluded_unjudged, [], 'CSS parser judges a balanced selector with a functional comma' );
ok(
    !( grep { _focus_selector_matches( $_, '.editor-stack:focus-within' ) }
        @{ $excluded_rules->[0]{selectors} } ),
    'CSS parser does not turn an excluded functional argument into a standalone focus rule'
);
my ( $bad_selector_rules, $bad_selector_unjudged ) = _rules(
    'div:not(.disabled, .editor-stack:focus-within{box-shadow:0 0 0 2px #2273c2}', undef
);
is_deeply( $bad_selector_rules, [], 'CSS parser does not retain a rule with malformed selector syntax' );
like( $bad_selector_unjudged->[0], qr/unbalanced selector syntax/,
    'CSS parser names the malformed selector syntax' );

my ( $nested_forced_rules, $nested_forced_unjudged ) = _rules(
    '@media (max-width: 900px) {@media (forced-colors: active) {'
      . '.editor-stack:focus-within { outline: 2px solid CanvasText; outline-offset: 2px; }}}',
    undef,
);
is_deeply( $nested_forced_unjudged, [],
    'CSS parser judges nested viewport and forced-colour media rules' );
is( $nested_forced_rules->[0]{cond},
    '@media (max-width: 900px) @media (forced-colors: active)',
    'CSS parser retains the parent viewport condition on nested forced-colour rules' );
is_deeply(
    [ _forced_color_outline_findings( $nested_forced_rules, '.editor-stack:focus-within' ) ],
    ['.editor-stack:focus-within forced-colour fallback is viewport-restricted'],
    'forced-colour census rejects a fallback limited to one viewport width'
);
my ( $overridden_forced_rules, $overridden_forced_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-stack:focus-within {'
      . 'outline: 2px solid CanvasText; outline-offset: 2px; }}'
      . '.editor-stack:focus-within { outline: none; }',
    undef,
);
is_deeply( $overridden_forced_unjudged, [],
    'CSS parser judges a later focus outline override' );
is_deeply(
    [ _forced_color_outline_findings( $overridden_forced_rules, '.editor-stack:focus-within' ) ],
    ['.editor-stack:focus-within forced-colour outline is overridden by a later suppression'],
    'forced-colour census rejects a later declaration that hides the fallback'
);
my ( $invalid_forced_rules, $invalid_forced_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-stack:focus-within, '
      . '.editor-stack:focus-within.extra { outline: 2px solid CanvasText; }}',
    undef,
);
is_deeply( $invalid_forced_unjudged, [],
    'CSS parser judges a forced-colour selector list with a malformed companion' );
like(
    join( '\n', _forced_color_outline_findings( $invalid_forced_rules, '.editor-stack:focus-within' ) ),
    qr/forced-colour selector list contains an unsupported member/,
    'forced-colour census rejects a fallback rule with an unsupported selector member'
);

my ( $right_width_rules, $right_width_unjudged ) = _rules(
    '@media (forced-colors: active) and (900px <= width) {'
      . '.editor-stack:focus-within { outline: 2px solid CanvasText; }}', undef,
);
is_deeply( $right_width_unjudged, [], 'CSS parser judges a right-hand viewport range condition' );
like(
    join( '\\n', _forced_color_outline_findings( $right_width_rules, '.editor-stack:focus-within' ) ),
    qr/viewport-restricted/,
    'forced-colour census rejects a width range with width on the right'
);

my ( $equal_width_rules, $equal_width_unjudged ) = _rules(
    '@media (forced-colors: active) and (width = 900px) {'
      . '.editor-stack:focus-within { outline: 2px solid CanvasText; }}', undef,
);
is_deeply( $equal_width_unjudged, [], 'CSS parser judges an equality viewport condition' );
like(
    join( '\\n', _forced_color_outline_findings( $equal_width_rules, '.editor-stack:focus-within' ) ),
    qr/viewport-restricted/,
    'forced-colour census rejects a fallback limited by width equality'
);

my ( $broad_media_alternative_rules, $broad_media_alternative_unjudged ) = _rules(
    '@media (max-width: 900px), (forced-colors: active) {'
      . '.editor-stack:focus-within { outline: 2px solid CanvasText; }}', undef,
);
is_deeply( $broad_media_alternative_unjudged, [],
    'CSS parser judges a forced-colour media list with an unrestricted alternative' );
is_deeply(
    [ _forced_color_outline_findings( $broad_media_alternative_rules, '.editor-stack:focus-within' ) ],
    [],
    'forced-colour census accepts a fallback with a viewport-wide media alternative'
);

my ( $print_media_alternative_rules, $print_media_alternative_unjudged ) = _rules(
    '@media print, (forced-colors: active) and (min-width: 900px) {'
      . '.editor-stack:focus-within { outline: 2px solid CanvasText; }}', undef,
);
is_deeply( $print_media_alternative_unjudged, [], 'CSS parser judges print and forced-colour alternatives' );
like(
    join( '\\n', _forced_color_outline_findings( $print_media_alternative_rules, '.editor-stack:focus-within' ) ),
    qr/viewport-restricted/,
    'print does not make a viewport-limited forced-colour fallback appear unrestricted'
);

my ( $negated_forced_rules, $negated_forced_unjudged ) = _rules(
    '@media not all and (forced-colors: active) {'
      . '.editor-stack:focus-within { outline: 2px solid CanvasText; }}', undef,
);
is_deeply( $negated_forced_unjudged, [], 'CSS parser judges a negated forced-colour query' );
is_deeply(
    [ _forced_color_outline_findings( $negated_forced_rules, '.editor-stack:focus-within' ) ],
    ['.editor-stack:focus-within forced-colour fallback count is 0'],
    'a negated active query is not accepted as the forced-colour fallback'
);

my ( $not_print_forced_rules, $not_print_forced_unjudged ) = _rules(
    '@media not print and (forced-colors: active) {'
      . '.editor-stack:focus-within { outline: 2px solid CanvasText; }}', undef,
);
is_deeply( $not_print_forced_unjudged, [], 'CSS parser judges a screen-capable not-print query' );
is_deeply(
    [ _forced_color_outline_findings( $not_print_forced_rules, '.editor-stack:focus-within' ) ],
    [],
    'not-print keeps a valid screen forced-colour fallback eligible'
);

my ( $supports_width_rules, $supports_width_unjudged ) = _rules(
    '@supports (width: 1px) {@media (forced-colors: active) {'
      . '.editor-stack:focus-within { outline: 2px solid CanvasText; }}}', undef,
);
is_deeply( $supports_width_unjudged, [], 'CSS parser judges a width feature inside @supports' );
is_deeply(
    [ _forced_color_outline_findings( $supports_width_rules, '.editor-stack:focus-within' ) ],
    ['.editor-stack:focus-within forced-colour fallback count is 0'],
    'forced-colour census refuses a fallback gated by an unproven @supports condition'
);

my ( $negative_supports_rules, $negative_supports_unjudged ) = _rules(
    '@supports not (display: grid) {@media (forced-colors: active) {'
      . '.editor-stack:focus-within { outline: 2px solid CanvasText; }}}', undef,
);
is_deeply( $negative_supports_unjudged, [], 'CSS parser judges a negative support condition' );
is_deeply(
    [ _forced_color_outline_findings( $negative_supports_rules, '.editor-stack:focus-within' ) ],
    ['.editor-stack:focus-within forced-colour fallback count is 0'],
    'forced-colour census refuses a fallback disabled by @supports'
);

my ( $layered_fallback_rules, $layered_fallback_unjudged ) = _rules(
    '@layer accessibility {@media (forced-colors: active) {'
      . '.editor-stack:focus-within { outline: 2px solid CanvasText; }}}', undef,
);
is_deeply( $layered_fallback_unjudged, [], 'CSS parser judges a layered forced-colour fallback' );
is_deeply(
    [ _forced_color_outline_findings( $layered_fallback_rules, '.editor-stack:focus-within' ) ],
    ['.editor-stack:focus-within forced-colour fallback count is 0'],
    'forced-colour census refuses a fallback whose layer may lose to unlayered rules'
);

my ( $layered_suppression_rules, $layered_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-title-input:focus {'
      . 'outline: 2px solid CanvasText; outline-offset: 2px; }}'
      . '@layer legacy {.editor-title-input:focus { outline: none; }}', undef,
);
is_deeply( $layered_suppression_unjudged, [], 'CSS parser judges a layered outline suppression' );
is_deeply(
    [ _forced_color_outline_findings( $layered_suppression_rules, '.editor-title-input:focus' ) ],
    [],
    'a normal layered suppression cannot override the unlayered focus fallback'
);

my ( $unsupported_support_suppression_rules, $unsupported_support_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-title-input:focus {'
      . 'outline: 2px solid CanvasText; outline-offset: 2px; }}'
      . '@supports not (display: grid) {.editor-title-input:focus { outline: none; }}', undef,
);
is_deeply( $unsupported_support_suppression_unjudged, [],
    'CSS parser judges a suppression disabled when the editor grid is supported' );
is_deeply(
    [ _forced_color_outline_findings( $unsupported_support_suppression_rules, '.editor-title-input:focus' ) ],
    [],
    'the forced-colour census ignores a suppression in the unsupported no-grid branch'
);

my ( $earlier_specific_suppression_rules, $earlier_specific_suppression_unjudged ) = _rules(
    '.editor-block .editor-title-input:focus { outline: none; }'
      . '@media (forced-colors: active) {.editor-title-input:focus {'
      . 'outline: 2px solid CanvasText; outline-offset: 2px; }}', undef,
);
is_deeply( $earlier_specific_suppression_unjudged, [],
    'CSS parser judges an earlier more-specific outline suppression' );
like(
    join( '\\n', _forced_color_outline_findings( $earlier_specific_suppression_rules, '.editor-title-input:focus' ) ),
    qr/outline is overridden/,
    'forced-colour census rejects an earlier suppression with higher specificity'
);

my ( $nonfocus_title_suppression_rules, $nonfocus_title_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-title-input:focus {'
      . 'outline: 2px solid CanvasText; outline-offset: 2px; }}'
      . '.editor-block .editor-title-input { outline: none; }', undef,
);
is_deeply( $nonfocus_title_suppression_unjudged, [],
    'CSS parser judges a non-focus title-input suppression' );
like(
    join( '\\n', _forced_color_outline_findings( $nonfocus_title_suppression_rules, '.editor-title-input:focus' ) ),
    qr/overridden by a later suppression/,
    'a later non-focus selector cannot suppress the title forced-colour outline'
);

my ( $element_qualified_earlier_suppression_rules, $element_qualified_earlier_suppression_unjudged ) = _rules(
    'div.editor-block input.editor-title-input { outline: none; }'
      . '@media (forced-colors: active) {.editor-title-input:focus {'
      . 'outline: 2px solid CanvasText; outline-offset: 2px; }}', undef,
);
is_deeply( $element_qualified_earlier_suppression_unjudged, [],
    'CSS parser judges an element-qualified earlier title suppression' );
like(
    join( '\\n', _forced_color_outline_findings( $element_qualified_earlier_suppression_rules, '.editor-title-input:focus' ) ),
    qr/overridden by an earlier higher-specificity suppression/,
    'element selectors contribute specificity to an earlier title outline reset'
);

my ( $where_suppression_rules, $where_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-title-input:focus {'
      . 'outline: 2px solid CanvasText; outline-offset: 2px; }}'
      . ':where(.editor-title-input) { outline: none; }', undef,
);
is_deeply( $where_suppression_unjudged, [], 'CSS parser judges a :where() title suppression' );
is_deeply(
    [ _forced_color_outline_findings( $where_suppression_rules, '.editor-title-input:focus' ) ],
    [],
    ':where() adds no specificity and cannot override the focused title fallback'
);

my ( $nested_where_suppression_rules, $nested_where_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-title-input:focus {'
      . 'outline: 2px solid CanvasText; outline-offset: 2px; }}'
      . ':where(.editor-block:not([hidden])) .editor-title-input { outline: none; }', undef,
);
is_deeply( $nested_where_suppression_unjudged, [],
    'CSS parser judges nested selector functions inside :where()' );
is_deeply(
    [ _forced_color_outline_findings( $nested_where_suppression_rules, '.editor-title-input:focus' ) ],
    [],
    'nested selector functions inside :where() add no override specificity'
);

my ( $nested_support_suppression_rules, $nested_support_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {'
      . '.editor-title-input:focus { outline: 2px solid CanvasText; outline-offset: 2px; }'
      . '@supports not (display: grid) {.editor-title-input:focus { outline: none; }}}', undef,
);
is_deeply( $nested_support_suppression_unjudged, [],
    'CSS parser judges a nested unsupported-feature suppression' );
is(
    scalar(
        grep { _is_forced_color_fallback( $_, '.editor-title-input:focus' ) }
          @{$nested_support_suppression_rules}
    ),
    1,
    'the served fallback count excludes an inapplicable no-grid support branch'
);
is_deeply(
    [ _forced_color_outline_findings( $nested_support_suppression_rules, '.editor-title-input:focus' ) ],
    [],
    'a nested no-grid support branch cannot override the grid-based editor fallback'
);

my ( $lower_specific_later_rules, $lower_specific_later_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-stack:focus-within, '
      . '.editor-block .editor-stack:focus-within {'
      . 'outline: 2px solid CanvasText; outline-offset: 2px; }}'
      . '.editor-stack:focus-within { outline: none; }', undef,
);
is_deeply( $lower_specific_later_unjudged, [],
    'CSS parser judges a later lower-specificity outline suppression' );
is_deeply(
    [ _forced_color_outline_findings( $lower_specific_later_rules, '.editor-stack:focus-within' ) ],
    [],
    'forced-colour census does not treat a lower-specificity later rule as an override'
);

my ( $fallback_longhand_rules, $fallback_longhand_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-stack:focus-within {'
      . 'outline: 2px solid CanvasText; outline-width: 0; }}', undef,
);
is_deeply( $fallback_longhand_unjudged, [],
    'CSS parser judges an outline longhand following the forced-colour shorthand' );
like(
    join( '\\n', _forced_color_outline_findings( $fallback_longhand_rules, '.editor-stack:focus-within' ) ),
    qr/outline is suppressed inside the fallback/,
    'forced-colour census rejects a suppressing longhand inside the fallback rule'
);

my ( $media_list_suppression_rules, $media_list_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-stack:focus-within {'
      . 'outline: 2px solid CanvasText; }}'
      . '@media (forced-colors: active), (forced-colors: none) {'
      . '.editor-stack:focus-within { outline: none; }}', undef,
);
is_deeply( $media_list_suppression_unjudged, [],
    'CSS parser judges a forced-colour media list suppression' );
like(
    join( '\\n', _forced_color_outline_findings( $media_list_suppression_rules, '.editor-stack:focus-within' ) ),
    qr/outline is overridden/,
    'forced-colour census does not exempt a media list that also applies in forced colours'
);

my ( $none_suppression_rules, $none_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-stack:focus-within {'
      . 'outline: 2px solid CanvasText; }}'
      . '@media (forced-colors: none) {.editor-stack:focus-within { outline: none; }}', undef,
);
is_deeply( $none_suppression_unjudged, [],
    'CSS parser judges a suppression limited to forced-colours none' );
is_deeply(
    [ _forced_color_outline_findings( $none_suppression_rules, '.editor-stack:focus-within' ) ],
    [],
    'forced-colour census ignores a suppression that cannot apply in forced colours'
);

my ( $nested_negated_none_suppression_rules, $nested_negated_none_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-stack:focus-within {'
      . 'outline: 2px solid CanvasText; }}'
      . '@media screen and (not (forced-colors: none)) {'
      . '.editor-stack:focus-within { outline: none; }}', undef,
);
is_deeply( $nested_negated_none_suppression_unjudged, [],
    'CSS parser judges a nested negated forced-colours-none suppression' );
like(
    join( '\n', _forced_color_outline_findings( $nested_negated_none_suppression_rules, '.editor-stack:focus-within' ) ),
    qr/overridden by a later suppression/,
    'a nested negated none condition keeps its suppression in the forced-colour census'
);

my ( $compound_negated_none_suppression_rules, $compound_negated_none_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-stack:focus-within {'
      . 'outline: 2px solid CanvasText; }}'
      . '@media screen and (not ((min-width: 600px) and (forced-colors: none))) {'
      . '.editor-stack:focus-within { outline: none; }}', undef,
);
is_deeply( $compound_negated_none_suppression_unjudged, [],
    'CSS parser judges a compound negated forced-colours-none suppression' );
like(
    join( '\n', _forced_color_outline_findings( $compound_negated_none_suppression_rules, '.editor-stack:focus-within' ) ),
    qr/overridden by a later suppression/,
    'a compound negated none term keeps its suppression in the forced-colour census'
);

my ( $negated_none_suppression_rules, $negated_none_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-stack:focus-within {'
      . 'outline: 2px solid CanvasText; }}'
      . '@media not screen and (forced-colors: none) and (min-width: 900px) {'
      . '.editor-stack:focus-within { outline: none; }}', undef,
);
is_deeply( $negated_none_suppression_unjudged, [],
    'CSS parser judges a negated forced-colours-none suppression' );
like(
    join( '\n', _forced_color_outline_findings( $negated_none_suppression_rules, '.editor-stack:focus-within' ) ),
    qr/overridden by a later suppression/,
    'negating forced-colours none keeps a suppression in the forced-colour census'
);

my ( $mixed_none_suppression_rules, $mixed_none_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-stack:focus-within {'
      . 'outline: 2px solid CanvasText; }}'
      . '@media ((forced-colors: none) or (forced-colors: active)) {'
      . '.editor-stack:focus-within { outline: none; }}', undef,
);
is_deeply( $mixed_none_suppression_unjudged, [], 'CSS parser judges a mixed forced-colour condition' );
like(
    join( '\\n', _forced_color_outline_findings( $mixed_none_suppression_rules, '.editor-stack:focus-within' ) ),
    qr/overridden by a later suppression/,
    'a mixed condition mentioning forced-colours none is not wholly exempted'
);

my ( $negated_screen_suppression_rules, $negated_screen_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-stack:focus-within {'
      . 'outline: 2px solid CanvasText; }}'
      . '@media not screen and (min-width: 900px) {'
      . '.editor-stack:focus-within { outline: none; }}', undef,
);
is_deeply( $negated_screen_suppression_unjudged, [], 'CSS parser judges a negated-screen width suppression' );
like(
    join( '\\n', _forced_color_outline_findings( $negated_screen_suppression_rules, '.editor-stack:focus-within' ) ),
    qr/overridden by a later suppression/,
    'a negated screen query can suppress the fallback at narrower widths'
);

my ( $compound_negated_screen_suppression_rules, $compound_negated_screen_suppression_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-stack:focus-within {'
      . 'outline: 2px solid CanvasText; }}'
      . '@media not screen and (forced-colors: active) and (min-width: 900px) {'
      . '.editor-stack:focus-within { outline: none; }}', undef,
);
is_deeply( $compound_negated_screen_suppression_unjudged, [],
    'CSS parser judges a compound negated-screen forced-colour suppression' );
like(
    join( '\n', _forced_color_outline_findings( $compound_negated_screen_suppression_rules, '.editor-stack:focus-within' ) ),
    qr/overridden by a later suppression/,
    'a compound negated-screen query cannot hide a narrow forced-colour suppression'
);

my ( $possible_not_coverage_rules, $possible_not_coverage_unjudged ) = _rules(
    '@media ((forced-colors: none) or (prefers-color-scheme: dark)), '
      . '(forced-colors: active) and (min-width: 900px) {'
      . '.editor-stack:focus-within { outline: 2px solid CanvasText; }}', undef,
);
is_deeply( $possible_not_coverage_unjudged, [], 'CSS parser judges possible forced-colour alternatives' );
like(
    join( '\\n', _forced_color_outline_findings( $possible_not_coverage_rules, '.editor-stack:focus-within' ) ),
    qr/viewport-restricted/,
    'a possible dark-scheme match does not prove viewport-wide forced-colour coverage'
);

my ( $later_override_rules, $later_override_unjudged ) = _rules(
    '@media (forced-colors: active) {.editor-block .editor-stack:focus-within {'
      . 'outline: 2px solid CanvasText; outline-width: 0; }}'
      . '@media (forced-colors: active) {.editor-stack:focus-within { outline: none; }}'
      . '@media (forced-colors: active) {.editor-block .editor-stack:focus-within { outline: none; }}', undef,
);
is_deeply( $later_override_unjudged, [], 'CSS parser judges sequential suppressions after an internal fallback finding' );
is_deeply(
    [ _forced_color_outline_findings( $later_override_rules, '.editor-stack:focus-within' ) ],
    [
        '.editor-stack:focus-within forced-colour outline is suppressed inside the fallback',
        '.editor-stack:focus-within forced-colour outline is overridden by a later suppression',
    ],
    'an existing fallback finding does not hide a later higher-specificity override'
);
my @inner_forced_indicator_fixture = (
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-stack:focus-within'],
        decls     => [ [ outline => '2px solid CanvasText' ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-block .editor-title-input:focus'],
        decls     => [ [ 'box-shadow' => $RING ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['div.editor-stack:focus-within > textarea'],
        decls     => [ [ 'Box-Shadow' => $RING ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-title-area:focus-within'],
        decls     => [ [ outline => '2px solid CanvasText' ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.instruction-block-editor:focus-visible'],
        decls     => [ [ outline => '1px solid CanvasText' ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-stack:focus-within'],
        decls     => [ [ 'Box-Shadow' => 'NONE !important' ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-title-input:focus'],
        decls     => [ [ 'OUTLINE' => 'none !important' ] ],
    },
    {
        cond      => '@media (forced-colors: none)',
        selectors => ['.editor-stack:focus-within'],
        decls     => [ [ outline => '2px solid CanvasText' ] ],
    },
    {
        cond      => '',
        selectors => ['.editor-title-area:focus-within'],
        decls     => [ [ 'box-shadow' => $RING ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-stack-foo:focus-within'],
        decls     => [ [ outline => '2px solid CanvasText' ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-stack .button:focus'],
        decls     => [ [ outline => '2px solid CanvasText' ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-title-area:hover:not(:focus-within)'],
        decls     => [ [ outline => '2px solid CanvasText' ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-stack:focus-within:not(:focus-visible)'],
        decls     => [ [ outline => '2px solid CanvasText' ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-stack:not(:is(:focus-visible))'],
        decls     => [ [ outline => '2px solid CanvasText' ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-stack:focus-within:not(:is(:focus-visible))'],
        decls     => [ [ outline => '2px solid CanvasText' ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-stack:not(:is(.alternate):focus-visible)'],
        decls     => [ [ outline => '2px solid CanvasText' ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-stack:focus-within:not(:is(.alternate):focus-visible)'],
        decls     => [ [ outline => '2px solid CanvasText' ] ],
    },
);
is_deeply(
    [ _inner_forced_indicator_findings( \@inner_forced_indicator_fixture ) ],
    [
        '.editor-stack:focus-within outline: 2px solid CanvasText',
        '.editor-block .editor-title-input:focus box-shadow: 0 0 0 2px #2273c2',
        'div.editor-stack:focus-within > textarea Box-Shadow: 0 0 0 2px #2273c2',
        '.editor-title-area:focus-within outline: 2px solid CanvasText',
        '.instruction-block-editor:focus-visible outline: 1px solid CanvasText',
        '.editor-stack:focus-within:not(:focus-visible) outline: 2px solid CanvasText',
        '.editor-stack:focus-within:not(:is(:focus-visible)) outline: 2px solid CanvasText',
        '.editor-stack:focus-within:not(:is(.alternate):focus-visible) outline: 2px solid CanvasText',
    ],
    'forced-colours census finds broad inner selectors and ignores hidden and inapplicable indicators'
);
my @title_outline_fixture = (
    {
        cond      => '',
        selectors => ['.editor-title-input'],
        decls     => [ [ outline => 'none' ] ],
    },
    {
        cond      => '@media (forced-colors: active)',
        selectors => ['.editor-block:focus-within'],
        decls     => [ [ outline => '2px solid CanvasText' ] ],
    },
    {
        cond      => '',
        selectors => ['.editor-block .editor-title-input:focus'],
        decls     => [ [ outline => 'auto' ] ],
    },
    {
        cond      => '',
        selectors => ['input.other-control:focus'],
        decls     => [ [ outline => '2px solid #2273c2' ] ],
    },
    {
        cond      => '',
        selectors => ['[class*="editor-title-input"]:focus'],
        decls     => [ [ outline => '2px solid #2273c2' ] ],
    },
);
is_deeply(
    [ _title_input_visible_outline_findings( \@title_outline_fixture ) ],
    ['.editor-block .editor-title-input:focus outline: auto'],
    'title native-outline census catches visible input overrides and ignores the wrapper ring'
);

my @layout_findings = _focus_layout_findings(
    [
        { selectors => ['input.editor-title-input:focus'], decls => [ [ padding => '24px' ] ], cond => '' },
        { selectors => ['.editor-stack textarea:focus'], decls => [ [ 'min-height' => '24px' ] ], cond => '@media (min-width: 1px)' },
        { selectors => ['.editor-stack:focus-within'], decls => [ [ 'box-shadow' => $RING ], [ outline => 'none' ] ], cond => '' },
    ]
);
is_deeply(
    \@layout_findings,
    [ 'input.editor-title-input:focus padding: 24px', '.editor-stack textarea:focus [@media (min-width: 1px)] min-height: 24px' ],
    'layout census checks every focus selector that can affect editor controls, including media rules'
);
my @container_layout = _focus_layout_findings(
    [ { selectors => ['#instruction-form:focus-within'], decls => [ [ padding => '24px' ] ], cond => '' } ]
);
is_deeply( \@container_layout, [ '#instruction-form:focus-within padding: 24px' ],
    'layout census includes enclosing editor form focus selectors' );
my @editor_container_layout = _focus_layout_findings(
    [
        { selectors => ['div.editor-block:focus-within'], decls => [ [ padding => '24px' ] ], cond => '' },
        { selectors => ['div#instruction-blocks:focus-within'], decls => [ [ gap => '24px' ] ], cond => '' },
        { selectors => ['div.editor-blocks:focus-within'], decls => [ [ gap => '24px' ] ], cond => '' },
        { selectors => ['div.editor-workspace:focus-within'], decls => [ [ margin => '24px' ] ], cond => '' },
    ]
);
is_deeply(
    \@editor_container_layout,
    [
        'div.editor-block:focus-within padding: 24px',
        'div#instruction-blocks:focus-within gap: 24px',
        'div.editor-blocks:focus-within gap: 24px',
        'div.editor-workspace:focus-within margin: 24px',
    ],
    'layout census recognises element-qualified editor containers'
);
my @page_layout = _focus_layout_findings(
    [
        { selectors => ['html:focus-within'], decls => [ [ padding => '2px' ] ], cond => '' },
        { selectors => ['body:focus-within'], decls => [ [ 'min-height' => '100vh' ] ], cond => '' },
        { selectors => ['main:focus-within'], decls => [ [ margin => '2px' ] ], cond => '' },
    ]
);
is_deeply(
    \@page_layout,
    [
        'html:focus-within padding: 2px',
        'body:focus-within min-height: 100vh',
        'main:focus-within margin: 2px',
    ],
    'layout census includes enclosing page elements that can move the editor'
);
my ( $focus_outline_seats, $focus_outline_uncovered ) = _outline_none_findings(
    [
        { selectors => ['.chrome-button:focus'], decl => { outline => 'none' } },
        { selectors => ['.future-control:focus-visible'], decl => { outline => 'none' } },
        { selectors => ['.future-button:focus'], decl => { outline => 'solid 0' } },
        { selectors => ['.future-link:focus'], decl => { outline => '1px none' } },
    ],
    {},
    { '.editor-stack:focus-within' => 1 },
);
is( $focus_outline_seats, 4,
    'outline census counts focus controls outside the exact ring selectors' );
is_deeply(
    $focus_outline_uncovered,
    [
        '.chrome-button:focus (unknown outline-none seat)',
        '.future-control:focus-visible (unknown outline-none seat)',
        '.future-button:focus (unknown outline-none seat)',
        '.future-link:focus (unknown outline-none seat)',
    ],
    'outline census rejects other controls that suppress their focus outline'
);
my ( $normalised_outline_seats, $normalised_outline_uncovered ) = _outline_none_findings(
    [
        { selectors => ['.hidden-outline:focus'], decl => { outline => 'hidden' } },
        { selectors => ['.upper-none:focus'], decl => { outline => 'NONE' } },
        { selectors => ['.decimal-zero:focus'], decl => { 'outline-width' => '0.0px' } },
        { selectors => ['.leading-zero-less:focus'], decl => { 'outline-width' => '.0px' } },
        { selectors => ['.rgb-outline:focus'], decl => { outline => '1px solid rgb(0 0 0)' } },
    ],
    {},
    {},
);
is( $normalised_outline_seats, 4,
    'outline census recognises hidden, uppercase none, and both decimal zero width forms only' );
is_deeply(
    $normalised_outline_uncovered,
    [
        '.hidden-outline:focus (unknown outline-none seat)',
        '.upper-none:focus (unknown outline-none seat)',
        '.decimal-zero:focus (unknown outline-none seat)',
        '.leading-zero-less:focus (unknown outline-none seat)',
    ],
    'outline census does not treat RGB colour channels as zero widths'
);

# CSS escapes decoded, so .\65 ditor-stack and .editor\-stack
# judge as what the browser sees.
sub _unescape {
    my $s = shift;
    $s =~ s/\\([0-9a-fA-F]{1,6})[ \t\n\f]?/chr hex $1/ge;
    $s =~ s/\\(.)/$1/gs;
    return $s;
}

# Last compound of a selector, combinators counted only outside
# parentheses, brackets and quotes.
sub _target {
    my $s = shift;
    my ( $depth, $quote, $cut ) = ( 0, '', 0 );
    for my $i ( 0 .. length($s) - 1 ) {
        my $ch = substr $s, $i, 1;
        if    ($quote)              { $quote = '' if $ch eq $quote }
        elsif ( $ch =~ /["']/ )     { $quote = $ch }
        elsif ( $ch =~ /[(\[]/ )    { $depth++ }
        elsif ( $ch =~ /[)\]]/ )    { $depth-- if $depth }
        elsif ( !$depth && $ch =~ /[\s>+~]/ ) { $cut = $i + 1 }
    }
    return substr $s, $cut;
}

# Proven disjoint from a div.editor-block, div.editor-stack and
# input.editor-title-input, sole classes, no ids. Anything not
# proven here may match a seat.
sub _disjoint {
    my $target = _target( _unescape(shift) );
    my $outside = $target;
    1 while $outside =~ s/\([^()]*\)//g;
    $outside =~ s/\[[^\]]*\]//g;    # attributes prove nothing here
    return 1 if $outside =~ /::/;    # a pseudo-element, outside attrs/parens, is not the seat
    return 1 if $outside =~ /#[\w-]/;
    return 1 if grep { $_ ne 'editor-block' && $_ ne 'editor-stack' && $_ ne 'editor-title-input' }
      $outside =~ /\.([\w-]+)/g;
    my ($element) = $outside =~ /\A([a-zA-Z][\w-]*)/;
    return 1 if $element && lc $element ne 'div' && lc $element ne 'input';
    return 0;
}

# Proven disjoint from the seats' containers: html, body, main,
# form#instruction-form, .editor-workspace,
# .editor-blocks#instruction-blocks and .editor-block (divs).
# A pseudo-element, a class other than the container classes
# (the seat's own included), an id other than the two container
# ids, or an element outside html/body/main/form/div proves it.
# Everything else - universal, attribute, wrapper spellings -
# may match a container.
sub _container_disjoint {
    my $target = _target( _unescape(shift) );
    my $outside = $target;
    1 while $outside =~ s/\([^()]*\)//g;
    $outside =~ s/\[[^\]]*\]//g;
    return 1 if $outside =~ /::/;
    return 1 if grep { $_ ne 'instruction-form' && $_ ne 'instruction-blocks' }
      $outside =~ /#([\w-]+)/g;
    return 1 if grep { $_ !~ /\Aeditor-(?:workspace|blocks|block)\z/ }
      $outside =~ /\.([\w-]+)/g;
    my ($element) = $outside =~ /\A([a-zA-Z][\w-]*)/;
    return 1 if $element && lc $element !~ /\A(?:html|body|main|form|div)\z/;
    return 0;
}

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
my $cwd = getcwd();
chdir $home or die "Unable to chdir to $home: $!";
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store = Developer::Dashboard::PageStore->new( paths => $paths );
my $app   = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
    pages    => $store,
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ) );
my $get = sub {
    my ($path) = @_;
    my $res  = $app->handle( path => $path, remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
    my $html = $res->[2];
    if ( ref $html eq 'HASH' && ref $html->{stream} eq 'CODE' ) {
        my $out = '';
        $html->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $html = $out;
    }
    return ( $res->[0], $html // '' );
};
$store->save_page( Developer::Dashboard::PageDocument->new(
    id => 'focuspage', title => 'Focus Page', description => 'A note',
    layout => { body => '<p>body</p>' }, state => {}, meta => { codes => [] },
) );

for my $view ( [ 'fresh editor', '/' ], [ 'existing editor', '/app/focuspage/edit' ] ) {
    my ( $name, $path ) = @$view;
    my ( $status, $html ) = $get->($path);
    is( $status, 200, "$name: serves" );

    my @styles = $html =~ m{<style[^>]*>(.*?)</style>}gs;
    ok( @styles, "$name premise: a stylesheet is served" );
    my $css = join "\n", @styles;
    $css =~ s{/\*.*?\*/}{}gs;
    my ( $rules, $unjudged ) = _rules($css);
    is_deeply( $unjudged, [], "$name: served CSS holds nothing the parser cannot judge" )
      or diag join "\n", @$unjudged;
    ok( @$rules > 40, "$name premise: the editor stylesheet parsed whole (" . scalar(@$rules) . ' rules)' );
    my $declaration_count = 0;
    $declaration_count += scalar @{ $_->{decls} } for @$rules;
    ok( $declaration_count >= 100,
        "$name premise: parser retained at least 100 declarations ($declaration_count)" );

    # Premises: the script really mints every seat, and both
    # textareas go inside a stack while the title input does not.
    like( $html, qr/stack\.className = 'editor-stack'/, "$name premise: script mints the stack" );
    ok( $html =~ /createElement\('div'\);\s*stack\.className = 'editor-stack';/
          && $html =~ /createElement\('input'\);\s*input\.className = 'editor-title-input';/
          && $html !~ /\b(?:stack|input)\.id\s*=/,
        "$name premise: seats are div.editor-stack and input.editor-title-input, sole classes, no id" );
    like( $html, qr/wrapper\.className = 'editor-block'/,
        "$name premise: both seats live in the .editor-block wrapper" );
    like( $html, qr/stack\.appendChild\(area\)/,  "$name premise: title area lives in a stack" );
    like( $html, qr/stack\.appendChild\(editor\)/, "$name premise: instruction editor lives in a stack" );
    like( $html, qr/input\.className = 'editor-title-input';.*?wrapper\.appendChild\(input\)/s,
        "$name premise: single-line title input sits in the wrapper, outside any stack" );

    my $find = sub {
        my ($want) = @_;
        # Bare, or the one proven ancestor. Any other ancestor
        # may match nothing in the editor and counts for nothing.
        # A ring rule must carry the accent shadow; an
        # outline-suppression-only title rule is not a ring.
        return grep {
            my $r = $_;
            _ring_rule_selectors_supported( $r, \%EXACT_RING )
              && ( grep { $_->[0] eq 'box-shadow' && $_->[1] eq $RING } @{ $r->{decls} || [] } )
              && ( grep { _focus_selector_matches( $_, $want ) } @{ $r->{selectors} } )
        } @$rules;
    };
    my @block_focus = $find->('.editor-block:focus-within');
    my @stack_focus = $find->('.editor-stack:focus-within');
    my @title_focus = $find->('.editor-title-input:focus');

    my %ring_focus_seen = map { $_ => 1 } map {
        my $rule = $_;
        _ring_rule_selectors_supported( $rule, \%EXACT_RING )
          && ( grep { $_->[0] eq 'box-shadow' && $_->[1] eq $RING } @{ $rule->{decls} || [] } )
          ? grep { $EXACT_RING{$_} && _selector_may_affect_editor_focus($_) }
            @{ $rule->{selectors} }
          : ()
    } @$rules;
    is( scalar keys %ring_focus_seen, 1,
        "$name focus census premise: one shared editor-block ring selector is recognized" );
    ok( $ring_focus_seen{'.editor-block:focus-within'},
        "$name focus census premise: the shared ring covers the whole editor block" );

    # AC1 and AC2: one wrapper ring covers every editor control,
    # including the title input and both textarea seats.
    my @plain_block = grep { !$_->{cond} } @block_focus;
    is( scalar @plain_block, 1, "$name AC1/AC2: exactly one unconditional whole-block rule" );
    is( @plain_block ? ( $plain_block[0]{decl}{'box-shadow'} // '(none)' ) : '(no rule)', $RING,
        "$name AC1/AC2: whole block has the exact 2px #2273c2 ring" );
    is( @plain_block ? ( $plain_block[0]{decl}{outline} // '(none declared)' ) : '(no rule)', 'none',
        "$name AC1/AC2: wrapper outline is cleared" );
    is( scalar @stack_focus, 0, "$name AC1: inner stack does not get a second ring" );
    is( scalar @title_focus, 0, "$name AC2: title input does not get a second ring" );
    my @title_native_outline_clear;
    for my $rule ( @{$rules} ) {
        next if $rule->{cond};
        my $title_selector = grep { $_ eq '.editor-title-input' }
          @{ $rule->{selectors} || [] };
        my $native_outline_none = grep {
            $_->[0] eq 'outline' && lc( $_->[1] // '' ) eq 'none'
        } @{ $rule->{decls} || [] };
        push @title_native_outline_clear, $rule
          if $title_selector && $native_outline_none;
    }
    is( scalar @title_native_outline_clear, 1,
        "$name AC2: title input clears its native outline under the shared block ring" );
    my @title_outline_overrides = _title_input_visible_outline_findings($rules);
    is_deeply( \@title_outline_overrides, [],
        "$name AC2: no later or conditional rule paints a second native title outline" )
      or diag join "\n", @title_outline_overrides;
    my %paint = map { $_ => 1 } qw(box-shadow outline outline-color outline-offset outline-style outline-width border-color);
    my @bad = map { grep { !$paint{$_} } @{ $_->{props} } } @block_focus;
    is_deeply( \@bad, [], "$name AC3: whole-block focus rule has no layout-affecting declaration" )
      or diag "layout props: @bad";
    ok( @plain_block && !@bad, "$name AC3: block ring stands and cannot shift layout" );

    my @focus_layout = _focus_layout_findings($rules);
    is_deeply( \@focus_layout, [],
        "$name focus census: no focus selector that can affect editor controls changes layout" )
      or diag join "\n", @focus_layout;

    my $required = '.editor-block:focus-within';
    my @forced = grep { _is_forced_color_fallback( $_, $required ) } @$rules;
    is( scalar @forced, 1, "$name forced colors: whole editor block has one high-contrast fallback" );
    is( lc( @forced ? ( $forced[0]{decl}{outline} // '' ) : '' ), '2px solid canvastext',
        "$name forced colors: whole editor block keeps a system-colour outline" );
    is( @forced ? ( $forced[0]{decl}{'outline-offset'} // '' ) : '', '2px',
        "$name forced colors: whole-block outline is separated from its border" );
    my @forced_findings = _forced_color_outline_findings( $rules, $required );
    is_deeply( \@forced_findings, [],
        "$name forced colors: whole-block outline is valid, viewport-wide, and not overridden" )
      or diag join "\n", @forced_findings;
    my @inner_forced_indicators = _inner_forced_indicator_findings($rules);
    is_deeply( \@inner_forced_indicators, [],
        "$name forced colors: no second inner focus indicator is allowed" )
      or diag join "\n", @inner_forced_indicators;

    # AC4: unfocused, no ring anywhere. No rule without a focus
    # pseudo-class may carry the ring shadow on these seats.
    my @resting;
    for my $r (@$rules) {
        next unless grep { /2273c2/ } _vals( $r, 'box-shadow' );
        for my $s ( @{ $r->{selectors} } ) {
            push @resting, $s
              if $s =~ /editor-block|editor-stack|editor-title|instruction-block-editor/
              && $s !~ /:focus/;
        }
    }
    is_deeply( \@resting, [], "$name AC4: no ring at rest" ) or diag "@resting";

    # Cascade, structural: every box-shadow or visible outline
    # in the stylesheet is the exact ring on an exact focus
    # selector, or proven disjoint from both seats, or it reds.
    my %exact_ring = ( '.editor-block:focus-within' => 1 );
    my @cascade;
    for my $r (@$rules) {
        for my $s ( @{ $r->{selectors} } ) {
            for my $d ( @{ $r->{decls} } ) {    # every declaration, duplicates included
                my ( $prop, $v ) = @$d;
                my $ring = $prop eq 'all' || $prop =~ /\A(?:-\w+-)?(?:box-shadow\z|outline)/;
                my $motion = $prop =~ /\A(?:-\w+-)?(?:transition|animation)(?:-[\w-]+)?\z/
                  || $prop =~ /\A(?:-\w+-)?clip-path\z/;
                next unless $ring || $motion;
                push @cascade, "$s $prop: $v (!important anywhere)"
                  if $ring && $v =~ /!\s*important/;
                next if $motion && $v eq 'none';
                next if $r->{cond} =~ /forced-colors:\s*active/
                  && $exact_ring{$s}
                  && ( ( $prop eq 'outline' && lc($v) eq '2px solid canvastext' )
                    || ( $prop eq 'outline-offset' && $v eq '2px' ) );
                next if $prop =~ /outline/ && _outline_value_suppresses( $prop, $v );
                next if $prop eq 'box-shadow' && $v eq $RING && $exact_ring{$s};
                push @cascade, "$s [$r->{cond}] $prop: $v (not proven disjoint from a seat)"
                  unless _disjoint($s);
            }
        }
    }
    is_deeply( \@cascade, [], "$name cascade: no shadow, visible outline, transition, animation or clip-path may match a seat, in any spelling" )
      or diag join "\n", @cascade;

    # Containers may not clip or mask the ring. The seat's own
    # standing overflow: hidden is disjoint here by its class.
    my @clip;
    for my $r (@$rules) {
        for my $s ( @{ $r->{selectors} } ) {
            for my $d ( @{ $r->{decls} } ) {
                my ( $prop, $v ) = @$d;
                my $clips = ( $prop =~ /\Aoverflow(?:-[xy])?\z/ && $v =~ /\b(?:hidden|clip)\b/ )
                  || ( $prop =~ /\A(?:-\w+-)?mask(?:-[\w-]+)?\z/ && $v ne 'none' );
                push @clip, "$s [$r->{cond}] $prop: $v (not proven disjoint from a container)"
                  if $clips && !_container_disjoint($s);
            }
        }
    }
    is_deeply( \@clip, [], "$name containers: no overflow hidden/clip or mask may match a container" )
      or diag join "\n", @clip;

    # AC5 drift: every focus rule naming a seat, media included,
    # either carries the exact ring or no box-shadow at all.
    my @drift;
    for my $r (@$rules) {
        for my $s ( @{ $r->{selectors} } ) {
            next unless $s =~ /:focus/ && $s =~ /editor-stack|editor-title|instruction-block-editor/;
            push @drift, "$s [$r->{cond}] box-shadow: $_" for grep { $_ ne $RING } _vals( $r, 'box-shadow' );
            push @drift, "$s is focus-visible only ground" if $s =~ /:focus-visible/;
        }
    }
    is_deeply( \@drift, [], "$name AC5: no drifted or focus-visible-only ring" ) or diag join "\n", @drift;

    # AC5 census: every outline-none seat covered, unknown reds.
    my %cover = (
        '.instruction-block-editor' => \@block_focus,
        '.editor-title-area'        => \@block_focus,
        '.editor-title-input'       => \@block_focus,
    );
    my ( $seats, $uncovered ) = _outline_none_findings( $rules, \%cover, \%exact_ring );
    ok( $seats >= 2, "$name census premise: outline-none seats actually found ($seats)" );
    is_deeply( $uncovered, [], "$name AC5 census: every outline-none seat has its focus rule" )
      or diag join "\n", @{$uncovered};

    # AC7: no JavaScript focus presentation. The standing
    # focusin/focusout autosave listeners set no style.
    my $script = join "\n", _script_blocks($html);
    ok( defined $script && length $script > 1000, "$name premise: editor script served" );
    unlike( $script // '', qr/boxShadow|box-shadow|outline|clip-path|2273c2|setProperty|removeProperty|cssText|setAttribute\s*\(\s*['"`]style['"`]|\.style\s*\[|\[\s*['"`]style['"`]\s*\]|\.style\s*=(?!=)/,
        "$name AC7: script paints no ring and touches no outline" );
}

chdir $cwd or die "Unable to chdir back to $cwd: $!";
done_testing();

__END__

=head1 NAME

t/1228-issue716-editor-focus-ring.t - the focused editor block shows a 2px accent ring

=head1 PURPOSE

Pin issue 716: .editor-block:focus-within carries exactly
box-shadow: 0 0 0 2px #2273c2 in the served editor CSS of both
views, paint-only, no ring at rest, no drifted or
focus-visible-only override in any media block, a census over
every outline-none seat, and no JavaScript focus presentation.
In forced-colours mode, the whole-block selector must receive a
CanvasText outline with a 2px offset. The fail-closed CSS parser
retains quoted, parenthesized and escaped semicolon values,
rejects a dangling escape, splits selector lists only at
top-level commas, refuses malformed selectors, and checks layout
declarations across all editor-affecting focus rules, including
the enclosing instruction form and page elements. A shared ring selector list is
accepted only when every member is an exact supported selector.
The outline census recognises case-insensitive suppression tokens,
including hidden and decimal zero widths, without mistaking zeroes
inside colour functions for outline widths. Nested media conditions
are retained, and forced-colours fallback rules must cover every
viewport and remain the winning outline. Every served script block is
checked independently. The media checks preserve width equality, distinguish
possible matches from guaranteed viewport-wide forced-colour coverage, exclude
print-only alternatives and impossible negated active queries, and do not
exempt a mixed media query merely because it mentions forced-colours none.
Compound negated media-type conditions stay in the suppression scan whenever
one of their terms is not guaranteed true across forced-colour viewports.
The outer negation is considered before excluding a forced-colours-none term;
an ordinary unnegated none-only suppression is still excluded, and a nested
not of a none term stays in the suppression scan. Cascade checking continues
after an earlier finding so later winning suppressions are still reported.
Element-qualified editor containers and container IDs stay in the layout
census. The winning outline check includes non-focus selectors that can match
the focused seat and counts element-type specificity; C<:where()> contributes
zero, including nested selector functions inside C<:where()>. It refuses
forced-colour fallbacks gated by unproven C<@supports>
conditions or cascade layers. The served-page fallback count applies the same
eligibility rules as the cascade check, excluding the no-grid support branch.
A layered suppression cannot outrank an unlayered fallback.

=head1 WHY IT EXISTS

The editor textareas removed the browser outline and nothing
replaced it, so focus was invisible. Mapping also found the
single-line title input outside any stack, so a stack-only fix
would have left the common title uncovered.

=head1 WHEN TO USE

When changing editor CSS, the block-minting script, or adding
any focusable editor seat.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1228-issue716-editor-focus-ring.t

=head1 WHAT USES IT

The issue 716 TDD cycle. Rendered measurement and the at-least
99 percent eyeball, phone width included, stay Ada's final-head
cells; this harness has no layout engine and does not fake one.

=head1 EXAMPLES

Deleting either ring rule, changing 2px or #2273c2, hiding a
different shadow in a phone media block, adding margin to an
editor form or page focus rule, joining a valid ring with an unsupported
selector, omitting a forced-colours outline, painting the ring at
rest, or adding a new outline-suppression seat without a focus
rule each red by name. `hidden`, uppercase `NONE`, `0.0px`, and
`.0px` are recognised, while RGB colour channels do not count as widths.
An unsupported selector in the forced-colours list, a fallback
limited to one viewport, or a later outline suppression reds too.
Width equality constraints, negated active queries, print alternatives,
mixed forced-colours conditions, scheme-limited possible matches, screen
capable negated suppression queries, and later overrides after an earlier
finding have dedicated regression cases.
Escaped semicolons remain in their CSS
declaration, dangling escapes are rejected, and multiple script
blocks remain inspected independently.

=cut
