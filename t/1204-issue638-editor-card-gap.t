use strict;
use warnings;

# Issue 638: at phone width the HEAD card reads HEADMissing.
# .editor-block-label was display:flex with
# justify-content:space-between and no gap, so the longest
# state line ran right up to the block name; .editor-block-state
# had no text-align. Fix spec, exactly two declarations:
# gap: 12px on .editor-block-label, text-align: right on
# .editor-block-state. No markup, wording, order or behaviour
# change.
#
# What this file can and cannot prove, stated plainly. The
# harness has no layout engine: jsdom, where it exists at all,
# does no layout, and this file does not use it. Rendered
# separation at 390px is therefore NOT faked here; it is Ada's
# eyeball cell (AC2 and AC6, at least 99 percent, both views,
# final head). The load-bearing pin a text harness can hold is
# the cascade itself: a flex row whose effective column gap is
# 12px cannot place its two items closer than 12px, at any
# width, so the effective declarations at 390px and at desktop
# width, for the missing card and for the plain present or
# empty card, are judged from the CSS a browser is actually
# served. Rule-scoped, comments stripped, media queries
# evaluated at the width named, specificity, source order and
# !important applied, the gap shorthand expanded so a later
# column-gap cannot quietly undo it. A substring anywhere in
# the page proves nothing and is never accepted.
#
# AC5, read so the specified fix can pass it: the standing
# background-only rule .editor-block-missing .editor-block-label
# carries no gap of its own and needs none, because the base
# rule's gap reaches it. The negative census therefore judges
# what can hurt: no rule in any served stylesheet, and no
# inline style, sets a label gap or column gap to anything but
# 12px, sets the state alignment to anything but right, or
# takes the flex row or space-between away; and the effective
# cells prove no label is left without the gap. A literal
# every-label-rule-carries-gap pin would red the two-declaration
# fix the ticket specifies.
#
# Platform checklist: pure served text from the in-process app
# handler, identical on every leg. No node, no jsdom, no
# browser, no sockets, no shell, no filesystem beyond a
# temporary home. Nothing here can skip: a leg without jsdom
# runs every CSS cell, because no cell asks for it.

use Cwd qw(getcwd);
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
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

# ---------- A small, honest CSS parser ----------
# Enough CSS to judge this cascade and no claim beyond it:
# comments, style rules, @media (width features evaluated,
# print never, an unknown feature treated as applying so a
# hidden override cannot hide behind it), @supports and
# @layer recursed as applying, @font-face and @keyframes
# skipped, declarations with !important, selector lists,
# descendant and child combinators, type, universal, class,
# id, attribute and :not compounds. A pseudo-element or a
# state pseudo-class such as :hover does not match the resting
# element; the negative census below still judges every rule
# that names the label or the state, hover or not, so nothing
# escapes by that door. Sibling combinators do not match here
# and are caught by the same census when they name the classes.

sub _strip_comments {
    my ($css) = @_;
    $css =~ s{/\*.*?\*/}{}gs;
    return $css;
}

sub _split_top {
    my ( $text, $sep ) = @_;
    my @out;
    my ( $depth, $cur, $quote ) = ( 0, '', '' );
    for my $ch ( split //, $text ) {
        if ($quote) { $cur .= $ch; $quote = '' if $ch eq $quote; next }
        if ( $ch eq '"' || $ch eq q{'} ) { $quote = $ch; $cur .= $ch; next }
        $depth++ if $ch eq '(' || $ch eq '[';
        $depth-- if $ch eq ')' || $ch eq ']';
        if ( $ch eq $sep && $depth == 0 ) { push @out, $cur; $cur = ''; next }
        $cur .= $ch;
    }
    push @out, $cur if length $cur;
    return @out;
}

sub _trim { my ($s) = @_; $s //= ''; $s =~ s/\A\s+//; $s =~ s/\s+\z//; $s =~ s/\s+/ /g; return $s }

sub _declarations {
    my ($body) = @_;
    my @decls;
    for my $part ( _split_top( $body, ';' ) ) {
        next unless $part =~ /\A\s*([-\w]+)\s*:\s*(.*?)\s*\z/s;
        my ( $prop, $value ) = ( lc $1, _trim($2) );
        my $important = $value =~ s/\s*!\s*important\z//i ? 1 : 0;
        push @decls, { prop => $prop, value => _trim($value), important => $important };
    }
    return \@decls;
}

# Returns rules in source order: {selectors, decls, media, source}
sub _parse_css {
    my ( $css, $source, $media ) = @_;
    $css = _strip_comments($css);
    my @rules;
    while ( $css =~ /\S/ ) {
        $css =~ s/\A\s+//;
        last unless length $css;
        if ( $css =~ /\A\@(charset|import)\b[^;]*;/i ) {
            # An @import is a stylesheet this census has not read.
            push @rules, { import => $& , source => $source } if lc $1 eq 'import';
            $css = substr( $css, length $& );
            next;
        }
        my $open = index( $css, '{' );
        last if $open < 0;
        my $prelude = _trim( substr( $css, 0, $open ) );
        my ( $depth, $i, $quote ) = ( 0, $open, '' );
        while ( $i < length $css ) {
            my $ch = substr( $css, $i, 1 );
            if ($quote) { $quote = '' if $ch eq $quote }
            elsif ( $ch eq '"' || $ch eq q{'} ) { $quote = $ch }
            elsif ( $ch eq '{' ) { $depth++ }
            elsif ( $ch eq '}' ) { $depth--; last if $depth == 0 }
            $i++;
        }
        my $body = substr( $css, $open + 1, $i - $open - 1 );
        $css = substr( $css, $i + 1 );
        if ( $prelude =~ /\A\@media\b(.*)\z/i ) {
            push @rules, _parse_css( $body, $source, [ @{ $media || [] }, _trim($1) ] );
        }
        elsif ( $prelude =~ /\A\@(?:supports|layer)\b/i ) {
            push @rules, _parse_css( $body, $source, $media );
        }
        elsif ( $prelude =~ /\A\@/ ) { next }    # font-face, keyframes, page
        else {
            push @rules,
              { selectors => [ map { _trim($_) } _split_top( $prelude, ',' ) ],
                decls     => _declarations($body),
                media     => $media || [],
                source    => $source };
        }
    }
    return @rules;
}

sub _media_applies {
    my ( $media, $width ) = @_;
    for my $query (@$media) {
        my $any = 0;
        for my $alt ( _split_top( $query, ',' ) ) {
            my $ok = 1;
            $ok = 0 if $alt =~ /\bprint\b/i;
            while ( $alt =~ /\(\s*([-\w]+)\s*:\s*([^)]+)\)/g ) {
                my ( $feature, $value ) = ( lc $1, _trim($2) );
                if    ( $feature eq 'max-width' && $value =~ /\A([\d.]+)px\z/ ) { $ok = 0 if $width > $1 }
                elsif ( $feature eq 'min-width' && $value =~ /\A([\d.]+)px\z/ ) { $ok = 0 if $width < $1 }
                elsif ( $feature eq 'width'     && $value =~ /\A([\d.]+)px\z/ ) { $ok = 0 if $width != $1 }
                # Any other feature is treated as applying, on
                # purpose: an override must not hide behind a
                # feature this parser does not evaluate.
            }
            $any = 1 if $ok;
        }
        return 0 unless $any;
    }
    return 1;
}

sub _specificity {
    my ($selector) = @_;
    my $s = $selector;
    my $ids = () = $s =~ /#[\w-]+/g;
    my $classes = ( () = $s =~ /\.[\w-]+/g ) + ( () = $s =~ /\[[^\]]*\]/g )
      + ( () = $s =~ /(?<!:):(?!:)[\w-]+/g );
    ( my $bare = $s ) =~ s/[#.][\w-]+//g;
    $bare =~ s/\[[^\]]*\]//g;
    $bare =~ s/::?[\w-]+(?:\([^)]*\))?//g;
    my $types = ( () = $bare =~ /[a-zA-Z][\w-]*/g ) + ( () = $s =~ /::[\w-]+/g );
    return [ $ids, $classes, $types ];
}

sub _compound_matches {
    my ( $compound, $el ) = @_;
    return 0 if $compound =~ /::/;    # a pseudo-element is not the element
    my $rest = $compound;
    while ( $rest =~ s/:not\(([^()]*)\)// ) {
        return 0 if _compound_matches( $1, $el );
    }
    return 0 if $rest =~ /:[\w-]+/;   # resting element: no hover, no focus
    while ( $rest =~ s/\[([-\w]+)(?:\s*([~^\$*|]?=)\s*"?([^"\]]*)"?)?\]// ) {
        my ( $attr, $op, $want ) = ( lc $1, $2, $3 );
        my $have = $el->{attrs}{$attr};
        return 0 unless defined $have;
        next unless $op;
        return 0 if $op eq '='  && $have ne $want;
        return 0 if $op eq '~=' && !grep { $_ eq $want } split /\s+/, $have;
        return 0 if $op eq '^=' && index( $have, $want ) != 0;
        return 0 if $op eq '$=' && substr( $have, -length $want ) ne $want;
        return 0 if $op eq '*=' && index( $have, $want ) < 0;
        return 0 if $op eq '|=' && $have ne $want && index( $have, "$want-" ) != 0;
    }
    while ( $rest =~ s/\.([\w-]+)// ) { return 0 unless $el->{classes}{$1} }
    while ( $rest =~ s/#([\w-]+)// )  { return 0 unless ( $el->{attrs}{id} // '' ) eq $1 }
    $rest = _trim($rest);
    return 1 if $rest eq '' || $rest eq '*';
    return lc $rest eq $el->{tag} ? 1 : 0;
}

# $chain runs root first, target last.
sub _selector_matches {
    my ( $selector, $chain ) = @_;
    return 0 if $selector =~ /[+~]/;
    my @parts;
    my $s = $selector;
    $s =~ s/\s*>\s*/ > /g;
    my $combinator = ' ';
    for my $token ( grep { length } split /\s+/, $s ) {
        if ( $token eq '>' ) { $combinator = '>'; next }
        push @parts, [ $combinator, $token ];
        $combinator = ' ';
    }
    return 0 unless @parts;
    my $at = $#$chain;
    for ( my $p = $#parts ; $p >= 0 ; $p-- ) {
        my ( $comb, $compound ) = @{ $parts[$p] };
        if ( $p == $#parts ) {
            return 0 unless _compound_matches( $compound, $chain->[$at] );
            next;
        }
        my $child = $parts[ $p + 1 ][0] eq '>';
        if ($child) {
            $at--;
            return 0 if $at < 0 || !_compound_matches( $compound, $chain->[$at] );
        }
        else {
            my $found;
            for ( my $i = $at - 1 ; $i >= 0 ; $i-- ) {
                if ( _compound_matches( $compound, $chain->[$i] ) ) { $found = $i; last }
            }
            return 0 unless defined $found;
            $at = $found;
        }
    }
    return 1;
}

# Effective declarations for a chain at a width. The gap
# shorthand is expanded where it stands, so gap and column-gap
# compete in true cascade order. Inline declarations, when
# given, stand above every stylesheet rule short of !important,
# as a browser has them.
sub _effective {
    my ( $rules, $chain, $width, $inline ) = @_;
    my %winner;
    my $order = 0;
    my $offer = sub {
        my ( $prop, $value, $important, $spec, $inline_flag ) = @_;
        $order++;
        my @pairs = ( [ $prop, $value ] );
        if ( $prop eq 'gap' ) {
            my @v = split /\s+/, $value;
            @pairs = ( [ 'row-gap', $v[0] ], [ 'column-gap', $v[1] // $v[0] ], [ 'gap', $value ] );
        }
        for my $pair (@pairs) {
            my $key = [ $important, $inline_flag, @$spec, $order ];
            my $old = $winner{ $pair->[0] };
            if ( !$old || _key_cmp( $key, $old->{key} ) > 0 ) {
                $winner{ $pair->[0] } = { value => $pair->[1], key => $key };
            }
        }
    };
    for my $rule (@$rules) {
        next if $rule->{import};
        next unless _media_applies( $rule->{media}, $width );
        for my $selector ( @{ $rule->{selectors} } ) {
            next unless _selector_matches( $selector, $chain );
            my $spec = _specificity($selector);
            $offer->( $_->{prop}, $_->{value}, $_->{important}, $spec, 0 ) for @{ $rule->{decls} };
        }
    }
    $offer->( $_->{prop}, $_->{value}, $_->{important}, [ 0, 0, 0 ], 1 ) for @{ $inline || [] };
    return { map { $_ => $winner{$_}{value} } keys %winner };
}

sub _key_cmp {
    my ( $a, $b ) = @_;
    for my $i ( 0 .. $#$a ) { my $c = $a->[$i] <=> $b->[$i]; return $c if $c }
    return 0;
}

sub _el {
    my ( $tag, $classes, $attrs ) = @_;
    $attrs = { %{ $attrs || {} } };
    $attrs->{class} = join ' ', @$classes if @$classes;
    return { tag => $tag, classes => { map { $_ => 1 } @$classes }, attrs => $attrs };
}

my @ANCESTORS = (
    _el( 'html', [] ), _el( 'body', [] ), _el( 'main', [] ),
    _el( 'div',  ['editor-workspace'] ), _el( 'form', [], { id => 'instruction-form' } ),
    _el( 'div',  ['editor-blocks'], { id => 'instruction-blocks' } ),
);
my %CHAIN = (
    'missing label' => [ @ANCESTORS,
        _el( 'section', [ 'editor-block', 'editor-block-missing' ], { 'data-section' => 'HEAD' } ),
        _el( 'div', ['editor-block-label'] ) ],
    'present label' => [ @ANCESTORS, _el( 'div', ['editor-block'] ), _el( 'div', ['editor-block-label'] ) ],
);
$CHAIN{'missing state'} = [ @{ $CHAIN{'missing label'} }, _el( 'span', ['editor-block-state'] ) ];
$CHAIN{'present state'} = [ @{ $CHAIN{'present label'} }, _el( 'span', ['editor-block-state'] ) ];

# ---------- The parser earns its keep first ----------
# Synthetic cells, so a parser that quietly accepted a comment,
# a neighbour rule or a later override reds here rather than
# passing the product vacuously.
{
    my @r = _parse_css(
        '/* .editor-block-label { gap: 12px } */'
          . ' .editor-blocks { gap: 16px }'
          . ' .editor-block-label { display: flex; justify-content: space-between }',
        'synthetic' );
    my $e = _effective( \@r, $CHAIN{'missing label'}, 390 );
    is( $e->{'column-gap'}, undef,
        'parser: a comment and a neighbour rule give the label no gap' );
    is( $e->{display}, 'flex', 'parser: the label rule itself is read' );

    my @later = _parse_css(
        '.editor-block-label { gap: 12px } .editor-block-label { column-gap: 0 }', 'synthetic' );
    is( _effective( \@later, $CHAIN{'missing label'}, 390 )->{'column-gap'}, '0',
        'parser: a later column-gap undoing the shorthand is seen' );

    my @spec = _parse_css(
        '.editor-block-missing .editor-block-label { gap: 0 } .editor-block-label { gap: 12px }',
        'synthetic' );
    is( _effective( \@spec, $CHAIN{'missing label'}, 390 )->{'column-gap'}, '0',
        'parser: the more specific missing variant wins over source order' );
    is( _effective( \@spec, $CHAIN{'present label'}, 390 )->{'column-gap'}, '12px',
        'parser: the missing variant does not reach a present card' );

    my @media = _parse_css(
        '.editor-block-label { gap: 12px }'
          . ' @media (max-width: 900px) { .editor-block-label { gap: 0 } }',
        'synthetic' );
    is( _effective( \@media, $CHAIN{'missing label'}, 390 )->{'column-gap'}, '0',
        'parser: a phone-width media override applies at 390px' );
    is( _effective( \@media, $CHAIN{'missing label'}, 1280 )->{'column-gap'}, '12px',
        'parser: the same media rule is absent at desktop width' );

    my @bang = _parse_css( '* { gap: 0 !important } .editor-block-label { gap: 12px }', 'synthetic' );
    is( _effective( \@bang, $CHAIN{'missing label'}, 390 )->{'column-gap'}, '0',
        'parser: a universal !important override is not invisible' );

    my @ok = _parse_css(
        '.editor-block-label { display: flex; gap: 12px }'
          . ' .editor-block-missing .editor-block-label { background: #e3eefb }'
          . ' .editor-block-state { text-align: right }',
        'synthetic' );
    is( _effective( \@ok, $CHAIN{'missing label'}, 390 )->{'column-gap'}, '12px',
        'parser: the specified fix reaches the missing card past its background rule' );
    is( _effective( \@ok, $CHAIN{'missing state'}, 390 )->{'text-align'}, 'right',
        'parser: the specified alignment reaches the state' );
}

# ---------- Both editor views, as served ----------
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
# The neighbouring editor fixtures' hygiene (t/1190): clear an
# inherited SSL-proxy marker and runtime layers, and serve from
# inside the temporary home, so no saved page in the checkout
# stands in the lookup path.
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

# An existing HEAD-less page: HTML present, HEAD and CODE1 not.
$store->save_page( Developer::Dashboard::PageDocument->new(
    id          => 'existingpage',
    title       => 'Existing Page',
    description => 'A note body',
    layout      => { body => '<p>body</p>' },
    state       => { project => 'demo' },
    meta        => { codes => [] },
) );

my %STATE = (
    HEAD  => 'Missing - never seeded by Tab, add it from the list',
    HTML  => 'Missing - needed for a first page',
    CODE1 => 'Missing - optional, then CODE2 upward',
);
my %PROSE = (
    HEAD  => 'Add a HEAD block here for the browser title and meta information. Most pages can leave it empty.',
    HTML  => 'Add an HTML block here and write what visitors will see. Start with a heading and a short paragraph - this is the main content of the page.',
    CODE1 => 'Add code blocks only if this page needs them. Pressing Tab seeds the next block in sequence, as explained under How Tab works.',
);

for my $view (
    [ 'fresh editor',    '/',                         [qw(HEAD HTML CODE1)] ],
    [ 'existing editor', '/app/existingpage/edit',    [qw(HEAD CODE1)] ],
  )
{
    my ( $name, $path, $want_cards ) = @$view;
    my ( $status, $html ) = $get->($path);
    is( $status, 200, "$name: serves" );

    # Premise and wording control in one: the very card the
    # ticket is about stands in this view, adjacent spans and
    # all, so separation can only come from the CSS; and every
    # card's words and the card order are unchanged (AC4).
    my @cards;
    while ( $html =~ /<section class="editor-block editor-block-missing" data-section="([^"]+)">(.*?)<\/section>/gs ) {
        push @cards, [ $1, $2 ];
    }
    is_deeply( [ map { $_->[0] } @cards ], $want_cards,
        "$name: missing cards in order, HEAD among them" );
    for my $card (@cards) {
        my ( $section, $inner ) = @$card;
        is( $inner,
            '<div class="editor-block-label"><span class="editor-block-name">'
              . $section . '</span><span class="editor-block-state">'
              . $STATE{$section} . '</span></div><p class="editor-block-placeholder">'
              . $PROSE{$section} . '</p>',
            "$name: $section card markup and wording exact" );
    }
    ok( index( $html,
            '<span class="editor-block-name">HEAD</span><span class="editor-block-state">'
              . $STATE{HEAD} . '</span>' ) >= 0,
        "$name premise: HEAD and its longest state line are adjacent spans" );

    # Present and empty cards are built by the page script with
    # the same three classes, which is what carries the one gap
    # to every card (AC3); their words stand unchanged.
    for my $needle (
        q{label.className = 'editor-block-label';},
        q{nameSpan.className = 'editor-block-name';},
        q{stateSpan.className = 'editor-block-state';},
        q{wrapper.className = 'editor-block';},
        q{'Present - empty, first line labels the block'},
        q{'Present - first line labels the block'},
      )
    {
        ok( index( $html, $needle ) >= 0, "$name: script stands: $needle" );
    }

    # Every stylesheet a browser would read for this page: each
    # style block, and each linked sheet fetched through the
    # same handler. A sheet this file cannot fetch is a red,
    # never a silent hole in the census.
    my @rules;
    my $block = 0;
    while ( $html =~ /<style\b[^>]*>(.*?)<\/style>/gsi ) {
        push @rules, _parse_css( $1, "$name style block " . ++$block );
    }
    ok( $block >= 1, "$name premise: a style block is served" );
    while ( $html =~ /<link\b([^>]*)>/gsi ) {
        my $attrs = $1;
        next unless $attrs =~ /\brel\s*=\s*"?[^">]*\bstylesheet\b/i;
        my ($href) = $attrs =~ /\bhref\s*=\s*"([^"]*)"/i;
        $href //= '';
        my ($local) = $href =~ /\A(?:https?:\/\/127\.0\.0\.1(?::\d+)?)?(\/[^?#]*)/;
        ok( defined $local, "$name: linked stylesheet is same-origin and judgeable: $href" );
        next unless defined $local;
        my ( $s, $css ) = $get->($local);
        is( $s, 200, "$name: linked stylesheet $local serves" );
        push @rules, _parse_css( $css, "$name $local" );
    }
    my @imports = grep { $_->{import} } @rules;
    is( scalar @imports, 0, "$name: no \@import hides a stylesheet from the census" )
      or diag join "\n", map { "$_->{source}: $_->{import}" } @imports;

    # Inline styles on the elements themselves.
    my %inline;
    while ( $html =~ /<(\w+)\b([^>]*)>/gs ) {
        my $attrs = $2;
        my ($class) = $attrs =~ /\bclass\s*=\s*"([^"]*)"/;
        my ($style) = $attrs =~ /\bstyle\s*=\s*"([^"]*)"/;
        next unless defined $class && defined $style;
        for my $c (qw(editor-block-label editor-block-state)) {
            push @{ $inline{$c} }, @{ _declarations($style) } if $class =~ /\b\Q$c\E\b/;
        }
    }

    # AC1, rule-scoped: the named rules carry the named
    # declarations. Not a substring of the page, not a
    # neighbour's gap.
    my $rule_with = sub {
        my ( $selector, $prop, $value ) = @_;
        return grep {
            !$_->{import}
              && grep( { $_ eq $selector } @{ $_->{selectors} } )
              && grep( { $_->{prop} eq $prop && $_->{value} eq $value } @{ $_->{decls} } )
        } @rules;
    };
    ok( $rule_with->( '.editor-block-label', 'gap', '12px' ),
        "$name AC1: .editor-block-label carries gap: 12px" );
    ok( $rule_with->( '.editor-block-state', 'text-align', 'right' ),
        "$name AC1: .editor-block-state carries text-align: right" );

    # AC2 and AC3 as far as a text harness honestly reaches,
    # and AC4 at desktop width: the effective cascade, phone
    # and desktop, missing and plain card alike. The rendered
    # 390px separation itself is Ada's eyeball, never claimed
    # here.
    for my $width ( 390, 1280 ) {
        my $at = $width == 390 ? '390px' : 'desktop';
        for my $kind (qw(missing present)) {
            my $label = _effective( \@rules, $CHAIN{"$kind label"}, $width,
                $kind eq 'missing' ? $inline{'editor-block-label'} : [] );
            is( $label->{'column-gap'}, '12px',
                "$name $at: $kind card effective gap between name and state is 12px" );
            is( $label->{display}, 'flex', "$name $at: $kind label stays a flex row" );
            is( $label->{'justify-content'}, 'space-between',
                "$name $at: $kind label keeps space-between" );
            is( $label->{'align-items'}, 'baseline',
                "$name $at: $kind label keeps its baseline" );
            is( $label->{padding}, '10px 14px', "$name $at: $kind label padding unchanged" );
            is( $label->{'flex-direction'} // 'row', 'row',
                "$name $at: $kind label is not turned into a column" );
            my $state = _effective( \@rules, $CHAIN{"$kind state"}, $width,
                $kind eq 'missing' ? $inline{'editor-block-state'} : [] );
            is( $state->{'text-align'}, 'right',
                "$name $at: $kind state, wrapped or not, is right-aligned" );
            is( $state->{color}, '#5a6d82', "$name $at: $kind state colour unchanged" );
            is( $state->{'font-size'}, '13px', "$name $at: $kind state size unchanged" );
        }
        my $missing = _effective( \@rules, $CHAIN{'missing label'}, $width );
        is( $missing->{background}, '#e3eefb',
            "$name $at: the missing variant keeps its own background and takes the gap" );
    }

    # AC5 census: every rule in every served stylesheet that
    # names the label or the state, any media, any pseudo-class,
    # any combinator, plus inline styles. None may set a
    # different gap, a different alignment, or take the row
    # away. A second editor stylesheet, a phone media block or
    # a hover rule reintroducing HEADMissing reds here even
    # where the resting cascade above would not see it.
    my @bad;
    my $judge = sub {
        my ( $where, $class, $decls ) = @_;
        for my $d (@$decls) {
            if ( $class eq 'editor-block-label' ) {
                push @bad, "$where: gap $d->{value}"
                  if $d->{prop} eq 'gap' && $d->{value} ne '12px';
                push @bad, "$where: column-gap $d->{value}"
                  if $d->{prop} eq 'column-gap' && $d->{value} ne '12px';
                push @bad, "$where: display $d->{value}"
                  if $d->{prop} eq 'display' && $d->{value} ne 'flex';
                push @bad, "$where: justify-content $d->{value}"
                  if $d->{prop} eq 'justify-content' && $d->{value} ne 'space-between';
                push @bad, "$where: flex-direction $d->{value}"
                  if $d->{prop} eq 'flex-direction' && $d->{value} ne 'row';
            }
            else {
                push @bad, "$where: text-align $d->{value}"
                  if $d->{prop} eq 'text-align' && $d->{value} ne 'right';
            }
        }
    };
    my %seen;
    for my $rule ( grep { !$_->{import} } @rules ) {
        for my $selector ( @{ $rule->{selectors} } ) {
            for my $class (qw(editor-block-label editor-block-state)) {
                # The class in the last compound is the element
                # styled; a label named only as an ancestor
                # styles something inside it.
                my ($last) = $selector =~ /([^\s>+~]+)\z/;
                next unless defined $last && $last =~ /\.\Q$class\E(?![\w-])/;
                $seen{$class}++;
                $judge->( "$rule->{source} [$selector]"
                      . ( @{ $rule->{media} } ? ' @media ' . join( ' ', @{ $rule->{media} } ) : '' ),
                    $class, $rule->{decls} );
            }
        }
    }
    $judge->( "$name inline $_", $_, $inline{$_} || [] )
      for qw(editor-block-label editor-block-state);
    ok( $seen{'editor-block-label'} && $seen{'editor-block-state'},
        "$name census premise: label and state rules were actually found" );
    is_deeply( \@bad, [],
        "$name AC5: no served rule or inline style leaves the label gapless, "
          . 'the state unaligned, or the row broken' )
      or diag join "\n", @bad;
}

chdir $cwd or die "Unable to chdir back to $cwd: $!";
done_testing();

__END__

=head1 NAME

t/1204-issue638-editor-card-gap.t - the editor card name and state never touch

=head1 PURPOSE

Pin issue 638: gap: 12px on .editor-block-label and
text-align: right on .editor-block-state in the served editor
CSS, effective at 390px and desktop width for missing, present
and empty cards in both editor views, with a negative census
over every served stylesheet and inline style, and the wording,
order and markup unchanged.

=head1 WHY IT EXISTS

At phone width the HEAD card read HEADMissing: space-between
with no gap left the longest state line touching the block
name. A substring pin would pass on a comment or a neighbour
rule, so the cascade is parsed and judged properly.

=head1 WHEN TO USE

When changing the editor block card CSS, its markup, the page
script that builds present cards, or any stylesheet the editor
serves.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1204-issue638-editor-card-gap.t

=head1 WHAT USES IT

The issue 638 TDD cycle. Rendered separation at 390px stays
Ada's eyeball cell; this file has no layout engine and does not
pretend to one.

=head1 EXAMPLES

The fresh editor and an existing HEAD-less editor both serve
the HEAD card with adjacent name and state spans; the effective
column gap of its label is 12px at 390px and at 1280px, a later
column-gap: 0, a phone media override, a more specific missing
variant or a universal !important rule each red, and the card
words stand exact.

=cut
