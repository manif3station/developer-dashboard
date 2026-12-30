#!/usr/bin/env perl

use strict;
use warnings;

use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More tests => 59;

use lib File::Spec->catdir( $Bin, '..', 'lib' );
use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;
use Developer::Dashboard::PerlEnv ();
use Developer::Dashboard::WebSocket::Companion ();
use Developer::Dashboard::WebSocket::Companion::Environment qw(windows_child_environment);

my $socket_library_root = tempdir( CLEANUP => 1 );
my %socket_library_paths = map { $_ => File::Spec->catdir( $socket_library_root, $_ ) }
  qw(site_arch site_lib core_arch core_lib);
make_path( values %socket_library_paths );
{
    local %Config::Config = (
        %Config::Config,
        archlibexp     => $socket_library_paths{core_arch},
        privlibexp     => $socket_library_paths{core_lib},
        sitearchexp    => $socket_library_paths{site_arch},
        sitelibexp     => $socket_library_paths{site_lib},
        vendorarchexp  => '',
        vendorlibexp   => '',
    );
    my @perl_paths = Developer::Dashboard::PerlEnv->perl5lib_list(
        env      => {},
        existing => [],
        extra    => [],
    );
    is_deeply( \@perl_paths,
        [ @socket_library_paths{qw(site_arch site_lib core_arch core_lib)} ],
        'installed site Socket module and XS stay ahead of an older core pair' );
}

my $child_environment = windows_child_environment(
    'C:\\Strawberry\\perl\\bin',
    'C:\\Windows',
    'C:\\Strawberry\\c\\bin',
    'C:\\Strawberry\\perl\\site\\lib\\MSWin32-x64-multi-thread',
    'C:\\Strawberry\\perl\\site\\lib',
);
is_deeply(
    [ split /;/, $child_environment->{PATH} ],
    [ 'C:\\Strawberry\\perl\\bin', 'C:\\Strawberry\\c\\bin', 'C:\\Windows\\System32' ],
    'the isolated Windows companion PATH contains only Perl, Strawberry runtime and system DLL directories',
);
is( $child_environment->{SystemRoot}, 'C:\\Windows',
    'the isolated Windows companion environment preserves the Windows system root' );
is( $child_environment->{WINDIR}, 'C:\\Windows',
    'the isolated Windows companion environment preserves the Windows directory alias' );
is( $child_environment->{PERL5LIB},
    'C:\\Strawberry\\perl\\site\\lib\\MSWin32-x64-multi-thread;C:\\Strawberry\\perl\\site\\lib',
    'the companion environment keeps matching installed Perl modules and native XS objects together' );
is_deeply( [ sort keys %{$child_environment} ], [qw(PATH PERL5LIB SystemRoot WINDIR)],
    'the companion environment contains only explicit runtime and module paths' );
my %mixed_case_environment = (
    Path          => 'C:\\Strawberry\\perl\\bin',
    systemroot    => 'C:\\Windows',
    WinDir        => 'C:\\Windows',
    perl5lib      => 'C:\\Strawberry\\perl\\site\\lib',
    DD_CALLER_KEY => 'must be removed',
);
my $mixed_case_scrubbed = eval {
    Developer::Dashboard::WebSocket::Companion::_scrub_environment_hash(
        \%mixed_case_environment, 'MSWin32',
    );
    1;
};
ok( $mixed_case_scrubbed, 'the Windows scrubber handles case-varied runtime key names' )
  or diag $@;
is_deeply(
    \%mixed_case_environment,
    {
        Path       => 'C:\\Strawberry\\perl\\bin',
        systemroot => 'C:\\Windows',
        WinDir     => 'C:\\Windows',
        perl5lib   => 'C:\\Strawberry\\perl\\site\\lib',
    },
    'mixed-case runtime keys survive while unrelated caller variables are removed',
);
my $non_strawberry_environment = windows_child_environment(
    'C:\\Perl\\bin', 'C:\\Windows', undef,
);
is( $non_strawberry_environment->{PATH}, 'C:\\Perl\\bin;C:\\Windows\\System32',
    'a non-Strawberry Perl omits the optional C runtime path without an empty PATH entry' );
my $injected_system_root = eval {
    windows_child_environment( 'C:\\Perl\\bin', 'C:\\Windows;C:\\Unexpected', undef );
    1;
};
ok( !$injected_system_root && $@ =~ /system root.*semicolon/i,
    'a system-root value cannot inject another Windows PATH directory' );
my $injected_perl_bin = eval {
    windows_child_environment( 'C:\\Perl;C:\\Unexpected\\bin', 'C:\\Windows', undef );
    1;
};
ok( !$injected_perl_bin && $@ =~ /Perl binary directory.*semicolon/i,
    'a Perl directory cannot inject another Windows PATH directory' );
my $injected_strawberry_c_bin = eval {
    windows_child_environment( 'C:\\Perl\\bin', 'C:\\Windows', 'C:\\Strawberry\\c;C:\\Unexpected\\bin' );
    1;
};
ok( !$injected_strawberry_c_bin && $@ =~ /Strawberry C runtime directory.*semicolon/i,
    'the optional Strawberry C runtime directory cannot inject another Windows PATH directory' );
my $injected_site_path = eval {
    windows_child_environment( 'C:\\Perl\\bin', 'C:\\Windows', undef,
        'C:\\Perl\\site\\lib;C:\\Unexpected', 'C:\\Perl\\site\\lib' );
    1;
};
ok( !$injected_site_path && $@ =~ /Perl library directory.*semicolon/i,
    'a site library value cannot inject another Windows module path' );
my $relative_site_path = eval {
    windows_child_environment( 'C:\\Perl\\bin', 'C:\\Windows', undef,
        'relative\\site\\lib', 'C:\\Perl\\site\\lib' );
    1;
};
ok( !$relative_site_path && $@ =~ /Perl library directory must be absolute/i,
    'a relative site library directory is rejected before child launch' );

my $companion_source = File::Spec->catfile( $Bin, '..', 'lib', 'Developer', 'Dashboard', 'WebSocket', 'Companion.pm' );
open my $companion_fh, '<', $companion_source or die "cannot read $companion_source: $!";
my $companion_text = do { local $/; <$companion_fh> };
close $companion_fh or die "cannot close $companion_source: $!";
like( $companion_text, qr/windows_child_environment\s*\(\s*dirname\s*\(\s*\$\^X\s*\)/,
    'the Windows companion environment is built from the current Perl executable directory' );
my ($scrub_body) = $companion_text =~ /(sub _scrub_child_environment\s*\{.*?\n\})/s;
like( $scrub_body // q{},
    qr/_scrub_environment_hash\(\s*\\%ENV,\s*\$\^O\s*\);/s,
    'the child scrubber delegates environment cleanup to the tested platform-aware filter' );
like( $companion_text, qr/stdin_pipe\s*=>\s*1\s*,\s*clear_env\s*=>\s*1/s,
    'the child retains clear_env isolation while its runtime DLL path is supplied explicitly' );
like( $companion_text,
    qr/my \$spawn_options = \{ stdin_pipe => 1, clear_env => 1 \};.*\$spawn_options->\{env\} = windows_child_environment\(.*?my \$pid = spawn\(.*?\$spawn_options/s,
    'the explicit Windows runtime environment is passed through the isolated spawn options' );
like( $companion_text,
    qr/my \$spawn_options = .*?if \( \$\^O eq 'MSWin32' \).*?windows_child_environment\(.*?my \( \$ready_fh, \$ready_file \) = tempfile/s,
    'Windows runtime validation finishes before a readiness file is created' );

my $repo_root = File::Spec->catdir( $Bin, '..' );
my $workflow = File::Spec->catfile( $repo_root, '.github', 'workflows', 'issue-595-native-pins.yml' );
open my $workflow_fh, '<', $workflow or die "cannot read $workflow: $!";
local $/;
my $workflow_text = <$workflow_fh>;
close $workflow_fh or die "cannot close $workflow: $!";

unlike( $workflow_text, qr/\bcpanm\s+--reinstall\b[^\r\n]*\bSocket\b/i,
    'the Windows pin does not reinstall Strawberry Perl Socket independently' );
like( $workflow_text, qr/\$Config\{sitearchexp\}.*\$Config\{sitelib\}/s,
    'the Windows setup considers both configured site architecture and site library paths' );
like( $workflow_text, qr/my %seen;.*\$seen\{lc \$_\}\+\+/s,
    'the Windows setup removes duplicate site paths case-insensitively' );
like( $workflow_text,
    qr/perl\s+-MConfig\s+-MDynaLoader\s+-MIO::Socket::INET\s+-MSocket\s+-e\s+['"][^\r\n]*IO::Socket::INET->new\s*\(\s*LocalAddr\s*=>\s*["']127\.0\.0\.1["'][^\r\n]*Listen\s*=>\s*1/s,
    'the Windows preflight opens and listens on a real loopback socket before running pins' );
like( $workflow_text, qr/\@DynaLoader::dl_shared_objects.*Socket XS=\$xs/s,
    'the Windows preflight reports the Socket XS object loaded by DynaLoader' );
like( $workflow_text,
    qr/name: Run portable Issue 595 pins on Windows\s+if: runner\.os == 'Windows'\s+shell: pwsh\s+run:\s+\|\s+prove -j 10 -blv/s,
    'the Windows job runs portable Issue 595 pin tests after the native build' );
like( $workflow_text, qr/if \(\$LASTEXITCODE -ne 0\) \{ throw 'Windows Issue 595 pin tests failed' \}/,
    'a failed Windows pin run fails the workflow step' );
like( $workflow_text,
    qr/name: Run portable Issue 595 pins on Windows.*?t\/1251-issue595-public-serve-identity\.t/s,
    'the Windows job runs the portable public service identity and shutdown pin' );
like( $workflow_text,
    qr/name: Run portable Issue 595 pins on Windows.*?t\/1242-issue595-websocket-launcher\.t/s,
    'the Windows job runs the portable launcher pin, including stale readiness handling' );
like( $workflow_text,
    qr/name: Run portable Issue 595 pins on Windows.*?t\/1256-issue595-windows-socket-bootstrap\.t/s,
    'the Windows job runs the child runtime environment contract pin' );
my ($threadless_step) = $workflow_text =~
  /(      - name: Run the decisive threadless realtime pin on macOS only.*?)(?=\n      - name: Run portable Issue 595 pins on Windows)/s;
like( $threadless_step // q{},
    qr/perl\s+-MConfig\s+-e\s+'my \$threadless = !defined \$Config\{useithreads\} \|\| !\$Config\{useithreads\} \|\| \$Config\{useithreads\} eq "undef"; die .*?unless \$\] >= 5\.040 && \$threadless;.*?'\s+perl -S prove -j 10 -blv t\/1247-issue595-threadless-realtime-roundtrip\.t t\/1253-issue595-threadless-https-serve\.t/s,
    'the deciding macOS step runs prove through the checked 5.40+ threadless Perl before both pins' );

my $probe = File::Spec->catfile( $Bin, 'lib', 'Local', 'WebSocketProbe.pm' );
open my $probe_fh, '<', $probe or die "cannot read $probe: $!";
my $probe_text = do { local $/; <$probe_fh> };
close $probe_fh or die "cannot close $probe: $!";
like( $probe_text, qr/Get-NetTCPConnection[^\r\n]*-ErrorAction Stop/,
    'Windows listener-owner lookup stops on provider errors' );
like( $probe_text, qr/CategoryInfo\.Category\s*-eq\s*['"]ObjectNotFound['"]/,
    'Windows listener-owner lookup treats only a missing listener as an empty result' );
like( $probe_text, qr/FullyQualifiedErrorId\s*-like\s*['"]CmdletizationQuery_NotFound_[^'"]*,Get-NetTCPConnection['"]/,
    'Windows listener-owner lookup matches the missing-port error to Get-NetTCPConnection itself' );
like( $probe_text,
    qr/FullyQualifiedErrorId\s*-eq\s*['"]CmdletizationQuery_NotFound,Get-NetTCPConnection['"]?/,
    'the exact generic no-listener provider identifier is also recognised' );
like( $probe_text, qr/\[Console\]::Error\.WriteLine\(\\\$_\); exit 1/,
    'other Windows listener inspection errors are written to stderr and return failure' );
like( $probe_text,
    qr/die "cannot inspect listener port \$port \(exit \$exit\): \$stderr\\n" if \$exit != 0;/,
    'a failed Windows listener inspection is raised to its caller' );
is_deeply(
    Local::WebSocketProbe::_parse_listener_owner_output("\n123\r\n\n456\n123\n"),
    [ 123, 456 ],
    'blank lines and numeric listener owner lines produce a deduplicated PID list',
);
is_deeply( Local::WebSocketProbe::_parse_listener_owner_output("\n \t\n"), [],
    'blank listener-owner output remains an empty snapshot' );
my $undefined_owner_output = eval {
    Local::WebSocketProbe::_parse_listener_owner_output(undef);
    1;
};
ok( !$undefined_owner_output && $@ =~ /listener owner output is undefined/,
    'undefined listener-owner output fails visibly' );
my $invalid_owner_output = eval {
    Local::WebSocketProbe::_parse_listener_owner_output("not-a-pid\n");
    1;
};
ok( !$invalid_owner_output && $@ =~ /invalid PID on line 1/,
    'non-numeric listener-owner output fails visibly instead of becoming empty' );
my $mixed_owner_output = eval {
    Local::WebSocketProbe::_parse_listener_owner_output("123\nprovider failure\n456\n");
    1;
};
ok( !$mixed_owner_output && $@ =~ /invalid PID on line 2/,
    'mixed valid and malformed owner output fails visibly' );

my $identity_pin = File::Spec->catfile( $Bin, '1251-issue595-public-serve-identity.t' );
open my $identity_fh, '<', $identity_pin or die "cannot read $identity_pin: $!";
my $identity_text = do { local $/; <$identity_fh> };
close $identity_fh or die "cannot close $identity_pin: $!";
like( $identity_text,
    qr/END\s*\{\s*_cleanup_test_children\s*\(.*?\).*?\}.*?sub _cleanup_test_children\b.*?local \$\?;/s,
    'the public serve identity pin calls an exit-status-preserving cleanup helper from END' );

my $parent_crash_pin = File::Spec->catfile( $Bin, '1255-issue595-parent-crash-native.t' );
open my $parent_crash_fh, '<', $parent_crash_pin or die "cannot read $parent_crash_pin: $!";
my $parent_crash_text = do { local $/; <$parent_crash_fh> };
close $parent_crash_fh or die "cannot close $parent_crash_pin: $!";
like( $parent_crash_text, qr/END\s*\{\s*local \$\?;/,
    'the native parent-crash pin preserves its caller exit status during END cleanup' );
my $powershell_process_generation = qr/\[datetime\]\\\$p\.CreationDate.*?ToUniversalTime\(\)\.Ticks/s;
like( $parent_crash_text, $powershell_process_generation,
    'the Windows process-generation probe emits DateTime ticks without nested PowerShell interpolation' );
my ($parent_process_command) = $parent_crash_text =~ /my \$command = "([^"]+)";/;
like( $parent_process_command // q{},
    qr/\Atry \{ .*Get-CimInstance Win32_Process.*?-ErrorAction Stop.*?catch \{ .*Console\]::Error\.WriteLine\(\\\$_\); exit 1 \}\z/s,
    'one Windows process-generation command makes CIM inspection errors fatal' );
my $companion_crash_pin = File::Spec->catfile( $Bin, '1258-issue595-companion-crash-interrupt.t' );
open my $companion_crash_fh, '<', $companion_crash_pin or die "cannot read $companion_crash_pin: $!";
my $companion_crash_text = do { local $/; <$companion_crash_fh> };
close $companion_crash_fh or die "cannot close $companion_crash_pin: $!";
like( $companion_crash_text, $powershell_process_generation,
    'the companion crash pin uses the same parse-safe Windows process-generation probe' );
my ($companion_process_command) = $companion_crash_text =~ /my \$command = "([^"]+)";/;
like( $companion_process_command // q{},
    qr/\Atry \{ .*Get-CimInstance Win32_Process.*?-ErrorAction Stop.*?catch \{ .*Console\]::Error\.WriteLine\(\\\$_\); exit 1 \}\z/s,
    'one companion crash command makes CIM inspection errors fatal' );

my $threadless_pin = File::Spec->catfile( $Bin, '1253-issue595-threadless-https-serve.t' );
open my $threadless_fh, '<', $threadless_pin or die "cannot read $threadless_pin: $!";
my $threadless_text = do { local $/; <$threadless_fh> };
close $threadless_fh or die "cannot close $threadless_pin: $!";
like( $threadless_text, qr/my \$test_owner_pid = \$\$;\s*my \$serve_pid = spawn\(/s,
    'the END cleanup owner is captured before spawning the public HTTPS service' );

my $native_header = File::Spec->catfile( $repo_root, 'xlib', 'GoRoutineProcessNative.h' );
open my $native_fh, '<', $native_header or die "cannot read $native_header: $!";
my $native_text = do { local $/; <$native_fh> };
close $native_fh or die "cannot close $native_header: $!";
like( $native_text, qr/descriptor\.events\s*=\s*POLLIN\s*\|\s*POLLHUP\s*\|\s*POLLERR\s*\|\s*POLLNVAL/,
    'POSIX stdin EOF polling observes readable, hangup, error and invalid-descriptor events' );
like( $native_text, qr/if\s*\(descriptor\.revents\s*&\s*POLLNVAL\)\s*return\s+1/s,
    'an invalid POSIX stdin descriptor is treated as control-pipe EOF' );
like( $native_text, qr/if\s*\(descriptor\.revents\s*&\s*POLLIN\).*?if\s*\(available\s*>\s*0\).*?return\s+1/s,
    'readable stdin checks buffered bytes and recognizes an empty pipe as EOF' );
like( $native_text, qr/if\s*\(descriptor\.revents\s*&\s*\(POLLERR\s*\|\s*POLLHUP\)\)\s*return\s+1/s,
    'POSIX stdin poll error and hangup are terminal control-pipe EOF' );
like( $native_text, qr/ioctl\(STDIN_FILENO,\s*FIONREAD,\s*&available\).*available\s*>\s*0.*unexpected data on WebSocket companion control pipe/s,
    'unexpected buffered control data is surfaced instead of ignored' );
like( $native_text,
    qr/if\s*\(PeekNamedPipe\(input,\s*NULL,\s*0,\s*NULL,\s*&available,\s*NULL\)\)\s*\{\s*if\s*\(available\s*>\s*0\)\s*croak\("unexpected data on WebSocket companion control pipe after startup"\);\s*return 0;\s*\}/s,
    'Windows control-pipe polling rejects unexpected buffered bytes' );

my $readme = File::Spec->catfile( $repo_root, 'README.md' );
open my $readme_fh, '<', $readme or die "cannot read $readme: $!";
my $readme_text = do { local $/; <$readme_fh> };
close $readme_fh or die "cannot close $readme: $!";
like( $readme_text,
    qr/WebSocket service runs in a dedicated companion process and works without\s+interpreter threads/s,
    'README documents the companion process and threadless WebSocket support' );

my $module_pod = File::Spec->catfile( $repo_root, 'lib', 'Developer', 'Dashboard.pm' );
open my $pod_fh, '<', $module_pod or die "cannot read $module_pod: $!";
my $pod_text = do { local $/; <$pod_fh> };
close $pod_fh or die "cannot close $module_pod: $!";
like( $pod_text,
    qr/WebSocket service runs in a dedicated companion process and works without\s+interpreter threads/s,
    'Developer::Dashboard POD documents the same threadless WebSocket support' );

my $websocket_guide = File::Spec->catfile( $repo_root, 'docs', 'wiki', 'WebSocket-on-GoRoutine.md' );
open my $guide_fh, '<', $websocket_guide or die "cannot read $websocket_guide: $!";
my $guide_text = do { local $/; <$guide_fh> };
close $guide_fh or die "cannot close $websocket_guide: $!";
like( $guide_text,
    qr/dedicated\s+companion process.*control pipe.*works on Perl built without\s+interpreter threads/s,
    'the WebSocket design guide describes the process boundary and control pipe' );

my $setup_guide = File::Spec->catfile( $repo_root, 'docs', 'wiki', 'Setup.md' );
open my $setup_fh, '<', $setup_guide or die "cannot read $setup_guide: $!";
my $setup_text = do { local $/; <$setup_fh> };
close $setup_fh or die "cannot close $setup_guide: $!";
like( $setup_text,
    qr/WebSocket companion runs in a separate process.*without interpreter threads.*live streams/s,
    'the setup guide states that the product streams work without ithreads' );

my $issue_doc = File::Spec->catfile( $repo_root, 'doc', 'issue-595-threadless-companion.md' );
open my $issue_doc_fh, '<', $issue_doc or die "cannot read $issue_doc: $!";
my $issue_doc_text = do { local $/; <$issue_doc_fh> };
close $issue_doc_fh or die "cannot close $issue_doc: $!";
like( $issue_doc_text,
    qr/stdin pipe.*readiness.*identity.*session[- ]revocation/s,
    'the Issue 595 implementation note records readiness, identity and security seams' );

__END__

=head1 NAME

1256-issue595-windows-socket-bootstrap.t - protect the native Socket bootstrap

=head1 PURPOSE

This test protects the Windows dependency setup used by the Issue 595 native
platform pins. It requires both Perl's configured site architecture and site
library locations to lead module resolution, then checks that the workflow
binds an XS-backed loopback listener before the application pins run.

=head1 WHY THIS TEST EXISTS

The Windows dependency installer can select a Socket.pm and native XS pair
that loads but fails when a real listener is created. The pin checks that the
Perl bootstrap keeps installed site architecture and library paths ahead of
an older core Socket pair, then verifies that the Windows preflight places
configured site architecture and library paths on
C<PERL5LIB>, removes case-insensitive duplicate paths, reports the resolved
Socket.pm and the loaded Socket shared object recorded by DynaLoader, then
binds and listens on loopback before closing the socket. This catches native
socket setup failures before the application pins run and prints the paths
needed to diagnose them. The same pin checks that the companion's Windows
environment scrubber retains runtime bootstrap keys such as mixed-case
C<Path> while deleting unrelated caller variables.

=head1 WHEN TO USE IT

Run this test when changing the Issue 595 native-pins workflow or its Windows
dependency setup. It is a ticket-specific source check and does not replace the
native Windows service pin.

=head1 HOW TO USE IT

From the repository root, run:

  prove -lv t/1256-issue595-windows-socket-bootstrap.t

The test reads C<.github/workflows/issue-595-native-pins.yml> and checks that
the Windows setup considers both site paths without duplicating equivalent
entries, reports Socket.pm and its loaded native XS object, opens a loopback
listener, preserves C<PATH>, C<SystemRoot> and C<WINDIR> case-insensitively
while scrubbing caller variables, runs portable Issue 595 pins, and
propagates a failing test exit status to Actions. It also checks that the
active Perl in the macOS deciding step is 5.40 or newer and built without
ithreads before launching the threadless realtime and HTTPS pins.

=head1 EXAMPLES

Run the focused regression test after editing the workflow:

  prove -lv t/1256-issue595-windows-socket-bootstrap.t

Run it with the related public service test when changing Windows startup:

  prove -lv t/1251-issue595-public-serve-identity.t t/1256-issue595-windows-socket-bootstrap.t

=head1 IMPLEMENTATION

The test reads the workflow, shared WebSocket probe, public serve pins and
native process header as text. It checks Socket bootstrap, listener inspection,
test-owned END cleanup, spawn-owner ordering, Windows process-generation probes,
and POSIX stdin EOF handling. The Windows process probes must stop on CIM
inspection errors and return a nonzero process status rather than treating a
failed lookup as a missing process. The
EOF checks preserve explicit errors for unread control bytes and treat invalid
descriptors or terminal poll errors as control-pipe closure,
inspect readable bytes before accepting hangup, and refuse unexpected buffered
control data. The test exercises the pure Windows companion environment builder
with explicit Perl, Strawberry C runtime and system directories, and verifies
that the production spawn keeps C<clear_env> while supplying that minimal path.
It pins the Windows child scrubber to retain only that explicit C<PATH>,
C<SystemRoot>, and C<WINDIR> set, so socket DLLs remain loadable without
restoring arbitrary caller variables; non-Windows children do not retain that
Windows bootstrap set.
The test also checks that the deciding macOS step verifies its active Perl
version and threadless configuration before the two skip-capable acceptance
pins, plus the user-facing threadless companion documentation. It does not
execute PowerShell, install modules, or contact CPAN. The Windows workflow
performs the runtime bind/listen preflight and includes its resolved module
and loaded native extension paths in visible diagnostics. The probe
distinguishes an empty listener query from a PowerShell provider error and
rejects nonblank listener-owner output that is not a PID.

=head1 USED BY

The Issue 595 native-pins workflow runs the public service identity pin on
Windows. This source regression test protects that workflow's dependency setup
from a Socket module/native-extension mismatch.

=cut
