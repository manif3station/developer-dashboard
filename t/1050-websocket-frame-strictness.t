use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

# Item 80, Hugo scan loop F3: the frame parser's protocol strictness.
# A client frame that arrives unmasked, or with any RSV bit set, is a
# protocol error under RFC 6455 and closes the connection, the same
# treatment an over-cap frame already gets; a properly masked frame
# with RSV clear is handled exactly as before.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

my $server  = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
my $started = $server && eval { $server->start; 1 };
ok( $started, 'the server starts for the frame strictness checks' );

SKIP: {
    skip 'server did not start', 3 if !$started;

    # Control: a properly masked frame is routed and answered on its
    # merits - here, the named refusal for an unknown collector.
    {
        my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake($port);
        Local::WebSocketProbe::ws_send_frame( $sock, payload => 'ws:collector:nope' );
        my ( undef, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 5 );
        like( $payload // '', qr/unknown collector/i,
            'control: a masked frame with RSV clear is routed normally' );
        close $sock;
    }

    # RFC 6455 section 5.3: a server must close on an unmasked client
    # frame. The same subscription sent unmasked is a protocol error,
    # not a routed message.
    {
        my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake($port);
        Local::WebSocketProbe::ws_send_frame( $sock, masked => 0, payload => 'ws:collector:nope' );
        ok( Local::WebSocketProbe::ws_socket_closed( $sock, 5 ),
            'an unmasked client frame closes the connection' );
        close $sock;
    }

    # The RSV bits have no negotiated meaning here: any set RSV bit
    # is a protocol error and closes the connection.
    {
        my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake($port);
        Local::WebSocketProbe::ws_send_frame( $sock, rsv => 1, payload => 'ws:collector:nope' );
        ok( Local::WebSocketProbe::ws_socket_closed( $sock, 5 ),
            'a client frame with an RSV bit set closes the connection' );
        close $sock;
    }
}
eval { $server->stop } if $server;

done_testing();

__END__

=head1 NAME

t/1050-websocket-frame-strictness.t - pins for the WebSocket frame parser's protocol strictness (Hugo scan loop F3)

=head1 PURPOSE

Prove that the frame parser treats an unmasked client frame, or a
client frame with any RSV bit set, as a protocol error that closes
the connection - and that a properly masked frame with RSV clear is
handled exactly as before.

=head1 WHY IT EXISTS

Hugo's last-minute scan of PR 200 found that the parser unmasked a
client frame when the mask bit was set but never refused its
absence, against RFC 6455 section 5.3, and never checked the RSV
bits at all. Leniency at the frame layer is where protocol confusion
starts: an unmasked frame is how a non-browser sender or a confused
peer ends up speaking a dialect the rest of the stack did not agree
to. These pins hold the strict reading, with the over-cap frame's
existing drop as the model for the treatment.

=head1 WHEN TO USE

Run with the item 80 pin set whenever WebSocket.pm's frame parsing
changes.

=head1 HOW TO USE

prove -Ilib t/1050-websocket-frame-strictness.t

=head1 WHAT USES IT

Nothing imports this file; it is a test. It uses
Local::WebSocketProbe for the fixture home, the raw frame shapes and
the close watch.

=head1 EXAMPLES

The control sends a masked subscription for an unknown collector and
expects the named refusal; the two cases send the same subscription
unmasked and with RSV1 set, and expect the connection to close
instead of an answer.

=head1 EXPECTED STATE

Against the lenient parser the two cases fail (both frames are
routed and answered, and the connections stay open); with the strict
reading, every assertion passes.

=cut
