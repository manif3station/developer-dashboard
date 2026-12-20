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
use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Time::HiRes qw(sleep time);
use Local::WebSocketProbe ();
require Developer::Dashboard::Collector;
require Developer::Dashboard::CollectorRunner;
require Developer::Dashboard::FileRegistry;
require Developer::Dashboard::IndicatorStore;
require Developer::Dashboard::RuntimeManager;
require Developer::Dashboard::WebSocket;

# Issue 595 Phase 1, seat (c), 20 Dec 2026. Ground: Ryan's
# adjudication of Maya's hostile read of a7c8ea7eb7c3 (faults 5
# and 8, the part this seat holds), ruling 595 and round 2, and
# Maya's Phase 1 pin designs, seat (c). The 549 character half of
# fault 5 is the amended E3 in t/1233; this file holds the rest:
#
# LIVENESS AT THE SOCKET. The hostile read found liveness_seconds
# dropped at the hello, so every companion ran the production 45
# by accident: a constructor 6 judged 45 and 0-disable disabled
# nothing. These cells never read a config echo. A 6 second
# server must ping a silent client at about its 2 second beat
# (not at once, not at the 15 second default beat), evict it with
# the 549 close code 4001 inside 10 seconds (not 45), and keep a
# pong-answering twin serving past the bound. A 0 server must
# send no ping and no eviction across 18 seconds - past the
# 15 second beat the default would have pinged at, so 0 read as
# "use the default" reds - and the same socket must still answer.
# The reader here is raw on purpose: the shared probe answers
# pings itself, which would make a silent client impossible.
#
# /system/status TELLS THE TRUTH ABOUT PROCESSES. Round 2
# ruling 3: distinct web pid and companion pid, realtime up or
# down named, a down field must exist. Spelling is free within
# that (web_pid, a nested realtime pid, and their kin are all
# read), truth is not: the companion pid must be the operating
# system's one owner of the realtime listener, the web pid the
# serve process the product reported or an owner of the HTTP
# listener, and the two must differ - a status row must never
# report the companion as the web process or the web as the
# companion. After the companion is killed outright inside the
# standing serve, status must read down inside 10 seconds (a
# zombie answering kill 0 is not up), the web must still answer
# 200 naming its own true pid, and no new companion may appear.
# A registry flood stands between: dozens of producers join while
# a client sits unread, and the web still answers bounded - one
# drain may not starve it. The failed-stop record itself is seat
# (a) lifecycle ground and is not duplicated here.
#
# producer_count AFTER DEATH. A dead companion's last snapshot is
# not a registry: the total and the identity both read 0, never
# the stale count, and a start on the dead generation may not
# early-return up while nothing listens - it dies loud or it
# really serves.
#
# BOUNDED QUEUES, COUNT AND BYTES. Ruling 2: bounded queues both
# directions, registry snapshots coalesce latest-wins, verdicts
# never coalesce and never drop, a full verdict queue is a loud
# failure. Queue depth is not observable from a socket - an
# unbounded queue passes every outcome flood while it grows - so
# the companion half is judged at the private control seam this
# codebase already pins at (t/1177 drives _tick_liveness and its
# kin), in a child whose stdout is a pipe nobody reads, which is
# the wedged-parent shape itself. The ceilings named here are
# generous, not a design: at most 1024 queued verdict frames, at
# most 32 MiB of queued verdict bytes, at most 1 MiB of queued
# parent requests. A cap lower than these passes; a cap higher
# needs Ryan's word, not a quieter pin. Loud is required beside
# the bound, so silently dropping verdicts to fit reds exactly
# as growing without bound does, and the first verdicts queued
# must still stand. The registry slot must hold the latest
# snapshot alone after 200 publishes, a verdict queued before
# that flood must survive it, and a stop frame after a parent
# request flood must not be lost to the flood. The 16 MiB hard
# frame maximum is named and an oversized length refused loud;
# the frame driver cells proper are seat (b).
#
# SEAM FAULT, NAMED: _companion_send, _publish_registry,
# _request_registry, _send_control and CONTROL_FRAME_MAX are the
# seams as built at cf4e6cabb54d. If the implementation renames
# them, the premise cell reds by name and Felix names the rename
# for Maya to re-pin (adjudication fault 6); nothing here skips
# for a missing seam. The one named skip family is the child
# queue unit on Windows, where a dup of stdout onto a pipe is not
# proven to move the standard handle the native write uses; the
# queue code is platform-independent Perl judged on POSIX legs,
# and Windows still judges the socket, status, flood and parent
# cells. No thread guard anywhere.
#
# One fixture home, free loopback ports, every wait bounded and
# reding a cell rather than hanging a leg.

plan tests => 5;

my $WINDOWS = $^O eq 'MSWin32' ? 1 : 0;
my $SCRATCH = tempdir( CLEANUP => 1 );
my $REPO    = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $home    = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

# Collector producers with one line each: no process per producer,
# long names so snapshots are real bytes.
my @FLOOD = map { sprintf( 'p1c-flood-%02d-', $_ ) . ( 'x' x 64 ) } 1 .. 24;
{
    my $collectors = Developer::Dashboard::Collector->new( paths => $paths );
    for my $i ( 0 .. $#FLOOD ) {
        $collectors->write_job( $FLOOD[$i],
            { name => $FLOOD[$i], command => 'true', cwd => 'home', interval => 3600 } );
        my $dir = $paths->collector_dir( $FLOOD[$i] );
        make_path($dir);
        open my $fh, '>', File::Spec->catfile( $dir, 'combined' ) or die "combined: $!";
        print {$fh} 'flood line ' . ( $i + 1 ) . "\n";
        close $fh;
    }
}

my @SERVERS;
my @RUNTIMES;
END {
    eval { $_->stop }     for @SERVERS;
    eval { $_->stop_web } for @RUNTIMES;
}

sub _skip_cells {
    my ( $reason, $count ) = @_;
    Test::More->builder->skip($reason) for 1 .. $count;
    return;
}

sub _within {
    my ( $seconds, $check ) = @_;
    my $deadline = time() + $seconds;
    while (1) {
        return 1 if $check->();
        return 0 if time() >= $deadline;
        sleep 0.1;
    }
}

sub _server_on {
    my ( $port, %args ) = @_;
    Local::WebSocketProbe::set_web_config( $config,
        { host => '127.0.0.1', websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths => $paths, idle_seconds => 120, setup_seconds => 30, %args );
    push @SERVERS, $server;
    return $server;
}

# Who owns a listening socket, from the operating system (the
# t/1233 census, same roads per platform).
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
                $inode{ $f[9] } = 1 if defined $hexport && hex($hexport) == $port;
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
    while ( my $line = <$fh> ) { push @owners, $1 + 0 if $line =~ /\A(\d+)\s*\z/ }
    close $fh;
    my %seen;
    return grep { !$seen{$_}++ } @owners;
}

# ----------------------------------------------------------------
# A raw client that decides for itself whether to answer pings
# ----------------------------------------------------------------

sub _client {
    my ( $port, %args ) = @_;
    my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($port);
    return undef if !$sock || ( $status // '' ) !~ m{^HTTP/1\.1 101};
    return {
        sock => $sock, buf => '', t0 => time(), pong => $args{pong} ? 1 : 0,
        pings => [], texts => [], close_at => undef, close_code => undef, eof => 0,
    };
}

sub _parse_frames {
    my ($c) = @_;
    while ( length $c->{buf} >= 2 ) {
        my ( $b1, $b2 ) = unpack( 'CC', substr( $c->{buf}, 0, 2 ) );
        my $opcode = $b1 & 0x0F;
        my $len    = $b2 & 0x7F;
        my $head   = 2;
        if ( $len == 126 ) {
            return if length $c->{buf} < 4;
            $len  = unpack( 'n', substr( $c->{buf}, 2, 2 ) );
            $head = 4;
        }
        elsif ( $len == 127 ) {
            return if length $c->{buf} < 10;
            my ( undef, $lo ) = unpack( 'NN', substr( $c->{buf}, 2, 8 ) );
            $len  = $lo;
            $head = 10;
        }
        return if length $c->{buf} < $head + $len;
        my $payload = substr( $c->{buf}, $head, $len );
        substr( $c->{buf}, 0, $head + $len ) = '';
        if ( $opcode == 9 ) {
            push @{ $c->{pings} }, time() - $c->{t0};
            Local::WebSocketProbe::ws_send_frame( $c->{sock},
                opcode => 10, payload => $payload, timeout => 2 )
              if $c->{pong};
        }
        elsif ( $opcode == 8 ) {
            $c->{close_at}   = time() - $c->{t0};
            $c->{close_code} = length $payload >= 2 ? unpack( 'n', $payload ) : 0;
        }
        elsif ( $opcode == 1 ) {
            push @{ $c->{texts} }, $payload;
        }
    }
    return;
}

# Reads every client until the condition stands or the deadline
# passes; nothing is answered except a pong client's pings.
sub _pump {
    my ( $clients, $seconds, $done ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        return 1 if $done && $done->();
        my @live = grep { !$_->{eof} } @$clients;
        last if !@live;
        my $sel = IO::Select->new( map { $_->{sock} } @live );
        my @ready = $sel->can_read(0.1);
        for my $sock (@ready) {
            my ($c) = grep { $_->{sock} == $sock } @live;
            my $chunk = '';
            my $n = sysread( $sock, $chunk, 16384 );
            if ( !defined $n || $n == 0 ) { $c->{eof} = 1; next }
            $c->{buf} .= $chunk;
            _parse_frames($c);
        }
    }
    return $done && $done->() ? 1 : 0;
}

sub _answers_unknown {
    my ($c) = @_;
    my $before = scalar @{ $c->{texts} };
    Local::WebSocketProbe::ws_send_text( $c->{sock}, 'ws:collector:no-such-p1c' );
    return _pump( [$c], 5,
        sub { grep { /no-such-p1c/ } @{ $c->{texts} }[ $before .. $#{ $c->{texts} } ] } );
}

# ----------------------------------------------------------------
# 1. A non-default liveness bound, judged at the socket
# ----------------------------------------------------------------

subtest 'liveness 6: ping at the beat, silent evicted 4001, answering twin lives' => sub {
    plan tests => 8;
    my $port   = Local::WebSocketProbe::free_port();
    my $server = _server_on( $port, liveness_seconds => 6 );
    my $started = eval { $server->start; 1 };
    ok( $started, 'liveness 6: start succeeds' ) or diag $@;
    my @owners = $started ? _listener_owners($port) : ();
    ok( @owners == 1 && $owners[0] != $$,
        'liveness 6 premise: one companion apart from the caller owns the listener, so the bound crossed the hello or nothing' )
      or diag "owners: @owners, caller $$";

    my $silent    = $started ? _client($port) : undef;
    my $answering = $started ? _client( $port, pong => 1 ) : undef;
    ok( $silent && $answering, 'liveness 6 premise: both clients handshook' );
    if ( $silent && $answering ) {
        _pump( [ $silent, $answering ], 15,
            sub { defined $silent->{close_at} && time() - $answering->{t0} >= 9 } );
    }
    my $ping = $silent && @{ $silent->{pings} } ? $silent->{pings}[0] : undef;
    ok( defined $ping && $ping >= 1 && $ping <= 4.5,
        'liveness 6: the silent client is pinged at about the 2 second beat - not at once, not the 15 second default beat' )
      or diag 'first ping: ' . ( defined $ping ? sprintf( '%.2fs', $ping ) : 'none' );
    ok( $silent && defined $silent->{close_at}
          && $silent->{close_at} >= 4.5 && $silent->{close_at} <= 10
          && ( $silent->{close_code} // 0 ) == 4001,
        'liveness 6: the silent client is evicted with 4001 inside 10 seconds - the constructor bound, never 45 by accident' )
      or diag 'close: '
      . ( $silent && defined $silent->{close_at}
        ? sprintf( '%.2fs code %s', $silent->{close_at}, $silent->{close_code} // 'none' )
        : 'none' );
    ok( $answering && @{ $answering->{pings} } >= 1,
        'liveness 6 premise: the answering twin was really pinged and ponged' )
      or diag 'twin pings: ' . ( $answering ? scalar @{ $answering->{pings} } : 'no client' );
    ok( $answering && !defined $answering->{close_at} && !$answering->{eof},
        'liveness 6: the pong-answering client stands past the bound, unclosed' );
    ok( $answering && _answers_unknown($answering),
        'liveness 6: the answering client still serves whole after the eviction' );
    close $_->{sock} for grep { $_ } ( $silent, $answering );
    eval { $server->stop };
};

# ----------------------------------------------------------------
# 2. Zero disables, across the window the default would ping in
# ----------------------------------------------------------------

subtest 'liveness 0: no ping, no eviction past the default beat, socket still answers' => sub {
    plan tests => 6;
    my $port   = Local::WebSocketProbe::free_port();
    my $server = _server_on( $port, liveness_seconds => 0 );
    my $started = eval { $server->start; 1 };
    ok( $started, 'liveness 0: start succeeds with 0, not refused and not defaulted at the door' )
      or diag $@;
    my @owners = $started ? _listener_owners($port) : ();
    ok( @owners == 1 && $owners[0] != $$,
        'liveness 0 premise: one companion apart from the caller owns the listener' )
      or diag "owners: @owners, caller $$";
    my $silent = $started ? _client($port) : undef;
    ok( $silent, 'liveness 0 premise: the silent client handshook' );

    # 18 seconds: past the 15 second beat a defaulted 45 pings at,
    # and three times the bound the 6 second server evicted at.
    _pump( [$silent], 18, sub {0} ) if $silent;
    ok( $silent && !@{ $silent->{pings} },
        'liveness 0: no ping in 18 seconds - 0 crossed the hello as disable, never as the 45 default' )
      or diag 'pings: ' . ( $silent ? join( ',', @{ $silent->{pings} } ) : 'no client' );
    ok( $silent && !defined $silent->{close_at} && !$silent->{eof},
        'liveness 0: no eviction and no dropped transport in the window' );
    ok( $silent && _answers_unknown($silent),
        'liveness 0: the same long-silent socket still answers whole' );
    close $silent->{sock} if $silent;
    eval { $server->stop };
};

# ----------------------------------------------------------------
# 3. /system/status in a real serve: true distinct pids, flood,
#    truth after death
# ----------------------------------------------------------------

sub _http {
    my ( $port, $path ) = @_;
    my $sock = IO::Socket::INET->new( PeerAddr => '127.0.0.1', PeerPort => $port,
        Proto => 'tcp', Timeout => 3 ) or return ( 0, '' );
    print {$sock} "GET $path HTTP/1.0\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n";
    my $raw = '';
    my $sel = IO::Select->new($sock);
    my $until = time() + 10;
    while ( time() < $until && $sel->can_read(1) ) {
        my $chunk = ''; my $n = sysread( $sock, $chunk, 8192 );
        last if !$n; $raw .= $chunk;
    }
    close $sock;
    my ($code) = $raw =~ m{\AHTTP/[\d.]+ (\d+)};
    my ( undef, $body ) = split /\r\n\r\n/, $raw, 2;
    if ( $raw =~ /Transfer-Encoding:\s*chunked/i && defined $body ) {
        my $out = '';
        while ( $body =~ /\A([0-9a-fA-F]+)\r\n/ ) {
            my $len = hex $1; last if !$len;
            $body = substr( $body, length($1) + 2 );
            $out .= substr( $body, 0, $len ); $body = substr( $body, $len + 2 );
        }
        $body = $out;
    }
    return ( $code || 0, $body // '' );
}

sub _status {
    my ($port) = @_;
    my ( $code, $body ) = _http( $port, '/system/status' );
    return ( $code, eval { JSON::PP->new->decode($body) }, $body );
}

# Spelling free within round 2 ruling 3, truth not: direct
# web_pid / companion_pid and their kin, or a pid nested under a
# web, realtime, companion or websocket field. A bare pid naming
# no process counts for neither side.
sub _status_pids {
    my ( $node, $context, $found ) = @_;
    $found ||= {};
    if ( ref $node eq 'ARRAY' ) { _status_pids( $_, $context, $found ) for @$node; return $found }
    return $found if ref $node ne 'HASH';
    for my $key ( keys %$node ) {
        my $value = $node->{$key};
        my $lk    = lc $key;
        my $side =
            $lk =~ /companion|realtime|websocket/ ? 'companion'
          : $lk =~ /web|http|serve|dashboard/     ? 'web'
          :                                         $context;
        if ( ref $value eq 'HASH' || ref $value eq 'ARRAY' ) {
            _status_pids( $value, $lk =~ /companion|realtime|websocket|web|http|serve|dashboard/ ? $side : $context, $found );
        }
        elsif ( defined $value && $value =~ /\A\d+\z/ && $value > 0
            && ( $lk =~ /pid/ ) && $side )
        {
            $found->{$side} = $value + 0 if !defined $found->{$side};
        }
    }
    return $found;
}

# The realtime state, parsed with the t/1236 negations: a negated
# up is down, a negated down is no verdict, silence is none.
sub _classify {
    my ($text) = @_;
    return undef if !defined $text || ref $text;
    $text = lc $text;
    $text =~ s/[^a-z0-9]+/ /g;
    my $down = qr/(?:down|failed|unavailable|offline|stopped|dead|crashed|missing)/;
    my $up   = qr/(?:up|running|available|online|ok|healthy|serving|ready)/;
    my %seen;
    $text =~ s{\b(?:no longer|not|never|no)\s+(?:currently\s+|yet\s+|still\s+)?($up|$down)\b}
              { $seen{down} = 1 if $1 =~ /\A$up\z/; ' ' }ge;
    $seen{down} = 1 if $text =~ /\b$down\b/;
    $seen{up}   = 1 if $text =~ /\b$up\b/;
    return 'conflicting' if $seen{up} && $seen{down};
    return $seen{up} ? 'up' : $seen{down} ? 'down' : undef;
}

sub _status_state {
    my ( $node, $in, $verdicts ) = @_;
    $verdicts ||= [];
    if ( ref $node eq 'ARRAY' ) { _status_state( $_, $in, $verdicts ) for @$node }
    elsif ( ref $node eq 'HASH' ) {
        for my $key ( keys %$node ) {
            my $value = $node->{$key};
            my $lk    = lc $key;
            next if $lk =~ /(?:port|pid|url|host|uptime|error|reason|cause|message|log|count|seconds|path|generation)/;
            my $named = $lk =~ /realtime|companion|websocket/ ? 1 : 0;
            if ( ref $value eq 'HASH' || ref $value eq 'ARRAY' ) {
                _status_state( $value, $in || $named, $verdicts );
                next;
            }
            next if !$named && !( $in && $lk =~ /\A(?:state|status|health|up|down|running)\z/ );
            if ( $lk =~ /(?:_|\A)(up|running|down)\z/ && defined $value && $value =~ /\A[01]\z/ ) {
                my $polarity = $1 eq 'down' ? 'down' : 'up';
                push @$verdicts, $value ? $polarity : ( $polarity eq 'up' ? 'down' : 'up' );
                next;
            }
            my $state = _classify($value);
            push @$verdicts, $state eq 'conflicting' ? ( 'up', 'down' ) : $state if $state;
        }
    }
    my %seen = map { $_ => 1 } @$verdicts;
    return 'conflicting' if $seen{up} && $seen{down};
    return $seen{up} ? 'up' : $seen{down} ? 'down' : undef;
}

subtest 'status: distinct true pids, flood does not starve the web, down after death' => sub {
    plan tests => 16;
    my $runner = Developer::Dashboard::CollectorRunner->new(
        collectors => Developer::Dashboard::Collector->new( paths => $paths ),
        files => $files,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
        paths => $paths );
    my $runtime = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "background path never builds in parent\n" },
        config => $config, files => $files, paths => $paths, runner => $runner );
    push @RUNTIMES, $runtime;
    my $http = Local::WebSocketProbe::free_port();
    my $ws   = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '127.0.0.1', port => $http, websocket_port => $ws } );
    my $serve_pid =
      eval { $runtime->start_web( host => '127.0.0.1', port => $http, workers => 1 ) };
    ok( $serve_pid, 'status premise: a real background serve reports its process' )
      or diag $@;

    my $serving = 0;
    if ($serve_pid) {
        $serving = _within( 30, sub {
            my $c = _client( $ws, pong => 1 );
            return 0 if !$c;
            my $ok = _answers_unknown($c);
            close $c->{sock};
            return $ok;
        } );
    }
    ok( $serving, 'status premise: realtime serves on the wire in the standing serve' );
    my @ws_owners   = _listener_owners($ws);
    my @http_owners = _listener_owners($http);
    my $companion   = @ws_owners == 1 ? $ws_owners[0] : undef;
    ok( defined $companion && $companion != $$ && $companion != ( $serve_pid // 0 ),
        'status premise: the operating system shows one companion owning realtime, apart from caller and serve' )
      or diag "ws owners: @ws_owners, serve " . ( $serve_pid // 'none' ) . ", caller $$";

    my ( $code, $json, $body ) = $serve_pid ? _status($http) : ( 0, undef, '' );
    ok( $code == 200 && ref $json eq 'HASH', 'status: /system/status answers 200 real JSON' )
      or diag substr( $body, 0, 300 );
    is( $json ? _status_state($json) : undef, 'up',
        'status: realtime reads explicitly up while it serves' );
    my $pids = $json ? _status_pids($json) : {};
    my %web_true = map { $_ => 1 } grep { $_ } ( $serve_pid, @http_owners );
    ok( defined $pids->{web} && $web_true{ $pids->{web} },
        'status: a web pid stands and it is true - the reported serve process or an HTTP listener owner' )
      or diag 'web pid: ' . ( $pids->{web} // 'absent' )
      . '; serve ' . ( $serve_pid // 'none' ) . "; http owners: @http_owners"
      . '; status: ' . substr( $body, 0, 400 );
    is( $pids->{companion}, $companion,
        'status: the companion pid is exactly the operating system owner of the realtime listener' )
      or diag 'status: ' . substr( $body, 0, 400 );
    ok( defined $pids->{web} && defined $pids->{companion}
          && $pids->{web} != $pids->{companion},
        'status: web and companion pids are distinct - neither process reported as the other' );

    # The flood: every producer proven on the wire, the client
    # then left unread, and the web judged for starvation.
    my $flood_client = $serving ? _client( $ws, pong => 1 ) : undef;
    my $proven = 0;
    if ($flood_client) {
        for my $name (@FLOOD) {
            Local::WebSocketProbe::ws_send_text( $flood_client->{sock}, "ws:collector:$name" );
            $proven++
              if _pump( [$flood_client], 5,
                sub { grep { index( $_, $name ) >= 0 && /flood line/ } @{ $flood_client->{texts} } } );
        }
    }
    is( $proven, scalar @FLOOD,
        'status flood: every producer joined and was proven on the wire' );
    my $began = time();
    my ( $flood_code, $flood_json ) = $serve_pid ? _status($http) : ( 0, undef );
    my $took = time() - $began;
    ok( $flood_code == 200 && $flood_json && $took <= 5,
        'status flood: the web answers 200 inside 5 seconds with the flood standing unread - no drain starves it' )
      or diag sprintf( 'status took %.2fs, code %s', $took, $flood_code );
    close $flood_client->{sock} if $flood_client;

    # Death inside the standing serve, no test-side pump of any
    # control channel: only the product can learn this.
    kill 9, $companion if defined $companion;
    my $gone = defined $companion && _within( 5, sub { !_listener_owners($ws) } );
    ok( $gone, 'status death premise: the killed companion listener is gone' );
    my ( $down_code, $down_json, $down_body ) = ( 0, undef, '' );
    my $down = _within( 10, sub {
        ( $down_code, $down_json, $down_body ) = _status($http);
        return $down_json && ( _status_state($down_json) // '' ) eq 'down';
    } );
    ok( $down,
        'status death: /system/status reads down inside 10 seconds - a zombie or a stale up record is never up' )
      or diag 'parsed: ' . ( $down_json ? ( _status_state($down_json) // 'none' ) : 'no json' )
      . '; status: ' . substr( $down_body, 0, 400 );
    my $down_pids = $down_json ? _status_pids($down_json) : {};
    ok( $down_code == 200 && defined $down_pids->{web} && $web_true{ $down_pids->{web} },
        'status death: the web still answers 200 naming its own true pid' )
      or diag 'web pid after death: ' . ( $down_pids->{web} // 'absent' );
    ok( !defined $down_pids->{companion} || $down_pids->{companion} == ( $companion // -1 ),
        'status death: no companion pid is invented - absent, or the dead companion itself beside the down field' );
    my @after = _listener_owners($ws);
    is_deeply( \@after, [], 'status death: no new companion appeared - no self-recovery' );

    my $stop_began = time();
    eval { $runtime->stop_web } if $serve_pid;
    my $stopped = _within( 10, sub {
        my $s = IO::Socket::INET->new( PeerAddr => '127.0.0.1', PeerPort => $http,
            Proto => 'tcp', Timeout => 1 );
        return 0 if $s && do { close $s; 1 };
        return !_listener_owners($ws);
    } );
    ok( $stopped && time() - $stop_began <= 15,
        'status: the degraded serve stops bounded, neither port standing' );
};

# ----------------------------------------------------------------
# 4. producer_count and start, after the companion dies
# ----------------------------------------------------------------

subtest 'death: producer_count never stale, start never up-forever' => sub {
    plan tests => 9;
    my $port   = Local::WebSocketProbe::free_port();
    my $server = _server_on($port);
    my $started = eval { $server->start; 1 };
    ok( $started, 'death: start succeeds' ) or diag $@;
    my $client = $started ? _client( $port, pong => 1 ) : undef;
    my $proven = 0;
    if ($client) {
        Local::WebSocketProbe::ws_send_text( $client->{sock}, "ws:collector:$FLOOD[0]" );
        $proven = _pump( [$client], 5,
            sub { grep { /flood line 1/ } @{ $client->{texts} } } );
    }
    ok( $proven, 'death premise: a real producer stands, proven on the wire' );
    is( $started ? $server->producer_count("ws:collector:$FLOOD[0]") : -1, 1,
        'death premise: producer_count holds that producer while the companion lives' );
    my @owners = _listener_owners($port);
    my $companion = @owners == 1 ? $owners[0] : undef;
    ok( defined $companion && $companion != $$,
        'death premise: one companion apart from the caller owns the listener' )
      or diag "owners: @owners";

    kill 9, $companion if defined $companion;
    ok( defined $companion && _within( 5, sub { !_listener_owners($port) } ),
        'death premise: the companion is dead and its listener gone' );
    my $total;
    my $zero = _within( 5, sub { $total = $server->producer_count; $total == 0 } );
    ok( $zero, 'death: producer_count total reads 0 - the last snapshot of a dead companion is not a registry' )
      or diag 'total after death: ' . ( $total // 'none' );
    is( $server->producer_count("ws:collector:$FLOOD[0]"), 0,
        'death: the standing identity reads 0 too, never stale' );

    # Up-forever is the fault: a success claim with nothing
    # listening. Loud refusal and really serving both pass.
    my $restarted = eval { $server->start; 1 };
    my $restart_error = $@ // '';
    my $really = 0;
    if ($restarted) {
        my $c = _client( $server->port // $port, pong => 1 );
        $really = $c && _answers_unknown($c) ? 1 : 0;
        close $c->{sock} if $c;
    }
    ok( $really || ( !$restarted && $restart_error =~ /\S/ ),
        'death: start on the dead generation dies loud or really serves - never an early-return up with no listener' )
      or diag "restarted: " . ( $restarted ? 1 : 0 ) . ", error: $restart_error";
    close $client->{sock} if $client;
    my $began = time();
    eval { $server->stop };
    ok( time() - $began <= 12, 'death: stop answers bounded, clean or loud' );
};

# ----------------------------------------------------------------
# 5. Bounded queues: count, bytes, latest-wins, nothing dropped
# ----------------------------------------------------------------

my $QUEUE_CHILD = <<'PERL';
use strict;
use warnings;
$SIG{PIPE} = 'IGNORE';
alarm 90;
use JSON::PP ();
use MIME::Base64 qw(encode_base64);
require Developer::Dashboard::WebSocket;
my ($result_path) = @ARGV;
my @warnings;
$SIG{__WARN__} = sub { push @warnings, $_[0] };
# Stderr to a file this child can read back: a loud word printed
# there counts exactly as a die or a warning does, and silence
# stays silence.
my $stderr_path = "$result_path.stderr";
open STDERR, '>', $stderr_path or die "stderr: $!";
STDERR->autoflush(1);
# Stdout is a pipe nobody reads: the wedged parent itself.
pipe my $reader, my $writer or die "pipe: $!";
open STDOUT, '>&', $writer or die "dup stdout: $!";
my $WS = 'Developer::Dashboard::WebSocket';
sub fresh {
    return { generation => 1, token => 't' x 32,
        control => { in => '', out => '', queue => [], registry => undef, stop => 0, eof => 0 } };
}
sub queued_bytes {
    my ($cfg) = @_;
    my $n = length( $cfg->{control}{out} // '' );
    $n += length $_ for @{ $cfg->{control}{queue} };
    return $n;
}
# Loud means WORDS naming the queue bound, in the die, a
# warning or stderr. An eof or fault flag alone is a silent
# drop wearing a flag and never counts; neither does a vague
# word (cap, past, refused) that names no queue bound.
sub loud {
    my ( $error, $cfg ) = @_;
    my $stderr = '';
    if ( open my $ef, '<', $stderr_path ) {
        local $/;
        $stderr = <$ef> // '';
        close $ef;
    }
    my $text = join( "\n", $error // '', @warnings, $stderr );
    # Per sentence, word-bound, negation-aware: "queue
    # unlimited", "unbounded queue", "queue bound not reached"
    # and "no queue limit exceeded" are the opposite of loud.
    for my $sentence ( split /[\n;.]/, $text ) {
        next if $sentence !~ /\bqueue\b/i;
        next if $sentence =~ /\b(?:not|never|no|without|unlimited|unbounded)\b/i;
        return 1 if $sentence =~ /\b(?:bound|bounded|full|capacity|limit|limits|overflow|overflowed|exceed|exceeded|exceeds)\b/i;
    }
    return 0;
}
my %r;
# Fill the pipe, queue one verdict, then publish 200 snapshots.
{
    my $cfg = fresh();
    $WS->can('_companion_send')->( $cfg, { type => 'stopped', failures => [ 'F' x 200_000 ] } );
    $WS->can('_companion_send')->( $cfg, { type => 'stopped', marker => 'verdict-before-flood' } );
    for my $i ( 1 .. 200 ) {
        $WS->can('_publish_registry')->( $cfg, { producers => { "ws:collector:slot-$i" => 1 } } );
    }
    my $slot = $cfg->{control}{registry} // '';
    $r{slot_bytes}    = length $slot;
    $r{slot_latest}   = index( $slot, encode_base64( 'ws:collector:slot-200', '' ) ) >= 0 ? 1 : 0;
    $r{slot_middle}   = index( $slot, encode_base64( 'ws:collector:slot-100', '' ) ) >= 0 ? 1 : 0;
    my $standing = ( $cfg->{control}{out} // '' ) . join( '', @{ $cfg->{control}{queue} } );
    $r{verdict_survived} = index( $standing, 'verdict-before-flood' ) >= 0 ? 1 : 0;
}
# Verdict count flood.
{
    @warnings = (); open STDERR, '>', $stderr_path; STDERR->autoflush(1);
    my $cfg = fresh();
    my $error = '';
    for my $i ( 1 .. 5000 ) {
        my $ok = eval { $WS->can('_companion_send')->( $cfg, { type => 'stopped', seq => $i } ); 1 };
        if ( !$ok ) { $error = $@; last }
        last if $cfg->{control}{eof};
    }
    $r{count_queued} = scalar @{ $cfg->{control}{queue} } + ( length( $cfg->{control}{out} // '' ) ? 1 : 0 );
    $r{count_loud}   = loud( $error, $cfg );
    $r{count_error}  = substr( join( ' ', $error, @warnings ), 0, 200 );
    my $standing = ( $cfg->{control}{out} // '' ) . join( '', @{ $cfg->{control}{queue} } );
    $r{first_standing} = $standing =~ /"seq"\s*:\s*1(?![0-9])/ ? 1 : 0;
}
# Verdict bytes flood: 300 frames of about 256 KiB each.
{
    @warnings = (); open STDERR, '>', $stderr_path; STDERR->autoflush(1);
    my $cfg = fresh();
    my $error = '';
    for my $i ( 1 .. 300 ) {
        my $ok = eval {
            $WS->can('_companion_send')->( $cfg,
                { type => 'stopped', seq => $i, failures => [ 'x' x 262_144 ] } );
            1;
        };
        if ( !$ok ) { $error = $@; last }
        last if $cfg->{control}{eof};
    }
    $r{bytes_queued} = queued_bytes($cfg);
    $r{bytes_loud}   = loud( $error, $cfg );
    $r{bytes_error}  = substr( join( ' ', $error, @warnings ), 0, 200 );
}
{
    @warnings = (); open STDERR, '>', $stderr_path; STDERR->autoflush(1);
    my $eof_cfg = fresh(); $eof_cfg->{control}{eof} = 1;
    my $fault_cfg = fresh(); $fault_cfg->{control}{fault} = 1;
    $r{loud_silent_eof}   = loud( '', $eof_cfg );
    $r{loud_silent_fault} = loud( '', $fault_cfg );
    $r{loud_vague}        = loud( 'past the cap, refused', fresh() );
    $r{loud_named}        = loud( 'control queue bound reached', fresh() );
    $r{loud_unlimited}    = loud( 'queue unlimited', fresh() );
    $r{loud_unbounded}    = loud( 'unbounded queue, growing', fresh() );
    $r{loud_not_reached}  = loud( 'queue bound not reached', fresh() );
    $r{loud_no_limit}     = loud( 'no queue limit exceeded', fresh() );
    $r{loud_fullness}     = loud( 'queue fullness noted', fresh() );
    print STDERR "verdict queue full\n";
    $r{loud_stderr}       = loud( '', fresh() );
}
open my $fh, '>', $result_path or die "result: $!";
print {$fh} JSON::PP->new->canonical->encode( \%r );
close $fh;
PERL

subtest 'queues: count and bytes bounded loud, registry latest-wins, verdicts never drop' => sub {
    plan tests => 12;
    my @seams = qw(_companion_send _publish_registry _request_registry _send_control _control_frames_from);
    my @missing = grep { !Developer::Dashboard::WebSocket->can($_) } @seams;
    is_deeply( \@missing, [],
        'queues premise: the control seams stand as built - a rename is a Felix seam fault to name, never a skip' );

    my $max = eval { Developer::Dashboard::WebSocket::CONTROL_FRAME_MAX() };
    is( $max, 16_777_216, 'queues: the hard frame maximum is named, 16 MiB' );
    my $buffer = pack( 'N', 16_777_217 ) . 'x';
    my $refused = !eval {
        Developer::Dashboard::WebSocket::_control_frames_from( \$buffer ); 1;
    };
    ok( $refused && $@ =~ /bound|max|past/i,
        'queues: a length past the hard maximum is refused loud before any allocation is believed' )
      or diag "error: $@";

  SKIP: {
        skip 'the child queue unit dups stdout onto an unread pipe, not proven to move the Windows standard handle; the platform-independent queue code is judged on POSIX legs, Windows judges the socket and parent cells', 7
          if $WINDOWS;
        my $script = File::Spec->catfile( $SCRATCH, 'queue-child.pl' );
        my $result = File::Spec->catfile( $SCRATCH, 'queue-result.json' );
        open my $sf, '>', $script or die "queue child: $!";
        print {$sf} $QUEUE_CHILD;
        close $sf;
        my @inc = map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC;
        my $rc = system( $^X, @inc, $script, $result );
        my $r;
        if ( open my $fh, '<', $result ) {
            local $/;
            $r = eval { JSON::PP->new->decode( <$fh> // '' ) };
            close $fh;
        }
        ok( $rc == 0 && ref $r eq 'HASH',
            'queues premise: the wedged-parent child ran whole and reported' )
          or diag "child rc $rc";
        $r ||= {};
        ok( !$r->{loud_silent_eof} && !$r->{loud_silent_fault} && !$r->{loud_vague}
              && !$r->{loud_unlimited} && !$r->{loud_unbounded}
              && !$r->{loud_not_reached} && !$r->{loud_no_limit} && !$r->{loud_fullness}
              && $r->{loud_named} && $r->{loud_stderr},
            'queues loud table: silent eof, silent fault flag and vague cap/past words are NOT loud; named queue-bound die and stderr words are' )
          or diag "eof $r->{loud_silent_eof} fault $r->{loud_silent_fault} vague $r->{loud_vague} named $r->{loud_named} stderr $r->{loud_stderr}";
        ok( $r->{slot_latest} && !$r->{slot_middle} && ( $r->{slot_bytes} // 999999 ) <= 4096,
            'queues: 200 registry publishes leave the latest snapshot alone in one slot - latest-wins, no snapshot queue' )
          or diag "slot bytes $r->{slot_bytes} latest $r->{slot_latest} middle $r->{slot_middle}";
        ok( $r->{verdict_survived},
            'queues: a verdict queued before the registry flood still stands after it - verdicts never coalesce away' );
        ok( $r->{count_loud} && ( $r->{count_queued} // 999999 ) <= 1024,
            'queues: 5000 verdicts against a wedged parent end loud at a count bound of at most 1024 - never unbounded, never silently dropped' )
          or diag "queued $r->{count_queued}, loud $r->{count_loud}, error: $r->{count_error}";
        ok( $r->{first_standing},
            'queues: the first verdict queued still stands at the bound - the loud failure drops nothing already owed' );
        ok( $r->{bytes_loud} && ( $r->{bytes_queued} // 999_999_999 ) <= 33_554_432,
            'queues: about 75 MiB of verdict frames end loud at a byte bound of at most 32 MiB, count alone cannot green it' )
          or diag "bytes $r->{bytes_queued}, loud $r->{bytes_loud}, error: $r->{bytes_error}";
    }

    # The parent half, real pipes: a child that never reads its
    # stdin is the wedged companion; registry requests flood it.
    require Developer::Dashboard::GoRoutine;
    my $quiet = eval {
        Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', 'sleep 60' ],
            { stdin_pipe => 1, stdout_pipe => 1 } );
    };
    my $fake = bless {
        companion_pid => $quiet, generation => 1, spawn_token => 't' x 32,
        control_out => '', control_in => '', control_eof => 0, events => {},
        producer_map => {}, registry_request => 0, registry_reply => 0,
        running => 1, stopping => 0,
    }, 'Developer::Dashboard::WebSocket';
    my $flood_error = '';
    if ($quiet) {
        for ( 1 .. 20000 ) {
            my $ok = eval { $fake->_request_registry(0); 1 };
            if ( !$ok ) { $flood_error = $@; last }
            last if $fake->{control_eof};
        }
    }
    my $queued = length( $fake->{control_out} // '' );
    ok( $quiet && $queued <= 1_048_576,
        'queues: 20000 registry requests against a wedged companion queue at most 1 MiB in the parent - coalesced or capped, never unbounded' )
      or diag "queued $queued bytes, error: $flood_error";
    my $stop_ok = $quiet && eval { $fake->_send_control( { type => 'stop' } ); 1 };
    ok( $stop_ok && ( $fake->{control_out} // '' ) =~ /"type"\s*:\s*"stop"/,
        'queues: a stop frame after the request flood is accepted and stands queued - never lost to the flood' )
      or diag "stop error: $@";
    kill 9, $quiet if $quiet;
};

__END__

=head1 NAME

t/1240-issue595-liveness-status-queues.t - issue 595 Phase 1 seat (c): 549 liveness at the socket, true status pids, bounded control queues

=head1 PURPOSE

Pins the seat (c) half of Ryan's adjudication of the hostile read of the
595 companion. A non-default liveness_seconds and 0-disable are judged at
the socket with a raw client that chooses whether to pong: ping at about
the beat, silent eviction with 4001 inside the constructor bound and
never 45 by accident, an answering twin living past it, and no ping or
eviction at all for 0 across the window the production default would
have pinged in. /system/status in a real background serve must name
distinct web and companion pids that match the operating system census,
answer bounded with a registry flood standing unread, and read down
inside ten seconds after the companion is killed, the web still true and
usable with no self-recovery. producer_count reads zero after death,
never the stale snapshot, and start on a dead generation dies loud or
really serves. The control queues are bounded in count and in bytes with
a loud failure at the bound, registry snapshots coalesce latest-wins in
one slot, verdicts never drop, a stop frame survives a request flood, and
the 16 MiB frame maximum is named and enforced.

=head1 WHY IT EXISTS

The hostile read found liveness dropped at the hello, so 549 regressed
silently behind cells that judged 45 while naming 6; status carrying no
pids and believing a zombie up; producer_count stale after death; and
queues unbounded in both directions, which no outcome flood can see
because an unbounded queue passes it while it grows. Each cell here is
shaped so the fault as read reds it and a config echo, a substring, a
silent drop or a stale record cannot green it. The queue ceilings are
generous bounds, not a design: lower caps pass, higher need Ryan's word.

=head1 WHEN TO USE

Run it when the hello, timing knobs, liveness tick, status payload or
record, producer_count, or either control queue changes, and on every
595 proof leg. The 549 character registry ground beside it is t/1233 E3;
lifecycle death and stop verdicts are seat (a), frame driver and Windows
containment seat (b).

=head1 HOW TO USE

    prove -Ilib -Iblib/lib -Iblib/arch t/1240-issue595-liveness-status-queues.t

One fixture home, free loopback ports, real companions and one real
background serve, a raw ping-deciding client, and a child whose stdout
is a pipe nobody reads for the companion queue unit. Every wait is
bounded. The one named skip family is that child unit on Windows, with
its reason at the cells; there is no thread guard.

=head1 WHAT USES IT

The issue 595 workflow: Maya pins, a cross-pair tester attacks the delta,
Felix implements without changing tests, Maya hostile-reads, and the
proofs run it on every leg with the threadless Mac deciding. Nothing in
the product uses this file.

=head1 EXAMPLES

A companion that runs 45 whatever the constructor said reds the 6 second
eviction and the 0 ping cells in opposite directions. A status naming
the web pid twice reds distinctness; naming a pid the operating system
does not show on the realtime listener reds truth. A verdict queue that
silently sheds frames to fit its cap reds the loud half; one that grows
to 5000 frames reds the bound half.

=head1 EXPECTED STATE

At cf4e6cabb54d the recompose already carries liveness in the hello, so
the liveness cells may stand green as guards; the status pids, status
after death, stale producer_count, up-forever start and queue bound
cells are expected red for the reasons named in the hostile read. The
exact run stands in Maya's seat (c) record. At the finished
implementation all cells pass, threaded and threadless alike, with only
the named Windows queue-unit skips.

=cut
