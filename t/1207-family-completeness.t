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
# the tree cells judge the procfs road: where it is absent
# (macOS, Windows) the tree cells skip BY NAME in the run,
# never a green fiction, and the real Mac road is owed.
# Windows is Standalone, not Starman, but a blanket skip
# there also stopped every seam cell Windows Perl can
# drive (Ryan ruling 19 Dec, proof 1326): the Windows leg
# now runs the master-dead roads including the Windows
# start, the Windows ajax cash-out (listed tokenless and
# proven-refused included), the Windows stop_web verdict
# caller, the serve-side web-end sequence and the
# no-procfs staging abort, and skips only the POSIX roads
# by name - the procfs tree, and the POSIX ajax cash-out,
# whose getpgrp Windows Perl does not implement. The one
# seat no seam drove, a refused descendant in a live
# Standalone stop, is issue 695 below: family proof
# captured before the serve KILL, refusal at the seam
# in the leaf die shape, the plain descendant live.
# Bounds named: the escape cash-out is bounded and must
# exit (TERM sweep only, KILL deferred to next cash-out),
# and a child born after the final census is outside any
# stop's reach - the cells judge censuses that can see it.
# Ryan ruling 19 Dec: master-dead is a loud limit, no
# worker records smuggled in; start refuses same-port.

use File::Temp qw(tempdir);
use File::Spec;
use Test::More;

use lib 'lib';

use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;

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

SKIP: {
    skip 'issue 619 OWED without procfs (macOS, Windows): POSIX tree cells need procfs rows and env markers this platform cannot read - skipped, not passed', 19 if $^O ne 'linux';
    # The stop_web POSIX road over the t/09 seams. The tree
    # and the live set are read live, so a cell can birth a
    # child inside the TERM burst exactly as a master
    # respawning a worker during its own teardown does.
    my ( $state, $tree, %live, @signals, @delivered, @warnings, $on_signal,
        $ajax_verdict, $cleanups, $refuse_child, $listing_lost );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { 7911 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_host = sub { '127.0.0.1' };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
        return map { +{ pid => $_->{pid}, uid => $< + 0,
            args => $_->{pid} == $MASTER ? 'd2 web: 127.0.0.1:7911' : 'perl worker' } }
          grep { !%live || $live{ $_->{pid} } } @{ $tree || [] };
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $listing_lost ? undef : [ grep { !%live || $live{ $_->{pid} } } @{ $tree || [] } ] };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = _marker_reader();
    local *Developer::Dashboard::RuntimeManager::_read_process_title = sub { $_[1] == $MASTER ? 'd2 web: 127.0.0.1:7911' : 'perl worker' };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { return $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees =
      sub { return $ajax_verdict };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { $cleanups++; 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        # Delivery judged when the signal lands, group-aware
        # (Marta attack): a negative pid reaches every live
        # member of that group in the table as it stands,
        # before the cell's own staging reacts - so a child
        # forked inside a TERM is not hit by that TERM, and a
        # tokenless or foreign member of the master's group
        # IS hit by a group signal, however exact the record
        # of targets looks.
        for my $target (@pids) {
            if ( $target < 0 ) {
                push @delivered, [ $signal, $_->{pid} ]
                  for grep { $_->{pgid} == -$target && $live{ $_->{pid} } }
                  @{ $tree || [] };
            }
            else { push @delivered, [ $signal, $target ] }
        }
        $on_signal->( $signal, @pids ) if $on_signal;
        return scalar grep { !( $refuse_child && $_ == $CHILD ) } @pids;
    };
    $state = { pid => $MASTER, host => '127.0.0.1', port => 7911, status => 'running' };
    my $master_row = { pid => $MASTER, ppid => 1, pgid => $MASTER, state => 'S', ticks => 111, started => 1000 };
    my $child_row  = { pid => $CHILD, ppid => $MASTER, pgid => $MASTER, state => 'S', ticks => 222, started => 2000 };
    my @controls = (
        { pid => $NEIGHBOUR, ppid => 1, pgid => $NEIGHBOUR, state => 'S', ticks => 333, started => 2000 },
        { pid => $BYSTANDER, ppid => 1, pgid => $BYSTANDER, state => 'S', ticks => 444, started => 2000 },
    );
    my $stop = sub {
        @signals   = ();
        @delivered = ();
        @warnings  = ();
        $cleanups = 0;
        my $returned;
        my $error = eval {
            local $SIG{__WARN__} = sub { push @warnings, $_[0] };
            $returned = $manager->stop_web;
            1;
        } ? '' : $@;
        return ( $returned, $error );
    };
    # Group-aware everywhere (Marta attack): judged on
    # delivery, never on exact targets alone - a group
    # signal to the master's group signals its tokenless
    # and foreign members too, and no control may green it.
    my $signalled = sub {
        my ( $pid, $signal ) = @_;
        return grep { $_->[1] == $pid && ( !defined $signal || $_->[0] eq $signal ) }
          @delivered;
    };
    my $named = sub {
        my ($pid) = @_;
        return grep { /\b$pid\b/ } @warnings;
    };
    # A signal to a group reaches the members the table
    # puts in it - the pid's own pgid as staged, never an
    # assumed master group for a pid no row names.
    my $hits = sub {
        my ( $pid, @pids ) = @_;
        my ($row) = grep { $_->{pid} == $pid } @{ $tree || [] };
        my $pgid = $row ? $row->{pgid} : $pid;
        return grep { $_ == $pid || $_ == -$pgid } @pids;
    };
    # The only honest endings, as a conjunction (Ruth 1):
    # reached and dead, or named AND not finished AND the
    # record retained. Named-but-finished, an unrelated
    # crash, and signalled-once all fail this.
    my $honest = sub {
        my ( $pid, $returned, $error ) = @_;
        return 1 if !$live{$pid};
        my $not_finished = ( defined $returned && !$returned ) || $error =~ /\b$pid\b/;
        return ( $named->($pid) || $error =~ /\b$pid\b/ ) && $not_finished && !$cleanups;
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

    $tree = [ { %$child_row, ppid => 1 }, @controls ];
    ok( $manager->_identity_gate( [$CHILD], kind => 'serve' )->{$CHILD},
        'issue 619 premise: the orphaned child is still proven by its own marker' );

    # Late-born: no child at entry; the master forks it
    # inside the TERM burst and dies only at the KILL, so a
    # re-census at either step can see it under a proven root.
    my $stage = sub {
        my (%opt) = @_;
        $tree = $opt{child} ? [ $master_row, $child_row, @controls ] : [ $master_row, @controls ];
        %live = ( $MASTER => 1, $NEIGHBOUR => 1, $BYSTANDER => 1, $opt{child} ? ( $CHILD => 1 ) : () );
        $ajax_verdict = $opt{ajax} // 1;
        $refuse_child = $opt{refuse} ? 1 : 0;
    };
    $stage->();
    # Signal semantics judged at delivery (Ruth re-check):
    # only pids live when the signal lands can receive it,
    # a group signal reaching live members only. The child
    # is forked AFTER the TERM is applied, so that TERM -
    # exact or group - can never be the one that kills it;
    # reaching it needs a later census and a later signal.
    # The was-live premise is inside the cell, so a road
    # that never births it cannot green unjudged.
    my ( $born, $child_was_live ) = ( 0, 0 );
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        my $child_hit  = $live{$CHILD}  && $hits->( $CHILD,  @pids );
        my $master_hit = $live{$MASTER} && $hits->( $MASTER, @pids );
        delete $live{$CHILD}  if $child_hit;
        delete $live{$MASTER} if $signal eq 'KILL' && $master_hit;
        if ( $signal eq 'TERM' && $master_hit && !$born ) {
            $born = 1; $child_was_live = 1;
            $tree = [ $master_row, $child_row, @controls ]; $live{$CHILD} = 1;
        }
    };
    my ( $returned, $error ) = $stop->();
    ok( $child_was_live && $honest->( $CHILD, $returned, $error ),
        'issue 619 late-born: proven child born during TERM is dead, or named and not finished and record retained' )
      or diag "returned=" . ( $returned // 'undef' ) . " cleanups=$cleanups live_child=" . ( $live{$CHILD} // 0 ) . " warnings=@warnings error=$error";
    ok( !$signalled->($NEIGHBOUR) && !$signalled->($BYSTANDER),
        'issue 619 late-born controls: neighbour and unrecorded bystander take no signal' );

    # The hard normal shape (Ruth 6): master dies on TERM,
    # the late child reparents to 1. Descent is gone; its
    # own marker still proves it in any later census, and
    # ps rows are live, so a ps re-census fix is not false-red.
    $stage->();
    my $orphan = { %$child_row, ppid => 1 };
    # Same delivery semantics, $hits not exact pids: a
    # group TERM births the child too (after delivery, so
    # it does not receive it), and a later group signal
    # honestly reaches it - its pgid is still the master's.
    ( $born, $child_was_live ) = ( 0, 0 );
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        my $child_hit  = $live{$CHILD}  && $hits->( $CHILD,  @pids );
        my $master_hit = $live{$MASTER} && $hits->( $MASTER, @pids );
        delete $live{$CHILD} if $child_hit;
        if ( $signal eq 'TERM' && $master_hit && !$born ) {
            $born = 1; $child_was_live = 1;
            $tree = [ $orphan, @controls ]; $live{$CHILD} = 1; delete $live{$MASTER};
        }
        elsif ($master_hit) { delete $live{$MASTER} }
    };
    ( $returned, $error ) = $stop->();
    ok( $child_was_live && $honest->( $CHILD, $returned, $error ),
        'issue 619 reparented: late child orphaned to 1 by a TERM death is dead, or named and not finished and retained' )
      or diag "returned=" . ( $returned // 'undef' ) . " cleanups=$cleanups warnings=@warnings";
    ok( !$signalled->($NEIGHBOUR) && !$signalled->($BYSTANDER),
        'issue 619 reparented controls: neighbour and bystander take no signal' );

    # Standing and TERM-ignoring (Ruth 2): signalled once is
    # not reached. Only KILL fells it; a stop that TERMs and
    # forgets leaves it live and must not read finished.
    $stage->( child => 1 );
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{$MASTER} if $hits->( $MASTER, @pids );
        delete $live{$CHILD}  if $signal eq 'KILL' && $hits->( $CHILD, @pids );
    };
    ( $returned, $error ) = $stop->();
    ok( $honest->( $CHILD, $returned, $error ),
        'issue 619 standing member: TERM-ignoring proven descendant is KILLed dead, or named and not finished and retained' );
    ok( !$signalled->($NEIGHBOUR) && !$signalled->($BYSTANDER),
        'issue 619 standing controls: neighbour and bystander still take no signal' );

    # Refused descendant (EPERM: the leaf reports no pid
    # signalled, the child never dies). Named, not finished,
    # record retained is the only honest ending left.
    $stage->( child => 1, refuse => 1 );
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{$MASTER} if $hits->( $MASTER, @pids );
    };
    ( $returned, $error ) = $stop->();
    ok( $live{$CHILD} && $honest->( $CHILD, $returned, $error ),
        'issue 619 refused: a descendant no signal could reach is named, not finished, record retained' )
      or diag "returned=" . ( $returned // 'undef' ) . " cleanups=$cleanups warnings=@warnings";

    # Silent descendant, verdict arm: recorded-tree cash-out
    # reports standing (0), serve dies clean. False must
    # propagate AND the record stay.
    $stage->( ajax => 0 );
    $on_signal = sub { my ( $signal, @pids ) = @_; delete $live{$MASTER} if $hits->( $MASTER, @pids ) };
    ( $returned, $error ) = $stop->();
    ok( ( ( defined $returned && !$returned ) || $error =~ /ajax|standing|record/i ) && !$cleanups,
        'issue 619 silent descendant: a recorded tree left standing is never a finished stop and keeps its record' )
      or diag "returned=" . ( $returned // 'undef' ) . " cleanups=$cleanups";

    # Hostile read: an unproven family candidate. A
    # tokenless member of the stopped master's group (env
    # cleared, exec'd helper) is censused, the gate refuses
    # it, and the escalation ladder's own contract says
    # unproven pids are named by the caller. Silent and
    # finished, record cleaned away, is neither: descent
    # and group are discovery, and what discovery found
    # standing must be named and retained, never signalled.
    my $TOKENLESS = 613_904;
    $stage->();
    $tree = [ $master_row,
        { pid => $TOKENLESS, ppid => $MASTER, pgid => $MASTER,
          state => 'S', ticks => 555, started => 3000 }, @controls ];
    $live{$TOKENLESS} = 1;
    $on_signal = sub { my ( $signal, @pids ) = @_; delete $live{$MASTER} if $hits->( $MASTER, @pids ) };
    ( $returned, $error ) = $stop->();
    ok( $live{$TOKENLESS} && $honest->( $TOKENLESS, $returned, $error ),
        'issue 619 hostile: a tokenless family member left standing is named, not finished, record retained' )
      or diag "returned=" . ( $returned // 'undef' ) . " cleanups=$cleanups warnings=@warnings error=$error";
    ok( !$signalled->($TOKENLESS),
        'issue 619 hostile control: the tokenless member was never signalled on group membership' );

    # Hostile control: token change between TERM and KILL.
    # The proven child dies and its pid is reissued inside
    # the grace; the KILL must not land on the stranger.
    $stage->( child => 1 );
    my $reissued = { %$child_row };
    $tree = [ $master_row, $reissued, @controls ];
    # Staged however the TERM is addressed (Marta attack):
    # exact pid or the master's group, the child dies and
    # its pid is reissued to a stranger - same pid, new
    # ticks, still live. A group TERM that never changed
    # the ticks left the old cell judging no reissue at all.
    my $reissue_staged = 0;
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{$MASTER} if $hits->( $MASTER, @pids ) && $signal eq 'TERM';
        if ( $signal eq 'TERM' && $hits->( $CHILD, @pids ) && !$reissue_staged ) {
            $reissue_staged = 1;
            $reissued->{ticks} = 999;
        }
    };
    ( $returned, $error ) = $stop->();
    ok( $reissue_staged && $reissued->{ticks} == 999 && $live{$CHILD},
        'issue 619 hostile premise: the TERM reached the child and its pid stands reissued, new ticks, live' )
      or diag "staged=$reissue_staged ticks=$reissued->{ticks} signals="
      . join( ',', map { join ':', @$_ } @signals );
    ok( !$signalled->( $CHILD, 'KILL' ),
        'issue 619 hostile control: a pid reissued inside the grace takes no KILL meant for the dead child, exact or group' )
      or diag "delivered=" . join( ',', map { join ':', @$_ } @delivered );

    # Hostile read two: positively foreign is not
    # unprovable. A neighbour runtime's own marked process
    # standing in the stopped master's chain and group (a
    # second runtime launched from a worker) is refused by
    # the gate on positive evidence, not on missing
    # evidence. Counting every gate refusal unprovable
    # leaves this stop unfinished and its record retained
    # for as long as the neighbour lives - the availability
    # loss 619 exists to end, inverted. The same judgement
    # binds the titled drop beside it.
    $stage->();
    $tree = [ $master_row,
        { pid => $NEIGHBOUR, ppid => $MASTER, pgid => $MASTER,
          state => 'S', ticks => 333, started => 2000 },
        $controls[1] ];
    $on_signal = sub { my ( $signal, @pids ) = @_; delete $live{$MASTER} if $hits->( $MASTER, @pids ) };
    ( $returned, $error ) = $stop->();
    ok( !$error && $returned && $returned == $MASTER && $cleanups,
        'issue 619 hostile two: a positively foreign family member blocks no clean stop' )
      or diag "returned=" . ( $returned // 'undef' ) . " cleanups=$cleanups warnings=@warnings error=$error";
    ok( $live{$NEIGHBOUR} && !$signalled->($NEIGHBOUR),
        'issue 619 hostile two control: the foreign member was never signalled either' );

    # Hostile read two: a family listing lost after one that
    # worked is not the macOS limit. Round one censuses and
    # ends the proven child; a worker born inside that
    # TERM stands, and the listing then cannot be read.
    # The ajax twins return standing for exactly this
    # shape; the family road warns incomplete and then
    # finishes clean and cleans the record away, which is
    # named-but-finished again. No listing from the first
    # census (macOS) keeps its loud limit; a listing lost
    # mid-census has judged nothing whole.
    $stage->( child => 1 );
    my $late = 613_906;
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{$MASTER} if $hits->( $MASTER, @pids );
        if ( $signal eq 'TERM' && $hits->( $CHILD, @pids ) ) {
            delete $live{$CHILD};
            $tree = [ { pid => $late, ppid => $CHILD, pgid => $MASTER,
                state => 'S', ticks => 666, started => 4000 }, @controls ];
            $live{$late} = 1;
            $listing_lost = 1;
        }
    };
    ( $returned, $error ) = $stop->();
    $listing_lost = 0;
    ok( $live{$late}
          && ( ( defined $returned && !$returned ) || $error =~ /listing|incomplete|family/i )
          && !$cleanups,
        'issue 619 hostile two: family listing lost mid-census is not finished, record retained' )
      or diag "returned=" . ( $returned // 'undef' ) . " cleanups=$cleanups live_late=" . ( $live{$late} // 0 ) . " warnings=@warnings error=$error";

    # Control: everything proven dies, trees cash out clean,
    # stop returns its pid and cleanup does run.
    $stage->();
    $on_signal = sub { my ( $signal, @pids ) = @_; delete $live{$MASTER} if $hits->( $MASTER, @pids ) };
    ( $returned, $error ) = $stop->();
    ok( !$error && $returned && $returned == $MASTER && $cleanups,
        'issue 619 control: a clean stop still returns its stopped pid and cleans up' );
}

SKIP: {
    skip 'issue 619 POSIX ajax cash-out owed on Windows: the POSIX road calls getpgrp, which Windows Perl does not implement; the Windows cash-out cells below run native - skipped, not passed', 4 if $^O eq 'MSWin32';
    # Unlisted trees, live premise staged (Ruth 3): records
    # for a LIVE pid, no listing at all - the macOS shape.
    # Nothing judged may read finished, the record file
    # stays; but a DEAD record is clean, or every Mac stop
    # with a stale record is unfinished for ever. Limit
    # named: a live unlisted pid may be a reused stranger,
    # so the record reads unfinished until that pid dies -
    # named and retained, never signalled on suspicion.
    my ( @records, @signals, %running );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return @records };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_identity_rows = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { $running{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub { push @signals, [@_]; return 0 };
    my $file = File::Spec->catfile( $home, 'ajax.json' );
    open my $fh, '>', $file or die $!; print {$fh} "{}\n"; close $fh;
    @records = ( { pid => $CHILD, pgid => $CHILD, startticks => '222',
        starttime => '2000', file => $file } );
    %running = ( $CHILD => 1 );
    my @warnings;
    my $verdict;
    my $error = eval {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $verdict = $manager->_terminate_recorded_ajax_trees; 1;
    } ? '' : $@;
    # A false verdict, or a death naming the pid or its
    # record - an unrelated crash greens nothing (Ruth 2).
    ok( ( ( defined $verdict && !$verdict ) || $error =~ /\b$CHILD\b|ajax\.json/ ) && -e $file,
        'issue 619 unlisted trees: a live record no listing could judge is never finished and its file is retained' )
      or diag "verdict=" . ( $verdict // 'undef' ) . " warnings=@warnings";
    ok( !@signals, 'issue 619 unlisted control: nothing unjudged was signalled either' );
    %running = ();
    ok( $manager->_terminate_recorded_ajax_trees,
        'issue 619 unlisted control: a dead stale record is clean, never unfinished for ever' );
    @records = ();
    ok( $manager->_terminate_recorded_ajax_trees,
        'issue 619 unlisted control: no records at all is still a clean cash-out' );
}

{
    # Master-dead, Ryan ruling: loud limit, refuse same-port.
    # Judged at the real start road, cleanup counted, spawn
    # a sentinel: warn-and-destroy cannot pass, because the
    # cleanup on the next line is exactly what is counted.
    my ( $state, @listeners, @signals, $cleanups, $listed );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return $listed };
    local *Developer::Dashboard::RuntimeManager::_identity_rows = sub { return $listed };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_identity_token = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running =
      sub { return $_[1] == $CHILD ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
      sub { return $_[1] == 7911 ? @listeners : () };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { $cleanups++; 1 };
    local *Developer::Dashboard::RuntimeManager::_background_web_command = sub { die "REACHED_SPAWN\n" };
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command = sub { die "REACHED_SPAWN\n" };
    local *Developer::Dashboard::RuntimeManager::_close_inherited_fds = sub { die "REACHED_SPAWN\n" };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub { push @signals, [@_]; return 0 };
    $state = { pid => $MASTER, kind => 'serve', port => 7911,
        startticks => '111', status => 'running' };
    @listeners = ($CHILD);
    my $start = sub {
        my ($port) = @_; $cleanups = 0;
        return eval { $manager->_start_web_background( host => '127.0.0.1', port => $port, workers => 1 ); 1 } ? '' : $@;
    };
    my $error = $start->(7911);
    ok( $error =~ /\b$CHILD\b/ && $error =~ /7911/ && !$cleanups,
        'issue 619 master-dead: same-port start refuses naming pid and port, record never cleaned away' )
      or diag "error=$error cleanups=$cleanups";
    ok( !@signals,
        'issue 619 master-dead control: the unproven holder was named, never signalled' );
    $error = $start->(7912);
    ok( $error =~ /REACHED_SPAWN/,
        'issue 619 master-dead control: a different port is not blocked by the old recorded port' )
      or diag "error=$error";
    # Foreign control: no record at all, a stranger listener
    # exists - this runtime retains and refuses nothing.
    $state = {};
    $error = $start->(7911);
    ok( $error =~ /REACHED_SPAWN/,
        'issue 619 master-dead control: no record, no refusal over a stranger' );
    $state = { pid => $MASTER, kind => 'serve', port => 7911, startticks => '111', status => 'running' };
    @listeners = ();
    $error = $start->(7911);
    ok( $error =~ /REACHED_SPAWN/,
        'issue 619 master-dead control: a dead master with a free port still starts clean' );
    # Hostile read: listed is not judged. On Windows the
    # CIM listing always names the holder and no marker can
    # be read there; on Linux an env-cleared or unreadable
    # worker is listed the same way. The gate refuses it,
    # which says unprovable, not stranger - a stranger and
    # this runtime's orphan are indistinguishable here, the
    # same port cannot be bound either way, and cleaning
    # the record away first is the exact loss Ryan's ruling
    # refuses. Background, foreground and Windows roads.
    $listed = [ { pid => $CHILD, ppid => 1, pgid => $CHILD,
        state => 'S', ticks => 222, started => 2000 } ];
    @listeners = ($CHILD);
    $error = $start->(7911);
    ok( $error =~ /\b$CHILD\b/ && $error =~ /7911/ && !$cleanups,
        'issue 619 hostile: a listed but unprovable holder refuses the same-port start, record retained' )
      or diag "error=$error cleanups=$cleanups";
    $cleanups = 0;
    $error = eval { $manager->start_web( foreground => 1, host => '127.0.0.1', port => 7911, workers => 1 ); 1 } ? '' : $@;
    ok( $error =~ /\b$CHILD\b/ && !$cleanups,
        'issue 619 hostile: the foreground road refuses over the same listed holder' )
      or diag "error=$error cleanups=$cleanups";
    $cleanups = 0;
    $error = eval { $manager->_start_web_windows_background( host => '127.0.0.1', port => 7911, workers => 1 ); 1 } ? '' : $@;
    ok( $error =~ /\b$CHILD\b/ && !$cleanups,
        'issue 619 hostile: the Windows road refuses over the same listed holder' )
      or diag "error=$error cleanups=$cleanups";
    $error = $start->(7912);
    ok( $error =~ /REACHED_SPAWN/,
        'issue 619 hostile control: a listed holder on the old port still blocks no different port' );
    ok( !@signals,
        'issue 619 hostile control: the listed unprovable holder was never signalled' );
}

{
    # Hostile read, Windows cash-out by seam (runs on the
    # real Windows leg too; CIM rows staged, nothing real
    # signalled): a live recorded ajax pid no token
    # proves is warned, then dropped from the verdict, so
    # the cash-out reads clean and the stop finishes over
    # it. Named-but-finished is the shape 619 exists to end.
    my ( @records, @signals, %running, $win_rows );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows = sub { return $win_rows };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return @records };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { $running{ $_[1] } ? 1 : 0 };
    my $on_win_signal;
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( undef, $signal, @pids ) = @_;
        push @signals, [ $signal, @pids ];
        $on_win_signal->( $signal, @pids ) if $on_win_signal;
        return 0;
    };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    my $file = File::Spec->catfile( $home, 'ajax-windows.json' );
    open my $fh, '>', $file or die $!; print {$fh} "{}\n"; close $fh;
    @records = ( { pid => $CHILD, pgid => $CHILD, file => $file } );
    %running = ( $CHILD => 1 );
    my @warnings;
    my $verdict;
    my $error = eval {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $verdict = $manager->_terminate_recorded_ajax_trees; 1;
    } ? '' : $@;
    ok( ( ( defined $verdict && !$verdict ) || $error =~ /\b$CHILD\b/ )
          && -e $file && !@signals,
        'issue 619 hostile: a live unproven Windows ajax record is standing, retained and unsignalled, never clean' )
      or diag "verdict=" . ( $verdict // 'undef' ) . " warnings=@warnings";
    # Hostile 7295: listed is not judged on this road
    # either. The cell above stages no listing at all; a
    # CIM row naming the tokenless holder is the ordinary
    # Windows shape, and a regression dropping listed
    # unproven records would green the unlisted cell.
    $win_rows = [ { pid => $CHILD, ppid => 1, state => 'S', started => 2000 } ];
    @signals = (); @warnings = ();
    $verdict = eval {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $manager->_terminate_recorded_ajax_trees;
    };
    ok( defined $verdict && !$verdict && -e $file && !@signals
          && grep( { /\b$CHILD\b/ } @warnings ),
        'issue 619 hostile 7295: a CIM-listed tokenless Windows ajax record is standing, named, retained, unsignalled' )
      or diag "verdict=" . ( $verdict // 'undef' ) . " warnings=@warnings";
    # Hostile 7295: a proven record refusing TERM and KILL.
    # Token exact against the CIM row, both signals recorded
    # at the leaf and the holder never dies: standing and
    # retained is the only honest ending, and the native
    # descendant skip below does not cover this seam.
    @records = ( { pid => $CHILD, pgid => $CHILD, file => $file,
        startticks => '2000', starttime => '2000' } );
    @signals = (); @warnings = ();
    $verdict = eval {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $manager->_terminate_recorded_ajax_trees;
    };
    ok( defined $verdict && !$verdict && -e $file && $running{$CHILD}
          && grep( { $_->[0] eq 'TERM' && grep { $_ == $CHILD } @{$_}[ 1 .. $#{$_} ] } @signals )
          && grep( { $_->[0] eq 'KILL' && grep { $_ == $CHILD } @{$_}[ 1 .. $#{$_} ] } @signals )
          && !grep( { grep { $_ != $CHILD } @{$_}[ 1 .. $#{$_} ] } @signals ),
        'issue 619 hostile 7295: a proven Windows ajax record refusing TERM and KILL is standing and retained, exact pid only' )
      or diag "verdict=" . ( $verdict // 'undef' ) . " signals=" . join( ',', map { join ':', @$_ } @signals ) . " warnings=@warnings";
    # Control: the same proven record dying on TERM is
    # clean and consumed, so the cell above judges refusal,
    # not a cash-out that can never finish.
    $on_win_signal = sub { my ( $signal, @pids ) = @_; delete $running{$CHILD} if grep { $_ == $CHILD } @pids };
    $verdict = $manager->_terminate_recorded_ajax_trees;
    $on_win_signal = undef;
    ok( $verdict && !-e $file,
        'issue 619 hostile 7295 control: a proven Windows ajax record dying on TERM is clean and consumed' );
    open $fh, '>', $file or die $!; print {$fh} "{}\n"; close $fh;
    @records = ( { pid => $CHILD, pgid => $CHILD, file => $file } );
    %running = ();
    ok( $manager->_terminate_recorded_ajax_trees,
        'issue 619 hostile control: a dead Windows record is still clean' );
    # Hostile read two: positively recycled is not
    # unproven. The record carries its token, the CIM row
    # for the live holder carries a different one, so the
    # worker is gone on positive evidence - POSIX reads
    # this shape recycled and consumes the record. Windows
    # pids are reissued fast, and counting the stranger
    # standing leaves every stop unfinished and the record
    # retained until that stranger dies. Tokenless above
    # stays standing; only a positive mismatch releases.
    open $fh, '>', $file or die $!; print {$fh} "{}\n"; close $fh;
    @records = ( { pid => $CHILD, pgid => $CHILD, file => $file,
        startticks => '222', starttime => '2000' } );
    %running = ( $CHILD => 1 );
    $win_rows = [ { pid => $CHILD, ppid => 1, state => 'S', started => 9999 } ];
    @signals = ();
    $verdict = $manager->_terminate_recorded_ajax_trees;
    ok( $verdict && !-e $file && !@signals,
        'issue 619 hostile two: a positively recycled Windows ajax pid is clean, consumed, unsignalled' )
      or diag "verdict=" . ( $verdict // 'undef' ) . " file=" . ( -e $file ? 1 : 0 );
}

SKIP: {
    skip 'issue 619 POSIX ajax listing-lost owed on Windows: the POSIX road calls getpgrp, which Windows Perl does not implement; the Windows listing-lost verdict is in the Windows cash-out road - skipped, not passed', 2 if $^O eq 'MSWin32';
    # Hostile read: a listing that fails mid-escalation.
    # The worker is dead, its retained descendant stands,
    # and the table then cannot be read - in the wait, or
    # at the re-read after it. Judging the worker pid alone,
    # or returning clean on the failed re-read, finishes a
    # stop over a descendant the census had already found.
    # The admit-failed and after-grace re-reads are the same
    # twins and must take the same verdict.
    my ( @records, %running, $calls, $vanish_at );
    my $DESCENDANT = 613_905;
    my $rows = [ { pid => $DESCENDANT, ppid => 1, pgid => $CHILD,
        state => 'S', ticks => 555, started => 3000 } ];
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return @records };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
      sub { return ++$calls >= $vanish_at ? undef : $rows };
    local *Developer::Dashboard::RuntimeManager::_identity_rows = sub { return $rows };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { $running{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_write_ajax_spawn_record = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_gated_kill = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_admit_ajax_records_published_since = sub { return ( [], undef, 0 ) };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { 5 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    my $file = File::Spec->catfile( $home, 'ajax-vanish.json' );
    my $stage_vanish = sub {
        my ($at) = @_;
        open my $fh, '>', $file or die $!; print {$fh} "{}\n"; close $fh;
        @records = ( { pid => $CHILD, pgid => $CHILD, startticks => '222',
            starttime => '2000', file => $file,
            stored_pairs => [ [ $DESCENDANT, '3000', 555 ] ] } );
        $calls = 0; $vanish_at = $at;
        return $manager->_terminate_recorded_ajax_trees;
    };
    %running = ( $DESCENDANT => 1 );
    my $verdict = $stage_vanish->(2);
    ok( defined $verdict && !$verdict && -e $file,
        'issue 619 hostile: listing lost in the wait over a standing descendant is not finished' )
      or diag "verdict=" . ( $verdict // 'undef' );
    $verdict = $stage_vanish->(3);
    ok( defined $verdict && !$verdict && -e $file,
        'issue 619 hostile: listing lost at the re-read after the wait is not finished either' )
      or diag "verdict=" . ( $verdict // 'undef' );
    # No dead control here on purpose: returning standing
    # whenever the listing is lost over a last-known member
    # is an honest fix too, and the next cash-out that can
    # list judges it whole.
}

{
    # Hostile 7295: the Windows stop_web caller, not only
    # its callee. The cash-out cells judge the verdict
    # _terminate_recorded_ajax_trees returns; nothing judged
    # the Windows branch believing it - the discarded
    # verdict seat itself, on any leg. Staged by seam on
    # every leg: recorded serve dead at entry, no listeners,
    # sweeps and family empty, so the ajax verdict is the
    # only thing standing between this stop and clean.
    # The cash-out is counted, so a branch that never asks
    # cannot green, and the clean control proves the same
    # stop finishes when the trees do.
    my ( $ajax_verdict, $cashouts, $cleanups );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::web_state =
      sub { return { pid => $MASTER, host => '127.0.0.1', port => 7911, status => 'running' } };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_recorded_web_pid_trusted = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { 7911 };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub { return {} };
    local *Developer::Dashboard::RuntimeManager::_identity_unchanged = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_wait_for_windows_web_shutdown = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_complete_serve_family = sub { return ( [], [], 0 ) };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_positively_foreign_pid = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees =
      sub { $cashouts++; return $ajax_verdict };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { $cleanups++; 1 };
    my $win_stop = sub {
        ( $cashouts, $cleanups ) = ( 0, 0 );
        my @warnings;
        my $returned = eval {
            local $SIG{__WARN__} = sub { push @warnings, $_[0] };
            $manager->stop_web;
        };
        return ( $returned, $@, \@warnings );
    };
    $ajax_verdict = 0;
    my ( $returned, $error, $warnings ) = $win_stop->();
    ok( $cashouts == 1 && defined $returned && !$returned && !$cleanups
          && grep( { /ajax trees still standing/ } @{$warnings} ),
        'issue 619 hostile 7295: Windows stop_web over standing ajax trees returns no stopped pid and retains its record' )
      or diag "returned=" . ( $returned // 'undef' ) . " cashouts=$cashouts cleanups=$cleanups error=$error warnings=@{$warnings}";
    $ajax_verdict = 1;
    ( $returned, $error, $warnings ) = $win_stop->();
    ok( $cashouts == 1 && !$error && $returned && $returned == $MASTER && $cleanups,
        'issue 619 hostile 7295 control: the same Windows stop with trees clean returns its pid and cleans up' )
      or diag "returned=" . ( $returned // 'undef' ) . " cashouts=$cashouts cleanups=$cleanups error=$error";

    # Serve-side twin, every leg (hostile 7295: it was
    # buried in the procfs skip, unjudged on Windows): _stop_companion_before_web_end with no
    # companion discards the same verdict today. Standing
    # trees must die loud there too (the close hook already
    # warns a death by name and claims no stop).
    $ajax_verdict = 0;
    my $companion_error = eval { $manager->_stop_companion_before_web_end; 1 } ? '' : $@;
    ok( $companion_error =~ /ajax|standing|record/i,
        'issue 619 serve-side: standing recorded trees are loud in the web-end sequence, never discarded' )
      or diag "error=$companion_error";

    # Companion-present twin (Ruth re-check 3): the branch
    # after a clean companion stop discards the same verdict
    # today. Standing trees must be loud there too, and a
    # clean cash-out there still ends clean.
    $manager->{websocket_server} = 1;
    $ajax_verdict = 0;
    $companion_error = eval { $manager->_stop_companion_before_web_end; 1 } ? '' : $@;
    ok( $companion_error =~ /ajax|standing|record/i,
        'issue 619 serve-side companion present: standing trees after the companion stop are loud, never discarded' )
      or diag "error=$companion_error";
    $ajax_verdict = 1;
    ok( eval { $manager->_stop_companion_before_web_end } && !$@,
        'issue 619 serve-side control: companion present and trees clean still ends clean' );
    delete $manager->{websocket_server};

}

{
    # Hostile read: the staging abort without procfs takes
    # the child alone and says nothing, while workers the
    # child already forked may stand on the ports - the
    # census-bound expiry on Linux warns in exactly this
    # shape. Reach it or name it loud; silence is neither.
    my @terminated;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_gated_terminate =
      sub { push @terminated, $_[2]; return 1 };
    local *Developer::Dashboard::GoRoutine::wait_process = sub { return 0 };
    my @warnings;
    {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $manager->_terminate_spawned_web_child($MASTER);
    }
    ok( grep( { /incomplete|family|worker/i } @warnings ),
        'issue 619 hostile: a no-procfs staging abort names its incomplete family reach' )
      or diag "warnings=@warnings";
    ok( @terminated == 1 && $terminated[0] == $MASTER,
        'issue 619 hostile control: the abort still ends the child itself, nobody else on suspicion' );
}
{
    # Issue 695, Ryan ruling 19 Dec: proof available
    # before the serve KILL may not be thrown away. The
    # Windows census after the serve ends cannot prove a
    # plain descendant (marker procfs-only, no descendant
    # record, parent unlisted), so today a cooperating
    # descendant proven by descent at entry is never ended
    # and every such stop is unfinished for ever. Family
    # proof is captured before the serve KILL (pid plus
    # creation token, own scope), identity rechecked
    # before any signal, cooperating proven descendants
    # ended on the bounded ladder, standing ones named
    # with the record retained, unproven or moved ones
    # never signalled. A KILL the leaf refuses (the DACL
    # shape: taskkill /F denied, _send_signal dies) is
    # caught into the not-finished verdict, serve and
    # descendant alike - a die is not the contract.
    # Ryan shape ruling: caught means the CALLER catches
    # the leaf die (the seam below stubs _send_signal
    # dying, so a leaf returning 0 alone reds it).
    # Elapsed deadline is NOT judged here (sleep is
    # stubbed); that bound is owed to issue 618. What is
    # judged is a bounded signal count.
    # Live DACL limit, named: no DACL staging exists in
    # the suite and none is proven bystander-safe on the
    # Windows leg from here, so refusal is judged at this
    # seam in the leaf's exact die shape, and the live
    # cells below judge the plain descendant for real.
    # Seam on every leg: CIM rows staged, no marker (the
    # Windows truth), the record token proves the serve,
    # descent alone proves its family while it stands.
    my $GRANDCHILD = 613_904;
    my ( $state, $rows, %live, @signals, $on_signal, $cleanups,
        $real_leaf );
    my $orig_send = \&Developer::Dashboard::RuntimeManager::_send_signal;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::web_state = sub { return $state };
    local *Developer::Dashboard::RuntimeManager::running_web = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_collector_supervisor_state = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { 7911 };
    local *Developer::Dashboard::RuntimeManager::_ps_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { return () };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows =
      sub { return [ grep { $live{ $_->{pid} } } @{ $rows || [] } ] };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { $live{ $_[1] } ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_windows_web_shutdown = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { $cleanups++; 1 };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
        my ( $self, $signal, @pids ) = @_;
        return $orig_send->( $self, $signal, @pids ) if $real_leaf;
        push @signals, [ $signal, @pids ];
        $on_signal->( $signal, @pids ) if $on_signal;
        return scalar @pids;
    };
    my $stage695 = sub {
        my (%opt) = @_;
        my $serve = $opt{serve} // $MASTER;
        $state = { pid => $serve, host => '127.0.0.1', port => 7911,
            status => 'running', kind => 'serve',
            runtime => $paths->state_root, home => $paths->home,
            startticks => '1000' };
        $rows = [
            { pid => $serve, ppid => 1, state => 'S', started => 1000 },
            $opt{family} ? (
                { pid => $CHILD, ppid => $serve, state => 'S',
                  started => $opt{child_started} // 2000 },
                $opt{grandchild}
                ? { pid => $GRANDCHILD, ppid => $CHILD, state => 'S', started => 3000 }
                : (),
              ) : (),
            { pid => $BYSTANDER, ppid => 1, state => 'S', started => 2000 },
        ];
        %live = map { $_->{pid} => 1 } @$rows;
        @signals = (); ( $cleanups, $real_leaf ) = ( 0, 0 );
        return $serve;
    };
    my $stop695 = sub {
        my @warnings;
        my $returned;
        my $error = eval {
            local $SIG{__WARN__} = sub { push @warnings, $_[0] };
            $returned = $manager->stop_web;
            1;
        } ? '' : $@;
        return ( $returned, $error, \@warnings );
    };
    my $sent695 = sub {
        my ( $pid, $signal ) = @_;
        return grep {
            ( !defined $signal || $_->[0] eq $signal )
              && grep { $_ == $pid } @{$_}[ 1 .. $#{$_} ]
        } @signals;
    };

    $stage695->( family => 1, grandchild => 1 );
    ok( $manager->_proven_own_pid( $MASTER, kind => 'serve' )
          && $manager->_proven_own_pid( $CHILD, kind => 'serve' )
          && $manager->_proven_own_pid( $GRANDCHILD, kind => 'serve' )
          && !$manager->_proven_own_pid( $BYSTANDER, kind => 'serve' ),
        'issue 695 premise: record proves the Windows serve, bound descent its child and grandchild while it stands, bystander nobody' );

    # Cooperating plain family: the serve dies on TERM,
    # the family on whatever exact signal reaches it.
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{$_} for @pids;
    };
    my ( $returned, $error, $warnings ) = $stop695->();
    ok( !$error && $returned && $returned == $MASTER && $cleanups
          && !$live{$CHILD} && !$live{$GRANDCHILD}
          && $sent695->($CHILD) && $sent695->($GRANDCHILD)
          && !$live{$MASTER} && @signals <= 12,
        'issue 695: a cooperating proven Windows family captured before the serve ends is ended with a bounded signal count and the stop finishes clean (elapsed deadline owed to 618)' )
      or diag "returned=" . ( $returned // 'undef' ) . " cleanups=$cleanups error=$error warnings=@$warnings signals="
      . join( ',', map { join ':', @$_ } @signals );
    ok( $live{$BYSTANDER} && !$sent695->($BYSTANDER),
        'issue 695 control: the unrecorded bystander takes no signal' );

    # Refusing descendant, the leaf die shape: TERM
    # reaches it and it stands, KILL is denied and the
    # leaf dies exactly as taskkill /F denied does.
    $stage695->( family => 1 );
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{$MASTER} if grep { $_ == $MASTER } @pids;
        die "Failed to stop Windows process ids $CHILD: Access is denied\n"
          if $signal eq 'KILL' && grep { $_ == $CHILD } @pids;
    };
    ( $returned, $error, $warnings ) = $stop695->();
    ok( !$error && defined $returned && !$returned && !$cleanups
          && $live{$CHILD} && !$live{$MASTER}
          && $sent695->( $CHILD, 'TERM' ) && $sent695->( $CHILD, 'KILL' )
          && grep( { /\b$CHILD\b/ } @$warnings )
          && !$sent695->($BYSTANDER),
        'issue 695: a proven descendant refusing TERM and a denied KILL is caught by the caller, named, retained, not finished, and the serve still ends - never a die, never clean' )
      or diag "returned=" . ( $returned // 'undef' ) . " cleanups=$cleanups error=$error warnings=@$warnings signals="
      . join( ',', map { join ':', @$_ } @signals );

    # Identity moved inside the grace: the TERM went to
    # the captured generation, the holder at the KILL
    # recheck carries another token. No KILL may follow.
    $stage695->( family => 1 );
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{$MASTER} if grep { $_ == $MASTER } @pids;
        if ( $signal eq 'TERM' && grep { $_ == $CHILD } @pids ) {
            $_->{started} = 9999 for grep { $_->{pid} == $CHILD } @$rows;
        }
    };
    ( $returned, $error, $warnings ) = $stop695->();
    ok( $sent695->( $CHILD, 'TERM' ) && !$sent695->( $CHILD, 'KILL' )
          && $live{$CHILD} && !$live{$MASTER} && !$sent695->($BYSTANDER)
          && !$error && defined $returned && !$returned && !$cleanups
          && grep( { /\b$CHILD\b/ } @$warnings ),
        'issue 695 control: a descendant pid reissued inside the grace takes no KILL on the captured proof, is named, and the stop is not finished with the record retained' )
      or diag "returned=" . ( $returned // 'undef' ) . " cleanups=$cleanups error=$error warnings=@$warnings signals=" . join( ',', map { join ':', @$_ } @signals );

    # Not proven before the KILL either: a child older
    # than the serve it names is no bound descent.
    $stage695->( family => 1, child_started => 500 );
    ok( !$manager->_proven_own_pid( $CHILD, kind => 'serve' ),
        'issue 695 premise: a descendant older than its named serve is unproven at entry' );
    $on_signal = sub {
        my ( $signal, @pids ) = @_;
        delete $live{$MASTER} if grep { $_ == $MASTER } @pids;
    };
    ( $returned, $error, $warnings ) = $stop695->();
    ok( !$sent695->($CHILD) && $live{$CHILD}
          && defined $returned && !$returned && !$cleanups
          && grep( { /\b$CHILD\b/ } @$warnings ),
        'issue 695 control: an unproven descendant is named and retained, never signalled on descent alone' )
      or diag "returned=" . ( $returned // 'undef' ) . " error=$error warnings=@$warnings";

    # Q2 whole, real leaf: a proven serve whose taskkill
    # is denied both steps. The serve pid is a real own
    # bounded sleeper (kill 0 in the branch must see it);
    # taskkill is a script file that logs its argv and
    # denies, so _send_signal itself judges the failure.
    my $sleeper = File::Spec->catfile( $home, 'i695-sleeper.pl' );
    open my $sfh, '>', $sleeper or die "sleeper: $!";
    print {$sfh} "sleep 120;\n";
    close $sfh;
    my $tk_log = File::Spec->catfile( $home, 'i695-taskkill.log' );
    my $fake_tk = File::Spec->catfile( $home, 'i695-taskkill.pl' );
    open my $tfh, '>', $fake_tk or die "taskkill: $!";
    print {$tfh} 'open my $f, ">>", $ENV{I695TK} or exit 1;'
      . ' print {$f} join(chr(32), @ARGV) . chr(10); close $f;'
      . ' print STDERR "ERROR: Access is denied.\n"; exit 1;';
    close $tfh;
    local $ENV{I695TK} = $tk_log;
    local *Developer::Dashboard::RuntimeManager::_taskkill_command =
      sub { ( $^X, $fake_tk ) };
    my $serve_pid;
    my $serve_fh;
    if ( $^O eq 'MSWin32' ) {
        $serve_pid = system( 1, $^X, $sleeper );
    }
    else {
        # Pipe open, the suite spawn shape (t/100): no direct
        # Perl fork anywhere (t/246, proof 1379).
        $serve_pid = open $serve_fh, '-|', $^X, $sleeper;
        die "spawn sleeper: $!" if !$serve_pid;
    }
    $stage695->( serve => $serve_pid );
    $real_leaf = 1;
    ( $returned, $error, $warnings ) = $stop695->();
    # A missing log is a red premise cell, never a fatal:
    # this is a bare block, so return would die outside a
    # subroutine. The reader sub yields '' as a value.
    my $read_tk = sub {
        open my $f, '<', $tk_log or return '';
        local $/;
        return <$f> // '';
    };
    my $tk = $read_tk->();
    ok( $tk =~ m{/PID \Q$serve_pid\E\b[^\n]*/F},
        'issue 695 premise: the forced KILL really reached taskkill for the proven serve' )
      or diag "taskkill log=$tk";
    ok( !$error && defined $returned && !$returned && !$cleanups
          && grep( { /\b$serve_pid\b/ } @$warnings ),
        'issue 695 Q2: a proven serve refusing taskkill /F returns not finished, named and retained, never a die' )
      or diag "returned=" . ( $returned // 'undef' ) . " cleanups=$cleanups error=$error warnings=@$warnings";
    my $tk_before = length $tk;
    ( $returned, $error, $warnings ) = $stop695->();
    my $tk_after = $read_tk->();
    my $tk_fresh = length $tk_after > $tk_before ? substr( $tk_after, $tk_before ) : '';
    ok( !$error && defined $returned && !$returned && !$cleanups
          && grep( { /\b$serve_pid\b/ } @$warnings )
          && $tk_fresh =~ m{/PID \Q$serve_pid\E\b[^\n]*/F},
        'issue 695 Q2: a second stop over the refusing serve makes a fresh forced taskkill attempt, names the serve, and repeats the verdict honestly' )
      or diag "returned=" . ( $returned // 'undef' ) . " error=$error warnings=@$warnings fresh_taskkill=$tk_fresh";
    if ( $^O eq 'MSWin32' ) { system( 'taskkill', '/PID', $serve_pid, '/F' ) }
    else { kill 'KILL', $serve_pid; close $serve_fh }
}
if ( $^O eq 'MSWin32' ) {

    # Issue 695, the live Windows seat, real CIM and real
    # taskkill, no seams. Probe of record
    # (records/i695-staging-probe.md): the detached
    # Standalone serve is Start-Process, in no Job Object;
    # Windows TERM is taskkill without /F and KILL is /F,
    # which a same-account process cannot refuse; and the
    # family census runs after the serve is killed, when a
    # plain descendant is unprovable by construction (the
    # marker is procfs-only, no descendant record exists,
    # descent needs the parent in the listing, no anchor is
    # passed). A proven descendant refusing KILL inside
    # this census is therefore unreachable, not skipped:
    # that limit is named here. Ryan ruling 19 Dec: proof
    # available before the serve KILL is captured there,
    # so the live shape judged whole is a plain descendant
    # proven by descent at entry, outliving its serve on
    # its own, ENDED by the stop and clean (elapsed
    # deadline owed to issue 618, not judged here),
    # bystander untouched. The cooperating control is
    # SAME-SHAPE, named: its kill 0 parent poll may see
    # a held Windows handle as live, so self-end versus
    # the family ladder is not discriminated live; it
    # judges only clean plus record consumed again. Refusal (DACL-denied /F) has no
    # staging proven bystander-safe on this leg and is
    # judged at the seam above in the leaf die shape,
    # never claimed judged live. Children end on their
    # own stop
    # file, so cleanup is exact even on failure; every
    # fixture lifetime is bounded.
    require IO::Socket::INET;
    my $fixture = File::Spec->catfile( $home, 'i695-fixture.pl' );
    open my $ffh, '>', $fixture or die "fixture: $!";
    print {$ffh} <<'FIXTURE';
use strict; use warnings;
my ( $mode, @a ) = @ARGV;
my $nap = sub { select undef, undef, undef, 0.1 };
if ( $mode eq 'child' ) {
    my ( $parent, $kind, $stop ) = @a;
    my $end = time() + 300;
    while ( time() < $end && !-e $stop ) {
        last if $kind eq 'cooperating' && !kill 0, $parent;
        $nap->();
    }
    exit 0;
}
if ( $mode eq 'sleeper' ) {
    my ($stop) = @a;
    my $end = time() + 300;
    $nap->() while time() < $end && !-e $stop;
    exit 0;
}
# serve: child first, so it inherits no listener, then bind.
my ( $port, $ready, $kind, $stop ) = @a;
my $child = system( 1, $^X, $0, 'child', $$, $kind, $stop );
require IO::Socket::INET;
my $sock = IO::Socket::INET->new( LocalAddr => '127.0.0.1',
    LocalPort => $port, Proto => 'tcp', Listen => 5, ReuseAddr => 0 )
  or exit 3;
open my $rf, '>', $ready or exit 4;
print {$rf} "$child\n"; close $rf;
my $end = time() + 300;
$nap->() while time() < $end;
FIXTURE
    close $ffh or die "fixture: $!";

    my $end_fixture = sub {
        my ( $stop, @pids ) = @_;
        open my $sf, '>', $stop; close $sf if $sf;
        for ( 1 .. 50 ) {
            last if !grep { $_ && kill 0, $_ } @pids;
            select undef, undef, undef, 0.1;
        }
        # Exact own pids only, never a tree.
        system( 'taskkill', '/PID', $_, '/F' )
          for grep { $_ && kill 0, $_ } @pids;
    };

    # Bystander: unrecorded, unrelated, same account.
    my $by_stop = File::Spec->catfile( $home, 'i695-bystander.stop' );
    my $bystander = system( 1, $^X, $fixture, 'sleeper', $by_stop );

    my $stage = sub {
        my ($kind) = @_;
        my $h = tempdir( CLEANUP => 1 );
        # NOT local (proof 1379 root cause): state_base_root
        # reads this variable on EVERY call, so a local here
        # expired on return and the manager then looked for
        # its record under the file-level root - no record,
        # nobody proven, and the premise loop burned full
        # CIM scans in silence past the failsafe. The caller
        # keeps this root for the whole scenario and the
        # next scenario replaces it.
        $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} =
          File::Spec->catdir( $h, 'state' );
        my $p = Developer::Dashboard::PathRegistry->new( home => $h );
        my $f = Developer::Dashboard::FileRegistry->new( paths => $p );
        my $c = Developer::Dashboard::Config->new( files => $f, paths => $p );
        my $m = bless { paths => $p, files => $f, config => $c },
          'Developer::Dashboard::RuntimeManager';
        my $probe = IO::Socket::INET->new( LocalAddr => '127.0.0.1',
            LocalPort => 0, Proto => 'tcp', Listen => 1 );
        my $port = $probe->sockport;
        close $probe;
        my $ready = File::Spec->catfile( $h, 'ready' );
        my $stop  = File::Spec->catfile( $h, 'child.stop' );
        my $serve = system( 1, $^X, $fixture, 'serve', $port, $ready, $kind, $stop );
        my $child;
        for ( 1 .. 300 ) {
            if ( -f $ready && open my $rf, '<', $ready ) {
                my $line = <$rf>; close $rf;
                $child = $1 if defined $line && $line =~ /(\d+)/;
                last if $child;
            }
            select undef, undef, undef, 0.1;
        }
        my $token = $serve ? $m->_identity_token($serve) : undef;
        if ( $serve && $token ) {
            $m->_write_web_state( {
                host => '127.0.0.1', port => $port + 0, pid => $serve + 0,
                status => 'running', kind => 'serve',
                runtime => $p->state_root, home => $p->home,
                startticks => $token->{ticks},
            } );
            $f->write( 'web_pid', "$serve\n" );
        }
        return ( $m, $serve, $child, $port, $stop, $token );
    };

    my $drive = sub {
        my ($m) = @_;
        my @warnings;
        my $verdict;
        my $ok = eval {
            local $SIG{__WARN__} = sub { push @warnings, $_[0] };
            $verdict = $m->stop_web;
            1;
        };
        return ( $ok, $verdict, \@warnings, $ok ? '' : $@ );
    };

    for my $kind (qw(plain cooperating)) {
        my ( $m, $serve, $child, $port, $stop, $token ) = $stage->($kind);
        # CIM may lag a just-born child: wait bounded for
        # the row to stand, so a slow listing is never a
        # product red.
        my ( $row, $premise );
        # Wall-clock bound, never a count of slow scans: one
        # full CIM listing per try, handed to both gate
        # judgements, and 60 seconds whole - a premise that
        # cannot stand reds by name well inside any silence
        # failsafe instead of hanging the file (proof 1379).
        my $premise_end = time() + 60;
        while (1) {
            my $rows = $m->_identity_rows || [];
            ($row) = grep { $child && $_->{pid} == $child } @$rows;
            $premise = $serve && $child && $token && $row
              && $row->{ppid} == $serve
              && kill( 0, $child )
              && $m->_proven_own_pid( $serve, kind => 'serve', rows => $rows )
              && $m->_proven_own_pid( $child, kind => 'serve', rows => $rows );
            last if $premise || time() >= $premise_end;
            select undef, undef, undef, 0.25;
        }
        ok( $premise,
            "issue 695 live Windows $kind premise: real CIM names the descendant under the recorded serve and descent proves it before the stop" )
          or diag "serve=$serve child=" . ( $child // 'none' )
          . " port=$port token=" . ( $token ? 'yes' : 'none' )
          . " ppid=" . ( $row ? $row->{ppid} : 'unlisted' );
        my ( $ok, $verdict, $warnings, $error ) = $premise
          ? $drive->($m) : ( 0, undef, [], 'premise failed' );
        if ( $kind eq 'plain' ) {
            ok( $ok && defined $verdict && $verdict == $serve
                  && !( $child && kill 0, $child )
                  && !( $serve && kill 0, $serve ),
                'issue 695 live Windows: a plain proven descendant outliving its serve is ended by the stop and the stop finishes with the serve pid' )
              or diag "verdict=" . ( $verdict // 'undef' ) . " error=$error warnings=@$warnings";
            ok( !eval { $m->web_state },
                'issue 695 live Windows: the clean family stop consumes the record' );
        }
        else {
            ok( $ok && defined $verdict && $verdict == $serve
                  && !( $child && kill 0, $child ),
                'issue 695 live Windows same-shape control: a serve-polling descendant (self-end or ladder, not discriminated) stops clean with the serve pid' )
              or diag "verdict=" . ( $verdict // 'undef' ) . " error=$error warnings=@$warnings";
            ok( !eval { $m->web_state },
                'issue 695 live Windows control: the clean stop consumes the record' );
        }
        ok( $bystander && kill( 0, $bystander ),
            "issue 695 live Windows $kind control: the unrecorded bystander survives whole" );
        $end_fixture->( $stop, $child, $serve );
    }
    $end_fixture->( $by_stop, $bystander );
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

Seam cells use fake pids; the issue 695 Windows cells stage real
bounded fixtures in isolated homes and clean up exact own pids only. The Windows leg runs every seam cell it can drive and skips
only the POSIX roads, each by name, and judges the live plain
descendant for real (issue 695; family proof captured before the
serve KILL, DACL refusal judged at the seam in the leaf die shape
and its live limit named in the file); the real Mac tree road is
owed and named. A skip is not a pass.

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
