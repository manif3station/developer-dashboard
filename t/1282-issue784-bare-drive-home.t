use strict;
use warnings;

# Issue 784: a bare-drive home (HOME=C:) is never normalised at
# intake, so catdir and "$home/x" alike turn it into the drive
# root. Worst seat: d2 doctor --fix re-ACLs a standing C:\config
# tree owner-only as a "fix". Lawful meaning (722): the per-drive
# current directory. HOMEPATH=. with HOMEDRIVE=C: is pinned to
# that same per-drive directory, never the root.
#
# SAFETY, load-bearing: this file NEVER runs doctor --fix, an
# install, or any write unless the roots it would touch are first
# proven inside the scratch user directory. On unfixed code the
# guard reds the cells by name instead of re-ACLing a real leg.
# Windows IO unrun from the authoring leg is never a pass; the
# lexical premises run everywhere. Merge order after 722; 722's
# runtime seam is not touched here. Seats with no safe callable
# seam (node_modules install target, .bashrc rewrite) are
# catdir/catfile on the pinned paths->home in code, named for
# inspection in the PR, never claimed run.

use Cwd ();
use File::Path qw(make_path);
use File::Spec;
use File::Spec::Win32 ();
use File::Temp ();
use Test::More;
use FindBin qw($Bin);
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

# POSIX 6 = 4 lexical + POSIX home exact + C: is a plain POSIX name.
# Windows 36 = 4 lexical + 1 cwd premise + 8 intake/happy
# + 4 doctor + 20 seats/expansions/structural.
plan tests => $^O eq 'MSWin32' ? 37 : 6;

require Developer::Dashboard::PathRegistry;

is( File::Spec::Win32->catdir( 'C:', 'config' ), 'C:\config',
    'lexical fault premise: catdir bare drive is the drive root' );
is( File::Spec::Win32->catdir( 'C:Users\x', 'config' ), 'C:Users\x\config',
    'lexical: drive-relative with a path works' );
is( File::Spec::Win32->catdir( 'C:', '\Users\x' ), 'C:\Users\x',
    'lexical: rooted HOMEPATH shape is safe' );
is( File::Spec::Win32->catdir( 'C:', '.' ), 'C:\\',
    'lexical: HOMEPATH=. is the root again today' );

if ( $^O ne 'MSWin32' ) {
    my $tmp = File::Temp->newdir;
    is( Developer::Dashboard::PathRegistry->new( home => "$tmp" )->home,
        "$tmp", 'POSIX home unchanged exact' );
    is( Developer::Dashboard::PathRegistry->new( home => 'C:' )->home,
        'C:', 'POSIX: C: is an ordinary relative name, never rewritten' );
    exit 0;
}

my $tmp  = File::Temp->newdir;
my $user = File::Spec->catdir( "$tmp", 'user784' );
make_path( File::Spec->catdir( $user, $_ ) )
  for qw(projects config), '.developer-dashboard',
  File::Spec->catdir( 'perl5', 'lib', 'perl5' ),
  File::Spec->catdir( '.m2', 'repository' ),
  File::Spec->catdir( '.gradle', 'caches' );
my $canary = File::Spec->catfile( $user, 'config', 'canary784' );
open my $cfh, '>', $canary or die $!;
print {$cfh} "canary784\n";
close $cfh;
my $srcfile = File::Spec->catfile( $user, 'perl5', 'lib', 'canary784.pm' );
open my $sfh, '>', $srcfile or die $!;
print {$sfh} "1;\n";
close $sfh;

my $orig = Cwd::getcwd();
chdir $user or die "chdir $user: $!";
my ($drive) = $user =~ /\A([A-Za-z]):/ or die "no drive in $user";
my $bare = "$drive:";
local $ENV{HOME} = $bare;
local $ENV{USERPROFILE};
local $ENV{HOMEDRIVE};
local $ENV{HOMEPATH};
delete @ENV{qw(USERPROFILE HOMEDRIVE HOMEPATH)};

my $same = sub {
    my ( $a, $b ) = @_;
    return defined $a && defined $b
      && lc( File::Spec->canonpath($a) ) eq lc( File::Spec->canonpath($b) );
};
my $under = sub {
    my ($p) = @_;
    return defined $p
      && index( lc( File::Spec->canonpath($p) ) . '\\',
                lc( File::Spec->canonpath($user) ) . '\\' ) == 0;
};

ok( $same->( Cwd::getcwd(), $user ),
    'premise: per-drive current directory is the scratch user' );

my $paths = Developer::Dashboard::PathRegistry->new;
ok( $same->( $paths->home, $user ),
    'HOME bare drive normalises to the per-drive directory' )
  or diag 'home=' . $paths->home;
{
    local $ENV{HOME};
    delete $ENV{HOME};
    local $ENV{USERPROFILE} = $bare;
    ok( $same->( Developer::Dashboard::PathRegistry->new->home, $user ),
        'USERPROFILE bare drive, same normalisation' );
    local $ENV{USERPROFILE};
    delete $ENV{USERPROFILE};
    local $ENV{HOMEDRIVE} = $bare;
    local $ENV{HOMEPATH}  = '.';
    ok( $same->( Developer::Dashboard::PathRegistry->new->home, $user ),
        'HOMEPATH=. pinned: per-drive directory, never the root' );
    my ($rooted) = $user =~ /\A[A-Za-z]:(.*)\z/;
    local $ENV{HOMEPATH} = $rooted;
    ok( $same->( Developer::Dashboard::PathRegistry->new->home, $user ),
        'HOMEDRIVE plus rooted HOMEPATH unchanged' );
}
ok( $same->( Developer::Dashboard::PathRegistry->new( home => $bare )->home, $user ),
    'explicit home argument goes through the same intake' );
is( Developer::Dashboard::PathRegistry->new( home => "$bare\\" )->home,
    "$bare\\", 'drive root itself unchanged exact (no IO)' );
{
    my $rel = Developer::Dashboard::PathRegistry->new( home => "${bare}rel784" )->home;
    ok( $same->( File::Spec->rel2abs($rel), File::Spec->catdir( $user, 'rel784' ) ),
        'drive-relative with a path still means that directory' )
      or diag "rel=$rel";
}
is( Developer::Dashboard::PathRegistry->new( home => $user )->home,
    $user, 'normal home unchanged exact' );

# Doctor, the destructive seat, guarded.
require Developer::Dashboard::Doctor;
my $doctor = Developer::Dashboard::Doctor->new( paths => $paths );
my @roots  = $doctor->_known_roots;
ok( @roots == 5 && !grep { !$under->( $_->{path} ) } @roots,
    'every doctor root under the per-drive user, none at the root' )
  or diag join( "\n", map { "$_->{label}=$_->{path}" } @roots );
my ($cfg) = grep { $_->{label} eq 'legacy_config' } @roots;
ok( $cfg && $same->( $cfg->{path}, File::Spec->catdir( $user, 'config' ) ),
    'legacy_config is the user config tree' );
if ( @roots && !grep { !$under->( $_->{path} ) } @roots ) {
    my @reports = $doctor->_audit_roots( fix => 1 );
    my ($r) = grep { $_->{label} eq 'legacy_config' } @reports;
    ok( $r && $r->{exists} && $under->( $r->{path} ),
        'doctor --fix (guarded) audits only the scratch tree' );
}
else {
    fail('doctor --fix NOT RUN: roots outside scratch, defect red by name');
}
{
    open my $fh, '<', $canary or die $!;
    my $body = <$fh>;
    is( $body, "canary784\n", 'canary content unchanged' );
}

# Seats.
require Developer::Dashboard::SkillManager;
ok( $same->( bless( { paths => $paths }, 'Developer::Dashboard::SkillManager' )->_shared_perl_root,
        File::Spec->catdir( $user, 'perl5' ) ),
    'SkillManager perl5 under the user' );
require Developer::Dashboard::SkillDispatcher;
{
    my $d = bless( { manager => { paths => $paths } },
        'Developer::Dashboard::SkillDispatcher' );
    my %env = $d->_skill_env(
        skill_path => File::Spec->catdir( $user, 'skill784' ),
        skill_name => 's784', command => 'c' );
    my $want = lc File::Spec->catdir( $user, 'perl5', 'lib', 'perl5' );
    ok( index( lc( $env{PERL5LIB} // '' ), $want ) >= 0,
        'SkillDispatcher shared perl5 read side under the user' )
      or diag 'PERL5LIB=' . ( $env{PERL5LIB} // 'undef' );
}
require Developer::Dashboard::InternalCLI;
{
    my @c = Developer::Dashboard::InternalCLI::_home_private_cli_root_candidates();
    ok( @c == 2 && !grep { !$under->($_) } @c,
        'InternalCLI helper candidates under the user, root helper never adopted' )
      or diag join( "\n", @c );
}
require Developer::Dashboard::EnvLoader;
ok( Developer::Dashboard::EnvLoader->_is_home_runtime_layer(
        $paths, File::Spec->catdir( $user, '.developer-dashboard' ) ),
    'EnvLoader recognises the home runtime layer (722 agreement)' );
ok( !Developer::Dashboard::EnvLoader->_is_home_runtime_layer(
        $paths, "$bare\\.developer-dashboard" ),
    'drive-root layer is NOT the home layer' );
require Developer::Dashboard::Web::App;
{
    my @r = bless( {}, 'Developer::Dashboard::Web::App' )->_static_file_roots('js');
    ok( @r && !grep { lc($_) =~ /\A\Q@{[lc $bare]}\E\\\.developer/ } @r
          && grep { $under->($_) } @r,
        'Web static home root under the user, never the drive root' )
      or diag join( "\n", @r );
}
require Developer::Dashboard::Folder;
{
    no warnings 'once';
    local $Developer::Dashboard::Folder::PATHS;
    my $p = Developer::Dashboard::Folder::_paths_obj();
    ok( $p && $same->( $p->home, $user ), 'Folder raw HOME read normalised' );
    ok( $p && grep { $same->( $_, File::Spec->catdir( $user, 'projects' ) ) } $p->workspace_roots,
        'Folder workspace roots are the user projects' )
      or diag join( "\n", $p ? $p->workspace_roots : () );
}
require Developer::Dashboard::CLI::Source;
{
    my $out = '';
    Developer::Dashboard::CLI::Source::run_source_command(
        command => 'source', args => ['--files'], out => \$out );
    like( $out, qr/canary784\.pm/, 'CLI Source lists the user perl5' );
    unlike( $out, qr/\A\Q$bare\E\\perl5\\/im, 'CLI Source lists nothing from the root perl5' );
}
require Developer::Dashboard::CLI::OpenFileJavaSource;
{
    my @r = Developer::Dashboard::CLI::OpenFileJavaSource::_java_source_archive_roots(
        paths => $paths, roots => [] );
    ok( grep( { $same->( $_, File::Spec->catdir( $user, '.m2', 'repository' ) ) } @r )
          && grep( { $same->( $_, File::Spec->catdir( $user, '.gradle', 'caches' ) ) } @r ),
        'Java .m2 and .gradle under the user' )
      or diag join( "\n", @r );
}
require Developer::Dashboard::CLI::OpenFile;
ok( grep( { $same->( $_, File::Spec->catdir( $user, 'projects' ) ) }
        Developer::Dashboard::CLI::OpenFile::build_path_registry()->workspace_roots ),
    'OpenFile concatenation seat: user projects' );
require Developer::Dashboard::RuntimeManager;
ok( grep( { $same->( $_, File::Spec->catdir( $user, 'projects' ) ) }
        Developer::Dashboard::RuntimeManager->_web_lifetime_owner_watcher_paths()->workspace_roots ),
    'RuntimeManager concatenation seat: user projects' );
require Developer::Dashboard::Config;
{
    my $code = join( "\n", map { $_->{code} // '' }
        @{ Developer::Dashboard::Config::_builtin_collectors() } );
    unlike( $code, qr/\$ENV\{HOME\}\//,
        'housekeeper collector keeps no raw $ENV{HOME}/ join' );
    my $c = bless( { paths => $paths }, 'Developer::Dashboard::Config' );
    ok( $same->( $c->_expand_config_path('~/x784'), File::Spec->catdir( $user, 'x784' ) ),
        'Config ~/x under the user' );
    ok( $same->( $c->_expand_config_path('$HOME/x784'), File::Spec->catdir( $user, 'x784' ) ),
        'Config $HOME/x under the user' );
}
ok( $same->( $paths->_expand_home('~/x784'), File::Spec->catdir( $user, 'x784' ) ),
    'PathRegistry ~ expansion under the user' );
ok( $same->(
        Developer::Dashboard::EnvLoader->_expand_env_value( value => '~/x784' ),
        File::Spec->catdir( $user, 'x784' ) ),
    'EnvLoader ~ expansion (raw ENV seat) under the user' );
ok( $same->( $paths->home_runtime_path,
        File::Spec->catdir( $user, '.developer-dashboard' ) )
      || $under->( $paths->home_runtime_path ),
    'home runtime root under the user, agreeing with 722' )
  or diag 'runtime=' . $paths->home_runtime_path;
ok( $same->( Developer::Dashboard::Folder::home(), $user ),
    'Folder::home raw seat normalised' );

chdir $orig or die "chdir back: $!";
