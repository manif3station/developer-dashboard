use strict;
use warnings;

# Issue 546: read-only no_editor must refuse every
# user-triggered executing or mutating surface, not only
# the editor. Ryan's scope ruling: actions, ajax and
# socket commands are gated; page rendering is unchanged
# and stands as a named residual.

use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Capture::Tiny qw(capture);
use Test::More;
use URI::Escape qw(uri_escape);

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::ActionRunner;
use Developer::Dashboard::Auth;
use Developer::Dashboard::Codec qw(encode_payload);
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageResolver;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::Zipper ();

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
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

# _app($config)
# Builds a web application for one test configuration.
# Input: Config object containing web settings.
# Output: Developer::Dashboard::Web::App object sharing the test stores.
sub _app {
    my ($cfg) = @_;
    return Developer::Dashboard::Web::App->new(
        actions => $actions, auth => $auth, config => $cfg,
        pages => $store, prompt => $prompt, runtime => $runtime,
        resolver => Developer::Dashboard::PageResolver->new(
            actions => $actions, config => $cfg, pages => $store, paths => $paths ),
        sessions => $sessions,
    );
}
my $app = _app($config);

# _req($app, %request)
# Sends one request through the web app and consumes streamed bodies.
# Input: web app object and normalized request arguments.
# Output: HTTP status and scalar response body.
sub _req {
    my ( $a, %args ) = @_;
    my $headers = $args{headers} || {};
    my $r = $a->handle( %args, remote_addr => '127.0.0.1',
        headers => { host => '127.0.0.1', %{$headers} } );
    my $body = $r->[2];
    if ( ref $body eq 'HASH' && ref $body->{stream} eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return ( $r->[0], defined $body ? $body : '' );
}

# _consume_response($response)
# Drains one direct backend handler response without passing through dispatch_request.
# Input: backend response array reference.
# Output: HTTP status and scalar response body.
sub _consume_response {
    my ($response) = @_;
    my $body = $response->[2];
    if ( ref $body eq 'HASH' && ref $body->{stream} eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return ( $response->[0], defined $body ? $body : '' );
}

# _count($name)
# Counts side-effect records written by a fixture command.
# Input: file name relative to the temporary test home.
# Output: number of recorded runs, or zero when the file is absent.
sub _count {
    my ($name) = @_;
    my $path = File::Spec->catfile( $home, $name );
    return 0 if !-e $path;
    open my $fh, '<:raw', $path or die "read $path: $!";
    local $/;
    my $bytes = <$fh>;
    close $fh;
    return scalar( () = ( $bytes // '' ) =~ /run/g );
}

# _wfile($path, $content, $mode)
# Creates a fixture file and optional executable mode.
# Input: path string, file content, and optional numeric mode.
# Output: undef after the file has been written and closed.
sub _wfile {
    my ( $path, $content, $mode ) = @_;
    make_path( ( File::Spec->splitpath($path) )[1] );
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh or die "close $path: $!";
    chmod( $mode, $path ) if defined $mode;
}

# _counter_code($name, $marker)
# Builds Perl source that records a run and prints a visible marker.
# Input: side-effect file name and output marker string.
# Output: Perl source string for the fixture command or code block.
sub _counter_code {
    my ( $name, $marker ) = @_;
    return "open my \$fh, '>>', \$ENV{HOME} . '/$name' or die \$!;\n"
      . "print {\$fh} \"run\\n\"; close \$fh;\nprint \"$marker\\n\";\n";
}

# Fixtures: a saved command action, a saved ajax handler,
# a skill ajax handler behind both its local and custom
# routes, and a plain page for the read controls.
# Command actions stand on config provider pages: saved
# instruction pages do not persist an actions list.
$config->save_global( { providers => [ {
    id => 'acted', title => 'Acted', body => 'acted body',
    actions => [ {
        id => 'go', kind => 'command',
        command => 'echo run >> action.runs; echo ACTION_RAN',
        cwd => $home,
    } ],
} ] } );
$store->save_page( Developer::Dashboard::PageDocument->new(
    id => 'welcome', title => 'Welcome',
    layout => { body => '<div>welcome body</div>' },
) );
$store->save_page( Developer::Dashboard::PageDocument->from_instruction(
    "TITLE: Configured\n:--------------------------------------------------------------------------------:\nBOOKMARK: configured\n:--------------------------------------------------------------------------------:\nHTML: saved\n:--------------------------------------------------------------------------------:\nCODE1: "
      . _counter_code( 'configured-page.runs', 'CONFIGURED_PAGE_RAN' ),
) );
_wfile( File::Spec->catfile( $paths->dashboards_root, 'ajax', 'probe.txt' ),
    _counter_code( 'ajax.runs', 'AJAX_RAN' ), 0700 );
_wfile( File::Spec->catfile( $paths->dashboards_root, 'ajax', 'token-data.txt' ),
    _counter_code( 'ajax-token-data.runs', 'AJAX_TOKEN_DATA_RAN' ), 0700 );

{
    my $skill = File::Spec->catdir( $paths->skills_root, 'route-skill' );
    _wfile( File::Spec->catfile( $skill, 'config', 'config.json' ),
        qq|{"skill_name":"route-skill"}\n|, 0644 );
    _wfile( File::Spec->catfile( $skill, 'dashboards', 'index' ),
        "TITLE: Skill Index\n:--------------------------------------------------------------------------------:\nBOOKMARK: index\n:--------------------------------------------------------------------------------:\nHTML:\nSkill Index\n",
        0644 );
    _wfile( File::Spec->catfile( $skill, 'dashboards', 'ajax', 'bar' ),
        _counter_code( 'skill.runs', 'SKILL_RAN' ), 0700 );
    _wfile( File::Spec->catfile( $skill, 'config', 'routes.json' ),
        qq|{ "/v1/route-skill/bar" : "/ajax/bar", "/v1/route-skill/page" : "/app/index" }\n|, 0644 );
}

my $page_token = $store->encode_page(
    Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: T\n:--------------------------------------------------------------------------------:\nHTML: transient\n:--------------------------------------------------------------------------------:\nCODE1: "
          . _counter_code( 'page-token.runs', 'PAGE_TOKEN_RAN' ) ) );
my $token = encode_payload( _counter_code( 'token.runs', 'TOKEN_RAN' ) );
my $page_token_encoded = uri_escape($page_token);
my $page_token_reencoded = uri_escape($page_token_encoded);
my $token_encoded = uri_escape($token);
my $token_reencoded = uri_escape($token_encoded);
my $sectionless_token = encode_payload('not an instruction with sections');
my $eval_template_token = $store->encode_page(
    Developer::Dashboard::PageDocument->new(
        id => 'template-token', title => 'Template token',
        layout => { body => 'prefix-[% eval("print qq{TEMPLATE_TOKEN_RAN};") %]-suffix' },
    ) );
my $atoken = $actions->encode_action_payload(
    page => Developer::Dashboard::PageDocument->new(
        id => 'transient', title => 'T', layout => { body => 't' } ),
    action => { id => 'where', kind => 'builtin', builtin => 'paths.list' },
    source => 'transient',
);

{
    local $Developer::Dashboard::Zipper::AJAX_CONTEXT = {
        source => 'saved', page_id => 'configured', allow_transient_urls => 1,
    };
    my $error = '';
    my ( $stdout, $stderr, $exit ) = capture {
        eval {
            Developer::Dashboard::Zipper::Ajax(
                jvar => 'window.tokenized546', code => 'print qq{unusable};' );
            1;
        } or $error = $@ || 'helper died without an error';
    };
    ok( $error =~ /file is required/i && $stdout eq '',
        'saved Ajax helper refuses to emit an endpoint the server will refuse' )
      or diag "error=$error exit=$exit stdout=$stdout stderr=$stderr";
}

# Each surface as one callable, so the normal control and
# the read-only attempt are the identical request.
my @surfaces = (
    [ 'page action', 'action.runs', sub {
        _req( $_[0], path => '/app/acted/action/go', method => 'POST', body => '' ) } ],
    [ 'saved ajax file', 'ajax.runs', sub {
        _req( $_[0], path => '/ajax/probe.txt', query => 'type=text' ) } ],
    [ 'skill ajax route', 'skill.runs', sub {
        _req( $_[0], path => '/ajax/route-skill/bar' ) } ],
    [ 'custom skill ajax route', 'skill.runs', sub {
        _req( $_[0], path => '/v1/route-skill/bar' ) } ],
);

{
    my $before = _count('ajax-token-data.runs');
    my ( $status, $body ) = _req( $app, path => '/ajax/token-data.txt',
        query => 'type=text&token=ordinary-handler-data' );
    ok( $status == 200 && $body =~ /AJAX_TOKEN_DATA_RAN/
          && _count('ajax-token-data.runs') == $before + 1,
        'saved Ajax handler accepts an ordinary token data parameter' )
      or diag "status=$status body=$body count=" . _count('ajax-token-data.runs')
      . " before=$before";
    $before = _count('ajax-token-data.runs');
    ( $status, $body ) = _req( $app, path => '/ajax',
        query => 'file=token-data.txt&type=text&token=ordinary-handler-data' );
    ok( $status == 200 && $body =~ /AJAX_TOKEN_DATA_RAN/
          && _count('ajax-token-data.runs') == $before + 1,
        'bare /ajax saved-file selection treats token as ordinary handler data' )
      or diag "status=$status body=$body count=" . _count('ajax-token-data.runs')
      . " before=$before";
    my $before_code = _count('token.runs');
    $before = _count('ajax-token-data.runs');
    ( $status, $body ) = _req( $app, path => '/ajax',
        query => 'file=token-data.txt&type=text&token=' . uri_escape($token) );
    ok( $status == 200 && $body =~ /AJAX_TOKEN_DATA_RAN/
          && _count('ajax-token-data.runs') == $before + 1
          && _count('token.runs') == $before_code,
        'bare /ajax saved-file selection treats a token-shaped parameter as handler data, never transient CODE' )
      or diag "status=$status body=$body ajax_count=" . _count('ajax-token-data.runs')
      . " before=$before token_count=" . _count('token.runs') . " token_before=$before_code";
    $before = _count('skill.runs');
    ( $status, $body ) = _req( $app, path => '/ajax/route-skill/bar',
        query => 'token=ordinary-handler-data' );
    ok( $status == 200 && $body =~ /SKILL_RAN/ && _count('skill.runs') == $before + 1,
        'saved skill Ajax route accepts an ordinary token data parameter' )
      or diag "status=$status body=$body count=" . _count('skill.runs') . " before=$before";
}

for my $surface (@surfaces) {
    my ( $name, $counter, $call ) = @{$surface};
    my $before = _count($counter);
    my ( $code, $body ) = $call->($app);
    ok( $code == 200 && _count($counter) == $before + 1,
        "$name, control: normal mode executes and the side effect lands" )
      or diag "code=$code body=$body count=" . _count($counter);
}

{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $token_before = _count('token.runs');
    my ( $code, $body ) = _req( $app, path => '/ajax',
        query => 'type=text&token=' . uri_escape($token) );
    ok( $code == 403 && _count('token.runs') == $token_before,
        'legacy ajax token: normal mode refuses caller-supplied CODE before execution' )
      or diag "code=$code body=$body";
    $token_before = _count('token.runs');
    my ( $body_code, $body_response ) = _req( $app, path => '/ajax', method => 'POST',
        body => 'type=text&token=' . uri_escape($token),
        headers => { 'content-type' => 'application/x-www-form-urlencoded' } );
    ok( $body_code == 403 && _count('token.runs') == $token_before,
        'legacy ajax token in POST body: normal mode refuses before execution' )
      or diag "code=$body_code body=$body_response";
    my ( $acode, $abody ) = _req( $app, path => '/action', method => 'POST',
        query => 'atoken=' . uri_escape($atoken), body => '' );
    ok( $acode == 200 && $abody =~ /dashboards/,
        'transient action, control: normal mode runs the builtin action' )
      or diag "code=$acode body=$abody";
    my $page_token_before = _count('page-token.runs');
    my ( $pcode, $pbody ) = _req( $app, path => '/',
        query => 'mode=render&token=' . uri_escape($page_token) );
    ok( $pcode == 403 && _count('page-token.runs') == $page_token_before,
        'transient page token: normal mode refuses caller-supplied CODE before execution' )
      or diag "code=$pcode body=" . substr( $pbody, 0, 180 )
      . " count=" . _count('page-token.runs');
    $page_token_before = _count('page-token.runs');
    my ( $post_code, $post_body ) = _req( $app, path => '/', method => 'POST',
        body => 'mode=render&token=' . uri_escape($page_token),
        headers => { 'content-type' => 'application/x-www-form-urlencoded' } );
    ok( $post_code == 403 && _count('page-token.runs') == $page_token_before,
        'transient page token in POST body: normal mode refuses before execution' )
      or diag "code=$post_code body=" . substr( $post_body, 0, 180 )
      . " count=" . _count('page-token.runs');

    my ( $bad_mode_status, $bad_mode_body, $bad_mode_error );
    eval {
        ( $bad_mode_status, $bad_mode_body ) = _req(
            $app, path => '/', query => 'mode=invalid546&token=' . uri_escape($sectionless_token) );
        1;
    } or $bad_mode_error = $@ || 'request died without an error';
    ok( !$bad_mode_error
          && $bad_mode_status == 400 && $bad_mode_body eq "Invalid mode\n",
        'transient root validates mode before decoding a malformed token' )
      or diag "error=" . ( $bad_mode_error || '' )
      . " status=" . ( $bad_mode_status // 'undef' )
      . " body=" . ( $bad_mode_body // '' );
    my ( $empty_status, $empty_body, $empty_error );
    eval {
        ( $empty_status, $empty_body ) = _req(
            $app, path => '/', query => 'mode=render&token=' . uri_escape($sectionless_token) );
        1;
    } or $empty_error = $@ || 'request died without an error';
    ok( !$empty_error && $empty_status == 400
          && $empty_body eq "Invalid instruction: no sections, nothing was saved\n",
        'sectionless transient token returns a client refusal without parser diagnostics' )
      or diag "error=" . ( $empty_error || '' ) . " status=" . ( $empty_status // 'undef' )
      . " body=" . ( $empty_body // '' );

    my ( $template_status, $template_body ) = _req(
        $app, path => '/', query => 'mode=render&token=' . uri_escape($eval_template_token) );
    ok( $template_status == 403 && $template_body !~ /TEMPLATE_TOKEN_RAN/,
        'normal mode refuses caller-supplied transient template Perl without CODE blocks' )
      or diag "status=$template_status body=$template_body";
    my ( $template_post_status, $template_post_body ) = _req(
        $app, path => '/', method => 'POST',
        body => 'mode=render&token=' . uri_escape($eval_template_token) );
    ok( $template_post_status == 403 && $template_post_body !~ /TEMPLATE_TOKEN_RAN/,
        'normal mode refuses transient template Perl supplied in a form body' )
      or diag "status=$template_post_status body=$template_post_body";
}

# The route parser accepts one or two URL-encoding layers. Refusal must happen
# before either token reaches its decoder in both normal and read-only modes.
my $ro_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $ro = _app($ro_config);
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    for my $mode ( [ normal => $app, 0 ], [ read_only => $ro, 1 ] ) {
        my ( $name, $target, $readonly ) = @{$mode};
        $config->save_global_web_settings( no_editor => $readonly ? 1 : 0 );
        for my $token_case (
            [ root => '/', 'page-token.runs', $page_token_encoded, $page_token_reencoded ],
            [ ajax => '/ajax', 'token.runs', $token_encoded, $token_reencoded ],
          )
        {
            my ( $surface, $path, $counter, $encoded, $reencoded ) = @{$token_case};
            for my $shape ( [ query => 0 ], [ body => 1 ] ) {
                my ( $location, $in_body ) = @{$shape};
                for my $encoding ( [ encoded => $encoded ], [ reencoded => $reencoded ] ) {
                    my ( $encoding_name, $value ) = @{$encoding};
                    my $before = _count($counter);
                    my $params = $surface eq 'root' ? 'mode=render&token=' : 'type=text&token=';
                    my %request = ( path => $path, method => $in_body ? 'POST' : 'GET' );
                    if ($in_body) {
                        $request{body} = $params . $value;
                        $request{headers} = { 'content-type' => 'application/x-www-form-urlencoded' };
                    }
                    else {
                        $request{query} = $params . $value;
                    }
                    my ( $code, $body, $request_error );
                    eval { ( $code, $body ) = _req( $target, %request ); 1 }
                      or $request_error = $@ || 'request died without an error';
                    my $body_text = defined $body ? $body : '';
                    my $refusal = $readonly
                      ? $body_text =~ /read-only no-editor/i
                      : $body_text =~ /Caller-supplied CODE tokens are disabled/i;
                    ok( !$request_error && $code == 403 && $refusal
                          && _count($counter) == $before,
                        "$name $surface $location $encoding_name token is refused before execution" )
                      or diag "error=" . ( $request_error || '' )
                      . " code=" . ( $code // 'undef' ) . " body=" . substr( $body_text, 0, 180 )
                      . " count=" . _count($counter) . " before=$before";
                }
            }
        }
    }
}
$config->save_global_web_settings( no_editor => 0 );
my $page_loader = \&Developer::Dashboard::PageStore::load_transient_page;
my $transient_loads = 0;
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    local *Developer::Dashboard::PageStore::load_transient_page = sub {
        $transient_loads++;
        return $page_loader->(@_);
    };
    my ( $normal_token_status, $normal_token_body ) = _req(
        $app, path => '/', query => 'mode=render&token=' . $page_token_encoded );
    ok( $normal_token_status == 403 && $normal_token_body =~ /Caller-supplied CODE tokens are disabled/i
          && $transient_loads == 0,
        'normal root CODE token is refused before PageStore loads it' )
      or diag "status=$normal_token_status body=$normal_token_body loads=$transient_loads";
    $config->save_global_web_settings( no_editor => 1 );
    my ( $readonly_token_status, $readonly_token_body ) = _req(
        $ro, path => '/', query => 'mode=render&token=' . $page_token_encoded );
    ok( $readonly_token_status == 403 && $readonly_token_body =~ /read-only no-editor/i
          && $transient_loads == 0,
        'read-only root CODE token is refused before PageStore loads it' )
      or diag "status=$readonly_token_status body=$readonly_token_body loads=$transient_loads";
}
$config->save_global_web_settings( no_editor => 0 );
is( ( _req( $app, path => '/ajax/singleton/stop', query => 'singleton=PROBE' ) )[0],
    204, 'singleton stop, control: normal mode returns no content' );

# Read-only: the identical requests, refused loudly with
# the standing no-editor response and no new side effect.
$config->save_global_web_settings( no_editor => 1 );
{
    my $before_ajax = _count('ajax.runs');
    my ( $ajax_status, $ajax_body ) = _consume_response(
        $ro->legacy_ajax_response( query => 'file=probe.txt&type=text', headers => {} ) );
    ok( $ajax_status == 403 && $ajax_body =~ /read-only no-editor/i
          && _count('ajax.runs') == $before_ajax,
        'production /ajax handler checks read-only policy before saved-handler execution' )
      or diag "status=$ajax_status body=$ajax_body count=" . _count('ajax.runs')
      . " before=$before_ajax";

    my $before_file = _count('ajax.runs');
    my ( $file_status, $file_body ) = _consume_response(
        $ro->legacy_ajax_file_response( ajax_file => 'probe.txt', query => 'type=text', headers => {} ) );
    ok( $file_status == 403 && $file_body =~ /read-only no-editor/i
          && _count('ajax.runs') == $before_file,
        'production /ajax/<file> handler checks read-only policy before execution' )
      or diag "status=$file_status body=$file_body count=" . _count('ajax.runs')
      . " before=$before_file";

    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my ( $action_status, $action_body ) = _consume_response(
        $ro->transient_action_response( path => '/action', method => 'POST',
            query => 'atoken=' . uri_escape($atoken), body => '', headers => {} ) );
    ok( $action_status == 403 && $action_body =~ /read-only no-editor/i,
        'production POST /action checks read-only policy before transient action decoding' )
      or diag "status=$action_status body=$action_body";

    my $stop_calls = 0;
    local *Developer::Dashboard::PageRuntime::_kill_saved_ajax_singleton = sub {
        $stop_calls++;
        return 1;
    };
    my ( $stop_status, $stop_body ) = _consume_response(
        $ro->ajax_singleton_stop_response( query => 'singleton=PROBE', headers => {} ) );
    ok( $stop_status == 403 && $stop_body =~ /read-only no-editor/i && $stop_calls == 0,
        'production singleton stop refuses before worker cleanup in read-only mode' )
      or diag "status=$stop_status body=$stop_body stop_calls=$stop_calls";
}
for my $surface (@surfaces) {
    my ( $name, $counter, $call ) = @{$surface};
    my $before = _count($counter);
    my ( $code, $body ) = $call->($ro);
    ok( $code == 403 && $body =~ /read-only no-editor/i
          && _count($counter) == $before,
        "$name: read-only refuses by name and nothing executes" )
      or diag "code=$code body=$body count=" . _count($counter) . " before=$before";
}
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $token_before = _count('token.runs');
    my ( $code, $body ) = _req( $ro, path => '/ajax',
        query => 'type=text&token=' . uri_escape($token) );
    ok( $code == 403 && $body =~ /read-only no-editor/i
          && _count('token.runs') == $token_before,
        'legacy ajax token: read-only refuses by name and nothing executes' )
      or diag "code=$code body=$body count=" . _count('token.runs');
    my ( $acode, $abody ) = _req( $ro, path => '/action', method => 'POST',
        query => 'atoken=' . uri_escape($atoken), body => '' );
    ok( $acode == 403 && $abody =~ /read-only no-editor/i,
        'transient action: read-only refuses by name' )
      or diag "code=$acode body=$abody";
    # A transient page token is user-supplied code, not a
    # configured page: rendering it in read-only would run
    # whatever the caller encoded.
    my $page_token_before = _count('page-token.runs');
    my ( $pcode, $pbody ) = _req( $ro, path => '/',
        query => 'mode=render&token=' . uri_escape($page_token) );
    ok( $pcode == 403 && $pbody =~ /read-only no-editor/i
          && _count('page-token.runs') == $page_token_before,
        'transient page token: read-only refuses by name and nothing executes' )
      or diag "code=$pcode body=" . substr( $pbody, 0, 180 )
      . " count=" . _count('page-token.runs');
    $page_token_before = _count('page-token.runs');
    my ( $post_code, $post_body ) = _req( $ro, path => '/', method => 'POST',
        body => 'mode=render&token=' . uri_escape($page_token),
        headers => { 'content-type' => 'application/x-www-form-urlencoded' } );
    ok( $post_code == 403 && $post_body =~ /read-only no-editor/i
          && _count('page-token.runs') == $page_token_before,
        'transient page token in POST body: read-only refuses before execution' )
      or diag "code=$post_code body=" . substr( $post_body, 0, 180 )
      . " count=" . _count('page-token.runs');
    my ( $template_status, $template_body ) = _req(
        $ro, path => '/', query => 'mode=render&token=' . uri_escape($eval_template_token) );
    ok( $template_status == 403 && $template_body =~ /read-only no-editor/i
          && $template_body !~ /TEMPLATE_TOKEN_RAN/,
        'read-only refuses caller-supplied transient template Perl without CODE blocks' )
      or diag "status=$template_status body=$template_body";
    my ( $template_post_status, $template_post_body ) = _req(
        $ro, path => '/', method => 'POST',
        body => 'mode=render&token=' . uri_escape($eval_template_token) );
    ok( $template_post_status == 403 && $template_post_body =~ /read-only no-editor/i
          && $template_post_body !~ /TEMPLATE_TOKEN_RAN/,
        'read-only refuses transient template Perl supplied in a form body' )
      or diag "status=$template_post_status body=$template_post_body";
}
{
    my ( $code, $body ) =
      _req( $ro, path => '/ajax/singleton/stop', query => 'singleton=PROBE' );
    ok( $code == 403 && $body =~ /read-only no-editor/i,
        'singleton stop: read-only refuses the mutating stop by name' )
      or diag "code=$code body=$body";
}

# Reads stay reads.
is( ( _req( $ro, path => '/login' ) )[0], 302,
    'read-only keeps the login route available' );
is( ( _req( $ro, path => '/logout' ) )[0], 302,
    'read-only keeps the logout route available' );
is( ( _req( $ro, path => '/system/status' ) )[0], 200,
    'read-only keeps the status read' );
is( ( _req( $ro, path => '/app/welcome' ) )[0], 200,
    'read-only keeps page rendering' );
my ( $saved_code, $saved_body ) = _req( $ro, path => '/app/configured' );
ok( $saved_code == 200 && $saved_body =~ /saved/
      && _count('configured-page.runs') == 1,
    'read-only preserves configured saved-page CODE rendering' )
  or diag "code=$saved_code body=$saved_body count=" . _count('configured-page.runs');
is( ( _req( $ro, path => '/js/jquery.js' ) )[0], 200,
    'read-only keeps static assets' );
my ( $skill_page_status, $skill_page_body ) = _req( $ro, path => '/skill/route-skill/index' );
ok( $skill_page_status == 200 && $skill_page_body =~ /Skill Index/,
    'read-only keeps configured skill-page rendering available' )
  or diag "status=$skill_page_status body=$skill_page_body";
my ( $custom_page_status, $custom_page_body ) = _req( $ro, path => '/v1/route-skill/page' );
ok( $custom_page_status == 200 && $custom_page_body =~ /Skill Index/,
    'read-only keeps the custom app page alias available' )
  or diag "status=$custom_page_status body=$custom_page_body";

# WebSocket subscriptions and input follow the live no_editor setting.
# A refused subscription holds nothing, so the send verb has no command to reach.
SKIP: {
    skip 'this perl is built without interpreter threads', 13
      if !$Config::Config{useithreads};
    require Developer::Dashboard::WebSocket;
    my $cli = File::Spec->catdir( $paths->skill_root('wsfixture'), 'cli' );
    _wfile( File::Spec->catfile( $cli, 'probe' ),
        "#!$^X\nuse strict; use warnings;\n\$| = 1;\n"
          . _counter_code( 'ws.runs', 'WS_RAN' )
          . "select( undef, undef, undef, 10 );\n",
        0755 );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $session = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    my $cookie = 'dashboard_session=' . $session->{session_id};

    my $subscribe = sub {
        my ( $no_editor, $frame ) = @_;
        $frame ||= 'ws:cmd:demo:wsfixture.probe';
        my $port = Local::WebSocketProbe::free_port();
        my $cfg = Developer::Dashboard::Config->new( files => $files, paths => $paths );
        $cfg->save_global_web_settings(
            host => '127.0.0.1', websocket_port => $port, no_editor => $no_editor );
        my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 );
        $server->start;
        my ( $sock, undef ) =
          Local::WebSocketProbe::ws_handshake( $port, cookie => $cookie );
        my @frames;
        if ($sock) {
            Local::WebSocketProbe::ws_send_text( $sock, $frame );
            @frames = Local::WebSocketProbe::ws_collect_text( $sock, 4 );
            close $sock;
        }
        eval { $server->stop };
        return join "\n", @frames;
    };

    my $normal = $subscribe->(0);
    ok( $normal =~ /WS_RAN/ && _count('ws.runs') == 1,
        'socket command, control: normal mode runs the command' )
      or diag "frames=$normal count=" . _count('ws.runs');
    my $refused = $subscribe->(1);
    ok( $refused =~ /read-only|no-editor/i && _count('ws.runs') == 1,
        'socket command: read-only refuses by name and nothing executes' )
      or diag "frames=$refused count=" . _count('ws.runs');
    # The short form names the same command without a
    # subscription name; a gate keyed only on the colon
    # form would let it straight through.
    my $before_short = _count('ws.runs');
    my $short = $subscribe->( 0, 'ws:cmd@wsfixture.probe' );
    ok( $short =~ /WS_RAN/ && _count('ws.runs') == $before_short + 1,
        'socket short form, control: normal mode runs the command' )
      or diag "frames=$short count=" . _count('ws.runs') . " before=$before_short";
    my $before_ro_short = _count('ws.runs');
    my $ro_short = $subscribe->( 1, 'ws:cmd@wsfixture.probe' );
    ok( $ro_short =~ /read-only|no-editor/i
          && _count('ws.runs') == $before_ro_short,
        'socket short form: read-only refuses by name and nothing executes' )
      or diag "frames=$ro_short count=" . _count('ws.runs') . " before=$before_ro_short";
    my $collectors_read = $subscribe->( 1, 'ws:collectors' );
    ok( $collectors_read =~ /"identity"\s*:\s*"ws:collectors"/
          && $collectors_read !~ /Subscription refused: dashboard is running in read-only/i,
        'read-only keeps the all-collectors status stream available' )
      or diag "frames=$collectors_read";
    my $internal_status_read = $subscribe->( 1, 'ws:cmd@d2.ws.status' );
    ok( $internal_status_read =~ /"identity"\s*:\s*"ws:cmd\@d2\.ws\.status"/
          && $internal_status_read !~ /Subscription refused: dashboard is running in read-only/i,
        'read-only keeps the internal WebSocket status stream available' )
      or diag "frames=$internal_status_read";
    my $before_spaced = _count('ws.runs');
    my $spaced = $subscribe->( 1, 'ws:cmd:spaced name:wsfixture.probe?one two' );
    ok( $spaced =~ /"identity"\s*:\s*"ws:cmd:spaced name:wsfixture\.probe\?one two"/
          && $spaced =~ /read-only|no-editor/i && _count('ws.runs') == $before_spaced,
        'socket refusal with spaced subscription arguments keeps the exact addressed identity' )
      or diag "frames=$spaced count=" . _count('ws.runs') . " before=$before_spaced";

    _wfile( File::Spec->catfile( $cli, 'eater' ),
        "#!$^X\nuse strict; use warnings;\n\$| = 1;\n"
          . "print \"EATER_RAN\\n\";\n"
          . "while ( my \$line = <STDIN> ) { chomp \$line;"
          . " open my \$fh, '>>', \$ENV{HOME} . '/ws-stdin.runs' or die \$!;"
          . " print {\$fh} \"run\\n\"; close \$fh;"
          . " print \"ATE:\$line\\n\" }\n",
        0755 );
    my $eport = Local::WebSocketProbe::free_port();
    my $ecfg = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    $ecfg->save_global_web_settings(
        host => '127.0.0.1', websocket_port => $eport, no_editor => 0 );
    my $eserver = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 5 );
    $eserver->start;
    my ( $esock, undef ) = Local::WebSocketProbe::ws_handshake( $eport, cookie => $cookie );
    my ( $eheld, $eanswer, $erefused ) = ( '', '', '' );
    if ($esock) {
        Local::WebSocketProbe::ws_send_text( $esock, 'ws:cmd:eat:wsfixture.eater' );
        $eheld = join "\n", Local::WebSocketProbe::ws_collect_text( $esock, 3 );
        Local::WebSocketProbe::ws_send_text( $esock,
            'send ws:cmd:eat:wsfixture.eater hello546' );
        $eanswer = join "\n", Local::WebSocketProbe::ws_collect_text( $esock, 3 );
        $ecfg->save_global_web_settings(
            host => '127.0.0.1', websocket_port => $eport, no_editor => 1 );
        Local::WebSocketProbe::ws_send_text( $esock,
            'send ws:cmd:eat:wsfixture.eater again546' );
        $erefused = join "\n", Local::WebSocketProbe::ws_collect_text( $esock, 3 );
        close $esock;
    }
    eval { $eserver->stop };
    ok( $eheld =~ /EATER_RAN/, 'socket send, premise: the stdin reader is held and running' )
      or diag "frames=$eheld";
    ok( $eanswer =~ /ATE:hello546/ && $eanswer =~ /\"identity\"\s*:/,
        'socket send, control: normal input reaches stdin and is addressed' )
      or diag "frames=$eanswer";
    ok( $erefused =~ /read-only|no-editor/i && $erefused !~ /ATE:again546/
          && _count('ws-stdin.runs') == 1,
        'socket send: a live no-editor change refuses input without a second side effect' )
      or diag "frames=$erefused count=" . _count('ws-stdin.runs');

    _wfile( File::Spec->catfile( $cli, 'ticker' ),
        "#!$^X\nuse strict; use warnings;\n\$| = 1;\n"
          . _counter_code( 'ticker.runs', 'TICKER_RAN' )
          . "for ( 1 .. 75 ) { print \"TICK\\n\"; select( undef, undef, undef, 0.2 ) }\n",
        0755 );
    my $aport = Local::WebSocketProbe::free_port();
    my $acfg = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    $acfg->save_global_web_settings(
        host => '127.0.0.1', websocket_port => $aport, no_editor => 0 );
    my $aserver = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 5 );
    $aserver->start;
    my $ask = sub {
        my ($frame) = @_;
        my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $aport, cookie => $cookie );
        return '' if !$sock;
        Local::WebSocketProbe::ws_send_text( $sock, $frame );
        my @got = Local::WebSocketProbe::ws_collect_text( $sock, 2 );
        close $sock;
        return join "\n", @got;
    };
    my $standing = $ask->('ws:cmd:standing:wsfixture.ticker');
    my $joined = $ask->('ws:attach:standing:wsfixture.ticker');
    ok( $standing =~ /TICK/, 'socket attach, premise: the named run stands and is running' )
      or diag "frames=$standing";
    ok( $joined =~ /TICK/ && $joined !~ /refused/i,
        'socket attach, control: normal mode joins the standing run' )
      or diag "frames=$joined";
    $acfg->save_global_web_settings(
        host => '127.0.0.1', websocket_port => $aport, no_editor => 1 );
    my $before_attach = _count('ticker.runs');
    my $denied = $ask->('ws:attach:standing:wsfixture.ticker');
    eval { $aserver->stop };
    ok( $denied =~ /read-only|no-editor/i && $denied !~ /no standing run/i
          && $denied !~ /\bTICK\b/ && _count('ticker.runs') == $before_attach,
        'socket attach: live no-editor change refuses an existing run by policy' )
      or diag "frames=$denied count=" . _count('ticker.runs') . " before=$before_attach";
}

{
    require Developer::Dashboard::Web::DancerApp;
    my $guard_backend = bless { auth_calls => 0 }, 'Local::Issue546::GuardApp';
    my $previous_backend_app = $Developer::Dashboard::Web::DancerApp::BACKEND_APP;
    local $Developer::Dashboard::Web::DancerApp::BACKEND_APP = { app => $guard_backend };
    local *Developer::Dashboard::Web::DancerApp::_request_args = sub {
        return { path => '/skill/api/check', method => 'POST', headers => {} };
    };
    my $route = bless { matches => 1 }, 'Local::Issue546::Route';
    my $context = Local::Issue546::Context->new;
    Developer::Dashboard::Web::DancerApp::_authorize_skill_dashboard_routes(
        [$route], $context );
    ok( $context->{halted} && $context->{response}{status} == 403
          && $context->{response}{content} =~ /read-only no-editor/i
          && $guard_backend->{auth_calls} == 0,
        'registered skill API route: read-only refuses the selected route before its handler' )
      or diag "halted=" . ( $context->{halted} || 0 )
      . " status=" . ( $context->{response}{status} // 'undef' )
      . " auth_calls=$guard_backend->{auth_calls}";

    my $unmatched = Local::Issue546::Context->new;
    Developer::Dashboard::Web::DancerApp::_authorize_skill_dashboard_routes(
        [ bless( { matches => 0 }, 'Local::Issue546::Route' ) ], $unmatched );
    ok( !$unmatched->{halted} && !defined $unmatched->{response}{status},
        'registered skill API guard leaves an unmatched built-in route alone' );
}

package Local::Issue546::Route;

# method() and match($request) expose a selected method and match result to the hook pin.
sub method { return 'post' }
sub match  { return $_[0]{matches} }

package Local::Issue546::Request;

# method() reports the fake request method used by the route selector.
sub method { return 'POST' }

package Local::Issue546::Response;

# These response methods retain values assigned by the Dancer hook for assertions.
sub status      { $_[0]{status} = $_[1]; return }
sub content_type { $_[0]{content_type} = $_[1]; return }
sub content      { $_[0]{content} = $_[1]; return }
sub push_header  { $_[0]{headers}{ $_[1] } = $_[2]; return }

package Local::Issue546::Context;

# new() makes a fake Dancer context; request(), response(), and halt() expose its state.
sub new { return bless { request => bless( {}, 'Local::Issue546::Request' ), response => bless( {}, 'Local::Issue546::Response' ) }, $_[0] }
sub request { return $_[0]{request} }
sub response { return $_[0]{response} }
sub halt { $_[0]{halted} = 1; return }

package Local::Issue546::GuardApp;

# These methods model the read-only gate and record whether normal authorization ran.
sub _editor_disabled { return 1 }
sub _no_editor_shell_or_standing {
    return [ 403, 'text/plain; charset=utf-8', "Dashboard serve is running in read-only no-editor mode.\n" ];
}
sub authorize_request { $_[0]{auth_calls}++; return }

package main;

done_testing();

__END__

=head1 NAME

t/1175-issue546-readonly-gate.t - issue 546 read-only gate pins

=head1 PURPOSE

Pins the read-only no_editor gate over every user-triggered
executing or mutating surface: saved page actions, the
transient action route, refused caller CODE and template
tokens, legacy token ajax, saved ajax
files, the singleton stop, skill ajax and custom skill
ajax routes, registered skill routes, WebSocket command
subscriptions, attach, and send input. Each
surface first proves it executes in normal mode, with a
counter file or a unique answer as the side effect, and
then proves the identical request under no_editor is
refused by name with no new side effect. Status, configured-page rendering,
ordinary saved Ajax handler data, and static reads stay available.

=head1 WHY IT EXISTS

Investigation 537 case 73 found read-only was not
read-only: no_editor blocked the editor, source and save
shapes only, while action POSTs, code-executing ajax and
socket commands still ran, so a user given a read-only
dashboard could execute commands. Ryan ruled the scope:
user-triggered actions, ajax and socket commands are
gated; page rendering, which can execute configured
blocks, is unchanged and stands as a named residual.

=head1 WHEN TO USE

Run when changing the no_editor gate, web route dispatch,
ajax execution, action routing, skill routes or the
WebSocket subscription gate.

=head1 HOW TO USE

prove -Iblib/lib -Iblib/arch -Ilib t/1175-issue546-readonly-gate.t

=head1 WHAT USES IT

The issue 546 TDD cycle: Elif's pins, the visiting pin
attack, Yusuf's implementation, the hostile read and the
branch proof.

=head1 EXAMPLES

A saved command action appends its counter in normal mode.
Under no_editor the identical POST answers 403 with the
standing read-only no-editor sentence and the counter does
not move. Root and legacy Ajax tokens are exercised in
query and form body with one and two URL-encoding layers in
normal and read-only modes. Registered skill API routes are
refused before authorization or handler work starts, while
unmatched built-in routes pass through. WebSocket command,
attach, and input pins verify live setting changes; spaced
command arguments retain their exact refusal identity.
