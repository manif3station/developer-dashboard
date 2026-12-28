#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Spec;

use lib 'lib';

use Developer::Dashboard::Config;
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;

my $home = tempdir( CLEANUP => 1 );
my $paths = Developer::Dashboard::PathRegistry->new(
    home => $home, cwd => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new(
    files => $files, paths => $paths );
my $collector = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $collector, files => $files, paths => $paths );
my $manager = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub { die "no app in this test\n" },
    config => $config, files => $files, paths => $paths, runner => $runner,
);

my $supervisor_file = $manager->_collector_supervisor_statefile;
open my $supervisor_fh, '>:raw', $supervisor_file
  or die "Unable to write $supervisor_file: $!";
close $supervisor_fh or die "Unable to close $supervisor_file: $!";

my $strict_ok = eval { $manager->_identity_records( strict => 1 ); 1 };
ok( !$strict_ok && $@ =~ /Malformed existing collector supervisor state/,
    'strict startup census rejects malformed supervisor state' );

unlink $supervisor_file or die "Unable to remove $supervisor_file: $!";
my $loop_dir = File::Spec->catdir( $paths->collectors_root, 'invalid-record' );
make_path($loop_dir);
my $loop_file = File::Spec->catfile( $loop_dir, 'loop.json' );
open my $loop_fh, '>:raw', $loop_file or die "Unable to write $loop_file: $!";
print {$loop_fh} "[]\n" or die "Unable to write $loop_file: $!";
close $loop_fh or die "Unable to close $loop_file: $!";
my $strict_loop_ok = eval { $manager->_identity_records( strict => 1 ); 1 };
ok( !$strict_loop_ok,
    'strict startup census rejects a decoded collector record that is not an object' );
like( $@, qr/Malformed existing collector loop state.*invalid-record/s,
    'strict census reports the collector name for a non-object record' );
unlink $loop_file or die "Unable to remove $loop_file: $!";
rmdir $loop_dir or die "Unable to remove $loop_dir: $!";
open $supervisor_fh, '>:raw', $supervisor_file
  or die "Unable to write $supervisor_file: $!";
close $supervisor_fh or die "Unable to close $supervisor_file: $!";

my $cleanup_calls = 0;
my $kill_confirmation = 1;
my $sticky_confirmation_failure = 0;
my $real_web_kill_confirmation =
  \&Developer::Dashboard::RuntimeManager::_wait_for_web_kill_confirmation;
no warnings qw(redefine once);
local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { return 1 };
local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { return; };
local *Developer::Dashboard::RuntimeManager::running_web = sub { return; };
local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return; };
local *Developer::Dashboard::RuntimeManager::_proven_own_pids = sub { return {}; };
local *Developer::Dashboard::RuntimeManager::_resolved_web_host = sub { return '127.0.0.1'; };
local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return []; };
local *Developer::Dashboard::RuntimeManager::_complete_serve_family = sub {
    return ( [], [], 0 );
};
local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { return 1 };
local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return; };
local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { return; };
local *Developer::Dashboard::RuntimeManager::_wait_for_unix_web_shutdown = sub { return 0 };
local *Developer::Dashboard::RuntimeManager::_wait_for_web_teardown_bound = sub { return 1 };
local *Developer::Dashboard::RuntimeManager::_wait_for_web_kill_confirmation = sub {
    if ($sticky_confirmation_failure) {
        my @clock = ( 100, 106 );
        local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_runtime_monotonic_now = sub {
            return @clock ? shift @clock : 106;
        };
        local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { return 1 };
        return $real_web_kill_confirmation->( $manager, {}, 61793 );
    }
    return $kill_confirmation;
};
local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { return 1 };
local *Developer::Dashboard::RuntimeManager::_stop_web_late_generations = sub { return {}; };
local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { return 1 };
local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub {
    $cleanup_calls++;
    return 1;
};
local *Developer::Dashboard::RuntimeManager::_progress_emit = sub { return 1 };

my $stopped = eval { $manager->stop_web; 1 };
my $stop_error = $@;
ok( !$stopped,
    'stop_web reports the deferred malformed identity-census error' );
like( $stop_error, qr/Malformed existing collector supervisor state/,
    'the deferred error retains its malformed supervisor detail' );
is( $cleanup_calls, 1,
    'web teardown completes and cleanup is proven before census error escapes' );

$kill_confirmation = 0;
my $incomplete_ok = eval {
    my $result = $manager->stop_web;
    is( $result, 0,
        'an unconfirmed web teardown keeps the public standing result' );
    1;
};
ok( $incomplete_ok,
    'a census error is not raised before independent web teardown is confirmed' );
is( $cleanup_calls, 2,
    'the incomplete teardown path still reaches its cleanup judgement' );

{
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return; };
    local *Developer::Dashboard::RuntimeManager::_wait_for_windows_web_shutdown = sub {
        return 0;
    };
    local *Developer::Dashboard::RuntimeManager::_runtime_monotonic_now = sub {
        return 100;
    };
    my $windows_ok = eval {
        my $result = $manager->stop_web;
        is( $result, 0,
            'Windows keeps the standing result when KILL confirmation fails' );
        1;
    };
    ok( $windows_ok,
        'Windows census error remains deferred when KILL confirmation fails' );
}
is( $cleanup_calls, 3,
    'Windows reaches cleanup before preserving the failed-confirmation result' );

$kill_confirmation = 1;
$sticky_confirmation_failure = 1;
my $sticky_ok = eval {
    my $result = $manager->stop_web;
    is( $result, 0,
        'a sticky KILL-confirmation failure keeps the stop verdict unconfirmed' );
    is( $manager->{_stop_kill_confirmation_failed}, 1,
        'the real KILL confirmation method records the sticky failure' );
    1;
};
ok( $sticky_ok,
    'a sticky KILL-confirmation failure does not turn the deferred census error into a stop result' );
$sticky_confirmation_failure = 0;

{
    local $manager->{_stop_all_identity_census_done} = 1;
    $kill_confirmation = 1;
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub {
        die "web state cleanup lock unavailable\n";
    };
    my @warnings;
    my @progress_status;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    local *Developer::Dashboard::RuntimeManager::_progress_emit = sub {
        my ( $self, $progress, $event ) = @_;
        push @progress_status, $event->{status};
        return 1;
    };
    my $cleanup_result = eval { $manager->stop_web( progress => 1 ) };
    is( $cleanup_result, 'cleanup_failed',
        'cleanup lock failure has a distinct public stop verdict' );
    is( $@, '',
        'cleanup lock failure does not turn completed teardown into an exception' );
    like( join( '', @warnings ), qr/web state cleanup lock unavailable/,
        'cleanup lock failure remains visible as a warning' );
    is_deeply( \@progress_status, [ 'running', 'failed' ],
        'cleanup failure emits a failed stop progress result instead of done' );
}

{
    local *Developer::Dashboard::RuntimeManager::stop_web = sub { return 'cleanup_failed' };
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub {
        die 'web restart must not run after cleanup failure';
    };
    my $result = $manager->restart_target( scope => 'web' );
    is( $result->{web}{status}, 'cleanup unconfirmed',
        'restart reports cleanup uncertainty without claiming a process survived' );
    ok( !defined $result->{web_pid},
        'restart does not report a cleanup status as a web pid' );
}

is( Developer::Dashboard::RuntimeManager::_stop_web_status('cleanup_failed'),
    'cleanup unconfirmed',
    'the structured web stop status distinguishes cleanup failure from a survivor' );

done_testing();

__END__

=head1 NAME

t/1303-issue617-stop-census-deferral.t - defer stop census errors until web teardown

=head1 PURPOSE

This test proves that malformed collector-supervisor and collector-loop state
remain fatal to a strict startup identity census, while a supervisor census
error cannot short-circuit the independent web teardown performed by
C<stop_web>. It also verifies that web-state cleanup failure has a distinct
unconfirmed result, emits failed progress, and prevents restart from claiming
that a process survived after teardown completed.

=head1 WHY IT EXISTS

The startup census must fail closed because starting a new runtime without a
complete identity census could adopt or overwrite an unproven process. During
shutdown, however, malformed collector-supervisor state does not establish
that the web process has stopped. The web service must still go through its
own teardown and cleanup proof before the malformed census error is reported.

=head1 WHEN TO USE

Run this Issue 617 test when changing strict process identity census handling
or the entry and completion paths of C<stop_web>.

=head1 HOW TO USE

Run C<prove -b -j 10 -lv t/1303-issue617-stop-census-deferral.t> from the
repository root. The test creates an isolated runtime home with an empty malformed
collector-supervisor state file and stubs unrelated process operations so
only census ordering and teardown completion are exercised.

=head1 WHAT USES IT

The Perl test harness uses this test as a focused regression check for Issue
617's shutdown behavior. C<Developer::Dashboard::RuntimeManager> supplies the
strict census and web teardown methods under test.

=head1 EXAMPLES

The malformed supervisor file causes C<_identity_records(strict =E<gt> 1)> to
fail, confirming startup remains fail-closed. With the same file present,
C<stop_web> runs once with independent teardown steps stubbed as complete and
must reach cleanup before the stored census error escapes. A second run makes
kill confirmation fail and requires the stop to return its standing result
while the census error stays deferred. A Windows-specific third run pins the
same rule on the Windows branch. A final cleanup-lock failure remains visible
as a warning, returns the distinct cleanup-failed verdict, and emits a failed
progress status. Restart maps that verdict to cleanup uncertainty and does
not report a process as standing or start a replacement web process.

=cut
