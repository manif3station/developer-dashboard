use strict;
use warnings;

use Cwd qw(getcwd);
use Encode qw(encode);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Select;
use IO::Socket::INET;
use JSON::PP ();
use Test::More tests => 47;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

# Issue 595, the two rulings Iris's pin attack found unpinned at
# e782b8623: ruling 1's frozen config snapshot, and round 2 ruling
# 5's shipping coupling.
#
# FROZEN SNAPSHOT (Ryan, 19 Dec 2026, ruling 1): config is read
# once, by the parent, and passed as a frozen snapshot in the first
# frame (host, port, SSL settings as then known, timing knobs, home
# path, scalars by name); the child never re-reads web settings for
# that generation, because two reads can disagree mid-edit. Paths
# are rebuilt in the child from the home root, pinned equal for
# scratch, relative and Unicode homes. No API is invented here and
# no frame bytes are read: every cell is observable through the
# existing surface (new, start, stop, port), real sockets, the
# config file on disk and the operating system's listener census.
#
# The decisive cell family uses the kept ws-setup-block seam
# (ruling 6 keeps the file seams). Today the parent reads web
# settings first in start(), then the serving setup blocks on the
# seam and RE-READS web settings after it for ssl_subject_alt_names
# (WebSocket.pm _serve_setup), so a config edit landed after the
# parent's read and during the block is exactly the mid-edit
# disagreement the ruling bans, staged for real: an editor process
# rewrites host, websocket_port and the SAN list half a second
# after start() is entered, while setup stands blocked for five
# seconds. The edited port is HELD by this test, so a child that
# re-reads and binds the edited values fails the start loud rather
# than quietly serving elsewhere; the SAN list is judged through
# the handshake Host gate, where the snapshot alias must draw 101
# and the edited alias 403. Honest limit, named: a hypothetical
# child that re-read config before the block seam and inside the
# editor's half second could evade the port half of this staging;
# the kept seam stands at the head of serving setup today, the SAN
# read after it is the known re-read, and the mid-serve family
# below judges the rest of the generation. SSL itself is the 547
# seam: the SAN list is the SSL setting the plain listener judges
# today, and where TLS terminates may recompose these cells.
#
# Mid-serve: the config file is edited under a serving generation
# (new free port, new SAN); it must not move, must keep answering
# on the snapshot port with the snapshot alias trusted and the
# edited alias refused, and must stop cleanly. Only a new
# generation after stop/start picks the new config up, whole.
# Timing scalars are constructor values, not config: the
# handshake_seconds knob is judged by a silent connection being
# closed inside a bound, proving the scalar crossed the boundary.
#
# Path equality is judged by data, not by spelling: each home
# carries a helper-login session and a skill command printing a
# marker unique to that home, so a companion that rebuilt its
# sessions or skill paths anywhere else cannot produce the marker.
# Scratch (plain absolute), Unicode (UTF-8 byte path, as the
# environment hands a real home over; a snapshot frame that
# re-encodes those bytes lands in a mojibake sibling, judged by
# the parent directory holding exactly one entry) and relative
# (the home named relative to the web process's working directory;
# absolutising in the snapshot or keeping the directory both pass,
# rebuilding under some other root reds).
#
# THERE IS NO THREAD GUARD IN THIS FILE, BY DESIGN, as in t/1231:
# the threadless leg is deciding and a skip is never a pass. The
# companion-apart premise cells red on master (the web process owns
# the listener); the dependent behaviour cells still judge rather
# than skip, because frozen-versus-edited is observable in-process
# too and a skip would hide the known SAN re-read red.
#
# SHIPPING (round 2 ruling 5): companion code ships; test drivers
# and seams are excluded in MANIFEST.SKIP, dist.ini and t/15 exactly
# once each. The census walks t/ for non-test files named or
# written for issue 595 or the companion (JavaScript drivers,
# fixture companions, seam scripts); the 595 Perl tests themselves
# are not drivers, and whether they ship like t/1043 or are excluded
# is not decided here, only that the three lists never split over
# one. No companion test driver exists on this branch today, so the
# live census would be vacuous alone: the checker and the classifier
# carry self-test cells proving an unexcluded, half-excluded or
# twice-excluded driver reds, before the live cells run the same
# checker over the real tree. Named limit: a test driver named and
# written without 595 or companion anywhere in it evades the census;
# Hugo's scan and the hostile read judge new test files by name.
# The runtime seams in lib (ws-setup-block and kin) are product
# brakes and ship with the companion code.
#
# Every wait is bounded and reds a cell rather than hanging a leg,
# and the plan is exact on every path.

my $JSON = JSON::PP->new->allow_nonref;
my $ROOT = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

require Developer::Dashboard::WebSocket;
require Developer::Dashboard::GoRoutine;
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Config;

my @SERVERS;
my @FIXTURE_PIDS;
my $ORIG_CWD = getcwd();

END {
    chdir $ORIG_CWD;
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

# listener_owners($port): the t/1231 census, read independently of
# the product. Array reference, or undef where this platform offers
# no census this file can read honestly.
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
                next if $fields[3] ne '0A';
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
    my ($lsof) = grep { -x $_ } ( '/usr/sbin/lsof', '/usr/bin/lsof', '/opt/homebrew/bin/lsof' );
    return undef if !$lsof;
    my $out = qx{$lsof -nP -iTCP:$port -sTCP:LISTEN -Fp 2>/dev/null};
    my %pids;
    for my $line ( split /\n/, $out // '' ) {
        $pids{ $1 + 0 } = 1 if $line =~ /^p(\d+)$/;
    }
    return [ sort { $a <=> $b } keys %pids ];
}

# judge_apart($port, $started, $label): one cell, the companion
# premise. A failed start reds it; only a platform with no census
# may skip it.
sub judge_apart {
    my ( $port, $started, $label ) = @_;
    if ( !$started ) {
        ok( 0, "$label: companion premise cannot stand, the server never started" );
        return;
    }
    my $owners = listener_owners($port);
    if ( !defined $owners ) {
        skip_cell("$label: no listener census this file can read on $^O");
        return;
    }
    ok( @{$owners} == 1 && $owners->[0] != $$,
        "$label: exactly one listener owner and it is the companion, not the web process" )
      or diag 'owners: ' . join( ',', @{$owners} ) . " web=$$";
    return;
}

sub connectable {
    my ($port) = @_;
    return 0 if !$port;
    my $sock = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port,
        Proto => 'tcp', Timeout => 1,
    );
    return 0 if !$sock;
    close $sock;
    return 1;
}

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

# refusal_round_trip($port): the t/1231 whole serving proof.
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

# host_status($port, $host): the handshake status line for a Host
# header naming $host, the observable edge of the SAN list.
sub host_status {
    my ( $port, $host ) = @_;
    return '' if !$port;
    my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake(
        $port, host_header => "$host:$port" );
    close $sock if $sock;
    return $status // '';
}

# command_marker($port, $cookie, $marker): 1 when a session-carrying
# subscription runs this home's fixture command and its unique
# marker arrives under the right identity.
sub command_marker {
    my ( $port, $cookie, $marker ) = @_;
    return 0 if !$port;
    my ( $sock, $status ) =
      Local::WebSocketProbe::ws_handshake( $port, cookie => $cookie );
    return 0 if !$sock || ( $status // '' ) !~ m{^HTTP/1\.1 101};
    my $sub = 'ws:cmd:demo:wsfixture.lines?alpha';
    Local::WebSocketProbe::ws_send_text( $sock, $sub );
    my $seen = 0;
    my @got;
    my $deadline = Time::HiRes::time() + 10;
    while ( Time::HiRes::time() < $deadline && !$seen ) {
        my ( $opcode, $frame ) = Local::WebSocketProbe::ws_recv_frame(
            $sock, $deadline - Time::HiRes::time() );
        last if !defined $opcode || $opcode == 8;
        next if $opcode != 1;
        my ( $identity, $payload ) = envelope_parts($frame);
        push @got, ( $identity // '?' ) . ' => ' . substr( $payload, 0, 120 ) if @got < 6;
        $seen = 1 if ( $identity // '' ) eq $sub && $payload eq $marker;
    }
    close $sock;
    diag "command marker $marker not seen; got: " . join( ' | ', @got ) if !$seen;
    return $seen;
}

# init_home($home): the product's own init with HOME set to $home,
# exactly as spelled (relative stays relative, bytes stay bytes),
# output kept out of the TAP stream.
sub init_home {
    my ($home) = @_;
    make_path($home) if !-d $home;
    local $ENV{HOME} = $home;
    my $log = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'init.log' );
    open my $saved_out, '>&', \*STDOUT or die "dup stdout: $!";
    open my $saved_err, '>&', \*STDERR or die "dup stderr: $!";
    open STDOUT, '>', $log or die "redirect stdout: $!";
    open STDERR, '>&', \*STDOUT or die "redirect stderr: $!";
    my $rc = system( $^X, '-I' . File::Spec->catdir( $ROOT, 'lib' ),
        File::Spec->catfile( $ROOT, 'bin', 'd2' ), 'init' );
    open STDOUT, '>&', $saved_out;
    open STDERR, '>&', $saved_err;
    diag "fixture init for a 595 home returned $rc (log $log)" if $rc != 0;
    return $rc == 0;
}

# fixture_home($home, $marker): init, then this home's unique skill
# command and helper-login session. Output: (paths, config, cookie).
sub fixture_home {
    my ( $home, $marker ) = @_;
    init_home($home);
    my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
    my $config = Developer::Dashboard::Config->for_paths($paths);
    my $cli_dir = File::Spec->catdir( $paths->skill_root('wsfixture'), 'cli' );
    make_path($cli_dir);
    my $script = File::Spec->catfile( $cli_dir, 'lines' );
    open my $fh, '>', $script or die "cannot write fixture command: $!";
    print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\n";
    print {$fh} "print '$marker' . chr(10);\n";
    print {$fh} "for my \$i ( 1 .. 50 ) { print \"line \$i\\n\"; select( undef, undef, undef, 0.1 ); }\n";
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
    return ( $paths, $config, 'dashboard_session=' . $session->{session_id} );
}

sub set_web {
    my ( $config, $port, $san, $host ) = @_;
    Local::WebSocketProbe::set_web_config( $config, {
        host => $host // '127.0.0.1',
        websocket_port => $port,
        ssl_subject_alt_names => [$san],
    } );
    return;
}

sub new_server {
    my ( $paths, %knobs ) = @_;
    my $server = Developer::Dashboard::WebSocket->new(
        paths => $paths, idle_seconds => 30, setup_seconds => 30, %knobs );
    push @SERVERS, $server;
    return $server;
}

sub try_start {
    my ($server) = @_;
    my $ok = eval { $server->start; 1 };
    return ( $ok ? 1 : 0, $ok ? '' : ( $@ // 'unknown start failure' ) );
}

sub try_stop {
    my ($server) = @_;
    my $at = Time::HiRes::time();
    my $ok = eval { $server->stop; 1 };
    return ( $ok ? 1 : 0, Time::HiRes::time() - $at, $ok ? '' : ( $@ // '' ) );
}

sub dir_entries {
    my ($dir) = @_;
    opendir my $dh, $dir or return ('__UNREADABLE__');
    my @entries = sort grep { $_ ne '.' && $_ ne '..' } readdir $dh;
    closedir $dh;
    return @entries;
}

my $FROZEN_SAN = 'frozen595.test';
my $EDITED_SAN = 'edited595.test';

# === The mid-edit disagreement, staged during start =================
my $scratch_base = tempdir( CLEANUP => 1 );
my $scratch_home = File::Spec->catdir( $scratch_base, 'home' );
my ( $paths, $config, $cookie ) = fixture_home( $scratch_home, 'marker-scratch-595' );
{
    local $ENV{HOME} = $scratch_home;
    my $p1 = Local::WebSocketProbe::free_port();
    my $holder = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 8, Proto => 'tcp',
    ) or die "cannot hold the edited port: $!";
    my $p2 = $holder->sockport;
    set_web( $config, $p1, $FROZEN_SAN );

    my $block = File::Spec->catfile( $paths->sessions_root, 'ws-setup-block' );
    make_path( $paths->sessions_root );
    open my $bf, '>', $block or die "cannot write block seam: $!";
    print {$bf} "5\n";
    close $bf;

    # The editor: a real second process that waits for the go file
    # (written the statement before start(), whose first act is the
    # parent's config read), gives that read half a second, then
    # rewrites host, port and SAN on disk while setup stands blocked.
    my $go     = File::Spec->catfile( $scratch_base, 'editor-go' );
    my $done   = File::Spec->catfile( $scratch_base, 'editor-done' );
    my $editor = File::Spec->catfile( $scratch_base, 'editor595.pl' );
    open my $ef, '>', $editor or die "cannot write editor: $!";
    print {$ef} <<'EDITOR';
use strict;
use warnings;
use Time::HiRes ();
my ( $home, $go, $done, $port, $san ) = @ARGV;
my $deadline = Time::HiRes::time() + 15;
while ( !-e $go ) {
    die "editor never released\n" if Time::HiRes::time() >= $deadline;
    Time::HiRes::sleep(0.02);
}
Time::HiRes::sleep(0.5);
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Config;
my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
my $config = Developer::Dashboard::Config->for_paths($paths);
my $global = $config->load_global;
$global->{web} = { %{ $global->{web} || {} },
    host => '0.0.0.0', websocket_port => $port + 0,
    ssl_subject_alt_names => [$san] };
$config->save_global($global);
open my $df, '>', $done or die "editor done file: $!";
print {$df} "edited\n";
close $df;
EDITOR
    close $ef;
    my $editor_pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-I' . File::Spec->catdir( $ROOT, 'lib' ), $editor,
          $scratch_home, $go, $done, $p2, $EDITED_SAN ], {} );
    push @FIXTURE_PIDS, $editor_pid;

    my $server = new_server($paths);
    open my $gf, '>', $go or die "cannot write go file: $!";
    close $gf;
    my ( $started, $error ) = try_start($server);
    unlink $block;

    my $on_disk = $config->web_settings;
    ok( -e $done
          && $on_disk->{websocket_port} == $p2
          && join( ',', @{ $on_disk->{ssl_subject_alt_names} } ) eq $EDITED_SAN
          && $on_disk->{host} eq '0.0.0.0',
        'B premise: the edit really landed on disk during the blocked start (held port, edited SAN, edited host)' )
      or diag "done=" . ( -e $done ? 1 : 0 ) . " disk port=$on_disk->{websocket_port} host=$on_disk->{host} sans=@{$on_disk->{ssl_subject_alt_names}}";
    ok( $started,
        'B: start succeeds from the snapshot although the edited port on disk is held' )
      or diag "start failed: $error";
    is( $started ? $server->port : -1, $p1,
        'B: port() is the snapshot port, never the edited one' );
    judge_apart( $p1, $started, 'B' );
    like( $started ? host_status( $p1, $FROZEN_SAN ) : '', qr{^HTTP/1\.1 101},
        'B: the snapshot SAN alias is trusted, the child never re-read web settings after the block' );
    like( $started ? host_status( $p1, $EDITED_SAN ) : '', qr{^HTTP/1\.1 403},
        'B: the edited SAN alias is refused for this generation' );
    ok( $started && refusal_round_trip($p1),
        'B: the snapshot generation serves whole on the snapshot port' );
    ok( connectable($p2),
        'B: the holder of the edited port stands untouched and still listening' );
    my ( $stopped, $elapsed, $stop_error ) = $started ? try_stop($server) : ( 0, 0, 'never started' );
    ok( $stopped && $elapsed <= 10, 'B: stop is clean inside the 10 second bound' )
      or diag "stop: $stop_error";
    ok( $started && refuses_within( $p1, 2 ),
        'B: the snapshot port refuses once stop has returned' );
    close $holder;
}

# === Mid-serve edit, then a new generation ==========================
{
    local $ENV{HOME} = $scratch_home;
    my $p3 = Local::WebSocketProbe::free_port();
    my $p4 = Local::WebSocketProbe::free_port();
    set_web( $config, $p3, $FROZEN_SAN );
    my $server = new_server( $paths, handshake_seconds => 1 );
    my ( $started, $error ) = try_start($server);
    ok( $started, 'M: start succeeds on the scratch home' ) or diag "start failed: $error";
    ok( $started && command_marker( $p3, $cookie, 'marker-scratch-595' ),
        'M: scratch paths equal - this home session runs this home command, its marker whole' );

    # The timing scalar, judged at the socket: a connection that
    # never handshakes is closed by the serving side, inside a bound
    # a 30 second default could not meet.
    my $silent_closed = 0;
    if ($started) {
        my $sock = IO::Socket::INET->new(
            PeerAddr => '127.0.0.1', PeerPort => $p3, Proto => 'tcp', Timeout => 2 );
        $silent_closed = $sock
          ? Local::WebSocketProbe::ws_socket_closed( $sock, 8 ) : 0;
        close $sock if $sock;
    }
    ok( $silent_closed,
        'M: handshake_seconds crossed as a scalar - a silent connection is closed inside 8 seconds, not the 30 default' );

    set_web( $config, $p4, $EDITED_SAN );
    my $on_disk = $config->web_settings;
    ok( $on_disk->{websocket_port} == $p4
          && join( ',', @{ $on_disk->{ssl_subject_alt_names} } ) eq $EDITED_SAN,
        'M premise: the mid-serve edit really stands on disk' );
    ok( $started && refusal_round_trip($p3),
        'M: the serving generation still answers whole on the snapshot port after the edit' );
    ok( $started && !connectable($p4),
        'M: nothing moved to the edited port, no second listener for the edit' );
    like( $started ? host_status( $p3, $FROZEN_SAN ) : '', qr{^HTTP/1\.1 101},
        'M: the snapshot SAN alias stays trusted mid-serve' );
    like( $started ? host_status( $p3, $EDITED_SAN ) : '', qr{^HTTP/1\.1 403},
        'M: the edited SAN alias stays refused mid-serve' );
    is( $started ? $server->port : -1, $p3, 'M: port() never followed the edit' );
    my ( $stopped, $elapsed, $stop_error ) = $started ? try_stop($server) : ( 0, 0, 'never started' );
    ok( $stopped && $elapsed <= 10 && refuses_within( $p3, 2 ),
        'M: stop is clean on the snapshot port inside the bound' )
      or diag "stop: $stop_error";

    my ( $again, $again_error ) = $started ? try_start($server) : ( 0, 'never started' );
    ok( $again, 'M: a new generation starts after stop' ) or diag "restart failed: $again_error";
    is( $again ? $server->port : -1, $p4,
        'M: the new generation picks the edited port up, the snapshot is per generation' );
    like( $again ? host_status( $p4, $EDITED_SAN ) : '', qr{^HTTP/1\.1 101},
        'M: the new generation trusts the edited SAN alias' );
    like( $again ? host_status( $p4, $FROZEN_SAN ) : '', qr{^HTTP/1\.1 403},
        'M: the old snapshot alias does not leak into the new generation' );
    ok( $again && refusal_round_trip($p4), 'M: the new generation serves whole' );
    my ( $stopped2, $elapsed2, $stop2_error ) = $again ? try_stop($server) : ( 0, 0, 'never started' );
    ok( $stopped2 && $elapsed2 <= 10, 'M: the new generation stops clean inside the bound' )
      or diag "stop: $stop2_error";
    ok( $again && refuses_within( $p4, 2 ), 'M: the edited port refuses after that stop' );
}

# === Unicode home =====================================================
{
    my $base = tempdir( CLEANUP => 1 );
    # UTF-8 bytes, the shape the environment hands a real home over:
    # cafe with an acute e, then two CJK characters.
    my $name = encode( 'UTF-8', "caf\x{e9}-\x{6d4b}\x{8bd5}-595" );
    my $home = File::Spec->catdir( $base, $name );
    local $ENV{HOME} = $home;
    my ( $upaths, $uconfig, $ucookie ) = fixture_home( $home, 'marker-unicode-595' );
    my $port = Local::WebSocketProbe::free_port();
    set_web( $uconfig, $port, $FROZEN_SAN );
    my $server = new_server($upaths);
    my ( $started, $error ) = try_start($server);
    ok( $started, 'U: start succeeds with a Unicode home' ) or diag "start failed: $error";
    judge_apart( $port, $started, 'U' );
    ok( $started && command_marker( $port, $ucookie, 'marker-unicode-595' ),
        'U: paths rebuilt equal - the Unicode home session runs its own command, marker whole' );
    my @entries = dir_entries($base);
    ok( @entries == 1 && $entries[0] eq $name,
        'U: no mojibake sibling directory was created beside the Unicode home' )
      or diag 'entries: ' . join( ' | ', map { unpack( 'H*', $_ ) } @entries );
    my ( $stopped, $elapsed, $stop_error ) = $started ? try_stop($server) : ( 0, 0, 'never started' );
    ok( $stopped && $elapsed <= 10 && refuses_within( $port, 2 ),
        'U: stop is clean inside the bound and the port refuses' )
      or diag "stop: $stop_error";
}

# === Relative home ====================================================
{
    my $base = tempdir( CLEANUP => 1 );
    chdir $base or die "cannot enter the relative base: $!";
    my $home = 'rel595-home';
    local $ENV{HOME} = $home;
    my ( $rpaths, $rconfig, $rcookie ) = fixture_home( $home, 'marker-relative-595' );
    my $port = Local::WebSocketProbe::free_port();
    set_web( $rconfig, $port, $FROZEN_SAN );
    my $server = new_server($rpaths);
    my ( $started, $error ) = try_start($server);
    ok( $started, 'R: start succeeds with the home named relative to the working directory' )
      or diag "start failed: $error";
    judge_apart( $port, $started, 'R' );
    ok( $started && command_marker( $port, $rcookie, 'marker-relative-595' ),
        'R: paths rebuilt equal - the relative home session runs its own command, marker whole' );
    my @entries = dir_entries($base);
    ok( @entries == 1 && $entries[0] eq $home,
        'R: nothing stray was rebuilt beside the relative home' )
      or diag 'entries: ' . join( ' | ', @entries );
    my ( $stopped, $elapsed, $stop_error ) = $started ? try_stop($server) : ( 0, 0, 'never started' );
    ok( $stopped && $elapsed <= 10 && refuses_within( $port, 2 ),
        'R: stop is clean inside the bound and the port refuses' )
      or diag "stop: $stop_error";
    chdir $ORIG_CWD or die "cannot restore the working directory: $!";
}

# === Shipping: the checker, its self-tests, then the real tree =======

# is_companion_driver($path, $content): a test-side driver or seam
# for this ticket - under t/, not a Perl test, named or written for
# issue 595 or the companion.
sub is_companion_driver {
    my ( $path, $content ) = @_;
    return 0 if $path !~ m{\At/};
    return 0 if $path =~ /\.t\z/;
    return 1 if $path =~ /595|companion/i;
    return 1 if ( $content // '' ) =~ /issue[ -]?595\b|websocket companion|companion (?:process|driver|seam|fixture|control)/i;
    return 0;
}

sub slurp {
    my ($file) = @_;
    open my $fh, '<', $file or return undef;
    my $text = do { local $/; <$fh> };
    close $fh;
    return $text // '';
}

# exclusion_counts($path, $skip_text, $dist_text, $t15_text): how
# many MANIFEST.SKIP patterns match, how many dist.ini exclude_match
# patterns match, how many times t/15 names the literal path.
sub exclusion_counts {
    my ( $path, $skip_text, $dist_text, $t15_text ) = @_;
    my @skip = grep { $_ ne '' } split /\n/, $skip_text;
    my @dist = $dist_text =~ /^exclude_match = (.+)$/mg;
    my $skip_n = grep { $path =~ /$_/ } @skip;
    my $dist_n = grep { $path =~ /$_/ } @dist;
    my $t15_n  = () = $t15_text =~ /\Q$path\E/g;
    return ( $skip_n, $dist_n, $t15_n );
}

# driver_faults(\@paths, $skip, $dist, $t15): one fault line per road
# that does not exclude or sample a driver exactly once.
sub driver_faults {
    my ( $paths, $skip_text, $dist_text, $t15_text ) = @_;
    my @faults;
    for my $path ( @{$paths} ) {
        my ( $s, $d, $t ) = exclusion_counts( $path, $skip_text, $dist_text, $t15_text );
        push @faults, "$path: MANIFEST.SKIP matches $s times, exactly once required" if $s != 1;
        push @faults, "$path: dist.ini exclude_match matches $d times, exactly once required" if $d != 1;
        push @faults, "$path: t/15 names it $t times, exactly once required" if $t != 1;
    }
    return @faults;
}

my $skip_text = slurp( File::Spec->catfile( $ROOT, 'MANIFEST.SKIP' ) ) // '';
my $dist_text = slurp( File::Spec->catfile( $ROOT, 'dist.ini' ) ) // '';
my $t15_text  = slurp( File::Spec->catfile( $ROOT, 't', '15-release-metadata.t' ) ) // '';

ok( is_companion_driver( 't/lib/Local/ws-companion-driver.js', '' )
      && is_companion_driver( 't/lib/Local/fixture595.pl', '' )
      && is_companion_driver( 't/fixtures/seam.pl', "# issue 595 control seam\n" )
      && is_companion_driver( 't/lib/Local/quiet.js', "the websocket companion fixture\n" ),
    'S self-test: drivers and seams are classified by name or by content' );
ok( !is_companion_driver( 't/1237-issue595-frozen-config-shipping.t', 'companion' )
      && !is_companion_driver( 't/lib/Local/WebSocketProbe.pm', 'RFC 6455 client' )
      && !is_companion_driver( 'lib/Developer/Dashboard/WebSocket.pm', 'companion' ),
    'S self-test: Perl tests, the shared probe and product code are not test drivers' );

my $synthetic = 't/lib/Local/ws-companion-595-driver.js';
my @unexcluded = driver_faults( [$synthetic], $skip_text, $dist_text, $t15_text );
ok( @unexcluded == 3
      && ( grep { /MANIFEST\.SKIP/ } @unexcluded )
      && ( grep { /dist\.ini/ } @unexcluded )
      && ( grep { /t\/15/ } @unexcluded ),
    'S self-test: an unexcluded companion driver reds on all three roads, the census is not vacuous' )
  or diag join( "\n", @unexcluded );

my $literal = quotemeta($synthetic);
my $skip_line = '^' . $literal . '$';
my @clean = driver_faults( [$synthetic],
    $skip_text . "$skip_line\n",
    $dist_text . "exclude_match = $skip_line\n",
    $t15_text . "        $synthetic\n" );
is( scalar @clean, 0,
    'S self-test: a driver excluded and sampled exactly once each stands clean' )
  or diag join( "\n", @clean );

my @twice = driver_faults( [$synthetic],
    $skip_text . "$skip_line\n$skip_line\n",
    $dist_text . "exclude_match = $skip_line\n",
    $t15_text . "        $synthetic\n" );
ok( @twice == 1 && $twice[0] =~ /MANIFEST\.SKIP matches 2/,
    'S self-test: a twice-excluded driver reds, exactly once means once' )
  or diag join( "\n", @twice );

my @dist_only = driver_faults( [$synthetic],
    $skip_text, $dist_text . "exclude_match = $skip_line\n", $t15_text );
ok( @dist_only == 2 && !( grep { /dist\.ini/ } @dist_only ),
    'S self-test: dist.ini alone never carries a driver, the lists cannot split' )
  or diag join( "\n", @dist_only );

ok( $skip_text ne '' && $dist_text =~ /^exclude_match = /m && $t15_text =~ /must_be_excluded/,
    'S premise: MANIFEST.SKIP, dist.ini exclusions and the t/15 sample list all stand to be judged' );

my @tree_files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $ROOT );
            $rel =~ s{\\}{/}g;
            push @tree_files, $rel;
        },
    },
    File::Spec->catdir( $ROOT, 't' ),
    File::Spec->catdir( $ROOT, 'lib' ),
);

my @drivers;
for my $path ( grep { m{\At/} && !/\.t\z/ } @tree_files ) {
    my $file = File::Spec->catfile( $ROOT, split m{/}, $path );
    my $content = ( -s $file // 0 ) <= 524_288 && !-B $file ? ( slurp($file) // '' ) : '';
    push @drivers, $path if is_companion_driver( $path, $content );
}
my @live_faults = driver_faults( \@drivers, $skip_text, $dist_text, $t15_text );
is( scalar @live_faults, 0,
    'S: every 595 or companion test driver or seam under t/ is excluded in MANIFEST.SKIP, dist.ini and t/15 exactly once each' )
  or diag join( "\n", @live_faults );
diag 'companion test drivers on this tree: ' . ( @drivers ? join( ', ', @drivers ) : 'none yet, the self-tests carry the load' );

my @product = ( 'lib/Developer/Dashboard/WebSocket.pm',
    grep { m{\Alib/} && /companion/i } @tree_files );
my @product_faults;
for my $path (@product) {
    my ( $s, $d ) = exclusion_counts( $path, $skip_text, $dist_text, $t15_text );
    push @product_faults, "$path excluded skip=$s dist=$d" if $s || $d;
    push @product_faults, "$path does not stand in the tree"
      if !grep { $_ eq $path } @tree_files;
}
is( scalar @product_faults, 0,
    'S: companion product code ships - WebSocket.pm and any companion module under lib/ are excluded nowhere' )
  or diag join( "\n", @product_faults );

my @tests595 = sort grep { m{\At/\d+-issue595-[^/]+\.t\z} } @tree_files;
my @split;
for my $path (@tests595) {
    my ( $s, $d, $t ) = exclusion_counts( $path, $skip_text, $dist_text, $t15_text );
    next if $s == 0 && $d == 0;                 # ships on both roads
    next if $s == 1 && $d == 1 && $t == 1;      # excluded, sampled, once each
    push @split, "$path skip=$s dist=$d t15=$t";
}
ok( @tests595 >= 8 && !@split,
    'S: every 595 Perl test either ships on both packaging roads or is excluded exactly once in all three lists, never split' )
  or diag 'tests: ' . join( ', ', @tests595 ) . ' split: ' . join( '; ', @split );

__END__

=head1 NAME

t/1237-issue595-frozen-config-shipping.t - issue 595 frozen config snapshot and shipping coupling

=head1 PURPOSE

These pins hold ruling 1's frozen snapshot and round 2 ruling 5's
shipping. A config edit landed by a second process during a blocked
start, after the parent's read, must change nothing the generation
serves with: the start succeeds on the snapshot port although the
edited port on disk is held, the snapshot SAN alias is trusted and
the edited alias refused, and the holder stands untouched. A
mid-serve edit moves nothing and trusts nothing new; only a new
generation after stop/start picks the edited port and alias up,
with the old alias gone. The handshake timing scalar is judged at
the socket. Paths rebuilt from the home root are judged by data for
scratch, Unicode and relative homes: each home's own session runs
its own command and its unique marker arrives, with no mojibake or
stray sibling. The shipping half censuses t/ for 595 or companion
test drivers and seams and requires each excluded in MANIFEST.SKIP,
dist.ini and t/15 exactly once, companion product code excluded
nowhere, and every 595 Perl test shipped on both roads or excluded
in all three lists, never split. Checker self-tests carry the load
while no driver exists yet.

=head1 WHY IT EXISTS

Iris's pin attack at e782b8623 found both rulings unpinned. Two
config reads can disagree mid-edit, and master proves it: the parent
reads web settings in start(), the serving setup re-reads them after
the block seam for the SAN list, so an edit during start is served
half old and half new. A companion that re-reads would carry that
fault across a process boundary where it is harder to see, and a
snapshot that re-encodes a Unicode home or loses a relative one
serves an empty dashboard without an error. Shipping unpinned is
how a test driver reaches CPAN or companion code leaves the tarball.

=head1 WHEN TO USE

Run it when companion spawn, the first frame, config reading, path
rebuilding, the setup seams or the packaging lists change. It is
part of the issue 595 TDD branch, with no thread guard, so the
threadless leg judges it too. The 547 TLS seam may recompose the
SAN cells when where TLS terminates is settled.

=head1 HOW TO USE

  prove -lv t/1237-issue595-frozen-config-shipping.t

Fixture homes are built by the product's own init, ports are probed
free or held by the test itself, and every wait is bounded.

=head1 WHAT USES IT

The issue 595 workflow: Maya pins, a cross-pair tester attacks the
pins, Felix implements the companion without changing tests, Maya
hostile-reads, and the proofs run it on every leg.

=head1 EXAMPLES

The edited port during the blocked start is held by the test, so a
child that re-reads config and binds the edited values fails the
start loud instead of quietly serving on a port nobody judged; the
SAN aliases make the same re-read visible at the handshake even
where the bind came from the snapshot.

=head1 EXPECTED STATE

On master, threaded: the companion-apart premise cells fail, the
blocked-start SAN cells fail for the known re-read after the block
seam, and the relative-home command cell fails because a relative
skill path is handed to do() with no dot in @INC - the snapshot
must carry the home absolutised, or the child rebuild it so, for a
relative home to serve at all. The rest judge behaviour master
already holds. On
master, threadless: the starts fail and the file reds with them.
After the companion lands: all 47 pass, with only the named census
skips where a platform offers no listener census.

=cut
