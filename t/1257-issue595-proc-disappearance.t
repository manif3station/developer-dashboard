#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use POSIX ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Developer::Dashboard::CollectorRunner;

plan tests => 2;

my $root = tempdir( CLEANUP => 1 );
my $candidate = POSIX::getpid() + 100000;
make_path( File::Spec->catdir( $root, $candidate ) );
my $runner = bless {}, 'Developer::Dashboard::CollectorRunner';
my $title_lookups = 0;

{
    no warnings 'redefine';
    local $Developer::Dashboard::CollectorRunner::PROCFS_ROOT = $root;
    local *Developer::Dashboard::CollectorRunner::_process_title = sub { 'collector-fixture' };
    local *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { return undef };
    local *Developer::Dashboard::CollectorRunner::_read_process_title = sub {
        $title_lookups++;
        return 'collector-fixture';
    };
    local *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { return 1 };
    local *Developer::Dashboard::CollectorRunner::_loop_runtime_matches = sub { return 1 };

    is( $runner->_find_running_loop('fixture'), undef,
        'a candidate that vanishes before its procfs read is not adopted' );
    is( $title_lookups, 0,
        'a vanished candidate does not invoke the process-title ps fallback' );
}

done_testing();

__END__

=head1 NAME

1257-issue595-proc-disappearance.t - guard collector discovery against vanished process entries

=head1 PURPOSE

This ticket regression test proves that collector discovery ignores a process
entry that disappears after the process directory is enumerated but before its
command line can be read. Such an entry cannot identify a live collector and
must not trigger a costly external C<ps> lookup.

=head1 WHY IT EXISTS

Issue 595 starts the WebSocket companion through the public server lifecycle.
That lifecycle also checks for existing collector supervisors. On busy Linux
hosts, process entries can disappear during the scan. Falling back to C<ps>
for each vanished entry can delay service readiness. The test isolates this
race with a temporary procfs-shaped directory and a stubbed unreadable entry.

=head1 WHEN TO USE

Run this pin when changing process enumeration or collector startup behaviour
that can race with short-lived processes.

=head1 HOW TO USE

Run this ticket pin from the repository checkout:

  prove -b -lv t/1257-issue595-proc-disappearance.t

The test does not start a real process, bind a port, or depend on a particular
operating system's process table. Its synthetic process directory is removed
automatically when the test exits.

=head1 EXPECTED RESULT

The collector scan returns no match for the disappeared candidate, and the
process-title lookup is not called. The latter ensures the code cannot spawn
C<ps> for a process that no longer exists.

=head1 IMPLEMENTATION

The test constructs one candidate directory beneath a temporary procfs root.
It then stubs the procfs reader to return C<undef>, representing a process that
vanished between enumeration and read. It counts calls to
C<_read_process_title> and verifies both the absent match and zero fallback
lookups.

=head1 WHAT USES IT

This file is a focused unit regression for
C<Developer::Dashboard::CollectorRunner::_find_running_loop>. The ticket's
native pin workflow runs it with the other Issue 595 tests.

=head1 EXAMPLES

Run only this race regression:

  prove -b -lv t/1257-issue595-proc-disappearance.t

Run the Issue 595 Unix pins, including the regression:

  prove -b -j 10 -lv t/1242-issue595-websocket-launcher.t t/1257-issue595-proc-disappearance.t

=cut
