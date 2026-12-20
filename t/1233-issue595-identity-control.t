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
use Encode ();
use JSON::PP ();
use POSIX qw(WNOHANG);
use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Time::HiRes qw(sleep time);

use Local::WebSocketProbe ();

require Developer::Dashboard::WebSocket;

# ----------------------------------------------------------------
# Issue 595, families C (identity before action) and E (the
# control channel), only as far as they are honestly observable
# from outside the product. Ryan's ruling of 19 Dec 2026: the
# companion binds its own listener; the control channel is an
# inherited pipe pair with NO network listener; exactly those
# ends are inherited plus stdio to a named log or null (593);
# ownership is generation plus a random spawn token plus a
# start-time token, the token travelling only in the first frame,
# never in argv or environment; pid alone is never trusted;
# escalation acts only on proven owned identity, token rechecked;
# registry snapshots coalesce latest-wins; neither side blocks
# the other when wedged.
#
# NO RECORD FORMAT AND NO API ARE INVENTED HERE. No companion
# record exists on master and the ruling names no file, field or
# method for one, so this file plants no stale record, forges no
# token and calls no accessor the product does not already have
# (new, start, stop, port, producer_count). A pin that planted a
# record shape of the tester's invention would trap the
# implementation into that shape and prove nothing about safety.
# What CAN be staged for real, and is:
#
# C1. A foreign, signal-recording listener on the configured
#     port: start fails loud naming host:port, the holder stays
#     alive, answering as itself, alone on the port and
#     UNSIGNALLED (not merely unkilled - a TERM it survived
#     would still be an identity failure); stop() on the refused
#     object and on a never-started object configured for the
#     same port signal it no more.
# C2. The previous generation's place reoccupied: a real server
#     starts and stops, a signal-recording foreigner takes the
#     same port, and the old object's second stop and its fresh
#     start must neither signal nor adopt the reoccupant. This is
#     the stale-identity shape observable without a record: an
#     object holding a dead generation's pid and port, judged
#     against a live process standing where its companion stood.
#     True pid REUSE cannot be forced portably and is named in
#     the residuals, not faked.
# C3. Another process's real server: a separate parent process
#     serves the home; this process's start is refused loud, the
#     owner is the same one process afterwards, it still serves
#     whole, and the refused object's stop does not stop it.
# C4. Escalation: a companion frozen with SIGSTOP cannot answer
#     a stop frame or a TERM, so stop must escalate on its proven
#     identity alone, inside the 10 second bound, with the
#     standing neighbour alive and unsignalled. The same wedge
#     judges that producer_count in the parent answers bounded -
#     the parent never blocks on a wedged companion.
#
# E1. The companion's socket and fd census at idle, from /proc:
#     exactly one TCP socket and it is the WebSocket listener (no
#     control listener for an unowned local caller to connect to,
#     no second server), a non-TCP pipe or socket end standing
#     for the inherited channel, and none of three sentinels the
#     parent held open across the spawn - a listening socket (the
#     HTTP listener's stand-in), a pipe pair (the harness pipe's
#     stand-in) and an open file - nor the parent's own stdio
#     pipes. Fd count bounded. This judges the inherited set by
#     what is absent, which is the 593 contract, without naming
#     fd numbers the implementation may choose.
# E2. Secrets: no token- or secret-labelled entry and no opaque
#     token-shaped value in the companion's argv, none among the
#     environment entries the spawn added or changed (the parent's
#     inherited environment is the parent's business and is never
#     judged or printed), and start adds none to the web process
#     either. Honest limit, named in the residuals: without a
#     seam the test does not know the token's value, so an
#     unlabelled value shaped like an ordinary word or a UUID
#     (a generation id may lawfully be one) cannot be told from
#     a secret from outside.
# E3. A non-ASCII registry name whole, on 549 CHARACTER ground
#     (amended 20 Dec 2026, Ryan adjudication fault 5: the merged
#     549 contract wins over this file's first byte pin, and Maya
#     amends her own pin). Identities are character strings,
#     decoded once at the wire boundary. A command subscription
#     sent as UTF-8 bytes (accent, CJK and an astral character)
#     is counted by producer_count under its CHARACTER identity,
#     never under the raw byte string, never under the mojibake a
#     second decode or a Latin-1 reading makes, and never under a
#     mangled spelling; its browser envelope identity is the same
#     characters whole. A byte-keyed producer map, a double
#     encode and a decode-twice each red a different named cell.
# E4. Registry flood, latest wins: dozens of collector producers
#     join one by one, each proven on the wire, while the parent
#     never reads the registry and a command client sits unread;
#     the companion still serves a fresh client, and the first
#     registry read afterwards answers the LATEST state whole -
#     no snapshot lost to a full channel, no stale count.
#
# Premise discipline, the t/1232 shape: today the listener owner
# is this process itself, so the companion premise cells red by
# name and every cell that needs a companion apart from the
# caller (its census, its argv, freezing it) skips with that
# reason, counted in the plan. The foreign, reoccupant,
# cross-process, non-ASCII and flood controls judge today and
# must stay green: they are what the companion road may not
# regress. No thread guard anywhere; on a threadless perl the
# starts red at go() itself, which is the ticket.
#
# RESIDUALS - frame-level cells this file deliberately does NOT
# pin, because no product seam reaches them and inventing one
# here would decide the implementation's internals in a test.
# Each needs a seam Ryan or the implementation names, then a
# sibling file: (1) malformed, truncated and oversized control
# frames refused loud with the channel closed - needs a way to
# write raw bytes on the parent's channel end or to stand a
# fixture companion speaking the real frame shape; (2) unknown
# frame type and stale-generation frame refused - same seam,
# plus the generation's observable form; (3) wrong or absent
# spawn token in the hello - same seam; (4) the hard maximum
# frame size as a number - the ruling says the pins name it, but
# a number with no seam to judge it at is paper, so it is named
# with the seam; (5) verdict queue full is loud, never dropped -
# needs a companion that can be made to owe verdicts faster than
# the parent reads; (6) true pid reuse and a stale on-disk
# record, if the implementation keeps one - judged against the
# record as built, never a shape invented here; (7) token
# rechecked at escalation as a distinct fact - from outside,
# C4 judges only that escalation reaches the owned process and
# no neighbour; (8) CLOSED 20 Dec 2026: 549 merged, so the
# non-ASCII browser envelope is no longer another ticket's bug -
# E3 now judges the envelope identity on character ground beside
# the registry snapshot, decode once in both.
# Recompose seams: 547 - RECOMPOSE-547 stands in the names of
# census cells 4 and 5 themselves, the only two cells in this
# file a wss second listener breaks, with what each re-aims to
# and the invariant that survives whole (no control listener, no
# loopback control road, no held HTTP listener, no listener the
# configuration does not name) written at the cells and in the
# red record below; every other exactly-one cell counts one named
# port's owners and breaks on no second listener. 549/660/661
# (frame encoding),
# 573 (a revocation frame), 593 (the spawn API's inherited
# list), 630 (no port-blind trust - E1's no-control-listener is
# its strongest form here).
#
# One fixture home serves the whole file (the folder registry is
# a process-wide singleton). Every wait is bounded and reds a
# cell rather than hanging a leg. A signal-recording neighbour
# stands for the whole file.
#
# OPENING RUN, 19 Dec 2026, threaded Linux on 22f6a5a2e, 38
# seconds: 6 subtests, 77 cells (12+12+10+18+13+12). Exactly two
# reds, both the premise and both for the right reason (listener
# owner is the caller itself): census cell 3 and wedge cell 4.
# Sixteen named skips behind them (census 4-13, wedge 5-10). The
# other 59 cells green, subtests 1, 2, 3 and 5 whole. Two earlier
# runs taught two things, kept above: the port-free setup after an
# in-process stop needs its bounded wait (t/1232's unstable cell),
# and the browser envelope non-ASCII identity is already mojibake
# on master, residual (8).
#
# ATTACK ROUND, 19 Dec 2026, threaded Linux VM over e782b8623
# with Iris faults 5 and 6 corrected, 35 seconds: the same 6
# subtests, 77 cells, exactly the same two premise reds (census
# cell 3, wedge cell 4), 16 named skips behind them, 59 green.
# Fault 6: census cells 4 and 5 now carry RECOMPOSE-547 in their
# cell names and the full note at the cells - cell 4 (the one
# listening TCP socket is the websocket port) re-aims when 547
# merges to exactly the configured plain port plus, only when TLS
# is configured, 547's named wss port; cell 5 (no other TCP
# socket at idle) re-aims to no socket beyond that named listening
# set; the invariant surviving 547 whole is no control listener
# of any kind, no loopback control road, no held HTTP listener and
# no listener the configuration does not name. Neither cell is
# weakened now: both judge today's plain server at full strength,
# behind the premise red on this master. No other cell is tagged,
# because the rest count one named port's owners or a bound.
# Fault 5: no instant bind probe remains - the wedge port cell
# and the reoccupant free-port cell judge owners empty and
# bindable inside a stated bound, owners deciding.
#
# SHIPPING QUESTION FOR THE PARENT, as in t/1231: real processes,
# SIGSTOP and /proc census; cells skip by name where a platform
# cannot show a fact, but MANIFEST.SKIP is not edited here.
# ----------------------------------------------------------------

plan tests => 6;

my $WINDOWS = $^O eq 'MSWin32' ? 1 : 0;
my $SCRATCH = tempdir( CLEANUP => 1 );
my $JSON    = JSON::PP->new->allow_nonref;

my @SERVERS;
my %CHILDREN;
my %REAPED;

END {
    for my $server (@SERVERS) { eval { $server->stop }; }
    for my $pid ( keys %CHILDREN ) {
        next if $REAPED{$pid} || $pid == $$;
        kill 9, $pid if kill( 0, $pid );
    }
}

# ----------------------------------------------------------------
# Small bounded helpers (the t/1232 shapes)
# ----------------------------------------------------------------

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

# Named skips that do not leave the surrounding block, so a
# platform that cannot show one fact still judges the next.
sub _skip_cells {
    my ( $reason, $count ) = @_;
    Test::More->builder->skip($reason) for 1 .. $count;
    return;
}

sub _alive {
    my ($pid) = @_;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid <= 0;
    return 1 if kill( 0, $pid );
    return $!{EPERM} ? 1 : 0;
}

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
            next if @f < 10 || $f[3] ne '0A';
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

# ----------------------------------------------------------------
# Fixture home, command, session and the wire checks
# ----------------------------------------------------------------

my %FIXTURE;

sub _fixture {
    return \%FIXTURE if $FIXTURE{paths};
    my $home = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

    # The t/1231 command fixture, longer-lived: the producer must
    # still stand at the end of the registry flood.
    my $cli_dir = File::Spec->catdir( $paths->skill_root('wsfixture'), 'cli' );
    make_path($cli_dir);
    my $script = File::Spec->catfile( $cli_dir, 'lines' );
    open my $fh, '>', $script or die "cannot write fixture command: $!";
    print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\n";
    print {$fh} "print 'pid ', \$\$, \"\\n\";\n";
    print {$fh} "for my \$i ( 1 .. 3000 ) { print \"line \$i\\n\"; select( undef, undef, undef, 0.1 ); }\n";
    close $fh;
    chmod 0755, $script;

    require Developer::Dashboard::Auth;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::SessionStore;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth  = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $store   = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session = $store->create( username => 'ws-helper', remote_addr => '127.0.0.1' );

    %FIXTURE = (
        home   => $home,
        paths  => $paths,
        config => $config,
        cookie => 'dashboard_session=' . $session->{session_id},
    );
    return \%FIXTURE;
}

sub _server_on {
    my ( $f, $port, %args ) = @_;
    Local::WebSocketProbe::set_web_config( $f->{config},
        { host => '127.0.0.1', websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths => $f->{paths}, idle_seconds => 120, setup_seconds => 30, %args );
    push @SERVERS, $server;
    return $server;
}

sub _envelope {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( undef, undef ) if !$env || ref $env ne 'HASH';
    return ( $env->{identity}, $env->{payload} );
}

# The smallest whole serving proof (t/1231): handshake, an unknown
# collector, its named refusal envelope. A merely bound socket or
# a foreign holder cannot green it.
sub _serving {
    my ($port) = @_;
    return 0 if !$port;
    my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($port);
    return 0 if !$sock || ( $status // '' ) !~ m{^HTTP/1\.1 101};
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collector:no-such-collector' );
    my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 5 );
    close $sock;
    my ( $identity, $cause ) = _envelope($payload);
    return ( ( $opcode // 0 ) == 1
          && ( $identity // '' ) eq 'ws:collector:no-such-collector'
          && ( $cause // '' ) =~ /no-such-collector/ ) ? 1 : 0;
}

# ----------------------------------------------------------------
# Real child processes: signal-recording listeners and a parent
# ----------------------------------------------------------------

sub _write_script {
    my ( $name, $body ) = @_;
    my $path = File::Spec->catfile( $SCRATCH, $name );
    open my $fh, '>', $path or die "write $name: $!";
    print {$fh} $body;
    close $fh;
    return $path;
}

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

# A listening perl that records every catchable signal it is sent
# and answers with its marker and pid. Alive afterwards is not
# enough for family C: a process that was TERMed and survived was
# still acted on without proven identity, and the record says so.
# On Windows a termination cannot be recorded, so there
# alive-and-answering as the same pid is the judgement and the
# signal cell still means no recorded signal.
my $RECORDER_SCRIPT = _write_script( 'recorder.pl', <<'PERL' );
use strict;
use warnings;
$SIG{PIPE} = 'IGNORE';
if ( $ENV{D2_595_LOG} ) {
    open STDOUT, '>>', $ENV{D2_595_LOG};
    open STDERR, '>>', $ENV{D2_595_LOG};
}
use IO::Select ();
use IO::Socket::INET ();
my ( $port, $marker, $ready, $signals ) = @ARGV;
for my $name (qw(TERM INT HUP QUIT USR1 USR2)) {
    next if !exists $SIG{$name};
    $SIG{$name} = sub {
        if ( open my $fh, '>>', $signals ) { print {$fh} "$name\n"; close $fh; }
    };
}
my $listener = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => $port, Listen => 8, Proto => 'tcp',
) or die "recorder bind $port: $!";
open my $rf, '>', $ready or die "recorder ready: $!";
print {$rf} "$$\n";
close $rf;
my $deadline = time() + 600;
my $select = IO::Select->new($listener);
while ( time() < $deadline ) {
    next if !$select->can_read(0.2);
    my $client = $listener->accept or next;
    print {$client} "$marker $$\n";
    close $client;
}
PERL

my $recorder_seq = 0;

sub _recorder {
    my ( $port, $marker ) = @_;
    my $n       = ++$recorder_seq;
    my $ready   = File::Spec->catfile( $SCRATCH, "recorder-$n.ready" );
    my $signals = File::Spec->catfile( $SCRATCH, "recorder-$n.signals" );
    my $log     = File::Spec->catfile( $SCRATCH, "recorder-$n.log" );
    my $pid     = _spawn_perl( $RECORDER_SCRIPT, $log, $port, $marker, $ready, $signals );
    _wait_ready( $ready, 15, $pid );
    return { pid => $pid, port => $port, marker => $marker, signals => $signals };
}

# (answering_as_itself, recorded_signals). A short settle first, so
# a signal sent a moment ago has been handled and recorded before
# the record is read - the cell must not green on a race.
sub _recorder_state {
    my ($r) = @_;
    sleep 0.4;
    my $sock = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $r->{port}, Proto => 'tcp', Timeout => 3,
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
    if ( open my $fh, '<', $r->{signals} ) {
        $signals = do { local $/; <$fh> } // '';
        close $fh;
    }
    my $itself =
      ( _alive( $r->{pid} ) && $banner =~ /\A\Q$r->{marker}\E \Q$r->{pid}\E\n/ ) ? 1 : 0;
    return ( $itself, $signals );
}

my %NEIGHBOUR;

sub _neighbour {
    return \%NEIGHBOUR if $NEIGHBOUR{pid};
    %NEIGHBOUR = %{ _recorder( Local::WebSocketProbe::free_port(), 'neighbour' ) };
    return \%NEIGHBOUR;
}

sub _judge_neighbour {
    my ($where) = @_;
    my ( $itself, $signals ) = _recorder_state( _neighbour() );
    ok( $itself, "$where: the neighbour process is alive and answering as itself" );
    is( $signals, '', "$where: the neighbour recorded no signal" );
    return;
}

# ----------------------------------------------------------------
# 1. A foreign holder, a refused stop and a never-started stop
# ----------------------------------------------------------------

subtest 'foreign holder: refused loud, unsignalled by start or by any stop' => sub {
    plan tests => 12;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    _neighbour();
    my $port    = Local::WebSocketProbe::free_port();
    my $foreign = _recorder( $port, 'foreign' );
    my ( $itself, $signals ) = _recorder_state($foreign);
    ok( $itself && $signals eq '',
        'foreign premise: a signal-recording foreign process holds the port and answers as itself' );

    my $server = _server_on( $f, $port );
    my ( $started, undef, $error ) = _bounded( 40, sub { $server->start } );
    ok( !$started, 'foreign: start fails, never an adoption and never a silent second server' );
    like( $error, qr/127\.0\.0\.1:$port\b/,
        'foreign: the failure names the host and port it could not take' );
    is( $server->port, undef, 'foreign: the refused start claims no port' );
    ( $itself, $signals ) = _recorder_state($foreign);
    ok( $itself, 'foreign: the holder is alive and answering as itself after the refusal' );
    is( $signals, '',
        'foreign: the holder recorded NO signal - not merely unkilled, never acted on' );
    my @owners = _listener_owners($port);
    is_deeply( \@owners, [ $foreign->{pid} ],
        'foreign: the holder alone owns the port afterwards' );

    # The identity the refused object must not invent: its stop
    # has no companion to stop, and a never-started object on the
    # same configuration has less. A stop-by-port-lookup road
    # signals the holder here and reds.
    my ( undef, undef, $stop_error, $stop_elapsed ) =
      _bounded( 15, sub { $server->stop } );
    my $never = _server_on( $f, $port );
    my ( undef, undef, undef, $never_elapsed ) = _bounded( 15, sub { $never->stop } );
    ok( $stop_elapsed <= 10 && $never_elapsed <= 10,
        'foreign: stop on the refused and the never-started object both answer bounded' )
      or diag "refused stop error: $stop_error";
    ( $itself, $signals ) = _recorder_state($foreign);
    ok( $itself, 'foreign: the holder still answers as itself after both stops' );
    is( $signals, '', 'foreign: neither stop signalled the holder' );
    _judge_neighbour('foreign');
};

# ----------------------------------------------------------------
# 2. The previous generation's place, reoccupied
# ----------------------------------------------------------------

subtest 'reoccupant: a dead generation never signals or adopts who took its port' => sub {
    plan tests => 12;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    my $port   = Local::WebSocketProbe::free_port();
    my $server = _server_on( $f, $port );

    my ( $started, undef, $start_error ) = _bounded( 40, sub { $server->start } );
    ok( $started, 'reoccupant: the first generation starts' ) or diag "start error: $start_error";
    ok( $started && _serving($port), 'reoccupant: the first generation serves on the wire' );
    my ( $stopped, undef, $stop_error ) = _bounded( 15, sub { $server->stop } );
    my ($freed) = _within( 5, sub { !_listener_owners($port) && _bindable($port) } );
    ok( $started && $stopped && $freed,
        'reoccupant: the first generation stops, no process owns the listener and the port is free inside 5 seconds (owners empty decides)' )
      or diag "stop error: $stop_error";

    my $squatter = _recorder( $port, 'reoccupant' );
    my ( $itself, $signals ) = _recorder_state($squatter);
    ok( $itself && $signals eq '',
        'reoccupant premise: a foreign process now stands where the companion stood' );

    # The old object still holds whatever identity the dead
    # generation left in it. Its second stop repeats a verdict;
    # it must not reach the live process on the port.
    my ( undef, undef, undef, $again_elapsed ) = _bounded( 15, sub { $server->stop } );
    ok( $again_elapsed <= 10, 'reoccupant: the dead generation second stop answers bounded' );
    ( $itself, $signals ) = _recorder_state($squatter);
    ok( $itself, 'reoccupant: the reoccupant answers as itself after the second stop' );
    is( $signals, '',
        'reoccupant: the second stop signalled nobody - a stale pid and port are not an identity' );

    my ( $restarted, undef, $restart_error ) = _bounded( 40, sub { $server->start } );
    ok( !$restarted,
        'reoccupant: a fresh start is refused, the reoccupant is never adopted as the companion' );
    like( $restart_error, qr/127\.0\.0\.1:$port\b/,
        'reoccupant: the refusal names the host and port' );
    ( $itself, $signals ) = _recorder_state($squatter);
    ok( $itself && $signals eq '',
        'reoccupant: the reoccupant is untouched and unsignalled after the refused start' );
    _judge_neighbour('reoccupant');
};

# ----------------------------------------------------------------
# 3. Another process's real server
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
my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 120 );
$server->start;
open my $rf, '>', "$ready.tmp" or die "parent ready: $!";
print {$rf} "$$\n" . $server->port . "\n";
close $rf;
rename "$ready.tmp", $ready or die "parent ready rename: $!";
sleep 1 while 1;
PERL

subtest 'another serve: a real server in another process is never adopted or stopped' => sub {
    plan tests => 10;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $f->{config},
        { host => '127.0.0.1', websocket_port => $port } );
    my $ready = File::Spec->catfile( $SCRATCH, 'parent.ready' );
    my $log   = File::Spec->catfile( $SCRATCH, 'parent.log' );
    my $parent = _spawn_perl( $PARENT_SCRIPT, $log, $ready );
    my $reported = _wait_ready( $ready, 40, $parent );
    my ($reported_pid) = defined $reported ? ( $reported =~ /\A(\d+)\n/ ) : (undef);
    ok( defined $reported_pid && $reported_pid == $parent,
        'another serve: a real separate parent process started the server' )
      or diag "parent $parent reported: " . ( $reported // 'nothing' ) . " (log $log)";
    ok( defined $reported_pid && _serving($port),
        'another serve: that server serves on the wire' );
    my @before = defined $reported_pid ? _listener_owners($port) : ();
    is( scalar @before, 1, 'another serve: exactly one process owns its listener' )
      or diag "listener owners: @before";

    my $mine = _server_on( $f, $port );
    my ( $started, undef, $error ) = _bounded( 40, sub { $mine->start } );
    ok( defined $reported_pid && !$started,
        'another serve: this process start is refused - no adoption across serves' );
    like( $error, qr/127\.0\.0\.1:$port\b/, 'another serve: the refusal names the host and port' );
    my ( undef, undef, undef, $stop_elapsed ) = _bounded( 15, sub { $mine->stop } );
    ok( $stop_elapsed <= 10, 'another serve: the refused object stop answers bounded' );
    ok( _alive($parent) && _serving($port),
        'another serve: the other serve is alive and still serving whole after start and stop' );
    my @after = _listener_owners($port);
    is_deeply( \@after, \@before,
        'another serve: the same one process owns the listener throughout, never replaced' );

    # Hygiene after the judgements: end the other serve. Killing
    # its parent is the t/1232 crash shape; if a companion still
    # stands past a short wait it is killed by its censused pid so
    # no later cell inherits it.
    kill 9, $parent if _alive($parent);
    _within( 12, sub { _child_exited($parent) && !_listener_owners($port) } );
    kill 9, grep { $_ != $$ } _listener_owners($port);
    _judge_neighbour('another serve');
};

# ----------------------------------------------------------------
# 4. The companion census and its secrets, at idle
# ----------------------------------------------------------------

# An opaque token-shaped word: long hex, or a long mixed-case
# alphanumeric word carrying a digit. Ordinary long names (lower
# case words, module names, subcommands), numbers, paths and a
# UUID generation id are not token-shaped by this reading - the
# residuals name what that cannot tell apart.
sub _token_shaped {
    my ($word) = @_;
    return 0 if length $word < 22;
    return 1 if $word =~ /\A[0-9a-f]{32,}\z/i;
    return ( $word =~ /[0-9]/ && $word =~ /[a-z]/ && $word =~ /[A-Z]/ ) ? 1 : 0;
}

# Counts secret-labelled or token-shaped findings in one argv
# element or one added environment entry. Values are never
# returned or printed, only the count and, for environment, the
# key name the caller already holds.
sub _secret_findings {
    my ( $label, $value ) = @_;
    return 1 if $label =~ /token|secret|passw|credential|spawn[-_]?key|auth[-_]?key/i;
    return 0 if $label =~ /generation/i;
    my $found = 0;
    $found++ for grep { _token_shaped($_) } ( $value =~ /([A-Za-z0-9_-]{22,})/g );
    return $found;
}

sub _argv_secret_findings {
    my (@argv) = @_;
    my $found = 0;
    for my $element (@argv) {
        next if $element =~ /\A-[IM]/;    # include and module roads, not values
        if ( $element =~ /\A--?([\w-]+)=(.*)\z/s ) {
            $found += _secret_findings( $1, $2 );
        }
        elsif ( $element =~ /\A--?([\w-]+)\z/ ) {
            $found += _secret_findings( $1, '' );
        }
        elsif ( $element !~ m{/} ) {
            $found += _secret_findings( '', $element );
        }
        # A bare path is a path; a secret smuggled as a path
        # segment is past what an outside census can name.
    }
    return $found;
}

sub _proc_fds {
    my ($pid) = @_;
    opendir my $dh, "/proc/$pid/fd" or return undef;
    my @fds = grep { /\A\d+\z/ } readdir $dh;
    closedir $dh;
    my %targets;
    for my $fd (@fds) {
        my $target = readlink "/proc/$pid/fd/$fd";
        $targets{$fd} = $target if defined $target;
    }
    return \%targets;
}

sub _tcp_inodes {
    my %tcp;
    for my $table ( '/proc/net/tcp', '/proc/net/tcp6' ) {
        open my $fh, '<', $table or next;
        while ( my $line = <$fh> ) {
            my @f = split ' ', $line;
            next if @f < 10 || !$f[9];
            my ( undef, $hexport ) = split /:/, $f[1];
            $tcp{ $f[9] } = [ hex( $hexport // 0 ), $f[3] ];
        }
        close $fh;
    }
    return \%tcp;
}

subtest 'census: one TCP listener, no inherited sentinels, no secret in argv or environment' => sub {
    plan tests => 18;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};

    # Sentinels the parent holds open across the spawn: a
    # listening socket for the HTTP listener, a pipe pair for the
    # harness, and an open file. 593 says none of them crosses.
    my $sentinel_listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, Proto => 'tcp',
    ) or die "sentinel listener: $!";
    pipe my $pipe_read, my $pipe_write or die "sentinel pipe: $!";
    my $sentinel_path = File::Spec->catfile( $SCRATCH, 'sentinel-open-file' );
    open my $sentinel_file, '>', $sentinel_path or die "sentinel file: $!";
    print {$sentinel_file} "held open across the spawn\n";
    $sentinel_file->flush;

    my %env_before = %ENV;
    my $port       = Local::WebSocketProbe::free_port();
    my $server     = _server_on( $f, $port );
    my ( $started, undef, $start_error ) = _bounded( 40, sub { $server->start } );
    ok( $started, 'census: start succeeds' ) or diag "start error: $start_error";
    my @owners = $started ? _listener_owners($port) : ();
    is( scalar @owners, 1, 'census: exactly one process owns the websocket listener' )
      or diag "listener owners: @owners";
    my $companion = @owners == 1 ? $owners[0] : undef;
    my $distinct = defined $companion && $companion != $$ ? 1 : 0;
    ok( $distinct,
        'census premise: the companion is a different process from the caller, so its census is its own' )
      or diag 'listener owner is ' . ( $companion // 'nobody' ) . ", caller is $$";

  SKIP: {
        skip 'no companion process stands apart from the caller to census (premise cell above is the red)', 10
          if !$distinct;

        my $fds = $^O eq 'linux' ? _proc_fds($companion) : undef;
        my @targets = $fds ? values %{$fds} : ();
        my $tcp = $fds ? _tcp_inodes() : {};
        my @tcp_held = grep { /\Asocket:\[(\d+)\]\z/ && $tcp->{$1} } @targets;
        my @listening = map { /\Asocket:\[(\d+)\]\z/ ? $tcp->{$1} : () }
          grep { /\Asocket:\[(\d+)\]\z/ && $tcp->{$1} && $tcp->{$1}[1] eq '0A' } @targets;

        if ( !$fds ) {
            _skip_cells( "the fd census is judged only where /proc shows it ($^O)", 8 );
        }
        else {
            # RECOMPOSE-547, these two cells and no others in this
            # file (Iris pin attack, fault 6). They judge TODAY'S
            # plain configured server at full strength and are not
            # weakened for a ticket that has not merged. When 547
            # merges a TLS second listener, census cells 4 and 5
            # must be re-aimed in that same change, cell 4 to
            # "the listening set is exactly the configured plain
            # websocket port plus, only when TLS is configured,
            # 547's named wss port" and cell 5 to "no TCP socket
            # at idle beyond that named listening set". The
            # invariant that survives 547 whole, and may never be
            # re-aimed away: NO control listener of any kind, no
            # loopback control road, no held HTTP listener, no
            # listener the configuration does not name. Every
            # other exactly-one cell in this file counts the
            # owners of one named port, so a second listener on
            # its own port breaks none of them; the fd bound below
            # is a bound, not a count, and survives as it stands.
            is_deeply( \@listening, [ [ $port, '0A' ] ],
                'census RECOMPOSE-547 cell 4: the one listening TCP socket is the websocket port - no control listener exists to connect to (547 re-aims this cell to the named plain plus wss set, the no-control-listener invariant surviving whole)' );
            is( scalar @tcp_held, 1,
                'census RECOMPOSE-547 cell 5: no other TCP socket at idle - no loopback control road, no held HTTP listener (547 re-aims this cell to no socket beyond its named listening set, the same invariant surviving)' );
            my @channel = grep { /\Apipe:\[\d+\]\z/ || ( /\Asocket:\[(\d+)\]\z/ && !$tcp->{$1} ) } @targets;
            ok( @channel >= 1,
                'census: an inherited pipe or socketpair end stands for the control channel' );
            my $mine = _proc_fds($$);
            my $sentinel_socket = $mine->{ fileno $sentinel_listener } // '__none__';
            ok( !grep { $_ eq $sentinel_socket } @targets,
                'census: the parent listening sentinel did not cross the spawn' );
            my @sentinel_pipes =
              grep { defined } @{$mine}{ fileno $pipe_read, fileno $pipe_write };
            ok( !grep { my $t = $_; grep { $_ eq $t } @sentinel_pipes } @targets,
                'census: the parent pipe sentinel did not cross the spawn' );
            ok( !grep { index( $_, $sentinel_path ) >= 0 } @targets,
                'census: the parent open file did not cross the spawn' );
            my @stdio = grep { defined && /\A(?:pipe|socket):/ } @{$mine}{ 0, 1, 2 };
            ok( !grep { my $t = $_; grep { $_ eq $t } @stdio } @targets,
                'census: the parent stdio pipes did not cross - companion stdio is a log or null' );
            cmp_ok( scalar keys %{$fds}, '<=', 20,
                'census: the idle fd count is bounded, an inherited set not a leaked table' )
              or diag 'fd count: ' . scalar keys %{$fds};
        }

        # Argv: /proc on Linux, ps on the other POSIX legs. The
        # values themselves are never printed, only the count.
        my @argv;
        if ( $^O eq 'linux' && open my $fh, '<', "/proc/$companion/cmdline" ) {
            local $/;
            @argv = grep { length } split /\0/, ( <$fh> // '' );
            close $fh;
        }
        elsif ( !$WINDOWS ) {
            local $?;
            my $out = qx{ps -p $companion -o args= 2>/dev/null};
            @argv = split ' ', ( $out // '' );
        }
        if ( !@argv ) {
            _skip_cells( "no argv census this file can read on $^O", 1 );
        }
        else {
            is( _argv_secret_findings(@argv), 0,
                'census: no secret-labelled or token-shaped value in the companion argv (ps visible)' );
        }

        if ( $^O ne 'linux' ) {
            _skip_cells( "the environment census is judged only where /proc shows it ($^O)", 1 );
        }
        else {
            my %child_env;
            if ( open my $fh, '<', "/proc/$companion/environ" ) {
                local $/;
                for my $entry ( split /\0/, ( <$fh> // '' ) ) {
                    my ( $key, $value ) = split /=/, $entry, 2;
                    $child_env{$key} = $value // '' if defined $key && $key ne '';
                }
                close $fh;
            }
            my @bad;
            for my $key ( keys %child_env ) {
                next if exists $env_before{$key} && $env_before{$key} eq $child_env{$key};
                push @bad, $key if _secret_findings( $key, $child_env{$key} );
            }
            is_deeply( \@bad, [],
                'census: no entry the spawn added or changed in the companion environment carries a secret' );
        }
    }

    my @web_bad;
    for my $key ( keys %ENV ) {
        next if exists $env_before{$key} && $env_before{$key} eq $ENV{$key};
        push @web_bad, $key if _secret_findings( $key, $ENV{$key} );
    }
    is_deeply( \@web_bad, [],
        'census: start put no secret-labelled or token-shaped entry in the web environment either' );
    ok( $started && _serving($port), 'census: the censused server serves on the wire' );
    my ( $stopped, undef, $stop_error, $elapsed ) = _bounded( 15, sub { $server->stop } );
    ok( $started && $stopped && $elapsed <= 10, 'census: stop is clean inside 10 seconds' )
      or diag "stop error: $stop_error";
    close $sentinel_listener;
    close $pipe_read;
    close $pipe_write;
    close $sentinel_file;
    _judge_neighbour('census');
};

# ----------------------------------------------------------------
# 5. A non-ASCII registry name and the registry flood
# ----------------------------------------------------------------

subtest 'registry: a non-ASCII name whole, and the latest snapshot wins a flood' => sub {
    plan tests => 16;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};

    # Light producers for the flood: collector jobs with one log
    # line each, no process per producer, long names so the
    # snapshots the parent refuses to read are real bytes on the
    # channel, not a token gesture at one.
    require Developer::Dashboard::Collector;
    my $collectors = Developer::Dashboard::Collector->new( paths => $f->{paths} );
    my @names = map { sprintf( 'flood-%02d-', $_ ) . ( 'x' x 64 ) } 1 .. 48;
    for my $i ( 0 .. $#names ) {
        $collectors->write_job( $names[$i],
            { name => $names[$i], command => 'true', cwd => 'home', interval => 3600 } );
        my $combined =
          File::Spec->catfile( $f->{paths}->collector_dir( $names[$i] ), 'combined' );
        open my $fh, '>', $combined or die "collector combined: $!";
        print {$fh} 'flood line ' . ( $i + 1 ) . "\n";
        close $fh;
    }

    my $port   = Local::WebSocketProbe::free_port();
    my $server = _server_on( $f, $port );
    my ( $started, undef, $start_error ) = _bounded( 40, sub { $server->start } );
    ok( $started, 'registry: start succeeds' ) or diag "start error: $start_error";

    # Two, three and four byte UTF-8 in one name. The identity is
    # the CHARACTER string (549); only the wire carries bytes,
    # encoded once here exactly as a browser encodes them.
    my $name = "caf\x{00E9}-\x{4E2D}\x{6587}-\x{1F39B}";
    my $sub  = "ws:cmd:$name:wsfixture.lines";
    my $wire = Encode::encode( 'UTF-8', $sub );
    my ( $cmd, $status ) =
      $started
      ? Local::WebSocketProbe::ws_handshake( $port, cookie => $f->{cookie} )
      : ( undef, undef );
    my $saw_line = 0;
    my $envelope_identity;
    if ( $cmd && ( $status // '' ) =~ m{^HTTP/1\.1 101} ) {
        Local::WebSocketProbe::ws_send_text( $cmd, $wire );
        my $deadline = time() + 15;
        while ( time() < $deadline && !$saw_line ) {
            my ( $opcode, $frame ) =
              Local::WebSocketProbe::ws_recv_frame( $cmd, $deadline - time() );
            last if !defined $opcode || $opcode == 8;
            next if $opcode != 1;
            my ( $identity, $payload ) = _envelope($frame);
            next if !defined $identity;
            if ( ( $payload // '' ) =~ /\Aline \d+\z/ ) {
                $saw_line = 1;
                # The envelope as a browser reads it: UTF-8 JSON,
                # decoded once, so the identity stands as
                # characters and not as byte-shaped mojibake.
                my $env = eval { JSON::PP->new->utf8->decode($frame) };
                $envelope_identity = $env->{identity}
                  if ref $env eq 'HASH' && !defined $envelope_identity;
            }
        }
    }
    ok( $saw_line, 'registry: the non-ASCII named command runs and its lines arrive' );
    is( $started ? $server->producer_count($sub) : -1, 1,
        'registry: producer_count finds the producer under its 549 CHARACTER identity - the snapshot crossed whole, decoded once' );
    is( $started ? $server->producer_count($wire) : -1, 0,
        'registry: the raw UTF-8 byte string is not an identity - a byte-keyed producer map reds here' );
    my $mojibake = Encode::decode( 'ISO-8859-1', $wire );
    is( $started ? $server->producer_count($mojibake) : -1, 0,
        'registry: the mojibake a Latin-1 reading or a second decode makes is absent - never decoded twice' );
    is( $envelope_identity, $sub,
        'registry: the browser envelope identity is the same characters whole (accent, CJK, astral), not mojibake' );
    my $mangled = "ws:cmd:caf\x{00E9}-\x{FFFD}:wsfixture.lines";
    is( $started ? $server->producer_count($mangled) : -1, 0,
        'registry: a mangled spelling of the name is a different, absent producer' );

    # The flood. From here the parent never reads the registry and
    # the command client sits unread, while producers join one by
    # one, each proven on the wire before the next, so every join
    # owes the channel a fresh snapshot. A companion that blocks
    # its loop on a parent that stopped reading, or drops the
    # latest snapshot to a full channel, reds below.
    my ( $client, $client_status ) =
      $started ? Local::WebSocketProbe::ws_handshake($port) : ( undef, undef );
    my $proven = 0;
    if ( $client && ( $client_status // '' ) =~ m{^HTTP/1\.1 101} ) {
        for my $name (@names) {
            Local::WebSocketProbe::ws_send_text( $client, "ws:collector:$name" );
            my $deadline = time() + 5;
            while ( time() < $deadline ) {
                my ( $opcode, $frame ) =
                  Local::WebSocketProbe::ws_recv_frame( $client, $deadline - time() );
                last if !defined $opcode || $opcode == 8;
                next if $opcode != 1;
                my ( $identity, $payload ) = _envelope($frame);
                if ( ( $identity // '' ) eq "ws:collector:$name"
                    && ( $payload // '' ) =~ /\Aflood line \d+\z/ )
                {
                    $proven++;
                    last;
                }
            }
        }
    }
    is( $proven, scalar @names,
        'registry: every flood producer joined and was proven on the wire, parent not reading' );
    ok( $started && _serving($port),
        'registry: a fresh client is served whole with the channel unread - fan-out never blocked' );

    my $total;
    my ($latest) = _within( 10,
        sub { $total = $started ? $server->producer_count : -1; $total == @names + 1 } );
    ok( $latest,
        'registry: the first read after the flood answers the latest state whole, no stale or lost snapshot' )
      or diag 'producer_count answered ' . ( $total // 'nothing' ) . ', wanted ' . ( @names + 1 );
    is( $started ? $server->producer_count( "ws:collector:$names[0]" ) : -1, 1,
        'registry: the first flood producer still stands in the latest snapshot' );
    is( $started ? $server->producer_count( "ws:collector:$names[-1]" ) : -1, 1,
        'registry: the last flood producer stands in the latest snapshot' );
    is( $started ? $server->producer_count($sub) : -1, 1,
        'registry: the non-ASCII producer survived the flood whole' );

    close $client if $client;
    close $cmd    if $cmd;
    my ( $stopped, undef, $stop_error, $elapsed ) = _bounded( 20, sub { $server->stop } );
    ok( $started && $stopped && $elapsed <= 10,
        'registry: stop with every producer standing is clean inside 10 seconds' )
      or diag "stop error: $stop_error";
    _judge_neighbour('registry');
};

# ----------------------------------------------------------------
# 6. A wedged companion: the parent unblocked, escalation owned
# ----------------------------------------------------------------

subtest 'wedge: a frozen companion blocks nobody and escalation reaches it alone' => sub {
    plan tests => 12;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    my $port   = Local::WebSocketProbe::free_port();
    my $server = _server_on( $f, $port );

    my ( $started, undef, $start_error ) = _bounded( 40, sub { $server->start } );
    ok( $started, 'wedge: start succeeds' ) or diag "start error: $start_error";
    ok( $started && _serving($port), 'wedge: the server serves on the wire before the freeze' );
    my @owners = $started ? _listener_owners($port) : ();
    is( scalar @owners, 1, 'wedge: exactly one process owns the listener' )
      or diag "listener owners: @owners";
    my $companion = @owners == 1 ? $owners[0] : undef;
    my $distinct = defined $companion && $companion != $$ ? 1 : 0;
    ok( $distinct,
        'wedge premise: the companion is a different process from the caller, so it can be frozen at all' )
      or diag 'listener owner is ' . ( $companion // 'nobody' ) . ", caller is $$";

  SKIP: {
        if ( !$distinct ) {
            eval { $server->stop };
            skip 'no companion process stands apart from the caller to freeze (premise cell above is the red)', 6;
        }
        if ($WINDOWS) {
            eval { $server->stop };
            skip 'SIGSTOP has no Windows shape in this file; the held-handle escalation is judged by the lifecycle family there', 6;
        }

        # Frozen, not dead: it cannot answer a stop frame, cannot
        # run a TERM handler and cannot read its channel. Only an
        # escalation that ends at KILL, on the identity recorded
        # at spawn, closes this inside the bound.
        my $froze = kill( 'STOP', $companion );
        sleep 0.3;
        ok( $froze && _alive($companion),
            'wedge premise: the companion is frozen with SIGSTOP and still standing' );

        my ( undef, undef, $count_error, $count_elapsed ) =
          _bounded( 10, sub { $server->producer_count } );
        ok( $count_elapsed <= 5 && $count_error !~ /bound of/,
            'wedge: producer_count answers bounded against a wedged companion - the parent never blocks' )
          or diag "producer_count took $count_elapsed seconds, error: $count_error";

        my ( undef, undef, $stop_error, $stop_elapsed ) =
          _bounded( 25, sub { $server->stop } );
        ok( $stop_elapsed <= 10 && $stop_error !~ /bound of/,
            'wedge: stop answers inside the 10 second bound, clean or loud, never a hang' )
          or diag "stop took $stop_elapsed seconds, error: $stop_error";
        ok( !_alive($companion),
            'wedge: escalation ended the owned companion and it is reaped, no zombie' );
        my ($free) = _within( 10, sub { !_listener_owners($port) && _bindable($port) } );
        ok( $free,
            'wedge: no process owns the listener and the websocket port is bindable again inside 10 seconds of the verdict (owners empty decides, never an instant bind probe)' );
        my @after = _listener_owners($port);
        is_deeply( \@after, [], 'wedge: no process owns the websocket listener afterwards' );
        kill 9, $companion if _alive($companion);    # hygiene only, after the judgements
    }
    _judge_neighbour('wedge');
};

__END__

=pod

=head1 NAME

t/1233-issue595-identity-control.t - issue 595 families C and E: identity before action and the control channel, observed from outside

=head1 PURPOSE

Pins what can be judged honestly without inventing a companion record,
token or API. Identity: a signal-recording foreign holder is refused loud
and unsignalled by start, by the refused object's stop and by a
never-started stop; a foreigner standing where a stopped generation's
companion stood is neither signalled by the old object's second stop nor
adopted by its fresh start; another process's real server is never adopted
or stopped; and a companion frozen with SIGSTOP blocks nobody - the
parent's registry read answers bounded and stop escalates on the owned
process alone inside ten seconds, the standing neighbour unsignalled
throughout. The control channel: the idle companion holds exactly one TCP
socket, the WebSocket listener, so no control listener exists for an
unowned local caller; an inherited pipe or socketpair end stands; the
parent's listening, pipe and file sentinels and its stdio pipes did not
cross the spawn; the fd count is bounded; no secret-labelled or
token-shaped value stands in the companion's argv or in the environment
entries the spawn added, nor in the web environment; a non-ASCII registry
name crosses whole on 549 character ground (amended 20 Dec 2026: the
character identity counted, the raw bytes, the mojibake and a mangled
spelling all absent, the browser envelope the same characters); and
after dozens of producers join while the parent never reads the registry,
the companion still serves a fresh client and the first read answers the
latest state whole.

=head1 WHY IT EXISTS

Moving the WebSocket loop to a companion process creates the two classic
process hazards: acting on a process that is not yours (a holder TERMed
by port lookup, a stale pid trusted, another serve adopted, an escalation
sweeping a neighbour) and a control road somebody else can reach or block
(a loopback listener, a token in ps, inherited harness pipes, a snapshot
lost to a full channel, a parent hung on a wedged child). The ruling
answers both by construction - an inherited pipe pair, no listener,
identity recorded at spawn - and these cells judge that construction from
the ground: the operating system's listener and fd census, signals a
fixture actually recorded, and the wire.

=head1 WHEN TO USE

Run it when the companion spawn, identity, stop escalation, control
channel or registry publishing changes, and when the 547, 549, 573, 593 or
630 seams named at the top of the file merge. The frame-level residuals at
the top - malformed, oversized, truncated, unknown-type and
stale-generation frames, the hard maximum frame size as a number, a full
verdict queue, true pid reuse and any on-disk record as built - need a
product seam named first and then a sibling file; they are not faked here.

=head1 HOW TO USE

Run with prove in the usual way. One fixture home, real servers on free
loopback ports, signal-recording fixture listeners, one separate parent
process, sentinels held across a spawn, and a SIGSTOP wedge only when the
listener owner is a different process from the test. Every wait is bounded
and every process is cleaned up on every path.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test, part of the issue 595
TDD branch beside t/1230, t/1231 and t/1232.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1233-issue595-identity-control.t

=head1 EXPECTED STATE

At the issue 595 implementation: all tests pass on threaded and
threadless perls alike, with only the named platform skips (the fd and
environment census where /proc does not show them, SIGSTOP on Windows).
At the master the pins opened on, threaded: the foreign, reoccupant,
cross-process, non-ASCII and flood controls hold - they are what the
companion road may not regress - while the two premise cells red by name
(the listener owner is the caller itself) and the census and wedge cells
that need a companion apart from the caller skip with that reason,
counted in the plan. On a threadless perl the starts red at go() itself,
which is the ticket. The exact reds and skips of the opening run stand in
the red record the parent keeps with this branch.

=cut
