#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;

use lib 'lib';

use Developer::Dashboard::RuntimeManager;

my $manager = bless {}, 'Developer::Dashboard::RuntimeManager';
my $runtime_root = '/tmp/issue617-preterm-runtime';
my $candidate_pid = $$ + 100;
my ( $snapshot_reads, @signals ) = ( 0 );

no warnings qw(redefine once);
local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
    return ( { pid => $candidate_pid, args => 'developer-dashboard web' } );
};
local *Developer::Dashboard::RuntimeManager::_proc_owned_by_current_user = sub { return 1 };
local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return $runtime_root };
local *Developer::Dashboard::RuntimeManager::_marker_role = sub { return 'serve' };
local *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub {
    $snapshot_reads++;
    return { $candidate_pid => $snapshot_reads == 1 ? 'ticks=700;started=200' : 'ticks=700;started=201' };
};
local *Developer::Dashboard::RuntimeManager::_identity_records = sub { return () };
local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return 0 };
local *Developer::Dashboard::RuntimeManager::_checked_proof = sub { return {} };
local *Developer::Dashboard::RuntimeManager::_gated_signal = sub {
    my ( undef, $signal, undef, @pids ) = @_;
    push @signals, [ $signal, @pids ];
    return 1;
};

my $stopped = $manager->_pkill_perl(
    'web', undef, { runtime_root => $runtime_root, kind => 'serve' }
);

ok( $snapshot_reads >= 2,
    'the pre-TERM recheck read the refined identity snapshot' );
is( scalar @signals, 1,
    'unchanged start ticks pass the pre-TERM generation recheck after epoch refinement' );
is( $signals[0][0], 'TERM', 'the proven web generation receives TERM' ) if @signals;
ok( $stopped, 'TERM completion remains successful when the process exits' );

done_testing();

__END__

=head1 NAME

t/1292-issue617-preterm-generation.t - tick-first TERM generation recheck

=head1 PURPOSE

Pins the generation comparison performed immediately before C<_pkill_perl>
sends TERM. When start ticks remain equal and the fallback creation epoch
changes, the recheck must still treat the process as the same generation.

=head1 WHY IT EXISTS

Packed snapshots can contain both start ticks and a creation epoch. Comparing
their strings rejects an unchanged process when the epoch source refines while
the start ticks remain stable. That false mismatch withholds TERM from a
proven process. The comparison must use the shared ticks-first snapshot rule.

=head1 WHEN TO USE

Run this test when changing process identity snapshots, TERM proof rechecks,
or the shared start-token comparison used by runtime shutdown.

=head1 HOW TO USE

From the CODE checkout, run:

  prove -b -j 10 -lv t/1292-issue617-preterm-generation.t

=head1 WHAT USES IT

The Issue 617 TDD cycle and the Perl test harness use this file to verify that
an epoch refinement does not invalidate an unchanged start-tick generation at
the TERM boundary.

=head1 EXAMPLES

The test uses a PID distinct from its own process, supplies the same start ticks
with a changed epoch, proves the
pre-TERM generation check admits the process, asserts that the second snapshot
was read, and confirms TERM is sent.

=cut
