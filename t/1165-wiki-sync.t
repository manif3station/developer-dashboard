use strict;
use warnings;

# Issue 517 pins: the wiki sync cannot silently omit, leak or
# restamp.
#
# script/sync-wiki regenerates the GitHub Wiki from the
# repository: guide and manual POD, the help catalogue, the
# module POD index and the authored templates in docs/wiki/.
# The first draft of that sync had every failure this file
# names: a hand-listed guide set a new guide would vanish
# from, an internal-names section exhibiting helpers and dead
# command forms, authored pages restamped with the current
# commit as if freshly verified, a sidebar claiming a
# freshness for pages it only links, stale pages surviving in
# the output, and links nobody checked.
#
# So the real script runs here, against the real tree, into a
# temporary directory seeded with a stale page, and the pages
# are judged: every discovered guide present and the excluded
# one absent, no CI or test-seam names anywhere, honest
# footers with the authored verified-at hash frozen exactly as
# its template wrote it, every wiki link and raw master file
# resolving, the stale page gone and the clone's own files
# kept. The loud failures are staged too, on a minimal fake
# checkout: an unplaced guide and a dirty tree die by name
# instead of producing pages.
#
# script/ and docs/ are excluded from the distribution, so a
# tarball run skips cleanly, as does a machine without
# Pod::Markdown (a develop recommendation, never a product
# dependency) or without git.

use Capture::Tiny qw(capture_merged);
use FindBin qw($Bin);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

my $repo   = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $script = File::Spec->catfile( $repo, 'script', 'sync-wiki' );

plan skip_all => 'script/sync-wiki and docs/wiki do not ship in the distribution'
  if !-f $script || !-d File::Spec->catdir( $repo, 'docs', 'wiki' );
plan skip_all => 'Pod::Markdown is not installed (develop recommendation)'
  if !eval { require Pod::Markdown; 1 };
plan skip_all => 'not a git checkout'
  if !-e File::Spec->catfile( $repo, '.git' );

sub _slurp {
    my ($path) = @_;
    open my $fh, '<:encoding(UTF-8)', $path or die "read $path: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    return defined $text ? $text : '';
}

sub _run {
    my (@args) = @_;
    my $status;
    my $output = capture_merged { $status = system( $^X, $script, @args ) };
    return ( $status, $output );
}

my $head = `git -C "$repo" rev-parse HEAD`;
chomp $head;
plan skip_all => 'git cannot read HEAD' if $head !~ /\A[0-9a-f]{40}\z/;

# The loud failures first, on a minimal fake checkout: the
# script judges the tree and the guide directory before it
# converts anything, so a manual stub and one guide are enough
# to stage them.
{
    my $fake = tempdir( CLEANUP => 1 );
    my $guide_dir =
      File::Spec->catdir( $fake, 'lib', 'Developer', 'Dashboard', 'Guide' );
    make_path($guide_dir);
    for my $file (
        File::Spec->catfile( $fake, 'lib', 'Developer', 'Dashboard.pm' ),
        File::Spec->catfile( $guide_dir, 'BrandNew.pod' ),
      )
    {
        open my $fh, '>', $file or die "write $file: $!";
        print {$fh} "=pod\n\n=head1 X\n\n=cut\n";
        close $fh;
    }
    my $git_ok =
         system( 'git', '-C', $fake, 'init', '-q' ) == 0
      && system( 'git', '-C', $fake, '-c', 'user.email=t@example.invalid',
        '-c', 'user.name=t', 'commit', '-q', '--allow-empty', '-m', 'x' ) == 0;
  SKIP: {
        skip 'git cannot stage a fake checkout', 4 if !$git_ok;
        my $out = tempdir( CLEANUP => 1 );

        my ( $status, $output ) = _run( '--src', $fake, '--out', $out );
        isnt( $status, 0, 'a dirty source tree dies by default' );
        like( $output, qr/is dirty/, 'and the die names the dirty tree' );

        ( $status, $output ) = _run(
            '--src', $fake, '--out', $out,
            '--allow-dirty', '--allow-unpublished',
        );
        isnt( $status, 0, 'an unplaced guide dies instead of vanishing' );
        like( $output, qr/Guide\/BrandNew\.pod has no section/,
            'and the die names the guide and what it lacks' );
    }
}

# The real sync, into an output seeded the way a wiki clone
# stands: a stale page from an earlier shape, a file that is
# not a page, and the clone's own .git.
my $out = tempdir( CLEANUP => 1 );
make_path( File::Spec->catdir( $out, '.git' ) );
for my $seed ( [ 'Stale-Page.md', "old\n" ], [ 'keep.txt', "keep\n" ] ) {
    open my $fh, '>', File::Spec->catfile( $out, $seed->[0] ) or die $!;
    print {$fh} $seed->[1];
    close $fh;
}
my ( $status, $output ) = _run(
    '--src', $repo, '--out', $out,
    '--allow-dirty', '--allow-unpublished',
);
is( $status, 0, 'the sync runs clean against the real tree' )
  or diag $output;

opendir my $dh, $out or die "read $out: $!";
my %page = map { s/\.md\z//r => 1 } grep { /\.md\z/ } readdir $dh;
closedir $dh;
my %body = map { $_ => _slurp( File::Spec->catfile( $out, "$_.md" ) ) }
  keys %page;

ok( !$page{'Stale-Page'}, 'the stale page is cleaned out of the output' );
ok( -f File::Spec->catfile( $out, 'keep.txt' ),
    'a file that is not a page is kept' );
ok( -d File::Spec->catdir( $out, '.git' ), "the clone's .git is kept" );

# Guides discovered from the directory, the one exclusion
# named in the script and absent from the pages.
my $guide_dir =
  File::Spec->catdir( $repo, 'lib', 'Developer', 'Dashboard', 'Guide' );
opendir my $gdh, $guide_dir or die "read $guide_dir: $!";
my @guides = sort map { s/\.pod\z//r } grep { /\.pod\z/ } readdir $gdh;
closedir $gdh;
ok( scalar @guides > 10, 'premise: the guide directory is the real one' );
is_deeply(
    [ grep { $_ ne 'Maintainer' && !$page{$_} } @guides ],
    [],
    'every discovered guide but the excluded one has a page'
);
ok( !$page{Maintainer}, 'the maintainer guide has no wiki page' );
like( _slurp($script), qr/Maintainer => 'internal/,
    'the exclusion stands in the script with its reason' );

# User and technical documentation only: no CI names, no test
# seams, and the CLI page exhibits neither internal dispatch
# nor the dead forms a reader would copy.
my @leaks;
for my $name ( sort keys %body ) {
    push @leaks, "$name: $1"
      while $body{$name} =~ /(Jenkins|DD_INSTALL_JENKINS\w*|test seams?)/gi;
}
is_deeply( \@leaks, [], 'no CI or test-seam name stands on any page' );
my $cli = $body{'CLI-Commands'} // '';
ok( length $cli, 'premise: the CLI commands page exists' );
for my $dead ( 'd2 skills update', 'd2 source --files', '## Internal names',
    '_exec' )
{
    ok( index( $cli, $dead ) < 0, "CLI-Commands does not exhibit '$dead'" );
}
like( $cli, qr/\d+ public built-in commands in the help catalogue, plus `d2 help` itself/,
    'the command count is exact about the catalogue and help' );
like( $cli, qr/^### `d2 version`$/m,
    'premise: catalogue commands stand on the page' );

# Honest footers. Generated pages name their source and this
# commit; the sidebar names neither; Security has one source.
for my $name ( grep { $_ ne 'Maintainer' } @guides ) {
    like( $body{$name} // '',
        qr/Generated from \[lib\/Developer\/Dashboard\/Guide\/\Q$name\E\.pod\].*at commit `\Q$head\E`/s,
        "$name footer names its POD and the source commit" );
}
like( $cli, qr/Generated from \[lib\/Developer\/Dashboard\/CLI\/Help\.pm\]/,
    'CLI-Commands footer says it is generated from the help catalogue' );
like( $body{'API-Reference'} // '',
    qr/Generated from the module POD under \[lib\/\].*at commit `\Q$head\E`/s,
    'API-Reference footer names lib and the source commit' );
like( $body{Home} // '', qr/Generated from \[docs\/readme-header\.md\]/,
    'Home footer names the header it is generated from' );
like( $body{Security} // '', qr/Generated from \[SECURITY\.md\]/,
    'Security footer names its one source' );
ok( index( $body{Security} // '', 'SECURITY.pod' ) < 0,
    'the duplicate security policy stands nowhere on the page' );
my $sidebar = $body{_Sidebar} // '';
ok( length $sidebar, 'premise: the sidebar exists' );
unlike( $sidebar, qr/Generated from|verified at|\Q$head\E/,
    'the sidebar carries no footer and no commit stamp' );

# Authored pages: the verified-at hash frozen exactly as the
# template wrote it, the front matter stripped, and no
# restamp with the current commit in the footer.
my $wiki_dir = File::Spec->catdir( $repo, 'docs', 'wiki' );
opendir my $wdh, $wiki_dir or die "read $wiki_dir: $!";
my @templates = sort map { s/\.md\z//r }
  grep { /\.md\z/ && $_ ne 'INVENTORY.md' } readdir $wdh;
closedir $wdh;
ok( scalar @templates > 5, 'premise: the authored templates are real' );
ok( !$page{INVENTORY}, 'the inventory is a record, not a page' );
for my $name (@templates) {
    my $template = _slurp( File::Spec->catfile( $wiki_dir, "$name.md" ) );
    my ($verified) = $template =~ /\A<!-- verified-at: ([0-9a-f]{7,40}) -->/;
    ok( defined $verified, "$name template opens with its verified-at line" )
      or next;
    my $body = $body{$name} // '';
    like( $body,
        qr/Authored in \[docs\/wiki\/\Q$name\E\.md\]\([^)]*\), verified at `\Q$verified\E`\./,
        "$name footer carries the template hash frozen, not restamped" );
    ok( index( $body, '<!-- verified-at:' ) < 0,
        "$name front matter is stripped from the page" );
    my ($footer) = $body =~ /.*\n---\n\n([^\n]+)\n?\z/s;
    ok( !defined $footer || $verified eq $head || index( $footer, $head ) < 0,
        "$name footer does not borrow the current commit" );
}

# Every wiki link resolves to a page and every raw master file
# exists, judged here again rather than trusted from the
# script's own check. Code blocks are examples, not links.
my @broken;
for my $name ( sort keys %body ) {
    my $prose = $body{$name};
    $prose =~ s/^```[^\n]*\n.*?^```[^\n]*$//gms;
    $prose =~ s/^(?: {4}|\t)[^\n]*$//gm;
    $prose =~ s/`[^`\n]*`//g;
    my @targets = (
        $prose =~ /\]\(([^)\s]+)(?:[ \t]+"[^"]*")?\)/g,
        $prose =~ /(?:href|src)="([^"]+)"/g,
    );
    for my $target (@targets) {
        if ( $target =~ m{\Ahttps://raw\.githubusercontent\.com/manif3station/developer-dashboard/(?:refs/heads/)?master/(.+)\z} )
        {
            my $path = $1;
            $path =~ s/[#?].*\z//;
            push @broken, "$name: $target"
              unless -e File::Spec->catfile( $repo, split m{/}, $path );
            next;
        }
        next if $target =~ m{\A(?:https?|mailto):};
        my ($page) = split /#/, $target, 2;
        $page =~ s/\.md\z//;
        next if $page eq '';
        push @broken, "$name: $target" unless $page{$page};
    }
}
is_deeply( \@broken, [], 'every wiki link and raw master file resolves' );

# The map and the sidebar link the whole set, so a placed page
# is never an orphan.
for my $case ( [ 'Home', $body{Home} // '' ], [ '_Sidebar', $sidebar ] ) {
    my ( $where, $text ) = @{$case};
    is_deeply(
        [   grep {
                     $_ ne '_Sidebar'
                  && $_ ne $where
                  && index( $text, "]($_)" ) < 0
            } sort keys %page
        ],
        [],
        "$where links every other page"
    );
}

done_testing();

__END__

=head1 NAME

t/1165-wiki-sync.t - pins the wiki sync against silent omission, internal leaks and restamped footers (issue 517)

=head1 PURPOSE

Pin that the wiki sync script discovers its guides and
templates instead of listing them by hand, dies by name on an
unplaced guide or a dirty tree, publishes user and technical
documentation only, stamps generated pages with their source
and commit while leaving authored pages at the verified-at
hash their template wrote, gives the sidebar no footer at
all, cleans stale pages out of the output, and produces a
set whose links and raw master files all resolve and whose
map and sidebar link every page.

=head1 WHY IT EXISTS

The first wiki sync draft hand-listed its guides, so a new
guide would have vanished without a word; exhibited internal
helpers and dead command forms a reader would copy; restamped
authored pages with the current commit as if the script
running had verified them; printed both security policies;
and checked no link. Each of those is a documentation failure
that looks like success, which is exactly what a pin is for.

=head1 WHEN TO USE

Run it whenever the sync script, a guide, the help catalogue
or a wiki template changes, and in the branch proof for issue
517 and its follow-ups.

=head1 HOW TO USE

    prove -Ilib t/1165-wiki-sync.t

It runs the real script against the real tree into a
temporary directory, with the branch-work flags, and needs no
network. It skips cleanly in a distribution tarball, where
the script and templates do not ship, and where Pod::Markdown
or git is absent.

=head1 WHAT USES IT

The issue 517 branch proof and the standing suite. The
documentation step that regenerates the wiki relies on the
script dying loudly; this file holds that loudness in place.

=head1 EXAMPLES

Adding a guide POD without placing it in the script reds the
discovery cell by name. Editing a template without updating
its verified-at line keeps the old hash in the footer, saying
so. A template linking a page that no longer exists reds the
link cell with the page and target named.

=cut
