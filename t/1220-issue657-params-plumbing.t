# Issue 657 pins: CODE params() on every face, one strip list.
#
# Trace on master 28d7d91a. The saved and provider render is
# _legacy_app_response in Web/App.pm: _page_with_runtime_state
# merges the request into the template state whole, then
# prepare_page is called with runtime_context params => {}, so
# CODE is blind to GET, POST body and internal-bookmark params
# while the template echo beside it is correct. Skill
# (SkillDispatcher _skill_page_response), root transient
# instruction and token and the editor Play POST all pass the
# merged query and body whole; prepare_page in PageRuntime.pm
# deletes only the dd_ editor markers (dd_render, dd_play,
# dd_autosave, dd_autosave_token, dd_ack_nonces, and since
# 627 dd_ordering), so token,
# atoken, mode and the whole instruction stand in params().
# _legacy_ajax_response bypasses prepare_page altogether: the
# streamed token code (stream_code_block) and the saved and
# skill Ajax children (stream_saved_ajax_file) receive the
# request hash untouched, autosave token included, and the
# saved child also carries it in its QUERY_STRING and
# DEVELOPER_DASHBOARD_AJAX_PARAMS environment.
#
# Ryan ruling on the ticket: params() is not raw - one shared
# strip list on every face. The list pinned here is token,
# atoken, mode, instruction and the six dd_ editor markers
# above, the only transient markers the code names (Codec.pm
# _editor_marker_query, PageRuntime prepare_page; census
# re-run whole against a4b83a5a, 20 Dec 2026: dd_ordering,
# the 627 autosave-ordering carrier, is the one marker 627
# added, and no other dd_* or editor marker stands in lib/
# request handling - file/type/page/singleton are the routing
# keys named unpinned in the POD, id is ruled below).
# dd_ordering in a POST body steers the save it rides on
# (_editor_ordering reads body params alone), so non-ordering
# faces carry it in query or in an Ajax/external body that
# saves nothing, and the ordering-steered Play face is pinned
# with a valid carrier and its 409 refusals beside it, never
# a malformed value blind. Template
# state is judged unchanged beside every render, and the
# semicolon marker cells of t/1191 are re-judged through
# params() itself.
#
# Established parser behaviour, pinned as unchanged, not
# invented: _parse_query is flat and last-wins within one
# string, a bare flag and an empty pair both stand as the
# empty string, and every merge in App.pm and SkillDispatcher
# puts the POST body over the query. An internal bookmark
# merges bookmark, then incoming, then body.
#
# CODE dumps params() as codepoints in plain ASCII, keys and
# values alike. Non-ASCII CODE capture is issue 626, not this
# ticket: a Chinese value printed raw could mangle for 626's
# reason and hide 657's, while its codepoints cannot.
#
# Not pinned, named for a ruling in the POD at the end: the id
# key, Ajax routing keys, action params, nav fragment params,
# and edit/source GET (issue 658 makes those inert).

use strict;
use warnings;

use Config ();
use Encode qw(decode);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;
use URI::Escape qw(uri_escape uri_escape_utf8);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Codec ();
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
# The saved Ajax child is a real process and finds the runtime
# the way a child does, through PERL5LIB, never this process's
# @INC alone.
local $ENV{PERL5LIB} = join $Config::Config{path_sep},
  grep { defined && length } "$Bin/../lib", "$Bin/../blib/lib",
  "$Bin/../blib/arch", $ENV{PERL5LIB};
chdir $home or die "Unable to chdir to $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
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

my $sep  = ':' . ( '-' x 80 ) . ':';
my $zh   = "\x{4e2d}\x{6587}";
my $cafe = "caf\x{e9}";

# The one dump every CODE block and Ajax handler runs: params()
# whole, keys and values as dot-joined codepoints, the markers
# built by concatenation so the page source a render may carry
# can never be mistaken for the dump itself.
my $dump_code =
  q~my $c657 = sub { join '.', map { sprintf '%X', ord } split //, $_[0] }; ~
  . q~my $p657 = params(); ~
  . q~print 'P' . '657[' . join( '|', map { $c657->($_) . ':' . $c657->( defined $p657->{$_} ? $p657->{$_} : '' ) } sort keys %$p657 ) . ']EN' . 'D657';~;

my $instruction_for = sub {
    my ($id) = @_;
    return "TITLE: T657\n$sep\n"
      . ( defined $id ? "BOOKMARK: $id\n$sep\n" : '' )
      . "STASH: alpha => 'one657'\n$sep\n"
      . "CODE0: $dump_code\n$sep\n"
      . "HTML: <p>page657-mk</p><p>T657=[% extra %]/[% alpha %]=TEND657</p>\n";
};

my $request = sub {
    my (%args) = @_;
    my $which = delete $args{app} || $app;
    my $response = eval {
        my $r = $which->handle(
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1' },
            %args,
        );
        my $body = $r->[2];
        if ( ref($body) eq 'HASH' && ref( $body->{stream} ) eq 'CODE' ) {
            my $out = '';
            $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
            $body = $out;
        }
        $body = '' if !defined $body;
        if ( !utf8::is_utf8($body) ) {
            my $text = eval { decode( 'UTF-8', $body ) };
            $body = $text if defined $text;
        }
        [ $r->[0], $body, $r->[3] || {} ];
    };
    return ( $response, $@ );
};

my $dumped = sub {
    my ($body) = @_;
    return undef if !defined $body;
    my ($inside) = $body =~ /P657\[(.*?)\]END657/s;
    return undef if !defined $inside;
    my %params;
    for my $pair ( grep { length } split /\|/, $inside ) {
        my ( $key, $value ) = split /:/, $pair, 2;
        my $text = sub {
            my ($points) = @_;
            return '' if !defined $points || $points eq '';
            return join '', map { chr hex } split /\./, $points;
        };
        $params{ $text->($key) } = $text->($value);
    }
    return \%params;
};

my $seen = sub {
    my ($params) = @_;
    return 'no dump' if !$params;
    my $plain = sub {
        my ($text) = @_;
        $text = substr( $text, 0, 40 ) . '...' if length($text) > 40;
        $text =~ s/([^\x20-\x7e])/sprintf '\\x{%X}', ord $1/ge;
        return $text;
    };
    return '{' . join( ', ',
        map { $plain->($_) . '=' . $plain->( $params->{$_} ) }
          sort keys %$params ) . '}';
};

# The hash as one ASCII codepoint string, the dump's own shape,
# so a Chinese verdict never reaches the TAP handle wide.
my $canonical = sub {
    my ($params) = @_;
    return 'no dump' if !$params;
    my $points = sub { join '.', map { sprintf '%X', ord } split //, $_[0] };
    return join '|',
      map { $points->($_) . ':' . $points->( $params->{$_} ) }
      sort keys %$params;
};

# One render, judged in two cells: the premise first (the page
# stands, CODE ran, the template state beside it exact), so a
# params verdict can never pass on an empty or broken page,
# then params() exact - the whole hash, nothing missing,
# nothing beside it.
my $check_render = sub {
    my ( $label, $response, $error, $template, $expected ) = @_;
    my $body   = $response ? $response->[1] : '';
    my $params = $dumped->($body);
    ok( $response && $response->[0] == 200
          && defined $params
          && index( $body, 'page657-mk' ) >= 0
          && ( !defined $template || index( $body, $template ) >= 0 )
          && index( $body, 'class="runtime-error"' ) < 0,
        "657 premise: $label answers 200, CODE runs and dumps params(), and the template state stands exact beside it" )
      or diag $response
      ? "answered $response->[0]; dump " . $seen->($params)
      . '; template ' . ( $body =~ /(T657=.*?TEND657)/s ? $1 : 'none' )
      : "died: $error";
    is( $canonical->($params), $canonical->($expected),
        "657 params: $label - params() is the ordinary request exact, no token, mode, instruction or editor marker, no stash, nothing beside it" )
      or diag 'seen ' . $seen->($params);
    return;
};

my @strip_keys =
  qw(token atoken mode instruction dd_render dd_play dd_autosave dd_autosave_token dd_ack_nonces dd_ordering);
my %routing_key = map { $_ => 1 } qw(file type page singleton);

# One Ajax call, three cells: the premise, the ordinary pairs
# exact, then no stripped key and no key nobody sent beyond
# the routing keys the route itself names. Whether file, type
# and page belong in a handler's params() is unruled (POD), so
# they are allowed standing and allowed gone, never guessed.
my $check_ajax = sub {
    my ( $label, $response, $error, $ordinary ) = @_;
    my $body   = $response ? $response->[1] : '';
    my $params = $dumped->($body);
    ok( $response && $response->[0] == 200 && defined $params,
        "657 premise: $label answers 200 and the handler dumps params() whole" )
      or diag $response ? "answered $response->[0]: " . substr( $body, 0, 200 ) : "died: $error";
    $params ||= {};
    is( $canonical->( { map { $_ => $params->{$_} } grep { exists $params->{$_} } keys %$ordinary } ),
        $canonical->($ordinary),
        "657 params: $label - every ordinary pair stands exact in params()" )
      or diag 'seen ' . $seen->($params);
    my @leaked = grep { exists $params->{$_} } @strip_keys;
    my %strip_key = map { $_ => 1 } @strip_keys;
    my @strange =
      grep { !exists $ordinary->{$_} && !$routing_key{$_} && !$strip_key{$_} }
      keys %$params;
    ok( !@leaked && !@strange,
        "657 params: $label - no token, atoken, mode, instruction or editor marker in params(), and no key nobody sent beyond the route's own" )
      or diag 'leaked ' . join( ',', @leaked ) . '; strange ' . join( ',', @strange )
      . '; seen ' . $seen->($params);
    return $params;
};

# Every stripped key at once, in spellings that name the key
# without steering the route: dd_render, dd_play and
# dd_autosave carry a value that is not 1, because 1 is the
# editor's own signal and a different request altogether. The
# semicolon cells below carry the real 1.
my $strip_query =
  'token=tok657&atoken=at657&mode=render&instruction=HUGE657'
  . '&dd_render=x657&dd_play=x657&dd_autosave=x657'
  . '&dd_autosave_token=as657&dd_ack_nonces=n657&dd_ordering=o657';

# --- Saved render -------------------------------------------------

$store->save_page( Developer::Dashboard::PageDocument->from_instruction(
    $instruction_for->('saved657') ) );

{
    my ( $r, $e ) = $request->(
        path  => '/app/saved657',
        query => "q=one&extra=2&$strip_query" );
    $check_render->( 'a saved page by GET, ordinary pairs beside every stripped key',
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2' } );
}
{
    my ( $r, $e ) = $request->(
        path   => '/app/saved657',
        method => 'POST',
        query  => 'q=query&shared=query&extra=2&token=tok657&dd_ordering=o657',
        body   => 'b=body&shared=body&mode=render&instruction=HUGE657'
          . '&dd_autosave_token=as657&dd_ack_nonces=n657' );
    $check_render->( 'a saved page by POST, query and body together, the body over the query where both name one key',
        $r, $e, 'T657=2/one657=TEND657',
        { q => 'query', b => 'body', shared => 'body', extra => '2' } );
}
{
    my ( $r, $e ) = $request->( path => '/app/saved657' );
    $check_render->( 'a saved page with no request pairs at all, the control',
        $r, $e, 'T657=/one657=TEND657', {} );
}
for my $case (
    [ 'extra=2;dd_autosave_token=as657&q=one',
        'the ordinary pair first, the autosave token behind a semicolon' ],
    [ 'dd_render=1;extra=2&q=one',
        'the real render marker first, the ordinary pair behind a semicolon' ],
  )
{
    my ( $r, $e ) = $request->( path => '/app/saved657', query => $case->[0] );
    $check_render->( "a saved page, $case->[1], the t/1191 marker cells through params() itself",
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2' } );
}
{
    my ( $r, $e ) = $request->(
        path  => '/app/saved657',
        query => 'extra=2&filter=size:L;color:red&enc=a+b%20c%26d%3De'
          . '&q=first&q=second&empty=&flag' );
    $check_render->( 'a saved page with an ordinary semicolon value, encoded space, ampersand and equals, one key twice, an empty pair and a bare flag',
        $r, $e, 'T657=2/one657=TEND657',
        {   extra  => '2',
            filter => 'size:L;color:red',
            enc    => 'a b c&d=e',
            q      => 'second',
            empty  => '',
            flag   => '',
        } );
}
{
    my ( $r, $e ) = $request->(
        path   => '/app/saved657',
        method => 'POST',
        query  => 'extra=2&q=' . uri_escape_utf8($zh)
          . '&' . uri_escape_utf8($zh) . '=' . uri_escape_utf8($cafe),
        body => 'c=' . uri_escape_utf8($cafe) . '&face=' . uri_escape_utf8("\x{1f600}") );
    $check_render->( 'a saved page with Chinese, cafe and astral values and a Chinese key, query and body alike',
        $r, $e, 'T657=2/one657=TEND657',
        { extra => '2', q => $zh, $zh => $cafe, c => $cafe, face => "\x{1f600}" } );
}

# An internal bookmark: the target page is owed the bookmark's
# own pairs, the incoming request over them, the body over
# both - the merge _legacy_app_response already builds and the
# target's CODE never sees today.
{
    my $file = $store->page_file('book657');
    make_path( dirname($file) );
    open my $fh, '>', $file or die "write $file: $!";
    print {$fh} '/app/saved657?b=book&shared=bookmark&extra=9';
    close $fh or die "close $file: $!";

    my ( $r, $e ) = $request->(
        path  => '/app/book657',
        query => 'shared=incoming&q=one&token=tok657&mode=render&dd_autosave_token=as657&dd_ordering=o657' );
    $check_render->( 'an internal bookmark by GET, its own pairs standing and the incoming request over them',
        $r, $e, 'T657=9/one657=TEND657',
        { b => 'book', shared => 'incoming', extra => '9', q => 'one' } );

    my ( $p, $pe ) = $request->(
        path   => '/app/book657',
        method => 'POST',
        query  => 'shared=incoming',
        body   => 'shared=body&extra=2&instruction=HUGE657&dd_ack_nonces=n657' );
    $check_render->( 'the same internal bookmark by POST, the body over bookmark and incoming alike',
        $p, $pe, 'T657=2/one657=TEND657',
        { b => 'book', shared => 'body', extra => '2' } );

    # The one face with a re-encode round trip: the forward
    # rebuilds the merged hash through _build_query and the
    # target reparses it, so Chinese and cafe standing in the
    # bookmark target itself, a Chinese key included, and in
    # the incoming request alike must survive that trip as
    # exact codepoints, the token beside them stripped.
    my $zh_file = $store->page_file('bookzh657');
    open my $zfh, '>', $zh_file or die "write $zh_file: $!";
    print {$zfh} '/app/saved657?b=' . uri_escape_utf8($zh)
      . '&' . uri_escape_utf8($zh) . '=' . uri_escape_utf8($cafe)
      . '&shared=' . uri_escape_utf8($cafe) . '&extra=9';
    close $zfh or die "close $zh_file: $!";

    my ( $z, $ze ) = $request->(
        path  => '/app/bookzh657',
        query => 'q=' . uri_escape_utf8($zh)
          . '&c=' . uri_escape_utf8($cafe)
          . '&shared=' . uri_escape_utf8($zh)
          . '&token=tok657&mode=render' );
    $check_render->( 'an internal bookmark with Chinese and cafe in its own target, a Chinese key included, and in the incoming request, through the re-encode round trip',
        $z, $ze, 'T657=9/one657=TEND657',
        { b => $zh, $zh => $cafe, shared => $zh, extra => '9', q => $zh, c => $cafe } );
}

# The editor Play POST is a render, and the instruction it
# carries is the huge dump the ticket names.
{
    my ( $r, $e ) = $request->(
        path   => '/app/saved657/edit',
        method => 'POST',
        query  => 'q=one&token=tok657',
        body   => 'mode=render&extra=2&dd_autosave_token=as657&instruction='
          . uri_escape( $instruction_for->('saved657') ) );
    $check_render->( 'the editor Play POST rendering the typed saved page',
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2' } );
}

# The real Play: the button posts the typed instruction to the
# page's own /app/<id> route carrying dd_play=1 in the query,
# never the /edit route above. The marker routes it to the
# editor save and render (dispatch_request, App.pm), and the
# marker itself, the instruction it carried and every other
# stripped key beside them must stand out of params().
{
    my ( $r, $e ) = $request->(
        path   => '/app/saved657',
        method => 'POST',
        query  => 'dd_play=1&q=one&token=tok657&atoken=at657',
        body   => 'mode=render&extra=2&dd_render=x657&dd_autosave=x657'
          . '&dd_autosave_token=as657&dd_ack_nonces=n657&instruction='
          . uri_escape( $instruction_for->('saved657') ) );
    $check_render->( 'the real Play, dd_play=1 posted to the page route itself with the typed instruction',
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2' } );
}

# The ordering-steered face itself (627, Sana re-attack 20 Dec
# 2026): a dd_ordering carrier in a Play body is not inert, so
# it is never spelled o657 on the saving cell. A valid carrier
# on the revision actually standing, carrying changed text so
# the duplicate road cannot wave it through, saves and renders
# whole, the carrier out of params() beside the instruction;
# a valid-shaped carrier on a base that never stood, and a
# malformed field, each with changed text again, are the 627
# refusals - 409, nothing saved over, never a strip that
# quietly drops the field into the legacy road and saves stale
# text. A shared strip list that eats dd_ordering before the
# save is judged reds the 409 cells; one that leaves it in
# code carriers reds the Ajax and environment cells below.
{
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
        $instruction_for->('ord657') ) );
    my $revision = $store->saved_page_revision('ord657');
    ok( defined $revision && $revision =~ /\A[0-9a-f]{64}\z/,
        '657 premise: the ordering page stands with a real 627 revision to carry' )
      or diag 'revision ' . ( $revision // 'none' );
    my $changed = sub {
        my ($title) = @_;
        my $text = $instruction_for->('ord657');
        $text =~ s/\ATITLE: T657/TITLE: $title/;
        return $text;
    };
    my $play = sub {
        my ( $carrier, $title ) = @_;
        return $request->(
            path   => '/app/ord657',
            method => 'POST',
            query  => 'dd_play=1&q=one',
            body   => "mode=render&extra=2&dd_ordering=$carrier&instruction="
              . uri_escape( $changed->($title) ) );
    };
    my ( $r, $e ) = $play->( "v1:$revision:0123456789abcdef:1:1", 'O657' );
    $check_render->( 'the real Play with a valid dd_ordering carrier on the standing revision, changed text',
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2' } );

    my ( $stale, $stale_error ) =
      $play->( 'v1:' . ( '0' x 64 ) . ':fedcba9876543210:1:1', 'X657' );
    ok( $stale && $stale->[0] == 409,
        '657 control: a carrier on a base that never stood refuses 409, the 627 ordering law whole, never stripped into a legacy save' )
      or diag $stale ? "answered $stale->[0]: " . substr( $stale->[1], 0, 200 ) : "died: $stale_error";

    my ( $bad, $bad_error ) = $play->( 'o657', 'Y657' );
    ok( $bad && $bad->[0] == 409,
        '657 control: a malformed dd_ordering field in a Play body refuses 409 plain, never a quiet legacy save' )
      or diag $bad ? "answered $bad->[0]: " . substr( $bad->[1], 0, 200 ) : "died: $bad_error";

    my ( $after, $after_error ) = $request->( path => '/app/ord657' );
    ok( $after && $after->[0] == 200 && index( $after->[1], 'page657-mk' ) >= 0
          && index( $after->[1], 'X657' ) < 0 && index( $after->[1], 'Y657' ) < 0,
        '657 control: the page the valid carrier saved still stands whole after both refusals, no refused text on it' )
      or diag $after ? "answered $after->[0]" : "died: $after_error";
}

# --- Skill render -------------------------------------------------
# Issue 864 re-point (Elif, on Ryan's ruling): under the D1
# contract a skill page's CODE executes only with transient
# URLs on. These faces judge params() plumbing, not the flag,
# so each skill face below stages the flag on for its own
# block; the saved faces need no staging. A premise whose
# subject is the flag-off behaviour itself would not be
# re-pointed - none of these is one.

my $skill_dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills',
    'skill657', 'dashboards' );
make_path($skill_dir);
{
    open my $fh, '>', File::Spec->catfile( $skill_dir, 'index' )
      or die "seed skill page: $!";
    print {$fh} $instruction_for->('skill657/index');
    close $fh or die "close skill page: $!";
}
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my ( $r, $e ) = $request->(
        path  => '/app/skill657',
        query => 'q=one&extra=2' );
    $check_render->( 'a skill page with ordinary pairs alone, the working control every other face is owed',
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2' } );
}
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my ( $r, $e ) = $request->(
        path  => '/app/skill657',
        query => 'extra=2;dd_autosave_token=as657&q=one' );
    $check_render->( 'a skill page, the autosave token behind a semicolon, the standing green marker cell',
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2' } );
}
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my ( $r, $e ) = $request->(
        path   => '/app/skill657',
        method => 'POST',
        query  => 'q=one&shared=query&extra=2&token=tok657&atoken=at657'
          . '&mode=render&dd_autosave_token=as657&dd_ordering=o657',
        body => 'b=body&shared=body&instruction=HUGE657&dd_ack_nonces=n657'
          . '&dd_render=x657&dd_play=x657&dd_autosave=x657' );
    $check_render->( 'a skill page by POST under /app, unchanged minus the stripped keys',
        $r, $e, 'T657=2/one657=TEND657',
        { q => 'one', b => 'body', shared => 'body', extra => '2' } );
}
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my ( $r, $e ) = $request->(
        path  => '/skill/skill657/index',
        query => "q=one&extra=2&$strip_query" );
    $check_render->( 'the same skill page under its /skill route, every stripped key beside the ordinary pairs',
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2' } );
}
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my ( $r, $e ) = $request->(
        path  => '/app/skill657',
        query => '%74oken=tok657&dd_autosave%5Ftoken=as657&dd%5Fordering=o657&%6Dode=render'
          . '&q=one&extra=2&filter=size:L;color:red' );
    $check_render->( 'a skill page with percent-encoded stripped names, judged by the name they decode to',
        $r, $e, 'T657=2/one657=TEND657',
        { q => 'one', extra => '2', filter => 'size:L;color:red' } );
}
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my ( $r, $e ) = $request->(
        path  => '/app/skill657',
        query => 'extra=2&q=' . uri_escape_utf8($zh) . '&c=' . uri_escape_utf8($cafe) );
    $check_render->( 'a skill page with Chinese and cafe values, exact codepoints',
        $r, $e, 'T657=2/one657=TEND657', { extra => '2', q => $zh, c => $cafe } );
}

# Ryan id ruling: user query/body id is ordinary input and stays;
# the app routing/page id, never sent, must not leak. Distinguishable:
# _request_params parses query/body alone, routing id stands apart.
{
    my ( $r, $e ) = $request->( path => '/app/saved657', query => 'q=one&extra=2&id=user657' );
    $check_render->( 'a saved page with a user-supplied query id different from its page id',
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2', id => 'user657' } );
}
{
    my ( $r, $e ) = $request->( path => '/app/saved657', method => 'POST',
        query => 'extra=2&id=query657', body => 'id=body657' );
    $check_render->( 'a saved page with user id in query and body, the body over the query',
        $r, $e, 'T657=2/one657=TEND657', { extra => '2', id => 'body657' } );
}
{
    my ( $r, $e ) = $request->( path => '/app/saved657', query => 'q=one&extra=2' );
    $check_render->( 'a saved page with no user id, its routing page id never injected',
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2' } );
}
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my ( $r, $e ) = $request->( path => '/app/skill657', query => 'q=one&extra=2&id=user657' );
    $check_render->( 'a skill page with a user id different from its routing id',
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2', id => 'user657' } );
}

# --- Root: instruction and transient token ------------------------

{
    my ( $r, $e ) = $request->(
        path   => '/',
        method => 'POST',
        query  => 'q=one&shared=query&token=tok657&atoken=at657&dd_autosave_token=as657',
        body   => 'mode=render&b=body&shared=body&extra=2&dd_ack_nonces=n657'
          . '&dd_render=x657&dd_play=x657&dd_autosave=x657&instruction='
          . uri_escape( $instruction_for->('root657') ) );
    # Issue 651, merged since these pins: a named page posted
    # for render at the root is saved whole and lands by 303 on
    # its own saved route, never rendering at the root. The
    # lawful road is judged as a browser walks it: the redirect
    # itself must leak nothing (no instruction, token or marker
    # in the Location), then the landing GET, whose only pair
    # is the render marker, so params() there is empty exact -
    # raw plumbing of the saved face reds on dd_render standing.
    # The huge instruction dump itself is judged on the faces
    # that still render it: transient query below and Play.
    my $location = $r && $r->[2] ? $r->[2]{Location} : undef;
    ok( $r && $r->[0] == 303
          && defined $location
          && $location eq '/app/root657?dd_render=1',
        '657 premise: the root POST carrying the whole instruction saves it and 303s to the saved route exact, no instruction, token or marker in the Location' )
      or diag $r ? "answered $r->[0]; Location " . ( $location // 'none' ) : "died: $e";
    my ( $path, $query ) = defined $location ? split /\?/, $location, 2 : ();
    my ( $landed, $landed_error ) =
      defined $path ? $request->( path => $path, query => $query ) : ( undef, 'no Location' );
    $check_render->( 'the root POST landing GET, the render marker its only pair',
        $landed, $landed_error, 'T657=/one657=TEND657', {} );
}
{
    my ( $r, $e ) = $request->(
        path  => '/',
        query => 'mode=render&q=one&extra=2&dd_autosave_token=as657&dd_ordering=o657&instruction='
          . uri_escape( $instruction_for->('rootg657') ) );
    $check_render->( 'a transient page carried as an instruction in the query',
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2' } );
}
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $page  = Developer::Dashboard::PageDocument->from_instruction(
        $instruction_for->(undef) );
    my $token = $store->encode_page($page);
    # No instruction pair here: beside a token it selects the
    # instruction face above, so this face can never be handed
    # one to leak.
    my ( $r, $e ) = $request->(
        path  => '/',
        query => 'mode=render&q=one&extra=2&atoken=at657'
          . '&dd_autosave_token=as657&dd_ack_nonces=n657&token=' . uri_escape($token) );
    $check_render->( 'the root transient token page, its own token and mode beside the ordinary pairs',
        $r, $e, 'T657=2/one657=TEND657', { q => 'one', extra => '2' } );
}

# --- Ajax: streamed token code, saved child, skill child ---------

my $dashboards_root = dirname( $store->page_file('rootx657') );
make_path( File::Spec->catdir( $dashboards_root, 'ajax' ) );
my $seed_ajax = sub {
    my ( $path, $code ) = @_;
    make_path( dirname($path) );
    open my $fh, '>', $path or die "seed $path: $!";
    print {$fh} $code;
    close $fh or die "close $path: $!";
};
$seed_ajax->( File::Spec->catfile( $dashboards_root, 'ajax', 'h657.pl' ), $dump_code );
$seed_ajax->( File::Spec->catfile( $skill_dir, 'ajax', 'h657.pl' ),       $dump_code );

{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $token = Developer::Dashboard::Codec::encode_payload($dump_code);
    my ( $r, $e ) = $request->(
        path   => '/ajax',
        method => 'POST',
        query  => 'token=' . uri_escape($token)
          . '&q=one&shared=query&atoken=at657&mode=render'
          . '&dd_autosave_token=as657&type=text',
        body => 'b=body&shared=body&instruction=HUGE657&dd_ack_nonces=n657'
          . '&dd_render=x657&dd_play=x657&dd_autosave=x657&dd_ordering=o657' );
    $check_ajax->( 'the streamed transient Ajax, which bypasses prepare_page whole',
        $r, $e, { q => 'one', b => 'body', shared => 'body' } );

    my ( $n, $ne ) = $request->(
        path  => '/ajax',
        query => 'token=' . uri_escape($token)
          . '&q=' . uri_escape_utf8($zh) . '&c=' . uri_escape_utf8($cafe) );
    $check_ajax->( 'the streamed transient Ajax with Chinese and cafe values',
        $n, $ne, { q => $zh, c => $cafe } );
}
{
    # No token pair here: on this route a token selects the
    # transient code face above, so a saved handler can never
    # be handed one to leak. Every other stripped key stands.
    my ( $r, $e ) = $request->(
        path   => '/ajax/h657.pl',
        method => 'POST',
        query  => 'q=one&shared=query&atoken=at657&mode=render'
          . '&dd_autosave_token=as657&type=text',
        body => 'b=body&shared=body&instruction=HUGE657&dd_ack_nonces=n657'
          . '&dd_render=x657&dd_play=x657&dd_autosave=x657&dd_ordering=o657' );
    $check_ajax->( 'the saved Ajax child, a real process',
        $r, $e, { q => 'one', b => 'body', shared => 'body' } );

    my ( $n, $ne ) = $request->(
        path  => '/ajax/h657.pl',
        query => 'q=' . uri_escape_utf8($zh) . '&c=' . uri_escape_utf8($cafe) );
    $check_ajax->( 'the saved Ajax child with Chinese and cafe values, the standing control',
        $n, $ne, { q => $zh, c => $cafe } );
}
{
    my ( $r, $e ) = $request->(
        path   => '/ajax/skill657/h657.pl',
        method => 'POST',
        query  => 'q=one&atoken=at657&mode=render&dd_autosave_token=as657',
        body   => 'b=body&instruction=HUGE657&dd_ack_nonces=n657'
          . '&dd_render=x657&dd_play=x657&dd_autosave=x657&dd_ordering=o657' );
    $check_ajax->( 'the skill-local Ajax child, every stripped key its route can carry',
        $r, $e, { q => 'one', b => 'body' } );
}

# The saved child's other params carriers. A handler is handed
# the same hash three ways - params(), QUERY_STRING and
# DEVELOPER_DASHBOARD_AJAX_PARAMS - and a strip that cleans
# only the accessor leaves the autosave token standing in the
# environment of every handler process.
{
    $seed_ajax->(
        File::Spec->catfile( $dashboards_root, 'ajax', 'env657.pl' ),
        q~print 'E' . '657[qs=' . ( $ENV{QUERY_STRING} // '' )~
          . q~ . '|pj=' . ( $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS} // '' )~
          . q~ . ']EN' . 'D657';~ );
    my ( $r, $e ) = $request->(
        path  => '/ajax/env657.pl',
        query => 'q=one&atoken=at657&mode=render&instruction=HUGE657'
          . '&dd_render=x657&dd_play=x657&dd_autosave=x657'
          . '&dd_autosave_token=as657&dd_ack_nonces=n657&dd_ordering=o657' );
    my $body = $r ? $r->[1] : '';
    my ($inside) = $body =~ /E657\[(.*?)\]END657/s;
    $inside //= '';
    ok( $r && $r->[0] == 200 && $inside =~ /q=one/ && $inside =~ /"q"/,
        '657 premise: the saved Ajax child carries the ordinary pair in QUERY_STRING and the params environment alike' )
      or diag $r ? "answered $r->[0]: " . substr( $body, 0, 300 ) : "died: $e";
    my @leaked = grep { index( $inside, $_ ) >= 0 }
      qw(as657 at657 HUGE657 n657 x657 o657 dd_render dd_play dd_autosave= dd_autosave_token dd_ack_nonces dd_ordering atoken instruction),
      '"dd_autosave"';
    ok( $inside ne '' && !@leaked && $inside !~ /\bmode\b/,
        '657 params: no editor marker, autosave token, atoken, mode, instruction or nonce in the saved Ajax environment carriers, never a clean accessor over a dirty process' )
      or diag 'leaked ' . join( ',', @leaked ) . '; carriers ' . substr( $inside, 0, 300 );
}

# A huge instruction spills the saved child's params to a temp
# file past the inline environment limit; the strip is owed on
# that carrier too, and the ordinary pair beside it whole.
{
    my ( $r, $e ) = $request->(
        path   => '/ajax/h657.pl',
        method => 'POST',
        query  => 'q=one&dd_autosave_token=as657&dd_ordering=o657',
        body   => 'instruction=' . ( 'H' x 200_000 ) );
    my $params = $r ? $dumped->( $r->[1] ) : undef;
    ok( $r && $r->[0] == 200 && $params && ( $params->{q} // '' ) eq 'one',
        '657 premise: the saved Ajax child over a huge instruction still runs and holds the ordinary pair' )
      or diag $r ? "answered $r->[0]; keys " . join( ',', sort keys %{ $params || {} } ) : "died: $e";
    my @leaked = grep { $params && exists $params->{$_} } @strip_keys;
    ok( $params && !@leaked,
        '657 params: the huge instruction and the autosave token are gone on the spilled params carrier too, never only inline' )
      or diag 'leaked ' . join( ',', @leaked )
      . '; keys ' . join( ',', sort keys %{ $params || {} } );
}

# --- Provider render ----------------------------------------------
# A config provider page wired as production wires it, the
# t/1191 shape: resolver, action runner, its own config. Its
# state alpha stands in the template and never in params().

{
    require Developer::Dashboard::ActionRunner;
    require Developer::Dashboard::PageResolver;
    make_path( $paths->config_root );
    my $config_file = $paths->config_root . '/config.json';
    open my $cfh, '>', $config_file or die "provider config: $!";
    print {$cfh} JSON::PP->new->encode( {
        providers => [ {
            id   => 'prov657',
            page => {
                id     => 'prov657',
                title  => 'P657',
                layout => { body => '<p>page657-mk</p><p>T657=[% extra %]/[% alpha %]=TEND657</p><p>PERL657=[% PERL %] print "PERLRAN657" [% END %]</p>' },
                state  => { alpha => 'one657' },
                meta   => { codes => [ { id => 'CODE0', body => $dump_code } ] },
            },
        } ],
    } );
    close $cfh or die "close provider config: $!";
    my $prov_config  = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $prov_actions = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );
    my $prov_app     = Developer::Dashboard::Web::App->new(
        auth     => $auth,
        config   => $prov_config,
        pages    => $store,
        sessions => $sessions,
        actions  => $prov_actions,
        resolver => Developer::Dashboard::PageResolver->new(
            config  => $prov_config,
            pages   => $store,
            paths   => $paths,
            actions => $prov_actions,
        ),
    );

    # Issue 864 (f) re-point (Ryan's ruling, 2 Jan 2027):
    # these cells used to judge the provider page in the
    # saved execution class, which the legacy route's
    # hard-coded source kind gave it - the behaviour item
    # (f) defeats. The cells now judge the page in its own
    # class on the same road, transient URLs off: CODE
    # gated, EVAL_PERL off, PERL stripped, the page serving
    # its non-PERL content whole. The saved-class
    # params-dump premise is retired as codifying the
    # defect; in the provider class there is no params()
    # surface on this road at all. Staging the flag on does
    # not repair the old cells (Yusuf's bisect record), so
    # the restage is the class, not the flag.
    my $check_provider_class = sub {
        my ( $label, $response, $error ) = @_;
        my $body = $response ? $response->[1] : '';
        ok( $response && $response->[0] == 200
              && index( $body, 'page657-mk' ) >= 0
              && index( $body, 'T657=2/one657=TEND657' ) >= 0
              && index( $body, 'PERL657=' ) >= 0
              && index( $body, 'PERLRAN657' ) < 0
              && index( $body, 'class="runtime-error"' ) < 0,
            "657 premise (864 re-point): $label answers 200, the provider page serves its non-PERL content whole with the template state exact, and its PERL block is stripped, never run" )
          or diag $response
          ? "answered $response->[0]; template "
          . ( $body =~ /(T657=.*?TEND657)/s ? $1 : 'none' )
          : "died: $error";
        ok( !defined $dumped->($body),
            "657 params (864 re-point): $label - no params() dump is served, the provider CODE is gated in its own class and the request never surfaces through it" )
          or diag 'dump present in the served body';
        return;
    };

    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
    delete $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
    my ( $r, $e ) = $request->(
        app    => $prov_app,
        path   => '/app/prov657',
        method => 'POST',
        query  => 'q=' . uri_escape_utf8($zh)
          . '&shared=query&extra=2&token=tok657&atoken=at657&mode=render&dd_ordering=o657',
        body => 'b=body&shared=body&instruction=HUGE657'
          . '&dd_autosave_token=as657&dd_ack_nonces=n657'
          . '&dd_render=x657&dd_play=x657&dd_autosave=x657' );
    $check_provider_class->( 'a config provider page by POST, Chinese query and body together, the body over the query',
        $r, $e );

    my ( $s, $se ) = $request->(
        app   => $prov_app,
        path  => '/app/prov657',
        query => 'dd_render=1;extra=2&q=one' );
    $check_provider_class->( 'the same provider page, the real render marker first and the ordinary pair behind a semicolon',
        $s, $se );

    unlink $config_file;
}


# --- External bookmark redirects ----------------------------------
# The one face where a leak leaves the machine. A standing
# external bookmark appends the incoming query to its target,
# and today only the dd_ markers are stripped: token, atoken,
# mode and the whole instruction travel to the external site,
# in the incoming query and in the saved target alike (Sana
# attack, 20 Dec 2026). One shared strip list on every face
# means this one too. Judged exact and unchanged minus the
# strip: the saved road forwards raw spellings in their order,
# duplicates and semicolon values included, fragment whole; the
# skill road merges a hash, incoming over saved, sorted. Not
# this class, named in the POD: the login return and the HTTPS
# upgrade, whose query is the user's own destination on this
# machine, and the local token bookmark, designed to carry its
# token to the root.

my $check_redirect = sub {
    my ( $label, $response, $error, $standing, $expected ) = @_;
    my $location = $response && $response->[2] ? $response->[2]{Location} : undef;
    ok( $response && $response->[0] == 302 && defined $location
          && index( $location, $standing ) >= 0,
        "657 premise: $label answers 302 and the ordinary pair stands in the Location" )
      or diag $response ? "answered $response->[0]; Location " . ( $location // 'none' ) : "died: $error";
    is( $location, $expected,
        "657 params: $label - the Location exact, ordinary and bookmark pairs standing, every stripped key gone incoming and in the saved target alike" );
    return;
};

my $seed_bookmark = sub {
    my ( $id, $target ) = @_;
    my $file = $store->page_file($id);
    make_path( dirname($file) );
    open my $fh, '>', $file or die "write $file: $!";
    print {$fh} $target;
    close $fh or die "close $file: $!";
};

{
    $seed_bookmark->( 'ext657',
        'https://example.com/p657?b=book&shared=bookmark&token=target657'
          . '&mode=render&instruction=TARGET657&dd_autosave_token=tas657&dd_ordering=to657'
          . '&z=' . uri_escape_utf8($zh) . '#frag657' );
    my ( $r, $e ) = $request->(
        path  => '/app/ext657',
        query => 'q=first&q=second&shared=incoming&filter=size:L;color:red'
          . '&extra=2;token=semi657&c=' . uri_escape_utf8($cafe)
          . '&token=tok657&%74oken=enc657&atoken=at657&mode=render'
          . '&instruction=HUGE657&dd_render=x657&dd_play=x657&dd_autosave=x657'
          . '&dd_autosave_token=as657&dd_ack_nonces=n657&dd_ordering=o657' );
    $check_redirect->( 'an https bookmark by GET, duplicates, a semicolon value and a semicolon token, Chinese and cafe, a fragment, every stripped key incoming and in the target',
        $r, $e, 'q=first',
        'https://example.com/p657?b=book&shared=bookmark&z=' . uri_escape_utf8($zh)
          . '&q=first&q=second&shared=incoming&filter=size:L;color:red'
          . '&extra=2&c=' . uri_escape_utf8($cafe) . '#frag657' );

    my ( $n, $ne ) = $request->( path => '/app/ext657', query => 'q=one' );
    $check_redirect->( 'the same https bookmark with an ordinary pair alone, the target strip keys still owed gone',
        $n, $ne, 'q=one',
        'https://example.com/p657?b=book&shared=bookmark&z=' . uri_escape_utf8($zh)
          . '&q=one#frag657' );
}
{
    $seed_bookmark->( 'exth657', 'http://example.com/h657?b=book&atoken=target657' );
    my ( $r, $e ) = $request->(
        path => '/app/exth657', query => 'q=one&token=tok657&instruction=HUGE657' );
    $check_redirect->( 'a plain http bookmark',
        $r, $e, 'q=one', 'http://example.com/h657?b=book&q=one' );

    $seed_bookmark->( 'exts657', '//example.com/s657?b=book&token=target657#frag657' );
    my ( $s, $se ) = $request->(
        path => '/app/exts657', query => 'q=one&mode=render&dd_autosave_token=as657' );
    $check_redirect->( 'a scheme-relative bookmark, no scheme to hide behind',
        $s, $se, 'q=one', '//example.com/s657?b=book&q=one#frag657' );

    $seed_bookmark->( 'extbare657',
        'https://example.com/bare657?token=target657&dd_render=1#frag657' );
    my ( $b, $be ) = $request->( path => '/app/extbare657' );
    $check_redirect->( 'a bookmark whose whole query is stripped keys, nothing incoming',
        $b, $be, 'bare657', 'https://example.com/bare657#frag657' );
}
{
    # POST with no query builds the incoming string from the
    # parsed params, body included, sorted; POST with a query
    # forwards the raw query alone today, and unchanged means
    # the body stays uncarried, never newly leaked or restored.
    my ( $r, $e ) = $request->(
        path => '/app/exth657', method => 'POST',
        body => 'q=one&b2=body&token=tok657&atoken=at657&mode=render'
          . '&instruction=HUGE657&dd_autosave_token=as657&dd_ack_nonces=n657&dd_ordering=o657' );
    $check_redirect->( 'an external bookmark by POST with no query, the body built into the Location',
        $r, $e, 'q=one', 'http://example.com/h657?b=book&b2=body&q=one' );

    my ( $p, $pe ) = $request->(
        path => '/app/exth657', method => 'POST', query => 'q=one&token=tok657',
        body => 'b2=body&instruction=HUGE657' );
    $check_redirect->( 'the same bookmark by POST with a query, the raw query alone as it stands today',
        $p, $pe, 'q=one', 'http://example.com/h657?b=book&q=one' );
}
{
    # The skill raw-url road merges instead of appending:
    # incoming over saved, body over query, sorted, fragment
    # whole - and strips only the dd_ markers today.
    open my $fh, '>', File::Spec->catfile( $skill_dir, 'ext657' )
      or die "seed skill bookmark: $!";
    print {$fh} 'https://example.com/k657?b=book&shared=bookmark&token=target657'
      . '&instruction=TARGET657&dd_autosave_token=tas657&dd_ordering=to657&z='
      . uri_escape_utf8($zh) . "#frag657\n";
    close $fh or die "close skill bookmark: $!";
    my ( $r, $e ) = $request->(
        path   => '/skill/skill657/ext657',
        method => 'POST',
        query  => 'q=one&shared=query&token=tok657&atoken=at657&mode=render'
          . '&c=' . uri_escape_utf8($cafe),
        body => 'b2=body&shared=body&instruction=HUGE657&dd_render=x657'
          . '&dd_play=x657&dd_autosave=x657&dd_autosave_token=as657&dd_ack_nonces=n657&dd_ordering=o657' );
    $check_redirect->( 'a skill raw-url bookmark by POST, body over query over saved, Chinese and cafe, a fragment',
        $r, $e, 'q=one',
        'https://example.com/k657?b=book&b2=body&c=' . uri_escape_utf8($cafe)
          . '&q=one&shared=body&z=' . uri_escape_utf8($zh) . '#frag657' );
}

{
    # Hostile read and pin attack (Priya and Sana, 20 Dec
    # 2026): the skill raw-url admission is (?:https?:)?//\\S+,
    # so ANY slash count of two or more is a raw-url bookmark,
    # and a browser resolves every one to the external host
    # (extra slashes before the authority are skipped).
    # Judging external as // followed by a non-slash left
    # token, mode and instruction whole in the 302, and a
    # slash-count list (say two to four) would green pins
    # spelled only at three and four while five still leaks.
    # So the census loops well past plausible counts, two to
    # nine plus thirty-two: stripping at the admission
    # boundary, every admitted raw-url external, is the only
    # sane fix, and any count list mutant reds. Scheme
    # extra-slash spellings stand beside them as controls
    # (already stripped by the scheme flag, must stay so).
    # Backslash shapes are URI-encoded, not an authority,
    # and are deliberately not pinned red.
    my @cases = (
        ( map { [ "ext${_}s657", ( '/' x $_ ) . 'example.com/t657' ] } 2 .. 9, 32 ),
        [ 'exth3s657',  'http:///example.com/t657' ],
        [ 'exths4s657', 'https:////example.com/t657' ],
    );
    for my $case (@cases) {
        my ( $id, $base ) = @$case;
        open my $fh, '>', File::Spec->catfile( $skill_dir, $id )
          or die "seed skill bookmark: $!";
        print {$fh} "$base?a=1&token=target657&dd_ordering=to657#frag657\n";
        close $fh or die "close skill bookmark: $!";
        my ( $r, $e ) = $request->(
            path  => "/skill/skill657/$id",
            query => 'extra=11&token=secret657&atoken=at657&mode=render'
              . '&instruction=HUGE657&dd_render=x657&dd_play=x657&dd_autosave=x657'
              . '&dd_autosave_token=as657&dd_ack_nonces=n657&dd_ordering=o657' );
        my $location = $r && $r->[2] ? $r->[2]{Location} : undef;
        ok( $r && $r->[0] == 302 && defined $location
              && index( $location, 'a=1' ) >= 0
              && index( $location, 'extra=11' ) >= 0
              && substr( $location, -8 ) eq '#frag657',
            "657 premise: a skill raw-url bookmark spelled $base answers 302 with a=1, extra=11 and the fragment standing" )
          or diag $r ? "answered $r->[0]; Location " . ( $location // 'none' ) : "died: $e";
        is( $location, "$base?a=1&extra=11#frag657",
            "657 params: a skill raw-url bookmark spelled $base, external to a browser - the Location exact, ordinary pairs standing, every stripped key gone" );
    }
}

# One face beside another, the same request: whatever the
# mechanism, a saved page and a skill page handed one query
# must answer one params() - the inconsistency the ticket is
# about, judged joined rather than face by face.
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $query = 'q=one&extra=2&' . $strip_query;
    my ($saved) = $request->( path => '/app/saved657', query => $query );
    my ($skill) = $request->( path => '/app/skill657', query => $query );
    my $saved_params = $saved ? $dumped->( $saved->[1] ) : undef;
    my $skill_params = $skill ? $dumped->( $skill->[1] ) : undef;
    ok( $saved_params && $skill_params && ( $saved_params->{q} // '' ) eq 'one'
          && join( ',', sort keys %$saved_params ) eq join( ',', sort keys %$skill_params )
          && !( grep { ( $saved_params->{$_} // '' ) ne ( $skill_params->{$_} // '' ) }
              keys %$saved_params ),
        '657 params: one query to a saved page and a skill page answers one params(), never face by face' )
      or diag 'saved ' . $seen->($saved_params) . '; skill ' . $seen->($skill_params);
}

# Lucas's two limits (657 conflict record, Ryan 20 Dec 2026).
# (a) Nav params are the host page STATE (App.pm runtime_context
# params = page state), and request transient keys are already
# deleted before that state merge (_page_with_runtime_state), so
# a mode or token there is the page's own stash, never request
# params. Template/host state unchanged is a ticket requirement:
# the stash stands in nav params, the request's mode/token do not.
{
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            "TITLE: Nav657\n$sep\nBOOKMARK: nav/nav657.tt\n$sep\n"
          . q~CODE0: my $p = params(); print 'NAV' . '657[mode=' . ($p->{mode}//'') . ' token=' . ($p->{token}//'') . ' q=' . ($p->{q}//'') . ']';~ . "\n$sep\n"
          . "HTML: <p>nav657-mk</p>\n" ) );
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
            "TITLE: Host657\n$sep\nBOOKMARK: host657\n$sep\n"
          . "STASH: mode => 'stashmode657', token => 'stashtoken657'\n$sep\n"
          . "HTML: <p>host657-mk</p>\n" ) );
    my ( $r, $e ) = $request->( path => '/app/host657',
        query => 'q=one&mode=render&token=req657' );
    my $body = $r ? $r->[1] : '';
    ok( $r && $r->[0] == 200 && index( $body, 'host657-mk' ) >= 0
          && $body =~ /NAV657\[/,
        '657 premise: the host renders and the nav CODE block runs and dumps its params' )
      or diag $r ? "answered $r->[0]: " . substr( $body, 0, 300 ) : "died: $e";
    ok( index( $body, 'NAV657[mode=stashmode657 token=stashtoken657 q=one]' ) >= 0,
        '657 params: nav params keep the host stash mode and token exact beside the ordinary request pair, never the request mode or token' )
      or diag 'nav dump: ' . ( $body =~ /(NAV657\[[^\]]*\])/ ? $1 : 'none' );
}

# (b) The local-token bookmark by design (Sana): a saved
# 127.0.0.1 target on the configured web port carrying
# token= is this dashboard itself, dispatched internal,
# never an external redirect with the token stripped or
# leaked. Issue 864 D5 re-point (CodeRabbit round, Ryan's
# adjudication): the port is staged through the
# configuration, as production sets it - the handler keys
# off the configured web port, never $ENV{_PORT}.
{
    my $page = Developer::Dashboard::PageDocument->from_instruction(
        $instruction_for->(undef) );
    my $token = $store->encode_page($page);
    my $file = $store->page_file('local657');
    make_path( dirname($file) );
    open my $fh, '>', $file or die "seed local bookmark: $!";
    print {$fh} "http://127.0.0.1:7899/?mode=render&q=one&extra=2&token=$token\n";
    close $fh or die "close local bookmark: $!";
    my $stored657 = $config->load_global;
    my $prior657 = ref( $stored657->{web} ) eq 'HASH' ? $stored657->{web}{port} : undef;
    $config->save_global_web_settings( port => 7899 );
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my ( $r, $e ) = $request->( path => '/app/local657' );
    my $body = $r ? $r->[1] : '';
    ok( $r && $r->[0] == 200 && index( $body, 'page657-mk' ) >= 0,
        '657 params: a local-token bookmark on the server port still dispatches internal and renders its token page, never stripped into a dead external redirect' )
      or diag $r ? "answered $r->[0] location " . ( $r->[2]{Location} // '' ) : "died: $e";
    is( $canonical->( $dumped->($body) ),
        $canonical->( { q => 'one', extra => '2' } ),
        '657 params: that internal render sees the ordinary pairs exact, no token or mode in params()' )
      or diag 'seen ' . $seen->( $dumped->($body) );
    if ( defined $prior657 ) {
        $config->save_global_web_settings( port => $prior657 );
    }
    else {
        my $stored = $config->load_global;
        delete $stored->{web}{port} if ref( $stored->{web} ) eq 'HASH';
        $config->save_global($stored);
    }
}

done_testing();

__END__

=head1 NAME

t/1220-issue657-params-plumbing.t - CODE params() exact on
every face, one shared strip list

=head1 PURPOSE

Pin issue 657: CODE params() answers the ordinary request exact
on every face - saved, provider, skill, root, bookmark, editor
Play and Ajax - with one shared strip list (token, atoken, mode,
instruction and the six dd_ editor markers,
dd_ordering included), the template state
unchanged beside it, and the unruled keys named, never guessed.

=head1 WHY IT EXISTS

Saved and provider CODE was blind to its own request while skill,
root and Ajax leaked tokens and the whole instruction, so the
same query answered a different params() face by face. One file
judging every face joined is what stops a fix cleaning the face
in front of it and leaving the child process, the environment
carriers or the bookmark re-encode dirty.

=head1 WHEN TO USE

Run it when changing request parsing, the strip list, render or
Ajax dispatch, bookmark forwarding, the editor Play route, or
how a child handler is handed its params, and in the proof set
for any of those.

=head1 HOW TO USE

Run it whole with prove against the built tree; it needs no
network, no socket and no fixture beyond its own temp home,
which it seeds with saved, skill, bookmark, provider and Ajax
pages before driving the real application handle for every
cell. A premise red means the staging broke before any verdict
can be read; a params red names the face and prints the hash
seen, so read the diag before touching the strip list, and
never widen an expected hash to match a leak.

=head1 WHAT USES IT

The issue 657 implementation and its hostile read, the release
proof set beside the editor Play and Ajax suites, and anyone
ruling the keys named unpinned below.

=head1 EXAMPLES

    prove -Iblib/lib -Iblib/arch -Ilib t/1220-issue657-params-plumbing.t
    prove -Iblib/lib -Iblib/arch -Ilib -v t/1220-issue657-params-plumbing.t

=head1 DESCRIPTION

Issue 657, the third split of the 629 investigation. Saved and
provider render CODE is blind to GET, POST body and bookmark
params while the template state beside it is correct
(_legacy_app_response passes params => {}); skill, root and
the editor Play POST leak token, atoken, mode and the whole
instruction; streamed, saved and skill Ajax bypass
prepare_page and leak the autosave token and every editor
marker besides, in the saved child's environment too.

Every cell drives the real $app->handle in a temp home, CODE
or the handler dumping params() as ASCII codepoints so issue
626's non-ASCII capture can neither pass nor fail a cell here.
Renders are judged exact, the whole hash; Ajax ordinary pairs
exact, no stripped key, no key nobody sent beyond the route's
own. Premises stand as their own cells: the page answers, CODE
ran, the template state exact beside the dump.

=head1 NOT PINNED, A RULING OWED

=over


=item Ajax routing keys

file, type, page and singleton stand in a handler's params()
today because the route puts them in the same hash. Allowed
standing and allowed gone here.

=item Action params

The named and transient action routes hand the merged hash,
atoken included, to ActionRunner builtins. That is not CODE
params() and no builtin echoes it whole, so nothing here
judges it; one shared strip in App.pm would clean it anyway.

=item Nav fragment params

_nav_items_html prepares nav pages with the host page's state,
stash included, as their params. Ruled and pinned above (Ryan,
20 Dec 2026): request transient keys never enter that state, so
a stash mode or token stands; host state unchanged.

=item Edit and source GET

Issue 658 makes those inert, so pinning CODE execution there
would pin the fault. The editor Play POST, a true render, is
pinned.

=item Provider-supplied params

A config provider carries state, pinned out of params() here,
and no params of its own in the code as it stands. If a
provider params source exists elsewhere, it is not in
PageResolver and no cell invents one.

=item Redirects that carry the user's own destination

The login return and the HTTPS upgrade forward the request
query byte for byte to a route on this machine; a transient
token there is the destination itself, and stripping it would
break the return, not close a leak. The local token bookmark
likewise carries its token to the root by design. The external
bookmark roads, saved and skill, are pinned exact above.

=item The autosave acknowledgement

An autosave post renders nothing: it answers the saved
acknowledgement or the 627 refusal alone, so no CODE params(),
child environment or Location stands there for dd_ordering to
leak through. Its ordering law is the 627 suites' ground; the
steered render face, Play, is pinned above with a valid
carrier and both 409 refusals.

=item The wire

Cells drive $app->handle with the query and body a browser
sends, percent-encoded, and the saved Ajax child is a real
process. No socket server stands here; DancerApp parsing of
the same strings is the standing suites' ground.

=back

=cut
