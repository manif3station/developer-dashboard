use strict;
use warnings;

# Issue 782: every Perl ancestor walk that climbs with dirname and no
# volume bound climbs out of a UNC share: \\srv\share\a\b reaches the
# share root, then the bare server \\srv, then the current drive root,
# an unrelated volume. Correctness first: a drive-root .git, .env,
# go.mod, pom.xml or venv is silently adopted for a UNC working
# directory or source file. Stall second: statting the bare server on
# a degraded share is a silent redirector probe in the minutes class,
# paid by nearly every command through Config. The C ps1 engine
# already bounds at the share root (ps1_root_len), so Perl and the
# prompt can disagree on the project root.
#
# AC READING (Ryan ruling, 20 Dec 2026, pin attack round): POSIX
# behaviour unchanged WINS over "lexical pins every leg". On POSIX
# //localhost/... is ordinary POSIX, root length 1, exactly as C
# ps1_root_len off _WIN32 (its UNC and drive arms stand under
# #ifdef _WIN32). No unconditional UNC helper, no fictitious share
# bound on Linux or Mac. There is no genuine explicit-Win32-semantics
# seam in the product walks to pin host-independently without forcing
# an artificial API on the implementation, so the Windows UNC walk
# cells are Windows-judged with named skips elsewhere, never passes,
# and the POSIX // walk is pinned unchanged explicitly, sequence and
# all. The Windows x64 proof judges the UNC cells.
#
# How the statted paths are proven: -d and -f cannot be intercepted
# in Perl (CORE::GLOBAL stat never sees file tests, probed), so three
# seams together judge every path a walk can hand a file test, as far
# as Perl honestly allows. (1) Candidate walks (project, toolchain,
# .env) build every candidate with File::Spec catdir/catfile: the
# drive records the exact directory handed to each construction and,
# for the staged world, maps it onto a local tree, so the file tests
# are real and bare-server and drive-root canaries are really adopted
# today. (2) Every dirname input in every walking package is
# recorded, PathIdentity included, the natural shared-helper home: a
# missing bare server that is statted and climbed from is a dirname
# input, and one that answers is in the answer. (3) Every watch cell
# carries a positive in the same call - the nearest existing ancestor
# inside a real share, the nav climb up to and including the share
# root - so dropping the UNC root, or returning early after statting
# the bare server, reds on the missing positive (the attack mutant,
# proven red in the round record). Named residue, plainly: a direct
# -d of the bare server that answers false and is then silently
# dropped, with the positive still produced by another road, is
# invisible to any Perl-level test; no cell here claims to see it.
# The stall itself is not timed.
#
# Extended-length \\?\UNC\ is named unjudged and out, for Ryan's
# ruling, not silent: C ps1_root_len reads ? and UNC as the two UNC
# parts, so its root is \\?\UNC\ and the C walk itself climbs to
# \\?\UNC\localhost; a Perl bound at \\?\UNC\srv\share would
# disagree with C, and no named walk receives that spelling from
# ordinary intake (cwd, config roots and source paths never carry
# it). If it is ever ruled in, C and Perl move together.
#
# Seventh walk (Q round, 20 Dec 2026): _ancestor_runtime_layers is
# stop-dir bounded on the ordinary road - empty unless cwd is under
# home or the now share-bounded project root - but home intake is raw
# (HOME, then USERPROFILE, then HOMEDRIVE+HOMEPATH, PathRegistry
# _resolved_home_from_env; every production constructor passes it or
# ENV HOME through unnormalised), so home can stand at the share root
# (a roaming profile at \\srv\share) or above it (HOME=\\srv, or a
# rooted HOME). Then the stop directory itself lets the climb examine
# the bare server, and from a rooted stop the current drive root too.
# The cells drive a real share with a runtime layer and a .git inside
# it, so the positive must arrive on every road, and record every
# _existing_layer_dirs_for examination with the candidates it actually
# constructed, and every cell carries a recording positive - the
# share root statted exactly once by the climb with home at the share
# root, a statted examination inside the share on either rooted road
# - so a concatenation or direct -d rewrite that constructs nothing
# through the recorded seam reds even when the bare identity premise
# skips. A climb or clamped-stop bound is required, by ruling: a
# bound only inside the examination seam, statting nothing yet
# letting the loop climb lexically through the bare server, reds on
# the recorded dirname inputs and does not pass. dirname itself is
# lexical, no IO, and is never claimed as a stat; the shape is
# required so the loop never leaves the share at all. Home's own
# runtime lookup before the climb is
# home intake, not the walk: at most that one bare examination may
# build candidates, the climb adds none; the climb positives below
# likewise drop that first home examination before counting, so the
# share root is counted once for the climb, not twice with intake.
# If path identity does not
# see the UNC cwd under the bare home on a leg, that shape is
# unreachable there and the cell is a named skip with the identities
# printed, never an assumed spelling.
#
# Eighth walk (hostile read, 20 Dec 2026): EnvLoader
# _plain_directory_layers is the seventh walk's twin - same raw home
# intake, same stop directory, no bound - and its layers feed
# _env_file_candidates in load_runtime_layers (bin/d2), so a bare
# home stats \\srv\.env and a rooted home loads the current drive
# root's .env for a UNC working directory. The answer list itself
# judges it exactly: share root once, bare and drive root never
# layers, dirname clean, ordinary home unchanged.
#
# The drive-root agreement cells never touch the leg's real drive
# root: a subst drive of this file's own stands the .git and .env
# canaries, the process really stands on that drive, and the UNC
# tree is a real admin share. If the share, the subst or the premise
# does not hold, the cells are named skips, never passes.

use Test::More tests => 41;
use Config ();
use Cwd ();
use File::Spec ();
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use File::Basename qw(dirname);
use FindBin qw($Bin);
use IPC::Open3 ();

use Developer::Dashboard::PathRegistry ();
use Developer::Dashboard::PathIdentity ();
use Developer::Dashboard::Platform ();
use Developer::Dashboard::CLI::Ticket ();
use Developer::Dashboard::Web::App ();
use Developer::Dashboard::SkillDispatcher ();
use Developer::Dashboard::EnvLoader ();

my $WIN   = $^O eq 'MSWin32';
my $tmp   = tempdir( CLEANUP => 1 );
my $seq   = 0;
my $SHARE = '//localhost/sh782';
my $START = "$SHARE/a/b";

my $orig_catdir  = File::Spec->can('catdir');
my $orig_catfile = File::Spec->can('catfile');
my @WALK_PACKAGES = qw(
  Developer::Dashboard::PathRegistry
  Developer::Dashboard::PathIdentity
  Developer::Dashboard::Platform
  Developer::Dashboard::CLI::Ticket
  Developer::Dashboard::Web::App
  Developer::Dashboard::SkillDispatcher
  Developer::Dashboard::EnvLoader
);

sub norm { my ($p) = @_; $p = defined $p ? $p : ''; $p =~ s{\\}{/}g; $p =~ s{/\z}{} if length($p) > 1; return $p }

# The .env walk alone resolves its cwd through path identity before
# climbing, so its answers carry the resolved spelling: /private/var
# on Mac where File::Temp staged /var (proof 1553, sole red, product
# correct). Windows is lexical and leg-proven (proof 1553 Windows
# 33 PASS before this fix): Cwd::abs_path does not resolve symlinks
# or junctions on Windows, so a junction-spelled temp would
# false-red here - not handled and unjudged, never claimed. Compare
# those answers as the same existing file, never as one spelling:
# exact strength, since a distinct file above home or outside the
# share canonicalises to itself and still reds. Every other seat
# returns its input spelling (dirname and canonpath only, read in
# project_root_for, the toolchain walks and the watch constructions),
# so those cells keep their exact lexical comparisons.
sub same_file {
    my ( $a, $b ) = @_;
    return 1 if norm($a) eq norm($b);
    my $canon = sub {
        my $resolved = eval { Cwd::abs_path( $_[0] ) };
        return norm( defined $resolved && length $resolved ? $resolved : $_[0] );
    };
    return $canon->($a) eq $canon->($b);
}

# A fresh staged tree: share/, server/, driveroot/ and drive/ are the
# local faces of //localhost/sh782, //localhost, the current drive
# root and C: (root and drive-relative top share one face; every cell
# stages its own tree, so the two never meet).
sub stage {
    my $root = File::Spec->catdir( $tmp, 's' . ++$seq );
    make_path( File::Spec->catdir( $root, $_ ) ) for qw(share/a/b server driveroot drive);
    return $root;
}

sub put {
    my ( $root, $rel, $body ) = @_;
    my $path = File::Spec->catfile( $root, split m{/}, $rel );
    make_path( dirname($path) );
    open my $fh, '>', $path or die "$path: $!";
    print {$fh} defined $body ? $body : "782\n";
    close $fh;
    return $path;
}

sub mkdirs { my ( $root, @rel ) = @_; make_path( File::Spec->catdir( $root, split m{/}, $_ ) ) for @rel }

# Map a logical candidate directory onto the staged tree, or undef
# when the path is not part of the staged world.
sub mapped {
    my ( $stage, $dir ) = @_;
    my $n = norm($dir);
    return $orig_catdir->( 'File::Spec', $stage, 'share', split m{/}, $1 )
      if $n =~ m{\A//localhost/sh782/(.+)\z};
    return $orig_catdir->( 'File::Spec', $stage, 'share' )     if $n eq $SHARE;
    return $orig_catdir->( 'File::Spec', $stage, 'server' )    if $n eq '//localhost';
    return $orig_catdir->( 'File::Spec', $stage, 'driveroot', split m{/}, $1 )
      if $n =~ m{\A/(x782(?:/.+)?)\z};
    return $orig_catdir->( 'File::Spec', $stage, 'driveroot' ) if $n eq '/' || $n eq '';
    return $orig_catdir->( 'File::Spec', $stage, 'drive', split m{/}, $1 )
      if $n =~ m{\A[Cc]:/(.+)\z};
    return $orig_catdir->( 'File::Spec', $stage, 'drive', split m{/}, $1 )
      if $n =~ m{\A[Cc]:(x782(?:/.+)?)\z};
    return $orig_catdir->( 'File::Spec', $stage, 'drive' ) if $n =~ m{\A[Cc]:\.?\z};
    return undef;
}

# Drive one walk with every candidate construction and every dirname
# input recorded. Candidates are all catdir/catfile first arguments,
# staged or not; mapping applies only to the staged world.
sub drive {
    my ( $stage, $code ) = @_;
    my ( @candidates, @dirnames );
    our $candidates782;
    local $candidates782 = \@candidates;
    # catfile builds on catdir inside File::Spec; only the product's
    # own outer construction is a candidate, never that inner call.
    our $inside782 = 0;
    my $wrap = sub {
        my ($orig) = @_;
        return sub {
            my ( $class, @parts ) = @_;
            return $orig->( $class, @parts ) if $inside782;
            local $inside782 = 1;
            if ( @parts && defined $parts[0] && !ref $parts[0] ) {
                push @candidates, norm( $parts[0] );
                if ( defined $stage ) {
                    my $local = mapped( $stage, $parts[0] );
                    return $orig->( $class, $local, @parts[ 1 .. $#parts ] )
                      if defined $local;
                }
            }
            return $orig->( $class, @parts );
        };
    };
    my %saved;
    no strict 'refs';
    no warnings 'redefine';
    for my $pkg (@WALK_PACKAGES) {
        next if !$pkg->can('dirname');
        $saved{$pkg} = \&{ $pkg . '::dirname' };
        my $orig = $saved{$pkg};
        *{ $pkg . '::dirname' } = sub { push @dirnames, norm( $_[0] ); return $orig->(@_) };
    }
    local *File::Spec::catdir  = $wrap->($orig_catdir);
    local *File::Spec::catfile = $wrap->($orig_catfile);
    my @result = eval { $code->() };
    my $err = $@;
    *{ $_ . '::dirname' } = $saved{$_} for keys %saved;
    die $err if $err;
    return ( \@result, \@candidates, \@dirnames );
}

sub forbidden {
    my (@paths) = @_;
    return grep { $_ eq '//localhost' || $_ eq '/' || $_ eq '' } @paths;
}

sub exactly_once { my ( $want, @paths ) = @_; return grep( { $_ eq $want } @paths ) == 1 }

sub paths_obj { return Developer::Dashboard::PathRegistry->new( home => $tmp ) }

package FakePaths782;
sub new { my ( $c, %a ) = @_; return bless \%a, $c }
sub runtime_roots { return @{ $_[0]->{runtime} || [] } }
sub config_roots  { return () }
sub skills_roots  { return () }
sub current_working_directory { return undef }
sub home                 { return undef }
sub current_project_root { return undef }
package FakeWatcher782;
sub new { return bless { configured => undef }, $_[0] }
sub configure { my ( $s, $sig, $paths ) = @_; $s->{configured} = $paths; return 1 }
sub close { return 1 }
package main;

sub app_watch {
    my (@roots) = @_;
    my $app = bless { pages => FakePaths782->new( runtime => \@roots ) },
      'Developer::Dashboard::Web::App';
    return drive( undef, sub { $app->_config_snapshot_watch_paths } );
}

sub skill_watch {
    my (@roots) = @_;
    my $watcher = FakeWatcher782->new;
    my $sd = bless {
        manager => { paths => FakePaths782->new( runtime => \@roots ) },
        _skill_nav_pages_watcher => $watcher,
      },
      'Developer::Dashboard::SkillDispatcher';
    my ( $r, $cand, $dirs ) = drive( undef, sub { $sd->_cache_all_skill_nav_pages( [], [], [] ) } );
    return ( $watcher->{configured} || [], $cand, $dirs );
}

# One _ancestor_runtime_layers drive with every layer examination
# recorded as [ parent, candidates that examination constructed ].
sub layer_drive {
    my ( $home, $cwd ) = @_;
    my @exams;
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home, cwd => $cwd );
    my ( $r, $cand, $dirs ) = drive( undef, sub {
        my $orig = \&Developer::Dashboard::PathRegistry::_existing_layer_dirs_for;
        no warnings 'redefine';
        local *Developer::Dashboard::PathRegistry::_existing_layer_dirs_for = sub {
            my ( $self, $parent ) = @_;
            my $before = @{$main::candidates782};
            my @got = $orig->( $self, $parent );
            push @exams,
              [ norm($parent), [ @{$main::candidates782}[ $before .. $#{$main::candidates782} ] ] ];
            return @got;
        };
        return $paths->_ancestor_runtime_layers;
    } );
    return ( $r, $cand, $dirs, \@exams );
}

# Examinations of one directory that really constructed candidates,
# so really handed paths to file tests.
sub statted_exams {
    my ( $want, $exams ) = @_;
    return grep { $_->[0] eq $want && @{ $_->[1] } } @{$exams};
}

# The climb's own examinations: home's pre-climb runtime lookup is
# the first examination and is home intake, not the walk, so drop it
# when it stands. If no such lookup stands, nothing is dropped.
sub climb_exams {
    my ( $home, $exams ) = @_;
    my @climb = @{$exams};
    shift @climb if @climb && $climb[0][0] eq $home;
    return \@climb;
}

sub exam_diag {
    my ($exams) = @_;
    return join ' ', map { $_->[0] . '(' . scalar( @{ $_->[1] } ) . ')' } @{$exams};
}

# --- POSIX // unchanged (Ryan ruling: ordinary POSIX, root 1) -------
SKIP: {
    skip 'POSIX // cells judge off Windows only; Windows UNC cells below judge there, never a pass here', 2
      if $WIN;
    my ( $r, $cand ) = drive( undef,
        sub { paths_obj()->project_root_for('//localhost782/sh782/a/b') } );
    is_deeply(
        $cand,
        [ '//localhost782/sh782/a/b', '//localhost782/sh782/a',
          '//localhost782/sh782',     '//localhost782', '/' ],
        'posix: // walk unchanged, no fictitious share bound, climbs the ordinary POSIX sequence to root'
    ) or diag "candidates=@{$cand} result=" . ( $r->[0] // 'undef' );
    my ( $w, $wcand, $wdirs ) = app_watch('//localhost782/sh782/a/b');
    ok( grep( { norm($_) eq '/' } @{ $w->[0] || [] } )
          && grep( { $_ eq '//localhost782' } @{$wdirs} ),
        'posix: missing // watch root still climbs ordinary POSIX ancestors to root' )
      or diag "watch=@{ $w->[0] || [] } dirnames=@{$wdirs}";
}

# --- ordinary controls on real trees, every leg ----------------------
{
    my $root = File::Spec->catdir( $tmp, 'real' );
    make_path( File::Spec->catdir( $root, 'repo', 'a', 'b' ), File::Spec->catdir( $root, 'repo', '.git' ) );
    my $got = paths_obj()->project_root_for( File::Spec->catdir( $root, 'repo', 'a', 'b' ) );
    is( $got, File::Spec->catdir( $root, 'repo' ), 'control: ordinary repo walk unchanged' );
}
{
    my $root = File::Spec->catdir( $tmp, 'envhome' );
    make_path( File::Spec->catdir( $root, 'home', 'a' ) );
    put( $root, '.env' );
    my $home_env = put( $root, 'home/.env' );
    local $ENV{HOME} = File::Spec->catdir( $root, 'home' );
    my @files = Developer::Dashboard::CLI::Ticket::_workspace_env_files(
        cwd => File::Spec->catdir( $root, 'home', 'a' ) );
    ok( @files == 1 && same_file( $files[0], $home_env ),
        'control: home still bounds the .env walk, file above home never leaks' )
      or diag "files=@files";
}
{
    my $root = File::Spec->catdir( $tmp, 'tools' );
    make_path( File::Spec->catdir( $root, 'a', 'b' ) );
    my $go = put( $root, 'go.mod' );
    is( Developer::Dashboard::Platform::_find_layer_go_mod( File::Spec->catdir( $root, 'a', 'b' ) ),
        $go, 'control: ordinary toolchain walk unchanged' );
}
{
    my $root = File::Spec->catdir( $tmp, 'anc' );
    make_path($root);
    my ( $r ) = app_watch( File::Spec->catdir( $root, 'missing', 'deep' ) );
    ok( grep( { norm($_) eq norm($root) } @{ $r->[0] || [] } ),
        'control: nearest existing ancestor of a missing ordinary root still watched' )
      or diag "watch=@{ $r->[0] || [] }";
}

{
    my $root = File::Spec->catdir( $tmp, 'layers' );
    make_path( File::Spec->catdir( $root, 'home', 'a', 'b' ),
        File::Spec->catdir( $root, 'home', 'a', '.d2' ),
        File::Spec->catdir( $root, 'home', '.developer-dashboard' ),
        File::Spec->catdir( $root, '.d2' ) );
    my ( $r, $cand, $dirs, $exams ) = layer_drive(
        File::Spec->catdir( $root, 'home' ),
        File::Spec->catdir( $root, 'home', 'a', 'b' ) );
    ok( grep( { same_file( $_, File::Spec->catdir( $root, 'home', 'a', '.d2' ) ) } @{$r} )
          && !grep( { same_file( $_, File::Spec->catdir( $root, '.d2' ) ) } @{$r} )
          && !grep( { same_file( $_, File::Spec->catdir( $root, 'home', '.developer-dashboard' ) ) } @{$r} ),
        'control: ordinary ancestor layers unchanged, layer below home found, home and above-home layers excluded' )
      or diag "layers=@{$r} exams=" . exam_diag($exams);
}

{
    my $root = File::Spec->catdir( $tmp, 'plain' );
    make_path( File::Spec->catdir( $root, 'home', 'a', 'b' ) );
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => File::Spec->catdir( $root, 'home' ),
        cwd  => File::Spec->catdir( $root, 'home', 'a', 'b' ) );
    my @layers = Developer::Dashboard::EnvLoader->_plain_directory_layers($paths);
    is_deeply(
        [ map { norm($_) } @layers ],
        [ map { norm($_) } ( File::Spec->catdir( $root, 'home' ),
              File::Spec->catdir( $root, 'home', 'a' ),
              File::Spec->catdir( $root, 'home', 'a', 'b' ) ) ],
        'control: ordinary plain directory layers unchanged, home to cwd exactly, nothing above home' )
      or diag "layers=@layers";
}

# --- Windows staged lexical walks -------------------------------------
# Candidate construction recorded and mapped; file tests real against
# the staged tree, canaries really standing at bare server and root.
SKIP: {
    skip 'UNC, drive, rooted and drive-relative walk cells judge on Windows legs only, never a pass here', 18
      if !$WIN;

    {
        my $s = stage();
        mkdirs( $s, 'server/.git', 'driveroot/.git' );
        my ( $r, $cand, $dirs ) = drive( $s, sub { paths_obj()->project_root_for($START) } );
        ok( !defined $r->[0] && !forbidden( @{$cand} ) && !forbidden( @{$dirs} )
              && exactly_once( $SHARE, @{$cand} ),
            'project: UNC with no repo adopts neither bare server nor drive root, stats neither, share root examined exactly once' )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand} dirnames=@{$dirs}";
    }
    {
        my $s = stage();
        mkdirs( $s, 'share/.git', 'server/.git', 'driveroot/.git' );
        my ( $r, $cand ) = drive( $s, sub { paths_obj()->project_root_for($START) } );
        ok( defined $r->[0] && norm( $r->[0] ) eq $SHARE && !forbidden( @{$cand} ),
            'project: .git at the share root itself is still found' )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
    }
    {
        my $s = stage();
        mkdirs( $s, 'share/a/.git', 'share/.git' );
        my ( $r, $cand ) = drive( $s, sub { paths_obj()->project_root_for($START) } );
        ok( defined $r->[0] && norm( $r->[0] ) eq "$SHARE/a"
              && !grep( { $_ eq $SHARE } @{$cand} ),
            'project: .git below the share root found, walk climbs no higher' )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
    }
    {
        my $s = stage();
        mkdirs( $s, 'server/.git', 'driveroot/.git' );
        my ( $r, $cand ) = drive( $s, sub { paths_obj()->project_root_for($SHARE) } );
        ok( !defined $r->[0] && @{$cand} == 1 && $cand->[0] eq $SHARE,
            'project: starting at the share root examines it once and stops' )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
    }
    {
        my $s = stage();
        mkdirs( $s, 'server/.git', 'driveroot/.git' );
        my ( $r, $cand ) = drive( $s, sub { paths_obj()->project_root_for("$SHARE/") } );
        ok( !defined $r->[0] && @{$cand} == 1 && $cand->[0] eq $SHARE,
            'project: share root with a trailing separator examines it once, never the bare server dirname yields today' )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
    }
    {
        my $s = stage();
        mkdirs( $s, 'server/.git', 'driveroot/.git' );
        put( $s, 'server/go.mod' );
        my ( $r, $cand ) = drive( $s, sub {
            return ( paths_obj()->project_root_for('//localhost'),
                Developer::Dashboard::Platform::_find_layer_go_mod('//localhost') );
        } );
        ok( !defined $r->[0] && !defined $r->[1] && !@{$cand},
            'bare-server start: no walk stats the bare server or anything under it, no candidate at all' )
          or diag "candidates=@{$cand}";
    }
    {
        my $s = stage();
        mkdirs( $s, 'server/.git', 'driveroot/.git' );
        my ( $r, $cand ) = drive( $s,
            sub { paths_obj()->project_root_for('\\\\localhost\\sh782\\a\\b') } );
        ok( !defined $r->[0] && !forbidden( @{$cand} )
              && exactly_once( $SHARE, @{$cand} ),
            'windows: backslash UNC project walk stops at the share root exactly once, bare server and drive root never statted' )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
    }

    my @TOOLCHAIN = (
        [ 'go.mod', sub { Developer::Dashboard::Platform::_find_layer_go_mod($START) },
          'go.mod' ],
        [ 'pom.xml', sub { Developer::Dashboard::Platform::_find_layer_pom("$START/Main.java") },
          'config/pom.xml' ],
        [ 'venv', sub { Developer::Dashboard::Platform::_find_layer_venv_python("$START/x.py") },
          'local/venv/Scripts/python.exe' ],
    );
    for my $tool (@TOOLCHAIN) {
        my ( $name, $code, $rel ) = @{$tool};
        my $s = stage();
        put( $s, "server/$rel" );
        put( $s, "driveroot/$rel" );
        my ( $r, $cand, $dirs ) = drive( $s, $code );
        ok( !defined $r->[0] && !forbidden( @{$cand} ) && !forbidden( @{$dirs} )
              && exactly_once( $SHARE, @{$cand} ),
            "$name: bare-server and drive-root files never adopted or statted, share root examined exactly once" )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
        my $s2 = stage();
        my $want = put( $s2, "share/$rel" );
        put( $s2, "driveroot/$rel" );
        my ( $r2, $cand2 ) = drive( $s2, $code );
        ok( defined $r2->[0] && $r2->[0] eq $want && !forbidden( @{$cand2} )
              && exactly_once( $SHARE, @{$cand2} ),
            "$name: file at the share root still found, share root exactly once" )
          or diag "result=" . ( $r2->[0] // 'undef' ) . " want=$want candidates=@{$cand2}";
    }

    {
        my $s = stage();
        mkdirs( $s, 'drive/.git', 'drive/x782/a/b' );
        my ( $r, $cand ) = drive( $s,
            sub { paths_obj()->project_root_for('C:\\x782\\a\\b') } );
        ok( defined $r->[0] && norm( $r->[0] ) =~ m{\A[Cc]:\z}
              && !grep( { $_ eq '/' || m{\A//} } @{$cand} ),
            'windows: drive-letter walk still finds a root .git on its own drive and crosses no volume' )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
    }
    {
        my $s = stage();
        mkdirs( $s, 'drive/x782/a/b' );
        my ( $r, $cand ) = drive( $s,
            sub { paths_obj()->project_root_for('C:\\x782\\a\\b') } );
        ok( !defined $r->[0] && grep( { m{\A[Cc]:\z} } @{$cand} ) == 1
              && !grep( { $_ eq '/' || m{\A//} } @{$cand} ),
            'windows: drive-letter walk with no repo examines its own root exactly once and stops' )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
    }
    {
        my $s = stage();
        mkdirs( $s, 'driveroot/.git', 'driveroot/x782/a/b' );
        my ( $r, $cand ) = drive( $s,
            sub { paths_obj()->project_root_for('\\x782\\a\\b') } );
        ok( defined $r->[0] && norm( $r->[0] ) eq '/'
              && exactly_once( '/', @{$cand} )
              && !grep( { m{\A//} || m{\A[A-Za-z]:} } @{$cand} ),
            'windows: rooted path keeps its lawful current-drive meaning, root .git found once, no volume crossed' )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
    }
    {
        my $s = stage();
        mkdirs( $s, 'drive/.git', 'drive/x782/a/b' );
        my ( $r, $cand ) = drive( $s,
            sub { paths_obj()->project_root_for('C:x782\\a\\b') } );
        ok( defined $r->[0] && norm( $r->[0] ) =~ m{\A[Cc]:\.?\z}
              && !grep( { !m{\A[Cc]:} } @{$cand} ),
            'windows: drive-relative path keeps its lawful drive-cwd meaning, every candidate on C: alone' )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
    }
    {
        my $s = stage();
        mkdirs( $s, 'drive/x782/a/b' );
        my ( $r, $cand ) = drive( $s,
            sub { paths_obj()->project_root_for('C:x782\\a\\b') } );
        ok( !defined $r->[0] && grep( { m{\A[Cc]:\.?\z} } @{$cand} ) == 1
              && !grep( { !m{\A[Cc]:} } @{$cand} ),
            'windows: drive-relative walk with no repo examines its drive-cwd top exactly once, never rooted or UNC' )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
    }
}

# --- real share IO, Windows only ---------------------------------------
# Shared staging for the real cells; premises judged inside each
# block so a missing share is a named skip, never a silent pass.
my ( $real_share, $unc_tmp );
if ($WIN) {
    my $drive = $tmp =~ m{\A([A-Za-z]):} ? uc $1 : 'C';
    $real_share = "\\\\localhost\\$drive\$";
    my $rel = norm($tmp);
    $rel =~ s{\A[A-Za-z]:/}{};
    $unc_tmp = $real_share . '\\' . join( '\\', split m{/}, $rel );
    make_path( File::Spec->catdir( $tmp, 'realunc', 'repo', 'a' ),
        File::Spec->catdir( $tmp, 'realunc', 'repo', '.git' ),
        File::Spec->catdir( $tmp, 'realunc', 'bare', 'a' ),
        File::Spec->catdir( $tmp, 'realunc', 'navroot', 'nav' ),
        File::Spec->catdir( $tmp, 'realunc', 'env', 'a', 'b' ),
        File::Spec->catdir( $tmp, 'realunc', 'layers', 'a', 'b' ),
        File::Spec->catdir( $tmp, 'realunc', 'layers', 'a', '.d2' ),
        File::Spec->catdir( $tmp, 'realunc', 'layers', '.git' ) );
    put( $tmp, 'realunc/repo/.git/HEAD', "ref: refs/heads/branch782share\n" );
    put( $tmp, 'realunc/env/.env' );
    put( $tmp, 'realunc/env/a/.env' );
}
my $missing_share_root = '\\\\localhost\\sh782missing\\a\\b';

# The .env identity premise, judged not assumed: if path identity
# resolves the real UNC cwd to a drive spelling on this leg, the UNC
# .env walk is unreachable through that intake and the cell is a
# named skip with the identity printed, never an assumed spelling.
sub env_identity_is_unc {
    my $id = Developer::Dashboard::EnvLoader->_path_identity("$unc_tmp\\realunc\\env\\a\\b");
    return ( norm($id) =~ m{\A//} ) ? undef : $id;
}

sub env_drive {
    return drive( undef, sub {
        local $ENV{HOME} = File::Spec->catdir( $tmp, 'unrelated-home' );
        return Developer::Dashboard::CLI::Ticket::_workspace_env_files(
            cwd => "$unc_tmp\\realunc\\env\\a\\b" );
    } );
}

SKIP: {
    skip 'real UNC IO judges on Windows legs only, never a pass here', 12 if !$WIN;
    skip "admin share $real_share does not answer on this leg, named skip never a pass", 12
      if !-d $real_share || !-d "$unc_tmp\\realunc";
    my $realunc = "$unc_tmp\\realunc";

    {
        my ( $r, $cand, $dirs ) = app_watch( $missing_share_root, "$realunc\\missing782\\deep" );
        my @watch = @{ $r->[0] || [] };
        ok( grep( { norm($_) eq norm($realunc) } @watch )
              && !grep( { norm($_) eq '/' || norm($_) eq '//localhost' } @watch )
              && !forbidden( @{$dirs} ),
            'app watch: nearest ancestor inside the real share watched, missing share yields neither bare server nor drive root' )
          or diag "watch=@watch dirnames=@{$dirs}";
    }
    {
        my ( $watch, $cand, $dirs ) = skill_watch( $missing_share_root, "$realunc\\missing782\\deep" );
        ok( grep( { norm($_) eq norm($realunc) } @{$watch} )
              && !grep( { norm($_) eq '/' || norm($_) eq '//localhost' } @{$watch} )
              && !forbidden( @{$dirs} ),
            'skill nav watch: nearest ancestor inside the real share watched, missing share yields neither bare server nor drive root' )
          or diag "watch=@{$watch} dirnames=@{$dirs}";
    }
    {
        my $app = bless { pages => FakePaths782->new( runtime => [] ) },
          'Developer::Dashboard::Web::App';
        my ( $nav, $cand, $dirs ) = drive( undef, sub {
            return $app->_saved_nav_items_watch_paths(
                [ '\\\\localhost\\sh782missing\\a', "$realunc\\navroot" ] );
        } );
        ok( grep( { norm($_) eq norm("$realunc\\navroot\\nav") } @{$nav} )
              && grep( { norm($_) eq norm($real_share) } @{$nav} )
              && !grep( { norm($_) eq '/' || norm($_) eq '//localhost' } @{$nav} )
              && !forbidden( @{$dirs} ),
            'nav watch: existing climb takes nav up to and including the share root, missing share adds neither bare server nor drive root' )
          or diag "nav=@{$nav} dirnames=@{$dirs}";
    }
    {
        my $got = paths_obj()->project_root_for("$realunc\\repo\\a");
        ok( defined $got && norm($got) eq norm("$realunc\\repo"),
            'windows real IO: repo below a real share root found through the UNC spelling' )
          or diag "result=" . ( $got // 'undef' );
    }
    {
        my ( $r, $cand, $dirs ) = drive( undef,
            sub { paths_obj()->project_root_for("$realunc\\bare\\a") } );
        ok( ( !defined $r->[0] || norm( $r->[0] ) =~ m{\A//localhost/} )
              && !forbidden( @{$cand} ) && !forbidden( @{$dirs} ),
            'windows real IO: no-repo UNC walk never candidates the bare server or drive root' )
          or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand} dirnames=@{$dirs}";
    }
  SKIP: {
        my $bad = env_identity_is_unc();
        skip 'path identity resolves the UNC cwd to ' . ( $bad // '' ) . ' on this leg, UNC .env walk unreachable through that intake, named skip never a pass', 1
          if defined $bad;
        my ( $files, $cand, $dirs ) = env_drive();
        my @norm_files = map { norm($_) } @{$files};
        ok( grep( { same_file( $_, "$realunc\\env\\.env" ) } @{$files} )
              && grep( { same_file( $_, "$realunc\\env\\a\\.env" ) } @{$files} )
              && !grep( { $_ eq '/.env' || $_ eq '//localhost/.env' } @norm_files )
              && !forbidden( @{$cand} ) && !forbidden( @{$dirs} ),
            'windows real IO: .env chain takes the share files, bare server and drive root never candidates' )
          or diag "files=@{$files} candidates=@{$cand} dirnames=@{$dirs}";
    }

    # Seventh walk: home at or above the share root. The layer and
    # the .git inside the share make the positive arrive on the home
    # road and the project road alike.
    my $layer_cwd   = "$realunc\\layers\\a\\b";
    my $layer_want  = "$realunc\\layers\\a\\.d2";
    my $share_norm  = norm($real_share);
    {
        my ( $r, $cand, $dirs, $exams ) = layer_drive( $real_share, $layer_cwd );
        ok( grep( { norm($_) eq norm($layer_want) } @{$r} )
              && statted_exams( $share_norm, climb_exams( $share_norm, $exams ) ) == 1
              && !statted_exams( '//localhost', $exams )
              && !statted_exams( '/', $exams )
              && !forbidden( @{$dirs} )
              && !grep( { norm($_) !~ m{\A//localhost/} } @{$r} ),
            'ancestor layers: home at the share root finds the layer inside the share, share root statted exactly once by the climb, bare server and drive root never examined' )
          or diag "layers=@{$r} exams=" . exam_diag($exams) . " dirnames=@{$dirs}";
    }
  SKIP: {
        my $probe = Developer::Dashboard::PathRegistry->new(
            home => '\\\\localhost', cwd => $layer_cwd );
        skip 'path identity does not see the UNC cwd under a bare-server home on this leg (cwd '
          . $probe->_path_identity($layer_cwd) . ', home '
          . $probe->_path_identity('\\\\localhost')
          . '), that shape unreachable here, named skip never a pass', 1
          if !$probe->_same_or_descendant_path( $layer_cwd, '\\\\localhost' );
        my ( $r, $cand, $dirs, $exams ) = layer_drive( '\\\\localhost', $layer_cwd );
        ok( grep( { norm($_) eq norm($layer_want) } @{$r} )
              && statted_exams( $share_norm, $exams ) == 1
              && statted_exams( '//localhost', $exams ) <= 1
              && !statted_exams( '/', $exams )
              && !forbidden( @{$dirs} )
              && !grep( { norm($_) !~ m{\A//localhost/} } @{$r} ),
            'ancestor layers: bare-server home still finds the layer inside the share, share root examined exactly once, the climb adds no bare-server or drive-root examination' )
          or diag "layers=@{$r} exams=" . exam_diag($exams) . " dirnames=@{$dirs}";
    }
    {
        my ( $r, $cand, $dirs, $exams ) = layer_drive( '\\', $layer_cwd );
        ok( grep( { norm($_) eq norm($layer_want) } @{$r} )
              && statted_exams( norm("$realunc\\layers\\a"), climb_exams( '/', $exams ) ) == 1
              && !statted_exams( '//localhost', $exams )
              && !forbidden( @{$dirs} )
              && !grep( { norm($_) !~ m{\A//localhost/} } @{$r} ),
            'ancestor layers: rooted home finds the layer inside the share on whichever road identity takes, a directory inside the share statted exactly once by the climb, bare server never examined by the climb' )
          or diag "layers=@{$r} exams=" . exam_diag($exams) . " dirnames=@{$dirs}";
    }

    # Eighth walk: plain directory layers, same homes. The layer list
    # is what .env candidates are built from, so it judges directly.
    my $plain_drive = sub {
        my ($home) = @_;
        my $paths = Developer::Dashboard::PathRegistry->new(
            home => $home, cwd => $layer_cwd );
        my ( $r, $cand, $dirs ) = drive( undef,
            sub { Developer::Dashboard::EnvLoader->_plain_directory_layers($paths) } );
        return ( [ map { norm($_) } @{$r} ], $dirs );
    };
    {
        my ( $layers, $dirs ) = $plain_drive->($real_share);
        ok( grep( { $_ eq $share_norm } @{$layers} ) == 1
              && grep( { $_ eq norm($layer_cwd) } @{$layers} )
              && !grep( { $_ eq '//localhost' || $_ eq '/' } @{$layers} )
              && !forbidden( @{$dirs} ),
            'plain layers: home at the share root lists the share root exactly once and the cwd, bare server and drive root never layers' )
          or diag "layers=@{$layers} dirnames=@{$dirs}";
    }
  SKIP: {
        my $probe = Developer::Dashboard::PathRegistry->new(
            home => '\\\\localhost', cwd => $layer_cwd );
        skip 'path identity does not see the UNC cwd under a bare-server home on this leg, that shape unreachable here, named skip never a pass', 1
          if !$probe->_same_or_descendant_path( $layer_cwd, '\\\\localhost' );
        my ( $layers, $dirs ) = $plain_drive->('\\\\localhost');
        ok( grep( { $_ eq $share_norm } @{$layers} ) == 1
              && grep( { $_ eq norm($layer_cwd) } @{$layers} )
              && !grep( { $_ eq '//localhost' || $_ eq '/' } @{$layers} )
              && !forbidden( @{$dirs} ),
            'plain layers: bare-server home still lists the share root exactly once, bare server and drive root never layers, no bare .env candidate road' )
          or diag "layers=@{$layers} dirnames=@{$dirs}";
    }
    {
        my ( $layers, $dirs ) = $plain_drive->('\\');
        ok( grep( { $_ eq norm($layer_cwd) } @{$layers} )
              && grep( { $_ eq norm("$realunc\\layers\\a") } @{$layers} )
              && !grep( { $_ eq '//localhost' || $_ eq '/' } @{$layers} )
              && !forbidden( @{$dirs} ),
            'plain layers: rooted home lists directories inside the share on whichever road identity takes, bare server and drive root never layers, no drive-root .env' )
          or diag "layers=@{$layers} dirnames=@{$dirs}";
    }
}

# --- Perl / C ps1 agreement, drive-root canaries on an own subst -----
sub run_ps1_782 {
    my ( $home, $cwd ) = @_;
    my $repo   = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $helper = File::Spec->catfile( $repo, 'share', 'private-cli', 'ps1' );
    local %ENV = %ENV;
    delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
    $ENV{HOME} = $home;
    $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $repo, 'lib' );
    $ENV{PERL5LIB} = join $Config::Config{path_sep},
      File::Spec->catdir( $repo, 'blib', 'lib' ),
      File::Spec->catdir( $repo, 'blib', 'arch' ),
      File::Spec->catdir( $repo, 'lib' ),
      grep { defined && length } ( $ENV{PERL5LIB} );
    my ( $out_fh, $out_name ) = File::Temp::tempfile( UNLINK => 1 );
    my ( $err_fh, $err_name ) = File::Temp::tempfile( UNLINK => 1 );
    binmode $out_fh, ':raw';
    binmode $err_fh, ':raw';
    my $pid = eval {
        IPC::Open3::open3( undef, '>&' . fileno($out_fh), '>&' . fileno($err_fh),
            $^X, $helper, '--cwd', $cwd, '--mode', 'compact' );
    };
    return ( 126, '', "helper spawn failed: $@" ) if !$pid;
    require POSIX;
    my $status;
    my $deadline = time + 60;
    while (1) {
        my $r = waitpid( $pid, POSIX::WNOHANG() );
        if ( $r == $pid ) { $status = $?; last }
        if ( time >= $deadline ) {
            kill 'KILL', $pid;
            waitpid $pid, 0;
            return ( 124, '', '782 TIMEOUT: ps1 helper hung past 60 seconds' );
        }
        select undef, undef, undef, 0.1;
    }
    seek $out_fh, 0, 0;
    seek $err_fh, 0, 0;
    my ( $out, $err );
    { local $/; $out = <$out_fh>; }
    { local $/; $err = <$err_fh>; }
    return ( $status >> 8, $out // '', $err // '' );
}

SKIP: {
    skip 'Perl/C agreement with a drive-root canary judges on Windows legs only, never a pass here', 3
      if !$WIN;
    skip "admin share $real_share does not answer on this leg, named skip never a pass", 3
      if !-d $real_share || !-d "$unc_tmp\\realunc";
    my $realunc = "$unc_tmp\\realunc";

    # Premise: no .git in any ancestor of the no-repo UNC tree up to
    # and including the share root, so the only .git a crossing walk
    # can adopt is this file's own subst root canary.
    my $stray;
    my $dir = "$realunc\\bare\\a";
    while (1) {
        $stray = $dir if -d File::Spec->catdir( $dir, '.git' );
        last if norm($dir) eq norm($real_share);
        my $parent = dirname($dir);
        last if $parent eq $dir;
        $dir = $parent;
    }
    skip 'a .git stands at ' . ( $stray // '' ) . ' inside the share on this leg, agreement premise does not hold, named skip never a pass', 3
      if defined $stray;

    my $subst_root = File::Spec->catdir( $tmp, 'subst782' );
    make_path( File::Spec->catdir( $subst_root, '.git' ), File::Spec->catdir( $subst_root, 'work' ) );
    put( $subst_root, '.git/HEAD', "ref: refs/heads/branch782driveroot\n" );
    put( $subst_root, '.env', "CANARY782=1\n" );
    my ($letter) = grep { !-d "$_:\\" } reverse 'E' .. 'Z';
    my $made = defined $letter && system( 'subst', "$letter:", $subst_root ) == 0 && -d "$letter:\\.git";
    skip 'no free drive letter or subst refused on this leg, drive-root canary cannot stage, named skip never a pass', 3
      if !$made;

    my $home = File::Spec->catdir( $tmp, 'ps1home' );
    make_path($home);
    my $back = Cwd::getcwd();
    my $stood = chdir "$letter:\\work";
    my @cells = eval {
        die "cannot stand on $letter: $!" if !$stood;
        my ( $rc1, $out1, $err1 ) = run_ps1_782( $home, "$realunc\\repo\\a" );
        my $perl = paths_obj()->project_root_for("$realunc\\bare\\a");
        my ( $rc2, $out2, $err2 ) = run_ps1_782( $home, "$realunc\\bare\\a" );
        my $env_bad = env_identity_is_unc();
        my ( $files, $cand ) = defined $env_bad ? ( [], [] ) : env_drive();
        ( $rc1, $out1, $err1, $perl, $rc2, $out2, $err2, $env_bad, $files, $cand );
    };
    my $died = $@;
    chdir $back;
    system( 'subst', "$letter:", '/D' );
    die $died if $died;
    my ( $rc1, $out1, $err1, $perl, $rc2, $out2, $err2, $env_bad, $files, $cand ) = @cells;

    ok( $rc1 == 0 && $out1 =~ /branch782share/ && $out1 !~ /branch782driveroot/,
        'agreement positive: C ps1 in the UNC repo renders the share branch, never the drive-root canary' )
      or diag "rc=$rc1 out=$out1 err=$err1";
    ok( !defined $perl && $rc2 == 0
          && $out2 =~ /\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/
          && $out2 !~ /branch782driveroot/,
        'agreement: drive-root .git standing and no repo in the share, Perl finds no root and C renders no branch' )
      or diag "perl=" . ( $perl // 'undef' ) . " rc=$rc2 out=$out2 err=$err2";
  SKIP: {
        skip 'path identity resolves the UNC cwd to ' . ( $env_bad // '' ) . ' on this leg, named skip never a pass', 1
          if defined $env_bad;
        ok( !grep( { norm($_) eq '/.env' } @{$files} ) && !forbidden( @{$cand} ),
            'windows: drive-root .env canary standing, UNC .env walk never adopts or candidates it' )
          or diag "files=@{$files} candidates=@{$cand}";
    }
}

__END__

=head1 NAME

t/1281-issue782-unc-walk-bound.t - issue 782: Perl ancestor walks never climb out of a UNC share

=head1 PURPOSE

Pin the volume bound for every named walk: project root, .env chain,
venv, go.mod and pom.xml searches, nearest-existing-ancestor watches
the nav watch, the ancestor runtime layers and the plain directory
layers with home at or above the share root. Candidate construction and dirname inputs are
recorded, staged candidates mapped onto a local tree and real share
cells run on Windows, so bare-server and drive-root canaries are
really adopted today and the statted paths are proven as far as Perl
allows, not only the final answer. Every watch cell carries a
positive inside the share, so dropping the root reds. POSIX // is
pinned ordinary and unchanged by ruling; drive-letter, rooted and
drive-relative meanings stay; Perl and the C ps1 engine are driven
against the same real share with drive-root canaries on an own subst
drive. Extended-length \\?\UNC\ is named unjudged in the file head.

=head1 WHY IT EXISTS

A dirname climb with no volume bound leaves \\srv\share for the bare
server and then the current drive root: wrong project root and
leaked .env or toolchain files deterministically, silent redirector
stalls on degraded shares, and Perl disagreeing with the C ps1
engine, which already bounds at the share root.

=head1 WHEN TO USE

Run when any ancestor walk, path identity, project root, .env chain,
toolchain search or watch-path construction changes.

=head1 HOW TO USE

prove -Ilib t/1281-issue782-unc-walk-bound.t

=head1 WHAT USES IT

Nothing in the product. It is a test.

=head1 EXAMPLES

With a drive-root .git standing and a UNC working directory with no
repository, the project root is undef, never the drive root; a .git
at the share root itself is found; on POSIX the same // spelling
walks ordinary ancestors to root, unchanged.

=head1 EXPECTED STATE

On master faa010c41a19 the Windows UNC crossing cells red for the
reasons named in the file head; POSIX, happy-path and ordinary
controls green. Windows cells are named skips off Windows, never
passes, and the Windows proof leg judges them.

=cut
