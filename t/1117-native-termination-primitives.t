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

use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::WebSocket ();

# t/1117-native-termination-primitives.t - the issue 325 Stage 2 pins.
# Full POD at the end of the file.

my $TMPDIR = tempdir( CLEANUP => 1 );

sub _detach_child_stdio {
    open STDOUT, '>', '/dev/null' or POSIX::_exit(127);
    open STDERR, '>', '/dev/null' or POSIX::_exit(127);
    return;
}

sub _spawn_sleeper {
    my $pid = fork();
    die "fork failed: $!" if !defined $pid;
    if ( $pid == 0 ) {
        _detach_child_stdio();
        sleep 300;
        POSIX::_exit(0);
    }
    return $pid;
}

sub _spawn_named_sleeper {
    my ($source_binary, $name) = @_;
    my $path = File::Spec->catfile( $TMPDIR, $name );
    copy( $source_binary, $path ) or die "copy $source_binary to $path: $!";
    chmod 0755, $path or die "chmod $path: $!";
    my $pid = fork();
    die "fork failed: $!" if !defined $pid;
    if ( $pid == 0 ) {
        _detach_child_stdio();
        exec( $path, '300' ) or POSIX::_exit(127);
    }
    return $pid;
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

    my ( $table, $error ) = _table();
    ok( $table && !$table->{table_absent} && ref( $table->{rows} ) eq 'ARRAY',
        'the live table read reports rows and no absence' )
      or diag( $error || 'no table' );
    my $own = _row_for( $table, $$ );
    ok( $own && $own->{ppid} == getppid() && defined $own->{start_token} && $own->{start_token} ne '',
        'the table carries this process with its true parent and a start token' );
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

    my $zombie = fork();
    die "fork failed: $!" if !defined $zombie;
    if ( $zombie == 0 ) { POSIX::_exit(0); }
    select( undef, undef, undef, 0.2 );
    my ($table3) = _table();
    my $zombie_row = _row_for( $table3, $zombie );
    ok( $zombie_row && $zombie_row->{state} eq 'Z',
        'an unreaped exited child is surfaced as a zombie row' );
    waitpid( $zombie, 0 );
}

# --- B. The native parse anchors -----------------------------------------

{
    my ($table) = _table();
    my $sleep_bin = -x '/bin/sleep' ? '/bin/sleep' : '/usr/bin/sleep';

    my $paren = _spawn_named_sleeper( $sleep_bin, 'sl) (eep' );
    ($table) = _table();
    my $paren_row = _row_for( $table, $paren );
    ok( $paren_row && $paren_row->{ppid} == $$ && defined $paren_row->{start_token},
        'a name carrying a parenthesis and a space parses to the true fields' );
    _reap($paren);

    my $truncated = _spawn_named_sleeper( $sleep_bin, 'abcdefghijklmn)' );
    ($table) = _table();
    my $trunc_row = _row_for( $table, $truncated );
    ok( $trunc_row && $trunc_row->{ppid} == $$ && defined $trunc_row->{start_token},
        'a name truncated at the kernel limit ending in a parenthesis still parses' );
    _reap($truncated);

    my $spaced = _spawn_named_sleeper( $sleep_bin, 'my sleep' );
    ($table) = _table();
    my $spaced_row = _row_for( $table, $spaced );
    ok( $spaced_row && $spaced_row->{ppid} == $$,
        'a name carrying spaces parses to the true parent' );
    _reap($spaced);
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
    my $tree_pid = fork();
    die "fork failed: $!" if !defined $tree_pid;
    if ( $tree_pid == 0 ) {
        _detach_child_stdio();
        POSIX::setsid();
        my $grand = fork();
        if ( defined $grand && $grand == 0 ) { sleep 300; POSIX::_exit(0); }
        sleep 300;
        POSIX::_exit(0);
    }
    select( undef, undef, undef, 0.3 );
    my ($table) = _table();
    my $walk = eval {
        Developer::Dashboard::GoRoutine::descendants_of( $table->{rows}, $tree_pid );
    };
    ok( $walk && grep { $_ != $tree_pid } @{$walk},
        'the live walk finds the spawned tree below its root' );
    ok( $walk && !grep { $_ == $tree_pid } @{$walk},
        'the live walk excludes the root itself' );
    kill 'KILL', -$tree_pid;
    waitpid( $tree_pid, 0 );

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

# --- F. The process-table-absent degradation warns, once per termination --

{
    my @warnings;
    my $spawn_group_leader = sub {
        my $pid = fork();
        die "fork failed: $!" if !defined $pid;
        if ( $pid == 0 ) {
            _detach_child_stdio();
            POSIX::setsid();
            sleep 300;
            POSIX::_exit(0);
        }
        return $pid;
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
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::GoRoutine::process_table = sub {
            return { rows => [], table_absent => 1 };
        };
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        Developer::Dashboard::WebSocket::_terminate_with_escalation(
            { pid => $third, kind => 'cmd', census => {} } );
        my $producer = { kind => 'cmd', pid => $third, census => {} };
        my $state = { producers => { p => $producer } };
        eval { Developer::Dashboard::WebSocket::_refresh_census($state) };
    }
    my @all = grep { /process table/i } @warnings;
    is( scalar(@all), 2,
        'a second termination warns once more, and a census refresh over the absent table does not warn' );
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

done_testing;

__END__

=head1 NAME

t/1117-native-termination-primitives.t - issue 325 Stage 2: the native
termination primitives, judged through the exercise seam

=head1 WHAT IT DOES

Drives the native process-table primitives the Stage 2 build adds to
the existing XS, through the seam contract the pin design names:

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

and the Perl termination path's ruled behaviour when the table read
reports absence. The Perl layer reaches the primitive by its
fully-qualified name at the point of use, so a test can stand the
table down with a local redefinition, the shape t/669 uses for its
stubbed backends.

=head1 WHAT IT PROVES

From the Stage 1 record's census: the native parse holds the
last-parenthesis anchor against names carrying parentheses, spaces
and kernel-limit truncation (cases 2 and 3); the walk returns
exactly the descendant set, excludes its root, survives unreachable
cycles and follows links from a root with no row of its own (cases
18 and 20 at the primitive level); a table read across a process's
exit never dies and simply omits the pid (cases 5 and 10's contract
half); validate-and-signal signals a live pid under its correct
token in the platform's reported form, refuses a wrong token
without signalling, and fails an exited pid cleanly (case 9's
residual, in the shapes userspace can pin); the macOS token is
exact (case 13, judged on that leg); and when the table is absent
during a termination, the path warns once per termination, naming
the degradation to the group signal, the group signal still lands,
and a census refresh over the same absence stays silent (case 11's
ruled warning surface).

=head1 WHAT USES IT

The issue 325 Stage 2 acceptance: these pins, the unchanged
termination suites (t/1112, t/1110, t/1096, t/1103) and the
before-and-after census cost comparison recorded on the ticket.

=head1 HOW IT WORKS

Live cells spawn real short-lived processes (sleepers, a forked
tree, named copies of the system sleep binary for the parse
anchors) and judge the primitive's rows and signals against them.
The walk's set cells run over synthetic rows, because the walk is a
data primitive over a supplied table. The absence cells redefine
the primitive locally and drive the product's own termination
entry point over fabricated producer records whose pids lead their
own process groups, capturing warnings.

=head1 EXAMPLES

Run the file alone from the repository root:

  prove -Ilib -Iblib/lib -Iblib/arch t/1117-native-termination-primitives.t

=head1 SEE ALSO

Issue 325 and design/issue325/stage-1-investigation.md for the
machinery map, the twenty-case census and the costing these pins
answer to; t/1112 for the termination suites that must pass
unchanged beside them.

=cut
