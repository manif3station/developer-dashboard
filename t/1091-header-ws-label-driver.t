use strict;
use warnings;

# Issue 256 behaviour pins, driver half: the dashboard page's
# own header script, run over the real WebSocket library with
# a fake transport and a fake DOM built from the rendered
# page's ids. With the connection label gone, the page must
# still connect, send its collectors subscription when the
# socket opens, and paint the top status area when snapshot
# and row frames arrive - and nothing may write to, or even
# look up, a connection-state element.
#
# Local-only, in the item 89/97 shape: this file and its
# driver sit on the distribution exclusion list and never
# ship.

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

my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user(
    username => 'ws-helper',
    password => 'ws-helper-password',
    role     => 'helper',
);
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $session  = $sessions->create(
    username    => 'ws-helper',
    role        => 'helper',
    remote_addr => '127.0.0.1',
);
my $app = Developer::Dashboard::Web::App->new(
    auth   => $auth,
    config => $config,
    pages  => Developer::Dashboard::PageStore->new( paths => $paths ),
    prompt => Developer::Dashboard::Prompt->new(
        paths      => $paths,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => $sessions,
);

my $lib_response = $app->handle(
    path        => '/js/websocket.js',
    query       => '',
    remote_addr => '127.0.0.1',
    headers     => { host => '127.0.0.1:7890' },
);
my ( $lstatus, undef, $lbody ) = $lib_response ? @{$lib_response} : ();
my $library = ( $lstatus // 0 ) == 200 ? ( $lbody // '' ) : '';
ok( $library =~ /D2WS/, 'setup: the bridge library is served' );

my $page_response = $app->handle(
    path        => '/',
    query       => '',
    remote_addr => '127.0.0.1',
    headers     => { host => '127.0.0.1:7890' },
);
my ( $pstatus, undef, $pbody ) = $page_response ? @{$page_response} : ();
my $page = ( $pstatus // 0 ) == 200 ? ( $pbody // '' ) : '';
ok( $page ne '', 'setup: the dashboard home page renders' );

my ($header_script) = $page =~
  m{<script src="/js/websocket\.js"></script>\s*<script>(.*?)</script>}s;
ok( defined $header_script && $header_script =~ /D2WS\.connect/,
    'setup: the header script is extracted from the rendered page' );

my %ids;
while ( $page =~ /id="([\w-]+)"/g ) { $ids{$1} = 1 }
my @ids = sort keys %ids;

SKIP: {
    skip 'the library or the header script was not served, so the driver cannot run', 5
      if $library !~ /D2WS/ || !defined $header_script;
    BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');
    skip 'node is not available on this machine', 5 if !command_in_path('node');

    my $dir = tempdir( CLEANUP => 1 );
    my $write = sub {
        my ( $name, $content ) = @_;
        my $path = File::Spec->catfile( $dir, $name );
        open my $fh, '>', $path or die "write $path: $!";
        print {$fh} $content;
        close $fh or die "close $path: $!";
        return $path;
    };
    my $lib_path    = $write->( 'websocket.js', $library );
    my $header_path = $write->( 'header.js',    $header_script );
    my $spec_path   = $write->(
        'spec.json',
        $JSON->encode(
            {
                ids      => \@ids,
                snapshot => {
                    identity => 'ws:collectors',
                    payload  => {
                        array => [
                            { prog => 'alpha', status => 'OK1', alias => 'A' }
                        ],
                    },
                },
                row => {
                    identity => 'ws:collectors',
                    payload  => { prog => 'alpha', status => 'OK2', alias => 'A' },
                },
            }
        )
    );
    my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'header-label-driver.js' );
    my ( $out, $err, $exit ) = capture {
        system( 'node', $driver, $lib_path, $header_path, $spec_path );
    };
    my $facts = $exit == 0 ? eval { $JSON->decode($out) } : undef;
    ok( $facts, 'driver: the header script ran over the real library' )
      or diag "node exit $exit: $err";

    SKIP: {
        skip 'the driver produced no facts', 4 if !$facts;

        ok( ( grep { $_ eq 'ws:collectors' } @{ $facts->{sent} } ) > 0,
            'behaviour: the page sends its collectors subscription when the socket opens' );
        like( $facts->{top_html} // '', qr/id="status-alpha"[^>]*>OK2A/,
            'behaviour: the top status area paints the snapshot and then the row update' );
        ok( ( grep { $_->{id} eq 'status-ws-state' } @{ $facts->{writes} } ) == 0,
            'behaviour: nothing writes to a connection-state element' );
        ok( ( grep { $_ eq 'status-ws-state' } @{ $facts->{lookups} } ) == 0,
            'behaviour: the page never looks up a connection-state element' );
        ok( @{ $facts->{errors} } == 0, 'behaviour: no console errors' )
          or diag join( "\n", @{ $facts->{errors} } );
    }
}

done_testing();

__END__

=head1 NAME

1091-header-ws-label-driver - issue 256 behaviour pins for the header script without its connection label

=head1 PURPOSE

Pin the behaviour half of issue 256: with the connection label
removed, the dashboard page's header script still connects the
WebSocket library, subscribes to the collectors stream when the
socket opens, and paints the top status area from snapshot and
row frames - and no code path writes to or looks up a
connection-state element.

=head1 WHY IT EXISTS

The rendered-shape pins in t/1090 prove the label is absent from
the markup; this file proves the removal did not break the live
feature the header exists for, by running the page's own script
over the real library against a scripted transport and a DOM
built from the rendered page's own element ids.

=head1 WHEN TO USE

Run when the header script, the WebSocket library's state or
dispatch behaviour, or the collectors stream's frame shape
changes.

=head1 HOW TO USE

prove -Ilib t/1091-header-ws-label-driver.t

=head1 WHAT USES IT

The issue 256 TDD branch. This file and its driver are
local-only, on the distribution exclusion list, and never ship.

=head1 EXAMPLES

At the branch base the two label assertions fail - the state
callback writes connected into the label element when the
socket opens - while the connect, subscribe and paint
assertions pass. On the implemented head every assertion
passes. On a machine with no node binary the driver block
skips, naming node.

=cut
