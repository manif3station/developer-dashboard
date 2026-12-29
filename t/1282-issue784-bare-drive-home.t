#!/usr/bin/env perl
use strict;
use warnings;

use Cwd qw(getcwd);
use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Spec::Win32 ();
use File::Temp qw(tempdir);
use Test::More;

use lib 'lib';
use Developer::Dashboard::Doctor;
use Developer::Dashboard::Folder;
use Developer::Dashboard::InternalCLI;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SkillManager;
use Developer::Dashboard::SkillDispatcher;
use Developer::Dashboard::Config;
use Developer::Dashboard::EnvLoader;
use Developer::Dashboard::CLI::Source ();
use Developer::Dashboard::CLI::OpenFile ();
use Developer::Dashboard::CLI::OpenFileJavaSource ();
use Developer::Dashboard::RuntimeManager;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Web::App;

our ( $ISSUE784_SUBST_DRIVE, $ISSUE784_SUBST_SCRATCH, $ISSUE784_SUBST_ORIGINAL_CWD );
END { _cleanup_subst_drive( quiet => 1 ) if defined $ISSUE784_SUBST_DRIVE || defined $ISSUE784_SUBST_SCRATCH }

my $registry;
{
    local %ENV = %ENV;
    no warnings 'once';
    local *Developer::Dashboard::PathRegistry::normalize_home = sub {
        my $home = $_[-1];
        return "NORMALIZED[$home]";
    };
    $ENV{HOME} = 'C:';
    $ENV{USERPROFILE} = 'C:\\Users\\casey';
    is( Developer::Dashboard::PathRegistry::_resolved_home_from_env(), 'NORMALIZED[C:]',
        'HOME takes precedence and passes its bare drive through central normalization' );
    my $explicit = Developer::Dashboard::PathRegistry->new( home => 'C:' );
    is( $explicit->home, 'NORMALIZED[C:]', 'PathRegistry constructor normalizes explicit bare-drive home' );
    delete $ENV{HOME};
    is( Developer::Dashboard::PathRegistry::_resolved_home_from_env(), 'NORMALIZED[C:\\Users\\casey]',
        'USERPROFILE fallback also passes through central normalization' );
    delete $ENV{USERPROFILE};
    $ENV{HOMEDRIVE} = 'C:';
    $ENV{HOMEPATH} = '.';
    local @File::Spec::ISA = ('File::Spec::Win32');
    is( Developer::Dashboard::PathRegistry::_resolved_home_from_env(), 'NORMALIZED[C:\\]',
        'HOMEDRIVE plus HOMEPATH dot has the named drive-root result and normalizes centrally' );
    $ENV{HOMEPATH} = '\\Users\\casey';
    is( Developer::Dashboard::PathRegistry::_resolved_home_from_env(), 'NORMALIZED[C:\\Users\\casey]',
        'HOMEDRIVE plus rooted HOMEPATH remains rooted through central normalization' );
}
{
    no warnings 'redefine';
    local *Developer::Dashboard::PathRegistry::normalize_home = sub { return $_[-1] };
    $registry = Developer::Dashboard::PathRegistry->new( home => 'C:' );
}
is( Developer::Dashboard::PathRegistry->normalize_home(), undef,
    'normalize_home returns undef when called as a class method without a home' );
is( Developer::Dashboard::PathRegistry::normalize_home('C:', 'ignored'),
    Developer::Dashboard::PathRegistry::normalize_home('C:'),
    'function-style normalize_home uses its first argument even when an extra argument is supplied' );
{
    package Issue784::PathRegistrySubclass;
    our @ISA = ('Developer::Dashboard::PathRegistry');
}
is( Issue784::PathRegistrySubclass->normalize_home('C:Users\\casey'), 'C:Users\\casey',
    'normalize_home recognises a subclass class-name method call' );

{
    local @File::Spec::ISA = ('File::Spec::Win32');
    no warnings 'redefine';
    local *Developer::Dashboard::PathRegistry::normalize_home = sub { return $_[-1] };

    my $registry = Developer::Dashboard::PathRegistry->new( home => 'C:' );
    is( $registry->home_path('.developer-dashboard'), 'C:.developer-dashboard',
        'home join keeps a bare drive-relative child from inserting a root separator' );

    my $doctor = Developer::Dashboard::Doctor->new( paths => $registry );
    my @roots = $doctor->_known_roots;
    my %roots_by_label = map { $_->{label} => $_->{path} } @roots;
    is_deeply(
        [ @roots_by_label{qw(legacy_bookmarks legacy_config legacy_cli legacy_checkers)} ],
        [qw(C:bookmarks C:config C:cli C:checkers)],
        'doctor legacy seats stay drive-relative instead of resolving at the drive root'
    );

    my $normal = Developer::Dashboard::PathRegistry->new( home => 'C:\\Users\\casey' );
    is( $normal->home_path('.developer-dashboard'), 'C:\\Users\\casey\\.developer-dashboard',
        'normal rooted Windows home join remains unchanged' );

    my $drive_relative = Developer::Dashboard::PathRegistry->new( home => 'C:Users\\casey' );
    is( $drive_relative->home_path('.developer-dashboard'), 'C:Users\\casey\\.developer-dashboard',
        'drive-relative home join with a path remains drive-relative' );

    my $drive_root = Developer::Dashboard::PathRegistry->new( home => 'C:\\' );
    is( $drive_root->home_path('.developer-dashboard'), 'C:\\.developer-dashboard',
        'explicit drive root join remains rooted' );

    is( File::Spec->catdir( 'C:', 'Users\\casey' ), 'C:\\Users\\casey',
        'Windows lexical control distinguishes explicit rooted path joins' );
}

my $sandbox = tempdir( CLEANUP => 1 );
my $posix_registry = Developer::Dashboard::PathRegistry->new( home => $sandbox );
is( $posix_registry->home_runtime_path,
    File::Spec->catdir( $sandbox, '.developer-dashboard' ),
    'POSIX home runtime path keeps its native rooted spelling' );
if ( $^O ne 'MSWin32' ) {
    my $posix_c_drive_name = Developer::Dashboard::PathRegistry->new( home => 'C:' );
    is( $posix_c_drive_name->home_path('projects'), File::Spec->catdir( 'C:', 'projects' ),
        'POSIX home named C: retains the native directory separator' );
}
my $posix_config = Developer::Dashboard::Config->for_path_config($posix_registry);
is( $posix_config->_expand_config_path('$HOME/a\\b'), File::Spec->catfile( $sandbox, 'a\\b' ),
    'Config preserves a literal backslash in a POSIX home-relative target' );
is_deeply( $posix_config->_expand_path_aliases( { fixture => '$HOME/a\\b' } ),
    { fixture => File::Spec->catfile( $sandbox, 'a\\b' ) },
    'Config aliases preserve a literal backslash in POSIX targets' );
{
    local %ENV = %ENV;
    local $ENV{HOME} = $sandbox;
    delete $ENV{cash};
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '$HOME/a\\b', file => 'fixture', line_no => 1 ),
        File::Spec->catfile( $sandbox, 'a\\b' ),
        'EnvLoader preserves a literal backslash in a POSIX home-relative component' );
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '$HOME/bin/tool --url=https://example.test', file => 'fixture', line_no => 1 ),
        File::Spec->catdir( $sandbox, 'bin' ) . '/tool --url=https://example.test',
        'EnvLoader keeps text after a leading home marker literal' );
    $ENV{HOME} = File::Spec->catdir( $sandbox, '$cash' );
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '$HOME/cache', file => 'fixture', line_no => 1 ),
        File::Spec->catdir( $sandbox, '$cash', 'cache' ),
        'EnvLoader does not expand variable syntax inside the inserted HOME value' );
}
{
    my $env_file = File::Spec->catfile( $sandbox, 'literal-home-zero.env' );
    open my $fh, '>', $env_file or die "Unable to write $env_file: $!";
    print {$fh} "ISSUE784_LITERAL=value\nISSUE784_HOME_PATH=\$HOME/cache\n";
    close $fh or die "Unable to close $env_file: $!";
    my $result = eval {
        Developer::Dashboard::EnvLoader->load_files_into_hash(
            files    => [$env_file],
            base_env => { HOME => '0' },
        );
    };
    is( $@, '', 'EnvLoader accepts a literal assignment when HOME is the nonempty string zero' );
    is( $result && $result->{env}{ISSUE784_LITERAL}, 'value',
        'EnvLoader loads the literal assignment without treating HOME zero as missing' );
    is( $result && $result->{env}{ISSUE784_HOME_PATH}, File::Spec->catdir( '0', 'cache' ),
        'EnvLoader preserves HOME zero when expanding a leading home marker' );
}
{
    my $env_file = File::Spec->catfile( $sandbox, 'home-prefix.env' );
    open my $fh, '>', $env_file or die "Unable to write $env_file: $!";
    print {$fh} "PREFIX=\$HOME/\nTARGET=\${PREFIX}cache\n";
    close $fh or die "Unable to close $env_file: $!";
    my $result = Developer::Dashboard::EnvLoader->load_files_into_hash(
        files    => [$env_file],
        base_env => { HOME => $sandbox },
    );
    is( $result->{env}{PREFIX}, $sandbox . File::Spec->catdir( '', '' ),
        'EnvLoader preserves one trailing native separator after a HOME prefix' );
    is( $result->{env}{TARGET}, File::Spec->catfile( $sandbox, 'cache' ),
        'a later env value can append to the HOME prefix without changing its path' );
}
{
    local %ENV = %ENV;
    local $ENV{HOME} = '/';
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~/cache', file => 'fixture', line_no => 1 ), '/cache',
        'EnvLoader joins a suffix to a POSIX root without doubling the root separator' );
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~', file => 'fixture', line_no => 1 ), '/',
        'EnvLoader preserves a POSIX root when the home marker has no suffix' );
}
SKIP: {
    skip 'POSIX backslashes are filename characters, not separators, on native Windows', 1
      if $^O eq 'MSWin32';
    local %ENV = %ENV;
    local $ENV{HOME} = File::Spec->catdir( $sandbox, 'home' ) . '\\';
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~/cache', file => 'fixture', line_no => 1 ),
        $ENV{HOME} . '/cache',
        'EnvLoader preserves a trailing literal backslash in a POSIX home before a suffix' );
}
SKIP: {
    skip 'POSIX symlink spelling is unavailable on native Windows', 2 if $^O eq 'MSWin32';
    my $physical_home = File::Spec->catdir( $sandbox, 'physical-home' );
    my $linked_root = File::Spec->catdir( $sandbox, 'linked-root' );
    make_path($physical_home);
    if ( !symlink( $physical_home, $linked_root ) ) {
        skip "unable to create the lexical-home symlink fixture: $!", 2;
    }
    local %ENV = %ENV;
    local $ENV{HOME} = File::Spec->catdir( $linked_root, 'user' );
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~/../cache', file => 'fixture', line_no => 1 ),
        File::Spec->catdir( $linked_root, 'cache' ),
        'EnvLoader resolves a leading parent lexically against the home spelling' );
    local $ENV{HOME} = File::Spec->catdir( $linked_root, '..', 'configured-home', 'user' );
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~/../cache', file => 'fixture', line_no => 1 ),
        File::Spec->catdir( $sandbox, 'configured-home', 'cache' ),
        'EnvLoader lexically resolves parent traversal when the configured home already contains a parent component' );
}
{
    local %ENV = %ENV;
    local @File::Spec::ISA = ('File::Spec::Win32');
    local $ENV{HOME} = '/';
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~/cache', file => 'fixture', line_no => 1 ), '/cache',
        'EnvLoader preserves a POSIX root separator when using Windows path rules' );
    local $ENV{HOME} = 'C:\\Users\\casey';
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~/../cache', file => 'fixture', line_no => 1 ),
        File::Spec->catdir( 'C:\\Users\\cache' ),
        'EnvLoader resolves a parent component against the real Windows home' );
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '$HOME/../cache', file => 'fixture', line_no => 1 ),
        File::Spec->catdir( 'C:\\Users\\cache' ),
        'EnvLoader resolves a parent component for the HOME marker' );
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '${HOME}/../cache', file => 'fixture', line_no => 1 ),
        File::Spec->catdir( 'C:\\Users\\cache' ),
        'EnvLoader resolves a parent component for the braced HOME marker' );
    local $ENV{HOME} = 'C:\\Users\\casey';
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~/.././../cache', file => 'fixture', line_no => 1 ),
        'C:\\cache',
        'EnvLoader resolves leading parent and dot components in any order' );
    local $ENV{HOME} = 'C:Users';
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~/../../cache', file => 'fixture', line_no => 1 ),
        'C:..\\cache',
        'EnvLoader parent traversal preserves drive-relative semantics after reaching the drive' );
    local $ENV{HOME} = '\\';
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~/cache/file', file => 'fixture', line_no => 1 ),
        '\\cache/file',
        'EnvLoader joins suffixes to a current-drive root without creating a UNC path' );
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~', file => 'fixture', line_no => 1 ), '\\',
        'EnvLoader preserves a current-drive root when the home marker has no suffix' );
    local $ENV{HOME} = 'C:\\';
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~/cache', file => 'fixture', line_no => 1 ),
        'C:\\cache',
        'EnvLoader joins suffixes to an explicit drive root without doubling its separator' );
    local $ENV{HOME} = 'C:\\Users\\casey';
    is( Developer::Dashboard::EnvLoader->_expand_env_value(
            value => '~/cache', file => 'fixture', line_no => 1 ),
        File::Spec->catdir( 'C:\\Users\\casey', 'cache' ),
        'EnvLoader keeps ordinary Windows home children beneath the home' );
}
{
    local %ENV = %ENV;
    local @File::Spec::ISA = ('File::Spec::Win32');
    delete @ENV{qw(HOME USERPROFILE)};
    $ENV{HOMEDRIVE} = 'C:';
    $ENV{HOMEPATH}  = '\\Users\\casey';
    my $app = bless { pages => undef }, 'Developer::Dashboard::Web::App';
    my @roots = $app->_static_file_roots('js');
    is( $roots[-1], File::Spec->catdir( 'C:\\Users\\casey', '.developer-dashboard', 'dashboard', 'public', 'js' ),
        'Web/App static fallback uses the registry home when HOME and USERPROFILE are unset' );
}
if ( $^O ne 'MSWin32' ) {
    my $original_cwd = getcwd();
    chdir $sandbox or die "Cannot enter POSIX SkillDispatcher sandbox: $!";
    my $posix_drive_named_home = 'C:profile';
    make_path( File::Spec->catdir( $posix_drive_named_home, 'perl5', 'lib', 'perl5' ) );
    my $posix_dispatcher_paths = Developer::Dashboard::PathRegistry->new( home => $posix_drive_named_home );
    my $posix_manager = Developer::Dashboard::SkillManager->new( paths => $posix_dispatcher_paths );
    my $posix_dispatcher = bless { manager => $posix_manager }, 'Developer::Dashboard::SkillDispatcher';
    my %posix_skill_env = $posix_dispatcher->skill_env(
        skill_name => 'fixture', skill_path => File::Spec->catdir( $sandbox, 'fixture-skill' ), command => 'probe',
    );
    my $expected_posix_lib = File::Spec->catdir( $posix_drive_named_home, 'perl5', 'lib', 'perl5' );
    like( $posix_skill_env{PERL5LIB} || '',
        qr/(?:\A|\Q$Config::Config{path_sep}\E)\Q$expected_posix_lib\E(?:\Q$Config::Config{path_sep}\E|\z)/,
        'SkillDispatcher uses the execution platform separator for a POSIX home named C:profile' );
    chdir $original_cwd or die "Cannot restore cwd after POSIX SkillDispatcher pin: $!";
}
_behavioral_path_pins();

my $registry_source = _read_source('lib/Developer/Dashboard/PathRegistry.pm');
ok( $registry_source =~ /\bsub\s+normalize_home\b/,
    'PathRegistry exposes the single bare-drive intake normalizer' );
ok( $registry_source =~ /\bsub\s+home_path\b/,
    'PathRegistry exposes the shared home-join helper' );

my @home_join_seats = (
    [ 'lib/Developer/Dashboard/Doctor.pm', 'doctor legacy roots and bashrc', 'home_path' ],
    [ 'lib/Developer/Dashboard/SkillManager.pm', 'shared perl5 and node_modules roots', 'home_path' ],
    [ 'lib/Developer/Dashboard/SkillDispatcher.pm', 'shared perl5 lookup', 'home_path' ],
    [ 'lib/Developer/Dashboard/InternalCLI.pm', 'home helper candidates', 'home_path' ],
    [ 'lib/Developer/Dashboard/Web/App.pm', 'home public static root', 'home_path' ],
    [ 'lib/Developer/Dashboard/Folder.pm', 'workspace roots and home intake', 'normalize_home' ],
    [ 'lib/Developer/Dashboard/CLI/Source.pm', 'home perl5 listing', 'home_path' ],
    [ 'lib/Developer/Dashboard/CLI/OpenFileJavaSource.pm', '.m2 and .gradle roots', 'home_path' ],
    [ 'lib/Developer/Dashboard/Config.pm', 'workspace roots and home expansion', 'home_path' ],
    [ 'lib/Developer/Dashboard/CLI/OpenFile.pm', 'workspace roots', 'home_path' ],
    [ 'lib/Developer/Dashboard/RuntimeManager.pm', 'workspace roots', 'home_path' ],
    [ 'lib/Developer/Dashboard/EnvLoader.pm', 'home runtime-layer and tilde expansion', 'home_path' ],
);
for my $seat (@home_join_seats) {
    my ( $relative_path, $seat_name, $helper ) = @{$seat};
    my $source = _read_source($relative_path);
    my @raw_home_joins = $source =~ /(?:File::Spec->catdir\s*\(\s*(?:\$home\b|\$ENV\{HOME\}|\$paths->home\b|\$self->\{paths\}->home\b|\$self->\{manager\}\{paths\}->home\b)|"\$home\/|"\$ENV\{HOME\}\/|\$home\s*\.\s*(?:["']|substr\b)|\$ENV\{HOME\}\s*\.\s*(?:["']|substr\b))/g;
    is( scalar @raw_home_joins, 0,
        "$relative_path $seat_name has no direct join outside the shared helper" );
    ok( $source =~ /->\Q$helper\E\s*\(/,
        "$relative_path $seat_name calls central $helper" );
}

my $workflow_path = File::Spec->catfile( '.github', 'workflows', 'issue-784-native-platform.yml' );
SKIP: {
    skip 'checkout workflow metadata is absent from this release tree', 9 if !-f $workflow_path;
    my $workflow = _read_source('.github/workflows/issue-784-native-platform.yml');
    $workflow =~ s/\r\n/\n/g;
    for my $runner ( qw(ubuntu-24.04 ubuntu-24.04-arm windows-2025) ) {
        like( $workflow, qr/\b\Q$runner\E\b/, "$runner runs the Issue 784 native test" );
    }
    like( $workflow, qr/branches:\s*\[\s*revolution\s*\]/,
        'the native proof workflow runs for pull requests targeting revolution' );
    like( $workflow, qr/branches:\s*\[\s*codex\/issue-784\s*\]/,
        'push runs are scoped to the Issue 784 branch' );
    like( $workflow, qr/prove\s+-j\s+10\s+-b\s+-lv\s+-Ilib\s+-Iblib\/lib\s+-Iblib\/arch\s+t\/1282-issue784-bare-drive-home\.t/,
        'native workflow runs only the Issue 784 path regression test' );
    unlike( $workflow, qr/prove\s+(?:-[^\s]*\s+)*t(?:\s|$)/m,
        'native workflow does not run the full test suite' );
    like( $workflow, qr/- name: Windows AMD64\n\s+os: windows-2025/,
        'native filesystem checks have a Windows runner in the matrix' );
    like( $workflow, qr/- name: Run Issue 784 test on Windows\n\s+if: runner\.os == 'Windows'\n\s+shell: pwsh/s,
        'the Windows matrix leg runs the native fixture under PowerShell' );
}

{
    local %ENV = %ENV;
    local @File::Spec::ISA = ('File::Spec::Win32');
    no warnings 'redefine';
    local *Developer::Dashboard::PathRegistry::normalize_home = sub { return $_[-1] };
    $ENV{HOME} = 'C:';
    is( Developer::Dashboard::Folder::home(), 'C:',
        'Folder reads the same bare-drive HOME as central intake' );
    my @helper_roots = Developer::Dashboard::InternalCLI::_home_private_cli_root_candidates();
    is_deeply( \@helper_roots,
        [ 'C:.developer-dashboard\\cli\\dd', 'C:.developer-dashboard\\cli' ],
        'InternalCLI helper candidates stay under the drive-relative home' );
}

my $entrypoint = _read_source('bin/d2');
ok( $entrypoint =~ /_resolved_home_from_env\s*\(/,
    'd2 routes HOME and USERPROFILE through the shared intake normalizer' );
ok( $entrypoint =~ /\$ENV\{HOME\}\s*=\s*\$intake_home/,
    'd2 writes normalized intake back to HOME for hook-key consumers' );
my ($hook_key_source) = $entrypoint =~ /(sub _command_hook_result_key\s*\{.*?^\})/ms;
die 'Unable to locate d2 command-hook result-key seam' if !defined $hook_key_source;
$hook_key_source =~ s/\Asub _command_hook_result_key/sub/;
my $d2_command_hook_result_key = eval $hook_key_source;
die "Unable to compile d2 command-hook result-key seam: $@" if $@;
{
    local %ENV = %ENV;
    local @File::Spec::ISA = ('File::Spec::Win32');
    $ENV{HOME} = 'Z:\\Users\\casey';
    my $hook_path = 'Z:\\Users\\casey\\.developer-dashboard\\cli\\help.d\\same-hook';
    my $expected_key = File::Spec->abs2rel( $hook_path, $ENV{HOME} );
    is( $d2_command_hook_result_key->($hook_path), $expected_key,
        'd2 command-hook result keys are relative to the normalized bare-drive home' );
}
_native_windows_scratch_drive_pins($d2_command_hook_result_key);

my @intake_definitions = $registry_source =~ /\bsub\s+normalize_home\b/g;
is( scalar @intake_definitions, 1, 'source census finds exactly one bare-drive intake normalizer' );
my @join_definitions = $registry_source =~ /\bsub\s+home_path\b/g;
is( scalar @join_definitions, 1, 'source census finds exactly one shared home-join helper' );
my ($existing_layer_source) = $registry_source =~ /(sub _existing_layer_dirs_for\s*\{.*?^\})/ms;
like( $existing_layer_source || '', qr/\$self->home_path/,
    'runtime-layer lookup uses the shared home join for the home parent' );

my $home_path = $registry->can('home_path');
{
    local @File::Spec::ISA = ('File::Spec::Win32');
    is( $home_path ? $home_path->( $registry, 'config' ) : undef, 'C:config',
        'shared home join keeps a bare-drive child drive-relative' );
    is( $home_path ? $home_path->( $registry, 'projects', 'src' ) : undef, 'C:projects\\src',
        'shared home join handles multiple relative components without rooting the drive' );
    my $drive_relative_home = Developer::Dashboard::PathRegistry->new( home => 'C:Users' );
    is( $drive_relative_home->home_path( { parent_levels => 1 } ), 'C:',
        'one lexical parent of a drive-relative home reaches its drive-relative current directory' );
    is( $drive_relative_home->home_path( { parent_levels => 2 } ), 'C:..',
        'further lexical parents stay drive-relative instead of becoming a drive root' );
    is( $drive_relative_home->home_path( { parent_levels => 1, literal_suffix => 'cache' } ), 'C:cache',
        'a literal suffix stays drive-relative after the parent reaches the drive current directory' );
    SKIP: {
        skip 'lexical drive-relative filesystem names are unavailable on native Windows', 1 if $^O eq 'MSWin32';
        my $old_cwd = getcwd();
        chdir $sandbox or die "Unable to enter runtime-layer sandbox $sandbox: $!";
        make_path('C:.developer-dashboard');
        my $other_drive_paths = Developer::Dashboard::PathRegistry->new( home => 'D:Users\casey' );
        is_deeply( [ $other_drive_paths->_existing_layer_dirs_for('C:') ], ['C:.developer-dashboard'],
            'runtime-layer lookup keeps a bare-drive parent drive-relative when it differs from home' );
        chdir $old_cwd or die "Unable to restore working directory $old_cwd: $!";
    }
}
{
    local @File::Spec::ISA = ('File::Spec::Unix');
    my $relative_home = Developer::Dashboard::PathRegistry->new( home => 'relative/home' );
    is( $relative_home->home_path( { parent_levels => 1 } ), 'relative',
        'one lexical parent of a relative home removes its final component' );
    is( $relative_home->home_path( { parent_levels => 2 } ), '.',
        'two lexical parents of a relative home reach the current directory' );
    is( $relative_home->home_path( { parent_levels => 3 } ), '..',
        'further lexical parents of a relative home retain the unresolved parent' );
}

# _behavioral_path_pins()
# Exercises lexical home-path behavior across named production seats on every host.
# Input: none; uses the already-created temporary POSIX sandbox for a SkillDispatcher pin.
# Output: emits Test::More assertions and returns no meaningful value.
sub _behavioral_path_pins {
    no warnings 'redefine';
    local *Developer::Dashboard::PathRegistry::normalize_home = sub { return $_[-1] };
    my $home = 'C:';
    local @File::Spec::ISA = ('File::Spec::Win32');
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );

    my $skills = Developer::Dashboard::SkillManager->new( paths => $paths );
    is( $skills->_shared_perl_root, 'C:perl5',
        'SkillManager shared perl5 root stays drive-relative' );
    my $config = Developer::Dashboard::Config->for_path_config($paths);
    is( $config->_expand_config_path('$HOME/config'), 'C:config',
        'Config $HOME expansion keeps a bare-drive child drive-relative' );
    is( $config->_expand_config_path('~/config'), 'C:config',
        'Config tilde expansion keeps a bare-drive child drive-relative' );
    is_deeply( $config->_expand_path_aliases( { fixture => '~/config' } ), { fixture => 'C:config' },
        'Config path aliases expand through the same drive-relative home' );

    {
        local %ENV = %ENV;
        local $ENV{HOME} = 'C:';
        is( Developer::Dashboard::EnvLoader->_expand_env_value(
                value => '~/env-file', file => 'fixture', line_no => 1 ), 'C:env-file',
            'EnvLoader tilde expansion keeps a bare-drive child drive-relative' );
        is( Developer::Dashboard::EnvLoader->_expand_env_value(
                value => '$HOME/env-file', file => 'fixture', line_no => 1 ), 'C:env-file',
            'EnvLoader HOME expansion keeps a bare-drive child drive-relative' );
    }
    ok( Developer::Dashboard::EnvLoader->_is_home_runtime_layer( $paths, $paths->home_runtime_path ),
        'EnvLoader recognises the runtime layer selected for a bare-drive home' );
    ok( !Developer::Dashboard::EnvLoader->_is_home_runtime_layer(
            $paths, File::Spec->catdir( 'C:', 'other', '.developer-dashboard' ) ),
        'EnvLoader does not classify a non-home runtime layer as home' );

    {
        local %ENV = %ENV;
        local $ENV{HOME} = 'C:';
        no warnings 'redefine';
        local *Developer::Dashboard::PathRegistry::runtime_roots = sub { return () };
        local *Developer::Dashboard::PathRegistry::dashboards_roots = sub { return () };
        my $page_store = bless { paths => $paths }, 'Developer::Dashboard::PageStore';
        my $app = bless { pages => $page_store }, 'Developer::Dashboard::Web::App';
        my @static_roots = $app->_static_file_roots('js');
        ok( grep( { $_ eq 'C:.developer-dashboard\\dashboard\\public\\js' } @static_roots ),
            'Web/App public static root is built beneath the drive-relative home without creating roots' );
    }

    {
        local %ENV = %ENV;
        local $Developer::Dashboard::Folder::PATHS;
        SKIP: {
            skip 'controlled drive-relative filesystem names are lexical-only off Windows', 2 if $^O eq 'MSWin32';
            my $old_cwd = getcwd();
            chdir $sandbox or die "Unable to enter lexical Folder sandbox $sandbox: $!";
            make_path(qw(C:projects C:src C:work));
            $ENV{HOME} = 'C:';
            my $folder_paths = Developer::Dashboard::Folder::_paths_obj();
            is( Developer::Dashboard::Folder::home(), 'C:', 'Folder home accessor returns the shared raw intake value' );
            is_deeply( [ $folder_paths->workspace_roots ], [qw(C:projects C:src C:work)],
                'Folder workspace discovery uses controlled drive-relative children and never a drive-root join' );
            chdir $old_cwd or die "Unable to restore working directory $old_cwd: $!";
        }
    }

    {
        local $ENV{JAVA_HOME};
        local $ENV{JDK_HOME};
        no warnings 'redefine';
        local *Developer::Dashboard::CLI::OpenFileJavaSource::_unique_existing_dirs = sub { return @_ };
        my @java_roots = Developer::Dashboard::CLI::OpenFileJavaSource::_java_source_archive_roots(
            paths => $paths, roots => [],
        );
        is_deeply( \@java_roots, [ 'C:.m2\\repository', 'C:.gradle\\caches' ],
            'Java home candidates stay drive-relative on a lexical-only host' );
    }
}

# _native_windows_scratch_drive_pins()
# Exercises native Windows drive-relative filesystem and ACL behavior in an isolated SUBST fixture.
# Input: command-hook key coderef extracted from bin/d2; uses the current OS to decide whether native assertions can run.
# Output: emits Test::More assertions, with named skips off Windows or when SUBST is unavailable.
sub _native_windows_scratch_drive_pins {
    my ($hook_key_sub) = @_;
    SKIP: {
        skip 'native drive IO is only exercised on Windows; File::Spec lexical pins run on other hosts', 47
          if $^O ne 'MSWin32';

        my $old_cwd = getcwd();
        my $scratch = tempdir( 'issue784-XXXXXX', TMPDIR => 1, CLEANUP => 0 );
        my ( $drive, $mapped );
        for my $letter ( reverse 'D' .. 'Z' ) {
            next if -e "$letter:\\";
            my $status = system( 'subst', "$letter:", $scratch );
            next if $status != 0;
            $drive = $letter;
            $mapped = 1;
            last;
        }
        if ( !$mapped ) {
            remove_tree($scratch);
            skip 'no unused drive letter could be mapped with the native subst command', 47;
        }
        ( $ISSUE784_SUBST_DRIVE, $ISSUE784_SUBST_SCRATCH, $ISSUE784_SUBST_ORIGINAL_CWD ) =
          ( $drive, $scratch, $old_cwd );

        my $root = "$drive:\\";
        my $current = File::Spec->catdir( $root, 'Users', 'casey' );
        make_path( $current, File::Spec->catdir( $root, 'config' ), File::Spec->catdir( $root, 'cli' ) );
        my $config_canary = File::Spec->catfile( $root, 'config', 'canary.txt' );
        my $cli_canary = File::Spec->catfile( $root, 'cli', 'canary.txt' );
        my $bashrc_canary = File::Spec->catfile( $root, '.bashrc' );
        _write_file( $config_canary, "config-root-canary\n" );
        _write_file( $cli_canary, "cli-root-canary\n" );
        my $bashrc_contents = "case \$- in\n    *i*) ;;\n    *) return;;\nesac\neval \"\$(\"$drive:\\perl5\\bin\\d2\" shell bash)\"\n";
        _write_file( $bashrc_canary, $bashrc_contents );

        chdir $current or die "Cannot enter scratch per-drive current directory $current: $!";
        my $drive_cwd = File::Spec->rel2abs("$drive:");
        ok( defined($drive_cwd) && index( lc($drive_cwd), lc($current) ) == 0,
            'SUBST drive current directory is inside the temporary Users/casey fixture' );

        {
            local %ENV = %ENV;
            $ENV{HOME} = "$drive:";
            $ENV{USERPROFILE} = File::Spec->catdir( $root, 'Users', 'wrong-profile' );
            my $resolved = Developer::Dashboard::PathRegistry::_resolved_home_from_env();
            is( $resolved, $current, 'bare HOME normalises to the mapped drive current directory' );
            delete $ENV{HOME};
            $ENV{USERPROFILE} = "$drive:";
            is( Developer::Dashboard::PathRegistry::_resolved_home_from_env(), $current,
                'bare USERPROFILE fallback normalises to the mapped drive current directory' );
            delete $ENV{HOME};
            delete $ENV{USERPROFILE};
            $ENV{HOMEDRIVE} = "$drive:";
            $ENV{HOMEPATH} = '.';
            is( Developer::Dashboard::PathRegistry::_resolved_home_from_env(), $root,
                'HOMEDRIVE plus dot HOMEPATH normalises to mapped drive root' );
            $ENV{HOMEPATH} = '\\Users\\casey';
            is( Developer::Dashboard::PathRegistry::_resolved_home_from_env(),
                File::Spec->catdir( $root, 'Users', 'casey' ),
                'HOMEDRIVE plus rooted HOMEPATH normalises beneath mapped drive' );
            $ENV{HOME} = "$drive:";
            $ENV{USERPROFILE} = File::Spec->catdir( $root, 'Users', 'wrong-profile' );
            my $hook_path = File::Spec->catfile( $current, '.developer-dashboard', 'cli', 'help.d', 'same-hook' );
            my $normalized_hook_key = File::Spec->abs2rel( $hook_path, $current );
            is( $hook_key_sub->($hook_path), $normalized_hook_key,
                'native drive-relative hook base resolves to the same mapped per-drive current directory' );
            $ENV{HOME} = $resolved;
            is( $hook_key_sub->($hook_path),
                $normalized_hook_key,
                'native d2 command-hook key uses normalized per-drive HOME' );
            $ENV{HOME} = "$drive:";
            my $paths = Developer::Dashboard::PathRegistry->new( home => $resolved );

            my $alias_layer = File::Spec->catdir( $current, '.d2' );
            make_path($alias_layer);
            my $alias_paths = Developer::Dashboard::PathRegistry->new( home => $resolved );
            is( $alias_paths->home_runtime_path, $alias_layer,
                'native scratch drive selects the existing alias runtime layer when canonical is absent' );

            my $home_layer = File::Spec->catdir( $current, '.developer-dashboard' );
            make_path($home_layer);
            my $canonical_paths = Developer::Dashboard::PathRegistry->new( home => $resolved );
            is( $canonical_paths->home_runtime_path, $home_layer,
                'native scratch drive selects the canonical runtime layer when both names exist' );
            is_deeply( [ $canonical_paths->_existing_layer_dirs_for("$drive:") ],
                [ "$drive:.developer-dashboard", "$drive:.d2" ],
                'native runtime-layer discovery returns both names under the per-drive current directory' );

            is_deeply( [ $paths->_existing_layer_dirs_for("$drive:") ],
                [ "$drive:.developer-dashboard", "$drive:.d2" ],
                'runtime-layer lookup finds a distinct bare-drive parent under its per-drive current directory' );

            my @helper_candidates = Developer::Dashboard::InternalCLI::_home_private_cli_root_candidates();
            is_deeply( \@helper_candidates,
                [ File::Spec->catdir( $current, '.developer-dashboard', 'cli', 'dd' ),
                  File::Spec->catdir( $current, '.developer-dashboard', 'cli' ) ],
                'InternalCLI helper source candidates remain under normalized per-drive home' );
            my $drive_root_helper = File::Spec->catdir( $root, '.developer-dashboard', 'cli', 'dd' );
            make_path($drive_root_helper);
            _write_file( File::Spec->catfile( $drive_root_helper, '_dashboard-core' ), "root-only fixture\n" );
            my @shared_candidates = Developer::Dashboard::InternalCLI::_shared_private_cli_root_candidates();
            ok( Developer::Dashboard::InternalCLI::_private_cli_root_has_dashboard_core($drive_root_helper)
                  && !grep( { lc($_) eq lc($drive_root_helper) } @shared_candidates ),
                'InternalCLI does not adopt a helper planted only at mapped drive root' );
            {
                no warnings 'redefine';
                local *Developer::Dashboard::InternalCLI::_repo_private_cli_root = sub { return '' };
                local *Developer::Dashboard::InternalCLI::_repo_private_cli_root_candidates = sub { return () };
                local *Developer::Dashboard::InternalCLI::_module_source_looks_like_blib_build = sub { return 0 };
                local *Developer::Dashboard::InternalCLI::dist_dir = sub { return undef };
                local *Developer::Dashboard::InternalCLI::_module_install_lib_root = sub { return undef };
                my $resolved_helper = Developer::Dashboard::InternalCLI::_helper_asset_path('_dashboard-core');
                my $normalized_helper = File::Spec->catfile(
                    $current, '.developer-dashboard', 'cli', 'dd', '_dashboard-core' );
                is( lc($resolved_helper), lc($normalized_helper),
                    'InternalCLI helper resolver falls back to normalized-home helper path' );
                isnt( lc($resolved_helper), lc( File::Spec->catfile( $drive_root_helper, '_dashboard-core' ) ),
                    'InternalCLI helper resolver never returns the root-only helper' );
            }

            my $config = Developer::Dashboard::Config->for_path_config($paths);
            is( $config->_expand_config_path('$HOME/config'), File::Spec->catdir( $current, 'config' ),
                'Config $HOME expansion uses normalized bare-drive home' );
            is( $config->_expand_config_path('~/config'), File::Spec->catdir( $current, 'config' ),
                'Config tilde expansion uses normalized bare-drive home' );
            is_deeply( $config->_expand_path_aliases( { fixture => '~/config' } ),
                { fixture => File::Spec->catdir( $current, 'config' ) },
                'Config path aliases use normalized bare-drive home' );

            is( Developer::Dashboard::EnvLoader->_expand_env_value(
                    value => '~/env-file', file => 'fixture', line_no => 1 ),
                File::Spec->catfile( $current, 'env-file' ),
                'EnvLoader tilde expansion uses normalized bare-drive HOME' );
            is( Developer::Dashboard::EnvLoader->_expand_env_value(
                    value => '$HOME/env-file', file => 'fixture', line_no => 1 ),
                File::Spec->catfile( $current, 'env-file' ),
                'EnvLoader HOME expansion uses normalized bare-drive HOME' );
            ok( Developer::Dashboard::EnvLoader->_is_home_runtime_layer(
                    $paths, File::Spec->catdir( $current, '.developer-dashboard' ) ),
                'EnvLoader recognises normalized bare-drive home runtime layer' );
            ok( !Developer::Dashboard::EnvLoader->_is_home_runtime_layer(
                    $paths, File::Spec->catdir( $current, 'projects', '.developer-dashboard' ) ),
                'EnvLoader does not classify a project runtime layer as home' );

            make_path( map { File::Spec->catdir( $current, $_ ) } qw(projects src work) );
            {
                local $Developer::Dashboard::Folder::PATHS;
                my $folder_paths = Developer::Dashboard::Folder::_paths_obj();
                is( Developer::Dashboard::Folder::home(), $current,
                    'Folder home read is normalized to per-drive current directory' );
                is_deeply( [ $folder_paths->workspace_roots ],
                    [ map { File::Spec->catdir( $current, $_ ) } qw(projects src work) ],
                    'Folder workspace roots are under normalized per-drive current home' );
            }

            my $source_lib = File::Spec->catdir( $current, 'perl5', 'lib' );
            my $source_bin = File::Spec->catdir( $current, 'perl5', 'bin' );
            my $shared_perl_lib = File::Spec->catdir( $current, 'perl5', 'lib', 'perl5' );
            make_path( $source_lib, $source_bin, $shared_perl_lib );
            my $skill_manager = Developer::Dashboard::SkillManager->new( paths => $paths );
            my $skill_dispatcher = bless { manager => $skill_manager }, 'Developer::Dashboard::SkillDispatcher';
            my %native_skill_env = $skill_dispatcher->skill_env(
                skill_name => 'fixture',
                skill_path => File::Spec->catdir( $current, 'fixture-skill' ),
                command    => 'probe',
            );
            my $native_skill_lib = File::Spec->catdir( $shared_perl_lib );
            like( $native_skill_env{PERL5LIB} || '',
                qr/(?:\A|\Q$Config::Config{path_sep}\E)\Q$native_skill_lib\E(?:\Q$Config::Config{path_sep}\E|\z)/,
                'SkillDispatcher includes the per-drive shared library using the execution platform separator' );
            _write_file( File::Spec->catfile( $source_lib, 'marker.pm' ), "1;\n" );
            _write_file( File::Spec->catfile( $source_bin, 'marker-tool' ), "fixture\n" );
            my $source_output = '';
            is( Developer::Dashboard::CLI::Source::run_source_command(
                    command => 'source', args => ['--files'], home => "$drive:", out => \$source_output,
                ), 0, 'source listing succeeds with bare-drive HOME' );
            like( _normalise_windows_path_for_compare($source_output),
                qr/\Q@{[_normalise_windows_path_for_compare(File::Spec->catfile($current, 'perl5', 'lib', 'marker.pm'))]}\E/i,
                'source listing resolves the shared perl5 tree beneath per-drive current home' );

            my $m2_root = File::Spec->catdir( $current, '.m2', 'repository' );
            my $gradle_root = File::Spec->catdir( $current, '.gradle', 'caches' );
            make_path( $m2_root, $gradle_root );
            my @java_roots;
            {
                local $ENV{JAVA_HOME};
                local $ENV{JDK_HOME};
                @java_roots = Developer::Dashboard::CLI::OpenFileJavaSource::_java_source_archive_roots(
                    paths => $paths, roots => [],
                );
            }
            is_deeply( \@java_roots, [ $m2_root, $gradle_root ],
                'Java source lookup uses .m2 and .gradle beneath per-drive current home' );

            my $open_paths = Developer::Dashboard::CLI::OpenFile::build_path_registry();
            is_deeply( [ $open_paths->workspace_roots ],
                [ map { File::Spec->catdir( $current, $_ ) } qw(projects src work) ],
                'open-file workspace roots are under normalized per-drive current home' );
            my $watcher_paths = Developer::Dashboard::RuntimeManager->_web_lifetime_owner_watcher_paths();
            is_deeply( [ $watcher_paths->workspace_roots ],
                [ map { File::Spec->catdir( $current, $_ ) } qw(projects src work) ],
                'runtime owner watcher workspace roots are under normalized per-drive current home' );

            my $page_store = Developer::Dashboard::PageStore->new( paths => $paths );
            my $app = bless { pages => $page_store }, 'Developer::Dashboard::Web::App';
            my @static_roots = $app->_static_file_roots('js');
            ok( grep( { $_ eq File::Spec->catdir( $current, '.developer-dashboard', 'dashboard', 'public', 'js' ) }
                    @static_roots ),
                'Web/App public static root is beneath normalized per-drive current home' );
            ok( !grep( { lc($_) eq lc( File::Spec->catdir( $root, '.developer-dashboard', 'dashboard', 'public', 'js' ) ) }
                    @static_roots ),
                'Web/App static roots exclude the mapped drive-root HOME candidate' );

            my $config_root = File::Spec->catdir( $root, 'config' );
            my $cli_root = File::Spec->catdir( $root, 'cli' );
            my $bashrc_root = File::Spec->catfile( $root, '.bashrc' );
            _grant_scratch_acl( $config_root, '(OI)(CI)RX' );
            _grant_scratch_acl( $cli_root, '(OI)(CI)RX' );
            _grant_scratch_acl( $config_canary, '(RX)' );
            _grant_scratch_acl( $cli_canary, '(RX)' );
            my $config_dir_aces_before = Developer::Dashboard::Platform::_windows_icacls_aces($config_root);
            my $cli_dir_aces_before = Developer::Dashboard::Platform::_windows_icacls_aces($cli_root);
            my $config_file_aces_before = Developer::Dashboard::Platform::_windows_icacls_aces($config_canary);
            my $cli_file_aces_before = Developer::Dashboard::Platform::_windows_icacls_aces($cli_canary);
            ok( defined($config_dir_aces_before) && !Developer::Dashboard::Platform::windows_acl_is_owner_only($config_root),
                'config root fixture has a readable, non-owner-only DACL before doctor runs' );
            ok( defined($cli_dir_aces_before) && !Developer::Dashboard::Platform::windows_acl_is_owner_only($cli_root),
                'cli root fixture has a readable, non-owner-only DACL before doctor runs' );
            ok( defined($config_file_aces_before) && !Developer::Dashboard::Platform::windows_acl_is_owner_only($config_canary),
                'config canary fixture has a readable, non-owner-only DACL before doctor runs' );
            ok( defined($cli_file_aces_before) && !Developer::Dashboard::Platform::windows_acl_is_owner_only($cli_canary),
                'cli canary fixture has a readable, non-owner-only DACL before doctor runs' );
            local $ENV{DD_TEST_MODE} = undef;
            my $doctor = Developer::Dashboard::Doctor->new( paths => $paths );
            my @root_reports = $doctor->_audit_roots( fix => 1 );
            my %reports_by_label = map { $_->{label} => $_ } @root_reports;
            is( lc( $reports_by_label{legacy_config}{path} || '' ), lc( File::Spec->catdir( $current, 'config' ) ),
                'doctor legacy config report selects normalized home, away from mapped drive-root config' );
            is( lc( $reports_by_label{legacy_cli}{path} || '' ), lc( File::Spec->catdir( $current, 'cli' ) ),
                'doctor legacy cli report selects normalized home, away from mapped drive-root cli' );
            is_deeply( Developer::Dashboard::Platform::_windows_icacls_aces($config_root), $config_dir_aces_before,
                'doctor fix leaves mapped drive-root config DACL unchanged' );
            is_deeply( Developer::Dashboard::Platform::_windows_icacls_aces($cli_root), $cli_dir_aces_before,
                'doctor fix leaves mapped drive-root cli DACL unchanged' );
            is_deeply( Developer::Dashboard::Platform::_windows_icacls_aces($config_canary), $config_file_aces_before,
                'doctor fix leaves mapped drive-root config canary DACL unchanged' );
            is_deeply( Developer::Dashboard::Platform::_windows_icacls_aces($cli_canary), $cli_file_aces_before,
                'doctor fix leaves mapped drive-root cli canary DACL unchanged' );
            is( _read_file($config_canary), "config-root-canary\n",
                'doctor fix leaves mapped drive-root config canary content unchanged' );
            is( _read_file($cli_canary), "cli-root-canary\n",
                'doctor fix leaves mapped drive-root cli canary content unchanged' );
            my @bashrc_issues = $doctor->_shell_bootstrap_issues( fix => 1 );
            ok( !grep( { lc( $_->{path} || '' ) eq lc($bashrc_root) } @bashrc_issues ),
                'doctor shell bootstrap fix does not select mapped drive-root bashrc' );
            is( _read_file($bashrc_canary), $bashrc_contents,
                'doctor shell bootstrap leaves mapped drive-root bashrc unchanged' );

            my $skills = Developer::Dashboard::SkillManager->new( paths => $paths );
            my $skill_root = File::Spec->catdir( $current, 'fixture-skill' );
            make_path($skill_root);
            _write_file( File::Spec->catfile( $skill_root, 'package.json' ),
                '{"dependencies":{"fixture-package":"1.0.0"}}' );
            local *Developer::Dashboard::SkillManager::_run_streaming_command = sub {
                my ( $self, %args ) = @_;
                my $modules = File::Spec->catdir( $args{cwd}, 'node_modules', 'fixture-package' );
                make_path($modules);
                _write_file( File::Spec->catfile( $modules, 'index.js' ), "fixture\n" );
                return { stdout => '', stderr => '', exit => 0, timed_out => 0 };
            };
            is( $skills->_shared_perl_root, File::Spec->catdir( $current, 'perl5' ),
                'SkillManager perl5 root follows normalized per-drive home' );
            my $install = $skills->_install_skill_package_json($skill_root);
            ok( $install->{success}
                  && -f File::Spec->catfile( $current, 'node_modules', 'fixture-package', 'index.js' ),
                'SkillManager installs mocked node_modules beneath normalized per-drive home' );

            make_path( File::Spec->catdir( $current, 'perl5', 'lib', 'perl5' ) );
            my $dispatcher = Developer::Dashboard::SkillDispatcher->new( manager => $skills );
            my %skill_env = $dispatcher->skill_env(
                skill_name => 'fixture', skill_path => $skill_root, command => 'probe',
            );
            like( $skill_env{PERL5LIB} || '', qr/\Q@{[File::Spec->catdir($current, 'perl5', 'lib', 'perl5')]}\E/,
                'SkillDispatcher uses normalized home perl5 lookup' );
        }

        _cleanup_subst_drive();
    }
}

# _write_file($path, $contents)
# Writes fixture bytes to one path without text-mode translation.
# Input: destination path string and contents string.
# Output: none; dies with the failing path when open, write, or close fails.
sub _write_file {
    my ( $path, $contents ) = @_;
    open my $fh, '>:raw', $path or die "Cannot write fixture $path: $!";
    print {$fh} $contents or die "Cannot write fixture $path: $!";
    close $fh or die "Cannot close fixture $path: $!";
    return;
}

# _grant_scratch_acl($path, $rights)
# Grants the scratch fixture's Everyone SID the requested explicit read rights.
# Input: scratch path string and icacls rights expression.
# Output: none; dies with the icacls status when the ACL update fails.
sub _grant_scratch_acl {
    my ( $path, $rights ) = @_;
    my $sid = '*S-1-1-0:' . $rights;
    my $status = system( 'icacls', $path, '/grant', $sid );
    die "Unable to prepare broad ACL for scratch fixture $path (icacls status $status)\n"
      if $status != 0;
    return;
}

# _cleanup_subst_drive(%args)
# Restores cwd, removes the temporary SUBST mapping, and deletes its scratch directory.
# Input: optional quiet boolean controlling whether cleanup errors warn or die.
# Output: none; reports cleanup errors visibly and clears fixture state after success.
sub _cleanup_subst_drive {
    my (%args) = @_;
    return if !defined $ISSUE784_SUBST_DRIVE && !defined $ISSUE784_SUBST_SCRATCH;
    my @errors;
    if ( defined $ISSUE784_SUBST_ORIGINAL_CWD && !chdir $ISSUE784_SUBST_ORIGINAL_CWD ) {
        push @errors, "Cannot restore original cwd $ISSUE784_SUBST_ORIGINAL_CWD: $!";
    }
    if ( defined $ISSUE784_SUBST_DRIVE ) {
        my $status = system( 'subst', "$ISSUE784_SUBST_DRIVE:", '/D' );
        push @errors, "Cannot remove temporary SUBST drive $ISSUE784_SUBST_DRIVE: status $status" if $status != 0;
        $ISSUE784_SUBST_DRIVE = undef if $status == 0;
    }
    if ( defined $ISSUE784_SUBST_SCRATCH && !defined $ISSUE784_SUBST_DRIVE ) {
        my $remove_errors;
        remove_tree( $ISSUE784_SUBST_SCRATCH, { error => \$remove_errors } );
        if ( $remove_errors && @{$remove_errors} ) {
            push @errors, 'Cannot remove scratch fixture: ' . join( ', ', map { %$_ } @{$remove_errors} );
        }
        else {
            $ISSUE784_SUBST_SCRATCH = undef;
            $ISSUE784_SUBST_ORIGINAL_CWD = undef;
        }
    }
    if (@errors) {
        my $message = join( "; ", @errors ) . "\n";
        die $message if !$args{quiet};
        warn $message;
    }
    return;
}

# _read_file($path)
# Reads fixture contents as raw bytes for exact preservation comparisons.
# Input: file path string.
# Output: complete file contents; dies with the path when open or close fails.
sub _read_file {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "Cannot read fixture $path: $!";
    local $/;
    my $contents = <$fh>;
    close $fh or die "Cannot close fixture $path: $!";
    return $contents;
}

# _normalise_windows_path_for_compare($text)
# Converts Windows path separators to a common spelling for case-insensitive path assertions.
# Input: path text or command output containing paths.
# Output: input text with backslashes converted to forward slashes.
sub _normalise_windows_path_for_compare {
    my ($text) = @_;
    $text //= '';
    $text =~ tr{\\}{/};
    return $text;
}

done_testing();

# _read_source($relative_path)
# Reads one repository source or workflow file for structural assertions.
# Input: repository-relative path under bin/, lib/, or .github/workflows/.
# Output: complete source text; dies with the resolved path when open or close fails.
sub _read_source {
    my ($relative_path) = @_;
    my $path = $relative_path =~ m{\A(?:bin|lib)/|\A\.github/workflows/}
      ? File::Spec->catfile( split m{/}, $relative_path )
      : File::Spec->catfile( 'lib', split m{/}, $relative_path );
    open my $fh, '<:raw', $path or die "Cannot read $path: $!";
    local $/;
    my $source = <$fh>;
    close $fh or die "Cannot close $path: $!";
    return $source;
}

__END__

=head1 NAME

t/1282-issue784-bare-drive-home.t - bare-drive home intake and seat regression pins

=head1 WHAT IT IS

This ticket-specific test pins the lexical path behavior required when a Windows home is supplied as a bare drive such as C<C:>. It also checks representative production path construction and verifies that the doctor fix path does not target a safe drive-root canary fixture.

=head1 WHAT IT IS FOR

Issue 784 covers the gap between bare-drive intake and the runtime layer fixed by Issue 722. The test catches drive-root joins, divergent home seats, and a doctor audit that would select a root-level config canary.

=head1 WHY IT EXISTS

A bare drive is drive-relative on Windows. Inserting a separator after it changes its meaning to the drive root. The runtime, doctor and other named home seats must share one intake normalizer and one home-join helper so the drive-relative meaning stays consistent.

=head1 WHEN TO USE IT

Run this file while changing home intake, home path joins, doctor legacy roots, or any Issue 784 named home seat. Its Win32 lexical checks run on any host. The safe canary uses a temporary directory and does not alter a real drive ACL.

=head1 HOW TO USE IT

From the repository root, run:

  prove -lv t/1282-issue784-bare-drive-home.t

The lexical pins run on every host. The Windows-only IO section uses a temporary directory mapped through C<subst> to an unused drive letter, enters a per-drive current directory under that mapping, and then uses the bare drive as HOME. It verifies the mapping resolves the current directory inside the fixture before creating any canaries. It also checks HOMEDRIVE with dot and rooted HOMEPATH values, pins the d2 command-hook key against the raw and normalized HOME values, and rejects a helper planted only at the mapped drive root through both candidate enumeration and the asset resolver. If the test is not running on Windows, its 47 native assertions have a named skip. If no unused letter can be mapped with C<subst>, the same assertions are skipped with that explicit reason.


The Windows fixture also verifies Config aliases and EnvLoader expansion/runtime-layer behavior with C<HOME> set to the bare mapped drive. Web/App must include the normalized home static root and exclude the mapped drive-root candidate. The fixture gives config and cli canary trees a broad Everyone read ACL with list-form C<icacls> calls, verifies the DACL is readable and not owner-only, and snapshots parsed ACE arrays returned by C<Developer::Dashboard::Platform::_windows_icacls_aces>. It runs the narrow doctor audit and shell-bootstrap fix seams, then compares DACL entries and canary bytes. It does not call full C<Doctor::run(fix =E<gt> 1)>, which could stage other managed files. A cleanup guard restores the original working directory, removes the SUBST mapping, and deletes the temporary directory even if a fixture assertion or IO operation dies.

=head1 WHAT USES IT

The test reads and invokes Developer::Dashboard::PathRegistry, Doctor, SkillManager, SkillDispatcher, InternalCLI, Web::App, Folder, CLI::Source, CLI::OpenFile, CLI::OpenFileJavaSource, Config, RuntimeManager, and EnvLoader. It also pins the dedicated native workflow's runner matrix and focused test command. The d2 entrypoint normalization pin is a source census because no isolated subprocess seam is used here. It uses Perl's File::Spec::Win32 for lexical path checks and a native Windows scratch drive for filesystem and ACL behavior. No Windows operating system is emulated.

=head1 EXAMPLES

Run only the Issue 784 pins:

  prove -lv t/1282-issue784-bare-drive-home.t

Run the verbose file after a targeted change to inspect each lexical result:

  prove -lv t/1282-issue784-bare-drive-home.t

=cut
