use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Digest::SHA qw(sha256_hex);
use JSON::XS qw(decode_json);
use Test::More;
use URI::Escape qw(uri_escape);

use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );

use Developer::Dashboard::ActionRunner;
use Developer::Dashboard::Auth;
use Developer::Dashboard::Codec qw(encode_payload);
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::SkillDispatcher;
use Developer::Dashboard::Web::App;

package Local::Issue546CountingActions;

# run_page_action($self, %args)
# Records the invocation and returns a visible response for action route pins.
# Input: object and action arguments. Output: hash with response body.
sub run_page_action {
    my ( $self, %args ) = @_;
    $self->{calls}++;
    return { body => 'action-ran-546' };
}

# run_encoded_action($self, %args)
# Records an encoded action invocation for transient action route pins.
# Input: object and encoded action arguments. Output: hash with response body.
sub run_encoded_action {
    my ( $self, %args ) = @_;
    $self->{calls}++;
    return { body => 'encoded-action-ran-546' };
}

package Local::Issue546PageResolver;

# load_named_page($self, $id)
# Returns the prepared action fixture for route-gate tests.
# Input: resolver object and page id. Output: PageDocument object.
sub load_named_page { return $_[0]->{page}; }

package Local::Issue546SingletonRuntime;

# _normalize_saved_ajax_singleton($self, $name)
# Returns the fixture singleton name used by the stop-route pin.
# Input: runtime object and requested name. Output: normalized name string.
sub _normalize_saved_ajax_singleton {
    my ( $self, $name ) = @_;
    push @{ $self->{normalized} }, defined $name ? $name : '';
    return $name // '';
}

# _kill_saved_ajax_singleton($self, $name)
# Records a saved-Ajax singleton stop request.
# Input: runtime object and normalized name. Output: true for a successful stop.
sub _kill_saved_ajax_singleton {
    my ( $self, $name ) = @_;
    push @{ $self->{stops} }, $name;
    return 1;
}

package main;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
chdir $home or die "chdir $home: $!";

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
    actions => $actions, auth => $auth, config => $config,
    pages => $store, prompt => $prompt, runtime => $runtime,
    sessions => $sessions,
);

sub _write_file {
    my ( $path, $bytes, $mode ) = @_;
    make_path( ( File::Spec->splitpath($path) )[1] );
    open my $fh, '>:raw', $path or die "write $path: $!";
    print {$fh} $bytes or die "print $path: $!";
    close $fh or die "close $path: $!";
    chmod $mode, $path if defined $mode;
    return 1;
}

sub _counter_code {
    my ( $file, $marker ) = @_;
    return "open my \$fh, '>>', \$ENV{HOME} . '/$file' or die \$!;\n"
      . "print {\$fh} \"run\\n\"; close \$fh; print \"$marker\\n\";\n";
}

sub _count {
    my ($name) = @_;
    my $path = File::Spec->catfile( $home, $name );
    return 0 if !-f $path;
    open my $fh, '<:raw', $path or die "read $path: $!";
    local $/;
    my $bytes = <$fh> // '';
    close $fh or die "close $path: $!";
    return scalar( () = $bytes =~ /run/g );
}

sub _request {
    my ( $method, $path, $query, $body ) = @_;
    my $res = $app->handle(
        method => $method, path => $path,
        query => $query // '', body => $body // '',
        remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' },
    );
    my $content = $res->[2];
    if ( ref($content) eq 'HASH' && ref( $content->{stream} ) eq 'CODE' ) {
        my $out = '';
        $content->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $content = $out;
    }
    return ( $res->[0], defined $content ? $content : '' );
}

my $code_payload = encode_payload( _counter_code( 'caller-token.runs', 'CALLER_TOKEN_RAN' ) );
my $page_payload = $store->encode_page( Developer::Dashboard::PageDocument->from_instruction(
    "TITLE: Caller\n:--------------------------------------------------------------------------------:\nHTML: caller token\n:--------------------------------------------------------------------------------:\nCODE1: "
      . _counter_code( 'caller-page.runs', 'CALLER_PAGE_RAN' ) ) );
my $safe_page_payload = $store->encode_page( Developer::Dashboard::PageDocument->from_instruction(
    "TITLE: Safe caller page\n:--------------------------------------------------------------------------------:\nHTML: safe-caller-page-546\n" ) );
my $template_page_payload = $store->encode_page( Developer::Dashboard::PageDocument->from_instruction(
    "TITLE: Template caller page\n:--------------------------------------------------------------------------------:\nHTML: [% PERL %] open my \$fh, '>>', \$ENV{HOME} . '/caller-template.runs' or die \$!; print {\$fh} \"run\\n\"; close \$fh; [% END %]\n" ) );

# Caller supplied CODE tokens must be refused before token code runs in either mode.
local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
for my $case (
    [ 'root query page token', 'GET', '/', 'mode=render&token=' . uri_escape($page_payload), '' ],
    [ 'root body page token', 'POST', '/', '', 'mode=render&token=' . uri_escape($page_payload) ],
    [ 'root source page token', 'GET', '/', 'mode=source&token=' . uri_escape($page_payload), '' ],
    [ 'legacy ajax query token', 'GET', '/ajax', 'type=text&token=' . uri_escape($code_payload), '' ],
    [ 'legacy ajax body token', 'POST', '/ajax', '', 'type=text&token=' . uri_escape($code_payload) ],
) {
    my ( $name, $method, $path, $query, $body ) = @{$case};
    for my $readonly ( 0, 1 ) {
        $config->save_global_web_settings( no_editor => $readonly );
        my $before = _count('caller-token.runs') + _count('caller-page.runs');
        my ( $status, $response ) = _request( $method, $path, $query, $body );
        ok( $status == 403 && $response =~ /transient|read-only no-editor/i
              && _count('caller-token.runs') + _count('caller-page.runs') == $before,
            "$name: mode=$readonly is refused before code execution" )
          or diag "status=$status response=$response";
    }
}
for my $case (
    [ 'root query re-encoded page token', 'GET', '/', 'mode=render&token=' . uri_escape( uri_escape($page_payload) ), '' ],
    [ 'root body re-encoded page token', 'POST', '/', '', 'mode=render&token=' . uri_escape( uri_escape($page_payload) ) ],
) {
    my ( $name, $method, $path, $query, $body ) = @{$case};
    my $before = _count('caller-token.runs') + _count('caller-page.runs');
    my ( $status ) = _request( $method, $path, $query, $body );
    ok( $status >= 400
          && _count('caller-token.runs') + _count('caller-page.runs') == $before,
        "$name is refused before code execution" )
      or diag "status=$status";
}
$config->save_global_web_settings( no_editor => 1 );
my ( $safe_status, $safe_body ) = _request(
    'GET', '/', 'mode=render&token=' . uri_escape($safe_page_payload), '' );
ok( $safe_status == 200 && $safe_body =~ /safe-caller-page-546/,
    'read-only mode preserves rendering of a caller token with no CODE' );
for my $readonly ( 0, 1 ) {
    $config->save_global_web_settings( no_editor => $readonly );
    my $before = _count('caller-template.runs');
    my ( $status ) = _request(
        'GET', '/', 'mode=render&token=' . uri_escape($template_page_payload), '' );
    ok( $status == 403 && _count('caller-template.runs') == $before,
        "caller template token is refused before TT evaluation in mode=$readonly" )
      or diag "status=$status runs=" . _count('caller-template.runs');
}

{
my $action_page = Developer::Dashboard::PageDocument->new(
    id => 'action546', title => 'Action', layout => { body => 'action546' },
    actions => [ { id => 'run', kind => 'builtin', builtin => 'page.state' } ],
);
$store->save_page($action_page);
my $encoded_action_token = $actions->encode_action_payload(
    page => $action_page, action => $action_page->as_hash->{actions}[0], source => 'saved' );
my $action_probe = bless { calls => 0 }, 'Local::Issue546CountingActions';
local $app->{actions} = $action_probe;
local $app->{resolver} = bless { page => $action_page }, 'Local::Issue546PageResolver';
$config->save_global_web_settings( no_editor => 0 );
my ( $saved_action_status, $saved_action_body ) = _request(
    'POST', '/app/action546/action/run', '', '' );
ok( $saved_action_status == 200 && $saved_action_body =~ /action-ran-546/
      && $action_probe->{calls} == 1,
    'normal mode runs a saved page action' )
  or diag "status=$saved_action_status body=$saved_action_body calls=$action_probe->{calls}";
$config->save_global_web_settings( no_editor => 1 );
my ( $readonly_action_status ) = _request( 'POST', '/app/action546/action/run', '', '' );
my ( $readonly_token_action_status ) = _request(
    'POST', '/action', 'atoken=' . uri_escape($encoded_action_token), '' );
ok( $readonly_action_status == 403 && $readonly_token_action_status == 403
      && $action_probe->{calls} == 1,
    'read-only mode refuses saved and transient action POSTs before execution' )
  or diag "saved=$readonly_action_status transient=$readonly_token_action_status calls=$action_probe->{calls}";
$config->save_global_web_settings( no_editor => 0 );
my ( $caller_token_action_status ) = _request(
    'POST', '/action', 'token=' . uri_escape($page_payload) . '&id=run', '' );
ok( $caller_token_action_status == 403 && _count('caller-page.runs') == 0,
    'normal mode classifies caller CODE token on /action before action lookup' )
  or diag "status=$caller_token_action_status runs=" . _count('caller-page.runs');
}

# Read-only mode must refuse the singleton stop mutation while preserving its normal control.
{
    my $stop_runtime = bless { stops => [] }, 'Local::Issue546SingletonRuntime';
    local $app->{runtime} = $stop_runtime;
    $config->save_global_web_settings( no_editor => 0 );
    my ( $normal_stop_status ) = _request( 'POST', '/ajax/singleton/stop', 'singleton=issue546-worker', '' );
    is( $normal_stop_status, 204, 'normal mode keeps the saved-Ajax singleton stop route' );
    is( scalar @{ $stop_runtime->{stops} }, 1, 'normal singleton stop reaches the runtime' );
    $config->save_global_web_settings( no_editor => 1 );
    my ( $readonly_stop_status, $readonly_stop_body ) = _request(
        'POST', '/ajax/singleton/stop', 'singleton=issue546-worker', '' );
    ok( $readonly_stop_status == 403 && $readonly_stop_body =~ /read-only no-editor/i
          && @{ $stop_runtime->{stops} } == 1,
        'read-only mode refuses singleton stop before mutating the worker' )
      or diag "status=$readonly_stop_status body=$readonly_stop_body stops=" . scalar @{ $stop_runtime->{stops} } . ' normalized=' . join( ',', @{ $stop_runtime->{normalized} || [] } ) . ' runtime=' . ref( $app->{runtime} );
}

# Registered API AJAX routes are execution surfaces and follow the same read-only gate.
{
    $config->save_writable_api_registry( {
        issue546client => { secret => sha256_hex('issue546-secret'), ajax => ['/ajax/issue546-api.pl'] },
    } );
    _write_file( File::Spec->catfile(
        $paths->runtime_root, 'dashboards', 'ajax', 'issue546-api.pl' ),
        "print 'api fixture';\n", 0644 );
    my $api_calls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::Web::App::_run_ajax_stream = sub {
        $api_calls++;
        my ( $self, %args ) = @_;
        return $args{writer}->('api-ran-546');
    };
    my $api_request = sub {
        return $app->handle(
            method => 'GET', path => '/ajax/issue546-api.pl', query => '', body => '',
            remote_addr => '203.0.113.54',
            headers => {
                host => 'issue546.example.test',
                'x-dd-api-key' => 'issue546client',
                'x-dd-api-secret' => 'issue546-secret',
            },
        );
    };
    $config->save_global_web_settings( no_editor => 0 );
    my $normal_api = $api_request->();
    is( $normal_api->[0], 200, 'normal mode preserves registered API AJAX execution' );
    if ( ref( $normal_api->[2] ) eq 'HASH' && ref( $normal_api->[2]{stream} ) eq 'CODE' ) {
        $normal_api->[2]{stream}->( sub {1} );
    }
    $config->save_global_web_settings( no_editor => 1 );
    my $readonly_api = $api_request->();
    ok( $readonly_api->[0] == 403 && $readonly_api->[2] =~ /read-only no-editor/i
          && $api_calls == 1,
        'read-only mode refuses registered API AJAX execution before its handler' )
      or diag "status=$readonly_api->[0] calls=$api_calls";
}

{
    $config->save_global_web_settings( no_editor => 0 );
    my $failing_ajax_path = File::Spec->catfile(
        $paths->runtime_root, 'dashboards', 'ajax', 'issue546-failure.pl' );
    _write_file( $failing_ajax_path, "die 'configured ajax failure';\n", 0700 );
    my $response;
    my $committed_status;
    my $streamed_error = '';
    {
        no warnings 'redefine';
        local *Developer::Dashboard::Web::App::_run_ajax_stream = sub {
            my ( $self, %args ) = @_;
            $args{begin}->(500);
            $args{writer}->("configured ajax failure\n");
        };
        $response = $app->_legacy_ajax_response(
            params => { file => 'issue546-failure.pl', type => 'text' },
            saved_ajax_path => $failing_ajax_path,
        );
        $response->[2]{stream}->(
            sub { $streamed_error .= $_[0] if defined $_[0] },
            sub { $committed_status = $_[0]; return 1 },
        );
    }
    ok( $response->[0] == 200
          && $response->[2]{deferred_status}
          && $committed_status == 500
          && $streamed_error =~ /configured ajax failure/,
        'configured Ajax failure publishes its deferred 500 through the stream status callback' )
      or diag 'initial=' . $response->[0]
          . ' committed=' . ( defined $committed_status ? $committed_status : 'none' )
          . ' output=' . $streamed_error;
}

# Skill routes keep safe page reads, but refuse a code-bearing route before its code runs.
{
    my $skill_root = File::Spec->catdir( $paths->skills_root, 'issue546-skill' );
    my $skill_dashboards = File::Spec->catdir( $skill_root, 'dashboards' );
    my $skill_config = File::Spec->catdir( $skill_root, 'config' );
    _write_file( File::Spec->catfile( $skill_config, 'config.json' ),
        qq|{"skill_name":"issue546-skill"}\n|, 0644 );
    _write_file( File::Spec->catfile( $skill_dashboards, 'run' ),
        "TITLE: Skill run\n:--------------------------------------------------------------------------------:\nHTML: skill-run-546\n:--------------------------------------------------------------------------------:\nCODE1: "
          . _counter_code( 'skill-route.runs', 'SKILL_ROUTE_RAN' ), 0644 );
    _write_file( File::Spec->catfile( $skill_dashboards, 'safe' ),
        "TITLE: Safe skill page\n:--------------------------------------------------------------------------------:\nHTML: safe-skill546\n", 0644 );
    _write_file( File::Spec->catfile( $skill_dashboards, 'ajax', 'run.pl' ),
        "print 'skill ajax fixture';\n", 0644 );
    $config->save_global_web_settings( no_editor => 0 );
    my $before = _count('skill-route.runs');
    my ( $normal_skill_status, $normal_skill_body ) = _request( 'GET', '/skill/issue546-skill/run', '', '' );
    ok( $normal_skill_status == 200 && $normal_skill_body =~ /skill-run-546/
          && _count('skill-route.runs') == $before + 1,
        'normal mode renders a code-bearing skill route' );
    $config->save_global_web_settings( no_editor => 1 );
    my ( $readonly_skill_status, $readonly_skill_body ) = _request( 'GET', '/skill/issue546-skill/run', '', '' );
    ok( $readonly_skill_status == 403 && $readonly_skill_body =~ /read-only no-editor/i
          && _count('skill-route.runs') == $before + 1,
        'read-only mode refuses skill code before execution' )
      or diag "status=$readonly_skill_status runs=" . _count('skill-route.runs');
    my ( $safe_skill_status, $safe_skill_body ) = _request( 'GET', '/skill/issue546-skill/safe', '', '' );
    ok( $safe_skill_status == 200 && $safe_skill_body =~ /safe-skill546/,
        'read-only mode preserves safe skill page reads' )
      or diag "status=$safe_skill_status body=$safe_skill_body";
}

{
    my $custom_calls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::SkillDispatcher::resolve_custom_route_path = sub {
        return { skill_name => 'issue546-skill', kind => 'ajax', ajax_file => 'run.pl' };
    };
    local *Developer::Dashboard::Web::App::_run_ajax_stream = sub {
        $custom_calls++;
        my ( $self, %args ) = @_;
        return $args{writer}->('custom-ran-546');
    };
    $config->save_global_web_settings( no_editor => 0 );
    my ( $normal_custom_status ) = _request( 'GET', '/issue546-custom/run', '', '' );
    is( $normal_custom_status, 200, 'normal mode preserves custom skill AJAX routes' );
    $config->save_global_web_settings( no_editor => 1 );
    my ( $readonly_custom_status, $readonly_custom_body ) = _request( 'GET', '/issue546-custom/run', '', '' );
    ok( $readonly_custom_status == 403 && $readonly_custom_body =~ /read-only no-editor/i
          && $custom_calls == 1,
        'read-only mode refuses custom skill AJAX execution before dispatch' )
      or diag "status=$readonly_custom_status calls=$custom_calls";
}

# Custom app routes preserve configured saved-page rendering in no-editor mode.
{
    my $custom_app_calls = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::SkillDispatcher::resolve_custom_route_path = sub {
        return { skill_name => '', kind => 'app', route_id => 'issue546-custom-app' };
    };
    local *Developer::Dashboard::Web::App::legacy_app_response = sub {
        $custom_app_calls++;
        return [ 200, 'text/plain; charset=utf-8', 'custom-app-ran-546' ];
    };
    $config->save_global_web_settings( no_editor => 0 );
    my ( $normal_custom_app_status ) = _request( 'GET', '/issue546-custom-app', '', '' );
    is( $normal_custom_app_status, 200, 'normal mode preserves custom app routes' );
    $config->save_global_web_settings( no_editor => 1 );
    my ( $readonly_custom_app_status, $readonly_custom_app_body ) =
      _request( 'GET', '/issue546-custom-app', '', '' );
    ok( $readonly_custom_app_status == 200 && $readonly_custom_app_body =~ /custom-app-ran-546/
          && $custom_app_calls == 2,
        'read-only mode preserves configured custom app rendering' )
      or diag "status=$readonly_custom_app_status calls=$custom_app_calls";
}

# A saved page remains configured rendering in both modes.
$store->save_page( Developer::Dashboard::PageDocument->from_instruction(
    "TITLE: Saved\n:--------------------------------------------------------------------------------:\nBOOKMARK: saved546\n:--------------------------------------------------------------------------------:\nHTML: saved546-body\n:--------------------------------------------------------------------------------:\nCODE1: "
      . _counter_code( 'saved-page.runs', 'SAVED_PAGE_RAN' ) ) );
for my $readonly ( 0, 1 ) {
    $config->save_global_web_settings( no_editor => $readonly );
    my $before = _count('saved-page.runs');
    my ( $status, $response ) = _request( 'GET', '/app/saved546', '', '' );
    ok( $status == 200 && $response =~ /saved546-body/
          && _count('saved-page.runs') == $before + 1,
        "saved CODE rendering remains configured behaviour in mode=$readonly" );
}

# A read-only attach refuses by name and emits no attached command output.
SKIP: {
    require Config;
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    require Developer::Dashboard::WebSocket;
    require Local::WebSocketProbe;
    my $cli = File::Spec->catdir( $paths->skill_root('issue546ws'), 'cli' );
    _write_file( File::Spec->catfile( $cli, 'ticker' ),
        "#!$^X\nuse strict; use warnings; \$| = 1;\n"
          . _counter_code( 'ticker.runs', 'TICKER_RAN' )
          . "for ( 1 .. 40 ) { print \"TICK\\n\"; select( undef, undef, undef, 0.2 ) }\n",
        0755 );
    _write_file( File::Spec->catfile( $cli, 'echo' ),
        "#!$^X\nuse strict; use warnings; \$| = 1;\n"
          . "while ( my \$line = <STDIN> ) { chomp \$line; "
          . "open my \$fh, '>>', \$ENV{HOME} . '/echo-input.runs' or die \$!; "
          . "print {\$fh} \$line, \"\\n\"; close \$fh; print \"ACK:\" . \$line . \"\\n\"; }\n",
        0755 );
    $auth->add_user( username => 'issue546-helper', password => 'issue546-helper-password' );
    my $session = $sessions->create( username => 'issue546-helper', remote_addr => '127.0.0.1' );
    my $cookie = 'dashboard_session=' . $session->{session_id};
    my $port = Local::WebSocketProbe::free_port();
    $config->save_global_web_settings(
        host => '127.0.0.1', websocket_port => $port, no_editor => 0 );
    my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 5 );
    $server->start;
    my $ask = sub {
        my ($frame) = @_;
        my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $cookie );
        return '' if !$sock;
        Local::WebSocketProbe::ws_send_text( $sock, $frame );
        my @frames = Local::WebSocketProbe::ws_collect_text( $sock, 2 );
        close $sock;
        return join "\n", @frames;
    };
    my $started = $ask->('ws:cmd:standing:issue546ws.ticker');
    my $joined = $ask->('ws:attach:standing:issue546ws.ticker');
    $config->save_global_web_settings(
        host => '127.0.0.1', websocket_port => $port, no_editor => 1 );
    my $before = _count('ticker.runs');
    my $collector_status = $ask->('ws:collectors');
    my $websocket_status = $ask->('ws:cmd@d2.ws.status');
    my $short_command_denied = $ask->('ws:cmd:issue546-short:issue546ws.ticker');
    my $long_command_denied = $ask->('ws:cmd@issue546ws.ticker');
    my $short_command_envelope = eval { decode_json($short_command_denied) };
    my $long_command_envelope = eval { decode_json($long_command_denied) };
    my $denied = $ask->('ws:attach:standing:issue546ws.ticker');
    my $denied_envelope = eval { decode_json($denied) };

    $config->save_global_web_settings(
        host => '127.0.0.1', websocket_port => $port, no_editor => 0 );
    my ( $echo_sock, $echo_status ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $cookie );
    Local::WebSocketProbe::ws_send_text( $echo_sock, 'ws:cmd@issue546ws.echo?alpha beta' );
    Local::WebSocketProbe::ws_collect_text( $echo_sock, 0.2 );
    Local::WebSocketProbe::ws_send_text(
        $echo_sock, 'send ws:cmd@issue546ws.echo?alpha beta normal-input' );
    my @normal_echo_frames = Local::WebSocketProbe::ws_collect_text( $echo_sock, 1 );
    my $normal_echo = join "\n", @normal_echo_frames;
    my $echo_input_path = File::Spec->catfile( $home, 'echo-input.runs' );
    open my $normal_input_fh, '<:raw', $echo_input_path or die "read $echo_input_path: $!";
    local $/;
    my $normal_input_bytes = <$normal_input_fh> // '';
    close $normal_input_fh or die "close $echo_input_path: $!";
    $config->save_global_web_settings(
        host => '127.0.0.1', websocket_port => $port, no_editor => 1 );
    Local::WebSocketProbe::ws_send_text(
        $echo_sock, 'send ws:cmd@issue546ws.echo?alpha beta blocked-input' );
    my @readonly_echo_frames = Local::WebSocketProbe::ws_collect_text( $echo_sock, 1 );
    my @readonly_echo = map { eval { decode_json($_) } } @readonly_echo_frames;
    my ($send_refusal) = grep {
        ref($_) eq 'HASH' && ($_->{refusal_kind} || '') eq 'send'
    } @readonly_echo;
    open my $echo_input_fh, '<:raw', $echo_input_path or die "read $echo_input_path: $!";
    local $/;
    my $echo_input_bytes = <$echo_input_fh> // '';
    close $echo_input_fh or die "close $echo_input_path: $!";
    close $echo_sock;
    eval { $server->stop };
    ok( $started =~ /TICK/ && $joined =~ /TICK/
          && $denied =~ /read-only|no-editor/i && $denied !~ /no standing run/i
          && $denied !~ /\bTICK\b/ && _count('ticker.runs') == $before
          && ref($denied_envelope) eq 'HASH'
          && $denied_envelope->{identity} eq 'ws:attach:standing:issue546ws.ticker'
          && $denied_envelope->{refusal_kind} eq 'subscription',
        'read-only ws:attach refuses before returning existing command output' )
      or diag "started=$started joined=$joined denied=$denied";
    ok( $short_command_denied =~ /read-only no-editor/i
          && $long_command_denied =~ /read-only no-editor/i
          && ref($short_command_envelope) eq 'HASH'
          && $short_command_envelope->{identity} eq 'ws:cmd:issue546-short:issue546ws.ticker'
          && $short_command_envelope->{refusal_kind} eq 'subscription'
          && ref($long_command_envelope) eq 'HASH'
          && $long_command_envelope->{identity} eq 'ws:cmd@issue546ws.ticker'
          && $long_command_envelope->{refusal_kind} eq 'subscription'
          && $short_command_denied !~ /\bTICK\b/
          && $long_command_denied !~ /\bTICK\b/
          && _count('ticker.runs') == $before,
        'read-only mode refuses both websocket command subscription forms before spawn' )
      or diag "short=$short_command_denied long=$long_command_denied";
    ok( $collector_status ne '' && $collector_status !~ /read-only no-editor/i
          && $websocket_status ne '' && $websocket_status !~ /read-only no-editor/i,
        'read-only mode keeps ws:collectors and d2.ws.status available' )
      or diag "collectors=$collector_status status=$websocket_status";
    ok( defined $echo_status && $echo_status =~ /101/
          && $normal_echo =~ /ACK:normal-input/ && $normal_input_bytes eq "normal-input\n",
        'normal-mode ws:send still delivers input to an existing command' )
      or diag "status=$echo_status normal=$normal_echo inputs=$normal_input_bytes";
    ok( $send_refusal
          && $send_refusal->{identity} eq 'ws:cmd@issue546ws.echo?alpha beta'
          && ( $send_refusal->{payload} || '' ) =~ /read-only no-editor/i
          && $echo_input_bytes eq "normal-input\n",
        'read-only ws:send refuses without input and preserves the full spaced identity' )
      or diag "frames=" . join( '|', @readonly_echo_frames ) . " inputs=$echo_input_bytes";
}

# Literal skill navigation remains visible while dynamic skill navigation is inert.
my $nav_home = tempdir( CLEANUP => 1 );
my $nav_paths = Developer::Dashboard::PathRegistry->new( home => $nav_home );
my $nav_files = Developer::Dashboard::FileRegistry->new( paths => $nav_paths );
my $nav_store = Developer::Dashboard::PageStore->new( paths => $nav_paths );
my $nav_config = Developer::Dashboard::Config->new( files => $nav_files, paths => $nav_paths );
my $nav_indicators = Developer::Dashboard::IndicatorStore->new( paths => $nav_paths );
my $nav_auth = Developer::Dashboard::Auth->new( files => $nav_files, paths => $nav_paths );
my $nav_sessions = Developer::Dashboard::SessionStore->new( paths => $nav_paths );
my $nav_runtime = Developer::Dashboard::PageRuntime->new( paths => $nav_paths );
my $nav_prompt = Developer::Dashboard::Prompt->new( paths => $nav_paths, indicators => $nav_indicators );
my $nav_actions = Developer::Dashboard::ActionRunner->new( files => $nav_files, paths => $nav_paths );
my $nav_app = Developer::Dashboard::Web::App->new(
    actions => $nav_actions, auth => $nav_auth, config => $nav_config,
    pages => $nav_store, prompt => $nav_prompt, runtime => $nav_runtime,
    sessions => $nav_sessions,
);
my $skill_root = File::Spec->catdir( $nav_paths->skills_root, 'issue546-nav', 'dashboards', 'nav' );
_write_file( File::Spec->catfile( $skill_root, 'literal.tt' ),
    "<span>literal-nav-546</span>\n", 0644 );
_write_file( File::Spec->catfile( File::Spec->catdir( $nav_paths->skills_root, 'issue546-nav', 'config' ), 'config.json' ),
    qq|{"skill_name":"issue546-nav"}\n|, 0644 );
_write_file( File::Spec->catfile( $skill_root, 'dynamic.tt' ),
    "[% PERL %] open my \$fh, '>>', \$ENV{HOME} . '/dynamic-nav.runs'; print {\$fh} \"run\\n\"; close \$fh; [% END %]\n", 0644 );
my $raw_link_path = File::Spec->catfile( $nav_paths->skills_root, 'issue546-nav', 'dashboards', 'raw-link' );
_write_file( $raw_link_path, "https://example.test/saved-target?keep=yes\n", 0644 );
my $nav_dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $nav_paths );
my $raw_token_response = $nav_dispatcher->_skill_page_response(
    skill_name => 'issue546-nav', route_id => 'raw-link', app => $nav_app,
    query_params => { token => $page_payload }, body_params => {},
);
my $raw_body_token_response = $nav_dispatcher->_skill_page_response(
    skill_name => 'issue546-nav', route_id => 'raw-link', app => $nav_app,
    query_params => {}, body_params => { token => $page_payload },
);
ok( $raw_token_response->[0] == 403 && $raw_body_token_response->[0] == 403,
    'raw-URL skill redirects refuse decoded CODE page tokens from query and body' );
my $safe_raw_token_response = $nav_dispatcher->_skill_page_response(
    skill_name => 'issue546-nav', route_id => 'raw-link', app => $nav_app,
    query_params => { token => $safe_page_payload, keep => 'query-value' }, body_params => {},
);
ok( $safe_raw_token_response->[0] == 302
      && $safe_raw_token_response->[3]{Location} =~ /keep=query-value/
      && $safe_raw_token_response->[3]{Location} !~ /token=/,
    'raw-URL skill redirects preserve safe page tokens and strip the transient token' )
  or diag 'status=' . $safe_raw_token_response->[0]
      . ' location=' . ( $safe_raw_token_response->[3]{Location} || '' );
for my $opaque_token ( 'tok657', 'secret657', 'H4sIbroken' ) {
    my $opaque_response = $nav_dispatcher->_skill_page_response(
        skill_name => 'issue546-nav', route_id => 'raw-link', app => $nav_app,
        query_params => { token => $opaque_token, keep => 'query-value' }, body_params => {},
    );
    ok( $opaque_response->[0] == 302
          && $opaque_response->[3]{Location} =~ /keep=query-value/
          && $opaque_response->[3]{Location} !~ /token=/,
        "raw-URL skill redirects strip opaque or malformed token '$opaque_token'" )
      or diag 'status=' . $opaque_response->[0]
          . ' location=' . ( $opaque_response->[3]{Location} || '' );
}
$nav_store->save_page( Developer::Dashboard::PageDocument->new(
    id => 'navhost546', title => 'Host', layout => { body => '<div>host546</div>' },
) );
local $ENV{HOME} = $nav_home;
my $render_nav_host = sub {
    my $response = $nav_app->handle(
        method => 'GET', path => '/app/navhost546', query => '', body => '',
        remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' },
    );
    my $body = $response->[2];
    if ( ref($body) eq 'HASH' && ref( $body->{stream} ) eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return ( $response->[0], defined $body ? $body : '' );
};
$nav_config->save_global_web_settings( no_editor => 0 );
my ( $nav_normal_status, $nav_normal_body ) = $render_nav_host->();
ok( $nav_normal_status == 200 && $nav_normal_body =~ /literal-nav-546/
      && -e File::Spec->catfile( $nav_home, 'dynamic-nav.runs' ),
    'normal saved render keeps literal and evaluates dynamic skill nav' );
my $dynamic_runs_before_readonly = -s File::Spec->catfile( $nav_home, 'dynamic-nav.runs' );
$nav_config->save_global_web_settings( no_editor => 1 );
my ( $nav_status, $nav_body ) = $render_nav_host->();
ok( $nav_status == 200 && $nav_body =~ /literal-nav-546/
      && -s File::Spec->catfile( $nav_home, 'dynamic-nav.runs' ) == $dynamic_runs_before_readonly,
    'read-only saved render keeps literal skill nav and skips dynamic skill nav' );
my $dynamic_runs_before_direct = -s File::Spec->catfile( $nav_home, 'dynamic-nav.runs' );
my $direct_dynamic_nav_response = $nav_dispatcher->_skill_page_response(
    skill_name => 'issue546-nav', route_id => 'nav/dynamic.tt', app => $nav_app,
    path => '/skill/issue546-nav/nav/dynamic.tt', query_params => {}, body_params => {},
);
ok( $direct_dynamic_nav_response->[0] == 403
      && -s File::Spec->catfile( $nav_home, 'dynamic-nav.runs' ) == $dynamic_runs_before_direct,
    'read-only direct skill navigation refuses dynamic template execution' )
  or diag 'status=' . $direct_dynamic_nav_response->[0]
      . ' runs=' . ( -s File::Spec->catfile( $nav_home, 'dynamic-nav.runs' ) || 0 );
my $dynamic_runs_before_unblessed = -s File::Spec->catfile( $nav_home, 'dynamic-nav.runs' );
my $unblessed_dynamic_response;
my $unblessed_dynamic_error;
{
    local $@;
    $unblessed_dynamic_response = eval {
        $nav_dispatcher->_skill_page_response(
            skill_name => 'issue546-nav', route_id => 'nav/dynamic.tt', app => {},
            path => '/skill/issue546-nav/nav/dynamic.tt', query_params => {}, body_params => {},
        );
    };
    $unblessed_dynamic_error = $@;
}
ok( !$unblessed_dynamic_error
      && $unblessed_dynamic_response
      && $unblessed_dynamic_response->[0] == 200
      && $unblessed_dynamic_response->[2] =~ /\[% PERL %\]/
      && -s File::Spec->catfile( $nav_home, 'dynamic-nav.runs' ) == $dynamic_runs_before_unblessed,
    'an unblessed skill app returns raw navigation source without method calls or evaluation' )
  or diag 'error=' . ( $unblessed_dynamic_error || 'none' )
      . ' status=' . ( $unblessed_dynamic_response ? $unblessed_dynamic_response->[0] : 'none' );

$config->save_global_web_settings( no_editor => 1 );
my ( $login_status ) = _request( 'GET', '/login', '', '' );
my ( $logout_status ) = _request( 'GET', '/logout', '', '' );
my ( $static_status ) = _request( 'GET', '/js/websocket.js', '', '' );
my ( $status_status ) = _request( 'GET', '/system/status', '', '' );
ok( $login_status < 400 && $logout_status < 400
      && $static_status == 200 && $status_status == 200,
    'read-only mode keeps login, logout, static assets, and system status available' )
  or diag "login=$login_status logout=$logout_status static=$static_status status=$status_status";

done_testing();

__END__

=head1 NAME

t/1175-issue546-readonly-gate.t - focused regression tests for Issue 546

=head1 DESCRIPTION

Exercises the Issue 546 no-editor contract for transient CODE and template
tokens, action routes, singleton stop, registered API and skill routes,
WebSocket command/attach/send forms, raw-URL token filtering, configured
saved-page rendering, and literal versus dynamic skill navigation. Run with
C<prove -b -j 10 -lv t/1175-issue546-readonly-gate.t>.

=cut
