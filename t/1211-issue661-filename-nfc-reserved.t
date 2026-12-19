use strict;
use warnings;

use Encode qw(decode encode);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
use Unicode::Normalize qw(NFC NFD);

use lib 'lib';

use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;

# Issue 661, Michael's ruling of 19 Dec 2026: NFC everywhere, and
# reserved names refused everywhere, a standing POSIX CON
# invalidated honestly. These are the rig cells of AC1 as pins:
# the same shapes run on every leg, each shape its own assertion
# with the disk result in the diag, so a proof run IS the evidence
# table per shape per leg, and no leg is judged by another leg's
# filesystem. A skip is named where a leg cannot even stage the
# fixture (a standing CON on Windows); it is never a pass.

my $is_windows = $^O eq 'MSWin32';
diag "661 rig leg: $^O";

sub new_store {
    local $ENV{HOME} = tempdir( CLEANUP => 1 );
    delete @ENV{qw(DEVELOPER_DASHBOARD_BOOKMARKS DEVELOPER_DASHBOARD_CONFIGS DEVELOPER_DASHBOARD_CHECKERS)};
    my $paths = Developer::Dashboard::PathRegistry->new;
    my $store = Developer::Dashboard::PageStore->new( paths => $paths );
    make_path( $paths->dashboards_root );
    return ( $store, $paths );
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

sub disk_names {
    my ($root) = @_;
    opendir my $dh, $root or return ();
    my @names = sort grep { $_ ne '.' && $_ ne '..' } readdir $dh;
    closedir $dh;
    return @names;
}

# A refusal is the product's own words, never an operating system
# death carrying a path, and nothing may stand on disk for it.
sub refused_cleanly {
    my ( $store, $paths, $id, $label ) = @_;
    my @before = disk_names( $paths->dashboards_root );
    my ( $file, $err ) = try_save( $store, $id, "marker-$label" );
    my @after = disk_names( $paths->dashboards_root );
    my $ok = ok( !$file && $err =~ /Invalid page (?:id|path)/ && "@before" eq "@after",
        "661 $label: refused in words on this leg, nothing created" );
    diag "661 $label: file=" . ( $file // '-' ) . " err=$err disk=[@after]" if !$ok;
    return $ok;
}

# --- Premises: the two spellings really are two byte strings ---
my $nfc_text = decode( 'UTF-8', "caf\xc3\xa9661" );          # cafe + U+00E9
my $nfd_text = NFD($nfc_text);
my $nfc_bytes = encode( 'UTF-8', $nfc_text );
my $nfd_bytes = encode( 'UTF-8', $nfd_text );
isnt( $nfc_bytes, $nfd_bytes, '661 premise: NFC and NFD spellings differ in bytes' );
is( NFC($nfd_text), $nfc_text, '661 premise: NFC of the NFD spelling is the NFC spelling' );

# --- NFC everywhere: one page, however it is spelled ---
{
    my ( $store, $paths ) = new_store();
    my ( $file, $err ) = try_save( $store, $nfd_text, 'nfd-first-661' );
    ok( $file, '661 NFC: a page saved under the NFD spelling is accepted' ) or diag $err;
    my @disk = disk_names( $paths->dashboards_root );
    is_deeply( \@disk, [$nfc_bytes],
        '661 NFC: the one name on disk is the NFC bytes, not the spelling that arrived' )
      or diag 'disk hex: ' . join ' ', map { unpack 'H*', $_ } @disk;

    my ($by_nfc) = try_load( $store, $nfc_text );
    my ($by_nfd) = try_load( $store, $nfd_text );
    is( body_of($by_nfc), 'nfd-first-661', '661 NFC: the NFC spelling opens the NFD-saved page' );
    is( body_of($by_nfd), 'nfd-first-661', '661 NFC: the NFD spelling opens the same page' );

    my ( $file2, $err2 ) = try_save( $store, $nfc_text, 'nfc-second-661' );
    ok( $file2, '661 NFC: saving the NFC spelling is accepted' ) or diag $err2;
    is_deeply( [ disk_names( $paths->dashboards_root ) ], [$nfc_bytes],
        '661 NFC: two spellings never fork into two files' );
    my ($again) = try_load( $store, $nfd_text );
    is( body_of($again), 'nfc-second-661',
        '661 NFC: the NFD spelling reads the newer save, not a stale twin' );

    my @listed = $store->list_saved_pages;
    is_deeply( \@listed, [$nfc_bytes], '661 NFC: the listing spells the id NFC, once' );

    # The form boundary: unflagged UTF-8 bytes, NFD, same page.
    my ( $file3, $err3 ) = try_save( $store, $nfd_bytes, 'bytes-third-661' );
    ok( $file3, '661 NFC: NFD as form bytes is accepted' ) or diag $err3;
    my ($by_bytes) = try_load( $store, $nfc_text );
    is( body_of($by_bytes), 'bytes-third-661',
        '661 NFC: bytes and text boundaries name the one page' );
    is_deeply( [ disk_names( $paths->dashboards_root ) ], [$nfc_bytes],
        '661 NFC: still one file after the bytes save' );

    # Nested: folder and leaf both canonical.
    my $dir_nfc = decode( 'UTF-8', "dossier\xc3\xa9661" );
    my $nested_nfd = NFD($dir_nfc) . '/' . $nfd_text;
    my ( $nfile, $nerr ) = try_save( $store, $nested_nfd, 'nested-661' );
    ok( $nfile, '661 NFC: a nested NFD id is accepted' ) or diag $nerr;
    my ($nested) = try_load( $store, $dir_nfc . '/' . $nfc_text );
    is( body_of($nested), 'nested-661', '661 NFC: the nested NFC spelling opens it' );
    ok( -d File::Spec->catdir( $paths->dashboards_root, encode( 'UTF-8', $dir_nfc ) ),
        '661 NFC: the folder on disk carries the NFC bytes' );
    ok( !scalar( grep { $_ eq encode( 'UTF-8', NFD($dir_nfc) ) } disk_names( $paths->dashboards_root ) ),
        '661 NFC: no NFD folder was created beside it' );
    ok( !scalar( grep { $_ eq $nfd_bytes } disk_names( $paths->dashboards_root ) ),
        '661 NFC: the NFD bytes stand nowhere in the root' );
}

# --- Reserved names refused everywhere ---
{
    my ( $store, $paths ) = new_store();
    for my $id (
        'CON', 'PRN', 'AUX', 'NUL', 'COM1', 'COM9', 'LPT1', 'LPT9',
        'con', 'Con.txt', 'COM1.tt', 'nul.json', 'folder661/CON',
        'COM2/page661', 'nav/CON.tt', '%43ON', 'lpt3',
      )
    {
        refused_cleanly( $store, $paths, $id, "reserved $id" );
    }
    my ( $page, $err ) = try_load( $store, 'CON' );
    ok( !$page && $err =~ /Invalid page (?:id|path)/,
        '661 reserved: loading CON is the same refusal, not a not-found' )
      or diag "err=$err";
}

# --- Illegal and stripped shapes: refusal, and no overwrite ---
{
    my ( $store, $paths ) = new_store();
    my ( $file, $err ) = try_save( $store, 'page661', 'original-661' );
    ok( $file, '661 overwrite premise: the standing page saved' ) or diag $err;

    for my $case (
        [ 'page661 ',  'trailing space' ],
        [ 'page661.',  'trailing dot' ],
        [ 'page661..', 'trailing dots' ],
        [ 'a661 /b661', 'component trailing space' ],
        [ 'a661./b661', 'component trailing dot' ],
        [ 'ab:ads661', 'alternate data stream' ],
        [ 'a<b661', 'less-than' ],
        [ 'a>b661', 'greater-than' ],
        [ 'a"b661', 'quote' ],
        [ 'a|b661', 'pipe' ],
        [ 'a?b661', 'question mark' ],
        [ 'a*b661', 'star' ],
      )
    {
        refused_cleanly( $store, $paths, $case->[0], $case->[1] );
    }
    my ($standing) = try_load( $store, 'page661' );
    is( body_of($standing), 'original-661',
        '661 safety: no stripped or illegal spelling overwrote the standing page' );
}

# --- Controls: ordinary names near the line still work ---
{
    my ( $store, $paths ) = new_store();
    for my $id ( 'console661', 'COM10661', 'aux2661', 'con-fig661',
        'my page661', 'a.b661', 'a%20b661', 'nav/ordinary661.tt' )
    {
        my ( $file, $err ) = try_save( $store, $id, "control-$id" );
        my ($page) = $file ? try_load( $store, $id ) : (undef);
        ok( $file && body_of($page) eq "control-$id",
            "661 control: $id saves and opens again" ) or diag $err;
    }
    # Chinese round trip on every leg: the codepage cell. Whatever
    # the leg's ANSI codepage, the acked page must open again whole
    # and list under its own UTF-8 bytes, never mojibake or '?'.
    my $cjk = decode( 'UTF-8', "\xe4\xb8\xad\xe6\x96\x87661" );
    my ( $file, $err ) = try_save( $store, $cjk, 'cjk-661' );
    ok( $file, '661 codepage: a Chinese id is accepted on this leg' ) or diag $err;
    my ($page) = try_load( $store, $cjk );
    is( body_of($page), 'cjk-661', '661 codepage: and opens again whole' );
    ok( scalar( grep { $_ eq encode( 'UTF-8', $cjk ) } $store->list_saved_pages ),
        '661 codepage: the listing carries its exact UTF-8 bytes' );
}

# --- Standing files: invalidated honestly, listing never lies ---
{
    my ( $store, $paths ) = new_store();
    my $instruction = Developer::Dashboard::PageDocument->new(
        id => 'x661', title => 'T661', layout => { body => 'standing-661' } )
      ->canonical_instruction;
    my $con_file = File::Spec->catfile( $paths->dashboards_root, 'CON' );
    my $staged = eval {
        open my $fh, '>:raw', $con_file or die $!;
        print {$fh} encode( 'UTF-8', $instruction ) or die $!;
        close $fh or die $!;
        -f $con_file;
    };
  SKIP: {
        skip 'this leg cannot stage a standing CON at all; the POSIX legs decide it', 2
          if !$staged;
        my ( $page, $err ) = try_load( $store, 'CON' );
        ok( !$page && $err =~ /Invalid page (?:id|path)/,
            '661 standing: a POSIX CON is refused in words, not served' ) or diag $err;
        ok( !scalar( grep { $_ eq 'CON' } $store->list_saved_pages ),
            '661 standing: and never offered in the listing' );
    }

    # A standing NFD file, written behind the product's back:
    # whatever the fix chooses (reach it as NFC, migrate it, or
    # leave it unlisted), every id the listing offers must open.
    my $nfd_file = File::Spec->catfile( $paths->dashboards_root, $nfd_bytes );
    my $nfd_staged = eval {
        open my $fh, '>:raw', $nfd_file or die $!;
        print {$fh} encode( 'UTF-8', $instruction ) or die $!;
        close $fh or die $!;
        1;
    };
  SKIP: {
        skip 'this leg cannot stage a standing NFD name', 1 if !$nfd_staged;
        my @broken;
        for my $id ( $store->list_saved_pages ) {
            my ($page) = try_load( $store, $id );
            push @broken, unpack( 'H*', $id ) if !$page;
        }
        is_deeply( \@broken, [],
            '661 standing: every listed id opens, the standing NFD file included in the judgement' );
    }
}

# --- Length: judged after NFC, bytes on POSIX, characters on Windows ---
{
    my ( $store, $paths ) = new_store();
    # 90 x (e + combining acute): 270 UTF-8 bytes NFD, 180 NFC.
    my $long_nfd = NFD( decode( 'UTF-8', "\xc3\xa9" ) ) x 90;
    is( length( encode( 'UTF-8', $long_nfd ) ), 270, '661 length premise: 270 bytes NFD' );
    is( length( encode( 'UTF-8', NFC($long_nfd) ) ), 180, '661 length premise: 180 bytes NFC' );
    my ( $file, $err ) = try_save( $store, $long_nfd, 'long-661' );
    ok( $file, '661 length: a name legal in NFC is not refused for its NFD bytes' )
      or diag $err;

    # 100 CJK characters: 300 bytes. A Windows component holds 255
    # characters, a POSIX one 255 bytes, so the legs answer
    # differently and each answer is judged, never skipped.
    my $cjk100 = decode( 'UTF-8', "\xe4\xb8\xad" ) x 100;
    my ( $cfile, $cerr ) = try_save( $store, $cjk100, 'cjk100-661' );
    if ($is_windows) {
        ok( $cfile, '661 length: 100 characters save on Windows, not refused as 300 bytes' )
          or diag $cerr;
    }
    else {
        ok( !$cfile && $cerr =~ /Invalid page (?:id|path)/,
            '661 length: 300 bytes refused in words on a byte leg' ) or diag $cerr;
    }
}

# --- The web boundary answers 400, not a death or a 404 ---
{
    my ( $store, $paths ) = new_store();
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::IndicatorStore;
    require Developer::Dashboard::PageRuntime;
    require Developer::Dashboard::Prompt;
    require Developer::Dashboard::SessionStore;
    require Developer::Dashboard::Web::App;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $ind   = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    my $app   = Developer::Dashboard::Web::App->new(
        auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
        config   => do { require Developer::Dashboard::Config;
                         Developer::Dashboard::Config->new( files => $files, paths => $paths ) },
        pages    => $store,
        prompt   => Developer::Dashboard::Prompt->new( paths => $paths, indicators => $ind ),
        runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
    );
    my $bad = $app->_invalid_saved_page_id_response('CON');
    ok( $bad && $bad->[0] == 400, '661 wire seam: CON is a 400 at the app boundary' );
    my $bad2 = $app->_invalid_saved_page_id_response('a?b661');
    ok( $bad2 && $bad2->[0] == 400, '661 wire seam: an illegal character is a 400 too' );
    ok( !$app->_invalid_saved_page_id_response('ordinary661'),
        '661 wire seam control: an ordinary id passes the boundary' );
    ok( !$app->_invalid_saved_page_id_response($nfd_bytes),
        '661 wire seam: an NFD id is canonicalised, not refused' );
}

done_testing();

__END__

=head1 NAME

t/1211-issue661-filename-nfc-reserved.t - NFC everywhere, reserved and illegal names refused everywhere

=head1 PURPOSE

Pin issue 661 under Michael's ruling of 19 Dec 2026 (NFC
everywhere, reserved names refused everywhere, a standing POSIX
CON invalidated honestly), as rig cells: the identical shapes run
on Linux, macOS and Windows, each shape its own assertion with
the disk result diagged on failure, so one proof run is the AC1
evidence table per shape per leg. NFC and NFD spellings, text and
form bytes, nested included, name one page and never fork;
CON/PRN/AUX/NUL/COMn/LPTn in any case, with an extension, in any
component, percent-spelled, and the nav fast path, are refused in
words with nothing created; trailing dot and space, ADS colons
and the illegal characters likewise, with a standing page proven
unoverwritten; near-line controls and a Chinese id work on every
leg; standing CON and NFD files never make the listing lie;
length is judged after NFC, bytes on POSIX and characters on
Windows; the app boundary answers 400.

=head1 WHY IT EXISTS

No normalisation stood anywhere: NFC and NFD forked on Linux, a
trailing space was trimmed into an overwrite of the standing page
under a lying ack (proven on master 98da9183f), CON, a?b, ab:ads
and nav/CON.tt all saved, and on Windows the same shapes die at
the operating system or are stripped by Win32 into another page.
The investigation (629 item L) left every shape unproven on the
rigs; this file is the rig judgement, not a guess from one leg.

=head1 WHEN TO USE

When changing page id validation, normalisation, the dashboards
listing, or the app boundary that turns an invalid id into a 400.

=head1 HOW TO USE

prove -Ilib t/1211-issue661-filename-nfc-reserved.t

On every leg. A named skip means that leg cannot stage the
fixture (a standing CON on Windows); it is never a pass, and the
legs that can stage it decide it.

=head1 WHAT USES IT

The issue 661 TDD cycle. Bounds, named: the bookmark PageStore is
the filename seam judged here; skill, ajax and collector names
have their own seats in the 629 splits and are not silently
claimed. A standing NFD file is judged for listing truth, not for
one prescribed rescue mechanism. macOS case folding in
containment and a full authenticated wire save are not in this
file; the app 400 seam is. AC2 (rulings recorded) stands in the
ticket and handbook; AC3 fix splitting is Ryan's from this
evidence.

=head1 EXAMPLES

Saving cafe spelled NFD, then NFC, then NFD form bytes leaves one
NFC-named file reading the newest marker under either spelling.
CON, Con.txt, folder/CON, %43ON and nav/CON.tt each answer
Invalid page id with the root unchanged. page661 with a trailing
space or dot is refused and page661 still reads its original
body. console, COM10, my page and a Chinese id save and open.

=cut
