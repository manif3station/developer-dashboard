use strict;
use warnings;

$SIG{PIPE} = 'IGNORE';

use Test::More;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Select ();
use IO::Socket::INET ();
use JSON::PP ();
use POSIX qw(WNOHANG);
use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Time::HiRes qw(sleep time);

use Local::WebSocketProbe ();

require Developer::Dashboard::WebSocket;

# ----------------------------------------------------------------
# Issue 595, families F (auth) and G rest (producer orphans and
# interrupt), under Ryan's ruling of 19 Dec 2026: the companion
# binds and accepts for itself, the control channel is an
# inherited pipe pair, parent death is judged inside 10 seconds,
# companion death is loud with no automatic restart. Outcomes
# only, through the existing public surface (new, start, stop,
# port, producer_count), the product's own Auth and SessionStore
# file ground, real sockets and real processes. The companion is
# observed as the operating system's listener owner, the t/1232
# shape; no companion API is invented. No thread guard: the
# threadless leg decides, and a skip is never a pass.
#
# F, WHAT STANDS TODAY, READ AT THIS MASTER (WebSocket.pm):
# the peer decision is taken once at accept from the kernel
# address through Auth's ip_is_loopback (about line 1228, an
# unobtainable address fails closed); the handshake refuses an
# untrusted Host and a cross-site Origin or Referer with a named
# 403 on every bind, while neither header passes as a non-browser
# client; the subscription gate (about line 1871) is entered for
# cmd and attach on every bind and for every kind under 0.0.0.0,
# inside it a loopback peer is exempt for every kind and a
# non-loopback peer must present the helper-login session, whose
# store check binds the record to its remote address and expiry.
# Those cells below are regressions that green today, deliberately
# re-judged on the far side of the process boundary: the one red
# is the premise that the process accepting and judging is a
# companion, not the caller. The non-loopback peer is presented
# the t/1077/t/1092 way, by connecting to this machine's own
# non-loopback interface address while claiming a loopback Host
# and Origin, so a gate that trusted a header, a parent-supplied
# claim or the bind instead of the accepted socket reds here.
# A session created in the store AFTER start must be admitted and
# one deleted after start refused: the companion reads the store
# for itself, never a spawn-time snapshot of who is logged in.
#
# F SEAMS THAT MUST RECOMPOSE, NOT PINNED BEYOND TODAY:
# - 573 revocation is NOT merged. Nothing here pins a live
#   subscribed socket being dropped when its session is revoked,
#   nor a revocation frame or its bound; only a NEW subscription
#   on a deleted or expired record is refused, which stands
#   today. When 573 merges, this family gains the end-to-end cell
#   (revocation reaches live companion sockets inside 573's named
#   bound, re-subscribe refused) in whatever transport 573 rules.
# - 630 port-aware trust is NOT merged, and today's local-alias
#   check is the port-blind road 630 exists to close. So no cell
#   here judges a loopback Origin or Host on a DIFFERENT port,
#   either way: same-authority passes, a foreign authority is
#   refused, and the different-port matrix (port judged where one
#   stands, absent means scheme default, loopback same-port only,
#   proxy explicit) is 630's to pin at this seam when it merges.
#   Inventing its answers here would cement the defect or pre-empt
#   the ruling.
# - 545 (peer gate changes for LAN/Tailscale) may move which peers
#   are exempt; 547 (TLS) may add a second listener and must not
#   reintroduce plain loopback trust for bridged peers; 549 frame
#   bounds. The cells judge today's peer kinds only.
#   RECOMPOSE-547, checked cell by cell (Iris pin attack, fault
#   6): NO cell in this file carries the tag, because none breaks
#   on a second listener. Every exactly-one cell here (F cell 2,
#   G crash cell 3, the owner reads in G stop and the parent-death
#   set) counts the processes owning ONE named configured port,
#   and 547's wss listener stands on its own port; no cell here
#   censuses the companion's whole TCP set. That census is
#   t/1233's, where cells 4 and 5 carry RECOMPOSE-547 in their
#   names. The one 547 shape that would reach this file is not a
#   second listener but a redefinition - the configured port made
#   TLS-only, or a bridge that presents LAN peers as loopback -
#   and then the F set recomposes in that change, the invariant
#   surviving whole: the kernel peer of the accepted socket
#   decides, never a header, a parent claim or a bridge's word.
#
# G REST: the orphan risk is the command producer, a real child
# process; a collector subscription is an in-loop record whose
# loop process belongs to CollectorRunner, not the companion, so
# no collector pid is invented here. Producers are staged the
# t/1046/t/1096 way, real skill commands printing their own pids:
# - stop judges producers: a TERM-ignoring producer and a family
#   (leader plus TERM-ignoring descendant, POSIX) are gone WHEN
#   stop returns, not eventually - a clean verdict over a standing
#   family reds (479).
# - companion killed outright with two producers blocked reading
#   their stdin: both gone inside 10 seconds. That is the honest
#   macOS-shaped contract (EOF is the only road there, ruling 3):
#   it reds if any other process - the parent, a sibling producer -
#   inherited a copy of a producer pipe end (593), because then no
#   EOF ever arrives. A producer that ignores its pipes and every
#   signal it can ignore is NOT pinned under companion kill -9:
#   with the companion dead nobody stands to escalate, and no
#   POSIX-portable mechanism in the ruling reaches it; if Ryan
#   wants that cell it needs a containment ruling first (job
#   object, PDEATHSIG), named here rather than faked.
# - parent killed outright, and parent sent SIGINT and SIGTERM
#   (POSIX; a bare WebSocket parent installs no handler today, so
#   the signal ends the parent and control-channel EOF must do the
#   rest - the signal goes to the parent pid alone, never its
#   process group, so the companion cannot green by being
#   signalled directly): companion and a TERM-ignoring producer
#   gone inside 10 seconds, port bindable. The stubborn producer
#   is what tells a real teardown, escalation and all, from a
#   companion that merely exits on EOF and leaves its family.
#   On Windows there is no POSIX signal delivery to stage, so the
#   interrupt cells skip by name and the parent-termination cell
#   carries that platform.
# - no automatic restart, loud death and the zombie reaped stand
#   with producers up, where t/1232 judged them bare.
#
# Premise discipline: while the listener owner is the caller or
# the staged parent itself, the premise cell reds by name and the
# destructive dependent cells skip with that reason, counted in
# the plan. This file never kills itself, and an in-process server
# dying with its parent never greens a teardown cell. Auth and
# stop-producer cells are safe today and judge as regressions.
# Every wait is bounded; cleanup kills every staged pid on every
# path. One fixture home: the folder registry is process-wide.
#
# RED RECORD, attack round, run 19 Dec 2026 on the threaded
# Linux VM over e782b8623 with Iris faults 1, 5 and 6 corrected
# (36 seconds; the opening run at 22f6a5a2e stood at 66 cells,
# the same 6 reds, 34 skips): 6 subtests, 67 cells, exactly 6
# red, every one a premise - F cell 3 (listener owner is the
# caller), G stop cell 4, G crash cell 4, and cell 3 of each
# parent-death subtest (owner is the staged parent). 26 cells
# judged green: wide-bind start, one owner, loopback exemption,
# all five handshake trust cells, stop clean inside 10 seconds
# over a dead stubborn producer, family leader and descendant
# (dead-or-zombie: the in-process stop KILLs the leaders and
# leaves them unreaped, found by the first run), listener unowned
# and port bindable inside its bound, producers staged in every
# subtest. 35 named skips: the 11 non-loopback cells - the new F
# LAN premise cell plus the 10 LAN cells - because the probe
# listener on 0.0.0.0 never accepted a connection to this VM's
# interface address inside 5 seconds (it answers through a proxy
# that never reaches the listener), so the presentation is
# UNPROVEN here and the set is UNEXERCISED, never passed, to
# judge on a leg with a reachable LAN address, shapes from
# t/1092; 1 stop zombie, 8 companion-crash and 15 parent-death
# dependent cells behind their premise reds. Fault 1 as
# corrected: that unproven presentation, or a loopback red
# already standing, is the only LAN skip left. Where the probe
# accepts a non-loopback peer AND this server served its loopback
# subscription, the premise cell greens on those two facts and a
# companion that refuses the LAN connection, drops the handshake
# or answers no frame at all reds the 10 LAN cells one by one -
# the refused-producer and send cells guarded on an answered
# refusal, so silence greens nothing. That red road cannot be
# staged on this VM and stands unexercised with the set; it is
# not claimed as run. Fault 5: no instant bind probe remains in
# this file - parent death, G stop and G crash all judge owners
# empty and bindable inside a stated bound, owners deciding.
# Fault 6: no RECOMPOSE-547 cell here, for the reason named in
# the seams above.
# ----------------------------------------------------------------

plan tests => 6;

my $WINDOWS = $^O eq 'MSWin32' ? 1 : 0;
my $SCRATCH = tempdir( CLEANUP => 1 );
my $JSON    = JSON::PP->new->allow_nonref;
my $GATE_REFUSAL =
  'Subscription refused: the helper login is required before this subscription is accepted';

my @SERVERS;
my %CHILDREN;
my %REAPED;
my @STAGED_PIDS;    # producers, hygiene at END only

END {
    for my $server (@SERVERS) { eval { $server->stop }; }
    for my $pid ( keys %CHILDREN, @STAGED_PIDS ) {
        next if !defined $pid || $REAPED{$pid} || $pid == $$;
        kill 9, $pid if kill( 0, $pid );
    }
}

# --- bounded helpers (the t/1232 shapes) -------------------------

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

# Dead, or a zombie nobody has collected yet. For PRODUCERS only:
# a KILLed producer whose parent has not reaped it is not standing
# and not an orphan, and today the in-process stop leaves exactly
# that shape. The companion cells keep _alive, because there the
# zombie itself is the defect.
sub _gone {
    my ($pid) = @_;
    return 1 if !_alive($pid);
    return 0 if $WINDOWS;
    if ( open my $fh, '<', "/proc/$pid/stat" ) {
        my $stat = do { local $/; <$fh> };
        close $fh;
        return ( defined $stat && $stat =~ /\) Z / ) ? 1 : 0;
    }
    local $?;
    my $state = qx{ps -p $pid -o state= 2>/dev/null};
    return ( defined $state && $state =~ /Z/ ) ? 1 : 0;
}

sub _bindable {
    my ($port) = @_;
    my %args = ( LocalAddr => '127.0.0.1', LocalPort => $port, Listen => 1, Proto => 'tcp' );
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

sub _listener_owners {
    my ($port) = @_;
    if ($WINDOWS) {
        open my $fh, '-|', 'netstat', '-ano', '-p', 'TCP' or return ();
        my @owners;
        while ( my $line = <$fh> ) {
            push @owners, $2 + 0
              if $line =~ /\A\s*TCP\s+\S+:(\d+)\s+\S+\s+LISTENING\s+(\d+)/i && $1 == $port;
        }
        close $fh;
        my %seen;
        return grep { !$seen{$_}++ } @owners;
    }
    if ( -f '/proc/net/tcp' ) {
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
                if ( defined $target && $target =~ /\Asocket:\[(\d+)\]\z/ && $inode{$1} ) {
                    push @owners, $pid + 0;
                    last;
                }
            }
        }
        return @owners;
    }
    my ($lsof) = grep { -x } ( '/usr/sbin/lsof', '/usr/bin/lsof', '/opt/homebrew/bin/lsof' );
    $lsof = 'lsof' if !$lsof;
    open my $fh, '-|', $lsof, '-nP', "-iTCP:$port", '-sTCP:LISTEN', '-t' or return ();
    my @owners;
    while ( my $line = <$fh> ) { push @owners, $1 + 0 if $line =~ /\A(\d+)\s*\z/; }
    close $fh;
    my %seen;
    return grep { !$seen{$_}++ } @owners;
}

# This machine's non-loopback interface address, only when a
# listener here can actually be reached at it (t/1077 whole).
# Returns (address, accepted peer, undef) when the presentation
# is PROVEN, or (undef, undef, reason) when it is not. The
# distinction is load-bearing (Iris pin attack, fault 1): an
# unproven presentation is the only honest LAN skip, while a
# proven one makes every later LAN silence the server's fault,
# never the environment's.
sub _lan_ip {
    my $s = IO::Socket::INET->new( PeerAddr => '192.0.2.1', PeerPort => 9, Proto => 'udp' );
    return ( undef, undef, 'no route names a non-loopback interface address' ) if !$s;
    my $ip = $s->sockhost;
    return ( undef, undef, 'the only interface address is loopback' )
      if !$ip || $ip =~ /\A127\./ || $ip eq '0.0.0.0';
    my %args = ( LocalAddr => '0.0.0.0', LocalPort => 0, Proto => 'tcp', Listen => 1 );
    $args{ReuseAddr} = 1 if !$WINDOWS;
    my $listener = IO::Socket::INET->new(%args);
    return ( undef, undef, "the presentation probe listener could not bind 0.0.0.0: $!" )
      if !$listener;
    my $port = $listener->sockport;
    require Developer::Dashboard::GoRoutine;
    # A connect that merely succeeds proves nothing: this VM's own
    # interface address answers through a proxy that never reaches
    # the listener. The address counts only when the listener
    # ACCEPTS the connection and sees a non-loopback peer - the
    # exact presentation the gate cells need.
    my $probe =
      "use IO::Socket::INET (); my \$c = IO::Socket::INET->new( PeerAddr => '$ip', PeerPort => $port, Proto => 'tcp', Timeout => 3 ); sleep 2 if \$c; exit( \$c ? 0 : 1 );";
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', $probe ], {} );
    my $select = IO::Select->new($listener);
    my $peer;
    if ( $select->can_read(5) ) {
        my $accepted = $listener->accept;
        $peer = $accepted->peerhost if $accepted;
        close $accepted if $accepted;
    }
    Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' )
      if !Developer::Dashboard::GoRoutine::process_exited($pid);
    Developer::Dashboard::GoRoutine::wait_process($pid);
    close $listener;
    return ( $ip, $peer, undef )
      if defined $peer && $peer !~ /\A127\./ && $peer ne '0.0.0.0';
    return ( undef, undef,
        defined $peer
        ? "the probe listener on 0.0.0.0 accepted only a loopback peer ($peer) for $ip"
        : "the probe listener on 0.0.0.0 never accepted a connection to $ip inside 5 seconds (this VM answers its own interface address through a proxy that never reaches the listener)" );
}

# --- fixture home, commands, sessions ----------------------------

my %FIXTURE;

sub _fixture {
    return \%FIXTURE if $FIXTURE{paths};
    my $home = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

    my $cli_dir = File::Spec->catdir( $paths->skill_root('wsfixture'), 'cli' );
    make_path($cli_dir);
    my %commands = (
        lines =>
          "print 'pid ', \$\$, \"\\n\";\nprint 'args: ', join( ' ', \@ARGV ), \"\\n\";\n"
          . "for my \$i ( 1 .. 600 ) { print \"line \$i\\n\"; select( undef, undef, undef, 0.1 ); }\n",
        echo =>
          "print 'pid ', \$\$, \"\\n\";\nwhile ( my \$line = <STDIN> ) { chomp \$line; print \"echo: \$line\\n\"; }\n",
        stubborn =>
          "\$SIG{TERM} = 'IGNORE';\nprint 'pid ', \$\$, \"\\n\";\n"
          . "for my \$i ( 1 .. 600 ) { print \"stubborn \$i\\n\"; sleep 1; }\n",
        family => <<'FAMILY',
$SIG{TERM} = 'IGNORE';
my $child = 'none';
if ( $^O ne 'MSWin32' ) {
    my $pid = fork();
    if ( defined $pid && $pid == 0 ) {
        $SIG{TERM} = 'IGNORE';
        sleep 1 while 1;
        exit 0;
    }
    $child = $pid if $pid;
}
print 'pid ', $$, "\n";
print "child $child\n";
for my $i ( 1 .. 600 ) { print "family $i\n"; sleep 1; }
FAMILY
    );
    for my $name ( keys %commands ) {
        my $script = File::Spec->catfile( $cli_dir, $name );
        open my $fh, '>', $script or die "cannot write fixture $name: $!";
        print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\n" . $commands{$name};
        close $fh;
        chmod 0755, $script;
    }

    require Developer::Dashboard::Auth;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::SessionStore;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth  = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    %FIXTURE = (
        home     => $home,
        paths    => $paths,
        config   => $config,
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
    );
    return \%FIXTURE;
}

sub _cookie_for {
    my ( $f, %args ) = @_;
    my $session = $f->{sessions}->create( username => 'ws-helper', %args );
    return ( 'dashboard_session=' . $session->{session_id}, $session );
}

sub _server_on {
    my ( $f, $host, %args ) = @_;
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $f->{config},
        { host => $host, websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths => $f->{paths}, idle_seconds => 30, setup_seconds => 30, %args );
    push @SERVERS, $server;
    return ( $server, $port );
}

# --- the wire -----------------------------------------------------

sub _envelope {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( undef, undef ) if !$env || ref $env ne 'HASH' || !exists $env->{identity};
    return ( $env->{identity},
        defined $env->{payload} && !ref $env->{payload} ? $env->{payload} : undef );
}

# Reads text envelopes until $done->(\@payloads) or the bound.
# Payloads are [identity, text] pairs; a non-envelope text frame
# keeps identity undef so a wrong answer is an answer, not silence.
sub _collect {
    my ( $sock, $seconds, $done ) = @_;
    my @got;
    return \@got if !$sock;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        last if $done && $done->( \@got );
        my ( $op, $frame ) =
          Local::WebSocketProbe::ws_recv_frame( $sock, $deadline - time() );
        last if !defined $op || $op == 8;
        next if $op != 1;
        my ( $id, $payload ) = _envelope($frame);
        push @got, [ $id, defined $payload ? $payload : $frame ];
    }
    return \@got;
}

sub _texts { my ( $got, $id ) = @_; return map { $_->[1] } grep { ( $_->[0] // '' ) eq $id } @{$got} }

sub _subscribe {
    my ( $port, $subscription, %opts ) = @_;
    my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake( $port, %opts );
    return ( undef, $status ) if !$sock || ( $status // '' ) !~ /101/;
    Local::WebSocketProbe::ws_send_text( $sock, $subscription );
    return ( $sock, $status );
}

# One subscription judged for the exact gate refusal. Returns
# (answered, refused_exactly, socket_kept_open).
sub _gate_probe {
    my ( $port, $subscription, %opts ) = @_;
    my ($sock) = _subscribe( $port, $subscription, %opts );
    return ( 0, 0, undef ) if !$sock;
    my $got = _collect( $sock, 5, sub { @{ $_[0] } >= 1 } );
    return ( 0, 0, $sock ) if !@{$got};
    my $exact = ( $got->[0][0] // '' ) eq $subscription && $got->[0][1] eq $GATE_REFUSAL ? 1 : 0;
    return ( 1, $exact, $sock );
}

# Stages a real producer and reads its own pid line off the wire.
# Returns (socket, pid, payloads).
sub _stage_producer {
    my ( $port, $subscription, $extra ) = @_;
    my ($sock) = _subscribe( $port, $subscription );
    return ( undef, undef, [] ) if !$sock;
    my $got = _collect(
        $sock, 10,
        sub {
            my @t = _texts( $_[0], $subscription );
            return ( grep { /^pid \d+$/ } @t ) && ( !$extra || grep { /$extra/ } @t );
        }
    );
    my @texts = _texts( $got, $subscription );
    my ($pid) = map { /^pid (\d+)$/ ? $1 + 0 : () } @texts;
    push @STAGED_PIDS, $pid if $pid;
    return ( $sock, $pid, \@texts );
}

# --- staged parent process (t/1232 shape) -------------------------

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
my $server = Developer::Dashboard::WebSocket->new(
    paths => $paths, idle_seconds => 30, setup_seconds => 30 );
$server->start;
open my $rf, '>', "$ready.tmp" or die "parent ready: $!";
print {$rf} "$$\n" . $server->port . "\n";
close $rf;
rename "$ready.tmp", $ready or die "parent ready rename: $!";
sleep 1 while 1;
PERL

my $parent_seq = 0;

# Stages a real parent serving a stubborn producer, then ends the
# parent the named way. Judges 8 cells; the caller owns the plan.
sub _parent_death_cells {
    my ( $label, $end_parent ) = @_;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $f->{config},
        { host => '127.0.0.1', websocket_port => $port } );
    my $seq   = ++$parent_seq;
    my $ready = File::Spec->catfile( $SCRATCH, "parent-$seq.ready" );
    my $log   = File::Spec->catfile( $SCRATCH, "parent-$seq.log" );
    my $parent = _spawn_perl( $PARENT_SCRIPT, $log, $ready );
    my $reported = _wait_ready( $ready, 30, $parent );
    my ( $reported_pid, $reported_port ) =
      defined $reported ? ( $reported =~ /\A(\d+)\n(\d+)\n/ ) : ( undef, undef );
    my $up = defined $reported_pid && $reported_pid == $parent && $reported_port == $port;
    ok( $up, "$label: the real parent started the server and reported its pid and port" )
      or diag "parent $parent reported: " . ( $reported // 'nothing' ) . " (log $log)";

    my $id = "ws:cmd:death$seq:wsfixture.stubborn";
    my ( $sock, $producer ) = $up ? _stage_producer( $port, $id ) : ( undef, undef );
    ok( defined $producer && _alive($producer),
        "$label: a TERM-ignoring producer stands, named by its own pid line" );

    my @owners    = $up ? _listener_owners($port) : ();
    my $companion = @owners == 1 ? $owners[0] : undef;
    my $distinct  = defined $companion && $companion != $parent && $companion != $$ ? 1 : 0;
    ok( $distinct,
        "$label premise: the companion is neither the parent nor this test, so teardown cannot green by dying with either" )
      or diag 'listener owners: ' . join( ',', @owners ) . "; parent $parent, test $$";

  SKIP: {
        if ( !$distinct ) {
            # Hygiene, not judgement: the parent still ends so no
            # staged process outlives the subtest.
            kill 9, $parent if _alive($parent);
            _within( 10, sub { _child_exited($parent) } );
            close $sock if $sock;
            skip 'no companion stands apart from the parent (premise cell above is the red)', 5;
        }
        my $at = time();
        $end_parent->($parent);
        my ($parent_dead) = _within( 10, sub { _child_exited($parent) } );
        ok( $parent_dead, "$label: the parent process is dead and reaped" );
        my $remain = sub { my $r = 10 - ( time() - $at ); return $r > 0 ? $r : 0 };
        my ($companion_gone) = _within( $remain->(), sub { !_alive($companion) } );
        ok( $companion_gone, "$label: no orphan companion inside 10 seconds of the parent death" );
        my ($producer_gone) = _within( $remain->(), sub { defined $producer && _gone($producer) } );
        ok( $producer_gone,
            "$label: the TERM-ignoring producer is not orphaned inside the same 10 seconds - a real teardown, escalation and all, not a bare exit on EOF" );
        my ($free) =
          _within( $remain->(), sub { !_listener_owners($port) && _bindable($port) } );
        ok( $free,
            "$label: no process owns the websocket listener and the port is bindable again inside the same 10 seconds (owners empty is the deciding fact, bindable alone never is)" );
        my @after = _listener_owners($port);
        is_deeply( \@after, [], "$label: no process owns the websocket listener afterwards" );
        close $sock if $sock;
        kill 9, grep { $_ != $$ } @after;
    }
    return;
}

# === F. Auth, judged where the socket was accepted =================

subtest 'F: peer gate, session and handshake trust across the boundary' => sub {
    plan tests => 20;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    my ( $server, $port ) = _server_on( $f, '0.0.0.0' );
    my ( $started, undef, $error ) = _bounded( 40, sub { $server->start } );
    ok( $started, 'F: the wide-bind server starts' ) or diag "start error: $error";

    my @owners = $started ? _listener_owners($port) : ();
    is( scalar @owners, 1, 'F: exactly one process owns the listener it judges auth on' )
      or diag "listener owners: @owners";
    ok( @owners == 1 && $owners[0] != $$,
        'F premise: auth is judged in the companion process that accepted the socket, not the caller' )
      or diag 'listener owner is ' . ( $owners[0] // 'nobody' ) . ", caller is $$";

    # Loopback exemption, exactly as today: no session, wide bind.
    my $loop_id = 'ws:cmd:loop595:wsfixture.lines?loop';
    my ($loop) = $started ? _subscribe( $port, $loop_id ) : (undef);
    my $loop_got = _collect( $loop, 10,
        sub { grep { $_ eq 'args: loop' } _texts( $_[0], $loop_id ) } );
    my $loop_serving = ( grep { $_ eq 'args: loop' } _texts( $loop_got, $loop_id ) ) ? 1 : 0;
    ok( $loop_serving,
        'F: a loopback peer with no session is exempt on the wide bind, as today - the peer decides, not the bind' );
    close $loop if $loop;

    # Handshake trust. Same authority passes, foreign is refused;
    # a loopback authority on a different port is 630's seam and
    # is judged neither way here (header).
    my @handshakes = (
        [ 'a cross-site Origin is refused 403 and closed, loopback peer or not',
            { origin => 'https://evil.example.com' }, 403 ],
        [ 'the opaque null Origin is refused 403', { origin => 'null' }, 403 ],
        [ 'a cross-site Referer with no Origin is refused 403',
            { referer => 'https://evil.example.com/page' }, 403 ],
        [ 'an untrusted Host is refused 403', { host_header => 'evil.example.com' }, 403 ],
        [ 'a same-authority Origin handshakes 101',
            { origin => "http://127.0.0.1:$port" }, 101 ],
    );
    for my $case (@handshakes) {
        my ( $name, $opts, $want ) = @{$case};
        my ( $sock, $status ) =
          $started ? Local::WebSocketProbe::ws_handshake( $port, %{$opts} ) : ( undef, undef );
        my $closed = $want == 403 && $sock
          ? Local::WebSocketProbe::ws_socket_closed( $sock, 3 ) : 1;
        ok( defined $status && $status =~ m{^HTTP/1\.1 $want\b} && $closed, "F: $name" )
          or diag 'status: ' . ( $status // 'none' );
        close $sock if $sock;
    }

    # LAN premise, two proven facts and no third road (Iris pin
    # attack, fault 1). The presentation probe above must have
    # ACCEPTED a non-loopback peer on a 0.0.0.0 listener in this
    # very environment, and the loopback subscription above must
    # have been served by this very server. Only an unproven
    # presentation (the VM proxy case) or a loopback red already
    # standing skips the set, by name. When both facts stand,
    # there is no skip left: a companion that refuses the LAN
    # connection, drops the handshake or answers no frame at all
    # reds the LAN cells below one by one - silence from a proven
    # reachable address is the server's fault, and a broken or
    # LAN-refusing companion can never green this leg by saying
    # nothing.
    my ( $lan, $lan_peer, $lan_why ) = $started ? _lan_ip() : ( undef, undef, undef );
  SKIP: {
        skip 'the server never started or its loopback subscription was not served (the reds above stand), so no LAN silence can be laid on the LAN road', 11
          if !$started || !$loop_serving;
        skip "no non-loopback peer can be presented in this environment: $lan_why - the LAN cells are UNEXERCISED here, never passed, and a proof leg with a reachable LAN address must judge them", 11
          if !$lan;
        ok( $lan && $lan_peer && $lan_peer !~ /\A127\./ && $loop_serving,
            "F LAN premise: a probe listener on 0.0.0.0 accepted the non-loopback peer $lan_peer at $lan and this server served its loopback subscription, so any LAN refusal or silence below is a red, never a skip" );

        # Every LAN connection claims a loopback Host and Origin:
        # only the kernel peer may decide.
        my %claims = (
            host        => $lan,
            host_header => "127.0.0.1:$port",
            origin      => "http://127.0.0.1:$port",
        );
        my $refused_id = 'ws:cmd:refused595:wsfixture.lines?secret';
        my ( $answered, $exact, $sock ) = _gate_probe( $port, $refused_id, %claims );
        # No frame at all lands here as $answered false and reds
        # this cell and, through the guards below, its dependents.
        # The remaining probes still run, each on its own
        # connection, so a LAN road that answers some kinds and
        # swallows others is named cell by cell, not by one skip.
        ok( $exact,
            'F: a non-loopback peer with no session is refused with the exact named refusal, loopback Host and Origin claims notwithstanding - the accepted socket decides, no header and no parent claim' )
          or diag $answered
          ? 'the LAN connection answered, but not with the exact named refusal'
          : "no frame at all from $lan:$port, although the probe listener accepted $lan_peer and loopback was served - a refusing or silent companion, red by name";
        ok( $answered && ( $server->producer_count($refused_id) // -1 ) == 0,
            'F: no producer starts for the refused subscription (judged only over an answered refusal, never green on silence)' );

        # Send stays gated on the refused connection.
        Local::WebSocketProbe::ws_send_text( $sock, "send $refused_id hello" ) if $sock;
        my $send_got = _collect( $sock, 5, sub { @{ $_[0] } >= 1 } );
        ok( $exact && @{$send_got} && $send_got->[0][1] =~ /does not hold a subscription/,
            'F: send from the refused connection holds nothing to send to' )
          or diag 'send answer: ' . join( ' | ', map { $_->[1] } @{$send_got} );
        close $sock if $sock;

        my ( undef, $bogus, $bogus_sock ) = _gate_probe( $port,
            'ws:cmd:bogus595:wsfixture.lines?x', %claims,
            cookie => 'dashboard_session=' . ( 'ab' x 32 ) );
        ok( $bogus, 'F: a well-shaped but unknown session token is refused the same way' );
        close $bogus_sock if $bogus_sock;

        my ($loop_cookie) = _cookie_for( $f, remote_addr => '127.0.0.1' );
        my ( undef, $bound, $bound_sock ) = _gate_probe( $port,
            'ws:cmd:bound595:wsfixture.lines?x', %claims, cookie => $loop_cookie );
        ok( $bound,
            'F: a real session bound to another address is refused from this peer - the record is checked against the accepted socket' );
        close $bound_sock if $bound_sock;

        my ($expired_cookie) = _cookie_for( $f, remote_addr => $lan, ttl_seconds => -3600 );
        my ( undef, $expired, $expired_sock ) = _gate_probe( $port,
            'ws:cmd:expired595:wsfixture.lines?x', %claims, cookie => $expired_cookie );
        ok( $expired, 'F: an expired session for this peer is refused' );
        close $expired_sock if $expired_sock;

        # Deleted after start: a NEW subscription is refused today.
        # Dropping a live socket on revocation is 573, not merged,
        # and is not claimed here (header).
        my ( $deleted_cookie, $deleted_session ) = _cookie_for( $f, remote_addr => $lan );
        $f->{sessions}->delete( $deleted_session->{session_id} );
        my ( undef, $deleted, $deleted_sock ) = _gate_probe( $port,
            'ws:cmd:deleted595:wsfixture.lines?x', %claims, cookie => $deleted_cookie );
        ok( $deleted,
            'F: a session deleted from the store after start is refused for a new subscription - no spawn-time snapshot of logins' );
        close $deleted_sock if $deleted_sock;

        my ( undef, $streams, $streams_sock ) = _gate_probe( $port, 'ws:collectors', %claims );
        ok( $streams,
            'F: the exemption is no wider by kind - a non-loopback collectors stream with no session is refused on the wide bind' );
        close $streams_sock if $streams_sock;

        # Created after start, admitted, and the delta flows.
        my ($lan_cookie) = _cookie_for( $f, remote_addr => $lan );
        my $ok_id = 'ws:cmd:admitted595:wsfixture.lines?delta';
        my ($ok_sock) = _subscribe( $port, $ok_id, %claims, cookie => $lan_cookie );
        my $got = _collect(
            $ok_sock, 10,
            sub {
                my @t = _texts( $_[0], $ok_id );
                return ( grep { $_ eq 'args: delta' } @t ) && ( grep { /^line \d+$/ } @t ) >= 2;
            }
        );
        my @texts = _texts( $got, $ok_id );
        ok( ( grep { $_ eq 'args: delta' } @texts ) && ( grep { /^line \d+$/ } @texts ) >= 2,
            'F: a session created after start, for this peer, is admitted by the companion and its streamed delta arrives' )
          or diag 'received: ' . join( ' | ', @texts );
        is( $server->producer_count($ok_id), 1,
            'F: producer_count answers one for the admitted subscription across the boundary' );
        close $ok_sock if $ok_sock;
    }
    eval { $server->stop };
};

# === G. Stop judges producers ======================================

subtest 'G: stop returns clean only over a dead family' => sub {
    plan tests => 11;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    my ( $server, $port ) = _server_on( $f, '127.0.0.1' );
    my ( $started, undef, $error ) = _bounded( 40, sub { $server->start } );
    ok( $started, 'G stop: start succeeds' ) or diag "start error: $error";

    my ( $s1, $stubborn ) =
      $started ? _stage_producer( $port, 'ws:cmd:stopstub:wsfixture.stubborn' ) : ();
    ok( defined $stubborn && _alive($stubborn), 'G stop: a TERM-ignoring producer stands' );
    my ( $s2, $family, $texts ) = $started
      ? _stage_producer( $port, 'ws:cmd:stopfam:wsfixture.family', qr/^child / ) : ();
    my ($child) = map { /^child (\d+)$/ ? $1 + 0 : () } @{ $texts // [] };
    push @STAGED_PIDS, $child if $child;
    ok( defined $family && _alive($family) && ( $WINDOWS || ( $child && _alive($child) ) ),
        'G stop: a producer family stands, leader and descendant' );

    my @owners    = $started ? _listener_owners($port) : ();
    my $companion = @owners == 1 ? $owners[0] : undef;
    my $distinct  = defined $companion && $companion != $$ ? 1 : 0;
    ok( $distinct, 'G stop premise: the producers are the companion family, not the caller thread' )
      or diag 'listener owners: ' . join( ',', @owners ) . "; caller $$";

    my ( $stopped, undef, $stop_error, $elapsed ) = _bounded( 15, sub { $server->stop } );
    ok( $started && $stopped, 'G stop: stop returns the clean verdict' )
      or diag "stop error: $stop_error";
    cmp_ok( $elapsed, '<=', 10, 'G stop: confirmed inside 10 seconds with producers up' );
    ok( defined $stubborn && _gone($stubborn),
        'G stop: the TERM-ignoring producer is gone when stop returns, not eventually' );
    ok( defined $family && _gone($family), 'G stop: the family leader is gone when stop returns' );
  SKIP: {
        skip 'the descendant shape is POSIX fork ground; a Windows descendant needs a spawn shape this fixture does not stage', 1
          if $WINDOWS;
        ok( defined $child && _gone($child),
            'G stop: the TERM-ignoring descendant is gone too - the verdict judged the family, never the leader alone (479)' );
    }
    my ($free) = _within( 2, sub { !_listener_owners($port) && _bindable($port) } );
    ok( $free,
        'G stop: no process owns the listener and the port is bindable again inside 2 seconds of the verdict (owners empty decides)' );
  SKIP: {
        skip 'no companion stands apart from the caller (premise cell above is the red)', 1
          if !$distinct;
        ok( !_alive($companion), 'G stop: the companion is gone and reaped, no zombie' );
    }
    close $s1 if $s1;
    close $s2 if $s2;
};

# === G. Companion crash with producers up ==========================

subtest 'G: companion killed outright, producers not orphaned, loud, no restart' => sub {
    plan tests => 12;
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    my ( $server, $port ) = _server_on( $f, '127.0.0.1' );
    my ( $started, undef, $error ) = _bounded( 40, sub { $server->start } );
    ok( $started, 'G crash: start succeeds' ) or diag "start error: $error";

    # Two producers blocked on their stdin at once: EOF reaches
    # each only if nobody else inherited its pipe ends.
    my ( $s1, $p1 ) = $started ? _stage_producer( $port, 'ws:cmd:crashone:wsfixture.echo' ) : ();
    my ( $s2, $p2 ) = $started ? _stage_producer( $port, 'ws:cmd:crashtwo:wsfixture.echo' ) : ();
    ok( defined $p1 && defined $p2 && $p1 != $p2 && _alive($p1) && _alive($p2),
        'G crash: two producers stand blocked on their own stdin' );

    my @owners = $started ? _listener_owners($port) : ();
    is( scalar @owners, 1, 'G crash: exactly one process owns the listener' )
      or diag "listener owners: @owners";
    my $companion = @owners == 1 ? $owners[0] : undef;
    my $distinct  = defined $companion && $companion != $$ ? 1 : 0;
    ok( $distinct, 'G crash premise: the companion can be killed without killing the caller' )
      or diag 'listener owner is ' . ( $companion // 'nobody' ) . ", caller is $$";

  SKIP: {
        if ( !$distinct ) {
            eval { $server->stop };
            close $s1 if $s1;
            close $s2 if $s2;
            skip 'no companion stands apart from the caller to kill (premise cell above is the red)', 8;
        }
        my $capture = File::Spec->catfile( $SCRATCH, 'crash.stderr' );
        open my $saved, '>&', \*STDERR or die "save stderr: $!";
        open STDERR, '>', $capture    or die "capture stderr: $!";

        my $at = time();
        kill 9, $companion;
        my ($unheld) = _within( 10, sub { !_listener_owners($port) } );
        my $remain = 10 - ( time() - $at );
        my ($producers_gone) = _within( $remain > 0 ? $remain : 0,
            sub { _gone($p1) && _gone($p2) } );

        my $restarted = 0;
        my $deadline  = time() + 5;
        while ( time() < $deadline ) {
            if ( _listener_owners($port) ) { $restarted = 1; last; }
            sleep 0.25;
        }
        my ( undef, undef, $count_error ) = _bounded( 10, sub { $server->producer_count } );
        my ( $stop_ok, undef, $stop_error, $stop_elapsed ) =
          _bounded( 15, sub { $server->stop } );

        open STDERR, '>&', $saved or die "restore stderr: $!";
        close $saved;
        my $warned = '';
        if ( open my $fh, '<', $capture ) { $warned = do { local $/; <$fh> } // ''; close $fh; }

        ok( $unheld, 'G crash: the port is unheld inside 10 seconds of the kill' );
        ok( $producers_gone,
            'G crash: neither producer is orphaned inside the same 10 seconds - EOF reached each, so no pipe end was inherited elsewhere (593)' )
          or diag "producers $p1 and $p2, alive: " . _alive($p1) . ' ' . _alive($p2);
        ok( !$restarted, 'G crash: nothing restarts it silently while producers were up' );
        my $loud = join( "\n", $warned, $count_error, $stop_error );
        ok( $loud =~ /(?:websocket|companion|realtime)/i
              && $loud =~ /(?:died|dead|exit|down|fault|lost|fail|eof|crash|killed|did not stop cleanly)/i,
            'G crash: the death is loud by the time stop answers, realtime down named' )
          or diag "stderr, producer_count and stop between them said: $loud";
        cmp_ok( $stop_elapsed, '<=', 10, 'G crash: stop after the crash answers inside 10 seconds' );
        ok( !_alive($companion), 'G crash: the companion is reaped after stop, no zombie' );
        my ( $again, undef, $again_error, $again_elapsed ) = _bounded( 15, sub { $server->stop } );
        ok( $again == $stop_ok && $again_elapsed <= 10,
            'G crash: a second stop repeats the first verdict without hanging (479)' )
          or diag "first: $stop_error; second: $again_error";
        my ($free) = _within( 10, sub { !_listener_owners($port) && _bindable($port) } );
        ok( $free,
            'G crash: no process owns the listener and the port is bindable again inside 10 seconds at the end (owners empty decides, never an instant bind probe)' );
        close $s1 if $s1;
        close $s2 if $s2;
    }
};

# === G. Parent death, three ways ===================================

subtest 'G: parent killed outright, no orphan companion or producer' => sub {
    plan tests => 8;
    _parent_death_cells( 'G parent kill -9', sub { kill 9, $_[0] } );
};

for my $signal (qw(INT TERM)) {
    subtest "G: parent sent SIG$signal alone, companion tears the family down" => sub {
        plan tests => 8;
      SKIP: {
            skip 'no POSIX signal delivery to stage on Windows; parent termination carries that platform', 8
              if $WINDOWS;
            _parent_death_cells( "G parent SIG$signal", sub { kill $signal, $_[0] } );
        }
    };
}

__END__

=pod

=head1 NAME

t/1234-issue595-auth-producers.t - issue 595 families F and G rest: auth across the companion boundary, producer orphans and interrupt

=head1 PURPOSE

Pins that moving the WebSocket loop into a companion process moves
the auth judgement with the socket: the loopback exemption exactly
as it stands today and no wider by kind, a non-loopback peer
refused with the exact named refusal despite loopback Host and
Origin claims, unknown, address-mismatched, expired and deleted
sessions refused, a session created after start admitted with its
delta flowing, and the handshake trust checks (cross-site Origin
and Referer, null Origin, untrusted Host refused 403;
same-authority admitted). Beside it, the producer lifecycle: stop
returns clean only over a dead TERM-ignoring family, a companion
killed outright orphans neither of two stdin-blocked producers and
dies loud with no silent restart and no zombie, and a parent killed
outright or sent SIGINT or SIGTERM alone leaves no orphan companion
or stubborn producer inside ten seconds.

=head1 WHY IT EXISTS

A process boundary is where auth quietly widens: a peer claim
supplied by the parent, a header trusted instead of the kernel
address, a login snapshot taken at spawn, or a pipe end inherited
by the wrong process so a producer never sees EOF and outlives
everyone. The cells judge the accepted socket, the store as it
stands after start, and real process families, so each of those
losses reds by name. Revocation of live sockets (573) and
port-aware alias trust (630) are not merged; the header names both
seams and no cell invents their answers.

=head1 WHEN TO USE

Run it when the websocket spawn, accept, gate, session, stop or
teardown machinery changes, and recompose the named cells when 545,
547, 573 or 630 merge.

=head1 HOW TO USE

    prove -Ilib -Iblib/lib -Iblib/arch t/1234-issue595-auth-producers.t

One fixture home, free ports, a non-loopback peer presented through
this machine's own interface address only where a probe listener
actually accepts one and the server served loopback (named skip
where the presentation is unproven; where it is proven, LAN silence
reds cell by cell and never skips), real staged parents and
producers, every wait bounded, cleanup on every path.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

The non-loopback client connects to the machine's LAN address while
sending Host and Origin for 127.0.0.1, so only a gate reading the
kernel peer refuses it.

=head1 EXPECTED STATE

After the companion lands: all 67 cells pass on threaded and
threadless perls alike, with only the named platform skips (no
reachable non-loopback peer, POSIX descendant and signal shapes
on Windows). At the master the pins opened on, threaded Linux:
exactly six reds, every one a companion premise (the listener
owner is the caller, or the staged parent), the auth regressions
and stop-family cells green, and the destructive cells skipped by
name behind their premises; the non-loopback set was unexercised
on that VM, whose interface address never reaches its own
listener. On a threadless perl the starts red at go() itself,
which is the ticket. The full cell-by-cell record stands in the
file header.

=cut
