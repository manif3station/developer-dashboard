#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use POSIX qw(WNOHANG);
use lib 'lib';

use Developer::Dashboard::ActionRunner;
use Developer::Dashboard::CommandRunner ();
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::JSON qw(json_encode);

my $run = sub {
    return Developer::Dashboard::ActionRunner->run_background_supervisor(
        json_encode( {
            command    => 'echo supervisor',
            cwd        => '.',
            timeout_ms => $_[0],
            log        => '/tmp/actionrunner-supervisor-test.log',
        } )
    );
};

# _deliver_stop_signal($signal)
# Delivers a stop signal to this process the way the supervisor under test
# would see it: by invoking the installed handler directly. A real self-kill
# would do the same on Unix, but on Windows kill TERM/INT to the test
# process itself produces a console-break event that kills the process with
# SIGBREAK instead of invoking the Perl handler, because a CreateProcess
# child has no console to deliver the event to. The supervisor's poll loop
# only ever reads the flag the handler sets, so invoking it directly
# exercises the same branch deterministically on every platform.
sub _deliver_stop_signal {
    my ($signal) = @_;
    if ( ref( $SIG{$signal} ) eq 'CODE' ) {
        $SIG{$signal}->();
        return;
    }
    kill $signal, $$ if $^O ne 'MSWin32';
    return;
}

# _stop_calls(@posix_calls)
# Names the calls the supervisor is expected to make when it stops its command
# child. POSIX sends TERM to the single child, waits a grace period, then sends
# KILL only if the child is still alive. Windows has no such sequence: the
# command runs through PowerShell, so the supervisor ends the whole process
# tree in one step through CommandRunner::terminate_command_process (taskkill
# /T /F) and then reaps the child. That tree kill is replaced by a recording
# stub in every block below, because the pids here are invented and a real
# taskkill on an invented pid could end an unrelated process on the box.
# Input: the POSIX call-name list.
# Output: array reference of expected call names for this platform.
sub _stop_calls {
    my (@posix_calls) = @_;
    return $^O eq 'MSWin32' ? [ 'terminate_tree', 'wait' ] : [@posix_calls];
}

# _stop_detail($calls, $pid, @posix_signals)
# Checks the detail of the stop calls: on POSIX the ordered signals sent to the
# child, on Windows the single tree kill aimed at the spawned child pid.
# Input: array reference of recorded calls, the spawned pid, POSIX signal list.
# Output: two-element list of got and expected array references.
sub _stop_detail {
    my ( $calls, $pid, @posix_signals ) = @_;
    return ( [ map { $_->[1] } grep { $_->[0] eq 'terminate_tree' } @{$calls} ], [$pid] )
      if $^O eq 'MSWin32';
    return ( [ map { $_->[2] } grep { $_->[0] eq 'terminate' } @{$calls} ], [@posix_signals] );
}

# _invented_pid()
# Picks a pid that verifiably stands for no process at runtime. The stubs
# below hand the supervisor an invented child pid, and since issue 520 the
# POSIX teardown reads getpgrp on that pid for real and signals the group
# where the child leads it: a fixed invented pid that happened to stand as
# a real group leader on the box would see its whole group TERMed and
# KILLed by a stubbed case. The search starts far above ordinary pid
# ranges and accepts only a pid the platform reads as dead, getpgrp -1 on
# POSIX, which answers regardless of ownership, existence on Windows,
# where the tree kill is stubbed in every block anyway.
# Input: none.
# Output: a dead pid integer.
my $_invented_next = 1_000_003;
sub _invented_pid {
    while (1) {
        my $pid = $_invented_next;
        $_invented_next += 7;
        return $pid if $^O eq 'MSWin32' ? !kill( 0, $pid ) : getpgrp($pid) == -1;
    }
}

# Issue 479: an invented pid is unproven by construction - it is not this
# supervisor's own unreaped child - so on POSIX the gated teardown signals
# nobody on its number and only the reap call stands. Windows delegates to
# CommandRunner's own census gate, stubbed here as before, so its single
# tree call stands unchanged. Every shape below that asserts the refusal
# is paired with a real-child positive control further down, so no refusal
# can pass by doing nothing.
sub _unproven_stop_calls {
    return $^O eq 'MSWin32' ? [ 'terminate_tree', 'wait' ] : ['wait'];
}
sub _unproven_stop_detail {
    my ( $calls, $pid ) = @_;
    return ( [ map { $_->[1] } grep { $_->[0] eq 'terminate_tree' } @{$calls} ], [$pid] )
      if $^O eq 'MSWin32';
    return ( [ map { $_->[2] } grep { $_->[0] eq 'terminate' } @{$calls} ], [] );
}

# _real_child_state($pid)
# Issue 479, item 61: the one question cleanup may act on, answered by the
# kernel and by nothing else. A WNOHANG waitpid answering zero is the only
# proof that the pid still stands as this process's own unreaped child, and
# an unreaped child's number cannot have been reissued, even where it exits
# a moment later and stands as a zombie until this process collects it. A
# waitpid that collects the child here, or answers ECHILD because the
# fixture's own _died_for_real or the supervisor's identity gate already
# collected it, ends the proof in the same moment: the number may by then
# belong to anybody, so nobody is signalled on it. An interrupted wait
# answered nothing and is asked again; any other answer proves nothing.
# This test process installs no SIGCHLD disposition and runs no other
# waiter, so no reaper stands between the proof and a send it permits.
# Input: pid integer spawned by this process.
# Output: 'standing', 'collected' or 'unproven'.
sub _real_child_state {
    my ($pid) = @_;
    local $?;
    for ( 1 .. 100 ) {
        my $collected   = waitpid( $pid, WNOHANG );
        my $interrupted = $!{EINTR};
        my $no_child    = $!{ECHILD};
        return 'standing'  if $collected == 0;
        return 'collected' if $collected == $pid;
        next if $interrupted;
        return $no_child ? 'collected' : 'unproven';
    }
    return 'unproven';
}

# _cleanup_real_child($pid)
# Ends one real fixture child without ever signalling a collected number.
# The grace-exit controls reach here already reaped - _died_for_real
# collected the child in the act of proving its death, or the supervisor's
# gate collected the zombie - and the old unconditional KILL then aimed at
# a bare number a reused pid could hold. Now KILL is sent only where the
# kernel has just proven the child this process's own and unreaped, and the
# reap after it is bounded where the old blocking waitpid could hang the
# file for ever. The child spawns nobody, so the leader alone is the whole
# cleanup. A child still standing after the bound, or one whose state
# cannot be proven at all, is a loud fixture failure, never a silent leak
# and never a signal on a guess.
# Input: pid integer spawned by this process. Output: none, or dies.
sub _cleanup_real_child {
    my ($pid) = @_;
    my $state = _real_child_state($pid);
    return if $state eq 'collected';
    die "real child $pid state could not be proven, so nobody was signalled on its number"
      if $state ne 'standing';
    kill 9, $pid;
    for ( 1 .. 500 ) {
        $state = _real_child_state($pid);
        return if $state eq 'collected';
        die "real child $pid state could not be proven after KILL" if $state ne 'standing';
        select undef, undef, undef, 0.01;
    }
    die "real child $pid still standing unreaped 5 seconds after KILL";
}

# _real_child_shape($ignore_term, $poll, $timeout_ms)
# The positive control: one real child of this process, spawned for real
# through GoRoutine and ready (its TERM disposition set) before the
# supervisor sees it, so the identity gate - never stubbed - judges a
# genuine own unreaped child. Only the evidence and leaf seams are
# replaced: process_exited answers from $poll (which, for a child that
# must die in the grace, waits for the real death), and terminate_process
# records the call and then delivers the signal for real, so a stubborn
# child really ignores TERM and a plain one really dies on it.
# Input: boolean, poll code reference given (poll count, pid), timeout.
# Output: (supervisor status, recorded calls array reference, pid).
my $_real_spawn = \&Developer::Dashboard::GoRoutine::spawn;
sub _real_child_shape {
    my ( $ignore_term, $poll, $timeout_ms ) = @_;
    my $dir   = tempdir( CLEANUP => 1 );
    my $ready = File::Spec->catfile( $dir, 'ready' );
    my $source = q{
        my ( $ignore, $ready ) = @ARGV;
        $SIG{TERM} = 'IGNORE' if $ignore;
        open my $fh, '>', $ready or die $!;
        close $fh;
        select undef, undef, undef, 60;
    };
    my $pid = $_real_spawn->( [ $^X, '-e', $source, $ignore_term ? 1 : 0, $ready ],
        { process_group => 1 } );
    die "real child spawn failed" if !$pid;
    for ( 1 .. 500 ) { last if -e $ready; select undef, undef, undef, 0.01 }
    die "real child never became ready" if !-e $ready;
    my @calls;
    my $polls = 0;
    my $status;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::spawn          = sub { return $pid };
        local *Developer::Dashboard::GoRoutine::process_exited = sub { return $poll->( ++$polls, $pid ) };
        local *Developer::Dashboard::GoRoutine::terminate_process = sub {
            push @calls, [ terminate => @_ ];
            kill $_[1], $_[0];
            return 1;
        };
        local *Developer::Dashboard::CommandRunner::terminate_command_process =
          sub { push @calls, [ terminate_tree => @_ ]; return 1 };
        local *Developer::Dashboard::GoRoutine::wait_process = sub { push @calls, [ wait => @_ ]; return 0 };
        $status = $run->($timeout_ms);
    }
    _cleanup_real_child($pid);
    return ( $status, \@calls, $pid );
}

# _died_for_real($pid)
# Waits, bounded, until the real child has really died, reaping it in the
# act - what a process_exited answer of true claims. The kernel's wait
# answer is the whole of it: no existence probe stands beside it, because
# a probe of a number already collected reads whoever holds the number
# now, not this child. A state that cannot be proven claims no death.
# Output: boolean.
sub _died_for_real {
    my ($pid) = @_;
    for ( 1 .. 500 ) {
        my $state = _real_child_state($pid);
        return 1 if $state eq 'collected';
        return 0 if $state ne 'standing';
        select undef, undef, undef, 0.01;
    }
    return 0;
}

for my $payload (
    '[]',
    json_encode({}),
    json_encode({ command => 'echo x' }),
    json_encode({ command => 'echo x', cwd => '.' }),
    json_encode({ command => 'echo x', cwd => '.', timeout_ms => 0 }),
) {
    my $ok = eval { Developer::Dashboard::ActionRunner->run_background_supervisor($payload); 1 };
    ok( !$ok, 'invalid supervisor payload is rejected' );
    like( $@, qr/(?:must be a hash|missing (?:command|cwd|timeout_ms|log))/, 'payload error explains the invalid input' );
}

{
    no warnings 'redefine';
    my @calls;
    my $polls = 0;
    my $pid = _invented_pid();
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $pid };
    local *Developer::Dashboard::GoRoutine::process_exited = sub {
        ++$polls;
        select undef, undef, undef, 1.1 if $polls == 1;
        return 0;
    };
    local *Developer::Dashboard::GoRoutine::terminate_process = sub { push @calls, [ terminate => @_ ] };
    local *Developer::Dashboard::CommandRunner::terminate_command_process = sub { push @calls, [ terminate_tree => @_ ]; return 1 };
    local *Developer::Dashboard::GoRoutine::wait_process = sub { push @calls, [ wait => @_ ]; return 0 };
    is( $run->(1), 124, 'supervisor reports timeout when the child ignores TERM' );
    is_deeply( [ map { $_->[0] } @calls ], _unproven_stop_calls(),
        'timeout on an unproven pid signals nobody, stubborn or not' );
    is_deeply( _unproven_stop_detail( \@calls, $pid ),
        'no TERM and no KILL reach a pid nobody proved this supervisor own child' );
}

{
    no warnings 'redefine';
    my @calls;
    my $pid = _invented_pid();
    local *Developer::Dashboard::GoRoutine::spawn = sub {
        push @calls, [ spawn => $_[0], $_[1] ];
        return $pid;
    };
    local *Developer::Dashboard::GoRoutine::process_exited = sub { return 1 };
    local *Developer::Dashboard::GoRoutine::wait_process = sub { push @calls, [ wait => $_[0] ]; return 7 };
    is( $run->(0), 7, 'supervisor returns a normally exited child status' );
    is( $calls[0][0], 'spawn', 'supervisor launches the command through GoRoutine' );
    is( $calls[1][0], 'wait', 'supervisor collects the child result' );
}

{
    no warnings 'redefine';
    my $polls = 0;
    my $pid = _invented_pid();
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $pid };
    local *Developer::Dashboard::GoRoutine::process_exited = sub { return ++$polls > 1 };
    local *Developer::Dashboard::GoRoutine::wait_process = sub { return 11 };
    is( $run->(5000), 11, 'supervisor waits for a child that exits before its deadline' );
    is( $polls, 2, 'supervisor checks its deadline while the child is still running' );
}

{
    no warnings 'redefine';
    my @calls;
    my $polls = 0;
    my $pid = _invented_pid();
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $pid };
    local *Developer::Dashboard::GoRoutine::process_exited = sub {
        ++$polls;
        select undef, undef, undef, 1.1 if $polls == 1;
        return $polls > 1;
    };
    local *Developer::Dashboard::GoRoutine::terminate_process = sub { push @calls, [ terminate => @_ ] };
    local *Developer::Dashboard::CommandRunner::terminate_command_process = sub { push @calls, [ terminate_tree => @_ ]; return 1 };
    local *Developer::Dashboard::GoRoutine::wait_process = sub { push @calls, [ wait => @_ ]; return 0 };
    is( $run->(1), 124, 'supervisor returns timeout status after its deadline' );
    is_deeply( [ map { $_->[0] } @calls ], _unproven_stop_calls(),
        'timeout on an unproven pid sends no TERM even where the holder would exit in the grace' );
    is_deeply( _unproven_stop_detail( \@calls, $pid ),
        'the grace shape signals nobody unproven' );
}

{
    no warnings 'redefine';
    my @calls;
    my $first_poll = 1;
    my $pid = _invented_pid();
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $pid };
    local *Developer::Dashboard::GoRoutine::process_exited = sub {
        if ($first_poll) {
            $first_poll = 0;
            _deliver_stop_signal('TERM');
            return 0;
        }
        return 1;
    };
    local *Developer::Dashboard::GoRoutine::terminate_process = sub { push @calls, [ terminate => @_ ] };
    local *Developer::Dashboard::CommandRunner::terminate_command_process = sub { push @calls, [ terminate_tree => @_ ]; return 1 };
    local *Developer::Dashboard::GoRoutine::wait_process = sub { push @calls, [ wait => @_ ]; return 0 };
    is( $run->(0), 0, 'supervisor stops on a forwarded TERM request' );
    is_deeply( [ map { $_->[0] } @calls ], _unproven_stop_calls(),
        'a forwarded TERM signals nobody on an unproven pid' );
}

{
    no warnings 'redefine';
    my @calls;
    my $first_poll = 1;
    my $pid = _invented_pid();
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $pid };
    local *Developer::Dashboard::GoRoutine::process_exited = sub {
        if ($first_poll) {
            $first_poll = 0;
            _deliver_stop_signal('TERM');
        }
        return 0;
    };
    local *Developer::Dashboard::GoRoutine::terminate_process = sub { push @calls, [ terminate => @_ ] };
    local *Developer::Dashboard::CommandRunner::terminate_command_process = sub { push @calls, [ terminate_tree => @_ ]; return 1 };
    local *Developer::Dashboard::GoRoutine::wait_process = sub { push @calls, [ wait => @_ ]; return 0 };
    is( $run->(0), 0, 'supervisor stops on TERM when the command child ignores termination' );
    is_deeply( [ map { $_->[0] } @calls ], _unproven_stop_calls(),
        'a forwarded TERM never escalates against an unproven pid that remains alive' );
    is_deeply( _unproven_stop_detail( \@calls, $pid ),
        'signal shutdown sends neither TERM nor KILL unproven' );
}

{
    no warnings 'redefine';
    my @calls;
    my $first_poll = 1;
    my $pid = _invented_pid();
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $pid };
    local *Developer::Dashboard::GoRoutine::process_exited = sub {
        if ($first_poll) {
            $first_poll = 0;
            _deliver_stop_signal('INT');
            return 0;
        }
        return 1;
    };
    local *Developer::Dashboard::GoRoutine::terminate_process = sub { push @calls, [ terminate => @_ ] };
    local *Developer::Dashboard::CommandRunner::terminate_command_process = sub { push @calls, [ terminate_tree => @_ ]; return 1 };
    local *Developer::Dashboard::GoRoutine::wait_process = sub { push @calls, [ wait => @_ ]; return 0 };
    is( $run->(0), 0, 'supervisor stops on a forwarded INT request' );
    is_deeply( [ map { $_->[0] } @calls ], _unproven_stop_calls(),
        'a forwarded INT signals nobody on an unproven pid' );
}

{
    no warnings 'redefine';
    local *Developer::Dashboard::GoRoutine::process_exited = sub { return 1 };
    ok( Developer::Dashboard::ActionRunner::_wait_background_child_exit( _invented_pid(), 0 ),
        'bounded child wait reports an exit detected at its final poll' );
}


# Positive controls, one per refused shape above (issue 479): the same
# supervisor road with a real own unreaped child IS signalled, TERM first,
# KILL only where the child really stands through the grace. POSIX only:
# the Windows road delegates to CommandRunner's census gate, covered
# there, and its stubbed tree call already stands in every block above.
SKIP: {
    skip 'real-child gate controls are the POSIX road', 11 if $^O eq 'MSWin32';
    my ( undef, $calls, $pid ) = _real_child_shape( 1,
        sub { select undef, undef, undef, 1.1 if $_[0] == 1; return 0 }, 1 );
    is_deeply( [ map { $_->[0] } @{$calls} ], [ 'terminate', 'terminate', 'wait' ],
        'control: timeout escalates from TERM to KILL before reaping a proven child that remains alive' );
    is_deeply( _stop_detail( $calls, $pid, 'TERM', 'KILL' ),
        'control: a proven child that remains alive after TERM receives KILL' );
    ( undef, $calls, $pid ) = _real_child_shape( 0,
        sub { my ( $n, $p ) = @_; select undef, undef, undef, 1.1 if $n == 1; return $n > 1 ? _died_for_real($p) : 0 }, 1 );
    is_deeply( [ map { $_->[0] } @{$calls} ], [ 'terminate', 'wait' ],
        'control: timeout sends TERM and reaps a proven child that exits during the grace period' );
    is_deeply( _stop_detail( $calls, $pid, 'TERM' ),
        'control: no KILL after the proven child exits during grace' );
    ( undef, $calls, $pid ) = _real_child_shape( 0,
        sub { my ( $n, $p ) = @_; if ( $n == 1 ) { _deliver_stop_signal('TERM'); return 0 } return _died_for_real($p) }, 0 );
    is_deeply( [ map { $_->[0] } @{$calls} ], [ 'terminate', 'wait' ],
        'control: signal handling terminates then reaps the proven command child' );
    ( undef, $calls, $pid ) = _real_child_shape( 1,
        sub { _deliver_stop_signal('TERM') if $_[0] == 1; return 0 }, 0 );
    is_deeply( [ map { $_->[0] } @{$calls} ], [ 'terminate', 'terminate', 'wait' ],
        'control: signal handling escalates to KILL before reaping a proven child that remains alive' );
    is_deeply( _stop_detail( $calls, $pid, 'TERM', 'KILL' ),
        'control: signal shutdown sends KILL only after the TERM grace period expires' );
    ( undef, $calls, $pid ) = _real_child_shape( 0,
        sub { my ( $n, $p ) = @_; if ( $n == 1 ) { _deliver_stop_signal('INT'); return 0 } return _died_for_real($p) }, 0 );
    is_deeply( [ map { $_->[0] } @{$calls} ], [ 'terminate', 'wait' ],
        'control: INT handling terminates then reaps the proven command child' );

    # Item 61 cleanup controls. In every control above the child reaches
    # cleanup already collected or a zombie the first wait collects, so
    # the standing road - the backstop that matters exactly where the
    # supervisor left its child alive - is proven here on a child nobody
    # has signalled: cleanup KILLs it while the kernel still holds it this
    # process's own unreaped child and reaps it, leaving no zombie. The
    # second run is the collected road the grace-exit controls take; what
    # a test can prove of it is the return, the no-signal half standing on
    # the state gate above, since no test can force a pid reissue to watch.
    my $standing = $_real_spawn->( [ $^X, '-e', 'select undef, undef, undef, 60' ],
        { process_group => 1 } );
    die "cleanup control spawn failed" if !$standing;
    is( _real_child_state($standing), 'standing',
        'control: an unsignalled fixture child stands as this process own unreaped child' );
    _cleanup_real_child($standing);
    is( _real_child_state($standing), 'collected',
        'control: cleanup KILLs and reaps a proven standing child, leaving no zombie' );
    ok( eval { _cleanup_real_child($standing); 1 },
        'control: cleanup on an already collected child returns on the state gate alone' );
}

done_testing;

__END__

=head1 NAME

t/252-actionrunner-supervisor-coverage.t - exercise detached action supervisor exits

=head1 PURPOSE

Test the background ActionRunner supervisor's payload validation, successful
child completion, timeout handling, and forwarded termination signal handling.
GoRoutine calls are replaced with deterministic local stubs so these branches,
including TERM-to-KILL escalation when a child ignores termination, are covered
without leaving child processes running. On Windows the supervisor ends the
whole command tree in one step instead, so the test asserts that single tree
kill there and stubs it, because the pids are invented.

=head1 WHY IT EXISTS

The supervisor owns detached command lifecycle behavior. A regression in its
timeout or signal branch could leave commands running after the page action has
stopped. Direct unit coverage verifies the TERM grace period, conditional KILL
escalation, and child reaping without relying on process timing or unmanaged
external processes.

=head1 WHEN TO USE

Run when ActionRunner's background supervisor, payload contract, or GoRoutine
process API changes.

=head1 HOW TO USE

    d2 docker compose exec dev prove -lv t/252-actionrunner-supervisor-coverage.t

=head1 WHAT USES IT

The normal distribution test suite runs this file. It covers the supervisor
called by detached browser/page actions while isolating operating-system
process creation behind mocked GoRoutine entry points.

=head1 EXAMPLES

Run the isolated lifecycle regression:

    d2 docker compose exec dev prove -lv t/252-actionrunner-supervisor-coverage.t

Run it alongside process migration checks:

    d2 docker compose exec dev prove -lv t/246-no-direct-perl-fork.t t/252-actionrunner-supervisor-coverage.t

=cut
