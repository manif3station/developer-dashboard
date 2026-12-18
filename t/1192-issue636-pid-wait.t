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
use POSIX qw(WNOHANG);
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
sub child { my ($s,$code)=@_; $code//=5;
  return $GR->can('spawn')->([ $^X, '-e', "select undef,undef,undef,$s; exit $code;" ], {}); }
sub out { my %h=@_; print "$_=$h{$_}\n" for sort keys %h; }
PERL

sub run_case {
    my ( $name, $code, $cap ) = @_;
    $cap //= 12;
    my $script = File::Spec->catfile( $dir, "$name.pl" );
    my $result = File::Spec->catfile( $dir, "$name.out" );
    open my $fh, '>', $script or die $!;
    print {$fh} $prelude, $code;
    close $fh;
    my $pid;
    if ( $^O eq 'MSWin32' ) {
        $pid = system( 1, $^X, @inc, $script, $result );
    }
    else {
        $pid = fork // die "fork: $!";
        if ( !$pid ) {
            open STDOUT, '>', $result or exit 127;
            open STDERR, '>&', \*STDOUT or exit 127;
            exec $^X, @inc, $script, $result or exit 127;
        }
    }
    # Windows helper writes its own result via END-free redirect below
    my $t0 = Time::HiRes::time();
    my $done = 0;
    while ( Time::HiRes::time() - $t0 < $cap ) {
        if ( waitpid( $pid, WNOHANG ) == $pid ) { $done = 1; last }
        Time::HiRes::sleep(0.05);
    }
    if ( !$done ) { kill 'KILL', $pid; waitpid( $pid, 0 ) }
    my %h = ( capped => $done ? 0 : 1, wall => Time::HiRes::time() - $t0 );
    if ( open my $in, '<', $result ) {
        while (<$in>) { $h{$1} = $2 if /^(\w+)=(.*)$/ }
    }
    diag("$name: " . join( ' ', map { "$_=$h{$_}" } sort keys %h ));
    return \%h;
}
# Helpers print to stdout; on Windows the script reopens it.
$prelude =~ s/sub out/if (\$^O eq 'MSWin32' && \$ARGV[0]) { open STDOUT, '>', \$ARGV[0] or die \$!; open STDERR, '>&', \\*STDOUT; }\nsub out/;

# 1 lone pid wait_all
my $r = run_case( lone => <<'PERL' );
my $p = child(1); my $t0=now(); my $ran=0; my $at=0;
my $alive = kill 0, $p; print "alive=$alive\n"; STDOUT->flush;
my $r = go sub { $ran=1; $at=now()-$t0 }, { pid => $p };
wait_all();
out( ran=>$ran, at=>$at, status=>$r->status,
     code=>Developer::Dashboard::GoRoutine::wait_process($p) );
PERL
ok( $r->{alive}, 'premise: child alive at registration' );
ok( !$r->{capped} && $r->{ran}, 'lone pid wait_all fires' );
cmp_ok( $r->{at} // 99, '<', 2, 'lone pid within 1s of a 1s exit' );
is( $r->{status}, 'done', 'lone pid done' );
is( $r->{code}, 5, 'status still collectable, exact code' );

# 2 pump(undef) progress, not early 0
$r = run_case( pumpundef => <<'PERL' );
my $p=child(1); my $t0=now(); my $ran=0;
go sub { $ran=1 }, { pid=>$p };
my $prog = Developer::Dashboard::GoRoutine::pump(undef);
out( ran=>$ran, prog=>$prog, elapsed=>now()-$t0 );
Developer::Dashboard::GoRoutine::wait_process($p);
PERL
ok( !$r->{capped} && $r->{ran}, 'pump(undef) lone pid fires' );
cmp_ok( $r->{prog} // 0, '>=', 1, 'pump(undef) returns progress, not early 0' );
cmp_ok( $r->{elapsed} // 99, '<', 2, 'pump(undef) within 1s of exit' );

# 3 pid plus far timer, separate and combined
$r = run_case( fartimer => <<'PERL' );
my $p=child(1); my $t0=now(); my ($ran,$timer,$at)=(0,0,0);
go sub { $ran=1; $at=now()-$t0 }, { pid=>$p };
my $t = go sub { $timer=1 }, { after=>30 };
Developer::Dashboard::GoRoutine::pump(undef);
out( ran=>$ran, timer=>$timer, at=>$at ); $t->kill;
Developer::Dashboard::GoRoutine::wait_process($p);
PERL
ok( !$r->{capped} && $r->{ran} && !$r->{timer}, 'pid beats far timer, timer not early' );
cmp_ok( $r->{at} // 99, '<', 2, 'far timer cell prompt' );

$r = run_case( combined => <<'PERL' );
my $p=child(1); my $t0=now(); my ($ran,$at)=(0,0);
go sub { $ran=1; $at=now()-$t0 }, { pid=>$p, after=>30 };
Developer::Dashboard::GoRoutine::pump(undef);
out( ran=>$ran, at=>$at );
Developer::Dashboard::GoRoutine::wait_process($p);
PERL
ok( !$r->{capped} && $r->{ran}, 'combined after+pid fires on pid' );
cmp_ok( $r->{at} // 99, '<', 2, 'combined prompt' );

# 4 idle socket
$r = run_case( idlesock => <<'PERL' );
my $srv = IO::Socket::INET->new(Listen=>1,LocalAddr=>'127.0.0.1',LocalPort=>0,Proto=>'tcp',ReuseAddr=>1) or die $!;
my $p=child(1); my $t0=now(); my ($ran,$at)=(0,0);
go sub { $ran=1; $at=now()-$t0 }, { pid=>$p };
my $io = go sub { }, { readable=>$srv };
Developer::Dashboard::GoRoutine::pump(undef);
out( ran=>$ran, at=>$at ); $io->kill;
Developer::Dashboard::GoRoutine::wait_process($p);
PERL
ok( !$r->{capped} && $r->{ran}, 'pid plus idle socket fires' );
cmp_ok( $r->{at} // 99, '<', 2, 'idle socket prompt' );

# 5 END drain
my $marker = File::Spec->catfile( $dir, 'end.marker' );
$ENV{DD636_MARKER} = $marker;
$r = run_case( enddrain => <<'PERL', 15 );
my $p=child(1);
go sub { open my $m,'>',$ENV{DD636_MARKER}; print $m qq{ran\n}; close $m }, { pid=>$p };
out( registered=>1 );
PERL
ok( !$r->{capped}, 'END drain does not sleep its 30s' );
# Ticket AC is within 5s of the drain; wall here includes helper
# perl startup and module load, so 6s wall is named, not a silent
# weakening of the drain bound itself.
cmp_ok( $r->{wall}, '<', 6, 'END drain wall under 6s including startup' );
ok( -e $marker, 'END drain ran the callback' );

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
my $p=child(4); my $t0=now(); my ($ran,$at)=(0,0);
go sub { $ran=1; $at=now()-$t0 }, { pid=>$p };
my @c0=times(); wait_all(); my @c1=times();
out( ran=>$ran, at=>$at, cpu=>($c1[0]+$c1[1])-($c0[0]+$c0[1]) );
Developer::Dashboard::GoRoutine::wait_process($p);
PERL
ok( !$r->{capped} && $r->{ran}, 'long child fires' );
cmp_ok( $r->{at} // 0, '>=', 3.5, 'no callback before exit' );
cmp_ok( $r->{at} // 99, '<', 5, 'long child within 1s of a 4s exit' );
cmp_ok( $r->{cpu} // 99, '<', 0.5, 'no spin: waiter CPU under 0.5s in 4s' );

# 8 EINTR: handled signal mid far-timer wait must not extend it
SKIP: {
    skip 'EINTR is POSIX only', 4 if $^O eq 'MSWin32';
    $r = run_case( eintr => <<'PERL', 15 );
my $signals=0; $SIG{USR1} = sub { $signals++ };
my $parent=$$;
my $s = Developer::Dashboard::GoRoutine::spawn(
  [ $^X, '-e', "select undef,undef,undef,2.5; kill 'USR1', $parent; select undef,undef,undef,0.2; kill 'USR1', $parent;" ], {} );
my $t0=now(); my $ran=0;
go sub { $ran=1 }, { after=>3 };
Developer::Dashboard::GoRoutine::pump(undef);
out( ran=>$ran, elapsed=>now()-$t0, signals=>$signals );
Developer::Dashboard::GoRoutine::wait_process($s);
PERL
    ok( $r->{ran}, 'timer fires after handled signals' );
    cmp_ok( $r->{signals} // 0, '>=', 1,
        'premise: handled signal truly delivered mid-wait' );
    cmp_ok( $r->{elapsed} // 0, '>=', 2.8,
        'timer not early: timers unchanged below too' );
    cmp_ok( $r->{elapsed} // 99, '<', 4.5,
        'EINTR recomputes remaining, wait not extended' );
}

# 9 two pids staggered
$r = run_case( twopids => <<'PERL', 20 );
my $a=child(1,3); my $b=child(3,4); my $t0=now();
my %at;
go sub { $at{a}=now()-$t0 }, { pid=>$a };
go sub { $at{b}=now()-$t0 }, { pid=>$b };
wait_all();
out( a=>$at{a}//-1, b=>$at{b}//-1 );
Developer::Dashboard::GoRoutine::wait_process($a);
Developer::Dashboard::GoRoutine::wait_process($b);
PERL
cmp_ok( $r->{a} // 99, '<', 2, 'first pid prompt' );
cmp_ok( $r->{b} // 0, '>=', 2.5, 'second pid not early' );
cmp_ok( $r->{b} // 99, '<', 4, 'second pid within 1s of a 3s exit' );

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
    skip 'poll EINVAL staging is POSIX only', 4 if $^O eq 'MSWin32';
    $r = run_case( errorroad => <<'PERL', 15 );
if (!$ENV{DD636_LIMITED}) {
  $ENV{DD636_LIMITED}=1;
  exec '/bin/sh','-c','ulimit -n 64; exec "$@"','sh',$^X,
    (map { "-I$_" } @INC), $0, @ARGV;
}
my $srv = IO::Socket::INET->new(Listen=>1,LocalAddr=>'127.0.0.1',LocalPort=>0,Proto=>'tcp',ReuseAddr=>1) or die $!;
my @io = map { go sub { }, { readable=>$srv } } 1..100;
my $ran=0; go sub { $ran=1 }, { after=>3 };
my $t0=now(); my @c0=times();
Developer::Dashboard::GoRoutine::pump(undef);
my @c1=times();
out( ran=>$ran, elapsed=>now()-$t0, ios=>scalar(@io),
     cpu=>($c1[0]+$c1[1])-($c0[0]+$c0[1]) );
$_->kill for @io;
PERL
    is( $r->{ios}, 100, 'premise: 100 IO entries past the 64 fd limit' );
    ok( $r->{ran}, 'timer fires on the error road' );
    cmp_ok( $r->{elapsed} // 99, '<', 4.5, 'error road not slept through' );
    cmp_ok( $r->{cpu} // 99, '<', 0.5, 'error road does not busy-spin' );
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

