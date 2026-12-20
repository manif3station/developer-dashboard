use strict;
use warnings;

# Issue 782: every Perl ancestor walk that climbs with dirname and no
# volume bound climbs out of a UNC share: //srv/share/a/b reaches the
# share root, then the bare server //srv, then the current drive root,
# an unrelated volume. Correctness first: a drive-root .git, .env,
# go.mod, pom.xml or venv is silently adopted for a UNC working
# directory or source file. Stall second: statting the bare server on
# a degraded share is a silent redirector probe in the minutes class,
# paid by nearly every command through Config. The C ps1 engine
# already bounds at the share root (ps1_root_len), so Perl and the
# prompt can disagree on the project root.
#
# How the statted paths are proven on every leg: -d and -f cannot be
# intercepted in Perl, so the drive records the product's own
# candidate construction (File::Spec catdir/catfile, the exact path
# handed to the file test) and every dirname input in the walking
# packages, and maps UNC candidates onto a staged local tree, so the
# file tests are real and canaries standing at the bare server and at
# the drive root are really adopted today. A walk that crosses reds
# on the answer and on the recorded paths both. The share root itself
# must be examined, exactly once, and a .git or toolchain file there
# found. Forward-slash UNC is the every-leg lexical spelling: dirname
# climbs it the same way on POSIX and Windows. Backslash UNC, the
# Ticket .env walk (path identity collapses // on POSIX, where that
# path is an ordinary POSIX path and must stay lawful), the nav watch
# (catdir collapses // on POSIX for the same reason), drive letters
# and real share IO are Windows cells, named skips elsewhere, never
# passes. Ordinary POSIX walks are pinned unchanged on real trees.

use Test::More tests => 24;
use File::Spec ();
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use File::Basename qw(dirname);

use Developer::Dashboard::PathRegistry ();
use Developer::Dashboard::Platform ();
use Developer::Dashboard::CLI::Ticket ();
use Developer::Dashboard::Web::App ();
use Developer::Dashboard::SkillDispatcher ();

my $WIN   = $^O eq 'MSWin32';
my $tmp   = tempdir( CLEANUP => 1 );
my $seq   = 0;
my $SHARE = '//localhost/sh782';
my $START = "$SHARE/a/b";

my $orig_catdir  = File::Spec->can('catdir');
my $orig_catfile = File::Spec->can('catfile');
my @WALK_PACKAGES = qw(
  Developer::Dashboard::PathRegistry
  Developer::Dashboard::Platform
  Developer::Dashboard::CLI::Ticket
  Developer::Dashboard::Web::App
  Developer::Dashboard::SkillDispatcher
  Developer::Dashboard::EnvLoader
);

sub norm { my ($p) = @_; $p = defined $p ? $p : ''; $p =~ s{\\}{/}g; $p =~ s{/\z}{} if length($p) > 1; return $p }

# A fresh staged tree: share/, server/ and driveroot/ are the local
# faces of //localhost/sh782, //localhost and the current drive root.
sub stage {
    my $root = File::Spec->catdir( $tmp, 's' . ++$seq );
    make_path( File::Spec->catdir( $root, $_ ) ) for qw(share/a/b server driveroot);
    return $root;
}

sub put {
    my ( $root, $rel ) = @_;
    my $path = File::Spec->catfile( $root, split m{/}, $rel );
    make_path( dirname($path) );
    open my $fh, '>', $path or die "$path: $!";
    print {$fh} "782\n";
    close $fh;
    return $path;
}

sub mkdirs { my ( $root, @rel ) = @_; make_path( File::Spec->catdir( $root, split m{/}, $_ ) ) for @rel }

# Map a logical candidate directory onto the staged tree, or undef
# when the path is not part of the staged UNC world.
sub mapped {
    my ( $stage, $dir ) = @_;
    my $n = norm($dir);
    return File::Spec->catdir( $stage, 'share', split m{/}, $1 )
      if $n =~ m{\A//localhost/sh782/(.+)\z};
    return File::Spec->catdir( $stage, 'share' )     if $n eq $SHARE;
    return File::Spec->catdir( $stage, 'server' )    if $n eq '//localhost';
    return File::Spec->catdir( $stage, 'driveroot' ) if $n eq '/' || $n eq '';
    return File::Spec->catdir( $stage, 'drive', split m{/}, $1 )
      if $n =~ m{\A[Cc]:/(.+)\z};
    return File::Spec->catdir( $stage, 'drive' ) if $n =~ m{\A[Cc]:\z};
    return undef;
}

# Drive one walk with candidate construction and dirname recorded.
sub drive {
    my ( $stage, $code ) = @_;
    my ( @candidates, @dirnames );
    my $wrap = sub {
        my ($orig) = @_;
        return sub {
            my ( $class, @parts ) = @_;
            if ( defined $stage && @parts && defined $parts[0] && !ref $parts[0] ) {
                my $local = mapped( $stage, $parts[0] );
                if ( defined $local ) {
                    push @candidates, norm( $parts[0] );
                    return $orig->( $class, $local, @parts[ 1 .. $#parts ] );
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

sub paths_obj { return Developer::Dashboard::PathRegistry->new( home => $tmp ) }

# --- project_root_for -------------------------------------------------
{
    my $s = stage();
    mkdirs( $s, 'server/.git', 'driveroot/.git' );
    my ( $r, $cand ) = drive( $s, sub { paths_obj()->project_root_for($START) } );
    my @share = grep { $_ eq $SHARE } @{$cand};
    ok( !defined $r->[0] && !forbidden( @{$cand} ) && @share == 1,
        'project: UNC with no repo adopts neither bare server nor drive root, stats neither, share root examined exactly once' )
      or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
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

# --- toolchain walks (Platform) ---------------------------------------
my @TOOLCHAIN = (
    [ 'go.mod', sub { Developer::Dashboard::Platform::_find_layer_go_mod($START) },
      'go.mod' ],
    [ 'pom.xml', sub { Developer::Dashboard::Platform::_find_layer_pom("$START/Main.java") },
      'config/pom.xml' ],
    [ 'venv', sub { Developer::Dashboard::Platform::_find_layer_venv_python("$START/x.py") },
      $WIN ? 'local/venv/Scripts/python.exe' : 'local/venv/bin/python' ],
);
for my $tool (@TOOLCHAIN) {
    my ( $name, $code, $rel ) = @{$tool};
    my $s = stage();
    put( $s, "server/$rel" );
    put( $s, "driveroot/$rel" );
    my ( $r, $cand ) = drive( $s, $code );
    ok( !defined $r->[0] && !forbidden( @{$cand} )
          && grep( { $_ eq $SHARE } @{$cand} ),
        "$name: bare-server and drive-root files never adopted or statted for a UNC source" )
      or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";
    my $s2 = stage();
    my $want = put( $s2, "share/$rel" );
    put( $s2, "driveroot/$rel" );
    my ( $r2, $cand2 ) = drive( $s2, $code );
    ok( defined $r2->[0] && $r2->[0] eq $want && !forbidden( @{$cand2} ),
        "$name: file at the share root still found" )
      or diag "result=" . ( $r2->[0] // 'undef' ) . " want=$want candidates=@{$cand2}";
}

# --- nearest existing ancestor (App config watch, SkillDispatcher) ---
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

{
    my $fake = FakePaths782->new( runtime => [$START] );
    my $app  = bless { pages => $fake }, 'Developer::Dashboard::Web::App';
    my ( $r, $cand, $dirs ) = drive( undef, sub { $app->_config_snapshot_watch_paths } );
    my @watch = @{ $r->[0] || [] };
    ok( !grep( { norm($_) eq '/' || norm($_) eq '//localhost' } @watch )
          && !forbidden( @{$dirs} ),
        'app watch: missing UNC root never stats bare server or drive root, watches neither' )
      or diag "watch=@watch dirnames=@{$dirs}";
}
{
    my $fake    = FakePaths782->new( runtime => [$START] );
    my $watcher = FakeWatcher782->new;
    my $sd      = bless { manager => { paths => $fake }, _skill_nav_pages_watcher => $watcher },
      'Developer::Dashboard::SkillDispatcher';
    my ( $r, $cand, $dirs ) = drive( undef, sub { $sd->_cache_all_skill_nav_pages( [], [], [] ) } );
    my @watch = @{ $watcher->{configured} || [] };
    ok( !grep( { norm($_) eq '/' || norm($_) eq '//localhost' } @watch )
          && !forbidden( @{$dirs} ),
        'skill nav watch: missing UNC root never stats bare server or drive root, watches neither' )
      or diag "watch=@watch dirnames=@{$dirs} result=" . ( $r->[0] // 'undef' );
}

# --- POSIX / ordinary controls on real trees --------------------------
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
    ok( @files == 1 && norm( $files[0] ) eq norm($home_env),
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
    my $fake = FakePaths782->new( runtime => [ File::Spec->catdir( $root, 'missing', 'deep' ) ] );
    my $app  = bless { pages => $fake }, 'Developer::Dashboard::Web::App';
    my $watch = $app->_config_snapshot_watch_paths;
    ok( grep( { norm($_) eq norm($root) } @{$watch} ),
        'control: nearest existing ancestor of a missing ordinary root still watched' )
      or diag "watch=@{$watch}";
}

# --- Windows cells ------------------------------------------------------
SKIP: {
    skip 'backslash UNC, Ticket identity, nav watch and drive letters judge on Windows legs only, never a pass here', 5
      if !$WIN;
    my $s = stage();
    mkdirs( $s, 'server/.git', 'driveroot/.git' );
    my ( $r, $cand ) = drive( $s,
        sub { paths_obj()->project_root_for('\\\\localhost\\sh782\\a\\b') } );
    ok( !defined $r->[0] && !forbidden( @{$cand} )
          && grep( { $_ eq $SHARE } @{$cand} ),
        'windows: backslash UNC project walk stops at the share root, bare server and drive root never statted' )
      or diag "result=" . ( $r->[0] // 'undef' ) . " candidates=@{$cand}";

    my $s2 = stage();
    put( $s2, 'server/.env' );
    put( $s2, 'driveroot/.env' );
    my $share_env = put( $s2, 'share/.env' );
    my $a_env     = put( $s2, 'share/a/.env' );
    my ( $files, $cand2 ) = drive( $s2, sub {
        local $ENV{HOME} = File::Spec->catdir( $tmp, 'unrelated-home' );
        return Developer::Dashboard::CLI::Ticket::_workspace_env_files(
            cwd => '\\\\localhost\\sh782\\a\\b' );
    } );
    ok( @{$files} == 2 && norm( $files->[0] ) eq norm($share_env)
          && norm( $files->[1] ) eq norm($a_env) && !forbidden( @{$cand2} ),
        'windows: .env walk takes share and below only, bare-server and drive-root .env never statted or leaked' )
      or diag "files=@{$files} candidates=@{$cand2}";

    my $fake = FakePaths782->new( runtime => [] );
    my $app  = bless { pages => $fake }, 'Developer::Dashboard::Web::App';
    my ( $nav, $ncand, $ndirs ) = drive( undef,
        sub { return $app->_saved_nav_items_watch_paths( ['\\\\localhost\\sh782\\a'] ) } );
    ok( !grep( { norm($_) eq '/' || norm($_) eq '//localhost' } @{$nav} )
          && !forbidden( @{$ndirs} ),
        'windows: nav watch missing UNC root never stats bare server or drive root' )
      or diag "nav=@{$nav} dirnames=@{$ndirs}";

    my $s3 = stage();
    mkdirs( $s3, 'drive/.git', 'drive/x782/a/b' );
    my ( $r3, $cand3 ) = drive( $s3,
        sub { paths_obj()->project_root_for('C:\\x782\\a\\b') } );
    ok( defined $r3->[0] && norm( $r3->[0] ) =~ m{\A[Cc]:\z}
          && !grep( { $_ eq '/' } @{$cand3} ),
        'windows: drive-letter walk still finds a root .git on its own drive and crosses no volume' )
      or diag "result=" . ( $r3->[0] // 'undef' ) . " candidates=@{$cand3}";

    my $s4 = stage();
    mkdirs( $s4, 'drive/x782/a/b' );
    my ( $r4, $cand4 ) = drive( $s4,
        sub { paths_obj()->project_root_for('C:\\x782\\a\\b') } );
    my @root = grep { m{\A[Cc]:\z} } @{$cand4};
    ok( !defined $r4->[0] && @root == 1,
        'windows: drive-letter walk with no repo examines its own root exactly once and stops' )
      or diag "result=" . ( $r4->[0] // 'undef' ) . " candidates=@{$cand4}";
}

# Real share IO, Windows only, only where an admin share answers.
SKIP: {
    skip 'real UNC IO judges on Windows legs only, never a pass here', 3 if !$WIN;
    my $drive = $tmp =~ m{\A([A-Za-z]):} ? uc $1 : 'C';
    my $share = "\\\\localhost\\$drive\$";
    skip "admin share $share does not answer on this leg, named skip never a pass", 3
      if !-d $share;
    my $rel = norm($tmp);
    $rel =~ s{\A[A-Za-z]:/}{};
    my $unc_tmp = $share . '\\' . join( '\\', split m{/}, $rel );
    make_path( File::Spec->catdir( $tmp, 'realunc', 'repo', 'a' ),
        File::Spec->catdir( $tmp, 'realunc', 'repo', '.git' ),
        File::Spec->catdir( $tmp, 'realunc', 'bare', 'a' ) );
    my $got = paths_obj()->project_root_for("$unc_tmp\\realunc\\repo\\a");
    ok( defined $got && norm($got) eq norm("$unc_tmp\\realunc\\repo"),
        'windows real IO: repo below a real share root found through the UNC spelling' )
      or diag "result=" . ( $got // 'undef' );
    my ( $r, $cand, $dirs ) = drive( undef,
        sub { paths_obj()->project_root_for("$unc_tmp\\realunc\\bare\\a") } );
    # Candidates are only recorded for the staged world; the climb is
    # judged by dirname inputs and by the answer never being the
    # bare server or the drive root spelling.
    ok( ( !defined $r->[0] || norm( $r->[0] ) =~ m{\A//localhost/} )
          && !grep( { $_ eq '//localhost' || $_ eq '/' } @{$dirs} ),
        'windows real IO: no-repo UNC walk never climbs to bare server or drive root' )
      or diag "result=" . ( $r->[0] // 'undef' ) . " dirnames=@{$dirs}";
    my $fake = FakePaths782->new( runtime => ["$unc_tmp\\realunc\\missing782\\deep"] );
    my $app  = bless { pages => $fake }, 'Developer::Dashboard::Web::App';
    my $watch = $app->_config_snapshot_watch_paths;
    ok( grep( { norm($_) eq norm("$unc_tmp\\realunc") } @{$watch} ),
        'windows real IO: nearest existing ancestor inside a real share still watched' )
      or diag "watch=@{$watch}";
}

__END__

=head1 NAME

t/1281-issue782-unc-walk-bound.t - issue 782: Perl ancestor walks never climb out of a UNC share

=head1 PURPOSE

Pin the volume bound for every named walk: project root, .env chain,
venv, go.mod and pom.xml searches, nearest-existing-ancestor watches
and the nav watch. Candidate construction and dirname inputs are
recorded and UNC candidates mapped onto a staged tree, so bare-server
and drive-root canaries are really adopted today and the statted
paths are proven, not only the final answer. Share-root and below
happy paths, home bound, ordinary POSIX and drive-letter walks stay.

=head1 WHY IT EXISTS

A dirname climb with no volume bound leaves //srv/share for the bare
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
at the share root itself is found.

=head1 EXPECTED STATE

On master faa010c41a19 the UNC crossing cells red for the reasons
named in the file head; happy-path and ordinary controls green.
Windows cells are named skips off Windows, never passes.

=cut
