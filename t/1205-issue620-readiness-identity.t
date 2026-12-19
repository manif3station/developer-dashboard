use strict;
use warnings;

# Issue 620, 479 follow-up, re-verified at merged master
# b2eb8ee05 before a pin was written. What 479 already closed
# is not pinned again here: an enumerated listener nobody
# proved never reads ready and never mints a record, in the
# start and in _web_runtime_ready alike, and contending
# listeners are judged by address in the start.
#
# What still stands at that head, and what this file pins:
#
# 1. The accepting probe is host-blind. _port_accepting_
#    connections connects to 127.0.0.1 whatever host the
#    start was given, so an own proven listener bound only
#    to another specific address (a LAN address in the
#    ticket, 127.0.0.2 on this safe seat) is never accepted,
#    the polls exhaust, and the start tears its own working
#    child down. The same blindness the other way: a bare
#    foreign acceptor on 127.0.0.1 supplies the accepting
#    evidence for a start configured to another address
#    where nothing accepts at all.
# 2. Bare TCP readiness. _web_runtime_ready, where listener
#    discovery names nobody and the running record matches,
#    takes a successful 127.0.0.1 connect as this runtime
#    listening. A foreign acceptor on the port - missed by
#    a lagging or unreadable socket table, which is the very
#    case the fallback was written for - reads as own serve
#    ready. The ticket: readiness proves the own instance,
#    never port occupancy or bare TCP; failure loud, bounded.
#
# 579 boundary, checked line by line against its three
# seats: Windows unproven PID adoption, Windows generation
# handoff (its readiness-on-occupancy seat is the Windows
# branch of _web_runtime_ready and the Windows start), and
# Windows unfiltered netstat addresses. Nothing here drives
# a Windows road: the file skips whole on MSWin32 and names
# 579, and no cell pins netstat, CIM, adoption or generation.
# 545 owns WebSocket authorisation on a LAN bind; no socket
# here speaks WebSocket or HTTP at all.
#
# Staging, named plainly: the spawn, the process listing and
# listener discovery are seams, exactly as t/09 stages them,
# because the identity gate over them is 479's proven ground
# and not this ticket. The sockets are real: every accepting
# judgement below is a real connect to a real listener bound
# to the address the cell names, and every cell first asserts
# its own premise from the wire - accepting here, refused
# there - so no cell can pass on a socket that never bound.
# The non-127.0.0.1 seat is 127.0.0.2, a specific address the
# loopback probe cannot reach; a true LAN address is not
# driven, because no proof leg can promise one safely, and
# the code road is the same specific-address road. Where the
# box will not bind 127.0.0.2 (a stock Mac), those cells skip
# named; a skip is not a pass, and the Linux legs judge them.

use File::Temp qw(tempdir);
use File::Spec;
use IO::Socket::INET;
use Test::More;

use lib 'lib';

use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;
use Developer::Dashboard::GoRoutine ();

if ( $^O eq 'MSWin32' ) {
    plan skip_all => 'issue 620 POSIX readiness seats; the Windows listener and readiness races are issue 579, not pinned twice';
}

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $home, 'state' );
local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;

my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );

{
    package Local::I620Runner;
    sub new { bless {}, shift }
    sub running_loops { return () }
    sub loop_state    { return undef }
}

my $manager = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub { die "no real serve is built in this file\n" },
    config      => $config,
    files       => $files,
    paths       => $paths,
    runner      => Local::I620Runner->new,
);

# A staged pid no box is using: a fake number that turns out
# live would be judged by its real holder, not by this file.
my $staged = 999001;
$staged++ while kill 0, $staged;

# _listen($addr)
# A real listener on one specific address, an ephemeral port.
# Input: address string. Output: socket or undef.
sub _listen {
    my ($addr) = @_;
    return IO::Socket::INET->new(
        LocalAddr => $addr,
        LocalPort => 0,
        Listen    => 16,
        Proto     => 'tcp',
        ReuseAddr => 0,
    );
}

# _accepts($addr, $port)
# The wire premise, read by this file itself, never through
# the code under test.
# Input: address and port. Output: boolean.
sub _accepts {
    my ( $addr, $port ) = @_;
    my $socket = IO::Socket::INET->new(
        PeerAddr => $addr,
        PeerPort => $port,
        Proto    => 'tcp',
        Timeout  => 2,
    );
    return 0 if !$socket;
    close $socket;
    return 1;
}

# _staged_seams()
# The 479-proven ground, staged as t/09 stages it: the spawn
# is the staged pid, the listing names it with its token, no
# marker is read, the companion port stands aside, and the
# poll budget is three polls with no sleep, so an exhaustion
# cell judges the verdict and never the clock.
# Input: none. Output: list of guard values the caller holds.
sub _with_staged_start {
    my ( $listeners, $code ) = @_;
    no warnings 'redefine';
    my @terminated;
    local *Developer::Dashboard::RuntimeManager::_background_web_command = sub { return ('perl') };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls    = sub { 3 };
    local *Developer::Dashboard::RuntimeManager::_runtime_confirmation_polls = sub { 2 };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval      = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_configured_websocket_port  = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port     = sub { return @{$listeners} };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        return [ { pid => $staged, ppid => 1, ticks => 111111, started => 1000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_ps_processes            = sub { return () };
    my $real_running = \&Developer::Dashboard::RuntimeManager::_pid_is_running;
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub {
        return 1 if $_[1] && $_[1] == $staged;
        return $_[0]->$real_running( $_[1] );
    };
    local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child = sub {
        push @terminated, $_[1];
        return 9;
    };
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $staged };
    my $answer = $code->();
    return ( $answer, \@terminated );
}

# _start($host, $port)
# One staged start whose proven listener is the spawn itself.
# Input: configured host and port.
# Output: hash reference of pid, error and terminated pids.
sub _start {
    my ( $host, $port ) = @_;
    my ( $result, $terminated ) = _with_staged_start(
        [$staged],
        sub {
            my $pid = eval {
                $manager->_start_web_background( host => $host, port => $port, workers => 1 );
            };
            return { pid => $pid, error => $@ || '' };
        },
    );
    $result->{terminated} = $terminated;
    $manager->_cleanup_web_files;
    return $result;
}

my $other = '127.0.0.2';
my $probe = _listen($other);
my $other_bindable = $probe ? 1 : 0;
close $probe if $probe;

SKIP: {
    skip "this box will not bind $other, so the specific-address seats are judged on the Linux legs, never passed here", 8
      if !$other_bindable;

    # Seat 1a: own proven listener, bound only to the
    # configured specific address. At master the 127.0.0.1
    # probe never reaches it and the start kills its own
    # working child.
    {
        my $socket = _listen($other) or die "cannot bind $other: $!";
        my $port = $socket->sockport;
        ok( _accepts( $other, $port ), "premise: the own listener accepts on $other:$port" );
        ok( !_accepts( '127.0.0.1', $port ), 'premise: nothing accepts on 127.0.0.1 at that port' );
        my $result = _start( $other, $port );
        is( $result->{pid}, $staged,
            '620: an own proven serve bound to its configured non-127.0.0.1 address starts and is recorded' )
          or diag( 'error: ' . $result->{error} );
        is_deeply( $result->{terminated}, [],
            '620: and its working child is never torn down for the probe asking the wrong address' );
        close $socket;
    }

    # Seat 1b: the same blindness paying a stranger. Nothing
    # accepts on the configured address; a bare foreign
    # acceptor stands on 127.0.0.1. At master its answer
    # stages the serve.
    {
        my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
        my $port = $socket->sockport;
        ok( _accepts( '127.0.0.1', $port ), 'premise: the bare foreign acceptor answers on 127.0.0.1' );
        ok( !_accepts( $other, $port ), "premise: nothing accepts on the configured $other" );
        my $result = _start( $other, $port );
        ok( !defined $result->{pid} && $result->{error} =~ /Unable to start/,
            '620: a foreign 127.0.0.1 acceptor never supplies the accepting evidence for another configured address, and the failure is loud' )
          or diag( 'pid: ' . ( $result->{pid} // 'undef' ) . ' error: ' . $result->{error} );
        is_deeply( $result->{terminated}, [$staged],
            '620: the bounded failure tears the spawned family down, as every staging failure does' );
        close $socket;
    }
}

# Loopback and wildcard controls, same staging whole: a fix
# that refuses every start, or that connects to a wildcard
# literally where that cannot stand, reds here.
{
    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ), 'premise: loopback listener accepts' );
    my $result = _start( '127.0.0.1', $port );
    is( $result->{pid}, $staged, 'control: an own proven loopback serve still starts' )
      or diag( 'error: ' . $result->{error} );
    close $socket;
}
{
    my $socket = _listen('0.0.0.0') or die "cannot bind 0.0.0.0: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ), 'premise: wildcard listener accepts on loopback' );
    my $result = _start( '0.0.0.0', $port );
    is( $result->{pid}, $staged, 'control: an own proven wildcard serve still starts, judged on loopback' )
      or diag( 'error: ' . $result->{error} );
    close $socket;
}

# Seat 2: bare TCP readiness. Discovery names nobody - the
# lagging table the fallback was written for - the running
# record matches the startup, and the only thing answering
# the port is a bare foreign acceptor. At master that reads
# ready.
sub _ready {
    my ( $listeners, $port, $host ) = @_;
    my ($answer) = _with_staged_start(
        $listeners,
        sub {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::running_web = sub {
                return { pid => $staged, port => $port, host => $host, status => 'running' };
            };
            return $manager->_web_runtime_ready( $staged, $port ) ? 1 : 0;
        },
    );
    return $answer;
}

{
    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ), 'premise: the bare foreign acceptor answers the readiness port' );
    is( _ready( [], $port, '127.0.0.1' ), 0,
        '620: readiness never reads a bare TCP answer as the own instance where discovery proved no listener' );
    is( _ready( [$staged], $port, '127.0.0.1' ), 1,
        'control: the proven listener discovery names still reads ready, so refusing everything cannot pass' );
    close $socket;
    is( _ready( [], $port, '127.0.0.1' ), 0,
        'control: nobody discovered and nothing accepting is not ready either' );
}

SKIP: {
    skip "this box will not bind $other, so the readiness host seat is judged on the Linux legs", 2
      if !$other_bindable;

    # The readiness form of seat 1: the record names the
    # specific address, discovery proves the listener there,
    # and nothing answers 127.0.0.1. A fix that keeps any
    # 127.0.0.1 accepting requirement in readiness reds here;
    # at master the enumerated proven listener already
    # carries it, and this cell holds that ground.
    my $socket = _listen($other) or die "cannot bind $other: $!";
    my $port = $socket->sockport;
    ok( _accepts( $other, $port ) && !_accepts( '127.0.0.1', $port ),
        "premise: own listener on $other only" );
    is( _ready( [$staged], $port, $other ), 1,
        '620: an own proven serve on its configured specific address reads ready with nothing on 127.0.0.1' );
    close $socket;
}

done_testing();

__END__

=head1 NAME

t/1205-issue620-readiness-identity.t - readiness proves the own instance on its configured host

=head1 SYNOPSIS

prove -Ilib -Iblib/lib -Iblib/arch t/1205-issue620-readiness-identity.t

=head1 DESCRIPTION

A proven listener bound only to its configured specific address,
a bare foreign 127.0.0.1 acceptor beside an empty configured
address, loopback and wildcard controls, and bare TCP readiness
where discovery proved nobody. Real sockets throughout; spawn,
listing and discovery are the 479 seams t/09 stages.

=head1 PURPOSE

Pin issue 620: the configured host is the host judged, and a bare
TCP answer is never the own instance.

=head1 WHY IT EXISTS

At merged 479 the accepting probe connects to 127.0.0.1 whatever
host was configured, so an own LAN-bound serve is torn down by
its own start, a foreign loopback acceptor can stage a serve
configured elsewhere, and readiness takes a bare connect as own
where discovery named nobody.

=head1 WHEN TO USE

When changing serve staging, readiness, or the accepting probe.

=head1 HOW TO USE

Run with prove as above. MSWin32 skips whole: the Windows seats
are issue 579. A box that will not bind 127.0.0.2 skips the
specific-address cells named; a skip is not a pass.

=head1 WHAT USES IT

The issue 620 TDD cycle.

=head1 EXAMPLES

A serve configured to 127.0.0.2 with its listener there starts;
the same start with only a foreign 127.0.0.1 acceptor fails loud.

=cut
