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
# one absent, CI names on the operator page alone and no
# test-seam, internal-address or credential name anywhere, honest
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

# List-form pipe, never a shell string: a checkout path holding
# a literal dollar sign is a valid path, and a shell would expand
# it into a different one and skip this whole file.
sub _git_text {
    my ( $dir, @args ) = @_;
    open my $fh, '-|', 'git', '-C', $dir, @args or return ( -1, '' );
    my $text = do { local $/; <$fh> };
    close $fh;
    return ( $?, defined $text ? $text : '' );
}

my ( $head_status, $head ) = _git_text( $repo, 'rev-parse', 'HEAD' );
chomp $head;
plan skip_all => 'git cannot read HEAD'
  if $head_status != 0 || $head !~ /\A[0-9a-f]{40}\z/;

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
        skip 'git cannot stage a fake checkout', 59 if !$git_ok;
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

        # The output guard, staged on the same fake checkout. The
        # clean step unlinks every top-level .md in --out, so the
        # directory itself is judged before anything is generated:
        # the source tree and anything inside it is refused however
        # the path is spelled, and a standing directory is cleaned
        # only where it is empty, a wiki clone, or marked as sync
        # output by an earlier run. An allowed directory here is
        # proved by the run reaching the unplaced guide instead,
        # with its stale page still standing, because a failed run
        # cleans nothing.
        my $marker_name = '.sync-wiki-output';
        my $marker_text = "Developer Dashboard wiki sync output.\n"
          . "Generated by script/sync-wiki; top-level Markdown here "
          . "is replaced on each run.\n";
        my $write = sub {
            my ( $path, $text ) = @_;
            open my $fh, '>', $path or die "write $path: $!";
            print {$fh} $text;
            close $fh;
        };
        my $guard_run = sub {
            my ($dir) = @_;
            return _run(
                '--src', $fake, '--out', $dir,
                '--allow-dirty', '--allow-unpublished',
            );
        };
        my $stage = sub {
            my $dir = tempdir( CLEANUP => 1 );
            $write->( File::Spec->catfile( $dir, $_->[0] ), $_->[1] )
              for @_;
            return $dir;
        };
        my $clone = sub {
            my ($origin) = @_;
            my $dir = $stage->( [ 'Stale-Page.md', "old\n" ] );
            system( 'git', '-C', $dir, 'init', '-q' ) == 0
              && system( 'git', '-C', $dir, 'remote', 'add', 'origin',
                $origin ) == 0
              or die "cannot stage a clone in $dir";
            return $dir;
        };

        my $precious = $stage->( [ 'Precious.md', "mine\n" ] );
        my $plain_file =
          File::Spec->catfile( tempdir( CLEANUP => 1 ), 'not-a-dir' );
        $write->( $plain_file, "x\n" );
        my ( undef, $fake_parent, $fake_leaf ) = File::Spec->splitpath($fake);
        my @refused = (
            [ $fake, qr/is the source tree or inside it/,
                'the source tree itself' ],
            [ File::Spec->catdir( $fake, 'docs', 'wiki-out' ),
                qr/is the source tree or inside it/,
                'a new directory inside the source tree' ],
            [ File::Spec->catdir( $fake, '..', $fake_leaf, 'docs' ),
                qr/is the source tree or inside it/,
                'a dot-dot path back inside the source tree' ],
            [ $plain_file, qr/exists and is not a directory/,
                'an output path that is a file' ],
            [ $precious, qr/carries Markdown \(Precious\.md\)/,
                'an unmarked directory carrying Markdown, by name' ],
            [ $stage->( [ 'keep.txt', "keep\n" ] ),
                qr/is not empty and is neither/,
                'an unmarked directory that is not empty' ],
            [   $stage->(
                    [ $marker_name, "someone else\n" ],
                    [ 'Precious.md', "mine\n" ],
                ),
                qr/marker .* does not carry/,
                'a marker file this script did not write' ],
            [   $clone->(
                    'git@github.com:manif3station/developer-dashboard.git'),
                qr/carries Markdown \(Stale-Page\.md\)/,
                'a clone of the repository, not the wiki' ],

            # The basename alone admits anybody: another owner, or
            # another host, with a repository of the same name would
            # pass a suffix check and have its Markdown deleted. The
            # origin must name this host, this owner and this wiki.
            [   $clone->(
                    'git@github.com:someone-else/developer-dashboard.wiki.git'),
                qr/carries Markdown \(Stale-Page\.md\)/,
                "another owner's wiki of the same name" ],
            [   $clone->(
'https://gitlab.example/manif3station/developer-dashboard.wiki.git'
                ),
                qr/carries Markdown \(Stale-Page\.md\)/,
                'the same path on another host' ],
            [   $clone->(
'https://github.com.example/manif3station/developer-dashboard.wiki.git'
                ),
                qr/carries Markdown \(Stale-Page\.md\)/,
                'a lookalike host carrying the real one as a prefix' ],

            # A URL delimiter is not a username character: in
            # https://example.invalid?@github.com/... the query
            # starts at the ?, so the host a fetch would reach is
            # example.invalid however the tail reads. The same
            # for a fragment.
            [   $clone->(
'https://example.invalid?@github.com/manif3station/developer-dashboard.wiki.git'
                ),
                qr/carries Markdown \(Stale-Page\.md\)/,
                'a query delimiter smuggling the real host past userinfo' ],
            [   $clone->(
'https://example.invalid#@github.com/manif3station/developer-dashboard.wiki.git'
                ),
                qr/carries Markdown \(Stale-Page\.md\)/,
                'a fragment delimiter smuggling the real host past userinfo' ],
        );
        for my $case (@refused) {
            my ( $dir, $pattern, $what ) = @{$case};
            my ( $s, $o ) = $guard_run->($dir);
            isnt( $s, 0, "the output guard refuses $what" );
            like( $o, $pattern, "and the die names why: $what" );
        }
        is( _slurp( File::Spec->catfile( $precious, 'Precious.md' ) ),
            "mine\n", 'a refused directory loses nothing' );

        # An origin can carry a token in its userinfo, and a die
        # message lands in terminals and logs: the wiki guard
        # refuses this clone without echoing the token back.
        my $wiki_secret = 'SECRET-WIKI-TOKEN-517';
        my ( $ws, $wo ) = $guard_run->(
            $clone->( "https://user:$wiki_secret\@gitlab.example/"
                  . 'manif3station/developer-dashboard.wiki.git' ) );
        isnt( $ws, 0, 'a wiki guard origin carrying a token is refused' );
        like( $wo, qr/carries Markdown \(Stale-Page\.md\)/,
            'and the die still names why' );
        unlike( $wo, qr/\Q$wiki_secret\E/,
            'and never echoes the token in the origin userinfo' );

      SKIP: {
            my $link = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'link' );
            skip 'symlinks are not available here', 2
              if !eval { symlink $fake, $link };
            my ( $s, $o ) = $guard_run->( File::Spec->catdir( $link, 'docs' ) );
            isnt( $s, 0, 'the output guard refuses a symlink into the source' );
            like( $o, qr/is the source tree or inside it/,
                'and judges the resolved path, not the spelling' );
        }

        my $abandoned = tempdir( CLEANUP => 1 );
        make_path( File::Spec->catdir( $abandoned, '.sync-wiki-staging-AbC123', 'new' ) );
        $write->( File::Spec->catfile( $abandoned, '.sync-wiki-staging-AbC123', 'new', 'Home.md' ), "half\n" );
        my $ssh_clone =
          $clone->('git@github.com:manif3station/developer-dashboard.wiki.git');
        my @allowed = (
            [ tempdir( CLEANUP => 1 ), 'an empty directory' ],
            [ File::Spec->catdir( tempdir( CLEANUP => 1 ), 'new', 'pages' ),
                'a directory that does not exist yet' ],
            [   $stage->(
                    [ $marker_name, $marker_text ],
                    [ 'Stale-Page.md', "old\n" ],
                ),
                'marked sync output' ],
            [   $stage->(
                    [ $marker_name, $marker_text =~ s/\n/\r\n/gr ],
                    [ 'Stale-Page.md', "old\n" ],
                ),
                'marked sync output whose marker acquired CRLF' ],
            [ $abandoned, 'a first run abandoned in staging, no marker yet' ],
            [ $ssh_clone, 'a wiki clone by its ssh origin' ],
            [   $clone->(
'https://github.com/manif3station/developer-dashboard.wiki.git'
                ),
                'a wiki clone by its https origin' ],
            [   $clone->(
'ssh://git@github.com/manif3station/developer-dashboard.wiki.git'
                ),
                'a wiki clone by its ssh url origin' ],
            [   $clone->(
'https://user@github.com/manif3station/developer-dashboard.wiki.git'
                ),
                'a wiki clone whose https origin carries an ordinary user' ],
        );
        for my $case (@allowed) {
            my ( $dir, $what ) = @{$case};
            my ( $s, $o ) = $guard_run->($dir);
            isnt( $s, 0, "the fake run still fails past the guard: $what" );
            like( $o, qr/Guide\/BrandNew\.pod has no section/,
                "the guard lets $what through to the real checks" );
        }
        ok( -f File::Spec->catfile( $ssh_clone, 'Stale-Page.md' ),
            'a failed run cleans nothing out of an allowed directory' );

      SKIP: {
            skip 'backslashes are separators here', 2 if $^O eq 'MSWin32';

            # Native path rules: on Unix a backslash is a filename
            # character, so this leaf stands inside the source tree
            # however a separator reading of it would climb out. The
            # guard must judge the path the writes would use.
            my ( $s, $o ) =
              $guard_run->( File::Spec->catfile( $fake, 'a\..\..\out' ) );
            isnt( $s, 0, 'a backslash leaf inside the source is refused' );
            like( $o, qr/is the source tree or inside it/,
                'and judged by native rules, not as separators' );
        }

      SKIP: {
            skip 'a signal probe needs a Unix shell', 2 if $^O eq 'MSWin32';
            my ($real_git) = grep { -x $_ }
              map { File::Spec->catfile( $_, 'git' ) }
              File::Spec->path;
            skip 'git is not on the path', 2 if !$real_git;

            # A git killed by a signal has no exit status, so a
            # helper returning the exit byte alone reads it as
            # success: this dirty tree would render under a footer
            # naming HEAD. The killed call must die by name.
            my $bin = tempdir( CLEANUP => 1 );
            my $shim = File::Spec->catfile( $bin, 'git' );
            $write->( $shim,
                    "#!/bin/sh\n"
                  . "for arg in \"\$@\"; do\n"
                  . "  [ \"\$arg\" = status ] && kill -9 \$\$\n"
                  . "done\n"
                  . "exec '$real_git' \"\$@\"\n" );
            chmod 0755, $shim or die "chmod $shim: $!";
            local $ENV{PATH} = $bin . ':' . $ENV{PATH};
            my ( $s, $o ) = _run(
                '--src', $fake, '--out', tempdir( CLEANUP => 1 ),
                '--allow-unpublished',
            );
            isnt( $s, 0, 'a signal-killed git status does not pass' );
            like( $o, qr/killed by signal/,
                'and the die names the signal, not a clean tree' );
        }
    }
}


# An old checkout must not roll the wiki backwards. A
# publishing run fetches origin and dies when HEAD is behind
# origin/master, however clean and published HEAD itself is.
{
    my $root = tempdir( CLEANUP => 1 );
    my $bare = File::Spec->catdir( $root, 'origin.git' );
    my $old  = File::Spec->catdir( $root, 'old' );
    my $new  = File::Spec->catdir( $root, 'new' );
    my $git = sub {
        my ( $dir, @args ) = @_;
        return system( 'git', '-C', $dir, '-c', 'user.email=t@example.invalid',
            '-c', 'user.name=t', @args ) == 0;
    };
    my $ok = system( 'git', 'init', '-q', '--bare', '-b', 'master', $bare ) == 0
      && system( 'git', 'clone', '-q', $bare, $old ) == 0;
    if ($ok) {
        make_path( File::Spec->catdir( $old, 'lib', 'Developer' ) );
        open my $fh, '>',
          File::Spec->catfile( $old, 'lib', 'Developer', 'Dashboard.pm' )
          or die $!;
        print {$fh} "=pod\n\n=head1 X\n\n=cut\n";
        close $fh;
        $ok = $git->( $old, 'add', '-A' )
          && $git->( $old, 'commit', '-q', '-m', 'one' )
          && $git->( $old, 'push', '-q', 'origin', 'master' )
          && system( 'git', 'clone', '-q', $bare, $new ) == 0
          && $git->( $new, 'commit', '-q', '--allow-empty', '-m', 'two' )
          && $git->( $new, 'push', '-q', 'origin', 'master' );
    }
  SKIP: {
        skip 'git cannot stage a behind checkout', 20 if !$ok;

        # A fetch refspec that does not cover master leaves the
        # tracking ref stale under a plain fetch, and HEAD equals
        # that stale ref: the check must fetch master itself, by an
        # explicit refspec, or it certifies the old commit.
        $git->( $old, 'config', 'remote.origin.fetch',
            '+refs/heads/other:refs/remotes/origin/other' )
          or die 'cannot narrow the fetch refspec';
        # A local branch named origin/master shadows the short
        # name in ref lookup, so the check must name
        # refs/remotes/origin/master itself.
        $git->( $old, 'branch', 'origin/master', 'HEAD' )
          or die 'cannot stage the shadowing branch';
        # A fork's master is not publication: the pages name the
        # canonical repository, so a network origin that is not
        # that repository dies before any fetch can certify it.
        $git->( $old, 'remote', 'set-url', 'origin',
            'git@github.com:someone-else/developer-dashboard.git' )
          or die 'cannot stage the fork origin';
        my ( $s, $o ) = _run( '--src', $old, '--out', tempdir( CLEANUP => 1 ) );
        isnt( $s, 0, 'a publishing run from a fork origin dies' );
        like( $o, qr/not the canonical repository/,
            'and names the canonical repository it publishes for' );
        # The canonical check shares the wiki guard's origin
        # reading, delimiters included: a query or fragment
        # before the @ makes example.invalid the host a fetch
        # would reach, so it dies before any fetch is tried.
        for my $delimiter ( '?', '#' ) {
            $git->( $old, 'remote', 'set-url', 'origin',
                    "https://example.invalid$delimiter"
                  . '@github.com/manif3station/developer-dashboard.git' )
              or die 'cannot stage the delimiter origin';
            ( $s, $o ) =
              _run( '--src', $old, '--out', tempdir( CLEANUP => 1 ) );
            isnt( $s, 0,
                "a publishing run from a $delimiter userinfo origin dies" );
            like( $o, qr/not the canonical repository/,
                "and the $delimiter origin is refused, never fetched" );
        }
        # A rejected origin can carry a token, in userinfo or a
        # query, and --canonical-origin can too. The die names
        # scheme, host and path, which is enough to act on, and
        # redacts the rest rather than logging the credential.
        my $secret       = 'SECRET-ORIGIN-TOKEN-517';
        my $query_secret = 'SECRET-QUERY-TOKEN-517';
        $git->( $old, 'remote', 'set-url', 'origin',
                "https://user:$secret\@gitlab.example/owner/repo.git"
              . "?access_token=$query_secret" )
          or die 'cannot stage the token origin';
        ( $s, $o ) = _run( '--src', $old, '--out', tempdir( CLEANUP => 1 ) );
        isnt( $s, 0, 'a publishing run from a token origin dies' );
        unlike( $o, qr/\Q$secret\E/,
            'and the die never echoes the userinfo token' );
        unlike( $o, qr/\Q$query_secret\E/,
            'nor a token riding in the query' );
        like( $o, qr{https://\*\*\*\@gitlab\.example/owner/repo\.git},
            'and names the redacted scheme, host and path' );
        my $mirror_secret = 'SECRET-MIRROR-TOKEN-517';
        ( $s, $o ) = _run( '--src', $old, '--out', tempdir( CLEANUP => 1 ),
            '--canonical-origin',
            "https://$mirror_secret\@mirror.example/owner/repo.git" );
        isnt( $s, 0, 'an origin that is not the named mirror dies' );
        unlike( $o, qr/\Q$mirror_secret\E/,
            'and the die never echoes the mirror token either' );
        like( $o, qr{https://\*\*\*\@mirror\.example/owner/repo\.git},
            'and names the redacted mirror' );
        my $ssh_secret = 'SECRET-SSH-USER-517';
        $git->( $old, 'remote', 'set-url', 'origin',
            "$ssh_secret\@github.com:someone-else/developer-dashboard.git" )
          or die 'cannot stage the ssh user origin';
        ( $s, $o ) = _run( '--src', $old, '--out', tempdir( CLEANUP => 1 ) );
        isnt( $s, 0, 'a publishing run from an ssh fork origin dies' );
        unlike( $o, qr/\Q$ssh_secret\E/,
            'and the die never echoes the ssh user' );
        like( $o, qr{\*\*\*\@github\.com:someone-else/developer-dashboard\.git},
            'and names the redacted host and path' );
        $git->( $old, 'remote', 'set-url', 'origin', $bare )
          or die 'cannot restore the staged origin';
        ( $s, $o ) = _run( '--src', $old, '--out', tempdir( CLEANUP => 1 ),
            '--canonical-origin', $bare );
        isnt( $s, 0, 'a publishing run behind origin/master dies' );
        like( $o, qr/behind origin\/master/,
            'even where the configured refspec never fetches master' );

        # And a remote master deleted or renamed away is not a
        # stale ref to keep trusting: publication cannot be checked.
        $git->( $bare, 'branch', 'other', 'master' )
          && $git->( $bare, 'symbolic-ref', 'HEAD', 'refs/heads/other' )
          && $git->( $bare, 'branch', '-D', 'master' )
          or die 'cannot delete the remote master';
        ( $s, $o ) = _run( '--src', $old, '--out', tempdir( CLEANUP => 1 ),
            '--canonical-origin', $bare );
        isnt( $s, 0, 'a deleted remote master dies' );
        like( $o, qr/cannot fetch origin|no origin\/master/,
            'and the stale tracking ref certifies nothing' );
    }
}

# The real sync, into an output seeded the way a wiki clone
# stands: a stale page from an earlier shape, a file that is
# not a page, and the clone's own .git.
my $out = tempdir( CLEANUP => 1 );
make_path( File::Spec->catdir( $out, '.git' ) );
make_path( File::Spec->catdir( $out, 'Archive.md' ) );
{
    open my $afh, '>', File::Spec->catfile( $out, 'Archive.md', 'notes.txt' ) or die $!;
    print {$afh} "kept\n";
    close $afh;
}
for my $seed (
    [   '.sync-wiki-output',
        "Developer Dashboard wiki sync output.\n"
          . "Generated by script/sync-wiki; top-level Markdown here "
          . "is replaced on each run.\n"
    ],
    [ 'Stale-Page.md', "old\n" ],
    [ 'keep.txt',      "keep\n" ],
  )
{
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
my %page = map { s/\.md\z//r => 1 }
  grep { /\.md\z/ && -f File::Spec->catfile( $out, $_ ) } readdir $dh;
closedir $dh;
my %body = map { $_ => _slurp( File::Spec->catfile( $out, "$_.md" ) ) }
  keys %page;

ok( !$page{'Stale-Page'}, 'the stale page is cleaned out of the output' );
ok( -f File::Spec->catfile( $out, 'keep.txt' ),
    'a file that is not a page is kept' );
ok( -d File::Spec->catdir( $out, '.git' ), "the clone's .git is kept" );
is( eval { _slurp( File::Spec->catfile( $out, 'Archive.md', 'notes.txt' ) ) } // '<missing>',
    "kept\n", 'a directory ending .md is not a page and survives whole' );

# A first run into a directory that does not exist yet marks it,
# so the next run knows the Markdown there is sync output.
{
    my $fresh = File::Spec->catdir( tempdir( CLEANUP => 1 ), 'pages' );

    # A first run killed in staging leaves only its staging
    # directory and no marker; the retry must recognise its own
    # abandoned staging rather than refuse the directory forever.
    make_path( File::Spec->catdir( $fresh, '.sync-wiki-staging-AbC123', 'new' ) );
    open my $jfh, '>', File::Spec->catfile( $fresh, '.sync-wiki-staging-AbC123', 'new', 'Home.md' ) or die $!;
    print {$jfh} "half\n";
    close $jfh;
    my ( $s, $o ) = _run(
        '--src', $repo, '--out', $fresh,
        '--allow-dirty', '--allow-unpublished',
    );
    is( $s, 0, 'the sync runs into a new directory' ) or diag $o;
    like(
        ( eval { _slurp( File::Spec->catfile( $fresh, '.sync-wiki-output' ) ) } // '' ),
        qr/\ADeveloper Dashboard wiki sync output\./,
        'and the first run writes the sync output marker'
    );
    ok( -f File::Spec->catfile( $fresh, 'Home.md' ),
        'with the pages beside it' );
    ok( !-e File::Spec->catdir( $fresh, '.sync-wiki-staging-AbC123' ),
        'and the abandoned staging is cleared, not left to pollute' );
}

# A generated filename standing as a directory dies before any
# standing page moves: directories are never pages to replace.
{
    my $dir = tempdir( CLEANUP => 1 );
    make_path( File::Spec->catdir( $dir, 'Home.md' ) );
    for my $seed (
        [ '.sync-wiki-output',
            "Developer Dashboard wiki sync output.\n"
              . "Generated by script/sync-wiki; top-level Markdown here "
              . "is replaced on each run.\n" ],
        [ 'Stale-Page.md', "previous stale\n" ],
      )
    {
        open my $fh, '>', File::Spec->catfile( $dir, $seed->[0] ) or die $!;
        print {$fh} $seed->[1];
        close $fh;
    }
    my ( $s, $o ) = _run( '--src', $repo, '--out', $dir,
        '--allow-dirty', '--allow-unpublished' );
    isnt( $s, 0, 'a generated page name standing as a directory dies' );
    like( $o, qr/Home\.md.*directory/s, 'and the die names the directory' );
    is( eval { _slurp( File::Spec->catfile( $dir, 'Stale-Page.md' ) ) } // '<missing>',
        "previous stale\n", 'with every standing page unmoved' );
}

# Two syncs into one output serialise on an exclusive lock beside
# the output (never inside a wiki clone), so their installs and
# rollbacks cannot mix pages. Holding the lock here must hold the
# whole run; releasing it lets the same run finish.
SKIP: {
    skip 'a lock probe needs a Unix child process', 3 if $^O eq 'MSWin32';
    require Cwd;
    require Fcntl;
    require POSIX;
    my $dir = Cwd::abs_path( tempdir( CLEANUP => 1 ) );
    open my $lock_fh, '>>', "$dir.sync-wiki.lock" or die $!;
    flock $lock_fh, Fcntl::LOCK_EX() or die $!;
    my $pid = open my $child_fh, '-|', $^X, $script, '--src', $repo,
      '--out', $dir, '--allow-dirty', '--allow-unpublished';
    die "spawn: $!" if !$pid;
    sleep 7;
    my $waited = waitpid( $pid, POSIX::WNOHANG() );
    is( $waited, 0, 'a sync waits while another holds the output lock' );
    close $lock_fh;
    my $child_out = do { local $/; <$child_fh> };
    close $child_fh;
    is( $?, 0, 'and the same run completes once the lock is released' );
    ok( -f File::Spec->catfile( $dir, 'Home.md' ), 'with its pages installed whole' );
}

# Replacement files are staged and closed before a standing
# page is touched. A file size limit kills the run part way
# through writing a page; the previous set must stand whole,
# where cleaning first left the output incomplete.
SKIP: {
    skip 'a file size limit probe needs a Unix shell', 3
      if $^O eq 'MSWin32' || !-x '/bin/sh';
    my $standing = tempdir( CLEANUP => 1 );
    for my $seed (
        [   '.sync-wiki-output',
            "Developer Dashboard wiki sync output.\n"
              . "Generated by script/sync-wiki; top-level Markdown here "
              . "is replaced on each run.\n"
        ],
        [ 'Home.md',       "previous home\n" ],
        [ 'Stale-Page.md', "previous stale\n" ],
      )
    {
        open my $fh, '>', File::Spec->catfile( $standing, $seed->[0] )
          or die $!;
        print {$fh} $seed->[1];
        close $fh;
    }
    my $s;
    my $o = capture_merged {
        $s = system(
            '/bin/sh', '-c', 'ulimit -f 1; exec "$@"', 'sh',
            $^X, $script, '--src', $repo, '--out', $standing,
            '--allow-dirty', '--allow-unpublished',
        );
    };
    isnt( $s, 0, 'a run killed while writing pages fails' ) or diag $o;
    is( eval { _slurp( File::Spec->catfile( $standing, 'Home.md' ) ) } // '<missing>',
        "previous home\n",
        'and the previous page stands whole, not half replaced' );
    is( eval { _slurp( File::Spec->catfile( $standing, 'Stale-Page.md' ) ) } // '<missing>',
        "previous stale\n",
        'with no page cleaned away before its replacement was ready' );
}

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
ok( !$page{Maintainer},
    'the maintainer guide is not generated as a wiki page verbatim' );
like( _slurp($script),
    qr/Maintainer => 'linked and tree-checked on Operator-Reference/,
    'the script names where its material stands, with its reason' );

# Operator reference included, narrowly (17 Dec 2026, reversing
# the same day's CI exclusion for that one page). CI names are
# operator facts, not secrets, so they may stand on
# Operator-Reference and nowhere else: every other page stays
# user and technical documentation, which is what the old pin
# protected. What the pin also protected stays banned on every
# page, the operator page included: test seams and the test-only
# environment names a suite sets, internal carrier-grade and
# tailnet addresses, and credential variable or key material
# names. Narrowing by page, never by dropping a class.
ok( $page{'Operator-Reference'},
    'premise: the operator reference page exists' );
like( $body{'Operator-Reference'} // '', qr/Jenkins/,
    'premise: it carries the operator material it exists for' );
like( $body{'Operator-Reference'} // '',
    qr{lib/Developer/Dashboard/Guide/Maintainer\.pod},
    'and links the maintainer guide it tree-checks' );
my @leaks;
for my $name ( sort keys %body ) {
    if ( $name ne 'Operator-Reference' ) {
        push @leaks, "$name: $1"
          while $body{$name} =~ /(Jenkins|DD_INSTALL_JENKINS\w*)/gi;
    }
    push @leaks, "$name: $1"
      while $body{$name} =~ /(test[ ]seams?|DD_TEST_\w+
        |\b100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d+\.\d+\b
        |[\w-]+\.ts\.net\b|PAUSE_(?:USER|PASS)\b
        |\b(?:GH|GITHUB)_TOKEN\b|BEGIN[ ][A-Z ]*PRIVATE[ ]KEY)/gix;
}
is_deeply( \@leaks, [],
    'CI names stand on the operator page alone, and no test-seam, '
      . 'internal-address or credential name stands anywhere' );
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

# The top-level decoder reads standard input and ignores an
# argument, so the catalogue form a reader copies is the stdin
# form the CLI POD shows, never an argument that does nothing.
like( $cli, qr/`d2 decode < token\.txt`/,
    'd2 decode stands in its standard input form' );
ok( index( $cli, 'd2 decode <token>' ) < 0,
    'and no ignored token argument is exhibited' );

# Pod::Markdown is a develop recommendation, so the missing
# module advice must install recommendations too, or the next
# run fails with the same error.
like( _slurp($script), qr/--with-develop --with-recommends/,
    'the converter advice installs the recommendations it needs' );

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
    my ($verified) = $template =~ /\A<!-- verified-at: ([0-9a-f]{40}) -->/;
    ok( defined $verified,
        "$name template opens with a full commit id in its verified-at line" )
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

# External links survive the repository path rewrite whole.
# The first rewrite let an inner match reset the match
# variable, so every external Markdown link became the
# literal soup "https:" and the link check, running after
# it, saw no link at all.
like( $body{Home} // '',
    qr/\[MIT\]\(https:\/\/github\.com\/manif3station\/developer-dashboard\/blob\/master\/LICENSE\)/,
    'the Home licence link survives whole' );
my @soup;
for my $name ( sort keys %body ) {
    my $prose = $body{$name};
    $prose =~ s/^```[^\n]*\n.*?^```[^\n]*$//gms;
    $prose =~ s/^(?: {4}|\t)[^\n]*$//gm;
    $prose =~ s/`[^`\n]*`//g;
    push @soup, "$name: $1" while $prose =~ /((?:https?|ftp):(?!\/\/)[^\s)]*)/g;
}
is_deeply( \@soup, [], 'no page carries a scheme soup where a link stood' );
ok( ( grep { /\(https:\/\// } values %body ) > 5,
    'premise: external Markdown links stand on the pages' );

# The checked commit is what publishes, and the loud template
# failures die by name, staged on a clone of the real tree so
# the whole sync, checks included, is what judges them. The
# working tree is copied over the clone and committed there
# first: a plain clone holds only committed files, so a run
# before the new sources are committed would see a template in
# the main sync and die reading it here.
{
    my $clone = File::Spec->catdir( tempdir( CLEANUP => 1 ), 'clone' );
    my $ok = system( 'git', 'clone', '-q', '--shared', $repo, $clone ) == 0;
  SKIP: {
        skip 'git cannot clone the tree for template probes', 15 if !$ok;
        my $git = sub {
            return system( 'git', '-C', $clone,
                '-c', 'user.email=t@example.invalid',
                '-c', 'user.name=t', @_ ) == 0;
        };
        my ( undef, $listing ) =
          _git_text( $repo, 'ls-files', '-co', '--exclude-standard', '-z' );
        for my $rel ( grep { length } split /\0/, $listing ) {
            my $from = File::Spec->catfile( $repo, split m{/}, $rel );
            my $to   = File::Spec->catfile( $clone, split m{/}, $rel );
            if ( !-f $from ) {
                unlink $to;
                next;
            }
            my ( undef, $dir ) = File::Spec->splitpath($to);
            make_path($dir);
            require File::Copy;
            File::Copy::copy( $from, $to ) or die "copy $rel: $!";
        }
        my ( undef, $dirty ) = _git_text( $clone, 'status', '--porcelain' );
        if ( $dirty =~ /\S/ ) {
            $git->( 'add', '-A' )
              && $git->( 'commit', '-q', '-m', 'working tree' )
              or die 'cannot commit the working tree into the clone';
        }
        my $template =
          File::Spec->catfile( $clone, 'docs', 'wiki', 'Dictionary.md' );
        my $original = _slurp($template);
        my $write_template = sub {
            open my $fh, '>:encoding(UTF-8)', $template or die $!;
            print {$fh} $_[0];
            close $fh;
        };
        my $commit_template = sub {
            $git->( 'add', 'docs/wiki/Dictionary.md' )
              && $git->( 'commit', '-q', '-m', $_[0] )
              or die "cannot commit $_[0]";
        };

        # A clean run renders an immutable snapshot of the commit
        # it checked, not the live checkout. An ignored template
        # is invisible to the dirty check, so a live read would
        # discover and publish a page the commit never held. A
        # valid reference-style link rides along as the passing
        # case for the link check below.
        $write_template->( $original
              . "\n[More][dictionary-home]\n\n[dictionary-home]: Home\n" );
        $commit_template->('valid reference link');
        my $exclude =
          File::Spec->catfile( $clone, '.git', 'info', 'exclude' );
        open my $efh, '>>', $exclude or die "$exclude: $!";
        print {$efh} "docs/wiki/Ignored-Page.md\n"
          . "docs/images/local-only.png\n";
        close $efh;
        my ( undef, $clone_head ) = _git_text( $clone, 'rev-parse', 'HEAD' );
        chomp $clone_head;
        open my $ifh, '>',
          File::Spec->catfile( $clone, 'docs', 'wiki', 'Ignored-Page.md' )
          or die $!;
        print {$ifh} "<!-- verified-at: $clone_head -->\n\n"
          . "# Ignored Page\n\nNever committed.\n";
        close $ifh;
        # core.autocrlf=true would turn the snapshot templates
        # CRLF and the front matter parser would reject its own
        # commit; the snapshot is checked out with no conversions.
        my $clean_out = tempdir( CLEANUP => 1 );
        my ( $s, $o );
        {
            local $ENV{GIT_CONFIG_COUNT}   = 1;
            local $ENV{GIT_CONFIG_KEY_0}   = 'core.autocrlf';
            local $ENV{GIT_CONFIG_VALUE_0} = 'true';
            ( $s, $o ) =
              _run( '--src', $clone, '--out', $clean_out, '--allow-unpublished' );
        }
        is( $s, 0, 'a clean run with a valid reference link passes' )
          or diag $o;
        ok( !-e File::Spec->catfile( $clean_out, 'Ignored-Page.md' ),
            'and an ignored template the commit never held is not published' );
        like(
            _slurp( File::Spec->catfile( $clean_out, 'Dictionary.md' ) ),
            qr/\[dictionary-home\]: Home/,
            'with the checked commit itself rendered'
        );

        # The same snapshot judges raw links: a local-only ignored
        # picture exists in the checkout and nowhere a reader can
        # fetch it from, so a committed link to it dies.
        open my $pfh, '>',
          File::Spec->catfile( $clone, 'docs', 'images', 'local-only.png' )
          or die $!;
        print {$pfh} "not a picture\n";
        close $pfh;
        $write_template->( _slurp($template)
              . "\n![local](https://raw.githubusercontent.com/"
              . "manif3station/developer-dashboard/master/"
              . "docs/images/local-only.png)\n" );
        $commit_template->('local only picture');
        ( $s, $o ) = _run(
            '--src', $clone, '--out', tempdir( CLEANUP => 1 ),
            '--allow-unpublished',
        );
        isnt( $s, 0, 'a raw link to a local-only file dies on a clean run' );
        like( $o, qr/local-only\.png/,
            'and the die names the file the commit does not hold' );
        $git->( 'reset', '-q', '--hard', 'HEAD~1' )
          or die 'cannot step the clone back';
        $original = _slurp($template);

        $write_template->( $original
              . "\n![missing](https://raw.githubusercontent.com/"
              . "manif3station/developer-dashboard/master/"
              . "docs/images/no-such-picture.png)\n" );
        ( $s, $o ) = _run(
            '--src', $clone, '--out', tempdir( CLEANUP => 1 ),
            '--allow-dirty', '--allow-unpublished',
        );
        isnt( $s, 0, 'a Markdown image of a missing file dies' );
        like( $o, qr/no-such-picture\.png/,
            'and the die names the missing picture' );

        # A reference-style link carries its destination in the
        # definition, where an inline extractor never looks.
        $write_template->( $original
              . "\n[More][guide]\n\n[guide]: Missing-Page\n" );
        ( $s, $o ) = _run(
            '--src', $clone, '--out', tempdir( CLEANUP => 1 ),
            '--allow-dirty', '--allow-unpublished',
        );
        isnt( $s, 0, 'a reference link to a missing page dies' );
        like( $o, qr/Missing-Page/,
            'and the die names the definition target' );

        # A short hexadecimal word can be a tag, and rev-parse
        # would resolve the tag and print its name as the
        # verification hash. Only a full commit id stands.
        $git->( 'tag', '1234567' ) or die 'cannot tag the clone';
        my $short = $original;
        $short =~ s/\A<!-- verified-at: [0-9a-f]+ -->/<!-- verified-at: 1234567 -->/;
        $write_template->($short);
        ( $s, $o ) = _run(
            '--src', $clone, '--out', tempdir( CLEANUP => 1 ),
            '--allow-dirty', '--allow-unpublished',
        );
        isnt( $s, 0, 'a tag standing where a commit id belongs dies' );
        like( $o, qr/full 40 character commit id/,
            'and the die asks for the full commit id' );

        my $dead = $original;
        $dead =~ s/\A<!-- verified-at: [0-9a-f]+ -->/'<!-- verified-at: ' . ( 'deadbeef' x 5 ) . ' -->'/e;
        $write_template->($dead);
        ( $s, $o ) = _run(
            '--src', $clone, '--out', tempdir( CLEANUP => 1 ),
            '--allow-dirty', '--allow-unpublished',
        );
        isnt( $s, 0, 'an invented verified-at hash dies' );
        like( $o, qr/deadbeef.*not a commit/s,
            'and the die names the hash that is not a commit' );

      SKIP: {
            # A committed symlink can point outside the snapshot,
            # at a file the checked commit never held. Clean mode
            # renders regular files only.
            my $outside = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'outside.md' );
            open my $ofh, '>', $outside or die $!;
            print {$ofh} $original;
            close $ofh;
            unlink $template or die $!;
            skip 'symlinks are not available here', 2
              if !eval { symlink $outside, $template };
            $commit_template->('symlink template');
            ( $s, $o ) = _run(
                '--src', $clone, '--out', tempdir( CLEANUP => 1 ),
                '--allow-unpublished',
            );
            isnt( $s, 0, 'a symlink template dies on a clean run' );
            like( $o, qr/Dictionary\.md.*(?:symlink|regular file)/s,
                'and the die names the linked source' );
        }
    }
}

done_testing();

__END__

=head1 NAME

t/1166-wiki-sync.t - pins the wiki sync against silent omission, internal leaks and restamped footers (issue 517)

=head1 PURPOSE

Pin that the wiki sync script discovers its guides and
templates instead of listing them by hand, dies by name on an
unplaced guide or a dirty tree, keeps CI names on the operator
reference page alone and test-seam, internal-address and
credential names off every page, stamps generated pages with their source
and commit while leaving authored pages at the verified-at
hash their template wrote, gives the sidebar no footer at
all, guards its output directory against the source tree and
unmarked Markdown, cleans stale pages only out of an empty,
this-wiki-clone or marked directory, renders a clean run from
a snapshot of the commit it checked rather than the live
checkout, stages replacements before touching a standing
page, refuses a fork origin, fetches master by an explicit
refspec, dies on a
signal-killed git, a short verified-at word, a broken
reference-style link, a symlink source and a page name standing
as a directory, serialises two runs into one output on a lock
beside it, retries a first run abandoned in staging, accepts a
CRLF marker, names refs/remotes/origin/master in full, snapshots
without checkout conversions, and produces a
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

    prove -Ilib t/1166-wiki-sync.t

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
