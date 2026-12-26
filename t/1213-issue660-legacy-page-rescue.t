#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use File::Path qw(make_path);
use Encode qw(encode decode);
use FindBin ();
use lib "$FindBin::Bin/../lib";
use Unicode::Normalize qw(NFD);
delete @ENV{qw(DEVELOPER_DASHBOARD_BOOKMARKS DEVELOPER_DASHBOARD_RUNTIME_LAYERS RESULT)};

# Issue 660. Michael ruled rescue (8b); Ryan ruled the shape:
# doctor explicit rescue only (audit names, --fix renames, listing
# and opening never rename silently), a collision with a standing
# UTF-8 twin is refused with both files untouched, and a name
# carrying a byte CP1252 does not define is refused and named.
# Disk preservation is absolute: content bytes never change.
# Scope here is saved pages under the dashboards roots, nested
# files included. AC2 static consistency is pinned here: a legacy
# asset under dashboards/public serves byte-identical before and
# after --fix and is never renamed or forked (static roots stand
# inside the dashboards root, so a careless rescue walk could).
# Named residual, not pinned: a legacy-encoded directory component, and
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
    my @all = qw(caf quote nest coll bad nfd660 long660 trail660 u81660 u8d660 u8f660 u90660 u9d660);
    # Anchored filename shape, never a bare substring: "bad encoding"
    # prose and a tempdir embedding a stem must not false-red a
    # correct report. A name stem stands after a non-alphanumeric
    # and is followed by its legacy byte, escape or -660, not space.
    my $re = sub { my ($x)=@_; return qr/(?<![A-Za-z0-9])\Q$x\E(?![A-Za-z0-9 ])/ };
    my ($hit) = grep { my $f=flat($_); $f =~ $re->($stem) && !grep { $_ ne $stem && $f =~ $re->($_) } @all } legacy_issues($report);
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
my $nfd_legacy = "nfd660\xe9"; my $nfd_twin = encode('UTF-8', NFD("nfd660\x{e9}"));
seed($nfd_legacy, page_text('NfdLegacy660')); seed($nfd_twin, page_text('NfdTwin660'));
my $long_name = 'long660' . ("\xe9" x 200); seed($long_name, page_text('Long660'));
my $trail_name = "trail660\xe9 "; seed($trail_name, page_text('Trail660'));
# non-page fence: legacy name outside dashboards root, and meta file inside
open my $ofh, '>:raw', "$home/out\xe9-660" or die $!; print {$ofh} "x"; close $ofh;
seed('meta.codes', "codes660\n");
# Real fences inside the root: a marked staging home PageStore
# prunes, and (AC2) a legacy static asset under public/, which is
# a dashboards-root child and already serves.
make_path("$root/.dd-staging-660");
open my $mfh, '>', "$root/.dd-staging-660/.dd-staging-home" or die $!; print {$mfh} "staging\n"; close $mfh;
seed(".dd-staging-660/stg\xe9-660", page_text('Stg660'));
my $static_name = "stat\xe9-660.txt";
my $static_bytes = "static660 \xe9 bytes\n";
seed("public/others/$static_name", $static_bytes);
require Developer::Dashboard::Web::App;
my $app = bless { pages => $store }, 'Developer::Dashboard::Web::App';
my $served_before = $app->static_file_response( type => 'others', file => $static_name );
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
ok( $served_before->[0] == 200 && $served_before->[2] eq $static_bytes,
    'premise AC2: legacy static asset already serves 200 with exact bytes before rescue' );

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
    my $enc = Developer::Dashboard::JSON::json_encode($audit);
    my $dec = Developer::Dashboard::JSON::json_decode($enc);
    die 'stems lost' if !issue_for($dec,'caf') || !issue_for($dec,'bad');
    1;
};
ok( $json_ok, 'doctor report JSON round-trips with stems findable (raw bytes would refuse decode)' ) or diag $@;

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

ok( (grep { $_ eq $nfd_legacy } @$after) && (grep { $_ eq $nfd_twin } @$after), 'NFD twin is a collision after NFC: both stand, no fork' );
my $nfd_i = issue_for($fix,'nfd660');
ok( $nfd_i && flat($nfd_i) =~ /colli|twin|exists|standing|normal/i, 'NFD collision named with its reason, that file alone' );
ok( !(grep { $_ eq encode('UTF-8',"nfd660\x{e9}") } @$after), 'NFC fork target absent - copy-and-keep reds' );
is( slurp("$root/$nfd_legacy"), page_text('NfdLegacy660'), 'NFD legacy content untouched' );
is( slurp("$root/$nfd_twin"), page_text('NfdTwin660'), 'NFD twin content untouched' );
ok( (grep { $_ eq $long_name } @$after), 'unrenameable too-long name stands untouched, fix did not die' );
my $long_i = issue_for($fix,'long660');
ok( $long_i && flat($long_i) =~ /too long|nametoolong|length|255|exceed/i, 'too-long refusal named with its reason' );
ok( (grep { $_ eq $trail_name } @$after), 'invalid target (trailing space) refused, not rescued unopenable' );
my $trail_i = issue_for($fix,'trail660');
ok( $trail_i && flat($trail_i) =~ /invalid|not a valid|trailing|whitespace|space/i, 'invalid target named with its reason' );
ok( !(grep { $_ eq encode('UTF-8',"trail660\x{e9} ") || $_ eq encode('UTF-8',"trail660\x{e9}") } @$after),
    'neither trailing-space nor trimmed UTF-8 target forked' );
# rescued_name means rescuable: it is the proxy the unreadable-marker
# cell below judges, so a refusal must never carry one. Q found it
# assigned before the too-long, invalid and collision checks.
{
    my $cafe_i = issue_for( $audit, 'caf' );
    is( $cafe_i && $cafe_i->{rescued_name}, "caf\x{e9}-660",
        'control: a rescuable audit issue carries its exact rescued_name' );
    for my $pair ( [ $audit, 'audit' ], [ $fix, 'fix' ] ) {
        for my $stem (qw(coll nfd660 long660 trail660)) {
            my $i = issue_for( $pair->[0], $stem );
            ok( $i && !defined $i->{rescued_name},
                "$pair->[1]: refused $stem issue carries no rescued_name" );
        }
    }
}
ok( -e "$root/.dd-staging-660/stg\xe9-660" && !-e "$root/.dd-staging-660/".encode('UTF-8',"stg\x{e9}-660"),
    'marked staging home pruned whole: legacy page inside never rescued' );
my $served_after = $app->static_file_response( type => 'others', file => $static_name );
ok( $served_after->[0] == 200 && $served_after->[2] eq $static_bytes,
    'AC2: legacy static asset serves identical after --fix' );
ok( -e "$root/public/others/$static_name" && !-e "$root/public/others/".encode('UTF-8',"stat\x{e9}-660.txt"),
    'AC2: static asset never renamed or forked by page rescue' );
ok( -e "$home/out\xe9-660", 'legacy name outside dashboards root never renamed' );
is( slurp("$root/meta.codes"), "codes660\n", 'meta file untouched' );
is( (stat "$root/$cafe_utf8")[2] & 0777, 0600, 'rescued mode preserved 0600' );
for my $pair ([$cp_utf8,'Quote660'],[$nested_utf8,'Nest660']) {
  my $id = decode('UTF-8',$pair->[0]);
  my $l = eval { $store->load_saved_page($id) };
  ok( $l && $l->as_hash->{title} eq $pair->[1], "$pair->[1] opens after rescue" ) or diag $@;
}
# BOOKMARKS root scanned (not only doctor known roots)
{
  my $bm = tempdir(CLEANUP=>1); local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS}=$bm;
  open my $h,'>:raw',"$bm/bm\xe9-660" or die $!; print {$h} page_text('Bm660'); close $h;
  my $p2=Developer::Dashboard::PathRegistry->new(home=>$home);
  Developer::Dashboard::Doctor->new(paths=>$p2)->run(fix=>1);
  ok( -e "$bm/".encode('UTF-8',"bm\x{e9}-660"), 'DEVELOPER_DASHBOARD_BOOKMARKS root rescued' );
}
# Idempotent: a second fix changes no name and does not re-report
# the rescued pages as legacy.
my $second = $doctor->run( fix => 1 );
is_deeply( disk_names(), $after, 'second --fix renames nothing further' );
ok( !issue_for( $second, 'caf' ),   'rescued Latin-1 page not re-reported' );
ok( !issue_for( $second, 'quote' ), 'rescued CP1252 page not re-reported' );
ok( issue_for( $second, 'coll' ), 'standing collision still named, never silently dropped' );
ok( issue_for( $second, 'bad' ),  'standing undefined name still named' );
ok( issue_for($second,'nfd660') && issue_for($second,'long660') && issue_for($second,'trail660'),
    'second fix re-names NFD, too-long and invalid refusals, none silently dropped' );

# Narrow re-attack cells: layered root, every undefined CP1252 byte,
# valid-UTF-8 mojibake untouched, opening before rescue renames nothing.
{
  my $layer=tempdir(CLEANUP=>1); my $lroot="$layer/dashboards"; make_path($lroot);
  local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS}=$layer;
  my $seed2=sub{ my($n,$c)=@_; open my $h,'>:raw',"$lroot/$n" or die $!; print {$h} $c; close $h; };
  $seed2->("lay\xe9-660",page_text('Lay660'));
  my @undef=(0x81,0x8d,0x8f,0x90,0x9d);
  $seed2->(sprintf("u%02x660",$_).chr($_),page_text('U660')) for @undef;
  my $moji=encode('UTF-8',"moj\x{c3}\x{a9}-660"); $seed2->($moji,page_text('Moji660'));
  my $p3=Developer::Dashboard::PathRegistry->new(home=>$home);
  my $s3=Developer::Dashboard::PageStore->new(paths=>$p3);
  eval { $s3->load_saved_page("lay\x{e9}-660") };
  ok(-e "$lroot/lay\xe9-660", 'opening before rescue renames nothing');
  my $r=Developer::Dashboard::Doctor->new(paths=>$p3)->run(fix=>1);
  ok(-e "$lroot/".encode('UTF-8',"lay\x{e9}-660"), 'project/layered dashboards root rescued, not only home');
  ok(!grep({!-e "$lroot/".sprintf("u%02x660",$_).chr($_)} @undef), 'all five undefined CP1252 bytes refused untouched');
  ok(-e "$lroot/$moji", 'valid UTF-8 mojibake name correctly untouched');
  my @li=legacy_issues($r);
  ok(!grep({ !issue_for($r, sprintf('u%02x660',$_)) } @undef), 'each undefined layered refusal its own issue, aggregate cannot green');
}

# Hostile read cells (Iris, 19 Dec 2026): combinations the first
# pins did not stage. A legacy-encoded directory holding an ASCII
# page was silent (only a legacy filename inside it was named), so
# the page stayed invisible with doctor saying nothing; and a
# backslash in a POSIX name was "rescued" fixed=1 into a name
# listing mangles (backslash read as a separator), still unlisted.
# Both must be refused and named, files untouched - never silent,
# never a rescue into an unopenable name.
{
  my $h2 = tempdir( CLEANUP => 1 );
  my $p2 = Developer::Dashboard::PathRegistry->new( home => $h2 );
  my $r2 = $p2->dashboards_root; make_path($r2);
  my $seed3 = sub {
    my ( $n, $c ) = @_;
    my $f = "$r2/$n"; my ($d) = $f =~ m{\A(.*)/[^/]+\z}; make_path($d);
    open my $h, '>:raw', $f or die "$f: $!"; print {$h} $c; close $h; chmod 0600, $f;
  };
  $seed3->( "legdir\xe9/plain660",  page_text('Plain660') );
  $seed3->( "back\\slash\xe9-660",  page_text('Back660') );
  my $s2 = Developer::Dashboard::PageStore->new( paths => $p2 );
  is( scalar( () = $s2->list_saved_pages ), 0, 'premise: neither page lists before doctor' );
  my $rep = Developer::Dashboard::Doctor->new( paths => $p2 )->run( fix => 1 );
  my @li = legacy_issues($rep);
  my ($dir_issue) = grep { flat($_) =~ /legdir/ } @li;
  ok( $dir_issue && !$dir_issue->{fixed},
      'legacy directory holding an ASCII page is named and refused, never silent' );
  ok( -e "$r2/legdir\xe9/plain660", 'ASCII page under legacy directory untouched' );
  my ($back_issue) = grep { flat($_) =~ /slash/ } @li;
  ok( $back_issue && !$back_issue->{fixed},
      'backslash legacy name refused and named, not rescued into an unlisted name' );
  ok( -e "$r2/back\\slash\xe9-660", 'backslash legacy file untouched' );
}

# Q loop-back (19 Dec 2026): a staging marker that stands but
# cannot be opened fell through the walk, so legacy files inside a
# possible staging home were claimed rescuable and renamed on
# --fix. Listing is read-only; doctor renames, so conservative
# wins: unreadable marker means do not walk it. Staged honestly in
# a BOOKMARKS root (outside the runtime permission repair, which
# would otherwise chmod the marker readable first and mask the
# fault) by a child that drops root privileges when it has them,
# so chmod 000 really refuses the open - premise asserted in the
# child, never assumed. Linux judges; a leg that cannot stage the
# refusal skips in words, which is not a pass.
{
  my $h3 = tempdir( CLEANUP => 1 ); chmod 0777, $h3;
  my $bm = tempdir( CLEANUP => 1 ); chmod 0777, $bm;
  my %dirs = (
    unread  => [ 'unread660', "staging\n", 0000, "hid\xe9-660" ],
    staging => [ 'staged660', "staging\n", 0644, "pru\xe9-660" ],
    plain   => [ 'plain660d', "not staging\n", 0644, "wal\xe9-660" ],
  );
  for my $v ( values %dirs ) {
    make_path("$bm/$v->[0]"); chmod 0777, "$bm/$v->[0]";
    open my $m, '>', "$bm/$v->[0]/.dd-staging-home" or die $!;
    print {$m} $v->[1]; close $m; chmod $v->[2], "$bm/$v->[0]/.dd-staging-home";
    open my $f, '>:raw', "$bm/$v->[0]/$v->[3]" or die $!;
    print {$f} page_text('Marker660'); close $f; chmod 0666, "$bm/$v->[0]/$v->[3]";
  }
  my $script = "$h3/child660.pl";
  open my $sf, '>', $script or die $!;
  print {$sf} <<'CHILD';
use strict; use warnings;
my ( $lib, $home, $marker ) = @ARGV;
unshift @INC, $lib;
chdir $home or die $!;
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Doctor;
require Developer::Dashboard::PageStore;
my $d = Developer::Dashboard::Doctor->new(
    paths => Developer::Dashboard::PathRegistry->new( home => $home ) );
# Modules loaded first; only then drop privileges, so the walk
# itself runs as a user the marker mode really refuses.
if ( $> == 0 ) {
    my @pw = getpwnam('nobody');
    my ( $uid, $gid ) = @pw ? @pw[2,3] : ( 65534, 65534 );
    $) = "$gid $gid"; $( = $gid; $> = $uid; $< = $uid;
}
print 'PREMISE_OPEN_FAILS ', ( open( my $x, '<', $marker ) ? 0 : 1 ), "\n";
# The legacy walk directly (run() integration is pinned above; a
# privilege-dropped child cannot stage helpers or repair modes).
for my $stage ( [ AUDIT => 0 ], [ FIX => 1 ] ) {
    for my $i ( $d->_legacy_page_name_issues( fix => $stage->[1] ) ) {
        print join( "\t", $stage->[0], $i->{page} // '', $i->{fixed} ? 1 : 0,
            defined $i->{rescued_name} ? 1 : 0 ), "\n";
    }
    print "$stage->[0]_DONE\n";
}
CHILD
  close $sf; chmod 0644, $script;
  local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $bm;
  my $out = qx{"$^X" "$script" "$FindBin::Bin/../lib" "$h3" "$bm/unread660/.dd-staging-home" 2>&1};
  SKIP: {
    skip 'unreadable marker cannot be staged on this leg (privileges); Linux non-root judges', 5
      if $out !~ /PREMISE_OPEN_FAILS 1/;
    ok( $out =~ /AUDIT_DONE/ && $out =~ /FIX_DONE/, 'marker child ran audit and fix whole' ) or diag $out;
    my @audit_hid = grep { /\AAUDIT\t/ && /hid/ } split /\n/, $out;
    ok( !scalar( grep { /\t1\z/ } @audit_hid ),
        'unreadable staging marker: audit never claims the file inside rescuable' ) or diag $out;
    ok( -e "$bm/unread660/hid\xe9-660" && !-e "$bm/unread660/" . encode( 'UTF-8', "hid\x{e9}-660" ),
        'unreadable staging marker: legacy file untouched on --fix, no UTF-8 twin' );
    ok( -e "$bm/staged660/pru\xe9-660" && !-e "$bm/staged660/" . encode( 'UTF-8', "pru\x{e9}-660" ),
        'control: readable staging marker still pruned whole' );
    ok( -e "$bm/plain660d/" . encode( 'UTF-8', "wal\x{e9}-660" ),
        'control: readable non-staging marker still walked and rescued' );
  }
  chmod 0644, "$bm/unread660/.dd-staging-home";
}

done_testing();

__END__

=head1 NAME

t/1213-issue660-legacy-page-rescue.t - doctor explicit rescue of legacy page names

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

prove -Iblib/lib -Iblib/arch -Ilib t/1213-issue660-legacy-page-rescue.t

=head1 WHAT USES IT

The Jenkins proof legs and the pair hostile read for issue 660.

=head1 EXAMPLES

A page seeded as Latin-1 bytes lists nowhere, is named by audit,
and after doctor --fix stands under exact UTF-8 bytes, lists, and
opens, while a collision pair and an undefined-byte name stand
untouched and named.

=cut
