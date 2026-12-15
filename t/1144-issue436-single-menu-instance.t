use strict;
use warnings;
use utf8;
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($RealBin);
use Test::More;
use JSON::XS qw(decode_json);

use lib 'lib';

use Developer::Dashboard::GoRoutine qw(process_running spawn terminate_process wait_process);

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

sub _enabled_config {
    return { collectors => [
        { name => 'build', indicator => { macmenu => JSON::XS::true, icon => "\x{2705}" } },
    ] };
}

sub _new_runner {
    my ($dir) = @_;
    return Developer::Dashboard::SystemMenu::Runner->new(
        config         => _enabled_config(),
        platform       => 'macos',
        store          => Local::SystemMenuTestStore->new,
        worker_command => _fake_worker_command($dir),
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
$SIG{TERM} = sub { $runner->stop; exit 0; };
my $pid = $runner->start or die "holder could not start its menu worker";
open my $hfh, '>', "$state_dir/holding" or die $!;
print {$hfh} "holding $pid\n";
close $hfh or die $!;
while (1) { sleep 1; }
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

    terminate_process( $child_pid, 'TERM' );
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
    if ( $holding_text && $holding_text =~ /holding ([0-9]+)/ ) {
        terminate_process( $1, 'TERM' );
    }
    my $dir_f = tempdir( CLEANUP => 1 );
    my $f = _new_runner($dir_f);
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
    terminate_process( $orphan_pid, 'TERM' );
    my $dir_l = tempdir( CLEANUP => 1 );
    my $l = _new_runner($dir_l);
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
    kill 9, $pid_g;
    # The dead worker is deliberately NOT reaped: a service
    # that never waits for its menu worker leaves it standing
    # in the process table as a zombie, token and all, and the
    # yield must judge that row as no instance, not as one.
    my $dir_h = tempdir( CLEANUP => 1 );
    my $h = _new_runner($dir_h);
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

Part A drives real Runner starts against fake workers, in this process and across a spawned holder process. Part B reads the core script's worker branch as source, in t/1085's manner, because the foreground process cannot run its menu in a test on this platform.

=head1 WHAT USES IT

The Developer Dashboard test suite; issue 436's branch proof and the Mac rig replication at the proof stage judge the live behaviour these pins contract.

=head1 EXAMPLES

The same-process case: a first runner stands its worker; a second runner's start returns nothing and its worker never enters; after the first stops, a third start succeeds. The cross-process case holds the instance in a spawned holder while this process's start yields. The source cases read the worker branch for an unwatched bare run and for an identity read in the service watch.

=cut
