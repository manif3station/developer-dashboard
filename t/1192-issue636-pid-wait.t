#!/usr/bin/env perl
use strict;
use warnings;
# Issue 636: a pid trigger must fire promptly however it is waited on.
# Ruling (Ryan, 18 Dec 2026): the C wait slices at 25ms while pids
# stand, so a pid exit is seen within 50ms; EINTR recomputes the
# remaining time, never retries the full wait; no spin, judged by
# waiter CPU. Ruled, not yet implemented at the TDD head. Latency
# cells assert exit plus 1s: a loaded rig cannot judge 50ms
# honestly, but exit+1s is still 20x the ruled exit bound and a
# 2s-slice mutant reds. The POD must name the bound (pinned below);
# Wiki paper is Tim's, not pinned here. Spin CPU is a no-busy-spin
# cell only, not slice evidence: it cannot tell 25ms from 1ms.
# Every cell is an isolated helper process under a parent cap: the
# defect is an hour-long C wait and alarm cannot break it (EINTR
# retries), so the parent kills a helper that overruns and the cell
# reds instead of hanging the suite.
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Developer::Dashboard::GoRoutine ();
use Test::More;
use Time::HiRes ();
# No ithreads skip: triggered routines are the threadless road, so
# macOS threadless perl must judge this file, not skip it.

my $dir = tempdir( CLEANUP => 1 );
my @inc = map { "-I$_" } grep { -d } @INC;
unshift @inc, '-I' . File::Spec->catdir( $Bin, '..', 'lib' );

my $prelude = <<'PERL';
use strict; use warnings;
use Time::HiRes ();
use IO::Socket::INET;
use Developer::Dashboard::GoRoutine qw(go wait_all);
my $GR = 'Developer::Dashboard::GoRoutine';
sub now { Time::HiRes::time() }
# Per-child exit instant, CodeRabbit 4983778716: upper bounds timed
# from spawn included child Perl startup, a false red on a loaded VM
# however promptly the callback fired. Every child now stamps its
# own file just before exit (a parent-named DD636_EXIT is consumed
# by the first child only, so two pids never share one), and latency
# is measured from that stamp. No stamp reads 99, never a pass.
my %exit_file; my $child_n=0;
sub child { my ($s,$code)=@_; $code//=5;
  my $ef = delete $ENV{DD636_EXIT};
  $ef //= $ARGV[0] . '.exit' . ++$child_n;
  my $prog = "select undef,undef,undef,$s;"
    . q{ if ($ENV{DD636_EXIT}) { require Time::HiRes; open my $f,'>',$ENV{DD636_EXIT}; print $f Time::HiRes::time(); close $f } }
    . " exit $code;";
  my $pid;
  { local $ENV{DD636_EXIT}=$ef;
    $pid = $GR->can('spawn')->([ $^X, '-e', $prog ], {}); }
  $exit_file{$pid}=$ef; return $pid; }
sub exit_ts { my ($p)=@_; my $path=$exit_file{$p//''} or return 0;
  open my $f,'<',$path or return 0; my $v=<$f>; close $f; return $v||0 }
sub lat { my ($p)=@_; my $e=exit_ts($p); return $e ? now()-$e : 99 }
sub out { my %h=@_; print "$_=$h{$_}\n" for sort keys %h; }
# Premise probe, CodeRabbit PR640: does this platform's poll truly
# reject 100 entries past a 64 fd limit with EINVAL? Same shape the
# C wait stages, through core IO::Poll. Where it does not, the error
# cells skip instead of judging a normal blocking poll.
sub poll_einval { my ($srv)=@_; require IO::Poll; require Errno;
  my $f = IO::Poll->can('_poll') or return 0;
  my @a; push @a, fileno($srv), IO::Poll::POLLIN() for 1..100;
  my $rc = $f->(0, @a); my $e = $! + 0;
  return (defined $rc && $rc < 0 && $e == Errno::EINVAL()) ? 1 : 0; }
PERL

sub run_case {
    my ( $name, $code, $cap, $opts ) = @_;
    $cap //= 12;
    $opts //= {};
    my $script = File::Spec->catfile( $dir, "$name.pl" );
    my $result = File::Spec->catfile( $dir, "$name.out" );
    open my $fh, '>', $script or die $!;
    print {$fh} $prelude, $code;
    close $fh;
    # Native spawn, never direct Perl process creation (t/246,
    # CodeRabbit PR640): redirection, cap and status all preserved.
    my $errfile = "$result.err";
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, @inc, $script, $result ],
        { stdout => $result, stderr => $errfile } );
    my $t0 = Time::HiRes::time();
    my $done = 0;
    my $status;
    while ( Time::HiRes::time() - $t0 < $cap ) {
        if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) {
            $status = Developer::Dashboard::GoRoutine::wait_process($pid);
            $done = 1;
            last;
        }
        Time::HiRes::sleep(0.05);
    }
    if ( !$done ) { kill 'KILL', $pid; Developer::Dashboard::GoRoutine::wait_process($pid) }
    # CodeRabbit PR640: reaped is not succeeded. Several helpers print
    # their metrics before a final wait_process, so a die after the
    # print passed every metric. A nonzero exit or signal now reds the
    # cell; capped stays distinct in the diag and the capped field.
    ok( $done && defined $status && $status == 0,
        "$name helper exits cleanly, not merely reaped" )
        unless $opts->{allow_nonzero};
    my %h = (
        capped => $done ? 0 : 1,
        wall   => Time::HiRes::time() - $t0,
        status => defined $status ? $status : -1,
        exit   => defined $status ? $status : -1,
    );
    if ( open my $in, '<', $result ) {
        while (<$in>) { $h{$1} = $2 if /^(\w+)=(.*)$/ }
    }
    diag("$name: " . join( ' ', map { "$_=$h{$_}" } sort keys %h ));
    return \%h;
}

# 1 lone pid wait_all
$ENV{DD636_EXIT} = File::Spec->catfile( $dir, 'lone.exit' );
my $r = run_case( lone => <<'PERL' );
my $p = child(1); my $t0=now(); my $ran=0; my $at=0;
my $alive = kill 0, $p; print "alive=$alive\n"; STDOUT->flush;
my $lat=99; my $r = go sub { $ran=1; $at=now()-$t0; $lat=lat($p) }, { pid => $p };
wait_all();
out( ran=>$ran, at=>$at, lat=>$lat, status=>$r->status,
     code=>Developer::Dashboard::GoRoutine::wait_process($p) );
PERL
ok( $r->{alive}, 'premise: child alive at registration' );
ok( !$r->{capped} && $r->{ran}, 'lone pid wait_all fires' );
cmp_ok( $r->{lat} // 99, '<', 1, 'lone pid callback within 1s of child exit instant' );
cmp_ok( $r->{lat} // -1, '>=', 0, 'exit instant recorded before callback' );
delete $ENV{DD636_EXIT};
is( $r->{status}, 'done', 'lone pid done' );
is( $r->{code}, 5, 'status still collectable, exact code' );

# 2 pump(undef) progress, not early 0
$r = run_case( pumpundef => <<'PERL' );
my $p=child(1); my $t0=now(); my $ran=0; my $lat=99;
go sub { $ran=1; $lat=lat($p) }, { pid=>$p };
my $prog = Developer::Dashboard::GoRoutine::pump(undef);
out( ran=>$ran, prog=>$prog, elapsed=>now()-$t0, lat=>$lat );
Developer::Dashboard::GoRoutine::wait_process($p);
PERL
ok( !$r->{capped} && $r->{ran}, 'pump(undef) lone pid fires' );
cmp_ok( $r->{prog} // 0, '>=', 1, 'pump(undef) returns progress, not early 0' );
cmp_ok( $r->{lat} // 99, '<', 1, 'pump(undef) callback within 1s of child exit instant' );

# 3 pid plus far timer, separate and combined
$r = run_case( fartimer => <<'PERL' );
my $p=child(1); my $t0=now(); my ($ran,$timer,$at)=(0,0,0); my $lat=99;
go sub { $ran=1; $at=now()-$t0; $lat=lat($p) }, { pid=>$p };
my $t = go sub { $timer=1 }, { after=>30 };
Developer::Dashboard::GoRoutine::pump(undef);
out( ran=>$ran, timer=>$timer, at=>$at, lat=>$lat ); $t->kill;
Developer::Dashboard::GoRoutine::wait_process($p);
PERL
ok( !$r->{capped} && $r->{ran} && !$r->{timer}, 'pid beats far timer, timer not early' );
cmp_ok( $r->{lat} // 99, '<', 1, 'far timer callback within 1s of child exit instant' );

$r = run_case( combined => <<'PERL' );
my $p=child(1); my $t0=now(); my ($ran,$at)=(0,0); my $lat=99;
go sub { $ran=1; $at=now()-$t0; $lat=lat($p) }, { pid=>$p, after=>30 };
Developer::Dashboard::GoRoutine::pump(undef);
out( ran=>$ran, at=>$at, lat=>$lat );
Developer::Dashboard::GoRoutine::wait_process($p);
PERL
ok( !$r->{capped} && $r->{ran}, 'combined after+pid fires on pid' );
cmp_ok( $r->{lat} // 99, '<', 1, 'combined callback within 1s of child exit instant' );

# 4 idle socket
$r = run_case( idlesock => <<'PERL' );
my $srv = IO::Socket::INET->new(Listen=>1,LocalAddr=>'127.0.0.1',LocalPort=>0,Proto=>'tcp',ReuseAddr=>1) or die $!;
my $p=child(1); my $t0=now(); my ($ran,$at)=(0,0); my $lat=99;
go sub { $ran=1; $at=now()-$t0; $lat=lat($p) }, { pid=>$p };
my $io = go sub { }, { readable=>$srv };
Developer::Dashboard::GoRoutine::pump(undef);
out( ran=>$ran, at=>$at, lat=>$lat ); $io->kill;
Developer::Dashboard::GoRoutine::wait_process($p);
PERL
ok( !$r->{capped} && $r->{ran}, 'pid plus idle socket fires' );
cmp_ok( $r->{lat} // 99, '<', 1, 'idle socket callback within 1s of child exit instant' );

# 5 END drain
my $marker = File::Spec->catfile( $dir, 'end.marker' );
$ENV{DD636_MARKER} = $marker;
$ENV{DD636_EXIT} = File::Spec->catfile( $dir, 'end.exit' );
$r = run_case( enddrain => <<'PERL', 15 );
my $p=child(1);
go sub { open my $m,'>',$ENV{DD636_MARKER}; print $m now(); close $m }, { pid=>$p };
out( registered=>1 );
PERL
ok( !$r->{capped}, 'END drain does not sleep its 30s' );
ok( -e $marker, 'END drain ran the callback' );
my $cb = do { open my $f,'<',$marker; $f ? scalar <$f> : 0 };
my $ex = do { open my $f,'<',$ENV{DD636_EXIT}; $f ? scalar <$f> : 0 };
cmp_ok( ( $cb && $ex ) ? $cb - $ex : 99, '<', 5,
    'END drain callback within 5s of child exit, startup excluded' );
cmp_ok( ( $cb && $ex ) ? $cb - $ex : -1, '>=', 0, 'drain interval real' );
delete $ENV{DD636_EXIT};

# 6 controls: already exited, caller bounds, timeout beats pid
$r = run_case( controls => <<'PERL' );
my $p=child(0,7); Developer::Dashboard::GoRoutine::wait_process($p);
my $ran=0; go sub { $ran=1 }, { pid=>$p };
my $t0=now(); Developer::Dashboard::GoRoutine::pump(2); my $exited=now()-$t0;
my $live=child(30); my $lr=go sub { }, { pid=>$live };
$t0=now(); Developer::Dashboard::GoRoutine::pump(0.2); my $bounded=now()-$t0;
$t0=now(); Developer::Dashboard::GoRoutine::pump(0); my $zero=now()-$t0;
$lr->kill; kill 'KILL', $live; Developer::Dashboard::GoRoutine::wait_process($live);
my $live2=child(30); my $tr=go sub { }, { pid=>$live2 }; $tr->timeout(0.2);
$t0=now(); Developer::Dashboard::GoRoutine::pump(undef); my $tout=now()-$t0;
kill 'KILL', $live2; Developer::Dashboard::GoRoutine::wait_process($live2);
out( ran=>$ran, exited=>$exited, bounded=>$bounded, zero=>$zero,
     tout=>$tout, tstatus=>$tr->status );
PERL
ok( $r->{ran}, 'already-exited fires' );
cmp_ok( $r->{exited} // 99, '<', 0.5, 'already-exited immediate, not the full pump(2)' );
cmp_ok( $r->{bounded} // 99, '<', 1.5, 'pump(0.2) caller bound honoured' );
cmp_ok( $r->{bounded} // 0, '>=', 0.15, 'pump(0.2) truly waited' );
cmp_ok( $r->{zero} // 99, '<', 1, 'pump(0) at once' );
is( $r->{tstatus}, 'timed_out', 'routine timeout beats pid' );
cmp_ok( $r->{tout} // 99, '<', 2, 'timeout prompt' );

# 7 spin: long child, no early callback, CPU ceiling
$r = run_case( spin => <<'PERL', 20 );
my $p=child(4); my $t0=now(); my ($ran,$at,$exited)=(0,0,0); my $lat=99;
go sub { $ran=1; $at=now()-$t0; $lat=lat($p);
  $exited=Developer::Dashboard::GoRoutine::process_exited($p)?1:0 }, { pid=>$p };
my @c0=times(); wait_all(); my @c1=times();
out( ran=>$ran, at=>$at, lat=>$lat, exited=>$exited, cpu=>($c1[0]+$c1[1])-($c0[0]+$c0[1]) );
Developer::Dashboard::GoRoutine::wait_process($p);
PERL
ok( !$r->{capped} && $r->{ran}, 'long child fires' );
cmp_ok( $r->{at} // 0, '>=', 3.5, 'no callback before exit' );
cmp_ok( $r->{lat} // 99, '<', 1, 'long child callback within 1s of its exit instant' );
cmp_ok( $r->{cpu} // 99, '<', 0.5, 'no spin: waiter CPU under 0.5s in 4s' );
ok( $r->{exited}, 'child truly exited inside its callback, not merely late' );

# 8 EINTR: handled signal mid far-timer wait must not extend it
SKIP: {
    # 5, checked: the run_case clean-exit ok plus the 4 below.
    skip 'EINTR is POSIX only', 5 if $^O eq 'MSWin32';
    $r = run_case( eintr => <<'PERL', 15 );
# Synchronised, CodeRabbit PR640: fixed delay from spawn proved no
# ordering. Sender waits for the ready marker written at wait entry,
# and the handler counts only signals while the wait flag stands.
# Signal train and a longer timer, CodeRabbit 4983778722: two
# signals could both land before the C poll if the helper paused
# after the marker, and repetition alone on a 3s timer does not fix
# it - a pause P shrinks the slice to 3-P, so a full-restart mutant
# last signalled at 2.6 ends at 5.6-P and passes a 4.5 bound once P
# passes 1.1s. Here USR1 lands every 0.4s to ready+5.6 against a 6s
# timer and a 7.5 bound: recomputing the remaining time ends at 6
# however many EINTRs land, while a full restart ends at
# 5.6+(6-P)=11.6-P, red unless the pause between marker and poll
# exceeds 4.1s, far past the 1s slack every latency cell above
# tolerates. No C seam closes that residue, and handler times
# cannot: a safe handler runs only once the C wait returns. A sender
# stretched by load pushes its last signal later, extending a mutant
# further; signals after a correct return land with the flag down.
# Pending safe signals coalesce, so the premise is at least 1, not 14.
my ($signals,$in_wait)=(0,0); $SIG{USR1} = sub { $signals++ if $in_wait };
my $parent=$$; my $ready="$ARGV[0].ready";
my $s = Developer::Dashboard::GoRoutine::spawn(
  [ $^X, '-e', "my \$d=time()+20; select undef,undef,undef,0.02 while !-e \$ARGV[0] && time()<\$d; for (1..14) { select undef,undef,undef,0.4; kill 'USR1', $parent }", $ready ], {} );
my $t0=now(); my $ran=0;
go sub { $ran=1 }, { after=>6 };
$in_wait=1; open my $rf,'>',$ready or die $!; close $rf;
Developer::Dashboard::GoRoutine::pump(undef);
$in_wait=0;
out( ran=>$ran, elapsed=>now()-$t0, signals=>$signals );
Developer::Dashboard::GoRoutine::wait_process($s);
PERL
    ok( $r->{ran}, 'timer fires after handled signals' );
    cmp_ok( $r->{signals} // 0, '>=', 1,
        'premise: handled signal delivered while the wait flag stood' );
    cmp_ok( $r->{elapsed} // 0, '>=', 5.8,
        'timer not early: timers unchanged below too' );
    cmp_ok( $r->{elapsed} // 99, '<', 7.5,
        'EINTR recomputes remaining, signal train does not extend the wait' );
}

# 9 two pids staggered
$r = run_case( twopids => <<'PERL', 20 );
my $a=child(1,3); my $b=child(3,4); my $t0=now();
my %at; my %ex; my %lat;
go sub { $at{a}=now()-$t0; $lat{a}=lat($a); $ex{a}=Developer::Dashboard::GoRoutine::process_exited($a)?1:0 }, { pid=>$a };
go sub { $at{b}=now()-$t0; $lat{b}=lat($b); $ex{b}=Developer::Dashboard::GoRoutine::process_exited($b)?1:0 }, { pid=>$b };
wait_all();
out( a=>$at{a}//-1, b=>$at{b}//-1, lata=>$lat{a}//99, latb=>$lat{b}//99,
     exa=>$ex{a}//0, exb=>$ex{b}//0 );
Developer::Dashboard::GoRoutine::wait_process($a);
Developer::Dashboard::GoRoutine::wait_process($b);
PERL
cmp_ok( $r->{lata} // 99, '<', 1, 'first pid callback within 1s of its own exit instant' );
cmp_ok( $r->{b} // 0, '>=', 2.5, 'second pid not early' );
cmp_ok( $r->{latb} // 99, '<', 1, 'second pid callback within 1s of its own exit instant' );
ok( $r->{exa} && $r->{exb}, 'both children truly exited inside their callbacks' );

# 10 docs: the GoRoutine POD names the ruled bound where pid is
# described. Wiki is Tim's paper and is not judged here.
{
    my $pm = File::Spec->catfile( $Bin, '..', 'lib', 'Developer',
        'Dashboard', 'GoRoutine.pm' );
    open my $in, '<', $pm or die $!;
    my $src = do { local $/; <$in> };
    my ($pod) = $src =~ /(^=head1 NAME.*)/ms;
    ok( $pod, 'premise: GoRoutine POD found' );
    like( $pod // '', qr/pid.{0,600}?(?:25\s*ms|50\s*ms)/s,
        'POD names the pid wait bound' );
}

# 11 error road: poll EINVAL (100 IO entries past a 64 fd limit)
# returns at once; the slice loop must stand, not busy-spin.
# Proven red at 1c8e223f: CPU 0.960s in a 3s wait, 0.000 fixed.
SKIP: {
    skip 'poll EINVAL staging is POSIX only', 5 if $^O eq 'MSWin32';
    delete $ENV{DD636_LIMITED};
    $r = run_case( errorroad => <<'PERL', 15 );
if (!$ENV{DD636_LIMITED}) {
  $ENV{DD636_LIMITED}=1;
  exec '/bin/sh','-c','ulimit -n 64 || exit 126; exec "$@"','sh',$^X,
    (map { "-I$_" } @INC), $0, @ARGV;
}
my $srv = IO::Socket::INET->new(Listen=>1,LocalAddr=>'127.0.0.1',LocalPort=>0,Proto=>'tcp',ReuseAddr=>1) or die $!;
my $einval = poll_einval($srv);
if (!$einval) { out( einval=>0 ); exit 0 }
print "einval=1\n"; STDOUT->flush;
my @io = map { go sub { }, { readable=>$srv } } 1..100;
my $ran=0; go sub { $ran=1 }, { after=>3 };
my $t0=now(); my @c0=times();
Developer::Dashboard::GoRoutine::pump(undef);
my @c1=times();
out( einval=>$einval, ran=>$ran, elapsed=>now()-$t0, ios=>scalar(@io),
     cpu=>($c1[0]+$c1[1])-($c0[0]+$c0[1]) );
$_->kill for @io;
PERL
    skip 'this platform poll does not EINVAL on 100 entries past 64', 4
        unless $r->{einval};
    is( $r->{ios}, 100, 'premise: 100 IO entries past the 64 fd limit' );
    ok( $r->{ran}, 'timer fires on the error road' );
    cmp_ok( $r->{elapsed} // 99, '<', 4.5, 'error road not slept through' );
    cmp_ok( $r->{cpu} // 99, '<', 0.5, 'error road does not busy-spin' );
}

# 12 helper status is load-bearing: metrics printed, then a nonzero
# exit, must be seen as failure and not as a clean cell.
$r = run_case( badhelper => <<'PERL', 12, { allow_nonzero => 1 } );
out( ran=>1 );
exit 3;
PERL
ok( $r->{ran}, 'premise: bad helper printed its metrics' );
is( $r->{exit}, 3, 'helper nonzero exit captured, metrics do not hide it' );

# 13 CodeRabbit PR640 Major: a persistent non-EINTR poll error with
# no timer and no pid standing can never become due, so the wait must
# return control to Perl after collecting timers and pids, as the
# parent did, not retry the unchanged request every 25ms to wait_end
# (the hour fallback under pump(undef), the caller bound under
# pump(30)). Contract for Daniel, narrower than a blind break: with
# a timer or pid standing the sliced loop stands, because they can
# still become due - cell 11 pins the timer firing on this road, and
# breaking there would return 0 from pump(undef) with the timer
# unfired. The Windows failed-select road has the same shape and
# wants the same flag; it is not pinned here, no honest staging.
SKIP: {
    skip 'poll EINVAL staging is POSIX only', 6 if $^O eq 'MSWin32';
    delete $ENV{DD636_LIMITED};
    $r = run_case( errorreturn => <<'PERL', 8 );
if (!$ENV{DD636_LIMITED}) {
  $ENV{DD636_LIMITED}=1;
  exec '/bin/sh','-c','ulimit -n 64 || exit 126; exec "$@"','sh',$^X,
    (map { "-I$_" } @INC), $0, @ARGV;
}
my $srv = IO::Socket::INET->new(Listen=>1,LocalAddr=>'127.0.0.1',LocalPort=>0,Proto=>'tcp',ReuseAddr=>1) or die $!;
my $einval = poll_einval($srv);
if (!$einval) { out( einval=>0 ); exit 0 }
print "einval=1\n"; STDOUT->flush;
my @io = map { go sub { }, { readable=>$srv } } 1..100;
my $t0=now(); my @c0=times();
my $prog  = Developer::Dashboard::GoRoutine::pump(undef);
my $first = now()-$t0;
my $prog2 = Developer::Dashboard::GoRoutine::pump(30);
my @c1=times();
out( einval=>$einval, prog=>$prog, prog2=>$prog2, first=>$first,
     elapsed=>now()-$t0, ios=>scalar(@io),
     cpu=>($c1[0]+$c1[1])-($c0[0]+$c0[1]) );
$_->kill for @io;
PERL
    skip 'this platform poll does not EINVAL on 100 entries past 64', 5
        unless $r->{einval};
    ok( !$r->{capped},
        'persistent poll error, no timer or pid: control returns, not the hour' );
    is( $r->{prog}, 0, 'pump(undef) on a dead poll returns no progress' );
    is( $r->{prog2}, 0, 'pump(30) on a dead poll returns no progress' );
    cmp_ok( $r->{elapsed} // 99, '<', 2,
        'both dead-poll waits return inside 2s, not their deadlines' );
    cmp_ok( $r->{cpu} // 99, '<', 0.5, 'dead-poll return does not busy-spin' );
}

done_testing();

__END__

=head1 NAME

t/1192-issue636-pid-wait.t - pid trigger bounds the event wait

=head1 SYNOPSIS

prove -Ilib -Iblib/lib -Iblib/arch t/1192-issue636-pid-wait.t

=head1 DESCRIPTION

Lone pid, pump(undef), far timer, combined, idle socket, END drain,
caller bounds, spin CPU, EINTR and two pids, each an isolated helper
under a parent cap so the hour-long defect reds instead of hanging.

=head1 PURPOSE

Pin the ruled 25ms C slices, exit seen within 50ms, EINTR recompute
and no spin, asserted load-honestly at exit plus 1s.

=head1 WHY IT EXISTS

A lone pid wait_all slept up to an hour; a far timer was worse.

=head1 WHEN TO USE

When changing the GoRoutine event wait or pid triggers.

=head1 HOW TO USE

Run with prove as above. Windows staging is unproven until its leg
runs; a skip or hang there judges nothing.

=head1 WHAT USES IT

The issue 636 TDD cycle.

=head1 EXAMPLES

A 1s child under wait_all fires within 2s, not after an hour.

=head1 EXPECTED STATE

Red at master on every defect arm; bounded, zero and timeout
controls green.

=cut

