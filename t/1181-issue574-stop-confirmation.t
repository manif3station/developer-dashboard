#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use Capture::Tiny qw(capture);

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
    sub new { return bless {}, $_[0] }
    sub record_stopped { return 1 }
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
            starts     => [],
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
    sub stop_web              { return 37629 }
    sub _identity_snapshot    { return {} }
    sub _reap_child_process   { return 1 }
    sub _gated_signal { my ($s,$sig,$proof,$pid)=@_; $s->{running}{$pid}=0; return 1 }
    sub start_named_collector {
        my ($s,%a)=@_; push @{ $s->{starts} }, $a{name};
        return { name=>$a{name}, pid=>555001 };
    }
    sub start_collectors { my $s=shift; push @{ $s->{starts} }, '(all)'; return () }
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

# Boundary (Ryan, 19 Dec 2026, confirmed 20 Dec): 619 owns
# family completeness and 551 the menu isolation; the old
# family/descent cells here are retired, never duplicated.
# One live menu integration cell is owed AFTER 551 merges
# (551 was still open at this pinning); it is not staged as
# a skip here, because a skip is not a pass.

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
