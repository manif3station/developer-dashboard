#!/usr/bin/env perl

use strict;
use warnings;
use utf8;

use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp ();
use IPC::Open3 ();
use Test::More;

use FindBin qw($Bin);
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $HELPER = File::Spec->catfile( $REPO, 'share', 'private-cli', 'ps1' );
my $WORKFLOW = File::Spec->catfile( $REPO, '.github', 'workflows', 'issue-722-native-windows-reproduction.yml' );
my $STAMP = qr/\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/;

sub _read_file {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $content = <$fh>;
    close $fh or die "cannot close $path: $!";
    return $content;
}

my $workflow = _read_file($WORKFLOW);
my $identity_source = _read_file( File::Spec->catfile( $REPO, 'lib', 'Developer', 'Dashboard', 'PathIdentity.pm' ) );
my $engine_source = _read_file( File::Spec->catfile( $REPO, 'xlib', 'Ps1Engine.h' ) );

like( $workflow, qr/runs-on:\s*windows-2025\b/, 'proof workflow selects a native Windows 2025 runner' );
like( $workflow, qr/Strawberry Perl/i, 'proof workflow records the native Strawberry Perl toolchain' );
like( $workflow, qr/1281-issue722-windows-junction-reproduction\.t/, 'proof workflow runs this ticket-only test' );
like( $identity_source, qr/while\s*\(\s*-l\s+\$current\s*\)/, 'Perl path identity follows link components with -l' );
like( $identity_source, qr/readlink\s+\$current/, 'Perl path identity reads link targets' );
like( $engine_source, qr/_fullpath\s*\(/, 'C path identity currently uses the Windows CRT full-path path' );

if ( $^O ne 'MSWin32' ) {
    diag 'LEXICAL ONLY: this Linux run does not stage or judge a Windows junction; native Actions is required for that evidence.';
    done_testing();
    exit 0;
}

require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Config;
require Developer::Dashboard::Collector;
require Developer::Dashboard::IndicatorStore;
require Developer::Dashboard::JSON;
require Developer::Dashboard::PathIdentity;

delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };

my $base = '' . File::Temp->newdir( CLEANUP => 0 );
my $physical_home = File::Spec->catdir( $base, 'physical-home' );
my $linked_home = File::Spec->catdir( $base, 'junction-home' );
my $physical_cwd = File::Spec->catdir( $physical_home, 'work' );
my $linked_cwd = File::Spec->catdir( $linked_home, 'work' );
my $state = File::Spec->catdir( $base, 'state-root' );
make_path($physical_cwd);
make_path($state);

my $ps_link = $linked_home;
my $ps_target = $physical_home;
$ps_link =~ s/'/''/g;
$ps_target =~ s/'/''/g;
my $verify_junction = join q{},
    "\$ErrorActionPreference = 'Stop'; ",
    "New-Item -ItemType Junction -Path '$ps_link' -Target '$ps_target' -Force -ErrorAction Stop | Out-Null; ",
    "\$item = Get-Item -LiteralPath '$ps_link' -Force; ",
    "\$details = (& fsutil.exe reparsepoint query '$ps_link' 2>&1 | Out-String); ",
    "if (\$LASTEXITCODE -ne 0) { throw 'fsutil could not read junction reparse metadata' }; ",
    "if (\$details -notmatch '(?i)0xA0000003') { throw 'reparse tag is not IO_REPARSE_TAG_MOUNT_POINT' }; ",
    "\$expectedPath = [IO.Path]::GetFullPath('$ps_target'); ",
    "Add-Type -Namespace JunctionProbe -Name NativePath -MemberDefinition '[System.Runtime.InteropServices.DllImport(\"kernel32.dll\", CharSet=CharSet.Unicode, SetLastError=true)] public static extern uint GetLongPathName(string shortPath, System.Text.StringBuilder buffer, uint bufferLength);' -ErrorAction Stop; ",
    "\$longPath = New-Object System.Text.StringBuilder 32768; ",
    "\$longLength = [JunctionProbe.NativePath]::GetLongPathName(\$expectedPath, \$longPath, \$longPath.Capacity); ",
    "if (\$longLength -eq 0) { throw 'could not expand the staged physical home path' }; ",
    "\$expected = \$longPath.ToString().TrimEnd('\\'); ",
    "\$targetMatch = [regex]::Match(\$details, '(?im)^\\s*Substitute Name:\\s*(.+?)\\s*\$'); ",
    "if (-not \$targetMatch.Success) { throw 'fsutil did not report a substitute target name' }; ",
    "\$actual = \$targetMatch.Groups[1].Value; ",
    "\$prefix = '\\??\\'; ",
    "if (-not \$actual.StartsWith(\$prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'fsutil substitute target is missing the NT path prefix' }; ",
    "\$actual = \$actual.Substring(4); ",
    "if (-not [String]::Equals(\$actual.TrimEnd('\\'), \$expected, [StringComparison]::OrdinalIgnoreCase)) { throw 'reparse target does not match the staged physical home' }; ",
    "Write-Output ('JUNCTION_LINKTYPE=' + \$item.LinkType); ",
    "Write-Output ('JUNCTION_TARGET=' + (@(\$item.Target) -join '|')); ",
    "Write-Output 'JUNCTION_REPARSE_TAG=0xA0000003'; ",
    "Write-Output ('JUNCTION_REPARSE_DETAILS=' + (\$details -replace '[\\r\\n]+', ' '))";
my ( $ps_err_fh, $ps_err_path ) = File::Temp::tempfile( UNLINK => 1 );
binmode $ps_err_fh, ':raw';
my $ps_err_dup = '>&' . fileno($ps_err_fh);
my $ps_pid = IPC::Open3::open3( undef, my $ps_out_fh, $ps_err_dup,
    'powershell.exe', '-NoProfile', '-NonInteractive', '-Command', $verify_junction );
die "cannot start PowerShell junction probe: $!" if !$ps_pid;
binmode $ps_out_fh, ':raw';
my $ps_stdout;
{ local $/; $ps_stdout = <$ps_out_fh>; }
waitpid $ps_pid, 0;
my $junction_status = $?;
seek $ps_err_fh, 0, 0 or die "cannot rewind PowerShell stderr: $!";
my $ps_stderr;
{ local $/; $ps_stderr = <$ps_err_fh>; }
$ps_stdout = '' if !defined $ps_stdout;
$ps_stderr = '' if !defined $ps_stderr;
utf8::decode($ps_stdout) if !utf8::is_utf8($ps_stdout);
utf8::decode($ps_stderr) if !utf8::is_utf8($ps_stderr);

my $is_link = -l $linked_home ? 1 : 0;
my $readlink_target = readlink $linked_home;
$ENV{HOME} = $linked_home;
diag 'JUNCTION_PREMISE: path=' . $linked_home
    . '; target=' . $physical_home
    . '; -l=' . $is_link
    . '; readlink=' . ( defined $readlink_target ? $readlink_target : '<undef>' )
    . '; PowerShell/fsutil status=' . ( $junction_status >> 8 )
    . '; metadata=[' . $ps_stdout . ']'
    . '; stderr=[' . $ps_stderr . ']';
BAIL_OUT('native reparse metadata did not prove a directory junction to the physical home; do not run the C render or count a reproduction.')
    if ( ( $junction_status >> 8 ) != 0
      || $ps_stdout !~ /^JUNCTION_REPARSE_TAG=0xA0000003$/m
      || $ps_stdout !~ /^JUNCTION_TARGET=/m );

local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
my $paths = Developer::Dashboard::PathRegistry->new(
    home => $linked_home, cwd => $linked_cwd,
    workspace_roots => [$linked_cwd], project_roots => [$linked_cwd],
);
my $config = Developer::Dashboard::Config->for_path_config($paths);
my $global = $config->load_global;
$global->{collectors} = [
    map { +{ name => $_->[0], command => 'true', cwd => 'home', interval => 60,
             indicator => { name => $_->[0], icon => $_->[1], priority => 1 } } }
        [ 'okprobe722', 'K' ], [ 'stopprobe722', 'X' ],
];
$config->save_global($global);
my $collector = Developer::Dashboard::Collector->new( paths => $paths );
for my $name (qw(okprobe722 stopprobe722)) {
    $collector->mark_run_started( $name, { last_started_at => '2026-01-01T00:00:00' } );
    $collector->mark_run_finished( $name, exit_code => 0 );
}
$collector->record_stopped('stopprobe722');
my $stop_file = File::Spec->catfile( $paths->collector_dir('stopprobe722'), 'status.json' );
open my $rfh, '<:raw', $stop_file or die "cannot read $stop_file: $!";
local $/;
my $stop_record = Developer::Dashboard::JSON::json_decode(<$rfh>);
close $rfh or die "cannot close $stop_file: $!";
$stop_record->{$_} = '2026-01-01T00:00:01' for qw(last_completed_at last_run last_success_at);
open my $wfh, '>:raw', $stop_file or die "cannot write $stop_file: $!";
print {$wfh} Developer::Dashboard::JSON::json_encode($stop_record)
    or die "cannot write $stop_file: $!";
close $wfh or die "cannot close $stop_file: $!";
my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
$store->sync_collectors( $config->collectors );
for my $name (qw(okprobe722 stopprobe722)) {
    my $record = $store->get_indicator($name);
    $store->set_indicator( $name, %{ $record || {} }, status => 'ok' );
}

my $key = $paths->state_root_key;
my $state_dirs = sub {
    opendir my $dh, $state or die "cannot open state root $state: $!";
    my @found = sort grep { /\A[0-9a-f]{32}\z/ } readdir $dh;
    closedir $dh or die "cannot close state root $state: $!";
    return \@found;
};
is_deeply( $state_dirs->(), [$key], 'premise: Perl created exactly one hashed state root before the C render' );
is( Developer::Dashboard::PathIdentity::_path_identity($linked_home, empty_fallback => 0),
    Developer::Dashboard::PathIdentity::_path_identity($physical_home, empty_fallback => 0),
    'premise: Perl resolves junction home to the physical home identity' );

my $metadata_path = File::Spec->catfile( $state, $key, 'runtime.json' );
my $metadata_before = _read_file($metadata_path);
ok( length $metadata_before, 'premise: Perl runtime metadata exists before C render' );

local %ENV = %ENV;
delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
$ENV{HOME} = $linked_home;
$ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
$ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
$ENV{PERL5LIB} = join $Config::Config{path_sep},
    File::Spec->catdir( $REPO, 'blib', 'lib' ),
    File::Spec->catdir( $REPO, 'blib', 'arch' ),
    File::Spec->catdir( $REPO, 'lib' ),
    ( $ENV{PERL5LIB} || '' );

my ( $err_fh, $err_path ) = File::Temp::tempfile( UNLINK => 1 );
binmode $err_fh, ':raw';
my $err_dup = '>&' . fileno($err_fh);
my $pid = IPC::Open3::open3( undef, my $out_fh, $err_dup, $^X, $HELPER,
    '--cwd', $linked_cwd, '--mode', 'compact' );
die "cannot start C ps1 helper: $!" if !$pid;
binmode $out_fh, ':raw';
my $stdout;
{ local $/; $stdout = <$out_fh>; }
waitpid $pid, 0;
my $status = $?;
seek $err_fh, 0, 0 or die "cannot rewind helper stderr: $!";
my $stderr;
{ local $/; $stderr = <$err_fh>; }
$stdout = '' if !defined $stdout;
$stderr = '' if !defined $stderr;
utf8::decode($stdout) if !utf8::is_utf8($stdout);
utf8::decode($stderr) if !utf8::is_utf8($stderr);

is( $status >> 8, 0, 'C ps1 junction render exits cleanly' );
is( $status & 127, 0, 'C ps1 junction render is not signalled' );
like( $stdout, $STAMP, 'C ps1 junction render emits its timestamp' );
is( $stderr, '', 'C ps1 junction render has no stderr' );

my $after_dirs = $state_dirs->();
my $after_meta = _read_file($metadata_path);
my $ok_rendered = $stdout =~ /\x{2705}K/ ? 1 : 0;
my $stopped_hidden = $stdout !~ /[\x{2705}\x{1F6A8}]X/ ? 1 : 0;
diag 'JUNCTION_RESULT: state_roots_before=1; state_roots_after=' . scalar(@$after_dirs)
    . '; ok_collector=' . ( $ok_rendered ? 'visible' : 'missing' )
    . '; stopped_collector=' . ( $stopped_hidden ? 'hidden' : 'visible' )
    . '; runtime_metadata_unchanged=' . ( $after_meta eq $metadata_before ? 'yes' : 'no' );

if ( @$after_dirs == 1 ) {
    is_deeply( $after_dirs, [$key], 'native result: junction and physical home share one hashed state root' );
    ok( $ok_rendered, 'native result: Perl ok collector remains visible through the junction' );
    ok( $stopped_hidden, 'native result: Perl stopped collector remains hidden through the junction' );
    is( $after_meta, $metadata_before, 'native result: runtime.json bytes are unchanged' );
    diag 'AC1 RESULT: the Windows junction state split did not reproduce on this native runner; stop before product changes.';
}
elsif ( @$after_dirs == 2 ) {
    cmp_ok( scalar @$after_dirs, '==', 2, 'native result: C created one second hashed state root through the junction' );
    ok( !$ok_rendered, 'native result: the C junction render lost the Perl ok collector' );
    ok( !$stopped_hidden, 'native result: the Perl stopped record was ignored by the C junction render' );
    is( $after_meta, $metadata_before, 'native result: original runtime.json remains unchanged despite the split' );
    diag 'AC1 RESULT: the Windows junction state split reproduced; implementation may be considered after review.';
}
else {
    fail('native result: unexpected hashed state-root count after C render');
    diag 'Unexpected state roots: ' . join ', ', @$after_dirs;
}

done_testing();

__END__

=pod

=head1 NAME

t/1281-issue722-windows-junction-reproduction.t - establish the native Windows junction state identity result for Issue 722

=head1 PURPOSE

This test records whether a Windows directory junction used as C<HOME> makes the Perl path identity and the native C ps1 engine create different hashed state roots. It is the pre-implementation evidence gate for Issue 722. A Linux run checks only that the test and its dedicated workflow describe the expected path mechanisms; it does not claim Windows behaviour.

=head1 WHEN TO RUN

Run this file on Linux for lexical checks and on the dedicated C<windows-2025> GitHub Actions job for the real junction result. The Windows run requires a compiled native XS build and Strawberry Perl. Do not replace the native job with a container, emulator, or skipped Windows assertion.

=head1 HOW IT WORKS

The Windows leg makes a physical home and a directory junction, then uses native C<fsutil> reparse-point metadata to verify the mount-point tag and physical target. It records Perl C<-l> and C<readlink> results as observations; Strawberry Perl may report false and undefined for a real junction. The test stops before identity comparison and C rendering only when native reparse metadata is absent or does not confirm the expected junction. After that premise is proven, Perl creates one state root containing an active collector, a stopped collector, and runtime metadata. The test invokes the C ps1 helper through the junction spelling and reports the state-root count, collector visibility, and metadata byte comparison. It classifies either a reproduced split or an already-correct result so Issue 722 can stop before implementation when the stated defect is absent.

=head1 EXAMPLES

  prove -lv t/1281-issue722-windows-junction-reproduction.t
  prove -b -lv t/1281-issue722-windows-junction-reproduction.t

=head1 USED BY

The Issue 722 native Windows reproduction workflow runs this file after building the repository XS extension with Strawberry Perl, GCC, and gmake. The test uses C<Developer::Dashboard::PathRegistry>, C<Developer::Dashboard::Config>, C<Developer::Dashboard::Collector>, C<Developer::Dashboard::IndicatorStore>, and the staged private C<ps1> helper to exercise the same state path as the application.

=cut
