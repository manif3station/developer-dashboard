use strict;
use warnings;

use Digest::SHA qw(sha1);
use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Select;
use IO::Socket::INET;
use JSON::PP ();
use MIME::Base64 qw(encode_base64);
use Test::More tests => 48;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

# Issue 595, families A (the headline) and D (the port core), under
# Ryan's ruling of 19 Dec 2026: the companion process binds its own
# WebSocket listener, reports the real host and port in its readiness
# frame, start() blocks to proven readiness, a held port is a loud
# setup failure naming host:port with the holder untouched and still
# answering, never killed, never port-walking, never a silent second
# server, and readiness is claimed only when the OWNED companion
# answers. Port 0 is allowed and the real port is known only from
# readiness. SO_REUSEADDR is re-judged per platform by these cells,
# not carried blind: the foreign holders below bind WITHOUT reuse,
# so a Windows reuse hijack of a standing listener reds the loud
# failure cells there instead of hiding behind a POSIX shape.
#
# THERE IS NO THREAD GUARD IN THIS FILE, BY DESIGN. The whole ticket
# is that plain go() needs ithreads and a threadless perl silently
# loses realtime; the threadless Mac leg is deciding. A skip is never
# a pass, so every cell here judges on threadless and threaded perls
# alike. On master today a threadless perl cannot start the serving
# loop at all and the headline reds for exactly that reason; on a
# threaded perl master serves in-process, so the realtime cells may
# green and the companion-identity cells (the listener owned by a
# different process, that process gone and reaped after stop) red.
# Both are honest reds. The held-port cells mostly green on master
# because the parent binds today; they stand so the companion road
# cannot regress loudness, holder safety or wrong-server readiness.
#
# Outcomes only, through the existing public surface: new, start,
# stop, port, producer_count, real sockets and real processes. No
# method name is invented here. port() already exists and already
# means "the port the listener is bound to, or undef before start",
# so port 0 is judged through it: after readiness it must carry the
# real nonzero port the companion reported, and after a failed start
# it must be undef. There is no companion pid accessor and none is
# demanded: the companion is identified from the ground, as the one
# process the operating system says owns the listening socket
# (/proc socket inodes on Linux, lsof on macOS, netstat -ano on
# Windows; the same proven output shapes RuntimeManager parses, read
# here independently so the product never judges itself). Where a
# platform cannot show a fact (the executable behind a pid off
# Linux, parentage on Windows, a missing lsof), the cell skips by
# name rather than faking a shape.
#
# Seams that may recompose, named so nobody pretends today's surface
# is final: 547 (where TLS terminates; a second wss listener would
# widen the exactly-one-listener reading of the owner cells, which
# judge the configured plain port only), 545 (peer gate from the
# accepted socket), 548 (delta honesty), 549 (frame encoding), 573
# (revocation transport), 630 (the port rule) and 593 (the spawn
# API). This file judges the plain configured port and the command
# round trip; auth, revocation and control-channel cells are the
# sibling families.
#
# SHIPPING QUESTION FOR THE PARENT, NOT DECIDED HERE: this file uses
# real sockets and real fixture processes and reads the operating
# system's listener census. The t/1043 socket family ships (only the
# JavaScript driver files stand in MANIFEST.SKIP), but a CPAN tester
# box may refuse /proc fd reads of even its own children or lack
# lsof; those cells skip by name, yet whether the file ships or
# joins MANIFEST.SKIP is the parent's call. MANIFEST.SKIP is not
# edited here.
#
# Every wait is bounded and reds a cell rather than hanging a leg,
# fixture holders self-terminate and are killed on every path, and
# the plan is exact: a failed start still emits every later cell as
# a failure or a named skip, never a vanished count.

my $JSON = JSON::PP->new->allow_nonref;

require Developer::Dashboard::WebSocket;
require Developer::Dashboard::GoRoutine;

my @FIXTURE_PIDS;
my @SERVERS;

END {
    for my $server (@SERVERS) { eval { $server->stop } }
    for my $pid (@FIXTURE_PIDS) {
        eval { Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' ) };
        eval { Developer::Dashboard::GoRoutine::wait_process($pid) };
    }
}

sub skip_cell {
    my ($reason) = @_;
    Test::More->builder->skip($reason);
    return;
}

# listener_owners($port)
# The pids the operating system says own a listening socket on the
# port, read independently of the product. Output: an array
# reference (possibly empty), or undef when this platform offers no
# census this file can read honestly.
sub listener_owners {
    my ($port) = @_;
    return undef if !defined $port || $port !~ /\A\d+\z/ || !$port;
    $port += 0;
    local $?;

    if ( $^O eq 'linux' ) {
        return undef if !-r '/proc/net/tcp';
        my $hex_port = sprintf '%04X', $port;
        my %inode;
        for my $file ( '/proc/net/tcp', '/proc/net/tcp6' ) {
            next if !-r $file;
            open my $fh, '<', $file or next;
            while ( my $line = <$fh> ) {
                my @fields = split ' ', $line;
                next if @fields < 10;
                my ( undef, $local_port ) = split /:/, $fields[1], 2;
                next if !defined $local_port || uc($local_port) ne $hex_port;
                next if $fields[3] ne '0A';    # TCP_LISTEN
                $inode{ $fields[9] + 0 } = 1 if $fields[9];
            }
            close $fh;
        }
        return [] if !%inode;
        my %pids;
        for my $proc ( glob('/proc/[0-9]*') ) {
            my ($pid) = $proc =~ m{/proc/(\d+)\z} or next;
            opendir my $dh, "$proc/fd" or next;
            my @fds = readdir $dh;
            closedir $dh;
            for my $fd (@fds) {
                my $target = readlink "$proc/fd/$fd";
                next if !defined $target || $target !~ /\Asocket:\[(\d+)\]\z/;
                $pids{ $pid + 0 } = 1 if $inode{ $1 + 0 };
            }
        }
        return [ sort { $a <=> $b } keys %pids ];
    }

    if ( $^O eq 'MSWin32' ) {
        my $out = qx{netstat -ano -p tcp 2>NUL};
        return undef if !defined $out || $out eq '';
        my %pids;
        for my $line ( split /\n/, $out ) {
            next if $line !~ /^\s*TCP\s+\S+:$port\s+\S+\s+LISTENING\s+(\d+)\s*$/i;
            $pids{ $1 + 0 } = 1;
        }
        return [ sort { $a <=> $b } keys %pids ];
    }

    # macOS and the other POSIX legs: lsof, when it stands.
    my ($lsof) = grep { -x $_ } ( '/usr/sbin/lsof', '/usr/bin/lsof', '/opt/homebrew/bin/lsof' );
    return undef if !$lsof;
    my $out = qx{$lsof -nP -iTCP:$port -sTCP:LISTEN -Fp 2>/dev/null};
    my %pids;
    for my $line ( split /\n/, $out // '' ) {
        $pids{ $1 + 0 } = 1 if $line =~ /^p(\d+)$/;
    }
    return [ sort { $a <=> $b } keys %pids ];
}

# parent_pid($pid)
# Output: the parent pid, or undef where this platform shape is not
# proven here (Windows).
sub parent_pid {
    my ($pid) = @_;
    return undef if !defined $pid || $pid !~ /\A\d+\z/;
    if ( $^O eq 'linux' ) {
        open my $fh, '<', "/proc/$pid/stat" or return undef;
        my $stat = do { local $/; <$fh> };
        close $fh;
        return undef if !defined $stat || $stat !~ /\)\s+\S+\s+(\d+)/;
        return $1 + 0;
    }
    return undef if $^O eq 'MSWin32';
    local $?;
    my $out = qx{ps -p $pid -o ppid= 2>/dev/null};
    return ( defined $out && $out =~ /(\d+)/ ) ? $1 + 0 : undef;
}

# descends_from($pid, $ancestor)
# Walks parentage a bounded number of steps: a producer may stand
# under a shell or wrapper the companion spawned, so the contract
# is descent from the companion, not a fixed one-step shape.
sub descends_from {
    my ( $pid, $ancestor ) = @_;
    return 0 if !defined $pid || !defined $ancestor;
    my $seen = {};
    my $at   = $pid;
    for ( 1 .. 8 ) {
        return 1 if $at == $ancestor && $at != $pid;
        last if $seen->{$at}++;
        my $parent = parent_pid($at);
        last if !defined $parent || $parent <= 1;
        return 1 if $parent == $ancestor;
        $at = $parent;
    }
    return 0;
}

sub connectable {
    my ($port) = @_;
    return 0 if !$port;
    my $sock = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1',
        PeerPort => $port,
        Proto    => 'tcp',
        Timeout  => 1,
    );
    return 0 if !$sock;
    close $sock;
    return 1;
}

# refuses_within($port, $seconds): 1 when the port refuses a
# connection at any poll inside the bound.
sub refuses_within {
    my ( $port, $seconds ) = @_;
    return 0 if !$port;
    my $deadline = Time::HiRes::time() + $seconds;
    while (1) {
        return 1 if !connectable($port);
        return 0 if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep(0.1);
    }
}

sub envelope_parts {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( undef, '__NOT_AN_ENVELOPE__' )
      if !$env || ref $env ne 'HASH' || !exists $env->{identity};
    return ( $env->{identity},
        defined $env->{payload} && !ref $env->{payload} ? $env->{payload} : '__NOT_A_TEXT_PAYLOAD__' );
}

# refusal_round_trip($port)
# The smallest whole serving proof the existing family uses
# (t/1043): handshake, a subscription for a collector that does not
# exist, and the named refusal envelope back. A merely bound socket
# or a foreign holder cannot green it.
sub refusal_round_trip {
    my ($port) = @_;
    return 0 if !$port;
    my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($port);
    return 0 if !$sock || ( $status // '' ) !~ m{^HTTP/1\.1 101};
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collector:no-such-collector' );
    my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 5 );
    close $sock;
    my ( $identity, $cause ) = envelope_parts($payload);
    return ( ( $opcode // 0 ) == 1
          && ( $identity // '' ) eq 'ws:collector:no-such-collector'
          && $cause =~ /no-such-collector/ ) ? 1 : 0;
}

# try_start($server)
# Output: (ok, error, warnings text). Warnings are collected, not
# silenced: the headline judges that no threads warning stands
# among them, and the caller diags whatever arrived.
sub try_start {
    my ($server) = @_;
    my @warnings;
    my $ok = eval {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $server->start;
        1;
    };
    return ( $ok ? 1 : 0, $ok ? '' : ( $@ // 'unknown start failure' ), join( '', @warnings ) );
}

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

# The fixture skill command, the t/1046 shape whole: a real dotted
# command in the product's own skill layout, printing its pid, its
# forwarded arguments, then numbered lines long enough that the
# producer still stands while identity is judged.
{
    my $cli_dir = File::Spec->catdir( $paths->skill_root('wsfixture'), 'cli' );
    make_path($cli_dir);
    my $script = File::Spec->catfile( $cli_dir, 'lines' );
    open my $fh, '>', $script or die "cannot write fixture command: $!";
    print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\n";
    print {$fh} "print 'pid ', \$\$, \"\\n\";\n";
    print {$fh} "print 'args: ', join( ' ', \@ARGV ), \"\\n\";\n";
    print {$fh} "for my \$i ( 1 .. 200 ) { print \"line \$i\\n\"; select( undef, undef, undef, 0.1 ); }\n";
    close $fh;
    chmod 0755, $script;
}

# A command subscription requires the helper-login session on every
# bind (t/1046), created through the product's own Auth and
# SessionStore. The session store is file ground the companion must
# read for itself; nothing is handed over in memory.
my $COOKIE;
{
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::SessionStore;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth  = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $store   = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session = $store->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

sub new_server_on {
    my ($port) = @_;
    Local::WebSocketProbe::set_web_config( $config,
        { host => '127.0.0.1', websocket_port => $port } );
    # setup_seconds is widened through the constructor seam: the
    # default bound itself is judged in t/1084 and the lifecycle
    # family, and a loaded proof box must not red the headline for
    # scheduling. The bound still stands; it is never unbounded.
    my $server = Developer::Dashboard::WebSocket->new(
        paths => $paths, idle_seconds => 30, setup_seconds => 30 );
    push @SERVERS, $server;
    return $server;
}

# --- The foreign holder fixture -------------------------------------
# A real separate process holding a port, in two modes: plain (it
# answers every connection with its marker) and wsish (it speaks a
# convincing RFC 6455 handshake, correct Sec-WebSocket-Accept and
# all, so a readiness probe that merely handshakes whoever answers
# would claim it). It binds without SO_REUSEADDR, writes a ready
# file once listening, and self-terminates inside two minutes
# whatever the test does.
my $holder_script = File::Spec->catfile( $home, 'issue595-holder.pl' );
{
    open my $fh, '>', $holder_script or die "cannot write holder fixture: $!";
    print {$fh} <<'HOLDER';
use strict;
use warnings;
use Digest::SHA qw(sha1);
use IO::Select;
use IO::Socket::INET;
use MIME::Base64 qw(encode_base64);
my ( $port, $mode, $ready, $marker ) = @ARGV;
$| = 1;
my $listener = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1',
    LocalPort => $port,
    Listen    => 8,
    Proto     => 'tcp',
) or die "holder cannot bind 127.0.0.1:$port: $!\n";
open my $rf, '>', $ready or die "holder cannot write ready file: $!\n";
print {$rf} "$$\n";
close $rf;
my $deadline = time() + 120;
my $sel = IO::Select->new($listener);
while ( time() < $deadline ) {
    next if !$sel->can_read(1);
    my $client = $listener->accept or next;
    if ( $mode eq 'wsish' ) {
        my $raw = '';
        my $csel = IO::Select->new($client);
        my $end = time() + 3;
        while ( time() < $end && index( $raw, "\r\n\r\n" ) < 0 ) {
            last if !$csel->can_read(0.2);
            my $chunk = '';
            my $n = sysread( $client, $chunk, 4096 );
            last if !defined $n || $n == 0;
            $raw .= $chunk;
        }
        my ($key) = $raw =~ /Sec-WebSocket-Key:\s*(\S+)/i;
        my $accept = encode_base64(
            sha1( ( $key // '' ) . '258EAFA5-E914-47DA-95CA-C5AB0DC85B11' ), '' );
        syswrite( $client,
                "HTTP/1.1 101 Switching Protocols\r\n"
              . "Upgrade: websocket\r\nConnection: Upgrade\r\n"
              . "Sec-WebSocket-Accept: $accept\r\n\r\n" );
        select( undef, undef, undef, 0.2 );
    }
    else {
        syswrite( $client, "$marker\n" );
    }
    close $client;
}
HOLDER
    close $fh;
}

my $holder_seq = 0;
sub start_holder {
    my ( $port, $mode, $marker ) = @_;
    my $ready = File::Spec->catfile( $home, 'issue595-holder-' . ++$holder_seq . '.ready' );
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, $holder_script, $port, $mode, $ready, $marker ], {} );
    push @FIXTURE_PIDS, $pid;
    my $deadline = Time::HiRes::time() + 10;
    while ( Time::HiRes::time() < $deadline ) {
        return $pid if -e $ready;
        last if Developer::Dashboard::GoRoutine::process_exited($pid);
        Time::HiRes::sleep(0.05);
    }
    diag "holder fixture on $port ($mode) never reported ready";
    return $pid;
}

sub holder_marker {
    my ($port) = @_;
    my $sock = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1',
        PeerPort => $port,
        Proto    => 'tcp',
        Timeout  => 2,
    );
    return '' if !$sock;
    my $sel = IO::Select->new($sock);
    my $raw = '';
    my $deadline = Time::HiRes::time() + 3;
    while ( Time::HiRes::time() < $deadline && $sel->can_read(0.2) ) {
        my $chunk = '';
        my $n = sysread( $sock, $chunk, 4096 );
        last if !defined $n || $n == 0;
        $raw .= $chunk;
    }
    close $sock;
    return $raw;
}

sub fixture_alive {
    my ($pid) = @_;
    return ( $pid && !Developer::Dashboard::GoRoutine::process_exited($pid) ) ? 1 : 0;
}

# === A. The headline =================================================
# Start on a scratch home, connect, subscribe, the command round
# trip whole, disconnect - and the process answering is a companion,
# not this process, whatever threads this perl was built with.
{
    my $port   = Local::WebSocketProbe::free_port();
    my $server = new_server_on($port);
    my ( $started, $error, $warnings ) = try_start($server);
    ok( $started, 'A: start succeeds on a scratch home with no thread guard anywhere' )
      or diag "start failed: $error";
    diag "start warnings: $warnings" if $warnings ne '';
    unlike( $warnings,
        qr/ithreads|interpreter threads|without[^.]*threads|threads[^.]*(?:unavailable|missing)|realtime[^.]*(?:off|unavailable|disabled|lost)/i,
        'A: no threads warning and no realtime-off warning stands in the start' );
    is( $server->port, $port, 'A: port() reports the configured port after readiness' );

    my ( $sock, $status ) =
      $started
      ? Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE )
      : ( undef, undef );
    ok( $sock && ( $status // '' ) =~ m{^HTTP/1\.1 101},
        'A: a real client handshakes 101 with the serving process' );

    my $sub = 'ws:cmd:demo:wsfixture.lines?alpha beta';
    my @payloads;
    if ($sock) {
        Local::WebSocketProbe::ws_send_text( $sock, $sub );
        my $deadline = Time::HiRes::time() + 10;
        while ( Time::HiRes::time() < $deadline ) {
            my @lines = grep { /^line \d+$/ } @payloads;
            last if ( grep { $_ eq 'args: alpha beta' } @payloads ) && @lines >= 2;
            my ( $opcode, $frame ) = Local::WebSocketProbe::ws_recv_frame(
                $sock, $deadline - Time::HiRes::time() );
            last if !defined $opcode || $opcode == 8;
            next if $opcode != 1;
            my ( $identity, $payload ) = envelope_parts($frame);
            push @payloads,
              ( ( $identity // '' ) eq $sub ? $payload : '__WRONG_IDENTITY__' );
        }
    }
    ok( ( grep { $_ eq 'args: alpha beta' } @payloads ),
        'A: the subscription runs the command and the forwarded arguments arrive whole' )
      or diag 'received: ' . join( ' | ', @payloads );
    my @numbered = map { /^line (\d+)$/ ? $1 + 0 : () } @payloads;
    my $in_order = @numbered >= 2;
    $in_order = 0 if grep { $numbered[ $_ ] <= $numbered[ $_ - 1 ] } 1 .. $#numbered;
    ok( $in_order, 'A: streamed output arrives as whole lines in order, not a snapshot only' )
      or diag 'lines: ' . join( ',', @numbered );
    is( $started ? $server->producer_count($sub) : -1, 1,
        'A: producer_count still answers from the newest snapshot across the boundary' );

    my $owners = $started ? listener_owners($port) : undef;
    my $owner  = $owners && @{$owners} == 1 ? $owners->[0] : undef;
    if ( !$started ) {
        # A failed start reds the identity cells; only a platform
        # with no census may skip them. A skip is never a pass.
        ok( 0, 'A: companion identity cannot stand, the server never started' ) for 1 .. 5;
    }
    elsif ( !defined $owners ) {
        skip_cell("A: no listener census this file can read on $^O") for 1 .. 5;
    }
    else {
        is( scalar @{$owners}, 1,
            'A: exactly one process owns the listening socket, no inherited second holder' )
          or diag 'owners: ' . join( ',', @{$owners} );
        ok( defined $owner && $owner != $$,
            'A: the listener owner is the companion, a different pid from the web process' )
          or diag "owner=" . ( $owner // 'none' ) . " web=$$";
        ok( defined $owner && $owner != getppid(),
            'A: the companion is not the harness parent either' );
        if ( !defined $owner ) {
            ok( 0, 'A: no single companion stands to judge the executable of' );
        }
        elsif ( $^O ne 'linux' ) {
            skip_cell("A: the executable behind a pid is judged only where /proc shows it ($^O)");
        }
        else {
            my $mine  = readlink "/proc/$$/exe";
            my $theirs = readlink "/proc/$owner/exe";
            s/ \(deleted\)\z// for grep { defined } ( $mine, $theirs );
            ok( defined $mine && defined $theirs && $mine eq $theirs,
                'A: the companion runs the same perl executable as the web process' )
              or diag "web=" . ( $mine // '?' ) . " companion=" . ( $theirs // '?' );
        }
        my ($producer_pid) = map { /^pid (\d+)$/ ? $1 + 0 : () } @payloads;
        if ( !defined $owner || !defined $producer_pid ) {
            ok( 0, 'A: producer descent cannot stand without one companion and a producer pid' );
        }
        elsif ( $^O eq 'MSWin32' ) {
            skip_cell("A: producer parentage shape not proven in this file on $^O");
        }
        else {
            ok( descends_from( $producer_pid, $owner ),
                'A: the command producer descends from the companion, its children are its own' )
              or diag "producer=$producer_pid companion=$owner web=$$";
        }
    }

    close $sock if $sock;
    ok( $started && refusal_round_trip($port),
        'A: after a disconnect a fresh client is served whole, the loop stands' );

    my $stop_at = Time::HiRes::time();
    my $stopped = $started && eval { $server->stop; 1 };
    my $stop_error = $stopped ? '' : ( $@ // '' );
    my $elapsed = Time::HiRes::time() - $stop_at;
    ok( $stopped, 'A: stop succeeds' ) or diag "stop failed: $stop_error";
    ok( $stopped && $elapsed <= 10,
        'A: stop is confirmed inside the 10 second bound' )
      or diag sprintf 'stop took %.2f seconds', $elapsed;
    ok( $started && refuses_within( $port, 2 ),
        'A: the port refuses connections once stop has returned' );
    if ( !$started ) {
        ok( 0, 'A: companion exit cannot stand, the server never started' );
    }
    elsif ( !defined $owner ) {
        skip_cell('A: companion exit needs a census-identified companion');
    }
    else {
        my $gone = 0;
        my $deadline = Time::HiRes::time() + 2;
        while (1) {
            $gone = 1 if !kill( 0, $owner );
            last if $gone || Time::HiRes::time() >= $deadline;
            Time::HiRes::sleep(0.1);
        }
        ok( $gone, 'A: the companion process is gone and reaped after stop, no zombie stands' )
          or diag "companion pid $owner still answers kill 0 (web=$$)";
    }
}

# === D1. A foreign holder ============================================
{
    my $port = Local::WebSocketProbe::free_port();
    $port -= 16 if $port + 8 > 65535;
    my %standing_before = map { $_ => connectable($_) } ( $port + 1 ) .. ( $port + 8 );
    my $marker = "issue595-foreign-holder-$$";
    my $holder = start_holder( $port, 'plain', $marker );
    like( holder_marker($port), qr/\Q$marker\E/,
        'D: premise, a foreign process holds the port and answers with its own marker' );

    my $server = new_server_on($port);
    my ( $started, $error ) = try_start($server);
    ok( !$started, 'D: start against a foreign holder fails, never a silent second server' );
    like( $error, qr/127\.0\.0\.1:$port\b/,
        'D: the failure names the host and port it could not take' );
    like( $error, qr/bind|listener|in use|held|occupied/i,
        'D: the failure names the bind as the cause, loud not vague' );
    is( $server->port, undef, 'D: a failed start claims no port' );
    ok( fixture_alive($holder), 'D: the holder was never killed' );
    like( holder_marker($port), qr/\Q$marker\E/,
        'D: the holder is still answering as itself after the refusal' );
    my $owners = listener_owners($port);
    if ( !defined $owners ) {
        skip_cell("D: no listener census this file can read on $^O");
    }
    else {
        is_deeply( $owners, [$holder],
            'D: the holder alone owns the port afterwards, no reuse hijack stands beside it' );
    }
    my @walked = grep { !$standing_before{$_} && connectable($_) } ( $port + 1 ) .. ( $port + 8 );
    is( scalar @walked, 0,
        'D: no port-walk, no new listener stands on the eight ports above the held one' )
      or diag 'new listeners: ' . join( ',', @walked );
    eval { $server->stop };
}

# === D2. The wrong server ============================================
# The holder speaks a correct handshake. Readiness claimed from
# whoever answers would green a start here; readiness from the owned
# companion alone cannot.
{
    my $port   = Local::WebSocketProbe::free_port();
    my $holder = start_holder( $port, 'wsish', 'unused' );
    my $key    = encode_base64( '0123456789abcdef', '' );
    my ( $probe, $status, $headers ) =
      Local::WebSocketProbe::ws_handshake( $port, key => $key );
    my $expected = encode_base64( sha1( $key . '258EAFA5-E914-47DA-95CA-C5AB0DC85B11' ), '' );
    ok( $probe && ( $status // '' ) =~ m{^HTTP/1\.1 101}
          && ( $headers->{'sec-websocket-accept'} // '' ) eq $expected,
        'D: premise, the wrong server answers a convincing 101 with the correct accept' );
    close $probe if $probe;

    my $server = new_server_on($port);
    my ( $started, $error ) = try_start($server);
    ok( !$started,
        'D: start fails against the wrong server, readiness is never claimed from its reply' );
    like( $error, qr/127\.0\.0\.1:$port\b/,
        'D: the wrong-server failure names the host and port' );
    is( $server->port, undef, 'D: the wrong-server start claims no port' );
    ok( fixture_alive($holder), 'D: the wrong server was never killed' );
    my ( $again, $again_status ) = Local::WebSocketProbe::ws_handshake($port);
    ok( $again && ( $again_status // '' ) =~ m{^HTTP/1\.1 101},
        'D: the wrong server still answers as itself afterwards, untouched' );
    close $again if $again;
    eval { $server->stop };
}

# === D3. Port 0 ======================================================
# Config reads 0 as a real setting today (web_settings accepts any
# digits to 65535; only the save_global_web_settings road refuses
# it, and the probe writes the global config the way t/1043 does).
# The real port is known only from the companion's readiness, and
# port() is where a caller reads it after start returns.
{
    my $server = new_server_on(0);
    my ( $started, $error ) = try_start($server);
    ok( $started, 'D: start with websocket_port 0 succeeds' ) or diag "start failed: $error";
    my $real = $server->port;
    ok( defined $real && $real =~ /\A\d+\z/ && $real > 0 && $real <= 65535,
        'D: port() carries the real nonzero ephemeral port from readiness' )
      or diag 'port=' . ( $real // 'undef' );
    my ( $sock, $status ) =
      $started && $real ? Local::WebSocketProbe::ws_handshake($real) : ( undef, undef );
    ok( $sock && ( $status // '' ) =~ m{^HTTP/1\.1 101},
        'D: a client connects to the reported ephemeral port' );
    close $sock if $sock;
    ok( $started && refusal_round_trip($real),
        'D: the ephemeral port is served whole by the owned companion, not merely bound' );
    my $owners = $started && $real ? listener_owners($real) : undef;
    if ( !$started ) {
        ok( 0, 'D: ephemeral companion identity cannot stand, the server never started' )
          for 1 .. 2;
    }
    elsif ( !defined $owners ) {
        skip_cell("D: no listener census this file can read on $^O") for 1 .. 2;
    }
    else {
        is( scalar @{$owners}, 1, 'D: exactly one process owns the ephemeral listener' )
          or diag 'owners: ' . join( ',', @{$owners} );
        ok( @{$owners} == 1 && $owners->[0] != $$,
            'D: the companion owns the ephemeral port it bound, not the web process' )
          or diag 'owners=' . join( ',', @{$owners} ) . " web=$$";
    }
    my $stopped = $started && eval { $server->stop; 1 };
    ok( $stopped, 'D: the ephemeral server stops' ) or diag "stop failed: $@";
    ok( $started && refuses_within( $real, 2 ),
        'D: the ephemeral port refuses connections after stop' );
}

# === D4. A second start on the same home and port ====================
{
    my $port  = Local::WebSocketProbe::free_port();
    my $first = new_server_on($port);
    my ( $started, $error ) = try_start($first);
    ok( $started, 'D: the first server starts on the home' ) or diag "start failed: $error";
    my $owners_before = $started ? listener_owners($port) : undef;

    my $second = new_server_on($port);
    my ( $second_started, $second_error ) = try_start($second);
    ok( $started && !$second_started,
        'D: a second start on the same home and port fails loud, no adoption, no second server' );
    like( $second_error, qr/127\.0\.0\.1:$port\b/,
        'D: the second-start failure names the host and port' );
    is( $second->port, undef, 'D: the refused second server claims no port' );
    ok( $started && refusal_round_trip($port),
        'D: the first server is untouched and still serving whole' );
    my $owners_after = $started ? listener_owners($port) : undef;
    if ( !defined $owners_before || !defined $owners_after ) {
        skip_cell("D: no listener census this file can read on $^O");
    }
    else {
        is_deeply( $owners_after, $owners_before,
            'D: the same one process owns the listener before and after the refused start' );
    }
    eval { $second->stop };
    my $stopped = $started && eval { $first->stop; 1 };
    ok( $stopped, 'D: the first server still stops cleanly after refusing the second' )
      or diag "stop failed: $@";
    ok( $started && refuses_within( $port, 2 ),
        'D: the port refuses connections once the first server stops' );
}

__END__

=head1 NAME

t/1231-issue595-companion-headline.t - issue 595 families A and D: the threadless headline and the port core

=head1 PURPOSE

These pins hold the headline of the WebSocket companion: with no thread
guard anywhere in the file, a scratch home starts, a real client
handshakes, a command subscription delivers its forwarded arguments and
its streamed lines whole and in order, producer_count answers from the
newest snapshot, a disconnect leaves the loop standing, and stop is
confirmed inside ten seconds with the port refusing afterwards. The
process answering is identified from the operating system's listener
census as exactly one process, different from the web process and the
harness parent, running the same perl where /proc shows it, with the
command producer descending from it, and gone and reaped after stop.
Beside it, the port core: a foreign holder draws a loud failure naming
host:port and the bind, stays alive and answering, alone on its port,
with no port-walk; a wrong server speaking a correct RFC 6455 handshake
never supplies readiness; port 0 reports its real ephemeral port through
the existing port() and is served whole by the companion that bound it;
and a second start on the same home and port is refused loud with the
first server untouched.

=head1 WHY IT EXISTS

Plain go() needs ithreads, so a threadless perl silently loses realtime
and the Mac leg judges no WebSocket server cell today. The companion
process is the fix, and only a file with no thread guard can prove it:
a skip is never a pass. The identity cells exist because realtime
greening in-process would look identical on a threaded leg; the listener
census is what tells a companion from a thread. The port cells exist
because the companion binding for itself moves bind failure, held-port
loudness and readiness across a process boundary, where a holder killed,
a port walked, a reuse hijack on Windows or a readiness claim taken from
the wrong server would each be a silent safety loss.

=head1 WHEN TO USE

Run it when the WebSocket start, stop, bind or readiness road changes,
and as the deciding headline on the threadless Mac leg. It is part of
the issue 595 TDD branch: on master the threadless start reds outright,
and on a threaded perl the companion-identity cells red while realtime
and most held-port cells green.

=head1 HOW TO USE

  prove -lv t/1231-issue595-companion-headline.t

The fixture home and client come from Local::WebSocketProbe; ports are
probed free or ephemeral, never the default, so the pin cannot collide
with a live dashboard. Every wait is bounded.

=head1 WHAT USES IT

The issue 595 workflow: Maya pins, a cross-pair tester attacks the pins,
Felix implements the companion without changing tests, Maya hostile-reads,
and the proofs run it on every leg with the threadless Mac deciding.

=head1 EXAMPLES

The wrong-server holder replies 101 with the correct Sec-WebSocket-Accept
for the key it was sent, so a readiness road that handshakes whoever
answers would claim a foreign process as its own companion; the pin
requires the start to fail instead.

=head1 EXPECTED STATE

On master, threaded: the companion-identity cells fail (the web process
owns the listener and still stands after stop) and the rest pass.
On master, threadless: the start itself fails and the headline reds with
it. After the companion lands: all 48 pass, with only the named platform
skips where a census or parentage shape is not proven.

=cut
