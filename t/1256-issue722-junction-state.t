use strict;
use warnings;
use utf8;

# Issue 722 AC1 staging: a Windows directory junction home may
# split the C and Perl ps1 state trees. Perl identity resolves
# symlinks and junctions component-wise (-l/readlink in
# PathIdentity), the C engine uses lexical _fullpath on Windows,
# and the state key is md5 of that identity string in both
# engines - so the same home can hash to two trees, collectors
# missing and the stopped record ignored, silently.
#
# This file is the staging cell FIRST, before any fix, in the
# t/1186 section 12b shape: a real home built with Perl holding
# an ok collector and a stopped collector in an isolated state
# root, a real-home C control, then a directory junction
# (mklink /J, no Developer Mode or admin) with HOME set to the
# junction spelling. Premises are recorded in-cell: -l and the
# readlink spelling of the junction, the Perl state key through
# the link, and exactly one hashed root before the C render.
# The gate cells then name the actual result: red is the
# reproduction (second tree, missing ok, stopped back), green
# is working, and either way Ryan is told before implementation.
# POSIX and macOS stage the same shape with a symlink as the
# control that must not change. No skip goes green: a junction
# that will not create fails by name.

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
delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
my $STAMP = qr/\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/;

require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Config;
require Developer::Dashboard::Collector;
require Developer::Dashboard::IndicatorStore;

sub _run {
    my (@cmd) = @_;
    my ( $err_fh, $err_name ) = File::Temp::tempfile( UNLINK => 1 );
    binmode $err_fh, ':raw';
    my $pid = IPC::Open3::open3( undef, my $out_fh, '>&' . fileno($err_fh), @cmd );
    die "cannot run @cmd: $!" if !$pid;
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

sub _run_ps1 {
    my ( $state, $home, $cwd ) = @_;
    local %ENV = %ENV;
    delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
    $ENV{HOME} = $home;
    $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
    $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    $ENV{PERL5LIB} = join $PATH_SEP,
      File::Spec->catdir( $REPO, 'blib', 'lib' ),
      File::Spec->catdir( $REPO, 'blib', 'arch' ),
      File::Spec->catdir( $REPO, 'lib' ),
      ( $ENV{PERL5LIB} || '' );
    return _run( $^X, $HELPER, '--cwd', $cwd, '--mode', 'compact' );
}

# The real home, Perl-built exactly as t/1186 12b builds it.
my $base  = '' . File::Temp->newdir( CLEANUP => 0 );
my $home  = File::Spec->catdir( $base, 'realhome722' );
my $cwd   = File::Spec->catdir( $home, 'work' );
my $state = File::Spec->catdir( $base, 'state722' );
make_path($cwd);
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
        [ 'okprobe722', 'K' ], [ 'stopprobe722', 'X' ] ];
    $config->save_global($global);
    my $collector = Developer::Dashboard::Collector->new( paths => $paths );
    for my $n (qw(okprobe722 stopprobe722)) {
        $collector->mark_run_started( $n, { last_started_at => '2026-01-01T00:00:00' } );
        $collector->mark_run_finished( $n, exit_code => 0 );
    }
    $collector->record_stopped('stopprobe722');
    require Developer::Dashboard::JSON;
    my $rec_file = File::Spec->catfile( $paths->collector_dir('stopprobe722'), 'status.json' );
    open my $rfh, '<', $rec_file or die $!; local $/;
    my $rec = Developer::Dashboard::JSON::json_decode(<$rfh>); close $rfh;
    $rec->{$_} = '2026-01-01T00:00:01' for qw(last_completed_at last_run last_success_at);
    open my $wfh, '>', $rec_file or die $!;
    print {$wfh} Developer::Dashboard::JSON::json_encode($rec); close $wfh;
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors( $config->collectors );
    for my $n (qw(okprobe722 stopprobe722)) {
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
is_deeply( $dirs->(), [$key], 'premise: Perl built exactly its one hashed root' );
my $meta_file = File::Spec->catfile( $state, $key, 'runtime.json' );
open my $mfh, '<:raw', $meta_file or die $!; local $/; my $meta = <$mfh>; close $mfh;
ok( length $meta, 'premise: runtime metadata stands' );

sub _judge {
    my ( $label, $h, $c ) = @_;
    my ( $rc, $sig, $out, $err ) = _run_ps1( $state, $h, $c );
    { my $d = $out; utf8::encode($d); diag "$label stdout: $d"; }
    is( $rc, 0, "$label: exit code 0" );
    is( $sig, 0, "$label: no signal" );
    like( $out, $STAMP, "$label: timestamp, never empty success" );
    is( $err, '', "$label: stderr empty" );
    like( $out, qr/\x{2705}K/, "$label: the Perl ok indicator is read, not a fresh missing one" );
    unlike( $out, qr/[\x{2705}\x{1F6A8}]X/, "$label: the Perl stopped record keeps its collector off the line" );
    is_deeply( $dirs->(), [$key], "$label: no second hashed root - one tree both engines" );
    open my $afh, '<:raw', $meta_file or die $!; local $/; my $after = <$afh>; close $afh;
    is( $after, $meta, "$label: runtime.json bytes unchanged" );
}

# Control first: the real spelling stands on this leg, so a
# linked red cannot be a broken fixture or a dead helper.
_judge( 'real home control', $home, $cwd );

# The link: junction on Windows, symlink elsewhere. Failure to
# create it is a named red, never a skip.
my $link = File::Spec->catdir( $base, 'linkhome722' );
if ( $^O eq 'MSWin32' ) {
    my ( $rc, $sig, $out, $err ) = _run( 'cmd', '/c', 'mklink', '/J', $link, $home );
    diag "mklink /J rc=$rc out=$out err=$err";
    is( $rc, 0, 'premise: mklink /J made the junction, no admin assumed' );
}
else {
    ok( symlink( $home, $link ), 'premise: symlink home made' ) or diag "symlink: $!";
}
ok( -d $link, 'premise: the link is a directory' );
my $is_l = -l $link ? 1 : 0;
my $target = readlink $link;
diag "premise recorded: -l=$is_l readlink=" . ( defined $target ? $target : '<undef>' )
  . " home=$home link=$link perl_key=$key";
ok( $is_l, 'premise: -l sees the link, as PathIdentity walks it' );
ok( defined $target && length $target, 'premise: readlink names a target, spelling in the diag above' );
isnt( $link, $home, 'premise: link and real spellings differ, so one tree is a real judgement' );

# Perl through the link: if its own junction identity is odd,
# this reds here and the fix must not mirror it blindly.
{
    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
    my $lcwd = File::Spec->catdir( $link, 'work' );
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => $link, cwd => $lcwd,
        workspace_roots => [$lcwd], project_roots => [$lcwd] );
    is( $paths->state_root_key, $key, 'premise: Perl state key through the link is the real key' );
}
is_deeply( $dirs->(), [$key], 'premise: exactly one hashed root before the C linked render' );

# AC1/AC2: HOME is the junction spelling. Today on Windows this
# is predicted red - second tree, ok missing, stopped back.
# Staged on Linux 20 Dec 2026 first: one tree, ok and stopped
# right, but the C render rewrote runtime.json runtime_root to
# the link spelling. AC2 says bytes unchanged and requirement 5
# says POSIX does not change; that tension is Ryan's to rule,
# the cell stands unweakened on every leg until he does.
_judge( $^O eq 'MSWin32' ? 'junction home' : 'symlink home control',
    $link, File::Spec->catdir( $link, 'work' ) );

done_testing();

__END__

=pod

=head1 NAME

t/1256-issue722-junction-state.t - a junction or symlink home keeps one C and Perl ps1 state tree

=head1 PURPOSE

AC1 staging for issue 722, before any fix: a real home built
with Perl holding an ok collector and a stopped collector in an
isolated state root, a real-home C control, then a Windows
directory junction (a symlink on POSIX and macOS) with HOME set
to the linked spelling. Premises - -l, the readlink spelling,
the Perl state key through the link, exactly one hashed root
before the C render - are recorded in-cell, and the gate cells
name the actual broken or working result.

=head1 WHY IT EXISTS

Perl identity resolves symlinks and junctions component-wise
while the C engine used lexical _fullpath on Windows, and the
state key is md5 of the identity string in both engines, so one
home could hash to two trees: collectors missing, stopped
records ignored, runtime.json duplicated, all silent. Windows
was unrun code evidence only; this cell is the run, and if it
does not reproduce work stops instead of implementing.

=head1 WHEN TO USE

Run when changing PathIdentity, the C ps1 realpath or identity
seats in xlib/Ps1Engine.h, or the state root key. The Windows
leg judges the junction; a POSIX green is the control and
proves nothing about reparse points.

=head1 HOW TO USE

Run it under prove from the repository root, in a built tree:

  prove -Ilib -Iblib/lib -Iblib/arch t/1256-issue722-junction-state.t

=head1 WHAT USES IT

t/15 requires the POD heads this file carries. t/1186 section
12b is the separator one-tree cell this staging mirrors; the
585 separator parity must stay intact beside it.

=head1 EXAMPLES

Example: before the fix on Windows, the junction render was
predicted to create a second hashed root beside the Perl one,
lose the ok fragment and bring the stopped collector back; the
diag lines record the junction readlink spelling either way.

=cut
