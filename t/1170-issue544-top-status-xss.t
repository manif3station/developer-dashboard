use strict;
use warnings;

# Issue 544 pins: the top status script must never let
# collector data become markup. row.prog, row.status and
# row.alias come from indicator records - a remote or
# skill-supplied alias, label or icon can carry anything -
# and the header painted them through innerHTML unescaped,
# under a CSP that allows inline script. The page's own
# header script runs here over the real WebSocket library
# (the t/1091 driver) with hostile snapshot and row frames:
# the painted markup must carry the data as text, never as
# elements, attributes or handlers, and an ordinary row
# must still paint as today.
#
# Local-only, in the item 89/97 shape: on the distribution
# exclusion list, never ships.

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
    skip 'the library or the header script was not served', 25
      if $library !~ /D2WS/ || !defined $header_script;
    BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !command_in_path('node');
    skip 'node is not available on this machine', 25 if !command_in_path('node');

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

    # Hostile in every field: prog tries to break out of the id
    # attribute, status carries an element with a handler,
    # alias carries a script and an ampersand. The row frame
    # then updates the ordinary collector, so both the
    # snapshot paint and the row paint are judged.
    my $spec_path = $write->(
        'spec.json',
        $JSON->encode(
            {
                ids      => \@ids,
                snapshot => {
                    identity => 'ws:collectors',
                    payload  => {
                        array => [
                            {   prog   => 'x" onmouseover="pwn()',
                                status => '<img src=x onerror=pwn()>',
                                alias  => '<script>pwn()</script>&',
                            },
                            { prog => 'alpha', status => 'OK1', alias => 'A' },
                            { prog => 'beta', status => '&#x2705;', alias => 'B' },
                            { prog => 'gamma', status => '&#128187;', alias => 'A&B' },
                            { prog => 'delta', status => '&#X2705;', alias => 'D' },
                            { prog => 'eps', status => '&#x2705', alias => 'E' },
                            { prog => 'zeta', status => 'OK', alias => '&#x1F433;' },
                            { prog => 'eta', status => '&#x23F8;&#xFE0F;', alias => 'H' },
                            { prog => 'theta', status => 'OK', alias => '&#128051;' },
                            { prog => 'iota', status => 'OK', alias => '&#x23F8;&#xFE0F;' },
                            { prog => 'kappa', status => 'OK', alias => 'W&#x1F433;' },
                            { prog => 'lambda', status => 'OK', alias => '&copy;' },
                            { prog => 'mu', status => 'OK', alias => '&#xD800;' },
                            { prog => 'nu', status => 'OK', alias => '&#x110000;' },
                            { prog => 'xi', status => 'OK', alias => '&#0;' },
                            { prog => 'omicron', status => 'OK', alias => '<img src=x onerror=pwn()>' },
                            { prog => 'pi', status => 'OK', alias => '&#X1F433;' },
                            { prog => 'rho', status => 'OK', alias => '&#x1F433' },
                        ],
                    },
                },
                row => {
                    identity => 'ws:collectors',
                    payload  => {
                        prog   => 'alpha',
                        status => '<svg onload=pwn()>',
                        alias  => 'A',
                    },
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
        skip 'the driver produced no facts', 24 if !$facts;
        my $html = $facts->{top_html} // '';
        ok( $html ne '', 'premise: the top status area painted' );
        ok( $html !~ /<img\b/, 'status data makes no img element' );
        ok( $html !~ /<svg\b/, 'row status data makes no svg element' );
        like( $html, qr/id="status-alpha"[^>]*>&lt;svg onload=pwn\(\)&gt;A<\/span>/,
            'the row update stands as escaped text, not dropped' );
        ok( $html !~ /<script\b/, 'alias data makes no script element' );
        # 741: escaped attribute text legitimately contains the
        # words; judge parsed attribute names, never a regex over
        # attribute text (544 strengthened).
        my @bad;
        while ( $html =~ /<span\s+([^>]*)>/g ) { my $a=$1;
            while ( $a =~ /([\w-]+)="[^"]*"/g ) { push @bad,$1 if $1 =~ /\Aon/i || $1 !~ /\A(?:id|role|title|aria-label)\z/ } }
        ok( !@bad && $html =~ /<span id="status-/,
            'no field lands as an event handler attribute (parsed names)' ) or diag "@bad";
        like( $html, qr/&lt;img/,
            'the hostile status stands as escaped text, not dropped' );
        like( $html, qr/&amp;/, 'the ampersand in data is escaped' );
        like( $html, qr/id="status-alpha"/,
            'an ordinary collector still paints under its own id' );
        like( $html, qr/&#x2705;/,
            'a product status entity still renders as its icon, never double-escaped' );
        like( $html, qr/&#128187;/, 'a decimal status entity renders' );
        like( $html, qr/&#x23F8;&#xFE0F;/, 'the paused two-entity icon renders whole' );
        like( $html, qr/&amp;#X2705;/, 'capital X is not the product shape and is escaped' );
        like( $html, qr/&amp;#x2705(?!;)/, 'a semicolon-less entity is escaped' );
        # Ryan's ruling, 17 Dec 2026: an alias that is nothing
        # but numeric character references - anchored, the
        # whole alias, decimal or lowercase-x hex, semicolon
        # required, every code point a real character - renders
        # as those characters, in both paints. That is the
        # product's own whale alias (t/14, unchanged). Anything
        # else in an alias is text: mixed text and entity,
        # named entities, markup, handlers, and numeric shapes
        # naming no character stay escaped whole.
        like( $html, qr/id="status-zeta"[^>]*>OK&#x1F433;<\/span>/,
            'an anchored hex alias renders as its character, never literal text' );
        like( $html, qr/id="status-theta"[^>]*>OK&#128051;<\/span>/,
            'an anchored decimal alias renders as its character' );
        like( $html, qr/id="status-iota"[^>]*>OK&#x23F8;&#xFE0F;<\/span>/,
            'an alias of anchored references only renders whole' );
        like( $html, qr/id="status-kappa"[^>]*>OKW&amp;#x1F433;<\/span>/,
            'mixed text and entity in an alias is text, escaped whole' );
        like( $html, qr/id="status-lambda"[^>]*>OK&amp;copy;<\/span>/,
            'a named entity in an alias is text, escaped' );
        ok( $html =~ qr/id="status-mu"[^>]*>OK&amp;#xD800;<\/span>/
              && $html =~ qr/id="status-nu"[^>]*>OK&amp;#x110000;<\/span>/
              && $html =~ qr/id="status-xi"[^>]*>OK&amp;#0;<\/span>/,
            'surrogate, out-of-range and zero references name no character and stay escaped' );
        like( $html, qr/id="status-omicron"[^>]*>OK&lt;img/,
            'markup with a handler in an alias stands as escaped text' );
        ok( $html =~ qr/id="status-pi"[^>]*>OK&amp;#X1F433;<\/span>/
              && $html =~ qr/id="status-rho"[^>]*>OK&amp;#x1F433<\/span>/,
            'capital X and semicolon-less aliases are not the anchored shape' );
        like( $html, qr/A&amp;B/, 'the alias ampersand itself is escaped, bound to its field' );
        ok( @{ $facts->{errors} } == 0, 'behaviour: no console errors' )
          or diag join( "\n", @{ $facts->{errors} } );
    }
}

# The server-side first paint, same surface: a configured
# collector whose icon is hostile markup, rendered through
# the real page. The status-on-top span must carry it as
# escaped text before any script runs.
{
    $config->save_global(
        {   collectors => [
                {   name      => 'hostile',
                    code      => 'return 0;',
                    cwd       => 'home',
                    indicator => { icon => '<img src=x onerror=pwn()>&' },
                },
                {   name      => 'whale',
                    code      => 'return 0;',
                    cwd       => 'home',
                    schedule  => 'cron',
                    cron      => '0 0 1 1 *',
                    indicator => { alias => '&#x1F433;' },
                },
                {   name      => 'mixed',
                    code      => 'return 0;',
                    cwd       => 'home',
                    schedule  => 'cron',
                    cron      => '0 0 1 1 *',
                    indicator => { alias => 'W&#x2705;' },
                },
                {   name      => 'named',
                    code      => 'return 0;',
                    cwd       => 'home',
                    schedule  => 'cron',
                    cron      => '0 0 1 1 *',
                    indicator => { alias => '&copy;' },
                },
                {   name      => 'surrogate',
                    code      => 'return 0;',
                    cwd       => 'home',
                    schedule  => 'cron',
                    cron      => '0 0 1 1 *',
                    indicator => { alias => '&#xD800;' },
                },
                {   name      => 'hostile-status',
                    code      => 'return 0;',
                    cwd       => 'home',
                    schedule  => 'cron',
                    cron      => '0 0 1 1 *',
                    indicator => { alias => 'HS', page_status_icon => '<svg onload=pwn()>S' },
                },
                {   name      => 'sleeper',
                    code      => 'return 0;',
                    cwd       => 'home',
                    schedule  => 'cron',
                    cron      => '0 0 1 1 *',
                    indicator => { icon => 'S&T' },
                },
            ],
        }
    );
    my $r = $app->handle(
        path        => '/',
        query       => '',
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1:7890' },
    );
    my ( $st, undef, $bd ) = $r ? @{$r} : ();
    my ($span) = ( $bd // '' ) =~ /<span id="status-on-top"[^>]*>(.*?)<\/span><\/div>/s;
    ok( ( $st // 0 ) == 200 && defined $span && $span ne '',
        'server premise: the first paint carries a status summary' );
    ok( ( $span // '' ) !~ /<img\b/,
        'server first paint: indicator data makes no img element' );
    ok( ( $span // '' ) !~ /<[a-z][^>]*\bonerror\s*=/i,
        'server first paint: no event handler attribute' );
    like( $span // '', qr/&#x1F6A8;/,
        'server first paint: the product entity icon renders, not double-escaped' );
    like( $span // '', qr/S&amp;T/,
        'server first paint: an ordinary alias ampersand is escaped' );
    like( $span // '', qr/&lt;img/,
        'server first paint: the hostile icon stands as escaped text' );
    ok( ( $span // '' ) =~ /&#x1F433;/ && ( $span // '' ) !~ /&amp;#x1F433;/,
        'server first paint: the anchored whale alias renders, t/14 shape' );
    like( $span // '', qr/W&amp;#x2705;/,
        'server first paint: mixed text and entity in an alias is escaped whole' );
    ok( ( $span // '' ) =~ /&amp;copy;/ && ( $span // '' ) =~ /&amp;#xD800;/,
        'server first paint: named and surrogate aliases stay escaped' );
    ok( ( $span // '' ) =~ /&lt;svg onload=pwn\(\)&gt;SHS/ && ( $span // '' ) !~ /<svg\b/,
        'server first paint: a hostile page status icon is escaped in the status itself' );
}

done_testing();

__END__

=head1 NAME

1170-issue544-top-status-xss - collector data never becomes markup in the top status

=head1 PURPOSE

Pin issue 544: the header script paints row.prog, row.status
and row.alias as text. Hostile snapshot and row frames must
produce no element, attribute breakout or event handler in
the top status markup, the data must stand escaped rather
than dropped, and ordinary collectors must still paint.

=head1 WHY IT EXISTS

The top status was painted through innerHTML with every
field unescaped, and indicator aliases, labels and icons
can come from remote or skill-supplied records, under a CSP
that allows inline script. That is stored XSS on every page
carrying the chrome.

=head1 WHEN TO USE

Run when the header script, the collectors stream frame
shape, or the status payload fields change.

=head1 HOW TO USE

prove -Ilib t/1170-issue544-top-status-xss.t

=head1 WHAT USES IT

The issue 544 TDD branch, reusing the t/1091 header driver.
Local-only, on the distribution exclusion list.

=head1 EXAMPLES

A status of <img src=x onerror=pwn()> paints as the escaped
text of that string; an ordinary alpha row still paints
under id status-alpha.
