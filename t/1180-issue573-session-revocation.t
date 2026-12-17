#!/usr/bin/env perl
#
# t/1180-issue573-session-revocation.t
#
# Issue 573: helper session revocation. The defect, on the
# code this file was written against: a helper session is a
# file-backed bearer record valid for twelve hours, and the
# only checks ever made on it are that the record exists,
# that it has not expired, and that the remote address still
# matches. The account record is never read. So rotating a
# compromised password cuts nothing, removing the account
# cuts nothing while any other helper stands, re-adding a
# helper resurrects sessions the last-helper removal appeared
# to close, a registered Ajax route accepts a removed
# user's session with zero helper accounts and no API key,
# a live WebSocket connection keeps output and send past
# everything, an old session's logout deletes the replacement
# account that reused its username, logout itself deletes
# the account instead of ending the one session presented,
# there is no command to list or revoke sessions, and the
# auth commands print the stored salt and PBKDF2 hash whole.
#
# THE RULINGS PINNED HERE (Ryan, final for this issue).
# Account and epoch are checked every time a session is
# presented, beside an explicit revoke command; session ids
# are never listed whole. This file pins behaviour, not the
# mechanism: every valid session below is minted by a real
# login POST, every event is the product's own account
# operation or the real d2 command, and no cell names a
# field, a file layout or a function the fix might choose.
# The one staged record is the legacy cell, which by
# definition is a record in the old shape. No cell sleeps
# between a login and its revoking event, so an epoch that
# is only a one-second timestamp will not hold these pins;
# the epoch must really change on every cut.
#
# 1. Rotation (add-user again under the same name, new
#    password) cuts every issued session of that user at
#    once: the ordinary helper route, a registered Ajax
#    route, and WebSocket admission. A second helper stands
#    throughout, asserted, so the any-helper-exists check
#    can never mask the defect. The other user is untouched,
#    the new password logs in, the old one is refused.
# 2. Removal likewise, and re-adding a helper never
#    resurrects a cut session, the last-helper case
#    included: sole helper removed, a helper re-added, the
#    old session stays dead on both routes.
# 3. A registered Ajax handler is never invoked by a gone
#    account. This is asserted on the handler's side effect,
#    a marker file it appends to on every invocation, never
#    on the status code alone. The API key path is unchanged,
#    and a valid session on a registered route still works,
#    as the product stands today.
# 4. A live WebSocket connection is dropped on the
#    revocation sweep, in scope for this issue. THE BOUND:
#    10 seconds from the revoking operation returning. The
#    sweep cadence is the implementation's choice, but it
#    must act well inside 10 seconds: by that bound the
#    connection is closed by the server, or its output has
#    stopped (no tick in the 2.5 second window that starts
#    at the bound) and a send no longer reaches the command.
#    Output flowing before the event is asserted, the echo
#    send working before the event is asserted, and a
#    control connection for another user must keep streaming
#    through it all. Live rotation is the event pinned;
#    removal is pinned at admission and on both HTTP routes.
# 5. Username reuse: the old session is dead and its logout
#    cannot delete the replacement account. Logout ends the
#    presented session only, keeps the account, and leaves a
#    second session of the same user standing; the revoke
#    command is the cut for all of them. NOTE for the fix:
#    keeping the account reverses the old throwaway-account
#    behaviour, so the older pins that assert logout removes
#    the account (the web app and tier routing suites) need
#    the ruled amendment in the same pass. A loud refusal
#    when the session deletion itself is refused by storage
#    is NOT pinned here, because it is not honestly
#    stageable: permission bits do not refuse root, which
#    some legs run as, Windows refuses by different rules,
#    and no error shape has been ruled. It is named here so
#    the gap is a decision, not an oversight.
# 6. No auth output prints a salt or a password hash, in any
#    mode. The auth command has no output modes to check:
#    add-user, list-users and remove-user take no format
#    flag and print one JSON shape each, verified in the
#    command core and the help catalog when this was written.
#    All three are driven for real and checked for the stored
#    values themselves, not only for the field names.
# 7. THE EXPLICIT COMMAND CONTRACT, fitted to the standing
#    d2 auth grammar (positional username, one JSON shape on
#    stdout, the remove-user shape {"removed": name}):
#      d2 auth revoke-sessions <username>
#          Revokes every session of that user, password
#          unchanged, account kept. Exits 0 and prints a JSON
#          object carrying "revoked_sessions": "<username>".
#          An unknown username is an honest error: a non-zero
#          exit and a message naming the user, never silent
#          success.
#      d2 auth revoke-sessions --all
#          Revokes every helper session standing. Exits 0 and
#          prints a JSON object carrying
#          "revoked_sessions": "all".
#      d2 auth list-sessions
#          Prints a JSON array of the standing sessions, each
#          entry carrying "username", "expires_at" and
#          "session_id_prefix": the first 8 characters of the
#          session id and no more. A session id is the bearer
#          token itself, so the whole id must never appear in
#          any auth output, revoke output included.
#    At the baseline none of these commands exists and an
#    unknown auth action exits 0 in silence, so every cell
#    below asserts the output shape or the behavioural cut,
#    never the exit code alone, and the file completes.
# 8. A legacy session record without the epoch fails closed:
#    everyone logs in again at upgrade. The staged record is
#    unexpired, remote-matched and names a standing account,
#    so only the missing epoch can refuse it.
#
# Harness: the hermetic App->handle shape of the tier routing
# suite for HTTP (the ordinary route is the dashboard home
# route itself; streamed Ajax bodies are drained through
# their writer, the way the route layer does, so the handler
# really runs), the real bin/d2 in a throwaway home for the
# commands, and the non-loopback presentation of the
# WebSocket session suites with Local::WebSocketProbe for the
# socket cells, skipping by name with an exact count where a
# machine has no reachable non-loopback interface.
#
# Baseline expectation at 413db3b9: every revocation cell
# red, every premise and guard green, the file completes.
#
# HOW TO USE: prove -b t/1180-issue573-session-revocation.t

use strict;
use warnings;

use Capture::Tiny qw(capture);
use Config ();
use Digest::SHA qw(sha256_hex);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Socket::INET ();
use JSON::PP ();
use POSIX qw(strftime);
use Test::More;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, '..', 'lib' );
use lib File::Spec->catdir( $Bin, 'lib' );

use Developer::Dashboard::ActionRunner;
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
use Local::WebSocketProbe;

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $JSON = JSON::PP->new->allow_nonref->canonical;

# Child processes this file causes - the saved Ajax handler
# and the real d2 - must load this checkout, however the file
# itself was invoked. The checkout lib goes first, the built
# arch directory beside it for the compiled part.
{
    my @front = (
        File::Spec->catdir( $REPO, 'lib' ),
        File::Spec->catdir( $REPO, 'blib', 'arch' ),
    );
    $ENV{PERL5LIB} = join( $Config::Config{path_sep},
        @front, defined $ENV{PERL5LIB} && $ENV{PERL5LIB} ne '' ? $ENV{PERL5LIB} : () );
}
delete $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};

$SIG{PIPE} = 'IGNORE';

my $HELPER_HOST = 'helper.example:7890';
my $REMOTE      = '203.0.113.5';
my $WS_BOUND    = 10;

# wfile($path, $content)
# Writes one fixture file, creating parent directories.
# Input: absolute file path, content string.
# Output: none; dies when the file cannot be written.
sub wfile {
    my ( $path, $content ) = @_;
    make_path( dirname($path) );
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    return;
}

# build_runtime($home, $paths, $config)
# Builds the web app and its registries around one home, and
# anchors HOME and the working directory there, because the
# layer stack resolves from both.
# Input: home path, optional path registry and config.
# Output: runtime hash reference.
sub build_runtime {
    my ( $home, $paths, $config ) = @_;
    $ENV{HOME} = $home;
    chdir $home or die "Unable to chdir to $home: $!";
    $paths ||= Developer::Dashboard::PathRegistry->new( home => $home );
    my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $store      = Developer::Dashboard::PageStore->new( paths => $paths );
    $config      ||= Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    my $auth       = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
    my $sessions   = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $runtime    = Developer::Dashboard::PageRuntime->new( paths => $paths );
    my $prompt     = Developer::Dashboard::Prompt->new( paths => $paths, indicators => $indicators );
    my $actions    = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );
    my $rt = {
        home => $home, paths => $paths, files => $files, store => $store,
        config => $config, auth => $auth, sessions => $sessions,
        runtime => $runtime, prompt => $prompt, actions => $actions,
    };
    $rt->{app} = _app_for($rt);
    return $rt;
}

# _app_for($rt)
# Constructs one web app around a runtime's registries.
# Input: runtime hash reference.
# Output: Developer::Dashboard::Web::App object.
sub _app_for {
    my ($rt) = @_;
    return Developer::Dashboard::Web::App->new(
        actions  => $rt->{actions},
        auth     => $rt->{auth},
        config   => $rt->{config},
        pages    => $rt->{store},
        prompt   => $rt->{prompt},
        runtime  => $rt->{runtime},
        sessions => $rt->{sessions},
    );
}

# request($rt, %args)
# Issues one normalized request, draining a streamed body
# through its writer the way the route layer does, so a
# saved Ajax handler really executes.
# Input: runtime, path, optional method, query, body,
# remote_addr, host, cookie, api_key, api_secret.
# Output: list of ( status, body text, headers hashref ).
sub request {
    my ( $rt, %args ) = @_;
    my %headers = ( host => $args{host} || $HELPER_HOST );
    $headers{cookie}            = $args{cookie}     if defined $args{cookie} && $args{cookie} ne '';
    $headers{'x-dd-api-key'}    = $args{api_key}    if defined $args{api_key};
    $headers{'x-dd-api-secret'} = $args{api_secret} if defined $args{api_secret};
    my $result = $rt->{app}->handle(
        path        => $args{path},
        method      => $args{method} || 'GET',
        query       => defined $args{query} ? $args{query} : '',
        body        => defined $args{body}  ? $args{body}  : '',
        remote_addr => $args{remote_addr} || $REMOTE,
        headers     => \%headers,
    );
    my $body = $result->[2];
    if ( ref $body eq 'HASH' && ref $body->{stream} eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return ( $result->[0], defined $body && !ref $body ? $body : '', $result->[3] || {} );
}

# ordinary($rt, $cookie, $remote)
# The ordinary helper-gated route: the dashboard home route.
# Input: runtime, cookie, optional remote address.
# Output: status code.
sub ordinary {
    my ( $rt, $cookie, $remote ) = @_;
    my ($code) = request( $rt, path => '/', cookie => $cookie,
        ( $remote ? ( remote_addr => $remote ) : () ) );
    return $code;
}

# login($rt, $username, $password, $remote)
# A real login POST. The passwords in this file are form-safe
# by construction, so no encoding question arises.
# Input: runtime, username, password, optional remote.
# Output: list of ( status, cookie or empty, id or empty ).
sub login {
    my ( $rt, $username, $password, $remote ) = @_;
    my ( $code, undef, $headers ) = request(
        $rt,
        path   => '/login',
        method => 'POST',
        body   => "username=$username&password=$password",
        ( $remote ? ( remote_addr => $remote ) : () ),
    );
    my ($id) = ( $headers->{'Set-Cookie'} || '' ) =~ /dashboard_session=([^;]+)/;
    $id = '' if !defined $id;
    return ( $code, $id ne '' ? "dashboard_session=$id" : '', $id );
}

# marker_hits($rt)
# How many times the registered Ajax handler has really run.
# Input: runtime carrying a marker path.
# Output: integer.
sub marker_hits {
    my ($rt) = @_;
    return 0 if !-e $rt->{marker};
    open my $fh, '<', $rt->{marker} or die "Unable to read marker: $!";
    my @lines = <$fh>;
    close $fh;
    return scalar @lines;
}

# ajax($rt, %args)
# One request to the registered Ajax route.
# Input: runtime, cookie or api credentials.
# Output: list of ( status, marker hits after the request ).
sub ajax {
    my ( $rt, %args ) = @_;
    my ($code) = request( $rt, path => '/ajax/revoke-probe.json', query => 'type=json', %args );
    return ( $code, marker_hits($rt) );
}

# =====================================================================
# HTTP: rotation, removal, the Ajax marker, reuse, logout, the
# legacy record, and the last helper. One hermetic home, the
# registered handler staged the way the cross-site suite stages
# it: a saved page whose Ajax code is saved on first render,
# then the route named in the API registry.
# =====================================================================
{
    my $rt = build_runtime( tempdir( CLEANUP => 1 ) );
    $rt->{marker} = File::Spec->catfile( $rt->{home}, 'ajax-marker.txt' );
    ( my $marker_path = $rt->{marker} ) =~ s{\\}{/}g;
    my $handler = qq{ open my \$m, ">>", "$marker_path"; print \$m "hit\\n"; close \$m; print j { ok => 1 }; };
    wfile(
        File::Spec->catfile( $rt->{paths}->dashboards_root, 'revocation-ajax' ),
        "TITLE: RA\n:--------------------------------------------------------------------------------:\n"
          . "BOOKMARK: revocation-ajax\n:--------------------------------------------------------------------------------:\n"
          . "HTML: <script>var configs={};</script>\n:--------------------------------------------------------------------------------:\n"
          . "CODE1: Ajax jvar => 'configs.demo', type => 'json', code => q{$handler}, file => 'revoke-probe.json';\n",
    );
    request( $rt, path => '/app/revocation-ajax', remote_addr => '127.0.0.1', host => '127.0.0.1:7890' );
    wfile( File::Spec->catfile( $rt->{paths}->config_root, 'api.json' ),
        sprintf( '{"machine":{"secret":"%s","ajax":["/ajax/revoke-probe.json"]}}', sha256_hex('sekret-573') ) );
    $rt->{config} = Developer::Dashboard::Config->new( files => $rt->{files}, paths => $rt->{paths} );
    $rt->{app}    = _app_for($rt);
    my %key = ( api_key => 'machine', api_secret => 'sekret-573' );

    my ( $code, $hits ) = ajax( $rt, %key );
    is( $code, 200, 'premise: the API key reaches the registered Ajax route' );
    is( $hits, 1,   'premise: the handler really ran - its marker moved' );
    ( $code, $hits ) = ajax($rt);
    is( $code, 403, 'guard: the registered route without credentials is forbidden' );
    is( $hits, 1,   'guard: the forbidden request never invoked the handler' );

    # --- 1. Rotation ------------------------------------------------
    $rt->{auth}->add_user( username => 'rotatee', password => 'rotatee-old-123', role => 'helper' );
    $rt->{auth}->add_user( username => 'stander', password => 'stander-pass-123', role => 'helper' );
    my ( undef, $rotatee_cookie ) = login( $rt, 'rotatee', 'rotatee-old-123' );
    my ( undef, $stander_cookie ) = login( $rt, 'stander', 'stander-pass-123' );

    is( ordinary( $rt, $rotatee_cookie ), 200, 'premise: the rotatee session works before rotation' );
    my $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $rotatee_cookie );
    ok( $code == 200 && $hits == $before + 1,
        'premise: the rotatee session invokes the registered handler before rotation' )
      or diag("code $code, marker $before to $hits");
    is( ordinary( $rt, $stander_cookie ), 200,
        'premise: a second helper stands, so the any-helper check cannot mask the cut' );

    $rt->{auth}->add_user( username => 'rotatee', password => 'rotatee-new-456', role => 'helper' );

    is( ordinary( $rt, $rotatee_cookie ), 401,
        '(1) rotation cuts the issued session at once on the ordinary route' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $rotatee_cookie );
    ok( $code == 403 && $hits == $before,
        '(1) rotation cuts the issued session on the registered Ajax route, handler never invoked' )
      or diag("code $code, marker $before to $hits");
    is( ordinary( $rt, $stander_cookie ), 200, '(1) the other user is untouched by the rotation' );
    my ($old_code) = login( $rt, 'rotatee', 'rotatee-old-123' );
    is( $old_code, 401, '(1) the old password is refused' );
    my ( $new_code, $new_cookie ) = login( $rt, 'rotatee', 'rotatee-new-456' );
    is( $new_code, 302, '(1) the new password logs in' );
    is( ordinary( $rt, $new_cookie ), 200, '(1) the session minted after rotation works' );

    # --- 2 and 3. Removal, and the handler marker -------------------
    $rt->{auth}->add_user( username => 'removee', password => 'removee-pass-123', role => 'helper' );
    my ( undef, $removee_cookie ) = login( $rt, 'removee', 'removee-pass-123' );
    is( ordinary( $rt, $removee_cookie ), 200, 'premise: the removee session works before removal' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $removee_cookie );
    ok( $code == 200 && $hits == $before + 1,
        'premise: the removee session invokes the registered handler before removal' )
      or diag("code $code, marker $before to $hits");
    is( ordinary( $rt, $stander_cookie ), 200,
        'premise: another helper still stands at the removal' );

    $rt->{auth}->remove_user('removee');

    is( ordinary( $rt, $removee_cookie ), 401,
        '(2) removal cuts the issued session at once while another helper stands' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $removee_cookie );
    ok( $code == 403 && $hits == $before,
        '(3) the registered handler is never invoked by the gone account - marker, not status alone' )
      or diag("code $code, marker $before to $hits");
    is( ordinary( $rt, $stander_cookie ), 200, '(2) the other user is untouched by the removal' );
    my ($gone_code) = login( $rt, 'removee', 'removee-pass-123' );
    is( $gone_code, 401, '(2) the removed account cannot log in again' );
    $rt->{auth}->add_user( username => 'newcomer', password => 'newcomer-pass-123', role => 'helper' );
    is( ordinary( $rt, $removee_cookie ), 401,
        '(2) re-adding a helper never resurrects the removed session' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, %key );
    ok( $code == 200 && $hits == $before + 1,
        '(3) guard: the API key path is unchanged by revocation' )
      or diag("code $code, marker $before to $hits");
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $stander_cookie );
    ok( $code == 200 && $hits == $before + 1,
        '(3) guard: a valid session on a registered route still works, as the product stands' )
      or diag("code $code, marker $before to $hits");

    # --- 5. Username reuse ------------------------------------------
    $rt->{auth}->add_user( username => 'reusee', password => 'reusee-first-123', role => 'helper' );
    my ( undef, $stale_cookie ) = login( $rt, 'reusee', 'reusee-first-123' );
    is( ordinary( $rt, $stale_cookie ), 200, 'premise: the first reusee session works' );
    $rt->{auth}->remove_user('reusee');
    $rt->{auth}->add_user( username => 'reusee', password => 'reusee-second-456', role => 'helper' );
    my ( $replacement_code, $replacement_cookie ) = login( $rt, 'reusee', 'reusee-second-456' );
    is( $replacement_code, 302, 'premise: the replacement account logs in with its own password' );
    is( ordinary( $rt, $stale_cookie ), 401,
        '(5) the old session is dead against the replacement account' );
    request( $rt, path => '/logout', cookie => $stale_cookie );
    my ($after_stale_logout) = login( $rt, 'reusee', 'reusee-second-456' );
    is( $after_stale_logout, 302,
        '(5) the old session logout cannot delete the replacement account' );
    is( ordinary( $rt, $replacement_cookie ), 200,
        '(5) the replacement session stands through the stale logout' );

    # --- 5. Logout ends the presented session only ------------------
    $rt->{auth}->add_user( username => 'logoutee', password => 'logoutee-pass-123', role => 'helper' );
    my ( undef, $first_cookie,  $first_id )  = login( $rt, 'logoutee', 'logoutee-pass-123' );
    my ( undef, $second_cookie, $second_id ) = login( $rt, 'logoutee', 'logoutee-pass-123' );
    is( ordinary( $rt, $first_cookie ),  200, 'premise: the first logoutee session works' );
    is( ordinary( $rt, $second_cookie ), 200, 'premise: the second logoutee session works' );
    ok( $first_id ne '' && $second_id ne '' && $first_id ne $second_id,
        'premise: the two logins minted two distinct sessions' );
    request( $rt, path => '/logout', cookie => $first_cookie );
    is( ordinary( $rt, $first_cookie ), 401, '(5) logout ends the presented session' );
    is( ordinary( $rt, $second_cookie ), 200,
        '(5) logout leaves the second session standing - the revoke command is the cut for all' );
    my ($again_code) = login( $rt, 'logoutee', 'logoutee-pass-123' );
    is( $again_code, 302, '(5) logout keeps the account - the same password logs in again' );

    # --- 8. The legacy record fails closed --------------------------
    $rt->{auth}->add_user( username => 'legacyuser', password => 'legacy-pass-123', role => 'helper' );
    my ( $legacy_login, $legacy_fresh ) = login( $rt, 'legacyuser', 'legacy-pass-123' );
    ok( $legacy_login == 302 && ordinary( $rt, $legacy_fresh ) == 200,
        'premise: the legacy account stands and a fresh login for it works' );
    my $legacy_id = 'a1573' x 12 . 'a157';
    my %legacy_record = (
        session_id  => $legacy_id,
        username    => 'legacyuser',
        role        => 'helper',
        remote_addr => $REMOTE,
        created_at  => strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 600 ) ),
        expires_at  => strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() + 6 * 3600 ) ),
        updated_at  => strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( time() - 600 ) ),
    );
    wfile( File::Spec->catfile( $rt->{paths}->sessions_root, "$legacy_id.json" ),
        $JSON->encode( \%legacy_record ) );
    ok( $legacy_record{expires_at} gt strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime() )
          && $legacy_record{remote_addr} eq $REMOTE
          && join( ',', sort keys %legacy_record )
             eq 'created_at,expires_at,remote_addr,role,session_id,updated_at,username',
        'premise: the staged record is the old shape only, unexpired and remote-matched' );
    is( ordinary( $rt, "dashboard_session=$legacy_id" ), 401,
        '(8) a session record without the epoch fails closed on the ordinary route' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => "dashboard_session=$legacy_id" );
    ok( $code == 403 && $hits == $before,
        '(8) the legacy record fails closed on the registered route too, handler never invoked' )
      or diag("code $code, marker $before to $hits");

    # --- 2. The last helper -----------------------------------------
    $rt->{auth}->remove_user( $_->{username} ) for $rt->{auth}->list_users;
    $rt->{auth}->add_user( username => 'lastie', password => 'lastie-pass-123', role => 'helper' );
    my ( undef, $lastie_cookie ) = login( $rt, 'lastie', 'lastie-pass-123' );
    my @standing = $rt->{auth}->list_users;
    is( scalar @standing, 1, 'premise: lastie is the sole helper standing' );
    is( ordinary( $rt, $lastie_cookie ), 200, 'premise: the sole helper session works' );
    $rt->{auth}->remove_user('lastie');
    is( ordinary( $rt, $lastie_cookie ), 401,
        'guard: with zero helpers the ordinary route is closed' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $lastie_cookie );
    ok( $code == 403 && $hits == $before,
        '(2) with zero helper accounts the registered route refuses the gone session, handler never invoked' )
      or diag("code $code, marker $before to $hits");
    $rt->{auth}->add_user( username => 'phoenix', password => 'phoenix-pass-123', role => 'helper' );
    is( ordinary( $rt, $lastie_cookie ), 401,
        '(2) re-adding a helper after the last removal does not resurrect the session' );
    $before = marker_hits($rt);
    ( $code, $hits ) = ajax( $rt, cookie => $lastie_cookie );
    ok( $code == 403 && $hits == $before,
        '(2) the resurrected-in-appearance session stays dead on the registered route too' )
      or diag("code $code, marker $before to $hits");
    my ( $phoenix_code, $phoenix_cookie ) = login( $rt, 'phoenix', 'phoenix-pass-123' );
    ok( $phoenix_code == 302 && ordinary( $rt, $phoenix_cookie ) == 200,
        'guard: the newly added helper logs in and works' );
}

# =====================================================================
# The real d2 auth commands, in their own throwaway home: no salt
# or hash in any output, then list-sessions and revoke-sessions
# under the contract in the header. The sessions are minted by
# real logins against the same home the commands administer; the
# in-process runtime and the command were verified to agree on
# the users and sessions roots for one home.
# =====================================================================
{
    my $rt        = build_runtime( tempdir( CLEANUP => 1 ) );
    my $dashboard = File::Spec->catfile( $REPO, 'bin', 'd2' );
    my $lib       = File::Spec->catdir( $REPO, 'lib' );

    # run_d2(@args) - the real command in this home.
    # Output: list of ( combined output, exit code ).
    my $run_d2 = sub {
        my (@args) = @_;
        my $status;
        my ( $stdout, $stderr ) = capture { $status = system $^X, "-I$lib", $dashboard, @args };
        return ( $stdout . $stderr, defined $status ? $status >> 8 : -1 );
    };

    # leaks($output, @records) - true when a stored salt or hash
    # value, or either field name, appears in the output.
    my $leaks = sub {
        my ( $output, @records ) = @_;
        return 1 if $output =~ /"salt"|"password_hash"/;
        for my $record (@records) {
            for my $field (qw(salt password_hash)) {
                my $value = $record->{$field} || '';
                return 1 if $value ne '' && index( $output, $value ) >= 0;
            }
        }
        return 0;
    };

    my ( $add_out, $add_exit ) = $run_d2->( 'auth', 'add-user', 'cli_one', 'cli-one-pass-123' );
    ok( $add_exit == 0 && $add_out =~ /"username"\s*:\s*"cli_one"/,
        'premise: d2 auth add-user creates the user and names it' )
      or diag("exit $add_exit, output: $add_out");
    my $one_record = $rt->{auth}->get_user('cli_one') || {};
    ok( length( $one_record->{salt} || '' ) >= 32 && length( $one_record->{password_hash} || '' ) >= 32,
        'premise: the stored record really holds a salt and a hash to leak' );
    ok( !$leaks->( $add_out, $one_record ),
        '(6) add-user prints no salt and no password hash, value or field' );

    $rt->{auth}->add_user( username => 'cli_two', password => 'cli-two-pass-123', role => 'helper' );
    my $two_record = $rt->{auth}->get_user('cli_two') || {};
    my ( $list_out, $list_exit ) = $run_d2->( 'auth', 'list-users' );
    ok( $list_exit == 0 && $list_out =~ /cli_one/ && $list_out =~ /cli_two/,
        'premise: list-users names both standing users' )
      or diag("exit $list_exit, output: $list_out");
    ok( !$leaks->( $list_out, $one_record, $two_record ),
        '(6) list-users prints no salt and no password hash for any user' );

    $rt->{auth}->add_user( username => 'cli_gone', password => 'cli-gone-pass-123', role => 'helper' );
    my $gone_record = $rt->{auth}->get_user('cli_gone') || {};
    my ( $remove_out, $remove_exit ) = $run_d2->( 'auth', 'remove-user', 'cli_gone' );
    ok( $remove_exit == 0 && !$leaks->( $remove_out, $gone_record ),
        '(6) guard: remove-user output carries no salt or hash either' );

    my ( undef, $one_cookie, $one_id ) = login( $rt, 'cli_one', 'cli-one-pass-123' );
    my ( undef, $two_cookie, $two_id ) = login( $rt, 'cli_two', 'cli-two-pass-123' );
    ok( ordinary( $rt, $one_cookie ) == 200 && ordinary( $rt, $two_cookie ) == 200
          && length($one_id) > 16 && length($two_id) > 16,
        'premise: both command-home sessions work before any revoke' );

    my ( $sessions_out, $sessions_exit ) = $run_d2->( 'auth', 'list-sessions' );
    ok( $sessions_exit == 0 && $sessions_out =~ /cli_one/ && $sessions_out =~ /cli_two/,
        '(7) list-sessions names the users holding standing sessions' )
      or diag("exit $sessions_exit, output: $sessions_out");
    my $one_prefix = substr( $one_id, 0, 8 );
    my $two_prefix = substr( $two_id, 0, 8 );
    ok( $sessions_out =~ /"session_id_prefix"\s*:\s*"\Q$one_prefix\E"/
          && $sessions_out =~ /"session_id_prefix"\s*:\s*"\Q$two_prefix\E"/
          && $sessions_out =~ /"expires_at"/,
        '(7) list-sessions carries the first 8 characters only, with the expiry' )
      or diag("output: $sessions_out");
    ok( index( $sessions_out, $one_id ) < 0 && index( $sessions_out, $two_id ) < 0
          && index( $sessions_out, substr( $one_id, 0, 16 ) ) < 0
          && index( $sessions_out, substr( $two_id, 0, 16 ) ) < 0,
        '(7) a whole session id, the bearer token itself, never appears' );
    ok( !$leaks->( $sessions_out, $one_record, $two_record ),
        '(7) guard: list-sessions carries no salt or hash' );

    my ( $revoke_out, $revoke_exit ) = $run_d2->( 'auth', 'revoke-sessions', 'cli_one' );
    ok( $revoke_exit == 0 && $revoke_out =~ /"revoked_sessions"\s*:\s*"cli_one"/,
        '(7) revoke-sessions <username> answers with the ruled JSON shape' )
      or diag("exit $revoke_exit, output: $revoke_out");
    is( ordinary( $rt, $one_cookie ), 401,
        '(7) the revoked session is refused, password unchanged' );
    is( ordinary( $rt, $two_cookie ), 200, '(7) the other user is untouched by the revoke' );
    my ( $relogin_code, $one_fresh, $one_fresh_id ) = login( $rt, 'cli_one', 'cli-one-pass-123' );
    ok( $relogin_code == 302 && ordinary( $rt, $one_fresh ) == 200,
        '(7) the revoked user keeps the account and logs in again' );

    my ( $ghost_out, $ghost_exit ) = $run_d2->( 'auth', 'revoke-sessions', 'ghost_user' );
    ok( $ghost_exit != 0 && $ghost_out =~ /ghost_user/,
        '(7) revoking an unknown user is an honest error naming the user, never silent success' )
      or diag("exit $ghost_exit, output: $ghost_out");

    my ( $all_out, $all_exit ) = $run_d2->( 'auth', 'revoke-sessions', '--all' );
    ok( $all_exit == 0 && $all_out =~ /"revoked_sessions"\s*:\s*"all"/,
        '(7) revoke-sessions --all answers with the ruled JSON shape' )
      or diag("exit $all_exit, output: $all_out");
    is( ordinary( $rt, $one_fresh ), 401, '(7) --all cuts the first user' );
    is( ordinary( $rt, $two_cookie ), 401, '(7) --all cuts everyone, the second user included' );
    my ( $after_all, $after_cookie ) = login( $rt, 'cli_two', 'cli-two-pass-123' );
    ok( $after_all == 302 && ordinary( $rt, $after_cookie ) == 200,
        '(7) a fresh login after --all works' );
    my $revoke_outputs = $revoke_out . $all_out . $ghost_out;
    ok( index( $revoke_outputs, $one_id ) < 0 && index( $revoke_outputs, $two_id ) < 0
          && index( $revoke_outputs, $one_fresh_id ) < 0
          && !$leaks->( $revoke_outputs, $one_record, $two_record ),
        '(7) guard: no revoke output carries a session id, a salt or a hash' );
}

# =====================================================================
# WebSocket: admission after rotation and removal, and the live
# connection dropped or stopped inside the stated bound. The
# non-loopback presentation is the session suites' own: connect
# through the machine's non-loopback interface so the peer is
# that address, and skip by name where none is reachable.
# =====================================================================

my $GATE_REFUSAL = 'Subscription refused: the helper login is required before this subscription is accepted';
my $WS_CELLS     = 13;

# payloads_of($identity, @frames)
# The text payloads carried for one identity, in order.
sub payloads_of {
    my ( $identity, @frames ) = @_;
    my @out;
    for my $frame (@frames) {
        my $env = eval { $JSON->decode($frame) };
        push @out, $env->{payload}
          if $env && ref $env eq 'HASH' && ( $env->{identity} // '' ) eq $identity
          && defined $env->{payload} && !ref $env->{payload};
    }
    return @out;
}

# read_frames($sock, $seconds, $stop)
# Reads text frames under a deadline. A close frame, or the
# socket ending well before the deadline, is a close; silence
# to the deadline is not. The optional stop code reference is
# asked after every frame and ends the read early when true.
# Output: list of ( array reference of frames, closed flag ).
sub read_frames {
    my ( $sock, $seconds, $stop ) = @_;
    my @frames;
    return ( \@frames, 1 ) if !$sock;
    my $deadline = Time::HiRes::time() + $seconds;
    while (1) {
        my $remain = $deadline - Time::HiRes::time();
        return ( \@frames, 0 ) if $remain <= 0;
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, $remain );
        if ( !defined $opcode ) {
            return ( \@frames, Time::HiRes::time() < $deadline - 0.2 ? 1 : 0 );
        }
        return ( \@frames, 1 ) if $opcode == 8;
        push @frames, $payload if $opcode == 1;
        return ( \@frames, 0 ) if $stop && $stop->( \@frames );
    }
}

# tick_numbers($identity, @frames)
# The tick numbers one lines subscription delivered.
sub tick_numbers {
    my ( $identity, @frames ) = @_;
    return map { /^tick (\d+)$/ ? $1 : () } payloads_of( $identity, @frames );
}

# The machine's reachable non-loopback interface address, or
# undef - the t/1077 probe, spawned so its timeout cannot hang
# this file, because some sandboxed networks hand out an
# address nothing can connect to.
sub lan_ip {
    my $s = IO::Socket::INET->new( PeerAddr => '192.0.2.1', PeerPort => 9, Proto => 'udp' );
    return undef if !$s;
    my $ip = $s->sockhost;
    return undef if !$ip || $ip eq '127.0.0.1' || $ip eq '0.0.0.0';
    my $listener = IO::Socket::INET->new(
        LocalAddr => '0.0.0.0', LocalPort => 0,
        Proto => 'tcp', Listen => 1, ReuseAddr => 1,
    );
    return undef if !$listener;
    my $port = $listener->sockport;
    require Developer::Dashboard::GoRoutine;
    my $probe = "use IO::Socket::INET (); my \$c = IO::Socket::INET->new( PeerAddr => '$ip', PeerPort => $port, Proto => 'tcp', Timeout => 3 ); exit( \$c ? 0 : 1 );";
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', $probe ], {} );
    my $deadline = time() + 8;
    my $exited;
    while ( time() < $deadline ) {
        if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) { $exited = 1; last }
        Time::HiRes::sleep(0.1);
    }
    if ( !$exited ) {
        Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
        close $listener;
        return undef;
    }
    my $status = Developer::Dashboard::GoRoutine::wait_process($pid);
    close $listener;
    return ( defined $status && $status == 0 ) ? $ip : undef;
}

{
    my $loaded = eval { require Developer::Dashboard::WebSocket; 1 };
    my $lan    = $loaded && $Config::Config{useithreads} ? lan_ip() : undef;

    SKIP: {
        skip 'this perl is built without interpreter threads', $WS_CELLS
          if !$Config::Config{useithreads} || !$loaded;
        skip 'no non-loopback interface address on this machine', $WS_CELLS if !$lan;

        my $home = Local::WebSocketProbe::make_home();
        $ENV{HOME} = $home;
        chdir $home or die "Unable to chdir to $home: $!";
        my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
        my $rt = build_runtime( $home, $paths, $config );

        # The fixture skill: lines ticks with numbers for minutes,
        # echo answers its stdin, in the session suites' shapes.
        {
            my $cli_dir = File::Spec->catdir( $paths->skill_root('wsfixture'), 'cli' );
            make_path($cli_dir);
            my $lines = File::Spec->catfile( $cli_dir, 'lines' );
            wfile( $lines,
                  "#!$^X\nuse strict; use warnings;\n\$| = 1;\n"
                . "print 'args: ', join( ' ', \@ARGV ), \"\\n\";\n"
                . "for my \$i ( 1 .. 900 ) { print \"tick \$i\\n\"; select( undef, undef, undef, 0.2 ); }\n" );
            chmod 0755, $lines;
            my $echo = File::Spec->catfile( $cli_dir, 'echo' );
            wfile( $echo,
                  "#!$^X\nuse strict; use warnings;\n\$| = 1;\n"
                . "while (my \$line = <STDIN>) { chomp \$line; print \"echo: \$line\\n\"; }\n" );
            chmod 0755, $echo;
        }

        my $port = Local::WebSocketProbe::free_port();
        # The wide bind an operator really runs: the address the
        # browser reaches is named in the web settings, because
        # the handshake refuses an untrusted Host before any
        # session question arises. Without this the presented
        # peer could never be admitted at all, valid session or
        # not, and the cells would skip on every machine.
        Local::WebSocketProbe::set_web_config( $config,
            { host => '0.0.0.0', websocket_port => $port, ssl_subject_alt_names => [$lan] } );
        my $server  = Developer::Dashboard::WebSocket->new( paths => $paths );
        my $started = eval { $server->start; 1 };
        ok( $started, 'wide bind: the WebSocket server starts' );

        # subscribe($identity, $cookie) - one presented connection.
        my $subscribe = sub {
            my ( $identity, $cookie ) = @_;
            my ($sock) = Local::WebSocketProbe::ws_handshake(
                $port, host => $lan, $cookie ? ( cookie => $cookie ) : () );
            return undef if !$sock;
            Local::WebSocketProbe::ws_send_text( $sock, $identity );
            return $sock;
        };

        # admission($identity, $cookie) - frames until the named
        # refusal or real ticks settle the question.
        my $admission = sub {
            my ( $identity, $cookie ) = @_;
            my $sock = $subscribe->( $identity, $cookie );
            return () if !$sock;
            my ($frames) = read_frames( $sock, 15, sub {
                my ($seen) = @_;
                my @payloads = payloads_of( $identity, @{$seen} );
                return 1 if grep { $_ eq $GATE_REFUSAL } @payloads;
                return tick_numbers( $identity, @{$seen} ) >= 3;
            } );
            close $sock;
            return @{$frames};
        };

        SKIP: {
            skip 'wide server did not start', $WS_CELLS - 1 if !$started;

            # Presentation premise: a non-loopback peer with no
            # session draws the named refusal. Where the exchange
            # itself cannot be carried, the set skips by name.
            my $probe_id = 'ws:cmd:probe573lines:wsfixture.lines?probe573';
            my $probe_sock = $subscribe->( $probe_id, undef );
            my ( $probe_frames, undef ) = $probe_sock
              ? read_frames( $probe_sock, 6, sub { 1 } )
              : ( [], 1 );
            close $probe_sock if $probe_sock;

            SKIP: {
                skip 'a non-loopback peer could not be presented in this environment', $WS_CELLS - 1
                  if !@{$probe_frames};

                ok( ( grep { $_ eq $GATE_REFUSAL } payloads_of( $probe_id, @{$probe_frames} ) ),
                    'premise: the presented non-loopback peer is gated - no session, the named refusal' );

                # Accounts and real logins bound to the presented peer.
                $rt->{auth}->add_user( username => 'ws_control', password => 'ws-control-123', role => 'helper' );
                my ( undef, $control_cookie ) = login( $rt, 'ws_control', 'ws-control-123', $lan );
                $rt->{auth}->add_user( username => 'ws_rotate', password => 'ws-rotate-old-123', role => 'helper' );
                my ( undef, $rotate_cookie ) = login( $rt, 'ws_rotate', 'ws-rotate-old-123', $lan );

                my $rot_before = 'ws:cmd:rotbefore573lines:wsfixture.lines?rotbefore573';
                my @frames = $admission->( $rot_before, $rotate_cookie );
                ok( tick_numbers( $rot_before, @frames ) >= 3,
                    'premise: the rotatee session is admitted and ticks before rotation' );
                is( ordinary( $rt, $control_cookie, $lan ), 200,
                    'premise: a second helper stands for the socket cells too' );
                $rt->{auth}->add_user( username => 'ws_rotate', password => 'ws-rotate-new-456', role => 'helper' );
                my $rot_after = 'ws:cmd:rotafter573lines:wsfixture.lines?rotafter573';
                @frames = $admission->( $rot_after, $rotate_cookie );
                ok( ( grep { $_ eq $GATE_REFUSAL } payloads_of( $rot_after, @frames ) )
                      && !tick_numbers( $rot_after, @frames ),
                    '(1) rotation cuts WebSocket admission - the named refusal, no output' );

                $rt->{auth}->add_user( username => 'ws_remove', password => 'ws-remove-123', role => 'helper' );
                my ( undef, $remove_cookie ) = login( $rt, 'ws_remove', 'ws-remove-123', $lan );
                my $rem_before = 'ws:cmd:rembefore573lines:wsfixture.lines?rembefore573';
                @frames = $admission->( $rem_before, $remove_cookie );
                ok( tick_numbers( $rem_before, @frames ) >= 3,
                    'premise: the removee session is admitted and ticks before removal' );
                $rt->{auth}->remove_user('ws_remove');
                my $rem_after = 'ws:cmd:remafter573lines:wsfixture.lines?remafter573';
                @frames = $admission->( $rem_after, $remove_cookie );
                ok( ( grep { $_ eq $GATE_REFUSAL } payloads_of( $rem_after, @frames ) )
                      && !tick_numbers( $rem_after, @frames ),
                    '(2) removal cuts WebSocket admission - the named refusal, no output' );

                # --- 4. The live connection -------------------------
                $rt->{auth}->add_user( username => 'ws_live', password => 'ws-live-old-123', role => 'helper' );
                my ( undef, $live_cookie ) = login( $rt, 'ws_live', 'ws-live-old-123', $lan );
                my $live_id    = 'ws:cmd:live573lines:wsfixture.lines?live573';
                my $echo_id    = 'ws:cmd:live573echo:wsfixture.echo?live573';
                my $control_id = 'ws:cmd:control573lines:wsfixture.lines?control573';

                # Staged in order, each premise waited for before
                # the next subscription joins: ticks flowing, then
                # the echo held on the same connection, then the
                # control beside it. Producer spawns on a loaded
                # leg are slow, so the premise waits are wide; the
                # bound after the event is the only tight clock.
                my $live = $subscribe->( $live_id, $live_cookie );
                my ($live_frames) = read_frames( $live, 20, sub {
                    tick_numbers( $live_id, @{ $_[0] } ) >= 3;
                } );
                ok( tick_numbers( $live_id, @{$live_frames} ) >= 3,
                    'premise: ticking command output is really flowing on the live connection' );

                Local::WebSocketProbe::ws_send_text( $live, $echo_id ) if $live;
                Time::HiRes::sleep(0.6);
                Local::WebSocketProbe::ws_send_text( $live, "send $echo_id before-573" ) if $live;
                my ($echo_frames) = read_frames( $live, 12, sub {
                    grep { $_ eq 'echo: before-573' } payloads_of( $echo_id, @{ $_[0] } );
                } );
                ok( ( grep { $_ eq 'echo: before-573' } payloads_of( $echo_id, @{$echo_frames} ) ),
                    'premise: send reaches the held command before the event' );

                my $control = $subscribe->( $control_id, $control_cookie );
                my ($control_frames) = read_frames( $control, 20, sub {
                    tick_numbers( $control_id, @{ $_[0] } ) >= 3;
                } );
                ok( tick_numbers( $control_id, @{$control_frames} ) >= 3,
                    'premise: the control connection is streaming beside it' );

                # The event: the compromised password is rotated.
                # The bound runs from the operation returning.
                $rt->{auth}->add_user( username => 'ws_live', password => 'ws-live-new-456', role => 'helper' );
                my ( undef, $closed ) = read_frames( $live, $WS_BOUND );
                my @late_ticks;
                if ( !$closed ) {
                    my ($quiet) = read_frames( $live, 2.5 );
                    @late_ticks = tick_numbers( $live_id, @{$quiet} );
                }
                ok( $closed || !@late_ticks,
                    "(4) the live connection is dropped, or its output stopped, within $WS_BOUND seconds of rotation" )
                  or diag( 'ticks still arriving after the bound: ' . join( ',', @late_ticks ) );

                my @echoed_after;
                if ( !$closed && $live ) {
                    Local::WebSocketProbe::ws_send_text( $live, "send $echo_id after-573" );
                    my ($after) = read_frames( $live, 2 );
                    @echoed_after = grep { $_ eq 'echo: after-573' } payloads_of( $echo_id, @{$after} );
                }
                ok( !@echoed_after,
                    '(4) a send after the bound never reaches the command' );
                close $live if $live;

                my ($drained) = read_frames( $control, 1.5 );
                my @seen = tick_numbers( $control_id, @{$drained} );
                my $high = @seen ? $seen[-1] : 0;
                my ($more) = read_frames( $control, 2.5, sub {
                    my @ticks = tick_numbers( $control_id, @{ $_[0] } );
                    return @ticks && $ticks[-1] > $high;
                } );
                my @more_ticks = tick_numbers( $control_id, @{$more} );
                ok( @more_ticks && $more_ticks[-1] > $high,
                    '(4) the control user keeps streaming through the revocation' )
                  or diag("control high tick $high, then: @more_ticks");
                close $control if $control;
            }
        }
        eval { $server->stop } if $server;
    }
}

done_testing();

__END__

=head1 NAME

t/1180-issue573-session-revocation.t - helper session revocation on rotation, removal, reuse, logout, the explicit revoke command, and the live WebSocket

=head1 PURPOSE

This test pins what cuts a helper session, and what must never cut or
resurrect one. Password rotation and account removal each cut every
issued session of that user at once, on the ordinary helper route, on
a registered Ajax route, and at WebSocket admission, with a second
helper standing throughout so the any-helper-exists check cannot mask
the cut, and with the other user untouched. Re-adding a helper never
resurrects a cut session, the last-helper case included. The
registered Ajax handler is asserted on its side effect, a marker file
it appends to on every invocation, so a gone account is proven never
to invoke it rather than merely to be answered with a refusal, while
the API key path and a valid session keep working. A live WebSocket
connection whose ticking output and echo send are first proven flowing
is dropped, or stopped, within 10 seconds of rotation, a send after
that bound never reaches the command, and a control connection for
another user keeps streaming. Username reuse leaves the old session
dead and unable to delete the replacement account by logging out.
Logout ends the presented session only, keeps the account, and leaves
a second session standing. The real d2 auth commands print no salt or
password hash in any output, list-sessions carries the first 8
characters of a session id and never the whole bearer token, and
revoke-sessions cuts one user or, with --all, everyone, with an honest
error for an unknown user. A legacy session record without the epoch
fails closed on both routes. Every valid session is minted by a real
login, so the file pins behaviour and names no mechanism the fix might
choose.

=head1 WHY IT EXISTS

A helper session was a twelve-hour bearer record checked only for
existence, expiry and remote address; the account was never read.
Rotating a compromised password therefore left the attacker's session
with full dashboard access, command execution included, and removing
the account did the same while any other helper stood. A registered
Ajax route accepted a removed user's session with zero helper accounts
and no API key, re-adding a helper resurrected sessions the last
removal appeared to close, a live WebSocket kept output and send past
rotation, removal and expiry, an old session's logout deleted the
replacement account that reused its username, logout deleted the
account instead of the one session, no command could list or revoke a
session, and the auth commands printed the stored salt and PBKDF2 hash
whole into terminal scrollback. Each of those seats was unpinned, which
is how they all stood at once.

=head1 WHEN TO USE

Use this file when changing the session check, the account record, the
login or logout routes, the registered Ajax gate, the WebSocket
subscription gate or its sweep, or any d2 auth command. Extend it
first, failing, whenever a new way to hold or cut a session joins the
product. The logout cells reverse the old throwaway-account behaviour,
so the older suites that assert logout removes the account need their
ruled amendment in the same pass as the fix.

=head1 HOW TO USE

Run C<prove -b t/1180-issue573-session-revocation.t> while iterating,
and keep it green under the full suite. It is hermetic: each half runs
in a throwaway home, the commands are the real bin/d2 against that
home, and the socket cells present a non-loopback peer through the
machine's own non-loopback interface, skipping by name with an exact
count where a machine has none. The live-connection bound is 10
seconds from the revoking operation returning; the sweep cadence is
the implementation's choice inside that bound.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. Developers
changing the web auth boundary, the session store, the WebSocket gate
or the auth commands, and the full test suite, rely on it to keep
revocation real on every seat. It uses Local::WebSocketProbe for the
socket client and the hermetic web app shape the tier routing suite
uses.

=head1 EXAMPLES

Example 1:

  prove -b t/1180-issue573-session-revocation.t

Run the revocation pins standalone while changing the session check.

Example 2:

  prove -b t/1180-issue573-session-revocation.t t/125-logout-login-tier-routing.t

Run them together to confirm the logout contract and the tier
destinations agree after the throwaway-account amendment.

Example 3:

  prove -b t/1180-issue573-session-revocation.t t/1077-websocket-loopback-command-session.t

Run the socket cells beside the standing session gate pins when
changing the WebSocket sweep.

=cut
