#!/usr/bin/env perl

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Encode qw(decode encode);
use MIME::Base64 qw(decode_base64);
use FindBin qw($Bin);
use Test::More tests => 127;
use Errno qw(EACCES ENOENT);
use Time::HiRes qw(CLOCK_MONOTONIC clock_gettime time sleep);

use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Developer::Dashboard::GoRoutine qw(close_stdin process_exited spawn terminate_process wait_process write_stdin);
use Developer::Dashboard::Platform qw(is_real_windows windows_acl_is_owner_only);
use Developer::Dashboard::WebSocket::Companion;
use Developer::Dashboard::WebSocket::ControlChannel;
require Developer::Dashboard::WebSocket;

if ( $^O ne 'MSWin32' ) {
    no warnings 'redefine';
    *Developer::Dashboard::Platform::_windows_native_encoding = sub { return 'UTF-8' };
    *Developer::Dashboard::Platform::_windows_oem_encoding = sub { return 'UTF-8' };
}

local $ENV{SystemRoot} = 'C:\\Windows';

my %runtime_environment = (
    HOME                                => '/private/dashboard-home',
    DEVELOPER_DASHBOARD_STATE_ROOT     => '/private/dashboard-state',
    DEVELOPER_DASHBOARD_CONFIGS        => '/private/dashboard-configs',
    DEVELOPER_DASHBOARD_CONFIG_OVERLAY => '/private/dashboard-overlay',
    DEVELOPER_DASHBOARD_RUNTIME_LAYERS => "/private/layer-one\n/private/layer-two",
    DEVELOPER_DASHBOARD_BOOKMARKS      => '/private/dashboard-bookmarks',
    DEVELOPER_DASHBOARD_CHECKERS       => 'demo',
    TMPDIR                             => '/private/dashboard-tmp',
    SECRET_SENTINEL                    => 'must-not-enter-companion-environment',
);
my @runtime_keys = Developer::Dashboard::WebSocket::Companion::Environment::runtime_environment_keys();
my $runtime_pairs = Developer::Dashboard::WebSocket::_encode_environment_pairs(
    \%runtime_environment, \@runtime_keys );
my $restored_runtime = Developer::Dashboard::WebSocket::Companion::_environment_from_pairs(
    $runtime_pairs, \@runtime_keys );
is_deeply( $restored_runtime,
    { map { $_ => $runtime_environment{$_} } grep { exists $runtime_environment{$_} } @runtime_keys },
    'the framed runtime environment preserves configured path roots and excludes unrelated values' );
my $command_pairs = Developer::Dashboard::WebSocket::_encode_environment_pairs( \%runtime_environment );
my $restored_command = Developer::Dashboard::WebSocket::Companion::_environment_from_pairs($command_pairs);
is_deeply( $restored_command, \%runtime_environment,
    'the command environment keeps its full parent snapshot separately from companion bootstrap state' );
my $command_environment_overlay;
{
    no warnings 'redefine';
    no warnings 'once';
    local *Developer::Dashboard::EnvLoader::load_skill_runtime_layers = sub {
        $ENV{LAYER_ONLY}     = 'from-layer';
        $ENV{REPLACED_VALUE} = 'from-layer';
        return 1;
    };
    $command_environment_overlay = Developer::Dashboard::WebSocket::_command_env_overlay(
        { command_environment => { PARENT_ONLY => 'preserve-me', REPLACED_VALUE => 'parent' }, paths => {} },
        bless( {}, 'Local::Issue595CommandEnvironmentDispatcher' ),
        'sample',
        { skill_path => '/skill', command_name => 'run', env_skill_layers => [] },
    );
}
is_deeply( $command_environment_overlay,
    {
        PARENT_ONLY   => 'preserve-me',
        SKILL_ONLY    => 'from-skill',
        LAYER_ONLY    => 'from-layer',
        REPLACED_VALUE => 'from-layer',
    },
    'command environment includes unchanged parent values and skill-layer additions and overrides' );
my $checker_runtime_environment;
eval {
    my @keys = Developer::Dashboard::WebSocket::Companion::Environment::runtime_environment_keys();
    my $pairs = Developer::Dashboard::WebSocket::_encode_environment_pairs(
        { DEVELOPER_DASHBOARD_CHECKERS => 'demo', PRIVATE_SENTINEL => 'excluded' }, \@keys );
    $checker_runtime_environment = Developer::Dashboard::WebSocket::Companion::_environment_from_pairs(
        $pairs, \@keys );
    1;
};
is_deeply( $checker_runtime_environment, { DEVELOPER_DASHBOARD_CHECKERS => 'demo' },
    'the shared companion allowlist transfers the checker filter and excludes unrelated values' );
my $registry_race_path = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'registry-race' );
open my $registry_race_fh, '>:raw', $registry_race_path
  or die "cannot create the registry replacement race fixture: $!";
print {$registry_race_fh} "written-snapshot\n" or die "cannot write the registry race fixture: $!";
close $registry_race_fh or die "cannot close the registry race fixture: $!";
my $registry_race_server = bless {
    running      => 1,
    registry_file => $registry_race_path,
    producer_map => { previously_published => 1 },
}, 'Developer::Dashboard::WebSocket';
my $registry_race_ok;
{
    no warnings 'redefine';
    no warnings 'once';
    local *Developer::Dashboard::WebSocket::_open_registry_for_read = sub {
        $! = ENOENT;
        return;
    };
    $registry_race_ok = eval { $registry_race_server->_drain_registry; 1 };
}
ok( $registry_race_ok, 'a registry replacement disappearing before open is treated as a transient snapshot race' );
is_deeply( $registry_race_server->{producer_map}, { previously_published => 1 },
    'a transient registry replacement race keeps the last complete producer snapshot' );
my $stop_ready_file = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'ready-frame' );
open my $stop_ready_fh, '>:raw', $stop_ready_file
  or die "cannot create the stop readiness cleanup fixture: $!";
print {$stop_ready_fh} 'ready' or die "cannot write the stop readiness cleanup fixture: $!";
close $stop_ready_fh or die "cannot close the stop readiness cleanup fixture: $!";
my $wait_process_calls = 0;
my $ready_remove_calls = 0;
my $retryable_stop = bless { pid => 765432, ready_file => $stop_ready_file },
  'Developer::Dashboard::WebSocket::Companion';
my $first_stop_result;
{
    no warnings 'redefine';
    no warnings 'once';
    local *Developer::Dashboard::WebSocket::Companion::close_stdin = sub { return 1 };
    local *Developer::Dashboard::WebSocket::Companion::process_exited = sub { return 1 };
    local *Developer::Dashboard::WebSocket::Companion::wait_process = sub {
        $wait_process_calls++;
        return 0;
    };
    local *Developer::Dashboard::WebSocket::Companion::_remove_ready_file = sub {
        $ready_remove_calls++;
        if ( $ready_remove_calls == 1 ) {
            $! = EACCES;
            return;
        }
        CORE::unlink($_[0]) or die "cannot remove injected ready file: $!";
        return 1;
    };
    $first_stop_result = eval { $retryable_stop->stop; 1 };
    my $first_stop_error = $@;
    ok( !$first_stop_result, 'a readiness cleanup failure remains visible after child reaping' );
    like( $first_stop_error, qr/cannot remove WebSocket companion readiness file/,
        'the readiness cleanup failure names the operation' );
    is( $wait_process_calls, 1, 'the successful child exit is captured once before cleanup retries' );
    my $retry_stop_result = eval { $retryable_stop->stop; 1 };
    ok( $retry_stop_result, 'stop can retry readiness cleanup after the child has already been reaped' );
    is( $wait_process_calls, 1, 'a cleanup retry does not reap the already-reaped pid again' );
}
my $invalid_environment = eval {
    Developer::Dashboard::WebSocket::Companion::_environment_from_pairs( [ ['%%%=', ''] ] );
    1;
};
ok( !$invalid_environment, 'a malformed encoded environment key is rejected' );
like( $@, qr/invalid encoded environment/, 'malformed environment diagnostics are explicit' );
my $invalid_allowlist = eval {
    Developer::Dashboard::WebSocket::_encode_environment_pairs( \%runtime_environment, [undef] );
    1;
};
ok( !$invalid_allowlist, 'a malformed runtime environment allowlist is rejected' );
like( $@, qr/environment keys must be non-empty scalars/, 'malformed allowlist diagnostics are explicit' );
is_deeply( Developer::Dashboard::WebSocket::_encode_environment_pairs( { OMIT_ME => undef } ), [],
    'undefined environment entries are omitted because they are not set in the process environment' );

my %owned_test_children;
END { _cleanup_owned_test_children() }

my $publication_error = eval {
    Developer::Dashboard::WebSocket::Companion::_fail_startup_challenge_publish(
        'private-challenge.tmp',
        "original challenge publication failure\n",
        sub { $! = EACCES; return 0 },
    );
    1;
};
ok( !$publication_error, 'failed temporary-file cleanup keeps publication failure fatal' );
like( $@, qr/original challenge publication failure/,
    'temporary cleanup failure preserves the original publication error' );
like( $@, qr/cannot remove temporary WebSocket companion challenge file/,
    'temporary cleanup failure is included in the surfaced error' );
my $close_failure = eval {
    Developer::Dashboard::WebSocket::Companion::_fail_startup_challenge_publish(
        'private-challenge.tmp',
        "original ACL protection failure\n",
        sub { return 1 },
        "cannot close challenge temp file after ACL failure: injected close error\n",
    );
    1;
};
ok( !$close_failure, 'an ACL publication failure remains fatal when closing its temporary file fails' );
like( $@, qr/original ACL protection failure.*cannot close challenge temp file after ACL failure: injected close error/s,
    'the ACL failure and close failure are both retained in the surfaced diagnostic' );

my $challenge = 'a' x 64;
my $valid_token = eval {
    Developer::Dashboard::WebSocket::Companion::_validate_startup_token( $challenge, $challenge );
    1;
};
ok( $valid_token, 'the exact child-generated startup token is accepted' );
my $missing_token = eval {
    Developer::Dashboard::WebSocket::Companion::_validate_startup_token( undef, $challenge );
    1;
};
ok( !$missing_token, 'a missing startup token is rejected' );
my $wrong_token = eval {
    Developer::Dashboard::WebSocket::Companion::_validate_startup_token( 'b' x 64, $challenge );
    1;
};
ok( !$wrong_token, 'a different well-formed startup token is rejected' );

my $unowned = Developer::Dashboard::WebSocket::Companion->new;
my $unowned_sent = eval { $unowned->send_message( { type => 'command', command => 'd2.ws.status' } ); 1 };
ok( !$unowned_sent, 'an unstarted controller cannot submit a control command' );
like( $@, qr/is not running/i, 'an unowned command attempt fails with an explicit process-ownership error' );

my $stuck_owner = Developer::Dashboard::WebSocket::Companion->new;
$stuck_owner->{pid} = 4242;
my $companion_exited = 0;
my @companion_stop_calls;
my $fake_time = 0;
my $stuck_stop = eval {
    no warnings qw(redefine once);
    local *Developer::Dashboard::WebSocket::Companion::time = sub { $fake_time };
    local *Developer::Dashboard::WebSocket::Companion::sleep = sub { $fake_time += $_[0] };
    local *Developer::Dashboard::WebSocket::Companion::close_stdin = sub { push @companion_stop_calls, 'close'; 1 };
    local *Developer::Dashboard::WebSocket::Companion::process_exited = sub { return $companion_exited };
    local *Developer::Dashboard::WebSocket::Companion::terminate_process = sub {
        push @companion_stop_calls, "signal:$_[1]";
        return 1;
    };
    local *Developer::Dashboard::WebSocket::Companion::wait_process = sub { push @companion_stop_calls, 'wait'; return 0 };
    $stuck_owner->stop;
    1;
};
ok( !$stuck_stop, 'a companion that ignores control-pipe EOF reports a bounded stop failure' );
like( $@, qr/remains owned.*retry/i, 'the stop failure says the child remains owned for retry' );
is( $stuck_owner->pid, 4242, 'the controller retains the child pid after a bounded stop failure' );
is_deeply( \@companion_stop_calls, ['close'], 'stop does not signal or reap a live companion that may own producers' );
$companion_exited = 1;
my $retried_stop = eval {
    no warnings qw(redefine once);
    local *Developer::Dashboard::WebSocket::Companion::time = sub { $fake_time };
    local *Developer::Dashboard::WebSocket::Companion::sleep = sub { $fake_time += $_[0] };
    local *Developer::Dashboard::WebSocket::Companion::close_stdin = sub { push @companion_stop_calls, 'close'; 1 };
    local *Developer::Dashboard::WebSocket::Companion::process_exited = sub { return $companion_exited };
    local *Developer::Dashboard::WebSocket::Companion::wait_process = sub { push @companion_stop_calls, 'wait'; return 0 };
    $stuck_owner->stop;
};
ok( $retried_stop, 'stop can be retried after the owned child exits' );
is( $stuck_owner->pid, undef, 'a later successful retry releases the child ownership' );

my $scratch = tempdir( CLEANUP => 1 );
my $acl_set_path = File::Spec->catfile( $scratch, 'private-challenge.tmp' );
open my $acl_set_fh, '>', $acl_set_path or die "cannot create ACL setter fixture: $!";
close $acl_set_fh or die "cannot close ACL setter fixture: $!";
my @acl_set_calls;
{
    no warnings 'redefine';
    local $ENV{DD_TEST_MODE};
    delete $ENV{DD_TEST_MODE};
    local *Developer::Dashboard::Platform::_windows_current_user = sub { 'DOMAIN\\user' };
    local *Developer::Dashboard::Platform::_windows_native_encoding = sub { return 'UTF-8' };
    local *Developer::Dashboard::Platform::_bounded_acl_capture = sub {
        push @acl_set_calls, [@_];
        return ( '', '', 0, 0, 3000 );
    };
    is( Developer::Dashboard::Platform::windows_acl_set_owner_only($acl_set_path), $acl_set_path,
        'owner-only challenge protection returns the protected file path' );
}
is_deeply( \@acl_set_calls,
    [
        [ File::Spec::Win32->catfile( 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe' ),
          '-NoLogo', '-NoProfile', '-NonInteractive', '-EncodedCommand', $acl_set_calls[0][5] ],
    ],
    'challenge ACL uses one bounded PowerShell ACL invocation' );
my $acl_script = decode( 'UTF-16LE', decode_base64( $acl_set_calls[0][5] ) );
my @acl_data = $acl_script =~ /FromBase64String\('([A-Za-z0-9+\/=]+)'\)/g;
is_deeply( [ map { decode( 'UTF-8', decode_base64($_) ) } @acl_data ],
    [ $acl_set_path, 'DOMAIN\\user' ],
    'challenge ACL passes the path and Windows identity as encoded data' );
unlike( $acl_script, qr/\Q$acl_set_path\E|DOMAIN\\user/,
    'challenge ACL does not interpolate path or identity into PowerShell source' );
my $native_byte_path = 'C:\\dashboard\\' . pack( 'C', 0x80 );
my $native_byte_user = 'DOMAIN\\' . pack( 'C', 0x80 );
my $unicode_path = 'C:\\dashboard\\' . chr(0x20ac);
my $unicode_user = 'DOMAIN\\' . chr(0x20ac);
my ( $byte_path_args, $byte_user_args, $unicode_path_args, $unicode_user_args );
{
    no warnings 'redefine';
    local *Developer::Dashboard::Platform::_windows_native_encoding = sub { return 'cp1252' };
    $byte_path_args = [ Developer::Dashboard::Platform::_windows_owner_only_acl_command(
        $native_byte_path, 'DOMAIN\\user', 0 ) ];
    $byte_user_args = [ Developer::Dashboard::Platform::_windows_owner_only_acl_command(
        'C:\\dashboard\\user', $native_byte_user, 0 ) ];
    $unicode_path_args = [ Developer::Dashboard::Platform::_windows_owner_only_acl_command(
        $unicode_path, 'DOMAIN\\user', 0 ) ];
    $unicode_user_args = [ Developer::Dashboard::Platform::_windows_owner_only_acl_command(
        'C:\\dashboard\\user', $unicode_user, 0 ) ];
}
my $decode_acl_arguments = sub {
    my ($args) = @_;
    my $script = decode( 'UTF-16LE', decode_base64( $args->[5] ) );
    my @values = $script =~ /FromBase64String\('([A-Za-z0-9+\/=]+)'\)/g;
    return [ map { decode( 'UTF-8', decode_base64($_) ) } @values ];
};
is_deeply( $decode_acl_arguments->($byte_path_args), [ $unicode_path, 'DOMAIN\\user' ],
    'owner-only ACL builder decodes a CP1252 path byte before UTF-8 encoding' );
is_deeply( $decode_acl_arguments->($byte_user_args), [ 'C:\\dashboard\\user', $unicode_user ],
    'owner-only ACL builder decodes a CP1252 identity byte before UTF-8 encoding' );
is_deeply( $decode_acl_arguments->($unicode_path_args), [ $unicode_path, 'DOMAIN\\user' ],
    'owner-only ACL builder preserves an already-decoded Unicode path' );
is_deeply( $decode_acl_arguments->($unicode_user_args), [ 'C:\\dashboard\\user', $unicode_user ],
    'owner-only ACL builder preserves an already-decoded Unicode identity' );
like( $acl_script, qr/SetAccessRuleProtection\(\$true,\s*\$false\)/,
    'challenge ACL disables inheritance and discards inherited ACEs' );
like( $acl_script, qr/RemoveAccessRuleSpecific/,
    'challenge ACL removes pre-existing explicit ACEs' );
like( $acl_script, qr/FileSystemAccessRule/,
    'challenge ACL adds an explicit owner access rule' );
like( $acl_script, qr/Set-Acl -LiteralPath \$path -AclObject \$acl/,
    'challenge ACL writes the protected ACL to the literal path' );
my @acl_failed_calls;
{
    no warnings 'redefine';
    local $ENV{DD_TEST_MODE};
    delete $ENV{DD_TEST_MODE};
    local *Developer::Dashboard::Platform::_windows_current_user = sub { 'DOMAIN\\user' };
    local *Developer::Dashboard::Platform::_windows_native_encoding = sub { return 'UTF-8' };
    local *Developer::Dashboard::Platform::_bounded_acl_capture = sub {
        push @acl_failed_calls, [@_];
        return ( '', "injected ACL failure\n", 1, 0, 3000 );
    };
    my $acl_failed = eval {
        Developer::Dashboard::Platform::windows_acl_set_owner_only($acl_set_path);
        1;
    };
    ok( !$acl_failed, 'a failed owner-only ACL invocation remains fatal' );
    like( $@, qr/Unable to set owner-only ACL/, 'the ACL failure names the failed operation' );
}
is_deeply( \@acl_failed_calls,
    [ [ File::Spec::Win32->catfile( 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe' ),
        '-NoLogo', '-NoProfile', '-NonInteractive', '-EncodedCommand', $acl_failed_calls[0][5] ] ],
    'a failed owner-only ACL call is surfaced without partial continuation' );
my @acl_grant_failed_calls;
{
    no warnings 'redefine';
    local $ENV{DD_TEST_MODE};
    delete $ENV{DD_TEST_MODE};
    local *Developer::Dashboard::Platform::_windows_current_user = sub { 'DOMAIN\\user' };
    local *Developer::Dashboard::Platform::_windows_native_encoding = sub { return 'UTF-8' };
    local *Developer::Dashboard::Platform::_bounded_acl_capture = sub {
        push @acl_grant_failed_calls, [@_];
        return ( '', "injected grant failure\n", 1, 0, 3000 );
    };
    my $acl_grant_failed = eval {
        Developer::Dashboard::Platform::windows_acl_set_owner_only($acl_set_path);
        1;
    };
    ok( !$acl_grant_failed, 'a failed owner-only grant remains fatal after reset succeeds' );
    like( $@, qr/PowerShell exited 1: injected grant failure/,
        'a failed ACL operation preserves its grant failure diagnostic' );
}
is_deeply( \@acl_grant_failed_calls,
    [
        [ File::Spec::Win32->catfile( 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe' ),
          '-NoLogo', '-NoProfile', '-NonInteractive', '-EncodedCommand', $acl_grant_failed_calls[0][5] ],
    ],
    'a failed owner-only grant remains in the single bounded ACL invocation' );
my $requested_acl_path = 'd:/a/runner_temp/challenge.tmp';
my $rendered_acl_path = 'D:\\A\\RUNNER_TEMP\\CHALLENGE.TMP';
my $rendered_acl_output = "$rendered_acl_path DOMAIN\\user:(F)\r\nSuccessfully processed 1 files; Failed processing 0 files\r\n";
my @acl_capture_argv;
my $rendered_aces;
{
    no warnings 'redefine';
    local *Developer::Dashboard::Platform::_windows_native_encoding = sub { return 'UTF-8' };
    local *Developer::Dashboard::Platform::_windows_oem_encoding = sub { return 'UTF-8' };
    local *Developer::Dashboard::Platform::_bounded_acl_capture = sub {
        @acl_capture_argv = @_;
        return ( $rendered_acl_output, '', 0, 0, 3000 );
    };
    $rendered_aces = Developer::Dashboard::Platform::_windows_icacls_aces($requested_acl_path);
}
is_deeply( \@acl_capture_argv,
    [ File::Spec::Win32->catfile( 'C:\\Windows', 'System32', 'icacls.exe' ), $requested_acl_path ],
    'the ACL parser uses the System32 tool through the bounded native capture' );
is_deeply( $rendered_aces, [ [ 'DOMAIN\\user', '(F)' ] ],
    'the ACL parser accepts a Windows-normalized path prefix and preserves the exact ACE' );
my $unicode_acl_path = 'C:\\Users\\Jos' . chr(0x00E9) . '\\challenge.tmp';
my $unicode_acl_user = 'ACME\\Jos' . chr(0x00E9);
my $ansi_acl_path = encode( 'cp1252', $unicode_acl_path );
my $oem_acl_output = encode( 'cp437', $unicode_acl_path . ' ' . $unicode_acl_user . ":(F)\r\n" );
my ( $decoded_acl_aces, $decoded_acl_user, $decoded_whoami_user, $decoded_acl_failure );
{
    no warnings 'redefine';
    local *Developer::Dashboard::Platform::_windows_native_encoding = sub { return 'cp1252' };
    local *Developer::Dashboard::Platform::_windows_oem_encoding = sub { return 'cp437' };
    local $ENV{USERDOMAIN} = 'ACME';
    local $ENV{USERNAME} = encode( 'cp1252', 'Jos' . chr(0x00E9) );
    local *Developer::Dashboard::Platform::_bounded_acl_capture = sub {
        return ( $oem_acl_output, '', 0, 0, 3000 );
    };
    $decoded_acl_aces = Developer::Dashboard::Platform::_windows_icacls_aces($ansi_acl_path);
    $decoded_acl_user = Developer::Dashboard::Platform::_windows_current_user();
    $decoded_acl_failure = Developer::Dashboard::Platform::_windows_acl_owner_only_failure_reason(
        $unicode_acl_path, $decoded_acl_user, $decoded_acl_aces );
    local $ENV{USERDOMAIN};
    local $ENV{USERNAME};
    delete @ENV{qw(USERDOMAIN USERNAME)};
    local *Developer::Dashboard::Platform::_bounded_acl_capture = sub {
        return ( encode( 'cp437', $unicode_acl_user . "\r\n" ), '', 0, 0, 3000 );
    };
    $decoded_whoami_user = Developer::Dashboard::Platform::_windows_current_user();
}
is_deeply( $decoded_acl_aces, [ [ $unicode_acl_user, '(F)' ] ],
    'ACL output is decoded as OEM text and its Unicode path prefix is stripped by character length' );
is( $decoded_acl_user, $unicode_acl_user,
    'environment account bytes are decoded with the ANSI code page before comparison' );
is( $decoded_whoami_user, $unicode_acl_user,
    'whoami output is decoded with the OEM code page before returning identity text' );
is( $decoded_acl_failure,
    undef, 'ANSI environment identity matches the same OEM-rendered ACL identity as Unicode' );
my $mixed_domain = 'ACM' . chr(0x00E9);
my $mixed_username = 'Jos' . chr(0x20AC);
my ( $mixed_identity, @mixed_native_values );
{
    no warnings 'redefine';
    my $native_text = \&Developer::Dashboard::Platform::_windows_native_text;
    local *Developer::Dashboard::Platform::_windows_native_encoding = sub { return 'cp1252' };
    local *Developer::Dashboard::Platform::_windows_native_text = sub {
        push @mixed_native_values, $_[0];
        return $native_text->(@_);
    };
    local $ENV{USERDOMAIN} = $mixed_domain;
    local $ENV{USERNAME} = encode( 'cp1252', $mixed_username );
    $mixed_identity = Developer::Dashboard::Platform::_windows_current_user();
}
is( $mixed_identity, $mixed_domain . '\\' . $mixed_username,
    'mixed Unicode domain and ANSI username are decoded separately before joining' );
is_deeply( \@mixed_native_values, [ encode( 'cp1252', $mixed_username ), $mixed_domain ],
    'the native decoder receives domain and username as separate source values' );
my ( $supported_oem_encoding, $unsupported_oem_error );
{
    $supported_oem_encoding = Developer::Dashboard::Platform::_windows_oem_encoding_name(437);
    eval { Developer::Dashboard::Platform::_windows_oem_encoding_name(99999); 1 };
    $unsupported_oem_error = $@;
}
is( $supported_oem_encoding, 'cp437', 'supported OEM code pages resolve to their Encode name' );
like( $unsupported_oem_error, qr/99999.*no Encode mapping/i,
    'unsupported OEM code pages fail with the numeric page in the diagnostic' );
my $powershell_child_environment;
{
    local $ENV{SystemRoot} = 'C:\\Windows';
    local $ENV{ProgramFiles} = 'C:\\Program Files';
    local $ENV{USERPROFILE} = 'C:\\Users\\runner';
    local $ENV{PSModulePath} = 'C:\\Program Files\\PowerShell\\7\\Modules';
    $powershell_child_environment = Developer::Dashboard::Platform::_windows_powershell_environment();
}
is( $powershell_child_environment->{PSModulePath}, join( ';',
        'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\Modules',
        'C:\\Program Files\\WindowsPowerShell\\Modules',
        'C:\\Users\\runner\\Documents\\WindowsPowerShell\\Modules' ),
    'Windows PowerShell receives only its system, program and user module directories' );
unlike( $powershell_child_environment->{PSModulePath}, qr{\\PowerShell\\7(?:\\|;|\z)}i,
    'PowerShell 7 module directories are excluded from the Windows PowerShell child environment' );
my $safe_optional_powershell_environment;
{
    local $ENV{SystemRoot} = 'C:\\Windows';
    local $ENV{ProgramFiles} = 'C:\\Program Files';
    local $ENV{USERPROFILE} = 'C:\\Users\\runner;C:\\unsafe';
    $safe_optional_powershell_environment = Developer::Dashboard::Platform::_windows_powershell_environment();
}
is( $safe_optional_powershell_environment->{PSModulePath}, join( ';',
        'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\Modules',
        'C:\\Program Files\\WindowsPowerShell\\Modules' ),
    'an unsafe optional profile module path is excluded without failing ACL setup' );
my $captured_powershell_spawn_options;
{
    no warnings 'redefine';
    local $^O = 'MSWin32';
    local $ENV{SystemRoot} = 'C:\\Windows';
    local $ENV{ProgramFiles} = 'C:\\Program Files';
    local $ENV{USERPROFILE} = 'C:\\Users\\runner';
    local $ENV{PSModulePath} = 'C:\\Program Files\\PowerShell\\7\\Modules';
    local *Developer::Dashboard::GoRoutine::spawn = sub {
        my ( $argv, $options ) = @_;
        $captured_powershell_spawn_options = $options;
        return 7654;
    };
    local *Developer::Dashboard::Platform::_collect_acl_spawn = sub { return 0 };
    Developer::Dashboard::Platform::_bounded_acl_capture(
        File::Spec::Win32->catfile( $ENV{SystemRoot}, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe' ),
        '-NoProfile' );
}
is_deeply( $captured_powershell_spawn_options,
    {
        process_group => 1,
        job_object    => 1,
        env           => $powershell_child_environment,
    }, 'the bounded Windows PowerShell spawn receives the filtered module environment' );
my @identity_probe_commands;
my ( $canonical_identity_ok, $canonical_identity_reason );
{
    no warnings qw(redefine once);
    local $ENV{USERNAME} = 'runneradmin';
    local $ENV{USERDOMAIN} = 'ENVIRONMENT-DOMAIN';
    local $ENV{SystemRoot} = 'C:\\Windows';
    local *Developer::Dashboard::Platform::is_real_windows = sub { 1 };
    local *Developer::Dashboard::Platform::_bounded_acl_capture = sub {
        my ($command) = @_;
        if ( $command =~ /(?:\\|\/)whoami\.exe\z/i ) {
            push @identity_probe_commands, $command;
            return ( "CANONICAL\\runneradmin\n", '', 0, 0, 10 );
        }
        return ( "$acl_set_path CANONICAL\\runneradmin:(F)\n", '', 0, 0, 10 );
    };
    ( $canonical_identity_ok, $canonical_identity_reason ) =
      Developer::Dashboard::Platform::windows_acl_is_owner_only($acl_set_path);
}
is( $canonical_identity_ok, 1,
    'a canonical whoami identity verifies the owner when the environment domain alias differs' );
is_deeply( \@identity_probe_commands,
    [ File::Spec::Win32->catfile( 'C:\\Windows', 'System32', 'whoami.exe' ) ],
    'the owner identity fallback invokes the absolute System32 whoami only after a principal mismatch' );

my $acl_reason_cases = [
    [ undef, [ [ 'DOMAIN\\user', '(F)' ] ], 'identity-unavailable', 'missing owner identity' ],
    [ 'DOMAIN\\user', undef, 'acl-unavailable', 'unreadable ACL' ],
    [ 'DOMAIN\\user', {}, 'invalid-acl-data', 'invalid ACL container' ],
    [ 'DOMAIN\\user', [], 'empty-dacl', 'empty ACL' ],
    [ 'DOMAIN\\user', [ ['DOMAIN\\user'] ], 'malformed-entry', 'malformed ACE' ],
    [ 'DOMAIN\\user', [ [ 'DOMAIN\\other', '(F)' ] ], 'non-owner-entry', 'different principal' ],
    [ 'DOMAIN\\user', [ [ 'DOMAIN\\user', '(I)(F)' ] ], 'inherited-entry', 'inherited access' ],
    [ 'DOMAIN\\user', [ [ 'DOMAIN\\user', '(DENY)(F)' ] ], 'denied-entry', 'deny ACE' ],
    [ 'DOMAIN\\user', [ [ 'DOMAIN\\user', '(IO)(F)' ] ], 'inherit-only-entry', 'inherit-only ACE' ],
    [ 'DOMAIN\\user', [ [ 'DOMAIN\\user', '(N)' ] ], 'no-access-entry', 'no-access ACE' ],
    [ 'DOMAIN\\user', [ [ 'DOMAIN\\user', '(R)' ] ], 'missing-full-control', 'insufficient rights' ],
    [ 'DOMAIN\\user', [ [ 'DOMAIN\\user', '(F)' ] ], 'missing-directory-inheritance', 'directory without inherit flags' ],
];
my $acl_reason_file = File::Spec->catfile( $scratch, 'acl-reason-file' );
open my $acl_reason_fh, '>', $acl_reason_file or die "cannot create ACL reason fixture: $!";
close $acl_reason_fh or die "cannot close ACL reason fixture: $!";
my $malformed_acl_output = "$acl_reason_file DOMAIN\\user:(F)\r\n"
  . "DOMAIN\\other:(F) unparsed-entry\r\n"
  . "Successfully processed 1 files; Failed processing 0 files\r\n";
{
    no warnings 'redefine';
    local *Developer::Dashboard::Platform::is_real_windows = sub { 1 };
    local *Developer::Dashboard::Platform::_windows_current_user = sub { 'DOMAIN\\user' };
    local *Developer::Dashboard::Platform::_bounded_acl_capture = sub {
        return ( $malformed_acl_output, '', 0, 0, 3000 );
    };
    my ( $malformed_verdict, $malformed_reason ) =
      Developer::Dashboard::Platform::windows_acl_is_owner_only($acl_reason_file);
    ok( !defined $malformed_verdict,
        'a malformed ACE-like icacls line prevents an owner-only verdict' );
    is( $malformed_reason, 'acl-unavailable',
        'malformed raw ACL output is reported as unverifiable without exposing ACE details' );
}
for my $case ( @{$acl_reason_cases} ) {
    my ( $user, $aces, $expected_reason, $label ) = @{$case};
    my $reason = Developer::Dashboard::Platform::_windows_acl_owner_only_failure_reason(
        $label eq 'directory without inherit flags' ? $scratch : $acl_reason_file,
        $user,
        $aces,
    );
    is( $reason, $expected_reason, "ACL failure reason classifies $label without ACE details" );
    unlike( defined $reason ? $reason : '', qr/DOMAIN|user|other|\(F\)|\(R\)/,
        "ACL failure reason for $label contains no identity or ACE text" );
}
my $valid_acl_reason = Developer::Dashboard::Platform::_windows_acl_owner_only_failure_reason(
    $acl_reason_file, 'DOMAIN\\user', [ [ 'DOMAIN\\user', '(F)' ] ],
);
ok( !defined $valid_acl_reason, 'a verified owner-only ACL has no failure category' );
{
    no warnings 'redefine';
    local *Developer::Dashboard::Platform::is_real_windows = sub { 1 };
    local *Developer::Dashboard::Platform::_windows_current_user = sub { 'DOMAIN\\user' };
    local *Developer::Dashboard::Platform::_windows_icacls_aces = sub {
        return [ [ 'DOMAIN\\other', '(F)' ] ];
    };
    is( Developer::Dashboard::Platform::windows_acl_is_owner_only($acl_reason_file), 0,
        'a readable policy violation remains a false verdict' );
    my ( $verified, $reason ) =
      Developer::Dashboard::Platform::windows_acl_is_owner_only($acl_reason_file);
    is( $verified, 0, 'list context returns the readable policy violation verdict' );
    is( $reason, 'non-owner-entry', 'list context explains the readable policy violation' );
}
{
    no warnings 'redefine';
    my $acl_reader_calls = 0;
    local *Developer::Dashboard::Platform::is_real_windows = sub { 1 };
    local *Developer::Dashboard::Platform::_windows_current_user = sub { undef };
    local *Developer::Dashboard::Platform::_windows_icacls_aces = sub {
        ++$acl_reader_calls;
        return [];
    };
    my ( $verified, $reason ) =
      Developer::Dashboard::Platform::windows_acl_is_owner_only($acl_reason_file);
    ok( !defined $verified, 'an unavailable owner identity remains undef' );
    is( $reason, 'identity-unavailable', 'list context explains why verification is unavailable' );
    is( $acl_reader_calls, 0, 'the ACL reader is not invoked when identity lookup fails' );
    ok( !defined Developer::Dashboard::Platform::windows_acl_is_owner_only($acl_reason_file),
        'scalar context preserves the existing undef verdict' );
}

my $diagnostic_log = File::Spec->catfile( $scratch, 'unpublished-challenge.log' );
open my $diagnostic_fh, '>', $diagnostic_log or die "cannot create diagnostic fixture: $!";
print {$diagnostic_fh} "cannot protect WebSocket companion challenge file: ACL verification failed\n";
close $diagnostic_fh or die "cannot close diagnostic fixture: $!";
my $missing_challenge_diagnostic = _challenge_publication_diagnostic(
    File::Spec->catfile( $scratch, 'not-published.challenge' ),
    $diagnostic_log,
);
like( $missing_challenge_diagnostic, qr/ACL verification failed/,
    'a missing challenge diagnostic includes the child startup log' );
my $rejected_log = File::Spec->catfile( $scratch, 'rejected-first-frame.log' );
my $library = File::Spec->catdir( $Bin, '..', 'lib' );
my $rejected_challenge = File::Spec->catfile( $scratch, 'rejected-first-frame.challenge' );
my $rejecting_child = spawn(
    [ $^X, "-I$library", '-MDeveloper::Dashboard::WebSocket::Companion',
      '-e', 'Developer::Dashboard::WebSocket::Companion::run_child()', '--', $rejected_challenge ],
    { stdin_pipe => 1, stdout => $rejected_log, stderr => $rejected_log },
);
ok( defined $rejecting_child && $rejecting_child =~ /\A[1-9][0-9]*\z/,
    'the isolated child is launched with a dedicated parent-to-child stdin pipe' );
BAIL_OUT('could not launch the command-shaped frame child') if !defined $rejecting_child;
$owned_test_children{$rejecting_child} = 1;
my $challenge_deadline = time() + 5;
while ( time() < $challenge_deadline && !-f $rejected_challenge && !process_exited($rejecting_child) ) {
    sleep 0.01;
}
ok( -f $rejected_challenge, 'the child publishes its private startup challenge before reading the first frame' );
if ( !-f $rejected_challenge ) {
    my $diagnostic = _challenge_publication_diagnostic( $rejected_challenge, $rejected_log );
    diag($diagnostic);
    _cleanup_owned_test_child($rejecting_child);
    BAIL_OUT($diagnostic);
}
my @challenge_stat = stat($rejected_challenge);
if ( is_real_windows() ) {
    ok( windows_acl_is_owner_only($rejected_challenge),
        'the startup challenge file has a verified owner-only Windows ACL' );
}
else {
    is( $challenge_stat[2] & 0777, 0600, 'the startup challenge file is private to its owner' );
}
unlink $rejected_challenge or die "cannot remove rejected-first-frame challenge: $!";
my $unowned_frame = Developer::Dashboard::WebSocket::ControlChannel->new->encode_frame(
    { type => 'command', command => 'd2.ws.status' },
);
my $written = write_stdin( $rejecting_child, $unowned_frame );
is( $written, length($unowned_frame), 'the unowned command-shaped first frame reaches the child pipe' );
close_stdin($rejecting_child);
my $rejected_exit = _wait_for_owned_test_child( $rejecting_child, 5, 'command-shaped startup frame child' );
delete $owned_test_children{$rejecting_child};
ok( defined $rejected_exit && $rejected_exit != 0,
    'the companion refuses a command-shaped frame instead of accepting it as startup' );
my $rejected_output = _read_file($rejected_log);
like( $rejected_output, qr/startup frame has an unsupported type/,
    'the first-frame refusal identifies the unsupported control message' );

my $truncated_log = File::Spec->catfile( $scratch, 'truncated-first-frame.log' );
my $truncated_challenge = File::Spec->catfile( $scratch, 'truncated-first-frame.challenge' );
my $truncated_child = spawn(
    [ $^X, "-I$library", '-MDeveloper::Dashboard::WebSocket::Companion',
      '-e', 'Developer::Dashboard::WebSocket::Companion::run_child()', '--', $truncated_challenge ],
    { stdin_pipe => 1, stdout => $truncated_log, stderr => $truncated_log },
);
ok( defined $truncated_child && $truncated_child =~ /\A[1-9][0-9]*\z/,
    'the truncated-frame child starts with its own inherited pipe' );
BAIL_OUT('could not launch the truncated-frame child') if !defined $truncated_child;
$owned_test_children{$truncated_child} = 1;
my $truncated_deadline = time() + 5;
while ( time() < $truncated_deadline && !-f $truncated_challenge && !process_exited($truncated_child) ) {
    sleep 0.01;
}
ok( -f $truncated_challenge, 'the truncated-frame child publishes its challenge' );
if ( !-f $truncated_challenge ) {
    my $diagnostic = _challenge_publication_diagnostic( $truncated_challenge, $truncated_log );
    diag($diagnostic);
    _cleanup_owned_test_child($truncated_child);
    BAIL_OUT($diagnostic);
}
my $partial_frame = pack( 'N', 32 ) . '{"type":"start"';
my $partial_written = write_stdin( $truncated_child, $partial_frame );
is( $partial_written, length($partial_frame), 'the test writes an incomplete first frame' );
close_stdin($truncated_child);
my $truncated_exit = _wait_for_owned_test_child( $truncated_child, 5, 'truncated startup frame child' );
delete $owned_test_children{$truncated_child};
ok( defined $truncated_exit && $truncated_exit != 0, 'the truncated first frame fails loudly' );
like( _read_file($truncated_log), qr/control frame was truncated/,
    'the original framing error remains visible after challenge cleanup' );
ok( !-e $truncated_challenge, 'a truncated first frame removes the challenge file' );

my $forced_cleanup_pid;
my $forced_cleanup_result;
{
    no warnings 'redefine';
    no warnings 'once';
    $owned_test_children{987654} = 1;
    local *main::process_exited = sub { return 0 };
    local *main::_cleanup_owned_test_child = sub {
        $forced_cleanup_pid = $_[0];
        return 1;
    };
    $forced_cleanup_result = _wait_for_owned_test_child( 987654, 0, 'injected startup refusal child' );
    delete $owned_test_children{987654};
}
ok( !defined $forced_cleanup_result,
    'a child requiring forced timeout cleanup is not reported as a successful refusal' );
is( $forced_cleanup_pid, 987654, 'a timed-out owned child is sent through owned-child cleanup' );

my $missing_token_exit = _reject_startup_frame(
    $library,
    File::Spec->catfile( $scratch, 'missing-token.log' ),
    { type => 'start', configuration => { mode => 'control-probe' } },
);
ok( defined $missing_token_exit && $missing_token_exit != 0,
    'the companion refuses a startup frame that omits its unguessable token' );

my $invalid_token_exit = _reject_startup_frame(
    $library,
    File::Spec->catfile( $scratch, 'invalid-token.log' ),
  { type => 'start', token => 'known-and-short', configuration => { mode => 'control-probe' } },
);
ok( defined $invalid_token_exit && $invalid_token_exit != 0,
    'the companion refuses a startup frame with a malformed token' );

my $early_probe = eval {
    _reject_startup_frame(
        $library,
        File::Spec->catfile( $scratch, 'early-startup-error.log' ),
        { type => 'start', token => $challenge, configuration => { mode => 'control-probe' } },
        sub { die "injected startup challenge read failure\n" },
    );
    1;
};
ok( !$early_probe && $@ =~ /injected startup challenge read failure/,
    'an early startup-frame failure remains visible after owned-child cleanup' );
is( _owned_test_child_count(), 0,
    'an early startup-frame failure closes, terminates if needed, and reaps its child' );
my $successful_child_exit = _reject_startup_frame(
    $library,
    File::Spec->catfile( $scratch, 'successful-startup.log' ),
    sub {
        return {
            type => 'start',
            token => $_[0],
            configuration => { mode => 'control-probe' },
        };
    },
);
is( $successful_child_exit, 0,
    'a successful child exit status of zero is returned instead of treated as setup failure' );
is( _owned_test_child_count(), 0, 'a successful child exit is reaped and removed from the ownership registry' );

my $ready_marker = File::Spec->catfile( $scratch, 'owned-control-ready.txt' );
my $owned = Developer::Dashboard::WebSocket::Companion->new;
END {
    local $?;
    eval { $owned->stop } if defined $owned;
}
my $owned_pid = $owned->start(
    { mode => 'control-probe', ready_dir => $scratch, control_eof_file => $ready_marker },
);
ok( defined $owned_pid && $owned_pid =~ /\A[1-9][0-9]*\z/ && $owned_pid != $$,
    'a caller can operate a distinct companion it started and owns' );
SKIP: {
    skip 'Windows does not expose POSIX process groups', 1 if $^O eq 'MSWin32';
    is( getpgrp($owned_pid), $owned_pid,
        'the companion has a process group separate from the web parent terminal group' );
}
opendir my $scratch_dir, $scratch or die "cannot inspect control-probe directory: $!";
my @challenge_files = grep { /\Add-ws-challenge-/ } readdir $scratch_dir;
closedir $scratch_dir or die "cannot close control-probe directory: $!";
is( scalar @challenge_files, 0, 'successful startup removes its private challenge file' );
my $ready_deadline = time() + 5;
my $ready_record;
while ( time() < $ready_deadline ) {
    $ready_record = _read_file($ready_marker);
    last if defined $ready_record && $ready_record eq "READY\n";
    last if process_exited($owned_pid);
    sleep 0.01;
}
ok( defined $ready_record && $ready_record eq "READY\n" && !process_exited($owned_pid),
    'the owned child consumes its first start frame and stays alive while the private pipe is open' );
my $stopped = $owned->stop;
is( _read_file($ready_marker), "READY\nEOF\n",
    'closing the owner pipe delivers EOF and shuts down the companion' );
ok( $stopped, 'the exact owned companion is reaped after pipe closure' );

sub _read_file {
    my ($path) = @_;
    return undef if !defined $path || !-f $path;
    open my $fh, '<', $path or die "cannot read '$path': $!";
    local $/;
    my $content = <$fh>;
    close $fh or die "cannot close '$path': $!";
    return $content;
}

# _challenge_publication_diagnostic($challenge_path, $child_log)
# Builds a failure report when a child exits without publishing its challenge.
# Input: expected challenge path and the child's combined output file. Output:
# a message that includes the path and exact child log, or an explicit empty-log
# marker when the child produced no output.
sub _challenge_publication_diagnostic {
    my ( $challenge_path, $child_log ) = @_;
    my $output = _read_file($child_log);
    $output = '(child log is empty)' if !defined $output || $output eq '';
    return "startup challenge was not published at '$challenge_path'; child log:\n$output";
}

sub _reject_startup_frame {
    my ( $library, $log, $message, $after_spawn ) = @_;
    my $challenge_file = $log . '.challenge';
    my $child = spawn(
        [ $^X, "-I$library", '-MDeveloper::Dashboard::WebSocket::Companion',
          '-e', 'Developer::Dashboard::WebSocket::Companion::run_child()', '--', $challenge_file ],
        { stdin_pipe => 1, stdout => $log, stderr => $log },
    );
    die "cannot spawn startup-token probe child\n" if !defined $child;
    $owned_test_children{$child} = 1;
    my $child_exit;
    my $setup_ok = eval {
        $after_spawn->($child) if defined $after_spawn;
        my $deadline = time() + 5;
        while ( time() < $deadline && !-f $challenge_file ) {
            sleep 0.01;
        }
        die "startup-token probe child did not publish its challenge\n" if !-f $challenge_file;
        open my $challenge_fh, '<:raw', $challenge_file
          or die "cannot read startup-token probe challenge: $!";
        local $/;
        my $challenge = <$challenge_fh>;
        close $challenge_fh or die "cannot close startup-token probe challenge: $!";
        unlink $challenge_file or die "cannot remove startup-token probe challenge: $!";
        die "startup-token probe child published a malformed challenge\n"
          if !defined $challenge || $challenge !~ /\A[0-9a-f]{64}\z/;
        my $frame_message = ref $message eq 'CODE' ? $message->($challenge) : $message;
        my $frame = Developer::Dashboard::WebSocket::ControlChannel->new->encode_frame($frame_message);
        my $written = write_stdin( $child, $frame );
        die "cannot write complete startup-token probe frame\n"
          if !defined $written || $written != length($frame);
        close_stdin($child);
        $child_exit = _wait_for_owned_test_child( $child, 5, 'startup-token probe child' );
        delete $owned_test_children{$child};
        1;
    };
    if ( !$setup_ok ) {
        my $original_error = $@ || "startup-token probe failed without an error\n";
        my $cleanup_error = eval { _cleanup_owned_test_child($child); 1 } ? '' : $@;
        die $original_error . ( length $cleanup_error ? "child cleanup failed: $cleanup_error" : '' );
    }
    return $child_exit;
}

# _wait_for_owned_test_child($pid, $timeout, $label)
# Waits for an owned child to exit before reaping it. Inputs are an owned PID,
# a non-negative timeout in seconds, and a diagnostic label. Output is the
# child's exit status, or undef after reporting a timeout and cleaning up.
sub _wait_for_owned_test_child {
    my ( $pid, $timeout, $label ) = @_;
    die "owned child wait requires a tracked positive PID\n"
      if !defined $pid || $pid !~ /\A[1-9][0-9]*\z/ || !exists $owned_test_children{$pid};
    die "owned child wait requires a non-negative timeout\n"
      if !defined $timeout || $timeout !~ /\A(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)\z/;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $timeout;
    my $exited = 0;
    while (1) {
        if (process_exited($pid)) {
            $exited = 1;
            last;
        }
        last if clock_gettime(CLOCK_MONOTONIC) >= $deadline;
        sleep 0.02;
    }
    if ( !$exited ) {
        diag "$label did not exit before the bounded child wait expired; cleaning it up";
        _cleanup_owned_test_child($pid);
        return;
    }
    return wait_process($pid);
}

# _cleanup_owned_test_child($pid)
# Closes the tracked child pipe, gives EOF a bounded chance to stop it, then
# terminates and reaps it if necessary. Input: an owned child pid. Output:
# true after reap; throws every inspection, termination, or reap error.
sub _cleanup_owned_test_child {
    my ($pid) = @_;
    return 1 if !exists $owned_test_children{$pid};
    close_stdin($pid);
    if ( !process_exited($pid) ) {
        my $deadline = time() + 2;
        while ( time() < $deadline && !process_exited($pid) ) {
            sleep 0.02;
        }
        if ( !process_exited($pid) ) {
            terminate_process( $pid, 'TERM' );
            my $term_deadline = time() + 1;
            while ( time() < $term_deadline && !process_exited($pid) ) {
                sleep 0.02;
            }
            terminate_process( $pid, 'KILL' ) if !process_exited($pid);
        }
    }
    wait_process($pid);
    delete $owned_test_children{$pid};
    return 1;
}

# _cleanup_owned_test_children()
# Cleans any tracked child left by an interrupted test path at END time.
# Input: no arguments. Output: true after cleanup or dies with cleanup errors;
# preserves the test process exit status while running.
sub _cleanup_owned_test_children {
    local $? = $?;
    my @errors;
    for my $pid ( sort { $a <=> $b } keys %owned_test_children ) {
        eval { _cleanup_owned_test_child($pid); 1 } or push @errors, $@;
    }
    die "test child END cleanup failed: " . join( '; ', @errors ) if @errors;
    return 1;
}

# _owned_test_child_count()
# Reports how many spawned test children remain under this file's ownership.
# Input: no arguments. Output: a non-negative integer.
sub _owned_test_child_count { return scalar keys %owned_test_children }

package Local::Issue595CommandEnvironmentDispatcher;

sub skill_env {
    return ( SKILL_ONLY => 'from-skill', REPLACED_VALUE => 'from-skill' );
}

__END__

=head1 NAME

t/1259-issue595-control-caller.t - pin private control caller ownership

=head1 PURPOSE

This test checks that Issue 595 companion control messages travel through the
owner's inherited stdin pipe, that an unstarted controller cannot send a
command, and that the child requires its one-time CSPRNG challenge in the
first C<start> frame. It checks acceptance of the exact challenge and refusal
of missing, malformed, and command-shaped frames. It also pins the fixed,
non-sensitive categories returned by the Windows owner-only ACL verifier,
preserving quiet scalar verdicts and the list-context reason used in the
companion startup error.
It also checks the shared parent/companion runtime allowlist, preserves
unchanged parent values in command environments, retains the last complete
producer map across a registry replacement race, isolates the POSIX companion
process group, and retries readiness cleanup without reaping an exited child
twice. Refusal children are polled to a monotonic deadline before reaping; a
timeout is a failed refusal check and invokes owned-child cleanup.

=head1 WHY IT EXISTS

The companion must not expose a tokenless localhost command listener. The
child publishes a private challenge with restrictive permissions: mode 0600 on
Unix and a verified current-user-only DACL on Windows. The parent returns it in
the first framed startup message, and the child compares it with the value held
in memory. The token is absent from arguments and environment variables and is
not repeated in later frames. A loopback address or a command-shaped record is
not proof that the caller owns the control channel. On Windows, startup must
stop when the challenge file's ACL cannot be verified. The verifier can report
a fixed category such as C<identity-unavailable> or C<non-owner-entry> without
disclosing account names or ACE contents. Its scalar check stays quiet for
callers that use a false verdict to initiate repair. The process controller
must retain the private parent-to-child pipe and first-frame startup protocol.

=head1 WHEN TO USE

Run this pin when changing companion control startup, message ownership, or
the process pipe boundary. The Linux-only production listener inspection
remains covered by C<t/1245-issue595-control-pipe.t>.

=head1 HOW TO USE

  d2 exec prove -blv t/1259-issue595-control-caller.t

The test launches isolated children with the native process API, checks
missing and malformed token refusal, then uses the public companion controller
in C<control-probe> mode to prove that a valid challenge travels in the
startup frame and that closing the owned pipe delivers EOF. The readiness
marker is polled until its complete C<READY> record is present, so observing
the file between open and write cannot create a false failure. On Windows the
pin inspects the challenge file's actual DACL rather than relying on POSIX
stat mode bits. The refusal helper tracks every spawned child until it is
reaped; early challenge read, validation, or frame failures close the private
pipe and perform bounded termination/reap cleanup without hiding the original
error. If challenge publication fails, the test reports the child's captured
startup log, avoids permissions checks on a missing file, and reaps the child
before terminating the pin. It does not open a TCP control port or contact an
external service.

The ACL parser fixture uses the native C<icacls> output shape: the rendered
path is followed by whitespace and then the first identity/ACE pair. The
fixture also changes drive-letter case and slash spelling, while asserting
that the parsed identity and flags remain unchanged. A second raw-output
fixture places an unparsed ACE-like line after a valid owner entry and requires
the verifier to report the ACL as unverifiable rather than accepting the
partial parse. The setter pin requires one bounded Windows PowerShell
operation that gets the ACL by literal path, removes inherited and explicit
entries, and grants full control to the current user. Path and identity are
encoded as data in a UTF-16LE command; they are not interpolated into
PowerShell source. A failure remains visible and is never split into a
partially applied sequence.
The same section exercises CP1252 ANSI input against CP437 OEM output,
including a mixed Unicode domain and byte-valued username decoded separately.
It proves that unsupported OEM pages fail with an explicit diagnostic and
unsafe optional PowerShell module roots are omitted without rejecting the ACL
operation.
The environment probe uses the same exported key allowlist as both production
startup paths. The command overlay fixture checks inherited values alongside
skill and runtime-layer changes. Registry and readiness cleanup races are
injected at their narrow file-operation seams so the previous complete state
and saved child exit status can be asserted without relying on timing.

=head1 WHAT USES IT

The test pins the contract used by
C<Developer::Dashboard::WebSocket::Companion> and
C<Developer::Dashboard::WebSocket::ControlChannel>. The controller owns the
child stdin pipe; the child accepts a C<start> frame first and exits when the
parent closes that pipe.

=head1 EXAMPLES

Run only the cross-platform caller-ownership pin:

  d2 exec prove -blv t/1259-issue595-control-caller.t

Run the Linux production socket inspection separately when Linux procfs and
C<lsof> are available:

  d2 exec prove -blv t/1245-issue595-control-pipe.t

=head1 LIMITS

This pin exercises controller ownership and startup-frame refusal on platforms
supported by the native spawn and pipe APIs. It does not inspect operating
system listener tables; C<t/1245-issue595-control-pipe.t> owns the Linux proof
that the production companion has no TCP control listener. It does not change
or replace the WebSocket authentication gate.

=cut
