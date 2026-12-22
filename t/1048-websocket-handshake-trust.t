use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use Test::More;
use Config ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

# Item 80, Hugo scan loop F1 part A: the handshake performs the web
# layer's own trust checks on every bind. The Host is validated
# through Auth's trust semantics (a loopback literal, the localhost
# family, or a configured local alias), and a cross-site Origin or
# Referer is refused at the handshake - a WebSocket is not
# same-origin-bound, so without these checks any page in the user's
# browser could open a socket to the loopback listener.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

my $port = Local::WebSocketProbe::free_port();
# Issue 729: the dashboard page is served on the web port, never
# by this listener, so own Origins name the distinct serving port.
delete $ENV{DEVELOPER_DASHBOARD_WEB_PORT};
my $serving;
for my $try ( 1 .. 200 ) {
    my $c = Local::WebSocketProbe::free_port();
    next if $c == $port;
    $serving = $c; last;
}
BAIL_OUT('no distinct serving port in 200 tries') if !$serving;
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port, port => $serving } );
my $server  = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
my $started = $server && eval { $server->start; 1 };
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'the server starts for the handshake trust checks' );
}

SKIP: {
    BAIL_OUT('websocket server did not start') if !$started && $Config::Config{useithreads};
    skip 'this perl is built without interpreter threads', 10 if !$started;

    my ( $ctl, $ctl_status ) = Local::WebSocketProbe::ws_handshake($port);
    ok( $ctl && $ctl_status && $ctl_status =~ /101/,
        'control: a plain handshake with the loopback Host is upgraded' );
    close $ctl if $ctl;

    my ( $lh, $lh_status ) =
      Local::WebSocketProbe::ws_handshake( $port, host_header => "localhost:$port" );
    ok( $lh && $lh_status && $lh_status =~ /101/,
        'a localhost Host is a trusted local alias and is upgraded' );
    close $lh if $lh;

    my ( $bad_host, $bad_host_status ) =
      Local::WebSocketProbe::ws_handshake( $port, host_header => 'evil.example.com' );
    ok( $bad_host_status && $bad_host_status !~ /101/,
        'a foreign Host is refused at the handshake, not upgraded' );
    ok( $bad_host && Local::WebSocketProbe::ws_socket_closed( $bad_host, 3 ),
        'the foreign-Host connection is closed after the refusal' );
    close $bad_host if $bad_host;

    my ( $xo, $xo_status ) = Local::WebSocketProbe::ws_handshake(
        $port,
        origin => 'https://evil.example.com',
    );
    ok( $xo_status && $xo_status !~ /101/,
        'a cross-site Origin is refused at the handshake, not upgraded' );
    ok( $xo && Local::WebSocketProbe::ws_socket_closed( $xo, 3 ),
        'the cross-site Origin connection is closed after the refusal' );
    close $xo if $xo;

    my ( $xr, $xr_status ) = Local::WebSocketProbe::ws_handshake(
        $port,
        referer => 'https://evil.example.com/some/page',
    );
    ok( $xr_status && $xr_status !~ /101/,
        'a cross-site Referer with no Origin is refused at the handshake' );
    ok( $xr && Local::WebSocketProbe::ws_socket_closed( $xr, 3 ),
        'the cross-site Referer connection is closed after the refusal' );
    close $xr if $xr;

    my ( $so, $so_status ) = Local::WebSocketProbe::ws_handshake(
        $port,
        origin => "http://127.0.0.1:$serving",
    );
    ok( $so && $so_status && $so_status =~ /101/,
        'an Origin naming this dashboard itself is upgraded' );
    close $so if $so;

    my ( $alias, $alias_status ) = Local::WebSocketProbe::ws_handshake(
        $port,
        origin => "http://localhost:$serving",
    );
    ok( $alias && $alias_status && $alias_status =~ /101/,
        'an Origin naming the localhost alias of the loopback Host is upgraded' );
    close $alias if $alias;
}
eval { $server->stop } if $server;

done_testing();

__END__

=head1 NAME

t/1048-websocket-handshake-trust.t - pins for the WebSocket handshake trust checks (Hugo scan loop F1 part A)

=head1 PURPOSE

Prove that the WebSocket handshake validates the Host against the
actual WebSocket listener port and validates browser Origin or Referer
against the dashboard serving port. The fixture uses distinct serving
and listener ports so the test detects accidental port-blind trust.

=head1 WHY IT EXISTS

Hugo's last-minute scan of PR 200 found that the handshake accepted
any request carrying a key and an Upgrade header, never read the Host
header and had no Origin handling at all. A WebSocket connection is
not same-origin-bound, so any page open in the user's browser could
open ws://127.0.0.1:7531 against the default loopback bind and reach
the subscription router with no credential and no trust check - the
web layer's Host trust check and cross-site Origin/Referer check were
simply not performed by the new listener. These pins hold the
handshake contract. A supplied Host must be a trusted local name, and
an explicit Host port must match the WebSocket listener. Browser
Origin and Referer sources must use a trusted local name and the
effective port on which the dashboard is served. The serving port is
distinct from the WebSocket listener port, including when the page is
served through the SSL front proxy. A missing or empty Host skips only
Host validation; browser source validation still runs. Requests with
neither Origin nor Referer retain the non-browser client shape.
Duplicate Host, Origin or Referer headers are refused so a later
trusted value cannot hide an earlier authority.

=head1 WHEN TO USE

Run with the item 80 pin set whenever WebSocket.pm's handshake
handling, the serving-port handoff, or the shared source-authority
parsing changes.

=head1 HOW TO USE

prove -j 10 -Iblib/lib -Iblib/arch -lv t/1048-websocket-handshake-trust.t

=head1 WHAT USES IT

Nothing imports this file; it is a test. It uses
Local::WebSocketProbe for the fixture home and the raw handshake
shapes.

=head1 EXAMPLES

The refusal cases send a foreign Host, a cross-site Origin and a
cross-site Referer and assert the answer is not a 101 upgrade and the
connection closes. Controls cover the loopback Host, localhost Host,
dashboard Origin, and localhost alias Origin at the actual serving
port. Origin and Referer checks are independent of the Host header;
each authority header must occur at most once.

=head1 EXPECTED STATE

Against code without the trust checks the foreign Host and cross-site
source cases upgrade and fail their assertions. A trusted local source
on a port other than the serving port must also be refused by the
ticket-specific t/1262 test. With the checks and explicit serving-port
handoff, every assertion in this file passes.

=cut
