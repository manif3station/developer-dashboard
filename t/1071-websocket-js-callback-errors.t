# t/1071-websocket-js-callback-errors.t
#
# NAME: websocket-js-callback-errors - item 89 acceptance
# pins: page callback exceptions in the served bridge library
# are reported, never swallowed.
#
# PURPOSE: Pin the visible-diagnostic contract for the two
# dispatch points in share/public/js/websocket.js where page
# callbacks run: deliver() for subscription handlers and
# fireState() for connection-state handlers. A handler that
# throws must produce a console.error diagnostic carrying the
# exception and its context (the subscription identity for a
# delivery, the state for a state announcement), and every
# other handler registered for the same delivery or state
# must still run - the isolation the dispatch guards exist
# for is kept; only the silence goes.
#
# WHY IT EXISTS: As shipped, both dispatch points catch page
# callback exceptions and discard them silently, so a page
# callback that throws leaves the page silently not updating
# while the connection looks healthy, and the developer gets
# no diagnostic anywhere. These pins hold the reporting
# contract for both callback types.
#
# WHEN TO USE: Run when the bridge library's dispatch,
# handler registration or error reporting changes.
#
# HOW TO USE: prove -Ilib t/1071-websocket-js-callback-errors.t
# The served library is loaded unmodified in Node by
# t/lib/Local/ws-callback-driver.js over a recording fake
# transport, with console.error captured before the library
# is evaluated; with no node binary the driver block skips,
# naming node.
#
# WHAT USES IT: Nothing in the product. It is a test.
#
# EXAMPLES: A subscription handler that throws produces a
# captured console.error naming the exception and the
# identity, while the second handler for the same identity
# still receives the frame; an onstate handler that throws
# produces a captured console.error naming the exception and
# the state, while the surviving handler still sees it.
#
# EXPECTED STATE: On the shipped library the two reporting
# assertions fail (the exceptions are swallowed and nothing
# is captured) and the isolation assertions pass. After the
# fix the whole file passes.

use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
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

my $JSON = JSON::PP->new->allow_nonref;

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

my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user( username => 'ws-helper', password => 'ws-helper-password', role => 'helper' );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );

my $app = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => $config,
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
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
    skip 'the library was not served, so the driver cannot run', 5 if !$served;
    BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');
    skip 'node is not available on this machine', 5 if !command_in_path('node');
    skip 'timeout is not available on this machine', 5 if !command_in_path('timeout');

    my $dir = tempdir( CLEANUP => 1 );
    _write( File::Spec->catfile( $dir, 'websocket.js' ), $rbody );
    my $driver  = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-callback-driver.js' );
    my $libfile = File::Spec->catfile( $dir, 'websocket.js' );
    my ($out) = capture {
        system( 'timeout', '60', 'node', $driver, $libfile );
    };

    my %obs;
    for my $line ( split /\n/, $out // '' ) {
        next if $line !~ /^OBS (\S+) (\{.*\})$/;
        my $obj = eval { $JSON->decode($2) };
        $obs{$1} = $obj if $obj;
    }
    my $sub = $obs{subscription} || {};
    ok( $sub->{reported},
        'subscription: a throwing handler is reported on console.error with the exception and the identity' );
    ok( $sub->{secondRan},
        'subscription: the other handler for the same identity still receives the frame' );
    ok( $sub->{otherIdentityRan} && $sub->{cleanSilent},
        'subscription: a clean delivery to another identity runs and produces no diagnostic' );
    my $st = $obs{state} || {};
    ok( $st->{reported},
        'state: a throwing onstate handler is reported on console.error with the exception and the state' );
    ok( $st->{survivorRan},
        'state: the surviving onstate handler still sees the state' );
}

done_testing();

__END__

=head1 NAME

websocket-js-callback-errors - item 89 acceptance pins: page callback exceptions in the bridge library are reported

=head1 PURPOSE

Pin the visible-diagnostic contract for the two dispatch
points in the served bridge library where page callbacks
run: a throwing subscription handler or connection-state
handler produces a console.error diagnostic carrying the
exception and its context, and the remaining handlers still
run.

=head1 WHY IT EXISTS

As shipped, both dispatch points catch page callback
exceptions and discard them silently, so a throwing callback
leaves the page silently not updating while the connection
looks healthy, with no diagnostic anywhere. These pins hold
the reporting contract for both callback types.

=head1 WHEN TO USE

Run when the bridge library's dispatch, handler registration
or error reporting changes.

=head1 HOW TO USE

prove -Ilib t/1071-websocket-js-callback-errors.t - the
served library is loaded unmodified in Node by the callback
driver over a recording fake transport, with console.error
captured before the library is evaluated; with no node
binary the driver block skips, naming node.

=head1 WHAT USES IT

Nothing in the product. It is a test.

=head1 EXAMPLES

A subscription handler that throws produces a captured
console.error naming the exception and the identity, while
the second handler for the same identity still receives the
frame; an onstate handler that throws produces a captured
console.error naming the exception and the state, while the
surviving handler still sees it.

=head1 EXPECTED STATE

On the shipped library the two reporting assertions fail
(the exceptions are swallowed) and the isolation assertions
pass. After the fix the whole file passes.

=cut
