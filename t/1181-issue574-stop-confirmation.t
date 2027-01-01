#!/usr/bin/env perl

use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Spec;
use IPC::Open2;
use JSON::XS qw(encode_json decode_json);
use POSIX qw(_exit WNOHANG);
use Test::More;
use Time::Local qw(timegm);
use Time::HiRes qw(time sleep);

use lib 'lib';

use Developer::Dashboard::CLI::RuntimeControl ();
use Developer::Dashboard::RuntimeManager ();

my @native_test_children;
END {
    kill 'TERM', @native_test_children if @native_test_children;
    waitpid( $_, 0 ) for @native_test_children;
}

{
    package Local::Issue574::Runtime;

    sub new {
        my ( $class, $result ) = @_;
        return bless { result => $result }, $class;
    }

    sub stop_progress_tasks { return []; }
    sub restart_progress_tasks { return []; }
    sub stop_target { return $_[0]->{result}; }
    sub restart_target { return $_[0]->{result}; }
}

{
    package Local::Issue574::Config;

    sub new { return bless {}, $_[0]; }

    sub web_settings {
        return { host => '127.0.0.1', port => 7890, workers => 1, ssl => 0 };
    }
}

{
    package Local::Issue574::FamilyRuntime;

    our @ISA = ('Developer::Dashboard::RuntimeManager');

    sub new {
        my ( $class, %args ) = @_;
        return bless {
            rows    => $args{rows},
            live    => $args{live},
            tokens  => $args{tokens},
            foreign => $args{foreign},
            signals => [],
            waits   => 0,
        }, $class;
    }

    sub _identity_rows { return $_[0]->{rows}; }
    sub _pid_is_running { return $_[0]->{live}{ $_[1] } ? 1 : 0; }
    sub _positively_foreign_pid { return $_[0]->{foreign}{ $_[1] } ? 1 : 0; }
    sub _identity_gate {
        my ( $self, $pids ) = @_;
        return { map { $_ => 1 } grep { $self->{tokens}{$_} } @{$pids} };
    }
    sub _identity_snapshot {
        my ( $self, @pids ) = @_;
        return { map { $_ => $self->{tokens}{$_} } grep { $self->{tokens}{$_} } @pids };
    }
    sub _identity_unchanged {
        my ( $self, $snapshot, @args ) = @_;
        pop @args if @args && ref( $args[-1] ) eq 'HASH';
        return grep {
            defined $snapshot->{$_}
              && defined $self->{tokens}{$_}
              && $snapshot->{$_} eq $self->{tokens}{$_}
        } @args;
    }
    sub _checked_proof { return { kind => $_[1], pids => [ @_[ 2 .. $#_ ] ] }; }
    sub _gated_signal {
        my ( $self, $signal, undef, @pids ) = @_;
        push @{ $self->{signals} }, [ $signal, @pids ];
        $self->{live}{$_} = 0 for $signal eq 'KILL' ? @pids : ();
        return 1;
    }
    sub _wait_for_web_teardown_bound { $_[0]->{waits}++; return 1; }
}

{
    package Local::Issue574::BoundRuntime;

    our @ISA = ('Developer::Dashboard::RuntimeManager');

    sub new {
        return bless {
            live => defined $_[1] ? $_[1] : 1,
            interval => defined $_[2] ? $_[2] : 2.5,
            clock => 0,
        }, $_[0];
    }
    sub _pid_is_running { return $_[0]->{live}; }
    sub _runtime_poll_interval { return $_[0]->{interval}; }
    sub _runtime_monotonic_now { return $_[0]->{clock}; }
}

{
    package Local::Issue574::CollectorRunner;

    sub new { return bless {}, $_[0]; }
    sub stop_loop { return $_[1] eq 'alpha' ? 9876 : undef; }
    sub running_loops { return (); }
}

{
    package Local::Issue574::CollectorRuntime;

    our @ISA = ('Developer::Dashboard::RuntimeManager');

    sub new {
        return bless {
            runner => Local::Issue574::CollectorRunner->new,
            stopped_supervisors => 0,
            removed_supervisors => 0,
        }, $_[0];
    }
    sub _collector_stop_targets {
        return ( { name => 'alpha', pid => 9876, runner_proven => 0 } );
    }
    sub _runtime_marker_judgement { return undef; }
    sub _pid_is_running { return $_[1] == 9876 ? 1 : 0; }
    sub _collector_pid_proven { return 0; }
    sub _progress_emit { return; }
    sub _stop_collector_supervisor { $_[0]->{stopped_supervisors}++; return; }
    sub _remove_collector_supervisor_targets { $_[0]->{removed_supervisors}++; return; }
    sub stop_web { return undef; }
}

{
    package Local::Issue574::OSRuntime;

    our @ISA = ('Developer::Dashboard::RuntimeManager');
    sub new { return bless {}, $_[0]; }
}

{
    package Local::Issue574::OrphanCensusRuntime;

    our @ISA = ('Developer::Dashboard::RuntimeManager');

    sub new {
        my ( $class, $row ) = @_;
        return bless {
            found => [],
            row => { %{$row} },
        }, $class;
    }
    sub _identity_rows { return [ +{ %{ $_[0]->{row} } } ]; }
    sub _pid_is_running { return kill( 0, $_[1] ) ? 1 : 0 }
    sub _positively_foreign_pid { return 0 }
    sub _escalate_proven_pids {
        my ( $self, $pids ) = @_;
        push @{ $self->{found} }, @{$pids};
        return @{$pids};
    }
}

sub run_lifecycle {
    my ( $command, $result, $runtime ) = @_;
    $runtime ||= Local::Issue574::Runtime->new($result);
    my $scope = $result->{scope} || 'web';
    my @args = $scope eq 'all' ? () : ($scope);
    push @args, ( '--output', 'json' );
    my ( $stdout, $stderr, $exit ) = capture {
        Developer::Dashboard::CLI::RuntimeControl::run_runtime_command(
            command    => $command,
            args       => \@args,
            runtime    => $runtime,
            config     => Local::Issue574::Config->new,
            collectors => [],
        );
    };
    return ( $exit, $stdout, $stderr );
}

my $left_standing = {
    action => 'stop',
    scope  => 'web',
    web    => {
        pid     => undef,
        status  => 'left standing',
        details => 'foreground process 4321 remains live',
    },
};

my ( $stop_exit, $stop_output ) = run_lifecycle( 'stop', $left_standing );
isnt( $stop_exit, 0, 'stop returns failure when its foreground family is left standing' );
like( $stop_output, qr/left standing/, 'stop output names the unconfirmed survivor verdict' );

my ( $restart_exit, $restart_output ) = run_lifecycle( 'restart', {
    action     => 'restart',
    scope      => 'web',
    web_status => 'left standing',
} );
isnt( $restart_exit, 0, 'restart returns failure when its stop phase leaves a family standing' );
like( $restart_output, qr/left standing/, 'restart output retains its unconfirmed stop verdict' );

my ( $clean_exit ) = run_lifecycle( 'stop', {
    action => 'stop',
    scope  => 'web',
    web    => { status => 'stopped', pid => 4321, details => 'confirmed gone' },
} );
is( $clean_exit, 0, 'confirmed stop remains a successful command' );

my ( $collector_exit, $collector_output ) = run_lifecycle( 'stop', {
    action => 'stop',
    scope  => 'all',
    web    => { status => 'stopped', pid => 4321, details => 'confirmed gone' },
    collectors => [
        { name => 'alpha', status => 'left standing', details => 'collector pid 9876 remains live' },
    ],
} );
isnt( $collector_exit, 0, 'all-scope stop fails when any collector is left standing' );
like( $collector_output, qr/left standing/, 'all-scope output keeps the collector survivor verdict' );

my ( $unexpected_exit ) = run_lifecycle( 'stop', {
    action => 'stop',
    scope  => 'web',
    web    => { status => 'still running', pid => 4321, details => 'confirmation unavailable' },
} );
isnt( $unexpected_exit, 0, 'an unknown stop verdict fails closed' );

my ( $already_down_exit ) = run_lifecycle( 'stop', {
    action => 'stop',
    scope  => 'all',
    web    => { status => 'not running', details => 'already down' },
    collectors => [ { name => 'alpha', status => 'not running' } ],
} );
is( $already_down_exit, 0, 'already-down entities remain a successful stop' );

my $ps_runtime = bless {}, 'Developer::Dashboard::RuntimeManager';
my $ps_fixture = join "\n",
  '  101     1   101 S Mon Dec 21 10:11:12 2026',
  '  102   101   101 S Mon Dec 21 10:11:13 2026',
  '';
my $expected_ps_rows = [
    {
        pid     => 101,
        ppid    => 1,
        pgid    => 101,
        state   => 'S',
        started => timegm( 12, 11, 10, 21, 11, 2026 ),
    },
    {
        pid     => 102,
        ppid    => 101,
        pgid    => 101,
        state   => 'S',
        started => timegm( 13, 11, 10, 21, 11, 2026 ),
    },
];
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0; };
    local *Developer::Dashboard::RuntimeManager::capture = sub {
        return ( $ps_fixture, '', 0 );
    };
    my $ps_rows = $ps_runtime->_proc_tree_rows;
    is_deeply( $ps_rows, $expected_ps_rows,
        'a POSIX process listing supplies parent, group, state and exact start tokens without procfs' );
    local *Developer::Dashboard::RuntimeManager::capture = sub {
        return ( '', 'ps denied', 256 );
    };
    ok( !defined $ps_runtime->_proc_tree_rows,
        'a failed POSIX process listing remains unavailable rather than an empty census' );
    local *Developer::Dashboard::RuntimeManager::capture = sub {
        return ( "101 1 101 S not-a-start-time\n", '', 0 );
    };
    ok( !defined $ps_runtime->_proc_tree_rows,
        'a malformed POSIX process row invalidates the census instead of being skipped' );
    local *Developer::Dashboard::RuntimeManager::capture = sub {
        return ( "101 1 101 S Mon Feb 31 10:11:12 2026\n", '', 0 );
    };
    ok( !defined $ps_runtime->_proc_tree_rows,
        'a normalised invalid calendar date cannot become a process start token' );
}

my ( $no_collectors_exit ) = run_lifecycle( 'stop', {
    action     => 'stop',
    scope      => 'collector',
    collectors => [],
} );
is( $no_collectors_exit, 0,
    'collector stop succeeds when there are no managed collectors to stop' );

my ( $missing_all_collectors_exit ) = run_lifecycle( 'stop', {
    action => 'stop',
    scope  => 'all',
    web    => { status => 'stopped', pid => 4321, details => 'confirmed gone' },
} );
isnt( $missing_all_collectors_exit, 0,
    'all-scope stop fails closed when the structured collector result is missing' );

my $collector_runtime = Local::Issue574::CollectorRuntime->new;
my ( $collector_stdout, $collector_stderr, @collector_result );
( $collector_stdout, $collector_stderr ) = capture {
    @collector_result = $collector_runtime->stop_collectors( structured => 1 );
};
is( $collector_result[0]{status}, 'left standing',
    'structured collector stop preserves an unproven live holder as left standing' );
like( $collector_stderr, qr/collector 'alpha'.*left standing/s,
    'unproven live collector remains explicitly reported' );

my $all_runtime = Local::Issue574::CollectorRuntime->new;
my ( $all_stdout, $all_stderr, $all_result );
( $all_stdout, $all_stderr ) = capture {
    $all_result = $all_runtime->stop_target( scope => 'all' );
};
is( $all_result->{collectors}[0]{status}, 'left standing',
    'all-scope stop carries a collector survivor verdict through RuntimeManager' );
like( $all_stderr, qr/collector 'alpha'.*left standing/s,
    'all-scope stop keeps the survivor warning visible' );
my ( $all_cli_exit, $all_cli_output ) = run_lifecycle( 'stop', { scope => 'all' }, $all_runtime );
isnt( $all_cli_exit, 0,
    'CLI fails when RuntimeManager all-scope stop returns a live collector survivor' );
like( $all_cli_output, qr/left standing/,
    'CLI output retains RuntimeManager collector survivor status' );

my $family = Local::Issue574::FamilyRuntime->new(
    rows => [
        { pid => 101, ppid => 1,   pgid => 101, ticks => 'root' },
        { pid => 102, ppid => 101, pgid => 101, ticks => 'menu' },
        { pid => 103, ppid => 102, pgid => 101, ticks => 'helper' },
        { pid => 201, ppid => 1,   pgid => 201, ticks => 'bystander' },
    ],
    live    => { 101 => 1, 102 => 1, 103 => 1, 201 => 1 },
    tokens  => { 102 => 'menu', 103 => 'helper' },
    foreign => { 201 => 1 },
);
my ( $family_stopped, $family_unproven, $family_incomplete ) =
  $family->Developer::Dashboard::RuntimeManager::_complete_serve_family(
    [101], {}, [], 1 );
is_deeply( $family_stopped, [ 102, 103 ], 'family confirmation finds menu worker and nested helper descendants' );
is_deeply( $family_unproven, [], 'proven owned descendants need no survivor refusal' );
is( $family_incomplete, 0, 'a quiet family census confirms the family closed' );
is_deeply( $family->{signals}, [ [ 'TERM', 102, 103 ], [ 'KILL', 102, 103 ] ],
    'only proven family descendants receive TERM then KILL' );
is( $family->{live}{201}, 1, 'the foreign bystander remains alive and untouched' );

my $bound = Local::Issue574::BoundRuntime->new( 1, 12 );
my $elapsed_bound = 0;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::RuntimeManager::_charged_sleep = sub {
        $elapsed_bound += $_[0];
        $bound->{clock} += $_[0];
        return 0;
    };
    local *Developer::Dashboard::RuntimeManager::_runtime_monotonic_now =
      sub { return $bound->{clock}; };
    $bound->Developer::Dashboard::RuntimeManager::_wait_for_web_teardown_bound(501);
}
is( $elapsed_bound, 10, 'the graceful TERM wait is capped at the specified ten seconds' );
my $clock_error;
{
    no warnings qw(redefine once);
    local *Time::HiRes::clock_gettime = sub { die "monotonic clock unavailable\n"; };
    eval { $bound->Developer::Dashboard::RuntimeManager::_runtime_monotonic_now(); 1 }
      or $clock_error = $@;
}
like( $clock_error, qr/Monotonic clock unavailable; refusing an unbounded stop confirmation/,
    'stop confirmation fails loudly instead of falling back to wall-clock time' );

my $kill_bound = Local::Issue574::BoundRuntime->new( 1, 12 );
my $elapsed_kill_bound = 0;
my ( $kill_warning, $kill_confirmed );
my $kill_wait_available = $kill_bound->can('_wait_for_web_kill_confirmation');
ok( $kill_wait_available, 'runtime exposes a separate bounded post-KILL confirmation step' );
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::RuntimeManager::sleep = sub {
        $elapsed_kill_bound += $_[0];
        $kill_bound->{clock} += $_[0];
        return 0;
    };
    local *Developer::Dashboard::RuntimeManager::_runtime_monotonic_now =
      sub { return $kill_bound->{clock}; };
    ( undef, $kill_warning ) = capture {
        $kill_confirmed = $kill_bound->_wait_for_web_kill_confirmation( {}, 502 );
    };
}
is( $kill_confirmed, 0,
    'a process still standing after the post-KILL bound is not confirmed gone' );
like( $kill_warning, qr/process pid\(s\) 502 remained.*left standing/s,
    'the post-KILL survivor is named in a visible warning' );
is( $elapsed_kill_bound, 5, 'post-KILL confirmation is capped at the specified five seconds' );
is( $kill_bound->{_stop_kill_confirmation_failed}, 1,
    'an unconfirmed post-KILL survivor is retained as a stop failure' );
is( $kill_bound->_web_stop_result( 502, 1 ), 0,
    'stop_web cannot return success after failed post-KILL confirmation' );

my $already_gone = Local::Issue574::BoundRuntime->new( 0, 12 );
my $unneeded_kill_sleep = 0;
{
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::RuntimeManager::sleep = sub { $unneeded_kill_sleep += $_[0]; return 0; };
        local *Developer::Dashboard::RuntimeManager::_runtime_monotonic_now =
          sub { return 0; };
        is( $already_gone->_wait_for_web_kill_confirmation( {}, 503 ), 1,
            'a process already gone after KILL is confirmed clean' );
    }
    is( $unneeded_kill_sleep, 0, 'an already-gone post-KILL path returns without sleeping' );
is( $already_gone->_web_stop_result( 503, 1 ), 503,
    'stop_web retains the process id only after clean confirmation' );
}

SKIP: {
    skip 'native fork and POSIX signal integration is unavailable on Windows', 6
      if $^O eq 'MSWin32';
    my @owned;
    for ( 1 .. 2 ) {
        my $pid = fork();
        die "fork failed for owned process integration: $!\n" if !defined $pid;
        if ( !$pid ) {
            sleep 30;
            _exit(0);
        }
        push @owned, $pid;
        push @native_test_children, $pid;
    }
    my $bystander = fork();
    die "fork failed for bystander process integration: $!\n" if !defined $bystander;
    if ( !$bystander ) {
        sleep 30;
        _exit(0);
    }
    push @native_test_children, $bystander;
    my $os_runtime = Local::Issue574::OSRuntime->new;
    my $other_runtime = Local::Issue574::OSRuntime->new;
    my $proof = $os_runtime->_checked_proof( 'token-exact-unchanged', @owned );
    my $other_proof = $other_runtime->_checked_proof( 'token-exact-unchanged', $bystander );
    ok( $other_runtime->_proof_targets( $other_proof, $bystander ),
        'second runtime has an independent identity proof for its own process' );
    my $sent = $os_runtime->_gated_signal( 'TERM', $proof, @owned );
    ok( $sent, 'native signal gate sends TERM to selected owned family members' );
    my @reaped;
    for my $pid (@owned) {
        waitpid( $pid, 0 );
        push @reaped, $pid if $? >= 0;
        @native_test_children = grep { $_ != $pid } @native_test_children;
    }
    is( scalar @reaped, 2, 'native owned family members exit and are reaped' );
    ok( kill( 0, $bystander ), 'second runtime bystander remains alive after first runtime cleanup' );
    kill 'TERM', $bystander;
    waitpid( $bystander, 0 );
    @native_test_children = grep { $_ != $bystander } @native_test_children;
    ok( !kill( 0, $bystander ), 'native bystander is cleaned up by the test itself' );
    is( scalar @owned, 2, 'native integration exercised two selected first-runtime family members' );
}

SKIP: {
    skip 'native macOS helper integration requires macOS', 10 if $^O ne 'darwin';
    my $helper = File::Spec->catfile( 'blib', 'arch', 'auto', 'Developer', 'Dashboard', 'system_menu_helper' );
    skip "native macOS helper was not built at $helper", 10 if !-x $helper;
    my $start_helper = sub {
        my ( $out, $in );
        my $pid = open2( $out, $in, $helper );
        binmode $out;
        binmode $in;
        return ( $pid, $out, $in );
    };
    my $send = sub {
        my ( $in, $command ) = @_;
        print {$in} encode_json($command), "\n" or die "write native helper command: $!\n";
    };
    my $wait_event = sub {
        my ( $out, $wanted, $timeout ) = @_;
        my $until = time + $timeout;
        while ( time < $until ) {
            my $ready = '';
            vec( $ready, fileno($out), 1 ) = 1;
            next if !select( $ready, undef, undef, $until - time );
            my $line = <$out>;
            next if !defined $line || $line !~ /\S/;
            my $decoded = decode_json($line);
            return $decoded if ref($decoded) eq 'HASH' && ($decoded->{event} || '') eq $wanted;
        }
        return;
    };
    my ( $pid, $out, $in ) = $start_helper->();
    push @native_test_children, $pid;
    $send->( $in, { op => 'run', items => [ { name => 'Issue 574 proof', icon => 'D', detail => "orphan proof\nsecond line" } ] } );
    $send->( $in, { op => 'detail', name => 'Issue 574 proof' } );
    my $presented = $wait_event->( $out, 'detail-presented', 10 );
    ok( $presented, 'native macOS helper reports the detail window presented' );
    is( $presented->{name}, 'Issue 574 proof', 'detail presentation identifies the opened item' );
    ok( $presented->{layout_complete}, 'detail presentation confirms complete layout' );
    my $runtime = bless {}, 'Developer::Dashboard::RuntimeManager';
    my $rows = $runtime->_identity_rows;
    my ($helper_row) = grep { $_->{pid} == $pid } @{ $rows || [] };
    my $proof = $helper_row
      ? $runtime->_identity_gate( [$pid], kind => 'serve', anchors => [$helper_row], rows => $rows )
      : undef;
    ok( $proof && $runtime->_proof_targets( $proof, $pid ),
        'native process census proves the live helper generation while detail is open' );
    my $term_sent = $proof ? $runtime->_gated_signal( 'TERM', $proof, $pid ) : 0;
    ok( $term_sent, 'RuntimeManager sends TERM through its exact identity gate' );
    my $reaped = 0;
    my $stop_until = time + 10;
    while ( time < $stop_until ) {
        my $waited = waitpid( $pid, WNOHANG );
        if ( $waited == $pid ) {
            $reaped = 1;
            last;
        }
        sleep 0.05;
    }
    if ( !$reaped ) {
        kill 'KILL', $pid;
        waitpid( $pid, 0 );
    }
    ok( $reaped, 'native helper exits and is reaped inside the ten-second TERM bound' );
    close $in;
    @native_test_children = grep { $_ != $pid } @native_test_children;
    my ( $family_stopped, $family_unproven, $family_incomplete ) =
      $runtime->_complete_serve_family( [$pid], {}, [$pid], 1 );
    is_deeply( $family_stopped, [], 'native post-stop census finds no helper family survivor' );
    is_deeply( $family_unproven, [], 'native post-stop census has no unproven helper survivor' );
    is( $family_incomplete, 0, 'native post-stop census is complete after the helper exits' );
    my ( $new_pid, $new_out, $new_in ) = $start_helper->();
    push @native_test_children, $new_pid;
    $send->( $new_in, { op => 'run', items => [ { name => 'Restarted helper', icon => 'R', detail => 'ready' } ] } );
    $send->( $new_in, { op => 'detail', name => 'Restarted helper' } );
    my $restarted = $wait_event->( $new_out, 'detail-presented', 10 );
    ok( $restarted && $restarted->{name} eq 'Restarted helper', 'fresh helper presents detail after prior helper stopped' );
    $send->( $new_in, { op => 'stop' } );
    close $new_in;
    waitpid( $new_pid, 0 );
    @native_test_children = grep { $_ != $new_pid } @native_test_children;
}

SKIP: {
    skip 'PPID=1 orphan reproduction requires POSIX fork', 2 if $^O eq 'MSWin32';
    pipe my $reader, my $writer or die "create orphan proof pipe: $!\n";
    my $middle = fork();
    die "fork orphan proof parent: $!\n" if !defined $middle;
    if ( !$middle ) {
        close $reader;
        POSIX::setpgid( 0, 0 ) or _exit(3);
        my $orphan = fork();
        _exit(2) if !defined $orphan;
        if ( !$orphan ) {
            close $writer;
            sleep 30;
            _exit(0);
        }
        print {$writer} "$orphan\n";
        close $writer;
        _exit(0);
    }
    close $writer;
    my $orphan = <$reader>;
    close $reader;
    waitpid( $middle, 0 );
    chomp $orphan if defined $orphan;
    push @native_test_children, $orphan if defined $orphan && $orphan =~ /\A\d+\z/;
    ok( defined $orphan && $orphan =~ /\A\d+\z/, 'orphan fixture produced a child pid after its parent exited' );
    my $ppid = '';
    my $observed_row;
    if ( defined $orphan && $orphan =~ /\A\d+\z/ && open my $ps, '-|', 'ps', '-o', 'pid=,ppid=,pgid=', '-p', $orphan ) {
        my $line = <$ps> // '';
        close $ps;
        my ( $pid, $parent, $group ) = split /\s+/, $line;
        $ppid = $parent // '';
        $observed_row = {
            pid => $pid, ppid => $parent, pgid => $group,
            state => 'S', ticks => "orphan-$pid",
        } if defined $pid && defined $parent && defined $group;
    }
    $ppid =~ s/\s+//g;
    is( $ppid, '1', 'fixture reproduces a live child reparented to PPID 1' );
    my $orphan_runtime = Local::Issue574::OrphanCensusRuntime->new($observed_row || {});
    my ( $orphan_family, $orphan_unproven, $orphan_incomplete ) =
      $orphan_runtime->Developer::Dashboard::RuntimeManager::_complete_serve_family(
        [ $middle ], {}, [], 1 );
    is_deeply( $orphan_runtime->{found}, [$orphan],
        'real stop-family census finds the PPID=1 orphan by the served process group' );
    kill 'TERM', $orphan if defined $orphan && $orphan =~ /\A\d+\z/;
    @native_test_children = grep { !defined $orphan || $_ != $orphan } @native_test_children;
}

done_testing();

__END__

=head1 NAME

t/1181-issue574-stop-confirmation.t - stop command exit-verdict regression

=head1 PURPOSE

This test protects Issue 574's command-level confirmation contract. It calls
the public runtime-control dispatcher with a controlled RuntimeManager result
and verifies that an unconfirmed foreground stop cannot be reported to the
shell as a successful command.

=head1 WHY IT EXISTS

The runtime result can name a web process family as C<left standing> after
bounded stop confirmation. The command must preserve that verdict in its
numeric exit status while keeping the structured output visible. This file
also protects a clean stopped result from becoming a false failure.
An empty, well-formed collector result remains a successful no-op, while a
non-empty result must provide successful status for each collector. All-scope
results must include the collector array, even when there are no collectors.

=head1 WHEN TO USE

Run this focused test when changing the stop or restart result-to-exit mapping
in C<Developer::Dashboard::CLI::RuntimeControl>:

  prove -lv t/1181-issue574-stop-confirmation.t

=head1 HOW IT WORKS

The local runtime seam returns fixed structured results for command-level
verdicts. A RuntimeManager fixture additionally proves that a live unproven
collector survivor keeps its status through structured collector stop and
all-scope stop. A family fixture verifies nested descendant selection and
that the foreign bystander is not selected. On POSIX systems, a native signal
test sends TERM only to two owned children, reaps them, and verifies an
unrelated child survived. A separate orphan fixture lets a grandchild outlive
its parent, checks that it is live under PPID 1, and passes its process-group
row through RuntimeManager's actual stop-family census. Fake monotonic clocks
exercise the ten-second graceful and five-second post-KILL elapsed bounds
with a poll interval longer than either bound. On macOS, the compiled native
helper receives its JSON protocol commands; the test checks its rendered
detail-presented event, stops it, starts a fresh helper, and checks that the
new helper can present detail. With the first detail still open, RuntimeManager
reads the live process start token, mints an exact identity anchor, sends TERM
through the gated signal path, bounds helper reaping to ten seconds, and checks
that its post-stop census has no helper-family survivor and is complete. The
macOS workflow runs this ticket test on a native runner; non-macOS skips do not
count as that proof.

When procfs is unavailable, RuntimeManager uses a complete POSIX C<ps>
listing with parent id, process group, state and start time. This test
supplies a deterministic listing and verifies that failed or malformed
output remains unavailable rather than becoming an empty census.

=head1 EXAMPLES

Run the one ticket test through the project environment:

  d2 exec prove -lv t/1181-issue574-stop-confirmation.t

Run the same test directly when the local Perl environment is already set up:

  prove -lv t/1181-issue574-stop-confirmation.t

=head1 SEE ALSO

L<Developer::Dashboard::CLI::RuntimeControl>

=cut
