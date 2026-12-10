# t/1072-status-blessed-value-repro.t
#
# Item 91 reproduction pins, written before any fix: on the
# shipped code a status payload carrying a blessed scalar value
# kills the request that tries to encode it. Under the live
# server the /system/status route answers 500 with the JSON::XS
# error "encountered object 1, but neither allow_blessed,
# convert_blessed nor allow_tags settings are enabled (or
# TO_JSON/FREEZE method missing)" from the encode call in
# Developer::Dashboard::JSON, while a direct harness on the same
# code returns 200 because the value never reaches its payload.
#
# These pins prove the failure shape exists, nothing more. The
# blessed scalar sits in a representative field of a
# status-shaped payload; which field carries such a value in a
# live request is a separate isolation, and the behaviour pins
# for the fixed contract follow once the fix shape is settled.
# The two paths the value can take into the encoder are both
# driven: the payload path (the payload itself encoded through
# Developer::Dashboard::JSON::json_encode) and the route path
# (the /system/status route, whose payload build encodes the
# configured collector inventory for its signature before it
# encodes the payload).
#
# HOW TO USE: prove -Ilib t/1072-status-blessed-value-repro.t

use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use JSON::PP ();
use Scalar::Util qw(blessed);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::JSON qw(json_encode);
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

plan tests => 6;

# The reported object: a blessed scalar whose value is 1.
my $one         = 1;
my $blessed_one = bless \$one, 'Item91BlessedScalar';
ok( blessed($blessed_one) && $$blessed_one == 1,
    'fixture: the blessed scalar carries the value 1' );

# Control: a plain status-shaped payload encodes cleanly, so
# the harness itself is sound - the shape of the report's 200.
my $plain_payload = {
    array  => [ { prog => 'demo', alias => 'D', status => 'ok' } ],
    hash   => { demo => { prog => 'demo', alias => 'D', status => 'ok' } },
    status => {},
};
my $plain_json = eval { json_encode($plain_payload) };
ok( $plain_json && eval { JSON::PP->new->decode($plain_json); 1 },
    'control: a plain status-shaped payload encodes to valid JSON' );

# The payload path: the same shape with the blessed scalar in a
# representative field of one row. Today the encode dies with
# the reported error, so both assertions fail for that reason.
my $blessed_payload = {
    array  => [ { prog => 'demo', alias => 'D', status => 'ok', flag => $blessed_one } ],
    hash   => { demo => { prog => 'demo', alias => 'D', status => 'ok' } },
    status => {},
};
my $blessed_json = eval { json_encode($blessed_payload) };
ok( defined $blessed_json,
    'payload path: a payload carrying a blessed scalar encodes without dying' );
ok( $blessed_json && eval { JSON::PP->new->decode($blessed_json); 1 },
    'payload path: the encoded payload is valid JSON' );

# The route path. The app is built the ordinary way over a
# temporary home; its config is a real Config re-blessed into a
# fixture subclass whose indicator inventory carries the
# blessed scalar in one job, so the value reaches the encoder
# through the route's own payload build, as it does live.
my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );

sub build_app {
    my ($cfg) = @_;
    return Developer::Dashboard::Web::App->new(
        auth     => Developer::Dashboard::Auth->new( paths => $paths, files => $files ),
        config   => $cfg,
        pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
        prompt   => Developer::Dashboard::Prompt->new( paths => $paths, indicators => $indicators ),
        runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
    );
}

sub status_route {
    my ($app) = @_;
    my $response = eval {
        $app->handle(
            path        => '/system/status',
            query       => {},
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1' },
        );
    };
    return $response;
}

# Control: the route over a plain inventory returns 200 - the
# harness fact from the report, reproduced in this file.
my $plain_response = status_route( build_app($config) );
ok( $plain_response && $plain_response->[0] == 200,
    'control: /system/status returns 200 over a plain inventory' );

# Route path: the inventory carries the blessed scalar. Today
# the payload build's own encode of the inventory dies with the
# reported error before any response exists.
my $fixture_config = bless $config, 'Item91FixtureConfig';
$fixture_config->{_fixture_jobs} = [
    {
        name      => 'demo',
        command   => 'echo tick',
        cwd       => 'home',
        interval  => 5,
        indicator => { name => 'demo', icon => 'D', priority => 1 },
        flag      => $blessed_one,
    },
];
my $route_response = status_route( build_app($fixture_config) );
ok( $route_response && $route_response->[0] == 200
      && eval { JSON::PP->new->decode( $route_response->[2] ); 1 },
    'route path: /system/status returns 200 with valid JSON when the inventory carries a blessed scalar' );

package Item91FixtureConfig;

use parent 'Developer::Dashboard::Config';

# The fixture inventory: the real Config's other behaviour is
# untouched; only the collector inventory is the fixture's, and
# it is the inventory the route's payload build consumes.
sub indicator_collectors { return $_[0]->{_fixture_jobs} }
sub collectors           { return $_[0]->{_fixture_jobs} }

1;

__END__

=head1 NAME

t/1072-status-blessed-value-repro.t - reproduction pins for a blessed scalar value killing the status payload encode

=head1 PURPOSE

Proves the reported failure shape exists in the shipped code: a status-shaped payload carrying a blessed scalar of value 1 cannot be encoded by Developer::Dashboard::JSON, and the /system/status route dies the same way when the configured collector inventory carries such a value into the payload build. The pins assert the success contract (the encode completes, the route returns 200 with valid JSON) and fail today with the encoder's own reported error.

=head1 WHY IT EXISTS

A user report against the current release showed the status route and dashboard pages returning 500 under the live server with the JSON::XS blessed-object error, while a direct harness returned 200. The reproduction had to drive the value through both paths it can take into the encoder - the payload itself and the route's payload build - so the fix, whatever shape it takes, has a failing test that names the former failure.

=head1 WHEN TO USE

Run it when changing Developer::Dashboard::JSON, the /system/status payload build in Developer::Dashboard::Web::App, or the collector inventory handling, to confirm a blessed value in the payload can no longer kill the request.

=head1 HOW TO USE

prove -Ilib t/1072-status-blessed-value-repro.t - the payload-path assertions drive Developer::Dashboard::JSON::json_encode directly; the route-path assertions drive the real /system/status handler over a temporary home, with a fixture config whose inventory carries the blessed scalar.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. It uses Developer::Dashboard::JSON, Developer::Dashboard::Web::App and the Local::WebSocketProbe fixture helpers.

=head1 EXAMPLES

prove -Ilib t/1072-status-blessed-value-repro.t

=head1 EXPECTED STATE

On the shipped code the two payload-path assertions and the route-path assertion fail with the JSON::XS blessed-object error while the fixture and control assertions pass. Once the settled fix is in, all six assertions pass.

=cut
