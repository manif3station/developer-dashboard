# Issue 740 pins: browser 404, 400 and 403 get the approved
# dashboard shell; every machine, empty-body and out-of-scope
# road keeps its standing bytes.
#
# CONTRACT MAPPED ON MASTER 8f50df56 (20 Dec 2026), before pins:
# - No Accept exists anywhere today: DancerApp _request_headers
#   forwards host/cookie/origin/referer/sec-fetch-site/api keys
#   only, so handle() pins alone could green while a real
#   browser never sees the shell. The PSGI wire cells at the end
#   are load-bearing: Accept must be plumbed through.
# - Browser navigation, decided when in doubt for the standing
#   body: a GET whose Accept explicitly lists text/html with a
#   non-zero quality. No Accept, */*, text/*, application/json,
#   text/html;q=0 and every non-GET keep the standing body byte
#   for byte. That is why the standing suites, which send no
#   Accept, need no move.
# - In scope only: final-dispatch unknown route 404, no-editor
#   missing named page 404, invalid page id 400, read-only
#   no-editor 403 on browser GETs, and the transient token URL
#   403 at the root token road.
# - CENSUS OF OTHER BARE ROADS, named to Ryan, NOT widened.
#   PINNED STANDING here, every same-status browser GET face a
#   status-keyed shell seam could reshell: missing source 404,
#   bare nested 404, skill 404, static 404 and 400, Ajax
#   handler 404, ajax missing token 400, ajax token 403,
#   invalid mode 400, query-instruction 403, login redirect.
#   Named but NOT pinned here: 409, 500 and 501 roads and the
#   POST-only refusals (the contract is GET 404/400/403, and
#   the POST cells judge the method gate), invalid
#   instruction/bookmark shapes behind those gates. A generic
#   "shell every Not found" or status-only fix reds the
#   standing cells.
# - Dancer root bypass (Sana, 20 Dec): any [get post] '/'
#   calls root_response direct, not dispatch_request, so a
#   dispatch-seam shell alone leaves a real browser token link
#   and no-editor root bare. Wire cells judge both roads.
# - 400 words from Ada's after mock on the issue (comment
#   7886222462): heading "Invalid page id", sentence "That
#   address cannot be a page. Check the address, or go to the
#   dashboard." 404 and both 403 words are requirement 2 exact.
# - The 404 path is percent-encoded once, segment by segment
#   (the 698 spelling), then HTML-escaped: hostile markup,
#   quotes, spaces and non-ASCII can never reflect raw, and no
#   query, token, cookie or filesystem path rides beside it.
# - Design: structure plus the pass-39 mock CSS as a normalised
#   whole-style census (Ada FAIL 20 Dec, 83.966-96.795 percent,
#   CSS re-invented and a phone media rule the mock never had).
#   Ada eyeball at least 99 percent still judges the built page;
#   no cell here fakes pixels, drift just reds before her loop.

use strict;
use warnings;

use Encode qw(decode encode FB_CROAK LEAVE_SRC);
use File::Find ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use URI::Escape qw(uri_escape uri_unescape);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib "$Bin/lib";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::Web::DancerApp;
use HTTP::Request::Common qw(GET);
use Local::PSGITest;

delete @ENV{ grep { /^DEVELOPER_DASHBOARD_/ } keys %ENV };
my $home = tempdir( CLEANUP => 1 );
$ENV{HOME} = $home;
chdir $home or die "chdir $home: $!";
my $is_windows = $^O eq 'MSWin32';
diag "740 rig leg: $^O";

my $zh  = "\x{4E2D}\x{6587}";
my $sep = ':' . ( '-' x 80 ) . ':';

sub write_bytes {
    my ( $path, $content ) = @_;
    my ( undef, $dir, undef ) = File::Spec->splitpath($path);
    make_path($dir) if $dir;
    open my $fh, '>', $path or die "write $path: $!";
    binmode $fh;
    print {$fh} $content;
    close $fh or die "close $path: $!";
}

sub as_text {
    my ($s) = @_;
    $s //= '';
    return $s if utf8::is_utf8($s);
    return eval { decode( 'UTF-8', $s, FB_CROAK | LEAVE_SRC ) } // $s;
}

sub count_of {
    my ( $haystack, $needle ) = @_;
    return scalar( () = $haystack =~ /\Q$needle\E/g );
}

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config   => $config,
    pages    => $store,
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
my $root = $paths->dashboards_root;
make_path($root);

sub request {
    my (%args) = @_;
    my $r = eval {
        $app->handle(
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1' },
            %args,
        );
    };
    return [ 'DIED', '', $@ // '' ] if !$r;
    my $body = $r->[2];
    if ( ref($body) eq 'HASH' && ref( $body->{stream} ) eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return [ $r->[0], $r->[1], as_text( $body // '' ), $r->[3] || {} ];
}


$store->save_page( Developer::Dashboard::PageDocument->from_instruction(
    "TITLE: Real740\n$sep\nBOOKMARK: real740\n$sep\nHTML: <p>REAL740</p>\n" ) );
my $token = $store->encode_page( Developer::Dashboard::PageDocument->from_instruction(
    "TITLE: T740SECRETTITLE\n$sep\nHTML: <p>TOK740BODY</p>\n" ) );
ok( length($token) > 20 && index( $store->load_transient_page($token)->canonical_instruction, 'T740SECRETTITLE' ) >= 0,
    '740 premise: the token is a real transient token the store itself decodes, not a made-up string' );

my $BROWSER = 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8';
sub browser { return { host => '127.0.0.1', accept => $BROWSER, @{ $_[0] || [] } } }
sub plain { my ($s,$b)=@_; return [ $s, 'text/plain; charset=utf-8', $b ] }
sub whole { my ($r)=@_; return [ $r->[0], $r->[1], $r->[2] ] }

my $NOT_FOUND = plain( 404, "Not found\n" );
my $INVALID   = plain( 400, "Invalid page id\n" );
my $NO_EDITOR = plain( 403, "Dashboard serve is running in read-only no-editor mode.\n" );
my $TOKEN_OFF = plain( 403, "Transient token URLs are disabled. Save the page as a bookmark file or set DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS=1.\n" );

# One shell judgement, used whole for every in-scope road so no
# road can carry half a shell: exact status and type, doctype,
# viewport, dashboard header, one exact h1, exact sentence once,
# a real keyboard link to /, no script, no external asset, focus
# never removed, and none of the caller's secrets anywhere.
sub shell_ok {
    my ( $r, $status, $heading, $sentence, $secrets ) = @_;
    my $b = $r->[2] // '';
    return 0 if $r->[0] ne $status || $r->[1] ne 'text/html; charset=utf-8';
    return 0 if $b !~ /\A<!DOCTYPE html>/i;
    return 0 if $b !~ /<meta[^>]+name="viewport"[^>]*>/;
    return 0 if $b !~ m{<header\b[^>]*>.*?Developer Dashboard.*?</header>}s;
    return 0 if count_of( $b, "<h1>$heading</h1>" ) != 1;
    return 0 if ( () = $b =~ /<h1\b/g ) != 1;
    return 0 if count_of( $b, $sentence ) != 1;
    return 0 if $b !~ m{<a\b(?=[^>]*\bhref="/")(?![^>]*\btabindex\s*=\s*["']?-\d+)[^>]*>Go to the dashboard</a>};
    return 0 if $b =~ /<script\b/i || $b =~ m{(?:src|href)\s*=\s*["']\s*(?:https?:)?//}i
          || $b =~ /\burl\s*\(/i || $b =~ /\@import\b/i;
    return 0 if $b =~ /outline\s*:\s*(?:none|0(?:px|em|rem|%)?)\b/i
          || $b =~ /outline-(?:style\s*:\s*none|width\s*:\s*0(?:px|em|rem|%)?\b)/i;
    for my $s ( @{ $secrets || [] }, $home ) {
        return 0 if defined $s && $s ne '' && index( $b, $s ) >= 0;
    }
    return 1;
}
sub diag_r { my ($r)=@_; return "got $r->[0] [$r->[1]] " . substr( $r->[2] // '', 0, 240 ) }

# --- 404 unknown route -------------------------------------------
{
    my $r = request( path => '/no-such-route', headers => browser() );
    ok( shell_ok( $r, 404, 'This page does not exist',
            'Nothing is saved at /no-such-route. Check the address, or go to the dashboard.' ),
        '740 404: a browser unknown route gets the approved shell whole, exact heading, sentence and dashboard link' )
      or diag diag_r($r);
    my $q = request( path => '/no-such-route', query => 'token=Q740SECRET&x=1',
        headers => browser( [ cookie => 'dd=C740SECRET' ] ) );
    ok( shell_ok( $q, 404, 'This page does not exist',
            'Nothing is saved at /no-such-route. Check the address, or go to the dashboard.',
            [ 'Q740SECRET', 'C740SECRET', '?' ] )
          && $q->[2] eq $r->[2],
        '740 404: query, token and cookie change nothing and appear nowhere, the shell byte-identical' )
      or diag diag_r($q);
    my $h = request( path => '/x<script>alert740</script>', headers => browser() );
    ok( shell_ok( $h, 404, 'This page does not exist',
            'Nothing is saved at /x%3Cscript%3Ealert740%3C/script%3E. Check the address, or go to the dashboard.',
            [ '<script>alert740' ] ),
        '740 404 hostile: markup in the path is percent-encoded once, never reflected raw' )
      or diag diag_r($h);
    my $enc = join '', map { sprintf '%%%02X', $_ } unpack 'C*', encode( 'UTF-8', $zh );
    my $n = request( path => "/$zh-740 a\"b", headers => browser() );
    ok( shell_ok( $n, 404, 'This page does not exist',
            "Nothing is saved at /$enc-740%20a%22b. Check the address, or go to the dashboard." ),
        '740 404 non-ASCII: Chinese, space and quote are encoded once in the shown path' )
      or diag diag_r($n);
}

# --- 400 invalid page id -----------------------------------------
for my $case ( [ 'bare', '/app/a<b' ], [ 'edit', '/app/a<b/edit' ], [ 'quote', '/app/a"b' ], [ 'source', '/app/a<b/source' ] ) {
    my $r = request( path => $case->[1], query => 'token=Q740SECRET', headers => browser() );
    ok( shell_ok( $r, 400, 'Invalid page id',
            'That address cannot be a page. Check the address, or go to the dashboard.',
            [ 'Q740SECRET', 'a<b', 'a"b' ] ),
        "740 400 $case->[0]: Ada exact heading and sentence in the shell, the invalid id itself never echoed" )
      or diag diag_r($r);
}

# --- 403 token URLs off, real token ------------------------------
{
    my $r = request( path => '/', query => 'token=' . uri_escape($token),
        headers => browser( [ cookie => 'dd=C740SECRET' ] ) );
    ok( shell_ok( $r, 403, 'This link needs token URLs switched on',
            'The owner can switch them on with DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS=1.',
            [ $token, 'T740SECRETTITLE', 'TOK740BODY', 'C740SECRET' ] ),
        '740 403 token: exact shell, the real token, its title and its body nowhere in it' )
      or diag diag_r($r);
    my $g = request( path => '/', query => 'token=garbage740', headers => browser() );
    ok( $g->[0] == 403 && $g->[2] eq $r->[2],
        '740 403 token: a garbage token answers the byte-identical shell, existence never revealed by difference' )
      or diag diag_r($g);
}

# --- No-editor roads ---------------------------------------------
$config->save_global_web_settings( no_editor => 1 );
{
    my $r = request( path => '/app/typo740', headers => browser() );
    ok( shell_ok( $r, 404, 'This page does not exist',
            'Nothing is saved at /app/typo740. Check the address, or go to the dashboard.' ),
        '740 404 no-editor missing: the shell names the address, no create invitation' )
      or diag diag_r($r);
    for my $case ( [ 'edit', '/app/real740/edit' ], [ 'source', '/app/real740/source' ], [ 'root', '/' ] ) {
        my $e = request( path => $case->[1], headers => browser() );
        ok( shell_ok( $e, 403, 'Editing is switched off',
                'This dashboard is running read-only, so pages can be viewed but not edited.',
                ['REAL740'] ),
            "740 403 no-editor $case->[0]: exact shell, page content never carried into the refusal" )
          or diag diag_r($e);
    }
    my $v = request( path => '/app/real740', headers => browser() );
    ok( $v->[0] == 200 && count_of( $v->[2], 'REAL740' ) >= 1,
        '740 control: read-only viewing of a real page stands 200 whole' );
    is_deeply( whole( request( path => '/app/typo740' ) ), $NOT_FOUND,
        '740 machine: no-editor missing without Accept is the standing plain 404 byte for byte' );
    is_deeply( whole( request( path => '/app/real740/edit', method => 'POST', body => 'instruction=x', headers => browser() ) ),
        $NO_EDITOR, '740 machine: a no-editor POST keeps the standing 403 even with a browser Accept' );
}
$config->save_global_web_settings( no_editor => 0 );

# --- Machine discrimination, bytes not presence ------------------
for my $accept ( undef, '*/*', 'text/*', 'application/json', 'text/plain',
    'text/html;q=0, */*;q=0.8', 'text/html;q=0.000', 'text/htmlx', '',
    'text/html; q=0', 'text/html;q=0.0', 'text/html;level=1;q=0',
    'text/html;q=0, text/html;q=0' )
{
    my %h = ( host => '127.0.0.1' );
    $h{accept} = $accept if defined $accept;
    my $name = defined $accept && $accept ne '' ? $accept : 'absent or empty';
    is_deeply( whole( request( path => '/no-such-route', headers => \%h ) ), $NOT_FOUND,
        "740 machine Accept [$name]: unknown route standing plain 404 byte for byte" );
}
is_deeply( whole( request( path => '/app/a<b', headers => { host => '127.0.0.1', accept => 'application/json' } ) ),
    $INVALID, '740 machine: invalid id as JSON client keeps the standing plain 400' );
is_deeply( whole( request( path => '/', query => 'token=' . uri_escape($token) ) ), $TOKEN_OFF,
    '740 machine: token road without Accept keeps the standing plain 403 whole' );
for my $case (
    [ 'POST unknown', { path => '/no-such-route', method => 'POST' }, $NOT_FOUND ],
    [ 'POST invalid', { path => '/app/a<b', method => 'POST' }, $INVALID ],
    [ 'ajax handler 404', { path => '/ajax/nope740.pl' }, plain( 404, "Ajax handler not found\n" ) ],
    [ 'ajax token 403', { path => '/ajax', query => 'token=' . uri_escape($token) }, $TOKEN_OFF ],
    [ 'static 404', { path => '/js/nope740.js' }, plain( 404, "Not Found\n" ) ],
    [ 'missing source 404, censused not widened', { path => '/app/typo740/source' }, $NOT_FOUND ],
    [ 'bare nested 404, censused not widened', { path => '/app/team/page740' }, $NOT_FOUND ],
  )
{
    is_deeply( whole( request( %{ $case->[1] }, headers => browser() ) ), $case->[2],
        "740 standing even for a browser Accept: $case->[0] byte for byte" );
}
{
    my $q = request( path => '/', headers => browser(),
        query => 'instruction=' . uri_escape("TITLE: Q740\n$sep\nHTML: x\n") );
    is_deeply( whole($q), $TOKEN_OFF,
        '740 standing: the query-string instruction transient 403 is no token URL and is not reshelled' );
    my $s = request( path => '/system/status', headers => browser() );
    ok( $s->[0] == 200 && $s->[1] eq 'application/json; charset=utf-8',
        '740 machine control: system status stays JSON under a browser Accept' );
}

for my $case (
    [ 'skill 404', { path => '/skill/nope740/home' }, plain( 404, "Skill 'nope740' not found\n" ) ],
    [ 'ajax bare 400', { path => '/ajax' }, plain( 400, "missing token\n" ) ],
    [ 'static 400', { path => '/js/../x740.js' }, plain( 400, "Bad Request\n" ) ],
    [ 'invalid mode 400', { path => '/',
        query => 'instruction=' . uri_escape("TITLE: X740\n$sep\nHTML: x\n") . '&mode=banana740' },
        plain( 400, "Invalid mode\n" ) ],
    [ 'HEAD unknown', { path => '/no-such-route', method => 'HEAD' }, $NOT_FOUND ],
  )
{
    is_deeply( whole( request( %{ $case->[1] }, headers => browser() ) ), $case->[2],
        "740 standing same-status face even for a browser Accept: $case->[0] byte for byte" );
}
{
    my $l = request( path => '/login', headers => browser() );
    ok( $l->[0] == 302 && $l->[1] eq 'text/plain; charset=utf-8'
          && $l->[2] eq "Redirecting\n" && ( $l->[3]{Location} // '' ) eq '/',
        '740 control: loopback login stands 302 Redirecting to / whole, never shelled' )
      or diag diag_r($l);
    for my $accept ( 'TEXT/HTML', 'text/html, text/html', 'text/html;level=1',
        'text/html;q=0.9', 'text/html;q=1', 'text/html; q=0.001',
        'text/html;level=1;q=0.5' ) {
        my $r = request( path => '/no-such-route',
            headers => { host => '127.0.0.1', accept => $accept } );
        ok( shell_ok( $r, 404, 'This page does not exist',
                'Nothing is saved at /no-such-route. Check the address, or go to the dashboard.' ),
            "740 Accept [$accept]: explicit html with non-zero quality shells, case and parameters honest" )
          or diag diag_r($r);
    }
}

# --- Empty bodies exact ------------------------------------------
is_deeply( whole( request( path => '/no-such-route', remote_addr => '192.0.2.9',
        headers => { host => 'example.test', accept => $BROWSER } ) ),
    plain( 401, '' ), '740 security: outsider 401 body empty byte for byte, no shell or hint' );
is_deeply( whole( request( path => '/no-such-route',
        headers => browser( [ 'sec-fetch-site' => 'cross-site' ] ) ) ),
    plain( 403, '' ), '740 security: CSRF refusal empty byte for byte under a browser Accept' );
is_deeply( whole( request( path => '/app/real740/edit', method => 'POST', body => 'instruction=x',
        headers => browser( [ origin => 'https://evil740.example' ] ) ) ),
    plain( 403, '' ), '740 security: foreign-origin POST refusal empty byte for byte' );

# --- 698 and ordinary controls -----------------------------------
{
    my $m = request( path => '/app/typo740', headers => browser() );
    ok( $m->[0] == 200 && count_of( $m->[2], '<h1>This page does not exist yet</h1>' ) == 1
          && !-e File::Spec->catfile( $root, 'typo740' ),
        '740 control: 698 create-by-URL stands exact and the GET created nothing' );
    my $r = request( path => '/app/real740', headers => browser() );
    ok( $r->[0] == 200 && count_of( $r->[2], 'REAL740' ) >= 1, '740 control: a real page stands' );
    my $root_r = request( path => '/', headers => browser() );
    ok( $root_r->[0] == 200, '740 control: root stands' );
}

# --- The wire: Accept must actually reach the app ----------------
{
    my $psgi = Developer::Dashboard::Web::DancerApp->build_psgi_app( app => $app );
    my $res = Local::PSGITest::request( $psgi,
        GET 'http://127.0.0.1/no-such-route?token=Q740SECRET', Accept => $BROWSER );
    my $b = as_text( $res->content // '' );
    ok( shell_ok( [ $res->code, $res->header('Content-Type') // '', $b ], 404,
            'This page does not exist',
            'Nothing is saved at /no-such-route. Check the address, or go to the dashboard.',
            ['Q740SECRET'] ),
        '740 wire: a real browser Accept through Dancer gets the shell, Accept plumbed not assumed' )
      or diag 'got ' . $res->code . ' [' . ( $res->header('Content-Type') // '' ) . '] ' . substr( $b, 0, 240 );
    my $m = Local::PSGITest::request( $psgi, GET 'http://127.0.0.1/no-such-route' );
    ok( $m->code == 404 && ( $m->content // '' ) eq "Not found\n",
        '740 wire machine: no Accept through Dancer keeps the standing plain bytes' )
      or diag 'got ' . $m->code . ' ' . substr( $m->content // '', 0, 120 );
    my $bad = Local::PSGITest::request( $psgi,
        GET 'http://127.0.0.1/app/a%3Cb', Accept => $BROWSER );
    ok( shell_ok( [ $bad->code, $bad->header('Content-Type') // '', as_text( $bad->content // '' ) ], 400,
            'Invalid page id', 'That address cannot be a page. Check the address, or go to the dashboard.' ),
        '740 wire: an encoded invalid id through Dancer gets the 400 shell at 400' )
      or diag 'got ' . $bad->code . ' ' . substr( $bad->content // '', 0, 240 );
    my $tok = Local::PSGITest::request( $psgi,
        GET 'http://127.0.0.1/?token=' . uri_escape($token), Accept => $BROWSER );
    ok( shell_ok( [ $tok->code, $tok->header('Content-Type') // '', as_text( $tok->content // '' ) ], 403,
            'This link needs token URLs switched on',
            'The owner can switch them on with DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS=1.',
            [ $token, 'T740SECRETTITLE', 'TOK740BODY' ] ),
        '740 wire root: a real browser token link through Dancer root_response gets the shell, token nowhere' )
      or diag 'got ' . $tok->code . ' ' . substr( $tok->content // '', 0, 240 );
    my $enc2 = Local::PSGITest::request( $psgi,
        GET 'http://127.0.0.1/x%252Fy740', Accept => $BROWSER );
    ok( shell_ok( [ $enc2->code, $enc2->header('Content-Type') // '', as_text( $enc2->content // '' ) ], 404,
            'This page does not exist',
            'Nothing is saved at /x%252Fy740. Check the address, or go to the dashboard.' ),
        '740 wire decode: %252F is decoded once by the wire and shown encoded once, never a second decode to /x/y' )
      or diag 'got ' . $enc2->code . ' ' . substr( $enc2->content // '', 0, 240 );
    $config->save_global_web_settings( no_editor => 1 );
    for my $case ( [ 'root', 'http://127.0.0.1/' ],
                   [ 'edit', 'http://127.0.0.1/app/real740/edit' ] )
    {
        my $e = Local::PSGITest::request( $psgi, GET $case->[1], Accept => $BROWSER );
        ok( shell_ok( [ $e->code, $e->header('Content-Type') // '', as_text( $e->content // '' ) ], 403,
                'Editing is switched off',
                'This dashboard is running read-only, so pages can be viewed but not edited.',
                ['REAL740'] ),
            "740 wire no-editor $case->[0]: through Dancer the exact shell, root bypass included" )
          or diag 'got ' . $e->code . ' ' . substr( $e->content // '', 0, 240 );
    }
    $config->save_global_web_settings( no_editor => 0 );
}

# --- Hostile read (Amara, 20 Dec): outer method and doubt -------
# An internal bookmark forward re-dispatches as GET, so judging
# the forwarded request shelled an outer browser POST and HEAD.
# The method that arrived decides. Conflicting text/html quality
# is doubt, and doubt keeps the standing body.
{
    write_bytes( "$root/book740", "/gone740target\n" );
    my $g = request( path => '/app/book740', headers => browser() );
    ok( shell_ok( $g, 404, 'This page does not exist',
            'Nothing is saved at /gone740target. Check the address, or go to the dashboard.' ),
        '740 bookmark control: a browser GET through a standing internal bookmark to a missing target shells' )
      or diag diag_r($g);
    for my $m (qw(POST HEAD)) {
        is_deeply( whole( request( path => '/app/book740', method => $m,
                body => 'x=1', headers => browser() ) ), $NOT_FOUND,
            "740 bookmark $m: the outer method decides, an internal GET forward never shells a $m" );
    }
    for my $a ( 'text/html;q=0, text/html', 'text/html, text/html;q=0',
                'text/html;q=0;q=1', 'text/html;foo="a,b";q=0' )
    {
        is_deeply( whole( request( path => '/no-such-route',
                headers => { host => '127.0.0.1', accept => $a } ) ), $NOT_FOUND,
            "740 doubt: conflicting or quoted text/html quality [$a] keeps the standing body byte for byte" );
    }
}

# --- Sana delta (20 Dec): doubt beside good, every carrier -----
# A malformed text/html entry beside a good one is the same doubt
# as a malformed entry alone: ignoring the bad entry, a naive
# quote toggle, or first/last/any-positive quality must all red.
# Lawful duplicate positives and a quoted positive still shell.
{
    for my $a ( 'text/html;q=bad, text/html',
                'text/html, text/html;q=2',
                'text/html;q=0.9x, text/html',
                'text/html;foo="a,b',
                'text/html;foo="a\" , b";q=0' )
    {
        is_deeply( whole( request( path => '/no-such-route',
                headers => { host => '127.0.0.1', accept => $a } ) ), $NOT_FOUND,
            "740 doubt beside good: malformed, unclosed or escaped-quote text/html [$a] keeps standing bytes whole" );
    }
    for my $a ( 'text/html;q=0.5, text/html;q=0.9',
                'text/html;foo="a,b";q=0.5' )
    {
        my $r = request( path => '/no-such-route',
            headers => { host => '127.0.0.1', accept => $a } );
        ok( shell_ok( $r, 404, 'This page does not exist',
                'Nothing is saved at /no-such-route. Check the address, or go to the dashboard.' ),
            "740 lawful positive [$a]: duplicate or quoted non-zero quality still shells, no false red" )
          or diag diag_r($r);
    }
    # handle() only, never wire proof: Dancer routes get/post only.
    for my $m (qw(PUT DELETE OPTIONS PATCH)) {
        is_deeply( whole( request( path => '/no-such-route', method => $m,
                headers => browser() ) ), $NOT_FOUND,
            "740 handle table $m: a non-GET method keeps standing bytes (not a wire claim)" );
    }
    # Carriers: every forward seat, GET control load-bearing first.
    write_bytes( "$root/tokbook740", "/?token=garbage740\n" );
    my $tg = request( path => '/app/tokbook740', headers => browser() );
    ok( shell_ok( $tg, 403, 'This link needs token URLs switched on',
            'The owner can switch them on with DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS=1.',
            ['garbage740'] ),
        '740 carrier control: browser GET through a standing bookmark to the root token road shells' )
      or diag diag_r($tg);
    is_deeply( whole( request( path => '/app/tokbook740', method => 'POST',
            body => 'x=1', headers => browser() ) ), $TOKEN_OFF,
        '740 carrier token POST: outer POST through the bookmark keeps exact TOKEN_OFF bytes' );
    write_bytes( "$root/nest740", "/app/book740\n" );
    my $ng = request( path => '/app/nest740', headers => browser() );
    ok( shell_ok( $ng, 404, 'This page does not exist',
            'Nothing is saved at /gone740target. Check the address, or go to the dashboard.' ),
        '740 carrier control: browser GET through nested bookmarks shells the missing target' )
      or diag diag_r($ng);
    is_deeply( whole( request( path => '/app/nest740', method => 'POST',
            body => 'x=1', headers => browser() ) ), $NOT_FOUND,
        '740 carrier nested POST: bookmark-to-bookmark forward never shells an outer POST' );
    write_bytes( "$root/editbook740", "/app/real740/edit\n" );
    $config->save_global_web_settings( no_editor => 1 );
    my $eg = request( path => '/app/editbook740', headers => browser() );
    ok( shell_ok( $eg, 403, 'Editing is switched off',
            'This dashboard is running read-only, so pages can be viewed but not edited.',
            ['REAL740'] ),
        '740 carrier control: no-editor browser GET through a bookmark to edit shells' )
      or diag diag_r($eg);
    is_deeply( whole( request( path => '/app/editbook740', method => 'POST',
            body => 'x=1', headers => browser() ) ), $NO_EDITOR,
        '740 carrier edit POST: outer POST through the bookmark keeps exact NO_EDITOR bytes' );
    $config->save_global_web_settings( no_editor => 0 );
}

# --- Sana delta 2: duplicate q order and Q case -----------------
# Duplicate q parameters are doubt in either order, not first or
# last wins, and parameter names are case-insensitive, so Q is q.
# Lawful duplicate and mixed-case positives still shell.
{
    for my $a ( 'text/html;q=1;q=0',
                'text/html;q=1;q=bad',
                'text/html;Q=0',
                'text/html;Q=1;q=0',
                'text/html;q=1;Q=bad',
                'text/html; Q = 0' )
    {
        is_deeply( whole( request( path => '/no-such-route',
                headers => { host => '127.0.0.1', accept => $a } ) ), $NOT_FOUND,
            "740 duplicate q: order and case [$a] keep standing bytes whole, never first or last wins" );
    }
    for my $a ( 'text/html;Q=0.5',
                'text/html;q=0.5;Q=1',
                'text/html;Q=1;q=0.5' )
    {
        my $r = request( path => '/no-such-route',
            headers => { host => '127.0.0.1', accept => $a } );
        ok( shell_ok( $r, 404, 'This page does not exist',
                'Nothing is saved at /no-such-route. Check the address, or go to the dashboard.' ),
            "740 lawful positive [$a]: mixed-case duplicate non-zero quality still shells, no false red" )
          or diag diag_r($r);
    }
}

# --- Ada FAIL (20 Dec): pass-39 mock CSS exact, whole census ---
# Normalised selector/declaration census, never substrings: one
# style element, no link, inline style, id, extra class, at-rule,
# important, duplicate selector or duplicate property, so no
# second rule can override the mock values behind green pins.
# Spelling that cannot move a pixel is canonicalised (whitespace,
# hex case and length, bold for 700, quotes only around font
# family names, never other values or generics - a quoted colour
# is invalid CSS the browser drops). h1 and p keep browser
# defaults as in the mock. The document itself is an exact
# skeleton (Sana delta, 20 Dec): style with no attributes, metas
# exact, no attributes anywhere except html lang and the button
# class/href, nesting and closing order exact, text only in
# header, h1, p, button and optional title, so media=print,
# hidden, rtl, extra text or broken nesting cannot green behind
# correct CSS text. Only additions allowed are ONE prescribed
# focus rule, exactly a.btn:focus-visible with outline 3px solid
# #16212e and outline-offset 2px (Ryan ruling, 20 Dec: the
# optional-variant space kept faulting - currentColor on white
# text, white, near-zero alpha, huge offsets, second overrides -
# so it closes; no absent-focus option, no other focus or outline
# rule or spelling), lang en or absent, and title. The style
# carries NO comments at all (a comment is refused, never
# stripped: deleting one invents tokens a browser never sees,
# ma/**/rgin; the earlier lawful comment-between-rules positive
# is retired by that ruling) and only the CSS ASCII set (tab, LF,
# FF, CR, space to tilde; VT, U+2028 and NBSP red, Perl \s being
# wider than CSS whitespace). overflow-wrap is
# REFUSED (Ryan ruling, 20 Dec): it is not non-pixel - the mock
# phone token cell overflows the 390 card and anywhere would
# wrap it, add a line and move the button, re-failing Ada. The
# standing mock overflow stays for Ada's later design loop, not
# a silent improvement here. No phone inset either.
my %MOCK_CSS = (
    body => { 'font-family' => '-apple-system,Segoe UI,Roboto,sans-serif',
              background => '#f7f9fb', margin => '0', color => '#1c2733' },
    header => { background => '#16212e', color => '#ffffff',
                padding => '16px 20px', 'font-weight' => '700' },
    main => { 'max-width' => '460px', margin => '60px auto', background => '#ffffff',
              border => '1px solid #d5dde5', 'border-radius' => '12px', padding => '24px' },
    'a.btn' => { display => 'inline-block', 'margin-top' => '14px', background => '#2273c2',
                 color => '#ffffff', 'text-decoration' => 'none', 'border-radius' => '8px',
                 padding => '11px 18px', 'font-weight' => '600' },
);
sub _css_value {
    my ( $prop, $v ) = @_;
    $v =~ s/\A\s+|\s+\z//g; $v =~ s/\s+/ /g; $v =~ s/\s*,\s*/,/g;
    if ( $prop eq 'font-family' ) {
        # Quotes only around family names; a quoted generic is a
        # family name, not the generic, so it stays quoted and reds.
        my %generic = map { $_ => 1 } qw(serif sans-serif monospace cursive fantasy system-ui ui-serif ui-sans-serif ui-monospace ui-rounded math emoji fangsong inherit initial unset);
        $v = join ',', map {
            my $f = $_;
            $f =~ s/\A(["'])(.+)\1\z/$2/ if $f !~ /\A["']([^"']+)["']\z/ || !$generic{ lc $1 };
            $f;
        } split /,/, $v;
    }
    $v =~ s/#([0-9a-fA-F]{3})\b/'#' . join '', map { lc($_) x 2 } split \/\/, $1/ge;
    $v =~ s/#([0-9a-fA-F]{6})\b/'#' . lc $1/ge;
    $v = '700' if $prop eq 'font-weight' && $v eq 'bold';
    return $v;
}
sub mock_css_verdict {
    my ( $b, $want_h1, $want_p ) = @_;
    $b //= '';
    # Exact skeleton whole: no attribute, element, text node or
    # nesting beyond the mock can hide behind correct CSS text.
    # Only ASCII whitespace may sit between tags.
    my $ws = qr/[ \t\r\n]*/;
    return 'document skeleton'
      if $b !~ m{\A(?i:<!DOCTYPE html>)$ws<html(?: lang="en")?>$ws<head>$ws<meta charset="(?i:utf-8)" ?/?>$ws<meta (?:name="viewport" content="width=device-width,${ws}initial-scale=1"|content="width=device-width,${ws}initial-scale=1" name="viewport") ?/?>$ws(?:<title>[^<>]+</title>$ws)?<style>(.*?)</style>$ws</head>$ws<body>$ws<header>Developer Dashboard</header>$ws<main>$ws<h1>([^<>]+)</h1>$ws<p>([^<>]+)</p>$ws<a (?:class="btn" href="/"|href="/" class="btn")>Go to the dashboard</a>$ws</main>$ws</body>$ws</html>$ws\z}s;
    my ( $css, $h1, $para ) = ( $1, $2, $3 );
    return 'h1 text' if defined $want_h1 && $h1 ne $want_h1;
    return 'p text'  if defined $want_p  && $para ne $want_p;
    return 'style outside the CSS ASCII set' if $css =~ /[^\t\n\f\r -~]/;
    return 'at-rule, important or comment' if $css =~ /@|!|\/\*/;
    my %rules;
    while ( $css =~ /\G\s*([^{}]+?)\s*\{([^{}]*)\}/gc ) {
        my ( $sel, $body ) = ( $1, $2 );
        $sel =~ s/\s+/ /g; $sel =~ s/\A\s+|\s+\z//g;
        return "duplicate selector $sel" if $rules{$sel};
        my %decl;
        for my $d ( split /;/, $body ) {
            next if $d =~ /\A\s*\z/;
            return "bad declaration $d" if $d !~ /\A\s*([a-z-]+)\s*:\s*(.+?)\s*\z/si;
            my $prop = lc $1;
            return "duplicate property $sel $prop" if exists $decl{$prop};
            $decl{$prop} = _css_value( $prop, $2 );
        }
        $rules{$sel} = \%decl;
    }
    return 'unparsed CSS tail' if substr( $css, pos($css) // 0 ) =~ /\S/;
    for my $sel ( sort keys %MOCK_CSS ) {
        my $got = delete $rules{$sel} or return "missing $sel";
        return "$sel declarations differ from the mock"
          if join( ';', map { "$_=$got->{$_}" } sort keys %$got )
          ne join( ';', map { "$_=$MOCK_CSS{$sel}{$_}" } sort keys %{ $MOCK_CSS{$sel} } );
    }
    my $f = delete $rules{'a.btn:focus-visible'};
    return 'prescribed focus rule absent' if !$f;
    return 'focus rule is not the one prescribed visible outline'
      if join( ';', map { "$_=$f->{$_}" } sort keys %$f )
      ne 'outline=3px solid #16212e;outline-offset=2px';
    return 'extra selectors ' . join( ',', sort keys %rules ) if %rules;
    return '';
}
{
    # The judge itself: mock-exact greens, one-value and override
    # mutants red by name, so the census cannot be vacuous.
    my $good = '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">'
      . '<meta name="viewport" content="width=device-width,initial-scale=1"><title>x</title>'
      . '<style>body{font-family:-apple-system,Segoe UI,Roboto,sans-serif;background:#f7f9fb;margin:0;color:#1c2733}'
      . 'header{background:#16212e;color:#fff;padding:16px 20px;font-weight:700}'
      . 'main{max-width:460px;margin:60px auto;background:#fff;border:1px solid #d5dde5;border-radius:12px;padding:24px}'
      . 'a.btn{display:inline-block;margin-top:14px;background:#2273c2;color:#fff;text-decoration:none;border-radius:8px;padding:11px 18px;font-weight:600}'
      . 'a.btn:focus-visible{outline:3px solid #16212e;outline-offset:2px}</style>'
      . '</head><body><header>Developer Dashboard</header><main><h1>h</h1><p>s</p>'
      . '<a class="btn" href="/">Go to the dashboard</a></main></body></html>';
    is( mock_css_verdict( $good, 'h', 's' ), '',
        '740 mock judge: pass-39 skeleton and CSS exact plus visible focus greens' );
    my %mutant = (
        colour       => sub { $_[0] =~ s/#f7f9fb/#f4f6f8/ },
        size         => sub { $_[0] =~ s/460px/512px/ },
        margin       => sub { $_[0] =~ s/60px auto/56px auto/ },
        radius       => sub { $_[0] =~ s/border-radius:12px/border-radius:10px/ },
        'font stack' => sub { $_[0] =~ s/-apple-system,Segoe UI,Roboto/Arial,Helvetica/ },
        'phone media' => sub { $_[0] =~ s{</style>}{\@media (max-width:560px){main{margin:24px 16px}}</style>} },
        'h1 default moved' => sub { $_[0] =~ s{</style>}{h1{font-size:28px}</style>} },
        'duplicate selector override' => sub { $_[0] =~ s{</style>}{main{margin:0}</style>} },
        'later universal override'    => sub { $_[0] =~ s{</style>}{*{margin:0}</style>} },
        'duplicate property' => sub { $_[0] =~ s/margin:60px auto/margin:60px auto;margin:0/ },
        important    => sub { $_[0] =~ s/margin:60px auto/margin:60px auto !important/ },
        'second style' => sub { $_[0] .= '<style>main{margin:0}</style>' },
        'inline style' => sub { $_[0] =~ s/<a /<a style="margin:0" / },
        'extra class'  => sub { $_[0] =~ s/class="btn"/class="btn wide"/ },
        'box sizing'   => sub { $_[0] =~ s/main\{/main{box-sizing:border-box;/ },
        'wrapper element' => sub { $_[0] =~ s/<main>/<div><main>/ },
        'style media print' => sub { $_[0] =~ s/<style>/<style media="print">/ },
        'style disabled'    => sub { $_[0] =~ s/<style>/<style disabled>/ },
        'style plain type'  => sub { $_[0] =~ s/<style>/<style type="text\/plain">/ },
        'main hidden'       => sub { $_[0] =~ s/<main>/<main hidden>/ },
        'button hidden'     => sub { $_[0] =~ s/<a /<a hidden / },
        'html rtl'          => sub { $_[0] =~ s/<html /<html dir="rtl" / },
        'p align centre'    => sub { $_[0] =~ s/<p>/<p align="center">/ },
        'header align'      => sub { $_[0] =~ s/<header>/<header align="center">/ },
        'extra main text'   => sub { $_[0] =~ s/<main>/<main>EXTRA740/ },
        'extra header text' => sub { $_[0] =~ s/Developer Dashboard/Developer Dashboard EXTRA740/ },
        'text after main'   => sub { $_[0] =~ s{</main>}{</main>EXTRA740} },
        'text after html'   => sub { $_[0] .= 'EXTRA740' },
        'nbsp before h1'    => sub { $_[0] =~ s/<main>/<main>&nbsp;/ },
        'raw nbsp before h1' => sub { $_[0] =~ s/<main>/<main>\x{a0}/ },
        'main closed early' => sub { $_[0] =~ s/<main>/<main><\/main>/ },
        'header wraps main' => sub { $_[0] =~ s{</header><main>}{<main>}; $_[0] =~ s{</main>}{</main></header>} },
        'meta refresh'      => sub { $_[0] =~ s/<meta charset="utf-8">/<meta http-equiv="refresh" content="0">/ },
        'charset iso'       => sub { $_[0] =~ s/utf-8/iso-8859-1/ },
        'unquoted class'    => sub { $_[0] =~ s/<main>/<main class=wide>/ },
        'unquoted btn'      => sub { $_[0] =~ s/class="btn"/class=btn/ },
        'extra p text'      => sub { $_[0] =~ s/<p>s/<p>s EXTRA740/ },
        'quoted background' => sub { $_[0] =~ s/background:#f7f9fb/background:"#f7f9fb"/ },
        'quoted padding'    => sub { $_[0] =~ s/padding:24px/padding:"24px"/ },
        'quoted generic'    => sub { $_[0] =~ s/sans-serif/"sans-serif"/ },
        'transparent focus' => sub { $_[0] =~ s/outline:3px solid #16212e/outline:3px solid transparent/ },
        'hidden focus'      => sub { $_[0] =~ s/outline:3px solid/outline:3px hidden/ },
        'focus currentColor invisible' => sub { $_[0] =~ s/outline:3px solid #16212e/outline:3px solid/ },
        'focus white' => sub { $_[0] =~ s/outline:3px solid #16212e/outline:3px solid #ffffff/ },
        'focus rgba white' => sub { $_[0] =~ s/outline:3px solid #16212e/outline:3px solid rgba(255,255,255,1)/ },
        'focus hex alpha' => sub { $_[0] =~ s/outline:3px solid #16212e/outline:3px solid #16212e01/ },
        'focus huge offset' => sub { $_[0] =~ s/outline-offset:2px/outline-offset:9999px/ },
        'focus negative offset' => sub { $_[0] =~ s/outline-offset:2px/outline-offset:-100px/ },
        'focus offset only' => sub { $_[0] =~ s/outline:3px solid #16212e;// },
        'focus hairline' => sub { $_[0] =~ s/outline:3px/outline:.1px/ },
        'focus second override' => sub { $_[0] =~ s{</style>}{a:focus-visible{outline-color:#ffffff}</style>} },
        'focus absent' => sub { $_[0] =~ s/a\.btn:focus-visible\{[^}]*\}// },
        'comment in selector' => sub { $_[0] =~ s/main\{/ma\/**\/in{/ },
        'comment in property' => sub { $_[0] =~ s/margin:60px/ma\/**\/rgin:60px/ },
        'comment in dimension' => sub { $_[0] =~ s/460px/460\/**\/px/ },
        'comment between rules' => sub { $_[0] =~ s/\}main/}\/*x*\/main/ },
        'vertical tab in CSS' => sub { $_[0] =~ s/60px auto/60px\x0bauto/ },
        'line separator in CSS' => sub { $_[0] =~ s/60px auto/60px\x{2028}auto/ },
        'nbsp in CSS' => sub { $_[0] =~ s/60px auto/60px\x{a0}auto/ },
        'lang zh' => sub { $_[0] =~ s/lang="en"/lang="zh"/ },
        'lang ar' => sub { $_[0] =~ s/lang="en"/lang="ar"/ },
        'overflow wrap kept' => sub { $_[0] =~ s{</style>}{p{overflow-wrap:anywhere}</style>} },
    );
    for my $name ( sort keys %mutant ) {
        my $m = $good; $mutant{$name}->($m);
        ok( $m ne $good && mock_css_verdict( $m, 'h', 's' ) ne '',
            "740 mock judge mutant [$name]: reds by name, never behind green substrings" )
          or diag "mutant $name judged clean";
    }
    for my $case (
        [ 'quoted family', sub { $_[0] =~ s/Segoe UI/"Segoe UI"/ } ],
        [ 'no lang or title', sub { $_[0] =~ s/ lang="en"//; $_[0] =~ s{<title>x</title>}{} } ],
        [ 'pretty whitespace', sub { $_[0] =~ s/></>\n  </g } ],
        [ 'prescribed focus spelling', sub { $_[0] =~ s/outline:3px solid #16212e;outline-offset:2px/OUTLINE-OFFSET :  2px ; outline: 3px   solid   #16212E/ } ],
        [ 'form feed CSS whitespace', sub { $_[0] =~ s/\}main/}\fmain/ } ],
        [ 'href first', sub { $_[0] =~ s/class="btn" href="\/"/href="\/" class="btn"/ } ],
      )
    {
        my $m = $good; $case->[1]->($m);
        is( mock_css_verdict( $m, 'h', 's' ), '',
            "740 mock judge lawful [$case->[0]]: no false red on a mock-exact shell" );
    }
    my @shells = (
        [ '404', request( path => '/no-such-route', headers => browser() ),
          'This page does not exist', 'Nothing is saved at /no-such-route. Check the address, or go to the dashboard.' ],
        [ '400', request( path => '/app/a<b', headers => browser() ),
          'Invalid page id', 'That address cannot be a page. Check the address, or go to the dashboard.' ],
        [ '403 token', request( path => '/', query => 'token=garbage740', headers => browser() ),
          'This link needs token URLs switched on', 'The owner can switch them on with DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS=1.' ],
    );
    $config->save_global_web_settings( no_editor => 1 );
    push @shells, [ '403 no-editor', request( path => '/app/real740/edit', headers => browser() ),
        'Editing is switched off', 'This dashboard is running read-only, so pages can be viewed but not edited.' ];
    $config->save_global_web_settings( no_editor => 0 );
    for my $c (@shells) {
        is( mock_css_verdict( $c->[1][2], $c->[2], $c->[3] ), '',
            "740 mock CSS $c->[0]: pass-39 design exact whole, browser h1/p defaults, no phone media" )
          or diag "verdict: " . mock_css_verdict( $c->[1][2], $c->[2], $c->[3] ) . ' ' . diag_r( $c->[1] );
    }
}

done_testing();

__END__

=head1 NAME

t/1267-issue740-error-shell.t - browser error shell, machine bytes standing

=head1 PURPOSE

Pins issue 740: browser navigation 404, 400 and both 403s get
the approved dashboard shell exact, while machine, empty-body,
Ajax, static and censused out-of-scope roads keep standing bytes.

=head1 WHY IT EXISTS

Bare plain text stranded the user at exactly the moment they
needed orientation, and a careless shell would leak tokens,
reflect hostile paths, or break every machine client.

=head1 WHEN TO USE

Run on any change to error responses, Accept handling, Dancer
header plumbing, no-editor, transient tokens or page id refusal.

=head1 HOW TO USE

 prove -Ilib t/1267-issue740-error-shell.t

=head1 WHAT USES IT

The 740 pair, its pin attacker, hostile read and merge proof.

=head1 EXAMPLES

A browser GET of /no-such-route answers 404 with the shell; the
same request without Accept answers the standing plain bytes.

=cut
