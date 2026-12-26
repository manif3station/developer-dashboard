#!/usr/bin/env perl

use strict;
use warnings;
use utf8;

# `use lib` must come before the first Developer::Dashboard use: PerlEnv
# loads Platform, and PathRegistry (loaded below) imports the new ACL
# exports from it. With the prove -I blib ahead of lib, a Dashboard module
# loaded first pins the stale blib Platform and the import dies.
use lib 'lib';
use lib 't/lib';

use Cwd qw(getcwd);
use Developer::Dashboard::PerlEnv;
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use HTTP::Request::Common qw(GET POST);
use URI::Escape qw(uri_escape);
use Test::More;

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

# The saved-Ajax worker is launched as a fresh child perl that loads
# Developer::Dashboard::PageRuntime by module name, so the checkout lib has to
# reach the child through PERL5LIB. Capture it before the hermetic chdir.
my $repo_lib = File::Spec->catdir( getcwd(), 'lib' );

# Hermetic runtime: the layer stack and Config discovery both resolve from the
# process HOME and from the deepest .developer-dashboard layer beneath the
# current working directory, so anchor HOME and the CWD in one temp dir.
my $home = tempdir( 'dd630-port-alias-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{PERL5LIB} = join Developer::Dashboard::PerlEnv::path_separator(), grep { defined && $_ ne '' } $repo_lib, $ENV{PERL5LIB};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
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

my $ADMIN_HOST = '127.0.0.1:7890';
my $AJAX_FILE  = 'dd630-marker.pl';
my $marker     = File::Spec->catfile( $home, "dd630-executed-$$.txt" );

# The saved handler writes a marker file, so the assertions can tell an
# executed handler from a merely non-404 response. The marker path arrives as a
# request parameter, which is also how an attacker would steer the handler.
my $ajax_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', $AJAX_FILE );
make_path( dirname($ajax_path) );
open my $ajax_fh, '>', $ajax_path or die "Unable to write $ajax_path: $!";
print {$ajax_fh} <<'SAVED_AJAX';
my $marker = params()->{marker} || die "missing marker\n";
open my $fh, '>', $marker or die "Unable to write $marker: $!\n";
print {$fh} "executed\n";
close $fh or die "Unable to close $marker: $!\n";
print "handler-ran\n";
SAVED_AJAX
close $ajax_fh or die "Unable to close $ajax_path: $!";
chmod 0700, $ajax_path or die "Unable to chmod $ajax_path: $!";

END { unlink $marker if defined $marker && -e $marker }

# request(%args)
# Issues one normalized request against the web app under test.
# Input: path plus optional method, query, body, remote_addr, host, origin,
# referer, and fetch_site values.
# Output: list of ( status, body, headers hash reference ).
sub request {
    my (%args) = @_;
    my %headers;
    $headers{host}             = $args{host}       if exists $args{host};
    $headers{origin}           = $args{origin}     if exists $args{origin};
    $headers{referer}          = $args{referer}    if exists $args{referer};
    $headers{'sec-fetch-site'} = $args{fetch_site} if exists $args{fetch_site};
    my $result = $app->handle(
        path        => $args{path},
        method      => $args{method} || 'GET',
        query       => defined $args{query} ? $args{query} : '',
        body        => defined $args{body} ? $args{body} : '',
        remote_addr => defined $args{remote_addr} ? $args{remote_addr} : '127.0.0.1',
        headers     => \%headers,
    );
    return ( $result->[0], $result->[2], $result->[3] || {} );
}

# run_ajax(%args)
# Issues one request at the saved-Ajax route, drains any streamed body so the
# worker really runs, and reports whether the handler executed.
# Input: same arguments as request().
# Output: list of ( status, drained body text, executed boolean ).
sub run_ajax {
    my (%args) = @_;
    unlink $marker if -e $marker;
    my ( $code, $body ) = request(
        path  => "/ajax/$AJAX_FILE",
        query => 'marker=' . $marker,
        host  => $ADMIN_HOST,
        %args,
    );
    my $output = '';
    if ( ref($body) eq 'HASH' && ref( $body->{stream} ) eq 'CODE' ) {
        local $SIG{ALRM} = sub { die "630 saved-Ajax stream timed out\n" };
        alarm 20;
        $body->{stream}->(
            sub {
                my ($chunk) = @_;
                $output .= defined $chunk ? $chunk : '';
                return 1;
            }
        );
        alarm 0;
    }
    elsif ( !ref($body) ) {
        $output = defined $body ? $body : '';
    }
    return ( $code, $output, ( -f $marker ? 1 : 0 ) );
}


# Issue 630, Hugo's ruling relayed by Ryan 19 Dec 2026: the local
# alias stops being port-blind in the web layer, and the autosave
# acknowledgement content type is checked (that half lives in
# t/1191, beside the harness that drives the real editor script).
# The other three residuals are accepted risks, written down in
# the POD below, not silently left.
#
# The contract pinned here, in one paragraph. A browser source
# (Origin, or Referer when Origin is absent) names this dashboard
# when its authority is the request Host whole, exactly as today,
# or when its host is a trusted local alias AND its effective port
# is the request Host's effective port. An absent source port is
# the source scheme's default (http 80, https 443); an absent Host
# port is that same default, because a browser omits a port only
# when it is the default for the scheme it used. No Host at all
# keeps today's alias answer: a browser request always carries
# Host, and a client that can omit Host can omit Origin too, which
# is the accepted headerless shape, not this hole. Scheme is not
# judged past its default port, so the SSL front-proxy shape
# (https page, same port in Host) stands.

my $sep = ':' . ( '-' x 80 ) . ':';

# autosave($id, $marker, %args)
# Posts one real autosave carrier for a saved page and reports the
# status and whether the marker reached disk.
# Input: page id, marker text, request() arguments.
# Output: list of ( status, stored boolean, body ).
sub autosave {
    my ( $id, $marker, %args ) = @_;
    my $instruction = "TITLE: Pin630\n$sep\nBOOKMARK: $id\n$sep\nHTML: <p>$marker</p>\n";
    my ( $code, $body ) = request(
        path   => '/',
        method => 'POST',
        host   => $ADMIN_HOST,
        body   => 'mode=edit&dd_autosave=1&instruction=' . uri_escape($instruction),
        %args,
    );
    my $stored = 0;
    my $root = $paths->dashboards_root;
    if ( opendir my $dh, $root ) {
        for my $entry ( readdir $dh ) {
            my $path = File::Spec->catfile( $root, $entry );
            next if !-f $path;
            open my $fh, '<', $path or next;
            my $content = do { local $/; <$fh> };
            close $fh;
            $stored = 1 if defined $content && index( $content, $marker ) >= 0;
        }
        closedir $dh;
    }
    return ( $code, $stored, ref($body) ? '' : ( $body // '' ) );
}

# ---------------------------------------------------------------------------
# 1. Controls: the dashboard's own shapes keep working. The
#    localhost/127.0.0.1 pair on the serving port is one dashboard
#    to the trust model, however the browser labels it.
# ---------------------------------------------------------------------------
{
    my ( $code, $stored ) = autosave( 'pin630same', 'same-port-630', origin => 'http://localhost:7890' );
    is( $code, 200, 'control: a same-port localhost alias autosave is answered' );
    is( $stored, 1, 'control: the same-port alias autosave reached disk' );

    my ( $ajax_code, undef, $executed ) = run_ajax(
        fetch_site => 'cross-site', origin => 'http://localhost:7890' );
    is( $ajax_code, 200, 'control: a cross-site label from the same-port alias is served' );
    is( $executed, 1, 'control: the same-port alias still executes the handler' );

    my ($headerless) = request( path => '/', method => 'POST', host => $ADMIN_HOST );
    isnt( $headerless, 403, 'control: a headerless machine POST is unaffected' );
}

# ---------------------------------------------------------------------------
# 2. The defect. A hostile service on another localhost port is a
#    different origin that happens to share a trusted name. It must
#    neither autosave a page nor execute a saved handler, on any
#    alias spelling, either header, or any state-changing method.
# ---------------------------------------------------------------------------
{
    my ( $code, $stored, $body ) = autosave( 'pin630evil', 'hostile-port-630', origin => 'http://localhost:9999' );
    is( $code, 403, 'an autosave from another localhost port is refused' );
    is( $body, '', 'that refusal body is empty' );
    is( $stored, 0, 'nothing the hostile port posted reached disk' );

    ( $code, $stored ) = autosave( 'pin630evil2', 'hostile-referer-630',
        referer => 'http://127.0.0.1:9999/trap.html' );
    is( $code, 403, 'an autosave identified only by another-port Referer is refused' );
    is( $stored, 0, 'the Referer-only hostile autosave stored nothing' );

    for my $case (
        [ 'cross-site', 'http://localhost:9999',      'another localhost port' ],
        [ 'same-site',  'http://localhost:9999',      'another localhost port, same-site label' ],
        [ 'cross-site', 'http://127.0.0.1:9999',      'another loopback-literal port' ],
        [ 'cross-site', 'http://127.0.0.2:9999',      'another port on the wider 127/8' ],
        [ 'cross-site', 'http://[::1]:9999',          'another IPv6 loopback port' ],
        [ 'cross-site', 'http://localhost',           'the http default port against a 7890 Host' ],
        [ 'cross-site', 'https://localhost',          'the https default port against a 7890 Host' ],
        [ 'cross-site', 'http://localhost.localdomain:9999', 'another port on localhost.localdomain' ],
        [ 'cross-site', 'http://localhost6:9999',     'another port on localhost6' ],
        [ 'cross-site', 'http://localhost6.localdomain6:9999', 'another port on localhost6.localdomain6' ],
        )
    {
        my ( $site, $origin, $label ) = @$case;
        my ( $ajax_code, $output, $executed ) = run_ajax( fetch_site => $site, origin => $origin );
        is( $ajax_code, 403, "a $site GET from $label is refused" );
        is( $executed, 0, "the GET from $label did not execute the handler" );
    }

    for my $method (qw(POST PUT DELETE PATCH)) {
        my ($method_code) = request(
            path => '/app/anything', method => $method, host => $ADMIN_HOST,
            origin => 'http://localhost:9999' );
        is( $method_code, 403, "another-port $method is refused like POST" );
    }

    my ($login_code) = request(
        path => '/login', method => 'POST', host => $ADMIN_HOST,
        origin => 'http://localhost:9999', body => 'username=x&password=y' );
    is( $login_code, 403, 'another-port POST /login is refused before tier dispatch' );
}

# ---------------------------------------------------------------------------
# 3. The effective-port table, judged at the one classifier both
#    halves of the choke point share. Every row is a browser shape:
#    ports a browser serializes, defaults it omits, the SSL proxy.
# ---------------------------------------------------------------------------
{
    $config->save_global_web_settings( ssl_subject_alt_names => ['mybox.local'] );
    my $alias_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $alias_app    = Developer::Dashboard::Web::App->new(
        actions => $actions, auth => $auth, config => $alias_config,
        pages => $store, prompt => $prompt, runtime => $runtime, sessions => $sessions,
    );

    my @rows = (
        # [ source, host, same-site?, label ]
        [ 'http://localhost:7890',  '127.0.0.1:7890', 1, 'alias, same port' ],
        [ 'http://localhost:9999',  '127.0.0.1:7890', 0, 'alias, another port' ],
        [ 'http://localhost',       '127.0.0.1:7890', 0, 'alias, absent port is 80, not any port' ],
        [ 'https://localhost',      '127.0.0.1:7890', 0, 'alias, absent https port is 443' ],
        [ 'https://localhost:7890', '127.0.0.1:7890', 1, 'https page on the serving port, the SSL proxy shape' ],
        [ 'http://127.0.0.1',       'localhost',      1, 'both ports absent over http' ],
        [ 'http://127.0.0.1:80',    'localhost',      1, 'explicit 80 against an absent Host port' ],
        [ 'http://127.0.0.1:7890',  'localhost',      0, 'a named port against a default-port Host' ],
        [ 'https://127.0.0.1',      'localhost',      1, 'both ports absent over https' ],
        [ 'https://127.0.0.1:443',  'localhost',      1, 'explicit 443 against an absent Host port' ],
        [ 'https://127.0.0.1:80',   'localhost',      0, 'https on 80 is not the https default' ],
        [ 'http://localhost:7890',  '[::1]:7890',     1, 'alias against a bracketed IPv6 Host, same port' ],
        [ 'http://localhost:9999',  '[::1]:7890',     0, 'alias against a bracketed IPv6 Host, another port' ],
        [ 'http://[::1]:7890',      '127.0.0.1:7890', 1, 'IPv6 alias, same port' ],
        [ 'http://mybox.local:7890','127.0.0.1:7890', 1, 'configured SAN alias, same port' ],
        [ 'http://mybox.local:9999','127.0.0.1:7890', 0, 'configured SAN alias, another port' ],
        [ 'http://mybox.local',     '127.0.0.1:7890', 0, 'configured SAN alias, default port' ],
        [ 'http://external.example:7890', 'external.example:7890', 1, 'the exact authority whole, local or not' ],
        [ 'http://external.example:9999', 'external.example:7890', 0, 'a foreign name on another port stays foreign' ],
        [ 'http://localhost:7890/app/x', '127.0.0.1:7890', 1, 'a Referer URL reduces to its authority and port' ],
        [ 'http://localhost:9999/app/x', '127.0.0.1:7890', 0, 'a Referer from another port is foreign' ],
        [ 'http://localhost:7890x', '127.0.0.1:7890', 0, 'a malformed port spelling is no alias' ],
        [ 'http://evil.example:7890', '127.0.0.1:7890', 0, 'the serving port alone trusts nobody' ],
        # The whole trusted name family Auth accepts, not only
        # localhost: each name same port, another port, default.
        [ 'http://localhost.localdomain:7890', '127.0.0.1:7890', 1, 'localhost.localdomain, same port' ],
        [ 'http://localhost.localdomain:9999', '127.0.0.1:7890', 0, 'localhost.localdomain, another port' ],
        [ 'http://localhost.localdomain',      '127.0.0.1:7890', 0, 'localhost.localdomain, absent port is 80' ],
        [ 'http://localhost6:7890',            '127.0.0.1:7890', 1, 'localhost6, same port' ],
        [ 'http://localhost6:9999',            '127.0.0.1:7890', 0, 'localhost6, another port' ],
        [ 'http://localhost6',                 '127.0.0.1:7890', 0, 'localhost6, absent port is 80' ],
        [ 'http://localhost6.localdomain6:7890', '127.0.0.1:7890', 1, 'localhost6.localdomain6, same port' ],
        [ 'http://localhost6.localdomain6:9999', '127.0.0.1:7890', 0, 'localhost6.localdomain6, another port' ],
        [ 'http://localhost6.localdomain6',      '127.0.0.1:7890', 0, 'localhost6.localdomain6, absent port is 80' ],
        [ 'http://LOCALHOST6.LOCALDOMAIN6:9999', '127.0.0.1:7890', 0, 'the family in another case, another port' ],
    );
    for my $row (@rows) {
        my ( $source, $host, $want, $label ) = @$row;
        is(
            $alias_app->_request_source_is_same_site( source => $source, headers => { host => $host } ) ? 1 : 0,
            $want, "port table: $label" );
    }

    ok(
        $alias_app->_request_source_is_same_site( source => 'http://localhost:9999', headers => {} ),
        'no Host at all keeps the alias answer: a browser always sends Host, and headerless is the accepted shape'
    );
}

# ---------------------------------------------------------------------------
# 4. The Dancer layer carries the same refusal, Origin forwarded
#    whole with its port.
# ---------------------------------------------------------------------------
{
    my $psgi_app = Developer::Dashboard::Web::DancerApp->build_psgi_app( app => $app );
    Local::PSGITest::test_psgi $psgi_app, sub {
        my ($cb) = @_;
        my $hostile = $cb->(
            POST 'http://127.0.0.1:7890/',
            Origin => 'http://localhost:9999', Content => [ x => 1 ] );
        is( $hostile->code, 403, 'Dancer layer refuses another localhost port' );
        is( $hostile->content, '', 'Dancer-layer another-port refusal body is empty' );
        my $own = $cb->(
            POST 'http://127.0.0.1:7890/',
            Origin => 'http://localhost:7890', Content => [ x => 1 ] );
        isnt( $own->code, 403, 'Dancer layer serves the same-port alias' );
    };
}

# ---------------------------------------------------------------------------
# 5. A CODE page render, the read that executes. Another port must
#    not run it by GET either; the same-port alias still does.
# ---------------------------------------------------------------------------
{
    my $code_marker = File::Spec->catfile( $home, "dd630-code-$$.txt" );
    ( my $quoted = $code_marker ) =~ s/([\\'])/\\$1/g;
    my $code = "open my \$f, '>', '$quoted'; print \$f qq(ran\\n); close \$f;";
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: C630\n$sep\nBOOKMARK: code630\n$sep\nCODE0: $code\n$sep\nHTML: <p>c</p>\n" ) );

    my ($own) = request( path => '/app/code630', host => $ADMIN_HOST,
        fetch_site => 'cross-site', origin => 'http://localhost:7890' );
    is( $own, 200, 'control: a same-port alias GET renders the CODE page' );
    is( -f $code_marker ? 1 : 0, 1, 'control: that render executed the CODE' );

    unlink $code_marker;
    my ( $hostile, $body ) = request( path => '/app/code630', host => $ADMIN_HOST,
        fetch_site => 'cross-site', origin => 'http://localhost:9999' );
    is( $hostile, 403, 'another localhost port GET of a CODE page is refused' );
    is( ref($body) ? 'ref' : ( $body // '' ), '', 'that CODE refusal body is empty' );
    is( -f $code_marker ? 1 : 0, 0, 'the CODE never executed for another port' );
}

done_testing();

__END__

=pod

=encoding UTF-8

=head1 NAME

t/1214-issue630-port-aware-alias.t - another localhost port is a foreign origin

=head1 PURPOSE

Issue 630, on Hugo's ruling relayed by Ryan on 19 Dec 2026. The web
layer's local alias was port-blind, and t/130 pinned that as
intended: a page or service on any other localhost port was a
permitted alias, so a local service gone hostile could autosave
CODE and execute saved handlers, CSRF check and all. A browser
source now names this dashboard only when its authority is the
request Host whole, or its host is a trusted local alias on the
Host's effective port. Absent ports are the scheme defaults a
browser omits, never any port. The acknowledgement content-type
half of the same ruling is pinned in t/1191, beside the harness
that drives the real editor script.

=head1 ACCEPTED RISKS, WRITTEN DOWN

The other three t/1191 security residuals are accepted by the same
ruling, with their boundaries, so nobody reopens them by accident
or mistakes silence for a fix.

=over 4

=item Headerless GET render

A GET with no Sec-Fetch-Site runs CODE tokenless at loopback. That
is the machine-client shape - curl, the registered API consumers,
a browser too old for fetch metadata - and a scriptable browser
cannot suppress the header, so the browser attack is already
refused in t/140. A non-browser local process could always read
the dashboards directory itself; a token here would guard against
the operator's own tools. Accepted.

=item Helper as full CODE editor

A helper session edits and renders CODE with no read-only role.
Helpers are accounts the operator creates for people trusted with
the dashboard; the global no_editor mode is issue 546's scope and
session revocation is issue 573's, and a role split deconflicted
against neither would be a third overlapping model. Accepted
until those land and a role design is ruled on its own.

=item Expired closing beacon

A closing beacon into an expired session is a silent loss. The
page is gone, so nobody can be told at the moment it happens; the
blur alert is the warning a close-only edit gets while the page
stands, and queueing a CODE draft in browser storage for a later
visit is a data-at-rest decision nobody has ruled. Accepted, with
573 owning what expiry and revocation mean.

=back

Issue 729's separate WebSocket handshake pins judge a trusted Origin or Referer alias on
the actual public serving web port, including the SSL front-proxy
port; a Host-equality shortcut is not a pass. An explicit Host
port must name the bound WebSocket listener, while an absent or
empty Host skips only that Host check and the browser source is
still judged. Duplicate Host, Origin and Referer headers are
refused so a later trusted value cannot hide an earlier hostile
one. Those rules live in the handshake state and are proved on
the real RuntimeManager port road by t/1262. Issue 728 remains
separate. This file closes the autosave and handler surface the
ticket reproduced.

=head1 WHY IT EXISTS

612 put an autosave carrier on an old trust model, and its pin
attack named the model items rather than smuggling reds in. 630
is that ticket: a hostile localhost service on another port could
autosave CODE and render it because the alias check stripped the
port before comparing names.

=head1 WHEN TO USE

When changing the cross-site choke point, the alias semantics in
Auth, the SSL front-proxy, or any route that executes code.

=head1 HOW TO USE

    prove -lv t/1214-issue630-port-aware-alias.t

=head1 WHAT USES IT

The issue 630 branch proof, beside t/130, t/140 and t/1191.

=head1 EXAMPLES

Origin http://localhost:9999 against Host 127.0.0.1:7890 is an
empty 403 and nothing reaches disk; http://localhost:7890 saves.

=cut
