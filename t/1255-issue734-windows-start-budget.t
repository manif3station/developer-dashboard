use strict;
use warnings;

# Issue 734: a refused Windows start is count-bounded, not
# time-bounded. The plain start polls 300 times (t/106 pins
# the count) with a 0.1s sleep - about 30s designed - but
# every poll pays real enumeration: netstat for the pids,
# netstat again for the judged-host addresses, a PowerShell
# Get-NetTCPConnection refresh (5s cache, about 5-9s a call)
# where netstat names nobody, and the identity listing, with
# no per-call timeout and no plain-start deadline. Build
# 1435: one proven start took 9.487s on a loaded Windows
# leg and the unproven exhaustion was still running when
# the 180s FAIL-SAFE fired. A real refused start can far
# exceed the designed time before refusing loudly.
#
# The stated budget this file pins: a refused Windows start
# dies loud inside 50 seconds of wall clock, total - the
# designed 30s of sleep plus an equal-order allowance for
# enumeration and teardown, and under a third of the
# FAIL-SAFE. No mechanism is dictated: a deadline, a
# loop-level cache, adaptive polling, anything that meets
# the outcome greens. The poll cost is staged at the
# discovery seam (_listener_pids_for_port), 0.15s a call -
# less than one loaded netstat pair, far less than a
# PowerShell refresh - so the count alone spends at least
# 300 x 0.25s = 75s and reds, while a fix that only caches
# inside one table read cannot promise the budget when
# discovery itself is the slow road, which is the ticket.
# The restart deadline is not the budget: a far restart
# deadline must not extend a plain refusal, and an early
# one must still win.
#
# Over-refusal is judged in the same file, because the
# cheapest budget is refusing everything: a proven listener
# at once, and a proven listener that only appears after
# 28 seconds of an unproven one standing on the judged
# address (cheap polls, so a count cut or a fail-fast on
# the unproven listener reds there), both mint the proven
# generation exact. Identity is 479/620 whole: the
# unproven listener is named, never minted, never
# signalled; only the spawn is torn down. The three
# refusal roads stand separately - unproven standing, no
# listener at all, proven but never accepting - so a fix
# that special-cases one road reds on the others. A refusal
# must also have waited: an instant or near-instant death
# is not the designed window.
#
# Staging, named plainly: spawn, process listing, listener
# discovery, bound addresses, the accepting probe and both
# teardown backends are seams, as t/106 stages them, so no
# synthetic pid reaches a real signal and no real netstat,
# PowerShell or CIM table is read on any leg. The loop, its
# real 0.1s sleep, the judged-host judgement, the identity
# gate and the refusal are the product's own. This file
# therefore judges the Windows road on every leg; the real
# Windows enumeration cost itself is judged by t/106 whole
# on the Windows leg and by the proof pack, never claimed
# from here. t/1253 (579) is not on this branch: it is
# judged with t/106 at the 579 re-proof after 734 merges.

use File::Path qw(make_path);
use File::Temp qw(tempdir);
use Test::More;
use Time::HiRes qw(time);

use lib 'lib';

use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;
use Developer::Dashboard::GoRoutine ();

delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS};

{
    package Local::Runner734;
    sub new           { return bless {}, shift }
    sub running_loops { return () }
    sub start_loop    { return 4242 }
    sub stop_loop     { return 1 }
}

my @homes;
sub fresh_manager {
    my $home = tempdir( CLEANUP => 1 );
    push @homes, $home;
    my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    make_path( $paths->state_root ) if !-d $paths->state_root;
    return Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { return bless {}, 'Local::Server734' },
        config      => $config,
        files       => $files,
        paths       => $paths,
        runner      => Local::Runner734->new,
    );
}

# One Windows start over staged seams. listeners is a code
# reference handed (discovery calls so far, seconds since
# the start began) and returning the pids discovery names;
# cost is the seconds each discovery call spends.
sub windows_start {
    my (%opt) = @_;
    my $manager = fresh_manager();
    my @terminated;
    my $calls = 0;
    my $began;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command  = sub { return ('serve') };
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command = sub { return 4242 };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port          = sub {
        $calls++;
        my $cost = ref $opt{cost} eq 'CODE'
          ? $opt{cost}->( $calls, time() - $began ) : $opt{cost};
        select undef, undef, undef, $cost if $cost;
        return $opt{listeners}->( $calls, time() - $began );
    };
    local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port = sub {
        my ( $self, $port, @candidates ) = @_;
        return { map { $_ => ['0.0.0.0'] } @candidates };
    };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { return $opt{accepting} ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker    = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_procfs_available           = sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows             = sub {
        return [
            { pid => 4242, ppid => 1,    ticks => 1000, started => 100, state => 'S' },
            { pid => 4321, ppid => 4242, ticks => 1100, started => 101, state => 'S' },
            { pid => 4322, ppid => 1,    ticks => 900,  started => 99,  state => 'S' },
        ];
    };
    local *Developer::Dashboard::GoRoutine::terminate_process = sub { push @terminated, $_[0]; return 1 };
    local *Developer::Dashboard::RuntimeManager::_kill_exact_pids = sub {
        my ( $self, @pids ) = @_;
        push @terminated, @pids;
        return scalar @pids;
    };
    local *Developer::Dashboard::GoRoutine::wait_process = sub { return 255 };

    $began = time();
    $manager->{_restart_deadline} = $began + $opt{restart_in}
      if defined $opt{restart_in};
    my $pid = eval {
        $manager->_start_web_windows_background(
            host => '0.0.0.0', port => 7890, workers => 1, ssl => 0 );
    };
    my $err = $@;
    return {
        manager    => $manager,
        pid        => $pid,
        err        => defined $err ? $err : '',
        elapsed    => time() - $began,
        calls      => $calls,
        terminated => \@terminated,
    };
}

my $BUDGET = 50;

# Proven at once: the control every budget must keep.
{
    my $r = windows_start( accepting => 1, listeners => sub { return (4321) } );
    is( $r->{pid}, 4321, 'a proven Windows listener still starts at once' );
    is( ($r->{manager}->web_state || {})->{startticks}, '1100',
        'the minted record carries the proven listener generation exact' );
    ok( $r->{elapsed} < 15, "the proven start is not made to wait out a budget ($r->{elapsed}s)" );
}

# An early restart deadline still wins over the plain window.
{
    my $r = windows_start(
        accepting => 1, cost => 0.15, restart_in => 2,
        listeners => sub { return (4322) } );
    like( $r->{err}, qr/Unable to start dashboard web service/,
        'a restart deadline two seconds out still refuses loud' );
    ok( $r->{elapsed} < 12,
        "the early restart deadline is honoured, not replaced by the plain budget ($r->{elapsed}s)" );
    is( $r->{manager}->web_state, undef, 'no record stands behind the restart refusal' );
}

# Late proven beside a standing unproven listener, cheap
# polls: the designed window whole. A fail-fast on the
# unproven listener, a count cut, or a budget under the
# designed wait all red here. 28s, not 22 (visitor
# attack): a plain 24s deadline greened a 22s cell whole
# yet refuses a listener appearing at 27-29s that the
# 300 x 0.1s count window (at least 30s of sleep even
# when every seam is instant) mints today. Appearance is
# wall-based, so load only stretches the count window
# further past 28s; a deadline leaving real margin over
# the designed window mints on the next cheap poll.
{
    my $r = windows_start(
        accepting => 1,
        listeners => sub {
            my ( $calls, $since ) = @_;
            return $since < 28 ? (4322) : ( 4322, 4321 );
        } );
    is( $r->{pid}, 4321,
        'a proven listener appearing after 28s of an unproven one standing is still minted' );
    is( ($r->{manager}->web_state || {})->{startticks}, '1100',
        'the late record is the proven generation, never the unproven listener' );
    ok( $r->{elapsed} >= 28 && $r->{elapsed} < $BUDGET,
        "the late start waited the designed window and no more ($r->{elapsed}s, $r->{calls} discovery calls)" );
    ok( $r->{calls} >= 30, "discovery was really polled through the wait ($r->{calls} calls)" );
}

# The three refusal roads, slow discovery each.
{
    my $r = windows_start(
        accepting => 1, cost => 0.15,
        listeners => sub { return (4322) } );
    like( $r->{err}, qr/Unable to start dashboard web service.*unproven listener\(s\) 4322/s,
        'an unproven Windows listener is named in a loud refusal, never minted' );
    ok( $r->{elapsed} < $BUDGET,
        "the unproven refusal lands inside the ${BUDGET}s budget, not the 300-poll count ($r->{elapsed}s, $r->{calls} discovery calls)" );
    ok( $r->{elapsed} >= 15,
        "the unproven refusal waited a real window first ($r->{elapsed}s)" );
    is( $r->{manager}->web_state, undef, 'no web state stands behind the unproven listener' );
    is_deeply( $r->{terminated}, [4242],
        'only the spawned child is torn down, the unproven listener takes no signal' );
}

{
    # A far restart deadline stands too: it must not extend
    # the plain refusal past the budget.
    my $r = windows_start(
        accepting => 1, cost => 0.15, restart_in => 300,
        listeners => sub { return () } );
    like( $r->{err}, qr/Unable to start dashboard web service/,
        'a start nothing ever listens for refuses loud' );
    unlike( $r->{err}, qr/unproven/,
        'the empty port names no unproven listener it never saw' );
    ok( $r->{elapsed} < $BUDGET,
        "the empty refusal lands inside the ${BUDGET}s budget under a far restart deadline too ($r->{elapsed}s, $r->{calls} discovery calls)" );
    ok( $r->{elapsed} >= 15,
        "the empty refusal waited a real window first ($r->{elapsed}s)" );
    is( $r->{manager}->web_state, undef, 'no web state stands behind the empty start' );
    is_deeply( $r->{terminated}, [4242], 'the spawned child alone is torn down on the empty road' );
}

{
    my $r = windows_start(
        accepting => 0, cost => 0.15,
        listeners => sub { return (4321) } );
    like( $r->{err}, qr/Unable to start dashboard web service/,
        'a proven listener that never accepts refuses loud, never a serve' );
    ok( $r->{elapsed} < $BUDGET,
        "the never-accepting refusal lands inside the ${BUDGET}s budget ($r->{elapsed}s, $r->{calls} discovery calls)" );
    ok( $r->{elapsed} >= 15,
        "the never-accepting refusal waited a real window first ($r->{elapsed}s)" );
    is( $r->{manager}->web_state, undef, 'no web state stands behind a listener that never accepted' );
    is_deeply( $r->{terminated}, [4242], 'the spawned child alone is torn down on the never-accepting road' );
}

{
    # One slow poll whole (visitor attack): a real loaded
    # poll is netstat twice, a 5-9s PowerShell refresh and
    # the identity listing, no per-call timeout, so a
    # deadline checked only at the loop top can still pay
    # one whole slow poll past it. Discovery here costs 2s
    # first (the port not yet accepting) then 8s a call,
    # offset so polls do not align kindly with a round
    # deadline: a 45s loop-top deadline starts a poll at
    # about 42.6s and refuses past 50s, while real margin
    # or a per-call bound lands inside. Cost stops after
    # 60s so a count-only red finishes bounded (about 95s,
    # under the FAIL-SAFE) instead of paying 300 slow
    # polls; every honest refusal is judged long before.
    # Teardown seams are instant here, named: the budget
    # margin a fix leaves must also carry real teardown.
    my $r = windows_start(
        accepting => 1,
        cost => sub {
            my ( $calls, $since ) = @_;
            return 0 if $since >= 60;
            return $calls == 1 ? 2 : 8;
        },
        listeners => sub { return (4322) } );
    like( $r->{err}, qr/Unable to start dashboard web service.*unproven listener\(s\) 4322/s,
        'slow polls still refuse loud naming the unproven listener' );
    ok( $r->{elapsed} < $BUDGET,
        "one slow poll past a loop-top check cannot breach the ${BUDGET}s budget ($r->{elapsed}s, $r->{calls} discovery calls)" );
    ok( $r->{elapsed} >= 15,
        "the slow-poll refusal waited a real window first ($r->{elapsed}s)" );
    is( $r->{manager}->web_state, undef, 'no web state stands behind the slow-poll refusal' );
    is_deeply( $r->{terminated}, [4242], 'only the spawned child is torn down on the slow road' );
}

done_testing();

__END__

=pod

=head1 NAME

t/1255-issue734-windows-start-budget.t - a refused Windows start refuses loud inside a stated time budget

=head1 PURPOSE

Pin issue 734: the plain Windows start poll is bounded in time, not only in
count. An unproven listener standing, no listener at all, and a proven
listener that never accepts each die loud inside 50 seconds of wall clock
when discovery is slow, while a proven listener at once and one appearing
late beside an unproven listener still mint the proven generation exact.

=head1 WHY IT EXISTS

Build 1435 lost t/106 cells 35-47 on real Windows to the 180 second
FAIL-SAFE: 300 polls at a 0.1 second sleep are about 30 seconds designed,
but every poll paid real netstat and repeated PowerShell refreshes, so the
exhaustion ran far past its designed time. A real refused start had the
same shape. Count alone cannot promise a refusal time.

=head1 WHEN TO USE

Use this file when changing the Windows background start, its poll count or
interval, listener discovery or its caches, the judged-host address read,
or the restart deadline.

=head1 HOW TO USE

Run C<prove -Ilib -Iblib/lib -Iblib/arch t/1255-issue734-windows-start-budget.t>.
It spends real seconds on purpose: the late control and the three refusals
are wall-clock cells. Judge t/106 whole and t/1208 in the same pack, and
the real Windows leg for the enumeration cost itself.

=head1 WHAT USES IT

Developers during TDD, the repository test suite, and the release proof
packs use this file to keep a refused Windows start loud, bounded and
identity-exact.

=head1 EXAMPLES

Example 1:

  prove -Ilib -Iblib/lib -Iblib/arch t/1255-issue734-windows-start-budget.t

An unproven listener with slow discovery is named in a refusal inside the
budget; a proven listener appearing after 28 seconds is still minted.

=cut
