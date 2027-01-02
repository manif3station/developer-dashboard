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
