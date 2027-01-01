#!/usr/bin/env perl
#
# t/1308-issue863-head-session-gates.t
#
# Issue 863: HEAD/session/WebSocket gates (the 588 group 3 ticket),
# as scoped by Ryan's ruling of 1 Jan 2027 on the ticket (comment
# 8280913003), on Priya's master mapping at c337db07
# (~/workspace/d2/priya/863-investigation.md).
#
# SEATED, pinned here:
#   1. HEAD /logout deletes the presented helper session (session
#      half only; the helper-account half is closed, fixed by 573).
#   2. HEAD on a saved page runs the page's CODE.
#   3. An empty-token POST /action dies inside the transient road
#      and surfaces as a 500.
#   4. A skill authorisation hook can force a 401/403 onto the
#      built-in favicon and login routes. The built-ins get
#      shielded from halting skill hooks; skill hooks stay
#      effective on skill routes.
# CLOSED / RULED OUT, not pinned: item 1b (account half, 573),
# item 6 (collector bind gate, 573 cell 85), item 5 (singleton
# stop, DD-626/Q-028 deliberate design) and item 7 (loopback
# session exemption, deliberate design at WebSocket.pm:3292-3313).
# A bug ticket does not override a recorded design decision.
#
# THE CONTRACTS, behaviour not mechanism:
#   1. HEAD is a safe method: it must not end a session. After a
#      HEAD /logout the presented session still stands (the record
#      and a real GET / with its cookie both say so), the response
#      does not expire the session cookie in any form (no
#      Max-Age=0 in any letter case, no past Expires date, no
#      emptied cookie value), and the account stands. The HEAD
#      answer itself carries no exact pinned code - any
#      non-deleting answer passes - but it must be a real answer:
#      non-zero and not an error at the backend seat, not 5xx at
#      the served seat (Gitar findings 1-3, Ryan's adjudication).
#      GET /logout beside it still ends the presented session
#      exactly as today - the control is asserted first, so a fix
#      that disables logout altogether cannot green this file.
#   2. After a GET control proves the page CODE really runs, a
#      HEAD on the same page answers 200 and the CODE side effect
#      does not move; a later GET runs it again. A HEAD on a
#      CODE-free page still answers 200.
#   3. Every empty/absent-token shape (no body, token= with an id,
#      id only, token= alone, token= in the query) answers a clean
#      4xx in words: the request does not die, the status is never
#      500, and the PageDocument death text never surfaces. The
#      standing roads beside it are asserted: an ordinary token
#      still gets the exact transient 403 while transient URLs are
#      disabled, and a sound token still answers on the transient
#      action road while they are allowed - a fix that refuses
#      every /action post cannot green this file.
#   4. Staged through the real PSGI stack with one installed
#      skill whose before hook halts with a distinctive 403
#      marker on the favicon, on /login and on its own skill
#      route: the favicon answers its real icon, GET /login
#      answers the real login challenge with no marker, a valid
#      POST /login answers 302 with a standing session cookie,
#      and the same hook still halts its own skill route with
#      its marker - shielding the built-ins never disarms the
#      hook where it belongs.
#
# Every state-dependent cell asserts its premise first (a real
# login, a live session, a CODE counter that moved on GET), so no
# cell can pass on an unmet premise. Windows/Mac legs are unrun
# by this file and are never claimed as passes.

use strict;
use warnings;
use utf8;

use FindBin qw($Bin);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use HTTP::Request::Common qw(GET HEAD POST);
use Test::More;

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib "$Bin/../t/lib";

use Developer::Dashboard::ActionRunner;
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::Web::DancerApp;
use Local::PSGITest;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

my $paths      = Developer::Dashboard::PathRegistry->new( home => $home );
my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store      = Developer::Dashboard::PageStore->new( paths => $paths );
my $config     = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $auth       = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions   = Developer::Dashboard::SessionStore->new( paths => $paths );
my $runtime    = Developer::Dashboard::PageRuntime->new( paths => $paths );
my $prompt     = Developer::Dashboard::Prompt->new( paths => $paths, indicators => $indicators );
my $actions    = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );

my $app = Developer::Dashboard::Web::App->new(
    actions  => $actions,
    auth     => $auth,
    config   => $config,
    pages    => $store,
    prompt   => $prompt,
    runtime  => $runtime,
    sessions => $sessions,
);

my $HELPER_HOST = 'dashboard-helper.example:17890';
my $REMOTE      = '203.0.113.5';

# request(%args)
# One normalized request against the backend, draining a streamed
# body the way the route layer does. A death inside handle() is
# returned as status 0 with the error in the body, so a cell can
# assert "did not die" instead of the file aborting.
# Input: path plus optional method, query, body, remote_addr, host, cookie.
# Output: list of ( status, body, headers hash reference ).
sub request {
    my (%args) = @_;
    my %headers;
    $headers{host}   = $args{host}   if exists $args{host};
    $headers{cookie} = $args{cookie} if exists $args{cookie};
    my $result = eval {
        $app->handle(
            path        => $args{path},
            method      => $args{method} || 'GET',
            query       => defined $args{query} ? $args{query} : '',
            body        => defined $args{body}  ? $args{body}  : '',
            remote_addr => $args{remote_addr},
            ( exists $args{no_headers} ? () : ( headers => \%headers ) ),
        );
    };
    return ( 0, "died: $@", {} ) if !$result;
    my $body = $result->[2];
    if ( ref $body eq 'HASH' && ref $body->{stream} eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return ( $result->[0], defined $body && !ref $body ? $body : '', $result->[3] || {} );
}

# login(%args)
# A real helper login POST on the helper tier.
# Input: username, password.
# Output: list of ( status, cookie string, session id ).
sub login {
    my (%args) = @_;
    my ( $code, undef, $headers ) = request(
        path        => '/login',
        method      => 'POST',
        body        => "username=$args{username}&password=$args{password}",
        remote_addr => $REMOTE,
        host        => $HELPER_HOST,
    );
    my ($id) = ( $headers->{'Set-Cookie'} || '' ) =~ /dashboard_session=([^;]+)/;
    $id = '' if !defined $id;
    return ( $code, $id ne '' ? "dashboard_session=$id" : '', $id );
}

my $marker_file = File::Spec->catfile( $home, 'code863-counter.log' );
my $marker_path = $marker_file;
$marker_path =~ s{\\}{/}g;

# marker_hits()
# How many times the saved page's CODE block has really run.
# Output: integer.
sub marker_hits {
    return 0 if !-f $marker_file;
    open my $fh, '<:raw', $marker_file or die "Unable to read $marker_file: $!";
    my @lines = <$fh>;
    close $fh;
    return scalar @lines;
}

# cookie_expires_session($set_cookie)
# Whether a Set-Cookie header kills the session cookie, in any
# of the forms a fix could use: an emptied dashboard_session
# value, a Max-Age of zero or less in any letter case, or an
# Expires date at or before the Unix epoch spellings a logout
# uses (a past date generally, judged by the 1970 epoch marker
# and by a parsed time in the past where the date parses).
# Input: the raw Set-Cookie header value, possibly empty.
# Output: true if the header expires or empties the session
# cookie, false otherwise.
sub cookie_expires_session {
    my ($set_cookie) = @_;
    return 0 if !defined $set_cookie || $set_cookie eq '';
    return 0 if $set_cookie !~ /dashboard_session/i;
    return 1 if $set_cookie =~ /dashboard_session\s*=\s*(?:""|''|;|$)/i;
    return 1 if $set_cookie =~ /max-age\s*=\s*-?\d+/i && $set_cookie =~ /max-age\s*=\s*(-?\d+)/i && $1 <= 0;
    if ( $set_cookie =~ /expires\s*=\s*([^;]+)/i ) {
        my $when = $1;
        return 1 if $when =~ /1970/;
        require HTTP::Date;
        my $epoch = HTTP::Date::str2time($when);
        return 1 if defined $epoch && $epoch <= time();
    }
    return 0;
}

# ---------------------------------------------------------------------------
# Item 1: HEAD /logout must not delete the presented session.
# ---------------------------------------------------------------------------
{
    $auth->add_user( username => 'helper863', password => 'helper-pass-863', role => 'helper' );

    my ( $login_code, $cookie, $session_id ) = login(
        username => 'helper863', password => 'helper-pass-863' );
    ok( $login_code == 302 && $session_id ne '',
        '863 item 1 premise: a real helper login POST answers 302 with a session cookie' )
      or diag "login answered $login_code";

    my ($home_code) = request(
        path => '/', remote_addr => $REMOTE, host => $HELPER_HOST, cookie => $cookie );
    ok( $home_code == 200 && defined $sessions->get($session_id),
        '863 item 1 premise: the minted session stands and serves the home route' )
      or diag "home answered $home_code";

    # Control first: GET /logout ends the presented session, so
    # the HEAD cells below judge a live logout road, not a dead one.
    my ( undef, $cookie2, $session2 ) = login(
        username => 'helper863', password => 'helper-pass-863' );
    my ( $get_code, undef, $get_headers ) = request(
        path => '/logout', remote_addr => $REMOTE, host => $HELPER_HOST, cookie => $cookie2 );
    my ($after_get) = request(
        path => '/', remote_addr => $REMOTE, host => $HELPER_HOST, cookie => $cookie2 );
    ok( $get_code == 302 && !defined $sessions->get($session2) && $after_get == 401,
        '863 item 1 control: GET /logout still ends its presented session (302, record gone, home route then 401)' )
      or diag "GET logout $get_code, after $after_get";

    my ( $head_code, undef, $head_headers ) = request(
        path => '/logout', method => 'HEAD',
        remote_addr => $REMOTE, host => $HELPER_HOST, cookie => $cookie );
    my ($after_head) = request(
        path => '/', remote_addr => $REMOTE, host => $HELPER_HOST, cookie => $cookie );
    ok( defined $sessions->get($session_id) && $after_head == 200
          && $head_code != 0 && $head_code < 500,
        '863 item 1: HEAD /logout leaves the presented session standing (record present, home route still 200) and answers a non-zero, non-error status, no exact code pinned' )
      or diag "HEAD logout $head_code, after $after_head";
    ok( !cookie_expires_session( $head_headers->{'Set-Cookie'} ),
        '863 item 1: HEAD /logout does not expire the session cookie in any form (no Max-Age zero in any case, no past Expires date, no emptied value)' )
      or diag 'Set-Cookie: ' . ( $head_headers->{'Set-Cookie'} || '' );
    ok( defined $auth->get_user('helper863'),
        '863 item 1: HEAD /logout leaves the helper account standing' );

    # A second HEAD, on the session the first one must have left
    # standing, is judged the same way - no one-shot pass.
    my ( $head2_code, undef, undef ) = request(
        path => '/logout', method => 'HEAD',
        remote_addr => $REMOTE, host => $HELPER_HOST, cookie => $cookie );
    my ($after_head2) = request(
        path => '/', remote_addr => $REMOTE, host => $HELPER_HOST, cookie => $cookie );
    ok( defined $sessions->get($session_id) && $after_head2 == 200
          && $head2_code != 0 && $head2_code < 500,
        '863 item 1: a repeated HEAD /logout still leaves the session standing and still answers a non-zero, non-error status' )
      or diag "second HEAD $head2_code, after $after_head2";
}

# ---------------------------------------------------------------------------
# Item 2: HEAD on a saved page must not run the page CODE.
# ---------------------------------------------------------------------------
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $code = "open my \$c, '>>', '$marker_path' or die \$!; print \$c qq{ran\\n}; close \$c; print 'CODEOUT863';";
    $store->save_page(
        Developer::Dashboard::PageDocument->from_instruction(
            "TITLE: T863\n$sep\nBOOKMARK: probe863\n$sep\nCODE1: $code\n$sep\nHTML: <p>PAGE863</p>\n"
        ) );
    $store->save_page(
        Developer::Dashboard::PageDocument->from_instruction(
            "TITLE: T863 plain\n$sep\nBOOKMARK: plain863\n$sep\nHTML: <p>PLAIN863</p>\n"
        ) );

    my ( $get_code, $get_body ) = request( path => '/app/probe863', remote_addr => '127.0.0.1', host => '127.0.0.1' );
    ok( $get_code == 200 && marker_hits() == 1 && index( $get_body, 'CODEOUT863' ) >= 0,
        '863 item 2 premise: GET on the saved page answers 200, runs its CODE once and serves its output' )
      or diag "GET $get_code, hits " . marker_hits();

    my ( $head_code, undef ) = request(
        path => '/app/probe863', method => 'HEAD', remote_addr => '127.0.0.1', host => '127.0.0.1' );
    ok( $head_code == 200 && marker_hits() == 1,
        '863 item 2: HEAD on the saved page answers 200 and its CODE does not run (counter unmoved)' )
      or diag "HEAD $head_code, hits " . marker_hits();

    my ( $head2_code, undef ) = request(
        path => '/app/probe863', method => 'HEAD', remote_addr => '127.0.0.1', host => '127.0.0.1' );
    ok( $head2_code == 200 && marker_hits() == 1,
        '863 item 2: a repeated HEAD still does not run the CODE' )
      or diag "second HEAD $head2_code, hits " . marker_hits();

    my $hits_before_get2 = marker_hits();
    my ( $get2_code, undef ) = request( path => '/app/probe863', remote_addr => '127.0.0.1', host => '127.0.0.1' );
    ok( $get2_code == 200 && marker_hits() == $hits_before_get2 + 1,
        '863 item 2 guard: GET after the HEADs still runs the CODE once more, the page road itself unharmed' )
      or diag "GET $get2_code, hits " . marker_hits();

    my ( $plain_code, undef ) = request(
        path => '/app/plain863', method => 'HEAD', remote_addr => '127.0.0.1', host => '127.0.0.1' );
    is( $plain_code, 200, '863 item 2 guard: HEAD on a CODE-free page still answers 200' );
}

# ---------------------------------------------------------------------------
# Item 3: empty-token POST /action must not die into a 500.
# ---------------------------------------------------------------------------
{
    # Standing roads first, so the empty cells judge a live
    # action road: an ordinary supplied token, transient URLs
    # disabled, gets the exact transient 403.
    my ( $ctl_code, $ctl_body ) = request(
        path => '/action', method => 'POST', query => 'atoken=junk863', body => '',
        remote_addr => '127.0.0.1', host => '127.0.0.1' );
    ok( $ctl_code == 403 && $ctl_body =~ /Transient token URLs are disabled/,
        '863 item 3 premise: an ordinary action token, transient URLs disabled, answers the exact 403 in words' )
      or diag "control $ctl_code " . substr( $ctl_body, 0, 120 );

    for my $shape (
        [ 'no body at all',        { body => '' } ],
        [ 'token= with an id',     { body => 'token=&id=probe863' } ],
        [ 'an id and no token',    { body => 'id=probe863' } ],
        [ 'token= and no id',      { body => 'token=' } ],
        [ 'token= in the query',   { query => 'token=', body => 'id=probe863' } ],
      )
    {
        my ( $name, $args ) = @$shape;
        my ( $code, $body ) = request(
            path => '/action', method => 'POST',
            remote_addr => '127.0.0.1', host => '127.0.0.1', %$args );
        ok( $code >= 400 && $code < 500
              && $body =~ /[A-Za-z]/
              && index( $body, 'did not contain any sections' ) < 0,
            "863 item 3: POST /action with $name answers a clean 4xx in words, never a death or a 500" )
          or diag "answered $code " . substr( $body, 0, 160 );
    }

    # The sound road still answers where transient URLs stand
    # allowed: a real encoded page token beside an action id is
    # judged by the action road, never refused as empty.
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $sound_token = $store->encode_page(
        Developer::Dashboard::PageDocument->from_instruction(
            "TITLE: T863 sound\n$sep\nHTML: transient body 863\n" ) );
    {
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        my ( $ok_code, $ok_body ) = request(
            path => '/action', method => 'POST',
            body => "token=$sound_token&id=go863",
            remote_addr => '127.0.0.1', host => '127.0.0.1' );
        ok( $ok_code >= 200 && $ok_code < 500
              && index( $ok_body, 'did not contain any sections' ) < 0,
            '863 item 3 guard: a sound token on the transient action road still answers where transient URLs are allowed' )
          or diag "answered $ok_code " . substr( $ok_body, 0, 160 );
    }
}

# ---------------------------------------------------------------------------
# Item 4: halting skill hooks must not reach the built-in favicon
# or login routes, and must stay effective on skill routes.
# Staged through the real PSGI stack (t/76, t/124 shapes).
# ---------------------------------------------------------------------------
{
    my $skill_lib = File::Spec->catdir( $paths->skills_root, 'hook863', 'lib' );
    make_path($skill_lib);
    my $module = File::Spec->catfile( $skill_lib, 'Dashboard.pm' );
    open my $fh, '>', $module or die "Unable to write $module: $!";
    print {$fh} <<'PERL';
package Local::Hook863;
use Dancer2 appname => 'DeveloperDashboard';
hook before => sub {
    my $p = request->path;
    if ( $p eq '/favicon.ico' || $p eq '/login' || $p eq '/skill863/guarded' ) {
        status 403;
        halt 'SKILL-HOOK-HALT-863';
    }
};
get '/skill863/guarded' => sub { return 'SKILL-ROUTE-863'; };
1;
PERL
    close $fh or die "Unable to close $module: $!";

    my $psgi_app = Developer::Dashboard::Web::DancerApp->build_psgi_app(
        app => $app, paths => $paths );

    # Premise: the hook is really installed and halting where it
    # belongs - its own skill route - so a shield that disarmed
    # every hook could not green the built-in cells by accident.
    my $guarded = Local::PSGITest::request( $psgi_app, GET 'http://dashboard-helper.example:17890/skill863/guarded' );
    ok( $guarded->code == 403 && $guarded->content =~ /SKILL-HOOK-HALT-863/,
        '863 item 4 premise: the staged skill hook halts its own skill route with its 403 marker' )
      or diag 'guarded ' . $guarded->code . ' ' . substr( $guarded->content, 0, 120 );

    my $favicon = Local::PSGITest::request( $psgi_app, GET 'http://dashboard-helper.example:17890/favicon.ico' );
    ok( $favicon->code == 200 && $favicon->content !~ /SKILL-HOOK-HALT-863/ && length( $favicon->content ) > 0,
        '863 item 4: the built-in favicon answers its icon, never the halting skill hook' )
      or diag 'favicon ' . $favicon->code . ' ' . substr( $favicon->content, 0, 120 );

    my $challenge = Local::PSGITest::request( $psgi_app, GET 'http://dashboard-helper.example:17890/login' );
    ok( $challenge->content !~ /SKILL-HOOK-HALT-863/
          && $challenge->content =~ /Helper access requires login/,
        '863 item 4: GET /login answers the real login challenge, never the halting skill hook' )
      or diag 'login GET ' . $challenge->code . ' ' . substr( $challenge->content, 0, 120 );

    my $login_req = POST 'http://dashboard-helper.example:17890/login',
      [ username => 'helper863', password => 'helper-pass-863' ];
    my $login_res = Local::PSGITest::request( $psgi_app, $login_req );
    my ($psgi_id) = ( $login_res->header('Set-Cookie') || '' ) =~ /dashboard_session=([^;]+)/;
    ok( $login_res->code == 302 && defined $psgi_id && $psgi_id ne ''
          && defined $sessions->get($psgi_id),
        '863 item 4: POST /login through the stack answers 302 with a standing session, never the halting skill hook' )
      or diag 'login POST ' . $login_res->code . ' ' . substr( $login_res->content, 0, 120 );

    # The served HEAD shapes through the stack as well: a PSGI
    # HEAD /logout must leave that standing session alone, and a
    # PSGI HEAD on the saved page must not run its CODE.
    my $psgi_cookie = 'dashboard_session=' . ( defined $psgi_id ? $psgi_id : '' );
    my $head_logout = Local::PSGITest::request( $psgi_app,
        HEAD 'http://dashboard-helper.example:17890/logout', Cookie => $psgi_cookie );
    ok( defined $psgi_id && $psgi_id ne '' && defined $sessions->get($psgi_id)
          && $head_logout->code < 500,
        '863 item 1 served: HEAD /logout through the stack leaves the session standing and answers no 5xx, no exact code pinned' )
      or diag 'PSGI HEAD logout ' . $head_logout->code;

    my $hits_before = marker_hits();
    my $head_page = Local::PSGITest::request( $psgi_app,
        HEAD 'http://127.0.0.1:17890/app/probe863' );
    ok( $head_page->code == 200 && marker_hits() == $hits_before,
        '863 item 2 served: HEAD on the saved page through the stack answers 200 and runs no CODE' )
      or diag 'PSGI HEAD page ' . $head_page->code . ', hits ' . marker_hits();
}

done_testing();

__END__

=head1 NAME

t/1308-issue863-head-session-gates.t - HEAD, session and skill-hook gates for issue 863

=head1 PURPOSE

Pins the four defects seated by Ryan's 1 Jan 2027 ruling on issue
863: HEAD /logout deleting the presented session, HEAD on a saved
page running its CODE, an empty-token POST /action dying into a
500, and a halting skill authorisation hook reaching the built-in
favicon and login routes while staying effective on skill routes.

=head1 WHY IT EXISTS

Each defect was re-verified live against master c337db07 in the
863 investigation before the ticket was seated. These pins keep
the fixes honest at the exact shapes that reproduced: real login
POSTs, a CODE side-effect counter, the five empty-token shapes,
and a real PSGI stack carrying one halting skill.

=head1 WHEN TO USE

Run it whenever the request method handling, the logout road, the
transient action road, or the Dancer2 skill-hook loading changes.

=head1 HOW TO USE

  prove -lv t/1308-issue863-head-session-gates.t

=head1 WHAT USES IT

The repository test suite, through C<prove -lr t>.

=head1 EXAMPLES

Run it together with the neighbouring session and route contracts:

  prove -lv t/125-logout-login-tier-routing.t t/124-favicon-route.t t/1308-issue863-head-session-gates.t

=cut
