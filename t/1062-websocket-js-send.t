use strict;
use warnings;

# NAME: websocket-js-send - item 85 acceptance pin I5.
#
# PURPOSE: Pin D2WS.send through the served library: the Node
# harness loads the real /js/websocket.js over a browser-shaped
# transport that presents the fixture session cookie (a browser
# sends its cookies automatically; Node's WebSocket cannot set
# handshake headers, so the driver speaks RFC 6455 itself - see
# t/lib/Local/ws-send-driver.js), subscribes an echo command,
# sends a payload with D2WS.send, and reads its own payload back
# on the stream.
#
# WHY IT EXISTS: I5 is the bridge half of the send contract; the
# wire and server halves are pinned in t/1061. The library's own
# code runs unmodified - only the transport is harness-made.
#
# WHEN TO USE: Run when the bridge send path or its frame shape
# changes.
#
# HOW TO USE: prove -Ilib t/1062-websocket-js-send.t
#
# WHAT USES IT: The item 85 TDD branch
# (test/item85-ws-send-input) and the AMD64 proof over it.
#
# EXAMPLES: The driver subscribes ws:cmd@wsfixture.echo and,
# once the producer streams, calls D2WS.send with "hello via
# bridge", expecting "echo: hello via bridge" back.
#
# EXPECTED STATE: On the implemented head the round-trip
# passes whole. On a machine with no node binary on PATH the
# round-trip test skips, naming node, rather than failing.

use Capture::Tiny qw(capture);
use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Platform qw(command_in_path);
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::WebSocket;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

my $skill_dir = $paths->skill_root('wsfixture');
make_path( File::Spec->catdir( $skill_dir, 'cli' ) );
_write( File::Spec->catfile( $skill_dir, 'SKILL.md' ), "# wsf\n" );
_write( File::Spec->catfile( $skill_dir, 'cli', 'echo' ),
        "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n"
      . "print 'args: ' . join(' ', \@ARGV) . \"\\n\";\n"
      . "while (my \$line = <STDIN>) { chomp \$line; print \"echo: \$line\\n\"; }\n" );
chmod 0755, File::Spec->catfile( $skill_dir, 'cli', 'echo' );

my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $session  = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
my $cookie   = 'dashboard_session=' . $session->{session_id};

my $app = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => $config,
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
    prompt   => Developer::Dashboard::Prompt->new(
        paths => $paths,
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
ok( $served, 'I5 setup: the bridge library is served at /js/websocket.js' );

if ($served) {
  SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    my $dir = tempdir( CLEANUP => 1 );
    _write( File::Spec->catfile( $dir, 'websocket.js' ), $rbody );
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 30 );
    $server->start;
    my $identity = 'ws:cmd@wsfixture.echo';
    my $driver   = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-send-driver.js' );
    my $libfile  = File::Spec->catfile( $dir, 'websocket.js' );
  SKIP: {
        BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');
        skip 'node is not available on this machine', 1 if !command_in_path('node');
        skip 'timeout is not available on this machine', 1 if !command_in_path('timeout');
        my ($out) = capture {
            system( 'timeout', '60', 'node', $driver, "ws://127.0.0.1:$port/ws", $libfile, $cookie, $identity );
        };
        like( $out, qr/^OBS roundTrip true$/m,
            'I5: D2WS.send round-trips a payload through the library against the real server' );
    }
    $server->stop;
  }
}
else {
    ok( 0, 'I5: D2WS.send round-trips a payload through the library against the real server' );
}

done_testing();

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh;
}

__END__

=head1 NAME

websocket-js-send - item 85 acceptance pin I5

=head1 PURPOSE

Pin D2WS.send through the served library against the real
server, in a Node harness whose transport presents the session
cookie the way a browser would.

=head1 WHY IT EXISTS

The bridge half of the send contract needs a behaviour run, not
a source read; the harness keeps the library code unmodified.

=head1 WHEN TO USE

When the bridge send path or its frame shape changes.

=head1 HOW TO USE

prove -Ilib t/1062-websocket-js-send.t

=head1 WHAT USES IT

The item 85 TDD branch and the AMD64 proof over it.

=head1 EXAMPLES

The driver subscribes the echo command through the library and
reads its own D2WS.send payload back on the stream.

=head1 EXPECTED STATE

Red at the TDD base on the serving assertion; the round-trip
passes on the implemented head.

=cut
