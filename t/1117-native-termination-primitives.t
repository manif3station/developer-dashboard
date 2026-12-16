#!/usr/bin/env perl

use strict;
use warnings;

use File::Copy qw(copy);
use File::Spec;
use File::Temp qw(tempdir);
use POSIX ();
use Test::More;

use lib 'lib';
use lib 'blib/lib';
use lib 'blib/arch';

use Developer::Dashboard::GoRoutine qw(spawn);
use Developer::Dashboard::WebSocket ();

# t/1117-native-termination-primitives.t - the issue 325 Stage 2 pins.
# Full POD at the end of the file. Children are started through
# GoRoutine's spawn, the sanctioned shape (t/246); the one process
# tree is built by a helper script the test writes and spawns, the
# shape the other websocket pin files use.

my $TMPDIR = tempdir( CLEANUP => 1 );

sub _spawn_sleeper {
    return spawn( [ $^X, '-e', 'sleep 300' ], {} );
}

sub _spawn_named_sleeper {
    my ($source_binary, $name) = @_;
    my $path = File::Spec->catfile( $TMPDIR, $name );
    copy( $source_binary, $path ) or die "copy $source_binary to $path: $!";
    chmod 0755, $path or die "chmod $path: $!";
    return spawn( [ $path, '300' ], {} );
}

# The Windows form of the named sleeper (issue 448): the platform has
# no POSIX sleep binary to copy, so the copy is of the Perl executable
# itself, under the awkward name with its .exe suffix, and the sleep
# travels as its one-liner argument - a bare '300' argument, which a
# copied sleep binary runs, a copied Perl cannot.
sub _spawn_named_perl_sleeper {
    my ($name) = @_;
    my $path = File::Spec->catfile( $TMPDIR, $name );
    copy( $^X, $path ) or die "copy $^X to $path: $!";
    return spawn( [ $path, '-e', 'sleep 300' ], {} );
}

sub _reap {
    my ($pid) = @_;
    return if !$pid;
    kill 'KILL', $pid if kill 0, $pid;
    waitpid( $pid, 0 );
    return;
}

sub _table {
    my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
    return ( undef, $@ ) if !$table;
    return ( $table, undef );
}

sub _row_for {
    my ( $table, $pid ) = @_;
    return if !$table || ref( $table->{rows} ) ne 'ARRAY';
    my ($row) = grep { $_->{pid} && $_->{pid} == $pid } @{ $table->{rows} };
    return $row;
}

# --- A. Capabilities and the live table ---------------------------------

{
    my $caps = eval { Developer::Dashboard::GoRoutine::process_table_capabilities() };
    ok( $caps && defined $caps->{pidfd} && ( $caps->{pidfd} == 0 || $caps->{pidfd} == 1 )
          && defined $caps->{token_source} && $caps->{token_source} ne '',
        'capabilities report names the pidfd offer and the token source' )
      or diag( $@ || 'no capabilities structure' );

    my ( undef, undef, $release ) = POSIX::uname();
    my ($major) = split /[.]/, ( $release || '' );
    if ( $^O eq 'linux' && defined $major && $major >= 5 ) {
        # Kernel 5.1+ offers pidfd; the 5.x line as a whole is read
        # generously here - a 5.0 kernel is the only false note, and
        # the seam's own report is what the next cell judges.
        ok( $caps && $caps->{pidfd}, 'pidfd is reported offered on this Linux kernel' );
    }
    else {
        ok( 1, 'pidfd offer cell stands for the platform report above' );
    }

    # The live-table cells judge a populated table, so they stand only
    # where the platform collects one. On a platform with no table
    # reader the builder truthfully reports the table absent (issue
    # 442), and a cell that expects rows there can never be satisfied:
    # the absence itself is what the absence family below judges. At
    # master these cells ran on Windows against the fallback's
    # present-but-empty table - the first passed on that misread, and
    # the row cells could not pass at any head. Issue 448 collects a
    # real table on Windows, so the four row cells below run there
    # too; the zombie cell keeps its own block under this one, because
    # its Windows form is an open product question (see there).
  SKIP: {
        skip 'the live-table cells judge a collecting platform (linux, darwin or MSWin32)', 4
          if $^O ne 'linux' && $^O ne 'darwin' && $^O ne 'MSWin32';

        my ( $table, $error ) = _table();
        ok( $table && !$table->{table_absent} && ref( $table->{rows} ) eq 'ARRAY',
            'the live table read reports rows and no absence' )
          or diag( $error || 'no table' );
        my $own = _row_for( $table, $$ );
        if ( $^O eq 'MSWin32' ) {

            # Windows form of the same cell (issue 448, proof 898):
            # getppid() is unimplemented in Perl on MSWin32 and dies,
            # so the expected parent cannot be named that way here.
            # The cell judges what the platform allows: this process
            # stands in the table under a real parent - a pid that is
            # not its own and whose own row the same table carries -
            # and the exact-value parentage judgement is carried on
            # this platform by the staged cells, whose parents are
            # known: the spawned child below, under this process, and
            # section D's staged tree.
            my $parent_row = $own ? _row_for( $table, $own->{ppid} ) : undef;
            ok( $own && $own->{ppid} && $own->{ppid} != $$ && $parent_row
                  && defined $own->{start_token} && $own->{start_token} ne '',
                'the table carries this process with its true parent and a start token' );
        }
        else {
            ok( $own && $own->{ppid} == getppid() && defined $own->{start_token} && $own->{start_token} ne '',
                'the table carries this process with its true parent and a start token' );
        }
        my $all_shaped = $table && !grep {
            !defined $_->{pid} || !defined $_->{ppid} || !defined $_->{state}
              || !defined $_->{start_token}
        } @{ $table->{rows} || [] };
        ok( $all_shaped, 'every row carries pid, ppid, state and start token' );

        my $sleeper = _spawn_sleeper();
        my ($table2) = _table();
        my $sleeper_row = _row_for( $table2, $sleeper );
        ok( $sleeper_row && $sleeper_row->{ppid} == $$,
            'a spawned child appears in the table under its true parent' );
        _reap($sleeper);

    }

    # The zombie cell stands down on Windows alone (issue 448): a
    # Windows process list holds no zombie - an exited process leaves
    # the Toolhelp snapshot - so no collector can surface this row
    # there, and what the Windows census should show for an exited,
    # unreaped child is a product question standing open with Michael.
    # The cell's pin is not built for Windows until he answers; on the
    # collecting POSIX platforms it runs as it always has.
  SKIP: {
        skip 'the zombie cell judges a platform whose process list holds zombies (linux or darwin); its Windows form awaits a product ruling (issue 448)', 1
          if $^O ne 'linux' && $^O ne 'darwin';

        my $zombie = spawn( [ $^X, '-e', 'exit 0' ], {} );
        my $zombie_row;
        for ( 1 .. 40 ) {
            my ($table3) = _table();
            $zombie_row = _row_for( $table3, $zombie );
            last if $zombie_row && $zombie_row->{state} eq 'Z';
            select( undef, undef, undef, 0.05 );
        }
        ok( $zombie_row && $zombie_row->{state} eq 'Z',
            'an unreaped exited child is surfaced as a zombie row' );
        waitpid( $zombie, 0 );
    }
}

# --- B. The native parse anchors -----------------------------------------

{
    my ($table) = _table();
    # The parse anchors judge the collecting platforms' parsers
    # reading a populated table, and their staging copies a POSIX
    # sleep binary by path, which a platform with no table reader
    # does not have: at ee25827a the Windows leg died on that copy
    # (proof 806) before the first anchor could run. The anchors
    # stand down whole off the collecting platforms. Issue 448 runs
    # them on Windows in the platform's own staging form: the copies
    # are of the Perl executable itself, under the same awkward
    # names with an .exe suffix, and the judgement is the same - an
    # awkward image name does not corrupt a row's fields. The
    # truncation anchor's Windows form judges a long image name:
    # the 15-byte kernel name limit it names on Linux is a property
    # of the /proc comm field and has no Windows counterpart.
  SKIP: {
        skip 'the parse anchors judge a collecting platform (linux, darwin or MSWin32)', 3
          if $^O ne 'linux' && $^O ne 'darwin' && $^O ne 'MSWin32';

        my $sleep_bin = -x '/bin/sleep' ? '/bin/sleep' : '/usr/bin/sleep';
        my $windows = $^O eq 'MSWin32';

        my $paren = $windows
          ? _spawn_named_perl_sleeper('sl) (eep.exe')
          : _spawn_named_sleeper( $sleep_bin, 'sl) (eep' );
        ($table) = _table();
        my $paren_row = _row_for( $table, $paren );
        ok( $paren_row && $paren_row->{ppid} == $$ && defined $paren_row->{start_token},
            'a name carrying a parenthesis and a space parses to the true fields' );
        _reap($paren);

        my $truncated = $windows
          ? _spawn_named_perl_sleeper('abcdefghijklmn).exe')
          : _spawn_named_sleeper( $sleep_bin, 'abcdefghijklmn)' );
        ($table) = _table();
        my $trunc_row = _row_for( $table, $truncated );
        ok( $trunc_row && $trunc_row->{ppid} == $$ && defined $trunc_row->{start_token},
            $windows
              ? 'a long image name ending in a parenthesis still yields its true fields'
              : 'a name truncated at the kernel limit ending in a parenthesis still parses' );
        _reap($truncated);

        my $spaced = $windows
          ? _spawn_named_perl_sleeper('my sleep.exe')
          : _spawn_named_sleeper( $sleep_bin, 'my sleep' );
        ($table) = _table();
        my $spaced_row = _row_for( $table, $spaced );
        ok( $spaced_row && $spaced_row->{ppid} == $$,
            'a name carrying spaces parses to the true parent' );
        _reap($spaced);
    }
}

# --- C. The walk over synthetic rows --------------------------------------

{
    my @rows = (
        { pid => 1000, ppid => 1,    state => 'S', start_token => 't0' },
        { pid => 1001, ppid => 1000, state => 'S', start_token => 't1' },
        { pid => 1002, ppid => 1001, state => 'S', start_token => 't2' },
        { pid => 1003, ppid => 1001, state => 'S', start_token => 't3' },
        { pid => 2000, ppid => 1,    state => 'S', start_token => 't4' },
    );
    my $walk = eval { Developer::Dashboard::GoRoutine::descendants_of( \@rows, 1000 ) };
    is_deeply( [ sort { $a <=> $b } @{ $walk || [] } ], [ 1001, 1002, 1003 ],
        'the walk returns exactly the descendant set of the root' )
      or diag( $@ || 'no walk' );
    ok( $walk && !grep { $_ == 1000 } @{$walk},
        'the walk never includes its own root' );

    my @cyclic = (
        @rows,
        { pid => 3000, ppid => 3001, state => 'S', start_token => 't5' },
        { pid => 3001, ppid => 3000, state => 'S', start_token => 't6' },
    );
    my $walk2 = eval { Developer::Dashboard::GoRoutine::descendants_of( \@cyclic, 1000 ) };
    is_deeply( [ sort { $a <=> $b } @{ $walk2 || [] } ], [ 1001, 1002, 1003 ],
        'an unreachable parent-link cycle neither enters the set nor hangs the walk' );

    my @rootless = (
        { pid => 4001, ppid => 4000, state => 'S', start_token => 't7' },
        { pid => 4002, ppid => 4000, state => 'S', start_token => 't8' },
    );
    my $walk3 = eval { Developer::Dashboard::GoRoutine::descendants_of( \@rootless, 4000 ) };
    is_deeply( [ sort { $a <=> $b } @{ $walk3 || [] } ], [ 4001, 4002 ],
        'the walk follows links from a root that has no row of its own' );

    my $walk4 = eval { Developer::Dashboard::GoRoutine::descendants_of( [], 1000 ) };
    is_deeply( $walk4 || ['missing'], [], 'an empty table walks to an empty set' );
}

# --- D. The walk over the live table, and read robustness -----------------

{
    # The tree is built by a helper script the test writes and
    # spawns, the shape the other websocket pin files use: the
    # script's own child is the grandchild the walk must find.
    # The live-walk cells judge the walk over a populated table and
    # stand down with the rest of the live-table family off the
    # collecting platforms; the tree staging exists only to serve
    # them, so it stands down with them. The read-after-exit cell
    # below passes truthfully on the absent shape and stays live.
    # Issue 448 runs the cells on Windows with the helper in its
    # Windows form: a Perl fork there is a pseudo-process, a thread
    # inside the middle process with no row of its own in the
    # Toolhelp snapshot, so the helper spawns the grandchild as a
    # real process instead, and the cleanup kills the tree's pids
    # one by one rather than by negative process group.
  SKIP: {
        skip 'the live-walk cells judge a collecting platform (linux, darwin or MSWin32)', 2
          if $^O ne 'linux' && $^O ne 'darwin' && $^O ne 'MSWin32';

        my $tree_script = File::Spec->catfile( $TMPDIR, 't1117-tree.pl' );
        open my $tree_fh, '>', $tree_script
          or die "Unable to write the tree helper '$tree_script': $!";
        my @tree_lines = $^O eq 'MSWin32'
          ? (
            'use strict;',
            'use warnings;',
            'my $grand = system( 1, $^X, "-e", "sleep 300" );',
            'sleep 300;',
            '',
          )
          : (
            'use strict;',
            'use warnings;',
            'use POSIX ();',
            'my $grand = fork();',
            'if ( defined $grand && $grand == 0 ) { sleep 300; POSIX::_exit(0); }',
            'sleep 300;',
            'POSIX::_exit(0);',
            '',
          );
        print {$tree_fh} join( "\n", @tree_lines );
        close $tree_fh or die "Unable to close the tree helper '$tree_script': $!";
        my $tree_pid = spawn( [ $^X, $tree_script ], { process_group => 1 } );
        select( undef, undef, undef, 0.3 );
        my ($table) = _table();
        my $walk = eval {
            Developer::Dashboard::GoRoutine::descendants_of( $table->{rows}, $tree_pid );
        };
        ok( $walk && grep { $_ != $tree_pid } @{$walk},
            'the live walk finds the spawned tree below its root' );
        ok( $walk && !grep { $_ == $tree_pid } @{$walk},
            'the live walk excludes the root itself' );
        if ( $^O eq 'MSWin32' ) {
            kill 'KILL', $_ for @{ $walk || [] };
            kill 'KILL', $tree_pid;
        }
        else {
            kill 'KILL', -$tree_pid;
        }
        waitpid( $tree_pid, 0 );
    }

    my $brief = _spawn_sleeper();
    my ($before) = _table();
    _reap($brief);
    my ( $after, $after_error ) = _table();
    ok( $after && !_row_for( $after, $brief ),
        'a table read after a process exits does not die and the pid is absent' )
      or diag( $after_error || 'pid still present' );
}

# --- E. Validate-and-signal ------------------------------------------------

{
    # The section's subject is token validation, and a platform with
    # no table reader offers no token: its capabilities report names
    # token_source 'none', and validate_and_signal returns its
    # designed refusal there - signalled 0, form 'fallback', the
    # no-process-table-token error - before any signal is attempted.
    # The first cell cannot stage its captured token without a table
    # row, its consequence cell falls with it, and the refusal and
    # exited-pid cells behind them would pass on that platform
    # refusal rather than the token semantics they name, so all four
    # cells stand down together off the collecting platforms.
  SKIP: {
        skip 'the token cells judge a collecting platform (linux or darwin)', 4
          if $^O ne 'linux' && $^O ne 'darwin';

        my ($table) = _table();
        my $caps = eval { Developer::Dashboard::GoRoutine::process_table_capabilities() };
        my $expected_form = $caps && $caps->{pidfd} ? 'pidfd' : 'fallback';

        my $target = _spawn_sleeper();
        ($table) = _table();
        my $row = _row_for( $table, $target );
        my $result = eval {
            Developer::Dashboard::GoRoutine::validate_and_signal(
                $target, $row ? $row->{start_token} : 'missing', 15 );
        };
        ok( $result && $result->{signalled} && $result->{form} eq $expected_form,
            'a live pid with its correct token is signalled, in the reported form' )
          or diag( $@ || 'no result' );
        my $reaped = 0;
        for ( 1 .. 40 ) {
            my $done = waitpid( $target, POSIX::WNOHANG() );
            if ( $done == $target ) { $reaped = 1; last; }
            select( undef, undef, undef, 0.05 );
        }
        ok( $reaped && ( $? & 127 ) == 15,
            'the signalled process died by that signal' );
        _reap($target) if !$reaped;

        my $guarded = _spawn_sleeper();
        ($table) = _table();
        my $own_row = _row_for( $table, $$ );
        my $refused = eval {
            Developer::Dashboard::GoRoutine::validate_and_signal(
                $guarded, $own_row ? $own_row->{start_token} : 'missing', 15 );
        };
        ok( $refused && !$refused->{signalled} && kill( 0, $guarded ),
            'a live pid with another process token is refused and not signalled' );
        _reap($guarded);

        my $gone = _spawn_sleeper();
        ($table) = _table();
        my $gone_row = _row_for( $table, $gone );
        _reap($gone);
        my $late = eval {
            Developer::Dashboard::GoRoutine::validate_and_signal(
                $gone, $gone_row ? $gone_row->{start_token} : 'missing', 15 );
        };
        ok( $late && !$late->{signalled} && defined $late->{error} && $late->{error} ne '',
            'an exited pid fails cleanly, signals nothing, and names its error' );
    }
    }

# --- F. The process-table-absent degradation warns, once per termination --

{
    my @warnings;
    my $spawn_group_leader = sub {
        return spawn( [ $^X, '-e', 'sleep 300' ], { process_group => 1 } );
    };

    my ( $first, $second ) = ( $spawn_group_leader->(), $spawn_group_leader->() );
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::GoRoutine::process_table = sub {
            return { rows => [], table_absent => 1 };
        };
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        Developer::Dashboard::WebSocket::_terminate_with_escalation(
            { pid => $first,  kind => 'cmd', census => {} },
            { pid => $second, kind => 'cmd', census => {} },
        );
    }
    my @degradation = grep { /process table/i } @warnings;
    is( scalar(@degradation), 1,
        'one termination over an absent table warns exactly once' );
    my $naming = @degradation
      && $degradation[0] =~ /absent|unavailable|missing/i
      && $degradation[0] =~ /group signal/i;
    ok( $naming, 'the warning names the absence and the group-signal degradation' );
    ok( !kill( 0, $first ) && !kill( 0, $second ),
        'the group signal still lands for every producer in that termination' );
    _reap($first);
    _reap($second);

    my $third = $spawn_group_leader->();
    my @refresh_warnings;
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::GoRoutine::process_table = sub {
            return { rows => [], table_absent => 1 };
        };
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        Developer::Dashboard::WebSocket::_terminate_with_escalation(
            { pid => $third, kind => 'cmd', census => {} } );

        my $refresh_exists = Developer::Dashboard::WebSocket->can('_refresh_census');
        ok( $refresh_exists,
            'the census refresh entry point stands under its contract name' );
        my $producer = { kind => 'cmd', pid => $third, census => {} };
        my $state = { producers => { p => $producer } };
        if ($refresh_exists) {
            local $SIG{__WARN__} = sub { push @refresh_warnings, $_[0] };
            Developer::Dashboard::WebSocket::_refresh_census($state);
        }
        ok( $state->{census_at},
            'the census refresh demonstrably ran over the absent table' );
        is( scalar( grep { /process table/i } @refresh_warnings ), 0,
            'the census refresh over the absent table does not warn' );
    }
    my @all = grep { /process table/i } @warnings;
    is( scalar(@all), 2, 'a second termination warns once more' );
    _reap($third);
}

# --- G. The macOS exact token (this platform's leg only) -------------------

{
    if ( $^O eq 'darwin' ) {
        my $one = _spawn_sleeper();
        my $two = _spawn_sleeper();
        my ($table) = _table();
        my $row_one = _row_for( $table, $one );
        my $row_two = _row_for( $table, $two );
        ok( $row_one && $row_two
              && $row_one->{start_token} ne $row_two->{start_token},
            'two processes started within one second carry different start tokens' );
        _reap($one);
        _reap($two);
    }
    else {
        pass('the exact-token cell is judged on the macOS leg');
    }
}

# --- H. The walk does not leak (the accepted leak claim) -------------------

# _rss_kb()
# This process's resident set size in kB, read from /proc, or undef
# where /proc does not offer it.
sub _rss_kb {
    open my $fh, '<', '/proc/self/status' or return undef;
    while ( my $line = <$fh> ) {
        if ( $line =~ /^VmRSS:\s+(\d+)\s+kB/ ) { close $fh; return $1; }
    }
    close $fh;
    return undef;
}

{
    # A fixed twenty-row table: a root and a nineteen-deep chain
    # under it, so every walk traverses the whole table and returns
    # the same nineteen descendants. The table never changes across
    # the calls, so a correct walk's per-call cost is pure
    # temporaries - freed and reused, the resident set stays flat.
    my @rows = map {
        +{  pid         => 5000 + $_,
            ppid        => $_ == 0 ? 1 : 5000 + $_ - 1,
            state       => 'S',
            start_token => 'token-' . $_,
        }
    } 0 .. 19;
    my $walk = eval { Developer::Dashboard::GoRoutine::descendants_of( \@rows, 5000 ) };
    is( $walk ? scalar @$walk : -1, 19,
        'the leak cell walks its fixed table whole: nineteen descendants under the root' );

    my $before = _rss_kb();
    if ( defined $before ) {
        # Warm-up first, so one-time allocator and first-call
        # effects land outside the measurement.
        for ( 1 .. 500 ) { Developer::Dashboard::GoRoutine::descendants_of( \@rows, 5000 ); }
        my $settled = _rss_kb();
        for ( 1 .. 2000 ) { Developer::Dashboard::GoRoutine::descendants_of( \@rows, 5000 ); }
        my $after   = _rss_kb();
        my $growth  = $after - $settled;
        # The leaking build grows about 4.21 kB per call over this
        # table - about 8.4 MB across these 2,000 calls. The
        # ceiling stands far below that and far above allocator
        # noise after warm-up: a walk that frees its temporaries
        # grows by nothing the allocator keeps.
        ok( $growth <= 1024,
            "the walk's resident growth over 2,000 calls stays bounded (grew $growth kB, ceiling 1024 kB)" );
    }
    else {
        pass('the leak cell is judged where /proc reports the resident set');
    }
}

done_testing;

__END__

=head1 NAME

t/1117-native-termination-primitives.t - issue 325 Stage 2 native
termination primitive pins

=head1 PURPOSE

Pins issue 325 Stage 2: the process-table read, parse and
descendants walk move into the existing XS as data primitives, and
validate-and-signal gains a pidfd form, while every policy stays in
Perl. The pins judge the primitives through the exercise seam the
pin design names as the build's contract:

  Developer::Dashboard::GoRoutine::process_table()
      returns { rows => [ { pid, ppid, state, start_token } ],
                table_absent => 0|1 }
  Developer::Dashboard::GoRoutine::descendants_of($rows, $root_pid)
      returns an array reference of descendant pids (order free,
      the root never included)
  Developer::Dashboard::GoRoutine::validate_and_signal($pid, $token, $signal)
      returns { signalled => 0|1, form => 'pidfd'|'fallback',
                error => undef|string }
  Developer::Dashboard::GoRoutine::process_table_capabilities()
      returns { pidfd => 0|1, token_source => string }

The contract also names the Perl census refresh entry point,
Developer::Dashboard::WebSocket::_refresh_census, which the build
keeps under that name. The Perl layer reaches the table primitive
by its fully-qualified name at the point of use, so a test can
stand the table down with a local redefinition, the shape t/669
uses for its stubbed backends.

The last cell pins the accepted leak claim: the native walk must
not retain memory per call. Over a fixed twenty-row table, after a
warm-up, 2,000 walks may grow this process's resident set by at
most 1,024 kB - the leaking build grows about 4.21 kB per call on
that table, about 8.4 MB across the same run, so the ceiling is
decisive at the leaking head and far above allocator noise for a
walk that frees its temporaries.

=head1 WHY IT EXISTS

The Stage 1 investigation (Robin's record, accepted on issue 325)
found the termination machinery's one shipped defect in the
process-table parse - the parenthesis case, where the product
parser and the test helper's parser diverged - and the one
correctness gap Perl cannot close: the revalidate-then-kill pair
leaves a microscopic pid-recycling window that only a pidfd closes
atomically. Its twenty-case census is the checklist these pins
answer to: the parse anchors (cases 2 and 3), the walk's set
behaviour (cases 18 and 20 at the primitive level), the read's
contract across a process's exit (cases 5 and 10), the validation
residual in its pinnable shapes (case 9), the macOS token's
exactness (case 13), and the process-table-absent degradation,
which Michael's ruling gives a warning surface rather than silence
(case 11).

=head1 WHEN TO USE

Run this test after changing the native table, walk or
validate-and-signal primitives, the seam that exposes them, or the
Perl termination path's consumption of the table. The macOS token
cell is judged on the Mac leg and stands in elsewhere; the rest
runs wherever the suite runs.

=head1 HOW TO USE

Run it with prove from the repository root:

    prove -Ilib -Iblib/lib -Iblib/arch t/1117-native-termination-primitives.t

Live cells spawn real short-lived processes (sleepers, a forked
tree, named copies of the system sleep binary for the parse
anchors) and judge the primitive's rows and signals against them.
The walk's set cells run over synthetic rows, because the walk is
a data primitive over a supplied table. The absence cells redefine
the primitive locally and drive the product's own termination
entry point over fabricated producer records whose pids lead their
own process groups, capturing warnings; the refresh cell proves
the refresh ran, by the timestamp it stamps, before judging its
silence.

=head1 WHAT USES IT

Nothing in the product reads this file; it is a test. The release
metadata suite (t/15) requires the full POD heads this file
carries. The issue 325 Stage 2 acceptance reads these pins beside
the termination suites that must pass unchanged (t/1112, t/1110,
t/1096, t/1103) and the before-and-after census cost comparison
recorded on the ticket.

=head1 EXAMPLES

Example: a copy of the system sleep binary named with a closing
parenthesis at the kernel's fifteen-byte limit still appears in
the table under its true parent with a start token, because the
native parse anchors after the last closing parenthesis. A sleeper
signalled through validate-and-signal under its own token dies by
that signal; the same call under another process's token refuses
and the sleeper stands. With the table primitive stood down to
report absence, one termination over two producers warns exactly
once, naming the absence and the group-signal degradation, and
both producers still die by the group signal.

=cut
