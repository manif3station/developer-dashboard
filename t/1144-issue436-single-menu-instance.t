use strict;
use warnings;
use utf8;
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($RealBin);
use Test::More;
use JSON::XS qw(decode_json);

use lib 'lib';

use Developer::Dashboard::GoRoutine qw(process_exited process_running spawn terminate_process wait_process);

# The system menu is macOS only (Michael, 16 Dec 2026), and
# this suite stages POSIX shapes throughout: start tokens
# where Windows stands token mode none, unreaped zombie rows,
# signals Windows cannot deliver, fifos and /proc. Proof 1005
# showed the first two; the shape is the whole file, not the
# cells, so Windows stands down here by name and the POSIX
# legs carry it.
plan skip_all => 'system menu is macOS only; this suite stages POSIX tokens, zombies and signals'
  if $^O eq 'MSWin32';

# Issue 436 pins: the system menu is a singleton per machine.
#
# Maya's mapping (the ticket's evidence): the only production
# launch chain is web-foreground -> SystemMenu::Runner ->
# system-menu-foreground worker -> native helper, and every
# guard in it is per-process. Two mechanisms put two helpers
# in one menu bar: M1, two service processes each starting
# their own; M2, a worker outliving its service - its
# self-ending watch on the service pid stands only in the
# summary-item branch shape, a signal death of the service
# never reaches the Runner's stop, and the watch itself is a
# bare kill 0, which a recycled pid defeats.
#
# The pins are adversarial by the ticket's fourth criterion:
# each must fail while the defect stands. Part A judges the
# singleton at the start itself, the seam the ticket names
# ("when a start finds an instance already standing, the new
# start yields"): a second Runner start, in this process and
# across a process boundary, yields while an instance stands,
# and a fresh start succeeds once it stops, so the yield is a
# standing check and not a latch - not even when the holding
# process is killed outright, and the check itself must not
# follow the caller's environment: a start under a different
# temp directory still yields, and a start stands again once
# the standing worker has died under its live runner. Part B judges the worker's
# ending in source pins on the core's system-menu-foreground
# branch, in t/1085's manner, because the foreground process
# cannot run its menu in a test on this platform: the branch
# must carry no unwatched bare run, and its service watch
# must read the service's identity, not its existence alone.
# Between them they cover a signal death by construction:
# whatever kills the service, the worker watches the
# service's identity on every shape and ends when it is gone.
# Part C guards the standing instance's behaviour, so a fix
# that breaks the standing menu to win the singleton fails.

# The suite's instance lock stands in this file's own temp
# directory, on the lock-path seam, never at the production
# account path: a standing service under the same account
# must neither break these premises nor be disturbed by them.
my $suite_lock_dir = tempdir( CLEANUP => 1 );
$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK}
  = File::Spec->catfile( $suite_lock_dir, 'menu.lock' );

my $runner_loaded = eval { require Developer::Dashboard::SystemMenu::Runner; 1 };
ok( $runner_loaded, 'system-menu runner module loads without starting a native menu' )
  or diag( $@ || 'runner module failed to load' );

# _fake_worker_command($state_dir)
# t/241's fake worker: reads the items JSON from stdin,
# records entry, waits for TERM. Returns the argv.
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
$SIG{TERM} = sub {
    open my $sfh, '>', "$state_dir/stopped" or die "fake worker cannot record stop: $!";
    print {$sfh} "stopped\n";
    close $sfh or die "fake worker cannot close stop file: $!";
    exit 0;
};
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

sub _wait_for_file {
    my ( $path, $seconds ) = @_;
    my $tries = int( $seconds / 0.05 );
    for ( 1 .. $tries ) {
        return 1 if -f $path;
        select undef, undef, undef, 0.05;
    }
    return -f $path ? 1 : 0;
}

# Content, never existence, for pid files: they are written
# non-atomically (open creates the file empty, the print is
# buffered to close), so an existence poll under load slurps
# an empty helper-pid and stages nobody (proof 1330, zombie
# premise helper absent). The arbiter lock file is empty by
# design, so this is its own wait, never _wait_for_file.
sub _wait_for_pid_file {
    my ( $path, $seconds ) = @_;
    my $tries = int( $seconds / 0.05 );
    for ( 1 .. $tries ) {
        return 1 if -f $path && -s $path;
        select undef, undef, undef, 0.05;
    }
    return ( -f $path && -s $path ) ? 1 : 0;
}

sub _enabled_config {
    return { collectors => [
        { name => 'build', indicator => { macmenu => JSON::XS::true, icon => "\x{2705}" } },
    ] };
}

sub _new_runner {
    my ( $dir, $command ) = @_;
    return Developer::Dashboard::SystemMenu::Runner->new(
        config         => _enabled_config(),
        platform       => 'macos',
        store          => Local::SystemMenuTestStore->new,
        worker_command => $command || _fake_worker_command($dir),
    );
}

SKIP: {
    skip 'system-menu runner is not implemented yet', 20 if !$runner_loaded;

    # Part A, same process: a second start yields.
    my $dir_a = tempdir( CLEANUP => 1 );
    my $a = _new_runner($dir_a);
    my $pid_a = $a->start;
    ok( $pid_a && $pid_a =~ /\A[0-9]+\z/, 'first start stands a menu worker (premise)' );
    ok( _wait_for_file( File::Spec->catfile( $dir_a, 'entered.json' ), 10 ),
        'the standing worker entered (premise)' );

    # Part C guard: the standing instance's input is untouched.
    my $entered_file = File::Spec->catfile( $dir_a, 'entered.json' );
    my $entered_json = do { local $/; open my $efh, '<', $entered_file or die $!; <$efh> };
    is_deeply(
        decode_json($entered_json),
        [ { name => 'D2', counts => { good => 1, done => 0, collecting => 0, not_started => 0 },
            title => "\x{1F435} \x{1F7E2}1",
            menu => [ { name => 'build', icon => "\x{2705}", label => '', status => 'ok' } ] } ],
        'the standing instance receives the projected summary item unchanged (AC3 guard)',
    );

    my $dir_b = tempdir( CLEANUP => 1 );
    my $b = _new_runner($dir_b);
    my $pid_b = eval { $b->start };
    ok( !$@ && !$pid_b, 'a second start yields while an instance stands in this process' );
    ok( !$b->{menu_pid}, 'the yielding start holds no worker pid' );
    ok( !_wait_for_file( File::Spec->catfile( $dir_b, 'entered.json' ), 3 ),
        'the yielding start spawns no worker that enters' );
    eval { $b->stop };    # at the defective head B holds a worker: never leave it standing

    ok( $a->stop, 'the standing instance still stops cleanly (AC3 guard)' );

    my $dir_c = tempdir( CLEANUP => 1 );
    my $c = _new_runner($dir_c);
    my $pid_c = $c->start;
    ok( $pid_c && _wait_for_file( File::Spec->catfile( $dir_c, 'entered.json' ), 10 ),
        'a fresh start succeeds once the standing instance stops (the yield is no latch)' );
    $c->stop;

    # Part A, across processes: M1's own shape.
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $RealBin, '..' ) );
    my $child_dir = tempdir( CLEANUP => 1 );
    my $child_worker_dir = tempdir( CLEANUP => 1 );
    my $child_script = File::Spec->catfile( $child_dir, 'holder.pl' );
    open my $cfh, '>', $child_script or die "Unable to write holder '$child_script': $!";
    print {$cfh} <<'HOLDER' or die "Unable to write holder '$child_script': $!";
use strict;
use warnings;
use JSON::XS ();
my ( $state_dir, $worker_dir ) = @ARGV;
require Developer::Dashboard::SystemMenu::Runner;
my $worker = "$worker_dir/fake-menu-worker.pl";
open my $wfh, '>', $worker or die "fake worker: $!";
print {$wfh} <<'WORKER';
use strict;
use warnings;
use JSON::XS ();
my ($state_dir) = @ARGV;
local $/;
my $json = <STDIN>;
my $items = JSON::XS->new->utf8->decode($json);
$SIG{TERM} = sub { exit 0; };
my $entered_tmp = "$state_dir/entered.json.tmp-$$";
open my $fh, '>', $entered_tmp or die $!;
print {$fh} JSON::XS->new->utf8->canonical->encode($items);
close $fh or die $!;
rename $entered_tmp, "$state_dir/entered.json" or die $!;
while (1) { sleep 1; }
WORKER
close $wfh or die $!;
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [
        { name => 'build', indicator => { macmenu => JSON::XS::true, icon => "\x{2705}" } },
    ] },
    platform       => 'macos',
    store          => Local::SystemMenuTestStore->new,
    worker_command => [ $^X, $worker, $worker_dir ],
);
my $pid = $runner->start or die "holder could not start its menu worker";
open my $hfh, '>', "$state_dir/holding" or die $!;
print {$hfh} "holding $pid\n";
close $hfh or die $!;
# The release is a file, never a signal: on Windows a TERM is
# TerminateProcess and no handler runs, so a handler release
# leaves the worker alive and the claim correctly standing
# (proof 991, test 14). The holder stops its own runner.
while (1) {
    if ( -e "$state_dir/release" ) { $runner->stop; exit 0; }
    select undef, undef, undef, 0.05;
}
package Local::SystemMenuTestStore;
sub new { bless {}, shift }
sub list_indicators {
    return (
        { name => 'build', icon => "\x{2705}", status => 'ok' },
        { name => 'hidden', icon => "\x{274C}", status => 'error' },
    );
}
1;
HOLDER
    close $cfh or die "Unable to close holder '$child_script': $!";

    my $child_pid = spawn(
        [ $^X, "-I$repo/lib", "-I$repo/blib/lib", "-I$repo/blib/arch", $child_script, $child_dir, $child_worker_dir ],
        {},
    );
    ok( _wait_for_file( File::Spec->catfile( $child_dir, 'holding' ), 15 )
          && _wait_for_file( File::Spec->catfile( $child_worker_dir, 'entered.json' ), 15 ),
        'an instance stands in another process (premise)' );

    my $dir_d = tempdir( CLEANUP => 1 );
    my $d = _new_runner($dir_d);
    my $pid_d = eval { $d->start };
    ok( !$@ && !$pid_d, 'a start yields while an instance stands in another process (M1)' );
    ok( !_wait_for_file( File::Spec->catfile( $dir_d, 'entered.json' ), 3 ),
        'the cross-process yield spawns no worker that enters' );
    eval { $d->stop };    # at the defective head D holds a worker: never leave it standing

    open my $rfh, '>', File::Spec->catfile( $child_dir, 'release' ) or die $!;
    close $rfh or die $!;
    wait_process($child_pid);
    ok( !process_running($child_pid), 'the holding process ends and releases its instance' );

    my $dir_e = tempdir( CLEANUP => 1 );
    my $e = _new_runner($dir_e);
    my $pid_e = $e->start;
    ok( $pid_e && _wait_for_file( File::Spec->catfile( $dir_e, 'entered.json' ), 10 ),
        'a start succeeds once the other process releases the instance' );
    $e->stop;

    # Hostile case: the holding process is killed outright, with
    # no stop and no handler - the yield must still not latch.
    my $child2_dir = tempdir( CLEANUP => 1 );
    my $child2_worker_dir = tempdir( CLEANUP => 1 );
    my $child2_script = File::Spec->catfile( $child2_dir, 'holder.pl' );
    open my $c2fh, '>', $child2_script or die "Unable to write holder '$child2_script': $!";
    print {$c2fh} do { local $/; open my $sfh, '<', $child_script or die $!; <$sfh> }
      or die "Unable to copy holder '$child2_script': $!";
    close $c2fh or die "Unable to close holder '$child2_script': $!";
    my $child2_pid = spawn(
        [ $^X, "-I$repo/lib", "-I$repo/blib/lib", "-I$repo/blib/arch", $child2_script, $child2_dir, $child2_worker_dir ],
        {},
    );
    ok( _wait_for_file( File::Spec->catfile( $child2_dir, 'holding' ), 15 )
          && _wait_for_file( File::Spec->catfile( $child2_worker_dir, 'entered.json' ), 15 ),
        'a second holder stands its instance (premise)' );
    kill 9, $child2_pid;
    wait_process($child2_pid);
    # The killed holder never stops its worker: stop the worker
    # by the pid the holder recorded, or it outlives the file.
    my $holding_text = do {
        local $/;
        open my $hfh, '<', File::Spec->catfile( $child2_dir, 'holding' ) or die $!;
        <$hfh>;
    };
    my $recorded_worker
      = $holding_text && $holding_text =~ /holding ([0-9]+)/ ? $1 : undef;
    my $dir_f = tempdir( CLEANUP => 1 );
    my $f = _new_runner($dir_f);
    if ($recorded_worker) {
        my $worker_token = _standing_token($recorded_worker);
        terminate_process( $recorded_worker, 'TERM' );
        # The fresh start judges the recorded worker, and a
        # worker still exiting is standing - the yield would
        # be the design working, not a latch. Establish the
        # worker's death before the start, so the cell below
        # asserts the latch question and not the race
        # (issue 493, proof 938: the TERM-to-judgement
        # window measured at 2.5 to 4.6 ms, read standing
        # in ten of ten probes).
        for ( 1 .. 200 ) {
            last
              if !$f->_standing_instance_alive( $recorded_worker, $worker_token )
              && !process_running($recorded_worker);
            select undef, undef, undef, 0.05;
        }
    }
    my $pid_f = $f->start;
    ok( $pid_f && _wait_for_file( File::Spec->catfile( $dir_f, 'entered.json' ), 10 ),
        'a start succeeds after the holding process is killed outright' );
    $f->stop;

    # Hostile case (CodeRabbit 4931127007): the holding process
    # dies and its worker stands on as an orphan - the flock is
    # already free, and the claim path must judge the recorded
    # worker before it clears anything: while that worker
    # stands, a fresh start yields, because the orphan's own
    # watch, not a second instance, is what ends it.
    my $child3_dir = tempdir( CLEANUP => 1 );
    my $child3_worker_dir = tempdir( CLEANUP => 1 );
    my $child3_script = File::Spec->catfile( $child3_dir, 'holder.pl' );
    open my $c3fh, '>', $child3_script or die "Unable to write holder '$child3_script': $!";
    print {$c3fh} do { local $/; open my $sfh, '<', $child_script or die $!; <$sfh> }
      or die "Unable to copy holder '$child3_script': $!";
    close $c3fh or die "Unable to close holder '$child3_script': $!";
    my $child3_pid = spawn(
        [ $^X, "-I$repo/lib", "-I$repo/blib/lib", "-I$repo/blib/arch", $child3_script, $child3_dir, $child3_worker_dir ],
        {},
    );
    ok( _wait_for_file( File::Spec->catfile( $child3_dir, 'holding' ), 15 )
          && _wait_for_file( File::Spec->catfile( $child3_worker_dir, 'entered.json' ), 15 ),
        'a third holder stands its instance (premise)' );
    my $holding3 = do {
        local $/;
        open my $hfh, '<', File::Spec->catfile( $child3_dir, 'holding' ) or die $!;
        <$hfh>;
    };
    my ($orphan_pid) = $holding3 =~ /holding ([0-9]+)/;
    kill 9, $child3_pid;
    wait_process($child3_pid);
    ok( $orphan_pid && process_running($orphan_pid),
        'the worker stands on as an orphan when its holder dies' );
    my $dir_k = tempdir( CLEANUP => 1 );
    my $k = _new_runner($dir_k);
    my $pid_k = eval { $k->start };
    ok( !$@ && !$pid_k,
        'a start yields while the orphaned worker still stands' );
    ok( !_wait_for_file( File::Spec->catfile( $dir_k, 'entered.json' ), 3 ),
        'the orphan-window yield spawns no worker that enters' );
    eval { $k->stop };
    my $orphan_token = $orphan_pid ? _standing_token($orphan_pid) : undef;
    terminate_process( $orphan_pid, 'TERM' );
    my $dir_l = tempdir( CLEANUP => 1 );
    my $l = _new_runner($dir_l);
    # TERM delivered is not death established: a worker
    # still exiting reads live, token and all, and a start
    # that yields to it is judging rightly. Wait for the
    # identity-aware not-standing judgement and the
    # process's absence before the fresh start (issue 505).
    if ($orphan_pid) {
        for ( 1 .. 200 ) {
            last
              if !$l->_standing_instance_alive( $orphan_pid, $orphan_token )
              && !process_running($orphan_pid);
            select undef, undef, undef, 0.05;
        }
    }
    my $pid_l = $l->start;
    ok( $pid_l && _wait_for_file( File::Spec->catfile( $dir_l, 'entered.json' ), 10 ),
        'a start succeeds once the orphaned worker ends' );
    $l->stop;

    # Hostile case: the instance check must not follow the
    # caller's environment. A start whose temp directory
    # differs from the standing start's still finds the
    # instance standing and yields.
    my $dir_i = tempdir( CLEANUP => 1 );
    my $i = _new_runner($dir_i);
    my $pid_i = $i->start;
    ok( $pid_i && _wait_for_file( File::Spec->catfile( $dir_i, 'entered.json' ), 10 ),
        'an instance stands before the environment varies (premise)' );
    my $other_tmp = tempdir( CLEANUP => 1 );
    my $dir_j = tempdir( CLEANUP => 1 );
    my $j = _new_runner($dir_j);
    my $pid_j;
    {
        local $ENV{TMPDIR} = $other_tmp;
        $pid_j = eval { $j->start };
    }
    ok( !$@ && !$pid_j, 'a start under a different temp directory still yields' );
    ok( !_wait_for_file( File::Spec->catfile( $dir_j, 'entered.json' ), 3 ),
        'the varied-environment yield spawns no worker that enters' );
    eval { $j->stop };
    $i->stop;

    # Hostile case: the standing worker dies under its live
    # runner (the rig's M2b staging proved a worker can die
    # while its service stands). No instance stands then, so a
    # fresh start must stand one - a yield that outlives the
    # instance leaves the machine with no menu at all. This
    # case runs last in the block: the dead worker's runner is
    # left unstopped, and its state dies with this process.
    my $dir_g = tempdir( CLEANUP => 1 );
    my $g = _new_runner($dir_g);
    my $pid_g = $g->start;
    ok( $pid_g && _wait_for_file( File::Spec->catfile( $dir_g, 'entered.json' ), 10 ),
        'an instance stands before its worker is killed (premise)' );
    my $worker_token = $pid_g ? _standing_token($pid_g) : undef;
    kill 9, $pid_g;
    # The dead worker is deliberately NOT reaped: a service
    # that never waits for its menu worker leaves it standing
    # in the process table as a zombie, token and all, and the
    # yield must judge that row as no instance, not as one.
    my $dir_h = tempdir( CLEANUP => 1 );
    my $h = _new_runner($dir_h);
    # The kill is delivered, but the worker becomes the
    # zombie this case judges only when it has finished
    # exiting - until then its row reads live, token and
    # all, and a start that yields to it is judging
    # rightly. Establish the zombie state before the
    # fresh start, so the cell asserts the zombie gate
    # and not the race (issue 493, proof 945: the
    # kill-to-judgement window measured at 1.6 to 7.0 ms,
    # read standing in eighteen of twenty probes).
    if ($pid_g) {
        for ( 1 .. 200 ) {
            my $verdict = $h->_standing_instance_alive( $pid_g, $worker_token );
            last if defined $verdict && !$verdict;
            select undef, undef, undef, 0.05;
        }
    }
    my $pid_h = eval { $h->start };
    ok( $pid_h && _wait_for_file( File::Spec->catfile( $dir_h, 'entered.json' ), 10 ),
        'a start stands a new instance when the standing worker has died' );
    $h->stop if $pid_h;

    # Hostile case (CodeRabbit 4931127046): the record write
    # fails - the seam points the lock at a symlink to
    # /dev/full, so the claim is taken and the worker spawns
    # but nothing can be recorded. A start that cannot record
    # its worker must not report one standing: the claim
    # unwinds, the spawned worker is stopped, and the error
    # propagates - an unrecorded worker defeats every later
    # contender's record judgement for its holder's whole life.
    SKIP: {
        skip 'no /dev/full on this platform', 2 if !-e '/dev/full';
        my $full_dir  = tempdir( CLEANUP => 1 );
        my $full_lock = File::Spec->catfile( $full_dir, 'menu.lock' );
        symlink '/dev/full', $full_lock
          or die "Unable to stage the /dev/full lock '$full_lock': $!";
        my $dir_m = tempdir( CLEANUP => 1 );
        my $m     = _new_runner($dir_m);
        my $pid_m;
        {
            local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $full_lock;
            $pid_m = eval { $m->start };
        }
        ok( !$pid_m,
            'a start that cannot record its worker reports none standing' );
        ok( !_wait_for_file( File::Spec->catfile( $dir_m, 'entered.json' ), 3 )
              || _wait_for_file( File::Spec->catfile( $dir_m, 'stopped' ), 3 ),
            'the unrecorded start leaves no worker standing' );
        eval { $m->stop };
    }
}

# Part B: source pins on the core's system-menu-foreground branch.
my $core_path = File::Spec->catfile( $RealBin, File::Spec->updir, 'share', 'private-cli', '_dashboard-core' );
open my $core_fh, '<', $core_path or die "Unable to read private dashboard runtime '$core_path': $!";
my $core_source = do { local $/; <$core_fh> };
close $core_fh or die "Unable to close private dashboard runtime '$core_path': $!";

my $branch = '';
if ( $core_source =~ /(elsif\s*\(\s*\$cmd\s+eq\s+'system-menu-foreground'.*?)(?=\nelsif\s*\(\s*\$cmd\s+eq\s+')/s ) {
    $branch = $1;
}
ok( length $branch > 0, 'the system-menu-foreground branch is found (premise)' );

unlike( $branch, qr/else\s*\{\s*\$menu->run/,
    'no branch shape runs the menu unwatched: the bare else run does not stand (AC2)' );
like( $branch, qr/\$menu->run\(/, 'the branch still runs the menu (AC3 guard)' );
like( $branch, qr/\$respawn/, 'the membership respawn still stands (AC3 guard)' );
like( $branch, qr/process_table|start_token|process_title|cmdline/,
    'the service watch reads the service identity, not kill 0 alone (AC2, the recycled pid)' );

# The zombie judgement in the watch: a service its parent never
# reaped stands in the table at state Z with kill 0 answering, and
# the watch must end the worker on that row, judged before the
# token is consulted - a token comparison first would read the
# zombie's intact token as a standing service.
my $ended_span = '';
if ( $branch =~ /(my \$service_ended = sub \{.*?\n    \};)/s ) {
    $ended_span = $1;
}
my $zombie_pos = index( $ended_span, q{$row->{state} eq 'Z'} );
ok( $zombie_pos >= 0,
    'the watch ends the worker when the service stands as a zombie (AC2)' );
my $token_pos = index( $ended_span, 'start_token' );
ok( $zombie_pos >= 0 && $token_pos > $zombie_pos,
    'the zombie judgement stands before the token is consulted (AC2)' );

# The permission judgement in the watch: a bare kill 0 reads
# false both for a process that is gone (ESRCH) and for one
# that stands under another user (EPERM), so the watch must
# consult the errno before calling the service ended - a
# foreign-owned live service is not an ended one.
ok( $ended_span =~ /EPERM/,
    'the watch consults EPERM before judging the service ended (AC2)' );

# Part C: the takeover serialization, judged on the Runner's
# source because the interleaving that needs it - two
# contenders reading the same dead-worker record before
# either unlinks, then each claiming a different replacement
# inode - cannot be scheduled deterministically in a test.
# (It fires live under a barrier release: eight contenders
# against a dead record produced two standing instances in
# one round of ten at the first implementation, and two in
# ten again at the stat-matched revalidation - a check on
# the replacement file validates each claim at its own
# moment, and the second unlink destroys the file the first
# claim stood on, so no check on that file can arbitrate
# between two takers.) The settled construction serializes
# the takeover window on a stable arbiter file that is never
# replaced: a blocking flock, held from a fresh record read
# made inside the arbiter until the new worker stands
# recorded, so a second taker waits out the first's whole
# claim and re-reads a completed record.
my $runner_path = File::Spec->catfile( $RealBin, File::Spec->updir,
    'lib', 'Developer', 'Dashboard', 'SystemMenu', 'Runner.pm' );
open my $runner_fh, '<', $runner_path
  or die "Unable to read system menu runner '$runner_path': $!";
my $runner_source = do { local $/; <$runner_fh> };
close $runner_fh or die "Unable to close system menu runner '$runner_path': $!";
my $claim_span = '';
if ( $runner_source =~ /(sub _take_instance_lock \{.*)/s ) {
    $claim_span = $1;
}
ok( length $claim_span > 0, 'the instance claim is found (premise)' );
my $arbiter_pos = -1;
while ( $claim_span =~ /flock\s*\(\s*\$?\w+,\s*([^)]*)\)/g ) {
    my $flags = $1;
    if ( $flags =~ /LOCK_EX/ && $flags !~ /LOCK_NB/ ) {
        $arbiter_pos = $-[0];
        last;
    }
}
my $unlink_pos = index( $claim_span, 'unlink $lock_path' );
ok( $arbiter_pos >= 0 && $unlink_pos > $arbiter_pos,
    'the takeover window opens under a blocking flock, before any replacement (AC1)' );
my $reread_pos = $arbiter_pos >= 0
  ? index( $claim_span, '_read_instance_record', $arbiter_pos )
  : -1;
ok( $reread_pos > $arbiter_pos,
    'the record is read fresh inside the arbiter (AC1)' );

# Part D: the reviewer round on the arbiter head. Three
# holdings, staged by Maya and settled by Ryan: a record
# standing without a token must never widen a judgement to
# existence alone - at the claim, where a tokenless record
# naming a live unrelated process made every later start
# yield to it forever, and in the service watch, whose
# EPERM early return concludes the service stands before
# the identity judgement is ever reached; a crash between
# the spawn and the record leaves a standing worker no
# record names, closed by a two-phase record - the claim
# writes a spawning marker carrying the spawner's own pid
# and token before the spawn, and the worker completes the
# record with its own identity as its first act; and a
# takeover whose lock-file replacement fails must abort
# before opening or clearing, or the old and new holders
# share one inode and the old holder's stop clears the new
# worker's record. The pins below hold those contracts.
# Hardening note: CodeRabbit's review 6355027111 judged
# the pins commit 4b6c67f7, not the composed head - two of
# its findings restated holdings the composed head already
# discharges, and the rest were hygiene points on these
# pins themselves (a yield assertion that could not tell a
# death from a yield, fixture directories widened past
# what their files needed, a parent signalling a pid read
# from a writable file, a judge that did not verify its
# own staging, a completion published on a timer the
# contender might miss). The pins below are hardened
# against each; the count grows by the assertions that
# prove the staging itself.
my $d_repo = File::Spec->rel2abs( File::Spec->catdir( $RealBin, '..' ) );
my $d_lock_dir = tempdir( CLEANUP => 1 );
my $d_lock = File::Spec->catfile( $d_lock_dir, 'menu.lock' );
$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $d_lock;

my $sleeper_script = File::Spec->catfile( $d_lock_dir, 'sleeper.pl' );
open my $sfh, '>', $sleeper_script or die "Unable to write sleeper '$sleeper_script': $!";
print {$sfh} "sleep 1 while 1;\n" or die "Unable to write sleeper '$sleeper_script': $!";
close $sfh or die "Unable to close sleeper '$sleeper_script': $!";

sub _spawn_sleeper {
    return spawn( [ $^X, $sleeper_script ], {} );
}

sub _standing_token {
    my ($pid) = @_;
    my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
    return undef if !$table || $table->{table_absent};
    for my $row ( @{ $table->{rows} || [] } ) {
        next if !$row->{pid} || $row->{pid} != $pid;
        return $row->{start_token};
    }
    return undef;
}

sub _write_lock {
    my ($text) = @_;
    open my $fh, '>', $d_lock or die "Unable to write suite lock '$d_lock': $!";
    print {$fh} $text or die "Unable to write suite lock '$d_lock': $!";
    close $fh or die "Unable to close suite lock '$d_lock': $!";
}

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or return '';
    my $text = do { local $/; <$fh> };
    close $fh;
    return defined $text ? $text : '';
}

sub _read_lock {
    open my $fh, '<', $d_lock or return '';
    my $text = do { local $/; <$fh> };
    close $fh;
    return defined $text ? $text : '';
}

# _run_unconfirmed($runner, $callback)
# Runs run_with behind a genuinely unconfirmable
# shutdown. Issue 551 moved the worker under a spawned
# watcher on POSIX, so in-process process_exited and
# process_running redefinitions no longer stage anything
# there: the watcher sees the real worker and confirms
# its end honestly. The real POSIX shape is a watcher
# whose stop cannot finish - the callback holds the
# claim arbiter, the watcher's stop ends the worker and
# blocks clearing the record under that arbiter, no
# shutdown verdict ever lands, and the service stop
# bounds out unconfirmed (its forty-second bound is the
# cell's cost). On Windows the start stands direct, so
# the redefinitions still stage the unconfirmable worker
# in this process, as before.
sub _run_unconfirmed {
    my ( $runner, $callback ) = @_;
    if ( $^O eq 'MSWin32' ) {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_exited = sub { return 0 };
        local *Developer::Dashboard::SystemMenu::Runner::process_running = sub { return 1 };
        my $result = eval { $runner->run_with($callback) };
        return ( $result, $@ || '' );
    }
    require Fcntl;
    my $arbiter_fh;
    my $result = eval {
        $runner->run_with( sub {

            # Premise, load-bearing (551 recompose flake, test
            # 145): the watched start bounds its verdict wait,
            # so under load the callback can run before the
            # worker stands, and a shutdown with no worker
            # confirms honestly. Wait for the completed record
            # naming a live worker before holding the arbiter;
            # never standing is a premise death, not a pass.
            my $until = time + 60;
            my $worker;
            while ( time < $until ) {
                ($worker) = _read_lock() =~ /\A([0-9]+) \S+/;
                last if $worker && process_running($worker);
                $worker = undef;
                select undef, undef, undef, 0.05;
            }
            die "premise: no live worker stood for the unconfirmed shutdown\n"
              if !$worker;
            open $arbiter_fh, '>>', "$d_lock-arbiter"
              or die "Unable to open arbiter: $!";
            flock( $arbiter_fh, Fcntl::LOCK_EX() )
              or die "Unable to hold arbiter: $!";
            return $callback->();
        } );
    };
    my $error = $@ || '';
    close $arbiter_fh if $arbiter_fh;
    return ( $result, $error );
}

# The claim half, contender end: a tokenless record naming
# a live unrelated process is unproven, not standing.
my $impostor = _spawn_sleeper();
ok( _wait_for_file( $sleeper_script, 1 ) && process_running($impostor),
    'an unrelated live process stands for the tokenless record (premise)' );
_write_lock("$impostor\n");
my $dir_t1 = tempdir( CLEANUP => 1 );
my $t1 = _new_runner($dir_t1);
my $pid_t1 = eval { $t1->start };
ok( $pid_t1 && _wait_for_file( File::Spec->catfile( $dir_t1, 'entered.json' ), 10 ),
    'a tokenless record naming a live unrelated process does not hold the instance: the start takes over (AC1)' );
eval { $t1->stop } if $pid_t1;

# The guard on that pin: a record naming the same process
# WITH its true token is a standing instance and yields.
my $impostor_token = _standing_token($impostor);
_write_lock("$impostor $impostor_token\n");
my $dir_t2 = tempdir( CLEANUP => 1 );
my $t2 = _new_runner($dir_t2);
my $pid_t2 = eval { $t2->start };
my $err_t2 = $@ || '';
ok( !$pid_t2 && $err_t2 eq '' && !_wait_for_file( File::Spec->catfile( $dir_t2, 'entered.json' ), 3 ),
    'a record naming a live process with its true token still yields (AC1 guard)' );
eval { $t2->stop } if $pid_t2;
terminate_process( $impostor, 'TERM' );
wait_process($impostor);

# The claim half, holder end: a start whose worker's token
# cannot be captured must not leave a tokenless record
# standing - the record either lands with its token or the
# start unwinds. The capture is staged by emptying the
# process table the record read consults.
_write_lock('');
{
    no warnings 'redefine';
    local *Developer::Dashboard::GoRoutine::process_table
      = sub { return { table_absent => 0, rows => [] } };
    my $dir_t3 = tempdir( CLEANUP => 1 );
    my $t3 = _new_runner($dir_t3);
    my $pid_t3 = eval { $t3->start };
    my $err_t3 = $@ || '';
    my $record_t3 = _read_lock();
    ok( ( !$pid_t3 && $err_t3 =~ /Unable to (?:record the system menu instance|read this process's start token)/ )
          || ( $pid_t3 && $record_t3 =~ /\A[0-9]+ \S+\n?\z/ ),
        'a start that cannot capture its worker token leaves no tokenless record standing (AC1)' );
    eval { $t3->stop } if $pid_t3;
}
_write_lock('');

# The watch half: EPERM alone must not conclude the service
# stands - the identity judgement speaks on that path too.
unlike( $ended_span, qr/return\s+0\s+if\s+\$!\s*==\s*Errno::EPERM/,
    'the watch does not conclude the service stands on EPERM alone, before the identity judgement (AC2)' );

# The watch half, live where the suite's privileges allow a
# cross-user process: the extracted service_ended, judged
# from another user against a service pid recycled by this
# user's process, must call the service ended.
SKIP: {
    skip 'the cross-user watch judgement needs a root suite', 1 if $> != 0;
    my $foreign = _spawn_sleeper();
    my $judge_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    chmod 0755, $judge_dir or die "Unable to open judge dir: $!";
    my $verdict_path = File::Spec->catfile( $judge_dir, 'verdict' );
    open my $vf, '>', $verdict_path or die "Unable to create verdict '$verdict_path': $!";
    close $vf or die "Unable to close verdict '$verdict_path': $!";
    chmod 0666, $verdict_path or die "Unable to open verdict '$verdict_path': $!";
    my $judge_script = File::Spec->catfile( $judge_dir, 'judge.pl' );
    open my $jfh, '>', $judge_script or die "Unable to write judge '$judge_script': $!";
    print {$jfh} <<'JUDGE' or die "Unable to write judge '$judge_script': $!";
use strict;
use warnings;
use POSIX ();
my ( $core_path, $service_pid, $held_token, $out_path ) = @ARGV;
require Developer::Dashboard::GoRoutine;
require Errno;
open my $cfh, '<', $core_path or die "core: $!";
my $core = do { local $/; <$cfh> };
close $cfh;
my ($span) = $core =~ /(my \$service_ended = sub \{.*?\n    \};)/s;
die "span not found" if !$span;
my $dropped = POSIX::setuid(65534) && $> == 65534 ? 1 : 0;
my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
my $sleeper_standing = 0;
if ( $table && !$table->{table_absent} ) {
    for my $row ( @{ $table->{rows} || [] } ) {
        next if !$row->{pid} || $row->{pid} != $service_pid;
        $sleeper_standing = ( $row->{state} && $row->{state} eq 'Z' ) ? 0 : 1;
        last;
    }
}
my $service_start_token = $held_token;
my $ended = eval $span . '; $service_ended';
die "eval: $@" if !$ended;
my $verdict = $ended->() ? 1 : 0;
open my $ofh, '>', $out_path or die "out: $!";
print {$ofh} "drop=" . ( $dropped ? 'ok' : 'FAILED' ) . " sleeper=" . ( $sleeper_standing ? 'standing' : 'gone' ) . "\n";
print {$ofh} "$verdict\n";
close $ofh or die "out close: $!";
JUDGE
    close $jfh or die "Unable to close judge '$judge_script': $!";
    my $judge_pid = spawn(
        [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
          $judge_script, $core_path, $foreign, 'a-dead-services-token', $verdict_path ],
        {},
    );
    wait_process($judge_pid);
    my ( $judge_check, $verdict ) = do {
        open my $rfh, '<', $verdict_path or die "Unable to read verdict '$verdict_path': $!";
        my @lines = <$rfh>;
        close $rfh;
        ( $lines[0] || '', $lines[1] || '' );
    };
    ok( $judge_check =~ /\Adrop=ok sleeper=standing/ && $verdict =~ /\A1/,
        'the watch ends the worker when the service pid stands recycled under another user (AC2)' );
    terminate_process( $foreign, 'TERM' );
    wait_process($foreign);
}

# The two-phase record: the contender contract in its
# shapes. A spawning marker naming a live spawner is a
# claim, and a start yields to it.
my $spawner = _spawn_sleeper();
my $spawner_token = _standing_token($spawner);
_write_lock("spawning $spawner $spawner_token\n");
my $dir_m1 = tempdir( CLEANUP => 1 );
my $m1 = _new_runner($dir_m1);
my $pid_m1 = eval { $m1->start };
my $err_m1 = $@ || '';
ok( !$pid_m1 && $err_m1 eq '' && !_wait_for_file( File::Spec->catfile( $dir_m1, 'entered.json' ), 3 ),
    'a spawning marker naming a live spawner is a claim: the start yields (AC1)' );
eval { $m1->stop } if $pid_m1;
terminate_process( $spawner, 'TERM' );
wait_process($spawner);

# A marker whose spawner has died, where the spawned
# worker completes the record inside the bound: the start
# yields to the completed record's worker.
my $dead_spawner = _spawn_sleeper();
my $dead_spawner_token = _standing_token($dead_spawner);
terminate_process( $dead_spawner, 'TERM' );
wait_process($dead_spawner);
my $self_recorder = _spawn_sleeper();
my $self_token = _standing_token($self_recorder);
_write_lock("spawning $dead_spawner $dead_spawner_token\n");
my $completer_script = File::Spec->catfile( $d_lock_dir, 'completer.pl' );
open my $cmf, '>', $completer_script or die "Unable to write completer '$completer_script': $!";
print {$cmf} <<'COMPLETER' or die "Unable to write completer '$completer_script': $!";
use strict;
use warnings;
my ( $lock_path, $text, $delay ) = @ARGV;
sleep $delay;
my $tmp = "$lock_path.completing-$$";
open my $fh, '>', $tmp or die "completer: $!";
print {$fh} $text or die "completer: $!";
close $fh or die "completer: $!";
rename $tmp, $lock_path or die "completer rename: $!";
COMPLETER
close $cmf or die "Unable to close completer '$completer_script': $!";
my $completer_pid = spawn(
    [ $^X, $completer_script, $d_lock, "$self_recorder $self_token\n", 1 ], {} );
my $dir_m2 = tempdir( CLEANUP => 1 );
my $m2 = _new_runner($dir_m2);
require Time::HiRes;
my $m2_started = Time::HiRes::time();
my $pid_m2 = eval { $m2->start };
my $err_m2 = $@ || '';
my $m2_elapsed = Time::HiRes::time() - $m2_started;
ok( !$pid_m2 && $err_m2 eq '' && !_wait_for_file( File::Spec->catfile( $dir_m2, 'entered.json' ), 3 ),
    'a dead spawner marker whose record completes inside the bound yields to the completed record (AC1)' );
ok( $m2_elapsed >= 0.9,
    'the yielding start waited out the completion delay: it judged the marker, not a record already completed (AC1)' );
eval { $m2->stop } if $pid_m2;
wait_process($completer_pid);
terminate_process( $self_recorder, 'TERM' );
wait_process($self_recorder);

# A marker whose spawner has died and no completion lands:
# the start takes over - a dead claim does not latch.
_write_lock("spawning $dead_spawner $dead_spawner_token\n");
my $dir_m3 = tempdir( CLEANUP => 1 );
my $m3 = _new_runner($dir_m3);
my $pid_m3 = eval { $m3->start };
ok( $pid_m3 && _wait_for_file( File::Spec->catfile( $dir_m3, 'entered.json' ), 10 ),
    'a dead spawner marker with no completion does not latch the instance: the start takes over (AC1)' );
eval { $m3->stop } if $pid_m3;
_write_lock('');

# The takeover abort: a lock-file replacement that fails
# must abort the claim before the file is opened or its
# record cleared. The staging gives the claim a directory
# it cannot unlink in - the lock file stands writable
# inside a directory with no write permission - and runs
# the start in a child, dropped to an unprivileged user
# where the suite itself runs privileged, so the refusal
# bites in either seat.
my $abort_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
my $abort_lock = File::Spec->catfile( $abort_dir, 'menu.lock' );
open my $afh, '>', $abort_lock or die "Unable to write abort lock '$abort_lock': $!";
print {$afh} "999999 111111111\n" or die "Unable to write abort lock '$abort_lock': $!";
close $afh or die "Unable to close abort lock '$abort_lock': $!";
my $abort_arbiter = "$abort_lock-arbiter";
open my $aaf, '>', $abort_arbiter or die "Unable to write abort arbiter '$abort_arbiter': $!";
close $aaf or die "Unable to close abort arbiter '$abort_arbiter': $!";
chmod 0666, $abort_lock, $abort_arbiter or die "Unable to open abort files: $!";
my $abort_inode = ( stat $abort_lock )[1];
my $abort_worker_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
chmod 0755, $abort_worker_dir or die "Unable to open abort worker dir: $!";
my $abort_result = File::Spec->catfile( $abort_worker_dir, 'result' );
open my $arf, '>', $abort_result or die "Unable to create abort result '$abort_result': $!";
close $arf or die "Unable to close abort result '$abort_result': $!";
chmod 0666, $abort_result or die "Unable to open abort result '$abort_result': $!";
my $abort_script = File::Spec->catfile( $d_lock_dir, 'abort-start.pl' );
open my $asf, '>', $abort_script or die "Unable to write abort start '$abort_script': $!";
print {$asf} <<'ABORT' or die "Unable to write abort start '$abort_script': $!";
use strict;
use warnings;
use JSON::XS ();
use POSIX ();
my ( $lock_path, $worker_dir, $result_path ) = @ARGV;
$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock_path;
require Developer::Dashboard::SystemMenu::Runner;
my $worker = "$worker_dir/fake-menu-worker.pl";
open my $wfh, '>', $worker or die "fake worker: $!";
print {$wfh} <<'WORKER';
use strict;
use warnings;
use JSON::XS ();
my ($state_dir) = @ARGV;
local $/;
my $json = <STDIN>;
my $items = JSON::XS->new->utf8->decode($json);
my $entered_tmp = "$state_dir/entered.json.tmp-$$";
open my $fh, '>', $entered_tmp or die $!;
print {$fh} JSON::XS->new->utf8->canonical->encode($items);
close $fh or die $!;
rename $entered_tmp, "$state_dir/entered.json" or die $!;
while (1) { sleep 1; }
WORKER
close $wfh or die $!;
if ( $> == 0 ) {
    POSIX::setuid(65534) or die "setuid: $!";
    $> == 65534 or die "the privilege drop did not take effect";
}
$ENV{TMPDIR} = '/tmp';
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [
        { name => 'build', indicator => { macmenu => JSON::XS::true, icon => "B" } },
    ] },
    platform       => 'macos',
    store          => Local::AbortTestStore->new,
    worker_command => [ $^X, $worker, $worker_dir ],
);
my $pid = eval { $runner->start };
my $error = $@ || '';
$runner->stop if $pid;
my $outcome = $pid ? "stood $pid" : $error ? "died $error" : "yielded";
open my $rfh, '>', $result_path or die "result: $!";
print {$rfh} "$outcome\n";
close $rfh or die "result close: $!";
package Local::AbortTestStore;
sub new { bless {}, shift }
sub list_indicators {
    return ( { name => 'build', icon => "B", status => 'ok' } );
}
1;
ABORT
close $asf or die "Unable to close abort start '$abort_script': $!";
chmod 0555, $abort_dir or die "Unable to seal abort dir: $!";
my $abort_child = spawn(
    [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
      $abort_script, $abort_lock, $abort_worker_dir, $abort_result ],
    {},
);
wait_process($abort_child);
my $abort_outcome = do {
    open my $rfh, '<', $abort_result or die "Unable to read abort result '$abort_result': $!";
    my $text = <$rfh>;
    close $rfh;
    defined $text ? $text : '';
};
chomp $abort_outcome;
ok( $abort_outcome =~ /\Adied Unable to replace system menu instance lock/,
    'a takeover whose lock-file replacement fails aborts before opening or clearing (AC1)' );
my $abort_record_after = do {
    open my $rfh, '<', $abort_lock or die "Unable to read abort lock '$abort_lock': $!";
    my $text = do { local $/; <$rfh> };
    close $rfh;
    defined $text ? $text : '';
};
ok( $abort_record_after eq "999999 111111111\n" && ( stat $abort_lock )[1] == $abort_inode,
    'the aborted takeover leaves the standing record and its file untouched (AC1)' );
ok( !_wait_for_file( File::Spec->catfile( $abort_worker_dir, 'entered.json' ), 3 ),
    'the aborted takeover stands no worker (AC1)' );
chmod 0755, $abort_dir or die "Unable to unseal abort dir: $!";

# Part E: the round on the composed head. CodeRabbit's
# review 6355594420 held in staging on six findings
# against the two-phase implementation, adjudicated by
# Ryan: a startup rollback that reacquires the arbiter it
# already holds and wedges the start; a completion
# accepted on the pid alone, without its token; a claim
# completed from a zombie worker; a tokenless platform's
# table read as a token platform, so the menu can never
# start there; a failed claim's clear left unchecked, its
# abandoned marker latching the same process's retry; and
# a worker publish that overwrites the standing record
# with no claim check. The pins below are red at the
# implementation they judge, each staging the shape its
# finding names - the rollback pin stages the failure
# AFTER the spawn, the gap the earlier pins left.
$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $d_lock;
_write_lock('');

# The rollback deadlock: the fallback completion fails
# after the spawn (the table carries the spawner's own
# row, so the marker stage passes, but never the worker's
# row), and the start must return its error inside a
# bound - not wedge on its own arbiter. The start runs in
# a child so a hang is a failed assertion, not a hung
# suite.
{
    my $rb_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $rb_lock = File::Spec->catfile( $rb_dir, 'menu.lock' );
    my $rb_result = File::Spec->catfile( $rb_dir, 'result' );
    my $rb_worker_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $rb_script = File::Spec->catfile( $rb_dir, 'rollback-start.pl' );
    open my $rsf, '>', $rb_script or die "Unable to write rollback start '$rb_script': $!";
    print {$rsf} <<'ROLLBACK' or die "Unable to write rollback start '$rb_script': $!";
use strict;
use warnings;
use JSON::XS ();
my ( $lock_path, $worker_dir, $result_path ) = @ARGV;
$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock_path;
$ENV{TMPDIR} = '/tmp';
require Developer::Dashboard::SystemMenu::Runner;
my $worker = "$worker_dir/rb-worker.pl";
open my $wfh, '>', $worker or die "rb worker: $!";
print {$wfh} <<'WORKER';
use strict;
use warnings;
my ($state_dir) = @ARGV;
open my $efh, '>', "$state_dir/entered" or die $!;
print {$efh} "pid $$\n";
close $efh or die $!;
sleep 1 while 1;
WORKER
close $wfh or die $!;
{
    no warnings 'redefine';
    *Developer::Dashboard::GoRoutine::process_table = sub {
        return { table_absent => 0,
                 rows => [ { pid => $$, ppid => 1, state => 'S', start_token => 'OWNTOKEN' } ] };
    };
}
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [
        { name => 'build', indicator => { macmenu => JSON::XS::true, icon => "B" } },
    ] },
    platform       => 'macos',
    store          => Local::RollbackTestStore->new,
    worker_command => [ $^X, $worker, $worker_dir ],
);
my $pid = eval { $runner->start };
my $error = $@ || '';
my $outcome = $pid ? "stood $pid" : $error ? "died $error" : "yielded";
open my $rfh, '>', $result_path or die "result: $!";
print {$rfh} "$outcome\n";
close $rfh or die "result close: $!";
package Local::RollbackTestStore;
sub new { bless {}, shift }
sub list_indicators {
    return ( { name => 'build', icon => "B", status => 'ok' } );
}
1;
ROLLBACK
    close $rsf or die "Unable to close rollback start '$rb_script': $!";
    my $rb_child = spawn(
        [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
          $rb_script, $rb_lock, $rb_worker_dir, $rb_result ],
        {},
    );
    my $rb_finished = 0;
    for ( 1 .. 100 ) {
        if ( -e $rb_result || !process_running($rb_child) ) { $rb_finished = 1; last; }
        select undef, undef, undef, 0.25;
    }
    my $rb_outcome = '';
    if ( -e $rb_result ) {
        open my $rfh, '<', $rb_result or die "Unable to read rollback result '$rb_result': $!";
        $rb_outcome = <$rfh> || '';
        close $rfh;
        chomp $rb_outcome;
    }
    ok( $rb_finished && $rb_outcome ne '',
        'a start whose completion fails after the spawn returns, inside a bound (AC1)' );
    ok( $rb_outcome =~ /\Adied Unable to record the system menu instance/,
        'the rolled-back start reports its recording error (AC1)' );
    my $rb_worker_pid;
    my $rb_entered = File::Spec->catfile( $rb_worker_dir, 'entered' );
    if ( -e $rb_entered ) {
        open my $efh, '<', $rb_entered or die "Unable to read rollback entered '$rb_entered': $!";
        my $text = <$efh> || '';
        close $efh;
        ($rb_worker_pid) = $text =~ /pid ([0-9]+)/;
    }
    ok( !$rb_worker_pid || !process_running($rb_worker_pid),
        'the rolled-back start leaves no worker standing (AC1)' );
    if ( process_running($rb_child) ) {
        terminate_process( $rb_child, 'KILL' );
        wait_process($rb_child);
    }
    if ( $rb_worker_pid && process_running($rb_worker_pid) ) {
        terminate_process( $rb_worker_pid, 'KILL' );
        wait_process($rb_worker_pid);
    }
}

# The tokenless completion: a worker that publishes a
# pid-only record (an older build's shape) has not
# completed the claim - the record the claim accepts
# must carry the worker's token, or the claim completes
# it so, and no second instance stands behind it.
{
    my $tp_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $tp_worker = File::Spec->catfile( $tp_dir, 'publisher.pl' );
    open my $twf, '>', $tp_worker or die "Unable to write publisher '$tp_worker': $!";
    print {$twf} <<"PUBLISHER" or die "Unable to write publisher '$tp_worker': $!";
use strict;
use warnings;
use JSON::XS ();
my (\$state_dir) = \@ARGV;
open my \$lf, '>', '$d_lock' or die \$!;
print {\$lf} "\$\$\\n";
close \$lf or die \$!;
local \$/;
my \$json = <STDIN>;
my \$items = JSON::XS->new->utf8->decode(\$json);
open my \$efh, '>', "\$state_dir/entered.json" or die \$!;
print {\$efh} JSON::XS->new->utf8->canonical->encode(\$items);
close \$efh or die \$!;
sleep 1 while 1;
PUBLISHER
    close $twf or die "Unable to close publisher '$tp_worker': $!";
    _write_lock('');
    my $tp = _new_runner( $tp_dir, [ $^X, $tp_worker, $tp_dir ] );
    my $tp_pid = eval { $tp->start };
    ok( $tp_pid && _wait_for_file( File::Spec->catfile( $tp_dir, 'entered.json' ), 10 ),
        'a start whose worker publishes stands its worker (AC1)' );
    my $tp_record = _read_lock();
    ok( $tp_pid && $tp_record =~ /\A$tp_pid \S+\n?\z/,
        'the record the claim accepts carries the worker token: a pid-only publish is not a completion (AC1)' );
    my $tp_dir2 = tempdir( CLEANUP => 1 );
    my $tp2 = _new_runner($tp_dir2);
    my $tp2_pid = eval { $tp2->start };
    ok( !$tp2_pid && !_wait_for_file( File::Spec->catfile( $tp_dir2, 'entered.json' ), 3 ),
        'no second instance stands behind the completed record (AC1)' );
    eval { $tp->stop } if $tp_pid;
    eval { $tp2->stop } if $tp2_pid;
    _write_lock('');
}

# The zombie completion: a worker that dies at its first
# act stands as a zombie its parent never reaped, token
# and all - and is not a standing instance. The start
# reports none standing, the record does not stand
# completed in the dead worker's name, and the next
# start is not latched by it. The start runs in a child
# so the pin can watch the real table while it judges:
# the worker's row must stand at Z, actually unreaped,
# during the completion's own window - the wrapped
# table makes the completion's view deterministic, and
# the parent's watch makes the fixture honest.
{
    my $zb_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $zb_lock = File::Spec->catfile( $zb_dir, 'menu.lock' );
    my $zb_result = File::Spec->catfile( $zb_dir, 'result' );
    my $zb_script = File::Spec->catfile( $zb_dir, 'zombie-start.pl' );
    open my $zsf, '>', $zb_script or die "Unable to write zombie start '$zb_script': $!";
    print {$zsf} <<'ZCHILD' or die "Unable to write zombie start '$zb_script': $!";
use strict;
use warnings;
use JSON::XS ();
my ( $lock_path, $state_dir, $result_path ) = @ARGV;
$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock_path;
$ENV{TMPDIR} = '/tmp';
require Developer::Dashboard::SystemMenu::Runner;
my $worker = "$state_dir/dies.pl";
open my $wfh, '>', $worker or die "zb worker: $!";
print {$wfh} <<'ZWORKER';
use strict;
use warnings;
my ($state_dir) = @ARGV;
open my $pfh, '>', "$state_dir/worker-pid" or die $!;
print {$pfh} "$$
";
close $pfh or die $!;
exit 0;
ZWORKER
close $wfh or die $!;
my $pid_file = "$state_dir/worker-pid";
my $real_table = Developer::Dashboard::GoRoutine->can('process_table');
{
    no warnings 'redefine';
    *Developer::Dashboard::GoRoutine::process_table = sub {
        my $t = $real_table->();
        if ( $t && !$t->{table_absent} ) {
            my $wpid = 0;
            if ( open my $pf, '<', $pid_file ) { my $x = <$pf>; close $pf; $wpid = $x ? $x + 0 : 0; }
            for my $row ( @{ $t->{rows} || [] } ) {
                if ( $wpid && $row->{pid} && $row->{pid} == $wpid && $row->{state} && $row->{state} eq 'Z' ) {
                    # The fixture's own record, taken at the
                    # completion's lookup, before any cleanup
                    # can reap the worker: the worker stood
                    # at Z, actually unreaped, in the real
                    # table while the completion judged.
                    if ( open my $zf, '>', "$state_dir/realz" ) { print {$zf} "z\n"; close $zf; }
                }
                $row->{state} = 'Z'
                  if $row->{pid} && $row->{pid} != $$ && ( ( $row->{ppid} && $row->{ppid} == $$ ) || ( $wpid && $row->{pid} == $wpid ) );
            }
        }
        return $t;
    };
}
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [
        { name => 'build', indicator => { macmenu => JSON::XS::true, icon => "B" } },
    ] },
    platform       => 'macos',
    store          => Local::ZombieTestStore->new,
    worker_command => [ $^X, $worker, $state_dir ],
);
open my $lfh, '>', $lock_path or die "zb lock: $!";
print {$lfh} '';
close $lfh or die $!;
my $pid = eval { $runner->start };
my $error = $@ || '';
{
    no warnings 'redefine';
    *Developer::Dashboard::GoRoutine::process_table = $real_table;
}
my $record = do { open my $rf, '<', $lock_path or die "zb record: $!"; local $/; my $x = <$rf>; close $rf; defined $x ? $x : '' };
$record =~ s/
/\n/g;
my $entered_worker = "$state_dir/enters.pl";
open my $efh, '>', $entered_worker or die "zb entered worker: $!";
print {$efh} <<'ZENTER';
use strict;
use warnings;
my ($state_dir) = @ARGV;
local $/;
my $json = <STDIN>;
open my $ofh, '>', "$state_dir/entered.json" or die $!;
print {$ofh} 'in';
close $ofh or die $!;
sleep 1 while 1;
ZENTER
close $efh or die $!;
my $runner2 = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [
        { name => 'build', indicator => { macmenu => JSON::XS::true, icon => "B" } },
    ] },
    platform       => 'macos',
    store          => Local::ZombieTestStore->new,
    worker_command => [ $^X, $entered_worker, $state_dir ],
);
my $pid2 = eval { $runner2->start };
my $error2 = $@ || '';
$error2 =~ s/\s+/ /g;
$runner2->stop if $pid2;
# Publish the result by rename: the parent polls for the
# path, so existence must mean the whole result, never an
# empty file whose missing fields pass negations vacuously
# (issue 505).
my $result_tmp = "$result_path.tmp-$$";
open my $rfh, '>', $result_tmp or die "result: $!";
print {$rfh} "pid1=", ( defined $pid ? $pid : '' ), "
error1=$error
record=$record
pid2=", ( defined $pid2 ? $pid2 : '' ), "
error2=$error2
";
close $rfh or die "result close: $!";
rename $result_tmp, $result_path or die "result rename: $!";
package Local::ZombieTestStore;
sub new { bless {}, shift }
sub list_indicators { return ( { name => 'build', icon => "B", status => 'ok' } ); }
1;
ZCHILD
    close $zsf or die "Unable to close zombie start '$zb_script': $!";
    my $zb_child = spawn(
        [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
          $zb_script, $zb_lock, $zb_dir, $zb_result ],
        {},
    );
    _wait_for_pid_file( File::Spec->catfile( $zb_dir, 'worker-pid' ), 10 );
    my $zb_dead = do {
        my $text = _slurp( File::Spec->catfile( $zb_dir, 'worker-pid' ) );
        $text =~ /([0-9]+)/ ? $1 + 0 : 0;
    };
    _wait_for_file( $zb_result, 30 );
    my $zb_real_z = -e File::Spec->catfile( $zb_dir, 'realz' ) ? 1 : 0;
    my %zb_out;
    for my $line ( split /
/, _slurp($zb_result) ) {
        $zb_out{$1} = $2 if $line =~ /\A([a-z0-9]+)=(.*)\z/;
    }
    my $zb_complete = !grep { !exists $zb_out{$_} } qw(pid1 error1 record pid2 error2);
    ok( $zb_real_z && $zb_complete, 'the zombie pin establishes the worker as an actual unreaped zombie during the completion window, with a complete result (fixture)' );
    ok( !$zb_out{pid1} && !$zb_out{error1},
        'a start whose worker dies at its first act reports none standing, without an exception (AC1)' );
    ok( $zb_dead && ( $zb_out{record} // '' ) !~ /\A$zb_dead \S+/,
        'the record does not stand completed in the dead worker name (AC1)' );
    ok( $zb_complete && $zb_out{pid2} && !$zb_out{error2},
        'the dead claim does not latch: the next start stands (AC1)' );
    if ( process_running($zb_child) ) { terminate_process( $zb_child, 'KILL' ); wait_process($zb_child); }
}

# The tokenless platform: a process table that stands
# present with no rows, on a platform whose token source
# is none (the Windows shape as the platform stands), and
# a table absent altogether (the shape issue 442 makes of
# it) - neither blocks the start.
for my $shape (
    { table_absent => 0, rows => [] },
    { table_absent => 1, rows => [] },
) {
    no warnings 'redefine';
    local *Developer::Dashboard::GoRoutine::process_table = sub { return $shape };
    local *Developer::Dashboard::GoRoutine::process_table_capabilities
      = sub { return { pidfd => 0, token_source => 'none' } };
    _write_lock('');
    my $win_dir = tempdir( CLEANUP => 1 );
    my $win = _new_runner($win_dir);
    my $win_pid = eval { $win->start };
    ok( $win_pid && _wait_for_file( File::Spec->catfile( $win_dir, 'entered.json' ), 10 ),
        "a start stands on a tokenless platform (table_absent $shape->{table_absent}) (AC1)" );
    eval { $win->stop } if $win_pid;
    _write_lock('');
}

# The failed claim's retry: a spawning marker naming
# this very process with its true token, as a failed
# clear leaves behind, is this process's own abandoned
# claim - its retry takes the claim over and stands,
# where a marker naming another live process still
# yields (the Part D guard above).
{
    my $own_token = _standing_token($$);
    _write_lock("spawning $$ $own_token\n");
    my $rt_dir = tempdir( CLEANUP => 1 );
    my $rt = _new_runner($rt_dir);
    my $rt_pid = eval { $rt->start };
    ok( $rt_pid && _wait_for_file( File::Spec->catfile( $rt_dir, 'entered.json' ), 10 ),
        'a start is not latched by its own process abandoned marker: the retry stands (AC1)' );
    eval { $rt->stop } if $rt_pid;
    _write_lock('');
}

# The stale publish, judged on behaviour with the real
# worker branch: its publish is its first act, before
# the platform's menu work, so the branch can be driven
# here for exactly this. A publish matching the standing
# claim completes the record; a publish with no claim
# behind it must not move a successor's record.
{
    my $pub_items = File::Spec->catfile( $d_lock_dir, 'pub-items.json' );
    open my $pif, '>', $pub_items or die "Unable to write publish items '$pub_items': $!";
    print {$pif} JSON::XS->new->utf8->canonical->encode(
        [ { counts => { ok => 1, error => 0, running => 0, collecting => 0, total => 1 },
            menu => [ { name => 'build', icon => 'B', status => 'ok', hint => 'builds ok' } ] } ] )
      or die "Unable to write publish items '$pub_items': $!";
    close $pif or die "Unable to close publish items '$pub_items': $!";
    my $pub_service = _spawn_sleeper();
    my $spawn_branch = sub {
        my ($lock_path) = @_;
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock_path;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $d_lock_dir;
        return spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
              $core_path, 'system-menu-foreground', $pub_items, $pub_service ],
            { stdin => $pub_items } );
    };
    my $read_pub_lock = sub {
        my ($lock_path) = @_;
        open my $lfh, '<', $lock_path or return '';
        my $text = do { local $/; <$lfh> };
        close $lfh;
        return defined $text ? $text : '';
    };

    # The matching claim: a marker naming the worker's
    # own spawner stands - the service process whose pid
    # the worker is handed, which is the process that
    # wrote the marker - and the branch worker completes
    # the record with its own identity.
    my $pub_lock_a = File::Spec->catfile( $d_lock_dir, 'pub-a.lock' );
    my $pub_spawner_token = _standing_token($pub_service);
    open my $alf, '>', $pub_lock_a or die "Unable to write publish lock '$pub_lock_a': $!";
    print {$alf} "spawning $pub_service $pub_spawner_token\n"
      or die "Unable to write publish lock '$pub_lock_a': $!";
    close $alf or die "Unable to close publish lock '$pub_lock_a': $!";
    my $pub_worker_a = $spawn_branch->($pub_lock_a);
    my $pub_record_a = '';
    # Issue 551, Pavel local red 19 Dec: this polled five
    # seconds for core startup under load, unproven as
    # that red's cause because it carried no diag; the
    # sibling cell below was raised to thirty under issue
    # 505 and this one was missed, with no diag to name
    # what stood. Same bound, and the record is named.
    for ( 1 .. 120 ) {
        $pub_record_a = $read_pub_lock->($pub_lock_a);
        last if $pub_record_a =~ /\A$pub_worker_a \S+/;
        last if process_exited($pub_worker_a);
        select undef, undef, undef, 0.25;
    }
    # A worker that published and exited between the read
    # and the exit check above must be judged on the record
    # it left, not the stale read before it.
    $pub_record_a = $read_pub_lock->($pub_lock_a);
    my $pub_worker_token = _standing_token($pub_worker_a);
    diag "publish record=[$pub_record_a] worker=$pub_worker_a token=["
      . ( defined $pub_worker_token ? $pub_worker_token : 'undef' ) . ']'
      if !( defined $pub_worker_token && $pub_record_a =~ /\A$pub_worker_a \Q$pub_worker_token\E\n?\z/ );
    ok( defined $pub_worker_token && $pub_record_a =~ /\A$pub_worker_a \Q$pub_worker_token\E\n?\z/,
        'a publish matching the standing claim completes the record with the worker identity and its own token (AC1)' );
    terminate_process( $pub_worker_a, 'KILL' );
    wait_process($pub_worker_a);

    # The successor's record: a completed record stands
    # for another worker, no marker names this branch
    # worker's claim - its publish must not move it.
    my $pub_lock_b = File::Spec->catfile( $d_lock_dir, 'pub-b.lock' );
    my $pub_holder = _spawn_sleeper();
    my $pub_holder_token = _standing_token($pub_holder);
    my $pub_record_b = "$pub_holder $pub_holder_token\n";
    open my $blf, '>', $pub_lock_b or die "Unable to write publish lock '$pub_lock_b': $!";
    print {$blf} $pub_record_b or die "Unable to write publish lock '$pub_lock_b': $!";
    close $blf or die "Unable to close publish lock '$pub_lock_b': $!";
    unlink "$pub_lock_b-arbiter";
    my $pub_worker_b = $spawn_branch->($pub_lock_b);
    # Issue 505: wait for the decision itself, never a
    # fixed sleep core startup can outlast under load. The
    # arbiter file names the publish opening; the
    # superseded worker then ends, so its exit establishes
    # the decision is complete before the record is judged.
    my $pub_arbiter = _wait_for_file( "$pub_lock_b-arbiter", 30 );
    my $pub_decided = 0;
    for ( 1 .. 200 ) {
        if ( process_exited($pub_worker_b) ) { $pub_decided = 1; last; }
        select undef, undef, undef, 0.05;
    }
    ok( $pub_arbiter && $pub_decided,
        'the second worker reaches its publication decision (its publish opens the claim arbiter)' );
    ok( $read_pub_lock->($pub_lock_b) eq $pub_record_b,
        'a publish with no claim behind it preserves the standing record (AC1)' );
    # process_exited does not reap: the ended worker is
    # waited in both shapes, killed first only where it
    # never decided.
    terminate_process( $pub_worker_b, 'KILL' ) if !$pub_decided;
    wait_process($pub_worker_b);
    terminate_process( $pub_holder, 'TERM' );
    wait_process($pub_holder);
    terminate_process( $pub_service, 'TERM' );
    wait_process($pub_service);
}

# The degraded mode, from the hostile re-run of the
# composed head: where the process table cannot
# enumerate, identity is judged per process from its
# start ticks, with no state - and a worker that has
# died and stands unreaped is then judged standing by
# its token, where an enumerating table calls the same
# process dead (state Z). A dead worker is not a
# standing instance in either mode: the start takes
# over. Red at 63302786, where the degraded judgement
# yields to the zombie.
{
    my $dg_sleeper_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $dg_script = File::Spec->catfile( $dg_sleeper_dir, 'dies.pl' );
    open my $dsf, '>', $dg_script or die "Unable to write degraded sleeper '$dg_script': $!";
    print {$dsf} "sleep 1 while 1;\n" or die "Unable to write degraded sleeper '$dg_script': $!";
    close $dsf or die "Unable to close degraded sleeper '$dg_script': $!";
    my $dg_zombie = spawn( [ $^X, $dg_script ], {} );
    select undef, undef, undef, 0.5;
    my $dg_token = _standing_token($dg_zombie);
    terminate_process( $dg_zombie, 'KILL' );
    my $dg_state = '';
    for ( 1 .. 30 ) {
        my $table = Developer::Dashboard::GoRoutine::process_table();
        for my $row ( @{ $table->{rows} || [] } ) {
            $dg_state = $row->{state} if $row->{pid} && $row->{pid} == $dg_zombie;
        }
        last if $dg_state eq 'Z';
        select undef, undef, undef, 0.1;
    }
    ok( defined $dg_token && $dg_token ne '' && $dg_state eq 'Z',
        'the degraded pin establishes a matching record for an actual zombie (fixture)' );
    _write_lock("$dg_zombie $dg_token\n");
    my $dg_pid;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_table
          = sub { return { table_absent => 0, rows => [] } };
        my $dg_dir = tempdir( CLEANUP => 1 );
        my $dg = _new_runner($dg_dir);
        $dg_pid = eval { $dg->start };
        ok( $dg_pid && _wait_for_file( File::Spec->catfile( $dg_dir, 'entered.json' ), 10 ),
            'in the degraded mode a start takes over from a worker that stands unreaped and dead (AC1)' );
        eval { $dg->stop } if $dg_pid;
    }
    if ($dg_zombie) { require POSIX; waitpid( $dg_zombie, POSIX::WNOHANG() ); }
    _write_lock('');
}

# Part F - review 6356852315's holdings on the composed
# head, pinned in the hostile re-run of a7618b69, under
# Ryan's adjudication of the same day. The
# abandoned-marker finding (4934000151) carries no pin:
# the adjudication discharges it through the bounded
# shutdown below (its practical exposure runs through
# that unbounded wait), with no age bound of its own -
# an age bound trades the stall for stolen live claims.

# F1 (4934000183): the rollback's shutdown is bounded -
# a worker ignoring TERM must not wedge the start (and
# the arbiter it holds) forever; the recording error
# still reports. The claim's fate splits on the
# termination (4934631821): confirmed gone, the claim
# clears, as this fixture's killable worker is; only an
# unconfirmed termination retains it - a shape no
# fixture in this suite can stage (an unkillable,
# unreapable worker is not among its primitives), so
# the retention half is judged on the fix's code at the
# re-run, not by a pin here.
{
    my $f1_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $f1_lock = File::Spec->catfile( $f1_dir, 'menu.lock' );
    my $f1_result = File::Spec->catfile( $f1_dir, 'result' );
    my $f1_script = File::Spec->catfile( $f1_dir, 'rollback-start.pl' );
    open my $rsf, '>', $f1_script or die "Unable to write F1 start '$f1_script': $!";
    print {$rsf} <<'F1CHILD' or die "Unable to write F1 start '$f1_script': $!";
use strict;
use warnings;
use JSON::XS ();
my ( $lock_path, $state_dir, $result_path ) = @ARGV;
$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock_path;
$ENV{TMPDIR} = '/tmp';
require Developer::Dashboard::SystemMenu::Runner;
my $worker = "$state_dir/stubborn.pl";
open my $wfh, '>', $worker or die "f1 worker: $!";
print {$wfh} <<'F1WORKER';
use strict;
use warnings;
my ($state_dir) = @ARGV;
$SIG{TERM} = 'IGNORE';
open my $efh, '>', "$state_dir/worker-pid" or die $!;
print {$efh} $$;
close $efh or die $!;
sleep 1 while 1;
F1WORKER
close $wfh or die $!;
{
    no warnings 'redefine';
    *Developer::Dashboard::GoRoutine::process_table = sub {
        return { table_absent => 0,
                 rows => [ { pid => $$, ppid => 1, state => 'S', start_token => 'OWNTOKEN' } ] };
    };
}
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [
        { name => 'build', indicator => { macmenu => JSON::XS::true, icon => "B" } },
    ] },
    platform       => 'macos',
    store          => Local::F1Store->new,
    worker_command => [ $^X, $worker, $state_dir ],
);
my $pid = eval { $runner->start };
my $error = $@ || '';
my $outcome = $pid ? "stood $pid" : $error ? "died $error" : "yielded";
open my $rfh, '>', $result_path or die "result: $!";
print {$rfh} "$outcome\n";
close $rfh or die "result close: $!";
package Local::F1Store;
sub new { bless {}, shift }
sub list_indicators { return ( { name => 'build', icon => "B", status => 'ok' } ); }
1;
F1CHILD
    close $rsf or die "Unable to close F1 start '$f1_script': $!";
    my $f1_child = spawn(
        [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
          $f1_script, $f1_lock, $f1_dir, $f1_result ],
        {},
    );
    my $f1_finished = _wait_for_file( $f1_result, 80 );
    my $f1_text = $f1_finished ? _slurp($f1_result) : '';
    ok( $f1_finished && $f1_text =~ /\Adied Unable to record the system menu instance/,
        'a start rolling back from a worker that ignores TERM returns inside a bound (AC2)' );
    ok( $f1_text =~ /\Adied Unable to record the system menu instance/,
        'the rolled-back start reports its recording error (AC2)' );
    my $f1_arbiter_free = 0;
    if ( open my $afh, '>>', "$f1_lock-arbiter" ) {
        require Fcntl;
        $f1_arbiter_free = flock( $afh, Fcntl::LOCK_EX() | Fcntl::LOCK_NB() ) ? 1 : 0;
        close $afh;
    }
    ok( $f1_finished && $f1_arbiter_free,
        'the failed start does not leave the arbiter held across its wait (AC2)' );
    ok( _slurp($f1_lock) eq '',
        'a rollback whose worker is confirmed gone clears its claim (AC2)' );
    my $f1_wpid = _slurp( File::Spec->catfile( $f1_dir, 'worker-pid' ) );
    ok( $f1_wpid =~ /([0-9]+)/ && process_exited( $1 + 0 ),
        'the rollback leaves its worker exited, not merely its error reported (AC2)' );
    if ( process_running($f1_child) ) { terminate_process( $f1_child, 'KILL' ); wait_process($f1_child); }
    if ( $f1_wpid =~ /([0-9]+)/ ) { terminate_process( $1, 'KILL' ); wait_process($1); }
}

# F2 (4934000244): a worker whose publish is refused
# does not run on into the menu - judged with the real
# branch, its stderr captured through a wrapper: a
# refused worker that proceeds constructs its menu (and
# on this platform dies saying so); one that ends at
# its publish never reaches the construction.
{
    my $f2_dir = tempdir( CLEANUP => 1 );
    my $f2_err = File::Spec->catfile( $f2_dir, 'branch-stderr.txt' );
    my $f2_wrap = File::Spec->catfile( $f2_dir, 'wrap.pl' );
    open my $wfh, '>', $f2_wrap or die "Unable to write branch wrapper '$f2_wrap': $!";
    print {$wfh} "open STDERR, '>', '" . $f2_err . "' or exit 127;\nexec \$^X, \@ARGV or exit 127;\n"
      or die "Unable to write branch wrapper '$f2_wrap': $!";
    close $wfh or die "Unable to close branch wrapper '$f2_wrap': $!";
    my $f2_lock = File::Spec->catfile( $f2_dir, 'f2.lock' );
    my $f2_holder = _spawn_sleeper();
    my $f2_record = "$f2_holder " . _standing_token($f2_holder) . "\n";
    open my $lfh, '>', $f2_lock or die "Unable to write F2 lock '$f2_lock': $!";
    print {$lfh} $f2_record or die "Unable to write F2 lock '$f2_lock': $!";
    close $lfh or die "Unable to close F2 lock '$f2_lock': $!";
    my $f2_service = _spawn_sleeper();
    my $f2_items = File::Spec->catfile( $f2_dir, 'items.json' );
    open my $iif, '>', $f2_items or die "Unable to write F2 items '$f2_items': $!";
    print {$iif} JSON::XS->new->utf8->canonical->encode(
        [ { counts => { ok => 1, error => 0, running => 0, collecting => 0, total => 1 },
            menu => [ { name => 'build', icon => 'B', status => 'ok', hint => 'builds ok' } ] } ] )
      or die "Unable to write F2 items '$f2_items': $!";
    close $iif or die "Unable to close F2 items '$f2_items': $!";
    my $f2_worker;
    {
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $f2_lock;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $f2_dir;
        $f2_worker = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
              $f2_wrap, $core_path, 'system-menu-foreground', $f2_items, $f2_service ],
            { stdin => $f2_items } );
    }
    my $f2_ended = 0;
    for ( 1 .. 120 ) {
        if ( process_exited($f2_worker) ) { $f2_ended = 1; last; }
        select undef, undef, undef, 0.25;
    }
    my $f2_status;
    if ($f2_ended) { waitpid( $f2_worker, 0 ); $f2_status = $?; }
    ok( $f2_ended, 'a worker whose publish is refused ends instead of running on (AC1)' );
    ok( $f2_ended && defined $f2_status && ( $f2_status >> 8 ) != 127,
        'the ended worker ran the branch to its publication decision, not failing in its wrapper first (AC1)' );
    my $f2_err_text = _slurp($f2_err);
    ok( $f2_err_text !~ /system_menu_helper|System::Menu/,
        'the refused worker never reaches menu construction (AC1)' );
    my $f2_after = _slurp($f2_lock);
    ok( $f2_after eq $f2_record, 'the refused publish leaves the standing record untouched (AC1)' );
    if ( !$f2_ended ) { terminate_process( $f2_worker, 'KILL' ); wait_process($f2_worker); }
    terminate_process( $f2_holder, 'TERM' ); wait_process($f2_holder);
    terminate_process( $f2_service, 'TERM' ); wait_process($f2_service);
}

# F3 (4934000259): the publish's token death keys on
# the platform's capability, not on the table's
# presence - a source pin, stated as one: the branch's
# table is native and cannot be stubbed from outside
# the branch's own process on any leg the suite runs,
# so the publish block's death condition is judged
# where it stands. No death in the block may be
# conditioned on the table variable.
{
    my ($f3_span) = $core_source =~ /(my \$arbiter_path.*?close \$arbiter_fh;)/s;
    ok( $f3_span && $f3_span =~ /process_table_capabilities/
          && $f3_span !~ /die "system-menu-foreground cannot read its own start token\\n"\s*\n?\s*if [^;]*\$table/,
        'the publish keys its token requirement on the platform capability, not the table presence (AC1)' );
}

# F5 (4934000172): the worker's own publish lands the
# record - a live claim driving the real branch. Issue
# 505: the judgement is causal, never elapsed time. The
# claim grace is an iteration count whose wall duration
# expands under load, and an inode change alone cannot
# name the writer, because the fallback also renames.
# The driver therefore stands in the completion seam:
# it snapshots the spawning marker, waits until the real
# worker's record stands completed or the worker ends,
# snapshots that record, and records whether the claim
# fallback ever ran. A safety bound ends the wait; no
# assertion reads a clock.
{
    my $f5_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $f5_result = File::Spec->catfile( $f5_dir, 'result' );
    my $f5_driver = File::Spec->catfile( $f5_dir, 'drive.pl' );
    open my $dfh, '>', $f5_driver or die "Unable to write F5 driver '$f5_driver': $!";
    print {$dfh} <<'F5DRIVER' or die "Unable to write F5 driver '$f5_driver': $!";
use strict;
use warnings;
use JSON::XS ();
use Time::HiRes ();
my ( $repo, $core_path, $result_path ) = @ARGV;
require Developer::Dashboard::SystemMenu::Runner;
require Developer::Dashboard::GoRoutine;
{ package Local::F5; sub new { bless {}, shift } sub list_indicators { return () } }
my %event = ( fallback => 0 );
my $slurp = sub {
    my ($path) = @_;
    open my $fh, '<', $path or return '';
    local $/;
    my $text = <$fh>;
    close $fh;
    $text = defined $text ? $text : '';
    $text =~ s/\s+\z//;
    return $text;
};
my $orig_complete
  = Developer::Dashboard::SystemMenu::Runner->can('_complete_instance_record');
my $orig_write
  = Developer::Dashboard::SystemMenu::Runner->can('_write_instance_record');
{
    no warnings 'redefine';
    # The marker is captured where it is written, under the
    # arbiter and before the spawn: a fast worker, or a
    # driver starved after spawning, can publish before the
    # completion seam is reached, and a snapshot taken there
    # would read the completed record as the marker and
    # reject a valid publication.
    *Developer::Dashboard::SystemMenu::Runner::_write_instance_record = sub {
        my ( $self, $record ) = @_;
        my $ok = $orig_write->(@_);
        if ( $ok && $record =~ /\Aspawning / ) {
            my $lock_path = $self->_instance_lock_path;
            $event{marker}       = $slurp->($lock_path);
            $event{marker_inode} = ( stat $lock_path )[1] // '';
        }
        return $ok;
    };
    *Developer::Dashboard::SystemMenu::Runner::_complete_instance_record = sub {
        $event{fallback}++;
        return $orig_complete->(@_);
    };
    *Developer::Dashboard::SystemMenu::Runner::_record_completed_by_worker = sub {
        my ( $self, $pid, $mode ) = @_;
        my $lock_path = $self->_instance_lock_path;
        $event{worker_pid} = $pid;
        for ( 1 .. 600 ) {
            if ( $self->_record_completed_now( $pid, $mode ) ) {
                $event{record}          = $slurp->($lock_path);
                $event{publish_inode}   = ( stat $lock_path )[1] // '';
                $event{fallback_before} = $event{fallback};
                return 1;
            }
            return 0 if $self->_spawned_child_exited($pid);
            Time::HiRes::sleep(0.05);
        }
        return 0;
    };
}
my $caps = eval { Developer::Dashboard::GoRoutine::process_table_capabilities() } || {};
$event{token_required}
  = ( !defined $caps->{token_source} || $caps->{token_source} ne 'none' ) ? 1 : 0;
my $r = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [ { name => 'build', indicator => { macmenu => JSON::XS::true, icon => 'B' } } ] },
    platform => 'macos', store => Local::F5->new,
    worker_command => [ $^X, "-I$repo/lib", "-I$repo/blib/lib", "-I$repo/blib/arch", $core_path, 'system-menu-foreground' ] );
my $pid = eval { $r->start };
my $error = $@ || '';
$error =~ s/\s+/ /g;
$r->stop if $pid;
$event{start_pid}      = defined $pid ? $pid : '';
$event{error}          = $error;
$event{fallback_total} = $event{fallback};
my $tmp = "$result_path.tmp-$$";
open my $ofh, '>', $tmp or die "F5 result: $!";
for my $key (qw(worker_pid marker marker_inode record publish_inode
                fallback_before fallback_total token_required start_pid error)) {
    print {$ofh} "$key=", ( defined $event{$key} ? $event{$key} : '' ), "\n";
}
close $ofh or die "F5 result close: $!";
rename $tmp, $result_path or die "F5 result rename: $!";
F5DRIVER
    close $dfh or die "Unable to close F5 driver '$f5_driver': $!";
    _write_lock('');
    my $f5 = spawn(
        [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
          $f5_driver, $d_repo, $core_path, $f5_result ],
        { stdin => '/dev/null',
          env => { HOME => $f5_dir, DEVELOPER_DASHBOARD_CONFIGS => $f5_dir, PATH => $ENV{PATH},
                   DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK => $d_lock } } );
    _wait_for_file( $f5_result, 60 );
    my %f5_out;
    for my $line ( split /\n/, _slurp($f5_result) ) {
        $f5_out{$1} = $2 if $line =~ /\A([a-z0-9_]+)=(.*)\z/;
    }
    my $f5_complete = !grep { !exists $f5_out{$_} }
      qw(worker_pid marker marker_inode record publish_inode
         fallback_before fallback_total token_required start_pid error);
    my ( $f5_record_pid, $f5_record_token ) = split /\s+/, ( $f5_out{record} // '' );
    ok( $f5_complete && $f5_out{worker_pid}
          && ( $f5_out{marker} // '' ) =~ /\Aspawning [0-9]+(?: \S+)?\z/
          && $f5_record_pid && $f5_record_pid == $f5_out{worker_pid}
          && ( !$f5_out{token_required} || $f5_record_token )
          && !$f5_out{fallback_before},
        'the worker own publish completes the record before the claim fallback can run (AC1)' );
    ok( $f5_complete && $f5_out{marker_inode} && $f5_out{publish_inode}
          && $f5_out{publish_inode} != $f5_out{marker_inode}
          && !$f5_out{fallback_total},
        'the completed record is the worker own publish, renamed over the marker, not the claim fallback (AC1)' );
    my $f5_waited = 0;
    for ( 1 .. 20 ) { if ( !process_running($f5) ) { $f5_waited = 1; last; } select undef, undef, undef, 0.25; }
    if ( !$f5_waited && process_running($f5) ) { terminate_process( $f5, 'KILL' ); }
    wait_process($f5);
    _write_lock('');
}

# F6 (4934000197): the degraded completion - a start
# whose worker exits at once, under a table that
# cannot enumerate, reports none standing rather than
# completing a record in the dead worker's name.
{
    my $f6_dir = tempdir( CLEANUP => 1 );
    my $f6_worker = File::Spec->catfile( $f6_dir, 'dies.pl' );
    open my $dfh2, '>', $f6_worker or die "Unable to write F6 worker '$f6_worker': $!";
    print {$dfh2} "open my \$efh, '>', '" . File::Spec->catfile( $f6_dir, 'entered' ) . "' or die \$!;\nprint {\$efh} \$\$; close \$efh;\n"
      or die "Unable to write F6 worker '$f6_worker': $!";
    close $dfh2 or die "Unable to close F6 worker '$f6_worker': $!";
    _write_lock('');
    my $f6_pid;
    my $f6_error = '';
    {
        # The fixture carries its own spawner-token lookup
        # (from the real table, captured before the stub),
        # so the start's own-token capture succeeds on the
        # fixture's terms on any platform and the only path
        # under test is the worker completion itself: a
        # pre-spawn death would throw, and is excluded by
        # the error assertion below (4934631858).
        my $real_table = Developer::Dashboard::GoRoutine->can('process_table');
        require Developer::Dashboard::CollectorRunner;
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_table
          = sub { return { table_absent => 0, rows => [] } };
        local *Developer::Dashboard::CollectorRunner::_process_start_ticks_posix = sub {
            my ( $class, $pid ) = @_;
            my $t = $real_table->();
            return undef if !$t || $t->{table_absent};
            for my $row ( @{ $t->{rows} || [] } ) {
                return $row->{start_token} if $row->{pid} && $row->{pid} == $pid;
            }
            return undef;
        };
        my $f6 = _new_runner( $f6_dir, [ $^X, $f6_worker, $f6_dir ] );
        $f6_pid = eval { $f6->start };
        $f6_error = $@ || '';
        eval { $f6->stop } if $f6_pid;
    }
    my $f6_worker_pid = _slurp( File::Spec->catfile( $f6_dir, 'entered' ) );
    ok( $f6_worker_pid =~ /[0-9]+/ && process_exited( $f6_worker_pid + 0 ),
        'the degraded-completion fixture establishes that its worker ran and exited (fixture)' );
    ok( !$f6_pid && !$f6_error,
        'in the degraded mode a start whose worker has already ended reports none standing, without an exception (AC1)' );
    _write_lock('');
}

# F7 (4934000209): one account, one lock - where no
# passwd home exists, the derivation must not ride on
# the HOME environment: the same account under two
# HOME values derives one path.
{
    my $f7_a = tempdir( CLEANUP => 1 );
    my $f7_b = tempdir( CLEANUP => 1 );
    my ( $f7_path_a, $f7_path_b );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::SystemMenu::Runner::passwd_home_directory = sub { return undef };
        my $saved_seam = $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};
        delete $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};
        my $f7_runner = _new_runner( tempdir( CLEANUP => 1 ) );
        { local $ENV{HOME} = $f7_a; $f7_path_a = $f7_runner->_instance_lock_path; }
        { local $ENV{HOME} = $f7_b; $f7_path_b = $f7_runner->_instance_lock_path; }
        $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $saved_seam if defined $saved_seam;
    }
    ok( defined $f7_path_a && defined $f7_path_b && $f7_path_a eq $f7_path_b,
        'the lock path does not ride on the HOME environment where no passwd home exists (AC1)' );
}

# F8 (4934000221): a failed table read must not widen
# a judgement - a contender whose mode was read from a
# working table, judging while the table read fails,
# still judges identity: a live process at the
# record's pid with a foreign token is not standing.
{
    my $f8_dir = tempdir( CLEANUP => 1 );
    _write_lock('');
    my $f8 = _new_runner($f8_dir);
    my $f8_pid = $f8->start;
    my $f8_token = ( split / /, _read_lock() )[1];
    chomp $f8_token if defined $f8_token;
    terminate_process( $f8_pid, 'KILL' ); wait_process($f8_pid);
    my $f8_sleeper = _spawn_sleeper();
    _write_lock("$f8_sleeper $f8_token\n");
    my $f8_verdict;
    {
        my $f8_contender = _new_runner($f8_dir);
        my $f8_mode = $f8_contender->_token_mode;
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_table = sub { die "table gone\n" };
        $f8_verdict = $f8_contender->_standing_instance_alive( $f8_sleeper, $f8_token );
    }
    ok( !$f8_verdict, 'a failed table read does not widen the judgement to existence only (AC1)' );
    terminate_process( $f8_sleeper, 'TERM' ); wait_process($f8_sleeper);
    _write_lock('');
}

# F9 (4934000235): stop clears only its own record -
# the comparison carries the token: a record naming
# this runner's worker pid with a foreign token is a
# successor's, and survives this runner's stop.
{
    my $f9_dir = tempdir( CLEANUP => 1 );
    _write_lock('');
    my $f9 = _new_runner($f9_dir);
    my $f9_pid = $f9->start;
    terminate_process( $f9_pid, 'KILL' ); wait_process($f9_pid);
    _write_lock("$f9_pid FOREIGNTOKEN\n");
    $f9->stop;
    ok( _read_lock() =~ /\A$f9_pid FOREIGNTOKEN/,
        'stop leaves a successor record standing at the recycled pid (AC1)' );
    _write_lock('');
}

# F10 (4934000280): the service's start token is
# handed to the worker, not captured by it after
# bootstrap - the worker receives, among its argv or
# its environment, the token of the process that
# spawned it.
{
    my $f10_dir = tempdir( CLEANUP => 1 );
    my $f10_worker = File::Spec->catfile( $f10_dir, 'records.pl' );
    open my $rfh, '>', $f10_worker or die "Unable to write F10 worker '$f10_worker': $!";
    print {$rfh} "local \$/; my \$j = <STDIN>;\nopen my \$ofh, '>', '" . File::Spec->catfile( $f10_dir, 'received.txt' ) . "' or die \$!;\n"
      . "print {\$ofh} join( \"\\n\", \@ARGV ), \"\\n--ENV--\\n\", join( \"\\n\", map { \"\$_=\$ENV{\$_}\" } sort keys \%ENV );\nclose \$ofh;\nsleep 1 while 1;\n"
      or die "Unable to write F10 worker '$f10_worker': $!";
    close $rfh or die "Unable to close F10 worker '$f10_worker': $!";
    _write_lock('');
    my $f10 = _new_runner( $f10_dir, [ $^X, $f10_worker, $f10_dir ] );
    my $f10_pid = $f10->start;
    _wait_for_file( File::Spec->catfile( $f10_dir, 'received.txt' ), 10 );
    my $f10_received = _slurp( File::Spec->catfile( $f10_dir, 'received.txt' ) );
    my $f10_token = _standing_token($$);
    ok( defined $f10_token && $f10_received =~ /\Q$f10_token\E/,
        'the worker receives the service start token from its spawner (AC2)' );
    eval { $f10->stop };
    _write_lock('');
}

# Part G - review 6357311913, staged in the hostile
# re-run of Felix's Part F round: the Major against the
# implementation, and the full-record state read.

# G1 (4934382708, Major): a lookup that cannot decide
# preserves the record - a contender whose table cannot
# enumerate and whose per-process source cannot read
# (the macOS shape when a first table read fails: the
# fallback source is procfs, which is not there) must
# not remove a live worker's record. Takeover is for a
# confirmed end or a token that differs, never for an
# unreadable one.
{
    my $g1_dir = tempdir( CLEANUP => 1 );
    _write_lock('');
    my $g1 = _new_runner($g1_dir);
    my $g1_pid = $g1->start;
    my $g1_record = _read_lock();
    my $g1_contender_pid;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_table
          = sub { return { table_absent => 0, rows => [] } };
        local *Developer::Dashboard::CollectorRunner::_process_start_ticks_posix
          = sub { return undef };
        # The degraded token read also routes through the
        # native per-pid read where procfs is absent; close
        # that route for every pid but this process's own,
        # in H4's selective shape, so the identity staged
        # here is unreadable on macOS as on Linux (493
        # follow-up, the G1/H1 correction).
        my $real_row = Developer::Dashboard::GoRoutine->can('process_row');
        local *Developer::Dashboard::GoRoutine::process_row = sub {
            my ($pid) = @_;
            return $real_row->($pid) if defined $pid && $pid == $$;
            return undef;
        };
        my $g1_contender = _new_runner($g1_dir);
        $g1_contender_pid = eval { $g1_contender->start };
        eval { $g1_contender->stop } if $g1_contender_pid;
    }
    ok( _read_lock() eq $g1_record && process_running($g1_pid),
        'a lookup that cannot decide whether the recorded worker is alive preserves its record (AC1)' );
    eval { $g1->stop };
    _write_lock('');
}

# G2 (4934382716): the degraded state read reads the
# whole stat record - a worker whose process name
# carries a newline puts its state after the first
# newline, and a one-line read returns no state, so
# the zombie is yielded to by its token. The pin names
# its worker so, lets it die unreaped, and requires
# the degraded takeover.
{
    my $g2_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    require Config;
    my $g2_prctl = $Config::Config{archname} =~ /x86_64/ ? 157
      : $Config::Config{archname} =~ /aarch64|arm64/ ? 167
      : undef;
    my $g2_zombie;
  SKIP: {
        skip 'no prctl syscall number for this architecture', 2 if !defined $g2_prctl;
    my $g2_script = File::Spec->catfile( $g2_dir, 'named.pl' );
    open my $nfh, '>', $g2_script or die "Unable to write G2 worker '$g2_script': $!";
    print {$nfh} "my \$name = \"a\\nb)\\x01c\\0\";\nsyscall( $g2_prctl, 15, \$name, 0, 0, 0 );\n"
      . "open my \$efh, '>', '" . File::Spec->catfile( $g2_dir, 'worker-pid' ) . "' or die \$!;\n"
      . "print {\$efh} \$\$; close \$efh;\n"
      or die "Unable to write G2 worker '$g2_script': $!";
    close $nfh or die "Unable to close G2 worker '$g2_script': $!";
    $g2_zombie = spawn( [ $^X, $g2_script ], {} );
    _wait_for_pid_file( File::Spec->catfile( $g2_dir, 'worker-pid' ), 10 );
    select undef, undef, undef, 0.5;
    require Developer::Dashboard::CollectorRunner;
    my $g2_ticks = Developer::Dashboard::CollectorRunner->_process_start_ticks_posix($g2_zombie);
    my $g2_raw = _slurp("/proc/$g2_zombie/stat");
    my $g2_open = index( $g2_raw, '(' );
    my $g2_close = rindex( $g2_raw, ')' );
    my $g2_name = ( $g2_open >= 0 && $g2_close > $g2_open )
      ? substr( $g2_raw, $g2_open + 1, $g2_close - $g2_open - 1 ) : '';
    my ($g2_state) = substr( $g2_raw, $g2_close + 1 ) =~ /\A\s*(\S+)/;
    my $g2_staged = index( $g2_name, "\n" ) >= 0 && defined $g2_state && $g2_state eq 'Z' && defined $g2_ticks;
        skip 'the newline-named staging did not take on this platform', 2
          if !$g2_staged;
        ok( $g2_staged,
            'the newline-named zombie staging is established (fixture)' );
        _write_lock("$g2_zombie $g2_ticks\n");
        my $g2_pid;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table
              = sub { return { table_absent => 0, rows => [] } };
            my $g2 = _new_runner($g2_dir);
            $g2_pid = eval { $g2->start };
            ok( $g2_pid && _wait_for_file( File::Spec->catfile( $g2_dir, 'entered.json' ), 10 ),
                'in the degraded mode a start takes over from a newline-named worker that stands unreaped and dead (AC1)' );
            eval { $g2->stop } if $g2_pid;
        }
        _write_lock('');
    }
    if ($g2_zombie) { wait_process($g2_zombie); }
}

# Part H - review 6358096949, staged in the hostile
# re-run at 88a71604: eleven findings on the composed
# implementation. Each pin below is designed red at
# that head.

# H1 (4935045788, Major): the claim's marker branch
# yields on an undecided spawner lookup, as the
# completed-record branch already does - takeover is
# for a spawner confirmed ended or differing, never
# for one whose identity could not be read.
{
    my $h1_spawner = _spawn_sleeper();
    my $h1_token = _standing_token($h1_spawner);
    _write_lock("spawning $h1_spawner $h1_token\n");
    my $h1_pid;
    my $h1_error = '';
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_table
          = sub { return { table_absent => 0, rows => [] } };
        my $real_ticks = Developer::Dashboard::CollectorRunner->can('_process_start_ticks_posix');
        local *Developer::Dashboard::CollectorRunner::_process_start_ticks_posix = sub {
            my ( $class, $pid ) = @_;
            return $class->$real_ticks($pid) if $pid == $$;
            return undef;
        };
        # As in G1: the native per-pid route stands open
        # where procfs is absent, so close it selectively
        # too, or the spawner identity staged as
        # undecidable is read through it on macOS (493
        # follow-up, the G1/H1 correction).
        my $real_row = Developer::Dashboard::GoRoutine->can('process_row');
        local *Developer::Dashboard::GoRoutine::process_row = sub {
            my ($pid) = @_;
            return $real_row->($pid) if defined $pid && $pid == $$;
            return undef;
        };
        my $h1 = _new_runner($d_lock_dir);
        $h1_pid = eval { $h1->start };
        $h1_error = $@ || '';
        eval { $h1->stop } if $h1_pid;
    }
    ok( !$h1_pid && !$h1_error,
        'a contender yields when the standing spawner identity cannot be decided (AC1)' );
    ok( _read_lock() eq "spawning $h1_spawner $h1_token\n",
        'the undecided spawner marker stands untouched (AC1)' );
    terminate_process( $h1_spawner, 'TERM' ); wait_process($h1_spawner);
    _write_lock('');
}

# H2 (4935045804, Major): a live worker whose row is
# missing from an otherwise available table read - the
# collector skips a failed per-process read and still
# reports the table - is not a confirmed exit. The
# contender yields and the record stands.
{
    my $h2_worker = _spawn_sleeper();
    my $h2_token = _standing_token($h2_worker);
    _write_lock("$h2_worker $h2_token\n");
    my $h2_pid;
    my $h2_error = '';
    {
        my $own_token = _standing_token($$);
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_table = sub {
            return { table_absent => 0,
                     rows => [ { pid => $$, ppid => 1, state => 'S', start_token => $own_token } ] };
        };
        my $h2 = _new_runner($d_lock_dir);
        $h2_pid = eval { $h2->start };
        $h2_error = $@ || '';
        eval { $h2->stop } if $h2_pid;
    }
    ok( !$h2_pid && !$h2_error,
        'a contender does not take over from a live worker whose row the table omits (AC1)' );
    ok( _read_lock() eq "$h2_worker $h2_token\n",
        'the omitted worker record stands untouched (AC1)' );
    terminate_process( $h2_worker, 'TERM' ); wait_process($h2_worker);
    _write_lock('');
}

# H3 (4935045696, Major): the fallback completion
# writes only over this start's own marker - where a
# successor's claim has replaced it during the grace,
# the completion leaves that record intact and unwinds
# this start's worker instead.
{
    my $h3_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $h3_lock = File::Spec->catfile( $h3_dir, 'menu.lock' );
    open my $hlf, '>', $h3_lock or die "Unable to write H3 lock '$h3_lock': $!";
    print {$hlf} '';
    close $hlf or die "Unable to close H3 lock '$h3_lock': $!";
    my $h3_holder = _spawn_sleeper();
    my $h3_record = "$h3_holder " . _standing_token($h3_holder) . "\n";
    my $h3_worker = File::Spec->catfile( $h3_dir, 'sleeper.pl' );
    open my $hwf, '>', $h3_worker or die "Unable to write H3 worker '$h3_worker': $!";
    print {$hwf} "open my \$pfh, '>', '" . File::Spec->catfile( $h3_dir, 'worker-pid' )
      . "' or die \$!;\nprint {\$pfh} \$\$; close \$pfh;\nsleep 1 while 1;\n"
      or die "Unable to write H3 worker '$h3_worker': $!";
    close $hwf or die "Unable to close H3 worker '$h3_worker': $!";
    my $h3_helper = File::Spec->catfile( $h3_dir, 'replace.pl' );
    open my $hhf, '>', $h3_helper or die "Unable to write H3 helper '$h3_helper': $!";
    print {$hhf} "use Fcntl qw(:flock);\nmy ( \$lock, \$record ) = \@ARGV;\n"
      . "for ( 1 .. 500 ) { my \$c = do { open my \$rf, '<', \$lock or next; local \$/; my \$x = <\$rf>; close \$rf; \$x // '' };"
      . " if ( \$c =~ /\\Aspawning/ ) { open my \$af, '>>', \"\$lock-arbiter\" or die \$!; flock( \$af, LOCK_EX ) or die \$!;"
      . " open my \$wf, '>', \$lock or die \$!; print {\$wf} \$record; close \$wf or die \$!; close \$af; open my \$rcf, '>', \"\$lock.installed\" or die \$!; print {\$rcf} 'installed'; close \$rcf; exit 0; }"
      . " select undef, undef, undef, 0.01; }\nexit 1;\n"
      or die "Unable to write H3 helper '$h3_helper': $!";
    close $hhf or die "Unable to close H3 helper '$h3_helper': $!";
    my $h3_help_pid = spawn( [ $^X, $h3_helper, $h3_lock, $h3_record ], {} );
    my ( $h3_pid, $h3_error, $h3_spawned );
    {
        no warnings 'redefine';
        my $real_spawn = Developer::Dashboard::SystemMenu::Runner->can('spawn');
        local *Developer::Dashboard::SystemMenu::Runner::spawn = sub {
            my $p = $real_spawn->(@_); $h3_spawned = $p; return $p;
        };
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $h3_lock;
        my $h3 = _new_runner( $h3_dir, [ $^X, $h3_worker, $h3_dir ] );
        $h3_pid = eval { $h3->start };
        $h3_error = $@ || '';
        eval { $h3->stop } if $h3_pid;
    }
    wait_process($h3_help_pid);
    ok( -e "$h3_lock.installed",
        'the successor record was installed before the start reached its decision (H3 fixture)' );
    my $h3_wpid = _slurp( File::Spec->catfile( $h3_dir, 'worker-pid' ) );
    ok( _slurp($h3_lock) eq $h3_record,
        'the fallback completion leaves a successor claim intact (AC1)' );
    # Cover 48: the correct unwind may kill the worker
    # before its first act, so worker-pid may legitimately
    # never be written. Judge the established state: no
    # pid, no error (unconfirmed shutdown dies), and a
    # written worker pid exited.
    ok( !$h3_pid && $h3_error eq q{}
          && $h3_spawned && process_exited($h3_spawned),
        q{the start whose claim was replaced unwinds its worker and stands nothing (AC1)} )
      or diag qq{h3 pid=} . ($h3_pid // q{undef}) . qq{ error=[$h3_error] wpid=[$h3_wpid]};
    if ( $h3_wpid =~ /([0-9]+)/ && !process_exited( $1 + 0 ) ) { terminate_process( $1 + 0, 'KILL' ); wait_process( $1 + 0 ); }
    terminate_process( $h3_holder, 'TERM' ); wait_process($h3_holder);
}

# H4 (4935045706, Major): a failed start clears only
# its own claim - the same replacement as H3, over a
# completion that errors: the unwind must not clear
# the successor's record standing in the lock.
{
    my $h4_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $h4_lock = File::Spec->catfile( $h4_dir, 'menu.lock' );
    open my $hlf, '>', $h4_lock or die "Unable to write H4 lock '$h4_lock': $!";
    print {$hlf} '';
    close $hlf or die "Unable to close H4 lock '$h4_lock': $!";
    my $h4_holder = _spawn_sleeper();
    my $h4_record = "$h4_holder " . _standing_token($h4_holder) . "\n";
    my $h4_worker = File::Spec->catfile( $h4_dir, 'sleeper.pl' );
    open my $hwf, '>', $h4_worker or die "Unable to write H4 worker '$h4_worker': $!";
    print {$hwf} "open my \$pfh, '>', '" . File::Spec->catfile( $h4_dir, 'worker-pid' )
      . "' or die \$!;\nprint {\$pfh} \$\$; close \$pfh;\nsleep 1 while 1;\n"
      or die "Unable to write H4 worker '$h4_worker': $!";
    close $hwf or die "Unable to close H4 worker '$h4_worker': $!";
    my $h4_helper = File::Spec->catfile( $h4_dir, 'replace.pl' );
    open my $hhf, '>', $h4_helper or die "Unable to write H4 helper '$h4_helper': $!";
    print {$hhf} "use Fcntl qw(:flock);\nmy ( \$lock, \$record ) = \@ARGV;\n"
      . "for ( 1 .. 500 ) { my \$c = do { open my \$rf, '<', \$lock or next; local \$/; my \$x = <\$rf>; close \$rf; \$x // '' };"
      . " if ( \$c =~ /\\Aspawning/ ) { open my \$af, '>>', \"\$lock-arbiter\" or die \$!; flock( \$af, LOCK_EX ) or die \$!;"
      . " open my \$wf, '>', \$lock or die \$!; print {\$wf} \$record; close \$wf or die \$!; close \$af; open my \$rcf, '>', \"\$lock.installed\" or die \$!; print {\$rcf} 'installed'; close \$rcf; exit 0; }"
      . " select undef, undef, undef, 0.01; }\nexit 1;\n"
      or die "Unable to write H4 helper '$h4_helper': $!";
    close $hhf or die "Unable to close H4 helper '$h4_helper': $!";
    my $h4_help_pid = spawn( [ $^X, $h4_helper, $h4_lock, $h4_record ], {} );
    my ( $h4_pid, $h4_error );
    {
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $h4_lock;
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_table
          = sub { return { table_absent => 0, rows => [] } };
        my $real_ticks = Developer::Dashboard::CollectorRunner->can('_process_start_ticks_posix');
        local *Developer::Dashboard::CollectorRunner::_process_start_ticks_posix = sub {
            my ( $class, $pid ) = @_;
            return $class->$real_ticks($pid) if $pid == $$;
            return undef;
        };
        my $real_row = Developer::Dashboard::GoRoutine->can('process_row');
        local *Developer::Dashboard::GoRoutine::process_row = sub {
            my ($pid) = @_;
            return $real_row->($pid) if defined $pid && $pid == $$;
            return undef;
        };
        my $h4 = _new_runner( $h4_dir, [ $^X, $h4_worker, $h4_dir ] );
        $h4_pid = eval { $h4->start };
        $h4_error = $@ || '';
    }
    wait_process($h4_help_pid);
    ok( -e "$h4_lock.installed",
        'the successor record was installed before the start reached its decision (H4 fixture)' );
    ok( $h4_error =~ /Unable to record the system menu instance/,
        'the H4 start fails at its completion, as staged (fixture)' );
    ok( _slurp($h4_lock) eq $h4_record,
        'the failed start leaves the successor claim standing (AC1)' );
    my $h4_wpid = _slurp( File::Spec->catfile( $h4_dir, 'worker-pid' ) );
    if ( $h4_wpid =~ /([0-9]+)/ && !process_exited( $1 + 0 ) ) { terminate_process( $1 + 0, 'KILL' ); wait_process( $1 + 0 ); }
    terminate_process( $h4_holder, 'TERM' ); wait_process($h4_holder);
}

# H5 (4935045838, Major): stop does not clear the
# claim or report success when the worker's shutdown
# cannot be confirmed - the platform here reports the
# worker unconfirmable throughout, so the record must
# stand and the failure must surface.
{
    my $h5 = _new_runner($d_lock_dir);
    my $h5_pid = $h5->start;
    my $h5_record = _read_lock();
    my ( $h5_ok, $h5_error );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_exited = sub { return 0 };
        local *Developer::Dashboard::SystemMenu::Runner::process_running = sub { return 1 };
        $h5_ok = eval { $h5->stop };
        $h5_error = $@ || '';
    }
    ok( $h5_error ne '' || !$h5_ok,
        'stop reports an unconfirmed shutdown as a failure, not a success (AC2)' );
    ok( _read_lock() eq $h5_record && $h5_record ne '',
        'stop leaves the claim standing when the shutdown is unconfirmed (AC2)' );
    if ( $h5_pid && !process_exited($h5_pid) ) { terminate_process( $h5_pid, 'KILL' ); wait_process($h5_pid); }
    _write_lock('');
}

# H6 (4935045685, Minor): a start that cannot acquire
# its validation arbiter unwinds the worker it spawned
# before the error propagates - the arbiter path is
# replaced by a directory during the grace, so the
# validation open fails after a worker stands spawned.
{
    my $h6_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $h6_lock = File::Spec->catfile( $h6_dir, 'menu.lock' );
    open my $hlf, '>', $h6_lock or die "Unable to write H6 lock '$h6_lock': $!";
    print {$hlf} '';
    close $hlf or die "Unable to close H6 lock '$h6_lock': $!";
    my $h6_worker = File::Spec->catfile( $h6_dir, 'sleeper.pl' );
    open my $hwf, '>', $h6_worker or die "Unable to write H6 worker '$h6_worker': $!";
    print {$hwf} "open my \$pfh, '>', '" . File::Spec->catfile( $h6_dir, 'worker-pid' )
      . "' or die \$!;\nprint {\$pfh} \$\$; close \$pfh;\nsleep 1 while 1;\n"
      or die "Unable to write H6 worker '$h6_worker': $!";
    close $hwf or die "Unable to close H6 worker '$h6_worker': $!";
    my $h6_helper = File::Spec->catfile( $h6_dir, 'swap.pl' );
    open my $hhf, '>', $h6_helper or die "Unable to write H6 helper '$h6_helper': $!";
    print {$hhf} "my ( \$lock ) = \@ARGV;\n"
      . "for ( 1 .. 500 ) { my \$c = do { open my \$rf, '<', \$lock or next; local \$/; my \$x = <\$rf>; close \$rf; \$x // '' };"
      . " if ( \$c =~ /\\Aspawning/ ) { unlink \"\$lock-arbiter\"; mkdir \"\$lock-arbiter\" or die \$!; exit 0; }"
      . " select undef, undef, undef, 0.01; }\nexit 1;\n"
      or die "Unable to write H6 helper '$h6_helper': $!";
    close $hhf or die "Unable to close H6 helper '$h6_helper': $!";
    my $h6_help_pid = spawn( [ $^X, $h6_helper, $h6_lock ], {} );
    my ( $h6_pid, $h6_error );
    {
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $h6_lock;
        my $h6 = _new_runner( $h6_dir, [ $^X, $h6_worker, $h6_dir ] );
        $h6_pid = eval { $h6->start };
        $h6_error = $@ || '';
    }
    wait_process($h6_help_pid);
    my $h6_wpid = _slurp( File::Spec->catfile( $h6_dir, 'worker-pid' ) );
    ok( $h6_error =~ /Unable to open system menu instance arbiter/ && !$h6_pid,
        'the H6 start fails at its validation arbiter open, as staged (fixture)' );
    ok( $h6_wpid =~ /([0-9]+)/ && process_exited( $1 + 0 ),
        'the failed validation unwinds the spawned worker before the error propagates (AC2)' );
    if ( $h6_wpid =~ /([0-9]+)/ && !process_exited( $1 + 0 ) ) { terminate_process( $1 + 0, 'KILL' ); wait_process( $1 + 0 ); }
    rmdir "$h6_lock-arbiter";
}

# H7 (4935045751, Minor): a worker that publishes and
# dies inside the grace is not a standing instance -
# the published path judges the worker's life as the
# fallback path does. The fake worker completes the
# record in the publish shape and exits at once; it
# takes its token from the platform table and holds
# the validation arbiter across the rename, and a live
# publisher stands as the control. The arbiter alone
# is no death barrier (proof 1270, tests 107-108): it
# proves the rename is finished, not that the
# publisher has ended - an exiting publisher can
# release it in its exit tail, token intact and not
# yet a zombie, and the ruled behaviour there is that
# it reads standing and the next contender takes its
# record over dead. This pin judges the other side of
# that ruling, the publisher confirmed ended before
# validation reads it, so the fixture must stage that
# ordering rather than race the exit tail: a barrier
# at the table boundary validation cannot skip, in
# L2's shape below, settles the publisher's row to Z
# or gone before any read validation makes can
# observe the window.
{
    my $h7_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $h7_published = File::Spec->catfile( $h7_dir, 'published' );
    my $h7_worker = File::Spec->catfile( $h7_dir, 'publishes.pl' );
    open my $pwf, '>', $h7_worker or die "Unable to write H7 worker '$h7_worker': $!";
    print {$pwf} "use Fcntl qw(:flock);\n"
      . "require Developer::Dashboard::GoRoutine;\n"
      . "my \$table = Developer::Dashboard::GoRoutine::process_table();\n"
      . "my ( \$row ) = grep { \$_->{pid} && \$_->{pid} == \$\$ } \@{ \$table->{rows} || [] };\n"
      . "my \$token = \$row ? \$row->{start_token} : undef;\n"
      . "open my \$nf, '>', '" . File::Spec->catfile( $h7_dir, 'publisher-note' ) . "' or die \$!;\n"
      . "print {\$nf} 'pid=', \$\$, ' token=', ( defined \$token ? \$token : 'UNDEF' ), \"\n\"; close \$nf or die \$!;\n"
      . "my \$lock = \$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};\n"
      . "open my \$af, '>>', \"\$lock-arbiter\" or die \$!; flock( \$af, LOCK_EX ) or die \$!;\n"
      . "my \$tmp = \"\$lock.completing-\$\$\";\n"
      . "open my \$tf, '>', \$tmp or die \$!; print {\$tf} \"\$\$ \$token\n\"; close \$tf or die \$!;\n"
      . "rename \$tmp, \$lock or die \$!;\n"
      . "open my \$gf, '>', '$h7_published.tmp-' . \$\$ or die \$!; print {\$gf} \$\$; close \$gf or die \$!;\n"
      . "rename '$h7_published.tmp-' . \$\$, '$h7_published' or die \$!;\n"
      . "exit 0;\n"
      or die "Unable to write H7 worker '$h7_worker': $!";
    close $pwf or die "Unable to close H7 worker '$h7_worker': $!";
    _write_lock('');
    my $h7 = _new_runner( $h7_dir, [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $h7_worker ] );
    my ( $h7_pid, $h7_error );
    my $h7_exit_confirmed = 0;
    {
        no warnings 'redefine';
        # The death barrier, keyed on the flag the worker
        # stands only after its rename, still holding the
        # arbiter: before the flag every read passes
        # through untouched, so the barrier can never
        # wait on a worker blocked on an arbiter this
        # start holds, and after it the worker's exit is
        # already its next act, owing nothing to any
        # lock. A read that finds the publisher still
        # standing in its exit tail waits, bounded, and
        # reads again; the snapshot served is always a
        # real one, its row at Z or the row gone with the
        # child's own exit or bare absence confirming it
        # - a missing row alone confirms nothing, since
        # validation rightly leaves that undecided while
        # the process stands. Nothing here judges for
        # the code: the claim, the liveness judgement and
        # the clear are the product's, on evidence the
        # platform really gave.
        my $real_table = \&Developer::Dashboard::GoRoutine::process_table;
        my $real_exited = \&Developer::Dashboard::GoRoutine::process_exited;
        local *Developer::Dashboard::GoRoutine::process_table = sub {
            my $table = $real_table->(@_);
            return $table if $h7_exit_confirmed || !-e $h7_published;
            my ($pub_pid) = _slurp($h7_published) =~ /([0-9]+)/;
            return $table if !$pub_pid;
            for my $try ( 1 .. 41 ) {
                my ($row) = grep { $_->{pid} && $_->{pid} == $pub_pid } @{ $table->{rows} || [] };
                if ( ( $row && ( $row->{state} // '' ) eq 'Z' )
                    || ( !$row && ( $real_exited->($pub_pid) || !process_running($pub_pid) ) ) )
                {
                    $h7_exit_confirmed = 1;
                    last;
                }
                last if $try == 41;
                select undef, undef, undef, 0.25;
                $table = $real_table->(@_);
            }
            return $table;
        };
        $h7_pid = eval { $h7->start };
        $h7_error = $@ || '';
    }
    my $h7_note = _slurp( File::Spec->catfile( $h7_dir, 'publisher-note' ) );
    ok( $h7_note =~ /token=\S+/ && $h7_note !~ /UNDEF/,
        'the H7 publisher read its token from the platform table (fixture)' );
    ok( $h7_exit_confirmed,
        'the H7 publisher stands confirmed ended, row at Z or gone, before validation reads it (fixture)' );
    ok( !$h7_pid && !$h7_error,
        'a start whose worker publishes and dies inside the grace reports none standing (AC1)' );
    ok( _read_lock() eq '',
        'the dead publisher claim is cleared, not left standing (AC1)' );
    ok( $h7_note =~ /pid=([0-9]+)/ && process_exited( $1 + 0 ),
        'the H7 publisher is confirmed exited after its publication (fixture)' );
    eval { $h7->stop } if $h7_pid;
    _write_lock('');
}

# H7 control: a publisher that stays alive is a
# standing instance - the liveness judgement must not
# over-clear a live publication.
{
    my $h7c_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $h7c_worker = File::Spec->catfile( $h7c_dir, 'publishes-stays.pl' );
    open my $pwf, '>', $h7c_worker or die "Unable to write H7 control worker '$h7c_worker': $!";
    print {$pwf} "use Fcntl qw(:flock);\n"
      . "require Developer::Dashboard::GoRoutine;\n"
      . "my \$table = Developer::Dashboard::GoRoutine::process_table();\n"
      . "my ( \$row ) = grep { \$_->{pid} && \$_->{pid} == \$\$ } \@{ \$table->{rows} || [] };\n"
      . "my \$token = \$row ? \$row->{start_token} : undef;\n"
      . "open my \$nf, '>', '" . File::Spec->catfile( $h7c_dir, 'publisher-note' ) . "' or die \$!;\n"
      . "print {\$nf} 'pid=', \$\$, ' token=', ( defined \$token ? \$token : 'UNDEF' ), \"\\n\"; close \$nf or die \$!;\n"
      . "my \$lock = \$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};\n"
      . "open my \$af, '>>', \"\$lock-arbiter\" or die \$!; flock( \$af, LOCK_EX ) or die \$!;\n"
      . "my \$tmp = \"\$lock.completing-\$\$\";\n"
      . "open my \$tf, '>', \$tmp or die \$!; print {\$tf} \"\$\$ \$token\n\"; close \$tf or die \$!;\n"
      . "rename \$tmp, \$lock or die \$!;\n"
      . "select undef, undef, undef, 0.3;\n"
      . "close \$af;\n"
      . "sleep 1 while 1;\n"
      or die "Unable to write H7 control worker '$h7c_worker': $!";
    print {$pwf} "require Developer::Dashboard::GoRoutine;\n"
      . "my \$table = Developer::Dashboard::GoRoutine::process_table();\n"
      . "my ( \$row ) = grep { \$_->{pid} && \$_->{pid} == \$\$ } \@{ \$table->{rows} || [] };\n"
      . "my \$token = \$row ? \$row->{start_token} : undef;\n"
      . "my \$lock = \$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};\n"
      . "my \$tmp = \"\$lock.completing-\$\$\";\n"
      . "open my \$tf, '>', \$tmp or die \$!; print {\$tf} \"\$\$ \$token\n\"; close \$tf or die \$!;\n"
      . "rename \$tmp, \$lock or die \$!;\n"
      . "sleep 1 while 1;\n"
      or die "Unable to write H7 control worker '$h7c_worker': $!";
    close $pwf or die "Unable to close H7 control worker '$h7c_worker': $!";
    _write_lock('');
    my $h7c = _new_runner( $h7c_dir, [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $h7c_worker ] );
    my $h7c_pid = eval { $h7c->start };
    my $h7c_error = $@ || '';
    ok( $h7c_pid && !$h7c_error,
        'a start whose worker publishes and stays alive reports it standing (H7 control)' );
    my $h7c_note = _slurp( File::Spec->catfile( $h7c_dir, 'publisher-note' ) );
    ok( $h7c_note =~ /pid=([0-9]+) token=(\S+)/ && _read_lock() eq "$1 $2\n",
        'the standing record is the live publisher own publication, not the claim fallback (H7 control)' );
    eval { $h7c->stop } if $h7c_pid;
    _write_lock('');
}

# H8 (4935045769, Minor): where passwd gives no home,
# the lock path is the same whatever the caller's
# TMPDIR - the per-account singleton cannot ride on
# an environment variable two starts may differ in.
{
    my $h8_script = File::Spec->catfile( $d_lock_dir, 'h8-path.pl' );
    open my $psf, '>', $h8_script or die "Unable to write H8 script '$h8_script': $!";
    print {$psf} "use strict; use warnings; use JSON::XS ();\n"
      . "\$ENV{TMPDIR} = \$ARGV[0]; delete \$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};\n"
      . "require Developer::Dashboard::SystemMenu::Runner;\n"
      . "{ no warnings 'redefine'; *Developer::Dashboard::SystemMenu::Runner::passwd_home_directory = sub { return undef }; }\n"
      . "package Local::H8Store; sub new { bless {}, shift } sub list_indicators { return (); }\n"
      . "package main;\n"
      . "my \$r = Developer::Dashboard::SystemMenu::Runner->new( config => { collectors => [] }, platform => 'macos', store => Local::H8Store->new );\n"
      . "print \$r->_instance_lock_path, \"\n\";\n"
      or die "Unable to write H8 script '$h8_script': $!";
    close $psf or die "Unable to close H8 script '$h8_script': $!";
    my @h8_paths;
    my $h8_i = 0;
    for my $tmp ( File::Spec->catfile( $d_lock_dir, 'h8-a' ), File::Spec->catfile( $d_lock_dir, 'h8-b' ) ) {
        mkdir $tmp or die "Unable to create H8 dir '$tmp': $!";
        my $out = File::Spec->catfile( $d_lock_dir, 'h8-out-' . $h8_i++ );
        my $child = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $h8_script, $tmp ],
            { stdin => '/dev/null', stdout => $out } );
        wait_process($child);
        push @h8_paths, _slurp($out);
    }
    ok( $h8_paths[0] ne '' && $h8_paths[0] eq $h8_paths[1],
        'the lock path does not ride on TMPDIR where no passwd home exists (AC1)' );
}

# H9 (4935045849, Minor): the superseded worker
# removes its own items file before exiting - its
# service is dead in this shape, and no stop will run
# for it. Staged with the real branch as in F2.
{
    my $h9_dir = tempdir( CLEANUP => 1 );
    my $h9_lock = File::Spec->catfile( $h9_dir, 'h9.lock' );
    my $h9_holder = _spawn_sleeper();
    open my $lfh, '>', $h9_lock or die "Unable to write H9 lock '$h9_lock': $!";
    print {$lfh} "$h9_holder " . _standing_token($h9_holder) . "\n"
      or die "Unable to write H9 lock '$h9_lock': $!";
    close $lfh or die "Unable to close H9 lock '$h9_lock': $!";
    my $h9_service = _spawn_sleeper();
    my $h9_items = File::Spec->catfile( $h9_dir, 'items.json' );
    open my $iif, '>', $h9_items or die "Unable to write H9 items '$h9_items': $!";
    print {$iif} JSON::XS->new->utf8->canonical->encode(
        [ { counts => { ok => 1, error => 0, running => 0, collecting => 0, total => 1 },
            menu => [ { name => 'build', icon => 'B', status => 'ok', hint => 'builds ok' } ] } ] )
      or die "Unable to write H9 items '$h9_items': $!";
    close $iif or die "Unable to close H9 items '$h9_items': $!";
    my $h9_worker;
    {
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $h9_lock;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $h9_dir;
        $h9_worker = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
              $core_path, 'system-menu-foreground', $h9_items, $h9_service ],
            { stdin => $h9_items } );
    }
    my $h9_ended = 0;
    for ( 1 .. 120 ) {
        if ( process_exited($h9_worker) ) { $h9_ended = 1; last; }
        select undef, undef, undef, 0.25;
    }
    if ($h9_ended) { wait_process($h9_worker); }
    ok( $h9_ended && !-e $h9_items,
        'the superseded worker removes its items file before exiting (AC2)' );
    if ( !$h9_ended ) { terminate_process( $h9_worker, 'KILL' ); wait_process($h9_worker); }
    terminate_process( $h9_holder, 'TERM' ); wait_process($h9_holder);
    terminate_process( $h9_service, 'TERM' ); wait_process($h9_service);
}

# H10 (4935045824, Major): where the fallback
# completion's replacement write fails, the claim the
# write was completing survives the write itself - a
# failed write must not truncate the spawning marker
# away. Staged in a child whose file-size limit is
# cut by a helper once its marker stands, so the
# completion's write fails after the marker landed
# (the review's own probe shape). The helper first
# reads and saves the child's inherited limits and
# lowers only the soft limit; the child restores the
# saved limits before reporting. The helper keeps
# watching the lock after the cut, so the pin judges
# the marker across the failed write itself, and the
# final record separately: empty where the error
# path's confirmed shutdown cleared the claim, or the
# marker where it did not - never a partial record.
# The child stops its worker if its start succeeds,
# and its output is redirected so a stray worker
# cannot hold the TAP pipe. The block skips only
# where the limit staging itself cannot be
# established.
{
    my $h10_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $h10_lock = File::Spec->catfile( $h10_dir, 'menu.lock' );
    my $h10_result = File::Spec->catfile( $h10_dir, 'result' );
    my $h10_flag = File::Spec->catfile( $h10_dir, 'limit-flag' );
    my $h10_seq = File::Spec->catfile( $h10_dir, 'lock-sequence' );
    my $h10_child = File::Spec->catfile( $h10_dir, 'start.pl' );
    open my $csf, '>', $h10_child or die "Unable to write H10 child '$h10_child': $!";
    print {$csf} <<'H10CHILD' or die "Unable to write H10 child '$h10_child': $!";
use strict;
use warnings;
use JSON::XS ();
my ( $lock_path, $state_dir, $result_path, $flag_path ) = @ARGV;
$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock_path;
$ENV{TMPDIR} = '/tmp';
$SIG{XFSZ} = 'IGNORE';
require Developer::Dashboard::SystemMenu::Runner;
open my $pf, '>', "$state_dir/child-pid" or die "child pid: $!";
print {$pf} $$;
close $pf or die "child pid close: $!";
my $worker = "$state_dir/sleeper.pl";
open my $wfh, '>', $worker or die "h10 worker: $!";
print {$wfh} "sleep 1 while 1;\n";
close $wfh or die "h10 worker close: $!";
package Local::H10Store;
sub new { bless {}, shift }
sub list_indicators { return ( { name => 'build', icon => "B", status => 'ok' } ); }
package main;
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config => { collectors => [
        { name => 'build', indicator => { macmenu => JSON::XS::true, icon => "B" } },
    ] },
    platform       => 'macos',
    store          => Local::H10Store->new,
    worker_command => [ $^X, $worker ],
);
open my $lf, '>', $lock_path or die "h10 lock: $!";
print {$lf} '';
close $lf or die "h10 lock close: $!";
my $pid = eval { $runner->start };
my $error = $@ || '';
eval { $runner->stop } if $pid;
my $restore = 'unknown';
if ( open my $ff, '<', $flag_path ) {
    my $flag = do { local $/; <$ff> };
    close $ff;
    if ( defined $flag && $flag =~ /\Aset (-?[0-9]+) (-?[0-9]+)/ ) {
        my $lim = pack( "q q", $1, $2 );
        $restore = syscall( 302, $$, 1, $lim, 0 ) == 0 ? 'ok' : 'failed';
    }
}
if ( $restore eq 'unknown' ) {
    my $lim_inf = pack( "q q", -1, -1 );
    $restore = syscall( 302, $$, 1, $lim_inf, 0 ) == 0 ? 'fallback' : 'failed';
}
$error =~ s/\n/ /g;
open my $rfh, '>', $result_path or die "result: $!";
print {$rfh} "pid=", ( defined $pid ? $pid : '' ), " error=$error restore=$restore\n";
close $rfh or die "result close: $!";
H10CHILD
    close $csf or die "Unable to close H10 child '$h10_child': $!";
    my $h10_helper = File::Spec->catfile( $h10_dir, 'limit.pl' );
    open my $hhf, '>', $h10_helper or die "Unable to write H10 helper '$h10_helper': $!";
    print {$hhf} "use Time::HiRes ();\nmy ( \$lock, \$pid_file, \$flag, \$seq, \$result ) = \@ARGV;\n"
      . "my \$cpid = 0;\n"
      . "for ( 1 .. 2000 ) { if ( !\$cpid && -e \$pid_file && open my \$pf, '<', \$pid_file ) { my \$x = do { local \$/; <\$pf> }; close \$pf; \$cpid = \$x + 0 if defined \$x && \$x =~ /[0-9]+/; }"
      . " my \$c = ''; if ( open my \$rf, '<', \$lock ) { \$c = do { local \$/; <\$rf> } // ''; close \$rf; }"
      . " if ( \$cpid && \$c =~ /\\Aspawning/ ) { my \$old = \"\\0\" x 16; my \$grc = syscall( 302, \$cpid, 1, 0, \$old );"
      . " my ( \$cur, \$max ) = unpack( 'q q', \$old ); my \$lim = pack( 'q q', 4, \$max );"
      . " select undef, undef, undef, 0.3; my \$src = syscall( 302, \$cpid, 1, \$lim, 0 ); my \$fired = Time::HiRes::time();"
      . " open my \$ff, '>', \$flag or die \$!; print {\$ff} ( defined \$src && \$src == 0 && defined \$grc && \$grc == 0 ) ? \"set \$cur \$max\" : 'failed'; close \$ff;"
      . " my \$esc = sub { my \$e = shift; \$e =~ s/%/%25/g; \$e =~ s/\\n/%0A/g; return \$e; };"
      . " open my \$sf, '>', \$seq or die \$!; print {\$sf} '0.000 ', \$esc->(\$c), \"\\n\"; close \$sf;"
      . " for ( 1 .. 1500 ) { my \$n = ''; if ( open my \$nf, '<', \$lock ) { \$n = do { local \$/; <\$nf> } // ''; close \$nf; }"
      . " open my \$af, '>>', \$seq or die \$!; printf {\$af} \"%.3f %s\\n\", Time::HiRes::time() - \$fired, \$esc->(\$n); close \$af;"
      . " last if -e \$result; select undef, undef, undef, 0.01; } exit 0; }"
      . " select undef, undef, undef, 0.01; }\nexit 1;\n"
      or die "Unable to write H10 helper '$h10_helper': $!";
    close $hhf or die "Unable to close H10 helper '$h10_helper': $!";
    require Config;
    my $h10_supported = $Config::Config{archname} =~ /x86_64/ ? 1 : 0;
    my $h10_child_pid = 0;
    if ($h10_supported) {
        my $h10_help_pid = spawn( [ $^X, $h10_helper, $h10_lock, File::Spec->catfile( $h10_dir, 'child-pid' ), $h10_flag, $h10_seq, $h10_result ], {} );
        $h10_child_pid = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
              $h10_child, $h10_lock, $h10_dir, $h10_result, $h10_flag ],
            { stdout => File::Spec->catfile( $h10_dir, 'child-out' ) },
        );
        _wait_for_file( $h10_result, 60 );
        wait_process($h10_help_pid);
    }
    my $h10_flag_text = _slurp($h10_flag);
    my $h10_lock_text = _slurp($h10_lock);
    my $h10_outcome = _slurp($h10_result);
    my $h10_seq_text = _slurp($h10_seq);
    my ( $h10_marker, $h10_survived ) = ( '', 0 );
    for my $line ( split /\n/, $h10_seq_text ) {
        next if $line !~ /\A([0-9.]+) (.*)\z/s;
        my ( $elapsed, $content ) = ( $1, $2 );
        $content =~ s/%0A/\n/g;
        $content =~ s/%25/%/g;
        $h10_marker = $content if $elapsed == 0;
        $h10_survived = 1 if $elapsed > 0.65 && $content eq $h10_marker && $h10_marker ne '';
    }
  SKIP: {
        skip 'the file-size limit staging did not take on this platform', 5
          if !$h10_supported || $h10_flag_text !~ /\Aset /;
        ok( $h10_flag_text =~ /\Aset /,
            'the H10 limit was applied to the runner child (fixture)' );
        ok( $h10_outcome =~ /pid= / && $h10_outcome =~ /error=Unable to record/,
            'the H10 start fails at its completion write with no pid returned' );
        ok( $h10_outcome =~ /restore=(ok|fallback)/,
            'the H10 child restored its saved file-size limits before reporting (fixture)' );
        ok( $h10_survived,
            'the spawning marker survives the failed completion write itself (AC1)' );
        ok( $h10_lock_text eq '' || ( $h10_marker ne '' && $h10_lock_text eq $h10_marker ),
            'the final record is the marker or a cleared claim, never a partial record (AC1)' );
    }
    if ( $h10_child_pid && process_running($h10_child_pid) ) { terminate_process( $h10_child_pid, 'KILL' ); wait_process($h10_child_pid); }
}

# Part J - review 6359919308, staged against the
# composed head. J2 (4936571213, the rollback clear's
# read and clear running unguarded at two call sites)
# holds on the code read and carries no pin: the two
# steps are adjacent inside one subroutine with no
# seam a fixture can interpose on, so it is judged on
# the fix at the re-run, like the service watch
# before it.

# J1 (4936571204, Minor): a publication that lands
# after the grace's last poll, while validation waits
# on the arbiter, is accepted by the fallback route
# with no liveness judgement - the worker that
# published and died in that window is returned as
# standing. The helper holds the validation arbiter
# while the worker publishes late and exits.
{
    my $j1_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $j1_worker = File::Spec->catfile( $j1_dir, 'publishes-late.pl' );
    open my $pwf, '>', $j1_worker or die "Unable to write J1 worker '$j1_worker': $!";
    print {$pwf} "require Developer::Dashboard::GoRoutine;\n"
      . "use Time::HiRes ();\n"
      . "select undef, undef, undef, 1.45;\n"
      . "my \$table = Developer::Dashboard::GoRoutine::process_table();\n"
      . "my ( \$row ) = grep { \$_->{pid} && \$_->{pid} == \$\$ } \@{ \$table->{rows} || [] };\n"
      . "my \$token = \$row ? \$row->{start_token} : undef;\n"
      . "open my \$nf, '>', '" . File::Spec->catfile( $j1_dir, 'publisher-note' ) . "' or die \$!;\n"
      . "print {\$nf} 'pid=', \$\$, ' token=', ( defined \$token ? \$token : 'UNDEF' ), ' at=', Time::HiRes::time(), \"\\n\"; close \$nf or die \$!;\n"
      . "my \$lock = \$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};\n"
      . "my \$tmp = \"\$lock.completing-\$\$\";\n"
      . "open my \$tf, '>', \$tmp or die \$!; print {\$tf} \"\$\$ \$token\\n\"; close \$tf or die \$!;\n"
      . "rename \$tmp, \$lock or die \$!;\n"
      . "exit 0;\n"
      or die "Unable to write J1 worker '$j1_worker': $!";
    close $pwf or die "Unable to close J1 worker '$j1_worker': $!";
    my $j1_helper = File::Spec->catfile( $j1_dir, 'hold-arbiter.pl' );
    open my $hhf, '>', $j1_helper or die "Unable to write J1 helper '$j1_helper': $!";
    print {$hhf} "use Fcntl qw(:flock);\nuse Time::HiRes ();\n"
      . "my ( \$lock, \$arbiter, \$note, \$times ) = \@ARGV;\n"
      . "for ( 1 .. 500 ) { my \$c = ''; if ( open my \$rf, '<', \$lock ) { \$c = do { local \$/; <\$rf> } // ''; close \$rf; }"
      . " if ( \$c =~ /\\Aspawning/ ) { open my \$tf, '>', \$times or die \$!; print {\$tf} 'marker=', Time::HiRes::time(), \"\\n\"; close \$tf;"
      . " open my \$af, '>>', \$arbiter or die \$!; flock( \$af, LOCK_EX ) or die \$!;"
      . " for ( 1 .. 600 ) { last if -e \$note; select undef, undef, undef, 0.01; }"
      . " select undef, undef, undef, 0.2; close \$af; exit 0; }"
      . " select undef, undef, undef, 0.01; }\n"
      . "exit 1;\n"
      or die "Unable to write J1 helper '$j1_helper': $!";
    close $hhf or die "Unable to close J1 helper '$j1_helper': $!";
    _write_lock('');
    my $j1_help = spawn( [ $^X, $j1_helper, $d_lock, "$d_lock-arbiter", File::Spec->catfile( $j1_dir, 'publisher-note' ), File::Spec->catfile( $j1_dir, 'times' ) ], {} );
    my $j1 = _new_runner( $j1_dir, [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $j1_worker ] );
    my $j1_pid = eval { $j1->start };
    my $j1_error = $@ || '';
    wait_process($j1_help);
    ok( -e File::Spec->catfile( $j1_dir, 'publisher-note' ),
        'the J1 worker published after the grace, as staged (fixture)' );
    my $j1_note = _slurp( File::Spec->catfile( $j1_dir, 'publisher-note' ) );
    my $j1_times = _slurp( File::Spec->catfile( $j1_dir, 'times' ) );
    my ( $j1_pub_at ) = $j1_note =~ /at=([0-9.]+)/;
    my ( $j1_marker_at ) = $j1_times =~ /marker=([0-9.]+)/;
    ok( defined $j1_pub_at && defined $j1_marker_at && ( $j1_pub_at - $j1_marker_at ) > 1.05,
        'the J1 publication landed past a full grace after the marker, so the late-validation route is the staged one (fixture)' );
    ok( !$j1_pid && !$j1_error,
        'a start whose worker publishes late and dies before validation reports none standing (AC1)' );
    ok( _read_lock() eq '',
        'the late dead publisher claim is cleared, not left standing (AC1)' );
    eval { $j1->stop } if $j1_pid;
    _write_lock('');
}

# J3 (4936571219, Minor): an unconfirmed shutdown
# keeps the worker's identity, so a later stop can
# retry - the first stop is staged unconfirmable
# while its KILL leaves the worker an unreaped
# zombie, exactly the state a retry must collect.
{
    my $j3 = _new_runner($d_lock_dir);
    my $j3_pid = $j3->start;
    my $j3_record = _read_lock();
    my ( $j3_first_ok, $j3_first_error );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_exited = sub { return 0 };
        local *Developer::Dashboard::SystemMenu::Runner::process_running = sub { return 1 };
        $j3_first_ok = eval { $j3->stop };
        $j3_first_error = $@ || '';
    }
    ok( ( $j3_first_error ne '' || !$j3_first_ok ) && _read_lock() eq $j3_record,
        'the first stop is unconfirmed and keeps the claim, as staged (J3 fixture)' );
    my $j3_second = eval { $j3->stop };
    my $j3_second_error = $@ || '';
    ok( $j3_second && !$j3_second_error,
        'a second stop retries the shutdown and confirms it (AC2)' );
    ok( _read_lock() eq '',
        'the retried stop clears the claim once the worker is collected (AC2)' );
    if ( $j3_pid && !process_exited($j3_pid) ) { terminate_process( $j3_pid, 'KILL' ); wait_process($j3_pid); }
    _write_lock('');
}

# J4 (4936571229, Minor): run_with propagates an
# unconfirmed shutdown instead of returning the
# service result over it. The normal and no-worker
# runs stay valid controls.
{
    my $j4 = _new_runner($d_lock_dir);
    my ( $j4_result, $j4_error ) = _run_unconfirmed( $j4, sub { return 'served' } );
    ok( $j4_error =~ /shutdown|stop/i && !defined $j4_result,
        'run_with surfaces an unconfirmed shutdown rather than the service result (AC2)' );
    eval { $j4->stop };
    _write_lock('');
    my $j4b = _new_runner($d_lock_dir);
    my $j4b_result = eval { $j4b->run_with( sub { return 'served' } ) };
    my $j4b_error = $@ || '';
    ok( $j4b_result && $j4b_result eq 'served' && !$j4b_error,
        'run_with returns the service result when the shutdown is confirmed (J4 control)' );
    _write_lock('');
    my $j4c_holder = _new_runner($d_lock_dir);
    my $j4c_held = $j4c_holder->start;
    my $j4d = _new_runner($d_lock_dir);
    my $j4d_result = eval { $j4d->run_with( sub { return 'served' } ) };
    my $j4d_error = $@ || '';
    ok( $j4d_result && $j4d_result eq 'served' && !$j4d_error,
        'run_with stays valid when its start yields to a standing instance (J4 control)' );
    eval { $j4c_holder->stop } if $j4c_held;
    _write_lock('');
}

# J5 (4936571239, Minor): a delayed worker whose
# claim is gone - its service died, a successor
# started and stopped and cleared - does not
# republish over the empty record and start: with a
# service pid handed over, the empty record is the
# superseded exit. The no-service invocation keeps
# the empty-record acceptance, as the control.
{
    my $j5_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $j5_lock = File::Spec->catfile( $j5_dir, 'j5.lock' );
    open my $lf, '>', $j5_lock or die "Unable to write J5 lock '$j5_lock': $!";
    print {$lf} '';
    close $lf or die "Unable to close J5 lock '$j5_lock': $!";
    my $j5_items = File::Spec->catfile( $j5_dir, 'items.json' );
    open my $ii, '>', $j5_items or die "Unable to write J5 items '$j5_items': $!";
    print {$ii} JSON::XS->new->utf8->canonical->encode( [ { counts => { ok => 1, error => 0, running => 0, collecting => 0, total => 1 }, menu => [ { name => 'build', icon => 'B', status => 'ok', hint => 'builds ok' } ] } ] );
    close $ii or die "Unable to close J5 items '$j5_items': $!";
    my $j5_err = File::Spec->catfile( $j5_dir, 'err.txt' );
    my $j5_service = spawn( [ $^X, '-e', 'sleep 1 while 1' ], {} );
    my $j5_core = File::Spec->catfile( $d_repo, 'share', 'private-cli', '_dashboard-core' );
    my $j5_worker;
    {
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $j5_lock;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $j5_dir;
        $j5_worker = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $j5_core, 'system-menu-foreground', $j5_items, $j5_service ],
            { stdin => $j5_items, stderr => $j5_err } );
    }
    my $j5_ended = 0;
    for ( 1 .. 40 ) { if ( process_exited($j5_worker) ) { $j5_ended = 1; last; } select undef, undef, undef, 0.25; }
    my $j5_status;
    if ($j5_ended) { waitpid( $j5_worker, 0 ); $j5_status = $?; }
    ok( $j5_ended && defined $j5_status && $j5_status == 0,
        'the delayed worker takes the superseded exit when its claim is gone (AC1)' );
    ok( _slurp($j5_lock) eq '',
        'the delayed worker publishes nothing over the empty record (AC1)' );
    ok( !-e $j5_items,
        'the delayed worker removes its items file on the superseded exit (AC2)' );
    if ( !$j5_ended ) { terminate_process( $j5_worker, 'KILL' ); wait_process($j5_worker); }
    terminate_process( $j5_service, 'TERM' ); wait_process($j5_service);
}

# J5 control: the no-service invocation - no service
# pid handed over - keeps the empty-record
# acceptance and publishes.
{
    my $j5c_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $j5c_lock = File::Spec->catfile( $j5c_dir, 'j5c.lock' );
    open my $lf, '>', $j5c_lock or die "Unable to write J5 control lock '$j5c_lock': $!";
    print {$lf} '';
    close $lf or die "Unable to close J5 control lock '$j5c_lock': $!";
    my $j5c_items = File::Spec->catfile( $j5c_dir, 'items.json' );
    open my $ii, '>', $j5c_items or die "Unable to write J5 control items '$j5c_items': $!";
    print {$ii} JSON::XS->new->utf8->canonical->encode( [ { counts => { ok => 1, error => 0, running => 0, collecting => 0, total => 1 }, menu => [ { name => 'build', icon => 'B', status => 'ok', hint => 'builds ok' } ] } ] );
    close $ii or die "Unable to close J5 control items '$j5c_items': $!";
    my $j5c_core = File::Spec->catfile( $d_repo, 'share', 'private-cli', '_dashboard-core' );
    my $j5c_worker;
    {
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $j5c_lock;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $j5c_dir;
        $j5c_worker = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $j5c_core, 'system-menu-foreground' ],
            { stdin => $j5c_items } );
    }
    my $j5c_published = 0;
    for ( 1 .. 40 ) { if ( _slurp($j5c_lock) =~ /\A[0-9]+ \S+/ ) { $j5c_published = 1; last; } select undef, undef, undef, 0.25; }
    ok( $j5c_published,
        'the no-service invocation publishes over the empty record (J5 control)' );
    if ( !process_exited($j5c_worker) ) { terminate_process( $j5c_worker, 'KILL' ); }
    wait_process($j5c_worker);
}

# Part K - Q's carried-forward Minor at 69455eea,
# accepted by Ryan for the pair's loop: the branch's
# publish decision compares the marker's spawner to
# a $service_pid that is undefined on the no-service
# invocation. The decision must be guarded: the
# no-service worker facing another claim's marker is
# superseded, cleanly, with no uninitialized
# comparison and nothing published.
{
    my $k_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $k_lock = File::Spec->catfile( $k_dir, 'k.lock' );
    open my $lf, '>', $k_lock or die "Unable to write K lock '$k_lock': $!";
    print {$lf} "spawning 999999 424242\n";
    close $lf or die "Unable to close K lock '$k_lock': $!";
    my $k_items = File::Spec->catfile( $k_dir, 'items.json' );
    open my $ii, '>', $k_items or die "Unable to write K items '$k_items': $!";
    print {$ii} JSON::XS->new->utf8->canonical->encode( [ { counts => { ok => 1, error => 0, running => 0, collecting => 0, total => 1 }, menu => [ { name => 'build', icon => 'B', status => 'ok', hint => 'builds ok' } ] } ] );
    close $ii or die "Unable to close K items '$k_items': $!";
    my $k_err = File::Spec->catfile( $k_dir, 'err.txt' );
    my $k_core = File::Spec->catfile( $d_repo, 'share', 'private-cli', '_dashboard-core' );
    my $k_worker;
    {
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $k_lock;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $k_dir;
        $k_worker = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $k_core, 'system-menu-foreground' ],
            { stdin => $k_items, stderr => $k_err } );
    }
    my $k_ended = 0;
    for ( 1 .. 40 ) { if ( process_exited($k_worker) ) { $k_ended = 1; last; } select undef, undef, undef, 0.25; }
    my $k_status;
    if ($k_ended) { waitpid( $k_worker, 0 ); $k_status = $?; }
    ok( $k_ended && defined $k_status && $k_status == 0,
        'the no-service worker facing another claim marker takes the superseded exit (AC1)' );
    ok( _slurp($k_err) !~ /uninitialized/,
        'the publish decision compares no undefined service pid (AC1)' );
    ok( _slurp($k_lock) eq "spawning 999999 424242\n",
        'the other claim marker stands untouched and nothing is published (AC1)' );
    if ( !$k_ended ) { terminate_process( $k_worker, 'KILL' ); wait_process($k_worker); }
}

# Part L - review 6361163243, staged against
# 4a20a7c0. The per-account arbiter finding
# (4937632861) is staged separately as a mechanism
# and reported for a scope ruling; it carries no pin
# here.

# L1 (4937632812, Minor): both publication paths
# judge the worker's life through the process table
# alone - where the table cannot be read, an exited
# publisher is returned as standing, though the
# spawned child is this process's own and its exit
# is directly checkable. The publisher raises a flag
# as its last act; the table stub dies once the flag
# stands, so the claim's own reads run on the real
# table and validation's run on the failed one.
{
    my $l1_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $l1_flag = File::Spec->catfile( $l1_dir, 'table-gone' );
    my $l1_worker = File::Spec->catfile( $l1_dir, 'publishes-dies.pl' );
    open my $pwf, '>', $l1_worker or die "Unable to write L1 worker '$l1_worker': $!";
    print {$pwf} "use Fcntl qw(:flock);\n"
      . "require Developer::Dashboard::GoRoutine;\n"
      . "my \$table = Developer::Dashboard::GoRoutine::process_table();\n"
      . "my ( \$row ) = grep { \$_->{pid} && \$_->{pid} == \$\$ } \@{ \$table->{rows} || [] };\n"
      . "my \$token = \$row ? \$row->{start_token} : undef;\n"
      . "my \$lock = \$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};\n"
      . "open my \$af, '>>', \"\$lock-arbiter\" or die \$!; flock( \$af, LOCK_EX ) or die \$!;\n"
      . "my \$tmp = \"\$lock.completing-\$\$\";\n"
      . "open my \$tf, '>', \$tmp or die \$!; print {\$tf} \"\$\$ \$token\\n\"; close \$tf or die \$!;\n"
      . "rename \$tmp, \$lock or die \$!;\n"
      . "open my \$ff, '>', '$l1_flag' or die \$!; print {\$ff} 'gone'; close \$ff or die \$!;\n"
      . "exit 0;\n"
      or die "Unable to write L1 worker '$l1_worker': $!";
    close $pwf or die "Unable to close L1 worker '$l1_worker': $!";
    _write_lock('');
    my $l1_pid;
    my $l1_error = '';
    my $l1_ref;
    my $l1_exit_confirmed = 0;
    {
        no warnings 'redefine';
        my $real_table = \&Developer::Dashboard::GoRoutine::process_table;
        my $real_exited = \&Developer::Dashboard::GoRoutine::process_exited;
        local *Developer::Dashboard::GoRoutine::process_table = sub {
            if ( -e $l1_flag ) {
                # The failed table is served only once
                # the publisher's exit stands positively
                # observed through the real check: the
                # flag proves the publication, and the
                # arbiter's release does not prove the
                # exit - on some platforms the
                # descriptors close before the child
                # stands waitable (review 6362168788).
                if ( !$l1_exit_confirmed ) {
                    my ($pub_pid) = _read_lock() =~ /\A([0-9]+)/;
                    for ( 1 .. 40 ) {
                        if ( $pub_pid && $real_exited->($pub_pid) ) { $l1_exit_confirmed = 1; last; }
                        select undef, undef, undef, 0.25;
                    }
                }
                die "process table unavailable\n";
            }
            return $real_table->(@_);
        };
        my $l1 = _new_runner( $l1_dir, [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $l1_worker ] );
        $l1_pid = eval { $l1->start };
        $l1_error = $@ || '';
        $l1_ref = $l1;
    }
    ok( $l1_exit_confirmed,
        'the publisher exit stands positively observed before validation faces the failed table (L1 fixture)' );
    ok( !$l1_pid && !$l1_error,
        'a start whose publisher exited reports none standing even when validation cannot read the table (AC1)' );
    ok( _read_lock() eq '',
        'the exited publisher claim is cleared on the child-exit evidence (AC1)' );
    eval { $l1_ref->stop } if $l1_pid;
    _write_lock('');
}

# L1 control: a live publisher under the same failed
# validation table is still accepted - the child
# check must not over-clear.
{
    my $l1c_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $l1c_flag = File::Spec->catfile( $l1c_dir, 'table-gone' );
    my $l1c_worker = File::Spec->catfile( $l1c_dir, 'publishes-stays.pl' );
    open my $pwf, '>', $l1c_worker or die "Unable to write L1 control worker '$l1c_worker': $!";
    print {$pwf} "use Fcntl qw(:flock);\n"
      . "require Developer::Dashboard::GoRoutine;\n"
      . "my \$table = Developer::Dashboard::GoRoutine::process_table();\n"
      . "my ( \$row ) = grep { \$_->{pid} && \$_->{pid} == \$\$ } \@{ \$table->{rows} || [] };\n"
      . "my \$token = \$row ? \$row->{start_token} : undef;\n"
      . "my \$lock = \$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};\n"
      . "open my \$af, '>>', \"\$lock-arbiter\" or die \$!; flock( \$af, LOCK_EX ) or die \$!;\n"
      . "my \$tmp = \"\$lock.completing-\$\$\";\n"
      . "open my \$tf, '>', \$tmp or die \$!; print {\$tf} \"\$\$ \$token\\n\"; close \$tf or die \$!;\n"
      . "rename \$tmp, \$lock or die \$!;\n"
      . "open my \$ff, '>', '$l1c_flag' or die \$!; print {\$ff} 'gone'; close \$ff or die \$!;\n"
      . "close \$af;\n"
      . "sleep 1 while 1;\n"
      or die "Unable to write L1 control worker '$l1c_worker': $!";
    close $pwf or die "Unable to close L1 control worker '$l1c_worker': $!";
    _write_lock('');
    my $l1c_pid;
    my $l1c_error = '';
    my $l1c;
    my $l1c_table_died = 0;
    {
        no warnings 'redefine';
        my $real_table = \&Developer::Dashboard::GoRoutine::process_table;
        local *Developer::Dashboard::GoRoutine::process_table = sub {
            if ( -e $l1c_flag ) { $l1c_table_died++; die "process table unavailable\n"; }
            return $real_table->(@_);
        };
        $l1c = _new_runner( $l1c_dir, [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $l1c_worker ] );
        $l1c_pid = eval { $l1c->start };
        $l1c_error = $@ || '';
    }
    ok( $l1c_table_died >= 1,
        'validation faced the unavailable table during the live publisher start (L1 control fixture)' );
    ok( $l1c_pid && !$l1c_error,
        'a live publisher is accepted when validation cannot read the table (L1 control)' );
    eval { $l1c->stop } if $l1c_pid;
    _write_lock('');
}

# L2 (4937632846, Minor): a start rollback whose
# shutdown cannot be confirmed does not report a
# normal yield - it reports an error and preserves
# the claim. Staged on the dead publisher with the
# shutdown staged unconfirmable.
{
    my $l2_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $l2_pid_file = File::Spec->catfile( $l2_dir, 'publisher-pid' );
    my $l2_worker = File::Spec->catfile( $l2_dir, 'publishes-dies.pl' );
    open my $pwf, '>', $l2_worker or die "Unable to write L2 worker '$l2_worker': $!";
    print {$pwf} "use Fcntl qw(:flock);\n"
      . "require Developer::Dashboard::GoRoutine;\n"
      . "my \$table = Developer::Dashboard::GoRoutine::process_table();\n"
      . "my ( \$row ) = grep { \$_->{pid} && \$_->{pid} == \$\$ } \@{ \$table->{rows} || [] };\n"
      . "my \$token = \$row ? \$row->{start_token} : undef;\n"
      . "my \$lock = \$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};\n"
      . "open my \$af, '>>', \"\$lock-arbiter\" or die \$!; flock( \$af, LOCK_EX ) or die \$!;\n"
      . "open my \$pf, '>', '$l2_pid_file' or die \$!; print {\$pf} \$\$; close \$pf or die \$!;\n"
      . "my \$tmp = \"\$lock.completing-\$\$\";\n"
      . "open my \$tf, '>', \$tmp or die \$!; print {\$tf} \"\$\$ \$token\\n\"; close \$tf or die \$!;\n"
      . "rename \$tmp, \$lock or die \$!;\n"
      . "exit 0;\n"
      or die "Unable to write L2 worker '$l2_worker': $!";
    close $pwf or die "Unable to close L2 worker '$l2_worker': $!";
    _write_lock('');
    my $l2 = _new_runner( $l2_dir, [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $l2_worker ] );
    my $l2_pid;
    my $l2_error = '';
    my $l2_exit_confirmed = 0;
    {
        no warnings 'redefine';
        # The real checks, captured before the mocks are
        # installed: the mocks govern what the code under
        # test believes, and the fixture confirms the
        # publisher's actual exit through the real table
        # at the boundary validation cannot skip - the
        # table itself. A barrier inside process_running
        # is skipped wherever a matching non-zombie row
        # answers first, and on a platform whose teardown
        # releases the arbiter before the row turns Z
        # that window leaves the pin at the mercy of the
        # teardown ordering (reviews 6362168788 and
        # 6362749834): the wrapper settles the
        # publisher's row to Z or gone before any read
        # validation makes can observe the window.
        my $real_table = \&Developer::Dashboard::GoRoutine::process_table;
        my $real_exited = \&Developer::Dashboard::GoRoutine::process_exited;
        local *Developer::Dashboard::GoRoutine::process_table = sub {
            my $table = $real_table->(@_);
            if ( !$l2_exit_confirmed && -e $l2_pid_file ) {
                my $pub_pid = _slurp($l2_pid_file);
                for ( 1 .. 40 ) {
                    my ($row) = grep { $_->{pid} && $pub_pid && $_->{pid} == $pub_pid } @{ $table->{rows} || [] };
                    if ( !$row || ( defined $row->{state} && $row->{state} eq 'Z' ) || $real_exited->($pub_pid) ) { $l2_exit_confirmed = 1; last; }
                    select undef, undef, undef, 0.25;
                    $table = $real_table->(@_);
                }
                if ( $l2_exit_confirmed && $pub_pid ) {
                    # The exit stands confirmed, and the
                    # table served is settled to match: a
                    # snapshot still carrying the publisher
                    # as a live row would let validation
                    # accept it as standing on the row
                    # alone, without the rollback this pin
                    # exists to judge (review 6363524089).
                    $table = { %{ $table || {} }, rows => [
                        map { ( $_->{pid} && $_->{pid} == $pub_pid ) ? { %$_, state => 'Z' } : $_ }
                          @{ $table->{rows} || [] } ] };
                }
            }
            return $table;
        };
        local *Developer::Dashboard::GoRoutine::process_exited = sub { return 0 };
        local *Developer::Dashboard::SystemMenu::Runner::process_running = sub { return 1 };
        $l2_pid = eval { $l2->start };
        $l2_error = $@ || '';
    }
    ok( $l2_exit_confirmed,
        'the publisher stands positively exited behind the staged unconfirmable shutdown (L2 fixture)' );
    ok( $l2_error =~ /confirm|shutdown|exit/i && !$l2_pid,
        'a rollback that cannot confirm the worker exit reports an error, not a normal yield (AC2)' );
    ok( _read_lock() =~ /\A[0-9]+ \S+/,
        'the unconfirmed rollback preserves the claim (AC1)' );
    eval { $l2->stop };
    _write_lock('');
}

# L4 (4937632872, Minor): run_with reports an
# unconfirmed shutdown alongside a service
# exception, not under it.
{
    my $l4 = _new_runner($d_lock_dir);
    my ( $l4_result, $l4_error ) = _run_unconfirmed( $l4, sub { die "service blew up\n" } );
    ok( $l4_error =~ /service blew up/ && $l4_error =~ /shutdown/i,
        'run_with reports the unconfirmed shutdown alongside the service exception (AC2)' );
    eval { $l4->stop };
    _write_lock('');
}

# L5 (4937632879, Minor): the branch's publish
# matches the marker's token against the token the
# Runner handed over, not the service pid alone - a
# worker of a dead service whose pid was reused does
# not replace the new service's marker.
{
    my $l5_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $l5_lock = File::Spec->catfile( $l5_dir, 'l5.lock' );
    my $l5_items = File::Spec->catfile( $l5_dir, 'items.json' );
    open my $ii, '>', $l5_items or die "Unable to write L5 items '$l5_items': $!";
    print {$ii} JSON::XS->new->utf8->canonical->encode( [ { counts => { ok => 1, error => 0, running => 0, collecting => 0, total => 1 }, menu => [ { name => 'build', icon => 'B', status => 'ok', hint => 'builds ok' } ] } ] );
    close $ii or die "Unable to close L5 items '$l5_items': $!";
    my $l5_service = spawn( [ $^X, '-e', 'sleep 1 while 1' ], {} );
    my $l5_table = Developer::Dashboard::GoRoutine::process_table();
    my ($l5_row) = grep { $_->{pid} && $_->{pid} == $l5_service } @{ $l5_table->{rows} || [] };
    my $l5_token = $l5_row ? $l5_row->{start_token} : undef;
    open my $lf, '>', $l5_lock or die "Unable to write L5 lock '$l5_lock': $!";
    print {$lf} "spawning $l5_service 999999999\n";
    close $lf or die "Unable to close L5 lock '$l5_lock': $!";
    my $l5_err = File::Spec->catfile( $l5_dir, 'err.txt' );
    my $l5_core = File::Spec->catfile( $d_repo, 'share', 'private-cli', '_dashboard-core' );
    my $l5_worker;
    {
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $l5_lock;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $l5_dir;
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_SERVICE_TOKEN} = $l5_token;
        $l5_worker = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $l5_core, 'system-menu-foreground', $l5_items, $l5_service ],
            { stdin => $l5_items, stderr => $l5_err } );
    }
    my $l5_ended = 0;
    for ( 1 .. 40 ) { if ( process_exited($l5_worker) ) { $l5_ended = 1; last; } select undef, undef, undef, 0.25; }
    my $l5_status;
    if ($l5_ended) { waitpid( $l5_worker, 0 ); $l5_status = $?; }
    ok( defined $l5_token,
        'the L5 service token was read from the table (fixture)' );
    ok( $l5_ended && defined $l5_status && $l5_status == 0,
        'the worker of a reused service pid takes the superseded exit on the token mismatch (AC1)' );
    ok( _slurp($l5_lock) eq "spawning $l5_service 999999999\n",
        'the new service marker stands untouched on the token mismatch (AC1)' );
    ok( !-e $l5_items,
        'the mismatched worker removes its items file on the superseded exit (AC2)' );
    if ( !$l5_ended ) { terminate_process( $l5_worker, 'KILL' ); wait_process($l5_worker); }
    terminate_process( $l5_service, 'TERM' ); wait_process($l5_service);
}

# L5 control: the marker carrying the handed token
# publishes as before.
{
    my $l5c_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $l5c_lock = File::Spec->catfile( $l5c_dir, 'l5c.lock' );
    my $l5c_items = File::Spec->catfile( $l5c_dir, 'items.json' );
    open my $ii, '>', $l5c_items or die "Unable to write L5 control items '$l5c_items': $!";
    print {$ii} JSON::XS->new->utf8->canonical->encode( [ { counts => { ok => 1, error => 0, running => 0, collecting => 0, total => 1 }, menu => [ { name => 'build', icon => 'B', status => 'ok', hint => 'builds ok' } ] } ] );
    close $ii or die "Unable to close L5 control items '$l5c_items': $!";
    my $l5c_service = spawn( [ $^X, '-e', 'sleep 1 while 1' ], {} );
    my $l5c_table = Developer::Dashboard::GoRoutine::process_table();
    my ($l5c_row) = grep { $_->{pid} && $_->{pid} == $l5c_service } @{ $l5c_table->{rows} || [] };
    my $l5c_token = $l5c_row ? $l5c_row->{start_token} : undef;
    open my $lf, '>', $l5c_lock or die "Unable to write L5 control lock '$l5c_lock': $!";
    print {$lf} "spawning $l5c_service $l5c_token\n";
    close $lf or die "Unable to close L5 control lock '$l5c_lock': $!";
    my $l5c_core = File::Spec->catfile( $d_repo, 'share', 'private-cli', '_dashboard-core' );
    my $l5c_worker;
    {
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $l5c_lock;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $l5c_dir;
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_SERVICE_TOKEN} = $l5c_token;
        $l5c_worker = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $l5c_core, 'system-menu-foreground', $l5c_items, $l5c_service ],
            { stdin => $l5c_items } );
    }
    my $l5c_published = 0;
    for ( 1 .. 40 ) { if ( _slurp($l5c_lock) =~ /\A[0-9]+ \S+/ && _slurp($l5c_lock) !~ /\Aspawning/ ) { $l5c_published = 1; last; } select undef, undef, undef, 0.25; }
    ok( $l5c_published,
        'the worker publishes over its own service marker when the token matches (L5 control)' );
    if ( !process_exited($l5c_worker) ) { terminate_process( $l5c_worker, 'KILL' ); }
    wait_process($l5c_worker);
    terminate_process( $l5c_service, 'TERM' ); wait_process($l5c_service);
}

# Part M - Q's blocking defect at 041e3e6a, staged
# inside the hostile read: stop never clears the
# lock record on a none-token platform. The snapshot
# match demands a defined token on both sides, so on
# the tokenless shape (the Windows platform as it
# stands) the completed pid-only record a start left
# is never this stop's to clear and stands past the
# stop. (Q's second defect, the arbiter flock held
# across a die in the branch, is answered with
# staging evidence in the re-run report and carries
# no pin: the die unwinds the block's lexical handle
# and the process exits, and the arbiter was
# immediately acquirable after a staged publish die.)
{
    no warnings 'redefine';
    local *Developer::Dashboard::GoRoutine::process_table
      = sub { return { table_absent => 0, rows => [] } };
    local *Developer::Dashboard::GoRoutine::process_table_capabilities
      = sub { return { pidfd => 0, token_source => 'none' } };
    _write_lock('');
    my $m1_dir = tempdir( CLEANUP => 1 );
    my $m1 = _new_runner($m1_dir);
    my $m1_pid = eval { $m1->start };
    my $m1_record_before = _read_lock();
    ok( $m1_pid && $m1_record_before =~ /\A[0-9]+\n\z/,
        'the tokenless start leaves its completed pid-only record standing (M1 fixture)' );
    my $m1_stopped = eval { $m1->stop } if $m1_pid;
    my $m1_stop_error = $@;
    my $m1_record_after = _read_lock();

    # The failure names its mechanism (proof 1274, and
    # the same cell red once before it): the stop
    # verdict, the record on both sides, the worker's
    # standing, and the generation the start snapshot
    # carries against the generation the standing
    # record reads now. Measured on the Muse VM leg's
    # btrfs on 19 Dec 2026, the red shape is a clean
    # stop (verdict true, worker reaped, no unconfirmed
    # teardown) whose record stands because only the
    # generation's ctime field moved: a stat taken
    # within about a millisecond of the publish rename
    # can still read the pre-rename ctime, the mtime
    # itself, and the rename's ctime settles after it -
    # same device, inode and mtime, ctime later by
    # about a millisecond at most, no writer in
    # between. The snapshot in start stands exactly
    # that close to the fallback publish. The assertion is not
    # weakened for it: a record this stop left standing
    # is the defect, whichever field moved.
    my $m1_snapshot = $m1->{_instance_record};
    my $m1_row = $m1_pid
      ? eval { Developer::Dashboard::GoRoutine::process_row($m1_pid) }
      : undef;
    ok( $m1_stopped && $m1_record_after eq '',
        'stop clears the record it left on a none-token platform (AC2)' )
      or diag(
        'M1 stop verdict: ' . ( defined $m1_stopped ? $m1_stopped : 'undef' )
        . ', stop error: ' . ( $m1_stop_error || 'none' )
        . ', worker pid: ' . ( $m1_pid || 'none' )
        . ', worker running: '
        . ( $m1_pid && process_running($m1_pid) ? 'yes' : 'no' )
        . ', worker row state: '
        . ( $m1_row ? ( $m1_row->{state} // 'unknown' ) : 'no row' )
        . ', unconfirmed teardown: '
        . ( $m1->{_unconfirmed_teardown} ? 'yes' : 'no' )
        . ', record before stop: ['
        . ( $m1_record_before =~ s/\n/\\n/gr ) . ']'
        . ', record after stop: ['
        . ( $m1_record_after =~ s/\n/\\n/gr ) . ']'
        . ', snapshot record: '
        . ( $m1_snapshot
            ? join( ',', map { defined $_ ? $_ : 'undef' } @{$m1_snapshot} )
            : 'none' )
        . ', standing generation now: '
        . ( eval { $m1->_record_generation($d_lock) } // 'undef' )
        . ' (generation fields: device:inode:mtime:ctime)' );
    _write_lock('');
}

# M1 deterministic (proof 1330): the ctime race above is
# intermittent, so stage it. The start snapshot's ctime is
# set to the pre-rename reading (the mtime, or just before
# it where the fields already agree), same device, inode,
# mtime and pid, no writer in between. A stop must still
# clear its own record; a successor differs by inode or
# mtime, never ctime alone.
{
    no warnings 'redefine';
    local *Developer::Dashboard::GoRoutine::process_table
      = sub { return { table_absent => 0, rows => [] } };
    local *Developer::Dashboard::GoRoutine::process_table_capabilities
      = sub { return { pidfd => 0, token_source => 'none' } };
    _write_lock('');
    my $ct_dir = tempdir( CLEANUP => 1 );
    my $ct = _new_runner($ct_dir);
    my $ct_pid = eval { $ct->start };
    my $ct_staged = 0;
    if ( $ct_pid && $ct->{_instance_record} && $ct->{_instance_record}[2] ) {
        my @g = split /:/, $ct->{_instance_record}[2];
        if ( @g == 4 ) {
            $g[3] = $g[3] eq $g[2] ? $g[2] - 0.002 : $g[2];
            $ct->{_instance_record}[2] = join ':', @g;
            $ct_staged = $ct->{_instance_record}[2] ne ( eval { $ct->_record_generation($d_lock) } // '' );
        }
    }
    ok( $ct_staged, 'ctime premise: snapshot differs from standing by ctime alone' );
    my $ct_stopped = eval { $ct->stop } if $ct_pid;
    ok( $ct_stopped && _read_lock() eq '',
        'stop clears its own record where only the snapshot ctime settled late (AC2)' )
      or diag 'stopped=' . ( $ct_stopped // 'undef' ) . ' record=[' . _read_lock() . ']';
    _write_lock('');
}

# Part N - Q review 6362620792 and CodeRabbit review
# 6362749834 at aa9d8ebc, staged inside the hostile
# read of Felix's Part M head.

# N1 (Q critical 1, and 4938898002): _take_instance_lock
# calls _await_completed_record while holding the
# arbiter flock, and the worker whose completion is
# awaited must take the same arbiter to publish - so
# the await can never observe the completion it waits
# for: it holds the lock for its full five-second
# bound (measured on the staged run: the arbiter stood
# held from 0.5s to 5.0s while the publisher waited),
# and the takeover is avoided only by the post-await
# re-read racing the publisher once the bound expires.
# Staged with a marker naming a dead spawner and a
# publisher that completes the record under the
# arbiter a moment later: the contender must yield to
# the completion, inside the bound.
{
    require Time::HiRes;
    my $n1_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $n1_sleeper = spawn( [ $^X, '-e', 'sleep 1 while 1' ], {} );
    my $n1_table = Developer::Dashboard::GoRoutine::process_table();
    my ($n1_srow) = grep { $_->{pid} && $_->{pid} == $n1_sleeper } @{ $n1_table->{rows} || [] };
    my $n1_stoken = $n1_srow ? $n1_srow->{start_token} : undef;
    terminate_process( $n1_sleeper, 'KILL' );
    wait_process($n1_sleeper);
    _write_lock("spawning $n1_sleeper $n1_stoken\n");
    my $n1_pub = File::Spec->catfile( $n1_dir, 'late-publisher.pl' );
    open my $npf, '>', $n1_pub or die "Unable to write N1 publisher '$n1_pub': $!";
    print {$npf} "use Fcntl qw(:flock);\n"
      . "require Developer::Dashboard::GoRoutine;\n"
      . "open my \$rf, '>', \$ENV{N1_READY} or die \$!; print {\$rf} 'ready'; close \$rf;\n"
      . "# The gate: publish only when the suite's gate\n"
      . "# file appears. The suite raises the gate from a\n"
      . "# releaser spawned as its last act before the\n"
      . "# contender's start, on a half-second fuse, so the\n"
      . "# publication lands inside the await the start\n"
      . "# opens - a timed sleep from the publisher's own\n"
      . "# boot lets a paused suite hand it a completion\n"
      . "# before the wait under test even begins, and the\n"
      . "# pin would pass on a wait that never happened\n"
      . "# (review 6363524089). The claim's own arbiter\n"
      . "# hold is sub-millisecond and cannot be the\n"
      . "# signal: a prober watching it continuously saw\n"
      . "# no hold at all across a full staged run.\n"
      . "for ( 1 .. 4000 ) { last if -e \$ENV{N1_GATE}; select undef, undef, undef, 0.002; }\n"
      . "my \$t = Developer::Dashboard::GoRoutine::process_table();\n"
      . "my ( \$r ) = grep { \$_->{pid} && \$_->{pid} == \$\$ } \@{ \$t->{rows} || [] };\n"
      . "my \$tok = \$r ? \$r->{start_token} : undef;\n"
      . "my \$lock = \$ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK};\n"
      . "open my \$af, '>>', \"\$lock-arbiter\" or die \$!; flock( \$af, LOCK_EX ) or die \$!;\n"
      . "my \$tmp = \"\$lock.completing-\$\$\";\n"
      . "open my \$tf, '>', \$tmp or die \$!; print {\$tf} \"\$\$ \$tok\\n\"; close \$tf or die \$!;\n"
      . "rename \$tmp, \$lock or die \$!;\n"
      . "close \$af;\n"
      . "sleep 1 while 1;\n"
      or die "Unable to write N1 publisher '$n1_pub': $!";
    close $npf or die "Unable to close N1 publisher '$n1_pub': $!";
    my $n1_ready = File::Spec->catfile( $n1_dir, 'publisher-ready' );
    my $n1_gate  = File::Spec->catfile( $n1_dir, 'publish-gate' );
    my $n1_pub_pid;
    {
        local $ENV{N1_READY} = $n1_ready;
        local $ENV{N1_GATE}  = $n1_gate;
        $n1_pub_pid = spawn( [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $n1_pub ], {} );
    }
    # The publisher must be standing at its gate before
    # the releaser is armed, or the gate can fire before
    # the publisher is waiting on it and the publication
    # again races the claim instead of landing inside
    # the await.
    for ( 1 .. 40 ) { last if -e $n1_ready; select undef, undef, undef, 0.25; }
    my $n1 = _new_runner( $n1_dir, [ $^X, '-e', 'sleep 1 while 1' ] );
    my $n1_releaser = spawn( [ $^X, '-e', 'select undef, undef, undef, 0.5; open my $g, ">", $ARGV[0] or die $!; print {$g} "go"; close $g;', $n1_gate ], {} );
    my $n1_started = Time::HiRes::time();
    my $n1_pid = eval { $n1->start };
    my $n1_error = $@ || '';
    my $n1_elapsed = Time::HiRes::time() - $n1_started;
    ok( !$n1_pid && !$n1_error,
        'a contender yields to a completion that lands inside the await bound (AC1)' );
    ok( _read_lock() =~ /\A$n1_pub_pid \S+/,
        'the completed record stands as the late publisher left it (AC1)' );
    ok( $n1_elapsed < 4,
        'the completion is observed inside the bound, not after it expires (AC1)' );
    eval { $n1->stop } if $n1_pid;
    if ( process_running($n1_pub_pid) ) { terminate_process( $n1_pub_pid, 'KILL' ); wait_process($n1_pub_pid); }
    _write_lock('');
}

# N2 (Q critical 3, and 4938897993): the fallback's
# table mode returns 'error' for a worker whose table
# row is already gone - reaped before the read - where
# the source and none modes judge the same shape
# 'dead' on the existence check the table mode lacks.
# A worker that exited fast and was reaped before the
# fallback reads is no standing instance: the start
# must take the dead route (a clean yield, the claim
# cleared), not die on an unreadable token.
{
    _write_lock('');
    my $n2_dir = tempdir( CLEANUP => 1 );
    my $n2_pid_file = File::Spec->catfile( $n2_dir, 'worker-pid' );
    my $n2_worker = File::Spec->catfile( $n2_dir, 'exits-at-once.pl' );
    open my $nwf, '>', $n2_worker or die "Unable to write N2 worker '$n2_worker': $!";
    print {$nwf} "open my \$pf, '>', '$n2_pid_file' or die \$!; print {\$pf} \$\$; close \$pf or die \$!;\nexit 0;\n"
      or die "Unable to write N2 worker '$n2_worker': $!";
    close $nwf or die "Unable to close N2 worker '$n2_worker': $!";
    my $n2 = _new_runner( $n2_dir, [ $^X, $n2_worker ] );
    my $n2_pid;
    my $n2_error = '';
    my $n2_exit_confirmed = 0;
    {
        no warnings 'redefine';
        # The table enumerates - the claim's mode consult
        # must resolve 'table', the mode the defect lives
        # in - and the worker's own row is filtered out
        # once it stands exited and written its pid out:
        # the reaped-before-the-read shape, staged at the
        # fallback's own read rather than by emptying the
        # table, which would resolve the 'source' mode
        # whose existence check already judges it dead.
        # The filter waits for the exit itself before
        # omitting: the worker writes its pid out before
        # it exits, and a filter that engaged on the
        # receipt alone would omit a live worker's row
        # and stage a shape the pin does not advertise
        # (review 6363524089).
        my $real_table = \&Developer::Dashboard::GoRoutine::process_table;
        my $real_exited = \&Developer::Dashboard::GoRoutine::process_exited;
        local *Developer::Dashboard::GoRoutine::process_table = sub {
            my $table = $real_table->(@_);
            if ( -e $n2_pid_file ) {
                my $wpid = _slurp($n2_pid_file);
                if ( !$n2_exit_confirmed ) {
                    # The exit check peeks without reaping
                    # (GoRoutine's own documentation says
                    # so), which would leave the worker a
                    # zombie the Runner can still see
                    # through its own peek - the zombie
                    # case, not the reaped case this pin
                    # describes. The boundary is therefore
                    # the reap itself: confirm the exit,
                    # collect the child, and only then
                    # serve the filtered table (review
                    # 6363524089, 4940596839).
                    for ( 1 .. 40 ) {
                        if ( $wpid && $real_exited->($wpid) && waitpid( $wpid, 0 ) == $wpid ) { $n2_exit_confirmed = 1; last; }
                        select undef, undef, undef, 0.25;
                    }
                }
                if ( $n2_exit_confirmed ) {
                    $table = { %{$table}, rows => [ grep { !( $_->{pid} && $wpid && $_->{pid} == $wpid ) } @{ $table->{rows} || [] } ] };
                }
            }
            return $table;
        };
        $n2_pid = eval { $n2->start };
        $n2_error = $@ || '';
    }
    ok( $n2_exit_confirmed,
        'the worker exit stands confirmed and the child reaped before its row is omitted (N2 fixture)' );
    ok( !$n2_pid && !$n2_error,
        'a start whose worker exited and was reaped before the fallback read reports none standing, without an exception (AC1)' );
    ok( _read_lock() eq '',
        'the reaped worker claim is cleared on the dead route (AC1)' );
    _write_lock('');
}

# N3 (Q critical 2, and 4938897978): the branch's
# publish dies at its rename without unlinking its
# temp file, where the Runner's own publish path
# unlinks first. Staged deterministically: the lock
# path stands as a directory, so the no-service
# publish's rename must fail after its temp is
# written.
{
    my $n3_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $n3_lock = File::Spec->catfile( $n3_dir, 'menu.lock' );
    mkdir $n3_lock or die "Unable to stand the N3 lock directory: $!";
    my $n3_items = File::Spec->catfile( $n3_dir, 'items.json' );
    open my $ii, '>', $n3_items or die "Unable to write N3 items '$n3_items': $!";
    print {$ii} JSON::XS->new->utf8->canonical->encode( [ { counts => { ok => 1, error => 0, running => 0, collecting => 0, total => 1 }, menu => [ { name => 'build', icon => 'B', status => 'ok', hint => 'builds ok' } ] } ] );
    close $ii or die "Unable to close N3 items '$n3_items': $!";
    my $n3_err = File::Spec->catfile( $n3_dir, 'err.txt' );
    my $n3_core = File::Spec->catfile( $d_repo, 'share', 'private-cli', '_dashboard-core' );
    my $n3_worker;
    {
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $n3_lock;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $n3_dir;
        $n3_worker = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $n3_core, 'system-menu-foreground' ],
            { stdin => $n3_items, stderr => $n3_err } );
    }
    my $n3_ended = 0;
    for ( 1 .. 40 ) { if ( process_exited($n3_worker) ) { $n3_ended = 1; last; } select undef, undef, undef, 0.25; }
    if ($n3_ended) { wait_process($n3_worker); }
    ok( $n3_ended && _slurp($n3_err) =~ /cannot publish its instance record/,
        'the staged publish rename fails and the branch dies at it (N3 fixture)' );
    my @n3_left = glob( File::Spec->catfile( $n3_dir, '*.completing-*' ) );
    ok( !@n3_left,
        'a publish that dies at its rename leaves no temp file behind (AC2)' );
    if ( !$n3_ended ) { terminate_process( $n3_worker, 'KILL' ); wait_process($n3_worker); }
}

# N4 (CodeRabbit 4939003931, ruled into the loop by
# Ryan on PR 438 at 7755047637): successor identity
# where neither record carries a token. On the
# tokenless platform the record is pid-only, so a
# successor whose worker received the stopped
# worker's reaped pid leaves a record Part M's clause
# cannot tell from the stopper's own - and the
# predecessor's stop clears a live successor's claim.
# Staged from the proven mechanism: the successor's
# record is written exactly as a successor's fallback
# would write it, at the same pid, because the format
# carries nothing that could distinguish them - that
# indistinguishability is the defect. The fix must
# give the record a generation identity the stop can
# check, as the token does where tokens exist.
{
    no warnings 'redefine';
    local *Developer::Dashboard::GoRoutine::process_table
      = sub { return { table_absent => 0, rows => [] } };
    local *Developer::Dashboard::GoRoutine::process_table_capabilities
      = sub { return { pidfd => 0, token_source => 'none' } };
    _write_lock('');
    my $n4_dir = tempdir( CLEANUP => 1 );
    my $n4 = _new_runner($n4_dir);
    my $n4_pid = eval { $n4->start };
    ok( $n4_pid && _read_lock() eq "$n4_pid\n",
        'the tokenless start leaves its pid-only record standing (N4 fixture)' );
    _write_lock("$n4_pid\n");
    my $n4_stopped = eval { $n4->stop } if $n4_pid;
    ok( $n4_stopped && _read_lock() eq "$n4_pid\n",
        'a stop does not clear a successor record at the same pid on a none-token platform (AC1)' );
    _write_lock('');
}

# Part P - CodeRabbit review 6363524089 at 5e627b7b.

# P1 (4939653646): the generation check in stop is
# skipped when the snapshot's generation is unknown -
# both stat calls failed as the start read its record
# back - so a successor at the same pid is cleared on
# a tokenless platform exactly as if no generation
# mechanism existed. An unknown identity must fail
# closed: the record is left standing for the next
# contender to judge. Staged by stubbing the
# generation read to unknown throughout, on the N4
# shape.
{
    no warnings 'redefine';
    local *Developer::Dashboard::GoRoutine::process_table
      = sub { return { table_absent => 0, rows => [] } };
    local *Developer::Dashboard::GoRoutine::process_table_capabilities
      = sub { return { pidfd => 0, token_source => 'none' } };
    local *Developer::Dashboard::SystemMenu::Runner::_record_generation
      = sub { return undef };
    _write_lock('');
    my $p1_dir = tempdir( CLEANUP => 1 );
    my $p1 = _new_runner($p1_dir);
    my $p1_pid = eval { $p1->start };
    ok( $p1_pid && _read_lock() eq "$p1_pid\n",
        'the tokenless start leaves its pid-only record standing (P1 fixture)' );
    _write_lock("$p1_pid\n");
    my $p1_stopped = eval { $p1->stop } if $p1_pid;
    ok( $p1_stopped && _read_lock() eq "$p1_pid\n",
        'a stop whose claim identity is unknown does not clear a successor record at the same pid (AC1)' );
    _write_lock('');
}

# P2 (4939653657): the branch's temp cleanup covers
# only the rename failure - a write or close that
# fails after the temp opens dies before the cleanup
# and leaves the temp standing. Staged with a zero
# file-size limit on the branch child and SIGXFSZ
# ignored, so the temp's close fails with EFBIG after
# its print succeeded: the publish dies at the write,
# and no temp may remain. The limit is set through
# prlimit64, whose number is the architecture's own
# (302 on x86_64, 261 on aarch64); a leg with no
# prlimit64 at all, the Mac among them, cannot stage
# the limit and the pin stands down there by name.
my $p2_syscall = $Config::Config{archname} =~ /x86_64/ ? 302
  : $Config::Config{archname} =~ /aarch64/ ? 261
  : undef;
SKIP: {
    skip 'prlimit64 is not available on this leg, so the file-size limit cannot be staged', 2
      if !defined $p2_syscall;
    my $p2_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $p2_lock = File::Spec->catfile( $p2_dir, 'menu.lock' );
    open my $lf, '>', $p2_lock or die "Unable to write P2 lock '$p2_lock': $!";
    print {$lf} "spawning $$ 424242\n";
    close $lf or die "Unable to close P2 lock '$p2_lock': $!";
    my $p2_items = File::Spec->catfile( $p2_dir, 'items.json' );
    open my $ii, '>', $p2_items or die "Unable to write P2 items '$p2_items': $!";
    print {$ii} JSON::XS->new->utf8->canonical->encode( [ { counts => { ok => 1, error => 0, running => 0, collecting => 0, total => 1 }, menu => [ { name => 'build', icon => 'B', status => 'ok', hint => 'builds ok' } ] } ] );
    close $ii or die "Unable to close P2 items '$p2_items': $!";
    my $p2_fifo = File::Spec->catfile( $p2_dir, 'err.fifo' );
    require POSIX;
    POSIX::mkfifo( $p2_fifo, 0600 ) or die "Unable to make P2 fifo '$p2_fifo': $!";
    my $p2_core = File::Spec->catfile( $d_repo, 'share', 'private-cli', '_dashboard-core' );
    # Setup is staged behind the arbiter: the suite
    # precreates the branch's arbiter and holds its
    # flock across the spawn and the limit call, so the
    # branch - which takes that arbiter before anything
    # in its publish block - cannot reach the publish
    # until the limit stands. Without the hold, a pause
    # in the setup window lets the branch publish before
    # the limit applies, or complete its whole death
    # before the fixture's evidence is armed, and the
    # limit path goes unjudged either way (review
    # 6363524089, 4940596852).
    require Fcntl;
    open my $p2_arb, '>>', "$p2_lock-arbiter"
      or die "Unable to precreate P2 arbiter '$p2_lock-arbiter': $!";
    flock( $p2_arb, Fcntl::LOCK_EX() )
      or die "Unable to hold P2 arbiter '$p2_lock-arbiter': $!";
    sysopen( my $p2_rd, $p2_fifo, Fcntl::O_RDONLY() | Fcntl::O_NONBLOCK() )
      or die "Unable to open P2 fifo '$p2_fifo': $!";
    my $p2_worker;
    {
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $p2_lock;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $p2_dir;
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_SERVICE_TOKEN} = '424242';
        local $SIG{XFSZ} = 'IGNORE';
        $p2_worker = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $p2_core, 'system-menu-foreground', $p2_items, $$ ],
            { stdin => $p2_items, stderr => $p2_fifo } );
        # RLIMIT_FSIZE 0 on the branch child at once:
        # prlimit64 by the leg's own number, resource 1.
        my $p2_lim = pack( 'q< q<', 0, 0 );
        my $p2_rc = syscall( $p2_syscall, $p2_worker, 1, $p2_lim, 0 );
        die "Unable to limit the P2 branch child\n" if !defined $p2_rc || $p2_rc != 0;
    }
    close $p2_arb;
    my $p2_text = '';
    my $p2_ended = 0;
    for ( 1 .. 80 ) {
        my $buf = '';
        my $n = sysread( $p2_rd, $buf, 4096 );
        $p2_text .= $buf if $n;
        if ( process_exited($p2_worker) ) { $p2_ended = 1; last; }
        select undef, undef, undef, 0.25;
    }
    my $p2_status = 0;
    # The status is read from a direct waitpid: the
    # harness's wait_process leaves $? at zero whatever
    # the child died of, as a staged run proved - the
    # branch died at its close with a nonzero code
    # while $? after wait_process read zero.
    if ($p2_ended) {
        waitpid( $p2_worker, 0 ); $p2_status = $?;
        for ( 1 .. 8 ) { my $buf = ''; my $n = sysread( $p2_rd, $buf, 4096 ); $p2_text .= $buf if $n; select undef, undef, undef, 0.1; }
    }
    # The fixture's evidence is the death's own error,
    # carried where the limit cannot touch it. The
    # exit code alone cannot carry the proof: an
    # uncaught die exits with the errno standing at the
    # death, and where the error text goes to a limited
    # file, the failed write of the diagnostic itself
    # manufactures that errno - a staged run whose
    # branch died early, on unreadable items, never
    # reaching the publish at all, still exited with
    # EFBIG standing. So the branch's error is taken on
    # a fifo, which the file-size limit does not reach,
    # and the fixture requires the publication-write
    # error itself in it, beside the EFBIG exit and the
    # standing marker, before the cleanup assertion
    # below is read at all (review 6365041654,
    # 4940955197).
    my $p2_efbig = POSIX::EFBIG();
    my $p2_shape = $p2_ended && ( $p2_status >> 8 ) == $p2_efbig && ( $p2_status & 127 ) == 0
      && $p2_text =~ /cannot write its instance record: File too large/
      && _slurp($p2_lock) eq "spawning $$ 424242\n" ? 1 : 0;
    ok( $p2_shape,
        'the staged publish dies at its temp write, inside the publish block (P2 fixture)' );
    my @p2_left = glob( File::Spec->catfile( $p2_dir, '*.completing-*' ) );
    ok( !@p2_left,
        'a publish that dies at its temp write leaves no temp file behind (AC2)' );
    if ( !$p2_ended ) { terminate_process( $p2_worker, 'KILL' ); wait_process($p2_worker); }
}

# Part Q - Q review 6364991054 at 2d5b9f2b.

# Q1 (4940912276, Critical): _shutdown_worker unlinks
# the items file unconditionally, where the pid beside
# it is cleared only on a confirmed shutdown - so an
# unconfirmed shutdown, whose worker may still run and
# still reads its items file on its poll, removes the
# file from under it, and the retry the function's own
# comment promises completes a cleanup whose subject
# is already gone. The removal must take the
# confirmation, as the pid does. Staged on the H5 stub
# pair: an unconfirmable shutdown leaves the items
# file standing; a later confirmed stop removes it.
{
    _write_lock('');
    my $q1_dir = tempdir( CLEANUP => 1 );
    my $q1 = _new_runner($q1_dir);
    my $q1_pid = eval { $q1->start };
    my $q1_items = $q1->{items_file};
    ok( $q1_pid && $q1_items && -e $q1_items,
        'the started runner holds its items file (Q1 fixture)' );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_exited = sub { return 0 };
        local *Developer::Dashboard::SystemMenu::Runner::process_running = sub { return 1 };
        eval { $q1->stop };
    }
    ok( $q1_items && -e $q1_items,
        'an unconfirmed shutdown leaves the items file standing for the retry (AC2)' );
    if ($q1_pid) { terminate_process( $q1_pid, 'KILL' ); wait_process($q1_pid); }
    {
        no warnings 'redefine';
        local *Developer::Dashboard::GoRoutine::process_exited = sub { return 1 };
        local *Developer::Dashboard::SystemMenu::Runner::process_running = sub { return 0 };
        eval { $q1->stop };
    }
    ok( $q1_items && !-e $q1_items,
        'the confirmed stop on the retry removes the items file (AC2)' );
    _write_lock('');
}

# Q2 (4940912297, Minor): the two die calls in the
# branch's publish paths (Felix's Part P shapes) lack
# the trailing newline, so Perl appends the source
# path and line - the staged helper's internal
# location leaks into the error text, against the
# block's own convention. Staged on the P2 death with
# the error carried on a fifo, which the file-size
# limit cannot swallow: the text must be exactly the
# message and its newline, with no location suffix.
SKIP: {
    skip 'prlimit64 is not available on this leg, so the file-size limit cannot be staged', 2
      if !defined $p2_syscall;
    require POSIX;
    my $q2_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $q2_lock = File::Spec->catfile( $q2_dir, 'menu.lock' );
    open my $lf, '>', $q2_lock or die "Unable to write Q2 lock '$q2_lock': $!";
    print {$lf} "spawning $$ 424242\n";
    close $lf or die "Unable to close Q2 lock '$q2_lock': $!";
    my $q2_items = File::Spec->catfile( $q2_dir, 'items.json' );
    open my $ii, '>', $q2_items or die "Unable to write Q2 items '$q2_items': $!";
    print {$ii} JSON::XS->new->utf8->canonical->encode( [ { counts => { ok => 1, error => 0, running => 0, collecting => 0, total => 1 }, menu => [ { name => 'build', icon => 'B', status => 'ok', hint => 'builds ok' } ] } ] );
    close $ii or die "Unable to close Q2 items '$q2_items': $!";
    my $q2_fifo = File::Spec->catfile( $q2_dir, 'err.fifo' );
    POSIX::mkfifo( $q2_fifo, 0600 ) or die "Unable to make Q2 fifo '$q2_fifo': $!";
    require Fcntl;
    open my $q2_arb, '>>', "$q2_lock-arbiter"
      or die "Unable to precreate Q2 arbiter '$q2_lock-arbiter': $!";
    flock( $q2_arb, Fcntl::LOCK_EX() )
      or die "Unable to hold Q2 arbiter '$q2_lock-arbiter': $!";
    sysopen( my $q2_rd, $q2_fifo, Fcntl::O_RDONLY() | Fcntl::O_NONBLOCK() )
      or die "Unable to open Q2 fifo '$q2_fifo': $!";
    my $q2_core = File::Spec->catfile( $d_repo, 'share', 'private-cli', '_dashboard-core' );
    my $q2_worker;
    {
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $q2_lock;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $q2_dir;
        local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_SERVICE_TOKEN} = '424242';
        local $SIG{XFSZ} = 'IGNORE';
        $q2_worker = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch", $q2_core, 'system-menu-foreground', $q2_items, $$ ],
            { stdin => $q2_items, stderr => $q2_fifo } );
        my $q2_lim = pack( 'q< q<', 0, 0 );
        my $q2_rc = syscall( $p2_syscall, $q2_worker, 1, $q2_lim, 0 );
        die "Unable to limit the Q2 branch child\n" if !defined $q2_rc || $q2_rc != 0;
    }
    close $q2_arb;
    my $q2_text = '';
    my $q2_ended = 0;
    for ( 1 .. 80 ) {
        my $buf = '';
        my $n = sysread( $q2_rd, $buf, 4096 );
        $q2_text .= $buf if $n;
        if ( process_exited($q2_worker) ) { $q2_ended = 1; last; }
        select undef, undef, undef, 0.25;
    }
    if ($q2_ended) {
        waitpid( $q2_worker, 0 );
        for ( 1 .. 8 ) { my $buf = ''; my $n = sysread( $q2_rd, $buf, 4096 ); $q2_text .= $buf if $n; select undef, undef, undef, 0.1; }
    }
    ok( $q2_ended && $q2_text =~ /cannot write its instance record/,
        'the staged publish death reaches the error carrier (Q2 fixture)' );
    is( $q2_text, "system-menu-foreground cannot write its instance record: File too large\n",
        'the publish death error carries no source location suffix (AC2)' );
    if ( !$q2_ended ) { terminate_process( $q2_worker, 'KILL' ); wait_process($q2_worker); }
}

# Issue 521: the KILL step of the menu teardown must not orphan
# a wedged helper. The worker's TERM handler stops the native
# helper through the XS _stop, whose POSIX wait was unbounded,
# so a helper that cannot act on the stop op hangs the worker
# inside its own handler; the runner then KILLed the worker
# pid alone, reported the shutdown gone, cleared the claim,
# and left the helper standing unnamed - the next start free
# to stand a second menu beside it. Two halves are pinned:
# the runner's KILL step reaches the worker's children and
# verifies, judged live against a stopped helper child that
# can read neither the stop op nor a stdin EOF; and the XS
# POSIX stop is bounded with a KILL escalation, as the Windows
# stop already is, read as source in Part B's manner because
# the native helper cannot run in a test on this platform.
SKIP: {
    skip 'the wedged-helper staging needs POSIX signals', 59 if $^O eq 'MSWin32';

    my $k_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $k_helper = File::Spec->catfile( $k_dir, 'helper.pl' );
    open my $khf, '>', $k_helper or die "Unable to write 521 helper: $!";
    print {$khf} <<'K521HELPER' or die "Unable to write 521 helper: $!";
use strict;
use warnings;
my ($dir) = @ARGV;
open my $fh, '>', "$dir/helper-pid" or die $!;
print {$fh} $$;
close $fh or die $!;
sleep 1 while 1;
K521HELPER
    close $khf or die "Unable to close 521 helper: $!";

    # One worker double in two tempers. Both stand a helper
    # child through GoRoutine spawn, as the real worker stands
    # its native helper. The wedged temper ignores TERM, which
    # is where an unbounded helper wait leaves the real worker;
    # the cooperative temper ends its helper on TERM and exits,
    # the clean path that must stay unchanged.
    my $k_worker = File::Spec->catfile( $k_dir, 'worker.pl' );
    open my $kwf, '>', $k_worker or die "Unable to write 521 worker: $!";
    print {$kwf} <<'K521WORKER' or die "Unable to write 521 worker: $!";
use strict;
use warnings;
use Developer::Dashboard::GoRoutine qw(spawn terminate_process wait_process);
my ( $dir, $temper, $helper ) = @ARGV;
my $helper_pid = spawn( [ $^X, $helper, $dir ], {} );
if ( $temper eq 'wedged' ) {
    $SIG{TERM} = 'IGNORE';
}
else {
    $SIG{TERM} = sub {
        terminate_process( $helper_pid, 'TERM' );
        wait_process($helper_pid);
        open my $mfh, '>', "$dir/stopped-clean" or die $!;
        print {$mfh} "clean\n";
        close $mfh or die $!;
        exit 0;
    };
}
open my $fh, '>', "$dir/worker-ready" or die $!;
print {$fh} "ready\n";
close $fh or die $!;
sleep 1 while 1;
K521WORKER
    close $kwf or die "Unable to close 521 worker: $!";

    my $k_command = sub {
        my ( $dir, $temper ) = @_;
        return [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
                 $k_worker, $dir, $temper, $k_helper ];
    };
    my $k_gone_within = sub {
        my ( $pid, $seconds ) = @_;
        my $tries = int( $seconds / 0.05 );
        for ( 1 .. $tries ) {
            return 1 if !process_running($pid);
            select undef, undef, undef, 0.05;
        }
        return !process_running($pid) ? 1 : 0;
    };

    # The wedged shape: the helper is stopped outright, so no
    # stop op, no EOF and no TERM can move it - only a KILL
    # that reaches it ends it.
    my $kw_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    _write_lock('');
    my $kw = _new_runner( $kw_dir, $k_command->( $kw_dir, 'wedged' ) );
    my $kw_pid = eval { $kw->start };
    my $kw_helper_file = File::Spec->catfile( $kw_dir, 'helper-pid' );
    my $kw_ready = $kw_pid
      && _wait_for_file( File::Spec->catfile( $kw_dir, 'worker-ready' ), 10 )
      && _wait_for_pid_file( $kw_helper_file, 10 );
    my ($kw_helper) = _slurp($kw_helper_file) =~ /([0-9]+)/;
    kill 'STOP', $kw_helper if $kw_helper;
    # The premise is load-bearing, not assumed: the helper must
    # stand stopped in the process table, state T, still the
    # worker's own child, before the teardown is judged - a
    # helper merely running, or already orphaned, stages a
    # different shape than the one this pin names.
    my $kw_row;
    for ( 1 .. 100 ) {
        my $table = eval { Developer::Dashboard::GoRoutine::process_table() } || {};
        ($kw_row) = grep { $_->{pid} && $kw_helper && $_->{pid} == $kw_helper }
          @{ $table->{rows} || [] };
        last if $kw_row && ( $kw_row->{state} // '' ) eq 'T';
        select undef, undef, undef, 0.05;
    }
    ok( $kw_ready && $kw_row && ( $kw_row->{state} // '' ) eq 'T'
          && $kw_row->{ppid} && $kw_row->{ppid} == $kw_pid,
        'issue 521: the helper stands stopped, state T, still the worker child (premise)' )
      or diag 'helper row: ' . ( $kw_row ? "state=$kw_row->{state} ppid=$kw_row->{ppid} worker=$kw_pid" : 'absent' );
    require Time::HiRes;
    my $kw_started = Time::HiRes::time();
    my $kw_stopped = eval { $kw->stop };
    my $kw_took = Time::HiRes::time() - $kw_started;
    ok( $kw_stopped && $kw_took < 60,
        'issue 521: the teardown of a wedged worker returns confirmed inside a bound' )
      or diag "stop returned " . ( defined $kw_stopped ? $kw_stopped : 'undef' )
            . " in $kw_took seconds";
    ok( $kw_pid && $k_gone_within->( $kw_pid, 5 ),
        'issue 521: the wedged worker itself is gone' );
    ok( $kw_helper && $k_gone_within->( $kw_helper, 5 ),
        'issue 521: no wedged helper is orphaned by the KILL step' )
      or diag "helper " . ( $kw_helper // q{unknown} ) . " still stands after the teardown reported gone";
    if ( $kw_helper && process_running($kw_helper) ) {
        terminate_process( $kw_helper, 'KILL' );
    }
    _write_lock('');

    # The cooperative control: a worker that ends its helper
    # on TERM stops promptly and whole, exactly as before.
    my $kc_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $kc = _new_runner( $kc_dir, $k_command->( $kc_dir, 'cooperative' ) );
    my $kc_pid = eval { $kc->start };
    my $kc_helper_file = File::Spec->catfile( $kc_dir, 'helper-pid' );
    my $kc_ready = $kc_pid
      && _wait_for_file( File::Spec->catfile( $kc_dir, 'worker-ready' ), 10 )
      && _wait_for_pid_file( $kc_helper_file, 10 );
    my ($kc_helper) = _slurp($kc_helper_file) =~ /([0-9]+)/;
    ok( $kc_ready && $kc_helper && process_running($kc_helper),
        'issue 521: a cooperative worker stands with its helper (premise)' );
    my $kc_started = Time::HiRes::time();
    my $kc_stopped = eval { $kc->stop };
    my $kc_took = Time::HiRes::time() - $kc_started;
    ok( $kc_stopped && $kc_took < 20,
        'issue 521: the cooperative stop stays prompt, the marker judging the path' )
      or diag "cooperative stop took $kc_took seconds";
    ok( $kc_helper && $k_gone_within->( $kc_helper, 5 ),
        'issue 521: the cooperative helper ends with its worker' );
    ok( _slurp( File::Spec->catfile( $kc_dir, 'stopped-clean' ) ) eq "clean\n",
        'issue 521: the cooperative stop ran the worker TERM handler, not the KILL step' );
    if ( $kc_helper && process_running($kc_helper) ) {
        terminate_process( $kc_helper, 'KILL' );
    }
    _write_lock('');

    # The fork window, full issue 515 discipline (Ryan, 17 Dec
    # 2026): one census with no STOP, the family KILLed first
    # and the worker last, lets a worker still spawning birth
    # children all through the family KILL that no census ever
    # named - three probe attempts left 53, 14 and 36 orphans
    # beside a teardown reported gone. The double bursts
    # sleepers late in the TERM grace, each pid recorded by the
    # worker itself, so every child ever born is judged, not
    # only the censused ones. STOP before the census, members
    # stopped as found, re-census to quiet, then the closed
    # family dies whole.
    my $kf_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
    my $kf_worker = File::Spec->catfile( $kf_dir, 'forking.pl' );
    open my $kff, '>', $kf_worker or die "Unable to write 521 forking worker: $!";
    print {$kff} <<'K521FORK' or die "Unable to write 521 forking worker: $!";
use strict;
use warnings;
use Time::HiRes ();
use Developer::Dashboard::GoRoutine qw(spawn);
my ($dir) = @ARGV;
my $term_at;
$SIG{TERM} = sub { $term_at = Time::HiRes::time() };
$SIG{CHLD} = 'IGNORE';
open my $pfh, '>>', "$dir/child-pids" or die $!;
$pfh->autoflush(1);
open my $rfh, '>', "$dir/worker-ready" or die $!;
print {$rfh} "ready\n";
close $rfh or die $!;
my $sub_started = 0;
while (1) {
    if ( defined $term_at && Time::HiRes::time() - $term_at > 3.5 ) {
        if ( !$sub_started ) {
            $sub_started = 1;
            # A forking child of its own: grandchildren born
            # inside the window are the census quiet rounds'
            # ground, members stopped as found or not at all.
            my $sub = spawn( [ $^X, ( map { "-I$_" } @INC ), '-e',
                'use Developer::Dashboard::GoRoutine qw(spawn);'
                . '$SIG{CHLD}="IGNORE"; open my $f, ">>", "$ARGV[0]/child-pids" or exit;'
                . '$f->autoflush(1); while (1) { my $c = spawn(["/bin/sleep","60"],{});'
                . 'print {$f} "$c\n" if $c; select undef,undef,undef,0.005 }',
                $dir ], {} );
            print {$pfh} "$sub\n" if $sub;
        }
        my $child = spawn( [ '/bin/sleep', '60' ], {} );
        print {$pfh} "$child\n" if $child;
        select undef, undef, undef, 0.002;
    }
    else {
        select undef, undef, undef, 0.02;
    }
}
K521FORK
    close $kff or die "Unable to close 521 forking worker: $!";
    _write_lock('');
    my $kf = _new_runner( $kf_dir,
        [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
          $kf_worker, $kf_dir ] );
    my $kf_pid = eval { $kf->start };
    my $kf_ready = $kf_pid
      && _wait_for_file( File::Spec->catfile( $kf_dir, 'worker-ready' ), 10 );
    my $kf_started = Time::HiRes::time();
    my $kf_stopped = $kf_ready ? eval { $kf->stop } : undef;
    my $kf_took = Time::HiRes::time() - $kf_started;
    select undef, undef, undef, 0.5;
    my @kf_children = grep { /^[0-9]+$/ }
      split /\n/, _slurp( File::Spec->catfile( $kf_dir, 'child-pids' ) );
    ok( $kf_ready && @kf_children >= 50,
        'issue 521: the worker burst children through the teardown window (premise)' )
      or diag scalar(@kf_children) . ' children recorded';
    # The bound cell stands on its own ground: quiet rounds
    # against a forking family must themselves be bounded, or
    # the discipline trades orphans for a wedged stop.
    ok( $kf_stopped && $kf_took < 60,
        'issue 521: the forking teardown returns confirmed inside a bound' )
      or diag "stop took $kf_took seconds";
    my @kf_left;
    for ( 1 .. 100 ) {
        @kf_left = grep { process_running($_) } @kf_children;
        last if !@kf_left;
        select undef, undef, undef, 0.05;
    }
    is_deeply( \@kf_left, [],
        'issue 521: no child born inside the census window is orphaned' )
      or diag scalar(@kf_left) . " orphans standing: @kf_left";
    # Unconditional: whatever the cells judged, no worker and
    # no child of this shape leaves the block standing.
    terminate_process( $_, 'KILL' ) for @kf_left;
    terminate_process( $kf_pid, 'KILL' ) if $kf_pid && process_running($kf_pid);
    terminate_process( $_, 'KILL' ) for grep { process_running($_) } @kf_children;
    _write_lock('');

    # Sana's round (17 Dec 2026): a teardown that cannot see
    # the family must not confirm it gone, a censused pid is
    # judged by its start token before any KILL, and a census
    # that runs out of rounds still finding members is
    # unconfirmed, never gone. The XS blocking reap after
    # SIGKILL stands as contracted.
    my $ks_worker = File::Spec->catfile( $k_dir, 'deaf.pl' );
    open my $ksf, '>', $ks_worker or die "Unable to write 521 deaf worker: $!";
    print {$ksf} <<'K521DEAF' or die "Unable to write 521 deaf worker: $!";
use strict;
use warnings;
my ($dir) = @ARGV;
$SIG{TERM} = 'IGNORE';
open my $fh, '>', "$dir/worker-ready" or die $!;
print {$fh} "ready\n";
close $fh or die $!;
sleep 1 while 1;
K521DEAF
    close $ksf or die "Unable to close 521 deaf worker: $!";
    # Issue 551: the root is proven at spawn, so a mocked
    # table must carry the worker's real captured token.
    # A fabricated token reads moved and the census never
    # runs, which stages nothing the cells claim.
    my $ks_token;
    my $ks_start = sub {
        my $dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
        _write_lock('');
        my $runner = _new_runner( $dir, [ $^X, $ks_worker, $dir ] );
        my $pid = eval { $runner->start };
        my $ready = $pid
          && _wait_for_file( File::Spec->catfile( $dir, 'worker-ready' ), 10 );
        $ks_token = $runner->{menu_pid_token};
        return ( $runner, $pid, $ready && defined $ks_token && $ks_token ne '' );
    };

    # Absent table: the family is unseen, so gone is unproven.
    {
        my ( $runner, $pid, $ready ) = $ks_start->();
        my $stopped;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table
              = sub { return { table_absent => 1, rows => [] } };
            $stopped = $ready ? eval { $runner->stop } : undef;
        }
        ok( $ready, 'issue 521: a TERM-deaf worker stands for the absent table (premise)' );
        ok( !$stopped,
            'issue 521: an absent process table never confirms the family gone' );
        terminate_process( $pid, 'KILL' ) if $pid && process_running($pid);
        _write_lock('');
    }

    # Start-token identity: a censused pid whose token has
    # moved is a recycled pid, not the worker child, and the
    # KILL must not touch the foreign process holding it.
    {
        my ( $runner, $pid, $ready ) = $ks_start->();
        local $SIG{CHLD} = 'IGNORE';
        my $foreign = spawn( [ '/bin/sleep', '60' ], {} );
        my $reads = 0;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table = sub {
                $reads++;
                return { table_absent => 0, rows => [
                    { pid => $pid, ppid => $$, state => 'S', start_token => $ks_token },
                    { pid => $foreign, ppid => $pid, state => 'S',
                      start_token => ( $reads == 1 ? 'OLD' : 'NEW' ) },
                ] };
            };
            local *Developer::Dashboard::GoRoutine::process_row = sub {
                my ($want) = @_;
                return { pid => $pid, ppid => $$, state => 'T', start_token => $ks_token } if $want == $pid;
                return { pid => $want, ppid => $pid, state => 'T',
                         start_token => ( $want == $foreign ? 'NEW' : $ks_token ) };
            };
            eval { $runner->stop } if $ready;
        }
        ok( $ready && $foreign && $reads >= 1,
            'issue 521: a recycled pid stands in the census (premise)' );
        ok( process_running($foreign),
            'issue 521: a pid whose start token moved is never KILLed' );
        my $real_table = eval { Developer::Dashboard::GoRoutine::process_table() } || {};
        my ($foreign_row) = grep { $_->{pid} && $_->{pid} == $foreign }
          @{ $real_table->{rows} || [] };
        ok( $foreign_row && ( $foreign_row->{state} // '' ) ne 'T',
            'issue 521: a pid whose start token moved is not stopped either' );
        terminate_process( $foreign, 'KILL' ) if $foreign && process_running($foreign);
        terminate_process( $pid, 'KILL' ) if $pid && process_running($pid);
        _write_lock('');
    }

    # Census exhaustion: a table that reveals a new member
    # every round past the bound leaves the family unclosed,
    # and an unclosed family is unconfirmed.
    {
        my ( $runner, $pid, $ready ) = $ks_start->();
        local $SIG{CHLD} = 'IGNORE';
        my @sleepers = map { spawn( [ '/bin/sleep', '60' ], {} ) } 1 .. 30;
        my $reads = 0;
        my $stopped;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table = sub {
                $reads++;
                my $shown = $reads < @sleepers ? $reads : scalar @sleepers;
                return { table_absent => 0, rows => [
                    { pid => $pid, ppid => $$, state => 'S', start_token => $ks_token },
                    map { { pid => $sleepers[$_], ppid => $pid, state => 'S',
                            start_token => "S$_" } } 0 .. $shown - 1,
                ] };
            };
            local *Developer::Dashboard::GoRoutine::process_row = sub {
                my ($want) = @_;
                return { pid => $pid, ppid => $$, state => 'T', start_token => $ks_token } if $want == $pid;
                my ($i) = grep { $sleepers[$_] == $want } 0 .. $#sleepers;
                return { pid => $want, ppid => $pid, state => 'T',
                         start_token => ( defined $i ? "S$i" : $ks_token ) };
            };
            $stopped = $ready ? eval { $runner->stop } : undef;
        }
        ok( $ready && $reads >= 20,
            'issue 521: the census kept finding members to its bound (premise)' )
          or diag "$reads census reads";
        ok( !$stopped,
            'issue 521: a census that runs out of rounds is unconfirmed, never gone' );
        terminate_process( $_, 'KILL' ) for grep { process_running($_) } @sleepers;
        terminate_process( $pid, 'KILL' ) if $pid && process_running($pid);
        _write_lock('');
    }

    # CodeRabbit round (17 Dec 2026), the verified findings:
    # an unconfirmed shutdown stays unconfirmed on retry, a
    # zombie member is gone, and an unreadable identity is
    # never signalled.
    {
        my ( $runner, $pid, $ready ) = $ks_start->();
        my ( $first, $second );
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table
              = sub { return { table_absent => 1, rows => [] } };
            $first  = $ready ? eval { $runner->stop } : undef;
            $second = $ready ? eval { $runner->stop } : undef;
        }
        ok( $ready && !$first,
            'issue 521: the first unseen teardown stands unconfirmed (premise)' );
        ok( !$second,
            'issue 521: a retry never confirms a family the first stop could not see' );
        terminate_process( $pid, 'KILL' ) if $pid && process_running($pid);
        _write_lock('');
    }
    {
        my ( $runner, $pid, $ready ) = $ks_start->();
        my $zombie = spawn( [ '/bin/sleep', '0' ], {} );
        my $z_row;
        for ( 1 .. 100 ) {
            my $table = eval { Developer::Dashboard::GoRoutine::process_table() } || {};
            ($z_row) = grep { $_->{pid} && $_->{pid} == $zombie } @{ $table->{rows} || [] };
            last if $z_row && ( $z_row->{state} // '' ) eq 'Z';
            select undef, undef, undef, 0.05;
        }
        my $stopped;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table = sub {
                return { table_absent => 0, rows => [
                    { pid => $pid, ppid => $$, state => 'S', start_token => $ks_token },
                    { pid => $zombie, ppid => $pid, state => 'Z', start_token => 'Z1' },
                ] };
            };
            local *Developer::Dashboard::GoRoutine::process_row = sub {
                my ($want) = @_;
                return { pid => $pid, ppid => $$, state => 'T', start_token => $ks_token } if $want == $pid;
                return { pid => $want, ppid => $pid,
                         state => ( $want == $zombie ? 'Z' : 'T' ),
                         start_token => ( $want == $zombie ? 'Z1' : $ks_token ) };
            };
            $stopped = $ready ? eval { $runner->stop } : undef;
        }
        ok( $ready && $z_row && ( $z_row->{state} // '' ) eq 'Z',
            'issue 521: a zombie member stands in the family (premise)' );
        ok( $stopped,
            'issue 521: a zombie helper is gone, not running forever' );
        waitpid( $zombie, 0 ) if $zombie;
        terminate_process( $pid, 'KILL' ) if $pid && process_running($pid);
        _write_lock('');
    }
    {
        my ( $runner, $pid, $ready ) = $ks_start->();
        local $SIG{CHLD} = 'IGNORE';
        my $foreign = spawn( [ '/bin/sleep', '60' ], {} );
        my $unreadable_stopped;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table = sub {
                return { table_absent => 0, rows => [
                    { pid => $pid, ppid => $$, state => 'S', start_token => $ks_token },
                    { pid => $foreign, ppid => $pid, state => 'S', start_token => 'F1' },
                ] };
            };
            local *Developer::Dashboard::GoRoutine::process_row = sub {
                my ($want) = @_;
                return $want == $pid
                  ? { pid => $pid, ppid => $$, state => 'T', start_token => $ks_token }
                  : undef;
            };
            $unreadable_stopped = $ready ? eval { $runner->stop } : undef;
        }
        my $table = eval { Developer::Dashboard::GoRoutine::process_table() } || {};
        my ($f_row) = grep { $_->{pid} && $_->{pid} == $foreign } @{ $table->{rows} || [] };
        ok( $ready && $foreign,
            'issue 521: an unreadable identity stands in the census (premise)' );
        ok( $f_row && ( $f_row->{state} // '' ) ne 'T',
            'issue 521: an unreadable identity is never signalled, stopped or killed' );
        ok( !$unreadable_stopped,
            'issue 521: an unreadable identity leaves the teardown unconfirmed' );
        terminate_process( $foreign, 'KILL' ) if $foreign && process_running($foreign);
        terminate_process( $pid, 'KILL' ) if $pid && process_running($pid);
        _write_lock('');
    }

    # CodeRabbit major (17 Dec 2026): a transient identity
    # read failure must not wedge every later retry. The first
    # stop cannot read the member identity and stands
    # unconfirmed, the member unsignalled; once reads recover,
    # a retry judges the retained family and confirms.
    {
        my ( $runner, $pid, $ready ) = $ks_start->();
        local $SIG{CHLD} = 'IGNORE';
        my $child = spawn( [ '/bin/sleep', '60' ], {} );
        my $reads_work = 0;
        my ( $first, $second );
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table = sub {
                return { table_absent => 0, rows => [
                    { pid => $pid, ppid => $$, state => 'S', start_token => $ks_token },
                    { pid => $child, ppid => $pid, state => 'S', start_token => 'C1' },
                ] };
            };
            local *Developer::Dashboard::GoRoutine::process_row = sub {
                my ($want) = @_;
                return { pid => $pid, ppid => $$, state => 'T', start_token => $ks_token } if $want == $pid;
                return undef if !$reads_work;
                return { pid => $want, ppid => $pid, state => 'T',
                         start_token => ( $want == $child ? 'C1' : $ks_token ) };
            };
            $first = $ready ? eval { $runner->stop } : undef;
            $reads_work = 1;
            $second = $ready ? eval { $runner->stop } : undef;
        }
        ok( $ready && !$first,
            'issue 521: a transient identity failure stands unconfirmed first (premise)' );
        ok( $second,
            'issue 521: a retry confirms once identity reads recover' );
        ok( $k_gone_within->( $child, 5 ),
            'issue 521: the recovered retry leaves no member standing' );
        terminate_process( $child, 'KILL' ) if $child && process_running($child);
        terminate_process( $pid, 'KILL' ) if $pid && process_running($pid);
        _write_lock('');
    }

    # CodeRabbit minor (17 Dec 2026): a recorded member that
    # has exited is ended, not unreadable forever. The first
    # stop cannot read its identity; it dies before the retry;
    # the retry confirms instead of wedging the claim.
    {
        my ( $runner, $pid, $ready ) = $ks_start->();
        local $SIG{CHLD} = 'IGNORE';
        my $child = spawn( [ '/bin/sleep', '60' ], {} );
        my ( $first, $second );
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table = sub {
                return { table_absent => 0, rows => [
                    { pid => $pid, ppid => $$, state => 'S', start_token => $ks_token },
                    { pid => $child, ppid => $pid, state => 'S', start_token => 'C1' },
                ] };
            };
            local *Developer::Dashboard::GoRoutine::process_row = sub {
                my ($want) = @_;
                return $want == $pid
                  ? { pid => $pid, ppid => $$, state => 'T', start_token => $ks_token }
                  : undef;
            };
            $first = $ready ? eval { $runner->stop } : undef;
            terminate_process( $child, 'KILL' ) if $child;
            $k_gone_within->( $child, 5 );
            $second = $ready ? eval { $runner->stop } : undef;
        }
        ok( $ready && !$first,
            'issue 521: the unreadable member stands unconfirmed first (premise)' );
        ok( $second,
            'issue 521: a member that exited before the retry is ended, not unreadable forever' );
        terminate_process( $pid, 'KILL' ) if $pid && process_running($pid);
        _write_lock('');
    }

    # CodeRabbit minor (17 Dec 2026): a member that disappears
    # before its STOP is confirmed may have forked a descendant
    # outside the tree, so the census stands unclosed. The
    # exited-member recovery belongs to contained members on
    # retry, never to the census itself.
    {
        my ( $runner, $pid, $ready ) = $ks_start->();
        local $SIG{CHLD} = 'IGNORE';
        my $child = spawn( [ '/bin/sleep', '60' ], {} );
        terminate_process( $child, 'KILL' ) if $child;
        $k_gone_within->( $child, 5 );
        my $stopped;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table = sub {
                return { table_absent => 0, rows => [
                    { pid => $pid, ppid => $$, state => 'S', start_token => $ks_token },
                    { pid => $child, ppid => $pid, state => 'S', start_token => 'C1' },
                ] };
            };
            local *Developer::Dashboard::GoRoutine::process_row = sub {
                my ($want) = @_;
                return $want == $pid
                  ? { pid => $pid, ppid => $$, state => 'T', start_token => $ks_token }
                  : undef;
            };
            $stopped = $ready ? eval { $runner->stop } : undef;
        }
        ok( $ready && $child && !process_running($child),
            'issue 521: a censused member vanished before its stop (premise)' );
        ok( !$stopped,
            'issue 521: a member gone before STOP confirmation leaves the census unclosed' );
        terminate_process( $pid, 'KILL' ) if $pid && process_running($pid);
        _write_lock('');
    }

    # Hugo L1 (17 Dec 2026): a reaped worker pid is never
    # signalled on retry. The pid may stand recycled by a
    # stranger; the retained members are token-judged, the
    # worker is collected and done.
    {
        my ( $runner, $pid, $ready ) = $ks_start->();
        local $SIG{CHLD} = 'IGNORE';
        my $child = spawn( [ '/bin/sleep', '60' ], {} );
        my $reads_work = 0;
        my ( $first, $second, @signalled );
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table = sub {
                return { table_absent => 0, rows => [
                    { pid => $pid, ppid => $$, state => 'S', start_token => $ks_token },
                    { pid => $child, ppid => $pid, state => 'S', start_token => 'C1' },
                ] };
            };
            local *Developer::Dashboard::GoRoutine::process_row = sub {
                my ($want) = @_;
                return { pid => $pid, ppid => $$, state => 'T', start_token => $ks_token } if $want == $pid;
                return undef if !$reads_work;
                return { pid => $want, ppid => $pid, state => 'T',
                         start_token => ( $want == $child ? 'C1' : $ks_token ) };
            };
            $first = $ready ? eval { $runner->stop } : undef;
            $reads_work = 1;
            local *Developer::Dashboard::SystemMenu::Runner::process_running = sub {
                my ($want) = @_;
                return 1 if $want && $want == $pid;
                return Developer::Dashboard::GoRoutine::process_running($want);
            };
            my $real_terminate = \&Developer::Dashboard::GoRoutine::terminate_process;
            local *Developer::Dashboard::SystemMenu::Runner::terminate_process = sub {
                push @signalled, [ @_ ];
                return $real_terminate->(@_);
            };
            $second = $ready ? eval { $runner->stop } : undef;
        }
        ok( $ready && !$first,
            'issue 521: a retained teardown with a reaped worker stands (premise)' );
        ok( !( grep { $_->[0] == $pid } @signalled ),
            'issue 521: the retry never signals the reaped worker pid' );
        ok( $second,
            'issue 521: the recycled-worker retry finishes the retained teardown' );
        ok( $k_gone_within->( $child, 5 ),
            'issue 521: the retained child ends before cleanup' );
        terminate_process( $child, 'KILL' ) if $child && process_running($child);
        _write_lock('');
    }

    # Lena hostile (17 Dec 2026): the worker STOP is confirmed
    # like a member's, and an unconfirmed teardown clears
    # neither claim nor items.
    {
        my ( $runner, $pid, $ready ) = $ks_start->();
        my $stopped;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table = sub {
                return { table_absent => 0, rows => [
                    { pid => $pid, ppid => $$, state => 'S', start_token => $ks_token },
                ] };
            };
            local *Developer::Dashboard::GoRoutine::process_row = sub {
                my ($want) = @_;
                return { pid => $want, ppid => $$, state => 'S', start_token => $ks_token };
            };
            $stopped = $ready ? eval { $runner->stop } : undef;
        }
        ok( $ready,
            'issue 521: a worker that never reads stopped stands (premise)' );
        ok( !$stopped,
            'issue 521: an unconfirmed worker stop leaves the teardown unconfirmed' );
        ok( _read_lock() ne '',
            'issue 521: an unconfirmed teardown does not clear the claim' );
        ok( $runner->{items_file} && -e $runner->{items_file},
            'issue 521: an unconfirmed teardown does not clear the items file' );
        kill 'CONT', $pid if $pid;
        terminate_process( $pid, 'KILL' ) if $pid && process_running($pid);
        _write_lock('');
    }

    # CodeRabbit PR 582 finding 34: no family is admitted after
    # proof of the worker is lost. This is not the compare-to-send
    # instant. The TERM stands proven, then the five-second reap
    # grace runs; a worker that ends in it and is collected by
    # another waiter leaves its number free, and a replacement
    # holding it, children and all, is what _close_worker_family
    # meets. _signal_worker refuses its STOP, correctly - and the
    # census then walks the bare numeric pid anyway. The children
    # tokens match themselves, which proves who they are, never
    # whose they are, so a foreign family is stopped here and
    # KILLed by the caller, which signals every standing member
    # whatever the family state reads. Staged at the close itself,
    # where the proof is lost: a root this process never spawned,
    # no token naming it, standing its own helper. A worker still
    # proven and stopped censuses as always, the control below;
    # members independently proven in an earlier census stand
    # recorded on the retained road and are not this shape.
    {
        my $kl_state = sub {
            my ($pid) = @_;
            my $row = $pid
              ? eval { Developer::Dashboard::GoRoutine::process_row($pid) }
              : undef;
            return $row ? ( $row->{state} // '' ) : '';
        };
        my $kl_end = sub {
            for my $pid (@_) {
                next if !$pid;
                kill 'CONT', $pid;
                terminate_process( $pid, 'KILL' ) if process_running($pid);
            }
            return;
        };
        # A middleman stands the worker double, so the double is
        # nobody this process can wait on and no record names it:
        # the replacement's exact standing.
        my $kl_mid = File::Spec->catfile( $k_dir, 'middleman.pl' );
        open my $kmf, '>', $kl_mid or die "Unable to write 479 middleman: $!";
        print {$kmf} <<'K479MID' or die "Unable to write 479 middleman: $!";
use strict;
use warnings;
use Developer::Dashboard::GoRoutine qw(spawn);
my ( $dir, @command ) = @ARGV;
my $child = spawn( \@command, {} );
open my $fh, '>', "$dir/foreign-pid" or die $!;
print {$fh} $child;
close $fh or die $!;
sleep 1 while 1;
K479MID
        close $kmf or die "Unable to close 479 middleman: $!";
        my $kl_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
        _write_lock('');
        my $kl_middleman = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
              $kl_mid, $kl_dir, @{ $k_command->( $kl_dir, 'wedged' ) } ], {} );
        my $kl_ready = _wait_for_pid_file( File::Spec->catfile( $kl_dir, 'foreign-pid' ), 10 )
          && _wait_for_file( File::Spec->catfile( $kl_dir, 'worker-ready' ), 10 )
          && _wait_for_pid_file( File::Spec->catfile( $kl_dir, 'helper-pid' ), 10 );
        my ($kl_foreign) = _slurp( File::Spec->catfile( $kl_dir, 'foreign-pid' ) ) =~ /([0-9]+)/;
        my ($kl_helper)  = _slurp( File::Spec->catfile( $kl_dir, 'helper-pid' ) ) =~ /([0-9]+)/;
        my $kl_row = $kl_helper
          ? eval { Developer::Dashboard::GoRoutine::process_row($kl_helper) }
          : undef;
        my $kl = _new_runner($kl_dir);
        ok( $kl_ready && $kl_row && $kl_row->{ppid} == $kl_foreign
              && $kl_state->($kl_helper) ne 'T',
            'issue 479: a foreign root stands its own helper, running (premise)' );
        ok( $kl_foreign && !$kl->_signal_worker( $kl_foreign, 'STOP' ),
            'issue 479: the worker STOP is refused, proof of the worker lost (premise)' );
        my ( $kl_family, $kl_family_state ) = $kl_foreign
          ? $kl->_close_worker_family($kl_foreign)
          : ( undef, undef );
        is_deeply( $kl_family, [],
            'issue 479: no family is admitted under a pid whose worker proof was lost' );
        is( $kl_family_state, 'unclosed',
            'issue 479: a lost worker leaves the teardown unclosed, never confirmed' );
        ok( $kl_helper && process_running($kl_helper)
              && $kl_state->($kl_helper) ne 'T'
              && $kl_state->($kl_foreign) ne 'T',
            'issue 479: the foreign family is left untouched, stopped neither root nor helper' );
        $kl_end->( $kl_helper, $kl_foreign, $kl_middleman );
        waitpid( $kl_middleman, 0 ) if $kl_middleman;
        _write_lock('');

        # The control, same double proven: the unreaped worker of this process
        # stopped at the close, its helper
        # censused and stopped as found.
        my $kp_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
        my $kp_pid = spawn( $k_command->( $kp_dir, 'wedged' ), {} );
        my $kp_ready = $kp_pid
          && _wait_for_file( File::Spec->catfile( $kp_dir, 'worker-ready' ), 10 )
          && _wait_for_pid_file( File::Spec->catfile( $kp_dir, 'helper-pid' ), 10 );
        my ($kp_helper) = _slurp( File::Spec->catfile( $kp_dir, 'helper-pid' ) ) =~ /([0-9]+)/;
        my $kp = _new_runner($kp_dir);
        my ( $kp_family, $kp_family_state ) = $kp_ready
          ? $kp->_close_worker_family($kp_pid)
          : ( [], undef );
        ok( $kp_ready && $kp_helper
              && ( grep { $_->{pid} == $kp_helper } @{$kp_family} ),
            'issue 479: control, a proven worker family is still censused and named' );
        ok( ($kp_family_state // '') eq 'closed' && $kl_state->($kp_helper) eq 'T',
            'issue 479: control, the proven family closes with its helper stopped' );
        $kl_end->( $kp_helper, $kp_pid );
        waitpid( $kp_pid, 0 ) if $kp_pid;
        _write_lock('');

        # The zombie root, the same close one death later. A
        # proven worker that ends just after the reap bound,
        # before the family close, stands unreaped at state Z
        # under this process, its recorded token intact - and
        # every gate the close makes answers for the corpse:
        # the STOP is moot for an own zombie, a zombie counts
        # as a confirmed stop, and kill 0 still answers for
        # it. The census then walks a ppid chain the death
        # already emptied, the helper reparented the moment
        # the worker ended, so two quiet rounds report the
        # family closed beside the live helper nobody named -
        # issue 521's orphan, confirmed gone. A worker already
        # ended can name nobody: the close is unclosed, never
        # closed on an empty chain. The control is the proven
        # live family directly above, censused and closed, so
        # refusing every close fails there, not here. The
        # record carries the worker's real token, read while
        # it stood live, so a fix that refuses only a
        # tokenless zombie cannot pass this.
        my $kz_dir = tempdir( CLEANUP => 1, DIR => '/tmp' );
        my $kz_worker = File::Spec->catfile( $kz_dir, 'dying-worker.pl' );
        open my $kzf, '>', $kz_worker or die "Unable to write 479 dying worker: $!";
        print {$kzf} <<'K479ZOMBIE' or die "Unable to write 479 dying worker: $!";
use strict;
use warnings;
use Developer::Dashboard::GoRoutine qw(spawn);
my ( $dir, $helper ) = @ARGV;
spawn( [ $^X, $helper, $dir ], {} );
open my $fh, '>', "$dir/worker-ready" or die $!;
print {$fh} "ready\n";
close $fh or die $!;
# Stand live, helper and all, until the test has read both
# tokens and written the record; then end unreaped, leaving
# the helper standing under whoever inherits it. Bounded, so
# a test that dies first leaves no worker standing forever.
for ( 1 .. 2400 ) {
    last if -e "$dir/end-now";
    select undef, undef, undef, 0.05;
}
exit 0;
K479ZOMBIE
        close $kzf or die "Unable to close 479 dying worker: $!";
        my $kz_row = sub {
            my ($pid) = @_;
            return $pid
              ? eval { Developer::Dashboard::GoRoutine::process_row($pid) }
              : undef;
        };
        my $kz_pid = spawn(
            [ $^X, "-I$d_repo/lib", "-I$d_repo/blib/lib", "-I$d_repo/blib/arch",
              $kz_worker, $kz_dir, $k_helper ], {} );
        my $kz_ready = $kz_pid
          && _wait_for_file( File::Spec->catfile( $kz_dir, 'worker-ready' ), 10 )
          && _wait_for_pid_file( File::Spec->catfile( $kz_dir, 'helper-pid' ), 10 );
        my ($kz_helper) = _slurp( File::Spec->catfile( $kz_dir, 'helper-pid' ) ) =~ /([0-9]+)/;
        my $kz_live        = $kz_row->($kz_pid);
        my $kz_helper_live = $kz_row->($kz_helper);
        my $kz_token        = $kz_live        ? $kz_live->{start_token}        : undef;
        my $kz_helper_token = $kz_helper_live ? $kz_helper_live->{start_token} : undef;
        my $kz_staged = $kz_ready && $kz_helper
          && $kz_live && ( $kz_live->{ppid} // 0 ) == $$
          && ( $kz_live->{state} // '' ) ne 'Z'
          && defined $kz_token && $kz_token ne ''
          && $kz_helper_live && ( $kz_helper_live->{ppid} // 0 ) == $kz_pid
          && defined $kz_helper_token && $kz_helper_token ne '';
        _write_lock("$kz_pid $kz_token\n") if $kz_staged;
        open my $kze, '>', File::Spec->catfile( $kz_dir, 'end-now' )
          or die "Unable to release 479 dying worker: $!";
        close $kze or die "Unable to close 479 dying worker release: $!";
        # The premise is read, never assumed, inside a bound:
        # the worker an unreaped zombie of this process, the
        # helper already reparented off its chain and still
        # live, neither stopped nor ended.
        my ( $kz_dead, $kz_orphan );
        for ( 1 .. 200 ) {
            $kz_dead   = $kz_row->($kz_pid);
            $kz_orphan = $kz_row->($kz_helper);
            last
              if $kz_dead && ( $kz_dead->{state} // '' ) eq 'Z'
              && $kz_orphan && ( $kz_orphan->{ppid} // 0 ) != $kz_pid;
            select undef, undef, undef, 0.05;
        }
        my $kz_premise = $kz_staged
          && $kz_dead && ( $kz_dead->{state} // '' ) eq 'Z'
          && ( $kz_dead->{ppid} // 0 ) == $$
          && $kz_orphan && ( $kz_orphan->{ppid} // 0 ) != $kz_pid
          && ( $kz_orphan->{state} // '' ) ne 'Z'
          && ( $kz_orphan->{state} // '' ) ne 'T'
          && process_running($kz_helper);
        ok( $kz_premise,
            'issue 479: the proven worker stands an unreaped zombie, its helper live and reparented (premise)' )
          or diag 'worker row: '
                . ( $kz_dead ? 'state=' . ( $kz_dead->{state} // q{} ) . ' ppid=' . ( $kz_dead->{ppid} // q{} ) : 'absent' )
                . '; helper row: '
                . ( $kz_orphan ? 'state=' . ( $kz_orphan->{state} // q{} ) . ' ppid=' . ( $kz_orphan->{ppid} // q{} ) : 'absent' )
                . '; worker=' . ( $kz_pid // 'unknown' ) . '; helper=' . ( $kz_helper // 'unknown' ) . '; staged=' . ( $kz_staged ? 1 : 0 ) . " test=$$";
        my $kz = _new_runner($kz_dir);
        my ( $kz_family, $kz_family_state ) = $kz_premise
          ? $kz->_close_worker_family($kz_pid)
          : ( undef, undef );
        is( $kz_family_state, 'unclosed',
            'issue 479: a zombie worker leaves the family unclosed, never closed on the emptied chain' );
        is_deeply( $kz_family, [],
            'issue 479: no family is invented under a worker already ended' );
        my $kz_after = $kz_row->($kz_helper);
        ok( $kz_helper && process_running($kz_helper) && $kz_after
              && ( $kz_after->{state} // '' ) ne 'T'
              && ( $kz_after->{state} // '' ) ne 'Z'
              && defined $kz_helper_token
              && ( $kz_after->{start_token} // '' ) eq $kz_helper_token,
            'issue 479: the helper no census named is left standing, untouched' );
        # Cleanup by identity, never bare number: the helper
        # only while its token is still the one read live, the
        # zombie this process's own child to collect.
        if ( $kz_after && defined $kz_helper_token
            && ( $kz_after->{start_token} // '' ) eq $kz_helper_token )
        {
            kill 'CONT', $kz_helper;
            terminate_process( $kz_helper, 'KILL' ) if process_running($kz_helper);
        }
        if ($kz_pid) {
            kill 'CONT', $kz_pid;
            terminate_process( $kz_pid, 'KILL' ) if process_running($kz_pid);
            waitpid( $kz_pid, 0 );
        }
        _write_lock('');
    }

    # Issue 479, root token after the table read (19 Dec 2026):
    # proving a root before process_table and admitting what
    # the table names under its bare number afterwards proves
    # nothing about the table's chain. A root that ends inside
    # the read, is collected, and whose number is reissued
    # children and all hands the census a replacement family;
    # each replacement token matches itself, which proves who
    # a child is, never whose it is. _close_named_family never
    # re-judges a held root after _named_descendants, and
    # _close_worker_family asks only _member_gone, which a live
    # replacement passes. The next round does notice, so both
    # already answer unclosed - after the replacement child and
    # grandchild have been STOPped, admitted, and handed to
    # _finish_teardown to KILL whatever the state reads. The
    # contract pinned here is the signals and the admission,
    # not the shape of the fix: re-judging the root token by a
    # fresh row, against the table's own root row, or by a
    # proven send again, and discarding one root's chain or
    # the whole round, all pass; admitting or signalling a
    # replacement fails. The seam is deterministic: real
    # sleepers with their real tokens, the table alone scripted
    # to chain the replacements under the root and to move the
    # root identity from that read on, per-process rows real
    # but for the moved root token, and validate_and_signal
    # delivering only while the root still stands proven, as
    # the native step does. The worker root is nobody this
    # process can wait on, so its proof is its recorded token
    # and never the kernel's unreaped child. The snapshot road
    # is a guard, not a red: _shutdown_snapshot also asks only
    # _member_gone after its read, but the TERM proof that
    # follows refuses a moved root and the family is never
    # spent, so that cell holds the road shut against a fix
    # that reorders it. Not staged: a root moving in a later
    # round beside members already held, and one root of
    # several moving - the conservative whole-round refusal
    # is a legitimate fix for the second, so no sibling
    # admission is demanded here.
    {
        local $SIG{CHLD} = 'IGNORE';
        require POSIX;
        my $rt_real_row = \&Developer::Dashboard::GoRoutine::process_row;
        my $rt_state = sub {
            my ($pid) = @_;
            my $row = $pid ? eval { $rt_real_row->($pid) } : undef;
            return $row ? ( $row->{state} // '' ) : '';
        };
        my $rt_token = sub {
            my ($pid) = @_;
            my $row = $pid ? eval { $rt_real_row->($pid) } : undef;
            return $row ? $row->{start_token} : undef;
        };
        my $rt_moved = sub {
            my ($token) = @_;
            return undef if !defined $token;
            return $token =~ /\A[0-9]+\z/ ? $token + 1_000_000 : "$token-moved";
        };
        my $rt_end = sub {
            for my $pid (@_) {
                next if !$pid;
                kill 'CONT', $pid;
                terminate_process( $pid, 'KILL' ) if process_running($pid);
            }
            return;
        };
        # A root this process never spawned: a shell stands the
        # sleeper and ends, so no waitpid can prove it and the
        # recorded token is the whole proof, the forked serving
        # process's exact standing.
        my $rt_orphan = sub {
            my $dir  = tempdir( CLEANUP => 1, DIR => '/tmp' );
            my $file = File::Spec->catfile( $dir, 'root-pid' );
            spawn( [ '/bin/sh', '-c', '/bin/sleep 120 & echo $! > "$1"',
                     'rt-sh', $file ], {} );
            # Content, never existence: the shell redirect
            # creates the file empty before echo writes, so
            # an existence poll under load stages no root
            # (239 red, 19 Dec delta run, no diag to prove it).
            _wait_for_pid_file( $file, 10 );
            my ($pid) = _slurp($file) =~ /([0-9]+)/;
            return $pid;
        };
        my $rt_sleeper = sub { return spawn( [ '/bin/sleep', '120' ], {} ) };
        # The one seam: the table chains whoever the rows name
        # under the root, and from that read on the root identity
        # stands moved where a moved token is given. Rows for
        # everyone else, and every state, are the real ones, so
        # a STOP is judged on the real process.
        my $rt_seam = sub {
            my (%a) = @_;
            my $read = 0;
            no warnings 'redefine';
            local *Developer::Dashboard::GoRoutine::process_table = sub {
                $read = 1;
                return { table_absent => 0, rows => $a{rows} };
            };
            local *Developer::Dashboard::GoRoutine::process_row = sub {
                my ($want) = @_;
                my $real = eval { $rt_real_row->($want) };
                return $real
                  if !( $read && defined $a{moved} && $want == $a{root} );
                return { pid => $want, ppid => $real ? $real->{ppid} : 1,
                         state => $real ? $real->{state} : 'S',
                         start_token => $a{moved} };
            };
            local *Developer::Dashboard::GoRoutine::validate_and_signal = sub {
                my ( $pid, $token, $signal ) = @_;
                return { signalled => 0 }
                  if $read && defined $a{moved} && $pid == $a{root};
                kill $signal, $pid;
                return { signalled => 1 };
            };
            return $a{body}->();
        };
        my $rt_rows = sub {
            my ( $root, $root_token, $child, $grand ) = @_;
            return [
                { pid => $root,  ppid => 1,      state => 'T',
                  start_token => $root_token },
                { pid => $child, ppid => $root,  state => 'S',
                  start_token => $rt_token->($child) },
                $grand
                ? { pid => $grand, ppid => $child, state => 'S',
                    start_token => $rt_token->($grand) }
                : (),
            ];
        };
        my $rt_admitted = sub {
            my ( $family, @pids ) = @_;
            my %want = map { $_ => 1 } @pids;
            return [ grep { $want{$_} } map { $_->{pid} } @{ $family || [] } ];
        };

        # The named close: a snapshot root proven and held, then
        # moved inside the table read, the table chaining a
        # replacement child and grandchild under its number.
        # The finish is the clean grace's own, worker collected,
        # so the member KILL step is judged as the caller runs it.
        {
            my ( $root, $child, $grand )
              = ( $rt_sleeper->(), $rt_sleeper->(), $rt_sleeper->() );
            my $token = $rt_token->($root);
            my $moved = $rt_moved->($token);
            my $runner = _new_runner( tempdir( CLEANUP => 1, DIR => '/tmp' ) );
            ok( $root && $child && $grand && defined $token
                  && defined $rt_token->($child) && defined $rt_token->($grand)
                  && $rt_state->($child) ne 'T' && $rt_state->($grand) ne 'T',
                'issue 479: a named root and a replacement family stand running (premise)' );
            my ( $family, $state, $finished, @stopped ) = $rt_seam->(
                root => $root, moved => $moved,
                rows => $rt_rows->( $root, $moved, $child, $grand ),
                body => sub {
                    my ( $f, $s ) = $runner->_close_named_family(
                        [ { pid => $root, start_token => $token } ] );
                    my @t = grep { $rt_state->($_) eq 'T' } ( $child, $grand );
                    my $done = $runner->_finish_teardown( $root, $f, $s, 1 );
                    return ( $f, $s, $done, @t );
                } );
            is( $state, 'unclosed',
                'issue 479: a named root moved inside the table read leaves the family unclosed' );
            is_deeply( $rt_admitted->( $family, $child, $grand ), [],
                'issue 479: no replacement descendant is admitted under a moved named root' );
            is_deeply( \@stopped, [],
                'issue 479: the replacement family under a moved named root is never STOPped' );
            ok( !$finished && process_running($child) && process_running($grand),
                'issue 479: the finish KILLs nobody from a moved named root and confirms nothing' );
            $rt_end->( $child, $grand, $root );
        }

        # The named control, root stable through every read: the
        # same chain is censused, stopped and closed, so refusing
        # every table fails here.
        {
            my ( $root, $child ) = ( $rt_sleeper->(), $rt_sleeper->() );
            my $token  = $rt_token->($root);
            my $runner = _new_runner( tempdir( CLEANUP => 1, DIR => '/tmp' ) );
            my ( $family, $state ) = $rt_seam->(
                root => $root, moved => undef,
                rows => $rt_rows->( $root, $token, $child, undef ),
                body => sub {
                    return $runner->_close_named_family(
                        [ { pid => $root, start_token => $token } ] );
                } );
            ok( defined $token
                  && ( grep { $_->{pid} == $child } @{ $family || [] } ),
                'issue 479: control, a stable named root still names its child' );
            ok( ( $state // '' ) eq 'closed' && $rt_state->($child) eq 'T',
                'issue 479: control, the stable named family closes with its child stopped' );
            $rt_end->( $child, $root );
        }

        # The worker close: the proven STOP lands, then the worker
        # ends inside the table read and a live replacement holds
        # its number, children and all - _member_gone passes it.
        # The finish runs uncollected, as the caller's does.
        {
            my $root = $rt_orphan->();
            my ( $child, $grand ) = ( $rt_sleeper->(), $rt_sleeper->() );
            my $token = $rt_token->($root);
            my $moved = $rt_moved->($token);
            my $runner = _new_runner( tempdir( CLEANUP => 1, DIR => '/tmp' ) );
            $runner->{_instance_record} = [ $root, $token ];
            ok( $root && $child && $grand && defined $token
                  && waitpid( $root, POSIX::WNOHANG() ) == -1
                  && $rt_state->($child) ne 'T' && $rt_state->($grand) ne 'T',
                'issue 479: a token-proven worker nobody here can wait on stands (premise)' );
            my ( $family, $state, $finished, @stopped ) = $rt_seam->(
                root => $root, moved => $moved,
                rows => $rt_rows->( $root, $moved, $child, $grand ),
                body => sub {
                    my ( $f, $s ) = $runner->_close_worker_family($root);
                    my @t = grep { $rt_state->($_) eq 'T' } ( $child, $grand );
                    my $done = $runner->_finish_teardown( $root, $f, $s, 0 );
                    return ( $f, $s, $done, @t );
                } );
            is( $state, 'unclosed',
                'issue 479: a worker moved inside the table read leaves the family unclosed' );
            is_deeply( $rt_admitted->( $family, $child, $grand ), [],
                'issue 479: no replacement descendant is admitted under a moved worker' );
            is_deeply( \@stopped, [],
                'issue 479: the replacement family under a moved worker is never STOPped' );
            ok( !$finished && process_running($child) && process_running($grand)
                  && process_running($root),
                'issue 479: the finish KILLs neither replacement family nor root and confirms nothing' );
            $rt_end->( $child, $grand, $root );
        }

        # The worker control, token stable through every read.
        {
            my $root  = $rt_orphan->();
            my $child = $rt_sleeper->();
            my $token = $rt_token->($root);
            my $runner = _new_runner( tempdir( CLEANUP => 1, DIR => '/tmp' ) );
            $runner->{_instance_record} = [ $root, $token ];
            my ( $family, $state ) = $rt_seam->(
                root => $root, moved => undef,
                rows => $rt_rows->( $root, $token, $child, undef ),
                body => sub { return $runner->_close_worker_family($root) } );
            ok( defined $token
                  && ( grep { $_->{pid} == $child } @{ $family || [] } ),
                'issue 479: control, a stable token-proven worker still names its child' );
            ok( ( $state // '' ) eq 'closed' && $rt_state->($child) eq 'T',
                'issue 479: control, the stable worker family closes with its child stopped' );
            $rt_end->( $child, $root );
        }

        # The snapshot guard: moved inside its read, the TERM proof
        # refuses the root, so no replacement is ever handed back
        # to be spent; stable, the snapshot names the child as
        # always. Judged on the family alone, never on which
        # unconfirmed shape carries it.
        {
            my $root  = $rt_orphan->();
            my $child = $rt_sleeper->();
            my $token = $rt_token->($root);
            my $moved = $rt_moved->($token);
            my $runner = _new_runner( tempdir( CLEANUP => 1, DIR => '/tmp' ) );
            $runner->{_instance_record} = [ $root, $token ];
            my $snapshot = $rt_seam->(
                root => $root, moved => $moved,
                rows => $rt_rows->( $root, $moved, $child, undef ),
                body => sub { return $runner->_shutdown_snapshot($root) } );
            ok( $root && $child && defined $token
                  && !@{ $rt_admitted->(
                        $snapshot ? $snapshot->{family} : [], $child ) },
                'issue 479: a snapshot moved inside its read hands back no replacement' )
              or diag 'root=' . ( $root // 'undef' )
                . ' child=' . ( $child // 'undef' )
                . ' token=' . ( defined $token ? 'set' : 'undef' )
                . ' family=['
                . join( ',', map { $_->{pid} } @{ $snapshot ? $snapshot->{family} || [] : [] } )
                . ']';
            ok( process_running($child) && $rt_state->($child) ne 'T',
                'issue 479: the snapshot replacement is left running, unsignalled' );
            $rt_end->( $child, $root );
        }
        {
            my $root  = $rt_orphan->();
            my $child = $rt_sleeper->();
            my $token = $rt_token->($root);
            my $runner = _new_runner( tempdir( CLEANUP => 1, DIR => '/tmp' ) );
            $runner->{_instance_record} = [ $root, $token ];
            my $snapshot = $rt_seam->(
                root => $root, moved => undef,
                rows => $rt_rows->( $root, $token, $child, undef ),
                body => sub { return $runner->_shutdown_snapshot($root) } );
            ok( defined $token && $snapshot && $snapshot->{family}
                  && ( grep { $_->{pid} == $child } @{ $snapshot->{family} } ),
                'issue 479: control, a stable snapshot still names the worker child' );
            $rt_end->( $child, $root );
        }
        _write_lock('');
    }

    # The XS half, as source: the POSIX _stop must carry no
    # unbounded blocking wait, and must escalate to KILL when
    # its bound runs out, as the Windows stop does.
    my $k_xs = _slurp( File::Spec->catfile( $d_repo, 'xlib', 'SystemMenu.xs' ) );
    my ($k_stop) = $k_xs =~ /\n_stop\(\)\n(.*?)\nOUTPUT:/s;
    ok( defined $k_stop && $k_stop =~ /WaitForSingleObject\(process, 5000\)/,
        'issue 521: the XS stop is read whole, Windows bound and all (premise)' );
    # Mutation-resistant, not keyword-shaped: comments and
    # strings are stripped first, so a comment naming the fix
    # cannot pass it, and the cells judge the POSIX tail alone -
    # the code after the Windows branch - for the actual calls
    # in their actual order: a WNOHANG wait on the helper pid
    # inside a bounded loop, then a SIGKILL to that same pid.
    my $k_code = $k_stop // '';
    $k_code =~ s{/\*.*?\*/}{}gs;
    $k_code =~ s{//[^\n]*}{}g;
    $k_code =~ s{"(?:\\.|[^"\\])*"} {""}gx;
    my ($k_posix) = $k_code =~ /unlock_helper\(\);.*?\#else\n(.*?)\#endif/s;
    # The contracted idiom, one shape, through Ryan (17 Dec
    # 2026). The POSIX stop is written to this shape; a fix in
    # another shape is a contract change through Ryan first,
    # never a silent pass or a silent red here:
    #
    #     int reaped = 0;
    #     for (int tries = 0; tries < 50; tries++) {
    #         pid_t rc = waitpid(pid, NULL, WNOHANG);
    #         if (rc == pid || (rc < 0 && errno == ECHILD)) {
    #             reaped = 1;
    #             break;
    #         }
    #         usleep(100000);
    #     }
    #     if (!reaped) {
    #         kill(pid, SIGKILL);
    #         a bounded WNOHANG poll again, finite tries
    #     }
    #
    # Names and numbers may move; the shape may not. The loop
    # header carries a comparison against a literal, never a
    # word; the poll and the pause stand inside the loop's own
    # braced body, with no loop nested in it; the grace the
    # numbers make (tries times pause) is judged, so a tight
    # spin and an absurd bound both red; the KILL stands in the
    # not-reaped branch after the loop, with a reap after it.
    # No blocking wait stands anywhere, the reap after SIGKILL
    # included (Lena, 17 Dec 2026): every waitpid
    # in the POSIX tail is parsed and convicted unless it
    # carries WNOHANG, whatever it spells its options as.
    my $k_tail = $k_posix // '';
    my $k_braced = sub {
        my ($open) = @_;
        my $depth = 0;
        for my $i ( $open .. length($k_tail) - 1 ) {
            my $ch = substr( $k_tail, $i, 1 );
            $depth++ if $ch eq '{';
            $depth-- if $ch eq '}';
            if ( $depth == 0 ) {
                return ( substr( $k_tail, $open, $i - $open + 1 ), $i );
            }
        }
        return ( undef, undef );
    };
    my $k_idiom   = 0;
    my $k_branch  = '';
    my ( $k_kill_at, $k_branch_end );
    while (
        $k_tail =~ /for\s*\(\s*(?:int\s+)?(\w+)\s*=\s*0\s*;\s*\1\s*<\s*(\d+)\s*;\s*(?:\1\+\+|\+\+\1|\1\s*\+=\s*1)\s*\)\s*\{/g
      )
    {
        my $bound = $2;
        my ( $body, $close ) = $k_braced->( pos($k_tail) - 1 );
        next if !defined $body;
        next if $body =~ /\b(?:while|for)\s*\(/;
        next
          unless $body =~ /waitpid\(\s*pid\s*,\s*(?:NULL|&\w+)\s*,\s*WNOHANG\s*\)/;
        my ($pause) = $body =~ /usleep\(\s*(\d+)\s*\)/;
        next if !defined $pause;
        my $grace = $bound * $pause / 1_000_000;
        next unless $grace >= 1 && $grace <= 30;
        my ($flag) = $body =~ /\b(\w+)\s*=\s*1\s*;/;
        next if !defined $flag;
        my $after = substr( $k_tail, $close + 1 );
        next unless $after =~ /\A\s*if\s*\(\s*!\s*\Q$flag\E\s*\)\s*\{/;
        my ( $branch, $branch_close ) = $k_braced->( $close + 1 + $+[0] - 1 );
        next if !defined $branch;
        next
          unless $branch =~ /kill\(\s*pid\s*,\s*SIGKILL\s*\)\s*;(.*)/s
          && $1 =~ /waitpid\(\s*pid\s*,/;
        $k_idiom   = 1;
        $k_branch  = $branch;
        $k_kill_at     = index( $k_tail, 'SIGKILL', $close );
        $k_branch_end  = $branch_close;
        last;
    }
    ok( $k_idiom,
        'issue 521: the bounded loop body itself polls and pauses, KILL and reap in the not-reaped branch' );
    my @k_blocking;
    pos($k_tail) = 0;
    while ( $k_tail =~ /\bwaitpid\s*\(([^()]*)\)/g ) {
        my ( $args, $at ) = ( $1, $-[0] );
        push @k_blocking, $args if $args !~ /\bWNOHANG\b/;
    }
    push @k_blocking, 'bare wait' if $k_tail =~ /\bwait\s*\(/;
    is_deeply( \@k_blocking, [],
        'issue 521: no blocking wait in the POSIX stop, the reap after SIGKILL included' );
    ok( $k_branch !~ /\bwhile\s*\(/
          && ( $k_branch !~ /\bfor\s*\(/ || $k_branch =~ /\bfor\s*\([^;]*;[^;]*<\s*\d+/ ),
        'issue 521: the post-KILL reap polls to a finite bound, never while' );
    ok( $k_code !~ /#endif\s*RETVAL\s*=\s*1\s*;/s
          || $k_tail =~ /helper_pid\s*=\s*pid/,
        'issue 521: a reap that times out is never normal success with the pid forgotten' );
    my ($k_start) = $k_xs =~ /\n_start\(\)\n(.*?)\nOUTPUT:/s;
    ok( defined $k_start
          && $k_start !~ /if\s*\(\s*helper_is_running_unlocked\(\)\s*\)\s*\{\s*ok\s*=\s*1\s*;\s*\}/s,
        'issue 521: a remembered pid with closed fds never reads as a started menu' );
    my $k_menu = _slurp( File::Spec->catfile( $d_repo, 'lib', 'Developer', 'Dashboard', 'System', 'Menu.pm' ) );
    ok( $k_menu !~ /_stop\(\)\s+if\s+_running\(\)/,
        'issue 521: the public stop reaches pending collection, never gated on running' );
    my ($k_public_stop) = $k_menu =~ /\nsub stop \{(.*?)\n\}/s;
    ok( defined $k_public_stop && $k_public_stop !~ /^\s*_stop\(\);\s*$/m,
        'issue 521: an unconfirmed native stop is reported, never discarded' );
}

done_testing;

package Local::SystemMenuTestStore;

sub new { bless {}, shift }

sub list_indicators {
    return (
        { name => 'build', icon => "\x{2705}", status => 'ok' },
        { name => 'hidden', icon => "\x{274C}", status => 'error' },
    );
}

1;

__END__

=head1 NAME

t/1144-issue436-single-menu-instance.t - issue 436 pins: one system menu instance per machine

=head1 PURPOSE

Pins issue 436's acceptance criteria: only one system menu helper stands per machine and a start that finds one standing yields; a menu worker ends when its service ends on every branch shape, a signal death included; and the standing instance's behaviour is unchanged.

=head1 WHY IT EXISTS

Michael's Mac showed two, then three, system menu instances at once. Maya's mapping (the ticket's evidence) found every guard in the launch chain per-process, the worker's service watch confined to one branch shape and resting on a bare kill 0, and no launch-side check or reaping anywhere. These pins hold the fix to the contract the mapping evidenced, built adversarially: each pin fails while the defect stands.

=head1 WHEN TO USE

Run when changing SystemMenu::Runner, the core's system-menu-foreground or web-foreground branches, or the menu worker's lifetime handling.

=head1 HOW TO USE

    prove -Ilib -Iblib/lib -Iblib/arch t/1144-issue436-single-menu-instance.t

Part A drives real Runner starts against fake workers, in this process and across a spawned holder process. Part B reads the core script's worker branch as source, in t/1085's manner, because the foreground process cannot run its menu in a test on this platform. Part D carries the reviewer round on the arbiter head: tokenless records at the claim and in the watch, the two-phase record's contender contract, and the takeover abort, staged against live processes, an emptied process table, an extracted watch judgement run under another user, and a directory that refuses the claim's unlink.

=head1 WHAT USES IT

The Developer Dashboard test suite; issue 436's branch proof and the Mac rig replication at the proof stage judge the live behaviour these pins contract.

=head1 EXAMPLES

The same-process case: a first runner stands its worker; a second runner's start returns nothing and its worker never enters; after the first stops, a third start succeeds. The cross-process case holds the instance in a spawned holder while this process's start yields. The source cases read the worker branch for an unwatched bare run and for an identity read in the service watch.

=cut
