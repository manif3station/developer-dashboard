#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use Capture::Tiny qw(capture);

use lib 'lib';

use Developer::Dashboard::CLI::RuntimeControl ();

# Issue 574: d2 stop reported rc=0 on the 550 Mac rig while
# the menu foreground and helper stood orphaned. Since 479
# stop_web itself tells the truth (a pid stopped, 0 left
# standing, undef not running) and stop_target carries
# 'left standing' in the result - but the CLI lifecycle
# command returns 0 unconditionally, so a survivor still
# reads as success to every caller, script and user. These
# cells judge the exit code at the RuntimeControl seam with
# a stand-in runtime, exactly as t/26 stages it. The family
# cells (menu worker and native helper confirmed gone or
# named, bystander runtime untouched) are deliberately not
# here yet: the ticket puts the cause evidence to Ryan
# before the pins are finalised, and how stop proves the
# machine-wide menu instance is its own - descent captured
# before the web TERM, or runtime identity added to the
# instance record - is his ruling, not a pin's guess.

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
    isnt( $rc, 0, 'stop with a generation left standing is a non-zero exit, never rc=0 success' );
    like( $out, qr/left standing/, 'control: the survivor verdict is printed, not hidden' );
}
{
    my ( $rc, $out ) = run_lifecycle( 'stop', web_result('left standing'), '-o', 'json' );
    isnt( $rc, 0, 'the JSON stop carries the same non-zero exit' );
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
    isnt( $rc, 0, 'a restart that left the old generation standing is non-zero too' );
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

The runtime is a stand-in returning each verdict shape
stop_target really produces; no process is signalled.

=head1 WHAT USES IT

The issue 574 TDD cycle, and the family confirmation cells
that join this file once Ryan rules how stop proves the
menu instance is its own.

=head1 EXAMPLES

A stop result carrying web status left standing prints that
verdict and exits non-zero. On the code this file was
written against it printed the same verdict and exited 0.

=cut
