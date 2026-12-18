#!/usr/bin/env perl
use strict;
use warnings;
# Issue 636: a pid trigger must fire promptly however it is waited on.
# Ruling (Ryan, 18 Dec 2026): the C wait slices at 25ms while pids
# stand, so a pid exit is seen within 50ms; EINTR recomputes the
# remaining time, never retries the full wait; no spin, judged by
# waiter CPU. Latency cells assert the 3s AC under load, not 50ms,
# because a loaded rig cannot judge 50ms honestly; the bound itself
# is the C slice and the docs name it.
# Every cell is an isolated helper process under a parent cap: the
# defect is an hour-long C wait and alarm cannot break it (EINTR
# retries), so the parent kills a helper that overruns and the cell
# reds instead of hanging the suite.
use Config ();
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use POSIX qw(WNOHANG);
use Test::More;
use Time::HiRes ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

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
cmp_ok( $r->{at} // 99, '<', 4, 'lone pid inside 3s of a 1s exit' );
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
cmp_ok( $r->{at} // 99, '<', 4, 'far timer cell prompt' );

$r = run_case( combined => <<'PERL' );
my $p=child(1); my $t0=now(); my ($ran,$at)=(0,0);
go sub { $ran=1; $at=now()-$t0 }, { pid=>$p, after=>30 };
Developer::Dashboard::GoRoutine::pump(undef);
out( ran=>$ran, at=>$at );
Developer::Dashboard::GoRoutine::wait_process($p);
PERL
ok( !$r->{capped} && $r->{ran}, 'combined after+pid fires on pid' );
cmp_ok( $r->{at} // 99, '<', 4, 'combined prompt' );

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
cmp_ok( $r->{at} // 99, '<', 4, 'idle socket prompt' );

# 5 END drain
my $marker = File::Spec->catfile( $dir, 'end.marker' );
$r = run_case( enddrain => <<"PERL", 15 );
my \$p=child(1);
go sub { open my \$m,'>','$marker'; print \$m "ran\\n"; close \$m }, { pid=>\$p };
out( registered=>1 );
PERL
ok( !$r->{capped}, 'END drain does not sleep its 30s' );
cmp_ok( $r->{wall}, '<', 6, 'END drain wall under 6s' );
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
cmp_ok( $r->{cpu} // 99, '<', 0.5, 'no spin: waiter CPU under 0.5s in 4s' );

# 8 EINTR: handled signal mid far-timer wait must not extend it
SKIP: {
    skip 'EINTR is POSIX only', 2 if $^O eq 'MSWin32';
    $r = run_case( eintr => <<'PERL', 15 );
$SIG{USR1} = sub { };
my $parent=$$;
my $s = Developer::Dashboard::GoRoutine::spawn(
  [ $^X, '-e', "select undef,undef,undef,2.5; kill 'USR1', $parent; select undef,undef,undef,0.2; kill 'USR1', $parent;" ], {} );
my $t0=now(); my $ran=0;
go sub { $ran=1 }, { after=>3 };
Developer::Dashboard::GoRoutine::pump(undef);
out( ran=>$ran, elapsed=>now()-$t0 );
Developer::Dashboard::GoRoutine::wait_process($s);
PERL
    ok( $r->{ran}, 'timer fires after handled signals' );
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
cmp_ok( $r->{a} // 99, '<', 4, 'first pid prompt' );
cmp_ok( $r->{b} // 0, '>=', 2.5, 'second pid not early' );
cmp_ok( $r->{b} // 99, '<', 6, 'second pid prompt' );

done_testing();
