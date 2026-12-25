#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use File::Temp qw(tempdir);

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

done_testing();

__END__

=head1 NAME

t/1302-issue617-successor-state.t - preserve successor web identity during stop

=head1 PURPOSE

Pins the Issue 617 race where an older stop saves a surviving process-family
claim after a successor has published a new web identity.

=head1 WHY IT EXISTS

A stop snapshots web state before teardown. If it later writes that stale
snapshot to retain an unproven descendant, it can replace a successor's PID,
generation token, and endpoint. The stop must preserve the latest published
identity while retaining the surviving claim.

=head1 WHEN TO USE

Run this test when changing web-state publication, process-family claim
persistence, or concurrent start and stop handling.

=head1 HOW TO USE

From the CODE checkout, run:

  prove -b -j 10 -lv t/1302-issue617-successor-state.t

=head1 WHAT USES IT

The Issue 617 TDD cycle and Perl test harness use this test to ensure a
predecessor stop cannot erase a successor's published web identity.

=head1 EXAMPLES

The fixture presents a predecessor's saved state and a newer successor state,
then verifies that persistence retains the successor identity and unions both
generations' unresolved family claims. Separate cells verify stale and
snapshot-free cleanup refusal, and pin the fail-closed startup ruling when
the identity census itself cannot be completed.

=cut
