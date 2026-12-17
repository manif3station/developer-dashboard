use strict;
use warnings;

# Issue 546: read-only no_editor must refuse every
# user-triggered executing or mutating surface, not only
# the editor. Ryan's scope ruling: actions, ajax and
# socket commands are gated; page rendering is unchanged
# and stands as a named residual.

use Capture::Tiny qw(capture);
use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Socket::INET;
use Test::More;
use Time::HiRes ();
use URI::Escape qw(uri_escape);

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::ActionRunner;
use Developer::Dashboard::Auth;
use Developer::Dashboard::Codec qw(encode_payload);
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageResolver;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::RuntimeManager;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::Collector;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
# Inherited config roots would defeat the temporary HOME
# (CodeRabbit 4970800484): the first save_global below
# would replace the operator's real config.json. Cases
# that test an override set it locally themselves.
delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
delete local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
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

sub _req {
    my ( $a, %args ) = @_;
    my $r = $a->handle( %args, remote_addr => '127.0.0.1',
        headers => { host => '127.0.0.1' } );
    my $body = $r->[2];
    if ( ref $body eq 'HASH' && ref $body->{stream} eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return ( $r->[0], defined $body ? $body : '' );
}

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

sub _wfile {
    my ( $path, $content, $mode ) = @_;
    make_path( ( File::Spec->splitpath($path) )[1] );
    # Raw, never text: on Windows a text handle turns
    # every newline into CRLF, so a fixture written here
    # would not hold the bytes the byte-identical cells
    # (garbled home config) read back raw and compare.
    open my $fh, '>:raw', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh or die "close $path: $!";
    chmod( $mode, $path ) if defined $mode;
}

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
# The command is a Perl script, never shell redirection:
# ActionRunner chdirs correctly on every platform, but on
# Windows the command runs under PowerShell 5.1, whose >>
# append writes UTF-16LE, so a raw read never sees the
# bytes 'run' (proof 1016: 200, ACTION_RAN, exit 0,
# count 0; same shape as t/1102). Perl writes the same
# bytes everywhere. PowerShell needs the call operator
# before a quoted path; a POSIX shell must not see it.
my $action_script = File::Spec->catfile( $home, 'action-probe.pl' );
_wfile( $action_script, _counter_code( 'action.runs', 'ACTION_RAN' ), 0644 );
my $action_command = ( $^O eq 'MSWin32' ? '& ' : '' )
  . "'$^X' '$action_script'";
$config->save_global( { providers => [ {
    id => 'acted', title => 'Acted', body => 'acted body',
    actions => [ {
        id => 'go', kind => 'command',
        command => $action_command,
        cwd => $home,
    } ],
} ] } );
$store->save_page( Developer::Dashboard::PageDocument->new(
    id => 'welcome', title => 'Welcome',
    layout => { body => '<div>welcome body</div>' },
) );
$store->save_page( Developer::Dashboard::PageDocument->from_instruction(
    "TITLE: Coded\n:--------------------------------------------------------------------------------:\nBOOKMARK: coded\n:--------------------------------------------------------------------------------:\nHTML: coded\n:--------------------------------------------------------------------------------:\nCODE1: "
      . _counter_code( 'coded.runs', 'CODED_RAN' ) ) );
_wfile( File::Spec->catfile( $paths->dashboards_root, 'ajax', 'probe.txt' ),
    _counter_code( 'ajax.runs', 'AJAX_RAN' ), 0700 );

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
        qq|{ "/v1/route-skill/bar" : "/ajax/bar" }\n|, 0644 );
}

my $page_token = $store->encode_page(
    Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: T\n:--------------------------------------------------------------------------------:\nHTML: transient\n:--------------------------------------------------------------------------------:\nCODE1: "
          . _counter_code( 'page-token.runs', 'PAGE_TOKEN_RAN' ) ) );
my $token = encode_payload( _counter_code( 'token.runs', 'TOKEN_RAN' ) );
my $atoken = $actions->encode_action_payload(
    page => Developer::Dashboard::PageDocument->new(
        id => 'transient', title => 'T', layout => { body => 't' } ),
    action => { id => 'where', kind => 'builtin', builtin => 'paths.list' },
    source => 'transient',
);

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
    my ( $code, $body ) = _req( $app, path => '/ajax',
        query => 'type=text&token=' . uri_escape($token) );
    ok( $code == 200 && _count('token.runs') == 1,
        'legacy ajax token, control: normal mode executes the token code' )
      or diag "code=$code body=$body";
    my ( $acode, $abody ) = _req( $app, path => '/action', method => 'POST',
        query => 'atoken=' . uri_escape($atoken), body => '' );
    ok( $acode == 200 && $abody =~ /dashboards/,
        'transient action, control: normal mode runs the builtin action' )
      or diag "code=$acode body=$abody";
    my ( $pcode, $pbody ) = _req( $app, path => '/',
        query => 'mode=render&token=' . uri_escape($page_token) );
    ok( $pcode == 200 && _count('page-token.runs') == 1,
        'transient page token, control: normal mode executes its code' )
      or diag "code=$pcode body=$pbody count=" . _count('page-token.runs');
}
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $before = _count('token.runs');
    my ( $code, $body ) = _req( $app, path => '/ajax', method => 'POST',
        body => 'type=text&token=' . uri_escape($token) );
    ok( $code == 200 && _count('token.runs') == $before + 1,
        'legacy ajax body token, control: normal mode executes the token code' )
      or diag "code=$code body=$body count=" . _count('token.runs');
}
{
    my $before = _count('coded.runs');
    my ( $code, $body ) = _req( $app, path => '/app/coded' );
    ok( $code == 200 && _count('coded.runs') > $before,
        'configured saved CODE page, control: normal rendering executes it' )
      or diag "code=$code count=" . _count('coded.runs') . " before=$before";
}
is( ( _req( $app, path => '/ajax/singleton/stop', query => 'singleton=PROBE' ) )[0],
    204, 'singleton stop, control: normal mode returns no content' );

# Read-only: the identical requests, refused loudly with
# the standing no-editor response and no new side effect.
my $ro_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
$ro_config->save_global_web_settings( no_editor => 1 );
my $ro = _app($ro_config);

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
    my ( $pcode, $pbody ) = _req( $ro, path => '/',
        query => 'mode=render&token=' . uri_escape($page_token) );
    ok( $pcode == 403 && $pbody =~ /read-only no-editor/i
          && _count('page-token.runs') == 1,
        'transient page token: read-only refuses by name and nothing executes' )
      or diag "code=$pcode body=$pbody count=" . _count('page-token.runs');
    # The gate stands before any decode, so the carrying
    # shape cannot matter: body instead of query, and a
    # double-escaped (re-encoded) token, which the query
    # parser would hand on still escaped.
    my @shapes = (
        [ 'legacy ajax body token', 'token.runs', sub {
            _req( $ro, path => '/ajax', method => 'POST',
                body => 'type=text&token=' . uri_escape($token) ) } ],
        [ 'legacy ajax double-escaped token', 'token.runs', sub {
            _req( $ro, path => '/ajax',
                query => 'type=text&token=' . uri_escape( uri_escape($token) ) ) } ],
        [ 'root body token', 'page-token.runs', sub {
            _req( $ro, path => '/', method => 'POST',
                body => 'mode=render&token=' . uri_escape($page_token) ) } ],
        [ 'root double-escaped token', 'page-token.runs', sub {
            _req( $ro, path => '/',
                query => 'mode=render&token=' . uri_escape( uri_escape($page_token) ) ) } ],
    );
    for my $shape (@shapes) {
        my ( $name, $counter, $call ) = @{$shape};
        my $before = _count($counter);
        my ( $scode, $sbody ) = $call->();
        ok( $scode == 403 && $sbody =~ /read-only no-editor/i
              && _count($counter) == $before,
            "$name: read-only refuses by name and nothing executes" )
          or diag "code=$scode body=$sbody count=" . _count($counter);
    }
}
{
    my ( $code, $body ) =
      _req( $ro, path => '/ajax/singleton/stop', query => 'singleton=PROBE' );
    ok( $code == 403 && $body =~ /read-only no-editor/i,
        'singleton stop: read-only refuses the mutating stop by name' )
      or diag "code=$code body=$body";
}

# Reads stay reads.
is( ( _req( $ro, path => '/system/status' ) )[0], 200,
    'read-only keeps the status read' );
is( ( _req( $ro, path => '/app/welcome' ) )[0], 200,
    'read-only keeps page rendering' );
is( ( _req( $ro, path => '/js/jquery.js' ) )[0], 200,
    'read-only keeps static assets' );
{
    # Scope A, stated as a guard: a configured saved page
    # is not caller code, so its CODE block still renders
    # in read-only.
    my $before = _count('coded.runs');
    my ( $code, $body ) = _req( $ro, path => '/app/coded' );
    ok( $code == 200 && _count('coded.runs') > $before,
        'configured saved CODE page: read-only rendering is unchanged' )
      or diag "code=$code count=" . _count('coded.runs') . " before=$before";
}

# Operator precedence: d2 serve --no-editor persists
# no_editor=1 through save_global_web_settings into the
# writable global config (share/private-cli/_dashboard-core),
# but Config merged() lays the repo-local
# .developer-dashboard.json over the global layer, and
# web_settings reads that merged view - in a request, the
# snapshot's merged_config, where provenance is already
# lost. A repo supplying web.no_editor=false therefore
# silently cancels the operator's explicit flag. The
# explicit operator choice must win.
{
    my $repo = File::Spec->catdir( $home, 'operator-repo' );
    _wfile( File::Spec->catfile( $repo, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":false}}\n|, 0644 );
    my $op_config = Developer::Dashboard::Config->new(
        files => $files, paths => $paths, repo_root => $repo );
    $op_config->save_global_web_settings( no_editor => 1 );
    ok( !$op_config->load_repo->{web}{no_editor}
          && $op_config->load_global->{web}{no_editor},
        'precedence premise: repo-local false stands under operator global true' );
    is( $op_config->web_settings->{no_editor}, 1,
        'operator --no-editor beats repo-local web.no_editor=false in web_settings' );
    my $op = _app($op_config);
    my $before = _count('action.runs');
    my ( $code, $body ) = _req( $op,
        path => '/app/acted/action/go', method => 'POST', body => '' );
    ok( $code == 403 && $body =~ /read-only no-editor/i
          && _count('action.runs') == $before,
        'operator --no-editor beats repo-local false: the action is refused' )
      or diag "code=$code body=$body count=" . _count('action.runs') . " before=$before";
    # The symmetric explicit choice: --editor beats a
    # repo-local true. An OR or fail-safe fix would pass
    # the cells above and make repo true unturnoffable.
    # Provenance note: this seam is the CLI persistence
    # call; if explicit-flag provenance is recorded by a
    # new argument or field, these cells move to it.
    # WebSocket _no_editor_now builds Config for_paths with
    # no repo_root, so the socket repo layer follows the
    # process cwd, not necessarily the serving project.
    _wfile( File::Spec->catfile( $repo, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":true}}\n|, 0644 );
    $op_config->save_global_web_settings( no_editor => 0 );
    is( $op_config->web_settings->{no_editor}, 0,
        'operator --editor beats repo-local web.no_editor=true in web_settings' );
    my $before_editor = _count('action.runs');
    my ( $ecode, $ebody ) = _req( _app($op_config),
        path => '/app/acted/action/go', method => 'POST', body => '' );
    ok( $ecode == 200 && _count('action.runs') == $before_editor + 1,
        'operator --editor beats repo-local true: the action executes' )
      or diag "code=$ecode body=$ebody count=" . _count('action.runs');
    # No explicit flag: a fresh global keeps the existing
    # merge, so repo true wins.
    my $fresh = tempdir( CLEANUP => 1 );
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
    my $fconfig = Developer::Dashboard::Config->new(
        files => $ffiles, paths => $fpaths, repo_root => $repo );
    is( $fconfig->web_settings->{no_editor}, 1,
        'no explicit flag: fresh global keeps the merge and repo true wins' );
    # A repo cannot spoof provenance: its explicit marker
    # is ignored against the operator choice, and stripped
    # from a no-flag merged view.
    _wfile( File::Spec->catfile( $repo, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":false,"no_editor_explicit":true}}\n|, 0644 );
    ok( !$fconfig->merged->{web}{no_editor_explicit},
        'repo no_editor_explicit spoof is ignored with no operator choice' );
    $op_config->save_global_web_settings( no_editor => 1 );
    is( $op_config->web_settings->{no_editor}, 1,
        'repo spoof cannot cancel the explicit operator --no-editor' );
    # A project runtime layer created after the explicit
    # choice was saved: the marker stands in the home
    # writable config, while merged() reads provenance from
    # whichever writable config is active at read time.
    # The new layer has no marker, so repo false must not
    # be allowed to cancel the operator.
    _wfile( File::Spec->catfile( $repo, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":false}}\n|, 0644 );
    my $layer = File::Spec->catdir( $repo, '.developer-dashboard' );
    ok( !-d $layer && $op_config->web_settings->{no_editor} == 1,
        'late layer premise: no project layer, explicit choice in force' );
    make_path($layer);
    chdir $repo or die "chdir $repo: $!";
    ok( $paths->runtime_root eq $layer,
        'late layer premise: the new project layer is the writable root' )
      or diag 'runtime_root=' . $paths->runtime_root;
    is( $op_config->web_settings->{no_editor}, 1,
        'explicit --no-editor survives a project layer created after saving' );
    my $before_late = _count('action.runs');
    my ( $lcode, $lbody ) = _req( _app($op_config),
        path => '/app/acted/action/go', method => 'POST', body => '' );
    ok( $lcode == 403 && $lbody =~ /read-only no-editor/i
          && _count('action.runs') == $before_late,
        'late layer: the action is still refused' )
      or diag "code=$lcode body=$lbody count=" . _count('action.runs') . " before=$before_late";
    chdir $home or die "chdir $home: $!";
    File::Path::remove_tree($layer);
    # Reading provenance must not create directories: a
    # layer whose config path cannot be created (a regular
    # file stands there; the non-writable parent is the
    # same make_path throw) has an absent provenance file,
    # and merged() must still return the configuration.
    my $blocked_home = tempdir( CLEANUP => 1 );
    my $blocked_repo = File::Spec->catdir( $blocked_home, 'repo' );
    _wfile( File::Spec->catfile( $blocked_repo, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":true}}\n|, 0644 );
    _wfile( File::Spec->catfile( $blocked_repo, '.developer-dashboard', 'config' ),
        "not a directory\n", 0644 );
    my $bpaths = Developer::Dashboard::PathRegistry->new( home => $blocked_home );
    my $bfiles = Developer::Dashboard::FileRegistry->new( paths => $bpaths );
    my $bconfig = Developer::Dashboard::Config->new(
        files => $bfiles, paths => $bpaths, repo_root => $blocked_repo );
    chdir $blocked_repo or die "chdir $blocked_repo: $!";
    my $bmerged = eval { $bconfig->merged };
    my $berror = $@;
    chdir $home or die "chdir $home: $!";
    ok( ref($bmerged) eq 'HASH' && $bmerged->{web}{no_editor},
        'provenance read creates nothing: uncreatable config path still merges' )
      or diag "error=$berror";
}

# WebSocket command subscription, live server both ways.
# The read-only server is started after no_editor is set,
# so the pin does not prescribe live config reload. A
# refused subscription holds nothing, so the send verb
# has no command to reach.
SKIP: {
    skip 'this perl is built without interpreter threads', 10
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
    # Live flip: the server starts in normal mode and the
    # operator turns read-only on under it. A gate captured
    # at start time would keep executing commands.
    my $port = Local::WebSocketProbe::free_port();
    my $cfg = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    $cfg->save_global_web_settings(
        host => '127.0.0.1', websocket_port => $port, no_editor => 0 );
    my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 );
    $server->start;
    $cfg->save_global_web_settings(
        host => '127.0.0.1', websocket_port => $port, no_editor => 1 );
    my $before_flip = _count('ws.runs');
    my ( $sock, undef ) =
      Local::WebSocketProbe::ws_handshake( $port, cookie => $cookie );
    my @frames;
    if ($sock) {
        Local::WebSocketProbe::ws_send_text( $sock, 'ws:cmd:flip:wsfixture.probe' );
        @frames = Local::WebSocketProbe::ws_collect_text( $sock, 4 );
        close $sock;
    }
    eval { $server->stop };
    my $flipped = join "\n", @frames;
    ok( $flipped =~ /read-only|no-editor/i
          && _count('ws.runs') == $before_flip,
        'socket live flip: read-only turned on under a running server refuses by name' )
      or diag "frames=$flipped count=" . _count('ws.runs') . " before=$before_flip";
    # Arguments containing spaces (Q, PR 554): subscribe
    # in normal mode, flip read-only live, then send input.
    # The refusal envelope must carry the full held
    # identity, spaces included, or the client can never
    # deliver it to the subscription it answers.
    my $spaced = 'ws:cmd@wsfixture.probe?alpha beta';
    my $sport = Local::WebSocketProbe::free_port();
    my $scfg = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    $scfg->save_global_web_settings(
        host => '127.0.0.1', websocket_port => $sport, no_editor => 0 );
    my $sserver = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 5 );
    $sserver->start;
    my ( $ssock, undef ) =
      Local::WebSocketProbe::ws_handshake( $sport, cookie => $cookie );
    my ( $held, $answer ) = ( '', '' );
    if ($ssock) {
        Local::WebSocketProbe::ws_send_text( $ssock, $spaced );
        $held = join "\n", Local::WebSocketProbe::ws_collect_text( $ssock, 3 );
        $scfg->save_global_web_settings(
            host => '127.0.0.1', websocket_port => $sport, no_editor => 1 );
        Local::WebSocketProbe::ws_send_text( $ssock, "send $spaced hello" );
        $answer = join "\n", Local::WebSocketProbe::ws_collect_text( $ssock, 3 );
        close $ssock;
    }
    eval { $sserver->stop };
    ok( $held =~ /WS_RAN/,
        'socket spaced args, premise: the subscription is held and running' )
      or diag "frames=$held";
    ok( $answer =~ /read-only|no-editor/i
          && $answer =~ /"identity"\s*:\s*"\Q$spaced\E"/,
        'socket spaced args: the read-only send refusal is addressed to the full identity' )
      or diag "frames=$answer";

    # Attach against a standing run: a refused attach with
    # nothing standing cannot tell policy from absence, so
    # the run is started and joined in normal mode first,
    # read-only is flipped live, and the same attach must
    # be refused by policy, never as no standing run.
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
        my ( $sock, undef ) =
          Local::WebSocketProbe::ws_handshake( $aport, cookie => $cookie );
        return '' if !$sock;
        Local::WebSocketProbe::ws_send_text( $sock, $frame );
        my @got = Local::WebSocketProbe::ws_collect_text( $sock, 2 );
        close $sock;
        return join "\n", @got;
    };
    my $standing = $ask->('ws:cmd:standing:wsfixture.ticker');
    ok( $standing =~ /TICK/,
        'socket attach, premise: the named run stands and is running' )
      or diag "frames=$standing";
    my $joined = $ask->('ws:attach:standing:wsfixture.ticker');
    ok( $joined =~ /TICK/ && $joined !~ /refused/i,
        'socket attach, control: normal mode joins the standing run' )
      or diag "frames=$joined";
    $acfg->save_global_web_settings(
        host => '127.0.0.1', websocket_port => $aport, no_editor => 1 );
    my $before_attach = _count('ticker.runs');
    my $denied = $ask->('ws:attach:standing:wsfixture.ticker');
    eval { $aserver->stop };
    ok( $denied =~ /read-only|no-editor/i && $denied !~ /no standing run/i
          && _count('ticker.runs') == $before_attach,
        'socket attach: read-only refuses a standing run by policy, not absence' )
      or diag "frames=$denied count=" . _count('ticker.runs') . " before=$before_attach";
}

# Reused listener, different configuration directory:
# DEVELOPER_DASHBOARD_CONFIGS replaces the config root
# (PathRegistry config_root) but the web state is keyed
# by runtime root alone, so the same runtime with a
# different config directory finds the same running
# listener. The CLI writes the explicit --no-editor
# choice into the new directory; the running processes
# resolve their launch environment and never read it.
# A listener whose recorded config scope differs must
# not satisfy the request. The state written at start
# must therefore carry config_root in both start paths.
{
    my $manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "app_builder must not be reached\n" },
        config => $config, files => $files, paths => $paths,
        runner => Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            config => $config, files => $files, paths => $paths ),
    );
    my $launch_root = $paths->config_root;
    my $state_file  = $files->web_state;
    my $other = tempdir( CLEANUP => 1 );
    local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $other;
    ok( $paths->config_root ne $launch_root
          && $files->web_state eq $state_file,
        'reuse premise: config directory differs, web state is the same file' );
    my %running = ( host => '127.0.0.1', port => 7890, workers => 1,
        ssl => 0, config_root => $launch_root );
    ok( !$manager->_running_web_satisfies_request(
            \%running, '127.0.0.1', 7890, 1, 0 ),
        'a listener launched under another config directory is not reused' );
    $running{config_root} = $paths->config_root;
    ok( $manager->_running_web_satisfies_request(
            \%running, '127.0.0.1', 7890, 1, 0 ),
        'control: the same config scope still reuses the listener' );
    # A relative DEVELOPER_DASHBOARD_CONFIGS spells the
    # same string from every working directory while
    # resolving to a different directory in each. Recorded
    # as that string, a listener launched from one
    # directory would satisfy a request from another,
    # whose explicit choice it never reads.
    local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = 'relative-configs';
    my $dir_a = File::Spec->catdir( $home, 'cwd-a' );
    my $dir_b = File::Spec->catdir( $home, 'cwd-b' );
    make_path($dir_a); make_path($dir_b);
    chdir $dir_a or die "chdir $dir_a: $!";
    my $recorded = $paths->config_root;
    chdir $dir_b or die "chdir $dir_b: $!";
    my $current = $paths->config_root;
    ok( -d File::Spec->catdir( $dir_a, 'relative-configs' )
          && -d File::Spec->catdir( $dir_b, 'relative-configs' ),
        'relative premise: each working directory holds its own config directory' );
    $running{config_root} = $recorded;
    ok( !$manager->_running_web_satisfies_request(
            \%running, '127.0.0.1', 7890, 1, 0 ),
        'a relative config root from another directory is not reused' )
      or diag "recorded=$recorded current=$current";
    chdir $home or die "chdir $home: $!";

    # Ryan's ruling, start_web level: a running listener
    # that does not satisfy the request dies loudly there,
    # before any platform start path. It is never adopted
    # and never recorded as the caller's scope - on
    # Windows the start path cleaned the mismatched state,
    # spawned a child that could not bind, adopted the
    # standing listener and wrote the caller's config_root
    # over it, defeating the guard; on POSIX the state was
    # cleaned before the loud staging failure. The
    # listener here is real: this process holds the port,
    # and the state and pid files name it.
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0,
        Listen => 1, ReuseAddr => 1,
    ) or die "listen: $!";
    my $port = $listener->sockport;
    my %state = ( host => '127.0.0.1', port => $port, workers => 1,
        ssl => 0, status => 'running', pid => $$,
        config_root => $paths->config_root );
    $manager->_write_web_state( \%state );
    $files->write( 'web_pid', "$$\n" );
    is( $manager->start_web( host => '127.0.0.1', port => $port,
            workers => 1, ssl => 0 ),
        $$, 'start_web control: a satisfying listener is returned, nothing spawned' );
    $state{config_root} = $launch_root;
    $manager->_write_web_state( \%state );
    my $seen = $manager->running_web;
    ok( $seen && $seen->{pid} == $$ && $seen->{config_root} eq $launch_root,
        'start_web premise: the mismatched listener stands and is discovered' );
    open my $sfh, '<:raw', $state_file or die "read $state_file: $!";
    my $state_before = do { local $/; <$sfh> };
    close $sfh;
    my $returned = eval {
        $manager->start_web( host => '127.0.0.1', port => $port,
            workers => 1, ssl => 0 );
    };
    my $error = $@ // '';
    ok( !defined $returned && $error =~ /config/i,
        'start_web: a listener under another config directory dies loudly by name' )
      or diag "returned=" . ( $returned // 'undef' ) . " error=$error";
    my $state_after;
    if ( open my $afh, '<:raw', $state_file ) {
        $state_after = do { local $/; <$afh> };
        close $afh;
    }
    ok( defined $state_after && $state_after eq $state_before
          && ( $files->read('web_pid') // '' ) =~ /^$$\s*\z/,
        'start_web: the mismatched state stands unchanged, never cleaned or recorded as caller scope' )
      or diag "state=" . ( $state_after // 'gone' );

    # A symlink alias of the recorded directory is the
    # same scope, not another one: the explicit choice is
    # saved where the live listener reads it, so a string
    # comparison must not refuse the reuse. The overlay
    # setting rejects symlinks; the replacement setting
    # does not.
    SKIP: {
        my $real = File::Spec->catdir( $home, 'real-configs' );
        my $link = File::Spec->catdir( $home, 'link-configs' );
        make_path($real);
        skip 'symlinks are not available on this machine', 2
          if !eval { symlink $real, $link };
        my @real_stat = stat $real;
        my @link_stat = stat $link;
        ok( $link ne $real && @real_stat && @link_stat
              && $real_stat[0] == $link_stat[0]
              && $real_stat[1] == $link_stat[1],
            'symlink premise: two spellings, one config directory' );
        $state{config_root} = $real;
        $manager->_write_web_state( \%state );
        $files->write( 'web_pid', "$$\n" );
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $link;
        my $reused = eval {
            $manager->start_web( host => '127.0.0.1', port => $port,
                workers => 1, ssl => 0 );
        };
        my $link_error = $@ // '';
        is( $reused, $$,
            'a symlink alias of the recorded config directory still reuses the listener' )
          or diag "error=$link_error";
    }
    close $listener;

    # Stale state must not brand a discovered listener:
    # a listener under config A stops and leaves its state
    # (stopped, config_root A), a foreground listener
    # under B writes no state, and discovery spreads the
    # saved state into the live record. Without a pid
    # match that config_root is A's, and a start under B
    # dies naming a directory the live listener never
    # used. The listener is real; only the process table
    # is narrowed to it, as t/09 does, so a parallel serve
    # cannot stand in for it.
    {
        my $dead = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'exit 0' ], {} );
        Developer::Dashboard::GoRoutine::wait_process($dead);
        my $probe = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1,
        ) or die "listen: $!";
        my $stale_port = $probe->sockport;
        close $probe;
        my $child = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e',
                'use IO::Socket::INET;'
                  . "my \$s = IO::Socket::INET->new(LocalAddr=>'127.0.0.1',"
                  . "LocalPort=>$stale_port,Listen=>1,ReuseAddr=>1) or exit 3;"
                  . "\$0 = 'd2 web: 127.0.0.1:$stale_port';"
                  . 'while (1) { sleep 1 }' ],
            {} );
        my $accepting = 0;
        for ( 1 .. 50 ) {
            if ( my $c = IO::Socket::INET->new(
                    PeerAddr => '127.0.0.1', PeerPort => $stale_port,
                    Timeout => 1 ) )
            {
                close $c; $accepting = 1; last;
            }
            Time::HiRes::sleep(0.1);
        }
        $manager->_write_web_state( {
            host => '127.0.0.1', port => $stale_port, workers => 1,
            status => 'stopped', pid => $dead,
            config_root => $launch_root,
        } );
        unlink $files->web_pid;
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_ps_processes = sub {
            return ( {
                pid  => $child,
                uid  => $< + 0,
                args => "d2 web: 127.0.0.1:$stale_port",
            } );
        };
        my $found = $manager->running_web;
        ok( $accepting && $child != $dead && $found
              && $found->{pid} == $child,
            'stale premise: a live listener is discovered over stopped state for another pid' )
          or diag "accepting=$accepting child=$child dead=$dead";
        my $started = eval {
            $manager->start_web( host => '127.0.0.1', port => $stale_port,
                workers => 1, ssl => 0 );
        };
        my $stale_error = $@ // '';
        is( $started, $child,
            'stale config_root for another pid does not refuse the discovered listener' )
          or diag "error=$stale_error";
        Developer::Dashboard::GoRoutine::terminate_process( $child, 'KILL' );
        Developer::Dashboard::GoRoutine::wait_process($child);
    }
}

# Case-only scopes: where the filesystem keeps A and a as
# distinct directories, differing stat identities decide,
# never a case-folded string. On a case-insensitive
# directory they are one directory and the cell skips.
SKIP: {
    my $base = tempdir( CLEANUP => 1 );
    my $upper = File::Spec->catdir( $base, 'ScopeA' );
    my $lower = File::Spec->catdir( $base, 'scopea' );
    make_path($upper); make_path($lower);
    my @a = stat $upper; my @b = stat $lower;
    skip 'this directory is case-insensitive', 1
      if !@a || !@b || ( $a[0] == $b[0] && $a[1] == $b[1] );
    ok( !Developer::Dashboard::RuntimeManager::_same_config_root( $upper, $lower ),
        'case-only distinct config directories are different scopes' );
}

# Marker order: a refused background serve must not
# commit the explicit editor choice first. The listener
# stands under an overlay scope; the caller without the
# overlay saves into the replacement directory the
# listener still inherits in its layers, so a marker
# written before the refusal changes the standing
# instance's authorisation live. Driven through the
# real CLI, port held by this process.
{
    my $fresh = tempdir( CLEANUP => 1 );
    my $overlay = File::Spec->catdir( $fresh, 'overlay' );
    my $replacement = File::Spec->catdir( $fresh, 'replacement' );
    make_path($overlay); make_path($replacement);
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
    ) or die "listen: $!";
    my $port = $sock->sockport;
    local $ENV{HOME} = $fresh;
    local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $replacement;
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
    my $fconfig = Developer::Dashboard::Config->new( files => $ffiles, paths => $fpaths );
    my $fmanager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "app_builder must not be reached\n" },
        config => $fconfig, files => $ffiles, paths => $fpaths,
        runner => Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $fpaths ),
            config => $fconfig, files => $ffiles, paths => $fpaths ),
    );
    $fmanager->_write_web_state( {
        host => '127.0.0.1', port => $port, workers => 1, ssl => 0,
        status => 'running', pid => $$, config_root => $overlay,
    } );
    $ffiles->write( 'web_pid', "$$\n" );
    my $seen = $fmanager->running_web;
    ok( $seen && $seen->{pid} == $$ && $seen->{config_root} eq $overlay
          && $fpaths->config_root ne $overlay,
        'marker premise: overlay listener discovered, caller scope differs' );
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my ( $out, $err, $exit ) = capture {
        system( $^X,
            '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
            '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
            '-I' . File::Spec->catdir( $repo, 'lib' ),
            File::Spec->catfile( $repo, 'bin', 'd2' ),
            'serve', '--editor', '--port', $port, '--host', '127.0.0.1' );
    };
    ok( $exit != 0 && "$out$err" =~ /config/i,
        'refused serve: the CLI refuses the mismatched listener by name' )
      or diag "exit=$exit out=$out err=$err";
    my $saved = '';
    my $cfg_file = File::Spec->catfile( $replacement, 'config.json' );
    if ( open my $fh, '<:raw', $cfg_file ) { local $/; $saved = <$fh> // ''; close $fh }
    ok( $saved !~ /no_editor_explicit/,
        'refused serve: no explicit editor marker was committed' )
      or diag "replacement config=$saved";
    close $sock;
}

# Lost update: a worker-count save that loaded before an
# explicit read-only choice committed must not rename its
# older whole file over the marker. A child holds the
# workers write at the save seam (bounded, so a locking
# fix simply serialises: the marker lands after), the
# parent commits --no-editor, then releases it.
{
    my $fresh = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $fresh;
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
    my $fconfig = Developer::Dashboard::Config->new( files => $ffiles, paths => $fpaths );
    $fconfig->save_global_web_settings( workers => 1 );
    my $loaded = File::Spec->catfile( $fresh, 'loaded' );
    my $go = File::Spec->catfile( $fresh, 'go' );
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $script = File::Spec->catfile( $fresh, 'workers.pl' );
    _wfile( $script, <<'CHILD', 0644 );
use strict; use warnings;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
my ( $fresh, $loaded, $go ) = @ARGV;
my $paths = Developer::Dashboard::PathRegistry->new( home => $fresh );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $original = \&Developer::Dashboard::Config::save_global;
no warnings 'redefine';
*Developer::Dashboard::Config::save_global = sub {
    open my $fh, '>', $loaded or die $!; close $fh;
    my $deadline = time() + 6;
    select( undef, undef, undef, 0.05 ) while !-e $go && time() < $deadline;
    return $original->(@_);
};
$config->save_global_web_workers(3);
CHILD
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X,
        '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
        '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
        '-I' . File::Spec->catdir( $repo, 'lib' ),
        $script, $fresh, $loaded, $go ], {} );
    my $deadline = time() + 10;
    select( undef, undef, undef, 0.05 ) while !-e $loaded && time() < $deadline;
    ok( -e $loaded, 'lost update premise: workers save loaded and holds at the seam' );
    $fconfig->save_global_web_settings( no_editor => 1 );
    _wfile( $go, "go\n", 0644 );
    Developer::Dashboard::GoRoutine::wait_process($pid);
    my $settings = $fconfig->web_settings;
    ok( $settings->{no_editor} == 1 && $settings->{workers} == 3,
        'a worker-count update never undoes the explicit read-only choice' )
      or diag "no_editor=$settings->{no_editor} workers=$settings->{workers}";
}

# Address contention (CodeRabbit 4966873714): the foreign
# listener verdict in both start paths judges every pid on
# the port, with no address filter - netstat matches every
# address, PowerShell the local port only, ss/proc likewise.
# A foreign listener on 127.0.0.2 therefore kills a valid
# 127.0.0.1 start it could never have taken the bind from.
# The contending contract already stands for the companion
# (_port_listeners_contending): same address, wildcard
# listener, wildcard host and unreadable address all
# contend; another specific address never does. The
# spawned and foreign pids here are real processes, so the
# foreign judgement is the product's own; spawn, listener
# enumeration and the address map are the established t/09
# seams. The address source itself is pinned separately
# below, because _listener_addrs_for_port reads /proc only
# today and the filter alone would judge everything
# contending on Windows and macOS.
{
    my $manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "app_builder must not be reached\n" },
        config => $config, files => $files, paths => $paths,
        runner => Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            config => $config, files => $files, paths => $paths ),
    );
    my $spawned = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'while (1) { sleep 1 }' ], {} );
    my $foreign = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'while (1) { sleep 1 }' ], {} );
    ok( $spawned && $foreign && $spawned != $foreign
          && grep( { $_ == $foreign }
              $manager->_foreign_listener_pids( $spawned, $spawned, $foreign ) ),
        'contention premise: the foreign pid is positively foreign to the spawned family' );
    my $addrs;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_windows_background_web_command =
      sub { return ('perl.exe') };
    local *Developer::Dashboard::RuntimeManager::_background_web_command =
      sub { return ('perl') };
    local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command =
      sub { return $spawned };
    local *Developer::Dashboard::GoRoutine::spawn = sub { return $spawned };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
      sub { return ( $spawned, $foreign ) };
    local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
      sub { return $addrs };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      sub { return 1 };
    local *Developer::Dashboard::RuntimeManager::_configured_websocket_port =
      sub { return undef };
    local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child =
      sub { return 1 };
    my @cases = (
        [ 'another specific address', '127.0.0.1',
            { $spawned => ['127.0.0.1'], $foreign => ['127.0.0.2'] }, 1 ],
        [ 'the same address', '127.0.0.1',
            { $spawned => ['127.0.0.1'], $foreign => ['127.0.0.1'] }, 0 ],
        [ 'a wildcard listener', '127.0.0.1',
            { $spawned => ['127.0.0.1'], $foreign => ['0.0.0.0'] }, 0 ],
        [ 'an unreadable address', '127.0.0.1',
            { $spawned => ['127.0.0.1'] }, 0 ],
        [ 'a specific listener against a wildcard host', '0.0.0.0',
            { $spawned => ['0.0.0.0'], $foreign => ['127.0.0.2'] }, 0 ],
    );
    for my $case (@cases) {
        my ( $name, $host, $map, $allowed ) = @{$case};
        $addrs = $map;
        my $started = eval {
            $manager->_start_web_windows_background(
                host => $host, port => 17923, workers => 1, ssl => 0 );
        };
        my $error = $@ // '';
        if ($allowed) {
            is( $started, $spawned,
                "windows start: a foreign listener on $name does not kill the serve" )
              or diag "error=$error";
        }
        else {
            ok( !defined $started && $error =~ /held by process/,
                "windows start: a foreign listener on $name still refuses loudly" )
              or diag "started=" . ( $started // 'undef' ) . " error=$error";
        }
    }
    $addrs = { $spawned => ['127.0.0.1'], $foreign => ['127.0.0.2'] };
    my $posix = eval {
        $manager->_start_web_background(
            host => '127.0.0.1', port => 17923, workers => 1, ssl => 0 );
    };
    my $posix_error = $@ // '';
    is( $posix, $spawned,
        'posix start: a foreign listener on another specific address does not kill the serve' )
      or diag "error=$posix_error";
    Developer::Dashboard::GoRoutine::terminate_process( $_, 'KILL' )
      for ( $spawned, $foreign );
    Developer::Dashboard::GoRoutine::wait_process($_) for ( $spawned, $foreign );

}
{
    # The address source on this platform: a real listener
    # must be attributable to its bound address, or the
    # contending filter judges every listener contending
    # and the cells above can never pass in production.
    # /proc supplies Linux today; netstat carries the local
    # address on Windows and lsof on macOS, both discarded
    # by the pid-only readers.
    my $manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "app_builder must not be reached\n" },
        config => $config, files => $files, paths => $paths,
        runner => Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            config => $config, files => $files, paths => $paths ),
    );
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
    ) or die "listen: $!";
    my $real = $manager->_listener_addrs_for_port( $sock->sockport );
    ok( $real->{$$} && grep( { $_ eq '127.0.0.1' } @{ $real->{$$} } ),
        'address source: a real listener is attributed to its bound address on this platform' )
      or diag 'addrs=' . join( ',', keys %{$real} );
    close $sock;
}

# Operator provenance is home/env only (Ryan's ruling,
# CodeRabbit PR 554): a cloned repo shipping a project
# runtime layer carrying no_editor_explicit with the
# contrary choice must never cancel or spoof the
# operator. The explicit choice is written and read at
# the home or environment config root only; other web
# settings stay layered, and with no operator choice the
# plain merged repo value still applies.
{
    chdir $home or die "chdir $home: $!";
    $config->save_global_web_settings( no_editor => 1 );
    my $repo = File::Spec->catdir( $home, 'spoof-repo' );
    my $layer = File::Spec->catdir( $repo, '.developer-dashboard' );
    _wfile( File::Spec->catfile( $layer, 'config', 'config.json' ),
        qq|{"web":{"no_editor":0,"no_editor_explicit":1}}\n|, 0644 );
    chdir $repo or die "chdir $repo: $!";
    my $scfg = Developer::Dashboard::Config->new(
        files => $files, paths => $paths, repo_root => $repo );
    ok( $paths->runtime_root eq $layer,
        'spoof premise: the repo project layer is the writable root' )
      or diag 'runtime_root=' . $paths->runtime_root;
    is( $scfg->web_settings->{no_editor}, 1,
        'a project layer marker cannot cancel the home explicit --no-editor' );
    my $before = _count('action.runs');
    my ( $code, $body ) = _req( _app($scfg),
        path => '/app/acted/action/go', method => 'POST', body => '' );
    chdir $home or die "chdir $home: $!";
    ok( $code == 403 && $body =~ /read-only no-editor/i
          && _count('action.runs') == $before,
        'project layer spoof: the action is still refused' )
      or diag "code=$code body=$body count=" . _count('action.runs') . " before=$before";

    # No home marker: the layer marker is ignored outright
    # and the plain repo value applies as before.
    my $fresh = tempdir( CLEANUP => 1 );
    my $frepo = File::Spec->catdir( $fresh, 'repo' );
    _wfile( File::Spec->catfile( $frepo, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":true}}\n|, 0644 );
    _wfile( File::Spec->catfile( $frepo, '.developer-dashboard', 'config', 'config.json' ),
        qq|{"web":{"no_editor":0,"no_editor_explicit":1}}\n|, 0644 );
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
    my $fcfg = Developer::Dashboard::Config->new(
        files => $ffiles, paths => $fpaths, repo_root => $frepo );
    chdir $frepo or die "chdir $frepo: $!";
    my $no_marker = $fcfg->web_settings->{no_editor};
    chdir $home or die "chdir $home: $!";
    is( $no_marker, 1,
        'no home marker: the layer marker is ignored and repo no_editor applies' );

    # The write side: an explicit choice saved while a
    # project layer is active takes effect at once and
    # survives the layer being removed, because it was
    # never the layer's to hold.
    my $fresh2 = tempdir( CLEANUP => 1 );
    my $repo2 = File::Spec->catdir( $fresh2, 'repo' );
    my $layer2 = File::Spec->catdir( $repo2, '.developer-dashboard' );
    _wfile( File::Spec->catfile( $repo2, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":false}}\n|, 0644 );
    make_path($layer2);
    my $paths2 = Developer::Dashboard::PathRegistry->new( home => $fresh2 );
    my $files2 = Developer::Dashboard::FileRegistry->new( paths => $paths2 );
    my $cfg2 = Developer::Dashboard::Config->new(
        files => $files2, paths => $paths2, repo_root => $repo2 );
    chdir $repo2 or die "chdir $repo2: $!";
    ok( $paths2->runtime_root eq $layer2,
        'write premise: the project layer is active when the choice is saved' )
      or diag 'runtime_root=' . $paths2->runtime_root;
    $cfg2->save_global_web_settings( no_editor => 1 );
    is( $cfg2->web_settings->{no_editor}, 1,
        'explicit --no-editor saved under a project layer takes effect' );
    File::Path::remove_tree($layer2);
    my $survived = $cfg2->web_settings->{no_editor};
    chdir $home or die "chdir $home: $!";
    is( $survived, 1,
        'explicit --no-editor survives removal of the layer it was saved under' );
}

# Config init must not erase the choice: ensure_global_file
# checks absence and then renames {} over the file with no
# lock, so a serve committing --no-editor between the
# check and the rename loses the marker and everything
# else. The child holds init after its absence decision -
# at the save lock when a fix takes one (before acquiring
# it, so a lock without a recheck inside it still renames
# {} and fails here), else at the save seam - the parent
# commits the explicit choice, then releases it.
{
    my $fresh = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $fresh;
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
    my $fcfg = Developer::Dashboard::Config->new( files => $ffiles, paths => $fpaths );
    my $cfg_file = File::Spec->catfile( $fpaths->config_root, 'config.json' );
    my $held = File::Spec->catfile( $fresh, 'held' );
    my $go = File::Spec->catfile( $fresh, 'go' );
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $script = File::Spec->catfile( $fresh, 'init.pl' );
    _wfile( $script, <<'CHILD', 0644 );
use strict; use warnings;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
my ( $fresh, $held, $go ) = @ARGV;
my $paths = Developer::Dashboard::PathRegistry->new( home => $fresh );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $hold = sub {
    return if -e $held;
    open my $fh, '>', $held or die $!; close $fh;
    my $deadline = time() + 8;
    select( undef, undef, undef, 0.05 ) while !-e $go && time() < $deadline;
};
my $lock = \&Developer::Dashboard::Config::_global_save_lock;
my $save = \&Developer::Dashboard::Config::save_global;
no warnings 'redefine';
*Developer::Dashboard::Config::_global_save_lock = sub { $hold->(); return $lock->(@_) };
*Developer::Dashboard::Config::save_global = sub { $hold->(); return $save->(@_) };
$config->ensure_global_file;
CHILD
    ok( !-e $cfg_file, 'init premise: no global config file stands' );
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X,
        '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
        '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
        '-I' . File::Spec->catdir( $repo, 'lib' ),
        $script, $fresh, $held, $go ], {} );
    my $deadline = time() + 10;
    select( undef, undef, undef, 0.05 )
      while !-e $held && !-e $cfg_file && time() < $deadline;
    ok( -e $held || -e $cfg_file,
        'init premise: init decided absence and holds, or already seeded' );
    $fcfg->save_global_web_settings( no_editor => 1 );
    _wfile( $go, "go\n", 0644 );
    Developer::Dashboard::GoRoutine::wait_process($pid);
    is( $fcfg->web_settings->{no_editor}, 1,
        'config init never erases an explicit read-only choice committed meanwhile' );
}

# Readiness must not count the bystander: _web_runtime_ready
# lists listeners port-wide with no address filter and no
# host, so a dead child plus a foreign 127.0.0.2 listener
# reads ready, and worse, adoption persists the foreign
# pid into web state as ours - a later stop or restart
# hazard. The contending contract is the start paths'
# own: same address, wildcard and unreadable all count
# (the wrapper-replacement case, started pid gone), a
# different specific address never does. Listener
# enumeration and the address map are the established
# seams; the pids are real, the state file is real, and
# the branch judged is this platform's own.
{
    my $manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "app_builder must not be reached\n" },
        config => $config, files => $files, paths => $paths,
        runner => Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            config => $config, files => $files, paths => $paths ),
    );
    my $dead = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'exit 0' ], {} );
    Developer::Dashboard::GoRoutine::wait_process($dead);
    my $other = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'while (1) { sleep 1 }' ], {} );
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS} = 3;
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS} = 2;
    my %state = ( host => '127.0.0.1', port => 17924, workers => 1,
        ssl => 0, status => 'running', pid => $dead );
    my $addrs;
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::running_web =
      sub { return { %state } };
    local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
      sub { return ($other) };
    local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
      sub { return $addrs };
    local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
      sub { return 0 };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval =
      sub { return 0.01 };
    my @cases = (
        [ 'another specific address', { $other => ['127.0.0.2'] }, 0 ],
        [ 'the same address',         { $other => ['127.0.0.1'] }, 1 ],
        [ 'a wildcard listener',      { $other => ['0.0.0.0'] },   1 ],
        [ 'an unreadable address',    {},                           1 ],
    );
    for my $case (@cases) {
        my ( $name, $map, $ready ) = @{$case};
        $addrs = $map;
        $manager->_write_web_state( { %state } );
        $files->write( 'web_pid', "$dead\n" );
        my $got = $manager->_web_runtime_ready( $dead, 17924, '127.0.0.1' ) ? 1 : 0;
        is( $got, $ready,
            $ready
              ? "readiness: a contending listener on $name still reads ready"
              : "readiness: a bystander on $name never makes a dead child ready" );
        if ( !$ready ) {
            my $after = $manager->web_state || {};
            ok( ( $after->{pid} || 0 ) != $other
                  && ( $files->read('web_pid') // '' ) !~ /^\Q$other\E\s*\z/,
                'readiness: the bystander pid is never adopted into web state' )
              or diag 'state pid=' . ( $after->{pid} // 'none' );
        }
    }
    Developer::Dashboard::GoRoutine::terminate_process( $other, 'KILL' );
    Developer::Dashboard::GoRoutine::wait_process($other);
}

# A garbled home config is never silently replaced by the
# explicit choice: with a project layer active the layered
# save succeeds, and the operator save must then die naming
# the home file, leaving it byte-identical, rather than
# treating unreadable JSON as an empty config and losing
# everything it held. A valid home config keeps its other
# keys beside the choice.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $slurp = sub {
        my ($file) = @_;
        open my $fh, '<:raw', $file or die "read $file: $!";
        local $/;
        my $bytes = <$fh>;
        close $fh;
        return $bytes // '';
    };
    my $stage = sub {
        my ($home_bytes) = @_;
        my $fresh = tempdir( CLEANUP => 1 );
        my $repo  = File::Spec->catdir( $fresh, 'repo' );
        my $layer = File::Spec->catdir( $repo, '.developer-dashboard' );
        make_path($layer);
        my $gpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
        my $gfiles = Developer::Dashboard::FileRegistry->new( paths => $gpaths );
        my $gcfg   = Developer::Dashboard::Config->new(
            files => $gfiles, paths => $gpaths, repo_root => $repo );
        my $file = File::Spec->catfile(
            $gpaths->home_runtime_path, 'config', 'config.json' );
        _wfile( $file, $home_bytes, 0644 );
        return ( $fresh, $repo, $layer, $gpaths, $gcfg, $file );
    };

    for my $case (
        [ 'garbled',  "{\"collectors\":[{\"name\":\"keep-me\"}],\"web\":{\n" ],
        [ 'non-hash', "[\"keep-me\"]\n" ],
      )
    {
        my ( $name, $bytes ) = @{$case};
        my ( $fresh, $repo, $layer, $gpaths, $gcfg, $file ) = $stage->($bytes);
        chdir $repo or die "chdir $repo: $!";
        ok( $gpaths->runtime_root eq $layer && $slurp->($file) eq $bytes,
            "$name home premise: project layer active, home config stands as written" )
          or diag 'runtime_root=' . $gpaths->runtime_root;
        my $saved = eval { $gcfg->save_global_web_settings( no_editor => 1 ); 1 };
        my $error = $@ // '';
        chdir $home or die "chdir $home: $!";
        ok( !$saved && index( $error, $file ) >= 0,
            "explicit --no-editor over a $name home config dies naming the file" )
          or diag "saved=" . ( $saved // 'undef' ) . " error=$error file=$file";
        is( $slurp->($file), $bytes,
            "$name home config is byte-identical after the refused explicit save" );
    }

    my ( $fresh, $repo, $layer, $gpaths, $gcfg, $file ) =
      $stage->(qq|{"custom":"keep-me","web":{"port":12345}}\n|);
    chdir $repo or die "chdir $repo: $!";
    $gcfg->save_global_web_settings( no_editor => 1 );
    chdir $home or die "chdir $home: $!";
    my $after = $slurp->($file);
    ok( $after =~ /keep-me/ && $after =~ /12345/
          && $after =~ /no_editor_explicit/ && $after =~ /"no_editor"\s*:\s*1/,
        'valid home config: other keys preserved beside the explicit choice' )
      or diag "after=$after";
}

# A failed explicit save never changes the standing
# policy (CodeRabbit 4970800463): with a project layer
# active the layered write carries no_editor before the
# operator write is even attempted, so an --editor whose
# operator lock cannot be opened dies loudly and still
# leaves the layer saying editor - the next read, finding
# no marker, has read-only off. The choice and its
# provenance publish together or not at all; other
# settings may stay layered.
{
    my $fresh = tempdir( CLEANUP => 1 );
    my $repo  = File::Spec->catdir( $fresh, 'repo' );
    my $layer = File::Spec->catdir( $repo, '.developer-dashboard' );
    _wfile( File::Spec->catfile( $layer, 'config', 'config.json' ),
        qq|{"web":{"no_editor":1}}\n|, 0644 );
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
    my $fcfg   = Developer::Dashboard::Config->new(
        files => $ffiles, paths => $fpaths, repo_root => $repo );
    # The operator lock path standing as a directory can
    # never be opened as a lock file, on any platform or
    # as root: the operator write must fail.
    make_path( File::Spec->catfile( $fpaths->home_runtime_path,
        'config', 'config.json.lock' ) );
    chdir $repo or die "chdir $repo: $!";
    ok( $fpaths->runtime_root eq $layer
          && $fcfg->web_settings->{no_editor} == 1,
        'failed-save premise: layer active, read-only standing, no marker' )
      or diag 'runtime_root=' . $fpaths->runtime_root;
    my $saved = eval {
        $fcfg->save_global_web_settings( no_editor => 0, workers => 3 ); 1;
    };
    my $error = $@ // '';
    my $after = $fcfg->web_settings->{no_editor};
    chdir $home or die "chdir $home: $!";
    ok( !$saved && $error =~ /Unable to persist the explicit --editor/,
        'failed explicit --editor dies naming the choice' )
      or diag "saved=" . ( $saved // 'undef' ) . " error=$error";
    is( $after, 1,
        'a failed explicit --editor leaves read-only in force' );
}

# Hostname starts (CodeRabbit 4970800475): the CLI and
# config preserve a hostname, the child binds its numeric
# address, and the contending filter compares the literal
# name with that address and removes our own listener -
# startup then exhausts its budget and kills a healthy
# child. The helper's own contract is that a host form it
# cannot compare falls back to the port-only judgement,
# never a weaker one (the IPv6 arm); a nonnumeric host is
# exactly that, resolved or not. Numeric filtering must
# not weaken in the same fix.
{
    my $manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "app_builder must not be reached\n" },
        config => $config, files => $files, paths => $paths,
        runner => Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            config => $config, files => $files, paths => $paths ),
    );
    no warnings 'redefine';
    local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
      sub { return { 111 => ['127.0.0.1'], 222 => ['127.0.0.2'] } };
    my @numeric = $manager->_port_listeners_contending( 17925, '127.0.0.1', 111, 222 );
    ok( grep( { $_ == 111 } @numeric ) && !grep( { $_ == 222 } @numeric ),
        'hostname guard: a numeric host still excludes another specific address' );
    my @named = $manager->_port_listeners_contending( 17925, 'myhost', 111, 222 );
    ok( grep( { $_ == 111 } @named ),
        'a hostname host never filters out the listener it bound' )
      or diag 'contending=' . join( ',', @named );
}

# Stop must not kill the bystander (Ryan's ruling,
# CodeRabbit PR 554 architecture): once start and
# readiness admit a foreign listener on another specific
# address, coexistence is recordable, and stop's three
# port-wide sweeps become a kill of an unrelated service.
# _listener_pids_from_state lists the recorded port with
# no host, so the bystander takes the TERM burst and the
# still-listening KILL; the late KILL on a recorded port
# is unfiltered in both branches; _wait_for_port_release
# never releases while the bystander stands, which is
# what drives the stop into that late KILL. The
# late-generation watch needs no cell: it is already
# proven-serve gated. Pids are real processes and signals
# are captured at _send_signal, so what is judged is
# exactly who the stop signals; enumeration and the
# address map are the established seams, and enumeration
# follows the captured signals (our serve leaves on its
# TERM, a late contending generation leaves on its KILL,
# the bystander never leaves). The release wait is the
# real helper: a stop that has killed everything of its
# own must stop polling, not burn the whole bound against
# the bystander. Both branches run on every leg.
{
    my $manager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "app_builder must not be reached\n" },
        config => $config, files => $files, paths => $paths,
        runner => Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $paths ),
            config => $config, files => $files, paths => $paths ),
    );
    my @spawned = map {
        Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'while (1) { sleep 1 }' ], {} )
    } 1 .. 3;
    my ( $own, $late, $bystander ) = @spawned;
    for my $branch ( [ 'posix', 0 ], [ 'windows', 1 ] ) {
        my ( $name, $windows ) = @{$branch};
        my @signals;
        my ( $own_gone, $late_gone, $polls_after_late ) = ( 0, 0, 0 );
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::is_windows =
          sub { return $windows };
        local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion =
          sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::running_web =
          sub { return undef };
        local *Developer::Dashboard::RuntimeManager::web_state = sub {
            return { pid => $own, host => '127.0.0.1', port => 17926,
                status => 'running' };
        };
        local *Developer::Dashboard::RuntimeManager::_recorded_web_pid_trusted =
          sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
          sub {
            $polls_after_late++ if $late_gone;
            return $late_gone ? ($bystander)
              : $own_gone ? ( $late, $bystander )
              :             ( $own,  $bystander );
          };
        local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
          sub {
            return { $own => ['127.0.0.1'], $late => ['127.0.0.1'],
                $bystander => ['127.0.0.2'] };
          };
        local *Developer::Dashboard::RuntimeManager::_send_signal = sub {
            my ( undef, $signal, @pids ) = @_;
            push @signals, [ $signal, @pids ];
            $own_gone  = 1 if $signal eq 'TERM' && grep { $_ == $own } @pids;
            $late_gone = 1 if $signal eq 'KILL' && grep { $_ == $late } @pids;
            return scalar @pids;
        };
        local *Developer::Dashboard::RuntimeManager::_pkill_perl =
          sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
          sub { return undef };
        local *Developer::Dashboard::RuntimeManager::_ps_processes =
          sub { return () };
        local *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees =
          sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_managed_ajax_processes =
          sub { return () };
        local *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes =
          sub { return () };
        local *Developer::Dashboard::RuntimeManager::_wait_for_unix_web_shutdown =
          sub { return 0 };
        local *Developer::Dashboard::RuntimeManager::_wait_for_windows_web_shutdown =
          sub { return 0 };
        local *Developer::Dashboard::RuntimeManager::_wait_for_web_teardown_bound =
          sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval =
          sub { return 0.01 };
        local *Developer::Dashboard::RuntimeManager::_reap_child_processes =
          sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_web_start_processes_for_port =
          sub { return () };
        local *Developer::Dashboard::RuntimeManager::_stop_web_late_generations =
          sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees =
          sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_cleanup_web_files =
          sub { return 1 };
        $manager->stop_web;
        my $signalled = sub {
            my ( $signal, $pid ) = @_;
            return grep { $_->[0] eq $signal && grep { $_ == $pid } @{$_}[ 1 .. $#{$_} ] }
              @signals;
        };
        ok( $signalled->( 'TERM', $own ) && $signalled->( 'KILL', $late ),
            "stop $name guard: our contending serve and its late generation are still stopped" )
          or diag 'signals=' . join( ';', map { join( ',', @{$_} ) } @signals );
        ok( !$signalled->( 'TERM', $bystander ) && !$signalled->( 'KILL', $bystander ),
            "stop $name: a bystander on another specific address is never signalled" )
          or diag 'signals=' . join( ';', map { join( ',', @{$_} ) } @signals );
        ok( $polls_after_late <= 3,
            "stop $name: the port releases once our own listeners are gone, bystander standing" )
          or diag "polls_after_late=$polls_after_late";
    }
    # Guards the filter must not weaken: a wildcard or
    # unreadable listener on the recorded port is still
    # the stop's, and a record with no host keeps the
    # port-only judgement.
    {
        no warnings 'redefine';
        my $addrs;
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
          sub { return ( $own, $bystander ) };
        local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
          sub { return $addrs };
        $addrs = { $own => ['127.0.0.1'], $bystander => ['0.0.0.0'] };
        my @wild = $manager->_listener_pids_from_state(
            { host => '127.0.0.1', port => 17926 } );
        $addrs = { $own => ['127.0.0.1'] };
        my @unread = $manager->_listener_pids_from_state(
            { host => '127.0.0.1', port => 17926 } );
        $addrs = { $own => ['127.0.0.1'], $bystander => ['127.0.0.2'] };
        my @nohost = $manager->_listener_pids_from_state( { port => 17926 } );
        ok( grep( { $_ == $bystander } @wild )
              && grep( { $_ == $bystander } @unread )
              && grep( { $_ == $bystander } @nohost ),
            'stop guards: wildcard, unreadable and hostless records still contend' );
    }
    Developer::Dashboard::GoRoutine::terminate_process( $_, 'KILL' )
      for @spawned;
    Developer::Dashboard::GoRoutine::wait_process($_) for @spawned;
}

done_testing();

__END__

=head1 NAME

t/1175-issue546-readonly-gate.t - issue 546 read-only gate pins

=head1 PURPOSE

Pins the read-only no_editor gate over every user-triggered
executing or mutating surface: saved page actions, the
transient action route, legacy token ajax, saved ajax
files, the singleton stop, skill ajax and custom skill
ajax routes, and WebSocket command subscriptions. Each
surface first proves it executes in normal mode, with a
counter file or a unique answer as the side effect, and
then proves the identical request under no_editor is
refused by name with no new side effect. Status, rendering
and static reads stay available.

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
not move. At master every read-only refusal cell fails,
because the surfaces still execute; every control passes.

=cut
