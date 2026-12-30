#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Encode qw(decode_utf8 encode_utf8);
use Capture::Tiny qw(capture);
use FindBin qw($Bin);
use Test::More tests => 60;
use Time::HiRes qw(time sleep);

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::Config;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::WebSocket::Companion;
use Developer::Dashboard::WebSocket::ControlChannel;
use Developer::Dashboard::GoRoutine qw(process_exited);
use Local::WebSocketProbe;

require Developer::Dashboard::WebSocket;

my $recovery_root = 'issue595-recovery:root';
my $recovery_run  = 'issue595-recovery:run';
my $recovery_retired = 'issue595-recovery:retired';
my $recovery_waitgroup = 'issue595-recovery:waitgroup';
Developer::Dashboard::GoRoutine::context( background => $recovery_root );
Developer::Dashboard::GoRoutine::context( with_cancel => $recovery_run, parent => $recovery_root );
Developer::Dashboard::GoRoutine::channel( slot => $recovery_retired, 1 );
Developer::Dashboard::GoRoutine::channel( slot => 'issue595-recovery:registry', 2 );
Developer::Dashboard::GoRoutine::waitgroup( add => $recovery_waitgroup, 1 );
my ( $recovery_setup_count, $recovery_loop_count, $recovery_eof_count ) = ( 0, 0, 0 );
my $recovery_error;
my ( $recovery_stdout, $recovery_stderr ) = capture {
    no warnings 'redefine';
    local *Developer::Dashboard::WebSocket::_serve_setup = sub {
        $recovery_setup_count++;
        return { producers => {}, dying => [], clients => {}, listener => undef };
    };
    local *Developer::Dashboard::WebSocket::_serve_loop = sub {
        $recovery_loop_count++;
        die "injected recoverable serve-loop failure\n" if $recovery_loop_count == 1;
        return;
    };
    local *Developer::Dashboard::GoRoutine::stdin_eof = sub {
        return ++$recovery_eof_count >= 2 ? 1 : 0;
    };
    eval {
        Developer::Dashboard::WebSocket::_serve( {
            control_pipe => 1,
            ctx_run => $recovery_run,
            chan_registry => 'issue595-recovery:registry',
            chan_retired => $recovery_retired,
            wg => $recovery_waitgroup,
        } );
        1;
    } or $recovery_error = $@ || 'unknown recovery error';
};
is( $recovery_setup_count, 2, 'a recoverable serving-loop failure builds a fresh serving generation' );
is( $recovery_loop_count, 2, 'the supervisor retries the serving loop after cleanup' );
ok( !defined $recovery_error, 'a recovered loop failure does not become a persistent stop error' )
  or diag $recovery_error;
like( $recovery_stderr, qr/recovered after confirmed producer and listener cleanup/,
    'the recovered serving-loop failure remains visible in logs' );

for my $failure_mode (qw(throws returns_false)) {
    my $cleanup_failure = eval {
        _stop_server_for_end(
            bless( { failure_mode => $failure_mode }, 'Local::CleanupProbeServer' ),
            'Issue 595 fallback cleanup',
        );
        1;
    };
    like( $@, qr/Issue 595 fallback cleanup: (?:injected stop failure|stop returned false)/,
        "fallback cleanup surfaces a stop that $failure_mode" );
}

my $home = tempdir( CLEANUP => 1 );
my $unicode_ready_dir = File::Spec->catdir( $home, 'issue595-é-readiness' );
my $unicode_ready_file = File::Spec->catfile( $unicode_ready_dir, 'ready.frame' );
my $unicode_ready_published = eval {
    Developer::Dashboard::WebSocket::Companion::publish_ready(
        $unicode_ready_file, { ok => 1, port => 45680 } );
    1;
};
ok( $unicode_ready_published && -d $unicode_ready_dir,
    'readiness publication creates and validates a missing Unicode parent directory' )
  or diag $@;
my $unicode_ready_result;
if ($unicode_ready_published) {
    open my $unicode_ready_fh, '<:raw', $unicode_ready_file
      or die "cannot read Unicode readiness frame '$unicode_ready_file': $!";
    local $/;
    my $unicode_ready_frame = <$unicode_ready_fh>;
    close $unicode_ready_fh
      or die "cannot close Unicode readiness frame '$unicode_ready_file': $!";
    $unicode_ready_result = Developer::Dashboard::WebSocket::ControlChannel->new
      ->decode_frame($unicode_ready_frame);
}
is_deeply( $unicode_ready_result, { ok => 1, port => 45680 },
    'readiness publication atomically writes a decodable result in the Unicode directory' );
my $unicode_path_frame = Developer::Dashboard::WebSocket::ControlChannel->new
  ->encode_frame( { ready_file => $unicode_ready_file } );
my $unicode_path_record = Developer::Dashboard::WebSocket::ControlChannel->new
  ->decode_frame($unicode_path_frame);
is( $unicode_path_record->{ready_file}, decode_utf8($unicode_ready_file),
    'the companion control frame decodes UTF-8 filesystem paths as characters' );
my $unicode_child_publish = eval {
    Developer::Dashboard::WebSocket::Companion::publish_ready(
        $unicode_path_record->{ready_file}, { ok => 1, port => 45681 } );
    1;
};
ok( $unicode_child_publish && -f $unicode_ready_file,
    'the child can publish readiness through a decoded UTF-8 path' )
  or diag $@;
my $unicode_home = File::Spec->catdir( $home, encode_utf8("caf\x{00E9}home595") );
make_path($unicode_home);
{
local $ENV{HOME} = $unicode_home;
my $unicode_paths = Developer::Dashboard::PathRegistry->new(
    home => $unicode_home,
    cwd  => $unicode_home,
);
my $unicode_config = Developer::Dashboard::Config->for_paths($unicode_paths);
my $unicode_port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $unicode_config, { websocket_port => $unicode_port } );
my $unicode_server = Developer::Dashboard::WebSocket->new(
    paths => $unicode_paths,
    setup_seconds => 30,
    idle_seconds => 2,
    liveness_seconds => 30,
);
my $unicode_started = eval { $unicode_server->start; 1 };
ok( $unicode_started,
    'the WebSocket companion publishes readiness under a UTF-8 home' )
  or diag $@;
my $unicode_stopped = $unicode_started ? eval { $unicode_server->stop; 1 } : 0;
ok( $unicode_stopped, 'the UTF-8 home companion stops cleanly' )
  or diag $@;
}
my $control_eof_marker = File::Spec->catfile( $home, 'control-eof-observed' );
local $ENV{HOME} = $home;
my $companion = Developer::Dashboard::WebSocket::Companion->new;
my $companion_pid = $companion->start(
    {
        mode             => 'control-probe',
        ready_dir        => $home,
        control_eof_file => $control_eof_marker,
    }
);
ok( defined $companion_pid && $companion_pid > 0 && $companion_pid != $$,
    'the companion launcher creates a distinct operating-system process' );
ok( defined $companion_pid && !process_exited($companion_pid),
    'the companion remains alive while its parent control pipe is open' );
my $control_probe_ready = 0;
my $control_probe_deadline = time() + 5;
while ( time() < $control_probe_deadline ) {
    if ( -e $control_eof_marker ) {
        open my $control_probe_fh, '<', $control_eof_marker
          or die "cannot read control probe marker '$control_eof_marker': $!";
        local $/;
        my $control_probe_record = <$control_probe_fh>;
        close $control_probe_fh
          or die "cannot close control probe marker '$control_eof_marker': $!";
        if ( defined $control_probe_record && $control_probe_record eq "READY\n" ) {
            $control_probe_ready = 1;
            last;
        }
    }
    sleep(0.01);
}
ok( $control_probe_ready,
    'the control-probe child consumed its start frame before parent shutdown' )
  or diag "control probe did not become ready for pid $companion_pid";
my $companion_stopped = eval { $companion->stop };
my $companion_stop_error = $@;
ok( $companion_stopped, 'closing the parent control pipe stops the companion cleanly' )
  or diag $companion_stop_error;
my $control_probe_record = '<missing>';
if ( -e $control_eof_marker ) {
    open my $control_probe_fh, '<', $control_eof_marker
      or die "cannot read control probe marker '$control_eof_marker': $!";
    local $/;
    $control_probe_record = <$control_probe_fh>;
    close $control_probe_fh
      or die "cannot close control probe marker '$control_eof_marker': $!";
}
ok( defined $control_probe_record && $control_probe_record eq "READY\nEOF\n",
    'the control-probe child recorded observing parent pipe EOF before exit' )
  or diag 'control probe marker after stop: '
    . ( defined $control_probe_record ? $control_probe_record : '<undef>' )
    . '; ' . ( $companion_stop_error || 'stop returned without an error' );
ok( defined $companion_pid && process_exited($companion_pid),
    'the companion process exits after parent-owned control-channel closure' );

my $immediate_companion = Developer::Dashboard::WebSocket::Companion->new;
my $immediate_eof_marker = File::Spec->catfile( $home, 'immediate-control-eof-observed' );
my $immediate_pid = $immediate_companion->start(
    {
        mode             => 'control-probe',
        ready_dir        => $home,
        control_eof_file => $immediate_eof_marker,
    }
);
my $immediate_stop_result = eval { $immediate_companion->stop; 1 };
my $immediate_stop_error = $@;
ok( defined $immediate_pid && $immediate_pid > 0 && $immediate_stop_result,
    'an immediate start-then-stop closes the control pipe cleanly' )
  or diag $immediate_stop_error;
my $immediate_eof_record = '<missing>';
if ( -e $immediate_eof_marker ) {
    open my $immediate_marker_fh, '<', $immediate_eof_marker
      or die "cannot read immediate control probe marker '$immediate_eof_marker': $!";
    local $/;
    $immediate_eof_record = <$immediate_marker_fh>;
    close $immediate_marker_fh
      or die "cannot close immediate control probe marker '$immediate_eof_marker': $!";
}
ok( defined $immediate_eof_record && $immediate_eof_record eq "READY\nEOF\n",
    'the immediate-stop child consumed startup and observed parent-pipe EOF' )
  or diag 'immediate control probe marker after stop: '
    . ( defined $immediate_eof_record ? $immediate_eof_record : '<undef>' )
    . '; ' . ( $immediate_stop_error || 'stop returned without an error' );
ok( defined $immediate_pid && process_exited($immediate_pid),
    'the immediate-stop companion exits without being left behind' );

my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    cwd             => $home,
    workspace_roots => [],
    project_roots   => [],
);
my $config = Developer::Dashboard::Config->for_paths($paths);
make_path( $paths->config_root );
$config->save_global( { web => { host => '127.0.0.1', websocket_port => 0 } } );

my $default_server = Developer::Dashboard::WebSocket->new( paths => $paths );
is( $default_server->{setup_seconds}, 30,
    'the production setup deadline leaves enough time for a cold companion startup' );
my $override_server = Developer::Dashboard::WebSocket->new( paths => $paths, setup_seconds => 17 );
is( $override_server->{setup_seconds}, 17,
    'a caller-provided setup deadline remains honoured' );

my $plain_go_calls = 0;
my $server = Developer::Dashboard::WebSocket->new(
    paths         => $paths,
    setup_seconds => 30,
);
my $started = 0;
END { _stop_server_for_end( $server, 'Issue 595 WebSocket fallback cleanup' ) if $started }
make_path( $paths->temp_root );
my $stale_ready_file = File::Spec->catfile( $paths->temp_root, 'issue595-stale-ready.frame' );
my $stale_ready_frame = Developer::Dashboard::WebSocket::ControlChannel->new
  ->encode_frame( { ok => 1, port => 1 } );
open my $stale_ready_fh, '>:raw', $stale_ready_file
  or die "cannot create stale readiness marker '$stale_ready_file': $!";
print {$stale_ready_fh} $stale_ready_frame
  or die "cannot write stale readiness marker '$stale_ready_file': $!";
close $stale_ready_fh or die "cannot close stale readiness marker '$stale_ready_file': $!";
ok( -f $stale_ready_file,
    'an old valid readiness frame exists before a fresh companion is started' );
my $start_error;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::WebSocket::go = sub {
        ++$plain_go_calls;
        die "issue 595 pin: plain go callback reached\n";
    };
    $started = eval { $server->start; 1 };
    $start_error = $@;
}

ok( $started, 'WebSocket startup succeeds without entering a plain GoRoutine callback' )
  or diag $start_error;
is( $plain_go_calls, 0, 'the WebSocket service does not invoke plain go()' );

my $port = $server->port;
my $service_pid = $started ? $server->{companion}->pid : undef;
ok( defined $port && $port =~ /\A\d+\z/ && $port > 0,
    'successful startup reports the listener port assigned by the operating system' );
my $stale_check_frame;
{
    open my $stale_check_fh, '<:raw', $stale_ready_file
      or die "cannot reread stale readiness marker '$stale_ready_file': $!";
    local $/;
    $stale_check_frame = <$stale_check_fh>;
    close $stale_check_fh or die "cannot close stale readiness marker '$stale_ready_file': $!";
}
is( $stale_check_frame, $stale_ready_frame,
    'the fresh companion ignores and leaves the old readiness frame untouched' );
isnt( $port, 1, 'startup does not report the stale marker port as the live listener' );
my $active_owners = defined $port && $port > 0
  ? Local::WebSocketProbe::listener_owners($port)
  : [];
ok( @{$active_owners}, 'the listener has a recorded owner before stop' )
  or diag "port=$port expected_companion_pid=" . ( $service_pid // 'undef' )
    . "; listener owners=[@{$active_owners}]";
is_deeply( $active_owners, [ $service_pid ],
    'the reported listener belongs to the production companion process' );

my ( $probe, $status ) = defined $port && $port > 0
  ? Local::WebSocketProbe::ws_handshake($port)
  : ( undef, undef );
ok( $probe && ( $status // q{} ) =~ /\AHTTP\/1\.1 101\b/,
    'the reported listener is ready for a real WebSocket upgrade' );
close $probe if $probe;

my $failed_stop_registry = File::Spec->catfile( $home, 'failed-stop-registry.json' );
my $failed_stop_listener = bless {}, 'Local::FailedWebSocketListener';
my $failed_stop_server = bless {
    running       => 1,
    companion     => bless( {}, 'Local::FailedWebSocketCompanion' ),
    listener      => $failed_stop_listener,
    registry_file => $failed_stop_registry,
    port          => 45678,
    producer_map  => {},
}, 'Developer::Dashboard::WebSocket';
$Local::FailedWebSocketCompanion::fail_stop = 1;
my $failed_stop_result = eval { $failed_stop_server->stop; 1 };
my $failed_stop_error = $@;
ok( !$failed_stop_result && $failed_stop_error =~ /companion stop deliberately failed/,
    'a failed companion stop reports its failure' );
ok( $failed_stop_server->{running}, 'a failed companion stop retains running state' );
is( $failed_stop_server->{listener}, $failed_stop_listener,
    'a failed companion stop retains listener state' );
is( $failed_stop_server->{registry_file}, $failed_stop_registry,
    'a failed companion stop retains registry state for retry' );
$Local::FailedWebSocketCompanion::fail_stop = 0;
my $retry_stop_result = eval { $failed_stop_server->stop };
my $retry_stop_error = $@;
ok( $retry_stop_result, 'a later stop can retry the same companion successfully' )
  or diag $retry_stop_error;
ok( !$failed_stop_server->{running} && !defined $failed_stop_server->{listener},
    'successful retry clears running and listener state' );
ok( !exists $failed_stop_server->{registry_file} && !exists $failed_stop_server->{stop_error},
    'successful retry clears registry and prior failure state' );

my $retry_drain_registry = File::Spec->catfile( $home, 'retry-drain-registry.json' );
open my $retry_drain_fh, '>', $retry_drain_registry
  or die "cannot create '$retry_drain_registry': $!";
print {$retry_drain_fh} "{}\n" or die "cannot write '$retry_drain_registry': $!";
close $retry_drain_fh or die "cannot close '$retry_drain_registry': $!";
my $retry_drain_listener = bless {}, 'Local::FailedWebSocketListener';
my $retry_drain_companion = bless( {}, 'Local::RetryableWebSocketCompanion' );
my $retry_drain_server = bless {
    running       => 1,
    companion     => $retry_drain_companion,
    listener      => $retry_drain_listener,
    registry_file => $retry_drain_registry,
    port          => 45679,
    producer_map  => {},
}, 'Developer::Dashboard::WebSocket';
my $drain_attempts = 0;
my ( $retry_drain_result, $retry_drain_error );
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::WebSocket::_drain_registry = sub {
        ++$drain_attempts;
        die "registry drain deliberately failed\n" if $drain_attempts == 1;
        return 1;
    };
    $retry_drain_result = eval { $retry_drain_server->stop; 1 };
    $retry_drain_error = $@;
    ok( !$retry_drain_result && $retry_drain_error =~ /registry drain deliberately failed/,
        'registry drain failure is surfaced after the companion stops' );
    ok( $retry_drain_server->{running}
          && $retry_drain_server->{listener} == $retry_drain_listener
          && -e $retry_drain_registry,
        'registry drain failure retains WebSocket state and the registry for retry' );
    like( $retry_drain_server->{stop_error}, qr/registry drain deliberately failed/,
        'registry drain failure is recorded as an explicit stop error' );
    $retry_drain_result = eval { $retry_drain_server->stop; 1 };
    $retry_drain_error = $@;
}
ok( $retry_drain_result, 'a later stop retries registry teardown after the companion already stopped' )
  or diag $retry_drain_error;
ok( !$retry_drain_server->{running} && !defined $retry_drain_server->{listener}
      && !exists $retry_drain_server->{registry_file} && !-e $retry_drain_registry,
    'successful registry retry clears state and removes the registry file' );
is( $retry_drain_companion->{stop_calls}, 1,
    'retrying registry cleanup does not stop the already-stopped companion again' );

my $stop_result = eval { $server->stop };
my $stop_error = $@;
ok( $started && $stop_result, 'stop returns its documented true success value after a started service' )
  or diag $stop_error;
$started = 0 if $started && $stop_result;
ok( $stop_result && defined $service_pid && process_exited($service_pid),
    'the production companion exits after its parent closes the control pipe' );

my $owners_after_stop = defined $port && $port > 0
  ? Local::WebSocketProbe::listener_owners($port)
  : [];
my %active_owner = map { $_ => 1 } @{$active_owners};
my @stale_owners = grep { $active_owner{$_} } @{$owners_after_stop};
ok( @{$active_owners} && !@stale_owners,
    'the stopped service releases an observed original listener owner' )
  or diag "original owners: @{$active_owners}; owners after stop: @{$owners_after_stop}";

my $occupier = Developer::Dashboard::WebSocket->new(
    paths         => $paths,
    setup_seconds => 30,
);
my $occupier_started = 0;
END {
    _stop_server_for_end( $occupier, 'Issue 595 occupied-port cleanup' )
      if $occupier_started;
}
my $occupier_start_error;
$occupier_started = eval { $occupier->start; 1 };
$occupier_start_error = $@;
ok( $occupier_started,
    'a first production companion starts and owns an ephemeral WebSocket port' )
  or diag $occupier_start_error;
my $occupied_port = $occupier_started ? $occupier->port : undef;
my $occupier_pid = $occupier_started ? $occupier->{companion}->pid : undef;
my $occupied_owners = defined $occupied_port
  ? Local::WebSocketProbe::listener_owners($occupied_port)
  : [];
is_deeply( $occupied_owners, [ $occupier_pid ],
    'the pre-existing WebSocket port has exactly its known companion owner' );

my $contender = Developer::Dashboard::WebSocket->new(
    paths         => $paths,
    setup_seconds => 30,
);
my $contender_started = 0;
END {
    _stop_server_for_end( $contender, 'Issue 595 occupied-port contender cleanup' )
      if $contender_started || ( $contender->{running} // 0 );
}
if ( defined $occupied_port ) {
    $config->save_global( { web => { host => '127.0.0.1', websocket_port => $occupied_port } } );
}
my $contender_error = q{};
if ( defined $occupied_port ) {
    $contender_started = eval { $contender->start; 1 };
    $contender_error = $@;
}
ok( !$contender_started
      && defined $occupied_port
      && $contender_error =~ /\QUnable to bind the websocket listener on 127.0.0.1:$occupied_port\E/,
    'a second production companion refuses the already-held listener port' )
  or diag $contender_error || 'the occupied port could not be tested';
ok( !$contender->{running} && !defined $contender->port,
    'the refused contender retains no running state or reported port' );
ok( defined $occupier_pid && !process_exited($occupier_pid),
    'the original listener owner remains alive after the bind refusal' );
my $owners_after_refusal = defined $occupied_port
  ? Local::WebSocketProbe::listener_owners($occupied_port)
  : [];
is_deeply( $owners_after_refusal, [ $occupier_pid ],
    'the exact original process remains the sole owner after the refused start' );
my $occupier_stopped = $occupier_started ? eval { $occupier->stop } : 0;
my $occupier_stop_error = $@;
ok( $occupier_stopped, 'the original listener owner can be stopped after the refusal' )
  or diag $occupier_stop_error;
$occupier_started = 0 if $occupier_stopped;
ok( defined $occupier_pid && process_exited($occupier_pid),
    'the original owner exits only after its own service is stopped' );
my $owners_after_occupier_stop = defined $occupied_port
  ? Local::WebSocketProbe::listener_owners($occupied_port)
  : [];
is_deeply( $owners_after_occupier_stop, [],
    'stopping the original service releases its listener port' );

my $failed_start_companion = bless {}, 'Local::FailedStartupCompanion';
my $failed_start_server = Developer::Dashboard::WebSocket->new(
    paths         => $paths,
    setup_seconds => 1,
);
my ( $failed_start_result, $failed_start_error );
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::WebSocket::Companion::new = sub {
        return $failed_start_companion;
    };
    $failed_start_result = eval { $failed_start_server->start; 1 };
    $failed_start_error = $@;
    ok( !$failed_start_result
          && $failed_start_error =~ /startup intentionally failed/
          && $failed_start_error =~ /startup cleanup intentionally failed/,
        'startup reports a companion cleanup failure after the initial launch error' );
    ok( $failed_start_server->{running}
          && $failed_start_server->{companion} == $failed_start_companion
          && defined $failed_start_server->{registry_file},
        'failed startup cleanup retains running ownership and the same companion handle' );
    my $retry_start_result = eval { $failed_start_server->start; 1 };
    my $retry_start_error = $@;
    ok( !$retry_start_result
          && $retry_start_error =~ /startup cleanup intentionally failed/
          && $failed_start_server->{companion} == $failed_start_companion,
        'a later start refuses to replace a companion whose shutdown remains unproven' );
}

package Local::FailedWebSocketCompanion;

our $fail_stop;

sub stop {
    die "companion stop deliberately failed\n" if $fail_stop;
    return 1;
}

package Local::RetryableWebSocketCompanion;

sub stop {
    my ($self) = @_;
    ++$self->{stop_calls};
    return 1;
}

package Local::FailedStartupCompanion;

sub start {
    die "startup intentionally failed\n";
}

sub stop {
    die "startup cleanup intentionally failed\n";
}

package Local::CleanupProbeServer;

sub stop {
    my ($self) = @_;
    die "injected stop failure\n" if $self->{failure_mode} eq 'throws';
    return 0 if $self->{failure_mode} eq 'returns_false';
    return 1;
}

package main;

# _stop_server_for_end($server, $context)
# Stops the supplied WebSocket server during ordinary or fallback cleanup.
# Inputs are a server object with stop() and a diagnostic context string.
# Output is true on confirmed stop; throws a contextual error on failure.
sub _stop_server_for_end {
    my ( $server, $context ) = @_;
    my $stopped = eval { $server->stop };
    my $error   = $@;
    return 1 if $stopped;
    $error ||= 'stop returned false';
    die "$context: $error";
}

__END__

=pod

=head1 NAME

1242-issue595-websocket-launcher.t - Pin that WebSocket startup avoids the plain GoRoutine callback

=head1 PURPOSE

This focused Issue 595 test guards the first product seam in moving the WebSocket loop to a companion process. It intercepts the module's imported C<go> function while starting the service, then requires a positive operating-system-assigned port, observes a non-empty listener-owner set before stop, proves that set contains exactly the companion process, and requires a real C<101 Switching Protocols> response. It stops a successfully started service and verifies that the exact original listener owner is gone, so a concurrent test that reuses the ephemeral port cannot masquerade as a leaked listener. Focused cleanup probes also require fallback stop exceptions and false results to remain visible as failures.

The opening assertions also publish a framed readiness record under a missing
UTF-8 directory, then decode the record to prove it was written atomically.
Before the production startup, the test places a valid stale readiness frame
in the shared temporary directory and proves that the new generation reports
its own listener while leaving the old frame untouched.
An end-to-end case starts and stops the companion under a UTF-8 home, covering
the JSON-to-filesystem path conversion across the process boundary.
The control-probe cases exercise both immediate start-then-stop and a steady
lifecycle. The steady case waits until the child has consumed its startup
frame, then requires it to record parent-pipe EOF before exiting. The immediate
case closes the pipe without waiting for readiness, then checks that the child
recorded both startup consumption and EOF before exiting. Together they prove
the launch primitive and the production listener ownership path.

The occupied-port case starts one production companion on an ephemeral port,
then configures a second service to bind that same port. It requires the second
start to fail at the listener bind, checks that the first companion remains
alive and is still the exact sole listener owner, and then stops that owner
through its own service. If the contender unexpectedly starts, its own END
guard uses the bounded stop path so a red assertion cannot leave it running.
Listener inspection failures remain fatal rather than being interpreted as an
empty owner set.

The stop-state checks also inject companion-stop and registry-drain failures.
They require WebSocket state to remain available for retry, then verify that a
later successful stop clears state and removes the registry file.
An additional startup-failure case forces companion cleanup to fail and checks
that the object retains its companion handle and refuses a replacement start.

=head1 WHY IT EXISTS

This pin catches launcher regressions at the process boundary, where readiness,
listener ownership, and shutdown failures must remain visible to the caller.

=head1 WHEN TO USE

Run this file while changing the WebSocket service launcher or its companion startup path. It is a ticket-specific pin and does not replace the socket, lifecycle, identity, auth, or cross-platform Issue 595 pins.

=head1 HOW TO USE

From the repository root:

  d2 exec prove -blv t/1242-issue595-websocket-launcher.t

The test initialises a temporary dashboard home, selects a free loopback port, starts the WebSocket service, and stops it when startup succeeds. The temporary home is removed by its fixture.

=head1 EXAMPLES

Run only this pin while iterating on startup:

  d2 exec prove -blv t/1242-issue595-websocket-launcher.t

Run it alongside one directly related WebSocket ticket pin when reviewing a composed change:

  d2 exec prove -blv t/1242-issue595-websocket-launcher.t t/1245-issue595-control-pipe.t

=head1 WHAT USES IT

The Issue 595 native-pins workflow runs this focused launcher regression on
the platform jobs that exercise the public WebSocket service.

=head1 LIMITS

This pin checks that production startup avoids the plain GoRoutine callback,
that missing Unicode readiness directories are created and validated, stale
readiness frames are ignored by a fresh generation, and complete companion
startup publishes readiness under a UTF-8 home. It also checks that the
child-owned listener becomes reachable and stop closes it. The
opening smoke assertions separately exercise immediate stop and parent-pipe
EOF after startup consumption. This file does not exercise threadless Perl.
Separate Issue 595 pins prove threadless realtime, process identity,
control-channel security, full lifecycle and platform behaviour.

=cut
