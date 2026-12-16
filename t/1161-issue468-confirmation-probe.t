use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

use lib "$Bin/lib";

use Developer::Dashboard::Collector       ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::FileRegistry    ();
use Developer::Dashboard::IndicatorStore  ();
use Developer::Dashboard::PathRegistry    ();

# Issue 468 confirmation probe (scaffolding, not a shipped test):
# one run_once of the exact job from the ticket on the leg that
# runs this file, printing the run's returned exit code, stdout
# and stderr whole, plus the indicator record the run leaves.
# The ticket's two readings predict different stderr texts; this
# probe exists to print which one the Windows path produces.

my $TEMPLATE = '[% cpu.load %] CPU';

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    workspace_roots => [ File::Spec->catdir( $home, 'workspace' ) ],
);
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $cstore = Developer::Dashboard::Collector->new( paths => $paths );
my $store  = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $cstore,
    files      => $files,
    indicators => $store,
    paths      => $paths,
);

my $cpu_job = {
    name      => 'cpu.status',
    command   => q{printf '{"cpu":{"load":7}}'},
    cwd       => $home,
    indicator => { macmenu => 1, icon => $TEMPLATE },
};
$store->sync_collectors( [$cpu_job] );

my $run = $runner->run_once($cpu_job);
diag( 'PROBE-468 exit_code=' . ( defined $run->{exit_code} ? $run->{exit_code} : 'undef' ) );
diag( 'PROBE-468 timed_out=' . ( $run->{timed_out} ? 1 : 0 ) );
diag( 'PROBE-468 stdout-begin' );
diag( 'PROBE-468 stdout: ' . ( defined $run->{stdout} ? $run->{stdout} : 'undef' ) );
diag( 'PROBE-468 stdout-end' );
diag( 'PROBE-468 stderr-begin' );
diag( 'PROBE-468 stderr: ' . ( defined $run->{stderr} ? $run->{stderr} : 'undef' ) );
diag( 'PROBE-468 stderr-end' );
my $record = $store->get_indicator('cpu.status');
diag( 'PROBE-468 record-status=' . ( $record && defined $record->{status} ? $record->{status} : 'undef' ) );
diag( 'PROBE-468 record-error: ' . ( $record && defined $record->{error} ? $record->{error} : 'undef' ) );

pass('the confirmation probe ran and printed the run record');
done_testing();
