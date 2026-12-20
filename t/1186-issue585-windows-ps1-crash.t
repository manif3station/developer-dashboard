use strict;
use warnings;
use utf8;

# Issue 585: the C ps1 engine crashed on Windows with an access
# violation before printing anything. The proven cause is a struct
# size mismatch at the XS seam: Ps1Engine.h is included after
# perl.h and XSUB.h, XSUB.h redefines stat and lstat to
# PerlLIO_stat, and that fills Perl's Stat_t - 64 bytes on Windows -
# while the engine passed plain struct stat, 48 bytes there. The
# first stat call smashed the stack, deterministically, at the same
# fault offset twice. Linux never showed it because there Stat_t
# is struct stat. The Windows C ps1 path had simply never been
# judged: t/1104's first Windows run found it, its compact cells
# empty and one absence cell passing vacuously on an empty line.
#
# These pins drive the compiled C engine through the staged helper
# on every leg, with no platform skips, and capture exit code,
# signal, stdout and stderr separately. Every render cell asserts
# the timestamp the compact line always carries, never absence
# alone, so a process that dies before printing fails here rather
# than passing by emptiness. Hostile inputs - malformed JSON, a
# directory where the config file belongs, a missing home, spaces
# and non-ASCII in paths - must render correctly or fail loudly
# with a named error, never crash and never empty success.

use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp ();
use IPC::Open3 ();
use Test::More;

use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";


my $REPO     = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $HELPER   = File::Spec->catfile( $REPO, 'share', 'private-cli', 'ps1' );
my $PATH_SEP = $Config::Config{path_sep};

# The stamp every mode carries: compact and extended wrap it in
# parentheses, the tmux status strip stands it bare after its
# clock glyph. One pattern judges all three.
# No inherited Developer Dashboard environment may steer this
# file: a stray state root, config root or state user from the
# caller's shell would split the fixture from the engine, or
# pass a cell on somebody else's state (Maya pin attack, 18 Dec
# 2026). Scrubbed before the fixture is built; every run scrubs
# again and applies only its named overrides.
delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };

my $STAMP = qr/\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/;

require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Config;
require Developer::Dashboard::Collector;
require Developer::Dashboard::IndicatorStore;

# _run_ps1($home, $cwd, @args)
# Runs the C ps1 helper in list form, so paths with spaces travel
# as single arguments on every platform, and returns exit code,
# signal, stdout and stderr as separate values. A crash is then a
# judged fact - nonzero or signalled, empty stdout - not a blank
# string a matcher might pass by absence.
sub _run_ps1 {
    my $overrides = ref $_[0] eq 'HASH' ? shift : {};
    my ( $home, $cwd, @args ) = @_;
    local %ENV = %ENV;
    delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
    $ENV{HOME} = $home;
    $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    $ENV{PERL5LIB} = join $PATH_SEP,
      File::Spec->catdir( $REPO, 'blib', 'lib' ),
      File::Spec->catdir( $REPO, 'blib', 'arch' ),
      File::Spec->catdir( $REPO, 'lib' ),
      ( $ENV{PERL5LIB} || '' );
    for my $k ( keys %$overrides ) {
        defined $overrides->{$k} ? ( $ENV{$k} = $overrides->{$k} ) : delete $ENV{$k};
    }
    # Stderr to a real file, never a second pipe read after stdout:
    # one huge unknown option makes the engine warn past any pipe
    # buffer (100017 bytes read live), and a parent draining stdout
    # first deadlocks against a child blocked on stderr. The '>&'
    # spelling is what makes Open3 dup the file; a bare handle
    # still gets a pipe.
    my ( $err_fh, $err_name ) = File::Temp::tempfile( UNLINK => 1 );
    binmode $err_fh, ':raw';
    my $err_dup = '>&' . fileno($err_fh);
    my $pid = IPC::Open3::open3( undef, my $out_fh, $err_dup, $^X, $HELPER, '--cwd', $cwd, @args );
    die "cannot run ps1 helper: $!" if !$pid;
    binmode $out_fh, ':raw';
    my ( $out, $err );
    { local $/; $out = <$out_fh>; }
    waitpid $pid, 0;
    my $status = $?;
    seek $err_fh, 0, 0;
    { local $/; $err = <$err_fh>; }
    $out = '' if !defined $out;
    $err = '' if !defined $err;
    utf8::decode($out) if !utf8::is_utf8($out);
    utf8::decode($err) if !utf8::is_utf8($err);
    return ( $status >> 8, $status & 127, $out, $err );
}

# _renders($label, $home, $cwd, @args)
# The correct-render judgement in one place: clean exit, no
# signal, the timestamp on stdout, nothing on stderr. Returns the
# stdout for any further cell.
sub _renders {
    my ( $label, $home, $cwd, @args ) = @_;
    my ( $rc, $sig, $out, $err ) = _run_ps1( $home, $cwd, @args );
    is( $rc,  0, "$label: exit code 0" );
    is( $sig, 0, "$label: no signal" );
    like( $out, $STAMP, "$label: the render carries its timestamp" );
    is( $err, '', "$label: stderr empty" );
    return $out;
}

sub _fresh_home {
    my ($leaf) = @_;
    my $base = File::Temp->newdir;
    my $home = defined $leaf ? File::Spec->catdir( $base, $leaf ) : "$base";
    make_path( File::Spec->catdir( $home, 'work' ) );
    return ( $base, $home, File::Spec->catdir( $home, 'work' ) );
}

# The collector fixture, staged the way t/1104 stages it: an
# init-built home, one plain collector synced and ok. Plain, not
# macmenu, so the cell stands on every leg with no skip - the
# macmenu gate is t/1104's subject, the crash is this file's.
my $fixture_home;
{
    # Own temp home, never make_home: its TempSteward daemon can
    # inherit the harness pipe on Windows and prove never sees EOF
    # (proof 1094: 65 passed, plan printed, three minute hang).
    $fixture_home = '' . File::Temp->newdir( CLEANUP => 0 );
    make_path( File::Spec->catdir( $fixture_home, 'work' ) );
    my @roots = grep { -d } map { "$fixture_home/$_" } qw(projects src work);
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $fixture_home,
        cwd             => File::Spec->catdir( $fixture_home, 'work' ),
        workspace_roots => \@roots,
        project_roots   => \@roots,
    );
    my $config = Developer::Dashboard::Config->for_path_config($paths);
    my $global = $config->load_global;
    $global->{collectors} = [
        {   name      => 'plainprobe',
            command   => 'true',
            cwd       => 'home',
            interval  => 60,
            indicator => { name => 'plainprobe', icon => 'P', label => 'PlainProbe', priority => 1 },
        }
    ];
    $config->save_global($global);
    my $collector = Developer::Dashboard::Collector->new( paths => $paths );
    $collector->mark_run_started( 'plainprobe', { last_started_at => '2026-01-01T00:00:00' } );
    $collector->mark_run_finished( 'plainprobe', exit_code => 0 );
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors( $config->collectors );
    my $rec = $store->get_indicator('plainprobe');
    $store->set_indicator( 'plainprobe', %{ $rec || {} }, status => 'ok' );
    ok( $rec, 'premise: the plain collector indicator is synced' );
}
my $fixture_cwd = File::Spec->catdir( $fixture_home, 'work' );

# 1. The cell that crashed: compact render of a real collector
# home. The composed glyph-plus-icon fragment, never a lone
# letter the fixture path could collide with.
{
    my $out = _renders( 'collector compact', $fixture_home, $fixture_cwd, '--mode', 'compact' );
    like( $out, qr/✅P/, 'collector compact: the plain collector renders' );
}

# 2. The other modes over the same home.
{
    my $out = _renders( 'collector extended', $fixture_home, $fixture_cwd, '--mode', 'extended' );
    like( $out, qr/✅P/, 'collector extended: the plain collector renders' );
    my $tmux = _renders( 'collector tmux status', $fixture_home, $fixture_cwd,
        '--mode', 'tmux-status-top', '--width', '200' );
    like( $tmux, qr/✅P/, 'collector tmux status: the plain collector renders' );
}

# 3. Spaces in the home path.
{
    my ( $base, $home, $cwd ) = _fresh_home('space home');
    my $out = _renders( 'space home', $home, $cwd, '--mode', 'compact' );
    # Visitor attack (Iris/Priya): a timestamp over an empty home
    # greens a HOME truncated at the space. The cwd folded to
    # ~/work and state created under the exact home prove it read.
    like( $out, qr{~/work}, 'space home: cwd folded against the exact home' );
    ok( -d File::Spec->catdir( $home, '.developer-dashboard' ),
        'space home: dashboard tree created under the exact path' );
}

# 4. Non-ASCII in the home path, as UTF-8 bytes on disk.
{
    my $leaf = "caf\x{e9}-home";
    utf8::encode($leaf);
    my ( $base, $home, $cwd ) = _fresh_home($leaf);
    my $out = _renders( 'non-ASCII home', $home, $cwd, '--mode', 'compact' );
    # Folded or exact, exact bytes only (CodeRabbit PR713): a
    # loose caf.{1,4} accepted a corrupted caf?-home, proven by
    # probe. ~/work stands (folding proves the home matched
    # byte for byte); unfolded must carry the staged UTF-8 leaf
    # whole.
    my $bytes = $out; utf8::encode($bytes) if utf8::is_utf8($bytes);
    my $leaf_q = quotemeta $leaf;
    like( $bytes, qr(~/work|$leaf_q/work), 'non-ASCII home: folded or exact encoded bytes, never corrupted' );
    ok( -d File::Spec->catdir( $home, '.developer-dashboard' ),
        'non-ASCII home: dashboard tree created under the exact path' );
    my $cleaf = "caf\x{e9}-work585";
    utf8::encode($cleaf);
    my $ccwd = File::Spec->catdir( $home, $cleaf );
    make_path($ccwd);
    my $cout = _renders( 'non-ASCII cwd', $home, $ccwd, '--mode', 'compact' );
    my $cbytes = $cout; utf8::encode($cbytes) if utf8::is_utf8($cbytes);
    my $cleaf_q = quotemeta $cleaf;
    like( $cbytes, qr/$cleaf_q/, 'non-ASCII cwd: exact encoded leaf on the line, never corrupted' );
}

# 5. Malformed config JSON: loud and named, never empty success.
{
    my ( $base, $home, $cwd ) = _fresh_home();
    my $config_dir = File::Spec->catdir( $home, '.developer-dashboard', 'config' );
    make_path($config_dir);
    my $file = File::Spec->catfile( $config_dir, 'config.json' );
    open my $fh, '>', $file or die $!;
    print {$fh} '{broken';
    close $fh;
    my ( $rc, $sig, $out, $err ) = _run_ps1( $home, $cwd, '--mode', 'compact' );
    isnt( $rc, 0, 'malformed config: nonzero exit, not empty success' );
    is( $sig, 0, 'malformed config: no signal' );
    like( $err, qr/decode/i,       'malformed config: stderr names the decode failure' );
    like( $err, qr/config\.json/,  'malformed config: stderr names the file' );
}

# 6. A directory where the config file belongs - the unreadable
# shape that stands on every platform, where a permission bit
# does not. Probed on Linux it renders correctly, the unreadable
# config treated as absent; the ticket allows that or a loud
# named error. What it forbids is the crash: nonzero with nothing
# said, or empty success.
{
    my ( $base, $home, $cwd ) = _fresh_home();
    make_path( File::Spec->catdir( $home, '.developer-dashboard', 'config', 'config.json' ) );
    my ( $rc, $sig, $out, $err ) = _run_ps1( $home, $cwd, '--mode', 'compact' );
    is( $sig, 0, 'directory as config: no signal' );
    ok( ( $rc == 0 && $out =~ $STAMP ) || ( $rc != 0 && $err =~ /config/i ),
        'directory as config: correct render or loud named error, never a crash' )
      or diag "rc=$rc out=[$out] err=[$err]";
    ok( !( $rc == 0 && $out eq '' ), 'directory as config: never empty success' );
}

# 7. A home directory that does not exist yet.
{
    my $base = File::Temp->newdir;
    my $cwd  = File::Spec->catdir( $base, 'work' );
    make_path($cwd);
    _renders( 'missing home', File::Spec->catdir( $base, 'not-there' ), $cwd, '--mode', 'compact' );
}

# 8. The crash was deterministic, same offset every run, so one
# green run is not the guarantee: five in a row, same shape.
{
    for my $n ( 1 .. 5 ) {
        my $out = _renders( "repeat $n", $fixture_home, $fixture_cwd, '--mode', 'compact' );
        like( $out, qr/✅P/, "repeat $n: the plain collector renders" );
    }
}

# 9. Spaces in the working directory itself.
{
    my ( $base, $home ) = _fresh_home();
    my $cwd = File::Spec->catdir( $home, 'my work dir' );
    make_path($cwd);
    my $out = _renders( 'cwd with spaces', $home, $cwd, '--mode', 'compact' );
    like( $out, qr/my work dir/, 'cwd with spaces: the directory stands on the line' );
}

# 9b. Stderr past a pipe buffer (Q, PR713): one huge unknown
# option warns whole to stderr before the render. Sequential
# pipe reads deadlock here (proven in scratch, timeout); the
# file road must return both streams whole. Windows command
# lines cap near 32767, so its cell is smaller by name.
{
    my ( $base, $home, $cwd ) = _fresh_home();
    my $n = $^O eq 'MSWin32' ? 20000 : 100000;
    my ( $rc, $sig, $out, $err ) = _run_ps1( $home, $cwd, '--' . ( 'z' x $n ) );
    is( $sig, 0, 'huge stderr: no signal' );
    like( $out, $STAMP, 'huge stderr: render still lands on stdout' );
    like( $err, qr/Unknown option: z+/, 'huge stderr: warning named' );
    ok( length($err) >= $n, "huge stderr: whole warning returned ($n+ bytes)" );
}

# 10. The tmpdir order, judged by where the state root actually
# lands: <tmpdir>/<user>/developer-dashboard/state. This was the
# second 585 fault - the engine read TMPDIR alone, Windows sets
# TEMP, so C read an empty tree and no indicator rendered. Win32
# order as implemented: TMPDIR, TEMP, TMP, first existing
# writable directory, then C:/temp, /tmp, /. The fixed fallbacks
# cannot be staged without writing to a real C:/temp, so they are
# censused in source below, named as census not behaviour.
# Output parity between the C and Perl renderers is NOT this
# file's: it is discharged to t/1081-ps1-output-battery.t and
# t/1104-ps1-macmenu-platform.t on the Windows leg, by name.
my $cell = 0;
sub _tmpdir_cell {
    my ( $label, $env, $expected, $forbidden ) = @_;
    my ( $base, $home, $cwd ) = _fresh_home();
    my $user = 'i585-' . $$ . '-' . ++$cell;
    my ( $rc, $sig, $out, $err ) = _run_ps1(
        { %$env, DD_STATE_ROOT_USER => $user },
        $home, $cwd, '--mode', 'compact' );
    is( $rc, 0, "$label: exit 0" );
    like( $out, $STAMP, "$label: renders" );
    if ( defined $expected ) {
        ok( -d File::Spec->catdir( $expected, $user, 'developer-dashboard', 'state' ),
            "$label: state root under $expected" );
    }
    for my $no (@$forbidden) {
        ok( !-e File::Spec->catdir( $no, $user ), "$label: nothing under $no" );
    }
    return $user;
}
{
    my $t = File::Temp->newdir;
    my %d = map { $_ => File::Spec->catdir( $t, $_ ) } qw(a b c);
    make_path( values %d );
    my $missing = File::Spec->catdir( $t, 'missing' );
    my $file = File::Spec->catfile( $t, 'afile' );
    open my $fh, '>', $file or die $!; close $fh;
    if ( $^O eq 'MSWin32' ) {
        _tmpdir_cell( 'win32 TMPDIR wins',
            { TMPDIR => $d{a}, TEMP => $d{b}, TMP => $d{c} }, $d{a}, [ $d{b}, $d{c} ] );
        _tmpdir_cell( 'win32 TEMP next',
            { TMPDIR => undef, TEMP => $d{b}, TMP => $d{c} }, $d{b}, [ $d{c} ] );
        _tmpdir_cell( 'win32 TMP last',
            { TMPDIR => undef, TEMP => undef, TMP => $d{c} }, $d{c}, [] );
        _tmpdir_cell( 'win32 missing TMPDIR skipped',
            { TMPDIR => $missing, TEMP => $d{b}, TMP => $d{c} }, $d{b}, [$missing] );
        _tmpdir_cell( 'win32 file TEMP skipped',
            { TMPDIR => undef, TEMP => $file, TMP => $d{c} }, $d{c}, [] );
        _tmpdir_cell( 'win32 empty TMPDIR skipped',
            { TMPDIR => '', TEMP => $d{b}, TMP => $d{c} }, $d{b}, [ $d{c} ] );
    }
    else {
        # POSIX: File::Spec->tmpdir takes TMPDIR only when it is
        # an existing directory, else /tmp. TEMP and TMP are not
        # POSIX tmpdir names and must be ignored.
        _tmpdir_cell( 'posix TMPDIR wins',
            { TMPDIR => $d{a}, TEMP => $d{b}, TMP => $d{c} }, $d{a}, [ $d{b}, $d{c} ] );
        _tmpdir_cell( 'posix no TMPDIR means /tmp',
            { TMPDIR => undef, TEMP => $d{b}, TMP => $d{c} }, '/tmp', [ $d{b}, $d{c} ] );
        _tmpdir_cell( 'posix empty TMPDIR means /tmp',
            { TMPDIR => '', TEMP => $d{b} }, '/tmp', [ $d{b} ] );
        _tmpdir_cell( 'posix missing TMPDIR rejected like File::Spec',
            { TMPDIR => $missing }, '/tmp', [$missing] );
        _tmpdir_cell( 'posix file TMPDIR rejected like File::Spec',
            { TMPDIR => $file }, '/tmp', [] );
    }
    # Writable arm (visitor attack, CodeRabbit PR713): dropping
    # access(W_OK) greens every behavioural cell above. AC5
    # forbids a Windows skip, so none stands: POSIX stages the
    # unwritable directory behaviourally (root alone cannot),
    # and the source census below, run on every leg Windows
    # included, requires access(W_OK) on the Win32 env arm, the
    # Win32 fixed arm and the POSIX arm - removal reds there.
    # A Windows behavioural cell is not claimed: whether the CRT
    # access check sees an ACL deny or a read-only directory is
    # unproven on a leg, so staging one could stage nothing the
    # check sees. Census named as census, never a skip; if a leg
    # proves the staging, the behavioural cell belongs here.
  SKIP: {
        last SKIP if $^O eq 'MSWin32';
        my $ro = File::Spec->catdir( $t, 'readonly' );
        make_path($ro);
        chmod 0555, $ro;
        skip 'unwritable TMPDIR: running as root, access cannot fail', 1 if -w $ro;
        ok( !-w $ro, 'premise: TMPDIR really unwritable' );
        _tmpdir_cell( 'posix unwritable TMPDIR rejected like File::Spec',
            { TMPDIR => $ro }, '/tmp', [$ro] );
        chmod 0755, $ro;
    }
}

# 11. Environment leakage: poisoned inherited variables must not
# steer the engine, and the caller's environment stands restored.
{
    my $t = File::Temp->newdir;
    my $poison = File::Spec->catdir( $t, 'poison-state' );
    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $poison;
    local $ENV{DEVELOPER_DASHBOARD_CONFIGS}    = File::Spec->catdir( $t, 'poison-config' );
    local $ENV{DD_STATE_ROOT_USER}             = 'poison-user';
    my %before = %ENV;
    my $out = _renders( 'poisoned env', $fixture_home, $fixture_cwd, '--mode', 'compact' );
    like( $out, qr/\x{2705}P/, 'poisoned env: the fixture collector still renders' );
    ok( !-e $poison, 'poisoned env: inherited state root never created' );
    is_deeply( \%ENV, \%before, 'poisoned env: caller environment restored whole' );
}

# 12. Git discovery stays in the named cwd (proof 1395): with
# Stat_t fixed, Windows t/1081 rendered the build checkout's own
# detached commit after [~/work], though its fixture stood under
# AppData\Local\Temp with no repository anywhere above it. The
# engine's dirname knows only the forward slash, so a backslash
# cwd has no slash at all and its parent reads as "." - the
# project walk then judges the process's own directory, the
# checkout, and prints its HEAD. A forward-slash drive path ends
# the same way: the walk climbs to the bare drive, finds no
# slash, and falls to "." again. So the segment must be absent
# for an isolated cwd in either spelling while the process
# stands in a repository, present for a repository at the cwd,
# and present for one an ancestor up - suppressing the leak
# without really climbing reds the ancestor cell.
{
    require Cwd;
    my $git_head = sub {
        my ( $root, $branch ) = @_;
        my $git = File::Spec->catdir( $root, '.git' );
        make_path($git);
        open my $fh, '>', File::Spec->catfile( $git, 'HEAD' ) or die $!;
        print {$fh} "ref: refs/heads/$branch\n";
        close $fh;
        return $git;
    };
    # Parent by splitpath, so the walk terminates at the volume
    # root itself: C:\a\b, C:\a, C:\ and stops (probed against
    # File::Spec::Win32; the old splitdir walk fell on to the
    # current drive's \ after C:\), \\srv\share\x stops at the
    # share, /a/b stops at /. Absolute directories only, which is
    # all this is called with.
    my $no_git_ancestor = sub {
        my ($dir) = @_;
        while (1) {
            return 0 if -e File::Spec->catdir( $dir, '.git' );
            my ( $vol, $dirs ) = File::Spec->splitpath( $dir, 1 );
            my @parts = File::Spec->splitdir($dirs);
            pop @parts while @parts && $parts[-1] eq '';
            return 1 if !@parts;
            pop @parts;
            pop @parts while @parts && $parts[-1] eq '';
            my $parent = File::Spec->catpath( $vol,
                @parts ? File::Spec->catdir(@parts) : File::Spec->rootdir, '' );
            return 1 if $parent eq $dir;
            $dir = $parent;
        }
    };

    my $checkout = File::Temp->newdir;
    $git_head->( "$checkout", 'leak585process' );
    ok( -f File::Spec->catfile( $checkout, '.git', 'HEAD' ),
        'git cwd: premise, the process directory is a repository' );

    # True isolation staged, never assumed (Iris attack): a CPAN
    # TMPDIR inside a checkout put a repository above the default
    # temp and the hard premise false-red the shipped file. Try
    # the default temp first, then the system temp places by
    # name; the proof legs' default temp is already clean, so the
    # cells run there. Only where no candidate is repository-free
    # do the isolated cells skip by name, never pass.
    my @keep;
    my $base;
    for my $dir ( undef, '/tmp', $ENV{TEMP}, $ENV{TMP} ) {
        next if defined $dir && !( -d $dir && -w $dir );
        my $cand = eval { defined $dir ? File::Temp->newdir( DIR => $dir ) : File::Temp->newdir };
        next if !$cand;
        push @keep, $cand;
        if ( $no_git_ancestor->("$cand") ) { $base = $cand; last }
    }
    my $isolated = defined $base;
    $base = $keep[0] if !$isolated;
    my $home = "$base";
    my $work = File::Spec->catdir( $home, 'work' );
    make_path($work);
    my $here = Cwd::getcwd();
  SKIP: {
        skip 'git cwd isolated: no repository-free temp place on this box', 13 if !$isolated;
        ok( $no_git_ancestor->($work),
            'git cwd: premise, no repository at or above the isolated cwd' );
        for my $spelling ( [ native => $work ], [ slashes => do { ( my $s = $work ) =~ s{\\}{/}g; $s } ] ) {
            chdir "$checkout" or die "chdir checkout: $!";
            my $out = _renders( "git cwd $spelling->[0]", $home, $spelling->[1], '--mode', 'compact' );
            chdir $here or die "chdir back: $!";
            unlike( $out, qr/leak585process/,
                "git cwd $spelling->[0]: the process checkout never leaks into an isolated cwd" );
            unlike( $out, qr/\x{1F33F}/,
                "git cwd $spelling->[0]: no git segment where no repository stands" );
        }
    }

    # A repository an ancestor up is found by really climbing,
    # with the process standing in its own different repository:
    # the ancestor's branch, never the process one.
    $git_head->( $home, 'ancestor585' );
    chdir "$checkout" or die "chdir checkout: $!";
    my $up = _renders( 'git cwd ancestor', $home, $work, '--mode', 'compact' );
    chdir $here or die "chdir back: $!";
    like( $up, qr/\x{1F33F}ancestor585/,
        'git cwd ancestor: the walk climbs to the repository above the cwd' );
    unlike( $up, qr/leak585process/,
        'git cwd ancestor: the process repository still never answers' );

    # And a repository at the cwd itself, the nearest one, wins.
    $git_head->( $work, 'real585' );
    my $own = _renders( 'git cwd own', $home, $work, '--mode', 'compact' );
    like( $own, qr/\x{1F33F}real585/,
        'git cwd own: a real git segment still shows where it should' );

    # More than one level up, and a trailing native separator:
    # dirname must strip it and keep climbing, not fall to ".".
    my $deep = File::Spec->catdir( $work, 'sub585', 'deep585' );
    make_path($deep);
    my $sep = $^O eq 'MSWin32' ? '\\' : '/';
    chdir "$checkout" or die "chdir checkout: $!";
    my $trail = _renders( 'git cwd trailing', $home, $deep . $sep, '--mode', 'compact' );
    chdir $here or die "chdir back: $!";
    like( $trail, qr/\x{1F33F}real585/,
        'git cwd trailing: trailing separator, two climbs, the repository still found' );
    unlike( $trail, qr/leak585process/, 'git cwd trailing: the process repository never answers' );

    # 12b. spec_dirname is the shared seam, not project_root_for
    # alone (Iris attack, Ryan ruling IN): the ancestor layers
    # walk carries its own git walk and its layers walk, and
    # make_path_mode recurses through it. A fix local to the
    # project walk greens every git cell above while Windows
    # layers are never found and a deep backslash ensure dies.
    # A layer is judged by its config: a malformed config.json in
    # a layer above the cwd must die loudly naming that file;
    # the same tree without it renders clean first, so a layer
    # never found reds here and nothing else can answer.
    my $broken_layer = sub {
        my ( $label, $layer_parent ) = @_;
        my $dir = File::Spec->catdir( $layer_parent, '.developer-dashboard', 'config' );
        make_path($dir);
        my $file = File::Spec->catfile( $dir, 'config.json' );
        open my $fh, '>', $file or die $!;
        print {$fh} '{broken585';
        close $fh;
        return $file;
    };
    {
        # Stop at home: layer between home and cwd.
        my ( $b, $h ) = _fresh_home();
        my $proj = File::Spec->catdir( $h, 'proj585' );
        my $cwd  = File::Spec->catdir( $proj, 'sub', 'deep' );
        make_path($cwd);
        _renders( 'layer home control', $h, $cwd, '--mode', 'compact' );
        $broken_layer->( 'home', $proj );
        my ( $rc, $sig, $out, $err ) = _run_ps1( $h, $cwd, '--mode', 'compact' );
        isnt( $rc, 0, 'layer home: a broken layer above the cwd is read, not skipped' );
        is( $sig, 0, 'layer home: no signal' );
        like( $err, qr/decode/i,  'layer home: stderr names the decode failure' );
        like( $err, qr/proj585/,  'layer home: stderr names the ancestor layer file' );
    }
    {
        # Stop at the project root, cwd outside home: this also
        # judges the layers walk's own git walk, which must climb
        # to the repository before any layer is in scope at all.
        my ( $b, $h ) = _fresh_home();
        my $t    = File::Temp->newdir;
        my $proj = File::Spec->catdir( $t, 'proj585' );
        my $mid  = File::Spec->catdir( $proj, 'mid585' );
        my $cwd  = File::Spec->catdir( $mid, 'sub' );
        make_path($cwd);
        $git_head->( $proj, 'layer585' );
        my $clean = _renders( 'layer project control', $h, $cwd, '--mode', 'compact' );
        like( $clean, qr/\x{1F33F}layer585/, 'layer project control: repository above the cwd' );
        $broken_layer->( 'project', $mid );
        my ( $rc, $sig, $out, $err ) = _run_ps1( $h, $cwd, '--mode', 'compact' );
        isnt( $rc, 0, 'layer project: a broken layer under the project root is read' );
        is( $sig, 0, 'layer project: no signal' );
        like( $err, qr/decode/i, 'layer project: stderr names the decode failure' );
        like( $err, qr/mid585/,  'layer project: stderr names the ancestor layer file' );
    }
    {
        # Deep ensure: a home three missing levels down, native
        # spelling. make_path_mode must create the whole chain;
        # a dirname that falls to "." mkdirs the leaf against a
        # missing parent and dies.
        my $t    = File::Temp->newdir;
        my $cwd  = File::Spec->catdir( $t, 'work' );
        make_path($cwd);
        my $h = File::Spec->catdir( $t, 'deep585', 'a', 'b', 'home' );
        ok( !-e File::Spec->catdir( $t, 'deep585' ), 'deep ensure: premise, the chain is missing whole' );
        _renders( 'deep ensure', $h, $cwd, '--mode', 'compact' );
        ok( -d File::Spec->catdir( $h, '.developer-dashboard' ),
            'deep ensure: the whole missing chain and dashboard tree created' );
    }
    if ( $^O ne 'MSWin32' ) {
        # POSIX backslash is a filename character, never a
        # separator: the cwd is one component fake585\work under
        # home, a fake parent fake585 carries its own repository,
        # and home carries the real one. A backslash-separator-
        # everywhere fix climbs into the fake parent and prints
        # its branch; the honest walk reaches home.
        my ( $b, $h ) = _fresh_home();
        my $cwd = File::Spec->catdir( $h, 'fake585\work' );
        make_path($cwd);
        $git_head->( File::Spec->catdir( $h, 'fake585' ), 'fakeparent585' );
        $git_head->( $h, 'realparent585' );
        ok( -d $cwd && -d File::Spec->catdir( $h, 'fake585', '.git' ),
            'backslash filename: premise, one-component cwd and fake parent both stand' );
        my $out = _renders( 'backslash filename', $h, $cwd, '--mode', 'compact' );
        like( $out, qr/\x{1F33F}realparent585/,
            'backslash filename: the walk climbs to the real parent' );
        unlike( $out, qr/fakeparent585/,
            'backslash filename: never the fake parent a separator fix invents' );
    }
    # Named limits, plainly: a UNC cwd and a drive-root cwd
    # cannot be staged on a proof leg without a share or writing
    # at C:\, and C:work relative to a per-drive current
    # directory is not a spelling the helper is handed; none is
    # claimed here. Siblings judged on evidence, no silent
    # expansion: spec_basename's only callers split git
    # references, forward-slash by git's own format and a branch
    # name cannot carry a backslash; spec_is_absolute's gitdir
    # road is unreachable because both engines require .git to
    # be a directory (C project_root_for, Perl PathRegistry), and
    # its abs2rel callers prefix both sides alike. If a leg ever
    # stages a share, the UNC cell belongs here.
}

# 12b. One hashed state tree across both engines (proof 1402).
# The state root key is md5 of the path identity STRING
# (Perl PathRegistry _state_root_key, C state_root_for_layer), so
# identity spelling is a cross-engine contract, not an internal
# choice: Perl canonpath spells Windows paths with backslashes,
# and a C identity rejoined with forward slashes hashes to a
# different tree. Proof 1402 was exactly that: git cured, but
# every collector rendered the missing glyph and the stopped one
# returned, because the C engine synced fresh placeholders in its
# own tree and never read the Perl indicator or collector records.
# Glyph cells alone name the symptom; this cell names the seat -
# after a Perl-built home, a C render may create no second hashed
# root, in either separator spelling, and must not rewrite the
# runtime metadata the Perl side wrote.
{
    my ( $base, $home, $cwd ) = _fresh_home();
    my $state = File::Spec->catdir( $base, 'state585' );
    my $key;
    {
        local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
        my $paths = Developer::Dashboard::PathRegistry->new(
            home => $home, cwd => $cwd,
            workspace_roots => [$cwd], project_roots => [$cwd] );
        my $config = Developer::Dashboard::Config->for_path_config($paths);
        my $global = $config->load_global;
        $global->{collectors} = [
            map { +{ name => $_->[0], command => 'true', cwd => 'home', interval => 60,
                     indicator => { name => $_->[0], icon => $_->[1], priority => 1 } } }
            [ 'okprobe585', 'K' ], [ 'stopprobe585', 'X' ] ];
        $config->save_global($global);
        my $collector = Developer::Dashboard::Collector->new( paths => $paths );
        for my $n (qw(okprobe585 stopprobe585)) {
            $collector->mark_run_started( $n, { last_started_at => '2026-01-01T00:00:00' } );
            $collector->mark_run_finished( $n, exit_code => 0 );
        }
        $collector->record_stopped('stopprobe585');
        # A stop in the same second as the finish does not read as
        # a stop; set completions back, as t/1081 stages it.
        require Developer::Dashboard::JSON;
        my $rec_file = File::Spec->catfile( $paths->collector_dir('stopprobe585'), 'status.json' );
        open my $rfh, '<', $rec_file or die $!; local $/;
        my $rec = Developer::Dashboard::JSON::json_decode(<$rfh>); close $rfh;
        $rec->{$_} = '2026-01-01T00:00:01' for qw(last_completed_at last_run last_success_at);
        open my $wfh, '>', $rec_file or die $!;
        print {$wfh} Developer::Dashboard::JSON::json_encode($rec); close $wfh;
        my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
        $store->sync_collectors( $config->collectors );
        for my $n (qw(okprobe585 stopprobe585)) {
            my $r = $store->get_indicator($n);
            $store->set_indicator( $n, %{ $r || {} }, status => 'ok' );
        }
        $key = $paths->state_root_key;
    }
    my $dirs = sub {
        opendir my $dh, $state or die "$state: $!";
        my @d = sort grep { /\A[0-9a-f]{32}\z/ } readdir $dh;
        closedir $dh; return \@d;
    };
    is_deeply( $dirs->(), [$key], 'state tree: premise, Perl built exactly its one hashed root' );
    my $meta_file = File::Spec->catfile( $state, $key, 'runtime.json' );
    open my $mfh, '<:raw', $meta_file or die $!; local $/; my $meta = <$mfh>; close $mfh;
    ok( length $meta, 'state tree: premise, runtime metadata stands' );
    my @spellings = ( [ 'native', $home, $cwd ] );
    if ( $^O eq 'MSWin32' ) {
        ( my $fh2 = $home ) =~ tr{\\}{/};
        ( my $fc  = $cwd )  =~ tr{\\}{/};
        push @spellings, [ 'forward-slash', $fh2, $fc ];
    }
    for my $sp (@spellings) {
        my ( $label, $h, $c ) = @$sp;
        my ( $rc, $sig, $out, $err ) = _run_ps1(
            { DEVELOPER_DASHBOARD_STATE_ROOT => $state }, $h, $c, '--mode', 'compact' );
        is( $rc, 0, "state tree $label: exit code 0" );
        is( $sig, 0, "state tree $label: no signal" );
        like( $out, $STAMP, "state tree $label: timestamp" );
        is( $err, '', "state tree $label: stderr empty" );
        like( $out, qr/\x{2705}K/, "state tree $label: the Perl ok indicator is read, not a fresh missing one" );
        unlike( $out, qr/[\x{2705}\x{1F6A8}]X/, "state tree $label: the Perl stopped record keeps its collector off the line" );
        is_deeply( $dirs->(), [$key], "state tree $label: no second hashed root - one tree both engines" );
        open my $afh, '<:raw', $meta_file or die $!; local $/; my $after = <$afh>; close $afh;
        is( $after, $meta, "state tree $label: runtime metadata not rewritten in another spelling" );
    }
}

# 13. Stat_t census over all of xlib: the crash returns the day
# one plain struct stat or fstat buffer lands in any unit Perl
# headers reach. Comments stripped, floors so an empty scan
# cannot pass.
{
    my $xlib = File::Spec->catdir( $REPO, 'xlib' );
    opendir my $dh, $xlib or die "$xlib: $!";
    my @files = map { File::Spec->catfile( $xlib, $_ ) } grep { /\.(?:h|xs|c)\z/ } readdir $dh;
    closedir $dh;
    cmp_ok( scalar @files, '>=', 10, 'census: xlib units scanned' );
    my ( $stat_t, $calls, @bad ) = ( 0, 0 );
    my $engine = '';
    for my $f (@files) {
        open my $fh, '<', $f or die "$f: $!";
        local $/;
        my $src = <$fh>;
        $engine = $src if $f =~ /Ps1Engine/;
        $src =~ s{/\*.*?\*/}{ }gs;
        $src =~ s{//[^\n]*}{}g;
        $stat_t += () = $src =~ /\bStat_t\b/g;
        $calls  += () = $src =~ /\b(?:stat|lstat)\s*\(/g;
        push @bad, "$f plain struct stat" if $src =~ /\bstruct\s+_?stat\d*\b|\b_?(?:f?stat)64\s*\(/;
        push @bad, "$f fstat"             if $src =~ /\bfstat\s*\(/;
    }
    cmp_ok( $stat_t, '>=', 8, 'census: Stat_t buffers present' );
    cmp_ok( $calls,  '>=', 8, 'census: stat and lstat calls present' );
    is_deeply( \@bad, [], 'census: no plain struct stat, no fstat, anywhere in xlib' );
    like( $engine, qr/"TMPDIR",\s*"TEMP",\s*"TMP"/, 'census: Win32 env order in source' );
    like( $engine, qr{"SYS:/temp",\s*"C:\\\\system\\\\temp",\s*"C:/temp",\s*"/tmp",\s*"/"},
        'census: Win32 fixed fallbacks whole File::Spec::Win32 order (SYS, system, C temp, /tmp, /)' );
    my ($tmpdir_src) = $engine =~ /(static char \*paths_tmpdir.*?\n\})/s;
    ok( $tmpdir_src, 'census: paths_tmpdir body found' );
    is( scalar( () = $tmpdir_src =~ /access\(t, W_OK\) == 0/g ), 2,
        'census: access(W_OK) on Win32 env arm and POSIX arm, removal reds' );
    like( $tmpdir_src, qr/access\(fixed\[i\], W_OK\) == 0/,
        'census: access(W_OK) on Win32 fixed arm, removal reds' );
}

done_testing();

__END__

=pod

=head1 NAME

t/1186-issue585-windows-ps1-crash.t - the C ps1 engine renders or fails loudly on every platform, never crashes

=head1 PURPOSE

Pins issue 585: the compiled C ps1 engine, driven through the
staged helper, renders a collector home in compact, extended and
tmux status modes on Windows, Linux and macOS alike, and meets
hostile inputs - malformed config JSON, a directory where the
config file belongs, a missing home, spaces and non-ASCII in
paths - with a correct render or a loud named error, never an
access violation and never empty success.

=head1 WHY IT EXISTS

The engine passed plain struct stat to a Perl stat macro that
fills the larger Stat_t on Windows, so the first stat call
smashed the stack and the Windows prompt died before printing.
Nothing caught it because the Windows C ps1 path had never been
judged, and an absence assertion over the empty output passed
vacuously. These cells capture exit code, signal, stdout and
stderr separately and assert the timestamp every render carries,
so a dead process fails by name on any leg.

=head1 WHEN TO USE

Run this file when changing xlib/Ps1Engine.h, xlib/Ps1.xs, the
headers the XS unit includes before the engine, any stat, lstat,
open or lock call in the engine, or the helper at
share/private-cli/ps1. The Windows leg is the one that judges the
original fault; a Linux-only green proves nothing about it.

=head1 HOW TO USE

Run it under prove from the repository root, in a built tree:

  prove -Ilib -Iblib/lib -Iblib/arch t/1186-issue585-windows-ps1-crash.t

The file stages its own homes - a collector fixture built through
the product's own config and sync, plus hostile path and config
shapes - and runs the staged helper in list form for each cell.

=head1 WHAT USES IT

The release metadata suite (t/15) requires the full POD heads this
file carries. t/1104 judges the macmenu platform gate whose first
Windows run found the crash, and t/1081 is the C ps1 output
battery that also needs its Windows judgement. Output parity
between the C and Perl renderers is discharged to
t/1081-ps1-output-battery.t and t/1104-ps1-macmenu-platform.t
on the Windows leg, by name, not judged here. This file also
pins the tmpdir order by where the state root lands, inherited
environment scrubbing, and a Stat_t census over xlib.

=head1 EXAMPLES

Example: on Windows before the fix, the collector compact cell
failed with a nonzero exit and empty stdout, the access
violation itself; after the fix the same cell shows the timestamp
and the plain collector's fragment, five runs in a row.

=cut
