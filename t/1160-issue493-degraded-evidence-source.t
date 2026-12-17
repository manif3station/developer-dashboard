use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
use JSON::XS ();

use lib 'lib';

use Developer::Dashboard::GoRoutine qw(process_running spawn terminate_process wait_process);

# Issue 493 pins: the degraded mode's evidence source.
#
# The single-instance judgement (issue 436) resolves a
# token mode per runner: 'table' where the process table
# enumerates, 'source' where it cannot but a token source
# exists, 'none' where the platform has none. In the
# source mode the judgement's per-process facts - the
# process state and the start ticks - are read from
# procfs: the state from /proc/<pid>/stat directly, the
# ticks through the collector's procfs read under its
# $PROCFS_ROOT seam. macOS has no procfs, so there the
# degraded judgement has no evidence at all, and Faye's
# installed-master hostile read found the five red cells
# in t/1144 (tests 70, 84, 99 to 101) that this ticket
# carries. Those cells judge the behaviour on the Mac
# leg; this file pins the evidence source itself, by
# forcing the no-procfs arrangement on any platform:
# the process table stubbed to a present table that
# cannot enumerate (the degraded arrangement, as
# t/1144's degraded pins stub it) and the procfs root
# localised away - to a fabricated tree, or to an
# unreachable path.
#
# The settled design puts the state read on the same
# seam as the ticks read and gives the degraded mode a
# platform-true state and start-token read where the
# procfs read cannot answer. The pins are written
# against that design: at master the state read ignores
# the seam and the ticks read dies with the unreachable
# root, so pins 1 to 3 stand red here; pin 4 is a guard,
# green before and after, against the repair widening a
# tokenless record to existence alone. Pin 5 is the
# cross-mode cell: a record written in the forced
# arrangement, judged with the table restored - the
# guard against the degraded token living in a different
# value space from the table's, which would read every
# degraded-written record as a recycled pid.

my $suite_lock_dir = tempdir( CLEANUP => 1 );
$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK}
  = File::Spec->catfile( $suite_lock_dir, 'menu.lock' );

my $runner_loaded = eval { require Developer::Dashboard::SystemMenu::Runner; 1 };
ok( $runner_loaded, 'system-menu runner module loads without starting a native menu' )
  or diag( $@ || 'runner module failed to load' );

# The pins below stage the degraded (source-mode) token
# read. Where the platform's capability report names no
# token source at all (token_source 'none'), that mode
# cannot arise - the claim runs on existence alone - and
# the degraded read has nothing to read, so the pins
# stand down there with the reason named. The gate is
# the capability, never the OS name and never the
# table's shape: an absent table on a platform WITH a
# token source is the very case these pins judge.
my $token_caps = eval { Developer::Dashboard::GoRoutine::process_table_capabilities() } || {};
my $no_token_source
  = defined $token_caps->{token_source} && $token_caps->{token_source} eq 'none';
my $no_token_source_reason
  = 'no token source on this platform (token_source none): the degraded token read has nothing to read and source mode cannot arise';

package Local::DegradedTestStore;
sub new { return bless {}, shift }
sub list_indicators { return () }

package main;

sub _config {
    return { collectors => [
        { name => 'build', indicator => { macmenu => JSON::XS::true, icon => 'W' } },
    ] };
}

sub _new_runner {
    my ( $dir, $command ) = @_;
    return Developer::Dashboard::SystemMenu::Runner->new(
        config         => _config(),
        platform       => 'macos',
        store          => Local::DegradedTestStore->new,
        worker_command => $command,
    );
}

sub _fake_worker_command {
    my ($state_dir) = @_;
    my $worker = File::Spec->catfile( $state_dir, 'fake-menu-worker.pl' );
    open my $fh, '>', $worker or die "Unable to write fake menu worker '$worker': $!";
    print {$fh} <<'WORKER' or die "Unable to write fake menu worker '$worker': $!";
use strict;
use warnings;
use JSON::XS ();
my ($state_dir) = @ARGV;
local $/;
my $json = <STDIN>;
my $items = JSON::XS->new->utf8->decode($json);
$SIG{TERM} = sub { exit 0 };
$SIG{INT} = $SIG{TERM};
my $entered_tmp = "$state_dir/entered.json.tmp-$$";
open my $fh, '>', $entered_tmp or die "fake worker cannot record entry: $!";
print {$fh} JSON::XS->new->utf8->canonical->encode($items);
close $fh or die "fake worker cannot close entry file: $!";
rename $entered_tmp, "$state_dir/entered.json"
  or die "fake worker cannot publish entry file: $!";
while (1) { sleep 1; }
WORKER
    close $fh or die "Unable to close fake menu worker '$worker': $!";
    return [ $^X, $worker, $state_dir ];
}

sub _spawn_sleeper {
    my ($dir) = @_;
    my $script = File::Spec->catfile( $dir, 'sleeper.pl' );
    open my $fh, '>', $script or die "Unable to write sleeper '$script': $!";
    print {$fh} "sleep 1 while 1;\n" or die "Unable to write sleeper '$script': $!";
    close $fh or die "Unable to close sleeper '$script': $!";
    return spawn( [ $^X, $script ], {} );
}

sub _real_token_for {
    my ($pid) = @_;
    my $table = Developer::Dashboard::GoRoutine::process_table();
    return undef if !$table || $table->{table_absent};
    for my $row ( @{ $table->{rows} || [] } ) {
        return $row->{start_token} if $row->{pid} && $row->{pid} == $pid;
    }
    return undef;
}

sub _wait_for_file {
    my ( $path, $limit ) = @_;
    for ( 1 .. ( $limit * 4 ) ) {
        return 1 if -e $path;
        select undef, undef, undef, 0.25;
    }
    return 0;
}

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or return '';
    local $/;
    my $text = <$fh>;
    close $fh;
    return defined $text ? $text : '';
}

# A fabricated procfs stat line for one process: the
# state letter and the start ticks where the two procfs
# readers look for them - the state as the first field
# after the command name, the ticks at field 19 of the
# same split.
sub _fabricated_stat {
    my ( $pid, $state, $ticks ) = @_;
    my @fields = ( $state, 1, (0) x 17, $ticks );
    return "$pid (fake) " . join( ' ', @fields ) . "\n";
}

my $unreachable_root = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'no-such-procfs' );

# Pin 1: the state read stands on the seam. A fabricated
# procfs tree says a live sleeper stands at state Z,
# with the sleeper's real start ticks in the ticks
# field, so the ticks comparison cannot be what decides:
# judged through the seam, the recorded process is dead
# and not standing. At master the state read ignores
# the seam, reads the sleeper's true state, and the
# matching ticks judge it standing.
SKIP: {
    skip $no_token_source_reason, 2 if $no_token_source;
    my $dir     = tempdir( CLEANUP => 1 );
    my $sleeper = _spawn_sleeper($dir);
    my $token   = _real_token_for($sleeper);
    ok( $sleeper && process_running($sleeper) && defined $token && $token ne '',
        'pin 1 premise: a live sleeper stands with its real start token captured' );
    my $fake_root = tempdir( CLEANUP => 1 );
    my $stat_dir  = File::Spec->catdir( $fake_root, $sleeper );
    mkdir $stat_dir or die "Unable to make fabricated stat dir '$stat_dir': $!";
    my $stat_path = File::Spec->catfile( $stat_dir, 'stat' );
    open my $sfh, '>', $stat_path or die "Unable to write fabricated stat '$stat_path': $!";
    print {$sfh} _fabricated_stat( $sleeper, 'Z', $token )
      or die "Unable to write fabricated stat '$stat_path': $!";
    close $sfh or die "Unable to close fabricated stat '$stat_path': $!";
    my $verdict;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_table
          = sub { return { table_absent => 0, rows => [] } };
        local $Developer::Dashboard::CollectorRunner::PROCFS_ROOT = $fake_root;
        my $runner = _new_runner($dir);
        $verdict = $runner->_standing_instance_alive( $sleeper, $token );
    }
    ok( defined $verdict && !$verdict,
        'pin 1: judged through the seam, a record whose state reads Z is not standing, whatever its token says' );
    terminate_process( $sleeper, 'KILL' );
    wait_process($sleeper);
}

# Pin 2: a start under the forced arrangement captures
# its own start token and completes its record. The
# token is defined, stable across two reads, and the
# completed record carries a defined token for the
# worker. At master the ticks read dies with the
# unreachable root, the own token is undef, and the
# start dies at its claim phase.
SKIP: {
    skip $no_token_source_reason, 4 if $no_token_source;
    my $dir = tempdir( CLEANUP => 1 );
    my ( $token_a, $token_b, $pid, $error, $record_text );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_table
          = sub { return { table_absent => 0, rows => [] } };
        local $Developer::Dashboard::CollectorRunner::PROCFS_ROOT = $unreachable_root;
        my $probe = _new_runner( $dir, _fake_worker_command($dir) );
        $token_a = $probe->_own_start_token('source');
        $token_b = $probe->_own_start_token('source');
        my $runner = _new_runner( $dir, _fake_worker_command($dir) );
        $pid = eval { $runner->start };
        $error = $@ || '';
        # The record is read before the stop: stop clears a
        # record that stands exactly as its start left it,
        # under its standing rule, so a read after the stop
        # would judge the cleanup, not the completion.
        $record_text = _slurp( $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} ) if $pid;
        eval { $runner->stop } if $pid;
    }
    ok( defined $token_a && $token_a ne '',
        'pin 2: the degraded own-token read answers where procfs cannot be read' );
    ok( defined $token_b && defined $token_a && $token_b eq $token_a,
        'pin 2: the degraded own-token read is stable across two reads' );
    ok( $pid && !$error, 'pin 2: a start under the forced arrangement stands its worker' );
    my ( $rec_pid, $rec_token ) = split /\s+/, ( $record_text || '' );
    ok( $pid && $rec_pid && $rec_pid == $pid && defined $rec_token && $rec_token ne '',
        'pin 2: the completed record carries a defined token for the worker' );
}

# Pin 3: a start whose worker has already ended, under
# the forced arrangement, reports none standing without
# an exception. At master the start dies at its claim
# phase; a repair that supplies tokens without a state
# read completes the dead worker's record instead.
SKIP: {
    skip $no_token_source_reason, 1 if $no_token_source;
    my $dir = tempdir( CLEANUP => 1 );
    my $worker = File::Spec->catfile( $dir, 'dies.pl' );
    open my $wfh, '>', $worker or die "Unable to write dying worker '$worker': $!";
    print {$wfh} "open my \$efh, '>', '" . File::Spec->catfile( $dir, 'entered' )
      . "' or die \$!;\nprint {\$efh} \$\$; close \$efh;\n"
      or die "Unable to write dying worker '$worker': $!";
    close $wfh or die "Unable to close dying worker '$worker': $!";
    my ( $pid, $error );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_table
          = sub { return { table_absent => 0, rows => [] } };
        local $Developer::Dashboard::CollectorRunner::PROCFS_ROOT = $unreachable_root;
        my $runner = _new_runner( $dir, [ $^X, $worker, $dir ] );
        $pid = eval { $runner->start };
        $error = $@ || '';
        eval { $runner->stop } if $pid;
    }
    # No premise on the worker having run: at master the
    # start dies at its claim phase, before the spawn, and
    # that death is the first red this pin carries.
    ok( !$pid && !$error,
        'pin 3: a start whose worker has already ended reports none standing, without an exception, under the forced arrangement' );
}

# Pin 4 (guard): a tokenless record is unproven, never
# standing - in the forced arrangement as everywhere.
# A live process stands at the recorded pid throughout;
# existence alone must not judge it the instance.
SKIP: {
    skip $no_token_source_reason, 2 if $no_token_source;
    my $dir     = tempdir( CLEANUP => 1 );
    my $sleeper = _spawn_sleeper($dir);
    ok( $sleeper && process_running($sleeper),
        'pin 4 premise: a live process stands at the recorded pid' );
    my $verdict;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_table
          = sub { return { table_absent => 0, rows => [] } };
        local $Developer::Dashboard::CollectorRunner::PROCFS_ROOT = $unreachable_root;
        my $runner = _new_runner($dir);
        $verdict = $runner->_standing_instance_alive( $sleeper, undef );
    }
    ok( defined $verdict && !$verdict,
        'pin 4: a tokenless record is not standing under the forced arrangement - existence alone never widens' );
    terminate_process( $sleeper, 'KILL' );
    wait_process($sleeper);
}

# Pin 5: cross-mode - a record written in the forced
# arrangement, judged standing with the table restored.
# The degraded token read and the table must speak the
# one token space: where they do not, the record the
# degraded start wrote reads as another process to the
# table-mode judgement, and a second start takes over a
# standing instance.
SKIP: {
    skip $no_token_source_reason, 2 if $no_token_source;
    my $dir = tempdir( CLEANUP => 1 );
    my ( $pid, $error, $first );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_table
          = sub { return { table_absent => 0, rows => [] } };
        local $Developer::Dashboard::CollectorRunner::PROCFS_ROOT = $unreachable_root;
        $first = _new_runner( $dir, _fake_worker_command($dir) );
        $pid = eval { $first->start };
        $error = $@ || '';
    }
    ok( $pid && !$error, 'pin 5 phase A: the degraded start stands and completes its record' );
    my ( $second, $second_error );
    if ($pid) {
        my $dir2 = tempdir( CLEANUP => 1 );
        my $runner2 = _new_runner( $dir2, _fake_worker_command($dir2) );
        $second = eval { $runner2->start };
        # A yield and a death both return false from the
        # eval; only the error tells them apart.
        $second_error = $@ || '';
        eval { $runner2->stop } if $second;
    }
    ok( $pid && !$second && !$second_error,
        'pin 5 phase B: with the table restored, a second start yields to the degraded-written record' );
    eval { $first->stop } if $pid;
}

done_testing();

__END__

=head1 NAME

t/1160-issue493-degraded-evidence-source.t - pins the degraded mode's evidence source for the single-instance judgement (issue 493)

=head1 PURPOSE

Pins the requirement that where procfs does not exist,
the single-instance judgement's degraded mode still
reads a process's state and start token from a
platform-true source: a dead worker is judged dead, a
start can capture its own token, an ended worker
reports none standing, and a tokenless record is never
widened to existence alone.

=head1 WHY IT EXISTS

Issue 493, the follow-up to issue 436 found by Faye's
installed-master hostile read on the new Mac: in the
degraded mode both per-process reads are procfs reads,
so on macOS the judgement has no evidence and each of
its judgement points falls to a no-evidence default -
t/1144 tests 70, 84 and 99 to 101 red there, green
where procfs answers. This file forces the no-procfs
arrangement on any platform, through the collector's
procfs root seam and a stubbed non-enumerating table,
so the evidence source is judged where the pins are
built as well as on the Mac leg.

=head1 WHEN TO USE

Run it when changing the Runner's token modes, its
state or start-token reads, or the collector's procfs
reads those ride on.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1160-issue493-degraded-evidence-source.t

Each pin arranges the degraded mode explicitly - the
process table stubbed to a present table listing
nothing, the procfs root localised to a fabricated
tree or an unreachable path - and judges the verdict
or the start that follows, with real processes (a live
sleeper, an unreaped state, a worker that exits at
once) as the evidence under judgement.

=head1 WHAT USES IT

The issue 493 TDD cycle: these pins and t/1144's five
red cells first, then the platform-true read in the
Runner's degraded mode, then the neighbour set
(t/1144 whole, t/1085, t/1018) and the branch proof,
whose Mac leg judges the five cells in their own
terms.

=head1 EXAMPLES

A record names a live sleeper and its real start
token, while a fabricated procfs tree reports that
process at state Z with the same ticks: judged through
the seam, the record is not standing, because a state
read that follows the seam believes the tree's Z over
the token's match.

A start made with the procfs root unreachable still
stands its worker and completes the record with a
defined token, because the degraded mode's own-token
read answers from the platform where procfs cannot.

Expected state: on the master this file was written
against, pins 1 to 3 fail (the state read ignores the
seam; the own-token read dies with the unreachable
root and the start dies at its claim), pin 4 passes,
and pin 5 fails at its first phase on the same claim
death. Once the degraded mode reads state and token
from a platform-true source on the seam, in the
table's own token space, the file passes in full.

=cut
