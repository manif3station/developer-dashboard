# t/1307-issue868-runtime-defects.t
#
# Issue 868: Runtime/GoRoutine defects from Tim's 588 group 8,
# mapped against master c337db07 by Ruth's investigation
# (~/workspace/d2/ruth/868-investigation-c337db07.md) and seated
# by Ryan's ruling on the ticket (comment 8280826567, 1 Jan 2027).
# Four defects are pinned here; three mapped items are NOT pinned
# because the mapping showed them gone or ruled out (torn counter,
# wait_all interpreter blindness, select past 64, FIFO bound).
#
# Defect 1 - plain go abandoned at exit. A plain go routine never
# registers in the table the END drain reads (GoRoutine.pm plain
# road), so a plain routine started and never waited for is
# abandoned at exit, its work unfinished. The fix contract: finite
# plain routines are drained at normal exit under the same bound
# as triggered ones. Cells 1-3 stage child processes that exit
# without wait_all; the routine's marker file is the verdict.
# wait_all is not called in these children on purpose: it is the
# documented way round today, and a pin that called it would judge
# the way round, not the defect.
#
# Defect 2 - the END drain deadline is checked only between pump
# calls, so one blocking callback hangs exit past the 30 second
# bound, and one pump dispatching many due callbacks overruns it
# even when every callback returns. Cells 4-5 stage children whose
# exit elapsed time is the verdict: a single callback blocking 40
# seconds must not hold exit past the bound (cell 4), and nine due
# callbacks of 4 seconds each must not run the drain to 36 seconds
# (cell 5). Cells 6-7 are controls that stand green on master
# today and must stay green: a triggered callback inside the bound
# completes before exit, and a repeating service is cancelled at
# exit, never drained forever.
#
# Defect 4 - a misspelled trigger key is silently dropped by the
# go() options snapshot (only known keys are copied), so the call
# becomes a plain routine and the intended timer never exists.
# Cells 8-10 judge in-process: an unknown option key dies, naming
# the key, whether its value is defined or undef, alone or beside
# a valid key; the callback never runs. Cells 11-13 are controls:
# the known keys after and readable still stage and fire, and an
# empty options hash is still a plain routine.
#
# Defect 5 - Handle::run shifts $? right by 8 and dies only on a
# nonzero exit byte, so a subcommand killed by a signal (exit byte
# 0, signal in the low bits) returns its stdout as success. Cells
# 14-15 stage a fake d2 on PATH that prints flushed partial output
# and then kills itself (SIGTERM, SIGKILL): run() must die, and
# the death must identify a signal death - a bare "failed" that
# hides the signal would leave the next reader where December's
# reader stood. Cells 16-18 are controls standing green today: a
# nonzero exit dies with stderr attached, a clean exit returns its
# trimmed stdout, and JSON stdout returns decoded.
# Signal staging is POSIX in this file; on Windows cells 14-15 are
# named skips, never passes.
#
# Child staging follows the t/1280 house shape: one child program,
# shape named in argv, marker files written and closed per stage,
# one run per shape under a hard bound, a hang reds as a hang.
# No retry, no sleep masking in the parent beyond the poll slice.
#
# Hostile-read additions (Ruth, 2 Jan 2027, on Tomas's implemented
# head 2d357c5c): two cells. D1 nested is a GAP: a plain routine
# that starts another plain routine - wait_all waits for the
# nested routine (the investigation's item 3 evidence), so the
# exit drain must too; at 2d357c5c the inner marker never lands
# and the child is gone in milliseconds, the nested routine
# abandoned. D2 sysblock is a strengthening cell that stands
# GREEN at 2d357c5c: a callback blocked in a child-process wait
# (system) is cut at the deadline like a Perl-level block - the
# first probes seemed to show the wait's full length, but that
# was the probe pipeline waiting on the orphaned sleeper's
# inherited stdout; measured with output to a file, exit lands
# at 30.0 seconds and the sleeper is left behind, as it should
# be. Cells 4-5 cover the Perl-level blocks (sleep, and a busy
# loop in the probes).
#
# Reviewer-premise addition (Ruth, 2 Jan 2027, PR 887): a third
# hostile cell, D1 failstart. The drain registration is made
# before _eng_go runs, and go()'s own designed failure exit
# (rc != 0) leaves it behind, so a caller who catches the death
# and exits normally is held the full 30 seconds by a channel
# close that can never come - probed at 05f3c51a: the main body
# completes and exit lands at 30.03 seconds. The cell stages
# that failure road (the override supplies the code's own
# failure value; the judged behaviour, a prompt exit, is the
# product's) and stands red until the fix registers only a
# routine that actually started.
#
# Reviewer-premise additions (Ruth, 2 Jan 2027, PR 890): two
# more cells. D1 watcher: the nested fix's engine witness
# counts every engine thread, so an unstopped context watcher
# - a standing service the original design never drained -
# holds exit for the full deadline whenever the process also
# ran a plain routine (probed: watcher alone 1.03s, watcher
# plus one plain routine 31.06s). D2 nested-wait: a deadline
# falling while a nested pump WAITS is not delivered until
# that wait returns (probed: exit at 45.04s against a 45s
# trigger inside pump(60)), because the nested wait is sized
# by the callback's pump argument, which the drain cannot
# see. Together with the nested cell they state the contract:
# the drain waits for nested plain routines, not for standing
# watchers, and its deadline binds every wait it enters.
#
# Capacity addition (Ruth, 2 Jan 2027, Gitar's registry point,
# judged standing in the 1de514c2 re-verification): the
# registry channel holds 4096 registrations and nothing
# receives from it before the END drain, so the fallback
# blocking send behind a full channel parks the caller in
# go() itself - probed: 4200 sequential plain routines
# complete at the pre-registry head and park at the crossing
# at 1de514c2 - and the fallback send's return is unchecked,
# so a registration lost there would reopen defect 1 in
# silence. The volume cell stages the crossing itself; its
# bound is generous because the staging is thread churn
# (about 85 seconds of it on an idle box at the old head).
#
# HOW TO USE: prove -Iblib/lib -Iblib/arch t/1307-issue868-runtime-defects.t

use strict;
use warnings;

use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin ();
use IPC::Open3 qw(open3);
use POSIX qw(WNOHANG);
use Symbol qw(gensym);
use Test::More;
use Time::HiRes ();

use Developer::Dashboard::GoRoutine qw(go wait_all);

plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

my $repo = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, '..' ) );
my $root = tempdir( CLEANUP => 1 );

# ------------------------------------------------------------------
# The child program: one program, shape named in argv.
# ------------------------------------------------------------------
my $child = File::Spec->catfile( $root, 'child.pl' );
{
    open my $fh, '>', $child or die $!;
    print {$fh} <<'CHILD';
use strict;
use warnings;
use File::Spec;
my ( $shape, $dir ) = @ARGV;
sub mark {
    my ( $name, $value ) = @_;
    my $p = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $p or die "$p: $!";
    print {$fh} ( $value // '1' );
    close $fh or die $!;
}
sub append_mark {
    my ( $name, $value ) = @_;
    my $p = File::Spec->catfile( $dir, $name );
    open my $fh, '>>', $p or die "$p: $!";
    print {$fh} "$value\n";
    close $fh or die $!;
}
use Developer::Dashboard::GoRoutine qw(go);

if ( $shape eq 'plain-exit' ) {
    go { select undef, undef, undef, 1; mark('done'); };
}
elsif ( $shape eq 'plain-many' ) {
    for my $i ( 1 .. 3 ) {
        go { select undef, undef, undef, 1; mark("done$i"); };
    }
}
elsif ( $shape eq 'plain-slow' ) {
    go { select undef, undef, undef, 3; mark('done'); };
}
elsif ( $shape eq 'plain-nested' ) {
    go {
        go { select undef, undef, undef, 2; mark('inner'); };
        mark('outer');
    };
}
elsif ( $shape eq 'plain-failstart' ) {
    # Stage the code's own designed failure road: the engine
    # reports it could not start a thread (the rc != 0 case
    # go() dies on). The death is caught, as any caller may
    # catch it, and the program then exits at once.
    no warnings 'redefine';
    local *Developer::Dashboard::GoRoutine::_eng_go = sub { 1 };
    my $err = do { local $@; eval { go { mark('never') }; 1 } ? '' : $@ };
    mark( 'death', $err );
}
elsif ( $shape eq 'plain-watcher' ) {
    # A standing context watcher that is never stopped, plus
    # one plain routine. The watcher is a service standing on
    # the context's done channel, not unfinished work.
    my $stop = Developer::Dashboard::GoRoutine::context(
        after => 't1307watcher', sub { mark('watcher-fired') } );
    go { select undef, undef, undef, 0.5; mark('done'); };
    select undef, undef, undef, 1;
}
elsif ( $shape eq 'plain-volume' ) {
    # More plain routines, started and finished one after
    # another, than the drain registry channel holds:
    # registrations accumulate unconsumed until exit, so
    # crossing the capacity is the staging.
    my $started = 0;
    for my $i ( 1 .. 4200 ) {
        go { 1 };
        $started++;
        Developer::Dashboard::GoRoutine::wait_all()
          if $started % 500 == 0;
    }
    Developer::Dashboard::GoRoutine::wait_all();
    mark('done');
}
elsif ( $shape eq 'drain-nested-wait' ) {
    # The first routine's callback enters a nested pump with a
    # long wait; the second routine's trigger is what the
    # nested wait is waiting for, far past the drain deadline.
    go { Developer::Dashboard::GoRoutine::pump(60); } { after => 0.05 };
    go { mark('b'); } { after => 45 };
}
elsif ( $shape eq 'drain-block' ) {
    go { select undef, undef, undef, 40; } { after => 0.05 };
}
elsif ( $shape eq 'drain-sysblock' ) {
    go { system( $^X, '-e', 'sleep 40' ); mark('done'); } { after => 0.05 };
}
elsif ( $shape eq 'drain-multi' ) {
    for my $i ( 1 .. 9 ) {
        go { append_mark( 'multi', $i ); select undef, undef, undef, 4; }
          { after => 0.05 };
    }
}
elsif ( $shape eq 'drain-under' ) {
    go { select undef, undef, undef, 3; mark('done'); } { after => 0.05 };
}
elsif ( $shape eq 'drain-repeat' ) {
    go { mark('tick') } { every => 0.1 };
    # A repeating service runs only while the program pumps; main
    # pumps for about a second, then returns, and the END drain
    # must cancel the service, never drain it forever.
    Developer::Dashboard::GoRoutine::pump(0.15) for 1 .. 7;
}
else { die "unknown shape $shape" }
CHILD
    close $fh or die $!;
}

# run_child($shape, $bound_seconds)
# Runs one child shape under a hard bound.
# Output: hashref { exited, status, elapsed, dir }.
sub run_child {
    my ( $shape, $bound ) = @_;
    my $dir = File::Spec->catdir( $root, $shape );
    make_path($dir);
    my $err = gensym;
    my $pid = open3( my $in, my $out, $err, $^X,
        '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
        '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
        $child, $shape, $dir );
    close $in;
    my $start   = Time::HiRes::time();
    my $status;
    while (1) {
        my $done = waitpid( $pid, WNOHANG );
        if ( $done == $pid ) { $status = $?; last; }
        if ( Time::HiRes::time() - $start > $bound ) {
            kill 9, $pid;
            waitpid( $pid, 0 );
            return { exited => 0, status => undef,
                elapsed => Time::HiRes::time() - $start, dir => $dir };
        }
        Time::HiRes::sleep(0.05);
    }
    return { exited => 1, status => $status,
        elapsed => Time::HiRes::time() - $start, dir => $dir };
}

sub marker {
    my ( $dir, $name ) = @_;
    my $p = File::Spec->catfile( $dir, $name );
    return undef if !-e $p;
    open my $fh, '<', $p or die $!;
    local $/;
    my $v = <$fh>;
    close $fh;
    return $v;
}

# ------------------------------------------------------------------
# Defect 1 - plain go abandoned at exit (cells 1-3)
# ------------------------------------------------------------------
{
    my $r = run_child( 'plain-exit', 15 );
    ok( $r->{exited} && $r->{status} == 0, 'D1: plain-exit child exits clean' );
    is( marker( $r->{dir}, 'done' ), '1',
        'D1: plain routine finished before exit without wait_all' );
    cmp_ok( $r->{elapsed}, '<', 10, 'D1: plain-exit child exits promptly' );
}
{
    my $r = run_child( 'plain-many', 15 );
    ok( $r->{exited} && $r->{status} == 0, 'D1: plain-many child exits clean' );
    is( marker( $r->{dir}, 'done1' ), '1', 'D1: plain routine 1 of 3 finished' );
    is( marker( $r->{dir}, 'done2' ), '1', 'D1: plain routine 2 of 3 finished' );
    is( marker( $r->{dir}, 'done3' ), '1', 'D1: plain routine 3 of 3 finished' );
}
{
    my $r = run_child( 'plain-slow', 20 );
    is( marker( $r->{dir}, 'done' ), '1',
        'D1: slow plain routine (3s) finished before exit' );
    cmp_ok( $r->{elapsed}, '>=', 2.5,
        'D1: exit waited for the slow plain routine' );
    cmp_ok( $r->{elapsed}, '<', 15, 'D1: plain-slow child exits promptly' );
}
{
    my $r = run_child( 'plain-nested', 15 );
    ok( $r->{exited} && $r->{status} == 0, 'D1 nested: child exits clean' );
    is( marker( $r->{dir}, 'outer' ), '1', 'D1 nested: outer plain routine ran' );
    is( marker( $r->{dir}, 'inner' ), '1',
        'D1 nested: plain routine started by a plain routine finished before exit' );
    cmp_ok( $r->{elapsed}, '<', 10, 'D1 nested: child exits promptly' );
}

{
    my $r = run_child( 'plain-failstart', 40 );
    ok( $r->{exited} && $r->{status} == 0, 'D1 failstart: child exits clean after a failed start' );
    like( marker( $r->{dir}, 'death' ) // '', qr/could not start an engine thread/,
        'D1 failstart: the failed start dies with the designed message' );
    ok( !defined marker( $r->{dir}, 'never' ), 'D1 failstart: the unstarted routine never ran' );
    cmp_ok( $r->{elapsed}, '<', 10,
        'D1 failstart: exit is prompt, not held to the drain deadline by the leaked registration' );
}

{
    my $r = run_child( 'plain-watcher', 20 );
    ok( $r->{exited} && $r->{status} == 0, 'D1 watcher: child exits clean' );
    is( marker( $r->{dir}, 'done' ), '1', 'D1 watcher: the plain routine finished' );
    cmp_ok( $r->{elapsed}, '<', 10,
        'D1 watcher: a standing context watcher does not hold the exit' );
}

{
    my $r = run_child( 'plain-volume', 300 );
    ok( $r->{exited} && $r->{status} == 0,
        'D1 volume: a child starting 4200 plain routines exits clean' );
    is( marker( $r->{dir}, 'done' ), '1',
        'D1 volume: all 4200 routines were started and waited for' );
    cmp_ok( $r->{elapsed}, '<', 290,
        'D1 volume: crossing the registry capacity does not park the caller' );
}

# ------------------------------------------------------------------
# Defect 2 - END drain deadline only between pump calls (cells 4-7)
# ------------------------------------------------------------------
{
    my $r = run_child( 'drain-block', 50 );
    ok( $r->{exited}, 'D2: drain-block child exits at all' );
    cmp_ok( $r->{elapsed}, '<', 37,
        'D2: one callback blocking 40s does not hold exit past the 30s bound' );
}
{
    my $r = run_child( 'drain-sysblock', 55 );
    ok( $r->{exited}, 'D2 sysblock: child exits at all' );
    cmp_ok( $r->{elapsed}, '<', 37,
        'D2 sysblock: callback blocked in a child-process wait does not hold exit past the 30s bound' );
}
{
    my $r = run_child( 'drain-nested-wait', 55 );
    ok( $r->{exited} && $r->{status} == 0, 'D2 nested-wait: child exits clean' );
    cmp_ok( $r->{elapsed}, '<', 37,
        'D2 nested-wait: a deadline falling inside a nested pump wait still ends exit at the bound' );
}
{
    my $r = run_child( 'drain-multi', 50 );
    ok( $r->{exited}, 'D2: drain-multi child exits at all' );
    cmp_ok( $r->{elapsed}, '<', 34,
        'D2: nine due callbacks of 4s do not overrun the 30s bound' );
    my $log = marker( $r->{dir}, 'multi' ) // '';
    my @ran = grep { length } split /\n/, $log;
    ok( @ran >= 1, 'D2: drain ran at least the first due callback' );
}
{
    my $r = run_child( 'drain-under', 20 );
    is( marker( $r->{dir}, 'done' ), '1',
        'D2 control: callback inside the bound completes before exit' );
    cmp_ok( $r->{elapsed}, '>=', 2.5, 'D2 control: drain waited inside the bound' );
    cmp_ok( $r->{elapsed}, '<', 15, 'D2 control: drain-under child exits promptly' );
}
{
    my $r = run_child( 'drain-repeat', 15 );
    ok( $r->{exited} && $r->{status} == 0,
        'D2 control: repeating service child exits clean' );
    is( marker( $r->{dir}, 'tick' ), '1', 'D2 control: repeating service ran' );
    cmp_ok( $r->{elapsed}, '<', 10,
        'D2 control: repeating service cancelled at exit, not drained' );
}

# ------------------------------------------------------------------
# Defect 4 - misspelled trigger silently becomes plain (cells 8-13)
# ------------------------------------------------------------------
sub d4_marker {    # a go callback runs in a cloned interpreter, so
    my ($name) = @_;    # only a file can witness that it ran at all
    return File::Spec->catfile( $root, $name );
}
sub d4_ran {
    my ($name) = @_;
    return -e d4_marker($name) ? 1 : 0;
}
sub d4_write {
    my ($name) = @_;
    my $p = d4_marker($name);
    open my $fh, '>', $p or die $!;
    print {$fh} '1';
    close $fh or die $!;
}
{
    my $err = do { local $@; eval { go { d4_write('d4-afetr') } { afetr => 60 }; 1 } ? '' : $@ };
    ok( $err ne '', 'D4: misspelled key afetr dies' );
    like( $err, qr/afetr/, 'D4: the death names the misspelled key' );
    wait_all();
    is( d4_ran('d4-afetr'), 0, 'D4: the misspelled call never ran as a plain routine' );
}
{
    my $err = do { local $@; eval { go { d4_write('d4-undef') } { afetr => undef }; 1 } ? '' : $@ };
    ok( $err ne '', 'D4: misspelled key with undef value still dies' );
    like( $err, qr/afetr/, 'D4: the undef death names the key' );
    wait_all();
    is( d4_ran('d4-undef'), 0, 'D4: the undef misspelling never ran either' );
}
{
    my $err = do { local $@; eval { go { d4_write('d4-evrey') } { after => 5, evrey => 5 }; 1 } ? '' : $@ };
    ok( $err ne '', 'D4: unknown key beside a valid key dies' );
    like( $err, qr/evrey/, 'D4: the beside-valid death names the unknown key' );
    # The wait comes first, as in the sibling cells: beside a
    # valid after => 5 trigger, an immediate check would read
    # "never ran" while the timer was still pending if a
    # regression ever registered the valid trigger before the
    # death - and the pending timer would leak into the next
    # cells' wait_all. At the correct head nothing registered,
    # so the wait returns at once.
    wait_all();
    is( d4_ran('d4-evrey'), 0, 'D4: the beside-valid call never ran' );
}
{
    my $fired = 0;
    go { $fired = 1 } { after => 0.05 };
    wait_all();
    is( $fired, 1, 'D4 control: known key after still fires' );
}
{
    pipe( my $rdr, my $wtr ) or die $!;
    my $fired = 0;
    go { my $b; sysread( $rdr, $b, 1 ); $fired = 1 } { readable => $rdr };
    syswrite( $wtr, 'x' );
    wait_all();
    is( $fired, 1, 'D4 control: known key readable still fires' );
    close $wtr;
    close $rdr;
}
{
    go { d4_write('d4-empty') } {};
    wait_all();
    is( d4_ran('d4-empty'), 1,
        'D4 control: empty options hash is a plain routine and runs' );
}

# ------------------------------------------------------------------
# Defect 5 - signal-killed Handle reports success (cells 14-18)
# ------------------------------------------------------------------
my $fakebin = File::Spec->catdir( $root, 'fakebin' );
make_path($fakebin);
sub write_fake_d2 {
    my ( $name, $body ) = @_;
    my $p = File::Spec->catfile( $fakebin, $name );
    open my $fh, '>', $p or die $!;
    print {$fh} "#!$^X\n\$| = 1;\n$body\n";
    close $fh or die $!;
    chmod 0755, $p or die $!;
    return $p;
}
write_fake_d2( 'd2', q{print "partial-output\n";} );
require Developer::Dashboard::Handle;
my $handle = Developer::Dashboard::Handle->new( cwd => $root );

SKIP: {
    skip 'signal-death staging is POSIX in this file', 4 if $^O eq 'MSWin32';
    {
        local $ENV{PATH} = "$fakebin$Config::Config{path_sep}$ENV{PATH}";
        write_fake_d2( 'd2', q{print "partial-output\n"; kill 15, $$;} );
        my $err = do { local $@; eval { $handle->run('whatever'); 1 } ? '' : $@ };
        ok( $err ne '', 'D5: SIGTERM-killed subcommand dies, never returns success' );
        like( $err, qr/signal/i, 'D5: the SIGTERM death identifies a signal death' );
    }
    {
        local $ENV{PATH} = "$fakebin$Config::Config{path_sep}$ENV{PATH}";
        write_fake_d2( 'd2', q{print "partial-output\n"; kill 9, $$;} );
        my $err = do { local $@; eval { $handle->run('whatever'); 1 } ? '' : $@ };
        ok( $err ne '', 'D5: SIGKILL-killed subcommand dies, never returns success' );
        like( $err, qr/signal/i, 'D5: the SIGKILL death identifies a signal death' );
    }
}
{
    local $ENV{PATH} = "$fakebin$Config::Config{path_sep}$ENV{PATH}";
    write_fake_d2( 'd2', q{print STDERR "boom-err\n"; exit 3;} );
    my $err = do { local $@; eval { $handle->run('whatever'); 1 } ? '' : $@ };
    ok( $err ne '', 'D5 control: nonzero exit still dies' );
    like( $err, qr/boom-err/, 'D5 control: nonzero death carries stderr' );
}
{
    local $ENV{PATH} = "$fakebin$Config::Config{path_sep}$ENV{PATH}";
    write_fake_d2( 'd2', q{print "hello\n";} );
    is( $handle->run('whatever'), 'hello',
        'D5 control: clean exit returns trimmed stdout' );
}
{
    local $ENV{PATH} = "$fakebin$Config::Config{path_sep}$ENV{PATH}";
    write_fake_d2( 'd2', q{print "{\"a\":1}\n";} );
    my $v = $handle->run('whatever');
    is( ref $v eq 'HASH' ? $v->{a} : undef, 1,
        'D5 control: JSON stdout returns decoded' );
}

done_testing();

__END__

=head1 NAME

t/1307-issue868-runtime-defects.t - the four seated issue 868 Runtime/GoRoutine defects, pinned at their fix contracts

=head1 PURPOSE

Pins the four defects Ryan seated from the 868 mapping at master
c337db07: a plain go routine is abandoned at exit because it never
registers in the table the END drain reads; the END drain's 30
second deadline is checked only between pump calls, so one blocking
callback, or one pump dispatching many due callbacks, overruns it;
a misspelled go() trigger key is silently dropped by the options
snapshot and the call becomes a plain routine; and Handle::run
returns a signal-killed subcommand's stdout as success because it
judges only the exit byte of $?. The three mapped items shown gone
on master (torn write counter, wait_all interpreter blindness,
WebSocket select past 64) and the ruled-out FIFO bound are not
pinned here.

=head1 WHY IT EXISTS

Each defect is a silent failure of a public contract: work that
never runs, an exit that hangs past its own bound, a timer that
never exists, and a killed command reported as done. All four were
documented as defects in the product's own pages while the code
stood unchanged, so only executable pins at the fix contracts
close them.

=head1 WHEN TO USE

On every proof leg. Exit and drain behaviour is staged in child
processes, so a native death or a hang reds exactly its own cell
under its hard bound. The Handle signal cells are POSIX staging
and are named skips on Windows, never passes.

=head1 HOW TO USE

prove -Iblib/lib -Iblib/arch t/1307-issue868-runtime-defects.t

=head1 WHAT USES IT

The branch proof for issue 868 and any later change to GoRoutine
exit drain, go() option handling, or Handle::run status judging.

=head1 EXAMPLES

A child whose plain routine sleeps one second and writes a marker,
exiting without wait_all: the marker stands once plain routines
are drained at exit, and is absent while they are abandoned. A
child whose triggered callback blocks 40 seconds: exit lands
inside the 30 second bound once the deadline binds between
callbacks, and at 40 seconds while it does not.

=head1 EXPECTED STATE

Red on master in exactly the defect cells: the plain-routine
markers, the two drain elapsed cells, the misspelling cells and
the two signal cells - 20 reds of the original 41. Every control
stands green on master and must stay green: the inside-bound
drain, repeating service cancellation, the known-key and
empty-options controls, and the Handle nonzero-exit,
clean-stdout and JSON controls. Of the two hostile-read cells
added 2 Jan 2027, the sysblock cell stands green at the first
implemented head 2d357c5c, and the nested cell stands red there
- the drain does not yet wait for a plain routine started by a
plain routine - and green once it does, at head 05f3c51a. A
third hostile cell, D1 failstart, was added on the PR 887
reviewer premise: a failed engine start leaks its drain
registration and holds exit to the full deadline, and it
stands red until the fix registers only a routine that
actually started. Two further cells from the PR 890 premises
stand red the same way: the standing-watcher cell (an
unstopped context watcher holds exit to the deadline) and
the nested-wait cell (a deadline falling inside a nested
pump's wait is not delivered until the wait returns). One
further cell from the re-verification of that round: the
registry capacity cell, red at 1de514c2 where the crossing
parks the caller. 59 tests in all; at 1de514c2 exactly the
three volume assertions stand red and everything else is
green.
