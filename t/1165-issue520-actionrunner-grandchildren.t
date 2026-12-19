use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::JSON qw(json_encode);

# Issue 520 pins: ActionRunner POSIX teardown and grandchildren.
#
# A background command action runs under a detached supervisor,
# which spawns the command through a shell, enforces its timeout
# and forwards stop signals. Every POSIX command runs as shell
# -c, so a compound command, a pipeline, a background job or a
# spawning script makes grandchildren. Teardown on POSIX signalled
# the direct child pid only, under a comment claiming there was
# no grandchild, so a timed out or stopped action left its
# grandchildren running orphaned, holding whatever they
# inherited. Windows already kills the whole tree.
#
# The ruled scope (Ryan, 17 Dec 2026): teardown covers the
# timeout and stop endings, a TERM-resistant grandchild
# escalates to KILL, and a normal exit leaves a background job
# running, pinned as leaving it so the fix cannot quietly change
# a command that daemonises on purpose. Return codes stand as
# the code has them: 124 on timeout, 0 on stop.
#
# Every case launches the supervisor in production shape, a
# subprocess in its own process group, and the grandchild
# publishes its own pid, so each premise is read from a real
# process: published, alive before the ending, then judged
# after it. A bystander process in the test's own group stands
# through the timeout case, so a teardown that signals a group
# it does not own fails here.
#
# SKIP on real Windows: the command forms are POSIX shell, and
# the Windows teardown is the standing tree kill, judged on
# that leg by its own files.

if ( $^O eq 'MSWin32' ) {
    plan skip_all => 'the staged commands are POSIX shell; Windows teardown is the standing tree kill';
}

my $home = tempdir( CLEANUP => 1 );
my @tracked;

END {
    kill 'KILL', $_ for grep { $_ } @tracked;
}

# _pause($seconds)
# Waits without a fractional sleep.
# Input: seconds.
# Output: none.
sub _pause {
    my ($seconds) = @_;
    select undef, undef, undef, $seconds;
    return;
}

# _launch_supervisor($name, $command, $timeout_ms)
# Launches run_background_supervisor the way the product does: a
# detached subprocess in its own process group, payload as JSON.
# Input: case name, command string, timeout in milliseconds.
# Output: supervisor pid.
sub _launch_supervisor {
    my ( $name, $command, $timeout_ms ) = @_;
    my $log     = File::Spec->catfile( $home, "$name.log" );
    my $payload = json_encode(
        {
            command    => $command,
            cwd        => $home,
            timeout_ms => $timeout_ms,
            log        => $log,
        }
    );
    my @argv = (
        $^X,
        "-I$Bin/../lib",
        "-I$Bin/../blib/lib",
        "-I$Bin/../blib/arch",
        '-MDeveloper::Dashboard::ActionRunner',
        '-e',
        'exit Developer::Dashboard::ActionRunner->run_background_supervisor($ARGV[0]);',
        $payload,
    );
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        \@argv,
        {
            cwd           => $home,
            process_group => 1,
            stdin         => File::Spec->devnull(),
            stdout        => $log,
            stderr        => $log,
        },
    );
    push @tracked, $pid;
    return $pid;
}

# _published_pid($file)
# Waits, bounded, for a grandchild to publish its pid. The bound
# is generous because a cover-instrumented supervisor boots
# slowly; the deadline the case judges starts only once the
# command child stands.
# Input: pidfile path.
# Output: pid integer, or undef.
sub _published_pid {
    my ($file) = @_;
    for ( 1 .. 1200 ) {
        if ( open my $fh, '<', $file ) {
            my $pid = <$fh>;
            close $fh;
            if ( defined $pid && $pid =~ /\A(\d+)\s*\z/ ) {
                push @tracked, $1;
                return $1;
            }
        }
        _pause(0.05);
    }
    return undef;
}

# _alive($pid)
# Input: pid.
# Output: true while the process stands.
sub _alive {
    my ($pid) = @_;
    return $pid && kill( 0, $pid ) ? 1 : 0;
}

# _gone_within($pid, $seconds)
# Waits, bounded, for a process to leave. An orphan killed with
# its parent is reaped by init, so existence is the honest read.
# Input: pid, bound in seconds.
# Output: true when the process is gone inside the bound.
sub _gone_within {
    my ( $pid, $seconds ) = @_;
    my $steps = int( $seconds / 0.05 );
    for ( 1 .. $steps ) {
        return 1 if !_alive($pid);
        _pause(0.05);
    }
    return _alive($pid) ? 0 : 1;
}

# _wait_supervisor($pid)
# Waits, bounded, for the supervisor to finish, so a teardown
# that hangs fails a cell instead of hanging the file.
# Input: supervisor pid.
# Output: its return code, or undef when the bound passes.
sub _wait_supervisor {
    my ($pid) = @_;
    for ( 1 .. 1200 ) {
        return Developer::Dashboard::GoRoutine::wait_process($pid)
          if Developer::Dashboard::GoRoutine::process_exited($pid);
        _pause(0.05);
    }
    kill 'KILL', $pid;
    return undef;
}

# A bystander in the test's own group, standing through every
# teardown below.
my $bystander = Developer::Dashboard::GoRoutine::spawn(
    [ $^X, '-e', 'sleep 120' ],
    { cwd => $home, stdin => File::Spec->devnull() },
);
push @tracked, $bystander;

# --- Timeout: the grandchild ends with the action -------------
{
    my $pidfile = File::Spec->catfile( $home, 'timeout.pid' );
    my $sup     = _launch_supervisor( 'timeout', "sleep 60 & echo \$! > $pidfile; sleep 60", 5000 );
    my $grand   = _published_pid($pidfile);
    ok( $grand, 'timeout premise: the grandchild published its pid' );
    ok( _alive($grand), 'timeout premise: the grandchild stands before the deadline' );
    my $rc = _wait_supervisor($sup);
    is( $rc, 124, 'timeout: the supervisor returns 124' );
    ok( _gone_within( $grand, 5 ), 'timeout: the grandchild is gone, not orphaned' );
    ok( _alive($bystander), 'timeout: a foreign process is untouched' );
}

# --- Stop signal: the grandchild ends with the action ---------
{
    my $pidfile = File::Spec->catfile( $home, 'stop.pid' );
    my $sup     = _launch_supervisor( 'stop', "sleep 60 & echo \$! > $pidfile; sleep 60", 120_000 );
    my $grand   = _published_pid($pidfile);
    ok( $grand, 'stop premise: the grandchild published its pid' );
    ok( _alive($grand), 'stop premise: the grandchild stands before the stop' );
    kill 'TERM', $sup;
    my $rc = _wait_supervisor($sup);
    is( $rc, 0, 'stop: the supervisor returns 0, as the code stands' );
    ok( _gone_within( $grand, 5 ), 'stop: the grandchild is gone, not orphaned' );
}

# --- A TERM-resistant grandchild escalates to KILL ------------
# The shell child dies on the group TERM while the grandchild
# ignores it, so a teardown that escalates only while its direct
# child stands leaves the grandchild behind. The resistance is
# itself a premise: the test TERMs the grandchild first and
# reads it still standing.
{
    my $fixture = File::Spec->catfile( $home, 'resistant.pl' );
    open my $fh, '>', $fixture or die "Unable to write $fixture: $!";
    print {$fh} <<'FIXTURE';
use strict;
use warnings;
$SIG{TERM} = 'IGNORE';
open my $out, '>', $ARGV[0] or die $!;
print {$out} "$$\n";
close $out;
sleep 60;
FIXTURE
    close $fh;
    my $pidfile = File::Spec->catfile( $home, 'resistant.pid' );
    my $sup     = _launch_supervisor( 'resistant', qq{"$^X" "$fixture" "$pidfile" & sleep 60}, 6000 );
    my $grand   = _published_pid($pidfile);
    ok( $grand, 'resistant premise: the grandchild published its own pid' );
    kill 'TERM', $grand if $grand;
    _pause(0.5);
    ok( _alive($grand), 'resistant premise: a direct TERM leaves it standing' );
    my $rc = _wait_supervisor($sup);
    is( $rc, 124, 'resistant: the supervisor returns 124' );
    ok( _gone_within( $grand, 5 ), 'resistant: the teardown escalates and the grandchild is gone' );
}

# --- Normal exit leaves a background job, as ruled ------------
{
    my $pidfile = File::Spec->catfile( $home, 'normal.pid' );
    my $sup     = _launch_supervisor( 'normal', "sleep 60 & echo \$! > $pidfile; echo done", 120_000 );
    my $grand   = _published_pid($pidfile);
    ok( $grand, 'normal premise: the background job published its pid' );
    my $rc = _wait_supervisor($sup);
    is( $rc, 0, 'normal: the supervisor returns the command status' );
    _pause(0.5);
    ok( _alive($grand), 'normal: the background job is left running' );
    kill 'KILL', $grand if $grand;
}

ok( _alive($bystander), 'the bystander stands through every teardown' );
kill 'KILL', $bystander;

done_testing();

__END__

=head1 NAME

t/1165-issue520-actionrunner-grandchildren.t - issue 520 pins: ActionRunner POSIX teardown ends grandchildren on timeout and stop, and leaves a normal exit's background job

=head1 PURPOSE

Pins the background action supervisor's POSIX teardown against
real grandchildren: a compound command's background job ends
with the action on timeout and on a stop signal, a
TERM-resistant grandchild escalates to KILL, a foreign process
is never touched, and a normal exit leaves its background job
running as ruled.

=head1 WHY IT EXISTS

Teardown signalled the direct shell child only, under a comment
claiming POSIX commands exec directly and make no grandchild.
Every POSIX command runs as shell -c, so compound commands do
make grandchildren, and Robin's probe and Faye's
production-shape replication both read them orphaned at ppid 1
after timeout and stop, holding inherited handles, ports and
locks. Windows already killed the whole tree.

=head1 WHEN TO USE

Run it when changing ActionRunner's supervisor, its teardown,
the GoRoutine process group option, or the shell argv the
command rides on.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1165-issue520-actionrunner-grandchildren.t

Each case launches the supervisor the way the product does, a
detached subprocess in its own process group with the payload
as JSON, and the grandchild publishes its own pid into the
case's pidfile. Premises are asserted before each ending: the
pid published, the process standing, and for the resistant
case a direct TERM read as leaving it standing. The ending is
then judged by the supervisor's return code and the
grandchild's existence inside a bounded wait, with a bystander
process in the test's own group standing through every case.

=head1 WHAT USES IT

The issue 520 TDD cycle: these pins first, red at master on the
orphan cells, then the command child in its own process group
with group teardown, the neighbour set t/81, t/121 and t/252
whole beside, and the branch proof.

=head1 EXAMPLES

A background action runs sleep 60 in the background, publishes
that job's pid, and sleeps in the foreground under a five second
timeout: the supervisor returns 124 and the published process
is gone inside the bound, where at master it stood orphaned.

A grandchild that ignores TERM is TERMed directly by the test
and read still standing, then the timeout teardown ends it
anyway, because the escalation judges the group, not only the
direct child.

A command that starts a background job and exits cleanly leaves
that job running, pinned so the teardown fix cannot change a
command that daemonises on purpose.

Expected state: on the master this file was written against,
the timeout, stop and resistant orphan cells fail and every
premise, return code, bystander and normal exit cell passes.
Once the command child stands in its own process group and
teardown signals the group with escalation, the file passes in
full.

=cut
