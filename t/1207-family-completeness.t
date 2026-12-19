use strict;
use warnings;

# Issue 619 (479 follow-up): family completeness. Safety
# gated 479; this file judges availability only, and the
# proven-identity ruling stands in full - only recorded
# pid plus ticks/creation plus own runtime scope, rechecked
# before TERM and KILL, may be signalled; unrecorded,
# tokenless or ambiguous processes are named, never killed.
# Nothing here may re-widen a sweep. Requirements, no more:
# no finished verdict while a proven member stands;
# late-born proven children are reached or named;
# master-dead own workers are reclaimed proven or the
# limit is loud. Cells are staged by the t/09 seams (fake
# pids, signal leaf recorded, nothing real signalled), so
# they judge the POSIX roads on Linux and macOS alike;
# real Mac and Windows legs are owed, named in the record,
# and a skip is not a pass.

use File::Temp qw(tempdir);
use File::Spec;
use Test::More;

use lib 'lib';

use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;

plan skip_all =>
  'issue 619: POSIX roads staged by seam; real Windows leg owed, not passed'
  if $^O eq 'MSWin32';

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} =
  File::Spec->catdir( $home, 'state' );
my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $manager = bless { paths => $paths, files => $files, config => $config },
  'Developer::Dashboard::RuntimeManager';

# Staged pids: proven master, its proven child, a foreign
# neighbour and an unrecorded tokenless bystander.
my ( $MASTER, $CHILD, $NEIGHBOUR, $BYSTANDER ) = ( 613_900, 613_901, 613_902, 613_903 );

# _marker_reader()
# The t/09 staged environ seam: master and child carry this
# runtime's root and the serve word, the neighbour another
# runtime's root, the bystander nothing.
# Input: none. Output: code reference for the marker seam.
sub _marker_reader {
    my %root = (
        $MASTER    => $paths->state_root,
        $CHILD     => $paths->state_root,
        $NEIGHBOUR => File::Spec->catdir( $home, 'other-runtime' ),
    );
    return sub {
        my ( undef, $pid, $key ) = @_;
        return $root{$pid} if $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return '1'
          if $key eq 'DEVELOPER_DASHBOARD_WEB_SERVICE' && $root{$pid};
        return undef;
    };
}

{
    # The stop_web POSIX road over the t/09 seams. The tree
    # and the live set are read live, so a cell can birth a
    # child inside the TERM burst exactly as a master
    # respawning a worker during its own teardown does.
    my ( $state, @rows, $tree, %live, @signals, @warnings, $on_signal,
        $ajax_verdict );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return @rows };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $tree };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = _marker_reader();
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { 'd2 web: 127.0.0.1:7911' };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees =
      sub { return $ajax_verdict };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        $on_signal->( $signal, @pids ) if $on_signal;
        return scalar @pids;
    };
    $state = { pid => $MASTER, host => '127.0.0.1', port => 7911, status => 'running' };
    @rows = ( { pid => $MASTER, uid => $< + 0, args => 'd2 web: 127.0.0.1:7911' } );
    my $master_row = { pid => $MASTER, ppid => 1, pgid => $MASTER, state => 'S', ticks => 111, started => 1000 };
    my $child_row  = { pid => $CHILD, ppid => $MASTER, pgid => $MASTER, state => 'S', ticks => 222, started => 2000 };
    my @controls = (
        { pid => $NEIGHBOUR, ppid => 1, pgid => $NEIGHBOUR, state => 'S', ticks => 333, started => 2000 },
        { pid => $BYSTANDER, ppid => 1, pgid => $BYSTANDER, state => 'S', ticks => 444, started => 2000 },
    );
    my $stop = sub {
        @signals  = ();
        @warnings = ();
        my $returned;
        my $error = eval {
            local $SIG{__WARN__} = sub { push @warnings, $_[0] };
            $returned = $manager->stop_web;
            1;
        } ? '' : $@;
        return ( $returned, $error );
    };
    my $signalled = sub {
        my ($pid) = @_;
        return grep { grep { $_ == $pid } @{$_}[ 1 .. $#{$_} ] } @signals;
    };
    my $named = sub {
        my ($pid) = @_;
        return grep { /\b$pid\b/ } @warnings;
    };

    # Premise: the child, when a census can see it, is a
    # proven member - own marker, own scope, younger than
    # the recorded master it descends from. Without this
    # the cells below could be refused for identity, which
    # 479 already settled, instead of judged for reach.
    $tree = [ $master_row, $child_row, @controls ];
    ok( $manager->_identity_gate( [$CHILD], kind => 'serve' )->{$CHILD},
        'issue 619 premise: the staged child is a proven member when listed' );
    ok( !$manager->_identity_gate( [$NEIGHBOUR], kind => 'serve' )->{$NEIGHBOUR}
          && !$manager->_identity_gate( [$BYSTANDER], kind => 'serve' )->{$BYSTANDER},
        'issue 619 premise: neighbour and bystander are not proven' );

    # Late-born: no child at entry; the master forks it
    # inside the TERM burst and dies only at the KILL, so a
    # re-census at either step can see it standing under a
    # proven root. Reached, named, or no finished verdict -
    # the ticket's three honest endings, no design invented.
    $tree = [ $master_row, @controls ];
    %live = ( $MASTER => 1, $NEIGHBOUR => 1, $BYSTANDER => 1 );
    $ajax_verdict = 1;
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        if ( $signal eq 'TERM' && grep { $_ == $MASTER } @pids ) {
            $tree = [ $master_row, $child_row, @controls ];
            $live{$CHILD} = 1;
        }
        delete $live{$MASTER} if $signal eq 'KILL' && grep { $_ == $MASTER } @pids;
        delete $live{$CHILD}  if grep { $_ == $CHILD } @pids;
    };
    my ( $returned, $error ) = $stop->();
    ok( $signalled->($CHILD) || $named->($CHILD) || $error
          || ( defined $returned && !$returned ),
        'issue 619 late-born: a proven child born during TERM is reached or named, never a finished verdict over it' )
      or diag "returned=" . ( $returned // 'undef' ) . " signals=@{[map {join q{:}, @$_} @signals]} warnings=@warnings";
    ok( !$signalled->($NEIGHBOUR) && !$signalled->($BYSTANDER),
        'issue 619 late-born controls: neighbour and unrecorded bystander take no signal' );

    # Standing from the start: the same proven member in
    # every census, neither listener nor titled nor ajax.
    # No finished verdict while a proven member stands.
    $tree = [ $master_row, $child_row, @controls ];
    %live = ( $MASTER => 1, $CHILD => 1, $NEIGHBOUR => 1, $BYSTANDER => 1 );
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{$MASTER} if grep { $_ == $MASTER } @pids;
        delete $live{$CHILD}  if grep { $_ == $CHILD } @pids;
    };
    ( $returned, $error ) = $stop->();
    ok( $signalled->($CHILD) || $named->($CHILD) || $error
          || ( defined $returned && !$returned ),
        'issue 619 standing member: a proven non-listener descendant is reached or named, never forgotten finished' );
    ok( !$signalled->($NEIGHBOUR) && !$signalled->($BYSTANDER),
        'issue 619 standing controls: neighbour and bystander still take no signal' );

    # Silent descendant, verdict arm: the recorded-tree
    # cash-out reports a member still standing (its 0), the
    # serve itself dies cleanly on TERM. Standing must
    # propagate false; discarding the verdict reports the
    # stop finished over the descendant it just judged.
    $tree = [ $master_row, @controls ];
    %live = ( $MASTER => 1, $NEIGHBOUR => 1, $BYSTANDER => 1 );
    $ajax_verdict = 0;
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{$MASTER} if grep { $_ == $MASTER } @pids;
    };
    ( $returned, $error ) = $stop->();
    ok( $error || ( defined $returned && !$returned ),
        'issue 619 silent descendant: a recorded tree left standing is never a finished stop' )
      or diag "returned=" . ( $returned // 'undef' );

    # Control: everything proven dies, the trees cash out
    # clean, the stop still returns its stopped pid - so
    # refusing or failing everything cannot pass this file.
    $tree = [ $master_row, @controls ];
    %live = ( $MASTER => 1, $NEIGHBOUR => 1, $BYSTANDER => 1 );
    $ajax_verdict = 1;
    ( $returned, $error ) = $stop->();
    ok( !$error && $returned && $returned == $MASTER,
        'issue 619 control: a clean stop still returns its stopped pid' );
}

{
    # Silent descendant, listing arm: records stand and no
    # process listing can be had at all - the macOS shape,
    # where procfs is absent, and any failed table. Nothing
    # was judged, so nothing may read finished; the records
    # stay, unsignalled, for a stop that can judge them.
    my ( @records, @signals );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return @records };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_identity_rows = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        push @signals, [@_];
        return 0;
    };
    @records = ( { pid => $CHILD, pgid => $CHILD, startticks => '222',
        starttime => '2000', file => File::Spec->catfile( $home, 'ajax.json' ) } );
    my @warnings;
    my $verdict;
    my $error = eval {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $verdict = $manager->_terminate_recorded_ajax_trees;
        1;
    } ? '' : $@;
    ok( $error || !$verdict,
        'issue 619 unlisted trees: records no listing could judge are never finished' )
      or diag "verdict=" . ( $verdict // 'undef' ) . " warnings=@warnings";
    ok( !@signals,
        'issue 619 unlisted control: nothing unjudged was signalled either' );
    @records = ();
    ok( $manager->_terminate_recorded_ajax_trees,
        'issue 619 unlisted control: no records at all is still a clean cash-out' );
}

{
    # Master-dead: the recorded master is gone and a worker
    # no record names still holds the recorded port, with no
    # marker or listing to prove it - the Mac and Windows
    # Starman shape. It may never be killed unproven, but
    # the limit must be loud at the start guard, before the
    # start cleans the record away and the worker becomes
    # unreclaimable and unnamed for good.
    my ( $state, @listeners, @signals );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_identity_rows = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_identity_token = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running =
      sub { return $_[1] == $CHILD ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return @listeners };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        push @signals, [@_];
        return 0;
    };
    $state = { pid => $MASTER, kind => 'serve', port => 7911,
        startticks => '111', status => 'running' };
    @listeners = ($CHILD);
    my @warnings;
    my $error = eval {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $manager->_refuse_start_over_standing_record;
        1;
    } ? '' : $@;
    ok( ( $error =~ /\b$CHILD\b/ ) || ( grep { /\b$CHILD\b/ } @warnings ),
        'issue 619 master-dead: an unprovable worker on the recorded port is named loud at start, never silently cleaned over' )
      or diag "error=$error warnings=@warnings";
    ok( !@signals,
        'issue 619 master-dead control: the unproven worker was named, never signalled' );
    @listeners = ();
    $error = eval { $manager->_refuse_start_over_standing_record; 1 } ? '' : $@;
    ok( !$error,
        'issue 619 master-dead control: a dead master with a free port still starts clean' );
}

done_testing();

__END__

=head1 NAME

1207-family-completeness.t - issue 619 family completeness pins

=head1 PURPOSE

Judge availability after issue 479 settled identity safety: a stop never
reports finished while a proven member stands, a late-born proven child
is reached or named, and a master-dead worker that cannot be proven is
named loud instead of silently cleaned over.

=head1 WHY IT EXISTS

Hostile reads seven and eight of issue 479 found the late-born child
invisible to stop, the silent or refused descendant forgotten as
finished, and master-dead Mac and Windows workers unreclaimable. Ryan
ruled safety only gates 479 and availability is this follow-up, with the
proven-identity ruling in full: unrecorded, tokenless or ambiguous
processes are named, never killed, and no sweep may re-widen.

=head1 WHEN TO USE

Use this file when changing stop census, recorded-tree cash-out, verdict
propagation or the start guard over a standing record.

=head1 HOW TO USE

Run it against the checkout, in the same environment as the suite:

  prove -blv t/1207-family-completeness.t

Cells are staged by the t/09 seams with fake pids, so nothing real is
signalled. Real Mac and Windows legs are owed and named; a skip is not
a pass.

=head1 WHAT USES IT

Developers during TDD, the full C<prove -lr t> suite, the hostile read
and the release verification loop.

=head1 EXAMPLES

Example 1:

  prove -blv t/1207-family-completeness.t

Run the family completeness pins alone.

Example 2:

  prove -blr t

Put the focused fix back through the full suite before calling it done.

=cut
