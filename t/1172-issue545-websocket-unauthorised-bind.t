use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Select ();
use IO::Socket::INET ();
use MIME::Base64 qw(encode_base64);
use Test::More;
use Config ();
use Capture::Tiny qw(capture);
use JSON::PP ();
use Time::HiRes ();

plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::Platform qw(command_in_path_direct is_real_windows);
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::WebSocket;

# Issue 545, from the issue 537 hostile package, cases 72, 13
# and 20. The session gate follows the bind string, not the
# peer: start() sets wide_open only for the literal 0.0.0.0, and
# the gate is entered only when wide_open or the kind is cmd or
# attach. A specific non-loopback bind - a LAN or Tailscale
# address, exactly the address an operator would choose to
# reach the dashboard from another machine - therefore serves
# ws:collectors and every ws:collector:<name> log tail to any
# non-loopback peer with no session at all. The handshake is no
# barrier to a non-browser client: the Host header is
# client-chosen, and neither Origin nor Referer is required.
# The clients below do exactly that: they connect to the
# machine's own non-loopback address, name localhost in the
# Host header, and carry no cookie.
#
# Case 20 is the same gate seen over time: the session is read
# at subscribe time only, so a socket whose session is deleted
# at logout, or expires under it, keeps its standing command
# and its send channel for as long as the socket lives - and
# its standing streams keep delivering, which is pinned beside
# the send channel: a log tail established with a session must
# stop when the session ends, while a still-valid socket on
# the same producer keeps receiving, so the silence judged is
# revocation and never a dead collector.
#
# Case 13 is ruled (Ryan, 17 Dec 2026): whenever a
# forwarded-for header is present, a session is required,
# loopback peer or not. The header is never trusted as an
# identity - it only removes the exemption - so the session
# stays bound to the real peer. That ruling also stages case
# 20 on loopback: a forwarded-for socket holding a gated
# command must lose its send channel at logout and at expiry,
# on every leg, while the non-loopback shapes judge on the
# legs that can present a non-loopback peer.
#
# The contract these pins hold: a non-loopback peer needs a
# valid helper-login session for every subscription kind,
# whatever the bind address; a loopback peer keeps its standing
# exemption; and a session that ends ends the socket's power
# to feed a command.

# The machine's non-loopback interface address, or undef,
# through the t/1077 presentation mechanism: an address only
# counts when a listener on this machine can actually be
# reached at it within a few seconds, probed by a spawned
# helper so its timeout cannot hang this file.
sub lan_ip {
    my $s = IO::Socket::INET->new(
        PeerAddr => '192.0.2.1', PeerPort => 9, Proto => 'udp' );
    return undef if !$s;
    my $ip = $s->sockhost;
    return undef if !$ip || $ip eq '127.0.0.1' || $ip eq '0.0.0.0';
    my $listener = IO::Socket::INET->new(
        LocalAddr => '0.0.0.0', LocalPort => 0,
        Proto => 'tcp', Listen => 1, ReuseAddr => 1,
    );
    return undef if !$listener;
    my $port = $listener->sockport;
    require Developer::Dashboard::GoRoutine;
    my $probe = "use IO::Socket::INET (); my \$c = IO::Socket::INET->new( PeerAddr => '$ip', PeerPort => $port, Proto => 'tcp', Timeout => 3 ); exit( \$c ? 0 : 1 );";
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', $probe ], {} );
    my $deadline = time() + 8;
    my $exited;
    while ( time() < $deadline ) {
        if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) { $exited = 1; last }
        Time::HiRes::sleep(0.1);
    }
    if ( !$exited ) {
        Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
        close $listener;
        return undef;
    }
    my $status = Developer::Dashboard::GoRoutine::wait_process($pid);
    close $listener;
    return ( defined $status && $status == 0 ) ? $ip : undef;
}

my $LAN = lan_ip();
local $SIG{PIPE} = 'IGNORE';

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );


# The follower fixture text for a markers directory. The path
# is embedded in generated Perl as a single-quoted string, so
# backslashes and apostrophes in it are escaped first: a temp
# home under a user whose name carries an apostrophe, or any
# Windows path, must generate code that still stands.
sub hold_fixture_text {
    my ($markers) = @_;
    my $quoted = $markers;
    $quoted =~ s/([\\'])/\\$1/g;
    return "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n"
      . "my \$markers = '$quoted';\n"
      . "my \$tag = \$ARGV[0] // '';\n\$tag =~ s/[^A-Za-z0-9_-]//g;\n"
      . "open my \$m, '>', \$markers . '/started-' . \$tag or die \$!; print {\$m} \$\$; close \$m;\n"
      . "print \"ready \$tag\\n\" if \$tag !~ /^silent/;\n"
      . "for (1 .. 900) { last if -e \$markers . '/release-' . \$tag; select undef, undef, undef, 0.1; }\n"
      . "print \"done \$tag\\n\";\n";
}

# Fixtures: an echo command that answers its input, in the
# t/1061 shape, and a ticking collector, in the t/1051 shape.
my $skill_dir = $paths->skill_root('wsfixture');
make_path( File::Spec->catdir( $skill_dir, 'cli' ) );
{
    my $md = File::Spec->catfile( $skill_dir, 'SKILL.md' );
    open my $mfh, '>', $md or die "cannot write fixture skill: $!";
    print {$mfh} "# wsf\n";
    close $mfh;
    my $script = File::Spec->catfile( $skill_dir, 'cli', 'echo' );
    open my $fh, '>', $script or die "cannot write fixture command: $!";
    print {$fh} "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n"
      . "print 'args: ' . join(' ', \@ARGV) . \"\\n\";\n"
      . "while (my \$line = <STDIN>) { chomp \$line; print \"echo: \$line\\n\"; }\n";
    close $fh;
    chmod 0755, $script;
    # The follower fixtures: a command that marks its birth,
    # says ready unless its tag is silent, and holds until
    # released, so a silent replacement, a promoted one and a
    # refused declaration can each be staged by construction.
    # refusehold is its own copy because the declaration cell
    # removes the executable.
    my $markers = File::Spec->catdir( $home, 'follower-markers' );
    make_path($markers);
    for my $name (qw(hold refusehold)) {
        my $path = File::Spec->catfile( $skill_dir, 'cli', $name );
        open my $hfh, '>', $path or die "cannot write fixture $name: $!";
        print {$hfh} hold_fixture_text($markers);
        close $hfh;
        chmod 0755, $path;
    }
}

# The generated fixture under a path carrying an apostrophe
# (and, on Windows, backslashes): the same text the follower
# fixtures are written from, run for real with its release
# already standing, so an unescaped path reds here rather
# than on an operator's machine.
{
    my $quoted_home = File::Spec->catdir( $home, "o'brien" );
    my $quoted_markers = File::Spec->catdir( $quoted_home, 'markers' );
    make_path($quoted_markers);
    my $release = File::Spec->catfile( $quoted_markers, 'release-quoted' );
    open my $rfh, '>', $release or die "cannot write release: $!";
    close $rfh;
    my $fixture = File::Spec->catfile( $quoted_home, 'hold' );
    open my $ffh, '>', $fixture or die "cannot write quoted fixture: $!";
    print {$ffh} hold_fixture_text($quoted_markers);
    close $ffh;
    my ( $out, $err, $exit ) = capture { system( $^X, $fixture, 'quoted' ) };
    is( $exit, 0, 'issue 545: the follower fixture generated under an apostrophe path runs' )
      or diag "fixture stderr: $err";
    ok( -e File::Spec->catfile( $quoted_markers, 'started-quoted' )
          && ( $out // '' ) =~ /done quoted/,
        'issue 545: and marks its birth in that same apostrophe path' );
}

my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);
my @started_loops;
END { for my $name (@started_loops) { eval { $runner->stop_loop($name) } } }
my $job = {
    name     => 'ws.demo',
    command  => q{perl -e "print qq(tick ), time(), qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($job);
my $loop_pid;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    $loop_pid = $runner->start_loop($job);
}
push @started_loops, 'ws.demo' if $loop_pid;
ok( $loop_pid, 'premise: the fixture collector loop starts' );
Time::HiRes::sleep(2.4);

my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
{
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
}
sub cookie_for {
    my ($session) = @_;
    return 'dashboard_session=' . $session->{session_id};
}
my $lan_session = $LAN ? $sessions->create( username => 'ws-helper', remote_addr => $LAN ) : undef;
my $loopback_session =
  $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );

# Collect text frames for a window, reporting a close frame
# separately: a dropped socket and a refused verb are both
# honest endings for case 20, and the pins must tell either
# from silence.
sub collect {
    my ( $sock, $seconds ) = @_;
    my ( @texts, $closed );
    my $end = time() + $seconds;
    while ( time() < $end ) {
        my ( $opcode, $payload ) =
          Local::WebSocketProbe::ws_recv_frame( $sock, $end - time() );
        last if !defined $opcode;
        if ( $opcode == 8 ) { $closed = 1; last }
        push @texts, $payload if $opcode == 1;
    }
    return ( \@texts, $closed ? 1 : 0 );
}
sub joined { return join "\n", @{ $_[0] } }
sub is_refusal {
    my ($text) = @_;
    return ( $text =~ /refus/i && $text =~ /login|helper|session/i ) ? 1 : 0;
}

# A handshake carrying one extra header, for the forwarded-for
# cell: the shared probe sends no such header, and the pin must
# present the claim exactly as a spoofing client would.
sub handshake_with {
    my ( $port, $extra, $peer, $cookie ) = @_;
    $peer //= $LAN;
    my $sock = IO::Socket::INET->new(
        PeerAddr => $peer, PeerPort => $port, Proto => 'tcp', Timeout => 5 );
    return undef if !$sock;
    my $key = encode_base64( join( '', map { chr( int( rand(256) ) ) } 1 .. 16 ), '' );
    my @lines = (
        'GET / HTTP/1.1',
        "Host: localhost:$port",
        'Upgrade: websocket',
        'Connection: Upgrade',
        "Sec-WebSocket-Key: $key",
        'Sec-WebSocket-Version: 13',
        $extra,
        ( defined $cookie ? "Cookie: $cookie" : () ),
    );
    print {$sock} join( "\r\n", @lines ) . "\r\n\r\n";
    my $sel = IO::Select->new($sock);
    my $raw = '';
    my $end = time() + 5;
    while ( time() < $end && index( $raw, "\r\n\r\n" ) < 0 ) {
        if ( $sel->can_read(0.2) ) {
            my $chunk = '';
            my $n = sysread( $sock, $chunk, 4096 );
            last if !defined $n || $n == 0;
            $raw .= $chunk;
        }
    }
    return ( $sock, $raw );
}

# Stream revocation, judged the same way on every road: the
# ticking collector's lines carry their own epoch second, so a
# line born inside the revoked window can be told from one born
# before it. The revoked socket and a still-valid control stand
# on the same producer; data must flow to the revoked socket
# while its session stands, no line born in the window may
# reach it after the session ends (a dropped socket satisfies
# that, and the drain gives one producer pass to notice), and
# the control must receive a line born in the same window, so
# silence can never pass on a collector that stopped ticking.
sub _tick_times { return $_[0] =~ /tick (\d+)/g }
sub judge_stream_revocation {
    my (%a) = @_;
    my ( $case, $where ) = @a{qw(case where)};
    my $session = $sessions->create(
        username => 'ws-helper', remote_addr => $a{remote_addr},
        ( $case eq 'expiry' ? ( ttl_seconds => 14 ) : () ) );
    my $sock    = $a{connect}->($session);
    my $control = $a{control}->();
    Local::WebSocketProbe::ws_send_text( $sock,    'ws:collector:ws.demo' );
    Local::WebSocketProbe::ws_send_text( $control, 'ws:collector:ws.demo' );
    my ($before) = collect( $sock, 6 );
    like( joined($before), qr/tick \d+/,
        "premise: the log tail flows while the session stands, before $case ($where)" );
    if ( $case eq 'logout' ) {
        $sessions->delete( $session->{session_id} );
    }
    else {
        my $deadline = time() + 15;
        while ( time() < $deadline
            && $sessions->from_cookie( cookie_for($session),
                remote_addr => $a{remote_addr} ) )
        {
            Time::HiRes::sleep(0.25);
        }
    }
    ok( !$sessions->from_cookie( cookie_for($session),
            remote_addr => $a{remote_addr} ),
        "premise: the stream session stands gone after $case ($where)" );
    collect( $sock, 1.5 );
    my $window = time() + 1;
    my ( $after, $closed ) = collect( $sock, 5 );
    my @born = grep { $_ >= $window } _tick_times( joined($after) );
    ok( !@born,
        "issue 545: no log line born after $case reaches the revoked stream ($where)" )
      or diag "closed=$closed ticks born in the window: @born frames: " . joined($after);
    my ($cframes) = collect( $control, 2 );
    my @control_born = grep { $_ >= $window } _tick_times( joined($cframes) );
    ok( scalar @control_born,
        "control: a still-valid socket on the same producer receives lines born in the $case window ($where)" )
      or diag 'control frames: ' . joined($cframes);
    close $sock;
    close $control;
    return;
}

# --- Control: the loopback exemption stands ----------------
{
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '127.0.0.1', websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 );
    my $started = eval { $server->start; 1 };
    ok( $started, 'control: the loopback server starts' );
    my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($port);
    like( $status // '', qr/101/, 'control: the loopback handshake upgrades' );
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collector:ws.demo' );
    my ($frames) = collect( $sock, 4 );
    like( joined($frames), qr/tick \d+/,
        'control: a loopback peer without a session still streams a collector' );
    close $sock;

    # Case 13 as ruled: forwarded-for present, session required,
    # even from loopback. The header names a documentation-range
    # address; it is a claim, never an identity.
    my $xff = 'X-Forwarded-For: 203.0.113.7';
    {
        my ( $s2, $raw ) = handshake_with( $port, $xff, '127.0.0.1' );
        like( $raw // '', qr/101/,
            'premise: the loopback forwarded-for handshake upgrades' );
        Local::WebSocketProbe::ws_send_text( $s2, 'ws:collectors' );
        my ($f) = collect( $s2, 3 );
        my $text = joined($f);
        ok( is_refusal($text),
            'issue 545: forwarded-for without a session is refused on loopback, the login named' )
          or diag "frames: $text";
        unlike( $text, qr/"array"/,
            'issue 545: no snapshot reaches the sessionless forwarded-for peer' );
        close $s2;
    }
    {
        my ($s2) = handshake_with( $port, $xff, '127.0.0.1' );
        Local::WebSocketProbe::ws_send_text( $s2, 'ws:cmd@wsfixture.echo?xff=anon' );
        my ($f) = collect( $s2, 3 );
        my $text = joined($f);
        ok( is_refusal($text) && $text !~ /args:/,
            'issue 545: a forwarded-for command without a session is refused and never runs' )
          or diag "frames: $text";
        close $s2;
    }
    {
        my ($s2) = handshake_with( $port, $xff, '127.0.0.1',
            cookie_for($loopback_session) );
        Local::WebSocketProbe::ws_send_text( $s2, 'ws:collectors' );
        my ($f) = collect( $s2, 3 );
        like( joined($f), qr/"array"/,
            'control: forwarded-for with a valid peer-bound session still streams' );
        close $s2;
    }

    # Case 20 on loopback, through the forwarded-for gate:
    # logout, then expiry, under a standing gated command.
    for my $case (qw(logout expiry)) {
        my $session = $sessions->create(
            username => 'ws-helper', remote_addr => '127.0.0.1',
            ( $case eq 'expiry' ? ( ttl_seconds => 4 ) : () ) );
        my ($s2) = handshake_with( $port, $xff, '127.0.0.1',
            cookie_for($session) );
        my $id = "ws:cmd\@wsfixture.echo?xff=$case";
        Local::WebSocketProbe::ws_send_text( $s2, $id );
        my ($args) = collect( $s2, 6 );
        like( joined($args), qr/args: xff=$case/,
            "premise: the gated echo stands before $case (loopback forwarded-for)" );
        if ( $case eq 'logout' ) {
            Local::WebSocketProbe::ws_send_text( $s2, "send $id before-logout" );
            my ($before) = collect( $s2, 4 );
            like( joined($before), qr/echo: before-logout/,
                'premise: the send channel works while the session stands (loopback)' );
            $sessions->delete( $session->{session_id} );
        }
        else { Time::HiRes::sleep(5) }
        ok( !$sessions->from_cookie( cookie_for($session), remote_addr => '127.0.0.1' ),
            "premise: the session stands gone after $case (loopback)" );
        Local::WebSocketProbe::ws_send_text( $s2, "send $id after-$case" );
        my ( $after, $closed ) = collect( $s2, 4 );
        my $text = joined($after);
        unlike( $text, qr/echo: after-$case/,
            "issue 545: no input reaches the command after $case (loopback forwarded-for)" )
          or diag "frames: $text";
        ok( $closed || $text =~ /refus/i,
            "issue 545: the post-$case send is refused by name or the socket dropped (loopback)" )
          or diag "closed=$closed frames: $text";
        close $s2;
    }
    # Header names are case-insensitive: a lowercase or
    # mixed-case forwarded-for is the same header, and must not
    # walk around a gate spelled for one casing.
    {
        my ($s2) = handshake_with( $port, 'x-forwarded-for: 203.0.113.7',
            '127.0.0.1' );
        Local::WebSocketProbe::ws_send_text( $s2, 'ws:collectors' );
        my ($f) = collect( $s2, 3 );
        my $text = joined($f);
        ok( is_refusal($text),
            'issue 545: lowercase x-forwarded-for without a session is refused, the login named' )
          or diag "frames: $text";
        unlike( $text, qr/"array"/,
            'issue 545: no snapshot reaches the sessionless lowercase forwarded-for peer' );
        close $s2;
    }
    {
        my ($s2) = handshake_with( $port, 'X-fOrWaRdEd-FoR: 203.0.113.7',
            '127.0.0.1' );
        Local::WebSocketProbe::ws_send_text( $s2, 'ws:collectors' );
        my ($f) = collect( $s2, 3 );
        my $text = joined($f);
        ok( is_refusal($text) && $text !~ /"array"/,
            'issue 545: mixed-case forwarded-for without a session is refused with no snapshot' )
          or diag "frames: $text";
        close $s2;
    }
    {
        my ($s2) = handshake_with( $port, 'x-forwarded-for: 203.0.113.7',
            '127.0.0.1', cookie_for($loopback_session) );
        Local::WebSocketProbe::ws_send_text( $s2, 'ws:collectors' );
        my ($f) = collect( $s2, 3 );
        like( joined($f), qr/"array"/,
            'control: lowercase forwarded-for with a valid peer-bound session still streams' );
        close $s2;
    }

    # Case 20 streams on loopback: the log tail itself, not
    # only the send channel, ends with the session.
    for my $case (qw(logout expiry)) {
        judge_stream_revocation(
            case        => $case,
            where       => 'loopback forwarded-for',
            remote_addr => '127.0.0.1',
            connect     => sub {
                my ($session) = @_;
                my ($sock) = handshake_with( $port, $xff, '127.0.0.1',
                    cookie_for($session) );
                return $sock;
            },
            control => sub {
                my ($sock) = handshake_with( $port, $xff, '127.0.0.1',
                    cookie_for($loopback_session) );
                return $sock;
            },
        );
    }

    # CodeRabbit Major on PR 558: a pending runCommand that
    # follows a silent replacement. The server moves the held
    # subscription to the replacement run, no output promotes
    # the first call, and logout refuses only the replacement
    # identity - whose watch drops itself without failing the
    # follower, leaving a no-timeout call pending on an open
    # socket. Judged end to end, real server and real bridge,
    # so the pins hold behaviour and name no protocol field a
    # fix might add to tell a session-ended refusal from a
    # declaration refusal.
    # Node discovery, test-side: command_in_path_direct keeps
    # Windows PATHEXT (node.exe, never an extensionless namesake),
    # but off Windows Platform's resolver accepts the first
    # regular file, executable or not. Walk the directories here
    # and continue past a non-executable Unix candidate, so an
    # early A/node data file cannot hide the runnable B/node.
    # The product resolver's -f-only contract is wider than this
    # ticket and is named to Ryan, not changed from a test pass.
    my $find_runnable_node = sub {
        for my $dir ( File::Spec->path ) {
            next if !defined $dir || $dir eq '' || $dir eq '.';
            local $ENV{PATH} = $dir;
            my $candidate = command_in_path_direct('node');
            next if !$candidate;
            return $candidate if is_real_windows() || -x $candidate;
        }
        return undef;
    };
    SKIP: {
        skip 'executable-bit PATH shape is Unix only', 1 if is_real_windows();
        my $early = File::Spec->catdir( $home, 'node-early' );
        my $late  = File::Spec->catdir( $home, 'node-late' );
        make_path( $early, $late );
        for my $dir ( $early, $late ) {
            my $path = File::Spec->catfile( $dir, 'node' );
            open my $nfh, '>', $path or die "cannot write node candidate: $!";
            print {$nfh} "#!/bin/sh\nexit 0\n";
            close $nfh;
        }
        chmod 0644, File::Spec->catfile( $early, 'node' );
        chmod 0755, File::Spec->catfile( $late,  'node' );
        local $ENV{PATH} = join( $Config::Config{path_sep}, $early, $late );
        is( $find_runnable_node->(), File::Spec->catfile( $late, 'node' ),
            'issue 545: node discovery continues past a non-executable PATH candidate' );
    }
    SKIP: {
        my $node = $find_runnable_node->();
        skip 'node is not available: the replacement follower cells are not judged here', 16
          if !$node;
        my %scenarios;
        for my $name (qw(silent promoted declaration timeout
                         rollback1 rollback2 rollback3 rollback4 rollback5
                         spaced1 spaced2 spaced3 spaced4 spaced5)) {
            my $session = $sessions->create(
                username => 'ws-helper', remote_addr => '127.0.0.1' );
            $scenarios{$name} = {
                cookie      => cookie_for($session),
                sessionFile => File::Spec->catfile( $paths->sessions_root,
                    $session->{session_id} . '.json' ),
            };
        }
        my $cfg_file = File::Spec->catfile( $home, 'follower-driver.json' );
        {
            open my $cfh, '>', $cfg_file or die "cannot write driver config: $!";
            print {$cfh} JSON::PP->new->canonical->encode( {
                url     => "ws://127.0.0.1:$port",
                lib     => File::Spec->catfile( $Bin, '..', 'share', 'public', 'js', 'websocket.js' ),
                markers => File::Spec->catdir( $home, 'follower-markers' ),
                refuseFixture => File::Spec->catfile(
                    $paths->skill_root('wsfixture'), 'cli', 'refusehold' ),
                scenarios => \%scenarios,
            } );
            close $cfh;
        }
        my $driver = File::Spec->catfile( $Bin, 'lib', 'Local',
            'ws-session-follower-driver.js' );
        my ( $out, $err, $exit ) = capture { system( $node, $driver, $cfg_file ) };
        my %obs;
        for my $line ( split /\n/, $out // '' ) {
            next if $line !~ /^OBS (\{.*\})$/;
            my $decoded = eval { JSON::PP->new->decode($1) };
            $obs{ $decoded->{check} } = $decoded
              if $decoded && ref $decoded eq 'HASH' && $decoded->{check};
        }
        is( $exit, 0, 'premise: the follower driver exits clean' )
          or diag "driver stderr: $err";
        ok( $obs{done}, 'premise: the follower driver reached its final observation' );
        my $silent = $obs{silent_follower} || {};
        ok( $silent->{firstStood} && $silent->{secondStood}
              && $silent->{silent} && $silent->{ended},
            'premise: the silent replacement stood, said nothing, and the session ended' )
          or diag explain $silent;
        ok( $silent->{bRejected},
            'premise: the replacement call itself rejects when the session ends' )
          or diag explain $silent;
        ok( $silent->{aRejected}
              && ( $silent->{aRejected}{kind} // '' ) ne 'timeout',
            'issue 545: a pending call following a silent replacement rejects when the session ends, never pending for ever' )
          or diag explain $silent;
        my $promoted = $obs{promoted_follower} || {};
        ok( $promoted->{promoted} && $promoted->{ended},
            'premise: the loud replacement emitted output before the session ended' )
          or diag explain $promoted;
        ok( $promoted->{aRejected} && $promoted->{bRejected},
            'control: a promoted follower and its replacement both reject at logout' )
          or diag explain $promoted;
        my $decl = $obs{declaration_refusal} || {};
        ok( $decl->{bRejected},
            'control: an ordinary replacement declaration can be refused' )
          or diag explain $decl;
        ok( $decl->{aPendingAfterRefusal},
            'control: a declaration refusal is non-terminal for the call that stood' )
          or diag explain $decl;
        like( $decl->{aResolved} // '', qr/done firstref/,
            'control: the first call completes on its own run after the refused declaration' )
          or diag explain $decl;
        my $rollback = $obs{send_refusal_rollback} || {};
        ok( $rollback->{firstStood} && $rollback->{secondStood}
              && $rollback->{silent} && $rollback->{ended}
              && $rollback->{sendBeforeSweep},
            'premise: an accepted silent replacement drew a send refusal after logout, before the revocation sweep' )
          or diag explain $rollback;
        ok( $rollback->{bRejected},
            'premise: the replacement call itself rejects on that road' )
          or diag explain $rollback;
        ok( $rollback->{aRejected}
              && ( $rollback->{aRejected}{kind} // '' ) ne 'timeout',
            'issue 545: a send refusal does not roll back an accepted replacement or leave its follower pending' )
          or diag explain $rollback;
        my $spaced = $obs{spaced_identity} || {};
        ok( $spaced->{stood} && $spaced->{ended} && $spaced->{sent}
              && $spaced->{sendBeforeSweep}
              && defined $spaced->{refusalIdentity},
            'premise: a held command whose identity carries spaces drew an invalid-session send refusal before the sweep' )
          or diag explain $spaced;
        is( $spaced->{refusalIdentity}, $spaced->{full},
            'issue 545: the invalid-session send refusal is addressed to the held identity whole, spaces included, never its first token' );
        my $timeout = $obs{timeout_call} || {};
        is( ( $timeout->{aRejected} || {} )->{kind}, 'timeout',
            'control: a call carrying its own timeout still settles on it' )
          or diag explain $timeout;
    }
    eval { $server->stop };
}

# --- The specific non-loopback bind ------------------------
# Judged only where a non-loopback peer can truly be presented:
# the probe requires an actual handshake answer and a frame,
# as t/1051's dedicated block does, because a bare connect can
# succeed in an environment that never delivers a byte (this
# file's first run proved that). Elsewhere the cells skip by
# name - never a pass, never a premise failure.
SKIP: {
    skip 'a non-loopback peer could not be presented in this environment: no non-loopback address', 29
      if !$LAN;
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config,
    { host => $LAN, websocket_port => $port } );
my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 );
my $started = eval { $server->start; 1 };
my $start_error = $@;
my $presented = 0;
if ($started) {
    my ( $probe_sock, $probe_status ) = Local::WebSocketProbe::ws_handshake(
        $port, host => $LAN, host_header => "localhost:$port" );
    if ( $probe_sock && ( $probe_status // '' ) =~ /101/ ) {
        Local::WebSocketProbe::ws_send_text( $probe_sock, 'ws:collectors' );
        my ($op) = eval { Local::WebSocketProbe::ws_recv_frame( $probe_sock, 5 ) };
        $presented = defined $op ? 1 : 0;
    }
    close $probe_sock if $probe_sock;
}
if ( !$presented ) {
    eval { $server->stop };
    skip 'a non-loopback peer could not be presented in this environment: the handshake drew no answer or no frame', 29;
}
ok( $started, 'premise: the server starts on the specific non-loopback address' )
  or diag $start_error;

sub lan_conn {
    my (%opts) = @_;
    my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake(
        $port,
        host        => $LAN,
        host_header => "localhost:$port",
        %opts,
    );
    return ( $sock, $status );
}

# Case 72: the status stream, no session.
{
    my ( $sock, $status ) = lan_conn();
    like( $status // '', qr/101/,
        'premise: a non-browser client upgrades on a client-chosen Host, no cookie' );
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collectors' );
    my ($frames) = collect( $sock, 3 );
    my $text = joined($frames);
    ok( is_refusal($text),
        'issue 545: ws:collectors without a session on a specific non-loopback bind is refused, the login named' )
      or diag "frames: $text";
    unlike( $text, qr/"array"/,
        'issue 545: no collector snapshot reaches the sessionless non-loopback peer' );
    close $sock;
}

# Case 72: one collector's log tail, no session.
{
    my ($sock) = lan_conn();
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collector:ws.demo' );
    my ($frames) = collect( $sock, 3 );
    my $text = joined($frames);
    ok( is_refusal($text),
        'issue 545: a collector log tail without a session on a specific non-loopback bind is refused, the login named' )
      or diag "frames: $text";
    unlike( $text, qr/tick \d+/,
        'issue 545: no log line reaches the sessionless non-loopback peer' );
    close $sock;
}

# Case 13, the direction that needs no policy: a forwarded-for
# header claiming loopback buys nothing.
{
    my ( $sock, $raw ) = handshake_with( $port, 'X-Forwarded-For: 127.0.0.1' );
    like( $raw // '', qr/101/, 'premise: the spoofing handshake upgrades' );
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collectors' );
    my ($frames) = collect( $sock, 3 );
    my $text = joined($frames);
    ok( is_refusal($text) && $text !~ /"array"/,
        'issue 545: a forwarded-for header claiming loopback does not exempt a non-loopback peer' )
      or diag "frames: $text";
    close $sock;
}

# A session bound to another address is not a session here.
{
    my ($sock) = lan_conn( cookie => cookie_for($loopback_session) );
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collectors' );
    my ($frames) = collect( $sock, 3 );
    my $text = joined($frames);
    ok( is_refusal($text) && $text !~ /"array"/,
        'issue 545: a session bound to another address does not open the status stream' )
      or diag "frames: $text";
    close $sock;
}

# Controls on the same bind: commands were already gated, and
# a valid session still gets everything.
{
    my ($sock) = lan_conn();
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:cmd@wsfixture.echo?anon=1' );
    my ($frames) = collect( $sock, 3 );
    ok( is_refusal( joined($frames) ),
        'control: a command without a session stays refused on the specific bind' );
    close $sock;
}
{
    my ($sock) = lan_conn( cookie => cookie_for($lan_session) );
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collectors' );
    my ($frames) = collect( $sock, 3 );
    like( joined($frames), qr/"array"/,
        'control: a valid session still receives the collector snapshot' );
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collector:ws.demo' );
    my ($ticks) = collect( $sock, 5 );
    like( joined($ticks), qr/tick \d+/,
        'control: a valid session still streams the collector log tail' );
    close $sock;
}

# Case 20: logout under a standing socket. The session is
# deleted exactly as logout deletes it; the command the socket
# holds must take no further input from it.
{
    my $session = $sessions->create( username => 'ws-helper', remote_addr => $LAN );
    my ($sock) = lan_conn( cookie => cookie_for($session) );
    my $id = 'ws:cmd@wsfixture.echo?case=logout';
    Local::WebSocketProbe::ws_send_text( $sock, $id );
    my ($args) = collect( $sock, 6 );
    like( joined($args), qr/args: case=logout/,
        'premise: the gated echo command stands before logout' );
    Local::WebSocketProbe::ws_send_text( $sock, "send $id before-logout" );
    my ($before) = collect( $sock, 4 );
    like( joined($before), qr/echo: before-logout/,
        'premise: the send channel works while the session stands' );

    $sessions->delete( $session->{session_id} );
    ok( !$sessions->from_cookie( cookie_for($session), remote_addr => $LAN ),
        'premise: the session is gone from the store, as logout leaves it' );

    Local::WebSocketProbe::ws_send_text( $sock, "send $id after-logout" );
    my ( $after, $closed ) = collect( $sock, 4 );
    my $text = joined($after);
    unlike( $text, qr/echo: after-logout/,
        'issue 545: no input reaches the command after logout' )
      or diag "frames: $text";
    ok( $closed || is_refusal($text) || $text =~ /refus/i,
        'issue 545: the post-logout send is refused by name or the socket is dropped, never silence that looks like success' )
      or diag "closed=$closed frames: $text";
    close $sock;
}

# Case 20, expiry: the same socket, a session whose time runs
# out under it.
{
    my $session = $sessions->create(
        username    => 'ws-helper',
        remote_addr => $LAN,
        ttl_seconds => 2,
    );
    my ($sock) = lan_conn( cookie => cookie_for($session) );
    my $id = 'ws:cmd@wsfixture.echo?case=expiry';
    Local::WebSocketProbe::ws_send_text( $sock, $id );
    my ($args) = collect( $sock, 6 );
    like( joined($args), qr/args: case=expiry/,
        'premise: the gated echo command stands before expiry' );
    Time::HiRes::sleep(3);
    ok( !$sessions->from_cookie( cookie_for($session), remote_addr => $LAN ),
        'premise: the session stands expired in the store' );

    Local::WebSocketProbe::ws_send_text( $sock, "send $id after-expiry" );
    my ( $after, $closed ) = collect( $sock, 4 );
    my $text = joined($after);
    unlike( $text, qr/echo: after-expiry/,
        'issue 545: no input reaches the command after the session expires' )
      or diag "frames: $text";
    ok( $closed || is_refusal($text) || $text =~ /refus/i,
        'issue 545: the post-expiry send is refused by name or the socket is dropped' )
      or diag "closed=$closed frames: $text";
    close $sock;
}

# Case 20 streams on the specific bind: logout and expiry
# each end a standing log tail, the valid control beside it
# still receiving.
for my $case (qw(logout expiry)) {
    judge_stream_revocation(
        case        => $case,
        where       => 'specific non-loopback bind',
        remote_addr => $LAN,
        connect     => sub {
            my ($session) = @_;
            my ($sock) = lan_conn( cookie => cookie_for($session) );
            return $sock;
        },
        control => sub {
            my ($sock) = lan_conn( cookie => cookie_for($lan_session) );
            return $sock;
        },
    );
}

eval { $server->stop };
}
# Teardown, bounded and loud (Windows proof: every cell green,
# then a hang after done_testing while a survivor held prove's
# pipe). The loop and every child this file can name - the
# loop's recorded workers and the follower commands, whose
# markers carry their pids - are polled gone inside a bound.
# A survivor is named by pid and what it is, killed test-side
# so prove can end, and the assertion stands red: never a
# silent hang, and never a product fix hidden in a test. The
# echo producers carry no marker; their server is stopped
# above, and a survivor among them is the one shape this
# teardown cannot name - Windows judges that road.
{
    require Developer::Dashboard::GoRoutine;
    my $state = eval { $runner->loop_state('ws.demo') } || {};
    my %named;
    $named{$loop_pid} = 'the ws.demo collector loop' if $loop_pid;
    for my $pid ( @{ ref $state->{active_worker_pids} eq 'ARRAY'
            ? $state->{active_worker_pids} : [] } )
    {
        $named{$pid} = 'a ws.demo loop worker' if $pid =~ /^\d+$/;
    }
    my $markers = File::Spec->catdir( $home, 'follower-markers' );
    if ( opendir my $dh, $markers ) {
        for my $entry ( readdir $dh ) {
            next if $entry !~ /^started-(.+)$/;
            my $tag = $1;
            open my $fh, '<', File::Spec->catfile( $markers, $entry ) or next;
            my $pid = <$fh>;
            close $fh;
            $named{$pid} = "the follower command $tag"
              if defined $pid && $pid =~ /^\d+$/;
        }
        closedir $dh;
    }
    my $stop_error;
    if ($loop_pid) {
        eval { $runner->stop_loop('ws.demo'); 1 } or $stop_error = $@;
    }
    my $standing = sub {
        my ($pid) = @_;
        return 0 if eval { Developer::Dashboard::GoRoutine::process_exited($pid) };
        return eval { Developer::Dashboard::GoRoutine::process_running($pid) } ? 1 : 0;
    };
    my $deadline = time() + 15;
    my @survivors;
    while (1) {
        @survivors = grep { $standing->($_) } sort { $a <=> $b } keys %named;
        last if !@survivors || time() >= $deadline;
        Time::HiRes::sleep(0.25);
    }
    my @loop_survivors = grep { $loop_pid && $_ == $loop_pid } @survivors;
    my @child_survivors = grep { !$loop_pid || $_ != $loop_pid } @survivors;
    for my $pid (@survivors) {
        diag "teardown survivor: pid $pid is $named{$pid}"
          . ( $stop_error ? " (stop_loop said: $stop_error)" : '' );
        eval { Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' ) };
    }
    ok( !@loop_survivors,
        'teardown: the collector loop pid stands gone inside the bound' );
    ok( !@child_survivors,
        'teardown: no named loop worker or follower command holds the pipe' );
}

done_testing();

__END__

=head1 NAME

t/1172-issue545-websocket-unauthorised-bind.t - pins for issue 545: the WebSocket session gate follows the peer, not the bind string, and a session that ends ends the socket's power

=head1 PURPOSE

Pin that a non-loopback peer needs a valid helper-login session
for every subscription kind whatever the bind address - the
status stream and a collector log tail on a specific LAN or
Tailscale bind included - that a forwarded-for header claiming
loopback and a session bound to another address buy nothing,
that a loopback peer and a valid session keep everything they
have today, that a forwarded-for header requires a session in
any casing, and that logout or expiry under a standing socket
stops its input reaching the command it holds and stops its
standing log tail delivering, a still-valid socket on the same
producer receiving throughout, and that a pending command
call following a silent replacement rejects when the session
ends rather than pending for ever, a declaration refusal
staying non-terminal.

=head1 WHY IT EXISTS

The issue 537 hostile package found the gate keyed to the bind
string: wide_open is the literal 0.0.0.0 only, so the specific
non-loopback address an operator would actually choose served
collector status and log tails to any peer with no session, the
handshake Host being client-chosen. The same package found the
session read at subscribe time only, so revocation never
revoked the socket. Command gating was already pinned by
t/1051, t/1077 and t/1092; no test bound a specific
non-loopback address, and none ended a session under an open
socket.

=head1 WHEN TO USE

Run when changing WebSocket.pm's subscription gate, the
loopback exemption, session handling at the handshake, or the
send verb's authorisation.

=head1 HOW TO USE

 prove -Ilib -Iblib/lib -Iblib/arch t/1172-issue545-websocket-unauthorised-bind.t

The loopback and forwarded-for cells judge on every leg. The
non-loopback cells skip by name where the presentation probe -
an actual handshake answer and a frame - cannot present a
peer; a skip is never a pass, and the legs that can present
one judge the gate.

=head1 WHAT USES IT

The issue 545 branch proof runs it beside t/1044, t/1051,
t/1077 and t/1092. t/15-release-metadata.t judges this
documentation.

=head1 EXAMPLES

A client connects to the machine's own non-loopback address,
names localhost in the Host header, carries no cookie and
subscribes to ws:collector:ws.demo: the pin requires a refusal
naming the login and no tick line anywhere in the frames.

A gated echo command answers before-logout, the session is
deleted as logout deletes it, and the pin then requires that
after-logout is never echoed and the send is refused by name
or the socket dropped. A log tail on the ticking collector
flows while its session stands; after logout, and again after
expiry, no tick born in the revoked window may reach it, while
the valid control beside it receives those same ticks.

=cut
