#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use File::Path qw(make_path);
use Encode qw(encode decode);
use lib 'lib';

# Issue 660. Michael ruled rescue (8b); Ryan ruled the shape:
# doctor explicit rescue only (audit names, --fix renames, listing
# and opening never rename silently), a collision with a standing
# UTF-8 twin is refused with both files untouched, and a name
# carrying a byte CP1252 does not define is refused and named.
# Disk preservation is absolute: content bytes never change.
# Scope here is saved pages under the dashboards roots, nested
# files included. Named residuals, not pinned: a legacy-encoded
# directory component, static trees (a Latin-1 static file already
# serves, and renaming working static assets was not ruled), and
# a UTF-8 save before rescue forking a twin (that forked state is
# exactly the collision cell). POSIX byte names only: Windows and
# macOS Unicode filesystems cannot stage these names, so the file
# skips there in words and Linux decides.

plan skip_all => 'byte filenames cannot be staged on this platform; Linux decides issue 660'
  if $^O eq 'MSWin32' || $^O eq 'darwin';

require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Doctor;
require Developer::Dashboard::PageStore;

my $home = tempdir( CLEANUP => 1 );
chdir $home or die $!;
my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
my $root   = $paths->dashboards_root;
make_path($root);
my $store  = Developer::Dashboard::PageStore->new( paths => $paths );
my $doctor = Developer::Dashboard::Doctor->new( paths => $paths );

sub page_text {
    my ($title) = @_;
    return "TITLE: $title\n"
      . ":--------------------------------------------------------------------------------:\n"
      . "HTML: body $title\n";
}
sub seed {
    my ( $bytes_name, $content ) = @_;
    my $file = "$root/$bytes_name";
    my ($dir) = $file =~ m{\A(.*)/[^/]+\z};
    make_path($dir);
    open my $fh, '>:raw', $file or die "$file: $!";
    print {$fh} $content;
    close $fh or die $!;
    chmod 0600, $file;
    return $file;
}
sub slurp { my ($f) = @_; open my $h, '<:raw', $f or return undef; local $/; return <$h> }
sub disk_names {
    my @names;
    my $walk; $walk = sub {
        my ( $dir, $prefix ) = @_;
        opendir my $dh, $dir or return;
        for my $e ( sort readdir $dh ) {
            next if $e eq '.' || $e eq '..';
            my $rel = $prefix eq '' ? $e : "$prefix/$e";
            if ( -d "$dir/$e" && !-l "$dir/$e" ) { $walk->( "$dir/$e", $rel ) }
            else { push @names, $rel }
        }
    };
    $walk->( $root, '' );
    return \@names;
}
# Legacy issues by kind, judged on behaviour not prose. The whole
# issue flattened must still name the file by its ASCII stem in a
# form a JSON report can carry, so a refusal is findable.
sub legacy_issues {
    my ($report) = @_;
    return grep { ( $_->{kind} || '' ) =~ /legacy/i } @{ $report->{issues} || [] };
}
sub flat {
    my ($v) = @_;
    return '' if !defined $v;
    return join ' ', map { "$_ " . flat( $v->{$_} ) } sort keys %$v if ref $v eq 'HASH';
    return join ' ', map { flat($_) } @$v if ref $v eq 'ARRAY';
    return "$v";
}
sub issue_for {
    my ( $report, $stem ) = @_;
    my ($hit) = grep { flat($_) =~ /\Q$stem\E/ } legacy_issues($report);
    return $hit;
}

my $cafe_legacy = "caf\xe9-660";                       # Latin-1 e-acute
my $cafe_utf8   = encode( 'UTF-8', "caf\x{e9}-660" );
my $cp_legacy   = "quote\x93x\x94-\x80-660";           # CP1252 quotes and euro
my $cp_utf8     = encode( 'UTF-8', decode( 'cp1252', $cp_legacy ) );
my $nested_legacy = "sub660/nest\xe9-660";
my $nested_utf8   = "sub660/" . encode( 'UTF-8', "nest\x{e9}-660" );
my $coll_legacy = "coll\xe9-660";
my $coll_utf8   = encode( 'UTF-8', "coll\x{e9}-660" );
my $undef_name  = "bad\x81-660";                       # undefined in CP1252
my $valid_utf8  = encode( 'UTF-8', "valid\x{e9}-660" );

my %content = (
    cafe   => page_text('Cafe660'),
    cp     => page_text('Quote660') . "legacy content byte \xe9 stands\n",
    nested => page_text('Nest660'),
    coll_l => page_text('CollLegacy660'),
    coll_u => page_text('CollTwin660'),
    undef  => page_text('Bad660'),
    valid  => page_text('Valid660'),
    ascii  => page_text('Ascii660'),
);
seed( $cafe_legacy,   $content{cafe} );
seed( $cp_legacy,     $content{cp} );
seed( $nested_legacy, $content{nested} );
seed( $coll_legacy,   $content{coll_l} );
seed( $coll_utf8,     $content{coll_u} );
seed( $undef_name,    $content{undef} );
seed( $valid_utf8,    $content{valid} );
seed( 'ascii-660',    $content{ascii} );
my $link_name = "link\xe9-660";
my $linked = symlink "$root/ascii-660", "$root/$link_name";

# Premises, load-bearing: the byte names really stand, and the
# defect really stages (invisible in listing before any rescue).
my $before = disk_names();
ok( ( grep { $_ eq $cafe_legacy } @$before ), 'premise: Latin-1 byte name stands on disk' );
ok( ( grep { $_ eq $undef_name } @$before ),  'premise: undefined-byte name stands on disk' );
my @listed_before = $store->list_saved_pages;
ok( !( grep { /660/ && /caf/ } @listed_before ),
    'premise: legacy page invisible in listing before rescue' );
is_deeply( disk_names(), $before, 'listing renames nothing - rescue is doctor explicit only' );

# Audit names, repairs nothing.
my $audit = $doctor->run( fix => 0 );
ok( scalar( legacy_issues($audit) ), 'doctor audit carries legacy page issues at all' );
for my $stem (qw(caf quote nest coll bad)) {
    ok( issue_for( $audit, $stem ), "audit names the $stem legacy page" );
}
ok( !issue_for( $audit, 'valid' ), 'a valid UTF-8 page raises no legacy issue' );
ok( !issue_for( $audit, 'ascii' ), 'an ASCII page raises no legacy issue' );
is_deeply( disk_names(), $before, 'audit without --fix renames nothing' );

# The report must survive JSON: invalid bytes in an issue would
# kill the doctor command that is meant to name them.
my $json_ok = eval {
    require Developer::Dashboard::JSON;
    Developer::Dashboard::JSON::json_encode($audit);
    1;
};
ok( $json_ok, 'doctor report with legacy names encodes as JSON' ) or diag $@;

# Explicit rescue.
my $fix = $doctor->run( fix => 1 );
my $after = disk_names();
ok( ( grep { $_ eq $cafe_utf8 } @$after ),   'Latin-1 page rescued to exact UTF-8 bytes' );
ok( !( grep { $_ eq $cafe_legacy } @$after ), 'legacy spelling gone after rescue' );
is( slurp("$root/$cafe_utf8"), $content{cafe}, 'rescued content bytes exact' );
ok( ( grep { $_ eq $cp_utf8 } @$after ), 'CP1252 quotes and euro rescued as CP1252, not Latin-1 controls' );
is( slurp("$root/$cp_utf8"), $content{cp}, 'legacy content bytes untouched by the rename' );
ok( ( grep { $_ eq $nested_utf8 } @$after ), 'nested legacy page rescued in place' );

# Collision: refused, both untouched, named as a collision.
ok( ( grep { $_ eq $coll_legacy } @$after ), 'collision: legacy file still stands' );
is( slurp("$root/$coll_legacy"), $content{coll_l}, 'collision: legacy content untouched' );
is( slurp("$root/$coll_utf8"),   $content{coll_u}, 'collision: UTF-8 twin never overwritten' );
my $coll_issue = issue_for( $fix, 'coll' );
ok( $coll_issue && flat($coll_issue) =~ /colli|twin|exists|standing/i,
    'collision refusal named in the fix report' );

# Undefined CP1252 byte: refused and named, file untouched.
ok( ( grep { $_ eq $undef_name } @$after ), 'undefined-byte page left exactly as it stood' );
is( slurp("$root/$undef_name"), $content{undef}, 'undefined-byte content untouched' );
my $bad_issue = issue_for( $fix, 'bad' );
ok( $bad_issue && flat($bad_issue) =~ /undefined|cp1252|1252|invalid/i,
    'undefined-byte refusal named with its reason' );

SKIP: {
    skip 'symlink staging unavailable', 1 if !$linked;
    ok( -l "$root/$link_name", 'a legacy-named symlink is never renamed into a page' );
}

# Controls and the point of the rescue.
is( slurp("$root/$valid_utf8"), $content{valid}, 'valid UTF-8 page untouched' );
is( slurp("$root/ascii-660"),   $content{ascii}, 'ASCII page untouched' );
my @listed = $store->list_saved_pages;
ok( ( grep { $_ eq $cafe_utf8 || $_ eq decode( 'UTF-8', $cafe_utf8 ) } @listed ),
    'rescued page lists' ) or diag explain \@listed;
my $loaded = eval { $store->load_saved_page( decode( 'UTF-8', $cafe_utf8 ) ) };
ok( $loaded && $loaded->as_hash->{title} eq 'Cafe660', 'rescued page opens whole' ) or diag $@;

# Idempotent: a second fix changes no name and does not re-report
# the rescued pages as legacy.
my $second = $doctor->run( fix => 1 );
is_deeply( disk_names(), $after, 'second --fix renames nothing further' );
ok( !issue_for( $second, 'caf' ),   'rescued Latin-1 page not re-reported' );
ok( !issue_for( $second, 'quote' ), 'rescued CP1252 page not re-reported' );
ok( issue_for( $second, 'coll' ), 'standing collision still named, never silently dropped' );
ok( issue_for( $second, 'bad' ),  'standing undefined name still named' );

done_testing();

__END__

=head1 NAME

t/1211-issue660-legacy-page-rescue.t - doctor explicit rescue of legacy page names

=head1 PURPOSE

Pins issue 660: standing Latin-1/CP1252 saved page names are named
by doctor audit and renamed to UTF-8 only on explicit --fix, with
collisions and undefined CP1252 bytes refused and named, and no
file or content byte lost.

=head1 WHY IT EXISTS

Legacy-encoded pages vanished from listing, refused on open, and a
UTF-8 save forked a twin beside the untouched original. Michael
ruled rescue; Ryan ruled doctor explicit only, collision refused,
undefined refused named. A silent rename, an overwritten twin, or
a doctor report that dies encoding the very names it must name
would each be worse than the defect.

=head1 WHEN TO USE

On every proof run; Linux decides, Windows and macOS skip in words
because their Unicode filesystems cannot stage byte names.

=head1 HOW TO USE

prove -Iblib/lib -Iblib/arch -Ilib t/1211-issue660-legacy-page-rescue.t

=head1 WHAT USES IT

The Jenkins proof legs and the pair hostile read for issue 660.

=head1 EXAMPLES

A page seeded as Latin-1 bytes lists nowhere, is named by audit,
and after doctor --fix stands under exact UTF-8 bytes, lists, and
opens, while a collision pair and an undefined-byte name stand
untouched and named.

=cut
