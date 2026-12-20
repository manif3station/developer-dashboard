use strict;
use warnings;

use Cwd qw(abs_path);
use File::Temp ();
use Test::More tests => 1;
use Time::HiRes ();

use lib 'lib';

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::CommandRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PathRegistry;

sub tempdir {
    my $path = File::Temp::tempdir(@_);
    return abs_path($path) // $path;
}

# Diagnostic only (issue 785, proof 1554 Windows t/07 cells 602-603):
# the same run_once command as t/07, with timeout_ms 5000 instead of
# 200 so the deadline cannot mask an early exit. A working sleep 2
# exits 0. This file asserts nothing about the outcome; it prints
# the evidence. Never merged.
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT}   = tempdir( CLEANUP => 1 );
local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
local $ENV{DEVELOPER_DASHBOARD_CHECKERS};
chdir $home or die $!;

my $paths = Developer::Dashboard::PathRegistry->new(
    home     => $home,
    app_name => 'dashboard-test',
);
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => Developer::Dashboard::Collector->new( paths => $paths ),
    files      => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);

my $shell = Developer::Dashboard::CommandRunner::_windows_posix_shell();
diag "DIAG os=$^O";
diag "DIAG perl_X=$^X";
diag 'DIAG windows_posix_shell=' . ( defined $shell ? $shell : '(undef)' );
diag "DIAG command=$^X -e 'sleep 2'";

my $started = Time::HiRes::time();
my $result  = $runner->run_once(
    {
        name       => 'timeout.collector',
        command    => "$^X -e 'sleep 2'",
        cwd        => 'home',
        timeout_ms => 5000,
    }
);
my $elapsed = Time::HiRes::time() - $started;

diag 'DIAG exit_code=' . ( defined $result->{exit_code} ? $result->{exit_code} : '(undef)' );
diag 'DIAG timed_out=' . ( $result->{timed_out} ? 1 : 0 );
diag sprintf 'DIAG elapsed_seconds=%.3f', $elapsed;
diag 'DIAG stdout_begin';
diag defined $result->{stdout} && length $result->{stdout} ? $result->{stdout} : '(empty)';
diag 'DIAG stdout_end';
diag 'DIAG stderr_begin';
diag defined $result->{stderr} && length $result->{stderr} ? $result->{stderr} : '(empty)';
diag 'DIAG stderr_end';

ok( 1, 'diagnostic ran and printed its evidence' );

__END__

=head1 NAME

t/1285-diag-issue785-windows-t07-timeout.t - Windows timeout diagnostic

=head1 PURPOSE

Isolated diagnostic for proof 1554 Windows t/07 cells 602-603.

=head1 WHY IT EXISTS

To name which shell route ran and what stderr said, without a deadline
that can mask an early exit.

=head1 WHEN TO USE

Once, on the Windows leg, on its diagnostic branch. Never merged.

=head1 HOW TO USE

Run it alone and read the DIAG lines.

=head1 WHAT USES IT

The issue 785 investigation only.

=head1 EXAMPLES

prove -v t/1285-diag-issue785-windows-t07-timeout.t

=cut
