use strict;
use warnings;

# Issue 620, 479 follow-up, re-verified at merged master
# b2eb8ee05 before a pin was written. What 479 already closed
# is not pinned again here, beyond one named control: an
# enumerated listener nobody proved never reads ready and
# never mints a record, in the starts and in
# _web_runtime_ready alike, and contending listeners are
# judged by address in the POSIX start.
#
# What still stands at that head, and what this file pins,
# on the POSIX and the Windows roads alike:
#
# 1. The accepting probe is host-blind. _port_accepting_
#    connections connects to 127.0.0.1 whatever host the
#    start was given, so an own proven listener bound only
#    to another specific address (a LAN address in the
#    ticket, 127.0.0.2 on this safe seat) is never accepted,
#    the polls exhaust, and the start tears its own working
#    child down - _start_web_background and
#    _start_web_windows_background in the same shape. The
#    same blindness the other way: a bare foreign acceptor
#    on 127.0.0.1 supplies the accepting evidence for a
#    start configured to another address where nothing
#    accepts at all. The Windows listener fallback stands
#    behind the same probe: where netstat names nobody, the
#    PowerShell fallback is asked only once the port accepts
#    on 127.0.0.1, so an own serve bound only to its
#    configured specific address is never even discovered.
# 2. Bare TCP readiness. _web_runtime_ready, in its Windows
#    branch and its POSIX branch alike, where listener
#    discovery names nobody and the running record matches,
#    takes a successful 127.0.0.1 connect as this runtime
#    listening. A foreign acceptor on the port - missed by
#    a lagging or unreadable socket table, which is the very
#    case the fallback was written for - reads as own serve
#    ready. The ticket: readiness proves the own instance,
#    never port occupancy or bare TCP; failure loud, bounded.
#
# 579 boundary, narrowed when Windows was ruled into 620:
# the Windows start and readiness host and bare-TCP seats
# above are 620. What stays 579, and is not pinned here, is
# Windows unfiltered netstat addresses (no netstat output
# is parsed or address-filtered in this file; the fallback
# cell stages netstat naming nobody at all), Windows
# unproven PID adoption, and Windows generation handoff.
# No CIM read is driven either: the process tree is a staged
# seam, as t/09 stages it. 545 owns WebSocket authorisation
# on a LAN bind; no socket here speaks WebSocket or HTTP.
# Named residual: an IPv6 configured host (::1, ::) is not
# pinned - the probe is an IPv4 socket and the contending
# read keeps its port-only judgement there, so that seat
# needs its own ruling, not a guess in this file.
#
# Staging, named plainly: the spawn, the process listing,
# listener discovery and the listeners' bound addresses are
# seams, exactly as t/09 stages them, because the identity
# gate over them is 479's proven ground and not this ticket.
# The bound addresses are staged per cell, never read from
# the box: a staged pid absent from a real socket table
# counts as contending by the unread-address fallback, so
# an unstaged address read would pass the contending
# judgement by accident and the premise would carry nothing.
# The one cell that unstages discovery is the Windows
# fallback cell, and there only netstat (nobody) and the
# PowerShell command (a script naming the staged listener)
# are seams; the fallback gate itself is the real code.
# The sockets are real throughout, and the accepting probe
# is never stubbed: every accepting judgement below is a
# real connect to a real listener bound to the address the
# cell names, and every cell first asserts its own premise
# from the wire - accepting here, refused there - so no
# cell can pass on a socket that never bound.
#
# Platforms, honest per road: the Windows roads are driven
# by forcing is_windows in the RuntimeManager namespace and
# staging the Windows spawn and tree seams, the t/09 forced
# pattern, so they are judged on every leg, not only a
# Windows one; the POSIX roads force is_windows off the
# same way, so a real MSWin32 leg judges the POSIX branch
# of _web_runtime_ready rather than its own branch twice.
# The POSIX start is driven on MSWin32 too: its spawn,
# command, listing, discovery and teardown are all seams
# here, as they are in the unguarded t/09 start cells, and
# nothing POSIX-only stands between them. The one real-
# MSWin32 skip is the fallback cell, whose staged PowerShell
# is a POSIX shell script; the forced-Windows legs judge it.
# The non-127.0.0.1 seat is 127.0.0.2, a specific address
# the loopback probe cannot reach; a true LAN address is
# not driven, because no proof leg can promise one safely,
# and the code road is the same specific-address road.
# Where the box will not bind 127.0.0.2 (a stock Mac), those
# cells skip named; a skip is not a pass, and the Linux
# and Windows legs judge them.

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

# Staged pids no box is using: a fake number that turns out
# live would be judged by its real holder, not by this file.
my $staged = 999001;
$staged++ while kill 0, $staged;
my $foreign = $staged + 1;
$foreign++ while kill 0, $foreign;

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

# _with_staged(\%opts, $code)
# The 479-proven ground, staged as t/09 stages it, for one
# road at a time: is_windows is forced to the road under
# judgement, both spawns are the staged pid, the listing
# (proc and Windows tree alike) names it with its token, no
# marker is read, the companion port stands aside, and the
# poll budget is three polls with no sleep, so an exhaustion
# cell judges the verdict and never the clock. Discovery
# names the listeners the cell gives and the address read
# gives the bound addresses the cell gives, so the
# contending judgement is load-bearing; where the cell asks
# for real discovery, only netstat (nobody) and the
# PowerShell command are seams. The accepting probe is
# never staged in any shape.
# Input: options (windows, listeners, addrs, real_discovery,
# powershell) and a coderef.
# Output: the coderef's answer and the terminated pids.
sub _with_staged {
    my ( $opts, $code ) = @_;
    no warnings 'redefine';
    my @terminated;
    my $listeners = $opts->{listeners} || [];
    my $addrs     = $opts->{addrs}     || {};
    local *Developer::Dashboard::RuntimeManager::is_windows =
      sub { return $opts->{windows} ? 1 : 0 };
    local *Developer::Dashboard::RuntimeManager::_background_web_command =
      sub { return ('perl') };
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command =
      sub { return ('perl.exe') };
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command =
      sub { return $staged };
    local *Developer::Dashboard::RuntimeManager::_runtime_stability_polls    = sub { 3 };
    local *Developer::Dashboard::RuntimeManager::_runtime_confirmation_polls = sub { 2 };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval      = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_configured_websocket_port  = sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port = sub {
        return { map { $_ => [ @{ $addrs->{$_} } ] } keys %{$addrs} };
    };
    my $rows = sub {
        return [ { pid => $staged, ppid => 1, ticks => 111111, started => 1000 } ];
    };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows            = $rows;
    local *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows = $rows;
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
    my $answer;
    if ( $opts->{real_discovery} ) {
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_netstat =
          sub { return () };
        local *Developer::Dashboard::RuntimeManager::_powershell_command =
          sub { return $opts->{powershell} };
        $answer = $code->();
    }
    else {
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
          sub { return @{$listeners} };
        $answer = $code->();
    }
    return ( $answer, \@terminated );
}

my @roads = (
    { name => 'POSIX',   windows => 0, method => '_start_web_background' },
    { name => 'Windows', windows => 1, method => '_start_web_windows_background' },
);

# _start($road, $host, $port, \%extra)
# One staged start on one road whose proven listener is the
# spawn itself, bound where the cell says. The record is
# read back before any cleanup: a returned pid is not a
# recorded serve, and a loud failure must leave no record
# behind it.
# Input: road, configured host and port, extra seam options.
# Output: hash reference of pid, error, terminated pids, the
# web state as written and the pidfile as written.
sub _start {
    my ( $road, $host, $port, $extra ) = @_;
    my $method = $road->{method};
    my ( $result, $terminated ) = _with_staged(
        {
            windows   => $road->{windows},
            listeners => [$staged],
            addrs     => { $staged => [ $host eq 'localhost' ? '127.0.0.1' : $host ] },
            %{ $extra || {} },
        },
        sub {
            my $pid = eval {
                $manager->$method( host => $host, port => $port, workers => 1 );
            };
            my $error   = $@ || '';
            my $pidfile = $files->read('web_pid');
            chomp $pidfile if defined $pidfile;
            return {
                pid     => $pid,
                error   => $error,
                state   => scalar $manager->web_state,
                pidfile => $pidfile,
            };
        },
    );
    $result->{terminated} = $terminated;
    $manager->_cleanup_web_files;
    return $result;
}

# _record_is($result, $host, $port, $label)
# The record a successful start owes, judged whole: state
# pid, host, port and status, and the pidfile naming the
# same pid. One test, so a start that returns a pid and
# writes nothing, or writes another endpoint, reds here.
# Input: start result, configured host and port, label.
# Output: the test's answer.
sub _record_is {
    my ( $result, $host, $port, $label ) = @_;
    my $state = ref $result->{state} eq 'HASH' ? $result->{state} : {};
    return is_deeply(
        {
            pid     => $state->{pid},
            host    => $state->{host},
            port    => $state->{port},
            status  => $state->{status},
            pidfile => $result->{pidfile},
        },
        {
            pid     => $staged,
            host    => $host,
            port    => $port + 0,
            status  => 'running',
            pidfile => "$staged",
        },
        $label,
    );
}

# _no_record($result, $label)
# A loud failure mints nothing: no web state, no pidfile.
# Input: start result and label. Output: the test's answer.
sub _no_record {
    my ( $result, $label ) = @_;
    my $clean = !defined $result->{state} && !defined $result->{pidfile};
    ok( $clean, $label )
      or diag( 'state: ' . ( defined $result->{state} ? 'written' : 'undef' )
          . ' pidfile: ' . ( $result->{pidfile} // 'undef' ) );
    return $clean;
}

my $other = '127.0.0.2';
my $probe = _listen($other);
my $other_bindable = $probe ? 1 : 0;
close $probe if $probe;

SKIP: {
    skip "this box will not bind $other, so the specific-address start seats are judged on the Linux and Windows legs, never passed here", 20
      if !$other_bindable;

    for my $road (@roads) {
        my $name = $road->{name};

        # Seat 1a: own proven listener, bound only to the
        # configured specific address, its bound address
        # staged as that address. At master the 127.0.0.1
        # probe never reaches it and the start kills its own
        # working child.
        {
            my $socket = _listen($other) or die "cannot bind $other: $!";
            my $port = $socket->sockport;
            ok( _accepts( $other, $port ), "premise ($name): the own listener accepts on $other:$port" );
            ok( !_accepts( '127.0.0.1', $port ), "premise ($name): nothing accepts on 127.0.0.1 at that port" );
            my $result = _start( $road, $other, $port );
            is( $result->{pid}, $staged,
                "620 ($name): an own proven serve bound to its configured non-127.0.0.1 address starts" )
              or diag( 'error: ' . $result->{error} );
            _record_is( $result, $other, $port,
                "620 ($name): and the record written names its pid, configured host and port, pidfile included" );
            is_deeply( $result->{terminated}, [],
                "620 ($name): and its working child is never torn down for the probe asking the wrong address" );
            close $socket;
        }

        # Seat 1b: the same blindness paying a stranger.
        # Discovery names the spawn bound to the configured
        # address, but nothing accepts there; a bare foreign
        # acceptor stands on 127.0.0.1. At master its answer
        # stages the serve.
        {
            my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
            my $port = $socket->sockport;
            ok( _accepts( '127.0.0.1', $port ), "premise ($name): the bare foreign acceptor answers on 127.0.0.1" );
            ok( !_accepts( $other, $port ), "premise ($name): nothing accepts on the configured $other" );
            my $result = _start( $road, $other, $port );
            ok( !defined $result->{pid} && $result->{error} =~ /Unable to start/,
                "620 ($name): a foreign 127.0.0.1 acceptor never supplies the accepting evidence for another configured address, and the failure is loud" )
              or diag( 'pid: ' . ( $result->{pid} // 'undef' ) . ' error: ' . $result->{error} );
            is_deeply( $result->{terminated}, [$staged],
                "620 ($name): the bounded failure tears the spawned family down, as every staging failure does" );
            _no_record( $result,
                "620 ($name): and the loud failure leaves no web state and no pidfile behind it" );
            close $socket;
        }
    }
}

SKIP: {
    skip 'the Windows fallback cell stages PowerShell as a POSIX shell script, so the forced-Windows legs judge it, never a real MSWin32 leg', 5
      if $^O eq 'MSWin32';
    skip "this box will not bind $other, so the Windows fallback seat is judged on the Linux legs", 5
      if !$other_bindable;

    # Seat 1c: the fallback gate, discovery real. Netstat
    # names nobody - the live listener it cannot see, the
    # case the PowerShell fallback was written for - and the
    # fallback would name the own listener, bound only to
    # the configured specific address. At master the fallback
    # is asked only once 127.0.0.1 accepts, which it never
    # does, so the own serve is never even discovered and the
    # start tears it down. No netstat output stands here at
    # all, so no address filtering is judged: that is 579.
    my $powershell = File::Spec->catfile( $home, 'staged-powershell' );
    open my $fh, '>', $powershell or die "cannot write $powershell: $!";
    print {$fh} "#!/bin/sh\necho $staged\n";
    close $fh;
    chmod 0755, $powershell or die "cannot chmod $powershell: $!";

    my $socket = _listen($other) or die "cannot bind $other: $!";
    my $port = $socket->sockport;
    ok( _accepts( $other, $port ), "premise (Windows fallback): the own listener accepts on $other:$port" );
    ok( !_accepts( '127.0.0.1', $port ), 'premise (Windows fallback): nothing accepts on 127.0.0.1 at that port' );
    my $result = _start( $roads[1], $other, $port,
        { real_discovery => 1, powershell => $powershell } );
    is( $result->{pid}, $staged,
        '620 (Windows fallback): a listener netstat cannot see, bound only to its configured address, is still discovered and starts' )
      or diag( 'error: ' . $result->{error} );
    _record_is( $result, $other, $port,
        '620 (Windows fallback): and the record written names its pid, configured host and port, pidfile included' );
    is_deeply( $result->{terminated}, [],
        '620 (Windows fallback): and its working child is never torn down undiscovered' );
    close $socket;
}

# Loopback and wildcard controls on both roads, same staging
# whole: a fix that refuses every start reds here. The
# wildcard cell is named for what it can prove per box: on
# Linux a literal connect to 0.0.0.0 is routed to loopback
# and answers, so there this is a refuses-nothing control
# only and proves no wildcard-to-loopback mapping; where a
# literal wildcard connect does not stand, the mapping is
# what carries it.
for my $road (@roads) {
    my $name = $road->{name};
    {
        my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
        my $port = $socket->sockport;
        ok( _accepts( '127.0.0.1', $port ), "premise ($name): loopback listener accepts" );
        my $result = _start( $road, '127.0.0.1', $port );
        is( $result->{pid}, $staged, "control ($name): an own proven loopback serve still starts" )
          or diag( 'error: ' . $result->{error} );
        _record_is( $result, '127.0.0.1', $port,
            "control ($name): and its record names pid, host and port, pidfile included" );
        close $socket;
    }
    {
        my $socket = _listen('0.0.0.0') or die "cannot bind 0.0.0.0: $!";
        my $port = $socket->sockport;
        ok( _accepts( '127.0.0.1', $port ), "premise ($name): wildcard listener accepts on loopback" );
        my $result = _start( $road, '0.0.0.0', $port );
        is( $result->{pid}, $staged, "control ($name): an own proven wildcard serve still starts" )
          or diag( 'error: ' . $result->{error} );
        _record_is( $result, '0.0.0.0', $port,
            "control ($name): and its record keeps the configured wildcard host" );
        close $socket;
    }
}

# The localhost control, POSIX road, where the contending
# read already reads localhost as 127.0.0.1: a host-correct
# probe must not lose the name on the way. Skipped named
# where this box's localhost does not reach a 127.0.0.1
# listener at all, which is a resolver fact, not a verdict.
SKIP: {
    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    if ( !_accepts( 'localhost', $port ) ) {
        close $socket;
        skip 'localhost does not reach a 127.0.0.1 listener on this box, so the name control is judged where it does', 3;
    }
    ok( _accepts( 'localhost', $port ), 'premise: localhost reaches the loopback listener' );
    my $result = _start( $roads[0], 'localhost', $port );
    is( $result->{pid}, $staged, 'control: an own proven serve configured to localhost still starts' )
      or diag( 'error: ' . $result->{error} );
    _record_is( $result, 'localhost', $port,
        'control: and its record keeps the configured name' );
    close $socket;
}

# Seat 2: bare TCP readiness, both branches. Discovery names
# nobody - the lagging table the fallback was written for -
# the running record matches the startup, and the only thing
# answering the port is a bare foreign acceptor. At master
# that reads ready in the Windows branch and the POSIX
# branch alike.
sub _ready {
    my ( $road, $listeners, $port, $host ) = @_;
    my ($answer) = _with_staged(
        {
            windows   => $road->{windows},
            listeners => $listeners,
            addrs     => { map { $_ => [$host] } @{$listeners} },
        },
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

for my $road (@roads) {
    my $name = $road->{name};
    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ), "premise ($name readiness): the bare foreign acceptor answers the readiness port" );
    is( _ready( $road, [], $port, '127.0.0.1' ), 0,
        "620 ($name readiness): readiness never reads a bare TCP answer as the own instance where discovery proved no listener" );
    is( _ready( $road, [$foreign], $port, '127.0.0.1' ), 0,
        "control ($name readiness, 479 ground): discovery naming an unproven foreign pid, its socket answering, is not ready either" );
    is( _ready( $road, [$staged], $port, '127.0.0.1' ), 1,
        "control ($name readiness): the proven listener discovery names still reads ready, so refusing everything cannot pass" );
    close $socket;
    is( _ready( $road, [], $port, '127.0.0.1' ), 0,
        "control ($name readiness): nobody discovered and nothing accepting is not ready either" );
}

SKIP: {
    skip "this box will not bind $other, so the readiness host seats are judged on the Linux and Windows legs", 4
      if !$other_bindable;

    # The readiness form of seat 1, both branches: the record
    # names the specific address, discovery proves the
    # listener there, and nothing answers 127.0.0.1. A fix
    # that keeps any 127.0.0.1 accepting requirement in
    # readiness reds here; at master the enumerated proven
    # listener already carries it, and this cell holds that
    # ground.
    for my $road (@roads) {
        my $name = $road->{name};
        my $socket = _listen($other) or die "cannot bind $other: $!";
        my $port = $socket->sockport;
        ok( _accepts( $other, $port ) && !_accepts( '127.0.0.1', $port ),
            "premise ($name readiness): own listener on $other only" );
        is( _ready( $road, [$staged], $port, $other ), 1,
            "620 ($name readiness): an own proven serve on its configured specific address reads ready with nothing on 127.0.0.1" );
        close $socket;
    }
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
address, the Windows listener fallback behind the same probe,
loopback, wildcard and localhost controls, and bare TCP
readiness where discovery proved nobody - the POSIX and
Windows starts and both readiness branches alike, the record
written judged whole on every start. Real sockets throughout
and the accepting probe never stubbed; spawn, listing,
discovery and bound addresses are the 479 seams t/09 stages,
staged per cell so no judgement passes by accident.

=head1 PURPOSE

Pin issue 620: the configured host is the host judged, and a bare
TCP answer is never the own instance.

=head1 WHY IT EXISTS

At merged 479 the accepting probe connects to 127.0.0.1 whatever
host was configured, so an own LAN-bound serve is torn down by
its own start on either road, a foreign loopback acceptor can
stage a serve configured elsewhere, the Windows PowerShell
fallback is never asked for a listener bound only to its
configured address, and readiness takes a bare connect as own
where discovery named nobody.

=head1 WHEN TO USE

When changing serve staging, readiness, listener discovery or
the accepting probe.

=head1 HOW TO USE

Run with prove as above. Windows is in: the Windows roads are
forced and staged as t/09 forces them, so every leg judges
them, and the POSIX roads force is_windows off the same way.
What stays issue 579 is netstat address filtering, unproven
PID adoption and generation handoff, none of them pinned here.
A box that will not bind 127.0.0.2 skips the specific-address
cells named, a real MSWin32 leg skips the shell-script fallback
cell named, and a skip is not a pass. An IPv6 configured host
is a named residual in the file header.

=head1 WHAT USES IT

The issue 620 TDD cycle.

=head1 EXAMPLES

A serve configured to 127.0.0.2 with its listener there starts
and is recorded on either road; the same start with only a
foreign 127.0.0.1 acceptor fails loud and records nothing.

=cut
