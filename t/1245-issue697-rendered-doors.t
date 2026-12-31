# Issue 697 pins: the rendered page tells the truth with its
# links. Share is the rendered page, View Source is the real
# plain-text source, Edit is the editor, three distinct exact
# hrefs once each. Michael, 19 Dec 2026: "3A: Fix it - Share
# shares the page, View Source opens source, add Edit".
#
# Mapped live at master 611d39d1d (658 merged, PR719 paper;
# dispatch base 40018c5ef plus paper only, no chrome move).
# Not done: _page_route_urls and _decorate_skill_page_routes
# both spell source as /edit, and _top_chrome_html spells
# share as urls edit and emits no Edit link at all. Probed:
# saved, nested, encoded and skill renders all carry
# share-url and view-source-url both at /app/<id>/edit.
# Already true and pinned as controls, never to be traded
# for the fix: the source route exists plain-text and inert
# (658), the named editor has no chrome share or View Source
# and its Play is the render, a root save editor keeps the
# deliberate editor share, transient token doors are the
# token editor for both Share and View Source with no Edit
# (requirement 3: unchanged, any transient change needs its
# own ruling), no-editor hides Share and View Source whole
# (t/03, t/05, t/38 stand) and refuses edit and source 403,
# a helper keeps Logout and an admin has none, and a skill
# autosave still 409s with the disk unchanged, so an Edit
# link widens no privilege.
#
# Requirement 5 pins both encoded nested ids and an actual
# non-ASCII saved id. The page id is saved and rendered through
# the real store; all three percent-encoded doors are followed
# after one UTF-8 path decode, and reserved characters escape
# exactly once. This keeps the composition proof inside this
# ticket instead of relying on a separate route claim.
#
# Ada requirement 8: comment 7879665832 carries the desktop
# before and after mock (1280x1100); comment 7879989342 carries
# the phone after mock (390x844). These are design references,
# not a claim of a final-head eyeball comparison; the href pins
# do not depend on layout.
#
# Neighbouring pins quoting the old hrefs, to move in the
# same change where true (requirement 7): t/03 lines 1680,
# 1718 and 2135 (view-source at /edit), t/20 lines 79, 120
# and 376 (skill view-source at /edit; line 120 is a skill
# Play POST of typed text, whose source door is Ryan's call
# since the disk is not the typed page - not pinned here).
# t/1138 and t/131 quote the root editor share at /edit,
# which stands. This file changes no neighbour: the tester
# pins the contract, the implementation round moves them
# with reason or Ryan rules.
#
# Test number 1245, Ryan's renumber 20 Dec 2026 (1242-1244
# are 595), global re-check across master and open PRs before
# the move. Ruth's pin attack on 60e768cb looped back two
# mutant-proven faults, closed here: the transient door
# token is decoded and judged canonically to be the fixture
# page whole (render preparation adds an empty STASH) (gzip timestamps make byte equality the wrong judge;
# a wrong or other-page token reds), and the skill index
# face /app/<skill> (dashboards/index, single-segment id)
# carries its own doors and follows, so a slash-only source
# mutant reds.
#
# Every door cell judges exact href and count by id and
# label, never label presence, and the doors are followed:
# source and edit must answer their own shape with the
# counter +0 (CODE and template PERL both, 658), share must
# render +1, so a pretty href to a refusing or executing
# door reds. A query carrying a probe and a token word rides
# the saved render. Only a Share link whose final id segment
# after a slash is source or edit carries dd_render=1; bare IDs
# source and edit and all other Share URLs stay ordinary. Every
# source/Edit door remains query-free.

use strict;
use warnings;
use utf8;

use Encode qw(decode encode);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More tests => 385;
use URI::Escape qw(uri_escape uri_escape_utf8 uri_unescape);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib File::Spec->catdir( $Bin, 'lib' );

BEGIN {
    delete @ENV{ grep { /\A(?:DEVELOPER_DASHBOARD_|DD_TEST_)/ } keys %ENV };
    $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
}

use Developer::Dashboard::Auth;
use Developer::Dashboard::ActionRunner;
use Developer::Dashboard::Codec qw(decode_payload);
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageResolver;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $sep  = ':' . ( '-' x 80 ) . ':';
my $home = tempdir( CLEANUP => 1 );
$ENV{HOME}        = $home;
$ENV{USERPROFILE} = $home;
chdir $home or die "Unable to chdir to $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $actions  = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );
my $resolver = Developer::Dashboard::PageResolver->new(
    config => $config, pages => $store, paths => $paths, actions => $actions
);
my $app      = Developer::Dashboard::Web::App->new(
    auth => $auth, config => $config, pages => $store, resolver => $resolver, sessions => $sessions );

sub _counter { File::Spec->catfile( $home, "counter697-$_[0].txt" ) }

sub _spelled {
    my ($p) = @_;
    $p =~ s{\\}{/}g;
    $p =~ s/'/\\'/g;
    return $p;
}

sub _instruction {
    my ( $id, $tag ) = @_;
    my $c = _spelled( _counter($tag) );
    my @s = ("TITLE: Pin697 $tag");
    push @s, "BOOKMARK: $id" if defined $id;
    push @s,
        "HTML: <p>body697-$tag</p>"
      . "[% PERL %] open my \$t697, '>>', '$c'; print \$t697 'T'; close \$t697;"
      . " print 'tt697-' . (7*8) . '-$tag'; [% END %]";
    push @s,
      "CODE1: open my \$a697, '>>', '$c'; print \$a697 'A'; close \$a697;"
      . " print 'ran697-' . (6*7) . '-$tag';";
    return join( "\n$sep\n", @s ) . "\n";
}

sub _counts {
    my ($tag) = @_;
    my $text = '';
    if ( open my $fh, '<', _counter($tag) ) { local $/; $text = <$fh> // ''; close $fh; }
    return { A => scalar( () = $text =~ /A/g ), T => scalar( () = $text =~ /T/g ) };
}

sub _drain {
    my ($b) = @_;
    return $b // '' if ref($b) ne 'HASH' || ref( $b->{stream} ) ne 'CODE';
    my $out = '';
    $b->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

sub _req {
    my %args = @_;
    # Dancer supplies PATH_INFO as unflagged UTF-8 bytes. Tests
    # may give this helper flagged Unicode text, so normalize that
    # input to the same byte boundary before calling handle().
    $args{path} = encode( 'UTF-8', $args{path} )
      if defined $args{path} && utf8::is_utf8( $args{path} );
    my $headers = delete $args{headers} || { host => '127.0.0.1' };
    my $remote  = delete $args{remote_addr} || '127.0.0.1';
    my $r = $app->handle( remote_addr => $remote, headers => $headers, %args );
    return [ $r->[0], $r->[1] // '', _drain( $r->[2] ), $r->[3] || {} ];
}

# Anchors as a browser reads them: entity-decoded href, id
# where one stands, and the visible label whole.
sub _anchors {
    my ($body) = @_;
    my @out;
    while ( $body =~ m{<a\b([^>]*)>(.*?)</a>}gs ) {
        my ( $attrs, $label ) = ( $1, $2 );
        my ($href) = $attrs =~ /href="([^"]*)"/;
        my ($id)   = $attrs =~ /id="([^"]*)"/;
        next if !defined $href;
        $label =~ s/<[^>]*>//g;
        $href =~ s/&amp;/&/g;
        $label =~ s/&amp;/&/g;
        $label =~ s/\A\s+|\s+\z//g;
        push @out, { href => $href, id => $id // '', label => $label };
    }
    return @out;
}

sub _by_id    { my ( $b, $id ) = @_; grep { $_->{id} eq $id } _anchors($b) }
sub _by_label { my ( $b, $l )  = @_; grep { $_->{label} eq $l } _anchors($b) }
sub _id_count { my ( $b, $id ) = @_; scalar( () = $b =~ /id="\Q$id\E"/g ) }

is( scalar _by_label( '<a href="/app/pin697/edit"><span>Edit</span></a>', 'Edit' ), 1,
    '697 anchor helper reads visible text from an inline child element' );

# The whole rendered-door contract for one page: three
# distinct exact hrefs once each, ids unique in the document,
# no token, no Play on a render, the
# status strip standing once.
sub _doors {
    my ( $name, $r, $base, $tag, $share_href ) = @_;
    my $b = $r->[2];
    is( $r->[0], 200, "697 $name: render answers 200" );
    ok( index( $b, "ran697-42-$tag" ) >= 0 && index( $b, "tt697-56-$tag" ) >= 0,
        "697 $name: the render really executed CODE and template, premise load-bearing" );
    my @share  = _by_id( $b, 'share-url' );
    my @source = _by_id( $b, 'view-source-url' );
    my @edit   = _by_label( $b, 'Edit this page' );
    is( scalar @share,  1, "697 $name: Share stands exactly once" );
    is( scalar @source, 1, "697 $name: View Source stands exactly once" );
    is( scalar @edit,   1, "697 $name: an Edit link stands exactly once" );
    is( $share[0]  ? $share[0]{href}  : '(none)', $share_href // $base,
        "697 $name: Share href is the canonical rendered page" );
    is( $source[0] ? $source[0]{href} : '(none)', $base . '/source', "697 $name: View Source href is the real source route" );
    is( $edit[0]   ? $edit[0]{href}   : '(none)', $base . '/edit',   "697 $name: Edit href is the editor" );
    is( $source[0] ? $source[0]{label} : '(none)', 'View Source', "697 $name: the source door keeps its label" );
    my %hrefs = map { $_ => 1 } grep { defined }
      ( $share[0] && $share[0]{href}, $source[0] && $source[0]{href}, $edit[0] && $edit[0]{href} );
    is( scalar keys %hrefs, 3, "697 $name: the three hrefs are distinct" );
    ok(
        !( grep { /\?|token=|secret697/ } map { $_ ? $_->{href} : '' } ( $source[0], $edit[0] ) )
          && !( grep { /token=|secret697/ } keys %hrefs ),
        "697 $name: source and Edit doors carry no query, token or request probe"
    );
    ok(
        _id_count( $b, 'share-url' ) == 1
          && _id_count( $b, 'view-source-url' ) == 1
          && $edit[0] && $edit[0]{id} eq 'edit-url'
          && _id_count( $b, 'edit-url' ) == 1,
        "697 $name: door ids are unique in the document"
    );
    is( _id_count( $b, 'play-button' ),   0, "697 $name: no Play button on a render, unchanged" );
    is( _id_count( $b, 'status-on-top' ), 1, "697 $name: the status strip stands once, unchanged" );
    return ( $share[0], $source[0], $edit[0] );
}

# Follow a door as production hands it over: the href decoded
# exactly once into PATH_INFO. Source and edit inert +0 with
# their own shape; share renders +1.
sub _follow {
    my ( $name, $tag, $share, $source, $edit ) = @_;
    for my $case (
        [ 'source', $source, 0, sub { $_[0][1] =~ m{text/plain} && index( $_[0][2], "CODE1:" ) >= 0 && index( $_[0][2], "TITLE: Pin697 $tag" ) >= 0 && index( $_[0][2], "ran697-42-$tag" ) < 0 } ],
        [ 'edit',   $edit,   0, sub { index( $_[0][2], 'name="instruction"' ) >= 0 && index( $_[0][2], "TITLE: Pin697 $tag" ) >= 0 && index( $_[0][2], "ran697-42-$tag" ) < 0 } ],
        [ 'share',  $share,  1, sub { index( $_[0][2], "ran697-42-$tag" ) >= 0 } ],
      )
    {
        my ( $door, $link, $want, $shape ) = @{$case};
        my $before = _counts($tag);
        my $r = [ 0, '', '' ];
        if ($link) {
            my ( $raw_path, $query ) = split /\?/, $link->{href}, 2;
            my $path = decode( 'UTF-8', uri_unescape($raw_path) );
            $r = _req( path => $path, ( defined $query ? ( query => $query ) : () ), method => 'GET' );
        }
        my $after = _counts($tag);
        my $followed = $r->[0] == 200 && $shape->($r);
        diag("697 $name $door follow returned $r->[0], body: " . substr( $r->[2] // '', 0, 180 ))
          if !$followed;
        ok( $followed,
            "697 $name: following $door answers its own shape at 200" );
        is_deeply(
            $followed
              ? { A => $after->{A} - $before->{A}, T => $after->{T} - $before->{T} }
              : { A => 'door shape failed', T => 'door shape failed' },
            { A => $want, T => $want },
            "697 $name: following $door moves CODE and template counters by $want"
        );
    }
}

sub _save {
    my ( $id, $tag ) = @_;
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction( _instruction( $id, $tag ) ) );
}

_save( 'pin697',                    'saved' );
_save( 'team697/page',              'nested' );
_save( 'team kpis697/50% done #2',  'enc' );
_save( 'team697/source',            'saved-source-suffix' );
_save( 'team697/edit',              'saved-edit-suffix' );
_save( 'team697/café #1',           'nonascii' );
_save( 'source',                    'saved-bare-source' );
_save( 'edit',                      'saved-bare-edit' );

for my $bare_id (qw(source edit)) {
    my $render = _req( path => "/app/$bare_id", method => 'GET' );
    my @share = _by_id( $render->[2], 'share-url' );
    is( $render->[0], 200, "697 bare id $bare_id: render answers 200" );
    is( $share[0] ? $share[0]{href} : '(none)', "/app/$bare_id",
        "697 bare id $bare_id: Share has no unnecessary dd_render marker" );
}

my $skill_text = _instruction( 'skill697/page697', 'skill' );
my $skill_dir  = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'skill697', 'dashboards' );
make_path($skill_dir);
my $skill_file = File::Spec->catfile( $skill_dir, 'page697' );
open my $sfh, '>', $skill_file or die "write $skill_file: $!";
print {$sfh} $skill_text;
close $sfh or die "close $skill_file: $!";
my $skill_index_text = _instruction( 'index', 'skillindex' );
my $skill_index_file = File::Spec->catfile( $skill_dir, 'index' );
open my $ifh, '>', $skill_index_file or die "write $skill_index_file: $!";
print {$ifh} $skill_index_text;
close $ifh or die "close $skill_index_file: $!";
my $skill_suffix_dir = File::Spec->catdir( $skill_dir, 'team697' );
make_path($skill_suffix_dir);
for my $suffix (qw(source edit)) {
    my $suffix_text = _instruction( "skill697/team697/$suffix", "skill-$suffix-suffix" );
    my $suffix_file = File::Spec->catfile( $skill_suffix_dir, $suffix );
    open my $suffix_fh, '>', $suffix_file or die "write $suffix_file: $!";
    print {$suffix_fh} $suffix_text;
    close $suffix_fh or die "close $suffix_file: $!";
}

# Saved, with a probe and a token word riding the query.
{
    my $r = _req( path => '/app/pin697', method => 'GET', query => 'probe697=secret697&token=secret697' );
    my @d = _doors( 'saved', $r, '/app/pin697', 'saved' );
    is( _id_count( $r->[2], 'logout-url' ), 0, '697 saved: an admin render has no Logout, unchanged' );
    _follow( 'saved', 'saved', @d );
}
{
    my $r = _req( path => '/app/team697/page', method => 'GET' );
    my @d = _doors( 'nested', $r, '/app/team697/page', 'nested' );
    _follow( 'nested', 'nested', @d );
}
for my $suffix (qw(source edit)) {
    my $id = "/app/team697/$suffix";
    my $r = _req( path => $id, query => 'dd_render=1', method => 'GET' );
    my @d = _doors( "saved id ending /$suffix", $r, $id, "saved-$suffix-suffix", "$id?dd_render=1" );
    _follow( "saved id ending /$suffix", "saved-$suffix-suffix", @d );
}
{
    my $r = _req( path => '/app/team kpis697/50% done #2', method => 'GET' );
    my @d = _doors( 'encoded', $r, '/app/team%20kpis697/50%25%20done%20%232', 'enc' );
    ok( !( grep { /%2520|%2525|%2523/ } map { $_ ? $_->{href} : '' } @d ),
        '697 encoded: escaping stands exactly once, never double-encoded' );
    _follow( 'encoded', 'enc', @d );
}
{
    my $id = '/app/team697/café #1';
    my $expected = '/app/team697/' . uri_escape_utf8('café') . '%20%231';
    my $r = _req( path => $id, method => 'GET' );
    my @d = _doors( 'non-ASCII', $r, $expected, 'nonascii' );
    ok( !( grep { /%25(?:C3|A9)|%2520|%2523/i } map { $_ ? $_->{href} : '' } @d ),
        '697 non-ASCII: UTF-8 path bytes and reserved characters are escaped once' );
    _follow( 'non-ASCII', 'nonascii', @d );
}

# Skill through both entry points: canonical /app doors, no
# privilege change behind the Edit link.
{
    my $r = _req( path => '/app/skill697/page697', method => 'GET' );
    my @d = _doors( 'skill /app', $r, '/app/skill697/page697', 'skill' );
    _follow( 'skill /app', 'skill', @d );
    my $r2 = _req( path => '/skill/skill697/page697', method => 'GET' );
    _doors( 'skill /skill', $r2, '/app/skill697/page697', 'skill' );
    my $before = _counts('skill');
    my $auto = _req(
        path => '/app/skill697/page697/edit', method => 'POST',
        headers => { host => '127.0.0.1', 'content-type' => 'application/x-www-form-urlencoded' },
        body => 'dd_autosave=1&instruction=' . uri_escape($skill_text) );
    is( $auto->[0], 409, '697 skill: autosave still read-only 409, the Edit link widens nothing' );
    open my $fh, '<', $skill_file or die $!;
    local $/;
    is( <$fh>, $skill_text, '697 skill: the skill file is byte for byte unchanged' );
    close $fh or die "close $skill_file: $!";
    is_deeply( _counts('skill'), $before, '697 skill: the refused autosave executed nothing' );
}
for my $suffix (qw(source edit)) {
    my $id = "/app/skill697/team697/$suffix";
    my $r = _req( path => $id, query => 'dd_render=1', method => 'GET' );
    my @d = _doors( "disk skill id ending /$suffix", $r, $id, "skill-$suffix-suffix", "$id?dd_render=1" );
    _follow( "disk skill id ending /$suffix", "skill-$suffix-suffix", @d );
}

# An explicit skill route remains the skill when an unrelated
# saved bookmark has the same /app alias. Its doors must not
# silently switch to the saved document.
{
    my $collision_id = 'skillshadow697/page697';
    my $collision_text = _instruction( $collision_id, 'skill-shadow' );
    my $collision_dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'skillshadow697', 'dashboards' );
    make_path($collision_dir);
    my $collision_file = File::Spec->catfile( $collision_dir, 'page697' );
    open my $collision_fh, '>', $collision_file or die "write $collision_file: $!";
    print {$collision_fh} $collision_text;
    close $collision_fh or die "close $collision_file: $!";
    _save( $collision_id, 'saved-shadow' );

    my $skill_route = "/skill/$collision_id";
    my $before = _counts('skill-shadow');
    my $render = _req( path => $skill_route, method => 'GET' );
    is( $render->[0], 200, '697 shadowed skill: explicit skill render answers 200' );
    ok( index( $render->[2], 'ran697-42-skill-shadow' ) >= 0,
        '697 shadowed skill: the render is still the skill document' );
    my @share = _by_id( $render->[2], 'share-url' );
    my @source = _by_id( $render->[2], 'view-source-url' );
    is( $share[0] ? $share[0]{href} : '(none)', $skill_route,
        '697 shadowed skill: Share stays on the explicit skill render route' );
    is( $source[0] ? $source[0]{href} : '(none)', "$skill_route?mode=source",
        '697 shadowed skill: View Source stays on the explicit skill document' );
    is( scalar _by_label( $render->[2], 'Edit this page' ), 0,
        '697 shadowed skill: no Edit door points at the colliding saved bookmark' );
    my $after_render = _counts('skill-shadow');
    is( $after_render->{A}, $before->{A} + 1,
        '697 shadowed skill: the explicit route executed the skill once' );

    my $saved_before_source = _counts('saved-shadow');
    my $source_response = _req( path => $skill_route, query => 'mode=source', method => 'GET' );
    is( $source_response->[0], 200,
        '697 shadowed skill: its direct source route answers 200' );
    ok( index( $source_response->[2], 'TITLE: Pin697 skill-shadow' ) >= 0,
        '697 shadowed skill: source contains the skill document, not the saved bookmark' );
    is_deeply( _counts('skill-shadow'), $after_render,
        '697 shadowed skill: reading source executes neither document' );
    is_deeply( _counts('saved-shadow'), $saved_before_source,
        '697 shadowed skill: reading source leaves the saved bookmark unexecuted' );

    my $saved_render = _req( path => "/app/$collision_id", method => 'GET' );
    ok( index( $saved_render->[2], 'ran697-42-saved-shadow' ) >= 0,
        '697 shadowed skill: saved-bookmark precedence remains unchanged on /app' );
}

# A raw URL bookmark can occupy the same alias without loading as a page
# document. Its /app route redirects, but an explicit /skill render and its
# source door must remain attached to the skill.
{
    my $raw_id = 'skillrawshadow697/nested697/page697';
    my $raw_text = _instruction( $raw_id, 'skill-raw-shadow' );
    my $raw_skill_dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'skillrawshadow697', 'dashboards', 'nested697' );
    make_path($raw_skill_dir);
    my $raw_skill_file = File::Spec->catfile( $raw_skill_dir, 'page697' );
    open my $raw_skill_fh, '>', $raw_skill_file or die "write $raw_skill_file: $!";
    print {$raw_skill_fh} $raw_text;
    close $raw_skill_fh or die "close $raw_skill_file: $!";

    my $raw_bookmark_dir = File::Spec->catdir( $paths->dashboards_root, 'skillrawshadow697', 'nested697' );
    make_path($raw_bookmark_dir);
    my $raw_bookmark = File::Spec->catfile( $raw_bookmark_dir, 'page697' );
    open my $raw_bookmark_fh, '>', $raw_bookmark or die "write $raw_bookmark: $!";
    print {$raw_bookmark_fh} "https://example.invalid/raw-shadow697\n";
    close $raw_bookmark_fh or die "close $raw_bookmark: $!";

    my $skill_route = "/skill/$raw_id";
    my $render = _req( path => $skill_route, method => 'GET' );
    is( $render->[0], 200, '697 raw-shadowed skill: explicit render answers 200' );
    ok( index( $render->[2], 'ran697-42-skill-raw-shadow' ) >= 0,
        '697 raw-shadowed skill: explicit route renders the skill document' );
    my @share = _by_id( $render->[2], 'share-url' );
    my @source = _by_id( $render->[2], 'view-source-url' );
    is( $share[0] ? $share[0]{href} : '(none)', $skill_route,
        '697 raw-shadowed skill: Share stays on the explicit skill render' );
    is( $source[0] ? $source[0]{href} : '(none)', "$skill_route?mode=source",
        '697 raw-shadowed skill: View Source stays on the skill document' );
    is( scalar _by_label( $render->[2], 'Edit this page' ), 0,
        '697 raw-shadowed skill: no Edit door points at the raw URL bookmark' );
    my $source_response = _req( path => $skill_route, query => 'mode=source', method => 'GET' );
    is( $source_response->[0], 200,
        '697 raw-shadowed skill: following View Source answers 200' );
    ok( index( $source_response->[2], 'TITLE: Pin697 skill-raw-shadow' ) >= 0,
        '697 raw-shadowed skill: source contains the skill, not a redirect target' );
    my $saved_response = _req( path => "/app/$raw_id", method => 'GET' );
    is( $saved_response->[0], 302,
        '697 raw-shadowed skill: the saved bookmark keeps its own /app redirect' );
    is( $saved_response->[3]{Location}, 'https://example.invalid/raw-shadow697',
        '697 raw-shadowed skill: explicit skill routing does not change saved precedence' );
    my $raw_editor = _req( path => "/app/$raw_id/edit", method => 'GET' );
    is( $raw_editor->[0], 409,
        '697 raw-shadowed skill: the saved raw URL editor route stays unavailable with 409' );
}

# Nested installed skill identities keep their complete prefix in rendered
# action links even when the exact /app alias is occupied by a raw URL entry.
{
    my $nested_skill = 'parent697/child697';
    my $nested_id = "$nested_skill/page697";
    my $parent_dashboards = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'parent697', 'dashboards' );
    my $child_dashboards = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'parent697', 'skills', 'child697', 'dashboards' );
    make_path( $parent_dashboards, $child_dashboards );
    my $nested_text = _instruction( $nested_id, 'nested-skill-name' );
    my $nested_file = File::Spec->catfile( $child_dashboards, 'page697' );
    open my $nested_fh, '>', $nested_file or die "write $nested_file: $!";
    print {$nested_fh} $nested_text;
    close $nested_fh or die "close $nested_file: $!";

    my $parent_child_file = File::Spec->catfile( $parent_dashboards, 'child697' );
    open my $parent_child_fh, '>', $parent_child_file or die "write $parent_child_file: $!";
    print {$parent_child_fh} _instruction( $nested_skill, 'nested-parent-child-route' );
    close $parent_child_fh or die "close $parent_child_file: $!";
    my $parent_index_file = File::Spec->catfile( $parent_dashboards, 'index' );
    open my $parent_index_fh, '>', $parent_index_file or die "write $parent_index_file: $!";
    print {$parent_index_fh} _instruction( 'parent697', 'nested-parent-index' );
    close $parent_index_fh or die "close $parent_index_file: $!";
    my $nested_index_file = File::Spec->catfile( $child_dashboards, 'index' );
    open my $nested_index_fh, '>', $nested_index_file or die "write $nested_index_file: $!";
    print {$nested_index_fh} _instruction( $nested_skill, 'nested-child-index' );
    close $nested_index_fh or die "close $nested_index_file: $!";

    my $nested_bookmark_dir = File::Spec->catdir( $paths->dashboards_root, 'parent697', 'child697' );
    make_path($nested_bookmark_dir);
    my $nested_bookmark = File::Spec->catfile( $nested_bookmark_dir, 'page697' );
    open my $nested_bookmark_fh, '>', $nested_bookmark or die "write $nested_bookmark: $!";
    print {$nested_bookmark_fh} "https://example.invalid/nested-shadow697\n";
    close $nested_bookmark_fh or die "close $nested_bookmark: $!";

    my $render = _req( path => '/app/parent697/child697/bookmarks/page697', method => 'GET' );
    is( $render->[0], 200, '697 nested skill shadow: smart route renders 200' );
    ok( index( $render->[2], 'ran697-42-nested-skill-name' ) >= 0,
        '697 nested skill shadow: the child skill document rendered' );
    my @share = _by_id( $render->[2], 'share-url' );
    my @source = _by_id( $render->[2], 'view-source-url' );
    is( $share[0] ? $share[0]{href} : '(none)', '/skill/parent697/child697/bookmarks/page697',
        '697 nested skill shadow: Share preserves the full child skill route' );
    is( $source[0] ? $source[0]{href} : '(none)', '/skill/parent697/child697/bookmarks/page697?mode=source',
        '697 nested skill shadow: View Source preserves the full child skill route' );
    is( scalar _by_label( $render->[2], 'Edit this page' ), 0,
        '697 nested skill shadow: no Edit door points at the raw URL bookmark' );
    my $shared = _req( path => $share[0]{href}, method => 'GET' );
    ok( $shared->[0] == 200 && index( $shared->[2], 'ran697-42-nested-skill-name' ) >= 0,
        '697 nested skill shadow: following Share dispatches to the child skill' );
    my $source_response = _req( path => '/skill/parent697/child697/bookmarks/page697', query => 'mode=source', method => 'GET' );
    ok( $source_response->[0] == 200 && index( $source_response->[2], 'TITLE: Pin697 nested-skill-name' ) >= 0,
        '697 nested skill shadow: following View Source reads the child skill file' );

    my $nested_index = _req( path => '/skill/parent697/child697', method => 'GET' );
    is( $nested_index->[0], 200, '697 nested skill index: explicit route answers 200' );
    ok( index( $nested_index->[2], 'ran697-42-nested-child-index' ) >= 0,
        '697 nested skill index: empty route tail dispatches to the child index' );
    ok( index( $nested_index->[2], 'ran697-42-nested-parent-child-route' ) < 0,
        '697 nested skill index: empty route tail does not dispatch to the parent child route' );

    my $tail_parent = 'parenttail697';
    my $tail_child  = "$tail_parent/childtail697";
    my $tail_child_root = File::Spec->catdir(
        $home, '.developer-dashboard', 'skills', $tail_parent, 'skills', 'childtail697'
    );
    my $tail_named_index_root = File::Spec->catdir( $tail_child_root, 'skills', 'index', 'dashboards' );
    make_path( File::Spec->catdir( $tail_child_root, 'dashboards' ), $tail_named_index_root );
    my $tail_child_index = File::Spec->catfile( $tail_child_root, 'dashboards', 'index' );
    open my $tail_child_fh, '>', $tail_child_index or die "write $tail_child_index: $!";
    print {$tail_child_fh} _instruction( $tail_child, 'nested-empty-tail-index' );
    close $tail_child_fh or die "close $tail_child_index: $!";
    my $tail_named_index = File::Spec->catfile( $tail_named_index_root, 'index' );
    open my $tail_named_fh, '>', $tail_named_index or die "write $tail_named_index: $!";
    print {$tail_named_fh} _instruction( "$tail_child/index", 'nested-named-index-skill' );
    close $tail_named_fh or die "close $tail_named_index: $!";

    my $tail_bookmark_dir = File::Spec->catdir( $paths->dashboards_root, $tail_parent );
    make_path($tail_bookmark_dir);
    my $tail_bookmark = File::Spec->catfile( $tail_bookmark_dir, 'childtail697' );
    open my $tail_bookmark_fh, '>', $tail_bookmark or die "write $tail_bookmark: $!";
    print {$tail_bookmark_fh} "https://example.invalid/nested-empty-tail697\n";
    close $tail_bookmark_fh or die "close $tail_bookmark: $!";

    my $tail_url = "/skill/$tail_child";
    my $tail_render = _req( path => $tail_url, method => 'GET' );
    is( $tail_render->[0], 200, '697 nested empty tail: explicit skill index answers 200' );
    ok( index( $tail_render->[2], 'ran697-42-nested-empty-tail-index' ) >= 0,
        '697 nested empty tail: the nested skill index rendered' );
    my @tail_share = _by_id( $tail_render->[2], 'share-url' );
    my @tail_source = _by_id( $tail_render->[2], 'view-source-url' );
    is( $tail_share[0] ? $tail_share[0]{href} : '(none)', $tail_url,
        '697 nested empty tail: Share keeps the bare nested skill route' );
    is( $tail_source[0] ? $tail_source[0]{href} : '(none)', "$tail_url?mode=source",
        '697 nested empty tail: View Source keeps the bare nested skill route' );
    my $tail_shared = _req( path => $tail_share[0]{href}, method => 'GET' );
    ok( $tail_shared->[0] == 200 && index( $tail_shared->[2], 'ran697-42-nested-empty-tail-index' ) >= 0,
        '697 nested empty tail: following Share opens the same nested skill index' );
    my $tail_source_response = _req( path => $tail_url, query => 'mode=source', method => 'GET' );
    ok( $tail_source_response->[0] == 200
          && index( $tail_source_response->[2], 'TITLE: Pin697 nested-empty-tail-index' ) >= 0,
        '697 nested empty tail: following View Source reads the same nested skill index' );
    ok( index( $tail_shared->[2], 'ran697-42-nested-named-index-skill' ) < 0,
        '697 nested empty tail: Share does not select a child skill named index' );

    my $parent_index = _req( path => '/skill/parent697', method => 'GET' );
    is( $parent_index->[0], 404, '697 nested skill index: bare parent route remains unavailable' );
}

# Built-in page providers also own /app aliases. A skill whose
# explicit index shares such an id must keep its own Share route.
{
    my $skill_dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'system-status', 'dashboards' );
    make_path($skill_dir);
    my $file = File::Spec->catfile( $skill_dir, 'index' );
    open my $fh, '>', $file or die "write $file: $!";
    print {$fh} _instruction( 'system-status', 'provider-shadow-skill' );
    close $fh or die "close $file: $!";

    my $render = _req( path => '/skill/system-status/index', method => 'GET' );
    is( $render->[0], 200, '697 provider shadow: explicit skill index answers 200' );
    ok( index( $render->[2], 'ran697-42-provider-shadow-skill' ) >= 0,
        '697 provider shadow: explicit route renders the skill index' );
    my @share = _by_id( $render->[2], 'share-url' );
    is( $share[0] ? $share[0]{href} : '(none)', '/skill/system-status/index',
        '697 provider shadow: Share keeps the explicit skill route' );
    my $shared = _req( path => $share[0]{href}, method => 'GET' );
    ok( $shared->[0] == 200 && index( $shared->[2], 'ran697-42-provider-shadow-skill' ) >= 0,
        '697 provider shadow: following Share opens the skill rather than System Status' );
    my @edit = _by_id( $render->[2], 'edit-url' );
    is( $edit[0] ? $edit[0]{href} : '(none)', '/app/system-status/edit',
        '697 provider shadow: Edit remains available when only the render alias belongs to a provider' );
    my $edited = _req( path => $edit[0]{href}, method => 'GET' );
    ok( $edited->[0] == 200 && index( $edited->[2], 'provider-shadow-skill' ) >= 0,
        '697 provider shadow: Edit opens the same skill document' );

    my $provider_bookmark = File::Spec->catfile( $paths->dashboards_root, 'system-status' );
    open my $provider_bookmark_fh, '>', $provider_bookmark
      or die "write $provider_bookmark: $!";
    print {$provider_bookmark_fh} "https://example.invalid/provider-shadow697\n";
    close $provider_bookmark_fh or die "close $provider_bookmark: $!";
    my $saved_provider_shadow = _req( path => '/skill/system-status/index', method => 'GET' );
    my @saved_provider_share = _by_id( $saved_provider_shadow->[2], 'share-url' );
    is( $saved_provider_share[0] ? $saved_provider_share[0]{href} : '(none)', '/skill/system-status/index',
        '697 provider plus bookmark shadow: Share stays on the explicit skill route' );
    is( scalar _by_label( $saved_provider_shadow->[2], 'Edit this page' ), 0,
        '697 provider plus bookmark shadow: saved-entry collision still hides Edit' );

    my ( $malformed_render, $malformed_ok );
    my @provider_warnings;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::PageResolver::providers = sub { return; };
        local $SIG{__WARN__} = sub { push @provider_warnings, @_ };
        $malformed_ok = eval {
            $malformed_render = _req( path => '/skill/system-status/index', method => 'GET' );
            1;
        };
    }
    $malformed_render ||= [ 500, 'text/plain', '' ];
    ok( $malformed_ok, '697 provider shadow: malformed provider inventory does not abort skill rendering' );
    is( $malformed_render->[0], 200, '697 provider shadow: malformed provider inventory keeps the skill available' );
    my @malformed_share = _by_id( $malformed_render->[2], 'share-url' );
    is( $malformed_share[0] ? $malformed_share[0]{href} : '(none)', '/skill/system-status/index',
        '697 provider shadow: malformed provider inventory keeps Share on the explicit skill route' );
    like( join( '', @provider_warnings ), qr/Page resolver providers must return an array reference/,
        '697 provider shadow: malformed provider inventory remains visible as a warning' );
}

# A skill page name that the saved-page store rejects remains usable through
# the explicit skill route; its invalid /app alias must not be emitted.
SKIP: {
    skip 'Windows reserves AUX as a device name, so this real file fixture cannot be created there', 7
      if $^O eq 'MSWin32';

    my $reserved_dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'reports697', 'dashboards' );
    make_path($reserved_dir);
    my $reserved_text = _instruction( 'reports697/aux', 'reserved-skill' );
    my $reserved_file = File::Spec->catfile( $reserved_dir, 'aux' );
    open my $reserved_fh, '>', $reserved_file or die "write $reserved_file: $!";
    print {$reserved_fh} $reserved_text;
    close $reserved_fh or die "close $reserved_file: $!";

    my $route = '/skill/reports697/aux';
    my @warnings;
    my ( $render, $source_response );
    {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        $render = _req( path => $route, method => 'GET' );
        $source_response = _req( path => $route, query => 'mode=source', method => 'GET' );
    }
    is( $render->[0], 200, '697 invalid saved alias: explicit skill render answers 200' );
    ok( index( $render->[2], 'ran697-42-reserved-skill' ) >= 0,
        '697 invalid saved alias: reserved skill dashboard rendered' );
    my @share = _by_id( $render->[2], 'share-url' );
    my @source = _by_id( $render->[2], 'view-source-url' );
    is( $share[0] ? $share[0]{href} : '(none)', $route,
        '697 invalid saved alias: Share uses the explicit skill route' );
    is( $source[0] ? $source[0]{href} : '(none)', "$route?mode=source",
        '697 invalid saved alias: View Source uses the explicit skill route' );
    is( scalar _by_label( $render->[2], 'Edit this page' ), 0,
        '697 invalid saved alias: no Edit door targets an invalid /app route' );
    ok( $source_response->[0] == 200 && index( $source_response->[2], 'TITLE: Pin697 reserved-skill' ) >= 0,
        '697 invalid saved alias: source remains readable through the skill route' );
    like( join( '', @warnings ), qr/Invalid page id/,
        '697 invalid saved alias: validator rejection remains visible' );
}

# A readable skill dashboard remains reachable when its saved alias read fails
# for a reason other than a validator rejection; the failure stays visible.
{
    my $page_id = 'reports697/unreadable697';
    my $skill_dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'reports697', 'dashboards' );
    make_path($skill_dir);
    my $file = File::Spec->catfile( $skill_dir, 'unreadable697' );
    my $text = _instruction( $page_id, 'unreadable-alias' );
    open my $fh, '>', $file or die "write $file: $!";
    print {$fh} $text;
    close $fh or die "close $file: $!";

    my $original_read = \&Developer::Dashboard::PageStore::read_saved_entry;
    my @warnings;
    my ( $render, $source_response );
    my ( $render_ok, $source_ok );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::PageStore::read_saved_entry = sub {
            my ( $pages, $id ) = @_;
            die "permission denied reading saved entry\n" if defined $id && $id eq $page_id;
            return $original_read->(@_);
        };
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        $render_ok = eval { $render = _req( path => '/skill/reports697/unreadable697', method => 'GET' ); 1 };
        $source_ok = eval {
            $source_response = _req(
                path => '/skill/reports697/unreadable697', query => 'mode=source', method => 'GET'
            );
            1;
        };
    }
    $render ||= [ 500, 'text/plain', '' ];
    $source_response ||= [ 500, 'text/plain', '' ];
    ok( $render_ok, '697 unreadable saved alias: explicit skill render does not die' );
    is( $render->[0], 200, '697 unreadable saved alias: explicit skill render answers 200' );
    my @share = _by_id( $render->[2], 'share-url' );
    is( $share[0] ? $share[0]{href} : '(none)', '/skill/reports697/unreadable697',
        '697 unreadable saved alias: Share stays on the explicit skill route' );
    my @source = _by_id( $render->[2], 'view-source-url' );
    is( $source[0] ? $source[0]{href} : '(none)', '/skill/reports697/unreadable697?mode=source',
        '697 unreadable saved alias: View Source stays on the explicit skill route' );
    is( scalar _by_label( $render->[2], 'Edit this page' ), 0,
        '697 unreadable saved alias: no Edit link targets an unchecked alias' );
    ok( $source_ok && $source_response->[0] == 200
          && index( $source_response->[2], 'TITLE: Pin697 unreadable-alias' ) >= 0,
        '697 unreadable saved alias: explicit source route remains readable' );
    like( join( '', @warnings ), qr/Unable to inspect saved page alias.*permission denied/,
        '697 unreadable saved alias: the generic saved-entry read failure remains visible' );
}

# A parent skill's explicit bookmarks route remains unambiguous when an
# installed child skill owns the parent's ordinary /app alias.
{
    my $parent_skill = 'parentroute697';
    my $child_skill = "$parent_skill/childroute697";
    my $page_id = "$child_skill/page697";
    my $parent_dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills', $parent_skill, 'dashboards', 'childroute697' );
    my $child_dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills', $parent_skill, 'skills', 'childroute697', 'dashboards' );
    make_path( $parent_dir, $child_dir );
    my $parent_text = _instruction( $page_id, 'parent-route' );
    my $parent_file = File::Spec->catfile( $parent_dir, 'page697' );
    open my $parent_fh, '>', $parent_file or die "write $parent_file: $!";
    print {$parent_fh} $parent_text;
    close $parent_fh or die "close $parent_file: $!";
    my $child_text = _instruction( $page_id, 'child-route' );
    my $child_file = File::Spec->catfile( $child_dir, 'page697' );
    open my $child_fh, '>', $child_file or die "write $child_file: $!";
    print {$child_fh} $child_text;
    close $child_fh or die "close $child_file: $!";

    my $route = '/skill/parentroute697/bookmarks/childroute697/page697';
    my $render = _req( path => $route, method => 'GET' );
    is( $render->[0], 200, '697 parent skill shadow: explicit parent render answers 200' );
    ok( index( $render->[2], 'ran697-42-parent-route' ) >= 0,
        '697 parent skill shadow: the explicit parent dashboard rendered' );
    my @share = _by_id( $render->[2], 'share-url' );
    my @source = _by_id( $render->[2], 'view-source-url' );
    is( $share[0] ? $share[0]{href} : '(none)', $route,
        '697 parent skill shadow: Share keeps the explicit parent route' );
    is( $source[0] ? $source[0]{href} : '(none)', "$route?mode=source",
        '697 parent skill shadow: View Source keeps the explicit parent route' );
    is( scalar _by_label( $render->[2], 'Edit this page' ), 0,
        '697 parent skill shadow: no Edit door opens the child dashboard' );
    my $shared = _req( path => $share[0]{href}, method => 'GET' );
    ok( $shared->[0] == 200 && index( $shared->[2], 'ran697-42-parent-route' ) >= 0,
        '697 parent skill shadow: following Share stays on the parent dashboard' );
    my $source_response = _req( path => $route, query => 'mode=source', method => 'GET' );
    ok( $source_response->[0] == 200 && index( $source_response->[2], 'TITLE: Pin697 parent-route' ) >= 0,
        '697 parent skill shadow: following View Source reads the parent dashboard' );
}

# The legacy bookmarks prefix is consumed by the /app alias too. A dashboard
# whose own path starts with bookmarks must keep its explicit route when that
# prefix would select a different file from the ordinary alias.
{
    my $skill = 'reports697';
    my $dashboard_dir = File::Spec->catdir(
        $home, '.developer-dashboard', 'skills', $skill, 'dashboards', 'bookmarks'
    );
    make_path($dashboard_dir);
    my $page_id = "$skill/bookmarks/monthly697";
    my $text = _instruction( $page_id, 'bookmarks-prefix' );
    my $file = File::Spec->catfile( $dashboard_dir, 'monthly697' );
    open my $fh, '>', $file or die "write $file: $!";
    print {$fh} $text;
    close $fh or die "close $file: $!";

    my $route = '/skill/reports697/bookmarks/bookmarks/monthly697';
    my $render = _req( path => $route, method => 'GET' );
    is( $render->[0], 200, '697 bookmarks-prefix skill: explicit render answers 200' );
    ok( index( $render->[2], 'ran697-42-bookmarks-prefix' ) >= 0,
        '697 bookmarks-prefix skill: requested dashboard rendered' );
    my @share = _by_id( $render->[2], 'share-url' );
    my @source = _by_id( $render->[2], 'view-source-url' );
    is( $share[0] ? $share[0]{href} : '(none)', $route,
        '697 bookmarks-prefix skill: Share keeps the explicit route' );
    is( $source[0] ? $source[0]{href} : '(none)', "$route?mode=source",
        '697 bookmarks-prefix skill: View Source keeps the explicit route' );
    my @edit = _by_id( $render->[2], 'edit-url' );
    is( $edit[0] ? $edit[0]{href} : '(none)', "/app/$page_id/edit",
        '697 bookmarks-prefix skill: Edit remains when its route selects the same dashboard' );
    my $shared = _req( path => $share[0]{href}, method => 'GET' );
    ok( $shared->[0] == 200 && index( $shared->[2], 'ran697-42-bookmarks-prefix' ) >= 0,
        '697 bookmarks-prefix skill: following Share stays on the requested dashboard' );
    my $source_response = _req( path => $route, query => 'mode=source', method => 'GET' );
    ok( $source_response->[0] == 200 && index( $source_response->[2], 'TITLE: Pin697 bookmarks-prefix' ) >= 0,
        '697 bookmarks-prefix skill: following View Source reads the requested dashboard' );
    my $edit_response = _req( path => $edit[0]{href}, method => 'GET' );
    ok( $edit_response->[0] == 200
          && index( $edit_response->[2], 'name="instruction"' ) >= 0
          && index( $edit_response->[2], 'TITLE: Pin697 bookmarks-prefix' ) >= 0
          && index( $edit_response->[2], 'ran697-42-bookmarks-prefix' ) < 0,
        '697 bookmarks-prefix skill: following Edit opens the inert editor for the requested dashboard' );
}

# Skill index: the canonical single-segment entry,
# dashboards/index at /app/<skill>, true doors of its own.
{
    my $skill = 'customparent697';
    my $child = 'childcustom697';
    my $base = File::Spec->catdir( $home, '.developer-dashboard', 'skills', $skill );
    my $parent_dir = File::Spec->catdir( $base, 'dashboards', $child );
    my $child_dir = File::Spec->catdir( $base, 'skills', $child, 'dashboards' );
    my $config_dir = File::Spec->catdir( $base, 'config' );
    make_path( $parent_dir, $child_dir, $config_dir );
    my $routes_file = File::Spec->catfile( $config_dir, 'routes.json' );
    open my $routes_fh, '>', $routes_file or die "write $routes_file: $!";
    print {$routes_fh} qq|{\n  "/reports697/custom-route697": "/app/$child/page697",\n  "/reports697/custom#route697": "/app/$child/hash-route697",\n  "/reports697/custom%20route697": "/app/$child/percent-route697",\n  "/reports697/provider-only697": "/app/provider-only697/page697"\n}\n|;
    close $routes_fh or die "close $routes_file: $!";

    my $parent_id = "$skill/$child/page697";
    my $parent_file = File::Spec->catfile( $parent_dir, 'page697' );
    open my $parent_fh, '>', $parent_file or die "write $parent_file: $!";
    print {$parent_fh} _instruction( $parent_id, 'custom-parent-route' );
    close $parent_fh or die "close $parent_file: $!";
    my $provider_only_dir = File::Spec->catdir( $base, 'dashboards', 'provider-only697' );
    make_path($provider_only_dir);
    my $provider_only_id = "$skill/provider-only697/page697";
    my $provider_only_file = File::Spec->catfile( $provider_only_dir, 'page697' );
    open my $provider_only_fh, '>', $provider_only_file or die "write $provider_only_file: $!";
    print {$provider_only_fh} _instruction( $provider_only_id, 'custom-provider-only' );
    close $provider_only_fh or die "close $provider_only_file: $!";
    my $child_file = File::Spec->catfile( $child_dir, 'page697' );
    open my $child_fh, '>', $child_file or die "write $child_file: $!";
    print {$child_fh} _instruction( "$skill/$child/child-page697", 'custom-child-route' );
    close $child_fh or die "close $child_file: $!";
    my $child_alias_dir = File::Spec->catdir( $paths->dashboards_root, $child );
    make_path($child_alias_dir);
    my $child_alias_file = File::Spec->catfile( $child_alias_dir, 'page697' );
    open my $child_alias_fh, '>', $child_alias_file or die "write $child_alias_file: $!";
    print {$child_alias_fh} _instruction( "$child/page697", 'custom-child-alias' );
    close $child_alias_fh or die "close $child_alias_file: $!";
    my $child_render = _req( path => "/app/$child/page697", method => 'GET' );
    is( $child_render->[0], 200, '697 custom child control: distinct child alias answers 200' );
    ok( index( $child_render->[2], 'ran697-42-custom-child-alias' ) >= 0,
        '697 custom child control: /app/$child/page697 opens the distinct alias target' );
    for my $extra ( [ 'hash-route697', 'custom-hash-route' ], [ 'percent-route697', 'custom-percent-route' ] ) {
        my $file = File::Spec->catfile( $parent_dir, $extra->[0] );
        open my $fh, '>', $file or die "write $file: $!";
        print {$fh} _instruction( "$skill/$child/$extra->[0]", $extra->[1] );
        close $fh or die "close $file: $!";
    }

    my $route = '/reports697/custom-route697';
    my $render = _req( path => $route, method => 'GET' );
    is( $render->[0], 200, '697 custom parent route: render answers 200' );
    ok( index( $render->[2], 'ran697-42-custom-parent-route' ) >= 0,
        '697 custom parent route: the parent dashboard rendered' );
    my @share = _by_id( $render->[2], 'share-url' );
    my @source = _by_id( $render->[2], 'view-source-url' );
    is( $share[0] ? $share[0]{href} : '(none)', $route,
        '697 custom parent route: Share preserves the custom route' );
    is( $source[0] ? $source[0]{href} : '(none)', "$route?mode=source",
        '697 custom parent route: View Source preserves the custom route' );
    is( scalar _by_label( $render->[2], 'Edit this page' ), 0,
        '697 custom parent route: no Edit door points at any child-owned page' );
    my $shared = _req( path => $share[0]{href}, method => 'GET' );
    ok( $shared->[0] == 200 && index( $shared->[2], 'ran697-42-custom-parent-route' ) >= 0,
        '697 custom parent route: following Share stays on the parent dashboard' );
    my $source_response = _req( path => $route, query => 'mode=source', method => 'GET' );
    ok( $source_response->[0] == 200
          && index( $source_response->[2], 'TITLE: Pin697 custom-parent-route' ) >= 0,
        '697 custom parent route: following View Source reads the parent dashboard' );

    my $provider_route = '/reports697/provider-only697';
    my $provider_id = "$skill/provider-only697/page697";
    my $provider_render;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::PageResolver::providers = sub {
            return [ { id => $provider_id, kind => 'test-provider' } ];
        };
        $provider_render = _req( path => $provider_route, method => 'GET' );
    }
    my @provider_edit = _by_id( $provider_render->[2], 'edit-url' );
    is( $provider_edit[0] ? $provider_edit[0]{href} : '(none)', "/app/$provider_id/edit",
        '697 custom provider-only shadow: Edit remains when its route resolves to the same skill page' );
    my $provider_before = _counts('custom-provider-only');
    my $provider_edit_response = _req( path => $provider_edit[0]{href}, method => 'GET' );
    ok( $provider_edit_response->[0] == 200
          && index( $provider_edit_response->[2], 'name="instruction"' ) >= 0
          && index( $provider_edit_response->[2], 'TITLE: Pin697 custom-provider-only' ) >= 0,
        '697 custom provider-only shadow: Edit opens the editor form for the same custom skill page' );
    is_deeply( _counts('custom-provider-only'), $provider_before,
        '697 custom provider-only shadow: opening Edit executes neither CODE nor template' );

    for my $case (
        [ '/reports697/custom#route697', '/reports697/custom%23route697', 'hash', 'custom-hash-route' ],
        [ '/reports697/custom%20route697', '/reports697/custom%2520route697', 'percent', 'custom-percent-route' ],
      )
    {
        my ( $decoded_route, $expected_href, $tag, $page_tag ) = @{$case};
        my $encoded_render = _req( path => $decoded_route, method => 'GET' );
        is( $encoded_render->[0], 200, "697 custom $tag route: render answers 200" );
        ok( index( $encoded_render->[2], "ran697-42-$page_tag" ) >= 0,
            "697 custom $tag route: the parent dashboard rendered" );
        my @encoded_share = _by_id( $encoded_render->[2], 'share-url' );
        my @encoded_source = _by_id( $encoded_render->[2], 'view-source-url' );
        is( $encoded_share[0] ? $encoded_share[0]{href} : '(none)', $expected_href,
            "697 custom $tag route: Share encodes the decoded path once" );
        is( $encoded_source[0] ? $encoded_source[0]{href} : '(none)', "$expected_href?mode=source",
            "697 custom $tag route: View Source encodes the decoded path once" );
        my $share_path = uri_unescape($expected_href);
        my $encoded_shared = _req( path => $share_path, method => 'GET' );
        ok( $encoded_shared->[0] == 200 && index( $encoded_shared->[2], "ran697-42-$page_tag" ) >= 0,
            "697 custom $tag route: following Share returns the parent dashboard" );
        my $encoded_source_response = _req( path => $share_path, query => 'mode=source', method => 'GET' );
        ok( $encoded_source_response->[0] == 200
              && index( $encoded_source_response->[2], "TITLE: Pin697 $page_tag" ) >= 0,
            "697 custom $tag route: following View Source reads the parent dashboard" );
    }
}

# Skill index: the canonical single-segment entry,
{
    my $r = _req( path => '/app/skill697', method => 'GET' );
    my @d = _doors( 'skill index', $r, '/app/skill697', 'skillindex' );
    _follow( 'skill index', 'skillindex', @d );
}

# Editor and root, unchanged.
{
    my $r = _req( path => '/app/pin697/edit', method => 'GET' );
    is( $r->[0], 200, '697 editor: the named editor answers 200' );
    my ($play) = $r->[2] =~ /data-play-url="([^"]*)"/;
    is( $play, '/app/pin697', '697 editor: Play is still the canonical render' );
    is( _id_count( $r->[2], 'share-url' ) + _id_count( $r->[2], 'view-source-url' ), 0,
        '697 editor: the named workspace still carries no chrome Share or View Source' );
    is( scalar _by_label( $r->[2], 'Edit this page' ), 0, '697 editor: no Edit link inside the editor' );
    ok( $r->[2] =~ m{<form[^>]*action="/app/pin697/edit"}, '697 editor: the form still posts to the editor route' );

    my $root = _req(
        path => '/', method => 'POST',
        headers => { host => '127.0.0.1', 'content-type' => 'application/x-www-form-urlencoded' },
        body => 'mode=edit&instruction=' . uri_escape( _instruction( 'root697', 'root' ) ) );
    is( $root->[0], 200, '697 root: a root save editor answers 200' );
    my @share = _by_id( $root->[2], 'share-url' );
    is( scalar @share, 1, '697 root: the deliberate editor share stands once' );
    is( $share[0] ? $share[0]{href} : '(none)', '/app/root697/edit',
        '697 root: inside the editor, Share is still the editor, 686 scope untouched' );
    is( _id_count( $root->[2], 'view-source-url' ) + scalar _by_label( $root->[2], 'Edit this page' ), 0,
        '697 root: no View Source and no Edit link in the editor chrome' );
}

# Transient, unchanged whole: token doors as today, no Edit,
# no token minted wider than the page itself.
{
    # A token-door control uses safe plain content. The current
    # runtime refuses caller-supplied executable CODE/template
    # tokens even when ordinary transient URLs are enabled.
    my $fixture = join( "\n$sep\n", 'TITLE: Pin697 token', 'HTML: <p>body697-safe-token</p>' ) . "\n";
    my $page = Developer::Dashboard::PageDocument->from_instruction($fixture);
    my ($token) = $store->editable_url($page) =~ /token=(.+)\z/;
    ok( defined $token && length $token, '697 transient: premise, the store mints the fixture token' );
    my $r = _req( path => '/', method => 'GET', query => "mode=render&token=$token" );
    is( $r->[0], 200, '697 transient: render answers 200' );
    like( $r->[2], qr/body697-safe-token/, '697 transient: safe token content renders without executable payload' );
    my @share  = _by_id( $r->[2], 'share-url' );
    my @source = _by_id( $r->[2], 'view-source-url' );
    is( scalar @share,  1, '697 transient: Share once' );
    is( scalar @source, 1, '697 transient: View Source once' );
    ok( $share[0] && $share[0]{href} =~ m{\A/\?token=}, '697 transient: Share is still the token editor' );
    is( $source[0] ? $source[0]{href} : '(none)', $share[0] ? $share[0]{href} : '(other)',
        '697 transient: View Source is unchanged beside Share, its own ruling owed before any move' );
    my ($door_token) = $share[0] ? $share[0]{href} =~ m{\A/\?token=(.+)\z} : ();
    my $decoded = defined $door_token ? decode_payload( uri_unescape($door_token) ) : undef;
    my $door_page = defined $decoded && length $decoded
      ? eval { Developer::Dashboard::PageDocument->from_instruction($decoded) } : undef;
    is( $door_page ? $door_page->canonical_instruction : '(none)',
        $page->canonical_instruction,
        '697 transient: the door token decodes to this fixture page whole and no wider' );
    is( scalar _by_label( $r->[2], 'Edit this page' ), 0, '697 transient: no Edit link is invented for a token page' );
}

# Helper: true doors and Logout; permissions unchanged.
{
    $auth->add_user( username => 'helper697', password => 'helper-pass-697' );
    my $session = $sessions->create( username => 'helper697', role => 'helper', remote_addr => '10.0.0.2' );
    my $r = _req(
        path => '/app/pin697', method => 'GET', remote_addr => '10.0.0.2',
        headers => { host => '10.0.0.3:7890', cookie => 'dashboard_session=' . $session->{session_id} } );
    _doors( 'helper', $r, '/app/pin697', 'saved' );
    my @logout = _by_id( $r->[2], 'logout-url' );
    is( scalar @logout, 1, '697 helper: Logout stands exactly once' );
    is( $logout[0] ? $logout[0]{href} : '(none)', '/logout', '697 helper: Logout href unchanged' );
}

# No-editor: no door the guards forbid, and the guards stand.
{
    $config->save_global_web_settings( no_editor => 1 );
    for my $case ( [ 'saved', '/app/pin697', 'saved' ], [ 'skill', '/app/skill697/page697', 'skill' ] ) {
        my ( $name, $path, $tag ) = @{$case};
        my $r = _req( path => $path, method => 'GET' );
        is( $r->[0], 200, "697 no-editor $name: render still answers 200" );
        ok( index( $r->[2], "ran697-42-$tag" ) >= 0, "697 no-editor $name: the render really executed" );
        is( _id_count( $r->[2], 'share-url' ) + _id_count( $r->[2], 'view-source-url' )
              + scalar _by_label( $r->[2], 'Edit this page' ),
            0, "697 no-editor $name: no Share, no View Source, no Edit door is offered" );
        is( _id_count( $r->[2], 'status-on-top' ), 1, "697 no-editor $name: the status strip stands once" );
        for my $door (qw(edit source)) {
            my $before = _counts($tag);
            my $d = _req( path => "$path/$door", method => 'GET' );
            is( $d->[0], 403, "697 no-editor $name: the $door route itself still refuses 403" );
            is_deeply( _counts($tag), $before, "697 no-editor $name: the refused $door executed nothing" );
        }
    }
    my $shadow_render = _req( path => '/skill/skillshadow697/page697', method => 'GET' );
    is( $shadow_render->[0], 200, '697 no-editor shadowed skill: explicit render still answers 200' );
    ok( index( $shadow_render->[2], 'ran697-42-skill-shadow' ) >= 0,
        '697 no-editor shadowed skill: the explicit route still renders the skill document' );
    is( _id_count( $shadow_render->[2], 'share-url' ) + _id_count( $shadow_render->[2], 'view-source-url' )
          + scalar _by_label( $shadow_render->[2], 'Edit this page' ),
        0, '697 no-editor shadowed skill: no forbidden action door is offered' );
    my $shadow_after_render = _counts('skill-shadow');
    my $shadow_source = _req( path => '/skill/skillshadow697/page697', query => 'mode=source', method => 'GET' );
    is( $shadow_source->[0], 403, '697 no-editor shadowed skill: direct source route still refuses 403' );
    is_deeply( _counts('skill-shadow'), $shadow_after_render,
        '697 no-editor shadowed skill: refused source executes neither document' );
    $config->save_global_web_settings( no_editor => 0 );
    my $r = _req( path => '/app/pin697', method => 'GET' );
    is( $r->[0], 200, '697 final: the saved page renders again after no-editor is lifted' );
}

__END__

=head1 NAME

t/1245-issue697-rendered-doors.t - rendered Share, View Source and Edit are three distinct true hrefs

=head1 PURPOSE

Pin issue 697: on a rendered saved or smart-routed skill
page, Share is the canonical rendered page, View Source is
the real plain-text source route, and a visible Edit link
is the editor, each exactly once with unique ids. A Share
link for a nested page id ending in /source or /edit carries
dd_render=1 to avoid its route collision; bare source and edit
IDs and other ordinary Share links stay query-free, and no door
carries a token. The
doors are followed, source and edit
inert under issue 658 and share rendering once. Editor,
root, transient, no-editor, helper and read-only skill
controls stand unchanged, and an encoded nested id keeps
its escaping exactly once. Raw URL bookmark collisions retain
their /app redirects while explicit skills keep Share and
View Source on the full nested skill route. A skill component
rejected by the saved-page validator still renders explicitly,
and a parent dashboard remains reachable when a child skill
owns its ordinary /app alias. A custom route remains the Share
and View Source destination when its /app alias selects a child
skill, and decoded custom path segments are encoded once. Invalid
saved aliases and other saved-entry read failures stay visible
as warnings while the explicit skill routes remain usable.
Registered page providers also reserve their app aliases; a skill with the
system-status id keeps Share on its explicit skill route.
Malformed provider inventories leave the skill route available and emit a
visible warning.
It also covers a dashboard under the legacy bookmarks prefix
when the /app alias would select another dashboard. Seven AUX
assertions skip on Windows because AUX is a reserved device
name there.

=head1 WHY IT EXISTS

Both rendered links pointed at the editor and no link was
labelled Edit, so sharing sent the next person to an editor
and View Source never showed source. Michael ruled 3A on
19 Dec 2026. Label-presence tests could never have caught
it, so every cell here judges the exact href and the count,
and follows the door to its shape and counter delta.

=head1 HOW TO USE

One fresh home, the real application in process, counter
fixtures whose CODE and template PERL both append a letter,
so inert and executed are numbers rather than impressions.
The transient-token control uses safe plain HTML because the
runtime refuses executable caller-supplied token content.
Anchors are read as a browser reads them, entity-decoded,
and followed through a once-decoded path as production
PATH_INFO hands it over.

=head1 WHEN TO USE

On every change to rendered chrome, page route URLs, skill
routing, editor guards or transient tokens, including saved
non-ASCII ids and one-time UTF-8 path escaping.

=head1 WHAT USES IT

The branch test suite and the release proofs. The original
tester hostile read and the cross-pair pin attack judge it
as an artefact before implementation.

=head1 EXAMPLES

A saved page at /app/pin697 carries Share /app/pin697, View
Source /app/pin697/source and Edit this page /app/pin697/edit, once
each. Saved and disk-backed skill ids ending in /source or
/edit carry dd_render=1 on Share and the copied href is
followed back to the rendered page. A skill index at
/app/skill697 carries the same three true doors under its
single-segment id. A saved id containing café and a hash
keeps its encoded spelling once on all three hrefs, and each
href resolves to its render, plain-text source, or editor.
Bare saved IDs source and edit keep /app/source and /app/edit
as their Share hrefs. When an explicit /skill route shares its
/app alias with a structured or raw URL bookmark, Share stays
on the skill route and View Source uses that route's source mode.
When only a provider owns the /app render alias, Edit remains
available and opens the same skill document. When the app alias
is shadowed, a nested child skill with an empty route tail and a
deeper child named index
Share and View Source retain the bare nested skill URL and follow
back to that same index.
When that provider alias also has a saved URL bookmark, Share stays
on the explicit skill route and Edit stays hidden.
For a nested skill parent/child, dispatch resolves the complete
installed skill prefix; a URL ending at the child opens its index and does not
fall back to a same-named parent route, while a bare top-level route stays 404.
A reserved ID such as reports/aux still
uses explicit Share and View Source links when saved-page validation
rejects the /app alias. A parent's /skill/parent/bookmarks/child/page
route remains distinct from the installed parent/child skill's own
smart route. Custom route paths containing a hash or a literal
percent escape keep the decoded characters encoded once in Share
and View Source. Edit is omitted when an alias is invalid or resolves to
another page. A structured bookmark editor opens that saved page,
while a raw URL editor answers 409. The ordinary /app route retains
saved-bookmark precedence, including redirects for raw URL bookmarks.

=cut
