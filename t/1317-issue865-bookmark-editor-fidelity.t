#!/usr/bin/env perl
#
# t/1317-issue865-bookmark-editor-fidelity.t
#
# Issue 865: bookmark/editor fidelity beyond 598 (588 group 5),
# as scoped by Ryan's ruling of 2 Jan 2027 on Priya's master
# mapping at ddab0eae (~/workspace/d2/priya/865-investigation.md).
#
# SEATED, pinned here:
#   1. Provider CODE order/identity: a provider page's CODE blocks
#      run in CODE-number order and only CODE-numbered blocks run,
#      the bookmark grammar's own treatment (PageDocument::
#      from_instruction sorts CODE sections numerically and takes
#      no other section as code).
#   2. Canonical save drops: a canonical save that cannot carry an
#      entry stops with a named error and writes nothing - never a
#      partial file written quietly.
#   5. STASH round trip: the canonical writer emits keys in a form
#      the reader reads back identically, so a dash key survives
#      and one difficult key can never empty the whole section.
#   6. ddfile home migration: the .d2 ddfile's registrations are
#      honoured after the long home appears - read merged, the
#      active root first.
# RULED OUT / CLOSED, not pinned: item 3 (ICON inert documented
# feature, no consumer promised) and item 4 (skill editor silent
# non-save gone, replaced by the deliberate 409 read-only refusal
# under 651/672).
#
# Contracts are behaviour, not mechanism: where the fix lives is
# Lucas's, as long as these roads judge as pinned.

use strict;
use warnings;
use utf8;

use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Spec;
use JSON::PP ();

use lib 'lib';

use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SkillManager;

my $SEP = ':--------------------------------------------------------------------------------:';

sub run_outputs {
    my ($page) = @_;
    my $result = Developer::Dashboard::PageRuntime->run_code_blocks(
        page => $page, source => 'provider', runtime_context => {} );
    return join '', @{ $result->{outputs} };
}

# ---------------------------------------------------------------- item 1
{
    my $page = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865',
        title => 'Provider 865',
        meta  => { codes => [
            { id => 'CODE10', body => 'print "TEN|";' },
            { id => 'CODE2',  body => 'print "TWO|";' },
            { id => 'banana', body => 'print "BANANA|";' },
            { id => 'CODE0',  body => 'print "ZERO|";' },
            { id => 'CODE1',  body => 'print "ONE|";' },
        ] },
    } );
    my $out = run_outputs($page);
    is( $out, 'ZERO|ONE|TWO|TEN|',
        'item1: provider CODE blocks run in CODE-number order, not array order' );
    unlike( $out, qr/BANANA/,
        'item1: a non-CODE id is not code on the provider road' );

    my $bookmark = Developer::Dashboard::PageDocument->from_instruction(
        join( "\n", 'TITLE: Grammar 865', $SEP, 'CODE10: print "TEN|";', $SEP,
            'CODE2: print "TWO|";', '' ) );
    is_deeply( [ map { $_->{id} } @{ $bookmark->as_hash->{meta}{codes} } ],
        [ 'CODE2', 'CODE10' ],
        'item1 guard: the bookmark grammar already sorts CODE sections numerically' );
    is( run_outputs($bookmark), 'TWO|TEN|',
        'item1 guard: bookmark road runs CODE2 before CODE10' );

    my $near = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865b',
        title => 'Provider 865 near-miss',
        meta  => { codes => [
            { id => 'CODE1x', body => 'print "TRAILX|";' },
            { id => 'code2',  body => 'print "LOWER|";' },
            { id => 'CODE 3', body => 'print "SPACED|";' },
            { id => 'CODE1',  body => 'print "ONE|";' },
        ] },
    } );
    my $nout = run_outputs($near);
    is( $nout, 'ONE|',
        'item1: near-miss ids CODE1x, code2 and CODE 3 do not run on the provider road' );
    unlike( $nout, qr/TRAILX|LOWER|SPACED/,
        'item1: no near-miss block output appears at all' );

    my $nodigit = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865c',
        title => 'Provider 865 no-digit',
        meta  => { codes => [
            { id => 'CODE',  body => 'print "NODIGIT|";' },
            { id => 'CODE1', body => 'print "ONE|";' },
        ] },
    } );
    my $dout = run_outputs($nodigit);
    is( $dout, 'ONE|',
        'item1: the no-digit id CODE does not run beside CODE1 on the provider road' );
    unlike( $dout, qr/NODIGIT/,
        'item1: no no-digit block output appears at all' );

    my $dashid = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865d',
        title => 'Provider 865 dash id',
        meta  => { codes => [
            { id => 'CODE-1', body => 'print "DASHNUM|";' },
            { id => 'CODE1',  body => 'print "ONE|";' },
        ] },
    } );
    my $dashout = run_outputs($dashid);
    is( $dashout, 'ONE|',
        'item1: the dash-tolerant id CODE-1 does not run beside CODE1 on the provider road' );
    unlike( $dashout, qr/DASHNUM/,
        'item1: no dash-id block output appears at all' );
}

{
    # The separator is generated from the byte range itself: every
    # byte value except the grammar's own digits (a digit there
    # makes a genuine CODE number, judged by the order cells) sits
    # in the separator position singly beside CODE1. Any
    # one-character tolerance in that position - punctuation,
    # whitespace, letter, control or high byte - reds here.
    my @sep = map { chr } grep { $_ < 48 || $_ > 57 } ( 0 .. 255 );
    my @codes = map { { id => 'CODE' . $_ . '1', body => 'print "BAD|";' } } @sep;
    push @codes, { id => 'CODE1', body => 'print "ONE|";' };
    my $battery = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865e',
        title => 'Provider 865 separator battery',
        meta  => { codes => \@codes },
    } );
    my $bout = run_outputs($battery);
    is( $bout, 'ONE|',
        'item1 battery: every byte-value separator generated singly beside CODE1 runs nothing' );
    unlike( $bout, qr/BAD/,
        'item1 battery: no generated-separator block output appears at all' );

    my $multi = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865f',
        title => 'Provider 865 doubled and trailing separators',
        meta  => { codes => [
            { id => 'CODE--1', body => 'print "DOUBLE|";' },
            { id => 'CODE!!1', body => 'print "DOUBLE|";' },
            { id => 'CODE1!',  body => 'print "TRAIL|";' },
            { id => 'CODE1',   body => 'print "ONE|";' },
        ] },
    } );
    my $mout = run_outputs($multi);
    is( $mout, 'ONE|',
        'item1 battery: doubled and trailing separator forms do not run beside CODE1' );
    unlike( $mout, qr/DOUBLE|TRAIL/,
        'item1 battery: no doubled or trailing separator output appears at all' );
}

{
    # The separator position admits wide characters past the byte
    # range, so the battery gains a generated wide arm beside the
    # byte sweep: wide representatives generated from ranges
    # across the BMP and astral planes, not named points. Any
    # one-character tolerance in that position, for any wide
    # codepoint in these ranges, reds here.
    my @wide_gen;
    push @wide_gen, map { chr } ( 0x100 .. 0x17F, 0x370 .. 0x3FF,
        0x2000 .. 0x206F, 0x2600 .. 0x26FF, 0x4E00 .. 0x4E3F,
        0xE000 .. 0xE07F, 0xFFF0 .. 0xFFFD );
    push @wide_gen, map { chr } grep { ( $_ - 0x1F300 ) % 8 == 0 }
        ( 0x1F300 .. 0x1F5FF );
    push @wide_gen, map { chr } ( 0x1F600 .. 0x1F64F );
    push @wide_gen, map { chr } grep { ( $_ - 0x20000 ) % 4 == 0 }
        ( 0x20000 .. 0x2007F );
    push @wide_gen, map { chr }
        grep { ( $_ - 0x10FF80 ) % 8 == 0 || $_ == 0x10FFFF }
        ( 0x10FF80 .. 0x10FFFF );
    my @codes = map { { id => 'CODE' . $_ . '1', body => 'print "BADW|";' } }
        @wide_gen;
    push @codes, { id => 'CODE1', body => 'print "ONE|";' };
    my $wide = Developer::Dashboard::PageDocument->from_hash( {
        id    => 'prov865g',
        title => 'Provider 865 wide separator battery',
        meta  => { codes => \@codes },
    } );
    my $wout = run_outputs($wide);
    is( $wout, 'ONE|',
        'item1 battery wide: every generated wide separator beside CODE1 runs nothing' );
    unlike( $wout, qr/BADW/,
        'item1 battery wide: no generated wide-separator block output appears at all' );
}

# ---------------------------------------------------------------- item 2
sub page_with_codes {
    my ($codes) = @_;
    return Developer::Dashboard::PageDocument->new(
        id => 'bad865', title => 'Bad 865',
        layout => { body => 'body' }, meta => { codes => $codes } );
}

{
    my $banana = page_with_codes( [
        { id => 'CODE1', body => 'print 1;' },
        { id => 'banana', body => 'print 2;' },
    ] );
    my $text = eval { $banana->canonical_instruction };
    my $err  = $@;
    ok( !defined $text, 'item2: canonical save with a banana-id entry returns no text' );
    like( $err, qr/banana/, 'item2: the error names the entry it cannot carry' );

    my $stringy = page_with_codes( [ { id => 'CODE1', body => 'print 1;' }, 'plain-string' ] );
    $text = eval { $stringy->canonical_instruction };
    ok( !defined $text && $@ ne '', 'item2: a plain-string code entry stops the save with an error' );

    my $noid = page_with_codes( [ { body => 'print 3;' } ] );
    $text = eval { $noid->canonical_instruction };
    ok( !defined $text && $@ ne '', 'item2: an id-less code entry stops the save with an error' );

    my $arrayref = page_with_codes( [ ['not-a-hash-entry'] ] );
    $text = eval { $arrayref->canonical_instruction };
    ok( !defined $text && $@ ne '', 'item2: an arrayref code entry stops the save with an error' );

    my $sepbody = page_with_codes( [
        { id => 'CODE1', body => "print 1;\n$SEP\nprint 2;" } ] );
    $text = eval { $sepbody->canonical_instruction };
    ok( !defined $text && $@ ne '',
        'item2: an entry body carrying the separator line stops the save with an error' );

    my $good = page_with_codes( [
        { id => 'CODE2', body => 'print 2;' },
        { id => 'CODE1', body => 'print 1;' },
    ] );
    $text = eval { $good->canonical_instruction };
    ok( defined $text && $@ eq '', 'item2 guard: a page whose entries all carry saves normally' );
    like( $text, qr/^CODE1:/m, 'item2 guard: the good save still writes CODE1' );
    like( $text, qr/^CODE2:/m, 'item2 guard: the good save still writes CODE2' );
}

{
    my $home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home;
    local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
    local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    local $ENV{DEVELOPER_DASHBOARD_CHECKERS};
    my $old_cwd = File::Spec->rel2abs('.');
    chdir $home or die "Unable to chdir to $home: $!";
    my $paths = Developer::Dashboard::PathRegistry->new;
    my $store = Developer::Dashboard::PageStore->new( paths => $paths );

    my $keep = Developer::Dashboard::PageDocument->new(
        id => 'keep865', title => 'Keep 865', layout => { body => 'keep body' },
        meta => { codes => [ { id => 'CODE1', body => 'print 1;' } ] } );
    my $file = $store->save_page($keep);
    ok( -f $file, 'item2 premise: the good page stands on disk before the bad save' );
    open my $fh, '<:raw', $file or die "Unable to read $file: $!";
    local $/;
    my $before = <$fh>;
    close $fh;

    my $bad_same = Developer::Dashboard::PageDocument->new(
        id => 'keep865', title => 'Keep 865', layout => { body => 'changed body' },
        meta => { codes => [ { id => 'banana', body => 'print 2;' } ] } );
    my $saved = eval { $store->save_page($bad_same); 1 };
    ok( !$saved && $@ ne '', 'item2: save_page with an uncarriable entry dies' );
    open my $fh2, '<:raw', $file or die "Unable to read $file: $!";
    my $after = <$fh2>;
    close $fh2;
    is( $after, $before, 'item2: the standing file is byte-identical after the refused save' );

    my $bad_sep = Developer::Dashboard::PageDocument->new(
        id => 'keep865', title => 'Keep 865', layout => { body => 'changed body' },
        meta => { codes => [
            { id => 'CODE1', body => "print 1;\n$SEP\nprint 2;" } ] } );
    $saved = eval { $store->save_page($bad_sep); 1 };
    ok( !$saved && $@ ne '', 'item2: save_page with a separator-line body dies' );
    open my $fh3, '<:raw', $file or die "Unable to read $file: $!";
    my $after_sep = <$fh3>;
    close $fh3;
    is( $after_sep, $before,
        'item2: the standing file is byte-identical after the separator-body refusal' );

    my $bad_new = Developer::Dashboard::PageDocument->new(
        id => 'never865', title => 'Never 865', layout => { body => 'never body' },
        meta => { codes => [ 'plain-string' ] } );
    $saved = eval { $store->save_page($bad_new); 1 };
    ok( !$saved, 'item2: a refused save of a new page dies too' );
    is_deeply( [ $store->list_saved_pages ], ['keep865'],
        'item2: no partial file for the refused page is written' );
    chdir $old_cwd or die "Unable to chdir back: $!";
}

# ---------------------------------------------------------------- item 5
sub stash_roundtrip {
    my ($state) = @_;
    my $page = Developer::Dashboard::PageDocument->new(
        id => 'rt865', title => 'RT 865', state => $state,
        layout => { body => 'x' } );
    my $back = Developer::Dashboard::PageDocument->from_instruction(
        $page->canonical_instruction );
    return $back->as_hash->{state};
}

{
    is_deeply( stash_roundtrip( { plain => 1, other => 'two' } ),
        { plain => 1, other => 'two' },
        'item5 guard: plain keys round-trip whole' );
    is_deeply( stash_roundtrip( { 'my-key' => 7 } ), { 'my-key' => 7 },
        'item5: a dash key alone survives the round trip' );
    is_deeply( stash_roundtrip( { 'my-key' => 7, plain => 1, 'with space' => 3 } ),
        { 'my-key' => 7, plain => 1, 'with space' => 3 },
        'item5: one difficult key never empties the whole stash' );
    is_deeply(
        stash_roundtrip( { outer => { 'a-b' => 2, keep => 1 }, list => [ { 'x-y' => 9 }, 'v' ] } ),
        { outer => { 'a-b' => 2, keep => 1 }, list => [ { 'x-y' => 9 }, 'v' ] },
        'item5: nested dash keys round-trip whole' );
    is_deeply( stash_roundtrip( { label => 'a-b' } ), { label => 'a-b' },
        'item5 guard: a dash inside a quoted value already round-trips' );
    is_deeply( stash_roundtrip( { '9lives' => 5, plain => 1 } ),
        { '9lives' => 5, plain => 1 },
        'item5: a digit-start key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { "it's" => 6, plain => 1 } ),
        { "it's" => 6, plain => 1 },
        'item5: a quote key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { 'a=>b' => 7, plain => 1 } ),
        { 'a=>b' => 7, plain => 1 },
        'item5: an arrow key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { 'a:b' => 8, plain => 1 } ),
        { 'a:b' => 8, plain => 1 },
        'item5: a colon key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { 'a,b' => 9, plain => 1 } ),
        { 'a,b' => 9, plain => 1 },
        'item5: a comma key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { '' => 10, plain => 1 } ),
        { '' => 10, plain => 1 },
        'item5: an empty key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { 'a;b' => 11, plain => 1 } ),
        { 'a;b' => 11, plain => 1 },
        'item5: a semicolon key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { 'a=b' => 12, plain => 1 } ),
        { 'a=b' => 12, plain => 1 },
        'item5: an equals key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { "a\tb" => 13, plain => 1 } ),
        { "a\tb" => 13, plain => 1 },
        'item5: a tab-bearing key round-trips beside a plain key, whole stash intact' );
    is_deeply( stash_roundtrip( { 'x;y=z#w@v' => 14, plain => 1 } ),
        { 'x;y=z#w@v' => 14, plain => 1 },
        'item5: a key combining several unstaged characters round-trips beside a plain key, whole stash intact' );

    {
        my @punct = map { chr } ( 33 .. 47, 58 .. 64, 91 .. 96, 123 .. 126 );
        my %battery_state = ( plain => 1 );
        my $n = 100;
        $battery_state{ 'a' . $_ . 'b' } = $n++ for @punct;
        my $combo = join '', map { 'x' . $_ } @punct;
        $battery_state{$combo} = 999;
        is_deeply( stash_roundtrip( \%battery_state ), \%battery_state,
            'item5 battery: every printable punctuation key, singly and in combination, round-trips beside a plain key, whole stash intact' );
    }

    {
        my @wide = ( ( map { chr } ( 1 .. 31, 127 ) ),
            ( map { chr } ( 0xE9, 0x2019, 0x263A, 0x4E2D ) ) );
        my %wide_state = ( plain => 1 );
        my $n = 200;
        $wide_state{ 'a' . $_ . 'b' } = $n++ for @wide;
        $wide_state{ 'caf' . chr(0xE9) } = 900;
        my $combo = join '', map { 'x' . $_ } @wide;
        $wide_state{$combo} = 999;
        is_deeply( stash_roundtrip( \%wide_state ), \%wide_state,
            'item5 battery extended: control-character and non-ASCII keys, singly and in combination, round-trip beside a plain key, whole stash intact' );
    }

    {
        # The non-ASCII arm is generated from classes, not named
        # points: every byte value singly in a key (which sweeps
        # chr 0, the C1 controls and the whole Latin-1 range,
        # NBSP included), plus astral and wide representatives
        # beyond the byte range. A quoting fix enumerating exactly
        # the earlier batteries' classes reds here.
        my %full_state = ( plain => 1 );
        my $n = 300;
        $full_state{ 'a' . chr($_) . 'b' } = $n++ for ( 0 .. 255 );
        $full_state{ 'a' . chr(0x1F600) . 'b' } = 900;
        $full_state{ 'a' . chr(0x2028) . 'b' }  = 901;
        $full_state{ 'a' . chr(0x2019) . 'b' }  = 902;
        $full_state{ 'a' . chr(0x263A) . 'b' }  = 903;
        $full_state{ 'a' . chr(0x4E2D) . 'b' }  = 904;
        my $combo = join '', map { 'x' . chr($_) } ( 0 .. 255 );
        $combo .= chr(0x1F600) . chr(0x2028);
        $full_state{$combo} = 999;
        is_deeply( stash_roundtrip( \%full_state ), \%full_state,
            'item5 battery full range: every byte value, C1 and Latin-1 ranges, and astral and wide keys round-trip beside a plain key, whole stash intact' );
    }

    {
        # The wide arm is generated from ranges, not named points:
        # BMP and astral representatives generated across the same
        # ranges as the id battery's wide arm, each singly in a
        # key beside a plain control key, plus one combined key,
        # judged whole-stash. A quoting fix enumerating any staged
        # set of wide codepoints reds here on its neighbours.
    my @wide_keys;
    push @wide_keys, map { chr } ( 0x100 .. 0x17F, 0x370 .. 0x3FF,
        0x2000 .. 0x206F, 0x2600 .. 0x26FF, 0x4E00 .. 0x4E3F,
        0xE000 .. 0xE07F, 0xFFF0 .. 0xFFFD );
    push @wide_keys, map { chr } grep { ( $_ - 0x1F300 ) % 8 == 0 }
        ( 0x1F300 .. 0x1F5FF );
    push @wide_keys, map { chr } ( 0x1F600 .. 0x1F64F );
    push @wide_keys, map { chr } grep { ( $_ - 0x20000 ) % 4 == 0 }
        ( 0x20000 .. 0x2007F );
    push @wide_keys, map { chr }
        grep { ( $_ - 0x10FF80 ) % 8 == 0 || $_ == 0x10FFFF }
        ( 0x10FF80 .. 0x10FFFF );
        my %range_state = ( plain => 1 );
        my $n = 400;
        $range_state{ 'a' . $_ . 'b' } = $n++ for @wide_keys;
        my $combo = join '', map { 'x' . $_ } @wide_keys;
        $range_state{$combo} = 999;
        is_deeply( stash_roundtrip( \%range_state ), \%range_state,
            'item5 battery wide range: generated BMP and astral keys, singly and in combination, round-trip beside a plain key, whole stash intact' );
    }

    my $json_state = JSON::PP->new->decode('{"my-key": 7, "plain": 1}');
    is_deeply( stash_roundtrip($json_state), { 'my-key' => 7, plain => 1 },
        'item5: a JSON-authored stash survives its canonical save' );

    my $legacy = Developer::Dashboard::PageDocument->from_instruction(
        join( "\n", 'TITLE: Legacy 865', $SEP, 'STASH:', "  plain => 1,", "  name => 'x'", '' ) );
    is_deeply( $legacy->as_hash->{state}, { plain => 1, name => 'x' },
        'item5 guard: the standing legacy STASH text still reads back' );
}

# ---------------------------------------------------------------- item 6
sub spew {
    my ( $file, $text ) = @_;
    open my $fh, '>', $file or die "Unable to write $file: $!";
    print {$fh} $text or die "Unable to write $file: $!";
    close $fh or die "Unable to close $file: $!";
}

sub sources_for_home {
    my ($home) = @_;
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $manager = Developer::Dashboard::SkillManager->new( paths => $paths );
    return [ $manager->registered_skill_sources ];
}

{
    my $home = tempdir( CLEANUP => 1 );
    make_path( File::Spec->catdir( $home, '.d2' ) );
    spew( File::Spec->catfile( $home, '.d2', 'ddfile' ), "src-a\n# a comment\n\nsrc-b\n" );
    is_deeply( sources_for_home($home), [ 'src-a', 'src-b' ],
        'item6 premise: with only .d2 standing, its registrations are read' );

    make_path( File::Spec->catdir( $home, '.developer-dashboard' ) );
    is_deeply( sources_for_home($home), [ 'src-a', 'src-b' ],
        'item6: creating the long home does not make .d2 registrations vanish' );

    spew( File::Spec->catfile( $home, '.developer-dashboard', 'ddfile' ), '' );
    is_deeply( sources_for_home($home), [ 'src-a', 'src-b' ],
        'item6: a standing but empty long-home ddfile does not hide .d2 registrations' );

    spew( File::Spec->catfile( $home, '.developer-dashboard', 'ddfile' ), "src-c\nsrc-a\n" );
    is_deeply( sources_for_home($home), [ 'src-c', 'src-a', 'src-b' ],
        'item6: both roots read merged, the active root first, no duplicate' );

    my $long_only = tempdir( CLEANUP => 1 );
    make_path( File::Spec->catdir( $long_only, '.developer-dashboard' ) );
    spew( File::Spec->catfile( $long_only, '.developer-dashboard', 'ddfile' ), "src-c\n" );
    is_deeply( sources_for_home($long_only), ['src-c'],
        'item6 guard: a long-home-only registration reads as before' );

    my $fresh = tempdir( CLEANUP => 1 );
    is_deeply( sources_for_home($fresh), [],
        'item6 guard: a fresh home has no registrations' );
}

done_testing();

__END__

=pod

=encoding UTF-8

=head1 NAME

t/1317-issue865-bookmark-editor-fidelity.t - bookmark and editor fidelity contracts for issue 865

=head1 PURPOSE

This test pins the four seated defects of issue 865: a provider
page's CODE blocks run in CODE-number order and only CODE-numbered
blocks run at all; a canonical save that cannot carry an entry
stops with a named error and writes nothing; the STASH section
round-trips whole for every key form; and the .d2 ddfile's skill
registrations stay honoured after the long home appears, read
merged with the active root first.

=head1 WHY IT EXISTS

The December snapshot behind issue 865 showed the provider road
running blocks in array order under any id, the canonical writer
silently dropping entries it could not carry, one difficult STASH
key emptying the whole stash on reparse, and registrations in
~/.d2 vanishing once ~/.developer-dashboard was created. Priya's
mapping at master ddab0eae reproduced all four; Ryan's ruling
seated them and closed the ICON and skill-editor items.

=head1 WHEN TO USE

Use this file when changing PageRuntime's code-block execution,
PageDocument's canonical writer or STASH serialisation, or
SkillManager's registered-source reads across the two homes.

=head1 HOW TO USE

Run C<prove -lv t/1317-issue865-bookmark-editor-fidelity.t> while
iterating, then keep it green under the full suite once Lucas's
implementation lands on this branch.

=head1 WHAT USES IT

Issue 865 and PR 886. The pins were attacked by Faye as second
tester; her five faults (near-miss ids, separator-line body and
arrayref entry, extra STASH key forms, empty long-home ddfile,
and this missing POD) are corrected in this file, as are her
delta re-attack remainders (the no-digit CODE id, and the colon,
comma and empty STASH keys), as are her second delta re-attack
remainders (the dash-tolerant CODE-1 id, and the semicolon, equals,
tab-bearing and combined-character STASH keys), as are her
third re-attack remainders, closed battery-shaped: a separator-family
id battery for item 1 and a printable-punctuation key battery for item 5,
as are her fourth re-attack remainders: the id battery is now generated
from the printable punctuation class, and the key battery extends past
printable ASCII to control-character and non-ASCII keys, as are her
fifth re-attack remainders: the id battery now generates its separator
from the whole byte range, and the key battery generates its non-ASCII
arm from the byte, C1 and Latin-1 ranges plus astral and wide keys, as
are her sixth re-attack remainders: both batteries now carry a wide arm
generated from ranges across the BMP and astral planes, not named
codepoints, so a tolerance or quoting fix aimed at any staged wide
codepoint reds on its generated neighbours.

=head1 EXAMPLES

A provider page authored CODE10, CODE2, banana, CODE0, CODE1 runs
ZERO|ONE|TWO|TEN| and banana never runs. A stash carrying the key
C<a=>b> beside a plain key reads back identically after a
canonical save and reparse.

=cut
