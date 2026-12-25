# Issue 698 pins: a missing named page says it does not exist
# yet, and create-by-URL stands exactly.
#
# RED on master 0436d44e, by design: an unknown /app/<id> and
# its /edit open the blank template under "Editing this page /
# This page already holds its own blocks", because
# _missing_named_page_response carries no missing state and the
# intro infers existence from template blocks. The ruled intro
# is exact apart from the canonical address: percent-encoded
# once, segment by segment (the _saved_page_href spelling),
# HTML-escaped, no query, token or filesystem path.
#
# Mapped on evidence before pinning (20 Dec 2026):
# - A GET creates nothing: the dashboards tree is byte-identical
#   after every missing GET below, judged from the store.
# - The first action that creates the page is any instruction
#   POST the editor sends: blur autosave (even the unchanged
#   template, server side), Save page, and Play each write the
#   file. So "save this page to create it here" is true only
#   because autosave and Play are saves too; the guide beside
#   it already says edits save automatically. Named to Ryan,
#   wording ruled exact, not quietly changed here.
# - Nested missing: /app/team/page/edit opens the editor, but
#   the bare nested /app/team/page is 404 today. Routing is
#   kept exactly, so nested is pinned through /edit and the
#   bare 404 is pinned unchanged, never widened in passing.
# - Guide and rail: the guide says "This page / On this page:
#   3 blocks present" for the template. That is the editor's
#   blocks, not a saved page, but beside the new intro it can
#   still read as existence. Named to Ryan as more than the
#   intro; no guide wording is gated here without his word.
# - 661 landed after these pins: reserved and invalid page ids,
#   < > and the double quote among them, are refused 400
#   everywhere. The script-shaped and quote cells were de-staled
#   20 Dec 2026, strengthened not deleted: refusal 400, no
#   editor, no missing claim, nothing created, so the XSS-shaped
#   id is judged on the refusal road. 625 (mojibake bookmarks)
#   is still not in master; its composition is owed at the gate.
# - NFD address, named not gated (Ryan, 20 Dec 2026): a missing
#   NFD intro shows the NFD address while a 661 save stores NFC.
#   The URL still resolves through canonicalisation and nothing
#   is lost, so no cell pins a canonical NFC address this round.
#
# GREEN controls beside the reds: real saved and skill pages
# keep Editing this page word for word, blank root keeps its
# 671 scope wording, editor-disabled unknown is 404, an outsider
# is 401, missing source is 404 (658), and a non-ASCII nav
# id stands exact on the missing page (659).

use strict;
use warnings;

use Encode qw(decode encode FB_CROAK LEAVE_SRC);
use File::Find ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use URI::Escape qw(uri_escape uri_unescape);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib "$Bin/lib";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

delete @ENV{ grep { /^DEVELOPER_DASHBOARD_/ } keys %ENV };
my $home = tempdir( CLEANUP => 1 );
$ENV{HOME} = $home;
chdir $home or die "chdir $home: $!";
my $is_windows = $^O eq 'MSWin32';
diag "698 rig leg: $^O";

my $zh  = "\x{4E2D}\x{6587}";
my $sep = ':' . ( '-' x 80 ) . ':';

sub write_bytes {
    my ( $path, $content ) = @_;
    my ( undef, $dir, undef ) = File::Spec->splitpath($path);
    make_path($dir) if $dir;
    open my $fh, '>', $path or die "write $path: $!";
    binmode $fh;
    print {$fh} $content;
    close $fh or die "close $path: $!";
}

sub as_text {
    my ($s) = @_;
    $s //= '';
    return $s if utf8::is_utf8($s);
    return eval { decode( 'UTF-8', $s, FB_CROAK | LEAVE_SRC ) } // $s;
}

sub count_of {
    my ( $haystack, $needle ) = @_;
    return scalar( () = $haystack =~ /\Q$needle\E/g );
}

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config   => $config,
    pages    => $store,
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
my $root = $paths->dashboards_root;
make_path($root);

sub request {
    my (%args) = @_;
    my $r = eval {
        $app->handle(
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1' },
            %args,
        );
    };
    return [ 'DIED', '', $@ // '' ] if !$r;
    my $body = $r->[2];
    if ( ref($body) eq 'HASH' && ref( $body->{stream} ) eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return [ $r->[0], $r->[1], as_text( $body // '' ), $r->[3] || {} ];
}

sub tree {
    my %seen;
    File::Find::find(
        { no_chdir => 1, wanted => sub {
            return if !-f $_;
            open my $fh, '<', $_ or die "read $_: $!";
            binmode $fh;
            local $/;
            $seen{ substr( $_, length $root ) } = <$fh> // '';
            close $fh;
        } }, $root );
    return \%seen;
}

sub intro_of {
    my ($body) = @_;
    return $body =~ m{<section class="editor-intro">(.*?)</section>}s ? $1 : undef;
}

# Issue 725, Elif attack round: same text-node judgement as
# t/1257, kept in step by hand.
# Words are judged on text nodes the user can see (Elif attack,
# 20 Dec 2026): script, style, head, template, comments, tags and
# their attributes, and hidden elements (hidden attribute or
# class, aria-hidden, display:none, visibility:hidden) carry no
# words here. A hidden div plus a title attribute plus a comment
# passed the old script/style-only strip whole. Plain text and
# JSON refusals pass through untouched; entities are decoded so
# an honest can&#39;t still reads as can't.
sub visible725 {
    my ($body) = @_;
    $body //= '';
    $body =~ s{<!--.*?-->}{}gs;
    my %void = map { $_ => 1 }
      qw(area base br col embed hr img input link meta param source track wbr);
    my ( $out, @hidden ) = ( '' );
    while ( $body =~ /\G(?:([^<]+)|<(\/?)([A-Za-z][\w:-]*)((?:[^>"']|"[^"]*"|'[^']*')*?)(\/?)>|<[^>]*>)/gs ) {
        if ( defined $1 ) { $out .= $1 if !@hidden; next }
        $out .= ' ' if !@hidden;
        next if !defined $3;
        my ( $close, $tag, $attrs, $self ) = ( $2, lc $3, $4 // '', $5 );
        if ($close) {
            if ( grep { $_ eq $tag } @hidden ) {
                pop @hidden while @hidden && $hidden[-1] ne $tag;
                pop @hidden;
            }
            next;
        }
        next if $void{$tag} || $self;
        push @hidden, $tag
          if @hidden
          || $tag =~ /\A(?:script|style|head|template|noscript)\z/
          || $attrs =~ /(?:\A|\s)hidden(?:\s|=|\z)/i
          || $attrs =~ /aria-hidden\s*=\s*["']?true/i
          || $attrs =~ /(?:display\s*:\s*none|visibility\s*:\s*hidden)/i
          || $attrs =~ /class\s*=\s*"[^"]*\bhidden\b[^"]*"/i;
    }
    $out =~ s/&#(\d+);/chr $1/ge;
    $out =~ s/&#x([0-9a-fA-F]+);/chr hex $1/ge;
    $out =~ s/&nbsp;/ /g; $out =~ s/&apos;/'/g; $out =~ s/&quot;/"/g;
    $out =~ s/&lt;/</g;   $out =~ s/&gt;/>/g;   $out =~ s/&amp;/&/g;
    return $out;
}
# The blank template as a template, never the bare phrase: a
# truthful "not a Blank page" sentence must not red, while the
# served instruction (HTML: then Blank page) must.
sub blank_template725 {
    my ($body) = @_;
    return visible725($body) =~ /HTML:\s+Blank page\b/ ? 1 : 0;
}
sub uneditable725 {
    my ($body) = @_;
    my $v = visible725($body);
    return $v =~ /(?:cannot|can not|can't|not editable|uneditable|not a saved page)/i
      && $v =~ /(?:stands|standing|exists|already|bookmark)/i;
}

sub source_of {
    my ($body) = @_;
    return undef if $body !~ m{<textarea class="instruction-source"[^>]*>(.*?)</textarea>}s;
    my $v = $1;
    $v =~ s/&lt;/</g; $v =~ s/&gt;/>/g; $v =~ s/&quot;/"/g; $v =~ s/&#39;/'/g; $v =~ s/&amp;/&/g;
    return $v;
}
sub action_of {
    my ($body) = @_;
    return $body =~ m{<form method="post" action="([^"]*)" id="instruction-form">} ? $1 : undef;
}

my $HEADING = '<h1>This page does not exist yet</h1>';
sub expected_intro {
    my ($address) = @_;
    return $HEADING
      . "<p>No page is saved at $address. This is a blank starting point for that address. "
      . 'Check the address if you expected an existing page; save this page to create it here.</p>';
}
my $EXISTING = '<h1>Editing this page</h1>'
  . '<p>This page already holds its own blocks. They stand below in the order they are emitted, '
  . 'and the section list carries the state of every section up to CODE9999, on the page or not.</p>';

# A real saved page, a skill, and (POSIX) a non-ASCII nav
# fragment, staged before any missing GET so the tree snapshot
# judges only what the GETs do.
$store->save_page( Developer::Dashboard::PageDocument->from_instruction(
    "TITLE: Real698\n$sep\nBOOKMARK: real698\n$sep\nHTML: <p>REAL698</p>\n" ) );
my $skill_dir = File::Spec->catdir( $home, '.developer-dashboard',
    'skills', 'skill698', 'dashboards' );
write_bytes( "$skill_dir/index",
    "TITLE: S698\n$sep\nBOOKMARK: skill698/index\n$sep\nHTML: <p>SK698</p>\n" );
write_bytes( $root . '/nav/' . encode( 'UTF-8', "$zh-lit698.tt" ),
    encode( 'UTF-8', "<span>NAV698 $zh</span>\n" ) ) if !$is_windows;

my $before = tree();

# --- The missing intro, exact, every address shape -------------
my @missing = (
    [ 'unknown bare',        '/app/typoedpage',            '/app/typoedpage' ],
    [ 'unknown edit',        '/app/typoedpage/edit',       '/app/typoedpage' ],
    [ 'nested edit',         '/app/team/sub/page698/edit', '/app/team/sub/page698' ],
    [ 'space id',            '/app/my page698',            '/app/my%20page698' ],
    [ 'hash id',             '/app/a#b698',                '/app/a%23b698' ],
    [ 'ampersand id',        '/app/a&b698',                '/app/a%26b698' ],
    [ 'literal percent id',  '/app/a%20b698',              '/app/a%2520b698' ],
    [ 'non-ASCII id',        '/app/' . encode( 'UTF-8', $zh . '698' ),
                                                         '/app/%E4%B8%AD%E6%96%87698' ],
);
my %served;
for my $case (@missing) {
    my ( $name, $path, $address ) = @$case;
    my $r = request( path => $path );
    $served{$name} = $r;
    is( $r->[0], 200, "698 premise: $name opens the editor 200, create-by-URL kept" );
    my $intro = intro_of( $r->[2] );
    ok( defined $intro && length $intro,
        "698 premise: $name carries an intro card, so the exact cell cannot pass on empty output" );
    is( $intro, expected_intro($address),
        "698: $name intro is the ruled heading and paragraph exact, canonical address $address encoded once" )
      or diag 'served intro: ' . ( $intro // '<none>' );
    # Whole body, not first match (Sana attack): JS checked first -
    # on master Editing/already each stand exactly once, in the
    # intro alone, so zero whole-body cannot false-red a script
    # string. A duplicate old intro after a correct one reds.
    is_deeply(
        { sections => count_of( $r->[2], '<section class="editor-intro">' ),
          heading  => count_of( $r->[2], $HEADING ),
          para     => count_of( $r->[2], substr( expected_intro($address), length $HEADING ) ),
          editing  => count_of( $r->[2], 'Editing this page' ),
          already  => count_of( $r->[2], 'already holds its own blocks' ) },
        { sections => 1, heading => 1, para => 1, editing => 0, already => 0 },
        "698: $name one intro section, ruled words once whole body, old claims zero whole body" );
}

# --- Invalid ids refused, never a missing editor (661) ---------
# < > and the double quote are refused 400 everywhere, so these
# addresses open no editor and carry no missing or existing
# claim. The tree snapshot below judges that the GETs created
# nothing. XSS-shaped coverage stands here, on the refusal.
for my $case (
    [ 'script-shaped id', '/app/<script>alert698' ],
    [ 'script-shaped edit', '/app/<script>alert698/edit' ],
    [ 'less-than id',     '/app/a<b698' ],
    [ 'greater-than id',  '/app/a>b698' ],
    [ 'quote id',         '/app/a"b698' ],
    [ 'quote edit',       '/app/a"b698/edit' ],
  )
{
    my ( $name, $path ) = @$case;
    my $r = request( path => $path );
    is_deeply(
        [ $r->[0], $r->[1], $r->[2] ],
        [ 400, 'text/plain; charset=utf-8', "Invalid page id\n" ],
        "698/661: $name refusal exact whole, status, text/plain and fixed body, so no id reflection in any spelling can green" );
    is_deeply(
        { intro    => count_of( $r->[2], '<section class="editor-intro">' ),
          heading  => count_of( $r->[2], 'This page does not exist yet' ),
          missing  => count_of( $r->[2], 'No page is saved at' ),
          create   => count_of( $r->[2], 'save this page to create it' ),
          editing  => count_of( $r->[2], 'Editing this page' ),
          form     => count_of( $r->[2], 'id="instruction-form"' ),
          breakout => count_of( $r->[2], '<script>alert698' ) },
        { intro => 0, heading => 0, missing => 0, create => 0,
          editing => 0, form => 0, breakout => 0 },
        "698/661: $name carries no editor, no missing claim, no save-to-create invitation, no script breakout" );
}

my $typo = $served{'unknown bare'}[2];
my ($guide) = $typo =~ m{(<aside class="editor-guide">.*?</aside>)}s;
like( $guide // '', qr{^<aside class="editor-guide"><h2>This page</h2><p class="editor-guide-check"><strong>On this page:</strong> 3 blocks present \(TITLE, BOOKMARK and HTML\)\. ICON, HEAD, NOTE, STASH and CODE1 are not created yet\.</p>},
    '698: guide summary exact for the blank template' );
is_deeply(
    { editing => count_of( $guide // '', 'Editing this page' ),
      already => count_of( $guide // '', 'already holds' ),
      saved   => count_of( $guide // '', 'saved page' ),
      existing => count_of( $guide // '', 'existing page' ) },
    { editing => 0, already => 0, saved => 0, existing => 0 },
    '698: guide claims no saved or existing page' );
# Requirement 4 whole: served instruction exact, so dropping
# TITLE, BOOKMARK or HTML, or changing any, reds.
for my $case (
    [ 'flat', $typo, '/app/typoedpage' ],
    [ 'nested', $served{'nested edit'}[2], '/app/team/sub/page698' ],
    [ 'non-ASCII', $served{'non-ASCII id'}[2], "/app/${zh}698" ],
  )
{
    my ( $name, $body, $bookmark ) = @$case;
    is( source_of($body),
        "TITLE: Developer Dashboard\n$sep\nBOOKMARK: $bookmark\n$sep\nHTML:\n\nBlank page\n",
        "698: $name served template TITLE/BOOKMARK/HTML exact whole" );
    my $play = $name eq 'non-ASCII' ? '/app/%E4%B8%AD%E6%96%87698' : $bookmark;
    like( $body,
        qr{<header class="editor-topbar"><div><strong>Developer Dashboard</strong><span>- New page</span></div><div class="editor-topbar-actions"><button type="button" class="chrome-button" id="play-button" data-play-url="\Q$play\E" title="Open the rendered page" aria-label="Open the rendered page">Play</button><button type="button" id="editor-save-button">Save page</button>},
        "698: $name topbar New page plus Play/Save shape exact" );
    is( count_of( $body, '<header class="editor-topbar">' ), 1,
        "698: $name one bar only, no separate phone bar to contradict it" );
}
like( $typo, qr{\@media \(max-width: 900px\)\s*\{\s*(?:\:root\s*\{\s*--editor-topbar-height:\s*90px\s*;\s*\}\s*)?\.editor-workspace \{ grid-template-columns: minmax\(0, 1fr\); \}\s*\.editor-workspace \{ display: flex; flex-direction: column; \}\s*\.editor-workspace form \{ order: -1; \}\s*\.editor-workspace \.editor-guide \{ order: 1; \}\s*\}},
    '698: phone-width layout unchanged, same topbar above the form' );

# Query, token and filesystem path never shown.
my $q = request( path => '/app/typoedpage', query => 'token=SECRET698&extra=11' );
is( intro_of( $q->[2] ), expected_intro('/app/typoedpage'),
    '698: a query beside the address changes no word of the intro' );
is( count_of( $q->[2], 'SECRET698' ), 0, '698: the token is shown nowhere' );
is( count_of( $q->[2], $home ), 0, '698: no absolute filesystem path is shown' );

# Template, form and carriers unchanged, judged not present alone.
like( $typo, qr{<form method="post" action="/app/typoedpage/edit" id="instruction-form">},
    '698: the form still posts to the named edit road' );
is( count_of( $typo, 'BOOKMARK: /app/typoedpage' ), 2,
    '698: the template BOOKMARK names the address in source and overlay, no other spelling' );
ok( index( $typo, 'Blank page' ) >= 0 && index( $typo, 'Save page' ) >= 0,
    '698: Blank page template and Save page stand' );
like( $typo, qr{data-play-url="/app/typoedpage"},
    '698: Play still names the named page' );

# Routing kept exactly around it.
is( request( path => '/app/team/sub/page698' )->[0], 404,
    '698: bare nested missing stays 404 as today, routing not widened' );
is( request( path => '/app/typoedpage/source' )->[0], 404,
    '698/658: missing source is 404, no inert surface invented' );
my $render = request( path => '/app/typoedpage', query => 'dd_render=1' );
is( intro_of( $render->[2] ), expected_intro('/app/typoedpage'),
    '698/658: the render marker on a missing page still opens the missing editor, nothing executed or rendered as saved' );

SKIP: {
    skip '659 nav filename cells: Perl readdir bytes on Windows are not wide-API truth (issue 661); this skip is not a pass', 3
      if $is_windows;
    my $rendered = request( path => '/app/real698' )->[2];
    is( count_of( $typo, 'data-nav-id=' ), 0,
        '698/659: the editor carries no nav at all, so no nav id can contradict the missing intro' );
    is( count_of( $rendered, "NAV698 $zh" ), 1,
        '698/659 premise: the non-ASCII nav body stands exact on a rendered page' );
    my @ids = ( $rendered =~ /data-nav-id="([^"]*)"/g );
    is( scalar( grep { $_ eq "nav/$zh-lit698.tt" } @ids ), 1,
        '698/659: its data-nav-id is exact once, never mojibake' );
}

is_deeply( tree(), $before,
    '698: every missing GET above stored nothing, the dashboards tree byte-identical in the store' );

# --- Controls: existing words word for word ---------------------
is( intro_of( request( path => '/app/real698/edit' )->[2] ), $EXISTING,
    '698 control: a real saved page keeps Editing this page word for word' );
is( intro_of( request( path => '/app/skill698/edit' )->[2] ), $EXISTING,
    '698 control: a skill page keeps Editing this page word for word' );
my $root_intro = intro_of( request( path => '/' )->[2] ) // '';
is( $root_intro,
    '<h1>Start a new page - here is what you actually have</h1>'
      . '<p>This blank editor contains only two blocks: a TITLE block and an empty STASH block. '
      . 'There is no HEAD, HTML or CODE1 block yet. HEAD, HTML and CODE1 are shown below in place, '
      . 'so you can add them in order. ICON, BOOKMARK and NOTE are in the section list.</p>',
    '698 control: blank root keeps the exact whole 671 card, never the missing words' );
is( count_of( $root_intro, 'does not exist yet' ), 0,
    '698 control: blank root is not called missing' );
is( request( path => '/app/typoedpage', remote_addr => '192.168.1.50' )->[0], 401,
    '698 control: an outsider without a session is 401 before any editor (admin is the loopback cells; authenticated helper guards stand in neighbours)' );

$config->save_global_web_settings( no_editor => 1 );
my $disabled = request( path => '/app/typoedpage' );
is( $disabled->[0], 404, '698 control: editor-disabled unknown stays 404' );
is( count_of( $disabled->[2], 'does not exist yet' ), 0,
    '698 control: no editor intro leaks through the disabled road' );
$config->save_global_web_settings( no_editor => 0 );
is( request( path => '/app/typoedpage' )->[0], 200,
    '698 premise: the editor is back before the creation cells' );

# --- Which first action creates the page ------------------------
sub template_for {
    my ($id) = @_;
    return "TITLE: Developer Dashboard\n$sep\nBOOKMARK: /app/$id\n$sep\nHTML:\n\nBlank page\n";
}
sub post_instruction {
    my ( $path, $query, %fields ) = @_;
    my $body = join '&',
      map { uri_escape($_) . '=' . uri_escape( utf8::is_utf8( $fields{$_} ) ? encode( 'UTF-8', $fields{$_} ) : $fields{$_} ) } sort keys %fields;
    return request( method => 'POST', path => $path,
        ( $query ? ( query => $query ) : () ), body => $body );
}

for my $case (
    [ 'blur autosave', 'auto698', sub {
        post_instruction( '/app/auto698/edit', undef,
            mode => 'edit', dd_autosave => 1, instruction => template_for('auto698') ) } ],
    [ 'Save page', 'save698', sub {
        post_instruction( '/app/save698/edit', undef,
            mode => 'edit', instruction => template_for('save698') ) } ],
    [ 'Play', 'play698', sub {
        post_instruction( '/app/play698', 'dd_play=1',
            mode => 'render', instruction => template_for('play698') ) } ],
  )
{
    my ( $name, $id, $act ) = @$case;
    ok( !-e "$root/$id", "698 premise: $id is not on disk before $name" );
    my $r = $act->();
    is( $r->[0], 200, "698: $name answers 200" );
    ok( -e "$root/$id",
        "698: $name is a first action that creates the page on disk, so the wording claims no narrower moment" );
    is( intro_of( request( path => "/app/$id/edit" )->[2] ), $EXISTING,
        "698: reopening after $name says Editing this page word for word" );
}

# --- Creation from the served road itself -----------------------
# GET the missing editor, post its own served source to its own
# served form action (percent-decoded once, as PATH_INFO is),
# so a served BOOKMARK or action break for nested/non-ASCII reds.
for my $case (
    [ 'nested', '/app/team/made698/edit', "$root/team/made698" ],
    [ 'non-ASCII', '/app/' . encode( 'UTF-8', $zh . 'made698' ) . '/edit',
      $root . '/' . encode( 'UTF-8', $zh . 'made698' ) ],
  )
{
    my ( $name, $edit, $disk ) = @$case;
  SKIP: {
    skip 'non-ASCII filename road on Windows is not wide-API truth here (661); not a pass', 6
      if $is_windows && $name eq 'non-ASCII';
    my $g = request( path => $edit );
    is( $g->[0], 200, "698 premise: $name missing editor served" );
    ok( !-e $disk, "698: $name GET itself created nothing in the store" );
    my ( $action, $source ) = ( action_of( $g->[2] ), source_of( $g->[2] ) );
    ok( defined $action && defined $source && length $source,
        "698 premise: $name served action and source stand" );
    my $r = post_instruction( uri_unescape( $action // '' ), undef,
        mode => 'edit', dd_autosave => 1, instruction => $source // '' );
    is( $r->[0], 200, "698: $name served-road autosave answers 200" );
    ok( -e $disk, "698: $name page created on disk at its own address" );
    is( intro_of( request( path => $edit )->[2] ), $EXISTING,
        "698: $name reopening says Editing this page word for word" );
  }
}

# --- Standing but not editable: never called missing -----------
# Ryan ruling, 20 Dec 2026, on the hostile read: the missing
# state stands only when nothing stands at that address. A raw
# bookmark or a corrupt saved entry has no editable document, so
# it reaches the same blank editor a missing page does, but it
# must never carry "This page does not exist yet", "No page is
# saved", or a save-to-create invitation - that invitation was
# 698's own, and following it autosaved the blank template over
# a standing raw bookmark. No new editor or refusal design here:
# the standing blank editor otherwise stands exactly as it did
# before 698, intro and template alike. The pre-existing road
# by which an editor POST can overwrite such an entry is named
# to Ryan for its own ticket, not silently expanded into 698;
# these cells judge GETs only and prove the entry byte-identical
# after them.
sub slurp_bytes {
    my ($path) = @_;
    open my $fh, '<', $path or return undef;
    binmode $fh;
    local $/;
    return <$fh> // '';
}
my @standing = (
    [ 'raw external bookmark', 'raw698', "https://example.com/keep698\n",
      '/app/raw698/edit', '/app/raw698' ],
    [ 'raw internal bookmark', 'rawin698', "/app/real698\n",
      '/app/rawin698/edit', '/app/rawin698' ],
    [ 'corrupt saved entry', 'corrupt698', "CORRUPT698 {{{ no sections here\n",
      '/app/corrupt698/edit', '/app/corrupt698' ],
    [ 'entry truncated to empty', 'empty698', '',
      '/app/empty698/edit', '/app/empty698' ],
    [ 'nested raw bookmark', 'team/rawdeep698', "https://example.com/deep698\n",
      '/app/team/rawdeep698/edit', '/app/team/rawdeep698' ],
    [ 'non-ASCII raw bookmark', encode( 'UTF-8', $zh . 'raw698' ),
      "https://example.com/zh698\n",
      '/app/' . encode( 'UTF-8', $zh . 'raw698' ) . '/edit', "/app/${zh}raw698" ],
);
for my $case (@standing) {
    my ( $name, $id, $content, $edit, $bookmark ) = @$case;
  SKIP: {
    skip 'non-ASCII filename road on Windows is not wide-API truth here (661); not a pass', 6
      if $is_windows && $name eq 'non-ASCII raw bookmark';
    write_bytes( "$root/$id", $content );
    is( slurp_bytes("$root/$id"), $content,
        "698 premise: $name stands on disk byte exact before the editor" );
    my $r = request( path => $edit );
    # Issue 725 moved this road: the standing blank editor 698
    # left standing is the destruction 725 closes. The edit road
    # now tells the truth, 200 or 409, and offers no saveable
    # blank; the 698 judgement that stands is never missing.
    ok( $r->[0] == 200 || $r->[0] == 409,
        "698/725: $name editor answers 200 or 409, never a 404 or a fault" );
    ok( uneditable725( $r->[2] ),
        "698/725: $name is named standing and uneditable in visible words" )
      or diag 'served: ' . substr( visible725( $r->[2] ) =~ s/\s+/ /gr, 0, 240 );
    is_deeply(
        { heading => count_of( $r->[2], 'This page does not exist yet' ),
          saved   => count_of( $r->[2], 'No page is saved' ),
          invite  => count_of( $r->[2], 'save this page to create it' ),
          blank   => count_of( $r->[2], 'blank starting point for that address' ) },
        { heading => 0, saved => 0, invite => 0, blank => 0 },
        "698: $name carries no missing claim and no save-to-create invitation anywhere whole body" );
    is_deeply(
        { form => index( $r->[2], 'id="instruction-form"' ) >= 0 ? 1 : 0,
          blank => blank_template725( $r->[2] ),
          blocks => count_of( $r->[2], 'already holds its own blocks' ) },
        { form => 0, blank => 0, blocks => 0 },
        "698/725: $name offers no saveable blank and no existing-blocks claim" );
    is( slurp_bytes("$root/$id"), $content,
        "698: $name GET stored nothing, the standing entry byte-identical after" );
  }
}
is( request( path => '/app/raw698' )->[0], 302,
    '698 premise: the raw external bookmark truly stands, its bare road still forwards 302' );
# Proportion: standing entries beside it must not make a
# genuinely missing neighbour existing.
is( intro_of( request( path => '/app/team/gone698/edit' )->[2] ),
    expected_intro('/app/team/gone698'),
    '698: a genuinely missing page beside a standing raw bookmark still says so exact' );

# Standing skill through its bookmarks alias (Sana attack): the
# editable resolution does not load the alias, so it reaches the
# blank editor, but a page truly stands there - the product's
# own standing check and the bare road both say so. A fix keyed
# to saved entries alone greens every cell above and leaves the
# alias told missing with a save-to-create invitation, so the
# class is pinned, not the instance. Directory-only ids are
# Ryan's call, 20 Dec 2026: no page stands, missing is true,
# out of 698 and named separate, no save redesign here.
write_bytes( "$skill_dir/deep698",
    "TITLE: D698\n$sep\nBOOKMARK: skill698/deep698\n$sep\nHTML: <p>DEEP698</p>\n" );
for my $case (
    [ 'skill alias index', 'index',   'SK698',   "TITLE: S698\n$sep\nBOOKMARK: skill698/index\n$sep\nHTML: <p>SK698</p>\n" ],
    [ 'skill alias page',  'deep698', 'DEEP698', "TITLE: D698\n$sep\nBOOKMARK: skill698/deep698\n$sep\nHTML: <p>DEEP698</p>\n" ],
) {
    my ( $name, $page, $marker, $content ) = @$case;
    my $bare = request( path => "/app/skill698/bookmarks/$page" );
    is( $bare->[0], 200, "698 premise: $name bare road stands 200" );
    ok( index( $bare->[2], $marker ) >= 0,
        "698 premise: $name bare road serves its own $marker, a page truly stands" );
    my $r = request( path => "/app/skill698/bookmarks/$page/edit" );
    # Issue 725 moved this road: the standing blank editor 698
    # left standing is the destruction 725 closes. The edit road
    # now tells the truth, 200 or 409, and offers no saveable
    # blank; the 698 judgement that stands is never missing.
    ok( $r->[0] == 200 || $r->[0] == 409,
        "698/725: $name editor answers 200 or 409, never a 404 or a fault" );
    ok( uneditable725( $r->[2] ),
        "698/725: $name is named standing and uneditable in visible words" )
      or diag 'served: ' . substr( visible725( $r->[2] ) =~ s/\s+/ /gr, 0, 240 );
    is_deeply(
        { heading => count_of( $r->[2], 'This page does not exist yet' ),
          saved   => count_of( $r->[2], 'No page is saved' ),
          invite  => count_of( $r->[2], 'save this page to create it' ),
          blank   => count_of( $r->[2], 'blank starting point for that address' ) },
        { heading => 0, saved => 0, invite => 0, blank => 0 },
        "698: $name carries no missing claim and no invitation anywhere whole body" );
    is_deeply(
        { form => index( $r->[2], 'id="instruction-form"' ) >= 0 ? 1 : 0,
          blank => blank_template725( $r->[2] ),
          blocks => count_of( $r->[2], 'already holds its own blocks' ) },
        { form => 0, blank => 0, blocks => 0 },
        "698/725: $name offers no saveable blank and no existing-blocks claim" );
    is( slurp_bytes("$skill_dir/$page"), $content,
        "698: $name GET stored nothing, the skill file byte-identical after" );
}
is( intro_of( request( path => '/app/skill698/bookmarks/gone698/edit' )->[2] ),
    expected_intro('/app/skill698/bookmarks/gone698'),
    '698: a genuinely missing alias page beside standing ones still says so exact' );

done_testing();

__END__

=head1 NAME

t/1251-issue698-missing-page.t - a missing named page says it
does not exist yet, create-by-URL exact

=head1 PURPOSE

Pin the ruled missing-page intro exact apart from the canonical
address, encoded once for nested, non-ASCII, space, hash,
ampersand and literal-percent ids, with no query, token or
filesystem path; hold invalid ids carrying less-than,
greater-than, the double quote or a script shape refused 400
exact whole, text/plain with the fixed Invalid page id body,
never a missing editor and never the id reflected; prove a
GET stores nothing from the store tree; map which first action creates the page
(blur autosave, Save and Play each do); and hold real saved,
skill, blank root, editor-disabled, helper, missing source and
bare nested roads unchanged; and hold standing raw, corrupt,
empty, nested, non-ASCII and skill bookmarks-alias entries
never called missing and
never invited to save-to-create, their pre-698 editor exact.

=head1 WHY IT EXISTS

A typo looked like data loss: the blank template stood under
"Editing this page / already holds its own blocks" because the
intro inferred existence from template blocks. Presence pins
would pass on the old claim beside a new one, so the intro is
judged whole and exact and the old claims counted at zero.

=head1 WHEN TO USE

When changing the missing named page response, the editor
intro or guide, saved page hrefs, create-by-URL routing,
autosave, Save or Play creation, or editor-disabled guards.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1251-issue698-missing-page.t

It stages its own temp home and drives the real handler in
process; no server, browser or network. The non-ASCII nav
filename cells are a named Windows skip, never a pass.

=head1 WHAT USES IT

The issue 698 TDD cycle: pins first, another pair attacks,
the developer implements with tests unchanged, the original
tester hostile-reads, Ada eyeball at least 99 percent on
desktop and phone at the final head (the phone after mock was
still owed when these pins were written), then proof and
reviewers.

=head1 EXAMPLES

Unknown /app/typoedpage says "This page does not exist yet"
with that address and stores nothing; blur autosave creates
it, and reopening says "Editing this page" word for word. A
Chinese id is shown percent-encoded once, and a script-shaped
id is refused 400 with the fixed plain-text body.

=cut
