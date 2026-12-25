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
# 3. Readiness is the gate alone (Ryan's ruling on the
#    second-tester re-check: the accepting check is required,
#    gate plus host-correct connect, never the gate alone).
#    A proven listener that stopped accepting, and a proven
#    record on one address while only another address
#    answers, both read ready at master in either branch, so
#    deleting the accepting check from a fix must red here.
#    The restart caller behind readiness is judged too: a
#    proven listener that never accepts fails loud, naming
#    the endpoint, inside its bounded attempts.
# 4. The port-release fallback seat. The Windows release and
#    shutdown waits ask the PowerShell fallback only once
#    127.0.0.1 accepts, so a standing listener bound only to
#    its configured specific address, invisible to netstat,
#    reads released while it stands. Pinned in 620, not left
#    to 579: it is the same host-blind fallback gate as
#    seat 1c, judged from the stop side. The host stands in
#    the record, the configuration and the wait's arguments
#    alike, so no one signature for threading it is dictated.
# 5. The mixed-address seat (Hugo's low on the fixed head):
#    readiness proves a pid and connects to the judged host
#    as two separate facts, never binding them. An own proven
#    listener bound only to 127.0.0.1 beside a foreign
#    acceptor on the judged 127.0.0.2 reads ready on the
#    stranger's answer and rides the adoption road, though
#    the address read already says the proven pid is bound
#    elsewhere. A proven pid whose read address is another
#    specific address is not the listener the connect
#    reached; its own address and a wildcard still are.
#    Where the address cannot be read at all the standing
#    port-only judgement is not re-pinned here: this seat
#    is the address proven another specific one.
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
# Host forms: localhost on both roads, LOCALHOST beside it
# (the contending read knows only the exact lowercase word,
# so the uppercase name keeps the port-only judgement and
# the probe must still resolve the name it was given), and
# an IPv6 ::1 serve where the box honestly binds it - the
# master probe is an IPv4 socket, so those cells demand a
# probe that can ask the configured family, and a box with
# no ::1, or one where IO::Socket::IP does not load, skips
# them named - the module is optional, never a compile-time
# demand of this file. An empty host is not a serve
# input at all: the web settings read it as 127.0.0.1 and
# saving one dies, judged below instead of pinning an
# impossible start. Named residuals: the IPv6 wildcard ::
# and a hostname resolving to a LAN address, neither of
# which a proof leg can promise safely.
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
# MSWin32 skip is the fallback shape, start and release
# alike, whose staged PowerShell is a POSIX shell script:
# the Windows leg never judges the fallback real, the
# forced-Windows legs only, named here so nobody reads the
# forced judgement as a real-leg one.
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

# IO::Socket::IP is optional here (Ryan, 19 Dec 2026): the ::1
# cells run where it loads, and skip named where it does not,
# never taking the whole file down at compile time for a
# family one leg cannot ask.
my $have_socket_ip = eval { require IO::Socket::IP; 1 } ? 1 : 0;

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
# The backlog is wide on purpose: nothing here accepts, and
# the release waits alone probe a standing listener over a
# hundred times, so a narrow backlog would start refusing
# the probe and judge the fixture, never the product.
# Input: address string and an optional port. Output: socket or undef.
sub _listen {
    my ( $addr, $port ) = @_;
    return undef if $addr =~ /:/ && !$have_socket_ip;
    my $class = $addr =~ /:/ ? 'IO::Socket::IP' : 'IO::Socket::INET';
    return $class->new(
        LocalAddr => $addr,
        LocalPort => $port || 0,
        Listen    => 512,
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
    return 0 if $addr =~ /:/ && !$have_socket_ip;
    my $class  = $addr =~ /:/ ? 'IO::Socket::IP' : 'IO::Socket::INET';
    my $socket = $class->new(
        PeerAddr => $addr,
        PeerPort => $port,
        Proto    => 'tcp',
        Timeout  => 2,
    );
    return 0 if !$socket;
    close $socket;
    return 1;
}

# _closed_port($addr)
# A port nothing accepts on, guarded against ephemeral
# reuse: bind one, close it, and ask the wire; a port
# somebody else took inside that interval answers, so it
# is dropped and another drawn, bounded.
# Input: address string. Output: port integer.
sub _closed_port {
    my ($addr) = @_;
    for ( 1 .. 10 ) {
        my $socket = _listen($addr) or die "cannot bind $addr: $!";
        my $port = $socket->sockport;
        close $socket;
        return $port if !_accepts( $addr, $port );
    }
    die "no closed port stood still on $addr\n";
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
    # The configured host stands beside the record and the
    # explicit argument, as it does on a real box, so a fix
    # reading any of the three is judged on its verdict.
    local *Developer::Dashboard::RuntimeManager::_configured_web_host =
      sub { return $opts->{config_host} };
    my $real_addrs = \&Developer::Dashboard::RuntimeManager::_listener_addrs_for_port;
    local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
      $opts->{real_table}
      ? $real_addrs
      : sub { return { map { $_ => [ @{ $addrs->{$_} } ] } keys %{$addrs} } };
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
    # Issue 618 composition: bounded scan commands spawn
    # through GoRoutine too, so only the long-lived serve
    # (and supervisor) child is staged, named by its env
    # marker; every other argv - ss, lsof, netstat, the
    # PowerShell fallback - really runs, or the staged
    # table on PATH is never read and readiness judges
    # an empty world.
    my $real_spawn = \&Developer::Dashboard::GoRoutine::spawn;
    local *Developer::Dashboard::GoRoutine::spawn = sub {
        my ( $argv, $spawn_opts ) = @_;
        my $env = ( $spawn_opts && $spawn_opts->{env} ) || {};
        return $staged
          if $env->{DEVELOPER_DASHBOARD_WEB_SERVICE}
          || $env->{DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR};
        return $real_spawn->(@_);
    };
    my $answer;
    if ( $opts->{real_table} ) {

        # Seat 6: discovery and the address read are the real
        # code whole, only the platform table command on PATH
        # (and, for the PowerShell fallback, the command path
        # itself) is staged, so an address the table carries
        # and the product discards is judged, never a seam.
        if ( $opts->{powershell} ) {
            local *Developer::Dashboard::RuntimeManager::_powershell_command =
              sub { return $opts->{powershell} };
            $answer = $code->();
        }
        else {
            $answer = $code->();
        }
    }
    elsif ( $opts->{real_discovery} ) {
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
            listeners   => [$staged],
            config_host => $host,
            addrs       => { $staged => [ lc $host eq 'localhost' ? '127.0.0.1' : $host ] },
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

# The name controls, both roads. localhost is the word the
# contending read already knows; LOCALHOST is not, so it
# keeps the port-only contending judgement and only the
# probe can lose it - a host-correct probe must resolve the
# name it was given, in the case it was given, on the
# Windows road as much as the POSIX one. Skipped named
# where this box's resolver does not reach a 127.0.0.1
# listener by that name at all, which is a resolver fact,
# not a verdict.
for my $name_host ( 'localhost', 'LOCALHOST' ) {
    SKIP: {
        my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
        my $port = $socket->sockport;
        if ( !_accepts( $name_host, $port ) ) {
            close $socket;
            skip "$name_host does not reach a 127.0.0.1 listener on this box, so the name control is judged where it does", 6;
        }
        close $socket;
        for my $road (@roads) {
            my $name = $road->{name};
            my $listener = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
            my $listener_port = $listener->sockport;
            ok( _accepts( $name_host, $listener_port ),
                "premise ($name): $name_host reaches the loopback listener" );
            my $result = _start( $road, $name_host, $listener_port );
            is( $result->{pid}, $staged,
                "control ($name): an own proven serve configured to $name_host still starts" )
              or diag( 'error: ' . $result->{error} );
            _record_is( $result, $name_host, $listener_port,
                "control ($name): and its record keeps the configured name $name_host" );
            close $listener;
        }
    }
}

# An empty host is no serve input, judged at the config
# that refuses it rather than pinned as an impossible
# start: the settings read falls back to loopback, and
# saving one dies by name.
is( $config->web_settings( merged_config => { web => { host => '' } } )->{host},
    '127.0.0.1',
    'control: an empty configured host reads as 127.0.0.1, never reaches a start' );
ok( !eval { $config->save_global_web_settings( host => '' ); 1 } && $@ =~ /Host cannot be empty/,
    'control: and saving an empty host dies by name' );

# The IPv6 seat, where the box honestly binds ::1. The
# contending read keeps its port-only judgement there by
# design, so what is judged is the probe: an own proven
# ::1 listener, nothing on 127.0.0.1 at that port, must
# start and read ready on either road. At master the probe
# is an IPv4 socket asking 127.0.0.1, so the starts tear
# their own serve down; the readiness cells hold the same
# ground against a fix whose required connect cannot ask
# the configured family.
my $v6_probe = $have_socket_ip ? _listen('::1') : undef;
my $v6_bindable = $v6_probe ? 1 : 0;
close $v6_probe if $v6_probe;
my $v6_skip = !$have_socket_ip
  ? 'IO::Socket::IP does not load on this box, so the IPv6 seat is judged on the legs where it does, never passed here'
  : 'this box will not bind ::1, so the IPv6 seat is judged on the legs that do, never passed here';

SKIP: {
    skip $v6_skip, 10
      if !$v6_bindable;

    for my $road (@roads) {
        my $name = $road->{name};
        my ( $socket, $port );
        for ( 1 .. 10 ) {
            $socket = _listen('::1') or die "cannot bind ::1: $!";
            $port = $socket->sockport;
            last if !_accepts( '127.0.0.1', $port );
            close $socket;
            $socket = undef;
        }
        die "no ::1 port stood alone\n" if !$socket;
        ok( _accepts( '::1', $port ), "premise ($name IPv6): the own listener accepts on ::1:$port" );
        ok( !_accepts( '127.0.0.1', $port ), "premise ($name IPv6): nothing accepts on 127.0.0.1 at that port" );
        my $result = _start( $road, '::1', $port );
        is( $result->{pid}, $staged,
            "620 ($name IPv6): an own proven serve bound to ::1 starts" )
          or diag( 'error: ' . $result->{error} );
        _record_is( $result, '::1', $port,
            "620 ($name IPv6): and the record written names its pid, ::1 and port, pidfile included" );
        is_deeply( $result->{terminated}, [],
            "620 ($name IPv6): and its working child is never torn down for the probe asking the wrong family" );
        close $socket;
    }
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
            windows     => $road->{windows},
            config_host => $host,
            listeners   => $listeners,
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
    is( _ready( $road, [], _closed_port('127.0.0.1'), '127.0.0.1' ), 0,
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

# Seat 3: gate plus host-correct connect, never the gate
# alone. Discovery proves the listener and the record
# matches, but the listener stopped accepting - a hung or
# half-dead serve the socket table still names. At master
# that reads ready in either branch; deleting the accepting
# check from a fix reds here, which is the point.
for my $road (@roads) {
    my $name = $road->{name};
    my $port = _closed_port('127.0.0.1');
    ok( !_accepts( '127.0.0.1', $port ),
        "premise ($name readiness): nothing accepts on the proven listener port" );
    is( _ready( $road, [$staged], $port, '127.0.0.1' ), 0,
        "620 ($name readiness): a proven listener that stopped accepting never reads ready" );
}

SKIP: {
    skip "this box will not bind $other, so the wrong-address readiness seat is judged on the Linux and Windows legs", 6
      if !$other_bindable;

    # The wrong-address form: the record and the
    # configuration name the specific address, discovery
    # proves the listener, and the only socket answering is
    # on 127.0.0.1. A required connect that asks loopback
    # whatever was configured, and no connect at all, both
    # read ready here; only the configured host refused
    # tells the truth.
    for my $road (@roads) {
        my $name = $road->{name};
        my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
        my $port = $socket->sockport;
        ok( _accepts( '127.0.0.1', $port ), "premise ($name readiness): a socket answers on 127.0.0.1" );
        ok( !_accepts( $other, $port ), "premise ($name readiness): nothing accepts on the recorded $other" );
        is( _ready( $road, [$staged], $port, $other ), 0,
            "620 ($name readiness): a proven record on $other never reads ready on a 127.0.0.1 answer" );
        close $socket;
    }
}


# Seat 5: the proven pid bound to the judged address, not
# merely proven somewhere while a stranger answers the host
# judged. Discovery names both listeners and the address
# read says where each is bound, the sockets are real on
# both addresses at one port, and the record and the
# configuration name the specific address alike. The
# adoption road is counted, not judged inside: whether a
# vouched-only listener may mint is 479 ground, what 620
# owns is that this listener never reaches adoption at all.
# Input shape as _ready, with the bound addresses the cell
# gives. Output: readiness boolean and adoption attempts.
sub _ready_bound {
    my ( $road, $listeners, $addrs, $port, $host ) = @_;
    my $adoptions = 0;
    my ($answer) = _with_staged(
        {
            windows     => $road->{windows},
            config_host => $host,
            listeners   => $listeners,
            addrs       => $addrs,
        },
        sub {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::running_web = sub {
                return { pid => $staged, port => $port, host => $host, status => 'running' };
            };
            local *Developer::Dashboard::RuntimeManager::_adopt_ready_listener = sub {
                $adoptions++;
                return;
            };
            return $manager->_web_runtime_ready( $staged, $port ) ? 1 : 0;
        },
    );
    return ( $answer, $adoptions );
}

SKIP: {
    skip "this box will not bind $other, so the mixed-address readiness seat is judged on the Linux and Windows legs", 12
      if !$other_bindable;

    for my $road (@roads) {
        my $name = $road->{name};
        my ( $loop, $specific, $port );
        for ( 1 .. 10 ) {
            $loop = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
            $port = $loop->sockport;
            $specific = _listen( $other, $port );
            last if $specific;
            close $loop;
            $loop = undef;
        }
        die "no one port stood on both addresses\n" if !$specific;
        ok( _accepts( '127.0.0.1', $port ) && _accepts( $other, $port ),
            "premise ($name readiness): real listeners answer 127.0.0.1 and $other at one port" );

        # The fault: the own proven pid is the 127.0.0.1
        # listener, the judged $other answer is a foreign
        # pid discovery also names and the gate refuses.
        my ( $ready, $adoptions ) = _ready_bound(
            $road, [ $staged, $foreign ],
            { $staged => ['127.0.0.1'], $foreign => [$other] },
            $port, $other,
        );
        is( $ready, 0,
            "620 ($name readiness): an own proven listener bound only to 127.0.0.1 never reads ready on a foreign $other answer" );
        is( $adoptions, 0,
            "620 ($name readiness): and it never reaches the adoption road on the stranger's answer" );

        # The same world with the bindings exchanged: a
        # foreign neighbour on another address must not
        # refuse the own serve, or refusing every mixed
        # port would pass the cell above.
        my ($own_ready) = _ready_bound(
            $road, [ $staged, $foreign ],
            { $staged => [$other], $foreign => ['127.0.0.1'] },
            $port, $other,
        );
        is( $own_ready, 1,
            "control ($name readiness): the own proven listener on $other still reads ready beside a foreign 127.0.0.1 neighbour" );
        close $loop;
        close $specific;

        # A wildcard bound address is the judged address
        # too: an exact-equality fix reds here.
        my $wild = _listen('0.0.0.0') or die "cannot bind 0.0.0.0: $!";
        my $wild_port = $wild->sockport;
        ok( _accepts( $other, $wild_port ),
            "premise ($name readiness): the wildcard listener answers $other" );
        my ($wild_ready) = _ready_bound(
            $road, [$staged], { $staged => ['0.0.0.0'] },
            $wild_port, $other,
        );
        is( $wild_ready, 1,
            "control ($name readiness): an own proven wildcard listener reads ready on $other" );
        close $wild;
    }
}

SKIP: {
    skip $v6_skip, 4
      if !$v6_bindable;

    for my $road (@roads) {
        my $name = $road->{name};
        my ( $socket, $port );
        for ( 1 .. 10 ) {
            $socket = _listen('::1') or die "cannot bind ::1: $!";
            $port = $socket->sockport;
            last if !_accepts( '127.0.0.1', $port );
            close $socket;
            $socket = undef;
        }
        die "no ::1 port stood alone\n" if !$socket;
        ok( _accepts( '::1', $port ) && !_accepts( '127.0.0.1', $port ),
            "premise ($name readiness IPv6): own listener on ::1 only" );
        is( _ready( $road, [$staged], $port, '::1' ), 1,
            "620 ($name readiness IPv6): an own proven ::1 serve reads ready, its required connect asking ::1" );
        close $socket;
    }
}

# Readiness loudness at the caller, both branches: the
# restart loop behind _web_runtime_ready, the spawn a seam
# (the start seats above judge the spawn itself), discovery
# proving a listener that never accepts, the poll sleep a
# seam so the bound judged is attempts, never the clock. At
# master the gate alone confirms it and the restart returns
# success; a correct readiness makes the caller fail loud,
# naming the endpoint, inside its bounded attempts.
for my $road (@roads) {
    my $name = $road->{name};
    my $port = _closed_port('127.0.0.1');
    ok( !_accepts( '127.0.0.1', $port ),
        "premise ($name loudness): the proven listener accepts nothing" );
    $manager->_cleanup_web_files;
    my $attempts = 0;
    my ($error) = _with_staged(
        {
            windows     => $road->{windows},
            config_host => '127.0.0.1',
            listeners   => [$staged],
            addrs       => { $staged => ['127.0.0.1'] },
        },
        sub {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
            local *Developer::Dashboard::RuntimeManager::start_web = sub {
                $attempts++;
                return $staged;
            };
            local *Developer::Dashboard::RuntimeManager::running_web = sub {
                return { pid => $staged, port => $port, host => '127.0.0.1', status => 'running' };
            };
            my $pid = eval {
                $manager->_restart_web_with_retry(
                    host => '127.0.0.1', port => $port, workers => 1 );
            };
            return defined $pid ? "returned $pid" : ( $@ || 'no error' );
        },
    );
    $manager->_cleanup_web_files;
    like( $error, qr/Unable to confirm dashboard web service stayed running on 127\.0\.0\.1:$port|exceeded its \d+s time budget on 127\.0\.0\.1:$port/,
        "620 ($name loudness): a proven listener that never accepts fails the restart loud, naming the endpoint" );
    ok( $attempts >= 1 && $attempts <= 20,
        "620 ($name loudness): and the failure is bounded, $attempts attempts and no more" );
}

SKIP: {
    skip 'the Windows release cell stages PowerShell as a POSIX shell script, so the forced-Windows legs judge it, never a real MSWin32 leg', 7
      if $^O eq 'MSWin32';
    skip "this box will not bind $other, so the Windows release seat is judged on the Linux legs", 7
      if !$other_bindable;

    # Seat 4: the release side of the fallback gate,
    # discovery real. Netstat names nobody, the PowerShell
    # fallback would name the standing listener bound only
    # to its configured specific address, and the host
    # stands in the record, the configuration and the waits'
    # arguments alike. At master the fallback is asked only
    # once 127.0.0.1 accepts, which it never does, so the
    # standing listener reads released and the shutdown
    # complete. The proven-only wait stages the proof alone
    # (the gate is 479 ground) so what is judged is the same
    # fallback gate; the poll sleep is a seam, the poll count
    # is the product's own.
    my $powershell = File::Spec->catfile( $home, 'staged-powershell-release' );
    open my $fh, '>', $powershell or die "cannot write $powershell: $!";
    print {$fh} "#!/bin/sh\necho $staged\n";
    close $fh;
    chmod 0755, $powershell or die "cannot chmod $powershell: $!";

    my $socket = _listen($other) or die "cannot bind $other: $!";
    my $port = $socket->sockport;
    ok( _accepts( $other, $port ), "premise (Windows release): the listener stands on $other:$port" );
    ok( !_accepts( '127.0.0.1', $port ), 'premise (Windows release): nothing accepts on 127.0.0.1 at that port' );
    $manager->_write_web_state(
        { pid => $staged, host => $other, port => $port, status => 'running' } );
    my ($verdicts) = _with_staged(
        {
            windows        => 1,
            config_host    => $other,
            real_discovery => 1,
            powershell     => $powershell,
        },
        sub {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
            my $shutdown = $manager->_wait_for_windows_web_shutdown( undef, $port, [], 0, $other );
            my $released = $manager->_wait_for_port_release( $port, $other );
            my $proven_released;
            {
                local *Developer::Dashboard::RuntimeManager::_proven_serve_listeners =
                  sub { return @{ $_[2] || [] } };
                local *Developer::Dashboard::RuntimeManager::_web_start_processes_for_port =
                  sub { return () };
                $proven_released = $manager->_wait_for_windows_proven_port_release( $port, $other );
            }
            return [ $shutdown ? 1 : 0, $released ? 1 : 0, $proven_released ? 1 : 0 ];
        },
    );
    is( $verdicts->[0], 1,
        '620 (Windows release): the shutdown wait still sees a standing listener bound only to its configured address' );
    is( $verdicts->[1], 0,
        '620 (Windows release): a standing specific-address listener netstat cannot see never reads released' );
    is( $verdicts->[2], 0,
        '620 (Windows release): and the proven-only release wait refuses it the same way' );
    close $socket;
    ok( !_accepts( $other, $port ), 'premise (Windows release): the listener is gone' );
    # The fallback tells the truth after the close too: a
    # real Get-NetTCPConnection names nobody for a gone
    # listener, so the control stages that, not the standing
    # answer kept past its world.
    my $nobody = File::Spec->catfile( $home, 'staged-powershell-nobody' );
    open my $nfh, '>', $nobody or die "cannot write $nobody: $!";
    print {$nfh} "#!/bin/sh\nexit 0\n";
    close $nfh;
    chmod 0755, $nobody or die "cannot chmod $nobody: $!";
    my ($free) = _with_staged(
        {
            windows        => 1,
            config_host    => $other,
            real_discovery => 1,
            powershell     => $nobody,
        },
        sub {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::sleep = sub { return 0 };
            return $manager->_wait_for_port_release( $port, $other ) ? 1 : 0;
        },
    );
    $manager->_cleanup_web_files;
    is( $free, 1,
        'control (Windows release): the same port, listener gone, still reads released' );
}

# Seat 6 (Hugo, on the seat-5 head; Ryan's ruling 19 Dec
# 2026): seat 5 binds the proven pid to the judged address
# only where the address read can compare, and that read is
# procfs dotted IPv4 alone. The enumeration tables the other
# roads already run carry the address and it is discarded:
# macOS lsof is asked for the pid field only, Windows netstat
# prints the local address its regex throws away, the
# PowerShell fallback expands the owning pid alone, and an
# IPv6 host or a hostname keeps the port-only judgement
# because the proc hex is never decoded and a name is never
# resolved. Where the table carries an address, readiness
# must match address as well as port - a proven listener on
# another specific address beside a foreign acceptor on the
# judged one is not ready on any road, family included.
# Port-only stands only where the table genuinely carries
# no address for the pid, pinned below as that narrow case,
# never as the default a discarded column falls back to.
#
# Staging, named plainly: discovery and the address read are
# the real code whole here. Only the platform table command
# on PATH is a shim, and each shim answers as the real
# command answers what it was asked: lsof prints the fields
# its -F names and no others (a pid-only ask gets pids only,
# the master shape, and the human table where no -F stands),
# netstat prints its table whole, and the PowerShell shim
# expands pids alone where the command names no address and
# answers table, JSON or CSV where it does, as the real
# Get-NetTCPConnection does. The proc cells stage the table
# and fd paths, the seams the product already names, with
# real table hex. The answering socket is real throughout,
# the identity ground is the standing seam, and the hostname
# is this box's own, resolved by the real resolver, never a
# word the code hard-codes. Ryan's rulings on the visitor
# attack (19 Dec 2026): wildcards are family-strict without
# dual-stack evidence in the table (0.0.0.0 never proves
# ::1, :: never proves 127.0.0.1, lsof * takes its family
# from the t field), the ss road is judged in its real
# shape beside proc, PowerShell ::1 is in (netstat -p tcp
# names no tcpv6, so the fallback carries it), a single
# ConvertTo-Json listener is a bare object, and one pid
# holding two listeners is judged whole, never last-wins. The shims are Perl scripts on
# PATH, so a real MSWin32 leg skips these cells named, as
# the fallback cells above; the forced legs judge them.

my $perl_bin = $^X =~ m{^/} ? $^X : '/usr/bin/perl';

sub _write_shim {
    my ( $dir, $name, $body ) = @_;
    mkdir $dir if !-d $dir;
    my $path = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} "#!$perl_bin\n$body";
    close $fh;
    chmod 0755, $path or die "cannot chmod $path: $!";
    return $path;
}

my $lsof_dir    = File::Spec->catdir( $home, 'shim-lsof' );
my $windows_dir = File::Spec->catdir( $home, 'shim-windows' );
my $empty_dir   = File::Spec->catdir( $home, 'shim-empty' );
mkdir $empty_dir;

_write_shim( $lsof_dir, 'lsof', <<'SHIM' );
use strict;
use warnings;
my $port = $ENV{DD620_PORT} || 0;
my @rows = map { [ split /\|/, $_, 3 ] } split /;/, ( $ENV{DD620_ROWS} || '' );
my $fields;
for my $arg (@ARGV) {
    $fields = ( $fields // '' ) . $1 if $arg =~ /^-F([A-Za-z]*)$/;
}
if ( !defined $fields ) {
    print "COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME\n";
    my $fd = 9;
    for my $row (@rows) {
        my ( $pid, $addr, $type ) = @{$row};
        $fd++;
        $type ||= defined $addr && $addr =~ /:/ ? 'IPv6' : 'IPv4';
        my $name = defined $addr && length $addr ? "$addr:$port (LISTEN)" : 'TCP';
        print "perl $pid user ${fd}u $type 0x1 0t0 TCP $name\n";
    }
    exit 0;
}
$fields = 'pfn' if $fields eq '';
my $fd = 9;
for my $row (@rows) {
    my ( $pid, $addr, $type ) = @{$row};
    $fd++;
    print "p$pid\n" if $fields =~ /p/;
    print "f$fd\n"  if $fields =~ /f/;
    print 't' . ( $type || ( defined $addr && $addr =~ /:/ ? 'IPv6' : 'IPv4' ) ) . "\n"
      if $fields =~ /t/;
    print "n$addr:$port\n"
      if $fields =~ /n/ && defined $addr && length $addr;
}
SHIM

_write_shim( $windows_dir, 'netstat', <<'SHIM' );
use strict;
use warnings;
my $port = $ENV{DD620_PORT} || 0;
print "\nActive Connections\n\n  Proto  Local Address          Foreign Address        State           PID\n";
exit 0 if $ENV{DD620_NOBODY};
for my $row ( map { [ split /\|/, $_, 2 ] } split /;/, ( $ENV{DD620_ROWS} || '' ) ) {
    print "  TCP    $row->[1]:$port           0.0.0.0:0              LISTENING       $row->[0]\n";
}
SHIM

my $powershell_table = _write_shim( $windows_dir, 'powershell-table', <<'SHIM' );
use strict;
use warnings;
my $port    = $ENV{DD620_PORT} || 0;
my $command = join ' ', @ARGV;
my @rows = map { [ split /\|/, $_, 2 ] } split /;/, ( $ENV{DD620_ROWS} || '' );
if ( $command !~ /LocalAddress/ ) {
    print "$_->[0]\n" for @rows;
}
elsif ( $command =~ /ConvertTo-Json/ ) {
    my @json = map { qq{{"LocalAddress":"$_->[1]","LocalPort":$port,"State":"Listen","OwningProcess":$_->[0]}} } @rows;
    # Real ConvertTo-Json: one listener is a bare object,
    # an array only where -AsArray or @() asks for one.
    if ( @json == 1 && $command !~ /-AsArray|\@\s*\(/ ) { print "$json[0]\n" }
    else { print '[' . join( ',', @json ) . "]\n" }
}
elsif ( $command =~ /ConvertTo-Csv/ ) {
    print qq{"LocalAddress","LocalPort","State","OwningProcess"\n};
    print qq{"$_->[1]","$port","Listen","$_->[0]"\n} for @rows;
}
else {
    print "LocalAddress LocalPort State  OwningProcess\n";
    print "------------ --------- -----  -------------\n";
    print "$_->[1] $port Listen $_->[0]\n" for @rows;
}
SHIM

my $ss_dir = File::Spec->catdir( $home, 'shim-ss' );
_write_shim( $ss_dir, 'ss', <<'SHIM' );
use strict;
use warnings;
my $port = $ENV{DD620_PORT} || 0;
print "State  Recv-Q Send-Q Local Address:Port  Peer Address:PortProcess\n";
my $fd = 9;
for my $row ( map { [ split /\|/, $_, 3 ] } split /;/, ( $ENV{DD620_ROWS} || '' ) ) {
    $fd++;
    # Real ss (read on the Linux seat): an IPv4 listener
    # peers 0.0.0.0:*, the IPv6 wildcard stands as * with
    # peer *:*, and 0.0.0.0 is spelled whole, never *.
    # The third field is the quoted comm, perl unless the
    # cell stages another name there.
    my $peer = $row->[1] =~ /:/ || $row->[1] eq '*' ? '*:*' : '0.0.0.0:*';
    my $comm = $row->[2] || 'perl';
    print qq{LISTEN 0      4096       $row->[1]:$port      $peer    users:(("$comm",pid=$row->[0],fd=$fd))\n};
}
SHIM

# _table_ready(\%opts)
# Readiness over the real discovery and address read, one
# staged table at a time: PATH holds only the shim road the
# cell names (no ss beside lsof, nothing beside proc), the
# rows and port ride the environment the shim reads, and
# adoption attempts are counted as seat 5 counts them.
# Input: windows, port, host, path, rows, nobody,
# powershell, proc seams. Output: readiness and adoptions.
sub _table_ready {
    my ($opts) = @_;
    local $ENV{PATH}         = $opts->{path};
    local $ENV{DD620_ROWS}   = $opts->{rows}   // '';
    local $ENV{DD620_PORT}   = $opts->{port};
    local $ENV{DD620_NOBODY} = $opts->{nobody} ? 1 : '';
    my $adoptions = 0;
    my ($answer) = _with_staged(
        {
            windows     => $opts->{windows},
            config_host => $opts->{host},
            real_table  => 1,
            powershell  => $opts->{powershell},
        },
        sub {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::running_web = sub {
                return { pid => $staged, port => $opts->{port},
                    host => $opts->{host}, status => 'running' };
            };
            local *Developer::Dashboard::RuntimeManager::_adopt_ready_listener =
              sub { $adoptions++; return };
            # The lsof and Windows roads stand on boxes with
            # no procfs, so the proc tables are absent there,
            # never this leg real ones naming the fixture
            # socket; the proc cells give their staged tables.
            my $proc = $opts->{proc} || { paths => [], fds => [] };
            local *Developer::Dashboard::RuntimeManager::_listener_socket_table_paths =
              sub { return @{ $proc->{paths} } };
            local *Developer::Dashboard::RuntimeManager::_process_fd_paths =
              sub { return @{ $proc->{fds} } };
            if ( $opts->{aton} ) {
                # The resolver seam the product already takes
                # for every other name (Socket::inet_aton):
                # this box hosts file cannot be staged, so a
                # name resolving elsewhere is staged at the
                # resolver answer, never at the judgement.
                # The probe still connects by the real name.
                require Socket;
                my $packed = Socket::inet_aton( $opts->{aton} );
                local *Socket::inet_aton = sub { return $packed };
                return $manager->_web_runtime_ready( $staged, $opts->{port} ) ? 1 : 0;
            }
            return $manager->_web_runtime_ready( $staged, $opts->{port} ) ? 1 : 0;
        },
    );
    return ( $answer, $adoptions );
}

sub _rows { return join ';', map { join '|', @{$_} } @_ }

SKIP: {
    skip 'the table shims are Perl scripts on PATH, so the forced legs judge the lsof road, never a real MSWin32 leg', 9
      if $^O eq 'MSWin32';

    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ),
        'premise (lsof readiness): the foreign acceptor answers the judged 127.0.0.1' );
    my %base = ( windows => 0, port => $port, host => '127.0.0.1', path => $lsof_dir );
    my ( $ready, $adoptions ) = _table_ready(
        { %base, rows => _rows( [ $staged, '127.0.0.2' ], [ $foreign, '127.0.0.1' ] ) } );
    is( $ready, 0,
        '620 (lsof readiness): a proven listener lsof binds to 127.0.0.2 never reads ready on a foreign 127.0.0.1 answer, the address column is not discarded' );
    is( $adoptions, 0,
        '620 (lsof readiness): and it never reaches adoption on the stranger answer' );
    my ($own) = _table_ready(
        { %base, rows => _rows( [ $staged, '127.0.0.1' ], [ $foreign, '127.0.0.2' ] ) } );
    is( $own, 1,
        'control (lsof readiness): the own proven listener on the judged address still reads ready beside a foreign neighbour' );
    my ($wild) = _table_ready( { %base, rows => _rows( [ $staged, '*', 'IPv4' ] ) } );
    is( $wild, 1,
        'control (lsof readiness): an own proven wildcard listener, lsof naming it *, reads ready' );
    my ($unread) = _table_ready( { %base, rows => _rows( [ $staged, '' ] ) } );
    is( $unread, 1,
        '620 (lsof readiness, the narrow case): a proven pid the table names with no address at all keeps the port-only judgement, and only that case does' );
    # One pid, two listeners, judged whole in either order:
    # a last-address-wins or first-wins parser reds one way.
    my ($joined_first) = _table_ready( { %base,
        rows => _rows( [ $staged, '127.0.0.1' ], [ $staged, '127.0.0.2' ], [ $foreign, '127.0.0.3' ] ) } );
    is( $joined_first, 1,
        'control (lsof joined): an own pid holding the judged address and another, judged row first, reads ready' );
    my ($joined_last) = _table_ready( { %base,
        rows => _rows( [ $staged, '127.0.0.2' ], [ $staged, '127.0.0.1' ], [ $foreign, '127.0.0.3' ] ) } );
    is( $joined_last, 1,
        'control (lsof joined): and with the judged row last, row order never decides' );
    my ($joined_none) = _table_ready( { %base,
        rows => _rows( [ $staged, '127.0.0.2' ], [ $staged, '127.0.0.3' ], [ $foreign, '127.0.0.1' ] ) } );
    is( $joined_none, 0,
        '620 (lsof joined): an own pid holding two other specific addresses never reads ready on the foreign judged answer' );
    close $socket;
}

SKIP: {
    skip 'the table shims are Perl scripts on PATH, so the forced legs judge the Windows tables, never a real MSWin32 leg', 12
      if $^O eq 'MSWin32';

    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ),
        'premise (Windows tables): the foreign acceptor answers the judged 127.0.0.1' );
    my %base = ( windows => 1, port => $port, host => '127.0.0.1', path => $windows_dir );
    my ( $ready, $adoptions ) = _table_ready(
        { %base, rows => _rows( [ $staged, '127.0.0.2' ], [ $foreign, '127.0.0.1' ] ) } );
    is( $ready, 0,
        '620 (netstat readiness): a proven listener netstat binds to 127.0.0.2 never reads ready on a foreign 127.0.0.1 answer' );
    is( $adoptions, 0,
        '620 (netstat readiness): and it never reaches adoption on the stranger answer' );
    my ($own) = _table_ready(
        { %base, rows => _rows( [ $staged, '127.0.0.1' ], [ $foreign, '127.0.0.2' ] ) } );
    is( $own, 1,
        'control (netstat readiness): the own proven listener on the judged address still reads ready' );

    # Netstat names nobody, so the PowerShell fallback is
    # the table, and its LocalAddress binds the same way.
    my ($ps_ready) = _table_ready(
        { %base, nobody => 1, powershell => $powershell_table,
            rows => _rows( [ $staged, '127.0.0.2' ], [ $foreign, '127.0.0.1' ] ) } );
    is( $ps_ready, 0,
        '620 (PowerShell readiness): a proven listener Get-NetTCPConnection binds to 127.0.0.2 never reads ready on a foreign 127.0.0.1 answer' );
    my ($ps_own) = _table_ready(
        { %base, nobody => 1, powershell => $powershell_table,
            rows => _rows( [ $staged, '127.0.0.1' ], [ $foreign, '127.0.0.2' ] ) } );
    is( $ps_own, 1,
        'control (PowerShell readiness): the own proven listener on the judged address still reads ready through the fallback' );
    my ($ps_single) = _table_ready(
        { %base, nobody => 1, powershell => $powershell_table,
            rows => _rows( [ $staged, '127.0.0.1' ] ) } );
    is( $ps_single, 1,
        'control (PowerShell single): the ordinary single own serve reads ready, ConvertTo-Json answering a bare object for one listener, never an array unasked' );
    # The refusal is what proves the bare object was parsed
    # at all: array-only JSON parsing leaves the sole
    # listener address unread, unread keeps port-only, and
    # the own-address control above greens either way.
    my ($ps_single_bad) = _table_ready(
        { %base, nobody => 1, powershell => $powershell_table,
            rows => _rows( [ $staged, '127.0.0.2' ] ) } );
    is( $ps_single_bad, 0,
        '620 (PowerShell single): a sole proven listener the bare object binds to 127.0.0.2 never reads ready on a foreign 127.0.0.1 answer, an unparsed bare object is never port-only' );
    # Joined on each distinct Windows parser, judged row in
    # either order: a hash-overwrite parser, first-wins or
    # last-wins, reds one control on its own road.
    my ($ps_joined_first) = _table_ready(
        { %base, nobody => 1, powershell => $powershell_table,
            rows => _rows( [ $staged, '127.0.0.1' ], [ $staged, '127.0.0.2' ], [ $foreign, '127.0.0.3' ] ) } );
    is( $ps_joined_first, 1,
        'control (PowerShell joined): an own pid holding the judged address and another, judged row first, reads ready through the fallback, no last row wins' );
    my ($ps_joined_last) = _table_ready(
        { %base, nobody => 1, powershell => $powershell_table,
            rows => _rows( [ $staged, '127.0.0.2' ], [ $staged, '127.0.0.1' ], [ $foreign, '127.0.0.3' ] ) } );
    is( $ps_joined_last, 1,
        'control (PowerShell joined): and with the judged row last, row order never decides, no first row wins' );
    my ($net_joined) = _table_ready( { %base,
        rows => _rows( [ $staged, '127.0.0.1' ], [ $staged, '127.0.0.2' ], [ $foreign, '127.0.0.3' ] ) } );
    is( $net_joined, 1,
        'control (netstat joined): an own pid holding the judged address and another reads ready, no last row wins' );
    my ($net_joined_last) = _table_ready( { %base,
        rows => _rows( [ $staged, '127.0.0.2' ], [ $staged, '127.0.0.1' ], [ $foreign, '127.0.0.3' ] ) } );
    is( $net_joined_last, 1,
        'control (netstat joined): and with the judged row last, row order never decides, no first row wins' );
    close $socket;
}

SKIP: {
    skip 'the table shims are Perl scripts on PATH, so the forced legs judge the hostname road, never a real MSWin32 leg', 3
      if $^O eq 'MSWin32';
    require Socket;
    require Sys::Hostname;
    my $name   = Sys::Hostname::hostname();
    my $packed = $name && lc $name ne 'localhost' ? Socket::inet_aton($name) : undef;
    my $ip     = $packed ? Socket::inet_ntoa($packed) : undef;
    my $socket = $ip ? _listen($ip) : undef;
    if ( !$socket || !_accepts( $name, $socket->sockport ) ) {
        close $socket if $socket;
        skip 'this box hostname does not resolve to a bindable IPv4 address it answers by name, so the hostname seat is judged where it does', 3;
    }
    my $port  = $socket->sockport;
    my $other_addr = $ip eq '127.0.0.2' ? '127.0.0.3' : '127.0.0.2';
    ok( _accepts( $name, $port ),
        "premise (hostname readiness): $name resolves to $ip and the foreign acceptor answers by that name" );
    my %base = ( windows => 0, port => $port, host => $name, path => $lsof_dir );
    my ($ready) = _table_ready(
        { %base, rows => _rows( [ $staged, $other_addr ], [ $foreign, $ip ] ) } );
    is( $ready, 0,
        '620 (hostname readiness): a proven listener on another specific address never reads ready on a foreign answer at the address the configured hostname resolves to' );
    my ($own) = _table_ready(
        { %base, rows => _rows( [ $staged, $ip ], [ $foreign, $other_addr ] ) } );
    is( $own, 1,
        'control (hostname readiness): the own proven listener at the resolved address still reads ready by name' );
    close $socket;
}

# _proc_table($port, @rows)
# One staged procfs: the tcp and tcp6 tables in real table
# hex and the fd links attributing each inode, the seams
# the product names. Rows are pid, table and address hex.
# Input: port and rows. Output: the proc seams.
my $proc_count = 0;
sub _proc_table {
    my ( $port, @rows ) = @_;
    require File::Path;
    my $dir = File::Spec->catdir( $home, 'proc620-' . ++$proc_count );
    File::Path::make_path($dir);
    my %lines = ( tcp => [], tcp6 => [] );
    my @fds;
    my $inode = 620000;
    for my $row (@rows) {
        my ( $pid, $table, $hex ) = @{$row};
        $inode++;
        push @{ $lines{$table} },
          sprintf( '  0: %s:%04X %s:0000 0A 00000000:00000000 00:00000000 00000000  1000 0 %d 1 0000000000000000 100 0 0 10 0',
            $hex, $port, '0' x length $hex, $inode );
        my $fd_dir = File::Spec->catdir( $dir, $pid, 'fd' );
        File::Path::make_path($fd_dir);
        my $fd = File::Spec->catfile( $fd_dir, 3 + scalar @fds );
        symlink "socket:[$inode]", $fd or die "cannot link $fd: $!";
        push @fds, $fd;
    }
    my @paths;
    for my $table (qw(tcp tcp6)) {
        my $path = File::Spec->catfile( $dir, $table );
        open my $fh, '>', $path or die "cannot write $path: $!";
        print {$fh} "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n";
        print {$fh} "$_\n" for @{ $lines{$table} };
        close $fh;
        push @paths, $path;
    }
    return { paths => \@paths, fds => \@fds };
}

SKIP: {
    skip 'the table shims and proc fd links are POSIX staging, so the forced legs judge the ss road, never a real MSWin32 leg', 4
      if $^O eq 'MSWin32';
    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ),
        'premise (ss readiness): the foreign acceptor answers the judged 127.0.0.1' );
    # Linux in its real shape: ss is primary discovery and
    # proc stands beside it, both tables naming the same
    # addresses. Either honest read passes; a dispatch that
    # lets ss presence drop the address read, or discards
    # the ss column it took instead, reds the refusal.
    my %base = ( windows => 0, port => $port, host => '127.0.0.1', path => $ss_dir );
    my ($ready) = _table_ready( { %base,
        rows => _rows( [ $staged, '127.0.0.2' ], [ $foreign, '127.0.0.1' ] ),
        proc => _proc_table( $port, [ $staged, 'tcp', '0200007F' ], [ $foreign, 'tcp', '0100007F' ] ) } );
    is( $ready, 0,
        '620 (ss readiness): a proven listener bound to 127.0.0.2 never reads ready on a foreign 127.0.0.1 answer through ss discovery' );
    my ($own) = _table_ready( { %base,
        rows => _rows( [ $staged, '127.0.0.1' ], [ $foreign, '127.0.0.2' ] ),
        proc => _proc_table( $port, [ $staged, 'tcp', '0100007F' ], [ $foreign, 'tcp', '0200007F' ] ) } );
    is( $own, 1,
        'control (ss readiness): the own proven listener on the judged address still reads ready' );
    my ($joined) = _table_ready( { %base,
        rows => _rows( [ $staged, '127.0.0.1' ], [ $staged, '127.0.0.2' ] ),
        proc => _proc_table( $port, [ $staged, 'tcp', '0100007F' ], [ $staged, 'tcp', '0200007F' ] ) } );
    is( $joined, 1,
        'control (ss joined): an own pid holding two listeners, two fds, reads ready on the judged one' );
    close $socket;
}

SKIP: {
    skip 'the table shims and proc fd links are POSIX staging, so the forced legs judge the IPv6 tables, never a real MSWin32 leg', 20
      if $^O eq 'MSWin32';
    skip $v6_skip, 20
      if !$v6_bindable;

    my ( $socket, $v4_socket, $port );
    for ( 1 .. 10 ) {
        $socket = _listen('::1') or die "cannot bind ::1: $!";
        $port = $socket->sockport;
        $v4_socket = _listen( '127.0.0.1', $port );
        last if $v4_socket;
        close $socket;
        $socket = undef;
    }
    die "no one port stood on ::1 and 127.0.0.1\n" if !$v4_socket;
    ok( _accepts( '::1', $port ) && _accepts( '127.0.0.1', $port ),
        'premise (IPv6 tables): real acceptors answer ::1 and 127.0.0.1 at one port' );
    my %lsof = ( windows => 0, port => $port, host => '::1', path => $lsof_dir );
    my ($ready) = _table_ready(
        { %lsof, rows => _rows( [ $staged, '[::2]' ], [ $foreign, '[::1]' ] ) } );
    is( $ready, 0,
        '620 (lsof IPv6): a proven listener lsof binds to ::2 never reads ready on a foreign ::1 answer' );
    my ($own) = _table_ready(
        { %lsof, rows => _rows( [ $staged, '[::1]' ], [ $foreign, '[::2]' ] ) } );
    is( $own, 1,
        'control (lsof IPv6): the own proven ::1 listener still reads ready' );

    # Proc hex, each 32-bit word little-endian as the kernel
    # writes it: ::1, ::2, the wildcard, and 127.0.0.1.
    my $h1   = '00000000000000000000000001000000';
    my $h2   = '00000000000000000000000002000000';
    my $hw   = '0' x 32;
    my %proc = ( windows => 0, port => $port, host => '::1', path => $empty_dir );
    my ($p_ready) = _table_ready( { %proc,
        proc => _proc_table( $port, [ $staged, 'tcp6', $h2 ], [ $foreign, 'tcp6', $h1 ] ) } );
    is( $p_ready, 0,
        '620 (proc IPv6): a proven listener the tcp6 table binds to ::2 never reads ready on a foreign ::1 answer, the hex is decoded, not waved through' );
    my ($p_own) = _table_ready( { %proc,
        proc => _proc_table( $port, [ $staged, 'tcp6', $h1 ], [ $foreign, 'tcp6', $h2 ] ) } );
    is( $p_own, 1,
        'control (proc IPv6): the own proven ::1 listener still reads ready' );
    my ($p_wild) = _table_ready( { %proc,
        proc => _proc_table( $port, [ $staged, 'tcp6', $hw ], [ $foreign, 'tcp6', $h1 ] ) } );
    is( $p_wild, 1,
        'control (proc IPv6): an own proven :: wildcard listener reads ready on ::1' );
    my ($family) = _table_ready( { %proc,
        proc => _proc_table( $port, [ $staged, 'tcp', '0100007F' ], [ $foreign, 'tcp6', $h1 ] ) } );
    is( $family, 0,
        '620 (proc family): a proven IPv4 127.0.0.1 listener never reads ready on a foreign ::1 answer, loopback is not one address across families' );
    my ($family_back) = _table_ready( { %proc, host => '127.0.0.1',
        proc => _proc_table( $port, [ $staged, 'tcp6', $h1 ], [ $foreign, 'tcp', '0100007F' ] ) } );
    is( $family_back, 0,
        '620 (proc family): and a proven ::1 listener never reads ready on a foreign 127.0.0.1 answer either' );
    # Wildcards family-strict, no dual-stack evidence in
    # the table, either direction, with own-family controls.
    my ($w4_on6) = _table_ready( { %proc,
        proc => _proc_table( $port, [ $staged, 'tcp', '00000000' ], [ $foreign, 'tcp6', $h1 ] ) } );
    is( $w4_on6, 0,
        '620 (wildcard family): a proven 0.0.0.0 listener never proves a foreign ::1 answer' );
    my ($w6_on4) = _table_ready( { %proc, host => '127.0.0.1',
        proc => _proc_table( $port, [ $staged, 'tcp6', $hw ], [ $foreign, 'tcp', '0100007F' ] ) } );
    is( $w6_on4, 0,
        '620 (wildcard family): a proven :: listener never proves 127.0.0.1 without dual-stack evidence in the table' );
    my ($w4_own) = _table_ready( { %proc, host => '127.0.0.1',
        proc => _proc_table( $port, [ $staged, 'tcp', '00000000' ] ) } );
    is( $w4_own, 1,
        'control (wildcard family): an own 0.0.0.0 listener still reads ready on 127.0.0.1' );
    my ($star4_on6) = _table_ready(
        { %lsof, rows => _rows( [ $staged, '*', 'IPv4' ], [ $foreign, '[::1]' ] ) } );
    is( $star4_on6, 0,
        '620 (lsof star family): lsof * with t IPv4 never proves ::1, the family comes from the t field' );
    my ($star6) = _table_ready(
        { %lsof, rows => _rows( [ $staged, '*', 'IPv6' ] ) } );
    is( $star6, 1,
        'control (lsof star family): lsof * with t IPv6 reads ready on ::1' );
    my ($star6_on4) = _table_ready(
        { %lsof, host => '127.0.0.1', rows => _rows( [ $staged, '*', 'IPv6' ], [ $foreign, '127.0.0.1' ] ) } );
    is( $star6_on4, 0,
        '620 (lsof star family): and t IPv6 * never proves 127.0.0.1' );
    # Windows ::1 through the fallback that can name it.
    my %win6 = ( windows => 1, port => $port, host => '::1', path => $windows_dir,
        nobody => 1, powershell => $powershell_table );
    my ($ps6) = _table_ready(
        { %win6, rows => _rows( [ $staged, '::2' ], [ $foreign, '::1' ] ) } );
    is( $ps6, 0,
        '620 (PowerShell IPv6): a proven listener Get-NetTCPConnection binds to ::2 never reads ready on a foreign ::1 answer' );
    my ($ps6_own) = _table_ready(
        { %win6, rows => _rows( [ $staged, '::1' ], [ $foreign, '::2' ] ) } );
    is( $ps6_own, 1,
        'control (PowerShell IPv6): the own proven ::1 listener reads ready on Windows through the fallback' );
    # Host spellings judge as the address, never the string.
    my $expanded = '0000:0000:0000:0000:0000:0000:0000:0001';
    my ($exp_bad) = _table_ready(
        { %lsof, host => $expanded, rows => _rows( [ $staged, '[::2]' ], [ $foreign, '[::1]' ] ) } );
    is( $exp_bad, 0,
        '620 (IPv6 spellings): an expanded configured ::1 is still bound by the table, never port-only for its spelling' );
    my ($exp_own) = _table_ready(
        { %lsof, host => $expanded, rows => _rows( [ $staged, '[::1]' ] ) } );
    is( $exp_own, 1,
        'control (IPv6 spellings): the expanded host reads ready on its own ::1 listener, no string equality' );
    # The refusal is what proves the bracketed host compared
    # at all: an incomparable host keeps port-only and the
    # own-listener control below greens either way.
    my ($bracket_bad) = _table_ready(
        { %lsof, host => '[::1]', rows => _rows( [ $staged, '[::2]' ], [ $foreign, '[::1]' ] ) } );
    is( $bracket_bad, 0,
        '620 (IPv6 spellings): a bracketed configured [::1] is still bound by the table, a proven ::2 listener never reads ready on a foreign ::1 answer for its spelling' );
    my ($bracket) = _table_ready(
        { %lsof, host => '[::1]', rows => _rows( [ $staged, '[::1]' ] ) } );
    is( $bracket, 1,
        'control (IPv6 spellings): a bracketed configured [::1] reads ready on its own listener' );
    close $socket;
    close $v4_socket;
}


# Seat 7 (Hugo PR688, the blocker; Ryan 19 Dec 2026):
# readiness binds the proven pid to the judged address, the
# Windows start never did. It takes the listener set
# unfiltered, gates identity on the spawn anchor, and mints
# running if the judged host accepts - so an own proven
# listener bound off the judged address or in the other
# family, beside a stranger accepting on the judged one,
# records host judged, status running, on the stranger
# answer, the record a later stop proves from. POSIX is
# mostly held by its foreign refusal, but not where the
# stranger is absent from discovery and the host form
# (IPv6) keeps every listener contending: the proven set
# itself must stand on the judged host on either road.
# Discovery and the bound addresses are the standing seams
# here (seat 6 judges every real table parser); the socket
# answering the judged host is real, the probe never stubbed,
# and a refusal is judged whole - loud, no record, no success.

{
    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ),
        'premise (Windows start): the stranger accepts the judged 127.0.0.1' );
    my $bad = _start( $roads[1], '127.0.0.1', $port,
        { listeners => [ $staged, $foreign ],
          addrs => { $staged => ['127.0.0.2'], $foreign => ['127.0.0.1'] } } );
    ok( !defined $bad->{pid} && $bad->{error} =~ /Unable to start/,
        '620 (Windows start): a proven listener bound only to 127.0.0.2 never starts on a foreign 127.0.0.1 answer, and the failure is loud' )
      or diag( 'pid: ' . ( $bad->{pid} // 'undef' ) . ' error: ' . $bad->{error} );
    _no_record( $bad,
        '620 (Windows start): and it mints no web state and no pidfile on the stranger answer' );
    my $own = _start( $roads[1], '127.0.0.1', $port,
        { listeners => [ $staged, $foreign ],
          addrs => { $staged => ['127.0.0.1'], $foreign => ['127.0.0.2'] } } );
    is( $own->{pid}, $staged,
        'control (Windows start): the own proven listener on the judged address still starts beside a foreign neighbour' )
      or diag( 'error: ' . $own->{error} );
    _record_is( $own, '127.0.0.1', $port,
        'control (Windows start): and its record names pid, host and port whole' );
    my $wild = _start( $roads[1], '127.0.0.1', $port,
        { listeners => [$staged], addrs => { $staged => ['0.0.0.0'] } } );
    is( $wild->{pid}, $staged,
        'control (Windows start): an own proven 0.0.0.0 wildcard still starts on 127.0.0.1' )
      or diag( 'error: ' . $wild->{error} );
    close $socket;
}

SKIP: {
    skip $v6_skip, 9
      if !$v6_bindable;
    my $socket = _listen('::1') or die "cannot bind ::1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '::1', $port ),
        'premise (start IPv6): the stranger accepts the judged ::1' );
    my $bad = _start( $roads[1], '::1', $port,
        { listeners => [ $staged, $foreign ],
          addrs => { $staged => ['::2'], $foreign => ['::1'] } } );
    ok( !defined $bad->{pid} && $bad->{error} =~ /Unable to start/,
        '620 (Windows start IPv6): a proven ::2 listener never starts on a foreign ::1 answer' )
      or diag( 'pid: ' . ( $bad->{pid} // 'undef' ) . ' error: ' . $bad->{error} );
    _no_record( $bad, '620 (Windows start IPv6): and it mints nothing' );
    my $family = _start( $roads[1], '::1', $port,
        { listeners => [ $staged, $foreign ],
          addrs => { $staged => ['127.0.0.1'], $foreign => ['::1'] } } );
    ok( !defined $family->{pid} && $family->{error} =~ /Unable to start/,
        '620 (Windows start family): a proven IPv4 listener never starts on a foreign ::1 answer, the misbind road itself' )
      or diag( 'pid: ' . ( $family->{pid} // 'undef' ) . ' error: ' . $family->{error} );
    # POSIX consistency: the stranger is absent from
    # discovery, so no foreign refusal can save it, and an
    # IPv6 host keeps every listener contending today.
    my $posix = _start( $roads[0], '::1', $port,
        { listeners => [$staged], addrs => { $staged => ['::2'] } } );
    ok( !defined $posix->{pid} && $posix->{error} =~ /Unable to start/,
        '620 (POSIX start): a proven ::2 listener never starts on an undiscovered ::1 answer, the proven set is judged, not only the foreign one' )
      or diag( 'pid: ' . ( $posix->{pid} // 'undef' ) . ' error: ' . $posix->{error} );
    _no_record( $posix, '620 (POSIX start): and it mints nothing either' );
    my $own = _start( $roads[1], '::1', $port,
        { listeners => [$staged], addrs => { $staged => ['::1'] } } );
    is( $own->{pid}, $staged,
        'control (Windows start IPv6): the own proven ::1 listener still starts' )
      or diag( 'error: ' . $own->{error} );
    my $wild = _start( $roads[1], '::1', $port,
        { listeners => [$staged], addrs => { $staged => ['::'] } } );
    is( $wild->{pid}, $staged,
        'control (Windows start IPv6): an own proven :: wildcard still starts on ::1, own family' )
      or diag( 'error: ' . $wild->{error} );
    my $posix_own = _start( $roads[0], '::1', $port,
        { listeners => [$staged], addrs => { $staged => ['::1'] } } );
    is( $posix_own->{pid}, $staged,
        'control (POSIX start): the own proven ::1 listener still starts' )
      or diag( 'error: ' . $posix_own->{error} );
    close $socket;
}

SKIP: {
    require Socket;
    require Sys::Hostname;
    my $name   = Sys::Hostname::hostname();
    my $packed = $name && lc $name ne 'localhost' ? Socket::inet_aton($name) : undef;
    my $ip     = $packed ? Socket::inet_ntoa($packed) : undef;
    my $socket = $ip ? _listen($ip) : undef;
    if ( !$socket || !_accepts( $name, $socket->sockport ) ) {
        close $socket if $socket;
        skip 'this box hostname does not resolve to a bindable IPv4 address it answers by name, so the hostname start is judged where it does', 4;
    }
    my $port = $socket->sockport;
    my $else = $ip eq '127.0.0.2' ? '127.0.0.3' : '127.0.0.2';
    ok( _accepts( $name, $port ),
        "premise (hostname start): $name resolves to $ip and the stranger answers by that name" );
    my $bad = _start( $roads[1], $name, $port,
        { listeners => [ $staged, $foreign ],
          addrs => { $staged => [$else], $foreign => [$ip] } } );
    ok( !defined $bad->{pid} && $bad->{error} =~ /Unable to start/,
        '620 (Windows hostname start): a proven listener off the resolved address never starts on a foreign answer by name' )
      or diag( 'pid: ' . ( $bad->{pid} // 'undef' ) . ' error: ' . $bad->{error} );
    _no_record( $bad, '620 (Windows hostname start): and it mints nothing' );
    my $own = _start( $roads[1], $name, $port,
        { listeners => [$staged], addrs => { $staged => [$ip] } } );
    is( $own->{pid}, $staged,
        'control (Windows hostname start): the own proven listener at the resolved address still starts by name' )
      or diag( 'error: ' . $own->{error} );
    close $socket;
}

# Seat 8 (Hugo PR688 finding 2, same low): the readiness
# tables can still drop or spoof an address. A partial
# first table short-circuits the next, so a pid it misses
# reads genuinely addressless and keeps port-only even
# where the next table names it - judged on the reachable
# road, proc attributing the foreign pid only while ss
# names both (hidepid, unreadable fds, a parser miss);
# netstat and PowerShell, and ss and lsof, take their
# candidate set from the first table that answers, so a
# candidate missing there is never judged at all, and
# their parse misses are the cells below. ss: an IPv4
# device suffix discards the address, every pid= in the
# line is taken whole so a quoted comm can spoof the own
# pid in discovery and in the address read alike, and *
# (real ss: the IPv6 wildcard, peer *:*; 0.0.0.0 spelled
# whole) is mapped to 0.0.0.0 with no family evidence.
# localhost is hard-coded 127.0.0.1 while the probe
# resolves the name, judged at the resolver seam the
# product already takes for other names. Named untestable
# here, never passed: IPv6 zone ids. A zone stands only on
# a link-local address (::1%lo is invalid on the Linux
# seat, read live), no proof leg can promise a fe80
# listener safely, and the probe must really connect, so
# fe80::1 on one interface proving another stays Hugo
# named residual until a leg can stage it honestly.

SKIP: {
    skip 'the table shims and proc fd links are POSIX staging, so the forced legs judge the parser seats, never a real MSWin32 leg', 11
      if $^O eq 'MSWin32';
    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ),
        'premise (parsers): the foreign acceptor answers the judged 127.0.0.1' );
    my %ss = ( windows => 0, port => $port, host => '127.0.0.1', path => $ss_dir );
    my ($partial) = _table_ready( { %ss,
        rows => _rows( [ $staged, '127.0.0.2' ], [ $foreign, '127.0.0.1' ] ),
        proc => _proc_table( $port, [ $foreign, 'tcp', '0100007F' ] ) } );
    is( $partial, 0,
        '620 (partial table): proc attributing the foreign pid only never makes the proven pid addressless where ss binds it to 127.0.0.2, tables merge until every candidate is named' );
    my ($partial_own) = _table_ready( { %ss,
        rows => _rows( [ $staged, '127.0.0.1' ], [ $foreign, '127.0.0.2' ] ),
        proc => _proc_table( $port, [ $foreign, 'tcp', '0200007F' ] ) } );
    is( $partial_own, 1,
        'control (partial table): the own listener ss names on the judged address still reads ready beside a partial proc' );
    my ($device) = _table_ready( { %ss,
        rows => _rows( [ $staged, '127.0.0.2%lo' ], [ $foreign, '127.0.0.1' ] ) } );
    is( $device, 0,
        '620 (ss device): 127.0.0.2%lo is 127.0.0.2, a device suffix never discards the address into port-only' );
    my ($device_own) = _table_ready( { %ss,
        rows => _rows( [ $staged, '127.0.0.1%lo' ] ) } );
    is( $device_own, 1,
        'control (ss device): the own 127.0.0.1%lo listener still reads ready' );
    my ($spoof) = _table_ready( { %ss,
        rows => _rows( [ $foreign, '127.0.0.1', "pid=$staged" ] ) } );
    is( $spoof, 0,
        '620 (ss comm spoof): a stranger whose quoted comm is pid=own is never discovered as the own listener, users is parsed structurally' );
    my ($spoof_joined) = _table_ready( { %ss,
        rows => _rows( [ $staged, '127.0.0.2' ], [ $foreign, '127.0.0.1', "pid=$staged" ] ) } );
    is( $spoof_joined, 0,
        '620 (ss comm spoof): and the spoofed comm never attributes the stranger judged address to the own 127.0.0.2 pid in the address read either' );
    my ($spoof_own) = _table_ready( { %ss,
        rows => _rows( [ $staged, '127.0.0.1', 'pid=1' ], [ $foreign, '127.0.0.2' ] ) } );
    is( $spoof_own, 1,
        'control (ss comm): an own listener with an odd comm still reads ready by its structural pid' );
    my ($star) = _table_ready( { %ss,
        rows => _rows( [ $staged, '*' ], [ $foreign, '127.0.0.1' ] ) } );
    is( $star, 0,
        '620 (ss star): ss * is the IPv6 wildcard and never proves a foreign 127.0.0.1 answer, never 0.0.0.0 by guess' );
    my %local = ( windows => 0, port => $port, host => 'localhost', path => $lsof_dir );
    my ($local_own) = _table_ready(
        { %local, rows => _rows( [ $staged, '127.0.0.1' ] ) } );
    is( $local_own, 1,
        'control (localhost): the ordinary own loopback serve still reads ready by name' );
    my ($local_moved) = _table_ready(
        { %local, aton => '127.0.0.2',
          rows => _rows( [ $staged, '127.0.0.1' ], [ $foreign, '127.0.0.2' ] ) } );
    is( $local_moved, 0,
        '620 (localhost resolver): where the resolver gives localhost 127.0.0.2, a proven 127.0.0.1 listener never reads ready on the hard-coded word' );
    close $socket;
}

SKIP: {
    skip 'the table shims are POSIX staging, so the forced legs judge the ss star family, never a real MSWin32 leg', 3
      if $^O eq 'MSWin32';
    skip $v6_skip, 3
      if !$v6_bindable;
    my $socket = _listen('::1') or die "cannot bind ::1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '::1', $port ),
        'premise (ss star): an acceptor answers the judged ::1' );
    my %ss = ( windows => 0, port => $port, host => '::1', path => $ss_dir );
    my ($star) = _table_ready( { %ss, rows => _rows( [ $staged, '*' ] ) } );
    is( $star, 1,
        '620 (ss star): an own ss * wildcard reads ready on ::1, its own family' );
    my ($wild4) = _table_ready( { %ss,
        rows => _rows( [ $staged, '0.0.0.0' ], [ $foreign, '[::1]' ] ) } );
    is( $wild4, 0,
        'control (ss star): a spelled 0.0.0.0 still never proves ::1' );
    close $socket;
}


# Hostile read (19 Dec 2026): a foreign listener is refused,
# never killed. The standing seats stage a dead synthetic
# foreign pid beside a socket this process owns, so a kill
# aimed at that pid would be invisible. Here the stranger
# is a real separate process holding the judged socket, its
# real pid in discovery, on either road: the start fails
# loud, tears down only its own spawn, and the stranger
# still stands alive and accepting after the refusal.
{
    my $script = File::Spec->catfile( $home, 'foreign-listener.pl' );
    open my $sfh, '>', $script or die "cannot write $script: $!";
    print {$sfh} <<'CHILD';
use strict;
use warnings;
use IO::Socket::INET;
my $s = IO::Socket::INET->new( LocalAddr => '127.0.0.1', LocalPort => 0,
    Listen => 512, Proto => 'tcp' ) or die $!;
print $s->sockport . "\n";
STDOUT->flush;
sleep 120;
CHILD
    close $sfh;
    my $real = open my $cfh, '-|', $^X, $script;
    die "cannot spawn the foreign listener: $!" if !$real;
    my $port = <$cfh>;
    chomp $port if defined $port;
    ok( $port && kill( 0, $real ) && _accepts( '127.0.0.1', $port ),
        'premise (foreign alive): a real separate process holds and accepts the judged 127.0.0.1' );
    for my $road (@roads) {
        my $name = $road->{name};
        my $bad  = _start( $road, '127.0.0.1', $port,
            { listeners => [ $staged, $real ],
              addrs => { $staged => ['127.0.0.2'], $real => ['127.0.0.1'] } } );
        ok( !defined $bad->{pid} && $bad->{error} =~ /Unable to start|staging failed/,
            "620 ($name foreign alive): the start is refused loud, never minted on the stranger" )
          or diag( 'pid: ' . ( $bad->{pid} // 'undef' ) . ' error: ' . $bad->{error} );
        is_deeply( $bad->{terminated}, [$staged],
            "620 ($name foreign alive): only the own spawn is torn down" );
        ok( kill( 0, $real ) && _accepts( '127.0.0.1', $port ),
            "620 ($name foreign alive): the foreign process still stands alive and accepting after the refusal, never killed" );
    }
    kill 'TERM', $real;
    close $cfh;
}

# Hostile read (19 Dec 2026): real ss does not escape a
# quote in comm (read live on the Linux seat: a listener
# named x",pid=999001, prints users:(("x",pid=999001,",
# pid=REAL,fd=3)), the name inside the 15 character comm
# bound). A parser taking the first quoted name and the
# pid after it takes the stranger chosen pid whole, so
# the comm spoof seat is judged in that exact shape, not
# only a comm spelled pid=own with no quote.
SKIP: {
    skip 'the table shims are POSIX staging, so the forced legs judge the ss comm shape, never a real MSWin32 leg', 3
      if $^O eq 'MSWin32';
    my $socket = _listen('127.0.0.1') or die "cannot bind 127.0.0.1: $!";
    my $port = $socket->sockport;
    ok( _accepts( '127.0.0.1', $port ),
        'premise (ss quoted comm): the stranger accepts the judged 127.0.0.1' );
    my %ss = ( windows => 0, port => $port, host => '127.0.0.1', path => $ss_dir );
    my ($spoof) = _table_ready( { %ss,
        rows => _rows( [ $foreign, '127.0.0.1', qq{x",pid=$staged,} ] ) } );
    is( $spoof, 0,
        '620 (ss quoted comm): a stranger whose comm closes the quote and names pid=own is never the own listener, the structural pid is the tuple own' );
    my ($own) = _table_ready( { %ss, rows => _rows( [ $staged, '127.0.0.1' ] ) } );
    is( $own, 1,
        'control (ss quoted comm): the ordinary own listener still reads ready through ss' );
    close $socket;
}


done_testing();

__END__

=head1 NAME

t/1208-issue620-readiness-identity.t - readiness proves the own instance on its configured host

=head1 SYNOPSIS

prove -Ilib -Iblib/lib -Iblib/arch t/1208-issue620-readiness-identity.t

=head1 DESCRIPTION

A proven listener bound only to its configured specific address,
a bare foreign 127.0.0.1 acceptor beside an empty configured
address, the Windows listener fallback behind the same probe
from the start side and the release side alike, loopback,
wildcard, localhost, LOCALHOST, empty-host and ::1 cells, bare
TCP readiness where discovery proved nobody, a proven listener
that stopped accepting, a proven record answered only on the
wrong address, an own proven listener bound to another specific
address beside a foreign acceptor on the judged one, and the restart caller failing loud and bounded
behind readiness, and the address every enumeration table
carries matched, never discarded: lsof, netstat,
Get-NetTCPConnection, proc IPv6 hex and family, and a
resolved hostname, port-only only where the table names
no address at all - the POSIX and Windows starts and both
readiness branches alike, the record written judged whole on
every start. Real sockets throughout
and the accepting probe never stubbed; spawn, listing,
discovery and bound addresses are the 479 seams t/09 stages,
staged per cell so no judgement passes by accident.

=head1 PURPOSE

Pin issue 620: the configured host is the host judged, readiness
is the identity gate plus a host-correct connect and never either
alone, and a bare TCP answer is never the own instance.

=head1 WHY IT EXISTS

At merged 479 the accepting probe connects to 127.0.0.1 whatever
host was configured, so an own LAN-bound serve is torn down by
its own start on either road, a foreign loopback acceptor can
stage a serve configured elsewhere, the Windows PowerShell
fallback is never asked for a listener bound only to its
configured address, so the same standing listener reads released
at stop, readiness takes a bare connect as own where discovery
named nobody, and a proven listener that stopped accepting still
reads ready on the gate alone.

=head1 WHEN TO USE

When changing serve staging, readiness, listener discovery or
the accepting probe.

=head1 HOW TO USE

Run with prove as above. Windows is in: the Windows roads are
forced and staged as t/09 forces them, so every leg judges
them, and the POSIX roads force is_windows off the same way.
What stays issue 579 is netstat address filtering, unproven
PID adoption and generation handoff, none of them pinned here.
A box that will not bind 127.0.0.2 or ::1, or where
IO::Socket::IP does not load, skips those cells named, a real
MSWin32 leg skips the shell-script fallback cells named (the fallback is judged on the forced legs only, never
real), and a skip is not a pass. The IPv6 wildcard and a
LAN-resolving hostname are named residuals in the file header.

=head1 WHAT USES IT

The issue 620 TDD cycle.

=head1 EXAMPLES

A serve configured to 127.0.0.2 with its listener there starts
and is recorded on either road; the same start with only a
foreign 127.0.0.1 acceptor fails loud and records nothing; a
proven listener that stopped accepting is not ready, and the
restart behind it dies naming the endpoint.

=cut
