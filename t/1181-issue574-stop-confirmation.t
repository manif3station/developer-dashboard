#!/usr/bin/env perl

use strict;
use warnings;

# Issue 574, opendir failure (Ruth 97c5e8c3): suite
# precedent t/450. The CORE::GLOBAL override must exist
# before the modules under test are compiled, so their own
# opendir calls resolve through it. Failure is injected
# only for an exact path registered in %I574_FAIL_OPENDIR,
# every other call passes through untouched, and hits are
# counted: a leg where the injection cannot take effect
# counts zero hits and reds loudly, never a quiet skip.
our ( %I574_FAIL_OPENDIR, %I574_OPENDIR_HITS );

BEGIN {
    *CORE::GLOBAL::opendir = sub (*$) {
        if ( defined $_[1] && $I574_FAIL_OPENDIR{ $_[1] } ) {
            $I574_OPENDIR_HITS{ $_[1] }++;
            $! = 13;
            return 0;
        }
        return CORE::opendir( $_[0], $_[1] );
    };
}

use Test::More;
use Capture::Tiny qw(capture);
use File::Spec;
use File::Temp qw(tempdir);

use lib 'lib';

use Developer::Dashboard::CLI::RuntimeControl ();
use Developer::Dashboard::RuntimeManager ();

# Issue 574: d2 stop reported rc=0 on the 550 Mac rig while
# the menu foreground and helper stood orphaned. Since 479
# stop_web itself tells the truth (a pid stopped, 0 left
# standing, undef not running) and stop_target carries
# 'left standing' in the result - but the CLI lifecycle
# command returns 0 unconditionally, so a survivor still
# reads as success to every caller, script and user. These
# cells judge the exit code at the RuntimeControl seam with
# a stand-in runtime, exactly as t/26 stages it. CLI truth
# only: family completeness is 619, menu isolation 551.

{
    package Test::I574::Runtime;

    sub new {
        my ( $class, %args ) = @_;
        return bless { result => $args{result} }, $class;
    }
    sub stop_progress_tasks    { return [] }
    sub restart_progress_tasks { return [] }
    sub stop_target            { return $_[0]->{result} }
    sub restart_target         { return $_[0]->{result} }
}

{
    package Test::I574::Config;
    sub new          { return bless {}, $_[0] }
    sub web_settings { return { host => '127.0.0.1', port => 7890, workers => 1, ssl => 0 } }
    sub collectors   { return [] }
}

{
    package Test::I574::Collectors;
    sub new { return bless { recorded => [] }, $_[0] }
    sub record_stopped { push @{ $_[0]->{recorded} }, $_[1]; return 1 }
}

sub run_lifecycle {
    my ( $command, $result, @argv ) = @_;
    my $rc;
    my ( $out, $err ) = capture {
        $rc = Developer::Dashboard::CLI::RuntimeControl::run_runtime_command(
            command    => $command,
            args       => \@argv,
            runtime    => Test::I574::Runtime->new( result => $result ),
            config     => Test::I574::Config->new,
            collectors => Test::I574::Collectors->new,
        );
    };
    return ( $rc, $out, $err );
}

# Ruth attack: isnt($rc,0) greens undef and 256, and the
# caller exit()s this value - exit undef and exit 256 are
# both rc=0. Failure is a defined integer 1..255 only.
sub rc_failure {
    my ($rc) = @_;
    return defined $rc && $rc =~ /\A[0-9]+\z/ && $rc >= 1 && $rc <= 255;
}

sub web_result {
    my ($status) = @_;
    return {
        action     => 'stop',
        scope      => 'all',
        target     => 'dashboard',
        web_pid    => $status eq 'stopped' ? 37629 : ( $status eq 'left standing' ? 0 : undef ),
        web        => {
            pid     => $status eq 'stopped' ? 37629 : undef,
            status  => $status,
            details => 'dashboard web service',
        },
        collectors => [],
    };
}

{
    my ( $rc, $out ) = run_lifecycle( 'stop', web_result('left standing') );
    ok( rc_failure($rc), 'stop with a generation left standing is a non-zero exit, never rc=0 success' );
    like( $out, qr/left standing/, 'control: the survivor verdict is printed, not hidden' );
}
{
    my ( $rc, $out ) = run_lifecycle( 'stop', web_result('left standing'), '-o', 'json' );
    ok( rc_failure($rc), 'the JSON stop carries the same non-zero exit' );
    like( $out, qr/left standing/, 'control: JSON still carries the verdict' );
}
{
    my ($rc) = run_lifecycle( 'stop', web_result('stopped') );
    is( $rc, 0, 'control: a confirmed stop is rc=0' );
}
{
    my ($rc) = run_lifecycle( 'stop', web_result('not running') );
    is( $rc, 0, 'control: nothing running is rc=0, not a failure' );
}
{
    my $result = web_result('left standing');
    $result->{action}     = 'restart';
    $result->{web_status} = 'left standing';
    my ($rc) = run_lifecycle( 'restart', $result );
    ok( rc_failure($rc), 'a restart that left the old generation standing is non-zero too' );
}

# Every scope and every entity in the result, not the web
# of the all scope only: a fix reading one field greens the
# cells above while d2 stop web, a collector left standing
# or a failed entity still exits 0.
{
    my $r = web_result('left standing'); $r->{scope}='web';
    my ($rc,$out)=run_lifecycle('stop',$r,'web');
    ok( rc_failure($rc),'stop web left standing is non-zero');
    like($out,qr/left standing/,'control: web scope prints the verdict');
}
{
    my $r = web_result('stopped');
    $r->{collectors}=[{name=>'c1',status=>'left standing',details=>'unproven'}];
    my ($rc)=run_lifecycle('stop',$r);
    ok( rc_failure($rc),'web stopped but a collector left standing is non-zero, never success whole');
}
{
    my $r={action=>'stop',scope=>'collector',target=>'all',
      collectors=>[{name=>'c1',status=>'failed',details=>'x'}]};
    my ($rc)=run_lifecycle('stop',$r,'collector');
    ok( rc_failure($rc),'a failed collector stop is non-zero');
}
{
    my $r={action=>'stop',scope=>'collector',target=>'all',
      collectors=>[{name=>'c1',status=>'not running',details=>'x'}]};
    my ($rc)=run_lifecycle('stop',$r,'collector');
    is($rc,0,'control: collector not running stays rc=0');
}
{
    my $r=web_result('stopped'); $r->{action}='restart';
    $r->{web}{status}='restarted';
    $r->{collectors}=[{name=>'c1',status=>'restarted'}];
    my ($rc)=run_lifecycle('restart',$r);
    is($rc,0,'control: a clean restart is rc=0');
}
{
    my $r=web_result('left standing'); $r->{action}='restart'; $r->{scope}='web';
    my ($rc)=run_lifecycle('restart',$r,'web','-o','json');
    ok( rc_failure($rc),'restart web JSON left standing is non-zero');
}


# The result itself must carry the survivor (Ryan ruling,
# 20 Dec 2026: in 574, not a follow-up). stop_collectors
# warns an unproven pidfile holder is left standing, then
# pushes status 'stopped'; the all scope goes further and
# maps bare names to 'stopped'; and proof lost between the
# judgement and _ensure_collector_pid_stopped warns left
# standing, returns 1 and is written stopped too. An rc fix
# reading that result sees no survivor. Real
# stop_collectors/stop_target/stop_all here; only discovery,
# supervision, the process table and the runner are staged.
{
    package Test::I574::Runner;
    sub new { return bless {}, $_[0] }
    sub stop_loop { return undef }    # the runner refused it
}
{
    package Test::I574::Manager;
    our @ISA = ('Developer::Dashboard::RuntimeManager');
    sub make {
        my ( $class, %a ) = @_;
        return bless {
            runner     => Test::I574::Runner->new,
            collectors => Test::I574::Collectors->new,
            targets    => $a{targets},
            running    => $a{running} || {},
            proven     => $a{proven}  || [],
            starts     => [], calls=>[], web_starts=>0,
            configured => $a{configured} || ['c1'],
            ( exists $a{web_pid} ? ( web_pid=>$a{web_pid} ) : () ),
        }, $class;
    }
    sub _collector_stop_targets { return map { +{%$_} } @{ $_[0]->{targets} } }
    sub _stop_collector_supervisor            { return 1 }
    sub _remove_collector_supervisor_targets  { return 1 }
    sub _runtime_marker_judgement             { return undef }
    sub _same_pid_namespace                   { return 1 }
    sub _pid_is_running { return $_[0]->{running}{ $_[1] } ? 1 : 0 }
    sub _collector_pid_proven {
        my $self = shift;
        return @{ $self->{proven} } ? shift @{ $self->{proven} } : 0;
    }
    sub stop_web { return exists $_[0]->{web_pid} ? $_[0]->{web_pid} : 37629 }
    sub _restart_web_with_retry { $_[0]->{web_starts}++; return 37630 }
    sub _identity_snapshot    { return {} }
    sub _reap_child_process   { return 1 }
    sub _gated_signal { my ($s,$sig,$proof,$pid)=@_; $s->{running}{$pid}=0; return 1 }
    sub start_named_collector {
        my ($s,%a)=@_; push @{ $s->{starts} }, $a{name};
        return { name=>$a{name}, pid=>555001 };
    }
    # Records names/args whole: a filtered start must not
    # false-red. Real start_collectors: non-empty names is
    # the filter, no/empty names starts every configured
    # non-manual collector. Exclude-style keys honoured too.
    sub start_collectors {
        my ($s,%a)=@_; push @{ $s->{calls} }, \%a;
        my @ex = map { @{ $a{$_}||[] } } grep { /exclud|skip|without/ } keys %a;
        my %ex=map{$_=>1}@ex;
        my @n = $a{names} && @{ $a{names} } ? @{ $a{names} }
              : grep { !$ex{$_} } @{ $s->{configured} };
        return map { +{ name=>$_, pid=>555002 } } @n;
    }
    sub stop_progress_tasks   { return [] }
    sub restart_progress_tasks { return [] }
}
sub unproven_manager {
    my (%a) = @_;
    return Test::I574::Manager->make(
        targets => [ { name => 'c1', pid => 424242 } ],
        running => { 424242 => 1 },
        %a,
    );
}
sub run_with {
    my ( $manager, $command, @argv ) = @_;
    my $rc;
    my ( $out, $err ) = capture {
        $rc = Developer::Dashboard::CLI::RuntimeControl::run_runtime_command(
            command => $command, args => \@argv, runtime => $manager,
            config => Test::I574::Config->new,
            collectors => Test::I574::Collectors->new );
    };
    return ( $rc, $out, $err );
}
{
    my ( $result, $err );
    my ( undef, $e ) = capture { $result = unproven_manager()->stop_target( scope => 'collector' ) };
    $err = $e;
    like( $err, qr/unproven.*left standing/s,
        'premise: the unproven holder really is warned left standing' );
    is( $result->{collectors}[0]{status}, 'left standing',
        'the result carries left standing, never a false stopped' );
}
{
    my ( $rc, $out, $err ) = run_with( unproven_manager(), 'stop', 'collector' );
    ok( rc_failure($rc), 'collector stop with an unproven survivor is non-zero' );
    like( $out, qr/left standing/, 'the table names the survivor' );
    unlike( $out, qr/c1\s+stopped/, 'the table never writes it stopped' );
}
{
    my ( $rc, $out ) = run_with( unproven_manager(), 'stop', 'collector', '-o', 'json' );
    ok( rc_failure($rc), 'JSON parity: the same survivor is non-zero' );
    like( $out, qr/"status"\s*:\s*"left standing"/, 'JSON parity: status is left standing' );
}
{
    my $result;
    capture { $result = unproven_manager()->stop_target( scope => 'all' ) };
    is( $result->{web}{status}, 'stopped', 'control: all scope web really stopped' );
    is( $result->{collectors}[0]{status}, 'left standing',
        'all scope carries the collector verdict, not bare names mapped to stopped' );
    my ($rc) = run_with( unproven_manager(), 'stop' );
    ok( rc_failure($rc), 'all-scope stop over that survivor is non-zero' );
}
{
    # Proof standing at the judgement, gone at the send:
    # _ensure warns left standing and returns 1.
    my $result;
    my ( undef, $err ) = capture {
        $result = unproven_manager( proven => [1] )->stop_target( scope => 'collector' ) };
    like( $err, qr/unproven.*left standing/s,
        'premise: proof lost before the send is warned left standing' );
    is( $result->{collectors}[0]{status}, 'left standing',
        'that survivor is left standing in the result too, never stopped' );
}
{
    my $dead = Test::I574::Manager->make(
        targets => [ { name => 'c1', pid => 424242 } ], running => {} );
    my $result = $dead->stop_target( scope => 'collector' );
    is( $result->{collectors}[0]{status}, 'stopped',
        'control: a holder already gone is stopped' );
    my ($rc) = run_with(
        Test::I574::Manager->make(
            targets => [ { name => 'c1', pid => 424242 } ], running => {} ),
        'stop', 'collector' );
    is( $rc, 0, 'control: that clean collector stop stays rc=0' );
}

{
    # Progress truth: the board must not tick done over a
    # survivor. 'failed' is the board's own vocabulary ([X]).
    my @events;
    capture { unproven_manager()->stop_target( scope=>'collector',
        progress=>sub { push @events, { %{ $_[0] } } } ) };
    my @mine = grep { $_->{task_id} eq 'stop_collector:c1' } @events;
    ok( @mine >= 2, 'premise: progress events for the collector were emitted' );
    is( $mine[-1]{status}, 'failed',
        'final progress over a left-standing collector is failed, never done' );
    my @clean;
    Test::I574::Manager->make( targets=>[{name=>'c1',pid=>424242}], running=>{} )
      ->stop_target( scope=>'collector', progress=>sub { push @clean, { %{ $_[0] } } } );
    my @c = grep { $_->{task_id} eq 'stop_collector:c1' } @clean;
    is( $c[-1]{status}, 'done', 'control: a clean stop still finishes done' );
}
{
    # Restart collector over an unproven live survivor (Ryan
    # ruling IN): no start over it, never restarted, truthful
    # left standing, rc a real failure through the CLI.
    my $m = unproven_manager();
    my $result;
    my ( undef, $err ) = capture { $result = $m->restart_target( scope=>'collector' ) };
    like( $err, qr/unproven.*left standing/s, 'premise: restart stop half warned left standing' );
    is_deeply( $m->{starts}, [], 'no collector is started over the survivor' );
    is( $result->{collectors}[0]{status}, 'left standing',
        'restart result is left standing, never restarted' );
    my ($rc,$out) = run_with( unproven_manager(), 'restart', 'collector' );
    ok( rc_failure($rc), 'restart collector over survivor exits defined 1..255' );
    unlike( $out, qr/c1\s+restarted/, 'table never writes it restarted' );
    my ($jrc,$jout) = run_with( unproven_manager(), 'restart', 'collector', '-o','json' );
    ok( rc_failure($jrc), 'JSON restart over survivor same failure rc' );
    like( $jout, qr/"status"\s*:\s*"left standing"/, 'JSON restart status left standing' );
    # Named road starts by name regardless of stopped list.
    my $n = unproven_manager(); my $nr;
    capture { $nr = $n->restart_target( scope=>'collector', name=>'c1' ) };
    is_deeply( $n->{starts}, [], 'named restart starts nothing over the survivor either' );
    is( $nr->{collectors}[0]{status}, 'left standing', 'named restart left standing' );
}
{
    # Proven control: proof stands at judgement and send, the
    # gated TERM ends it, restart really starts once, rc=0.
    my $m = unproven_manager( proven=>[1,1] );
    my ($rc,$out) = run_with( $m, 'restart', 'collector' );
    is( $rc, 0, 'control: proven collector restart is rc=0' );
    is_deeply( $m->{starts}, ['c1'], 'control: proven collector started exactly once' );
    like( $out, qr/restarted/, 'control: proven restart reported restarted' );
}

# --- Seam census (second fault at this gate, root cause,
# not the named cell only). Roads: stop/restart x all/web/
# collector unnamed/named (+empty-stopped restart) x web
# survivor/stopped/down, collector unproven/proof-lost/
# dead/proven/mixed/none x result/table/JSON/rc/progress.
# Matrix of record with Ryan; below is every in-scope road
# the cells above did not already pin. Runner-die and
# proven-refusing TERM/KILL die loudly (t/09, t/100), never
# false success. Menu integration gated after 551.
sub started_over {
    my ($m,$name)=@_;
    return 1 if grep { $_ eq $name } @{ $m->{starts} };
    for my $a (@{ $m->{calls} }) {
        my @ex=map{@{ $a->{$_}||[] }} grep{/exclud|skip|without/} keys %$a;
        next if grep { $_ eq $name } @ex;
        return 1 if !($a->{names} && @{ $a->{names} });
        return 1 if grep { $_ eq $name } @{ $a->{names} };
    }
    return 0;
}
sub status_of { my($r,$n)=@_; my($c)=grep{$_->{name} eq $n} @{ $r->{collectors}||[] }; return $c ? $c->{status} : undef }
sub mixed_manager { my(%a)=@_; Test::I574::Manager->make(
    targets=>[{name=>'c1',pid=>424242},{name=>'c2',pid=>424243}],
    running=>{424242=>1}, configured=>['c1','c2'], %a) }
sub dead_manager { my(%a)=@_; Test::I574::Manager->make(
    targets=>[{name=>'c1',pid=>424242}], running=>{}, %a) }

{   # GATING: all-scope restart, collector survivor. Web
    # outcome not dictated (a collector does not block it).
    my $m=unproven_manager(); my @ev; my $r;
    my (undef,$err)=capture { $r=$m->restart_target(scope=>'all',
        progress=>sub{push @ev,{ %{ $_[0] } }}) };
    like($err,qr/unproven.*left standing/s,'premise: all restart stop half warned left standing');
    is(status_of($r,'c1'),'left standing','all restart result carries c1 left standing, survivor never vanishes or restarted');
    ok(!started_over($m,'c1'),'no start over c1: no unfiltered start_collectors, c1 in no names');
    my @mine=grep{$_->{task_id} eq 'stop_collector:c1'} @ev;
    is(@mine ? $mine[-1]{status} : undef,'failed','all restart progress for c1 failed, never done');
    my ($rc,$out)=run_with(unproven_manager(),'restart');
    ok(rc_failure($rc),'all restart over collector survivor exits 1..255');
    like($out,qr/c1\s+left standing/,'table names c1 left standing');
    my ($jrc,$jout)=run_with(unproven_manager(),'restart','-o','json');
    ok(rc_failure($jrc) && $jout =~ /"status"\s*:\s*"left standing"/,'JSON parity all restart survivor');
}
{   # All restart: web survivor; both survivors; clean.
    my $m=dead_manager(web_pid=>0); my $r;
    capture { $r=$m->restart_target(scope=>'all') };
    is($r->{web}{status},'left standing','all restart web survivor left standing');
    is($m->{web_starts},0,'no web start over the standing generation');
    my ($rc)=run_with(dead_manager(web_pid=>0),'restart');
    ok(rc_failure($rc),'all restart web survivor exits 1..255');
    my $b=unproven_manager(web_pid=>0); my $br;
    capture { $br=$b->restart_target(scope=>'all') };
    ok($br->{web}{status} eq 'left standing' && (status_of($br,'c1')//'') eq 'left standing'
       && !$b->{web_starts} && !started_over($b,'c1'),
       'both survivors: both left standing, nothing started over either');
    my ($brc)=run_with(unproven_manager(web_pid=>0),'restart');
    ok(rc_failure($brc),'both survivors exit 1..255');
    my ($crc,$cout)=run_with(dead_manager(),'restart');
    is($crc,0,'control: clean all restart rc=0');
    like($cout,qr/restarted/,'control: clean all restart reported restarted');
    my ($src)=run_with(dead_manager(),'stop');
    is($src,0,'control: clean all stop rc=0, no over-refusal');
}
{   # Web scope real road: survivor, down-already restart.
    my $m=dead_manager(web_pid=>0);
    my ($rc,$out)=run_with($m,'restart','web');
    ok(rc_failure($rc) && !$m->{web_starts},'restart web survivor: failure rc, no start');
    my $d=dead_manager(web_pid=>undef);
    my ($drc)=run_with($d,'restart','web');
    ok($drc==0 && $d->{web_starts}==1,'control: web down already restarts rc=0, 0 and undef read apart');
    my ($nrc)=run_with(dead_manager(web_pid=>undef),'stop','web');
    is($nrc,0,'control: stop web not running rc=0 real road');
}
{   # Named stop; proof-lost restart; no-target roads.
    my $r; capture { $r=unproven_manager()->stop_target(scope=>'collector',name=>'c1') };
    is(status_of($r,'c1'),'left standing','named collector stop survivor left standing');
    my $m=unproven_manager(proven=>[1]); my $pr;
    capture { $pr=$m->restart_target(scope=>'collector') };
    ok((status_of($pr,'c1')//'') eq 'left standing' && !started_over($m,'c1'),
       'proof lost before send: restart left standing, no start');
    my $none=sub{ Test::I574::Manager->make(targets=>[],running=>{}) };
    my ($rc,$out)=run_with($none->(),'stop','collector');
    ok($rc==0 && $out =~ /not running/,'control: no collector targets not running rc=0');
    my ($rrc,$rout)=run_with($none->(),'restart','collector');
    ok($rrc==0 && $rout =~ /restarted/,'control: empty-stopped restart starts configured rc=0');
}
{   # Mixed survivor+dead: survivor truth every scope;
    # whether the clean one starts is not dictated
    # (blanket abort is fail-safe, filtered start fine).
    my $r; capture { $r=mixed_manager()->stop_target(scope=>'collector') };
    ok((status_of($r,'c1')//'') eq 'left standing' && (status_of($r,'c2')//'') eq 'stopped',
       'mixed stop: c1 left standing beside c2 stopped');
    my ($rc)=run_with(mixed_manager(),'stop','collector');
    ok(rc_failure($rc),'mixed stop exits 1..255');
    for my $scope (['collector'],[]) {
        my $m=mixed_manager(); my $rr;
        capture { $rr=$m->restart_target(scope=>@$scope?'collector':'all') };
        my $label=@$scope?'collector':'all';
        ok((status_of($rr,'c1')//'') eq 'left standing' && !started_over($m,'c1'),
           "mixed $label restart: c1 left standing, no start over c1");
        my ($xrc)=run_with(mixed_manager(),'restart',@$scope);
        ok(rc_failure($xrc),"mixed $label restart exits 1..255");
    }
}


{   # Ruth re-attack: the record_stopped side effect itself.
    # A row can say left standing while stopped_at is written
    # for the survivor, and the menu/ps1 then see a false
    # stopped - 574's core, invisible to every row/rc cell.
    # record_stopped stands in stop_collectors behind
    # structured (collector stop/restart; all scope passes
    # rows, internal calls neither), so those roads plus all
    # scope are judged here. Only the survivor is refused: a
    # fix recording every truly stopped collector passes, and
    # the structured no-pid stop must still record (that
    # stopped_at is what the menu reads for a never-looped
    # collector; a looped stop's stopped_at is stop_loop's).
    my $recorded = sub { $_[0]->{collectors}{recorded} };
    for my $case (
        [ 'unproven collector stop', sub { unproven_manager() },
          sub { $_[0]->stop_target(scope=>'collector') } ],
        [ 'proof-lost collector stop', sub { unproven_manager(proven=>[1]) },
          sub { $_[0]->stop_target(scope=>'collector') } ],
        [ 'named collector stop', sub { unproven_manager() },
          sub { $_[0]->stop_target(scope=>'collector',name=>'c1') } ],
        [ 'collector restart', sub { unproven_manager() },
          sub { $_[0]->restart_target(scope=>'collector') } ],
        [ 'all stop', sub { unproven_manager() },
          sub { $_[0]->stop_target(scope=>'all') } ],
        [ 'all restart', sub { unproven_manager() },
          sub { $_[0]->restart_target(scope=>'all') } ],
    ) {
        my ($label,$make,$drive)=@$case;
        my $m=$make->(); my $r; capture { $r=$drive->($m) };
        ok( (status_of($r,'c1')//'') eq 'left standing'
            && !grep({ $_ eq 'c1' } @{ $recorded->($m) }),
            "$label: survivor left standing and stopped_at never recorded for it" );
    }
    my $m=mixed_manager(); my $r;
    capture { $r=$m->stop_target(scope=>'collector') };
    ok( (status_of($r,'c1')//'') eq 'left standing'
        && (status_of($r,'c2')//'') eq 'stopped'
        && !grep({ $_ eq 'c1' } @{ $recorded->($m) }),
        'mixed stop: no stopped_at for the survivor beside a stopped collector' );
    my $np=Test::I574::Manager->make(targets=>[{name=>'c1'}],running=>{});
    my $nr=$np->stop_target(scope=>'collector');
    ok( (status_of($nr,'c1')//'') eq 'stopped',
        'control premise: structured no-pid collector stop is stopped' );
    is_deeply( $recorded->($np), ['c1'],
        'control: that stop still records stopped_at exactly once, no over-refusal' );
}

# Boundary (Ryan, 19 Dec 2026, confirmed 20 Dec): 619 owns
# family completeness and 551 the menu isolation; the old
# family/descent cells here are retired, never duplicated.
# One live menu integration cell is owed AFTER 551 merges
# (551 was still open at this pinning); it is not staged as
# a skip here, because a skip is not a pass.

# REAL runner seam (Ruth c70, Ryan ruling IN): fakes above
# bypassed stop_loop, whose else road mark_stopped +
# _cleanup_loop_files unconditionally - truthful row behind
# false stopped status and deleted pidfile. Enumeration:
# stop_loop (unproven live), running_loops (stop targets call
# it first, cleans unrecognized live), supervisor stop
# (_collector_supervisor_running cleans unproven live) pinned
# real below. Web cleanup is gated on standing verdicts
# (619/695, t/1207); _shutdown_loop own loop retains on
# workers standing (479); supervisor own shutdown is itself;
# adopt/start cleanup is the start road, named for Ryan, not
# a stop face. Proven loop stop: t/07/t/100.
{
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::CollectorRunner;
    my $home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home;
    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
    delete $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
    my $paths = Developer::Dashboard::PathRegistry->new;
    my $cols  = Developer::Dashboard::Collector->new( paths => $paths );
    my $runner = Developer::Dashboard::CollectorRunner->new(
        collectors => $cols, paths => $paths,
        files => Developer::Dashboard::FileRegistry->new( paths => $paths ) );
    my $sleeper = File::Spec->catfile( $home, 'sleeper.pl' );
    open my $sf, '>', $sleeper or die $!;
    print {$sf} "sleep 120;\n"; close $sf;
    my @kids;
    my $spawn = sub {
        my $fh; my $pid;
        if ( $^O eq 'MSWin32' ) { $pid = system( 1, $^X, $sleeper ) }
        else { $pid = open $fh, '-|', $^X, $sleeper }
        push @kids, [ $pid, $fh ]; return $pid;
    };
    my $stage = sub {
        my ( $name, $pid ) = @_;
        $cols->update_status( $name, sub { +{ running=>1, active_runs=>1 } } );
        my $pf = File::Spec->catfile( $paths->collectors_root, "$name.pid" );
        open my $fh, '>', $pf or die $!; print {$fh} $pid; close $fh;
        return $pf;
    };
    # stop_loop, live unproven
    my $pid = $spawn->(); my $pf = $stage->( 'c574a', $pid );
    ok( kill(0,$pid) && ($cols->read_status('c574a')||{})->{running},
        'premise: live unproven holder, status running 1, pidfile standing' );
    my ( undef, $err, $died );
    ( undef, $err ) = capture { $died = !eval { $runner->stop_loop('c574a'); 1 } };
    my $st = $cols->read_status('c574a') || {};
    ok( kill(0,$pid), 'real stop_loop: unproven holder untouched' );
    ok( $st->{running} && !$st->{stopped_at},
        'real stop_loop: running unchanged, no stopped_at for a live unproven holder' );
    ok( -f $pf, 'real stop_loop: pidfile retained, identity not cleaned away' );
    ok( $died || $err =~ /unproven|left standing|still standing/i,
        'real stop_loop: survivor loud (die or warning), never silent success' );
    # running_loops, live unproven
    my $pid2 = $spawn->(); my $pf2 = $stage->( 'c574b', $pid2 );
    capture { $runner->running_loops };
    ok( kill(0,$pid2) && -f $pf2,
        'running_loops (stop targets call it first): live unproven pidfile retained' );
    # supervisor stop, live unproven
    my $rm = bless { paths => $paths }, 'Developer::Dashboard::RuntimeManager';
    my $spf = $rm->_collector_supervisor_pidfile;
    require File::Path; File::Path::make_path( (File::Spec->splitpath($spf))[1] );
    my $pid3 = $spawn->();
    open my $sh, '>', $spf or die $!; print {$sh} $pid3; close $sh;
    capture { eval { $rm->_stop_collector_supervisor } };
    ok( kill(0,$pid3) && -f $spf,
        'supervisor stop: live unproven holder untouched, pidfile retained' );
    # dead controls: mark + cleanup normally
    my $dead = $spawn->(); kill 'KILL', $dead;
    for (1..50) { last if !kill 0, $dead; select undef,undef,undef,0.1 }
    # reap own child so kill 0 is truthful
    waitpid( $dead, 0 );
    my $dpf = $stage->( 'c574d', $dead );
    capture { eval { $runner->stop_loop('c574d') } };
    my $dst = $cols->read_status('c574d') || {};
    ok( !$dst->{running} && $dst->{stopped_at} && !-f $dpf,
        'control: dead holder still marked stopped and cleaned, no stale state forever' );
    my $dpf2 = $stage->( 'c574e', $dead );
    capture { $runner->running_loops };
    ok( !-f $dpf2, 'control: running_loops still cleans a dead pidfile' );
    open my $dh, '>', $spf or die $!; print {$dh} $dead; close $dh;
    capture { eval { $rm->_stop_collector_supervisor } };
    ok( !-f $spf, 'control: supervisor dead pidfile still cleaned' );
    my $absent_ok; capture { $absent_ok = eval { $runner->stop_loop('c574absent'); 1 } };
    ok( $absent_ok, 'control: absent collector stop completes' );
    # STATE identity class (hostile b316, Ryan ruling ALL
    # IN): the pidfile guard misses a live unproven holder
    # only loop.json names - state-only, torn/zero pidfile,
    # starting/error, dead pidfile disagreeing with live
    # state - mark_stopped + cleanup silently today; zero
    # target pid even verdicts stopped rc0 whole. Supervisor
    # state same class. Warn-not-die row/rc stands, but
    # failure-collecting callers must register the survivor.
    # Nobody cases named: unparseable/zero state pid and a
    # stopped state claim no live holder, cleanup controls.
    # 733 start separate; menu gated 551.
    my $stage_state = sub {
        my ( $name, $spid, $status, $pftext ) = @_;
        $cols->update_status( $name, sub { +{ running=>1, active_runs=>1 } } );
        my $dir = $paths->collector_dir($name);
        File::Path::make_path($dir);
        my $sf2 = File::Spec->catfile( $dir, 'loop.json' );
        my $pj = $spid =~ /\A[0-9]+\z/ ? $spid : qq{"$spid"};
        open my $fh, '>', $sf2 or die $!;
        print {$fh} qq{{"name":"$name","pid":$pj,"status":"$status"}};
        close $fh;
        my $pf3 = File::Spec->catfile( $paths->collectors_root, "$name.pid" );
        if ( defined $pftext ) {
            open my $ph, '>', $pf3 or die $!; print {$ph} $pftext; close $ph;
        }
        return ( $sf2, $pf3 );
    };
    my $live = $spawn->();
    for my $case (
        [ 'state-only running', 'c574s1', $live, 'running',  undef ],
        [ 'torn pidfile',       'c574s2', $live, 'running',  '12x' ],
        [ 'starting state',     'c574s3', $live, 'starting', undef ],
        [ 'error state',        'c574s4', $live, 'error',    undef ],
        [ 'dead pidfile, live state', 'c574s5', $live, 'running', $dead ],
    ) {
        my ( $label, $name, $spid, $status, $pftext ) = @$case;
        my ( $sf2, $pf3 ) = $stage_state->( $name, $spid, $status, $pftext );
        my $died2;
        my ( undef, $err2 ) = capture {
            $died2 = !eval { $runner->stop_loop($name); 1 } };
        my $st2 = $cols->read_status($name) || {};
        ok( kill(0,$live) && $st2->{running} && !$st2->{stopped_at}
            && -f $sf2 && ( !defined $pftext || -f $pf3 )
            && ( $died2 || $err2 =~ /unproven|left standing|still standing/i ),
            "$label: live state holder untouched, running unchanged, no stopped_at, record retained, loud" );
    }
    # Zero pidfile through the real verdict road: pid 0 is
    # invalid, never dead, never stopped rc0 whole.
    {
        package Test::I574::RealManager;
        our @ISA = ('Developer::Dashboard::RuntimeManager');
        sub _remove_collector_supervisor_targets { return 1 }
        sub _stop_collector_supervisor { return 1 }
        sub stop_progress_tasks { return [] }
        sub restart_progress_tasks { return [] }
    }
    my $real = bless { paths=>$paths, runner=>$runner, collectors=>$cols,
        config=>Test::I574::Config->new }, 'Test::I574::RealManager';
    my ( $zsf, $zpf ) = $stage_state->( 'c574zero', $live, 'running', '0' );
    my $zresult;
    capture { $zresult = eval { $real->stop_target( scope=>'collector', name=>'c574zero' ) } };
    my $zst = $cols->read_status('c574zero') || {};
    ok( $zresult && ( $zresult->{collectors}[0]{status} // '' ) eq 'left standing',
        'zero pidfile, live state: verdict left standing, never stopped' );
    ok( kill(0,$live) && $zst->{running} && !$zst->{stopped_at} && -f $zsf && -f $zpf,
        'zero pidfile: holder untouched, record and pidfile retained' );
    my ($zrc) = $zresult ? run_lifecycle( 'stop', $zresult, 'collector' ) : (0);
    ok( rc_failure($zrc), 'zero pidfile survivor: CLI rc defined 1..255, never rc0' );
    # Failure-collecting callers: warning alone is not success.
    $stage->( 'c574fail', $live );
    $stage_state->( 'c574fail2', $live, 'running', undef );
    my @failures;
    capture { @failures = $real->_stop_loop_failures( 'c574fail', 'c574fail2' ) };
    ok( @failures == 2 && grep({ /c574fail\b/ } @failures)
        && grep({ /c574fail2/ } @failures),
        '_stop_loop_failures registers pidfile and state survivors, never success' );
    my $note; capture { $note = $real->_rollback_stop_note('c574fail') };
    like( $note // '', qr/left standing/,
        'rollback note names the survivor, not a fleet put back' );
    # Supervisor state-only and zero pidfile.
    my $ssf = $rm->_collector_supervisor_statefile;
    for my $case ( [ 'state-only', undef ], [ 'zero pidfile', '0' ] ) {
        my ( $label, $pftext ) = @$case;
        open my $fh, '>', $ssf or die $!;
        print {$fh} qq{{"pid":$live,"status":"running"}}; close $fh;
        if ( defined $pftext ) {
            open my $ph, '>', $spf or die $!; print {$ph} $pftext; close $ph;
        } else { unlink $spf }
        my $died3;
        my ( undef, $err3 ) = capture {
            $died3 = !eval { $rm->_stop_collector_supervisor; 1 } };
        ok( kill(0,$live) && -f $ssf && ( !defined $pftext || -f $spf )
            && ( $died3 || $err3 =~ /unproven|left standing|still standing/i ),
            "supervisor $label: live state holder untouched, record retained, loud" );
    }
    # Dead/nobody controls: mark + cleanup, no over-refusal.
    my ( $dsf ) = $stage_state->( 'c574sdead', $dead, 'running', undef );
    capture { eval { $runner->stop_loop('c574sdead') } };
    my $ds = $cols->read_status('c574sdead') || {};
    ok( !$ds->{running} && $ds->{stopped_at} && !-f $dsf,
        'control: dead state holder marked stopped and cleaned' );
    my ( $zdsf, $zdpf ) = $stage_state->( 'c574zdead', $dead, 'running', '0' );
    capture { eval { $runner->stop_loop('c574zdead') } };
    ok( !-f $zdsf && !-f $zdpf,
        'control: zero pidfile with dead state still cleans, no stale state forever' );
    for my $case ( [ 'unparseable state pid', 'c574abc', 'abc', 'running' ],
                   [ 'zero state pid', 'c574zpid', 0, 'running' ],
                   [ 'stopped state', 'c574stopped', $live, 'stopped' ] ) {
        my ( $label, $name, $spid, $status ) = @$case;
        my ($f) = $stage_state->( $name, $spid, $status, undef );
        capture { eval { $runner->stop_loop($name) } };
        ok( !-f $f, "control: $label claims no live holder, cleanup stands" );
    }
    open my $sdf, '>', $ssf or die $!;
    print {$sdf} qq{{"pid":$dead,"status":"running"}}; close $sdf;
    unlink $spf;
    capture { eval { $rm->_stop_collector_supervisor } };
    ok( !-f $ssf, 'control: dead supervisor state still cleaned' );
    kill 'KILL', $_->[0] for @kids;
    waitpid( $_->[0], 0 ) for @kids;
}

# IGNORED SUPERVISOR RETURN (Ruth 6327, Ryan ruling IN):
# cells above accept warn+return from _stop_collector_
# supervisor, but both callers ignore it - stop_collectors
# unfiltered, and named via _remove/_set targets when none
# remain - so collectors stopped plus a supervisor survivor
# reads stopped rc0, and targets-empty plain success.
# Warning alone is not enough, observable both ways, and
# the prior ruling stands: the stop row/rc is preserved,
# no whole abort over the clean collectors. Whole class
# here: unfiltered structured, named targets-empty (state
# holder, so registration is not pidfile-only), direct
# targets-empty, all rows, collector restart, and the bare
# internal stop_collectors return. Mechanism undictated
# (a left-standing row, a failures entry the CLI reads, 0
# from the targets seam); the survivor must register by
# name and the CLI exit 1..255. Targets remaining keeps or
# starts a supervisor - the start road, 733 separate.
# Menu gated 551. Windows/Mac unrun never passes.
{
    local $ENV{HOME};
    {
        package Test::I574::SupConfig;
        sub new { bless {}, $_[0] }
        sub web_settings { +{ host=>'127.0.0.1', port=>7890, workers=>1, ssl=>0 } }
        sub collectors { [ { name => 'c574clean' } ] }
    }
    {
        package Test::I574::SupManager;
        our @ISA = ('Developer::Dashboard::RuntimeManager');
        # Web and starts staged counted only; supervisor,
        # collectors, targets and verdict roads are real.
        sub stop_web { return 37629 }
        sub start_named_collector {
            my ( $self, %a ) = @_;
            push @{ $self->{starts} }, $a{name};
            return { name => $a{name}, pid => $$ };
        }
        sub start_collectors {
            my ( $self, %a ) = @_;
            push @{ $self->{starts} }, '(all)';
            return ( { name => 'c574clean', pid => $$ } );
        }
        sub stop_progress_tasks { return [] }
        sub restart_progress_tasks { return [] }
    }
    my $flat;
    $flat = sub {
        my ($v) = @_;
        return () if !defined $v;
        return map { $flat->($_) } @{$v} if ref $v eq 'ARRAY';
        return map { ( $_, $flat->( $v->{$_} ) ) } sort keys %{$v}
          if ref $v eq 'HASH';
        return "$v";
    };
    my $registers = sub {
        my $text = join ' ', $flat->( $_[0] );
        return $text =~ /supervisor/i
          && $text =~ /left standing|still standing|unproven|failed/i;
    };
    my @kids2;
    my $make = sub {
        my ( $holder, $shape ) = @_;    # pid, pidfile|state|dead
        my $home = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $home;
        delete $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
        my $paths = Developer::Dashboard::PathRegistry->new;
        my $cols  = Developer::Dashboard::Collector->new( paths => $paths );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => $cols, paths => $paths,
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ) );
        my $m = bless { paths=>$paths, runner=>$runner, collectors=>$cols,
            config=>Test::I574::SupConfig->new, starts=>[] },
          'Test::I574::SupManager';
        my $spf = $m->_collector_supervisor_pidfile;
        my $ssf = $m->_collector_supervisor_statefile;
        File::Path::make_path( ( File::Spec->splitpath($spf) )[1] );
        open my $fh, '>', $ssf or die $!;
        print {$fh} qq{{"pid":$holder,"status":"running","watched_names":["c574clean"]}};
        close $fh;
        if ( $shape ne 'state' ) {
            open my $ph, '>', $spf or die $!; print {$ph} $holder; close $ph;
        }
        return ( $m, $spf, $ssf );
    };
    my $sleeper2 = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'sleeper.pl' );
    open my $sf3, '>', $sleeper2 or die $!; print {$sf3} "sleep 120;\n"; close $sf3;
    my $spawn2 = sub {
        my $fh; my $pid;
        if ( $^O eq 'MSWin32' ) { $pid = system( 1, $^X, $sleeper2 ) }
        else { $pid = open $fh, '-|', $^X, $sleeper2 }
        push @kids2, [ $pid, $fh ]; return $pid;
    };
    my $live2 = $spawn2->();
    my $dead2 = $spawn2->(); kill 'KILL', $dead2; waitpid( $dead2, 0 );

    # Unfiltered structured: clean collector stopped beside
    # a live unproven supervisor.
    {
        my ( $m, $spf ) = $make->( $live2, 'pidfile' );
        my $r; capture { $r = $m->stop_target( scope => 'collector' ) };
        is( status_of( $r, 'c574clean' ), 'stopped',
            'premise: clean collector row preserved, no whole abort' );
        ok( $registers->($r),
            'supervisor survivor registers in the stop result by name, warning alone is not enough' );
        my ($rc) = run_lifecycle( 'stop', $r, 'collector' );
        ok( rc_failure($rc), 'collectors stopped plus supervisor survivor exits 1..255, never rc0' );
        my ($jrc) = run_lifecycle( 'stop', $r, 'collector', '-o', 'json' );
        ok( rc_failure($jrc), 'JSON carries the same failure exit' );
        ok( kill( 0, $live2 ) && -f $spf,
            'supervisor holder untouched, record retained' );
    }
    # Named, targets empty after removal, state-only holder.
    {
        my ( $m, undef, $ssf ) = $make->( $live2, 'state' );
        my $r;
        capture { $r = $m->stop_target( scope => 'collector', name => 'c574clean' ) };
        is( status_of( $r, 'c574clean' ), 'stopped',
            'premise: named clean row preserved through the targets road' );
        ok( $registers->($r) && kill( 0, $live2 ) && -f $ssf,
            'named targets-empty: state supervisor survivor registers, record retained' );
        my ($rc) = run_lifecycle( 'stop', $r, 'collector' );
        ok( rc_failure($rc), 'named stop over a supervisor survivor exits 1..255' );
    }
    # Direct targets-empty seam: never plain success.
    {
        my ( $m, $spf ) = $make->( $live2, 'pidfile' );
        my ( $ret, $died );
        capture { $died = !eval { $ret = $m->_set_collector_supervisor_targets( [] ); 1 } };
        ok( $died || ( defined $ret && ( $registers->($ret) || $ret eq '0' ) ),
            'targets-empty with a survivor: die or a survivor verdict, never plain success' );
        ok( kill( 0, $live2 ) && -f $spf, 'targets-empty survivor untouched, retained' );
    }
    # All scope rows, and collector restart.
    {
        my ($m) = $make->( $live2, 'pidfile' );
        my $r; capture { $r = $m->stop_target( scope => 'all' ) };
        my ($rc) = run_lifecycle( 'stop', $r );
        ok( ( $r->{web}{status} // '' ) eq 'stopped' && $registers->($r)
            && rc_failure($rc),
            'all stop: web stopped, supervisor survivor registers, rc 1..255' );
    }
    {
        my ($m) = $make->( $live2, 'pidfile' );
        my $r; capture { $r = $m->restart_target( scope => 'collector' ) };
        my ($rc) = run_lifecycle( 'restart', $r, 'collector' );
        ok( $registers->($r) && rc_failure($rc)
            && !grep( { /supervisor/i } @{ $m->{starts} } ),
            'collector restart: supervisor survivor truth and rc, nothing started over it by name' );
    }
    # Bare internal return: names-only success is not truth.
    {
        my ($m) = $make->( $live2, 'pidfile' );
        my ( @ret, $died, $err ) = ( (), 0, '' );
        capture { $died = !eval { @ret = $m->stop_collectors; 1 }; $err = $@ // '' };
        ok( $died || $registers->( \@ret ),
            'bare stop_collectors registers the supervisor survivor or dies, never names-only success' );
    }
    # Dead controls: rc0, cleanup, no over-refusal.
    {
        my ( $m, $spf ) = $make->( $dead2, 'pidfile' );
        my $r; capture { $r = $m->stop_target( scope => 'collector' ) };
        my ($rc) = run_lifecycle( 'stop', $r, 'collector' );
        ok( status_of( $r, 'c574clean' ) eq 'stopped' && $rc == 0
            && !$registers->($r) && !-f $spf,
            'control: dead supervisor cleaned, clean stop rc0, no survivor invented' );
    }
    {
        my ( $m, $spf ) = $make->( $dead2, 'pidfile' );
        my ( $ret, $died );
        capture { $died = !eval { $ret = $m->_set_collector_supervisor_targets( [] ); 1 } };
        ok( !$died && !defined $ret && !-f $spf,
            'control: targets-empty dead supervisor is plain stopped, undef, cleaned' );
    }
    kill 'KILL', $_->[0] for @kids2;
    waitpid( $_->[0], 0 ) for @kids2;
}


# NO-NAME STATE (hostile 39d086, Ryan ruling IN whole):
# loop.json naming a live unproven holder with no or a
# mismatched name field, no pidfile. Stop-targets state
# fallback requires the name to match and skips it;
# structured re-adds pid undef, the verdict judges only
# the target pid, record_stopped lands: stopped,
# stopped_at, rc0, holder alive. Whole target-pid-only
# class audited: structured, named, all rows and bare
# (survivor dropped whole, plain success), collector
# restart (starts over it). Pidfile roads already take
# the live holder; _stop_loop_failures judges the holder;
# web is 619/695. Menu gated 551, 733 start separate.
# Windows/Mac unrun never passes.
{
    local $ENV{HOME};
    my @kids3;
    my $sleeper3 = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'sleeper.pl' );
    open my $sf4, '>', $sleeper3 or die $!; print {$sf4} "sleep 120;\n"; close $sf4;
    my $spawn3 = sub {
        my $fh; my $pid;
        if ( $^O eq 'MSWin32' ) { $pid = system( 1, $^X, $sleeper3 ) }
        else { $pid = open $fh, '-|', $^X, $sleeper3 }
        push @kids3, [ $pid, $fh ]; return $pid;
    };
    my $live3 = $spawn3->();
    my $dead3 = $spawn3->(); kill 'KILL', $dead3; waitpid( $dead3, 0 );
    my $make3 = sub {
        my ( $holder, $namefield, $status ) = @_;
        $status ||= 'running';
        $ENV{HOME} = tempdir( CLEANUP => 1 );
        delete $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
        my $paths = Developer::Dashboard::PathRegistry->new;
        my $cols  = Developer::Dashboard::Collector->new( paths => $paths );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => $cols, paths => $paths,
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ) );
        my $m = bless { paths=>$paths, runner=>$runner, collectors=>$cols,
            config=>Test::I574::SupConfig->new, starts=>[] },
          'Test::I574::SupManager';
        $cols->update_status( 'c574clean', sub { +{ running=>1, active_runs=>1 } } );
        my $dir = $paths->collector_dir('c574clean');
        File::Path::make_path($dir);
        my $loop = File::Spec->catfile( $dir, 'loop.json' );
        open my $fh, '>', $loop or die $!;
        print {$fh} '{'
          . ( defined $namefield ? qq{"name":"$namefield",} : '' )
          . qq{"pid":$holder,"status":"$status"} . '}';
        close $fh;
        return ( $m, $cols, $loop );
    };
    my $truth = sub {
        my ( $cols, $loop ) = @_;
        my $st = $cols->read_status('c574clean') || {};
        return kill( 0, $live3 ) && $st->{running}
          && !$st->{stopped_at} && -f $loop;
    };
    # Structured, no name field.
    {
        my ( $m, $cols, $loop ) = $make3->( $live3, undef );
        my $r; capture { $r = $m->stop_target( scope => 'collector' ) };
        is( status_of( $r, 'c574clean' ), 'left standing',
            'no-name state holder: row left standing, never stopped' );
        ok( $truth->( $cols, $loop ),
            'no-name: holder untouched, running unchanged, no stopped_at, record retained' );
        my ($rc)  = run_lifecycle( 'stop', $r, 'collector' );
        my ($jrc) = run_lifecycle( 'stop', $r, 'collector', '-o', 'json' );
        ok( rc_failure($rc) && rc_failure($jrc),
            'no-name survivor exits 1..255 in table and JSON, never rc0' );
    }
    # Named road, mismatched name; starting status too.
    for my $case ( [ 'mismatched name', 'someone-else', 'running', 1 ],
                   [ 'no-name starting', undef, 'starting', 0 ] ) {
        my ( $label, $nf, $status, $named ) = @$case;
        my ( $m, $cols, $loop ) = $make3->( $live3, $nf, $status );
        my $r;
        capture { $r = $m->stop_target( scope => 'collector',
            $named ? ( name => 'c574clean' ) : () ) };
        my ($rc) = run_lifecycle( 'stop', $r, 'collector' );
        ok( ( status_of( $r, 'c574clean' ) // '' ) eq 'left standing'
            && $truth->( $cols, $loop ) && rc_failure($rc),
            "$label: left standing, no stopped_at, retained, rc 1..255" );
    }
    # All rows and bare internal: dropped whole is not truth.
    {
        my ( $m, $cols, $loop ) = $make3->( $live3, undef );
        my $r; capture { $r = $m->stop_target( scope => 'all' ) };
        my ($rc) = run_lifecycle( 'stop', $r );
        ok( ( status_of( $r, 'c574clean' ) // '' ) eq 'left standing'
            && $truth->( $cols, $loop ) && rc_failure($rc),
            'all stop: no-name survivor registers left standing, rc 1..255, never dropped' );
    }
    {
        my ( $m, $cols, $loop ) = $make3->( $live3, undef );
        my ( @ret, $died );
        capture { $died = !eval { @ret = $m->stop_collectors; 1 } };
        my $text = join ' ', map { ref $_ eq 'HASH'
            ? join( ' ', grep defined, values %$_ ) : $_ } @ret;
        ok( ( $died || $text =~ /c574clean.*left standing|left standing.*c574clean/s )
            && $truth->( $cols, $loop ),
            'bare stop_collectors names the no-name survivor or dies, never plain success' );
    }
    # Restart: nothing started over the survivor.
    {
        my ( $m, $cols, $loop ) = $make3->( $live3, undef );
        my $r; capture { $r = $m->restart_target( scope => 'collector' ) };
        my ($rc) = run_lifecycle( 'restart', $r, 'collector' );
        ok( ( status_of( $r, 'c574clean' ) // '' ) eq 'left standing'
            && !@{ $m->{starts} } && $truth->( $cols, $loop )
            && rc_failure($rc),
            'collector restart: no-name survivor left standing, no start over it, rc 1..255' );
    }
    # Dead control: no over-refusal.
    {
        my ( $m, $cols, $loop ) = $make3->( $dead3, undef );
        my $r; capture { $r = $m->stop_target( scope => 'collector' ) };
        my ($rc) = run_lifecycle( 'stop', $r, 'collector' );
        my $st = $cols->read_status('c574clean') || {};
        ok( ( status_of( $r, 'c574clean' ) // '' ) eq 'stopped'
            && $rc == 0 && !$st->{running},
            'control: dead no-name holder stopped rc0, no survivor invented' );
    }
    kill 'KILL', $_->[0] for @kids3;
    waitpid( $_->[0], 0 ) for @kids3;
}



# ORPHAN + STATUS DROP (Ruth 236eb854, Ryan ruling IN
# both): fallback enumeration is configured names plus
# *.pid only, so a collector removed from config with a
# live unproven holder in loop.json and no pidfile is
# dropped whole by stop-all/bare as quiet success -
# pidfile orphans ARE enumerated, orphans are in intent.
# Targets and the live-holder judge accept only
# starting/running/error; stopped is ruled nobody, but
# absent and unknown (stopping) status naming a live pid
# are NOT nobody: stopped_at written, loop.json deleted,
# quiet rc0 today. Whole drop class: enumeration x status
# filter, configured/orphan, state-only/pidfile, correct/
# no/mismatched name, error and string pid pinned here in
# substance, not assumed uniform. Warning alone is never
# success (bare captures it away). Dead controls rc0, no
# latch, no over-refusal. Menu gated 551, 733 START
# separate. Windows/Mac unrun never passes.
{
    local $ENV{HOME};
    my @kids4;
    my $sleeper4 = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'sleeper.pl' );
    open my $sf5, '>', $sleeper4 or die $!; print {$sf5} "sleep 120;\n"; close $sf5;
    my $spawn4 = sub {
        my $fh; my $pid;
        if ( $^O eq 'MSWin32' ) { $pid = system( 1, $^X, $sleeper4 ) }
        else { $pid = open $fh, '-|', $^X, $sleeper4 }
        push @kids4, [ $pid, $fh ]; return $pid;
    };
    my $live4 = $spawn4->();
    my $dead4 = $spawn4->(); kill 'KILL', $dead4; waitpid( $dead4, 0 );
    ok( kill( 0, $live4 ) && !kill( 0, $dead4 ),
        'premise: orphan/status holder really live, dead control really dead' );
    # Config (SupConfig) defines c574clean only, so any
    # other directory name is a removed-from-config orphan.
    my $make4 = sub {
        my (%o) = @_;
        my $dir_name = $o{dir} // 'c574clean';
        $ENV{HOME} = tempdir( CLEANUP => 1 );
        delete $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
        my $paths = Developer::Dashboard::PathRegistry->new;
        my $cols  = Developer::Dashboard::Collector->new( paths => $paths );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => $cols, paths => $paths,
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ) );
        my $m = bless { paths=>$paths, runner=>$runner, collectors=>$cols,
            config=>Test::I574::SupConfig->new, starts=>[] },
          'Test::I574::SupManager';
        $cols->update_status( $dir_name, sub { +{ running=>1, active_runs=>1 } } );
        my $dir = $paths->collector_dir($dir_name);
        File::Path::make_path($dir);
        my $loop = File::Spec->catfile( $dir, 'loop.json' );
        my @fields;
        push @fields, qq{"name":"$o{namefield}"} if defined $o{namefield};
        push @fields, $o{string_pid} ? qq{"pid":"$o{holder}"} : qq{"pid":$o{holder}};
        push @fields, qq{"status":"$o{status}"} if defined $o{status};
        open my $fh, '>', $loop or die $!;
        print {$fh} '{' . join( ',', @fields ) . '}';
        close $fh;
        if ( $o{pidfile} ) {
            my $pf = File::Spec->catfile( $paths->collectors_root, "$dir_name.pid" );
            open my $ph, '>', $pf or die $!; print {$ph} $o{holder}; close $ph;
        }
        return ( $m, $cols, $loop, $dir_name );
    };
    my $truth4 = sub {
        my ( $cols, $loop, $name ) = @_;
        my $st = $cols->read_status($name) || {};
        return kill( 0, $live4 ) && $st->{running}
          && !$st->{stopped_at} && -f $loop;
    };
    my $cell4 = sub {
        my ( $label, $scope, %o ) = @_;
        my ( $m, $cols, $loop, $name ) = $make4->(%o);
        my $r; capture { $r = $m->stop_target( scope => $scope ) };
        my ($rc) = run_lifecycle( 'stop', $r, $scope eq 'all' ? () : ('collector') );
        ok( ( status_of( $r, $name ) // '' ) eq 'left standing'
            && $truth4->( $cols, $loop, $name ) && rc_failure($rc),
            "$label: left standing by name, no stopped_at, retained, rc 1..255" );
    };
    # Orphans: correct name all, mismatched structured,
    # absent status all (enumeration x status together).
    $cell4->( 'orphan correct-name all stop', 'all',
        dir=>'c574orphan', namefield=>'c574orphan', status=>'running', holder=>$live4 );
    $cell4->( 'orphan mismatched-name collector stop', 'collector',
        dir=>'c574orphan', namefield=>'someone-else', status=>'running', holder=>$live4 );
    $cell4->( 'orphan absent-status all stop', 'all',
        dir=>'c574orphan', holder=>$live4 );
    # No-name orphan, bare internal: warning captured away.
    {
        my ( $m, $cols, $loop, $name ) = $make4->(
            dir=>'c574orphan', status=>'running', holder=>$live4 );
        my ( @ret, $died );
        capture { $died = !eval { @ret = $m->stop_collectors; 1 } };
        my $text = join ' ', map { ref $_ eq 'HASH'
            ? join( ' ', grep defined, values %$_ ) : $_ } @ret;
        ok( ( $died || $text =~ /c574orphan.*left standing|left standing.*c574orphan/s )
            && $truth4->( $cols, $loop, $name ),
            'bare stop_collectors names the no-name orphan survivor or dies, never quiet success' );
    }
    # Restart over an orphan survivor starts nothing over it.
    {
        my ( $m, $cols, $loop, $name ) = $make4->(
            dir=>'c574orphan', namefield=>'c574orphan', status=>'running', holder=>$live4 );
        my $r; capture { $r = $m->restart_target( scope => 'collector' ) };
        my ($rc) = run_lifecycle( 'restart', $r, 'collector' );
        ok( ( status_of( $r, $name ) // '' ) eq 'left standing'
            && !grep( { $_ eq 'c574orphan' } @{ $m->{starts} } )
            && $truth4->( $cols, $loop, $name ) && rc_failure($rc),
            'collector restart: orphan survivor left standing, no start by its name, rc 1..255' );
    }
    # Status filter, configured: absent, unknown, error
    # no-name, string pid. Only stopped is ruled nobody.
    $cell4->( 'absent status', 'collector',
        namefield=>'c574clean', holder=>$live4 );
    $cell4->( 'unknown stopping status', 'collector',
        namefield=>'c574clean', status=>'stopping', holder=>$live4 );
    $cell4->( 'error no-name', 'collector', status=>'error', holder=>$live4 );
    $cell4->( 'string pid no-name', 'collector',
        status=>'running', string_pid=>1, holder=>$live4 );
    # Pidfile road beside an absent status: the pidfile
    # holder must not be lost to the status filter either.
    $cell4->( 'pidfile absent status', 'collector',
        namefield=>'c574clean', pidfile=>1, holder=>$live4 );
    # Dead controls: no latch, no survivor invented.
    {
        my ( $m, $cols, $loop, $name ) = $make4->(
            dir=>'c574orphan', namefield=>'c574orphan', status=>'running', holder=>$dead4 );
        my $r; capture { $r = $m->stop_target( scope => 'all' ) };
        my ($rc) = run_lifecycle( 'stop', $r );
        my $r2; capture { $r2 = $m->stop_target( scope => 'all' ) };
        my ($rc2) = run_lifecycle( 'stop', $r2 );
        ok( $rc == 0 && $rc2 == 0
            && ( status_of( $r, $name ) // '' ) ne 'left standing',
            'control: dead orphan rc0 twice, no latch, no survivor invented' );
    }
    for my $case ( [ 'dead absent status', undef ], [ 'dead unknown status', 'stopping' ] ) {
        my ( $label, $status ) = @$case;
        my ( $m, $cols, $loop, $name ) = $make4->(
            namefield=>'c574clean', status=>$status, holder=>$dead4 );
        my $r; capture { $r = $m->stop_target( scope => 'collector' ) };
        my ($rc) = run_lifecycle( 'stop', $r, 'collector' );
        ok( $rc == 0 && ( status_of( $r, $name ) // '' ) ne 'left standing',
            "control: $label rc0, no over-refusal" );
    }
    kill 'KILL', $_->[0] for @kids4;
    waitpid( $_->[0], 0 ) for @kids4;
}

# TORN RECORD DROP (hostile 621e70ce, Ryan ruling IN
# whole): torn loop.json with no pidfile is enumerated
# then dropped whole in _collector_stop_targets - state
# eval-swallows to {}, holder undef, next if !$pid - so
# stop is quiet success, rows 0, rc0. That defeats
# stop_loop's own 479 contract: with a pidfile the same
# unreadable record dies loudly and is retained, without
# one it is nobody. Holder unknown is not nobody; an
# unparseable pid in a READABLE record was ruled nobody
# (control below, unchanged), an unreadable record was
# not. Supervisor same class and worse: torn state, no
# pidfile, succeeds and deletes the statefile silently.
# Shape undictated - loud die, or a left-standing/failed
# row the CLI exits 1..255 on - but warning alone, drop
# and delete all red here: warnings are captured away,
# the record must stand byte-identical, running unchanged
# with no stopped_at, and a clean row is preserved where
# the row shape is chosen. Empty loop.json is the same
# torn class (loop_state dies on it). Menu gated 551,
# 733 START separate. Windows/Mac unrun never passes.
{
    local $ENV{HOME};
    my @kids5;
    my $sleeper5 = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'sleeper.pl' );
    open my $sf6, '>', $sleeper5 or die $!; print {$sf6} "sleep 120;\n"; close $sf6;
    my $spawn5 = sub {
        my $fh; my $pid;
        if ( $^O eq 'MSWin32' ) { $pid = system( 1, $^X, $sleeper5 ) }
        else { $pid = open $fh, '-|', $^X, $sleeper5 }
        push @kids5, [ $pid, $fh ]; return $pid;
    };
    my $live5 = $spawn5->();
    my $dead5 = $spawn5->(); kill 'KILL', $dead5; waitpid( $dead5, 0 );
    my $torn = qq({"pid":$live5,"status":"runni);
    my $slurp5 = sub {
        my ($f) = @_; return undef if !-f $f;
        open my $fh, '<', $f or return undef; local $/;
        my $c = <$fh>; close $fh; return $c // '';
    };
    my $make5 = sub {
        my ( $name, $bytes ) = @_;    # bytes undef = no record
        $ENV{HOME} = tempdir( CLEANUP => 1 );
        delete $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
        my $paths = Developer::Dashboard::PathRegistry->new;
        my $cols  = Developer::Dashboard::Collector->new( paths => $paths );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => $cols, paths => $paths,
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ) );
        my $m = bless { paths=>$paths, runner=>$runner, collectors=>$cols,
            config=>Test::I574::SupConfig->new, starts=>[] },
          'Test::I574::SupManager';
        $cols->update_status( $name, sub { +{ running=>1, active_runs=>1 } } );
        my $dir = $paths->collector_dir($name);
        File::Path::make_path($dir);
        my $loop = File::Spec->catfile( $dir, 'loop.json' );
        if ( defined $bytes ) {
            open my $fh, '>', $loop or die $!; print {$fh} $bytes; close $fh;
        }
        return ( $m, $cols, $loop, $paths );
    };
    my $kept5 = sub {
        my ( $cols, $loop, $name, $bytes ) = @_;
        my $st = $cols->read_status($name) || {};
        return kill( 0, $live5 ) && $st->{running} && !$st->{stopped_at}
          && ( $slurp5->($loop) // "\0" ) eq $bytes;
    };
    # A die must name the record in substance, never any die.
    my $die_ok = sub { $_[0] =~ /torn|unreadable|cannot be read|record|loop state|state ?file|unknown|invalid|not a hash/i };
    # Loud die, or a failure row by name with CLI rc 1..255.
    # Warnings captured away, so warn-only cannot pass.
    my $cell5 = sub {
        my ( $label, $name, $bytes, $drive, $clean ) = @_;
        my ( $m, $cols, $loop ) = $make5->( $name, $bytes );
        my ( $r, $died, $err ) = ( undef, 0, '' );
        capture { $died = !eval { $r = $drive->($m); 1 }; $err = $@ // '' };
        my $ok = $kept5->( $cols, $loop, $name, $bytes );
        if ($died) { $ok &&= $die_ok->($err) }
        else {
            my ($rc) = run_lifecycle( 'stop', $r,
                $label =~ /all stop/ ? () : ('collector') );
            $ok &&= ( status_of( $r, $name ) // '' ) =~ /\A(?:left standing|failed)\z/
              && rc_failure($rc)
              && ( !$clean || defined status_of( $r, 'c574clean' ) );
        }
        ok( $ok, "$label: loud die or failure row rc 1..255, record byte-identical, no stopped_at, never quiet rc0" );
    };
    ok( kill( 0, $live5 ) && !kill( 0, $dead5 ),
        'premise: torn holder really live, dead control really dead' );
    $cell5->( 'torn orphan structured collector stop', 'c574torn', $torn,
        sub { $_[0]->stop_target( scope => 'collector' ) }, 1 );
    $cell5->( 'torn orphan all stop', 'c574torn', $torn,
        sub { $_[0]->stop_target( scope => 'all' ) } );
    $cell5->( 'torn configured named stop', 'c574clean', $torn,
        sub { $_[0]->stop_target( scope => 'collector', name => 'c574clean' ) } );
    $cell5->( 'torn configured all stop', 'c574clean', $torn,
        sub { $_[0]->stop_target( scope => 'all' ) } );
    $cell5->( 'empty configured collector stop', 'c574clean', '',
        sub { $_[0]->stop_target( scope => 'collector' ) } );
    # Bare internal, orphan and configured.
    for my $name ( 'c574torn', 'c574clean' ) {
        my ( $m, $cols, $loop ) = $make5->( $name, $torn );
        my ( @ret, $died, $err ) = ( (), 0, '' );
        capture { $died = !eval { @ret = $m->stop_collectors; 1 }; $err = $@ // '' };
        my $text = join ' ', map { ref $_ eq 'HASH'
            ? join( ' ', grep defined, values %$_ ) : $_ } @ret;
        ok( ( ( $died && $die_ok->($err) ) || $text =~ /\Q$name\E.*(?:left standing|failed)|(?:left standing|failed).*\Q$name\E/s )
            && $kept5->( $cols, $loop, $name, $torn ),
            "bare stop_collectors torn $name registers failure or dies, record retained, never plain success" );
    }
    # Torn supervisor state, no pidfile, through the real
    # stop verdict road: registered loudly, never deleted.
    {
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', undef );
        my $ssf = $m->_collector_supervisor_statefile;
        File::Path::make_path( ( File::Spec->splitpath($ssf) )[1] );
        open my $fh, '>', $ssf or die $!; print {$fh} $torn; close $fh;
        ok( !-f $m->_collector_supervisor_pidfile && $slurp5->($ssf) eq $torn,
            'premise: torn supervisor state stands, no pidfile' );
        my ( $r, $died, $err ) = ( undef, 0, '' );
        capture { $died = !eval { $r = $m->stop_target( scope => 'collector' ); 1 }; $err = $@ // '' };
        my $ok = ( $slurp5->($ssf) // "\0" ) eq $torn && kill( 0, $live5 );
        if ($died) { $ok &&= $die_ok->($err) }
        else {
            my $text = join ' ', map { join ' ', grep defined, values %$_ }
              @{ $r->{collectors} || [] };
            my ($rc) = run_lifecycle( 'stop', $r, 'collector' );
            $ok &&= $text =~ /supervisor/i
              && $text =~ /left standing|failed|unproven|unreadable|torn/i
              && rc_failure($rc);
        }
        ok( $ok, 'torn supervisor: loud die or registered failure rc 1..255, statefile byte-identical, never silent delete' );
    }
    # SUPERVISOR RECORD, STRUCTURAL (Ruth c3e7bb1a, Ryan
    # IN): the supervisor judge is NOT the loop judge.
    # json_decode_state gives undef for torn/empty/null but
    # a DEFINED non-HASH for []/"x"/0/false; live_holder
    # (ref ne HASH) is undef for every one and the
    # unconditional cleanup deletes the statefile quiet
    # rc0. A natural torn fix (exists && !defined) greens
    # the torn cell above while [] is still deleted. The
    # contract is one judge, not shapes: a statefile that
    # stands and is not a readable hash naming nobody is
    # an unknown holder - retained byte-identical, loud
    # die in substance or a registered failure the CLI
    # exits 1..255 on, on every road that can clean it
    # (structured/named/all/bare/targets-empty/restart,
    # and the running check behind a dead or torn pidfile,
    # which cleans before the stop tail ever judges).
    # A raw deref crash (named [] today: Not a HASH
    # reference) is not a qualified die. Readable hash
    # controls below: dead, absent, stopped=nobody.
    {
        my $flat5;
        $flat5 = sub {
            my ($v) = @_;
            return () if !defined $v;
            return map { $flat5->($_) } @{$v} if ref $v eq 'ARRAY';
            return map { ( $_, $flat5->( $v->{$_} ) ) } sort keys %{$v}
              if ref $v eq 'HASH';
            return "$v";
        };
        my $die_sup = sub {
            $die_ok->( $_[0] )
              && $_[0] !~ /Not a HASH reference|Can't use .* as a HASH|HASH ref while/i;
        };
        my $make_sup = sub {
            my ( $bytes, $pidbytes ) = @_;
            my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', undef );
            my $ssf = $m->_collector_supervisor_statefile;
            File::Path::make_path( ( File::Spec->splitpath($ssf) )[1] );
            if ( defined $bytes ) {
                open my $fh, '>', $ssf or die $!; print {$fh} $bytes; close $fh;
            }
            if ( defined $pidbytes ) {
                my $spf = $m->_collector_supervisor_pidfile;
                open my $fh, '>', $spf or die $!; print {$fh} $pidbytes; close $fh;
            }
            return ( $m, $ssf );
        };
        my $sup_ok = sub {
            my ( $r, $died, $err, $ssf, $bytes, $scope ) = @_;
            my $ok = ( $slurp5->($ssf) // "\0" ) eq $bytes && kill( 0, $live5 );
            return $ok && $die_sup->($err) if $died;
            my $text = join ' ', $flat5->($r);
            my ($rc) = run_lifecycle( $scope eq 'restart' ? 'restart' : 'stop',
                $r, $scope eq 'all' ? () : ('collector') );
            return $ok && $text =~ /supervisor/i
              && $text =~ /left standing|failed|unproven|unreadable|torn|unknown/i
              && rc_failure($rc);
        };
        my $drive_sup = sub {
            my ( $label, $bytes, $drive, $scope, $pidbytes ) = @_;
            my ( $m, $ssf ) = $make_sup->( $bytes, $pidbytes );
            my ( $r, $died, $err ) = ( undef, 0, '' );
            capture { $died = !eval { $r = $drive->($m); 1 }; $err = $@ // '' };
            my $ok = $sup_ok->( $r, $died, $err, $ssf, $bytes, $scope );
            $ok &&= !grep { /supervisor/i } @{ $m->{starts} }
              if $scope eq 'restart';
            ok( $ok, "$label: qualified die or registered failure rc 1..255, statefile byte-identical, never silent delete or quiet success" );
        };
        for my $case (
            [ 'array', '[]' ], [ 'string', '"x"' ], [ 'zero', '0' ],
            [ 'false', 'false' ], [ 'null', 'null' ], [ 'empty', '' ],
        ) {
            $drive_sup->( "supervisor $case->[0] structured collector stop",
                $case->[1], sub { $_[0]->stop_target( scope => 'collector' ) },
                'collector' );
        }
        $drive_sup->( 'supervisor array behind a dead pidfile', '[]',
            sub { $_[0]->stop_target( scope => 'collector' ) }, 'collector', $dead5 );
        $drive_sup->( 'supervisor zero behind a torn pidfile', '0',
            sub { $_[0]->stop_target( scope => 'collector' ) }, 'collector', 'abc' );
        $drive_sup->( 'supervisor array named stop', '[]',
            sub { $_[0]->stop_target( scope => 'collector', name => 'c574clean' ) },
            'collector' );
        $drive_sup->( 'supervisor zero named stop', '0',
            sub { $_[0]->stop_target( scope => 'collector', name => 'c574clean' ) },
            'collector' );
        $drive_sup->( 'supervisor array all stop', '[]',
            sub { $_[0]->stop_target( scope => 'all' ) }, 'all' );
        $drive_sup->( 'supervisor array collector restart', '[]',
            sub { $_[0]->restart_target( scope => 'collector' ) }, 'restart' );
        {
            my ( $m, $ssf ) = $make_sup->('0');
            my ( @ret, $died, $err ) = ( (), 0, '' );
            capture { $died = !eval { @ret = $m->stop_collectors; 1 }; $err = $@ // '' };
            my $text = join ' ', $flat5->( \@ret );
            ok( ( $slurp5->($ssf) // "\0" ) eq '0'
                && ( ( $died && $die_sup->($err) )
                  || ( $text =~ /supervisor/i
                    && $text =~ /left standing|failed|unproven|unreadable|torn|unknown/i ) ),
                'bare stop_collectors supervisor zero registers failure or dies in substance, statefile retained' );
        }
        {
            my ( $m, $ssf ) = $make_sup->('[]');
            my ( $ret, $died, $err ) = ( undef, 0, '' );
            capture { $died = !eval { $ret = $m->_set_collector_supervisor_targets( [] ); 1 }; $err = $@ // '' };
            ok( ( $slurp5->($ssf) // "\0" ) eq '[]'
                && ( ( $died && $die_sup->($err) )
                  || ( defined $ret && ( $ret eq '0'
                      || join( ' ', $flat5->($ret) ) =~ /left standing|failed|unproven|unreadable|torn|unknown/i ) ) ),
                'targets-empty supervisor array: qualified die or survivor verdict, never undef plain success, statefile retained' );
        }
        for my $case (
            [ 'dead readable', qq({"pid":$dead5,"status":"running"}) ],
            [ 'absent', undef ],
            [ 'stopped live', qq({"pid":$live5,"status":"stopped"}) ],
        ) {
            my ( $label, $bytes ) = @$case;
            my ( $m, $ssf ) = $make_sup->($bytes);
            my @rcs;
            for ( 1, 2 ) {
                my ( $r, $died );
                capture { $died = !eval { $r = $m->stop_target( scope => 'collector' ); 1 } };
                push @rcs, $died ? -1 : ( run_lifecycle( 'stop', $r, 'collector' ) )[0];
            }
            ok( $rcs[0] == 0 && $rcs[1] == 0,
                "control: supervisor $label rc0 twice, no latch, no over-refusal" );
        }
    }
    # READABLE NON-HASH (Ruth, Ryan IN): [] or "x" decodes
    # truthy, targets coerces {} and drops it quiet rc0.
    # Unknown holder, not nobody - same contract as torn.
    # (null/0/false decode falsy and loop_state dies: torn
    # class already.) Real runner, orphan and configured.
    $cell5->( 'non-hash array orphan structured collector stop', 'c574torn', '[]',
        sub { $_[0]->stop_target( scope => 'collector' ) }, 1 );
    $cell5->( 'non-hash string configured all stop', 'c574clean', '"x"',
        sub { $_[0]->stop_target( scope => 'all' ) } );
    $cell5->( 'non-hash array configured named stop', 'c574clean', '[]',
        sub { $_[0]->stop_target( scope => 'collector', name => 'c574clean' ) } );
    {
        my ( $m, $cols, $loop ) = $make5->( 'c574torn', '"x"' );
        my ( @ret, $died, $err ) = ( (), 0, '' );
        capture { $died = !eval { @ret = $m->stop_collectors; 1 }; $err = $@ // '' };
        my $text = join ' ', map { ref $_ eq 'HASH'
            ? join( ' ', grep defined, values %$_ ) : $_ } @ret;
        ok( ( ( $died && $die_ok->($err) )
              || $text =~ /c574torn.*(?:left standing|failed)|(?:left standing|failed).*c574torn/s )
            && $kept5->( $cols, $loop, 'c574torn', '"x"' ),
            'bare stop_collectors non-hash orphan registers failure or dies in substance, record retained' );
    }
    # TORN RESTART (Ruth, Ryan IN): restart must not start
    # beside an unknown live holder if stop returns a row
    # restart ignores. No start of any shape, rc 1..255 or
    # loud die in substance, record standing.
    for my $case (
        [ 'collector', sub { $_[0]->restart_target( scope => 'collector' ) } ],
        [ 'named', sub { $_[0]->restart_target( scope => 'collector', name => 'c574clean' ) } ],
        [ 'non-hash collector', sub { $_[0]->restart_target( scope => 'collector' ) }, '[]' ],
    ) {
        my ( $label, $drive, $bytes ) = @$case; $bytes //= $torn;
        my ( $m, $cols, $loop ) = $make5->( 'c574clean', $bytes );
        my ( $r, $died, $err ) = ( undef, 0, '' );
        capture { $died = !eval { $r = $drive->($m); 1 }; $err = $@ // '' };
        my $ok = $kept5->( $cols, $loop, 'c574clean', $bytes )
          && !@{ $m->{starts} };
        if ($died) { $ok &&= $die_ok->($err) }
        else {
            my ($rc) = run_lifecycle( 'restart', $r, 'collector' );
            $ok &&= ( status_of( $r, 'c574clean' ) // '' ) =~ /\A(?:left standing|failed)\z/
              && rc_failure($rc);
        }
        ok( $ok, "torn restart $label: no start beside unknown live, loud die or failure rc 1..255, record standing" );
    }
    {
        my ( $m, $cols, $loop ) = $make5->( 'c574clean',
            qq({"pid":$dead5,"status":"running"}) );
        my $r; capture { $r = $m->restart_target( scope => 'collector' ) };
        my ($rc) = run_lifecycle( 'restart', $r, 'collector' );
        ok( $rc == 0 && @{ $m->{starts} },
            'control: clean dead restart starts rc0, no latch' );
    }
    # Readable controls, no over-refusal, no latch: dead,
    # absent, stopped (ruled nobody), unparseable pid in a
    # readable record (standing ruling unchanged).
    for my $case (
        [ 'dead readable', qq({"pid":$dead5,"status":"running"}) ],
        [ 'absent record', undef ],
        [ 'stopped live', qq({"pid":$live5,"status":"stopped"}) ],
        [ 'unparseable pid readable', '{"pid":"abc","status":"running"}' ],
    ) {
        my ( $label, $bytes ) = @$case;
        my ( $m, $cols, $loop ) = $make5->( 'c574clean', $bytes );
        my ( $r, $died );
        capture { $died = !eval { $r = $m->stop_target( scope => 'collector' ); 1 } };
        my ($rc) = $died ? (-1) : run_lifecycle( 'stop', $r, 'collector' );
        my ( $r2, $died2 );
        capture { $died2 = !eval { $r2 = $m->stop_target( scope => 'collector' ); 1 } };
        my ($rc2) = $died2 ? (-1) : run_lifecycle( 'stop', $r2, 'collector' );
        ok( !$died && !$died2 && $rc == 0 && $rc2 == 0
            && ( status_of( $r, 'c574clean' ) // '' ) !~ /left standing|failed/,
            "control: $label rc0 twice, no latch, no survivor invented" );
    }
    # UNKNOWN RECORD BEHIND A PIDFILE / IN THE RUNNER
    # (hostile f3175aa8): the one judge landed in
    # RuntimeManager's fallback and supervisor tail only.
    # running_loops runs FIRST in _collector_stop_targets
    # and _cleanup_loop_files deletes loop.json with a
    # dead, zero or reaped pidfile before the judge ever
    # sees it - torn, empty and [] alike, quiet rc0, the
    # exact silent delete the supervisor running check was
    # fixed for. And stop_loop's 479 entry judge only
    # refuses what loop_state dies on: a truthy non-hash
    # ([]/"x") reads readable, workers read empty, holder
    # undef, so a direct stop marks stopped and cleans the
    # unknown record away - _stop_loop_failures, rollback
    # and UpdateManager all read success, and a proven
    # loop behind [] would be killed with its recorded
    # workers never listed. One contract: an unknown
    # record is judged before any cleanup or signal, on
    # every road; stop_loop dies in substance as torn
    # already does. Dead readable controls stand above.
    my $pidfile5 = sub {
        my ( $paths, $name, $bytes ) = @_;
        my $pf = File::Spec->catfile( $paths->collectors_root, "$name.pid" );
        File::Path::make_path( $paths->collectors_root );
        open my $fh, '>', $pf or die $!; print {$fh} $bytes; close $fh;
        return $pf;
    };
    # Bounded death premise: gone, or a zombie awaiting
    # reap. kill 0 alone reads a zombie live.
    my $wait_dead5 = sub {
        my ($pid) = @_;
        for ( 1 .. 100 ) {
            return 1 if !kill( 0, $pid );
            if ( open my $fh, '<', "/proc/$pid/stat" ) {
                my $stat = <$fh>; close $fh;
                return 1 if ( $stat // '' ) =~ /\) Z /;
            }
            elsif ( $^O ne 'MSWin32' ) {
                my $state = qx(ps -o state= -p $pid 2>/dev/null);
                return 1 if $state =~ /Z/;
            }
            select undef, undef, undef, 0.1;
        }
        return 0;
    };
    my $cell6 = sub {
        my ( $label, $name, $bytes, $pidbytes, $drive, $scope ) = @_;
        my ( $m, $cols, $loop, $paths ) = $make5->( $name, $bytes );
        $pidfile5->( $paths, $name, $pidbytes );
        my ( $r, $died, $err ) = ( undef, 0, '' );
        capture { $died = !eval { $r = $drive->($m); 1 }; $err = $@ // '' };
        my $ok = $kept5->( $cols, $loop, $name, $bytes );
        $ok &&= !@{ $m->{starts} } if ( $scope // '' ) eq 'restart';
        if ($died) { $ok &&= $die_ok->($err) }
        else {
            my ($rc) = run_lifecycle(
                ( $scope // '' ) eq 'restart' ? 'restart' : 'stop', $r,
                $label =~ /all stop/ ? () : ('collector') );
            $ok &&= ( status_of( $r, $name ) // '' ) =~ /\A(?:left standing|failed)\z/
              && rc_failure($rc);
        }
        ok( $ok, "$label: qualified die or failure row rc 1..255, record byte-identical, never cleaned before the judge" );
    };
    $cell6->( 'torn configured behind a dead pidfile', 'c574clean', $torn, $dead5,
        sub { $_[0]->stop_target( scope => 'collector' ) } );
    $cell6->( 'array orphan behind a dead pidfile', 'c574torn', '[]', $dead5,
        sub { $_[0]->stop_target( scope => 'collector' ) } );
    $cell6->( 'empty configured all stop behind a dead pidfile', 'c574clean', '', $dead5,
        sub { $_[0]->stop_target( scope => 'all' ) } );
    $cell6->( 'array configured named behind a zero pidfile', 'c574clean', '[]', '0',
        sub { $_[0]->stop_target( scope => 'collector', name => 'c574clean' ) } );
    $cell6->( 'torn configured behind a torn pidfile', 'c574clean', $torn, 'abc',
        sub { $_[0]->stop_target( scope => 'collector' ) } );
    $cell6->( 'array restart behind a dead pidfile', 'c574clean', '[]', $dead5,
        sub { $_[0]->restart_target( scope => 'collector' ) }, 'restart' );
    if ( $^O ne 'MSWin32' ) {
        # Own unreaped child: running_loops reaps it and
        # cleans on its own line, before any judge.
        my $zombie = $spawn5->(); kill 'KILL', $zombie;
        ok( $wait_dead5->($zombie),
            'premise: reaped holder really zombie or dead before the drive, never green for the wrong reason' );
        $cell6->( 'array configured behind a reaped pidfile', 'c574clean', '[]',
            $zombie, sub { $_[0]->stop_target( scope => 'collector' ) } );
    }
    # Direct runner roads: stop_loop itself, and the
    # failure collector that trusts it.
    for my $case (
        [ 'array no pidfile', '[]', undef ],
        [ 'string no pidfile', '"x"', undef ],
        [ 'array live pidfile', '[]', $live5 ],
        [ 'array dead pidfile', '[]', $dead5 ],
    ) {
        my ( $label, $bytes, $pidbytes ) = @$case;
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', $bytes );
        $pidfile5->( $paths, 'c574clean', $pidbytes ) if defined $pidbytes;
        my ( $died, $err ) = ( 0, '' );
        capture { $died = !eval { $m->{runner}->stop_loop('c574clean'); 1 }; $err = $@ // '' };
        ok( $died && $die_ok->($err)
            && $kept5->( $cols, $loop, 'c574clean', $bytes ),
            "direct stop_loop $label dies in substance, record and holder retained, never marked stopped" );
    }
    {
        my ( $m, $cols, $loop ) = $make5->( 'c574clean', '[]' );
        my @failures;
        capture { @failures = $m->_stop_loop_failures('c574clean') };
        ok( @failures == 1 && $failures[0] =~ /c574clean/
            && $kept5->( $cols, $loop, 'c574clean', '[]' ),
            'failure collector registers an unknown record by name, never success' );
    }
    {
        # Control: dead readable behind a dead pidfile
        # still cleans and stops rc0 twice, no latch.
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
            qq({"pid":$dead5,"status":"running"}) );
        $pidfile5->( $paths, 'c574clean', $dead5 );
        my @rcs;
        for ( 1, 2 ) {
            my ( $r, $died );
            capture { $died = !eval { $r = $m->stop_target( scope => 'collector' ); 1 } };
            push @rcs, $died ? -1 : ( run_lifecycle( 'stop', $r, 'collector' ) )[0];
        }
        ok( $rcs[0] == 0 && $rcs[1] == 0,
            'control: dead readable behind a dead pidfile rc0 twice, no over-refusal' );
    }
    # RUTH RE-ATTACK 778973c4, Ryan ruling IN both.
    # (1) running_loops ITSELF, direct: every cell above
    # drives stop_target, but the real CLI progress pass
    # calls running_loops FIRST (and UpdateManager listing,
    # the supervisor watchdog and quiesce scan call it too),
    # so a judge only inside stop_target greens the pins
    # while d2 stop collector still deletes the unknown
    # record in the progress pass and stops quiet rc0. The
    # direct seam covers every caller; no caller is shape
    # pinned. Retention only here - the scan completes,
    # status and watchdog need not die; loudness is the
    # stop judge's job. (2) A PROVEN loop behind [] is not
    # exempt (Ryan: no proven exemption): the record is
    # unknown, so its recorded workers are unknown, and
    # killing the proven loop with workers never listed is
    # not stop truth. A fix dying only where the holder is
    # unproven reds below.
    my $scan6 = sub {
        my ( $label, $bytes, $pidbytes ) = @_;
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', $bytes );
        $pidfile5->( $paths, 'c574clean', $pidbytes );
        my ( @listed, $died );
        capture { $died = !eval { @listed = $m->{runner}->running_loops; 1 } };
        ok( !$died
            && !grep( { $_->{name} eq 'c574clean' } @listed )
            && $kept5->( $cols, $loop, 'c574clean', $bytes ),
            "$label: scan completes, unknown record byte-identical retained, never listed proven running, never cleaned" );
    };
    $scan6->( 'direct running_loops array behind a dead pidfile', '[]', $dead5 );
    $scan6->( 'direct running_loops torn behind a dead pidfile', $torn, $dead5 );
    if ( $^O ne 'MSWin32' ) {
        my $zombie2 = $spawn5->(); kill 'KILL', $zombie2;
        ok( $wait_dead5->($zombie2),
            'premise: scan reaped holder really zombie or dead before the drive' );
        $scan6->( 'direct running_loops array behind a reaped pidfile', '[]', $zombie2 );
    }
    # Proven holder: this runtime's own channels, both -
    # initial environ naming the loop and runtime, and the
    # launch argv naming the loop with the runtime key
    # (the Windows channel). The premise is judged by the
    # runner's own identity gate, bounded, so a leg where
    # no channel proves it reds loudly, never passes quiet.
    my $spawn_proven5 = sub {
        my ( $m, $name ) = @_;
        $name //= 'c574clean';
        my $key = $m->{runner}->_runtime_state_key;
        my @cmd = ( $^X, $sleeper5, 'collector-loop-foreground',
            '--name', $name, '--runtime', $key );
        my ( $fh, $pid );
        {
            local $ENV{DEVELOPER_DASHBOARD_LOOP_NAME}    = $name;
            local $ENV{DEVELOPER_DASHBOARD_LOOP_RUNTIME} = $key;
            if ( $^O eq 'MSWin32' ) { $pid = system( 1, @cmd ) }
            else { $pid = open $fh, '-|', @cmd }
        }
        push @kids5, [ $pid, $fh ];
        my $proven = 0;
        for ( 1 .. 100 ) {
            $proven = eval { $m->{runner}->_is_managed_loop( $pid, $name ) } ? 1 : 0;
            last if $proven;
            select undef, undef, undef, 0.1;
        }
        return ( $pid, $proven );
    };
    {
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', '[]' );
        my ( $pid, $proven ) = $spawn_proven5->($m);
        $pidfile5->( $paths, 'c574clean', $pid );
        ok( $proven && kill( 0, $pid ),
            'premise: holder proven this loop by the runner identity gate, record unknown' );
        my ( $died, $err ) = ( 0, '' );
        capture { $died = !eval { $m->{runner}->stop_loop('c574clean'); 1 }; $err = $@ // '' };
        ok( $died && $die_ok->($err) && kill( 0, $pid )
            && $kept5->( $cols, $loop, 'c574clean', '[]' ),
            'direct stop_loop proven behind array dies in substance, holder not killed, record byte-identical, no stopped_at or cleanup' );
    }
    {
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', '[]' );
        my ( $pid, $proven ) = $spawn_proven5->($m);
        $pidfile5->( $paths, 'c574clean', $pid );
        my ( $r, $died, $err ) = ( undef, 0, '' );
        capture { $died = !eval { $r = $m->stop_target( scope => 'collector' ); 1 }; $err = $@ // '' };
        my $ok = $proven && kill( 0, $pid )
          && $kept5->( $cols, $loop, 'c574clean', '[]' );
        if ($died) { $ok &&= $die_ok->($err) }
        else {
            my ($rc) = run_lifecycle( 'stop', $r, 'collector' );
            $ok &&= ( status_of( $r, 'c574clean' ) // '' ) =~ /\A(?:left standing|failed)\z/
              && rc_failure($rc);
        }
        ok( $ok,
            'structured stop proven behind array: qualified die or failure row rc 1..255, holder not killed as success, record retained' );
    }
    {
        # Control, no over-refusal: the same proven holder
        # behind a READABLE record still stops normally.
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', undef );
        my ( $pid, $proven ) = $spawn_proven5->($m);
        open my $fh, '>', $loop or die $!;
        print {$fh} qq({"pid":$pid,"status":"running"}); close $fh;
        $pidfile5->( $paths, 'c574clean', $pid );
        my $died;
        capture { $died = !eval { $m->{runner}->stop_loop('c574clean'); 1 } };
        ok( $proven && !$died && $wait_dead5->($pid),
            'control: proven loop behind a readable record still stops, no proven latch' );
    }
    # UPDATE CALLER (hostile b21e909f): retention in
    # running_loops is right, but UpdateManager enumerates
    # its stops from running_loops ONLY, so an unknown
    # record - proven live loop included - is now dropped
    # whole and the update scripts run over a standing
    # loop in quiet success. Before the runner judge a
    # proven torn record at least died in the scan. 479's
    # contract in that very file: a stop not proven stopped
    # dies before any update script. Unknown is not nobody
    # on this road either, pidfile or not; mechanism is the
    # developer's (enumerate unknown records, or judge them
    # before the scripts), status/watchdog retention and
    # 733 start stand unchanged.
    require Developer::Dashboard::UpdateManager;
    require Cwd;
    my $update6 = sub {
        my ( $m, $paths ) = @_;
        my $home = tempdir( CLEANUP => 1 );
        File::Path::make_path( File::Spec->catdir( $home, 'updates' ) );
        my $script = File::Spec->catfile( $home, 'updates', '01-mark.pl' );
        open my $fh, '>', $script or die $!;
        print {$fh} "open my \$o, '>', 'ran.txt' or die \$!; print {\$o} qq(ran\\n); close \$o;\n";
        close $fh;
        my $updater = Developer::Dashboard::UpdateManager->new(
            config => $m->{config}, paths => $paths, runner => $m->{runner},
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ) );
        my $cwd = Cwd::getcwd();
        chdir $home or die $!;
        my ( $died, $err ) = ( 0, '' );
        capture { $died = !eval { $updater->run; 1 }; $err = $@ // '' };
        my $ran = -f File::Spec->catfile( $home, 'ran.txt' ) ? 1 : 0;
        chdir $cwd or die $!;
        return ( $died, $err, $ran );
    };
    {
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', '[]' );
        my ( $pid, $proven ) = $spawn_proven5->($m);
        $pidfile5->( $paths, 'c574clean', $pid );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $proven && $died && $die_ok->($err) && !$ran && kill( 0, $pid )
            && $kept5->( $cols, $loop, 'c574clean', '[]' ),
            'update proven behind array: dies in substance, no script runs over the standing loop, holder and record retained' );
    }
    {
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', '[]' );
        $pidfile5->( $paths, 'c574clean', $dead5 );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $died && $die_ok->($err) && !$ran
            && $kept5->( $cols, $loop, 'c574clean', '[]' ),
            'update unknown behind a dead pidfile: dies in substance, no script, record retained' );
    }
    {
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', $torn );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $died && $die_ok->($err) && !$ran
            && $kept5->( $cols, $loop, 'c574clean', $torn ),
            'update torn record with no pidfile: dies in substance, no script, record retained, never dropped whole' );
    }
    {
        # Control: dead readable, the update still runs.
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
            qq({"pid":$dead5,"status":"running"}) );
        $pidfile5->( $paths, 'c574clean', $dead5 );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( !$died && $ran,
            'control: dead readable record, update script runs, no over-refusal' );
    }
    {
        # ORPHAN (Ruth 3845a818): the cells above are all
        # configured, so a judge over config alone greens
        # them while a collector removed from config, its
        # loop.json standing unknown and its loop proven
        # live, is dropped whole and the scripts run over
        # it in quiet success - the drop the stop road
        # closed by directory discovery. Enumeration must
        # reach the directory, not config alone; mechanism
        # undictated. Mixed in the same cell: a dead
        # readable configured collector stands beside it,
        # so clean-plus-unknown is covered too. The clean
        # collector's fate is not dictated (die may come
        # before or after its stop); no script may run.
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
            qq({"pid":$dead5,"status":"running"}) );
        $pidfile5->( $paths, 'c574clean', $dead5 );
        $cols->update_status( 'c574orphan',
            sub { +{ running=>1, active_runs=>1 } } );
        my $odir = $paths->collector_dir('c574orphan');
        File::Path::make_path($odir);
        my $oloop = File::Spec->catfile( $odir, 'loop.json' );
        open my $ofh, '>', $oloop or die $!; print {$ofh} '[]'; close $ofh;
        my ( $pid, $proven ) = $spawn_proven5->( $m, 'c574orphan' );
        $pidfile5->( $paths, 'c574orphan', $pid );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $proven && $died && $die_ok->($err) && !$ran && kill( 0, $pid )
            && $kept5->( $cols, $oloop, 'c574orphan', '[]' ),
            'update orphan proven behind array beside dead configured: dies in substance before any script, holder not killed, record byte-identical, never dropped by config alone' );
    }
    {
        # DIRECTORY-ONLY ORPHAN (Ruth 5f6ba8a1): the orphan
        # above carries a pidfile, and running_loops
        # enumerates *.pid only, so a judge over configured
        # plus pidfile names greens every cell here while an
        # orphan whose pidfile is gone, only its loop.json
        # directory standing torn, is dropped whole and the
        # update scripts run over it in quiet success. The
        # stop road already directory-discovers pidfile OR
        # loop.json. Enumeration must reach loop.json
        # directories, not config or pidfiles alone;
        # mechanism undictated. Dead readable configured
        # beside it, clean fate undictated, no script.
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
            qq({"pid":$dead5,"status":"running"}) );
        $pidfile5->( $paths, 'c574clean', $dead5 );
        $cols->update_status( 'c574orphan',
            sub { +{ running=>1, active_runs=>1 } } );
        my $odir = $paths->collector_dir('c574orphan');
        File::Path::make_path($odir);
        my $oloop = File::Spec->catfile( $odir, 'loop.json' );
        open my $ofh, '>', $oloop or die $!; print {$ofh} $torn; close $ofh;
        my $premise = -f $oloop
          && !-e File::Spec->catfile( $paths->collectors_root, 'c574orphan.pid' );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $premise && $died && $die_ok->($err) && !$ran
            && $kept5->( $cols, $oloop, 'c574orphan', $torn ),
            'update orphan torn with no pidfile beside dead configured: dies in substance before any script, record byte-identical, running unchanged, never dropped by config or pidfiles alone' );
    }
    # READABLE LIVE ON THE UPDATE ROAD (Ruth 45a4022f,
    # Ryan IN whole; Faye census sources x callers). Every
    # update cell above is torn/[] or dead, so an unknown
    # judge over config+pidfile+loop.json directories
    # greens them while _running_collectors still lists
    # proven pidfile loops only: a readable live unproven
    # holder (pidfile or not, configured or orphan), a dead
    # loop whose record names a live worker, and a proven
    # loop with no pidfile are all dropped whole and the
    # scripts run over them in quiet success. 479 in that
    # file: a stop not proven stopped dies before any
    # script. Unproven is never signalled to make the
    # update pass - holder/worker standing, record
    # byte-identical. Note the worker cell is deliberately
    # stronger than stop_loop's reuse skip: a live pid the
    # record names as a worker is not nobody to an update
    # about to run scripts, and running_loops cleaning a
    # dead readable record first must not delete the
    # evidence before the judge. This closes source x
    # contents in-runtime: unknown / readable live holder /
    # live recorded worker / proven / dead, over config,
    # pidfiles and loop.json directories. status.json alone
    # names no holder; housekeeper 736, watchdog/quiesce
    # 733, listing display and menu 551 are not this gate.
    my $die_live = sub { $_[0] =~ /unproven|not proven stopped|left standing|still (?:running|standing|alive)|holder|worker|record|live (?:loop|collector|holder|worker|pid)/i };
    {
        my $holder = $spawn5->();
        my $bytes = qq({"pid":$holder,"status":"running"});
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', $bytes );
        $pidfile5->( $paths, 'c574clean', $holder );
        my $premise = kill( 0, $holder )
          && !$m->{runner}->_is_managed_loop( $holder, 'c574clean' );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $premise && $died && $die_live->($err) && !$ran && kill( 0, $holder )
            && $kept5->( $cols, $loop, 'c574clean', $bytes ),
            'update readable live unproven configured with pidfile: dies in substance before any script, holder not killed, record byte-identical' );
    }
    {
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
            qq({"pid":$dead5,"status":"running"}) );
        $pidfile5->( $paths, 'c574clean', $dead5 );
        my $holder = $spawn5->();
        my $bytes = qq({"pid":$holder,"status":"running"});
        $cols->update_status( 'c574orphan',
            sub { +{ running=>1, active_runs=>1 } } );
        my $odir = $paths->collector_dir('c574orphan');
        File::Path::make_path($odir);
        my $oloop = File::Spec->catfile( $odir, 'loop.json' );
        open my $ofh, '>', $oloop or die $!; print {$ofh} $bytes; close $ofh;
        my $premise = kill( 0, $holder ) && -f $oloop
          && !-e File::Spec->catfile( $paths->collectors_root, 'c574orphan.pid' )
          && !$m->{runner}->_is_managed_loop( $holder, 'c574orphan' );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $premise && $died && $die_live->($err) && !$ran && kill( 0, $holder )
            && $kept5->( $cols, $oloop, 'c574orphan', $bytes ),
            'update readable live unproven orphan no pidfile beside dead configured: dies in substance before any script, holder not killed, record byte-identical, never dropped whole' );
    }
    {
        my $worker = $spawn5->();
        my $bytes = qq({"pid":$dead5,"status":"running","active_worker_pids":[$worker]});
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', $bytes );
        $pidfile5->( $paths, 'c574clean', $dead5 );
        my $premise = kill( 0, $worker ) && !kill( 0, $dead5 );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $premise && $died && $die_live->($err) && !$ran && kill( 0, $worker )
            && $kept5->( $cols, $loop, 'c574clean', $bytes ),
            'update dead loop with a live recorded worker: dies in substance before any script, worker not killed unproven, record byte-identical, never cleaned before the judge' );
    }
    {
        # Proven readable, no pidfile: the one shape a fix
        # may legitimately STOP instead of refusing, so the
        # mechanism is undictated - qualified die with no
        # script and the holder standing, or the holder
        # proven stopped and only then a script. What reds
        # is today: script run over the standing loop in
        # quiet success. Orphan, so no restart of a
        # configured job entangles the verdict.
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
            qq({"pid":$dead5,"status":"running"}) );
        $pidfile5->( $paths, 'c574clean', $dead5 );
        $cols->update_status( 'c574orphan',
            sub { +{ running=>1, active_runs=>1 } } );
        my $odir = $paths->collector_dir('c574orphan');
        File::Path::make_path($odir);
        my ( $pid, $proven ) = $spawn_proven5->( $m, 'c574orphan' );
        my $bytes = qq({"pid":$pid,"status":"running"});
        my $oloop = File::Spec->catfile( $odir, 'loop.json' );
        open my $ofh, '>', $oloop or die $!; print {$ofh} $bytes; close $ofh;
        my $premise = $proven && kill( 0, $pid )
          && !-e File::Spec->catfile( $paths->collectors_root, 'c574orphan.pid' );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        my $ok = $premise && !( $ran && kill( 0, $pid ) );
        if ($died) {
            $ok &&= $die_live->($err) && !$ran && kill( 0, $pid )
              && $kept5->( $cols, $oloop, 'c574orphan', $bytes );
        }
        else { $ok &&= $ran && $wait_dead5->($pid) }
        ok( $ok,
            'update proven readable orphan no pidfile: qualified die before any script, or proven stopped first, never a script over the standing loop' );
    }
    # UPDATE MATRIX, TABLE-DRIVEN (Ruth cbab1a22, Ryan root
    # cause: one cell per named shape is the wrong shape).
    # Status vocabulary derived from lib itself, not assumed:
    # CollectorRunner writes loop.json status running (609,
    # 912), starting (719), error (959, 1191), and
    # _shutdown_loop (3977) stopped or its caller's
    # lifetime-owner-gone (2632); merge writes (997, 3876)
    # carry no status and preserve it. Readers know
    # starting/running/error and exclude only stopped
    # (_live_stop_holder, _loop_record_confirms). 'stopping'
    # is written nowhere: it is the unrecognised row, beside
    # absent and empty. Only stopped is nobody, and a valid
    # live pidfile pid is judged before the state, so stopped
    # behind a live pidfile still claims a holder.
    # Matrix: source (configured, orphan beside dead clean) x
    # presence (loop.json+pidfile, loop.json only, pidfile
    # only, directory only) x contents (unknown, live
    # unproven holder, live recorded worker with dead or
    # absent loop pid, proven, dead) x every non-stopped
    # status. Collapses, by code path: unknown bytes are torn
    # and [] only - _unknown_loop_record is one decoder judge,
    # ref ne HASH, so empty/"x"/0/false/null are that same
    # branch (pinned on stop above); proven status is running
    # plus one error row - marker identity reads no status,
    # only the record-confirm road excludes stopped; dead
    # controls sample statuses, a dead pid claims nobody in
    # _live_stop_holder whatever the string. Mechanism
    # undictated; Ruth's road, _live_stop_holder plus recorded
    # workers regardless of status, closes it as a class.
    # Housekeeper 736, watchdog/quiesce/start 733,
    # supervisor-not-stopped-by-update and menu 551 stand out.
    my @statuses6 = (
        [ running => 'running' ], [ starting => 'starting' ],
        [ error => 'error' ],
        [ 'lifetime-owner-gone' => 'lifetime-owner-gone' ],
        [ absent => undef ], [ 'unrecognised stopping' => 'stopping' ],
        [ empty => '' ],
    );
    my $json6 = sub {
        my (%f) = @_;
        my @p;
        push @p, qq("pid":$f{pid}) if defined $f{pid};
        push @p, qq("status":"$f{status}") if defined $f{status};
        push @p, qq("active_worker_pids":[$f{worker}]) if $f{worker};
        return '{' . join( ',', @p ) . '}';
    };
    # Stage one row: orphan rows stand beside a dead readable
    # configured collector. Returns everything a verdict needs.
    my $stage6 = sub {
        my ( $source, $loop_bytes, $pid_bytes ) = @_;
        my $name = $source eq 'orphan' ? 'c574orphan' : 'c574clean';
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
            $source eq 'orphan' ? qq({"pid":$dead5,"status":"running"}) : undef );
        $pidfile5->( $paths, 'c574clean', $dead5 ) if $source eq 'orphan';
        $cols->update_status( $name, sub { +{ running=>1, active_runs=>1 } } );
        my $dir = $paths->collector_dir($name);
        File::Path::make_path($dir);
        my $target = File::Spec->catfile( $dir, 'loop.json' );
        if ( defined $loop_bytes ) {
            open my $fh, '>', $target or die $!;
            print {$fh} $loop_bytes; close $fh;
        }
        my $pf = File::Spec->catfile( $paths->collectors_root, "$name.pid" );
        $pidfile5->( $paths, $name, $pid_bytes ) if defined $pid_bytes;
        return ( $m, $cols, $paths, $name, $target, $pf );
    };
    my $kept6 = sub {
        my ( $cols, $name, $loop, $loop_bytes, $pf, $pid_bytes ) = @_;
        my $st = $cols->read_status($name) || {};
        return $st->{running} && !$st->{stopped_at}
          && ( !defined $loop_bytes || ( $slurp5->($loop) // "\0" ) eq $loop_bytes )
          && ( !defined $pid_bytes  || ( $slurp5->($pf)   // "\0" ) eq "$pid_bytes" );
    };
    my $die6 = sub { $die_ok->( $_[0] ) || $die_live->( $_[0] ) };
    # Zombie is not alive: kill 0 alone reads an unreaped
    # own child live.
    my $alive6 = sub {
        my ($pid) = @_;
        return 0 if !kill( 0, $pid );
        if ( open my $fh, '<', "/proc/$pid/stat" ) {
            my $stat = <$fh>; close $fh;
            return ( $stat // '' ) =~ /\) Z / ? 0 : 1;
        }
        return 0 if $^O ne 'MSWin32' && !-d '/proc'
          && qx(ps -o state= -p $pid 2>/dev/null) =~ /Z/;
        return 1;
    };
    # One live/unknown row: qualified die before any script,
    # holder or worker not killed unproven, files byte-identical.
    my $row6 = sub {
        my ( $label, $source, $loop_bytes, $pid_bytes, $live ) = @_;
        my ( $m, $cols, $paths, $name, $loop, $pf )
          = $stage6->( $source, $loop_bytes, $pid_bytes );
        my @live = !$live ? () : ref $live eq 'ARRAY' ? @{$live} : ($live);
        my $premise = ( !grep { !$alive6->($_) } @live )
          && ( defined $loop_bytes ? -f $loop : !-e $loop )
          && ( defined $pid_bytes  ? -f $pf   : !-e $pf );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $premise && $died && $die6->($err) && !$ran
            && ( !grep { !$alive6->($_) } @live )
            && $kept6->( $cols, $name, $loop, $loop_bytes, $pf, $pid_bytes ),
            "update matrix $label: qualified die before any script, not killed unproven, files byte-identical" );
    };
    for my $source (qw(configured orphan)) {
        for my $st (@statuses6) {
            my ( $slabel, $status ) = @$st;
            for my $presence (qw(pidfile loop-only)) {
                my $holder = $spawn5->();
                $row6->( "$source live unproven holder $presence status $slabel",
                    $source, $json6->( pid => $holder, status => $status ),
                    $presence eq 'pidfile' ? $holder : undef, $holder );
                my $worker = $spawn5->();
                $row6->( "$source live worker dead loop $presence status $slabel",
                    $source,
                    $json6->( pid => $dead5, status => $status, worker => $worker ),
                    $presence eq 'pidfile' ? $dead5 : undef, $worker );
            }
            my $worker = $spawn5->();
            $row6->( "$source live worker absent loop pid loop-only status $slabel",
                $source, $json6->( status => $status, worker => $worker ),
                undef, $worker );
        }
        for my $bytes ( $torn, '[]' ) {
            my $blabel = $bytes eq '[]' ? 'array' : 'torn';
            $row6->( "$source unknown $blabel dead pidfile", $source, $bytes, $dead5, 0 );
            $row6->( "$source unknown $blabel loop-only",   $source, $bytes, undef,  0 );
        }
        # Pidfile only, no loop.json: a source on its own. Live
        # unproven, and unknown pidfile contents - zero is
        # invalid, never dead; torn or empty names no readable
        # holder and no record proves nobody.
        my $holder = $spawn5->();
        $row6->( "$source pidfile-only live unproven holder",
            $source, undef, $holder, $holder );
        for my $p ( [ zero => '0' ], [ torn => 'abc' ], [ empty => '' ] ) {
            $row6->( "$source pidfile-only $p->[0] pidfile",
                $source, undef, $p->[1], 0 );
        }
        # Stopped behind a valid live pidfile: _live_stop_holder
        # judges the pidfile first, so this claims a holder.
        my $sholder = $spawn5->();
        $row6->( "$source stopped record live pidfile holder", $source,
            $json6->( pid => $sholder, status => 'stopped' ), $sholder, $sholder );
    }
    # Proven rows: the one shape a fix may legitimately stop.
    # Qualified die before any script with the holder standing,
    # or the holder proven stopped and only then a script
    # (a later restart failure is not this verdict).
    for my $case (
        [ configured => 'loop+pidfile', 'running' ],
        [ configured => 'loop-only',    'running' ],
        [ configured => 'pidfile-only', 'running' ],
        [ orphan     => 'loop+pidfile', 'running' ],
        [ orphan     => 'loop-only',    'running' ],
        [ orphan     => 'pidfile-only', 'running' ],
        [ orphan     => 'loop-only',    'error' ],
    ) {
        my ( $source, $presence, $status ) = @$case;
        my ( $m, $cols, $paths, $name, $loop, $pf ) = $stage6->( $source, undef, undef );
        my ( $pid, $proven ) = $spawn_proven5->( $m, $name );
        my $bytes = $presence eq 'pidfile-only' ? undef
          : $json6->( pid => $pid, status => $status );
        if ( defined $bytes ) {
            open my $fh, '>', $loop or die $!; print {$fh} $bytes; close $fh;
        }
        my $pid_bytes = $presence eq 'loop-only' ? undef : $pid;
        $pidfile5->( $paths, $name, $pid_bytes ) if defined $pid_bytes;
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        my $alive = $alive6->($pid);
        # Both branches judged (Ruth c8801701): standing
        # only behind a qualified die with no script, gone
        # only with the script actually run - a dead holder
        # with any die and no script is not a pass. A restart
        # failure after the script is not this verdict.
        ok( $proven
            && ( ( $alive && $died && $die6->($err) && !$ran
                && $kept6->( $cols, $name, $loop, $bytes, $pf, $pid_bytes ) )
              || ( !$alive && $ran ) ),
            "update matrix $source proven $presence status $status: qualified die before any script, or proven stopped first, never a script over the standing loop" );
    }

    # Controls, no over-refusal, no latch: dead, stopped
    # loop-only (ruled nobody), unparseable or zero state pid,
    # directory only. The script runs every time.
    my $control6 = sub {
        my ( $label, $source, $loop_bytes, $pid_bytes, $live ) = @_;
        my ( $m, $cols, $paths, $name, $loop, $pf )
          = $stage6->( $source, $loop_bytes, $pid_bytes );
        # Liveness premise in-cell (Ruth c8801701): a dead
        # sleeper must not make a stopped-live control
        # vacuous, and ruled-nobody is never signalled.
        my $premise = ( !$live || $alive6->($live) )
          && ( defined $loop_bytes ? -f $loop : !-e $loop )
          && ( defined $pid_bytes  ? -f $pf   : !-e $pf );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $premise && !$died && $ran && ( !$live || $alive6->($live) ),
            "control update matrix $label: script runs, no latch, no over-refusal" );
    };
    for my $source (qw(configured orphan)) {
        $control6->( "$source dead loop+pidfile running", $source,
            $json6->( pid => $dead5, status => 'running' ), $dead5 );
        $control6->( "$source dead loop-only absent status", $source,
            $json6->( pid => $dead5 ), undef );
        $control6->( "$source dead worker loop-only error", $source,
            $json6->( pid => $dead5, status => 'error', worker => $dead5 ), undef );
        $control6->( "$source pidfile-only dead", $source, undef, $dead5 );
        $control6->( "$source directory only", $source, undef, undef );
        my $holder = $spawn5->();
        $control6->( "$source stopped live holder loop-only", $source,
            $json6->( pid => $holder, status => 'stopped' ), undef, $holder );
        my $worker = $spawn5->();
        $control6->( "$source stopped live worker loop-only", $source,
            $json6->( pid => $dead5, status => 'stopped', worker => $worker ), undef, $worker );
        $control6->( "$source unparseable state pid", $source,
            '{"pid":"abc","status":"running"}', undef );
        $control6->( "$source zero state pid", $source,
            '{"pid":0,"status":"running"}', undef );
    }
    # PIDFILE x STATE DISAGREEMENTS (Ruth c8801701, Ryan
    # IN whole): every matrix row above makes the pidfile
    # and the state agree, so a pidfile-first shortcut - a
    # valid dead pidfile settles the loop, the state holder
    # never judged - greens the table while the scripts run
    # over a standing unproven loop in quiet success. That
    # is exactly what _live_stop_holder is written for:
    # zero/torn pidfile and dead pidfile never hide live
    # state. This table crosses the axis: pidfile live
    # (unproven or proven), dead, zero, torn, empty, absent
    # against state live unproven, dead, live recorded
    # worker, stopped, unknown and proven, both sources on
    # the readable core and the orphan dead-pidfile beside
    # live state named by the probe. Each file is judged on
    # its own: an invalid pidfile is an unknown holder
    # whatever the state says, a dead file settles only
    # itself, and no live pid either file names - holder or
    # recorded worker - is scripted over. Collapses by code
    # path: status is running here, plus the probe's absent
    # row, because status is read in one place (only stopped
    # excluded) and every non-stopped status is already
    # crossed with agreeing files above; absent pidfile is
    # the loop-only column above, repeated only for proven
    # plus worker; unknown bytes torn/[] as before.
    # Mechanism undictated - judging every live pid both
    # files name, recorded workers included, closes it as
    # a class; _live_stop_holder alone returns only the
    # first live pid, so a proven pidfile beside a live
    # unproven state still needs the state pid judged.
    my %pid_bytes6 = ( dead => $dead5, zero => '0',
        torn => 'abc', empty => '' );
    for my $source (qw(configured orphan)) {
        for my $kind (qw(dead zero torn empty)) {
            my $holder = $spawn5->();
            $row6->( "$source live unproven state $kind pidfile", $source,
                $json6->( pid => $holder, status => 'running' ),
                $pid_bytes6{$kind}, $holder );
        }
        my $absent = $spawn5->();
        $row6->( "$source live unproven state absent status dead pidfile",
            $source, $json6->( pid => $absent ), $dead5, $absent );
        # Two different live unproven pids, one per file:
        # neither settles the other, neither is signalled.
        my ( $state_pid, $file_pid ) = ( $spawn5->(), $spawn5->() );
        $row6->( "$source live unproven state live unproven pidfile different pids",
            $source, $json6->( pid => $state_pid, status => 'running' ),
            $file_pid, [ $state_pid, $file_pid ] );
        my $file_only = $spawn5->();
        $row6->( "$source dead state live unproven pidfile", $source,
            $json6->( pid => $dead5, status => 'running' ),
            $file_only, $file_only );
        for my $kind (qw(zero torn empty)) {
            $row6->( "$source dead state $kind pidfile", $source,
                $json6->( pid => $dead5, status => 'running' ),
                $pid_bytes6{$kind}, 0 );
        }
        # Dead plus dead is the control above; stopped
        # behind a dead pidfile is nobody twice over.
        $control6->( "$source stopped state dead pidfile", $source,
            $json6->( pid => $dead5, status => 'stopped' ), $dead5 );
    }
    # Live recorded worker against a disagreeing pidfile,
    # stopped and unknown against an invalid or live one:
    # the worker rows above carry a dead or absent pidfile
    # only, and a judge that reads the pidfile first must
    # still reach the record's workers.
    for my $case (
        [ configured => 'live worker live unproven pidfile', 'live' ],
        [ configured => 'live worker zero pidfile',          'zero' ],
        [ configured => 'live worker torn pidfile',          'torn' ],
        [ orphan     => 'live worker zero pidfile',          'zero' ],
        [ orphan     => 'live worker dead pidfile absent status', 'dead-absent' ],
    ) {
        my ( $source, $label, $kind ) = @$case;
        my $worker = $spawn5->();
        my $file_pid = $kind eq 'live' ? $spawn5->() : 0;
        $row6->( "$source $label", $source,
            $json6->( pid => $dead5, worker => $worker,
                $kind eq 'dead-absent' ? () : ( status => 'running' ) ),
            $kind eq 'live' ? $file_pid
              : $kind eq 'dead-absent' ? $dead5 : $pid_bytes6{$kind},
            $file_pid ? [ $worker, $file_pid ] : $worker );
    }
    for my $case (
        [ 'stopped state zero pidfile',   $json6->( pid => $dead5, status => 'stopped' ), '0',   0 ],
        [ 'stopped state torn pidfile',   $json6->( pid => $dead5, status => 'stopped' ), 'abc', 0 ],
        [ 'unknown torn zero pidfile',    $torn, '0', 0 ],
        [ 'unknown array torn pidfile',   '[]',  'abc', 0 ],
    ) {
        $row6->( "configured $case->[0]", 'configured',
            $case->[1], $case->[2], $case->[3] );
    }
    {
        my $holder = $spawn5->();
        $row6->( 'orphan unknown array live unproven pidfile', 'orphan',
            '[]', $holder, $holder );
    }
    # Proven crosses. A live recorded worker beside a
    # proven loop is not swept away by listing the loop:
    # qualified die before any script with the worker
    # standing, or loop and worker both proven gone and
    # only then a script - mechanism undictated, a script
    # over either reds. A proven holder one file names
    # while the other is dead or invalid may be stopped or
    # refused the same way. An unproven live pid in either
    # file is a die however proven the other file is.
    my $proven6 = sub {
        my ( $label, $source, %o ) = @_;
        my ( $m, $cols, $paths, $name, $loop, $pf )
          = $stage6->( $source, undef, undef );
        my ( $pid, $proven ) = $spawn_proven5->( $m, $name );
        my $other = ( $o{state} eq 'unproven' || $o{pidfile} eq 'unproven' )
          ? $spawn5->() : 0;
        my $worker = $o{worker} ? $spawn5->() : 0;
        my $bytes = $json6->(
            pid => $o{state} eq 'proven' ? $pid
              : $o{state} eq 'unproven' ? $other : $dead5,
            status => 'running',
            $worker ? ( worker => $worker ) : () );
        open my $fh, '>', $loop or die $!; print {$fh} $bytes; close $fh;
        my $pid_bytes = $o{pidfile} eq 'proven' ? $pid
          : $o{pidfile} eq 'unproven' ? $other
          : $o{pidfile} eq 'absent'   ? undef
          :                             $pid_bytes6{ $o{pidfile} };
        $pidfile5->( $paths, $name, $pid_bytes ) if defined $pid_bytes;
        my $premise = $proven && $alive6->($pid)
          && ( !$other || ( $alive6->($other)
                && !$m->{runner}->_is_managed_loop( $other, $name ) ) )
          && ( !$worker || $alive6->($worker) );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        my $kept = $kept6->( $cols, $name, $loop, $bytes, $pf, $pid_bytes );
        my $ok;
        if ( $o{verdict} eq 'die-kept' ) {
            $ok = $died && $die6->($err) && !$ran && $kept
              && $alive6->($pid) && $alive6->($other);
        }
        elsif ( $o{verdict} eq 'die-other' ) {
            # The proven loop may stand or be stopped first;
            # the unproven pid is never signalled and no
            # script runs over it.
            $ok = $died && $die6->($err) && !$ran && $alive6->($other);
        }
        elsif ($worker) {
            $ok = ( $died && $die6->($err) && !$ran && $alive6->($worker)
                    && ( !$alive6->($pid) || $kept ) )
              || ( $ran && !$alive6->($pid) && !$alive6->($worker) );
        }
        else {
            $ok = ( $alive6->($pid) && $died && $die6->($err) && !$ran && $kept )
              || ( !$alive6->($pid) && $ran );
        }
        ok( $premise && $ok,
            "update matrix $label: qualified die before any script, or every live pid proven gone first, never a script over a standing loop or worker" );
    };
    for my $source (qw(configured orphan)) {
        for my $pf (qw(proven absent)) {
            $proven6->( "$source proven loop live worker $pf pidfile",
                $source, state => 'proven', pidfile => $pf,
                worker => 1, verdict => 'undictated' );
        }
        $proven6->( "$source proven state live unproven pidfile",
            $source, state => 'proven', pidfile => 'unproven',
            verdict => 'die-kept' );
        $proven6->( "$source live unproven state proven pidfile",
            $source, state => 'unproven', pidfile => 'proven',
            verdict => 'die-other' );
        $proven6->( "$source dead state proven pidfile",
            $source, state => 'dead', pidfile => 'proven',
            verdict => 'undictated' );
    }
    for my $case (
        [ orphan     => 'proven loop live worker dead pidfile', 'proven', 'dead', 1 ],
        [ orphan     => 'proven loop live worker zero pidfile', 'proven', 'zero', 1 ],
        [ configured => 'proven loop live worker torn pidfile', 'proven', 'torn', 1 ],
        [ orphan     => 'dead state live worker proven pidfile', 'dead', 'proven', 1 ],
        [ orphan     => 'proven state dead pidfile', 'proven', 'dead', 0 ],
        [ orphan     => 'proven state zero pidfile', 'proven', 'zero', 0 ],
        [ configured => 'proven state torn pidfile', 'proven', 'torn', 0 ],
    ) {
        my ( $source, $label, $state, $pf, $worker ) = @$case;
        $proven6->( "$source $label", $source, state => $state,
            pidfile => $pf, worker => $worker, verdict => 'undictated' );
    }
    # HOSTILE 6d21c9f1: dotted collector names are legal
    # (st.name stands in t/100), so a collector named
    # c574x.pid has directory c574x.pid/ and pidfile
    # c574x.pid.pid. Both enumerators test the .pid suffix
    # FIRST, so a directory-only orphan of that name is
    # read as collector c574x and its loop.json is never
    # judged: update scripts run over its live loop in
    # quiet success, and the stop fallback drops it the
    # same way. Enumeration must judge a standing
    # loop.json directory whatever its name ends in;
    # mechanism undictated.
    my $dotpid6 = sub {
        my ($bytes) = @_;
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
            qq({"pid":$dead5,"status":"running"}) );
        $pidfile5->( $paths, 'c574clean', $dead5 );
        $cols->update_status( 'c574x.pid', sub { +{ running=>1, active_runs=>1 } } );
        my $odir = $paths->collector_dir('c574x.pid');
        File::Path::make_path($odir);
        my $oloop = File::Spec->catfile( $odir, 'loop.json' );
        open my $fh, '>', $oloop or die $!; print {$fh} $bytes; close $fh;
        my $premise = -f $oloop
          && !-e File::Spec->catfile( $paths->collectors_root, 'c574x.pid.pid' );
        return ( $m, $cols, $oloop, $paths, $premise );
    };
    {
        my $bytes = qq({"pid":$live5,"status":"running"});
        my ( $m, $cols, $oloop, $paths, $premise ) = $dotpid6->($bytes);
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $premise && kill( 0, $live5 ) && $died && $die_ok->($err) && !$ran
            && $kept5->( $cols, $oloop, 'c574x.pid', $bytes ),
            'update .pid-named orphan live directory-only: dies in substance, no script over the standing loop, record retained' );
    }
    {
        my ( $m, $cols, $oloop, $paths, $premise ) = $dotpid6->($torn);
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $premise && $died && $die_ok->($err) && !$ran
            && $kept5->( $cols, $oloop, 'c574x.pid', $torn ),
            'update .pid-named orphan torn directory-only: dies in substance, no script, record byte-identical' );
    }
    {
        my $bytes = qq({"pid":$live5,"status":"running"});
        my ( $m, $cols, $oloop, $paths, $premise ) = $dotpid6->($bytes);
        my ( $r, $died, $err ) = ( undef, 0, '' );
        capture { $died = !eval { $r = $m->stop_target( scope => 'collector' ); 1 };
                  $err = $@ // '' };
        my $ok = $premise && $kept5->( $cols, $oloop, 'c574x.pid', $bytes );
        if ($died) { $ok &&= $die_ok->($err) }
        else {
            my ($rc) = run_lifecycle( 'stop', $r, 'collector' );
            $ok &&= ( status_of( $r, 'c574x.pid' ) // '' ) eq 'left standing'
              && rc_failure($rc);
        }
        ok( $ok,
            'stop .pid-named orphan live directory-only: left standing by name with rc 1..255 or qualified die, never dropped whole' );
    }
    {
        my ( $m, $cols, $oloop, $paths, $premise ) =
          $dotpid6->( qq({"pid":$dead5,"status":"running"}) );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        my ( $died2, $err2, $ran2 ) = $update6->( $m, $paths );
        ok( $premise && !$died && $ran && !$died2 && $ran2,
            'control: dead .pid-named orphan, update runs twice, no latch' );
    }
    # OPENDIR FAILURE (Ruth 97c5e8c3): collectors_root
    # ensures the directory, but other-owner/DACL deny, FD
    # exhaustion or a deletion race after ensure can still
    # make opendir fail where the root stands. loops_for_update
    # read that as no names at all - silent empty, scripts
    # over a standing torn orphan. A root that cannot be
    # read names nobody and proves nobody stopped: the
    # update must die qualified before any script.
    # Mechanism undictated. Fault injection is the t/450
    # CORE::GLOBAL::opendir override at the head of this
    # file, keyed by the exact root path; hits are asserted
    # in-cell, so a leg where the injection cannot take
    # effect reds here rather than skipping quietly.
    my $root_orphan6 = sub {
        my ($bytes) = @_;
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
            qq({"pid":$dead5,"status":"running"}) );
        $pidfile5->( $paths, 'c574clean', $dead5 );
        $cols->update_status( 'c574orphan', sub { +{ running=>1, active_runs=>1 } } );
        my $odir = $paths->collector_dir('c574orphan');
        File::Path::make_path($odir);
        my $oloop = File::Spec->catfile( $odir, 'loop.json' );
        open my $fh, '>', $oloop or die $!; print {$fh} $bytes; close $fh;
        return ( $m, $cols, $oloop, $paths, -f $oloop ? 1 : 0 );
    };
    # Fresh runner and manager over the same home, so no
    # caching in the visible premise can carry a verdict
    # into a faulted or denied run (Ruth minor, 44e97ac1).
    my $fresh6 = sub {
        my ( $paths, $cols ) = @_;
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => $cols, paths => $paths,
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ) );
        return bless { paths=>$paths, runner=>$runner, collectors=>$cols,
            config=>Test::I574::SupConfig->new, starts=>[] },
          'Test::I574::SupManager';
    };
    {
        my ( $m, $cols, $oloop, $paths, $premise ) = $root_orphan6->($torn);
        my $root = $paths->collectors_root;
        # Premise, visible: the standing torn orphan dies.
        my ( $vdied, $verr, $vran ) = $update6->( $m, $paths );
        $premise &&= $vdied && $die_ok->($verr) && !$vran;
        # Same home, same record, only the root unreadable.
        $I574_FAIL_OPENDIR{$root} = 1;
        my ( $died, $err, $ran ) = $update6->( $fresh6->( $paths, $cols ), $paths );
        delete $I574_FAIL_OPENDIR{$root};
        my $hits = $I574_OPENDIR_HITS{$root} || 0;
        my $named = index( $err, $root ) >= 0
          || $err =~ /collector|record/i;
        ok( $premise && $hits >= 1 && $died && $named && !$ran
            && $kept5->( $cols, $oloop, 'c574orphan', $torn ),
            'update collectors root opendir failure: dies qualified naming the root or record, no script over the standing torn orphan, record retained, never silent empty' )
          or diag "opendir hits=$hits died=$died ran=$ran err=$err";
    }
    {
        my ( $m, $cols, $oloop, $paths, $premise ) =
          $root_orphan6->( qq({"pid":$dead5,"status":"running"}) );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( $premise && !$died && $ran,
            'control: unfaulted dead orphan beside dead clean, update script runs, no latch from the opendir judge' );
    }
    # UNREADABLE COLLECTOR DIRECTORY (Ruth 44e97ac1): the
    # root-opendir judge cannot cover this - the root reads
    # fine. Both enumerators admit a directory orphan only
    # on -f <root>/<entry>/loop.json, so a collector
    # directory the process cannot traverse (other-owner
    # 700 inside an own root, DACL deny) makes -f false
    # with EACCES and drops the entry whole: update scripts
    # over the standing torn orphan, stop fallback the same
    # drop. A directory that stands and cannot be judged is
    # an unknown holder, never nobody; a directory with no
    # loop.json at all (ENOENT) claims nobody, which the
    # control below holds against refuse-every-directory.
    # Mechanism undictated. chmod does not deny euid 0 or
    # MSWin32, so the four denied cells are a named skip
    # there - never a pass; the deciding leg is non-root
    # POSIX, where the denied -f premise is asserted
    # in-cell so a leg where the denial cannot take effect
    # reds rather than passing quiet.
    my $denied_ok = sub { $_[0] =~ /c574orphan|torn|unreadable|cannot|record|unknown|invalid|permission|denied|access/i };
    SKIP: {
        skip 'unreadable collector directory: chmod does not deny euid 0 or MSWin32, deciding leg is non-root POSIX, skip is never a pass', 4
          if $^O eq 'MSWin32' || $> == 0;
        {
            my ( $m, $cols, $oloop, $paths, $premise ) = $root_orphan6->($torn);
            my $odir = $paths->collector_dir('c574orphan');
            my ( $vdied, $verr, $vran ) = $update6->( $m, $paths );
            $premise &&= $vdied && $die_ok->($verr) && !$vran;
            chmod 0000, $odir or die "chmod $odir: $!";
            my $denied = !-f $oloop && $!{EACCES} ? 1 : 0;
            my ( $died, $err, $ran ) = $update6->( $fresh6->( $paths, $cols ), $paths );
            chmod 0700, $odir;
            ok( $premise && $denied && $died && $denied_ok->($err) && !$ran
                && $kept5->( $cols, $oloop, 'c574orphan', $torn ),
                'update unreadable collector directory: dies qualified before any script over the standing torn orphan, record retained after chmod back, never dropped on -f' )
              or diag "premise=$premise denied=$denied died=$died ran=$ran err=$err";
        }
        {
            my ( $m, $cols, $oloop, $paths, $premise ) = $root_orphan6->($torn);
            my $odir = $paths->collector_dir('c574orphan');
            my $drive = sub {
                my ($mgr) = @_;
                my ( $r, $died, $err ) = ( undef, 0, '' );
                capture { $died = !eval { $r = $mgr->stop_target( scope => 'collector' ); 1 };
                          $err = $@ // '' };
                return ( $r, $died, $err );
            };
            my ( undef, $vdied, $verr ) = $drive->($m);
            $premise &&= $vdied && $die_ok->($verr);
            chmod 0000, $odir or die "chmod $odir: $!";
            my $denied = !-f $oloop && $!{EACCES} ? 1 : 0;
            my ( $r, $died, $err ) = $drive->( $fresh6->( $paths, $cols ) );
            chmod 0700, $odir;
            my $ok = $premise && $denied
              && $kept5->( $cols, $oloop, 'c574orphan', $torn );
            if ($died) { $ok &&= $denied_ok->($err) }
            else {
                my ($rc) = $r ? run_lifecycle( 'stop', $r, 'collector' ) : (0);
                $ok &&= $r && ( status_of( $r, 'c574orphan' ) // '' ) eq 'left standing'
                  && rc_failure($rc);
            }
            ok( $ok,
                'stop unreadable collector directory: qualified die or left standing by name with rc 1..255, record retained after chmod back, never dropped whole by the fallback -f' )
              or diag "premise=$premise denied=$denied died=$died err=$err";
        }
        # NAMED AND DIRECT ROADS (Ruth b87fb128): the two
        # cells above are unfiltered, so a judge seated in
        # the enumerators only greens them while named
        # stop (fallback returns wanted keys, enumeration
        # never runs) reads the denied orphan as not
        # running rc0, and direct stop_loop reads !-f
        # EACCES as absent and returns quiet success its
        # callers take as stopped. Torn named/direct were
        # pinned in earlier rounds for exactly this seat;
        # denied meets the same bar. Mechanism undictated,
        # but an enumerator-only fix reds here.
        {
            my ( $m, $cols, $oloop, $paths, $premise ) = $root_orphan6->($torn);
            my $odir = $paths->collector_dir('c574orphan');
            my $drive = sub {
                my ($mgr) = @_;
                my ( $r, $died, $err ) = ( undef, 0, '' );
                capture { $died = !eval { $r = $mgr->stop_target( scope => 'collector', name => 'c574orphan' ); 1 };
                          $err = $@ // '' };
                return ( $r, $died, $err );
            };
            my $judged = sub {
                my ( $r, $died, $err ) = @_;
                return $denied_ok->($err) ? 1 : 0 if $died;
                return 0 if !$r;
                my ($rc) = run_lifecycle( 'stop', $r, 'collector' );
                return ( status_of( $r, 'c574orphan' ) // '' ) eq 'left standing'
                  && rc_failure($rc) ? 1 : 0;
            };
            $premise &&= $judged->( $drive->($m) );
            chmod 0000, $odir or die "chmod $odir: $!";
            my $denied = !-f $oloop && $!{EACCES} ? 1 : 0;
            my ( $r, $died, $err ) = $drive->( $fresh6->( $paths, $cols ) );
            chmod 0700, $odir;
            ok( $premise && $denied && $judged->( $r, $died, $err )
                && $kept5->( $cols, $oloop, 'c574orphan', $torn ),
                'named stop unreadable collector directory orphan: qualified die or left standing by name with rc 1..255, record retained after chmod back, never not-running rc0 past the enumerators' )
              or diag "premise=$premise denied=$denied died=$died err=$err";
        }
        {
            my ( $m, $cols, $oloop, $paths, $premise ) = $root_orphan6->($torn);
            my $odir = $paths->collector_dir('c574orphan');
            my $drive = sub {
                my ($runner) = @_;
                my ( $died, $err ) = ( 0, '' );
                capture { $died = !eval { $runner->stop_loop('c574orphan'); 1 };
                          $err = $@ // '' };
                return ( $died, $err );
            };
            my ( $vdied, $verr ) = $drive->( $m->{runner} );
            $premise &&= $vdied && $die_ok->($verr);
            chmod 0000, $odir or die "chmod $odir: $!";
            my $denied = !-f $oloop && $!{EACCES} ? 1 : 0;
            my ( $died, $err ) = $drive->( $fresh6->( $paths, $cols )->{runner} );
            chmod 0700, $odir;
            ok( $premise && $denied && $died && $denied_ok->($err)
                && $kept5->( $cols, $oloop, 'c574orphan', $torn ),
                'direct stop_loop unreadable collector directory: qualified die, record retained after chmod back, never quiet success its callers read as stopped' )
              or diag "premise=$premise denied=$denied died=$died err=$err";
        }
    }
    {
        # ENOENT control, every leg: a standing directory
        # with no loop.json claims nobody.
        my ( $m, $cols, $oloop, $paths, $premise ) =
          $root_orphan6->( qq({"pid":$dead5,"status":"running"}) );
        my $empty = File::Spec->catdir( $paths->collectors_root, 'c574empty' );
        File::Path::make_path($empty);
        $premise &&= -d $empty
          && !-e File::Spec->catfile( $empty, 'loop.json' );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        my ( $died2, $err2, $ran2 ) = $update6->( $fresh6->( $paths, $cols ), $paths );
        my ( $m3, $cols3, undef, $paths3, $p3 ) =
          $root_orphan6->( qq({"pid":$dead5,"status":"running"}) );
        File::Path::make_path(
            File::Spec->catdir( $paths3->collectors_root, 'c574empty' ) );
        my ( $r, $sdied, $serr ) = ( undef, 0, '' );
        capture { $sdied = !eval { $r = $m3->stop_target( scope => 'collector' ); 1 };
                  $serr = $@ // '' };
        my ($rc) = $r ? run_lifecycle( 'stop', $r, 'collector' ) : (undef);
        ok( $premise && $p3 && !$died && $ran && !$died2 && $ran2
            && !$sdied && $r && defined $rc && $rc == 0,
            'control: directory with no loop.json (ENOENT) beside dead clean, update scripts twice and stop rc0, no latch, never refuse-every-directory' )
          or diag "died=$died ran=$ran died2=$died2 ran2=$ran2 sdied=$sdied serr=$serr rc=" . ( $rc // 'undef' );
    }
    # STANDING NON-REGULAR RECORDS (hostile f1a2a0b7):
    # the denied judge asks stat and -f, so a record that
    # stands but is not a regular file is still read as
    # absent. A directory where a pidfile belongs: the
    # update judge reads pidfiles only on -f, and both
    # enumerators now take the directory road first, so an
    # orphan c574orphan.pid/ with no loop.json is dropped
    # whole - scripts over an invalid pidfile the matrix
    # already refuses as zero/torn/empty. A dangling
    # symlink record: stat says ENOENT while lstat stands,
    # so loop.json, pidfile and supervisor state alike
    # read nobody and are cleaned or scripted over. Only
    # a record that does not stand at all is nobody;
    # mechanism undictated. Symlinks are a named POSIX
    # skip on MSWin32, never a pass.
    {
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
            qq({"pid":$dead5,"status":"running"}) );
        my $pf = File::Spec->catdir( $paths->collectors_root, 'c574clean.pid' );
        File::Path::make_path($pf);
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( -d $pf && $died && $die_ok->($err) && !$ran,
            'update directory pidfile configured: dies in substance, no script over an invalid pidfile record, never absent on -f' )
          or diag "died=$died ran=$ran err=$err";
    }
    {
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
            qq({"pid":$dead5,"status":"running"}) );
        $pidfile5->( $paths, 'c574clean', $dead5 );
        my $pf = File::Spec->catdir( $paths->collectors_root, 'c574orphan.pid' );
        File::Path::make_path($pf);
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( -d $pf && $died && $die_ok->($err) && !$ran,
            'update directory pidfile orphan beside dead clean: dies in substance, no script, never dropped by the directory-first enumerator' )
          or diag "died=$died ran=$ran err=$err";
    }
    SKIP: {
        skip 'dangling symlink records: POSIX symlink, MSWin32 unpinned here, skip is never a pass', 4
          if $^O eq 'MSWin32';
        {
            my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
                qq({"pid":$dead5,"status":"running"}) );
            my $pf = File::Spec->catfile( $paths->collectors_root, 'c574clean.pid' );
            symlink 'c574-gone', $pf or die "symlink $pf: $!";
            my ( $died, $err, $ran ) = $update6->( $m, $paths );
            ok( -l $pf && $died && $die_ok->($err) && !$ran,
                'update dangling symlink pidfile: dies in substance, no script, standing record never ENOENT nobody' )
              or diag "died=$died ran=$ran err=$err";
        }
        {
            my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', undef );
            symlink 'c574-gone', $loop or die "symlink $loop: $!";
            my ( $died, $err, $ran ) = $update6->( $m, $paths );
            ok( -l $loop && $died && $die_ok->($err) && !$ran,
                'update dangling symlink loop.json: dies in substance, no script over an unknown record that stands' )
              or diag "died=$died ran=$ran err=$err";
        }
        {
            my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', undef );
            symlink 'c574-gone', $loop or die "symlink $loop: $!";
            my ( $died, $err ) = ( 0, '' );
            capture { $died = !eval { $m->{runner}->stop_loop('c574clean'); 1 };
                      $err = $@ // '' };
            ok( -l $loop && $died && $die_ok->($err),
                'direct stop_loop dangling symlink loop.json: qualified die, record retained, never quiet cleanup' )
              or diag "died=$died err=$err";
        }
        {
            my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
                qq({"pid":$dead5,"status":"running"}) );
            $pidfile5->( $paths, 'c574clean', $dead5 );
            my $ssf = $m->_collector_supervisor_statefile;
            require File::Basename;
            File::Path::make_path( File::Basename::dirname($ssf) );
            symlink 'c574-gone', $ssf or die "symlink $ssf: $!";
            my ( $r, $died, $err ) = ( undef, 0, '' );
            capture { $died = !eval { $r = $m->stop_target( scope => 'collector' ); 1 };
                      $err = $@ // '' };
            my $ok = -l $ssf ? 1 : 0;
            if ($died) { $ok &&= $die_ok->($err) }
            else {
                my ($rc) = $r ? run_lifecycle( 'stop', $r, 'collector' ) : (0);
                $ok &&= rc_failure($rc);
            }
            ok( $ok,
                'stop dangling symlink supervisor state: qualified die or failure rc 1..255, statefile retained, never silent delete' )
              or diag "died=$died err=$err";
        }
    }
    {
        my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
            qq({"pid":$dead5,"status":"running"}) );
        my ( $died, $err, $ran ) = $update6->( $m, $paths );
        ok( !$died && $ran,
            'control: absent pidfile and dead record, update script runs, no latch from the standing-record judge' );
    }
    # ENUMERATION INCLUDED (Ruth e5f7d032): only a record
    # that does not stand is nobody, and that judge is owed
    # in the enumerators as much as in the record judges.
    # Every dangling loop.json cell above is configured, so
    # a judge-only lstat fix greens them while both
    # enumerators (loops_for_update,
    # _collector_stop_fallback_names) still take a directory
    # only on stat(loop.json) or non-ENOENT: an orphan whose
    # loop.json is a dangling symlink stats ENOENT and is
    # dropped whole before any judge, update scripts over
    # it and stop reads rc0. Pidfile shapes above are
    # directory and symlink only, so a -d/-l refusal passes
    # while a FIFO, an ELOOP link or a socket pidfile
    # (-f/-d/-l as applicable all the wrong answer) reads
    # absent in the update judge. Standing-not-regular is
    # the class, not the named shapes. A FIFO pidfile on
    # the stop road is worse than quiet: running_loops
    # slurps every *.pid entry with no -f gate, so opening
    # it blocks until a writer comes - a stop that hangs
    # forever. FIFO drives are alarm-bounded and the fired
    # flag is judged in-cell, so a product that opens the
    # FIFO reds by name even where its own eval swallows
    # the alarm die, and the suite never hangs. Lawful
    # symlinks read through and a symlink to an invalid
    # record is refused, so no refuse-every-link fix
    # passes. POSIX shapes, MSWin32 named skip, never a
    # pass.
    SKIP: {
        skip 'standing non-regular enumeration: POSIX symlink/FIFO/socket, MSWin32 unpinned here, skip is never a pass', 8
          if $^O eq 'MSWin32';
        my $bounded6 = sub {
            my ($code) = @_;
            my $fired = 0;
            local $SIG{ALRM} = sub { $fired = 1; die "I574-BOUNDED\n" };
            alarm 10;
            my @r = $code->();
            alarm 0;
            return ( $fired, @r );
        };
        my $orphan_dangling6 = sub {
            my ( $m, $cols, $oloop, $paths, $premise ) = $root_orphan6->($torn);
            unlink $oloop or die "unlink $oloop: $!";
            symlink 'c574-gone', $oloop or die "symlink $oloop: $!";
            $premise &&= -l $oloop && !-e $oloop;
            return ( $m, $cols, $oloop, $paths, $premise );
        };
        {
            my ( $m, $cols, $oloop, $paths, $premise ) = $orphan_dangling6->();
            my ( $died, $err, $ran ) = $update6->( $m, $paths );
            ok( $premise && $died && $die_ok->($err) && !$ran && -l $oloop,
                'update orphan dangling symlink loop.json beside dead clean: dies in substance, no script, record retained, never dropped by the enumerator stat ENOENT' )
              or diag "premise=$premise died=$died ran=$ran err=$err";
        }
        {
            my ( $m, $cols, $oloop, $paths, $premise ) = $orphan_dangling6->();
            my ( $r, $died, $err ) = ( undef, 0, '' );
            capture { $died = !eval { $r = $m->stop_target( scope => 'collector' ); 1 };
                      $err = $@ // '' };
            my $ok = $premise && -l $oloop;
            if ($died) { $ok &&= $die_ok->($err) }
            else {
                my ($rc) = $r ? run_lifecycle( 'stop', $r, 'collector' ) : (0);
                $ok &&= $r
                  && ( status_of( $r, 'c574orphan' ) // '' ) eq 'left standing'
                  && rc_failure($rc);
            }
            ok( $ok,
                'stop orphan dangling symlink loop.json beside dead clean: qualified die or left standing by name rc 1..255, record retained, never dropped whole rc0 by the fallback enumerator' )
              or diag "premise=$premise died=$died err=$err";
        }
        # Orphan pidfile standing not regular, beside a dead
        # clean neighbour: the entry is admitted by its .pid
        # name, so these judge the pidfile judge itself over
        # the whole class, not -d/-l shapes.
        my $orphan_pidfile6 = sub {
            my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean',
                qq({\"pid\":$dead5,\"status\":\"running\"}) );
            $pidfile5->( $paths, 'c574clean', $dead5 );
            return ( $m, $paths,
                File::Spec->catfile( $paths->collectors_root, 'c574orphan.pid' ) );
        };
        {
            require POSIX;
            my ( $m, $paths, $pf ) = $orphan_pidfile6->();
            POSIX::mkfifo( $pf, 0600 ) or die "mkfifo $pf: $!";
            my $premise = -p $pf ? 1 : 0;
            my ( $fired, $died, $err, $ran ) =
              $bounded6->( sub { $update6->( $m, $paths ) } );
            ok( $premise && !$fired && $died && $die_ok->($err) && !$ran && -p $pf,
                'update FIFO pidfile orphan beside dead clean: dies in substance bounded, no script, record retained, never absent on -f and never opened' )
              or diag "premise=$premise fired=$fired died=$died ran=$ran err=$err";
        }
        {
            my ( $m, $paths, $pf ) = $orphan_pidfile6->();
            symlink 'c574orphan.pid', $pf or die "symlink $pf: $!";
            my $premise = -l $pf && !stat($pf) && $!{ELOOP} ? 1 : 0;
            my ( $died, $err, $ran ) = $update6->( $m, $paths );
            ok( $premise && $died && $die_ok->($err) && !$ran && -l $pf,
                'update ELOOP pidfile orphan beside dead clean: dies in substance, no script, record retained, standing record never absent' )
              or diag "premise=$premise died=$died ran=$ran err=$err";
        }
        {
            my ( $m, $paths, $pf ) = $orphan_pidfile6->();
            my $sock;
            my $staged = eval {
                require IO::Socket::UNIX;
                $sock = IO::Socket::UNIX->new(
                    Local => $pf, Listen => 1 ) or die "bind $pf: $!";
                1;
            };
            if ( !$staged || !-S $pf ) {
                # A unix socket path has a hard length limit
                # some legs tempdirs exceed; named, not a pass.
              SKIP: {
                    skip 'socket pidfile could not be staged on this leg (unix socket path), skip is never a pass', 1;
                }
            }
            else {
                my ( $fired, $died, $err, $ran ) =
                  $bounded6->( sub { $update6->( $m, $paths ) } );
                ok( !$fired && $died && $die_ok->($err) && !$ran && -S $pf,
                    'update socket pidfile orphan beside dead clean: dies in substance bounded, no script, standing-not-regular is the class not -d/-l/-p shapes' )
                  or diag "fired=$fired died=$died ran=$ran err=$err";
                close $sock;
            }
        }
        {
            require POSIX;
            my ( $m, $paths, $pf ) = $orphan_pidfile6->();
            POSIX::mkfifo( $pf, 0600 ) or die "mkfifo $pf: $!";
            my $premise = -p $pf ? 1 : 0;
            my ( $fired, $r, $died, $err ) = $bounded6->( sub {
                my ( $r, $died, $err ) = ( undef, 0, '' );
                capture { $died = !eval { $r = $m->stop_target( scope => 'collector' ); 1 };
                          $err = $@ // '' };
                return ( $r, $died, $err );
            } );
            # Verdict undictated - an invalid pidfile stop may
            # clean as zero/torn do, or refuse qualified -
            # but a stop may never hang opening the FIFO, and
            # a quiet swallow of the alarm is still the hang.
            ok( $premise && !$fired && ( $died ? $die_ok->($err) : $r ),
                'stop FIFO pidfile orphan beside dead clean: completes bounded, qualified die or a result, never hangs in running_loops slurping a pipe' )
              or diag "premise=$premise fired=$fired died=$died err=$err";
        }
        {
            # Lawful links read through, both files: no
            # refuse-every-link latch.
            my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', undef );
            my $real_loop = File::Spec->catfile( $paths->collectors_root, 'c574-real-loop.json' );
            my $real_pf   = File::Spec->catfile( $paths->collectors_root, 'c574-real-pid' );
            open my $a, '>', $real_loop or die $!;
            print {$a} qq({\"pid\":$dead5,\"status\":\"running\"}); close $a;
            open my $b, '>', $real_pf or die $!; print {$b} $dead5; close $b;
            symlink $real_loop, $loop or die "symlink $loop: $!";
            my $pf = File::Spec->catfile( $paths->collectors_root, 'c574clean.pid' );
            symlink $real_pf, $pf or die "symlink $pf: $!";
            my $premise = -l $loop && -f $loop && -l $pf && -f $pf ? 1 : 0;
            my ( $died, $err, $ran ) = $update6->( $m, $paths );
            ok( $premise && !$died && $ran,
                'control: lawful symlink loop.json and pidfile to dead regular records, update script runs, no false red' )
              or diag "premise=$premise died=$died ran=$ran err=$err";
        }
        {
            my ( $m, $cols, $loop, $paths ) = $make5->( 'c574clean', undef );
            my $real = File::Spec->catfile( $paths->collectors_root, 'c574-torn-loop.json' );
            open my $a, '>', $real or die $!; print {$a} $torn; close $a;
            symlink $real, $loop or die "symlink $loop: $!";
            my $premise = -l $loop && -f $loop ? 1 : 0;
            my ( $died, $err, $ran ) = $update6->( $m, $paths );
            ok( $premise && $died && $die_ok->($err) && !$ran && -l $loop,
                'update symlink loop.json to a torn regular record: dies in substance, no script, the link is judged on what it names' )
              or diag "premise=$premise died=$died ran=$ran err=$err";
        }
    }
    kill 'KILL', $_->[0] for @kids5;
    waitpid( $_->[0], 0 ) for @kids5;
}

done_testing();

__END__

=head1 NAME

t/1181-issue574-stop-confirmation.t - stop success must be true

=head1 PURPOSE

Pins issue 574 at the CLI seam: a stop or restart whose
result says a generation was left standing exits non-zero,
in table and JSON alike, while a confirmed stop and a
not-running stop stay rc=0.

=head1 WHY IT EXISTS

On the 550 Mac rig d2 stop returned 0 with the menu
foreground and helper orphaned and single-instance then
blocking the next helper. Issue 479 made stop_web and the
result truthful; the CLI still returned 0 unconditionally,
so the truth never reached the exit code.

=head1 WHEN TO USE

Run it when changing the lifecycle command, stop or restart
verdicts, or the stop family confirmation. Run it beside
t/26, t/09 and t/1123.

=head1 HOW TO USE

prove -Ilib t/1181-issue574-stop-confirmation.t

The CLI runtime is a stand-in returning each verdict shape
the lifecycle targets produce. One live menu integration
cell is owed after issue 551 merges.

=head1 WHAT USES IT

The issue 574 TDD cycle: CLI exit-code truth only.

=head1 EXAMPLES

A stop result carrying web status left standing prints that
verdict and exits non-zero. On the code this file was
written against it printed the same verdict and exited 0.

=cut
