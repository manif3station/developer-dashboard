#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use File::Temp qw(tempdir);
use JSON::XS qw(encode_json);

use lib 'lib';

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;

my $successor = {
    pid          => 61702,
    startticks   => 902,
    runtime      => '/runtime/successor',
    home         => '/home/successor',
    kind         => 'serve',
    status       => 'running',
    port         => 8617,
    unproven_family => [ { pid => 61704, startticks => 904, unproven => 1 } ],
};
my $home = tempdir( CLEANUP => 1 );
my $paths = Developer::Dashboard::PathRegistry->new( home => $home, cwd => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $collector = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $collector, files => $files, paths => $paths );
my $manager = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub { die "no app in this test\n" },
    config => $config, files => $files, paths => $paths, runner => $runner,
);

no warnings qw(redefine once);
local *Developer::Dashboard::RuntimeManager::_complete_record_or_no_pid = sub {
    my ( undef, $state ) = @_;
    return $state;
};

{
    my $worker_launches = 0;
    local $ENV{DEVELOPER_DASHBOARD_LOOP_WAIT_FOR_PUBLICATION} = 1;
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_start_loop_worker = sub {
        $worker_launches++;
        return undef;
    };
    local *Developer::Dashboard::CollectorRunner::_write_loop_state = sub { return 1 };
    my $started = eval {
        $runner->_run_loop_child(
            job => { name => 'issue617-unpublished-worker-gate', command => 'true', interval => 1 },
            name => 'issue617-unpublished-worker-gate',
            title => 'd2 collector loop: issue617-unpublished-worker-gate',
            interval => 1,
            schedule_mode => 'interval',
            daemonize => 0,
            single_tick => 1,
        );
        1;
    };
    ok( !$started && $@ =~ /publication was not confirmed/,
        'a loop child refuses to tick before its starter publication is confirmed' );
    is( $worker_launches, 0,
        'an unpublished loop cannot launch a worker before the starter rollback' );
}

{
    my ( $local_gate, $spawn_gate, $local_marker, $spawn_marker );
    my ( $lock_name, $spawn_locked, $state_locked );
    my $inside_lock = 0;
    local *Developer::Dashboard::CollectorRunner::_with_loop_publication_lock = sub {
        my ( $self, $name, $callback ) = @_;
        $lock_name = $name;
        my $prior = $inside_lock;
        $inside_lock = 1;
        my ( $ok, $result, $error );
        $ok = eval { $result = $callback->(); 1 };
        $error = $@;
        $inside_lock = $prior;
        die $error if !$ok;
        return $result;
    };
    local *Developer::Dashboard::CollectorRunner::_spawn_windows_background_command = sub {
        my ( $self, @command ) = @_;
        $local_gate = $ENV{DEVELOPER_DASHBOARD_LOOP_WAIT_FOR_PUBLICATION};
        $local_marker = $ENV{DEVELOPER_DASHBOARD_LOOP_PUBLICATION_MARKER};
        my $options = pop @command;
        $spawn_gate = $options->{env}{DEVELOPER_DASHBOARD_LOOP_WAIT_FOR_PUBLICATION};
        $spawn_marker = $options->{env}{DEVELOPER_DASHBOARD_LOOP_PUBLICATION_MARKER};
        $spawn_locked = $inside_lock;
        return 61787;
    };
    local *Developer::Dashboard::CollectorRunner::_loop_identity_fields = sub {
        return (
            startticks => '987',
            runtime    => $paths->state_root,
            home       => $paths->home,
            kind       => 'collector',
        );
    };
    local *Developer::Dashboard::CollectorRunner::_write_loop_state = sub {
        $state_locked = $inside_lock;
        return 1;
    };
    my $pid = $runner->_start_windows_loop_process(
        job => { name => 'issue617-publication-gate-options', command => 'true' },
        name => 'issue617-publication-gate-options',
        title => 'd2 collector loop: issue617-publication-gate-options',
        interval => 30,
        configured_interval => 30,
        schedule_mode => 'interval',
    );
    is( $pid, 61787, 'the loop starter still returns the spawned pid after publication' );
    is( $lock_name, 'issue617-publication-gate-options',
        'the Windows starter takes the collector publication lock' );
    is( $spawn_locked, 1, 'the Windows child is spawned while publication is locked' );
    is( $state_locked, 1, 'the Windows identity record is published before releasing the lock' );
    is( $local_gate, 1, 'the loop starter marks the child to wait for publication' );
    is( $spawn_gate, 1, 'the wait marker is passed through the Windows spawn environment' );
    ok( defined $local_marker && $local_marker ne '',
        'the child receives a unique publication-decision marker path' );
    is( $spawn_marker, $local_marker,
        'the marker path is carried in the Windows spawn environment' );
}

{
    my $loop_name = 'issue617-tokenless-startup-publication-authorisation';
    my $marker = "$home/issue617-tokenless-publication-marker";
    $files->write( $marker, "tokenless\n" );
    local $ENV{DEVELOPER_DASHBOARD_LOOP_PUBLICATION_MARKER} = $marker;
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub { return 0 };
    my $continued = eval { $runner->_await_loop_publication( $loop_name, $marker ); 1 };
    ok( $continued,
        'the explicit tokenless-start decision lets the loop continue without an identity record' );
    ok( !-e $marker, 'the child consumes its one-start tokenless authorisation marker' );
}

my $predecessor = {
    pid => 61701, startticks => 901, runtime => '/runtime/old',
    home => '/home/old', kind => 'serve', status => 'running', port => 8616,
};
my $retained = [ { pid => 61703, startticks => 903, unproven => 1 } ];
my $seeded = $manager->_write_web_state($successor);
is( $seeded->{pid}, 61702,
    'the successor state is published before predecessor claim persistence' );
my $ok = eval {
    $manager->_persist_unproven_family_state( $predecessor, $retained );
    1;
};

ok( $ok, 'persisting a predecessor survivor claim succeeds' )
  or diag $@;
my $written = $manager->web_state;
ok( ref $written eq 'HASH',
    'web state survives predecessor claim persistence' );
is( $written->{pid}, 61702,
    'a predecessor stop preserves the successor pid published after its snapshot' )
  if ref $written eq 'HASH';
is( $written->{startticks}, 902,
    'a predecessor stop preserves the successor generation token' )
  if ref $written eq 'HASH';
is( $written->{port}, 8617,
    'a predecessor stop preserves the successor endpoint' )
  if ref $written eq 'HASH';
is_deeply(
    [ @{$written}{qw(runtime home kind status)} ],
    [ '/runtime/successor', '/home/successor', 'serve', 'running' ],
    'a predecessor stop preserves the successor runtime, home, kind, and status'
) if ref $written eq 'HASH';
is_deeply(
    [ sort { $a <=> $b } map { $_->{pid} } @{ $written->{unproven_family} || [] } ],
    [ 61703, 61704 ],
    'the predecessor claim is merged with claims already published by the successor'
) if ref $written eq 'HASH';

{
    local *Developer::Dashboard::RuntimeManager::web_state = sub {
        die "web state read fault\n";
    };
    my $read_failed = eval {
        $manager->_persist_unproven_family_state( $predecessor, $retained );
        1;
    };
    ok( !$read_failed && $@ =~ /web state read fault/,
        'a current-state read failure is reported instead of falling back to the stale snapshot' );
}
my $after_read_error = $manager->web_state;
is( $after_read_error->{pid}, 61702,
    'a current-state read failure does not publish stale web state' );

{
    my $with_claims = {
        %$successor,
        unproven_family => [
            { pid => 61711, startticks => 911, unproven => 1 },
            { pid => 61712, startticks => 912, unproven => 1 },
            { pid => 61713, startticks => 913, unproven => 1 },
        ],
    };
    $manager->_write_web_state($with_claims);
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub {
        return $_[1] == 61712 || $_[1] == 61713;
    };
    local *Developer::Dashboard::RuntimeManager::_pack_identity_snapshot = sub {
        my ( undef, $identity ) = @_;
        return defined $identity->{ticks} ? "ticks=$identity->{ticks}" : undef;
    };
    local *Developer::Dashboard::RuntimeManager::_generation_state = sub { return 'same' };
    my $pruned = $manager->_write_web_state( $predecessor,
        { prune_unproven_family => 1 } );
    is( $pruned->{pid}, 61702,
        'claim pruning bases its update on the latest web generation, not the caller snapshot' );
    is_deeply(
        [ sort { $a <=> $b } map { $_->{pid} } @{ $pruned->{unproven_family} || [] } ],
        [ 61712, 61713 ],
        'claim pruning removes dead claims while preserving every live claim from the current state'
    );
}

{
    my $latest = {
        pid => 61720, startticks => 920, runtime => '/runtime/new',
        home => '/home/new', kind => 'serve', status => 'running', port => 8620,
    };
    $manager->_write_web_state($latest);
    my $cleaned = $manager->_cleanup_web_files($predecessor);
    ok( !$cleaned,
        'cleanup refuses a stale predecessor snapshot after a successor state is published' );
    my $after_cleanup = $manager->web_state;
    is( $after_cleanup->{pid}, 61720,
        'stale cleanup preserves the successor web identity' );
}

{
    my $latest = {
        pid => 61721, startticks => 921, runtime => '/runtime/live',
        home => '/home/live', kind => 'serve', status => 'running', port => 8621,
    };
    $manager->_write_web_state($latest);
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub {
        return $_[1] == 61721;
    };
    my $cleaned = $manager->_cleanup_web_files;
    ok( !$cleaned,
        'cleanup without a captured generation refuses to remove a live recorded process' );
    my $after_cleanup = $manager->web_state;
    is( $after_cleanup->{pid}, 61721,
        'cleanup without a snapshot preserves the live web identity' );
}

{
    my $previous = {
        pid => 61722, startticks => 922, runtime => '/runtime/previous',
        home => '/home/previous', kind => 'serve', status => 'running', port => 8622,
    };
    my $starting = {
        %$previous, pid => 61723, startticks => 923,
        runtime => '/runtime/starting', home => '/home/starting',
        status => 'starting', port => 8623,
    };
    $files->write( 'web_pid', "$starting->{pid}\n" );
    local *Developer::Dashboard::RuntimeManager::_read_settled_web_state = sub {
        return ( $previous, 0 );
    };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
        return $starting;
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_proven_own_pid = sub { return 1 };
    my $discovered = $manager->running_web;
    ok( !defined $discovered,
        'a live starting record returned by the locked refresh is not adopted as a running service' );
}

{
    my $starting = {
        pid => 61723, startticks => 923, runtime => '/runtime/starting',
        home => '/home/starting', kind => 'serve', status => 'starting',
        port => 8623,
    };
    my $listener = 61724;
    $files->write( 'web_pid', "$listener\n" );
    local *Developer::Dashboard::RuntimeManager::_read_settled_web_state = sub {
        return ( $starting, 0 );
    };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
        die "web state lock unavailable\n";
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub {
        return $_[1] == $starting->{pid} || $_[1] == $listener;
    };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_proven_own_pid = sub {
        return $_[1] == $listener;
    };
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $discovered = eval { $manager->running_web };
    ok( !$@, 'a stale starting snapshot with refresh lock failure does not abort listener discovery' )
      or diag $@;
    is( ref $discovered, 'HASH',
        'a stale starting snapshot does not hide a proven listener after refresh lock failure' );
    is( $discovered->{pid} // 0, $listener,
        'listener discovery returns the proven pid after refresh lock failure' )
      if ref $discovered eq 'HASH';
    like( join( '', @warnings ), qr/web state lock unavailable/,
        'the stale starting refresh lock failure is reported' );
}

{
    my $current = {
        pid => 61724, startticks => 924, runtime => '/runtime/available',
        home => '/home/available', kind => 'serve', status => 'running', port => 8624,
    };
    $files->write( 'web_pid', "$current->{pid}\n" );
    local *Developer::Dashboard::RuntimeManager::_read_settled_web_state = sub {
        return ( $current, 0 );
    };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
        die "web state lock unavailable\n";
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_proven_own_pid = sub { return 1 };
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $discovered = eval { $manager->running_web };
    ok( !$@, 'a state refresh lock failure does not abort read-only web discovery' )
      or diag $@;
    is( ref $discovered, 'HASH',
        'web discovery returns a structured listener record after refresh lock failure' );
    is( $discovered->{pid}, 61724,
        'web discovery returns the proven listener so stop can proceed after refresh lock failure' )
      if ref $discovered eq 'HASH';
    like( join( '', @warnings ), qr/web state lock unavailable/,
        'the web state refresh lock failure is reported explicitly' );
}

{
    my $held_lock = {};
    my $written_options;
    local *Developer::Dashboard::RuntimeManager::_terminate_serve_children_before_exit = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $successor };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
        my ( undef, undef, $options ) = @_;
        $written_options = $options;
        return 1;
    };
    local *POSIX::_exit = sub { die "test reached process exit\n" };
    local $manager->{_web_state_lock_handle} = $held_lock;
    my $finished = eval { $manager->_shutdown_web('stopped'); 1 };
    ok( !$finished && $@ =~ /test reached process exit/,
        'web shutdown reaches its exit after publishing final state' );
    is( $written_options->{lock_handle}, $held_lock,
        'web shutdown reuses the lock held by the interrupted state operation' );
}

{
    is( $manager->_retain_web_family_incomplete( 1, 0, 0 ), 1,
        'a complete later census cannot clear an incomplete early family census' );
    is( $manager->_retain_web_family_incomplete( 0, 1, 0 ), 1,
        'an incomplete final family census remains incomplete' );
    is( $manager->_retain_web_family_incomplete( 0, 0, 1 ), 1,
        'a lost late-watch listing keeps the family verdict incomplete' );
    is( $manager->_retain_web_family_incomplete( 0, 0, 0 ), 0,
        'complete family censuses with no listing loss remain complete' );
}

{
    my $loop_name = 'issue617-state-only-loop';
    $paths->collector_dir($loop_name);
    $runner->_write_loop_state( $loop_name, {
        pid => 61725, kind => 'collector',
        process_name => $runner->_process_title($loop_name),
        runtime => $paths->state_root, home => $paths->home,
        startticks => 925, status => 'running',
    } );
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub {
        my ( undef, $name, $pid ) = @_;
        return $name eq $loop_name && $pid == 61725;
    };
    my @running = $runner->running_loops;
    is( scalar( grep { $_->{name} eq $loop_name && $_->{pid} == 61725 } @running ), 1,
        'running_loops discovers a proven live collector from its committed state when pidfile publication failed' );
}

{
    my $loop_name = 'issue617-state-only-reaped-loop';
    $paths->collector_dir($loop_name);
    $runner->_write_loop_state( $loop_name, {
        pid => 61726, kind => 'collector',
        process_name => $runner->_process_title($loop_name),
        runtime => $paths->state_root, home => $paths->home,
        startticks => 926, status => 'running',
    } );
    my @cleaned;
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub {
        return defined $_[1] && $_[1] == 61726 ? 1 : 0;
    };
    local *Developer::Dashboard::CollectorRunner::_cleanup_loop_files = sub {
        push @cleaned, $_[1];
        return 1;
    };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub { return 1 };
    my @running = $runner->running_loops;
    ok( !grep( { $_->{name} eq $loop_name } @running ),
        'running_loops does not report a reaped state-only collector as running' );
    is_deeply( \@cleaned, [$loop_name],
        'running_loops cleans up a reaped state-only collector record' );
}

{
    my $loop_name = 'issue617-epoch-only-successor-reuses-predecessor-pid';
    $paths->collector_dir($loop_name);
    my $predecessor = {
        pid => 61788, starttime => 1700000000, runtime => $paths->state_root,
        home => $paths->home, kind => 'collector',
    };
    my $successor = {
        pid => 61788, starttime => 1700000001, runtime => $paths->state_root,
        home => $paths->home, kind => 'collector', status => 'running',
    };
    $runner->_write_loop_state( $loop_name, $successor );
    $files->write( $runner->_pidfile($loop_name), $successor->{pid} );
    ok( !$runner->_cleanup_loop_files( $loop_name, $predecessor ),
        'cleanup rejects an epoch-only successor that reuses the predecessor pid' );
    is( $runner->loop_state($loop_name)->{starttime}, 1700000001,
        'epoch-only successor state remains after predecessor cleanup' );
    is( $files->read( $runner->_pidfile($loop_name) ), '61788',
        'epoch-only successor pidfile remains after predecessor cleanup' );
}

{
    my $current = {
        pid => 61789, startticks => 989, runtime => $paths->state_root,
        home => $paths->home, kind => 'serve', status => 'running', port => 8689,
    };
    $files->write( 'web_state', encode_json($current) );
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $current };
    my $real_remove = \&Developer::Dashboard::FileRegistry::remove;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    local *Developer::Dashboard::FileRegistry::remove = sub {
        my ( $self, $name ) = @_;
        if ( $name eq 'web_state' ) {
            $self->{last_remove_error} = 'permission denied';
            return undef;
        }
        return $real_remove->(@_);
    };
    my $cleaned = $manager->_cleanup_web_files($current);
    is( $cleaned, 'cleanup_failed',
        'web state removal failure has a distinct cleanup-failed result' );
    ok( -f $files->web_state,
        'web state remains when its file removal fails' );
    like( join( '', @warnings ), qr/permission denied/,
        'web state removal failure remains explicit in the warning' );
}

{
    my $loop_name = 'issue617-state-write-close-failure';
    $paths->collector_dir($loop_name);
    my $state_file = $runner->_statefile($loop_name);
    my $staging_file = "$state_file.issue617-close-failure.pending";
    unlink $staging_file if -e $staging_file || -l $staging_file;
    SKIP: {
        skip 'requires /dev/full to force a buffered close failure', 2
          if !-e '/dev/full' || !symlink '/dev/full', $staging_file;
        local *Developer::Dashboard::CollectorRunner::_pending_loop_state_file = sub {
            return $staging_file;
        };
        my $written = eval {
            $runner->_write_loop_state( $loop_name, {
                pid => 61727, startticks => 927, status => 'running',
            } );
            1;
        };
        ok( !$written && $@ =~ /Unable to close/,
            'a failed close reports that loop state was not committed' );
        ok( !-e $staging_file && !-l $staging_file,
            'a failed close removes the loop-state staging path' );
    }
}

{
    my $pidfile = $files->resolve_file('web_pid');
    unlink $pidfile if -e $pidfile;
    local *Developer::Dashboard::RuntimeManager::_refuse_start_over_standing_record = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_record_identity_fields = sub {
        return ( startticks => 928, kind => 'serve' );
    };
    local *Developer::Dashboard::RuntimeManager::_web_process_title = sub { return 'issue617-serve' };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub { return undef };
    my $started = eval {
        $manager->prepare_serve_workers_start( host => '127.0.0.1', port => 8627, workers => 1 );
        1;
    };
    ok( !$started && $@ =~ /starting state.*(?:publish|commit)|(?:publish|commit).*starting state/i,
        'a refused starting-state write aborts serve-worker startup with a clear error' );
    ok( !-e $pidfile,
        'a refused starting-state write does not publish web_pid' );
}

{
    my $loop_name = 'issue617-adopt-malformed-state';
    my $pidfile = $runner->_pidfile($loop_name);
    $files->write( $pidfile, "61728\n" );
    local *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_find_running_loop = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::loop_state = sub {
        die "malformed loop state fixture\n";
    };
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $adopted = eval {
        $runner->_adopt_existing_loop_if_running(
            pidfile => $pidfile, name => $loop_name,
            title => 'issue617-adopt-malformed-state', interval => 1,
            schedule_mode => 'interval',
        );
        1;
    };
    ok( $adopted, 'adoption handles a malformed loop state without aborting the caller' )
      or diag $@;
    like( join( '', @warnings ), qr/malformed loop state fixture/,
        'adoption reports the unreadable state before declining cleanup' );
    ok( -f $pidfile,
        'adoption preserves the stale pidfile when its loop state is unreadable' );
}

{
    my $loop_name = 'issue617-stop-snapshot-read-failure';
    $paths->collector_dir($loop_name);
    my $state_file = $runner->_statefile($loop_name);
    open my $state_fh, '>:raw', $state_file or die "Unable to create $state_file: $!";
    print {$state_fh} '{"pid":61729}';
    close $state_fh or die "Unable to close $state_file: $!";
    my $reads = 0;
    my ( $marked, $cleaned ) = ( 0, 0 );
    local *Developer::Dashboard::CollectorRunner::loop_state = sub {
        $reads++;
        die "cleanup snapshot state read failed\n" if $reads == 3;
        return { active_worker_pids => [] };
    };
    local *Developer::Dashboard::CollectorRunner::_find_running_loop = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_cleanup_loop_files = sub { $cleaned++; return 1 };
    local *Developer::Dashboard::Collector::mark_stopped = sub { $marked++; return 1 };
    my $stopped = eval { $runner->stop_loop($loop_name); 1 };
    ok( !$stopped && $@ =~ /cleanup snapshot state read failed/,
        'stop reports a cleanup-snapshot read failure before acting on the loop' );
    is( $marked, 0, 'stop does not mark the collector stopped after snapshot failure' );
    is( $cleaned, 0, 'stop preserves loop files after snapshot failure' );
}

{
    my $loop_name = 'issue617-shutdown-final-state-read-failure';
    my $marker = $paths->temp_root . '/issue617-shutdown-cleanup.marker';
    my $warning_file = $paths->temp_root . '/issue617-shutdown-warning.log';
    unlink $marker if -e $marker;
    unlink $warning_file if -e $warning_file;
    local *Developer::Dashboard::CollectorRunner::_write_loop_state = sub { return { status => 'stopped' } };
    local *Developer::Dashboard::CollectorRunner::loop_state = sub {
        die "final loop state read failed\n";
    };
    local *Developer::Dashboard::CollectorRunner::_cleanup_loop_files = sub {
        open my $fh, '>', $marker or die "Unable to write $marker: $!";
        CORE::close $fh or die "Unable to close $marker: $!";
        return 1;
    };
    my $child = fork();
    SKIP: {
        skip 'fork is unavailable for the exit-path regression', 3 if !defined $child;
        if ( $child == 0 ) {
            local $SIG{__WARN__} = sub {
                open my $fh, '>', $warning_file or POSIX::_exit(91);
                print {$fh} @_;
                CORE::close $fh or POSIX::_exit(92);
            };
            $runner->_shutdown_loop($loop_name);
            POSIX::_exit(93);
        }
        waitpid( $child, 0 );
        is( $? >> 8, 0,
            'shutdown exits normally after a final state read failure' );
        my $warning = -f $warning_file ? do {
            open my $fh, '<', $warning_file or die "Unable to read $warning_file: $!";
            local $/;
            scalar <$fh>;
        } : '';
        like( $warning, qr/final loop state read failed/,
            'shutdown reports the final state read failure' );
        ok( !-e $marker,
            'shutdown does not clean loop files without a readable cleanup snapshot' );
    }
}

{
    my $loop_name = 'issue617-shutdown-worker-stop-confirmed';
    my $marker = $paths->temp_root . '/issue617-shutdown-workers-confirmed';
    unlink $marker if -e $marker;
    local *Developer::Dashboard::CollectorRunner::_write_loop_state = sub {
        return { status => 'stopped' };
    };
    local *Developer::Dashboard::CollectorRunner::loop_state = sub {
        return { pid => $$, status => 'stopped', active_worker_pids => [] };
    };
    local *Developer::Dashboard::CollectorRunner::_cleanup_loop_files = sub {
        my ( undef, undef, undef, $workers_stopped ) = @_;
        open my $fh, '>', $marker or die "Unable to write $marker: $!";
        print {$fh} defined $workers_stopped ? $workers_stopped : 'missing'
          or die "Unable to write $marker: $!";
        CORE::close $fh or die "Unable to close $marker: $!";
        return 1;
    };
    my $child = fork();
    SKIP: {
        skip 'fork is unavailable for the shutdown cleanup regression', 2
          if !defined $child;
        if ( $child == 0 ) {
            $runner->_shutdown_loop($loop_name);
            POSIX::_exit(93);
        }
        waitpid( $child, 0 );
        is( $? >> 8, 0,
            'shutdown exits normally after confirmed worker termination' );
        my $observed = -f $marker ? do {
            open my $fh, '<', $marker or die "Unable to read $marker: $!";
            local $/;
            scalar <$fh>;
        } : '';
        is( $observed, '1',
            'shutdown passes the confirmed worker-stop result to file cleanup' );
    }
}

{
    my $launches = 0;
    local *Developer::Dashboard::RuntimeManager::_name_unproven_identity_records = sub {
        die "identity census is unreadable\n";
    };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub {
        $launches++;
        return ();
    };
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub {
        $launches++;
        return 61705;
    };
    my $started = eval { $manager->serve_all; 1 };
    ok( !$started && $@ =~ /identity census is unreadable/,
        'an unreadable start-time identity census remains a visible startup error' );
    is( $launches, 0,
        'startup launches no web service or collectors after an incomplete identity census' );
}

{
    my $state_file = $files->web_state;
    open my $state_fh, '>:raw', $state_file or die "Unable to write $state_file: $!";
    print {$state_fh} '{broken json';
    close $state_fh or die "Unable to close $state_file: $!";
    my $strict_ok = eval { $manager->_identity_records( strict => 1 ); 1 };
    ok( !$strict_ok,
        'strict identity census rejects an existing malformed web state file' );
    like( $@, qr/(?:malformed|invalid|decode|JSON)/i,
        'strict malformed web state error identifies the invalid record' );
    unlink $state_file if -e $state_file;

    my $supervisor_file = $manager->_collector_supervisor_statefile;
    open my $supervisor_fh, '>:raw', $supervisor_file
      or die "Unable to write $supervisor_file: $!";
    print {$supervisor_fh} '';
    close $supervisor_fh or die "Unable to close $supervisor_file: $!";
    my $supervisor_ok = eval { $manager->_identity_records( strict => 1 ); 1 };
    my $supervisor_error = $@;
    unlink $supervisor_file or die "Unable to remove $supervisor_file: $!";
    ok( !$supervisor_ok,
        'strict identity census rejects an existing empty supervisor state file' );
    like( $supervisor_error, qr/(?:malformed|invalid|decode|JSON)/i,
        'strict empty supervisor state error identifies the invalid record' );
}

{
    my $old = { pid => 61731, unproven => 1 };
    my $successor = { pid => 61731, startticks => 931, unproven => 1 };
    $manager->_write_web_state( {
        pid => 61732, startticks => 932, status => 'running',
        unproven_family => [$old],
    } );
    my $merged = $manager->_write_web_state( {
        pid => 61733, startticks => 933, status => 'running',
    }, { merge_unproven_family => [$successor] } );
    my @claim = grep { ($_->{pid} // 0) == 61731 }
      @{ $merged->{unproven_family} || [] };
    is( scalar @claim, 1,
        'a tokened family claim supersedes its tokenless claim for the same pid' );
    is( $claim[0]{startticks}, 931,
        'the surviving family claim carries the current generation token' )
      if @claim;
}

{
    my $empty_file = $files->web_state;
    unlink $empty_file if -e $empty_file;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $cleaned = $manager->_cleanup_web_files({});
    ok( $cleaned,
        'cleanup with no current state succeeds when the expected snapshot is empty' );
    unlike( join( '', @warnings ), qr/snapshot no longer matches/,
        'empty-state cleanup does not warn about a stale generation' );
}

{
    my $state_file = $files->web_state;
    my $pidfile = $files->resolve_file('web_pid');
    open my $state_fh, '>:raw', $state_file or die "Unable to write $state_file: $!";
    print {$state_fh} '{unreadable web state';
    close $state_fh or die "Unable to close $state_file: $!";
    $files->write( 'web_pid', "61744\n" );
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $cleaned = $manager->_cleanup_web_files({});
    ok( !$cleaned,
        'empty-snapshot cleanup refuses to delete an existing undecodable web state' );
    ok( -f $state_file,
        'empty-snapshot cleanup preserves the undecodable web state file' );
    ok( -f $pidfile,
        'empty-snapshot cleanup preserves the pidfile when current state is unreadable' );
    like( join( '', @warnings ), qr/snapshot no longer matches/,
        'unreadable current state is reported as a nonmatching cleanup snapshot' );
    unlink $state_file if -e $state_file;
    unlink $pidfile or die "Unable to remove $pidfile: $!";
}

{
    my $starting = {
        pid => 61723, startticks => 923, runtime => '/runtime/starting',
        home => '/home/starting', kind => 'serve', status => 'starting',
        port => 8623,
    };
    $files->write( 'web_pid', "$starting->{pid}\n" );
    local *Developer::Dashboard::RuntimeManager::_read_settled_web_state = sub {
        return ( $starting, 0 );
    };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
        die "web state lock unavailable\n";
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_proven_own_pid = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub {
        die "cleanup retried web state lock\n";
    };
    my $discovered = eval { $manager->running_web };
    ok( !$@, 'read-only discovery does not retry a failed state lock through cleanup' )
      or diag $@;
    ok( !defined $discovered,
        'a failed refresh with no distinct listener returns without destructive cleanup' );
}

{
    my $starting = {
        pid => 61726, startticks => 926, runtime => '/runtime/starting',
        home => '/home/starting', kind => 'serve', status => 'starting',
        port => 8626,
    };
    $files->write( 'web_pid', "$starting->{pid}\n" );
    local *Developer::Dashboard::RuntimeManager::_read_settled_web_state = sub {
        return ( $starting, 0 );
    };
    local *Developer::Dashboard::RuntimeManager::_write_web_state = sub {
        die "web state lock unavailable\n";
    };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_proven_own_pid = sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { return 1 };
    my $discovered = $manager->running_web;
    ok( !defined $discovered,
        'failed refresh does not adopt the same live starting pid as a running listener' );
}

{
    is_deeply(
        $manager->_merge_web_family_cleanup_members( [61741, 61742], [61742, 61743] ),
        [61741, 61742, 61743],
        'the final stop verdict includes proven descendants captured before they were reparented'
    );
}

{
    my $loop_name = 'issue617-state-over-stale-pidfile';
    $paths->collector_dir($loop_name);
    my $state = {
        pid => 61751, kind => 'collector',
        process_name => $runner->_process_title($loop_name),
        runtime => $paths->state_root, home => $paths->home,
        startticks => 951, status => 'running',
    };
    $runner->_write_loop_state( $loop_name, $state );
    my $pidfile = $runner->_pidfile($loop_name);
    open my $pid_fh, '>:raw', $pidfile or die "Unable to write $pidfile: $!";
    print {$pid_fh} "61752\n";
    close $pid_fh or die "Unable to close $pidfile: $!";
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub {
        return defined $_[1] && $_[1] == 61752 ? 1 : 0;
    };
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub {
        my ( undef, $name, $pid ) = @_;
        return $name eq $loop_name && $pid == 61751;
    };
    my @running = $runner->running_loops;
    is( scalar( grep { $_->{name} eq $loop_name && $_->{pid} == 61751 } @running ), 1,
        'running_loops trusts the proven committed state when a stale pidfile names a reaped predecessor' );
    ok( -f $runner->_statefile($loop_name),
        'a stale pidfile does not cause cleanup to remove the proven current loop state' );
}

{
    my $loop_name = 'issue617-stop-discovers-stale-pidfile-successor';
    $paths->collector_dir($loop_name);
    my $state = {
        pid => 61753, kind => 'collector',
        process_name => $runner->_process_title($loop_name),
        runtime => $paths->state_root, home => $paths->home,
        startticks => 953, status => 'running', active_worker_pids => [],
    };
    $runner->_write_loop_state( $loop_name, $state );
    my $pidfile = $runner->_pidfile($loop_name);
    open my $pid_fh, '>:raw', $pidfile or die "Unable to write $pidfile: $!";
    print {$pid_fh} "61752\n";
    close $pid_fh or die "Unable to close $pidfile: $!";
    my @signals;
    my $alive = 1;
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub {
        return defined $_[1] && $_[1] == 61752 ? 1 : 0;
    };
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub {
        my ( undef, $name, $pid ) = @_;
        return $name eq $loop_name && $pid == 61753;
    };
    local *Developer::Dashboard::CollectorRunner::_pid_is_running = sub {
        return $alive && defined $_[1] && $_[1] == 61753;
    };
    local *Developer::Dashboard::CollectorRunner::_loop_start_token = sub {
        return { ticks => '953' };
    };
    local *Developer::Dashboard::CollectorRunner::_census_group_members = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_signal_proven = sub {
        my ( undef, $signal, $pid ) = @_;
        push @signals, [ $signal, $pid ];
        $alive = 0 if $signal eq 'TERM' && $pid == 61753;
        return 1;
    };
    local *Developer::Dashboard::CollectorRunner::_generation_at_kill = sub { return 'same' };
    local *Developer::Dashboard::CollectorRunner::_terminate_loop_workers = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub {
        return defined $_[1] && $_[1] == 61752 ? 1 : 0;
    };
    my $stopped = $runner->stop_loop($loop_name);
    is( $stopped, 61753,
        'stop_loop selects the live committed successor instead of its stale predecessor pidfile' );
    is_deeply( \@signals, [ [ 'TERM', 61753 ] ],
        'stop_loop applies its guarded shutdown to the live successor' );
    ok( !-e $runner->_statefile($loop_name) && !-e $pidfile,
        'stop_loop removes successor records only after stopping that successor' );
}

{
    my $loop_name = 'issue617-stop-reused-predecessor-pid-preserves-successor';
    $paths->collector_dir($loop_name);
    my $successor = {
        pid => 61754, kind => 'collector',
        process_name => $runner->_process_title($loop_name),
        runtime => $paths->state_root, home => $paths->home,
        startticks => 954, status => 'running', active_worker_pids => [],
    };
    $runner->_write_loop_state( $loop_name, $successor );
    my $pidfile = $runner->_pidfile($loop_name);
    open my $pid_fh, '>:raw', $pidfile or die "Unable to write $pidfile: $!";
    print {$pid_fh} "61752\n";
    close $pid_fh or die "Unable to close $pidfile: $!";
    my @signals;
    my %alive = ( 61752 => 1, 61754 => 1 );
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub {
        my ( undef, $name, $pid ) = @_;
        return $name eq $loop_name && $pid == 61754;
    };
    local *Developer::Dashboard::CollectorRunner::_pid_is_running = sub {
        return $alive{ $_[1] } ? 1 : 0;
    };
    local *Developer::Dashboard::CollectorRunner::_loop_start_token = sub {
        return { ticks => $_[1] == 61754 ? '954' : '952' };
    };
    local *Developer::Dashboard::CollectorRunner::_census_group_members = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_signal_proven = sub {
        my ( undef, $signal, $pid ) = @_;
        push @signals, [ $signal, $pid ];
        $alive{$pid} = 0 if $signal eq 'TERM';
        return 1;
    };
    local *Developer::Dashboard::CollectorRunner::_generation_at_kill = sub { return 'same' };
    local *Developer::Dashboard::CollectorRunner::_terminate_loop_workers = sub { return 1 };
    my $stopped = $runner->stop_loop($loop_name);
    is( $stopped, 61754,
        'stop_loop selects the committed successor when the stale predecessor PID has been reused' );
    is_deeply( \@signals, [ [ 'TERM', 61754 ] ],
        'stop_loop does not signal the unrelated process that reused the predecessor PID' );
    ok( !-e $runner->_statefile($loop_name) && !-e $pidfile,
        'stop_loop removes successor records only after stopping the committed successor' );
}

{
    my $loop_name = 'issue617-predecessor-cleanup-preserves-successor-generation';
    $paths->collector_dir($loop_name);
    my $predecessor = {
        pid => 61781, kind => 'collector', startticks => 981,
        runtime => $paths->state_root, home => $paths->home,
    };
    my $successor = {
        pid => 61782, kind => 'collector', startticks => 982,
        runtime => $paths->state_root, home => $paths->home, status => 'running',
    };
    $runner->_write_loop_state( $loop_name, $successor );
    open my $pid_fh, '>:raw', $runner->_pidfile($loop_name)
      or die "Unable to write successor pidfile: $!";
    print {$pid_fh} "61782\n";
    close $pid_fh or die "Unable to close successor pidfile: $!";
    ok( !$runner->_cleanup_loop_files( $loop_name, $predecessor ),
        'stale predecessor cleanup refuses a different current loop generation' );
    is( $runner->loop_state($loop_name)->{pid}, 61782,
        'generation-checked cleanup preserves the successor state' );
    is( $files->read( $runner->_pidfile($loop_name) ), "61782\n",
        'generation-checked cleanup preserves the successor pidfile' );
}

{
    my $loop_name = 'issue617-running-loops-missing-pidfile-successor-race';
    $paths->collector_dir($loop_name);
    my $predecessor = {
        pid => 61785, kind => 'collector', startticks => 985,
        runtime => $paths->state_root, home => $paths->home,
        active_worker_pids => [],
    };
    my $successor = {
        pid => 61786, kind => 'collector', startticks => 986,
        runtime => $paths->state_root, home => $paths->home,
        process_name => $runner->_process_title($loop_name), status => 'running',
        active_worker_pids => [],
    };
    $runner->_write_loop_state( $loop_name, $predecessor );
    my $real_cleanup = \&Developer::Dashboard::CollectorRunner::_cleanup_loop_files;
    my $injected_successor = 0;
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub {
        return defined $_[1] && $_[1] == 61785 ? 1 : 0;
    };
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_cleanup_loop_files = sub {
        my ( $self, $name, $expected, $workers_stopped ) = @_;
        if ( !$injected_successor++ && $name eq $loop_name ) {
            $self->_write_loop_state( $name, $successor );
            $files->write( $self->_pidfile($name), $successor->{pid} );
        }
        return $real_cleanup->( $self, $name, $expected, $workers_stopped );
    };
    my @running = $runner->running_loops;
    is( $injected_successor, 1,
        'stale discovery invoked cleanup so the successor race was exercised' );
    ok( !grep( { $_->{name} eq $loop_name } @running ),
        'running_loops does not report the reaped predecessor as a live loop' );
    is( $runner->loop_state($loop_name)->{pid}, 61786,
        'a successor published between stale discovery and cleanup keeps its loop state' );
    is( $files->read( $runner->_pidfile($loop_name) ), '61786',
        'a successor published between stale discovery and cleanup keeps its pidfile' );
}

{
    my $loop_name = 'issue617-stop-preserves-successor-published-at-cleanup';
    $paths->collector_dir($loop_name);
    my $old_state = {
        pid => 61791, kind => 'collector',
        process_name => $runner->_process_title($loop_name),
        runtime => $paths->state_root, home => $paths->home,
        startticks => 991, status => 'running', active_worker_pids => [],
    };
    $runner->_write_loop_state( $loop_name, $old_state );
    my $pidfile = $runner->_pidfile($loop_name);
    open my $pid_fh, '>:raw', $pidfile or die "Unable to write $pidfile: $!";
    print {$pid_fh} "61791\n";
    close $pid_fh or die "Unable to close $pidfile: $!";
    my $new_state = {
        %{$old_state}, pid => 61792, startticks => 992, status => 'running',
    };
    my @signals;
    my $alive = 1;
    local *Developer::Dashboard::Collector::mark_stopped = sub {
        $runner->_write_loop_state( $loop_name, $new_state );
        open my $successor_pidfile, '>:raw', $pidfile
          or die "Unable to write successor pidfile $pidfile: $!";
        print {$successor_pidfile} "61792\n";
        close $successor_pidfile
          or die "Unable to close successor pidfile $pidfile: $!";
        return 1;
    };
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub {
        my ( undef, $name, $pid ) = @_;
        return $name eq $loop_name && $pid == 61791;
    };
    local *Developer::Dashboard::CollectorRunner::_pid_is_running = sub {
        return $alive && defined $_[1] && $_[1] == 61791;
    };
    local *Developer::Dashboard::CollectorRunner::_loop_start_token = sub {
        return { ticks => '991' };
    };
    local *Developer::Dashboard::CollectorRunner::_census_group_members = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_signal_proven = sub {
        my ( undef, $signal, $pid ) = @_;
        push @signals, [ $signal, $pid ];
        $alive = 0 if $signal eq 'TERM' && $pid == 61791;
        return 1;
    };
    local *Developer::Dashboard::CollectorRunner::_generation_at_kill = sub { return 'same' };
    local *Developer::Dashboard::CollectorRunner::_terminate_loop_workers = sub { return 1 };
    my $stopped = $runner->stop_loop($loop_name);
    is( $stopped, 61791, 'stop_loop returns the generation it stopped' );
    is_deeply( \@signals, [ [ 'TERM', 61791 ] ],
        'stop_loop signals only the pre-stop generation' );
    my $after_stop_state = eval { $runner->loop_state($loop_name) };
    is( ref($after_stop_state) eq 'HASH' ? $after_stop_state->{pid} : undef, 61792,
        'stop cleanup preserves a successor published after the pre-stop snapshot' );
    is( $files->read($pidfile), "61792\n",
        'stop cleanup preserves the successor pidfile published at the cleanup boundary' );
}

{
    my $loop_name = 'issue617-stop-handler-already-cleaned';
    $paths->collector_dir($loop_name);
    my $stopped_generation = {
        pid => 61793, kind => 'collector', startticks => 993,
        runtime => $paths->state_root, home => $paths->home,
    };
    ok( $runner->_cleanup_loop_files( $loop_name, $stopped_generation, 1 ),
        'cleanup accepts that the loop handler already removed both stopped-generation files' );
}

{
    my $loop_name = 'issue617-reaped-state-retains-live-worker-records';
    $paths->collector_dir($loop_name);
    $runner->_write_loop_state( $loop_name, {
        pid => 61771, kind => 'collector',
        process_name => $runner->_process_title($loop_name),
        runtime => $paths->state_root, home => $paths->home,
        startticks => 971, status => 'running', active_worker_pids => [61772],
    } );
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub {
        return defined $_[1] && $_[1] == 61771 ? 1 : 0;
    };
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_pid_is_running = sub {
        return defined $_[1] && $_[1] == 61772;
    };
    my @running = $runner->running_loops;
    ok( !grep( { $_->{name} eq $loop_name } @running ),
        'running_loops does not report a reaped loop as running when its worker remains' );
    ok( -f $runner->_statefile($loop_name),
        'running_loops retains the reaped loop state while an active worker may still run' );
    is_deeply( [ $runner->_state_active_worker_pids($loop_name) ], [61772],
        'retained state keeps the worker pid needed by a later stop sweep' );
}

{
    my $loop_name = 'issue617-clean-stale-pidfile';
    $paths->collector_dir($loop_name);
    my $pidfile = $runner->_pidfile($loop_name);
    open my $pid_fh, '>:raw', $pidfile or die "Unable to write $pidfile: $!";
    print {$pid_fh} "61761\n";
    close $pid_fh or die "Unable to close $pidfile: $!";
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub {
        return defined $_[1] && $_[1] == 61761 ? 1 : 0;
    };
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub { return 0 };
    my @running = $runner->running_loops;
    ok( !grep( { $_->{name} eq $loop_name } @running ),
        'running_loops does not report a stale pidfile without committed loop state' );
    ok( !-e $pidfile,
        'running_loops removes a reaped stale pidfile after committed-state discovery' );
}

{
    my $loop_name = 'issue617-reaped-state-pidfile';
    $paths->collector_dir($loop_name);
    my $state = {
        pid => 61764, kind => 'collector',
        name => $loop_name,
        process_name => $runner->_process_title($loop_name),
        runtime => $paths->state_root, home => $paths->home,
        startticks => 964, status => 'running',
    };
    my $state_file = $runner->_statefile($loop_name);
    open my $state_fh, '>:raw', $state_file or die "Unable to write $state_file: $!";
    print {$state_fh} encode_json($state);
    close $state_fh or die "Unable to close $state_file: $!";
    ok( -f $state_file, 'reaped-state fixture has a committed loop state file' );
    my $pidfile = $runner->_pidfile($loop_name);
    open my $pid_fh, '>:raw', $pidfile or die "Unable to write $pidfile: $!";
    print {$pid_fh} '61764';
    close $pid_fh or die "Unable to close $pidfile: $!";
    my $reaped = 0;
    local *Developer::Dashboard::CollectorRunner::_reap_child_process = sub {
        return 0 if !defined $_[1] || $_[1] != 61764;
        return $reaped++ ? 0 : 1;
    };
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub { return 0 };
    my @running = $runner->running_loops;
    ok( !grep( { $_->{name} eq $loop_name } @running ),
        'running_loops does not report the reaped loop state as running' );
    ok( !-e $runner->_statefile($loop_name) && !-e $pidfile,
        'running_loops cleans state and pidfile after the matching pid was reaped in the first pass' )
      or diag "state=" . ( -e $runner->_statefile($loop_name) ? 'exists' : 'absent' )
        . " pidfile=" . ( -e $pidfile ? 'exists' : 'absent' ) . " reaped_calls=$reaped";
}

{
    my $loop_name = 'issue617-adopt-successor-after-stale-pidfile';
    $paths->collector_dir($loop_name);
    my $state = {
        pid => 61762, kind => 'collector',
        process_name => $runner->_process_title($loop_name),
        runtime => $paths->state_root, home => $paths->home,
        startticks => 962, status => 'running',
    };
    $runner->_write_loop_state( $loop_name, $state );
    my $pidfile = $runner->_pidfile($loop_name);
    open my $pid_fh, '>:raw', $pidfile or die "Unable to write $pidfile: $!";
    print {$pid_fh} "61763\n";
    close $pid_fh or die "Unable to close $pidfile: $!";
    local *Developer::Dashboard::CollectorRunner::_find_running_loop = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { return 0 };
    local *Developer::Dashboard::CollectorRunner::_state_confirms_managed_loop = sub {
        my ( undef, $name, $pid ) = @_;
        return $name eq $loop_name && $pid == 61762;
    };
    local *Developer::Dashboard::CollectorRunner::_loop_identity_fields = sub {
        return ( startticks => 962 );
    };
    my $adopted = $runner->_adopt_existing_loop_if_running(
        pidfile => $pidfile, name => $loop_name,
        title => $state->{process_name}, interval => 1, schedule_mode => 'interval',
    );
    is( $adopted, 61762,
        'collector startup adopts the proven successor instead of spawning over a stale pidfile' );
    my $written_pid = do {
        open my $read_fh, '<:raw', $pidfile or die "Unable to read $pidfile: $!";
        local $/;
        scalar <$read_fh>;
    };
    is( $written_pid, '61762',
        'collector startup repairs the stale pidfile to the adopted successor' );
}

done_testing();

__END__

=head1 NAME

t/1302-issue617-successor-state.t - preserve successor web identity during stop

=head1 PURPOSE

Pins the Issue 617 race where an older stop saves a surviving process-family
claim after a successor has published a new web identity. It also pins strict
identity-census rejection of malformed records, tokened claim supersession,
empty-state cleanup, read-only discovery during state-lock failure, stale
starter exclusion, signal shutdown lock reuse, sticky incomplete family
censuses, early descendant retention, and collector discovery and startup
recovery when loop state committed but a pidfile was missing or stale.
Collector stop also selects a proven committed successor when a stale
predecessor PID has been reused by an unrelated live process.
An unpublished loop child must wait for its committed identity record before
its first tick, and stale state-only cleanup is tested against a successor
published after discovery but before unlink. A direct Windows starter call
must hold the publication lock through spawn and record publication. The
deliberate tokenless startup exception is carried by a one-start marker, while
cleanup must retain an epoch-only successor that reuses the predecessor PID.

=head1 WHY IT EXISTS

A stop snapshots web state before teardown. If it later writes that stale
snapshot to retain an unproven descendant, it can replace a successor's PID,
generation token, and endpoint. The stop must preserve the latest published
identity while retaining the surviving claim. The surrounding lifecycle must
also continue to expose a proven listener when state refresh cannot acquire
its lock, avoid adopting a concurrent live starting record, and retain
incomplete census results. A committed collector state is authoritative when
its matching live process stands but pidfile publication failed, and when a
stale pidfile's numeric PID has been reused by an unrelated process. In the
latter case, cleanup must stop only the state-confirmed successor and must not
erase its records through the reused PID. The loop child must also wait for
the starter publication lock so a failed starter write cannot launch a worker
whose identity was never committed.
It also verifies that failed loop-state staging is cleaned up and that a
refused web starting-state publication prevents the starter pidfile from being
written. Stale recovery, stop, and shutdown cells verify that unreadable loop
state is reported and retained without unsafe cleanup.
The Windows helper can also be called directly, so it must enforce the same
lock boundary as its normal start path. The pre-existing tokenless exception
must remain usable without allowing every missing record through the child
gate. Cleanup must compare the whole process generation when a same-PID
successor has only its epoch token.

=head1 WHEN TO USE

Run this test when changing web-state publication, process-family claim
persistence, web discovery, collector-loop discovery, or concurrent start,
stop, and signal handling.

=head1 HOW TO USE

From the CODE checkout, run:

  prove -b -j 10 -lv t/1302-issue617-successor-state.t

=head1 WHAT USES IT

The Issue 617 TDD cycle and Perl test harness use this test to ensure a
predecessor stop cannot erase a successor's published web identity and a
reused stale collector PID cannot erase the successor's committed state.

=head1 EXAMPLES

The fixture presents a predecessor's saved state and a newer successor state,
then verifies that persistence retains the successor identity and unions both
generations' unresolved family claims. Separate cells verify stale and
snapshot-free cleanup refusal, empty cleanup, and fail-closed census handling
for malformed files. Claim tests prove a tokened generation replaces a
tokenless claim. Web discovery tests cover failed refreshes, a separate proven
listener, exclusion of the same stale starter pid, and the absence of a second
lock attempt through cleanup. Other cells preserve early proven descendants
in the final cleanup verdict, retain incomplete census results, verify signal
shutdown lock reuse, and distinguish live committed collector state from a
reaped state when no pidfile exists, committed successor state when a stale
pidfile names its reaped predecessor, cleanup after the matching state pid is
reaped, and startup adoption with pidfile repair.
Additional collector cells require stop_loop to target a live successor behind
a dead predecessor pidfile, preserve active worker records while their loop is
reaped, refuse predecessor cleanup after a successor generation is written,
select a committed successor when a stale predecessor PID has been reused,
and accept an already-cleaned state and pidfile from the signal handler. A
publication-gate cell refuses the first worker tick without a committed loop
identity, and a missing-pidfile cell publishes a successor between stale loop
discovery and cleanup to prove the successor files survive. The direct Windows
starter cell asserts that spawn and state publication happen under the lock;
the tokenless marker cell proves the child consumes only an explicit
one-start authorisation; and an epoch-only same-PID successor cell proves stale
cleanup preserves both successor files.
Other cells make malformed-state recovery warn without aborting its caller,
make stop refuse action after an unreadable cleanup snapshot, and make the
shutdown handler report a final read error while exiting with files retained.

=cut
