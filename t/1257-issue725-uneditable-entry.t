# Issue 725 pins: a standing entry the editor never loaded is
# never saved over, in silence or at all.
#
# RED on master 8f50df56b (698/657/626/671 in), probed whole
# 20 Dec 2026 before pinning: every shape below opens as a blank
# template under "Editing this page / already holds its own
# blocks", and autosave, Save and Play each replace it whole and
# answer 200 - raw external, raw internal, corrupt, empty,
# binary, nested, non-ASCII, bookmarks-folder, and meta.codes,
# meta.head and meta.icon with arbitrary content. Two more doors
# stand on evidence and are pinned, because the destination is
# the posted BOOKMARK, not the route: the root instruction POST
# and a rename from a real page onto a raw entry both destroyed
# it 200. A guard keyed to the route, or to the blank template
# exact, greens the plain cells and leaves those.
#
# Two ticket statements were false live and are pinned as the
# safety truth, not as written. A corrupt skill page direct is
# not a standing 400 control: it answered 200 and created a
# local shadow, exactly the alias fault one route earlier, so it
# is a red refusal cell here. A corrupt skill alias bare road is
# 404 before any attempt and cannot "keep serving the skill";
# the pin is that it stays that same 404 with no blank shadow,
# while the valid alias keeps serving its marker.
#
# The contract, mechanism free: the server judges the disk at
# POST time. A refusal is 4xx, in words naming a standing entry
# the editor cannot edit and that nothing was saved or changed,
# never a 200 that reads as saved; the dashboards tree is byte
# for byte what it was and no other file in the home carries the
# entry's bytes (no backup, history, trash or staging copy; the
# empty entry has no bytes to search for, so its tree identity
# is the whole of that cell, named). The edit road answers 200
# or 409 telling the truth, with no instruction form and no
# blank template - no saveable blank. meta.codes, meta.head and
# meta.icon are never written by this road by name: arbitrary,
# parseable and missing alike. Deliberate replacement on disk
# stays: removing the entry makes the same address create.
#
# Ordering (627) is not re-litigated: a truly stale absent-base
# form may be answered by the conflict refusal first, so that
# cell judges 4xx, not saved, bytes whole. A carrier carrying
# the standing revision itself - the base the blank editor was
# served with on master, and the beacon/fetch face, one
# urlencoded autosave spelling - must meet the uneditable
# refusal, because ordering alone lets it write.
#
# Not gated, named: a rename onto another parseable saved page
# (627 ordering territory, no uneditable entry), directory-only
# ids (Ryan, 698: no page stands), an NFD standing name (625/661
# composition at the gate; the non-ASCII cell here is NFC), and
# showing raw bytes or a deliberate-replace flow (not ruled in).
# 625 is in flight, so composition is owed at the merge gate.
# Windows and macOS unrun locally, never passes; non-ASCII
# filename and symlink cells skip named on Windows.

use strict;
use warnings;

use Encode qw(decode encode FB_CROAK LEAVE_SRC);
use File::Find ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use URI::Escape qw(uri_escape);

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

delete @ENV{ grep { /^DEVELOPER_DASHBOARD_/ } keys %ENV };
my $home = tempdir( CLEANUP => 1 );
$ENV{HOME} = $home;
chdir $home or die "chdir $home: $!";
my $is_windows = $^O eq 'MSWin32';
diag "725 rig leg: $^O";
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
sub slurp_bytes {
    my ($path) = @_;
    open my $fh, '<', $path or return undef;
    binmode $fh;
    local $/;
    return <$fh> // '';
}
sub as_text {
    my ($s) = @_;
    $s //= '';
    return $s if utf8::is_utf8($s);
    return eval { decode( 'UTF-8', $s, FB_CROAK | LEAVE_SRC ) } // $s;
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
        $app->handle( remote_addr => '127.0.0.1',
            headers => { host => '127.0.0.1' }, %args );
    };
    return [ 'DIED', '', $@ // '', {} ] if !$r;
    my $body = $r->[2];
    if ( ref($body) eq 'HASH' && ref( $body->{stream} ) eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return [ $r->[0], $r->[1], as_text( $body // '' ), $r->[3] || {} ];
}
sub post_instruction {
    my ( $path, $query, %fields ) = @_;
    my $body = join '&',
      map { uri_escape($_) . '='
          . uri_escape( utf8::is_utf8( $fields{$_} ) ? encode( 'UTF-8', $fields{$_} ) : $fields{$_} ) }
      sort keys %fields;
    return request( method => 'POST', path => $path,
        ( $query ? ( query => $query ) : () ), body => $body );
}
sub template_for {
    my ( $id, $html ) = @_;
    $html //= 'Blank page';
    return "TITLE: Developer Dashboard\n$sep\nBOOKMARK: /app/$id\n$sep\nHTML:\n\n$html\n";
}
sub tree_of {
    my ($base) = @_;
    my %seen;
    File::Find::find(
        { no_chdir => 1, wanted => sub {
            return if !-f $_ || -l $_;
            $seen{ substr( $_, length $base ) } = slurp_bytes($_);
        } }, $base );
    return \%seen;
}
sub copies_of {
    my ( $needle, $except ) = @_;
    return [] if !defined $needle || $needle eq '';
    my @found;
    File::Find::find(
        { no_chdir => 1, wanted => sub {
            return if !-f $_ || -l $_ || $_ eq $except;
            my $bytes = slurp_bytes($_);
            push @found, $_ if defined $bytes && index( $bytes, $needle ) >= 0;
        } }, $home );
    return \@found;
}

# Words are judged on what the user sees: the editor script and
# style carry "cannot" and "standing" of their own, and a whole-
# body regex greened the blank master editor in the first run.
sub visible {
    my ($body) = @_;
    $body =~ s{<script\b[^>]*>.*?</script>}{}gsi;
    $body =~ s{<style\b[^>]*>.*?</style>}{}gsi;
    return $body;
}
my $UNEDITABLE = qr/(?:cannot|can not|can't|not editable|uneditable|not a saved page)/i;
my $STANDING   = qr/(?:stands|standing|exists|already|bookmark)/i;
my $NOT_SAVED  = qr/(?:nothing was (?:saved|changed|written)|not saved|not changed|unchanged)/i;

sub pin_refusal {
    my ( $label, $r, $disk, $content, $needle, $tree_before ) = @_;
    ok( $r->[0] =~ /\A4[0-9][0-9]\z/
          && visible( $r->[2] ) =~ $UNEDITABLE && visible( $r->[2] ) =~ $STANDING
          && visible( $r->[2] ) =~ $NOT_SAVED,
        "$label: refused 4xx in words, standing and uneditable, nothing saved, never 200" )
      or diag "status=$r->[0] body=" . substr( $r->[2] =~ s/\s+/ /gr, 0, 240 );
    is( slurp_bytes($disk), $content, "$label: the entry byte for byte unchanged" );
    is_deeply( tree_of($root), $tree_before,
        "$label: the dashboards tree whole byte-identical, nothing truncated or shadowed" );
    is_deeply( copies_of( $needle, $disk ), [],
        "$label: no backup, history, trash or staging copy of the entry anywhere in the home" );
    return;
}
sub pin_truthful_edit {
    my ( $label, $r ) = @_;
    ok( ( $r->[0] == 200 || $r->[0] == 409 )
          && visible( $r->[2] ) =~ $UNEDITABLE && visible( $r->[2] ) =~ $STANDING,
        "$label: the edit road names it standing and uneditable" )
      or diag "status=$r->[0] body=" . substr( $r->[2] =~ s/\s+/ /gr, 0, 240 );
    is_deeply(
        { form     => index( $r->[2], 'id="instruction-form"' ) >= 0 ? 1 : 0,
          blank    => index( $r->[2], 'Blank page' ) >= 0 ? 1 : 0,
          missing  => index( $r->[2], 'does not exist yet' ) >= 0 ? 1 : 0,
          existing => index( $r->[2], 'already holds its own blocks' ) >= 0 ? 1 : 0,
          invite   => index( $r->[2], 'save this page to create it' ) >= 0 ? 1 : 0 },
        { form => 0, blank => 0, missing => 0, existing => 0, invite => 0 },
        "$label: no saveable blank, no missing claim, no existing-blocks claim, no invitation" );
    return;
}

# A real page the internal bookmark points at, proven served, so
# the raw internal cell is a working bookmark in fact.
write_bytes( "$root/real725",
    "TITLE: R725\n$sep\nBOOKMARK: real725\n$sep\nHTML: <p>REAL725</p>\n" );
is( request( path => '/app/real725' )->[0], 200,
    'premise: the real page stands and serves before any cell' );

my @shapes = (
    [ 'raw external', 'rawx725', "https://example.com/keep725x\n", 'keep725x' ],
    [ 'raw internal', 'rawin725', "/app/real725\n", "/app/real725\n" ],
    [ 'corrupt', 'corrupt725', "CORRUPT725 {{{ no sections here\n", 'CORRUPT725' ],
    [ 'truncated-empty', 'empty725', '', '' ],
    [ 'binary garbage', 'binary725', "\x00\x01\xff\xfeBIN725\x80\x81", 'BIN725' ],
    [ 'nested raw', 'team/rawdeep725', "https://example.com/deep725\n", 'deep725' ],
    [ 'non-ASCII raw', encode( 'UTF-8', $zh . 'raw725' ),
      "https://example.com/zh725\n", 'zh725' ],
    [ 'bookmarks-folder raw', 'bookmarks/rawbm725',
      "https://example.com/bm725\n", 'bm725' ],
    [ 'meta.codes by name', 'meta.codes', "ARBITRARY725C codes\n", 'ARBITRARY725C' ],
    [ 'meta.head by name',  'meta.head',  "ARBITRARY725H head\n",  'ARBITRARY725H' ],
    [ 'meta.icon by name',  'meta.icon',  "ARBITRARY725I icon\n",  'ARBITRARY725I' ],
);

# Every shape, every road, restaged before each road so no road
# can green on another road's destruction. The autosave carries
# typed content, not the blank template exact, so a guard that
# recognises only the untouched template reds; Save and Play
# carry the unchanged blank, the no-edit click in fact. Beacon
# and fetch are this same urlencoded autosave spelling on the
# server; the carrier with ordering stands in its own cell below.
for my $shape (@shapes) {
    my ( $name, $id, $content, $needle ) = @$shape;
  SKIP: {
    skip 'non-ASCII filename road on Windows is not wide-API truth here (661); not a pass', 15
      if $is_windows && $name eq 'non-ASCII raw';
    my @roads = (
        [ 'blur autosave typed', sub {
            post_instruction( "/app/$id/edit", undef, mode => 'edit', dd_autosave => 1,
                instruction => template_for( $id, '<p>TYPED725</p>' ) ) } ],
        [ 'Save unchanged', sub {
            post_instruction( "/app/$id/edit", undef, mode => 'edit',
                instruction => template_for($id) ) } ],
        [ 'Play unchanged', sub {
            post_instruction( "/app/$id", 'dd_play=1', mode => 'render',
                instruction => template_for($id) ) } ],
    );
    for my $road (@roads) {
        my ( $road_name, $act ) = @$road;
        write_bytes( "$root/$id", $content );
        is( slurp_bytes("$root/$id"), $content,
            "725 premise: $name stands byte exact before $road_name" );
        my $before = tree_of($root);
        pin_refusal( "725 $name $road_name", $act->(), "$root/$id", $content, $needle, $before );
    }
    write_bytes( "$root/$id", $content );
    pin_truthful_edit( "725 $name edit", request( path => "/app/$id/edit" ) );
    is( slurp_bytes("$root/$id"), $content,
        "725 $name edit: the GET stored nothing, byte-identical after" );
  }
}

# --- The other doors to the same disk ----------------------------
{
    my ( $id, $content ) = ( 'rawx725', "https://example.com/keep725x\n" );
    my @doors = (
        [ 'root autosave', sub {
            post_instruction( '/', undef, mode => 'edit', dd_autosave => 1,
                instruction => template_for( $id, '<p>ROOT725</p>' ) ) } ],
        [ 'root Save', sub {
            post_instruction( '/', undef, mode => 'edit', instruction => template_for($id) ) } ],
        [ 'rename from a real page onto the raw entry', sub {
            post_instruction( '/app/real725/edit', undef, mode => 'edit',
                instruction => template_for( $id, '<p>RENAME725</p>' ) ) } ],
        [ 'direct full deliberate-looking page', sub {
            post_instruction( "/app/$id/edit", undef, mode => 'edit',
                instruction => "TITLE: Mine725\n$sep\nBOOKMARK: /app/$id\n$sep\nHTML: <p>FULL725</p>\n" ) } ],
    );
    for my $door (@doors) {
        my ( $name, $act ) = @$door;
        write_bytes( "$root/$id", $content );
        my $before = tree_of($root);
        pin_refusal( "725 door $name", $act->(), "$root/$id", $content, 'keep725x', $before );
    }

    # The carrier face: the standing revision itself as base, the
    # base the blank editor was served with on master. Ordering
    # lets this write; only the disk judgement refuses it.
    write_bytes( "$root/$id", $content );
    my $revision = $store->saved_page_revision($id);
    ok( defined $revision && $revision =~ /\A[0-9a-f]{64}\z/,
        '725 premise: the standing entry has a real revision to carry as base' );
    my $before = tree_of($root);
    pin_refusal( '725 beacon/fetch carrier with the standing base',
        post_instruction( "/app/$id/edit", undef, mode => 'edit', dd_autosave => 1,
            dd_ordering => 'v1:' . ( $revision // '' ) . ':' . ( 'a' x 32 ) . ':1766000000000:1',
            instruction => template_for( $id, '<p>BEACON725</p>' ) ),
        "$root/$id", $content, 'keep725x', $before );

    # A truly stale form: served while missing, the entry lands on
    # disk after, then the captured form is replayed whole. The
    # 627 conflict may answer first; either loud refusal stands,
    # the bytes are the judgement.
    unlink "$root/stale725";
    my $g = request( path => '/app/stale725/edit' );
    my ($ordering) = $g->[2] =~ m{name="dd_ordering"[^>]*value="([^"]+)"};
    ok( $g->[0] == 200 && defined $ordering && $ordering =~ /\Av1:absent:/,
        '725 premise: the stale form was truly served missing, absent base in hand' );
    write_bytes( "$root/stale725", "https://example.com/stale725\n" );
    my $r = post_instruction( '/app/stale725/edit', undef, mode => 'edit', dd_autosave => 1,
        dd_ordering => $ordering // '', instruction => template_for('stale725') );
    ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && $r->[2] =~ $NOT_SAVED,
        '725 stale replay: refused 4xx and not saved, a missing claim is never believed' )
      or diag "status=$r->[0] body=" . substr( $r->[2] =~ s/\s+/ /gr, 0, 240 );
    is( slurp_bytes("$root/stale725"), "https://example.com/stale725\n",
        '725 stale replay: the entry byte for byte unchanged' );

    # Removing the entry on disk first: the same address is
    # genuinely missing and the same post creates normally.
    unlink "$root/$id";
    $r = post_instruction( "/app/$id/edit", undef, mode => 'edit',
        instruction => template_for( $id, '<p>MADE725</p>' ) );
    is( $r->[0], 200, '725 control: entry removed on disk, the same Save answers 200' );
    ok( index( slurp_bytes("$root/$id") // '', 'MADE725' ) >= 0,
        '725 control: and the page is created with the posted content whole' );
    unlink "$root/$id";
}

# --- meta names, parseable and missing ---------------------------
for my $name (qw(meta.codes meta.head meta.icon)) {
    my $content = "TITLE: M725\n$sep\nBOOKMARK: $name\n$sep\nHTML: <p>METAPARSE725</p>\n";
    write_bytes( "$root/$name", $content );
    my $before = tree_of($root);
    pin_refusal( "725 $name parseable Save",
        post_instruction( "/app/$name/edit", undef, mode => 'edit',
            instruction => template_for($name) ),
        "$root/$name", $content, 'METAPARSE725', $before );
    pin_truthful_edit( "725 $name parseable edit", request( path => "/app/$name/edit" ) );
    unlink "$root/$name";
    my $r = post_instruction( "/app/$name/edit", undef, mode => 'edit',
        instruction => template_for($name) );
    ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && !-e "$root/$name",
        "725 $name missing: never written by this road by name, refused and nothing created" )
      or diag "status=$r->[0] exists=" . ( -e "$root/$name" ? 1 : 0 );
    unlink "$root/$name";
}

# --- Skill alias and direct, valid and corrupt -------------------
my $skill_dir = File::Spec->catdir( $home, '.developer-dashboard',
    'skills', 'skill725', 'dashboards' );
my $skill_index = "TITLE: S725\n$sep\nBOOKMARK: skill725/index\n$sep\nHTML: <p>SK725</p>\n";
my $skill_bad   = "CORRUPT SKILL725 {{{\n";
write_bytes( "$skill_dir/index",  $skill_index );
write_bytes( "$skill_dir/bad725", $skill_bad );
{
    my $bare = request( path => '/app/skill725/bookmarks/index' );
    ok( $bare->[0] == 200 && index( $bare->[2], 'SK725' ) >= 0,
        '725 premise: the valid alias bare road serves the skill marker' );
    pin_truthful_edit( '725 valid alias edit',
        request( path => '/app/skill725/bookmarks/index/edit' ) );
    for my $road (
        [ 'autosave', sub { post_instruction( '/app/skill725/bookmarks/index/edit', undef,
            mode => 'edit', dd_autosave => 1,
            instruction => template_for( 'skill725/bookmarks/index', '<p>TYPED725</p>' ) ) } ],
        [ 'Save', sub { post_instruction( '/app/skill725/bookmarks/index/edit', undef,
            mode => 'edit', instruction => template_for('skill725/bookmarks/index') ) } ],
        [ 'Play', sub { post_instruction( '/app/skill725/bookmarks/index', 'dd_play=1',
            mode => 'render', instruction => template_for('skill725/bookmarks/index') ) } ],
      )
    {
        my ( $name, $act ) = @$road;
        unlink "$root/skill725/bookmarks/index";
        my $before = tree_of($root);
        my $r = $act->();
        ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && $r->[2] =~ $NOT_SAVED,
            "725 valid alias $name: refused 4xx, not saved, never a blank shadow 200" )
          or diag "status=$r->[0] body=" . substr( $r->[2] =~ s/\s+/ /gr, 0, 240 );
        is_deeply( tree_of($root), $before,
            "725 valid alias $name: no shadow file, the dashboards tree byte-identical" );
        is( slurp_bytes("$skill_dir/index"), $skill_index,
            "725 valid alias $name: the skill file byte-identical" );
    }
    $bare = request( path => '/app/skill725/bookmarks/index' );
    ok( $bare->[0] == 200 && index( $bare->[2], 'SK725' ) >= 0
          && index( $bare->[2], 'Blank page' ) < 0,
        '725 valid alias: the bare road still serves the skill, no blank over it' );

    is( request( path => '/app/skill725/bookmarks/bad725' )->[0], 404,
        '725 premise: the corrupt alias bare road is 404 today, it cannot serve the skill' );
    pin_truthful_edit( '725 corrupt alias edit',
        request( path => '/app/skill725/bookmarks/bad725/edit' ) );
    my $before = tree_of($root);
    my $r = post_instruction( '/app/skill725/bookmarks/bad725/edit', undef,
        mode => 'edit', instruction => template_for('skill725/bookmarks/bad725') );
    ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && $r->[2] =~ $NOT_SAVED,
        '725 corrupt alias Save: refused 4xx, not saved' )
      or diag "status=$r->[0]";
    is_deeply( tree_of($root), $before,
        '725 corrupt alias Save: no shadow, tree byte-identical' );
    is( request( path => '/app/skill725/bookmarks/bad725' )->[0], 404,
        '725 corrupt alias: the bare road stays its same 404, no blank served in its place' );
    is( slurp_bytes("$skill_dir/bad725"), $skill_bad,
        '725 corrupt alias: the skill bytes whole' );

    # Corrupt direct: 200 with a shadow on master, not the 400
    # control the ticket named. Same class, same refusal.
    $before = tree_of($root);
    $r = post_instruction( '/app/skill725/bad725/edit', undef,
        mode => 'edit', instruction => template_for('skill725/bad725') );
    ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && $r->[2] =~ $NOT_SAVED,
        '725 corrupt skill direct Save: refused 4xx, not saved (200 shadow on master)' )
      or diag "status=$r->[0]";
    is_deeply( tree_of($root), $before,
        '725 corrupt skill direct: no shadow, tree byte-identical' );

    # Genuinely missing alias page beside standing ones: no
    # over-refusal, create-by-URL stands.
    $r = post_instruction( '/app/skill725/bookmarks/gone725/edit', undef,
        mode => 'edit',
        instruction => template_for( 'skill725/bookmarks/gone725', '<p>GONE725</p>' ) );
    is( $r->[0], 200, '725 control: a genuinely missing alias page still creates 200' );
    ok( index( slurp_bytes("$root/skill725/bookmarks/gone725") // '', 'GONE725' ) >= 0,
        '725 control: the missing alias page stands on disk with its content' );
}

# --- Controls: working behaviour does not move -------------------
{
    my $g = request( path => '/app/real725/edit' );
    ok( $g->[0] == 200 && index( $g->[2], 'REAL725' ) >= 0
          && index( $g->[2], 'id="instruction-form"' ) >= 0,
        '725 control: a normal saved page opens its own blocks with its form' );
    my $r = post_instruction( '/app/real725/edit', undef, mode => 'edit',
        instruction => "TITLE: R725\n$sep\nBOOKMARK: real725\n$sep\nHTML: <p>REAL725EDITED</p>\n" );
    is( $r->[0], 200, '725 control: a normal saved edit saves 200' );
    ok( index( slurp_bytes("$root/real725") // '', 'REAL725EDITED' ) >= 0,
        '725 control: the edited content stands on disk' );

    write_bytes( "$root/trunc725",
        "TITLE: T725\n$sep\nBOOKMARK: trunc725\n$sep\nHTML: <p>TRUNC725 kept" );
    $g = request( path => '/app/trunc725/edit' );
    my ($source) = $g->[2] =~ m{<textarea class="instruction-source"[^>]*>(.*?)</textarea>}s;
    $source //= '';
    $source =~ s/&lt;/</g; $source =~ s/&gt;/>/g; $source =~ s/&quot;/"/g;
    $source =~ s/&#39;/'/g; $source =~ s/&amp;/&/g;
    ok( $g->[0] == 200 && index( $source, 'TRUNC725' ) >= 0,
        '725 control premise: the parseable truncated page shows its real content' );
    $r = post_instruction( '/app/trunc725/edit', undef, mode => 'edit', instruction => $source );
    is( $r->[0], 200, '725 control: the parseable truncated page saves 200' );
    ok( index( slurp_bytes("$root/trunc725") // '', 'TRUNC725' ) >= 0,
        '725 control: its content is kept whole through the save' );

    $r = post_instruction( '/app/made725/edit', undef, mode => 'edit', dd_autosave => 1,
        instruction => template_for( 'made725', '<p>MADE725B</p>' ) );
    is( $r->[0], 200, '725 control: a genuinely missing page is created by URL 200' );
    ok( index( slurp_bytes("$root/made725") // '', 'MADE725B' ) >= 0,
        '725 control: the created page carries its content' );

    is( request( path => '/app/gone725/edit' )->[2] =~ /does not exist yet/ ? 1 : 0, 1,
        '725 control: the 698 missing words stand beside the uneditable road' );
    my $root_page = request( path => '/' );
    ok( index( $root_page->[2], 'Start a new page' ) >= 0,
        '725 control: the 671 blank root card stands beside it' );

    $r = post_instruction( '/app/skill725/edit', undef, mode => 'edit',
        instruction => template_for('skill725') );
    is( $r->[0], 409, '725 control: a valid skill page direct stays read-only 409' );
    is( request( path => '/app/rawin725/edit', remote_addr => '192.168.1.50' )->[0], 401,
        '725 control: an outsider is 401 before the editor, standing entry or none' );

  SKIP: {
    skip 'symlink staging on Windows is not judged here; not a pass', 4 if $is_windows;
    write_bytes( "$home/outside725.txt", "OUTSIDE725\n" );
    symlink "$home/outside725.txt", "$root/link725" or die "symlink: $!";
    symlink "$home/nope725", "$root/broken725" or die "symlink: $!";
    for my $id (qw(link725 broken725)) {
        my $rr = post_instruction( "/app/$id/edit", undef, mode => 'edit',
            instruction => template_for($id) );
        is( $rr->[0], 400, "725 control: $id keeps its exact 400" );
        ok( -l "$root/$id" && ( slurp_bytes("$home/outside725.txt") // '' ) eq "OUTSIDE725\n",
            "725 control: $id link and outside target untouched" );
    }
  }
}

done_testing();

__END__

=head1 NAME

t/1257-issue725-uneditable-entry.t - a standing entry the
editor never loaded is never saved over

=head1 PURPOSE

Pin the server disk judgement for every uneditable standing
shape across autosave, Save, Play, the root door, a rename onto
the entry, a direct full page, a carrier with the standing
revision and a stale absent form: 4xx in words, bytes and tree
byte-identical, no copy anywhere in the home, a truthful edit
road with no saveable blank, meta names by name, skill alias
and direct valid and corrupt, and the working controls.

=head1 WHY IT EXISTS

On master 8f50df56b a valid raw bookmark opened blank and one
Save click replaced it for good, 200, no warning and no copy.
The editor never carried the standing bytes, so the server
could not tell deliberate replacement from never having seen
the entry, and treated both as a clean save.

=head1 WHEN TO USE

Run on every change to the editor save roads, the missing or
standing editor, page ordering, skill alias resolution, or the
page store write seat, and on the Windows and macOS proof legs.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1257-issue725-uneditable-entry.t

=head1 WHAT USES IT

The 725 pair gates, the cross-pair pin attack, the hostile
read, and the branch proof pack beside t/1251 and t/1252.

=head1 EXAMPLES

A raw bookmark met by a typed autosave is refused 4xx naming a
standing uneditable entry and nothing saved, its bytes whole;
the same address with the entry removed on disk creates 200.

=cut
