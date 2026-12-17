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
use Symbol qw(gensym);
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
    my ( $home, $cwd, @args ) = @_;
    local $ENV{HOME} = $home;
    local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    local $ENV{PERL5LIB} = join $PATH_SEP,
      File::Spec->catdir( $REPO, 'blib', 'lib' ),
      File::Spec->catdir( $REPO, 'blib', 'arch' ),
      File::Spec->catdir( $REPO, 'lib' ),
      ( $ENV{PERL5LIB} || '' );
    my $err_fh = gensym;
    my $pid = IPC::Open3::open3( undef, my $out_fh, $err_fh, $^X, $HELPER, '--cwd', $cwd, @args );
    die "cannot run ps1 helper: $!" if !$pid;
    binmode $out_fh, ':raw';
    binmode $err_fh, ':raw';
    my ( $out, $err );
    { local $/; $out = <$out_fh>; $err = <$err_fh>; }
    waitpid $pid, 0;
    my $status = $?;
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
    _renders( 'space home', $home, $cwd, '--mode', 'compact' );
}

# 4. Non-ASCII in the home path, as UTF-8 bytes on disk.
{
    my $leaf = "caf\x{e9}-home";
    utf8::encode($leaf);
    my ( $base, $home, $cwd ) = _fresh_home($leaf);
    _renders( 'non-ASCII home', $home, $cwd, '--mode', 'compact' );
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
    ok( ( $rc == 0 && $out =~ $STAMP ) || ( $rc != 0 && $err ne '' ),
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
battery that also needs its Windows judgement.

=head1 EXAMPLES

Example: on Windows before the fix, the collector compact cell
failed with a nonzero exit and empty stdout, the access
violation itself; after the fix the same cell shows the timestamp
and the plain collector's fragment, five runs in a row.

=cut
