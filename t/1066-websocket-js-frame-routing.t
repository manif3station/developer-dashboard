use strict;
use warnings;

# NAME: websocket-js-frame-routing - item 87 acceptance pins,
# client half: per-identity routing in the served bridge.
#
# PURPOSE: Pin the bridge half of the frame contract. Driven
# through the served /js/websocket.js in Node over a
# cookie-presenting socket transport (the t/1062 pattern),
# one connection holding two command subscriptions delivers
# each producer's frames only to that producer's handler,
# unwrapped to the producer's own text; and a subscription
# refusal is delivered only to the handlers of the identity
# it answers, not to every live handler.
#
# WHY IT EXISTS: In 6.44 the library delivers every non-JSON
# text frame to every live command subscription, and every
# refusal to every live handler, because command frames carry
# no identity. Reproduced live against the 6.44 release: two
# handlers each received both producers' complete output.
# The server half of the contract (the envelope on the wire)
# is pinned in t/1065.
#
# WHEN TO USE: Run when the bridge routing, the frame shape
# or the refusal delivery changes.
#
# HOW TO USE: prove -Ilib t/1066-websocket-js-frame-routing.t
#
# WHAT USES IT: The item 87 TDD branch and the AMD64 proof
# over it.
#
# EXAMPLES: The driver subscribes ws:cmd@wsroute.aaa and
# ws:cmd@wsroute.bbb on one socket; phase 1 tallies each
# handler's frames by producer, phase 2 (no session) tallies
# each handler's refusals and the identity each one names.
# Phase 2 is presented from a non-loopback peer on a wide
# bind (the item 96 re-pin): since the loopback session
# ruling a loopback peer is exempt from the session gate, so
# only a non-loopback presentation can draw the refusal; the
# phase skips by name where the environment cannot present
# one.
#
# EXPECTED STATE: Red at the item 85 head: phase 1 handlers
# each receive both producers' lines, and phase 2 handlers
# each receive both refusals unnamed. On the implemented
# head every assertion passes. On a machine with no node
# binary the driver block skips, naming node.

use Capture::Tiny qw(capture);
use File::Path qw(make_path);
use IO::Socket::INET;
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;
use Config ();
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Platform qw(command_in_path);
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::WebSocket;

$SIG{PIPE} = 'IGNORE';

my $JSON = JSON::PP->new->allow_nonref;

# The machine's non-loopback interface address, when one can
# be derived and a throwaway connection to it completes (the
# t/1077 mechanism): phase 2's presentation address.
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

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh;
}

my $skill_dir = $paths->skill_root('wsroute');
make_path( File::Spec->catdir( $skill_dir, 'cli' ) );
_write( File::Spec->catfile( $skill_dir, 'SKILL.md' ), "# wsr\n" );
for my $cmd ( [ 'aaa', 'AAA' ], [ 'bbb', 'BBB' ] ) {
    my ( $name, $tag ) = @$cmd;
    _write( File::Spec->catfile( $skill_dir, 'cli', $name ),
            "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n"
          . "my \$n = 0;\nwhile (1) { \$n++; print \"$tag line \$n\\n\"; select(undef, undef, undef, 0.3); }\n" );
    chmod 0755, File::Spec->catfile( $skill_dir, 'cli', $name );
}

my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);
my $job = {
    name      => 'indrun',
    command   => q{perl -e "print qq(indrun tick ), time(), qq(\n)"},
    cwd       => 'home',
    interval  => 1,
    indicator => { name => 'indrun', icon => 'I', priority => 1 },
};
$store->write_job($job);
my @started_loops;
END { for my $name (@started_loops) { eval { $runner->stop_loop($name) } } }
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    $runner->start_loop($job);
    push @started_loops, 'indrun';
}
Time::HiRes::sleep(2.4);

my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user( username => 'ws-helper', password => 'ws-helper-password', role => 'helper' );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $session  = $sessions->create( username => 'ws-helper', role => 'helper', remote_addr => '127.0.0.1' );
my $cookie   = 'dashboard_session=' . $session->{session_id};

my $pages = Developer::Dashboard::PageStore->new( paths => $paths );
my $app   = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => $config,
    pages    => $pages,
    prompt   => Developer::Dashboard::Prompt->new(
        paths      => $paths,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => $sessions,
);
my $response = $app->handle(
    path => '/js/websocket.js', query => '', remote_addr => '127.0.0.1',
    headers => { host => '127.0.0.1:7890' } );
my ( $rstatus, undef, $rbody ) = $response ? @$response : ();
my $served = ( $rstatus // 0 ) == 200 && ( $rbody // '' ) =~ /D2WS/;
ok( $served, 'setup: the bridge library is served at /js/websocket.js' );

SKIP: {
    skip 'the library was not served, so the driver cannot run', 13 if !$served;
    BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');
    skip 'node is not available on this machine', 13 if !command_in_path('node');
    skip 'timeout is not available on this machine', 13 if !command_in_path('timeout');
    skip 'this perl is built without interpreter threads', 13 if !$Config::Config{useithreads};

    my $dir = tempdir( CLEANUP => 1 );
    _write( File::Spec->catfile( $dir, 'websocket.js' ), $rbody );
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 30 );
    $server->start;

    # Phase 2's presentation (the item 96 re-pin): since the
    # loopback session ruling, a sessionless command
    # subscription is refused only for a non-loopback peer, so
    # the driver's refusal phase runs against a wide-bind
    # server through the machine's non-loopback interface
    # address, its handshake Host header naming the loopback
    # alias as a local page would send it - the peer the gate
    # decides on is the kernel-presented address, never the
    # header. The presentation is probed before the driver
    # runs: a handshake to the wide server at that address
    # whose subscription draws any frame proves the exchange
    # can be carried here; where it cannot, phase 2's two
    # assertions skip by name below.
    my $LAN = lan_ip();
    my $wide_port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '0.0.0.0', websocket_port => $wide_port } );
    my $wide = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 );
    my $wide_started = $wide && eval { $wide->start; 1 };
    my $presented = 0;
    if ( $LAN && $wide_started ) {
        my ( $probe_sock, undef ) = Local::WebSocketProbe::ws_handshake(
            $wide_port, host => $LAN, host_header => "127.0.0.1:$wide_port" );
        if ($probe_sock) {
            eval { Local::WebSocketProbe::ws_send_text( $probe_sock, 'ws:cmd@wsroute.aaa' ) };
            my ( undef, $frame ) =
              eval { Local::WebSocketProbe::ws_recv_frame( $probe_sock, 5 ) };
            $presented = 1 if defined $frame;
            close $probe_sock;
        }
    }
    my @phase2_args = $presented
      ? ( "ws://$LAN:$wide_port/ws", "127.0.0.1:$wide_port" )
      : ();

    my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-routing-driver.js' );
    my $libfile = File::Spec->catfile( $dir, 'websocket.js' );
    my ($out) = capture {
        system( 'timeout', '90', 'node', $driver, "ws://127.0.0.1:$port/ws", $libfile, $cookie, @phase2_args );
    };
    $server->stop;
    eval { $wide->stop } if $wide_started;

    my %obs;
    for my $line ( split /\n/, $out // '' ) {
        next if $line !~ /^OBS (\S+) (\{.*\})$/;
        my $obj = eval { $JSON->decode($2) };
        $obs{$1} = $obj if $obj;
    }
    my $p1a = $obs{phase1A} || {};
    my $p1b = $obs{phase1B} || {};
    ok( ( $p1a->{own} // 0 ) >= 3, 'routing: the aaa handler receives its own producer lines' );
    ok( ( $p1a->{other} // 99 ) == 0, 'routing: the aaa handler receives none of the bbb producer lines' );
    ok( ( $p1b->{own} // 0 ) >= 3, 'routing: the bbb handler receives its own producer lines' );
    ok( ( $p1b->{other} // 99 ) == 0, 'routing: the bbb handler receives none of the aaa producer lines' );
    my $p2a = $obs{phase2A} || {};
    my $p2b = $obs{phase2B} || {};
    my $p2presented = $presented
      && $obs{phase2Present} && $obs{phase2Present}{presented};
  SKIP: {
        skip 'a non-loopback peer could not be presented in this environment', 2
          if !$p2presented;
        ok( ( $p2a->{refusals} // 0 ) == 1 && ( $p2a->{named} && $p2a->{named}[0] eq 'ws:cmd@wsroute.aaa' ),
            'refusal routing: the aaa handler receives only the refusal answering aaa, naming it' );
        ok( ( $p2b->{refusals} // 0 ) == 1 && ( $p2b->{named} && $p2b->{named}[0] eq 'ws:cmd@wsroute.bbb' ),
            'refusal routing: the bbb handler receives only the refusal answering bbb, naming it' );
    }
    my $mix = $obs{phase1Mix} || {};
    ok( ( $mix->{colSnaps} // 0 ) >= 1, 'mixed kinds: the collectors handler receives the snapshot payload' );
    ok( ( $mix->{colLeaks} // 99 ) == 0, 'mixed kinds: the collectors handler receives no command lines' );
    ok( ( $mix->{cmdLines} // 0 ) >= 3, 'mixed kinds: the command handler receives its lines beside the snapshot stream' );
    ok( ( $mix->{cmdLeaks} // 99 ) == 0, 'mixed kinds: the command handler receives no snapshot payloads' );
    my $p3 = $obs{phase3} || {};
    ok( ( $p3->{refusalsBefore} // 0 ) == 1, 'not-live: the refused identity draws its refusal before the drop' );
    ok( ( $p3->{refusalsAfter} // 99 ) == 1,
        'not-live: after the reconnect the refused identity is not re-sent - no second refusal' );
    ok( ( $p3->{linesAfter} // 0 ) > ( $p3->{linesBefore} // 0 ),
        'not-live: the live identity is re-sent on reconnect and keeps streaming' );
}

done_testing();

__END__

=head1 NAME

websocket-js-frame-routing - item 87 acceptance pins, client half

=head1 PURPOSE

Pin per-identity routing in the served bridge: two command
subscriptions on one socket each receive only their own
producer's frames, unwrapped, and a refusal reaches only
the handlers of the identity it answers. The refusal phase
is presented from a non-loopback peer on a wide bind (the
item 96 re-pin): since the loopback session ruling a
loopback peer is exempt from the session gate, so only a
non-loopback presentation can draw the refusal.

=head1 WHY IT EXISTS

In 6.44 the library delivers every command text frame to
every command handler and every refusal to every handler,
because the frames carry no identity. Reproduced live
against the 6.44 release.

=head1 WHEN TO USE

Run when the bridge routing, the frame shape or the refusal
delivery changes.

=head1 HOW TO USE

prove -Ilib t/1066-websocket-js-frame-routing.t

=head1 WHAT USES IT

The item 87 TDD branch and the AMD64 proof over it. The
server half of the contract is pinned in t/1065.

=head1 EXAMPLES

The Node driver subscribes ws:cmd@wsroute.aaa and
ws:cmd@wsroute.bbb on one socket through the served library
and tallies each handler's frames and refusals.

=head1 EXPECTED STATE

Red at the item 85 head on the isolation and refusal-routing
assertions; green whole on the implemented head. The driver
block skips, naming node, on a machine with no node binary.

=cut
