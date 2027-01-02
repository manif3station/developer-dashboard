#!/usr/bin/env perl

use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Spec;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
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
    my $bounded_ps_called = 0;
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { return 0; };
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { return 0; };
    local *Developer::Dashboard::RuntimeManager::_bounded_system = sub {
        $bounded_ps_called++;
        print $ps_fixture;
        $? = 0;
        return 0;
    };
    my $ps_rows = $ps_runtime->_proc_tree_rows;
    is_deeply( $ps_rows, $expected_ps_rows,
        'a POSIX process listing supplies parent, group, state and exact start tokens without procfs' );
    ok( $bounded_ps_called,
        'the POSIX process census uses the bounded external-command path' );
    local *Developer::Dashboard::RuntimeManager::_bounded_system = sub {
        $? = 256;
        return $?;
    };
    ok( !defined $ps_runtime->_proc_tree_rows,
        'a failed POSIX process listing remains unavailable rather than an empty census' );
    local *Developer::Dashboard::RuntimeManager::_bounded_system = sub {
        print "101 1 101 S not-a-start-time\n";
        $? = 0;
        return 0;
    };
    ok( !defined $ps_runtime->_proc_tree_rows,
        'a malformed POSIX process row invalidates the census instead of being skipped' );
    local *Developer::Dashboard::RuntimeManager::_bounded_system = sub {
        print "101 1 101 S Mon Feb 31 10:11:12 2026\n";
        $? = 0;
        return 0;
    };
    ok( !defined $ps_runtime->_proc_tree_rows,
        'a normalised invalid calendar date cannot become a process start token' );
    local *Developer::Dashboard::RuntimeManager::_bounded_system = sub {
        print
          "0 0 0 S kernel-task-no-start-token\n"
          . "101 1 101 S Mon Dec 21 10:11:12 2026\n"
          . "102 1 0 S helper-no-start-token\n";
        $? = 0;
        return 0;
    };
    is_deeply( $ps_runtime->_proc_tree_rows, [ $expected_ps_rows->[0] ],
        'pid-zero and pgid-zero kernel rows are skipped while valid rows remain judgeable' );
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
    skip 'native macOS helper integration requires macOS', 23 if $^O ne 'darwin';
    my $helper = File::Spec->catfile( 'blib', 'arch', 'auto', 'Developer', 'Dashboard', 'system_menu_helper' );
    skip "native macOS helper was not built at $helper", 23 if !-x $helper;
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

    # A fixture foreground owns the native helper and opens its detail through
    # that helper's JSON protocol. It publishes its PID with the same
    # FileRegistry and serve identity fields as production startup, allowing
    # public d2 stop to exercise RuntimeManager's real process-family census.
    require Developer::Dashboard::GoRoutine;
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::FileRegistry;
    require IO::Socket::INET;
    my $repo = File::Spec->rel2abs('.');
    my $d2 = File::Spec->catfile( $repo, 'bin', 'd2' );
    my $fixture = tempdir( CLEANUP => 1 );
    my $configs = File::Spec->catdir( $fixture, 'configs' );
    make_path($configs);
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = '';
    my $state_base = File::Spec->catdir( $fixture, 'state-base' );
    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state_base;
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => $fixture, cwd => $fixture );
    my $files = Developer::Dashboard::FileRegistry->new(paths => $paths);
    my $state_root = $paths->state_root;
    my $runtime_layers = join "\n", $paths->runtime_layers;
    my $census_runtime = bless { files => $files, paths => $paths },
      'Developer::Dashboard::RuntimeManager';
    # free_port() returns a currently unused loopback port for the isolated
    # fixture's web state and configuration.
    my $free_port = sub {
        my $socket = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1 )
          or die "allocate Issue 574 fixture port: $!\n";
        my $port = $socket->sockport;
        close $socket or die "close Issue 574 fixture port: $!\n";
        return $port;
    };
    my $service_script = File::Spec->catfile( $fixture, 'service-fixture.pl' );
    open my $script_fh, '>', $service_script
      or die "write Issue 574 service fixture: $!\n";
    print {$script_fh} <<'SERVICE_FIXTURE' or die "write Issue 574 service fixture: $!\n";
#!/usr/bin/env perl
use strict;
use warnings;
use IPC::Open2;
use IO::Select;
use IO::Socket::INET;
use JSON::XS qw(encode_json decode_json);
use POSIX qw(WNOHANG);
use Time::HiRes ();
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::RuntimeManager;
my ($helper, $ready_file, $generation, $port) = @ARGV;
my $listener = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => $port, Listen => 5, ReuseAddr => 1 )
  or die "open Issue 574 fixture service listener: $!\n";
my ($helper_out, $helper_in);
my $helper_pid = open2($helper_out, $helper_in, $helper);
my $helper_reaped = 0;
sub stop_helper {
    return if !$helper_pid || $helper_reaped;
    kill 'TERM', $helper_pid;
    my $deadline = Time::HiRes::time() + 5;
    my $waited = 0;
    while (Time::HiRes::time() < $deadline) {
        $waited = waitpid( $helper_pid, WNOHANG );
        last if $waited != 0;
        select undef, undef, undef, 0.05;
    }
    if ( $waited == 0 ) {
        kill 'KILL', $helper_pid;
        waitpid( $helper_pid, 0 );
    }
    $helper_reaped = 1;
}
END {
    stop_helper();
    unlink $ready_file if defined $ready_file;
}
select((select($helper_in), $| = 1)[0]);
print {$helper_in} encode_json({
    op => 'run', items => [{name => 'Issue 574 service helper', icon => 'D', detail => "live service detail\n"}]
}), "\n" or die "write helper run command: $!\n";
print {$helper_in} encode_json({op => 'detail', name => 'Issue 574 service helper'}), "\n"
  or die "write helper detail command: $!\n";
my $deadline = Time::HiRes::time() + 10;
my $presented = 0;
while (Time::HiRes::time() < $deadline) {
    my $ready = IO::Select->new($helper_out)->can_read(0.2);
    next if !$ready;
    my $line = <$helper_out>;
    next if !defined $line;
    my $event = eval { decode_json($line) };
    if (ref($event) eq 'HASH' && ($event->{event} || '') eq 'detail-presented') {
        $presented = 1;
        last;
    }
}
die "native helper detail did not present\n" if !$presented;
my $paths = Developer::Dashboard::PathRegistry->new;
my $files = Developer::Dashboard::FileRegistry->new(paths => $paths);
my $runtime = bless { files => $files, paths => $paths }, 'Developer::Dashboard::RuntimeManager';
    my %identity = $runtime->_record_identity_fields($$, 'serve');
$runtime->_write_web_state({
        %identity, pid => $$, status => 'running', host => '127.0.0.1',
    port => $port, workers => 1, ssl => 0, generation => $generation,
});
open my $path_diag_fh, '>', "$ready_file.paths"
  or die "write fixture path diagnostic: $!\n";
print {$path_diag_fh} encode_json({
    home => $paths->home,
    runtime_root => $paths->runtime_root,
    state_root => $paths->state_root,
    web_state => $files->web_state,
    runtime_layers => [ $paths->runtime_layers ],
    web_state_record => $runtime->web_state,
}) or die "write fixture path diagnostic: $!\n";
close $path_diag_fh or die "close fixture path diagnostic: $!\n";
open my $ready_fh, '>', $ready_file or die "write fixture ready file: $!\n";
print {$ready_fh} "$$ $helper_pid\n" or die "write fixture ready file: $!\n";
close $ready_fh or die "close fixture ready file: $!\n";
$SIG{TERM} = sub {
    stop_helper();
    unlink $ready_file;
    exit 0;
};
sleep 1 while 1;
SERVICE_FIXTURE
    close $script_fh or die "close Issue 574 service fixture: $!\n";
    # start_fixture($generation) starts a foreground-shaped service process
    # and its native helper, then returns their registered process ids and
    # readiness file path.
    my $start_fixture = sub {
        my ($generation) = @_;
        my $port = $free_port->();
        my $ready_file = File::Spec->catfile( $fixture, "$generation.ready" );
        my $config_file = File::Spec->catfile( $configs, 'config.json' );
        open my $config_fh, '>', $config_file or die "write Issue 574 config: $!\n";
        print {$config_fh} encode_json({ web => { host => '127.0.0.1', port => $port,
            workers => 1, ssl => JSON::XS::false }, collectors => [] })
          or die "write Issue 574 config: $!\n";
        close $config_fh or die "close Issue 574 config: $!\n";
        local $ENV{HOME} = $fixture;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $configs;
        my $service = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, "-I$repo/blib/arch", "-I$repo/blib/lib", "-I$repo/lib",
              $service_script, File::Spec->rel2abs($helper), $ready_file, $generation, $port ],
            { cwd => $fixture,
              env => { HOME => $fixture,
                DEVELOPER_DASHBOARD_CONFIGS => $configs,
                DEVELOPER_DASHBOARD_STATE_ROOT => $state_base,
                DEVELOPER_DASHBOARD_WEB_SERVICE => 1,
                DEVELOPER_DASHBOARD_RUNTIME_ROOT => $state_root,
                DEVELOPER_DASHBOARD_RUNTIME_LAYERS => $runtime_layers },
              stdout => File::Spec->catfile( $fixture, "$generation.service.out" ),
              stderr => File::Spec->catfile( $fixture, "$generation.service.err" ) } );
        push @native_test_children, $service;
        my $deadline = time + 15;
        while ( time < $deadline && !-f $ready_file ) {
            last if waitpid( $service, WNOHANG ) == $service;
            select undef, undef, undef, 0.1;
        }
        my $record = '';
        if ( open my $ready_fh, '<', $ready_file ) {
            $record = <$ready_fh> // '';
            close $ready_fh;
        }
        if ( $record eq '' ) {
            my $service_error = File::Spec->catfile( $fixture, "$generation.service.err" );
            if ( open my $error_fh, '<', $service_error ) {
                local $/;
                my $error = <$error_fh> // '';
                close $error_fh;
                diag "Issue 574 service fixture stderr: $error" if $error ne '';
            }
        }
        my ($service_pid, $owned_helper_pid) = $record =~ /\A([0-9]+) ([0-9]+)\s*\z/;
        die "Issue 574 fixture ready record did not contain both pids\n"
          if !defined $service_pid || !defined $owned_helper_pid;
        die "Issue 574 fixture service identity did not match its spawned pid\n"
          if $service_pid != $service;
        push @native_test_children, $owned_helper_pid if $owned_helper_pid;
        return ( $service_pid, $owned_helper_pid, $ready_file );
    };
    # stop_fixture($generation, $service_pid, $helper_pid) runs public d2 stop,
    # then returns its exit verdict, decoded result and native family census.
    my $stop_fixture = sub {
        my ( $generation, $service_pid, $helper_pid ) = @_;
        local $ENV{HOME} = $fixture;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $configs;
        local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state_base;
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_ROOT} = $state_root;
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = $runtime_layers;
        my $out = File::Spec->catfile( $fixture, "$generation.stop.out" );
        my $err = File::Spec->catfile( $fixture, "$generation.stop.err" );
        my $stopper = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, $d2, 'stop', 'web', '--output', 'json' ],
            { cwd => $fixture, stdout => $out, stderr => $err } );
        push @native_test_children, $stopper;
        my $deadline = time + 60;
        my $finished;
        while ( time < $deadline ) {
            my $waited = waitpid( $stopper, WNOHANG );
            if ( $waited == $stopper ) {
                $finished = $? == 0 ? 1 : 0;
                last;
            }
            select undef, undef, undef, 0.1;
        }
        if ( !defined $finished ) {
            kill 'TERM', $stopper;
            my $term_deadline = time + 5;
            while ( time < $term_deadline && waitpid( $stopper, WNOHANG ) == 0 ) {
                select undef, undef, undef, 0.1;
            }
            kill 'KILL', $stopper if waitpid( $stopper, WNOHANG ) == 0;
            waitpid( $stopper, 0 );
        }
        my $json = '';
        if ( open my $out_fh, '<', $out ) {
            local $/;
            $json = <$out_fh> // '';
            close $out_fh;
        }
        my $result = eval { decode_json($json) };
        my $web_status = ref($result) eq 'HASH' && ref($result->{web}) eq 'HASH'
          ? $result->{web}{status} : undef;
        if ( !defined $web_status || $web_status ne 'stopped' ) {
            my $current_state = $census_runtime->web_state;
            my $path_diag = '';
            if ( open my $path_diag_fh, '<', "$fixture/$generation.ready.paths" ) {
                local $/;
                $path_diag = <$path_diag_fh> // '';
                close $path_diag_fh;
            }
            diag "Issue 574 d2 stop result: $json";
            diag "Issue 574 fixture web state: "
              . ( ref($current_state) eq 'HASH' ? encode_json($current_state) : 'unavailable' );
            diag "Issue 574 service path and state: "
              . ( $path_diag ne '' ? $path_diag : 'unavailable' );
            diag "Issue 574 controller state path: " . $files->web_state;
            my $raw_state = '';
            if ( open my $raw_state_fh, '<', $files->web_state ) {
                local $/;
                $raw_state = <$raw_state_fh> // '';
                close $raw_state_fh;
            }
            diag "Issue 574 raw state after stop: "
              . ( $raw_state ne '' ? $raw_state : 'unavailable' );
        }
        if ( open my $err_fh, '<', $err ) {
            local $/;
            my $error = <$err_fh> // '';
            close $err_fh;
            diag "Issue 574 d2 stop stderr: $error" if $error ne '';
        }
        my $service_reaped = waitpid( $service_pid, WNOHANG ) == $service_pid;
        my $rows = $census_runtime->_identity_rows;
        my %visible = map { $_->{pid} => 1 } @{ $rows || [] };
        my $service_gone = $service_reaped || !$visible{$service_pid};
        my $helper_gone = !$visible{$helper_pid};
        my $family_census_empty = defined $rows
          && !$visible{$service_pid} && !$visible{$helper_pid};
        @native_test_children = grep { $_ != $stopper } @native_test_children;
        return ( $finished, $result, $service_gone, $helper_gone,
            $family_census_empty );
    };
    my ( $service_one, $helper_one, $ready_one ) = $start_fixture->('first');
    ok( $service_one && $helper_one,
        'service fixture starts only after its owned helper reports detail-presented' );
    BAIL_OUT('Issue 574 native service fixture did not start')
      if !$service_one || !$helper_one;
    ok( $service_one && $helper_one && $service_one != $helper_one,
        'detail-presented helper is a distinct child of the registered foreground service' );
    my ( $stopped_one, $result_one, $service_gone_one, $helper_gone_one,
      $family_census_empty_one )
      = $stop_fixture->( 'first', $service_one, $helper_one );
    ok( $stopped_one, 'public d2 stop web exits successfully against the registered fixture' );
    is( ref($result_one) eq 'HASH' && ref($result_one->{web}) eq 'HASH'
          ? $result_one->{web}{status} : undef, 'stopped',
        'public d2 stop confirms the native detail-open service family stopped' );
    ok( $service_gone_one && $helper_gone_one,
        'public d2 stop leaves neither the registered foreground nor its detail-open helper' );
    ok( !-e File::Spec->catfile( $fixture, 'first.ready' ),
        'confirmed stop removes the fixture ready record during cleanup' );
    ok( $family_census_empty_one,
        'native process census has no foreground or detail-open helper after stop' );
    ok( $census_runtime->_pid_is_running($pid),
        'the separate native helper bystander survives public service stop' );
    my ( $service_two, $helper_two ) = $start_fixture->('second');
    ok( $service_two && $helper_two,
        'a fresh registered foreground starts with a newly detail-presented helper' );
    BAIL_OUT('Issue 574 native restart fixture did not start')
      if !$service_two || !$helper_two;
    ok( $service_two != $service_one && $helper_two != $helper_one,
        'restart publishes new foreground and native helper process identities' );
    my ( $stopped_two, $result_two, $service_gone_two, $helper_gone_two,
      $family_census_empty_two )
      = $stop_fixture->( 'second', $service_two, $helper_two );
    ok( $stopped_two && ref($result_two) eq 'HASH'
          && ref($result_two->{web}) eq 'HASH'
          && $result_two->{web}{status} eq 'stopped',
        'the restarted detail-open family also stops through public d2' );
    ok( $service_gone_two && $helper_gone_two && $family_census_empty_two,
        'the restarted foreground and helper are both gone after confirmation' );
    @native_test_children = grep {
        $_ != $service_one && $_ != $helper_one
          && $_ != $service_two && $_ != $helper_two
    } @native_test_children;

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
    my $post_stop_rows = $runtime->_identity_rows;
    ok( defined $post_stop_rows,
        'native post-stop family census is available before judging absence' );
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
    skip 'orphan reproduction requires POSIX fork', 2 if $^O eq 'MSWin32';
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
        my ( $pid, $parent, $group ) =
          $line =~ /^\s*(\d+)\s+(\d+)\s+(\d+)\s*\z/;
        $ppid = $parent // '';
        $observed_row = {
            pid => $pid, ppid => $parent, pgid => $group,
            state => 'S', ticks => "orphan-$pid",
        } if defined $pid && defined $parent && defined $group;
    }
    $ppid =~ s/\s+//g;
    ok( $ppid =~ /\A\d+\z/ && $ppid != $middle,
        'fixture reproduces a live child reparented away from its original parent' );
    my $orphan_runtime = Local::Issue574::OrphanCensusRuntime->new($observed_row || {});
    my ( $orphan_family, $orphan_unproven, $orphan_incomplete ) =
      $orphan_runtime->Developer::Dashboard::RuntimeManager::_complete_serve_family(
        [ $middle ], {}, [], 1 );
    is_deeply( $orphan_runtime->{found}, [$orphan],
        'real stop-family census finds the reparented orphan by the served process group' );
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
its parent, checks that it is live under a different parent, and passes its process-group
row through RuntimeManager's actual stop-family census. Fake monotonic clocks
exercise the ten-second graceful and five-second post-KILL elapsed bounds
with a poll interval longer than either bound. On macOS, the test drives the
compiled helper through its JSON protocol and checks the detail-presented
event. A fixture foreground then starts a native helper as its child, opens
that helper's detail window, publishes the foreground's serve identity with
FileRegistry, and waits for readiness. The test invokes the public C<d2 stop
web> command, checks the complete foreground/helper family is absent from
the native process census, and starts and stops a fresh pair. A separate
detail-open helper remains a bystander during that stop. The test also checks
that a fresh standalone helper can present detail after the first helper is
stopped. The macOS workflow runs this ticket test on a native runner;
non-macOS skips do not count as that proof.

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
