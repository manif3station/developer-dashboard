use strict;
use warnings;

use Config ();
use File::Spec;
use FindBin qw($Bin);
use IO::Socket::INET ();
use Test::More;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

# Item 80, AC2 and AC3: the websocket port as a web setting read through
# Config.pm, and the web's security shape (loopback by default, helper
# login required before any subscription under a 0.0.0.0 bind).

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;

# The two parts of a frame envelope, or the sentinel pair. Item 87:
# a refusal travels in an envelope naming the identity it answers,
# its payload naming the cause.
sub envelope_parts {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( undef, '__NOT_AN_ENVELOPE__' )
      if !$env || ref $env ne 'HASH' || !exists $env->{identity};
    return ( $env->{identity},
        defined $env->{payload} && !ref $env->{payload} ? $env->{payload} : '__NOT_A_TEXT_PAYLOAD__' );
}

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

# AC2, the setting itself: absent from config.json, web_settings reports
# the default 7531; set, it reports the set value. Both reads go through
# Config.pm's web settings, the only sanctioned read.
my $CHOSEN_PORT;
{
    my $settings = $config->web_settings;
    is( $settings->{websocket_port} // 'unset', 7531,
        'no websocket port in config.json means web_settings reports 7531' );
    $CHOSEN_PORT = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $CHOSEN_PORT } );
    my $moved = $config->web_settings;
    is( $moved->{websocket_port} // 'unset', $CHOSEN_PORT,
        'a set websocket port is reported by web_settings' );
}

# AC2, the listener follows the setting: with the port set to a free
# port, the server binds exactly that port.
{
    my $chosen = $CHOSEN_PORT;
    my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
    my $started = $server && eval { $server->start; 1 };
    my ( $sock, $status );
    SKIP: {
        skip 'this perl is built without interpreter threads', 3
          if !$Config::Config{useithreads};
        ok( $started, 'the server starts with a configured port' );
        is( $server ? $server->port : undef, $chosen, 'the server reports the configured port' );
        ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($chosen);
        ok( $sock && $status && $status =~ /101/, 'the listener answers on the configured port' );
    }
    close $sock if $sock;
    eval { $server->stop } if $server;
}

# AC2, the default: with no port set anywhere, the server binds 7531.
# 7531 is box-wide, and the Mac proof box is shared: another test
# or a standing serve may hold it when this block runs. A foreign
# listener is never killed or adopted here. The block waits a
# bounded thirty seconds for the port to come free, skips by name
# when a foreign listener still holds it, and judges every other
# start failure as the failure it is - the old shape skipped on
# any failed start, so a real fault and a busy neighbour read the
# same.
{
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => undef } );
    my $host = $config->web_settings->{host} // '127.0.0.1';
    my ( $server, $started, $start_error, $occupied );
    my $deadline = Time::HiRes::time() + 30;
    while ( $LOADED && $Config::Config{useithreads} ) {
        my $probe = IO::Socket::INET->new(
            LocalAddr => $host,
            LocalPort => 7531,
            Listen    => 1,
            Proto     => 'tcp',
            ReuseAddr => 1,
        );
        if ($probe) {
            close $probe;
            $occupied = 0;
            $server = Developer::Dashboard::WebSocket->new( paths => $paths );
            $started = eval { $server->start; 1 };
            $start_error = $started ? '' : ( $@ // 'unknown start failure' );
            last if $started;
            # A neighbour can take the port between the probe and
            # the bind; that one error re-enters the wait, and no
            # other failure does.
            last if $start_error !~ /Unable to bind the websocket listener on \Q$host\E:7531:/;
            $occupied = $start_error;
            $occupied =~ s/\s+/ /g;
        }
        else {
            $occupied = "bind probe on $host:7531 refused: $!";
        }
        last if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep(0.25);
    }
    SKIP: {
        skip 'this perl is built without interpreter threads', 2
          if !$Config::Config{useithreads};
        skip "a foreign listener holds $host:7531 on this shared box ($occupied)", 2
          if $occupied;
        is( $started && $server ? $server->port : undef, 7531,
            'with no port set the server binds 7531' )
          or diag "default-port start failed with the port free: $start_error";
        my ( $sock, $status ) =
          $started ? Local::WebSocketProbe::ws_handshake(7531) : ( undef, undef );
        ok( $sock && $status && $status =~ /101/, 'the listener answers on 7531' );
        close $sock if $sock;
    }
    eval { $server->stop } if $server;
}

# AC3: the default bind is loopback, as the web settings report it.
{
    my $settings = $config->web_settings;
    is( $settings->{host} // '', '127.0.0.1', 'the web host setting defaults to 127.0.0.1' );
}

# AC3: under a 0.0.0.0 bind the helper login gates subscriptions. The
# fixture creates a helper user and a real helper session through the
# product's own Auth and SessionStore; the handshake carries the session
# the way the web receives it, as the dashboard_session cookie.
{
    my $wide_port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '0.0.0.0', websocket_port => $wide_port } );
    my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
    my $started = $server && eval { $server->start; 1 };
    SKIP: {
        skip 'this perl is built without interpreter threads', 1
          if !$Config::Config{useithreads};
        ok( $started, 'the server starts under a 0.0.0.0 bind' );
    }

    SKIP: {
        skip 'server did not start for the security checks', 5 if !$started;

        my ( $anon, undef ) = Local::WebSocketProbe::ws_handshake($wide_port);
        Local::WebSocketProbe::ws_send_text( $anon, 'ws:collector:anything' ) if $anon;
        my ( undef, $anon_payload ) =
          $anon ? Local::WebSocketProbe::ws_recv_frame( $anon, 5 ) : ( undef, undef );
        my ( $anon_identity, $anon_cause ) = envelope_parts($anon_payload);
        is( $anon_identity // '', 'ws:collector:anything',
            'under 0.0.0.0 the login refusal envelope names the identity it answers' );
        like( $anon_cause, qr/refus|login|helper|auth/i,
            'under 0.0.0.0 a subscription without the helper login is refused, naming the cause' );
        close $anon if $anon;

        require Developer::Dashboard::Auth;
        require Developer::Dashboard::FileRegistry;
        require Developer::Dashboard::SessionStore;
        my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
        my $auth  = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
        $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
        my $store = Developer::Dashboard::SessionStore->new( paths => $paths );
        my $session = $store->create(
            username    => 'ws-helper',
            remote_addr => '127.0.0.1',
        );
        my $cookie = 'dashboard_session=' . $session->{session_id};
        my ( $logged, undef ) =
          Local::WebSocketProbe::ws_handshake( $wide_port, cookie => $cookie );
        Local::WebSocketProbe::ws_send_text( $logged, 'ws:collector:anything' ) if $logged;
        my ( undef, $payload ) =
          $logged ? Local::WebSocketProbe::ws_recv_frame( $logged, 5 ) : ( undef, undef );
        my ( $identity, $cause ) = envelope_parts($payload);
        is( $identity // '', 'ws:collector:anything',
            'with the helper login the answer envelope names the identity it answers' );
        like( $cause, qr/anything/,
            'with the helper login the subscription is answered on its merits (the refusal, if any, names the collector, not the login)' );
        unlike( $cause, qr/login|helper/i,
            'with the helper login there is no login refusal' );
        close $logged if $logged;
    }
    eval { $server->stop } if $server;
}

done_testing();

__END__

=head1 NAME

t/1044-websocket-config-security.t - item 80 AC2 and AC3 pins: the websocket port as a web setting, and the web's security shape

=head1 PURPOSE

AC2 pins the websocket port as a web setting in the product's own terms:
web_settings reports 7531 when config.json carries no websocket port, reports
the set value when it does, and the server's listener follows the setting in
both cases. AC3 pins the security shape the web already has: the bind
defaults to 127.0.0.1, and under a 0.0.0.0 bind a subscription without the
helper login is refused with the cause named, while one carrying a real
helper session (created through Auth and SessionStore, presented as the
dashboard_session cookie the web itself uses) is answered on its merits.

=head1 WHY IT EXISTS

The port and the gate are configuration promises, and configuration promises
drift when they are read through a private path or enforced at a different
layer than the web's. Pinning the read through Config.pm's web_settings, and
the gate against the product's own session machinery, keeps the WebSocket
server inside the web's existing contract instead of beside it.

=head1 WHEN TO USE

Run it when web settings, the session machinery or the server's bind logic
change. It is part of the item 80 TDD branch: at the branch base the module
and the websocket_port setting do not exist and the assertions fail for that
reason.

=head1 HOW TO USE

  prove -lv t/1044-websocket-config-security.t

The default-port block binds the real 7531 briefly. On a shared machine
where another test or a live dashboard holds it, the block waits a bounded
thirty seconds and then skips by name, never killing or adopting the
foreign listener; a start failure with the port free is judged as a
failure, never skipped.

=head1 WHAT USES IT

The item 80 workflow: Ryan checks these pins, Robin implements against them,
and the Jenkins proof runs them on the Linux AMD64 leg.

=head1 EXAMPLES

The accepted-subscription check subscribes to a collector that does not
exist (ws:collector:anything) on purpose: acceptance is proven by the answer
naming the collector question, not the login - the two refusals must never
be confused.

=head1 EXPECTED STATE

At the TDD branch base: the websocket_port assertions fail (web_settings has
no such key) and the server assertions fail (the module is absent). After
the implementation: all pass.

=cut
