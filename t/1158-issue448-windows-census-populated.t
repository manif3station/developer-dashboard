#!/usr/bin/env perl

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin ();
use Test::More;

use lib 'lib';
use lib 'blib/lib';
use lib 'blib/arch';

use Developer::Dashboard::GoRoutine qw(spawn process_exited);
use Developer::Dashboard::WebSocket ();

# t/1158-issue448-windows-census-populated.t - the issue 448 pins for
# the consumers' census path on Windows. Full POD at the end of the
# file. The construction cell runs on every leg; the live cells run
# on the Windows leg only, staging a real process tree in the
# platform's own form (a Perl fork on Windows is a pseudo-process
# with no Toolhelp row, so the tree's grandchild is spawned as a
# real process).

my $TMPDIR = tempdir( CLEANUP => 1 );

# --- Construction: the Windows collector exists ----------------------------

{
    my $header_path = "$FindBin::Bin/../xlib/GoRoutineProcessNative.h";
    my $header = do {
        open my $fh, '<', $header_path or die "cannot read $header_path: $!";
        local $/;
        <$fh>;
    };
    ok( defined $header && $header =~ /#include <tlhelp32\.h>/
          && $header =~ /CreateToolhelp32Snapshot/
          && $header =~ /Process32Next/,
        'construction: the native header carries a Windows collector over the Toolhelp snapshot (tlhelp32.h, CreateToolhelp32Snapshot, Process32Next)' );

    # The absent-on-failure contract, judged on the Windows
    # collector's own body (extracted by brace counting, comments
    # stripped, in the t/1150 shape): a snapshot whose first entry
    # cannot be read is a collection failure, and a failure returns
    # 0, so the builder leaves the table absent. A collector that
    # returned success with zero rows here would hand the consumers
    # a present-but-empty table - the misread issue 442 closed.
    my $collect;
    if ( defined $header && $header =~ /#elif defined\(_WIN32\)(.*?)\n#endif/s ) {
        my $region = $1;
        if ( $region =~ /static int dd_proc_collect\(dd_proc_row \*\*rows_out, size_t \*count_out\) \{/g ) {
            my $rest  = substr( $region, $-[0] );
            my $depth = 0;
            my $opened = 0;
            for my $i ( 0 .. length($rest) - 1 ) {
                my $ch = substr( $rest, $i, 1 );
                $depth++ if $ch eq '{';
                $depth-- if $ch eq '}';
                $opened = 1 if $depth > 0;
                if ( $opened && $depth == 0 ) { $collect = substr( $rest, 0, $i + 1 ); last; }
            }
        }
    }
    my $collect_code = defined $collect ? $collect : '';
    $collect_code =~ s{/\*.*?\*/}{}gs;
    $collect_code =~ s{//[^\n]*}{}g;
    ok( $collect_code =~ /!Process32First\(snapshot, &entry\)\)\s*\{[^}]*return 0;/s
          || $collect_code =~ /Process32First\(snapshot, &entry\)\)\s*\{.*\}\s*else\s*\{[^}]*return 0;/s,
        'construction: a first-entry read failure in the Windows collector returns failure, leaving the table absent rather than present-but-empty' );
}

# --- Live: the census path over a populated Windows table ------------------

SKIP: {
    skip 'the live census cells judge the Windows leg', 4 if $^O ne 'MSWin32';

    my $loaded = eval {
        require Developer::Dashboard::GoRoutine;
        require Developer::Dashboard::WebSocket;
        1;
    };
    skip 'the XS bundle is not built in this checkout', 4 if !$loaded;

    # Stage a two-level tree of real processes: a root running a
    # helper script, and the helper's child, a sleeper spawned as a
    # real process (the Windows form; see the file header).
    my $tree_script = File::Spec->catfile( $TMPDIR, 't1158-tree.pl' );
    open my $tree_fh, '>', $tree_script
      or die "Unable to write the tree helper '$tree_script': $!";
    print {$tree_fh} join( "\n",
        'use strict;',
        'use warnings;',
        'my $grand = system( 1, $^X, "-e", "sleep 300" );',
        'sleep 300;',
        '' );
    close $tree_fh or die "Unable to close the tree helper '$tree_script': $!";
    my $root = spawn( [ $^X, $tree_script ], { process_group => 1, job_object => 1 } );
    ok( $root, 'the staged tree root is spawned inside its job object' )
      or diag("spawn: $!");
    select( undef, undef, undef, 0.5 );

    my $producer = { kind => 'cmd', pid => $root, census => {} };
    my $state = { producers => { staged => $producer }, census_at => 0 };

    # Cell 2: the consumer layer's own snapshot read reports the
    # populated table - no absence - and keys the root by pid with
    # its start token.
    my ( $table, $rows, $absent )
      = Developer::Dashboard::WebSocket::_table_snapshot();
    ok( !$absent && $table && $table->{$root} && defined $table->{$root}[1] && $table->{$root}[1] ne '',
        'the consumer snapshot over the live Windows table reports no absence and keys the tree root with its token' );

    my @descendants = $root && $rows
      ? @{ Developer::Dashboard::GoRoutine::descendants_of( $rows, $root ) || [] }
      : ();
    my ($grandchild) = @descendants;

    # Cell 3: the census refresh - the sweep's own path - populates
    # the producer's census from the populated table, holding the
    # grandchild under the very token the table reports for it.
    Developer::Dashboard::WebSocket::_refresh_census($state);
    ok( $grandchild && $producer->{census}{$grandchild}
          && $table->{$grandchild}
          && $producer->{census}{$grandchild} eq $table->{$grandchild}[1],
        'the census refresh populates the producer census from the populated Windows table' )
      or diag( 'descendants: ' . join( ',', @descendants ) );

    # Cell 4: a termination over the populated table takes the
    # escalation path whole - census targets settled from the table
    # and signalled beside the job - and never sounds the
    # table-absent warning the absence path sounds.
    my @warnings;
    {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        eval { Developer::Dashboard::WebSocket::_terminate_with_escalation($producer) };
    }
    my $root_gone = $root && process_exited($root);
    my $grand_gone = !$grandchild || process_exited($grandchild);
    ok( !grep( /process table is absent/, @warnings ) && $root_gone && $grand_gone,
        'termination over the populated Windows table lands with no table-absent warning and the tree is gone' )
      or diag( join( ' ', @warnings ) || 'no warnings captured' );

    # Cleanup for a cell that failed short of the termination: no
    # staged process outlives the file.
    if ( !$root_gone ) {
        kill 'KILL', $_ for @descendants;
        kill 'KILL', $root if $root;
        waitpid( $root, 0 ) if $root;
    }
}

done_testing();

__END__

=head1 NAME

t/1158-issue448-windows-census-populated.t - pins for issue 448: the consumers' census path exercised on Windows with a populated process table

=head1 PURPOSE

Issue 448 gives Windows a real process-table collector. These pins
hold the consumer half of that ticket: on the Windows leg, the
WebSocket layer's snapshot read reports a populated table with no
absence, its census refresh populates a producer's census from that
table, and a termination over the populated table runs the
escalation path without sounding the table-absent warning. A
construction cell, running on every leg, holds the native header to
carrying the Toolhelp collector the live cells exercise.

=head1 WHY IT EXISTS

Before 448 the Windows table was absent by construction, so every
consumer pin on Windows judged the absence path only: the census
stood empty, termination proceeded over the Job Object alone, and
the degradation warning was the expected surface. A collector that
populated the table without the consumers actually taking the
census from it would satisfy the table pins in t/1117 while leaving
the ticket's requirement 4 - the census path exercised with a
populated table - unjudged. These pins stage a real process tree on
the Windows leg and drive the consumers' own entry points over it.

=head1 WHEN TO USE

Run it when xlib/GoRoutineProcessNative.h changes near the Windows
collector, and when the WebSocket layer's table snapshot, census
refresh or termination escalation changes.

=head1 HOW TO USE

Run it with prove from the repository root:

  prove -l -b t/1158-issue448-windows-census-populated.t

The live cells run on the Windows leg only; elsewhere they stand
down and the construction cell alone judges.

=head1 WHAT USES IT

Nothing in the product loads this file; it is a test. It drives
Developer::Dashboard::WebSocket's snapshot, census refresh and
termination escalation over a tree it stages, and reads
xlib/GoRoutineProcessNative.h for its construction cell.

=head1 EXAMPLES

At the master issue 448 was raised from, the construction cell
fails (no Toolhelp collector stands in the header) and the live
cells stand down off Windows; on the Windows leg at that master the
snapshot cell fails on the absent table. With the collector in
place the whole file passes on the Windows leg, the census holding
the staged grandchild under its table token and the termination
landing in silence about absence.

=cut
