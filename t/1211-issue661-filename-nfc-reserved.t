use strict;
use warnings;

use Encode qw(decode encode);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;
use Unicode::Normalize qw(NFC NFD);
use URI::Escape qw(uri_escape_utf8);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;

# Issue 661, Michael's ruling of 19 Dec 2026: NFC everywhere, and
# reserved names refused everywhere, a standing POSIX CON
# invalidated honestly. Revised after June's cross-pair attack.
# Number: t/1211 is this file's alone (660 renumbered to 1213;
# 1210=633/655, 1212=626, 1213=628/660, 1214=630).
#
# Three kinds of cell, never blurred:
# GATING (the ruling, plus safety overwrites): NFC one page on
# POSIX legs - disk, listing, loaded document id, wire ack id and
# play_url href; reserved names refused in words on every leg, in
# any component, load included; illegal, ADS and stripped shapes
# that today overwrite a standing page or die at the operating
# system; no data loss for standing NFD and CON files; the POSIX
# 255/256 byte boundary; the real app handler answering 400.
# EVIDENCE-ONLY (diagged, never gated, no mechanism prejudged):
# Windows Unicode, codepage and length - Perl readdir bytes are
# not wide-API truth, ANSI mojibake can round-trip, a correct
# wide fix may not spell disk as UTF-8 bytes, and a 100-CJK
# mandate would silently order an unruled Unicode filename
# rewrite; APFS case folding on macOS likewise. AC3 splitting of
# what that evidence becomes is Ryan's, not this file's.
# RULING-OWED (named, not prescribed): what a standing NFD page
# or standing CON is offered as - rescue, migrate, quarantine or
# leave - and what saving the NFC spelling over a standing NFD
# file does. Only no data loss is gated: the bytes stand whole,
# never deleted or vanished silently. Percent-literal is settled
# the other way: the t/1191 contract wins, %43ON is a legal
# literal name and a control here, never decoded into CON.
#
# AC1 table: every shape diags one "661 table" line - result or
# status, disk names, ack or returned id - so one proof run is
# the table per shape per leg. A named skip is never a pass.
# Wire bound: the real Web::App handle() road the neighbours use
# (t/1191), loopback, autosave ack and routes whole; not TCP,
# Dancer2 or a remote authenticated session.

delete @ENV{ grep { /^DEVELOPER_DASHBOARD_/ } keys %ENV };
my $base = tempdir( CLEANUP => 1 );
chdir $base or die "chdir $base: $!";

my $is_windows = $^O eq 'MSWin32';
diag "661 rig leg: $^O";

sub new_store {
    my $home = tempdir( CLEANUP => 1 );
    $ENV{HOME} = $home;
    chdir $home or die "chdir $home: $!";
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $store = Developer::Dashboard::PageStore->new( paths => $paths );
    make_path( $paths->dashboards_root );
    return ( $store, $paths );
}

# One printable spelling for the table: bytes, non-ASCII escaped,
# long names cut with their length named.
sub show {
    my ($s) = @_;
    return '-' if !defined $s;
    $s = encode( 'UTF-8', $s ) if utf8::is_utf8($s);
    my $len = length $s;
    $s = substr( $s, 0, 60 ) . "...($len bytes)" if $len > 70;
    $s =~ s/([^\x20-\x7e])/sprintf '\\x%02x', ord $1/ge;
    return $s;
}

sub tree_names {
    my ( $root, $prefix ) = @_;
    $prefix //= '';
    opendir my $dh, $root or return ();
    my @out;
    for my $name ( sort grep { $_ ne '.' && $_ ne '..' } readdir $dh ) {
        my $rel = $prefix eq '' ? $name : "$prefix/$name";
        push @out, $rel;
        my $path = File::Spec->catdir( $root, $name );
        push @out, tree_names( $path, $rel ) if -d $path;
    }
    closedir $dh;
    return @out;
}

sub table_row {
    my ( $label, $result, $paths, $returned ) = @_;
    diag '661 table | ' . show($label)
      . ' | ' . show($result)
      . ' | disk=[' . join( ',', map { show($_) } tree_names( $paths->dashboards_root ) ) . ']'
      . ' | ack/returned=' . show($returned);
}

sub try_save {
    my ( $store, $id, $marker ) = @_;
    my $page = Developer::Dashboard::PageDocument->new(
        id => $id, title => 'T661', layout => { body => $marker } );
    my $file = eval { $store->save_page($page) };
    my $err  = $@ // '';
    $err =~ s/\s+at \S+ line \d+.*//s;
    return ( $file, $err );
}

sub try_load {
    my ( $store, $id ) = @_;
    my $page = eval { $store->load_saved_page($id) };
    my $err  = $@ // '';
    $err =~ s/\s+at \S+ line \d+.*//s;
    return ( $page, $err );
}

sub body_of {
    my ($page) = @_;
    return $page ? ( $page->as_hash->{layout}{body} // '' ) : '<none>';
}

sub id_bytes {
    my ($id) = @_;
    return '<none>' if !defined $id;
    return utf8::is_utf8($id) ? encode( 'UTF-8', $id ) : $id;
}

# A refusal is the product's own words, never an operating system
# death carrying a path, and the whole tree - folders included,
# not root names only - stands exactly as it stood.
sub refused_cleanly {
    my ( $store, $paths, $id, $label ) = @_;
    my @before = tree_names( $paths->dashboards_root );
    my ( $file, $err ) = try_save( $store, $id, "marker-$label" );
    my @after = tree_names( $paths->dashboards_root );
    table_row( $label, $file ? 'saved' : "refused: $err", $paths, $file ? $id : undef );
    return ok( !$file && $err =~ /Invalid page (?:id|path)/
          && join( "\0", @before ) eq join( "\0", @after ),
        "661 $label: refused in words on this leg, whole tree unchanged" );
}

# --- Premises: the two spellings really are two byte strings ---
my $nfc_text  = decode( 'UTF-8', "caf\xc3\xa9661" );    # cafe + U+00E9
my $nfd_text  = NFD($nfc_text);
my $nfc_bytes = encode( 'UTF-8', $nfc_text );
my $nfd_bytes = encode( 'UTF-8', $nfd_text );
isnt( $nfc_bytes, $nfd_bytes, '661 premise: NFC and NFD spellings differ in bytes' );
is( NFC($nfd_text), $nfc_text, '661 premise: NFC of the NFD spelling is the NFC spelling' );

# --- Windows Unicode/length/codepage: evidence only, see header ---
if ($is_windows) {
    my ( $store, $paths ) = new_store();
    my $cjk    = decode( 'UTF-8', "\xe4\xb8\xad\xe6\x96\x87661" );
    my $cjk100 = decode( 'UTF-8', "\xe4\xb8\xad" ) x 100;
    my $long   = NFD( decode( 'UTF-8', "\xc3\xa9" ) ) x 90;
    for my $case (
        [ 'windows-evidence NFD cafe',   $nfd_text ],
        [ 'windows-evidence NFC cafe',   $nfc_text ],
        [ 'windows-evidence Chinese',    $cjk ],
        [ 'windows-evidence 100 CJK',    $cjk100 ],
        [ 'windows-evidence long NFD',   $long ],
        [ 'windows-evidence 255 ASCII',  'a' x 255 ],
        [ 'windows-evidence 256 ASCII',  'a' x 256 ],
      )
    {
        my ( $file, $err ) = try_save( $store, $case->[1], 'evidence-661' );
        my ( $page, $lerr ) = try_load( $store, $case->[1] );
        table_row( $case->[0],
            ( $file ? 'saved' : "refused: $err" )
              . '; load=' . ( $page ? body_of($page) : $lerr )
              . '; listing=[' . join( ',', map { show($_) } $store->list_saved_pages ) . ']',
            $paths, $page ? $page->id : undef );
    }
  SKIP: {
        skip 'Windows Unicode/codepage/length is evidence-only above; scope unruled, AC3 split is Ryan\'s', 1;
    }
}

# --- NFC everywhere, POSIX gating: one page, however spelled ---
if ( !$is_windows ) {
    my ( $store, $paths ) = new_store();
    my ( $file, $err ) = try_save( $store, $nfd_text, 'nfd-first-661' );
    table_row( 'NFC save NFD spelling', $file ? 'saved' : "refused: $err", $paths, $file ? $nfd_text : undef );
    ok( $file, '661 NFC: a page saved under the NFD spelling is accepted' ) or diag $err;
    is_deeply( [ tree_names( $paths->dashboards_root ) ], [$nfc_bytes],
        '661 NFC: the one name on disk is the NFC bytes, not the spelling that arrived' );

    my ($by_nfc) = try_load( $store, $nfc_text );
    my ($by_nfd) = try_load( $store, $nfd_text );
    is( body_of($by_nfc), 'nfd-first-661', '661 NFC: the NFC spelling opens the NFD-saved page' );
    is( body_of($by_nfd), 'nfd-first-661', '661 NFC: the NFD spelling opens the same page' );
    is( id_bytes( $by_nfd ? $by_nfd->id : undef ), $nfc_bytes,
        '661 NFC: the loaded document id is NFC, not the spelling asked for or typed' );

    my ( $file2, $err2 ) = try_save( $store, $nfc_text, 'nfc-second-661' );
    table_row( 'NFC save NFC spelling', $file2 ? 'saved' : "refused: $err2", $paths, $nfc_text );
    ok( $file2, '661 NFC: saving the NFC spelling is accepted' ) or diag $err2;
    is_deeply( [ tree_names( $paths->dashboards_root ) ], [$nfc_bytes],
        '661 NFC: two spellings never fork into two files' );
    my ($again) = try_load( $store, $nfd_text );
    is( body_of($again), 'nfc-second-661',
        '661 NFC: the NFD spelling reads the newer save, not a stale twin' );
    is_deeply( [ $store->list_saved_pages ], [$nfc_bytes],
        '661 NFC: the listing spells the id NFC, once' );

    # The form boundary: unflagged UTF-8 bytes, NFD, same page.
    my ( $file3, $err3 ) = try_save( $store, $nfd_bytes, 'bytes-third-661' );
    table_row( 'NFC save NFD form bytes', $file3 ? 'saved' : "refused: $err3", $paths, $nfd_bytes );
    ok( $file3, '661 NFC: NFD as form bytes is accepted' ) or diag $err3;
    my ($by_bytes) = try_load( $store, $nfc_text );
    is( body_of($by_bytes), 'bytes-third-661',
        '661 NFC: bytes and text boundaries name the one page' );
    is_deeply( [ tree_names( $paths->dashboards_root ) ], [$nfc_bytes],
        '661 NFC: still one file after the bytes save' );

    # Nested: folder and leaf both canonical.
    my $dir_nfc    = decode( 'UTF-8', "dossier\xc3\xa9661" );
    my $nested_nfd = NFD($dir_nfc) . '/' . $nfd_text;
    my ( $nfile, $nerr ) = try_save( $store, $nested_nfd, 'nested-661' );
    table_row( 'NFC nested NFD', $nfile ? 'saved' : "refused: $nerr", $paths, $nested_nfd );
    ok( $nfile, '661 NFC: a nested NFD id is accepted' ) or diag $nerr;
    my ($nested) = try_load( $store, $dir_nfc . '/' . $nfc_text );
    is( body_of($nested), 'nested-661', '661 NFC: the nested NFC spelling opens it' );
    is( id_bytes( $nested ? $nested->id : undef ),
        encode( 'UTF-8', $dir_nfc ) . '/' . $nfc_bytes,
        '661 NFC: the nested loaded document id is NFC in both components' );
    my $dir_nfd_bytes = encode( 'UTF-8', NFD($dir_nfc) );
    ok( !scalar( grep { index( $_, $dir_nfd_bytes ) == 0 || $_ eq $nfd_bytes }
            tree_names( $paths->dashboards_root ) ),
        '661 NFC: no NFD folder or leaf stands anywhere in the tree' );

    # APFS case folding: evidence only, unruled what two case
    # spellings should mean; the leg that folds says what it does.
    if ( $^O eq 'darwin' ) {
        my ( $cstore, $cpaths ) = new_store();
        try_save( $cstore, 'Case661', 'upper-661' );
        my ( $cf, $ce ) = try_save( $cstore, 'case661', 'lower-661' );
        my ($cp) = try_load( $cstore, 'Case661' );
        table_row( 'apfs-evidence Case661 then case661',
            ( $cf ? 'saved' : "refused: $ce" ) . '; Case661 reads ' . body_of($cp),
            $cpaths, 'case661' );
    }
}

# --- Reserved names refused everywhere, every leg ---
{
    my ( $store, $paths ) = new_store();
    for my $id (
        'CON', 'PRN', 'AUX', 'NUL', 'COM0', 'COM1', 'COM9', 'LPT0', 'LPT1', 'LPT9',
        'CONIN$', 'CONOUT$', 'con', 'Con.txt', 'CON..txt', 'CON:ads', 'COM1.tt',
        'nul.json', 'folder661/CON', 'folder661\\CON', 'COM2/page661', 'nav/CON.tt', 'lpt3',
      )
    {
        refused_cleanly( $store, $paths, $id, "reserved $id" );
    }
    # Win32 also reserves COM/LPT with superscript one to three
    # (U+00B9, U+00B2, U+00B3); an ASCII-only regex misses them,
    # so the ruling "reserved everywhere" gates them too. Refused
    # before disk, so this gates on Windows as well; only the
    # legal near-miss controls below are POSIX, where a Unicode
    # save is already gating.
    my $sup1 = decode( 'UTF-8', "\xc2\xb9" );
    my $sup2 = decode( 'UTF-8', "\xc2\xb2" );
    my $sup3 = decode( 'UTF-8', "\xc2\xb3" );
    for my $case (
        [ "COM$sup1",          'reserved COM superscript one' ],
        [ "COM$sup2.txt",      'reserved COM superscript two with extension' ],
        [ "LPT$sup3",          'reserved LPT superscript three' ],
        [ "com$sup1",          'reserved lower-case COM superscript one' ],
        [ "folder661/LPT$sup2", 'reserved superscript in a folder' ],
      )
    {
        refused_cleanly( $store, $paths, $case->[0], $case->[1] );
    }
    if ( !$is_windows ) {
        my $sup4 = decode( 'UTF-8', "\xe2\x81\xb4" );    # U+2074, not reserved
        for my $id ( "COM${sup1}x661", "COM$sup4" . '661' ) {
            my ( $file, $err ) = try_save( $store, $id, 'sup-control-661' );
            my ($page) = $file ? try_load( $store, $id ) : (undef);
            table_row( 'superscript control', $file ? 'saved' : "refused: $err", $paths, $id );
            ok( $file && body_of($page) eq 'sup-control-661',
                '661 control: a superscript name Win32 does not reserve still saves and opens' )
              or diag $err;
        }
    }
    for my $id ( 'CON', 'PRN', 'LPT0', 'Con.txt', 'folder661/CON', 'a?b661', 'ab:ads661', 'page661 ' ) {
        my ( $page, $err ) = try_load( $store, $id );
        table_row( "load refusal $id", $page ? 'loaded' : "refused: $err", $paths, undef );
        ok( !$page && $err =~ /Invalid page (?:id|path)/,
            "661 load: $id is the same refusal, not a not-found" );
    }
}

# --- Reserved stem, spaces, then extension: Hugo's PR 684 scan ---
# Win32 device judgement takes the stem before the first dot and
# ignores trailing spaces in that stem, so "CON .txt" is CON to a
# leg that still judges it so, not a near miss. The pattern that
# refused CON.txt required the dot immediately after the stem and
# let every shape below save and load whole on POSIX (probed at
# cdb23acb9). Reserved everywhere covers these too, on save and
# load, tree unchanged; the legal controls beside them stop a fix
# that bans a space before a dot, or any name a reserved stem
# merely begins.
{
    my ( $store, $paths ) = new_store();
    my $sup1 = decode( 'UTF-8', "\xc2\xb9" );
    my $sup3 = decode( 'UTF-8', "\xc2\xb3" );
    for my $id (
        'CON .txt', 'NUL .txt', 'PRN .txt', 'AUX .txt', 'COM1 .txt', 'LPT9 .txt',
        'CONIN$ .txt', 'CONOUT$ .txt',
        'CON  .txt', 'COM1  .txt',          # two spaces, not one only
        'con .txt', 'Con .txt', 'cOm1 .txt',
        'CON ..txt',                        # stem before the first dot
        'nav/CON .tt', 'folder661/CON .txt', 'folder661\CON .txt',
      )
    {
        refused_cleanly( $store, $paths, $id, "reserved space-before-extension $id" );
    }
    for my $case (
        [ "COM$sup1 .txt",  'reserved COM superscript one, space, extension' ],
        [ "LPT$sup3  .txt", 'reserved LPT superscript three, two spaces, extension' ],
      )
    {
        refused_cleanly( $store, $paths, $case->[0], $case->[1] );
    }
    # Trailing shapes the older rules already refuse; pinned here so
    # a stem fix cannot reopen them while closing the ones above.
    for my $case (
        [ 'CON .',     'reserved space then trailing dot' ],
        [ 'CON .txt.', 'reserved space extension then trailing dot' ],
        [ 'CON  ',     'reserved trailing spaces' ],
      )
    {
        refused_cleanly( $store, $paths, $case->[0], $case->[1] );
    }
    # Load is the same refusal in words, never a page and never a
    # not-found: a tree carried in from a leg that held the shape
    # must not open it here.
    for my $case (
        [ 'CON .txt',          'CON .txt' ],
        [ 'NUL .txt',          'NUL .txt' ],
        [ 'COM1  .txt',        'COM1 two spaces .txt' ],
        [ 'con .txt',          'con .txt' ],
        [ "COM$sup1 .txt",     'COM superscript one space .txt' ],
        [ 'nav/CON .tt',       'nav/CON .tt' ],
        [ 'folder661/CON .txt', 'folder661/CON .txt' ],
      )
    {
        my ( $page, $err ) = try_load( $store, $case->[0] );
        table_row( "load refusal $case->[1]", $page ? 'loaded' : "refused: $err", $paths, undef );
        ok( !$page && $err =~ /Invalid page (?:id|path)/,
            "661 load: $case->[1] is the same refusal, not a page or a not-found" );
    }

    # A folder component in its own clean store, on purpose: beside
    # a standing "CON .txt" file the folder road dies on the path
    # collision, and that refusal would green these cells while the
    # stem still stood accepted. Clean, both saved whole today.
    my ( $fstore, $fpaths ) = new_store();
    for my $id ( 'CON .txt/page661', 'NUL .txt\page661' ) {
        refused_cleanly( $fstore, $fpaths, $id, "reserved space-before-extension folder $id" );
        my ( $page, $err ) = try_load( $fstore, $id );
        table_row( "load refusal $id", $page ? 'loaded' : "refused: $err", $fpaths, undef );
        ok( !$page && $err =~ /Invalid page (?:id|path)/,
            "661 load: $id is the same refusal, not a page or a not-found" );
    }

    # Legal controls beside them: a space before a dot is no fault
    # in itself, and a reserved stem with more name behind it -
    # letters, a second digit, or a word after the space - is no
    # reserved name.
    my ( $cstore, $cpaths ) = new_store();
    for my $id ( 'console .txt', 'my page', 'page .txt', 'COM10 .txt', 'CON x.txt', 'COM1 x.txt' ) {
        my ( $file, $err ) = try_save( $cstore, $id, "control-$id" );
        my ($page) = $file ? try_load( $cstore, $id ) : (undef);
        table_row( "control $id", $file ? 'saved' : "refused: $err", $cpaths, $id );
        ok( $file && body_of($page) eq "control-$id"
              && scalar( grep { $_ eq $id } tree_names( $cpaths->dashboards_root ) ),
            "661 control: $id saves whole under its own name and opens again" ) or diag $err;
    }
    if ( !$is_windows ) {
        my $sup4 = decode( 'UTF-8', "\xe2\x81\xb4" );    # U+2074, past three
        for my $case (
            [ "COM$sup4 .txt",    'superscript past three, space, extension' ],
            [ "COM${sup1}x .txt", 'superscript one with more name behind it' ],
          )
        {
            my ( $file, $err ) = try_save( $cstore, $case->[0], 'sup-space-control-661' );
            my ($page) = $file ? try_load( $cstore, $case->[0] ) : (undef);
            table_row( "control $case->[1]", $file ? 'saved' : "refused: $err", $cpaths, $case->[0] );
            ok( $file && body_of($page) eq 'sup-space-control-661',
                "661 control: $case->[1] still saves and opens" ) or diag $err;
        }
    }
}

# --- Illegal and stripped shapes: refusal, and no overwrite ---
{
    my ( $store, $paths ) = new_store();
    my ( $file, $err ) = try_save( $store, 'page661', 'original-661' );
    ok( $file, '661 overwrite premise: the standing page saved' ) or diag $err;

    for my $case (
        [ ' page661',    'leading space' ],
        [ "page661\t",   'trailing tab' ],
        [ 'page661 ',    'trailing space' ],
        [ 'page661.',    'trailing dot' ],
        [ 'page661..',   'trailing dots' ],
        [ 'a661 /b661',  'component trailing space' ],
        [ 'a661./b661',  'component trailing dot' ],
        [ 'ab:ads661',   'alternate data stream' ],
        [ 'a<b661',      'less-than' ],
        [ 'a>b661',      'greater-than' ],
        [ 'a"b661',      'quote' ],
        [ 'a|b661',      'pipe' ],
        [ 'a?b661',      'question mark' ],
        [ 'a*b661',      'star' ],
      )
    {
        refused_cleanly( $store, $paths, $case->[0], $case->[1] );
    }
    my ($standing) = try_load( $store, 'page661' );
    is( body_of($standing), 'original-661',
        '661 safety: no stripped or illegal spelling overwrote the standing page' );
}

# --- Controls: near the line, legal punctuation, percent literal ---
{
    my ( $store, $paths ) = new_store();
    for my $id (
        'console661', 'COM10661', 'aux2661', 'con-fig661', 'my page661',
        'a.b661', 'a%20b661', 'nav/ordinary661.tt',
        # The t/1191 percent-literal contract: stored whole, never
        # decoded into CON, a control or a slash.
        '%43ON', 'a%0A661', 'a%2F661',
        # Legal punctuation: a refuse-all-punctuation fix reds here,
        # not only in t/1191.
        'a#b661', 'a$b661', "a'b661", 'a(b)661', 'a+b661', 'a,b661',
        'a;b661', 'a=b661', 'a@b661', 'a[b]661', 'a^b661', 'a`b661',
        'a{b}661', 'a~b661', 'a!b661', 'a&b661',
      )
    {
        my ( $file, $err ) = try_save( $store, $id, "control-$id" );
        my ($page) = $file ? try_load( $store, $id ) : (undef);
        table_row( "control $id", $file ? 'saved' : "refused: $err", $paths, $id );
        ok( $file && body_of($page) eq "control-$id"
              && scalar( grep { $_ eq $id } tree_names( $paths->dashboards_root ) ),
            "661 control: $id saves whole under its own name and opens again" ) or diag $err;
    }
    if ( !$is_windows ) {
        my $cjk = decode( 'UTF-8', "\xe4\xb8\xad\xe6\x96\x87661" );
        my ( $file, $err ) = try_save( $store, $cjk, 'cjk-661' );
        my ($page) = try_load( $store, $cjk );
        table_row( 'Chinese id POSIX', $file ? 'saved' : "refused: $err", $paths, $page ? $page->id : undef );
        ok( $file && body_of($page) eq 'cjk-661',
            '661 control: a Chinese id saves and opens again whole on a byte leg' ) or diag $err;
        ok( scalar( grep { $_ eq encode( 'UTF-8', $cjk ) } $store->list_saved_pages ),
            '661 control: the listing carries its exact UTF-8 bytes' );
    }
}

# --- Standing files: no data loss only; disposition ruling-owed ---
if ( !$is_windows ) {
    my ( $store, $paths ) = new_store();
    my ( $cfile, $cerr ) = try_save( $store, 'control661', 'control-661' );
    ok( $cfile, '661 standing premise: the control page saved' ) or diag $cerr;
    my $content = encode( 'UTF-8',
        Developer::Dashboard::PageDocument->new(
            id => 'x661', title => 'T661', layout => { body => 'standing-661' } )
          ->canonical_instruction );
    my $stage = sub {
        my ($name) = @_;
        my $path = File::Spec->catfile( $paths->dashboards_root, $name );
        open my $fh, '>:raw', $path or die $!;
        print {$fh} $content or die $!;
        close $fh or die $!;
        return $path;
    };
    my $slurp = sub {
        my ($path) = @_;
        open my $fh, '<:raw', $path or return undef;
        local $/;
        my $got = <$fh>;
        close $fh;
        return $got // '';
    };

    # Standing CON: invalidated honestly, never deleted. Listing
    # and load attempts and a refused save leave the bytes whole.
    my $con_path = $stage->('CON');
    is( $slurp->($con_path), $content, '661 standing premise: CON staged byte-exact' );
    my @listed = $store->list_saved_pages;
    my ( undef, $lerr ) = try_load( $store, 'CON' );
    my ( $sfile, $serr ) = try_save( $store, 'CON', 'overwrite-661' );
    table_row( 'standing CON after listing/load/save attempts',
        "listed=[" . join( ',', map { show($_) } @listed ) . "] load: $lerr save: "
          . ( $sfile ? 'saved' : $serr ),
        $paths, undef );
    ok( !scalar( grep { /\ACON(?:\.|\/|\z)/i } @listed )
          && scalar( grep { $_ eq 'control661' } @listed ),
        '661 standing: the listing never offers the standing CON, and still lists the control beside it' );
    ok( $lerr =~ /Invalid page (?:id|path)/,
        '661 standing: loading the standing CON is the ruled refusal, not a page or a not-found' );
    ok( !$sfile && $serr =~ /Invalid page (?:id|path)/,
        '661 standing: saving over a standing CON is refused in words' );
    ok( -f $con_path && ( $slurp->($con_path) // '' ) eq $content,
        '661 standing: the CON file still exists, content byte-intact, never vanished silently' );

    # Standing NFD: rescue, migrate or leave is ruling-owed, so
    # the gate is the bytes whole at the NFD or the NFC path after
    # listing, both loads and an ordinary save - and the control
    # proving the store itself still works beside it.
    my $nfd_path = $stage->($nfd_bytes);
    is( $slurp->($nfd_path), $content, '661 standing premise: NFD file staged byte-exact' );
    my @listed2 = $store->list_saved_pages;
    my ( $p_nfc, $e_nfc ) = try_load( $store, $nfc_text );
    my ( $p_nfd, $e_nfd ) = try_load( $store, $nfd_text );
    try_save( $store, 'other661', 'other-661' );
    table_row( 'standing NFD after listing/load/save attempts',
        "listed=[" . join( ',', map { show($_) } @listed2 ) . '] load NFC: '
          . ( $p_nfc ? body_of($p_nfc) : $e_nfc ) . ' load NFD: '
          . ( $p_nfd ? body_of($p_nfd) : $e_nfd ),
        $paths, undef );
    my $nfc_path = File::Spec->catfile( $paths->dashboards_root, $nfc_bytes );
    ok( ( ( $slurp->($nfd_path) // '' ) eq $content )
          || ( ( $slurp->($nfc_path) // '' ) eq $content ),
        '661 standing: the NFD page bytes stand whole at the NFD or NFC path, never deleted or corrupted' );
    my ($control) = try_load( $store, 'control661' );
    ok( body_of($control) eq 'control-661'
          && scalar( grep { $_ eq 'control661' } $store->list_saved_pages ),
        '661 standing control: the ordinary page still lists and opens beside both standing files' );
}

# --- Length, POSIX gating: after NFC, the 255/256 byte boundary ---
if ( !$is_windows ) {
    my ( $store, $paths ) = new_store();
    my $e_nfc    = decode( 'UTF-8', "\xc3\xa9" );
    my $long_nfd = NFD($e_nfc) x 90;    # 270 bytes NFD, 180 NFC
    is( length( encode( 'UTF-8', $long_nfd ) ),      270, '661 length premise: 270 bytes NFD' );
    is( length( encode( 'UTF-8', NFC($long_nfd) ) ), 180, '661 length premise: 180 bytes NFC' );
    my ( $file, $err ) = try_save( $store, $long_nfd, 'long-661' );
    table_row( 'length 270 NFD / 180 NFC', $file ? 'saved' : "refused: $err", $paths, NFC($long_nfd) );
    ok( $file, '661 length: a name legal in NFC is not refused for its NFD bytes' ) or diag $err;

    my $at    = 'a' . ( $e_nfc x 127 );    # 255 UTF-8 bytes
    my $over  = $e_nfc x 128;              # 256 UTF-8 bytes
    is( length( encode( 'UTF-8', $at ) ),   255, '661 length premise: boundary name is 255 bytes' );
    is( length( encode( 'UTF-8', $over ) ), 256, '661 length premise: over name is 256 bytes' );
    my ( $afile, $aerr ) = try_save( $store, $at, 'at255-661' );
    table_row( 'length 255 bytes', $afile ? 'saved' : "refused: $aerr", $paths, $at );
    ok( $afile, '661 length: 255 bytes saves on a byte leg' ) or diag $aerr;
    my ($apage) = try_load( $store, $at );
    is( body_of($apage), 'at255-661', '661 length: the 255-byte page opens again' );
    ok( scalar( grep { $_ eq encode( 'UTF-8', $at ) } $store->list_saved_pages ),
        '661 length: and lists under its whole name' );
    refused_cleanly( $store, $paths, $over, 'length 256 bytes' );
    refused_cleanly( $store, $paths, decode( 'UTF-8', "\xe4\xb8\xad" ) x 100,
        'length 100 CJK, 300 bytes on a byte leg' );
}

# --- The real handler: status, ack id and href, not a private seam ---
{
    my ( $store, $paths ) = new_store();
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::Config;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::SessionStore;
    require Developer::Dashboard::Web::App;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $app   = Developer::Dashboard::Web::App->new(
        auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
        config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
        pages    => $store,
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
    );
    my $drain = sub {
        my ($body) = @_;
        return $body // '' if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        return $out;
    };
    my $request = sub {
        my (%args) = @_;
        my $r = eval {
            $app->handle( remote_addr => '127.0.0.1',
                headers => { host => '127.0.0.1' }, %args );
        };
        return $r ? [ $r->[0], $drain->( $r->[2] ) ] : [ 500, "died: $@" ];
    };
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $autosave = sub {
        my ( $id, $marker ) = @_;
        my $instruction = "TITLE: T661\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
        return $request->(
            path   => '/',
            method => 'POST',
            body   => 'mode=edit&dd_autosave=1&instruction=' . uri_escape_utf8($instruction),
        );
    };
    my $ack_of = sub {
        my ($r) = @_;
        my $body = utf8::is_utf8( $r->[1] ) ? encode( 'UTF-8', $r->[1] ) : $r->[1];
        return eval { JSON::PP->new->utf8(1)->decode($body) };
    };

    my $get_con = $request->( path => '/app/CON' );
    table_row( 'wire GET /app/CON', "status $get_con->[0]", $paths, undef );
    is( $get_con->[0], 400, '661 wire: GET /app/CON is a 400 at the real handler, not an editor' );

    for my $case ( [ 'CON', 'wire-con-661' ], [ 'a?b661', 'wire-q-661' ] ) {
        my $r = $autosave->(@$case);
        table_row( "wire autosave $case->[0]", "status $r->[0] " . substr( $r->[1], 0, 60 ), $paths, undef );
        ok( $r->[0] == 400 && $r->[1] =~ /Invalid page/,
            "661 wire: autosaving $case->[0] answers 400 in words, nothing acked" );
    }
    is_deeply( [ tree_names( $paths->dashboards_root ) ], [],
        '661 wire: no refused wire shape reached the disk' );

    my $ok_r = $autosave->( 'ordinary661', 'wire-ordinary-661' );
    my $ok_ack = $ack_of->($ok_r);
    table_row( 'wire autosave ordinary661', "status $ok_r->[0]", $paths, $ok_ack ? $ok_ack->{id} : undef );
    ok( $ok_r->[0] == 200 && $ok_ack && ( $ok_ack->{id} // '' ) eq 'ordinary661'
          && ( $ok_ack->{play_url} // '' ) eq '/app/ordinary661',
        '661 wire control: an ordinary autosave acks 200 with its id and href' )
      or diag show( $ok_r->[1] );

    if ( !$is_windows ) {
        my $r   = $autosave->( $nfd_text, 'wire-nfc-661' );
        my $ack = $ack_of->($r);
        table_row( 'wire autosave NFD BOOKMARK', "status $r->[0]", $paths,
            $ack ? ( $ack->{id} // '' ) . ' ' . ( $ack->{play_url} // '' ) : undef );
        is( $r->[0], 200, '661 wire: an NFD BOOKMARK autosave is accepted' );
        is( $ack ? $ack->{id} : undef, $nfc_text,
            '661 wire: the ack id is NFC, never the NFD spelling typed' );
        is( $ack ? $ack->{play_url} : undef, '/app/caf%C3%A9661',
            '661 wire: the ack href percent-encodes the NFC bytes' );
        ok( scalar( grep { $_ eq $nfc_bytes } tree_names( $paths->dashboards_root ) )
              && !scalar( grep { $_ eq $nfd_bytes } tree_names( $paths->dashboards_root ) ),
            '661 wire: the wire save stands on disk NFC only' );
        my $get = $request->( path => '/app/' . $nfc_text );
        table_row( 'wire GET NFC route', "status $get->[0]", $paths, $nfc_text );
        ok( $get->[0] == 200 && $get->[1] =~ /wire-nfc-661/,
            '661 wire: the NFC route serves the page the NFD BOOKMARK saved' );
        my $get_nfd = $request->( path => '/app/' . $nfd_text );
        table_row( 'wire GET NFD route', "status $get_nfd->[0]", $paths, $nfd_text );
        ok( $get_nfd->[0] == 200 && $get_nfd->[1] =~ /wire-nfc-661/,
            '661 wire: the NFD route serves the same page, never a 404 or 400 for the spelling' );
    }

    # --- 658 composition: inert edit/source gates x 661 ---
    # 658 judges the mode before preparation. Roads judged here:
    # root, named, autosave (the real inert write road: autosave
    # saves an ordinary page under source/render/bogus, twin
    # below), dd_play, dd_render, legacy forward, and skill
    # (/skill/CON 404 as it stands, never the page). A mode
    # QUERY opens no face - query cells judge CON refused on the
    # render road (ordinary 200 vs CON 400); the source face is
    # /source, controlled with its body marker. Named POST does
    # not save even an ordinary page, so its no-write is vacuous
    # as write protection; its 400 refusal is the load-bearing
    # half. No accepted, unknown or
    # contradicted mode may open a face onto a reserved name:
    # standing CON is never rendered, edited, sourced or written
    # over, and an NFD instruction POST under an inert mode still
    # stands NFC only. Judged on the composed 658 tree; the same
    # 661 contract holds before it, so these pins travel.
    {
        my $con_path = File::Spec->catfile( $paths->dashboards_root, 'CON' );
        my $standing = 0;
        if ( !$is_windows ) {
            open my $fh, '>', $con_path or die $!;
            print {$fh} "TITLE: T\n$sep\nBOOKMARK: CON\n$sep\nHTML: <p>standing-con-661</p>\n";
            close $fh;
            $standing = 1;
        }
        my @before = tree_names( $paths->dashboards_root );
        my $con_bytes = $standing ? do { local $/; open my $h,'<:raw',$con_path; <$h> } : undef;
        my $con_instr = "TITLE: T\n$sep\nBOOKMARK: CON\n$sep\nHTML: <p>posted-con-661</p>\n";
        for my $case (
            ( map { [ "GET /app/CON mode=$_", path=>'/app/CON', method=>'GET', query=>"mode=$_" ] } qw(edit source render bogus) ),
            [ 'GET /app/CON/edit',   path=>'/app/CON/edit',   method=>'GET' ],
            [ 'GET /app/CON/source', path=>'/app/CON/source', method=>'GET' ],
            [ 'GET /app/CON/source mode=render', path=>'/app/CON/source', method=>'GET', query=>'mode=render' ],
            ( map { [ "POST / mode=$_ CON", path=>'/', method=>'POST',
                      body=>"mode=$_&instruction=".uri_escape_utf8($con_instr) ] } qw(edit source render) ),
            ( map { [ "POST /app/CON mode=$_", path=>'/app/CON', method=>'POST',
                      body=>"mode=$_&instruction=".uri_escape_utf8($con_instr) ] } qw(edit source render) ),
            [ 'POST /app/CON/edit', path=>'/app/CON/edit', method=>'POST',
              body=>'instruction='.uri_escape_utf8($con_instr) ],
            [ 'POST /app/CON dd_play', path=>'/app/CON', method=>'POST', query=>'dd_play=1',
              body=>'mode=render&instruction='.uri_escape_utf8($con_instr) ],
            ( map { [ "POST / dd_autosave mode=$_ CON", path=>'/', method=>'POST',
                      body=>"mode=$_&dd_autosave=1&instruction=".uri_escape_utf8($con_instr) ] } qw(source render bogus) ),
            [ 'GET /app/CON dd_render', path=>'/app/CON', method=>'GET', query=>'dd_render=1' ],
          )
        {
            my ( $label, %args ) = @$case;
            my $r = $request->(%args);
            ok( $r->[0] == 400 && $r->[1] !~ /standing-con-661/,
                "661x658: $label answers 400, standing CON never disclosed" )
              or diag "$label status $r->[0] " . show( substr $r->[1], 0, 80 );
        }
        # Legacy forward onto CON under an inert mode.
        open my $lf, '>', File::Spec->catfile( $paths->dashboards_root, 'fwd661' ) or die $!;
        print {$lf} "/app/CON?mode=source\n"; close $lf;
        my $fwd = $request->( path=>'/app/fwd661', method=>'GET' );
        ok( $fwd->[0] == 400 && $fwd->[1] !~ /standing-con-661/,
            '661x658: a legacy forward to CON mode=source is 400, never the standing page' );
        is_deeply( [ tree_names( $paths->dashboards_root ) ], [ sort @before, 'fwd661' ],
            '661x658: no refused mode shape wrote anything' );
        if ($standing) {
            my $now = do { local $/; open my $h,'<:raw',$con_path; <$h> };
            is( $now, $con_bytes, '661x658: standing CON bytes whole after every mode' );
        }
        my $skill = $request->( path=>'/skill/CON', method=>'GET', query=>'mode=source' );
        ok( $skill->[0] == 404 && $skill->[1] !~ /standing-con-661/,
            '661x658: /skill/CON is 404 as it stands, never the standing page' );
        my $src = $request->( path=>'/app/ordinary661/source', method=>'GET' );
        ok( $src->[0] == 200 && $src->[1] =~ /BOOKMARK: ordinary661/ && $src->[1] =~ /wire-ordinary-661/,
            '661x658 control: the /source face serves the ordinary instruction, marker and all' );
        # Autosave twin: the inert write road really writes.
        my $twin = $request->( path=>'/', method=>'POST',
            body=>'mode=source&dd_autosave=1&instruction=' . uri_escape_utf8(
                "TITLE: T\n$sep\nBOOKMARK: autosrc661\n$sep\nHTML: <p>autosrc-661</p>\n") );
        my $tack = $ack_of->($twin);
        ok( $twin->[0] == 200 && $tack && ( $tack->{id} // '' ) eq 'autosrc661'
              && scalar( grep { $_ eq 'autosrc661' } tree_names( $paths->dashboards_root ) ),
            '661x658 control: autosave under mode=source saves and acks an ordinary page' );
        if ( !$is_windows ) {
            my $m_nfd = NFD( decode( 'UTF-8', "caf\xc3\xa9661m" ) );
            my $m_nfc = encode( 'UTF-8', NFC($m_nfd) );
            my $r = $request->( path=>'/', method=>'POST',
                body=>'mode=source&instruction=' . uri_escape_utf8(
                    "TITLE: T\n$sep\nBOOKMARK: $m_nfd\n$sep\nHTML: <p>mode-nfc-661</p>\n") );
            is( $r->[0], 200, '661x658: an NFD instruction under mode=source answers 200' );
            ok( scalar( grep { $_ eq $m_nfc } tree_names( $paths->dashboards_root ) )
                  && !scalar( grep { $_ eq encode('UTF-8',$m_nfd) } tree_names( $paths->dashboards_root ) ),
                '661x658: and stands on disk NFC only, exactly once' );
        }
    }
}

# --- CodeRabbit 19 Dec 2026, judged by run: twins and Unicode edges ---
# Twins REAL: standing NFC+NFD, listing offered both (the NFD entry
# validates onto the NFC file, opens it, then lists under its own
# disk spelling). Unicode White_Space edges REAL: byte-level \s in
# validation never sees U+2003/U+3000, but the app trims flagged
# text with Unicode-aware \s when it builds a saved-page href
# (TextUtils _trim via _normalized_saved_page_id), so an accepted
# edge name is offered a URL naming a different page. U+00A0 is
# refused today already; interior Unicode space is trimmed nowhere
# and stands. FEFF is no Perl White_Space, named, not pinned.
if ( !$is_windows ) {
    my $distinct = 0;
    {
        my $probe = tempdir( CLEANUP => 1 );
        for my $n ( $nfd_bytes, $nfc_bytes ) {
            open my $fh, '>', "$probe/$n" or last;
            print {$fh} "x\n"; close $fh;
        }
        if ( opendir my $dh, $probe ) {
            my %seen = map { $_ => 1 } readdir $dh; closedir $dh;
            $distinct = $seen{$nfd_bytes} && $seen{$nfc_bytes} ? 1 : 0;
        }
    }
    SKIP: {
        skip 'this filesystem cannot hold NFC and NFD page names distinctly byte-exact; owed on a leg that can, not a pass', 8
          if !$distinct;
        my ( $store, $paths ) = new_store();
        my ( $file, $err ) = try_save( $store, $nfc_text, 'nfc-twin-661' );
        ok( $file, '661 twins premise: the NFC page saved' ) or diag $err;
        my $content = encode( 'UTF-8',
            Developer::Dashboard::PageDocument->new(
                id => 'x661', title => 'T661', layout => { body => 'nfd-twin-661' } )
              ->canonical_instruction );
        my $nfd_path = File::Spec->catfile( $paths->dashboards_root, $nfd_bytes );
        open my $fh, '>:raw', $nfd_path or die $!;
        print {$fh} $content; close $fh;
        is_deeply( [ $store->list_saved_pages ], [$nfc_bytes],
            '661 twins: the listing offers the one NFC id, never the NFD twin beside it' );
        my ($page) = try_load( $store, $nfd_text );
        is( body_of($page), 'nfc-twin-661',
            '661 twins: either spelling opens the NFC page, never the NFD file' );
        open my $rfh, '<:raw', $nfd_path or die $!;
        my $raw = do { local $/; <$rfh> }; close $rfh;
        is( $raw, $content, '661 twins: the NFD bytes stand whole, never deleted or mutated' );
        ok( scalar( grep { $_ eq $nfd_bytes } tree_names( $paths->dashboards_root ) ),
            '661 twins: the NFD file still stands under its own name' );

        # Nested too (Iris): a root-only entry skip must red.
        my ( $nstore, $npaths ) = new_store();
        my ( $nfile, $nerr ) = try_save( $nstore, "folder661/$nfc_text", 'nested-nfc-661' );
        ok( $nfile, '661 nested twins premise: the nested NFC page saved' ) or diag $nerr;
        my $nnfd = File::Spec->catfile( $npaths->dashboards_root, 'folder661', $nfd_bytes );
        open my $nfh, '>:raw', $nnfd or die $!;
        print {$nfh} $content; close $nfh;
        is_deeply( [ $nstore->list_saved_pages ], ["folder661/$nfc_bytes"],
            '661 nested twins: the listing offers the one nested NFC id, never the NFD twin' );
        open my $nrfh, '<:raw', $nnfd or die $!;
        my $nraw = do { local $/; <$nrfh> }; close $nrfh;
        is( $nraw, $content,
            '661 nested twins: the nested NFD bytes stand whole under their own name' );
    }
}

{
    # Refusals are before disk, so every leg judges them, Windows
    # included (Iris); only the interior disk control is POSIX.
    # Full Perl White_Space census, derived, never a copied list:
    # an explicit-list fix of the chars sampled first reds here.
    # Component-edge Unicode space (a<U+2003>/b) is trimmed
    # nowhere and named a residual, not pinned; FEFF likewise.
    my ( $store, $paths ) = new_store();
    my ( $file, $err ) = try_save( $store, 'page661', 'original-661' );
    ok( $file, '661 Unicode edge premise: the standing page saved' ) or diag $err;
    my @ws = grep { chr($_) =~ /\p{White_Space}/ } 0 .. 0xFFFF;
    ok( @ws >= 25 && scalar( grep { $_ == 0x2003 } @ws ),
        '661 Unicode edge premise: the derived White_Space census is whole' );
    for my $cp (@ws) {
        my $ch = chr($cp);
        refused_cleanly( $store, $paths, "page661$ch", sprintf 'trailing U+%04X', $cp );
        refused_cleanly( $store, $paths, "${ch}page661", sprintf 'leading U+%04X', $cp );
    }
    refused_cleanly( $store, $paths, "/app/\x{2003}page661", 'U+2003 behind a stripped prefix' );
    refused_cleanly( $store, $paths, "CON\x{2003}", 'reserved stem, Unicode space edge' );

    # The form road is UTF-8 BYTES, not flagged text: a fix that
    # checks text before encode greens the census above while
    # these still save (Iris).
    for my $case (
        [ "page661\x{2003}",     'byte-string trailing U+2003' ],
        [ "\x{2003}page661",     'byte-string leading U+2003' ],
        [ "/app/\x{3000}page661", 'byte-string U+3000 behind a stripped prefix' ],
      )
    {
        my $bytes = encode( 'UTF-8', $case->[0] );
        die 'premise: bytes flagged' if utf8::is_utf8($bytes);
        refused_cleanly( $store, $paths, $bytes, $case->[1] );
    }
    for my $case (
        [ "page661\x{2003}", 'text trailing' ],
        [ encode( 'UTF-8', "page661\x{2003}" ), 'byte-string trailing' ],
        [ encode( 'UTF-8', "\x{2003}page661" ), 'byte-string leading' ],
      )
    {
        my ( undef, $lerr ) = try_load( $store, $case->[0] );
        ok( $lerr =~ /Invalid page (?:id|path)/,
            "661 Unicode edge: loading a $case->[1] U+2003 id is the same refusal" );
    }
    my ($standing) = try_load( $store, 'page661' );
    is( body_of($standing), 'original-661',
        '661 Unicode edge: no edge spelling overwrote the standing page' );
    if ( !$is_windows ) {
        my $interior = "my\x{2003}page661";
        my ( $ifile, $ierr ) = try_save( $store, $interior, 'interior-661' );
        my ($ipage) = $ifile ? try_load( $store, $interior ) : (undef);
        ok( $ifile && body_of($ipage) eq 'interior-661'
              && scalar( grep { $_ eq encode( 'UTF-8', $interior ) } $store->list_saved_pages ),
            '661 Unicode edge control: an interior U+2003 saves, lists and opens whole' )
          or diag $ierr;
    }
}

done_testing();

__END__

=head1 NAME

t/1211-issue661-filename-nfc-reserved.t - NFC everywhere, reserved and illegal names refused everywhere

=head1 PURPOSE

Pin issue 661 under Michael's ruling of 19 Dec 2026 (NFC
everywhere, reserved names refused everywhere, a standing POSIX
CON invalidated honestly), revised after June's cross-pair
attack. t/1211 is this file's alone (660 renumbered to 1213).
Every shape diags one AC1 table line - result or status, disk
names, ack or returned id - so one proof run is the table per
shape per leg. Gating: on POSIX legs one NFC page however spelled
(text, form bytes, nested), judged on disk, in the listing, in
the loaded document id, and at the real Web::App handler in the
autosave ack id, its play_url href and the NFC route; reserved
names on every leg - CON/PRN/AUX/NUL/COM0-9/LPT0-9/CONIN$/CONOUT$,
any case, extensions, double dots, ADS, any component, backslash
and the nav fast path - refused in words with the whole tree
unchanged, load refusals sampled beyond CON; illegal and stripped
shapes (leading space, trailing tab, space and dots, ADS colon,
the illegal characters) with a standing page proven unoverwritten;
near-line, legal-punctuation and percent-literal controls
(%43ON, a%0A, a%2F stored whole per t/1191); standing NFD and CON
files losing no data; the POSIX 255/256 byte boundary with load
and listing; wire 400s. Evidence-only, diagged and never gated:
Windows Unicode, codepage and length, and APFS case folding.
Ruling-owed, named and not prescribed: the disposition of a
standing NFD or CON page and a same-id NFC save over standing
NFD; AC3 splitting is Ryan's from this evidence.

=head1 WHY IT EXISTS

No normalisation stood anywhere: NFC and NFD forked on Linux, a
trailing space was trimmed into an overwrite of the standing page
under a lying ack (proven on master 98da9183f), CON, a?b, ab:ads
and nav/CON.tt all saved, the ack echoed the NFD spelling typed,
and on Windows the same shapes die at the operating system or are
stripped by Win32 into another page. The first pin round gated
Windows exact bytes from Perl readdir alone, refused %43ON
against the percent-literal contract, and left standing NFD
vacuous; June's attack named all three and this round closes them
without prejudging a Windows Unicode mechanism.

=head1 WHEN TO USE

When changing page id validation, normalisation, the dashboards
listing, the autosave ack or href, or the app boundary that turns
an invalid id into a 400.

=head1 HOW TO USE

prove -Ilib t/1211-issue661-filename-nfc-reserved.t

On every leg, in a built tree. A named skip is never a pass:
Windows Unicode stands as diagged evidence until its scope is
ruled.

=head1 WHAT USES IT

The issue 661 TDD cycle. Bounds, named: the bookmark PageStore
and its wire road are the filename seam judged here; skill, ajax
and collector names have their own seats in the 629 splits. The
wire is Web::App handle() on loopback, the neighbours' road, not
TCP, Dancer2 or a remote authenticated session. APFS case folding
and Windows wide-API truth are evidence lines, not gates. AC2
(rulings recorded) stands in the ticket and handbook.

=head1 EXAMPLES

Saving cafe spelled NFD, then NFC, then NFD form bytes leaves one
NFC-named file, NFC in listing, document id, ack and href. CON,
Con.txt, CON..txt, folder/CON, folder backslash CON and nav/CON.tt
each answer Invalid page id with the tree unchanged, while %43ON
saves whole. page661 with a leading space or trailing tab is
refused and page661 still reads its original body. 255 bytes
saves, opens and lists; 256 is refused in words.

=cut
