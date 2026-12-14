use strict;
use warnings;

# Issue 401 pins: editor-served pages never receive the shared
# top chrome.
#
# The shared top chrome is emitted only by _top_chrome_html,
# reached through _render_page_html for rendered pages. Pages
# served through the editor path are built by the editor page
# builder and carry none of it: no indicator strip, no
# WebSocket wiring, no share link. These pins hold the chrome's
# presence on the two editor-served surfaces the mapping named
# (the home page, from t/1090 and t/1091's red set; the editor
# save response, from t/131's red set), hold issue 256's
# removal of the standalone connection label, and guard the
# rendered page's chrome against change.

use Cwd qw(getcwd);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use HTTP::Request::Common qw(GET POST);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use lib 'lib';
use lib 't/lib';

use Local::PSGITest;
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::Web::DancerApp;

# decoded_attr_value($value)
# Decodes one HTML attribute value the way a browser does
# before it uses the value (the t/131 shape).
sub decoded_attr_value {
    my ($value) = @_;
    return $value if !defined $value;
    $value =~ s/&lt;/</g;
    $value =~ s/&gt;/>/g;
    $value =~ s/&quot;/"/g;
    $value =~ s/&#39;/'/g;
    $value =~ s/&amp;/&/g;
    return $value;
}

# ------------------------------------------------------------------
# Part A: the editor-served home page carries the chrome.
# Fixture shape from t/1090 and t/1091 (WebSocketProbe home,
# in-process Web::App with a helper session).
# ------------------------------------------------------------------
my $home_a = Local::WebSocketProbe::make_home();
{
    local $ENV{HOME} = $home_a;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home_a);
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth  = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user(
        username => 'ws-helper',
        password => 'helper-pass',
        role     => 'helper',
    );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    $sessions->create(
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
    my $response = $app->handle(
        path        => '/',
        query       => '',
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1:7890' },
    );
    my ( $status, undef, $body ) = $response ? @{$response} : ();
    my $page = ( $status // 0 ) == 200 ? ( $body // '' ) : '';
    ok( $page ne '', 'setup: the editor-served home page renders' );

    ok( $page =~ /id="status-on-top"/,   'chrome: the top status area renders on the home page' );
    ok( $page =~ /id="status-server"/,   'chrome: the server context renders on the home page' );
    ok( $page =~ /id="status-datetime"/, 'chrome: the datetime renders on the home page' );

    my ($header_script) = $page =~
      m{<script src="/js/websocket\.js"></script>\s*<script>(.*?)</script>}s;
    ok( defined $header_script && $header_script =~ /D2WS\.connect/,
        'chrome: the header script is extractable from the home page, in t/1091 test 3 shape' );
    ok( $page =~ /D2WS\.subscribe\('ws:collectors'/,
        'chrome: the home page subscribes to the collectors stream' );
    ok( $page =~ /getElementById\('status-on-top'\)/,
        'chrome: the home page paints the top status area from the stream' );

    ok( $page !~ /id="status-ws-state"/,
        'issue 256 stands: no connection-state element is rendered' );
    ok( $page !~ /status-ws-state/,
        'issue 256 stands: no page wiring addresses a connection-state element' );
}

# ------------------------------------------------------------------
# Part B: the editor save response carries the share link, and
# the link opens the editor on the same saved source.
# Fixture shape from t/131 (hermetic home, PSGI through the
# real Dancer route table).
# ------------------------------------------------------------------
my $repo_root = getcwd();
my $home_b    = tempdir( CLEANUP => 1 );
{
    local $ENV{HOME} = $home_b;
    delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
    delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
    delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
    chdir $home_b or die "Unable to chdir to $home_b: $!";

    my $paths    = Developer::Dashboard::PathRegistry->new( home => $home_b );
    my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
    my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $app      = Developer::Dashboard::Web::App->new(
        auth     => $auth,
        config   => $config,
        pages    => $store,
        sessions => $sessions,
    );
    my $psgi_app = Developer::Dashboard::Web::DancerApp->build_psgi_app( app => $app );

    my $separator = ':' . ( '-' x 80 ) . ':';
    my $id        = 'team kpis/50% done #2';
    my $marker    = 'dd401-marker-alpha';
    my $instruction = join "\n",
      'TITLE: Special KPI',
      $separator,
      "BOOKMARK: $id",
      $separator,
      "HTML: <p>$marker</p>";
    my $expected_href = '/app/team%20kpis/50%25%20done%20%232';

    Local::PSGITest::test_psgi $psgi_app, sub {
        my ($cb) = @_;
        my $save = $cb->(
            POST 'http://127.0.0.1/',
            Content => [ instruction => $instruction, mode => 'edit' ],
        );
        is( $save->code, 200, 'setup: saving the special-character bookmark answers 200' );

        my ($share) = $save->content =~ /<a href="([^"]*)" id="share-url">/;
        $share = decoded_attr_value($share);
        ok( defined $share && $share ne '',
            'chrome: the editor save response carries a share link' );
        is( $share, $expected_href . '/edit',
            'chrome: the share link is the encoded editor URL' );

        my $edit = defined $share ? $cb->( GET 'http://127.0.0.1' . $share ) : undef;
        ok( $edit && $edit->code == 200 && $edit->content =~ /\Q$marker\E/,
            'chrome: the share link opens the editor on the same saved source' );

        my $save_play_count = () = $save->content =~ /id="play-button"/g;
        is( $save_play_count, 1,
            'minor: the root save response carries exactly one Play button' );

        # Part C: the rendered page's chrome stands as at master.
        my ($play) = $save->content =~ /data-play-url="([^"]*)"/;
        $play = decoded_attr_value($play);
        my $render = defined $play ? $cb->( GET 'http://127.0.0.1' . $play ) : undef;
        ok( $render && $render->content =~ /id="status-on-top"/,
            'rendered guard: the rendered page still carries the top status area' );
        ok( $render && $render->content =~ /id="share-url"/,
            'rendered guard: the rendered page still carries the share link' );
    };
    chdir $repo_root or die "Unable to chdir back to $repo_root: $!";
}

# ------------------------------------------------------------------
# Part D: the two Minors adjudicated in on PR 411.
# (1) A root editor page carries exactly one Play button, the
# wired one: the editor script addresses Play by
# getElementById('play-button'), so a second button with that
# id is never wired. (2) On a transient page with token URLs
# disabled, the chrome advertises no token share href; with
# tokens allowed, the share link stands.
# ------------------------------------------------------------------
sub root_home_page {
    my $home = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth  = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user(
        username => 'ws-helper',
        password => 'helper-pass',
        role     => 'helper',
    );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    $sessions->create(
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
    my $response = $app->handle(
        path        => '/',
        query       => '',
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1:7890' },
    );
    my ( $status, undef, $body ) = $response ? @{$response} : ();
    return ( $status // 0 ) == 200 ? ( $body // '' ) : '';
}

{
    delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
    my $page = root_home_page();
    my $play_count = () = $page =~ /id="play-button"/g;
    is( $play_count, 1,
        'minor: the root home page carries exactly one Play button, the wired one' );
    my ($share) = $page =~ /<a href="([^"]*)" id="share-url">/;
    ok( !defined $share || $share !~ /token=/,
        'minor: with token URLs disabled, the chrome advertises no token share href' );
}
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = '1';
    my $page = root_home_page();
    my ($share) = $page =~ /<a href="([^"]*)" id="share-url">/;
    ok( defined $share && $share =~ /token=/,
        'minor: with token URLs allowed, the transient page keeps its share link' );
}

done_testing();

__END__

=head1 NAME

t/1138-issue401-editor-chrome.t - pins for the shared top chrome on the editor-served pages

=head1 PURPOSE

Pin that the editor-served home page and the editor save
response carry the shared top chrome: the indicator strip,
the header WebSocket script, the collectors subscription,
the wiring that paints the top status area, and the share
link. Pin also that issue 256's removal of the standalone
connection label stands, that the rendered page's chrome is
unchanged, that a root editor page carries exactly one Play
button, and that the chrome advertises no token share href
while token URLs are disabled.

=head1 WHY IT EXISTS

The shared top chrome was emitted only on the rendered page
path, while editor pages were built by a separate builder
that carried none of it, so the home page, which is served
through the editor path, rendered with no indicator strip
and no WebSocket wiring, and the editor save response
carried no share link at all. Without a pin, a later change
to the editor page builder could drop the chrome from those
surfaces again, resurrect the connection label issue 256
removed, or add a second Play button that the editor script
never wires, with no test naming any of it.

=head1 WHEN TO USE

Run this file when the editor page builder, the shared top
chrome, the share link emission or the transient URL guard
changes.

=head1 HOW TO USE

Run it with prove from the repository root, with the built
library on the include path:

  prove -Ilib -Iblib/lib -Iblib/arch t/1138-issue401-editor-chrome.t

The home page parts boot the web application in-process
against a fixture home with a helper session and assert
against the served page; the save response parts drive the
real route table through PSGI against a hermetic home, save
a bookmark whose name carries spaces, a percent sign and a
hash, and follow the share link the response returns.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/. The
issue 401 verification cites its results beside the
neighbouring header and bookmark suites.

=head1 EXAMPLES

An editor page builder that omits the chrome fails the home
page pins for the status area, the header script and the
collectors subscription; a save response whose share link
is not the encoded editor URL fails the save pins, as does
one whose link opens the editor on different source. A
second Play button on a root editor page fails the count
pin, a token share href served while token URLs are
disabled fails the transient guard, and allowing token URLs
keeps the transient page's share link.

=cut
