# Issue 659 pins: small encoding faults, and the working faces
# beside them pinned so they cannot regress in silence.
#
# RED on master, by design:
# AC1  data-nav-id is mojibake. Readdir bytes are joined to a
#      decoded body at App.pm 4990 (saved literal), 5025 (saved
#      page), 5065 (skill page) and SkillDispatcher.pm 1084
#      (skill literal): the nav body text is exact, the id in the
#      DOM is the UTF-8 bytes read as Latin-1. The fix decodes
#      the id for display only; AC4 pins lookup unchanged - the
#      byte names on disk, the byte ids in the listing, and a
#      non-ASCII page loaded by its decoded-once PATH_INFO bytes.
#      The attribute is judged as the DOM holds it, numeric and
#      named character references read back, so raw text and an
#      entity spelling both pass and mojibake does not.
# AC2  an external saved bookmark with a fragment swallows the
#      incoming params into the fragment: 302 to
#      ...#section&extra=11. Params stand before the fragment,
#      saved query, marker strip and raw incoming pairs whole.
#      The skill raw-URL face already merges through URI and is
#      pinned green beside it.
#
# GREEN on master, regression pins (Ryan's AC3 ruling, 19 Dec
# 2026; a face red here stops the ticket, it is not fixed in
# passing):
# 3a   the provider action token. Through the real ActionRunner
#      encode and decode seam, never a hash reimplemented here:
#      Chinese, emoji and cafe-with-e-acute provider pages round
#      trip character for character, no wide-character warning
#      or death, ASCII control, and two instructions differing
#      only in the non-ASCII text give different tokens and
#      different trusted ids.
# 3b   a page file literally named a%00b is listed, its served
#      href is exactly /app/a%2500b, following that spelling
#      loads its own marker; a real NUL in an id is refused 400,
#      loads nothing and creates no file.
# 3c   the named-page guard under dd_render: provider edit,
#      source and action shapes, and skill bookmarks-alias edit
#      and source, each 200 with their own marker counted once,
#      never the editor, never another page. A name that does
#      not exist opens the editor and borrows no marker.
#      Provider ordinary edit/source absent stays as it is, out
#      of scope, and SkillDispatcher uri_escape is already
#      pinned elsewhere; neither is re-pinned here.
#
# Wire honesty: the real Web::App handle road in a temp home,
# PATH_INFO percent-decoded-once bytes where a href is followed,
# loopback, plus PSGI cells through DancerApp build_psgi_app and
# Local::PSGITest so the Dancer2 response conversion is judged
# where an AC claims the wire (CodeRabbit, PR 703). No TCP and
# no browser are claimed. Non-ASCII in this file is escapes, keyboard
# characters only.
#
# Windows: the AC1/AC4 filename cells are a named skip, never a
# pass. Perl readdir bytes there are not wide-API truth and ANSI
# mojibake can round trip (the issue 661 ruling), so a UTF-8
# byte filename staged from Perl proves nothing about the DOM
# on that leg. AC2 and every AC3 face run on every leg: their
# filenames are ASCII and their non-ASCII is text.

use strict;
use warnings;

use Encode qw(decode encode FB_CROAK LEAVE_SRC);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use HTTP::Request::Common qw(GET);
use JSON::PP ();
use Test::More;
use URI::Escape qw(uri_unescape);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib "$Bin/lib";

use Developer::Dashboard::ActionRunner;
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageResolver;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::Web::DancerApp;
use Local::PSGITest;

delete @ENV{ grep { /^DEVELOPER_DASHBOARD_/ } keys %ENV };
my $home = tempdir( CLEANUP => 1 );
$ENV{HOME} = $home;
chdir $home or die "chdir $home: $!";
my $is_windows = $^O eq 'MSWin32';
diag "659 rig leg: $^O";

my $zh    = "\x{4E2D}\x{6587}";                  # two CJK characters
my $zi    = "\x{5B57}";                          # a third, for the differing pair
my $emoji = "\x{1F600}";
my $cafe  = decode( 'UTF-8', "caf\xc3\xa9" );    # flagged text, not a Latin-1 byte

my $sep = ':' . ( '-' x 80 ) . ':';
sub instruction_for {
    my ( $id, $marker ) = @_;
    return "TITLE: Pin659\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
}

sub write_bytes {
    my ( $path, $content ) = @_;
    my ( undef, $dir, undef ) = File::Spec->splitpath($path);
    make_path($dir) if $dir;
    open my $fh, '>', $path or die "write $path: $!";
    binmode $fh;
    print {$fh} $content;
    close $fh or die "close $path: $!";
}

# One printable spelling for diagnostics: bytes, non-ASCII escaped.
sub show {
    my ($s) = @_;
    return '<undef>' if !defined $s;
    $s = encode( 'UTF-8', $s ) if utf8::is_utf8($s);
    $s =~ s/([^\x20-\x7e])/sprintf '\\x%02x', ord $1/ge;
    return $s;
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

# The attribute as the DOM holds it: numeric and the basic named
# character references read back, so the pin judges the id a
# browser would see, never one spelling of it.
sub dom_attr {
    my ($value) = @_;
    $value =~ s/&#x([0-9a-fA-F]+);/chr hex $1/ge;
    $value =~ s/&#(\d+);/chr $1/ge;
    $value =~ s/&lt;/</g;
    $value =~ s/&gt;/>/g;
    $value =~ s/&quot;/"/g;
    $value =~ s/&#39;/'/g;
    $value =~ s/&amp;/&/g;
    return $value;
}

my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store = Developer::Dashboard::PageStore->new( paths => $paths );
my $root  = $paths->dashboards_root;
make_path($root);

# Providers, staged in the global config as production reads
# them: the 3c shapes whose ids end in an editor, source or
# action spelling, a plain control, and the 3a text pages, each
# with a real builtin action. JSON \u escapes, so the config
# file itself is ASCII and the loaded text is decoded text.
my $action659 = { id => 'act659', label => 'A659', kind => 'builtin',
    builtin => 'page.state', safe => 1 };
my @providers;
for my $case (
    [ 'prov659/edit',           'PROVEDIT659' ],
    [ 'prov659/source',         'PROVSOURCE659' ],
    [ 'prov659/action/run659',  'PROVACTION659' ],
    [ 'provplain659',           'PROVPLAIN659' ],
  )
{
    push @providers, { id => $case->[0], page => { id => $case->[0],
        title => 'P659', layout => { body => "<p>$case->[1]</p>" } } };
}
my %token_text = (
    zh    => $zh,
    emoji => $emoji,
    cafe  => $cafe,
    ascii => 'plain',
);
for my $name ( sort keys %token_text ) {
    push @providers, { id => "provtok$name" . '659', page => {
        id => "provtok$name" . '659', title => "T659 $token_text{$name}",
        layout => { body => "<p>TOK659-$token_text{$name}-END</p>" },
        state => { alpha => 'one659' }, actions => [$action659] } };
}
make_path( $paths->config_root );
write_bytes( $paths->config_root . '/config.json',
    JSON::PP->new->ascii(1)->encode( { providers => \@providers } ) );

my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $actions  = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );
my $resolver = Developer::Dashboard::PageResolver->new(
    config => $config, pages => $store, paths => $paths, actions => $actions );
my $app = Developer::Dashboard::Web::App->new(
    auth => $auth, config => $config, pages => $store,
    sessions => $sessions, actions => $actions, resolver => $resolver );

sub request {
    my (%args) = @_;
    my $response = eval {
        my $r = $app->handle(
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1' },
            %args,
        );
        my $body = $r->[2];
        if ( ref($body) eq 'HASH' && ref( $body->{stream} ) eq 'CODE' ) {
            my $out = '';
            $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
            $body = $out;
        }
        [ $r->[0], $r->[1], $body // '', $r->[3] || {} ];
    };
    return ( $response, $@ );
}

# A skill shipping index, a nested team edit and source, a raw
# external URL and (POSIX) a literal non-ASCII nav fragment.
my $skill_dir = File::Spec->catdir( $home, '.developer-dashboard',
    'skills', 'skill659', 'dashboards' );
write_bytes( "$skill_dir/index",       instruction_for( 'skill659/index',       'SKINDEX659' ) );
write_bytes( "$skill_dir/team/edit",   instruction_for( 'skill659/team/edit',   'SKTEAMEDIT659' ) );
write_bytes( "$skill_dir/team/source", instruction_for( 'skill659/team/source', 'SKTEAMSOURCE659' ) );
write_bytes( "$skill_dir/link659",     "https://example.com/sk?a=1#sec659\n" );

$store->save_page( Developer::Dashboard::PageDocument->from_instruction(
    instruction_for( 'plain659', 'PLAIN659' ) ) );

# --- AC1 and AC4: data-nav-id exact, lookup unchanged ------------
SKIP: {
    skip 'AC1/AC4 non-ASCII filename cells: Perl readdir bytes on Windows are not wide-API truth (issue 661), a UTF-8 byte name staged from Perl proves nothing about the DOM there; this skip is not a pass', 17
      if $is_windows;

    write_bytes( "$root/nav/ascii659.tt", "<span>NAVASCI659</span>\n" );
    write_bytes( $root . '/nav/' . encode( 'UTF-8', "$zh-lit659.tt" ),
        encode( 'UTF-8', "<span>NAVLIT659 $zh</span>\n" ) );
    write_bytes( $root . '/nav/' . encode( 'UTF-8', "$cafe-dyn659.tt" ),
        encode( 'UTF-8', instruction_for( "nav/$cafe-dyn659.tt", "NAVDYN659 $cafe" ) ) );
    write_bytes( $skill_dir . '/nav/' . encode( 'UTF-8', "$zh-sklit659.tt" ),
        encode( 'UTF-8', "<span>NAVSKLIT659 $zh</span>\n" ) );

    my ( $plain, $plain_err ) = request( path => '/app/plain659' );
    my $html = $plain ? as_text( $plain->[2] ) : '';
    is( $plain && $plain->[0], 200,
        '659 AC1 premise: an unrelated ASCII page carrying every nav face answers 200' )
      or diag "died: $plain_err";
    for my $case (
        [ 'the ASCII control body',   'NAVASCI659' ],
        [ 'the saved literal body',   "NAVLIT659 $zh" ],
        [ 'the saved page body',      "NAVDYN659 $cafe" ],
        [ 'the skill literal body',   "NAVSKLIT659 $zh" ],
      )
    {
        is( count_of( $html, $case->[1] ), 1,
            "659 AC1 premise: $case->[0] stands exact, once, so the lookup found the file and only the id is in question" )
          or diag 'body marker missing: ' . show( $case->[1] );
    }
    my @nav_ids = map { dom_attr($_) } ( $html =~ /data-nav-id="([^"]*)"/g );
    for my $case (
        [ 'ASCII control',  'nav/ascii659.tt' ],
        [ 'saved literal',  "nav/$zh-lit659.tt" ],
        [ 'saved page',     "nav/$cafe-dyn659.tt" ],
        [ 'skill literal',  "skill659/nav/$zh-sklit659.tt" ],
      )
    {
        is( scalar( grep { $_ eq $case->[1] } @nav_ids ), 1,
            "659 AC1: the $case->[0] data-nav-id is the id exact as the DOM holds it, once, never the UTF-8 bytes read as Latin-1" )
          or diag 'wanted ' . show( $case->[1] ) . '; served ['
          . join( ' | ', map { show($_) } @nav_ids ) . ']';
    }
    is( scalar @nav_ids, 4,
        '659 AC1: exactly the four staged nav items stand, no mojibake twin beside an exact id' )
      or diag 'served [' . join( ' | ', map { show($_) } @nav_ids ) . ']';

    # A dynamic skill fragment takes the skill nav off the literal
    # aggregate and onto the per-page renderer, the fourth site.
    my $dyn_dir = File::Spec->catdir( $home, '.developer-dashboard',
        'skills', 'skilldyn659', 'dashboards' );
    write_bytes( "$dyn_dir/index", instruction_for( 'skilldyn659/index', 'SKDYNINDEX659' ) );
    write_bytes( $dyn_dir . '/nav/' . encode( 'UTF-8', "$cafe-skdyn659.tt" ),
        encode( 'UTF-8', "<span>NAVSKDYN659 $cafe</span>[% 1 %]\n" ) );
    my ( $again, $again_err ) = request( path => '/app/plain659' );
    my $html2 = $again ? as_text( $again->[2] ) : '';
    is( $again && $again->[0], 200,
        '659 AC1 premise: the same page with a dynamic skill fragment standing answers 200' )
      or diag "died: $again_err";
    is( count_of( $html2, "NAVSKDYN659 $cafe" ), 1,
        '659 AC1 premise: the dynamic skill nav body stands exact, once' );
    my @nav_ids2 = map { dom_attr($_) } ( $html2 =~ /data-nav-id="([^"]*)"/g );
    is( scalar( grep { $_ eq "skilldyn659/nav/$cafe-skdyn659.tt" } @nav_ids2 ), 1,
        '659 AC1: the skill page data-nav-id is the id exact as the DOM holds it, once, never mojibake from the per-page renderer' )
      or diag 'served [' . join( ' | ', map { show($_) } @nav_ids2 ) . ']';
    is( scalar @nav_ids2, 5,
        '659 AC1: exactly the five staged nav items stand on the dynamic road' )
      or diag 'served [' . join( ' | ', map { show($_) } @nav_ids2 ) . ']';

    # AC4: display decoding moves no lookup. The byte name loads
    # by its decoded-once bytes, the disk names stand byte for
    # byte, and the listing still spells the byte ids.
    write_bytes( $root . '/' . encode( 'UTF-8', "$zh-page659" ),
        encode( 'UTF-8', instruction_for( "$zh-page659", "ZHPAGE659 $zh" ) ) );
    my ( $zh_page, $zh_err ) = request( path => '/app/' . encode( 'UTF-8', "$zh-page659" ) );
    ok( $zh_page && $zh_page->[0] == 200
          && count_of( as_text( $zh_page->[2] ), "ZHPAGE659 $zh" ) == 1
          && $zh_page->[2] !~ /id="instruction-form"/,
        '659 AC4: a non-ASCII saved page still loads its own marker by its UTF-8 PATH_INFO bytes, never the editor' )
      or diag $zh_page ? "answered $zh_page->[0]" : "died: $zh_err";
    opendir my $nav_dh, "$root/nav" or die "opendir nav: $!";
    my @disk_nav = sort grep { $_ ne '.' && $_ ne '..' } readdir $nav_dh;
    closedir $nav_dh;
    is_deeply( \@disk_nav,
        [ sort 'ascii659.tt', encode( 'UTF-8', "$zh-lit659.tt" ),
            encode( 'UTF-8', "$cafe-dyn659.tt" ) ],
        '659 AC4: the nav names on disk stand byte for byte after the renders, nothing renamed for display' )
      or diag 'disk [' . join( ' | ', map { show($_) } @disk_nav ) . ']';
    my @listed = $store->list_saved_pages;
    ok( ( grep { $_ eq encode( 'UTF-8', "nav/$zh-lit659.tt" ) } @listed )
          && ( grep { $_ eq encode( 'UTF-8', "$zh-page659" ) } @listed ),
        '659 AC4: the listing still spells the byte ids the lookup uses, display decoding never reaches it' )
      or diag 'listed [' . join( ' | ', map { show($_) } @listed ) . ']';
}

# --- AC2: fragment redirect keeps params and fragment ------------
for my $case (
    [ 'ext1659', 'https://example.com/page#section', 'extra=11',
        'https://example.com/page?extra=11#section',
        'a fragment and no saved query' ],
    [ 'ext2659', 'https://example.com/page?a=1#section', 'extra=11',
        'https://example.com/page?a=1&extra=11#section',
        'a saved query and a fragment' ],
    [ 'ext3659', 'https://example.com/page#section', undef,
        'https://example.com/page#section',
        'a fragment and nothing incoming, the control' ],
    [ 'ext4659', 'https://example.com/page', 'extra=11',
        'https://example.com/page?extra=11',
        'no fragment at all, the control' ],
    [ 'ext5659', 'https://example.com/page#sec?x=1&y=2', 'extra=11',
        'https://example.com/page?extra=11#sec?x=1&y=2',
        'a question mark and an ampersand inside the fragment, which are fragment text and no query' ],
    [ 'ext6659', 'https://example.com/page?a=1#section', 'dd_render=1&extra=11',
        'https://example.com/page?a=1&extra=11#section',
        'the editor marker incoming beside an ordinary pair, the marker stripped and the pair before the fragment' ],
    [ 'ext7659', 'https://example.com/page?dd_render=1#section', 'extra=11',
        'https://example.com/page?extra=11#section',
        'the editor marker as the whole saved query, stripped to nothing and the pair still before the fragment' ],
    [ 'ext8659', 'https://example.com/page?a=1', 'extra=11&more=22',
        'https://example.com/page?a=1&extra=11&more=22',
        'a saved query, two incoming pairs and no fragment, the control' ],
    [ 'ext9659', 'https://example.com/page?a=1#section', 'extra=%E4%B8%AD%26x',
        'https://example.com/page?a=1&extra=%E4%B8%AD%26x#section',
        'a raw incoming pair whose escapes are data, an escaped ampersand included, carried whole' ],
    [ 'ext10659', 'https://example.com/page?a=1#section', 'dd_render=1',
        'https://example.com/page?a=1#section',
        'the editor marker alone incoming, nothing appended anywhere, the control' ],
  )
{
    my ( $id, $target, $query, $wanted, $label ) = @{$case};
    write_bytes( "$root/$id", "$target\n" );
    my ( $r, $err ) = request( path => "/app/$id",
        ( defined $query ? ( query => $query ) : () ) );
    is( $r && $r->[0] == 302 ? $r->[3]{Location} : ( $r ? "status $r->[0]" : "died: $err" ),
        $wanted,
        "659 AC2: an external bookmark with $label redirects 302 with the params before the fragment, exact" );
}
{
    my ( $r, $err ) = request( path => '/app/ext2659', method => 'POST', body => 'extra=11' );
    is( $r && $r->[0] == 302 ? $r->[3]{Location} : ( $r ? "status $r->[0]" : "died: $err" ),
        'https://example.com/page?a=1&extra=11#section',
        '659 AC2: the same bookmark posted to, its body params stand before the fragment too, never swallowed by it' );
    my ( $sk, $sk_err ) = request( path => '/app/skill659/link659', query => 'extra=11' );
    is( $sk && $sk->[0] == 302 ? $sk->[3]{Location} : ( $sk ? "status $sk->[0]" : "died: $sk_err" ),
        'https://example.com/sk?a=1&extra=11#sec659',
        '659 AC2: the skill raw URL beside them keeps its params before its fragment, the working face pinned' );
}

# --- AC3b: literal %00 ---------------------------------------------
write_bytes( "$root/a%00b",  instruction_for( 'a%00b',  'NULLITERAL659' ) );
write_bytes( "$root/ab659",  instruction_for( 'ab659',  'NEIGHBOUR659' ) );
sub tree_names {
    my ( $dir, $prefix ) = @_;
    $prefix //= '';
    opendir my $dh, $dir or return ();
    my @out;
    for my $name ( sort grep { $_ ne '.' && $_ ne '..' } readdir $dh ) {
        my $rel = $prefix eq '' ? $name : "$prefix/$name";
        push @out, $rel;
        my $path = File::Spec->catdir( $dir, $name );
        push @out, tree_names( $path, $rel ) if -d $path;
    }
    closedir $dh;
    return @out;
}
{
    my @listed = $store->list_saved_pages;
    is( scalar( grep { $_ eq 'a%00b' } @listed ), 1,
        '659 AC3b: a page file literally named a%00b is listed under that exact id, once' )
      or diag 'listed [' . join( ' | ', map { show($_) } @listed ) . ']';
    my ( $edit, $edit_err ) = request( path => '/app/a%00b/edit' );
    my @attrs = $edit ? ( $edit->[2] =~ /(?:href|data-play-url|action)="([^"]*)"/g ) : ();
    ok( $edit && $edit->[0] == 200
          && ( grep { $_ eq '/app/a%2500b' } @attrs )
          && !( grep { $_ eq '/app/a%00b' } @attrs ),
        '659 AC3b: its served href is exactly /app/a%2500b, the percent escaped, never /app/a%00b naming a NUL' )
      or diag $edit ? "answered $edit->[0]; attrs [" . join( ' | ', @attrs ) . ']'
                    : "died: $edit_err";
    my ($href) = grep { $_ eq '/app/a%2500b' } @attrs;
    # Follow the served spelling as PSGI hands it over: PATH_INFO
    # percent-decoded once.
    my ( $loaded, $load_err ) = defined $href
      ? request( path => uri_unescape($href) ) : ( undef, 'no href served' );
    ok( $loaded && $loaded->[0] == 200
          && count_of( $loaded->[2], 'NULLITERAL659' ) == 1
          && count_of( $loaded->[2], 'NEIGHBOUR659' ) == 0
          && $loaded->[2] !~ /id="instruction-form"/,
        '659 AC3b: following that href loads that page own marker once, not the neighbour and not the editor' )
      or diag $loaded ? "answered $loaded->[0]" : "died: $load_err";
    my @before = tree_names($root);
    for my $case (
        [ {},                    'plain' ],
        [ { query => 'dd_render=1' }, 'under dd_render' ],
      )
    {
        my ( $r, $err ) = request( path => "/app/a\x00b", %{ $case->[0] } );
        ok( $r && $r->[0] == 400 && count_of( $r->[2], 'NULLITERAL659' ) == 0,
            "659 AC3b: a real NUL byte in an id, $case->[1], is refused 400 and loads nothing" )
          or diag $r ? "answered $r->[0]: " . show( substr( $r->[2], 0, 120 ) ) : "died: $err";
    }
    is_deeply( [ tree_names($root) ], \@before,
        '659 AC3b: the refused NUL created no file, the whole tree stands as it stood' );
    my ( $near, $near_err ) = request( path => '/app/ab659' );
    ok( $near && $near->[0] == 200 && count_of( $near->[2], 'NEIGHBOUR659' ) == 1,
        '659 AC3b control: the ordinary neighbouring page still lists and loads its own marker' )
      or diag $near ? "answered $near->[0]" : "died: $near_err";
}

# --- AC3c: the named-page guard under dd_render --------------------
{
    my @markers = qw(PROVEDIT659 PROVSOURCE659 PROVACTION659 SKTEAMEDIT659 SKTEAMSOURCE659 SKINDEX659);
    for my $case (
        [ '/app/prov659/edit',                    'PROVEDIT659',     'a provider page named edit' ],
        [ '/app/prov659/source',                  'PROVSOURCE659',   'a provider page named source' ],
        [ '/app/prov659/action/run659',           'PROVACTION659',   'a provider page in an action shape' ],
        [ '/app/skill659/bookmarks/team/edit',    'SKTEAMEDIT659',   'a skill edit dashboard through its bookmarks alias' ],
        [ '/app/skill659/bookmarks/team/source',  'SKTEAMSOURCE659', 'a skill source dashboard through its bookmarks alias' ],
      )
    {
        my ( $path, $own, $label ) = @{$case};
        my ( $r, $err ) = request( path => $path, query => 'dd_render=1' );
        my $body = $r ? $r->[2] : '';
        my %counts = map { $_ => count_of( $body, $_ ) } @markers;
        ok( $r && $r->[0] == 200 && $counts{$own} == 1
              && !( grep { $_ ne $own && $counts{$_} } @markers )
              && $body !~ /id="instruction-form"/,
            "659 AC3c: $label, under dd_render, answers 200 with its own marker once, never the editor and never another page" )
          or diag $r ? "answered $r->[0]; counts "
              . join( ',', map { "$_=$counts{$_}" } @markers )
              . '; editor=' . ( $body =~ /id="instruction-form"/ ? 1 : 0 )
            : "died: $err";
    }
    for my $case (
        [ '/app/nothere659/edit',                    'a name that does not exist' ],
        [ '/app/prov659/ghost659/edit',              'a ghost under the provider prefix' ],
        [ '/app/skill659/bookmarks/team/ghost659/edit', 'a ghost through the skill alias' ],
      )
    {
        my ( $r, $err ) = request( path => $case->[0], query => 'dd_render=1' );
        my $body = $r ? $r->[2] : '';
        ok( $r && $r->[0] == 200 && $body =~ /id="instruction-form"/
              && !( grep { count_of( $body, $_ ) } @markers ),
            "659 AC3c negative: $case->[1], under dd_render, opens the editor as today and borrows no standing marker" )
          or diag $r ? "answered $r->[0]; editor=" . ( $body =~ /id="instruction-form"/ ? 1 : 0 )
                     : "died: $err";
    }
    my ( $plain, $plain_err ) = request( path => '/app/provplain659' );
    ok( $plain && $plain->[0] == 200 && count_of( $plain->[2], 'PROVPLAIN659' ) == 1,
        '659 AC3c control: the plain provider page beside them renders its own marker' )
      or diag $plain ? "answered $plain->[0]" : "died: $plain_err";
}

# --- AC3a: the provider action token --------------------------------
{
    for my $name (qw(zh emoji cafe ascii)) {
        my $text = $token_text{$name};
        my $page = eval { $resolver->load_provider_page( "provtok$name" . '659' ) };
        my $canon = $page ? eval { $page->canonical_instruction } : undef;
        ok( defined $canon && count_of( $canon, "TOK659-$text-END" ) == 1
              && ( $name eq 'ascii' || utf8::is_utf8($canon) ),
            "659 AC3a premise: the $name provider page loads with its text exact in the canonical instruction"
              . ( $name eq 'ascii' ? '' : ', flagged text the digest must encode whole' ) )
          or diag 'canon ' . show($canon);
        my @warnings;
        my $token = do {
            local $SIG{__WARN__} = sub { push @warnings, @_ };
            $page ? eval { $actions->encode_action_payload(
                page => $page, action => $action659, source => 'saved' ) } : undef;
        };
        my $encode_err = $@;
        my $back = defined $token ? eval { $actions->decode_action_payload($token) } : undef;
        ok( defined $token && $token =~ /\A[\x21-\x7e]+\z/ && !@warnings
              && $back && defined $canon && $back->{page_source} eq $canon
              && count_of( $back->{page_source}, "TOK659-$text-END" ) == 1
              && ( $back->{trusted_id} // '' ) =~ /\A[0-9a-f]{64}\z/,
            "659 AC3a: the $name provider token round trips through the real ActionRunner seam character for character, no wide-character warning or death, its trusted id a whole digest" )
          or diag 'token ' . ( defined $token ? 'stood' : "died: $encode_err" )
          . '; warnings [' . join( ' ', @warnings ) . ']; back '
          . show( $back ? $back->{page_source} : undef );
    }
    # Two instructions differing only in the non-ASCII text: one
    # id, one action, one source, so only that text can move the
    # token or the digest inside it.
    my @pair;
    for my $text ( $zh, $zh . $zi ) {
        my $page = Developer::Dashboard::PageDocument->from_instruction(
            instruction_for( 'tokpair659', "TOK659-$text-END" ) );
        my $token = eval { $actions->encode_action_payload(
            page => $page, action => $action659, source => 'saved' ) };
        push @pair, [ $token, defined $token ? eval { $actions->decode_action_payload($token) } : undef ];
    }
    ok( $pair[0][0] && $pair[1][0] && $pair[0][0] ne $pair[1][0],
        '659 AC3a: two instructions differing only in the non-ASCII text give different tokens' );
    ok( $pair[0][1] && $pair[1][1]
          && $pair[0][1]{trusted_id} ne $pair[1][1]{trusted_id},
        '659 AC3a: and different trusted ids, the digest took the non-ASCII text whole and never dropped or flattened it' )
      or diag 'trusted ' . show( $pair[0][1] && $pair[0][1]{trusted_id} )
      . ' against ' . show( $pair[1][1] && $pair[1][1]{trusted_id} );
    # Cafe alone cannot die in a digest, its one accented
    # character standing under 256, so round trip alone would
    # pass over a Latin-1 byte in the hash. The same instruction
    # as flagged text and as its UTF-8 byte spelling must meet
    # at one trusted id: encoded exactly once, never Latin-1,
    # never double encoded. No hash is reimplemented here; the
    # real seam answers both.
    my @cafe_pair;
    my $cafe_instruction = instruction_for( 'tokpair659', "TOK659-$cafe-END" );
    for my $spelling ( $cafe_instruction, encode( 'UTF-8', $cafe_instruction ) ) {
        my $page = Developer::Dashboard::PageDocument->from_instruction($spelling);
        my $token = eval { $actions->encode_action_payload(
            page => $page, action => $action659, source => 'saved' ) };
        push @cafe_pair,
          defined $token ? eval { $actions->decode_action_payload($token) } : undef;
    }
    ok( $cafe_pair[0] && $cafe_pair[1]
          && $cafe_pair[0]{trusted_id} eq $cafe_pair[1]{trusted_id},
        '659 AC3a: the cafe instruction as flagged text and as its UTF-8 bytes meet at one trusted id, the digest encoding it exactly once' )
      or diag 'trusted ' . show( $cafe_pair[0] && $cafe_pair[0]{trusted_id} )
      . ' against ' . show( $cafe_pair[1] && $cafe_pair[1]{trusted_id} );
}

# --- The wire: Dancer2 conversion, not handle() alone --------------
# handle() green proves nothing about the bytes a browser gets:
# DancerApp hands the body and headers to Dancer2, whose response
# encode could re-encode a flagged id or rewrite a Location and
# mojibake would ride green. These cells drive build_psgi_app
# through Local::PSGITest and judge the PSGI bytes.
{
    my $psgi = Developer::Dashboard::Web::DancerApp->build_psgi_app( app => $app );

    SKIP: {
        skip '659 wire non-ASCII filename cell: Perl readdir bytes on Windows are not wide-API truth (issue 661); this skip is not a pass', 4
          if $is_windows;
        my $res = Local::PSGITest::request( $psgi, GET 'http://127.0.0.1/app/plain659' );
        is( $res->code, 200,
            '659 wire premise: the page carrying the non-ASCII nav answers 200 through the PSGI app' );
        my $bytes = $res->content // '';
        my $text = eval { decode( 'UTF-8', $bytes, FB_CROAK | LEAVE_SRC ) };
        ok( defined $text && count_of( $text, "NAVLIT659 $zh" ) == 1
              && count_of( $text, "NAVDYN659 $cafe" ) == 1,
            '659 wire premise: the PSGI body is whole UTF-8, both nav body markers exact once, so only the ids are in question' )
          or diag 'body not whole UTF-8 or markers moved: ' . show( substr( $bytes, 0, 200 ) );
        my @ids = defined $text
          ? map { dom_attr($_) } ( $text =~ /data-nav-id="([^"]*)"/g ) : ();
        ok( ( grep { $_ eq "nav/$zh-lit659.tt" } @ids ) == 1
              && ( grep { $_ eq "nav/$cafe-dyn659.tt" } @ids ) == 1,
            '659 AC1 wire: the Chinese and cafe data-nav-id values are exact once in the PSGI bytes a browser receives, the Dancer2 encode included' )
          or diag 'served [' . join( ' | ', map { show($_) } @ids ) . ']';
        # The mojibake spelling itself: the UTF-8 bytes read as
        # Latin-1 characters. Its absence is what a double
        # encode at the Dancer2 seam would break.
        my $mojibake = join '', map { chr } unpack 'C*', encode( 'UTF-8', $zh );
        ok( defined $text && count_of( $text, $mojibake ) == 0,
            '659 AC1 wire: no Latin-1 mojibake of the Chinese id stands anywhere in the PSGI body' );
    }

    for my $case (
        [ 'http://127.0.0.1/app/ext2659?extra=11',
            'https://example.com/page?a=1&extra=11#section',
            'extra=11 beside a saved query and fragment' ],
        [ 'http://127.0.0.1/app/ext9659?extra=%E4%B8%AD%26x',
            'https://example.com/page?a=1&extra=%E4%B8%AD%26x#section',
            'a raw escaped pair, escapes as data, through the Dancer2 query road' ],
      )
    {
        my $res = Local::PSGITest::request( $psgi, GET $case->[0] );
        is( $res->code == 302 ? $res->header('Location') : 'status ' . $res->code,
            $case->[1],
            "659 AC2 wire: $case->[2] redirects 302 with the Location header whole and exact in the PSGI response" );
    }
}

done_testing();

__END__

=head1 NAME

t/1226-issue659-encoding-pins.t - nav id and fragment encoding, working faces pinned

=head1 PURPOSE

Pin issue 659. AC1: every data-nav-id site, saved literal,
saved page, skill literal and skill page, spells the id exact
as the DOM holds it, the ASCII control beside them, with the
nav bodies exact as the premise and no extra item standing.
AC4: lookup unchanged, the byte names on disk and in the
listing, a non-ASCII page loaded by its decoded-once bytes.
AC2: an external saved bookmark keeps its incoming params
before its fragment, saved query, editor marker strip, raw
escaped pairs, fragment text and posted params alike, the
skill raw URL pinned green beside it. AC3, regression pins
green on master: the provider action token through the real
ActionRunner seam for Chinese, emoji, cafe and ASCII, with a
differing pair; the literal a%00b page listed, its href
exactly /app/a%2500b and followed, a real NUL refused 400
with no file created; and the named-page guard under
dd_render for provider edit, source and action shapes and
skill alias edit and source, ghosts opening the editor.

=head1 WHY IT EXISTS

The issue 629 investigation found nav ids in the DOM mojibake
while their bodies stood exact, external fragment redirects
swallowing appended params into the fragment, and three faces
proven working but unpinned, free to regress in silence. A
substring pin would pass on mojibake beside an exact body, so
ids are read out of the served attributes and counted, markers
are distinct per page and counted, and the redirect Location
is judged whole and exact.

=head1 WHEN TO USE

When changing nav discovery or rendering, attribute escaping,
saved or skill URL forwarding, the action token digest, page
id validation, the saved page href, or the dd_render
named-page guard and its route shapes.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1226-issue659-encoding-pins.t

The file stages its own temp home, config providers, skill and
saved pages, and drives the real application handler in
process; it needs no server, no browser and no network, and
example.com targets are redirect spellings only, never
fetched. On Windows the non-ASCII filename cells are a named
skip, because Perl readdir bytes there are not wide-API truth;
every other cell runs on every leg.

=head1 WHAT USES IT

The issue 659 TDD cycle: these pins first, another pair
attacks them, the developer implements with the tests
unchanged, the original tester hostile-reads, then proof,
reviewers and the security scan. The AC3 faces are expected
green before any product change; one red there stops that
face and goes back to Ryan.

=head1 EXAMPLES

A Chinese saved literal nav fragment renders its body exact
and its data-nav-id is that Chinese id once, never the UTF-8
bytes read as Latin-1; a bookmark to a page with a saved query
and a fragment, asked with extra=11, redirects to the query
and the pair standing before the fragment, exact.

A page file literally named a%00b is listed, its href is
/app/a%2500b, following it loads its own marker, and a real
NUL id answers 400 with the tree unchanged; a provider page
named edit under dd_render renders its own marker, and a ghost
under the same prefix opens the editor borrowing nothing.

=cut
