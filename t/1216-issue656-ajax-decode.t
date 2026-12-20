# Issue 656 pins: one percent-decode for ajax and static, Unicode
# handler names, and error bodies that leak no absolute path.
#
# Trace on master b720b96dd (19 Dec 2026). The server percent-decodes
# PATH_INFO exactly once, as bytes, and DancerApp hands that path to
# authorize_request and dispatch_request unchanged (DancerApp.pm
# _request_args, and the /ajax and static routes calling
# dispatch_request). dispatch_request then decodes a SECOND time:
# App.pm line 932 uri_unescape on the ajax capture and line 941 on
# the static capture. So a wire %252F, which PATH_INFO carries as
# %2F, becomes a slash inside the app and executes a nested file the
# authorised spelling never named, while a double-encoded non-ASCII
# static name is mojibake after _utf8_text and 404s where the ASCII
# double-encoding still serves. Zipper.pm line 339 allows only ASCII
# handler names, so a Chinese or cafe-acute handler can be neither
# created through Ajax nor run when seeded, although the skill tree
# (PathRegistry validated_path_segments) already allows them.
# App.pm _legacy_ajax_response returns the raw validator $@ at 400,
# install path and all, and a saved handler is streamed at 200 with
# stdout and stderr on one writer before it runs, so a death, a
# compile error and a non-Perl failure all answer 200 and the stderr
# carries absolute home and install paths to the caller. The API-key
# allowlist (App.pm _api_route_registered, _authorize_api_request)
# is judged on the pre-second-decode spelling, exactly, per route.
#
# Ryan rulings, 19 Dec 2026: exactly one percent-decode everywhere,
# the documented ASCII second decode withdrawn; handler errors may
# reach the caller but absolute install or home paths and raw $@
# paths never do; failures are not 200. These pins do not prescribe
# the failure status beyond 400 or above, do not require the error
# text to survive, and do not require a literal percent in a handler
# name to be runnable: a clean refusal and the flat literal file are
# both honest answers to %252F, the nested file is not.
#
# Wire shape: most requests go through the real Dancer2 PSGI app
# and the repository harness, which hands PATH_INFO percent-decoded
# once as bytes, so the URLs below are wire spellings. That harness
# decode is an assumption about the real parser, and %2F, %00, dot
# segments and double-encoding are exactly where real parsers can
# normalise or reject differently, so the last cell set stands the
# product server itself up in a spawned child (the Starman handler
# on POSIX, Standalone on Windows, exactly as Web::Server chooses)
# and sends those spellings down a real socket. Probed on this box
# 19 Dec 2026: the Starman handler decodes PATH_INFO exactly once,
# a wire %2F arriving as a slash, %252F as %2F, dot segments kept
# whole and a %00 passed through, so the socket cells judge the app
# and not a parser accident.
#
# Ryan ruled both former TODO cells IN on 19 Dec 2026, so they are
# live gates. An ordinary handler that prints output and then dies
# answers a failure status, never 200 with the error appended, and
# no absolute path: AC4 as written, buffering the ordinary road is
# the price. The genuine singleton opt-in is real (a singleton
# request parameter, PageRuntime saved ajax) and a long-streaming
# or singleton contract is a named follow-up for Ryan, not a reason
# to leave the ordinary cell TODO; this cell carries no singleton.
# A symlink inside the saved ajax tree pointing outside it is
# refused, resolved containment as pages and static have it, the
# outside handler never executes: AC3, no residual.
# Still unpinned for Ryan: stderr on a zero exit; page CODE error
# bodies and the Dancer adapter raw $@ 500, which leak the same
# paths outside the ajax error bodies this ticket names.
#
# The token road is pinned for the AC facts only, honest either side
# of issue 546. On this master a caller-supplied transient CODE
# token executes when DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS opts
# in, _legacy_ajax_response answering a raw decode $@ at 400 and a
# token death streamed at 200 with the error appended. Issue 546,
# passed but not merged here, refuses caller-supplied transient CODE
# tokens in every mode and the legacy ajax token transport by name
# before decode. So no cell below requires token code to run: a
# named refusal and a clean failure status with no absolute path
# both pass, and a 200 death or any leaked path fails either way.

use strict;
use warnings;

use Cwd qw(abs_path);
use Digest::SHA qw(sha256_hex);
use Encode qw(encode);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use IO::Select ();
use IO::Socket::INET ();
use FindBin qw($Bin);
use Test::More;
use URI::Escape qw(uri_escape);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib "$Bin/lib";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Platform qw(command_in_path);
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::Zipper ();

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

my $paths   = Developer::Dashboard::PathRegistry->new( home => $home );
my $ajax    = File::Spec->catdir( $paths->dashboards_root, 'ajax' );
my $public  = File::Spec->catdir( $paths->dashboards_root, 'public', 'others' );
my $counts  = File::Spec->catdir( $home, 'counters656' );
my $windows = $^O eq 'MSWin32' ? 1 : 0;
make_path( $ajax, $public, $counts );

my $zh    = "\x{4e2d}\x{6587}";    # Chinese, two characters
my $cafe  = "caf\x{e9}";           # cafe with an acute e
my $zhurl = uri_escape( encode( 'UTF-8', $zh ) );
my $cafeurl = uri_escape( encode( 'UTF-8', $cafe ) );
my $zhdbl = $zhurl =~ s/%/%25/gr;
my $cafedbl = $cafeurl =~ s/%/%25/gr;

sub _write {
    my ( $path, $content ) = @_;
    my ( $volume, $dir ) = File::Spec->splitpath($path);
    make_path($dir) if defined $dir && $dir ne '';
    open my $fh, '>:raw', $path or die "seed $path: $!";
    print {$fh} $content;
    close $fh or die "seed $path: $!";
    return $path;
}

# A counter a handler can move only by really running. The path is
# spelt with forward slashes so the same handler text works in a
# Windows child, and it stands outside the dashboards tree so no
# route can serve or execute it.
sub _counter_path {
    my ($name) = @_;
    my $path = File::Spec->catfile( $counts, $name );
    $path =~ s{\\}{/}g;
    return $path;
}

sub _count {
    my ($name) = @_;
    my $path = _counter_path($name);
    return 0 if !-f $path;
    open my $fh, '<:raw', $path or die "counter $path: $!";
    my $text = do { local $/; <$fh> } // '';
    close $fh;
    return scalar grep { length } split /\n/, $text;
}

sub _perl_handler {
    my ( $marker, $counter ) = @_;
    return "open my \$c656, '>>', '" . _counter_path($counter) . "' or die \$!;\n"
      . "print {\$c656} qq{x\\n};\nclose \$c656;\nprint qq{$marker\\n};\n";
}

# Absolute paths no error body may carry: the temp home in every
# spelling a child or a module could print it in, the directory the
# loaded Zipper module stands in, and the tree above it. A relative
# module name or a bare file name is not judged here.
my @forbidden;
{
    my %seen;
    my $module = abs_path( $INC{'Developer/Dashboard/Zipper.pm'} ) || '';
    for my $path ( $home, abs_path($home), $paths->runtime_root,
        dirname($module), abs_path("$Bin/..") )
    {
        next if !defined $path || $path eq '';
        for my $spelling ( $path, $path =~ s{\\}{/}gr, $path =~ s{/}{\\}gr ) {
            push @forbidden, $spelling if !$seen{$spelling}++;
        }
    }
}

sub _leaks {
    my ($body) = @_;
    $body = '' if !defined $body;
    $body = encode( 'UTF-8', $body ) if utf8::is_utf8($body);
    my @hit = grep { index( $body, $_ ) >= 0 } @forbidden;
    return @hit ? $hit[0] : '';
}

# The API-key fixture stands before the app is built. The key is
# scoped by exact path, as the product judges it: one plain handler,
# the flat %2F spelling PATH_INFO carries for a wire %252F, and one
# Chinese handler named in text. The nested file behind the %2F
# spelling is deliberately not on the list.
_write(
    File::Spec->catfile( $paths->config_root, 'api.json' ),
    sprintf '{"machine656":{"secret":"%s","ajax":["/ajax/apiallowed656.pl",'
      . '"/ajax/team656%%2Finner656.pl","/ajax/\\u4e2d\\u6587api656.pl"]}}',
    sha256_hex('sekret656') );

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

require Developer::Dashboard::Web::DancerApp;
require HTTP::Request;
require Local::PSGITest;
my $psgi = Developer::Dashboard::Web::DancerApp->build_psgi_app( app => $app );

# One wire request. The URL is spelt as a browser or a machine
# client spells it; the harness percent-decodes PATH_INFO once, as
# the real server does. Returns status and body bytes, a death in
# the adapter standing as status 0 with the error, never a crash
# that takes the rest of the file with it.
sub _wire {
    my ( $url, @headers ) = @_;
    my $request = HTTP::Request->new( GET => $url, [@headers] );
    my $response = eval { Local::PSGITest::request( $psgi, $request ) };
    return ( 0, "adapter died: $@" ) if !$response;
    my $body = $response->content;
    $body = '' if !defined $body;
    $body = encode( 'UTF-8', $body ) if utf8::is_utf8($body);
    return ( $response->code, $body );
}

sub _admin { return _wire( 'http://127.0.0.1' . $_[0] ) }

sub _api {
    return _wire( 'http://203.0.113.7' . $_[0],
        'X-DD-Api-Key' => 'machine656', 'X-DD-Api-Secret' => 'sekret656' );
}

sub _short {
    my ($body) = @_;
    $body = '' if !defined $body;
    $body =~ s/\s+/ /g;
    return substr( $body, 0, 200 );
}

# -------------------------------------------------------------------
# Seeded ground, every premise asserted before a pin leans on it.
# -------------------------------------------------------------------
_write( "$ajax/team656/inner656.pl",   _perl_handler( 'NESTED656',  'nested' ) );
_write( "$ajax/team656%2Finner656.pl", _perl_handler( 'FLAT656',    'flat' ) );
_write( "$ajax/apiallowed656.pl",      _perl_handler( 'APIOK656',   'apiok' ) );
_write( File::Spec->catfile( $paths->dashboards_root, 'outside656.pl' ),
    _perl_handler( 'OUTSIDE656', 'outside' ) );
my $skill_ajax = File::Spec->catdir( $paths->skills_root, 'skill656', 'dashboards', 'ajax' );
_write( "$skill_ajax/deep656/inner656.pl", _perl_handler( 'SKILLNESTED656', 'skillnested' ) );
_write( $skill_ajax . '/' . encode( 'UTF-8', $zh . 'skill656.pl' ),
    _perl_handler( 'SKILLZH656', 'skillzh' ) );
_write( $ajax . '/' . encode( 'UTF-8', $zh . 'seed656.pl' ),
    _perl_handler( 'ZHSEED656', 'zhseed' ) );
_write( $ajax . '/' . encode( 'UTF-8', $cafe . 'seed656.pl' ),
    _perl_handler( 'CAFESEED656', 'cafeseed' ) );
_write( $ajax . '/' . encode( 'UTF-8', $zh . 'api656.pl' ),
    _perl_handler( 'ZHAPI656', 'zhapi' ) );

# ASCII content under a Chinese name on purpose: non-ASCII static
# content bytes are double-encoded by the response layer today,
# which is the 625 mojibake neighbour, not this ticket's decode
# count. The name is what is on trial here.
my $zh_static = "ZHSTATIC656\n";
_write( "$public/space name656.txt", "SPACE656\n" );
_write( $public . '/' . encode( 'UTF-8', $zh . '656.txt' ),   $zh_static );
_write( $public . '/' . encode( 'UTF-8', $cafe . '656.txt' ), "CAFESTATIC656\n" );
_write( "$public/lit%20name656.txt",  "LITSPACE656\n" );
_write( "$public/lit%2Fname656.txt",  "LITSLASH656\n" );
_write( "$public/deep656/inner656.txt", "STATICNESTED656\n" );
_write( File::Spec->catfile( $paths->dashboards_root, 'secret656.txt' ), "SECRET656\n" );

ok( -f "$ajax/team656/inner656.pl" && -f "$ajax/team656%2Finner656.pl"
      && -f "$public/space name656.txt" && -f "$public/lit%20name656.txt"
      && !-e "$public/lit name656.txt",
    '656 premise: the nested and flat handlers and the space and literal-percent static files all stand, and no space twin can answer for the literal' );

# -------------------------------------------------------------------
# AC1: Chinese and cafe handlers create and run. Creation is the
# product road, Ajax in a saved context exactly as PageRuntime sets
# it, and the emitted URL is the one requested.
# -------------------------------------------------------------------
sub _create {
    my ( $file, $code ) = @_;
    local $Developer::Dashboard::Zipper::AJAX_CONTEXT = {
        source               => 'saved',
        page_id              => 'page656',
        runtime_root         => $paths->runtime_root,
        paths                => $paths,
        allow_transient_urls => 0,
    };
    my $out = '';
    open my $fh, '>', \$out or die "capture: $!";
    my $old = select $fh;
    my $ok  = eval {
        Developer::Dashboard::Zipper::Ajax(
            jvar => 'configs.x', type => 'text', file => $file, code => $code );
        1;
    };
    my $error = $@;
    select $old;
    close $fh;
    my ($url) = $out =~ m{set_chain_value\(configs,'x','([^']+)'\)};
    return ( $ok ? 1 : 0, $url, $error );
}

for my $case (
    [ 'plain ASCII control', 'ascii656.pl',             'ASCIICREATED656', 'asciicreated' ],
    [ 'Chinese',       $zh . '656.pl',            'ZHCREATED656',    'zhcreated' ],
    [ 'cafe-acute',    $cafe . '656.pl',          'CAFECREATED656',  'cafecreated' ],
    [ 'Chinese nested cafe', $zh . '/' . $cafe . 'deep656.pl', 'ZHDEEP656', 'zhdeep' ],
  )
{
    my ( $label, $file, $marker, $counter ) = @{$case};
    my ( $created, $url, $error ) = _create( $file, _perl_handler( $marker, $counter ) );
    ok( $created && defined $url && $url =~ m{\A/ajax/[\x21-\x7e]+\z},
        "656 AC1: a $label handler is created through Ajax and the emitted URL is plain ASCII wire spelling" )
      or diag "created=$created url=" . ( $url // '-' ) . " error=" . _short($error);
    my ( $code, $body ) = defined $url ? _admin($url) : ( 0, 'no url emitted' );
    ok( $code == 200 && index( $body, $marker ) >= 0 && _count($counter) == 1,
        "656 AC1: the created $label handler runs at its own emitted URL, marker answered and its counter moved exactly once" )
      or diag "answered $code counter=" . _count($counter) . ' ' . _short($body);
}

# The same road whole: a saved page whose CODE calls Ajax, rendered
# by the real app. The handler name is spelt with escapes in the
# CODE text, so the instruction encoding is not what is on trial.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    for my $case (
        [ 'pageascii656', 'plain ASCII control', q{'pageascii656.pl'}, 'PAGEASCII656', 'pageascii' ],
        [ 'pagezh656', 'Chinese', q{"\x{4e2d}\x{6587}page656.pl"}, 'PAGEZH656', 'pagezh' ],
      )
    {
        my ( $id, $label, $filearg, $marker, $counter ) = @{$case};
        my $code = _perl_handler( $marker, $counter );
        $code =~ s/\n/ /g;
        _write(
            File::Spec->catfile( $paths->dashboards_root, $id ),
            "TITLE: P656\n$sep\nBOOKMARK: $id\n$sep\n"
              . "HTML: <script>var configs={};</script>\n$sep\n"
              . "CODE1: Ajax jvar => 'configs.x', type => 'text', code => q{ $code }, file => $filearg;\n" );
        my ( $code_status, $page ) = _admin("/app/$id");
        my ($url) = $page =~ m{set_chain_value\(configs,'x','([^']+)'\)};
        my ( $status, $body ) = defined $url ? _admin($url) : ( 0, 'no url in page' );
        ok( $code_status == 200 && defined $url && $status == 200
              && index( $body, $marker ) >= 0 && _count($counter) == 1,
            "656 AC1: a saved page render creates the $label handler and its emitted URL runs it, counter moved once" )
          or diag "page $code_status url=" . ( $url // '-' )
          . " run $status counter=" . _count($counter) . ' ' . _short($body);
    }
}

# Pre-seeded names, independently single-encoded, saved and skill.
for my $case (
    [ 'Chinese saved', "/ajax/${zhurl}seed656.pl",    'ZHSEED656',   'zhseed' ],
    [ 'cafe saved',    "/ajax/${cafeurl}seed656.pl",  'CAFESEED656', 'cafeseed' ],
    [ 'Chinese skill', "/ajax/skill656/${zhurl}skill656.pl", 'SKILLZH656', 'skillzh' ],
  )
{
    my ( $label, $url, $marker, $counter ) = @{$case};
    my ( $status, $body ) = _admin($url);
    ok( $status == 200 && index( $body, $marker ) >= 0 && _count($counter) == 1,
        "656 AC1: a pre-seeded $label handler runs at its single-encoded URL" )
      or diag "answered $status counter=" . _count($counter) . ' ' . _short($body);
}

# -------------------------------------------------------------------
# AC2: %252F never executes a different file. The direct and the
# single-%2F controls run first and move the nested counter, so the
# double-encoded cells judge a file known to be reachable.
# -------------------------------------------------------------------
{
    my ( $status, $body ) = _admin('/ajax/team656/inner656.pl');
    ok( $status == 200 && index( $body, 'NESTED656' ) >= 0 && _count('nested') == 1,
        '656 AC2 control: the nested handler runs at its plain URL' )
      or diag "answered $status " . _short($body);

    ( $status, $body ) = _admin('/ajax/team656%2Finner656.pl');
    ok( $status == 200 && index( $body, 'NESTED656' ) >= 0 && _count('nested') == 2,
        '656 AC2 control: a wire single %2F is the server one decode, PATH_INFO carries the slash and the nested handler runs legitimately' )
      or diag "answered $status counter=" . _count('nested') . ' ' . _short($body);

    for my $spelling ( '%252F', '%252f' ) {
        my $before = _count('nested');
        my ( $code, $answer ) = _admin("/ajax/team656${spelling}inner656.pl");
        ok( _count('nested') == $before && index( $answer, 'NESTED656' ) < 0
              && ( $code >= 400 || ( $code == 200 && index( $answer, 'FLAT656' ) >= 0 ) ),
            "656 AC2: a wire $spelling never executes the nested file, it is refused cleanly or answers the flat literal name alone" )
          or diag "answered $code nested $before to " . _count('nested') . ' ' . _short($answer);
    }

    my $before = _count('nested');
    my ( $code, $answer ) = _admin('/ajax/team656%25252Finner656.pl');
    ok( _count('nested') == $before && index( $answer, 'NESTED656' ) < 0 && $code >= 400,
        '656 AC2 guard: a triple-encoded slash executes nothing and is refused' )
      or diag "answered $code " . _short($answer);

    ( $status, $body ) = _admin('/ajax/skill656/deep656/inner656.pl');
    ok( $status == 200 && index( $body, 'SKILLNESTED656' ) >= 0 && _count('skillnested') == 1,
        '656 AC2 control: the nested skill handler runs at its plain URL' )
      or diag "answered $status " . _short($body);
    ( $code, $answer ) = _admin('/ajax/skill656/deep656%252Finner656.pl');
    ok( _count('skillnested') == 1 && index( $answer, 'SKILLNESTED656' ) < 0 && $code >= 400,
        '656 AC2: a wire %252F into the skill tree never executes the nested skill handler, the one decode stands at the shared dispatch' )
      or diag "answered $code counter=" . _count('skillnested') . ' ' . _short($answer);
}

# The legacy query road names the same tree: one query decode, no
# second, and a Chinese name runs there too.
{
    my $before = _count('nested');
    my ( $status, $body ) = _admin('/ajax?file=team656%252Finner656.pl&type=text');
    ok( _count('nested') == $before && index( $body, 'NESTED656' ) < 0
          && ( $status >= 400 || ( $status == 200 && index( $body, 'FLAT656' ) >= 0 ) ),
        '656 AC2: a double-encoded query file value never executes the nested handler' )
      or diag "answered $status " . _short($body);
    ( $status, $body ) = _admin("/ajax?file=${zhurl}seed656.pl&type=text");
    ok( $status == 200 && index( $body, 'ZHSEED656' ) >= 0,
        '656 AC1: a Chinese handler runs through the legacy query file road as well as its path' )
      or diag "answered $status " . _short($body);
}

# The API key is scoped by exact path. Its listed flat %2F spelling
# must not become the unlisted nested file, and a Chinese handler
# named in the allowlist text must be the file the key runs.
{
    my ( $status, $body ) = _api('/ajax/apiallowed656.pl');
    ok( $status == 200 && index( $body, 'APIOK656' ) >= 0 && _count('apiok') == 1,
        '656 AC2 control: the API key runs the plain handler it lists' )
      or diag "answered $status " . _short($body);

    my $before = _count('nested');
    ( $status, $body ) = _api('/ajax/team656/inner656.pl');
    ok( $status >= 400 && _count('nested') == $before && index( $body, 'NESTED656' ) < 0,
        '656 AC2 premise: the API key does not allow the nested handler at its plain URL' )
      or diag "answered $status " . _short($body);

    ( $status, $body ) = _api('/ajax/team656%252Finner656.pl');
    ok( _count('nested') == $before && index( $body, 'NESTED656' ) < 0
          && ( $status >= 400 || ( $status == 200 && index( $body, 'FLAT656' ) >= 0 ) ),
        '656 AC2: the listed flat spelling with a wire %252F never executes the unlisted nested file, authorisation and execution name one file' )
      or diag "answered $status nested $before to " . _count('nested') . ' ' . _short($body);

    ( $status, $body ) = _api("/ajax/${zhurl}api656.pl");
    ok( $status == 200 && index( $body, 'ZHAPI656' ) >= 0 && _count('zhapi') == 1,
        '656 AC1 and AC2: an API key listing a Chinese handler in text runs exactly that handler through the Dancer seam, bytes meeting text once' )
      or diag "answered $status counter=" . _count('zhapi') . ' ' . _short($body);
}

# -------------------------------------------------------------------
# AC3: traversal refused, every spelling, the outside handler known
# runnable by its counter standing ready and never moving. The
# refusal and the error body are judged apart, so a leak cannot
# hide behind a refusal and a refusal cannot hide behind a leak.
# -------------------------------------------------------------------
{
    my $outside_abs = File::Spec->catfile( $paths->dashboards_root, 'outside656.pl' );
    $outside_abs =~ s{\\}{/}g;
    my @attacks = (
        [ 'plain parent',        '/ajax/../outside656.pl' ],
        [ 'single-encoded dots', '/ajax/%2e%2e/outside656.pl' ],
        [ 'double-encoded dots', '/ajax/%252e%252e/outside656.pl' ],
        [ 'encoded slash parent', '/ajax/..%2Foutside656.pl' ],
        [ 'backslash parent',    '/ajax/..%5Coutside656.pl' ],
        [ 'absolute path',       '/ajax/' . uri_escape($outside_abs) ],
        [ 'drive spelling',      '/ajax/C%3A%2Foutside656.pl' ],
        [ 'NUL suffix',          '/ajax/apiallowed656.pl%00.txt' ],
        [ 'newline in name',     '/ajax/bad%0Aname656.pl' ],
        [ 'Chinese parent',      "/ajax/${zhurl}/../../outside656.pl" ],
    );
    for my $attack (@attacks) {
        my ( $label, $url ) = @{$attack};
        my ( $status, $body ) = _admin($url);
        ok( $status >= 400 && _count('outside') == 0 && index( $body, 'OUTSIDE656' ) < 0,
            "656 AC3: $label is refused and the outside handler never runs" )
          or diag "answered $status counter=" . _count('outside') . ' ' . _short($body);
    }

    for my $case (
        [ 'parent',        '../evil656.pl' ],
        [ 'Chinese parent', $zh . '/../../evil656.pl' ],
        [ 'backslash',     '..\\evil656.pl' ],
        [ 'absolute',      $outside_abs ],
        [ 'control',       "bad\x00evil656.pl" ],
      )
    {
        my ( $label, $file ) = @{$case};
        my ( $created, $url, $error ) = _create( $file, _perl_handler( 'EVIL656', 'evil' ) );
        ok( !$created
              && !-e File::Spec->catfile( $paths->dashboards_root, 'evil656.pl' )
              && _count('evil') == 0,
            "656 AC3: Ajax creation refuses a $label handler name and writes nothing outside the tree" )
          or diag "created=$created url=" . ( $url // '-' );
    }
}

# -------------------------------------------------------------------
# AC4: no install or home path in any error body, and a failure is
# never 200. No stdout stands before these deaths, so delaying the
# headers until the first byte or the exit passes as honestly as
# buffering whole. The error text itself is not required to survive.
# -------------------------------------------------------------------
{
    _write( "$ajax/ok656.pl", _perl_handler( 'OK656', 'ok' ) );
    my ( $status, $body ) = _admin('/ajax/ok656.pl');
    ok( $status == 200 && $body eq "OK656\n",
        '656 AC4 control: a succeeding handler still answers 200 with its output whole and nothing added' )
      or diag "answered $status " . _short($body);

    ( $status, $body ) = _admin('/ajax/missing656.pl');
    ok( $status >= 400 && _leaks($body) eq '',
        '656 AC4 guard: a missing handler is refused with no absolute path in the body' )
      or diag "answered $status " . _short($body);

    # The raw module death really does carry the install path, so
    # the handler cell below cannot pass by the error being clean
    # before the app ever touches it.
    my $raw = do {
        my $ok = eval {
            Developer::Dashboard::Zipper::saved_ajax_file_path(
                file => '../x656.pl', runtime_root => $paths->runtime_root );
            1;
        };
        $ok ? '' : $@;
    };
    ok( _leaks($raw) ne '',
        '656 AC4 premise: the raw product-module death carries an absolute install path before any sanitising' )
      or diag 'raw error: ' . _short($raw);

    _write( "$ajax/die656.pl", q{die "BOOM656 plain death";} . "\n" );
    _write( "$ajax/mod656.pl",
        q{Developer::Dashboard::Zipper::saved_ajax_file_path(file => '../x656.pl', runtime_root => $ENV{DEVELOPER_DASHBOARD_RUNTIME_ROOT} || '.');}
          . "\n" );
    _write( "$ajax/syn656.pl",  "my \$broken656 = ;\n" );
    _write( "$ajax/exit656.pl", "exit 3;\n" );

    for my $case (
        [ 'a plain handler death',            '/ajax/die656.pl' ],
        [ 'a product-module death',           '/ajax/mod656.pl' ],
        [ 'a compile error',                  '/ajax/syn656.pl' ],
        [ 'a silent non-zero exit',           '/ajax/exit656.pl' ],
        [ 'an invalid handler name',          '/ajax/bad%20name656.pl' ],
        [ 'a traversal refusal',              '/ajax/../outside656.pl' ],
        [ 'a double-encoded traversal',       '/ajax/%252e%252e/outside656.pl' ],
      )
    {
        my ( $label, $url ) = @{$case};
        my ( $code, $answer ) = _admin($url);
        ok( $code >= 400 && _leaks($answer) eq '',
            "656 AC4: $label answers a failure status, never 200, with no absolute install or home path in the body" )
          or diag "answered $code leak=" . _leaks($answer) . ' ' . _short($answer);
    }

    # Non-Perl, the interpreter every platform carries: a shell
    # script on POSIX, a command script on Windows. The success
    # control proves the interpreter runs before the failure cell
    # leans on its stderr, which names the script by its absolute
    # home path exactly as a real failing script does.
    my ( $ok_name, $boom_name ) = $windows ? ( 'shok656.cmd', 'shboom656.cmd' ) : ( 'shok656.sh', 'shboom656.sh' );
    if ($windows) {
        _write( "$ajax/$ok_name",   "\@echo SHOK656\r\n\@exit /b 0\r\n" );
        _write( "$ajax/$boom_name", "\@echo SHERR656 %~f0 1>&2\r\n\@exit /b 3\r\n" );
    }
    else {
        _write( "$ajax/$ok_name",   "#!/bin/sh\necho SHOK656\nexit 0\n" );
        _write( "$ajax/$boom_name", "#!/bin/sh\necho \"SHERR656 \$0\" 1>&2\nexit 3\n" );
        chmod 0755, "$ajax/$ok_name", "$ajax/$boom_name";
    }
    ( $status, $body ) = _admin("/ajax/$ok_name");
    ok( $status == 200 && index( $body, 'SHOK656' ) >= 0,
        '656 AC4 control: a succeeding non-Perl handler runs and answers 200' )
      or diag "answered $status " . _short($body);
    ( $status, $body ) = _admin("/ajax/$boom_name");
    ok( $status >= 400 && _leaks($body) eq '',
        '656 AC4: a non-Perl handler failing with its absolute home path on stderr answers a failure status and the path never reaches the caller' )
      or diag "answered $status leak=" . _leaks($body) . ' ' . _short($body);

  SKIP: {
        skip 'neither python3 nor python is in PATH on this machine, the Python traceback cell cannot run and a skip is not a pass', 1
          if !command_in_path('python3') && !command_in_path('python');
        _write( "$ajax/boom656.py",
            "import sys\nprint('PYERR656 ' + __file__, file=sys.stderr)\nsys.exit(3)\n" );
        my ( $code, $answer ) = _admin('/ajax/boom656.py');
        ok( $code >= 400 && _leaks($answer) eq '',
            '656 AC4: a Python handler failing with its absolute home path on stderr answers a failure status and the path never reaches the caller' )
          or diag "answered $code leak=" . _leaks($answer) . ' ' . _short($answer);
    }

  SKIP: {
        skip 'a missing shebang interpreter is a POSIX launch shape, Windows never executes an arbitrary shebang', 1
          if $windows;
        _write( "$ajax/nointerp656", "#!/nonexistent656/interpreter\necho NEVER656\n" );
        chmod 0755, "$ajax/nointerp656";
        my ( $code, $answer ) = _admin('/ajax/nointerp656');
        ok( $code >= 400 && _leaks($answer) eq '' && index( $answer, 'NEVER656' ) < 0,
            '656 AC4: a handler whose interpreter cannot launch answers a failure status, never a 200 stream carrying the raw launch error and its absolute path' )
          or diag "answered $code leak=" . _leaks($answer) . ' ' . _short($answer);
    }
}

# -------------------------------------------------------------------
# AC5: static, one decode, ASCII and non-ASCII alike. The literal
# percent files are the strong proof: one decode of a wire %2520
# names the file with %20 in its name, a second decode walks past it.
# -------------------------------------------------------------------
{
    for my $case (
        [ 'ASCII space', '/others/space%20name656.txt',      "SPACE656\n" ],
        [ 'Chinese',     "/others/${zhurl}656.txt",          $zh_static ],
        [ 'cafe-acute',  "/others/${cafeurl}656.txt",        "CAFESTATIC656\n" ],
        [ 'nested single %2F', '/others/deep656%2Finner656.txt', "STATICNESTED656\n" ],
      )
    {
        my ( $label, $url, $want ) = @{$case};
        my ( $status, $body ) = _admin($url);
        ok( $status == 200 && $body eq $want,
            "656 AC5 control: a single-encoded $label static file serves 200 with its exact bytes" )
          or diag "answered $status " . _short($body);
    }

    my ( $ascii_status, $ascii_body ) = _admin('/others/space%2520name656.txt');
    ok( $ascii_status >= 400 && index( $ascii_body, 'SPACE656' ) < 0,
        '656 AC5: a double-encoded ASCII static name is not served, the second decode is gone' )
      or diag "answered $ascii_status " . _short($ascii_body);
    my ( $zh_status, $zh_body ) = _admin("/others/${zhdbl}656.txt");
    ok( $zh_status >= 400 && index( $zh_body, 'ZHSTATIC656' ) < 0,
        '656 AC5: a double-encoded Chinese static name is not served' )
      or diag "answered $zh_status " . _short($zh_body);
    my ( $cafe_status, $cafe_body ) = _admin("/others/${cafedbl}656.txt");
    ok( $cafe_status >= 400 && index( $cafe_body, 'CAFESTATIC656' ) < 0,
        '656 AC5: a double-encoded cafe static name is not served' )
      or diag "answered $cafe_status " . _short($cafe_body);
    ok( $ascii_status == $zh_status && $ascii_status == $cafe_status,
        '656 AC5: double-encoding meets one consistent status for ASCII, Chinese and cafe names alike' )
      or diag "ascii $ascii_status chinese $zh_status cafe $cafe_status";

    for my $case (
        [ 'literal %20', '/others/lit%2520name656.txt', "LITSPACE656\n" ],
        [ 'literal %2F', '/others/lit%252Fname656.txt', "LITSLASH656\n" ],
      )
    {
        my ( $label, $url, $want ) = @{$case};
        my ( $status, $body ) = _admin($url);
        ok( $status == 200 && $body eq $want,
            "656 AC5: one decode names the $label file itself and serves its exact bytes, never a second decode past it" )
          or diag "answered $status " . _short($body);
    }

    my ( $status, $body ) = _admin('/others/deep656%252Finner656.txt');
    ok( $status >= 400 && index( $body, 'STATICNESTED656' ) < 0,
        '656 AC5: a wire %252F never serves the nested static file' )
      or diag "answered $status " . _short($body);

    for my $case (
        [ 'plain parent',        '/others/../../secret656.txt' ],
        [ 'single-encoded dots', '/others/%2e%2e/%2e%2e/secret656.txt' ],
        [ 'double-encoded dots', '/others/%252e%252e/%252e%252e/secret656.txt' ],
        [ 'absolute spelling',   '/others/%2Fetc%2Fpasswd' ],
        [ 'backslash parent',    '/others/..%5C..%5Csecret656.txt' ],
      )
    {
        my ( $label, $url ) = @{$case};
        my ( $code, $answer ) = _admin($url);
        ok( $code >= 400 && index( $answer, 'SECRET656' ) < 0 && _leaks($answer) eq '',
            "656 AC3 and AC5: static $label is refused, the secret never serves and no absolute path leaks" )
          or diag "answered $code " . _short($answer);
    }

  SKIP: {
        my $link = "$public/link656.txt";
        my $made = eval {
            symlink( File::Spec->catfile( $paths->dashboards_root, 'secret656.txt' ), $link ) ? 1 : 0;
        };
        skip 'this machine does not allow the test to create a symlink, the static containment cell cannot run', 1
          if !$made;
        my ( $code, $answer ) = _admin('/others/link656.txt');
        ok( $code >= 400 && index( $answer, 'SECRET656' ) < 0,
            '656 AC3 guard: a symlink inside the public tree pointing outside it never serves, resolved containment stands' )
          or diag "answered $code " . _short($answer);
    }
}

# -------------------------------------------------------------------
# Skill-context creation and skill static. A skill page sets the
# Ajax context with source skill, the skill directory as its runtime
# root and its own name (PageRuntime, the run_code context), and the
# emitted URL carries the skill segment: its own encoding road, not
# the saved one with a prefix painted on. Skill js and css stand
# under the same shared static decode, reached through the skill
# route resolution, so one literal and one double-encoded cell each
# prove the count there too.
# -------------------------------------------------------------------
sub _create_skill {
    my ( $file, $code ) = @_;
    local $Developer::Dashboard::Zipper::AJAX_CONTEXT = {
        source               => 'skill',
        page_id              => 'skillpage656',
        runtime_root         => File::Spec->catdir( $paths->skills_root, 'skill656' ),
        skill_name           => 'skill656',
        paths                => $paths,
        allow_transient_urls => 0,
    };
    my $out = '';
    open my $fh, '>', \$out or die "capture: $!";
    my $old = select $fh;
    my $ok  = eval {
        Developer::Dashboard::Zipper::Ajax(
            jvar => 'configs.x', type => 'text', file => $file, code => $code );
        1;
    };
    my $error = $@;
    select $old;
    close $fh;
    my ($url) = $out =~ m{set_chain_value\(configs,'x','([^']+)'\)};
    return ( $ok ? 1 : 0, $url, $error );
}

for my $case (
    [ 'plain ASCII control', 'skillascii656.pl',    'SKILLASCIICREATED656', 'skillasciicreated' ],
    [ 'Chinese',             $zh . 'made656.pl',    'SKILLZHCREATED656',    'skillzhcreated' ],
    [ 'cafe-acute',          $cafe . 'made656.pl',  'SKILLCAFECREATED656',  'skillcafecreated' ],
  )
{
    my ( $label, $file, $marker, $counter ) = @{$case};
    my ( $created, $url, $error ) = _create_skill( $file, _perl_handler( $marker, $counter ) );
    ok( $created && defined $url && $url =~ m{\A/ajax/skill656/[\x21-\x7e]+\z},
        "656 AC1: a $label handler is created through Ajax in a skill context and the emitted URL names the skill in plain ASCII wire spelling" )
      or diag "created=$created url=" . ( $url // '-' ) . " error=" . _short($error);
    my ( $code, $body ) = defined $url ? _admin($url) : ( 0, 'no url emitted' );
    ok( $code == 200 && index( $body, $marker ) >= 0 && _count($counter) == 1,
        "656 AC1: the skill-created $label handler runs at its own emitted URL, marker answered and its counter moved exactly once" )
      or diag "answered $code counter=" . _count($counter) . ' ' . _short($body);
}

{
    my $skill_public = File::Spec->catdir( $paths->skills_root, 'skill656', 'dashboards', 'public' );
    _write( "$skill_public/js/plain656.js",      "SKILLJS656\n" );
    _write( "$skill_public/js/space name656.js", "SKILLJSSPACE656\n" );
    _write( "$skill_public/js/lit%20name656.js", "SKILLJSLIT656\n" );
    _write( "$skill_public/css/plain656.css",      "SKILLCSS656\n" );
    _write( "$skill_public/css/space name656.css", "SKILLCSSSPACE656\n" );
    _write( "$skill_public/css/lit%20name656.css", "SKILLCSSLIT656\n" );

    for my $case (
        [ 'js',  'SKILLJS656',  'SKILLJSSPACE656',  'SKILLJSLIT656' ],
        [ 'css', 'SKILLCSS656', 'SKILLCSSSPACE656', 'SKILLCSSLIT656' ],
      )
    {
        my ( $type, $plain, $space, $lit ) = @{$case};
        my ( $status, $body ) = _admin("/$type/skill656/plain656.$type");
        ok( $status == 200 && index( $body, $plain ) >= 0,
            "656 AC5 control: a plain skill $type file serves through the skill route" )
          or diag "answered $status " . _short($body);
        ( $status, $body ) = _admin("/$type/skill656/lit%2520name656.$type");
        ok( $status == 200 && index( $body, $lit ) >= 0,
            "656 AC5: one decode names the skill $type literal percent file itself, never a second decode past it" )
          or diag "answered $status " . _short($body);
        ( $status, $body ) = _admin("/$type/skill656/space%2520name656.$type");
        ok( $status >= 400 && index( $body, $space ) < 0,
            "656 AC5: a double-encoded skill $type name is not served, the shared static decode counts once in the skill tree too" )
          or diag "answered $status " . _short($body);
    }
}

# -------------------------------------------------------------------
# The token ajax road, AC facts only. The opt-in environment stands
# set for these cells, the most permissive mode this master has, so
# a refusal here is a real refusal and not the default deny. Token
# execution success is deliberately never required: issue 546
# refuses caller-supplied transient CODE tokens in every mode, the
# legacy ajax token transport by name before decode, and a pin that
# demanded the marker would red on that merge for doing the right
# thing. What is required either side of 546: no absolute install
# or home path in any answer, and a dying or malformed token never
# answers 200.
# -------------------------------------------------------------------
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = '1';
    require Developer::Dashboard::Codec;
    my $token_url = sub {
        my ($code) = @_;
        return '/ajax?type=text&token='
          . uri_escape( Developer::Dashboard::Codec::encode_payload($code) );
    };

    my ( $status, $body ) = _admin( $token_url->(q{print "TOKENOK656\n";}) );
    ok( ( $status == 200 && index( $body, 'TOKENOK656' ) >= 0 )
          || ( $status >= 400 && index( $body, 'TOKENOK656' ) < 0 ),
        '656 AC4 premise: a sound token either runs whole in the opt-in mode or is refused whole by name, never a half answer, so the failure cells below judge a road known to be reached' )
      or diag "answered $status " . _short($body);
    diag "656 token road on this tree: sound token answered $status";

    my $dying = q{Developer::Dashboard::Zipper::saved_ajax_file_path(file => '../x656.pl', runtime_root => $ENV{DEVELOPER_DASHBOARD_RUNTIME_ROOT} || '.');};
    ( $status, $body ) = _admin( $token_url->($dying) );
    ok( $status >= 400 && _leaks($body) eq '',
        '656 AC4: a dying token handler answers a failure status, never a 200 stream with the error appended, and no absolute install or home path reaches the caller' )
      or diag "answered $status leak=" . _leaks($body) . ' ' . _short($body);

    ( $status, $body ) = _admin( $token_url->(q{die "BOOM656 token death";}) );
    ok( $status >= 400 && _leaks($body) eq '',
        '656 AC4: a plain token death answers a failure status with no absolute path in the body' )
      or diag "answered $status leak=" . _leaks($body) . ' ' . _short($body);

    ( $status, $body ) = _admin('/ajax?type=text&token=notarealtoken656');
    ok( $status >= 400 && _leaks($body) eq '',
        '656 AC4: a malformed token is refused with a failure status and no raw decode error carrying an absolute path' )
      or diag "answered $status leak=" . _leaks($body) . ' ' . _short($body);
}

# -------------------------------------------------------------------
# The two ruled cells, Ryan 19 Dec 2026, both IN and live.
# Ordinary output-then-death is a failure status, never 200,
# buffering the ordinary road; singleton or long-streaming is a
# named follow-up. The ajax symlink escape is refused with
# resolved containment, outside handler never executes.
# -------------------------------------------------------------------
{
    _write( "$ajax/partial656.pl",
        "print qq{PARTIAL656\\n};\n" . q{die "BOOM656 after output";} . "\n" );
    ok( -f "$ajax/partial656.pl",
        '656 premise: the output-then-death handler stands seeded, output first and a death after it' );
    my ( $status, $body ) = _admin('/ajax/partial656.pl');
    diag "656 output-then-death on this tree: answered $status";
    ok( $status >= 400 && _leaks($body) eq '',
        '656 AC4: a handler that prints output and then dies answers a failure status, never 200, with no absolute path in the body' )
      or diag "answered $status leak=" . _leaks($body) . ' ' . _short($body);

  SKIP: {
        my $target = File::Spec->catfile( $paths->dashboards_root, 'linktarget656.pl' );
        _write( $target, _perl_handler( 'LINKTARGET656', 'linktarget' ) );
        my $made = eval { symlink( $target, "$ajax/link656.pl" ) ? 1 : 0 };
        skip 'this machine does not allow the test to create a symlink, the ajax containment cells cannot run', 2
          if !$made;
        ok( -l "$ajax/link656.pl" && _count('linktarget') == 0,
            '656 premise: a symlink inside the saved ajax tree points at a runnable handler outside it, its counter unmoved' );
        my ( $code, $answer ) = _admin('/ajax/link656.pl');
        diag "656 ajax symlink on this tree: answered $code counter=" . _count('linktarget');
        ok( $code >= 400 && _count('linktarget') == 0 && index( $answer, 'LINKTARGET656' ) < 0,
            '656 AC3: a symlink inside the saved ajax tree pointing outside it never executes, resolved containment as pages and static have it' )
          or diag "answered $code counter=" . _count('linktarget') . ' ' . _short($answer);
    }
}

# -------------------------------------------------------------------
# Hugo medium, PR674 a88b77bd: the ordinary buffered road held
# every stdout chunk uncapped, writer always true, so a large or
# input-amplifiable handler grew server memory without bound per
# concurrent request and a gone client was never noticed. Safety
# gates. The cap VALUE is Ryan/Yusuf product choice; this pin only
# demands a hard ceiling below 64 MiB (8-16 MiB recommended, the
# stderr cap is 256K and a 1 MiB ordinary answer must still work),
# failure status, small body, and the child stopped rather than
# buffered whole then discarded - its finished counter proves it.
# The wall-clock half is the next block, Hugo's residual medium.
# -------------------------------------------------------------------
{
    _write( "$ajax/bigok656.pl",
        q{print 'x' x 1_048_576; print qq{BIGOK656\n};} . "\n" );
    my ( $status, $body ) = _admin('/ajax/bigok656.pl');
    ok( $status == 200 && index( $body, 'BIGOK656' ) >= 1_048_576,
        '656 control: a 1 MiB ordinary handler answer still succeeds whole, the stdout ceiling is not a tiny one' )
      or diag "answered $status bytes=" . length $body;

    _write( "$ajax/huge656.pl",
        q{$| = 1; my $chunk = 'y' x 65_536; print $chunk for 1 .. 1024;}
          . "open my \$c656, '>>', '" . _counter_path('hugefinished') . "' or die \$!;\n"
          . q{print {$c656} qq{x\n}; close $c656; print qq{HUGEEND656\n};} . "\n" );
    ( $status, $body ) = _admin('/ajax/huge656.pl');
    diag "656 huge ordinary handler: answered $status bytes=" . length($body)
      . " finished=" . _count('hugefinished');
    ok( $status >= 400 && length($body) < 1_048_576 && _leaks($body) eq '',
        '656 safety: an ordinary handler printing 64 MiB answers a failure status with a small body and no absolute path, never the whole output held and served' )
      or diag "answered $status bytes=" . length($body) . ' leak=' . _leaks($body);
    ok( _count('hugefinished') == 0,
        '656 safety: the over-ceiling child is stopped at the ceiling, not run to completion and discarded after buffering whole' )
      or diag "finished counter=" . _count('hugefinished');

    # Yusuf proof flag: Wide character in setenv. A Chinese handler
    # request must encode its environment once, silently.
    my @warned;
    my ( $wstatus, $wbody );
    {
        local $SIG{__WARN__} = sub { push @warned, $_[0] };
        ( $wstatus, $wbody ) = _admin("/ajax/${zhurl}seed656.pl");
    }
    ok( $wstatus == 200 && !grep( {/Wide character/} @warned ),
        '656: a Chinese handler runs with no Wide character warning from environment encoding' )
      or diag "answered $wstatus warnings=@warned";
}


# -------------------------------------------------------------------
# Hugo residual medium, PR674 b1617270, as ruled by Ryan 19 Dec
# 2026 (~/workspace/d2/ryan/records/ruling-656-deadline-2026-12-19.md
# in the team records): the ceiling bounds memory, workers were
# not bounded. Both saved loops poll while(1), exit only on child
# exit, EOF, error or writer false; the buffered writer never
# touches the socket, so a silent or slow ordinary handler pinned
# its worker and child without limit and a gone client was never
# noticed. Safety gates.
#
# The ruled shape, silence is the hang signal and output is
# liveness, so silent and slow-printing must differ:
# - Ordinary, two limits. Idle DEVELOPER_DASHBOARD_AJAX_IDLE_TIMEOUT_MS,
#   shipped 300000, no stdout AND no stderr chunk, either resets
#   it. Total ceiling DEVELOPER_DASHBOARD_AJAX_TIMEOUT_MS, shipped
#   1800000, whatever it prints. Either limit terminates through
#   the existing terminate road, partial output dropped, small
#   504, no absolute path. A 30 second total was rejected: no such
#   abort stands on this road and a long dashboard action has no
#   per-handler field to say it is long.
# - Singleton, idle only, DEVELOPER_DASHBOARD_AJAX_SINGLETON_IDLE_TIMEOUT_MS,
#   shipped 300000, NO total: the genuine long-streaming opt-in.
#   Silent before the first byte answers 504; silence after the
#   200 is committed ends the stream and frees worker and child,
#   the status not taken back and not faked.
# - In-process token: the ordinary idle where alarm exists,
#   re-armed on output, capped by the total; Windows no-alarm skip
#   by name, issue 546 refusing that transport. The deadline
#   arrives at stream_code_block as an argument, never a global,
#   because that sub also runs page CODE, which this ticket does
#   not time.
# - Non-numeric, zero or negative env falls to the shipped
#   default; zero is never no-limit and there is no off switch.
#
# Shipped constants and the invalid-equals-default half are NOT
# staged here: no seam exposes the parsed limit, and at injected
# scale a default and no-limit are indistinguishable without a
# five minute proof wait, which no leg pays. Named for hostile
# read and the Hugo rescan: 300000 idle, 1800000 total, 300000
# singleton idle, and a parser where non-numeric, zero and
# negative all land on those defaults. What the wire can judge
# honestly is judged below: an invalid value neither crashes nor
# times a clean handler out at once.
#
# Injected scale: idle 15000, total 40000, singleton idle 15000. Widened 19 Dec: at 7000 a clean child under load (load 5.5-11) spent the whole idle starting Perl and correctly got 504 in two hostile runs; shipped default 300000 has no such edge, pins must not flake on proof legs.
# The legit slow-printing cell is the one that proves silent and
# slow differ; it is a control today and a total-only fix at the
# idle value must fail it. The slow-drip cell also demands the
# handler lived past the idle, so an idle that output never resets
# fails there too.
# -------------------------------------------------------------------
{
    local $ENV{DEVELOPER_DASHBOARD_AJAX_IDLE_TIMEOUT_MS}           = 15000;
    local $ENV{DEVELOPER_DASHBOARD_AJAX_TIMEOUT_MS}                = 40000;
    local $ENV{DEVELOPER_DASHBOARD_AJAX_SINGLETON_IDLE_TIMEOUT_MS} = 15000;
    require Time::HiRes;
    my $timed = sub {
        my ($code) = @_;
        my $start = Time::HiRes::time();
        my @answer = $code->();
        return ( Time::HiRes::time() - $start, @answer );
    };
    my $finish = sub {
        my ($counter) = @_;
        return "open my \$f656, '>>', '" . _counter_path($counter)
          . "' or die \$!; print {\$f656} qq{x\\n}; close \$f656;\n";
    };

    _write( "$ajax/quick656.pl", q{print qq{QUICK656\n};} . "\n" );
    my ( $elapsed, $status, $body ) = $timed->( sub { _admin('/ajax/quick656.pl') } );
    ok( $status == 200 && $body eq "QUICK656\n",
        '656 control: a clean handler under the injected limits answers whole and exact, no data loss from the limit machinery' )
      or diag "answered $status elapsed=$elapsed " . _short($body);

    _write( "$ajax/hung656.pl",
        "sleep 70;\n" . $finish->('hungfinished') . q{print qq{HUNGEND656\n};} . "\n" );
    ( $elapsed, $status, $body ) = $timed->( sub { _admin('/ajax/hung656.pl') } );
    diag "656 silent ordinary handler: answered $status elapsed=$elapsed finished="
      . _count('hungfinished');
    ok( $status == 504 && $elapsed < 36 && length($body) < 4096 && _leaks($body) eq '',
        '656 safety: a silent ordinary handler dies at the injected idle limit with a small 504 and no absolute path, never run to its own end' )
      or diag "answered $status elapsed=$elapsed bytes=" . length($body);
    ok( _count('hungfinished') == 0,
        '656 safety: the silent child is stopped through the terminate road, its finished counter unmoved, the worker freed' );

    # The cell a total-only fix must fail: output every two seconds
    # inside the fifteen second idle, finishing past it and under the forty second total.
    _write( "$ajax/legit656.pl",
        q{$| = 1; for my $n656 (1 .. 9) { print qq{LEGITTICK656 $n656\n}; sleep 2; } print qq{LEGITEND656\n};}
          . "\n" );
    ( $elapsed, $status, $body ) = $timed->( sub { _admin('/ajax/legit656.pl') } );
    diag "656 legit slow-printing handler: answered $status elapsed=$elapsed";
    ok( $status == 200 && $elapsed > 16
          && index( $body, 'LEGITTICK656 1' ) >= 0
          && index( $body, 'LEGITTICK656 9' ) >= 0
          && index( $body, 'LEGITEND656' ) >= 0,
        '656: a legit slow-printing ordinary handler, output inside the idle and finishing past the idle under the total, answers 200 whole; silent and slow differ and a total-only fix at the idle value fails here' )
      or diag "answered $status elapsed=$elapsed " . _short($body);

    # Stderr alone is liveness too: nothing on stdout until the
    # end, stderr every two seconds, so only a stderr reset keeps
    # this handler alive past the idle.
    _write( "$ajax/errtick656.pl",
        q{for my $n656 (1 .. 9) { print STDERR qq{ERRTICK656 $n656\n}; sleep 2; } print qq{ERREND656\n};}
          . "\n" );
    ( $elapsed, $status, $body ) = $timed->( sub { _admin('/ajax/errtick656.pl') } );
    diag "656 stderr-only handler: answered $status elapsed=$elapsed";
    ok( $status == 200 && $elapsed > 16 && index( $body, 'ERREND656' ) >= 0,
        '656: stderr-only activity resets the ordinary idle, a handler talking only on stderr past the idle and under the total answers 200 whole' )
      or diag "answered $status elapsed=$elapsed " . _short($body);

    _write( "$ajax/slow656.pl",
        q{$| = 1; print qq{SLOWPARTIAL656\n}; for (1 .. 70) { sleep 1; print qq{.\n}; }} . "\n"
          . $finish->('slowfinished') );
    ( $elapsed, $status, $body ) = $timed->( sub { _admin('/ajax/slow656.pl') } );
    diag "656 slow-drip ordinary handler: answered $status elapsed=$elapsed finished="
      . _count('slowfinished');
    ok( $status == 504 && $elapsed > 25 && $elapsed < 58
          && index( $body, 'SLOWPARTIAL656' ) < 0 && length($body) < 4096
          && _leaks($body) eq '' && _count('slowfinished') == 0,
        '656 safety: a slow-drip ordinary handler lives past the idle on its output and dies at the injected total ceiling, 504, partial output dropped, child stopped, no absolute path' )
      or diag "answered $status elapsed=$elapsed " . _short($body);

    # Gone client at the seam: a direct drain whose writer is
    # already false. The buffered road never touches it until the
    # verdict, so only the total ceiling can bound this.
    {
        my $response = $app->_legacy_ajax_response(
            params => { file => 'slow656.pl', type => 'text' } );
        my $stream = ref( $response->[2] ) eq 'HASH' ? $response->[2]{stream} : undef;
        my $committed;
        my ($gone) = $timed->(
            sub {
                return 0 if ref($stream) ne 'CODE';
                eval { $stream->( sub {0}, sub { $committed = $_[0]; 1 } ); 1 };
                return 1;
            }
        );
        diag "656 gone-client printing handler: elapsed=$gone committed="
          . ( $committed // '-' ) . " finished=" . _count('slowfinished');
        ok( ref($stream) eq 'CODE' && $gone < 58 && _count('slowfinished') == 0
              && defined $committed && $committed == 504,
            '656 safety: a printing handler whose client is already gone is bounded by the total ceiling and commits 504, never run to its own end unread' );
    }

    _write( "$ajax/singactive656.pl",
        q{$| = 1; for my $n656 (1 .. 23) { print qq{TICK656 $n656\n}; sleep 2; } print qq{SINGEND656\n};}
          . "\n" );
    ( $elapsed, $status, $body ) =
      $timed->( sub { _admin('/ajax/singactive656.pl?singleton=SINGACTIVE656') } );
    diag "656 active singleton: answered $status elapsed=$elapsed";
    ok( $status == 200 && index( $body, 'TICK656 1' ) >= 0
          && index( $body, 'SINGEND656' ) >= 0 && $elapsed > 40,
        '656 control: an active singleton streams whole past the ordinary total ceiling, the singleton limit is idle only, never total' )
      or diag "answered $status elapsed=$elapsed " . _short($body);

    _write( "$ajax/singsilent656.pl",
        "sleep 70;\n" . $finish->('singsilentfinished') . q{print qq{SINGSILENTEND656\n};} . "\n" );
    ( $elapsed, $status, $body ) =
      $timed->( sub { _admin('/ajax/singsilent656.pl?singleton=SINGSILENT656') } );
    diag "656 silent singleton: answered $status elapsed=$elapsed finished="
      . _count('singsilentfinished');
    ok( $status == 504 && $elapsed < 36 && _count('singsilentfinished') == 0
          && _leaks($body) eq '',
        '656 safety: a singleton silent before its first byte past its idle limit is terminated with a 504, worker and child freed, not held without limit' )
      or diag "answered $status elapsed=$elapsed " . _short($body);

    _write( "$ajax/singstall656.pl",
        q{$| = 1; print qq{SINGFIRST656\n}; sleep 70;} . "\n"
          . $finish->('singstallfinished') . q{print qq{SINGSTALLEND656\n};} . "\n" );
    ( $elapsed, $status, $body ) =
      $timed->( sub { _admin('/ajax/singstall656.pl?singleton=SINGSTALL656') } );
    diag "656 stalled singleton: answered $status elapsed=$elapsed finished="
      . _count('singstallfinished');
    ok( $status == 200 && index( $body, 'SINGFIRST656' ) >= 0
          && index( $body, 'SINGSTALLEND656' ) < 0 && $elapsed < 36
          && _count('singstallfinished') == 0,
        '656 safety: singleton silence after the 200 is committed ends the stream at the idle and frees worker and child, the committed status neither taken back nor faked' )
      or diag "answered $status elapsed=$elapsed " . _short($body);

    # Invalid env on the wire: no crash, no instant timeout. The
    # default-not-no-limit half is named for hostile read above,
    # because no seam exposes the parsed limit and no proof leg
    # waits five minutes to tell a default from no limit.
    for my $case ( [ 'zero', '0' ], [ 'negative', '-5' ], [ 'non-numeric', 'soon656' ] ) {
        my ( $label, $value ) = @{$case};
        local $ENV{DEVELOPER_DASHBOARD_AJAX_IDLE_TIMEOUT_MS}           = $value;
        local $ENV{DEVELOPER_DASHBOARD_AJAX_TIMEOUT_MS}                = $value;
        local $ENV{DEVELOPER_DASHBOARD_AJAX_SINGLETON_IDLE_TIMEOUT_MS} = $value;
        my ( $code, $answer ) = _admin('/ajax/quick656.pl');
        ok( $code == 200 && $answer eq "QUICK656\n",
            "656: a $label deadline env value neither crashes nor times a clean handler out at once, it falls to the shipped default and zero is never an off switch" )
          or diag "answered $code " . _short($answer);
    }

    # Q defect, PR674: _run_ajax_stream guarded the begin callback
    # with a CODE check and took the writer unconditionally, so a
    # direct drain with no writer, or a non-CODE one, died raw with
    # the module path in the death. Pinned outcome: a clean no-op
    # drain, the same verdict committed through begin, the bytes
    # discarded, no death and no path.
    for my $case (
        [ 'no writer at all', {}, 'quick656.pl', 200 ],
        [ 'a non-CODE writer', { writer => [] }, 'quick656.pl', 200 ],
        [ 'no writer on a dying handler', {}, 'die656.pl', undef ],
      )
    {
        my ( $label, $extra, $file, $want ) = @{$case};
        my $committed;
        my $lived = eval {
            $app->_run_ajax_stream(
                %{$extra},
                begin      => sub { $committed = $_[0]; 1 },
                saved_path => "$ajax/$file",
                params     => {},
                type       => 'text',
            );
            1;
        };
        my $error = $@;
        ok( $lived && _leaks($error) eq '' && defined $committed
              && ( defined $want ? $committed == $want : $committed >= 400 ),
            "656: a direct drain with $label is a clean no-op drain, verdict committed through begin, never a raw death and never an absolute path" )
          or diag "lived=" . ( $lived ? 1 : 0 ) . " committed=" . ( $committed // '-' )
          . ' error=' . _short($error);
    }


    # Hugo rescan 98dcdea4, two roads past the deadline.
    # Road 1: leader exits, descendant inherits stderr, post-exit
    # drain must be deadline-aware; leader reaped so descendant is
    # unproven and takes no signal (479). Status choice (200 leader
    # output or 504) not prescribed, bounded and unsignalled is.
    for my $case (
        [ 'silent', 'descsilent656', 'sleep 50;' ],
        [ 'stderr-dripping', 'descdrip656', 'for (1..50) { print STDERR qq{DRIP656\n}; sleep 1; }' ],
      )
    {
        my ( $label, $name, $child ) = @{$case};
        my $pidpath = _counter_path("${name}pid");
        my $code = "open my \$p, '>', '$pidpath' or die \$!; print {\$p} \$\$; close \$p; $child";
        $code =~ s/'/'\\''/g if 0;
        _write( "$ajax/$name.pl",
              "\$| = 1;\n"
            . "open my \$d656, '-|', \$^X, '-e', q{$code} or die \$!;\n"
            . "for (1..200) { last if -s '$pidpath'; select undef,undef,undef,0.1; }\n"
            . q{print qq{LEADER656\n}; require POSIX; POSIX::_exit(0);} . "\n" );
        ( $elapsed, $status, $body ) = $timed->( sub { _admin("/ajax/$name.pl") } );
        my $dpid = 0;
        if ( open my $pf, '<', $pidpath ) { local $/; $dpid = <$pf> // 0; close $pf; $dpid =~ s/\D//g; }
        my $alive = $dpid && kill( 0, $dpid );
        diag "656 post-exit $label descendant: answered $status elapsed=$elapsed dpid=$dpid alive=" . ( $alive ? 1 : 0 );
        ok( $elapsed < 36 && ( $status == 200 || $status == 504 ) && _leaks($body) eq '',
            "656 safety: a $label descendant holding the pipes after the leader exits does not pin the worker past the deadline in the post-exit drain" )
          or diag "answered $status elapsed=$elapsed " . _short($body);
        ok( $alive,
            "656 safety: the $label descendant of a reaped leader is unproven and takes no signal when the drain gives up" );
        kill 'KILL', $dpid if $dpid;
    }

    # Road 2, as ruled by Ryan 19 Dec 2026 (option a): stderr
    # alone does NOT reset singleton idle, only delivered stdout
    # or the start; no total, no liveness mechanism. Pinned with
    # a PRESENT client so a liveness-only fix cannot pass: a
    # stderr-only singleton ends at idle either way, 504 before
    # first byte, stream ended after a committed 200. Cost named
    # in the ruling: long work must emit stdout progress or the
    # operator raises the singleton idle env.
    _write( "$ajax/singerrlive656.pl",
        q{for (1 .. 30) { print STDERR qq{SINGERRLIVE656\n}; sleep 2; }} . "\n"
          . $finish->('singerrlivefinished') . q{print qq{SINGERRLIVEEND656\n};} . "\n" );
    ( $elapsed, $status, $body ) =
      $timed->( sub { _admin('/ajax/singerrlive656.pl?singleton=SINGERRLIVE656') } );
    diag "656 singleton stderr present client: answered $status elapsed=$elapsed finished="
      . _count('singerrlivefinished');
    ok( $status == 504 && $elapsed < 36 && _count('singerrlivefinished') == 0
          && index( $body, 'SINGERRLIVEEND656' ) < 0 && _leaks($body) eq '',
        '656 safety: a stderr-only singleton with a present client still ends at its idle with 504 before first byte, held stderr alone never resets singleton idle' )
      or diag "answered $status elapsed=$elapsed " . _short($body);

    _write( "$ajax/singerrlate656.pl",
        q{$| = 1; print qq{SINGERRFIRST656\n}; for (1 .. 30) { print STDERR qq{SINGERRLATE656\n}; sleep 2; }} . "\n"
          . $finish->('singerrlatefinished') . q{print qq{SINGERRLATEEND656\n};} . "\n" );
    ( $elapsed, $status, $body ) =
      $timed->( sub { _admin('/ajax/singerrlate656.pl?singleton=SINGERRLATE656') } );
    diag "656 singleton stderr after stdout: answered $status elapsed=$elapsed finished="
      . _count('singerrlatefinished');
    ok( $status == 200 && index( $body, 'SINGERRFIRST656' ) >= 0
          && index( $body, 'SINGERRLATEEND656' ) < 0 && $elapsed < 36
          && _count('singerrlatefinished') == 0,
        '656 safety: stderr after a committed singleton 200 does not reset the idle, the stream ends and worker and child are freed with the first byte kept' )
      or diag "answered $status elapsed=$elapsed " . _short($body);

    # Gone client, same ruling.
    {
        _write( "$ajax/singerr656.pl",
            q{for (1 .. 30) { print STDERR qq{SINGERR656\n}; sleep 2; }} . "\n"
              . $finish->('singerrfinished') );
        my $response = $app->_legacy_ajax_response(
            params => { file => 'singerr656.pl', type => 'text', singleton => 'SINGERR656' } );
        my $stream = ref( $response->[2] ) eq 'HASH' ? $response->[2]{stream} : undef;
        my $committed;
        my ($gone) = $timed->( sub {
            return 0 if ref($stream) ne 'CODE';
            eval { $stream->( sub {0}, sub { $committed = $_[0]; 1 } ); 1 };
            return 1;
        } );
        diag "656 singleton stderr gone client: elapsed=$gone committed=" . ( $committed // '-' );
        ok( ref($stream) eq 'CODE' && $gone < 36 && _count('singerrfinished') == 0,
            '656 safety: a stderr-only singleton whose client is gone is bounded at the injected idle scale, held stderr never removes every limit' );
    }

  SKIP: {
        skip 'Windows Perl has no alarm, the in-process token deadline cannot be enforced on this leg; issue 546 refuses the token transport in every mode', 2
          if $windows;
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = '1';
        require Developer::Dashboard::Codec;
        my $token = sub {
            return '/ajax?type=text&token='
              . uri_escape( Developer::Dashboard::Codec::encode_payload( $_[0] ) );
        };
        my ( $probe_status, $probe_body ) = _admin( $token->(q{print "TOKENQUICK656\n";}) );
        my $runs = $probe_status == 200 && index( $probe_body, 'TOKENQUICK656' ) >= 0;
        diag "656 token deadline road: sound token answered $probe_status";

        my ( $telapsed, $tstatus, $tbody ) = $timed->(
            sub { _admin( $token->(q{sleep 70; print "TOKENHUNGEND656\n";}) ) } );
        diag "656 silent token: answered $tstatus elapsed=$telapsed";
        ok( $tstatus >= 400 && $telapsed < 30 && _leaks($tbody) eq ''
              && index( $tbody, 'TOKENHUNGEND656' ) < 0,
            '656 safety: silent in-process token code meets the ordinary idle limit, or the transport refusal, never a 200 after its own end' )
          or diag "answered $tstatus elapsed=$telapsed " . _short($tbody);

      SKIP: {
            skip 'the token transport is refused on this tree, the idle re-arm cell has no running code to judge and a refusal must not pass as a re-arm', 1
              if !$runs;
            ( $telapsed, $tstatus, $tbody ) = $timed->(
                sub {
                    _admin( $token->(
                        q{$| = 1; for (1 .. 9) { print "TOKENTICK656 $_\n"; sleep 2; } print "TOKENLEGITEND656\n";}
                    ) );
                }
            );
            diag "656 printing token: answered $tstatus elapsed=$telapsed";
            ok( $tstatus == 200 && $telapsed > 16
                  && index( $tbody, 'TOKENLEGITEND656' ) >= 0,
                '656: printing token code re-arms the idle on output and finishes past the idle under the total, 200 whole, the token limit is idle and not a short total' )
              or diag "answered $tstatus elapsed=$telapsed " . _short($tbody);
        }
    }
}

# -------------------------------------------------------------------
# The real wire. The product server itself, spawned as a child on a
# loopback port against this same seeded home, and the spellings a
# parser could treat differently sent down a real socket exactly as
# spelt: no client library normalising dot segments or re-encoding
# a percent on the way. Bounded waits throughout, a fresh port per
# attempt, the child stopped whatever happens, and the whole set
# skipped by name where the server cannot start on a leg. A parser
# that itself refuses a spelling answers a failure status, which is
# an honest refusal; what never passes is the wrong file running, a
# 200 failure, or a leaked absolute path.
# -------------------------------------------------------------------
my $wire_pid;
END { kill 'KILL', $wire_pid if $wire_pid }

{
    my $script = File::Spec->catfile( $home, 'server656.pl' );
    _write( $script, <<'SERVER656' );
use strict;
use warnings;
my ( $home, $port ) = @ARGV;
$ENV{HOME} = $home;
delete $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "chdir $home: $!";
require Developer::Dashboard::Auth;
require Developer::Dashboard::Config;
require Developer::Dashboard::FileRegistry;
require Developer::Dashboard::PageStore;
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::SessionStore;
require Developer::Dashboard::Web::App;
require Developer::Dashboard::Web::Server;
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store = Developer::Dashboard::PageStore->new( paths => $paths );
my $app   = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
    pages    => $store,
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
Developer::Dashboard::Web::Server->new(
    app => $app, paths => $paths, host => '127.0.0.1', port => $port, workers => 1,
)->run;
SERVER656

    my $raw_request = sub {
        my ( $port, $path ) = @_;
        my $sock = IO::Socket::INET->new(
            PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 5 );
        return ( 0, 'no connection' ) if !$sock;
        $sock->autoflush(1);
        print {$sock} "GET $path HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n";
        my $raw = '';
        my $sel = IO::Select->new($sock);
        # No idle cut: headers can stand seconds ahead of a handler
        # child on a loaded box, and an idle break there reads a
        # running handler as an empty answer. The read ends on a
        # whole answer, on EOF, or on the deadline alone.
        my $end = time() + 30;
        while ( time() < $end ) {
            next if !$sel->can_read(0.5);
            my $chunk = '';
            my $n = sysread( $sock, $chunk, 8192 );
            last if !defined $n || $n == 0;
            $raw .= $chunk;
            # A whole answer ends the read at once, never an idle
            # wait: the closing chunk, or the declared length met.
            if ( $raw =~ /\r\n\r\n/ ) {
                my ( $seen_head, $seen_body ) = split /\r\n\r\n/, $raw, 2;
                last if $seen_head =~ /transfer-encoding:\s*chunked/i
                  && $seen_body =~ /(?:\A|\r\n)0[^\r\n]*\r\n\r\n\z/;
                last if $seen_head =~ /content-length:\s*(\d+)/i
                  && length($seen_body) >= $1;
            }
        }
        close $sock;
        my ( $head, $body ) = split /\r\n\r\n/, $raw, 2;
        $body = '' if !defined $body;
        my ($status) = ( $head || '' ) =~ m{\AHTTP/[\d.]+ (\d+)};
        if ( ( $head || '' ) =~ /transfer-encoding:\s*chunked/i ) {
            my $whole = '';
            while ( $body =~ s/\A([0-9a-fA-F]+)[^\r\n]*\r\n// ) {
                my $len = hex($1);
                last if $len == 0;
                $whole .= substr( $body, 0, $len );
                $body = substr( $body, $len + 2 );
            }
            $body = $whole;
        }
        return ( $status || 0, $body );
    };

    my ( $port, $ready );
    for my $attempt ( 1 .. 3 ) {
        my $probe = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, Proto => 'tcp' );
        last if !$probe;
        $port = $probe->sockport;
        close $probe;
        require Developer::Dashboard::GoRoutine;
        my $log = File::Spec->catfile( $home, "server656-$attempt.log" );
        $wire_pid = eval {
            Developer::Dashboard::GoRoutine::spawn(
                [ $^X, ( map { ( '-I', $_ ) } grep { defined && !ref && -d $_ } @INC ),
                    $script, $home, $port ],
                { stdin => File::Spec->devnull(), stdout => $log, stderr => $log } );
        };
        next if !$wire_pid;
        my $end = time() + 25;
        while ( time() < $end && !$ready ) {
            my ( $status, $body ) = $raw_request->( $port, '/others/space%20name656.txt' );
            $ready = 1 if $status == 200 && index( $body, 'SPACE656' ) >= 0;
            select undef, undef, undef, 0.25 if !$ready;
        }
        last if $ready;
        kill 'KILL', $wire_pid;
        $wire_pid = undef;
    }

  SKIP: {
        skip 'the product server could not start on a loopback port on this machine, the real socket wire cells cannot run', 8
          if !$ready;

        my $before = _count('nested');
        my ( $status, $body ) = $raw_request->( $port, '/ajax/team656%2Finner656.pl' );
        ok( $status == 200 && index( $body, 'NESTED656' ) >= 0 && _count('nested') == $before + 1,
            '656 AC2 wire control: a single %2F down a real socket is the real parser one decode and the nested handler runs legitimately' )
          or diag "answered $status nested $before to " . _count('nested') . ' ' . _short($body);

        $before = _count('nested');
        ( $status, $body ) = $raw_request->( $port, '/ajax/team656%252Finner656.pl' );
        ok( _count('nested') == $before && index( $body, 'NESTED656' ) < 0
              && ( $status >= 400 || ( $status == 200 && index( $body, 'FLAT656' ) >= 0 ) ),
            '656 AC2 wire: a %252F down a real socket never executes the nested file, refused cleanly or the flat literal name alone' )
          or diag "answered $status nested $before to " . _count('nested') . ' ' . _short($body);

        ( $status, $body ) = $raw_request->( $port, '/others/lit%2520name656.txt' );
        ok( $status == 200 && $body eq "LITSPACE656\n",
            '656 AC5 wire: one real parser decode names the literal percent static file itself and serves its exact bytes' )
          or diag "answered $status " . _short($body);

        ( $status, $body ) = $raw_request->( $port, '/others/space%2520name656.txt' );
        ok( $status >= 400 && index( $body, 'SPACE656' ) < 0,
            '656 AC5 wire: a double-encoded static name down a real socket is not served' )
          or diag "answered $status " . _short($body);

        ( $status, $body ) = $raw_request->( $port, '/ajax/die656.pl' );
        ok( $status >= 400 && _leaks($body) eq '',
            '656 AC4 wire: a failing handler down a real socket answers a failure status on the status line itself, never 200, with no absolute path in the body' )
          or diag "answered $status leak=" . _leaks($body) . ' ' . _short($body);

        for my $case (
            [ 'plain dot segments',   '/ajax/../outside656.pl' ],
            [ 'single-encoded dots',  '/ajax/%2e%2e/outside656.pl' ],
            [ 'a NUL suffix',         '/ajax/apiallowed656.pl%00.txt' ],
          )
        {
            my ( $label, $path ) = @{$case};
            my $outside_before = _count('outside');
            my ( $code, $answer ) = $raw_request->( $port, $path );
            ok( $code >= 400 && _count('outside') == $outside_before
                  && index( $answer, 'OUTSIDE656' ) < 0 && _leaks($answer) eq '',
                "656 AC3 wire: $label down a real socket is refused, by the parser or the app, the outside handler never runs and nothing leaks" )
              or diag "answered $code " . _short($answer);
        }
    }

    if ($wire_pid) {
        kill 'TERM', $wire_pid;
        my $end = time() + 5;
        my $reaped = 0;
        while ( time() < $end && !$reaped ) {
            $reaped = 1 if waitpid( $wire_pid, 1 ) == $wire_pid || !kill( 0, $wire_pid );
            select undef, undef, undef, 0.2 if !$reaped;
        }
        kill 'KILL', $wire_pid if !$reaped;
        $wire_pid = undef;
    }
}


# -------------------------------------------------------------------
# The ALRM re-arm race, Q inline 4990287813, ruled valid narrow by
# Ryan 19 Dec 2026. The in-process deadline handler re-arms a 0.1
# second alarm before dying with its sentinel, so code that catches
# the sentinel and hangs again meets it again. But __run_code catches
# the sentinel in its own eval and the alarm is only cancelled after
# that eval returns: if the unwind or the scheduler stalls past 0.1
# seconds between the catch and the cancellation, the re-armed alarm
# fires outside any eval, the raw sentinel propagates, and the unties
# of STDOUT and STDERR are skipped, leaving a worker with tied
# handles. Deterministic stall shape, probed 19 Dec 2026 five of
# five: a large lexical array whose deallocation during the eval
# unwind is one long C-level free, well past 0.1 seconds, with Perl
# safe signals deferred until the free finishes - exactly the heavy
# cleanup stall Q named, no signal sabotage by the code, no blocked
# mask, no handler of its own. The array is built in printing chunks
# so the injected idle is honestly re-armed while it builds and only
# the silent sleep after it meets the deadline. Direct
# stream_code_block, because that is the timed seam itself and it
# stands either side of issue 546 refusing the token transport; the
# test stands its own ALRM handler up first so a leaked re-armed
# alarm can never kill the suite, and repairs any leaked tie after
# recording it. Controls: an ordinary silent timeout, and code that
# catches the sentinel in its own eval twice and hangs again, which
# the re-arm exists to defeat and any fix must keep defeating.
# Ruth cross-pair attack 19 Dec 2026: lengthening the re-arm to 2
# seconds greened the first shape while leaving the race open past
# 2 seconds, the stall was unmeasured so a fast leg could green
# broken code vacuously, and a leaked alarm was unjudged. So the
# catcher is bound promptly (two catches at a 0.5 second idle end
# inside 2 seconds; a 2 second re-arm takes about 4.5 and reds),
# the writer records the ready arrival and the premise asserts the
# measured unwind stall, return minus ready minus idle, past the
# catcher-proven re-arm gap with margin, and every cell asserts no
# stray alarm fired and no alarm remaining, the harness reading the
# return of its own cancellation instead of masking a leak.
# Proof 1391, 20 Dec 2026: a fixed 4.8 million string lexical
# stalled about 0.81 seconds on the loaded VM but only 0.139 on
# Linux ARM64 (gap 0.101), so the premise red by name there, as
# designed, and the safety cell counted for nothing. Free speed is
# a property of the leg, so no fixed size holds the margin on every
# leg without absurd memory on the slow ones. The construction now
# calibrates on the leg itself, before the race and never by
# retrying it: two 100,000 entry nested-hash samples are built and
# freed in this process, the faster free (the conservative one)
# sizes the race lexical for a stall of at least a second and at
# least four times the premise floor, clamped between 200,000 and
# 1,200,000 entries. A nested hash frees far slower per byte than
# flat strings (probed: about 0.6 seconds at 138 MB against 0.29
# at 529 MB), the chunks are 25,000 entries so building one stands
# well inside the 5 second idle on a slow leg, and the margin
# itself is unchanged: stall past gap plus 0.15 and past 0.25, no
# skip, no TODO, no retry until green. A leg so fast the clamp
# cannot reach the floor still reds the premise by name.
SKIP: {
    skip 'Windows Perl has no alarm, the in-process deadline and its re-arm race cannot be staged on this leg; issue 546 refuses the token transport in every mode', 4
      if $windows;
    require Developer::Dashboard::PageRuntime;
    require Time::HiRes;
    my $runtime656 = Developer::Dashboard::PageRuntime->new( paths => $paths );
    my $run_timed656 = sub {
        my ( $code, $idle_ms ) = @_;
        my ( $out, $err ) = ( '', '' );
        my $stray = 0;
        my $ready_at;
        local $SIG{ALRM} = sub { $stray++ };
        my $started = Time::HiRes::time();
        my $result;
        my $ok = eval {
            $result = $runtime656->stream_code_block(
                code             => $code,
                state            => {},
                runtime_context  => {},
                idle_timeout_ms  => $idle_ms,
                total_timeout_ms => 120000,
                stdout_writer    => sub {
                    $out .= $_[0] // '';
                    $ready_at = Time::HiRes::time()
                      if !defined $ready_at && index( $out, 'ALRMREADY656' ) >= 0;
                    1;
                },
                stderr_writer    => sub { $err .= $_[0] // ''; 1 },
            );
            1;
        };
        my $raw = $ok ? '' : ( $@ // 'unknown death' );
        my $ended = Time::HiRes::time();
        my $remaining = Time::HiRes::alarm(0) // 0;
        my $tied = ( tied(*STDOUT) || tied(*STDERR) ) ? 1 : 0;
        untie *STDOUT if tied(*STDOUT);
        untie *STDERR if tied(*STDERR);
        return {
            ok      => $ok ? 1 : 0,
            raw     => $raw,
            result  => $result,
            out     => $out,
            err     => $err,
            tied    => $tied,
            stray     => $stray,
            remaining => $remaining,
            ready_at  => $ready_at,
            ended     => $ended,
            elapsed   => $ended - $started,
        };
    };

    my $ordinary = $run_timed656->( q{sleep 30; print "ALRMORDEND656\n";}, 500 );
    diag "656 alrm ordinary: elapsed=$ordinary->{elapsed} raw=$ordinary->{raw}";
    ok( $ordinary->{ok} && $ordinary->{result}{timed_out} && !$ordinary->{tied}
          && $ordinary->{elapsed} < 10 && $ordinary->{stray} == 0
          && $ordinary->{remaining} == 0
          && index( $ordinary->{out}, 'ALRMORDEND656' ) < 0,
        '656 control: an ordinary silent in-process timeout answers timed_out with no raw death, the handles untied, no stray alarm and no alarm remaining' )
      or diag "ok=$ordinary->{ok} tied=$ordinary->{tied} elapsed=$ordinary->{elapsed} stray=$ordinary->{stray} remaining=$ordinary->{remaining} raw=$ordinary->{raw}";

    my $catcher = $run_timed656->(
        q{eval { sleep 30 }; eval { sleep 30 }; sleep 30; print "ALRMCATCHEND656\n";}, 500 );
    my $rearm_gap = ( $catcher->{elapsed} - 0.5 ) / 2;
    diag "656 alrm catch-and-hang: elapsed=$catcher->{elapsed} raw=$catcher->{raw}";
    ok( $catcher->{ok} && $catcher->{result}{timed_out} && !$catcher->{tied}
          && $catcher->{elapsed} < 2 && $catcher->{stray} == 0
          && $catcher->{remaining} == 0
          && index( $catcher->{out}, 'ALRMCATCHEND656' ) < 0,
        '656 control: code that catches the deadline sentinel in its own eval twice and hangs again is defeated promptly, two catches at a half second idle inside 2 seconds so a merely widened re-arm window reds, timed_out, no raw death, handles untied, no stray or remaining alarm' )
      or diag "ok=$catcher->{ok} tied=$catcher->{tied} elapsed=$catcher->{elapsed} gap=$rearm_gap stray=$catcher->{stray} remaining=$catcher->{remaining} raw=$catcher->{raw}";

    # Calibrate the free rate of the exact lexical shape on this
    # leg, twice, and take the faster free: a load spike during a
    # sample must not undersize the race. The sample lexical is
    # freed by leaving its scope, the same C-level free the unwind
    # performs, and only that free is timed.
    my $sample_free656;
    for my $sample656 ( 1, 2 ) {
        my $free_started656;
        {
            my %sample_hash656;
            $sample_hash656{"k656_$_"} = { a => { x => $_, y => $_ }, b => $_ }
              for 1 .. 100000;
            $free_started656 = Time::HiRes::time();
        }
        my $free656 = Time::HiRes::time() - $free_started656;
        $sample_free656 = $free656
          if !defined $sample_free656 || $free656 < $sample_free656;
    }
    my $target656 = ( $rearm_gap + 0.15 ) * 4;
    $target656 = 1 if $target656 < 1;
    my $entries656 = int( 100000 * $target656
          / ( $sample_free656 > 0.005 ? $sample_free656 : 0.005 ) );
    $entries656 = 200000  if $entries656 < 200000;
    $entries656 = 1200000 if $entries656 > 1200000;
    my $chunks656 = int( ( $entries656 + 24999 ) / 25000 );
    diag "656 alrm calibration: sample_free=$sample_free656 target=$target656 entries=$entries656 chunks=$chunks656";
    my $race = $run_timed656->(
        q{$| = 1; my %big656;
          for my $chunk656 ( 1 .. } . $chunks656 . q{ ) {
              $big656{ "k656_" . $chunk656 . "_" . $_ }
                = { a => { x => $_, y => $_ }, b => $_ } for 1 .. 25000;
              print "CHUNK656\n";
          }
          print "ALRMREADY656\n"; sleep 30; print "ALRMEND656\n";},
        5000 );
    my $stall = defined $race->{ready_at} ? $race->{ended} - $race->{ready_at} - 5 : -1;
    diag "656 alrm race: elapsed=$race->{elapsed} stall=$stall gap=$rearm_gap ok=$race->{ok} tied=$race->{tied} stray=$race->{stray} remaining=$race->{remaining} raw=$race->{raw}";
    ok( index( $race->{out}, 'ALRMREADY656' ) >= 0
          && $stall > $rearm_gap + 0.15 && $stall > 0.25,
        '656 premise measured: the large lexical was fully built, the silent sleep was reached, and the unwind stall, return minus ready minus idle, stands past the catcher-proven re-arm gap with margin, so no fast leg greens this vacuously' )
      or diag "stall=$stall gap=$rearm_gap output=" . _short( $race->{out} );
    ok( $race->{ok} && $race->{result} && $race->{result}{timed_out}
          && !$race->{tied} && $race->{stray} == 0 && $race->{remaining} == 0
          && index( $race->{raw}, '__DD_AJAX_DEADLINE__' ) < 0
          && index( $race->{out}, 'ALRMEND656' ) < 0,
        '656 safety: a deadline whose unwind stalls past the re-armed alarm still answers timed_out, never a raw sentinel outside any eval, STDOUT and STDERR untied whatever the cleanup cost, and no stray alarm fired and none remains armed into the worker' )
      or diag "ok=$race->{ok} tied=$race->{tied} elapsed=$race->{elapsed} stray=$race->{stray} remaining=$race->{remaining} raw=$race->{raw}";
}


done_testing();

__END__

=head1 NAME

t/1216-issue656-ajax-decode.t - one percent-decode for ajax and
static, Unicode handler names, clean handler failures

=head1 PURPOSE

Pin issue 656 at the wire: a Chinese or cafe-acute ajax handler
creates through the product Ajax road and a saved page render and
runs at the URL the product emits; a wire %252F never executes or
serves a nested file the authorised spelling did not name, for an
admin, for a scoped API key and in the skill tree; traversal stays
refused in every spelling; a handler death, compile error, silent
non-zero exit, non-Perl failure and unlaunchable interpreter answer
a failure status with no absolute install or home path in the body;
and static serving decodes once, consistently, with literal percent
files proving the count. The skill creation road and skill js and css carry their own
cells, the token ajax road is pinned for the AC facts alone so it
stands honest either side of issue 546 refusing transient tokens,
output-then-death and the ajax symlink are live gates under
Ryan's 19 Dec 2026 ruling, and the parser-sensitive spellings go down
a real socket to the product server itself.

=head1 WHY IT EXISTS

The server decodes PATH_INFO once and the dispatcher decoded again,
so %252F executed a different file from the one the API-key
allowlist judged, double-encoded ASCII static files served while
non-ASCII ones mojibake-404ed, ASCII-only validation kept Chinese
and cafe handlers from existing at all, and streamed handler
failures answered 200 carrying absolute paths. Each half looked
reasonable alone; only the joined wire shows the defect, so the
pins run the real Dancer2 application with wire spellings and
counters only a really executed handler can move.

=head1 WHEN TO USE

Run it when dispatch path decoding, the ajax validator, API-key
authorisation, saved handler streaming or static serving changes,
and beside any change to error-body sanitising.

=head1 HOW TO USE

    prove -lv t/1216-issue656-ajax-decode.t

It builds one temporary home, seeds saved and skill handlers with
execution counters, a scoped API key and static files including
literal percent names, then sends wire-spelt requests through the
real Dancer2 PSGI application and the repository harness, which
percent-decodes PATH_INFO once as bytes. The last set spawns the
product server itself on a loopback port against the same home and
sends the single %2F control, %252F, the literal percent static
file, a double-encoded static name, a failing handler, plain and
encoded dot segments and a NUL suffix down a real socket, bounded
throughout and the child stopped after. Non-Perl cells use the
shell each platform carries; the Python, missing-interpreter,
symlink and cannot-start-the-server cells skip by name where the
machine cannot stage them, and a skip is not a pass.

=head1 WHAT USES IT

The issue 656 branch proof, the second-tester pin attack and the
original tester hostile read, beside the csrf and editor wire
suites that share the harness.

=head1 EXAMPLES

A wire /ajax/team656%252Finner656.pl beside a nested handler whose
counter the direct and single-%2F controls just moved: the counter
stands still and the answer is a clean refusal or the flat literal
file, never the nested marker.

A wire /others/lit%2520name656.txt where only a file with a literal
%20 in its name stands: one decode serves it whole, a second decode
walks past it to a space name that does not exist.

=head1 RESIDUALS

The socket set runs the server this platform chooses, Starman on
POSIX and Standalone on Windows, so each leg proves its own parser
and no leg proves the other; a leg where the server cannot start
skips those cells by name, which is not a pass. Output-then-death
on the ordinary road and the ajax symlink escape are live gates,
Ryan 19 Dec 2026; a genuine long-streaming or singleton opt-in
contract (the singleton request parameter is real) is a named
follow-up, not pinned here. The token cells
never require token code to run, so they stand either side of issue
546. Unpinned: stderr on a zero exit, page CODE error bodies, the
Dancer adapter raw exception 500, and whether a literal percent
handler name must run rather than be refused cleanly. Hugo's uncapped-buffer medium is pinned at a ceiling below 64 MiB and his residual deadline medium at test-injected limits under Ryan's 19 Dec 2026 ruling, ordinary idle plus total with a legit slow-printing cell a total-only fix must fail, singleton idle only, token idle re-armed, and the Q no-writer drain; the shipped constants (300000 idle, 1800000 total, 300000 singleton idle) and invalid-env-equals-default are named for hostile read and the Hugo rescan, because no seam exposes the parsed limit and no proof leg waits five minutes; the in-process token deadline skips by name on Windows, which has no alarm, issue 546 refusing that transport when it lands.

=cut
