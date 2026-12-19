use strict;
use warnings;

# Issue 527 pins: POSIX SSL backend teardown escalates.
#
# At master 5ce23b0f2 _stop_ssl_backend sent one TERM to one
# pid and waited without a bound, and the watchdog polled ten
# seconds after its TERM and exited either way. Replicated
# live: a TERM-resistant backend held the stopper inside the
# call for the whole observation window and returned only
# after an external KILL, and the watchdog logged
# backend_alive=1 and left the backend orphaned. The backend
# is spawned in its own process group (a Starman), so its
# workers rode on the master's forwarding alone.
#
# These pins stage the teardown in stopper subprocesses, so a
# hang reds a cell instead of hanging the suite: a normal
# child and a graceful TERM handler unchanged, a resistant
# backend and its resistant worker down bounded, a resistant
# backend sharing the caller's group killed without taking
# the caller, a dead and reaped pid a no-op, and the watchdog
# leaving no orphan. Windows is skipped by design: TERM and
# KILL there are both native termination over the Job Object
# tree, and this issue leaves Windows unchanged.

use FindBin qw($Bin);
use File::Spec;
use File::Temp qw(tempdir);
use Time::HiRes ();

use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::Web::Server ();

sub _spew {
    my ( $file, $content ) = @_;
    open my $fh, '>', $file or die "write $file: $!";
    print {$fh} $content;
    close $fh;
}

sub _slurp {
    my ($file) = @_;
    open my $fh, '<', $file or return '';
    local $/;
    my $content = <$fh>;
    close $fh;
    return defined $content ? $content : '';
}

sub _wait_file {
    my ( $file, $seconds ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        return 1 if -f $file && -s $file;
        select undef, undef, undef, 0.1;
    }
    return -f $file && -s $file ? 1 : 0;
}

# Staging is not the product. Build 1213, VM load 8-11:
# orphan tests 26-29 red while Windows, ARM and Mac passed.
# The suite waited a flat 20 s for stopper-pid, but that file
# stands behind three sequential Perl startups - stopper,
# backend, worker, each loading GoRoutine and Server - and
# the helpers themselves allow 40 s a stage. Under load the
# suite bound expired first, and 27-29 then judged pids that
# were never recorded: a premise cascade, not a teardown
# verdict. So staging waits on two clocks, the 479 shape: the
# original bound is now a no-activity bound, reset only when
# the helper tree truly moves (a pid joins or leaves, or CPU
# ticks advance), under a 180 s cap that never resets. A dead
# helper fails at the next sample, never at the bound. Off
# Linux there is no procfs tree to read, so a standing helper
# is the liveness evidence and the cap still binds. Product
# waits - result inside 25 s, death inside 5 s, grace clocks
# - are judgements and stay flat, untouched.
our $STAGING_WHY = '';

sub _tree_activity {
    my ($root) = @_;
    return undef if $^O ne 'linux';
    opendir my $dh, '/proc' or return undef;
    my ( %ppid, %cpu );
    for my $pid ( grep { /\A\d+\z/ } readdir $dh ) {
        my $stat = _slurp("/proc/$pid/stat");
        next if !length $stat;
        my $close = rindex $stat, ')';
        next if $close < 0;
        my @f = split ' ', substr( $stat, $close + 2 );
        next if @f < 13;
        $ppid{$pid} = $f[1];
        $cpu{$pid}  = $f[11] + $f[12];
    }
    closedir $dh;
    my %tree = ( $root => 1 );
    my $grew = 1;
    while ($grew) {
        $grew = 0;
        for my $pid ( keys %ppid ) {
            next if $tree{$pid} || !$tree{ $ppid{$pid} };
            $tree{$pid} = 1;
            $grew = 1;
        }
    }
    return join ',', map { "$_:" . ( $cpu{$_} // 0 ) } sort { $a <=> $b } keys %tree;
}

sub _wait_staging {
    my ( $file, $pid, $quiet ) = @_;
    my $start       = Time::HiRes::time();
    my $last_moved  = $start;
    my $fingerprint;
    my $next_sample = 0;
    while ( Time::HiRes::time() - $start < 180 ) {
        return 1 if -f $file && -s $file;
        if ( Time::HiRes::time() >= $next_sample ) {
            $next_sample = Time::HiRes::time() + 1;
            if ( $pid && !_alive($pid) ) {
                $STAGING_WHY = "helper $pid died before $file";
                return -f $file && -s $file ? 1 : 0;
            }
            my $now = _tree_activity($pid);
            if ( !defined $now ) {
                $last_moved = Time::HiRes::time();
            }
            elsif ( !defined $fingerprint || $now ne $fingerprint ) {
                $fingerprint = $now;
                $last_moved  = Time::HiRes::time();
            }
        }
        if ( Time::HiRes::time() - $last_moved > $quiet ) {
            $STAGING_WHY = "no tree activity for $quiet s waiting on $file";
            return 0;
        }
        select undef, undef, undef, 0.1;
    }
    $STAGING_WHY = "180 s staging cap waiting on $file";
    return -f $file && -s $file ? 1 : 0;
}

# This file re-invoked, for every staged process: no direct
# Perl fork anywhere (t/246), GoRoutine spawns throughout.
sub _self_command {
    return ( $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
        File::Spec->catfile( $Bin, '1167-issue527-ssl-backend-teardown.t' ), '--helper' );
}

# A backend, resistant or mixed. The resistant master never
# handles TERM; the mixed master takes TERM with a worker
# that never does, the combination the escalation names
# itself. The worker acknowledges readiness after installing
# IGNORE, and the master records both pids only then, so no
# cell leans on an unrecorded premise.
sub _spawn_backend {
    my ( $dir, $grouped, $with_worker, $kind ) = @_;
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ _self_command(), 'backend', $dir, $kind || 'resistant', $with_worker ? 1 : 0 ],
        $grouped ? { process_group => 1 } : {},
    );
    # Identity at spawn, readiness later (CodeRabbit
    # 4979704007): a backend dying before backend-pids must
    # still be named, or its TERM-IGNORE worker outlives the
    # suite holding a proof pipe.
    _spew( "$dir/backend-spawned", "backend=$pid\n" );
    die "backend never ready: $STAGING_WHY" if !_wait_staging( "$dir/backend-pids", $pid, 40 );
    return $pid;
}

# Hugo, the identity seam these pins name: start ticks are
# recorded for the backend at spawn and at watchdog start, in
# %SSL_BACKEND_IDENTITY, read by _ssl_backend_start_ticks. A
# standing process whose ticks differ from the record is a
# recycled stranger on every road - signal, stop helper and
# watchdog alike - and is never signalled; matching ticks are
# torn down; a leaderless group is still owed. A recycled pid
# cannot be staged from the kernel, so the pins seed the
# record: wrong ticks beside a standing leader is exactly
# what recycling leaves behind.
sub _seed_identity {
    my ( $dir, $pid, $wrong ) = @_;
    my $ticks = eval { Developer::Dashboard::Web::Server::_ssl_backend_start_ticks($pid) };
    _spew( "$dir/ticks", ( defined $ticks && length $ticks ? $ticks : 'missing' ) . "\n" );
    return if !defined $ticks || !length $ticks;
    no warnings 'once';
    $Developer::Dashboard::Web::Server::SSL_BACKEND_IDENTITY{$pid} =
      $wrong ? "not-$ticks" : $ticks;
    return;
}

# Helper modes: this file re-invoked as a stopper or a
# frontend, so the teardown under judgement runs in its own
# process and the suite only ever waits with a deadline.
if ( @ARGV && $ARGV[0] eq '--helper' ) {
    my ( undef, $mode, $dir ) = @ARGV;
    my @extra = @ARGV[ 3 .. $#ARGV ];
    if ( $mode eq 'worker' || $mode eq 'worker-newline' ) {
        $0 = "ws\nworker" if $mode eq 'worker-newline';
        $SIG{TERM} = 'IGNORE';
        _spew( "$dir/worker-ready", "ready\n" );
        sleep 1 while 1;
    }
    elsif ( $mode eq 'backend' ) {
        my ( $kind, $with_worker ) = @extra;
        $SIG{TERM} = 'IGNORE' if $kind eq 'resistant' || $kind eq 'fakezombie';
        $0 = "ws\nbackend" if $kind eq 'newline';
        if ( $kind =~ /\Afakezombie/ ) {

            # A name carrying a closing bracket, a Z and a
            # space: its procfs row reads "123 (a) Z b) R ...",
            # and a zombie check that lets a greedy match
            # backtrack to the bracket inside the name reads
            # this standing process as a corpse. The backend
            # records its own row, so the premise is judged
            # from the shape the kernel truly wrote, never
            # from the name this file asked for.
            $0 = 'a) Z b';
            _spew( "$dir/backend-stat", _slurp("/proc/$$/stat") );
        }
        my $worker = 0;
        if ($with_worker) {
            $worker = Developer::Dashboard::GoRoutine::spawn( [ _self_command(), $kind eq 'mixed-newline' ? 'worker-newline' : 'worker', $dir ], {} );
            _spew( "$dir/worker-spawned", "worker=$worker\n" );
            # Manufactured staging death: worker standing,
            # backend-pids never written.
            exit 0 if $kind eq 'die-after-worker';
            die "worker never ready: $STAGING_WHY" if !_wait_staging( "$dir/worker-ready", $worker, 40 );
        }
        _spew( "$dir/backend-pids",
            "backend=$$ worker=$worker backend_pgid=" . getpgrp(0)
              . " worker_pgid=" . ( $worker ? getpgrp($worker) : 0 ) . "\n" );
        sleep 1 while 1;
    }
    elsif ( $mode eq 'stop-group' || $mode eq 'stop-shared' ) {
        my $grouped = $mode eq 'stop-group';
        my $pid = _spawn_backend( $dir, $grouped, $grouped );
        _spew( "$dir/stopper-pid", "stopper=$$ stopper_pgid=" . getpgrp(0) . "\n" );
        die "suite never acknowledged the premises" if !_wait_file( "$dir/suite-ack", 60 );
        my $t0 = Time::HiRes::time();
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
        _spew( "$dir/result",
            sprintf "returned elapsed=%.2f stopper=%d\n", Time::HiRes::time() - $t0, $$ );
    }
    elsif ( $mode eq 'stop-mixed' ) {
        my $pid = _spawn_backend( $dir, 1, 1, 'mixed' );
        _spew( "$dir/stopper-pid", "stopper=$$ stopper_pgid=" . getpgrp(0) . "\n" );
        die "suite never acknowledged the premises" if !_wait_file( "$dir/suite-ack", 60 );
        my $t0 = Time::HiRes::time();
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
        _spew( "$dir/result",
            sprintf "returned elapsed=%.2f stopper=%d\n", Time::HiRes::time() - $t0, $$ );
    }
    elsif ( $mode eq 'stop-orphan' ) {

        # The leader dies and is reaped before the teardown is
        # called, its resistant worker standing in the group.
        my $pid = _spawn_backend( $dir, 1, 1, 'mixed' );
        kill 'KILL', $pid;
        Developer::Dashboard::GoRoutine::wait_process($pid);
        _spew( "$dir/stopper-pid", "stopper=$$ stopper_pgid=" . getpgrp(0) . "\n" );
        die "suite never acknowledged the premises" if !_wait_file( "$dir/suite-ack", 60 );
        my $t0 = Time::HiRes::time();
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
        _spew( "$dir/result",
            sprintf "returned elapsed=%.2f stopper=%d\n", Time::HiRes::time() - $t0, $$ );
    }
    elsif ( $mode eq 'stop-recycled' || $mode eq 'stop-reaped-orphan' ) {

        # Hugo L1: the caller's reaped set says our backend is
        # gone. A live leader standing at that id is by
        # construction a recycled stranger, never the backend;
        # only a leaderless group is still owed the teardown.
        my $pid;
        if ( $mode eq 'stop-recycled' ) {
            $pid = _spawn_backend( $dir, 1, 1 );
        }
        else {
            $pid = _spawn_backend( $dir, 1, 1, 'mixed' );
            kill 'KILL', $pid;
            Developer::Dashboard::GoRoutine::wait_process($pid);
        }
        _spew( "$dir/stopper-pid", "stopper=$$ stopper_pgid=" . getpgrp(0) . "\n" );
        die "suite never acknowledged the premises" if !_wait_file( "$dir/suite-ack", 60 );
        my $t0 = Time::HiRes::time();
        Developer::Dashboard::Web::Server::_stop_ssl_backend( $pid, { $pid => 1 } );
        _spew( "$dir/result",
            sprintf "returned elapsed=%.2f stopper=%d\n", Time::HiRes::time() - $t0, $$ );
    }
    elsif ( $mode eq 'stop-ticks-stranger' || $mode eq 'stop-ticks-match' ) {
        my $pid = _spawn_backend( $dir, 1, 1 );
        _seed_identity( $dir, $pid, $mode eq 'stop-ticks-stranger' );
        _spew( "$dir/stopper-pid", "stopper=$$ stopper_pgid=" . getpgrp(0) . "\n" );
        die "suite never acknowledged the premises" if !_wait_file( "$dir/suite-ack", 60 );
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
        _spew( "$dir/result", "returned\n" );
    }
    elsif ( $mode eq 'frontend-ticks' ) {
        $ENV{DEVELOPER_DASHBOARD_SSL_WATCHDOG_LOG} = "$dir/watchdog.log";
        my $pid = _spawn_backend( $dir, 1, 1 );
        _seed_identity( $dir, $pid, 1 );
        Developer::Dashboard::Web::Server::_start_ssl_backend_watchdog($pid);
        _spew( "$dir/frontend-done", "$$\n" );
    }
    elsif ( $mode eq 'stop-ticks-turn' ) {

        # Identity matched at TERM, turned stranger inside the
        # grace: exactly what a recycled leader leaves by the
        # time KILL is due. The alarm turns the record; the
        # standing leader must take no KILL.
        my $pid = _spawn_backend( $dir, 1, 1 );
        _seed_identity( $dir, $pid, 0 );
        _spew( "$dir/stopper-pid", "stopper=$$ stopper_pgid=" . getpgrp(0) . "\n" );
        die "suite never acknowledged the premises" if !_wait_file( "$dir/suite-ack", 60 );
        local $SIG{ALRM} = sub {
            no warnings 'once';
            $Developer::Dashboard::Web::Server::SSL_BACKEND_IDENTITY{$pid} = 'turned-stranger';
        };
        alarm 1;
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
        alarm 0;
        _spew( "$dir/result", "returned\n" );
    }
    elsif ( $mode eq 'frontend-normal' ) {
        $ENV{DEVELOPER_DASHBOARD_SSL_WATCHDOG_LOG} = "$dir/watchdog.log";
        my $pid = _spawn_backend( $dir, 1, 0, 'mixed' );
        Developer::Dashboard::Web::Server::_start_ssl_backend_watchdog($pid);
        _spew( "$dir/frontend-done", "$$\n" );
    }
    elsif ( $mode eq 'holder' || $mode eq 'holder-newline' ) {

        # A parent that never reaps: the bare container PID 1
        # shape. The backend it holds becomes a standing zombie
        # the moment it takes TERM.
        _spawn_backend( $dir, 1, 0, $mode eq 'holder-newline' ? 'newline' : 'mixed' );
        _spew( "$dir/holder-done", "$$\n" );
        sleep 1 while 1;
    }
    elsif ( $mode eq 'frontend-watch' ) {
        $ENV{DEVELOPER_DASHBOARD_SSL_WATCHDOG_LOG} = "$dir/watchdog.log";
        my ($pid) = _slurp("$dir/backend-pids") =~ /backend=(\d+)/;
        Developer::Dashboard::Web::Server::_start_ssl_backend_watchdog($pid);
        _spew( "$dir/frontend-done", "$$\n" );
    }
    elsif ( $mode eq 'stop-newline' ) {
        my $pid = _spawn_backend( $dir, 1, 1, 'mixed-newline' );
        _spew( "$dir/stopper-pid", "stopper=$$ stopper_pgid=" . getpgrp(0) . "\n" );
        die "suite never acknowledged the premises" if !_wait_file( "$dir/suite-ack", 60 );
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
        _spew( "$dir/result", "returned\n" );
    }
    elsif ( $mode eq 'stop-fakezombie' ) {
        my $pid = _spawn_backend( $dir, 1, 0, 'fakezombie' );
        _spew( "$dir/stopper-pid", "stopper=$$ stopper_pgid=" . getpgrp(0) . "\n" );
        die "suite never acknowledged the premises" if !_wait_file( "$dir/suite-ack", 60 );
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
        _spew( "$dir/result", "returned\n" );
    }
    elsif ( $mode eq 'frontend-fakezombie' ) {

        # Ungrouped on purpose: the backend shares the
        # frontend group, so no group census stands behind
        # the exited check and the watcher judges the
        # standing backend by that check alone.
        $ENV{DEVELOPER_DASHBOARD_SSL_WATCHDOG_LOG} = "$dir/watchdog.log";
        my $pid = _spawn_backend( $dir, 0, 0, 'fakezombie' );
        Developer::Dashboard::Web::Server::_start_ssl_backend_watchdog($pid);
        _spew( "$dir/frontend-done", "$$\n" );
    }
    elsif ( $mode eq 'holder-fakezombie' ) {
        _spawn_backend( $dir, 1, 0, 'fakezombie-corpse' );
        _spew( "$dir/holder-done", "$$\n" );
        sleep 1 while 1;
    }
    elsif ( $mode eq 'frontend' ) {
        $ENV{DEVELOPER_DASHBOARD_SSL_WATCHDOG_LOG} = "$dir/watchdog.log";
        my $pid = _spawn_backend( $dir, 1, 1 );
        Developer::Dashboard::Web::Server::_start_ssl_backend_watchdog($pid);
        _spew( "$dir/frontend-done", "$$\n" );

        # Exit at once: the frontend disappearing is the trigger.
    }

    elsif ( $mode eq 'stop-dstate' || $mode eq 'stop-group-survivor' ) {

        # Hostile read, issue 527: after KILL the helper called
        # unbounded wait_process, so a D-state backend hung stop
        # forever, and group death after KILL was never confirmed.
        # Contract: TERM grace 5 s (ticket), KILL, then confirm
        # death inside 5 s - the watchdog's kill bound - polling
        # exited and group; reap only what is seen exited (or bound
        # the wait itself); a survivor is warned loudly by pid, and
        # the call returns. Never an unbounded wait, never silent
        # success beside a survivor.
        # D-state cannot be staged from userland, so its two
        # observable facts are staged exactly: the backend never
        # reads exited, and a blocking wait on it blocks. The wait
        # stub sleeps, so an alarm-bounded wait still passes.
        # Group survivor: leader truly reaped, group never reads
        # down. Warnings are captured, not inherited stderr.
        my $pid = $mode eq 'stop-dstate'
          ? _spawn_backend( $dir, 1, 0 )
          : _spawn_backend( $dir, 1, 1, 'mixed' );
        $SIG{__WARN__} = sub {
            open my $fh, '>>', "$dir/warnings" or return;
            print {$fh} @_;
            close $fh;
        };
        if ( $mode eq 'stop-dstate' ) {
            no warnings 'redefine';
            *Developer::Dashboard::Web::Server::_ssl_backend_exited = sub {0};
            *Developer::Dashboard::GoRoutine::wait_process = sub {
                _spew( "$dir/blocking-wait", "waited on $_[0]\n" );
                sleep 60;
                return 0;
            };
        }
        else {
            no warnings 'redefine';
            *Developer::Dashboard::Web::Server::_ssl_backend_group_running =
              sub { $_[0] ? 1 : 0 };
        }
        _spew( "$dir/stopper-pid", "stopper=$$ stopper_pgid=" . getpgrp(0) . "\n" );
        die "suite never acknowledged the premises" if !_wait_file( "$dir/suite-ack", 60 );
        my $t0 = Time::HiRes::time();
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
        _spew( "$dir/result",
            sprintf "returned elapsed=%.2f stopper=%d\n", Time::HiRes::time() - $t0, $$ );
    }
    elsif ( $mode eq 'stop-wall-frozen' ) {

        # CodeRabbit 4979703964: deadlines on the wall clock.
        # The system clock cannot be stepped in a test, so the
        # wall clock the code reads is frozen: a backward step
        # that never recovers inside the call. Wall deadlines
        # never expire; monotonic ones return in grace plus
        # confirm. Premise is the stub installed and read back
        # before the call, never a call count - after the fix
        # deadline reads of the wall may be zero, for the right
        # reason. Log timestamps stay wall, not judged here.
        my $pid = _spawn_backend( $dir, 1, 0 );
        my $frozen = 1_700_000_000;
        {
            no warnings 'redefine';
            *Developer::Dashboard::Web::Server::time = sub () {$frozen};
        }
        my $first  = Developer::Dashboard::Web::Server::time();
        my $second = Developer::Dashboard::Web::Server::time();
        _spew( "$dir/wall-stub", "first=$first second=$second frozen=$frozen\n" );
        _spew( "$dir/stopper-pid", "stopper=$$ stopper_pgid=" . getpgrp(0) . "\n" );
        die "suite never acknowledged the premises" if !_wait_file( "$dir/suite-ack", 60 );
        my $t0 = Time::HiRes::time();
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
        _spew( "$dir/result",
            sprintf "returned elapsed=%.2f stopper=%d\n", Time::HiRes::time() - $t0, $$ );
    }
    elsif ( $mode eq 'stop-census-emfile' ) {

        # CodeRabbit 4979703975, probe-proven: opendir held
        # while every stat is opened, failures skipped, and an
        # empty census reads group absent. One descriptor free
        # is the whole case - the directory takes it, every
        # stat fails EMFILE, the reaped leader ends the grace
        # and no KILL is sent to the resistant worker.
        # Contract: close the directory before the stat opens,
        # and an incomplete census (non-ENOENT failure or an
        # unparseable row while kill 0 answers) is inconclusive,
        # never absent. ENOENT races stay ordinary, or zombie
        # groups warn falsely - the standing zombie cells hold
        # that. Descriptor exhaustion lives in this stopper
        # only, never the suite.
        my $pid = _spawn_backend( $dir, 1, 1, 'mixed' );
        _spew( "$dir/stopper-pid", "stopper=$$ stopper_pgid=" . getpgrp(0) . "\n" );
        die "suite never acknowledged the premises" if !_wait_file( "$dir/suite-ack", 60 );
        my @held;
        my $errno = 0;
        while ( @held < 300_000 ) {
            open my $fh, '<', '/dev/null' or do { $errno = $! + 0; last };
            push @held, $fh;
        }
        my $filled = scalar @held;
        close pop @held if @held;
        my $probe;
        my $one_free = open( $probe, '<', '/dev/null' ) ? 1 : 0;
        close $probe if $one_free;
        _spew( "$dir/census-premise",
            "filled=$filled errno=$errno one_free=$one_free group="
              . ( kill( 0, -$pid ) ? 1 : 0 ) . "\n" );
        my $t0 = Time::HiRes::time();
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
        my $elapsed = Time::HiRes::time() - $t0;

        # No close sweep: exit is the next thing this helper
        # does, and closing held handles was pure cost inside
        # the judged window (ARM 123/124). One descriptor is
        # still free for the result.
        _spew( "$dir/result", sprintf "returned elapsed=%.2f stopper=%d\n", $elapsed, $$ );
    }
    elsif ( $mode eq 'stop-reap-retry' ) {

        # CodeRabbit 4979703983: a survivor at the confirm
        # bound was marked reaped unconditionally, so final
        # cleanup after the signal handler was a no-op. First
        # call: backend never reads exited, warned, bounded,
        # NOT marked. Then it truly reads exited (the KILL
        # landed) and a second call reaps and marks it. Cost
        # named: a still-wedged backend pays grace plus confirm
        # per call, about 20 s and two warnings across handler
        # and final cleanup - bounded each time, Ryan's ruling
        # knowingly. A stranger is re-judged first on retry.
        my $pid = _spawn_backend( $dir, 1, 0 );
        $SIG{__WARN__} = sub {
            open my $fh, '>>', "$dir/warnings" or return;
            print {$fh} @_;
            close $fh;
        };
        my $real_exited = \&Developer::Dashboard::Web::Server::_ssl_backend_exited;
        {
            no warnings 'redefine';
            *Developer::Dashboard::Web::Server::_ssl_backend_exited = sub {0};
        }
        _spew( "$dir/stopper-pid", "stopper=$$ stopper_pgid=" . getpgrp(0) . "\n" );
        die "suite never acknowledged the premises" if !_wait_file( "$dir/suite-ack", 60 );
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
        no warnings 'once';
        my $first_marked = $Developer::Dashboard::Web::Server::SSL_BACKEND_REAPED{$pid} ? 1 : 0;
        {
            no warnings 'redefine';
            *Developer::Dashboard::Web::Server::_ssl_backend_exited = $real_exited;
        }
        my $t0 = Time::HiRes::time();
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
        my $second = Time::HiRes::time() - $t0;
        my $second_marked = $Developer::Dashboard::Web::Server::SSL_BACKEND_REAPED{$pid} ? 1 : 0;
        _spew( "$dir/result",
            sprintf "returned first_marked=%d second_marked=%d second_elapsed=%.2f\n",
            $first_marked, $second_marked, $second );
    }

    exit 0;
}

use Test::More;

plan skip_all => 'POSIX teardown escalation; Windows termination is native and unchanged'
  if $^O eq 'MSWin32';

sub _alive {
    my ($pid) = @_;
    return 0 if !$pid;
    return 0 if !kill 0, $pid;
    if ( open my $fh, '<', "/proc/$pid/stat" ) {

        # The whole record, state after the last closing
        # bracket: a newline in the process name must not hide
        # a zombie from the judge, as it hid the live worker
        # from the census. The bracket is found, never matched
        # for: a greedy pattern backtracks to a bracket inside
        # a name like "a) Z b" and reads a standing process as
        # a corpse, the fault the fakezombie cells pin.
        local $/;
        my $stat = <$fh>;
        close $fh;
        if ( defined $stat ) {
            my $close = rindex $stat, ')';
            return 0 if $close >= 0 && substr( $stat, $close + 2, 1 ) eq 'Z';
        }
    }
    return 1;
}

sub _wait_dead {
    my ( $pid, $seconds ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        return 1 if !_alive($pid);
        select undef, undef, undef, 0.1;
    }
    return _alive($pid) ? 0 : 1;
}

sub _pids {
    my ($dir) = @_;
    my $text = _slurp("$dir/backend-pids");
    my ($backend) = $text =~ /backend=(\d+)/;
    my ($worker)  = $text =~ /worker=(\d+)/;
    ($backend) = _slurp("$dir/backend-spawned") =~ /backend=(\d+)/
      if !$backend;
    ($worker) = _slurp("$dir/worker-spawned") =~ /worker=(\d+)/
      if !$worker;
    return ( $backend || 0, $worker || 0 );
}

# Name and state from one procfs row, split at the last
# closing bracket: the name may carry brackets, spaces and
# newlines of its own, the fields after it never do.
sub _stat_name_state {
    my ($stat) = @_;
    return ( '', '' ) if !defined $stat || !length $stat;
    my $open  = index $stat, '(';
    my $close = rindex $stat, ')';
    return ( '', '' ) if $open < 0 || $close <= $open;
    return ( substr( $stat, $open + 1, $close - $open - 1 ),
        substr( $stat, $close + 2, 1 ) );
}

sub _cleanup {
    my (@pids) = @_;
    kill 'KILL', $_ for grep { $_ && _alive($_) } @pids;
}

# The stopper stands in its own process group, so even a
# teardown that wrongly signals the caller's group can take
# only the stopper, never this suite.
sub _run_helper {
    my ( $mode, $dir, $wrapper ) = @_;
    return Developer::Dashboard::GoRoutine::spawn(
        [ @{ $wrapper || [] },
          $^X, "-I$Bin/../lib", "-I$Bin/../blib/lib", "-I$Bin/../blib/arch",
          File::Spec->catfile( $Bin, '1167-issue527-ssl-backend-teardown.t' ),
          '--helper', $mode, $dir ],
        { process_group => 1 },
    );
}

# Control: a normal child stops at once, no grace burned.
# Every in-process child here stands in its own process
# group, so even an unverified group signal can reach only
# the child, never this suite or its harness; the shared
# cell below carries the verification judgement itself.
{
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'sleep 60' ], { process_group => 1 } );
    ok( _alive($pid), 'control premise: the normal child stands' );
    my $t0 = Time::HiRes::time();
    Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
    my $elapsed = Time::HiRes::time() - $t0;
    ok( !_alive($pid), 'control: the normal child is down' );
    cmp_ok( $elapsed, '<', 4, 'control: a child that takes TERM burns no grace' );
}

# Graceful: a backend that handles TERM and needs a moment
# to finish is allowed to finish, not killed under it.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $program = q{
        $SIG{TERM} = sub {
            open my $fh, '>', $ARGV[0] or die $!;
            print {$fh} "term handled\n";
            close $fh;
            sleep 1;
            open my $done, '>', $ARGV[2] or die $!;
            print {$done} "finished\n";
            close $done;
            exit 0;
        };
        open my $ready, '>', $ARGV[1] or die $!;
        print {$ready} "ready\n";
        close $ready;
        sleep 1 while 1;
    };
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', $program, "$dir/term", "$dir/ready", "$dir/finished" ],
        { process_group => 1 } );
    ok( _wait_staging( "$dir/ready", $pid, 15 ), 'graceful premise: the handler stands' );
    Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
    ok( !_alive($pid), 'graceful: the backend is down' );
    is( _slurp("$dir/term"), "term handled\n",
        'graceful: TERM was handled by the backend itself' );
    is( _slurp("$dir/finished"), "finished\n",
        'graceful: the backend finished its own shutdown, no KILL under it' );
}

# The grouped resistant backend and its worker: bounded,
# both down, the stopper unharmed.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-group', $dir );
    ok( _wait_staging( "$dir/backend-pids", $stopper, 20 ), 'group premise: backend and worker stand' );
    my ( $backend, $worker ) = _pids($dir);
    ok( $backend && $worker && _alive($backend) && _alive($worker),
        'group premise: both pids are live and recorded' );
    _wait_staging( "$dir/stopper-pid", $stopper, 10 );
    my $record = _slurp("$dir/backend-pids") . _slurp("$dir/stopper-pid");
    my ($backend_pgid) = $record =~ /backend_pgid=(\d+)/;
    my ($worker_pgid)  = $record =~ /worker_pgid=(\d+)/;
    my ($stopper_pgid) = $record =~ /stopper_pgid=(\d+)/;
    is( $backend_pgid, $backend, 'group premise: the backend leads its own group' );
    is( $worker_pgid,  $backend, 'group premise: the worker stands in that group' );
    ok( $stopper_pgid && $stopper_pgid != $backend,
        'group premise: the stopper stands outside it' );
    _spew( "$dir/suite-ack", "premises judged\n" );
    my $returned = _wait_file( "$dir/result", 25 );
    ok( $returned, 'group: _stop_ssl_backend returns, it does not hang' )
      or diag('no result inside 25 s; the teardown is still standing');
    my ($elapsed) = _slurp("$dir/result") =~ /elapsed=([0-9.]+)/;
    cmp_ok( $elapsed || 999, '<', 20, 'group: the teardown is bounded' );
    ok( _wait_dead( $backend, 5 ), 'group: the resistant backend is down' );
    ok( _wait_dead( $worker, 5 ),  'group: its resistant worker is down with it' );
    _cleanup( $backend, $worker, $stopper );
}

# A resistant backend sharing the caller's group: the
# escalation must verify the group before it signals one,
# so the backend dies and the caller stands to report it.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-shared', $dir );
    ok( _wait_staging( "$dir/backend-pids", $stopper, 20 ), 'shared premise: the backend stands' );
    my ($backend) = _pids($dir);
    _wait_staging( "$dir/stopper-pid", $stopper, 10 );
    my $record = _slurp("$dir/backend-pids") . _slurp("$dir/stopper-pid");
    my ($backend_pgid) = $record =~ /backend_pgid=(\d+)/;
    my ($stopper_pgid) = $record =~ /stopper_pgid=(\d+)/;
    ok( $backend_pgid && $stopper_pgid && $backend_pgid == $stopper_pgid,
        'shared premise: the backend truly shares the caller group' );
    _spew( "$dir/suite-ack", "premises judged\n" );
    my $returned = _wait_file( "$dir/result", 25 );
    ok( $returned,
        'shared: the caller stands and reports the teardown, its group was never signalled' )
      or diag('no result inside 25 s; hung, or the caller was taken with its group');
    ok( _wait_dead( $backend, 5 ), 'shared: the resistant backend is down' );
    _cleanup( $backend, $stopper );
}

# The mixed group: the master takes TERM, the worker never
# does. The reaped master must not end the teardown while
# the worker stands in the verified group.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-mixed', $dir );
    ok( _wait_staging( "$dir/backend-pids", $stopper, 20 ), 'mixed premise: master and worker stand' );
    my ( $backend, $worker ) = _pids($dir);
    ok( $backend && $worker && _alive($backend) && _alive($worker),
        'mixed premise: both pids are live and recorded' );
    _spew( "$dir/suite-ack", "premises judged\n" );
    ok( _wait_file( "$dir/result", 25 ), 'mixed: the teardown returns' );
    ok( _wait_dead( $backend, 5 ), 'mixed: the master that took TERM is down' );
    ok( _wait_dead( $worker, 5 ),
        'mixed: the resistant worker is down too, the reap did not end it early' );
    _cleanup( $backend, $worker, $stopper );
}

# The reaped leader: the master died and was reaped before
# the teardown, its resistant worker standing in the group
# the master led. The group teardown is still owed.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-orphan', $dir );
    ok( _wait_staging( "$dir/stopper-pid", $stopper, 20 ), 'orphan premise: the leader was reaped' )
      or diag($STAGING_WHY);
    my ( $backend, $worker ) = _pids($dir);
    my $record = _slurp("$dir/backend-pids");
    my ($worker_pgid) = $record =~ /worker_pgid=(\d+)/;
    ok( $backend && !_alive($backend), 'orphan premise: the leader is gone' );
    ok( $worker && _alive($worker),    'orphan premise: its worker stands' );
    is( $worker_pgid, $backend, 'orphan premise: in the group the leader led' );
    _spew( "$dir/suite-ack", "premises judged\n" );
    ok( _wait_file( "$dir/result", 25 ), 'orphan: the teardown returns' );
    ok( _wait_dead( $worker, 5 ),
        'orphan: the worker is down, a gone leader does not end the teardown' );
    _cleanup( $backend, $worker, $stopper );
}

# Hugo L1, the recycled id: the reaped set says our backend
# is gone, so the live leader at that id is a stranger. It
# and its worker must stand untouched.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-recycled', $dir );
    ok( _wait_staging( "$dir/stopper-pid", $stopper, 20 ), 'recycled premise: a live leader stands at the id' );
    my ( $backend, $worker ) = _pids($dir);
    ok( $backend && _alive($backend) && $worker && _alive($worker),
        'recycled premise: leader and worker live and recorded' );
    _spew( "$dir/suite-ack", "premises judged\n" );
    ok( _wait_file( "$dir/result", 25 ), 'recycled: the teardown returns' );
    ok( _alive($backend), 'recycled: the live leader at a reaped id is never signalled' );
    ok( _alive($worker),  'recycled: its worker stands with it' );
    _cleanup( $backend, $worker, $stopper );
}

# Hugo L1, the other half: a leaderless group under a reaped
# id is still owed the teardown.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-reaped-orphan', $dir );
    ok( _wait_staging( "$dir/stopper-pid", $stopper, 20 ), 'reaped orphan premise: the leader was reaped' );
    my ( $backend, $worker ) = _pids($dir);
    ok( $backend && !_alive($backend) && $worker && _alive($worker),
        'reaped orphan premise: leader gone, worker standing' );
    _spew( "$dir/suite-ack", "premises judged\n" );
    ok( _wait_file( "$dir/result", 25 ), 'reaped orphan: the teardown returns' );
    ok( _wait_dead( $worker, 5 ), 'reaped orphan: the leaderless group is brought down' );
    _cleanup( $backend, $worker, $stopper );
}

# Identity ticks: wrong ticks beside a standing leader, the
# stop helper road; matching ticks torn down; wrong ticks in
# the watchdog road.
for my $arm (qw(stop-ticks-stranger stop-ticks-match)) {
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( $arm, $dir );
    ok( _wait_staging( "$dir/stopper-pid", $stopper, 20 ), "$arm premise: the leader stands" );
    my ( $backend, $worker ) = _pids($dir);
    ok( $backend && _alive($backend) && $worker && _alive($worker),
        "$arm premise: leader and worker live" );
    unlike( _slurp("$dir/ticks"), qr/missing/,
        "$arm premise: start ticks are read for a standing backend" );
    _spew( "$dir/suite-ack", "premises judged\n" );
    ok( _wait_file( "$dir/result", 25 ), "$arm: the teardown returns" );
    if ( $arm =~ /stranger/ ) {
        ok( _alive($backend) && _alive($worker),
            'ticks: a leader whose ticks differ from the record is never signalled' );
    }
    else {
        ok( _wait_dead( $backend, 5 ) && _wait_dead( $worker, 5 ),
            'ticks: matching ticks are torn down with the group' );
    }
    _cleanup( $backend, $worker, $stopper );
}
{
    my $dir = tempdir( CLEANUP => 1 );
    my $frontend = _run_helper( 'frontend-ticks', $dir );
    ok( _wait_staging( "$dir/frontend-done", $frontend, 20 ), 'watchdog ticks premise: the frontend left' );
    my ( $backend, $worker ) = _pids($dir);
    unlike( _slurp("$dir/ticks"), qr/missing/,
        'watchdog ticks premise: start ticks were read' );
    Time::HiRes::sleep(9);
    ok( $backend && _alive($backend) && $worker && _alive($worker),
        'ticks: the watchdog never signals a leader whose ticks differ from its record' );
    _cleanup( $backend, $worker, $frontend );
}

# A dead and reaped pid is a no-op, never a signal at
# whatever the pid may mean by now.
{
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'exit 0' ], { process_group => 1 } );
    Developer::Dashboard::GoRoutine::wait_process($pid);
    my $t0 = Time::HiRes::time();
    my $ok = eval { Developer::Dashboard::Web::Server::_stop_ssl_backend($pid); 1 };
    ok( $ok, 'reaped: stopping a dead and reaped pid does not die' ) or diag($@);
    cmp_ok( Time::HiRes::time() - $t0, '<', 4, 'reaped: and it burns no grace' );
}

# The watchdog: the frontend disappears, and no orphan
# stands - not the backend, not its worker.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $frontend = _run_helper( 'frontend', $dir );
    ok( _wait_staging( "$dir/frontend-done", $frontend, 20 ), 'watchdog premise: the frontend stood and left' );
    my ( $backend, $worker ) = _pids($dir);
    ok( $backend && $worker, 'watchdog premise: backend and worker recorded' );
    ok( _wait_dead( $backend, 25 ), 'watchdog: the resistant backend is not orphaned' );
    ok( _wait_dead( $worker, 5 ),   'watchdog: its worker is down with it' );
    _cleanup( $backend, $worker );
}

# The watchdog and a normal backend: TERM is taken at once,
# and the watcher must not burn the grace over a backend
# already gone. Judged by its own exiting line, inside four
# seconds of the frontend leaving - the grace is five.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $frontend = _run_helper( 'frontend-normal', $dir );
    ok( _wait_staging( "$dir/frontend-done", $frontend, 20 ), 'watchdog normal premise: the frontend left' );
    my $t0 = Time::HiRes::time();
    my ($backend) = _pids($dir);
    my $exiting = 0;
    while ( Time::HiRes::time() - $t0 < 4 ) {
        if ( _slurp("$dir/watchdog.log") =~ /watcher exiting/ ) { $exiting = 1; last }
        Time::HiRes::sleep(0.1);
    }
    ok( $exiting, 'watchdog: a backend that takes TERM burns no grace, the watcher exits inside four seconds' )
      or diag 'watchdog log: ' . _slurp("$dir/watchdog.log");
    ok( $backend && _wait_dead( $backend, 5 ), 'watchdog normal: the backend is down' );
    _cleanup($backend);
}

# Identity rechecked before KILL, and the watchdog log
# telling the truth after it.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-ticks-turn', $dir );
    ok( _wait_staging( "$dir/stopper-pid", $stopper, 20 ), 'ticks turn premise: the leader stands' );
    my ( $backend, $worker ) = _pids($dir);
    _spew( "$dir/suite-ack", "premises judged\n" );
    ok( _wait_file( "$dir/result", 25 ), 'ticks turn: the teardown returns' );
    ok( $backend && _alive($backend),
        'ticks: identity is rechecked before KILL, a leader turned stranger in the grace takes none' );
    _cleanup( $backend, $worker, $stopper );
}
{
    my $dir = tempdir( CLEANUP => 1 );
    my $frontend = _run_helper( 'frontend', $dir );
    ok( _wait_staging( "$dir/frontend-done", $frontend, 20 ), 'watchdog log premise: the frontend left' );
    my ( $backend, $worker ) = _pids($dir);
    my $line = '';
    my $deadline = Time::HiRes::time() + 25;
    while ( Time::HiRes::time() < $deadline ) {
        ($line) = _slurp("$dir/watchdog.log") =~ /(watcher exiting.*)/;
        last if $line;
        Time::HiRes::sleep(0.1);
    }
    like( $line // '', qr/backend_alive=0/,
        'watchdog: the exiting line waits for the kill to land and tells the truth' );
    _cleanup( $backend, $worker );
}

# The no-reaper container: the backend's parent never reaps,
# so TERM leaves a standing zombie no sibling can collect.
# The watcher must read it as exited, burn no grace, and log
# the truth - gate containers run bare docker without init.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $holder = _run_helper( 'holder', $dir );
    ok( _wait_staging( "$dir/holder-done", $holder, 20 ), 'zombie premise: the unreaping holder stands' );
    my $frontend = _run_helper( 'frontend-watch', $dir );
    ok( _wait_staging( "$dir/frontend-done", $frontend, 20 ), 'zombie premise: the frontend left' );
    my $t0 = Time::HiRes::time();
    my ($backend) = _pids($dir);
    my $line = '';
    while ( Time::HiRes::time() - $t0 < 4 ) {
        ($line) = _slurp("$dir/watchdog.log") =~ /(watcher exiting.*)/;
        last if $line;
        Time::HiRes::sleep(0.1);
    }
    ok( $line, 'zombie: the watcher reads an unreaped backend as exited and burns no grace' )
      or diag 'watchdog log: ' . _slurp("$dir/watchdog.log");
    like( $line // '', qr/backend_alive=0/, 'zombie: and logs it dead, not alive' );
    _cleanup( $backend, $holder );
}

# A live worker whose process name carries a newline: the
# census may skip its procfs row, but the group is not stopped
# while it stands. Linux shape; elsewhere it skips by name.
SKIP: {
    skip 'newline process names are a procfs shape', 3 if $^O ne 'linux';
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-newline', $dir );
    ok( _wait_staging( "$dir/stopper-pid", $stopper, 40 ), 'newline premise: master and worker stand' );
    my ( $backend, $worker ) = _pids($dir);
    _spew( "$dir/suite-ack", "premises judged\n" );
    ok( _wait_file( "$dir/result", 40 ), 'newline: the teardown returns' );
    ok( $worker && _wait_dead( $worker, 5 ),
        'newline: a live worker the census cannot parse does not survive the teardown' );
    _cleanup( $backend, $worker, $stopper );
}

# The unreaped newline corpse: holder parentage guarantees
# no reap, the name carries a newline, and the state is
# recorded Z before the judge is believed.
SKIP: {
    skip 'newline process names are a procfs shape', 5 if $^O ne 'linux';
    my $dir = tempdir( CLEANUP => 1 );
    my $holder = _run_helper( 'holder-newline', $dir );
    ok( _wait_staging( "$dir/holder-done", $holder, 40 ), 'newline zombie premise: the holder stands' );
    my $frontend = _run_helper( 'frontend-watch', $dir );
    ok( _wait_staging( "$dir/frontend-done", $frontend, 40 ), 'newline zombie premise: the frontend left' );
    my $t0 = Time::HiRes::time();
    my ($backend) = _pids($dir);
    my $line = '';
    while ( Time::HiRes::time() - $t0 < 4 ) {
        ($line) = _slurp("$dir/watchdog.log") =~ /(watcher exiting.*)/;
        last if $line;
        Time::HiRes::sleep(0.1);
    }
    my $stat = $backend ? _slurp("/proc/$backend/stat") : '';
    like( $stat, qr/.*\) Z /s,
        'newline zombie premise: state Z recorded, the corpse truly unreaped' );
    ok( $line, 'newline zombie: the watcher burns no grace over it' )
      or diag 'watchdog log: ' . _slurp("$dir/watchdog.log");
    like( $line // '', qr/backend_alive=0/, 'newline zombie: and logs it dead' );
    _cleanup( $backend, $holder );
}

# A standing process whose name carries a closing bracket, a
# Z and a space. Its row reads "123 (a) Z b) R ...": an exited
# check that matches for a bracket and a Z lets the greedy
# match backtrack to the bracket inside the name and reads a
# live, TERM-resistant backend as a corpse. On the stop road
# that verdict waits on a child that will never exit; on the
# watchdog road, with no group behind it, it leaves the
# backend orphaned and logs it dead. The state stands after
# the last closing bracket, and only there. Linux shape;
# elsewhere it skips by name.
SKIP: {
    skip 'bracket process names are a procfs shape', 5 if $^O ne 'linux';
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-fakezombie', $dir );
    ok( _wait_staging( "$dir/stopper-pid", $stopper, 40 ), 'fakezombie premise: the backend stands' );
    my ($backend) = _pids($dir);
    my ( $name, $state ) = _stat_name_state( _slurp("$dir/backend-stat") );
    is( $name, 'a) Z b',
        'fakezombie premise: the kernel row truly carries the bracket and Z in the name' );
    ok( $state ne 'Z' && $backend && _alive($backend),
        'fakezombie premise: and the process is standing, its real state is not Z' );
    _spew( "$dir/suite-ack", "premises judged\n" );
    ok( _wait_file( "$dir/result", 20 ),
        'fakezombie: the teardown returns, it never waits on a corpse that stands' )
      or diag('no result inside 20 s; the stopper is waiting on a live child read as exited');
    ok( $backend && _wait_dead( $backend, 5 ),
        'fakezombie: the resistant backend is down, its name bought it nothing' );
    _cleanup( $backend, $stopper );
}
SKIP: {
    skip 'bracket process names are a procfs shape', 4 if $^O ne 'linux';
    my $dir = tempdir( CLEANUP => 1 );
    my $frontend = _run_helper( 'frontend-fakezombie', $dir );
    ok( _wait_staging( "$dir/frontend-done", $frontend, 40 ), 'watchdog fakezombie premise: the frontend left' );
    my ($backend) = _pids($dir);
    my ( $name, $state ) = _stat_name_state( _slurp("$dir/backend-stat") );
    is( $name, 'a) Z b',
        'watchdog fakezombie premise: the kernel row carries the bracket and Z in the name' );
    isnt( $state, 'Z', 'watchdog fakezombie premise: the recorded state is not Z' );
    ok( $backend && _wait_dead( $backend, 25 ),
        'watchdog fakezombie: the resistant backend is not orphaned under a corpse name' )
      or diag 'watchdog log: ' . _slurp("$dir/watchdog.log");
    _cleanup($backend);
}

# The twin control: a true corpse under the same name. The
# holder never reaps, the recorded state after the last
# bracket is Z, and the watcher must still read it exited at
# once - a fix that stops believing the state field reds here.
SKIP: {
    skip 'bracket process names are a procfs shape', 5 if $^O ne 'linux';
    my $dir = tempdir( CLEANUP => 1 );
    my $holder = _run_helper( 'holder-fakezombie', $dir );
    ok( _wait_staging( "$dir/holder-done", $holder, 40 ), 'bracket zombie premise: the holder stands' );
    my $frontend = _run_helper( 'frontend-watch', $dir );
    ok( _wait_staging( "$dir/frontend-done", $frontend, 40 ), 'bracket zombie premise: the frontend left' );
    my $t0 = Time::HiRes::time();
    my ($backend) = _pids($dir);
    my $line = '';
    while ( Time::HiRes::time() - $t0 < 4 ) {
        ($line) = _slurp("$dir/watchdog.log") =~ /(watcher exiting.*)/;
        last if $line;
        select undef, undef, undef, 0.1;
    }
    my ( $name, $state ) = _stat_name_state( $backend ? _slurp("/proc/$backend/stat") : '' );
    ok( $name eq 'a) Z b' && $state eq 'Z',
        'bracket zombie premise: state Z after the last bracket, the corpse truly unreaped' );
    ok( $line, 'bracket zombie: the watcher burns no grace over it' )
      or diag 'watchdog log: ' . _slurp("$dir/watchdog.log");
    like( $line // '', qr/backend_alive=0/, 'bracket zombie: and logs it dead' );
    _cleanup( $backend, $holder );
}

# D-state after KILL: bounded return, loud survivor.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-dstate', $dir );
    ok( _wait_staging( "$dir/backend-pids", $stopper, 20 ), 'dstate premise: resistant backend stands' );
    my ($backend) = _pids($dir);
    ok( $backend && _alive($backend), 'dstate premise: live and recorded' );
    _wait_staging( "$dir/stopper-pid", $stopper, 10 );
    _spew( "$dir/suite-ack", "premises judged\n" );
    my $returned = _wait_file( "$dir/result", 25 );
    ok( $returned, 'dstate: stop returns bounded after KILL, never hangs in the wait' )
      or diag( 'no result in 25 s; blocking wait: ' . _slurp("$dir/blocking-wait") );
    my ($elapsed) = _slurp("$dir/result") =~ /elapsed=([0-9.]+)/;
    cmp_ok( $elapsed || 999, '<', 20, 'dstate: grace plus confirm, no more' );
    like( _slurp("$dir/warnings"), qr/\Q$backend\E/,
        'dstate: the survivor is warned loudly by pid, not silent success' );
    _cleanup( $backend, $stopper );
}

# Group never down after KILL: confirmed, loud, bounded.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-group-survivor', $dir );
    ok( _wait_staging( "$dir/backend-pids", $stopper, 20 ), 'survivor premise: master and worker stand' );
    my ( $backend, $worker ) = _pids($dir);
    ok( $backend && $worker && _alive($backend) && _alive($worker),
        'survivor premise: both live' );
    _wait_staging( "$dir/stopper-pid", $stopper, 10 );
    _spew( "$dir/suite-ack", "premises judged\n" );
    ok( _wait_file( "$dir/result", 25 ), 'survivor: the teardown returns bounded' );
    my ($elapsed) = _slurp("$dir/result") =~ /elapsed=([0-9.]+)/;
    cmp_ok( $elapsed || 999, '<', 20, 'survivor: inside grace plus confirm' );
    cmp_ok( $elapsed || 0, '>=', 7.5,
        'survivor: death was truly confirmed after KILL, not assumed at the signal' );
    like( _slurp("$dir/warnings"), qr/\Q$backend\E/,
        'survivor: the standing group is warned loudly by id' );
    _cleanup( $backend, $worker, $stopper );
}

# Control: a clean stop warns about no survivor.
{
    my @warnings;
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'sleep 60' ], { process_group => 1 } );
    {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        Developer::Dashboard::Web::Server::_stop_ssl_backend($pid);
    }
    ok( !_alive($pid), 'quiet control: the child is down' );
    is( scalar( grep { /\Q$pid\E/ } @warnings ), 0,
        'quiet control: no survivor warning on a clean stop' );
}

# Issue 586: the $check_stranger body inside the watchdog
# heredoc stands one level inside its sub, so its return can
# never be misread as the enclosing block's. Source shape
# only; behaviour is judged by the watchdog cells above and
# t/17, and the whitespace-only diff is branch evidence, not
# a test. The loaded module is judged, never a guessed path.
{
    my $source_file = $INC{'Developer/Dashboard/Web/Server.pm'};
    ok( $source_file && -f $source_file, '586: loaded Server.pm source stands' );
    my @lines = split /\n/, _slurp( $source_file // '' );
    my @openers = grep { $lines[$_] =~ /^(\s*)my \$check_stranger = sub \{$/ } 0 .. $#lines;
    is( scalar @openers, 1, '586: exactly one check_stranger opener' );
    my $open = $openers[0];
    my ($indent) = defined $open ? $lines[$open] =~ /^(\s*)/ : ('');
    my $base = length $indent;
    my ($close) = defined $open
      ? grep { $lines[$_] =~ /^\s*\};$/ } $open + 1 .. $#lines
      : ();
    ok( defined $close && $close > $open + 1, '586: sub closes after a body' );
    my @body = defined $close ? @lines[ $open + 1 .. $close - 1 ] : ();
    my @code = grep { /\S/ } @body;
    cmp_ok( scalar @code, '>=', 10, '586: body premise, real lines judged' );
    my @flat = grep { /^(\s*)/ && length $1 <= $base } @code;
    is( scalar @flat, 0, '586: no body line stands at or outside the sub level' )
      or diag "flat lines: @flat";
    my ($return) = grep { /^\s*return \$stranger;$/ } @code;
    ok( $return && $return =~ /^(\s*)/ && length $1 == $base + 4,
        '586: return stranger stands one level inside the sub' );
    ok( @code && $code[0] =~ /^(\s*)/ && length $1 == $base + 4,
        '586: first body line stands one level inside the sub' );
    my ($live) = grep { /^\s*my \$live;$/ } @code;
    ok( $live && $live =~ /^(\s*)/ && length $1 == $base + 8,
        '586: nested body moved too, not only the flat lines' );
    ok( defined $close && $lines[$close] =~ /^(\s*)/ && length $1 == $base,
        '586: closing brace stays at the opener level' );
}

# Frozen wall clock: monotonic deadlines still expire.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-wall-frozen', $dir );
    ok( _wait_staging( "$dir/stopper-pid", $stopper, 40 ), 'wall premise: resistant backend stands' );
    my ($backend) = _pids($dir);
    like( _slurp("$dir/wall-stub"), qr/first=1700000000 second=1700000000 frozen=1700000000/,
        'wall premise: the frozen wall stub installed and read back' );
    ok( $backend && _alive($backend), 'wall premise: backend live' );
    _spew( "$dir/suite-ack", "premises judged\n" );
    ok( _wait_file( "$dir/result", 25 ),
        'wall: a stepped clock never stretches the bound, the teardown returns' )
      or diag 'no result in 25 s; deadlines are reading the frozen wall';
    ok( $backend && _wait_dead( $backend, 5 ), 'wall: and the resistant backend is down' );
    _cleanup( $backend, $stopper );
}

# One descriptor free: the census must not read absent.
SKIP: {
    skip 'procfs census shape', 6 if $^O ne 'linux';
    my $dir = tempdir( CLEANUP => 1 );

    # Lower the limit, never raise the cap (ARM 123/124): a
    # rig whose soft RLIMIT_NOFILE stands above the fill cap
    # never reaches EMFILE, and hundreds of thousands of
    # handles eat the judged window. 256 makes the fill
    # about 240 handles on every rig; backend and worker
    # inherit it, plenty for their staging.
    my $stopper = _run_helper( 'stop-census-emfile', $dir,
        [ '/bin/sh', '-c', 'ulimit -n 256; exec "$@"', 'sh' ] );
    ok( _wait_staging( "$dir/stopper-pid", $stopper, 40 ), 'census premise: master and worker stand' );
    my ( $backend, $worker ) = _pids($dir);
    ok( $backend && $worker && _alive($backend) && _alive($worker), 'census premise: both live' );
    _spew( "$dir/suite-ack", "premises judged\n" );

    # Split clocks: the fill is staging under the two-clock
    # wait, and only the teardown itself sits inside the
    # flat product bound below. No new assertion - a premise
    # that never stands reds the premise cell itself.
    _wait_staging( "$dir/census-premise", $stopper, 20 );
    ok( _wait_file( "$dir/result", 25 ), 'census: the teardown returns bounded' );
    my $premise = _slurp("$dir/census-premise");
    my ($filled) = $premise =~ /filled=(\d+)/;
    ok( $filled && $filled < 256 && $premise =~ /errno=24\b/
          && $premise =~ /one_free=1/ && $premise =~ /group=1/,
        'census premise: EMFILE truly reached under the lowered limit, exactly one descriptor free, group standing' )
      or diag "premise: $premise";
    ok( $worker && _wait_dead( $worker, 5 ),
        'census: an incomplete census never orphans the resistant worker' );
    ok( $backend && !_alive($backend), 'census: the leader is down too' );
    _cleanup( $backend, $worker, $stopper );
}

# Survivor not marked reaped; the second call truly retries.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $stopper = _run_helper( 'stop-reap-retry', $dir );
    ok( _wait_staging( "$dir/stopper-pid", $stopper, 40 ), 'reap premise: resistant backend stands' );
    my ($backend) = _pids($dir);
    _spew( "$dir/suite-ack", "premises judged\n" );
    ok( _wait_file( "$dir/result", 30 ), 'reap: both calls return bounded' );
    my $result = _slurp("$dir/result");
    like( $result, qr/first_marked=0/,
        'reap: a survivor at the bound is never marked reaped' );
    like( $result, qr/second_marked=1/,
        'reap: final cleanup retries, reaps and marks it' );
    like( _slurp("$dir/warnings"), qr/\Q$backend\E/, 'reap: the first survivor was loud' );
    _cleanup( $backend, $stopper );
}

# Fixture cleanup: staging death before backend-pids still
# names both spawned processes, and cleanup downs the worker.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $backend_pid = Developer::Dashboard::GoRoutine::spawn(
        [ _self_command(), 'backend', $dir, 'die-after-worker', 1 ],
        { process_group => 1 } );
    _spew( "$dir/backend-spawned", "backend=$backend_pid\n" );
    ok( _wait_file( "$dir/worker-spawned", 40 ), 'fixture premise: the worker was spawned' );
    ok( !-f "$dir/backend-pids", 'fixture premise: backend-pids never stood' );
    my ( $backend, $worker ) = _pids($dir);
    is( $backend, $backend_pid, 'fixture: the backend is named from spawn' );
    ok( $worker && _alive($worker), 'fixture premise: the TERM-IGNORE worker truly stands' );
    _cleanup( $backend, $worker );
    ok( $worker && _wait_dead( $worker, 5 ), 'fixture: cleanup truly downs it, no proof pipe held' );
}

# Watchdog heredoc parity, source shape named as such: it
# loads no server and cannot be stubbed from outside, so its
# deadlines and census are judged by shape beside the live
# watchdog cells above. Monotonic, never wall deadlines;
# directory closed before stat opens, or incompleteness
# named inconclusive in the code.
{
    my $source = _slurp( $INC{'Developer/Dashboard/Web/Server.pm'} // '' );
    my ($heredoc) = grep { /group_running/ }
      $source =~ /<<'WATCHER_PERL';\n(.*?)\nWATCHER_PERL/gs;
    ok( $heredoc && $heredoc =~ /group_running/, 'watchdog shape premise: heredoc census stands' );
    my @wall = grep { /(?:deadline|landed)/ && /Time::HiRes::time\(\)/ } split /\n/, $heredoc // '';
    is( scalar @wall, 0, 'watchdog shape: no deadline reads the wall clock' )
      or diag "wall deadlines: @wall";
    like( $heredoc // '', qr/CLOCK_MONOTONIC|clock_gettime/,
        'watchdog shape: deadlines read a monotonic clock' );
    my ($census) = ( $heredoc // '' ) =~ /(my \$group_running = sub \{.*?)(?:my \$stranger)/s;
    my $close_at = index( $census // '', 'closedir' );
    my $stat_at  = index( $census // '', '/stat"' );
    ok( ( $close_at >= 0 && $stat_at > $close_at )
          || ( $census // '' ) =~ /ENOENT|inconclusive|incomplete/,
        'watchdog shape: census closes the directory first, or incompleteness is inconclusive' );
}


done_testing();

__END__

=head1 NAME

t/1167-issue527-ssl-backend-teardown.t - pins bounded, escalating POSIX SSL backend teardown (issue 527)

=head1 PURPOSE

Pin that SSL backend teardown on POSIX never hangs and never
orphans: a TERM-resistant backend and its worker come down
inside a bound through _stop_ssl_backend, a resistant backend
sharing the caller's process group dies without the caller's
group being signalled, a dead and reaped pid is a no-op, and
the watchdog leaves no orphan when the frontend disappears.
A normal child and a graceful TERM handler stand unchanged.

=head1 WHY IT EXISTS

At master 5ce23b0f2 the helper sent one TERM to one pid and
waited without a bound, and the watchdog polled ten seconds
and exited either way, logging backend_alive=1 in the live
replication. A wedged backend hung frontend shutdown forever
or survived as an orphan holding its port.

=head1 WHEN TO USE

Run it whenever _stop_ssl_backend, the SSL watchdog or the
process termination primitives change, and in the branch
proof for issue 527 and its follow-ups.

=head1 HOW TO USE

    prove -Ilib -Iblib/lib -Iblib/arch t/1167-issue527-ssl-backend-teardown.t

The teardown runs in stopper subprocesses in their own
process groups, so a hang or a wrong group signal reds a
cell instead of taking the suite. Windows is skipped:
termination there is native over the Job Object tree.

=head1 WHAT USES IT

The issue 527 branch proof and the standing suite.

=head1 EXAMPLES

A teardown that drops the KILL escalation reds the group and
watchdog cells by deadline; one that signals a group without
verifying it reds the shared cell, because the caller never
stands to report.

=cut
