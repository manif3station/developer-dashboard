use strict;
use warnings;

# A socket send on a connection the peer has already closed must
# not kill this test process before the assertion that names the
# failure runs.
$SIG{PIPE} = 'IGNORE';

use Test::More;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Select ();
use IO::Socket::INET ();
use POSIX qw(WNOHANG);
use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Time::HiRes qw(sleep time);

use Local::WebSocketProbe ();

require Developer::Dashboard::WebSocket;

# ----------------------------------------------------------------
# Issue 595, family G (lifecycle core): the WebSocket server moves
# from a plain go() engine thread in the caller's process to a
# companion process the parent spawns, which binds its own
# listener (Ryan's ruling of 19 Dec 2026: the child binds, the
# control channel is an inherited pipe pair, parent-crash teardown
# is judged inside 10 seconds, no automatic restart). This file
# pins lifecycle outcomes only, through the existing public
# surface - WebSocket->new, start, stop, port, producer_count,
# the file-based ws-setup-fail / ws-setup-block seams in the
# sessions root, and the wire itself. No companion API is
# invented: the companion is observed the way an operator would
# observe it, as the process that owns the listening socket
# (/proc on Linux, lsof on macOS, netstat -ano on Windows).
#
# That observation is also the premise discipline. Today the
# listener is bound by the caller and served on a thread, so the
# socket owner is this test process itself. Every destructive
# cell is guarded on the owner being a different process first:
# while the owner is $$, the premise cell reds by name and the
# destructive cells skip with the named reason, counted in the
# plan - this file never kills itself to prove a point. The
# parent-crash cell carries the same premise (companion pid is
# not the parent pid), because an in-process server dying with
# its parent would otherwise green the teardown cells for the
# wrong reason.
#
# There is deliberately no thread guard in this file. The whole
# ticket is that realtime must not need interpreter threads, so
# on a threadless perl these cells judge, and today they red at
# the start (go() cannot start an engine thread) rather than
# skip. A skip is never a pass.
#
# Cells:
# 1. ws-setup-fail: start dies carrying the setup error, inside
#    the lifecycle bound, and holds nothing afterwards - no
#    listener owner, the port bindable again.
# 2. ws-setup-block past setup_seconds: start dies naming the
#    timeout, bounded, nothing held, and the cancelled
#    generation never appears once the block would have expired
#    (an orphaned companion finishing setup late must not serve).
# 3. Stop and restart: a serving companion is the one listener
#    owner and is not this process; stop is confirmed inside 10
#    seconds (companion process gone, not a zombie, port
#    bindable); a second stop repeats the clean verdict without
#    hanging (the issue 479 discipline); restart on the same
#    object serves from a fresh companion process.
# 4. Parent crash, staged real: a real parent perl process
#    starts the server and reports its pid and port through a
#    file; the parent is killed with SIGKILL (process termination
#    on Windows, where kill 9 is TerminateProcess); within 10
#    seconds no companion stands, the port is bindable, and no
#    listener owner remains. The mechanism (control-channel EOF,
#    with PDEATHSIG or a job object only as extras) is not
#    judged here, only the outcome and Ryan's bound - a pin that
#    greens on a platform extra alone would say nothing about
#    macOS, which has only EOF.
# 5. Companion crash: the companion is killed outright; the port
#    is unheld inside 10 seconds, nothing restarts it silently
#    (no new listener, no serving, over a watching window), the
#    death is loud by the time stop() has answered (a warning on
#    the parent's stderr, or producer_count / stop dying naming
#    it), stop after the crash is bounded, the zombie is reaped,
#    and a second stop repeats the first verdict.
#
# A neighbour process - a plain listening perl that records any
# signal it receives and answers with its own pid - stands for
# the whole file and is judged after every cell: alive, answering
# as itself, unsignalled. On Windows a termination cannot be
# recorded by the neighbour, so alive-and-answering as the same
# pid is the judgement there; the signal cell still runs and
# still means no recorded signal.
#
# RECOMPOSE-547, named cell by cell (Iris pin attack fault 6,
# 19 Dec 2026; tagging only, nothing below is weakened). 547 may
# terminate TLS on a second listener, in the companion or in a
# process in front of it, so the one-port, one-owner census in
# this file is the 595 shape and not the final surface. The
# cells tagged [RECOMPOSE-547] in their names must be recomposed
# when 547 merges, never relaxed to at-least-one:
#   - stop/restart: "exactly one process owns the listener"
#     before stop, and the same cell after restart;
#   - parent crash: "exactly one process owns the listener
#     before the crash";
#   - companion crash: "exactly one process owns the listener".
# Each must then name every listener 547 adds (its port, its one
# owning process, and which process that is meant to be) and
# keep the parent-holds-no-copy judgement per listener. The
# release cells beside them - setup-fail and setup-block owners
# [], the bounded port-release cells after stop, final stop,
# parent crash and companion crash, and the cancelled-generation
# cell - judge the named websocket port only; 547 must extend
# them to its second port, or a TLS listener could stand orphaned
# while this file greens. A 547 head that reds a tagged cell by
# design is a recompose signal, not a reason to drop the cell.
#
# Other recompose seams named for the red record: 573
# (revocation transport is family F, not here), 574/479 (the stop
# verdict set after 547 teardown), 593 (the spawn API's inherited
# handle list is family E). Producer orphan judgement under
# companion crash needs a live producer and stands in the fuller
# family G round; this core file judges the companion, the port
# and the neighbour.
#
# Port release is bounded, never instant (Iris fault 5): after a
# failure, a stop or a crash the owner census [] is the deciding
# judgement and bindability is the operating system's release
# confirmation, polled together inside 10 seconds, because a
# socket the kernel is still tearing down red an instant bind
# over a correct stop (the timing-unstable bindable-after-stop
# cell in the first red record). Neither half alone passes: a
# bindable port with a standing owner, or no owner over a port
# still unbindable at the bound, reds. The one deliberate shape
# is the cancelled generation: any owner seen there fails at
# once, because polling for release would forgive a late server
# that served and died inside the window; only bindability over
# a census that stays [] gets the bound. Limit, named: the census
# is the platform's own table (/proc, lsof, netstat); where it
# cannot be read it answers [] and bindability carries the cell,
# so a proof leg must show its census actually judging (the
# exactly-one cells above are that show - they cannot pass on an
# unread census).
#
# RED RECORD, threaded Linux at e782b8623 plus the pin-attack
# fixes, 19 Dec 2026, 5 subtests, 55 cells, 5 red cells, 7 named
# skips, 29 seconds: stop/restart 5 (listener owner is the caller
# itself), 8 (that process is not gone when stop returns) and 14
# (the restart is the same caller again), parent crash 4 (owner
# is the parent), companion crash 4 (owner is the caller, so its
# 7 destructive cells skip by name). The once timing-unstable
# bindable-after-stop cell (stop/restart 9) is bounded now, census
# [] and bindable together inside 10 seconds, and greened in this
# run - one run, so stability is claimed no further than that.
# Every release cell greened; the four [RECOMPOSE-547] exactly-one
# cells greened on today's one listener, which is the census
# showing it can judge. Windows, macOS lsof and threadless unrun
# at this head.
#
# One fixture home serves the whole file: the folder registry is
# a process-wide singleton, so a second home in the same process
# would poison the first one's paths. Every wait is bounded and
# reds a cell rather than hanging a leg.
# ----------------------------------------------------------------

plan tests => 5;

my $WINDOWS = $^O eq 'MSWin32' ? 1 : 0;
my $SCRATCH = tempdir( CLEANUP => 1 );

my @SERVERS;
my %CHILDREN;    # pids this file spawned and has not reaped
my %REAPED;

END {
    # Cleanup on every path: no server, neighbour or staged
    # parent outlives the file, whatever the cells found.
    for my $server (@SERVERS) { eval { $server->stop }; }
    for my $pid ( keys %CHILDREN ) {
        next if $REAPED{$pid} || $pid == $$;
        kill 9, $pid if kill( 0, $pid );
    }
}

# ----------------------------------------------------------------
# Small bounded helpers
# ----------------------------------------------------------------

# Runs $code under an alarm bound. Returns (completed, result,
# error, elapsed). A hang becomes a named error, never a hung leg.
sub _bounded {
    my ( $seconds, $code ) = @_;
    my $began = time();
    my $result;
    my $ok = eval {
        local $SIG{ALRM} = sub { die "bound of $seconds seconds reached\n" };
        alarm($seconds);
        $result = $code->();
        alarm(0);
        1;
    };
    my $error = $@ || '';
    alarm(0);
    return ( $ok ? 1 : 0, $result, $error, time() - $began );
}

sub _alive {
    my ($pid) = @_;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid <= 0;
    return 1 if kill( 0, $pid );
    return $!{EPERM} ? 1 : 0;
}

# The port can be bound again by a fresh listener. SO_REUSEADDR
# on POSIX only, so a TIME_WAIT accepted socket cannot fake a
# held port while a live listener still refuses the bind; on
# Windows SO_REUSEADDR would allow hijacking a live listener, so
# it is never set there.
sub _bindable {
    my ($port) = @_;
    my %args = (
        LocalAddr => '127.0.0.1',
        LocalPort => $port,
        Listen    => 1,
        Proto     => 'tcp',
    );
    $args{ReuseAddr} = 1 if !$WINDOWS;
    my $sock = IO::Socket::INET->new(%args);
    return 0 if !$sock;
    close $sock;
    return 1;
}

# Polls $check until it returns true or the deadline passes.
# Returns (met, elapsed).
sub _within {
    my ( $seconds, $check ) = @_;
    my $began    = time();
    my $deadline = $began + $seconds;
    while (1) {
        return ( 1, time() - $began ) if $check->();
        return ( 0, time() - $began ) if time() >= $deadline;
        sleep 0.1;
    }
}

# ----------------------------------------------------------------
# Who owns the listening socket, observed from outside the product
# ----------------------------------------------------------------

sub _listener_owners {
    my ($port) = @_;
    return _owners_via_netstat($port) if $WINDOWS;
    return _owners_via_proc($port)    if -f '/proc/net/tcp';
    return _owners_via_lsof($port);
}

sub _owners_via_proc {
    my ($port) = @_;
    my %inode;
    for my $table ( '/proc/net/tcp', '/proc/net/tcp6' ) {
        open my $fh, '<', $table or next;
        while ( my $line = <$fh> ) {
            my @f = split ' ', $line;
            next if @f < 10 || $f[3] ne '0A';    # 0A is LISTEN
            my ( undef, $hexport ) = split /:/, $f[1];
            next if !defined $hexport || hex($hexport) != $port;
            $inode{ $f[9] } = 1;
        }
        close $fh;
    }
    return () if !%inode;
    my @owners;
    opendir my $proc, '/proc' or return ();
    my @pids = grep { /\A\d+\z/ } readdir $proc;
    closedir $proc;
    for my $pid (@pids) {
        opendir my $fds, "/proc/$pid/fd" or next;
        my @fds = readdir $fds;
        closedir $fds;
        for my $fd (@fds) {
            my $target = readlink "/proc/$pid/fd/$fd";
            next if !defined $target;
            if ( $target =~ /\Asocket:\[(\d+)\]\z/ && $inode{$1} ) {
                push @owners, $pid + 0;
                last;
            }
        }
    }
    return @owners;
}

sub _owners_via_lsof {
    my ($port) = @_;
    my ($lsof) = grep { -x } ( '/usr/sbin/lsof', '/usr/bin/lsof', '/opt/homebrew/bin/lsof' );
    $lsof = 'lsof' if !$lsof;
    open my $fh, '-|', $lsof, '-nP', "-iTCP:$port", '-sTCP:LISTEN', '-t' or return ();
    my @owners;
    while ( my $line = <$fh> ) {
        push @owners, $1 + 0 if $line =~ /\A(\d+)\s*\z/;
    }
    close $fh;
    my %seen;
    return grep { !$seen{$_}++ } @owners;
}

sub _owners_via_netstat {
    my ($port) = @_;
    open my $fh, '-|', 'netstat', '-ano', '-p', 'TCP' or return ();
    my @owners;
    while ( my $line = <$fh> ) {
        if ( $line =~ /\A\s*TCP\s+\S+:(\d+)\s+\S+\s+LISTENING\s+(\d+)/i && $1 == $port ) {
            push @owners, $2 + 0;
        }
    }
    close $fh;
    my %seen;
    return grep { !$seen{$_}++ } @owners;
}

# Bounded port release after a failure, a stop or a crash:
# owners [] is deciding, bindability confirms the kernel let go,
# and both must hold in the same sample inside $seconds. Returns
# (released, owners_arrayref_at_last_sample, elapsed). An instant
# bind here was the timing-unstable cell of the first red record.
sub _port_released_within {
    my ( $port, $seconds ) = @_;
    my @owners;
    my ( $met, $elapsed ) = _within(
        $seconds,
        sub {
            @owners = _listener_owners($port);
            return !@owners && _bindable($port);
        }
    );
    return ( $met, \@owners, $elapsed );
}

# The cancelled generation's shape, deliberately not a release
# poll: any listener owner seen fails at once and is returned, so
# a late server that served and died inside the window can never
# be forgiven by waiting for it to go. Only bindability, over a
# census that stays [] at every sample, gets the bound.
sub _port_never_taken_within {
    my ( $port, $seconds ) = @_;
    my $deadline = time() + $seconds;
    while (1) {
        my @owners = _listener_owners($port);
        return ( 0, \@owners ) if @owners;
        return ( 1, \@owners ) if _bindable($port);
        return ( 0, \@owners ) if time() >= $deadline;
        sleep 0.1;
    }
}

# ----------------------------------------------------------------
# Fixture home and the wire check (the t/1084 shapes)
# ----------------------------------------------------------------

my %FIXTURE;

sub _fixture {
    return \%FIXTURE if $FIXTURE{paths};
    my $home = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    %FIXTURE = ( home => $home, paths => $paths, config => $config );
    return \%FIXTURE;
}

# Polls the websocket port for up to $seconds: returns
# (handshake_ok, first_status_frame). The status command from a
# loopback peer needs no session; its first snapshot is the first
# status frame, so serving is judged on the wire, never on a
# return value alone.
sub _serve_check {
    my ( $ws_port, $seconds ) = @_;
    my $deadline       = time() + $seconds;
    my $handshake_seen = 0;
    while ( time() < $deadline ) {
        my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($ws_port);
        if ( $sock && defined $status && $status =~ /101/ ) {
            $handshake_seen = 1;
            Local::WebSocketProbe::ws_send_text( $sock, 'ws:cmd@d2.ws.status' );
            my $until = time() + 3;
            $until = $deadline if $deadline < $until;
            while ( time() < $until ) {
                my ( $op, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
                next if !defined $op;
                if ( defined $payload && $payload =~ /d2\.ws\.status/ ) {
                    close $sock;
                    return ( 1, $payload );
                }
            }
            close $sock;
        }
        else {
            close $sock if $sock;
        }
        sleep 0.25;
    }
    return ( $handshake_seen ? 1 : 0, undef );
}

sub _server_on_free_port {
    my ( $f, %args ) = @_;
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $f->{config},
        { host => '127.0.0.1', websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new( paths => $f->{paths}, %args );
    push @SERVERS, $server;
    return ( $server, $port );
}

sub _plant_seam {
    my ( $f, $name, $content ) = @_;
    my $root = $f->{paths}->sessions_root;
    make_path($root) if !-d $root;
    my $path = File::Spec->catfile( $root, $name );
    open my $fh, '>', $path or die "plant $name: $!";
    print {$fh} $content if defined $content;
    close $fh;
    return $path;
}

# ----------------------------------------------------------------
# Real child processes: the neighbour and the staged parent
# ----------------------------------------------------------------

sub _write_script {
    my ( $name, $body ) = @_;
    my $path = File::Spec->catfile( $SCRATCH, $name );
    open my $fh, '>', $path or die "write $name: $!";
    print {$fh} $body;
    close $fh;
    return $path;
}

# Spawns this perl on $script with @args, stdio to $log, and
# returns the real process id. POSIX forks and execs at once;
# Windows uses system(1, ...) so the child is a real process,
# never a fork pseudo-process whose termination would prove
# nothing about a companion.
sub _spawn_perl {
    my ( $script, $log, @args ) = @_;
    my @inc = map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC;
    my @cmd = ( $^X, @inc, $script, @args );
    local $ENV{D2_595_LOG} = $log;
    my $pid;
    if ($WINDOWS) {
        $pid = system( 1, @cmd );
        die "spawn $script failed: $!" if !$pid || $pid < 0;
    }
    else {
        $pid = fork();
        die "fork for $script failed: $!" if !defined $pid;
        if ( $pid == 0 ) {
            open STDIN,  '<', '/dev/null';
            open STDOUT, '>>', $log;
            open STDERR, '>>', $log;
            { exec @cmd }
            POSIX::_exit(127);
        }
    }
    $CHILDREN{$pid} = 1;
    return $pid;
}

sub _child_exited {
    my ($pid) = @_;
    return 1 if $REAPED{$pid};
    if ( !$WINDOWS ) {
        my $done = waitpid( $pid, WNOHANG );
        if ( $done == $pid ) { $REAPED{$pid} = 1; return 1; }
        return 0;
    }
    return _alive($pid) ? 0 : 1;
}

# Waits for a ready file, stopping early if the child that should
# write it has already exited. Returns its content or undef.
sub _wait_ready {
    my ( $path, $seconds, $pid ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        if ( -f $path ) {
            open my $fh, '<', $path or return undef;
            my $content = do { local $/; <$fh> };
            close $fh;
            return $content if defined $content && $content =~ /\S/;
        }
        return undef if defined $pid && _child_exited($pid);
        sleep 0.1;
    }
    return undef;
}

my $NEIGHBOUR_SCRIPT = _write_script( 'neighbour.pl', <<'PERL' );
use strict;
use warnings;
$SIG{PIPE} = 'IGNORE';
if ( $ENV{D2_595_LOG} ) {
    open STDOUT, '>>', $ENV{D2_595_LOG};
    open STDERR, '>>', $ENV{D2_595_LOG};
}
use IO::Select ();
use IO::Socket::INET ();
my ( $port, $ready, $signals ) = @ARGV;
for my $name (qw(TERM INT HUP)) {
    next if !exists $SIG{$name};
    $SIG{$name} = sub {
        if ( open my $fh, '>>', $signals ) { print {$fh} "$name\n"; close $fh; }
    };
}
my $listener = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => $port, Listen => 8, Proto => 'tcp',
) or die "neighbour bind $port: $!";
open my $rf, '>', $ready or die "neighbour ready: $!";
print {$rf} "$$\n";
close $rf;
my $select = IO::Select->new($listener);
while (1) {
    next if !$select->can_read(0.2);
    my $client = $listener->accept or next;
    print {$client} "neighbour $$\n";
    close $client;
}
PERL

my %NEIGHBOUR;

sub _neighbour {
    return \%NEIGHBOUR if $NEIGHBOUR{pid};
    my $port    = Local::WebSocketProbe::free_port();
    my $ready   = File::Spec->catfile( $SCRATCH, 'neighbour.ready' );
    my $signals = File::Spec->catfile( $SCRATCH, 'neighbour.signals' );
    my $log     = File::Spec->catfile( $SCRATCH, 'neighbour.log' );
    my $pid     = _spawn_perl( $NEIGHBOUR_SCRIPT, $log, $port, $ready, $signals );
    _wait_ready( $ready, 15, $pid );
    %NEIGHBOUR = ( pid => $pid, port => $port, signals => $signals );
    return \%NEIGHBOUR;
}

# (answering_as_itself, recorded_signals)
sub _neighbour_state {
    my $n    = _neighbour();
    my $sock = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $n->{port}, Proto => 'tcp', Timeout => 3,
    );
    my $banner = '';
    if ($sock) {
        my $select = IO::Select->new($sock);
        if ( $select->can_read(3) ) {
            my $chunk = '';
            sysread( $sock, $chunk, 200 );
            $banner = $chunk // '';
        }
        close $sock;
    }
    my $signals = '';
    if ( open my $fh, '<', $n->{signals} ) {
        $signals = do { local $/; <$fh> } // '';
        close $fh;
    }
    my $itself = ( _alive( $n->{pid} ) && $banner =~ /\Aneighbour \Q$n->{pid}\E\n/ ) ? 1 : 0;
    return ( $itself, $signals );
}

sub _judge_neighbour {
    my ($where) = @_;
    my ( $itself, $signals ) = _neighbour_state();
    ok( $itself, "$where: the neighbour process is alive and answering as itself" );
    is( $signals, '', "$where: the neighbour recorded no signal" );
    return;
}

# ----------------------------------------------------------------
# 1. Setup failure
# ----------------------------------------------------------------

subtest 'ws-setup-fail: start dies loud and holds nothing' => sub {
    plan tests => 6;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    _neighbour();
    my ( $server, $port ) = _server_on_free_port($f);
    my $seam = _plant_seam( $f, 'ws-setup-fail' );

    my ( $completed, undef, $error, $elapsed ) = _bounded( 15, sub { $server->start } );
    unlink $seam;

    ok( !$completed && $error =~ /ws-setup-fail/,
        'setup-fail: start dies carrying the setup error, not a silent or generic failure' )
      or diag "start error: $error";
    cmp_ok( $elapsed, '<=', 10, 'setup-fail: the failed start answers inside 10 seconds' );
    my ( $released, $owners ) = _port_released_within( $port, 10 );
    is_deeply( $owners, [], 'setup-fail: no process owns the websocket listener afterwards (census [] deciding)' );
    ok( $released, 'setup-fail: the websocket port is bindable again within 10 seconds - nothing held' );
    _judge_neighbour('setup-fail');
};

# ----------------------------------------------------------------
# 2. Setup that blocks past the bound
# ----------------------------------------------------------------

subtest 'ws-setup-block: bounded start failure, cancelled generation never serves' => sub {
    plan tests => 7;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    my ( $server, $port ) = _server_on_free_port( $f, setup_seconds => 1 );
    # Four seconds: safely past this object's one-second setup
    # wait, short enough to observe the block expire.
    my $seam  = _plant_seam( $f, 'ws-setup-block', "4\n" );
    my $began = time();

    my ( $completed, undef, $error, $elapsed ) = _bounded( 15, sub { $server->start } );

    ok( !$completed && $error =~ /did not complete within 1 seconds/,
        'setup-block: start dies naming the setup timeout' )
      or diag "start error: $error";
    cmp_ok( $elapsed, '<=', 10, 'setup-block: the failed start answers inside 10 seconds' );
    my ( $released, $owners ) = _port_released_within( $port, 10 );
    is_deeply( $owners, [], 'setup-block: no process owns the websocket listener after the failure (census [] deciding)' );
    ok( $released, 'setup-block: the websocket port is bindable again within 10 seconds - nothing held' );

    # Wait past the block's expiry, seam removed: a companion
    # left running by the failed start would finish setup here
    # and take the port. It must never appear.
    unlink $seam;
    my $wait = $began + 7 - time();
    sleep $wait if $wait > 0;
    my ( $never_taken, $late ) = _port_never_taken_within( $port, 10 );
    ok( $never_taken,
        'setup-block: the cancelled generation never serves after its setup would have returned - any owner fails at once, only bindability over a census that stays [] is bounded' )
      or diag "late listener owners: @$late";
    kill 9, grep { $_ != $$ } @$late;    # hygiene only, after the judgement
    _judge_neighbour('setup-block');
};

# ----------------------------------------------------------------
# 3. Confirmed stop, second stop, fresh restart
# ----------------------------------------------------------------

subtest 'stop confirmed inside 10 seconds, second stop repeats, restart is a fresh companion' => sub {
    plan tests => 18;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    my ( $server, $port ) = _server_on_free_port($f);

    my ( $started, undef, $start_error ) = _bounded( 30, sub { $server->start } );
    ok( $started, 'stop/restart: start succeeds' ) or diag "start error: $start_error";
    my ( $handshake, $frame ) = $started ? _serve_check( $port, 20 ) : ( 0, undef );
    ok( $handshake, 'stop/restart: a client handshake completes with 101' );
    ok( $frame,     'stop/restart: the first status frame arrives on the wire' );

    my @owners = $started ? _listener_owners($port) : ();
    is( scalar @owners, 1,
        'stop/restart [RECOMPOSE-547]: exactly one process owns the listener - the companion binds, the parent holds no copy' )
      or diag "listener owners: @owners";
    my $companion = @owners == 1 ? $owners[0] : undef;
    ok( defined $companion && $companion != $$,
        'stop/restart premise: the companion is a different process from the caller' )
      or diag 'listener owner is ' . ( defined $companion ? $companion : 'nobody' ) . ", caller is $$";

    my ( $stopped, undef, $stop_error, $stop_elapsed ) = _bounded( 15, sub { $server->stop } );
    ok( $stopped, 'stop/restart: stop returns the clean verdict' ) or diag "stop error: $stop_error";
    cmp_ok( $stop_elapsed, '<=', 10, 'stop/restart: stop is confirmed inside 10 seconds' );
    ok( defined $companion && !_alive($companion),
        'stop/restart: the companion process is gone when stop returns - exit confirmed and reaped, no zombie' );
    my ( $released, $standing ) = _port_released_within( $port, 10 );
    ok( $released,
        'stop/restart: no listener owner stands and the websocket port is bindable again within 10 seconds of stop (census [] deciding)' )
      or diag "listener owners after stop: @$standing";

    my ( $again, undef, $again_error, $again_elapsed ) = _bounded( 15, sub { $server->stop } );
    ok( $again == $stopped && $again_elapsed <= 10,
        'stop/restart: a second stop repeats the verdict without hanging (479)' )
      or diag "second stop error: $again_error";

    my ( $restarted, undef, $restart_error ) = _bounded( 30, sub { $server->start } );
    ok( $restarted, 'stop/restart: restart on the same object succeeds' )
      or diag "restart error: $restart_error";
    my ( $handshake2, $frame2 ) = $restarted ? _serve_check( $port, 20 ) : ( 0, undef );
    ok( $handshake2 && $frame2, 'stop/restart: the restarted server serves on the wire' );
    my @owners2 = $restarted ? _listener_owners($port) : ();
    is( scalar @owners2, 1, 'stop/restart [RECOMPOSE-547]: exactly one process owns the listener after restart' )
      or diag "listener owners after restart: @owners2";
    my $fresh = @owners2 == 1 ? $owners2[0] : undef;
    ok( defined $fresh && defined $companion && $fresh != $companion && $fresh != $$,
        'stop/restart: the restart is a fresh companion process, not the old one and not the caller' )
      or diag 'first companion ' . ( $companion // 'none' ) . ', restarted owner ' . ( $fresh // 'none' ) . ", caller $$";

    my ( $final, undef, $final_error, $final_elapsed ) = _bounded( 15, sub { $server->stop } );
    ok( $final && $final_elapsed <= 10, 'stop/restart: the final stop is clean inside 10 seconds' )
      or diag "final stop error: $final_error";
    my ( $released2, $standing2 ) = _port_released_within( $port, 10 );
    ok( $released2,
        'stop/restart: no listener owner stands and the websocket port is bindable again within 10 seconds at the end' )
      or diag "listener owners at the end: @$standing2";
    _judge_neighbour('stop/restart');
};

# ----------------------------------------------------------------
# 4. Parent crash, staged real
# ----------------------------------------------------------------

my $PARENT_SCRIPT = _write_script( 'parent.pl', <<'PERL' );
use strict;
use warnings;
$SIG{PIPE} = 'IGNORE';
if ( $ENV{D2_595_LOG} ) {
    open STDOUT, '>>', $ENV{D2_595_LOG};
    open STDERR, '>>', $ENV{D2_595_LOG};
}
use Developer::Dashboard::PathRegistry ();
use Developer::Dashboard::WebSocket ();
use Time::HiRes qw(sleep);
my ($ready) = @ARGV;
my $paths  = Developer::Dashboard::PathRegistry->new_from_all_folders;
my $server = Developer::Dashboard::WebSocket->new( paths => $paths );
$server->start;
open my $rf, '>', "$ready.tmp" or die "parent ready: $!";
print {$rf} "$$\n" . $server->port . "\n";
close $rf;
rename "$ready.tmp", $ready or die "parent ready rename: $!";
sleep 1 while 1;
PERL

subtest 'parent killed outright: no orphan companion or held port inside 10 seconds' => sub {
    plan tests => 11;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $f->{config},
        { host => '127.0.0.1', websocket_port => $port } );
    my $ready = File::Spec->catfile( $SCRATCH, 'parent.ready' );
    my $log   = File::Spec->catfile( $SCRATCH, 'parent.log' );
    unlink $ready;
    my $parent = _spawn_perl( $PARENT_SCRIPT, $log, $ready );

    my $reported = _wait_ready( $ready, 30, $parent );
    my ( $reported_pid, $reported_port ) =
      defined $reported ? ( $reported =~ /\A(\d+)\n(\d+)\n/ ) : ( undef, undef );
    ok( defined $reported_pid && $reported_pid == $parent && $reported_port == $port,
        'parent crash: the real parent process started the server and reported its pid and port' )
      or diag "parent $parent reported: " . ( $reported // 'nothing' ) . " (log $log)";

    my ( $handshake, $frame ) = defined $reported_pid ? _serve_check( $port, 20 ) : ( 0, undef );
    ok( $handshake && $frame, 'parent crash: the server serves on the wire before the crash' );
    my @owners = defined $reported_pid ? _listener_owners($port) : ();
    is( scalar @owners, 1, 'parent crash [RECOMPOSE-547]: exactly one process owns the listener before the crash' )
      or diag "listener owners: @owners";
    my $companion = @owners == 1 ? $owners[0] : undef;
    ok( defined $companion && $companion != $parent,
        'parent crash premise: the companion is not the parent process, so teardown cannot green by dying with it' )
      or diag 'listener owner is ' . ( $companion // 'nobody' ) . ", parent is $parent";
    ok( defined $companion && $companion != $$,
        'parent crash premise: the companion is not this test process either' );

    # The crash itself: SIGKILL on POSIX; on Windows kill 9 is
    # TerminateProcess, the same no-cleanup shape. Nothing is
    # simulated and no stop is offered first.
    my $killed_at = time();
    kill 9, $parent if _alive($parent);
    my ($parent_dead) = _within( 10, sub { _child_exited($parent) } );
    ok( $parent_dead, 'parent crash: the parent process is dead and reaped' );

    my $remain = 10 - ( time() - $killed_at );
    $remain = 0 if $remain < 0;
    my ($companion_gone) = _within( $remain,
        sub { defined $companion && !_alive($companion) } );
    ok( $companion_gone,
        'parent crash: no orphan companion stands within 10 seconds of the parent kill' );
    $remain = 10 - ( time() - $killed_at );
    $remain = 0 if $remain < 0;
    my ( $port_free, $standing ) = _port_released_within( $port, $remain );
    ok( $port_free,
        'parent crash: no listener owner stands and the websocket port is bindable again within the same 10 seconds (census [] deciding)' )
      or diag "listener owners inside the bound: @$standing";
    my @after = _listener_owners($port);
    is_deeply( \@after, [], 'parent crash: no process owns the websocket listener afterwards' );
    kill 9, grep { $_ != $$ } @after;    # hygiene only, after the judgement
    _judge_neighbour('parent crash');
};

# ----------------------------------------------------------------
# 5. Companion crash
# ----------------------------------------------------------------

subtest 'companion killed outright: loud, no silent restart, stop bounded' => sub {
    plan tests => 13;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    my ( $server, $port ) = _server_on_free_port($f);

    my ( $started, undef, $start_error ) = _bounded( 30, sub { $server->start } );
    ok( $started, 'companion crash: start succeeds' ) or diag "start error: $start_error";
    my ( $handshake, $frame ) = $started ? _serve_check( $port, 20 ) : ( 0, undef );
    ok( $handshake && $frame, 'companion crash: the server serves on the wire before the crash' );
    my @owners = $started ? _listener_owners($port) : ();
    is( scalar @owners, 1, 'companion crash [RECOMPOSE-547]: exactly one process owns the listener' )
      or diag "listener owners: @owners";
    my $companion = @owners == 1 ? $owners[0] : undef;
    my $distinct = defined $companion && $companion != $$ ? 1 : 0;
    ok( $distinct,
        'companion crash premise: the companion is a different process from the caller, so it can be killed at all' )
      or diag 'listener owner is ' . ( $companion // 'nobody' ) . ", caller is $$";

  SKIP: {
        if ( !$distinct ) {
            # The guard the whole cell turns on: today the owner
            # is this process, and killing it would kill the
            # test, not pin a companion. Stop cleanly and skip
            # the destructive cells by name, counted exactly.
            eval { $server->stop };
            skip 'no companion process stands apart from the caller to kill (premise cell above is the red)', 7;
        }

        # Collect every fact with the parent's stderr captured,
        # and assert only after it is restored: TAP failure
        # output travels on stderr and must neither be swallowed
        # nor fake the product's loudness.
        my $capture = File::Spec->catfile( $SCRATCH, 'companion-crash.stderr' );
        open my $saved, '>&', \*STDERR or die "save stderr: $!";
        open STDERR, '>', $capture    or die "capture stderr: $!";

        kill 9, $companion;
        my ($unheld) = _within( 10, sub { !_listener_owners($port) } );

        # No automatic restart (ruling 5): watch past any
        # supervisor pause the in-process shape ever used. A new
        # listener or a completed handshake in this window is a
        # silent restart hiding the fault.
        my $restarted = 0;
        my $deadline  = time() + 5;
        while ( time() < $deadline ) {
            if ( _listener_owners($port) ) { $restarted = 1; last; }
            sleep 0.25;
        }
        my ( $late_handshake, undef ) = $restarted ? ( 1, undef ) : _serve_check( $port, 2 );

        # Give the parent its ordinary chances to notice - a
        # registry read, then stop - and keep every error they
        # answer with. Loud means the death is named on one of
        # these surfaces or on stderr by the time stop answers;
        # a threadless parent is not required to notice in the
        # background.
        my ( undef, undef, $count_error ) = _bounded( 10, sub { $server->producer_count } );
        my ( $stop_ok, undef, $stop_error, $stop_elapsed ) =
          _bounded( 15, sub { $server->stop } );

        open STDERR, '>&', $saved or die "restore stderr: $!";
        close $saved;
        my $warned = '';
        if ( open my $fh, '<', $capture ) {
            $warned = do { local $/; <$fh> } // '';
            close $fh;
        }

        ok( $unheld, 'companion crash: the websocket port is unheld within 10 seconds of the kill' );
        ok( !$restarted && !$late_handshake,
            'companion crash: nothing restarts it silently - no new listener, no serving' );
        my $loud = join( "\n", $warned, $count_error, $stop_error );
        ok( $loud =~ /(?:websocket|companion|realtime)/i
              && $loud =~ /(?:died|dead|exit|down|fault|lost|fail|eof|crash|killed|did not stop cleanly)/i,
            'companion crash: the death is loud by the time stop answers - realtime down is named, never silent' )
          or diag "stderr, producer_count and stop between them said: $loud";
        cmp_ok( $stop_elapsed, '<=', 10, 'companion crash: stop after the crash answers inside 10 seconds' );
        ok( !_alive($companion),
            'companion crash: the companion is reaped after stop - no zombie stands' );
        my ( $again, undef, $again_error, $again_elapsed ) = _bounded( 15, sub { $server->stop } );
        ok( $again == $stop_ok && $again_elapsed <= 10,
            'companion crash: a second stop repeats the first verdict without hanging (479)' )
          or diag "first stop error: $stop_error; second stop error: $again_error";
        my ( $released, $standing ) = _port_released_within( $port, 10 );
        ok( $released,
            'companion crash: no listener owner stands and the websocket port is bindable again within 10 seconds at the end' )
          or diag "listener owners at the end: @$standing";
    }
    _judge_neighbour('companion crash');
};

__END__

=pod

=head1 NAME

t/1232-issue595-companion-lifecycle.t - issue 595 family G core: companion process lifecycle

=head1 PURPOSE

Pins the lifecycle outcomes of moving the WebSocket server into a
companion process: setup failure and blocked setup fail the start
loud and hold nothing; stop is confirmed inside 10 seconds with
the companion gone and a second stop repeating the verdict;
restart serves from a fresh companion; a parent killed outright
leaves no orphan companion or held port inside 10 seconds; a
companion killed outright is loud, is never restarted silently,
and stop after the crash is bounded with the zombie reaped. A
neighbour process is judged alive, answering as itself and
unsignalled after every cell.

=head1 WHY IT EXISTS

Today the serving loop runs on a plain go() engine thread, so a
threadless perl - the macOS CI perl among them - serves the web
UI with no realtime at all. Issue 595 moves the loop to a
companion process that binds its own listener. The lifecycle is
where that move can hurt an operator: an orphan holding the port
after a crash, a silent restart loop hiding a fault, a stop that
reports clean over a standing process, or a neighbour swept up in
teardown. These cells judge outcomes and bounds through the
existing public surface and the listening socket's owner, so no
companion API is invented by the test.

=head1 WHEN TO USE

Run it when the websocket start, setup, stop, spawn or teardown
machinery changes, and when the 547, 573, 574 or 593 seams named
at the top of the file merge and the cells must recompose.

=head1 HOW TO USE

Run with prove in the usual way. It builds one fixture home,
stands a neighbour listener process for the whole file, starts
and stops real servers on free loopback ports, stages one real
parent process and kills it, and cleans every process up on
every path. Destructive cells run only when the listener owner
is a different process from the test.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1232-issue595-companion-lifecycle.t

=head1 EXPECTED STATE

At the issue 595 implementation: all tests pass on threaded and
threadless perls alike. At the master the pins opened on, the
setup cells already hold on a threaded perl (the in-process
lifecycle rule closes the listener), while the premise cells red
by name - the listener owner is the caller itself, there is no
companion process to confirm gone, restart fresh, orphan or
kill - and the companion-crash destructive cells skip with that
reason counted in the plan. On a threadless perl the starts red
at go() itself, which is the ticket.

=cut
