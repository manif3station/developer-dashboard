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
# A directory or dangling link at the deepest write target keeps
# PageStore's 400 even when a lower layer holds raw content. The
# recovery link uses /?new_page=1 so a saved index cannot catch it.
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
# Elif attack round: inert source/render autosave at the named,
# root and alias seats, root Play, bogus exact 400, inert missing
# twins, root parseable/missing meta and root onto the alias
# (both _save_editor_page callers), the corrupt skill direct
# edit road, and words judged on visible text nodes only with
# Blank page judged as the served template.
# Windows and macOS unrun locally, never passes; non-ASCII
# filename and symlink cells skip named on Windows.

use strict;
use warnings;

use Cwd ();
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
use Developer::Dashboard::SkillDispatcher;
use Developer::Dashboard::Web::App;

{
    package Local::Issue725::PageStoreWithoutCandidates;

    # Return the first write path and its canonical id so the App can
    # exercise its compatibility path without private candidate lookup.
    sub canonical_page_id { return $_[1] }
    sub page_file         { return $_[0]->{write_target} }
}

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
            # Symlinks recorded by target, other leaves by kind,
            # never opened (a FIFO would block): a symlink or
            # empty staging in dashboards moves this tree.
            return if -d $_ && !-l $_;
            $seen{ substr( $_, length $base ) } =
                -l $_ ? 'SYMLINK' . chr(0) . ( readlink($_) // '' )
              : -f $_ ? slurp_bytes($_)
              :         'OTHER' . chr(0) . ( -p $_ ? 'fifo' : -S $_ ? 'socket' : 'leaf' );
        } }, $base );
    return \%seen;
}
# One pathname, however spelled (proof 1468, Windows): the
# dashboards root is built with File::Spec, so on Windows the
# staged entry carries backslashes, while File::Find reports
# the same file with forward slashes, and a string exclusion
# returned the standing entry itself as its own copy in every
# non-empty cell - the refusal, byte and tree cells before it
# were green, and the empty-entry cells, which search for no
# bytes, passed. A test seam, not a product copy. Exclusion is
# now the resolved pathname: realpath (Cwd::abs_path) settles
# relative and absolute, dot and dot-dot segments, doubled
# separators, trailing separators, symlinked or junction
# parents and the true case; on Windows the long name settles
# an 8.3 spelling and the whole path is case-folded (drive
# case included), because that filesystem answers to any case.
# The scan root and the entry are both derived from the same
# home, so a drive spelling and its UNC twin never meet here;
# either family canonicalises consistently within itself, and
# a leading double slash is kept, never collapsed into a local
# path. Deliberately the pathname, never dev and inode: a
# hardlink backup is the same inode under another name and
# must still red, and Windows stat inodes cannot be trusted
# to tell files apart at all.
sub canon_path {
    my ($path) = @_;
    return '' if !defined $path || $path eq '';
    $path =~ s{\\}{/}g if $is_windows;
    $path =~ s{/\z}{} if length($path) > 1;
    if ($is_windows) {
        # 8.3 leaf or parent spelling to the long name first;
        # GetLongPathName does not resolve a symlink leaf.
        my $long = eval { require Win32; Win32::GetLongPathName($path) };
        $path = $long if defined $long && length $long;
        $path =~ s{\\}{/}g;
    }
    # Identity is the resolved parent plus the leaf name, never
    # the resolved leaf (Elif delta): resolving the leaf would
    # call a symlink backup the entry itself and exclude it.
    my ( $parent, $leaf ) = $path =~ m{\A(.*)/([^/]+)\z} ? ( $1, $2 ) : ( '.', $path );
    $parent = '/' if $parent eq '';
    my $real = Cwd::abs_path($parent);
    $parent = defined $real && length $real
      ? $real : File::Spec->canonpath( File::Spec->rel2abs($parent) );
    if ($is_windows) {
        my $long = eval { require Win32; Win32::GetLongPathName($parent) };
        $parent = $long if defined $long && length $long;
        $parent =~ s{\\}{/}g;
    }
    $path = $parent eq '/' ? "/$leaf" : "$parent/$leaf";
    my $unc = $path =~ m{\A//} ? '//' : '';
    $path =~ s{\A//}{} if $unc;
    $path =~ s{/+}{/}g;
    $path = $unc . $path;
    # Windows only folds case; a per-directory case-sensitive
    # Windows twin is bound named, the temp home is not that seat.
    return $is_windows ? lc $path : $path;
}
sub copies_of {
    my ( $needle, $except ) = @_;
    return [] if !defined $needle || $needle eq '';
    my %standing = map { $_ => 1 } grep { length } canon_path($except);
    # A standing symlink entry: its target in the home is the
    # entry's own bytes, not a copy; a link under another leaf is.
    if ( -l $except ) {
        my $target = Cwd::abs_path($except);
        $standing{ canon_path($target) } = 1 if defined $target;
    }
    my @found;
    File::Find::find(
        { no_chdir => 1, wanted => sub {
            # Symlink leaves judged by the bytes they point at.
            # Bound plainly: File::Find does not descend a
            # symlinked parent, so a copy under one outside
            # dashboards is not claimed; the dashboards tree
            # records every symlink there, the product write
            # seat. An unreadable copy outside dashboards reads
            # undef here; inside, its tree key covers it.
            return if !-f $_;
            return if $standing{ canon_path($_) };
            my $bytes = slurp_bytes($_);
            push @found, $_ if defined $bytes && index( $bytes, $needle ) >= 0;
        } }, $home );
    return \@found;
}

# Words are judged on text nodes the user can see (Elif attack,
# 20 Dec 2026): script, style, head, template, comments, tags and
# their attributes, and hidden elements (hidden attribute or
# class, aria-hidden, display:none, visibility:hidden) carry no
# words here. A hidden div plus a title attribute plus a comment
# passed the old script/style-only strip whole. Plain text and
# JSON refusals pass through untouched; entities are decoded so
# an honest can&#39;t still reads as can't.
sub visible {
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
sub blank_template {
    my ($body) = @_;
    return visible($body) =~ /HTML:\s+Blank page\b/ ? 1 : 0;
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
        "$label: no backup, history, trash or staging copy in the home outside a symlinked parent, dashboards symlinks in the tree" );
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
          blank    => blank_template( $r->[2] ),
          missing  => index( $r->[2], 'does not exist yet' ) >= 0 ? 1 : 0,
          existing => index( $r->[2], 'already holds its own blocks' ) >= 0 ? 1 : 0,
          invite   => index( $r->[2], 'save this page to create it' ) >= 0 ? 1 : 0 },
        { form => 0, blank => 0, missing => 0, existing => 0, invite => 0 },
        "$label: no saveable blank, no missing claim, no existing-blocks claim, no invitation" );
    return;
}


# The words detector itself, staged: hidden carriers say nothing,
# honest text does, and Blank page is judged as the template.
{
    my $words = 'a standing entry you cannot edit, nothing was saved';
    my $hidden = "<html><head><title>$words</title></head><body>"
      . "<!-- $words --><div hidden>$words</div>"
      . "<div style=\"display: none\">$words</div>"
      . "<div aria-hidden=\"true\">$words</div>"
      . "<p title=\"$words\">Refused.</p>"
      . "<script>$words</script><input type=\"hidden\" value=\"$words\">"
      . '</body></html>';
    ok( visible($hidden) !~ $UNEDITABLE && visible($hidden) !~ $NOT_SAVED,
        '725 detector: comment, head, hidden, attribute, script and hidden-input words are not visible words' );
    ok( visible("<p>An entry stands there and you can&#39;t edit it; nothing was saved.</p>") =~ $UNEDITABLE
          && visible("<p>An entry stands there and you can&#39;t edit it; nothing was saved.</p>") =~ $NOT_SAVED,
        '725 detector: honest visible text, entities decoded, still reads whole' );
    ok( !blank_template('<p>This is not a Blank page and no editor is offered.</p>')
          && blank_template( '<textarea>' . "HTML:\n\nBlank page\n" . '</textarea>' ),
        '725 detector: Blank page is the served template, never the bare phrase in a truthful sentence' );
}

# The copy scan itself, staged (proof 1468): the standing
# entry excluded however its pathname is spelled, and every
# real copy still found by name. An empty copy carries no
# bytes to search for, so that half is the tree identity the
# refusal cells already assert, staged here so it is proven
# to move rather than assumed.
{
    my $entry = "$home/scan725/entry725";
    write_bytes( $entry, "SCANNEEDLE725 standing\n" );
    my @spellings = (
        $entry, "$home/scan725/./entry725", "$home//scan725//entry725",
        "$home/scan725/sub/../entry725", 'scan725/./entry725',
    );
    make_path("$home/scan725/sub");
    if ($is_windows) {
        ( my $back = $entry ) =~ s{/}{\\}g;
        push @spellings, $back, uc $entry, uc $back;
    }
    is_deeply(
        [ map { scalar @{ copies_of( 'SCANNEEDLE725', $_ ) } } @spellings ],
        [ (0) x @spellings ],
        '725 scan detector: the standing entry is never its own copy, dot, doubled, relative'
          . ( $is_windows ? ', backslash and any-case spellings included' : '' ) );
    write_bytes( "$home/scan725/entry725.bak", "SCANNEEDLE725 standing\n" );
    write_bytes( "$home/scan725/trash/renamed-wholly", "x SCANNEEDLE725 y\n" );
    my $linked = eval { link $entry, "$home/scan725/history-hardlink" } ? 1 : 0;
    my $found = copies_of( 'SCANNEEDLE725', "$home/scan725/./entry725" );
    my %by_name = map { ( split m{/}, $_ )[-1] => 1 } @$found;
    ok( $by_name{'entry725.bak'} && $by_name{'renamed-wholly'}
          && ( !$linked || $by_name{'history-hardlink'} )
          && @$found == ( $linked ? 3 : 2 ),
        '725 scan detector: same-bytes backup, renamed trash copy and hardlink all still found by name' )
      or diag "linked=$linked found=@$found";

    # Elif delta mutants, each staged by name: basename exclusion,
    # lc-everywhere, and a symlink backup invisible to both guards.
    write_bytes( "$home/scan725/.trash/entry725", "TRASHNEEDLE725\n" );
    is_deeply( [ map { s{\A.*scan725/}{}r } @{ copies_of( 'TRASHNEEDLE725', $entry ) } ],
        ['.trash/entry725'],
        '725 scan detector: a same-basename trash copy is found exact, never excluded by basename' );
  SKIP: {
    write_bytes( "$home/scan725/caseprobe/a725", "x\n" );
    skip 'filesystem is case-insensitive here, no distinct case twin; not a pass', 1
      if -e "$home/scan725/caseprobe/A725";
    write_bytes( "$home/scan725/ENTRY725", "CASENEEDLE725\n" );
    opendir my $dh, "$home/scan725" or die "opendir: $!";
    my @names = readdir $dh; closedir $dh;
    ok( ( grep { $_ eq 'entry725' } @names ) && ( grep { $_ eq 'ENTRY725' } @names )
          && @{ copies_of( 'CASENEEDLE725', $entry ) } == 1,
        '725 scan detector: premise two distinct entries, the case twin ENTRY725 found, never case-folded away' );
  }
  SKIP: {
    skip 'symlink staging on Windows is not judged here; not a pass', 3 if $is_windows;
    write_bytes( "$home/scan725/linkentry725", "LINKNEEDLE725\n" );
    my $tree_clean = tree_of($root);
    symlink "$home/scan725/linkentry725", "$root/.backup-link725" or die "symlink: $!";
    my $link_found = copies_of( 'LINKNEEDLE725', "$home/scan725/linkentry725" );
    my $tree_link  = tree_of($root);
    unlink "$root/.backup-link725";
    ok( @$link_found == 1 && $link_found->[0] =~ m{/\.backup-link725\z},
        '725 scan detector: a symlink backup in dashboards is a copy, its leaf never resolved into the entry' )
      or diag "found=@$link_found";
    ok( scalar( keys %$tree_link ) == scalar( keys %$tree_clean ) + 1
          && ( grep { /linkentry725/ } values %$tree_link ),
        '725 scan detector: the dashboards tree records the symlink and its target' );
    write_bytes( "$home/scan725/target725", "TARGETNEEDLE725\n" );
    symlink "$home/scan725/target725", "$home/scan725/standing-link725" or die "symlink: $!";
    is_deeply( copies_of( 'TARGETNEEDLE725', "$home/scan725/standing-link725" ), [],
        '725 scan detector: a standing symlink and its home target are the entry, not its copies' );
  }
  SKIP: {
    skip '8.3 spelling is a Windows seat, unrun here; not a pass', 1 if !$is_windows;
    my $long_entry = "$home/scan725/long-entry-name725.txt";
    write_bytes( $long_entry, "SHORTNEEDLE725\n" );
    my $short = eval { require Win32; Win32::GetShortPathName($long_entry) };
    skip 'no distinct 8.3 name on this Windows leg; not a pass', 1
      if !defined $short || $short eq '' || lc( $short =~ s{\\}{/}gr ) eq lc $long_entry;
    is_deeply( copies_of( 'SHORTNEEDLE725', $short ), [],
        '725 scan detector: the 8.3 spelling is the standing entry itself, never its own copy' );
  }
    my $tree_before = tree_of($root);
    write_bytes( "$root/.staging-empty725", '' );
    my $tree_with = tree_of($root);
    unlink "$root/.staging-empty725";
    ok( !exists $tree_before->{ ( grep { /staging-empty725/ } keys %$tree_with )[0] // 'none' }
          && scalar( keys %$tree_with ) == scalar( keys %$tree_before ) + 1,
        '725 scan detector: an empty staging file moves the tree identity every refusal cell asserts' );
    require File::Path;
    File::Path::remove_tree("$home/scan725");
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


    # Inert modes and root Play (Elif attack): 658 inert modes
    # save through the autosave road by design, so mode=source
    # and mode=render autosave destroyed the raw entry 200 at the
    # named and the root seat alike, and root dd_play=1 answered
    # 303 and destroyed. A guard on the edit-mode face, or Play
    # judged only on the named route, greens everything above.
    for my $mode (qw(source render)) {
        for my $seat ( [ "named inert $mode autosave", "/app/$id/edit" ],
            [ "root inert $mode autosave", '/' ] )
        {
            my ( $name, $path ) = @$seat;
            write_bytes( "$root/$id", $content );
            my $before = tree_of($root);
            pin_refusal( "725 door $name",
                post_instruction( $path, undef, mode => $mode, dd_autosave => 1,
                    instruction => template_for( $id, '<p>INERT725</p>' ) ),
                "$root/$id", $content, 'keep725x', $before );
        }
    }
    write_bytes( "$root/$id", $content );
    {
        my $before = tree_of($root);
        pin_refusal( '725 door root Play dd_play=1',
            post_instruction( '/', 'dd_play=1', mode => 'render',
                instruction => template_for($id) ),
            "$root/$id", $content, 'keep725x', $before );
    }
    # Bogus mode keeps its exact 400 at both seats, entry whole:
    # the disk judgement never widens or narrows mode validation.
    for my $seat ( [ 'named', "/app/$id/edit" ], [ 'root', '/' ] ) {
        write_bytes( "$root/$id", $content );
        is( post_instruction( $seat->[1], undef, mode => 'bogus', dd_autosave => 1,
                instruction => template_for($id) )->[0],
            400, "725 control: $seat->[0] bogus mode stays exact 400" );
        is( slurp_bytes("$root/$id"), $content,
            "725 control: $seat->[0] bogus mode left the entry byte-identical" );
    }
    # Ordinary inert twins: no over-refusal. The same inert
    # autosave faces create a genuinely missing page whole.
    for my $mode (qw(source render)) {
        unlink "$root/inertmade725";
        my $r = post_instruction( '/app/inertmade725/edit', undef, mode => $mode,
            dd_autosave => 1,
            instruction => template_for( 'inertmade725', '<p>INERTMADE725</p>' ) );
        is( $r->[0], 200, "725 control: inert $mode autosave still creates a missing page 200" );
        ok( index( slurp_bytes("$root/inertmade725") // '', 'INERTMADE725' ) >= 0,
            "725 control: inert $mode created content stands whole on disk" );
    }
    unlink "$root/inertmade725";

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
    ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && visible( $r->[2] ) =~ $NOT_SAVED,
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


# Destination judgement at BOTH _save_editor_page callers (Elif
# attack): root POST onto meta.codes destroyed it 200. Arbitrary
# content alone would not prove the by-name check at the root
# seat, because an uneditable guard refuses it anyway, so the
# root cells are parseable and missing meta, which only the
# by-name judgement can refuse.
{
    my $content = "TITLE: M725\n$sep\nBOOKMARK: meta.codes\n$sep\nHTML: <p>ROOTMETAPARSE725</p>\n";
    write_bytes( "$root/meta.codes", $content );
    my $before = tree_of($root);
    pin_refusal( '725 root door onto parseable meta.codes',
        post_instruction( '/', undef, mode => 'edit',
            instruction => template_for('meta.codes') ),
        "$root/meta.codes", $content, 'ROOTMETAPARSE725', $before );
    unlink "$root/meta.codes";
    unlink "$root/meta.head";
    my $r = post_instruction( '/', undef, mode => 'edit', dd_autosave => 1,
        instruction => template_for('meta.head') );
    ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && !-e "$root/meta.head",
        '725 root door onto missing meta.head: never written by name at the root seat either' )
      or diag "status=$r->[0] exists=" . ( -e "$root/meta.head" ? 1 : 0 );
    unlink "$root/meta.head";
}

# --- Skill alias and direct, valid and corrupt -------------------
my $skill_dir = File::Spec->catdir( $home, '.developer-dashboard',
    'skills', 'skill725', 'dashboards' );
my $skill_index = "TITLE: S725\n$sep\nBOOKMARK: skill725/index\n$sep\nHTML: <p>SK725</p>\n";
my $skill_bad   = "CORRUPT SKILL725 {{{\n";
write_bytes( "$skill_dir/index",  $skill_index );
write_bytes( "$skill_dir/bad725", $skill_bad );
{
    local *Developer::Dashboard::Web::App::_resolve_skill_route_spec = sub {
        return {
            skill_name     => 'skill725',
            skill_layers   => ['test-layer'],
            route_segments => ['index'],
        };
    };
    local *Developer::Dashboard::SkillDispatcher::_page_location = sub {
        die "725 skill page lookup failure\n";
    };
    my $error = eval { $app->_skill_file_standing('skill725/index'); 1 };
    ok( !$error, '725 skill standing lookup exposes dispatcher failures' );
    like( $@, qr/725 skill page lookup failure/,
        '725 skill standing lookup does not mistake a dispatcher failure for a missing file' );
}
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
        ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && visible( $r->[2] ) =~ $NOT_SAVED,
            "725 valid alias $name: refused 4xx, not saved, never a blank shadow 200" )
          or diag "status=$r->[0] body=" . substr( $r->[2] =~ s/\s+/ /gr, 0, 240 );
        is_deeply( tree_of($root), $before,
            "725 valid alias $name: no shadow file, the dashboards tree byte-identical" );
        is( slurp_bytes("$skill_dir/index"), $skill_index,
            "725 valid alias $name: the skill file byte-identical" );
    }

    # Inert alias autosave and the root door onto the alias
    # (Elif attack): both created the blank shadow 200. The
    # skill-standing judgement must stand at both callers and
    # every carrier face, not the edit-mode named seat alone.
    for my $road (
        [ 'inert source autosave', sub { post_instruction( '/app/skill725/bookmarks/index/edit', undef,
            mode => 'source', dd_autosave => 1,
            instruction => template_for( 'skill725/bookmarks/index', '<p>INERT725</p>' ) ) } ],
        [ 'inert render autosave', sub { post_instruction( '/app/skill725/bookmarks/index/edit', undef,
            mode => 'render', dd_autosave => 1,
            instruction => template_for( 'skill725/bookmarks/index', '<p>INERT725</p>' ) ) } ],
        [ 'root door onto the alias', sub { post_instruction( '/', undef,
            mode => 'edit', instruction => template_for('skill725/bookmarks/index') ) } ],
      )
    {
        my ( $name, $act ) = @$road;
        unlink "$root/skill725/bookmarks/index";
        my $before = tree_of($root);
        my $r = $act->();
        ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && visible( $r->[2] ) =~ $NOT_SAVED,
            "725 valid alias $name: refused 4xx in visible words, not saved, never a shadow 200" )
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
    ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && visible( $r->[2] ) =~ $NOT_SAVED,
        '725 corrupt alias Save: refused 4xx, not saved' )
      or diag "status=$r->[0]";
    is_deeply( tree_of($root), $before,
        '725 corrupt alias Save: no shadow, tree byte-identical' );
    is( request( path => '/app/skill725/bookmarks/bad725' )->[0], 404,
        '725 corrupt alias: the bare road stays its same 404, no blank served in its place' );
    is( slurp_bytes("$skill_dir/bad725"), $skill_bad,
        '725 corrupt alias: the skill bytes whole' );


    # A raw saved bookmark takes precedence as the standing
    # destination even when the same address has a valid skill
    # fallback. GET and Play must both refuse the saved entry.
    my $raw_skill_alias = "CORRUPT SAVED SKILL ALIAS725 {{{\n";
    write_bytes( "$root/skill725/bookmarks/index", $raw_skill_alias );
    pin_truthful_edit( '725 saved raw entry over skill alias edit',
        request( path => '/app/skill725/bookmarks/index/edit' ) );
    my $raw_skill_tree = tree_of($root);
    $r = post_instruction( '/app/skill725/bookmarks/index', 'dd_play=1',
        mode => 'render', instruction => template_for('skill725/bookmarks/index') );
    ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && visible( $r->[2] ) =~ $NOT_SAVED,
        '725 saved raw entry over skill alias Play: refused rather than rendering' )
      or diag "status=$r->[0] body=" . substr( $r->[2] =~ s/\s+/ /gr, 0, 240 );
    is_deeply( tree_of($root), $raw_skill_tree,
        '725 saved raw entry over skill alias Play: tree remains unchanged' );
    is( slurp_bytes("$root/skill725/bookmarks/index"), $raw_skill_alias,
        '725 saved raw entry over skill alias: saved bytes remain unchanged' );
    unlink "$root/skill725/bookmarks/index";

    SKIP: {
        skip 'FIFO and skill alias overlap require POSIX; not a pass', 6 if $is_windows;
        require POSIX;
        my $alias_fifo = "$root/skill725/bookmarks/index";
        POSIX::mkfifo( $alias_fifo, 0600 ) or die "mkfifo $alias_fifo: $!";
        pin_truthful_edit( '725 standing FIFO over skill alias edit',
            request( path => '/app/skill725/bookmarks/index/edit' ) );
        my $alias_fifo_tree = tree_of($root);
        $r = post_instruction( '/app/skill725/bookmarks/index', 'dd_play=1',
            mode => 'render', instruction => template_for('skill725/bookmarks/index') );
        ok( $r->[0] == 409 && visible( $r->[2] ) =~ $UNEDITABLE
              && visible( $r->[2] ) =~ $STANDING && visible( $r->[2] ) =~ $NOT_SAVED,
            '725 standing FIFO over skill alias Play: uneditable entry refusal, not skill render' )
          or diag "status=$r->[0] body=" . substr( $r->[2] =~ s/\s+/ /gr, 0, 240 );
        is( -p $alias_fifo ? 1 : 0, 1,
            '725 standing FIFO over skill alias: the standing FIFO remains intact' );
        is_deeply( tree_of($root), $alias_fifo_tree,
            '725 standing FIFO over skill alias: dashboard tree stays intact' );
        is( slurp_bytes("$skill_dir/index"), $skill_index,
            '725 standing FIFO over skill alias: skill source stays unchanged' );
        unlink $alias_fifo;
    }

    SKIP: {
        skip 'FIFO and direct skill overlap require POSIX; not a pass', 8 if $is_windows;
        require POSIX;
        my $direct_fifo = "$root/skill725/index";
        POSIX::mkfifo( $direct_fifo, 0600 ) or die "mkfifo $direct_fifo: $!";
        pin_truthful_edit( '725 standing FIFO over direct skill edit',
            request( path => '/app/skill725/index/edit' ) );
        my $direct_fifo_tree = tree_of($root);
        $r = post_instruction( '/app/skill725/index/edit', undef,
            mode => 'edit', dd_autosave => 1,
            instruction => template_for('skill725/index') );
        ok( $r->[0] == 409 && $r->[2] =~ /"saved"\s*:\s*0/,
            '725 standing FIFO over direct skill autosave: refused in the acknowledgement' )
          or diag "status=$r->[0] body=$r->[2]";
        $r = post_instruction( '/app/skill725/index/edit', undef,
            mode => 'edit', instruction => template_for('skill725/index') );
        ok( $r->[0] == 409 && visible( $r->[2] ) =~ $UNEDITABLE
              && visible( $r->[2] ) =~ $STANDING && visible( $r->[2] ) =~ $NOT_SAVED,
            '725 standing FIFO over direct skill Save: uneditable refusal' );
        $r = post_instruction( '/app/skill725/index', 'dd_play=1',
            mode => 'render', instruction => template_for('skill725/index') );
        ok( $r->[0] == 409 && visible( $r->[2] ) =~ $UNEDITABLE
              && visible( $r->[2] ) =~ $STANDING && visible( $r->[2] ) =~ $NOT_SAVED,
            '725 standing FIFO over direct skill Play: uneditable refusal, not skill render' )
          or diag "status=$r->[0] body=" . substr( $r->[2] =~ s/\s+/ /gr, 0, 240 );
        is( -p $direct_fifo ? 1 : 0, 1,
            '725 standing FIFO over direct skill: the FIFO remains intact' );
        is_deeply( tree_of($root), $direct_fifo_tree,
            '725 standing FIFO over direct skill: dashboard tree stays intact' );
        is( slurp_bytes("$skill_dir/index"), $skill_index,
            '725 standing FIFO over direct skill: skill source stays unchanged' );
        unlink $direct_fifo;
    }

    # The corrupt direct EDIT road too (Elif attack): GET today
    # is 200 with the instruction form and the blank template, so
    # a POST-only guard greens the Save cell and leaves a
    # saveable blank standing. AC3 binds this road the same.
    $before = tree_of($root);
    pin_truthful_edit( '725 corrupt skill direct edit',
        request( path => '/app/skill725/bad725/edit' ) );
    is_deeply( tree_of($root), $before,
        '725 corrupt skill direct edit: the GET stored nothing, no shadow' );
    is( slurp_bytes("$skill_dir/bad725"), $skill_bad,
        '725 corrupt skill direct edit: the skill bytes whole after the GET' );

    # Corrupt direct: 200 with a shadow on master, not the 400
    # control the ticket named. Same class, same refusal.
    $before = tree_of($root);
    $r = post_instruction( '/app/skill725/bad725/edit', undef,
        mode => 'edit', instruction => template_for('skill725/bad725') );
    ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && visible( $r->[2] ) =~ $NOT_SAVED,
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

    # The recovery link is an explicit blank-editor route. A saved
    # index page must keep the ordinary root redirect, but must not
    # catch this link and replace its promise with existing content.
    write_bytes( "$root/index", template_for( 'index', '<p>INDEX725</p>' ) );
    write_bytes( "$root/link-target725", "https://example.com/link-target725\n" );
    my $uneditable = request( path => '/app/link-target725/edit' );
    my ($start_href) = $uneditable->[2] =~ /<a href="([^"]+)">Start a new page<\/a>/;
    is( $start_href, '/?new_page=1',
        '725 recovery link names the explicit blank-editor route' );
    my $new_page = request( path => '/', query => 'new_page=1' );
    is( $new_page->[0], 200, '725 recovery route opens a blank editor with index present' );
    like( visible( $new_page->[2] ), qr/Start a new page - here is what you actually have/,
        '725 recovery route serves the blank-editor introduction, not the index page' );
    my $ordinary_root = request( path => '/' );
    is( $ordinary_root->[0], 302, '725 ordinary root still redirects when index exists' );
    is( $ordinary_root->[3]{Location}, '/app/index',
        '725 ordinary root keeps the saved-index redirect' );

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

# Hostile round (Faye, 20 Dec 2026): standing is not -f. A FIFO
# and a socket leaf were each replaced whole by the atomic rename,
# 200, and the FIFO opened as a saveable blank - _existing_page_file
# answers regular files only, so the disk judgement never saw them.
# The class is any non-regular leaf, directory excepted (Ryan, 698:
# no page stands; its write already refuses 400 whole).
{
  SKIP: {
    skip 'FIFO and socket staging on Windows is not judged here; not a pass', 6 if $is_windows;
    require POSIX;
    POSIX::mkfifo( "$root/fifo725", 0600 ) or die "mkfifo: $!";
    ok( -p "$root/fifo725", '725 FIFO premise: a FIFO stands at the address' );
    pin_truthful_edit( '725 FIFO edit', request( path => '/app/fifo725/edit' ) );
    my $r = post_instruction( '/app/fifo725/edit', undef, mode => 'edit',
        instruction => template_for('fifo725') );
    ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && visible( $r->[2] ) =~ $STANDING
          && visible( $r->[2] ) =~ $NOT_SAVED && -p "$root/fifo725",
        '725 FIFO save: refused 4xx in words, the FIFO still stands, never renamed over' )
      or diag "status=$r->[0] fifo=" . ( -p "$root/fifo725" ? 1 : 0 );
    require IO::Socket::UNIX;
    my $sock = IO::Socket::UNIX->new( Type => IO::Socket::UNIX::SOCK_STREAM(),
        Local => "$root/sock725", Listen => 1 );
    skip 'socket leaf could not be staged here; not a pass', 2 if !$sock;
    ok( -S "$root/sock725", '725 socket premise: a socket stands at the address' );
    $r = post_instruction( '/app/sock725/edit', undef, mode => 'edit',
        instruction => template_for('sock725') );
    ok( $r->[0] =~ /\A4[0-9][0-9]\z/ && visible( $r->[2] ) =~ $STANDING
          && visible( $r->[2] ) =~ $NOT_SAVED && -S "$root/sock725",
        '725 socket save: refused 4xx in words, the socket still stands' )
      or diag "status=$r->[0] socket=" . ( -S "$root/sock725" ? 1 : 0 );
  }
}

# An invalid highest-priority write target keeps PageStore's 400
# even when a lower layer contains an uneditable raw entry. The
# fallback entry remains byte-identical in both directory and
# dangling-symlink cases.
{
    my $project_runtime = File::Spec->catdir( $home, 'project-layer725' );
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = join "\n",
      $paths->home_runtime_root, $project_runtime;
    my $write_root = File::Spec->catdir( $project_runtime, 'dashboards' );
    make_path($write_root);
    for my $case (
        [ directory => 'layer-directory725', 'layer-directory-target725' ],
        [ dangling  => 'layer-dangling725',  'layer-dangling-target725' ],
      ) {
        my ( $kind, $id, $fallback_id ) = @$case;
        my $fallback = "https://example.com/$fallback_id\n";
        write_bytes( "$root/$id", $fallback );
        if ( $kind eq 'directory' ) {
            make_path( "$write_root/$id" );
        }
        else {
            symlink "$home/missing-layer-target725", "$write_root/$id"
              or die "symlink $write_root/$id: $!";
            my $minimal_store = bless { write_target => "$write_root/$id" },
              'Local::Issue725::PageStoreWithoutCandidates';
            {
                local $app->{pages} = $minimal_store;
                is( $app->_invalid_write_target($id), 1,
                    '725 invalid symlink is found from page_file when candidates are unavailable' );
            }
        }
        is( $app->_invalid_write_target($id), 1,
            "725 layered $kind write target is recognised as invalid" );
        my $edit = request( path => "/app/$id/edit" );
        ok( $edit->[0] == 409 && visible( $edit->[2] ) =~ $UNEDITABLE
              && visible( $edit->[2] ) =~ $STANDING && !blank_template( $edit->[2] ),
            "725 layered $kind target still tells the truth about the fallback entry" );
        my $r = post_instruction( "/app/$id/edit", undef, mode => 'edit',
            instruction => template_for($id) );
        if ( $kind eq 'dangling' && $r->[0] != 400 ) {
            my @candidates = $store->_page_file_candidates($id);
            my @candidate_details = map {
                my @stat = lstat $_->{file};
                $_->{file} . ': exists=' . ( @stat ? 1 : 0 )
                  . ', mode=' . ( @stat ? sprintf( '%o', $stat[2] ) : 'none' )
                  . ', symlink=' . ( -l $_->{file} ? 1 : 0 )
            } @candidates;
            diag '725 layered dangling diagnostics: invalid_write_target='
              . $app->_invalid_write_target($id) . '; candidates='
              . join( ' | ', @candidate_details );
        }
        is( $r->[0], 400,
            "725 layered $kind write target keeps PageStore's exact 400" );
        is( slurp_bytes("$root/$id"), $fallback,
            "725 layered $kind refusal leaves the fallback entry byte-identical" );
        is( $kind eq 'directory' ? ( -d "$write_root/$id" ? 1 : 0 ) : ( -l "$write_root/$id" ? 1 : 0 ), 1,
            "725 layered $kind write target remains intact" );
    }

    # A regular-file ancestor in the deepest write layer keeps
    # PageStore's existing Invalid page path 400, even when a
    # lower layer has an uneditable descendant at that address.
    my $ancestor_id = 'team725/raw';
    write_bytes( "$root/$ancestor_id", "https://example.com/team-raw725\n" );
    write_bytes( "$write_root/team725", "not-a-directory725\n" );
    my $ancestor_response = post_instruction( "/app/$ancestor_id/edit", undef,
        mode => 'edit', instruction => template_for($ancestor_id) );
    is( $ancestor_response->[0], 400,
        '725 layered regular-file ancestor keeps PageStore exact 400' );
    is( slurp_bytes("$root/$ancestor_id"), "https://example.com/team-raw725\n",
        '725 layered regular-file ancestor leaves lower raw entry unchanged' );
    is( slurp_bytes("$write_root/team725"), "not-a-directory725\n",
        '725 layered regular-file ancestor remains intact' );
}

{
    my $id = 'symlink-only725';
    my $link = "$root/$id";
    SKIP: {
        skip 'symlink creation is unavailable here; not a pass', 1
          if !symlink "$home/missing-symlink-only725", $link;
        is( $app->_uneditable_destination_words($id), undef,
            '725 symlink leaf is passed over even when Windows lstat bits are non-POSIX' );
        unlink $link;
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
byte-identical, no copy in the home outside a symlinked parent, a truthful edit
road with no saveable blank, meta names by name, skill alias
and direct valid and corrupt, explicit blank-editor recovery,
layered invalid write targets, non-regular Windows symlink mode
handling, and the page_file compatibility fallback for stores
without candidate lookup, plus the working controls. It also
keeps the ordinary saved-index root redirect intact after the
recovery link is followed with an index page present. A skill
dispatcher error must propagate rather than make an existing
skill page appear missing and saveable.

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
