# Issue 309 pins: the Editor Workspace restyled to the chosen
# Proposal 1 design.
#
# Issue 303 built the workspace's structure; this ticket restyles
# the same page to the mock's visual design. These pins cover the
# design elements in the checkable shape agreed on the ticket: the
# page is one self-contained document with its styling inline, so
# the pins serve the editor on fixture homes and assert the mock's
# own values - its palette standing in the page's styling in the
# pairings the design gives them, its layout widths, and the
# design's structural pieces (the header bar, the state chips, the
# introduction card) standing in the page - never at invented
# class names beyond the vocabulary the design itself uses.
#
# The state chips carry the criteria's state words, as ruled on
# 303: a chip's word is the state word (HEAD's chip reads
# 'missing'), in the common chip shape; the pins require the word
# and the shape and pin no chip colour.
#
# Stated limits: exact spacing and type sizing beyond the named
# values, hover states, and the visual comparison itself are
# beyond a server-side pin. A screenshot of the rebuilt page goes
# to Michael for his comparison against the mock before any merge;
# these pins are the floor under that gate, not a substitute.
#
# The t/1106 pins cover the workspace's behaviour and must pass
# unchanged beside this file.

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
use Developer::Dashboard::PageDocument;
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

# The page reduced for the prose assertions: the style block kept
# apart, the body with script blocks and the source textarea
# removed, then stripped to text alongside a map from each text
# offset to its offset in the body markup.
sub _reduce {
    my ($html) = @_;
    my ($style) = $html =~ /<style[^>]*>(.*?)<\/style>/s;
    my ($body)  = $html =~ /<body[^>]*>(.*)<\/body>/s;
    $body = defined $body ? $body : '';
    $body =~ s/<script\b.*?<\/script>//gs;
    $body =~ s/<textarea\b[^>]*>.*?<\/textarea>//gs;
    my ( $text, @map );
    my $pos = 0;
    while ( $pos < length $body ) {
        if ( substr( $body, $pos, 1 ) eq '<' ) {
            my $end = index( $body, '>', $pos );
            last if $end < 0;
            $pos = $end + 1;
            $text .= ' ';
            push @map, $pos;
            next;
        }
        $text .= substr( $body, $pos, 1 );
        push @map, $pos;
        $pos++;
    }
    $text =~ s/\s+/ /g;
    return ( $text, \@map, defined $style ? $style : '', $body );
}

# An in-order chain of the given names in the text, as a list of
# [name, start, end] triples, or undef when no chain forms.
# Consecutive names in a chain stand at most a page entry apart -
# a longer gap is prose between regions, not an entry following
# its neighbour, and disqualifies the pairing. When a scorer is
# given it rates each complete chain and the highest score wins,
# with the shortest span breaking ties; without one the shortest
# chain wins outright.
my $CHAIN_GAP_MAX = 200;

sub _chain {
    my ( $text, $names, $scorer ) = @_;
    my @names = @$names;
    my @hits;
    for my $name (@names) {
        my @pos;
        my $i = 0;
        while ( ( $i = index( $text, $name, $i ) ) >= 0 ) {
            my $before = $i > 0 ? substr( $text, $i - 1, 1 ) : ' ';
            my $after = substr( $text, $i + length $name, 1 );
            push @pos, $i
              if $before !~ /[A-Za-z0-9]/ && $after !~ /[A-Za-z0-9]/;
            $i++;
        }
        return undef if !@pos;
        push @hits, \@pos;
    }
    my $best;
    my @walk;
    my $walk;
    $walk = sub {
        my ( $depth, $from ) = @_;
        if ( $depth == @names ) {
            my $span  = $walk[-1][1] - $walk[0][1];
            my $score = defined $scorer ? $scorer->( $text, \@walk ) : 0;
            $best = [ $score, $span, [@walk] ]
              if !defined $best
              || $score > $best->[0]
              || ( $score == $best->[0] && $span < $best->[1] );
            return;
        }
        for my $p ( @{ $hits[$depth] } ) {
            next if $depth > 0 && ( $p < $from || $p - $from > $CHAIN_GAP_MAX );
            push @walk, [ $names[$depth], $p, $p + length $names[$depth] ];
            $walk->( $depth + 1, $p + length $names[$depth] );
            pop @walk;
        }
    };
    $walk->( 0, 0 );
    return undef if !defined $best;
    return $best->[2];
}

# The rail: the emit-order chain whose entries carry the sections'
# states - the chain scorer counts the state words in the text each
# entry owns, so a bare list of the names (an intro sentence naming
# the order, say) never outranks the entries themselves. The
# chain is extended by a CODE2 entry when the page carries one,
# with the text segment each entry owns (its own text up to the
# next entry, or the chain's end plus a margin).
sub _rail {
    my ($text) = @_;
    my $chain = _chain(
        $text,
        [qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1)],
        sub {
            my ( $t, $walk ) = @_;
            my $score = 0;
            for my $i ( 0 .. $#$walk ) {
                my $from = $walk->[$i][2];
                my $to = $i < $#$walk ? $walk->[ $i + 1 ][1] : $from + 40;
                $score += scalar( () = substr( $t, $from, $to - $from ) =~ /\b(?:present|missing|empty)\b/gi );
            }
            return $score;
        },
    );
    return undef if !defined $chain;
    my @entries = @$chain;
    my $tail = substr( $text, $entries[-1][2], 160 );
    if ( $tail =~ /\A(.{0,160}?)(\bCODE2\b)/s ) {
        my $at = $entries[-1][2] + length $1;
        # A CODE2 named in an entry's own prose ('then CODE2
        # upward') is a mention, not an entry: the extension
        # stands only when a state word follows the name closely,
        # as it does for every real entry.
        my $after = substr( $text, $at + 5, 80 );
        push @entries, [ 'CODE2', $at, $at + 5 ]
          if $after =~ /\b(?:present|missing|empty)\b/i;
    }
    my %segment;
    for my $i ( 0 .. $#entries ) {
        my $from = $entries[$i][1];
        my $to = $i < $#entries ? $entries[ $i + 1 ][1] : $entries[$i][2] + 160;
        $segment{ $entries[$i][0] } = substr( $text, $from, $to - $from );
    }
    return {
        start   => $entries[0][1],
        end     => $entries[-1][2],
        segment => \%segment,
        names   => [ map { $_->[0] } @entries ],
    };
}

# The stylesheet's rules as [selector, body] pairs.
sub _rules {
    my ($style) = @_;
    my @rules;
    while ( $style =~ /([^{}]+)\{([^{}]*)\}/gs ) {
        push @rules, [ $1, $2 ];
    }
    return \@rules;
}

# Whether any rule's body pairs the given property with the given
# value (for example a background in the rail's dark colour).
sub _rule_pairs {
    my ( $rules, $prop, $value ) = @_;
    for my $rule (@$rules) {
        return 1
          if $rule->[1] =~ /\b\Q$prop\E\s*:[^;}]*\Q$value\E/i;
    }
    return 0;
}

# Fixture: a saved page, opened in the editor like the fresh one.
my $doc = Developer::Dashboard::PageDocument->new(
    id          => 'workspacepage',
    title       => 'Workspace Page',
    description => 'A note body',
    layout      => { body => '<p>body</p>' },
    state       => { project => 'demo' },
    meta        => { codes => [
        { id => 'CODE1', body => 'print 1' },
        { id => 'CODE2', body => 'print 2' },
    ] },
);
$store->save_page($doc);

my ( $fresh_status, $fresh ) = _get('/');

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

is( $fresh_status, 200, 'the blank editor serves at the root route' );
my ( $fresh_text, $fresh_map, $fresh_style, $fresh_body ) = _reduce($fresh);
my $fresh_rules = _rules($fresh_style);

# The mock's palette, standing in the page's styling in the
# pairings the design gives them.
ok( _rule_pairs( $fresh_rules, 'background', '#1f2f42' ),
    'the rail stands on the mock dark ground #1f2f42' );
ok( _rule_pairs( $fresh_rules, 'background', '#16212e' ),
    'the header bar stands on the mock dark ground #16212e' );
ok( $fresh_style =~ /#2273c2/i, 'the mock accent #2273c2 stands in the styling' );
ok( do {
        my $found = 0;
        for my $rule (@$fresh_rules) {
            $found = 1 if $rule->[1] =~ /dashed/i && $rule->[1] =~ /#2273c2/i;
        }
        $found;
    },
    'the missing sections cards are dashed in the accent' );
ok( _rule_pairs( $fresh_rules, 'background', '#f4f9ff' ),
    'the missing sections cards stand on the mock pale ground #f4f9ff' );
ok( _rule_pairs( $fresh_rules, 'border-left', '#2273c2' ),
    'a card edge stands in the accent (the introduction card)' );
ok( _rule_pairs( $fresh_rules, 'background', '#31465c' ),
    'the state chips stand on the mock chip ground #31465c' );
ok( _rule_pairs( $fresh_rules, 'background', '#fdf0ef' ),
    'the guidance callout stands on the mock pale red #fdf0ef' );
ok( _rule_pairs( $fresh_rules, 'background', '#eef6ee' ),
    'the guidance summary stands on the mock pale green #eef6ee' );

# The layout: the mock's column widths, and the fold at its
# breakpoint.
{
    my $widths = 0;
    for my $rule (@$fresh_rules) {
        $widths = 1
          if $rule->[1] =~ /240px/ && $rule->[1] =~ /270px/;
    }
    ok( $widths, 'the workspace layout carries the mock column widths, 240px and 270px' );
}
{
    my $selected = 0;
    for my $rule (@$fresh_rules) {
        $selected = 1
          if $rule->[0] =~ /active/i && $rule->[1] =~ /background[^;}]*#2273c2/i;
    }
    ok( $selected, 'the selected rail entry is highlighted in the accent' );
}
ok( $fresh_style =~ /\@media[^{]*\(\s*max-width:\s*900px\s*\)/i,
    'the narrow fold stands at the mock breakpoint, 900px' );

# Issue 377: at phone width the editing column stacks first.
# Inside the 900px fold the workspace becomes a flex column, the
# form (the editing column) takes order -1 and the guidance takes
# order 1, so the stack runs editing column, rail, guidance - the
# rail keeps the middle place from the document order. Outside
# the fold the desktop rendering stands unchanged: no order rule
# on the form out there.
{
    my @media_inners;
    my $scan = $fresh_style;
    while ( $scan =~ /\@media[^{]*\(\s*max-width:\s*900px\s*\)\s*\{((?:[^{}]|\{[^{}]*\})*)\}/gs ) {
        push @media_inners, $1;
    }
    my ( $flex_column, $form_first, $guide_last ) = ( 0, 0, 0 );
    for my $inner (@media_inners) {
        for my $rule ( @{ _rules($inner) } ) {
            my ( $selector, $body ) = @$rule;
            $flex_column = 1
              if $selector =~ /\.editor-workspace\s*$/
              && $body =~ /display:\s*flex/
              && $body =~ /flex-direction:\s*column/;
            $form_first = 1
              if $selector =~ /\.editor-workspace\s+form\s*$/
              && $body =~ /order:\s*-1\b/;
            $guide_last = 1
              if $selector =~ /\.editor-guide\s*$/
              && $body =~ /order:\s*1\b/;
        }
    }
    ok( $flex_column,
        'inside the 900px fold the workspace stacks as a flex column' );
    ok( $form_first,
        'inside the 900px fold the editing column stacks first (the form takes order -1)' );
    ok( $guide_last,
        'inside the 900px fold the guidance stacks last (the guide takes order 1)' );

    my $desktop = $fresh_style;
    $desktop =~ s/\@media[^{]*\(\s*max-width:\s*900px\s*\)\s*\{(?:[^{}]|\{[^{}]*\})*\}//gs;
    my $form_order_outside = 0;
    for my $rule ( @{ _rules($desktop) } ) {
        $form_order_outside = 1
          if $rule->[0] =~ /\.editor-workspace\s+form\s*$/
          && $rule->[1] =~ /order\s*:/;
    }
    ok( !$form_order_outside,
        'outside the fold the editing column carries no order rule (desktop unchanged)' );
}

# The header bar: an element at the head of the page, before the
# workspace, carrying the page's title.
{
    my $bar = 0;
    if ( $fresh_body =~ /<(header|[a-z0-9]+)\b[^>]*(?:class="[^"]*(?:topbar|header)[^"]*"|role="banner")[^>]*>(.*?)<\/\1>/is ) {
        my $inner = $2;
        $inner =~ s/<[^>]+>/ /g;
        $bar = 1 if $inner =~ /Developer Dashboard/;
    }
    ok( $bar, 'a header bar at the head of the page carries the page title' );
}

# The state chips: every rail entry's state word stands inside a
# chip element of its own, standing right after the entry's name
# element in the markup.
{
    my $rail = _rail($fresh_text);
    ok( defined $rail, 'the rail stands on the fresh page' );
    my %chip_words_for = (
        TITLE    => ['present'],
        ICON     => ['missing'],
        HEAD     => ['missing'],
        BOOKMARK => ['missing'],
        NOTE     => ['missing'],
        STASH    => [ 'present', 'empty' ],
        HTML     => ['missing'],
        CODE1    => ['missing'],
    );
    for my $name (qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1)) {
        my $chip_text;
        if ( $fresh_body =~ />\s*\Q$name\E\s*<\/[a-z0-9]+>\s*<(?:span|em|b|i|small|strong)\b[^>]*>([^<]*)<\//is ) {
            $chip_text = $1;
        }
        my @words = @{ $chip_words_for{$name} };
        my $carries = defined $chip_text && !grep { $chip_text !~ /\b\Q$_\E\b/i } @words;
        ok( $carries,
            "the $name entry carries its state word (@words) inside its chip element" );
    }
}

# The introduction card: a statement of the starting point stands
# in the centre - after the rail, before the guidance - ahead of
# the centre's own add controls.
{
    my $rail = _rail($fresh_text);
    my $tab  = _chain( $fresh_text, [qw(TITLE BOOKMARK NOTE STASH HTML CODE1 CODE2)] );
    my $intro_at;
    if ( defined $rail && defined $tab ) {
        my $centre = substr( $fresh_text, $rail->{end}, $tab->[0][1] - $rail->{end} );
        if ( $centre =~ /(TITLE[^.]*STASH|STASH[^.]*TITLE)/ ) {
            my $stmt = $1;
            $intro_at = $rail->{end} + $-[0]
              if $stmt =~ /only|two/i || $centre =~ /\bonly\b[^.]*\b(?:TITLE|STASH)\b/i;
        }
    }
    ok( defined $intro_at,
        'the introduction card in the centre states the starting point (TITLE and STASH only)' );
    my $add_at = index( $fresh_text, 'Add a HEAD block here' );
    ok( defined $intro_at && $add_at >= 0 && $intro_at < $add_at,
        'the introduction card stands ahead of the centre block cards' );
}

# Issue 375: the welcome card closes by helping the user, not by
# narrating the design. The paragraph's facts stand - on a fresh
# install the page holds its title and an empty stash, with no
# content, browser or code sections yet - and its closing sentence
# is the one the ticket specifies, word for word, with no
# self-narrating claim about the view standing anywhere in it.
# The closing-sentence pin is scoped to the welcome paragraph
# itself (CodeRabbit nitpick on PR 412, adjudicated in): the
# sentence must follow the facts and end that paragraph, not
# merely appear somewhere on the fetched page. Issue 526 moves
# the closing itself: the centre holds HEAD, HTML and CODE1
# only, so the welcome names those below and ICON, BOOKMARK
# and NOTE in the list on the left (the structural premises
# stand in t/1141).
{
    my $facts =
        'On a fresh install the blank editor contains only two blocks: '
      . 'a TITLE block and an empty STASH block. '
      . 'There is no HEAD, HTML or CODE1 block yet.';
    ok( index( $fresh_text, $facts ) >= 0,
        'the welcome card states the fresh install facts (TITLE and an empty STASH only)' );
    my $sentence =
        'HEAD, HTML and CODE1 are shown below in place, so you can '
      . 'add them in order. ICON, BOOKMARK and NOTE are in the section list.';
    ok( $fresh =~ /<p>\Q$facts\E \Q$sentence\E<\/p>/,
        'the welcome paragraph closes with the specified sentence, word for word, at its end' );
    ok( index( $fresh_text, 'This view shows that starting point honestly' ) < 0,
        'the welcome card carries no self-narrating claim about the view' );
}

# The restyle covers the editor on a saved page too.
my ( $saved_status, $saved ) = _get('/app/workspacepage/edit');
is( $saved_status, 200, 'the saved page opens in the editor' );
my ( undef, undef, $saved_style, undef ) = _reduce($saved);
my $saved_rules = _rules($saved_style);
ok( _rule_pairs( $saved_rules, 'background', '#1f2f42' ),
    'the rail stands on the mock dark ground on the saved page too' );
ok( _rule_pairs( $saved_rules, 'background', '#16212e' ),
    'the header bar stands on the mock dark ground on the saved page too' );

# Issue 380: the guidance panel speaks in the page's own form.
# On an existing page its heading reads This page and its summary
# names the page's blocks - the counts, the present list and the
# missing list computed from the page as it stands. The saved
# fixture stands at the mock's state: seven blocks present, ICON
# and HEAD not created yet. On the fresh page the panel keeps its
# fresh-install voice entire.
{
    ok( index( $saved, '<h2>This page</h2>' ) >= 0,
        'the guidance panel on an existing page is headed This page' );
    ok( index( $saved, '<h2>Getting started</h2>' ) < 0,
        'the guidance panel on an existing page drops the fresh-install heading' );
    ok( index( $saved,
            '<strong>On this page:</strong> 7 blocks present (TITLE, BOOKMARK, NOTE, STASH, HTML, CODE1 and CODE2). ICON and HEAD are not created yet.' ) >= 0,
        'the guidance summary on an existing page names the present and missing blocks' );
    ok( index( $saved, 'Your starting point' ) < 0,
        'the guidance summary on an existing page drops the starting point voice' );
    ok( index( $fresh, '<h2>Getting started</h2>' ) >= 0,
        'the guidance panel on a fresh install keeps its Getting started heading' );
    ok( index( $fresh,
            '<strong>Your starting point:</strong> 2 blocks present (TITLE and STASH). ICON, HEAD, BOOKMARK, NOTE, HTML and CODE1 are not created yet.' ) >= 0,
        'the guidance summary on a fresh install keeps its starting point text' );
}

done_testing();

__END__

=head1 NAME

t/1107-editor-workspace-restyle.t - the Editor Workspace restyled to the chosen Proposal 1 design

=head1 PURPOSE

Pins issue 309: the Editor Workspace page built by issue 303 is
restyled to the chosen Proposal 1 mock - the dark rail and header
bar, the state chips, the introduction card, the compact block
cards and the guidance panel's presentation - as a presentation
change only, with the workspace's behaviour untouched.

=head1 WHY IT EXISTS

Issue 303 delivered the workspace's structure in the editor's
plain styling, and Michael's comparison of the built page against
the mock ruled it totally different: the mock's visual design had
never been a requirement of the build. This file pins that design
in a checkable shape - the mock's palette standing in the page's
styling in the pairings the design gives them, its layout widths
and fold breakpoint, and the design's structural pieces standing
in the markup - so the restyle is held to the design of record
while the screenshot comparison with Michael gates the look
itself.

=head1 WHEN TO USE

Run this file when changing the editor page's styling or markup
presentation in Web/App.pm (the edit view, the blank editor
response, the workspace rail, centre and guidance panel), or when
the Proposal 1 design of record changes.

=head1 HOW TO USE

Run it under prove from the repository root:

  prove -Ilib -Iblib/lib -Iblib/arch t/1107-editor-workspace-restyle.t

The file builds its own fixture home, serves the blank editor at
the root route, reads the served document's inline stylesheet as
rules and checks the design's palette pairings and layout values
against them, checks the header bar, the entries' chip elements
and the introduction card in the markup and text, then opens a
saved page in the editor and checks the styling stands there too.

=head1 WHAT USES IT

The release metadata suite (t/15) requires the full POD heads this
file carries. The workspace's behaviour is pinned by t/1106,
which must pass unchanged beside this file; the neighbouring
editor and web suites (t/137, t/101, t/1090) cover the adjacent
surfaces.

=head1 EXAMPLES

Example: on the blank page the rail stands on the mock's dark
ground with each entry's state word inside its chip element, the
missing sections' cards are dashed in the accent on the pale
ground, the selected entry is highlighted in the accent, and the
introduction card at the head of the centre states that the page
holds TITLE and an empty STASH and nothing else yet.

=cut
