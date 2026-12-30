#!/usr/bin/env perl

use strict;
use warnings;

use FindBin qw($Bin);
use File::Spec;
use Test::More tests => 26;

use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Developer::Dashboard::WebSocket;
use Developer::Dashboard::RuntimeManager;

ok( Developer::Dashboard::WebSocket->can('_resolve_serving_port'),
    'the WebSocket runtime exposes its internal public-port resolver' );
my $explicit = bless {
    serving_port          => '8443',
    serving_port_explicit => 1,
}, 'Developer::Dashboard::WebSocket';
{
    local $ENV{DEVELOPER_DASHBOARD_WEB_PORT} = '9443';
    is( _resolve_serving_port( $explicit, { port => 8080 } ), 8443,
        'an explicit serving port takes precedence over proxy environment and config' );
}

my $configured = bless { serving_port_explicit => 0 }, 'Developer::Dashboard::WebSocket';
{
    local $ENV{DEVELOPER_DASHBOARD_WEB_PORT} = '9443';
    is( _resolve_serving_port( $configured, { port => 8080 } ), 9443,
        'a valid public-port environment value takes precedence over config' );
}
{
    local $ENV{DEVELOPER_DASHBOARD_WEB_PORT} = 'invalid';
    is( _resolve_serving_port( $configured, { port => 8080 } ), 8080,
        'an invalid environment value falls back to the configured public port' );
}

my $invalid_explicit = bless {
    serving_port          => '0',
    serving_port_explicit => 1,
}, 'Developer::Dashboard::WebSocket';
is( _resolve_serving_port( $invalid_explicit, { port => 8080 } ), undef,
    'an invalid explicit public port is not replaced by config' );

{
    local $ENV{DEVELOPER_DASHBOARD_WEB_PORT} = 'invalid';
    is( _resolve_serving_port( $configured, { port => '65536' } ), undef,
        'an invalid configured public port remains unavailable' );
}

my %runtime_websocket_args;
require Developer::Dashboard::Web::StarmanServer;
{
    no warnings qw(redefine prototype once);
    local $ENV{DEVELOPER_DASHBOARD_WEB_PORT} = '8443';
    local $ENV{DEVELOPER_DASHBOARD_WEB_SSL} = 0;
    local *Developer::Dashboard::WebSocket::new = sub {
        my ( $class, %args ) = @_;
        %runtime_websocket_args = %args;
        return bless {}, 'Local::Issue595::RuntimeWebSocket';
    };
    local *Developer::Dashboard::Web::StarmanServer::set_close_hook = sub { return 1 };
    my $manager = bless { paths => bless( {}, 'Local::Issue595::Paths' ) },
      'Developer::Dashboard::RuntimeManager';
    ok( $manager->_start_websocket_companion,
        'RuntimeManager starts the WebSocket companion through its production handoff' );
}
is( $runtime_websocket_args{serving_port}, 8443,
    'RuntimeManager passes its public proxy-facing port explicitly to the companion' );

my %invalid_runtime_websocket_args;
{
    no warnings qw(redefine prototype once);
    local $ENV{DEVELOPER_DASHBOARD_WEB_PORT} = '8443';
    local $ENV{DEVELOPER_DASHBOARD_WEB_SSL} = 0;
    local *Developer::Dashboard::WebSocket::new = sub {
        my ( $class, %args ) = @_;
        %invalid_runtime_websocket_args = %args;
        return bless {}, 'Local::Issue595::RuntimeWebSocket';
    };
    local *Developer::Dashboard::Web::StarmanServer::set_close_hook = sub { return 1 };
    my $manager = bless { paths => bless( {}, 'Local::Issue595::Paths' ) },
      'Developer::Dashboard::RuntimeManager';
    ok( $manager->_start_websocket_companion(0),
        'RuntimeManager retains an explicit invalid public-port value as unknown' );
}
ok( exists $invalid_runtime_websocket_args{serving_port}
      && !defined $invalid_runtime_websocket_args{serving_port},
    'RuntimeManager does not let an explicit invalid port fall back to saved WebSocket config' );

my $valid_source = _handshake_response(
    8080, 9100,
    'Host: 127.0.0.1:9100',
    'Origin: http://127.0.0.1:8080',
);
like( $valid_source, qr/\AHTTP\/1\.1 101\b/,
    'a local Origin with the actual public port is accepted' );

my $wrong_source_port = _handshake_response(
    8080, 9100,
    'Host: 127.0.0.1:9100',
    'Origin: http://127.0.0.1:8081',
);
like( $wrong_source_port, qr/\AHTTP\/1\.1 403\b.*cross-site Origin/s,
    'a local Origin with a different explicit public port is refused' );

my $proxy_public_source = _handshake_response(
    9443, 9100,
    'Host: 127.0.0.1:9100',
    'Origin: https://localhost:9443',
);
like( $proxy_public_source, qr/\AHTTP\/1\.1 101\b/,
    'an explicit HTTPS public port is independent of the companion listener port' );

my $wrong_proxy_source = _handshake_response(
    9443, 9100,
    'Host: 127.0.0.1:9100',
    'Origin: https://localhost:9444',
);
like( $wrong_proxy_source, qr/\AHTTP\/1\.1 403\b.*cross-site Origin/s,
    'an HTTPS proxy source with a different public port is refused' );

my $unsupported_source_scheme = _handshake_response(
    8080, 9100,
    'Host: 127.0.0.1:9100',
    'Origin: ftp://localhost:8080',
);
like( $unsupported_source_scheme, qr/\AHTTP\/1\.1 403\b.*cross-site Origin/s,
    'an unsupported source scheme cannot pass by naming the public port' );

my $default_source_port = _handshake_response(
    8080, 9100,
    'Host: 127.0.0.1:9100',
    'Origin: http://127.0.0.1',
);
like( $default_source_port, qr/\AHTTP\/1\.1 403\b.*cross-site Origin/s,
    'a name-only Origin cannot bypass the scheme default port' );

my $http_default_port = _handshake_response(
    80, 9100,
    'Host: 127.0.0.1:9100',
    'Origin: http://127.0.0.1',
);
like( $http_default_port, qr/\AHTTP\/1\.1 101\b/,
    'a portless HTTP Origin uses the HTTP default serving port' );

my $https_default_port = _handshake_response(
    443, 9100,
    'Host: 127.0.0.1:9100',
    'Origin: https://127.0.0.1',
);
like( $https_default_port, qr/\AHTTP\/1\.1 101\b/,
    'a portless HTTPS Origin uses the HTTPS default serving port' );

my $missing_serving_port = _handshake_response(
    undef, 9100,
    'Host: 127.0.0.1:9100',
    'Origin: http://127.0.0.1:8080',
);
like( $missing_serving_port, qr/\AHTTP\/1\.1 403\b.*serving port is unavailable/s,
    'a browser source is refused when the public serving port is unknown' );

my $referer_fallback = _handshake_response(
    8080, 9100,
    'Host: 127.0.0.1:9100',
    'Referer: http://localhost:8080/dashboard',
);
like( $referer_fallback, qr/\AHTTP\/1\.1 101\b/,
    'a trusted Referer with the correct public port is the legacy fallback' );

my $wrong_host_port = _handshake_response(
    8080, 9100,
    'Host: 127.0.0.1:9101',
    'Origin: http://127.0.0.1:8080',
);
like( $wrong_host_port, qr/\AHTTP\/1\.1 403\b.*Host port does not match/s,
    'an explicit Host port must name the actual WebSocket listener' );

my $host_outer_whitespace = _handshake_response(
    8080, 9100,
    "Host: 127.0.0.1:9100 \t",
    'Origin: http://127.0.0.1:8080',
);
like( $host_outer_whitespace, qr/\AHTTP\/1\.1 101\b/,
    'optional whitespace at the outer edge of Host is accepted before listener-port validation' );

my $malformed_host_port = _handshake_response(
    8080, 9100,
    'Host: 127.0.0.1:not-a-port',
);
like( $malformed_host_port, qr/\AHTTP\/1\.1 403\b.*malformed Host port/s,
    'a malformed explicit Host port is refused' );

my $duplicate_host = _handshake_response(
    8080, 9100,
    'Host: 127.0.0.1:9100',
    'Host: evil.example:9100',
);
like( $duplicate_host, qr/\AHTTP\/1\.1 403\b.*duplicate host/s,
    'duplicate Host headers are refused before the last value can hide one' );

my $duplicate_origin = _handshake_response(
    8080, 9100,
    'Host: 127.0.0.1:9100',
    'Origin: http://127.0.0.1:8080',
    'Origin: http://127.0.0.1:8081',
);
like( $duplicate_origin, qr/\AHTTP\/1\.1 403\b.*duplicate origin/s,
    'duplicate Origin headers are refused before source selection' );

my $duplicate_referer = _handshake_response(
    8080, 9100,
    'Host: 127.0.0.1:9100',
    'Referer: http://127.0.0.1:8080/dashboard',
    'Referer: http://127.0.0.1:8081/dashboard',
);
like( $duplicate_referer, qr/\AHTTP\/1\.1 403\b.*duplicate referer/s,
    'duplicate Referer headers are refused before fallback selection' );

# _handshake_response($serving_port, $listener_port, @headers)
# Runs one handshake through the production validator with captured output.
# Input: public port, listener port, and raw header lines. Output: HTTP reply.
sub _handshake_response {
    my ( $serving_port, $listener_port, @headers ) = @_;
    my $key = 'dGhlIHNhbXBsZSBub25jZQ==';
    my $client = {
        fd    => 17,
        phase => 'handshake',
        in    => join( "\r\n",
            'GET / HTTP/1.1',
            @headers,
            'Upgrade: websocket',
            'Connection: Upgrade',
            "Sec-WebSocket-Key: $key",
            'Sec-WebSocket-Version: 13',
            '', '' ),
    };
    my $state = {
        auth          => bless( {}, 'Local::Issue595::SourceAuth' ),
        sans          => [],
        serving_port  => $serving_port,
        listener_port => $listener_port,
        clients       => { 17 => $client },
    };
    my @responses;
    {
        no warnings qw(redefine prototype);
        local *Developer::Dashboard::WebSocket::_flush_client = sub {
            push @responses, $_[1]{out};
            return 1;
        };
        local *Developer::Dashboard::WebSocket::_close_client_socket = sub { return 1 };
        Developer::Dashboard::WebSocket::_answer_handshake( {}, $state, $client );
    }
    return $responses[0] // q{};
}

# _resolve_serving_port($server, $settings)
# Calls the production resolver when present. Input: server and web settings.
# Output: resolved TCP port, or undef when the resolver is absent/unavailable.
sub _resolve_serving_port {
    my ( $server, $settings ) = @_;
    return undef if !Developer::Dashboard::WebSocket->can('_resolve_serving_port');
    return Developer::Dashboard::WebSocket::_resolve_serving_port( $server, $settings );
}

package Local::Issue595::SourceAuth;

# host_is_local_alias(%args)
# Models the two trusted loopback names used by this fixture.
# Input: Auth-style host and optional alias arguments. Output: boolean.
sub host_is_local_alias {
    my ( $self, %args ) = @_;
    return defined $args{host} && $args{host} =~ /\A(?:127\.0\.0\.1|localhost)(?::[0-9]+)?\z/ ? 1 : 0;
}

package Local::Issue595::RuntimeWebSocket;

# start()
# Represents a successfully started WebSocket server in the RuntimeManager pin.
# Input: none. Output: true, as a successful start result.
sub start { return 1 }

package main;

__END__

=head1 NAME

t/1262-issue595-websocket-source-port.t - pin WebSocket public-source port security

=head1 PURPOSE

Pin the public serving-port resolver and the WebSocket handshake's Host, Origin and Referer authority checks used by the Issue 595 companion.

=head1 WHY IT EXISTS

The companion has a private inherited control pipe and a separate WebSocket listener. Its browser-source check must compare against the actual public HTTP or HTTPS serving port, while Host ports must match the companion's actual WebSocket listener. A local hostname alone is not enough to establish same-site trust.

=head1 WHEN TO USE

Run this ticket pin when changing companion startup configuration or WebSocket handshake source validation.

=head1 HOW TO USE

  d2 exec prove -lv t/1262-issue595-websocket-source-port.t

The pin calls the serving-port resolver with controlled environment/config inputs and invokes the handshake over a small in-memory state fixture, so it does not start another service or listener.

=head1 WHAT USES IT

The public service startup passes the resolved serving port into the companion configuration. The companion's WebSocket handshake uses that value for Origin and Referer checks and uses its bound listener port for an explicit Host port.

=head1 EXAMPLES

Run the public-source security pin alone:

  d2 exec prove -lv t/1262-issue595-websocket-source-port.t

Run it with the public service identity pin:

  d2 exec prove -blv t/1251-issue595-public-serve-identity.t t/1262-issue595-websocket-source-port.t

=cut
